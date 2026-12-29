#!/usr/bin/env python3
"""Is a spell's casting rate fair to compare on this boss? (screenshot fix 7, Dec 26)

tools/ratecheck.py holds each top player's log out, builds the 8 in 10
range from the others as the build does, and judges the held-out log by the
addon's rule. These tests pin its rules on small made-up logs; then, when
the Dec 28 cache is on this machine (offline: a file read), check that
the shipped class file carries exactly what the method gives, on raid
bosses only.

Follow-up 1 (Dec 26, owner): one bar per kind of claim. A cast rate is
compared when at most 2 in 10 top players would be told wrongly (the 8 in
10 the range shows; fix 7 used 1 in 10), every cast-rate row is checked
(fix 7 checked GameLists' rateCheck, Reversion and Echo), per use where the
addon counts in uses, and per hero tree. The potion line takes the same
bar. Sections 2 to 7 were rewritten for that; every count is still pinned.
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

print("3. the bar: at most 2 in 10 told wrongly (follow-up 1; was 1 in 10)")
wide = [0.3, 0.5, 1.0, 1.2, 1.4, 1.6, 1.8, 2.4, 2.9, 1.1]
got = R.build(bundle(wide), MED, DIST, check=[SID])
check("ten logs from 0.3 to 2.9 a minute: left to the fight", got == {"3492": {"Evoker:Preservation": {SID: False}}}, got)
w, j = R.told_wrongly([(r, 7.0) for r in wide], SID, MED, DIST)
check("and the count behind it: 4 of 10", (w, j) == (4, 10), (w, j))
two = tight[:8] + [0.4, 0.4]
check("two slow logs in ten: 2 of 10 told wrongly", R.told_wrongly([(r, 7.0) for r in two], SID, MED, DIST) == (2, 10),
      R.told_wrongly([(r, 7.0) for r in two], SID, MED, DIST))
got = R.build(bundle(two), MED, DIST, check=[SID])
check("2 of 10: compared (1 in 10 would have left it to the fight)",
      got == {"3492": {"Evoker:Preservation": {SID: True}}}, got)
check("the bar is 2 in 10", R.SHARE == 0.20, R.SHARE)

print("3b. a row the addon counts in uses is judged in uses")
check("3 uses over 5:00 against 0.6 a minute: per use, 2 uses is below (2 <= 3 - 1)",
      R.use_side(2 / 5.0, 5.0, 0.6, 0.6) == "below")
check("the same by the per-minute rule: inside ((2 + 1) / 5 is not under 0.6)",
      R.side(2 / 5.0, 5.0, 0.6, 0.6) == "inside")
check("per use, 5 uses is above (5 >= 3 + 1)", R.use_side(5 / 5.0, 5.0, 0.6, 0.6) == "above")
few = [(3 / 5.0, 5.0)] * 9 + [(2 / 5.0, 5.0)]
check("top players use it 3 times a kill: judged in uses, the 2-use log told wrongly (1 of 10)",
      R.told_wrongly(few, SID, MED, DIST) == (1, 10), R.told_wrongly(few, SID, MED, DIST))
many = [(12 / 5.0, 5.0)] * 9 + [(11 / 5.0, 5.0)]
check("12 times a kill: judged per minute, the 11-cast log inside (0 of 10)",
      R.told_wrongly(many, SID, MED, DIST) == (0, 10), R.told_wrongly(many, SID, MED, DIST))
check("the same as a healing cooldown on the timeline: in uses, below (1 of 10)",
      R.told_wrongly(many, SID, MED, DIST, heal=True) == (1, 10), R.told_wrongly(many, SID, MED, DIST, heal=True))

print("4. what isn't judged")
check("five casters: not judged", R.build(bundle(tight[:5] + [0, 0, 0]), MED, DIST, check=[SID]) == {})
check("not Mythic or Heroic (a key's logs): not judged", R.build(bundle(tight, diff="mythic+"), MED, DIST, check=[SID]) == {})
check("no spells to check: nothing", R.build(bundle(tight), MED, DIST, check=[]) == {})

print("5. every row is checked (follow-up 1; was GameLists' rateCheck, Reversion and Echo)")
addon = os.environ.get("HINDSIGHT_DIR") or str(R.gamelists.ADDON)
B2, C2, SITU, DEF = 357208, 361469, 351338, 363916     # Fire Breath, Living Flame, Quell, Obsidian Scales
two_spells = {"__acc_3492": {"Evoker:Preservation": {"difficulty": "mythic", "parses": [
    {"cpm": {str(B2): r, str(C2): w, str(SITU): r, str(DEF): r}, "dur": 420.0} for r, w in zip(tight, wide)]}}}
got = R.build(two_spells, MED, DIST, addon=addon, cdrows={"Evoker:Preservation": [[DEF, 90, "def"]]})
check("both rows with a range judged: a tight one compared, a wide one left to the fight",
      got == {"3492": {"Evoker:Preservation": {B2: True, C2: False}}}, got)
check("not a situational spell (Quell) or a personal defensive on the timeline (Obsidian Scales)",
      SITU not in got["3492"]["Evoker:Preservation"] and DEF not in got["3492"]["Evoker:Preservation"])

print("5b. per hero tree, over that tree's logs")
trees = {"__acc_3492": {"Evoker:Preservation": {"difficulty": "mythic", "heroSubTrees": {"0": 37, "1": 38}, "parses": (
    [{"cpm": {str(SID): r}, "dur": 420.0, "hero": 0} for r in tight]
    + [{"cpm": {str(SID): r}, "dur": 420.0, "hero": 1} for r in wide])}}}
got = R.hero_build(trees, MED, DIST, check=[SID], addon=addon)
check("tree 37's tight logs compared, tree 38's wide ones left to the fight",
      got == {"3492": {"Evoker:Preservation": {37: {SID: True}, 38: {SID: False}}}}, got)
nosub = {"__acc_3492": {"Evoker:Preservation": {"difficulty": "mythic", "parses": [
    {"cpm": {str(SID): r}, "dur": 420.0, "hero": 0} for r in tight]}}}
check("a tree with no subTree: not judged (no bucket to ship it on)",
      R.hero_build(nosub, MED, DIST, check=[SID], addon=addon) == {})

# ADDED (owner, Dec 29): the class files carry a Heroic section too, from the
# Dec 28 Heroic build's cache; each difficulty is counted against its own
import split_specdata as SPL  # noqa: E402
hcache = Path(os.path.expanduser("~")) / ".blueprint_cache" / "build_25_1_773c6247a6.json"


def class_texts(part):
    """One part (0 Mythic, 1 Heroic) of every class file's text."""
    return [SPL.class_parts(cf.read_text(encoding="utf-8"))[part] for cf in Path(addon).glob("SpecData_*.lua")]


def rate_checks(want, hero, part, label):
    """The rateFair entries in one part of the class files are the method's; f_want."""
    n_want = sum(len(v) for e in want.values() for v in e.values())
    n_hero = sum(len(x) for e in hero.values() for v in e.values() for x in v.values())
    n_ship, f_ship = 0, 0
    for txt in class_texts(part):
        for s in re.findall(r'rateFair"\]=\{([^}]*)\}', txt):
            n_ship += len(re.findall(r'\["\d+"\]=(?:true|false)', s))
            f_ship += len(re.findall(r'\["\d+"\]=false', s))
    f_want = sum(1 for e in want.values() for v in e.values() for x in v.values() if not x)
    f_want += sum(1 for e in hero.values() for v in e.values() for t in v.values() for x in t.values() if not x)
    check(label + "the shipped entries are the method's (%d on profiles, %d on hero buckets)" % (n_want, n_hero),
          n_ship == n_want + n_hero, (n_ship, n_want, n_hero))
    check(label + "and as many left to the fight (%d)" % f_want, f_ship == f_want, (f_ship, f_want))
    return f_want


def use_checks(want, part, label):
    """The useFair entries in one part of the class files are the method's."""
    n_want = sum(len(v) for e in want.values() for v in e.values())
    n_ship = sum(len(re.findall(r'useFair"\]=\{[^}]*"\d+"\]=true', txt)) for txt in class_texts(part))
    check(label + "the shipped entries are the method's (%d)" % n_want, n_ship == n_want, (n_ship, n_want))
    return n_want


print("6. the shipped data: what the method gives, raid bosses only")
# REWRITTEN (owner, Dec 28): was the November cache, build_25_1_25c277f785.json.
# The shipped data is re-emitted from the Dec 28 Mythic build's cache now
# (--recount-from-cache), so its checks read that cache
cache = Path(os.path.expanduser("~")) / ".blueprint_cache" / "build_25_1_e8cb80b86b.json"
f = Path(addon) / "SpecData_EVOKER.lua"
if not cache.exists() or not f.exists():
    print("  skip: no Dec 28 cache or class file on this machine")
else:
    d = json.loads(cache.read_text(encoding="utf-8"))
    # the build recounts every log's casts from its cached lifecycle first
    # (--recount-from-cache); judge the same logs it judged
    rc = json.loads(json.dumps(d))
    bf.recount_bundle(rc, rule=True)
    rows = bf.cd_rows(rc)
    want = R.build(rc, MED, DIST, cdrows=rows, addon=addon)
    hero = R.hero_build(rc, MED, DIST, cdrows=rows, addon=addon)
    f_want = rate_checks(want, hero, 0, "")
    # REWRITTEN (owner, Dec 27, after 804b4f4): was 1764. The spells taken
    # off the timeline (GameLists' notTimed: Drain Life, Healing Surge,
    # Defensive Stance and the like) were cdRows "def", which a rate never
    # judges; now they are cast rates, judged like any other.
    # REWRITTEN again (owner, Dec 27, after 3b19d02): was 1784. Innervate on
    # Balance, Feral and Guardian (notTimedFor) left their rows the same way
    f_prof = f_want - sum(1 for e in hero.values() for v in e.values() for t in v.values() for x in t.values() if not x)
    # REWRITTEN (owner, Dec 28): was 1787, on the November cache. The Dec 28
    # build, with a row only for a spell at least half the bucket's logs cast
    # (blueprint_fetch's CPM_MIN_SHARE), leaves 1555 to the fight
    check("1555 rows left to the fight on profiles", f_prof == 1555, f_prof)
    check("400 spec-and-boss pairs judged", sum(len(e) for e in want.values()) == 400, sum(len(e) for e in want.values()))
    pres = {e: v.get("Evoker:Preservation") or {} for e, v in want.items()}
    u = pres.get("3492") or {}
    # REWRITTEN (owner, Dec 28), the November cache's facts, now the Dec 28
    # build's: on Ula'tek Echo and Fire Breath were compared and are left to
    # the fight (held out, more than 2 in 10 top players would be told wrongly);
    # Lightfused Mana Potion was left to the fight and has no row (fewer than
    # half of the 20 top players drink it); Reversion was compared on 7 bosses
    # (3379 3421 3445 3455 3470 3492 3497) and Echo on 6 (3379 3421 3429 3455
    # 3492 3513)
    check("Ula'tek (3492): Reversion compared, Echo left to the fight",
          u.get(366155) is True and u.get(364343) is False, (u.get(366155), u.get(364343)))
    check("Ula'tek: Emerald Blossom compared, Fire Breath left to the fight",
          u.get(355913) is True and u.get(357208) is False, (u.get(355913), u.get(357208)))
    check("Ula'tek: Lightfused Mana Potion has no rate row (fewer than half cast it)",
          u.get(1236648) is None, u.get(1236648))
    passed = sorted(e for e, v in pres.items() if v.get(366155))
    check("Reversion compared on 6 bosses", passed == ["3420", "3421", "3429", "3492", "3497", "3513"], passed)
    passed = sorted(e for e, v in pres.items() if v.get(364343))
    check("Echo compared on 4 bosses", passed == ["3429", "3470", "3497", "3513"], passed)

print("7. consumables: \"Top players use X. You didn't.\" only where it's fair (screenshot fix 13)")
POT = 1236616


def ubundle(used, n=20, spec="Evoker:Preservation", diff="mythic"):
    return {"__acc_3492": {spec: {"difficulty": diff, "parses": [
        {"cpm": ({str(POT): 0.2} if i < used else {}), "dur": 420.0} for i in range(n)]}}}


check("18 of 20 use it (2 told wrongly): said", R.use_build(ubundle(18), check=[POT]) == {"3492": {"Evoker:Preservation": {POT: True}}},
      R.use_build(ubundle(18), check=[POT]))
check("16 of 20 (4 told wrongly): said (2 in 10, follow-up 1; was not said at 1 in 10)",
      R.use_build(ubundle(16), check=[POT]) == {"3492": {"Evoker:Preservation": {POT: True}}})
check("15 of 20: not said (fewer than 8 in 10 use it)", R.use_build(ubundle(15), check=[POT]) == {})
check("10 of 20: not said", R.use_build(ubundle(10), check=[POT]) == {})
check("the count behind 18 of 20: 2 of 20 told wrongly",
      R.use_told_wrongly([True] * 18 + [False] * 2) == (2, 20), R.use_told_wrongly([True] * 18 + [False] * 2))
check("fewer than 10 logs: not judged", R.use_build(ubundle(9, n=9), check=[POT]) == {})
check("a key's logs: not judged", R.use_build(ubundle(20, diff="mythic+"), check=[POT]) == {})
# REWRITTEN (owner, Dec 27, after 804b4f4: "Add Potion of Recklessness to
# GameLists as a potion"): was [1236616, 1236648]
check("the list is GameLists' consumables", R.consumable_ids(addon) == [1236616, 1236648, 1236994], R.consumable_ids(addon))
if cache.exists() and f.exists():
    want = R.use_build(d, check=R.consumable_ids(addon))
    n_want = use_checks(want, 0, "")
    # REWRITTEN (owner, Dec 27, after 804b4f4): was 51 (27 at 1 in 10),
    # all Light's Potential. Potion of Recklessness is a consumable now:
    # its 118 are added, Light's Potential's 51 are as they were
    # REWRITTEN (owner, Dec 28): was 169 (118 Potion of Recklessness, 51
    # Light's Potential), and Light's Potential said for Ula'tek's Preservation,
    # on the November cache. On the Dec 28 build fewer than 16 of Ula'tek's 20
    # top Preservation players drink it, so nothing is said there
    check("153 of them", n_want == 153, n_want)
    nr = sum(1 for e in want.values() for v in e.values() if 1236994 in v)
    nl = sum(1 for e in want.values() for v in e.values() if 1236616 in v)
    check("105 Potion of Recklessness, 48 Light's Potential", nr == 105 and nl == 48, (nr, nl))
    check("Ula'tek's Preservation: no consumable said",
          not (want.get("3492") or {}).get("Evoker:Preservation"), (want.get("3492") or {}).get("Evoker:Preservation"))
    check("Lightfused Mana Potion is said nowhere", not any(1236648 in v for e in want.values() for v in e.values()))

if hcache.exists() and f.exists():
    print("8. the class files' Heroic sections: what the method gives on the Dec 28 Heroic cache")
    hd = json.loads(hcache.read_text(encoding="utf-8"))
    hrc = json.loads(json.dumps(hd))
    bf.recount_bundle(hrc, rule=True)
    hrows = bf.cd_rows(hrc)
    rate_checks(R.build(hrc, MED, DIST, cdrows=hrows, addon=addon),
                R.hero_build(hrc, MED, DIST, cdrows=hrows, addon=addon), 1, "Heroic: ")
    use_checks(R.use_build(hd, check=R.consumable_ids(addon)), 1, "Heroic: ")

print("test_ratecheck: %s" % ("all passed" if failed == 0 else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
