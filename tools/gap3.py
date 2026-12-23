#!/usr/bin/env python3
"""Top players' casting gaps over 3 s a minute (release 2.0, task 12c part 3).

Quick Wins' third healer block counts the player's gaps of more than 3 s,
up to their first death, from the client's own counter. This gives each
raid profile (spec and boss) and hero bucket the same figure for top
players: gaps over 3 s per minute, p10 / p50 / p90 and the number of logs,
from the cast logs the build cache already holds. No network call.

Same rule as `gapDist` (gaps.py, ruling 007): the client's counter
transcribed, failures inferred, unended empowers closed, counted until the
player's own first death (ruling 6.1). A log the gap reference left out
(gapSkip: died within 30 s, no death time, deaths unreadable) or counted
under another gap rule is left out here too. At least 5 logs, as gapDist.
The only change is the cut: a gap counts when it is over 3 s, not 2 s.

Caveat (gaps.py): a log cannot see a channel end, so for top players a
long channel reads as idle time after its first second; empowers are held
as the client holds them.

The shipped form, per profile and hero bucket:
    gap3Dist = { p10, p50, p90, logs }   (gaps over 3 s per minute)

Offline: reads the cache the build already holds; stdlib only.
"""
import gaps as _gaps

CUT = 3.0          # seconds: a gap over this counts (Quick Wins' block 3)
MIN_LOGS = 5       # the same floor as gapDist and cpmDist
LIFE_TYPES = {"b": "begincast", "c": "cast", "f": "cast", "s": "empowerstart", "e": "empowerend"}


def life_events(life):
    """[{type, abilityGameID, _t}] in seconds from the start, from a cached
    `life` ({v:1, ids, ev, death}); the same reading as blueprint_fetch"""
    if not (isinstance(life, dict) and life.get("v") == 1):
        return None
    ids, t, out = life.get("ids") or [], 0, []
    for tok in (life.get("ev") or "").split():
        code, rest = tok[0], tok[1:]
        idx, _, dt = rest.partition(":")
        t += int(dt)
        out.append({"type": LIFE_TYPES[code], "abilityGameID": ids[int(idx)] or None, "_t": t / 1000.0})
    return out


def row_rate(row, cut=CUT):
    """(gaps over `cut` per minute, deadSeconds per minute) for one cached
    log row, or None when the gap reference leaves it out"""
    if not isinstance(row, dict) or row.get("gapSkip"):
        return None
    if row.get("gapRule") != _gaps.GAP_REF_VERSION:
        return None
    life = row.get("life")
    ev = life_events(life)
    dur = row.get("dur")
    if not ev or not dur or dur <= 1:
        return None
    death = life.get("death")
    until = death / 1000.0 if isinstance(death, (int, float)) else None
    if row.get("gapDied") and until is None:
        return None
    if until is not None and until < _gaps.GAP_MIN_ALIVE:
        return None
    s = _gaps.log_gaps(ev, empower="as_cast", failed="infer", until=until, dead=cut)
    span = min(until, dur) if until is not None else dur
    return s["dead"] * 60.0 / span, s["deadSeconds"] * 60.0 / span


def dist(values):
    """[p10, p50, p90, n], interpolated as gapDist is; None under MIN_LOGS"""
    v = sorted(values)
    if len(v) < MIN_LOGS:
        return None

    def pct(q):
        pos = q * (len(v) - 1)
        lo = int(pos)
        hi = min(lo + 1, len(v) - 1)
        return v[lo] + (v[hi] - v[lo]) * (pos - lo)
    return [round(pct(0.10), 2), round(pct(0.50), 2), round(pct(0.90), 2), len(v)]


def build(multi, log=print):
    """{eid: {spec: {"all": dist, "heroes": {hero: dist}}}} from the bundle's
    cached cast logs (`__acc_<eid>`), and the self-check: how many logs'
    2 s figure, recounted here from the same lifecycle, matches the cached
    `gap` the reference was built from."""
    out, same, checked = {}, 0, 0
    for k in sorted(multi):
        if not str(k).startswith("__acc_"):
            continue
        eid = str(k)[6:]
        for spec, st in sorted((multi[k] or {}).items()):
            if not isinstance(st, dict):
                continue
            allv, heroes = [], {}
            for r in st.get("parses") or []:
                rr = row_rate(r)
                if rr is None:
                    continue
                if isinstance(r.get("gap"), (int, float)):
                    two = row_rate(r, cut=_gaps.DEAD_GCD)
                    checked += 1
                    same += 1 if two and abs(two[1] - r["gap"]) <= 0.01 else 0
                allv.append(rr[0])
                if r.get("hero") is not None:
                    heroes.setdefault(str(r["hero"]), []).append(rr[0])
            d = dist(allv)
            if d:
                hd = {h: dist(v) for h, v in heroes.items()}
                out.setdefault(eid, {})[spec] = {"all": d, "heroes": {h: x for h, x in hd.items() if x}}
    if log:
        log("  gaps over 3 s: %d profiles; the 2 s figure recounted from the cached lifecycle matches the cached one"
            " on %d of %d logs" % (sum(len(v) for v in out.values()), same, checked))
    return out
