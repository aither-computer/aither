// %% imports
use aither_data::Frame;
use aither_learn::{Config, Model, split};
use aither_track::Run;

// %% read
let frame = Frame::read_csv(&std::fs::read("examples/iris.csv")?)?;
println!("{} rows, {} columns", frame.batch().num_rows(), frame.batch().num_columns());

// %% train
let labels = frame.codes("target")?;
let features = frame.numeric_tensor()?;
let rows = split(&features, &labels.ids, 30, 7)?;
let fit = Model::fit(Config { classes: 3, steps: 300, rate: 0.1 }, &rows.train)?;
println!("loss {} to {}", fit.losses[0], fit.losses[299]);
println!("accuracy {}", fit.model.accuracy(&rows.test)?);

// %% record
let run = Run::new("iris".into(), fit.model)?;
run.save("/tmp/d5-runs")?;
let class = run.model.predict(&[6.7, 3.0, 5.2, 2.3])?;
println!("flower is {}", labels.names[class as usize]);
