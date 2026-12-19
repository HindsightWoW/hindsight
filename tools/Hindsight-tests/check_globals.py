"""Every global name the addon's compiled Lua actually touches.

WHY THIS EXISTS. `luac -p` compiles an undefined global happily, because
Lua reads one as nil. So a rename that misses a use does not fail to
compile, does not fail any harness that never renders a frame, and shows
up as a blank tab on a player's screen. That happened twice in one
session:

  confCol  a rename swept a function and caught three uses belonging to
           a DIFFERENT local of the same name, leaving them pointing at
           nothing. The Overview tab drew an error instead of content.

  gap      a bare `gap` where `data.scores.identityGap` was meant. Always
           nil, so the branch never ran and a card gave the wrong reason
           for months. Nothing failed; it just quietly said the wrong
           thing.

The baseline is a snapshot of the global surface at a known-good state.
A NEW global is almost always a typo or a missed rename - a genuinely
new WoW API is rare, and adding it to the baseline is one line and a
moment's thought about whether it should be there.

Removals are not failures: deleting code should not need the baseline
updated.
"""
import re
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
BASE = HERE / "globals.baseline"


def find_luac():
    """A luac whose listing names globals, or None.

    Two failures hid behind the hardcoded "luac5.4". On Windows the
    binary is plain luac.exe, so the name never resolved and this
    script printed "skipped" and exited 0 - which release_gate.py
    recorded as an advisory and a human reads as green. The guard had
    never once run on the machine it was written for.

    The second is subtler and is why this probes instead of trusting a
    name. Lua 5.1 compiles a global read to GETGLOBAL; 5.2 and later
    route it through _ENV, and the scan below looks for _ENV. Handed a
    5.1 luac - which the gate's own search prefers, for good reasons
    that do not apply here - every file would come back with an empty
    global surface and pass. A guard that cannot fail is worse than no
    guard, so this compiles a known-bad snippet and keeps only an
    interpreter that reports it.
    """
    names = ("luac5.4", "luac54", "luac5.5", "luac55", "luac5.3", "luac53",
             "luac", "luac5.2", "luac52")
    probe = HERE / "_globals_probe.lua"
    try:
        probe.write_text("return zzz_probe_global\n")
        for cand in names:
            exe = shutil.which(cand)
            if not exe:
                local = HERE / (cand + ".exe")
                exe = str(local) if local.exists() else None
            if not exe:
                continue
            try:
                out = subprocess.run([exe, "-l", "-p", str(probe)],
                                     capture_output=True, text=True).stdout
            except OSError:
                continue
            if '_ENV "zzz_probe_global"' in out:
                return exe
    finally:
        try:
            probe.unlink()
        except OSError:
            pass
    return None


LUAC = find_luac()

# WHICH COPY THIS CHECKS. The bundled Hindsight-tests/Hindsight is a
# snapshot, refreshed by hand. This script used to compile it and only
# it, while release_gate.py handed the gate an artifact path and
# reported the answer as if it were about that artifact.
#
# The visible failure was harmless: the snapshot still held the bare
# `gap` this check was written to catch, so a clean working copy was
# reported BLOCKED for a bug it had already fixed. The invisible one is
# the reason this matters - a global typed into the real UI.lua reads
# clean, because the file being compiled does not contain the edit. The
# check that exists to catch a missed rename cannot see the rename.
#
# So: take the target as an argument, the same one the gate was given,
# and fall back to the snapshot only when asked for nothing.
ADDON = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else HERE / "Hindsight"


def globals_in(path):
    try:
        out = subprocess.run([LUAC, "-l", "-p", str(path)],
                             capture_output=True, text=True).stdout
    except FileNotFoundError:
        return None
    return set(re.findall(r'_ENV "([A-Za-z_][A-Za-z0-9_]*)"', out))


def read_baseline():
    known, cur = {}, None
    for line in BASE.read_text(encoding="utf-8").splitlines():
        if line.startswith("-- "):
            cur = line[3:].strip()
            known[cur] = set()
        elif line.strip() and cur:
            known[cur].add(line.strip())
    return known


def main():
    if not BASE.exists():
        print("  --   no baseline; nothing to compare against")
        return 0
    if not ADDON.is_dir():
        print(f"  FAIL {ADDON} is not a folder")
        print("GLOBAL SURFACE FAILED")
        return 1
    # Named out loud. A check whose subject is implicit is a check
    # nobody notices is pointed at the wrong thing.
    print(f"  --   global surface of {ADDON}")
    if LUAC is None:
        # Said before the scan, not from inside it, and never as a
        # success. The old code discovered this on the first file and
        # returned 0, which printed neither PASSED nor FAILED - so the
        # gate fell through to "did not run" as an advisory and the
        # release looked clean with this guard switched off.
        print("  --   NOT CHECKED: no luac that reports globals (needs 5.2+)")
        print("       winget install DEVCOM.Lua, or put luac54.exe beside "
              "this script")
        print("GLOBAL SURFACE NOT CHECKED")
        return 1
    print(f"  --   using {LUAC}")
    base = read_baseline()
    failed = 0
    for f in sorted(ADDON.glob("*.lua")):
        if f.name in ("SpecData.lua", "SpecData_Heroic.lua"):
            continue          # the full data files: no code, never loaded
        found = globals_in(f)
        if found is None:
            print(f"  FAIL {f.name}: {LUAC} could not read it")
            failed += 1
            continue
        new = found - base.get(f.name, set())
        if new:
            failed += 1
            print(f"  FAIL {f.name}: {len(new)} global(s) not in the baseline")
            for n in sorted(new):
                print(f"        {n}")
        else:
            print(f"  ok   {f.name}")
    if failed:
        print("\n  A new global is usually a missed rename or a typo."
              "\n  If it is a real API, add it to globals.baseline.")
    print("GLOBAL SURFACE " + ("PASSED" if failed == 0 else "FAILED"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
