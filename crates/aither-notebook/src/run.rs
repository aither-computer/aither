use std::env;
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWriteExt};
use tokio::process::Command;
use tokio::time::timeout;

use super::{Failure, Reply, book::Cell, secret};

const OUTPUT: u64 = 1024 * 1024;
const FAILED: Failure = (
    StatusCode::INTERNAL_SERVER_ERROR,
    "Could not run Python. Is python3 on PATH?",
);
const STOPPED: Failure = (
    StatusCode::UNPROCESSABLE_ENTITY,
    "Python stopped before the cell completed.",
);

#[derive(Serialize)]
pub(super) struct Report {
    cell: usize,
    stdout: String,
    stderr: String,
    #[serde(flatten)]
    status: Status,
}

#[derive(Deserialize, Serialize)]
struct Status {
    ok: bool,
    ms: u64,
    spot: Option<(usize, usize)>,
}

async fn read(pipe: impl AsyncRead + Unpin) -> Reply<String> {
    let mut data = Vec::new();
    pipe.take(OUTPUT + 1)
        .read_to_end(&mut data)
        .await
        .map_err(|_| FAILED)?;
    if data.len() as u64 > OUTPUT {
        return Err((
            StatusCode::PAYLOAD_TOO_LARGE,
            "Python output exceeded 1 MiB per stream.",
        ));
    }
    Ok(String::from_utf8(data)
        .unwrap_or_else(|e| String::from_utf8_lossy(e.as_bytes()).into_owned()))
}

// Killing only the interpreter leaves subprocesses running and holding pipes
// open. Keep the group guard alive even if the HTTP client disconnects.
#[cfg(unix)]
struct Group(rustix::process::Pid);

#[cfg(unix)]
impl Drop for Group {
    fn drop(&mut self) {
        use rustix::process::{Signal, kill_process_group};
        let _ = kill_process_group(self.0, Signal::KILL);
    }
}

pub(super) async fn execute(
    dir: &Path,
    file: &str,
    cells: &[Cell],
    selected: Option<usize>,
    deadline: Duration,
) -> Reply<Vec<Report>> {
    let cells = match selected {
        Some(k) if k < cells.len() && !cells[k].text => &cells[..=k],
        Some(_) => return Err((StatusCode::BAD_REQUEST, "Select a Python cell.")),
        None => cells,
    };
    let code: Vec<_> = cells
        .iter()
        .enumerate()
        .filter(|(_, c)| !c.text)
        .map(|(i, c)| (i, &c.source))
        .collect();
    if code.is_empty() {
        return Ok(Vec::new());
    }
    // Framing both pipes leaves real file descriptors for subprocess output.
    // A fresh delimiter prevents collisions with ordinary notebook contents.
    let marker = secret().map_err(|_| FAILED)?;
    let input = serde_json::to_vec(&(file, &code, &marker)).map_err(|_| FAILED)?;
    let exe = env::current_exe().map_err(|_| FAILED)?;
    let path = env::var_os("PATH").unwrap_or_default();
    let path = env::join_paths(
        exe.parent()
            .into_iter()
            .map(Path::to_owned)
            .chain(env::split_paths(&path)),
    )
    .map_err(|_| FAILED)?;
    let mut command = Command::new("python3");
    command
        .args(["-I", "-u", "-c", include_str!("runner.py")])
        .current_dir(dir)
        .env("PATH", path)
        .kill_on_drop(true)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    #[cfg(unix)]
    command.process_group(0);
    let mut child = command.spawn().map_err(|_| FAILED)?;
    #[cfg(unix)]
    let _group = Group(rustix::process::Pid::from_raw(child.id().unwrap() as i32).unwrap());
    let mut stdin = child.stdin.take().unwrap();
    let stdout = child.stdout.take().unwrap();
    let stderr = child.stderr.take().unwrap();
    let (out, err) = timeout(deadline, async {
        let send = async move { stdin.write_all(&input).await.map_err(|_| FAILED) };
        let (_, out, err) = tokio::try_join!(send, read(stdout), read(stderr))?;
        if !child.wait().await.map_err(|_| FAILED)?.success() {
            return Err(STOPPED);
        }
        Ok((out, err))
    })
    .await
    .map_err(|_| (StatusCode::GATEWAY_TIMEOUT, "Python run timed out."))??;
    let mut reports = Vec::new();
    let (mut out, mut err) = (out.as_str(), err.as_str());
    for (cell, _) in code {
        let (stdout, rest) = out.split_once(&marker).ok_or(STOPPED)?;
        let (json, rest) = rest.split_once('\n').ok_or(STOPPED)?;
        out = rest;
        let (stderr, rest) = err.split_once(&marker).ok_or(STOPPED)?;
        err = rest;
        let status: Status = serde_json::from_str(json).map_err(|_| STOPPED)?;
        let ok = status.ok;
        if selected.is_none_or(|k| cell == k) || !ok {
            reports.push(Report {
                cell,
                stdout: stdout.into(),
                stderr: stderr.into(),
                status,
            });
        }
        if !ok {
            break;
        }
    }
    Ok(reports)
}
