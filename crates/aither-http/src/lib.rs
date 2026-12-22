//! HTTP/1 transport for aither's local services. Hyper bounds the request
//! head; the body deadline covers *all* chunks, not just idle intervals.

use std::error::Error as _;
use std::io;
use std::time::Duration;

use axum::body::{Body, HttpBody, to_bytes};
use axum::extract::Request;
use axum::http::StatusCode;
use axum::middleware::{self, Next};
use axum::response::Response;
use axum::{Json, Router};
use http_body_util::LengthLimitError;
use hyper::server::conn::http1;
use hyper_util::rt::{TokioIo, TokioTimer};
use hyper_util::service::TowerToHyperService;
use serde::Serialize;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::net::TcpListener;
use tokio::task::JoinSet;
use tokio::time::timeout;

/// Maximum request body, including when sent with chunked transfer encoding.
pub const MAX_BODY_BYTES: usize = 1 << 20;
const MAX_HEADER_BYTES: usize = 16 << 10;
const MAX_CONNECTIONS: usize = 32;
const READ_TIMEOUT: Duration = Duration::from_secs(5);
// Leave room for a notebook cell (120 seconds), request reads and the reply.
const CONNECTION_TIMEOUT: Duration = Duration::from_secs(140);

#[derive(Serialize)]
struct Rejection {
    error: &'static str,
}

async fn read_body(
    request: Request,
    next: Next,
) -> Result<Response, (StatusCode, Json<Rejection>)> {
    let reject = |code, error| (code, Json(Rejection { error }));
    let too_large = || reject(StatusCode::PAYLOAD_TOO_LARGE, "request body exceeds 1 MiB");
    if request.body().size_hint().lower() > MAX_BODY_BYTES as u64 {
        return Err(too_large());
    }
    if request.body().is_end_stream() {
        return Ok(next.run(request).await);
    }
    let (parts, body) = request.into_parts();
    let bytes = timeout(READ_TIMEOUT, to_bytes(body, MAX_BODY_BYTES))
        .await
        .map_err(|_| reject(StatusCode::REQUEST_TIMEOUT, "request body timed out"))?
        .map_err(|err| {
            if err.source().is_some_and(|e| e.is::<LengthLimitError>()) {
                too_large()
            } else {
                reject(StatusCode::BAD_REQUEST, "could not read request body")
            }
        })?;
    Ok(next
        .run(Request::from_parts(parts, Body::from(bytes)))
        .await)
}

async fn connection(stream: impl AsyncRead + AsyncWrite + Unpin, router: Router) {
    // One request per connection. Malformed requests, expired deadlines and
    // disconnected clients end only this connection, never the accept loop.
    let conn = http1::Builder::new()
        .keep_alive(false)
        .max_headers(64)
        .max_header_size(MAX_HEADER_BYTES)
        .max_buf_size(MAX_HEADER_BYTES)
        .timer(TokioTimer::new())
        .header_read_timeout(READ_TIMEOUT)
        .serve_connection(TokioIo::new(stream), TowerToHyperService::new(router));
    let _ = timeout(CONNECTION_TIMEOUT, conn).await;
}

/// Serve an Axum router on a loopback listener. The request head (16 KiB,
/// 64 fields) and body (1 MiB) each have five seconds to arrive. Dropping
/// this future also closes its outstanding connections.
pub async fn serve(listener: TcpListener, router: Router) -> io::Result<()> {
    if !listener.local_addr()?.ip().is_loopback() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "aither services require a loopback listener",
        ));
    }
    let router = router.layer(middleware::from_fn(read_body));
    let mut connections = JoinSet::new();
    loop {
        if connections.len() == MAX_CONNECTIONS {
            connections.join_next().await;
        }
        let (stream, _) = match listener.accept().await {
            Err(err) if err.kind() == io::ErrorKind::ConnectionAborted => continue,
            result => result?,
        };
        connections.spawn(connection(stream, router.clone()));
    }
}

#[cfg(test)]
mod tests;
