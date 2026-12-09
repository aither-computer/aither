# console

The dashboard of an aither cluster. It runs on the main machine and links
the parts of the cluster: the steps of the Iris example, the notebook, the
cluster, its machines and the aither packages. It has the look of the
notebook ([`notebook/DESIGN.md`](../notebook/DESIGN.md)).

```bash
bend console/main.bend -o aither-console
./aither-console --facts /etc/aither/console.csv --port 8100 --token <t>
./aither-console --facts /etc/aither/console.csv --port 8100 --open
```

| Option | Default | Meaning |
| --- | --- | --- |
| `--facts <path>` | `/etc/aither/console.csv` | The facts of the cluster. |
| `--port <n>` | `8100` | The port on `127.0.0.1`. |
| `--token <t>` | a random number | The token of the cluster. |
| `--open` | off | Check no token: the page is always full. Only behind a proxy that checks the users. |

The installer writes the facts as CSV (the parser of `frame`). Each row
starts with its kind:

```text
cluster,<name>,<backend>,<image>,<deployed at>
machine,<name>,<vm>,<roles>,<tailnet address>
link,<title>,<path>,<note>
package,<name>,<version>
```

A row of an other kind, or with an other count of fields, is skipped.

## Access

- `/` with the token: the full dashboard. Each link carries the token.
- `/` with no token, or a wrong one: a read-only page with no links and
  no tailnet addresses, and a field for the token.
- `/health`: `ok`, with no token.
- With `--open`: `/` is always the full dashboard, and the links carry no
  token.

The console has no proxy of its own. On an exe.dev cluster, the image of
[computers](https://github.com/aither-computer/computers) puts nginx in
front on port 8000: `/` goes to the console and `/notebook/` to the
notebook server. Both run with `--open`: the cluster is private, and the
login of exe.dev checks each user.

## Limits

- The facts are the ones of the last deploy. The page shows no live state
  of the machines.
- No laws yet. `console-01` (AIT-185) is the UI framework that the console
  will use.
