# aither: tools for machine learning, written in Bend

The goal is a full ML platform in Bend, in the class of Kubeflow or
Databricks: notebooks, data, training, experiment records, pipelines and
serving. The notebook is one package of many. The structure follows
bend-kit (github.com/paymog/bend-kit): one folder for each package, each
proved against its own laws. Decision of 2026-11-24: packages are
self-contained. They import only Base and each other, not bend-kit or other
hub packages.

Keep this file up-to-date with things you learn in your sessions, but keep this document tight. If you learn something that will improve later sessions, add it, but make sure it earns its place.


When using Bend:
- run `bend guide` to learn it
- use `LAWS.bend` to keep important rules
- run `bend PROOF.bend` before committing
- parallelize the code whenever possible

## Layout

`README.md` has the map of the packages and the file set of a package
folder. `notebook/README.md` and `tensor/README.md` have the designs.

- `docs/repository.md` is the package layer registry. Stage new files before
  `./check all` (it reads `git ls-files`). Keep `PACKAGES` beside `main.bend`.
- Root `PROOF.bend` imports the `PROOF.bend` of each package: one command
  checks all laws. Root `check.bend` runs the `check.bend` of each package.
  Add a line to each for a new package.
- In `notebook/`, imports go one way: `notebook` ← `program` ← `page` ←
  `main`. `main` uses the `http` package. Its laws cover only the pure
  modules.
- First milestone: Iris from start to end (`examples/iris.csv` → train →
  record → serve, from a notebook). Done: `examples/iris.bend` (#58), and
  the speed of tensor for large data (#59) closed the P0 example "Iris, end
  to end".
- `site/` is the website (a Bend program, no laws). `research/` is data.

## Machines

The repository `aither-computer/computers` (local:
`~/projects/aither/computers`) installs aither on machines with NixOS, or
on exe.dev VMs (`backend = "exe"`, the reference backend). One
`cluster.toml` lists the machines and their roles (main, worker, storage);
its CLI installs and deploys them. It pins this repository as the flake
input `aither` (the branch `main`: a pull request reaches the machines after it merges)
and builds `notebook/main.bend` and `console/main.bend` with the pinned
`bend2`. `~/projects/aither/aither-internal` is the cluster directory for
the machines of the owner, and `~/projects/aither/aither-exe` the one for
exe.dev (`https://aither-main.exe.xyz/`); their input is the local
computers checkout.

**Keep computers up to date with this repository.** A meaningful change
here is not complete until computers carries it. Meaningful: a new or
renamed package folder (a folder with `VERSION`), a new program or
service, a change of the notebook flags, port or files, or a new need of
the machines (a tool, a port, a disk, a version of Bend). In the same work:

1. In computers, change the parts that the change touches (often
   `modules/notebook.nix` or `pkgs/`).
2. In computers, run `nix flake update aither`. Then run its gates:
   `nix flake check`, and the VM test of `tests/vm.md` if the install or
   the deploy changes.
3. In aither-internal, run `nix run . -- update` and `nix run . -- check`.
   Ask the owner before a `deploy` to the machines.

## Tracking

GitHub issues of `aither-computer/aither` track the roadmap (moved from
Linear on 2026-12-10; Linear is closed).

- Each issue has a label `pkg:<name>` (a package) or `area:<name>` (build,
  decisions, docs, lab, release, site, iris), and a milestone for its
  phase: P0 Foundations to P4 Platform. The org Project "aither roadmap"
  has the status (Backlog, Todo, In Progress, In Review, Done) and the
  pillar; its README has the phases, the eleven design rules (AD-1 to
  AD-11) and the open decisions. Read it before design work.
- A lower issue number comes first. A title starts with the plan key (for
  example `sql-05`): the texts name an other issue by its key, so search
  for the key. "Blocked by" is a GitHub issue dependency. An issue from
  Linear ends with "From Linear AIT-n": search `AIT-n` to find an old key.
- Before work on a package, read its issue and set it to In Progress on
  the board (github.com/orgs/aither-computer/projects/1; `gh project
  item-add 1 --owner aither-computer --url <issue>` adds a new issue,
  `gh project item-edit` sets a field; needs the `project` scope). After
  the work, update the issue and file an issue for each thing that the
  work left open.
- Each change goes through a pull request that you open. CodeRabbit
  reviews it: answer each comment with a fix or a reason, until it and you
  agree. The ruleset of `main` needs the checks `laws, checks and builds`
  and `lint the workflows` (`.github/workflows/gates.yml`) and the CodeQL
  scan, which runs on a push to the PR (not on a reopen). Then merge it
  yourself. `main` takes no direct push; a workflow deletes the branch of
  a merged PR. Apps open PRs too, so never predict the number of a new
  issue or PR: read it from the answer.
- The older project "Aither Platform" (#14 to #51, label `legacy`) is
  closed: an earlier design. Do not change it unless the user asks.
- Decision #597: the metadata (jobs, runs, catalog) goes in PostgreSQL for
  now, on its own db VM, behind a Bend `meta` interface (#600), through
  `pg` (#598). `pgb` (#601 to #606) replaces that PostgreSQL with a Bend
  server that speaks its protocol.

## Research

`research/` holds the capability inventories that the roadmap issues cite by
ID. Read `research/b1-bend-constraints.md` before you design a package: it
has the measured limits of Bend (no 64-bit number, lists cost 16 bytes for
each item, one event loop, memory that is not returned, no Python binding)
and the speed evidence. The main consequences: use packed `Array<U32>` on
each data path, use many small processes, and keep native C below the
"kernel line" (open decision #60).

## Website

`site/` generates aither.computer (see `site/README.md`). Deploy with
`npx cf deploy ./dist` in `site/`; the global `cf` beta cannot deploy a
directory. Each claim on the site must be true on the day of the deploy.
The site can grow from one page to more pages when the content needs it.
Keep it simple and easy to use.

**Keep the site up to date.** A change that the site describes is not
complete until the site carries it and is deployed: a package that starts
to work or changes its state, a new item on the board, a change of the
count of laws (`grep -c '^law ' */LAWS.bend */*/LAWS.bend`, the sum for the proof
section), or a claim that is no longer true. Build, look at the page, deploy,
and check the live page with `curl` (and the no-tracking check of
`site/README.md`).

## Design

The site keeps its own design. The notebook page and the user dashboards
use the look of the Macintosh System 1 (1984): black and white, 1-bit
patterns, Chicago-like bitmap type, square windows with striped title bars.
`notebook/DESIGN.md` lists the tokens and the parts. Use them for a new page.

## Build and test

- `bend <pkg>/<file>.bend --check-only` checks one module. `bend notebook/main.bend -o aither-notebook` builds the server (about 3 s).
- `bend PROOF.bend` and `bend check.bend` are the two gates. `--verdict` needs Lean v4.34.0 the first time (it builds `~/.bend/bendtt`). The live `pg` checks run with `AITHER_PG_PORT` and the test PostgreSQL of `pg/README.md`.
- A speed claim: take the median of several runs, run old and new in turn, and look at the load first (`uptime`): other work on the cores spoils thread counts. A long run slows down (bendlang/bend#1007): measure at the length that the claim is about.
- Test the server with `curl --data-binary @examples/demo.bend "http://127.0.0.1:<port>/run?cell=<k>&token=<t>"`. `k` starts at 0 and counts text cells too.
- Test the page with headless Chrome (`--remote-debugging-port`) and a Node script. There is no browser test in the repository.
- A file in `examples/` is a notebook, not a program: `bend examples/demo.bend` fails on purpose (two `main` defs).
- Run each example in a README before you write its output. One was wrong until it ran.

## Bend idioms that this code uses

- **Lazy if.** There is no `if`, and `Bool.pick` evaluates its two values. For a branch that recurses, pick a closure and call it: `Bool.pick(Unit -> A, c, u => f(t), u => x)(Unit{})`. A variable in the two closures needs `+`.
- **Select after the call.** When the recursion is cheap, compute it first and select in a small helper that matches a `Bool` or a `Maybe` (see `Prog.keep`).
- **IO loops.** A helper cannot call the loop def below it. Give the helper the next step as a closure: `r => Server.accept(cfg, r, l => Server.loop(p, l, cfg))`. The fuel parameter comes first.
- A def can call only defs above it. A `let` cannot come before a `match` on a parameter: destructure a pair in one def, match in the next.
- No destructuring `let` in a `do` block. `+x : T = v` makes a reusable `do` value.
- `IO.args` gives `List<&1, String>`. Most `String` functions want `List<&2, String>` (`Args.data` converts).
- A pair (`A & B`) is not `Data`. For `Maybe<&2, _>` or a `+` value, declare a `type ... is Data`.
- A string literal can have many lines. In the JS in `notebook/page.bend`, do not write `"` or `\`: use `'`, and `String.fromCharCode` for a newline or a backslash.
- A string literal larger than about 5 KB passes the check but stops the native build (`the machine stack overflowed`). Divide it into parts (`Page.script.p1` ...). Always build after a change to `notebook/page.bend`.
- An absolute import path is refused. A program that imports `./x.bend` must be in the directory of `x.bend`.
- The checker does not compute `F32` arithmetic, even on literals: `{F32.add(1.0, 2.0) == 3.0}` fails. State laws about structure, and compare numbers in `check.bend`. A `main` that is a value shows `F32` work as it is; print from an `IO` main.
- There is no negative number literal (`F32.neg(1.5)`) and no hex literal. `is`, `Kind` and `exs` are keywords, not names. A `Nat` literal stops at `4294967295n`: write `Nat.mul(1796000n, 1000000n)`.
- Destructuring a computed value (`(a, x) = arr[i]`) counts as a match on it: pass it to a helper. `(x, +len) = r` on a variable is fine.
- Speed in a hot loop: a match on a computed `Cmp` mispredicts; pick the operands with `Bool.pick` and compare once (5x in `docs/spikes/w64.md`). A two-field `Data` struct stays in registers in compiled C.
- `IO.now()` counts milliseconds from the start of the program, not from 1970. `track` reads the time with `Process.run("date", ...)`.
- A law about text with numbers: the checker does not compute `F32.show` or `F32.read`. Take "x comes back from its text" as a hypothesis: a type-level def that is a pair of equalities, one for each number (`track/LAWS.bend`, `Fits.run`). A function hypothesis `@x -> {...}` cannot be used two times; a pair of proofs can be taken apart once each.
- A `do` block works with a monad of a module through its alias: `do T.Try<T.Tensor>:`. A bound value that the block uses two times needs `+x : A <- m`.
- bend-kit's notes say that a parameter cannot be matched in one arm and used whole in an other (not tested here). `Tensor.matmul.go(sa, sb, sa, sb, ...)` passes it two times to be safe.
- A self-call must shrink an argument, read left to right: put the list that shrinks first (`Csv.parse(toks, state)`).
- `Kind` is a keyword. `List.map` and `List.all` take `&1` lists: write a small map for a `List<&2, _>`.
- A `+` value must be `Data`: a type alias is `def Row() -> Data:`. `Try(A)` is a `Type`: match it before you reuse the value. `Result<&2, &2, E, A>` is `Data` (`pg`'s `Rows()`); `Result<&2, &1, E, A>` can hold a `Type` such as a socket.
- Constructor names are global: `Close`, `Key`, `Ready` and `Empty` are taken by Base (`bend base --types`). A name taken twice in one file fails as a "duplicate declaration".
- A linear value (a socket, a `Conn`) cannot go into the two closures of a lazy if. Turn the choice into a small `Data` type first, then match on it (`Ask.of` in `pg/pg.bend`).
- A def can call only defs above it, so write helpers before their callers. In a file of many IO helpers, list each continuation helper before the def that passes it.
- A parallel let over a list: divide with `List.take` and `List.drop`, fork, then `List.append` (`Mat.par`). A law such as `par_is_seq` proves it equal to the plain recursion with `take_drop` and a split lemma.

## Proofs

- `%e : P` with `e : {a == b}`: `P` is the goal with `_` in the place of `b`. The new goal has `a` there. To go from `a` to `b`, state the lemma as `{b == a}` or use `Equal.sym(T, a, b, e)`.
- A law parameter that the proof uses two times needs `for +x`.
- An equality hypothesis used two times can be `for +e`. A function hypothesis cannot.
- A proof about `U32` must not make the checker compare a `U32` form with its `Word` form by evaluation: it expands `2^32` (`Nat.double` recurses on unary numbers) and overflows the stack. Rewrite with a definitional lemma first (`u32_to_nat_def` in `core/lemmas/PROOF.bend`). In general, a closed `pow2(32n)` must not meet a different term: take `x` with `hx : {x == pow2(32n)}` and rewrite once with `hx`. Use the general lemmas of `core/lemmas` before proving a new one.
- A proof cannot split on a computed `Bool` such as `Char.is_eq(h, '%')`. Put the `Bool` in a parameter of a helper def (`Text.quote.put(mark, h, t)`), prove the lemma for each `mark`, then apply the lemma to the computed value.
- When the code computes a class again (`Class.of(h)`), give the lemma a class `k` and `e : {k == Class.of(h)}`, then match on `k`: the match refines `e` (`frame/PROOF.bend`).
- Write code for the proof: structural recursion with no accumulator (`Notebook.split`) is easy to prove.
- A lazy if in the code is fine for a proof: rewrite the computed `Bool` with a hypothesis inside the unfolded `Bool.pick(...)(Unit{})` (`pg/PROOF.bend`, `cstr_cut`). U32 arithmetic on a variable is not computed: take "the length comes back" as a hypothesis (`Fits.size`) and test it in `check.bend`.
- A proof must spell each term it rewrites. Split a def that builds a long term into small defs (`Fit.ctx`, `Fit.zero` in `learn`) so that the proof can name the parts.
- A plain `let x = K{...}` can fail with "cannot infer". Pass the constructor straight into a typed parameter instead.
