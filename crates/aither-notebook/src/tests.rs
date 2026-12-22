use std::fs;

use axum::body::Body;
use proptest::prelude::*;
use serde_json::Value;

use super::*;

fn server(dir: &std::path::Path, token: Option<&str>) -> Arc<Server> {
    Arc::new(Server {
        dir: dir.to_owned(),
        first: "example.py".into(),
        token: token.map(String::from),
        csrf: secret().unwrap(),
        jobs: Semaphore::new(1),
        files: Arc::new(Semaphore::new(1)),
    })
}

async fn save(
    server: &Arc<Server>,
    token: Option<&str>,
    origin: Option<&str>,
    csrf: &str,
) -> StatusCode {
    let mut req = Request::post("/save")
        .header("host", "127.0.0.1:8888")
        .header("x-csrf-token", csrf);
    if let Some(origin) = origin {
        req = req.header("origin", origin);
    }
    let params = Params {
        token: token.map(String::from),
        file: None,
        name: None,
        cell: None,
    };
    request(
        State(server.clone()),
        Query(params),
        req.body(Body::from("# %%\n42\n")).unwrap(),
    )
    .await
    .status()
}

#[tokio::test]
async fn writes_require_same_origin_and_csrf_even_behind_a_proxy() {
    let good = Some("http://127.0.0.1:8888");
    for token in [None, Some("only-me")] {
        let dir = tempfile::tempdir().unwrap();
        let s = server(dir.path(), token);
        let path = dir.path().join(&s.first);
        for origin in [
            None,
            Some("null"),
            Some("https://example.org"),
            Some("http://127.0.0.1:8889"),
        ] {
            assert_eq!(
                save(&s, token, origin, &s.csrf).await,
                StatusCode::FORBIDDEN
            );
        }
        assert_eq!(save(&s, token, good, "wrong").await, StatusCode::FORBIDDEN);
        if token.is_some() {
            assert_eq!(save(&s, None, good, &s.csrf).await, StatusCode::FORBIDDEN);
        }
        assert!(!path.exists());
        assert_eq!(save(&s, token, good, &s.csrf).await, StatusCode::NO_CONTENT);
        assert_eq!(
            book::save(&s, s.first.clone(), None).await.unwrap_err().0,
            StatusCode::CONFLICT
        );
        assert_eq!(fs::read_to_string(path).unwrap(), "# %%\n42\n");
    }
}

#[test]
fn dns_rebinding_and_ambiguous_origins_are_not_same_origin() {
    let mut headers = HeaderMap::new();
    for (host, allowed) in [
        ("bad.example", false),
        ("bad.exe.xyz.evil", false),
        ("vm.exe.xyz", true),
    ] {
        headers.insert("host", host.parse().unwrap());
        headers.insert("origin", format!("https://{host}").parse().unwrap());
        assert_eq!(same_origin(&headers, true, true), allowed);
        assert!(!same_origin(&headers, false, true));
    }
    headers.append("origin", "https://bad.example".parse().unwrap());
    assert!(!same_origin(&headers, true, true));
}

#[tokio::test]
async fn names_links_and_oversize_files_cannot_escape_or_be_overwritten() {
    for name in [
        "../x.py",
        "sub/x.py",
        "a\\x.py",
        ".hidden.py",
        "/x.py",
        "x.py/..",
        "x.PY",
        "x.py\0",
    ] {
        assert!(book::validate(name).is_err());
    }
    let dir = tempfile::tempdir().unwrap();
    let s = server(dir.path(), None);
    let path = dir.path().join(&s.first);
    let hidden = dir.path().join("private");
    fs::write(&hidden, "secret").unwrap();
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(&hidden, &path).unwrap();
        assert!(book::open(&s, s.first.clone(), "nonce").await.is_err());
        assert!(
            book::save(&s, s.first.clone(), Some("edited".into()))
                .await
                .is_err()
        );
        assert_eq!(fs::read_to_string(&hidden).unwrap(), "secret");
        fs::remove_file(&path).unwrap();
    }
    fs::write(&path, vec![b' '; MAX_BODY_BYTES + 1]).unwrap();
    assert_eq!(
        book::open(&s, s.first.clone(), "nonce")
            .await
            .unwrap_err()
            .0,
        StatusCode::PAYLOAD_TOO_LARGE
    );
    assert!(
        book::save(&s, s.first.clone(), Some("truncated".into()))
            .await
            .is_err()
    );
}

#[tokio::test]
async fn hostile_cell_text_round_trips_without_becoming_html() {
    let dir = tempfile::tempdir().unwrap();
    let s = server(dir.path(), None);
    let attack = "</script><script>alert('x')</script>";
    fs::write(
        dir.path().join(&s.first),
        format!("# %% [markdown]\n# {attack}\n"),
    )
    .unwrap();
    let html = book::open(&s, s.first.clone(), "nonce").await.unwrap();
    assert!(!html.contains(attack));
    let data = html
        .split_once("id=\"notebook\">")
        .unwrap()
        .1
        .split_once("</script>")
        .unwrap()
        .0;
    assert_eq!(
        serde_json::from_str::<Value>(data).unwrap()[2][0]["source"],
        attack
    );
}

proptest! {
    #[test]
    fn percent_markdown_preserves_blank_lines_and_markers(lines in prop::collection::vec("[^\r\n]{0,80}", 1..16)) {
        let mut book = String::from("x = 3\r\n\r\n# %% [md]\r\n");
        for line in &lines {
            book.push_str(if line.starts_with('%') { "#\\" } else if line.is_empty() { "#" } else { "# " });
            book.push_str(line);
            book.push_str("\r\n");
        }
        book.push_str("\r\n# %%\r\nx + 1\r\n");
        let cells = book::parse(&book).unwrap();
        prop_assert_eq!(cells.len(), 3);
        prop_assert_eq!(&cells[0].source, "x = 3");
        prop_assert!(cells[1].text);
        prop_assert_eq!(&cells[1].source, &lines.join("\n"));
        prop_assert_eq!(&cells[2].source, "x + 1");
    }
}

#[tokio::test]
async fn run_all_shares_scope_once_and_a_selected_cell_ignores_later_cells() {
    let dir = tempfile::tempdir().unwrap();
    let source = "# %%\nfrom pathlib import Path\np = Path('out')\np.open('a').write('x')\n\n# %% [markdown]\n# not Python\n\n# %%\nprint(Path(__file__).name)\np.read_text()\n\n# %%\n1 / 0\n\n# %%\nraise AssertionError()";
    let cells = book::parse(source).unwrap();
    let reports = run::execute(dir.path(), "book.py", &cells, None, RUN)
        .await
        .unwrap();
    let results = serde_json::to_value(reports).unwrap();
    assert_eq!(results.as_array().unwrap().len(), 3);
    assert_eq!(results[1]["stdout"], "book.py\n'x'\n");
    assert_eq!(results[2]["spot"], serde_json::json!([3, 1]));
    let selected = run::execute(dir.path(), "book.py", &cells, Some(2), RUN)
        .await
        .unwrap();
    let results = serde_json::to_value(selected).unwrap();
    assert_eq!(results.as_array().unwrap().len(), 1);
    assert_eq!(results[0]["stdout"], "book.py\n'xx'\n");
}

#[tokio::test]
async fn exiting_a_cell_reports_its_location_and_stops_the_notebook() {
    let dir = tempfile::tempdir().unwrap();
    let cells = book::parse("# %%\nimport sys\nsys.exit(4)\n# %%\nprint('unreachable')").unwrap();
    let reports = run::execute(dir.path(), "book.py", &cells, None, RUN)
        .await
        .unwrap();
    let results = serde_json::to_value(reports).unwrap();
    assert_eq!(results.as_array().unwrap().len(), 1);
    assert_eq!(results[0]["ok"], false);
    assert_eq!(results[0]["spot"], serde_json::json!([0, 2]));
    assert!(
        results[0]["stderr"]
            .as_str()
            .unwrap()
            .contains("SystemExit: 4")
    );
}

#[tokio::test]
async fn python_is_bounded_in_time_and_output() {
    let dir = tempfile::tempdir().unwrap();
    for (source, deadline, expected) in [
        (
            "import time; time.sleep(60)",
            Duration::from_millis(100),
            StatusCode::GATEWAY_TIMEOUT,
        ),
        (
            "print('x' * 1100000)",
            Duration::from_secs(5),
            StatusCode::PAYLOAD_TOO_LARGE,
        ),
    ] {
        let cells = book::parse(source).unwrap();
        let result = run::execute(dir.path(), "book.py", &cells, None, deadline).await;
        assert!(matches!(result, Err((status, _)) if status == expected));
    }
}
