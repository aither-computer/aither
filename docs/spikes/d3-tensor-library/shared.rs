// Inputs, timing and output shared by both benches. Included with `#[path]`.
use std::time::Instant;

pub const N: usize = 512;
pub const LAYERS: [usize; 4] = [784, 256, 128, 10];
pub const BATCH: usize = 128;
pub const RATE: f32 = 0.05;

/// Uniform values in [-scale, scale) from a fixed LCG, equal in both benches.
pub fn uniform(len: usize, scale: f32, mut seed: u32) -> Vec<f32> {
    (0..len)
        .map(|_| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            ((seed >> 8) as f32 / (1 << 23) as f32 - 1.0) * scale
        })
        .collect()
}

/// `[inputs, outputs]` start weights of layer `i`.
pub fn weights(i: usize) -> Vec<f32> {
    let (inputs, outputs) = (LAYERS[i], LAYERS[i + 1]);
    uniform(
        inputs * outputs,
        (inputs as f32).sqrt().recip(),
        100 + i as u32,
    )
}

pub fn batch() -> (Vec<f32>, Vec<u32>) {
    let x = uniform(BATCH * LAYERS[0], 1.0, 1);
    (x, (0..BATCH as u32).map(|i| i % 10).collect())
}

/// The device and the case, or the usage and exit status 2.
pub fn arguments(usage: &str) -> (String, String) {
    let mut args = std::env::args().skip(1);
    if let (Some(device), Some(case), None) = (args.next(), args.next(), args.next()) {
        return (device, case);
    }
    eprintln!("usage: {usage}");
    std::process::exit(2);
}

/// Call `f` `warm` times, then time `samples` more calls. The first call is
/// reported on its own because a GPU compiles and tunes its kernels there.
pub fn time(case: &str, warm: usize, samples: usize, mut f: impl FnMut()) {
    for i in 0..warm + samples {
        let start = Instant::now();
        f();
        let ms = start.elapsed().as_secs_f64() * 1e3;
        if i == 0 {
            println!("time,{case}-first,{ms}");
        } else if i >= warm {
            println!("time,{case},{ms}");
        }
    }
}

/// Largest error of a product against a plain f64 loop.
#[allow(clippy::needless_range_loop)]
pub fn check_product(a: &[f32], b: &[f32], got: &[f32]) {
    let mut worst = 0f64;
    let mut row = vec![0f64; N];
    for i in 0..N {
        row.fill(0.0);
        for k in 0..N {
            let v = a[i * N + k] as f64;
            for j in 0..N {
                row[j] += v * b[k * N + j] as f64;
            }
        }
        for j in 0..N {
            worst = worst.max((row[j] - got[i * N + j] as f64).abs());
        }
    }
    assert!(
        worst < 2.0 * N as f64 * f32::EPSILON as f64,
        "error {worst}"
    );
    println!("note,matmul-max-abs-error,{worst:e}");
}

/// FNV-1a over the bits, to compare runs bit for bit.
pub fn note_bits(name: &str, values: impl IntoIterator<Item = f32>) {
    let hash = values.into_iter().fold(0xcbf29ce484222325u64, |h, v| {
        (h ^ v.to_bits() as u64).wrapping_mul(0x100000001b3)
    });
    println!("note,{name},{hash:016x}");
}
