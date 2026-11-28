#!/usr/bin/env python3
"""Lay a night of /hind prepprobe records beside your own Warcraft Logs log.

Rulings 001 and 002 put death context (C1) and "Before the mechanic"
(P0a) behind measurements only a real raid night can make. In game,
`/hind prepprobe on` keeps a plain-text copy of each boss pull: BigWigs
bar stops and messages, your casts, the casts the client withheld,
empowered casts, the damage meter's abilities and each death on three
clocks. This reads those records from your SavedVariables, fetches the
same pulls from your log, and reports each gate's measurements.

    py probe_report.py --sv "<WoW>\\_retail_\\WTF\\Account\\<ACCOUNT>\\SavedVariables\\Hindsight.lua" ^
                       --log "<WoW>\\_retail_\\Logs\\WoWCombatLog-<date>.txt" --player <your character>

    or, with a Warcraft Logs upload instead of the raw file:
                       --report <code> [--report <code> ...]

    Upload the log as Public or Unlisted (the API cannot read a private
    one). WCL_CLIENT_ID and WCL_CLIENT_SECRET must be set in the window.
    Writes probe_report.md beside this script; nothing else is written
    except the usual response cache in ~/.blueprint_cache.

WHAT IT MEASURES
    Clock       the offset between Hindsight's pull clock and the log's
                fight clock, from your own casts (same ids, nearest in
                time), and how tightly they agree.
    Anchor      each BigWigs bar stop and message beside the boss
                ability's begincast and cast in the log: the spread, and
                the share with no cast within 3 s (a cancelled or
                misplaced bar).
    Target      for a tank: did the log show you took the ability, and
                does the damage meter in game list it?
    Withheld    your casts in game against your casts in the log, by id.
    Empowered   the log's empowered releases against what the client
                reported.
    Deaths      each death on the pull clock and the survival clock
                against the log; the boss-mod tick that matches the
                killing blow, and how far before it; the 300-bar cap;
                the same-pull check.

    Thresholds are the rulings', verbatim. DBM is optional (owner
    amendment, 2026-10-12): without a DBM pull, a death verdict reads
    "pass (BigWigs only)". Too little data says so
    ("not yet") rather than passing or failing. The report names
    abilities and numbers, never players.
"""
import argparse
import hashlib
import json
import os
import re
import statistics
import sys
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from validate_logs import read_lua_value   # noqa: E402

# Gates (DECISIONS.md, rulings 001 and 002).
ANCHOR_MIN_STOPS = 20          # bar stops per ability
ANCHOR_MIN_BOSSES = 3
ANCHOR_SPREAD = {"TANK": 1.0, "HEALER": 2.0}
ANCHOR_MAX_CANCEL = 0.10
MATCH_WINDOW = 3.0             # seconds: a stop with no cast this near is "no cast"
DEATH_MIN = 10
DEATH_CLOCK = 0.5
DEATH_TICK_WINDOW = 2.0
DEATH_TICK_SHARE = 0.80
DEATH_LOOKBACK = 10.0          # how far before a death a cause-matched tick is sought
PULL_MATCH = 20.0              # seconds between the probe's wall clock and the fight start
LONG_PULL = 300.0


# ------------------------------------------------------------ reading
def seq(x):
    """A Lua array as a list, whichever way the reader returned it."""
    if isinstance(x, list):
        return x
    if isinstance(x, dict):
        keys = sorted(k for k in x if isinstance(k, int))
        return [x[k] for k in keys]
    return []


def load_probe_log(text):
    """The probe records from Hindsight.lua (account SavedVariables)."""
    m = re.search(r"^HindsightDB\s*=\s*", text, re.M)
    if not m:
        return []
    db, _ = read_lua_value(text, m.end())
    if not isinstance(db, dict):
        return []
    return [r for r in seq(db.get("probeLog")) if isinstance(r, dict) and r.get("v") == 1]


def stops_of(rec):
    s = rec.get("stops") or {}
    out = []
    for t, text in zip(seq(s.get("t")), seq(s.get("text"))):
        m = re.match(r"^(.*?)\s*\((\d+)\)$", str(text))
        out.append((float(t), (m.group(1) if m else str(text)).strip()))
    return out


def msgs_of(rec):
    m = rec.get("msgs") or {}
    return [(float(t), str(x), int(i or 0)) for t, x, i in
            zip(seq(m.get("t")), seq(m.get("text")), seq(m.get("id")))]


def casts_of(rec):
    c = rec.get("casts") or {}
    return [(float(t), int(i)) for t, i in zip(seq(c.get("t")), seq(c.get("id"))) if i]


# ------------------------------------------------------------ small stats
def pct(vals, q):
    v = sorted(vals)
    if not v:
        return None
    k = (len(v) - 1) * q
    lo = int(k)
    hi = min(lo + 1, len(v) - 1)
    return v[lo] + (v[hi] - v[lo]) * (k - lo)


def spread(vals):
    """p90 - p10: the width the middle 80% of the values span."""
    if len(vals) < 2:
        return None
    return pct(vals, 0.9) - pct(vals, 0.1)


# ------------------------------------------------------------ matching
def match_fight(rec, fights, report_start_ms):
    """The fight this probe record describes: same encounter, nearest start."""
    best, bestd = None, None
    for f in fights or []:
        if rec.get("enc") is not None and f.get("encounterID") != rec.get("enc"):
            continue
        start = (report_start_ms + f["startTime"]) / 1000.0
        d = abs(start - float(rec.get("wall") or 0))
        if d <= PULL_MATCH and (bestd is None or d < bestd):
            best, bestd = f, d
    return best


def align_offset(addon_casts, log_casts):
    """Seconds to add to the pull clock to land on the fight clock.

    From your own casts: every same-id pair within 20 s votes, the
    densest 0.1 s bin wins, and the median of the pairs near it is the
    offset. Returns (offset, residual spread, pairs) or (None, None, 0).
    """
    by = {}
    for t, i in log_casts:
        by.setdefault(i, []).append(t)
    diffs = []
    for t, i in addon_casts:
        for lt in by.get(i, ()):
            d = lt - t
            if abs(d) <= 20:
                diffs.append(d)
    if not diffs:
        return None, None, 0
    bins = {}
    for d in diffs:
        b = round(d * 10)
        bins[b] = bins.get(b, 0) + 1
    mode = max(bins, key=lambda b: (bins[b] + bins.get(b - 1, 0) + bins.get(b + 1, 0), -abs(b))) / 10.0
    near = [d for d in diffs if abs(d - mode) <= 0.5]
    off = statistics.median(near)
    # residuals: each addon cast against its nearest same-id log cast
    res = []
    for t, i in addon_casts:
        cands = by.get(i)
        if cands:
            r = min((lt - (t + off) for lt in cands), key=abs)
            if abs(r) <= 1.0:
                res.append(r)
    return off, spread(res), len(res)


def nearest(t, times, window=MATCH_WINDOW):
    best = None
    for x in times:
        d = x - t
        if abs(d) <= window and (best is None or abs(d) < abs(best)):
            best = d
    return best


def map_label(label, stop_times, enemy, names):
    """The log ability a BigWigs bar label stands for.

    By name first (the log's ability name equals the label), otherwise
    the ability with a begincast or cast nearest the most stops, if it
    covers at least half of them. Returns (ability id, how) or (None, why).
    """
    low = label.lower()
    named = [aid for aid, nm in names.items() if str(nm).lower() == low and aid in enemy]
    if named:
        return max(named, key=lambda a: len(enemy[a]["cast"]) + len(enemy[a]["begincast"])), "name"
    best, score = None, 0
    for aid, ev in enemy.items():
        times = ev["begincast"] + ev["cast"]
        n = sum(1 for t in stop_times if nearest(t, times) is not None)
        if n > score:
            best, score = aid, n
    if best is not None and score >= max(1, len(stop_times) / 2.0):
        return best, "timing"
    return None, "no ability lines up"


def enemy_index(events):
    """{ability id: {"begincast": [t], "cast": [t]}} from enemy cast events (seconds)."""
    out = {}
    for e in events:
        typ = e.get("type")
        if typ not in ("begincast", "cast"):
            continue
        aid = e.get("abilityGameID")
        if not aid:
            continue
        out.setdefault(aid, {"begincast": [], "cast": []})[typ].append(e["_t"])
    return out


# ------------------------------------------------------------ analysis
def analyse(pulls):
    """pulls: [{rec, fight, off, offSpread, pairs, enemy, names, own, deaths, taken}]
    Returns a dict of tables the renderer prints. Pure: no network."""
    anchor = {}          # (enc, label) -> {...}
    messages = {}        # (enc, id) -> {...}
    target = {}          # (enc, ability) -> {...}
    vis = {}             # id -> [addon, log]
    emp = {"logRelease": {}, "addonStop": 0, "addonStopIds": {}, "addonCasts": {}}
    deaths = []
    bosses = set()
    cover = {"mods": set(), "long": False, "reloadDeath": False}

    for pl in pulls:
        rec, off = pl["rec"], pl["off"]
        if off is None:
            continue
        bosses.add(rec.get("enc"))
        cover["mods"].add(rec.get("mod") or "none")
        if float(rec.get("dur") or 0) >= LONG_PULL:
            cover["long"] = True
        role = rec.get("role") or "DAMAGER"
        enemy, names = pl["enemy"], pl["names"]

        # Anchor: bar stops, by label.
        by_label = {}
        for t, label in stops_of(rec):
            by_label.setdefault(label, []).append(t + off)
        for label, times in by_label.items():
            a = anchor.setdefault((rec.get("enc"), label), {
                "label": label, "enc": rec.get("enc"), "boss": rec.get("label"),
                "stops": 0, "res": {"begincast": [], "cast": []}, "none": 0,
                "roles": set(), "ability": None, "how": None, "times": []})
            a["stops"] += len(times)
            a["roles"].add(role)
            a["times"].append((pl, times))
        # Messages: by spell id, matched directly.
        for t, text, mid in msgs_of(rec):
            if not mid:
                continue
            m = messages.setdefault((rec.get("enc"), mid), {
                "text": text, "id": mid, "n": 0, "res": {"begincast": [], "cast": []}, "none": 0})
            m["n"] += 1
            ev = enemy.get(mid)
            hit = False
            for typ in ("begincast", "cast"):
                d = nearest(t + off, ev[typ]) if ev else None
                if d is not None:
                    m["res"][typ].append(-d)   # stop minus cast: + means the tick is late
                    hit = True
            if not hit:
                m["none"] += 1
        # Withheld: your casts by id.
        mine = {}
        for _, i in casts_of(rec):
            mine[i] = mine.get(i, 0) + 1
        logc = {}
        for e in pl["own"]:
            if e.get("type") == "cast" and e.get("abilityGameID"):
                logc[e["abilityGameID"]] = logc.get(e["abilityGameID"], 0) + 1
        for i in set(mine) | set(logc):
            v = vis.setdefault(i, [0, 0])
            v[0] += mine.get(i, 0)
            v[1] += logc.get(i, 0)
        # Empowered: the log's releases against the client's.
        released = set()
        for e in pl["own"]:
            if e.get("type") == "empowerend" and e.get("abilityGameID"):
                a = e["abilityGameID"]
                emp["logRelease"][a] = emp["logRelease"].get(a, 0) + 1
                released.add(a)
        for a in released:
            emp["addonCasts"][a] = emp["addonCasts"].get(a, 0) + mine.get(a, 0)
        e2 = rec.get("emp") or {}
        emp["addonStop"] += int(e2.get("stop") or 0)
        for pair in seq(e2.get("ids")):
            pair = seq(pair)
            if len(pair) == 2:
                emp["addonStopIds"][int(pair[0])] = emp["addonStopIds"].get(int(pair[0]), 0) + int(pair[1])
        # Deaths.
        logd = sorted(pl["deaths"], key=lambda d: d["_t"])
        fight_abs = pl.get("fightAbs")
        for d in seq(rec.get("deaths")):
            if not isinstance(d, dict):
                continue
            rt = float(d.get("rt") or 0)
            cand = [x for x in logd if abs(x["_t"] - (rt + off)) <= 3]
            ld = min(cand, key=lambda x: abs(x["_t"] - (rt + off))) if cand else None
            row = {"boss": rec.get("label"), "enc": rec.get("enc"), "rt": rt,
                   "mt": d.get("mt"), "cause": d.get("cause"), "id": d.get("id"),
                   "kb": d.get("kb"), "log": None, "dRt": None, "dMt": None,
                   "kbOff": None, "tick": None, "tickBefore": None,
                   "capped": bool(rec.get("capT") is not None and float(rec["capT"]) < rt),
                   "same": bool(rec.get("mmSame")), "mod": rec.get("mod"),
                   "reload": bool(rec.get("reload"))}
            if rec.get("reload"):
                cover["reloadDeath"] = True
            if ld:
                row["log"] = ld["_t"]
                row["dRt"] = (rt + off) - ld["_t"]
                if d.get("mt") is not None:
                    row["dMt"] = (float(d["mt"]) + off) - ld["_t"]
                if d.get("kb") is not None and fight_abs is not None:
                    row["kbOff"] = float(d["kb"]) - (fight_abs + ld["_t"])
                kid = ld.get("killingAbilityGameID") or ld.get("abilityGameID")
                cname = str(d.get("cause") or "").lower()
                kname = str(pl["names"].get(kid, "")).lower() if kid else ""
                # The boss-mod tick that matches the killing blow: a message
                # with its spell id, or a message or bar whose name is the
                # cause's, in the 10 s before the death.
                ticks = []
                for t, text, mid in msgs_of(rec):
                    if (kid and mid == kid) or (text.lower() in (cname, kname) and text):
                        ticks.append(t)
                for t, label in stops_of(rec):
                    if label.lower() in (cname, kname) and label:
                        ticks.append(t)
                ticks = [t for t in ticks if rt - DEATH_LOOKBACK <= t <= rt + 0.5]
                if ticks:
                    tk = max(ticks)
                    row["tick"] = tk
                    row["tickBefore"] = ld["_t"] - (tk + off)
            deaths.append(row)
        # Target, for tanks: per ability that lands on you in the log.
        if role == "TANK":
            taken_client = set(int(x) for x in seq(rec.get("taken")))
            hits = {}
            for e in pl["taken"]:
                a = e.get("abilityGameID")
                if a:
                    hits.setdefault(a, []).append(e["_t"])
            for (enc, label), a in anchor.items():
                if enc != rec.get("enc"):
                    continue
                for _pl, times in a["times"]:
                    if _pl is not pl:
                        continue
                    aid, _ = map_label(label, times, enemy, names)
                    if not aid:
                        continue
                    tg = target.setdefault((enc, aid), {"label": label, "id": aid, "casts": 0,
                                                        "tookLog": 0, "meter": 0, "pulls": 0})
                    tg["pulls"] += 1
                    if aid in taken_client:
                        tg["meter"] += 1
                    for t in enemy.get(aid, {}).get("cast", []):
                        tg["casts"] += 1
                        if any(0 <= h - t <= 6 for h in hits.get(aid, ())):
                            tg["tookLog"] += 1

    # Anchor: map each label and measure against the cast times.
    # Pass 1: each label's own ability.
    for key, a in anchor.items():
        votes = {}
        for _pl, ts in a["times"]:
            got, h = map_label(a["label"], ts, _pl["enemy"], _pl["names"])
            if got:
                votes[got] = votes.get(got, 0) + len(ts)
        a["_primary"] = max(votes, key=votes.get) if votes else None
    claimed = {}
    for (enc, _label), a in anchor.items():
        if a["_primary"]:
            claimed.setdefault(enc, set()).add(a["_primary"])
    # Pass 2: a second ability, then the measurement.
    for key, a in anchor.items():
        names_all = {}
        for _pl, _ts in a["times"]:
            names_all.update(_pl["names"])
        aid, how = None, None
        votes = {}
        for _pl, ts in a["times"]:
            got, h = map_label(a["label"], ts, _pl["enemy"], _pl["names"])
            if got:
                votes[got] = votes.get(got, 0) + len(ts)
                how = h
        if votes:
            aid = max(votes, key=votes.get)
        a["ability"], a["how"] = aid, how if aid else "no ability lines up"
        a["abilityName"] = names_all.get(aid) if aid else None
        # ONE BAR, TWO ABILITIES. BigWigs' "Tank Combo" on Sszorak stops at
        # Ravage or Mutilate in turn: measured against one, half its stops
        # read as cancelled. A second ability joins the bar when it is cast
        # within 0.5 s of at least a quarter of the stops and accounts for
        # at least a fifth that the first does not.
        a["ability2"] = None
        if aid:
            def near(ev, t):
                return ev is not None and nearest(t, ev["begincast"] + ev["cast"], 0.5) is not None
            stops_all = [(_pl, t) for _pl, ts in a["times"] for t in ts]
            first = [near(_pl["enemy"].get(aid), t) for _pl, t in stops_all]
            cand = {}
            for (_pl, t), hit1 in zip(stops_all, first):
                for other, ev in _pl["enemy"].items():
                    # An ability another bar on this boss already stands
                    # for never joins: a cancelled stop that happens to
                    # sit beside it is not explained by it.
                    if other == aid or other in claimed.get(a["enc"], ()) or not near(ev, t):
                        continue
                    c = cand.setdefault(other, [0, 0])
                    c[0] += 1
                    if not hit1:
                        c[1] += 1
            n = float(len(stops_all))
            ok = [(c[1], other) for other, c in cand.items() if c[0] >= 0.25 * n and c[1] >= 0.20 * n]
            if ok:
                a["ability2"] = max(ok)[1]
                a["ability2Name"] = names_all.get(a["ability2"])
        for _pl, ts in a["times"]:
            ev = None
            if aid:
                ev = {"begincast": [], "cast": []}
                for x in (aid, a["ability2"]):
                    e = _pl["enemy"].get(x) if x else None
                    if e:
                        ev["begincast"] = ev["begincast"] + e["begincast"]
                        ev["cast"] = ev["cast"] + e["cast"]
            for t in ts:
                hit = False
                for typ in ("begincast", "cast"):
                    d = nearest(t, ev[typ]) if ev else None
                    if d is not None:
                        a["res"][typ].append(-d)
                        hit = True
                if not hit:
                    a["none"] += 1

    last10 = last_ten(pulls, vis)
    return {"anchor": anchor, "messages": messages, "target": target, "vis": vis,
            "emp": emp, "deaths": deaths, "bosses": bosses, "cover": cover, "last10": last10}


LAST_WINDOW = 10.0
EDGE = 0.3


def items_of(rec):
    it = rec.get("items") or {}
    return [(float(t), int(i)) for t, i in zip(seq(it.get("t")), seq(it.get("id"))) if i]


def last_ten(pulls, vis):
    """C1's in-game check (ruling 003): each death's "Your last 10 s" against the log.

    Game side: casts and item uses in the 10 s before the recorder's own
    death time. Log side: your casts in the same 10 s of the fight clock.
    Ids only one side ever reports over the night (a press under two ids,
    such as Stasis; triggered effects the game leaves out) are set aside
    on both sides. A difference within 0.3 s of the window's ends is an
    edge, not a disagreement.
    """
    game_ids = {i for i, (a, _l) in vis.items() if a > 0}
    log_ids = {i for i, (_a, l) in vis.items() if l > 0}
    item_ids = set()
    for p in pulls:
        item_ids |= {i for _t, i in items_of(p["rec"])}
    both = (game_ids & log_ids) | item_ids
    rows = []
    for p in pulls:
        rec, off = p["rec"], p["off"]
        if off is None:
            continue
        times = [float(x) for x in seq(rec.get("deathsAt"))] or \
            [float(d.get("rt") or 0) for d in seq(rec.get("deaths")) if isinstance(d, dict)]
        for dt in times:
            lo, hi = dt - LAST_WINDOW, dt
            game = [(t, i) for t, i in casts_of(rec) + items_of(rec) if lo <= t <= hi and i in both]
            logw = [(e["_t"] - off, e["abilityGameID"]) for e in p["own"]
                    if e.get("type") == "cast" and lo <= e["_t"] - off <= hi and e["abilityGameID"] in both]
            diff = []
            for i in {j for _t, j in game} | {j for _t, j in logw}:
                g = sorted(t for t, j in game if j == i)
                lg = sorted(t for t, j in logw if j == i)
                # Pair each game instance with a log instance within 0.5 s;
                # what is left over on either side is a difference, unless
                # it sits within EDGE of the window's ends.
                left_l = list(lg)
                left_g = []
                for t in g:
                    m = min(left_l, key=lambda x: abs(x - t)) if left_l else None
                    if m is not None and abs(m - t) <= 0.5:
                        left_l.remove(m)
                    else:
                        left_g.append(t)
                real = [t for t in left_g + left_l if not (t - lo <= EDGE or hi - t <= EDGE)]
                if real:
                    diff.append((i, len(g), len(lg)))
            rows.append({"boss": rec.get("label"), "at": dt, "game": len(game), "log": len(logw),
                         "items": sum(1 for _t, i in game if i in item_ids), "diff": diff})
    return rows


def anchor_verdict(a, n_bosses):
    """(verdict, best event type, spread, cancel share) for one bar label."""
    best_typ, best_sp = None, None
    for typ in ("begincast", "cast"):
        sp = spread(a["res"][typ])
        if sp is not None and (best_sp is None or sp < best_sp):
            best_typ, best_sp = typ, sp
    cancel = a["none"] / float(a["stops"]) if a["stops"] else None
    if a["ability"] is None:
        return "no ability", best_typ, best_sp, cancel
    if a["stops"] < ANCHOR_MIN_STOPS or n_bosses < ANCHOR_MIN_BOSSES:
        return "not yet", best_typ, best_sp, cancel
    ok_cancel = cancel is not None and cancel < ANCHOR_MAX_CANCEL
    parts = []
    for role, limit in (("TANK", ANCHOR_SPREAD["TANK"]), ("HEALER", ANCHOR_SPREAD["HEALER"])):
        parts.append("%s %s" % ("tank" if role == "TANK" else "healer",
                                "pass" if (ok_cancel and best_sp is not None and best_sp <= limit) else "fail"))
    return ", ".join(parts), best_typ, best_sp, cancel


def death_verdicts(deaths, cover):
    """The C1 probe criteria (ruling 001), each pass, fail or not yet."""
    out = []
    n = len(deaths)
    # DBM is optional (owner amendment to ruling 001, 2026-10-12): without
    # a DBM pull the verdicts hold for BigWigs only, and C1 shows its line
    # only on pulls recorded with BigWigs.
    enough = (n >= DEATH_MIN and "BigWigs" in cover["mods"]
              and cover["long"] and cover["reloadDeath"])
    bw_only = "DBM" not in cover["mods"]
    missing = []
    if n < DEATH_MIN:
        missing.append("%d of %d deaths" % (n, DEATH_MIN))
    if "BigWigs" not in cover["mods"]:
        missing.append("no BigWigs pull")
    if not cover["long"]:
        missing.append("no pull of 5 minutes or more")
    if not cover["reloadDeath"]:
        missing.append("no death after a mid-session reload")
    matched = [d for d in deaths if d["log"] is not None]
    clock = [d for d in matched if d["dRt"] is not None]
    clock_ok = all(abs(d["dRt"]) <= DEATH_CLOCK and (d["dMt"] is None or abs(d["dMt"]) <= DEATH_CLOCK)
                   for d in clock)
    ticked = [d for d in matched if d["tickBefore"] is not None]
    within = [d for d in ticked if 0 <= d["tickBefore"] <= DEATH_TICK_WINDOW]
    share = len(within) / float(len(ticked)) if ticked else None
    capped = [d for d in deaths if d["capped"]]
    notsame = [d for d in deaths if not d["same"]]

    def v(ok):
        if not ok:
            return "fail"
        if not enough:
            return "not yet"
        return "pass (BigWigs only)" if bw_only else "pass"
    def ev(have, ok):
        # No evidence is never a fail: it is "not yet".
        return v(ok) if have else "not yet"
    out.append(("clocks agree within %.1f s" % DEATH_CLOCK,
                ev(bool(clock), clock_ok),
                "%d deaths matched to the log" % len(clock)))
    out.append(("cause-matched ticks within %.0f s of the killing blow" % DEATH_TICK_WINDOW,
                ev(share is not None, share is not None and share >= DEATH_TICK_SHARE),
                "%d of %d" % (len(within), len(ticked)) if ticked else "no cause-matched tick yet"))
    out.append(("no late death loses its bars to the cap", ev(bool(deaths), not capped),
                "%d death(s) after the cap" % len(capped)))
    out.append(("the death shown and the stored pull are the same pull", ev(bool(deaths), not notsame),
                "%d death(s) not on the same pull" % len(notsame)))
    return out, missing


# ------------------------------------------------------------ rendering
def fmt(x, f="%.2f"):
    return "-" if x is None else f % x


def render(result, pulls, unmatched):
    L = []
    w = L.append
    w("# Probe report")
    w("")
    w("%d probe pulls matched to the log, %d not matched; %d bosses."
      % (len([p for p in pulls if p["off"] is not None]), unmatched, len(result["bosses"])))
    w("")
    w("## Clock")
    w("")
    w("From your own casts. The last four columns are what the log returned for the fight;"
      " a zero there is a fetch to look at before reading anything below.")
    w("")
    w("| Boss | Offset (s) | Spread (s) | Casts paired | Boss casts | Your casts | Your deaths | Hits on you |")
    w("|---|---|---|---|---|---|---|---|")
    for p in pulls:
        fc = p.get("fetched") or {}
        f = p.get("fight") or {}
        flen = ((f.get("endTime") or 0) - (f.get("startTime") or 0)) / 1000.0
        if p["off"] is None and flen < 2 and not casts_of(p["rec"]):
            w("| %s | aborted (%.0f ms, no casts) | | | | | | |" % (p["rec"].get("label"), flen * 1000))
            continue
        w("| %s | %s | %s | %d | %s | %s | %s | %s |" % (
            p["rec"].get("label"), fmt(p["off"]), fmt(p["offSpread"]), p["pairs"],
            fc.get("enemy", "-"), fc.get("own", "-"), fc.get("deaths", "-"), fc.get("taken", "-")))
    w("")
    w("## Anchor: BigWigs bar stops against the log (G1)")
    w("")
    w("Spread is the width of the middle 80%% of (stop minus cast). Gate: %d+ stops, %d+ bosses,"
      " spread within %.0f s (tank) / %.0f s (healer), under %d%% with no cast within %.0f s."
      % (ANCHOR_MIN_STOPS, ANCHOR_MIN_BOSSES, ANCHOR_SPREAD["TANK"], ANCHOR_SPREAD["HEALER"],
         ANCHOR_MAX_CANCEL * 100, MATCH_WINDOW))
    w("")
    w("| Boss | Bar | Log ability | Matched by | Stops | Against | Median (s) | Spread (s) | No cast | Verdict |")
    w("|---|---|---|---|---|---|---|---|---|---|")
    nb = len(result["bosses"])
    for a in sorted(result["anchor"].values(), key=lambda a: (str(a["boss"]), -a["stops"])):
        verdict, typ, sp, cancel = anchor_verdict(a, nb)
        med = statistics.median(a["res"][typ]) if typ and a["res"][typ] else None
        w("| %s | %s | %s | %s | %d | %s | %s | %s | %s | %s |" % (
            a["boss"], a["label"],
            (("%s (%s)" % (a.get("abilityName") or "?", a["ability"]))
             + ((" + %s (%s)" % (a.get("ability2Name") or "?", a["ability2"])) if a.get("ability2") else ""))
            if a["ability"] else "-",
            a["how"] or "-", a["stops"], typ or "-", fmt(med), fmt(sp),
            ("%.0f%%" % (cancel * 100)) if cancel is not None else "-", verdict))
    w("")
    w("## BigWigs messages against the log")
    w("")
    w("| Message | Spell id | Count | Against | Median (s) | Spread (s) | No cast |")
    w("|---|---|---|---|---|---|---|")
    for m in sorted(result["messages"].values(), key=lambda m: -m["n"]):
        typ = min(("begincast", "cast"), key=lambda t: spread(m["res"][t]) if spread(m["res"][t]) is not None else 1e9)
        med = statistics.median(m["res"][typ]) if m["res"][typ] else None
        w("| %s | %d | %d | %s | %s | %s | %d |" % (m["text"], m["id"], m["n"], typ, fmt(med),
                                                 fmt(spread(m["res"][typ])), m["none"]))
    w("")
    w("## Target (tank pulls)")
    w("")
    if result["target"]:
        w("| Ability | Casts in the log | You took it (log) | Meter lists it (pulls) |")
        w("|---|---|---|---|")
        for t in result["target"].values():
            w("| %s (%d) | %d | %d | %d of %d |" % (t["label"], t["id"], t["casts"], t["tookLog"],
                                                 t["meter"], t["pulls"]))
    else:
        w("No tank pulls yet.")
    w("")
    w("## Your casts: in game against the log")
    w("")
    short = [(i, a, l) for i, (a, l) in result["vis"].items() if l and a < l]
    tot_a = sum(a for a, _ in result["vis"].values())
    tot_l = sum(l for _, l in result["vis"].values())
    w("%d casts in game, %d in the log. Spells the game showed fewer of:" % (tot_a, tot_l))
    w("")
    if short:
        w("| Spell id | In game | In the log | Share |")
        w("|---|---|---|---|")
        for i, a, l in sorted(short, key=lambda x: x[1] / float(x[2])):
            w("| %d | %d | %d | %.0f%% |" % (i, a, l, 100.0 * a / l))
    else:
        w("None: every spell the log shows, the game showed as often.")
    more = [(i, a, l) for i, (a, l) in result["vis"].items() if a > l]
    if more:
        w("")
        w("Ids the game reported more often than the log (often one press under a different id):")
        w("")
        w("| Spell id | In game | In the log |")
        w("|---|---|---|")
        for i, a, l in sorted(more, key=lambda x: -x[1]):
            w("| %d | %d | %d |" % (i, a, l))
    w("")
    w("## Empowered casts")
    w("")
    e = result["emp"]
    if e["logRelease"]:
        w("| Spell id | Releases in the log | Casts recorded in game | Releases the client reported |")
        w("|---|---|---|---|")
        for a, n in e["logRelease"].items():
            w("| %d | %d | %d | %d |" % (a, n, e["addonCasts"].get(a, 0), e["addonStopIds"].get(a, 0)))
    else:
        w("No empowered casts in the log (Evoker pulls only).")
    w("")
    w("## Deaths (C1 probe)")
    w("")
    if result["deaths"]:
        w("| Boss | Pull clock (s) | vs log (s) | Survival clock vs log (s) | Recap clock offset (s) |"
          " Cause | Tick before the killing blow (s) | Boss mod |")
        w("|---|---|---|---|---|---|---|---|")
        for d in result["deaths"]:
            w("| %s | %.1f | %s | %s | %s | %s | %s | %s |" % (
                d["boss"], d["rt"], fmt(d["dRt"]), fmt(d["dMt"]), fmt(d["kbOff"], "%.3f"),
                d["cause"] or "-", fmt(d["tickBefore"], "%.1f"), d["mod"]))
    else:
        w("No deaths yet.")
    w("")
    verdicts, missing = death_verdicts(result["deaths"], result["cover"])
    w("| Criterion | Verdict | Evidence |")
    w("|---|---|---|")
    for name, v, ev in verdicts:
        w("| %s | %s | %s |" % (name, v, ev))
    if missing:
        w("")
        w("Coverage still needed: " + "; ".join(missing) + ".")
    w("")
    w("## Your last 10 s (C1, ruling 003)")
    w("")
    rows = result.get("last10") or []
    if rows:
        ok = [r for r in rows if not r["diff"]]
        withit = [r for r in rows if r["items"]]
        w("%d of %d deaths: the game's last 10 s match the log. %d include a potion or Healthstone."
          " (Ids only one side reports, such as a press under two ids, are set aside;"
          " a difference within %.1f s of the window's ends is an edge.)"
          % (len(ok), len(rows), len(withit), EDGE))
        w("")
        w("| Boss | Death (s) | In game | In the log | Items | Differences (id: game/log) |")
        w("|---|---|---|---|---|---|")
        for r in rows:
            w("| %s | %.1f | %d | %d | %d | %s |" % (
                r["boss"], r["at"], r["game"], r["log"], r["items"],
                ", ".join("%d: %d/%d" % d for d in r["diff"]) or "none"))
    else:
        w("No deaths yet.")
    w("")
    w("## Not measured here")
    w("")
    w("- Storage (at most 1 KB per pull summary): the P0a summary is not built yet.")
    w("")
    return "\n".join(L)


# ------------------------------------------------------------ fetching
def fetch(w, code, args_key, producer):
    import blueprint_fetch as bf
    key = "probe_%s_%s" % (code, hashlib.sha1(args_key.encode()).hexdigest()[:10])
    return bf.cached(key, producer, ttl=86400 * 30)


def report_meta(w, code):
    q = """query($code: String!) { reportData { report(code: $code) {
        startTime endTime
        fights { id encounterID startTime endTime kill difficulty name }
        masterData { actors(type: "Player") { id name } abilities { gameID name } }
    } } }"""
    return fetch(w, code, "meta", lambda: (w.gql(q, {"code": code}) or {}).get(
        "data", {}).get("reportData", {}).get("report"))


def events(w, code, fight, **filt):
    args = ", ".join("%s: %s" % (k, v) for k, v in sorted(filt.items()))
    q = """query($code: String!, $start: Float!, $end: Float!) { reportData { report(code: $code) {
        events(startTime: $start, endTime: $end, limit: 10000, %s) { data nextPageTimestamp }
    } } }""" % args

    def produce():
        out, start = [], fight["startTime"]
        for _ in range(40):
            res = w.gql(q, {"code": code, "start": start, "end": fight["endTime"]})
            ev = (res or {}).get("data", {}).get("reportData", {}).get("report", {}).get("events")
            if not ev:
                break
            page = ev.get("data")
            if isinstance(page, str):
                page = json.loads(page)
            out.extend(page or [])
            nxt = ev.get("nextPageTimestamp")
            if not nxt or nxt <= start:
                break
            start = nxt
        return out
    data = fetch(w, code, "%d|%s" % (fight["id"], args), produce) or []
    for e in data:
        e["_t"] = (e.get("timestamp", 0) - fight["startTime"]) / 1000.0
    return data


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--sv", required=True, help="Hindsight.lua under WTF\\Account\\<ACCOUNT>\\SavedVariables")
    ap.add_argument("--report", action="append", default=[], help="Warcraft Logs report code (repeatable)")
    ap.add_argument("--log", action="append", default=[],
                    help="WoW's own combat log (Logs\\WoWCombatLog-*.txt), instead of a report (repeatable)")
    ap.add_argument("--player", required=True, help="your character's name in the log")
    ap.add_argument("--out", default=os.path.join(HERE, "probe_report.md"))
    args = ap.parse_args(argv)

    if not (args.report or args.log):
        print("Give --log <WoWCombatLog file> or --report <Warcraft Logs code>.")
        return 1
    recs = load_probe_log(Path(args.sv).read_text(encoding="utf-8", errors="replace"))
    if not recs:
        print("No probe records in %s. /hind prepprobe on, pull, then /reload or log out so"
              " the game writes the file." % args.sv)
        return 1
    if args.log:
        return main_log(args, recs)
    import blueprint_fetch as bf
    cid, secret = os.environ.get("WCL_CLIENT_ID"), os.environ.get("WCL_CLIENT_SECRET")
    if not (cid and secret):
        print("Set WCL_CLIENT_ID and WCL_CLIENT_SECRET in this window first.")
        return 1
    w = bf.WCL(cid, secret)
    if not w.authenticate():
        return 1

    pulls, used = [], set()
    metas = []
    for code in args.report:
        meta = report_meta(w, code)
        if not meta:
            print("Report %s could not be read (is it public or unlisted?)." % code)
            continue
        metas.append((code, meta))
    if not metas:
        print("No report could be read, so there is nothing to compare. Use the code from your"
              " log's address (warcraftlogs.com/reports/<code>), uploaded as Public or Unlisted.")
        return 1
    print("%d probe pulls in the file. (The game writes it on /reload or logout:"
          " pulls since then are not in it yet.)" % len(recs))
    for rec in recs:
        hit = None
        for code, meta in metas:
            f = match_fight(rec, meta.get("fights"), meta["startTime"])
            if f and (code, f["id"]) not in used:
                hit = (code, meta, f)
                break
        if not hit:
            continue
        code, meta, f = hit
        used.add((code, f["id"]))
        actors = (meta.get("masterData") or {}).get("actors") or []
        me = [a["id"] for a in actors if str(a.get("name", "")).lower() == args.player.lower()]
        if not me:
            print("%s is not in report %s." % (args.player, code))
            return 1
        src = me[0]
        names = {a["gameID"]: a["name"] for a in (meta.get("masterData") or {}).get("abilities") or []}
        own = events(w, code, f, dataType="Casts", sourceID=src)
        enemy = enemy_index(events(w, code, f, dataType="Casts", hostilityType="Enemies"))
        dts = [e for e in events(w, code, f, dataType="Deaths")
               if e.get("targetID") == src]
        # Enemies' damage done TO you: unambiguous, where DamageTaken's
        # sourceID reads differently between endpoints.
        taken = [e for e in events(w, code, f, dataType="DamageDone", hostilityType="Enemies",
                                   targetID=src) if e.get("targetID") in (src, None)]
        off, sp, n = align_offset(casts_of(rec),
                                  [(e["_t"], e.get("abilityGameID")) for e in own
                                   if e.get("type") == "cast"])
        fetched = {"enemy": sum(len(v["begincast"]) + len(v["cast"]) for v in enemy.values()),
                   "own": len(own), "deaths": len(dts), "taken": len(taken)}
        pulls.append({"rec": rec, "fight": f, "off": off, "offSpread": sp, "pairs": n, "fetched": fetched,
                      "enemy": enemy, "names": names, "own": own, "deaths": dts,
                      "taken": taken, "fightAbs": (meta["startTime"] + f["startTime"]) / 1000.0})
    unmatched = len(recs) - len(pulls)
    if not pulls:
        print("None of the %d probe pulls matches a fight in the report(s): same boss, start"
              " within %.0f s. Is it the log of the same night?" % (len(recs), PULL_MATCH))
        return 1
    result = analyse(pulls)
    text = render(result, pulls, unmatched)
    Path(args.out).write_text(text, encoding="utf-8")
    print(text)
    print("\nWritten to %s" % args.out)
    return 0


def pulls_from_log_fights(recs, fights):
    """Pair probe records with combat-log fights and build analyse()'s input."""
    from combatlog import enemy_index_from
    pulls, used = [], set()
    for rec in recs:
        f = match_fight(rec, [x for x in fights if x["id"] not in used], 0)
        if not f:
            continue
        used.add(f["id"])
        own = f["own"]
        off, sp, n = align_offset(casts_of(rec), [(e["_t"], e["abilityGameID"]) for e in own
                                                  if e["type"] == "cast"])
        enemy = enemy_index_from(f)
        pulls.append({"rec": rec, "fight": f, "off": off, "offSpread": sp, "pairs": n,
                      "fetched": {"enemy": len(f["enemy"]), "own": len(own),
                                  "deaths": len(f["deaths"]), "taken": len(f["taken"])},
                      "enemy": enemy, "names": f["names"], "own": own, "deaths": f["deaths"],
                      "taken": f["taken"], "fightAbs": f["startTime"] / 1000.0})
    return pulls


def main_log(args, recs):
    from combatlog import read_log
    fights = []
    for path in args.log:
        got = read_log(path, args.player)
        for f in got:
            f["id"] = len(fights) + 1
            fights.append(f)
        print("%s: %d boss fights" % (path, len(got)))
    print("%d probe pulls in the file. (The game writes it on /reload or logout:"
          " pulls since then are not in it yet.)" % len(recs))
    pulls = pulls_from_log_fights(recs, fights)
    if not pulls:
        print("None of the %d probe pulls matches a fight in the log: same boss, start"
              " within %.0f s. Is it the log of the same night?" % (len(recs), PULL_MATCH))
        return 1
    result = analyse(pulls)
    text = render(result, pulls, len(recs) - len(pulls))
    Path(args.out).write_text(text, encoding="utf-8")
    print(text)
    print("\nWritten to %s" % args.out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
