//! Which species is it? The Iris example as a Rust program.
//!
//!     cargo run --release -p aither --example iris

use std::path::Path;

use aither_data::Frame;
use aither_learn::{Config, Model, split};
use aither_track::Run;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let csv = std::fs::read(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../examples/iris.csv"
    ))?;
    let frame = Frame::read_csv(&csv)?;
    let features = frame.numeric_tensor()?;
    let species = frame.codes("target")?;

    // Hold out 30 of the 150 flowers. Seed 7 always picks the same ones.
    let rows = split(&features, &species.ids, 30, 7)?;
    let config = Config {
        classes: species.names.len(),
        steps: 300,
        rate: 0.1,
    };
    let fit = Model::fit(config, &rows.train)?;
    println!("loss      {:.4} -> {:.4}", fit.losses[0], fit.losses[299]);
    println!("accuracy  {:.1}%", 100. * fit.model.accuracy(&rows.test)?);

    // Keep the model. `aither serve` answers requests with the latest run.
    let mut run = Run::new("iris".into(), fit.model)?;
    run.classes = species.names.iter().map(|name| name.to_string()).collect();
    run.metrics.insert("loss".into(), fit.losses);
    run.save(Path::new("runs"))?;
    println!("saved     runs/{}", run.id);

    for flower in [[5.1, 3.5, 1.4, 0.2], [6.7, 3.0, 5.2, 2.3]] {
        let (class, probabilities) = run.model.classify(&flower)?;
        let class = class as usize;
        println!(
            "{flower:?} is {} ({:.1}%)",
            run.classes[class],
            100. * probabilities[class]
        );
    }
    Ok(())
}
