# D4: the metadata store (#632)

**Status: evidence only. The owner has not decided.**

## The question

Where do jobs, runs and the catalog live? The issue has two options:

- **A.** SQLite on a laptop and PostgreSQL on a cluster, both through `sqlx`.
- **B.** `openraft` inside aither, with a local store on each node.

This is a comparison from primary sources, read on 2026-12-22. Nothing was
benchmarked. The only things run here are `cargo tree` and `cargo deny`.

## What the files already cover

| Need | Today | Where |
| --- | --- | --- |
| Save a run, never overwrite one | Yes. A staged directory, `fsync`, then a rename | `main`, [`aither-track`](../../crates/aither-track/src/lib.rs) |
| Readers see whole runs while writers race | Yes | `main`, same file |
| The newest run | Yes, the file `latest` | `main`, same file |
| Named models, versions, stages, history | Yes. One numbered JSON file per change. Two writers cannot publish the same number | `main`, [`registry.rs`](../../crates/aither-track/src/registry.rs) |
| Repeat a run and compare it | Yes, `aither verify` | `main`, [`recipe.rs`](../../crates/aither-track/src/recipe.rs) |
| Results of steps, shared by processes | Yes, in files on disk | `main`, [`aither-cache`](../../crates/aither-cache) |
| Search runs by parameter or metric | No. A reader opens every `run.json` | |
| Jobs, queues, leases, retries | No | `sched-01`, R2 |
| Many machines writing at once | No. It is not designed or tested for a shared network disk | `meta-01`, R2 |

So nothing on one laptop needs a database today. The first piece of work
that needs this decision is `meta-01`, in R2.

## Comparison

| | A. SQLite and PostgreSQL through `sqlx` | B. Embedded `openraft` |
| --- | --- | --- |
| Version | `sqlx` [0.9.1](https://crates.io/crates/sqlx/0.9.1), 2026-11-18 | `openraft` [0.10.2](https://crates.io/crates/openraft/0.10.2), 2026-11-30 |
| License | MIT or Apache-2.0 | MIT or Apache-2.0 |
| Our `deny.toml` | Licenses and advisories pass | Licenses and advisories pass |
| Crates it brings, itself included | 131 (`sqlite`, `postgres`, `tokio`, `rustls` with `aws-lc-rs`) | 71 (with `serde`), before a store or a network |
| To install on a laptop | Nothing. SQLite is [compiled in](https://github.com/transact-rs/sqlx#cargo-feature-flags) (C code) | Nothing |
| To install on a cluster | A PostgreSQL server, with backups and upgrades | Nothing |
| What aither writes | Tables, migrations and queries, tested on two databases | The commands, the [log store, state machine, snapshots and network](https://docs.rs/openraft/0.10.2/openraft/docs/getting_started/index.html), plus any query or index |
| Many writers | SQLite: [one writer at a time](https://sqlite.org/whentouse.html). PostgreSQL: many | All writes go through one leader |
| Many machines | SQLite in WAL mode: [one host only](https://sqlite.org/wal.html). PostgreSQL: yes | Yes |
| Job queue | PostgreSQL documents [`SKIP LOCKED`](https://www.postgresql.org/docs/current/sql-select.html) for queue-like tables | aither writes it as commands |
| A machine dies | PostgreSQL [does not detect it or switch over by itself](https://www.postgresql.org/docs/current/warm-standby-failover.html). That needs another tool | A new leader is elected while a majority is up. Three machines survive the loss of one |
| Look inside with other tools | `sqlite3`, `psql`, any SQL client | Only what aither writes |
| API stability | Before 1.0. Breaking changes to TLS features are [planned for 0.10](https://github.com/transact-rs/sqlx#cargo-feature-flags) | Before 1.0. "[API continues to evolve](https://github.com/databendlabs/openraft#api-status)". Some changes touch data on disk |
| How it is tested | Not compared here | A simulation fuzzer and [Jepsen runs](https://github.com/databendlabs/openraft#status) in its CI |

## What surprised

- **The laptop does not need this decision.** Files cover runs, and the
  registry covers models. The decision can wait for R2 without
  blocking R1, unless run search becomes slow.
- **"No outside database" is not less work.** With B, aither owns the log
  on disk, snapshots, transport, upgrades and queries. The `openraft` guide
  says correctness "highly depends on a reliable store", and that crash
  tests stay with the application.
- **PostgreSQL alone does not survive a dead machine.** Option A is simple
  only if one database server is allowed to be a single point of failure,
  or if someone else runs it.
- **There is a third option.**
  [`hiqlite`](https://github.com/sebadob/hiqlite) is SQLite replicated by
  `openraft`: SQL on every node, with no outside server. Version 0.17.0 of
  2026-11-30, Apache-2.0, 252 crates, passes our license and advisory
  checks. It is a small project (547 stars). It was not run here.
- **`rustls` has deprecated `ring`,** which the reuse table in `ROADMAP.md`
  names. The [`sqlx` README](https://github.com/transact-rs/sqlx#cargo-feature-flags)
  recommends `aws-lc-rs`.

## Reproduce

```sh
mkdir -p /tmp/d4/src && cd /tmp/d4 && touch src/lib.rs
cat > Cargo.toml <<'EOF'
[package]
name = "d4"
version = "0.0.0"
edition = "2024"
license = "Apache-2.0"
[workspace]
[features]
a = ["dep:sqlx"]
b = ["dep:openraft"]
c = ["dep:hiqlite"]
[dependencies]
sqlx = { version = "=0.9.1", default-features = false, features = ["runtime-tokio", "sqlite", "postgres", "tls-rustls-aws-lc-rs"], optional = true }
openraft = { version = "=0.10.2", features = ["serde"], optional = true }
hiqlite = { version = "=0.17.0", optional = true }
EOF
sed 's/all-features = true/all-features = false/' "$AITHER/deny.toml" > deny.toml
for f in a b c; do
  # One line is the package itself: subtract it.
  cargo tree --features $f -e normal,build --prefix none | sed 's/ (\*)//' | grep . | sort -u | wc -l
  cargo deny --features $f check licenses advisories
done
```

`AITHER` is a checkout of this repository.

## Options and tradeoffs

The choice is the owner's. Nothing in R1 waits for it, except perhaps run search.

| | You get | You accept |
| --- | --- | --- |
| **A. `sqlx`: SQLite and PostgreSQL** | Little code of our own. Any SQL tool can read the data | A server to run on a cluster. PostgreSQL does not switch over by itself when its machine dies. Two databases to test |
| **B. Embedded `openraft`** | No outside server. It survives the loss of a machine, from three machines up | aither owns the log on disk, snapshots, network, upgrades and queries |
| **C. `hiqlite`: SQLite over `openraft`** | SQL, no outside server, and it survives the loss of a machine | A small project. The most crates (252). Not tried here |
| **D. Keep files, decide at `meta-01`** | No work and no dependency now | No fast search over many runs. No jobs or leases |

**Proposal, awaiting the owner: D for R1, and lean to A for R2.** Try C for a day
before `meta-01` starts.

**B or C becomes better** if a cluster must survive a dead machine with no other
software installed. A does not meet that goal.
