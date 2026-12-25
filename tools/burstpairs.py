#!/usr/bin/env python3
"""Burst alignment for damage dealers (spec research, Dec 25).

From the stacking tables of the spec research: two of a damage spec's
cooldowns that top players press together. For each damage spec, over its
raid bosses' cached cast logs (the logs' own difficulty, the one most of
them came from):

  * a cooldown is the addon's rule (cdwindows.cooldown_ids): pressed in
    half the logs or more, 6 times a kill at most, 45 s or more between
    presses. Left out: defensives (the addon's lists), spells three classes
    or more press (items, potions, racials), the raid's Bloodlust family
    (one a raid, not the player's), spells the build marks as triggered
    (castLinks.triggered: not a press), and two ids with one name (one
    spell, by the game's names in spec_fixtures/names.txt);
  * "together": of A's presses, the share with a press of B within 5 s;
    a pair is kept when that share is 6 in 10 or more and three times what
    chance gives (B's presses spread evenly over the fight), from 40 of A's
    presses or more;
  * never within 0.3 s: a pair whose typical gap is 0.3 s or less is one
    press or a macro, not two decisions;
  * the rule the coach uses on a pull: every press of A (with the time to
    press B after it, LIMIT s before the pull ended or the player died)
    has a press of B within LIMIT s. "Drifted apart" is a press of A with
    the nearest B further than that. LIMIT is the smallest of 5, 10, 15, 20
    and 30 s at which 1 in 10 of the top players' logs or fewer would be
    told so (the cooldown windows' fairness rule), held out: each log is
    judged by the limit the other logs give. A pair whose held-out rate is
    over 1 in 10 is not kept.

The shipped form, per raid profile of a damage spec:
    burstPairs = { { A, B, LIMIT }, ... }   strongest first
    burstPairsDiff = "mythic"

Offline: reads the cache the build already holds; stdlib only.
"""
import re
import statistics
from collections import defaultdict
from pathlib import Path

import bighits
import cdwindows as cw

NEAR = 5.0          # "pressed together": within 5 s
SHARE = 0.6         # of A's presses
CHANCE_X = 3.0      # times what chance gives
MIN_PRESSES = 40    # of A, over the spec's logs
MACRO = 0.3         # a typical gap under this: one press or a macro
LADDER = (5, 10, 15, 20, 30)
FAIR = 0.10         # 1 in 10
SHARED_CLASSES = 3  # pressed by this many classes or more: an item, a potion, a racial
DAMAGE = ("dps", "damage", "damager", "DAMAGER")
RAID_HASTE = {2825, 32182, 80353, 264667, 390386}   # Bloodlust, Heroism, Time Warp, Primal Rage, Fury of the Aspects
NAMES = Path(__file__).resolve().parent / "spec_fixtures" / "names.txt"


def game_names(path=NAMES):
    """spell id -> the game's name, from the fixtures' combat logs"""
    out = {}
    if Path(path).exists():
        for line in Path(path).read_text(encoding="utf-8", errors="replace").splitlines():
            m = re.match(r"spell\s+(\d+)\s+(.+)$", line)
            if m:
                out[int(m.group(1))] = m.group(2).strip()
    return out


def nearest(ts, t):
    return min(abs(u - t) for u in ts) if ts else None


def together(logs, a, b):
    """{presses, rate, chance, dt}: of A's presses, how many have B within
    NEAR s; chance: B's presses spread evenly; dt: the median gap of those"""
    n = hits = 0
    dts, chance = [], []
    for end, pr in logs:
        ta, tb = pr.get(a), pr.get(b)
        if not ta or not tb:
            continue
        for t in ta:
            n += 1
            d = nearest(tb, t)
            if d <= NEAR:
                hits += 1
                dts.append(d)
        chance += [min(1.0, len(tb) * 2 * NEAR / max(end, 1.0))] * len(ta)
    return {"presses": n, "rate": hits / n if n else 0.0,
            "chance": statistics.mean(chance) if chance else 0.0,
            "dt": statistics.median(dts) if dts else None}


def drift(end, pr, a, b, limit=None):
    """the furthest a press of A sits from the nearest B, over A's presses
    with the time to press B after them (before end - limit; with no limit,
    before end - the ladder's top); None when A or B wasn't pressed or no
    press of A can be judged"""
    ta, tb = pr.get(a), pr.get(b)
    if not ta or not tb:
        return None
    room = LADDER[-1] if limit is None else limit
    ds = [nearest(tb, t) for t in ta if t <= end - room]
    return max(ds) if ds else None


def judged(logs, a, b, limit):
    return [d for d in (drift(e, pr, a, b, limit) for e, pr in logs) if d is not None]


def told(logs, a, b, limit):
    """(logs judged, logs told they drifted) at this limit"""
    ds = judged(logs, a, b, limit)
    return len(ds), sum(1 for d in ds if d > limit)


def pick_limit(logs, a, b):
    for lim in LADDER:
        n, w = told(logs, a, b, lim)
        if n >= 10 and w / n <= FAIR:
            return lim
    return None


def held_out(logs, a, b):
    """(logs judged, logs told wrongly): each log by the limit the others give"""
    n = w = 0
    for i, (e, pr) in enumerate(logs):
        rest = logs[:i] + logs[i + 1:]
        lim = pick_limit(rest, a, b)
        d = drift(e, pr, a, b, lim if lim is not None else LADDER[-1])
        if d is None:
            continue
        n += 1
        if lim is None or d > lim:
            w += 1
    return n, w


def shared_ids(bundle):
    """spell ids pressed by SHARED_CLASSES classes or more"""
    by = defaultdict(set)
    for k in bundle:
        if not str(k).startswith("__acc_"):
            continue
        for spec, st in (bundle[k] or {}).items():
            if not isinstance(st, dict):
                continue
            cls = spec.split(":")[0]
            for p in st.get("parses") or []:
                x = cw.log_presses(p) if isinstance(p, dict) else None
                if x:
                    for sid in x[1]:
                        by[sid].add(cls)
    return {sid for sid, c in by.items() if len(c) >= SHARED_CLASSES}


def triggered(bundle):
    """{spec: spell ids the build marks as triggered}, over its profiles"""
    out = defaultdict(set)
    for k, v in bundle.items():
        if str(k).startswith("__") or not isinstance(v, dict):
            continue
        for spec, prof in v.items():
            if isinstance(prof, dict):
                for x in (prof.get("castLinks") or {}).get("triggered") or []:
                    try:
                        out[spec].add(int(x))
                    except (TypeError, ValueError):
                        pass
    return out


def spec_logs(bundle):
    """{spec: (difficulty, [(end, presses)], [eid, ...])}: a damage spec's
    raid logs of the difficulty most of them came from"""
    per = defaultdict(lambda: defaultdict(list))
    eids = defaultdict(set)
    for k in sorted(bundle):
        if not str(k).startswith("__acc_"):
            continue
        eid = str(k)[6:]
        for spec, st in sorted((bundle[k] or {}).items()):
            if not isinstance(st, dict) or st.get("difficulty") not in cw.DIFFICULTIES:
                continue
            if st.get("role") not in DAMAGE:
                continue
            logs = [x for x in (cw.log_presses(p) for p in (st.get("parses") or []) if isinstance(p, dict)) if x]
            per[spec][st.get("difficulty")] += logs
            eids[(spec, st.get("difficulty"))].add(eid)
    out = {}
    for spec, by in per.items():
        diff = max(by, key=lambda d: len(by[d]))
        out[spec] = (diff, by[diff], sorted(eids[(spec, diff)]))
    return out


def spec_pairs(logs, leave_out, names=None):
    """[(a, b, limit, figures)] kept for one spec, strongest first"""
    names = names or {}
    ids = [s for s in cw.cooldown_ids(logs) if s not in leave_out]
    out = []
    for i, a in enumerate(ids):
        for b in ids[i + 1:]:
            if names.get(a) is not None and names.get(a) == names.get(b):
                continue
            best = None
            for x, y in ((a, b), (b, a)):
                t = together(logs, x, y)
                if best is None or t["rate"] > best[2]["rate"]:
                    best = (x, y, t)
            x, y, t = best
            if t["presses"] < MIN_PRESSES or t["rate"] < SHARE or t["rate"] < CHANCE_X * t["chance"]:
                continue
            if t["dt"] is None or t["dt"] <= MACRO:
                continue
            lim = pick_limit(logs, x, y)
            if lim is None:
                continue
            n, w = held_out(logs, x, y)
            t = dict(t, limit=lim, heard=n, wrong=w)
            if n and w / n <= FAIR:
                out.append((x, y, lim, t))
    out.sort(key=lambda r: -r[3]["rate"])
    return out


def build(bundle, log=None, names=None):
    """{eid: {spec: {"p": [[a, b, limit], ...], "diff"}}} and the report
    {spec: [(a, b, limit, figures)]}"""
    leave_out = bighits.defensives() | shared_ids(bundle) | RAID_HASTE
    trig = triggered(bundle)
    names = game_names() if names is None else names
    out, report = {}, {}
    for spec, (diff, logs, eids) in sorted(spec_logs(bundle).items()):
        kept = spec_pairs(logs, leave_out | trig.get(spec, set()), names)
        report[spec] = kept
        if not kept:
            continue
        for eid in eids:
            out.setdefault(eid, {})[spec] = {"p": [[a, b, lim] for a, b, lim, _t in kept], "diff": diff}
    if log:
        log("  burst pairs: %d of %d damage specs have a rule (%s)" % (
            sum(1 for v in report.values() if v), len(report),
            ", ".join(s for s, v in sorted(report.items()) if v) or "none"))
    return out, report
