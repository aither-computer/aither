//! A run directory with any contents loads or gives an error, and a run that
//! loads can serve predictions. The input is `run.json`, a zero byte, and
//! `model.safetensors`.
#![no_main]

use std::fs;

use aither_track::Run;
use libfuzzer_sys::fuzz_target;
use tempfile::TempDir;

thread_local!(static DIR: TempDir = {
    let dir = tempfile::tempdir().unwrap();
    fs::create_dir(dir.path().join("r")).unwrap();
    dir
});

fuzz_target!(|bytes: &[u8]| {
    let Some(end) = bytes.iter().position(|&b| b == 0) else {
        return;
    };
    DIR.with(|dir| {
        let run = dir.path().join("r");
        fs::write(run.join("run.json"), &bytes[..end]).unwrap();
        fs::write(run.join("model.safetensors"), &bytes[end + 1..]).unwrap();
        if let Ok(run) = Run::load(dir.path(), Some("r")) {
            assert_eq!(run.id, "r");
            assert!(run.metrics.values().flatten().all(|x| x.is_finite()));
            assert!(run.classes.is_empty() || run.classes.len() == run.model.classes());
            let row = vec!["1"; run.model.features()].join(",");
            let _ = aither_serve::predict(&run, row.as_bytes());
        }
    });
});
