"""When most top players press a defensive (spec research, Dec 25).

tools/bighits.py finds, for each spec, raid boss and defensive on the
addon's lists, the moments where more than half of the top players still
in the fight press that defensive within 3 s. These tests pin its rules on
small made-up logs; then, when the November cache is on this machine
(offline: a file read), check that the shipped class files carry exactly
what the method gives, on raid bosses only.
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import bighits as B  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


SID = 363916


def logs(times_per_log, end=300.0, n=None):
    """[(end, {SID: times})] from a list of press lists"""
    return [(end, {SID: sorted(ts)} if ts else {}) for ts in times_per_log]


print("1. a moment: more than half of those still in the fight, within 3 s")
L = logs([[130.0 + (i % 5 - 2) * 0.5] for i in range(12)] + [[]] * 8)  # 12 of 20 press 2:09 to 2:11
got = B.profile(L, {SID})
check("12 of 20 press near 2:10: one moment at 2:10, 60%", got == {SID: [[130, 60]]}, got)
L = logs([[130.0] for _ in range(10)] + [[]] * 10)
check("10 of 20 (half, not more): no moment", B.profile(L, {SID}) == {}, B.profile(L, {SID}))
L = logs([[130.0 + i] for i in range(12)] + [[]] * 8)                   # spread over 12 s
check("spread over 12 s: no moment", B.profile(L, {SID}) == {}, B.profile(L, {SID}))

print("2. the opener, the logs still in the fight, a timer")
L = logs([[5.0] for _ in range(20)])
check("presses in the first 10 s: no moment", B.profile(L, {SID}) == {})
L = logs([[130.0] for _ in range(9)], end=300.0)
check("fewer than 10 logs: no moment", B.profile(L, {SID}) == {})
L = [(200.0, {SID: [130.0]}) for _ in range(6)] + [(100.0, {}) for _ in range(14)]
check("6 of the 6 still in the fight, but only 6: no moment", B.profile(L, {SID}) == {})
L = [(200.0, {SID: [130.0]}) for _ in range(11)] + [(100.0, {}) for _ in range(9)]
check("11 of the 11 still in the fight (9 ended): a moment at 100%", B.profile(L, {SID}) == {SID: [[130, 100]]},
      B.profile(L, {SID}))
L = logs([[20.0 + 60 * k for k in range(5)] for _ in range(20)])      # every 60 s, every log
check("pressed on its own timer: no moments", B.profile(L, {SID}) == {}, B.profile(L, {SID}))
L = logs([[20.0 + 10 * k for k in range(20)] for _ in range(20)])     # every 10 s: a button
check("a measured cooldown under 25 s: no moments", B.profile(L, {SID}) == {})

print("3. two moments, and peaks closer than 10 s are one")
L = logs([[130.0, 213.0] for _ in range(12)] + [[]] * 8)
check("two moments, in time order", B.profile(L, {SID}) == {SID: [[130, 60], [213, 60]]}, B.profile(L, {SID}))
L = logs([[130.0] for _ in range(12)] + [[137.0] for _ in range(8)])
got = B.profile(L, {SID})
check("2:10 (12 logs) and 2:17 (8): one moment, the stronger", got and len(got[SID]) == 1 and got[SID][0][0] == 130, got)

print("4. build: raid profiles with a difficulty, from __acc_ rows")


def life(ts):
    toks, prev = [], 0
    for t in ts:
        ms = int(round(t * 1000))
        toks.append("c0:%d" % (ms - prev))
        prev = ms
    return {"v": 1, "ids": [SID], "ev": " ".join(toks)}


rows = [{"life": life([130.0]), "dur": 300.0}] * 12 + [{"life": life([250.0]), "dur": 300.0}] * 8
multi = {"__acc_3492": {"Evoker:Preservation": {"parses": rows, "difficulty": "mythic"},
                        "Evoker:Devastation": {"parses": rows}},
         "3492": {"Evoker:Preservation": {}}}
out = B.build(multi, ids={SID}, log=None)
check("one profile: its moment and its difficulty",
      out == {"3492": {"Evoker:Preservation": {"m": {SID: [[130, 60]]}, "diff": "mythic"}}}, out)
check("the addon's lists are read: Obsidian Scales, Rewind and Stoneform are defensives",
      {363916, 363534, 20594} <= B.defensives())

# ---------------------------------------------------------------- the real build
CACHE = os.path.expanduser(r"~/.blueprint_cache/build_25_1_25c277f785.json")
ADDON = os.environ.get("HINDSIGHT_DIR") or os.path.join(HERE, "..", "addon", "Hindsight")
if os.path.exists(CACHE):
    print("5. the November cache (offline)")
    b = json.load(open(CACHE, encoding="utf-8"))
    b = b.get("bundle", b)
    real = B.build(b, log=None)
    shipped = {}
    pat = re.compile(r'by\["(\d+)"\]\["([^"]+)"\] = \{[^\n]*?\["defMoments"\]=(\{.*?\}\}\})')
    for fn in sorted(os.listdir(ADDON)):
        if not re.match(r"SpecData_[A-Z]+\.lua$", fn):
            continue
        text = open(os.path.join(ADDON, fn), encoding="utf-8").read()
        for m in pat.finditer(text):
            got = {}
            for sid, body in re.findall(r'\["(\d+)"\]=\{((?:\{\d+,\d+\},?)+)\}', m.group(3)):
                got[int(sid)] = [[int(a), int(c)] for a, c in re.findall(r"\{(\d+),(\d+)\}", body)]
            shipped[(m.group(1), m.group(2))] = got
    raid = {str(e) for e in b if not str(e).startswith("__") and (b[e] or {}).get("__kind", "raid") == "raid"}
    want = {(e, sp): v["m"] for e, specs in real.items() if e in raid for sp, v in specs.items()}
    check("the class files carry exactly the method's defMoments, on every raid profile and nowhere else",
          shipped == want, (len(shipped), len(want)))
    # the spec file's 2:10 and 3:33 were each run's first second; its middle
    # is a second or so later
    ula = [v.get(363916, []) for (e, sp), v in want.items()
           if sp == "Evoker:Preservation" and (b.get(e) or {}).get("__name") == "Ula'tek"]
    check("Preservation on Ula'tek: Obsidian Scales within 2 s of the spec file's 2:10 and 3:33",
          ula and all(any(abs(t - w) <= 2 for t, _p in ula[0]) for w in (130, 213)), ula)
else:
    print("5. the November cache is not on this machine: skipped")

print("\n%s" % ("BIGHITS TESTS PASSED" if failed == 0 else "BIGHITS TESTS FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
