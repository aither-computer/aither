//! How much faster `aither_exec::run` is than `Pipe::run`, as the ratio of the
//! median times of alternating runs:
//!
//! ```sh
//! cargo bench -p aither-exec
//! ```

use aither_learn::{Config, Example, Model};
use aither_pipe::{Pipe, Primitive, Value};
use std::hint::black_box;
use std::time::{Duration, Instant};

const ROUNDS: usize = 31;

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

fn timed(run: impl FnOnce() -> Option<Value<f32>>) -> (Duration, Value<f32>) {
    let start = Instant::now();
    let output = black_box(run());
    (start.elapsed(), output.expect("every step succeeds"))
}

fn median(mut times: Vec<Duration>) -> Duration {
    times.sort_unstable();
    times[times.len() / 2]
}

fn compare(name: &str, pipe: &Pipe<Train<'_>>, input: &Value<f32>, workers: usize) {
    let (mut plain, mut threaded) = (Vec::new(), Vec::new());
    for _ in 0..ROUNDS {
        let (time, expected) = timed(|| pipe.run(input.clone()));
        plain.push(time);
        let (time, output) = timed(|| aither_exec::run(pipe, input.clone(), Some(workers)));
        threaded.push(time);
        assert_eq!(output, expected);
    }
    let (plain, threaded) = (median(plain), median(threaded));
    let ratio = plain.as_secs_f64() / threaded.as_secs_f64();
    println!("{name:<24} {workers:>7} {plain:>12.2?} {threaded:>12.2?} {ratio:>7.2}x");
}

/// Eight branches of `Par`, balanced.
fn eight<X>(leaf: &impl Fn() -> X, pair: &impl Fn(X, X) -> X) -> X {
    let two = || pair(leaf(), leaf());
    let four = || pair(two(), two());
    pair(four(), four())
}

fn main() {
    let features: Vec<f32> = (0u32..4000)
        .map(|i| (i.wrapping_mul(2_654_435_761) >> 24) as f32 / 255.0)
        .collect();
    let rows: Vec<_> = (0u32..)
        .zip(features.as_chunks::<8>().0)
        .map(|(i, features)| Example {
            features,
            label: i % 4,
        })
        .collect();
    let train = |count, steps| {
        let rows = &rows[..count];
        move || Pipe::Step(Train { rows, steps })
    };
    let inputs = eight(&|| Value::Leaf(0.0), &Value::pair);

    println!(
        "{:<24} {:>7} {:>12} {:>12} {:>8}",
        "pipeline", "workers", "plain", "threaded", "ratio"
    );
    let wide = eight(&train(500, 200), &Pipe::par);
    for workers in [1, 2, 4, 8] {
        compare("8 trainings", &wide, &inputs, workers);
    }
    let chain = eight(&train(500, 200), &Pipe::then);
    compare("8 in sequence", &chain, &Value::Leaf(0.0), 8);
    let short = eight(&train(4, 1), &Pipe::par);
    compare("8 very short trainings", &short, &inputs, 8);
}
