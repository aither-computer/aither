//! Drive the scheduler by hand, with workers that act in a random order.

use aither_pipe::{Pipe, Primitive, Value};
use aither_plan::{Job, Run};
use proptest::prelude::*;

#[derive(Clone, Debug)]
enum Step {
    Affine(u8, u8),
    /// Two copies of the input, for a `Par`.
    Copy,
    /// Reject multiples of this number.
    Reject(u8),
}

fn change(value: Value<u8>, f: &impl Fn(u8) -> Option<u8>) -> Option<Value<u8>> {
    Some(match value {
        Value::Unit => Value::Unit,
        Value::Leaf(x) => Value::Leaf(f(x)?),
        Value::Pair(pair) => Value::pair(change(pair.0, f)?, change(pair.1, f)?),
    })
}

impl Primitive<u8> for Step {
    fn apply(&self, input: Value<u8>) -> Option<Value<u8>> {
        match *self {
            Step::Affine(m, b) => change(input, &|x| Some(x.wrapping_mul(m).wrapping_add(b))),
            Step::Copy => Some(Value::pair(input.clone(), input)),
            Step::Reject(n) => change(input, &|x| (!x.is_multiple_of(n)).then_some(x)),
        }
    }
}

fn pipe() -> impl Strategy<Value = Pipe<Step>> {
    prop_oneof![
        6 => any::<(u8, u8)>().prop_map(|(m, b)| Pipe::Step(Step::Affine(m, b))),
        1 => Just(Pipe::Id),
        1 => Just(Pipe::Swap),
        1 => (5u8..99).prop_map(|n| Pipe::Step(Step::Reject(n))),
    ]
    .prop_recursive(6, 48, 2, |p| {
        prop_oneof![
            2 => (p.clone(), p.clone()).prop_map(|(a, b)| a.then(b)),
            4 => (p.clone(), p.clone()).prop_map(|(a, b)| Pipe::Step(Step::Copy).then(a.par(b))),
            1 => (p.clone(), p).prop_map(|(a, b)| a.par(b)),
        ]
    })
}

proptest! {
    #[test]
    fn every_schedule_gives_the_plain_answer(
        pipe in pipe(),
        x: u8,
        workers in 0usize..7,
        turns in prop::collection::vec(any::<prop::sample::Index>(), 1..40),
    ) {
        let (mut run, useful) = Run::<_, _, ()>::new(&pipe, Value::Leaf(x), workers);
        prop_assert!((1..=workers.max(1)).contains(&useful));
        let mut held: Vec<Option<Job<_, _>>> = (0..useful).map(|_| None).collect();
        for turn in turns.iter().cycle() {
            // The first worker that can act, from a random one on.
            let mut acted = false;
            for worker in (0..useful).cycle().skip(turn.index(useful)).take(useful) {
                if let Some(job) = held[worker].take() {
                    run = run.complete(worker, Ok(job.run()));
                    acted = true;
                } else {
                    (run, held[worker]) = run.take(worker);
                    acted = held[worker].is_some();
                }
                if acted {
                    break;
                }
            }
            if !acted {
                break;
            }
        }
        prop_assert!(run.is_done(), "no worker can act, and there is no answer");
        prop_assert_eq!(run.finish(), Some(Ok(pipe.run(Value::Leaf(x)))));
    }
}

fn add(n: u8) -> Pipe<Step> {
    Pipe::Step(Step::Affine(1, n))
}

#[test]
fn seq_waits_for_both_branches() {
    let pipe = add(1).par(add(2)).then(add(3).par(add(4)));
    let input = Value::pair(Value::Leaf(0), Value::Leaf(0));
    let (run, useful) = Run::<_, _, ()>::new(&pipe, input, 8);
    assert_eq!(useful, 2);
    let (run, left) = run.take(0);
    let (run, right) = run.take(1);
    let (left, right) = (left.expect("two tasks"), right.expect("two tasks"));
    let run = run.complete(1, Ok(right.run()));
    let (run, early) = run.take(1);
    assert!(early.is_none(), "the left branch still runs");
    let run = run.complete(0, Ok(left.run()));
    let (run, left) = run.take(0);
    let (run, right) = run.take(1);
    let run = run.complete(0, Ok(left.expect("two tasks").run()));
    let run = run.complete(1, Ok(right.expect("two tasks").run()));
    let output = Value::pair(Value::Leaf(4), Value::Leaf(6));
    assert_eq!(run.finish(), Some(Ok(Some(output))));
}

#[test]
fn failure_on_the_left_decides_and_on_the_right_waits() {
    let pipe = add(1).par(add(2));
    let input = Value::pair(Value::Leaf(0), Value::Leaf(0));
    for (left, right, answer) in [
        (Ok(None), Err("right"), Ok(None)),
        (Err("left"), Ok(None), Err("left")),
        (Err("left"), Err("right"), Err("left")),
        (Ok(Some(Value::Leaf(1))), Err("right"), Err("right")),
        (Ok(Some(Value::Leaf(1))), Ok(None), Ok(None)),
    ] {
        for right_first in [true, false] {
            let (run, _) = Run::new(&pipe, input.clone(), 2);
            let (run, _) = run.take(0);
            let (mut run, _) = run.take(1);
            if right_first {
                run = run.complete(1, right.clone());
                assert!(!run.is_done());
                run = run.complete(0, left.clone());
            } else {
                run = run.complete(0, left.clone());
                assert_eq!(run.is_done(), !matches!(left, Ok(Some(_))));
                run = run.complete(1, right.clone());
            }
            assert_eq!(run.finish(), Some(answer.clone()));
        }
    }
}

#[test]
fn one_worker_gets_one_task() {
    let pipe = add(1).par(add(2)).then(add(3).par(add(4)));
    let input = Value::pair(Value::Leaf(0), Value::Leaf(0));
    for workers in [0, 1] {
        let (run, useful) = Run::<_, _, ()>::new(&pipe, input.clone(), workers);
        assert_eq!(useful, 1);
        let (run, job) = run.take(0);
        let run = run.complete(0, Ok(job.expect("one task").run()));
        assert_eq!(run.finish(), Some(Ok(pipe.run(input.clone()))));
    }
}
