#!/usr/bin/env python3
"""When most top players press a defensive (spec research, Dec 25).

For each spec and raid boss, from the cached cast logs of top players, and
for each defensive on the addon's own lists (MM_Core.lua's class, racial
and group defensives): the moments in the fight where more than half of
the top players still in it press that defensive within 3 s.

  * one defensive at a time: a moment says "top players press Obsidian
    Scales here", never "a defensive answers this hit", so a defensive is
    never tied to a hit top players don't use it for;
  * at least 10 top players still in the fight, and nothing in the first
    10 s (the opener, not a hit);
  * a defensive pressed on its own timer (3 in 4 of the uses its measured
    cooldown allows, or more) has no moments: it follows its own clock.
    Nor one with a measured cooldown under 25 s (a mitigation button);
  * two peaks closer than 10 s are one moment, the stronger;
  * fair, as every other line (cdwindows, cooldown_timing, burstpairs): a
    defensive more than 1 in 10 of the top players' logs on this boss never
    press has no moments, since "you didn't press it" would be wrong for
    them (owner, Dec 25: dropped Guardian of Ancient Kings on Ula'tek and
    four others at 3 to 5 of 20).

The shipped form, per raid profile:
    defMoments = { [spell id] = { { seconds, percent }, ... }, ... }
        whole seconds from the pull, in time order, and the percent of the
        top players still in the fight who press it then
    defMomentsDiff = "mythic"   the difficulty the logs came from

Offline: reads the cache the build already holds; stdlib only.
"""
import math
import re
import statistics
from pathlib import Path

import cdwindows as cw
import gamelists

HALF = 3.0          # a press within 3 s of the moment
SHARE = 0.5         # more than half of the top players still in the fight
ALIVE = 10          # and at least this many still in it
FROM = 10.0         # presses in the first 10 s are the opener
DEF_CD = 25.0       # a measured cooldown under this: a button, not a defensive
TIMER = 0.75        # pressed on its own timer
STEP = 0.5          # the scan's step, in seconds
APART = 2 * HALF + 4    # two peaks closer than this are one moment
FAIR = 0.10         # 1 in 10: more logs than this never pressing it, no moments

ADDON = Path(__file__).resolve().parent.parent / "addon" / "Hindsight"


def defensives(addon=ADDON):
    """the addon's defensive lists: class, racial and group (GameLists.lua,
    task 16)"""
    return gamelists.defensive_ids(addon)


def measured_cd(logs, sid):
    """the 10th percentile of the gaps between two presses (1 s or more),
    from 5 gaps or more; else None"""
    gaps = []
    for _e, pr in logs:
        ts = pr.get(sid, [])
        gaps += [b - a for a, b in zip(ts, ts[1:]) if b - a >= 1.0]
    if len(gaps) < 5:
        return None
    gaps.sort()
    i = (len(gaps) - 1) * 0.10
    lo, hi = math.floor(i), math.ceil(i)
    return gaps[lo] + (gaps[hi] - gaps[lo]) * (i - lo)


def on_timer(logs, sid, cd):
    """uses a kill against the uses the cooldown allows, median over the
    logs that press it"""
    r = [len(pr.get(sid, ())) / (math.floor(e / cd) + 1) for e, pr in logs if pr.get(sid) and e > 0]
    return bool(r) and statistics.median(r) >= TIMER


def moments(logs, sid):
    """[(seconds, share, alive)] for one defensive; logs: [(end, presses)]"""
    rows = [(e, [t for t in pr.get(sid, ()) if t >= FROM]) for e, pr in logs]
    if len(rows) < ALIVE:
        return []
    top = max(e for e, _ in rows)
    scan = []
    k = int(math.ceil(FROM / STEP))
    while k * STEP <= top:
        c = k * STEP
        alive = [ts for e, ts in rows if e >= c + HALF]
        if len(alive) >= ALIVE:
            hit = sum(1 for ts in alive if any(abs(t - c) <= HALF for t in ts))
            scan.append((c, hit / len(alive), len(alive)))
        k += 1
    # a peak is a run of equal shares higher than both neighbours; its
    # moment is the run's middle (a press at 2:10 reads the same share from
    # 2:07 to 2:13)
    peaks, i = [], 0
    while i < len(scan):
        j = i
        while j + 1 < len(scan) and scan[j + 1][1] == scan[i][1] and scan[j + 1][0] - scan[j][0] <= STEP:
            j += 1
        c0, s, a = scan[i]
        lo = scan[i - 1][1] if i else 0
        hi = scan[j + 1][1] if j + 1 < len(scan) else 0
        if s > SHARE and s >= lo and s >= hi:
            c = (c0 + scan[j][0]) / 2
            if peaks and c - peaks[-1][0] < APART:
                if s > peaks[-1][1]:
                    peaks[-1] = (c, s, a)
            else:
                peaks.append((c, s, a))
        i = j + 1
    return peaks


def never_share(logs, sid):
    """the share of the logs that never press it"""
    return sum(1 for _e, pr in logs if not pr.get(sid)) / len(logs) if logs else 1.0


def profile(logs, ids):
    """{spell id: [[whole seconds, percent], ...]} for one spec and boss"""
    out = {}
    for sid in sorted(ids):
        if not any(pr.get(sid) for _e, pr in logs):
            continue
        if never_share(logs, sid) > FAIR:
            continue
        cd = measured_cd(logs, sid)
        if cd is not None and (cd < DEF_CD or on_timer(logs, sid, cd)):
            continue
        got = [[int(round(c)), int(round(100 * s))] for c, s, _a in moments(logs, sid)]
        if got:
            out[sid] = got
    return out


def build(bundle, ids=None, log=None):
    """{eid: {spec: {"m": {sid: [[t, pct], ...]}, "diff": difficulty}}} for every
    cached raid spec and boss with enough logs"""
    ids = defensives() if ids is None else set(ids)
    out, n_spec, n_m = {}, 0, 0
    for k in sorted(bundle):
        if not str(k).startswith("__acc_"):
            continue
        eid = str(k)[6:]
        for spec, st in sorted((bundle[k] or {}).items()):
            if not isinstance(st, dict) or st.get("difficulty") not in cw.DIFFICULTIES:
                continue
            logs = [x for x in (cw.log_presses(p) for p in (st.get("parses") or []) if isinstance(p, dict)) if x]
            if len(logs) < ALIVE:
                continue
            m = profile(logs, ids)
            if m:
                out.setdefault(eid, {})[spec] = {"m": m, "diff": st.get("difficulty")}
                n_spec += 1
                n_m += sum(len(v) for v in m.values())
    if log:
        log("  defensive moments: %d profiles, %d moments (more than half of top players press it within %g s)"
            % (n_spec, n_m, HALF))
    return out
