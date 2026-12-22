//! Exercise the laws on both well-shaped and rejected application inputs.

use aither_pipe::{Op, Pipe, Primitive, Value};
use proptest::prelude::*;

#[derive(Clone, Debug)]
struct Affine(u8, u8);

impl Primitive<u8> for Affine {
    fn apply(&self, input: Value<u8>) -> Option<Value<u8>> {
        let Value::Leaf(x) = input else {
            return None;
        };
        Some(Value::Leaf(self.0.wrapping_mul(x).wrapping_add(self.1)))
    }
}

type Program = Pipe<Op<Affine>>;

fn step() -> impl Strategy<Value = Program> {
    any::<(u8, u8)>().prop_map(|(m, b)| Pipe::Step(Op::Apply(Affine(m, b))))
}

fn program() -> impl Strategy<Value = Program> {
    prop_oneof![
        Just(Pipe::Id),
        step(),
        Just(Pipe::Swap),
        Just(Pipe::Step(Op::Associate)),
        Just(Pipe::Step(Op::Unassociate)),
        Just(Pipe::Step(Op::AddUnit)),
        Just(Pipe::Step(Op::DropUnit)),
    ]
    .prop_recursive(4, 24, 2, |p| {
        (p.clone(), p, any::<bool>()).prop_map(|(a, b, par)| if par { a.par(b) } else { a.then(b) })
    })
}

fn value() -> impl Strategy<Value = Value<u8>> {
    prop_oneof![Just(Value::Unit), any::<u8>().prop_map(Value::Leaf)].prop_recursive(
        4,
        24,
        2,
        |v| (v.clone(), v).prop_map(|(x, y)| Value::pair(x, y)),
    )
}

proptest! {
    #[test]
    fn category(p in program(), q in program(), r in program(), x in value()) {
        let expected = p.run(x.clone());
        prop_assert_eq!(Pipe::Id.then(p.clone()).run(x.clone()), expected.clone());
        prop_assert_eq!(p.clone().then(Pipe::Id).run(x.clone()), expected);
        let left = p.clone().then(q.clone()).then(r.clone());
        let right = p.then(q.then(r));
        prop_assert_eq!(left.run(x.clone()), right.run(x));
    }

    #[test]
    fn interchange(p in step(), q in step(), r in step(), s in step(), x: u8, y: u8) {
        let input = Value::pair(Value::Leaf(x), Value::Leaf(y));
        let by_stage = p.clone().par(q.clone()).then(r.clone().par(s.clone()));
        let by_branch = p.then(r).par(q.then(s));
        prop_assert_eq!(by_stage.run(input.clone()), by_branch.run(input));
    }

    #[test]
    fn symmetry(p in program(), q in program(), x in value(), y in value()) {
        let input = Value::pair(x, y);
        let swap = Program::Swap;
        prop_assert_eq!(swap.clone().then(swap).run(input.clone()), Some(input.clone()));
        let left = p.clone().par(q.clone()).then(Pipe::Swap);
        let right = Pipe::Swap.then(q.par(p));
        prop_assert_eq!(left.run(input.clone()), right.run(input));
    }

    #[test]
    fn product_isomorphisms(x in value(), y in value(), z in value()) {
        let left = Value::pair(Value::pair(x.clone(), y.clone()), z.clone());
        let right = Value::pair(x, Value::pair(y, z));
        prop_assert_eq!(Program::Step(Op::Associate).run(left.clone()), Some(right.clone()));
        prop_assert_eq!(Program::Step(Op::Unassociate).run(right), Some(left.clone()));
        let units = Program::Step(Op::AddUnit).then(Pipe::Step(Op::DropUnit));
        prop_assert_eq!(units.run(left.clone()), Some(left));
    }
}

#[test]
fn branch_order_and_shape_rejection() {
    let add = Program::Step(Op::Apply(Affine(1, 4)));
    let double = Program::Step(Op::Apply(Affine(2, 0)));
    let pipe = add.par(double).then(Pipe::Swap);
    let input = Value::pair(Value::Leaf(1), Value::Leaf(3));
    assert_eq!(
        pipe.run(input),
        Some(Value::pair(Value::Leaf(6), Value::Leaf(5)))
    );
    assert_eq!(pipe.run(Value::Leaf(3)), None);
    assert_eq!(pipe.run(Value::pair(Value::Leaf(1), Value::Unit)), None);
    assert_eq!(Program::Swap.run(Value::Unit), None);
    assert_eq!(
        Program::Step(Op::DropUnit).run(Value::pair(Value::Leaf(1), Value::Unit)),
        None
    );
}
