//! See `USAGE`. `aither` times `aither-learn`, which has only the `iris` case.
#[path = "../../../shared.rs"]
mod shared;

use aither_data::Frame;
use aither_learn::{Config, Model, split};
use burn::module::{Initializer, Param};
use burn::nn::loss::CrossEntropyLossConfig;
use burn::nn::{Linear, LinearConfig, Relu};
use burn::optim::{GradientsParams, SgdConfig};
use burn::prelude::*;
use shared::*;

const USAGE: &str = "bench <flex|wgpu|vulkan> <matmul|mlp|iris|seeded|arrow>, or bench aither iris";

#[derive(Module, Debug)]
struct Mlp {
    layers: Vec<Linear>,
    relu: Relu,
}

impl Mlp {
    fn new(layer: impl Fn(usize) -> Linear) -> Self {
        Self {
            layers: (0..3).map(layer).collect(),
            relu: Relu::new(),
        }
    }

    fn forward(&self, x: Tensor<2>) -> Tensor<2> {
        let x = self.relu.forward(self.layers[0].forward(x));
        let x = self.relu.forward(self.layers[1].forward(x));
        self.layers[2].forward(x)
    }

    fn values(&self) -> Vec<f32> {
        self.layers
            .iter()
            .flat_map(|l| {
                let bias = l.bias.as_ref().expect("every layer has a bias");
                [floats(l.weight.val()), floats(bias.val())].concat()
            })
            .collect()
    }
}

fn floats<const D: usize>(tensor: Tensor<D>) -> Vec<f32> {
    tensor.into_data().try_to_vec().unwrap()
}

fn matmul(device: &Device) {
    let (a, b) = (uniform(N * N, 1.0, 1), uniform(N * N, 1.0, 2));
    let tensor = |v: &[f32]| Tensor::<2>::from_data(TensorData::new(v.to_vec(), [N, N]), device);
    let (ta, tb) = (tensor(&a), tensor(&b));
    device.sync().unwrap();
    time("matmul", 30, 50, || {
        let c = ta.clone().matmul(tb.clone());
        device.sync().unwrap();
        std::hint::black_box(c);
    });
    check_product(&a, &b, &floats(ta.matmul(tb)));
}

fn mlp(device: &Device, case: &str, model: Mlp) {
    let device = &device.clone().autodiff();
    let (x, y) = batch();
    let x = Tensor::<2>::from_data(TensorData::new(x, [BATCH, LAYERS[0]]), device);
    let y: Vec<i32> = y.into_iter().map(|v| v as i32).collect();
    let y = Tensor::<1, Int>::from_data(TensorData::new(y, [BATCH]), device);
    let cross_entropy = CrossEntropyLossConfig::new().init(device);
    let mut optimizer = SgdConfig::new().init();
    let mut model = Some(model);
    let mut last = None;
    time(case, 30, 50, || {
        let m = model.take().unwrap();
        let loss = cross_entropy.forward(m.forward(x.clone()), y.clone());
        let grads = GradientsParams::from_grads(loss.backward(), &m);
        model = Some(optimizer.step(RATE as f64, m, grads));
        device.sync().unwrap();
        last = Some(loss);
    });
    println!("note,{case}-loss,{}", last.unwrap().into_scalar::<f32>());
    note_bits(&format!("{case}-bits"), model.unwrap().values());
}

/// Times the training only. The `iris` program checks the 30 held-out rows.
fn iris(device: &Device, reference: bool) {
    let device = &device.clone().autodiff();
    let frame = Frame::read_csv(&std::fs::read("examples/iris.csv").unwrap()).unwrap();
    let features = frame.numeric_tensor().unwrap();
    let rows = split(&features, &frame.codes("target").unwrap().ids, 30, 7).unwrap();
    if reference {
        let config = Config {
            classes: 3,
            steps: 300,
            rate: 0.1,
        };
        let mut fit = None;
        time("iris-300-steps", 2, 10, || {
            fit = Some(Model::fit(config, &rows.train).unwrap());
        });
        let fit = fit.unwrap();
        println!("note,iris-loss,{}", fit.losses[299]);
        println!(
            "note,iris-accuracy,{}",
            fit.model.accuracy(&rows.test).unwrap()
        );
        return;
    }
    let x: Vec<f32> = rows
        .train
        .iter()
        .flat_map(|r| r.features)
        .copied()
        .collect();
    let y: Vec<i32> = rows.train.iter().map(|r| r.label as i32).collect();
    let x = Tensor::<2>::from_data(TensorData::new(x, [120, 4]), device);
    let y = Tensor::<1, Int>::from_data(TensorData::new(y, [120]), device);
    let cross_entropy = CrossEntropyLossConfig::new().init(device);
    let mut result = None;
    time("iris-300-steps", 2, 10, || {
        let mut model = LinearConfig::new(4, 3)
            .with_initializer(Initializer::Zeros)
            .init(device);
        let mut optimizer = SgdConfig::new().init();
        for _ in 0..300 {
            let loss = cross_entropy.forward(model.forward(x.clone()), y.clone());
            let grads = GradientsParams::from_grads(loss.backward(), &model);
            model = optimizer.step(0.1, model, grads);
            result = Some(loss);
        }
        device.sync().unwrap();
    });
    println!("note,iris-loss,{}", result.unwrap().into_scalar::<f32>());
}

/// Does a tensor share the memory of an Arrow buffer?
fn arrow(device: &Device) {
    use burn::tensor::{AllocationProperty, Bytes, DType};
    let frame = Frame::read_csv(&std::fs::read("examples/iris.csv").unwrap()).unwrap();
    let features = frame.numeric_tensor().unwrap();
    let buffer = features.data().clone();
    let start = buffer.as_ptr();
    let shared = bytes::Bytes::from_owner(buffer);
    let shared = Bytes::from_shared(shared, AllocationProperty::Native);
    let tensor =
        Tensor::<2>::from_data(TensorData::from_bytes(shared, [150, 4], DType::F32), device);
    let data = tensor.into_data();
    println!(
        "note,arrow-same-pointer,{}",
        data.as_bytes().as_ptr() == start
    );
}

fn main() {
    let (name, case) = arguments(USAGE);
    let device = match name.as_str() {
        "flex" => Device::flex(),
        // Not a device of burn: only `iris` runs the code of aither.
        "aither" if case == "iris" => Device::flex(),
        #[cfg(feature = "wgpu")]
        "wgpu" => Device::wgpu(Default::default()),
        #[cfg(feature = "vulkan")]
        "vulkan" => Device::vulkan(Default::default()),
        name => panic!("this build cannot run {case} on {name}; usage: {USAGE}"),
    };
    println!("note,device,{device:?}");
    match case.as_str() {
        "matmul" => matmul(&device),
        "mlp" => {
            let device = device.clone().autodiff();
            let model = Mlp::new(|i| {
                let (inputs, outputs) = (LAYERS[i], LAYERS[i + 1]);
                let weight = TensorData::new(weights(i), [inputs, outputs]);
                Linear {
                    weight: Param::from_tensor(Tensor::from_data(weight, &device)),
                    bias: Some(Param::from_tensor(Tensor::zeros([outputs], &device))),
                }
            });
            mlp(&device, "mlp", model);
        }
        "seeded" => {
            let device = device.clone().autodiff();
            device.seed(42);
            let model = Mlp::new(|i| LinearConfig::new(LAYERS[i], LAYERS[i + 1]).init(&device));
            note_bits("seeded-start-bits", model.values());
            mlp(&device, "seeded", model);
        }
        "iris" => iris(&device, name == "aither"),
        "arrow" => arrow(&device),
        case => panic!("unknown case {case}"),
    }
}
