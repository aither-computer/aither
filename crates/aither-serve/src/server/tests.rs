use std::pin::pin;
use std::sync::Mutex;
use std::task::{Context, Wake};
use std::thread::Thread;

use aither_learn::Model;
use axum::body::{Body, to_bytes};
use axum::http::{HeaderMap, Request};
use proptest::prelude::*;
use tower::ServiceExt;

use super::*;

fn run(id: &str, weight: f32) -> Run {
    Run {
        id: id.into(),
        name: String::new(),
        started: 0,
        params: Default::default(),
        metrics: Default::default(),
        classes: vec!["a".into(), "b".into()],
        model: Model::from_parts(vec![weight, -1., -1., weight], vec![0., 0.]).unwrap(),
    }
}

fn two(options: Options, workers: &mut JoinSet<()>) -> Server {
    let models = vec![
        ("one".into(), run("r1", 1.)),
        ("two@2".into(), run("r2", 3.)),
    ];
    Server::new(models, options, workers).unwrap()
}

async fn send(routes: &Router, method: &str, path: &str, body: &str) -> (u16, HeaderMap, String) {
    let request = Request::builder()
        .method(method)
        .uri(path)
        .body(Body::from(body.to_owned()))
        .unwrap();
    let response = routes.clone().oneshot(request).await.unwrap();
    let (head, body) = response.into_parts();
    let body = to_bytes(body, usize::MAX).await.unwrap();
    let body = String::from_utf8(body.to_vec()).unwrap();
    (head.status.as_u16(), head.headers, body)
}

/// The value of one time series, written as in the text format.
fn metric(text: &str, series: &str) -> Option<f64> {
    let line = text
        .lines()
        .find(|l| l.starts_with(&format!("{series} ")))?;
    line.rsplit(' ').next()?.parse().ok()
}

fn body() -> impl Strategy<Value = String> {
    let row = (-50f32..50., -50f32..50.).prop_map(|(x, y)| format!("{x},{y}\n"));
    prop_oneof![
        8 => prop::collection::vec(row, 1..6).prop_map(|rows| rows.concat()),
        1 => Just("1,2\n3,oops\n".into()),
        1 => Just("1,2,3\n".into()),
        1 => Just(String::new()),
    ]
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(64))]

    // Each client must get the answer to its own body, valid or not, that it
    // would get alone. On one thread all clients queue before the worker
    // wakes, so the sizes of the batches are known.
    #[test]
    fn a_batched_answer_is_the_unbatched_one(
        bodies in prop::collection::vec(body(), 1..40),
        batch in 2..12usize,
    ) {
        let runtime = tokio::runtime::Builder::new_current_thread().build().unwrap();
        runtime.block_on(async {
            let mut workers = JoinSet::new();
            let server = two(Options { batch, queue: 40 }, &mut workers);
            let mut clients = JoinSet::new();
            for (i, body) in bodies.iter().cloned().enumerate() {
                let model = server.first.clone();
                clients.spawn(async move { (i, model.answer(body.into()).await) });
            }
            let run = run("r1", 1.);
            while let Some(answer) = clients.join_next().await {
                let (i, got) = answer.unwrap();
                match (got, predict(&run, bodies[i].as_bytes())) {
                    (Ok(got), Ok(alone)) => assert_eq!(got, alone),
                    (Err(got), Err(alone)) => {
                        assert_eq!((got.status, got.to_string()), (alone.status, alone.to_string()));
                    }
                    pair => panic!("{pair:?}"),
                }
            }
            let (_, _, text) = send(&server.routes(), "GET", "/metrics", "").await;
            let total = metric(&text, "aither_batch_requests_sum{model=\"one\"}");
            let turns = metric(&text, "aither_batch_requests_count{model=\"one\"}");
            assert_eq!(total, Some(bodies.len() as f64));
            assert_eq!(turns, Some(bodies.len().div_ceil(batch) as f64));
        });
    }
}

#[tokio::test]
async fn every_model_has_its_own_route_and_the_first_has_the_old_ones() {
    let mut workers = JoinSet::new();
    let routes = two(Options::default(), &mut workers).routes();
    for (old, new) in [("/", "/models/one"), ("/predict", "/models/one/predict")] {
        let (method, body) = if old == "/" {
            ("GET", "")
        } else {
            ("POST", "2,1\n")
        };
        assert_eq!(
            send(&routes, method, old, body).await,
            send(&routes, method, new, body).await
        );
    }
    let (status, _, other) = send(&routes, "POST", "/models/two@2/predict", "2,1\n").await;
    assert_eq!(status, 200);
    let expected = predict(&run("r2", 3.), b"2,1\n").unwrap();
    assert_eq!(other.as_bytes(), expected);
    let (_, _, list) = send(&routes, "GET", "/models", "").await;
    assert_eq!(
        serde_json::from_str::<serde_json::Value>(&list).unwrap(),
        serde_json::json!({"models": [
            {"name": "one", "run": "r1", "features": 2, "classes": 2},
            {"name": "two@2", "run": "r2", "features": 2, "classes": 2},
        ]})
    );
    for (method, path) in [("GET", "/models/three"), ("POST", "/models/three/predict")] {
        let (status, _, body) = send(&routes, method, path, "2,1\n").await;
        assert_eq!(status, 404);
        assert!(body.contains("no such model"), "{body}");
    }
}

#[tokio::test]
async fn a_full_queue_refuses_and_then_recovers() {
    for batch in [1, 2] {
        let mut workers = JoinSet::new();
        let server = two(Options { batch, queue: 2 }, &mut workers);
        let held = server
            .first
            .slots
            .clone()
            .try_acquire_many_owned(2)
            .unwrap();
        let routes = server.routes();
        let (status, headers, body) = send(&routes, "POST", "/predict", "2,1\n").await;
        assert_eq!(status, 503);
        assert_eq!(headers["retry-after"], "1");
        assert!(body.starts_with("{\"error\":\"the queue of this model is full"));
        // The other model, health and metrics still answer.
        let (status, ..) = send(&routes, "POST", "/models/two@2/predict", "2,1\n").await;
        assert_eq!(status, 200);
        assert_eq!(send(&routes, "GET", "/health", "").await.0, 200);
        let (_, _, text) = send(&routes, "GET", "/metrics", "").await;
        assert_eq!(
            metric(&text, "aither_requests_in_flight{model=\"one\"}"),
            Some(2.)
        );
        drop(held);
        // Each answer gives its slot back, or the third request would fail.
        for _ in 0..5 {
            assert_eq!(send(&routes, "POST", "/predict", "2,1\n").await.0, 200);
        }
    }
}

/// Looks at the free slots at the moment that an answer is delivered.
struct Probe {
    slots: Arc<Semaphore>,
    free: Mutex<Vec<usize>>,
    test: Thread,
}

impl Wake for Probe {
    fn wake(self: Arc<Self>) {
        self.free
            .lock()
            .unwrap()
            .push(self.slots.available_permits());
        self.test.unpark();
    }
}

// Otherwise a client that asks again at once is refused because of its own
// last request. The waker runs inside the call that delivers the answer.
#[test]
fn a_slot_is_free_before_the_client_has_the_answer() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let _context = runtime.enter();
    for (batch, queue) in [(1, 1), (2, 2)] {
        let mut workers = JoinSet::new();
        let server = two(Options { batch, queue }, &mut workers);
        let probe = Arc::new(Probe {
            slots: server.first.slots.clone(),
            free: Mutex::default(),
            test: std::thread::current(),
        });
        let waker = probe.clone().into();
        // Large enough that the answer cannot be there at the first look.
        let body = Bytes::from("2,1\n".repeat(20_000));
        let mut answer = pin!(server.first.answer(body));
        while answer
            .as_mut()
            .poll(&mut Context::from_waker(&waker))
            .is_pending()
        {
            std::thread::park();
        }
        assert_eq!(*probe.free.lock().unwrap(), [queue], "batch {batch}");
    }
}

#[tokio::test]
async fn metrics_count_answers_and_clients_cannot_add_series() {
    let mut workers = JoinSet::new();
    let routes = two(Options::default(), &mut workers).routes();
    for body in ["1,2\n", "3,4\n", "bad\n"] {
        send(&routes, "POST", "/predict", body).await;
    }
    let (_, headers, text) = send(&routes, "GET", "/metrics", "").await;
    assert_eq!(headers["content-type"], "text/plain; version=0.0.4");
    let count = |code| {
        let series = format!("aither_requests_total{{code=\"{code}\",model=\"one\"}}");
        metric(&text, &series)
    };
    assert_eq!((count(200), count(400)), (Some(2.), Some(1.)));
    let timed = metric(
        &text,
        "aither_request_duration_seconds_count{model=\"one\"}",
    );
    assert_eq!(timed, Some(3.));

    let series = |text: &str| text.lines().filter(|l| !l.starts_with('#')).count();
    for i in 0..50 {
        send(&routes, "POST", &format!("/models/m{i}/predict"), "1,2\n").await;
        send(&routes, "GET", &format!("/{i}?model={i}"), "").await;
    }
    let (_, _, after) = send(&routes, "GET", "/metrics", "").await;
    assert_eq!(series(&after), series(&text));
}

#[test]
fn unsafe_names_and_useless_limits_are_refused() {
    let new = |names: &[&str], batch, queue| {
        let models = names
            .iter()
            .map(|n| (n.to_string(), run("r", 1.)))
            .collect();
        let mut workers = JoinSet::new();
        Server::new(models, Options { batch, queue }, &mut workers).is_ok()
    };
    assert!(new(&["a", "B-_@2"], 1, 1));
    for names in [
        &[][..],
        &["a", "a"],
        &[""],
        &["a/b"],
        &["a\"b"],
        &["a b"],
        &["ü"],
    ] {
        assert!(!new(names, 1, 1), "{names:?}");
    }
    let many: Vec<_> = (0..=MAX_MODELS).map(|i| i.to_string()).collect();
    let many: Vec<_> = many.iter().map(String::as_str).collect();
    assert!(new(&many[1..], 1, 1) && !new(&many, 1, 1));
    for (batch, queue) in [(0, 1), (1, 0), (2, 1), (1, MAX_QUEUE + 1)] {
        assert!(!new(&["a"], batch, queue), "{batch} {queue}");
    }
}
