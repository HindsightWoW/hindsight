#!/usr/bin/env python3
"""The cooldown timeline's rows (PLAN-2.0 task 12d, part 2).

For each spec, the buttons the timeline in Deep dive draws a row for: the
cooldowns, defensives and mitigation buttons its spec file lists
(docs/coach/specs/, spec_research.py), with the measured cooldown and,
once the cache has buff bars (tools/buffbars.py, --timelines), how long
its buff is up.

  * the kinds: burst, healing and long cooldowns, personal defensives,
    raid cooldowns, externals and mitigation buttons, by
    spec_research.kind_of, with its cut (pressed in 3 in 10 logs or more,
    a class defensive always). Per spec, over every raid boss: the same
    rows on every boss.
  * left out: a release (Stasis's 370564; the timeline draws it as its
    press), a stored press let out later (GameLists' storedRelease:
    Stasis's Dream Breath, 355941, screenshot fix 3), GameLists' cantPress, items and consumables (the spec file
    lists them as their own kinds), and a second id of one button
    (GameLists' sameButton: Shield Charge's 385954, follow-up 3) when the
    button has its row: the addon counts a press of either id on it, and
    so does the active time here. Owner, Dec 27 (after 804b4f4): also
    GameLists' notTimed (forms, damage over time, channels, casts,
    movement, utility and the raid's calls: never a cooldown to time),
    its potions, and its releases (a second press of one use: Alter
    Time's return, Unity Within, Frostwyrm's Fury's 1265384).
  * a tank's damage cooldowns (GameLists' tankBurst) are "burst", so a
    potion or trinket can be judged with them (itemburst.py).
  * the cooldown: the spec file's measured cooldown, the 10th percentile
    of top players' gaps between two presses. A spell with charges shows
    its charge gap. 0 when there are too few gaps to say.
  * active: the median time its buff was up, from the cache's bars
    (parse life.buffs.own, buffbars.py). Its aura is the one with the
    spell's own id, else the aura that starts within 1 s of 8 in 10 of its
    presses or more. 5 bars or more; bars that ended early (a shield
    broken) are left out, and so are bars another press refreshed (a
    press while it was up: buffbars.py keeps one bar), so it is how long
    one press lasts, the length the addon's uptime counts per press
    (NS.TankUptime, Dec 26). Without bars, no active time.

The shipped form, per raid profile (a copy, as cdWindows):
    cdRows = { { spell id, cooldown s, kind[, active s] }, ... }
        kind: "burst", "heal", "long", "def", "raid", "ext" or "mit";
        in the spec file's kind order, then most pressed first

Offline: reads the cache the build already holds; stdlib only.
"""
import statistics
from collections import defaultdict
from pathlib import Path

import cooldown_timing as ct
import gamelists
import spec_research as sr

KINDS = {"burst cooldown": "burst", "healing cooldown": "heal", "long cooldown": "long",
         "personal defensive": "def", "raid cooldown": "raid", "external (one ally)": "ext",
         "mitigation button": "mit"}
ORDER = [k for k in sr.KIND_ORDER if k in KINDS]
RELEASES = {370564}       # a release: drawn as its press (Rotation.lua's TIMING_RELEASES); GameLists' releases too
ON_BY = 1.0               # a bar starting this soon after a press is its buff
MATCH = 0.8               # of the spell's presses, this share or more
MIN_BARS = 5              # bars needed for an active time

ADDON = Path(__file__).resolve().parent.parent / "addon" / "Hindsight"


def own_bars(parse):
    """aura id -> [(on s, off s, early)], the player's own bars in one parse
    (life.buffs.own, buffbars.py's form), or {} without them"""
    life = parse.get("life") if isinstance(parse, dict) else None
    b = life.get("buffs") if isinstance(life, dict) else None
    own = b.get("own") if isinstance(b, dict) else None
    out = {}
    for k, bars in (own or {}).items():
        try:
            aid = int(k)
        except (TypeError, ValueError):
            continue
        got = []
        for x in bars or ():
            if isinstance(x, (list, tuple)) and len(x) >= 2:
                got.append((x[0] / 1000.0, x[1] / 1000.0, bool(x[2]) if len(x) > 2 else False))
        if got:
            out[aid] = got
    return out


def active_time(logs, sid):
    """the median seconds its buff is up, or None. logs: [(presses, bars)]"""
    pressed = [(pr.get(sid) or [], bars) for pr, bars in logs if pr.get(sid) and bars]
    if not pressed:
        return None
    aura = sid if any(sid in bars for _ts, bars in pressed) else None
    if aura is None:
        total = sum(len(ts) for ts, _b in pressed)
        hits = defaultdict(int)
        for ts, bars in pressed:
            for aid, bs in bars.items():
                hits[aid] += sum(1 for t in ts if any(t <= on <= t + ON_BY for on, _o, _e in bs))
        best = sorted(hits.items(), key=lambda kv: (-kv[1], kv[0]))
        if not best or best[0][1] < MATCH * total:
            return None
        aura = best[0][0]
    durs = []
    for ts, bars in pressed:
        for on, off, early in bars.get(aura, ()):
            if early or off <= on:
                continue
            if any(on < t < off for t in ts):   # refreshed: longer than one press
                continue
            if aura == sid or any(t <= on <= t + ON_BY for t in ts):
                durs.append(off - on)
    if len(durs) < MIN_BARS:
        return None
    return round(statistics.median(durs), 1)


def spec_parses(d, spec):
    """[(presses, bars)] for every raid log of one spec"""
    out = []
    for b in sr.raid_bosses(d):
        acc = d.get("__acc_" + b, {}).get(spec)
        if not isinstance(acc, dict):
            continue
        for p in acc.get("parses") or ():
            ev = ct.decode_life(p.get("life")) if isinstance(p, dict) else None
            if ev:
                out.append((ct.presses(ev), own_bars(p)))
    return out


def merged(logs, sid, aliases):
    """logs with the presses of a button's other ids counted as its own"""
    if not aliases:
        return logs
    out = []
    for pr, bars in logs:
        pr2 = dict(pr)
        pr2[sid] = sorted(list(pr.get(sid) or ()) + [t for a in aliases for t in pr.get(a) or ()])
        out.append((pr2, bars))
    return out


def rows(d, spec, L, nm, shared, pre, cant=(), same=None, stored=(), skip=(), burst=()):
    """[[sid, cooldown s, kind(, active s)], ...] for one spec. skip: ids
    that are never a row (GameLists' notTimed, its notTimedFor on this
    spec, byWindow, potions, releases); burst:
    the spec's ids shipped as "burst" (a tank's damage cooldowns)"""
    a = sr.analyse_kinds(d, spec, L, nm, shared, pre)
    st, kinds = a["stats"], a["kinds"]
    same = same or {}
    kinds = {sid: (("burst cooldown", "GameLists tankBurst") if sid in burst and k in KINDS else (k, src))
             for sid, (k, src) in kinds.items()}
    keep = [sid for sid, (k, _src) in kinds.items()
            if k in KINDS and sid not in RELEASES and sid not in cant and sid not in stored and sid not in skip]
    keep = [sid for sid in keep if not (sid in same and same[sid] in keep)]    # drawn on its button's row
    keep.sort(key=lambda sid: (ORDER.index(kinds[sid][0]), -st[sid]["share"], sid))
    logs = spec_parses(d, spec)
    out = []
    for sid in keep:
        cd = st[sid]["cd"]
        row = [sid, int(round(cd)) if cd else 0, KINDS[kinds[sid][0]]]
        act = active_time(merged(logs, sid, [a_ for a_, b_ in same.items() if b_ == sid]), sid)
        if act:
            row.append(act)
        out.append(row)
    return out


def not_timed(gl):
    """ids that are never a timeline row: GameLists' notTimed, its potions
    and its releases (owner, Dec 27, after 804b4f4); and byWindow, the raid
    utility and movement cooldowns whose row comes only with a window the
    addon is shipped (cdWindows, after 3b19d02)"""
    out = set(gl.get("notTimed") or {}) | set(gl.get("releases") or {}) | RELEASES
    out |= set(gl.get("byWindow") or {})
    out |= {int(k) for k, v in (gl.get("consumables") or {}).items() if v == "potion"}
    return out


def build(d, log=None, addon=ADDON):
    """{spec: rows} for every spec with raid logs in the cache"""
    L = sr.addon_lists(addon)
    nm = sr.names()
    gl = gamelists.load(addon)
    cant = set(gl.get("cantPress") or {})
    same = dict(gl.get("sameButton") or {})
    stored = set(gl.get("storedRelease") or {})
    # a second id logged with another spell's press (sameCast, the Deep dive
    # cleanup, addition B): not a press either
    stored |= set(gl.get("sameCast") or {})
    skip = not_timed(gl)
    tank_burst = {k: set(v) for k, v in (gl.get("tankBurst") or {}).items()}
    # a spell that is no cooldown on one spec (notTimedFor: Innervate on a
    # damage or tank druid, owner, Dec 27, after 3b19d02)
    skip_for = {k: set(v) for k, v in (gl.get("notTimedFor") or {}).items()}
    specs = sorted({s for b in sr.raid_bosses(d) for s in d[b] if not str(s).startswith("__")})
    pre = {}
    for spec in specs:
        lg = sr.spec_logs(d, spec)
        if lg:
            pre[spec] = (lg, sr.spell_stats(lg))
    shared = sr.shared_ids({spec: v[1] for spec, v in pre.items()})
    out, n_rows, n_act = {}, 0, 0
    for spec in sorted(pre):
        r = rows(d, spec, L, nm, shared, pre[spec], cant, same, stored, skip | skip_for.get(spec, set()),
                 tank_burst.get(spec, ()))
        if r:
            out[spec] = r
            n_rows += len(r)
            n_act += sum(1 for x in r if len(x) > 3)
    if log:
        log("  cooldown timeline rows: %d specs, %d rows, %d with an active time" % (len(out), n_rows, n_act))
    return out
