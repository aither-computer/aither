//! Encoding and decoding cache entries. Run with CodSpeed as `AGENTS.md`
//! describes.

use aither_pipe::{Op, Pipe, Value};
use aither_wire::{Named, decode, encode};
use divan::{Bencher, black_box};

/// A balanced tree of `Par` with `2^depth` steps, each with a 32-byte ID.
fn pipe(depth: u32, next: &mut u32) -> Named {
    if depth == 0 {
        *next += 1;
        let id = format!("step {next:>8} of the benchmark pipe");
        return Pipe::Step(Op::Apply(id.into_bytes()));
    }
    pipe(depth - 1, next).par(pipe(depth - 1, next))
}

/// A balanced tree of pairs with `2^depth` leaves of `leaf` bytes.
fn value(depth: u32, leaf: usize) -> Value<Vec<u8>> {
    if depth == 0 {
        return Value::Leaf(vec![7; leaf]);
    }
    Value::pair(value(depth - 1, leaf), value(depth - 1, leaf))
}

/// An entry of 64 steps, 64 inputs and 64 outputs. The argument is the size
/// of each input and output.
fn entry(leaf: usize) -> (Named, Value<Vec<u8>>, Value<Vec<u8>>) {
    (pipe(6, &mut 0), value(6, leaf), value(6, leaf))
}

#[divan::bench(args = [16, 4096])]
fn encode_entry(bencher: Bencher, leaf: usize) {
    let (code, input, output) = entry(leaf);
    bencher.bench(|| encode(black_box(&code), &input, &output).unwrap());
}

#[divan::bench(args = [16, 4096])]
fn decode_entry(bencher: Bencher, leaf: usize) {
    let (code, input, output) = entry(leaf);
    let bytes = encode(&code, &input, &output).unwrap();
    bencher.bench(|| decode(black_box(&bytes)).unwrap());
}

fn main() {
    divan::main();
}
