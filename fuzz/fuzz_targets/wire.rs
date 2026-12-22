//! `aither_wire::decode` accepts exactly what `encode` returns.
#![no_main]

use aither_wire::{decode, encode};
use libfuzzer_sys::fuzz_target;

fuzz_target!(|bytes: &[u8]| {
    if let Some((code, input, output)) = decode(bytes) {
        assert_eq!(encode(&code, &input, &output).as_deref(), Some(bytes));
    }
});
