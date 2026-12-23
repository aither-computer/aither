//! The work of `POST /predict` without HTTP: parse CSV rows, classify them and
//! write the JSON reply. Run with CodSpeed as `AGENTS.md` describes.

use std::fmt::Write as _;

use aither_data::Frame;
use aither_learn::{Config, Model, split};
use aither_serve::predict;
use aither_track::Run;
use divan::{Bencher, black_box};

const IRIS: &[u8] = include_bytes!("../../../examples/iris.csv");

/// The Iris model of `aither run`.
fn iris() -> Run {
    let frame = Frame::read_csv(IRIS).unwrap();
    let features = frame.numeric_tensor().unwrap();
    let species = frame.codes("target").unwrap();
    let rows = split(&features, &species.ids, 30, 7).unwrap();
    let config = Config {
        classes: species.names.len(),
        steps: 300,
        rate: 0.1,
    };
    let model = Model::fit(config, &rows.train).unwrap().model;
    let mut run = Run::new("iris".into(), model).unwrap();
    run.classes = species.names.iter().map(|name| name.to_string()).collect();
    run
}

/// `rows` headerless rows of four features.
fn body(rows: usize) -> String {
    let flowers = [
        [5.1, 3.5, 1.4, 0.2],
        [6.7, 3.0, 5.2, 2.3],
        [5.9, 2.8, 4.3, 1.3],
    ];
    let mut body = String::new();
    for flower in flowers.iter().cycle().take(rows) {
        let [a, b, c, d] = flower;
        writeln!(body, "{a},{b},{c},{d}").unwrap();
    }
    body
}

#[divan::bench(args = [1, 100, 1_000])]
fn predict_rows(bencher: Bencher, rows: usize) {
    let run = iris();
    let body = body(rows);
    bencher.bench(|| predict(&run, black_box(body.as_bytes())).unwrap());
}

fn main() {
    divan::main();
}
