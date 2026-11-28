#!/usr/bin/env python3
"""The install auditor must accept what the generator now emits.

majority_tree_split (step 2a) emits ONE hero bucket for a field that is
mostly one tree - 24 Flameshaper parses, the one Chronowarden left out -
and consensus() keeps a lone bucket only when its subTree is declared
from trait data. verify_hero_contract.py still required two buckets, so
the first full build under step 2a would have ended with the audit
failing and the install refused, after a day of fetching.

Pinned, mirroring consensus():
  two buckets                      pass (unchanged)
  one bucket, subTree declared     pass
  one bucket, no subTree           fail - inference alone never earns a
                                   single bucket
"""
import os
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
    print("  %-4s %-52s got %-6r%s" % ("ok" if ok else "FAIL", name, got,
                                       "" if ok else "  want %r" % (want,)))


BUCKET_A = """      { name = "Voidweaver", samples = 6, subTree = 74,
        sig = { 117290 }, castSamples = 4, runSeconds = 240,
        cpm = { [8092] = 22.5, [15407] = 31.0 },
        topBuild = { { e = 117290 }, { e = 90350 } },
        topBuildSource = "wcl rank 1",
        entries = { [117290] = 6 },
        nodes = { [90350] = 6, [90351] = 5 },
      },
"""
BUCKET_B = """      { name = "Archon", samples = 4, subTree = 75,
        sig = { 117291 }, castSamples = 3, runSeconds = 251,
        cpm = { [8092] = 21.0, [15407] = 29.5 },
        topBuild = { { e = 117291 }, { e = 90360 } },
        topBuildSource = "wcl rank 2",
        entries = { [117291] = 4 },
        nodes = { [90360] = 4, [90361] = 3 },
      },
"""


def artifact(buckets):
    return ("""-- AUTO-GENERATED test fixture
local ADDON, NS = ...
NS.Reference = NS.Reference or {}
NS.Reference.__stamp = "test 2026-09-27"
NS.Reference.__byEncounter = NS.Reference.__byEncounter or {}
NS.Reference.__byEncounter["9999"] = { __name = "Fixture Boss",
  __zone = "Nowhere", __kind = "raid" }
for k, v in pairs({
  ["Priest:Shadow"] = {
    samples = 10, class = "Priest", spec = "Shadow",
    heroes = {
""" + buckets + """    },
  },
}) do NS.Reference.__byEncounter["9999"][k] = v end
""")


def audit(text):
    fd, tmp = tempfile.mkstemp(suffix=".lua")
    os.close(fd)
    Path(tmp).write_text(text, encoding="utf-8")
    r = subprocess.run([sys.executable, "verify_hero_contract.py", tmp],
                       capture_output=True, text=True, cwd=str(HERE))
    os.unlink(tmp)
    return r.returncode, r.stdout + r.stderr


rc, _ = audit(artifact(BUCKET_A + BUCKET_B))
check("two buckets pass", rc, 0)
rc, out = audit(artifact(BUCKET_A))
check("one declared bucket passes", rc, 0)
rc, out = audit(artifact(BUCKET_A.replace(" subTree = 74,", "")))
check("one undeclared bucket fails", rc != 0, True)
check("and says why", "fewer than two" in out or "lone" in out, True)

print("LONE BUCKET AUDIT TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
