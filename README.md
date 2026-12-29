# aither

Machine learning in Rust. You write ordinary Rust programs with small
crates for data, training and records, and one binary runs, queries and
serves the results. No account or telemetry is required.

## Write it in Rust

[`examples/iris.rs`](examples/iris.rs) reads a CSV, trains a classifier,
checks it on flowers it did not see, saves it and makes predictions:

```sh
cargo run --release -p aither-track --example iris
```

In your own project, add the crates you need from Git. They are not on
crates.io yet.

```sh
cargo add --git https://github.com/aither-computer/aither aither-data aither-learn aither-track
```

| Crate | What it gives you |
| --- | --- |
| `aither-data` | CSV to an Arrow table, feature tensors and class numbers |
| `aither-learn` | A seeded split, training, loss and accuracy |
| `aither-track` | A run on disk, a way to repeat it, and names for models |
| `aither-serve` | Runs behind HTTP endpoints, with queues and metrics |
| `aither-pipe` | Steps of your own, one after another or side by side |
| `aither-exec` | Such a pipeline on all cores, with the answer of a plain run |
| `aither-cache` | Results of plain functions, kept on disk between runs |

[`cross_validation.rs`](crates/aither-exec/examples/cross_validation.rs)
trains five classifiers at the same time:

```sh
cargo run --release -p aither-exec --example cross_validation
```

These crates do not hide what they are built on. A `Frame` is an Arrow
record batch and a model is weights you can read. With the `sql` feature of
`aither-data`, `Frame::dataframe` gives you a DataFusion `DataFrame` to
select, filter, join and group.

`Recipe` does the steps of `iris.rs` in one call and records how to repeat
them. `verify` trains again and compares the bits. A `Registry` names runs:

```rust
use aither_track::{Recipe, Registry, Stage};

let csv = std::fs::read("examples/iris.csv")?;
let run = Recipe::default().train("iris", &csv)?;
run.save("runs")?;
println!("{:?}", run.verify(&csv)?.outcome); // Identical

let models = Registry::new("runs");
let version = models.register("iris", &run.id)?;
models.promote("iris", version.version, Stage::Production)?;
let (_, run) = models.load("iris")?; // the version in production
```

`cache.call("mean 1", mean, xs)` returns `mean(xs)`, and runs `mean` only if
the cache in that directory has no result for this ID and input. The ID stands
in for a hash of the code, which Rust cannot give for a function and all that
it calls. Change it when the function changes, or you get the old result. The
function must be pure. [`examples/cached.rs`](examples/cached.rs)
reads and trains in two cached steps.

## Try Iris from the command line

From this checkout, use `nix develop` or install the Rust toolchain in
[`rust-toolchain.toml`](rust-toolchain.toml). Python 3 is only needed for
the notebook and its tests.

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
row must match the header. An empty field in a number column is a missing
value, and `run` stops instead of guessing one. Remove those rows with
`aither sql`, or fill them in Rust with `Frame::fill_missing`. A column with
other text is not a feature. The CLI accepts up to 64 MiB of CSV. Inspect
the recorded feature names before using new data.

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

### Repeat a run

```sh
aither verify examples/iris.csv            # the last run, or --run ID
```

`verify` trains again and compares every weight, bias, loss and the
accuracy. The build that made the run must give the same bits. Another build
must stay within the tolerance in the record. The command prints a JSON
report. It exits with status 1 if the result differs, if the CSV is not the
recorded file byte for byte, or if the run does not record how to repeat it.
See [numerical checks](docs/numeric-checks.md#repeating-a-run) for the rules
and their limits.

### Name a model

```sh
aither model register iris                 # the last run becomes version 1
aither model promote iris 1 production
printf '5.1,3.5,1.4,0.2\n' | aither predict --model iris  # or iris@1, iris@staging
aither model show iris
aither model list
```

A version points at one run for good, with digests of its files, data and
program. Loading it fails if the files of the run changed. The stages are
`none`, `staging`, `production` and `archived`. At most one version is in
`staging` and one in `production`: promoting another archives it in the same
change. The bare name means the version in production.

The registry is plain JSON in `runs/registry.d/NAME/`, one numbered file for
each change, so the files are also the history. Many processes can change it
at once, and a killed one leaves the last complete change. It has no users
or permissions: whoever can write to the directory can change it.

### Serve several models

```sh
aither serve --model iris --model iris@2 --run ID
curl --data-binary '5.1,3.5,1.4,0.2' http://127.0.0.1:8200/models/iris/predict
curl http://127.0.0.1:8200/metrics
```

Each `--run` and `--model` answers at `/models/NAME/predict`, and
`GET /models` lists them. The first `--run`, or else the first `--model`,
also answers at `/predict`. `--queue` bounds the requests that wait for one
model (default 32); more get status 503. `--batch` lets one worker take
several requests in a turn, with the same answers. It is off by default
because it makes a small model slower. Ctrl-C or SIGTERM finishes the open
requests first. See [serving models](docs/serving.md) for the limits,
metrics and measurements.

## Query files with SQL

```sh
aither sql 'SELECT target, avg("petal length (cm)") FROM iris GROUP BY target' examples/iris.csv
aither sql 'SELECT * FROM t WHERE age IS NOT NULL' t=people.parquet --format csv > clean.csv
```

Each file is a table with the name of the file. The query runs on all cores
in [DataFusion](https://datafusion.apache.org). It can read only the files
you name, and it cannot write. Rows have no fixed order without `ORDER BY`.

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

## Offline

aither needs no network after it is built, and it sends nothing. A
[check](crates/aither/tests/offline.py) in CI runs every command and service
and fails if a packet tries to leave or a page loads from another host. It
watches each service for a few seconds, so it cannot rule out a later
attempt. Code in your notebooks can still use the network.

## Development

See [the workspace guide](AGENTS.md), [pipeline proofs](proofs/Laws.lean),
[the laptop law](proofs/PlanLaws.lean),
[the roadmap](ROADMAP.md) and [the site](site/README.md). The final Bend
packages, notebooks and proof suite remain available at
[`bend-final`](https://github.com/aither-computer/aither/tree/bend-final).
The new notebook reads Python, not Bend. Old `.run` CSV records do not
load as safetensors; retain the tagged tools to read them. No existing
notebooks or run files are converted in place.

### Pick up the Factory on another machine

Start at [Aither's pinned queue #706](https://github.com/aither-computer/aither/issues/706).
Read the latest maintainer-confirmed handoff there **and on the task**,
then the PR discussion and checks. `factory:blocked` means stop;
`factory:ready` means the integrator can assign it. Only one
`factory:active` task may have a writer. A checkout, label or shared
GitHub login is not a claim.

For a read-only checkout, set `REV` to the full pushed commit in the
confirmed handoff. From a new directory with Bash and Git:

```bash
set -eu
[[ ${REV:?Set REV from the handoff} =~ ^[0-9a-f]{40}$ ]]
git clone --no-checkout https://github.com/aither-computer/aither.git aither
cd aither
git switch --detach "$REV"
test "$(git rev-parse HEAD)" = "$REV"
```

Inspect the checkout before running it. Never run an untrusted PR with
credentials. On a trusted revision, Nix with flakes provides Quint 0.35.0
and its Rust evaluator 0.8.0 separately from the Rust development shell.
The first provision needs network access.

```sh
nix develop .#quint -c quint test specs/Checkpoint.qnt --backend=rust --max-samples=1 --verbosity=3
```

Require `exhaustiveTest` to pass, not just a successful command with no
tests. [Checkpoint](specs/Checkpoint.qnt) enumerates one update, two
attempts and a network partition that can recur. It checks publication
after a durable acknowledgement, including retries and late messages.
This is a finite design check for [#707](https://github.com/aither-computer/aither/issues/707),
not a proof of Rust, eventual delivery or storage durability. It does not
replace Lean, Kani or the [wire review](https://github.com/aither-computer/aither/issues/703).

### Claim and hand off

The integrator confirms the operator, unique session, UTC expiry, branch,
base and permitted work on the task and links it from #706. Before writing
or pushing, check both remote heads against that confirmation. Stop on
drift, conflicting claims, missing evidence or expiry. If a machine is lost,
return to triage at the last confirmed push. A successor needs fresh
confirmation, not a new attempt budget.

Push only public-safe work to the topic branch. Post this on the task and
link it from #706. Never include tokens, private inputs or local-only paths.

```text
Task / packet revision / stage / attempts and repairs used
Operator / session / stopped UTC / proposed successor and expiry UTC
Full base SHA / branch / pushed REV / PR
Allowed paths / dependencies / acceptance and stop conditions
Commands / environment / results / evidence links / checks not run
First unfinished action / blocker / decision owner
```

The integrator verifies the pushed revision and updates the assignee and
state label. Recheck affected evidence after any input changes. The queue
does not authorize merging, releasing or deploying.
