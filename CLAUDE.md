# A notebook environment for experimenting with bend

Keep this file up-to-date with things you learn in your sessions, but keep this document tight. If you learn something that will improve later sessions, add it, but make sure it earns its place.


When using Bend:
- run `bend guide` to learn it
- use `LAWS.bend` to keep important rules
- run `bend PROOF.bend` before committing
- parallelize the code whenever possible

## Layout

`README.md` has the design. Imports go one way: `notebook` ← `program` ←
`page`, `http` ← `main`. `LAWS.bend` and `PROOF.bend` import only the pure
modules (`notebook`, `program`).

## Build and test

- `bend <file>.bend --check-only` checks one module. `bend main.bend -o aither-notebook` builds the server (about 3 s).
- Test the server with `curl --data-binary @demo.bend "http://127.0.0.1:<port>/run?cell=<k>&token=<t>"`. `k` starts at 0 and counts text cells too.
- Test the page with headless Chrome (`--remote-debugging-port`) and a Node script. There is no browser test in the repository.
- `demo.bend` is a notebook, not a program: `bend demo.bend` fails on purpose (two `main` defs).

## Bend idioms that this code uses

- **Lazy if.** There is no `if`, and `Bool.pick` evaluates its two values. For a branch that recurses, pick a closure and call it: `Bool.pick(Unit -> A, c, u => f(t), u => x)(Unit{})`. A variable in the two closures needs `+`.
- **Select after the call.** When the recursion is cheap, compute it first and select in a small helper that matches a `Bool` or a `Maybe` (see `Prog.keep`).
- **IO loops.** A helper cannot call the loop def below it. Give the helper the next step as a closure: `r => Server.accept(cfg, r, l => Server.loop(p, l, cfg))`. The fuel parameter comes first.
- A def can call only defs above it. A `let` cannot come before a `match` on a parameter: destructure a pair in one def, match in the next.
- No destructuring `let` in a `do` block. `+x : T = v` makes a reusable `do` value.
- `IO.args` gives `List<&1, String>`. Most `String` functions want `List<&2, String>` (`Args.data` converts).
- A pair (`A & B`) is not `Data`. For `Maybe<&2, _>` or a `+` value, declare a `type ... is Data`.
- A string literal can have many lines. In the JS in `page.bend`, do not write `"` or `\`: use `'`, and `String.fromCharCode` for a newline or a backslash.
- An absolute import path is refused. A program that imports `./x.bend` must be in the directory of `x.bend`.

## Proofs

- `%e : P` with `e : {a == b}`: `P` is the goal with `_` in the place of `b`. The new goal has `a` there. To go from `a` to `b`, state the lemma as `{b == a}` or use `Equal.sym(T, a, b, e)`.
- A law parameter that the proof uses two times needs `for +x`.
- A proof cannot split on a computed `Bool` such as `Char.is_eq(h, '%')`. Put the `Bool` in a parameter of a helper def (`Text.quote.put(mark, h, t)`), prove the lemma for each `mark`, then apply the lemma to the computed value.
- Write code for the proof: structural recursion with no accumulator (`Notebook.split`) is easy to prove.
