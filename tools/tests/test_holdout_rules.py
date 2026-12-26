#!/usr/bin/env python3
"""evaluate_holdout.py must measure the rules players actually get.

It rebuilds the reference and re-applies the addon's scoring in Python,
so it drifts unless told. Before 2026-09-27 it kept every ability with
five users at any rate - a broader reference than the shipped one, which
had a 0.5/min floor - and it knew nothing of rules 1-3.

--rules old   the reference and scoring players had before rules 1-3:
              the 0.5/min floor, per-minute z for everything
--rules new   rule 1 (keep what most of the field uses), rule 2 (a
              few-times-a-fight ability is judged in uses with a one-use
              tolerance, scaled to that player's fight), rule 3
              (situational abilities are never flagged)

Same cache and seed under both is a clean before/after on the same
held-out players, measured offline before any API budget is spent.
"""
import os
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE))
import evaluate_holdout as eh      # noqa: E402

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-58s got %-16r%s" % ("ok" if ok else "FAIL", name, got,
                                         "" if ok else "  want %r" % (want,)))


def rows(aid, rates, total, dur=420):
    out = [{"cpm": {aid: r, "1": 10.0}, "dur": dur} for r in rates]
    out += [{"cpm": {"1": 10.0}, "dur": dur} for _ in range(total - len(rates))]
    return out


print("rule 1 in the reference")
train = rows("363534", [0.3] * 14, 20)
check("old: a 0.3/min cooldown is below the floor",
      "363534" in eh.build_reference(train, rules="old"), False)
check("new: 14 of 20 used it, so it is kept",
      "363534" in eh.build_reference(train, rules="new"), True)
few = rows("360823", [0.1] * 6, 20)
check("new: 6 of 20 is not most of the field",
      "360823" in eh.build_reference(few, rules="new"), False)

print("rule 2 in scoring")
ref = {"363534": {"p10": 0.2, "p50": 0.3, "p90": 0.4, "mad": 0.05, "n": 14}}
one = {"cpm": {"363534": 1 / 7.0}, "dur": 420}         # 1 use in 7 minutes
flagged, _thr, _z = eh.findings_for(one, ref, rules="new")
check("one use where the field uses 1.4-2.8 is within tolerance", flagged, [])
tight = {"99": {"p10": 0.45, "p50": 0.5, "p90": 0.55, "mad": 0.02, "n": 20}}
two = {"cpm": {"99": 2 / 7.0}, "dur": 420}              # 2 uses, field 3.2-3.9
flagged, _thr, _z = eh.findings_for(two, tight, rules="new")
check("two uses where the field uses 3.2-3.9 is flagged", [f[0] for f in flagged], ["99"])
short = {"cpm": {"99": 1 / 3.0}, "dur": 180}            # a 3-minute wipe, 1 use
flagged, _thr, _z = eh.findings_for(short, tight, rules="new")
check("a 3-minute wipe is held to its own length", flagged, [])

print("rule 3 in scoring")
cs = {"2139": {"p10": 0.5, "p50": 0.7, "p90": 0.9, "mad": 0.1, "n": 18}}
row = {"cpm": {"2139": 0.1}, "dur": 420}
check("old: a Counterspell gap is flagged",
      [f[0] for f in eh.findings_for(row, cs, rules="old")[0]], ["2139"])
check("new: never", eh.findings_for(row, cs, rules="new")[0], [])

print("the situational list matches the addon's")
addon = None
for cand in (os.environ.get("HINDSIGHT_DIR"), HERE.parent / "Hindsight",
             HERE.parent.parent / "Hindsight"):
    if cand and (Path(cand) / "Rotation.lua").exists():
        addon = Path(cand) / "Rotation.lua"
        break
if addon is None:
    check("Rotation.lua located (set HINDSIGHT_DIR)", False, True)
else:
    src = addon.read_text(encoding="utf-8")
    # UPDATED task 16: NS.SITUATIONAL's entries moved to GameLists.lua (the
    # addon's one data file); Rotation.lua reads them from there. Same check.
    check("Rotation.lua reads NS.SITUATIONAL from GameLists.lua",
          "NS.SITUATIONAL = NS.GameLists.situational" in src, True)
    import gamelists               # noqa: E402
    lua_ids = {int(x) for x in gamelists.load(addon.parent)["situational"]}
    check("same ids as NS.SITUATIONAL in GameLists.lua",
          sorted(lua_ids ^ set(eh.SITUATIONAL)), [])
    for name, val in (("PER_FIGHT_MAX", eh.PER_FIGHT_MAX),
                      ("PER_FIGHT_FLOOR", eh.PER_FIGHT_FLOOR)):
        m = re.search(r"NS\.%s\s*=\s*([\d.]+)" % name, src)
        check("%s matches the addon" % name,
              float(m.group(1)) if m else None, float(val))

print("the engine fingerprint sees the new rules")
import evallog                     # noqa: E402
for c in ("PRESENCE_SHARE", "PER_FIGHT_MAX", "RATE_FLOOR", "PER_FIGHT_FLOOR"):
    check("%s is part of the fingerprint" % c, c in evallog.ENGINE_CONSTANTS, True)

print("diagnosing what rules 1-3 add")
# First real before/after (2026-09-27): old 0.28 per player, new 0.42.
# The tool must say WHICH kind of finding grew, and let the per-fight
# rule be tried with the addon's own multiple-testing protection.
def pad(ref, k=20):
    """A realistic reference: 15-25 abilities decide the z threshold."""
    out = dict(ref)
    for i in range(k - len(ref)):
        out[str(900000 + i)] = {"p10": 1.0, "p50": 1.2, "p90": 1.4, "mad": 0.1, "n": 20}
    return out


two_new = eh.findings_for(two, tight, rules="new")[0]
check("a finding says it is per-fight", two_new and two_new[0][3], "fight")
rate_ref = {"5": {"p10": 9.0, "p50": 10.0, "p90": 11.0, "mad": 0.5, "n": 20}}
far = {"cpm": {"5": 4.0}, "dur": 420}
check("a finding says it is per-minute",
      eh.findings_for(far, rate_ref, rules="new")[0][0][3], "rate")
# --fight-rule z: a whole-use floor under the same robust z the addon
# applies per minute. Two uses where the field uses 3.2-3.9 is a gap of
# 1.5 uses from the median - under any threshold the addon uses.
check("fight-rule z: a one-and-a-half-use gap is not a finding",
      eh.findings_for(two, pad(tight), rules="new", fight_rule="z")[0], [])
check("fight-rule tolerance: the same gap is one",
      [f[0] for f in eh.findings_for(two, pad(tight), rules="new",
                                     fight_rule="tolerance")[0]], ["99"])
check("the default is z, what the addon does",
      eh.findings_for(two, pad(tight), rules="new")[0], [])
check("fight-rule z still flags a gap of five uses (1 where the field uses 6)",
      [f[0] for f in eh.findings_for(
          {"cpm": {"99": 1 / 40.0}, "dur": 2400},
          pad({"99": {"p10": 0.1, "p50": 0.15, "p90": 0.2, "mad": 0.02, "n": 20}}),
          rules="new", fight_rule="z")[0]], ["99"])

print("players with no findings counts players")
# It used to subtract distinct spec-encounters with any flagged player,
# so two flagged players in one spec-encounter counted as one and the
# recorded "89% clean" was overstated.
import json, tempfile, io, contextlib   # noqa: E401,E402
# Deterministic: every held-out player is flagged, so the right answer is
# "0 of 6". The old count said 5 (six players, one spec-encounter).
rows20 = [{"cpm": {"1": 10.0}, "dur": 420} for _ in range(20)]
real_ff, real_br = eh.findings_for, eh.build_reference
eh.findings_for = lambda row, ref, ctx=None, rules="new", fight_rule="tolerance": (
    [("x", 0, 0, "rate", "below")], 1.0, [])
eh.build_reference = lambda train, rules="new": {"x": {}}
try:
    with tempfile.TemporaryDirectory() as tmp:
        cache = Path(tmp) / "c.json"
        cache.write_text(json.dumps({"__acc_1": {"S:X": {"parses": rows20}}}),
                         encoding="utf-8")
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            eh.main([str(cache), "--hold", "6", "--min-train", "5", "--rules", "old"])
        txt = buf.getvalue()
finally:
    eh.findings_for, eh.build_reference = real_ff, real_br
m = re.search(r"players with no findings\s+(\d+) of (\d+)", txt)
check("six flagged players leave 0 of 6 clean, not 5",
      (int(m.group(1)), int(m.group(2))) if m else None, (0, 6))
check("the run states which rules it measured", "rules            old" in txt, True)

print("HOLDOUT RULES TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
