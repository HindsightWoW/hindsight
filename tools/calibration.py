#!/usr/bin/env python3
"""Set B calibration (ruling 14.17): top players' own logs, replayed as
that player through the addon, against a reference rebuilt without them.

    py specsim.py <addon> --calibration [<cache dir>] [--calibration-full] [--jobs N]

What is replayed: every cached cast log of a --fresh build
(build_*.json, __acc_<encounter> -> spec -> parses[i], with its `life`
rows), built in memory by make_spec_fixtures.set_b, never written into
spec_fixtures/ or the package, and read by Hindsight-tests/calib.lua,
which runs NS.RotationDiff and NS.ExecutionSummaryOf and draws nothing.

Leave one out: the log's bucket (spec, encounter, and its hero bucket when
the client chooses one) is rebuilt from every OTHER row's cpm with the
generator's own blueprint_fetch.cpm_medians and cpm_dist; cpm, cpmDist,
castSamples (-1) and runSeconds are recomputed, everything else is the
shipped reference's ("leave-one-out covers rates only"). A bucket whose
cpm lists are not exactly its rows' is skipped and counted.

Measured per held-out log, then pooled:
  M1  the share of logs whose lead is E1, E2 or E3 (a held-out top player
      singled out: a false lead by construction)
  M2  rows per log in below, above, inside, fight and variable; per (spec,
      ability) the share of logs drawn below or above (gold)
  M3  per (log, ability): the client's count minus the generator's (row
      cpm x dur / 60, rounded); per (spec, ability) the median and the share
      with the same sign
  M4  the drawn sample: one held-out log per spec (its raid log with the
      lowest nn) through the full specsim.lua draw, every check, L14 too
  M5  the calib run over the drawn sample, twice under Lua 5.4: identical

The thresholds are the release rule (14.17's table), not a target.
"""
import glob
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))

PER_PAIR = 10                 # the gate's sample: the first 10 logs per (spec, encounter), in nn order
BUDGET_MIN = 15               # the judge's budget on the owner's PC
LEAD_POOLED = 0.10            # M1 pooled: more than 1 in 10 blocks
LEAD_SPEC_BLOCK, LEAD_SPEC_ADV = 0.25, 0.10
GOLD_BLOCK, GOLD_ADV = 0.50, 0.30
M3_MIN_LOGS, M3_SIGN = 10, 0.80
SPEC_MIN_LOGS, COVERAGE_MIN = 20, 30
COMPARED_GROUPS = ("below", "above", "inside", "cooldowns")
CLAIMED = ("notDecisions", "excluded", "dropped")


def newest_build(cache_dir):
    builds = sorted(glob.glob(os.path.join(cache_dir, "build_*.json")), key=os.path.getmtime)
    return builds[-1] if builds else None


def parse_calib(text):
    """{fixture id: {"state", "template", "lead", "applied", "kind", "diff",
    "rows": [(id, group, kind, client, gen)], "claimed": [(id, place, client,
    gen)], "err": [..]}} from calib.lua's output."""
    out = {}
    for line in text.splitlines():
        head, _, why = line.partition(" || ")
        f = head.split(" ")
        if f[0] == "CAL" and len(f) >= 8:
            out.setdefault(f[1], {"rows": [], "claimed": [], "err": []}).update(
                state=f[2], template=f[3], lead=f[4], applied=f[5], kind=f[6], diff=int(f[7]), why=why)
        elif f[0] == "CR" and len(f) >= 7:
            out.setdefault(f[1], {"rows": [], "claimed": [], "err": []})["rows"].append(
                (int(f[2]), f[3], f[4], int(f[5]), None if f[6] == "-" else int(f[6])))
        elif f[0] == "CX" and len(f) >= 6:
            out.setdefault(f[1], {"rows": [], "claimed": [], "err": []})["claimed"].append(
                (int(f[2]), f[3], int(f[4]), None if f[5] == "-" else int(f[5])))
        elif f[0] == "CERR":
            out.setdefault(f[1], {"rows": [], "claimed": [], "err": []})["err"].append(line[5:][:200])
    return out


def _median(xs):
    xs = sorted(xs)
    n = len(xs)
    if not n:
        return 0
    return xs[n // 2] if n % 2 else (xs[n // 2 - 1] + xs[n // 2]) / 2.0


def measure(fixtures, calib):
    """M1 to M3 from set B's fixtures and calib.lua's parsed output."""
    by_id = {f["id"]: f for f in fixtures}
    spec_logs, spec_lead = {}, {}
    groups = {g: 0 for g in ("below", "above", "inside", "fight", "variable", "cooldowns")}
    gold, seen_ab = {}, {}
    gaps, gaps_claimed = {}, {}
    leads, replayed, failed = 0, 0, []
    for fid, r in sorted(calib.items()):
        f = by_id.get(fid)
        if f is None:
            continue
        if r["err"] or "state" not in r:
            failed.append((fid, (r["err"] or ["no CAL line"])[0]))
            continue
        replayed += 1
        key = f["key"]
        spec_logs[key] = spec_logs.get(key, 0) + 1
        is_lead = r["template"] in ("E1", "E2", "E3")
        leads += is_lead
        spec_lead[key] = spec_lead.get(key, 0) + is_lead
        for sid, grp, _kind, client, gen in r["rows"]:
            if grp in groups:
                groups[grp] += 1
            k = (key, sid)
            if r["state"] == "compared" and grp in COMPARED_GROUPS + ("fight", "variable"):
                seen_ab[k] = seen_ab.get(k, 0) + 1
                gold[k] = gold.get(k, 0) + (grp in ("below", "above"))
            if r["state"] == "compared" and grp in COMPARED_GROUPS:
                gaps.setdefault(k, []).append(client - (gen or 0))
        for sid, place, client, gen in r["claimed"]:
            if gen is not None:
                gaps_claimed.setdefault((key, sid, place), []).append(client - gen)
        # an ability the generator counts and the client never placed
        placed = {x[0] for x in r["rows"]} | {x[0] for x in r["claimed"]}
        for sid, n in f["gen"].items():
            if sid not in placed and n > 0:
                gaps_claimed.setdefault((key, sid, "unplaced"), []).append(-n)

    def m3(d, n_min):
        out = []
        for k, xs in d.items():
            if len(xs) < n_min:
                continue
            med = _median(xs)
            if abs(med) < 1:
                continue
            same = sum(1 for x in xs if (x > 0) == (med > 0) and x != 0) / float(len(xs))
            if same >= M3_SIGN:
                out.append((k, len(xs), med, same))
        return sorted(out, key=lambda x: (-abs(x[2]), x[0]))
    gold_rows = []
    for k, n in seen_ab.items():
        if n >= SPEC_MIN_LOGS:
            gold_rows.append((k, n, gold.get(k, 0) / float(n)))
    gold_rows.sort(key=lambda x: (-x[2], x[0]))
    spec_rows = sorted(((k, spec_lead.get(k, 0), n) for k, n in spec_logs.items()),
                       key=lambda x: (-(x[1] / float(x[2])), x[0]))
    return {"replayed": replayed, "leads": leads, "failed": failed, "spec_logs": spec_logs, "spec_rows": spec_rows,
            "groups": {g: v / float(max(replayed, 1)) for g, v in groups.items()},
            "gold_rows": gold_rows, "m3": m3(gaps, M3_MIN_LOGS), "m3_claimed": m3(gaps_claimed, M3_MIN_LOGS)}


def verdict(m, counts, nspecs, nenc, sample, rep_ok, runtime, names=None, coverage_min=COVERAGE_MIN):
    """(status, line, worst lines, advisories) for the gate, word for word
    (ruling 14.17)."""
    names = names or {}
    L = m["replayed"]
    left = counts["died"] + counts["short"] + counts["unreadable"]
    pooled = m["leads"] / float(L) if L else 1.0
    worst_spec = m["spec_rows"][0] if m["spec_rows"] else ("-", 0, 0)
    block, adv = [], []
    if not L:
        block.append("no held-out log replayed")
    if pooled > LEAD_POOLED:
        block.append("lead on %d of %d held-out logs (%.2f), more than 1 in 10" % (m["leads"], L, pooled))
    spec_block = [x for x in m["spec_rows"] if x[2] >= SPEC_MIN_LOGS and x[1] / float(x[2]) > LEAD_SPEC_BLOCK]
    spec_adv = [x for x in m["spec_rows"] if x[2] >= SPEC_MIN_LOGS and LEAD_SPEC_ADV < x[1] / float(x[2]) <= LEAD_SPEC_BLOCK]
    if spec_block:
        block.append("%d specs lead on more than 1 in 4 of their held-out logs" % len(spec_block))
    if spec_adv:
        adv.append("%d specs lead on more than 1 in 10 of their held-out logs" % len(spec_adv))
    g_block = [x for x in m["gold_rows"] if x[2] > GOLD_BLOCK]
    g_adv = [x for x in m["gold_rows"] if GOLD_ADV < x[2] <= GOLD_BLOCK]
    if g_block:
        block.append("%d abilities drawn outside for more than half of top players" % len(g_block))
    if g_adv:
        adv.append("%d abilities drawn outside for more than 3 in 10 of top players" % len(g_adv))
    if m["m3"]:
        block.append("%d counting gaps of a cast or more on a compared row" % len(m["m3"]))
    if m["m3_claimed"]:
        adv.append("%d counting gaps of a cast or more on an ability the client claims (printed, not blocking)"
                   % len(m["m3_claimed"]))
    if m["failed"]:
        block.append("%d held-out logs failed to replay (%s: %s)" % (len(m["failed"]), m["failed"][0][0], m["failed"][0][1]))
    covered = sum(1 for n in m["spec_logs"].values() if n >= SPEC_MIN_LOGS)
    if covered < coverage_min:
        block.append("coverage: %d of 40 specs have %d or more usable logs, fewer than %d" % (covered, SPEC_MIN_LOGS, coverage_min))
    elif covered < 40:
        adv.append("coverage: %d of 40 specs have %d or more usable logs" % (covered, SPEC_MIN_LOGS))
    m4 = m.get("m4") or {"n": 0, "fails": ["not run"]}
    if m4["fails"]:
        block.append("drawn sample: %d checks fail (%s)" % (len(m4["fails"]), m4["fails"][0]))
    if rep_ok is not True:
        block.append("second run identical: %s" % ("NO" if rep_ok is False else "NOT run (no Lua 5.4)"))
    line = ("calibration (set B): %d top players' logs replayed against a reference without them (%d specs, %d encounters; "
            "%d left out: %d died, %d under 3:00, %d unreadable; %d buckets skipped); lead on %d of %d (%.2f), at most 1 in 10; "
            "worst spec %s %d of %d; abilities drawn outside for more than half of top players: %d; counting gaps of a cast "
            "or more: %d; drawn sample %d logs, %s; second run identical: %s; runtime %.1f min -> %s" % (
                L, nspecs, nenc, left, counts["died"], counts["short"], counts["unreadable"], counts["buckets_skipped"],
                m["leads"], L, pooled, worst_spec[0], worst_spec[1], worst_spec[2], len(g_block), len(m["m3"]),
                m4["n"], "all checks pass" if not m4["fails"] else "%d checks fail" % len(m4["fails"]),
                "yes" if rep_ok is True else ("NO" if rep_ok is False else "NOT run"), runtime,
                "PASS" if not block else "BLOCKED"))
    worst = []
    for k, q, r in spec_block[:5]:
        worst.append("  lead: %s %d of %d (%.2f)" % (k, q, r, q / float(r)))
    for (key, sid), n, share in g_block[:5]:
        worst.append("  drawn outside: %s %s (%d), %d logs, %.2f gold" % (key, names.get(sid, "Spell %d" % sid), sid, n, share))
    for (key, sid), n, med, same in m["m3"][:5]:
        worst.append("  counting gap: %s %s (%d), %d logs, median %+g a log, same sign on %.2f" % (
            key, names.get(sid, "Spell %d" % sid), sid, n, med, same))
    if m4["fails"] and m4["fails"] != ["not run"]:
        byc = {}
        for f in m4["fails"]:
            parts = f.split(" ", 3)
            byc[parts[2] if len(parts) > 2 else f] = byc.get(parts[2] if len(parts) > 2 else f, 0) + 1
        worst.append("  drawn sample, failing checks: " + ", ".join("%s %d" % kv for kv in sorted(byc.items(), key=lambda kv: (-kv[1], kv[0]))))
        for f in m4["fails"][:5]:
            worst.append("  drawn sample: " + f[:200])
    for fid, err in m["failed"][:5]:
        worst.append("  replay failed: %s %s" % (fid, err[:120]))
    if sample:
        adv.append("set B ran on the first %d logs per (spec, encounter), in nn order; the whole cache is "
                   "--calibration-full" % PER_PAIR)
    return ("PASS" if not block else "BLOCKED"), line, worst, block, adv


def _batches(fixtures):
    by = {}
    for f in fixtures:
        by.setdefault(f["spec"], []).append(f)
    return by


def run_calib(cmd, work, fixtures, fdir, jobs):
    """calib.lua over every fixture, one Lua process per spec (split in
    chunks so --jobs keeps every core busy). Returns the parsed output."""
    by = _batches(fixtures)
    chunks = []
    for spec, fs in sorted(by.items()):
        step = max(1, (len(fs) + 3) // 4)
        for i in range(0, len(fs), step):
            chunks.append((spec, i, fs[i:i + step]))
    paths = []
    for spec, i, fs in chunks:
        p = os.path.join(work, "calib-%d-%d.fix" % (spec, i))
        with open(p, "w", encoding="utf-8") as fh:
            fh.write("".join(f["text"] for f in fs))
        paths.append(p)

    def one(p):
        r = subprocess.run(cmd + ["calib.lua", p, fdir], cwd=work, capture_output=True, text=True,
                           encoding="utf-8", errors="replace", timeout=3600, env=dict(os.environ, TZ="UTC"))
        txt = r.stdout
        if r.stderr.strip():
            first = next((l.split()[1] for l in open(p, encoding="utf-8") if l.startswith("FIXTURE ")), "?")
            txt += "\nCERR %s %s" % (first, r.stderr.strip().replace("\n", " / ")[:200])
        return txt
    # the biggest batches first, so the last core is not left with one
    order = sorted(paths, key=lambda p: -os.path.getsize(p))
    with ThreadPoolExecutor(max_workers=jobs) as ex:
        outs = list(ex.map(one, order))
    out = {}
    for t in outs:
        out.update(parse_calib(t))
    return out, "\n".join(outs)


def drawn_sample(fixtures, calib):
    """M4's sample: per spec, the held-out raid log with the lowest nn
    (ties: the lower encounter id), with the difficulty calib.lua used."""
    best = {}
    for f in fixtures:
        r = calib.get(f["id"])
        if not r or r.get("kind") != "boss" or r["err"]:
            continue
        k = (f["nn"], int(f["eid"]))
        if f["spec"] not in best or k < best[f["spec"]][0]:
            best[f["spec"]] = (k, f, r.get("diff", 16))
    return [(f, d) for _k, f, d in (best[s] for s in sorted(best))]


def run_drawn(addon, sample, fdir, jobs, specsim):
    """M4: the full specsim.lua draw on each sampled log; every check that
    reads a drawn screen, L14 included. Build's checks are INFO here: a
    cached cast log carries no talents. Returns {"n", "fails"}."""
    tmp = tempfile.mkdtemp(prefix="setb_m4_")
    try:
        os.makedirs(os.path.join(tmp, "B"))
        for name in ("trees", "names.txt", "items.txt"):
            src = os.path.join(fdir, name)
            if os.path.isdir(src):
                shutil.copytree(src, os.path.join(tmp, name))
            elif os.path.exists(src):
                shutil.copy(src, os.path.join(tmp, name))
        for f, diff in sample:
            text = re.sub(r"^enc (\d+) 0 20$", r"enc \1 %d 20" % diff, f["text"], flags=re.M)
            with open(os.path.join(tmp, "B", f["id"] + ".fix"), "w", encoding="utf-8") as fh:
                fh.write(text)
        results = specsim.run(addon, tmp, jobs, sets=("B",))
        fails = []
        for fx, res, _out, _f3 in results:
            for cid, st, det in res:
                if cid.startswith(("build.", "all.draws.BUILD", "lead.L2_closed_set.BUILD", "colour.L8.BUILD", "words.L10.BUILD",
                                   "lead.L1_one_card.BUILD", "folds.L6_nothing_removed")):
                    continue
                # a cached log has no talents, so a Build finding on it is the
                # harness's (Overview's lead then follows Priorities to Build)
                if cid == "overview.lead" and "first of Priorities that may lead: BUILD" in det:
                    continue
                if st in ("FAIL", "AWAIT"):
                    fails.append("%s %s %s: %s" % (fx["id"], st, cid, det[:120]))
        return {"n": len(results), "fails": fails}
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def calibrate(addon, cache_dir=None, jobs=2, full=False, fdir=None):
    """The set B run. Returns (status, line, worst, blockers, advisories)."""
    import make_spec_fixtures as msf
    import specsim
    t0 = time.time()
    fdir = fdir or specsim.FIXTURES
    path = newest_build(cache_dir) if cache_dir else None
    if not path:
        return "nocache", "calibration (set B) NOT run: needs --fresh build cache (no build cache in %s)" % cache_dir, [], [], []
    with open(path, encoding="utf-8") as fh:
        bundle = json.load(fh)
    # ruling 15.3: a reference counted under castRule 2 is held out from rows
    # counted the same way (the cache keeps the raw lifecycle; it is read-only)
    try:
        head = open(os.path.join(addon, "SpecData.lua"), encoding="utf-8", errors="replace").read(400000)
    except OSError:
        head = ""
    m = re.search(r"\bcastRule\s*=\s*(\d+)", head)
    if m and int(m.group(1)) >= 2:
        import blueprint_fetch as bf
        bf.recount_bundle(bundle.get("bundle", bundle), rule=True)
    fixtures, counts = msf.set_b(bundle, per_pair=None if full else PER_PAIR)
    del bundle
    cmd = specsim.lua_cmd()
    work = specsim.workspace(addon)
    try:
        tdir = os.path.join(work, "setb")
        os.makedirs(os.path.join(tdir, "trees"))
        talents = msf.Talents(os.path.join(HERE, "trait_data.inc"))
        for spec in sorted({f["spec"] for f in fixtures}):
            with open(os.path.join(tdir, "trees", "%d.tree" % spec), "w", encoding="utf-8") as fh:
                fh.write(talents.tree_text(spec))
        for name in ("names.txt", "items.txt"):
            if os.path.exists(os.path.join(fdir, name)):
                shutil.copy(os.path.join(fdir, name), os.path.join(tdir, name))
        calib, _raw = run_calib(cmd, work, fixtures, tdir, jobs)
        m = measure(fixtures, calib)
        sample = drawn_sample(fixtures, calib)
        m["m4"] = run_drawn(addon, sample, tdir, jobs, specsim)
        c54 = specsim.lua54_cmd()
        rep_ok = None
        if c54:
            ids = {f["id"] for f, _d in sample}
            sub = [f for f in fixtures if f["id"] in ids]
            a = run_calib(c54, work, sub, tdir, jobs)[1]
            b = run_calib(c54, work, sub, tdir, jobs)[1]
            keep = lambda t: sorted(l for l in t.splitlines() if l.startswith(("CAL ", "CR ", "CX ", "CERR ")))
            rep_ok = keep(a) == keep(b)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    names = {}
    try:
        for line in open(os.path.join(fdir, "names.txt"), encoding="utf-8"):
            mm = re.match(r"spell (\d+) (.*)$", line.rstrip("\n"))
            if mm:
                names[int(mm.group(1))] = mm.group(2)
    except OSError:
        pass
    nspecs = len({f["key"] for f in fixtures})
    nenc = len({f["eid"] for f in fixtures})
    runtime = (time.time() - t0) / 60.0
    status, line, worst, block, adv = verdict(m, counts, nspecs, nenc, not full, rep_ok, runtime, names)
    if counts.get("hero_unknown"):
        adv.append("%d held-out logs with no hero tree the client can read (the field runs two trees and the log's "
                   "bucket is not recorded): replayed against the blend" % counts["hero_unknown"])
    applied_miss = sum(1 for r in calib.values() if str(r.get("applied", "")).startswith("missing"))
    if applied_miss:
        block.append("%d held-out logs where the client chose a bucket set B did not rebuild" % applied_miss)
        status = "BLOCKED"
        line = line.replace("-> PASS", "-> BLOCKED")
    adv.append("mean rows per held-out log: " + ", ".join("%s %.1f" % (g, v) for g, v in sorted(m["groups"].items())))
    for (key, sid, place), n, med, same in m["m3_claimed"][:5]:
        adv.append("counting gap on a claimed ability: %s %s (%d, %s), %d logs, median %+g a log" % (
            key, names.get(sid, "Spell %d" % sid), sid, place, n, med))
    return status, line, worst, block, adv
