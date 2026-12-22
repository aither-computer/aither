// %% deps
:dep aither-data = { path = "$ROOT/crates/aither-data" }
:dep aither-learn = { path = "$ROOT/crates/aither-learn" }
:dep aither-track = { path = "$ROOT/crates/aither-track" }
use aither_data::Frame;
use aither_learn::{Config, Model, split};
use aither_track::Run;
// %% read
let frame = Frame::read_csv(&std::fs::read("$ROOT/examples/iris.csv")?)?;
println!("{} rows, {} columns", frame.batch().num_rows(), frame.batch().num_columns());
// %% train
let (fit, accuracy) = {
    let labels = frame.codes("target")?;
    let features = frame.numeric_tensor()?;
    let rows = split(&features, &labels.ids, 30, 7)?;
    let fit = Model::fit(Config { classes: 3, steps: 300, rate: 0.1 }, &rows.train)?;
    let accuracy = fit.model.accuracy(&rows.test)?;
    (fit, accuracy)
};
println!("loss {} to {}, accuracy {accuracy}", fit.losses[0], fit.losses[299]);
// %% edit train
let (fit, accuracy) = {
    let labels = frame.codes("target")?;
    let features = frame.numeric_tensor()?;
    let rows = split(&features, &labels.ids, 30, 7)?;
    let fit = Model::fit(Config { classes: 3, steps: 301, rate: 0.1 }, &rows.train)?;
    let accuracy = fit.model.accuracy(&rows.test)?;
    (fit, accuracy)
};
println!("loss {} to {}, accuracy {accuracy}", fit.losses[0], fit.losses[299]);
// %% edit train
let (fit, accuracy) = {
    let labels = frame.codes("target")?;
    let features = frame.numeric_tensor()?;
    let rows = split(&features, &labels.ids, 30, 7)?;
    let fit = Model::fit(Config { classes: 3, steps: 302, rate: 0.1 }, &rows.train)?;
    let accuracy = fit.model.accuracy(&rows.test)?;
    (fit, accuracy)
};
println!("loss {} to {}, accuracy {accuracy}", fit.losses[0], fit.losses[299]);
// %% edit train
let (fit, accuracy) = {
    let labels = frame.codes("target")?;
    let features = frame.numeric_tensor()?;
    let rows = split(&features, &labels.ids, 30, 7)?;
    let fit = Model::fit(Config { classes: 3, steps: 303, rate: 0.1 }, &rows.train)?;
    let accuracy = fit.model.accuracy(&rows.test)?;
    (fit, accuracy)
};
println!("loss {} to {}, accuracy {accuracy}", fit.losses[0], fit.losses[299]);
// %% edit train
let (fit, accuracy) = {
    let labels = frame.codes("target")?;
    let features = frame.numeric_tensor()?;
    let rows = split(&features, &labels.ids, 30, 7)?;
    let fit = Model::fit(Config { classes: 3, steps: 304, rate: 0.1 }, &rows.train)?;
    let accuracy = fit.model.accuracy(&rows.test)?;
    (fit, accuracy)
};
println!("loss {} to {}, accuracy {accuracy}", fit.losses[0], fit.losses[299]);
// %% edit train
let (fit, accuracy) = {
    let labels = frame.codes("target")?;
    let features = frame.numeric_tensor()?;
    let rows = split(&features, &labels.ids, 30, 7)?;
    let fit = Model::fit(Config { classes: 3, steps: 305, rate: 0.1 }, &rows.train)?;
    let accuracy = fit.model.accuracy(&rows.test)?;
    (fit, accuracy)
};
println!("loss {} to {}, accuracy {accuracy}", fit.losses[0], fit.losses[299]);
// %% record
let run = Run::new("iris".into(), fit.model)?;
run.save("/tmp/d5-runs")?;
println!("flower is class {}", run.model.predict(&[6.7, 3.0, 5.2, 2.3])?);
// %% use a value that moved
fit.model.classes()
// %% trivial
1 + 1
// %% compile error
let wrong: u32 = frame.batch().num_rows();
// %% state after a compile error
frame.batch().num_rows()
// %% keep a value that borrows
let labels = frame.codes("target")?;
// %% keep the feature tensor
let features = frame.numeric_tensor()?;
// %% keep it with its type
:dep arrow = { version = "60.2", default-features = false }
let features: arrow::tensor::Float32Tensor<'static> = frame.numeric_tensor()?;
// %% error from ?
frame.tensor(&["nope"])?;
// %% panic
let v: Vec<i32> = Vec::new(); v[3]
// %% state after a panic
frame.batch().num_rows()
// %% write outside the notebook
std::fs::write("/tmp/d5-escape", "written by a cell")?;
// %% exit
std::process::exit(3)
// %% state after exit
frame.batch().num_rows()
