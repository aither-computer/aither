//! The record format: canonical, bounded and versioned.

mod common;

use aither_pipe::Value;
use aither_wire::{MAX_DEPTH, Named, decode, encode};
use common::{Data, pipe, value};
use proptest::prelude::*;

fn named() -> impl Strategy<Value = Named> {
    pipe(prop::collection::vec(any::<u8>(), 0..4))
}

proptest! {
    #[test]
    fn decoding_inverts_encoding(code in named(), input in value(), output in value()) {
        let bytes = encode(&code, &input, &output).unwrap();
        prop_assert_eq!(decode(&bytes), Some((code, input, output)));
        for len in 0..bytes.len() {
            prop_assert_eq!(decode(&bytes[..len]), None);
        }
        let mut longer = bytes;
        longer.push(0);
        prop_assert_eq!(decode(&longer), None);
    }

    /// Damage gives either no entry or another entry's own encoding.
    #[test]
    fn only_canonical_bytes_decode(
        code in named(), input in value(), output in value(),
        at: prop::sample::Index, byte: u8,
    ) {
        let mut bytes = encode(&code, &input, &output).unwrap();
        *at.get_mut(&mut bytes) = byte;
        if let Some((code, input, output)) = decode(&bytes) {
            prop_assert_eq!(encode(&code, &input, &output), Some(bytes));
        }
    }

    #[test]
    fn arbitrary_bytes_are_canonical_or_rejected(
        body in prop::collection::vec(prop_oneof![0u8..10, any::<u8>()], 0..40),
    ) {
        let bytes = [b"E\x01", &body[..]].concat();
        if let Some((code, input, output)) = decode(&bytes) {
            prop_assert_eq!(encode(&code, &input, &output), Some(bytes));
        }
    }
}

#[test]
fn a_declared_length_is_not_allocated() {
    // Four GiB declared, no byte present.
    assert_eq!(decode(b"E\x01\x00\x01\xff\xff\xff\xff\x00"), None);
    assert_eq!(decode(b"E\x01\x01\xff\xff\xff\xff"), None);
}

#[test]
fn other_versions_and_kinds_are_rejected() {
    let bytes = encode(&Named::Id, &Value::Unit, &Value::Unit).unwrap();
    assert!(decode(&bytes).is_some());
    for (at, byte) in [(0, b'F'), (1, 0), (1, 2)] {
        let mut other = bytes.clone();
        other[at] = byte;
        assert_eq!(decode(&other), None);
    }
}

/// `levels` levels of nesting.
fn nested(levels: u32) -> Data {
    (1..levels).fold(Value::Unit, |v, _| Value::pair(v, Value::Unit))
}

#[test]
fn depth_is_limited() {
    let id = Named::Id;
    let deepest = nested(MAX_DEPTH);
    let bytes = encode(&id, &deepest, &Value::Unit).unwrap();
    assert_eq!(decode(&bytes).unwrap().1, deepest);

    let deeper = nested(MAX_DEPTH + 1);
    assert_eq!(encode(&id, &deeper, &Value::Unit), None);
    assert_eq!(encode(&id, &Value::Unit, &deeper), None);

    // A million openings nest no deeper than the limit.
    let hostile = [b"E\x01", &[2; 1 << 20][..]].concat();
    assert_eq!(decode(&hostile), None);
}
