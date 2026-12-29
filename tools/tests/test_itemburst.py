"""Potions and on-use trinkets with the player's own cooldowns (owner, Dec 27).

tools/itemburst.py keeps, per spec and raid boss, a potion or an on-use
trinket top players press with one of their burst or healing cooldowns
(the burst-pair rule: 6 in 10 of its presses within 5 s, three times
chance, a limit at which 1 in 10 or fewer drift, held out 1 in 10 or fewer
told wrongly, 10 logs or more with both), a trinket only where 10 of the
boss's logs and half or more pressed it, and a potion before the pull where
9 in 10 drink one. These tests pin its rules on small made-up logs; then,
when the Dec 28 cache is on this machine (offline: a file read), check
that the shipped class files carry exactly what the method gives.
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import burstpairs as bp  # noqa: E402
import gamelists  # noqa: E402
import itemburst as I  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


ADDON = os.environ.get("HINDSIGHT_DIR") or os.path.join(HERE, "..", "addon", "Hindsight")
ITEM, BURST, OTHER, TRINKET = 9101, 9102, 9103, 9104


def log(pr, end=300.0):
    return (end, {k: list(v) for k, v in pr.items()})


def many(n, pr, end=300.0):
    return [log(pr, end) for _ in range(n)]


print("1. the potions: GameLists' and the build's own")
pots = I.potion_ids(ADDON)
gl = gamelists.load(ADDON).get("consumables") or {}
check("every GameLists consumable marked potion is judged as one",
      all(int(k) in pots for k, v in gl.items() if v == "potion"), pots)
check("Light's Potential and Lightfused Mana Potion", 1236616 in pots and 1236648 in pots, pots)
check("Potion of Recklessness is judged as a potion, never a trinket", 1236994 in pots, pots)
# REWRITTEN (owner, Dec 27, after 804b4f4: "Add Potion of Recklessness to
# GameLists as a potion"). Was: GameLists itself is unchanged, Recklessness
# isn't on it (it came from itemburst's own EXTRA_POTIONS, now gone)
check("GameLists lists Potion of Recklessness as a potion",
      gl.get("1236994", gl.get(1236994)) == "potion", gl.get("1236994"))
check("itemburst keeps no potion list of its own", not hasattr(I, "EXTRA_POTIONS"))
check("a health potion, the healthstones and Glide are never trinkets",
      all(i in I.NOT_TRINKETS for i in (6262, 452930, 1295247, 131347, 358733)))

print("2. with a cooldown: the burst-pair rule")
got = I.best_partner(many(20, {ITEM: [20], BURST: [22, 150]}), ITEM, [BURST])
check("pressed 2 s after the cooldown in every log: kept, limit 5 s",
      got is not None and got[0] == BURST and got[1]["limit"] == 5, got)
got = I.best_partner(many(9, {ITEM: [20], BURST: [22, 150]}), ITEM, [BURST])
check("9 logs with both: too few, nothing said", got is None, got)
logs = many(9, {ITEM: [20], BURST: [22, 150]}) + many(11, {BURST: [22, 150]})
check("9 of 20 drink it: a log with no potion is never counted", I.best_partner(logs, ITEM, [BURST]) is None)
got = I.best_partner(many(20, {ITEM: [80], BURST: [22, 150]}), ITEM, [BURST])
check("never within 5 s of the cooldown: nothing said", got is None, got)
logs = many(11, {ITEM: [20], BURST: [22, 150]}) + many(9, {ITEM: [90], BURST: [22, 150]})
got = I.best_partner(logs, ITEM, [BURST])
check("11 of 20 with it, 9 a minute away: under 6 in 10, nothing said", got is None, got)
logs = many(20, {ITEM: [20, 140], BURST: [22, 141], OTHER: [70, 200]})
got = I.best_partner(logs, ITEM, [OTHER, BURST])
check("the cooldown it goes with is the one it's pressed with", got is not None and got[0] == BURST, got)
check("no burst cooldown for the spec: nothing", I.best_partner(logs, ITEM, []) is None)

print("3. before the pull: 9 in 10, held out")
pre = [True] * 18 + [False] * 2
check("18 of 20: the 2 who didn't are told, and 2 in 20 is 1 in 10", I.pre_told_wrongly(pre) == (2, 20),
      I.pre_told_wrongly(pre))
logs = many(18, {ITEM: [-2, 100]}) + many(2, {ITEM: [100]})
check("18 of 20 drink one before the pull: said", I.pre_pot(logs, [ITEM])[0] is True, I.pre_pot(logs, [ITEM]))
logs = many(17, {ITEM: [-2, 100]}) + many(3, {ITEM: [100]})
check("17 of 20: not said", I.pre_pot(logs, [ITEM])[0] is False, I.pre_pot(logs, [ITEM]))
logs = many(9, {ITEM: [-2]})
check("9 logs: too few", I.pre_pot(logs, [ITEM])[0] is False)
check("a press at 0 or later isn't before the pull", I.pre_pot(many(20, {ITEM: [0, 50]}), [ITEM])[0] is False)


print("4. build: per spec and boss, with the difficulty")


def life(pr):
    ev = sorted((t, sid) for sid, ts in pr.items() for t in ts)
    ids = sorted(pr)
    toks, prev = [], 0
    for t, sid in ev:
        ms = int(round(t * 1000))
        toks.append("c%d:%d" % (ids.index(sid), ms - prev))
        prev = ms
    return {"v": 1, "ids": ids, "ev": " ".join(toks)}


def parses(n, pr):
    return [{"life": life(pr), "dur": 300.0}] * n


def bundle(fury, diff="mythic"):
    # the trinket is pressed by three classes, so it is a shared id (an item)
    other = parses(20, {TRINKET: [30], 9200: [10]})
    return {"__acc_3492": {"Warrior:Fury": {"parses": fury, "difficulty": diff, "role": "dps"},
                           "Mage:Fire": {"parses": other, "difficulty": diff, "role": "dps"},
                           "Priest:Shadow": {"parses": other, "difficulty": diff, "role": "dps"}},
            "3492": {"Warrior:Fury": {}, "Mage:Fire": {}, "Priest:Shadow": {}}}


rows = {"Warrior:Fury": [[BURST, 90, "burst"]]}
out, rep = I.build(bundle(parses(20, {TRINKET: [20, 140], BURST: [21, 141]})), rows, addon=ADDON)
check("a trinket 20 of 20 press with the burst: kept as a trinket, with the difficulty",
      out == {"3492": {"Warrior:Fury": {"i": [[TRINKET, BURST, 5, "trinket"]], "diff": "mythic"}}}, out)
fury = parses(10, {TRINKET: [20, 140], BURST: [21, 141]}) + parses(10, {BURST: [21, 141]})
out, rep = I.build(bundle(fury), rows, addon=ADDON)
check("10 of 20 press it: a candidate (the same trinket as at least 10 of 20)",
      TRINKET in rep[("3492", "Warrior:Fury")]["trinkets"], rep)
check("  but held out, each log is judged by the 9 others, too few for a limit: nothing said", out == {}, out)
fury = parses(11, {TRINKET: [20, 140], BURST: [21, 141]}) + parses(9, {BURST: [21, 141]})
out, _rep = I.build(bundle(fury), rows, addon=ADDON)
check("11 of 20 press it with the burst: kept", "3492" in out, out)
fury = parses(9, {TRINKET: [20, 140], BURST: [21, 141]}) + parses(11, {BURST: [21, 141]})
out, rep = I.build(bundle(fury), rows, addon=ADDON)
check("9 of 20 press it: nothing said about it", out == {}, out)
check("  and it isn't even a candidate", TRINKET not in rep[("3492", "Warrior:Fury")]["trinkets"], rep)
fury = parses(12, {TRINKET: [20, 140], BURST: [21, 141]}) + parses(13, {BURST: [21, 141]})
out, _rep = I.build(bundle(fury), rows, addon=ADDON)
check("12 of 25: under half the logs, nothing said", out == {}, out)
out, _rep = I.build(bundle(parses(20, {TRINKET: [20, 140], BURST: [21, 141]})),
                    {"Warrior:Fury": [[BURST, 90, "def"]]}, addon=ADDON)
check("the cooldown is a defensive, not burst or healing: nothing said", out == {}, out)
out, _rep = I.build(bundle(parses(20, {1236994: [20, 140], BURST: [21, 141]})), rows, addon=ADDON)
check("Potion of Recklessness with the burst: kept as a potion",
      out.get("3492", {}).get("Warrior:Fury", {}).get("i") == [[1236994, BURST, 5, "potion"]], out)
out, _rep = I.build(bundle(parses(20, {1236616: [-1, 20], BURST: [21, 141]}), "heroic"), rows, addon=ADDON)
check("a potion before the pull in 20 of 20, on Heroic: said, with Heroic",
      out.get("3492", {}).get("Warrior:Fury", {}).get("pre") is True
      and out["3492"]["Warrior:Fury"]["diff"] == "heroic", out)
b = bundle(parses(20, {TRINKET: [20, 140], BURST: [21, 141]}))
b["3492"]["Warrior:Fury"] = {"castLinks": {"triggered": [TRINKET]}}
out, _rep = I.build(b, rows, addon=ADDON)
check("a spell the build marks as triggered: never a trinket", out == {}, out)
hs = parses(20, {6262: [20, 140], BURST: [21, 141]})
b = {"__acc_3492": {s: {"parses": hs, "difficulty": "mythic", "role": "dps"}
                    for s in ("Warrior:Fury", "Mage:Fire", "Priest:Shadow")}, "3492": {}}
check("a Healthstone pressed with the burst by three classes: never a trinket claim",
      I.build(b, rows, addon=ADDON)[0] == {}, I.build(b, rows, addon=ADDON)[0])
b = bundle(parses(20, {TRINKET: [20, 140], BURST: [21, 141]}), "normal")
check("Normal logs: no raid boss to judge", I.build(b, rows, addon=ADDON)[0] == {})

# ---------------------------------------------------------------- the real build
# REWRITTEN (owner, Dec 28): was the November cache, build_25_1_25c277f785.json.
# The shipped data is re-emitted from the Dec 28 Mythic build's cache now
# (--recount-from-cache), so its checks read that cache
CACHE = os.path.expanduser(r"~/.blueprint_cache/build_25_1_e8cb80b86b.json")
# ADDED (owner, Dec 29): the class files carry a Heroic section too, from the
# Dec 28 Heroic build's cache; each difficulty is counted against its own
HEROIC_CACHE = os.path.expanduser(r"~/.blueprint_cache/build_25_1_773c6247a6.json")
import split_specdata as SPL  # noqa: E402


def real_build(b, part, label):
    """One difficulty's cache against its part (0 Mythic, 1 Heroic) of the class files."""
    import blueprint_fetch as BF
    real, rep = I.build(b, BF.cd_rows(b), addon=ADDON)
    kept = [x["kept"] for r in rep.values() for kind in ("potions", "trinkets") for x in r[kind].values()
            if x["kept"]]
    check(label + "every claim: 1 in 10 top players or fewer told wrongly, held out",
          all(t["wrong"] <= bp.FAIR * t["heard"] for _c, t in kept))
    check(label + "every claim: 10 logs or more pressed both", all(t["users"] >= I.MIN_LOGS for _c, t in kept))
    check(label + "every trinket: 10 logs or more and half the boss's logs pressed it",
          all(x["users"] >= I.MIN_LOGS and x["users"] >= I.TRINKET_SHARE * r["logs"]
              for r in rep.values() for x in r["trinkets"].values()))
    # REWRITTEN (owner, Dec 28): was "the November logs start at the pull".
    # 8 of the Dec 28 cache's 14,400 logs carry casts before it; none makes a claim
    check(label + "no claim before the pull: too few logs carry casts before it",
          not any(s.get("pre") for v in real.values() for s in v.values()))
    check(label + "never a potion called a trinket",
          not any(x[3] == "trinket" and x[0] in pots for v in real.values() for s in v.values() for x in s["i"]))
    shipped = {}
    prof = re.compile(r'by\["(\d+)"\]\["([^"]+)"\] = \{([^\n]*)')
    for fn in sorted(os.listdir(ADDON)):
        if not re.match(r"SpecData_[A-Z]+\.lua$", fn):
            continue
        text = SPL.class_parts(open(os.path.join(ADDON, fn), encoding="utf-8").read())[part]
        for m in prof.finditer(text):
            body = m.group(3)
            ib = re.search(r'\["itemBurst"\]=\{((?:\{\d+,\d+,\d+,"\w+"\},?)+)\}', body)
            d = re.search(r'\["itemBurstDiff"\]="(\w+)"', body)
            pre = '["prePot"]=true' in body
            if ib or d or pre:
                e = {"i": [[int(a), int(c), int(l), k] for a, c, l, k in
                           re.findall(r'\{(\d+),(\d+),(\d+),"(\w+)"\}', ib.group(1))] if ib else [],
                     "diff": d.group(1) if d else None}
                if pre:
                    e["pre"] = True
                shipped[(m.group(1), m.group(2))] = e
    raid = {str(e) for e in b if not str(e).startswith("__") and (b[e] or {}).get("__kind", "raid") == "raid"}
    want = {(e, sp): v for e, specs in real.items() if e in raid for sp, v in specs.items()}
    check(label + "the class files carry exactly the method's itemBurst, on every raid profile and nowhere else",
          shipped == want, (len(shipped), len(want)))


if os.path.exists(CACHE):
    print("5. the Dec 28 cache (offline)")
    b = json.load(open(CACHE, encoding="utf-8"))
    real_build(b.get("bundle", b), 0, "")
else:
    print("5. the Dec 28 cache is not on this machine: skipped")
if os.path.exists(HEROIC_CACHE):
    print("6. the Dec 28 Heroic cache (offline): the class files' Heroic sections")
    hb = json.load(open(HEROIC_CACHE, encoding="utf-8"))
    real_build(hb.get("bundle", hb), 1, "Heroic: ")
else:
    print("6. the Dec 28 Heroic cache is not on this machine: skipped")

print("\n%s" % ("ITEMBURST TESTS PASSED" if failed == 0 else "ITEMBURST TESTS FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
