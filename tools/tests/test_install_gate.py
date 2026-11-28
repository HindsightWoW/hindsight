#!/usr/bin/env python3
"""Every --install goes through one audited door, and the door works.

There were five install sites in blueprint_fetch.py and exactly one of
them checked the hero audit before copying data into the addon folder.
The other four - both halves of --drop, the sidecar repair, and the
single-encounter build - installed whatever they had. The fix is
install_specdata(): audit the exact bytes, then write.

Three things are pinned here, in rising order of importance:

1. The door refuses data whose hero buckets are inconsistent, and the
   destination is untouched afterwards. Watched failing on a hand-built
   bad bucket, because a guard nobody has seen fail is a guard nobody
   knows works.
2. The door installs consistent data, creating the folder if needed.
3. STRUCTURALLY, the door is the only way out: install_dest() has
   exactly one caller in the source, and it is install_specdata. This
   is the check that stops a sixth site from quietly reintroducing the
   gap - the code-review rule made executable.
"""
import os
import re
import shutil
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

failed = 0


def check(label, got, want):
    global failed
    if got != want:
        failed += 1
        print(f"  FAIL {label}: got {got!r}, wanted {want!r}")
    else:
        print(f"  ok   {label}")


# A minimal SpecData that satisfies the auditor's structure. One
# encounter, one spec, one hero bucket whose node histogram agrees with
# its declared samples. The shape mirrors the emitted file closely
# enough for verify_hero_contract's brace-matched readers - including
# the per-bucket sig / castSamples / cpm / runSeconds / topBuild the
# auditor requires. If the auditor's expectations tighten further, this
# fixture should fail WITH it, and the first check below will say so
# in one line rather than as four confusing downstream failures.
GOOD = """-- AUTO-GENERATED test fixture
local ADDON, NS = ...
NS.Reference = NS.Reference or {}
NS.Reference.__stamp = "test 2026-09-05"
NS.Reference.__byEncounter = NS.Reference.__byEncounter or {}
NS.Reference.__byEncounter["9999"] = { __name = "Fixture Boss",
  __zone = "Nowhere", __kind = "raid" }
for k, v in pairs({
  ["Priest:Shadow"] = {
    samples = 10, class = "Priest", spec = "Shadow",
    heroes = {
      { name = "Voidweaver", samples = 6, subTree = 74,
        sig = { 117290 }, castSamples = 4, runSeconds = 240,
        cpm = { [8092] = 22.5, [15407] = 31.0 },
        topBuild = { { e = 117290 }, { e = 90350 } },
        topBuildSource = "wcl rank 1",
        entries = { [117290] = 6 },
        nodes = { [90350] = 6, [90351] = 5 },
      },
      { name = "Archon", samples = 4, subTree = 75,
        sig = { 117291 }, castSamples = 3, runSeconds = 251,
        cpm = { [8092] = 21.0, [15407] = 29.5 },
        topBuild = { { e = 117291 }, { e = 90360 } },
        topBuildSource = "wcl rank 2",
        entries = { [117291] = 4 },
        nodes = { [90360] = 4, [90361] = 3 },
      },
    },
  },
}) do NS.Reference.__byEncounter["9999"][k] = v end
"""

# Same file, one lie: bucket 0 declares 3 players while its own node
# histogram is held by 6. This is the exact defect class the 2026-09-04
# addendum chased for a session - a denominator the file itself
# contradicts.
BAD = GOOD.replace('{ name = "Voidweaver", samples = 6,',
                   '{ name = "Voidweaver", samples = 3,')
assert BAD != GOOD


def logged(fn, *args):
    """Run fn while capturing blueprint_fetch's log() output."""
    lines = []
    real = bf.log
    bf.log = lambda msg="": lines.append(str(msg))
    try:
        result = fn(*args)
    finally:
        bf.log = real
    return result, "\n".join(lines)


print("the auditor itself distinguishes the two fixtures")
# If verify_hero_contract passes BAD, every check below tests nothing.
import subprocess
for name, text, wantcode in (("good", GOOD, 0), ("bad", BAD, 1)):
    fd, tmp = tempfile.mkstemp(suffix=".lua")
    os.close(fd)
    Path(tmp).write_text(text, encoding="utf-8")
    r = subprocess.run([sys.executable, "verify_hero_contract.py", tmp],
                       capture_output=True, text=True,
                       cwd=os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    os.unlink(tmp)
    check(f"{name} fixture exits {wantcode}",
          (r.returncode != 0) and 1 or 0, wantcode)

work = tempfile.mkdtemp(prefix="install_gate_")
addons = Path(work) / "AddOns"
addon = addons / "Hindsight"
addon.mkdir(parents=True)
(addon / "Hindsight.toc").write_text("## Title: Hindsight\n")
dest = addon / "SpecData.lua"

try:
    print("bad data is refused and the destination is untouched")
    okd, out = logged(bf.install_specdata, str(addons), BAD)
    check("returns False", okd, False)
    check("says NOT INSTALLED", "NOT INSTALLED" in out, True)
    check("destination not written", dest.exists(), False)

    print("bad data cannot overwrite a good install either")
    dest.write_text("-- previous good data\n", encoding="utf-8")
    okd, out = logged(bf.install_specdata, str(addons), BAD)
    check("returns False", okd, False)
    check("previous data intact",
          dest.read_text(encoding="utf-8"), "-- previous good data\n")

    print("good data installs")
    okd, out = logged(bf.install_specdata, str(addons), GOOD)
    check("returns True", okd, True)
    check("says INSTALLED", "INSTALLED TO" in out, True)
    check("bytes on disk match", dest.read_text(encoding="utf-8"), GOOD)

    print("a missing auditor refuses rather than installing unaudited")
    # Point the door at a copy of the tree with the auditor absent, by
    # running it with __file__ redirected - simplest honest simulation
    # is a monkeypatched Path.exists? No: relocate. Copy the module's
    # folder minus the auditor and import from there is heavyweight;
    # instead, temporarily rename the auditor beside the real module.
    here = Path(bf.__file__).resolve().parent
    auditor = here / "verify_hero_contract.py"
    parked = here / "verify_hero_contract.py.parked"
    os.rename(auditor, parked)
    try:
        dest.unlink()
        okd, out = logged(bf.install_specdata, str(addons), GOOD)
        check("returns False", okd, False)
        check("says why", "cannot be audited" in out, True)
        check("nothing written", dest.exists(), False)
    finally:
        os.rename(parked, auditor)
finally:
    shutil.rmtree(work, ignore_errors=True)

print("install_dest has exactly one caller: the door")
src = Path(bf.__file__).resolve().parent / "blueprint_fetch.py"
text = src.read_text(encoding="utf-8")
calls = [m.start() for m in re.finditer(r"(?<!def )install_dest\(", text)]
check("call sites", len(calls), 1)
if len(calls) == 1:
    # ... and that one call is inside install_specdata, between its def
    # and the next top-level def.
    start = text.find("def install_specdata(")
    end = text.find("\ndef ", start + 1)
    check("the caller is install_specdata",
          start != -1 and start < calls[0] < end, True)

print("no site bypasses the door by writing to install_dest's result")
# The historical sites wrote via dest.write_text / write_lua(dest, ...).
# With one caller pinned above, any NEW "dest = install_dest" pattern
# already fails; this catches the lazier bypass of inlining the path
# arithmetic. Heuristic, deliberately narrow: flag only a write_text or
# write_lua on the same line as 'args.install'.
bypass = [ln for ln in text.splitlines()
          if "args.install" in ln
          and ("write_text" in ln or "write_lua" in ln)]
check("inline install writes", len(bypass), 0)

print(f"{'PASSED' if failed == 0 else 'FAILED'} "
      f"test_install_gate ({failed} failures)")
sys.exit(1 if failed else 0)
