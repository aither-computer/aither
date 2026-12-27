//! Splitting, training and prediction of the softmax classifier. Run with
//! CodSpeed as `AGENTS.md` describes.

use aither_data::Frame;
use aither_learn::{Config, Example, Model, split};
use divan::{Bencher, black_box};

const IRIS: &[u8] = include_bytes!("../../../examples/iris.csv");

/// Iris as `aither run` reads it: four features and three classes.
fn iris() -> (Vec<f32>, Vec<u32>) {
    let frame = Frame::read_csv(IRIS).unwrap();
    let features = frame.numeric_tensor().unwrap();
    let ids = frame.codes("target").unwrap().ids;
    (features.data().typed_data::<f32>().to_vec(), ids)
}

/// `rows` rows of eight features in four classes.
fn synthetic(rows: u32) -> (Vec<f32>, Vec<u32>) {
    let features = (0..rows * 8)
        .map(|i| (i.wrapping_mul(2_654_435_761) >> 24) as f32 / 255.0)
        .collect();
    (features, (0..rows).map(|i| i % 4).collect())
}

fn examples<'a>(features: &'a [f32], labels: &[u32]) -> Vec<Example<'a>> {
    let width = features.len() / labels.len();
    features
        .chunks_exact(width)
        .zip(labels)
        .map(|(features, &label)| Example { features, label })
        .collect()
}

/// The training of `examples/iris.rs` and `aither run`: 120 rows, 300 steps.
#[divan::bench]
fn fit_iris(bencher: Bencher) {
    let (features, labels) = iris();
    let rows = examples(&features, &labels);
    let train = &rows[..120];
    let config = Config {
        classes: 3,
        steps: 300,
        rate: 0.1,
    };
    bencher.bench(|| Model::fit(config, black_box(train)).unwrap());
}

#[divan::bench(args = [1_000, 10_000])]
fn fit_rows(bencher: Bencher, rows: u32) {
    let (features, labels) = synthetic(rows);
    let rows = examples(&features, &labels);
    let config = Config {
        classes: 4,
        steps: 10,
        rate: 0.1,
    };
    bencher.bench(|| Model::fit(config, black_box(&rows)).unwrap());
}

fn trained(rows: &[Example<'_>]) -> Model {
    let config = Config {
        classes: 4,
        steps: 10,
        rate: 0.1,
    };
    Model::fit(config, rows).unwrap().model
}

#[divan::bench]
fn accuracy(bencher: Bencher) {
    let (features, labels) = synthetic(10_000);
    let rows = examples(&features, &labels);
    let model = trained(&rows);
    bencher.bench(|| model.accuracy(black_box(&rows)).unwrap());
}

#[divan::bench]
fn loss(bencher: Bencher) {
    let (features, labels) = synthetic(10_000);
    let rows = examples(&features, &labels);
    let model = trained(&rows);
    bencher.bench(|| model.loss(black_box(&rows)).unwrap());
}

/// One row through the model, as `aither serve` answers it.
#[divan::bench]
fn classify(bencher: Bencher) {
    let (features, labels) = synthetic(1_000);
    let rows = examples(&features, &labels);
    let model = trained(&rows);
    bencher.bench(|| model.classify(black_box(rows[7].features)).unwrap());
}

#[divan::bench]
fn split_rows(bencher: Bencher) {
    let frame = Frame::read_csv(IRIS).unwrap();
    let features = frame.numeric_tensor().unwrap();
    let ids = frame.codes("target").unwrap().ids;
    bencher.bench(|| {
        split(black_box(&features), &ids, 30, 7)
            .unwrap()
            .train
            .len()
    });
}

fn main() {
    divan::main();
}
