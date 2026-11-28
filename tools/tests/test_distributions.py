#!/usr/bin/env python3
"""The emitted distribution describes the sample it came from.

Roadmap Phase 2. `consensus_rotation` used to collapse each ability's
per-parse rates to a median and discard the rest. It now also emits
[p10, p25, p50, p75, p90, mad, n], which is what lets a finding say
"below 90% of the reference field" rather than "38% away from a number
we produced by averaging a population that does not agree".

The numbers below are checkable by hand on purpose. A statistics change
nobody can verify by eye is exactly the kind of thing that ships wrong
and stays wrong, because every output looks plausible.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import blueprint_fetch as bf

failed = 0


def check(label, got, want, tol=0.0):
    global failed
    ok = (abs(got - want) <= tol) if isinstance(want, float) else (got == want)
    if not ok:
        failed += 1
        print("  FAIL %s: got %r, wanted %r" % (label, got, want))
    else:
        print("  ok   %-46s %s" % (label, got))


def dist_for(rates, aid="100"):
    """Run the real emitter over one ability's rates."""
    acc = {"cpm": {aid: list(rates)}, "castSamples": len(rates)}
    out = bf.consensus_rotation(acc)
    return (out.get("cpmDist") or {}).get(aid)


print("a known sample produces the percentiles you would compute by hand")
# 1..9, evenly spaced. Median 5. p25 = 3, p75 = 7, p10 = 1.8, p90 = 8.2.
d = dist_for([1, 2, 3, 4, 5, 6, 7, 8, 9])
check("p10", d[0], 1.8, 0.01)
check("p25", d[1], 3.0, 0.01)
check("p50", d[2], 5.0, 0.01)
check("p75", d[3], 7.0, 0.01)
check("p90", d[4], 8.2, 0.01)
# Deviations from the median are 0,1,1,2,2,3,3,4,4 -> median 2.
check("mad", d[5], 2.0, 0.01)
check("n", d[6], 9)

print("the percentiles are ordered, always")
for sample in ([1, 1, 1, 1, 1, 9], [5, 5, 5, 5, 5], [1, 2, 2, 3, 90]):
    d = dist_for(sample)
    if d:
        ordered = d[0] <= d[1] <= d[2] <= d[3] <= d[4]
        check("ordered for %s" % (sample,), ordered, True)

print("an outlier moves the median far less than the mean")
# The point of median and MAD over mean and standard deviation. One
# freak parse must not redefine what the field does.
clean = dist_for([4, 5, 5, 5, 6, 5, 5])
spiked = dist_for([4, 5, 5, 5, 6, 5, 60])
check("median barely moves", abs(spiked[2] - clean[2]) <= 0.5, True)
mean_clean = sum([4, 5, 5, 5, 6, 5, 5]) / 7.0
mean_spiked = sum([4, 5, 5, 5, 6, 5, 60]) / 7.0
check("the mean would have moved a lot", mean_spiked - mean_clean > 7, True)

print("thin samples get no distribution at all")
# Below five observations, p10 and p90 are just the min and max wearing
# a statistical hat. Emitting them would invite a confident comparison
# against two data points.
check("four rates", dist_for([5, 5, 5, 5]), None)
check("one rate", dist_for([5]), None)
check("five rates", dist_for([5, 5, 5, 5, 5]) is not None, True)

print("the median matches the one already emitted")
# cpm and cpmDist[2] describe the same thing. If they can disagree, one
# of them is lying and there is no way for a reader to tell which.
acc = {"cpm": {"100": [2.0, 4.0, 6.0, 8.0, 10.0, 12.0]}, "castSamples": 6}
out = bf.consensus_rotation(acc)
check("cpm median equals p50",
      abs(out["cpm"]["100"] - out["cpmDist"]["100"][2]) < 0.001, True)

print("abilities below the reporting floor carry no distribution")
# consensus drops rates under 0.5/min from `cpm` as one-off utility
# casts. A distribution for something absent from cpm would describe an
# ability the rest of the file says nothing about.
#
# UPDATED 2026-09-27 (rule 1, test_presence.py). dist_for() sets
# castSamples to the number of rates, so this fixture used to be an
# ability EVERY cast log used - which rule 1 now keeps, in cpm AND with a
# distribution. The invariant this block exists for is unchanged: no
# distribution for an ability absent from cpm. Checked on the case it
# means - a rare ability 6 of 20 logs used - and directly, as membership.
acc = {"cpm": {"100": [0.1, 0.1, 0.2, 0.1, 0.2, 0.1]}, "castSamples": 20}
out = bf.consensus_rotation(acc)
check("sub-floor ability used by few", (out.get("cpmDist") or {}).get("100"), None)
check("and absent from cpm too", "100" in (out.get("cpm") or {}), False)
acc = {"cpm": {"100": [0.1, 0.1, 0.2, 0.1, 0.2, 0.1]}, "castSamples": 6}
out = bf.consensus_rotation(acc)
check("used by the whole field: in cpm and in cpmDist together",
      ("100" in (out.get("cpm") or {}), "100" in (out.get("cpmDist") or {})),
      (True, True))
check("every distribution belongs to an ability in cpm",
      set(out.get("cpmDist") or {}) <= set(out.get("cpm") or {}), True)

print("%s test_distributions (%d failures)"
      % ("PASSED" if failed == 0 else "FAILED", failed))
sys.exit(1 if failed else 0)
