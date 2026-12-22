//! The threaded run gives the answer of the plain one, also when it fails.

use aither_pipe::{Pipe, Primitive, Value};
use proptest::prelude::*;
use std::collections::HashSet;
use std::panic::{self, AssertUnwindSafe};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Condvar, Mutex, Once};
use std::thread;
use std::time::Duration;

#[derive(Clone, Debug)]
enum Step {
    /// Change every leaf. The order of two such steps matters.
    Affine(u8, u8),
    /// Two copies of the input, for a `Par`.
    Copy,
    /// One leaf from all the leaves, which depends on their order.
    Fold,
    /// Reject the input if it folds to a multiple of the number.
    Reject(u8),
    /// Panic with the first number if the input folds to a multiple of the
    /// second.
    Panic(u8, u8),
}

fn each(value: &mut Value<u8>, change: &impl Fn(&mut u8)) {
    match value {
        Value::Unit => {}
        Value::Leaf(x) => change(x),
        Value::Pair(pair) => {
            each(&mut pair.0, change);
            each(&mut pair.1, change);
        }
    }
}

fn fold(value: &Value<u8>) -> u8 {
    match value {
        Value::Unit => 3,
        Value::Leaf(x) => *x,
        Value::Pair(pair) => fold(&pair.0).wrapping_mul(31).wrapping_add(fold(&pair.1)),
    }
}

impl Primitive<u8> for Step {
    fn apply(&self, mut input: Value<u8>) -> Option<Value<u8>> {
        match *self {
            Step::Affine(m, b) => each(&mut input, &|x| *x = x.wrapping_mul(m).wrapping_add(b)),
            Step::Copy => return Some(Value::pair(input.clone(), input)),
            Step::Fold => return Some(Value::Leaf(fold(&input))),
            Step::Reject(n) if fold(&input).is_multiple_of(n) => return None,
            Step::Panic(name, n) if fold(&input).is_multiple_of(n) => panic::panic_any(name),
            Step::Reject(_) | Step::Panic(..) => {}
        }
        Some(input)
    }
}

fn pipe() -> impl Strategy<Value = Pipe<Step>> {
    prop_oneof![
        6 => any::<(u8, u8)>().prop_map(|(m, b)| Pipe::Step(Step::Affine(m, b))),
        1 => Just(Pipe::Id),
        1 => Just(Pipe::Swap),
        1 => Just(Pipe::Step(Step::Fold)),
        1 => (2u8..9).prop_map(|n| Pipe::Step(Step::Reject(n))),
        1 => (any::<u8>(), 2u8..9).prop_map(|(name, n)| Pipe::Step(Step::Panic(name, n))),
    ]
    .prop_recursive(6, 48, 2, |p| {
        prop_oneof![
            2 => (p.clone(), p.clone()).prop_map(|(a, b)| a.then(b)),
            // Fits any input.
            4 => (p.clone(), p.clone()).prop_map(|(a, b)| Pipe::Step(Step::Copy).then(a.par(b))),
            // Rejects an input that is not a pair.
            1 => (p.clone(), p).prop_map(|(a, b)| a.par(b)),
        ]
    })
}

fn value() -> impl Strategy<Value = Value<u8>> {
    prop_oneof![1 => Just(Value::Unit), 4 => any::<u8>().prop_map(Value::Leaf)].prop_recursive(
        3,
        8,
        2,
        |v| (v.clone(), v).prop_map(|(a, b)| Value::pair(a, b)),
    )
}

/// The output, a rejection, or the payload of the panic.
fn outcome(run: impl FnOnce() -> Option<Value<u8>>) -> Result<Option<Value<u8>>, u8> {
    panic::catch_unwind(AssertUnwindSafe(run))
        .map_err(|payload| *payload.downcast().expect("only steps panic"))
}

/// Thousands of expected panics would fill the log. Print only the others.
static QUIET: Once = Once::new();

proptest! {
    #![proptest_config(ProptestConfig::with_cases(2_000))]
    #[test]
    fn parallel_is_sequential(
        pipe in pipe(),
        input in value(),
        workers in prop::option::of(0usize..9),
    ) {
        QUIET.call_once(|| {
            let hook = panic::take_hook();
            panic::set_hook(Box::new(move |info| {
                if !info.payload().is::<u8>() {
                    hook(info);
                }
            }));
        });
        let plain = outcome(|| pipe.run(input.clone()));
        let threaded = outcome(|| aither_exec::run(&pipe, input, workers));
        prop_assert_eq!(threaded, plain);
    }
}

/// A step that a test writes as a closure.
struct Call<F>(F);

impl<T, F: Fn(Value<T>) -> Option<Value<T>>> Primitive<T> for Call<F> {
    fn apply(&self, input: Value<T>) -> Option<Value<T>> {
        (self.0)(input)
    }
}

/// `n` branches with the numbers from 0 up, and the input that names them.
fn branches<S>(n: usize, step: impl Fn() -> S) -> (Pipe<S>, Value<usize>) {
    (1..n).fold((Pipe::Step(step()), Value::Leaf(0)), |(pipe, input), k| {
        (
            pipe.par(Pipe::Step(step())),
            Value::pair(input, Value::Leaf(k)),
        )
    })
}

/// A count that threads wait for. A schedule that never reaches it fails the
/// test instead of hanging it.
#[derive(Default)]
struct Meeting(Mutex<usize>, Condvar);

impl Meeting {
    /// Say how many have arrived, including this one.
    fn arrive(&self) -> usize {
        let mut arrived = self.0.lock().unwrap();
        *arrived += 1;
        self.1.notify_all();
        *arrived
    }
    fn wait_for(&self, count: usize) {
        let limit = Duration::from_secs(20);
        let guard = self.0.lock().unwrap();
        let (_guard, timeout) = self
            .1
            .wait_timeout_while(guard, limit, |arrived| *arrived < count)
            .unwrap();
        assert!(!timeout.timed_out(), "the other branches did not start");
    }
}

#[test]
fn branches_overlap() {
    let meeting = Meeting::default();
    // No branch can end before all four of its stage have started. Workers
    // that sleep after the first stage have to wake up for the second.
    let step = || {
        Call(|input| {
            meeting.wait_for(meeting.arrive().next_multiple_of(4));
            Some(input)
        })
    };
    let (first, input) = branches(4, step);
    let pipe = first.then(branches(4, step).0);
    assert_eq!(aither_exec::run(&pipe, input.clone(), Some(4)), Some(input));
}

#[test]
fn worker_count_is_a_bound() {
    let (now, most) = (AtomicUsize::new(0), AtomicUsize::new(0));
    let threads = Mutex::new(HashSet::new());
    let step = || {
        Call(|input| {
            most.fetch_max(now.fetch_add(1, Ordering::SeqCst) + 1, Ordering::SeqCst);
            threads.lock().unwrap().insert(thread::current().id());
            thread::yield_now();
            now.fetch_sub(1, Ordering::SeqCst);
            Some(input)
        })
    };
    for (workers, limit) in [(Some(0), 1), (Some(1), 1), (Some(3), 3), (Some(99), 16)] {
        let (pipe, input) = branches(16, step);
        assert_eq!(aither_exec::run(&pipe, input.clone(), workers), Some(input));
        assert!(most.swap(0, Ordering::SeqCst) <= limit);
        let used = std::mem::take(&mut *threads.lock().unwrap());
        assert!(used.len() <= limit);
        if limit == 1 {
            assert!(used.contains(&thread::current().id()));
        }
    }
}

#[test]
fn first_failure_in_the_pipeline_wins() {
    // The right branch fails first in time; the left one waits for it.
    for left_panics in [true, false] {
        let right_fails = Meeting::default();
        let step = || {
            Call(|input| match input {
                Value::Leaf(0) => {
                    right_fails.wait_for(1);
                    if left_panics {
                        panic::panic_any("left");
                    }
                    None
                }
                _ => {
                    right_fails.arrive();
                    panic::panic_any("right")
                }
            })
        };
        let (pipe, input) = branches(2, step);
        let result =
            panic::catch_unwind(AssertUnwindSafe(|| aither_exec::run(&pipe, input, Some(2))));
        match result {
            Ok(output) => assert!(!left_panics && output.is_none()),
            Err(payload) => {
                assert!(left_panics);
                assert_eq!(payload.downcast_ref(), Some(&"left"));
            }
        }
    }
}

#[test]
fn panicking_destructor_ends_the_run() {
    #[derive(Debug)]
    struct Bomb(bool);
    impl Drop for Bomb {
        fn drop(&mut self) {
            if self.0 && !thread::panicking() {
                panic!("a destructor panicked");
            }
        }
    }
    // The left branch fails once the right one has its input. The scheduler
    // then drops the output on the right, while it holds the lock.
    let right_has_bomb = Meeting::default();
    let step = || {
        Call(|input| match input {
            Value::Leaf(Bomb(false)) => {
                right_has_bomb.wait_for(1);
                None
            }
            bomb => {
                right_has_bomb.arrive();
                Some(bomb)
            }
        })
    };
    let pipe = Pipe::Step(step()).par(Pipe::Step(step()));
    let input = Value::pair(Value::Leaf(Bomb(false)), Value::Leaf(Bomb(true)));
    let result = panic::catch_unwind(AssertUnwindSafe(|| aither_exec::run(&pipe, input, Some(2))));
    assert!(result.is_err());
}
