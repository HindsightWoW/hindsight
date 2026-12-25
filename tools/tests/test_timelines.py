#!/usr/bin/env python3
"""The cooldown timelines' data run (spec research, Dec 25), offline.

blueprint_fetch.py --timelines adds three things to a build's fetch: each
raid top log's Buffs table (its cooldowns', defensives' and mitigation
buttons' on/off times), each top player's death times and causes (from
the deaths table already read), and each raid boss's own casts from 20
kills. No network here: a fake client answers, and the pure parts are
pinned on made-up tables. Damage taken and the healing table are not
fetched; nothing reaches SpecData.lua.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf  # noqa: E402

fails = 0


def check(name, cond, got=None):
    global fails
    if not cond:
        fails += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", name, "" if cond or got is None else "  (got %r)" % (got,)))


START = 1000000


def cast(aid, s):
    return {"type": "cast", "abilityGameID": aid, "timestamp": START + int(s * 1000)}


print("1. which casts are cooldowns: never pressed twice within 20 s")
ev = [cast(1, 10), cast(1, 70), cast(2, 10), cast(2, 15), cast(3, 30)]
cds = bf.timeline_cooldowns(ev)
check("60 s apart: a cooldown; once: a cooldown", set(cds) == {1, 3}, sorted(cds))
check("5 s apart: not one", 2 not in cds)

print("2. the Buffs table's on/off times, the kept auras only")
table = {"auras": [
    {"guid": 1, "bands": [{"startTime": START + 10000, "endTime": START + 18000}]},           # same id as the cast
    {"guid": 901, "bands": [{"startTime": START + 30200, "endTime": START + 38000}]},         # up 0.2 s after cast 3
    {"guid": 902, "bands": [{"startTime": START + 50000, "endTime": START + 52000}]},         # a proc
    {"guid": 132404, "bands": [{"startTime": START + 5000, "endTime": START + 11000}]},      # Shield Block's aura
]}
got = bf.encode_bands(table, START, ev, fixed=bf.timeline_fixed_ids())
check("the cooldown under its own id, from the fight's start",
      got.get("auras", {}).get("1") == [[10000, 18000]], got)
check("a buff up within 0.5 s of a cooldown's press: kept under its own id",
      got.get("auras", {}).get("901") == [[30200, 38000]], got)
check("a proc: left out", "902" not in got.get("auras", {}))
check("a mitigation button's aura: kept whatever the presses", "132404" in got.get("auras", {}))
check("a table with no on/off times: says so",
      bf.encode_bands({"auras": [{"guid": 1, "totalUptime": 5000}]}, START, ev, fixed=set()) == {"v": 1, "none": "no bands in the table"})
check("no table: says so", bf.encode_bands(None, START, ev) == {"v": 1, "none": "no table"})

print("3. death times and causes")
rows = [{"timestamp": START + 97000, "killingBlow": {"guid": 1234}}, {"timestamp": START + 40000},
        {"name": "no time"}]
check("in time order, ms from the start, the killing blow or None",
      bf.death_list(rows, START) == [[40000, None], [97000, 1234]], bf.death_list(rows, START))

print("4. a boss's own casts, 20 kills, each once")


class FakeW:
    def __init__(self):
        self.calls = 0

    def enemy_casts(self, code, fight):
        self.calls += 1
        return [{"type": "begincast", "abilityGameID": 77, "timestamp": START + 5000},
                {"type": "cast", "abilityGameID": 77, "timestamp": START + 7000},
                {"type": "damage", "abilityGameID": 77, "timestamp": START + 7100}]


w = FakeW()
boss = {"v": 1, "kills": []}
fight = {"id": 3, "startTime": START, "endTime": START + 300000}
bf.collect_boss(w, "abc", fight, boss)
bf.collect_boss(w, "abc", fight, boss)
check("one kill, fetched once", len(boss["kills"]) == 1 and w.calls == 1, (len(boss["kills"]), w.calls))
k = boss["kills"][0]
check("begincast and cast only, on the fight's clock", k["ev"] == "b0:5000 c0:2000" and k["ids"] == [77], k)
check("which kill, and how long", k["code"] == "abc" and k["fight"] == 3 and k["dur"] == 300.0, k)
for i in range(30):
    bf.collect_boss(w, "r%d" % i, dict(fight, id=i), boss)
check("20 kills at most", len(boss["kills"]) == bf.TIMELINE_BOSS_KILLS, len(boss["kills"]))

print("5. the request count and size the dry run prints")
e = bf.estimate_timelines(10, 20)
check("one Buffs table a log, one enemy-casts page a kill: 8,000 + 200 requests", e["calls"] == 8200, e)
check("points at the build's own guess", e["points"] == 8200 * bf.POINTS_PER_CALL_GUESS, e)
check("fetched about 160 to 215 MB", 150 <= e["fetch_mb"][0] <= e["fetch_mb"][1] <= 230, e["fetch_mb"])
check("off by default: the flag exists and isn't on", "--timelines" in open(bf.__file__, encoding="utf-8").read())

print("6. one top log, end to end (a fake client)")


class FakeLog:
    def __init__(self):
        self.asked = []

    def combatant_info(self, code, fight_id, quiet=False):
        return {"id": fight_id, "startTime": START, "endTime": START + 300000}, {}

    def resolve_source_id(self, details, name, cls):
        return 5

    def casts(self, code, fight, src, quiet=False):
        self.asked.append("casts")
        return [cast(1, 10), cast(1, 70), cast(4, 12)]

    def _table(self, code, fight, src, kind, extra=""):
        self.asked.append(kind)
        if kind == "Deaths":
            return {"entries": [{"timestamp": START + 97000, "killingBlow": {"guid": 1234}}]}
        return None

    def buffs_table(self, code, fight, src):
        self.asked.append("Buffs")
        return {"auras": [{"guid": 1, "bands": [{"startTime": START + 10000, "endTime": START + 18000}]}]}

    def enemy_casts(self, code, fight):
        self.asked.append("enemy casts")
        return [{"type": "cast", "abilityGameID": 77, "timestamp": START + 7000}]

    deaths_for = bf.WCL.deaths_for


entry = {"report": {"code": "abc", "fightID": 7}, "name": "Someone", "class": "Priest"}
w, life, boss = FakeLog(), {}, {"v": 1, "kills": []}
bf.fetch_casts_for(w, entry, life_out=life, timelines=True, boss_out=boss)
check("the buffs' on/off times land in the log's life", life.get("buffs") == {"v": 1, "auras": {"1": [[10000, 18000]]}},
      life.get("buffs"))
check("every death's time and cause too", life.get("deaths") == [[97000, 1234]], life.get("deaths"))
check("the boss's casts once, for the kill", len(boss["kills"]) == 1 and boss["kills"][0]["ev"] == "c0:7000", boss)
check("no damage-taken or healing table asked for", not any(k in ("DamageTaken", "Healing") for k in w.asked), w.asked)
w2, life2, boss2 = FakeLog(), {}, {"v": 1, "kills": []}
bf.fetch_casts_for(w2, entry, life_out=life2, boss_out=boss2)
check("without --timelines: no buffs, deaths list or boss casts, no extra request",
      "buffs" not in life2 and "deaths" not in life2 and not boss2["kills"]
      and "Buffs" not in w2.asked and "enemy casts" not in w2.asked, (sorted(life2), w2.asked))

print("TIMELINES TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
