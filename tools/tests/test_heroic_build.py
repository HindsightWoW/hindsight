"""Heroic top players, built apart from Mythic's (release 1, task 9b).

Offline: a fake Warcraft Logs client and a small made-up bundle. Checked:

  - the difficulty is in the cache name only when it is not Mythic, so
    every existing cache keeps its name
  - a Heroic build never falls back to another difficulty, gets its own
    output file, refuses --install, and skips dungeons
  - the Heroic file keeps the shape every tool parses, fills its own
    tables, and hands them to the addon as NS.ReferenceByDifficulty.heroic
    without touching Mythic's NS.Reference (loaded with real Lua when one
    is found)
  - a Mythic file is unchanged
"""
import argparse
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402
from srccode import code_of  # noqa: E402

failed = 0


def check(label, cond, got=""):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond else "  (got %s)" % (got,)))


def args_for(**kw):
    a = dict(season="season-mn-2", encounters="3492,3470", metric="auto", loadouts=True,
             cast_samples=20, per_spec=25, casts=True, per_tree=0, partition=None,
             out="SpecData.lua", install="", no_fallback=False)
    a.update(kw)
    return argparse.Namespace(**a)


print("1. the cache name")
old = args_for()                       # no difficulty at all: the key before task 9b
check("Mythic keeps the key it had", bf.cache_file(args_for(difficulty="mythic")) == bf.cache_file(old))
check("'any' keeps it too", bf.cache_file(args_for(difficulty="any")) == bf.cache_file(old))
check("Heroic has a key of its own",
      bf.cache_file(args_for(difficulty="heroic")) != bf.cache_file(old))
check("Heroic and Normal differ", bf.cache_file(args_for(difficulty="heroic"))
      != bf.cache_file(args_for(difficulty="normal")))

print("2. a Heroic build's rules")
check("separate_difficulty: heroic", bf.separate_difficulty(args_for(difficulty="Heroic")) == "heroic")
check("separate_difficulty: mythic is not separate", bf.separate_difficulty(args_for(difficulty="mythic")) is None)
a = args_for(difficulty="heroic")
check("applied", bf.apply_difficulty(a) is True)
check("never falls back", a.no_fallback is True)
check("its own output file", a.out == "SpecData_Heroic.lua", a.out)
check("emits as heroic", bf.EMIT_DIFFICULTY == "heroic")
a = args_for(difficulty="heroic", out="C:/elsewhere/H.lua")
bf.apply_difficulty(a)
check("--out is kept when given", a.out == "C:/elsewhere/H.lua")
a = args_for(difficulty="heroic", install="C:/AddOns")
check("--install is refused: it would replace SpecData.lua", bf.apply_difficulty(a) is False)
m = args_for(difficulty="mythic")
check("Mythic: applied, nothing changed", bf.apply_difficulty(m) is True and m.no_fallback is False
      and m.out == "SpecData.lua" and bf.EMIT_DIFFICULTY is None)
src = code_of("blueprint_fetch.py")
i = src.find('if kind == "dungeon" and separate_difficulty(args):')
check("the build loop skips dungeons on a Heroic build", i > 0 and "continue" in src[i:i + 400])


print("3. Heroic never borrows another difficulty's players")


class FakeW:
    DIFF = bf.WCL.DIFF
    DIFF_NAME = bf.WCL.DIFF_NAME
    last_encounter_name = "Ula'tek"

    def __init__(self, avail):
        self.avail, self.calls = avail, []

    def spec_top_variants(self, enc, cn, sn, n=3, metric="dps", difficulty=None):
        self.calls.append(difficulty)
        k = self.avail.get(difficulty, 0)
        return ([{"name": f"p{i}", "report": {"code": "abc", "fightID": 1}, "combatantInfo": {}}
                 for i in range(min(k, n))], cn, sn)


def fake_aggregate(specs, cn, sn, e):
    d = specs.setdefault(f"{cn}:{sn}", {"samples": 0, "nodes": {}, "class": cn, "spec": sn})
    d["samples"] += 1


real = (bf.aggregate_wcl_entry, bf.metric_for, bf.time.sleep)
bf.aggregate_wcl_entry = fake_aggregate
bf.metric_for = lambda c, s, m: "dps"
bf.time.sleep = lambda *_: None
H = bf.WCL.DIFF["heroic"]
w = FakeW({H: 1, bf.WCL.DIFF["normal"]: 30})
out = bf.build_reference_wcl(w, 3492, [("Warlock", "Affliction")], per_spec=3, difficulty=H,
                             fallback=False, min_parses=2)
check("thin Heroic asks Heroic only", w.calls == [H], w.calls)
check("... and stays Heroic", out.get("Warlock:Affliction", {}).get("difficulty") == "heroic")
w = FakeW({bf.WCL.DIFF["normal"]: 30})
out = bf.build_reference_wcl(w, 3492, [("Warlock", "Affliction")], per_spec=3, difficulty=H,
                             fallback=False, min_parses=2)
check("no Heroic players: the spec is left out", "Warlock:Affliction" not in out)
bf.aggregate_wcl_entry, bf.metric_for, bf.time.sleep = real


print("4. the Heroic file")
PROFILE = {"class": "Warlock", "spec": "Affliction", "samples": 25, "difficulty": "heroic",
           "nodes": {"111": 25}, "cpm": {"980": 12.5}, "castSamples": 20}


def bundle():
    return {"3492": {"__name": "Ula'tek", "__zone": "The Venomous Abyss", "__kind": "raid",
                     "Warlock:Affliction": dict(PROFILE)}}


bf.EMIT_DIFFICULTY = "heroic"
heroic = bf.emit_lua({"__multi": bundle()})
bf.EMIT_DIFFICULTY = None
mythic = bf.emit_lua({"__multi": bundle()})
check("Mythic's file is unchanged: no wrapper", "ROOT" not in mythic and "ReferenceByDifficulty" not in mythic)
check("Heroic keeps the shape the tools parse", 'NS.Reference.__byEncounter["3492"] = {' in heroic)
check("Heroic fills its own tables", "local NS = {}" in heroic and "local ADDON_NAME, ROOT = ..." in heroic)
check("Heroic hands them over by difficulty",
      'ROOT.ReferenceByDifficulty["heroic"] = { meta = NS.ReferenceMeta, ref = NS.Reference }' in heroic)
check("its meta says heroic", 'difficulty = "heroic",' in heroic)

try:
    from luafind import find_lua
    lua = find_lua(prefer="5.1", extra_dirs=[HERE])[0]
except Exception:
    lua = None
if lua:
    with tempfile.TemporaryDirectory() as d:
        hp, mp, probe = (os.path.join(d, n) for n in ("H.lua", "M.lua", "probe.lua"))
        bf.write_lua(hp, heroic)
        bf.write_lua(mp, mythic)
        with open(probe, "w", encoding="utf-8") as f:
            f.write("""
local NS = {}
loadfile(arg[1])("Hindsight", NS)
local mythic = NS.Reference
loadfile(arg[2])("Hindsight", NS)
local h = NS.ReferenceByDifficulty and NS.ReferenceByDifficulty.heroic
local p = h and h.ref.__byEncounter["3492"] and h.ref.__byEncounter["3492"]["Warlock:Affliction"]
print(NS.Reference == mythic and "MYTHIC_KEPT" or "MYTHIC_CHANGED")
print(p and p.difficulty or "NO_PROFILE")
print(h and h.meta.difficulty or "NO_META")
print(NS.ReferenceMeta.difficulty == nil and "META_KEPT" or "META_CHANGED")
""")
        r = subprocess.run([lua, probe, mp, hp], capture_output=True, text=True)
        lines = r.stdout.split()
        check("loads in Lua", r.returncode == 0, r.stderr.strip()[:200])
        check("Mythic's NS.Reference is untouched", "MYTHIC_KEPT" in lines, lines)
        check("the Heroic profile is under ReferenceByDifficulty.heroic", lines[1:2] == ["heroic"], lines)
        check("Heroic's meta is its own", lines[2:3] == ["heroic"] and "META_KEPT" in lines, lines)
else:
    print("  (no Lua found: the load check is skipped)")

print("HEROIC BUILD TESTS " + ("PASSED" if failed == 0 else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
