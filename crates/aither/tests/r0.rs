//! Records from R0 stay usable. `r0/` holds a run that commit 3112c18 made
//! from `examples/iris.csv`, and what that version answered with it:
//! `predict.json` on the command line and `http.json` over HTTP.
use std::fs;
use std::path::PathBuf;

mod common;
use common::{FLOWERS, IRIS, Server, failure, run};
use serde_json::Value;

fn r0(name: &str) -> PathBuf {
    [env!("CARGO_MANIFEST_DIR"), "tests/r0", name]
        .iter()
        .collect()
}

/// The answers hold values of `exp`, which other systems may round in another
/// way. Compare every byte on the system that made the files, and the
/// numbers to a few roundings on others.
fn same(got: &str, expected: &str) {
    if cfg!(all(
        target_arch = "x86_64",
        target_os = "linux",
        target_env = "gnu"
    )) {
        assert_eq!(got, expected);
        return;
    }
    fn close(a: &Value, b: &Value) -> bool {
        match (a, b) {
            (Value::Array(a), Value::Array(b)) => {
                a.len() == b.len() && a.iter().zip(b).all(|(a, b)| close(a, b))
            }
            (Value::Object(a), Value::Object(b)) => {
                a.len() == b.len() && a.iter().all(|(k, a)| b.get(k).is_some_and(|b| close(a, b)))
            }
            (Value::Number(a), Value::Number(b)) => {
                (a.as_f64().unwrap() - b.as_f64().unwrap()).abs() <= 1e-6
            }
            _ => a == b,
        }
    }
    let body = |text: &str| text.rsplit("\r\n\r\n").next().unwrap().to_owned();
    match serde_json::from_str::<Value>(&body(expected)) {
        Ok(json) => assert!(
            close(&serde_json::from_str(&body(got)).unwrap(), &json),
            "{got}"
        ),
        Err(_) => assert_eq!(got, expected),
    }
}

#[test]
fn an_old_run_predicts_the_same_bytes() {
    let output = run(&r0("runs"), &["predict"], FLOWERS);
    assert!(output.status.success());
    let expected = fs::read_to_string(r0("predict.json")).unwrap();
    same(std::str::from_utf8(&output.stdout).unwrap(), &expected);
}

#[test]
fn an_old_run_is_served_with_the_same_bytes() {
    let server = Server::serve(&r0("runs"), [""; 0]);
    let cases: Vec<Value> =
        serde_json::from_str(&fs::read_to_string(r0("http.json")).unwrap()).unwrap();
    assert_eq!(cases.len(), 10);
    for case in cases {
        let reply = server.exchange(case["request"].as_str().unwrap().as_bytes());
        // Only the date may change. The file has "-" in its place.
        let (head, tail) = reply.split_once("\r\ndate: ").unwrap();
        let (_, tail) = tail.split_once("\r\n").unwrap();
        let reply = format!("{head}\r\ndate: -\r\n{tail}");
        same(&reply, case["response"].as_str().unwrap());
    }
}

#[test]
fn an_old_run_without_a_digest_cannot_be_verified() {
    let error = failure(&r0("runs"), &["verify", IRIS]);
    assert!(
        error.contains("data_sha256") && error.contains("older aither"),
        "{error}"
    );
}
