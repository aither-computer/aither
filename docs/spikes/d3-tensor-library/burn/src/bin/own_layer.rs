//! The same classifier with an own layer and an own update rule: tensors only,
//! no `Module` derive and no optimizer.
use aither_data::Frame;
use aither_learn::{Example, split};
use burn::prelude::*;
use burn::tensor::Gradients;
use burn::tensor::activation::log_softmax;

struct Dense {
    weight: Tensor<2>,
    bias: Tensor<1>,
}

impl Dense {
    fn new(inputs: usize, outputs: usize, device: &Device) -> Self {
        Self {
            weight: Tensor::zeros([inputs, outputs], device).require_grad(),
            bias: Tensor::zeros([outputs], device).require_grad(),
        }
    }

    fn forward(&self, x: Tensor<2>) -> Tensor<2> {
        x.matmul(self.weight.clone()) + self.bias.clone().unsqueeze()
    }

    fn descend(&mut self, grads: &Gradients, rate: f32) {
        self.weight = descend(self.weight.clone(), grads, rate);
        self.bias = descend(self.bias.clone(), grads, rate);
    }
}

fn descend<const D: usize>(value: Tensor<D>, grads: &Gradients, rate: f32) -> Tensor<D> {
    let grad = value.grad(grads).expect("the loss uses every parameter");
    (value.inner() - grad * rate).autodiff().require_grad()
}

fn tensors(rows: &[Example], device: &Device) -> (Tensor<2>, Tensor<1, Int>) {
    let x: Vec<f32> = rows.iter().flat_map(|r| r.features).copied().collect();
    let y: Vec<i32> = rows.iter().map(|r| r.label as i32).collect();
    (
        Tensor::from_data(TensorData::new(x, [rows.len(), 4]), device),
        Tensor::from_data(TensorData::new(y, [rows.len()]), device),
    )
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let device = Device::flex().autodiff();
    let frame = Frame::read_csv(&std::fs::read("examples/iris.csv")?)?;
    let features = frame.numeric_tensor()?;
    let rows = split(&features, &frame.codes("target")?.ids, 30, 7)?;
    let (x, y) = tensors(&rows.train, &device);
    let (test_x, test_y) = tensors(&rows.test, &device);

    let mut layer = Dense::new(4, 3, &device);
    let targets = y.unsqueeze_dim::<2>(1);
    for _ in 0..300 {
        let scores = log_softmax(layer.forward(x.clone()), 1);
        let loss = scores.gather(1, targets.clone()).mean().neg();
        layer.descend(&loss.backward(), 0.1);
    }

    let predicted = layer.forward(test_x).argmax(1).squeeze_dim::<1>(1);
    let correct = predicted.equal(test_y).int().sum().into_scalar::<i32>();
    println!("test: {correct}/{}", rows.test.len());
    Ok(())
}
