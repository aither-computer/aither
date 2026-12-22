//! `aither verify` repeats a recorded run, and says so when it cannot.
use std::fs;

mod common;
use common::{IRIS, failure, json, run};
use serde_json::Value;

#[test]
fn iris_repeats_bit_for_bit_in_another_process() {
    let dir = tempfile::tempdir().unwrap();
    for (steps, last_loss) in [("300", None), ("500", Some(0.18301548))] {
        let trained = json(dir.path(), &["run", IRIS, "--steps", steps], b"");
        assert_eq!(trained["accuracy"], 1.0);
        if let Some(expected) = last_loss {
            let loss = trained["losses"][499].as_f64().unwrap();
            assert!((loss - expected).abs() < 120. * f64::from(f32::EPSILON));
        }
        let id = trained["run"].as_str().unwrap();
        let report = json(dir.path(), &["verify", IRIS, "--run", id], b"");
        assert_eq!(report["run"], id);
        assert_eq!(report["outcome"], "identical");
        assert_eq!(report["same_build"], true);
        assert_eq!(report["largest_difference"], 0.0);
        assert!(report["tolerance"]["reason"].is_string());
    }
}

#[test]
fn changed_data_and_changed_records_fail() {
    let dir = tempfile::tempdir().unwrap();
    let trained = json(dir.path(), &["run", IRIS], b"");

    let edited = dir.path().join("edited.csv");
    let text = fs::read_to_string(IRIS).unwrap();
    fs::write(&edited, text.replacen("5.1", "5.2", 1)).unwrap();
    let error = failure(dir.path(), &["verify", edited.to_str().unwrap()]);
    assert!(error.contains("the data changed"), "{error}");

    let path = dir
        .path()
        .join(trained["run"].as_str().unwrap())
        .join("run.json");
    let mut record: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
    record["metrics"]["loss"][0] = 1.5.into();
    fs::write(&path, record.to_string()).unwrap();
    let output = run(dir.path(), &["verify", IRIS], b"");
    assert_eq!(output.status.code(), Some(1));
    let report: Value = serde_json::from_slice(&output.stdout).unwrap();
    assert_eq!(report["outcome"], "different");
    let error = String::from_utf8(output.stderr).unwrap();
    assert!(error.contains("identical bits"), "{error}");
}
