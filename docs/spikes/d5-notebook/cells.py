"""The other three routes on the same Iris work.

    python cells.py cargo TARGET     Rust cells: write src/main.rs, `cargo run`
    python cells.py example TARGET   no notebook: examples/iris.rs with `cargo run`
    python cells.py python AITHER    the current server with examples/iris.py

Run from the repository root. TARGET is an empty directory for the first run.
Prints `route,step,seconds`.
"""

import json
import re
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).parent
MARK = "\u0001cell"


def timed(route, step, work, *args):
    start = time.perf_counter()
    result = work(*args)
    print(f"{route},{step},{time.perf_counter() - start:.3f}", flush=True)
    return result


def edit(text, old, new):
    # A step that changed nothing would time the wrong thing.
    if old not in text:
        raise ValueError(f"{old!r} is not in the source to edit")
    return text.replace(old, new)


def remove(source):
    source.unlink()
    if not any(source.parent.iterdir()):
        source.parent.rmdir()


def cargo(target, *args):
    command = ["cargo", "run", "--quiet", "--locked", "--target-dir", target]
    command += ["--manifest-path", HERE / "Cargo.toml", *args]
    return subprocess.run(command, check=False, capture_output=True, text=True)


def rust_cells(target):
    main = HERE / "src" / "main.rs"
    main.parent.mkdir(exist_ok=True)
    text = (HERE / "notebook.rs").read_text()
    parts = re.split(r"^// %% (.*)\n", text, flags=re.M)
    cells = dict(zip(parts[1::2], parts[2::2]))

    # As with the Python cells today: run a cell with all the code above it.
    def run(last, cells=cells):
        body = ""
        for name, code in cells.items():
            body += f'println!("{MARK} {name}");\n{code}'
            if name == last:
                break
        head = "fn main() -> Result<(), Box<dyn std::error::Error>> {\n"
        main.write_text(f"{head}{body}Ok(())\n}}\n")
        result = cargo(target)
        shown = result.stdout.split(f"{MARK} {last}\n")[-1]
        return shown + result.stderr

    timed("cargo-cells", "first cell, nothing compiled", run, "imports")
    for name in ["read", "train", "record"]:
        print(timed("cargo-cells", name, run, name))
    for i in range(5):
        edited = dict(cells, train=edit(cells["train"], "300, rate", f"{301 + i}, rate"))
        timed("cargo-cells", "edit train and run", run, "train", edited)
    for _ in range(5):
        timed("cargo-cells", "run again without an edit", run, "train", edited)
    wrong = dict(cells, train="let wrong: u32 = frame.batch().num_rows();\n")
    print(timed("cargo-cells", "compile error", run, "train", wrong))
    remove(main)


def example(target):
    # The example of the repository, as a program in a project of its own.
    original = Path("examples/iris.rs").read_text()
    source = HERE / "examples" / "iris.rs"
    source.parent.mkdir(exist_ok=True)

    def run(*args):
        result = cargo(target, *args, "--example", "iris")
        return result.stdout + result.stderr

    try:
        for args in [(), ("--release",)]:
            route = "example" + "".join(args)
            source.write_text(original)
            print(timed(route, "first run, nothing compiled", run, *args))
            for i in range(5):
                source.write_text(edit(original, "steps: 300", f"steps: {301 + i}"))
                timed(route, "edit and run", run, *args)
            for _ in range(5):
                timed(route, "run again without an edit", run, *args)
        wrong = "    let wrong: u32 = frame.batch().num_rows();\n    let species"
        source.write_text(edit(original, "    let species", wrong))
        print(timed("example", "compile error", run))
    finally:
        remove(source)


def python(aither):
    # A copy, because the notebook writes its runs beside itself.
    book = Path("/tmp/d5-python")
    book.mkdir(exist_ok=True)
    for name in ["iris.py", "iris.csv"]:
        (book / name).write_bytes(Path("examples", name).read_bytes())
    server = subprocess.Popen(
        [aither, "notebook", str(book / "iris.py"), "--port", "8931", "--token", "t"],
        stderr=subprocess.PIPE,
        text=True,
    )
    try:
        server.stderr.readline()
        url = "http://127.0.0.1:8931"
        with urllib.request.urlopen(url + "/?token=t") as reply:
            page = reply.read().decode()
        headers = {
            "Origin": url,
            "X-CSRF-Token": re.search(r'data-csrf="(\w+)"', page)[1],
        }
        source = (book / "iris.py").read_text()

        def run(cell, source=source):
            query = "" if cell is None else f"&cell={cell}"
            request = urllib.request.Request(
                f"{url}/run?token=t{query}", source.encode(), headers
            )
            with urllib.request.urlopen(request) as reply:
                return json.load(reply)

        reports = timed("python-cells", "run all, first time", run, None)
        print(json.dumps(reports[1]["stdout"]))
        timed("python-cells", "first cell", run, 1)
        for i in range(5):
            edited = edit(source, '"--seed", "7"', f'"--seed", "7", "--steps", "{301 + i}"')
            timed("python-cells", "edit train and run", run, 3, edited)
        wrong = edit(source, "rows = csv.reader(data)", "rows = csv.raeder(data)")
        print(timed("python-cells", "error", run, 1, wrong)[0]["stderr"])
    finally:
        server.terminate()


if __name__ == "__main__":
    routes = {"cargo": rust_cells, "example": example, "python": python}
    routes[sys.argv[1]](sys.argv[2])
