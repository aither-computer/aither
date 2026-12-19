# Decision 00: Rust for the code, Lean for the proofs

Date: 2026-12-19. Owner: decided.

## The goal

aither is an ML platform that is fast and correct, and that belongs to
the people who run it. It runs on a laptop or a large cluster, and
whoever runs it owns it.

## The decision

- aither is written in **Rust**, as one Cargo workspace.
- It is built on established open crates: Arrow, DataFusion, Parquet,
  tokio, axum, rustls, sqlx, PyO3 and others (see the reuse table in
  [`ROADMAP.md`](../../ROADMAP.md)). aither writes only what does not
  exist yet.
- The pure cores have specifications in **Lean 4**, checked against the
  Rust code with **Aeneas**. These cores are the pipeline algebra, the
  planner, and the wire and file formats. The category theory goes in
  the specifications and in the shape of the API. It does not need
  higher-kinded types in the running code.
- The central law is **"the cluster gives the laptop's answer"**: running
  a pipeline on many machines gives the same result as running it on
  one. Distribution is a functor that preserves composition. It
  generalises `par_is_seq` from the Bend `tensor` package.
- Floating-point results are checked at run time against a tolerance
  stated in the law, with a fixed reduction order. Integer, byte and
  structural facts are proved.
- Verus may cover consensus code later, if aither writes its own.
  Anneal stays on watch until it leaves alpha.

## Why not Bend

The Bend code reached the Iris milestone, and its gates set the bar for
this rewrite. But the measured limits in
[`research/b1-bend-constraints.md`](../../research/b1-bend-constraints.md)
block the goal:

- **Fast.** Tensors are linked lists. A 512×512 product takes 311 ms. A
  hash-map lookup is 125× slower than Rust. Floats are 32-bit only.
- **Laptop to cluster.** There are no 64-bit integers, files are capped
  at 4 GiB, the heap never returns memory, and there is no Python
  binding.
- **Built on others' work.** SHA-256, HTTP, a PostgreSQL client and TLS
  all had to be written from scratch. In Rust they are dependencies.

## Why not Haskell or Lean 4 for the running code

- **Haskell.** Its numeric, ML and data libraries are thin, and its laws
  are only tested, not proved.
- **Lean 4.** It has a thin systems ecosystem (async, HTTP, database
  drivers) and few contributors. Hot loops would cross a C FFI that the
  proofs do not cover.

Rust plus Lean specifications keeps real proofs where they can be made.
A contributor can fix a bug without learning Lean.

## What happens to the Bend code

- The tag `bend-final` marks the last Bend commit. The Bend packages
  stay in the repository until the Rust workspace reaches parity with
  the Iris path (milestone R0). Then they are removed.
- The open issues of the Bend plan are closed with the label
  `bend-era`. Their intent lives on in the new roadmap. Any of them can
  be reopened.
- These Bend-specific decisions are superseded: #60 (kernel line), #61
  (write, port or copy commodity packages), #597 (interim metadata store).
- These decisions stay open, because they do not depend on the
  language: #62 (license) and #63 (first users).
