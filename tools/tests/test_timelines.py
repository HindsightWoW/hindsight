#!/usr/bin/env python3
"""The cooldown timelines' data run (spec research, Dec 25), offline.

blueprint_fetch.py --timelines adds four things to a build's fetch: each
raid top log's Buffs summary table (uptime), its Buffs event list filtered
to the ids the bars need (its cooldowns' and defensives' bars, and the
externals it received: tools/buffbars.py, tests/test_buffbars.py), each top
player's death times and causes (from the deaths table already read), and
each raid boss's own casts from 20 kills. No network here: a fake client answers, and the pure parts are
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

# Dec 25 (owner): the bars come from the Buffs event list and uptime from
# the summary table; the table's on/off times (bands, never confirmed to
# exist) are no longer read, so this section pins the new split
print("2. the summary table's uptime, and which ids the event list is asked for")
table = {"auras": [
    {"guid": 1, "totalUptime": 8000, "totalUses": 2},       # same id as cooldown 1 (pressed twice)
    {"guid": 901, "totalUptime": 7800, "totalUses": 1},     # applied as often as cooldown 3 was pressed: its buff
    {"guid": 902, "totalUptime": 2000, "totalUses": 7},     # a proc
    {"guid": 132404, "totalUptime": 6000, "totalUses": 5},  # Shield Block's aura
]}
ids = bf.timeline_bar_ids(table, ev, fixed={132404})
check("asked for: the cooldowns, a buff applied as often as one was pressed, the fixed lists",
      ids == {1, 3, 901, 132404}, sorted(ids))
check("a proc: not asked for", 902 not in ids)
check("the fixed lists are the addon's defensives and the mitigation auras",
      {363916, 132404} <= bf.timeline_fixed_ids())
up = bf.encode_uptime(table, ids)
check("uptime and uses for the kept auras only", up == {"v": 1, "auras": {"1": [8000, 2], "901": [7800, 1],
                                                                           "132404": [6000, 5]}}, up)
check("no table: says so", bf.encode_uptime(None, ids) == {"v": 1, "none": "no table"})
bev = [{"timestamp": START + 10000, "type": "applybuff", "abilityGameID": 1, "sourceID": 5, "targetID": 5},
       {"timestamp": START + 18000, "type": "removebuff", "abilityGameID": 1, "sourceID": 5, "targetID": 5},
       {"timestamp": START + 12000, "type": "applybuff", "abilityGameID": 902, "sourceID": 5, "targetID": 5},
       {"timestamp": START + 13000, "type": "removebuff", "abilityGameID": 902, "sourceID": 5, "targetID": 5},
       {"timestamp": START + 20000, "type": "applybuff", "abilityGameID": 102342, "sourceID": 9, "targetID": 5},
       {"timestamp": START + 26200, "type": "removebuff", "abilityGameID": 102342, "sourceID": 9, "targetID": 5,
        "absorb": 0}]
bars = bf.encode_bars(bev, START, 5, ids)
check("the player's own bars, the kept ids only", bars.get("own") == {"1": [[10000, 18000, False]]}, bars)
check("an external received: apart, with who cast it", bars.get("ext") == {"102342": [[20000, 26200, True, 9]]}, bars)
check("no events: says so", bf.encode_bars([], START, 5, ids) == {"v": 2, "none": "no buff events"})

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
# REWRITTEN (owner, Dec 27, the data run): the casts before the pull are
# off (TIMELINE_PRE: 8 of 800 Nek'zali logs held any), so a log is two
# requests again and 8,000 logs make 16,000; with the switch on, the third
# request is still counted, at the figure this check pinned before (24,200)
check("off by default", bf.TIMELINE_PRE is False)
e = bf.estimate_timelines(10, 20)
check("a summary table and an event list a log, one enemy-casts page a kill: 16,000 + 200 requests",
      e["calls"] == 16200, e)
check("points at the build's own guess", e["points"] == 16200 * bf.POINTS_PER_CALL_GUESS, e)
bf.TIMELINE_PRE = True
check("with the casts before the pull on: 24,000 + 200 requests, as before",
      bf.estimate_timelines(10, 20)["calls"] == 24200, bf.estimate_timelines(10, 20))
bf.TIMELINE_PRE = False
check("fetched about 240 to 285 MB", 230 <= e["fetch_mb"][0] <= e["fetch_mb"][1] <= 290, e["fetch_mb"])
check("kept in the cache about 16 to 20 MB", 15 <= e["kept_mb"][0] <= e["kept_mb"][1] <= 21, e["kept_mb"])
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
        return {"auras": [{"guid": 1, "totalUptime": 8000, "totalUses": 2}]}

    def buff_events(self, code, fight, tgt, ids):
        self.asked.append("buff events")
        self.ids = set(ids)
        return [{"timestamp": START + 10000, "type": "applybuff", "abilityGameID": 1, "sourceID": 5, "targetID": 5},
                {"timestamp": START + 18000, "type": "removebuff", "abilityGameID": 1, "sourceID": 5, "targetID": 5}]

    def enemy_casts(self, code, fight):
        self.asked.append("enemy casts")
        return [{"type": "cast", "abilityGameID": 77, "timestamp": START + 7000}]

    def pre_casts(self, code, fight, src):
        self.asked.append("casts before")
        self.pre_window = fight["startTime"]
        return [{"type": "cast", "abilityGameID": 1236616, "timestamp": START - 3000}]

    deaths_for = bf.WCL.deaths_for


entry = {"report": {"code": "abc", "fightID": 7}, "name": "Someone", "class": "Priest"}
# UPDATED (owner, Dec 27): the casts before the pull are off by default;
# this run turns them on, so every check below runs as before, and the
# default is checked after it
bf.TIMELINE_PRE = True
w, life, boss = FakeLog(), {}, {"v": 1, "kills": []}
bf.fetch_casts_for(w, entry, life_out=life, timelines=True, boss_out=boss)
bf.TIMELINE_PRE = False
check("the bars land in the log's life", life.get("buffs") == {"v": 2, "own": {"1": [[10000, 18000, False]]}, "ext": {}},
      life.get("buffs"))
check("and the uptime", life.get("uptime") == {"v": 1, "auras": {"1": [8000, 2]}}, life.get("uptime"))
check("the event list asked for the cooldowns pressed (1, and 4 pressed once) and the fixed lists only",
      w.ids == {1, 4} | bf.timeline_fixed_ids(), sorted(w.ids - bf.timeline_fixed_ids()))
check("every death's time and cause too", life.get("deaths") == [[97000, 1234]], life.get("deaths"))
check("the boss's casts once, for the kill", len(boss["kills"]) == 1 and boss["kills"][0]["ev"] == "c0:7000", boss)
check("no damage-taken or healing table asked for", not any(k in ("DamageTaken", "Healing") for k in w.asked), w.asked)
check("the casts before the fight starts: a potion 3 s before, at -3000 ms", life.get("pre") ==
      {"v": 1, "ids": [1236616], "ev": "c0:-3000"}, life.get("pre"))
check("  read back by itemburst at -3 s", __import__("itemburst").with_pre({"life": life}, (300.0, {}))
      == (300.0, {1236616: [-3.0]}))
check("the request covers the 10 s before startTime", bf.TIMELINE_PRE_S == 10)
w3, life3, boss3 = FakeLog(), {}, {"v": 1, "kills": []}
bf.fetch_casts_for(w3, entry, life_out=life3, timelines=True, boss_out=boss3)
check("by default (TIMELINE_PRE off): no request for the casts before the pull, and no life.pre",
      "casts before" not in w3.asked and "pre" not in life3, (w3.asked, sorted(life3)))
check("  and the rest of --timelines as before: bars, uptime, deaths, boss casts",
      life3.get("buffs") == life.get("buffs") and life3.get("uptime") == life.get("uptime")
      and life3.get("deaths") == life.get("deaths") and len(boss3["kills"]) == 1, sorted(life3))
w2, life2, boss2 = FakeLog(), {}, {"v": 1, "kills": []}
bf.fetch_casts_for(w2, entry, life_out=life2, boss_out=boss2)
check("without --timelines: no buffs, deaths list or boss casts, no extra request",
      "buffs" not in life2 and "uptime" not in life2 and "deaths" not in life2 and not boss2["kills"]
      and "Buffs" not in w2.asked and "buff events" not in w2.asked and "enemy casts" not in w2.asked
      and "casts before" not in w2.asked and "pre" not in life2,
      (sorted(life2), w2.asked))

print("TIMELINES TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
