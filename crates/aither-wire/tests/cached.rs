//! Cached runs equal plain runs, also over stores that behave badly.

mod common;

use std::cell::{Cell, RefCell};
use std::collections::HashMap;

use aither_pipe::{Op, Pipe, Primitive, Value};
use aither_wire::{Code, MAX_DEPTH, Store, run};
use common::{Data, pipe, value};
use proptest::prelude::*;

/// Steps in any grouping, which accept every value whose leaves are short.
fn chain() -> impl Strategy<Value = Pipe<Op<Append>>> {
    any::<[u8; 1]>()
        .prop_map(|id| Pipe::Step(Op::Apply(Append(id))))
        .prop_recursive(3, 8, 2, |p| (p.clone(), p).prop_map(|(a, b)| a.then(b)))
}

/// Appends its byte to every leaf, and rejects a leaf of 32 bytes.
#[derive(Clone, Debug)]
struct Append([u8; 1]);

impl Code for Append {
    fn id(&self) -> &[u8] {
        &self.0
    }
}

thread_local!(static CALLS: Cell<usize> = const { Cell::new(0) });

impl Primitive<Vec<u8>> for Append {
    fn apply(&self, input: Data) -> Option<Data> {
        CALLS.set(CALLS.get() + 1);
        match input {
            Value::Unit => Some(Value::Unit),
            Value::Leaf(bytes) if bytes.len() == 32 => None,
            Value::Leaf(mut bytes) => {
                bytes.push(self.0[0]);
                Some(Value::Leaf(bytes))
            }
            Value::Pair(mut pair) => {
                *pair = (self.apply(pair.0)?, self.apply(pair.1)?);
                Some(Value::Pair(pair))
            }
        }
    }
}

/// Files every key under one of `slots` names, so that different keys collide.
struct Slots {
    slots: usize,
    entries: RefCell<HashMap<usize, Vec<u8>>>,
}

impl Slots {
    fn new(slots: usize) -> Self {
        Self {
            slots,
            entries: RefCell::default(),
        }
    }

    fn slot(&self, key: &[u8]) -> usize {
        key.iter().map(|&b| usize::from(b)).sum::<usize>() % self.slots
    }
}

impl Store for Slots {
    fn load(&self, key: &[u8]) -> Option<Vec<u8>> {
        self.entries.borrow().get(&self.slot(key)).cloned()
    }

    fn save(&self, key: &[u8], entry: &[u8]) {
        assert!(entry.starts_with(key));
        self.entries
            .borrow_mut()
            .insert(self.slot(key), entry.to_vec());
    }
}

/// Finds an entry by its exact key.
#[derive(Default)]
struct Exact(RefCell<HashMap<Vec<u8>, Vec<u8>>>);

impl Store for Exact {
    fn load(&self, key: &[u8]) -> Option<Vec<u8>> {
        self.0.borrow().get(key).cloned()
    }

    fn save(&self, key: &[u8], entry: &[u8]) {
        self.0.borrow_mut().insert(key.to_vec(), entry.to_vec());
    }
}

fn calls(f: impl FnOnce()) -> usize {
    let before = CALLS.get();
    f();
    CALLS.get() - before
}

proptest! {
    /// The Lean law `run_eq`, on a store where most keys collide.
    #[test]
    fn a_cached_run_equals_a_plain_run(
        runs in prop::collection::vec((pipe(any::<[u8; 1]>().prop_map(Append)), value()), 1..6),
        slots in 1usize..4,
    ) {
        let store = Slots::new(slots);
        for (pipe, input) in runs.iter().chain(&runs) {
            prop_assert_eq!(run(&store, pipe, input.clone()), pipe.run(input.clone()));
        }
    }

    /// `Store` rules this out, but damage must not panic either.
    #[test]
    fn a_store_of_noise_cannot_crash_a_run(
        pipe in pipe(any::<[u8; 1]>().prop_map(Append)), input in value(),
        noise in prop::collection::vec(any::<u8>(), 0..32), append: bool,
    ) {
        struct Noise(Vec<u8>, bool);
        impl Store for Noise {
            fn load(&self, key: &[u8]) -> Option<Vec<u8>> {
                Some(if self.1 { [key, &self.0].concat() } else { self.0.clone() })
            }
            fn save(&self, _: &[u8], _: &[u8]) {}
        }
        // Noise after a real key can be a valid output, which is the
        // forgery that `Store` forbids. Without the key it never is.
        let output = run(&Noise(noise, append), &pipe, input.clone());
        if !append {
            prop_assert_eq!(output, pipe.run(input));
        }
    }

    #[test]
    fn a_second_run_applies_no_step(pipe in chain(), input in value()) {
        let store = Exact::default();
        let first = run(&store, &pipe, input.clone());
        prop_assert!(first.is_some());
        let mut second = None;
        prop_assert_eq!(calls(|| second = run(&store, &pipe, input)), 0);
        prop_assert_eq!(second, first);
    }

    #[test]
    fn a_change_of_code_or_input_misses(a: u8, b: u8, x in value(), y in value()) {
        let store = Exact::default();
        let step = |byte| Pipe::Step(Op::Apply(Append([byte])));
        run(&store, &step(a), x.clone());
        prop_assert_eq!(calls(|| { run(&store, &step(b), x.clone()); }) == 0, a == b);
        prop_assert_eq!(calls(|| { run(&store, &step(a), y.clone()); }) == 0, x == y);
    }
}

#[test]
fn a_change_to_the_last_step_keeps_the_others() {
    let store = Exact::default();
    let step = |byte| Pipe::Step(Op::Apply(Append([byte])));
    let input = Value::Leaf(vec![]);
    run(&store, &step(1).then(step(2)).then(step(3)), input.clone());
    let changed = step(1).then(step(2)).then(step(4));
    let mut output = None;
    assert_eq!(calls(|| output = run(&store, &changed, input)), 1);
    assert_eq!(output, Some(Value::Leaf(vec![1, 2, 4])));
}

#[test]
fn a_value_too_deep_for_an_entry_still_runs() {
    let pipe = Pipe::Step(Op::Apply(Append([1]))).then(Pipe::Id);
    let input = (0..MAX_DEPTH).fold(Value::Leaf(vec![]), |v, _| {
        Value::pair(v, Value::Leaf(vec![]))
    });
    let store = Exact::default();
    assert_eq!(run(&store, &pipe, input.clone()), pipe.run(input));
    assert!(store.0.borrow().is_empty());
}
