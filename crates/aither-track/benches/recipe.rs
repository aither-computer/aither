//! `Recipe::train`, the whole of `aither run` before it saves: read the CSV,
//! split, train, test and record the parameters. Run with CodSpeed as
//! `AGENTS.md` describes.

use aither_track::Recipe;
use divan::{Bencher, black_box};

const IRIS: &[u8] = include_bytes!("../../../examples/iris.csv");

#[divan::bench]
fn train_iris(bencher: Bencher) {
    let recipe = Recipe::default();
    // The first training hashes this executable, and later ones reuse the
    // digest. Do it here so that the benchmark measures the training.
    recipe.train("iris", IRIS).unwrap();
    bencher.bench(|| recipe.train("iris", black_box(IRIS)).unwrap());
}

fn main() {
    divan::main();
}
