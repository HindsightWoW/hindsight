"""gaps.py counts casting gaps exactly as the client does (ruling 005, X1).

The fixtures in Hindsight-tests/gap_fixtures.lua are run through gaps.py
here and through the real client in harness_gapparity.lua; the two must
print the same lines. Then the log mapping: a combat log's own casts,
cast starts, failed casts and empowers, fed to the same engine.
"""
import os, re, shutil, subprocess, sys, tempfile
sys.path.insert(0, '.')
import gaps

src = open("Hindsight-tests/gap_fixtures.lua", encoding="utf-8").read()
body = src[src.index("[[") + 2:src.rindex("]]")]
fixtures, cur = [], None
for line in body.splitlines():
    m = re.match(r"^= (.+)$", line)
    if m:
        cur = {"name": m.group(1), "ev": []}; fixtures.append(cur)
    elif cur and re.match(r"^\d", line):
        t, k, s = line.split()[:3]
        cur["ev"].append((k, float(t), int(s)))

def canon(name, r):
    return "%s | gaps %d | dead %d | %.2f s | %s" % (
        name, r["gaps"], r["dead"], r["deadSeconds"],
        " ".join("%.2f+%.2f" % sp for sp in r["spans"]))

mine = [canon(f["name"], gaps.client_gaps(f["ev"])) for f in fixtures]
assert len(mine) >= 6
assert mine[0].endswith("| gaps 3 | dead 1 | 2.40 s | 3.60+2.40"), mine[0]
print("gaps.py counts the fixtures                          OK")

# the real client, when a Lua interpreter is here
from luafind import find_lua
lua, _ = find_lua(prefer="5.1")
addon = None
for cand in (os.environ.get("HINDSIGHT_ADDON"), "../Hindsight", "/home/claude/Hindsight"):
    if cand and os.path.isfile(os.path.join(cand, "Core.lua")):
        addon = cand; break
if lua and addon:
    w = tempfile.mkdtemp()
    shutil.copytree(addon, os.path.join(w, "Hindsight"))
    for f in os.listdir("Hindsight-tests"):
        if f.endswith(".lua"):
            shutil.copy(os.path.join("Hindsight-tests", f), w)
    shim = []
    if not _ == "5.1":
        shim = ["-e", "unpack = unpack or table.unpack loadstring = loadstring or load"]
    r = subprocess.run([lua] + shim + ["harness_gapparity.lua"], cwd=w, capture_output=True, text=True)
    theirs = [l[len("GAPLINE "):] for l in r.stdout.splitlines() if l.startswith("GAPLINE ")]
    assert theirs == mine, "\n".join(["client:"] + theirs + ["gaps.py:"] + mine)
    print("and the real client prints the same lines           OK")
else:
    print("(client parity not run here: no Lua or no addon folder)")

# the log mapping
life = [
    {"type": "cast", "abilityGameID": 1, "_t": 0.5},           # instant
    {"type": "begincast", "abilityGameID": 2, "_t": 1.5},       # hardcast
    {"type": "cast", "abilityGameID": 2, "_t": 3.0},
    {"type": "begincast", "abilityGameID": 2, "_t": 6.0},       # cancelled
    {"type": "castfailed", "abilityGameID": 2, "_t": 6.4},
    {"type": "empowerstart", "abilityGameID": 3, "_t": 9.0},    # empowered hold 9.0-11.5
    {"type": "empowerend", "abilityGameID": 3, "_t": 11.5},
    {"type": "cast", "abilityGameID": 3, "_t": 11.5},
    {"type": "cast", "abilityGameID": 1, "_t": 12.6},
]
a = gaps.log_gaps(life, empower="as_instant")
b = gaps.log_gaps(life, empower="as_cast")
# 3.0 -> 6.0 is a 3.0 s gap either way; the cancelled cast ends at 6.4.
# As written, the client sees nothing between 6.4 and the release at
# 11.5 (5.1 s); treating the hold as a cast makes it 6.4 -> 9.0 (2.6 s).
assert a["spans"] == [(3.0, 3.0), (6.4, 5.1)], a
assert b["spans"] == [(3.0, 3.0), (6.4, 2.6)], b
print("log events map onto the same engine, both empower readings  OK")

assert gaps.agrees(14.0, 15.5) and gaps.agrees(40.0, 43.9) and not gaps.agrees(40.0, 44.5)
assert not gaps.agrees(5.0, 7.5)
print("X0 tolerance: 2 s or 10%, whichever is larger          OK")
# the combat log reader keeps your cast lifecycle for this
import combatlog
ME = 'Player-3676-0E105C50,"Psychostep-Area52-US",0x511,0x0'
NOBODY = '0000000000000000,nil,0x80000000,0x80000000'
lines = [
    '10/12/2026 22:15:12.000-4  ENCOUNTER_START,3420,"Sszorak",16,20,3004',
    '10/12/2026 22:15:13.000-4  SPELL_CAST_START,%s,%s,361469,"Living Flame",0x4' % (ME, NOBODY),
    '10/12/2026 22:15:15.000-4  SPELL_CAST_SUCCESS,%s,%s,361469,"Living Flame",0x4' % (ME, NOBODY),
    '10/12/2026 22:15:16.000-4  SPELL_EMPOWER_START,%s,%s,355936,"Dream Breath",0x8' % (ME, NOBODY),
    '10/12/2026 22:15:18.000-4  SPELL_EMPOWER_END,%s,%s,355936,"Dream Breath",0x8,1' % (ME, NOBODY),
    '10/12/2026 22:15:19.000-4  SPELL_CAST_START,%s,%s,361469,"Living Flame",0x4' % (ME, NOBODY),
    '10/12/2026 22:15:19.500-4  SPELL_CAST_FAILED,%s,%s,361469,"Living Flame",0x4,"Interrupted"' % (ME, NOBODY),
    '10/12/2026 22:15:30.000-4  ENCOUNTER_END,3420,"Sszorak",16,20,0,18000',
]
f = combatlog.read_log(None, "Psychostep", lines=lines)[0]
types = [(e["type"], round(e["_t"], 1)) for e in f["life"]]
assert types == [("begincast", 1.0), ("cast", 3.0), ("empowerstart", 4.0), ("empowerend", 6.0),
                 ("begincast", 7.0), ("castfailed", 7.5)], types
assert [e["type"] for e in f["own"]] == ["cast", "empowerend"], f["own"]
print("the combat log keeps your cast lifecycle, own list unchanged  OK")

# Warcraft Logs has no failed casts: an unfinished hardcast is taken as
# stopped 1.0 s after it began (or before the next start), ruling 007
life = [{"type": "cast", "abilityGameID": 1, "_t": 0.0},
        {"type": "begincast", "abilityGameID": 2, "_t": 1.0},      # never completes
        {"type": "castfailed", "abilityGameID": 2, "_t": 1.2},     # the real failure
        {"type": "cast", "abilityGameID": 3, "_t": 5.0}]
real = gaps.log_gaps(life)                     # busy to 1.2, gap 1.2 -> 5.0
none = gaps.log_gaps([e for e in life if e["type"] != "castfailed"])
inf = gaps.log_gaps(life, failed="infer")      # busy to 2.0, gap 2.0 -> 5.0
assert real["deadSeconds"] == 3.8, real
assert none["deadSeconds"] == 0.0, none        # stuck "casting": the gap vanishes
assert inf["deadSeconds"] == 3.0, inf
# completed hardcasts and a cast cut short by the next start
life2 = [{"type": "begincast", "abilityGameID": 2, "_t": 0.0}, {"type": "cast", "abilityGameID": 2, "_t": 1.5},
         {"type": "begincast", "abilityGameID": 4, "_t": 2.0},
         {"type": "begincast", "abilityGameID": 4, "_t": 2.4}, {"type": "cast", "abilityGameID": 4, "_t": 3.9}]
f2 = [e for e in gaps.infer_failed(life2) if e["type"] == "castfailed"]
assert len(f2) == 1 and abs(f2[0]["_t"] - 2.399) < 1e-9, f2
try:
    gaps.log_gaps(life, failed="guess"); raise SystemExit("bad failed= accepted")
except ValueError:
    pass
print("failed casts inferred the measured way (1.0 s, or before the next start)  OK")

# DE1: an empower with no end (interrupted; Warcraft Logs writes no
# empowerend) is closed just before the player's next cast event, so it
# never becomes one long gap. Warcraft Logs logs the empower's own `cast`
# at its start; that one is not "the next cast event".
def emp(t, sid=9):
    return [{"type": "empowerstart", "abilityGameID": sid, "_t": t},
            {"type": "cast", "abilityGameID": sid, "_t": t}]
life = ([{"type": "cast", "abilityGameID": 1, "_t": 1.0}] + emp(2.0)
        + [{"type": "cast", "abilityGameID": 2, "_t": 3.0 + i} for i in range(10)]
        + [{"type": "begincast", "abilityGameID": 3, "_t": 14.0}, {"type": "cast", "abilityGameID": 3, "_t": 15.5}])
r = gaps.log_gaps(life, failed="infer")
assert r["deadSeconds"] == 0.0, r          # 1.10.1: one 12.0 s gap, 2.0 -> 14.0
assert gaps.log_gaps(life, failed="infer", unended="open")["deadSeconds"] == 12.0  # the 1.10.1 rule, kept for x0
print("an empower with no end is not one long gap               OK")
# ...but idle time AFTER it still counts: never read as 0 s
life = ([{"type": "cast", "abilityGameID": 1, "_t": 0.0}] + emp(2.0)
        + [{"type": "cast", "abilityGameID": 2, "_t": 3.0},          # the hold is over by here
           {"type": "begincast", "abilityGameID": 3, "_t": 12.0}, {"type": "cast", "abilityGameID": 3, "_t": 13.5}])
r = gaps.log_gaps(life, failed="infer")
assert r["spans"] == [(4.0, 8.0)], r       # 4.0 (instant + 1 s) -> 12.0; closing at the next START would read 0
print("idle time after an empower with no end still counts      OK")
# ...and the hold itself is not idle: the empower's own `cast` at its
# start is not the next cast event (held 2.0 -> about 5.0, then an instant)
life = emp(2.0) + [{"type": "cast", "abilityGameID": 2, "_t": 5.0},
                   {"type": "begincast", "abilityGameID": 3, "_t": 7.0}, {"type": "cast", "abilityGameID": 3, "_t": 8.5}]
r = gaps.log_gaps(life, failed="infer")
assert r["deadSeconds"] == 0.0, r          # closing at its own cast would read 2.0 -> 5.0 as a 3 s gap
print("the hold of an empower with no end is not read as idle  OK")
# an empower that did end is untouched, even with an off-GCD cast inside the hold
life = emp(2.0) + [{"type": "cast", "abilityGameID": 5, "_t": 2.5},
                   {"type": "empowerend", "abilityGameID": 9, "_t": 4.5},
                   {"type": "cast", "abilityGameID": 1, "_t": 8.0}]
assert gaps.close_unended(life) == life, gaps.close_unended(life)
assert gaps.log_gaps(life)["spans"] == [(4.5, 3.5)], gaps.log_gaps(life)
try:
    gaps.log_gaps(life, unended="guess"); raise SystemExit("bad unended= accepted")
except ValueError:
    pass
print("an empower that ended keeps its own release               OK")

# the combat log: SPELL_EMPOWER_INTERRUPT ends the hold at the interrupt
lines = [
    '10/12/2026 22:15:12.000-4  ENCOUNTER_START,3420,"Sszorak",16,20,3004',
    '10/12/2026 22:15:12.000-4  SPELL_CAST_SUCCESS,%s,%s,361469,"Living Flame",0x4' % (ME, NOBODY),
    '10/12/2026 22:15:13.500-4  SPELL_EMPOWER_START,%s,%s,355936,"Dream Breath",0x8' % (ME, NOBODY),
    '10/12/2026 22:15:13.500-4  SPELL_CAST_SUCCESS,%s,%s,355936,"Dream Breath",0x8' % (ME, NOBODY),
    '10/12/2026 22:15:15.000-4  SPELL_EMPOWER_INTERRUPT,%s,%s,355936,"Dream Breath",0x8,1' % (ME, NOBODY),
    '10/12/2026 22:15:22.000-4  SPELL_CAST_START,%s,%s,361469,"Living Flame",0x4' % (ME, NOBODY),
    '10/12/2026 22:15:23.500-4  SPELL_CAST_SUCCESS,%s,%s,361469,"Living Flame",0x4' % (ME, NOBODY),
    '10/12/2026 22:15:30.000-4  ENCOUNTER_END,3420,"Sszorak",16,20,0,18000',
]
f = combatlog.read_log(None, "Psychostep", lines=lines)[0]
ends = [e for e in f["life"] if e["type"] == "empowerend"]
assert len(ends) == 1 and ends[0]["_t"] == 3.0 and ends[0].get("interrupted") is True, f["life"]
assert [e["type"] for e in f["own"]] == ["cast", "cast", "cast"], f["own"]   # an interrupt is not a release
r = gaps.log_gaps(f["life"])
assert r["spans"] == [(3.0, 7.0)], r       # idle from the interrupt (3.0) to the next start (10.0): 7 s, not 0
print("the combat log's empower interrupt ends the hold there   OK")
print("test_gaps: PASS")
