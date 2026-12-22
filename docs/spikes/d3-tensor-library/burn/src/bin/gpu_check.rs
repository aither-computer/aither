//! `gpu_check <default|cpu>`: does burn on wgpu agree with burn on the CPU?
//! First single products of several shapes, then the forward pass of the MLP
//! of the bench. `cpu` picks a software adapter such as llvmpipe.
#[path = "../../../shared.rs"]
#[allow(dead_code)]
mod shared;

use burn::prelude::*;
use burn::tensor::activation::relu;
use shared::*;

fn floats<const D: usize>(tensor: Tensor<D>) -> Vec<f32> {
    tensor.into_data().try_to_vec().unwrap()
}

fn matrix(values: Vec<f32>, shape: [usize; 2], device: &Device) -> Tensor<2> {
    Tensor::from_data(TensorData::new(values, shape), device)
}

fn compare(name: &str, cpu: &[f32], gpu: &[f32]) {
    let gap = cpu
        .iter()
        .zip(gpu)
        .map(|(a, b)| (a - b).abs())
        .fold(0f32, f32::max);
    let size = cpu.iter().fold(0f32, |m, v| m.max(v.abs()));
    let verdict = if gap <= 1e-3 * size { "ok" } else { "WRONG" };
    println!("{verdict:5} {name}: largest value {size:.3e}, largest difference {gap:.3e}");
}

/// Outputs of the three layers. `read` copies each one back before the next
/// step, so no two layers can become one kernel.
fn layers(device: &Device, activation: bool, read: bool) -> Vec<Vec<f32>> {
    let mut x = matrix(batch().0, [BATCH, LAYERS[0]], device);
    let mut kept = Vec::new();
    for i in 0..3 {
        let weight = matrix(weights(i), [LAYERS[i], LAYERS[i + 1]], device);
        x = x.matmul(weight);
        if activation && i < 2 {
            x = relu(x);
        }
        if read {
            floats(x.clone());
        }
        kept.push(x.clone());
    }
    kept.into_iter().map(floats).collect()
}

fn main() {
    let kind = match std::env::args().nth(1).as_deref() {
        Some("cpu") => DeviceKind::Cpu,
        _ => DeviceKind::DefaultDevice,
    };
    let (cpu, gpu) = (Device::flex(), Device::wgpu(kind));
    let mut shapes = vec![[512, 512, 512], [128, 784, 256], [120, 4, 3]];
    for k in [32, 64, 100, 127, 128, 129, 160, 192, 256, 320, 512] {
        shapes.extend([[128, k, 10], [128, k, 128]]);
    }
    shapes.extend([
        [128, 128, 16],
        [128, 128, 32],
        [1, 128, 10],
        [10, 128, 128],
        [256, 128, 10],
        [256, 128, 256],
    ]);
    for [m, k, n] in shapes {
        let product = |device: &Device| {
            let a = matrix(uniform(m * k, 1.0, 1), [m, k], device);
            let b = matrix(uniform(k * n, 1.0, 2), [k, n], device);
            floats(a.matmul(b))
        };
        compare(
            &format!("{m}x{k} by {k}x{n}"),
            &product(&cpu),
            &product(&gpu),
        );
    }
    for (activation, read) in [(false, false), (true, false), (true, true)] {
        let (a, b) = (
            layers(&cpu, activation, read),
            layers(&gpu, activation, read),
        );
        for i in 0..3 {
            let name = format!("layer {}, relu {activation}, read back {read}", i + 1);
            compare(&name, &a[i], &b[i]);
        }
    }
}
