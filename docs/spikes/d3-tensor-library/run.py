"""Time burn and candle in turn and print medians.

    python run.py BURN CANDLE [BURN_WITH_GPU] > results.csv

Each argument is the directory with a release `bench` binary. Every round
starts each case in a new process and turns the order around. The summary goes
to stderr: the median of the round medians, and the lowest and highest one.
"""

import os
import statistics
import subprocess
import sys
from collections import defaultdict

ROUNDS = 5
burn, candle = sys.argv[1:3]
runs = []
for case in ["matmul", "mlp", "iris"]:
    for threads in ["default", "4", "1"]:
        runs.append((burn, "flex", threads, case))
        runs.append((candle, "cpu", threads, case))
    if len(sys.argv) > 3 and case != "iris":
        runs.append((sys.argv[3], "wgpu", "default", case))
        runs.append((sys.argv[3], "vulkan", "default", case))
runs += [(burn, "aither", "default", "iris")]

medians, notes = defaultdict(list), defaultdict(set)
print("turn,library,device,threads,case,ms,load")
for turn in range(ROUNDS):
    for folder, device, threads, case in runs if turn % 2 == 0 else runs[::-1]:
        library = "candle" if folder == candle else "aither-learn" if device == "aither" else "burn"
        env = dict(os.environ)
        if threads != "default":
            env["RAYON_NUM_THREADS"] = threads
        load = os.getloadavg()[0]
        out = subprocess.run(
            [f"{folder}/bench", device, case], env=env, capture_output=True, text=True, check=True
        ).stdout
        samples = defaultdict(list)
        for line in out.splitlines():
            kind, name, value = line.split(",", 2)
            if kind == "time":
                samples[name].append(float(value))
                print(f"{turn},{library},{device},{threads},{name},{float(value):.4f},{load:.2f}")
            else:
                notes[library, device, threads, name].add(value)
        for name, values in samples.items():
            medians[library, device, threads, name].append(statistics.median(values))

for key, values in sorted(medians.items(), key=lambda kv: (kv[0][3], kv[0])):
    middle = statistics.median(values)
    print(*key, f"{middle:.3f} ms ({min(values):.3f} to {max(values):.3f})", file=sys.stderr)
for key, values in sorted(notes.items(), key=lambda kv: (kv[0][3], kv[0])):
    print(*key, *sorted(values), file=sys.stderr)
