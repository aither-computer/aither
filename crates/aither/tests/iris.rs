//! Train, persist and reload through the installed command surface.
use serde_json::Value;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpStream;
use std::process::{Child, Command, Stdio};
use std::time::Duration;

const IRIS: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../examples/iris.csv");
const FLOWERS: &[u8] = b"5.1,3.5,1.4,0.2\n6.7,3.0,5.2,2.3\n";

fn aither() -> Command {
    Command::new(env!("CARGO_BIN_EXE_aither"))
}

struct Server(Child);
impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

#[test]
fn train_record_reload_and_serve() {
    let dir = tempfile::tempdir().unwrap();
    let output = aither()
        .args(["run", IRIS, "--runs"])
        .arg(dir.path())
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let run: Value = serde_json::from_slice(&output.stdout).unwrap();
    assert_eq!(run["train_rows"], 120);
    assert_eq!(run["test_rows"], 30);
    assert_eq!(run["accuracy"], 1.0);
    assert_eq!(run["losses"].as_array().unwrap().len(), 300);
    let id = run["run"].as_str().unwrap();
    let saved = aither_track::Run::load(dir.path(), Some(id)).unwrap();
    assert_eq!(saved.params["seed"], "7");
    assert_eq!(saved.metrics["accuracy"], [1.]);
    assert_eq!(saved.model.features(), 4);
    let mut process = aither()
        .args(["predict", "--runs"])
        .arg(dir.path())
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    process.stdin.take().unwrap().write_all(FLOWERS).unwrap();
    let prediction = process.wait_with_output().unwrap();
    assert!(prediction.status.success());
    let reply: Value = serde_json::from_slice(&prediction.stdout).unwrap();
    assert_eq!(reply["run"], id);
    assert_eq!(reply["predictions"][0]["name"], "Iris-setosa");
    assert_eq!(reply["predictions"][1]["name"], "Iris-virginica");

    let mut server = Server(
        aither()
            .args(["serve", "--port", "0", "--run", id, "--runs"])
            .arg(dir.path())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap(),
    );
    let mut line = String::new();
    BufReader::new(server.0.stderr.take().unwrap())
        .read_line(&mut line)
        .unwrap();
    let addr = line
        .trim()
        .strip_prefix("http://")
        .and_then(|s| s.strip_suffix("/predict"))
        .expect(&line);
    let mut stream = TcpStream::connect(addr).unwrap();
    stream
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    write!(
        stream,
        "POST /predict HTTP/1.1\r\nHost: {addr}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        FLOWERS.len()
    )
    .unwrap();
    stream.write_all(FLOWERS).unwrap();
    let mut response = String::new();
    stream.read_to_string(&mut response).unwrap();
    assert!(response.starts_with("HTTP/1.1 200"), "{response}");
    let (_, body) = response.split_once("\r\n\r\n").unwrap();
    assert_eq!(serde_json::from_str::<Value>(body).unwrap(), reply);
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
