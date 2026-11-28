#!/usr/bin/env python3
"""Set B calibration (ruling 14.17), on a synthetic build cache of 3 specs
x 2 encounters x 20 logs.

  (i)   a spec whose logs carry one extra cast of one ability on every log
        (the generator counts it, the client doesn't) gives a counting gap
        and BLOCKED;
  (ii)  a bucket whose cpm lists disagree with its rows is skipped and
        counted;
  (iii) no fixture text contains a name from the cache's names fields;
  (iv)  the gate line, word for word.
Mutation: leave the held-out log in its own bucket. The leave-one-out
bucket's castSamples is one lower, and its p10 is cpm_dist's without the
log.

(i) runs the real addon through calib.lua when HINDSIGHT_DIR is set (the
gate sets it) and Lua is here; its arithmetic is also checked on calib.lua's
output format without Lua.
"""
import os
import random
import shutil
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402
import calibration as cal  # noqa: E402
import make_spec_fixtures as msf  # noqa: E402

failed = 0
NAMES = ("Zzyxquorth", "Brightmantle", "Okkothrae")


def check(name, cond, got=None):
    global failed
    if cond:
        print("  ok    " + name)
    else:
        failed += 1
        print("  FAIL  %s%s" % (name, "" if got is None else "  (got %r)" % (got,)))


SPECS = {"Mage:Frost": (116, 30455, 44614), "Druid:Guardian": (33917, 192081, 77758),
         "Evoker:Preservation": (355913, 361469, 364343)}
ENCS = ("3429", "3470")
EXTRA = ("Mage:Frost", 116)            # (i): one cast the generator counts and the log does not carry


def make_cache(seed=7, bad_bucket=None):
    rnd = random.Random(seed)
    b = {}
    for eid in ENCS:
        b[eid] = {}
        acc = b["__acc_" + eid] = {}
        for key, ids in SPECS.items():
            rows = []
            for i in range(20):
                dur = 300.0 + rnd.randint(0, 120)
                events, cpm = [], {}
                for j, sid in enumerate(ids):
                    n = 8 * (j + 1) + rnd.randint(-1, 1)
                    for k in range(n):
                        t = int(1000 * dur * (k + 0.5) / n) + j * 7
                        events.append({"type": "cast", "abilityGameID": sid, "timestamp": t})
                    counted = n + (1 if (key, sid) == EXTRA else 0)
                    cpm[str(sid)] = round(counted * 60.0 / dur, 2)
                events.sort(key=lambda e: e["timestamp"])
                rows.append({"cpm": cpm, "dur": dur, "hero": 0 if key == "Mage:Frost" else None, "gapRule": 2,
                             "life": bf.encode_life(events, 0)})
            st = {"castSamples": 20, "cpm": {}, "durs": [r["dur"] for r in rows], "parses": rows,
                  # the cache's names: never read by set B
                  "seen": ["%s|AbCdEf|1" % NAMES[0]], "parseKeys": ["%s|GhIj|2" % NAMES[1]],
                  "topBuildSource": NAMES[2], "loadoutSource": "%s-Realm (EU)" % NAMES[2]}
            for r in rows:
                for aid, v in r["cpm"].items():
                    st["cpm"].setdefault(aid, []).append(v)
            # the client's hero tree: Frost Mage's field is split (bucket 0 =
            # Frostfire 40, as the shipped reference's), the others run one tree
            if key == "Mage:Frost":
                st["heroSubTrees"] = {"0": 40}
                st["heroAcc"] = {"0": {"castSamples": 20, "cpm": {a: list(v) for a, v in st["cpm"].items()}}}
                st["heroPopulation"] = {"40": 20}
            else:
                st["heroPopulation"] = {{"Druid:Guardian": "24", "Evoker:Preservation": "37"}[key]: 20}
            if bad_bucket == (eid, key):
                st["cpm"][str(SPECS[key][0])] = st["cpm"][str(SPECS[key][0])][:-1]    # a list that disagrees
            acc[key] = st
    return b


print("leave one out, through the generator's own code")
cache = make_cache()
rows = cache["__acc_3429"]["Mage:Frost"]["parses"]
loo = msf.leave_one_out(rows, 3)
lists = {}
for i, r in enumerate(rows):
    if i != 3:
        for aid, v in r["cpm"].items():
            lists.setdefault(aid, []).append(v)
want = bf.cpm_dist(lists, bf.cpm_medians(lists, 19))
check("castSamples is one lower", loo["castSamples"] == 19, loo["castSamples"])
check("p10 is cpm_dist's without the held-out log", all(loo["cpmDist"][a][0] == want[a][0] for a in want) and loo["cpmDist"] == want)
# mutation: the held-out log left in its own bucket
mut = bf.cpm_dist({a: [r["cpm"][a] for r in rows if a in r["cpm"]] for a in lists},
                  bf.cpm_medians({a: [r["cpm"][a] for r in rows if a in r["cpm"]] for a in lists}, 20))
check("mutation: with the log left in, the bucket differs (the check would see it)", mut != loo["cpmDist"])

print("(ii) a bucket whose lists disagree with its rows is skipped and counted")
fx, counts = msf.set_b(make_cache(bad_bucket=("3470", "Druid:Guardian")))
check("one bucket skipped", counts["buckets_skipped"] == 1, counts)
check("its 20 logs are not replayed, and counted", counts["skipped_logs"] == 20 and
      not any(f["key"] == "Druid:Guardian" and f["eid"] == "3470" for f in fx), counts["skipped_logs"])
fx, counts = msf.set_b(cache)
check("a clean cache: 120 logs, none skipped", (len(fx), counts["buckets_skipped"]) == (120, 0), (len(fx), counts))
check("ids B-<spec>-<encounter>-<nn>, nn the rank by the row's sha256",
      all(f["id"] == "B-%d-%s-%02d" % (f["spec"], f["eid"], f["nn"]) for f in fx)
      and sorted(f["nn"] for f in fx if f["key"] == "Mage:Frost" and f["eid"] == "3429") == list(range(1, 21)))
fx10, _c = msf.set_b(cache, per_pair=10)
check("the gate's sample: the first 10 logs per (spec, encounter) in nn order",
      len(fx10) == 60 and all(f["nn"] <= 10 for f in fx10), len(fx10))

print("(iii) no name from the cache reaches a fixture")
blob = "".join(f["text"] for f in fx)
check("no names, realms or build sources", not any(n in blob for n in NAMES) and "Realm" not in blob)
check("castability is labelled as from the log", "castability from the log" in fx[0]["text"])
cl = [l for l in fx[0]["text"].split("\n") if l.startswith("castable ")]
check("castable: exactly the ids the log casts, nothing else (14.17)",
      cl and set(cl[0].split()[1:]) == {str(x) for x in SPECS[fx[0]["key"]]}, cl[:1])

print("(i) a counting gap of a whole cast on a compared row blocks")
f116 = [f for f in fx if f["key"] == "Mage:Frost"]
calib = {}
for f in fx:
    rows_ = []
    for sid, n in sorted(f["gen"].items()):
        client = n - 1 if (f["key"], sid) == EXTRA else n
        rows_.append((sid, "inside", "typical", client, n))
    calib[f["id"]] = {"state": "compared", "template": "E4", "lead": "-", "applied": "spec", "kind": "boss", "diff": 16,
                      "rows": rows_, "claimed": [], "err": []}
m = cal.measure(fx, calib)
check("M3 finds Frostbolt: 40 logs, median -1, same sign on all",
      [(k, n, med) for k, n, med, _s in m["m3"]] == [(("Mage:Frost", 116), 40, -1)], m["m3"])
m["m4"] = {"n": 3, "fails": []}
st, line, worst, block, _adv = cal.verdict(m, {"died": 0, "short": 0, "unreadable": 0, "buckets_skipped": 0}, 3, 2,
                                           False, True, 1.0)
check("BLOCKED, naming it", st == "BLOCKED" and any("counting gap: Mage:Frost" in w for w in worst), (st, worst))
calib2 = {k: dict(v, rows=[(a, b_, c, g, g) for a, b_, c, _cl, g in v["rows"]]) for k, v in calib.items()}
m2 = cal.measure(fx, calib2)
m2["m4"] = {"n": 3, "fails": []}
st2, line2, _w, _b, _a = cal.verdict(m2, {"died": 2, "short": 1, "unreadable": 0, "buckets_skipped": 0}, 3, 2,
                                     False, True, 1.04, coverage_min=3)
check("no gap: PASS", st2 == "PASS", (st2, _b))

print("(iv) the line, word for word")
want = ("calibration (set B): 120 top players' logs replayed against a reference without them (3 specs, 2 encounters; "
        "3 left out: 2 died, 1 under 3:00, 0 unreadable; 0 buckets skipped); lead on 0 of 120 (0.00), at most 1 in 10; "
        "worst spec Druid:Guardian 0 of 40; abilities drawn outside for more than half of top players: 0; counting gaps of "
        "a cast or more: 0; drawn sample 3 logs, all checks pass; second run identical: yes; runtime 1.0 min -> PASS")
check("the PASS line", line2 == want, line2)
check("a lead on 13 of 120 blocks (more than 1 in 10)", cal.verdict(dict(m2, leads=13), {"died": 0, "short": 0,
      "unreadable": 0, "buckets_skipped": 0}, 3, 2, False, True, 1.0)[0] == "BLOCKED")
check("12 of 120 is at most 1 in 10", cal.verdict(dict(m2, leads=12), {"died": 0, "short": 0, "unreadable": 0,
      "buckets_skipped": 0}, 3, 2, False, True, 1.0, coverage_min=3)[0] == "PASS")
check("a second run that differs blocks", cal.verdict(m2, {"died": 0, "short": 0, "unreadable": 0, "buckets_skipped": 0},
                                                      3, 2, False, False, 1.0)[0] == "BLOCKED")
check("a replay that fails blocks", cal.verdict(dict(m2, failed=[("B-64-3429-01", "boom")]), {"died": 0, "short": 0,
      "unreadable": 0, "buckets_skipped": 0}, 3, 2, False, True, 1.0)[0] == "BLOCKED")
check("calib.lua's output is read back", cal.parse_calib(
    "CAL B-64-3429-01 compared E5 - spec boss 16 || \nCR B-64-3429-01 116 below typical 30 31\n")["B-64-3429-01"]["rows"]
      == [(116, "below", "typical", 30, 31)])

addon = os.environ.get("HINDSIGHT_DIR")
if not addon or not os.path.exists(os.path.join(addon, "SpecData.lua")):
    print("  skip  (i) through the real addon (needs HINDSIGHT_DIR)")
else:
    import specsim
    work = specsim.workspace(addon)
    try:
        tdir = os.path.join(work, "setb")
        os.makedirs(os.path.join(tdir, "trees"))
        talents = msf.Talents(os.path.join(HERE, "trait_data.inc"))
        for spec in sorted({f["spec"] for f in f116}):
            with open(os.path.join(tdir, "trees", "%d.tree" % spec), "w", encoding="utf-8") as fh:
                fh.write(talents.tree_text(spec))
        got, _raw = cal.run_calib(specsim.lua_cmd(), work, f116, tdir, 2)
        check("(i) through calib.lua: every log replayed", len(got) == 40 and not any(r["err"] for r in got.values()),
              [r["err"] for r in got.values() if r["err"]][:1])
        fb = [x for r in got.values() for x in r["rows"] if x[0] == 116]
        check("(i) the client counts one cast fewer than the generator on every log",
              len(fb) == 40 and all(x[4] - x[3] == 1 for x in fb), fb[:2])
        mm = cal.measure(f116, got)
        check("(i) and M3 names it on the compared row", any(k == ("Mage:Frost", 116) for k, _n, _m, _s in mm["m3"])
              or any(k[:2] == ("Mage:Frost", 116) for k, _n, _m, _s in mm["m3_claimed"]), (mm["m3"], mm["m3_claimed"]))
    finally:
        shutil.rmtree(work, ignore_errors=True)

print("CALIBRATION %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
