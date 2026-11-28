"""Cast rates must reflect the whole fight, not the first page of it.

The events query asked for limit:300 and discarded nextPageTimestamp, so
a 23-minute Mythic+ run contributed 300 casts - and cpm divides by the
FULL run duration. The reference therefore claimed a Shadow Priest casts
Mind Blast 0.6 times a minute, and the addon dutifully reported the
player at "197.2 vs 0.6, more".

For a 4-minute raid boss one page usually IS the whole fight, which is
why this survived a whole season unnoticed.
"""
import sys
sys.path.insert(0, '.')
import blueprint_fetch as bf

# a 23-minute key: ~30 casts/min is normal, so ~700 events
DUR_MS = 1400 * 1000
FULL = [{"type": "cast", "abilityGameID": 8092,
         "timestamp": int(i * DUR_MS / 700)} for i in range(700)]

pages = []
class W:
    def __init__(self, events, page_size):
        self.events, self.page_size, self.calls = events, page_size, 0
    def gql(self, q, v):
        self.calls += 1
        start = v["start"]
        page = [e for e in self.events if e["timestamp"] >= start][:self.page_size]
        nxt = None
        if page and len(page) == self.page_size:
            nxt = page[-1]["timestamp"] + 1
        return {"data": {"reportData": {"report": {"events": {
            "data": page, "nextPageTimestamp": nxt}}}}}

w = W(FULL, 300)
got = bf.WCL.casts(w, "code", {"startTime": 0, "endTime": DUR_MS}, 1, quiet=True)
assert len(got) == 700, f"expected every cast, got {len(got)} (one page only?)"
assert w.calls > 1, "never followed nextPageTimestamp"
print(f"followed {w.calls} pages, {len(got)} casts               OK")

# and the rate that falls out must be sane
counts = {}
for e in got:
    counts[e["abilityGameID"]] = counts.get(e["abilityGameID"], 0) + 1
dur = DUR_MS / 1000.0
cpm = {k: round(v * 60.0 / dur, 2) for k, v in counts.items()}
total = sum(cpm.values())
assert 8 < total < 180, f"implausible rate {total}/min"
print(f"whole-fight rate is {total:.1f}/min                     OK")

# the truncated behaviour, for contrast: what shipped
trunc = FULL[:300]
c2 = {}
for e in trunc:
    c2[e["abilityGameID"]] = c2.get(e["abilityGameID"], 0) + 1
bad = sum(round(v * 60.0 / dur, 2) for v in c2.values())
assert bad < 15, "sanity: truncation should produce an absurdly low rate"
print(f"truncated would have reported {bad:.1f}/min             (the bug)")

# ---- begincast must not be counted -------------------------------
# WCL's Casts dataType returns `begincast` alongside `cast` for anything
# with a cast time. Counting both doubles every hard-cast ability and
# leaves instants alone, which reads as a caster pressing Chaos Bolt
# twice as often as they do rather than as a bug.
#
# Taken from a live Altar of Fangs parse: 691 and 348 are hard casts and
# arrive twice, 111400 is instant and arrives once.
EV = [
    {"timestamp": 1000, "type": "begincast", "abilityGameID": 691},
    {"timestamp": 3000, "type": "cast", "abilityGameID": 691},
    {"timestamp": 4000, "type": "cast", "abilityGameID": 111400},
    {"timestamp": 5000, "type": "begincast", "abilityGameID": 348},
    {"timestamp": 7000, "type": "cast", "abilityGameID": 348},
    {"timestamp": 8000, "abilityGameID": 17962},          # type absent
    {"timestamp": 9000, "type": "damage", "abilityGameID": 999},
]
kept = [e["abilityGameID"] for e in EV if bf.WCL.is_cast_event(e)]
assert kept == [691, 111400, 348, 17962], kept
print("begincast dropped, missing type kept              OK")

# ONE definition, shared by the build and the diagnostic. The build
# always filtered; the --encounter diagnostic did not, and printed an
# opener of 691 -> 691 -> 111400 -> 48018 -> 48018 that no part of the
# data ever contained. A diagnostic that disagrees with the product is
# the worst kind, because it is what you reach for when you already
# suspect something.
import inspect
srcs = inspect.getsource(bf.fetch_casts_for)
assert "is_cast_event" in srcs, "the build kept its own copy of the rule"
assert '"begincast"' not in srcs
print("build and diagnostic share one definition         OK")

# ---- first use: WHEN, not just how often --------------------------
# Cast rate says an ability was used four times a minute and cannot say
# whether the first landed at 8 seconds or at 41. For a cooldown that is
# the whole question, and the timestamps were being fetched and thrown
# away.
s = {"castSamples": 5, "durs": [300] * 5,
     "cpm": {"12345": [2.0] * 4},
     "firstAt": {"12345": [8.0, 9.0, 7.0, 41.0]}}
out = bf.consensus_rotation(s)
assert out["firstUse"]["12345"] == {"sec": 8.5, "samples": 4}, out["firstUse"]
print("median first use, outlier does not drag it         OK")

# MEAN would give 16.25 here - a claim that the field opens with this
# sixteen seconds in, which describes none of the four parses.
mean = sum([8.0, 9.0, 7.0, 41.0]) / 4
assert abs(mean - 16.25) < 0.01 and out["firstUse"]["12345"]["sec"] != mean
print("a mean would have reported 16.25s instead          OK")

# An ability a minority used has a first-use time, but "the field opens
# with this" would be a claim about two people dressed as a claim about
# the field.
s2 = {"castSamples": 10, "durs": [300] * 10,
      "cpm": {"777": [1.0, 1.0]},
      "firstAt": {"777": [3.0, 4.0]}}
assert "firstUse" not in bf.consensus_rotation(s2)
print("a minority ability makes no claim about the field  OK")

# Parses that never used it contribute nothing - neither zero nor the
# fight length, both of which would be inventions.
s3 = {"castSamples": 4, "durs": [300] * 4,
      "cpm": {"555": [1.0] * 4},
      "firstAt": {"555": [10.0, 20.0, 30.0, 40.0]}}
assert bf.consensus_rotation(s3)["firstUse"]["555"]["samples"] == 4
print("only parses that used it are counted               OK")

# ---- reference deaths ---------------------------------------------
# The addon knows the player's deaths and has never had anything to
# compare them against, so a death could only be reported as a fact
# about the reader. "11 of 15 reference parses also died here" makes it
# a fact about the fight.
s = {"castSamples": 3, "durs": [300] * 3, "cpm": {"1": [1.0] * 3},
     "deathAcc": {"parses": 15, "died": 11, "by": {"999": 8, "888": 3}}}
d = bf.consensus_rotation(s)["deaths"]
assert d == {"parses": 15, "died": 11,
             "byAbility": {"999": 8, "888": 3}}, d
print("deaths counted with their denominator             OK")

# A clean field is the finding, not a null result: it is what makes a
# player's death worth looking at.
s2 = {"castSamples": 3, "durs": [300] * 3, "cpm": {"1": [1.0] * 3},
      "deathAcc": {"parses": 15, "died": 0, "by": {}}}
assert bf.consensus_rotation(s2)["deaths"] == {"parses": 15, "died": 0}
print("0 of 15 is emitted, not omitted                   OK")

# A parse whose death table could not be read is NOT a survivor. Only
# parses with a known answer enter the denominator - the same mismatch
# that made tank self-healing wrong, arriving in a third place.
acc = {}
bf.merge_rotation(acc, ["1"], {"1": 1.0}, {}, 300, deaths={"died": 1,
                                                           "byAbility": {}})
bf.merge_rotation(acc, ["1"], {"1": 1.0}, {}, 300, deaths=None)
assert acc["deathAcc"]["parses"] == 1, acc["deathAcc"]
print("an unreadable parse is not counted as a survivor  OK")

# ---- phase boundaries ---------------------------------------------
# Warcraft Logs defines the phase LIST per encounter, not per fight, and
# a fight's phaseTransitions reference those ids - so phase 2 means the
# same thing in every parse of the same boss. That is what makes a
# median across parses meaningful rather than an average of different
# things, and it is why this could be built without a probe.
s = {"castSamples": 5, "durs": [300] * 5, "cpm": {"1": [1.0] * 5},
     "phaseAt": {"1": [0.0] * 5,
                 "2": [95.0, 101.0, 98.0, 180.0, 99.0],
                 "3": [250.0, 260.0]}}
ph = bf.consensus_rotation(s)["phases"]
assert ph["2"] == {"sec": 99.0, "samples": 5}, ph["2"]
print("median boundary, slow parse does not drag it      OK")

# A boundary measured from the two parses that reached phase 3 is not
# "when phase 3 starts" - it is when it started for the two fastest.
assert "3" not in ph, ph
print("a phase most of the field never saw is dropped    OK")

# Re-entered phases keep their FIRST entry, which is what a reader means
# by "phase 2 starts at".
acc = {}
bf.merge_rotation(acc, ["1"], {"1": 1.0}, {}, 300, phases={"2": 95.0})
bf.merge_rotation(acc, ["1"], {"1": 1.0}, {}, 300, phases={"2": 97.0})
assert acc["phaseAt"]["2"] == [95.0, 97.0], acc["phaseAt"]
print("one boundary per parse per phase                  OK")

print("CAST RATE TESTS PASSED")
