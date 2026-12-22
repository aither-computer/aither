//! Every prediction body gets one line of valid JSON or an error.
#![no_main]

use std::sync::LazyLock;

use aither_learn::Model;
use aither_track::Run;
use libfuzzer_sys::fuzz_target;

static RUN: LazyLock<Run> = LazyLock::new(|| {
    let model = Model::from_parts(vec![1., -1., 0.5, 2., f32::MAX, -3.], vec![0., 1., -1.]);
    let mut run = Run::new("fuzz".into(), model.unwrap()).unwrap();
    run.classes = vec!["a".into(), "\"b\"\n".into(), "c".into()];
    run
});

fuzz_target!(|body: &[u8]| {
    if let Ok(reply) = aither_serve::predict(&RUN, body) {
        assert_eq!(reply.last(), Some(&b'\n'));
        let json: serde_json::Value = serde_json::from_slice(&reply).unwrap();
        for row in json["predictions"].as_array().unwrap() {
            assert_eq!(row["probabilities"].as_array().unwrap().len(), 3);
        }
    }
});
