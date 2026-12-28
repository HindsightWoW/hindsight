#!/usr/bin/env python3
"""Rule 1: keep what most of the field uses, however rarely.

The reference kept an ability only if its median rate was at least 0.5
casts a minute. 55 holdout logs (validate_logs.py, Ula'tek, all 40
specs) showed every spec missing 4 to 13 real presses - Rewind, Time
Dilation, Tip the Scales, Deep Breath - because a two-a-fight cooldown
is under 0.5 a minute. A coach that cannot see Rewind cannot say "you
used it once where the field uses it twice".

Pinned:
  kept     used by at least half the cast logs, at any rate
  out      a one-off a few players used (Naturalize, a potion)
  kept     anything the old rule kept (median >= 0.5), unchanged
  never    fewer than PRESENCE_MIN_USERS users, whatever the share -
           a spread needs people to be spread across
  same     in hero buckets as in the spec-wide reference
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-58s got %-14r%s" % ("ok" if ok else "FAIL", name, got,
                                         "" if ok else "  want %r" % (want,)))


REWIND, NATURALIZE, EMERALD, RARE_BIG, TINY_FIELD = 363534, 360823, 355913, 999002, 999003
HALF, UNDER_HALF = 999004, 999005


def spec(cpm, cast_samples):
    return {"cpm": cpm, "castSamples": cast_samples, "durs": [420] * cast_samples}


s = spec({
    REWIND: [0.3] * 14,            # 14 of 20 use it, twice a fight
    NATURALIZE: [0.1] * 3,         # 3 of 20, once
    EMERALD: [10.0 + i * 0.1 for i in range(20)],
    RARE_BIG: [0.8, 0.9],          # 2 players, often - the old rule kept it
    HALF: [0.8] * 10,              # 10 of 20, often
    UNDER_HALF: [0.8] * 9,         # 9 of 20, often
}, 20)
out = bf.consensus_rotation(s, _hero_pass=True)
cpm = out.get("cpm") or {}

print("the presence rule")
check("a cooldown most of the field uses is kept", str(REWIND) in cpm, True)
check("at its real median rate", cpm.get(str(REWIND)), 0.3)
check("with a spread, since 14 people used it",
      (out.get("cpmDist") or {}).get(str(REWIND), [None] * 7)[6], 14)
check("a one-off a few players used stays out", str(NATURALIZE) in cpm, False)
check("a core ability is unchanged", str(EMERALD) in cpm, True)
# REWRITTEN (owner, Dec 28): was "what the old rule kept is still kept" (True).
# A rate row needs at least half the bucket's cast logs to cast the spell: one
# top player in 20 set Protection Paladin's range for Hammer of the Righteous
check("2 of 20, however often: no row (under half the field)", str(RARE_BIG) in cpm, False)
check("10 of 20, often: kept (half the field)", str(HALF) in cpm, True)
check("9 of 20, often: no row", str(UNDER_HALF) in cpm, False)
check("the share a row needs", getattr(bf, "CPM_MIN_SHARE", None), 0.5)

print("a share of a tiny field is not a field")
tiny = bf.consensus_rotation(spec({TINY_FIELD: [0.2] * 3}, 4), _hero_pass=True)
check("3 of 4 users is under the minimum", str(TINY_FIELD) in (tiny.get("cpm") or {}), False)

print("the constants are named, not buried")
check("share", getattr(bf, "PRESENCE_SHARE", None), 0.5)
check("minimum users", getattr(bf, "PRESENCE_MIN_USERS", None), 5)

print("PRESENCE TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
