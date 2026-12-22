//! Run a pipeline on the cores of one machine.
//!
//! [`run`] gives the answer of [`Pipe::run`] and uses several threads to get
//! it. The scheduling decisions are in `aither-plan`, where they are proved;
//! this crate has only the threads, which a pure crate cannot have.

use aither_pipe::{Pipe, Primitive, Value};
use aither_plan::Run;
use std::any::Any;
use std::num::NonZero;
use std::panic::{self, AssertUnwindSafe};
use std::sync::{Condvar, Mutex};
use std::thread;

/// Run `pipe` on `input` and return what [`Pipe::run`] returns.
///
/// Branches of a `Par` that both apply steps run at the same time, on at most
/// `workers` threads including the caller's; `None` means one for each core.
/// Each call starts its own threads, which took about half a millisecond for
/// eight workers in `benches/speedup.rs`. Give `Some(1)` when the whole
/// pipeline is shorter than that.
///
/// If the pipeline panics, the panic reaches the caller, and when several
/// branches fail it is the failure that `Pipe::run` would have met first. But
/// the right branch can start before the left one has failed. So steps should
/// depend only on their input, the panic message of a branch that does not
/// count can appear on stderr, and `run` returns only when every step that has
/// started has ended.
///
/// Spawned threads have the default stack size of `std::thread`, which can be
/// smaller than the caller's. A very deep pipeline may need `RUST_MIN_STACK`.
pub fn run<S, T>(pipe: &Pipe<S>, input: Value<T>, workers: Option<usize>) -> Option<Value<T>>
where
    S: Primitive<T> + Sync,
    T: Send,
{
    let workers =
        workers.unwrap_or_else(|| thread::available_parallelism().map_or(1, NonZero::get));
    let (run, workers) = Run::new(pipe, input, workers);
    let shared = Shared {
        run: Mutex::new(Some(run)),
        changed: Condvar::new(),
    };
    thread::scope(|scope| {
        let shared = &shared;
        for worker in 1..workers {
            let work = move || shared.work(worker);
            if thread::Builder::new().spawn_scoped(scope, work).is_err() {
                // The system has no thread to spare. The law holds for any
                // number of workers, and the caller is always one of them.
                break;
            }
        }
        shared.work(0);
    });
    let run = shared.run.into_inner().ok().flatten();
    match run.and_then(Run::finish) {
        Some(Ok(output)) => output,
        Some(Err(payload)) => panic::resume_unwind(payload),
        None => unreachable!("the scope ends with an answer or a panic"),
    }
}

type Payload = Box<dyn Any + Send>;

struct Shared<'p, S, T> {
    /// Empty only while a worker holds the lock.
    run: Mutex<Option<Run<'p, S, T, Payload>>>,
    changed: Condvar,
}

impl<S: Primitive<T>, T> Shared<'_, S, T> {
    /// Take and finish tasks until the answer is known. A panic in a step is
    /// an outcome. Any other panic, such as one in a destructor of `T`,
    /// poisons the lock: this wakes and ends all workers, and the scope passes
    /// the panic on.
    fn work(&self, worker: usize) {
        let _wake = WakeAll(&self.changed);
        let Ok(mut lock) = self.run.lock() else {
            return;
        };
        while let Some(run) = lock.take() {
            let (run, job) = run.take(worker);
            let done = run.is_done();
            *lock = Some(run);
            if let Some(job) = job {
                drop(lock);
                // Another task may be ready. If so, the worker woken here takes
                // it and wakes the next one.
                self.changed.notify_one();
                // Nothing looks at the job after a panic, only at the payload.
                let outcome = panic::catch_unwind(AssertUnwindSafe(|| job.run()));
                let Ok(relock) = self.run.lock() else {
                    return;
                };
                lock = relock;
                *lock = lock.take().map(|run| run.complete(worker, outcome));
            } else if done {
                return;
            } else if let Ok(relock) = self.changed.wait(lock) {
                lock = relock;
            } else {
                return;
            }
        }
    }
}

/// Wakes every worker when one leaves, so that none sleeps through the end.
struct WakeAll<'a>(&'a Condvar);

impl Drop for WakeAll<'_> {
    fn drop(&mut self) {
        self.0.notify_all();
    }
}
