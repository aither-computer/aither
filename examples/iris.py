# %% [markdown]
# # Iris, from flowers to predictions
#
# Press **Run all** to train a classifier and ask it about two flowers.
# Each run starts a fresh Python process here, beside `iris.csv`.
# Running one cell also runs the code above it.

# %%
import csv
import json
import subprocess
from pathlib import Path

folder = Path(__file__).resolve().parent
with (folder / "iris.csv").open(newline="", encoding="utf-8") as data:
    rows = csv.reader(data)
    print(*next(rows), sep=" | ")
    for _ in range(5):
        print(*next(rows), sep=" | ")

# %% [markdown]
# ## Train and measure
#
# The four measurements are features. The column `target` names the species.
# `aither run` sets aside 30 flowers, trains a softmax classifier on the
# others, tests it on those 30, and saves the model and metrics in `runs/`.
# A fixed seed gives the same split on every run.

# %%
def aither(*args, stdin=""):
    result = subprocess.run(
        ["aither", *args], cwd=folder, input=stdin, text=True, capture_output=True
    )
    if result.returncode:
        raise RuntimeError(result.stderr.strip())
    return json.loads(result.stdout)


run = aither("run", "iris.csv", "--target", "target", "--test", "30", "--seed", "7")
print(f"{run['train_rows']} training rows, {run['test_rows']} test rows")
print(f"Loss: {run['losses'][0]:.4f} to {run['losses'][-1]:.4f}")
print(f"Test accuracy: {run['accuracy']:.1%}")
print("Saved run:", run["run"])

# %% [markdown]
# ## Predict two species
#
# Enter a row of four measurements per flower, in the same order as the CSV.
# `aither predict` loads the saved model and returns the same JSON as the
# model server's `POST /predict` endpoint. Try changing a measurement.

# %%
flowers = "5.1,3.5,1.4,0.2\n6.7,3.0,5.2,2.3\n"
answer = aither("predict", "--runs", "runs", "--run", run["run"], stdin=flowers)
print(json.dumps(answer, indent=2))
