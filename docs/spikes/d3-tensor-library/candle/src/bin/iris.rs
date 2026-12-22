use aither_data::Frame;
use aither_learn::{Example, split};
use candle_core::{D, DType, Device, Result, Tensor};
use candle_nn::loss::cross_entropy;
use candle_nn::{Linear, Module, Optimizer, SGD, VarBuilder, VarMap};

struct Classifier {
    linear: Linear,
}

impl Classifier {
    fn new(vars: VarBuilder) -> Result<Self> {
        let weight = vars.get((3, 4), "weight")?;
        let bias = vars.get(3, "bias")?;
        Ok(Self {
            linear: Linear::new(weight, Some(bias)),
        })
    }

    fn forward(&self, x: &Tensor) -> Result<Tensor> {
        self.linear.forward(x)
    }
}

fn tensors(rows: &[Example], device: &Device) -> Result<(Tensor, Tensor)> {
    let x: Vec<f32> = rows.iter().flat_map(|r| r.features).copied().collect();
    let y: Vec<u32> = rows.iter().map(|r| r.label).collect();
    Ok((
        Tensor::from_vec(x, (rows.len(), 4), device)?,
        Tensor::from_vec(y, rows.len(), device)?,
    ))
}

fn main() -> std::result::Result<(), Box<dyn std::error::Error>> {
    let device = Device::Cpu;
    let frame = Frame::read_csv(&std::fs::read("examples/iris.csv")?)?;
    let features = frame.numeric_tensor()?;
    let rows = split(&features, &frame.codes("target")?.ids, 30, 7)?;
    let (x, y) = tensors(&rows.train, &device)?;
    let (test_x, test_y) = tensors(&rows.test, &device)?;

    let vars = VarMap::new();
    let model = Classifier::new(VarBuilder::from_varmap(&vars, DType::F32, &device))?;
    let mut optimizer = SGD::new(vars.all_vars(), 0.1)?;
    for step in 0..300 {
        let loss = cross_entropy(&model.forward(&x)?, &y)?;
        optimizer.backward_step(&loss)?;
        if step % 100 == 0 || step == 299 {
            println!("step {step}: loss {}", loss.to_scalar::<f32>()?);
        }
    }

    let predicted = model.forward(&test_x)?.argmax(D::Minus1)?;
    let correct = predicted.eq(&test_y)?.to_dtype(DType::U32)?.sum_all()?;
    println!("test: {}/{}", correct.to_scalar::<u32>()?, rows.test.len());
    vars.save("/tmp/candle-iris.safetensors")?;
    Ok(())
}
