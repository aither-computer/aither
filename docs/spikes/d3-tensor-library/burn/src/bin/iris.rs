use aither_data::Frame;
use aither_learn::{Example, split};
use burn::module::Initializer;
use burn::nn::loss::CrossEntropyLossConfig;
use burn::nn::{Linear, LinearConfig};
use burn::optim::{GradientsParams, SgdConfig};
use burn::prelude::*;
use burn::store::{ModuleSnapshot, SafetensorsStore};

#[derive(Module, Debug)]
struct Classifier {
    linear: Linear,
}

impl Classifier {
    fn new(device: &Device) -> Self {
        let linear = LinearConfig::new(4, 3).with_initializer(Initializer::Zeros);
        Self {
            linear: linear.init(device),
        }
    }

    fn forward(&self, x: Tensor<2>) -> Tensor<2> {
        self.linear.forward(x)
    }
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

    let mut model = Classifier::new(&device);
    let mut optimizer = SgdConfig::new().init();
    let cross_entropy = CrossEntropyLossConfig::new().init(&device);
    for step in 0..300 {
        let loss = cross_entropy.forward(model.forward(x.clone()), y.clone());
        let grads = GradientsParams::from_grads(loss.backward(), &model);
        model = optimizer.step(0.1, model, grads);
        if step % 100 == 0 || step == 299 {
            println!("step {step}: loss {}", loss.into_scalar::<f32>());
        }
    }

    let predicted = model.forward(test_x).argmax(1).squeeze_dim::<1>(1);
    let correct = predicted.equal(test_y).int().sum().into_scalar::<i32>();
    println!("test: {correct}/{}", rows.test.len());
    model.save_into(
        &mut SafetensorsStore::from_file("/tmp/burn-iris.safetensors").overwrite(true),
    )?;
    Ok(())
}
