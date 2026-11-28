#!/usr/bin/env python3
"""The detection curve behaves, on a field whose answer is known.

evaluate_holdout measures noise and an engine that says nothing scores
perfectly on it. This measures the other direction - plant a deviation
of known size, ask whether the rule catches it - and the same warning
applies in reverse: an engine that flags EVERYTHING scores perfectly
here. Both numbers are only meaningful beside each other.

The fixture is a field with three abilities chosen so the right answer
is arithmetic rather than opinion: one tight, one genuinely variable,
one nobody casts.
"""

import json
import os
import random
import subprocess
import sys
import tempfile

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-52s got %-10s want %s"
          % ("ok" if ok else "FAIL", name, got, want))


def build_cache(path, spread=0.35):
    """30 parses. Ability 100 is tight around 10/min, 200 is spread so
    wide the rule must call it VARIABLE, 300 is never cast."""
    rnd = random.Random(7)
    parses = [{"name": "p%d" % i, "cpm": {
        "100": round(rnd.gauss(10.0, spread), 3),
        "200": round(rnd.uniform(0.4, 4.0), 3),
        "300": 0.0,
    }} for i in range(30)]
    with open(path, "w", encoding="utf-8") as fh:
        json.dump({"__acc_3497": {"Priest:Shadow": {"parses": parses}}}, fh)


def run(cache, *extra):
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = subprocess.run(
        [sys.executable, os.path.join(here, "evaluate_sensitivity.py"),
         cache] + list(extra),
        capture_output=True, text=True, cwd=here)
    return out.stdout


def curve(text):
    """factor -> percent caught, parsed from the printed table."""
    got = {}
    for line in text.splitlines():
        line = line.strip()
        if "x of median" in line:
            f = float(line.split("x")[0])
            got[f] = float(line.split("%")[0].split()[-1])
    return got


tmp = tempfile.mkdtemp()
cache = os.path.join(tmp, "cache.json")
build_cache(cache)
text = run(cache)
c = curve(text)

print("the curve is drawn at all")
check("eight factors reported", len(c), 8)

print("small differences are not reported, and that is the point")
# p10-p90 excludes a fifth of the field by construction, so a rule that
# spoke at 10% would manufacture findings from arithmetic. These two
# being zero is the false-positive control working.
check("0.90x is ignored", c.get(0.9), 0.0)
check("1.10x is ignored", c.get(1.1), 0.0)

print("real differences are caught")
# Half or double the field median is a difference any player would call
# real. If these are not near 100% on a field this tight, the threshold
# is in the wrong place.
check("0.50x is caught", c.get(0.5), 100.0)
check("2.00x is caught", c.get(2.0), 100.0)
check("4.00x is caught", c.get(4.0), 100.0)

print("the curve is monotonic away from the median")
# Bigger deviations must not be caught LESS often than smaller ones.
below = [c[f] for f in (0.25, 0.5, 0.75, 0.9) if f in c]
above = [c[f] for f in (1.1, 1.5, 2.0, 4.0) if f in c]
check("below the median, larger is caught at least as often",
      below == sorted(below, reverse=True), True)
check("above the median, larger is caught at least as often",
      above == sorted(above), True)

print("abilities the rule never examines are excluded, not counted as misses")
# Counting a VARIABLE ability as a miss would report the engine failing
# to do something it deliberately does not do.
check("excluded pairs are reported",
      "never examines" in text, True)
check("and is not silently in the denominator",
      "planted deviation -> caught" in text, True)

print("a field that cannot agree with itself detects nothing")
# Widen the spread until the rule calls everything VARIABLE. Detection
# must go to zero rather than staying high - if it does not, the
# variable test is not being applied on this path.
# spread=20, not 6. At 6 the field came out at 11.4 against a
# threshold of 10.3 - variable by a whisker, which flips to scoreable
# on a different train split, so the test failed intermittently for a
# reason that had nothing to do with the rule. A fixture that sits on a
# boundary is testing the boundary, not the behaviour.
wide = os.path.join(tmp, "wide.json")
build_cache(wide, spread=20.0)
cw = curve(run(wide))
check("nothing is caught at 4x", cw.get(4.0, 0.0), 0.0)
check("nothing is caught at 0.25x", cw.get(0.25, 0.0), 0.0)

print("a cache with no per-parse rows says so")
empty = os.path.join(tmp, "empty.json")
with open(empty, "w", encoding="utf-8") as fh:
    json.dump({"3497": {"Priest:Shadow": {"cpm": {}}}}, fh)
check("it refuses rather than printing an empty curve",
      "NO PER-PARSE DATA" in run(empty), True)

if fails:
    print("FAILED test_sensitivity (%d failures)" % fails)
    sys.exit(1)
print("PASSED test_sensitivity (0 failures)")
