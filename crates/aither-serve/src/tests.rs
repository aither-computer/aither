use std::fmt::Write as _;
use std::net::SocketAddr;
use std::time::Duration;

use aither_data::Frame;
use aither_learn::{Config, Model, split};
use proptest::prelude::*;
use serde_json::{Value, json};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::time::timeout;

use super::*;

fn classifier() -> Run {
    let model = Model::from_parts(vec![1., -1., -1., 1.], vec![0., 0.]).unwrap();
    Run {
        id: "r1".into(),
        name: "two features".into(),
        started: 0,
        params: Default::default(),
        metrics: Default::default(),
        classes: Vec::new(),
        model,
    }
}

proptest! {
    #[test]
    fn csv_preserves_order_classes_and_probabilities(
        rows in prop::collection::vec((-50f32..50f32, -50f32..50f32), 1..32)
    ) {
        let run = classifier();
        let mut csv = String::new();
        for (x, y) in &rows {
            writeln!(csv, "{x},{y}").unwrap();
        }
        let reply = predict(&run, csv.as_bytes()).unwrap();
        let json: Value = serde_json::from_slice(&reply).unwrap();
        let answers = json["predictions"].as_array().unwrap();
        prop_assert_eq!(answers.len(), rows.len());
        for (answer, (x, y)) in answers.iter().zip(rows) {
            let class = run.model.predict(&[x, y]).unwrap();
            prop_assert_eq!(&answer["class"], &json!(class));
            prop_assert_eq!(&answer["name"], &json!(class.to_string()));
            let probs: Vec<f32> = serde_json::from_value(answer["probabilities"].clone()).unwrap();
            prop_assert_eq!(probs, run.model.probabilities(&[x, y]).unwrap());
        }
    }
}

#[test]
fn escaped_names_quoted_csv_and_ties() {
    let mut run = classifier();
    run.classes = vec!["a\"b\\c\nd\u{1}".into(), "other".into()];
    let reply = predict(&run, b"\"0\",0\r\n-1, 2").unwrap();
    let json: Value = serde_json::from_slice(&reply).unwrap();
    assert_eq!(
        json["predictions"][0],
        json!({
            "class": 0, "name": run.classes[0], "probabilities": [0.5, 0.5]
        })
    );
    assert_eq!(json["predictions"][1]["name"], "other");
}

#[test]
fn invalid_rows_reject_the_batch() {
    let run = classifier();
    for bad in ["bogus", "", "NaN", "-inf", "1e40"] {
        let body = format!("1,2\n3,{bad}\n");
        let err = predict(&run, body.as_bytes()).unwrap_err();
        assert_eq!(err.status, StatusCode::BAD_REQUEST);
        assert_eq!(err.to_string(), "row 2 has a value that is not a number");
    }
    let width = predict(&run, b"1,2\n3,4,5").unwrap_err();
    assert_eq!(width.to_string(), "row 2 has 3 features; the model takes 2");
    let empty = predict(&run, b"\r\n").unwrap_err();
    assert!(empty.to_string().starts_with("the body has no rows"));
    let utf8 = predict(&run, b"1,\xff").unwrap_err();
    assert_eq!(utf8.status, StatusCode::BAD_REQUEST);
}

#[test]
fn input_and_expanded_json_have_independent_limits() {
    let mut run = classifier();
    let large = vec![b'0'; MAX_BODY_BYTES + 1];
    assert_eq!(
        predict(&run, &large).unwrap_err().status,
        StatusCode::PAYLOAD_TOO_LARGE
    );
    run.classes = vec!["x".repeat(4096), "y".into()];
    let small = b"1,0\n".repeat(MAX_REPLY_BYTES / 4096);
    assert_eq!(
        predict(&run, &small).unwrap_err().status,
        StatusCode::PAYLOAD_TOO_LARGE
    );
}

async fn request(addr: SocketAddr, route: &str, body: &[u8], status: u16) -> String {
    timeout(Duration::from_secs(3), async {
        let mut conn = TcpStream::connect(addr).await.unwrap();
        let head = format!(
            "{route} HTTP/1.1\r\nHost: {addr}\r\nContent-Length: {}\r\n\r\n",
            body.len()
        );
        conn.write_all(head.as_bytes()).await.unwrap();
        conn.write_all(body).await.unwrap();
        let mut reply = String::new();
        conn.read_to_string(&mut reply).await.unwrap();
        let (headers, body) = reply.split_once("\r\n\r\n").unwrap();
        assert!(
            headers.starts_with(&format!("HTTP/1.1 {status} ")),
            "{reply}"
        );
        if route != "GET /health" {
            assert!(headers.contains("content-type: application/json"));
        }
        body.to_owned()
    })
    .await
    .unwrap()
}

#[tokio::test]
async fn serves_the_recorded_iris_model() {
    let frame = Frame::read_csv(include_bytes!("../../../examples/iris.csv")).unwrap();
    let features = frame.numeric_tensor().unwrap();
    let labels = frame.codes("target").unwrap();
    let rows = split(&features, &labels.ids, 30, 7).unwrap();
    let config = Config {
        classes: labels.names.len(),
        steps: 300,
        rate: 0.1,
    };
    let fit = Model::fit(config, &rows.train).unwrap();
    let mut run = Run::new("iris".into(), fit.model).unwrap();
    run.classes = labels.names.into_iter().map(str::to_owned).collect();
    let dir = tempfile::tempdir().unwrap();
    run.save(dir.path()).unwrap();
    let recorded = Run::load(dir.path(), Some(&run.id)).unwrap();
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server = tokio::spawn(serve(listener, recorded));

    assert_eq!(request(addr, "GET /health", b"", 200).await, "ok");
    let metadata = request(addr, "GET /", b"", 200).await;
    assert_eq!(
        serde_json::from_str::<Value>(&metadata).unwrap(),
        json!({
            "run": run.id, "features": 4, "classes": run.classes
        })
    );
    let missing = request(addr, "GET /predict", b"", 404).await;
    assert!(serde_json::from_str::<Value>(&missing).unwrap()["error"].is_string());
    let short = request(addr, "POST /predict", b"5.1,3.5,1.4\n", 400).await;
    assert_eq!(
        serde_json::from_str::<Value>(&short).unwrap(),
        json!({
            "error": "row 1 has 3 features; the model takes 4"
        })
    );
    let flower = request(addr, "POST /predict", b"5.1,3.5,1.4,0.2\n", 200).await;
    let result: Value = serde_json::from_str(&flower).unwrap();
    assert_eq!(result["run"], run.id);
    let answer = &result["predictions"][0];
    assert_eq!(answer["name"], "Iris-setosa");
    assert_eq!(answer["probabilities"].as_array().unwrap().len(), 3);

    let mut csv = csv::Writer::from_writer(Vec::new());
    for row in &rows.test {
        csv.serialize(row.features).unwrap();
    }
    let batch = request(addr, "POST /predict", &csv.into_inner().unwrap(), 200).await;
    let result: Value = serde_json::from_str(&batch).unwrap();
    let answers = result["predictions"].as_array().unwrap();
    assert_eq!(answers.len(), 30);
    for (answer, row) in answers.iter().zip(&rows.test) {
        assert_eq!(answer["class"], run.model.predict(row.features).unwrap());
    }
    server.abort();
}
