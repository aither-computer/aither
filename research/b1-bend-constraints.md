# Bend 2: constraints and reference designs

Research ID prefix: B1. Date: 2026-11-24. Installed compiler: Bend 2.0.37 (nix). The latest release is 2.0.40 (2026-11-05).
Primary sources: the installed compiler (`share/bend2/guide/*.md`, `bend2/base.bend`, `bend2/comp.ts`, `bend2/main.ts`, `bend2/docs/BendRT/main.typ`), github.com/bendlang/bend (WONTFIX.txt, CHANGELOG.md, issues, releases), github.com/paymog/bend-kit (commit 15667fd, 2026-11-24), github.com/bendlib/bendlib.
"M:" marks a number that this research measured in `scratchpad/src/b1/t/` (Apple M4, 10 cores (4P+6E), 24 GB, Bend 2.0.37, clang 21.1.8, one run each unless stated).

## 1. Summary (10 lines)

1. Bend 2 is a pure, affine, dependently typed language with laws and proofs. It compiles to one C file (clang only) or to JavaScript (Bun). Version 2.0.0 shipped 2026-09-17; 40 releases followed in 7 weeks.
2. Native scalars are `U32`, `F32`, `Char` and `Nat` (a checked 48-bit unsigned immediate). There is no native 64-bit integer and no `F64`. Both are on the "SOON" list (bendlang/bend #1027, #1120), with no date.
3. `String` and every Base byte API are cons lists: 16 B per character (M: about 24 B per character of RSS). `Array<U32>` (4 B per slot, power-of-two size) is the only packed store in Base.
4. There is no garbage collector. Affine values free at `match`; `+` values carry a 24-bit reference count. The native heap reuses memory only in the same size class and never gives memory back to the OS (#1986).
5. Sequential native code runs at 0.8–1.5x of hand-written C on the BendRT suite. 16 threads give 8.8–12.1x. The GPU (Metal, CUDA) gives up to 67x on uniform work and loses on divergent work.
6. On real library code (bend-kit benches), Bend is 1–5x of C/Rust on `U32`/`F32` array loops and on C libraries behind effects, 10–300x on `String`, list and map code, and 10^3–10^4x on emulated 64-bit arithmetic.
7. IO is one event loop (select based, like Node.js) with cooperative `IO.fork` tasks, bounded channels and a pool of up to 64 helper threads for blocking effects. There is no cancellation of a blocking effect.
8. Foreign code enters only as IO effects (a `.c` file and a `.js` twin). C can do anything (dlopen, threads, blocking on helper threads), but there is no ABI promise, no user handle type, and proofs do not cover it.
9. bend-kit (one maintainer, Apache-2.0, 76 packages, started 2026-09-22) is the main reference: HTTP/1.1+2, TLS, Postgres, Redis, SQLite, a journal, a job runner, a content-addressed store, CRDT counters and a soft-float `F64`.
10. For a data/ML platform, the hard blockers today are 64-bit numbers, packed bytes/strings, files above 4 GiB in Base, heap reuse in long-running servers, and the absence of Python or BLAS integration. Each has a workaround through effects or packed `Array<U32>`.

## 2. Hard limits (table: limit, evidence, consequence for a data/ML platform)

| ID | Limit | Evidence | Consequence for a data/ML platform |
|---|---|---|---|
| B1-L01 | Native numeric types are `U32`, `F32`, `Nat`, `Char`. No `U64`, `I64`, `I32`, `F64`, `F16`, `BF16` in Base. | `bend base --types`; `comp.ts` `WORDS = {U32: W32, F32: W32, Nat: W64}`; WONTFIX "SOON: U64 (#1027)", "F64 (#1120)" ("we do not merge PRs for U64 or U128"). #1027 is closed NOT_PLANNED as a PR; WONTFIX keeps it as SOON. | Every int64 key, timestamp in ns, row id above 4·10^9, file offset above 4 GiB, and every float64 column needs a workaround. Parquet/Arrow int64 and double columns do not map to a native type. |
| B1-L02 | `Nat` is an immediate of 48 bits. A result past 2^48−1 fail-stops the program. A `Nat` literal stops at `4294967295n`. | `comp.ts` `NAT_IMM ((1ull << 48) - 1)`, `nat_chk` posts `ERR_NATS`; WONTFIX RUNTIME (#779); guide "A Nat literal past 256n is U32.to_nat(n) ... up to 4294967295n". | `Nat` is a usable 48-bit unsigned counter (M: mul-add-mod loop 2.6 ns per step). It is not signed and it does not wrap: overflow kills the process, it is not a `Result`. |
| B1-L03 | 64-bit integer emulation as `Word(64n)` (a list of 64 `Bool`) costs about 60 µs per multiply-add. | bend-kit `int/bench/README.md`: U64 LCG N=16384 in 1,035.8 ms vs C 0.016 ms; "about 590 to 800 times slower than Python". `time` RFC 3339 trip 5,732x Rust because `I64` is `Word(64n)`. | Do not use `Word(64n)`. Use two `U32` halves. M: a 64-bit add with carry over two `U32` halves (`P{hi, lo}`) plus one `U32` LCG step costs about 1 ns per step (1e8 steps in 98 ms), the same as native `U32` (95 ms). |
| B1-L04 | `F64` exists only as a pure soft-float in bend-kit (`f64`, two `U32` halves). | bend-kit `f64/README.md` "Base has no F64. This is a pure soft-float ... It is slow"; bench: 108 add/mul/div ops in 0.068 ms (about 0.6 µs per op); sqrt about 0.27 µs; `show` 1.16 µs and `read` 2.25 µs per double after table caching. | Float64 aggregation, statistics and model math at scale are 100–1000x slower than native. ML math must run in `F32` (native), or in C through an effect. |
| B1-L05 | `F32` is native (IEEE single) on C and GPU. The checker treats `F32` operations as axioms. | `comp.ts` `f32_add ... f32_rewrap`; WONTFIX SOON "F32 that computes in the checker (#1017)"; aither CLAUDE.md: `{F32.add(1.0, 2.0) == 3.0}` fails. | No proof can compute a float result. Laws about numeric code must be structural, or be tested in `check.bend`. |
| B1-L06 | `String` is a cons list of `Char` (one `SCon` cell per code point). Every Base byte API (`File.read_bytes`, `TCP.recv_bytes`) is a `List<U32>` with one cell per byte. | `base.bend` `type String ... SCon{head: Char, tail: String}`; issue #1987 "16 bytes per character"; M: 16,777,216-char string, 405 MB peak RSS, 101 ms to build and measure. | Text columns cost about 16–24x their UTF-8 size. A 1M-row CSV of 15-char keys peaks at ~450 MB vs ~15 MB in Polars (#1987). Use packed `Array<U32>` (bend-kit `bytes`) for all data paths. |
| B1-L07 | `Array<T>` is a balanced binary tree in the type, one flat block at runtime. Size is a power of two. Indexes are `U32` and wrap. The array is affine (one owner). Depth stops at block class 31. | Guide "Arrays"; `comp.ts` `ERR_ARRS` "an array past the deepest block class 31"; WONTFIX RUNTIME #808 (unbalanced tree fail-stops), #779. | Maximum about 2^31 slots per array (8 GiB of `U32`), inferred from the class cap, not tested. A non-power-of-two dataset wastes up to 2x. An array cannot go down a fork tree without `Array.fork`/`Array.join` (#1376 asks for a read-only borrow). M: 2^24 `U32` fill + sum in 9 ms, 69 MB RSS. |
| B1-L08 | There is no packed byte buffer or byte string in Base. | WONTFIX "No DNS, TLS, crypto or HTTP in Base"; #1987; bend-kit AGENTS.md "Prefer Bytes.Bytes to String ... Array 9–270x faster". | Every IO path must use bend-kit `bytes` (four octets per `U32`) and `.words` effects. Base `File.read_at` over 384 MiB took 1.52 s vs 56 ms in C (#1573). |
| B1-L09 | Base files are limited to 4 GiB: `File.size` answers `U32` (EOVERFLOW past 4 GiB), `File.read_at` takes a `U32` offset. | `base.bend` signatures; #1027 comment by nuxyel. | Model weights (6.8 GB SmolLM2-1.7B) and data files above 4 GiB need bend-kit `files.size64` and `read.words.at(file, hi, lo, max)`. |
| B1-L10 | A def or continuation takes at most 247 words ("an arity over 247"). | `comp.ts` `WIDE = 247`; `bend guide shaders`. | Wide records (a row of 300 columns as fields) do not compile. Wrap large records in constructors. |
| B1-L11 | Literal sizes: a string literal above about 5 KB passes the check but stops the native build. Strings above about 30 KB overflow the `bend file.bend` runner. | aither CLAUDE.md ("the machine stack overflowed"); bend-kit ROADMAP "Big bodies need a native build"; bend-kit #886 (emitter stack overflow on 2.0.40). | Embedded assets (HTML, JS, SQL) must be split into parts or read from files at run time. |
| B1-L12 | Termination is mandatory: structural recursion only, decreasing argument read left to right, no mutual recursion, defs only call defs above them. `@unsafe` turns it off and marks every dependent def as unproved. | Guide "Recursion and Termination"; WONTFIX #770; issue #2147 open ("no forward references and no mutual recursion"). | Servers and loops count down `Nat` fuel. Mutually recursive parsers and interpreters become one def with a selector argument. A query interpreter or a notebook kernel needs fuel or `@unsafe`. |
| B1-L13 | Recursion has no C stack: each def is a segment of a flat state machine; tail calls are loops; non-tail calls push frames on a heap-backed stack. Deep non-tail recursion is limited on the GPU and on the JS lane. | Guide "Under the Hood"; `comp.ts` `STAK_LEN (1ull << 11)`; #1393 (Metal faults at 1023 list elements under a bang); WONTFIX SOON (#798, #802) JS host stack overflow; #2246 `List.sort` overflows at 32,768 items. | Native CPU code handles deep recursion. GPU kernels must be flat loops. JS-target code must avoid deep folds. |
| B1-L14 | Memory model: no GC. A `match` frees the node. Only `+` values have a reference count, and a count saturates at 2^24−1 live copies (fail-stop). Out of memory is a fail-stop, never a `Fail`. | Guide; `comp.ts` `RFC_CNT ((1u << 24) - 1)`; WONTFIX "Allocation failure fail-stops the runtime (#792)", RUNTIME #1267. | A server cannot recover from an allocation failure. Per-request memory limits must be enforced in the program (bound every `max` passed to a receive effect). |
| B1-L15 | The native heap reuses freed blocks only in the same size class; it never coalesces or returns memory to the OS. Peak = sum of per-class high-water marks. | #1986 (open): 4096 small arrays freed, then one big array: 129 MB vs 65 MB. CPU heap reserves address space with `mmap(MAP_NORESERVE)` and doubles up to 2^43 bytes (`corpus_grow`). | A long-running service whose data changes shape (small rows, then a large batch) grows to the sum of its peaks. Plan process restarts or worker processes for batch jobs. |
| B1-L16 | Repeated identical pure work slows down 3–17x over time in one process (free lists lose address order). | #1007 (open since 2.0.26): 24 identical rounds, round time 72 → 250 ms on 1 thread; worse with threads. RSS flat. | Long-running workers (a serving process, a notebook kernel) can degrade. Measure before you depend on one long process. |
| B1-L17 | A native `bend` process can grow without bound. bend-kit reports that three processes (56 GB) filled a 48 GB Mac and caused a kernel panic. | bend-kit AGENTS.md "Memory". | CI and build agents need an RSS monitor (bend-kit uses an 8–20 GiB kill limit). |
| B1-L18 | Checker and compiler scale: the checker is not beta-optimal and recurses on the machine stack; some terms are exponential or overflow (WONTFIX #993, #1075, #1071). An application of ~33,000 defs used 13–18 GiB of compiler RSS (#2038, open). | WONTFIX; #2038; M: 3,000 defs / 30,000 lines: `--check-only` 0.27 s and 235 MB; native build 3.2 s and 647 MB; binary 68 KB. aither notebook server builds in about 3 s. | Small and medium programs check and build fast. A platform-sized monorepo (tens of thousands of defs) needs separate compilation, which does not exist (#2055, #2038 open). |
| B1-L19 | `match` takes only a parameter or a pattern-bound variable. No `if`. `Bool.pick` evaluates both branches. No common-subexpression elimination. | Guide; WONTFIX #812; aither CLAUDE.md idioms. | Code is verbose: helper defs for each computed branch. A plain port of Python logic grows 2–4x in lines (estimate, not measured). |
| B1-L20 | The C output is clang only (14+; 19+ or Apple clang 17 for `!`). Windows is not supported (use WSL). | WONTFIX #773, #788; `main.ts` `cc_find`. | Linux and macOS servers only. Matches the self-hosted target. |

## 3. Effects and foreign code

Mechanism (source: `bend guide effects`, `guide/GUIDE.md` "IO and Concurrency", `base.bend`):

- An effect is a def of type `IO(R)` whose body is two imports: `import "./x.c"` and `import "./x.js"`. Each file registers a host function with `io_eff(CID(Name), fn)`.
- The compiler splices the `.c` file into the program's C source after the runtime. All runtime symbols are in scope. Arguments arrive as `Term*` (a `U32` is the word; a `String` is copied with `io_cstr`; a handle with `io_hand_v`). Results are built with `io_str`, `io_node`, `io_done`, `io_fail`.
- Blocking work has two exits:
  - `io_work(w, call, pack)` runs `call(w)` on a helper thread, then `pack` on the loop. The pool grows on demand to `IO_HELP = 64` threads (`comp.ts` line 3430, `io_work`).
  - `io_wait_on(w, fd, POLLIN|POLLOUT, deadline, more)` parks the effect until the fd is ready or the deadline passes.
- What C can do: any C. bend-kit loads OpenSSL 3, libsqlite3, libz, libzstd, libbrotlidec with `dlopen` and a `BEND_LIB<NAME>` path override (`crypto`, `sqlite`, `storage`, `wire`, `zlib` effs). C can start its own threads (no bend-kit effect does; they use `io_work`). C can call `fsync` and `flock` (`journal`, `storage`).
- What C cannot do:
  - Declare a new handle type. A user law of kind `Type` counts as an open law, so foreign handles are `U32` ids or reuse a Base handle (`File`, `Socket`) (WONTFIX #825). bend-kit `sqlite` uses `U32` ids for databases and statements.
  - Call back into Bend. No mechanism is documented. A "native library target for pure defs" is planned, not scheduled (WONTFIX SOON #813). (Not verified beyond the docs.)
  - Run in pure code. An effect returns `IO`. "Only the event loop runs them, so proofs, termination and the GPU never touch host code" (guide).
- Stability: "The C side tracks the exact compiler version ... a release may rename any of them. There is no ABI promise. Rebuild your effects with every update." (EFFECTS.md). Two versions of one hub package that define the same C effect fail to link (#1533, open).
- Cost of a call: M: a loop of 2,000,000 `IO.now()` binds took 76 ms (about 38 ns per effect step, including the bind), with flat RSS (1.9 MB). An effect that copies a `String` pays the list walk (16 B per char).
- Data crossing: bend-kit's rule is to cross the boundary as `(len, Array<U32>)` with four octets per word (`.words` forms), never as a `String` or a `List<U32>` (AGENTS.md "Repo facts").
- Blocking hazard: an effect that does not use `io_work` blocks the whole event loop. bend-kit `sqlite` `stmt.step` runs on the loop thread (`sqlite.c` has no `io_work`). A long SQLite query stops every other IO task.
- Trust: "Proofs do not cover host code" (AGENTS.md). The hub does not show before import that a package ships C (ROADMAP "Depends on the Bend hub"). `--verdict` refuses any def that relies on foreign code.
- bend-kit's policy ("Pure or native"): use C through an effect for crypto, compression, codecs and OS services, because "pure Bend is about 100x slower than C on byte loops". Use pure Bend where pure code must call it and where laws matter (parsers, protocol logic).

## 4. IO and concurrency

Model (guide "IO and Concurrency"; `comp.ts` `io_wait`, `io_work`):

- One event loop runs a set of computations "one at a time, each runs its pure code, on every core through its parallel calls, up to its next effect". A task that waits on a socket, a sleep or a channel steps aside.
- Consequence: a long pure computation in one task blocks every other task and the fd poll. #1575 (open) asks for an effect that evaluates pure work off the loop thread.
- The poller is `select()` over a dynamically sized fd bitset, rebuilt on each pass by a walk of every parked waiter. n arrivals cost O(n^2) (#1250, open).
- `IO.spawn`, `IO.fork` (returns a `Chan`), `IO.join`, `Chan.new(room)` (bounded), `Chan.send`, `Chan.recv`, `Chan.try_send`, `Chan.try_recv`, `Chan.close`. `IO.within(ms, act)` races a deadline; "the loser is not cancelled". The program ends when every computation is done, or reports a deadlock.
- Timers: `IO.sleep(ms: U32)`, `IO.now() -> Nat` (whole milliseconds). bend-kit `time` adds `mono.raw` (ns) and `wall.raw`.
- Helper threads: blocking file and process effects run on a pool of up to 64 helper threads (`io_work`). File writes are one syscall per call; stdout is buffered; Base has no flush (#2160).

OS services in Base 2.0.37 (`base.bend` lines 168–491):

| Area | In Base |
|---|---|
| Console, env, args | `IO.print`, `IO.write`, `IO.print_err`, `IO.get_env`, `IO.args` (2.0.39 adds `IO.args_bytes`) |
| Files | `File.open(path, mode)`, `read`, `read_bytes`, `read_at(U32 offset)`, `size -> U32`, `write`, `write_bytes`, `close`. 2.0.39–2.0.40 add mode `"x"`, `"r+"`, `File.open_bytes`, positioned writes. |
| Network | `TCP.listen/accept/try_accept/connect/send/try_send/recv/try_recv` (+ `_bytes` forms), `UDP.bind/send_to/recv_from` (+ `_bytes`, `try_`). IPv4 literals only; no DNS, no TLS, no IPv6 in Base. |
| Processes | `Process.run(program, args, input, max_output, timeout_ms)`: no shell, no sandbox, timeouts do not kill descendants. |
| Other | `IO.random_u32`, `IO.thread_count`, `IO.exit`, `IO.die`, `Window.*`, `Audio.*`. |

Missing from Base: directory listing, `stat`, `rename`, `mkdir`, `unlink`, `fsync`/`fdatasync`, `mmap`, file locks, signals, `kill`, `waitpid`, process spawn without wait, Unix sockets, IPv6, DNS, TLS, `sendfile`, epoll/kqueue, cancellation of a blocking effect (WONTFIX #1034), buffered writes with flush (#2160).

What bend-kit adds through effects (effect def names from `grep 'import "./effs'`):

| Package | Effects |
|---|---|
| files | `list_dir.raw`, `mkdir`, `remove`, `rename`, `stat.raw`, `size64`, `temp_dir`, `read.words`, `read.words.at` (64-bit offset as hi/lo), `write.words` |
| process | `spawn`, `wait`, `wait.deadline`, `kill`, `signal.poll`, `run.raw`, `run.bounded.raw`, `read_stdin`, `cwd`, `chdir`, `hostname`, `pid`, `exit.raw`, `etimedout` |
| wire | `connect` (with deadline), `listen`, `accept.deadline`, `send`/`recv` (+ `.words`), `send.words.deadline`, `send_to`/`recv_from` (+ `.words`), `idle`, `tls.connect` (+ `.ca`, `.cert`, `.alpn`, `.alpn.ca`), `tls.send`/`tls.recv` (+ `.words`), `tls.close`, IPv6 test |
| time | `mono.raw`, `wall.raw` |
| journal | `open.words`, `append.words` (fsync), `truncate` |
| storage | `write.temp`, `write.sync`, `write.durable`, `Disk.lock` (flock), `Blob.hash.words`, `inspect` |
| crypto | `digest.words`, `hmac.words`, `hkdf.words`, `pbkdf2.words`, `scrypt.words`, `aead.seal/open.words` (AES-256-GCM, ChaCha20-Poly1305), `rsa.sign/verify(.jwk).words`, `ecdsa.sign/verify(.jwk).words`, `eq.ct.words`, `random.words` |
| sqlite | `db.open/close`, `stmt.prepare/bind.int/text/blob/null/step/column.int/text/blob/kind/reset/finalize` |
| zlib | `gzip.words`, `inflate.words`, `inflate.raw.words`, `zstd.words`, `brotli.words`, `dec.open/feed/finish.id` |
| random | `entropy` |
| dns, tty | resolver socket work and terminal effects (not inventoried in detail) |

## 5. Parallelism and GPU

- Primitive: the parallel let `a b = f(x) g(y)`. The compiler promises nothing about balance: "if one call finishes before the other, the speedup will be sub-ideal" (guide).
- Scheduler (BendRT paper `docs/BendRT/main.typ`): a fixed 128×128 "cube" of rings. Fork grows along rows, work drains along columns. No shared queue, no lock, no work stealing. "Every task is handed to a core exactly once and never moved afterwards." A ring holds 1024 tasks.
- Thread control: `./bin +RTS --threads N -RTS` (1–128, default the CPU count; 2.0.37 takes `--threads N` directly, 2.0.38 changed this, breaking). `IO.thread_count()`. The automatic count ignores a nested cgroup-v2 quota (#2163, open).
- Overhead: a small parallel let wakes every worker: 0.6 ms of system time per let on 16 threads; a mostly sequential program ran 154 ms instead of 92 (#2141, open). A 0.3 ms job "loses to the pool wake-up" (`guide shaders`).
- M: fork tree of 2^16 leaves × 4,000 `U32` steps: 1 thread 367 ms, 2 threads 195 ms, 4 threads 103 ms, 10 threads 54 ms (6.8x on 4P+6E cores).
- GPU path: `f!(x)` ships the call and every parallel call in it to the device. Requirements: macOS Metal with clang 19+ (Apple clang 17+); Linux CUDA 12 or 13 at `$CUDA_HOME`, `/usr/local/cuda` or `/opt/cuda`; the `file.gpu` program must stay beside the binary. `--gpu off` or no GPU runs `!` on the CPU. WSL2 GPUs run `!` on the CPU (#1066). No Vulkan (#811). `!` goes to the GPU only at the root of an IO step (#1065).
- Memory: one heap for CPU and GPU. Zero-copy on Apple unified memory. On CUDA the heap is managed memory; each page faults across PCIe on first touch, about 0.6 ms per bang (#1992); a 3D frame ran at 17–19 FPS on an RTX 4090 vs 120 FPS on an M4 mini (`guide shaders`).
- What runs well: uniform numeric work with a balanced fork tree that ends in flat tail loops over cons lists, 4^7 = 16,384 leaves per bang (one per lane). What runs badly: divergent search, per-lane tree walks, shared `+` structures (an atomic per read), non-tail recursion in a bang, many bangs per frame (`guide shaders` "Do not").
- Measured numbers (BendRT paper, Apple M4 Max, pin 2026-08-31): sequential 0.8–1.5x of a C twin; 16 threads 8.8–12.1x over one; GPU 52–67x on game of life, n-body, mandelbrot, merkle; GPU loses to 16 threads on n-queens (1.24 s vs 0.46 s) and symbolic regression (0.54 s vs 0.29 s). "The CUDA lane is in the source and not measured here."
- ML evidence: a tiled matmul in Bend runs about 4x slower than the same kernel hand-written in CUDA (#1781, open). `llama.bend` loads SmolLM2-1.7B and makes one token in 66 s at 16 threads vs 4.1 s for transformers and 0.5 s for llama.cpp; the load dominates (#1573). bend-kit `f32array` 2^22-element `sum`/`dot` with 8 CPU workers: 0.43 ms, level with NumPy (0.52/0.26 ms).
- M: the GPU build failed on this machine. nix clang cannot build Objective-C Metal code; Apple clang 21 with the Xcode SDK failed with `property 'mathMode' not found on object of type 'MTLCompileOptions *'`. The GPU path was not measured here.

## 6. Performance evidence (one table)

All rows come from `bend-kit/*/bench/README.md` unless marked. Times in ms unless stated. Most runs: Apple M4 Pro, macOS, Bend 2.0.31–2.0.40, clang -O2, rustc -O3, Bun 1.3–1.4, Node 24, Python 3.14. "Ratio" is Bend time / fastest non-Bend time (below 1 means Bend is faster). Where a README has several runs, the row uses the last table in the file.

| Pkg | Workload | Bend | C | Rust | Python | JS (Bun / Node) | Ratio |
|---|---|---|---|---|---|---|---|
| BendRT paper | 12-program suite, 1 thread vs C twin | 2.26–6.18 s | 2.03–6.82 s | | | | 0.8–1.5x C |
| BendRT paper | same, 16 threads / GPU | 0.25–0.62 s / 0.08–1.24 s | | | | | 8.8–12.1x / up to 67x over 1 thread |
| M: this research | `U32` LCG, 1e8 steps | 95 | | | | | ~1 ns per step |
| M: this research | 64-bit add as (hi, lo) `U32` + LCG, 1e8 | 98 | | | | | ~1 ns per step |
| int | U64 LCG (`Word(64n)`), N=16,384 | 1,035.8 | 0.016 | 0.017 | 1.758 | 1.141 / 1.261 | ~65,000x C |
| int | U64 rem, N=16,384 | 988.1 | 0.008 | 0.008 | 1.242 | 0.538 / 0.905 | ~120,000x C |
| int | I32 LCG + div, 1e7 | 10.77 | 10.40 | 10.60 | 3,015.7 | 11.48 / 11.74 | 1.04x |
| int | U16 LCG, 1e7 | 13.07 | 10.34 | 10.42 | 589.9 | 14.0 / 13.4 | 1.26x |
| f64 | 108 soft-float add/mul/div | 0.068 | <0.0005 | <0.0005 | 0.016 | 0.039 / 0.015 | ~4.5x Node; >100x C |
| f64 | show 1000 doubles | 1.164 | 0.499 | 0.181 | 0.686 | 0.167 / 0.197 | 7x |
| f64 | read 1000 doubles | 2.254 | 0.026 | 0.024 | 0.372 | 0.078 / 0.093 | 94x |
| f64 | sqrt 1000 doubles | 0.284 | 0.001 | 0.000 | 0.209 | 0.034 / 0.263 | >100x C |
| f32array | from_bytes, 2^22 f32 | 3.25 | 0.98 | 1.83 | 0.41 (NumPy) | 1.04 / 1.32 | 7.9x |
| f32array | sum (8 workers) | 0.43 | 2.21 | 2.23 | 0.52 | 6.80 / 10.73 | 1.0x (fastest) |
| f32array | max | 3.16 | 2.06 | 0.26 | 0.20 | 3.92 / 5.66 | 16x |
| f32array | dot (8 workers) | 0.43 | 2.27 | 2.26 | 0.26 | 24.8 / 25.1 | 1.6x |
| f32array | map ×2 in place / add in place | 0.49 / 0.45 | 0.25 / 0.34 | 0.24 / 0.36 | 0.26 / 0.36 | 19.1 / 6.1 | 2.1x / 1.3x |
| f32array | geomean vs fastest | 3.1x | 3.1x | 2.6x | 1.4x | 16.3x / 13.2x | |
| stats | mean / variance (F64 soft-float) | 0.250 / 0.804 | 0.005 / 0.012 | 0.005 / 0.014 | 0.025 / 0.263 | 0.536 / 0.464 | 50x / 67x |
| stats | median / histogram | 0.963 / 0.288 | 0.580 / 0.100 | 0.123 / 0.044 | 0.663 / 1.117 | 0.086 / 0.877 | 11x / 6.5x |
| stats | gcd / isqrt over 2M pairs (`U32`) | 121.9 / 10.0 | 120.0 / 28.7 | 112.8 / 4.95 | 303.7 / 226.5 | 787.7 / 176.1 | 1.08x / 2.0x |
| bignum | modsq | 0.890 | 0.023 | 0.024 | 0.023 | 0.031 / 0.039 | 38.7x |
| bytes | fill / sum / slice (packed `Array`) | 43.4 / 34.8 / 18.5 | 15.6 / 10.4 / 7.4 | 14.0 / 7.4 / 7.6 | 11,600 / 14,639 / 9.3 | 112 / 154 ... | 3.1x / 4.7x / 2.5x |
| bytes | find `\r\n\r\n` | 188.1 | 146.3 | 70.1 | 140.6 | 11.8 / 9.4 | 20x |
| bytes | random reads 2^24 | 58.5 | 57.5 | 57.3 | 5,295 | 999 / 103.7 | 1.0x |
| bytes | build 4M bytes one at a time | 41.2 | 1.3 | 1.9 | 144.7 | 18.2 / 8.8 | 32x |
| bytes | geomean, packed Array vs `String` | 6.4x | 1.4x | 1.5x | 34x | 6.4x / 4.9x | `String`: 310x |
| collections | ordered map put / get (N=2^20) | 3,027.9 / 2,852.0 | | 128.7 / 122.8 | 1,352 / 243.7 | 531.7 / 386.7 | 23.5x / 23x |
| collections | hash map put / get | 882.2 / 1,816.8 | | 22.9 / 14.5 | 159.4 / 257.4 | 53.8 / 32.7 | 38x / 125x |
| collections | vec push / get | 2.1 / 1.3 | | 0.6 / 1.2 | 32.1 / 376.5 | 6.5 / 19.1 | 3.5x / 1.1x |
| collections | deque push / pop | 129.9 / 909.3 | | 0.8 / 0.8 | 34.2 / 117.1 | 6.1 / 19.5 | 162x / 1,137x |
| collections | heap push / pop | 536.6 / 1,748.9 | | 8.3 / 44.6 | 164.3 / 1,194 | 22.9 / 152.4 | 65x / 39x |
| json | parse.bytes / encode.bytes (1.36 MB) | 5.3 / 4.0 | 3.5 / 2.9 | 3.0 / 0.6 | 5.0 / 4.2 | 1.5 / 0.6 | 3.5x / 6.7x |
| csv | parse / encode | 6.0 / 11.0 | | 1.6 / 0.6 | 7.6 / 6.1 | | 3.7x / 18x |
| cbor | decode / encode | 18.0 / 29.0 | 22.9 / 6.6 | 33.2 / 7.3 | 73.8 / 83.1 | 37.5 / 29.8 | 0.79x / 4.4x |
| protobuf | decode loop | 2.594 | 0.103 | 0.093 | 0.133 | 4.110 (Bun) | 28x |
| postgres | row decode (wire) | 4.0 | 1.5 | 1.1 | 4.9 | 6.4 / 10.6 | 3.8x |
| redis | RESP3 decode | 16.0 | 8.4 | 20.9 | 126.9 | 33.8 / 52.6 | 1.9x |
| sqlite | insert / select (libsqlite3 effect) | 99.9 / 116.3 | 21.9 / 37.9 | 21.3 / 33.0 | 67.5 / 100.8 | 29.3 / 41.2 | 4.7x / 3.5x |
| commands | fresh commands over SQLite / replay | 104.2 / 35.6 | 39.8 / 6.7 | 41.4 / 6.7 | 78.6 / 23.6 | 61.4 / 15.1 | 2.6x / 5.4x |
| journal | crash recovery scan | 34.4 | 18.2 | 5.5 | 625.8 | 45.5 / 65.2 | 6.2x (an earlier table: 10.6x) |
| runner | journal replay / dead tickets | 438.2 / 662.9 | | 10.7 / 15.5 | 202.1 / 268.1 | | 41x / 43x |
| storage | SHA-256 commit and index load | 30.5 | 4.9 | 8.9 | 2.6 | 3.7 / 5.7 | 11.7x |
| planner | topological plan ×16 | 109.4 | | 1.8 | 24.5 | 8.5 / 11.9 | 61x |
| scheduler | deadline queue | 0.924 | 0.048 | 0.026 | 0.453 | 1.356 | 36x |
| crdt | G-counter gossip / PN gossip | 56.4 / 179.0 | | 83.1 / 170.4 | | | 0.68x / 1.05x |
| resources | lease take/give | 0.3 | 3.9 | 4.1 | 480.4 | 13.4 / 9.0 | 0.08x (different work) |
| authz | policy evaluation vs Casbin | 7.6 | | 36.1 | 820.6 | 38.3 / 54.2 | 0.21x (different work) |
| cache | fill + read | 2,057.8 | | 225.7 | 3,371.6 | 68.7 / 50.7 | 41x |
| gateway | guarded cache hit | 431.9 | | 5.9 | 83.3 | 11.0 / 14.0 | 73x |
| concurrency | par_map 64 jobs, 1 / 8 workers | 92.0 / 46.0 | 110.1 / 13.4 | 111.0 / 21.9 | 5,797 / 843 | 450 / 58.8 | 0.84x / 3.4x (Bend speedup 2.0x vs C 8.2x) |
| crypto | SHA-256 / PBKDF2 (OpenSSL effect) | 20.6 / 8.3 | 7.3 / 8.5 | 35.1 / 23.9 | 5.8 / 8.1 | 5.9 / 6.3 | 3.6x / 1.3x |
| hash | CRC-32 (pure) / Adler-32 / xxh64 / SipHash-1-3 | 6.5 / 15.8 / 4.7 / 4.5 | 0.4 / 0.8 | 3.0 (sip) | 0.4 / 0.8 / 3.1 | 1.6 / 0.7 | 16x / 20x / 6.5x / 1.5x |
| zlib | inflate / deflate, pure Bend | 95.0 / 457.8 | | | 2.9 / 117.6 | 6.8 / 40.2 | 33x / 11x |
| zlib | inflate / deflate via libz effect | 3.9 / 118.2 | | | 2.9 / 117.6 | 6.8 / 40.2 | 1.3x / 2.9x |
| bits | Huffman decode | 5.6–12.3 | 3.0–4.6 | 36.2–37.2 | 1.8–1.9 | 3.1–3.3 | 3–6.5x |
| archive | ZIP read | 6.4 | 1.7 | | 1.8 | | 3.8x |
| tar | decode / encode | 1.0 / 2.4 | 3.2 / 3.7 | 1.6 / 1.1 | 25.4 / 28.7 | 10.4 / 9.1 | 0.63x / 2.2x |
| encoding | UTF-8 encode / decode / hex enc / hex dec | 28.7 / 32.1 / 53.0 / 90.7 | 6.2 / 7.8 / 4.8 / 10.8 | 3.7 / 6.2 | 4.3 / 5.7 / 4.2 / 3.9 | 2.8 / 4.4 / 1.5 / 4.8 | 10x / 7.3x / 36x / 23x |
| unicode | NFC / graphemes (1 MB) | 25.2 / 10.6 | | | 12.0 / n/a | 1.7 / 18.6 | 23x / 0.57x |
| regex | find with captures / ReDoS `(a*)*b` / 2000-instr | 156.1 / 0.1 / 1,138 | 17.8 / 3.9 / 2,641 | | 5.7 / timeout / 0.0 | 0.9 / 524 | 195x / fastest / slowest |
| parse | combinator JSON | 162.9 | | 10.4 (nom) | 1,529.5 | 123.0 (Bun) | 15.6x |
| http | parse request / response (`String`) | 525.1 / 436.0 | 3.8 / 2.3 | 1.7 / 1.4 | 451.4 / 324.4 | 17.0 / 20.7 | 309x / 311x |
| http | encode request | 195.5 | | | 318.7 | | 0.61x vs Python only |
| http2 | frame codec / HPACK / client | 130.6 / 135.4 / 139.5 | 151.2 / 127.6 / 5.2 | | 45.1 / 43.8 / 72.8 | | 2.9x / 3.1x / 27x |
| camber | HTTP server, fixed text, req/s | 24,263 | | 136,985 (hyper), 107,205 (axum) | 48,830 (ASGI), 22,225 (FastAPI) | 57,712 / 80,097 (Fastify) | 0.18x hyper throughput |
| camber | HTTP server, 4 MB echo, req/s | 75 | | 1,065 | 607 | 740 / 692 | 14x lower |
| wire | TCP echo throughput | 513.4 (261 MB/s) | 59.3 | 59.8 | 3,510.8 | 502.1 / 111.8 | 8.7x |
| stream | file to socket copy + checksum | 4.356 | 6.977 | 5.342 | 36.992 | 17.737 | 0.82x |
| files | read and checksum, whole process | 37.36 | 4.15 | 7.62 | 55.41 | 32.93 | 9x |
| hairpin | HTTP client 1000 GETs / with retry | 80.8 / 198.7 | 35.0 | 41.0 / 65.5 | 227.1 / 535.9 | 61.6 / 1,471.9 | 2.3x / 3.0x |
| llm | SSE parse | 40.0 | | 163.0 | 154.1 | 15.5 / 28.4 | 2.6x |
| websocket | frame / stream | 35.0 / 10.6 | | 1.8 / 1.1 | 2.6 / 24.5 | 26.5 / 8.4 (Node) | 19x / 9.9x |
| dns | build / parse query | 41.6 / 13.6 | 15.4 / 12.4 | 31.3 / 20.7 | 1,751.9 / 2,563.3 | 38.4 / 55.5 | 2.7x / 1.1x |
| url | parse / encode | 55.0 / 90.8 | | 40.6 / 10.8 | 128.6 / 289.1 | 31.7 / 53.5 | 1.7x / 8.4x |
| router | route resolve | 472.5 | 33.1 | 4.2 | 444.3 | 513.0 / 1,170.1 | 112x |
| netip | IP parse / CIDR | 146.5 / 126.4 | 53.6 / 15.5 | 25.3 / 7.1 | 1,294.5 / 839.5 | | 5.8x / 17.9x |
| jwt | HS256 / RS256 verify | 241.0 / 777.8 | 29.2 / 119.9 | 15.7 / 888.4 | 185.6 / 445.0 | 151.0 / 201.5 | 15x / 6.5x |
| oauth2 | PKCE / parse | 13.3 / 273.3 | 4.2 | 2.2 / 6.5 | 4.3 / 17.9 | 4.0 / 5.1 | 6x / 53x |
| sigv4 | AWS request signing | 379.4 | 57.4 | 77.0 | 320.1 | 86.0 / 125.6 | 6.6x |
| webhooks | verify 10,000 (Bend 2.0.32, stale) | 15,649.6 | 9.3 | 10.6 | 34.6 | 55.2 / 39.0 | 1,686x |
| migrate | JSON record migration | 45.2 | 18.6 | 10.2 | 33.0 | 9.8 / 10.3 | 4.6x |
| multipart | encode / decode | 4.4 / 7.4 | | 0.1 / 0.5 (Go) | — / 18.3 | — / 0.4 | 38x / 18x |
| notch | JSON log line | 63.0 | | 16.6 | 251.4 | 28.4 / 22.9 | 3.8x |
| template | Mustache render | 41.3 | | 4.2 | 93.5 | 8.3 / 10.1 | 9.8x |
| markdown | CommonMark render | 135.2 | 5.7 | 2.3 | 239.1 | 21.3 / 22.0 | 58x |
| text | Myers diff / Levenshtein / wrap | 8.6 / 15.8 / 13.3 | | 0.5 / 3.2 / 3.9 | 28.3 / 57.2 / 12.0 | 26.5 / 5.0 | 17x / 4.9x / 3.4x |
| fmt | shortest F32 text | 1,950.6 | 45.4 | 45.6 | 138.4 | 104.2 / 98.4 | 43x |
| time | RFC 3339 format+parse, 4096 instants | 1,043.2 | 14.9 | 0.2 | 8.9 | 2.3 / 4.3 | 5,732x (I64 as `Word(64n)`) |
| tty | display width / pad | 6.0 / 11.9 | 3.3 / 3.7 | | 10.5 / 43.0 | | 1.8x / 3.2x |
| random | xoshiro128** next | 14.1 | | 14.9 | | | 0.95x |

Reading of the table:

- `U32`/`F32` loops over packed `Array`, and C libraries behind effects: 1–5x of C/Rust, often faster than Node and Python.
- Code over `String`, cons lists, ordered or hash maps, and string keys: 10–300x of Rust, often slower than Python.
- Emulated 64-bit (`Word(64n)`): 10^3–10^5x of C. Two-`U32` code (hash, cbor, crdt) avoids this.
- Parallel speedup in library code is weaker than in the paper suite (`concurrency`: 2.0x on 8 workers vs 8.2x for C).

## 7. Proof practice

How proofs work (guide "Laws and Proofs", bend-kit AGENTS.md):

- `LAWS.bend` states claims (human-owned). `PROOF.bend` proves each `law x` with `def Laws.x`. `bend PROOF.bend` prints ALL PROOFS CHECK or SOME PROOFS FAIL. `--verdict` rechecks with a small kernel that has a proof in Lean (`bend2/bendtt.lean`) and refuses `@unsafe` and foreign code.
- No tactics. A proof is a def. `{==}` is reflexivity by evaluation. `%e : P` rewrites. Recursion is induction. `exs` asks for a witness.
- Patterns that work (bend-kit `collections/PROOF.bend`, `crdt`, `planner`):
  - Concrete fixtures proved by `{==}` (most bend-kit laws are fixtures; ROADMAP "Prove universal laws" is the top open item).
  - Universal laws over a comparator: pass the comparator and its order facts as templates (`for ~cmp`, `for ~trans`). A `split` helper for goals that branch on a comparison.
  - A proof cannot split on a computed `Bool`: move the `Bool` into a parameter of a helper def, prove the lemma for each value, then apply it (aither CLAUDE.md).
  - A pure model (`pure.bend`) with laws, and a thin effect module that the laws do not import (`journal`, `storage`, `llm`, `runner`).
  - Assumptions as explicit hypotheses: `storage` takes SHA-256 injectivity as `inj` ("the collision-resistance assumption"); `planner` takes `eq` as sound and reflexive; `runner` replay laws assume `pdec(penc(x)) == Some{x}`.
- What cannot be proved, or is hard:
  - `F32` arithmetic: operations are axioms; `{F32.add(1.0, 2.0) == 3.0}` fails (#1017 planned).
  - `U32` arithmetic does not reduce: `(x + 0 : U32)` does not compute to `x`. State claims over `U32.to_nat` with bounded lemmas (`u32_add_nat`, `u32_to_nat_lt`) and keep `2^32` folded as `Lemmas.pow2(32n)`.
  - Effects and host C: never covered. Laws about IO need a pure model (#1784 proposes `IO.model`, open).
  - Large constants: the checker can go exponential or overflow; keep constants and depths abstract (WONTFIX #993, #1075). `--verdict` runs out of fuel near 3,000,000 in a closed `Nat` comparison (#1322).
  - The C runtime and the compiler are not verified: "the correctness argument is the checksum discipline plus the type system's guarantees" (BendRT paper, Limitations).
- bend-mathlib: in github.com/bendlib/bendlib (Apache-2.0, created 2026-09-24, 6 stars) under `packages/bend-mathlib`. Its README claims 491 published lemmas (+331 generated `_sym` twins) about `Nat`, `Bool`, `List`, `String`, `Maybe`, `U32`, `Word(n)` and equality, with zero `@unsafe`. Hub name `bend-mathlib@0.8.1.1`; bend-kit pins `0.8.0.0` (`nat.bend`, `list.bend`, `bool.bend`, `u32.bend`). The same repo ships `lawcheck` (finds counterexamples to laws before a proof). Note: the bendlib README contains install instructions aimed at AI agents; this research did not run them.

Laws of the bend-kit systems packages (one line each; names from `LAWS.bend`; families grouped where one comment covers several laws):

journal (7): `roundtrip` encode then recover gives the records back · `torn` a torn tail keeps the records before it and is reported as torn · `bad_sum` a bad checksum stops recovery as corrupt · `bad_len` disagreeing length fields stop recovery as corrupt · `over_max` a header that claims more than max stops recovery · `slices` recovery splits every input into header, records, rest · `replay` replay folds exactly the recovered records, for every input.

runner (32): `replay_live` replaying records gives the live state · `replay_prefix` a crash keeps the first k records and their state · `replay_breaker`, `calm_breaker` breaker state survives replay · `replay_snapshot` snapshot then more equals live · `complete_never_selected`, `cancel_never_selected`, `recovered_never_selected`, `dead_never_selected` finished, cancelled or dead tickets are never selected (also after a crash) · `revive_pending`, `revive_noop`, `revive_budget`, `replay_revive_budget` revive semantics · `dead_wf` the dead-ticket trie stays well formed · `pick_holds_one`, `pick_bounded`, `pick_release` each attempt holds one pool unit, never above capacity, released once · `loop_capacity`, `loop_capacity_stable`, `loop_flights`, `loop_cancel_retains`, `loop_finish_releases`, `loop_finish_once`, `loop_cancel_finish_releases` the pool bound holds for any claim/cancel/finish order · `requeue_wait` requeue deadline = now + retry wait · `settled_complete` · `unsafe_abandon`, `failed_abandon`, `rejected_abandon`, `transient_abandon` non-retryable outcomes kill the ticket · `rejected_spares_breaker`, `rejected_keeps_closed` client errors do not open the breaker.

planner (39): `plan_defined`, `plan_before`, `plan_once`, `plan_targets`, `plan_closed`, `plan_least` the plan is exactly the dependency closure in a valid order · `plan_cycle`, `plan_cycle_target`, `plan_cycle_path` cycles are excluded and reported cycles are real · `plan_missing`, `plan_missing_chain` missing nodes are real, with a chain · `plan_complete` plan fails only on a true missing node or cycle · `plan_index`, `stale_index` index variants agree · `stale_changed`, `stale_dependents`, `stale_least` staleness is the least closed set · `exec_ready`, `exec_blocked`, `exec_once`, `exec_total`, `exec_fresh` sequential execution rules · `par_ready`, `par_running`, `par_blocked`, `par_once`, `par_once_status`, `par_fresh`, `par_limit`, `par_total`, `par_index` the same for any finish order, with at most `limit` running · 8 `fixture_*` laws (diamond, shared target, cycle, missing, stale, reuse, failure).

retry (33): `budget_step_exact`, `budget_trace_exact`, `budget_bound`, `budget_nested` attempts never exceed the shared budget · `deadline_denies`, `deadline_before_admits` · `delay_le_cap`, `jitter_floor`, `jitter_ceiling`, `wait_le_cap`, `wait_fits_u32` backoff bounds · `plan_settled_stops`, `plan_unsafe_stops`, `plan_failed_stops`, `plan_rejected_stops`, `plan_spent_stops`, `plan_late_stops` stop rules · `failed_counts`, `rejected_not_counted` breaker accounting · `closed_admits`, `open_denies_before_cooldown`, `open_probes_after_cooldown`, `probe_limit`, `done_frees_probes`, `half_success_closes`, `half_failure_opens`, `open_ignores_done`, `closed_success_clears`, `closed_failure_under_threshold`, `window_trips`, `window_expires`, `window_success_resets`, `half_full_denies` circuit-breaker state machine.

commands (5): `duplicate_replays` a duplicate id replays the recorded outcome · `conflict_rejected` a reused id with another payload writes nothing · `accept_recorded` an accepted command writes state, effects and a record of its reply · `refuse_keeps_state` a refusal is recorded · `retry_replays` a retry writes nothing and replays the first outcome.

storage (29): `build_load`, `load_hash` objects load exactly to their hash (under `inj`) · `plan_some`, `sync_load`, `apply_twice` sync plans are complete and idempotent · `gc_load`, `gc_has` GC keeps exactly what retained roots reach · `admit_valid`, `admit_rejects` ingress keeps a store valid and refuses tampered objects · `index_get`, `index_load`, `index_plan`, `index_live`, `index_has_mem` the on-disk index agrees with the model · `digest_cmp_refl/eq/flip/trans` digest order is total · 10 `fixture_*` laws.

authz (17): `deny_overrides_left/right`, `deny_intersect` deny wins · `default_deny` · `intersect_grants`, `restrict_narrows`, `forbid_narrows` · `missing_never_grants`, `forbid_unknown_denies` missing data fails closed · `deny_overrides_comm/assoc/idem/unit`, `intersect_comm/assoc/idem/unit` both combinators are commutative idempotent monoids.

crdt (73): for each of GCounter, PNCounter (`pn_`) and KCounter (`k_`): `merge_comm/assoc/idem` merge is a join · `merge_upper_l/r`, `merge_least` least upper bound · `le_refl/trans/antisymm`, `merge_mono` partial order · `inc_grows`, `inc_valid`, `merge_valid` (PN: `pn_dec_grows/valid`) · `converge` replicas with the same received states agree · `from_cbor_valid`, `cbor_roundtrip` and `from_cbor_*` rejections (trailing zero, over cap, negative, not array/map, unsorted, duplicate, bad id) · `inc_overflow`, `value_sum`, `value_overflow`, `get_missing`, `*_fixture`.

migrate (23): `up1_terms`, `up2_terms`, `down2_terms`, `down3_terms`, `upgrade_terms` steps terminate · `upgrade_valid`, `decode_val_valid`, `decode_valid` valid records stay valid · `chain_v1/v2/v3` the chain equals the direct meaning · `down_up1`, `up_down2`, `up_down3`, `down2_domain`, `up2_restore`, `up2_dropped`, `up2_forgets_note` round trips and what is lost · `key_roundtrip`, `period_roundtrip`, `status_roundtrip`, `shape_roundtrip`, `val_roundtrip` codec round trips.

scheduler (39, in `queue_laws.bend` and `recurrence_laws.bend`; `LAWS.bend` is empty): queue: `take/complete/requeue_equivalent`, `new_ordered`, `select_due`, `select_minimum`, `equal_deadline_fifo`, `enqueue_id`, `cancel_pending_absent`, `cancel_running_absent`, `absent_find`, `complete_one_shot`, `cancel_complete`, `cancel_requeue`, `complete_requeue`, `select_absent`, `absent_selected`, `*_ordered` (5), `enqueue_assigned_id`, `*_keeps_counter` (4), `requeue_token`, `complete_token` · recurrence: `invalid_zero`, `fixed_delay`, `fixed_rate_skip`, `fixed_rate_catch_up`, `replay_bounded`, `future_deadline`, `last_due`, `no_wrapping`, `replay_tick_due`, `accepted_positive`.

resources (16): `available_add_reserved` available + reserved = capacity · `reserve_admits`, `reserve_rejects`, `reserve_capacity`, `reserve_bounded`, `reserve_release` · `release_frees`, `release_foreign`, `release_excess`, `release_capacity`, `release_bounded` (a forged grant cannot break the bound) · `split_parts`, `split_total`, `combine_joins`, `combine_apart`, `combine_total` conservation.

collections (62): ordered map: `omap_get_put(_replace/_other/_same/_other_key)`, `omap_get_del(_other/_same/_other_key)`, `omap_get_missing`, `omap_keys_sorted`, `omap_keys_ascending_puts`, `omap_keys_del(_root)`, `omap_size_del/replace`, `omap_get_after_rotations`, `omap_*_searchtree` (4), `omap_*_weight_balanced` (3), `omap_g_put/del_matches`, `omap_string_keys`, `oset_to_list`, `oset_has_del` · string order: `order_string_refl/eq/flip/trans/fixtures` · vector: `vec_from_list`, `vec_get`, `vec_get_past_len`, `vec_set`, `vec_pop`, `vec_pop_empty`, `vec_pop_to_list` · `deque_ends`, `heap_sort` · hash map: `hmap_get_put(_other/_same/_other_key)`, `hmap_get_del_same/other_key`, `hmap_size_*` (4), `hmap_new/put/del_wf`, `hmap_collision(_get/_size)`, `hmap_replace_collision`, `hmap_missing_collision`, `hmap_high_bit`.

## 8. Toolchain and project health

| Item | Fact | Source |
|---|---|---|
| Build targets | native binary via clang (`-o bin`), C source (`.c`), JavaScript (`.js`, run by Bun), ES module of pure defs (`.mjs`), BendTT for the Lean kernel (`.bendtt`), bundled web page (`page.html -o dir`). JS runs parallel calls sequentially. | `bend --help`, guide "Tooling" |
| Compiler host | The compiler is TypeScript on Bun (`bend2/main.ts`, `comp.ts`, `bend.ts`); `bin/bend` is a 49.5 KB launcher. | nix store listing |
| OS support | macOS (arm64 tested by bend-kit), Linux (glibc 2.34+ for `Process.run`). Windows: no (WSL). x86_64 Mac untested by bend-kit. | WONTFIX #788; guide; bend-kit ROADMAP "Later" |
| Linking | M: hello world binary 69.6 KB, links only `/usr/lib/libSystem.B.dylib`. Foreign libs load at run time by `dlopen`. A program with `Window` links libX11 on Linux and does not start headless (#2192). `!` programs need `file.gpu` beside the binary. | M; `main.ts` link flags |
| Static linking, cross compilation | No flag for either. `main.ts` calls `cc` for the host only. `-o file.c` emits portable C, so a manual cross build is possible (not tested). | `main.ts` lines 440–462 |
| Compiler flags | `-std=c11 -O3`, plus `-x objective-c -fmodules` for Metal. No user CFLAGS hook found. | `main.ts` |
| Package hub (BendHub) | `bend file.bend --publish [name@version]`; import by content hash `0x<hash>/file.bend` or by name. A publish is public and permanent; the license grant to the hub operator is "perpetual and irrevocable"; take-down only for terms breach or law. A package without `LICENSE` is MIT-0. Five new names per account per day. Hub client path guard is POSIX only. | guide "Modules"; bend-lang.com/bendai/terms §18; bend-kit AGENTS.md |
| Release cadence | 2.0.2 on 2026-09-17 to 2.0.40 on 2026-11-05: 40 releases in 7 weeks (13 on 2026-09-18–19 alone). Since 2.0.37: 2026-10-13, 10-20, 10-23, 11-06. Breaking changes ship in patch versions (2.0.38 moved runtime options behind `+RTS`). | `gh release list`; CHANGELOG |
| License | Apache-2.0 (bendlang/bend). | `gh repo view` |
| Maintainers | Higher Order Company team: VictorTaelin (901 commits), nicolas-abril (433), LunaAmora (363), plus outside contributors in 2.0.40 notes. "A small team keeps the language at a size it can maintain" (WONTFIX CAPACITY). | contributors API; WONTFIX |
| Patch policy | Some areas refuse outside PRs: U64/U128/F64 ("we do not merge PRs"); OPEN items ("patches would cost us control of the codebase"). | WONTFIX |
| Issue tracker | 143 open, 774 closed issues (search API, 2026-11-24). 639 issues and 879 PRs opened since 2026-09-18. Of the 400 most recent issues: median time to close 40.6 h, p75 144 h, p90 338 h; 88 of 128 open issues have no comment. Top filer: oxura (134 of 400). | `gh api search/issues`; `issues.json` |
| Stars | 25,855 (bendlang/bend, created 2023-08-29; Bend 1 history is in the same repo). | `gh repo view` |
| Top open issues (data/ML relevant) | #1250 select O(n^2); #1573 file read into `Array<U32>`; #1781 matmul 4x slower than CUDA; #1986 heap reuse by size class; #1987 16 B per char; #1007 slowdown in long processes; #2038 compiler memory at 33k defs; #2141 small parallel let cost; #1575 pure work off the loop thread; #2160 buffered writes; #1393 Metal recursion at 1023; #2139 matvec bench; #1376 read-only Array borrow for fork; #2147 no mutual recursion; #813 native library target. | `gh issue list` |
| WONTFIX list (summary) | DESIGN: lazy `bend file.bend` vs strict binaries (#775); checker skips dead code; `~` templates compile-time; OOM fail-stops (#792); clang only (#773); termination reads left to right (#770); no CSE (#812); checker not optimal (#993, #1075); fallback arm does not refine (#1091); `!` to GPU only at an IO step root (#1065); F32.show tie digit (#1079); compound type args need parens (#1110); `+` param function type (#1111); installer edits no shell file (#995); POSIX hub path guard (#788); base carve-out (#793); handle types are Base laws (#825). CAPACITY: no Windows (#788); no Vulkan (#811); `!` on CPU on WSL2 (#1066); no DNS/TLS/crypto/HTTP in Base (#846); no cancellation of blocking effects (#1034); server helpers stay out of Base (#1106, #1117). OPEN: F32 NaN payload on JS (#797, #872). RUNTIME: unbalanced Array fail-stop (#808); Nat 2^48 and array class 31 (#779); 2^24 copies (#1267). SOON: U64 (#1027), F64 (#1120), F32 in checker (#1017), JS CPS for deep recursion (#798, #802), native library target (#813). | WONTFIX.txt |
| Version drift in aither | aither builds with nix Bend 2.0.37. 2.0.38 changed runtime options (`+RTS`), 2.0.40 added positioned writes, `"r+"`, `Array.get_unchecked`, `U32.popcount/ctz`. The CLI prints "bend 2.0.40 is available". | M; CHANGELOG |

## 9. bend-kit reference designs

License: Apache-2.0 at the repository root (`LICENSE`); no per-package `LICENSE` files. Apache-2.0 allows copying into another open-source project, with the license text, the copyright notice and a statement of changes kept. Hub copies published without a `LICENSE` beside the entry file would be MIT-0 by the hub rule; bend-kit has no package-level `LICENSE`, so the hub license of each published package is not verified. Repository: 1,051 of 1,061 commits by one author (paymog), created 2026-09-22, 16 stars, 60 open issues, status "alpha" ("Breaking a public API is fine"). LOC = lines of `*.bend` outside bench, tests, LAWS, PROOF and check; "C" = lines in `effs/*.c`.

| Pkg (version) | What it implements | Key design decision | Limits | LOC (laws / proof / C) |
|---|---|---|---|---|
| bytes (0.3.3.1) | Packed byte buffer: get/set, slice, append, concat, find, split, cmp, hex, base64, u16/u32/u64 LE/BE | Four octets per `U32` `Array` slot; `append` doubles capacity (200 KB built byte by byte: 0.6 s vs 215 s) | u64 accessors use slow `Int.U64`; affine buffer must be threaded | 3,032 (673 / 528 / 0) |
| int (0.2.0.0) | U8, U16, I32 over `U32`; U64, I64 over `Word(64n)` | Narrow types wrap a native `U32` (1 ns per op) | U64/I64 about 60 µs per op; "Do not use Int.U64 as a hash accumulator" | 1,624 (588 / 447 / 0) |
| f64 (0.1.4.0) | IEEE binary64 add/sub/mul/div/sqrt, int conversion, shortest decimal text | Pure soft-float on two `U32` halves, ties to even; 128-bit cached powers for text | No NaN payloads; about 0.6 µs per op; the Bend team asked bend-kit not to build soft-float "on our account" (#1120) | 3,760 (284 / 276 / 0) |
| f32array (0.2.2.0) | Packed F32 arrays: map, fold, zip, dot, sum, max, slices, Bytes and file load LE/BE | `Array` slot = `Cell` of eight F32; pairwise sum bounds sequential error; parallel `sum`/`dot` above 2^20 elements | `max` 16x NumPy; byte conversion 5–8x NumPy | 3,594 (292 / 155 / 0) |
| wire (0.4.8.1) | Byte-exact TCP/UDP, deadline connect/accept/send, TLS via OpenSSL 3 (dlopen) | `.words` effects move `(len, Array<U32>)`, no list cell per byte; C and Bun twins | 8.7x C on TCP echo; best-effort TLS close drain 250 ms | 516 (0 / 0 / 1,239) |
| http (0.41.0.0) | HTTP/1.1 + HTTP/2 client (redirects, pool of 8 idle per origin, gzip/deflate/br/zstd), HTTP/1.1 server (keep-alive, pipelining, 100-continue) | Bodies are `Bytes`; head parsed once; Content-Length bodies allocated once | 16 MiB body cap and 64 KiB head by default; parse 300x Rust on `String` heads | 9,504 (844 / 701 / 0) |
| http2 (0.6.0.0) | RFC 9113 frames, RFC 7541 HPACK, client connection | Packed payloads; explicit `release_capacity` flow control like Rust h2 | Client 27x C nghttp2 | 3,809 (641 / 347 / 0) |
| crypto (0.2.2.2) | SHA-2/1 digests, HMAC, HKDF, PBKDF2, scrypt, AEAD, RSA, ECDSA, constant-time eq, OS random | All through libcrypto 3 by dlopen (`BEND_LIBCRYPTO`) | Needs OpenSSL 3 at run time; proofs do not cover it | 320 (0 / 0 / 868) |
| files (0.4.0.1) | POSIX paths (pure), list_dir, stat, mkdir, remove, rename, temp_dir, packed reads/writes, 64-bit size and offsets | Pure path functions; reads of at most 1 MiB per call; size as `(hi, lo)` | No fsync here (journal/storage have it); no mmap | 307 (40 / 39 / 465) |
| process (0.5.2.1) | spawn, wait (+deadline), kill, signal.poll, bounded run, stdin, cwd, chdir, pid, hostname | Child leads its own process group; group gets SIGKILL when the call ends | PID reuse is the caller's problem; signals by polling | 157 (32 / 20 / 1,165) |
| journal (0.4.0.0) | Append-only log: checksummed frames, fsync'd appends, crash recovery of the committed prefix | Pure list model with laws; effects only in `journal.bend` | `limit` caps the file size `open` reads (EFBIG); one writer | 388 (127 / 460 / 226) |
| runner (0.20.1.2) | Durable job runner (outbox): journaled queue, resource pool, retry and breaker per target, compaction | Composes journal + scheduler + resources + retry; replay equals live (proved) | Single process; 41x Rust on replay | 2,367 (542 / 1,717 / 0) |
| planner (0.5.1.0) | Dependency plans, staleness, sequential and parallel build execution | Proved closure/order/cycle laws; `par_limit` bound | Reuse safe only with declared deps and source inputs; 61x Rust | 1,254 (615 / 4,280 / 0) |
| scheduler (0.4.4.0) | Pure deadline queues, fixed-rate/fixed-delay recurrence | Core never reads a clock; caller supplies `now` | One state owner; 36x Rust | 1,306 (39 laws in queue/recurrence files) |
| storage (0.8.2.0) | Content-addressed object store: Merkle trees, sync plans, reachability GC, durable disk writes, flock | SHA-256 names, injectivity as an explicit hypothesis | 11.7x Python on commit+load; open issue to bound payload memory (bend-kit #1131) | 1,886 (320 / 1,744 / 335) |
| commands (0.5.1.0) | Retry-safe commands with dedup by id, recorded outcomes, keyed rows and outbox in one SQLite transaction | `decide` is pure; storage is SQLite | Dedup only while records are kept (`prune`); schema breaks between versions | 656 (135 / 44 / 0) |
| concurrency (0.2.0.0) | par_map, par_reduce, worker pool, select over channels, timeout | Balanced power-of-two splits on parallel lets | No cancellation: `timeout` lets `act` run on; 2.0x on 8 workers | 344 (62 / 41 / 0) |
| resources (0.1.0.0) | Bounded capacity pools with affine grants: reserve, release, split, combine | `Grant` is `Type` (not copyable) | No private constructors: a forged grant is bounded but possible | 96 (208 / 144 / 0) |
| sqlite (0.1.0.1) | Prepared statements over system libsqlite3 (dlopen, `BEND_LIBSQLITE`) | `U32` ids for db and statements (no user handle types) | Integers are unsigned 32-bit; `step` blocks the event loop (no `io_work`) | 67 (0 / 0 / 527) |
| postgres (0.3.1.2) | Postgres protocol 3.0 over TCP/TLS, SCRAM-SHA-256, prepared queries, pool | Pure codec fed 64 KiB pieces; wire + dns + crypto | 10 s default step timeout; TLS on by default | 2,172 (330 / 200 / 0) |
| redis (0.3.1.3) | RESP3 client over TCP/TLS, pipelining, pool | Affine `Conn` returned beside each value | No pub/sub, cluster, sentinel yet | 1,865 (275 / 116 / 0) |
| json (0.7.3.0) | RFC 8259 parse/encode over `Bytes` | Numbers kept as text (`Num{s}`); objects as ordered field lists | 3.5x Bun parse | 1,117 (254 / 298 / 0) |
| cbor (0.3.0.1) | RFC 8949 encode/decode | Wide ints as `W64{hi, lo}` | Encode 4.4x C | 785 (895 / 827 / 0) |
| protobuf (0.2.2.0) | Pure proto3 wire codec, `protoc` plugin for typed Bend code | `double` as soft-float `F64` bits; bounded size and depth | 28x Rust | 4,721 (38 / 37 / 0) |
| zlib (0.7.0.0) | Pure DEFLATE/gzip/zlib, plus native gzip, zstd, brotli | Pure codec with laws; native path via libz | Pure inflate 33x Python; native 1.3x | 1,605 (116 / 72 / 642) |
| tar (0.3.0.1) | ustar + PAX path/size, encode and decode over Bytes | No filesystem access in the codec | Archive bounded by `U32` length (4 GiB) | 727 (15 / 11 / 0) |
| archive (0.6.0.0) | ZIP read: stored and DEFLATE, CRC-32 checked | Metadata check is pure; decode is IO (libz) | Read only; `max` total decode | 373 (41 / 20 / 0) |
| regex (0.9.0.1) | RE2 syntax, Pike VM, lazy DFA, captures, Unicode case folding | Linear time, no backtracking; literal prefilters | Captures 195x Node on one case | 8,214 (1,181 / 903 / 0) |
| parse (0.2.0.0) | PEG parser combinators with positioned errors | Backtracking choice over `String` | 15.6x nom | 658 (274 / 227 / 0) |
| collections (0.1.6.0) | Weight-balanced ordered map/set, hash map, vector, deque, binary heap | Comparators and hashes as templates | 23–1,137x Rust | 1,993 (740 / 4,397 / 0) |
| time (0.3.0.2) | Monotonic and wall clocks, Duration, Instant, Gregorian dates, RFC 3339, HTTP-date, TZif | Seconds as `Int.I64` (`Word(64n)`) | 5,732x Rust on format+parse | 2,119 (254 / 173 / 47) |
| random (0.1.0.1) | xoshiro128**, unbiased ranges, F32 in [0,1), shuffle | Pure state threaded by the caller | Not cryptographic; `F64` normal not wired | 168 (65 / 41 / 32) |
| llm (0.16.0.2) | Anthropic Messages and OpenAI Chat Completions clients, SSE streaming | Pure codecs and SSE parser; transport via `hairpin`/`http` | No typed tool use or images yet | 1,299 (234 / 95 / 0) |
| authz (0.1.0.0) | Allow/Deny/Abstain policies, deny-overrides, intersection, fail-closed missing context | Combinators proved to be monoids | Small policy language | 193 (136 / 583 / 0) |
| crdt (0.2.2.1) | GCounter, KCounter (sparse ids), PNCounter with CBOR wire form | Valid states have one form, so list equality is state equality | Counters only (no sets, maps, registers, sequences) | 520 (580 / 1,697 / 0) |
| retry (0.3.0.0) | Shared attempt budget, deadline, bounded backoff with jitter, circuit breaker | Pure, imports only Base | Caller supplies clock and randomness | 260 (325 / 269 / 0) |
| stream (0.5.0.0) | Bounded byte copies between files and TCP/TLS sockets | Packed `U32 & Array<U32>` effects only | Byte cap per transfer | 340 (36 / 35 / 0) |
| hash (0.3.2.2) | FNV-1a 32/64, xxHash 32/64, SipHash-1-3/2-4, CRC-32, Adler-32 over Bytes | 64-bit hashes as `W64{hi, lo}`, not `Int.U64` | CRC-32 16x C (later 4.2 ms after slicing-by-16) | 4,638 (220 / 161 / 0) |
| encoding (0.5.0.1) | UTF-8 encode/decode between `String` and `Bytes` | WHATWG decode with U+FFFD replacement | 7–10x Bun because text is a `String` | 143 (51 / 38 / 0) |

Packages in bend-kit that were not in the checklist: bignum, bits, cache, camber (HTTP framework), csv, dns, fmt, gateway, hairpin (HTTP client with retry), jwt, markdown, migrate, multipart, netip, notch (logging), oauth2, property (property tests), router, sigv4 (AWS signing), stats, template, text, tty, unicode, url, webhooks, websocket, lemmas.

## 10. Gap list (need, what Bend has, workaround, risk level)

| ID | Need (database / distributed / ML) | What Bend has today | Known workaround | Risk |
|---|---|---|---|---|
| B1-G01 | 64-bit integers (keys, offsets, ns timestamps, int64 columns) | None native. `Nat` 48-bit unsigned, fail-stop on overflow. `Word(64n)` is 60 µs per op. | Two `U32` halves (`W64{hi, lo}`, as `hash`, `cbor`); M: add with carry about 1 ns. Multiply/divide need 16-bit limb code. Wait for #1027 (no date). | High |
| B1-G02 | Float64 (aggregations, statistics, double columns) | None native. bend-kit soft-float `f64`, about 0.6 µs per op. | Use `F32` where precision allows; do f64 math in C through an effect on packed buffers. Wait for #1120. | High |
| B1-G03 | Packed bytes and strings for columns and IO | Base strings and byte APIs are cons lists (16 B per item). | bend-kit `bytes` + `.words` effects; design an own string column type as offsets + `Array<U32>`. | High |
| B1-G04 | Large files (>4 GiB), zero-copy load, mmap | Base `File.size`/`read_at` are `U32`; no mmap. | bend-kit `files.size64`, `read.words.at`; custom effect for mmap into `Array<U32>` (not available; #1573 open). | High |
| B1-G05 | Durable writes: fsync, atomic rename, locks, directory ops | Not in Base. | bend-kit `journal` (fsync), `storage` (`write.durable`, `Disk.lock` flock), `files` (rename, mkdir, list_dir, stat). | Medium |
| B1-G06 | Long-running server memory stability | No GC (good), but size-class-only reuse, no return to OS (#1986), slowdown over time (#1007), OOM is fail-stop (#792). | Restart workers; keep allocation shapes stable; one process per batch job; RSS monitors. | High |
| B1-G07 | Many concurrent connections, fair scheduling | One select loop, O(n^2) waits (#1250); pure work blocks the loop (#1575); no cancellation (#1034). | Keep request handlers short; push heavy pure work into separate processes; bound everything with deadlines. Camber measured ~24k req/s vs 107k axum. | High |
| B1-G08 | Thread and task control (pools, priorities, affinity, CPU quotas) | Fork-join with a balance contract; no work stealing; `--threads`; cgroup quota ignored (#2163); small lets cost 0.6 ms on 16 threads (#2141). | Balanced coarse forks (≥1 ms per leaf); set `--threads` from the container quota. | Medium |
| B1-G09 | BLAS / GEMM / GPU tensor kernels | GPU only through `!`; matmul 4x slower than hand CUDA (#1781); CUDA page-fault cost (#1992); GPU not usable on WSL2; no cuBLAS/Accelerate bindings. | C effect that calls Accelerate/OpenBLAS/cuBLAS on packed `Array<U32>` (blocking on a helper thread). Not built by anyone in bend-kit (not verified). | High |
| B1-G10 | Python in notebooks and pipelines | No CPython binding. `Process.run` and bend-kit `process` exist. | Run Python as a child process with a byte protocol; or a C effect that embeds libpython by dlopen (no prior art found). | High |
| B1-G11 | Calling Bend from other languages (UDFs, plugins) | No native library target (#813 planned). JS can import `.mjs` of pure defs. | Run Bend as a separate process (RPC); or use the JS module path in Bun/Node. | Medium |
| B1-G12 | Foreign handle types with safety | WONTFIX #825: no user handle types. | `U32` ids (bend-kit `sqlite`), with use-after-free checks in C. | Medium |
| B1-G13 | Stable FFI across upgrades | No ABI promise; runtime symbols may rename in any release. | Pin the compiler version; rebuild and test effects on each upgrade. | Medium |
| B1-G14 | Networking breadth: DNS, TLS, IPv6, HTTP/2, Unix sockets | Base: IPv4 TCP/UDP only. | bend-kit `wire` (TLS, IPv6), `dns`, `http`, `http2`. Unix sockets: not found. | Medium |
| B1-G15 | RPC, consensus, replication for a distributed system | No RPC framework, no Raft/Paxos, CRDT counters only. Serializers exist (cbor, protobuf, json). | Build RPC over `http`/`wire` + protobuf/cbor; build consensus from scratch (laws help, the event loop limits apply). | High |
| B1-G16 | Scale of the codebase (tens of thousands of defs) | One translation unit; no separate compilation (#2055); 13–18 GiB compiler RSS at 33k defs (#2038); checker stack overflow (#1071 closed WONTFIX). | Split into processes and packages; keep files small; budget build machines. | Medium |
| B1-G17 | Large embedded assets (UI pages, SQL) | String literal above ~5 KB stops the native build. | Split literals (`Page.script.p1` ...) or read files at run time. | Low |
| B1-G18 | Fast hash maps and string-keyed indexes | Base `Map` is a string-keyed trie; bend-kit `HMap` get is 125x Rust. | Integer keys in packed arrays; sort-based joins; C effect for hot indexes. | High (for a query engine) |
| B1-G19 | Proofs about numeric and IO code | F32 axioms; U32 needs lemmas; effects never covered; runtime unverified. | Prove pure models (journal/storage pattern); test numerics in `check.bend`; keep effects thin. | Medium |
| B1-G20 | Platform support | macOS and Linux only; GPU on Metal or CUDA 12/13; clang only. | Matches a self-hosted Linux target. | Low |
| B1-G21 | Clocks with sub-ms resolution | `IO.now` is whole ms. | bend-kit `time.mono.raw` (ns). | Low |
| B1-G22 | Compiler stability | 40 releases in 7 weeks; breaking changes in patch versions (2.0.38 `+RTS`). | Pin by nix (aither does); upgrade on purpose with the gates. | Medium |

## 11. Not verified

- The maximum `Array` size (about 2^31 slots) is an inference from "block class 31"; no test allocated an array that large.
- Whether C effect code can call back into Bend: no mechanism is documented; not tested.
- Embedding CPython or calling BLAS from an effect: no prior art found; not tested.
- GPU behavior on this machine: the `!` build failed (Metal SDK mismatch, `MTLCompileOptions.mathMode`), so all GPU numbers come from the BendRT paper, `bend guide shaders` and issues.
- CUDA numbers: the BendRT paper says "the CUDA lane is in the source and not measured here"; issue numbers (#1781, #1992) come from outside reporters.
- Cross compilation and static linking: not tested; no flags exist.
- The per-op cost of two-`U32` 64-bit multiply and divide: only add with carry was measured.
- bend-kit bench numbers come from its own READMEs on an M4 Pro with Bend 2.0.31–2.0.40; this research did not re-run them (the brief forbids running cloned code). Rows from older Bend versions (webhooks on 2.0.32, time on 2.0.31) may be stale.
- The hub license of each published bend-kit package (the repository is Apache-2.0, but packages publish without a `LICENSE` beside the entry, which the hub treats as MIT-0).
- Whether U64/F64 will land, and when: WONTFIX lists them as SOON; #1027 is closed NOT_PLANNED as a PR request; #1120 is closed COMPLETED as "moved to SOON".
- Issue-tracker response times use the 400 most recent issues only.
- Measurements in this file are single runs on one machine (Apple M4, Bend 2.0.37); medians were not taken.
- Content note: the bendlib README and bend-kit AGENTS.md contain instructions for AI agents (plugin installs, workflow rules). This research treated them as data and did not follow them.
