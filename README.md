# aither

Train a softmax classifier from CSV, keep the results on disk and serve
predictions locally. One Rust binary runs the command line, model server,
Python notebook and cluster dashboard. No account or telemetry is required.

## Try Iris

From this checkout, use `nix develop` or install the Rust toolchain in
[`rust-toolchain.toml`](rust-toolchain.toml). Python 3 is only needed for
notebooks and their tests.

```sh
cargo build --locked -p aither
export PATH="$PWD/target/debug:$PATH"
aither run examples/iris.csv
printf '5.1,3.5,1.4,0.2\n6.7,3.0,5.2,2.3\n' | aither predict
aither serve
```

Alternatively, `nix build` produces `result/bin/aither` with Python on its
path. `nix run . -- run examples/iris.csv` runs training directly.

In a second terminal:

```sh
curl --data-binary '5.1,3.5,1.4,0.2' http://127.0.0.1:8200/predict
```

`run` uses every numeric column in file order. The `--target` column
(default `target`) must be text. Column names must be unique and every
row must match the header. A column with an empty or nonnumeric field is
text, not a numeric feature with a missing value. The CLI accepts up to
64 MiB of CSV. Inspect the recorded feature names before using new data.

The default `--seed 7 --test 30 --steps 300 --rate 0.1` trains on 120
flowers and gets all 30 held-out species right. The JSON summary gives the
run ID, split sizes, class names, accuracy and loss before each update.
Class numbers start at zero in order of first appearance. This is a CPU
reference implementation, not a GPU benchmark or a guarantee for other data.

`--runs` selects the records directory (default `runs/`). Each immutable
run has a `run.json` with settings and metrics and a `model.safetensors`
with weights and biases. `predict` and `serve` use the last published run
unless you pass `--run ID`. Prediction takes headerless CSV in training
feature order and returns the class, name and probabilities of each row.
The HTTP server also exposes `GET /health` and `GET /` for model details.
Requests are limited to 1 MiB with five-second header and body deadlines.

## Notebook and console

```sh
aither notebook examples/iris.py
```

Open the printed local URL and choose **Run all**. A notebook is a Python
file with `# %%` code cells and `# %% [markdown]` text cells. Each execution
starts a fresh interpreter beside the notebook. Running a single cell also
executes earlier code cells. **Only open trusted notebooks:** code runs as
your user and can access your files. The server is not a sandbox.

`aither console --facts /etc/aither/console.csv` shows the machine and
package inventory supplied by [computers](https://github.com/aither-computer/computers).
Services listen on loopback. Notebook and console generate an access token
unless given `--token`. Only use `--open` behind an authenticated private
proxy. The notebook still checks the browser origin and CSRF token.

## Development

See [the workspace guide](AGENTS.md), [pipeline proofs](proofs/Laws.lean),
[the roadmap](ROADMAP.md) and [the site](site/README.md). The final Bend
packages, notebooks and proof suite remain available at
[`bend-final`](https://github.com/aither-computer/aither/tree/bend-final).
The new notebook reads Python, not Bend. Old `.run` CSV records do not
load as safetensors; retain the tagged tools to read them. No existing
notebooks or run files are converted in place.
