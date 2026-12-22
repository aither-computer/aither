//! Five-fold cross-validation of the Iris classifier, one training per core.
//! From the root of this repository:
//!
//! ```sh
//! cargo run --release -p aither-exec --example cross_validation
//! ```

use aither_data::Frame;
use aither_learn::{Config, Example, Model, split};
use aither_pipe::{Pipe, Primitive, Value};
use std::error::Error;

/// One step of the pipeline: train on four folds and score the fifth.
struct Fold<'a> {
    train: Vec<Example<'a>>,
    test: Vec<Example<'a>>,
}

impl Primitive<f32> for Fold<'_> {
    /// Learning rate in, accuracy out. A training that fails rejects the run.
    fn apply(&self, input: Value<f32>) -> Option<Value<f32>> {
        let Value::Leaf(rate) = input else {
            return None;
        };
        let config = Config {
            classes: 3,
            steps: 2_000,
            rate,
        };
        let fit = Model::fit(config, &self.train).ok()?;
        fit.model.accuracy(&self.test).ok().map(Value::Leaf)
    }
}

fn print(scores: &Value<f32>) {
    match scores {
        Value::Unit => {}
        Value::Leaf(accuracy) => println!("{accuracy:.3}"),
        Value::Pair(pair) => {
            print(&pair.0);
            print(&pair.1);
        }
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let frame = Frame::read_csv(&std::fs::read("examples/iris.csv")?)?;
    let (features, labels) = (frame.numeric_tensor()?, frame.codes("target")?);
    let rows = split(&features, &labels.ids, labels.ids.len(), 7)?.test;

    let fold = |k: usize| {
        let pick = |held_out: bool| {
            let rows = rows.iter().enumerate();
            rows.filter(|(i, _)| (i % 5 == k) == held_out)
                .map(|(_, row)| *row)
                .collect()
        };
        Pipe::Step(Fold {
            train: pick(false),
            test: pick(true),
        })
    };
    let pipe = (1..5).fold(fold(0), |folds, k| folds.par(fold(k)));
    let rates = (1..5).fold(Value::Leaf(0.1), |rates, _| {
        Value::pair(rates, Value::Leaf(0.1))
    });

    let scores = aither_exec::run(&pipe, rates, None).ok_or("a fold did not train")?;
    print(&scores);
    Ok(())
}
