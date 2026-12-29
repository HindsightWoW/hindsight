"""The cooldown timeline's rows (PLAN-2.0 task 12d, part 2).

tools/cdrows.py gives each spec the buttons the Deep dive timeline draws a
row for: the cooldowns, defensives and mitigation buttons its spec file
lists (spec_research.kind_of), with the measured cooldown and, once the
cache has buff bars (buffbars.py), how long the buff is up. These tests pin
its rules on a small made-up cache; then, when the Dec 28 cache is on
this machine (offline: a file read), check that the shipped class files
carry exactly what the method gives, on raid bosses only.
"""
import json
import os
import re
import sys
from pathlib import Path

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import cdrows as C
import gamelists  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


SCALES, REWIND, STASIS, RELEASE, BRONZE = 363916, 363534, 370537, 370564, 381748
BIG, ROT, AURA = 999001, 999002, 999363
SPEC = "Evoker:Preservation"


def life(presses, bars=None):
    """encode_life's form from {sid: [seconds]}, with buffbars' own bars"""
    ev = sorted((t, sid) for sid, ts in presses.items() for t in ts)
    ids, idx, toks, prev = [], {}, [], 0
    for t, sid in ev:
        if sid not in idx:
            idx[sid] = len(ids)
            ids.append(sid)
        ms = int(round(t * 1000))
        toks.append("c%d:%d" % (idx[sid], ms - prev))
        prev = ms
    out = {"v": 1, "ids": ids, "ev": " ".join(toks)}
    if bars is not None:
        out["buffs"] = {"v": 2, "own": {str(k): v for k, v in bars.items()}, "ext": {}}
    return out


def cache(n=12, with_bars=False):
    presses = {
        SCALES: [40.0, 160.0],               # a class defensive, twice
        REWIND: [100.0],                     # a raid cooldown, once
        STASIS: [30.0, 130.0, 230.0],        # pressed every 100 s
        RELEASE: [35.0, 135.0, 235.0],       # its release: drawn as the press
        BIG: [10.0, 100.0, 190.0],           # on no list, 90 s apart: a healing cooldown
        ROT: [2.0 * k for k in range(1, 140)],   # a rotation spell
        BRONZE: [5.0, 75.0, 145.0, 215.0],   # can't be pressed (GameLists' cantPress)
    }
    bars = None
    if with_bars:
        bars = {SCALES: [[40000, 52000, 0], [160000, 163000, 1]],   # the second broke early
                AURA: [[100200, 105200, 0]]}                        # Rewind's buff, another id
    parses = [{"dur": 300.0, "life": life(presses, bars)} for _ in range(n)]
    return {"9001": {"__kind": "raid", "__name": "Made-up Boss", SPEC: {"role": "healer"}},
            "__acc_9001": {SPEC: {"difficulty": "mythic", "parses": parses}}}


print("1. the rows: the spec file's kinds, its cut, and what is left out")
out = C.build(cache())
rows = out.get(SPEC) or []
ids = [r[0] for r in rows]
kinds = {r[0]: r[2] for r in rows}
check("a class defensive is a row", kinds.get(SCALES) == "def", kinds)
check("a raid cooldown is a row", kinds.get(REWIND) == "raid", kinds)
check("a 90 s spell on no list is a healer's healing cooldown", kinds.get(BIG) == "heal", kinds)
check("Stasis is a row", STASIS in kinds, kinds)
check("its release isn't: drawn as its press", RELEASE not in kinds, ids)
check("a rotation spell isn't", ROT not in kinds, ids)
check("one that can't be pressed isn't (cantPress)", BRONZE not in kinds, ids)
check("in the spec file's kind order", [kinds[i] for i in ids] == sorted((kinds[i] for i in ids),
      key=lambda k: list(C.KINDS.values()).index(k)), [kinds[i] for i in ids])
cd = {r[0]: r[1] for r in rows}
check("the measured cooldown: Stasis 100 s, the healing cooldown 90 s", cd.get(STASIS) == 100 and cd.get(BIG) == 90, cd)
check("too few gaps to measure: 0", cd.get(REWIND) == 0, cd)
check("no bars in the cache: no active time", all(len(r) == 3 for r in rows), rows)

print("2. the active time, from buff bars")
rows = C.build(cache(with_bars=True)).get(SPEC) or []
act = {r[0]: (r[3] if len(r) > 3 else None) for r in rows}
check("its own aura: 12.0 s, the early one left out", act.get(SCALES) == 12.0, act)
check("another aura starting within 1 s of every press: 5.0 s", act.get(REWIND) == 5.0, act)
check("no bars for it: none", act.get(STASIS) is None, act)
few = C.build(cache(n=4, with_bars=True)).get(SPEC) or []
check("fewer than 5 bars: none", all(len(r) == 3 for r in few if r[0] == SCALES), few)
# an aura starting with only half the presses isn't its buff
logs = [({REWIND: [100.0, 200.0]}, {AURA: [(100.2, 105.2, False)]}) for _ in range(10)]
check("an aura on 1 of 2 presses isn't its buff", C.active_time(logs, REWIND) is None)
logs = [({REWIND: [100.0, 200.0]}, {AURA: [(100.2, 105.2, False), (200.5, 205.5, False)]}) for _ in range(10)]
check("on every press it is", C.active_time(logs, REWIND) == 5.0, C.active_time(logs, REWIND))
check("a bar starting before the press doesn't count", C.active_time(
    [({REWIND: [100.0]}, {AURA: [(99.0, 104.0, False)]}) for _ in range(10)], REWIND) is None)
# a press while the buff is up refreshes it: one bar (buffbars.py), longer
# than one press lasts, so it isn't measured (Dec 26: the addon's uptime
# counts this length per press)
logs = [({SCALES: [100.0, 104.0, 200.0]}, {SCALES: [(100.0, 112.0, False), (200.0, 206.0, False)]})
        for _ in range(10)]
check("a refreshed bar is left out: one press lasts 6.0 s", C.active_time(logs, SCALES) == 6.0,
      C.active_time(logs, SCALES))
logs = [({SCALES: [100.0, 104.0]}, {SCALES: [(100.0, 112.0, False)]}) for _ in range(10)]
check("only refreshed bars: none", C.active_time(logs, SCALES) is None, C.active_time(logs, SCALES))

# a button's other id (GameLists' sameButton, follow-up 3): its presses count
# as the button's, for the active time too
# (its buff under another id, so a bar counts only after a press)
logs = [({SCALES: [100.0]}, {AURA: [(100.2, 106.2, False), (200.2, 206.2, False)]}) for _ in range(3)]
check("no other id: the logs as they are", C.merged(logs, SCALES, []) is logs)
logs2 = [({SCALES: [100.0], 999777: [200.0]}, b) for _p, b in logs]
check("the other id's presses join the button's, in order",
      [pr[SCALES] for pr, _b in C.merged(logs2, SCALES, [999777])] == [[100.0, 200.0]] * 3)
check("so both bars count: 6 bars, 6.0 s", C.active_time(C.merged(logs2, SCALES, [999777]), SCALES) == 6.0,
      C.active_time(C.merged(logs2, SCALES, [999777]), SCALES))
check("without it, 3 bars: none", C.active_time(logs2, SCALES) is None, C.active_time(logs2, SCALES))

import split_specdata as SPL  # noqa: E402


def shipped_checks(d, want, part, label):
    """The rows in one part (0 Mythic, 1 Heroic) of the class files against one cache's method."""
    got = {}
    for f in sorted(addon.glob("SpecData_*.lua")):
        if f.name == "SpecData_Shared.lua":
            continue
        txt = SPL.class_parts(f.read_text(encoding="utf-8"))[part]
        for m in re.finditer(r'by\["(\d+)"\]\["([^"]+)"\] = \{', txt):
            j = txt.find('["cdRows"]=', m.end())
            nxt = txt.find('by["', m.end())
            if j < 0 or (0 <= nxt < j):
                continue
            k, depth = j + len('["cdRows"]='), 0
            for e in range(k, len(txt)):
                depth += {"{": 1, "}": -1}.get(txt[e], 0)
                if depth == 0:
                    break
            body = txt[k:e + 1]
            # REWRITTEN (owner, Dec 28): read the four-part rows too ({id, cd,
            # kind, active time}); the three-part pattern skipped every row with
            # an active time, so "exactly the method's rows" compared a part
            vals = [[int(a), int(b), c] + ([float(x)] if x else [])
                    for a, b, c, x in re.findall(r'\{(\d+),(\d+),"(\w+)"(?:,([0-9.]+))?\}', body)]
            got.setdefault(m.group(2), set()).add(json.dumps(vals))
    check(label + "the class files carry rows for every spec", set(got) == set(want), sorted(set(got) ^ set(want)))
    check(label + "the same rows on every boss", all(len(v) == 1 for v in got.values()), [k for k, v in got.items() if len(v) > 1])
    check(label + "exactly the method's rows", all(json.loads(next(iter(got[s]))) == want[s] for s in got if s in want),
          [s for s in got if s in want and json.loads(next(iter(got[s]))) != want[s]][:3])
    keys = [k for k in d if str(k).startswith("__acc_") and str(k)[6:] in d
            and d[str(k)[6:]].get("__kind") != "raid"]
    shipped_on_key = False
    for f in sorted(addon.glob("SpecData_*.lua")):
        txt = SPL.class_parts(f.read_text(encoding="utf-8"))[part]
        for k in keys:
            i = txt.find('by["%s"]' % k[6:])
            j = txt.find('by["', i + 5) if i >= 0 else -1
            if i >= 0 and '["cdRows"]' in txt[i:j if j > 0 else None]:
                shipped_on_key = True
    check(label + "raid bosses only: no key carries rows", not shipped_on_key)


print("3. the shipped class files against the Dec 28 cache")
# REWRITTEN (owner, Dec 28): was the November cache, build_25_1_25c277f785.json.
# The shipped data is re-emitted from the Dec 28 Mythic build's cache now
# (--recount-from-cache), so its checks read that cache
cpath = Path.home() / ".blueprint_cache" / "build_25_1_e8cb80b86b.json"
addon = Path(os.environ.get("HINDSIGHT_DIR") or C.ADDON)
if not cpath.exists():
    print("  skip the Dec 28 cache is not on this machine")
else:
    d = json.load(open(cpath, encoding="utf-8"))
    want = C.build(d)
    check("every spec has rows", len(want) == 40, len(want))
    # REWRITTEN (owner, Dec 28): was "the November cache has no bars: no active
    # time yet" (every row three parts). The Dec 28 build carries buff bars: a
    # row's fourth part is its active time, as the build's log counts them
    check("the Dec 28 cache has bars: 170 of 227 rows carry an active time",
          sum(1 for v in want.values() for r in v if len(r) == 4) == 170
          and sum(len(v) for v in want.values()) == 227,
          (sum(1 for v in want.values() for r in v if len(r) == 4), sum(len(v) for v in want.values())))
    pres = [r[0] for r in want.get(SPEC, [])]
    # screenshot fix 3 (Dec 26): Dream Breath's 355941 is Stasis letting out
    # a Dream Breath already pressed (GameLists' storedRelease): not a row.
    # This check listed it first, as the spec file's seven.
    check("Preservation: its spec file's six, without the stored release 355941",
          pres == [STASIS, 370553, SCALES, REWIND, 374227, 357170], pres)
    check("the stored release is in GameLists, and on no spec's rows",
          355941 in (gamelists.load(addon).get("storedRelease") or {})
          and all(r[0] != 355941 for v in want.values() for r in v))
    pw = [r[0] for r in want.get("Warrior:Protection", [])]
    # REWRITTEN (owner, Dec 27, after 804b4f4: rows that aren't cooldowns,
    # and utility, leave the timeline): Wrecking Throw, Defensive Stance
    # and Intervene (GameLists' notTimed) are gone, so 12 rows are now 9
    check("Protection: Shield Charge is one row, 385952 (sameButton, follow-up 3)", 385952 in pw and 385954 not in pw
          and len(pw) == 9, pw)
    check("Protection: no Wrecking Throw, Defensive Stance or Intervene",
          not ({384110, 386208, 3411} & set(pw)), pw)
    pwk = {r[0]: r[2] for r in want.get("Warrior:Protection", [])}
    check("Protection: Avatar and Shield Charge are its burst (GameLists' tankBurst)",
          pwk.get(107574) == "burst" and pwk.get(385952) == "burst", pwk)
    nt = gamelists.load(addon).get("notTimed") or {}
    check("no spec's rows hold a notTimed spell", all(r[0] not in nt for v in want.values() for r in v),
          [(k, r[0]) for k, v in want.items() for r in v if r[0] in nt])
    shipped_checks(d, want, 0, "")
# ADDED (owner, Dec 29): the class files carry a Heroic section too, from the
# Dec 28 Heroic build's cache; each difficulty is counted against its own
hpath = Path.home() / ".blueprint_cache" / "build_25_1_773c6247a6.json"
if not hpath.exists():
    print("  skip the Dec 28 Heroic cache is not on this machine")
else:
    print("4. the class files' Heroic sections against the Dec 28 Heroic cache")
    hd = json.load(open(hpath, encoding="utf-8"))
    shipped_checks(hd, C.build(hd), 1, "Heroic: ")

print("test_cdrows: %s" % ("PASSED" if not failed else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
