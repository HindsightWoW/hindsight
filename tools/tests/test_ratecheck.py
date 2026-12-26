#!/usr/bin/env python3
"""Is a spell's casting rate fair to compare on this boss? (screenshot fix 7, Dec 26)

tools/ratecheck.py holds each top player's log out, builds the 8 in 10
range from the others as the build does, and judges the held-out log by the
addon's rule. These tests pin its rules on small made-up logs; then, when
the November cache is on this machine (offline: a file read), check that
the shipped class file carries exactly what the method gives, on raid
bosses only.
"""
import json
import os
import re
import sys
from pathlib import Path

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402
import ratecheck as R  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


SID = 366155
MED, DIST = bf.cpm_medians, bf.cpm_dist


def bundle(rates, dur=420.0, diff="mythic", eid="3492", spec="Evoker:Preservation"):
    return {"__acc_" + eid: {spec: {"difficulty": diff, "parses": [
        {"cpm": {str(SID): r}, "dur": dur} for r in rates]}}}


print("1. the addon's rule, on one row")
check("8 casts over 7:00 against 0.79 to 1.61: inside", R.side(8 / 7.0, 7.0, 0.79, 1.61) == "inside")
check("2 casts over 7:00: below ((2 + 1) / 7 < 0.79)", R.side(2 / 7.0, 7.0, 0.79, 1.61) == "below")
check("14 casts over 7:00: above ((14 - 1) / 7 > 1.61)", R.side(14 / 7.0, 7.0, 0.79, 1.61) == "above")

print("2. a field that agrees: compared")
tight = [1.2, 1.21, 1.19, 1.2, 1.22, 1.18, 1.2, 1.21, 1.19, 1.2]
got = R.build(bundle(tight), MED, DIST, check=[SID])
check("ten logs within 0.04 a minute: compared", got == {"3492": {"Evoker:Preservation": {SID: True}}}, got)

print("3. a field where more than 1 in 10 would be told wrongly: left to the fight")
wide = [0.3, 0.5, 1.0, 1.2, 1.4, 1.6, 1.8, 2.4, 2.9, 1.1]
got = R.build(bundle(wide), MED, DIST, check=[SID])
check("ten logs from 0.3 to 2.9 a minute: left to the fight", got == {"3492": {"Evoker:Preservation": {SID: False}}}, got)
w, j = R.told_wrongly([(r, 7.0) for r in wide], SID, MED, DIST)
check("and the count behind it is over 1 in 10", j == 10 and w > 1, (w, j))

print("4. what isn't judged")
check("five casters: not judged", R.build(bundle(tight[:5] + [0, 0, 0]), MED, DIST, check=[SID]) == {})
check("not Mythic or Heroic (a key's logs): not judged", R.build(bundle(tight, diff="mythic+"), MED, DIST, check=[SID]) == {})
check("no spells to check: nothing", R.build(bundle(tight), MED, DIST, check=[]) == {})

print("5. the list it checks is GameLists' rateCheck")
addon = os.environ.get("HINDSIGHT_DIR") or str(R.gamelists.ADDON)
check("Reversion and Echo", R.ids(addon) == [366155, 364343], R.ids(addon))

print("6. the shipped data: what the method gives, raid bosses only")
cache = Path(os.path.expanduser("~")) / ".blueprint_cache" / "build_25_1_25c277f785.json"
f = Path(addon) / "SpecData_EVOKER.lua"
if not cache.exists() or not f.exists():
    print("  skip: no November cache or class file on this machine")
else:
    d = json.loads(cache.read_text(encoding="utf-8"))
    want = R.build(d, MED, DIST, check=R.ids(addon))
    text = f.read_text(encoding="utf-8")
    shipped = re.findall(r'rateFair"\]=\{([^}]*)\}', text)
    n_want = sum(len(v) for e in want.values() for v in e.values())
    n_ship = sum(len(re.findall(r'\["\d+"\]=(?:true|false)', s)) for s in shipped)
    check("the shipped entries are the method's (%d)" % n_want, n_ship == n_want, (n_ship, n_want))
    pres = {e: v.get("Evoker:Preservation") for e, v in want.items()}
    check("Ula'tek (3492): Reversion and Echo left to the fight",
          pres.get("3492") == {366155: False, 364343: False}, pres.get("3492"))
    passed = sorted(e for e, v in pres.items() if (v or {}).get(366155))
    check("Reversion compared on 3 bosses: 3421, 3445, 3497", passed == ["3421", "3445", "3497"], passed)
    check("Echo compared on none", not any((v or {}).get(364343) for v in pres.values()))

print("test_ratecheck: %s" % ("all passed" if failed == 0 else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
