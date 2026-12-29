"""Top tanks' mitigation uptime, counted the player's way (task 12d
follow-up 1, Dec 26).

In combat the game lists none of the player's buffs, so the addon counts a
tank's uptime from the presses and each button's active time (Rotation.lua
NS.TankUptime). tools/tankup.py counts top tanks the same way, and checks
the count against their logs' real buff bars: a button is judged only where
the two are within 5 points. These tests pin its rules on a small made-up
cache, the shipped form through the build's own emit, and, when the
Dec 28 cache is on this machine (offline: a file read), what it ships:
Guardian's Ironfur, judged; Protection Warrior's Shield Block, not.
"""
import json
import os
import re
import sys
from pathlib import Path

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import tankup as T  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


SB, AURA, OTHER = 2565, 132404, 999555
SPEC = "Warrior:Protection"


def life(presses, bars=None, death=None):
    """encode_life's form from {sid: [seconds]}, with buffbars' own bars (ms)"""
    ev = sorted((t, sid) for sid, ts in presses.items() for t in ts)
    ids, idx, toks, prev = [], {}, [], 0
    for t, sid in ev:
        if sid not in idx:
            idx[sid] = len(ids)
            ids.append(sid)
        ms = int(round(t * 1000))
        toks.append("c%d:%d" % (idx[sid], ms - prev))
        prev = ms
    out = {"v": 1, "ids": ids, "ev": " ".join(toks), "death": death}
    if bars is not None:
        out["buffs"] = {"v": 2, "own": {str(k): v for k, v in bars.items()}, "ext": {}}
    return out


def cache(parses):
    tank = {"samples": len(parses), "mitigation": {str(SB): {"pct": 0.7, "samples": len(parses)}},
            "buttons": {str(SB): [AURA]}}
    return {"9001": {"__kind": "raid", "__name": "Made-up Boss", SPEC: {"role": "tank", "tank": tank}},
            "__acc_9001": {SPEC: {"difficulty": "mythic", "parses": parses}}}


ROWS = {SPEC: [[SB, 0, "mit", 6]]}
# pressed every 10 s, a 6 s buff that restarts: counted and real agree, 60%
EVERY = [10.0 * k for k in range(30)]
RESTART = [{"dur": 300.0, "life": life({SB: EVERY}, {AURA: [[int(t * 1000), int(t * 1000) + 6000, 0] for t in EVERY]})}
           for _ in range(6)]
# pressed in pairs 3 s apart, and the second press EXTENDS the buff to 12 s:
# counted 9 s a pair (30%), the logs 12 s (40%)
PAIRS = [30.0 * k + d for k in range(10) for d in (0.0, 3.0)]
EXTEND = [{"dur": 300.0, "life": life({SB: PAIRS}, {AURA: [[30000 * k, 30000 * k + 12000, 0] for k in range(10)]})}
          for _ in range(6)]

print("1. counting: each press up for its active time, a refresh one bar")
check("presses at 0, 3 and 50, 6 s each: 0-9 and 50-56, 15 s", T.bar_up([0.0, 3.0, 50.0], 6, 100) == 15.0,
      T.bar_up([0.0, 3.0, 50.0], 6, 100))
check("up to the line only", T.bar_up([97.0], 6, 100) == 3.0, T.bar_up([97.0], 6, 100))
check("a press after the line: nothing", T.bar_up([120.0], 6, 100) == 0.0)
check("the logs' bars, overlapping, are one span", T.real_up([(0, 12, False), (10, 20, False), (50, 56, True)], 100)
      == 26.0, T.real_up([(0, 12, False), (10, 20, False), (50, 56, True)], 100))
check("to the death, else the end", T.stop_of({"dur": 300.0, "life": {"death": 120000}}) == 120.0
      and T.stop_of({"dur": 300.0, "life": {"death": None}}) == 300.0)

print("2. the check against the logs, and what ships")
log = []
shipped, checked = T.build(cache(RESTART), ROWS, log=log.append)
c = checked.get(SPEC, {}).get(SB, {})
check("a buff that restarts: counted 60%, the logs 60%, judged", c.get("counted") == 0.6 and c.get("real") == 0.6
      and c.get("judged") is True, c)
check("shipped on the boss: counted 60% over 6 logs",
      shipped.get("9001", {}).get(SPEC, {}).get(SB) == {"counted": 0.6, "countedSamples": 6}, shipped)
check("nothing in the build log", log == [], log)
log = []
shipped, checked = T.build(cache(EXTEND), ROWS, log=log.append)
c = checked.get(SPEC, {}).get(SB, {})
check("a press that extends: counted 30%, the logs 40%, not judged", c.get("counted") == 0.3 and c.get("real") == 0.4
      and c.get("judged") is False, c)
check("nothing ships for it", not shipped, shipped)
check("the build log names it", len(log) == 1 and SPEC in log[0] and str(SB) in log[0] and "refresh" in log[0], log)
log = []
shipped, checked = T.build(cache(RESTART[:4]), ROWS, log=log.append)
check("fewer than 5 logs with bars: not judged, and said", not shipped and checked[SPEC][SB]["judged"] is False
      and "only 4 logs" in (log or [""])[0], log)
# logs without bars count toward what ships, not toward the check
nobars = [{"dur": 300.0, "life": life({SB: EVERY[:15]})} for _ in range(2)]
shipped, _ = T.build(cache(RESTART + nobars), ROWS)
got = shipped.get("9001", {}).get(SPEC, {}).get(SB, {})
check("a log without bars still counts toward what ships: 8 logs, 52.5%",
      got.get("countedSamples") == 8 and got.get("counted") == round((6 * 180 + 2 * 90) / 2400.0, 3), got)
dead = [{"dur": 300.0, "life": life({SB: EVERY}, {AURA: [[int(t * 1000), int(t * 1000) + 6000, 0] for t in EVERY]},
                                    death=100000)} for _ in range(6)]
shipped, _ = T.build(cache(dead), ROWS)
check("counted to the death: 10 presses in 100 s, 60%", shipped["9001"][SPEC][SB]["counted"] == 0.6, shipped)
never = [{"dur": 300.0, "life": life({OTHER: [5.0]}, {AURA: []})} for _ in range(6)]
shipped, checked = T.build(cache(RESTART + never), ROWS)
check("a log where it was never pressed is left out, as the logs' own figure", shipped["9001"][SPEC][SB][
    "countedSamples"] == 6, shipped)
shipped, checked = T.build(cache(RESTART), {SPEC: [[SB, 0, "mit"]]})
check("no active time: nothing counted, nothing checked", not shipped and not checked, (shipped, checked))

print("3. the build's emit puts it on the tank block")
import blueprint_fetch as bf  # noqa: E402
bf._TANK_UP.clear()
real_rows = bf.cd_rows
bf.cd_rows = lambda multi: ROWS
try:
    lua = bf.emit_lua({"__multi": cache(RESTART)})
finally:
    bf.cd_rows = real_rows
    bf._TANK_UP.clear()
m = re.search(r'\["mitigation"\]=\{\["2565"\]=\{([^}]*)\}', re.sub(r"\s+", "", lua))
body = m.group(1) if m else ""
check("the button keeps its logs' figure and gains the counted one",
      '["pct"]=0.7' in body and '["counted"]=0.6' in body and '["countedSamples"]=6' in body, body)
bf.cd_rows = lambda multi: ROWS
try:
    lua = bf.emit_lua({"__multi": cache(EXTEND)})
finally:
    bf.cd_rows = real_rows
    bf._TANK_UP.clear()
check("not judged: no counted figure ships", '["counted"]' not in re.sub(r"\s+", "", lua))

import split_specdata as SPL  # noqa: E402


def shipped_checks(shipped, part, label):
    """The counted figures in one part (0 Mythic, 1 Heroic) of the class files against one cache's method."""
    got = {}
    for f in sorted(addon.glob("SpecData_*.lua")):
        if f.name == "SpecData_Shared.lua":
            continue
        txt = SPL.class_parts(f.read_text(encoding="utf-8"))[part]
        for m in re.finditer(r'by\["(\d+)"\]\["([^"]+)"\] = \{', txt):
            nxt = txt.find('by["', m.end())
            body = txt[m.end():nxt if nxt > 0 else len(txt)]
            for c in re.finditer(r'\["(\d+)"\]=\{\["counted"\]=([0-9.]+),\["countedSamples"\]=(\d+)', body):
                got.setdefault(m.group(1), {}).setdefault(m.group(2), {})[int(c.group(1))] = (
                    round(float(c.group(2)), 3), int(c.group(3)))
    want = {e: {s: {b: (round(x["counted"], 3), x["countedSamples"]) for b, x in bb.items()} for s, bb in v.items()}
            for e, v in shipped.items()}
    check(label + "the class files carry exactly the method's counted figures", got == want,
          (len(got), len(want)))


# REWRITTEN (owner, Dec 28): was "4. the November cache: no buff bars yet, so
# nothing ships". The Dec 28 build carries buff bars and active times: Guardian's
# Ironfur counts within 5 points of its logs and ships, Protection Warrior's
# Shield Block doesn't (37% against 68%: "tank uptime not judged" in its log)
print("4. the Dec 28 cache: Guardian's Ironfur ships, Protection Warrior's Shield Block doesn't")
# REWRITTEN (owner, Dec 28): was the November cache, build_25_1_25c277f785.json.
# The shipped data is re-emitted from the Dec 28 Mythic build's cache now
# (--recount-from-cache), so its checks read that cache
cpath = Path.home() / ".blueprint_cache" / "build_25_1_e8cb80b86b.json"
addon = Path(os.environ.get("HINDSIGHT_DIR") or (Path(HERE).parent / "addon" / "Hindsight"))
if not cpath.exists():
    print("  skip the Dec 28 cache is not on this machine")
else:
    import cdrows  # noqa: E402
    d = json.load(open(cpath, encoding="utf-8"))
    shipped, checked = T.build(d, cdrows.build(d))
    ir = (checked.get("Druid:Guardian") or {}).get(192081) or {}
    check("Guardian's Ironfur: judged, counted within 5 points of its logs over 200 logs",
          ir.get("judged") is True and ir.get("logs") == 200 and abs(ir["counted"] - ir["real"]) <= T.AGREE,
          ir)
    sb = (checked.get("Warrior:Protection") or {}).get(190456) or {}
    check("Protection Warrior's Shield Block: not judged (counted 37% against its logs' 68%)",
          sb.get("judged") is False and round(sb.get("counted", 0), 2) == 0.37 and round(sb.get("real", 0), 2) == 0.68, sb)
    check("only Guardian's Ironfur ships, on 10 bosses",
          sorted({(s, b) for v in shipped.values() for s, bb in v.items() for b in bb}) == [("Druid:Guardian", 192081)]
          and len(shipped) == 10, (len(shipped), sorted({s for v in shipped.values() for s in v})))
    shipped_checks(shipped, 0, "")
# ADDED (owner, Dec 29): the class files carry a Heroic section too, from the
# Dec 28 Heroic build's cache; each difficulty is counted against its own
hpath = Path.home() / ".blueprint_cache" / "build_25_1_773c6247a6.json"
if not hpath.exists():
    print("  skip the Dec 28 Heroic cache is not on this machine")
else:
    import cdrows  # noqa: E402
    print("5. the class files' Heroic sections against the Dec 28 Heroic cache")
    hd = json.load(open(hpath, encoding="utf-8"))
    hshipped, _hchecked = T.build(hd, cdrows.build(hd))
    shipped_checks(hshipped, 1, "Heroic: ")

print("test_tankup: " + ("PASSED" if failed == 0 else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
