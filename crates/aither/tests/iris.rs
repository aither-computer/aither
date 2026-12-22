//! Train, persist and reload through the installed command surface.
mod common;
use common::{FLOWERS, IRIS, Server, aither, json};

#[test]
fn train_record_reload_and_serve() {
    let dir = tempfile::tempdir().unwrap();
    let run = json(dir.path(), &["run", IRIS], b"");
    assert_eq!(run["train_rows"], 120);
    assert_eq!(run["test_rows"], 30);
    assert_eq!(run["accuracy"], 1.0);
    assert_eq!(run["losses"].as_array().unwrap().len(), 300);
    let id = run["run"].as_str().unwrap();
    let saved = aither_track::Run::load(dir.path(), Some(id)).unwrap();
    assert_eq!(saved.params["seed"], "7");
    assert_eq!(saved.metrics["accuracy"], [1.]);
    assert_eq!(saved.model.features(), 4);
    let reply = json(dir.path(), &["predict"], FLOWERS);
    assert_eq!(reply["run"], id);
    assert_eq!(reply["predictions"][0]["name"], "Iris-setosa");
    assert_eq!(reply["predictions"][1]["name"], "Iris-virginica");

    let server = Server::serve(dir.path(), ["--run", id]);
    assert_eq!(server.path, "/predict");
    let (status, body) = server.request("POST /predict", "", FLOWERS);
    assert_eq!(status, 200, "{body}");
    assert_eq!(
        serde_json::from_str::<serde_json::Value>(&body).unwrap(),
        reply
    );
}

#[test]
fn invalid_training_never_publishes_a_run() {
    let dir = tempfile::tempdir().unwrap();
    for args in [
        ["--test", "0"],
        ["--test", "150"],
        ["--target", "missing"],
        ["--rate", "NaN"],
    ] {
        let output = aither()
            .args(["run", IRIS])
            .args(args)
            .args(["--runs"])
            .arg(dir.path())
            .output()
            .unwrap();
        assert!(!output.status.success());
        assert!(!output.stderr.is_empty());
        assert!(dir.path().read_dir().unwrap().next().is_none());
    }
}

#[test]
fn a_missing_number_stops_training_and_names_the_column() {
    let dir = tempfile::tempdir().unwrap();
    let csv = dir.path().join("gap.csv");
    let runs = dir.path().join("runs");
    let text = std::fs::read_to_string(IRIS).unwrap();
    std::fs::write(&csv, text.replacen("5.1,3.5,", "5.1,,", 1)).unwrap();
    let error = common::failure(&runs, &["run", csv.to_str().unwrap()]);
    assert!(error.contains("sepal width (cm)"), "{error}");
    assert!(!runs.exists());
}

#[test]
fn help_version_and_unknown_argument() {
    let usage = aither().output().unwrap();
    assert!(usage.status.success());
    assert!(String::from_utf8_lossy(&usage.stdout).contains("Usage: aither"));
    for flag in ["--version", "-V"] {
        let version = aither().arg(flag).output().unwrap();
        assert_eq!(
            version.stdout,
            concat!("aither ", env!("CARGO_PKG_VERSION"), "\n").as_bytes()
        );
    }
    let invalid = aither().arg("unknown").output().unwrap();
    assert_eq!(invalid.status.code(), Some(2));
}
