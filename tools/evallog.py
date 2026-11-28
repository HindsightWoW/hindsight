#!/usr/bin/env python3
"""Where evaluation results are kept, and what makes two comparable.

Today's numbers live in a transcript and a paragraph: 0.22 findings per
player at a field of ten, 0% detection at a 25% deviation. The next
measurement has nothing to be compared against, so the question "did
that change help" cannot be answered, which is the whole point of
having measured.

THE KEY IS THE ENGINE, NOT THE DATE. A false positive rate means
nothing on its own - it is a rate produced by a particular set of
thresholds. Move Z_BASE and the same cache gives a different number,
and plotting the two together would show an improvement that is only a
relabelling. So every record carries a fingerprint of the constants
that produced it, and the reader refuses to compare across fingerprints
without saying so.

    py evallog.py                     # history, grouped by engine
    py evallog.py --engine            # what the current engine hashes to

Appended, never rewritten. A results file that can be edited is a
results file that will be.
"""

import argparse
import datetime
import hashlib
import io
import json
import os
import re
import sys

STORE = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                     "evaluations.jsonl")

# The constants that decide what counts as a finding. Anything here
# changing means past results describe a different engine.
ENGINE_CONSTANTS = ("MIN_OBSERVATIONS", "FLOOR_ABS", "FLOOR_REL",
                    "Z_BASE", "Z_PER_DOUBLING", "Z_REFERENCE_K",
                    "RATE_FLOOR", "PRESENCE_SHARE", "PER_FIGHT_MAX",
                    "PER_FIGHT_FLOOR")


def engine_fingerprint():
    """(short hash, {name: value}) for the thresholds in force.

    Read from evaluate_holdout's source rather than imported, so this
    works when that module cannot be imported - and so the fingerprint
    describes the file on disk rather than whatever is in memory.
    """
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                        "evaluate_holdout.py")
    values = {}
    with io.open(path, encoding="utf-8") as fh:
        for line in fh:
            m = re.match(r"^([A-Z_]+)\s*=\s*([-\d.]+)", line)
            if m and m.group(1) in ENGINE_CONSTANTS:
                values.setdefault(m.group(1), m.group(2))
    missing = [c for c in ENGINE_CONSTANTS if c not in values]
    if missing:
        # Louder than a wrong hash. A fingerprint computed from four of
        # six constants would look stable across a change to the other
        # two, which is the exact failure this exists to prevent.
        raise SystemExit("evallog: cannot fingerprint the engine, "
                         "missing %s from evaluate_holdout.py"
                         % ", ".join(missing))
    blob = ";".join("%s=%s" % (k, values[k]) for k in ENGINE_CONSTANTS)
    return hashlib.sha256(blob.encode()).hexdigest()[:8], values


def artifact_id(path):
    """The sha256 stamped in a SpecData.lua, first twelve chars."""
    if not path or not os.path.exists(path):
        return ""
    with io.open(path, encoding="utf-8", errors="replace") as fh:
        head = fh.read(4000)
    m = re.search(r'sha256\s*=\s*"([0-9a-f]+)"', head)
    return m.group(1)[:12] if m else ""


def record(kind, cache, artifact, settings, results, store=STORE):
    """Append one result. Returns the record."""
    fp, values = engine_fingerprint()
    rec = {
        "when": datetime.datetime.now().strftime("%Y-%m-%d %H:%M"),
        "kind": kind,
        "engine": fp,
        "thresholds": values,
        "artifact": artifact_id(artifact),
        "cache": os.path.basename(cache or ""),
        "settings": settings,
        "results": results,
    }
    with io.open(store, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(rec, sort_keys=True) + "\n")
    return rec


def read(store=STORE):
    out = []
    if not os.path.exists(store):
        return out
    with io.open(store, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if line:
                try:
                    out.append(json.loads(line))
                except ValueError:
                    # A corrupt line is skipped and SAID, not silently
                    # dropped - a results file that quietly loses rows
                    # is worse than none.
                    print("  (skipped an unreadable line in %s)" % store,
                          file=sys.stderr)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--engine", action="store_true",
                    help="print the current engine fingerprint and exit")
    ap.add_argument("--store", default=STORE)
    args = ap.parse_args()

    fp, values = engine_fingerprint()
    if args.engine:
        print("\nengine %s" % fp)
        for k in ENGINE_CONSTANTS:
            print("  %-18s %s" % (k, values[k]))
        return 0

    rows = read(args.store)
    print("\nEVALUATION HISTORY")
    print("=" * 64)
    print("\n  current engine   %s" % fp)
    if not rows:
        print("\n  nothing recorded yet. Pass --record to "
              "evaluate_holdout.py\n  or evaluate_sensitivity.py.")
        return 0

    by_engine = {}
    for r in rows:
        by_engine.setdefault(r.get("engine", "?"), []).append(r)

    for eng, group in sorted(by_engine.items(),
                             key=lambda kv: kv[1][-1].get("when", "")):
        mark = "  <- current" if eng == fp else ""
        print("\n  engine %s%s" % (eng, mark))
        if eng != fp:
            # Named, not hidden. The temptation is to plot everything on
            # one axis; these numbers were produced by different rules
            # and the difference between them is not a result.
            diffs = [k for k in ENGINE_CONSTANTS
                     if group[0].get("thresholds", {}).get(k)
                     != values.get(k)]
            print("      DIFFERENT THRESHOLDS (%s) - not comparable with"
                  " the current engine" % ", ".join(diffs or ["unknown"]))
        for r in group:
            res = r.get("results") or {}
            summary = ", ".join("%s=%s" % (k, v)
                                for k, v in sorted(res.items()))
            print("      %s  %-11s art %-12s %s"
                  % (r.get("when", "?"), r.get("kind", "?"),
                     r.get("artifact") or "-", summary[:80]))
    print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
