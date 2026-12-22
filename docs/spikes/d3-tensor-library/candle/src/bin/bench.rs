//! See `USAGE`.
#[path = "../../../shared.rs"]
mod shared;

use aither_data::Frame;
use aither_learn::split;
use candle_core::{DType, Device, Storage, Tensor, Var};
use candle_nn::loss::cross_entropy;
use candle_nn::{Linear, Module, Optimizer, SGD, VarBuilder, VarMap, linear};
use shared::*;

const USAGE: &str = "bench cpu <matmul|mlp|iris|seeded|arrow>";

struct Mlp {
    layers: Vec<Linear>,
}

impl Mlp {
    fn forward(&self, x: &Tensor) -> candle_core::Result<Tensor> {
        let x = self.layers[0].forward(x)?.relu()?;
        let x = self.layers[1].forward(&x)?.relu()?;
        self.layers[2].forward(&x)
    }

    fn values(&self) -> Vec<f32> {
        self.layers
            .iter()
            .flat_map(|l| {
                let bias = l.bias().expect("every layer has a bias");
                [floats(l.weight()), floats(bias)].concat()
            })
            .collect()
    }
}

fn floats(tensor: &Tensor) -> Vec<f32> {
    tensor.flatten_all().unwrap().to_vec1().unwrap()
}

fn matmul(device: &Device) {
    let (a, b) = (uniform(N * N, 1.0, 1), uniform(N * N, 1.0, 2));
    let ta = Tensor::from_slice(&a, (N, N), device).unwrap();
    let tb = Tensor::from_slice(&b, (N, N), device).unwrap();
    time("matmul", 30, 50, || {
        std::hint::black_box(ta.matmul(&tb).unwrap());
    });
    check_product(&a, &b, &floats(&ta.matmul(&tb).unwrap()));
}

fn mlp(device: &Device, case: &str, model: Mlp, vars: Vec<Var>) {
    let (x, y) = batch();
    let x = Tensor::from_vec(x, (BATCH, LAYERS[0]), device).unwrap();
    let y = Tensor::from_vec(y, BATCH, device).unwrap();
    let mut optimizer = SGD::new(vars, RATE as f64).unwrap();
    let mut last = None;
    time(case, 30, 50, || {
        let loss = cross_entropy(&model.forward(&x).unwrap(), &y).unwrap();
        optimizer.backward_step(&loss).unwrap();
        last = Some(loss);
    });
    let loss = last.unwrap().to_scalar::<f32>().unwrap();
    println!("note,{case}-loss,{loss}");
    note_bits(&format!("{case}-bits"), model.values());
}

/// Times the training only. The `iris` program checks the 30 held-out rows.
fn iris(device: &Device) {
    let frame = Frame::read_csv(&std::fs::read("examples/iris.csv").unwrap()).unwrap();
    let features = frame.numeric_tensor().unwrap();
    let rows = split(&features, &frame.codes("target").unwrap().ids, 30, 7).unwrap();
    let x: Vec<f32> = rows
        .train
        .iter()
        .flat_map(|r| r.features)
        .copied()
        .collect();
    let y: Vec<u32> = rows.train.iter().map(|r| r.label).collect();
    let x = Tensor::from_vec(x, (120, 4), device).unwrap();
    let y = Tensor::from_vec(y, 120, device).unwrap();
    let mut result = None;
    time("iris-300-steps", 2, 10, || {
        let weight = Var::zeros((3, 4), DType::F32, device).unwrap();
        let bias = Var::zeros(3, DType::F32, device).unwrap();
        let model = Linear::new(weight.as_tensor().clone(), Some(bias.as_tensor().clone()));
        let mut optimizer = SGD::new(vec![weight, bias], 0.1).unwrap();
        for _ in 0..300 {
            let loss = cross_entropy(&model.forward(&x).unwrap(), &y).unwrap();
            optimizer.backward_step(&loss).unwrap();
            result = Some(loss);
        }
    });
    let loss = result.unwrap().to_scalar::<f32>().unwrap();
    println!("note,iris-loss,{loss}");
}

/// Does a tensor share the memory of an Arrow buffer?
fn arrow(device: &Device) {
    let frame = Frame::read_csv(&std::fs::read("examples/iris.csv").unwrap()).unwrap();
    let features = frame.numeric_tensor().unwrap();
    let start = features.data().as_ptr();
    let same = |tensor: Tensor| {
        let (storage, _) = tensor.storage_and_layout();
        let Storage::Cpu(storage) = &*storage else {
            unreachable!()
        };
        storage.as_slice::<f32>().unwrap().as_ptr().cast() == start
    };
    // Public constructors take a slice or an owned Vec, never a shared buffer.
    let values = features.data().typed_data::<f32>();
    let copy = Tensor::from_slice(values, (150, 4), device).unwrap();
    println!("note,arrow-same-pointer,{}", same(copy));
    // Arrow gives up the Vec behind a buffer that has no other user.
    let buffer = features.data().clone();
    drop(features);
    let moved = buffer
        .into_vec::<f32>()
        .expect("the only user of the buffer");
    let moved = Tensor::from_vec(moved, (150, 4), device).unwrap();
    println!("note,arrow-moved-same-pointer,{}", same(moved));
}

fn main() {
    let (name, case) = arguments(USAGE);
    assert_eq!(name, "cpu", "candle has no wgpu or Vulkan device");
    let device = Device::Cpu;
    println!("note,device,{device:?}");
    println!("note,threads,{}", candle_core::utils::get_num_threads());
    match case.as_str() {
        "matmul" => matmul(&device),
        "mlp" => {
            let mut vars = Vec::new();
            let layers = (0..3)
                .map(|i| {
                    let (inputs, outputs) = (LAYERS[i], LAYERS[i + 1]);
                    let weight = Tensor::from_vec(weights(i), (inputs, outputs), &device).unwrap();
                    // candle keeps the weights as [outputs, inputs].
                    let weight = weight.t().unwrap().contiguous().unwrap();
                    let weight = Var::from_tensor(&weight).unwrap();
                    let bias = Var::zeros(outputs, DType::F32, &device).unwrap();
                    let layer =
                        Linear::new(weight.as_tensor().clone(), Some(bias.as_tensor().clone()));
                    vars.extend([weight, bias]);
                    layer
                })
                .collect();
            mlp(&device, "mlp", Mlp { layers }, vars);
        }
        "seeded" => {
            println!(
                "note,set-seed,{:?}",
                device.set_seed(42).map_err(|e| e.to_string())
            );
            let vars = VarMap::new();
            let vb = VarBuilder::from_varmap(&vars, DType::F32, &device);
            let layers = (0..3)
                .map(|i| linear(LAYERS[i], LAYERS[i + 1], vb.pp(i)).unwrap())
                .collect();
            let model = Mlp { layers };
            note_bits("seeded-start-bits", model.values());
            mlp(&device, "seeded", model, vars.all_vars());
        }
        "iris" => iris(&device),
        "arrow" => arrow(&device),
        case => panic!("unknown case {case}"),
    }
}
