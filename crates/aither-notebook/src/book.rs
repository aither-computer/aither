use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::Path;
use std::time::Duration;

use axum::body::Bytes;
use axum::http::StatusCode;
use serde::Serialize;
use tempfile::NamedTempFile;
use tokio::time::timeout;

use super::{Failure, MAX_BODY_BYTES, Reply, Server};

const START: &str = "# %% [markdown]\n# # A new notebook\n#\n# Write Python in code cells. Press **Shift+Enter** to run a cell\n# with all the code above it. Double-click text to edit it.\n\n# %%\ndef double(x):\n    return x * 2\n\ndouble(21)\n";
const IO_ERROR: Failure = (StatusCode::INTERNAL_SERVER_ERROR, "Notebook I/O failed.");
const TOO_BIG: Failure = (StatusCode::PAYLOAD_TOO_LARGE, "Notebook exceeds 1 MiB.");

#[derive(Debug, Serialize)]
pub(super) struct Cell {
    pub text: bool,
    pub source: String,
}

/// The editor writes one blank separator between cells. Remove only that
/// separator: blank lines in triple-quoted strings and line numbers matter.
pub(super) fn parse(source: &str) -> Reply<Vec<Cell>> {
    let mut cells = Vec::new();
    let mut cell = Cell {
        text: false,
        source: String::new(),
    };
    let mut marked = false;
    for line in source.lines() {
        if let Some(mark) = line.strip_prefix("# %%") {
            if marked || !cell.source.trim().is_empty() {
                if cell.source.ends_with("\n\n") {
                    cell.source.pop();
                }
                cell.source.pop();
                cells.push(cell);
                if cells.len() == 1024 {
                    return Err((StatusCode::PAYLOAD_TOO_LARGE, "Limit: 1024 cells."));
                }
            }
            marked = true;
            cell = Cell {
                text: mark.contains("[markdown]") || mark.contains("[md]"),
                source: String::new(),
            };
        } else {
            let line = if cell.text {
                line.strip_prefix("# ")
                    .or_else(|| line.strip_prefix("#\\"))
                    .or_else(|| line.strip_prefix('#'))
                    .unwrap_or(line)
            } else {
                line
            };
            cell.source.push_str(line);
            cell.source.push('\n');
        }
    }
    cell.source.pop();
    cells.push(cell);
    Ok(cells)
}

pub(super) fn validate(name: &str) -> Reply<()> {
    if name.ends_with(".py")
        && !name.starts_with('.')
        && name.len() <= 255
        && name
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || b"-_.".contains(&c))
    {
        Ok(())
    } else {
        Err((
            StatusCode::BAD_REQUEST,
            "Use a .py name with letters, digits, -, _ and .; no leading dot.",
        ))
    }
}

// Hold the permit in the blocking job itself: timing out a caller cannot
// cancel an in-progress filesystem syscall on an unresponsive mount.
async fn disk<T: Send + 'static>(
    server: &Server,
    f: impl FnOnce(&Path) -> Reply<T> + Send + 'static,
) -> Reply<T> {
    let permit = server
        .files
        .clone()
        .try_acquire_owned()
        .map_err(|_| (StatusCode::SERVICE_UNAVAILABLE, "Notebook directory busy."))?;
    let dir = server.dir.clone();
    let task = tokio::task::spawn_blocking(move || {
        let _permit = permit;
        f(&dir)
    });
    timeout(Duration::from_secs(5), task)
        .await
        .map_err(|_| (StatusCode::GATEWAY_TIMEOUT, "Notebook I/O timed out."))?
        .map_err(|_| IO_ERROR)?
}

fn regular(meta: &fs::Metadata) -> Reply<()> {
    #[cfg(unix)]
    use std::os::unix::fs::MetadataExt;
    #[cfg(unix)]
    let linked = meta.nlink() != 1;
    #[cfg(not(unix))]
    let linked = meta.is_symlink();
    if !meta.is_file() || linked {
        return Err((
            StatusCode::FORBIDDEN,
            "Expected a regular notebook file, not a link or device.",
        ));
    }
    if meta.len() > MAX_BODY_BYTES as u64 {
        return Err(TOO_BIG);
    }
    Ok(())
}

fn exists(path: &Path) -> Reply<bool> {
    match path.symlink_metadata() {
        Ok(meta) => regular(&meta).map(|()| true),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(false),
        Err(_) => Err(IO_ERROR),
    }
}

fn load(path: &Path) -> Reply<Vec<Cell>> {
    if !exists(path)? {
        return parse(START);
    }
    let mut options = File::options();
    options.read(true);
    #[cfg(unix)]
    {
        use rustix::fs::OFlags;
        use std::os::unix::fs::OpenOptionsExt;
        options.custom_flags((OFlags::NOFOLLOW | OFlags::NONBLOCK).bits() as i32);
    }
    let file = options.open(path).map_err(|_| IO_ERROR)?;
    regular(&file.metadata().map_err(|_| IO_ERROR)?)?;
    let mut source = String::new();
    file.take(MAX_BODY_BYTES as u64 + 1)
        .read_to_string(&mut source)
        .map_err(|_| {
            (
                StatusCode::UNPROCESSABLE_ENTITY,
                "Cannot read notebook as UTF-8.",
            )
        })?;
    if source.len() > MAX_BODY_BYTES {
        return Err(TOO_BIG);
    }
    parse(&source)
}

pub(super) async fn open(server: &Server, file: String, nonce: &str) -> Reply<String> {
    let data = disk(server, move |dir| {
        let cells = load(&dir.join(&file))?;
        let mut names = vec![file.clone()];
        for (n, entry) in fs::read_dir(dir).map_err(|_| IO_ERROR)?.enumerate() {
            if n >= 10_000 {
                return Err((StatusCode::PAYLOAD_TOO_LARGE, "Too many directory entries."));
            }
            let entry = entry.map_err(|_| IO_ERROR)?;
            let Ok(name) = entry.file_name().into_string() else {
                continue;
            };
            if name != file
                && validate(&name).is_ok()
                && entry.file_type().map_err(|_| IO_ERROR)?.is_file()
            {
                names.push(name);
            }
        }
        names.sort_unstable();
        serde_json::to_string(&(file, names, cells)).map_err(|_| IO_ERROR)
    })
    .await?;
    // A script element ends at </script> even with type=application/json.
    Ok(format!(
        include_str!("page.html.in"),
        style = include_str!("system.css"),
        icon = include_str!("icon.svg"),
        script = include_str!("editor.js"),
        csrf = server.csrf,
        nonce = nonce,
        data = data.replace('<', "\\u003c"),
    ))
}

pub(super) async fn save(server: &Server, name: String, body: Option<Bytes>) -> Reply<()> {
    disk(server, move |dir| {
        let path = dir.join(name);
        let replace = body.is_some() && exists(&path)?;
        let mut tmp = NamedTempFile::new_in(dir).map_err(|_| IO_ERROR)?;
        tmp.write_all(body.as_deref().unwrap_or(START.as_bytes()))
            .map_err(|_| IO_ERROR)?;
        tmp.as_file().sync_all().map_err(|_| IO_ERROR)?;
        // Rename rather than truncate. Never follow a swapped-out symlink
        // or overwrite another editor's concurrent creation on the first save.
        if replace {
            tmp.persist(path).map_err(|_| IO_ERROR)?;
        } else {
            tmp.persist_noclobber(path)
                .map_err(|e| match e.error.kind() {
                    io::ErrorKind::AlreadyExists => {
                        (StatusCode::CONFLICT, "That notebook already exists.")
                    }
                    _ => IO_ERROR,
                })?;
        }
        Ok(())
    })
    .await
}
