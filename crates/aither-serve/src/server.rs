//! The HTTP side: one queue and one set of metrics for each model.

use std::collections::{BTreeMap, HashSet};
use std::future::{Future, pending};
use std::io;
use std::sync::Arc;
use std::time::Instant;

use aither_track::Run;
use axum::Router;
use axum::extract::{Path, State};
use axum::http::{StatusCode, header};
use axum::response::IntoResponse;
use axum::routing::{get, post};
use bytes::Bytes;
use prometheus::{
    Encoder, Histogram, HistogramOpts, HistogramVec, IntCounterVec, IntGaugeVec, Opts, TextEncoder,
};
use serde::Serialize;
use tokio::net::TcpListener;
use tokio::sync::{OwnedSemaphorePermit, Semaphore, mpsc, oneshot};
use tokio::task::{JoinSet, spawn_blocking};

use super::{Classes, Error, encode, predict};

/// The most models in one server. Each one adds a fixed number of time series
/// to `/metrics`, and nothing that a client sends adds another.
pub const MAX_MODELS: usize = 64;
const MAX_NAME: usize = 128;
const MAX_QUEUE: usize = 1024;
/// Connections beyond the queue of one model, so that the server can still
/// refuse a request, or answer `/health` and `/metrics`, when it is full.
const SPARE_CONNECTIONS: usize = 32;

/// How a server shares its time between requests.
#[derive(Clone, Copy, Debug)]
pub struct Options {
    /// Requests for one model that a worker answers in one turn. With 1, the
    /// default, each request is its own task and all cores take part. With
    /// more, one worker for each model takes whatever waits, up to this
    /// number. It never waits for a batch to fill, and the answers are the same.
    pub batch: usize,
    /// Requests for one model that may wait or run at the same time (1 to
    /// 1024, default 32). One more gets status 503.
    pub queue: usize,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            batch: 1,
            queue: 32,
        }
    }
}

struct Job {
    body: Bytes,
    reply: oneshot::Sender<Result<Bytes, Error>>,
    // Held until the answer is ready, also if the client has gone.
    slot: OwnedSemaphorePermit,
}

pub(super) struct Served {
    name: String,
    run: Arc<Run>,
    metadata: Bytes,
    pub(super) slots: Arc<Semaphore>,
    jobs: Option<mpsc::Sender<Job>>,
    metrics: Metrics,
}

/// Metrics of all models. Clones share the same values.
#[derive(Clone)]
struct Metrics {
    registry: prometheus::Registry,
    requests: IntCounterVec,
    seconds: HistogramVec,
    busy: IntGaugeVec,
    batches: HistogramVec,
}

impl Metrics {
    fn new() -> prometheus::Result<Self> {
        let model = &["model"];
        let seconds = HistogramOpts::new(
            "aither_request_duration_seconds",
            "Time from the end of the request body to the answer, for admitted requests",
        )
        .buckets(vec![
            0.0001, 0.00025, 0.0005, 0.001, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0,
        ]);
        let batches = HistogramOpts::new(
            "aither_batch_requests",
            "Requests that a worker took in one turn",
        )
        .buckets(prometheus::exponential_buckets(1.0, 2.0, 11)?);
        let metrics = Self {
            registry: prometheus::Registry::new(),
            requests: IntCounterVec::new(
                Opts::new("aither_requests_total", "Predictions by status code"),
                &["model", "code"],
            )?,
            seconds: HistogramVec::new(seconds, model)?,
            busy: IntGaugeVec::new(
                Opts::new(
                    "aither_requests_in_flight",
                    "Requests that wait or run now, at most the queue limit",
                ),
                model,
            )?,
            batches: HistogramVec::new(batches, model)?,
        };
        for collector in [
            Box::new(metrics.requests.clone()) as Box<dyn prometheus::core::Collector>,
            Box::new(metrics.seconds.clone()),
            Box::new(metrics.busy.clone()),
            Box::new(metrics.batches.clone()),
        ] {
            metrics.registry.register(collector)?;
        }
        Ok(metrics)
    }
}

/// Take what waits, answer it, and take what came in meanwhile.
async fn work(run: Arc<Run>, mut jobs: mpsc::Receiver<Job>, batch: usize, sizes: Histogram) {
    let mut waiting = Vec::with_capacity(batch);
    while jobs.recv_many(&mut waiting, batch).await > 0 {
        sizes.observe(waiting.len() as f64);
        let run = run.clone();
        let done = spawn_blocking(move || {
            for job in waiting.drain(..) {
                // Skip a client that has gone. Each answer leaves at once.
                if !job.reply.is_closed() {
                    let answer = predict(&run, &job.body);
                    // First, or a client that asks again at once finds the
                    // queue full of its own request.
                    drop(job.slot);
                    let _ = job.reply.send(answer);
                }
            }
            waiting
        });
        waiting = done.await.unwrap_or_default();
    }
}

impl Served {
    async fn answer(&self, body: Bytes) -> Result<Bytes, Error> {
        let started = Instant::now();
        let slot = self.slots.clone().try_acquire_owned();
        let admitted = slot.is_ok();
        let result = match slot {
            Ok(slot) => self.compute(body, slot).await,
            Err(_) => Err(Error::new(
                StatusCode::SERVICE_UNAVAILABLE,
                "the queue of this model is full: try again later",
            )),
        };
        let status = result
            .as_ref()
            .map_or_else(|e| e.status, |_| StatusCode::OK);
        self.metrics
            .requests
            .with_label_values(&[&self.name, status.as_str()])
            .inc();
        if admitted {
            self.metrics
                .seconds
                .with_label_values(&[&self.name])
                .observe(started.elapsed().as_secs_f64());
        }
        result
    }

    // CPU-bound requests must not delay the other sockets' read deadlines.
    async fn compute(&self, body: Bytes, slot: OwnedSemaphorePermit) -> Result<Bytes, Error> {
        let failed = || Error::new(StatusCode::INTERNAL_SERVER_ERROR, "prediction failed");
        let Some(jobs) = &self.jobs else {
            let run = self.run.clone();
            let task = spawn_blocking(move || {
                let _slot = slot;
                predict(&run, &body)
            });
            return task.await.map_err(|_| failed())?;
        };
        let (reply, answer) = oneshot::channel();
        // Every job in the channel holds a slot, so there is always room.
        jobs.try_send(Job { body, reply, slot })
            .map_err(|_| failed())?;
        answer.await.map_err(|_| failed())?
    }
}

pub(super) struct Server {
    models: BTreeMap<String, Arc<Served>>,
    pub(super) first: Arc<Served>,
    queue: usize,
    metrics: Metrics,
}

fn invalid(message: impl Into<String>) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidInput, message.into())
}

impl Server {
    /// Prepare the models. The workers run in `workers` and stop with it.
    pub(super) fn new(
        models: Vec<(String, Run)>,
        options: Options,
        workers: &mut JoinSet<()>,
    ) -> io::Result<Self> {
        let Options { batch, queue } = options;
        if !(1..=MAX_QUEUE).contains(&queue) || !(1..=queue).contains(&batch) {
            return Err(invalid(format!(
                "the queue must hold 1 to {MAX_QUEUE} requests, and a batch 1 to all of them"
            )));
        }
        if models.is_empty() || models.len() > MAX_MODELS {
            return Err(invalid(format!("serve 1 to {MAX_MODELS} models")));
        }
        let mut names = HashSet::new();
        for (name, _) in &models {
            // Safe in a URL path and in a metric label without escapes.
            if name.is_empty()
                || name.len() > MAX_NAME
                || !name
                    .bytes()
                    .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'-' | b'_' | b'@'))
            {
                return Err(invalid("a served name has letters, digits, -, _ and @"));
            }
            if !names.insert(name.as_str()) {
                return Err(invalid(format!("{name} is served twice")));
            }
        }
        let metrics = Metrics::new().map_err(io::Error::other)?;
        let mut served = Vec::new();
        for (name, run) in models {
            #[derive(Serialize)]
            struct Metadata<'a> {
                run: &'a str,
                features: usize,
                classes: Classes<'a>,
            }
            let metadata = encode(&Metadata {
                run: &run.id,
                features: run.model.features(),
                classes: Classes(&run),
            })
            .map_err(io::Error::other)?;
            let run = Arc::new(run);
            let jobs = (batch > 1).then(|| {
                let (send, receive) = mpsc::channel(queue);
                let sizes = metrics.batches.with_label_values(&[&name]);
                workers.spawn(work(run.clone(), receive, batch, sizes));
                send
            });
            served.push(Arc::new(Served {
                name,
                run,
                metadata,
                slots: Arc::new(Semaphore::new(queue)),
                jobs,
                metrics: metrics.clone(),
            }));
        }
        Ok(Self {
            first: served[0].clone(),
            models: served.into_iter().map(|m| (m.name.clone(), m)).collect(),
            queue,
            metrics,
        })
    }

    fn model(&self, name: &str) -> Result<&Arc<Served>, Error> {
        self.models.get(name).ok_or(Error::new(
            StatusCode::NOT_FOUND,
            "no such model: GET /models has the names",
        ))
    }

    pub(super) fn routes(self) -> Router {
        Router::new()
            .route("/health", get(|| async { "ok" }))
            .route("/", get(first))
            .route("/predict", post(predict_first))
            .route("/models", get(list))
            .route("/models/{name}", get(describe))
            .route("/models/{name}/predict", post(predict_named))
            .route("/metrics", get(metrics))
            .fallback(not_found)
            .method_not_allowed_fallback(not_found)
            .with_state(Arc::new(self))
    }
}

type Shared = State<Arc<Server>>;

fn json(bytes: Bytes) -> impl IntoResponse {
    ([(header::CONTENT_TYPE, "application/json")], bytes)
}

async fn first(State(server): Shared) -> impl IntoResponse {
    json(server.first.metadata.clone())
}

async fn predict_first(State(server): Shared, body: Bytes) -> Result<impl IntoResponse, Error> {
    Ok(json(server.first.answer(body).await?))
}

async fn list(State(server): Shared) -> Result<impl IntoResponse, Error> {
    #[derive(Serialize)]
    struct Line<'a> {
        name: &'a str,
        run: &'a str,
        features: usize,
        classes: usize,
    }
    let lines: Vec<_> = server
        .models
        .values()
        .map(|m| Line {
            name: &m.name,
            run: &m.run.id,
            features: m.run.model.features(),
            classes: m.run.model.classes(),
        })
        .collect();
    Ok(json(encode(&BTreeMap::from([("models", lines)]))?))
}

async fn describe(
    State(server): Shared,
    Path(name): Path<String>,
) -> Result<impl IntoResponse, Error> {
    Ok(json(server.model(&name)?.metadata.clone()))
}

async fn predict_named(
    State(server): Shared,
    Path(name): Path<String>,
    body: Bytes,
) -> Result<impl IntoResponse, Error> {
    Ok(json(server.model(&name)?.answer(body).await?))
}

async fn metrics(State(server): Shared) -> Result<impl IntoResponse, Error> {
    for model in server.models.values() {
        let busy = server.queue - model.slots.available_permits();
        server
            .metrics
            .busy
            .with_label_values(&[&model.name])
            .set(busy as i64);
    }
    let encoder = TextEncoder::new();
    let mut text = Vec::new();
    encoder
        .encode(&server.metrics.registry.gather(), &mut text)
        .map_err(|_| Error::new(StatusCode::INTERNAL_SERVER_ERROR, "metrics failed"))?;
    Ok((
        [(header::CONTENT_TYPE, encoder.format_type().to_owned())],
        text,
    ))
}

async fn not_found() -> Error {
    Error::new(
        StatusCode::NOT_FOUND,
        "not found: use GET /health, GET / or POST /predict",
    )
}

/// Serve one loaded run on a loopback listener, with the default [`Options`].
pub async fn serve(listener: TcpListener, run: Run) -> io::Result<()> {
    let models = vec![(run.id.clone(), run)];
    serve_models(listener, models, Options::default(), pending()).await
}

/// Serve several runs on a loopback listener, each under its name, which may
/// have letters, digits, `-`, `_` and `@`. The first one also answers at `/`
/// and `/predict`. When `stop` completes, the server takes no new connection,
/// finishes the requests that it has, and returns.
///
/// ```no_run
/// # async fn example() -> Result<(), Box<dyn std::error::Error>> {
/// use aither_serve::{Options, serve_models};
/// use aither_track::Registry;
///
/// let (_, run) = Registry::new("runs").load("iris")?;
/// let listener = tokio::net::TcpListener::bind("127.0.0.1:8200").await?;
/// let stop = async { tokio::signal::ctrl_c().await.unwrap() };
/// serve_models(listener, vec![("iris".into(), run)], Options::default(), stop).await?;
/// # Ok(())
/// # }
/// ```
pub async fn serve_models(
    listener: TcpListener,
    models: Vec<(String, Run)>,
    options: Options,
    stop: impl Future<Output = ()>,
) -> io::Result<()> {
    let mut workers = JoinSet::new();
    let routes = Server::new(models, options, &mut workers)?.routes();
    let connections = options.queue + SPARE_CONNECTIONS;
    aither_http::serve_until(listener, routes, connections, stop).await
}

#[cfg(test)]
mod tests;
