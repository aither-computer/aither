//! The cache record of a pipeline run, and the cache lookup built on it.
//!
//! An entry holds a pipeline whose steps are named by the identity of their
//! code, the input it ran on and the output it returned. Its first part, up
//! to the end of the input, is the cache key.
//!
//! The encoding is canonical: an entry has one encoding, and [`decode`]
//! accepts no other bytes. It starts with a kind byte and a format version.
//! Then every node is a tag byte followed by its contents, and a leaf or step
//! name carries its length as four little-endian bytes.
//!
//! ```
//! use aither_pipe::{Op, Pipe, Value};
//!
//! let code = Pipe::Step(Op::Apply(b"f 1".to_vec()));
//! let input = Value::Leaf(vec![7]);
//! let bytes = aither_wire::encode(&code, &input, &Value::Unit).unwrap();
//! assert_eq!(bytes, b"E\x01\x01\x03\0\0\0f 1\x01\x01\0\0\0\x07\0");
//! assert_eq!(aither_wire::decode(&bytes), Some((code, input, Value::Unit)));
//! ```
//!
//! `proofs/WireLaws.lean` proves over this code that decoding inverts
//! encoding, and that [`run`] returns what [`Pipe::run`] returns.

#![no_std]

extern crate alloc;

mod cache;
#[cfg(kani)]
mod proofs;

use alloc::vec::Vec;

use aither_pipe::{Op, Pipe, Value};

pub use cache::{Store, run};

/// Values and pipelines nested more deeply than this have no encoding.
/// The bound keeps recursion on hostile input within a small stack.
#[cfg(not(kani))]
pub const MAX_DEPTH: u32 = 128;
/// Kani explores every shape of nesting, whose number doubles with each level.
#[cfg(kani)]
pub const MAX_DEPTH: u32 = 2;

/// The size of the largest entry, 1 GiB.
pub const MAX_BYTES: usize = 0x4000_0000;

const HEADER: &[u8] = &[b'E', 1];

/// A step that declares which code it runs.
///
/// The cache trusts this declaration. Steps with the same ID must return the
/// same output for the same input, on every run and in every program that
/// shares the cache. Change the ID whenever the code or a parameter changes.
pub trait Code {
    /// The identity of the step's code and parameters.
    fn id(&self) -> &[u8];
}

impl Code for Vec<u8> {
    fn id(&self) -> &[u8] {
        self
    }
}

/// A pipeline whose steps are named by the identity of their code.
pub type Named = Pipe<Op<Vec<u8>>>;

/// What one cache entry holds: a pipeline, its input and its output.
pub type Entry = (Named, Value<Vec<u8>>, Value<Vec<u8>>);

/// Encode an entry. Returns `None` if a part of it is nested more than
/// [`MAX_DEPTH`] levels deep or the result would exceed [`MAX_BYTES`].
pub fn encode<S: Code>(
    code: &Pipe<Op<S>>,
    input: &Value<Vec<u8>>,
    output: &Value<Vec<u8>>,
) -> Option<Vec<u8>> {
    put_value(output, key(code, input)?, MAX_DEPTH)
}

/// Decode exactly one entry. Bytes that [`encode`] does not return are
/// rejected, including an entry with bytes left over. Memory use is bounded
/// by a multiple of the input length, whatever lengths the input declares.
pub fn decode(bytes: &[u8]) -> Option<Entry> {
    let (code, rest) = take_pipe(take_header(bytes, HEADER)?, MAX_DEPTH)?;
    let (input, rest) = take_value(rest, MAX_DEPTH)?;
    let (output, rest) = take_value(rest, MAX_DEPTH)?;
    if rest.is_empty() {
        Some((code, input, output))
    } else {
        None
    }
}

// The start of an entry, up to the end of the input.
fn key<S: Code>(code: &Pipe<Op<S>>, input: &Value<Vec<u8>>) -> Option<Vec<u8>> {
    let out = put_pipe(code, append(Vec::new(), HEADER)?, MAX_DEPTH)?;
    put_value(input, out, MAX_DEPTH)
}

fn append(mut out: Vec<u8>, bytes: &[u8]) -> Option<Vec<u8>> {
    if out.len() > MAX_BYTES || bytes.len() > MAX_BYTES - out.len() {
        return None;
    }
    out.extend_from_slice(bytes);
    Some(out)
}

fn put_bytes(out: Vec<u8>, bytes: &[u8]) -> Option<Vec<u8>> {
    if bytes.len() > MAX_BYTES {
        return None;
    }
    let len = bytes.len() as u32;
    append(append(out, &len.to_le_bytes())?, bytes)
}

fn put_value(value: &Value<Vec<u8>>, out: Vec<u8>, depth: u32) -> Option<Vec<u8>> {
    if depth == 0 {
        return None;
    }
    match value {
        Value::Unit => append(out, &[0]),
        Value::Leaf(bytes) => put_bytes(append(out, &[1])?, bytes),
        Value::Pair(pair) => {
            let out = put_value(&pair.0, append(out, &[2])?, depth - 1)?;
            put_value(&pair.1, out, depth - 1)
        }
    }
}

fn put_pipe<S: Code>(pipe: &Pipe<Op<S>>, out: Vec<u8>, depth: u32) -> Option<Vec<u8>> {
    if depth == 0 {
        return None;
    }
    match pipe {
        Pipe::Id => append(out, &[0]),
        Pipe::Step(Op::Apply(step)) => put_bytes(append(out, &[1])?, step.id()),
        Pipe::Seq(parts) => {
            let out = put_pipe(&parts.0, append(out, &[2])?, depth - 1)?;
            put_pipe(&parts.1, out, depth - 1)
        }
        Pipe::Par(parts) => {
            let out = put_pipe(&parts.0, append(out, &[3])?, depth - 1)?;
            put_pipe(&parts.1, out, depth - 1)
        }
        Pipe::Swap => append(out, &[4]),
        Pipe::Step(Op::Associate) => append(out, &[5]),
        Pipe::Step(Op::Unassociate) => append(out, &[6]),
        Pipe::Step(Op::AddUnit) => append(out, &[7]),
        Pipe::Step(Op::DropUnit) => append(out, &[8]),
    }
}

fn take_header<'a>(bytes: &'a [u8], header: &[u8]) -> Option<&'a [u8]> {
    if bytes.len() > MAX_BYTES || bytes.len() < header.len() {
        return None;
    }
    let (start, rest) = bytes.split_at(header.len());
    if start == header { Some(rest) } else { None }
}

// Compare the declared length with the bytes present before allocating.
fn take_bytes(bytes: &[u8]) -> Option<(Vec<u8>, &[u8])> {
    if bytes.len() < 4 {
        return None;
    }
    let (len, rest) = bytes.split_at(4);
    let len = u32::from_le_bytes([len[0], len[1], len[2], len[3]]) as usize;
    if len > rest.len() {
        return None;
    }
    let (data, rest) = rest.split_at(len);
    Some((data.to_vec(), rest))
}

fn take_value(bytes: &[u8], depth: u32) -> Option<(Value<Vec<u8>>, &[u8])> {
    if depth == 0 || bytes.is_empty() {
        return None;
    }
    let (tag, rest) = bytes.split_at(1);
    match tag[0] {
        0 => Some((Value::Unit, rest)),
        1 => {
            let (data, rest) = take_bytes(rest)?;
            Some((Value::Leaf(data), rest))
        }
        2 => {
            let (left, rest) = take_value(rest, depth - 1)?;
            let (right, rest) = take_value(rest, depth - 1)?;
            Some((Value::pair(left, right), rest))
        }
        _ => None,
    }
}

fn take_pipe(bytes: &[u8], depth: u32) -> Option<(Named, &[u8])> {
    if depth == 0 || bytes.is_empty() {
        return None;
    }
    let (tag, rest) = bytes.split_at(1);
    match tag[0] {
        0 => Some((Pipe::Id, rest)),
        1 => {
            let (id, rest) = take_bytes(rest)?;
            Some((Pipe::Step(Op::Apply(id)), rest))
        }
        2 => {
            let (first, rest) = take_pipe(rest, depth - 1)?;
            let (second, rest) = take_pipe(rest, depth - 1)?;
            Some((first.then(second), rest))
        }
        3 => {
            let (left, rest) = take_pipe(rest, depth - 1)?;
            let (right, rest) = take_pipe(rest, depth - 1)?;
            Some((left.par(right), rest))
        }
        4 => Some((Pipe::Swap, rest)),
        5 => Some((Pipe::Step(Op::Associate), rest)),
        6 => Some((Pipe::Step(Op::Unassociate), rest)),
        7 => Some((Pipe::Step(Op::AddUnit), rest)),
        8 => Some((Pipe::Step(Op::DropUnit), rest)),
        _ => None,
    }
}
