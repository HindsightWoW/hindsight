#!/usr/bin/env python3
"""WHEN TOP PLAYERS PRESS THEIR COOLDOWNS (research for task 12, PLAN-2.0).

    py cooldown_timing.py [--cache FILE] [--sv FILE] [--out FILE] [--selftest]

Reads the November build cache only (no network, no Warcraft Logs). For each
spec and raid boss, the cooldowns of about 1, 1.5, 2 and 3 minutes or more,
defensives included, and for each use (1st, 2nd, 3rd...) when top players
press it:

  * PREDICTABLE: the narrowest window that holds 8 in 10 of the top players
    who were still in the fight when it closed. Usable if 30 s or less.
    A player who never pressed that use counts against the 8 in 10.
  * FAIR: each top player is judged against a window built from the OTHER
    top players only (leave one out). Told "late" (pressed after the window
    closed) or "not used" (never pressed it) must be 1 in 10 or lower per
    spec. "Early" is counted too, but the coach would not blame it.
  * CLOSED IN TIME: a window is judged only when it closed before the pull
    ended (a top log is a kill, so it ends at the kill; the cache keeps no
    top player's death time, only a count, printed below).

A cooldown's length is not in the cache. It is measured: the 10th
percentile of the gaps top players leave between two presses of it (45 s
or more; shorter is a spammed spell or one with charges, left out). A spell
pressed about once a kill has no gap and counts as "3 min or more".

--sv: a character's Hindsight SavedVariables. Its saved boss pulls are laid
against the windows of their own spec, as the picture and the coach's line
would show them. Prints no player names (a saved pull holds none of the
fields used here). Never commit a SavedVariables file.
"""
import argparse
import json
import math
import re
import statistics
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
CACHE = Path.home() / ".blueprint_cache" / "build_25_1_25c277f785.json"   # the November build
ADDON = HERE.parent / "addon" / "Hindsight"

SHARE = 0.8          # 8 in 10
USABLE_S = 30        # a window this wide or narrower is usable
MIN_LOGS = 10        # top players in the fight when the window closed
PER_FIGHT_MAX = 6    # Rotation.lua NS.PER_FIGHT_MAX: a cooldown is used this often a kill at most
MIN_CD = 45          # shorter: a spammed spell, or one with charges
FAIR = 0.10          # 1 in 10
BUCKETS = (("1 min", 45, 75), ("1.5 min", 75, 105), ("2 min", 105, 150), ("3 min or more", 150, 10 ** 9))
BUCKET_NAMES = [b[0] for b in BUCKETS]

# baseline spells trait_data.inc doesn't name (Preservation's report)
BASE_NAMES = {363534: "Rewind", 359816: "Dream Flight", 370537: "Stasis", 370960: "Emerald Communion",
              363916: "Obsidian Scales", 374348: "Renewing Blaze", 357170: "Time Dilation",
              374227: "Zephyr", 370553: "Tip the Scales", 355936: "Dream Breath", 382614: "Dream Breath",
              367226: "Spiritbloom", 382731: "Spiritbloom", 357208: "Fire Breath", 382266: "Fire Breath",
              373861: "Temporal Anomaly", 358267: "Hover", 374968: "Time Spiral", 370665: "Rescue",
              360995: "Verdant Embrace", 357210: "Deep Breath", 390386: "Fury of the Aspects",
              364343: "Echo", 366155: "Reversion", 355913: "Emerald Blossom", 361469: "Living Flame",
              406732: "Spatial Paradox", 370564: "Stasis (release)", 431932: "Tempered Potion", 6262: "Healthstone"}


# ---------------------------------------------------------------- cast times
def decode_life(life):
    """blueprint_fetch.encode_life's events back, as (code, spell id, seconds
    from the fight's start). Codes: b begincast, c cast, f cast marked fake,
    s empowerstart, e empowerend."""
    out = []
    if not isinstance(life, dict) or life.get("v") != 1:
        return None
    ids, t = life.get("ids") or [], 0
    for tok in (life.get("ev") or "").split():
        code, rest = tok[0], tok[1:]
        i, _, dt = rest.partition(":")
        t += int(dt)
        out.append((code, ids[int(i)], t / 1000.0))
    return out


def presses(events):
    """spell id -> sorted press times. A press is a cast (not a fake one);
    an empowered spell with no cast event presses at its empowerstart."""
    cast, emp = defaultdict(list), defaultdict(list)
    for code, sid, t in events:
        if code == "c":
            cast[sid].append(t)
        elif code == "s":
            emp[sid].append(t)
    out = {sid: sorted(v) for sid, v in cast.items()}
    for sid, v in emp.items():
        if sid not in out:
            out[sid] = sorted(v)
    return out


# ---------------------------------------------------------------- windows
def narrowest(points, need):
    """the narrowest [a, b] holding `need` of the sorted points, or None"""
    if need <= 0 or len(points) < need:
        return None
    best = None
    for i in range(len(points) - need + 1):
        a, b = points[i], points[i + need - 1]
        if best is None or b - a < best[1] - best[0]:
            best = (a, b)
    return best


def window(logs, k, share=None):
    """8 in 10 of the logs still in the fight at the window's end pressed
    use k inside it. logs: [(end, [times])]. Returns (a, b, n) or None. A log
    whose fight ended before the window closed is left out of the count; the
    window is found again until it settles (twice is always enough here)."""
    pool = logs
    for _ in range(4):
        pts = sorted(ts[k - 1] for _end, ts in pool if len(ts) >= k)
        n = len(pool)
        if n < MIN_LOGS:
            return None
        w = narrowest(pts, math.ceil((share or SHARE) * n))
        if w is None:
            return None
        again = [(e, ts) for e, ts in logs if e >= w[1]]
        if len(again) == len(pool):
            return (w[0], w[1], n)
        pool = again
    return (w[0], w[1], len(pool))


def verdict(end, ts, k, w, grace=0):
    """one player's use k against a window: None when it closed (with the
    grace) after the pull ended (never judged). "late" only past the grace"""
    if w is None or end < w[1] + grace:
        return None
    if len(ts) < k or ts[k - 1] > w[1] + grace:
        # pressed after it closed, or never: "late" only if pressed before the end
        return "late" if len(ts) >= k else "not used"
    return "early" if ts[k - 1] < w[0] else "on time"


# ---------------------------------------------------------------- names
def spell_names():
    names = dict(BASE_NAMES)
    inc = HERE / "trait_data.inc"
    if inc.exists():
        for line in inc.read_text(encoding="utf-8", errors="replace").splitlines():
            m = re.match(r"\s*\{\s*(?:-?\d+\s*,\s*){7}(\d+)\s*,.*?\"([^\"]+)\"", line)
            if m and int(m.group(1)) not in names:
                names[int(m.group(1))] = m.group(2)
    return names


def defensives():
    """the addon's own defensive lists (MM_Core.lua)"""
    src = (ADDON / "MM_Core.lua").read_text(encoding="utf-8", errors="replace")
    out = set()
    for block in ("CLASS_DEFENSIVES", "RACIAL_DEFENSIVES"):
        m = re.search(r"local %s = \{(.*?)\n\}" % block, src, re.S)
        if m:
            out.update(int(x) for x in re.findall(r"\b(\d{3,7})\b", re.sub(r"--[^\n]*", "", m.group(1))))
    return out


def clock(s):
    s = int(round(s))
    return "%d:%02d" % (s // 60, s % 60)


# ---------------------------------------------------------------- the cache
def load(path):
    return json.load(open(path, encoding="utf-8"))


def check_times(d):
    """step 1: every cast log has a time for every cast"""
    logs = no_life = no_cast = 0
    for key, enc in d.items():
        if not key.startswith("__acc_"):
            continue
        for spec, s in enc.items():
            if not isinstance(s, dict):
                continue
            for p in s.get("parses") or []:
                logs += 1
                ev = decode_life(p.get("life"))
                if ev is None:
                    no_life += 1
                elif not any(c == "c" for c, _s, _t in ev):
                    no_cast += 1
    return logs, no_life, no_cast


def bosses(d):
    return [k[6:] for k in d if k.startswith("__acc_")
            and any(isinstance(s, dict) and s.get("difficulty") for s in d[k].values())]


def cooldowns(logs, defs):
    """spell id -> (bucket, measured length or None, defensive) for the
    spells used at most PER_FIGHT_MAX times a kill by most top players"""
    out = {}
    allids = set()
    for _e, pr in logs:
        allids.update(pr)
    for sid in allids:
        uses = [len(pr.get(sid, ())) for _e, pr in logs]
        if sum(1 for u in uses if u > 0) < len(logs) / 2:
            continue
        if statistics.median(uses) > PER_FIGHT_MAX:
            continue
        gaps = []
        for _e, pr in logs:
            ts = pr.get(sid, [])
            gaps += [b - a for a, b in zip(ts, ts[1:])]
        if len(gaps) >= 5:
            cd = sorted(gaps)[int(0.1 * len(gaps))]
            if cd < MIN_CD:
                continue
        elif statistics.median(uses) <= 1.5:
            cd = None                      # about once a kill: 3 min or more
        else:
            continue
        bucket = next(b for b, lo, hi in BUCKETS if cd is None or lo <= cd < hi)
        out[sid] = (bucket, cd, sid in defs)
    return out


def study(d, defs, share=None):
    """per spec and boss: each cooldown use's window, and every top player's
    leave-one-out verdict"""
    res = {}
    for boss in bosses(d):
        for spec, s in d["__acc_" + boss].items():
            if not isinstance(s, dict) or not s.get("parses"):
                continue
            logs = []
            for p in s["parses"]:
                ev = decode_life(p.get("life"))
                if ev:
                    logs.append((float(p.get("dur") or 0), presses(ev)))
            if len(logs) < MIN_LOGS:
                continue
            cds = cooldowns(logs, defs)
            uses = []
            for sid, (bucket, cd, isdef) in cds.items():
                for k in range(1, PER_FIGHT_MAX + 1):
                    per = [(e, pr.get(sid, [])) for e, pr in logs]
                    if sum(1 for _e, ts in per if len(ts) >= k) < MIN_LOGS * SHARE:
                        break
                    w = window(per, k, share)
                    usable = w is not None and w[1] - w[0] <= USABLE_S
                    judged, loo = [], []
                    for i, (e, ts) in enumerate(per):
                        lw = window(per[:i] + per[i + 1:], k, share)
                        if lw is None or lw[1] - lw[0] > USABLE_S:
                            judged.append((i, None))
                            loo.append(None)
                            continue
                        judged.append((i, verdict(e, ts, k, lw)))
                        loo.append((e, ts, lw))
                    uses.append(dict(sid=sid, k=k, bucket=bucket, cd=cd, defensive=isdef,
                                     w=w, usable=usable, judged=judged, loo=loo))
            res[(spec, boss)] = dict(role=s.get("role"), cls=s.get("class"), logs=len(logs),
                                     died=(s.get("deathAcc") or {}).get("died"), uses=uses)
    return res


def fairness(res, grace=0):
    """per spec: (bad per use, bad per pull, judged); bad = late or not used"""
    out = {}
    for (spec, boss), st in res.items():
        o = out.setdefault(spec, dict(role=st["role"], judged=0, bad=0, pulls=0, pulls_bad=0))
        per_log = defaultdict(list)
        for u in st["uses"]:
            if not u["usable"]:
                continue
            for i, x in enumerate(u["loo"]):
                if x is None:
                    continue
                v = verdict(x[0], x[1], u["k"], x[2], grace)
                if v:
                    per_log[i].append(v)
        for vs in per_log.values():
            o["pulls"] += 1
            o["judged"] += len(vs)
            nb = sum(v in ("late", "not used") for v in vs)
            o["bad"] += nb
            o["pulls_bad"] += nb > 0
    return out


def sweep_lines(runs):
    """runs: [(label, res)] -> a table of settings against fairness"""
    L = ["| Window | Grace | Usable uses | Per use, all | Per pull, all | Specs fair per use | Specs fair per pull |",
         "|---|---|---|---|---|---|---|"]
    for label, res in runs:
        usable = sum(u["usable"] for st in res.values() for u in st["uses"])
        for g in (0, 10, 20, 30):
            f = fairness(res, g)
            j = sum(o["judged"] for o in f.values()); b = sum(o["bad"] for o in f.values())
            pl = sum(o["pulls"] for o in f.values()); pb = sum(o["pulls_bad"] for o in f.values())
            fu = sum(1 for o in f.values() if o["judged"] and o["bad"] / o["judged"] <= FAIR)
            fp = sum(1 for o in f.values() if o["pulls"] and o["pulls_bad"] / o["pulls"] <= FAIR)
            L.append("| %s | %d s | %d | %.0f%% | %.0f%% | %d of %d | %d of %d |" % (
                label, g, usable, 100 * b / j if j else 0, 100 * pb / pl if pl else 0, fu, len(f), fp, len(f)))
    return L


# ---------------------------------------------------------------- the owner's pulls
def saved_pulls(path):
    from lupa import LuaRuntime
    L = LuaRuntime(unpack_returned_tuples=True)
    L.execute(Path(path).read_text(encoding="utf-8"))
    db = L.globals().HindsightCharDB
    out = []
    for enc in db.pulls.keys():
        p = db.pulls[enc]
        if not p.castAt or not p.castID or not p.specKey:
            continue
        ids, ats = list(p.castID.values()), list(p.castAt.values())
        pr = defaultdict(list)
        for sid, t in zip(ids, ats):
            pr[int(sid)].append(float(t))
        end = float(p.diedAt) if p.diedAt else float(p.duration or 0)
        # the set-aside counts, and (pulls saved after 3ae73a4) their times
        # and the presses of the 40 s before the pull
        filtered = {int(k): int(v) for k, v in (p.filtered.items() if p.filtered else [])}
        filt = list(zip([int(x) for x in p.filtID.values()], [float(x) for x in p.filtAt.values()])) \
            if p.filtAt and p.filtID else []
        out.append(dict(boss=str(p.encounterID), spec=str(p.specKey), diff=p.difficultyID,
                        dur=float(p.duration or 0), died=float(p.diedAt) if p.diedAt else None,
                        end=end, kill=p.kill, presses={k: sorted(v) for k, v in pr.items()},
                        filtered=filtered, filt=filt,
                        preAt=[float(x) for x in p.preAt.values()] if p.preAt else [],
                        preID=[int(x) for x in p.preID.values()] if p.preID else []))
    return out


def coach_line(rows, names):
    """the one line: the first window (by time) the player missed, then the
    first they were late for; else, all on time"""
    shown = [r for r in rows if r["shown"]]
    if not shown:
        return None
    for want in ("not used", "late"):
        for r in sorted(shown, key=lambda r: r["w"][0]):
            if r["v"] == want:
                nm = names.get(r["sid"], "spell %d" % r["sid"])
                a, b = clock(r["w"][0]), clock(r["w"][1])
                if want == "not used":
                    return "Most top players press %s between %s and %s. You didn't." % (nm, a, b)
                return "You pressed %s at %s. Most top players press it between %s and %s." % (
                    nm, clock(r["t"]), a, b)
    return "Your cooldowns came when top players press theirs."


def lay(pull, res, names, grace=0):
    st = res.get((pull["spec"], pull["boss"]))
    if not st:
        return None
    rows = []
    for u in st["uses"]:
        if not u["usable"]:
            continue
        ts = pull["presses"].get(u["sid"], [])
        shown = pull["end"] >= u["w"][1] + grace
        t = ts[u["k"] - 1] if len(ts) >= u["k"] else None
        rows.append(dict(sid=u["sid"], k=u["k"], w=u["w"], shown=shown, t=t,
                         v=verdict(pull["end"], ts, u["k"], u["w"], grace) if shown else None))
    return rows


# ---------------------------------------------------------------- report
def report(d, res, names, pulls, grace=0, label="8 in 10"):
    P = []
    out = P.append
    logs, no_life, no_cast = check_times(d)
    out("## 1. A time for every cast")
    out("%d cast logs; %d without cast times; %d with no cast at all." % (logs, no_life, no_cast))
    out("")

    # table: usable uses by role and cooldown length
    out("## 2. Usable cooldown uses, by role and length (%s within 30 s)" % label)
    tab = defaultdict(lambda: [0, 0])
    for (spec, boss), st in res.items():
        for u in st["uses"]:
            for key in ((st["role"], u["bucket"]), (st["role"], "all"), ("all", u["bucket"]), ("all", "all")):
                tab[key][1] += 1
                tab[key][0] += u["usable"]
    roles = sorted({r for r, _b in tab if r != "all"}) + ["all"]
    out("| Role | " + " | ".join(BUCKET_NAMES) + " | All |")
    out("|---|" + "---|" * (len(BUCKET_NAMES) + 1))
    for r in roles:
        cells = []
        for b in BUCKET_NAMES + ["all"]:
            u, n = tab[(r, b)]
            cells.append("%d of %d (%d%%)" % (u, n, round(100 * u / n)) if n else "-")
        out("| %s | %s |" % (r, " | ".join(cells)))
    dtab = [0, 0]
    for st in res.values():
        for u in st["uses"]:
            if u["defensive"]:
                dtab[1] += 1
                dtab[0] += u["usable"]
    out("")
    out("Defensives alone: %d of %d uses usable." % tuple(dtab))
    out("")

    # fairness per spec
    out("## 3. Fairness: how often a top player would be told late or not used (%s, %d s grace)" % (label, grace))
    out("Judged against the other top players only. Per use = of every judged use; per pull = of the top "
        "players' pulls with any judged use, how many would hear at least one.")
    out("")
    out("| Spec | Role | Usable uses | Judged | Late or not used | Per use | Per pull | Fair per pull |")
    out("|---|---|---|---|---|---|---|---|")
    fair_specs = []
    f = fairness(res, grace)
    specs = sorted(f)
    byrole = defaultdict(lambda: [0, 0, 0, 0])
    for spec in specs:
        o = f[spec]
        usable_n = sum(u["usable"] for (sp, _b), st in res.items() if sp == spec for u in st["uses"])
        pu = o["bad"] / o["judged"] if o["judged"] else 0
        pp = o["pulls_bad"] / o["pulls"] if o["pulls"] else 0
        ok = o["pulls"] > 0 and pp <= FAIR
        if ok:
            fair_specs.append(spec)
        br = byrole[o["role"]]
        br[0] += o["bad"]; br[1] += o["judged"]; br[2] += o["pulls_bad"]; br[3] += o["pulls"]
        out("| %s | %s | %d | %d | %d | %s | %s | %s |" % (
            spec, o["role"], usable_n, o["judged"], o["bad"],
            "%.0f%%" % (100 * pu) if o["judged"] else "-", "%.0f%%" % (100 * pp) if o["pulls"] else "-",
            "yes" if ok else ("no" if o["judged"] else "nothing to judge")))
    out("")
    for r, (b, j, pb, pl) in sorted(byrole.items()):
        out("- %s: late or not used on %.0f%% of judged uses, %.0f%% of pulls" % (
            r, 100 * b / j if j else 0, 100 * pb / pl if pl else 0))
    out("")
    out("Fair per pull (1 in 10 or lower): %d of %d specs: %s" % (len(fair_specs), len(specs),
                                                                   ", ".join(fair_specs) or "none"))
    died = sum(st["died"] or 0 for st in res.values())
    out("Top players who died in these kills (the cache keeps a count, not a time): %d" % died)
    out("")

    # Preservation
    out("## 4. Preservation Evoker: every usable window (Mythic top players)")
    for (spec, boss), st in sorted(res.items(), key=lambda x: x[0][1]):
        if spec != "Evoker:Preservation":
            continue
        rows = [u for u in st["uses"] if u["usable"]]
        out("- boss %s (%d logs): %s" % (boss, st["logs"], "; ".join(
            "%s use %d %s-%s (%d s, %d players)%s" % (
                names.get(u["sid"], "spell %d" % u["sid"]), u["k"], clock(u["w"][0]), clock(u["w"][1]),
                round(u["w"][1] - u["w"][0]), u["w"][2], " [defensive]" if u["defensive"] else "")
            for u in sorted(rows, key=lambda u: u["w"][0])) or "none"))
    out("")

    # owner's pulls
    if pulls:
        out("## 5. Saved pulls laid against the windows")
        for pl in pulls:
            rows = lay(pl, res, names, grace)
            if rows is None:
                continue
            out("- boss %s, difficulty %s, %s at %s%s:" % (
                pl["boss"], pl["diff"], "died" if pl["died"] else ("kill" if pl["kill"] else "ended"),
                clock(pl["end"]), "" if pl["kill"] or pl["died"] else " (pull end)"))
            for r in sorted(rows, key=lambda r: r["w"][0]):
                nm = names.get(r["sid"], "spell %d" % r["sid"])
                you = clock(r["t"]) if r["t"] is not None else "not pressed"
                out("    %s use %d: top players %s-%s; you %s -> %s" % (
                    nm, r["k"], clock(r["w"][0]), clock(r["w"][1]), you,
                    r["v"] if r["shown"] else "not shown (closed after the pull ended)"))
            out("    coach: %s" % (coach_line(rows, names) or "(nothing: no window closed in time)"))
        out("")

    # size
    out("## 6. What the build must save, and its size")
    per_cls = defaultdict(int)
    per_cls_n = defaultdict(int)
    for (spec, boss), st in res.items():
        rows = [u for u in st["uses"] if u["usable"]]
        if not rows:
            continue
        txt = '["%s"] = { %s },\n' % (boss, ", ".join(
            "{ %d, %d, %d, %d }" % (u["sid"], u["k"], int(u["w"][0]), int(math.ceil(u["w"][1]))) for u in rows))
        per_cls[st["cls"]] += len(txt.encode()) + len('["cdTimes"] = {  },')
        per_cls_n[st["cls"]] += len(rows)
    for c in sorted(per_cls):
        out("- %s: %d windows, %.3f MB" % (c, per_cls_n[c], per_cls[c] / 1e6))
    out("- all classes: %.3f MB" % (sum(per_cls.values()) / 1e6))
    return "\n".join(P)


# ================================================================ WINDOW BY WINDOW
# The second study (owner, after the first): judge each window, not each
# spec, and any role can pass.
#   * 9 in 10 within 30 s; "late" only 10 s after the window closes.
#   * A press is matched to the nearest window of its spell, not counted by
#     use number: one skipped use must not make every later one late.
#   * A release with no press before it means the press came before the
#     pull: never missed, never late (Stasis: 370564 releases 370537).
#   * For each spec and boss, the most reliable windows are kept, as many
#     as fit while a top player would hear something wrong on 1 in 10 pulls
#     or fewer. The player judged has no say: the windows AND the choice of
#     windows are made without their log.
V2_SHARE, V2_GRACE, V2_FAIR = 0.9, 10, 0.10
RELEASES = {370564: 370537}          # release id -> the press it releases
PRE_PULL_T = -1.0                    # a press before the pull


def fold_releases(pr, events=None, counts=None):
    """pr: spell id -> press times. A release with no open press before it
    adds a press before the pull. From the log's own events when given
    (top players), else from counts of releases (an old saved pull, which
    kept no release times: one more release than presses)."""
    out = {k: list(v) for k, v in pr.items()}
    for rel, press in RELEASES.items():
        if events is not None:
            open_, extra = 0, 0
            for code, sid, _t in events:
                if code != "c":
                    continue
                if sid == press:
                    open_ += 1
                elif sid == rel:
                    if open_ > 0:
                        open_ -= 1
                    else:
                        extra += 1
            if extra:
                out[press] = sorted([PRE_PULL_T] * min(extra, 1) + out.get(press, []))
        elif counts is not None and counts.get(rel, 0) > len(out.get(press, [])):
            out[press] = sorted([PRE_PULL_T] + out.get(press, []))
        out.pop(rel, None)
    return out


def match_interval(per, k):
    """where use k sits, for matching: the narrowest stretch holding 9 in 10
    of the logs that pressed it (any width)"""
    pts = sorted(ts[k - 1] for _e, ts in per if len(ts) >= k)
    if not pts:
        return None
    return narrowest(pts, max(1, math.ceil(V2_SHARE * len(pts))))


def spell_windows(per):
    """per: [(end, times)] of one spell. Each use k: (match interval,
    usable window or None)"""
    out = []
    for k in range(1, PER_FIGHT_MAX + 1):
        if sum(1 for _e, ts in per if len(ts) >= k) < MIN_LOGS * V2_SHARE:
            break
        w = window(per, k, V2_SHARE)
        usable = w if (w is not None and w[1] - w[0] <= USABLE_S) else None
        out.append((match_interval(per, k), usable))
    return out


def nearest_match(wins, ts):
    """each window gets at most one press, the nearest free one (distance
    to the interval, 0 inside); returns {use k: press time}"""
    pairs = []
    for k, (iv, _u) in enumerate(wins, 1):
        if iv is None:
            continue
        for j, t in enumerate(ts):
            dist = 0 if iv[0] <= t <= iv[1] else min(abs(t - iv[0]), abs(t - iv[1]))
            pairs.append((dist, k, j))
    pairs.sort()
    got, used = {}, set()
    for _d, k, j in pairs:
        if k in got or j in used:
            continue
        got[k] = ts[j]
        used.add(j)
    return got


def judge_one(end, ts, wins):
    """{use k: verdict} on the usable windows that closed (with the grace)
    before the end"""
    got = nearest_match(wins, ts)
    out = {}
    for k, (_iv, w) in enumerate(wins, 1):
        if w is None or end < w[1] + V2_GRACE:
            continue
        t = got.get(k)
        if t is None:
            out[k] = "not used"
        elif t > w[1] + V2_GRACE:
            out[k] = "late"
        else:
            out[k] = "early" if t < w[0] else "on time"
    return out


class Pair:
    """one spec on one boss: the logs, their cooldowns, and windows built
    without any set of logs (memoised)"""

    def __init__(self, logs, spells):
        self.logs, self.spells, self.memo = logs, spells, {}

    def wins(self, excl):
        key = frozenset(excl)
        if key not in self.memo:
            keep = [i for i in range(len(self.logs)) if i not in key]
            self.memo[key] = {s: spell_windows([(self.logs[i][0], self.logs[i][1].get(s, [])) for i in keep])
                              for s in self.spells}
        return self.memo[key]

    def verdicts(self, i, excl):
        """log i judged on windows built without excl (which holds i)"""
        W = self.wins(excl)
        end, pr = self.logs[i]
        return {(s, k): v for s in self.spells for k, v in judge_one(end, pr.get(s, []), W[s]).items()}

    def select(self, outer):
        """the windows kept when `outer` (a set of logs) has no say: ranked
        by how often the others would be told wrongly, each judged on
        windows built without them as well, then added while a wrong line
        stays on 1 in 10 of their pulls or fewer"""
        pool = [i for i in range(len(self.logs)) if i not in outer]
        W = self.wins(outer)
        cands = [(s, k) for s in self.spells for k, (_iv, w) in enumerate(W[s], 1) if w is not None]
        per = {j: self.verdicts(j, set(outer) | {j}) for j in pool}
        score = []
        for c in cands:
            judged = [per[j][c] for j in pool if c in per[j]]
            if not judged:
                continue
            bad = sum(v in ("late", "not used") for v in judged)
            s, k = c
            width = W[s][k - 1][1][1] - W[s][k - 1][1][0]
            score.append((bad / len(judged), width, c))
        score.sort()
        chosen = []
        for _e, _w, c in score:
            trial = chosen + [c]
            heard = [j for j in pool if any(x in per[j] for x in trial)]
            wrong = [j for j in heard if any(per[j].get(x) in ("late", "not used") for x in trial)]
            if heard and len(wrong) / len(heard) <= V2_FAIR:
                chosen = trial
        return chosen, W


def study_v2(d, defs, only=None):
    """{(spec, boss): dict(role, cls, kept, W, outer)}; outer: each top
    player's verdicts on the windows chosen without them"""
    res = {}
    for boss in bosses(d):
        for spec, s in d["__acc_" + boss].items():
            if not isinstance(s, dict) or not s.get("parses") or (only and spec not in only):
                continue
            logs = []
            for p in s["parses"]:
                ev = decode_life(p.get("life"))
                if ev:
                    logs.append((float(p.get("dur") or 0), fold_releases(presses(ev), events=ev)))
            if len(logs) < MIN_LOGS:
                continue
            spells = [sid for sid in cooldowns(logs, defs) if sid not in RELEASES]
            P = Pair(logs, spells)
            kept, W = P.select(set())
            outer = []
            for i in range(len(logs)):
                ch, _Wi = P.select({i})
                v = P.verdicts(i, {i})
                outer.append({c: v[c] for c in ch if c in v})
            res[(spec, boss)] = dict(role=s.get("role"), cls=s.get("class"), kept=kept, W=W, outer=outer,
                                     logs=len(logs), spells=spells)
    return res


def lay_v2(pull, st):
    """a saved pull on the kept windows: [(spell, k, window, press or
    None, verdict or None)]"""
    if pull.get("filt"):
        ev = sorted([("c", s, t) for s, ts in pull["presses"].items() for t in ts]
                    + [("c", s, t) for s, t in pull["filt"] if s in RELEASES], key=lambda e: e[2])
        pr = fold_releases(pull["presses"], events=ev)
    else:
        pr = fold_releases(pull["presses"], counts=pull.get("filtered") or {})
    for t, sid in zip(pull.get("preAt") or [], pull.get("preID") or []):
        pr.setdefault(sid, []).insert(0, t)
    rows = []
    for s in {c[0] for c in st["kept"]}:
        ts = sorted(pr.get(s, []))
        got = nearest_match(st["W"][s], ts)
        v = judge_one(pull["end"], ts, st["W"][s])
        for k, (_iv, w) in enumerate(st["W"][s], 1):
            if (s, k) in st["kept"]:
                rows.append((s, k, w, got.get(k), v.get(k)))
    return sorted(rows, key=lambda r: r[2][0])


def coach_line_v2(rows, names):
    for want in ("not used", "late"):
        for s, _k, w, t, v in rows:
            if v == want:
                nm = names.get(s, "spell %d" % s)
                if want == "not used":
                    return "Most top players press %s between %s and %s. You didn't." % (nm, clk2(w[0]), clock(w[1]))
                return "You pressed %s at %s. Most top players press it between %s and %s." % (
                    nm, clock(t), clock(w[0]), clock(w[1]))
    if any(v for *_x, v in rows):
        return "Your cooldowns came when top players press theirs."
    return None


def clk2(s):
    """a time on the pull clock; a press before the pull says so"""
    return "before the pull" if s is not None and s < 0 else clock(s)


def report_v2(res, names, pulls):
    P = []
    out = P.append
    out("## Window by window (9 in 10 within 30 s; late 10 s after; nearest window; chosen without the player)")
    out("")
    # pairs keeping a window, by role
    by = defaultdict(lambda: [0, 0, 0])
    for (spec, boss), st in res.items():
        b = by[st["role"]]
        b[1] += 1
        b[0] += bool(st["kept"])
        b[2] += len(st["kept"])
    out("| Role | Spec and boss pairs with a kept window | Kept windows |")
    out("|---|---|---|")
    for r in sorted(by):
        k, n, w = by[r]
        out("| %s | %d of %d (%d%%) | %d |" % (r, k, n, round(100 * k / n) if n else 0, w))
    out("")
    # wrong rate per role, from each player's windows chosen without them
    out("| Role | Top players' pulls judged | Told something wrong | Per pull | Judged uses | Wrong uses |")
    out("|---|---|---|---|---|---|")
    wr = defaultdict(lambda: [0, 0, 0, 0])
    for st in res.values():
        o = wr[st["role"]]
        for v in st["outer"]:
            if not v:
                continue
            o[0] += 1
            bad = sum(x in ("late", "not used") for x in v.values())
            o[1] += bad > 0
            o[2] += len(v)
            o[3] += bad
    for r in sorted(wr):
        pj, pw, uj, uw = wr[r]
        out("| %s | %d | %d | %.1f%% | %d | %d |" % (r, pj, pw, 100 * pw / pj if pj else 0, uj, uw))
    out("")
    # per spec
    out("Per spec: pairs with a kept window, of its bosses; wrong per pull.")
    sp = defaultdict(lambda: [0, 0, 0, 0])
    for (spec, _b), st in res.items():
        o = sp[spec]
        o[1] += 1
        o[0] += bool(st["kept"])
        for v in st["outer"]:
            if v:
                o[2] += 1
                o[3] += any(x in ("late", "not used") for x in v.values())
    out(", ".join("%s %d/%d (%s)" % (s.split(":")[1], o[0], o[1], "%.0f%%" % (100 * o[3] / o[2]) if o[2] else "-")
                  for s, o in sorted(sp.items())))
    out("")
    # Preservation
    out("### Preservation Evoker: every kept window")
    for (spec, boss), st in sorted(res.items(), key=lambda x: x[0][1]):
        if spec != "Evoker:Preservation":
            continue
        rows = sorted(((s, k, st["W"][s][k - 1][1]) for s, k in st["kept"]), key=lambda r: r[2][0])
        out("- %s: %s" % (boss, "; ".join("%s %s to %s" % (names.get(s, "spell %d" % s), clk2(w[0]), clk2(w[1]))
                                          for s, k, w in rows) or "none"))
    out("")
    if pulls:
        out("### Saved pulls on the kept windows")
        for pl in pulls:
            st = res.get((pl["spec"], pl["boss"]))
            if not st:
                continue
            rows = lay_v2(pl, st)
            out("- %s (difficulty %s), %s at %s" % (pl["boss"], pl["diff"],
                                                     "died" if pl["died"] else ("kill" if pl["kill"] else "ended"),
                                                     clk2(pl["end"])))
            for s, k, w, t, v in rows:
                out("    %s %s to %s: %s -> %s" % (names.get(s, "spell %d" % s), clk2(w[0]), clk2(w[1]),
                                               clk2(t)
                                               if t is not None else "not pressed",
                                               v or "not judged (closed after the end)"))
            out("    coach: %s" % (coach_line_v2(rows, names) or "(nothing: no kept window closed in time)"))
    return "\n".join(P)


def selftest_v2():
    # a release with no press before it: a press before the pull
    ev = [("c", 370564, 5.0), ("c", 370537, 90.0), ("c", 370564, 110.0)]
    pr = fold_releases(presses(ev), events=ev)
    assert pr == {370537: [PRE_PULL_T, 90.0]}, pr
    assert fold_releases({370537: [90.0]}, counts={370564: 2}) == {370537: [PRE_PULL_T, 90.0]}
    assert fold_releases({370537: [90.0]}, counts={370564: 1}) == {370537: [90.0]}
    # nearest, not by number: a skipped first use
    wins = [((0, 10), (0, 10)), ((90, 110), (90, 110)), ((180, 200), (180, 200))]
    v = judge_one(300, [116, 185], wins)
    assert v == {1: "not used", 2: "on time", 3: "on time"}, v
    v = judge_one(300, [125], wins)
    assert v[2] == "late" and v[1] == "not used", v
    assert judge_one(105, [5], wins) == {1: "on time"}          # closed after the end: not judged
    print("cooldown_timing window-by-window selftest: PASS")


def selftest():
    import importlib.util
    spec = importlib.util.spec_from_file_location("bf", HERE / "blueprint_fetch.py")
    bf = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(bf)
    evs = [{"type": "cast", "abilityGameID": 5, "timestamp": 1000}, {"type": "cast", "abilityGameID": 7, "timestamp": 3500},
           {"type": "empowerstart", "abilityGameID": 9, "timestamp": 4000},
           {"type": "cast", "abilityGameID": 5, "timestamp": 64000, "fake": True}]
    life = bf.encode_life(evs, 0)
    ours = decode_life(life)
    theirs = [(bf.LIFE_CODES.get(e["type"]) if not e.get("fake") else "f", e["abilityGameID"], e["timestamp"] / 1000)
              for e in bf.decode_life(life, 0)]
    assert ours == theirs, (ours, theirs)
    assert presses(ours) == {5: [1.0], 7: [3.5], 9: [4.0]}
    assert narrowest([1, 2, 10, 11, 12], 3) == (10, 12)
    logs = [(300, [60 + i]) for i in range(10)] + [(300, [])] * 2
    w = window(logs, 1)
    assert w and w[1] - w[0] <= 9, w
    assert verdict(50, [], 1, (60, 70, 10)) is None          # closed after the end: never judged
    assert verdict(300, [], 1, (60, 70, 10)) == "not used"
    assert verdict(300, [80], 1, (60, 70, 10)) == "late"
    assert verdict(300, [50], 1, (60, 70, 10)) == "early"
    print("cooldown_timing selftest: PASS")
    selftest_v2()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default=str(CACHE))
    ap.add_argument("--sv")
    ap.add_argument("--out")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--share", type=float, default=SHARE, help="the window holds this share (0.8: 8 in 10)")
    ap.add_argument("--grace", type=int, default=0, help="seconds after the window before 'late'")
    ap.add_argument("--windows", action="store_true", help="the second study: window by window")
    ap.add_argument("--only", help="specs to study, comma separated (Evoker:Preservation)")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    d = load(a.cache)
    logs, no_life, no_cast = check_times(d)
    if no_life or not logs:
        print("STOP: %d of %d cast logs have no cast times." % (no_life, logs))
        return 1
    defs = defensives()
    if a.windows:
        res = study_v2(d, defs, set(a.only.split(",")) if a.only else None)
        txt = report_v2(res, spell_names(), saved_pulls(a.sv) if a.sv else [])
        if a.out:
            Path(a.out).write_text(txt, encoding="utf-8")
        print(txt)
        return 0
    res = study(d, defs, a.share)
    txt = report(d, res, spell_names(), saved_pulls(a.sv) if a.sv else [], a.grace,
                 "%d in 10" % round(10 * a.share))
    res8 = res if a.share == 0.8 else study(d, defs, 0.8)
    res9 = res if a.share == 0.9 else study(d, defs, 0.9)
    txt += "\n\n## 7. Would more slack make it fair?\n" + "\n".join(
        sweep_lines([("8 in 10", res8), ("9 in 10", res9)]))
    if a.out:
        Path(a.out).write_text(txt, encoding="utf-8")
    print(txt)
    return 0


if __name__ == "__main__":
    sys.exit(main() or 0)
