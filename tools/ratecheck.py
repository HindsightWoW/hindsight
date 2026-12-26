#!/usr/bin/env python3
"""Is a spell's casting rate fair to compare on this boss? (screenshot fix 7, Dec 26)

For the spells on GameLists' rateCheck list (Reversion and Echo for
Preservation), per spec and raid boss, from the cached cast logs of top
players: hold each top player's log out, build the 8 in 10 range from the
others exactly as the build does (blueprint_fetch's cpm_medians and
cpm_dist, casters only), and judge the held-out log by the addon's rule
(Rotation.lua's NS.WholeCastSide: n = its casts over its own pull, rounded;
below when (n + 1) / T < p10, above when (n - 1) / T > p90). The spell is
compared on that boss when at most 1 in 10 of top players would be told
wrongly; otherwise the addon leaves it to the fight.

  * raid bosses only, Mythic or Heroic logs, as every other per-boss line
    (cdwindows, bighits);
  * six casters or more, so every held-out range has the five logs a range
    needs; fewer, and the boss isn't judged (nothing is shipped for it).

The shipped form, per raid profile:
    rateFair = { [spell id] = true or false, ... }
        true: compared on this boss; false: left to the fight. A spell with
        no entry is read as before.

CONSUMABLES (screenshot fix 13, Dec 26): "Top players use Light's
Potential. You didn't." For each consumable on GameLists' consumables list,
per spec and raid boss: hold each top player's log out; the line would be
said to them when 8 in 10 of the others used it and they didn't. It is said
on that boss when 8 in 10 or more of all of them used it and at most 1 in 10
would be told wrongly.
    useFair = { [spell id] = true, ... }
        only where the line is said; no entry: not said

Offline: reads the cache the build already holds; stdlib only.
"""
import cdwindows as cw
import gamelists

SHARE = 0.10        # at most 1 in 10 top players told wrongly
MIN_CASTERS = 6


USE_SHARE = 0.8     # "top players use it": 8 in 10 or more used it


def consumable_ids(addon=gamelists.ADDON):
    """the consumables the line is for (GameLists' consumables)"""
    return sorted(int(x) for x in (gamelists.load(addon).get("consumables") or {}))


def use_told_wrongly(used):
    """(told wrongly, logs) over one bool a log: a log is told "You didn't"
    wrongly when 8 in 10 of the others used it and it didn't"""
    n, k = len(used), sum(1 for u in used if u)
    wrong = 0
    for u in used:
        if not u and (k / float(n - 1)) >= USE_SHARE:
            wrong += 1
    return wrong, n


def use_build(bundle, check=None, log=None):
    """{eid: {spec: {sid: True}}}: the cached raid bosses where "Top players
    use X. You didn't." is said for each spec"""
    check = consumable_ids() if check is None else list(check)
    out = {}
    if not check:
        return out
    for k in sorted(bundle):
        if not str(k).startswith("__acc_"):
            continue
        eid = str(k)[len("__acc_"):]
        for spec, st in sorted((bundle[k] or {}).items()):
            if not isinstance(st, dict) or st.get("difficulty") not in cw.DIFFICULTIES:
                continue
            logs = [p["cpm"] for p in (st.get("parses") or []) if isinstance(p, dict) and isinstance(p.get("cpm"), dict)]
            if len(logs) < 10:
                continue
            for sid in check:
                used = [float(c.get(str(sid), 0) or 0) > 0 for c in logs]
                wrong, n = use_told_wrongly(used)
                fair = sum(used) >= USE_SHARE * n and wrong <= SHARE * n
                if not fair:
                    continue
                out.setdefault(eid, {}).setdefault(spec, {})[sid] = True
                if log:
                    log("  use check %s %s %d: %d of %d used it, %d told wrongly, said"
                        % (eid, spec, sid, sum(used), n, wrong))
    return out


def ids(addon=gamelists.ADDON):
    """the spells the check is for (GameLists' rateCheck)"""
    return [int(x) for x in (gamelists.load(addon).get("rateCheck") or [])]


def side(mine, T, p10, p90):
    """the addon's NS.WholeCastSide on a per-minute row"""
    n = int(mine * T + 0.5)
    if (n + 1) / T < p10:
        return "below"
    if (n - 1) / T > p90:
        return "above"
    return "inside"


def told_wrongly(logs, sid, medians, dist):
    """(told wrongly, judged) over [(rate a minute, pull minutes)], or None
    with too few casters"""
    rates = [r for r, _ in logs]
    if sum(1 for r in rates if r > 0) < MIN_CASTERS:
        return None
    wrong = judged = 0
    for i, (r, T) in enumerate(logs):
        if T <= 0:
            continue
        others = [x for j, x in enumerate(rates) if j != i and x > 0]
        d = dist({str(sid): others}, medians({str(sid): others}, len(logs) - 1)).get(str(sid))
        if not d:
            continue
        judged += 1
        if side(r, T, d[0], d[4]) != "inside":
            wrong += 1
    return (wrong, judged) if judged else None


def build(bundle, medians, dist, check=None, log=None):
    """{eid: {spec: {sid: bool}}} for every cached raid boss; `medians` and
    `dist` are blueprint_fetch's cpm_medians and cpm_dist"""
    check = ids() if check is None else list(check)
    out = {}
    if not check:
        return out
    for k in sorted(bundle):
        if not str(k).startswith("__acc_"):
            continue
        eid = str(k)[len("__acc_"):]
        for spec, st in sorted((bundle[k] or {}).items()):
            if not isinstance(st, dict) or st.get("difficulty") not in cw.DIFFICULTIES:
                continue
            logs = [(p["cpm"], float(p["dur"]) / 60.0) for p in (st.get("parses") or [])
                    if isinstance(p, dict) and isinstance(p.get("cpm"), dict) and p.get("dur")]
            for sid in check:
                one = [(float(c.get(str(sid), 0) or 0), T) for c, T in logs]
                got = told_wrongly(one, sid, medians, dist)
                if not got:
                    continue
                wrong, judged = got
                fair = wrong <= SHARE * judged
                out.setdefault(eid, {}).setdefault(spec, {})[sid] = fair
                if log:
                    log("  rate check %s %s %d: %d of %d told wrongly, %s"
                        % (eid, spec, sid, wrong, judged, "compared" if fair else "left to the fight"))
    return out
