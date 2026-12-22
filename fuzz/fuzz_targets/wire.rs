//! `aither_wire::decode` accepts exactly what `encode` returns, and a cached
//! run survives a store that answers with these bytes.
#![no_main]

use aither_pipe::{Op, Pipe, Value};
use aither_wire::{Store, decode, encode, run};
use libfuzzer_sys::fuzz_target;

struct Answer<'a>(&'a [u8]);

impl Store for Answer<'_> {
    fn load(&self, key: &[u8]) -> Option<Vec<u8>> {
        // As stored, and as the value under a key that matches.
        Some(if self.0.starts_with(key) {
            self.0.to_vec()
        } else {
            [key, self.0].concat()
        })
    }

    fn save(&self, key: &[u8], entry: &[u8]) {
        assert!(entry.starts_with(key));
        assert!(decode(entry).is_some());
    }
}

fuzz_target!(|bytes: &[u8]| {
    if let Some((code, input, output)) = decode(bytes) {
        assert_eq!(encode(&code, &input, &output).as_deref(), Some(bytes));
    }
    let swap: Pipe<Op<Step>> = Pipe::Step(Op::Apply(Step)).then(Pipe::Swap);
    let input = Value::pair(Value::Unit, Value::Leaf(vec![1]));
    let _ = run(&Answer(bytes), &swap, input);
});

struct Step;

impl aither_wire::Code for Step {
    fn id(&self) -> &[u8] {
        b"id"
    }
}

impl aither_pipe::Primitive<Vec<u8>> for Step {
    fn apply(&self, input: Value<Vec<u8>>) -> Option<Value<Vec<u8>>> {
        Some(input)
    }
}
