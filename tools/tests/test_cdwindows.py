"""When top players press their cooldowns (release 2.0, task 12).

tools/cdwindows.py chooses, for each spec and boss, the windows the build
ships. These tests pin its rules on small made-up logs, then, when the
Dec 28 cache is on this machine (offline: a file read), check the real
build: every role, tanks included, tells a top player something wrong on
1 in 10 pulls or fewer, judged on windows chosen without them; and the
shipped class files hold exactly the windows the method keeps.
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import cdwindows as C  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


print("1. a release with no press before it: a press before the pull")
ev = [("c", 370564, 5.0), ("c", 370537, 90.0), ("c", 370564, 110.0)]
check("from the events", C.fold_releases(C.presses(ev), events=ev) == {370537: [C.PRE, 90.0]})
check("from counts (an old pull): more releases than presses",
      C.fold_releases({370537: [90.0]}, counts={370564: 2}) == {370537: [C.PRE, 90.0]})
check("as many releases as presses: none added", C.fold_releases({370537: [90.0]}, counts={370564: 1}) == {370537: [90.0]})
check("a press already before the pull: not added twice",
      C.fold_releases({370537: [-12.0, 90.0]}, counts={370564: 3}) == {370537: [-12.0, 90.0]})

print("2. verdicts: nearest window, 10 s grace, early is fine")
W = {(1, 1): (C.PRE, 9), (1, 2): (90, 110), (1, 3): (180, 200)}
v = C.verdicts(300, {1: [C.PRE, 116, 185]}, W)
check("before the pull: on time", v[(1, 1)] == "on time", v)
check("6 s after the window: on time (grace)", v[(1, 2)] == "on time", v)
v = C.verdicts(300, {1: [116, 185]}, W)
check("a skipped first use: only that one is not used", v == {(1, 1): "not used", (1, 2): "on time", (1, 3): "on time"}, v)
v = C.verdicts(300, {1: [C.PRE, 125, 185]}, W)
check("15 s after: late", v[(1, 2)] == "late", v)
v = C.verdicts(300, {1: [C.PRE, 70, 185]}, W)
check("early", v[(1, 2)] == "early", v)
check("closed after the end: not judged", C.verdicts(105, {1: [C.PRE]}, W) == {(1, 1): "on time"})
check("closed, but the end came before the grace: not judged", (1, 2) not in C.verdicts(115, {1: []}, W))

print("3. choosing: the judged player has no say, and the limit holds")
# 20 logs; spell 1 pressed at 30 s by all, spell 2 all over the place
logs = []
for i in range(20):
    logs.append((300.0, {1: [30.0 + (i % 5)], 2: [10.0 + 13 * i]}))
P = C.Pair(logs)
kept = P.shipped(C.FAIR)
check("the steady cooldown is kept, the scattered one isn't", [r[0] for r in kept] == [1], kept)
check("in whole seconds", kept and kept[0][1:] == [30, 34], kept)
heard, wrong = C.rate(P.held_out(C.FAIR))
check("judged on windows chosen without them: nobody told wrong", heard == 20 and wrong == 0, (heard, wrong))

import split_specdata as SPL  # noqa: E402


def real_build(d, part, label):
    """One difficulty's cache against its part (0 Mythic, 1 Heroic) of the class files."""
    # the method's own lists (blueprint_fetch.cd_window_lists, owner, Dec 27,
    # after 804b4f4): the spells nobody times are skipped, and the trinkets
    # and racials are marked
    import blueprint_fetch as BF  # noqa: E402
    skip, items = BF.cd_window_lists(d)
    skip_for = BF.cd_window_skip_for()
    out, fair = C.build(d, skip=skip, items=items, skip_for=skip_for)
    for role in ("dps", "healer", "tank"):
        heard, wrong, cap = fair[role]
        check(label + "%s: a wrong line on %d of %d pulls (%.1f%%), 1 in 10 or fewer"
              % (role, wrong, heard, 100.0 * wrong / heard), heard > 0 and wrong / heard <= 0.10)
    # a fact of the Mythic cache, not the method: on the Dec 28 Heroic cache
    # tanks meet 1 in 10 at the full limit (checked above, for every role)
    if part == 0:
        check(label + "tanks keep fewer windows to get there (limit %.2f)" % fair["tank"][2], fair["tank"][2] < C.FAIR)
    roles = {}
    for e, ss in out.items():
        for s, v in ss.items():
            roles[v["role"]] = roles.get(v["role"], 0) + 1
    check(label + "every role keeps windows somewhere", all(roles.get(r, 0) > 0 for r in ("dps", "healer", "tank")), roles)
    # the shipped class files hold exactly these windows
    addon = os.environ.get("HINDSIGHT_DIR") or os.path.join(HERE, "..", "addon", "Hindsight")
    shipped = {}
    for f in os.listdir(addon):
        if not re.match(r"SpecData_[A-Z]+\.lua$", f) or f == "SpecData_Shared.lua":
            continue
        shipped[f] = SPL.class_parts(open(os.path.join(addon, f), encoding="utf-8").read())[part]
    want = {(e, s): v for e, ss in out.items() for s, v in ss.items()}
    got = 0
    alltext = "\n".join(shipped.values())
    for (e, s), v in want.items():
        # the split class files' compact form
        line = '["cdWindows"]={' + ",".join("{%d,%d,%d}" % tuple(r) for r in v["w"]) + '}'
        line += ',["cdWindowsDiff"]="%s"' % v["diff"]
        if v.get("items"):
            line += ',["cdWindowsItems"]={' + ",".join(str(i) for i in v["items"]) + '}'
        got += line in alltext
    check(label + "every kept window list is in a class file (%d of %d)" % (got, len(want)), got == len(want))
    check(label + "each with its difficulty", alltext.count('["cdWindowsDiff"]=') == len(want), alltext.count('["cdWindowsDiff"]='))
    check(label + "and its trinkets and racials where it has any",
          alltext.count('["cdWindowsItems"]=') == sum(1 for v in want.values() if v.get("items")),
          alltext.count('["cdWindowsItems"]='))
    check(label + "no window for a spell nobody times, a potion or a second id",
          all(r[0] not in skip for v in want.values() for r in v["w"]))
    check(label + "no Innervate window on Balance, Feral or Guardian (notTimedFor)",
          all(r[0] != 29166 for (e, s), v in want.items() if s in skip_for for r in v["w"]))
    check(label + "the items are window spells, never a skipped one",
          all(set(v.get("items") or ()) <= {r[0] for r in v["w"]} - skip for v in want.values()))


print("4. the real build (Dec 28 cache)")
# REWRITTEN (owner, Dec 28): was the November cache, build_25_1_25c277f785.json.
# The shipped data is re-emitted from the Dec 28 Mythic build's cache now
# (--recount-from-cache), so its checks read that cache
cache = os.path.join(os.path.expanduser("~"), ".blueprint_cache", "build_25_1_e8cb80b86b.json")
if not os.path.exists(cache):
    print("  skip the Dec 28 cache is not on this machine")
else:
    d = json.load(open(cache, encoding="utf-8"))
    d = d.get("bundle", d)
    real_build(d, 0, "")
# ADDED (owner, Dec 29): the class files carry a Heroic section too, from the
# Dec 28 Heroic build's cache; each difficulty is counted against its own
hcache = os.path.join(os.path.expanduser("~"), ".blueprint_cache", "build_25_1_773c6247a6.json")
if not os.path.exists(hcache):
    print("  skip the Dec 28 Heroic cache is not on this machine")
else:
    print("5. the class files' Heroic sections (Dec 28 Heroic cache)")
    hd = json.load(open(hcache, encoding="utf-8"))
    real_build(hd.get("bundle", hd), 1, "Heroic: ")

print("test_cdwindows: %s" % ("PASS" if failed == 0 else "%d FAIL" % failed))
sys.exit(1 if failed else 0)
