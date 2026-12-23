# Working on aither

One Rust workspace, one `aither` executable. Read `ROADMAP.md` and the
relevant issue in `aither-computer/aither`. R0 replaces the Bend plan;
`bend-final` preserves the old sources. Do not revive Bend gates or add
Bend as a runtime dependency. `CLAUDE.md` and `GEMINI.md` link here.

## Goal

People do machine learning in Rust with aither. Judge a change by the
program a user writes: plain functions and structs, few types, and direct
access to Arrow, DataFusion and the tensor library. Do not wrap a library
only to rename it, and do not add a layer for a single caller. Every CLI
feature must be as easy from a Rust program (`examples/iris.rs`). Do not
extend the Python surface without the owner's decision.

## Workspace

- `crates/aither` owns CLI parsing and service startup. Put reusable code
  in the library crates. Inherit workspace metadata and lints. Pin the
  toolchain in `rust-toolchain.toml`, commit `Cargo.lock`, forbid unsafe
  code, document public APIs, and prefer established crates to new codecs.
- `aither-data` reads CSV into Arrow. DataFusion is behind its `sql` feature,
  because it is most of the build; keep the default build small. `aither-learn` consumes a row-major
  matrix and class IDs. Keep label order, seeded split order and `f32`
  reduction order reproducible. `aither-track` publishes immutable run
  directories. `aither-serve` shares prediction logic with the CLI.
- `aither-http` owns HTTP read limits and timeouts. Keep services on
  loopback. Fail closed on random source errors. Notebook code is trusted
  user code, not sandboxed. Require CSRF and Origin checks even behind an
  authenticated proxy. Never log credentials or commit live cluster data.
- Notebook and console share the [System 1 design](docs/design.md). Test
  the actual UI and proxied paths. Keep the public site separate, static,
  script-free and tracking-free; follow `site/README.md` and publish only
  verified claims.

## Checks

Use `nix develop` or the pinned Rust toolchain and Python 3. Run focused
checks while developing, then the CI gates for the affected code:

```sh
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
cargo deny check
sh site/build.sh
nix flake check
```

On Linux, `python3 crates/aither/tests/offline.py target/debug/aither` runs
every command and service without a network and reports any attempt to reach
one. Add each new command to it: it fails if `--help` lists one that it does
not run.

`cargo test -p aither --test iris` uses the real binary, a temporary runs
directory and an ephemeral loopback port. Include properties (proptest)
and error cases for data boundaries. Check numerical results against an
independent reference and state the tolerance (see `docs/numeric-checks.md`).
Measure performance by alternating baselines and reporting medians.

The divan benchmarks in `crates/*/benches` run in CI with
[CodSpeed](https://codspeed.io), which comments on each PR when a benchmark
gets slower or faster. `.github/workflows/codspeed.yml` runs the
single-threaded ones in CPU simulation and the threads of `aither-exec` in
walltime. Run them locally with `cargo install cargo-codspeed --locked` and:

```sh
crates="-p aither-data -p aither-learn -p aither-wire -p aither-serve -p aither-track"
cargo codspeed build -m simulation $crates && cargo codspeed run $crates
cargo codspeed build -m walltime -p aither-exec --bench parallel
cargo codspeed run -p aither-exec --bench parallel
```

`cargo bench -p <crate> --bench <name>` runs one with plain divan.

Fuzz a decoder that reads outside input: add a target to `fuzz/` and a
small seed. `fuzz/` is a workspace of its own on nightly Rust. A crash it
finds becomes a regression test of the crate. `aither-wire` also has Kani
harnesses in `src/proofs.rs`; `.github/workflows/kani.yml` has the command.
A crate that needs `unsafe` sets its own `unsafe_code` lint, and the nightly
Miri job then picks it up.

A cached step is a plain `fn` with an ID (`aither-cache`). Whoever changes
the function, or anything it calls, changes the ID.

## Pure crates and Lean

Read [decision 01](docs/decisions/01-verification.md). Pure crates such as
`aither-pipe` use only `core`, `alloc` and other pure crates in production.
Represent pipelines as data, not `dyn` closures. Avoid nested-loop exits
and generic instantiations with `&mut` that Charon cannot extract. Keep IO,
randomness and scheduling outside the interpreter.

`aither-plan` decides which task runs next and what a finished task means;
`proofs/PlanLaws.lean` proves that every schedule gives the answer of
`Pipe::run`. `aither-exec` adds only threads, a mutex and the handling of
panics, which no proof covers. Keep every decision that can change an answer
in `aither-plan`, and test the threads with rendezvous, not with timing.

Run `bash proofs/check` on x86-64 Linux with rustup, a C compiler, curl,
tar, zstd, git and jq. The script pins Aeneas, Charon, Rust nightly, Lean
and Mathlib together. It extracts the pure crates into one Lean model,
checks the laws of each crate against it, and fails if a law rests on
`sorry` or on any axiom but Lean's own three. Change the laws with the
implementation; do not edit generated files in `proofs/.lake`, assume the
result, or replace extraction with a mock. CI runs this separately on
proof changes.

To add a pure crate, add `crate:LawsFile` to the list in `proofs/check`,
`crates/<crate>/**` to `lean.yml` and its main theorems to `proofs/Audit.lean`.
The check fails without them, and if a listed theorem is gone.

## Delivery

Use a topic branch and a PR. Link the roadmap issues, review feedback and
required checks, and merge only when green. Do not push to `main` or deploy
machines without the owner's approval. Keep the installation contract in
`package.nix` and [computers](https://github.com/aither-computer/computers)
in sync: CLI flags, ports, runtime tools and writable notebook examples.
After aither merges update the `aither` input in computers, run its flake
checks and test changed deployment paths. Use the owner's private cluster
checkout for a rollout, not a fixture. Keep the exe.dev proxy private.
Check console, notebook execution, existing files and storage afterwards.
