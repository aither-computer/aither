//! HTTP/1 transport for aither's local services. Hyper bounds the request
//! head; the body deadline covers *all* chunks, not just idle intervals.

use std::error::Error as _;
use std::future::{Future, pending};
use std::io;
use std::pin::pin;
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
use tokio::sync::watch;
use tokio::task::JoinSet;
use tokio::time::timeout;

/// Maximum request body, including when sent with chunked transfer encoding.
pub const MAX_BODY_BYTES: usize = 1 << 20;
const MAX_HEADER_BYTES: usize = 16 << 10;
const MAX_CONNECTIONS: usize = 32;
const READ_TIMEOUT: Duration = Duration::from_secs(5);
// Leave room for a notebook cell (120 seconds), request reads and the reply.
const CONNECTION_TIMEOUT: Duration = Duration::from_secs(140);
// The head and the body of a request can take 5 seconds each.
const DRAIN_TIMEOUT: Duration = Duration::from_secs(10);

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

async fn connection(
    stream: impl AsyncRead + AsyncWrite + Unpin,
    router: Router,
    mut stopping: watch::Receiver<bool>,
) {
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
    let mut conn = pin!(conn);
    let _ = timeout(CONNECTION_TIMEOUT, async {
        tokio::select! {
            _ = conn.as_mut() => return,
            _ = stopping.wait_for(|&stopping| stopping) => {}
        }
        // Close a connection without a request, or finish the request.
        conn.as_mut().graceful_shutdown();
        let _ = conn.await;
    })
    .await;
}

/// Serve an Axum router on a loopback listener. The request head (16 KiB,
/// 64 fields) and body (1 MiB) each have five seconds to arrive. Dropping
/// this future also closes its outstanding connections.
pub async fn serve(listener: TcpListener, router: Router) -> io::Result<()> {
    serve_until(listener, router, MAX_CONNECTIONS, pending()).await
}

/// As [`serve`], with a limit on open connections. More of them wait in the
/// backlog of the system. When `stop` completes, take no new connection, give
/// the open requests ten seconds to finish, and return.
pub async fn serve_until(
    listener: TcpListener,
    router: Router,
    max_connections: usize,
    stop: impl Future<Output = ()>,
) -> io::Result<()> {
    if !listener.local_addr()?.ip().is_loopback() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "aither services require a loopback listener",
        ));
    }
    let router = router.layer(middleware::from_fn(read_body));
    let (stopping, watch) = watch::channel(false);
    let mut connections = JoinSet::new();
    let mut stop = pin!(stop);
    loop {
        tokio::select! {
            () = &mut stop => break,
            Some(_) = connections.join_next() => {}
            accepted = listener.accept(), if connections.len() < max_connections => {
                let (stream, _) = match accepted {
                    Err(err) if err.kind() == io::ErrorKind::ConnectionAborted => continue,
                    result => result?,
                };
                connections.spawn(connection(stream, router.clone(), watch.clone()));
            }
        }
    }
    drop(listener);
    stopping.send_replace(true);
    let _ = timeout(DRAIN_TIMEOUT, async {
        while connections.join_next().await.is_some() {}
    })
    .await;
    Ok(())
}

#[cfg(test)]
mod tests;
