#!/usr/bin/env python3
"""probe_report: a probe night beside the player's own log (rulings 001, 002).

The gates for death context (C1) and "Before the mechanic" (P0a) are
measured here, so each threshold is pinned: the clock offset from your
own casts, the bar-stop spread and cancellations against the log, the
tank's target check, withheld casts, empowered casts, and the four C1
criteria with their coverage. Synthetic data; no network.
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import probe_report as pr  # noqa: E402

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-66s got %r%s" % ("ok" if ok else "FAIL", name, got,
                                     "" if ok else "  want %r" % (want,)))


def lua(v, ind=0):
    """Python -> Lua the way WoW writes SavedVariables (with -- [n] comments)."""
    pad = "\t" * ind
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(v, list):
        if not v:
            return "{\n" + pad + "}"
        rows = ["%s\t%s, -- [%d]" % (pad, lua(x, ind + 1), i + 1) for i, x in enumerate(v)]
        return "{\n" + "\n".join(rows) + "\n" + pad + "}"
    if isinstance(v, dict):
        rows = []
        for k, x in v.items():
            key = ('["%s"]' % k) if isinstance(k, str) else ("[%d]" % k)
            rows.append("%s\t%s = %s," % (pad, key, lua(x, ind + 1)))
        return "{\n" + "\n".join(rows) + "\n" + pad + "}"
    raise TypeError(v)


def record(enc, label, wall, stops, msgs=(), casts=(), role="TANK", mod="BigWigs",
           deaths=(), dur=240.0, reload=False, capT=None, taken=(), emp=None, same=True):
    r = {"v": 1, "enc": enc, "label": label, "diff": 16, "wall": wall, "mod": mod,
         "dur": dur, "spec": "Paladin:Protection", "role": role,
         "castEvents": len(casts), "castWithheld": 0,
         "stops": {"t": [s[0] for s in stops], "text": [s[1] for s in stops]},
         "bars": len(stops), "barStarts": 0,
         "msgs": {"t": [m[0] for m in msgs], "text": [m[1] for m in msgs], "id": [m[2] for m in msgs]},
         "casts": {"t": [c[0] for c in casts], "id": [c[1] for c in casts]},
         "taken": list(taken), "emp": emp or {"start": 0, "stop": 0, "secret": 0, "ids": []},
         "deaths": [dict(d) for d in deaths], "mmSame": same, "mmDeaths": len(deaths)}
    if reload:
        r["reload"] = True
    if capT is not None:
        r["capT"] = capT
    return r


print("reading SavedVariables")
recs = [record(3420, "Sszorak", 1791594000, [(27.0, "Tank Hit (1)")],
               msgs=[(38.6, "Pools", 1282487)], casts=[(1.0, 53600)])]
sv = ("HindsightDB = " + lua({"probe": True, "probeLog": recs, "encounter": "3420"}) + "\n"
      "MythicMirrorDB = " + lua({"settings": {}}) + "\n")
got = pr.load_probe_log(sv)
check("one record read", len(got), 1)
check("its stops, with the cast number stripped", pr.stops_of(got[0]), [(27.0, "Tank Hit")])
check("its messages with spell ids", pr.msgs_of(got[0]), [(38.6, "Pools", 1282487)])
check("its casts", pr.casts_of(got[0]), [(1.0, 53600)])
check("no HindsightDB, no records", pr.load_probe_log("MythicMirrorDB = {}\n"), [])

print("matching a record to its fight")
fights = [{"id": 1, "encounterID": 3420, "startTime": 0, "endTime": 100000},
          {"id": 2, "encounterID": 3420, "startTime": 600000, "endTime": 700000},
          {"id": 3, "encounterID": 9999, "startTime": 601000, "endTime": 700000}]
start_ms = 1791593400 * 1000
check("the same encounter, nearest start", pr.match_fight({"enc": 3420, "wall": 1791594002}, fights, start_ms)["id"], 2)
check("nothing within 20 s: no match", pr.match_fight({"enc": 3420, "wall": 1791594300}, fights, start_ms), None)

print("the clock offset from your own casts")
random.seed(7)
addon = [(round(t * 1.7, 1), 53600 if t % 3 else 31935) for t in range(1, 80)]
log = [(t + 0.3 + random.uniform(-0.05, 0.05), i) for t, i in addon]
off, sp, n = pr.align_offset(addon, log)
check("offset recovered", round(off, 1), 0.3)
check("residual spread tight", sp is not None and sp < 0.2, True)
check("every cast paired", n, len(addon))
check("no shared ids: no offset", pr.align_offset([(1.0, 1)], [(1.0, 2)])[0], None)

print("a bar label to its log ability")
enemy = {111: {"begincast": [10.0, 40.0, 70.0], "cast": [12.0, 42.0, 72.0]},
         222: {"begincast": [], "cast": [25.0, 55.0]}}
names = {111: "Tank Hit", 222: "Pools", 333: "Tank Hit"}
check("by name", pr.map_label("Tank Hit", [10.2], enemy, names), (111, "name"))
check("by timing when the name differs", pr.map_label("Bite", [25.1, 55.2], enemy, names), (222, "timing"))
check("nothing lines up", pr.map_label("Swirl", [90.0, 120.0], enemy, names)[0], None)


def pull(rec, enemy, names, own=(), deaths=(), taken=(), off=0.3):
    return {"rec": rec, "off": off, "offSpread": 0.05, "pairs": 10, "enemy": enemy, "names": names,
            "own": list(own), "deaths": list(deaths), "taken": list(taken),
            "fightAbs": rec["wall"]}


print("anchor verdicts (G1)")
random.seed(3)
pulls = []
# Boss A: 3 pulls x 9 stops of "Tank Hit": stops land 0.2 s after each
# begincast, jitter 0.3 s (tank pass). "Swirl": 5 of 15 stops with no cast.
for k in range(3):
    bc = [20.0 + 30 * j for j in range(9)]
    stops = [(t + 0.2 + random.uniform(-0.3, 0.3) - 0.3, "Tank Hit (%d)" % (j + 1)) for j, t in enumerate(bc)]
    sw = [15.0 + 25 * j for j in range(5)]
    stops += [(t - 0.3, "Swirl (%d)" % (j + 1)) for j, t in enumerate(sw)]
    stops += [(200.0 + j - 0.3, "Swirl (%d)" % (j + 6)) for j in range(2)] if k < 2 else [(200.0 - 0.3, "Swirl (6)")]
    en = {111: {"begincast": bc, "cast": [t + 1.5 for t in bc]},
          444: {"begincast": sw, "cast": []}}
    nm = {111: "Tank Hit", 444: "Swirl"}
    pulls.append(pull(record(3420, "Sszorak", 1791594000 + k * 600, stops), en, nm))
# Boss B: "Slam", jitter 1.5 s: fails the tank window, passes the healer's.
bc = [30.0 + 20 * j for j in range(22)]
stops = [(t + random.choice([-0.75, 0.75]) * (1 if j % 2 else -1) - 0.3, "Slam (%d)" % (j + 1)) for j, t in enumerate(bc)]
pulls.append(pull(record(3421, "Second Boss", 1791596000, stops), {555: {"begincast": bc, "cast": []}}, {555: "Slam"}))
# Boss C: a few stops only.
pulls.append(pull(record(3422, "Third Boss", 1791597000, [(9.7, "Spit (1)")]),
                  {666: {"begincast": [10.0], "cast": []}}, {666: "Spit"}))
res = pr.analyse(pulls)
nb = len(res["bosses"])
check("three bosses", nb, 3)
th = res["anchor"][(3420, "Tank Hit")]
v, typ, spv, cancel = pr.anchor_verdict(th, nb)
check("Tank Hit maps to its ability by name", (th["ability"], th["how"]), (111, "name"))
check("measured against the begincast (tighter than the cast)", typ, "begincast")
check("Tank Hit: tank and healer pass", v, "tank pass, healer pass")
check("its stops counted", th["stops"], 27)
sw = res["anchor"][(3420, "Swirl")]
v2, _, _, c2 = pr.anchor_verdict(sw, nb)
check("Swirl: 20 stops", sw["stops"], 20)
check("Swirl: a quarter with no cast within 3 s", round(c2, 2), 0.25)
check("Swirl: over 10% with no cast fails both windows", v2, "tank fail, healer fail")
sl = res["anchor"][(3421, "Slam")]
v3, _, sp3, _ = pr.anchor_verdict(sl, nb)
check("Slam spread about 1.5 s", round(sp3, 1), 1.5)
check("Slam: tank fail, healer pass", v3, "tank fail, healer pass")
check("Spit: too few is not yet", pr.anchor_verdict(res["anchor"][(3422, "Spit")], nb)[0], "not yet")
# A bar for two abilities in turn ("Tank Combo": Ravage, then Mutilate).
rv = [20.0 + 60 * j for j in range(11)]
mu = [50.0 + 60 * j for j in range(11)]
combo = sorted([(t - 0.3, "Combo") for t in rv + mu])
rc = pr.analyse([pull(record(3430, "Combo Boss", 1791599500, combo),
                      {801: {"begincast": rv, "cast": []}, 802: {"begincast": mu, "cast": []},
                       803: {"begincast": [500.0], "cast": []}},
                      {801: "Ravage", 802: "Mutilate", 803: "Other"})])
cb = rc["anchor"][(3430, "Combo")]
check("a bar for two abilities joins both", sorted([cb["ability"], cb["ability2"]]), [801, 802])
check("and then no stop reads as cancelled", cb["none"], 0)
check("a stray ability does not join", cb["ability2"] in (801, 802), True)
check("one-ability bars stay one", res["anchor"][(3420, "Tank Hit")].get("ability2"), None)
# 19 perfect stops: one short of the minimum, so not yet.
bc19 = [10.0 + 20 * j for j in range(19)]
r19 = pr.analyse([pull(record(3423, "Fourth Boss", 1791599000, [(t - 0.3, "Crush (%d)" % (j + 1)) for j, t in enumerate(bc19)]),
                       {777: {"begincast": bc19, "cast": []}}, {777: "Crush"})])
check("19 perfect stops are not yet", pr.anchor_verdict(r19["anchor"][(3423, "Crush")], 3)[0], "not yet")
# With two bosses only, even Tank Hit is not yet.
check("fewer than 3 bosses: not yet", pr.anchor_verdict(th, 2)[0], "not yet")

print("deaths (C1)")
d_rec = record(3420, "Sszorak", 1791598000, [(30.0, "Tank Hit (1)")],
               msgs=[(38.6, "Pools", 1282487)],
               deaths=[{"rt": 40.0, "mt": 40.1, "cause": "Pools", "id": 1282487,
                        "kb": 1791598040.55}],
               reload=True)
d_log = [{"_t": 40.3, "killingAbilityGameID": 1282487}]
res = pr.analyse([pull(d_rec, {1282487: {"begincast": [], "cast": [38.9]}}, {1282487: "Pools"},
                       deaths=d_log)])
d = res["deaths"][0]
check("the death paired with the log's", d["log"], 40.3)
check("pull clock vs log", round(d["dRt"], 2), 0.0)
check("survival clock vs log", round(d["dMt"], 2), 0.1)
check("the recap's clock, as an offset", round(d["kbOff"], 2), 0.25)
check("the cause-matched tick, seconds before the killing blow", round(d["tickBefore"], 1), 1.4)
verd, missing = pr.death_verdicts(res["deaths"], res["cover"])
check("with one death every passing criterion is not yet", [x[1] for x in verd],
      ["not yet", "not yet", "not yet", "not yet"])
check("the coverage still needed is named", any("of 10 deaths" in m for m in missing), True)
check("DBM is not required (owner amendment)", any("DBM" in m for m in missing), False)
# A failure shows even before coverage: a death 1 s off the log.
bad = record(3420, "Sszorak", 1791598600, [], deaths=[{"rt": 50.0, "mt": 50.0}], capT=30.0, same=False)
res2 = pr.analyse([pull(bad, {}, {}, deaths=[{"_t": 51.3}])])
v4 = dict((x[0][:12], x[1]) for x in pr.death_verdicts(res2["deaths"], res2["cover"])[0])
check("a clock off by a second fails at once", v4["clocks agree"], "fail")
check("a death after the bar cap fails at once", v4["no late deat"], "fail")
check("a death on another pull fails at once", v4["the death sh"], "fail")
# Full coverage, all good: pass.
good = []
for k in range(10):
    mod = "DBM" if k == 9 else "BigWigs"
    r = record(3420, "Sszorak", 1791600000 + k * 600, [],
               msgs=[(38.6, "Pools", 1282487)] if mod == "BigWigs" else [(38.6, "Pools", 0)],
               deaths=[{"rt": 40.0, "mt": 40.1, "cause": "Pools", "id": 1282487}],
               dur=320.0 if k == 0 else 200.0, reload=(k == 1), mod=mod)
    good.append(pull(r, {}, {1282487: "Pools"}, deaths=[{"_t": 40.3, "killingAbilityGameID": 1282487}]))
res3 = pr.analyse(good)
verd3, missing3 = pr.death_verdicts(res3["deaths"], res3["cover"])
check("full coverage, all within: every criterion passes", [x[1] for x in verd3], ["pass"] * 4)
check("nothing missing", missing3, [])
# The same night with BigWigs only: it passes, for BigWigs only.
bw = [dict(g, rec=dict(g["rec"], mod="BigWigs", msgs={"t": [38.6], "text": ["Pools"], "id": [1282487]}))
      for g in good]
res6 = pr.analyse(bw)
verd6, missing6 = pr.death_verdicts(res6["deaths"], res6["cover"])
check("BigWigs only, all within: passes for BigWigs only", [x[1] for x in verd6],
      ["pass (BigWigs only)"] * 4)
check("and nothing is missing", missing6, [])

# The same night with the matching message 4 s before each death: the
# tick criterion fails.
late = []
for g in good:
    r = dict(g["rec"])
    r["msgs"] = {"t": [36.0], "text": ["Pools"], "id": [1282487 if r["mod"] == "BigWigs" else 0]}
    late.append(dict(g, rec=r))
res5 = pr.analyse(late)
verd5 = dict((x[0][:10], x[1]) for x in pr.death_verdicts(res5["deaths"], res5["cover"])[0])
check("ticks 4 s before the killing blow fail the 2 s criterion", verd5["cause-matc"], "fail")

# No evidence is never a fail.
v0, _ = pr.death_verdicts([], {"mods": set(), "long": False, "reloadDeath": False})
check("no deaths at all: every criterion is not yet", [x[1] for x in v0], ["not yet"] * 4)

print("target, withheld, empowered")
own = [{"type": "cast", "abilityGameID": 53600, "_t": t} for t in (1, 2, 3, 4)]
own += [{"type": "empowerend", "abilityGameID": 357208, "_t": 9.0}]
t_rec = record(3420, "Sszorak", 1791605000, [(19.7, "Tank Hit (1)"), (49.7, "Tank Hit (2)")],
               casts=[(0.7, 53600), (1.7, 53600), (2.7, 53600), (8.7, 357208)], taken=[111],
               emp={"start": 1, "stop": 1, "secret": 0, "ids": [[357208, 1]]})
res4 = pr.analyse([pull(t_rec, {111: {"begincast": [20.0, 50.0], "cast": [21.0, 51.0]}},
                        {111: "Tank Hit"}, own=own,
                        taken=[{"abilityGameID": 111, "_t": 21.2}])])
tg = res4["target"][(3420, 111)]
check("the log: you took 1 of 2 casts", (tg["casts"], tg["tookLog"]), (2, 1))
check("the meter lists it", tg["meter"], 1)
check("Shield of the Righteous: 3 in game, 4 in the log", res4["vis"][53600], [3, 4])
check("empowered: the log's release, the cast and the client's release",
      (res4["emp"]["logRelease"][357208], res4["emp"]["addonCasts"][357208],
       res4["emp"]["addonStopIds"][357208]), (1, 1, 1))

print("the report")
text = pr.render(res4, [pull(t_rec, {}, {})], 0)
check("names the sections", all(s in text for s in ("## Clock", "## Anchor", "## Deaths", "## Not measured")), True)
check("lists the spell the game showed fewer of", "| 53600 | 3 | 4 | 75% |" in text, True)
res4["vis"][397374] = [41, 0]
text2 = pr.render(res4, [pull(t_rec, {}, {})], 0)
check("lists an id only the game reported", "| 397374 | 41 | 0 |" in text2, True)
check("never a player name", "Tester" not in text and "player" not in text.lower().replace("players", ""), True)

ab = record(3420, "Sszorak", 1791594000, [])
ab_pull = dict(pull(ab, {}, {}), off=None)
ab_pull["fight"] = {"startTime": 1000.0, "endTime": 1022.0}
check("an aborted encounter is named, not blank",
      "| Sszorak | aborted (22 ms, no casts) |" in pr.render(pr.analyse([]), [ab_pull], 0), True)

print("your last 10 s against the log")
lt = record(3420, "Sszorak", 1791609000, [], casts=[(31.0, 53600), (35.0, 53600), (39.0, 31935), (45.0, 53600)])
lt["items"] = {"t": [38.0], "id": [6262]}
lt["deathsAt"] = [40.0]
own10 = [{"type": "cast", "abilityGameID": 53600, "_t": t + 0.3} for t in (31.0, 35.0, 45.0)]
own10 += [{"type": "cast", "abilityGameID": 31935, "_t": 39.3}, {"type": "cast", "abilityGameID": 6262, "_t": 38.3},
          {"type": "cast", "abilityGameID": 1265991, "_t": 36.3}]   # a triggered id the game never records
r10 = pr.analyse([pull(lt, {}, {}, own=own10)])["last10"]
check("one death checked", len(r10), 1)
check("game and log agree, the triggered id set aside", (r10[0]["game"], r10[0]["log"], r10[0]["diff"]), (4, 4, []))
check("the Healthstone counted as an item", r10[0]["items"], 1)
lt2 = dict(lt, casts={"t": [31.0, 35.0, 50.0], "id": [53600, 53600, 31935]})
r11 = pr.analyse([pull(lt2, {}, {}, own=own10)])["last10"]
check("a cast the game missed is a difference", r11[0]["diff"], [(31935, 0, 1)])
edge = dict(lt, casts={"t": [30.1, 35.0, 39.0], "id": [53600, 53600, 31935]})
own_edge = [e for e in own10 if not (e["abilityGameID"] == 53600 and e["_t"] == 31.3)]
r12 = pr.analyse([pull(edge, {}, {}, own=own_edge)])["last10"]
check("a cast within 0.3 s of the window's start is an edge, not a difference", r12[0]["diff"], [])

print("PROBE REPORT TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
