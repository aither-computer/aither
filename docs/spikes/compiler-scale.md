# Compiler scale (#71)

**Split a program before it grows past 20,000 reachable source definitions.**
On this M4 the 20,000-definition package build took 114 s at the median
and 118 s in its slowest run. The budget is 120 s and 8 GiB. A 20,000-def
chain of small calls built in under 6 s. What the definitions do matters
as much as how many there are.

## Method

[The generator](compiler-scale/run.py) writes a fresh tree per sample.
Each requested size counts the `def` lines in the generated files,
excluding Base and the one `main` entry point.

- **Wide** uses independent U32 expressions. A 16-way tree adds their
  results so each leaf is reachable from `main`. The input comes from
  `IO.thread_count()` at run time.
- **Chain** puts every call on a single path. Each caller adds a constant
  to its callee's answer. Both this and the wide case simplify heavily
  during native compilation.
- **Package** imports separate copies of [crypto.bend](../../crypto/crypto.bend)
  at `f9f0cb7` (43 definitions each). Every copy derives a key from the
  input. Its first byte enters the result. For 20,000 definitions this
  gives 444 copies and 908 definitions in the driver. The checker reads
  the entire modules. Only the reachable parts need native code.
- **Laws** repeats the induction proof of `nat_add_zero` in a
  `PROOF.bend`, each time with its own law and recursive proof. A trivial
  entry point lets us also measure native compilation after proof erasure.
  This measures the cost of many small proofs. Term expansion in one
  difficult proof can still exhaust the stack.

Each compiler invocation runs in a separate process group. The runner
samples the sum of resident sizes in the group about every 100 ms,
including clang. At 20 GiB or 300 s it kills the group. The memory limit
is sampled, so brief peaks can exceed it. The group sum can count shared
pages more than once. The runner also records the maximum RSS from
`/usr/bin/time -l` on macOS (`-v` on Linux). Wall time includes the
wrapper and polling. A build is a fresh `bend FILE -o program`, including
its own checking.

## Results

Apple M4, 10 cores, 24 GiB, Bend 2.0.37, clang 21.1.8. Three rounds,
one invocation at a time. The 1-minute load rose from 2.19 to 4.54
during the main run. All 81 main and six extra invocations passed. The kernel was already
built. [Raw measurements](compiler-scale/results.csv) include all three
rounds, exact bytes, process group samples and exit status.

Medians. Time is in seconds. RSS is the peak reported by `time` in MiB.
Group is the sampled peak of the whole native build in MiB. Size is the
executable in KiB.

| Shape | Defs | Check | Check RSS | Build | Build RSS | Group | Size |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Wide | 5,000 | 0.185 | 195 | 2.096 | 600 | 861 | 68.3 |
| Wide | 10,000 | 0.284 | 330 | 3.776 | 1,043 | 1,442 | 68.3 |
| Wide | 20,000 | 0.390 | 443 | 7.199 | 2,080 | 2,794 | 68.3 |
| Chain | 5,000 | 0.151 | 182 | 1.716 | 428 | 692 | 68.3 |
| Chain | 10,000 | 0.252 | 240 | 3.095 | 756 | 1,184 | 68.3 |
| Chain | 20,000 | 0.337 | 323 | 5.845 | 1,408 | 2,156 | 68.3 |
| Package | 5,000 | 0.405 | 417 | 21.288 | 2,056 | 3,239 | 3,285.1 |
| Package | 10,000 | 0.626 | 546 | 46.908 | 4,700 | 5,384 | 6,514.1 |
| Package | 20,000 | 1.069 | 1,072 | 113.734 | 5,272 | 5,980 | 12,987.6 |
| Package | 22,000 | 1.306 | 1,295 | 131.355 | 5,954 | 7,645 | 14,284.3 |
| Laws | 5,000 | 0.373 | 291 | 0.577 | 275 | 381 | 51.1 |
| Laws | 10,000 | 0.700 | 402 | 0.715 | 354 | 466 | 51.1 |
| Laws | 20,000 | 0.871 | 869 | 0.914 | 566 | 661 | 51.1 |

| Laws | Check with `--verdict` (s) | Peak RSS (MiB) |
| ---: | ---: | ---: |
| 5,000 | 0.583 | 305 |
| 10,000 | 0.896 | 580 |
| 20,000 | 1.524 | 947 |

### Where the build crosses the budget

The [three extra runs at 22,000 definitions](compiler-scale/boundary.csv)
took 146.649 s, 131.355 s and 127.514 s. All three exceeded the time
budget. The largest group sample was 7.49 GiB. The 1-minute load was
4.67 before these runs and 2.68 after them.

![Median time and RSS by number of definitions for the package build. Only time crosses the budget.](compiler-scale/curve.svg)

The largest tested size that stayed under both limits in every run was
20,000 definitions. The crossover for this workload lies between the
last two sample points. The different shapes above rule out a universal
threshold based only on line count.

## How to use the limits

- **build-01 (#76).** Count the distinct source files reached from one
  `main.bend`, including transitive imports. Count their definitions once.
  Keep effect adapters, tests and proofs out of other binaries. When a
  program reaches the limit, separate independent work at a service or
  worker boundary. Moving code to a file the same binary imports saves
  no compilation.
- **build-07.** Track time and peak memory per binary. Treat 10,000
  definitions as a point to review its imports. Plan a split by 20,000
  or earlier if measured native compilation reaches 120 s or 8 GiB.
  Run large builds one at a time. Keep a separate budget for proofs and
  rerun this spike after compiler changes.
- These limits apply to the measured toolchain and machine. Measure
  again on the lab runner before using the times as its CI baseline.

## Reproduce

Run from the repository root with Python 3, Bend, clang, `ps` and
`/usr/bin/time`. Install Lean v4.34.0 for the first build of the proof
kernel (see [the CI setup](../../.github/workflows/gates.yml)). Run
`bend PROOF.bend --verdict` before timing. Keep the output files separate
from the recorded results.

```bash
uptime
python3 docs/spikes/compiler-scale/run.py > /tmp/scale.csv
python3 docs/spikes/compiler-scale/run.py --shapes package --sizes 22000 > /tmp/scale-limit.csv
uptime
```

For a quick check, use `--sizes 100 --rounds 1`. The script records
failures in the CSV, prints a diagnostic on stderr and exits unsuccessfully
if any invocation failed.
