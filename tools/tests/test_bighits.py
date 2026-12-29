"""When most top players press a defensive (spec research, Dec 25).

tools/bighits.py finds, for each spec, raid boss and defensive on the
addon's lists, the moments where more than half of the top players still
in the fight press that defensive within 3 s. These tests pin its rules on
small made-up logs; then, when the Dec 28 cache is on this machine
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


# the logs that don't press at the moment press it elsewhere (at 4:10, or
# spread out): a log that never presses it counts against the 1 in 10 rule
# (section 6), not here
OTHER = [250.0]

print("1. a moment: more than half of those still in the fight, within 3 s")
L = logs([[130.0 + (i % 5 - 2) * 0.5] for i in range(12)] + [OTHER] * 8)  # 12 of 20 press 2:09 to 2:11
got = B.profile(L, {SID})
check("12 of 20 press near 2:10: one moment at 2:10, 60%", got == {SID: [[130, 60]]}, got)
L = logs([[130.0] for _ in range(10)] + [OTHER] * 10)
check("10 of 20 (half, not more): no moment", B.profile(L, {SID}) == {}, B.profile(L, {SID}))
L = logs([[130.0 + i] for i in range(12)] + [OTHER] * 8)                # spread over 12 s
check("spread over 12 s: no moment", B.profile(L, {SID}) == {}, B.profile(L, {SID}))

print("2. the opener, the logs still in the fight, a timer")
L = logs([[5.0] for _ in range(20)])
check("presses in the first 10 s: no moment", B.profile(L, {SID}) == {})
L = logs([[130.0] for _ in range(9)], end=300.0)
check("fewer than 10 logs: no moment", B.profile(L, {SID}) == {})
L = [(200.0, {SID: [130.0]}) for _ in range(6)] + [(100.0, {SID: [20.0 + 5 * i]}) for i in range(14)]
check("6 of the 6 still in the fight, but only 6: no moment", B.profile(L, {SID}) == {})
L = [(200.0, {SID: [130.0]}) for _ in range(11)] + [(100.0, {SID: [20.0 + 5 * i]}) for i in range(9)]
check("11 of the 11 still in the fight (9 ended): a moment at 100%", B.profile(L, {SID}) == {SID: [[130, 100]]},
      B.profile(L, {SID}))
L = logs([[20.0 + 60 * k for k in range(5)] for _ in range(20)])      # every 60 s, every log
check("pressed on its own timer: no moments", B.profile(L, {SID}) == {}, B.profile(L, {SID}))
L = logs([[20.0 + 10 * k for k in range(20)] for _ in range(20)])     # every 10 s: a button
check("a measured cooldown under 25 s: no moments", B.profile(L, {SID}) == {})

print("3. two moments, and peaks closer than 10 s are one")
L = logs([[130.0, 213.0] for _ in range(12)] + [OTHER] * 8)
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

print("5. fair: no moments for a defensive more than 1 in 10 top players never press (owner, Dec 25)")
L = logs([[130.0] for _ in range(18)] + [[]] * 2)
check("2 of 20 never press it (1 in 10): its moment stays", B.profile(L, {SID}) == {SID: [[130, 90]]}, B.profile(L, {SID}))
L = logs([[130.0] for _ in range(17)] + [[]] * 3)
check("3 of 20 never press it (over 1 in 10): no moments", B.profile(L, {SID}) == {}, B.profile(L, {SID}))
L = logs([[130.0] for _ in range(17)] + [OTHER] * 3)
check("3 of 20 press it only elsewhere: its moment stays (they do press it)", B.profile(L, {SID}) == {SID: [[130, 85]]},
      B.profile(L, {SID}))
import burstpairs, cdwindows, cooldown_timing  # noqa: E402
check("the same 1 in 10 as the other lines (cdwindows, cooldown_timing, burstpairs)",
      B.FAIR == 0.10 == cdwindows.FAIR == cooldown_timing.FAIR == burstpairs.FAIR,
      (B.FAIR, cdwindows.FAIR, cooldown_timing.FAIR, burstpairs.FAIR))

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


def shipped_moments(part):
    """{(boss, spec): {id: [[t, share]]}} in one part (0 Mythic, 1 Heroic) of the class files."""
    shipped = {}
    pat = re.compile(r'by\["(\d+)"\]\["([^"]+)"\] = \{[^\n]*?\["defMoments"\]=(\{.*?\}\}\})')
    for fn in sorted(os.listdir(ADDON)):
        if not re.match(r"SpecData_[A-Z]+\.lua$", fn):
            continue
        text = SPL.class_parts(open(os.path.join(ADDON, fn), encoding="utf-8").read())[part]
        for m in pat.finditer(text):
            got = {}
            for sid, body in re.findall(r'\["(\d+)"\]=\{((?:\{\d+,\d+\},?)+)\}', m.group(3)):
                got[int(sid)] = [[int(a), int(c)] for a, c in re.findall(r"\{(\d+),(\d+)\}", body)]
            shipped[(m.group(1), m.group(2))] = got
    return shipped


def method_checks(b, shipped, label):
    """The method's moments equal the shipped ones, and the 1 in 10 rule
    holds on what ships, for one difficulty's cache. (real, want, sets)."""
    real = B.build(b, log=None)
    raid = {str(e) for e in b if not str(e).startswith("__") and (b[e] or {}).get("__kind", "raid") == "raid"}
    want = {(e, sp): v["m"] for e, specs in real.items() if e in raid for sp, v in specs.items()}
    check("%sthe class files carry exactly the method's defMoments, on every raid profile and nowhere else" % label,
          shipped == want, (len(shipped), len(want)))
    # the 1 in 10 rule on what ships: every shipped defensive is pressed in at
    # least 9 in 10 of its boss's top-player logs
    over, sets = [], {}
    for k in sorted(b):
        if not str(k).startswith("__acc_"):
            continue
        for sp, st in (b[k] or {}).items():
            if isinstance(st, dict) and st.get("difficulty") in B.cw.DIFFICULTIES:
                lg = [x for x in (B.cw.log_presses(p) for p in (st.get("parses") or []) if isinstance(p, dict)) if x]
                sets[(str(k)[6:], sp)] = lg
    for (e, sp), m in shipped.items():
        for sid in m:
            if B.never_share(sets.get((e, sp), []), sid) > B.FAIR:
                over.append((e, sp, sid))
    check("%sno shipped defensive is never pressed by more than 1 in 10 of its top players" % label, not over, over[:5])
    return real, want, sets


if os.path.exists(CACHE):
    print("6. the Dec 28 cache (offline)")
    b = json.load(open(CACHE, encoding="utf-8"))
    b = b.get("bundle", b)
    shipped = shipped_moments(0)
    real, want, sets = method_checks(b, shipped, "")
    # the five the owner dropped (Dec 25) are gone
    names = {str(e): (b[e] or {}).get("__name") for e in b if not str(e).startswith("__")}
    # REWRITTEN (owner, Dec 28): was the five dropped on Dec 25. Protection
    # Paladin's Guardian of Ancient Kings on Ula'tek returns: on the Dec 28 build
    # 2 of its 20 top players never press it (5 of 20 in November), which is the
    # 1 in 10 bar exactly, and the bar keeps what meets it
    gone = [("Paladin:Holy", "The Coiled Altar", 1022),
            ("Warlock:Demonology", "Entombed Sentinels", 111400), ("Evoker:Devastation", "Ula'tek", 374227),
            ("Druid:Feral", "Kith'ix", 61336)]
    left = [g for g in gone for (e, sp), m in shipped.items() if sp == g[0] and names.get(e) == g[1] and g[2] in m]
    found = [g for g in gone if any(sp == g[0] and names.get(e) == g[1] for (e, sp) in sets)]
    check("the four still dropped: none ships, and each boss and spec is in the cache", not left and len(found) == 4,
          (left, len(found)))
    ula = next((e for e, n in names.items() if n == "Ula'tek"), None)
    ga = sets.get((ula, "Paladin:Protection"), [])
    check("Guardian of Ancient Kings on Ula'tek: 2 of 20 never press it, the bar exactly, so it ships",
          len(ga) == 20 and abs(B.never_share(ga, 86659) - B.FAIR) < 1e-9
          and 86659 in (shipped.get((ula, "Paladin:Protection")) or {}),
          (len(ga), B.never_share(ga, 86659) if ga else None))
    # the spec file's 2:10 and 3:33 were each run's first second; its middle
    # is a second or so later
    ula = [v.get(363916, []) for (e, sp), v in want.items()
           if sp == "Evoker:Preservation" and (b.get(e) or {}).get("__name") == "Ula'tek"]
    check("Preservation on Ula'tek: Obsidian Scales within 2 s of the spec file's 2:10 and 3:33",
          ula and all(any(abs(t - w) <= 2 for t, _p in ula[0]) for w in (130, 213)), ula)
else:
    print("6. the Dec 28 cache is not on this machine: skipped")

if os.path.exists(HEROIC_CACHE):
    print("7. the Dec 28 Heroic cache (offline): the class files' Heroic sections")
    hb = json.load(open(HEROIC_CACHE, encoding="utf-8"))
    hb = hb.get("bundle", hb)
    method_checks(hb, shipped_moments(1), "Heroic: ")
else:
    print("7. the Dec 28 Heroic cache is not on this machine: skipped")

print("\n%s" % ("BIGHITS TESTS PASSED" if failed == 0 else "BIGHITS TESTS FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
