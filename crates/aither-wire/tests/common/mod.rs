//! Random values and pipelines.

use aither_pipe::{Op, Pipe, Value};
use proptest::prelude::*;

pub type Data = Value<Vec<u8>>;

pub fn value() -> impl Strategy<Value = Data> {
    prop_oneof![
        Just(Value::Unit),
        prop::collection::vec(any::<u8>(), 0..6).prop_map(Value::Leaf)
    ]
    .prop_recursive(4, 24, 2, |v| {
        (v.clone(), v).prop_map(|(x, y)| Value::pair(x, y))
    })
}

pub fn pipe<S: Clone + std::fmt::Debug + 'static>(
    step: impl Strategy<Value = S> + 'static,
) -> impl Strategy<Value = Pipe<Op<S>>> {
    prop_oneof![
        3 => step.prop_map(|s| Pipe::Step(Op::Apply(s))),
        1 => prop::sample::select(vec![0, 1, 2, 3, 4, 5]).prop_map(|n| match n {
            0 => Pipe::Id,
            1 => Pipe::Swap,
            2 => Pipe::Step(Op::Associate),
            3 => Pipe::Step(Op::Unassociate),
            4 => Pipe::Step(Op::AddUnit),
            _ => Pipe::Step(Op::DropUnit),
        }),
    ]
    .prop_recursive(4, 24, 2, |p| {
        (p.clone(), p, any::<bool>()).prop_map(|(a, b, par)| if par { a.par(b) } else { a.then(b) })
    })
}
