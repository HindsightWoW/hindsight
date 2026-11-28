#!/usr/bin/env python3
"""combatlog: WoW's own combat log, read for probe_report.py.

Lines in the game's own format (12.1, advanced logging). Pins: the
encounter window, your casts and empowered releases, hostile boss casts
(not friendly pets, not players), your death with the last hit before
it, the UTC offset in the timestamp, and a log that stops mid-fight.
"""
import os
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import combatlog as cl  # noqa: E402

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-60s got %r%s" % ("ok" if ok else "FAIL", name, got,
                                     "" if ok else "  want %r" % (want,)))


ME = 'Player-3676-0E105C50,"Psychostep-Area52-US",0x511,0x80000000'
BOSS = 'Creature-0-3024-3004-70035-246222-00004D9430,"Sszorak",0x10a48,0x80000000'
PET = 'Creature-0-3024-3004-70035-31216-00014D942D,"Mirror Image",0x2114,0x80000000'
OTHER = 'Player-3676-0EAAAAAA,"Someone-Area52-US",0x512,0x80000000'
NOBODY = '0000000000000000,nil,0x80000000,0x80000000'
LOG = [
    '10/12/2026 22:15:00.000-4  SPELL_CAST_SUCCESS,%s,%s,361469,"Living Flame",0x4' % (ME, NOBODY),
    '10/12/2026 22:15:12.617-4  ENCOUNTER_START,3420,"Sszorak",16,20,3004',
    '10/12/2026 22:15:12.629-4  SPELL_CAST_SUCCESS,%s,%s,370537,"Stasis",0x40,Player-3676-0E105C50,0' % (ME, NOBODY),
    '10/12/2026 22:15:13.417-4  SPELL_EMPOWER_END,%s,%s,355936,"Dream Breath",0x8,1' % (ME, NOBODY),
    '10/12/2026 22:15:14.000-4  SPELL_CAST_START,%s,%s,1277002,"Ravage",0x1' % (BOSS, NOBODY),
    '10/12/2026 22:15:15.500-4  SPELL_CAST_SUCCESS,%s,%s,1277002,"Ravage",0x1' % (BOSS, NOBODY),
    '10/12/2026 22:15:15.600-4  SPELL_CAST_START,%s,%s,59638,"Frostbolt",0x10' % (PET, NOBODY),
    '10/12/2026 22:15:15.700-4  SPELL_CAST_SUCCESS,%s,%s,1,"Other",0x1' % (OTHER, NOBODY),
    '10/12/2026 22:15:20.000-4  SPELL_DAMAGE,%s,%s,1305959,"Venomous Surge",0x8,Player-3676-0E105C50,0,1,2,3' % (BOSS, ME),
    '10/12/2026 22:15:20.100-4  SPELL_HEAL,%s,%s,355941,"Dream Breath",0x8,1,2' % (ME, ME),
    '10/12/2026 22:15:20.500-4  UNIT_DIED,%s,%s,0' % (NOBODY, ME),
    '10/12/2026 22:16:39.771-4  ENCOUNTER_END,3420,"Sszorak",16,20,0,87176',
    '10/12/2026 22:17:00.000-4  SPELL_CAST_SUCCESS,%s,%s,361469,"Living Flame",0x4' % (ME, NOBODY),
    '10/12/2026 22:18:45.768-4  ENCOUNTER_START,3420,"Sszorak",16,20,3004',
    '10/12/2026 22:18:46.000-4  SPELL_CAST_SUCCESS,%s,%s,361469,"Living Flame",0x4' % (ME, NOBODY),
]

check("the UTC offset is applied", cl.parse_time("10/12/2026 22:15:12.617-4"),
      cl.parse_time("10/13/2026 02:15:12.617+0"))
fs = cl.read_log(None, "Psychostep", lines=[x + "\n" for x in LOG])
check("two encounters", len(fs), 2)
f = fs[0]
check("the encounter and its result", (f["encounterID"], f["name"], f["kill"]), (3420, "Sszorak", False))
check("its length", round((f["endTime"] - f["startTime"]) / 1000.0, 3), 87.154)
check("your cast inside it, not before or after", [(e["type"], e["abilityGameID"]) for e in f["own"]],
      [("cast", 370537), ("empowerend", 355936)])
check("its time from the start", round(f["own"][0]["_t"], 3), 0.012)
check("the boss's begincast and cast; no pet, no player",
      [(e["type"], e["abilityGameID"]) for e in f["enemy"]], [("begincast", 1277002), ("cast", 1277002)])
check("your death, with the last hit before it",
      [(round(d["_t"], 3), d["killingAbilityGameID"]) for d in f["deaths"]], [(7.883, 1305959)])
check("the hit you took", [e["abilityGameID"] for e in f["taken"]], [1305959])
check("names by id", f["names"].get(1277002), "Ravage")
g = fs[1]
check("a log that stops mid-fight closes the fight at its last line",
      (g.get("open"), round((g["endTime"] - g["startTime"]) / 1000.0, 3)), (True, 0.232))
idx = cl.enemy_index_from(f)
check("the enemy index", idx, {1277002: {"begincast": [f["enemy"][0]["_t"]], "cast": [f["enemy"][1]["_t"]]}})

print("COMBAT LOG TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
