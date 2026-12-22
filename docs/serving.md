# Serving models

`aither serve` answers for up to 64 models in one process. From a Rust
program, `aither_serve::serve_models` does the same.

| Route | Answer |
| --- | --- |
| `GET /health` | `ok` |
| `GET /`, `POST /predict` | The first model: its run and classes, and predictions |
| `GET /models` | The name, run, features and classes of each model |
| `GET /models/NAME`, `POST /models/NAME/predict` | As `/` and `/predict`, for one model |
| `GET /metrics` | Metrics in the Prometheus text format |

A model is loaded once, when the server starts. Restart the server to serve
a version that was promoted later. The answers at `/` and `/predict` are byte
for byte those of the R0 server, which a test checks against a recorded
exchange.

## Limits

- **Queue.** `--queue` requests (default 32) may wait or run for one model.
  One more gets status 503 with `Retry-After: 1` at once. A full model does
  not affect the others.
- **Connections.** The server takes 32 connections more than the queue, so
  that it can still refuse, and answer `/health` and `/metrics`. Others wait
  in the backlog of the system. With several busy models this limit can
  apply before the queue of any one of them is full.
- **Stop.** On Ctrl-C or SIGTERM the server takes no new connection, gives
  open requests ten seconds to finish, and exits with status 0.
- **Access.** The server listens on loopback and has no login, also for
  `/metrics`.

## Metrics

| Name | Labels | Meaning |
| --- | --- | --- |
| `aither_requests_total` | `model`, `code` | Predictions by status code |
| `aither_request_duration_seconds` | `model` | Histogram from the end of the request body to the answer, without refused requests |
| `aither_requests_in_flight` | `model` | Requests that wait or run now |
| `aither_batch_requests` | `model` | Histogram of the requests in one turn, with `--batch` above 1 |

`model` is a name from the command line, never text from a client, so the
number of time series is fixed. The server does not count requests that end
before they reach a model: unknown names, bodies that are too large or too
slow, and clients that disconnect.

## Batching

With `--batch N`, one worker for each model takes the requests that wait, up
to N, and answers them one after another in one turn. It does not wait for a
batch to fill. Each request goes through the same code as without batching,
so its answer has the same bytes. A property test compares them, with invalid
requests in the same batch. This groups requests; it is not a matrix kernel
that computes many rows at once.

**It does not help the Iris model, so the default is 1.** Medians of 15
rounds, alternating the servers, with the clients on the same machine (a
4-core i5-8350U that was also busy with other work, 2026-12-22):

| Rows | Clients | Batch | Requests/s | p50 (µs) | p99 (µs) |
| --- | --- | --- | --- | --- | --- |
| 1 | 1 | 1 | 3040 | 265 | 565 |
| 1 | 1 | 32 | 2872 | 284 | 537 |
| 1 | 8 | 1 | 14894 | 448 | 1156 |
| 1 | 8 | 32 | 8666 | 860 | 1393 |
| 1 | 32 | 1 | 22864 | 1208 | 3106 |
| 1 | 32 | 8 | 10139 | 3074 | 4305 |
| 1 | 32 | 32 | 12312 | 2495 | 3862 |
| 1000 | 8 | 1 | 2786 | 2118 | 9402 |
| 1000 | 8 | 32 | 821 | 9836 | 11995 |
| 1000 | 32 | 1 | 3458 | 6437 | 23127 |
| 1000 | 32 | 32 | 774 | 40587 | 44929 |

One row costs about 1.4 µs and one request about 250 µs, so there is little
to share. The one worker of a model then loses to all cores. Use `--batch`
only to keep a model to one core at a time. Repeat the measurement with
`cargo run --release -p aither-serve --example batching`.
