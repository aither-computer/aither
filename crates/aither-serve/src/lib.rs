//! Serve one recorded classifier. `GET /health` returns `ok`, `GET /`
//! describes the model and `POST /predict` accepts headerless CSV rows.

use std::borrow::Cow;
use std::io;
use std::sync::Arc;

pub use aither_http::MAX_BODY_BYTES;
use aither_track::Run;
use axum::extract::State;
use axum::http::{StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use bytes::{BufMut, Bytes};
use serde::ser::{Error as _, SerializeSeq};
use serde::{Serialize, Serializer};
use tokio::net::TcpListener;

const MAX_REPLY_BYTES: usize = 4 << 20;

/// A rejected request or failed prediction. Its display text is the same
/// message returned in the HTTP response's `error` field.
#[derive(Debug, Serialize, thiserror::Error)]
#[error("{error}")]
pub struct Error {
    #[serde(skip)]
    status: StatusCode,
    error: Cow<'static, str>,
}

impl Error {
    fn new(status: StatusCode, message: impl Into<Cow<'static, str>>) -> Self {
        Self {
            status,
            error: message.into(),
        }
    }
}

impl IntoResponse for Error {
    fn into_response(self) -> Response {
        (self.status, Json(self)).into_response()
    }
}

fn encode(value: &impl Serialize) -> Result<Bytes, Error> {
    let mut output = Vec::new();
    // Stop serialization at the limit, not after allocating an entire batch.
    let writer = (&mut output).limit(MAX_REPLY_BYTES - 1).writer();
    serde_json::to_writer(writer, value).map_err(|err| {
        if err.is_io() {
            Error::new(StatusCode::PAYLOAD_TOO_LARGE, "JSON reply exceeds 4 MiB")
        } else {
            Error::new(StatusCode::BAD_REQUEST, err.to_string())
        }
    })?;
    output.push(b'\n');
    Ok(output.into())
}

fn name(run: &Run, index: usize) -> Cow<'_, str> {
    match run.classes.get(index) {
        Some(label) => Cow::Borrowed(label),
        None => Cow::Owned(index.to_string()),
    }
}

struct Classes<'a>(&'a Run);

impl Serialize for Classes<'_> {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let run = self.0;
        serializer.collect_seq((0..run.model.classes()).map(|i| name(run, i)))
    }
}

#[derive(Serialize)]
struct Prediction<'a> {
    class: u32,
    name: Cow<'a, str>,
    probabilities: Vec<f32>,
}

struct Predictions<'a> {
    run: &'a Run,
    body: &'a [u8],
}

// Parse, classify and serialize one row at a time. Even a short CSV row can
// expand into thousands of probabilities. No partial reply reaches a client.
impl Serialize for Predictions<'_> {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut output = serializer.serialize_seq(None)?;
        let mut csv = csv::ReaderBuilder::new()
            .has_headers(false)
            .flexible(true)
            .from_reader(self.body);
        let mut record = csv::StringRecord::new();
        let mut values = Vec::new();
        let mut row = 1;
        let width = self.run.model.features();
        while csv
            .read_record(&mut record)
            .map_err(|_| S::Error::custom(format_args!("row {row} is not valid UTF-8 CSV")))?
        {
            if record.len() != width {
                return Err(S::Error::custom(format_args!(
                    "row {row} has {} features; the model takes {width}",
                    record.len()
                )));
            }
            values.clear();
            for field in &record {
                let number = field
                    .trim()
                    .parse::<f32>()
                    .ok()
                    .filter(|n| n.is_finite())
                    .ok_or_else(|| {
                        S::Error::custom(format_args!("row {row} has a value that is not a number"))
                    })?;
                values.push(number);
            }
            let (class, probabilities) = self
                .run
                .model
                .classify(&values)
                .map_err(|err| S::Error::custom(format_args!("the model: {err}")))?;
            output.serialize_element(&Prediction {
                class,
                name: name(self.run, class as usize),
                probabilities,
            })?;
            row += 1;
        }
        if row == 1 {
            return Err(S::Error::custom(
                "the body has no rows: send one row of features on each line, for example 5.1,3.5,1.4,0.2",
            ));
        }
        output.end()
    }
}

/// Classify headerless CSV in model feature order, returning newline-terminated
/// JSON with `run` and `predictions`. Rejects inputs over 1 MiB, non-finite
/// features, empty batches, wrong row widths and replies over 4 MiB.
pub fn predict(run: &Run, body: &[u8]) -> Result<Bytes, Error> {
    #[derive(Serialize)]
    struct Reply<'a> {
        run: &'a str,
        predictions: Predictions<'a>,
    }
    if body.len() > MAX_BODY_BYTES {
        return Err(Error::new(
            StatusCode::PAYLOAD_TOO_LARGE,
            "request body exceeds 1 MiB",
        ));
    }
    encode(&Reply {
        run: &run.id,
        predictions: Predictions { run, body },
    })
}

fn json(bytes: Bytes) -> impl IntoResponse {
    ([(header::CONTENT_TYPE, "application/json")], bytes)
}

async fn post_predict(
    State(run): State<Arc<Run>>,
    body: Bytes,
) -> Result<impl IntoResponse, Error> {
    // CPU-bound batches must not delay the other sockets' read deadlines.
    let reply = tokio::task::spawn_blocking(move || predict(&run, &body))
        .await
        .map_err(|_| Error::new(StatusCode::INTERNAL_SERVER_ERROR, "prediction failed"))??;
    Ok(json(reply))
}

async fn not_found() -> Error {
    Error::new(
        StatusCode::NOT_FOUND,
        "not found: use GET /health, GET / or POST /predict",
    )
}

/// Serve a loaded run on a loopback listener. The model is shared by all
/// requests; the metadata returned by `GET /` is encoded once at startup.
pub async fn serve(listener: TcpListener, run: Run) -> io::Result<()> {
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
    let router = Router::new()
        .route("/health", get(|| async { "ok" }))
        .route("/", get(move || async move { json(metadata) }))
        .route("/predict", post(post_predict))
        .fallback(not_found)
        .method_not_allowed_fallback(not_found)
        .with_state(Arc::new(run));
    aither_http::serve(listener, router).await
}

#[cfg(test)]
mod tests;
