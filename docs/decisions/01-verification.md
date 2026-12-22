# Decision 01: how aither checks its code

Date: 2026-12-19. Owner: decided. Follows [decision 00](00-rust.md).

## The decision

aither uses one proof system for its laws, plus cheap tools everywhere
else.

| Layer | Tool | What it gives | Who has to learn it |
| --- | --- | --- | --- |
| Laws of the pure crates (`aither-pipe`, `aither-plan`, `aither-wire`) | **Aeneas** (with Charon) into **Lean 4** and Mathlib | Kernel-checked proofs about the Rust code as written | Whoever changes a pure crate |
| Panics, overflow and bounds in codecs and `unsafe` code | **Kani** (`cargo kani autoharness` first, contracts later) | A bounded proof that these cannot happen | Nobody to start with: autoharness needs no code |
| Every crate | **proptest**, or **bolero** where a harness should also run under Kani and a fuzzer | Properties checked on many inputs, with shrinking | Every contributor |
| Codec decoders | **cargo-fuzz** | Crashes found on hostile input | Nobody: it runs in CI |
| `unsafe` and SIMD crates | **Miri**, as a nightly job | Undefined behaviour found on the paths the tests run | Nobody |
| The cluster | **turmoil** and **Shuttle**, with an injected clock, RNG and IO | Faults and schedules that replay from a seed | Whoever changes the cluster |

## Why Aeneas

- **It is the only Rust-to-Lean tool that can handle our crates today.**
  It turns traits into type classes, handles `Vec`, loops, closures and
  `&mut`, and treats overflow and out-of-bounds as failure.
- **It is proven at scale.** Microsoft's SymCrypt ships ML-KEM and SHA-3
  verified this way: 16.7K lines of Rust and 237K lines of Lean
  ([arXiv 2609.15648](https://arxiv.org/abs/2609.15648)). Plonky3 and
  RISC Zero use it too.
- **Mathlib comes with it.** The Aeneas Lean library depends on Mathlib,
  so `Mathlib.CategoryTheory` is already there for the laws of the
  pipeline algebra.
- **The proofs are kernel-checked.** No SMT solver has to be trusted.
- **It is Apache-2.0,** the license of aither from [decision 02](02-license.md) on.

## Rules this sets for the pure crates

- **The pipeline is data.** It is an enum of `Id`, `Step`, `Seq`, `Par`
  and `Swap`, which an interpreter runs. It is not built from
  `Box<dyn Fn>`, because Aeneas does not support `dyn` (issues
  [#1500](https://github.com/AeneasVerif/aeneas/issues/1500) and
  [#1343](https://github.com/AeneasVerif/aeneas/issues/1343)). A data
  pipeline is also the free symmetric monoidal category, which is what
  the planner rewrites.
- **No `dyn`, no `break` out of a nested loop, no generics instantiated
  with `&mut`.**
- **One fixed version set.** CI pins the Aeneas commit, its Charon pin,
  the Lean toolchain and Mathlib, and upgrades them together.
- **The laws live in Lean, next to the generated model.** The symmetric
  monoidal structure is written over the generated functions, which
  return `Result`. A contributor who changes only an IO crate never
  touches Lean.
- **All pure crates go into one model,** because Charon sees the source
  of a function only in the crate it belongs to. Each crate has its own
  laws file. `proofs/Audit.lean` prints the axioms under every theorem
  and accepts only `propext`, `Classical.choice` and `Quot.sound`.

## Risks

- **Aeneas and Charon are beta,** with no releases. Charon promises API
  breaks. Some users report that generics with trait bounds had to be
  monomorphised.
- **Mitigation: `build-02` is a spike as well as a gate.** It extracts
  `aither-pipe` and proves associativity in CI. If that fails, the
  fallback is a hand-written Lean model of the pure crate, compiled and
  differentially tested against the Rust with proptest. That fallback
  is weaker, because the link between model and code is tested, not
  proved. Use it only if the spike fails.

## Tools not chosen

- **Verus.** A strong tool with good users (AWS, Asterinas, Anvil), and
  Vest covers verified parsers. But it would be a second proof system,
  with SMT trust and no category library. Case studies run about five
  lines of proof for each line of code. Reconsider only if aither
  writes its own consensus. `openraft` is the plan.
- **hax.** Its Lean backend now runs on a fork of Aeneas, and its Lean
  library changes often. Aeneas directly is one layer fewer.
- **Anneal (Google).** Alpha. It handles only pointer-free scalars, with
  no references, structs or generics. Watch it for SIMD kernels.
- **Creusot.** Its trait `#[law]`s fit algebraic laws well, but it
  needs nightly Rust and a large Why3 and OCaml install, it is LGPL,
  and it has no kernel.
- **Flux.** Cheap refinement types for bounds and overflow. Kani covers
  that need for now. Revisit if bounds bugs appear.
- **Prusti.** Untouched from 2024-03 to 2026-10. Not reliable enough.
- **madsim.** No release since 2025-10. turmoil is maintained by the
  tokio team.

## What no tool covers

No tool verifies async Rust. The cluster is designed as a synchronous
state machine behind traits for the clock, randomness and IO. The pure
planner holds the proved part. The async shell is tested with turmoil
and Shuttle.

No tool verifies the threads of `aither-exec` either. The scheduler they
share is a pure state machine in `aither-plan`, called under one mutex, and
the laptop law covers every order of those calls. What is trusted and only
tested: that the threads follow the protocol, the wake-ups, catching a
panic, and `std`.
