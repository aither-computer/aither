# The cost of a Bend worker (#69)

Use a fresh worker for a job with at least **22 ms of computation** and a
small payload. For shorter jobs, batch compatible requests or reuse a
worker within a single job. On eight workers, 1,000 jobs with about 1 ms
of computation each took **0.971 s** with a fresh process per job. That
passes the 10 s target in every round. Keeping eight processes for the
batch brought the median down to **0.180 s**.

## Measurements

Apple M4, 10 cores (4 performance and 6 efficiency), 24 GiB, Bend 2.0.37,
clang 21.1.8. Five rounds with the modes alternating order. The 1-minute
load was 2.64 before the run and 3.08 after. The tables give the median
of the five per-round statistics in [results.csv](workers/results.csv).

| One request | Samples per round | p50 | p99 |
| --- | ---: | ---: | ---: |
| Spawn through first 64 B reply | 201 | 1.907 ms | 2.233 ms |
| Same, including shutdown and wait | 201 | 2.181 ms | 2.515 ms |
| Warm pipe, 64 B each way | 201 | 13.375 µs | 20.125 µs |
| Warm pipe, 64 KiB each way | 101 | 52.083 µs | 62.833 µs |
| Warm pipe, 16 MiB each way | 101 | 9.152 ms | 10.725 ms |

An idle worker after its first 64 B reply used 1,933,312 resident bytes
(1.84 MiB). This is the RSS from `ps`, before a large request grows the
heap. A 16 MiB transfer in both directions moves 32 MiB of payload in the
measured 9.152 ms, about 3.67 GB/s counting both directions together.

| Workers | Mode | 1,000 jobs | Jobs/s | Fastest to slowest round |
| ---: | --- | ---: | ---: | ---: |
| 8 | Fresh | 0.971 s | 1,030 | 0.957–1.091 s |
| 8 | Pool | 0.180 s | 5,557 | 0.175–0.195 s |
| 10 | Fresh | 0.984 s | 1,016 | 0.973–1.011 s |
| 10 | Pool | 0.167 s | 5,975 | 0.155–0.170 s |

The 10-worker runs used one worker per logical CPU. More concurrent
spawns made little difference to throughput. The pool helped most because
a single spawn and shutdown cost about twice the compute time of these
jobs. The Python driver, OS scheduling and pipe copies all count towards
the end-to-end times.

## Method

[worker.bend](workers/worker.bend) is a compiled Bend program. Each
process runs with `--threads 1`. [pipe.c](workers/pipe.c) supplies only
the blocking pipe operations and buffer conversion. It uses `io_work`,
checks the length before allocating and transfers all bytes across short
reads and writes. The event loop copies between a staging buffer and
packed `Array<U32>` words. The measured round trip includes those copies.
This adapter targets the native little-endian runtime of Bend 2.0.37.

[run.py](workers/run.py) spawns a separate process group per worker.
A request has a 4-byte length prefix plus the payload size shown in the
table. The first three words of the payload are the request id, number of
iterations and seed. The worker runs xorshift32 in Bend and returns the
same frame with the resulting word in place of the seed. Zero iterations
give an echo. The driver checks every reply against a separately computed
answer, including the id and the padding. It tests a bad length and a
truncated request before taking timings.

The driver calibrates once against the median of 31 warm requests, after
subtracting a no-work round trip. The recorded run used 720,894 dependent
steps per job. The warm median of the computation alone was 1.040 ms
across rounds, with per-round estimates of 0.996–1.067 ms. Each request
uses a monotonic deadline of 10 s. The driver sends a zero-length stop
frame, waits for EOF and reaps the child. On an error or deadline it kills
the worker process group and waits for the child. Each batch includes
pool startup, validation and shutdown. Each lane has one request in flight.

## Recommendation for node-04

For a small job, take the full fresh-process median of 2.181 ms as the
fixed overhead H, including a 64 B exchange. H is below 10% of **compute
time** when compute time exceeds 10H, or 21.81 ms. If measured against
**total elapsed time**, the crossover is 9H, or 19.63 ms. Round the
stricter value up to 22 ms. Use at least 26 ms for the measured p99.
For a larger request, budget the extra transfer separately. Reusing a
worker does little for a job dominated by a large copy.

Use a versioned frame in production. The experiment's smaller header is
enough to measure the pipe and test correlation.

- Use a 24-byte little-endian header. Allocate 4 bytes for payload length,
  2 for protocol version, 2 for kind (request, success, error or stop),
  8 for request id and 8 for remaining time in microseconds. Reject
  unsupported versions, excessive lengths and exhausted time budgets
  before reading the payload. Enforce a negotiated cap, initially 16 MiB.
- Echo the request id. An error reply carries a stable numeric code and
  bounded text. A partial frame, wrong id, hung worker or unclean exit
  fails the request. The parent owns the absolute monotonic deadline
  through write, read and wait. Reap the group on failure. Only the
  scheduler may decide whether a job is safe to retry.
- Start fresh for different principals, environments or user code.
  Reuse only for bounded batches of the same trusted operation and
  context after disposing of request state. Retire workers on errors,
  memory growth or sustained slowdown. See B1-L15 and B1-L16. This
  short experiment cannot establish a safe lifetime for a long-lived pool.

## Reproduce

Use the pinned Bend compiler, clang, Python 3 and `ps` on a little-endian
Mac or Linux host. Run from the repository root on a quiet machine.

```bash
uptime
python3 docs/spikes/workers/run.py > /tmp/aither-worker-results.csv
uptime
```

The runner builds in a temporary directory. Use `--rounds 1` for a smoke
test. The lab run is a separate measurement.
