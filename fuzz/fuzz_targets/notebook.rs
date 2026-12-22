//! Every percent file splits into a bounded number of cells or gives an error.
#![no_main]

use libfuzzer_sys::fuzz_target;

fuzz_target!(|source: &str| aither_notebook::fuzz_parse(source));
