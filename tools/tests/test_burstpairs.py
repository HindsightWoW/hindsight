"""Burst alignment for damage dealers (spec research, Dec 25).

tools/burstpairs.py keeps, for each damage spec, two cooldowns top players
press together (6 in 10 of A's presses with B within 5 s, three times
chance, never within 0.3 s) and the limit past which a pull is told they
drifted apart, held to 1 in 10 top players told wrongly. These tests pin
its rules on small made-up logs; then, when the Dec 28 cache is on this
machine (offline: a file read), check that the shipped class files carry
exactly what the method gives, and that the held-out rate holds.
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import burstpairs as B  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


A, Bs, C = 1001, 1002, 1003


def log(a, b, end=300.0, c=None):
    pr = {A: list(a), Bs: list(b)}
    if c:
        pr[C] = list(c)
    return (end, pr)


print("1. together: of A's presses, B within 5 s, against chance")
t = B.together([log([20, 140], [22, 141])], A, Bs)
check("both presses of A have B within 5 s", t["rate"] == 1.0 and t["presses"] == 2, t)
check("chance: B's 2 presses over 300 s, 10 s each: 1 in 15", abs(t["chance"] - 2 * 10 / 300.0) < 1e-9, t)
check("the typical gap", t["dt"] == 1.5, t)

print("2. drift on a pull: A's press furthest from B, with time left after it")
check("aligned: 2 s", B.drift(300, {A: [20, 140], Bs: [22, 141]}, A, Bs, 10) == 2)
check("the second press 40 s apart: 40 s", B.drift(300, {A: [20, 140], Bs: [22, 180]}, A, Bs, 10) == 40)
check("a press of A within the limit of the end isn't judged",
      B.drift(150, {A: [20, 145], Bs: [22]}, A, Bs, 10) == 2)
check("B never pressed: not judged", B.drift(300, {A: [20]}, A, Bs, 10) is None)

print("3. the limit: the smallest at which 1 in 10 or fewer are told")
logs = [log([20, 140], [22, 141]) for _ in range(18)] + [log([20, 140], [22, 152]) for _ in range(2)]
check("2 of 20 drift 12 s: 2 in 20 is 1 in 10, so 5 s", B.pick_limit(logs, A, Bs) == 5,
      B.pick_limit(logs, A, Bs))
logs = [log([20, 140], [22, 141]) for _ in range(17)] + [log([20, 140], [22, 152]) for _ in range(3)]
check("3 of 20 drift 12 s: 15 s", B.pick_limit(logs, A, Bs) == 15, B.pick_limit(logs, A, Bs))
logs = [log([20, 140], [22, 141]) for _ in range(5)] + [log([20, 140], [22, 200]) for _ in range(15)]
check("most drift a minute: no limit", B.pick_limit(logs, A, Bs) is None)
n, w = B.held_out([log([20, 140], [22, 141]) for _ in range(20)], A, Bs)
check("held out: 20 judged, none told wrongly", (n, w) == (20, 0), (n, w))

print("4. kept pairs: far more than chance, never one press")


def many(n, a, b, end=300.0, c=None):
    return [log(a, b, end, c) for _ in range(n)]


logs = many(25, [20, 140, 260], [22, 141, 262])
kept = B.spec_pairs(logs, set())
check("pressed together every time: kept, A with B, limit 5 s",
      [(x, y, lim) for x, y, lim, _t in kept] == [(A, Bs, 5)], [(x, y, lim) for x, y, lim, _t in kept])
logs = many(25, [20, 140, 260], [20.2, 140.2, 260.2])
check("0.2 s apart: one press or a macro, not kept", B.spec_pairs(logs, set()) == [])
logs = many(25, [20, 140, 260], [80, 200])
check("never together: not kept", B.spec_pairs(logs, set()) == [])
logs = many(25, [20, 140, 260], [22, 141, 262])
check("a spell left out (a defensive, an item): not kept", B.spec_pairs(logs, {Bs}) == [])
check("two ids with one name: not kept", B.spec_pairs(logs, set(), {A: "X", Bs: "X"}) == [])

print("5. build: damage specs' raid profiles, with the difficulty")


def life(pr):
    ev = sorted((t, sid) for sid, ts in pr.items() for t in ts)
    ids = sorted(pr)
    toks, prev = [], 0
    for t, sid in ev:
        ms = int(round(t * 1000))
        toks.append("c%d:%d" % (ids.index(sid), ms - prev))
        prev = ms
    return {"v": 1, "ids": ids, "ev": " ".join(toks)}


rows = [{"life": life({A: [20, 140, 260], Bs: [22, 141, 262]}), "dur": 300.0}] * 25
multi = {"__acc_3492": {"Warrior:Fury": {"parses": rows, "difficulty": "mythic", "role": "dps"},
                        "Warrior:Protection": {"parses": rows, "difficulty": "mythic", "role": "tank"}},
         "3492": {"Warrior:Fury": {}, "Warrior:Protection": {}}}
out, rep = B.build(multi, names={})
check("the damage spec only: its pair and difficulty",
      out == {"3492": {"Warrior:Fury": {"p": [[A, Bs, 5]], "diff": "mythic"}}}, out)
multi["3492"]["Warrior:Fury"] = {"castLinks": {"triggered": [Bs]}}
out, _rep = B.build(multi, names={})
check("a spell the build marks as triggered: no pair", out == {}, out)

# ---------------------------------------------------------------- the real build
# REWRITTEN (owner, Dec 28): was the November cache, build_25_1_25c277f785.json.
# The shipped data is re-emitted from the Dec 28 Mythic build's cache now
# (--recount-from-cache), so its checks read that cache
CACHE = os.path.expanduser(r"~/.blueprint_cache/build_25_1_e8cb80b86b.json")
# ADDED (owner, Dec 29): the class files carry a Heroic section too, from the
# Dec 28 Heroic build's cache; each difficulty is counted against its own
HEROIC_CACHE = os.path.expanduser(r"~/.blueprint_cache/build_25_1_773c6247a6.json")
ADDON = os.environ.get("HINDSIGHT_DIR") or os.path.join(HERE, "..", "addon", "Hindsight")
import split_specdata as SPL  # noqa: E402


def real_build(b, part, label):
    """One difficulty's cache against its part (0 Mythic, 1 Heroic) of the class files."""
    real, rep = B.build(b)
    for spec, kept in rep.items():
        for x, y, lim, t in kept:
            if not (t["wrong"] <= B.FAIR * t["heard"]):
                check("%s%s: held out 1 in 10 or fewer" % (label, spec), False, (t["wrong"], t["heard"]))
    check(label + "every kept pair: 1 in 10 top players or fewer told wrongly, held out",
          all(t["wrong"] <= B.FAIR * t["heard"] for kept in rep.values() for _x, _y, _l, t in kept))
    check(label + "never two presses 0.3 s apart or less",
          all(t["dt"] > B.MACRO for kept in rep.values() for _x, _y, _l, t in kept))
    shipped = {}
    pat = re.compile(r'by\["(\d+)"\]\["([^"]+)"\] = \{[^\n]*?\["burstPairs"\]=\{((?:\{\d+,\d+,\d+\},?)+)\}')
    for fn in sorted(os.listdir(ADDON)):
        if not re.match(r"SpecData_[A-Z]+\.lua$", fn):
            continue
        text = SPL.class_parts(open(os.path.join(ADDON, fn), encoding="utf-8").read())[part]
        for m in pat.finditer(text):
            shipped[(m.group(1), m.group(2))] = [[int(v) for v in x] for x in re.findall(r"\{(\d+),(\d+),(\d+)\}", m.group(3))]
    raid = {str(e) for e in b if not str(e).startswith("__") and (b[e] or {}).get("__kind", "raid") == "raid"}
    want = {(e, sp): v["p"] for e, specs in real.items() if e in raid for sp, v in specs.items()}
    check(label + "the class files carry exactly the method's burstPairs, on every raid profile and nowhere else",
          shipped == want, (len(shipped), len(want)))


if os.path.exists(CACHE):
    print("6. the Dec 28 cache (offline)")
    b = json.load(open(CACHE, encoding="utf-8"))
    real_build(b.get("bundle", b), 0, "")
else:
    print("6. the Dec 28 cache is not on this machine: skipped")
if os.path.exists(HEROIC_CACHE):
    print("7. the Dec 28 Heroic cache (offline): the class files' Heroic sections")
    hb = json.load(open(HEROIC_CACHE, encoding="utf-8"))
    real_build(hb.get("bundle", hb), 1, "Heroic: ")
else:
    print("7. the Dec 28 Heroic cache is not on this machine: skipped")

print("\n%s" % ("BURSTPAIRS TESTS PASSED" if failed == 0 else "BURSTPAIRS TESTS FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
