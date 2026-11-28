"""E1 and E2's arithmetic on made-up logs (no network)."""
import contextlib, io, random, sys
sys.path.insert(0, '.')
import offline_experiments as ox

random.seed(7)
# 12 logs: after 1, players press 2 (a real habit); 3 and 4 are filler
# pressed everywhere; after 5 the next press is a coin toss.
seqs = []
for i in range(12):
    s = []
    for _ in range(10):
        s += [1, 2, 3, 4, 3, 4, 5, random.choice([3, 4])]
    seqs.append(s)
rows = {r["a"]: r for r in ox.e1_rows(seqs)}
assert rows[1]["b"] == 2 and rows[1]["k"] == 12 and rows[1]["pass"], rows[1]
assert rows[5]["agree"] < 0.70 and not rows[5]["pass"], rows[5]
print("a shared habit passes; a coin toss does not                OK")

# common-filler trap: B is simply what everyone presses most
seqs2 = [[1, 3] * 10 + [3, 3, 3, 3] * 20 for _ in range(12)]
r2 = {r["a"]: r for r in ox.e1_rows(seqs2)}
assert r2[1]["agree"] == 1.0 and not r2[1]["pass"], r2[1]
print("a next press that is just the most common press fails base   OK")

# too few logs
assert ox.e1_rows(seqs[:9]) == []
print("under 10 logs: no rows                                       OK")

# a split cohort: half the logs disagree -> fails agreement; and there
# is no "held out" figure any more (ruling 007: it was agreement again)
seqs3 = [[1, 2] * 10 if i % 2 else [1, 6] * 10 for i in range(12)]
r3 = {r["a"]: r for r in ox.e1_rows(seqs3)}
assert r3[1]["agree"] < 0.70 and not r3[1]["pass"], r3[1]
assert "holdout" not in r3[1], r3[1]
print("a split cohort fails agreement; no held-out figure          OK")

# E2: DPS falls with gaps exactly as damage per active second predicts
logs = []
for g in [2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22]:
    dur = 300.0
    dead = g * dur / 60.0
    dpas = 100000.0
    logs.append({"dps": dpas * (dur - dead) / dur, "dur": dur, "deadSeconds": dead,
                 "gapPerMin": g, "idShare": 0.9})
e = ox.e2_stats(logs)
assert e["pass"] and abs(e["slope"] - e["predicted"]) / abs(e["predicted"]) < 0.05, e
print("E2 passes when DPS falls at the predicted rate               OK")
for l in logs:
    l["dps"] = 90000.0
e = ox.e2_stats(logs)
assert not e["slopePass"] and not e["pass"], e
print("and fails when gaps do not move DPS                          OK")
logs[0]["idShare"] = None
for l in logs[1:]:
    l["idShare"] = 0.6
assert not ox.e2_stats(logs)["idPass"]
print("and when the meter's ids are mostly not cast ids             OK")

assert ox.id_share([{"guid": 1, "total": 80}, {"guid": 9, "total": 20}], {1}) == 0.8
print("id share counts damage under cast ids                       OK")

# the build's co-fire links drop an echo id before counting presses
def ev(t, aid): return {"type": "cast", "abilityGameID": aid, "timestamp": t}
fake = []
for i in range(8):
    evs, t = [], 1000
    for _ in range(30):
        evs += [ev(t, 10), ev(t, 11), ev(t + 1500, 12)]
        t += 3000
    fake.append({"events": evs})
assert 11 in ox.linked_drop(fake), ox.linked_drop(fake)
assert ox.press_sequence(fake[0]["events"], {11})[:4] == [10, 12, 10, 12]
print("an id logged with another press is dropped first            OK")

buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rc = ox.main(["--dry-run"])
out = buf.getvalue()
assert rc == 0 and "2 bosses x 3 specs x 25 parses" in out and "nothing fetched" in out, out
print("--dry-run estimates and fetches nothing                       OK")
# analyse and report run end to end on fake logs
flogs = []
for i in range(12):
    evs, t = [], 0
    for _ in range(12):
        for aid in (1, 2, 3, 4):
            evs.append(ev(t, aid)); t += 1100
        t += 2500
    flogs.append({"events": evs, "hero": 37, "damage": [{"guid": 1, "total": 50}, {"guid": 2, "total": 50}],
                  "t0": 0, "dur": t / 1000.0, "amount": 50000 + i})
res = ox.analyse(3420, "Mage:Fire", flogs, "dps")
res["difficulty"] = "mythic"
txt = ox.report([res])
assert "E1, hero tree 37: 12 logs" in txt and "E2: damage under cast ids, median 100%" in txt, txt
assert "E1 by spec and boss: Mage:Fire on 3420" in txt and "held out" not in txt, txt
assert "E1 overall:" in txt, txt
# two bosses, one passing: overall fails (the old "by spec" OR'd them)
fake = [{"spec": "S", "boss": 1, "metric": "dps", "e1": {37: {"logs": 20, "passing": 3, "rows": []}}},
        {"spec": "S", "boss": 2, "metric": "dps", "e1": {37: {"logs": 20, "passing": 1, "rows": []}}}]
ft = ox.report(fake)
assert "S on 1 PASS, S on 2 FAIL" in ft and "E1 overall: FAIL" in ft, ft
print("analyse and report run end to end                           OK")
# the client's own exclusions are left out too
res2 = ox.analyse(3420, "Mage:Fire", flogs, "dps", {2: "derived"})
assert 2 in res2["dropped"], res2["dropped"]
assert all(r["a"] != 2 and r["b"] != 2 for t in res2["e1"].values() for r in t["rows"])
import os, tempfile
from luafind import find_lua
if find_lua(prefer=None)[0]:
    d = tempfile.mkdtemp(); sp = os.path.join(d, "SpecData.lua")
    open(sp, "w").write('''local _, NS = ...
NS.Reference = { __byEncounter = {}, __contextual = { ["Evoker:Preservation"] = { ["361469"] = true } } }
NS.Reference.__byEncounter["3420"] = { __name = "Sszorak", ["Evoker:Preservation"] = {
  derived = { ["361195"] = {} }, castLinks = { echo = { ["111"] = 222 }, triggered = { 333 } } } }
''')
    ex = ox.read_exclusions(sp)[(3420, "Evoker:Preservation")]
    # fight-determined ids are pressable: kept, as in the client's rows
    assert ex == {361195: "derived", 111: "echo", 333: "triggered"}, ex
print("the client's exclusions are read from SpecData and left out   OK")
# a one-press pair logged a few ms apart is one press
evs = [ev(1000, 360995), ev(1004, 361195), ev(2500, 361469), ev(4000, 360995), ev(4006, 361195)]
assert ox.press_sequence(evs, set()) == [360995, 361469, 360995], ox.press_sequence(evs, set())
print("two ids a few ms apart are one press                       OK")
print("test_offline_experiments: PASS")
