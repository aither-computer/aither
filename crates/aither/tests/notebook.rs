//! A cell runs in the directory of its notebook, wherever the server starts.
//! So a path in a notebook means the same as in Jupyter. Needs `python3`.
use std::fs;
use std::path::Path;

mod common;
use common::{Server, aither};
use serde_json::Value;

const CELL: &str = "\
# %%
import csv, os
with open('flowers.csv', newline='') as data:
    print([row['name'] for row in csv.DictReader(data)])
import helper
print(helper.answer, os.getcwd())
";

/// Start the notebook server in `start`, run `CELL` and return its output.
fn run_cell(start: &Path, file: &Path) -> String {
    let server = Server::start(aither().current_dir(start).arg("notebook").arg(file));
    let (status, page) = server.request(&format!("GET {}", server.path), "", b"");
    assert_eq!(status, 200, "{page}");
    let (_, rest) = page.split_once("data-csrf=\"").unwrap();
    let headers = format!(
        "Origin: http://{}\r\nX-CSRF-Token: {}\r\n",
        server.addr,
        rest.split('"').next().unwrap()
    );
    let route = format!("POST /run{}", server.path.trim_start_matches('/'));
    let (status, body) = server.request(&route, &headers, CELL.as_bytes());
    assert_eq!(status, 200, "{body}");
    let reports: Value = serde_json::from_str(&body).unwrap();
    assert_eq!(reports[0]["ok"], true, "{body}");
    reports[0]["stdout"].as_str().unwrap().into()
}

#[test]
fn a_csv_beside_the_notebook_loads_from_any_start_directory() {
    let root = tempfile::tempdir().unwrap();
    // The interpreter prints its directory without symbolic links.
    let root = root.path().canonicalize().unwrap();
    let books = root.join("work/notebooks");
    let elsewhere = root.join("elsewhere");
    fs::create_dir_all(&books).unwrap();
    fs::create_dir(&elsewhere).unwrap();
    fs::write(books.join("flowers.csv"), "name\niris\nrose\n").unwrap();
    fs::write(books.join("helper.py"), "answer = 42\n").unwrap();
    // Wrong files of the same name where the server starts.
    for start in [&root, &elsewhere] {
        fs::write(start.join("flowers.csv"), "name\nwrong\n").unwrap();
        fs::write(start.join("helper.py"), "answer = 0\n").unwrap();
    }

    let expected = format!("['iris', 'rose']\n42 {}\n", books.display());
    for (start, file) in [
        (&root, "work/notebooks/book.py".into()),
        (&elsewhere, "../work/notebooks/book.py".into()),
        (&elsewhere, books.join("book.py")),
        (&books, "book.py".into()),
    ] {
        assert_eq!(run_cell(start, &file), expected, "{}", start.display());
    }
}
