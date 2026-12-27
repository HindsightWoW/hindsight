#!/usr/bin/env python3
"""When top players press their cooldowns: the windows the build ships
(release 2.0, task 12; the method of LATER.md section 2, part 8).

For each spec and boss, from the cached cast logs of top players:

  * a window is the narrowest stretch where 9 in 10 of the top players
    still in the fight pressed that use of a cooldown, 30 s or less;
  * a press is matched to the nearest window of its spell (0 inside it),
    one press to one window, never counted by use number;
  * "late" only 10 s after the window closes; "not used" only when the
    window closed, with those 10 s, before the log ended; early is fine;
  * a release with no press before it (Stasis 370564 after 370537) means
    the press came before the pull: a press at -1 s, never missed or late;
  * the most reliable windows are kept, as many as fit while a top player
    would hear something wrong on 1 in 10 pulls or fewer. The player being
    judged has no say: the windows and the choice of windows are both made
    without their log. That held-out rate is what `fairness` reports, by
    role, and tanks are held to 1 in 10 by keeping fewer windows.

Owner, Dec 27 (after 804b4f4): no window for a spell nobody times
(GameLists' notTimed, situational, potions, the Bloodlust family: `skip`,
blueprint_fetch.cd_windows), a second press of one use folds into its press
(GameLists' releases), and the windows' items (a trinket, a racial: an id
three classes or more press) are listed, so the addon judges one only for a
player who wears or presses it: cdWindowsItems = { spell id, ... }.
Owner, Dec 27 (after 3b19d02): a raid utility or movement cooldown
(GameLists' byWindow: Time Spiral, Leg Sweep...) keeps its window where one
passes, and a spell that is no cooldown on one spec only (notTimedFor:
Innervate on a damage or tank druid) has none there: `skip_for`.

The shipped form, per profile: cdWindows = { { spell id, start, end }, ... }
in whole seconds, start -1 for "before the pull" (any earlier press is
inside it), and cdWindowsDiff, the difficulty the logs came from. A press
is matched among the kept windows only, as the addon matches it.

Offline: reads the cache the build already holds; stdlib only.
"""
import math
import statistics

import gamelists

SHARE, USABLE_S, GRACE, FAIR = 0.9, 30, 10, 0.10
MIN_LOGS, PER_FIGHT_MAX, MIN_CD = 10, 6, 45
RELEASES = {370564: 370537}          # a release -> the press it releases
try:                                 # and GameLists' releases (owner, Dec 27)
    RELEASES.update({int(k): int(v) for k, v in (gamelists.load().get("releases") or {}).items()})
except (OSError, ValueError):        # no addon folder: Stasis's only
    pass
PRE = -1                             # a press before the pull
WRONG = ("late", "not used")
DIFFICULTIES = {"mythic": 16, "heroic": 15}   # the game's difficultyID
FAIR_STEP = 0.01                     # how far a role's limit is lowered at a time


# ---------------------------------------------------------------- the logs
def decode_life(life):
    """[(code, spell id, seconds)] from a cached `life` ({v:1, ids, ev});
    the same reading as blueprint_fetch.decode_life, in seconds"""
    if not (isinstance(life, dict) and life.get("v") == 1):
        return None
    ids, t, out = life.get("ids") or [], 0, []
    for tok in (life.get("ev") or "").split():
        code, rest = tok[0], tok[1:]
        idx, _, dt = rest.partition(":")
        t += int(dt)
        out.append((code, int(ids[int(idx)]), t / 1000.0))
    return out


def presses(events):
    """spell id -> sorted press times: cast events; an empowered spell
    with no cast event presses at its empowerstart"""
    cast, emp = {}, {}
    for code, sid, t in events:
        if code == "c":
            cast.setdefault(sid, []).append(t)
        elif code == "s":
            emp.setdefault(sid, []).append(t)
    for sid, ts in emp.items():
        if sid not in cast:
            cast[sid] = ts
    return {k: sorted(v) for k, v in cast.items()}


def fold_releases(pr, events=None, counts=None):
    """A release with no open press before it adds a press before the pull.
    From the events when given (top logs; a pull's own times), else from
    counts (a pull saved before the release's time was kept: more releases
    than presses). The release itself is never a press to judge."""
    out = {k: list(v) for k, v in pr.items()}
    for rel, press in RELEASES.items():
        extra = 0
        if events is not None:
            open_ = 0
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
        elif counts is not None:
            extra = 1 if counts.get(rel, 0) > len(out.get(press, [])) else 0
        if extra and not any(t < 0 for t in out.get(press, [])):
            out[press] = sorted([PRE] + out.get(press, []))
        out.pop(rel, None)
    return out


def log_presses(parse):
    ev = decode_life(parse.get("life"))
    if not ev:
        return None
    return (float(parse.get("dur") or 0), fold_releases(presses(ev), events=ev))


# ---------------------------------------------------------------- windows
def cooldown_ids(logs, skip=()):
    """the spells most top players press at most PER_FIGHT_MAX times a
    kill, 45 s or longer between presses (the addon's cooldown rule);
    never one in skip"""
    out, allids = [], set()
    for _e, pr in logs:
        allids.update(pr)
    for sid in sorted(allids):
        if sid in RELEASES or sid in skip:
            continue
        uses = [len(pr.get(sid, ())) for _e, pr in logs]
        if sum(1 for u in uses if u > 0) < len(logs) / 2 or statistics.median(uses) > PER_FIGHT_MAX:
            continue
        gaps = []
        for _e, pr in logs:
            ts = pr.get(sid, [])
            gaps += [b - a for a, b in zip(ts, ts[1:])]
        if len(gaps) >= 5:
            if sorted(gaps)[int(0.1 * len(gaps))] < MIN_CD:
                continue
        elif statistics.median(uses) > 1.5:
            continue
        out.append(sid)
    return out


def narrowest(points, need):
    if need <= 0 or len(points) < need:
        return None
    best = None
    for i in range(len(points) - need + 1):
        a, b = points[i], points[i + need - 1]
        if best is None or b - a < best[1] - best[0]:
            best = (a, b)
    return best


def window(per, k):
    """9 in 10 of the logs still in the fight at the window's end pressed
    use k inside it; per: [(end, times)]. (a, b) or None"""
    pool = per
    w = None
    for _ in range(4):
        n = len(pool)
        if n < MIN_LOGS:
            return None
        pts = sorted(ts[k - 1] for _e, ts in pool if len(ts) >= k)
        w = narrowest(pts, math.ceil(SHARE * n))
        if w is None:
            return None
        again = [(e, ts) for e, ts in per if e >= w[1]]
        if len(again) == len(pool):
            break
        pool = again
    return w


def shipped(w):
    """whole seconds, never narrower: -1 for before the pull"""
    a, b = w
    return (PRE if a < 0 else int(math.floor(a)), PRE if b < 0 else int(math.ceil(b)))


def candidates(logs, spells, keep):
    """{(spell, use): (start, end)} of the usable windows, from logs[i]
    for i in keep"""
    out = {}
    for s in spells:
        per = [(logs[i][0], logs[i][1].get(s, [])) for i in keep]
        for k in range(1, PER_FIGHT_MAX + 1):
            if sum(1 for _e, ts in per if len(ts) >= k) < MIN_LOGS * SHARE:
                break
            w = window(per, k)
            if w is not None and w[1] - w[0] <= USABLE_S:
                out[(s, k)] = shipped(w)
    return out


# ---------------------------------------------------------------- judging
def inside(w, t):
    a, b = w
    return (t <= b) if a == PRE else (a <= t <= b)


def distance(w, t):
    if inside(w, t):
        return 0
    a, b = w
    return (t - b) if t > b else (a - t)


def match(wins, ts):
    """wins: [(key, (a, b))] of one spell; ts: its press times. Each window
    takes at most one press, the nearest free one: {key: time}"""
    pairs = sorted((distance(w, t), w[0], j, key) for key, w in wins for j, t in enumerate(ts))
    got, used = {}, set()
    for _d, _a, j, key in pairs:
        if key in got or j in used:
            continue
        got[key] = ts[j]
        used.add(j)
    return got


def verdicts(end, pr, wins):
    """wins: {key: (a, b)} with key (spell, ...). {key: verdict} for the
    windows that closed, with the grace, before `end`"""
    by = {}
    for key, w in wins.items():
        by.setdefault(key[0], []).append((key, w))
    out = {}
    for s, ws in by.items():
        got = match(ws, sorted(pr.get(s, [])))
        for key, (a, b) in ws:
            if end < b + GRACE:
                continue
            t = got.get(key)
            if t is None:
                out[key] = "not used"
            elif t > b + GRACE:
                out[key] = "late"
            elif inside((a, b), t):
                out[key] = "on time"
            else:
                out[key] = "early" if t < a else "on time"
    return out


# ---------------------------------------------------------------- choosing
class Pair:
    """one spec on one boss"""

    def __init__(self, logs, skip=()):
        self.logs = logs
        self.spells = cooldown_ids(logs, skip)
        self.memo = {}

    def wins(self, excl):
        key = frozenset(excl)
        if key not in self.memo:
            keep = [i for i in range(len(self.logs)) if i not in key]
            self.memo[key] = candidates(self.logs, self.spells, keep)
        return self.memo[key]

    def judge(self, i, excl, keys):
        """log i on the windows `keys`, built without excl (which holds i)"""
        W = self.wins(excl)
        end, pr = self.logs[i]
        return verdicts(end, pr, {k: W[k] for k in keys if k in W})

    def select(self, outer, cap):
        """the windows kept when the logs in `outer` have no say"""
        pool = [i for i in range(len(self.logs)) if i not in outer]
        base = self.wins(outer)
        ranked = []
        for c in base:
            judged = [v for j in pool for v in self.judge(j, set(outer) | {j}, [c]).values()]
            if judged:
                bad = sum(v in WRONG for v in judged)
                ranked.append((bad / len(judged), base[c][1] - base[c][0], base[c][0], c))
        ranked.sort()
        chosen = []
        for _e, _w, _a, c in ranked:
            trial = chosen + [c]
            heard = wrong = 0
            for j in pool:
                v = self.judge(j, set(outer) | {j}, trial)
                if v:
                    heard += 1
                    wrong += any(x in WRONG for x in v.values())
            if heard and wrong / heard <= cap:
                chosen = trial
        return chosen

    def held_out(self, cap):
        """each log's verdicts on the windows chosen without it"""
        out = []
        for i in range(len(self.logs)):
            ch = self.select({i}, cap)
            out.append(self.judge(i, {i}, ch))
        return out

    def shipped(self, cap):
        W = self.wins(set())
        keys = self.select(set(), cap)
        return sorted(([k[0], W[k][0], W[k][1]] for k in keys), key=lambda r: (r[1], r[2], r[0]))


def rate(held):
    """(pulls told something, pulls told something wrong)"""
    heard = [v for v in held if v]
    return len(heard), sum(1 for v in heard if any(x in WRONG for x in v.values()))


def build(bundle, encounters=None, log=None, skip=(), items=(), skip_for=None):
    """{eid: {spec: {"w": [[id, start, end], ...], "diff": ..., "role": ...,
    "items": [the windows' ids in items]}}}
    for every cached spec and boss with enough logs, and the held-out rate
    by role: {role: (pulls heard, pulls wrong, limit used)}. A role whose
    rate is over 1 in 10 keeps fewer windows (a lower limit) until it isn't."""
    pairs = {}
    for k in sorted(bundle):
        if not str(k).startswith("__acc_"):
            continue
        eid = str(k)[6:]
        if encounters and eid not in encounters:
            continue
        for spec, st in sorted((bundle[k] or {}).items()):
            # raid bosses: a difficulty to match the pull's (keys have none)
            if not isinstance(st, dict) or st.get("difficulty") not in DIFFICULTIES:
                continue
            logs = [x for x in (log_presses(p) for p in (st.get("parses") or []) if isinstance(p, dict)) if x]
            if len(logs) < MIN_LOGS:
                continue
            sk = set(skip) | set((skip_for or {}).get(spec) or ())
            pairs[(eid, spec)] = (Pair(logs, sk), st.get("role"), st.get("difficulty"))
    roles = sorted({r for _p, r, _d in pairs.values()}, key=str)
    caps, fair = {}, {}
    for role in roles:
        cap = FAIR
        while True:
            heard = wrong = 0
            for (_e, _s), (P, r, _d) in pairs.items():
                if r == role:
                    h, w = rate(P.held_out(cap))
                    heard, wrong = heard + h, wrong + w
            if not heard or wrong / heard <= FAIR or cap <= FAIR_STEP / 2:
                break
            cap = round(cap - FAIR_STEP, 4)
        caps[role], fair[role] = cap, (heard, wrong, cap)
        if log:
            log("  cooldown windows, %s: %d of %d pulls told something wrong (%.1f%%), limit %.2f"
                % (role, wrong, heard, 100.0 * wrong / heard if heard else 0, cap))
    out = {}
    for (eid, spec), (P, r, d) in pairs.items():
        w = P.shipped(caps[r])
        if w:
            out.setdefault(eid, {})[spec] = {"w": w, "diff": d, "role": r,
                                             "items": sorted({x[0] for x in w if x[0] in items})}
    return out, fair
