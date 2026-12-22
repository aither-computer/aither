"""One fresh interpreter for Run all, or for the prefix ending at a cell."""

import ast
import json
import linecache
import os
import sys
import time
import traceback

file, code, marker = json.load(sys.stdin)
sys.path.insert(0, os.getcwd())
scope = {"__name__": "__main__", "__file__": os.path.abspath(file)}
filenames = {f"<cell {i + 1}>": i for i, _ in code}
out, err = sys.stdout, sys.stderr

for i, source in code:
    filename = f"<cell {i + 1}>"
    linecache.cache[filename] = (len(source), None, source.splitlines(True), filename)
    started = time.monotonic_ns()
    ok, spot = True, None
    try:
        tree = ast.parse(source, filename)
        last = tree.body.pop() if tree.body and isinstance(tree.body[-1], ast.Expr) else None
        exec(compile(tree, filename, "exec"), scope)
        if last:
            # As at a Python prompt, display the last expression unless it is None.
            exec(compile(ast.Interactive([last]), filename, "single"), scope)
    # A user's sys.exit or interrupt belongs to the cell, not the runner.
    except (Exception, SystemExit, KeyboardInterrupt) as exc:
        ok = False
        tb = exc.__traceback__.tb_next  # omit this runner's own frame
        traceback.print_exception(type(exc), exc, tb, file=err)
        for frame, line in traceback.walk_tb(tb):
            name = frame.f_code.co_filename
            if name in filenames:
                spot = filenames[name], line
        if isinstance(exc, SyntaxError) and exc.filename in filenames:
            spot = filenames[exc.filename], exc.lineno or 1
    ms = (time.monotonic_ns() - started) // 1_000_000
    out.write(marker + json.dumps(dict(ok=ok, ms=ms, spot=spot)) + "\n")
    err.write(marker)
    if not ok:
        break
