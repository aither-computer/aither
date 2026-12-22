//! A local editor for percent-format Python notebooks. Running a notebook
//! executes trusted code with the permissions of the server, not in a sandbox.

mod book;
mod run;
#[cfg(test)]
mod tests;

use std::io;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use aither_http::MAX_BODY_BYTES;
use axum::body::to_bytes;
use axum::extract::{Query, Request, State};
use axum::http::{HeaderMap, Method, StatusCode, header, uri::Authority};
use axum::response::{Html, IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use serde::Deserialize;
use tokio::net::TcpListener;
use tokio::sync::Semaphore;
const RUN: Duration = Duration::from_secs(120);
type Failure = (StatusCode, &'static str);
type Reply<T> = Result<T, Failure>;

struct Server {
    dir: PathBuf,
    first: String,
    token: Option<String>,
    csrf: String,
    jobs: Semaphore,
    files: Arc<Semaphore>,
}

/// The percent-file parser, for `fuzz/fuzz_targets/notebook.rs` only.
#[cfg(fuzzing)]
pub fn fuzz_parse(source: &str) {
    if let Ok(cells) = book::parse(source) {
        assert!(!cells.is_empty() && cells.len() <= 1024);
    }
}

fn secret() -> io::Result<String> {
    let mut bytes = [0; 32];
    getrandom::fill(&mut bytes).map_err(io::Error::other)?;
    Ok(bytes.iter().fold(String::with_capacity(64), |mut s, b| {
        use std::fmt::Write;
        write!(s, "{b:02x}").unwrap();
        s
    }))
}

/// Serve notebooks beside `file` on a loopback listener. A missing file is
/// created on its first save. Only pass `None` for `token` behind an
/// authenticating proxy that preserves the external Host and Origin.
pub async fn serve(
    listener: TcpListener,
    file: PathBuf,
    token: Option<String>,
) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    if token.as_deref() == Some("") {
        return Err("use a nonempty notebook token".into());
    }
    let first = file
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or_default();
    book::validate(first).map_err(|(_, message)| message)?;
    let dir = std::path::absolute(&file)?.parent().unwrap().to_owned();
    let state = Arc::new(Server {
        dir,
        first: first.to_owned(),
        token,
        csrf: secret()?,
        jobs: Semaphore::new(4),
        files: Arc::new(Semaphore::new(8)),
    });
    let app = Router::new()
        .route("/", get(request))
        .route("/new", post(request))
        .route("/save", post(request))
        .route("/cells", post(request))
        .route("/run", post(request))
        .with_state(state);
    aither_http::serve(listener, app).await?;
    Ok(())
}

#[derive(Deserialize)]
struct Params {
    token: Option<String>,
    file: Option<String>,
    name: Option<String>,
    cell: Option<usize>,
}

fn one<'a>(headers: &'a HeaderMap, key: &str) -> Option<&'a str> {
    let mut values = headers.get_all(key).iter();
    let value = values.next()?.to_str().ok()?;
    values.next().is_none().then_some(value)
}

// Matching Origin alone does not stop DNS rebinding. The local service is
// only addressed via loopback, or via exe.dev's authenticated HTTPS proxy.
fn same_origin(headers: &HeaderMap, open: bool, writing: bool) -> bool {
    let Some(host) = one(headers, "host") else {
        return false;
    };
    let Ok(authority) = host.parse::<Authority>() else {
        return false;
    };
    if host.contains('@') || host.ends_with(':') {
        return false;
    }
    let local = matches!(authority.host(), "localhost" | "127.0.0.1" | "[::1]");
    if !(local || open && authority.host().ends_with(".exe.xyz")) {
        return false;
    }
    if !writing && !headers.contains_key(header::ORIGIN) {
        return true;
    }
    let Some(origin) = one(headers, "origin") else {
        return false;
    };
    origin.strip_prefix("https://") == Some(host)
        || (local && origin.strip_prefix("http://") == Some(host))
}

async fn request(
    State(server): State<Arc<Server>>,
    Query(params): Query<Params>,
    req: Request,
) -> Response {
    let mut response = dispatch(server, params, req).await.into_response();
    let h = response.headers_mut();
    h.insert(header::CACHE_CONTROL, "no-store".parse().unwrap());
    h.insert(header::REFERRER_POLICY, "no-referrer".parse().unwrap());
    h.insert(header::X_CONTENT_TYPE_OPTIONS, "nosniff".parse().unwrap());
    response
}

async fn dispatch(server: Arc<Server>, params: Params, req: Request) -> Reply<Response> {
    let writing = req.method() == Method::POST;
    if !same_origin(req.headers(), server.token.is_none(), writing) {
        return Err((StatusCode::FORBIDDEN, "Invalid notebook Host or Origin."));
    }
    if server.token.is_some() && server.token != params.token {
        return Err((
            StatusCode::FORBIDDEN,
            "Open the address printed by the notebook server.",
        ));
    }
    if writing && one(req.headers(), "x-csrf-token") != Some(&server.csrf) {
        return Err((
            StatusCode::FORBIDDEN,
            "Invalid CSRF token. Reopen the notebook.",
        ));
    }
    let file = params.file.unwrap_or_else(|| server.first.clone());
    book::validate(&file)?;
    if !writing {
        let nonce =
            secret().map_err(|_| (StatusCode::INTERNAL_SERVER_ERROR, "Randomness unavailable."))?;
        let page = book::open(&server, file, &nonce).await?;
        let policy = format!(
            "default-src 'none'; script-src 'nonce-{nonce}'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
        );
        return Ok(([(header::CONTENT_SECURITY_POLICY, policy)], Html(page)).into_response());
    }
    let (parts, body) = req.into_parts();
    let bytes = to_bytes(body, MAX_BODY_BYTES)
        .await
        .map_err(|_| (StatusCode::PAYLOAD_TOO_LARGE, "Notebook exceeds 1 MiB."))?;
    let source = std::str::from_utf8(&bytes)
        .map_err(|_| (StatusCode::BAD_REQUEST, "Notebook must be UTF-8."))?;
    match parts.uri.path() {
        "/new" => {
            let name = params.name.unwrap_or_default();
            book::validate(&name)?;
            book::save(&server, name, None).await?;
        }
        "/save" => {
            book::parse(source)?;
            book::save(&server, file, Some(bytes)).await?;
        }
        "/cells" => return Ok(Json(book::parse(source)?).into_response()),
        "/run" => {
            let _slot = server.jobs.try_acquire().map_err(|_| {
                (
                    StatusCode::TOO_MANY_REQUESTS,
                    "All Python workers are busy.",
                )
            })?;
            let cells = book::parse(source)?;
            let reports = run::execute(&server.dir, &file, &cells, params.cell, RUN).await?;
            return Ok(Json(reports).into_response());
        }
        _ => unreachable!(),
    }
    Ok(StatusCode::NO_CONTENT.into_response())
}
