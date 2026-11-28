"""Derived-cast marks: the data MARKS spawned procs, it does not drop them.

Warcraft Logs counts anything emitting SPELL_CAST_SUCCESS as a cast, so
a Vengeance DH reference reads 145 casts/min with 52.8 of them Soul
Fragment, and DH Devourer logs about 185/min. The obvious fix - filter
them out of the emitted data - is the one that must not be made.

NS.ReferenceCasts builds its exclusion set by iterating prof.cpm and
applies that set to BOTH sides. An id absent from cpm never enters
`excluded`, so the player's own recorded casts of it survive with no
reference counterpart: "42.0 vs 0.0, extra". Rotation.lua records that
as worse than not filtering at all.

So the id stays and the evidence is added beside it.
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

failed = 0


def check(label, got, want):
    global failed
    ok = got == want
    if not ok:
        failed += 1
    print("  %-4s %-52s got %-16s want %s"
          % ("ok" if ok else "FAIL", label, str(got)[:16], str(want)[:16]))


def acc(rates_by_id, durs=(300,)):
    """A rotation accumulator holding per-parse rates, as merge_rotation
    leaves it."""
    return {"cpm": {str(k): list(v) for k, v in rates_by_id.items()},
            "durs": list(durs), "castSamples": 1}


print("a spawned proc is marked")
out = bf.consensus_rotation(acc({204255: [52.8] * 15, 203782: [11.2] * 15}))
check("marked", out["derived"].get("204255"), {"above": 15, "of": 15})
check("unanimous", out["derived"]["204255"]["above"], 15)

print("and it is still in cpm")
# THE POINT. Removing it here removes it from the exclusion set the
# addon builds by iterating cpm, and that set is what keeps the
# comparison symmetric.
check("id survives", "204255" in out["cpm"], True)
check("at its real rate", out["cpm"]["204255"], 52.8)

print("a real ability is not marked")
check("no mark", "203782" in out.get("derived", {}), False)
check("still in cpm", out["cpm"]["203782"], 11.2)

print("the threshold is a rate, not a name")
# Nothing here knows what a Soul Fragment is. An ability that crosses
# the ceiling is marked whatever it is called, and one that does not
# is not - which is why this needs no curated list to maintain.
out = bf.consensus_rotation(acc({1: [20.0] * 5, 2: [20.1] * 5}))
check("at the ceiling is not above it", "1" in out.get("derived", {}), False)
check("just over is", out["derived"]["2"], {"above": 5, "of": 5})

print("a split cohort reports the split")
# Evidence over verdicts: 3 of 15 is a different statement from 15 of
# 15, and a flag would have collapsed them into the same one.
out = bf.consensus_rotation(acc({99: [60.0] * 3 + [2.0] * 12}))
check("counted honestly", out["derived"]["99"], {"above": 3, "of": 15})

print("the denominator is parses that recorded the ability")
# Not castSamples. An ability absent from a parse says nothing either
# way, and widening the denominator would report 2 of 10 for something
# unanimous whenever it appeared.
a = acc({7: [40.0, 40.0]})
a["castSamples"] = 10
out = bf.consensus_rotation(a)
check("2 of 2, not 2 of 10", out["derived"]["7"], {"above": 2, "of": 2})

print("nothing above the ceiling emits no field")
out = bf.consensus_rotation(acc({5: [3.0] * 8}))
check("field absent, not empty", "derived" in out, False)

print("hero buckets carry their own marks")
# Same function runs per bucket, so a proc that only one hero tree
# produces is marked in that bucket and not in the other.
s = {"cpm": {"204255": [52.8] * 6}, "durs": [300], "castSamples": 6,
     "heroClusters": [[900], [910]],
     "heroAcc": {0: acc({204255: [52.8] * 6}),
                 1: acc({203782: [9.0] * 6})}}
out = bf.consensus_rotation(s)
buckets = out.get("heroes") or []
if len(buckets) != 2:
    print("  FAIL expected two buckets, got %d" % len(buckets))
    failed += 1
else:
    check("bucket 0 marked", buckets[0]["derived"], {"204255": {"above": 6,
                                                                "of": 6}})
    check("bucket 1 clean", "derived" in buckets[1], False)

print("the threshold ships with the data")
# The counts are only interpretable against it. A threshold the reader
# cannot see turns a measurement back into a verdict.
text = bf.emit_lua({"__multi": {1: {"__name": "B", "__zone": "Z",
                                    "__kind": "raid"}}})
check("emitted", "derivedThreshold = 20" in text, True)

print("it survives consensus() into the profile")
# consensus() rebuilds field by field; this is where computed fields go
# missing.
spec = {"spec": "Vengeance", "class": "Demon Hunter", "role": "dps",
        "samples": 15, "runs": 15, "seen": set(),
        "nodes": {"112112": 15}, "loadouts": {}, "hero": {},
        "enchants": {}, "gems": {}, "items": {},
        "cpm": {"204255": [52.8] * 15}, "durs": [300] * 15,
        "castSamples": 15}
prof = bf.consensus({"Demon Hunter:Vengeance": spec},
                    min_samples=1).get("Demon Hunter:Vengeance") or {}
check("reached the profile", prof.get("derived"),
      {"204255": {"above": 15, "of": 15}})
check("and cpm kept the id", "204255" in (prof.get("cpm") or {}), True)

print("DERIVED CAST TESTS "
      + ("PASSED" if failed == 0 else "%d FAILED" % failed))
raise SystemExit(1 if failed else 0)
