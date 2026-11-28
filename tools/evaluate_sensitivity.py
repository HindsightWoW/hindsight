#!/usr/bin/env python3
"""How big does a mistake have to be before the engine says anything?

evaluate_holdout measures NOISE: findings raised against players drawn
from the same strong field as the reference. Its own header is blunt
that an engine which says nothing scores perfectly on it, which is why
harness_golden fixture H asserts a real deviation still gets reported -
one hand-built case, not a rate.

This is the other half. Take a held-out player, move ONE ability's rate
to a known multiple of the field's median, and ask whether the rule
flags that ability. Sweep the multiple and you get a detection curve:
the size of mistake the addon can be trusted to catch, and the size it
will miss.

    py evaluate_sensitivity.py <cache> --artifact <SpecData.lua>

WHAT THIS DOES NOT MEASURE. It plants a synthetic deviation on an
ability that is already scoreable - not VARIABLE, not contextual, cast
by the player. So it measures the threshold, not the coverage: an
ability the engine never examines is missed at every effect size and
does not appear here at all. The number of abilities excluded for each
reason is printed for that reason.

Nor does it claim the planted deviations are the mistakes players
actually make. A rate at half the field median is a definite, uniform
thing; a real mistake is not. What the curve gives you is a floor - if
a 2x deviation is missed most of the time, no real mistake of that size
is being caught either.
"""

import argparse
import copy
import sys

from evaluate_holdout import (build_reference, findings_for,
                              load_contextual)
from holdout import load, split_spec, splittable

# The multiples to plant. Below 1.0 is casting too little, above is too
# much. 0.5 and 2.0 are the ones to look at: half or double the field's
# median is a difference any player would call real.
FACTORS = [0.25, 0.5, 0.75, 0.9, 1.1, 1.5, 2.0, 4.0]


def examinable(aid, d, row, ref, ctx):
    """Would the rule look at this ability at all, for this player?

    ASKED, NOT REIMPLEMENTED. The first version copied findings_for's
    exclusions - contextual, VARIABLE, never-cast - into this file. That
    is two copies of one rule, and it failed exactly as you would
    expect: deleting the VARIABLE test from the real rule changed
    nothing here, because this file still applied its own. A tool that
    cannot notice the engine changing is not measuring the engine.

    So the question is put to the rule instead. Plant an absurd
    deviation - a hundred times the median - and see whether it is
    flagged. An ability the rule declines to examine is missed at every
    size, including that one, and drops out of the denominator without
    this file needing to know why.
    """
    probe = copy.deepcopy(row)
    probe.setdefault("cpm", {})[aid] = max(d["p50"], 0.1) * 100.0
    flags, _thr, _zero = findings_for(probe, ref, ctx)
    return any(a == aid for a, *_ in flags)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cache")
    ap.add_argument("--hold", type=int, default=5)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--min-train", type=int, default=10)
    ap.add_argument("--artifact", default="",
                    help="an emitted SpecData.lua, so the evaluation "
                         "applies the same __contextual marks the addon "
                         "will")
    ap.add_argument("--record", action="store_true",
                    help="append the result to evaluations.jsonl")
    args = ap.parse_args()

    contextual = load_contextual(args.artifact) if args.artifact else {}
    data = load(args.cache)

    # SAME ITERATION AS evaluate_holdout, deliberately. The cache is
    # keyed by encounter with the accumulators under __acc_<eid>, and
    # the per-parse rows live under "parses". An earlier draft of this
    # file guessed "perParse" from the docstring and found nothing -
    # the same class of mistake that put an invented field shape into
    # the stratifier. Read the working loop, do not infer it.
    specs = {}
    for key, val in data.items():
        if not str(key).startswith("__acc_") or not isinstance(val, dict):
            continue
        eid = str(key)[len("__acc_"):]
        for spec, acc in val.items():
            if isinstance(acc, dict) and splittable(acc):
                specs[(eid, spec)] = acc

    if not specs:
        print("NO PER-PARSE DATA")
        print("  This cache has no `parses` rows, so a holdout cannot")
        print("  be built. It predates the change that records them.")
        return 2

    planted = {f: 0 for f in FACTORS}
    caught = {f: 0 for f in FACTORS}
    excluded = {}
    specs_used, players = 0, 0

    for (eid, spec), acc in sorted(specs.items()):
        rows = acc["parses"]
        if len(rows) - args.hold < args.min_train:
            continue
        train, test = split_spec(rows, args.hold, args.seed)
        if not test:
            continue
        ref = build_reference(train)
        if not ref:
            continue
        ctx = contextual.get(spec) or set()
        specs_used += 1

        for row in test:
            players += 1
            for aid, d in ref.items():
                if not examinable(aid, d, row, ref, ctx):
                    excluded["not examined"] = \
                        excluded.get("not examined", 0) + 1
                    continue
                for f in FACTORS:
                    # ONE ability moved, everything else untouched. The
                    # threshold rises with the NUMBER of abilities
                    # compared, so changing several at once would test a
                    # different rule than the one players meet.
                    hurt = copy.deepcopy(row)
                    hurt.setdefault("cpm", {})[aid] = d["p50"] * f
                    flags, _thr, _zero = findings_for(hurt, ref, ctx)
                    planted[f] += 1
                    if any(a == aid for a, *_ in flags):
                        caught[f] += 1

    print("\nSENSITIVITY EVALUATION")
    print("=" * 64)
    print()
    print("  cache            %s" % args.cache.split("\\")[-1].split("/")[-1])
    print("  seed / hold      %d / %d" % (args.seed, args.hold))
    print("  spec-encounters  %d evaluated" % specs_used)
    print("  held-out players %d" % players)
    print()
    if not any(planted.values()):
        print("  nothing was scoreable - no curve to draw")
        return 1

    print("  planted deviation -> caught")
    for f in FACTORS:
        n, c = planted[f], caught[f]
        rate = (100.0 * c / n) if n else 0.0
        bar = "#" * int(rate / 4)
        print("    %5.2fx of median   %5.1f%%  (%d of %d)  %s"
              % (f, rate, c, n, bar))
    print()
    # One bucket, because the reason belongs to the rule and asking it
    # for one would mean copying it back in here.
    for why, n in sorted(excluded.items(), key=lambda kv: -kv[1]):
        print("  ability-player pairs the rule never examines: %d" % n)
    print()
    print("  A miss here is the THRESHOLD declining to speak, not the")
    print("  engine failing. Read it against the false positive rate:")
    print("  the two move together, and the question is whether the")
    print("  trade is in the right place.")

    if args.record:
        # Through evallog, so the record carries the engine fingerprint.
        # The first version wrote its own JSONL with no note of which
        # thresholds produced the numbers, which makes two runs look
        # comparable when they may not be.
        import evallog
        rec = evallog.record(
            "sensitivity", args.cache, args.artifact,
            {"seed": args.seed, "hold": args.hold,
             "min_train": args.min_train,
             "specs": specs_used, "players": players},
            {("caught@%gx" % f): round(100.0 * caught[f] / planted[f], 1)
             for f in FACTORS if planted[f]})
        print("\n  recorded: engine %s, artifact %s"
              % (rec["engine"], rec["artifact"] or "-"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
