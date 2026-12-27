//! `aither_exec::run` on eight trainings, against `Pipe::run`. These use
//! threads, so CI measures them in walltime. Run with CodSpeed as
//! `AGENTS.md` describes. `benches/speedup.rs` prints the speedup ratios.

use aither_learn::{Config, Example, Model};
use aither_pipe::{Pipe, Primitive, Value};
use divan::{Bencher, black_box};

/// A training on synthetic rows, which starts with the loss it is given.
struct Train<'a> {
    rows: &'a [Example<'a>],
    steps: usize,
}

impl Primitive<f32> for Train<'_> {
    fn apply(&self, input: Value<f32>) -> Option<Value<f32>> {
        let Value::Leaf(loss) = input else {
            return None;
        };
        let config = Config {
            classes: 4,
            steps: self.steps,
            rate: 0.1,
        };
        let fit = Model::fit(config, self.rows).ok()?;
        fit.losses.last().map(|last| Value::Leaf(loss + last))
    }
}

/// Eight branches of `Par`, balanced.
fn eight<X>(leaf: &impl Fn() -> X, pair: &impl Fn(X, X) -> X) -> X {
    let two = || pair(leaf(), leaf());
    let four = || pair(two(), two());
    pair(four(), four())
}

fn features() -> Vec<f32> {
    (0u32..4000)
        .map(|i| (i.wrapping_mul(2_654_435_761) >> 24) as f32 / 255.0)
        .collect()
}

fn examples(features: &[f32]) -> Vec<Example<'_>> {
    (0u32..)
        .zip(features.as_chunks::<8>().0)
        .map(|(i, features)| Example {
            features,
            label: i % 4,
        })
        .collect()
}

/// Eight trainings side by side. `None` is `Pipe::run`, on one thread.
fn trainings(bencher: Bencher, workers: Option<usize>, rows: usize, steps: usize) {
    let features = features();
    let examples = examples(&features);
    let rows = &examples[..rows];
    let pipe = eight(&|| Pipe::Step(Train { rows, steps }), &Pipe::par);
    let inputs = eight(&|| Value::Leaf(0.0), &Value::pair);
    bencher.bench(|| match workers {
        None => pipe.run(black_box(inputs.clone())).unwrap(),
        Some(workers) => aither_exec::run(&pipe, black_box(inputs.clone()), Some(workers)).unwrap(),
    });
}

#[divan::bench(args = [None, Some(1), Some(2), Some(4), Some(8)])]
fn eight_trainings(bencher: Bencher, workers: Option<usize>) {
    trainings(bencher, workers, 500, 200);
}

/// Steps far shorter than starting a thread: the cost of `run` itself.
#[divan::bench(args = [None, Some(8)])]
fn eight_short_trainings(bencher: Bencher, workers: Option<usize>) {
    trainings(bencher, workers, 4, 1);
}

fn main() {
    divan::main();
}
