#!/usr/bin/env python3
"""Split the full data file into one shipped file per class (release 1, task 9c).

The build writes one full data file: SpecData.lua, and SpecData_Heroic.lua
when Heroic is built. The tools and the gate keep reading those; the game
never loads them (they are not in Hindsight.toc) and they are not packaged
(.pkgmeta ignores them). What ships:

  SpecData_Shared.lua       the meta with the build facts (Settings' "Covers"
                            line, /hind debug, the selftest), each encounter's
                            header, Heroic's own meta and headers
  SpecData_<CLASS>.lua      13 files, one per class token. Each returns at its
                            top unless UnitClass("player") gives its token,
                            which is the same in every language

    py split_specdata.py <addon folder>             write the split files
    py split_specdata.py <addon folder> --verify    prove they add up exactly
    py split_specdata.py <addon folder> --measure   memory and load time

--full and --heroic name other full files (default: the addon folder's own
SpecData.lua, and SpecData_Heroic.lua when it is there); --out writes the
split files somewhere else. Offline: reads and writes files, nothing more.
The Lua half (split_specdata.lua) does the work, so the split files are
written and checked by the same Lua that reads them.
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from luafind import find_lua  # noqa: E402

WORKER = os.path.join(HERE, "split_specdata.lua")
TOKENS = ("DEATHKNIGHT", "DEMONHUNTER", "DRUID", "EVOKER", "HUNTER", "MAGE", "MONK",
          "PALADIN", "PRIEST", "ROGUE", "SHAMAN", "WARLOCK", "WARRIOR")
SHARED = "SpecData_Shared.lua"
FULL = "SpecData.lua"
FULL_HEROIC = "SpecData_Heroic.lua"
# what the toc loads in place of the full file, in this order
SPLIT_FILES = (SHARED,) + tuple("SpecData_%s.lua" % t for t in TOKENS)
# the full files: read by the tools, never loaded, never packaged
FULL_FILES = (FULL, FULL_HEROIC)
TIMEOUT = 600
# the line split_specdata.lua starts a class file's Heroic section with
HEROIC_MARK = 'local H = NS.ReferenceByDifficulty and NS.ReferenceByDifficulty["heroic"]'


def class_parts(text):
    """(Mythic part, Heroic part) of one class file's text: everything
    before the Heroic section, and the section (empty when there is none).
    The data tests count each against its own build's cache."""
    i = text.find("\n" + HEROIC_MARK + "\n")
    return (text, "") if i < 0 else (text[:i + 1], text[i + 1:])


def paths(addon, full=None, heroic=None, out=None):
    full = full or os.path.join(addon, FULL)
    if heroic is None:
        h = os.path.join(addon, FULL_HEROIC)
        heroic = h if os.path.exists(h) else None
    return full, heroic, out or addon


def run(mode, full, heroic, out, env=None):
    """(returncode, stdout lines) from the Lua worker."""
    lua, _ver = find_lua(prefer="5.1", extra_dirs=[HERE])
    if not lua:
        return 2, ["no Lua on this machine: install Lua 5.1 (winget install DEVCOM.Lua)"]
    e = dict(os.environ)
    e.update(env or {})
    r = subprocess.run([lua, WORKER, mode, full, heroic or "-", out],
                       capture_output=True, text=True, timeout=TIMEOUT, env=e)
    lines = (r.stdout or "").splitlines() + [ln for ln in (r.stderr or "").splitlines() if ln.strip()]
    return r.returncode, lines


def split(addon, **kw):
    full, heroic, out = paths(addon, **kw)
    os.makedirs(out, exist_ok=True)
    return run("split", full, heroic, out)


def verify(addon, **kw):
    """(ok, lines): the split files add up exactly to the full files, each
    class loads only its own profiles, and a class with no file loads none."""
    full, heroic, out = paths(addon, **kw)
    missing = [f for f in SPLIT_FILES if not os.path.exists(os.path.join(out, f))]
    if missing:
        return False, ["VERIFY FAIL missing: " + ", ".join(missing)]
    code, lines = run("verify", full, heroic, out)
    return code == 0 and any(ln == "VERIFY PASSED" for ln in lines), lines


def measure(addon, runs=3, **kw):
    """{name: (kb, seconds)} for 'full', each token, and 'NOCLASS'."""
    full, heroic, out = paths(addon, **kw)
    code, lines = run("measure", full, heroic, out, env={"SPLIT_RUNS": str(runs)})
    res = {}
    for ln in lines:
        p = ln.split()
        if len(p) == 4 and p[0] == "MEASURE":
            res[p[1]] = (float(p[2]), float(p[3]))
    return res


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("addon", help="the addon folder (addon/Hindsight)")
    ap.add_argument("--full", help="the full Mythic file (default: <addon>/SpecData.lua)")
    ap.add_argument("--heroic", help="the full Heroic file (default: <addon>/SpecData_Heroic.lua if present)")
    ap.add_argument("--out", help="where the split files go (default: the addon folder)")
    ap.add_argument("--verify", action="store_true", help="check, write nothing")
    ap.add_argument("--measure", action="store_true", help="memory and load time outside the game")
    ap.add_argument("--runs", type=int, default=3)
    a = ap.parse_args(argv)
    kw = dict(full=a.full, heroic=a.heroic, out=a.out)
    if not os.path.exists(paths(a.addon, **kw)[0]):
        print("no full data file: " + paths(a.addon, **kw)[0])
        return 2
    if a.measure:
        res = measure(a.addon, runs=a.runs, **kw)
        if "full" not in res:
            print("measure failed")
            return 1
        print("%-14s %10s %9s" % ("loaded", "memory", "load"))
        for name in ("full",) + TOKENS + ("NOCLASS",):
            if name in res:
                kb, t = res[name]
                label = {"full": "full file", "NOCLASS": "no class file"}.get(name, name)
                print("%-14s %7.1f MB %7.3f s" % (label, kb / 1024, t))
        return 0
    if a.verify:
        ok, lines = verify(a.addon, **kw)
        print("\n".join(lines))
        return 0 if ok else 1
    code, lines = split(a.addon, **kw)
    print("\n".join(lines))
    if code != 0:
        return code
    ok, lines = verify(a.addon, **kw)
    print("\n".join(lines))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
