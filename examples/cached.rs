//! The Iris example in two cached steps. Run it twice from the root of the
//! repository: the second run neither reads the table nor trains. Then change
//! the rate, and only the training runs again.
//!
//!     cargo run --release -p aither-cache --example cached

use aither_cache::Cache;
use aither_data::Frame;
use aither_learn::{Config, Model, split};
use serde::{Deserialize, Serialize};

type Error = Box<dyn std::error::Error>;

#[derive(Serialize, Deserialize)]
struct Flowers {
    rows: usize,
    features: Vec<f32>,
    species: Vec<u32>,
}

fn read(csv: String) -> Result<Flowers, Error> {
    println!("reading {} bytes", csv.len());
    let frame = Frame::read_csv(csv.as_bytes())?;
    Ok(Flowers {
        rows: frame.batch().num_rows(),
        features: frame.numeric_tensor()?.data().typed_data().to_vec(),
        species: frame.codes("target")?.ids,
    })
}

/// Returns the accuracy on 30 flowers that training did not see.
fn train((data, rate): (Flowers, f32)) -> Result<f32, Error> {
    println!("training at rate {rate}");
    let shape = vec![data.rows, data.features.len() / data.rows];
    let features = arrow::tensor::Tensor::new_row_major(data.features.into(), Some(shape), None)?;
    let rows = split(&features, &data.species, 30, 7)?;
    let config = Config {
        classes: 3,
        steps: 300,
        rate,
    };
    Ok(Model::fit(config, &rows.train)?
        .model
        .accuracy(&rows.test)?)
}

fn main() -> Result<(), Error> {
    let cache = Cache::open("target/cached-example", 64 << 20)?;
    let csv = std::fs::read_to_string("examples/iris.csv")?;

    let flowers = cache.try_call("read 1", read, csv)?;
    let accuracy = cache.try_call("train 1", train, (flowers, 0.1))?;
    println!("accuracy {accuracy}");
    Ok(())
}
