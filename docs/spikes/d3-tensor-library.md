# D3: the tensor library (#631)

**Status: evidence only. The owner has not decided.**

## The question

Which crate gives aither its tensors, autodiff and GPU: **burn** 0.22.1 or
**candle** 0.11.1? Both were the newest stable releases on 2026-12-22.

## In short

- Both train the Iris classifier to **30/30** in about the same number of lines.
- On the CPU, candle has the fastest product. burn trains the MLP about
  twice as fast, and three times as fast without a thread setting.
- Only burn can use this laptop's GPU. **It gives wrong answers there**, for
  some matrix shapes. It is also slower than the CPU at these sizes.
- burn fails our license check today. candle passes.

## Speed

Intel i5-8350U (4 cores, 8 threads, 1.7 GHz), Intel UHD 620, 15 GB RAM,
NixOS, Rust 1.99.1, `--release`. No BLAS: both use the `gemm` crate on the
CPU. burn has features `flex`, `store` and its defaults. candle has none.

Each cell is the median of five round medians, with the lowest and highest
round. A round is a new process, 30 warm-up calls and 50 timed calls (Iris: 2
and 10). The order turns around each round. The 1-minute load was 1.5 to 2.2,
and nothing else heavy of ours held the measurement lock.
Measured on top of `main` at `f549560`.
Sources: [all samples](d3-tensor-library/results.csv) (its `first` rows are first
calls), [the builds](d3-tensor-library/builds.csv) and
[the GPU check](d3-tensor-library/gpu_check.txt). Every other number comes from
a command under "Reproduce" or a link.

| ms, lower is better | burn CPU | candle CPU | burn wgpu |
| --- | --- | --- | --- |
| 512×512 `f32` product, default threads | 2.45 (2.23–6.50) | 2.39 (2.30–2.61) | 5.93 (5.64–5.98) |
| the same, 4 threads | 2.26 (2.20–2.53) | **1.35** (1.25–1.61) | |
| the same, 1 thread | 3.85 (3.77–4.13) | **3.15** (3.01–3.21) | |
| One MLP training step, default threads | **2.81** (2.70–3.19) | 8.95 (8.31–9.32) | 8.19 (7.10–10.50), **wrong result** |
| the same, 4 threads | **2.91** (2.66–3.12) | 5.13 (5.04–5.36) | |
| the same, 1 thread | **2.66** (2.64–2.74) | 5.73 (5.70–6.09) | |
| Iris, 300 steps, default threads | 18.7 (18.3–19.4) | 158 (157–159) | |
| the same, 4 threads | 18.5 (18.3–18.6) | **12.4** (12.1–12.6) | |

- The MLP is 784-256-128-10 with ReLU, batch 128, cross-entropy and SGD.
  Both start from the same weights and data.
- `Device::vulkan` gives the same speeds as `Device::wgpu`: 5.90 and 8.79 ms.
- The first call on the GPU takes 0.19 s (product) and 0.61 s (MLP step),
  and 11 s and 33 s the first time ever on wgpu, before the shader cache is
  filled (seen once, not in the file).
- For scale: `aither-learn`, with no tensor library, does the 300 Iris steps
  in **2.14 ms** (2.13–2.19).

"Default threads" is what a user gets without a setting. That is 8 for burn.
candle asks for 4, but the thread pool still has 8.

## Everything else

| | burn 0.22.1 | candle 0.11.1 |
| --- | --- | --- |
| Iris holdout, `aither-data` and the seed-7 split | 30/30 | 30/30 |
| Loss after 300 steps (`aither-learn`: 0.22987539) | 0.22987536 | 0.22987539 |
| Lines of the Iris program, without blanks and comments | [57](d3-tensor-library/burn/src/bin/iris.rs) | [51](d3-tensor-library/candle/src/bin/iris.rs) |
| The same with an own layer and own update rule | [55](d3-tensor-library/burn/src/bin/own_layer.rs) lines, 30/30 | [54](d3-tensor-library/candle/src/bin/own_layer.rs) lines, 30/30 |
| How plain that Rust is | A struct of tensors and a `for` loop. Tensors carry their rank in the type. Errors panic | A struct of `Var`s and a `for` loop. Shapes are checked at run time. Every call returns a `Result` |
| Same weights and biases, bit for bit, after 80 MLP steps from fixed weights with 1, 4 and default threads | Yes | Yes |
| Same bits from a seed | Yes, `device.seed(42)`, **if the program uses its parameters in the same order.** burn draws a weight when it is first used, so only reading the biases earlier changed the start weights and the loss (1.939 to 1.953) | **No.** The CPU refuses: "cannot seed the CPU rng with set_seed". You make the start weights yourself |
| GPU on this laptop | Runs, but some products are wrong | None. No wgpu or Vulkan in the release; 10 Vulkan pull requests are open |
| Other GPUs (from the docs, not tried) | CUDA, ROCm, Metal, Vulkan, WebGPU | CUDA, Metal |
| Clean build, 4 jobs, load 4 to 5, two runs | 524 s and 525 s | 359 s and 362 s |
| The same with wgpu and Vulkan (one run, noisy, load 4 to 12) | **56 min**, 2.9 GB of build files | |
| Crates in the spike, itself and aither's included | 194; 452 with wgpu and Vulkan | 161 |
| safetensors | Writes it (feature `store`). Weights are `[inputs, outputs]` | Writes it. Weights are `[outputs, inputs]`, as in `aither-track` |
| Arrow buffers | **Shares the memory** through `bytes::Bytes` (same pointer) | Cannot share it. `from_slice` copies. `from_vec` takes over the memory without a copy, if nothing else uses the Arrow buffer |
| License of the crate | MIT or Apache-2.0 | MIT or Apache-2.0 |
| Our `deny.toml` | **Fails.** `colored` (MPL-2.0) is in the default build. wgpu adds `buildid` (MPL-2.0) and `xxhash-rust` (BSL-1.0) | Passes |
| Commits from 2026-09-22 to 2026-12-22 | 769 | 24 |
| Minor releases in 2026 | 0.20 (Jan), 0.21 (May), 0.22 (Oct); 0.23 in preview | 0.10 (Mar), 0.11 (Jun) |
| Open issues and pull requests | 249 | 1,152 |

Reading a safetensors file back was not tried. Both builds include
`aither-data` and `aither-learn` (59 crates together).

## The wrong answers on the GPU

`gpu_check` runs the same products on burn's CPU backend and on wgpu:

| Product | Intel UHD 620 | Software Vulkan (llvmpipe) |
| --- | --- | --- |
| 512×512 by 512×512 | right | right |
| 128×784 by 784×256 | right | right |
| 128×**128** by 128×**10** | **off by up to 8.4**, largest true value 13.9 | right |
| 1×128 by 128×10 | **wrong** | right |
| 10×128 by 128×128 | **wrong** | right |
| 128×127 by 127×10 | right | right |

In the shapes tried, it fails when the inner size is a multiple of 32 and one
outer size is 32 or less. It fails the same way on every run. There is no
error message. The MLP still learns, but more slowly: after 80 steps its loss is
2.126, against 1.927 on both CPU libraries.

The driver is Mesa 26.3.2. The software adapter is right for every
shape tried, so the fault is in
burn's kernels for this GPU or in the Intel driver. We do not know which. A
search of the burn and CubeCL issues found no report. Nothing was reported
upstream.

## What surprised

- **The GPU result.** A last layer with 10 classes is a normal shape, and it
  breaks promise 2 without a sound.
- **The laptop GPU does not help at these sizes.** The product is about 2.4
  times slower than on the CPU.
- **More threads can hurt a lot.** candle on Iris goes from 158 ms to 12 ms
  with `RAYON_NUM_THREADS=4`.
- **On small tables our own loop wins,** by 5 times or more. The tensor library is
  for `learn-02`, not a replacement for `aither-learn`.
- **burn moves fast.** Its older CPU backend, `ndarray`, is already deprecated
  for `flex`. Expect work at each upgrade.

## Reproduce

From the root of the repository. The two packages are not part of the
workspace. `gpu_check` and the GPU column need a Vulkan driver.

```sh
D=docs/spikes/d3-tensor-library T=~/.cache/d3
export CARGO_BUILD_JOBS=4
for lib in burn candle; do
  (cd $D/$lib && cargo build --release --locked --target-dir $T/$lib)   # `time` this for the build
  $T/$lib/release/iris
  $T/$lib/release/own_layer
done
(cd $D/burn && cargo build --release --locked --features wgpu,vulkan --target-dir $T/gpu)

# On NixOS the Vulkan loader is not on the library path.
export LD_LIBRARY_PATH=$(nix build --no-link --print-out-paths nixpkgs#vulkan-loader)/lib
$T/gpu/release/gpu_check          # this GPU
$T/gpu/release/gpu_check cpu      # a software adapter
python3 $D/run.py $T/burn/release $T/candle/release $T/gpu/release > results.csv

$T/burn/release/bench flex seeded    # run twice and compare the bits; also `mlp`, with RAYON_NUM_THREADS=1 and 4
$T/candle/release/bench cpu seeded
$T/burn/release/bench flex arrow     # is the memory shared, or taken over?
$T/candle/release/bench cpu arrow

# Licenses, for the features in use and not for every feature of burn.
sed 's/all-features = true/all-features = false/' deny.toml > /tmp/deny.toml
for lib in burn candle; do (cd $D/$lib && cargo deny --config /tmp/deny.toml check); done
(cd $D/burn && cargo tree --locked -e normal,build --prefix none | sed 's/ (\*)//' | sort -u | wc -l)
```

The commit and issue counts come from `gh api repos/OWNER/REPO` and
`gh api "repos/OWNER/REPO/commits?since=2026-09-22T00:00:00Z"`.

Sources for what was not measured: the
[burn README](https://github.com/tracel-ai/burn#supported-backends), the
[candle features](https://docs.rs/crate/candle-core/0.11.1/features), the
[candle pull requests](https://github.com/huggingface/candle/pulls?q=is%3Apr+is%3Aopen+vulkan),
and the release dates on [crates.io](https://crates.io/crates/burn/versions).

## Options and tradeoffs

The choice is the owner's.

| | You get | You accept |
| --- | --- | --- |
| **A. burn, CPU only for now** | Faster MLP training, seeds, shared Arrow memory, one API for more kinds of GPU later | An MPL-2.0 exception for `colored` in `deny.toml`. Longer builds. An upgrade with breaking changes a few times a year |
| **B. burn with wgpu on** | The laptop GPU | The above, two more license exceptions, a build of up to an hour, and **wrong answers on this GPU** until the cause is fixed |
| **C. candle** | The fastest product, the shortest build, no license change, the crate most used for language models | No GPU on this laptop. No seed on the CPU: aither makes the start weights. A table that is still in use is copied. Slow on small models without a thread setting |
| **D. Wait** | No new dependency. `aither-learn` already does softmax | `learn-02` (neural networks) cannot start |

**Proposal, awaiting the owner: A.** It fits training in Rust best. Turn the GPU
on for a machine only after `gpu_check` passes there. Use burn directly, with no
aither layer over it.

**C is the better choice** if language models matter more than training, if the
license list must stay as it is, or if the GPUs will be NVIDIA and Apple only.
