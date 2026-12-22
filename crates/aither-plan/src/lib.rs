//! Split a pipeline into tasks for several workers and merge their results.
//!
//! A [`Run`] cuts a pipeline into tasks, hands them to workers and takes the
//! outcomes back in whatever order they finish. It makes every scheduling
//! decision but starts no thread and runs no step, so `proofs/PlanLaws.lean`
//! can prove that its answer is the one [`Pipe::run`] gives. `aither-exec`
//! drives it with threads; call that crate to run a pipeline.

#![no_std]

extern crate alloc;

use aither_pipe::{Pipe, Primitive, Value};
use alloc::boxed::Box;

/// How a task or a pipeline ended: with an output, with a rejection
/// (`Ok(None)`), or with a panic that the executor caught as an `E`.
pub type Outcome<T, E> = Result<Option<Value<T>>, E>;

/// A pipeline cut into tasks.
#[derive(Debug)]
enum Plan<'p, S> {
    /// One worker interprets this part from start to end.
    Task(&'p Pipe<S>),
    /// The second plan starts when all of the first has finished.
    Seq(Box<(Self, Self)>),
    /// The two plans run independently on the components of a pair.
    Par(Box<(Self, Self)>),
}

/// Make each branch that applies steps next to other such branches a task of
/// its own, and keep a part without such branches whole. Also count the steps
/// that can run at the same time.
fn split<S>(pipe: &Pipe<S>) -> (Plan<'_, S>, usize) {
    match pipe {
        Pipe::Id | Pipe::Swap => (Plan::Task(pipe), 0),
        Pipe::Step(_) => (Plan::Task(pipe), 1),
        Pipe::Seq(parts) => {
            let (first, before) = split(&parts.0);
            let (second, after) = split(&parts.1);
            let width = if before < after { after } else { before };
            if width <= 1 {
                (Plan::Task(pipe), width)
            } else {
                (Plan::Seq(Box::new((first, second))), width)
            }
        }
        Pipe::Par(parts) => {
            let (left, above) = split(&parts.0);
            let (right, below) = split(&parts.1);
            let width = above.saturating_add(below);
            if width <= 1 {
                (Plan::Task(pipe), width)
            } else {
                (Plan::Par(Box::new((left, right))), width)
            }
        }
    }
}

/// A task in the hands of a worker.
#[derive(Debug)]
pub struct Job<'p, S, T> {
    pipe: &'p Pipe<S>,
    input: Value<T>,
}

impl<S: Primitive<T>, T> Job<'_, S, T> {
    /// Interpret the task's part of the pipeline.
    pub fn run(self) -> Option<Value<T>> {
        self.pipe.run(self.input)
    }
}

/// A run in progress: what is waiting, what is running and what is known.
///
/// Workers have numbers. A worker calls [`Run::take`], runs the job it gets,
/// and gives the outcome to [`Run::complete`] under the same number before it
/// takes another job. Different workers can do this in any order.
#[derive(Debug)]
pub struct Run<'p, S, T, E>(State<'p, S, T, E>);

#[derive(Debug)]
enum State<'p, S, T, E> {
    /// A task that no worker has taken yet.
    Ready(&'p Pipe<S>, Value<T>),
    /// A task taken by the worker with this number.
    Running(usize),
    /// The outcome of this whole part.
    Done(Outcome<T, E>),
    /// The first part is unfinished. Its output starts the plan.
    Seq(Box<(Self, Plan<'p, S>)>),
    /// A branch is unfinished, and the left one has not failed.
    Par(Box<(Self, Self)>),
}

impl<'p, S, T, E> Run<'p, S, T, E> {
    /// Plan `pipe` on `input` for up to `workers` workers, and say how many
    /// of them can be busy at once. Zero counts as one worker, which gets the
    /// whole pipeline as a single task.
    pub fn new(pipe: &'p Pipe<S>, input: Value<T>, workers: usize) -> (Self, usize) {
        if workers <= 1 {
            return (Self(State::Ready(pipe, input)), 1);
        }
        let (plan, width) = split(pipe);
        let useful = if width <= 1 {
            1
        } else if width < workers {
            width
        } else {
            workers
        };
        (Self(State::start(plan, input)), useful)
    }

    /// Give `worker` the first waiting task in pipeline order, if any waits.
    #[must_use]
    pub fn take(self, worker: usize) -> (Self, Option<Job<'p, S, T>>) {
        let (state, job) = self.0.take(worker);
        (Self(state), job)
    }

    /// Record the outcome of the task that `worker` took. An earlier failure
    /// can have made it irrelevant.
    #[must_use]
    pub fn complete(self, worker: usize, outcome: Outcome<T, E>) -> Self {
        let (state, _) = self.0.complete(worker, outcome);
        Self(state)
    }

    /// Is the outcome of the pipeline known? This can happen while tasks still
    /// run: a failure on the left of a `Par` makes the right side irrelevant.
    pub fn is_done(&self) -> bool {
        matches!(self.0, State::Done(_))
    }

    /// The outcome of the pipeline, if it is known.
    pub fn finish(self) -> Option<Outcome<T, E>> {
        match self.0 {
            State::Done(outcome) => Some(outcome),
            _ => None,
        }
    }
}

impl<'p, S, T, E> State<'p, S, T, E> {
    fn start(plan: Plan<'p, S>, input: Value<T>) -> Self {
        match plan {
            Plan::Task(pipe) => Self::Ready(pipe, input),
            Plan::Seq(parts) => {
                let first = Self::start(parts.0, input);
                Self::Seq(Box::new((first, parts.1))).settle()
            }
            Plan::Par(parts) => {
                let Value::Pair(pair) = input else {
                    return Self::Done(Ok(None));
                };
                let left = Self::start(parts.0, pair.0);
                let right = Self::start(parts.1, pair.1);
                Self::Par(Box::new((left, right))).settle()
            }
        }
    }

    /// Move on if the parts of this node have finished. The left branch of a
    /// `Par` decides first, as in `Pipe::run`: a failure on the right waits
    /// until the left is known to succeed.
    fn settle(self) -> Self {
        match self {
            Self::Seq(mut parts) => match parts.0 {
                Self::Done(Ok(Some(value))) => Self::start(parts.1, value),
                Self::Done(failed) => Self::Done(failed),
                first => {
                    parts.0 = first;
                    Self::Seq(parts)
                }
            },
            Self::Par(mut parts) => match parts.0 {
                Self::Done(Ok(Some(left))) => match parts.1 {
                    Self::Done(Ok(Some(right))) => Self::Done(Ok(Some(Value::pair(left, right)))),
                    Self::Done(failed) => Self::Done(failed),
                    right => {
                        *parts = (Self::Done(Ok(Some(left))), right);
                        Self::Par(parts)
                    }
                },
                Self::Done(failed) => Self::Done(failed),
                left => {
                    parts.0 = left;
                    Self::Par(parts)
                }
            },
            state => state,
        }
    }

    fn take(self, worker: usize) -> (Self, Option<Job<'p, S, T>>) {
        match self {
            Self::Ready(pipe, input) => (Self::Running(worker), Some(Job { pipe, input })),
            Self::Seq(mut parts) => {
                let (first, job) = parts.0.take(worker);
                parts.0 = first;
                (Self::Seq(parts), job)
            }
            Self::Par(mut parts) => {
                let (left, job) = parts.0.take(worker);
                if job.is_some() {
                    parts.0 = left;
                    return (Self::Par(parts), job);
                }
                let (right, job) = parts.1.take(worker);
                *parts = (left, right);
                (Self::Par(parts), job)
            }
            state => (state, None),
        }
    }

    /// Put `outcome` where `worker` runs its task, or give it back.
    fn complete(self, worker: usize, outcome: Outcome<T, E>) -> (Self, Option<Outcome<T, E>>) {
        match self {
            Self::Running(holder) if holder == worker => (Self::Done(outcome), None),
            Self::Seq(mut parts) => {
                let (first, unused) = parts.0.complete(worker, outcome);
                parts.0 = first;
                (Self::Seq(parts).settle(), unused)
            }
            Self::Par(mut parts) => {
                let (left, unused) = parts.0.complete(worker, outcome);
                let (right, unused) = match unused {
                    Some(outcome) => parts.1.complete(worker, outcome),
                    None => (parts.1, None),
                };
                *parts = (left, right);
                (Self::Par(parts).settle(), unused)
            }
            state => (state, Some(outcome)),
        }
    }
}
