//! SQL over real files, and the limits on what a query may touch.

use std::fs::File;
use std::path::{Path, PathBuf};

use aither_data::{Error, Files, Frame};
use arrow::array::{Float64Array, Int64Array};
use datafusion::parquet::arrow::ArrowWriter;

fn iris() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/iris.csv")
}

#[tokio::test]
async fn iris_means_agree_with_the_frame() {
    let files = Files::new();
    files.add("iris", &iris()).await.unwrap();
    let result = files
        .sql(
            r#"SELECT target, count(*) AS n, avg("petal length (cm)") AS mean
               FROM iris GROUP BY target ORDER BY mean"#,
        )
        .await
        .unwrap();
    let species = result.codes("target").unwrap();
    assert_eq!(
        species.names,
        ["Iris-setosa", "Iris-versicolor", "Iris-virginica"]
    );
    let batch = result.batch();
    let counts = batch["n"].as_any().downcast_ref::<Int64Array>().unwrap();
    assert_eq!(counts.values(), &[50, 50, 50]);

    let frame = Frame::read_csv(&std::fs::read(iris()).unwrap()).unwrap();
    let petals = frame.tensor(&["petal length (cm)"]).unwrap();
    let petals = petals.data().typed_data::<f32>();
    let means = batch["mean"]
        .as_any()
        .downcast_ref::<Float64Array>()
        .unwrap();
    for (rows, mean) in petals.chunks(50).zip(means.values()) {
        let expected = rows.iter().map(|&x| f64::from(x)).sum::<f64>() / 50.;
        // The frame rounds each decimal to f32; the sums are otherwise exact
        // far below that error.
        assert!(
            (expected - mean).abs() < 7. * f64::from(f32::EPSILON),
            "{expected} {mean}"
        );
    }
}

#[tokio::test]
async fn joins_csv_with_parquet() {
    let dir = tempfile::tempdir().unwrap();
    let names =
        Frame::read_csv(b"species,colour\nIris-setosa,blue\nIris-virginica,violet\n").unwrap();
    let path = dir.path().join("Colours.PARQUET");
    let mut writer =
        ArrowWriter::try_new(File::create(&path).unwrap(), names.batch().schema(), None).unwrap();
    writer.write(names.batch()).unwrap();
    writer.close().unwrap();

    let files = Files::new();
    files.add("iris", &iris()).await.unwrap();
    files.add("colours", &path).await.unwrap();
    let joined = files
        .sql("SELECT colour, count(*) AS n FROM iris JOIN colours ON target = species GROUP BY colour ORDER BY colour")
        .await
        .unwrap();
    assert_eq!(joined.codes("colour").unwrap().names, ["blue", "violet"]);
    assert_eq!(
        joined.tensor(&["n"]).unwrap().data().typed_data::<f32>(),
        &[50., 50.]
    );
}

#[tokio::test]
async fn a_late_value_or_newline_does_not_break_a_query() {
    let dir = tempfile::tempdir().unwrap();
    // Longer than the sample DataFusion takes by default, and split over
    // several partitions.
    let mut csv = String::from("id,note\n");
    for id in 0..5000 {
        csv += &format!("{id},\"line\nbreak\"\n");
    }
    csv += "last,end\n";
    let path = dir.path().join("late.csv");
    std::fs::write(&path, csv).unwrap();
    let files = Files::new();
    files.add("late", &path).await.unwrap();
    let result = files
        .sql(
            "SELECT count(*) AS n, max(id) AS id FROM late WHERE id = 'last' OR note LIKE '%break'",
        )
        .await
        .unwrap();
    assert_eq!(
        result.tensor(&["n"]).unwrap().data().typed_data::<f32>(),
        &[5001.]
    );
    assert_eq!(result.codes("id").unwrap().names, ["last"]);
}

#[tokio::test]
async fn file_names_are_not_patterns() {
    let dir = tempfile::tempdir().unwrap();
    for (name, value) in [("a*.csv", 1), ("ab.csv", 2), ("a [b] %20?.csv", 3)] {
        std::fs::write(dir.path().join(name), format!("x\n{value}\n")).unwrap();
    }
    for (name, value) in [("a*.csv", 1.), ("a [b] %20?.csv", 3.)] {
        let files = Files::new();
        files.add("t", &dir.path().join(name)).await.unwrap();
        let rows = files.sql("SELECT x FROM t").await.unwrap();
        assert_eq!(
            rows.numeric_tensor().unwrap().data().typed_data::<f32>(),
            &[value]
        );
    }
}

#[tokio::test]
async fn a_query_cannot_write_or_read_other_files() {
    let dir = tempfile::tempdir().unwrap();
    let out = dir.path().join("out.csv");
    let files = Files::new();
    files.add("iris", &iris()).await.unwrap();
    let iris = iris().canonicalize().unwrap();
    for sql in [
        format!("COPY iris TO '{}'", out.display()),
        format!(
            "CREATE EXTERNAL TABLE t STORED AS CSV LOCATION '{}'",
            iris.display()
        ),
        format!("SELECT * FROM '{}'", iris.display()),
        "CREATE TABLE t AS SELECT * FROM iris".into(),
        "INSERT INTO iris SELECT * FROM iris".into(),
        "DROP TABLE iris".into(),
        "SET datafusion.execution.batch_size = 1".into(),
    ] {
        assert!(
            matches!(files.sql(&sql).await, Err(Error::Query(_))),
            "{sql}"
        );
    }
    assert!(!out.exists());
    files.sql("SELECT 1 FROM iris").await.unwrap();
}

#[tokio::test]
async fn refuses_other_files_and_repeated_names() {
    let dir = tempfile::tempdir().unwrap();
    let text = dir.path().join("notes.txt");
    std::fs::write(&text, "x\n1\n").unwrap();
    let files = Files::new();
    for path in [text.as_path(), dir.path(), &dir.path().join("none.csv")] {
        assert!(matches!(files.add("t", path).await, Err(Error::File(p)) if p == path));
    }
    let broken = dir.path().join("broken.parquet");
    std::fs::write(&broken, "PAR1 not parquet PAR1").unwrap();
    assert!(matches!(
        files.add("t", &broken).await,
        Err(Error::Query(_))
    ));
    files.add("iris", &iris()).await.unwrap();
    assert!(matches!(
        files.add("iris", &iris()).await,
        Err(Error::Duplicate(_))
    ));
}
