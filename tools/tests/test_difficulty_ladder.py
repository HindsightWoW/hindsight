# Offline test of the ladder: a fake WCL where mythic is thin and heroic
# is healthy, which is exactly week 1 of a tier.
import sys
sys.path.insert(0, '.')
import blueprint_fetch as bf

class FakeW:
    DIFF = bf.WCL.DIFF
    DIFF_NAME = bf.WCL.DIFF_NAME
    last_encounter_name = "New Boss"
    def __init__(self, avail):
        self.avail = avail      # {difficulty: n_entries}
        self.calls = []
    def spec_top_variants(self, enc, cn, sn, n=3, metric="dps", difficulty=None):
        self.calls.append(difficulty)
        k = self.avail.get(difficulty, 0)
        ents = [{"name": f"p{i}", "report": {"code": "abc", "fightID": 1},
                 "combatantInfo": {}} for i in range(min(k, n))]
        return ents, cn, sn

def fake_aggregate(specs, cn, sn, e):
    key = f"{cn}:{sn}"
    d = specs.setdefault(key, {"samples": 0, "nodes": {}, "class": cn, "spec": sn})
    d["samples"] += 1
bf.aggregate_wcl_entry = fake_aggregate
bf.metric_for = lambda c, s, m: "dps"
bf.time.sleep = lambda *_: None

combos = [("Warlock", "Affliction")]

# CASE 1: week 1 - one mythic parse, plenty of heroic
w = FakeW({5: 1, 4: 8, 3: 20})
out = bf.build_reference_wcl(w, 3401, combos, per_spec=3, difficulty=5,
                             fallback=True, min_parses=2)
p = out["Warlock:Affliction"]
assert p["difficulty"] == "heroic", p.get("difficulty")
assert p["samples"] == 3, p["samples"]
assert w.calls[:2] == [5, 4], w.calls
print("thin mythic -> falls back to heroic          OK")

# CASE 2: mature tier - mythic is healthy, must NOT fall back
w2 = FakeW({5: 9, 4: 30})
out2 = bf.build_reference_wcl(w2, 3401, combos, per_spec=3, difficulty=5,
                              fallback=True, min_parses=2)
assert out2["Warlock:Affliction"]["difficulty"] == "mythic"
assert w2.calls == [5], w2.calls
print("healthy mythic -> stays on mythic            OK")

# CASE 3: --no-fallback honours the request even when thin
w3 = FakeW({5: 1, 4: 30})
out3 = bf.build_reference_wcl(w3, 3401, combos, per_spec=3, difficulty=5,
                              fallback=False, min_parses=2)
assert w3.calls == [5], w3.calls
assert out3["Warlock:Affliction"]["difficulty"] == "mythic"
assert out3["Warlock:Affliction"]["samples"] == 1
print("--no-fallback respected                      OK")

# CASE 4: nothing anywhere -> spec omitted, not fabricated
w4 = FakeW({})
out4 = bf.build_reference_wcl(w4, 3401, combos, per_spec=3, difficulty=5,
                              fallback=True, min_parses=2)
assert "Warlock:Affliction" not in out4
print("no data anywhere -> spec omitted             OK")

# CASE 5: difficulty survives consensus()
specs = {"Warlock:Affliction": {
    "samples": 3, "runs": 3, "class": "Warlock", "spec": "Affliction",
    "role": "dps", "nodes": {"111": 3}, "loadouts": {}, "hero": {},
    "enchants": {}, "gems": {}, "items": {}, "casts": [], "cpm": {},
    "difficulty": "heroic"}}
c = bf.consensus(specs, min_samples=2)
assert c["Warlock:Affliction"]["difficulty"] == "heroic"
print("difficulty survives consensus()              OK")

print("DIFFICULTY LADDER TESTS PASSED")
