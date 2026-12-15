#!/usr/bin/env python3
"""Measure Bend's checker and native compiler on generated programs (#71)."""

import argparse
import csv
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
from contextlib import suppress
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SHAPES = ("wide", "chain", "package", "laws")
LIMIT = 20 * 1024**3
MAC = sys.platform == "darwin"


def generate(directory, shape, count):
    """Count source defs, excluding Base and the single entry point."""
    source = ["import Base\n"]
    if shape == "laws":
        for i in range(count):
            source.append(f"""
law zero{i}:
  for n: Nat
  {{Nat.add(n, 0n) == n : Nat}}

def zero{i}(n):
  match n:
    case 0n:
      {{==}}
    case 1n+p:
      %zero{i}(p) : {{1n+Nat.add(p, 0n) == 1n+_ : Nat}}
      {{==}}
""")
        # Keep a native build target even though the laws erase.
        source.append("def main() -> U32:\n  0\n")
        name = "PROOF.bend"
    else:
        copies = 0
        if shape == "package":
            module = (ROOT / "crypto/crypto.bend").read_text()
            size = len(re.findall("^def ", module, re.M))
            # Reserve at least one leaf and one internal node per copy.
            copies = count // (size + 2)
            if not copies:
                raise ValueError(f"package needs at least {size + 2} defs")
            for i in range(copies):
                (directory / f"copy{i}.bend").write_text(f"# copy {i}\n" + module)
                source.append(f"import ./copy{i}.bend as C{i}\n")
            count -= size * copies
        # The leaves are independent. A shallow reduction tree makes every
        # leaf reachable from main without generating a single huge term.
        fanout = 1 if shape == "chain" else 16
        for i in reversed(range(count)):
            start = fanout * i + 1
            calls = [f"f{j}(x)" for j in range(start, min(start + fanout, count))]
            if calls:
                body = "(" + " + ".join(calls + [str(i + 1)]) + " : U32)"
            elif i >= count - copies:
                alias = f"C{i - count + copies}"
                key = f"{alias}.Pbkdf2.sha256([x], [1], 2n)"
                byte = f"Maybe.default(&2, U32, List.get(&2, U32, {key}, 0n), 0)"
                body = f"{alias}.Bytes.word(x, x, x, {byte})"
            else:
                body = f"(x * {2*i + 1} + {i} : U32)"
            source.append(f"\ndef f{i}(+x: U32) -> U32:\n  {body}\n")
        source.append("""
def main() -> IO(Unit):
  do IO<Unit>:
    x : U32 <- IO.thread_count()
    IO.print(U32.show(f0(x)))
""")
        name = "main.bend"
    (directory / name).write_text("".join(source))
    return name


def rss(group):
    # Include clang as well as bend. ps reports KiB on macOS and Linux.
    rows = subprocess.check_output(["ps", "-axo", "pgid=,rss="], text=True)
    samples = (row.split() for row in rows.splitlines())
    return 1024 * sum(int(kb) for pgid, kb in samples if int(pgid) == group)


def finish_group(proc):
    """Reap time and wait for any surviving compiler processes to exit."""
    # The wrapper can exit while clang is still running. Its process
    # group lives until the last member leaves.
    with suppress(ProcessLookupError, PermissionError):
        os.killpg(proc.pid, signal.SIGKILL)
    proc.wait(timeout=5)
    deadline = time.monotonic() + 5
    while True:
        try:
            os.killpg(proc.pid, 0)
        except ProcessLookupError:
            return
        except PermissionError:
            # macOS can return EPERM while the last orphan is exiting.
            # Require ESRCH before continuing, even in that case.
            pass
        if time.monotonic() >= deadline:
            raise RuntimeError(f"compiler group {proc.pid} did not exit")
        time.sleep(0.01)


def measure(directory, command):
    """Give the compiler and its descendants one kill limit and deadline."""
    timing = ["-l"] if MAC else ["-v"]
    with tempfile.TemporaryFile() as log:
        start = time.monotonic()
        proc = subprocess.Popen(
            ["/usr/bin/time", *timing, *command], cwd=directory,
            env={**os.environ, "LC_ALL": "C"}, start_new_session=True,
            stdout=log, stderr=log,
        )
        status = "ok"
        peak = 0
        try:
            while proc.poll() is None:
                peak = max(peak, rss(proc.pid))
                if peak >= LIMIT:
                    status = "memory"
                    break
                if time.monotonic() - start > 300:
                    status = "timeout"
                    break
                # Wait until the next RSS sample or the end of the build.
                with suppress(subprocess.TimeoutExpired):
                    proc.wait(timeout=0.1)
        finally:
            finish_group(proc)
        seconds = time.monotonic() - start
        log.seek(0)
        output = log.read().decode(errors="replace")
    if status == "ok" and proc.returncode:
        status = f"exit {proc.returncode}"
    if status != "ok":
        print(" ".join(command), status, output[:350], file=sys.stderr)
    pattern = r"(\d+)\s+maximum resident set size" if MAC else r"Maximum resident set size \(kbytes\):\s*(\d+)"
    match = re.search(pattern, output)
    if status == "ok" and not match:
        raise RuntimeError(f"missing /usr/bin/time measurement: {output[-500:]}")
    maximum = int(match[1]) * (1 if MAC else 1024) if match else None
    return status, round(seconds, 3), maximum, peak


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--sizes", type=int, nargs="+", default=[5000, 10000, 20000])
    args.add_argument("--shapes", choices=SHAPES, nargs="+", default=SHAPES)
    args.add_argument("--rounds", type=int, default=3)
    options = args.parse_args()
    if min(options.sizes) < 1 or options.rounds < 1:
        args.error("sizes and rounds must be positive")
    if rss(os.getpgrp()) == 0:
        raise RuntimeError("cannot monitor process groups")
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["round", "shape", "defs", "gate", "status", "seconds",
                     "max_rss_bytes", "sampled_group_bytes", "binary_bytes"])
    failed = False
    for trial in range(1, options.rounds + 1):
        for size in options.sizes:
            for shape in options.shapes:
                with tempfile.TemporaryDirectory() as tmp:
                    directory = Path(tmp)
                    name = generate(directory, shape, size)
                    gates = {"check": ["--check-only"], "build": ["-o", "program"]}
                    if shape == "laws":
                        gates["verdict"] = ["--verdict"]
                    for gate, flags in gates.items():
                        result = measure(directory, ["bend", name, *flags])
                        binary = None
                        if result[0] != "ok":
                            failed = True
                        elif gate == "build":
                            binary = (directory / "program").stat().st_size
                        writer.writerow([trial, shape, size, gate, *result, binary])
                        sys.stdout.flush()
    if failed:
        sys.exit("One or more compiler runs failed. See the status column.")


if __name__ == "__main__":
    main()
