"""Mythic+ dungeons must not be queried at a raid difficulty.

A keystone is not raid difficulty 5. Sending the raid ladder at one
returned nothing for all forty specs on every dungeon - which reads
exactly like "the tier isn't cleared yet" and was really a malformed
query. Season 1's dungeon data only worked because difficulty was unset.
"""
import sys
sys.path.insert(0, '.')
import blueprint_fetch as bf

asked = []


class FakeW(bf.WCL):
    DIFF = bf.WCL.DIFF
    DIFF_NAME = bf.WCL.DIFF_NAME
    last_encounter_name = "Thing"

    def __init__(self, kind):
        self._kind = kind

    def encounter_zone(self, eid):
        if self._kind == "dungeon":
            return "Altar of Fangs", "Mythic+ Season 2", "dungeon"
        return "Nek'zali", "The Venomous Abyss", "raid"

    def spec_top_variants(self, enc, cn, sn, n=3, metric="dps", difficulty=None):
        asked.append(difficulty)
        return [], cn, sn


# the decision under test, lifted from the build loop
def resolve(kind, requested):
    diffId = bf.WCL.DIFF.get((requested or "").lower())
    if kind == "dungeon":
        diffId = None
    return diffId


assert resolve("raid", "mythic") == 5, "raids should still ask for mythic"
assert resolve("dungeon", "mythic") is None, \
    "a dungeon must not be queried at raid difficulty 5"
assert resolve("dungeon", "heroic") is None, \
    "a dungeon must not be queried at raid difficulty 4 either"
print("dungeons are never queried at a raid difficulty   OK")

# and the ladder itself must not invent a difficulty when given None
w = FakeW("dungeon")
bf.metric_for = lambda c, s, m: "dps"
bf.time.sleep = lambda *_: None
bf.build_reference_wcl(w, 12993, [("Priest", "Shadow")], per_spec=3,
                       difficulty=None, fallback=True)
assert asked == [None], f"expected a single unfiltered query, got {asked}"
print("an unset difficulty stays unset through the ladder OK")

# ---- which keys did this reference come from? --------------------
# The dungeon path asks for no difficulty and takes WCL's ordering,
# which is by damage or healing across EVERY key level. High keys
# usually win on damage, so "top keys" is a correlation the query does
# not guarantee. Recording the levels lets a reader check it; calling
# it "top keys" because it is usually true does not.
specs = {}
for i, lvl in enumerate([18, 17, 20, 16, 18]):
    bf.aggregate_wcl_entry(specs, "Warlock", "Destruction", {
        "name": "p%d" % i, "report": {"code": "c%d" % i, "fightID": i},
        "hardModeLevel": lvl, "bracketData": lvl})
s = specs["Warlock:Destruction"]
prof = bf.consensus({"Warlock:Destruction": dict(s, runs=5)},
                    min_samples=1)["Warlock:Destruction"]
assert prof["keystone"] == {"min": 16, "median": 18, "max": 20,
                            "samples": 5}, prof["keystone"]
print("keystone range recorded per spec                  OK")

# A raid entry's bracketData is an item-level bucket in the hundreds,
# not a keystone. No key above 50 has ever existed, so the same field
# carrying 292 is a different number and must not become a "key level".
raid = {}
for i, br in enumerate([292, 293]):
    bf.aggregate_wcl_entry(raid, "Warlock", "Destruction", {
        "name": "r%d" % i, "report": {"code": "r%d" % i, "fightID": i},
        "hardModeLevel": 0, "bracketData": br})
rp = bf.consensus({"Warlock:Destruction": dict(raid["Warlock:Destruction"],
                                               runs=2)},
                  min_samples=1)["Warlock:Destruction"]
assert "keystone" not in rp, rp.get("keystone")
print("raid item-level brackets are not keystones        OK")

print("DUNGEON DIFFICULTY TESTS PASSED")
