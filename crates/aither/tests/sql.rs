//! `aither sql` as a user runs it.
use std::process::{Command, Output};

const IRIS: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../examples/iris.csv");

fn sql(args: &[&str]) -> Output {
    let mut command = Command::new(env!("CARGO_BIN_EXE_aither"));
    command.arg("sql").args(args).output().unwrap()
}

fn text(output: Output) -> String {
    let error = String::from_utf8_lossy(&output.stderr);
    assert!(output.status.success(), "{error}");
    String::from_utf8(output.stdout).unwrap()
}

#[test]
fn prints_tables_csv_and_json() {
    let query = r#"SELECT target, max("petal width (cm)") AS widest FROM iris GROUP BY target ORDER BY widest"#;
    let table = text(sql(&[query, IRIS]));
    assert!(table.contains("| Iris-setosa     | 0.6    |"), "{table}");
    assert_eq!(
        text(sql(&[query, IRIS, "--format", "csv"])),
        "target,widest\nIris-setosa,0.6\nIris-versicolor,1.8\nIris-virginica,2.5\n"
    );
    let flowers = format!("flowers={IRIS}");
    let one = "SELECT count(*) AS n FROM flowers";
    assert_eq!(
        text(sql(&[one, &flowers, "--format", "json"])),
        "{\"n\":150}\n"
    );
    let none = "SELECT target FROM iris WHERE target = 'x'";
    assert_eq!(text(sql(&[none, IRIS, "--format", "csv"])), "target\n");
}

#[test]
fn a_query_result_trains_a_model() {
    let dir = tempfile::tempdir().unwrap();
    let csv = dir.path().join("large.csv");
    let two = "SELECT * FROM iris WHERE target <> 'Iris-setosa'";
    std::fs::write(&csv, text(sql(&[two, IRIS, "--format", "csv"]))).unwrap();
    let output = Command::new(env!("CARGO_BIN_EXE_aither"))
        .args(["run", "--test", "20", "--runs"])
        .args([dir.path(), &csv])
        .output()
        .unwrap();
    let run: serde_json::Value = serde_json::from_str(&text(output)).unwrap();
    assert_eq!(run["classes"].as_array().unwrap().len(), 2);
    assert_eq!(run["train_rows"], 80);
}

#[test]
fn reports_bad_queries_and_files() {
    let missing = "/nonexistent/iris.csv";
    for args in [
        ["SELECT nope FROM iris", IRIS],
        ["DROP TABLE iris", IRIS],
        ["SELECT 1", missing],
    ] {
        let output = sql(&args);
        assert_eq!(output.status.code(), Some(1));
        assert!(output.stdout.is_empty());
        assert!(output.stderr.starts_with(b"aither: "));
    }
}

#[cfg(target_os = "linux")]
#[test]
fn a_full_disk_is_an_error_in_every_format() {
    for format in ["table", "csv", "json"] {
        let status = Command::new(env!("CARGO_BIN_EXE_aither"))
            .args(["sql", "SELECT * FROM iris", IRIS, "--format", format])
            .stdout(std::fs::File::create("/dev/full").unwrap())
            .status()
            .unwrap();
        assert_eq!(status.code(), Some(1), "{format}");
    }
}
