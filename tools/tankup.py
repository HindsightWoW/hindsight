#!/usr/bin/env python3
"""Top tanks' mitigation uptime, counted the player's way (task 12d
follow-up 1, Dec 26).

In combat the game lists none of the player's own buffs (LATER.md, test 3),
so the addon counts a tank's uptime from the presses (Rotation.lua
NS.TankUptime): each press is up for the button's active time (cdRows,
cdrows.py), a press while it is still up refreshes the bar (one bar, as
buffbars.py reads a Refresh), counted to the death or the end. A fair
comparison counts top tanks the same way, from their own presses in the
cached cast logs, with the same active time and the same rule.

  * counted (shipped, per raid profile): over the profile's logs where the
    button was pressed, the time up counted from the presses over the time
    counted (to the death or the end), as one fraction.
  * the check (per spec, every raid boss): where a log has its buff bars
    (life.buffs.own, buffbars.py), its real uptime is the time any of the
    button's auras was up. Counted and real over the same logs, the same
    way. A button is judged only where the two are within 5 points
    (AGREE): a wider gap means the refresh rule is wrong for that spell
    (one that extends instead of restarting, perhaps), and the build log
    names it. Fewer than MIN_LOGS logs with bars: not checked, not judged.
  * a button with no active time (no bars in the cache yet): nothing.

The shipped form, added to a raid profile's tank.mitigation[button]:
    counted = fraction, countedSamples = logs   (judged buttons only)

Offline: reads the cache the build already holds; stdlib only.
"""
from collections import defaultdict

import cooldown_timing as ct
import cdrows
import spec_research as sr

AGREE = 0.05      # counted and real uptime within 5 points: judged
MIN_LOGS = 5      # logs with bars needed for the check (cdrows.MIN_BARS)


def bar_up(ts, act, stop):
    """seconds up from presses in order: each press is up for act s, a press
    while it is up refreshes the bar; from 0 to stop (Rotation.lua BarUp)"""
    up = 0.0
    ts = sorted(ts)
    for k, t in enumerate(ts):
        if t > stop:
            break
        nxt = min(ts[k + 1] if k + 1 < len(ts) else stop, stop)
        frm = max(t, 0.0)
        up += max(0.0, min(t + act, nxt) - frm)
    return up


def real_up(bars, stop):
    """seconds any of the bars [(on, off, early)] was up, from 0 to stop"""
    spans = sorted((max(0.0, on), min(off, stop)) for on, off, *_ in bars if off > 0 and on < stop)
    up, cur = 0.0, None
    for a, b in spans:
        if b <= a:
            continue
        if cur and a <= cur[1]:
            cur[1] = max(cur[1], b)
        else:
            if cur:
                up += cur[1] - cur[0]
            cur = [a, b]
    if cur:
        up += cur[1] - cur[0]
    return up


def stop_of(parse):
    """the time counted for one log: to the death, else the end"""
    life = parse.get("life") if isinstance(parse, dict) else None
    death = life.get("death") if isinstance(life, dict) else None
    dur = parse.get("dur") if isinstance(parse, dict) else None
    if isinstance(death, (int, float)) and not isinstance(death, bool) and death > 0:
        return death / 1000.0
    return float(dur) if isinstance(dur, (int, float)) and dur > 0 else None


def logs(acc):
    """[(presses, bars, stop)] for one spec on one boss"""
    out = []
    for p in (acc or {}).get("parses") or ():
        ev = ct.decode_life(p.get("life")) if isinstance(p, dict) else None
        stop = stop_of(p)
        if ev and stop:
            out.append((ct.presses(ev), cdrows.own_bars(p), stop))
    return out


def buttons_of(d, spec):
    """{button id: [aura ids]} from the spec's shipped tank block, any boss"""
    for b in sr.raid_bosses(d):
        prof = d.get(b, {}).get(spec)
        tank = prof.get("tank") if isinstance(prof, dict) else None
        if isinstance(tank, dict) and isinstance(tank.get("buttons"), dict):
            out = {}
            for k, auras in tank["buttons"].items():
                try:
                    out[int(k)] = [int(a) for a in auras or ()] or [int(k)]
                except (TypeError, ValueError):
                    continue
            return out
    return {}


def counted(lg, bid, act):
    """(fraction, logs) over the logs where the button was pressed"""
    up = secs = 0.0
    n = 0
    for pr, _bars, stop in lg:
        ts = [t for t in pr.get(bid) or () if t <= stop]
        if not ts:
            continue
        up += bar_up(ts, act, stop)
        secs += stop
        n += 1
    return (round(up / secs, 3), n) if secs > 0 else (None, 0)


def check(lg, bid, auras, act):
    """(counted, real, logs) over the logs with bars where it was pressed"""
    cu = ru = secs = 0.0
    n = 0
    for pr, bars, stop in lg:
        ts = [t for t in pr.get(bid) or () if t <= stop]
        if not ts or not bars:
            continue
        cu += bar_up(ts, act, stop)
        ru += real_up([x for a in auras for x in bars.get(a, ())], stop)
        secs += stop
        n += 1
    if secs <= 0:
        return None, None, 0
    return round(cu / secs, 3), round(ru / secs, 3), n


def build(d, rows, log=None):
    """({eid: {spec: {button: {"counted", "countedSamples"}}}},
         {spec: {button: {"counted", "real", "logs", "judged"}}})
    rows: cd_rows' {spec: [[sid, cd, kind(, act)], ...]}"""
    say = log or (lambda *_a: None)
    shipped, checked = defaultdict(dict), {}
    for spec, rr in sorted(rows.items()):
        act = {r[0]: r[3] for r in rr if len(r) > 3 and r[3]}
        btn = {b: a for b, a in buttons_of(d, spec).items() if b in act}
        if not btn:
            continue
        per_boss = {b: logs(d.get("__acc_" + b, {}).get(spec)) for b in sr.raid_bosses(d)}
        every = [x for lg in per_boss.values() for x in lg]
        res = {}
        for bid, auras in sorted(btn.items()):
            c, r, n = check(every, bid, auras, act[bid])
            ok = n >= MIN_LOGS and c is not None and abs(c - r) <= AGREE
            res[bid] = {"counted": c, "real": r, "logs": n, "judged": ok}
            if not ok:
                why = (f"counted {c:.0%} against their logs' {r:.0%} over {n} logs: the refresh rule may be wrong "
                       f"(one that extends instead of restarting?)") if n >= MIN_LOGS else (
                       f"only {n} logs with buff bars to check it against")
                say(f"  tank uptime not judged: {spec} {bid}: {why}")
                continue
            for b, lg in per_boss.items():
                frac, k = counted(lg, bid, act[bid])
                if frac is not None:
                    shipped[b].setdefault(spec, {})[bid] = {"counted": frac, "countedSamples": k}
        checked[spec] = res
    return dict(shipped), checked
