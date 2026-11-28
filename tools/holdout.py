#!/usr/bin/env python3
"""Split a reference cohort into training and holdout sets.

Roadmap Phase 1. The question a reference engine has to answer is not
"can it reproduce its own reference?" - it can, trivially, because the
reference is where the numbers came from. The question is whether it
describes players it has never seen.

    30 eligible parses
        -> 25 build the reference
        ->  5 are evaluated against it

If the engine reports findings on held-out players who are, by
construction, drawn from the same strong field, those findings are
false positives and the thresholds are wrong.

REQUIRES per-parse rows
-----------------------
The build accumulator aggregates: `cpm[aid]` is a list of rates from
the parses that used that ability, with different lengths per ability
and no parse identity. A cohort cannot be reconstructed from it. This
tool therefore needs the `parses` list added to `merge_rotation`, which
means a cache written by a fetch AFTER that change.

Caches from before it are not broken, they simply cannot be split, and
this says so rather than silently producing a cohort of nothing.
"""
import argparse
import json
import random
import sys
from pathlib import Path


def load(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def splittable(spec):
    rows = spec.get("parses")
    return isinstance(rows, list) and len(rows) > 0


def split_spec(rows, hold, seed):
    """Deterministic split. Same seed and same input, same cohort.

    Deterministic on purpose: a holdout evaluation that moves every time
    it runs cannot be compared across model versions, which is the only
    reason to have one.
    """
    idx = list(range(len(rows)))
    random.Random(seed).shuffle(idx)
    held = set(idx[:hold])
    train = [r for i, r in enumerate(rows) if i not in held]
    test = [r for i, r in enumerate(rows) if i in held]
    return train, test


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("cache", help="a build_*.json accumulator")
    ap.add_argument("--hold", type=int, default=5,
                    help="parses held back per spec (default 5)")
    ap.add_argument("--min-train", type=int, default=10,
                    help="skip a spec whose training set would fall below "
                         "this (default 10)")
    ap.add_argument("--seed", type=int, default=1,
                    help="split seed; keep it fixed across model versions")
    ap.add_argument("--out", default="", help="write the split as JSON")
    args = ap.parse_args()

    data = load(args.cache)
    specs = data.get("specs") if isinstance(data, dict) else None
    if specs is None:
        specs = data if isinstance(data, dict) else {}

    total = len(specs)
    have_rows = [k for k, v in specs.items()
                 if isinstance(v, dict) and splittable(v)]

    print("cache        %s" % Path(args.cache).name)
    print("specs        %d" % total)
    print("splittable   %d" % len(have_rows))

    if not have_rows:
        # Skipped is not passed. A cache from before per-parse rows
        # existed cannot be split, and pretending otherwise would
        # produce an empty holdout that "passes" every evaluation.
        print()
        print("NOT SPLITTABLE")
        print("  This cache carries no per-parse rows, so it predates the")
        print("  `parses` field in merge_rotation. Holdout needs a fetch")
        print("  made after that change. The cache is not broken and is")
        print("  still usable for medians and distributions.")
        return 2

    out, skipped = {}, []
    for key in sorted(have_rows):
        rows = specs[key]["parses"]
        if len(rows) - args.hold < args.min_train:
            skipped.append((key, len(rows)))
            continue
        train, test = split_spec(rows, args.hold, args.seed)
        out[key] = {"train": train, "test": test}

    print("split        %d specs" % len(out))
    print("too thin     %d specs" % len(skipped))
    for key, n in skipped[:8]:
        print("    %-28s %d parses" % (key, n))
    if len(skipped) > 8:
        print("    ... and %d more" % (len(skipped) - 8))

    if out:
        sizes = sorted(len(v["train"]) for v in out.values())
        print("train size   min %d  median %d  max %d" % (
            sizes[0], sizes[len(sizes) // 2], sizes[-1]))

    if args.out:
        Path(args.out).write_text(
            json.dumps({"seed": args.seed, "hold": args.hold,
                        "specs": out}, indent=1), encoding="utf-8")
        print("written to   %s" % args.out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
