"""Drive the evcxr Jupyter kernel cell by cell and time each cell.

    python evcxr.py CELLS.rs [--cache]     prints cell, status, seconds, output

Needs jupyter_client. `EVCXR_KERNEL` is the command that starts the kernel,
with `{connection_file}` in it.
"""

import json
import os
import queue
import re
import sys
import tempfile
import time
from pathlib import Path

from jupyter_client import KernelManager

ANSI = re.compile(r"\x1b\[[0-9;]*m")


def cells(text):
    parts = re.split(r"^// %%(.*)\n", text, flags=re.M)
    return [
        (title.strip(), body.strip())
        for title, body in zip(parts[1::2], parts[2::2])
    ]


def run(client, code):
    start = time.perf_counter()
    message = client.execute(code)
    output, ok, seconds = [], True, None
    while True:
        try:
            reply = client.get_iopub_msg(timeout=1800 if seconds is None else 0.3)
        except queue.Empty:
            # Without an idle message the cell did not finish.
            return ok and seconds is not None, seconds, ANSI.sub("", "".join(output))
        if reply["parent_header"].get("msg_id") != message:
            continue
        kind, content = reply["msg_type"], reply["content"]
        if kind == "stream":
            # Output can still arrive after the kernel has said it is idle.
            output.append(content["text"] if seconds is None else "[late] " + content["text"])
        elif kind in ("execute_result", "display_data"):
            output.append(content["data"].get("text/plain", ""))
        elif kind == "error":
            ok = False
            output.append("\n".join(content["traceback"]))
        elif kind == "status" and content["execution_state"] == "idle":
            seconds = time.perf_counter() - start


def main():
    book = cells(Path(sys.argv[1]).read_text().replace("$ROOT", os.getcwd()))
    with tempfile.TemporaryDirectory() as temp:
        spec = Path(temp, "kernels", "rust")
        spec.mkdir(parents=True)
        command = ["sh", "-c", os.environ["EVCXR_KERNEL"]]
        spec.joinpath("kernel.json").write_text(
            json.dumps({"argv": command, "display_name": "Rust", "language": "rust"})
        )
        os.environ["JUPYTER_PATH"] = temp
        config = Path(temp, "config")
        config.joinpath("evcxr").mkdir(parents=True)
        if "--cache" in sys.argv:
            config.joinpath("evcxr", "init.evcxr").write_text(":cache 1000\n")
        os.environ["XDG_CONFIG_HOME"] = str(config)
        start = time.perf_counter()
        manager = KernelManager(kernel_name="rust")
        manager.start_kernel()
        client = manager.client()
        try:
            client.start_channels()
            client.wait_for_ready(timeout=120)
            print(f"kernel,ok,{time.perf_counter() - start:.3f}")
            for title, code in book:
                ok, seconds, output = run(client, code)
                if seconds is None:
                    print(f"{title},error,timeout")
                    break
                print(f"{title},{'ok' if ok else 'error'},{seconds:.3f}")
                if "--quiet" not in sys.argv:
                    print("    " + output.strip().replace("\n", "\n    "))
        finally:
            client.stop_channels()
            manager.shutdown_kernel(now=True)


if __name__ == "__main__":
    main()
