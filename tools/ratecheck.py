#!/usr/bin/env python3
"""Is a spell's casting rate fair to compare on this boss? (screenshot fix 7, Dec 26)

For every cast-rate row (follow-up 1, Dec 26: every spell with an 8 in 10
range; fix 7 checked only Reversion and Echo, from GameLists' rateCheck),
per spec and raid boss, from the cached cast logs of top players: hold each
top player's log out, build the 8 in 10 range from the others exactly as
the build does (blueprint_fetch's cpm_medians and cpm_dist, casters only),
and judge the held-out log by the addon's rule for that row:

  * per minute (Rotation.lua's NS.WholeCastSide): n = its casts over its
    own pull, rounded; below when (n + 1) / T < p10, above when
    (n - 1) / T > p90;
  * per use (Rotation.lua's rule 2: a row the others use PER_FIGHT_MAX
    times a kill or fewer, or a healing cooldown on the timeline, cdRows
    "heal"): its uses rounded; below at p10 * T - 1 or fewer, above at
    p90 * T + 1 or more.

The spell is compared on that boss when at most 2 in 10 of top players
would be told wrongly (SHARE), the same 8 in 10 the screen's range shows;
otherwise the addon leaves it to the fight. Timing claims (9 in 10
windows, defensive moments, big hits) keep their 1 in 10 bar, in their own
files.

  * raid bosses only, Mythic or Heroic logs, as every other per-boss line
    (cdwindows, bighits);
  * six casters or more, so every held-out range has the five logs a range
    needs; fewer, and the row isn't judged (nothing is shipped for it);
  * not the rows a rate never judges: situational spells (GameLists) and
    personal defensives (cdRows "def");
  * over all of the boss's logs (the profile's rateFair), and per hero tree
    over that tree's logs (the bucket's rateFair, keyed by subTree): a
    split profile shows the player its bucket's range.

The shipped form, per raid profile and per hero bucket:
    rateFair = { [spell id] = true or false, ... }
        true: compared on this boss; false: left to the fight. A spell with
        no entry is read as before.

CONSUMABLES (screenshot fix 13, Dec 26): "Top players use Light's
Potential. You didn't." For each consumable on GameLists' consumables list,
per spec and raid boss: hold each top player's log out; the line would be
said to them when 8 in 10 of the others used it and they didn't. It is said
on that boss when 8 in 10 or more of all of them used it and at most 2 in 10
would be told wrongly (follow-up 1: the cast-rate bar, SHARE).
    useFair = { [spell id] = true, ... }
        only where the line is said; no entry: not said

Offline: reads the cache the build already holds; stdlib only.
"""
import cdwindows as cw
import gamelists

SHARE = 0.20        # at most 2 in 10 top players told wrongly (the 8 in 10 range)
MIN_CASTERS = 6
PER_FIGHT_MAX = 6   # Rotation.lua's NS.PER_FIGHT_MAX: counted in uses at 6 a kill or fewer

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


def side(mine, T, p10, p90):
    """the addon's NS.WholeCastSide on a per-minute row"""
    n = int(mine * T + 0.5)
    if (n + 1) / T < p10:
        return "below"
    if (n - 1) / T > p90:
        return "above"
    return "inside"


def use_side(mine, T, p10, p90):
    """the addon's per-use band (Rotation.lua's rule 2) on one row"""
    n = int(mine * T + 0.5)
    if n <= p10 * T - 1:
        return "below"
    if n >= p90 * T + 1:
        return "above"
    return "inside"


def told_wrongly(logs, sid, medians, dist, heal=False):
    """(told wrongly, judged) over [(rate a minute, pull minutes)], or None
    with too few casters. A held-out log is judged per use when the others'
    typical rate times their typical kill is PER_FIGHT_MAX or fewer, or
    `heal` (a healing cooldown on the timeline); per minute otherwise."""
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
        # the profile's runSeconds: the others' middle pull, as the build takes it
        durs = sorted(t * 60.0 for j, (_, t) in enumerate(logs) if j != i and t > 0)
        run = (int(durs[len(durs) // 2]) / 60.0) if durs else 0
        per_use = heal or d[2] * (run if run > 0 else T) <= PER_FIGHT_MAX
        judged += 1
        if (use_side if per_use else side)(r, T, d[0], d[4]) != "inside":
            wrong += 1
    return (wrong, judged) if judged else None


def _judge(parses, check, medians, dist, heal_ids, skip, where, log):
    """{sid: bool} for one set of cast logs: `check` None judges every row
    with an 8 in 10 range over these logs"""
    logs = [(p["cpm"], float(p["dur"]) / 60.0) for p in parses
            if isinstance(p, dict) and isinstance(p.get("cpm"), dict) and p.get("dur")]
    if check is None:
        by = {}
        for c, _ in logs:
            for a, v in c.items():
                if float(v or 0) > 0:
                    by.setdefault(str(a), []).append(float(v))
        sids = sorted(int(a) for a in dist(by, medians(by, len(logs))) if str(a).isdigit())
    else:
        sids = list(check)
    out = {}
    for sid in sids:
        if sid in skip:
            continue
        one = [(float(c.get(str(sid), 0) or 0), T) for c, T in logs]
        got = told_wrongly(one, sid, medians, dist, heal=sid in heal_ids)
        if not got:
            continue
        wrong, judged = got
        fair = wrong <= SHARE * judged
        out[sid] = fair
        if log:
            log("  rate check %s %d: %d of %d told wrongly, %s"
                % (where, sid, wrong, judged, "compared" if fair else "left to the fight"))
    return out


def _kinds(addon, cdrows):
    """(situational ids, {spec: personal defensive ids}, {spec: healing
    cooldown ids}) from GameLists and the timeline's rows (cd_rows)"""
    sit = {int(x) for x in (gamelists.load(addon).get("situational") or {})}
    defs, heals = {}, {}
    for spec, rows in (cdrows or {}).items():
        for row in rows or []:
            if len(row) >= 3 and row[2] == "def":
                defs.setdefault(spec, set()).add(int(row[0]))
            elif len(row) >= 3 and row[2] == "heal":
                heals.setdefault(spec, set()).add(int(row[0]))
    return sit, defs, heals


def _raid_sets(bundle):
    for k in sorted(bundle):
        if not str(k).startswith("__acc_"):
            continue
        eid = str(k)[len("__acc_"):]
        for spec, st in sorted((bundle[k] or {}).items()):
            if isinstance(st, dict) and st.get("difficulty") in cw.DIFFICULTIES:
                yield eid, spec, st


def build(bundle, medians, dist, check=None, log=None, cdrows=None, addon=gamelists.ADDON):
    """{eid: {spec: {sid: bool}}} for every cached raid boss, over all of
    the boss's logs; `medians` and `dist` are blueprint_fetch's cpm_medians
    and cpm_dist, `cdrows` its cd_rows. `check` None judges every row with
    a range; a list judges those ids only."""
    if check is not None and not list(check):
        return {}
    sit, defs, heals = _kinds(addon, cdrows)
    out = {}
    for eid, spec, st in _raid_sets(bundle):
        got = _judge(st.get("parses") or [], check, medians, dist, heals.get(spec, set()),
                     sit | defs.get(spec, set()), "%s %s" % (eid, spec), log)
        if got:
            out.setdefault(eid, {})[spec] = got
    return out


def hero_build(bundle, medians, dist, check=None, log=None, cdrows=None, addon=gamelists.ADDON):
    """{eid: {spec: {subTree: {sid: bool}}}}: the same per hero tree, over
    that tree's logs, keyed by the subTree the profile's buckets carry"""
    if check is not None and not list(check):
        return {}
    sit, defs, heals = _kinds(addon, cdrows)
    out = {}
    for eid, spec, st in _raid_sets(bundle):
        subs = st.get("heroSubTrees") or {}
        parses = [p for p in (st.get("parses") or []) if isinstance(p, dict) and p.get("hero") is not None]
        for h in sorted({str(p["hero"]) for p in parses}):
            sub = subs.get(h) if isinstance(subs, dict) else None
            if not sub:
                continue
            got = _judge([p for p in parses if str(p["hero"]) == h], check, medians, dist,
                         heals.get(spec, set()), sit | defs.get(spec, set()),
                         "%s %s tree %s" % (eid, spec, sub), log)
            if got:
                out.setdefault(eid, {}).setdefault(spec, {})[int(sub)] = got
    return out
