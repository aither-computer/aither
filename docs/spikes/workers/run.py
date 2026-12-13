#!/usr/bin/env python3
"""Benchmark the native worker on bounded pipes. Run from any directory."""

import argparse
import csv
import math
import os
import select
import signal
import struct
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager, suppress
from pathlib import Path
from statistics import median

HERE = Path(__file__).resolve().parent
SIZES = (64, 65536, 16777216)
JOBS = 1000
SEED = 12345


def reference(n):
    x = SEED
    for _ in range(n):
        x ^= (x << 13) & 0xffffffff
        x ^= x >> 17
        x ^= (x << 5) & 0xffffffff
    return x


def frame(size, number, iterations=0, seed=SEED):
    body = struct.pack("<III", number, iterations, seed)
    padding = (bytes(range(256)) * ((size + 255) // 256))[:size - len(body)]
    return struct.pack("<I", size) + body + padding


def transfer(fd, buf, writing, deadline):
    view = memoryview(buf)
    while view:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError("pipe deadline")
        try:
            count = os.write(fd, view) if writing else os.readv(fd, [view])
        except BlockingIOError:
            select.select([] if writing else [fd], [fd] if writing else [], [], remaining)
            continue
        if count <= 0:
            raise EOFError("incomplete pipe transfer")
        view = view[count:]


@contextmanager
def worker(command):
    process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               bufsize=0, start_new_session=True)
    try:
        for channel in (process.stdin, process.stdout):
            os.set_blocking(channel.fileno(), False)
        yield process
        transfer(process.stdin.fileno(), bytes(4), True, time.monotonic() + 2)
        # Wait for EOF before waitpid to avoid a one-millisecond polling
        # delay on every short-lived process.
        ready, _, _ = select.select([process.stdout], [], [], 2)
        if not ready:
            raise TimeoutError("worker shutdown")
        if os.read(process.stdout.fileno(), 1):
            raise ValueError("unexpected extra reply")
        if process.wait(timeout=2):
            raise RuntimeError(f"worker exit {process.returncode}")
    finally:
        if process.poll() is None:
            # The child may have exited since poll().
            with suppress(ProcessLookupError):
                os.killpg(process.pid, signal.SIGKILL)
            process.wait()
        process.stdin.close()
        process.stdout.close()


def exchange(process, request, reply, expected):
    deadline = time.monotonic() + 10
    transfer(process.stdin.fileno(), request, True, deadline)
    transfer(process.stdout.fileno(), reply, False, deadline)
    end = time.perf_counter_ns()
    if reply != expected:
        raise ValueError("worker returned the wrong id, work result or payload")
    return end


def samples(process, request, expected, count):
    reply = bytearray(len(request))
    exchange(process, request, reply, expected)  # warm the worker and buffers
    times = []
    for _ in range(count):
        start = time.perf_counter_ns()
        times.append(exchange(process, request, reply, expected) - start)
    return times


def calibrate(command):
    # Correct a fixed trial count for the cost of a no-work request.
    trial = 500000
    probe = frame(64, 1, trial)
    answer = frame(64, 1, trial, reference(trial))
    echo = frame(64, 1)
    with worker(command) as p:
        base = median(samples(p, echo, echo, 101))
        cost = median(samples(p, probe, answer, 31)) - base
    if cost <= 0:
        raise RuntimeError("calibration failed")
    count = round(trial * 1_000_000 / cost)
    if not 1 <= count <= 10000000:
        raise RuntimeError("implausible iteration count")
    return count


def batch(command, jobs, parallelism, reuse):
    def lane(start):
        reply = bytearray(len(jobs[0][0]))
        if reuse:
            with worker(command) as p:
                for request, expected in jobs[start::parallelism]:
                    exchange(p, request, reply, expected)
        else:
            for request, expected in jobs[start::parallelism]:
                with worker(command) as p:
                    exchange(p, request, reply, expected)

    start = time.perf_counter_ns()
    with ThreadPoolExecutor(max_workers=parallelism) as pool:
        list(pool.map(lane, range(parallelism)))
    return time.perf_counter_ns() - start


def p99(times):
    return sorted(times)[math.ceil(0.99 * len(times)) - 1]


def measure(command, rounds):
    for bad in (struct.pack("<I", 1), struct.pack("<I", 64) + b"short"):
        result = subprocess.run(command, input=bad, capture_output=True, timeout=5)
        if result.returncode <= 0 or result.stdout:
            raise RuntimeError("worker did not reject a malformed request cleanly")
    iterations = calibrate(command)
    digest = reference(iterations)
    jobs = [(frame(64, i, iterations), frame(64, i, iterations, digest)) for i in range(JOBS)]
    echo = frame(64, 0)
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["round", "metric", "sample_count", "p50_ns", "p99_ns", "value", "unit"])
    for trial in range(1, rounds + 1):
        def record(metric, times):
            writer.writerow([trial, metric, len(times), median(times), p99(times), "", "ns"])

        def value(metric, n, unit):
            writer.writerow([trial, metric, 1, "", "", n, unit])

        value("iterations", iterations, "steps")
        starts, totals = [], []
        reply = bytearray(len(echo))
        for _ in range(201):
            start = time.perf_counter_ns()
            with worker(command) as p:
                first = exchange(p, echo, reply, echo)
            totals.append(time.perf_counter_ns() - start)
            starts.append(first - start)
        record("spawn_to_reply", starts)
        record("spawn_to_exit", totals)
        with worker(command) as p:
            exchange(p, echo, reply, echo)
            rss = subprocess.check_output(["ps", "-o", "rss=", "-p", str(p.pid)])
            value("idle", int(rss) * 1024, "bytes")
            small = samples(p, echo, echo, 201)
            record("echo_64", small)
            work = samples(p, *jobs[0], 101)
            value("work", median(work) - median(small), "ns")
            for size in SIZES[1:]:
                request = frame(size, trial)
                record(f"echo_{size}", samples(p, request, request, 101))
        # Both modes pay for starting and reaping every process they use.
        for width in sorted({8, os.cpu_count() or 1}):
            for reuse in (False, True) if trial % 2 else (True, False):
                mode = "pool" if reuse else "fresh"
                value(f"{mode}_{width}", batch(command, jobs, width, reuse), "ns")
                sys.stdout.flush()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=5)
    options = parser.parse_args()
    if options.rounds < 1:
        parser.error("rounds must be positive")
    with tempfile.TemporaryDirectory() as temp:
        binary = Path(temp) / "worker"
        subprocess.run(["bend", "worker.bend", "-o", binary], cwd=HERE, check=True,
                       stdout=sys.stderr)
        measure([binary, "--threads", "1"], options.rounds)


if __name__ == "__main__":
    main()
