#!/usr/bin/env python3
"""Ruling 005's offline experiments E1 and E2, from Warcraft Logs.

E1 - "next press". Do top players agree on what they press after an
     ability, per log, beyond what that ability's popularity explains?
     The 1.11.0 line "After Heart Strike, 14 of 18 top San'layn logs most
     often pressed Death Strike next" may ship only for rows that pass:
       * 10+ logs of that hero tree on that boss used the ability 4+ times;
       * in 70%+ of those logs the same next press is the most common one;
       * that press follows the ability 25+ points more often than its
         share of all presses (pooled);
       * leave one log out: the others' answer is that log's own answer
         80%+ of the time.
     E1 passes for a spec with 3+ such rows on a boss. If it fails, the
     next-press view dies and today's row stays (ruling 005).

E2 - damage, for a later tooltip only (X2). For DPS specs:
       * 80%+ of each log's damage is under ids it also cast (meter ids
         against cast ids);
       * across logs, DPS falls with time in gaps over 2 s at about the
         rate damage per active second predicts (slope within +-50%).

Casts are counted the way the client counts them, as far as a log
allows: casts only (no begincast), ids the build's own co-fire links
mark as part of another press dropped (echo, triggered, the second of a
pair). Gaps use gaps.py, the client's rule transcribed. Items, procs the
links do not catch, and channel ends are what a log cannot show; the
report says so.

    py offline_experiments.py --dry-run
    py offline_experiments.py --run
    py offline_experiments.py --run --bosses 3420,3470 --specs "Evoker:Preservation,Mage:Fire,Paladin:Protection"
    py offline_experiments.py --run --specdata "$ad\\Hindsight\\SpecData.lua"

--specdata also leaves out what the client leaves out of its next-press
rows, read from the installed reference: derived casts (a proc logged as
its own id) and the shipped co-fire links. A cast within 100 ms of the
one before counts as part of that press. Without both, a Verdant
Embrace logging two ids reads as a 100% "next press". Logs already
fetched are reused, so a rerun costs only the rankings calls.

Needs WCL_CLIENT_ID / WCL_CLIENT_SECRET, like the build. Results go to
offline_experiments.json and the screen; fetched logs are cached in the
build cache folder, so a rerun costs nothing.
"""
import argparse
import json
import os
import statistics
import sys

import subprocess

import blueprint_fetch as bf
import gaps
from luafind import find_lua

DEFAULT_BOSSES = [3420, 3470]                     # Sszorak, Nek'zali
DEFAULT_SPECS = ["Evoker:Preservation", "Mage:Fire", "Paladin:Protection"]
MIN_LOGS, MIN_USES = 10, 4
AGREE, ABOVE_BASE = 0.70, 0.25
# No "held out" figure (ruling 007): leaving one log out of a majority
# vote and asking whether it matches the others' majority is the
# agreement share again whenever agreement is 70% or more - verified on
# 37,757 simulated rows. A real hold-out needs logs the rows were not
# found on.
ROWS_NEEDED = 3
ID_SHARE = 0.80
SLOPE_TOL = 0.50
CALLS_PER_PARSE = 5                               # combatant info, ~2 cast pages, damage table, slack


# ---------------------------------------------------------------- E1 ----

SAME_PRESS_MS = 100


def press_sequence(events, drop):
    """A log's presses, in order: casts only, linked ids dropped, and a
    cast landing within 100 ms of the one before taken as part of that
    press. Warcraft Logs logs some one-press pairs a few ms apart
    (Verdant Embrace's 360995 then 361195), which the same-millisecond
    co-fire links cannot see; no player presses twice in 100 ms."""
    out, last_ts = [], None
    for e in events:
        aid = e.get("abilityGameID")
        if not (bf.WCL.is_cast_event(e) and aid) or aid in drop:
            continue
        ts = e.get("timestamp")
        if ts is not None and last_ts is not None and ts - last_ts < SAME_PRESS_MS:
            last_ts = ts
            continue
        out.append(aid)
        if ts is not None:
            last_ts = ts
    return out


def next_counts(seq):
    nxt = {}
    for a, b in zip(seq, seq[1:]):
        nxt.setdefault(a, {})
        nxt[a][b] = nxt[a].get(b, 0) + 1
    return nxt


def top_of(counts):
    """The most common next press, or None on a tie."""
    if not counts:
        return None
    best = max(counts.values())
    tops = [b for b, n in counts.items() if n == best]
    return tops[0] if len(tops) == 1 else None


def e1_rows(seqs):
    """E1 rows for one (boss, spec, hero tree) cohort. seqs: per-log
    press sequences. Returns every candidate row with its numbers."""
    per_log = [next_counts(s) for s in seqs]
    pooled_next, pooled_all, total = {}, {}, 0
    for nc in per_log:
        for a, nb in nc.items():
            for b, n in nb.items():
                pooled_next.setdefault(a, {})
                pooled_next[a][b] = pooled_next[a].get(b, 0) + n
                pooled_all[b] = pooled_all.get(b, 0) + n
                total += n
    rows = []
    for a in pooled_next:
        users = [i for i, nc in enumerate(per_log) if sum(nc.get(a, {}).values()) >= MIN_USES]
        if len(users) < MIN_LOGS:
            continue
        tops = [top_of(per_log[i][a]) for i in users]
        votes = {}
        for t in tops:
            if t is not None:
                votes[t] = votes.get(t, 0) + 1
        if not votes:
            continue
        modal = max(votes, key=lambda b: votes[b])
        k = votes[modal]
        cond = pooled_next[a].get(modal, 0) / max(1, sum(pooled_next[a].values()))
        base = pooled_all.get(modal, 0) / max(1, total)
        row = {"a": a, "b": modal, "k": k, "n": len(users),
               "agree": k / len(users), "cond": cond, "base": base}
        row["pass"] = row["agree"] >= AGREE and cond - base >= ABOVE_BASE
        rows.append(row)
    rows.sort(key=lambda r: (-r["pass"], -r["agree"]))
    return rows


# ---------------------------------------------------------------- E2 ----

def id_share(damage_entries, cast_ids):
    tot = sum(float(e.get("total") or 0) for e in damage_entries)
    if tot <= 0:
        return None
    mine = sum(float(e.get("total") or 0) for e in damage_entries
               if e.get("guid") in cast_ids)
    return mine / tot


def life_of(events, t0_ms):
    out = []
    for e in events:
        typ = e.get("type")
        if typ in ("begincast", "cast", "empowerstart", "empowerend"):
            out.append({"type": typ, "abilityGameID": e.get("abilityGameID"),
                        "_t": (e.get("timestamp", t0_ms) - t0_ms) / 1000.0})
    return out


def ols(xs, ys):
    n = len(xs)
    mx, my = sum(xs) / n, sum(ys) / n
    sxx = sum((x - mx) ** 2 for x in xs)
    if sxx == 0:
        return None, None
    sxy = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    syy = sum((y - my) ** 2 for y in ys)
    r = sxy / (sxx * syy) ** 0.5 if syy > 0 else 0.0
    return sxy / sxx, r


def e2_stats(logs):
    """logs: [{"dps", "dur", "gapPerMin", "deadSeconds", "idShare"}]."""
    shares = [l["idShare"] for l in logs if l.get("idShare") is not None]
    usable = [l for l in logs if l.get("dps") and l.get("dur")]
    out = {"logs": len(logs), "idShareMedian": statistics.median(shares) if shares else None}
    out["idPass"] = out["idShareMedian"] is not None and out["idShareMedian"] >= ID_SHARE
    if len(usable) >= MIN_LOGS:
        xs = [l["gapPerMin"] for l in usable]
        ys = [l["dps"] for l in usable]
        slope, r = ols(xs, ys)
        dpas = statistics.median(l["dps"] * l["dur"] / max(1.0, l["dur"] - l["deadSeconds"])
                                 for l in usable)
        predicted = -dpas / 60.0
        out.update({"slope": slope, "r": r, "predicted": predicted,
                    "gapRange": (min(xs), max(xs))})
        out["slopePass"] = (slope is not None and predicted < 0
                            and abs(slope - predicted) <= SLOPE_TOL * abs(predicted))
    else:
        out["slopePass"] = False
        out["why"] = "fewer than %d logs with DPS and length" % MIN_LOGS
    out["pass"] = out["idPass"] and out["slopePass"]
    return out


# ---------------------------------------------------------------- fetch -

def fetch_cohort(w, boss, cls, spec, n, cache):
    """Up to n top parses: events, damage table (DPS only), hero tree."""
    metric = bf.metric_for(cls, spec)
    entries, used_diff = [], None
    for diff in ("mythic", "heroic"):
        got, _, _ = w.spec_top_variants(boss, cls, spec, n=n * 2, metric=metric,
                                        difficulty=w.DIFF[diff])
        if len(got) >= n:
            entries, used_diff = got, diff
            break
        if len(got) > len(entries):
            entries, used_diff = got, diff
    logs = []
    for e in entries:
        if len(logs) >= n:
            break
        rep = e.get("report") or {}
        key = "%s|%s|%s" % (rep.get("code"), rep.get("fightID"), e.get("name"))
        if key not in cache:
            fight, details = w.combatant_info(rep.get("code"), rep.get("fightID"), quiet=True)
            if not fight:
                continue
            src = w.resolve_source_id(details, e.get("name"), e.get("class") or e.get("type"))
            if not src:
                continue
            ev = w.casts(rep.get("code"), fight, src, quiet=True) or []
            dmg = None
            if metric == "dps":
                tbl = w._table(rep.get("code"), fight, src, "DamageDone")
                dmg = (tbl or {}).get("entries") if isinstance(tbl, dict) else None
            cache[key] = {"events": ev, "damage": dmg,
                          "startTime": fight["startTime"], "endTime": fight["endTime"]}
        c = cache[key]
        logs.append({"entry": e, "hero": bf.hero_tree_of(e), "events": c["events"],
                     "damage": c["damage"], "t0": c["startTime"],
                     "dur": (c["endTime"] - c["startTime"]) / 1000.0,
                     "amount": e.get("amount")})
    return logs, used_diff, metric


def cofire_rows(logs):
    """Same-millisecond co-fire rows, built as fetch_casts_for builds them."""
    rows = []
    for l in logs:
        n, after, anyc = {}, {}, {}
        grp_ts, grp_ids = None, []
        for e in l["events"]:
            if not bf.WCL.is_cast_event(e) or not e.get("abilityGameID"):
                continue
            aid, ts = e["abilityGameID"], e.get("timestamp")
            n[aid] = n.get(aid, 0) + 1
            if ts is not None and ts == grp_ts:
                partners = {x for x in grp_ids if x != aid}
                if partners:
                    anyc[aid] = anyc.get(aid, 0) + 1
                    row = after.setdefault(aid, {})
                    for x in partners:
                        row[x] = row.get(x, 0) + 1
                grp_ids.append(aid)
            else:
                grp_ts, grp_ids = ts, [aid]
        rows.append({"cofire": {"n": n, "after": after, "any": anyc}})
    return rows


def linked_drop(logs):
    links = bf.classify_cast_links(cofire_rows(logs))
    drop = set(int(b) for b in links.get("echo", {}))
    drop |= set(int(t) for t in links.get("triggered", []))
    for a, b in links.get("pair", []):
        drop.add(max(int(a), int(b)))
    return drop


def read_exclusions(specdata):
    """{(encounterID, "Class:Spec"): {id: why}} from the installed reference."""
    if not specdata:
        return {}
    here = os.path.dirname(os.path.abspath(__file__))
    lua, _ = find_lua(prefer=None, extra_dirs=[here])
    if not lua:
        raise SystemExit("no Lua interpreter found for --specdata")
    r = subprocess.run([lua, os.path.join(here, "exclusions_dump.lua"), specdata],
                       capture_output=True, text=True)
    out = {}
    for line in r.stdout.splitlines():
        f = line.split()
        if len(f) == 5 and f[0] == "EXCL":
            try:
                out.setdefault((int(f[1]), f[2].replace("_", " ")), {})[int(f[3])] = f[4]
            except ValueError:
                continue
        elif f and f[0] == "ERR":
            raise SystemExit(line)
    return out


def analyse(boss, cs, logs, metric, client_excl=None):
    drop = linked_drop(logs) | set(client_excl or ())
    by_tree = {}
    for l in logs:
        by_tree.setdefault(l["hero"], []).append(press_sequence(l["events"], drop))
    e1 = {}
    for tree, seqs in by_tree.items():
        rows = e1_rows(seqs)
        e1[str(tree)] = {"logs": len(seqs), "rows": rows,
                         "passing": sum(1 for r in rows if r["pass"])}
    out = {"boss": boss, "spec": cs, "metric": metric, "dropped": sorted(drop), "e1": e1}
    if metric == "dps":
        e2logs = []
        for l in logs:
            g = gaps.log_gaps(life_of(l["events"], l["t0"]))
            cast_ids = {e.get("abilityGameID") for e in l["events"] if bf.WCL.is_cast_event(e)}
            e2logs.append({"dps": l["amount"], "dur": l["dur"], "deadSeconds": g["deadSeconds"],
                           "gapPerMin": g["deadSeconds"] / max(1.0, l["dur"] / 60.0),
                           "idShare": id_share(l["damage"] or [], cast_ids)})
        out["e2"] = e2_stats(e2logs)
    return out


def report(results):
    lines = []
    for r in results:
        lines.append("\n%s on boss %s (%s, %s)" % (r["spec"], r["boss"], r.get("difficulty"), r["metric"]))
        for tree, t in r["e1"].items():
            lines.append("  E1, hero tree %s: %d logs, %d of %d rows pass (need %d)  ->  %s" % (
                tree, t["logs"], t["passing"], len(t["rows"]), ROWS_NEEDED,
                "PASS" if t["passing"] >= ROWS_NEEDED else
                ("too few logs" if t["logs"] < MIN_LOGS else "FAIL")))
            for row in t["rows"][:5]:
                lines.append("    after %s: %s in %d of %d logs (%.0f%%), %.0f points over base%s%s" % (
                    row["a"], row["b"], row["k"], row["n"], 100 * row["agree"],
                    100 * (row["cond"] - row["base"]),
                    "  (the same press again)" if row["a"] == row["b"] else "",
                    "  pass" if row["pass"] else ""))
        if "e2" in r:
            e = r["e2"]
            lines.append("  E2: damage under cast ids, median %s (need 80%%); slope %s vs predicted %s%s  ->  %s" % (
                "-" if e.get("idShareMedian") is None else "%.0f%%" % (100 * e["idShareMedian"]),
                "-" if e.get("slope") is None else "%.0f" % e["slope"],
                "-" if e.get("predicted") is None else "%.0f" % e["predicted"],
                "" if e.get("r") is None else " (r %.2f)" % e["r"],
                "PASS" if e["pass"] else "FAIL"))
    # Judged per (spec, boss), as a player reads it (ruling 007): the
    # earlier "by spec" line passed a spec when either boss passed.
    verdicts = []
    for r in results:
        ok = any(t["passing"] >= ROWS_NEEDED for t in r["e1"].values())
        verdicts.append("%s on %s %s" % (r["spec"], r["boss"], "PASS" if ok else "FAIL"))
    lines.append("\nE1 by spec and boss: " + ", ".join(verdicts))
    allok = bool(verdicts) and all(v.endswith("PASS") for v in verdicts)
    lines.append("E1 overall: %s" % ("PASS" if allok else "FAIL (every spec and boss must pass)"))
    lines.append("Not visible to a log, so not counted the client's way: item and trinket presses,")
    lines.append("procs the co-fire links miss, and when a channel ends (it reads as an instant).")
    return "\n".join(lines)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--run", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--bosses", default=",".join(str(b) for b in DEFAULT_BOSSES))
    ap.add_argument("--specs", default=",".join(DEFAULT_SPECS))
    ap.add_argument("--parses", type=int, default=25)
    ap.add_argument("--out", default="offline_experiments.json")
    ap.add_argument("--specdata", help="installed SpecData.lua: also leave out what the client leaves out")
    a = ap.parse_args(argv)
    bosses = [int(x) for x in a.bosses.split(",") if x.strip()]
    specs = [s.strip() for s in a.specs.split(",") if s.strip()]
    calls = len(bosses) * len(specs) * (a.parses * CALLS_PER_PARSE + 2)
    print("E1/E2: %d bosses x %d specs x %d parses" % (len(bosses), len(specs), a.parses))
    print("  ~%d API calls, ~%d points of an 18000-point hour (about %.0f minutes of budget)"
          % (calls, calls * bf.POINTS_PER_CALL_GUESS, 60.0 * calls * bf.POINTS_PER_CALL_GUESS / 18000))
    if a.dry_run or not a.run:
        print("  nothing fetched. add --run to fetch.")
        return 0
    cid, secret = os.environ.get("WCL_CLIENT_ID"), os.environ.get("WCL_CLIENT_SECRET")
    if not cid or not secret:
        print("  set WCL_CLIENT_ID and WCL_CLIENT_SECRET first")
        return 2
    excl = read_exclusions(a.specdata)
    if a.specdata:
        print("  leaving out the client's own exclusions for %d (boss, spec) pairs" % len(excl))
    bf.load_trait_data()
    w = bf.WCL(cid, secret)
    if not w.authenticate():
        print("  could not authenticate")
        return 2
    w.check_rate_limit()
    cpath = bf.CACHE / "offline_experiments_cache.json"
    cache = json.loads(cpath.read_text()) if cpath.exists() else {}
    results = []
    for boss in bosses:
        for cs in specs:
            cls, spec = cs.split(":", 1)
            logs, diff, metric = fetch_cohort(w, boss, cls, spec, a.parses, cache)
            bf.CACHE.mkdir(exist_ok=True)
            cpath.write_text(json.dumps(cache))
            r = analyse(boss, cs, logs, metric, excl.get((boss, cs)))
            r["difficulty"] = diff
            results.append(r)
            print("  %s on %s: %d logs (%s)" % (cs, boss, len(logs), diff))
    text = report(results)
    print(text)
    with open(a.out, "w") as fh:
        json.dump(results, fh, indent=1, default=str)
    print("\nwritten:", a.out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
