#!/usr/bin/env python3
"""X0 (ruling 005): does a log-based gap counter match what Hindsight
measured in game?

Local and read-only - no Warcraft Logs. Needs two files from the same
raid night, with /combatlog on:
  * WoW's combat log, Logs\\WoWCombatLog-<date>.txt
  * your CHARACTER SavedVariables, WTF\\Account\\<account>\\<realm>\\
    <character>\\SavedVariables\\Hindsight.lua (Hindsight keeps the last
    pull of each boss there, with its gaps)

    py x0_gaps.py --log "<combat log>" --sv "<character Hindsight.lua>" --player Psychostep

For each saved boss pull it finds the same pull in the log (same boss,
start within 5 s), runs gaps.py on the log - the client's rule,
transcribed - and compares time in gaps over 2 s. X0 passes when 3 or
more pulls agree within 2 s or 10%, whichever is larger. Only then may
the next rebuild ship a top-player gap range (005's R2).

Empowered casts (Evoker): since 1.10.1 Hindsight holds an empower like a
channel (the probe night put its cast time at the empower's start, so
1.10.0 read the hold as idle). Pulls recorded on 1.10.0 match the
"1.10.0 rule" column instead. The report also shows how far Hindsight's
cast times sit from each empower's start and release.
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from statistics import median

import combatlog
import gaps
from luafind import find_lua

HERE = os.path.dirname(os.path.abspath(__file__))
RESULTS = os.path.join(HERE, "x0_results.json")
GAP_RULE = 2          # Core.lua NS.GAP_RULE: the 1.10.1 rule
NEED_PER_SPEC = 3
MATCH_S = 5.0
MATCH_APPROX_S = 20.0   # 1.9.x pulls: start = savedAt - duration
NEED = 3


def _num(f, i, typ):
    """A saved field from x0_dump.lua's PULL line, or None ("nil", absent)."""
    try:
        return typ(f[i]) if len(f) > i and f[i] != "nil" else None
    except ValueError:
        return None


def _flag(f, i):
    return {"true": True, "false": False}.get(f[i]) if len(f) > i else None


DIED_SAME_S = 0.5      # diedAt against the first UNIT_DIED: the same death


def saved_vs_log(p, f):
    """JUDGE 1.10.2 ITEM 13 (rule 7): what the recorder saved for this pull,
    beside what the game's own combat log says. Lines, one per field:
    difficultyID against ENCOUNTER_START, kill against ENCOUNTER_END,
    diedAt against the first UNIT_DIED (unconscious is not a death), and
    the first res after it. "not saved" where the pull has no such field."""
    def verdict(a, b):
        return "same" if a == b else "DIFFERENT"
    out = []
    ld = f.get("difficulty")
    sd = p.get("difficultyID")
    out.append("difficulty %s / log %s%s" % (
        "not saved" if sd is None else "saved %d" % sd, ld if ld else "none",
        "" if sd is None else "  " + verdict(sd, ld)))
    lk = "kill" if f.get("kill") else "wipe"
    sk = p.get("kill")
    out.append("kill %s / log %s%s" % (
        "not saved" if sk is None else "saved %s" % ("kill" if sk else "wipe"), lk,
        "" if sk is None else "  " + verdict("kill" if sk else "wipe", lk)))
    deaths = [x["_t"] for x in f.get("deaths") or [] if not x.get("unconscious")]
    first = min(deaths) if deaths else None
    sdied = p.get("diedAt")
    log_d = "none" if first is None else "%.2f s (first UNIT_DIED)" % first
    if sdied is None:
        out.append("died not saved / log %s" % log_d)
    else:
        same = first is not None and abs(sdied - first) <= DIED_SAME_S
        out.append("died saved %.2f s / log %s  %s" % (sdied, log_d, "same" if same else "DIFFERENT"))
    res = [t for t in f.get("res") or [] if first is not None and t > first]
    out.append("first res log %s" % ("%.2f s" % min(res) if res else "none"))
    return out


INTERVAL_SAME_S = 0.5


def interval_rows(mine, log, tol=INTERVAL_SAME_S):
    """1.10.3 T8 (ruling section 6): Hindsight's gap intervals beside the
    log's, for one pull. Each span is (start s, length s). A span of one
    side is paired with the span of the other it overlaps most; the rest
    are listed as only on one side. Rows (mine or None, log or None, note),
    in time order; the note gives log minus Hindsight."""
    def overlap(a, b):
        return min(a[0] + a[1], b[0] + b[1]) - max(a[0], b[0])
    used, rows = set(), []
    for m in sorted(mine):
        best, bo = None, 0.0
        for i, l in enumerate(sorted(log)):
            o = overlap(m, l)
            if i not in used and o > bo:
                best, bo = i, o
        if best is None:
            rows.append((m, None, "only in Hindsight"))
            continue
        used.add(best)
        l = sorted(log)[best]
        ds, dl = l[0] - m[0], l[1] - m[1]
        rows.append((m, l, "same" if abs(ds) <= tol and abs(dl) <= tol else
                     "start %+.2f s, length %+.2f s" % (ds, dl)))
    for i, l in enumerate(sorted(log)):
        if i not in used:
            rows.append((None, l, "only in the log"))
    rows.sort(key=lambda r: (r[0] or r[1])[0])
    return rows


def interval_totals(rows):
    r2 = lambda x: round(x + 0.0, 2)
    return {"hindsight": r2(sum(m[1] for m, _l, _n in rows if m)),
            "log": r2(sum(l[1] for _m, l, _n in rows if l)),
            "onlyLog": r2(sum(l[1] for m, l, _n in rows if l and not m)),
            "onlyHindsight": r2(sum(m[1] for m, l, _n in rows if m and not l)),
            "lengthDiff": r2(sum(l[1] - m[1] for m, l, _n in rows if m and l))}


def print_intervals(pairs):
    """Every matched pull's intervals, both sides. Writes nothing."""
    span = lambda x: ("%.2f +%.2f" % x if x else "-").ljust(11)
    for p, f in pairs:
        la = gaps.log_gaps(f["life"], empower="as_cast")
        rows = interval_rows(list(p["dead"]), [tuple(x) for x in la["spans"]])
        t = interval_totals(rows)
        print("\n%s (%s), saved start %d, gap rule %s" % (f["name"][:24], "kill" if f.get("kill") else "wipe",
                                                         p["startedAt"], p.get("gapRule", 0)))
        print("  Hindsight            log")
        for m, l, note in rows:
            print("  %s     %s     %s" % (span(m), span(l), note))
        print("  Hindsight %.1f s, log %.1f s: only in the log %.1f s, only in Hindsight %.1f s, length differences %.1f s"
              % (t["hindsight"], t["log"], t["onlyLog"], t["onlyHindsight"], t["lengthDiff"]))


def read_sv(path):
    lua, _ = find_lua(prefer=None, extra_dirs=[HERE])
    if not lua:
        raise SystemExit("no Lua interpreter found")
    r = subprocess.run([lua, os.path.join(HERE, "x0_dump.lua"), path],
                       capture_output=True, text=True)
    pulls, cur = [], None
    for line in r.stdout.splitlines():
        f = line.split()
        if not f:
            continue
        if f[0] == "ERR":
            raise SystemExit(line[4:])
        if f[0] == "PULL":
            cur = {"encounterID": int(f[1]), "startedAt": int(f[2]),
                   "duration": float(f[3]), "kind": f[4], "dead": [], "casts": [],
                   "approx": len(f) > 5 and f[5] == "approx",
                   "spec": f[6].replace("_", " ") if len(f) > 6 else "?",
                   "gapRule": int(f[7]) if len(f) > 7 else 0,
                   "difficultyID": _num(f, 8, int), "kill": _flag(f, 9), "diedAt": _num(f, 10, float)}
            pulls.append(cur)
        elif f[0] == "DEAD" and cur:
            cur["dead"].append((float(f[1]), float(f[2])))
        elif f[0] == "CAST" and cur and f[2] != "nil":
            cur["casts"].append((float(f[1]), int(f[2])))
    return pulls


def match(pulls, fights):
    out = []
    for p in pulls:
        if p["kind"] != "boss" or not p["encounterID"]:
            continue
        best = None
        for f in fights:
            if f["encounterID"] != p["encounterID"]:
                continue
            d = abs(f["startTime"] / 1000.0 - p["startedAt"])
            if d <= (MATCH_APPROX_S if p.get("approx") else MATCH_S) and (best is None or d < best[0]):
                best = (d, f)
        if best:
            out.append((p, best[1]))
    return out


def empower_timing(p, f):
    """Median offset of Hindsight's cast time from each empower's start
    and release, for the empowered spells in this pull."""
    starts = [e for e in f["life"] if e["type"] == "empowerstart"]
    ends = [e for e in f["life"] if e["type"] == "empowerend"]
    ids = {e["abilityGameID"] for e in ends}
    if not ids:
        return None
    to_start, to_end = [], []
    for t, sid in p["casts"]:
        if sid not in ids:
            continue
        s = min((e for e in starts if e["abilityGameID"] == sid),
                key=lambda e: abs(e["_t"] - t), default=None)
        e = min((x for x in ends if x["abilityGameID"] == sid),
                key=lambda x: abs(x["_t"] - t), default=None)
        if s:
            to_start.append(t - s["_t"])
        if e:
            to_end.append(t - e["_t"])
    if not to_start and not to_end:
        return None
    return {"casts": len(to_end or to_start),
            "fromStart": median(to_start) if to_start else None,
            "fromRelease": median(to_end) if to_end else None}


class ResultsUnreadable(RuntimeError):
    """The results file exists but cannot be read. x0 stops and writes
    nothing: restarting from an empty history would forget every earlier
    night, including pulls that DISAGREED (DE3)."""


def player_key(player):
    """Results are keyed on the case-folded name: combatlog matches the
    name case-insensitively, so 'Psychostep' and 'psychostep' are one
    character (DE4)."""
    return str(player).casefold()


def load_results(path):
    """{key: row} from the results file, or {} when there is none yet.

    utf-8-sig, so a file re-saved by an editor with a BOM reads normally.
    Any other unreadable file raises ResultsUnreadable, naming it. Old
    keys ("Psychostep|<start>") migrate to the case-folded key; two old
    keys for the same pull become one."""
    if not os.path.exists(path):
        return {}
    try:
        with open(path, encoding="utf-8-sig") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        raise ResultsUnreadable("cannot read %s (%s: %s); nothing was written. Restore it from "
                                "%s.bak or fix it, then run again." % (path, type(e).__name__, e, path))
    if not isinstance(data, dict):
        raise ResultsUnreadable("cannot read %s: it holds a %s, not the results table; nothing "
                                "was written. Restore it from %s.bak." % (path, type(data).__name__, path))
    out = {}
    for k in sorted(data):
        name, sep, start = str(k).rpartition("|")
        nk = "%s|%s" % (player_key(name), start) if sep else str(k)
        out.setdefault(nk, data[k])
    return out


def write_results(path, data):
    """Write whole or not at all: a temp file, then os.replace, keeping
    the file it replaces as one .bak."""
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, indent=1, sort_keys=True)
        f.flush()
        os.fsync(f.fileno())
    if os.path.exists(path):
        shutil.copy2(path, path + ".bak")
    os.replace(tmp, path)


def save_results(path, player, rows):
    """Merge this run's pulls into the results kept across nights and
    characters, keyed by case-folded character and pull start
    (idempotent). Raises ResultsUnreadable, writing nothing, when the
    existing file cannot be read."""
    data = load_results(path)
    for r in rows:
        data["%s|%d" % (player_key(player), r["startedAt"])] = dict(r, player=player)
    write_results(path, data)
    return data


def gapcheck_specs(results):
    """{spec: {"pulls": n, "agree": k}} for the specs GapCheck lists.

    Ruling 007, F2: 3 or more of the owner's pulls agreeing within X0's
    tolerance, and (the stricter reading, as F1 asks) none disagreeing.
    Only pulls whose gaps were counted under the current rule count for
    an Evoker spec - 1.10.0 counted empower holds as gaps. Other specs'
    rule did not change between 1.10.0 and 1.10.1, so their older pulls
    count. Blank or unknown specs never list.
    """
    by = {}
    for spec, rows in counted_pulls(results).items():
        by[spec] = {"pulls": len(rows), "agree": sum(1 for r in rows if r.get("agrees"))}
    return {s: b for s, b in sorted(by.items())
            if b["agree"] >= NEED_PER_SPEC and b["agree"] == b["pulls"]}


def counted_pulls(results):
    """{spec: [row, ...]}: the pulls gapcheck_specs counts for each spec
    (an Evoker spec only on the current gap rule; blank specs never)."""
    by = {}
    for k in sorted(results):
        r = results[k]
        spec = r.get("spec") or "?"
        if spec == "?" or ":" not in spec:
            continue
        if spec.startswith("Evoker:") and int(r.get("gapRule") or 0) < GAP_RULE:
            continue
        by.setdefault(spec, []).append(r)
    return by


def disagreeing(results):
    """{spec: (disagreeing rows, counted pulls)} for every spec with a
    counted pull that disagrees with the combat log (1.10.3, ruling
    section 6: such a spec may not be on GapCheck's list)."""
    out = {}
    for spec, rows in counted_pulls(results).items():
        bad = [r for r in rows if not r.get("agrees")]
        if bad:
            out[spec] = (bad, len(rows))
    return out


def gapcheck_lua(specs, built):
    """GapCheck.lua's text, stamped like SpecData (stamp_checksum.py's
    canonical form: the file without its own sha256 line)."""
    body = ["-- GapCheck.lua - GENERATED by x0_gaps.py --write-gapcheck. Do not edit:",
            "-- the release gate checks its stamp (ruling 007, F2). The specs listed",
            "-- had their gap counter checked against the combat log on the author's",
            "-- own pulls; only they show top players' casting-gap range.",
            "local _, NS = ...",
            "NS.GapCheck = {",
            "    rule = %d," % GAP_RULE,
            "    built = %d," % int(built),
            "    specs = {"]
    for s, b in sorted(specs.items()):
        body.append('        ["%s"] = { pulls = %d, agree = %d },' % (s.replace('"', ''), b["pulls"], b["agree"]))
    body += ["    },", "}", ""]
    text = "\n".join(body)
    sha = hashlib.sha256(text.encode("utf-8")).hexdigest()
    lines = text.split("\n")
    lines.insert(lines.index("NS.GapCheck = {") + 1, '    sha256 = "%s",' % sha)
    return "\n".join(lines)


def newest_start(results):
    """The newest pull's startedAt: GapCheck's `built`, so the same
    results always give the same bytes (DE13)."""
    return max([int(r.get("startedAt") or 0) for r in results.values()] or [0])


def write_gapcheck(addon_dir, results, built=None):
    specs = gapcheck_specs(results)
    path = os.path.join(addon_dir, "GapCheck.lua")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(gapcheck_lua(specs, built if built is not None else newest_start(results)))
    return path, specs


_GC_ROW = re.compile(r'^\s*\["([^"]+)"\] = \{ pulls = (\d+), agree = (\d+) \},\s*$')


def read_gapcheck_specs(path):
    """{spec: {"pulls", "agree"}} listed by an existing GapCheck.lua, or
    None when there is no file."""
    if not os.path.exists(path):
        return None
    out = {}
    with open(path, encoding="utf-8-sig", errors="replace") as f:
        for line in f:
            m = _GC_ROW.match(line)
            if m:
                out[m.group(1)] = {"pulls": int(m.group(2)), "agree": int(m.group(3))}
    return out


def gapcheck_changes(prev, now):
    """One line per spec, the list now against the GapCheck it replaces.
    A spec that drops off is named first: a lost history shows here."""
    prev, now = prev or {}, now or {}
    out = []
    for s_ in sorted(set(prev) - set(now)):
        out.append("DROPPED %s (was %d of %d pulls agreeing)" % (s_, prev[s_]["agree"], prev[s_]["pulls"]))
    for s_ in sorted(now):
        b = now[s_]
        if s_ in prev:
            out.append("listed %s: %d of %d pulls agree (was %d of %d)"
                       % (s_, b["agree"], b["pulls"], prev[s_]["agree"], prev[s_]["pulls"]))
        else:
            out.append("NEW %s: %d of %d pulls agree" % (s_, b["agree"], b["pulls"]))
    return out


def write_gapcheck_report(addon_dir, results):
    """Write GapCheck.lua and print the listed specs against the one it
    replaces."""
    prev = read_gapcheck_specs(os.path.join(addon_dir, "GapCheck.lua"))
    path, specs = write_gapcheck(addon_dir, results)
    print("\nGapCheck.lua written: %s" % path)
    if prev is None:
        print("  (no earlier GapCheck.lua in that folder)")
    for line in gapcheck_changes(prev, specs):
        print("  " + line)
    if not specs:
        print("  no spec yet has %d agreeing pulls and none disagreeing" % NEED_PER_SPEC)
    return path, specs


def read_ranges(specdata):
    """{(encounterID, spec): (p10, p50, p90, n)}: top players' gap range
    per boss and spec, from a SpecData.lua (x0_ranges.lua reads it)."""
    if not specdata or not os.path.exists(specdata):
        return {}
    lua, _ = find_lua(prefer=None, extra_dirs=[HERE])
    if not lua:
        return {}
    r = subprocess.run([lua, os.path.join(HERE, "x0_ranges.lua"), specdata],
                       capture_output=True, text=True)
    out = {}
    for line in r.stdout.splitlines():
        f = line.split("\t")
        if len(f) == 7 and f[0] == "RANGE":
            try:
                out[(int(f[1]), f[2])] = (float(f[3]), float(f[4]), float(f[5]), int(f[6]))
            except ValueError:
                continue
    return out


def agreement_row(p, mine, logged, rng):
    """AE12: F1's agreement in the row's own unit (seconds in gaps a
    minute), beside the width of top players' p10-p90 range."""
    m = (p.get("duration") or 0) / 60.0
    if m <= 0:
        return None
    tol = max(2.0, 0.10 * max(abs(mine), abs(logged)))
    row = {"diff": (logged - mine) / m, "allowed": tol / m}
    if rng:
        row.update(p10=rng[0], p90=rng[2], width=rng[2] - rng[0], n=rng[3])
    return row


def interrupt_reading(mine, closed, left_open):
    """Which reading of an interrupted empower Hindsight's own figure
    matches: the game ending the hold at the interrupt ("closed"), or
    holding it until the next cast start ("left open")."""
    a, b = gaps.agrees(mine, closed), gaps.agrees(mine, left_open)
    if a and not b:
        return "closed"
    if b and not a:
        return "left open"
    return "both (can't tell)" if a else "neither"


def print_interrupts(intr):
    """DE1, rule 7: does the game client end an empower's hold when it is
    interrupted? Only pulls whose log has SPELL_EMPOWER_INTERRUPT can say."""
    print("\nInterrupted empowers (SPELL_EMPOWER_INTERRUPT): does the game end the hold there?")
    if not intr:
        print("  no pull in this log has an interrupted empower; this night cannot say")
        return
    print("%-26s %10s  %9s  %13s  %15s  %s" % ("pull", "interrupts", "Hindsight", "log: closed",
                                               "log: left open", "Hindsight matches"))
    tally = {}
    for name, n, mine, closed, left_open in intr:
        m = interrupt_reading(mine, closed, left_open)
        tally[m] = tally.get(m, 0) + 1
        print("%-26s %10d  %8.1fs  %12.1fs  %14.1fs  %s" % (name, n, mine, closed, left_open, m))
    print("  closed: %d   left open: %d   can't tell: %d   neither: %d" % (
        tally.get("closed", 0), tally.get("left open", 0), tally.get("both (can't tell)", 0),
        tally.get("neither", 0)))
    print("  'closed' on every pull that can tell: the client ends the hold on an interrupt,")
    print("  as the reference now does. Any 'left open': the client keeps holding, and")
    print("  Hindsight's own figure counts that time as a gap; tell the developer.")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--log", required=True)
    ap.add_argument("--sv", required=True, help="CHARACTER SavedVariables Hindsight.lua")
    ap.add_argument("--player", required=True)
    ap.add_argument("--results", default=RESULTS,
                    help="where pulls are kept across nights and characters (default: beside this tool)")
    ap.add_argument("--write-gapcheck", metavar="ADDON_DIR",
                    help="write ADDON_DIR/GapCheck.lua from every pull in --results")
    ap.add_argument("--intervals", action="store_true",
                    help="print each pull's gap intervals, Hindsight's beside the log's, and write nothing (1.10.3 T8)")
    ap.add_argument("--specdata", metavar="SPECDATA_LUA",
                    help="SpecData.lua for top players' range width (default: ADDON_DIR/SpecData.lua)")
    a = ap.parse_args(argv)
    # The history first: an unreadable results file stops the run before
    # anything is read or written (DE3).
    try:
        load_results(a.results)
    except ResultsUnreadable as e:
        print("STOPPED: %s" % e)
        return 2
    pulls = read_sv(a.sv)
    fights = combatlog.read_log(a.log, a.player)
    pairs = match(pulls, fights)
    print("saved boss pulls: %d   fights in the log: %d   matched: %d"
          % (sum(1 for p in pulls if p["kind"] == "boss"), len(fights), len(pairs)))
    if not pairs:
        print("\nNo saved pull matches a fight in this log. Use the log from the same")
        print("night as the pulls, with /combatlog on before the pull.")
        if a.write_gapcheck:
            write_gapcheck_report(a.write_gapcheck, load_results(a.results))
        return 1
    if a.intervals:
        # read-only: no results, no GapCheck, no agreement score
        print("Gap intervals over 2 s (start +length, seconds into the pull), log rule %d. Paired by overlap;"
              " 'same' within %.1f s." % (GAP_RULE, INTERVAL_SAME_S))
        print_intervals(pairs)
        return 0
    specdata = a.specdata or (os.path.join(a.write_gapcheck, "SpecData.lua") if a.write_gapcheck else None)
    ranges = read_ranges(specdata)
    print("\n%-26s %7s  %9s  %9s  %11s  %12s  %s" % ("pull", "length", "Hindsight", "log rule",
                                                      "1.10.0 rule", "no failures", "agrees"))
    agree, infer_ok = 0, 0
    emp, rows, unit, intr = [], [], [], []
    for p, f in pairs:
        mine = round(sum(g for _, g in p["dead"]), 2)
        la = gaps.log_gaps(f["life"], empower="as_cast")
        lb = gaps.log_gaps(f["life"], empower="as_instant")
        # what the reference build counts: Warcraft Logs has no failed
        # casts, so they are inferred (gaps.infer_failed); this night's
        # real ones re-check that inference
        lc = gaps.log_gaps(f["life"], empower="as_cast", failed="infer")
        ok = gaps.agrees(mine, la["deadSeconds"])
        agree += ok
        rows.append({"startedAt": p["startedAt"], "encounterID": p["encounterID"],
                     "spec": p.get("spec", "?"), "gapRule": p.get("gapRule", 0),
                     "recorded": mine, "log": la["deadSeconds"], "agrees": bool(ok)})
        infer_ok += gaps.agrees(la["deadSeconds"], lc["deadSeconds"])
        name = "%s (%s)" % (f["name"][:16], "kill" if f.get("kill") else "wipe")
        print("%-26s %6.0fs  %8.1fs  %8.1fs  %10.1fs  %11.1fs  %s" % (
            name, p["duration"], mine, la["deadSeconds"], lb["deadSeconds"], lc["deadSeconds"],
            "yes" if ok else "NO"))
        n_int = sum(1 for e in f["life"] if e.get("interrupted"))
        if n_int:
            # the 1.10.1 log rule: interrupts not read, unended empowers held
            lo = gaps.log_gaps([e for e in f["life"] if not e.get("interrupted")],
                               empower="as_cast", unended="open")["deadSeconds"]
            intr.append((name, n_int, mine, la["deadSeconds"], lo))
        unit.append((name, agreement_row(p, mine, la["deadSeconds"],
                                         ranges.get((p["encounterID"], p.get("spec", "?"))))))
        et = empower_timing(p, f)
        if et:
            emp.append(et)
    print("\nInferred failures (\"no failures\", what the reference counts) agree with this"
          " night's real ones on %d of %d pulls" % (infer_ok, len(pairs)))
    print("\nX0: %d of %d pulls agree (need %d)  ->  %s" % (
        agree, len(pairs), NEED, "PASS" if agree >= NEED else "NOT YET" if len(pairs) < NEED else "FAIL"))
    print("\nThe same agreement in the row's own unit (seconds in gaps a minute), beside")
    print("the width of top players' range (p10 to p90) for that boss:")
    print("%-26s %12s  %12s  %s" % ("pull", "log - yours", "allowed", "top players' range"))
    for name, u in unit:
        if not u:
            continue
        rng = ("%.2f to %.2f s/min, width %.2f (%d logs)" % (u["p10"], u["p90"], u["width"], u["n"])
               if "width" in u else "no range for this boss and spec" if ranges else
               "not read (pass --specdata SpecData.lua)")
        print("%-26s %+7.2f s/min  %6.2f s/min  %s" % (name, u["diff"], u["allowed"], rng))
    print_interrupts(intr)
    print("\nWhat Hindsight saved, against the combat log (rule 7: the game's own file decides)")
    for p, f in pairs:
        print("%s (%s)" % (f["name"][:16], "kill" if f.get("kill") else "wipe"))
        for line in saved_vs_log(p, f):
            print("    " + line)
    print("  'not saved': the pull predates the field (1.10.1 or older). DIFFERENT: tell the developer.")
    data = save_results(a.results, a.player, rows)
    if a.write_gapcheck:
        write_gapcheck_report(a.write_gapcheck, data)
    if emp:
        fs = [e["fromStart"] for e in emp if e["fromStart"] is not None]
        fr = [e["fromRelease"] for e in emp if e["fromRelease"] is not None]
        print("\nEmpowered casts: Hindsight's cast time, against the log")
        if fs:
            print("  after the empower STARTED: median %+.2f s" % median(fs))
        if fr:
            print("  after the empower was RELEASED: median %+.2f s" % median(fr))
        print("  Near 0 from the start: the game reports the cast when you begin it, and")
        print("  the hold until release is busy time (1.10.1). 1.10.0 counted it as a gap.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
