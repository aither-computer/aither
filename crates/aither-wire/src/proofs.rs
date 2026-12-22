//! Kani harnesses: no input up to a stated length makes a decoder panic,
//! overflow or index out of bounds. Under Kani `MAX_DEPTH` is 2, so a value
//! here is a leaf or one pair of leaves. `proofs/WireLaws.lean` has neither
//! limit, but it reasons about a model of `Vec`, `Box` and slices; Kani runs
//! the standard library's own code.

use super::*;
use crate::cache::lookup;

struct Answer<'a>(&'a [u8]);

impl Store for Answer<'_> {
    fn load(&self, _: &[u8]) -> Option<Vec<u8>> {
        Some(self.0.to_vec())
    }

    fn save(&self, _: &[u8], _: &[u8]) {}
}

/// Every byte string of up to `N` bytes.
fn up_to<const N: usize>(bytes: &[u8; N]) -> &[u8] {
    let len = kani::any();
    kani::assume(len <= N);
    &bytes[..len]
}

#[kani::proof]
#[kani::unwind(3)]
fn take_value_12_bytes() {
    let bytes: [u8; 12] = kani::any();
    let bytes = up_to(&bytes);
    if let Some((value, rest)) = take_value(bytes, MAX_DEPTH) {
        kani::cover!(matches!(value, Value::Pair(_)));
        assert!(rest.len() < bytes.len());
        core::mem::forget(value);
    }
}

#[kani::proof]
#[kani::unwind(3)]
fn take_pipe_12_bytes() {
    let bytes: [u8; 12] = kani::any();
    let bytes = up_to(&bytes);
    if let Some((pipe, rest)) = take_pipe(bytes, MAX_DEPTH) {
        kani::cover!(matches!(pipe, Pipe::Seq(_)));
        assert!(rest.len() < bytes.len());
        core::mem::forget(pipe);
    }
}

/// A whole entry, with the right header, whose three parts take up to 5 bytes
/// together.
#[kani::proof]
#[kani::unwind(3)]
fn decode_7_bytes() {
    let mut bytes: [u8; 7] = kani::any();
    bytes[..2].copy_from_slice(HEADER);
    let entry = decode(up_to(&bytes));
    kani::cover!(entry.is_some());
    core::mem::forget(entry);
}

/// Any answer of a store, under any key of 2 bytes.
#[kani::proof]
#[kani::unwind(3)]
fn lookup_8_bytes() {
    let bytes: [u8; 8] = kani::any();
    let key: [u8; 2] = kani::any();
    let output = lookup(&Answer(up_to(&bytes)), &key);
    kani::cover!(output.is_some());
    core::mem::forget(output);
}
