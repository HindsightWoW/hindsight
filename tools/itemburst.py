#!/usr/bin/env python3
"""Potions and on-use trinkets, judged against the player's own cooldowns
(owner, Dec 27).

A potion's clock time follows the raid's Bloodlust call, so a clock time
says little. What top players do is drink it, or press a trinket, with one
of their own burst cooldowns. Per spec and raid boss (the boss's logs, at
their own difficulty, Mythic or Heroic, as every other per-boss line),
from top players' cached cast logs:

  * WITH A COOLDOWN: for each potion (GameLists' consumables marked
    "potion"; Potion of Recklessness is one since Dec 27, after 804b4f4)
    and each on-use trinket, the spec's burst or healing
    cooldown (cdRows "burst" or "heal") it is most often pressed with: of
    its presses, the share with a press of that cooldown within 5 s. The
    claim "Top players drink Light's Potential with Dragonrage" is kept
    where burstpairs.py keeps a pair of cooldowns: 6 in 10 of its presses
    or more, three times what chance gives, a limit (the smallest of 5,
    10, 15, 20 and 30 s) at which 1 in 10 of the logs or fewer would be
    told it drifted, and, held out, each log judged by the limit the
    others give, 1 in 10 or fewer told wrongly. A log is judged only when
    it pressed both: one with no potion is never told about the potion.
  * TRINKETS: an on-use spell top players press is one three classes or
    more press (burstpairs.shared_ids: items and racials), not a potion,
    a defensive, the raid's Bloodlust family, NOT_TRINKETS (health
    potions, healthstones, Glide), a spell the build marks as
    triggered, or one GameLists says can't be pressed (cantPress,
    firesByItself, sameCast, storedRelease). Only where 10 of the boss's
    logs or more, and half or more, pressed it: "the same trinket as at
    least 10 of 20 top players". The addon says it only to a player who
    wears it (the trinket's on-use spell is the same id); a racial never
    matches a trinket, so it is never said.
  * BEFORE THE PULL: the share of logs with a potion press before the
    pull (a press at a negative time). Said ("Top players drink a potion
    before the pull. You didn't.") where 9 in 10 of the other logs did, for
    each held-out log, and 1 in 10 or fewer would be told wrongly. The
    November cache's logs start at the pull, so none is there to count
    yet: nothing is said until logs carry the seconds before it. The
    planned data run (--timelines) stores each log's casts from 10 s
    before the fight starts as life["pre"] (encode_life's form, negative
    times); with_pre reads them in.

The shipped form, per raid profile:
    itemBurst = { { item spell id, cooldown id, limit s, "potion" or "trinket" }, ... }
    itemBurstDiff = "mythic"         the logs' difficulty
    prePot = true                    only where the line before the pull passes

Offline: reads the cache the build already holds; stdlib only.
"""
from collections import defaultdict

import bighits
import burstpairs as bp
import cdwindows as cw
import gamelists

MIN_LOGS = 10         # logs that pressed it (and its cooldown): 10 of 20
TRINKET_SHARE = 0.5   # a trinket: half the boss's logs or more pressed it
PRE_SHARE = 0.9       # before the pull: 9 in 10 of the other logs did
BURST_KINDS = ("burst", "heal")
# Potions top players press that GameLists' consumables don't list. Each is
# judged as a potion here ("drink"), never as a trinket; GameLists, and its
# "Top players use it" line, are left as they are.
# Pressed by three classes or more, but no trinket: a health potion, the
# healthstones, and Glide (a racial). Never a trinket claim.
NOT_TRINKETS = {6262: "Healthstone", 452930: "Demonic Healthstone",
                1295247: "Concentrated Silvermoon Health Potion", 131347: "Glide", 358733: "Glide"}


def potion_ids(addon=gamelists.ADDON):
    """GameLists' consumables marked "potion" """
    listed = {int(k) for k, v in (gamelists.load(addon).get("consumables") or {}).items() if v == "potion"}
    return sorted(listed)


def not_pressable(addon=gamelists.ADDON):
    """ids GameLists says are never a press"""
    gl = gamelists.load(addon)
    out = set()
    for k in ("cantPress", "firesByItself", "sameCast", "storedRelease"):
        out |= {int(x) for x in (gl.get(k) or {})}
    return out


def burst_ids(rows):
    """a spec's burst and healing cooldowns, from its cdRows"""
    return [int(r[0]) for r in rows or () if len(r) > 2 and r[2] in BURST_KINDS]


def best_partner(logs, item, bursts):
    """(cooldown id, figures) for the cooldown `item` is pressed with, kept
    by the burst-pair rule, or None"""
    best = None
    for b in bursts:
        if b == item:
            continue
        both = [x for x in logs if x[1].get(item) and x[1].get(b)]
        if len(both) < MIN_LOGS:
            continue
        t = bp.together(logs, item, b)
        if not t["presses"] or t["rate"] < bp.SHARE or t["rate"] < bp.CHANCE_X * t["chance"]:
            continue
        lim = bp.pick_limit(logs, item, b)
        if lim is None:
            continue
        n, w = bp.held_out(logs, item, b)
        if not n or w / float(n) > bp.FAIR:
            continue
        if best is None or t["rate"] > best[1]["rate"]:
            best = (b, dict(t, limit=lim, heard=n, wrong=w, users=len(both)))
    return best


def pre_told_wrongly(pre):
    """(told wrongly, logs) over one bool a log (a potion before the pull):
    told "You didn't" when 9 in 10 of the others did and it didn't"""
    n, k = len(pre), sum(1 for x in pre if x)
    wrong = 0
    for x in pre:
        if not x and n > 1 and k / float(n - 1) >= PRE_SHARE:
            wrong += 1
    return wrong, n


def pre_pot(logs, pots):
    """(said, logs that drank before the pull, logs)"""
    pre = [any(t < 0 for p in pots for t in (pr.get(p) or ())) for _e, pr in logs]
    wrong, n = pre_told_wrongly(pre)
    said = n >= MIN_LOGS and sum(pre) >= PRE_SHARE * n and wrong <= bp.FAIR * n
    return said, sum(pre), n


def with_pre(parse, x):
    """x (cdwindows.log_presses' (end, presses)) with the casts before the
    fight started, at negative times, when the log carries them (life's
    "pre", the planned --timelines run); else x as it is"""
    life = parse.get("life") if isinstance(parse, dict) else None
    pre = cw.decode_life(life.get("pre")) if isinstance(life, dict) and isinstance(life.get("pre"), dict) else None
    if not x or not pre:
        return x
    pr = {k: list(v) for k, v in x[1].items()}
    for code, sid, t in pre:
        if code == "c" and t < 0:
            pr.setdefault(sid, []).append(t)
    return (x[0], {k: sorted(v) for k, v in pr.items()})


def boss_logs(bundle):
    """{(eid, spec): (difficulty, [(end, presses)])}, raid bosses only"""
    out = {}
    for k in sorted(bundle):
        if not str(k).startswith("__acc_"):
            continue
        eid = str(k)[6:]
        for spec, st in sorted((bundle[k] or {}).items()):
            if not isinstance(st, dict) or st.get("difficulty") not in cw.DIFFICULTIES:
                continue
            logs = [x for x in (with_pre(p, cw.log_presses(p)) for p in (st.get("parses") or [])
                                if isinstance(p, dict)) if x]
            if logs:
                out[(eid, spec)] = (st.get("difficulty"), logs)
    return out


def build(bundle, rows, log=None, addon=gamelists.ADDON):
    """{eid: {spec: {"i": [[item, cooldown, limit, kind], ...], "diff", "pre"}}}
    and the report {(eid, spec): {...}}. rows: cd_rows' {spec: cdRows}."""
    pots = potion_ids(addon)
    shared = bp.shared_ids(bundle)
    trig = bp.triggered(bundle)
    skip = bighits.defensives() | bp.RAID_HASTE | not_pressable(addon) | set(pots) | set(NOT_TRINKETS)
    out, report = {}, {}
    for (eid, spec), (diff, logs) in sorted(boss_logs(bundle).items()):
        bursts = burst_ids(rows.get(spec))
        n = len(logs)
        said, npre, _n = pre_pot(logs, pots)
        rep = {"logs": n, "pre": npre, "preSaid": said, "potions": {}, "trinkets": {}}
        kept = []
        for p in pots:
            users = sum(1 for _e, pr in logs if pr.get(p))
            got = best_partner(logs, p, bursts) if bursts else None
            rep["potions"][p] = {"users": users, "kept": got}
            if got:
                kept.append([p, got[0], got[1]["limit"], "potion"])
        for t in sorted(shared - skip - trig.get(spec, set())):
            users = sum(1 for _e, pr in logs if pr.get(t))
            if users < MIN_LOGS or users < TRINKET_SHARE * n:
                continue
            got = best_partner(logs, t, bursts) if bursts else None
            rep["trinkets"][t] = {"users": users, "kept": got}
            if got:
                kept.append([t, got[0], got[1]["limit"], "trinket"])
        report[(eid, spec)] = rep
        if kept or said:
            e = out.setdefault(eid, {})[spec] = {"i": kept, "diff": diff}
            if said:
                e["pre"] = True
    if log:
        n_pot = sum(1 for v in out.values() for s in v.values() for x in s["i"] if x[3] == "potion")
        n_tr = sum(1 for v in out.values() for s in v.values() for x in s["i"] if x[3] == "trinket")
        n_pre = sum(1 for v in out.values() for s in v.values() if s.get("pre"))
        log("  potions and trinkets with a cooldown: %d potion and %d trinket claims, %d before the pull,"
            " over %d spec and boss pairs" % (n_pot, n_tr, n_pre, len(report)))
    return out, report
