#!/usr/bin/env python3
"""Weighing the artifact by field, on a file whose answer is known.

"Keep the addon payload compact" was a roadmap box with no way to check
it. A weighing tool that under-reports the biggest field is worse than
none, so the fixture is built with known sizes and the tool has to
find them.
"""

import io
import os
import subprocess
import sys
import tempfile

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-50s got %-10s want %s"
          % ("ok" if ok else "FAIL", name, got, want))


HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
tmp = tempfile.mkdtemp()
path = os.path.join(tmp, "SpecData.lua")

# cpmDist is deliberately the largest, and NESTED, because the failure
# this guards against is a lazy match stopping at the first `}` and
# reporting a fraction of the biggest field.
big = ", ".join('["%d"] = { 1, 2, 3, 4, 5, 0.5, 25 }' % i
                for i in range(200))
small = ", ".join('["%d"] = 1.5' % i for i in range(10))
io.open(path, "w", encoding="utf-8").write(
    'local ADDON_NAME, NS = ...\n'
    '["Priest:Shadow"] = {\n'
    '  samples = 25,\n'
    '  cpmDist = { %s },\n'
    '  cpm = { %s },\n'
    '}\n' % (big, small))

out = subprocess.run([sys.executable,
                      os.path.join(HERE, "artifact_weight.py"), path],
                     capture_output=True, text=True).stdout

rows = {}
for line in out.splitlines():
    parts = line.split()
    if len(parts) == 4 and parts[3].endswith("%"):
        try:
            rows[parts[0]] = float(parts[3].rstrip("%"))
        except ValueError:
            pass

print("the fields are found at all")
check("cpmDist is weighed", "cpmDist" in rows, True)
check("cpm is weighed", "cpm" in rows, True)

print("the nested field is measured whole, not to its first brace")
# cpmDist holds 200 nested tables and cpm holds 10 flat numbers. If a
# lazy match stopped at the first `}`, cpmDist would report a sliver.
check("cpmDist is the largest field",
      max(rows, key=rows.get), "cpmDist")
check("and dominates the file", rows.get("cpmDist", 0) > 80.0, True)
check("cpm stays small", rows.get("cpm", 100) < 10.0, True)

print("nesting is not double counted")
# cpm appears INSIDE cpmDist as a substring of the key name. Counting
# it twice would push the total past 100% - obviously wrong, which is
# the good failure - but a quieter double count would not show.
check("the shares do not exceed 100",
      sum(v for k, v in rows.items() if k != "(structure/other)") <= 100.0,
      True)

print("a missing file is refused")
out2 = subprocess.run([sys.executable,
                       os.path.join(HERE, "artifact_weight.py"),
                       os.path.join(tmp, "nope.lua")],
                      capture_output=True, text=True)
check("non-zero exit", out2.returncode != 0, True)

if fails:
    print("FAILED test_artifact_weight (%d failures)" % fails)
    sys.exit(1)
print("PASSED test_artifact_weight (0 failures)")
