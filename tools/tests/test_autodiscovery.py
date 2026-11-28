"""Offline tests for --encounters auto and --season auto.

These paths only ever run on tier launch, which is the worst possible
time to discover they are broken. Exercised here with no network.
"""
import sys
sys.path.insert(0, '.')
import blueprint_fetch as bf

lines = []
bf.log = lambda m="": lines.append(str(m))

# ---- encounter discovery -------------------------------------------
class FakeW(bf.WCL):
    def __init__(self, zones):
        self._zones = zones
        self.ZONE_OVERRIDES = dict(bf.WCL.ZONE_OVERRIDES)
    def list_zones(self):
        return self._zones

zones = [
    {"id": 99, "name": "The Venomous Abyss",
     "encounters": [{"id": 3410, "name": "C"}, {"id": 3411, "name": "D"}]},
    {"id": 98, "name": "The Tidebound Grotto",
     "encounters": [{"id": 3401, "name": "A"}, {"id": 3402, "name": "B"}]},
    {"id": 97, "name": "Complete Raid: Everything",
     "encounters": [{"id": 9999, "name": "agg"}]},
    {"id": 96, "name": "Old Tier",
     "encounters": [{"id": 3176, "name": "old"}]},
    {"id": 95, "name": "Empty", "encounters": []},
]

w = FakeW(zones)
ids, picked = w.discover_raid_encounters(max_zones=2)
assert ids == [3410, 3411, 3401, 3402], ids
assert [z["name"] for z in picked] == ["The Venomous Abyss",
                                       "The Tidebound Grotto"]
print("discovers newest zones, newest first            OK")

w2 = FakeW(zones)
ids2, picked2 = w2.discover_raid_encounters(max_zones=5)
assert 9999 not in ids2, "aggregate 'Complete Raid' zone must be skipped"
assert "Empty" not in [z["name"] for z in picked2], "empty zone must be skipped"
print("skips aggregates and empty zones                OK")

# grouping: two raids must not collapse under one heading
for z in picked:
    for e in z["encounters"]:
        w.ZONE_OVERRIDES.setdefault(int(e["id"]), z["name"])
assert w.ZONE_OVERRIDES[3410] == "The Venomous Abyss"
assert w.ZONE_OVERRIDES[3401] == "The Tidebound Grotto"
print("two raids grouped separately                    OK")

# a hand-written override must win over discovery
w3 = FakeW(zones)
w3.ZONE_OVERRIDES[3401] = "Hand Written"
w3.ZONE_OVERRIDES.setdefault(3401, "The Tidebound Grotto")
assert w3.ZONE_OVERRIDES[3401] == "Hand Written"
print("manual override beats auto-discovery            OK")

# ---- the LIVE zone list, 2026-09-01 --------------------------------
# Not invented. This is what worldData returned on the day the
# partition work landed, kept because the shape that breaks discovery
# is the shape Warcraft Logs actually ships, not the one a fixture
# author imagines. The bug it caught: the test-realm filter matched
# "(beta)" with brackets, and "Mythic+ Beta" has none - so raising
# --auto-zones would have built a season's reference from beta parses.
LIVE = [
    (510, "The Venomous Abyss Complete Raid", [3191]),
    (509, "Complete Raids (VS / DR / MQD)", [3175, 3198]),
    (57, "The Tidebound Grotto", []),
    (56, "Mythic+ Season 2 (PTR)", [62993, 62825, 111762, 62813]),
    (55, "Mythic+ Season 2", [12993, 12825, 61762, 12813, 112521]),
    (54, "The Venomous Abyss", [53470, 53445, 53455, 53497]),
    (53, "The Venomous Abyss", [3470, 3445, 3455, 3497, 3379]),
    (52, "Dummy Dome", [3591, 3590]),
    (51, "Sporefall (PTR)", [53159]),
    (50, "Sporefall", [3159]),
    (49, "Mythic+ Beta", [162526, 62811]),
    (48, "VS / DR / MQD (Beta)", [53176, 53177]),
    (47, "Mythic+ Season 1", [112526, 12811]),
    (46, "VS / DR / MQD", [3176, 3177, 3179, 3178]),
]
live_zones = [{"id": i, "name": n,
               "encounters": [{"id": e, "name": str(e)} for e in es]}
              for i, n, es in LIVE]

lw = FakeW(live_zones)
_, lp = lw.discover_raid_encounters(max_zones=6, quiet=True)
names = [z["name"] for z in lp]
for bad in ("Mythic+ Beta", "Mythic+ Season 2 (PTR)", "Sporefall (PTR)",
            "VS / DR / MQD (Beta)"):
    assert bad not in names, f"test-realm zone survived discovery: {bad}"
print("test-realm zones dropped, bracketed or not      OK")

for bad in ("The Venomous Abyss Complete Raid",
            "Complete Raids (VS / DR / MQD)", "Dummy Dome"):
    assert bad not in names, f"non-boss zone survived discovery: {bad}"
print("aggregate and dummy zones dropped               OK")

# Warcraft Logs keeps a same-named test mirror with ids offset by
# +50000. Only the ids say so, and the live copy must win.
_, lp3 = FakeW(live_zones).discover_raid_encounters(max_zones=3, quiet=True)
va = [z for z in lp3 if z["name"] == "The Venomous Abyss"]
assert len(va) == 1, "the zone appears twice"
assert va[0]["id"] == 53, f"picked the +50000 mirror: zone {va[0]['id']}"
print("same-named PTR mirror loses to the live zone    OK")

# An empty zone is a tier announced but not populated. It must not
# consume one of the max_zones slots.
assert "The Tidebound Grotto" not in names
print("announced-but-empty tier takes no slot          OK")


# ---- --zones: a season stated once, by zone ------------------------
# No value of --auto-zones selects Season 2. Today 3 reaches back into
# Sporefall, a Season 1 raid; once The Tidebound Grotto is populated, 2
# would pick it and the dungeons and silently drop The Venomous Abyss.
# Warcraft Logs does not say which season a raid belongs to, so this is
# stated rather than inferred.
zw = FakeW(live_zones)
ids_z, zl = zw.zones_by_id([53, 57, 55])   # not quiet: the warnings ARE the check
assert len(zl) == 2, [z["name"] for z in zl]
assert [z["id"] for z in zl] == [53, 55], [z["id"] for z in zl]
print("--zones expands to the named zones, in order    OK")

# Zone 57 is announced with no encounters. It must not silently vanish
# and it must not abort the build - "the raid I asked for contributed
# nothing" is something to read before four hours, not infer after.
assert any("57" in ln and "no encounters" in ln for ln in lines), \
    "empty zone was not reported"
print("an announced-but-empty zone is named, not hidden OK")

miss, _ = FakeW(live_zones).zones_by_id([999, 55])
assert len(miss) == 5, miss
assert any("999" in ln and "no such zone" in ln for ln in lines)
print("an unknown zone id is reported, not guessed     OK")

# The +50000 test mirror is a real zone id, so asking for it works.
# That is correct: --zones is explicit, and refusing an id the API
# returns would be the tool overruling a deliberate choice.
mir, _ = FakeW(live_zones).zones_by_id([54], quiet=True)
assert mir and all(i > 50000 for i in mir), mir
print("an explicit mirror id is honoured, not overruled OK")


# ---- season resolution ---------------------------------------------
class FakeRIO(bf.RIO):
    def __init__(self, payload):
        self._p = payload
    def get(self, path, **params):
        return self._p

r = FakeRIO({"seasons": [
    {"slug": "season-tww-4", "is_main_season": False},
    {"slug": "season-mid-2", "is_main_season": True,
     "dungeons": [{"name": "Altar of Fangs"}, {"name": "Murder Row"}]},
]})
assert r.current_season(11) == "season-mid-2"
print("picks the main season, not the first listed      OK")

r2 = FakeRIO({"seasons": [{"slug": "only-one"}]})
assert r2.current_season(11) == "only-one"
print("falls back to first season when none flagged     OK")

r3 = FakeRIO(None)
assert r3.current_season(11) is None
print("returns None on a failed fetch, does not crash   OK")

print("AUTODISCOVERY TESTS PASSED")


# ---- regression: the real WCL zone list, Midnight season 2 ----------
# Captured from a live --dry-run. The first version of discovery picked
# two PTR mirrors and missed the real raid entirely, so this is pinned.
real_zones = [
    {"id": 510, "name": "The Venomous Abyss Complete Raid",
     "encounters": [{"id": 3191, "name": "The Venomous Abyss"}]},
    {"id": 509, "name": "Complete Raids (VS / DR / MQD)",
     "encounters": [{"id": 3175, "name": "The Voidspire"},
                    {"id": 3198, "name": "March on Quel'Danas"}]},
    {"id": 57, "name": "The Tidebound Grotto", "encounters": []},
    {"id": 56, "name": "Mythic+ Season 2 (PTR)",
     "encounters": [{"id": 62993, "name": "Altar of Fangs"},
                    {"id": 62825, "name": "Den of Nalorakk"}]},
    {"id": 55, "name": "Mythic+ Season 2",
     "encounters": [{"id": 12993, "name": "Altar of Fangs"},
                    {"id": 12825, "name": "Den of Nalorakk"},
                    {"id": 61762, "name": "Kings' Rest"},
                    {"id": 12813, "name": "Murder Row"},
                    {"id": 112521, "name": "Ruby Life Pools"},
                    {"id": 61877, "name": "Temple of Sethraliss"},
                    {"id": 12859, "name": "The Blinding Vale"},
                    {"id": 12923, "name": "Voidscar Arena"}]},
    # unmarked PTR mirror: same name as zone 53, ids offset by +50000
    {"id": 54, "name": "The Venomous Abyss",
     "encounters": [{"id": 53470, "name": "Nek'zali"},
                    {"id": 53445, "name": "Entombed Sentinels"}]},
    {"id": 53, "name": "The Venomous Abyss",
     "encounters": [{"id": 3470, "name": "Nek'zali"},
                    {"id": 3445, "name": "Entombed Sentinels"},
                    {"id": 3379, "name": "Nymrissa Wavecaller"}]},
    {"id": 52, "name": "Dummy Dome",
     "encounters": [{"id": 3591, "name": "Sinister Single"},
                    {"id": 3594, "name": "Hazardous Healer"}]},
    {"id": 50, "name": "Sporefall",
     "encounters": [{"id": 3159, "name": "Rotmire"}]},
]

w9 = FakeW(real_zones)
ids9, picked9 = w9.discover_raid_encounters(max_zones=3)
names9 = [z["name"] for z in picked9]

assert "Mythic+ Season 2 (PTR)" not in names9, "PTR-marked zone must be skipped"
assert "The Venomous Abyss Complete Raid" not in names9, "aggregate must be skipped"
assert "The Tidebound Grotto" not in names9, "unpopulated zone must be skipped"
assert 53470 not in ids9, "unmarked PTR mirror (+50000 ids) leaked in"
assert 62993 not in ids9, "PTR dungeon ids leaked in"
assert 3470 in ids9 and 3379 in ids9, "real raid ids missing"
assert 12993 in ids9, "real dungeon ids missing"
# the mirror has 8 bosses, the live zone has 9 - we must get the live one
assert len([i for i in ids9 if i in (3470, 3445, 3379)]) == 3
print("real WCL list: mirrors rejected, live zones kept   OK")

# each zone name appears exactly once
assert len(names9) == len(set(names9)), f"duplicate zone names: {names9}"
print("no duplicate zone names in the result             OK")

assert "Dummy Dome" not in names9, "target-dummy zone must be skipped"
assert 3591 not in ids9 and 3594 not in ids9, "dummy encounter ids leaked in"
print("target-dummy zone rejected                        OK")

# with dummies gone, the 3rd slot falls through to last tier's raid -
# correct behaviour, but the reason --auto-zones matters
w10 = FakeW(real_zones)
ids10, picked10 = w10.discover_raid_encounters(max_zones=2)
assert [z["name"] for z in picked10] == ["Mythic+ Season 2", "The Venomous Abyss"]
assert 3159 not in ids10, "--auto-zones 2 should stop before last tier"
print("--auto-zones 2 stops at the current tier          OK")

print("REAL-WORLD DISCOVERY REGRESSION PASSED")
