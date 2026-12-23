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
  - Coach Summary in Focus (release 1, task 7), drawn after the pull:
    under 90 words (Coach Summary: 120 at most), no overlapping text, nothing under 12 px or outside
    its box (Hindsight-tests/summary_check.lua)
  - Stay Alive in Focus (release 1, task 8): the same checks
  - Quick Wins in Focus (release 1, task 9): the same checks, and its
    text never says "I don't know", "not compared" or "too few"

--screen NAME prints that fixture's Coach Summary, Stay Alive and Quick Wins
as drawn.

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


WORDS = 90   # SPEC-2.0, rule 8: under 90 words a screen in Focus
# Coach Summary, at most 120 (owner, Dec 22, task 12b: the next-pull screen)
SUMMARY_WORDS = 120
# Quick Wins, at most 120 too (owner, Dec 22, task 12c: "Focus word limit as
# on Coach Summary")
QUICK_WORDS = 120
# task 12c asks for a grey "Not compared yet" chip on a block that can't be
# judged; the chip is the only place Quick Wins may say it
QUICK_CHIP = "not compared yet"


def parse(out):
    items, errors = [], []
    summary = {"words": None, "screen": [], "bad": [],
               "stay_words": None, "stay_screen": [], "stay_bad": [],
               "quick_words": None, "quick_screen": [], "quick_bad": []}
    for line in out.splitlines():
        if line.startswith("QUICKWINS\t"):
            summary["quick_words"] = int(line.split("\t")[1])
        elif line.startswith("QUICKSCREEN\t"):
            summary["quick_screen"].append(line.split("\t", 1)[1])
        elif line.startswith("QUICKBAD "):
            summary["quick_bad"].append(line[len("QUICKBAD "):])
        elif line.startswith("STAYALIVE\t"):
            summary["stay_words"] = int(line.split("\t")[1])
        elif line.startswith("STAYSCREEN\t"):
            summary["stay_screen"].append(line.split("\t", 1)[1])
        elif line.startswith("STAYBAD "):
            summary["stay_bad"].append(line[len("STAYBAD "):])
        elif line.startswith("SUMMARY\t"):
            summary["words"] = int(line.split("\t")[1])
        elif line.startswith("SCREEN\t"):
            summary["screen"].append(line.split("\t", 1)[1])
        elif line.startswith("SUMMARYBAD "):
            summary["bad"].append(line[len("SUMMARYBAD "):])
        elif line.startswith("COACH\t"):
            f = line.split("\t")
            if len(f) != 9:
                errors.append("malformed COACH line: " + line)
                continue
            items.append(dict(zip(("i", "rung", "id", "title", "proof", "check", "basis", "tab"), f[1:])))
        elif line.startswith("COACHERR") or line.startswith("STDERR"):
            errors.append(line)
    return items, errors, summary


def check(items, errors, summary=None):
    bad = list(errors)
    if summary is not None:
        if summary["words"] is None:
            bad.append("Coach Summary was not drawn")
        elif summary["words"] > SUMMARY_WORDS:
            bad.append("Coach Summary has %d words" % summary["words"])
        bad.extend("Coach Summary: " + b for b in summary["bad"])
        if summary.get("stay_words") is None:
            bad.append("Stay Alive was not drawn")
        elif summary["stay_words"] >= WORDS:
            bad.append("Stay Alive has %d words" % summary["stay_words"])
        bad.extend("Stay Alive: " + b for b in summary.get("stay_bad", []))
        if summary.get("quick_words") is None:
            bad.append("Quick Wins was not drawn")
        elif summary["quick_words"] > QUICK_WORDS:
            bad.append("Quick Wins has %d words" % summary["quick_words"])
        bad.extend("Quick Wins: " + b for b in summary.get("quick_bad", []))
        quick = " ".join(summary.get("quick_screen", [])).lower().replace(QUICK_CHIP, "")
        for b in BANNED:
            if b in quick:
                bad.append("Quick Wins says %r" % b)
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
    ap.add_argument("--screen", action="append", default=[], help="print this fixture's Coach Summary")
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
    rungs, failed, most, most_stay, most_quick = Counter(), 0, 0, 0, 0
    for path, out in zip(fixtures, outs):
        items, errors, summary = parse(out)
        bad = check(items, errors, summary)
        name = os.path.basename(path)
        most = max(most, summary["words"] or 0)
        most_stay = max(most_stay, summary["stay_words"] or 0)
        most_quick = max(most_quick, summary["quick_words"] or 0)
        if name in a.screen or name.replace(".fix", "") in a.screen:
            print("--- %s: Coach Summary, %s words" % (name, summary["words"]))
            for ln in summary["screen"]:
                print("    " + ln)
            print("--- %s: Stay Alive, %s words" % (name, summary["stay_words"]))
            for ln in summary["stay_screen"]:
                print("    " + ln)
            print("--- %s: Quick Wins, %s words" % (name, summary["quick_words"]))
            for ln in summary["quick_screen"]:
                print("    " + ln)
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
    print("Coach Summary: at most %d words on one pull (limit: %d)" % (most, SUMMARY_WORDS))
    print("Stay Alive: at most %d words on one pull (limit: under %d)" % (most_stay, WORDS))
    print("Quick Wins: at most %d words on one pull (limit: %d)" % (most_quick, QUICK_WORDS))
    print("%d failed" % failed)
    print("coach report: %d pulls, %s; headline rungs %s" % (
        len(fixtures), "all pass" if not failed else "%d FAILED" % failed,
        ", ".join("%d on %d" % (rungs[r], r) for r in sorted(rungs))))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
