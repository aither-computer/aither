//! Cluster dashboard at `/` and an unauthenticated health check at `/health`.
//! The installer atomically replaces the facts CSV at each deploy. Read it
//! on each page request so a running console follows the latest deployment.

use std::io;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use axum::Router;
use axum::extract::State;
use axum::http::{StatusCode, Uri, header};
use axum::response::{Html, IntoResponse};
use axum::routing::get;
use tokio::fs;
use tokio::io::AsyncReadExt;
use tokio::net::TcpListener;
use tokio::time::timeout;

mod page;

const MAX_FACTS: u64 = 1024 * 1024;

struct Console {
    facts: PathBuf,
    token: Option<String>,
}

/// Serve the console on a local listener. `None` disables the token check:
/// use it only behind a proxy that authenticates users. Otherwise a request
/// without the configured token gets a redacted, read-only dashboard.
pub async fn serve(
    listener: TcpListener,
    facts: PathBuf,
    token: Option<String>,
) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    if token.as_deref() == Some("") {
        return Err(io::Error::new(io::ErrorKind::InvalidInput, "empty console token").into());
    }
    aither_http::serve(listener, routes(Console { facts, token })).await?;
    Ok(())
}

fn routes(console: Console) -> Router {
    Router::new()
        .route("/health", get(async || "ok"))
        .route("/", get(home))
        .with_state(Arc::new(console))
}

// None means no links or addresses. An empty suffix is the open proxy
// mode: never forward a token supplied by the visitor in that mode.
fn link_suffix(token: Option<&str>, query: &str) -> Option<String> {
    let Some(token) = token else {
        return Some(String::new());
    };
    let mut tokens = form_urlencoded::parse(query.as_bytes())
        .filter_map(|(name, value)| (name == "token").then_some(value));
    if tokens.next()?.as_ref() != token || tokens.next().is_some() {
        return None;
    }
    Some(
        form_urlencoded::Serializer::for_suffix(String::from("?"), 1)
            .append_pair("token", token)
            .finish(),
    )
}

async fn read_facts(path: &Path) -> io::Result<Vec<u8>> {
    let metadata = match fs::metadata(path).await {
        Ok(metadata) => metadata,
        // On a laptop without an installer there may be no cluster yet.
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(e),
    };
    if !metadata.is_file() || metadata.len() > MAX_FACTS {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut data = Vec::with_capacity(metadata.len() as usize + 1);
    fs::File::open(path)
        .await?
        .take(MAX_FACTS + 1)
        .read_to_end(&mut data)
        .await?;
    if data.len() as u64 > MAX_FACTS {
        return Err(io::ErrorKind::InvalidData.into());
    }
    Ok(data)
}

async fn home(
    State(console): State<Arc<Console>>,
    uri: Uri,
) -> Result<impl IntoResponse, (StatusCode, &'static str)> {
    let Ok(Ok(data)) = timeout(Duration::from_secs(3), read_facts(&console.facts)).await else {
        return Err((StatusCode::SERVICE_UNAVAILABLE, "cannot read cluster facts"));
    };
    let suffix = link_suffix(console.token.as_deref(), uri.query().unwrap_or(""));
    Ok((
        [
            (header::CACHE_CONTROL, "no-store"),
            (header::REFERRER_POLICY, "no-referrer"),
            (
                header::CONTENT_SECURITY_POLICY,
                "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
            ),
        ],
        Html(page::render(&data, suffix.as_deref())),
    ))
}

#[cfg(test)]
mod tests;
