//! Several models behind the real server, overload, and a clean stop.
use std::io::{Read, Write};
use std::net::TcpStream;
use std::path::Path;
use std::time::Duration;

mod common;
use common::{FLOWERS, IRIS, Server, aither, json};
use serde_json::{Value, json as value};

/// Two runs, the first of them registered as `iris` version 1.
fn setup(runs: &Path) -> (String, String) {
    let run = |steps: &str| {
        let summary = json(runs, &["run", IRIS, "--steps", steps], b"");
        summary["run"].as_str().unwrap().to_owned()
    };
    let (old, new) = (run("300"), run("30"));
    json(runs, &["model", "register", "iris", "--run", &old], b"");
    (old, new)
}

#[test]
fn models_and_runs_answer_by_name_and_batching_changes_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let (old, new) = setup(dir.path());
    json(
        dir.path(),
        &["model", "promote", "iris", "1", "production"],
        b"",
    );
    for batch in ["1", "8"] {
        let args = [
            "--model", "iris", "--model", "iris@1", "--run", &new, "--batch", batch,
        ];
        let server = Server::serve(dir.path(), args);
        let predict = |path: &str| {
            let (status, body) = server.request(&format!("POST {path}"), "", FLOWERS);
            assert_eq!(status, 200, "{body}");
            serde_json::from_str::<Value>(&body).unwrap()
        };
        let by_name = predict("/models/iris/predict");
        assert_eq!(by_name["run"], old);
        assert_eq!(
            by_name,
            json(dir.path(), &["predict", "--run", &old], FLOWERS)
        );
        assert_eq!(predict("/models/iris@1/predict"), by_name);
        // The first --run comes before any --model.
        assert_eq!(
            predict("/predict"),
            predict(&format!("/models/{new}/predict"))
        );
        assert_eq!(predict("/predict")["run"], new);
        let (_, list) = server.request("GET /models", "", b"");
        let list: Value = serde_json::from_str(&list).unwrap();
        assert_eq!(list["models"].as_array().unwrap().len(), 3);
        let (status, text) = server.request("GET /metrics", "", b"");
        assert_eq!(status, 200);
        let line = "aither_requests_total{code=\"200\",model=\"iris\"} 1\n";
        assert!(text.contains(line), "{text}");
    }
    for bad in [
        &["--model", "iris", "--model", "iris"][..],
        &["--model", "other"],
        &["--batch", "0"],
        &["--batch", "9", "--queue", "8"],
    ] {
        let output = aither()
            .args(["serve", "--port", "0", "--runs"])
            .arg(dir.path())
            .args(bad)
            .output()
            .unwrap();
        assert_eq!(output.status.code(), Some(1), "{bad:?}");
    }
}

#[test]
fn overload_is_an_answer_and_not_a_stall() {
    let dir = tempfile::tempdir().unwrap();
    setup(dir.path());
    let body = "5.1,3.5,1.4,0.2\n".repeat(20_000);
    for batch in ["1", "2"] {
        let server = Server::serve(dir.path(), ["--queue", "2", "--batch", batch]);
        let post = |body: &str| server.request("POST /predict", "", body.as_bytes());
        let answers: Vec<_> = std::thread::scope(|scope| {
            let clients: Vec<_> = (0..12).map(|_| scope.spawn(|| post(&body))).collect();
            clients.into_iter().map(|c| c.join().unwrap()).collect()
        });
        let (good, refused): (Vec<_>, Vec<_>) = answers.into_iter().partition(|a| a.0 == 200);
        assert!(!good.is_empty() && !refused.is_empty(), "{}", good.len());
        assert!(good.iter().all(|a| a.1 == good[0].1));
        for (status, body) in refused {
            assert_eq!(status, 503);
            let error = value!({"error": "the queue of this model is full: try again later"});
            assert_eq!(serde_json::from_str::<Value>(&body).unwrap(), error);
        }
        assert_eq!(post("5.1,3.5,1.4,0.2\n").0, 200);
    }
}

#[cfg(unix)]
#[test]
fn a_signal_finishes_the_open_request_and_exits_with_success() {
    let dir = tempfile::tempdir().unwrap();
    setup(dir.path());
    for (signal, batch) in [("TERM", "1"), ("INT", "4")] {
        let mut server = Server::serve(dir.path(), ["--batch", batch]);
        // A first answer shows that the server runs and handles signals.
        assert_eq!(server.request("GET /health", "", b"").0, 200);
        let mut open = TcpStream::connect(&server.addr).unwrap();
        open.set_read_timeout(Some(Duration::from_secs(10)))
            .unwrap();
        let head = format!(
            "POST /predict HTTP/1.1\r\nHost: x\r\nContent-Length: {}\r\n\r\n5.1",
            FLOWERS.len()
        );
        open.write_all(head.as_bytes()).unwrap();
        // Let the server read the head: without one it may close at once.
        std::thread::sleep(Duration::from_millis(200));
        let sent = std::process::Command::new("sh")
            .args(["-c", &format!("kill -{signal} {}", server.process.id())])
            .status()
            .unwrap();
        assert!(sent.success());
        std::thread::sleep(Duration::from_millis(200));
        assert!(TcpStream::connect(&server.addr).is_err());
        assert!(server.process.try_wait().unwrap().is_none());
        open.write_all(&FLOWERS[3..]).unwrap();
        let mut reply = String::new();
        open.read_to_string(&mut reply).unwrap();
        assert!(reply.starts_with("HTTP/1.1 200"), "{reply}");
        assert_eq!(server.process.wait().unwrap().code(), Some(0));
    }
}
