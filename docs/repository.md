# Packages and programs

Each package lives in one top-level folder. Give it a four-part `VERSION`,
a `README.md` with a runnable example, pure modules, `LAWS.bend`,
`PROOF.bend` and a runtime `check.bend`. Put effects in separate modules.
Import each package proof and check in the two root files. A group of
submodules can split its laws into subfolders as in `core/lemmas`. A
`VERSION` makes the folder available on a machine. Keep development
tools and the site generator out of the installed packages.

## Layers

Import only Base, other modules of the same package, and packages with
a strictly smaller layer number. No cycle is allowed, even inside one
package. Choose the lowest layer above all the packages a new package
imports. Add its row in the same change. If a lower layer needs a type,
move the type down. For example, a capability `Cap` shared by table and
store belongs at or below table.

The import checker reads this table. Use a positive decimal layer number
below 1000 and one plain directory name per row. A row reserves a place
on the roadmap and does not imply that the package is implemented.

| Layer | Package | Group |
| --- | --- | --- |
| 10 | core | Foundation |
| 20 | sim | Simulation |
| 20 | os | System |
| 30 | codec | Encoding |
| 40 | crypto | Cryptography |
| 50 | column | Data |
| 50 | tensor | Data |
| 60 | interop | Arrow and Parquet |
| 60 | grad | Differentiation |
| 70 | table | Tables |
| 70 | learn | Learning |
| 80 | sql | Query |
| 90 | engine | Execution |
| 100 | frame | Data frames |
| 110 | net | Services |
| 110 | http | Services |
| 110 | pg | Services |
| 120 | node | Services |
| 120 | meta | Services |
| 120 | pgb | Services |
| 130 | raft | Services |
| 140 | store | Services |
| 150 | sched | Services |
| 160 | guard | Services |
| 200 | pipeline | Platform |
| 200 | live | Platform |
| 200 | connect | Platform |
| 200 | catalog | Platform |
| 200 | quality | Platform |
| 200 | ops | Platform |
| 200 | python | Platform |
| 200 | train | Platform |
| 200 | tune | Platform |
| 200 | track | Platform |
| 200 | features | Platform |
| 210 | serve | Platform |
| 220 | vector | Platform |
| 230 | genai | Platform |
| 300 | notebook | Products |
| 310 | console | Products |
| 310 | cli | Products |
| 310 | bi | Products |
| 310 | site | Products |
| 900 | build | Development tools |

## Programs and checks

A delivered binary has a folder with `main.bend` and `PACKAGES`.
List the packages reached from that file, one name per line, including
its own. Importing one module of a package does not pull in the
dependencies of its other modules. Keep benchmarks, demos and runtime
checks under their own names.

Run `./check all` from the root. The import gate reads the working copies
of files listed by `git ls-files -z`. Stage new files first. The two root
aggregators may import any package. Example notebooks, research and
experiments in `docs/` are outside the package graph. Production code
cannot import them. Use relative paths inside the checkout. Bend 2.0.37
accepts `../` in imports. Files reached from any `PROOF.bend` must be
pure, including the proof itself. An IO type, IO operation or quoted
foreign implementation makes a module effectful. Keep native sources
tracked alongside the module that uses them.

For CSV input, import `frame/file.bend` for `Frame.load` and
`frame/frame.bend` for pure operations. Import `frame/learn.bend` for
`Try.frame` and `Data.frame`. These adapters moved out of `frame/frame.bend`
and `learn/learn.bend` to keep the proofs pure and the learning package
independent of data frames. See [the Iris notebook](../examples/iris.bend).

## Copied code

Before copying code, verify its license at the exact revision and follow
[decision #61](https://github.com/aither-computer/aither/issues/61).
Record the source URL, revision, files, copyright, license and local
changes in the receiving package's `THIRD_PARTY`. Keep the original
notices in the files. Include the license text and any required
`NOTICE` alongside the copy, and preserve them on redistribution.
If the rights are unclear, do not copy. A notice alone grants no rights.
