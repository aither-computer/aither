//! Every CSV is a frame or an error, and a frame's columns can all be used.
#![no_main]

use aither_data::Frame;
use libfuzzer_sys::fuzz_target;

fuzz_target!(|bytes: &[u8]| {
    let Ok(frame) = Frame::read_csv(bytes) else {
        return;
    };
    let rows = frame.batch().num_rows();
    if let Ok(tensor) = frame.numeric_tensor() {
        assert_eq!(tensor.shape().unwrap()[0], rows);
    }
    let schema = frame.batch().schema();
    for field in schema.fields() {
        if let Ok(codes) = frame.codes(field.name()) {
            assert_eq!(codes.ids.len(), rows);
            assert!(
                codes
                    .ids
                    .iter()
                    .all(|&id| (id as usize) < codes.names.len())
            );
        } else {
            let full = frame.drop_missing(&[field.name()]).unwrap();
            assert!(full.tensor(&[field.name()]).is_ok() || full.batch().num_rows() == 0);
        }
    }
});
