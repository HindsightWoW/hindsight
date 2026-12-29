"""Top players' gaps over 3 s a minute (release 2.0, task 12c part 3).

tools/gap3.py recounts each cached cast log with the gap reference's own
counter (gaps.py) and a 3 s cut. These tests pin its rules on small
made-up logs; then, when the Dec 28 cache is on this machine (offline:
a file read), check that the 2 s figure recounted from the cached
lifecycle matches the cached one on every log, and that the shipped class
files carry exactly what the method gives, on raid bosses only.
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import gap3 as G  # noqa: E402
import gaps  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


def life(casts, death=None):
    """a cached `life` from instant casts at the given seconds (one spell)"""
    toks, prev = [], 0
    for t in casts:
        ms = int(round(t * 1000))
        toks.append("c0:%d" % (ms - prev))
        prev = ms
    return {"v": 1, "ids": [100], "ev": " ".join(toks), "death": death}


def row(casts, dur=120.0, death=None, **kw):
    r = {"life": life(casts, death), "dur": dur, "gapRule": gaps.GAP_REF_VERSION}
    r.update(kw)
    return r


# instants every second (a 1 s global cooldown: no gap), then idle stretches
BASE = [float(t) for t in range(0, 30)]                 # busy to 30 s
print("1. only gaps over 3 s count")
r = row(BASE + [33.5, 36.0, 38.1, 41.6] + [float(t) for t in range(42, 120)])
# gaps: 30 -> 33.5 is 3.5 s (counts); 34.5 -> 36.0 is 1.5; 37.0 -> 38.1 is
# 1.1; 39.1 -> 41.6 is 2.5 (over 2 s, not over 3 s)
got = G.row_rate(r)
check("one gap over 3 s in 2 minutes: 0.5 a minute", got and abs(got[0] - 0.5) < 1e-9, got)
two = G.row_rate(r, cut=gaps.DEAD_GCD)
check("at the 2 s cut, two gaps: 6.0 s over 2 minutes, 3.0 s a minute", two and abs(two[1] - 3.0) < 1e-9, two)

print("2. the logs the gap reference leaves out are left out")
check("a log it skipped (died within 30 s)", G.row_rate(row(BASE, gapSkip="died within 30 s")) is None)
check("a log counted under another gap rule", G.row_rate(row(BASE, gapRule=1)) is None)
check("a death and no death time", G.row_rate(row(BASE, gapDied=True)) is None)
check("a death inside 30 s", G.row_rate(row(BASE, death=20000)) is None)

print("3. counted until the first death, which closes the gap open then")
r = row(BASE + [31.0, 32.0], dur=120.0, death=40000)
got = G.row_rate(r)
# busy to 33 s; the death at 40 s closes a 7 s gap: one gap over 40 s
check("one gap over 40 s alive: 1.5 a minute", got and abs(got[0] - 1.5) < 1e-9, got)

print("4. the distribution, as gapDist's")
check("under 5 logs: none", G.dist([1, 2, 3, 4]) is None)
check("p10 / p50 / p90 interpolated, and the count", G.dist([0, 1, 2, 3, 4]) == [0.4, 2.0, 3.6, 5])

print("5. build: per spec and boss, from __acc_ rows")
multi = {"__acc_3492": {"Evoker:Preservation": {"parses": [row(BASE + [float(t) for t in range(34, 120)])] * 5}},
         "3492": {"Evoker:Preservation": {}}}
out = G.build(multi, log=None)
d = out.get("3492", {}).get("Evoker:Preservation", {}).get("all")
check("five logs, one gap over 3 s in 2 minutes each: 0.5 a minute", d == [0.5, 0.5, 0.5, 5], d)

# ---------------------------------------------------------------- the real build
# REWRITTEN (owner, Dec 28): was the November cache, build_25_1_25c277f785.json.
# The shipped data is re-emitted from the Dec 28 Mythic build's cache now
# (--recount-from-cache), so its checks read that cache
CACHE = os.path.expanduser(r"~/.blueprint_cache/build_25_1_e8cb80b86b.json")
ADDON = os.environ.get("HINDSIGHT_DIR") or os.path.join(HERE, "..", "addon", "Hindsight")
# ADDED (owner, Dec 29): the class files carry a Heroic section too, from the
# Dec 28 Heroic build's cache; each difficulty is counted against its own
HEROIC_CACHE = os.path.expanduser(r"~/.blueprint_cache/build_25_1_773c6247a6.json")
import split_specdata as SPL  # noqa: E402


def real_build(b, part, label, min_logs):
    """One difficulty's cache against its part (0 Mythic, 1 Heroic) of the class files."""
    notes = []
    real = G.build(b, log=notes.append)
    m = re.search(r"matches the cached one on (\d+) of (\d+) logs", notes[0] if notes else "")
    check(label + "the 2 s figure recounted from the lifecycle matches the cached one on every log",
          m and m.group(1) == m.group(2) and int(m.group(2)) > min_logs, notes)
    # the shipped class files: every raid profile's gap3Dist is the method's
    shipped = {}
    for fn in sorted(os.listdir(ADDON)):
        if not re.match(r"SpecData_[A-Z]+\.lua$", fn):
            continue
        text = SPL.class_parts(open(os.path.join(ADDON, fn), encoding="utf-8").read())[part]
        for m2 in re.finditer(r'by\["(\d+)"\]\["([^"]+)"\] = \{[^\n]*?\["gap3Dist"\]=\{([0-9.,]+)\}', text):
            shipped[(m2.group(1), m2.group(2))] = [float(x) for x in m2.group(3).split(",")]
    raid = {str(e) for e in b if not str(e).startswith("__") and (b[e] or {}).get("__kind", "raid") == "raid"}
    want = {(e, sp): [float(x) for x in v["all"]] for e, specs in real.items() if e in raid for sp, v in specs.items()}
    check(label + "the class files carry exactly the method's gap3Dist, on every raid profile and nowhere else",
          shipped == want, (len(shipped), len(want)))


if os.path.exists(CACHE):
    print("6. the Dec 28 cache (offline)")
    b = json.load(open(CACHE, encoding="utf-8"))
    real_build(b.get("bundle", b), 0, "", 10000)
else:
    print("6. the Dec 28 cache is not on this machine: skipped")
if os.path.exists(HEROIC_CACHE):
    print("7. the Dec 28 Heroic cache (offline): the class files' Heroic sections")
    hb = json.load(open(HEROIC_CACHE, encoding="utf-8"))
    # the Dec 28 Heroic build has 7992 logs (400 profiles)
    real_build(hb.get("bundle", hb), 1, "Heroic: ", 7000)
else:
    print("7. the Dec 28 Heroic cache is not on this machine: skipped")

print("\n%s" % ("GAP3 TESTS PASSED" if failed == 0 else "GAP3 TESTS FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
