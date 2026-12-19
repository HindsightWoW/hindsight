#!/usr/bin/env python3
"""What the coach says on every set A fixture (release 1, task 4).

    py coach_report.py <addon folder> [--fixtures spec_fixtures] [--jobs N]

Each fixture is replayed through the real addon by
Hindsight-tests/specsim.lua in its "coach" mode, which prints what
NS.Coach() returns after the pull. Checked on every fixture:

  - at least one item, and at most three
  - no item says "I don't know", "not compared" or "too few"
  - every title is 8 words at most; every proof has two numbers at most
  - every item has id, rung (1 to 7), title, proof, check, basis and tab
  - no Lua error

Then how many fixtures land on each rung (the headline's). Offline: no
network. Exit 1 if any check fails.
"""
import argparse
import os
import re
import shutil
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import specsim  # noqa: E402

BANNED = ("i don't know", "not compared", "too few")
TABS = {"OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL"}
NUMBER = re.compile(r"\d[\d:.]*")


def parse(out):
    items, errors = [], []
    for line in out.splitlines():
        if line.startswith("COACH\t"):
            f = line.split("\t")
            if len(f) != 9:
                errors.append("malformed COACH line: " + line)
                continue
            items.append(dict(zip(("i", "rung", "id", "title", "proof", "check", "basis", "tab"), f[1:])))
        elif line.startswith("COACHERR") or line.startswith("STDERR"):
            errors.append(line)
    return items, errors


def check(items, errors):
    bad = list(errors)
    if not items:
        bad.append("no item")
    if len(items) > 3:
        bad.append("%d items" % len(items))
    for it in items:
        for k in ("id", "title", "proof", "check", "basis", "tab"):
            if it.get(k) in (None, "", "nil"):
                bad.append("item %s has no %s" % (it.get("i"), k))
        if not it["rung"].isdigit() or not 1 <= int(it["rung"]) <= 7:
            bad.append("rung %r" % it["rung"])
        if it["tab"] not in TABS:
            bad.append("tab %r" % it["tab"])
        text = " ".join(it[k] for k in ("title", "proof", "check", "basis")).lower()
        for b in BANNED:
            if b in text:
                bad.append("says %r: %s" % (b, text))
        if len(it["title"].split()) > 8:
            bad.append("title over 8 words: " + it["title"])
        if len(NUMBER.findall(it["proof"])) > 2:
            bad.append("proof with more than two numbers: " + it["proof"])
    return bad


def main(argv):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    ap = argparse.ArgumentParser()
    ap.add_argument("addon")
    ap.add_argument("--fixtures", default=specsim.FIXTURES)
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 4)
    a = ap.parse_args(argv[1:])
    d = os.path.join(a.fixtures, "A")
    fixtures = [os.path.join(d, f) for f in sorted(os.listdir(d)) if f.endswith(".fix")]
    cmd = specsim.lua_cmd()
    work = specsim.workspace(a.addon)
    try:
        with ThreadPoolExecutor(max_workers=a.jobs) as ex:
            outs = list(ex.map(lambda p: specsim.run_one(cmd, work, p, a.fixtures, "coach"), fixtures))
    finally:
        shutil.rmtree(work, ignore_errors=True)
    rungs, failed = Counter(), 0
    for path, out in zip(fixtures, outs):
        items, errors = parse(out)
        bad = check(items, errors)
        name = os.path.basename(path)
        if items:
            rungs[int(items[0]["rung"])] += 1
        if bad:
            failed += 1
            print("FAIL  %s" % name)
            for b in bad[:6]:
                print("      " + b[:220])
        else:
            print("ok    %s  %s" % (name, " | ".join("%s %s" % (it["rung"], it["title"]) for it in items)))
    print()
    print("headline rung, %d fixtures:" % len(fixtures))
    for r in range(1, 8):
        print("  rung %d: %d" % (r, rungs.get(r, 0)))
    print("%d failed" % failed)
    print("coach report: %d pulls, %s; headline rungs %s" % (
        len(fixtures), "all pass" if not failed else "%d FAILED" % failed,
        ", ".join("%d on %d" % (rungs[r], r) for r in sorted(rungs))))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
