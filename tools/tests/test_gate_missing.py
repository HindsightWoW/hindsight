#!/usr/bin/env python3
"""The gate reports missing addon files as a blocker, never a traceback.

A live install lost seven files (Theme.lua, Core.lua, UI.lua, ...) and
the gate died in check_media with FileNotFoundError - a Python stack
trace where the operator needed "these files are missing; the addon will
not load". Every file the TOC loads is now checked before anything reads
one.
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-54s got %-8r%s" % ("ok" if ok else "FAIL", name, got,
                                       "" if ok else "  want %r" % (want,)))


addon = None
for cand in (os.environ.get("HINDSIGHT_DIR"), HERE.parent / "Hindsight",
             HERE.parent.parent / "Hindsight"):
    if cand and (Path(cand) / "Hindsight.toc").exists():
        addon = Path(cand)
        break
if addon is None:
    check("addon located (set HINDSIGHT_DIR)", False, True)
else:
    with tempfile.TemporaryDirectory() as tmp:
        broken = Path(tmp) / "Hindsight"
        shutil.copytree(addon, broken, ignore=shutil.ignore_patterns("SpecData.lua"))
        (broken / "Theme.lua").unlink()
        (broken / "UI.lua").unlink()
        r = subprocess.run([sys.executable, str(HERE / "release_gate.py"), str(broken)],
                           capture_output=True, text=True, cwd=str(HERE), timeout=600)
        out = r.stdout + r.stderr
        check("no Python traceback", "Traceback" in out, False)
        check("it is a blocker", r.returncode != 0 and "BLOCKED" in out, True)
        check("naming the missing files",
              "Theme.lua" in out and "UI.lua" in out, True)
        check("saying the addon will not load", "will not load" in out, True)

print("GATE MISSING-FILE TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
