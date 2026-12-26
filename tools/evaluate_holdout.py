#!/usr/bin/env python3
"""How often does the engine cry wolf at a player it has never seen?

Roadmap Phase 1. Every threshold in the addon is currently REASONED:
outside the middle 80%, past a robust z, scaled for the number of
abilities. Each argument is defensible and not one of them has been
checked against a player the model did not build itself from.

The check is a holdout. Take a spec's parses, build the reference from
most of them, and run the rest through it. Those held-out players are
drawn from the same strong field as the reference, so a finding against
one of them is - on average, and allowing that good players do differ -
a false positive. The rate is the number this file exists to produce.

    25 parses build the reference
     5 are compared against it
    findings on those 5 are the cost of the current thresholds

WHAT THIS CANNOT TELL YOU
-------------------------
Nothing about false NEGATIVES. Every held-out player is competent by
construction, so this measures noise, not sensitivity. An engine that
reports nothing at all scores perfectly here, which is why the golden
fixtures exist alongside it and why fixture H asserts that a real
deviation IS reported.

A NOTE ON THE RULE BELOW
------------------------
The thresholds are reimplemented here in Python rather than read from
the Lua. That is a second implementation of a rule that must not drift
from the first, which this project has been bitten by repeatedly. It is
deliberate: an evaluator that shares code with the thing it evaluates
cannot detect a mistake in the shared part. The constants are named
once, at the top, so a change in Rotation.lua is a one-line change here
and an obvious one.
"""
import argparse
import json
import math
import re
import statistics
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

from holdout import split_spec, splittable

# Mirrors Rotation.lua. Keep in step by hand; see the note above.
MIN_OBSERVATIONS = 5        # below this the addon ignores the distribution
FLOOR_ABS = 0.1             # /min
FLOOR_REL = 0.10            # of the median
Z_BASE = 2.5
Z_PER_DOUBLING = 0.5
Z_REFERENCE_K = 5           # abilities at which Z_BASE applies

# THE RULES PLAYERS GET (2026-09-27). --rules old reproduces what shipped
# before rules 1-3; --rules new is rules 1-3. Both are part of the engine
# fingerprint (evallog.ENGINE_CONSTANTS), so a run under one set cannot be
# filed as a trend of the other.
RATE_FLOOR = 0.5            # /min - the generator's floor, both rule sets
PRESENCE_SHARE = 0.5        # rule 1: of the cast logs, at any rate
PER_FIGHT_MAX = 6           # rule 2: uses in a fight this long
PER_FIGHT_FLOOR = 1         # rule 2: smallest spread judged against, in uses
# Rule 3. Must equal NS.SITUATIONAL in Rotation.lua - test_holdout_rules
# compares them, so the addon and its measurement cannot drift apart.
SITUATIONAL = frozenset({
    47528, 57994, 96231, 106839, 78675, 116705, 147362, 187707, 351338, 2139,
    115546,
    115008, 121536, 212653, 6544, 198793, 102401, 252216, 106898, 190784,
    212552, 79206, 111400, 73325, 370665, 374968, 406732, 116841, 1044,
    108199, 52174,
    109132, 2983, 36554, 195457, 358733, 358267,
})


def percentile(sorted_vals, q):
    n = len(sorted_vals)
    if n == 1:
        return sorted_vals[0]
    pos = q * (n - 1)
    lo = int(pos)
    hi = min(lo + 1, n - 1)
    return sorted_vals[lo] + (sorted_vals[hi] - sorted_vals[lo]) * (pos - lo)


def build_reference(train_rows, rules="new"):
    """Per ability: the distribution the addon would have been given.

    Mirrors the generator's inclusion rule, which it did not before:
    it kept any ability with MIN_OBSERVATIONS users at any rate, a
    broader reference than players ever had.
    """
    logs = sum(1 for row in train_rows if row.get("cpm"))
    per = {}
    for row in train_rows:
        for aid, rate in (row.get("cpm") or {}).items():
            try:
                r = float(rate)
            except (TypeError, ValueError):
                continue
            if r > 0:
                per.setdefault(str(aid), []).append(r)
    out = {}
    for aid, rates in per.items():
        if len(rates) < MIN_OBSERVATIONS:
            continue
        rates.sort()
        p50 = percentile(rates, 0.50)
        common = rules == "new" and logs and len(rates) >= PRESENCE_SHARE * logs
        if p50 < RATE_FLOOR and not common:
            continue
        mad = statistics.median([abs(r - p50) for r in rates])
        out[aid] = {"p10": percentile(rates, 0.10), "p50": p50,
                    "p90": percentile(rates, 0.90), "mad": mad,
                    "n": len(rates)}
    return out


def load_contextual(path):
    """Read `NS.Reference.__contextual` out of an emitted artifact.

    Parsed from the Lua rather than recomputed, because the point of
    measuring is to test the rule the ADDON will apply, not a second
    version of it that happens to agree.
    """
    if not path:
        return {}
    text = Path(path).read_text(encoding="utf-8", errors="replace")
    i = text.find("NS.Reference.__contextual = ")
    if i < 0:
        return {}
    line = text[i:text.find("\n", i)]
    out = {}
    for spec, body in re.findall(r'\["([^"]+)"\] = \{([^}]*)\}', line):
        ids = set(re.findall(r'\["(\d+)"\]', body))
        if ids:
            out[spec] = ids
    return out


def findings_for(player_row, ref, contextual=None, rules="new",
                 fight_rule="z"):
    """Apply the addon's rule and return the abilities it would flag.

    Each finding is (aid, mine, p50, kind, direction): kind "rate" or
    "fight" (rule 2), direction "below" or "above". Only "below" reaches
    a player as advice; both are deviations on the Execution tab.

    fight_rule decides a per-fight row:
      z          (default, what the addon does) a whole use outside the
                 field's p10-p90 AND the robust z in uses, floor
                 PER_FIGHT_FLOOR - the protection every per-minute row
                 gets. Held-out top players: 0.21 findings, 0.09 told.
      tolerance  the whole-use test alone, kept for comparison: 0.42
                 findings, 0.18 told
    """
    dur = float(player_row.get("dur") or 0)
    mins = dur / 60.0 if dur > 0 else 0
    k = max(len(ref), 1)
    thr = Z_BASE + Z_PER_DOUBLING * math.log(k / Z_REFERENCE_K, 2) \
        if k >= 1 else Z_BASE
    flagged, zero_cast = [], []
    contextual = contextual or set()
    for aid, d in ref.items():
        # Mirrors the addon: an ability whose rate the fight decides is
        # never a finding, checked before the spread test.
        if str(aid) in contextual:
            continue
        if rules == "new" and int(aid) in SITUATIONAL:
            continue
        mine = float((player_row.get("cpm") or {}).get(aid, 0.0) or 0.0)

        # VARIABLE: the field does not agree with itself, so there is
        # nothing to be outside of.
        if (d["p90"] - d["p10"]) >= max(d["p50"], 0.1):
            continue

        # NEVER CAST IS NOT A RATE DIFFERENCE.
        #
        # A held-out player at 0.00 against a field at 14.30 has almost
        # always not TAKEN the talent, and the addon filters those in
        # game with the spellbook check. This evaluator has no
        # spellbook, so counting them measures the absence of a filter
        # rather than the quality of a threshold - and they dominated
        # the first run, every one of them pinned at the z clamp.
        #
        # Counted separately so the number is visible rather than
        # quietly dropped: an ability the player HAS and never presses
        # is a real finding, and only the client can tell the two apart.
        if mine <= 0.0:
            zero_cast.append(aid)
            continue
        if rules == "new" and mins and d["p50"] * mins <= PER_FIGHT_MAX:
            # Rule 2: whole uses, scaled to this player's fight, flagged
            # only a full use outside the field's range.
            uses = int(math.floor(mine * mins + 0.5))
            lo_u, hi_u, mid_u = d["p10"] * mins, d["p90"] * mins, d["p50"] * mins
            outside = (uses <= lo_u - 1) or (uses >= hi_u + 1)
            if outside and fight_rule == "z":
                floor_u = max(d["mad"] * mins, PER_FIGHT_FLOOR)
                outside = abs((uses - mid_u) / floor_u) >= thr
            if outside:
                flagged.append((aid, round(mine, 2), round(d["p50"], 2), "fight",
                                "below" if uses < mid_u else "above"))
            continue

        if d["p10"] <= mine <= d["p90"]:
            continue

        floor = max(d["mad"], FLOOR_ABS, d["p50"] * FLOOR_REL)
        z = (mine - d["p50"]) / floor
        if abs(z) >= thr:
            flagged.append((aid, round(mine, 2), round(d["p50"], 2), "rate",
                            "below" if z < 0 else "above"))
    return flagged, thr, zero_cast


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--rules", choices=("old", "new"), default="new",
                    help="old: what players had before rules 1-3; new: rules 1-3")
    ap.add_argument("--fight-rule", choices=("tolerance", "z"), default="z",
                    help="how a per-fight row is judged under --rules new")
    ap.add_argument("cache")
    ap.add_argument("--hold", type=int, default=5)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--min-train", type=int, default=10)
    ap.add_argument("--artifact", default="",
                    help="an emitted SpecData.lua, so the evaluation "
                         "applies the same __contextual marks the addon "
                         "will")
    ap.add_argument("--record", action="store_true",
                    help="append the result to evaluations.jsonl, keyed "
                         "by the engine fingerprint so a run made under "
                         "different thresholds cannot be mistaken for a "
                         "trend")
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args(argv)

    ctx = load_contextual(args.artifact)
    data = json.load(open(args.cache, encoding="utf-8"))
    # The build cache is keyed by encounter; the accumulators live under
    # __acc_<eid>. Evaluate every spec of every encounter.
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
        print("  This cache has no `parses` rows, so a holdout cannot be")
        print("  built. It predates the change that records them.")
        return 2

    evaluated = skipped = 0
    total_players = total_findings = 0
    total_zero = 0
    worst = []
    flagged_players = 0
    by_kind = {}
    for (eid, spec), acc in sorted(specs.items()):
        rows = acc["parses"]
        if len(rows) - args.hold < args.min_train:
            skipped += 1
            continue
        train, test = split_spec(rows, args.hold, args.seed)
        ref = build_reference(train, rules=args.rules)
        if not ref:
            skipped += 1
            continue
        evaluated += 1
        for row in test:
            flagged, thr, zeros = findings_for(
                row, ref, ctx.get(spec), rules=args.rules,
                fight_rule=args.fight_rule)
            for f in flagged:
                k = (f[3], f[4])
                by_kind[k] = by_kind.get(k, 0) + 1
            total_players += 1
            total_findings += len(flagged)
            total_zero += len(zeros)
            if flagged:
                flagged_players += 1
                worst.append((len(flagged), spec, eid, flagged[:3]))

    print("HOLDOUT EVALUATION")
    print("=" * 64)
    print()
    print("  cache            %s" % Path(args.cache).name)
    print("  seed / hold      %d / %d" % (args.seed, args.hold))
    print("  rules            %s%s" % (args.rules, (
        ", fight rule %s" % args.fight_rule) if args.rules == "new" else ""))
    print("  contextual marks %s" % (
        ("%d specs" % len(ctx)) if ctx
        else "none (pass --artifact to apply them)"))
    print("  spec-encounters  %d evaluated, %d too thin" % (evaluated, skipped))
    print("  held-out players %d" % total_players)
    print()
    if total_players:
        print("  findings raised  %d" % total_findings)
        print("  per player       %.2f" % (total_findings / total_players))
        for kind, label in (("rate", "per-minute rows"), ("fight", "per-fight rows ")):
            b, a = by_kind.get((kind, "below"), 0), by_kind.get((kind, "above"), 0)
            print("    %s  %4d below, %4d above" % (label, b, a))
        shown = sum(v for (k, dirn), v in by_kind.items() if dirn == "below")
        print("  shortfalls (what a player is told)  %.2f per player" % (
            shown / total_players))
        print()
        print("  not cast at all  %d  (%.2f per player)" % (
            total_zero, total_zero / total_players))
        print("      Excluded above. Almost always a talent the player")
        print("      does not have; the addon filters these in game with")
        print("      the spellbook check, which this tool cannot see.")
        # Per PLAYER. This subtracted distinct spec-encounters, so two
        # flagged players in one spec-encounter counted once and the
        # clean share was overstated.
        clean = total_players - flagged_players
        print("  players with no findings  %d of %d  (%.0f%%)" % (
            clean, total_players, 100.0 * clean / total_players))
    if args.record and total_players:
        # Recorded through evallog so the numbers carry the thresholds
        # that produced them. A false positive rate is not a property of
        # the addon, it is a property of the addon AT A SET OF
        # THRESHOLDS, and two runs under different ones are not a trend.
        import evallog
        rec = evallog.record(
            "holdout", args.cache, args.artifact,
            {"seed": args.seed, "hold": args.hold, "rules": args.rules,
             "fight_rule": args.fight_rule,
             "min_train": args.min_train,
             "specs": evaluated, "players": total_players},
            {"per_player": round(total_findings / total_players, 3),
             "findings": total_findings,
             "not_cast_per_player": round(total_zero / total_players, 3),
             "shortfall_per_player": round(sum(
                 v for (k, dirn), v in by_kind.items() if dirn == "below")
                 / total_players, 3)})
        print("  recorded: engine %s, artifact %s"
              % (rec["engine"], rec["artifact"] or "-"))

    print()
    print("  These players are drawn from the same strong field as the")
    print("  reference. Findings against them are the price of the")
    print("  current thresholds. Good players do differ, so the honest")
    print("  target is 'low and explainable', not zero.")
    print()
    if worst:
        worst.sort(reverse=True)
        print("  noisiest cases")
        for n, spec, eid, sample in worst[:8]:
            print("    %-26s enc %-8s %d findings" % (spec, eid, n))
            if args.verbose:
                for aid, mine, med, z in sample:
                    print("        spell %-10s you %5.2f  field %5.2f  z %+.1f"
                          % (aid, mine, med, z))
    return 0


if __name__ == "__main__":
    sys.exit(main())
