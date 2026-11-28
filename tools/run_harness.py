#!/usr/bin/env python3
"""Run Lua harnesses the way release_gate.py does, and SHOW the failures.

    py run_harness.py <addon folder> harness_uisweep.lua [harness_x.lua ...]
    py run_harness.py <addon folder> --all

The gate runs every harness quietly and keeps one line per failure,
which is often blank. This uses the gate's own pieces - the same Lua
interpreter (luafind), the same 5.1 shim, the same workspace layout (the
addon copied in as Hindsight/, every Hindsight-tests/*.lua beside it) -
and prints each failing harness's FAIL and error lines.
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from luafind import find_lua          # noqa: E402
from release_gate import LUA51_SHIM   # noqa: E402

MAX_LINES = 25


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    addon, wanted = argv[1], argv[2:]
    lua, ver = find_lua(prefer="5.1", extra_dirs=[HERE])
    if not lua:
        print("No Lua interpreter found.")
        return 2
    cmd = [lua] if ver == "5.1" else [lua, "-e", LUA51_SHIM]
    tests = os.path.join(HERE, "Hindsight-tests")
    work = tempfile.mkdtemp(prefix="hindsight_harness_")
    failed = 0
    try:
        shutil.copytree(addon, os.path.join(work, "Hindsight"))
        for f in os.listdir(tests):
            if f.endswith(".lua"):
                shutil.copy(os.path.join(tests, f), work)
        if wanted == ["--all"]:
            wanted = sorted(f for f in os.listdir(work) if f.startswith("harness"))
        print("Lua %s%s, %d harness(es)\n" % (ver, "" if ver == "5.1" else " + 5.1 shim",
                                              len(wanted)))
        for h in wanted:
            r = subprocess.run(cmd + [h], cwd=work, capture_output=True,
                               text=True, encoding="utf-8", errors="replace",
                               timeout=600)
            out = (r.stdout or "") + (r.stderr or "")
            if r.returncode == 0:
                print("PASS  %s" % h)
                continue
            failed += 1
            print("FAIL  %s" % h)
            # Every FAIL line the harness printed, then its error output in
            # full: a Lua error's message line rarely says "error" itself.
            lines = [ln for ln in (r.stdout or "").splitlines() if "FAIL" in ln]
            lines += (r.stderr or "").splitlines()
            for ln in (lines or out.splitlines()[-MAX_LINES:])[:MAX_LINES]:
                print("      " + ln.strip()[:220])
            print()
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print("%d failed" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
