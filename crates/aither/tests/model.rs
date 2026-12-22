//! `aither model`: names, versions and stages, also from many processes.
use std::process::Stdio;

mod common;
use common::{FLOWERS, IRIS, aither, failure, json};
use serde_json::{Value, json as value};

fn numbers(entry: &Value, stage: &str) -> Vec<u64> {
    let versions = entry["versions"].as_array().unwrap();
    versions
        .iter()
        .filter(|v| v["stage"] == stage)
        .map(|v| v["version"].as_u64().unwrap())
        .collect()
}

#[test]
fn register_promote_and_predict_by_name() {
    let dir = tempfile::tempdir().unwrap();
    let runs = dir.path();
    assert_eq!(json(runs, &["model", "list"], b""), value!([]));
    let run = |steps: &str| {
        let summary = json(runs, &["run", IRIS, "--steps", steps], b"");
        summary["run"].as_str().unwrap().to_owned()
    };
    let (short, long) = (run("300"), run("500"));

    let first = json(runs, &["model", "register", "iris", "--run", &short], b"");
    assert_eq!(
        (&first["version"], &first["stage"]),
        (&value!(1), &value!("none"))
    );
    // Without --run it takes the last run.
    let second = json(runs, &["model", "register", "iris"], b"");
    assert_eq!(
        (&second["version"], &second["run"]),
        (&value!(2), &value!(long))
    );
    let digest = aither_track::sha256(&std::fs::read(IRIS).unwrap());
    assert_eq!(second["data_sha256"], digest);
    assert_eq!(second["aither"], env!("CARGO_PKG_VERSION"));

    let predicted =
        |model: &str| json(runs, &["predict", "--model", model], FLOWERS)["run"].clone();
    assert!(failure(runs, &["predict", "--model", "iris"]).contains("production"));
    json(runs, &["model", "promote", "iris", "1", "production"], b"");
    assert_eq!(predicted("iris"), short);
    assert_eq!(predicted("iris@2"), long);
    let change = json(runs, &["model", "promote", "iris", "2", "production"], b"");
    assert_eq!(
        (&change["from"], &change["archived"]),
        (&value!("none"), &value!(1))
    );
    assert_eq!(predicted("iris"), long);
    json(runs, &["verify", IRIS, "--model", "iris"], b"");

    let list = json(runs, &["model", "list"], b"");
    let line = value!([{"name": "iris", "versions": 2, "staging": null, "production": 2}]);
    assert_eq!(list, line);
    let shown = json(runs, &["model", "show", "iris"], b"");
    assert_eq!(numbers(&shown, "archived"), [1]);
    assert_eq!(shown["history"].as_array().unwrap().len(), 4);
    for bad in [
        &["model", "promote", "iris", "2", "production"][..],
        &["model", "promote", "iris", "3", "staging"],
        &["model", "show", "other"],
        &["model", "register", "../iris"],
    ] {
        failure(runs, bad);
    }
    assert_eq!(json(runs, &["model", "show", "iris"], b""), shown);
}

/// Start all commands before waiting for any of them.
fn race(runs: &std::path::Path, commands: Vec<Vec<String>>) -> Vec<Value> {
    let processes: Vec<_> = commands
        .iter()
        .map(|args| {
            let mut command = aither();
            command.args(args).arg("--runs").arg(runs);
            command.stdout(Stdio::piped()).spawn().unwrap()
        })
        .collect();
    let mut answers = Vec::new();
    for process in processes {
        let output = process.wait_with_output().unwrap();
        assert!(output.status.success());
        answers.push(serde_json::from_slice(&output.stdout).unwrap());
    }
    answers
}

#[test]
fn racing_processes_lose_no_change_and_share_no_version() {
    const COUNT: u64 = 12;
    let dir = tempfile::tempdir().unwrap();
    let runs = dir.path();
    json(runs, &["run", IRIS, "--steps", "1"], b"");
    let words = |line: String| line.split(' ').map(String::from).collect::<Vec<_>>();

    let registered = race(
        runs,
        vec![words("model register iris".into()); COUNT as usize],
    );
    let mut versions: Vec<_> = registered
        .iter()
        .map(|v| v["version"].as_u64().unwrap())
        .collect();
    versions.sort_unstable();
    assert_eq!(versions, (1..=COUNT).collect::<Vec<_>>());

    let promote = |v| words(format!("model promote iris {v} production"));
    let changes = race(runs, (1..=COUNT).map(promote).collect());
    let shown = json(runs, &["model", "show", "iris"], b"");
    let history = &shown["history"].as_array().unwrap()[COUNT as usize..];
    // Every process printed its own change. Each one archived the version
    // that the change before it had put in production.
    assert_eq!(history.len(), changes.len());
    assert!(changes.iter().all(|change| history.contains(change)));
    let mut live = Value::Null;
    for change in history {
        assert_eq!(change["archived"], live);
        live = change["version"].clone();
    }
    assert_eq!(numbers(&shown, "production"), [live.as_u64().unwrap()]);
    assert_eq!(numbers(&shown, "archived").len() as u64, COUNT - 1);
}

/// Kill writers at any point. What is left must read well and take the next
/// change. This covers a killed process, not a power failure.
#[cfg(unix)]
#[test]
fn killed_processes_leave_a_readable_registry() {
    let dir = tempfile::tempdir().unwrap();
    let runs = dir.path();
    json(runs, &["run", IRIS, "--steps", "1"], b"");
    json(runs, &["model", "register", "iris"], b"");
    let mut before = 1;
    for delay in 0..40u64 {
        let mut process = aither()
            .args(["model", "register", "iris", "--runs"])
            .arg(runs)
            .stdout(Stdio::null())
            .spawn()
            .unwrap();
        std::thread::sleep(std::time::Duration::from_micros(delay * 500));
        process.kill().unwrap();
        process.wait().unwrap();
        let shown = json(runs, &["model", "show", "iris"], b"");
        let versions = shown["versions"].as_array().unwrap().len();
        assert!(versions == before || versions == before + 1);
        before = versions;
    }
    let next = json(runs, &["model", "register", "iris"], b"");
    assert_eq!(next["version"], before + 1);
}
