# Roadmap

aither is an ML platform that is fast and correct, and that belongs to
the people who run it. It runs on a laptop or a large cluster, and
whoever runs it owns it.

People use it to do machine learning in Rust. They write ordinary Rust
programs on small crates that show the libraries they are built on. aither
does not add a layer to hide those libraries, and it is not a Rust engine
for people who write Python. Where an issue below asks for Python, that goal
comes first.

It is written in Rust, with Lean specifications for the pure cores
([decision 00](docs/decisions/00-rust.md)). This file replaces the Bend
plan (P0 to P4). The issues carry the detail: each has a milestone for
its phase and a label `crate:<name>` or `area:<name>`.

## Promises

These hold in every phase. An issue that breaks one is not done.

1. **Fast.** Arrow memory, native kernels and a GPU when one is present.
   Speed claims are medians, measured against a named baseline.
2. **Correct.** The pure cores are proved in Lean. Everything else is
   tested, and numbers are checked against a stated tolerance.
3. **The cluster gives the laptop's answer.** A pipeline returns the same
   result on one machine or on many. This is proved for the planner on
   one machine (`proofs/PlanLaws.lean`), will be proved for the distributed
   planner in R2, and is checked at run time for floating point.
4. **Yours.** One binary with no account and no telemetry. It works
   offline. Data and models use open formats (Arrow, Parquet,
   safetensors), so they can always leave.
5. **Built on others' work.** aither uses established crates and writes
   only what does not exist yet.

## Phases

| Milestone | Ends | Result |
| --- | --- | --- |
| R0 Rust foundations | 2027-01-31 | The workspace and its gates, the first Lean proof in CI, Iris end to end in Rust. The Bend code is retired. |
| R1 Laptop | 2027-04-30 | Pipelines, SQL over files, training on CPU or GPU, records and a registry, serving, notebooks and Python. All on one machine, installed as one binary. |
| R2 Cluster | 2027-07-31 | The same binary on many machines: nodes, a scheduler, storage, distributed training and serving, users. The laptop law is proved for the distributed planner. |
| R3 Platform | 2027-11-30 | Lakehouse tables, a catalog and lineage, features, tuning, language models, single sign-on, version 1.0. |

## Workspace

| Crate | Kind | Contents | Proofs |
| --- | --- | --- | --- |
| `aither-pipe` | pure | The pipeline algebra as data: steps, sequential and parallel composition, identity, swap | Lean: the laws of a symmetric monoidal category |
| `aither-plan` | pure | The planner: how a pipeline is split, placed and merged | Lean: the planned run equals the plain run |
| `aither-exec` | | Runs a pipeline on the threads of one machine, as `aither-plan` says | tests |
| `aither-wire` | pure | The record of a cached pipeline run, and the lookup built on it | Lean: decode after encode gives the value back, and a cached run equals a plain run. Kani: no panic on any short input |
| `aither-cache` | | Results of plain Rust functions on disk, shared by processes | property tests |
| `aither-data` | | Frames, CSV and Parquet, SQL over files | tests |
| `aither-learn` | | Models and training loops, on the tensor library of decision D3 | tests, tolerance checks |
| `aither-track` | | Runs, metrics, artifacts and the model registry | property tests |
| `aither-serve` | | Models behind an HTTP endpoint | tests |
| `aither-notebook` | | Python percent-file notebooks | tests |
| `aither-console` | | Cluster dashboard | tests |
| `aither-http` | | Shared limits and deadlines for local HTTP services | tests |
| `aither-node` | | One agent on each machine, the scheduler, the cluster (R2) | simulation tests |
| `aither-py` | | Python bindings | tests |
| `aither` | binary | The CLI and every service, in one binary | |

Pure crates do no IO, as the Bend packages did. A pure crate depends
only on other pure crates and `core`/`alloc`. That keeps it within reach
of Aeneas.

## Reuse

| Need | Crate | What aither no longer writes |
| --- | --- | --- |
| Columnar memory, files | `arrow`, `parquet`, `object_store` | `column`, `codec` |
| SQL | `datafusion` | `sql`, `engine` |
| Tensors, autodiff, GPU | `burn` or `candle` (decision D3) | `tensor`, `grad` |
| Async, HTTP | `tokio`, `hyper`, `axum`, `reqwest` | `http`, `net` |
| TLS, crypto | `rustls`, `ring` / RustCrypto, `getrandom` | `crypto` |
| PostgreSQL, SQLite | `sqlx` | `pg`, `pgb` |
| Consensus (only if needed) | `openraft` | `raft` |
| Lakehouse tables | `deltalake` or `iceberg` | `table` |
| Python | `pyo3`, `maturin` | `python` |
| Simulation tests | `turmoil`, `shuttle` | `sim` |
| CLI, logs, metrics | `clap`, `tracing` | `core`, `os` |

## Decisions

| Key | Question | Phase |
| --- | --- | --- |
| D0 | Rust, with Lean specifications ([00-rust.md](docs/decisions/00-rust.md)) | decided |
| D1 | Verification: Aeneas into Lean for laws; Kani, proptest, cargo-fuzz, Miri and turmoil around them ([01-verification.md](docs/decisions/01-verification.md)) | decided |
| D2 | License and contributor terms (#62): Apache-2.0 proposed in its own PR | R0 |
| D3 | Tensor library: burn or candle. A spike compares a 512×512 product, MLP training, and wgpu on a laptop | R0 |
| D4 | Metadata store: SQLite on a laptop and PostgreSQL on a cluster through `sqlx`, or embedded `openraft` | R0 |
| D5 | Notebook: aither's own server (Python and SQL cells, the System 1 look) or the Jupyter kernel protocol | R0 |
| #63 | First users and the wedge | R0 |
| D6 | Lakehouse table format: Delta or Iceberg | R2 |

## R0 Rust foundations

The Rust executable runs the Iris path from CSV through recorded predictions.
The original packages and checks are archived at
[`bend-final`](https://github.com/aither-computer/aither/tree/bend-final).
The CPU reference classifier uses Arrow, independent of the accelerator
decision D3. The local notebook runs Python percent files; SQL and kernel
interoperability remain separate decisions. The issues below describe the
milestone, not a claim that every platform or rollout is complete.

- `build-01` · A Cargo workspace with a pinned toolchain, plus gates in CI: fmt, clippy with warnings as errors, tests, and `cargo-deny` for licenses and advisories. The Bend gates keep running until the Bend code goes.
- `build-02` · The Lean gate, and the spike of decision 01: pin Aeneas, Charon, Lean and Mathlib together. CI extracts `aither-pipe` and checks a proof of associativity. If extraction fails, fall back to a hand-written Lean model with differential tests, and record why.
- `build-03` · A Nix flake with a dev shell and the `aither` package, so that `computers` can build it.
- `build-04` · The testing gates of decision 01: proptest in every crate, `cargo kani autoharness` on `aither-wire`, cargo-fuzz on the decoders, Miri as a nightly job on any crate with `unsafe`.
- `pipe-01` · The pipeline algebra as data: an enum of `Id`, `Step`, `Seq`, `Par` and `Swap`, with an interpreter (no `dyn`, decision 01). The Lean spec, over Mathlib, proves that composition is associative, identity is neutral, and `Par` is a symmetric monoidal product.
- `data-01` · Read CSV into Arrow. A frame becomes a tensor, and a label column becomes class numbers.
- `learn-01` · A softmax classifier with a seeded split, accuracy and the loss of each step. Parity with Bend: accuracy 1.0 on the 30 Iris test rows.
- `track-01` · Runs in a directory: parameters, metrics, and the model as safetensors. A run that is written and read does not change (property test).
- `serve-01` · A recorded run behind an HTTP endpoint, with a bounded body and read timeouts.
- `cli-01` · The `aither` binary: `aither run`, `aither serve`.
- `iris-01` · Iris end to end in Rust: `cargo test -p aither --test iris`.
- `dec-D3`, `dec-D4`, `dec-D5` · The decisions above.
- `docs-01` · Rewrite `AGENTS.md` for Rust: the gates, the rules for pure crates, the proof workflow.
- `ops-01` · `computers` builds and deploys the Rust binary in place of the Bend programs.
- `site-01` · The site says what is true after the switch.

The findings of the review of the Bend code are requirements here:

- Randomness fails closed, through `getrandom`.
- The notebook checks `Origin` and has a CSRF token.
- Every read is bounded and has a timeout.
- PostgreSQL goes through TLS, with a capped SCRAM iteration count.

## R1 Laptop

- `pipe-02` · Typed, cached steps. A cache key is the hash of the step's code and its inputs (Lean: equal keys give equal values for pure steps).
- `pipe-03` · Run a pipeline on all cores. The parallel run equals the sequential run (the first case of the laptop law).
- `plan-01` · State the laptop law in Lean, and prove it for workers on one machine.
- `data-02` · SQL over local CSV and Parquet with DataFusion.
- `data-03` · Select, filter, join and group in Rust, with DataFusion's own `DataFrame`.
- `learn-02` · Neural networks: MLP and CNN, trained on CPU or GPU, whichever the machine has.
- `learn-03` · Reproducible training: fixed seeds and a fixed reduction order. The tolerance is written in the run.
- `track-02` · The model registry: versions, stages, and the lineage to data and code.
- `serve-02` · Many models in one server, with batching and metrics.
- `notebook-01` · The notebook, per D5.
- `py-01` · A Python package built with maturin: frames, pipelines and records from Python. Wheels for Linux, macOS and Windows.
- `console-01` · A local console for runs, models and pipelines.
- `release-01` · Installation in one step: binaries for Linux, macOS and Windows on x86_64 and aarch64, plus `cargo install` and Nix.
- `release-02` · An offline check: every command works with no network, and nothing phones home.

## R2 Cluster

- `node-01` · `aither node`: the same binary joins a cluster and sends heartbeats.
- `net-01` · RPC between nodes over mutual TLS.
- `meta-01` · The cluster metadata store, per D4.
- `plan-02` · The distributed planner: it partitions a pipeline across nodes. Proof in Lean that partition and merge preserve the result.
- `sched-01` · Jobs, queues and resources (CPU, GPU, memory), with retries.
- `store-01` · Objects on the cluster's own disks or an S3-compatible store, through `object_store`.
- `train-01` · Data-parallel training across machines, checked against the single-machine run within the stated tolerance.
- `serve-03` · Replicas and routing.
- `guard-01` · Users, tokens and permissions.
- `sim-01` · Deterministic simulation tests with turmoil and Shuttle: nodes fail, the network splits, the answer is unchanged. The cluster reads its clock, randomness and IO through traits, so every failure replays from a seed.
- `ops-02` · `computers` deploys a cluster, upgrades it, and makes the first backup.

## R3 Platform

- `table-01` · Transactional tables, per D6.
- `catalog-01` · Names, permissions and lineage.
- `features-01` · A feature store over tables.
- `tune-01` · Hyperparameter search, built from pipelines.
- `llm-01` · Language models, served on a laptop GPU or a cluster.
- `genai-01` · A gateway and evaluation for language models.
- `connect-01` · Connectors: PostgreSQL, S3, Kafka.
- `guard-02` · Single sign-on (OIDC).
- `release-03` · Version 1.0: stable APIs, an upgrade path, the documentation.

## Out of scope

The Bend plan had these. aither will not build them, because a crate
does the job or the goal does not need it:

- its own SQL engine, PostgreSQL server (`pgb`) or consensus
- its own crypto, TLS, HTTP, codecs or OS layer
- a BI and dashboards product (`bi`)

A vector index (`vector`) and data quality checks (`quality`) wait for
users who ask for them.
