#!/usr/bin/env python3
"""X0 offline (ruling 007): replay logged fights through the addon's own
gap counter and compare with what Hindsight recorded in game.

Local and read-only - no Warcraft Logs, no raid night. Needs WoW's
combat log and your CHARACTER SavedVariables from the same pulls:

    py replay_gaps.py --log "<combat log>" --sv "<character Hindsight.lua>" \
        --player Psychostep --addon "<Hindsight folder>" [--addon "<another>"]

For each saved boss pull found in the log, the fight's own casts are
replayed through each --addon's Rotation.lua (Hindsight-tests/
replay_gaps.lua), in both possible hardcast event orders, and the
seconds in gaps over 2 s are printed beside what Hindsight recorded.
Replaying the build the pulls were recorded on must reproduce the
recorded numbers; that is what makes the replay a stand-in for a raid
night. gaps.py (the rule the reference would use) is printed too.
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile

import combatlog
import gaps
import x0_gaps
from luafind import find_lua

HERE = os.path.dirname(os.path.abspath(__file__))
TESTS = os.path.join(HERE, "Hindsight-tests")
ORDERS = ("succ_stop", "stop_succ")
LUA51_SHIM = None


def shim():
    global LUA51_SHIM
    if LUA51_SHIM is None:
        import run_harness
        LUA51_SHIM = run_harness.LUA51_SHIM
    return LUA51_SHIM


def write_events(pairs, path):
    with open(path, "w", encoding="utf-8") as out:
        for p, f in pairs:
            out.write("= %s|%d|%.2f\n" % (f["name"].replace("|", "/"), p["encounterID"], p["duration"]))
            for e in sorted(f["life"], key=lambda e: (e["_t"], e["type"] != "begincast")):
                out.write("%.3f %s %d\n" % (e["_t"], e["type"], e.get("abilityGameID") or 0))


def replay(addon, events, order):
    lua, ver = find_lua(prefer="5.1", extra_dirs=[HERE])
    if not lua:
        raise SystemExit("no Lua interpreter found")
    work = tempfile.mkdtemp(prefix="hindsight_replay_")
    try:
        shutil.copytree(addon, os.path.join(work, "Hindsight"))
        for f in os.listdir(TESTS):
            if f.endswith(".lua"):
                shutil.copy(os.path.join(TESTS, f), work)
        cmd = ([lua] if ver == "5.1" else [lua, "-e", shim()]) + ["replay_gaps.lua", events, order]
        r = subprocess.run(cmd, cwd=work, capture_output=True, text=True)
        out = []
        for line in r.stdout.splitlines():
            if line.startswith("LOADERR"):
                raise SystemExit(line)
            if line.startswith("REPLAY "):
                name, n, secs = line[7:].rsplit("|", 2)
                out.append(float(secs))
        return out
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--log", required=True, action="append")
    ap.add_argument("--sv", required=True, action="append", help="CHARACTER SavedVariables Hindsight.lua (repeatable)")
    ap.add_argument("--player", required=True)
    ap.add_argument("--addon", required=True, action="append", help="a Hindsight folder (repeatable)")
    a = ap.parse_args(argv)
    pulls, seen = [], set()
    for sv in a.sv:
        for p in x0_gaps.read_sv(sv):
            if p["startedAt"] not in seen:
                seen.add(p["startedAt"])
                pulls.append(p)
    pairs = []
    for log in a.log:
        pairs += x0_gaps.match(pulls, combatlog.read_log(log, a.player))
    if not pairs:
        print("No saved pull matches a fight in these logs.")
        return 1
    tmp = tempfile.mkdtemp(prefix="hindsight_events_")
    ev = os.path.join(tmp, "events.txt")
    write_events(pairs, ev)
    cols = []
    for ad in a.addon:
        label = os.path.basename(os.path.normpath(ad))
        for order in ORDERS:
            cols.append(("%s %s" % (label, order), replay(ad, ev, order)))
    print("seconds in gaps over 2 s, per saved pull")
    print("%-24s %9s %8s  %s" % ("pull", "recorded", "gaps.py", "  ".join("%14s" % c[0][-14:] for c in cols)))
    for i, (p, f) in enumerate(pairs):
        rec = sum(g for _, g in p["dead"])
        lg = gaps.log_gaps(f["life"], empower="as_cast")["deadSeconds"]
        print("%-24s %8.1fs %7.1fs  %s" % (f["name"][:24], rec, lg,
              "  ".join("%13.1fs" % c[1][i] if i < len(c[1]) else "%14s" % "-" for c in cols)))
    print()
    for label, vals in cols:
        ok = sum(1 for i, (p, f) in enumerate(pairs)
                 if i < len(vals) and gaps.agrees(sum(g for _, g in p["dead"]), vals[i]))
        print("%-32s reproduces the recorded pull on %d of %d" % (label, ok, len(pairs)))
    shutil.rmtree(tmp, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
