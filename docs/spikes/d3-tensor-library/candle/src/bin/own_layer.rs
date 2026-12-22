//! The same classifier with an own layer and an own update rule: tensors only,
//! no `Module` trait, `VarMap` or optimizer.
use aither_data::Frame;
use aither_learn::{Example, split};
use candle_core::backprop::GradStore;
use candle_core::{D, DType, Device, Result, Tensor, Var};
use candle_nn::ops::log_softmax;

struct Dense {
    weight: Var,
    bias: Var,
}

impl Dense {
    fn new(inputs: usize, outputs: usize, device: &Device) -> Result<Self> {
        Ok(Self {
            weight: Var::zeros((inputs, outputs), DType::F32, device)?,
            bias: Var::zeros(outputs, DType::F32, device)?,
        })
    }

    fn forward(&self, x: &Tensor) -> Result<Tensor> {
        x.matmul(&self.weight)?.broadcast_add(&self.bias)
    }

    fn descend(&self, grads: &GradStore, rate: f64) -> Result<()> {
        for value in [&self.weight, &self.bias] {
            let grad = grads.get(value).expect("the loss uses every parameter");
            value.set(&(value.as_tensor() - (grad * rate)?)?)?;
        }
        Ok(())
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

    let layer = Dense::new(4, 3, &device)?;
    let targets = y.unsqueeze(1)?;
    for _ in 0..300 {
        let scores = log_softmax(&layer.forward(&x)?, D::Minus1)?;
        let loss = scores.gather(&targets, 1)?.mean_all()?.neg()?;
        layer.descend(&loss.backward()?, 0.1)?;
    }

    let predicted = layer.forward(&test_x)?.argmax(D::Minus1)?;
    let correct = predicted.eq(&test_y)?.to_dtype(DType::U32)?.sum_all()?;
    println!("test: {}/{}", correct.to_scalar::<u32>()?, rows.test.len());
    Ok(())
}
