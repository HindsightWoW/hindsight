#!/usr/bin/env python3
"""Results are keyed by the engine that produced them.

A false positive rate is not a property of the addon. It is a property
of the addon AT A SET OF THRESHOLDS: move Z_BASE and the same cache
gives a different number. Plotting the two together would show an
improvement that is only a relabelling, which is the specific way a
results file becomes worse than no results file.

So every record carries a fingerprint of the constants, and the reader
refuses to present runs from different engines as one series.
"""

import io
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import evallog

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-52s got %-12s want %s"
          % ("ok" if ok else "FAIL", name, got, want))


HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

print("the fingerprint is built from the real constants")
fp, values = evallog.engine_fingerprint()
check("eight hex characters", len(fp), 8)
check("all six constants captured",
      sorted(values) == sorted(evallog.ENGINE_CONSTANTS), True)
check("read from the file, not a copy",
      values["Z_BASE"], "2.5")

print("the same thresholds fingerprint the same way")
check("stable across calls", evallog.engine_fingerprint()[0], fp)

print("a threshold change makes a different engine")
# THE WHOLE POINT. If this ever returns the same hash, two
# incomparable numbers get drawn on one axis.
tmp = tempfile.mkdtemp()
shutil.copytree(HERE, os.path.join(tmp, "t"),
                ignore=shutil.ignore_patterns("*.json", "*.lua", "*.zip",
                                              "__pycache__", "*.jsonl"))
alt = os.path.join(tmp, "t")
src = io.open(os.path.join(alt, "evaluate_holdout.py"),
              encoding="utf-8").read()
io.open(os.path.join(alt, "evaluate_holdout.py"), "w",
        encoding="utf-8").write(src.replace("Z_BASE = 2.5", "Z_BASE = 3.0", 1))
out = subprocess.run([sys.executable, "evallog.py", "--engine"],
                     capture_output=True, text=True, cwd=alt)
moved = out.stdout.split("engine ")[1].split()[0] if "engine " in out.stdout else ""
check("Z_BASE 2.5 -> 3.0 changes the hash", moved != fp, True)
check("and the new value is shown", "3.0" in out.stdout, True)

print("a missing constant fails loudly rather than hashing four of six")
# A fingerprint computed from a subset would look STABLE across a
# change to the missing ones, which is the exact failure this prevents.
src2 = io.open(os.path.join(alt, "evaluate_holdout.py"),
               encoding="utf-8").read()
io.open(os.path.join(alt, "evaluate_holdout.py"), "w",
        encoding="utf-8").write(src2.replace("FLOOR_REL = 0.10", "", 1))
out2 = subprocess.run([sys.executable, "evallog.py", "--engine"],
                      capture_output=True, text=True, cwd=alt)
check("it refuses", out2.returncode != 0, True)
check("and names what is missing", "FLOOR_REL" in out2.stderr, True)

print("records round-trip and carry their thresholds")
store = os.path.join(tmp, "e.jsonl")
evallog.record("holdout", "build_25_1_x.json", "",
               {"seed": 1, "hold": 10}, {"per_player": 0.22}, store=store)
evallog.record("sensitivity", "build_25_1_x.json", "",
               {"seed": 1, "hold": 5}, {"caught@0.75x": 0.0}, store=store)
rows = evallog.read(store=store)
check("both rows read back", len(rows), 2)
check("each carries the engine", {r["engine"] for r in rows}, {fp})
check("each carries the thresholds",
      sorted(rows[0]["thresholds"]), sorted(evallog.ENGINE_CONSTANTS))
check("the kind is preserved",
      sorted(r["kind"] for r in rows), ["holdout", "sensitivity"])

print("appending never rewrites")
# A results file that can be edited is a results file that will be.
evallog.record("holdout", "c.json", "", {}, {"per_player": 0.3},
               store=store)
check("the earlier rows survive", len(evallog.read(store=store)), 3)
check("and the first is unchanged",
      evallog.read(store=store)[0]["results"]["per_player"], 0.22)

print("a corrupt line is skipped and said, not silently dropped")
with io.open(store, "a", encoding="utf-8") as fh:
    fh.write("{not json\n")
check("the good rows still read", len(evallog.read(store=store)), 3)

print("an empty store is not an error")
check("no rows", evallog.read(store=os.path.join(tmp, "nope.jsonl")), [])

if fails:
    print("FAILED test_evallog (%d failures)" % fails)
    sys.exit(1)
print("PASSED test_evallog (0 failures)")
