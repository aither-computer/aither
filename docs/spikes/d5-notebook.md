# D5: the notebook (#633)

**Status: evidence only. The owner has not decided. Nothing was built.**

## The question

What is the notebook, now that aither is for machine learning in Rust? The
issue lists our own server with Python and SQL cells, or a Jupyter kernel. It
lacks an option: **Rust cells**. This spike tries them on Iris, with
`aither-data`, `aither-learn` and `aither-track`.

## In short

- Rust cells work today, through [evcxr](https://github.com/evcxr/evcxr)
  0.23.0, with our pinned Rust 1.99.1.
- After the first cell, a change takes **0.6 s**. A plain program takes
  **1.5 s** (`--release`) or 2.7 s.
- The slow part is the first build, on every Rust route: **2.5 to 6 minutes**.
- evcxr has rough edges: values that borrow cannot be kept, and its cache did
  not work here.

## Results

Same laptop as in [D3](d3-tensor-library.md), 4 build jobs. Measured on top of
`main` at `f549560`. Load 1.3 at the start and up to about 5 during the runs,
mostly from the builds themselves. Edits are the median of five, with the
lowest and highest. First runs are one sample.
Source: [all timings](d5-notebook/results.csv). A second pass on `main` at
`87b1d61`, not under the lock, gave the same picture: 0.67 s for evcxr, 2.38 s
for cargo cells, 2.80 s and 1.75 s for the plain program.

| | Rust cells, evcxr | Rust cells, our server running cargo | Plain `cargo run --example` | Python cells, today |
| --- | --- | --- | --- | --- |
| First run, crates downloaded, nothing compiled | 149 s, and 4 s to start | 358 s | 357 s; `--release` 222 s | 0.15 s for all cells |
| Change the training step and run | **0.64 s** (0.63–0.66) | 2.41 s (2.39–2.42) | 2.65 s (2.63–2.70); `--release` **1.51 s** (1.51–1.53) | 0.08 s (0.07–0.08) |
| Run again, no change | as above | 2.41 s | 0.12 s | as above |
| Compile error shown after | 0.44 s | 0.28 s | 0.17 s | 0.07 s, at run time |
| Values stay between cells | Yes | No. A cell runs again with all code above it | Not needed | No. The same |
| 30/30 on Iris | Yes | Yes | Yes | Yes, by calling `aither run` |
| Type checks before a run | Yes | Yes | Yes | No |
| The file | Cells for JupyterLab or VS Code | Cells for our page | A normal Rust program | A normal Python program |
| Work for us | Documentation | A new feature | None. [`examples/iris.rs`](../../examples/iris.rs) exists | None |

- evcxr was driven through its Jupyter kernel by a script. JupyterLab itself
  was not opened.
- "Our server running cargo" is simulated: a script joins the cells into
  one `main` and calls `cargo run`. No server was written.
- The cargo routes compile the dependencies with optimisation, and evcxr does
  not. That explains part of the gap in the first run. evcxr then runs all
  code slower. On Iris this does not show.
- Python cells are fast because the training is in the `aither` binary, which
  is already compiled.

## How evcxr behaves

| Tried | What happened |
| --- | --- |
| A type error | Good. It marks the place in the cell and shows the compiler's advice. The other values survive |
| A panic | The cell prints a stack trace. The other values survive |
| `let labels = frame.codes("target")?` | **Refused.** The value borrows from `frame`, and a value kept between cells may not borrow. Put `{}` around such code |
| `let features = frame.numeric_tensor()?` | **Refused after 12 s:** "Couldn't automatically determine type". It works with the full type written out, and then `arrow` must be a dependency too |
| `fit.model` moved into a run | `fit` is gone from the next cell, as Rust's rules say |
| `std::process::exit(3)` | All values are lost. The kernel starts again |
| Writing a file outside the notebook | Allowed. **There is no sandbox.** A cell has the rights of the user, as our Python cells do |
| Stopping a cell that runs | Not tried. Its [README](https://github.com/evcxr/evcxr/tree/main/evcxr_jupyter#limitations) says that interrupting does not work |
| Its cache (`:cache 1000`) | **Broken here.** It cut the first cell to 5 s, but every later cell failed with `dlsym failed`, in three of three sessions. The cause was not found |
| Closing the kernel hard | It leaves 240 to 440 MB in `/tmp`, which is in RAM on this laptop |

The first cell builds everything again in **every new session**, because the
build is in a temporary directory and the cache does not work.

**As a library** in our own binary, evcxr also runs these cells (149 s, then
0.61 s). But it brings 218 crates and one build of 11 minutes, and
`cargo deny` rejects two licenses (`notify`, CC0-1.0, and `option-ext`,
MPL-2.0). It did not compile with fresh dependency versions. It needs the lock
file that evcxr ships.

## What the user must install

| Piece | Size |
| --- | --- |
| Rust 1.99.1, minimal, installed | 600 MB (127 MB to download) |
| A C compiler as linker (gcc from Nixpkgs, with what it needs) | 388 MB |
| Build files of the Iris project | 1.0 GB |
| evcxr's Jupyter kernel | 26 MB, plus Jupyter |
| Rust's library source, which evcxr adds | 83 MB |

The first three are needed to write Rust with aither at all. A notebook server
with Rust cells is therefore **not one binary**: it needs the compiler too.

evcxr runs `rustup component add rust-src` by itself. It did this twice to the
shared toolchain on this machine. It was removed again.

## What surprised

- **The notebook is not the slow part. The first build is.** The command that
  our README gave then, `cargo run --release -p aither --example iris`, took
  **43 minutes** from nothing (one run, noisy, load 2 to 16). Package `aither`
  brings in DataFusion for `aither sql`. The same program in a project with
  only the three library crates took 222 s, at a lower load. This is fixed: the
  example is now in `aither-track`, and its first run took 200 s.
- **Plain Rust is close to a notebook.** The difference for one edit is 0.9 s.
- **Keeping values fights the borrow checker.** Our API borrows on purpose, to
  avoid copies. evcxr dislikes exactly that.
- **The Python notebook needs `python3` on the path.** This laptop has none,
  and the page then answers "Could not run Python". The Nix package adds it.

## Reproduce

From the root of the repository. The packages are not part of the workspace.
You need Python 3 with `jupyter_client`, and the
[evcxr 0.23.0 binaries](https://github.com/evcxr/evcxr/releases/tag/v0.23.0).

```sh
D=docs/spikes/d5-notebook T=~/.cache/d5
export CARGO_BUILD_JOBS=4
python3 $D/cells.py cargo $T/cargo          # empty directories for a first run
python3 $D/cells.py example $T/example
cargo build --release --locked -p aither
python3 $D/cells.py python target/release/aither

export EVCXR_KERNEL="exec evcxr_jupyter --control_file '{connection_file}'"
python3 $D/evcxr.py $D/iris_cells.rs
python3 $D/evcxr.py $D/iris_cells.rs --cache   # twice: fill the cache, then use it

(cd $D/library && cargo build --release --locked --target-dir $T/library)
$T/library/release/d5-library $D/iris_cells.rs
(cd $D/library && cargo deny --config ../../../../deny.toml check licenses)
```

On NixOS the evcxr binary needs an FHS environment, or `evcxr` from Nixpkgs
(0.23.0 in unstable, 0.22.0 in the version we pin). Set `RUSTUP_HOME` to a
private directory first if you do not want evcxr to change your toolchain.

The sizes and counts:

```sh
RUSTUP_HOME=/tmp/r rustup toolchain install 1.99.1 --profile minimal && du -sm /tmp/r/toolchains/*
nix path-info -Sh nixpkgs#gcc
du -sm $T/cargo
(cd $D/library && cargo tree --locked -e normal,build --prefix none | sed 's/ (\*)//' | sort -u | wc -l)
time cargo run --release --locked -p aither-track --example iris --target-dir $T/readme   # `-p aither` at f549560
```

## Options and tradeoffs

The choice is the owner's.

| | You get | You accept |
| --- | --- | --- |
| **A. Plain Rust programs, no Rust cells** | No work, no second way to write code, real type checks and tools | 1.5 s for each change. All steps run again, unless they are cached or saved |
| **B. A, and a page that explains evcxr** | Kept values and JupyterLab for those who want them, 0.6 s for each change | Users meet its rough edges. We do not control it |
| **C. Rust cells in our own server, through cargo** | Our look, the same file format as today | A feature to build, 2.4 s for each change, no kept values, and users still install Rust |
| **D. evcxr inside our binary** | Kept values and our look | 218 more crates, two license exceptions, an 11-minute build, and a library whose authors make it for their own tools |
| **E. More Python and SQL cells, or a Python kernel** | The fastest cells | It goes against the goal in `ROADMAP.md`: machine learning in Rust |

**Proposal, awaiting the owner: B.** The largest gain is already made:
`examples/iris.rs` builds without DataFusion. Leave the Python notebook as it
is. Whether it stays at all is a separate question.

**Kept values become worth more** if users train for minutes and then explore the
result in small steps. Then evcxr (B or D) beats A and C. `aither-cache`, new on `main`, may close part of
that gap for plain programs. It was not measured here.
