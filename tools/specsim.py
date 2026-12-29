#!/usr/bin/env python3
"""Per-spec simulation (roadmap 1.14, ruling 7.3): run every fixture as
that player through the real addon, and check what each tab draws.

    py specsim.py <addon folder> [--fixtures spec_fixtures] [--jobs N]
                  [--out report.txt] [--only <substring>]

Each fixture (make_spec_fixtures.py, set A from the owner's logs; set C,
generated perturbations with known answers) is replayed by
Hindsight-tests/specsim.lua in its own Lua process: a fresh install
stubbed as that player's spec, hero tree and talents. That file decides
the checks that need the drawn widgets; this one decides the ones that
need an INDEPENDENT RECOUNT from the fixture:

  rates     each rate row's "mine" equals the casts recounted here, up to
            the first death, over time to death (v2 1.2), within 0.01 a
            minute; "theirs" equals the p50 of the bucket the fixture's
            hero tree selects (AE1)
  X1        the player's gap figure equals gaps.py on the fixture, the
            death closing the last gap (ruling 6.1), within 0.05 s a
            minute; each guard of the range asserted from the fixture
  mapping   the recorded gaps equal replay_gaps.lua's on the same events
  Survival  deaths equal the fixture's UNIT_DIED (count, 0.1 s); "Your
            last 10 s" equals the fixture's casts in that window (003's
            rule, items included)
  rule 3    every drawn number sits on a row naming its unit and its
            comparison (or "I don't know" / "not compared"), read from
            the row structure specsim.lua prints
  repeat    the whole run twice gives identical output

Statuses: PASS, FAIL, AWAIT (depends on Builder B's work, not landed),
PEND (the thing is not built yet), INFO. A spec with no fixture is "not
simulated" and never counted as passed.

A PREDICTION under rule 7: castability is predicted from talents for
every spec but Preservation's p.filtered ids, and the client's event
order for specs the owner does not play is not known here.
"""
import argparse
import hashlib
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gaps  # noqa: E402
import trait_data  # noqa: E402
from luafind import find_lua  # noqa: E402

TESTS = os.path.join(HERE, "Hindsight-tests")
FIXTURES = os.path.join(HERE, "spec_fixtures")
RATE_TOL = 0.01          # casts a minute (ruling 7.3)
GAP_TOL = 0.05           # seconds a minute (ruling 7.3)
DEATH_TOL = 0.1          # seconds (ruling 7.3)
DEDUP = 0.15             # the recorder's same-id repeat window (NoteCast)
LAST_WINDOW = 10.0       # "Your last 10 s" (ruling 003)
PRE_PULL = 10.0
DIFF_ID = {"normal": 14, "heroic": 15, "mythic": 16, "lfr": 17}
STATUSES = ("PASS", "FAIL", "AWAIT", "PEND", "INFO")


# ------------------------------------------------------------ fixtures
def read_fixture(path):
    fx = {"talents": [], "ev": [], "deaths": [], "res": [], "nocast": set(), "path": path, "names": {}}
    for line in open(path, encoding="utf-8"):
        k, _, v = line.rstrip("\n").partition(" ")
        if k == "FIXTURE":
            fx["id"] = v
        elif k == "set":
            fx["set"] = v
        elif k == "spec":
            sid, key = v.split(" ", 1)
            fx["spec"], fx["key"] = int(sid), key.replace("_", " ")
        elif k == "hero":
            sub, nm = v.split(" ", 1)
            fx["sub"], fx["hero"] = int(sub), (None if nm == "-" else nm.replace("_", " "))
        elif k == "enc":
            e, d, n = v.split()
            fx["enc"], fx["diff"], fx["size"] = int(e), int(d), int(n)
        elif k == "outcome":
            fx["kill"] = v == "kill"
        elif k == "dur":
            fx["dur"] = float(v)
        elif k == "nocast":
            fx["nocast"] = {int(x) for x in v.split() if x.isdigit()}
        elif k == "castable":
            # set B: castable = what the log casts; the recount leaves out the rest
            fx["castable"] = {int(x) for x in v.split() if x.isdigit()}
        elif k == "death":
            fx["deaths"].append(float(v))
        elif k == "res":
            fx["res"].append(float(v.split()[0]))
        elif k == "spell":
            sid, nm = v.split(" ", 1)
            fx["names"][int(sid)] = nm
        elif k == "ev":
            f = v.split()
            # markers (make_spec_fixtures): "interrupted" (an empower's end)
            # or "predicted" (a failure inferred for a player who did not
            # write the log, judge 3f)
            fx["ev"].append({"_t": float(f[0]), "type": f[1], "abilityGameID": int(f[2]),
                             "interrupted": "interrupted" in f[3:], "predicted": "predicted" in f[3:]})
        elif k in ("expect", "perturb", "base", "gapcheck", "gapversion", "bucketn", "refdiff", "seam", "histpull"):
            fx.setdefault("extra", {}).setdefault(k, []).append(v)
    return fx


def read_items(fdir):
    p = os.path.join(fdir, "items.txt")
    if not os.path.exists(p):
        return set()
    return {int(l.split()[1]) for l in open(p) if l.startswith("item ")}


# --------------------------------------------------------- the recount
def recount_presses(fx, items, until):
    """What the recorder should keep, recounted from the fixture: every
    SPELL_CAST_SUCCESS before `until` (plus pre-pull presses inside the
    client's 10 s ring), one per empower of the same spell, a same-id
    repeat inside 0.15 s once; item uses apart, and ids the client cannot
    press (castability) left out. Returns (presses, items, ambiguous):
    lists of (t, id), and how many repeats sit on the 0.15 s boundary
    itself, where a float clock (the game's or this one) can go either way."""
    presses, used, amb = [], [], 0
    aside = []
    ambiguous = []
    last_id, last_t = None, None
    open_emp, counted_in_emp = None, False
    for e in sorted(fx["ev"], key=lambda e: (e["_t"], e["type"] != "begincast")):
        t, typ, sid = e["_t"], e["type"], e["abilityGameID"]
        if t >= until:
            break
        if typ == "empowerstart":
            open_emp, counted_in_emp = sid, False
            continue
        if typ == "empowerend":
            open_emp = None
            continue
        if typ != "cast" or t < -PRE_PULL:
            continue
        if open_emp == sid:
            if counted_in_emp:
                continue
            counted_in_emp = True
        if t >= 0 and last_id == sid and last_t is not None:
            if abs((t - last_t) - DEDUP) < 1e-6:
                amb += 1
                ambiguous.append((t, sid))
            elif t - last_t < DEDUP:
                continue
        if sid in items:
            used.append((t, sid))
            continue
        if sid in fx["nocast"]:
            aside.append((t, sid))
            continue
        presses.append((t, sid))
        if t >= 0:
            last_id, last_t = sid, t
    recount_presses.ambiguous = ambiguous
    recount_presses.aside = aside
    return presses, used, amb


def recount_counts(fx, items, until):
    presses, _used, amb = recount_presses(fx, items, until)
    counts = {}
    for _t, sid in presses:
        counts[sid] = counts.get(sid, 0) + 1
    return counts, amb


FILT_PER_ID, FILT_MAX, PRE_KEEP = 12, 100, 40.0


def recount_set_aside(fx, items):
    """The addon's NS.SetAsideCounts on the fixture (owner, Dec 23): what
    the client set aside (nocast) from the 10 s before the pull to its end,
    and pressable presses 40 to 10 s before it. Returns (extra, unknown):
    id -> presses to the first death; ids whose count the saved times
    can't settle (more than 12 of one id, or the 100 kept times full, with
    a death). Only rows compared against the reference take these."""
    death = first_death(fx)
    recount_presses(fx, items, fx["dur"] + 1e-6)
    aside = recount_presses.aside
    n, pre, to_death, timed, kept = {}, {}, {}, {}, 0
    for t, sid in aside:
        n[sid] = n.get(sid, 0) + 1
        if t < 0:
            pre[sid] = pre.get(sid, 0) + 1
        elif n[sid] <= FILT_PER_ID and kept < FILT_MAX:
            kept += 1
            timed[sid] = timed.get(sid, 0) + 1
            if death is None or t <= death:
                to_death[sid] = to_death.get(sid, 0) + 1
    extra, unknown = {}, set()
    for sid, k in n.items():
        if death is None:
            extra[sid] = k
        elif timed.get(sid, 0) >= k:
            extra[sid] = to_death.get(sid, 0)
        elif k > FILT_PER_ID or kept >= FILT_MAX:
            unknown.add(sid)
        else:
            extra[sid] = to_death.get(sid, 0) + (k - timed.get(sid, 0))
    for e in fx["ev"]:
        t, sid = e["_t"], e["abilityGameID"]
        if e["type"] == "cast" and -PRE_KEEP <= t < -PRE_PULL and sid not in fx["nocast"] and sid not in items:
            extra[sid] = extra.get(sid, 0) + 1
    return extra, unknown


def first_death(fx):
    d = [t for t in fx["deaths"] if t < fx["dur"]]
    return min(d) if d else None


def recount_gap(fx):
    """gaps.py on the fixture: seconds a minute in gaps over 2 s, to the
    first death (the death closes the gap open at it), over time to death."""
    death = first_death(fx)
    # the fight's own events, as the reference reads a top log: nothing
    # from before ENCOUNTER_START (the client's counter opens with the pull)
    life = [dict(e) for e in fx["ev"] if e["_t"] >= 0]
    if death is not None:
        life = [e for e in life if e["_t"] < death]
        life.append({"type": "cast", "abilityGameID": 0, "_t": death})
        stop = death
    else:
        stop = fx["dur"]
        life = [e for e in life if e["_t"] <= stop]
    secs = gaps.log_gaps(life, failed="log")["deadSeconds"]
    return secs, stop


def generator_death(fx):
    """JUDGE 1.10.2 ITEM 14 (J5): the generator's own rule on this fixture
    (gaps.log_gaps until the first death, fed every event of the pull as a
    top player's log would hold them, the res and what follows included).
    (seconds in gaps over 2 s, seconds to the death), or None when there is
    no death or it comes inside the client's 30 s minimum."""
    death = first_death(fx)
    if death is None or death < gaps.GAP_MIN_ALIVE:
        return None
    life = [dict(e) for e in fx["ev"] if e["_t"] >= 0]
    return gaps.log_gaps(life, failed="log", until=death)["deadSeconds"], death


def expected_guard(fx, facts):
    """The first guard that fails, in GapReference's order, decided here
    from the fixture and the reference's own fields; None = range shown.
    norow:* means no gap row at all (the spec is not listed, the pull is
    under 30 s to its death or end, or its difficulty has no name)."""
    if facts.get("hasrange") != "yes" and facts.get("mode") not in ("hero", "thin"):
        return "norow"                 # no range in the reference, and no thin hero bucket
    if facts.get("blended") == "yes":
        return "norow"
    if facts.get("listed") != "yes":
        return "unlisted"
    death = first_death(fx)
    stop = death if death is not None else fx["dur"]
    if stop / 60.0 < 0.5:
        return "norow"
    if fx["diff"] not in (14, 15, 16, 17):
        return "norow"                 # the stub's GetDifficultyInfo has no name for it
    refdiff = (facts.get("refdiff") or "").lower()
    if DIFF_ID.get(refdiff) != fx["diff"]:
        return "difficulty"
    if not fx["kill"]:
        return "outcome"
    n = facts.get("n")
    if facts.get("hasrange") != "yes" or n in (None, "nil") or float(n) < 10:
        return "few"
    v = facts.get("version")
    if v in (None, "nil") or float(v) < gaps.GAP_REF_VERSION:
        return "version"
    return None


# ---------------------------------------------------------- rule 3
# House rule 3, read row by row: every drawn MEASUREMENT sits on a row
# (or under its table's column-header row, or its section header) that
# names its unit, and either what it is compared with or why it is not
# ("I don't know", "not compared", "Too few logs"), or the player's own
# history it is counted over ("in 3 pulls").
#
# Not measurements, so not held to it (each is listed in the report's
# INFO counts, never silently): clock positions and pull lengths that
# identify a pull or an axis tick (m:ss alone, "Pull 3"); dates; the
# Settings tab's provenance rows (versions, checksum, build, population
# counts, slash-command arguments); a talent's rank on its node ("1/2");
# list ordinals ("01"); a count of the rows listed under a group header
# or pill ("BELOW THEIR RANGE · 3", "Execution · 1 to review"); and the
# reference's own sample size ("20 cast logs", "vs 25 Archon players").
UNIT = re.compile(r"(a minute|per minute|/ ?min|this pull|\buses?\b|\bcasts?\b|\blogs?\b|players|pulls?\b|"
                  r"deaths?\b|seconds|\d+(\.\d+)?s\b|\d+ s\b|\d+:\d\d|talents?\b|points?\b|samples?\b|%|times?\b|"
                  r"\bx\b|\d+x\b|kills?\b|runs?\b|abilities|stacks?\b|targets?\b|patterns?\b|causes?\b)", re.I)
# "top tanks" (Dec 28): a tank's uptime row, "up 85% of the time · top tanks
# typically 93%", compares as a cast row does; no data judged uptime until
# today's (it needs each button's active time)
COMPARE = re.compile(r"(top players|top tanks|reference|\btheirs?\b|\bvs\b|range|median|i don't know|not compared|"
                     r"too few|take (it|each)|agree|most top|of (the )?\d+ (top|reference|players)|"
                     r"\bin \d+ (?:(?:Mythic|Heroic|Normal|Raid Finder) )?pulls?\b|of your|your \d+ pulls|cast logs|\bbelow\b|\babove\b|\bwithin\b|in line|"
                     r"comparable|they |their |fills in|none of the \d+ do\b|"
                     # the Deep dive cleanup: the gap rule's own threshold ("more than 3 s")
                     r"\bmore than \d+(?:\.\d+)? s\b)", re.I)
REASON = re.compile(r"(i don't know|not compared|too few)", re.I)
# Judge 1.10.2 item 3: the muted line under the S2 pair ("Your own pull
# only: top players' logs give no figure for these.") says why the two rows
# above it have no comparison; it sits two rows under the first of them.
# UPDATED task 10c: rows step 28 px now (ROW in UI.lua), so two rows are
# 56 px, not 48; still the row straight after the pair, and no further
PAIR_NOTE = re.compile(r"top players' logs give no figure for these", re.I)
ROW_STEP = 28
PAIR_NOTE_PX = 2 * ROW_STEP
NUM = re.compile(r"(?<![A-Za-z\d.])\d+(?:[.,]\d+)?(?![\d])")


def _measures(text):
    """The numbers in a row that are measurements (see the note above)."""
    t = re.sub(r"\b20\d\d-\d\d-\d\d( \d\d:\d\d)?", " ", text)            # dates
    t = re.sub(r"\b\d+:\d\d(\s*\(\d+:\d\d to \d+:\d\d\))?", " ", t) if re.fullmatch(
        r"[\s|·\d:]*(died [\d:]+)?\s*", t) else t                        # an axis or a bare clock ("died 1:45", A7)
    # task 12d: the cooldown timeline's line and axis ("Died 3:08 | 0:00 |
    # 1:00", "Kill 4:00 | ..."), the same chart labels as above
    # follow-up 3 (Dec 26): the top lane's words are "Top players' defensives"
    t = re.sub(r"\b\d+:\d\d", " ", t) if re.fullmatch(
        r"\s*(Died|Kill|Ended) \d+:\d\d[\s|·\d:]*(\|\s*Top players' defensives[\s|·\d:]*)?", t) else t
    t = re.sub(r"^\s*\d\d\s{2,}", " ", t)                                 # list ordinal "01   "
    t = re.sub(r"\bPull \d+\b", " ", t)
    # talent rank ("1/2"): a rank's denominator is at most 4; "23/25" is a count
    # of top players and is read under its legend (14.11)
    t = re.sub(r"\b\d/[1-4]\b", " ", t) if re.fullmatch(r".*\|\s*\d/[1-4]\s*", t) else t
    t = re.sub(r"[A-Z][A-Z' ]+\s*·\s*\d+\s*$", " ", t)                   # GROUP HEADER · N
    t = re.sub(r"^[A-Z][a-z' ,]+\s*·\s*\d+(\s*\|.*)?$", " ", t)          # 1.10.3: "What you cast · 18", a fold's title
    t = re.sub(r"·\s*\d+ to review|nothing to review|\d+ sequence patterns? on the tab", " ", t)
    t = re.sub(r"\ball \d+ comparable abilities", " ", t)
    t = re.sub(r"\bvs \d+ [A-Z][\w'-]* players|\b\d+ with cast logs?|\bfrom \d+ cast logs?|\b\d+ cast logs?\b"
               r"|\b\d+ top player(?:'s|s') cast logs?\b", " ", t)                    # item 12's basis line
    t = re.sub(r"\b\d+ [\w -]+ on the tab", " ", t)                      # a count of what the tab lists
    t = re.sub(r"Spell \d+", " ", t)                                     # an unnamed spell's id
    # the Deep dive cleanup: the tree legend's population, as the drawing
    # words it ("Number: how many of 25 take it"), like "vs 25 X players"
    t = re.sub(r"\bhow many of (?:the )?\d+ (?:top players )?take it", " ", t)
    t = re.sub(r"\u00b7 id \d+\b", " ", t)                                  # a row label telling two ids apart (NS.RowLabel)
    t = re.sub(r"^Survival\s*·\s*\d+ deaths?$", " ", t)                    # the Survival pill's count
    t = re.sub(r"^Your last 10 s:.*", " ", t)                              # ruling 003's own line: casts, x repeats
    # 1.10.4, ruling 14.12a: the same line in its new words (casts in the last
    # 10 seconds, "twice", "{n} times"; or nothing cast; or the hidden count)
    t = re.sub(r"^(What you cast in your last 10 seconds, oldest first:.*|You cast nothing in your last 10 seconds\."
               r"|The game hid \d+ casts? in these 10 seconds\.)", " ", t)
    # TONIGHT: the pull's own length (item 1); 1.10.4 names it the boss's
    # and dates it when it isn't today ("Last pull on this boss \u00b7 Nov 24")
    t = re.sub(r"^Last pull( on this boss( \s*\u00b7\s+[A-Z][a-z]{2} \d{1,2})?)? \| \d+:\d\d\s*$", " ", t)
    t = re.sub(r"^\s*Counted (until you died at|over the whole pull,) \d+:\d\d\s*$", " ", t)  # 1.10.3 section 2: the window's own length
    # 1.10.4, ruling 14.21: WHEN YOU CAST IT gives clock positions in the pull
    # (the longest stretch and where it sat), word for word as ruled
    t = re.sub(r"\bLongest (?:gap|without it:) \d+:\d\d \(\d+:\d\d to \d+:\d\d\)\.", " ", t)
    return NUM.findall(t)


# The player's own history, counted over their own pulls: Survival
# ("not compared", UI_PRINCIPLES) and the Overview's RECENT PULLS table.
# Accepted with a unit (pulls, deaths, a time in the pull, times, patterns);
# the report counts them, because the tab itself never prints "not compared".
OWN = re.compile(r"\b(pulls?|deaths?|death at|times|\d+x|patterns?|into a|session|killed you twice or more)\b", re.I)
# 1.10.4, rulings 14.12c and 14.13b: the recurring-causes tile ("CAUSES THAT
# KILLED YOU TWICE OR MORE") counts causes over the player's own pulls, and
# Overview's session row ("On average 2:12 between pulls") the player's own
# session: both are own history, word for word as ruled
OWN_1104 = re.compile(r"^(\d+ \| CAUSES? THAT KILLED YOU TWICE OR MORE|On average \d+:\d\d between pulls)$")


def _own_history(tab, sec, ctx):
    # 1.10.3: TONIGHT counts the player's own session; ruling 009 section 8
    # row 13 approves "In combat for 70% of tonight's session" as written
    if sec.startswith("TONIGHT"):
        # only the session rows: "Last pull | 5:03 | 369 casts" still fails (1.10.2 item 1)
        return re.search(r"\bsession\b", ctx, re.I) is not None
    # the Deep dive cleanup: Coach Summary's two sections are the player's
    # own pulls (they replace RECENT PULLS and TONIGHT): own history
    if tab == "OVERVIEW" and sec in (DD_Q["further"], DD_Q["pulls"]):
        return True
    return (tab == "SURVIVAL" or sec.startswith("RECENT PULLS")) and OWN.search(ctx) is not None


# A legend row that names the "%" (judge 1.10.2 item 5: "% = share of the
# 25 top players who take it") speaks for the percentage labels of its own
# section (the talent tree) and no other.
LEGEND = re.compile(r"%\s*=\s*(.*)$")
ONLY_PCT = re.compile(r"^[^\d]*(\d+(\.\d+)?%[^\d]*)+$")
# 1.10.4, ruling 14.11: the tree and the hero column read "23/25", and the
# legend says what they count. 10d (owner's screenshots) put it in plain
# words: "Numbers: how many of the 25 top players take it"
# the Deep dive cleanup: the drawing's own words, "Number: how many of 25 take it"
LEGEND_KN = re.compile(r"\bNumbers?:\s*(how many of (?:the )?\d+ (?:top players )?take it.*)$")
ONLY_KN = re.compile(r"^[^\d]*(\d+/\d+[^\d]*)+$")


def rule3(rows):
    """rows: [(tab, kind, y, section, texts, cells)] as specsim.lua drew them."""
    fails, exempt, own = [], 0, 0
    head = {}
    legend = {}
    for tab, _kind, _y, sec, texts, _cells in rows:
        m = LEGEND.search(" ".join(texts))
        if m and sec != "-":
            legend[(tab, sec)] = "% = " + m.group(1)
        m = LEGEND_KN.search(" ".join(texts))
        if m and sec != "-":
            legend[(tab, sec, "kn")] = "x/N = " + m.group(1)
    # 1.10.3: on a pull that is not compared, Execution heads its own rows
    # with one line ("Your own figures. Not compared on this pull."): the
    # reason for every row of that section, as the S2 note is for its pair
    sec_reason = {(r[0], r[3]) for r in rows if re.search(r"not compared on this pull", " ".join(r[4]), re.I)}
    # the Deep dive cleanup: a section whose chip says "Not compared yet"
    # (the brief: "Do you stop casting?" until the gap check exists)
    sec_reason |= {(r[0], r[3]) for r in rows if r[1] == "header" and "Not compared yet" in r[4]}
    # the Deep dive cleanup: a Deep dive section's header is its question and
    # its caption lines (a line with no measurement: "Casts a minute; a
    # cooldown reads in uses this pull."), plus the bars' legend, the key to
    # what the bars compare ("where 8 in 10 top players fall")
    # and its answer, the one line under the title that the proof below it
    # stands for (the brief: "Under the title comes one line: the answer")
    dd_head = {}
    first = {}
    for tab, kind, _y, sec, texts, _cells in rows:
        if kind == "dd" and sec != "-" and ((tab, sec) not in first or _y < first[(tab, sec)][0]):
            first[(tab, sec)] = (_y, " | ".join(texts))
    for k, (_y, t) in first.items():
        dd_head[k] = " " + t
    for tab, kind, _y, sec, texts, _cells in rows:
        t = " | ".join(texts)
        if kind == "dd" and not _measures(t):
            dd_head[(tab, sec)] = dd_head.get((tab, sec), "") + " " + t
        elif t.startswith("shaded band = where 8 in 10 top players fall"):
            dd_head[(tab, sec)] = dd_head.get((tab, sec), "") + " top players"
    for tab, kind, y, sec, texts, cells in rows:
        text = " | ".join(texts)
        if kind == "header":
            continue
        if sec == "COACH CARD":
            # task 10c: the coach's own card, title and proof as SPEC-2.0's
            # rung table words them (coach_report checks each rung's proof);
            # overview.L11 checks it word for word against NS.Coach()
            exempt += bool(NUM.search(text))
            continue
        if tab == "SETTINGS":
            exempt += bool(NUM.search(text))
            continue
        if kind == "cells" and not NUM.search(text):
            head[(tab, sec)] = text
            continue
        if not _measures(text):
            exempt += bool(NUM.search(text))
            continue
        # the row's own muted note directly under it ("I don't know how
        # this compares: ...") is part of the row
        note = " ".join(" | ".join(r[4]) for r in rows if r[0] == tab and r[2] > y and (
            (r[2] - y <= 40 and REASON.search(" ".join(r[4])))
            or (r[2] - y <= PAIR_NOTE_PX and r[3] == sec and PAIR_NOTE.search(" ".join(r[4])))))
        if PAIR_NOTE.search(note) or (tab, sec) in sec_reason:
            note += " not compared"
        ctx = " ".join((text, head.get((tab, sec), "") if kind == "cells" else "", sec, note, dd_head.get((tab, sec), ""),
                        legend.get((tab, sec), "") if ONLY_PCT.match(text) else "",
                        legend.get((tab, sec, "kn"), "") if ONLY_KN.match(text) else ""))
        if OWN_1104.match(text.strip()) and tab in ("SURVIVAL", "OVERVIEW"):
            own += 1
            continue
        unit, comp = UNIT.search(ctx), COMPARE.search(ctx)
        if unit and not comp and _own_history(tab, sec, ctx):
            own += 1
            continue
        if not (unit and comp):
            fails.append("%s: %s [%s]" % (tab, text[:110], "no unit" if not unit else "no comparison"))
    return fails, exempt + own * 0, own


# ------------------------------------------------------------ running
def workspace(addon):
    work = tempfile.mkdtemp(prefix="specsim_")
    shutil.copytree(addon, os.path.join(work, "Hindsight"))
    for f in os.listdir(TESTS):
        if f.endswith(".lua"):
            shutil.copy(os.path.join(TESTS, f), work)
    return work


def lua_cmd():
    lua, ver = find_lua(prefer="5.1", extra_dirs=[HERE])
    if not lua:
        raise SystemExit("no Lua interpreter found")
    if ver == "5.1":
        return [lua]
    from release_gate import LUA51_SHIM
    return [lua, "-e", LUA51_SHIM]


def lua54_cmd():
    """A Lua 5.4 with the gate's 5.1 shim, or None when there is none.
    Lua 5.4 seeds its tables differently on every run, so two runs under
    it show any order the addon leaves to table iteration (1.10.3 T7)."""
    from luafind import CANDIDATES, _version_of
    for name in CANDIDATES:
        for path in (shutil.which(name), os.path.join(HERE, name), os.path.join(HERE, name + ".exe")):
            if path and os.path.exists(path) and _version_of(path) == "5.4":
                from release_gate import LUA51_SHIM
                return [path, "-e", LUA51_SHIM]
    return None


# Lines specsim.lua prints from its own walk of a table. They are sorted
# there; a difference in them between two runs is this tool's fault, and
# any other difference is the addon's.
OWN_WALKS = ("D refcpm ", "D refp50 ", "D count ", "D filtered ")


def _no_height(line):
    return re.sub(r"^(W \S+ \S+) -?\d+ ", r"\1 ", line)


def run_difference(a, b):
    """None when two runs of one fixture printed the same; else
    ("order", line) when they printed the same lines in another order (a
    tie broken by table iteration), or ("content", line) when a line of
    one is in neither order of the other. `line` is the first that differs."""
    if a == b:
        return None
    la, lb = a.splitlines(), b.splitlines()
    first = next((x if x != y else None for x, y in zip(la, lb) if x != y), None)
    if sorted(_no_height(x) for x in la) == sorted(_no_height(x) for x in lb):
        return "order", first or ""
    sa, sb = set(_no_height(x) for x in la), set(_no_height(x) for x in lb)
    only = next((x for x in lb if _no_height(x) not in sa), None) or next(
        (x for x in la if _no_height(x) not in sb), None)
    return "content", only or first or ""


def run_one(cmd, work, fpath, fdir, mode="full"):
    env = dict(os.environ, TZ="UTC")
    r = subprocess.run(cmd + ["specsim.lua", fpath, fdir, "succ_stop", mode], cwd=work, capture_output=True,
                       text=True, encoding="utf-8", errors="replace", timeout=300, env=env)
    return r.stdout + (("\nSTDERR " + r.stderr.strip().replace("\n", " / ")) if r.stderr.strip() else "")


def replay_parity(cmd, work, fixtures):
    """replay_gaps.lua (the X0 replay) on every fixture's t >= 0 events, one file."""
    ev = os.path.join(work, "parity_events.txt")
    with open(ev, "w", encoding="utf-8") as out:
        for fx in fixtures:
            out.write("= %s|%d|%.2f\n" % (fx["id"], fx["enc"], fx["dur"]))
            for e in sorted(fx["ev"], key=lambda e: (e["_t"], e["type"] != "begincast")):
                out.write("%.3f %s %d\n" % (e["_t"], e["type"], e["abilityGameID"]))
    r = subprocess.run(cmd + ["replay_gaps.lua", ev, "succ_stop"], cwd=work, capture_output=True,
                       text=True, timeout=600, env=dict(os.environ, TZ="UTC"))
    got = {}
    for line in r.stdout.splitlines():
        if line.startswith("REPLAY "):
            name, n, secs = line[7:].rsplit("|", 2)
            got[name] = (int(n), float(secs))
    return got


def parse_g(out, prefix="G"):
    """1.10.3: the shared widgets each tab drew (specsim.lua's G lines; GO
    for the pass with every fold open)."""
    g = {}
    pre = prefix + " "
    for line in out.splitlines():
        if not line.startswith(pre):
            continue
        head, _, rest = line[len(pre):].partition(" || ")
        parts = rest.split(" || ") if rest else []
        f = head.split()
        if len(f) < 2:
            continue
        tab, kind = f[0], f[1]
        t = g.setdefault(tab, {"lead": [], "bar": [], "fold": [], "legends": 0, "colour": [], "nslead": [],
                               "landed": None})
        if kind == "lead":
            t["lead"].append({"y": int(f[2]), "h": int(f[3]), "template": f[4], "label": f[5],
                              "sentence": parts[0] if parts else "", "basis": parts[1] if len(parts) > 1 else ""})
        elif kind == "bar":
            t["bar"].append({"you": f[2], "lo": f[3], "typical": f[4], "hi": f[5], "outside": f[6] == "1",
                             "mark": f[7], "inlead": f[8] == "1"})
        elif kind == "fold":
            t["fold"].append({"key": f[2], "count": None if f[3] == "nil" else int(float(f[3])), "open": f[4] == "1",
                              "y": int(f[5]), "title": parts[0] if parts else "", "detail": parts[1] if len(parts) > 1 else ""})
        elif kind == "legends":
            t["legends"] = int(f[2])
        elif kind == "xrow":
            # 1.10.4 L14: a rate row as drawn (height, id, the row's own
            # group label, bar drawn, anything gold) || its label
            t.setdefault("xrow", []).append({"y": int(f[2]), "id": f[3], "own": f[4], "bar": f[5] == "1",
                                             "gold": f[6] == "1", "label": parts[0] if parts else ""})
        elif kind == "colour":
            t["colour"].append({"hex": f[2], "kind": f[3], "ctx": f[4], "text": parts[0] if parts else "",
                                "row": parts[1] if len(parts) > 1 else ""})
        elif kind == "nslead":
            t["nslead"].append({"area": f[2], "template": f[3], "text": parts[0] if parts else ""})
        elif kind == "coachcard":
            # task 10c: the coach card Deep dive's Overview opens with
            t.setdefault("coachcard", []).append({"y": int(f[2]), "h": int(f[3]), "labelhex": f[4], "button": f[5] == "1",
                                                  "label": parts[0] if parts else "", "title": parts[1] if len(parts) > 1 else "",
                                                  "proof": parts[2] if len(parts) > 2 else "", "link": parts[3] if len(parts) > 3 else ""})
        elif kind == "coachhead":
            t["coachhead"] = {"rung": f[2], "tab": f[3], "fixed": f[4] == "1", "compared": f[5] == "1",
                              "title": parts[0] if parts else "", "proof": parts[1] if len(parts) > 1 else ""}
        elif kind == "landed":
            t["landed"] = f[2] == "yes"
        elif kind == "execsummary":
            t["execsummary"] = f[2] == "yes"
        elif kind == "sumtext":
            t["sumtext"] = parts[0] if parts else ""
            t["sumbasis"] = parts[1] if len(parts) > 1 else ""
        elif kind == "opener":
            t.setdefault("opener", []).append((int(f[2]), parts[0] if parts else ""))
        elif kind == "probe":
            t.setdefault("probe", {})[f[2]] = f[3] == "yes"
        # the Deep dive cleanup (owner's brief, Dec 26): each page's sections
        # (number, height, answer's height || question || answer || chip),
        # Stay Alive's top line, the not-compared lead, the role, NS.Areas
        elif kind == "ddsec":
            t.setdefault("ddsec", []).append({"n": int(f[2]), "y": int(f[3]), "answerY": int(f[4]),
                                              "question": parts[0] if parts else "",
                                              "answer": parts[1] if len(parts) > 1 else "",
                                              "chip": parts[2] if len(parts) > 2 else ""})
        elif kind == "ddtop":
            t["ddtop"] = parts[0] if parts else ""
        elif kind == "ddlead":
            t["ddlead"] = {"template": f[2], "text": parts[0] if parts else "", "basis": parts[1] if len(parts) > 1 else ""}
        elif kind == "role":
            t["role"] = f[2]
        elif kind == "focuschip":
            t["focuschip"] = parts[0] if parts else ""
        elif kind == "card2":
            # Focus's card 2 (owner, Dec 27): head, tone, chip, rows in all,
            # rows shown, sentence
            p6 = (parts + [""] * 6)[:6]
            t["card2"] = {"head": p6[0], "tone": p6[1], "chip": p6[2], "all": int(p6[3] or 0),
                          "shown": int(p6[4] or 0), "why": p6[5], "rows": []}
        elif kind == "card2row":
            p7 = (parts + [""] * 7)[:7]
            t.setdefault("card2", {"rows": []})["rows"].append(
                {"n": int(p7[0] or 0), "id": p7[1], "name": p7[2], "cat": p7[3], "cd": p7[4], "from": p7[5],
                 "status": p7[6]})
        elif kind == "ncleft":
            t.setdefault("ncleft", []).append((parts[0] if parts else "", parts[1] if len(parts) > 1 else ""))
    return g


def parse(out):
    res, data, rows, texts = [], [], [], []
    for line in out.splitlines():
        if line.startswith("R "):
            f = line[2:].split(" ", 2)
            res.append((f[0], f[1], f[2] if len(f) > 2 else ""))
        elif line.startswith("D "):
            data.append(line[2:].split(" "))
        elif line.startswith("W "):
            head, _, rest = line[2:].partition(" || ")
            texts_s, _, cells_s = rest.partition(" || ")
            h = head.split(" ", 3)
            rows.append((h[0], h[1], int(h[2]), h[3] if len(h) > 3 else "-",
                         texts_s.split(" | "), [c for c in cells_s.split(" | ") if c]))
        elif line.startswith("T "):
            texts.append(line[2:])
        elif line.startswith("STDERR"):
            res.append(("all.no_lua_error", "FAIL", line[:200]))
    return res, data, rows, texts


def checks_for(fx, out, items, parity):
    res, data, rows, _texts = parse(out)
    _texts = [t.split(" ", 1)[1] if " " in t else t for t in _texts]
    D = {}
    for d in data:
        D.setdefault(d[0], []).append(d[1:])
    # rates: the independent recount
    if "mins" in D:
        death = first_death(fx)
        until = death if death is not None else fx["dur"] + 1e-6
        mins = (death if death is not None else fx["dur"]) / 60.0
        mine, amb = recount_counts(fx, items, until)
        # owner, Dec 23: a compared row counts the set-aside and before-pull
        # presses too, unless their count can't be known
        extra, unknown_ids = recount_set_aside(fx, items)
        for r in D.get("rate", []):
            sid = int(r[0])
            if r[4] == "ref" and sid in extra and sid not in unknown_ids:
                mine[sid] = mine.get(sid, 0) + extra[sid]
        p50 = {int(k): float(v) for k, v in D.get("refp50", [])}
        cpm = {int(k): float(v) for k, v in D.get("refcpm", [])}
        bad_m, bad_t, n = [], [], 0
        for r in D.get("rate", []):
            sid, got_m, got_t, ref = int(r[0]), float(r[1]), float(r[2]), r[4]
            n += 1
            want = mine.get(sid, 0) / mins
            if abs(want - got_m) > RATE_TOL + amb / mins:
                bad_m.append("%d %s: drawn %.2f/min, recount %.2f (%d casts over %.2f min)" % (
                    sid, fx["names"].get(sid, ""), got_m, want, mine.get(sid, 0), mins))
            if ref == "ref":
                wt = p50.get(sid, cpm.get(sid))
                if wt is None or abs(wt - got_t) > 0.005:
                    bad_t.append("%d: theirs %.3f, bucket p50 %s" % (sid, got_t, wt))
        counted = {int(c[0]): int(c[1]) for c in D.get("count", [])}
        for sid, k in mine.items():
            if k / mins >= 1 and counted.get(sid, 0) != k and not any(int(r[0]) == sid for r in D.get("rate", [])):
                bad_m.append("%d %s: recorder counted %d, recount %d (no rate row)" % (
                    sid, fx["names"].get(sid, ""), counted.get(sid, 0), k))
        res.append(("execution.recount_mine", "FAIL" if bad_m else "PASS",
                    bad_m[0] + (" (+%d more)" % (len(bad_m) - 1) if len(bad_m) > 1 else "") if bad_m
                    else "%d rows within %.2f a minute" % (n, RATE_TOL)))
        res.append(("execution.theirs_bucket_p50", "FAIL" if bad_t else "PASS",
                    bad_t[0] if bad_t else "every compared row"))
        b = D.get("bucket", [[None]])[0]
        if b and b[0] == "split":
            ok = b[1] == b[2]
            res.append(("execution.bucket_is_fixture_tree", "PASS" if ok else "FAIL",
                        "bucket's top build reads tree %s; fixture %s (%s)" % (b[1], b[2], b[4])))
        else:
            res.append(("execution.bucket_is_fixture_tree", "INFO",
                        "no hero split for this spec here (%s)" % (b[3] if b and len(b) > 3 else "-")))
        gdl = D.get("gapdist", [None])[0]
        if gdl and gdl[3] != "-":
            seam = bool(fx.get("extra", {}).get("bucketn"))
            ok = (gdl[1].split("/")[:3] == gdl[3].split("/")[:3]) if seam else gdl[1] == gdl[3]
            res.append(("execution.x1_bucket_range", "PASS" if ok else "FAIL",
                        "view %s, bucket %s, spec-wide %s (AE1)" % (gdl[1], gdl[3], gdl[5])))
        # X1
        gs = D.get("gapsecs", [[None]])[0]
        if gs and gs[0]:
            secs, stop = recount_gap(fx)
            want = secs / (stop / 60.0)
            got = float(gs[0]) / (float(gs[1]) / 60.0)
            res.append(("execution.x1_figure", "PASS" if abs(want - got) <= GAP_TOL else "FAIL",
                        "client %.2f s/min, gaps.py %.2f s/min (%s)" % (
                            got, want, "until the death" if first_death(fx) is not None else "whole pull")))
        gd = generator_death(fx) if fx.get("set") == "A" else None
        if gd and gs and gs[0]:
            want = gd[0] / (gd[1] / 60.0)
            got = float(gs[0]) / (float(gs[1]) / 60.0)
            res.append(("execution.x1_generator_death", "PASS" if abs(want - got) <= GAP_TOL else "FAIL",
                        "client %.2f s/min, generator (gaps.log_gaps until=%.1f) %.2f s/min" % (got, gd[1], want)))
        facts = {}
        g = D.get("guard", [[]])[0]
        for i in range(0, len(g) - 1, 2):
            facts[g[i]] = g[i + 1]
        facts["mode"] = (D.get("hero", [["-"]])[0] or ["-"])[0]
        want_g = expected_guard(fx, facts)
        gr = D.get("gapref", [["none"]])[0]
        drawn = D.get("gaprow", [["0", "norange"]])[0]
        if gr[0] == "none":
            why = " ".join(gr[1:])
            got_g = "unlisted" if "not checked" in why else "norow"
        else:
            why = ""
            got_g = None if gr[2] == "range" else gr[2]
        ok = want_g == got_g
        range_ok = (drawn[1] == "range") == (want_g is None)
        res.append(("execution.x1_guards", "PASS" if ok and range_ok else "FAIL",
                    "expected %s, addon %s%s, range drawn %s" % (want_g or "range shown", got_g or "range shown",
                                                             (" (%s)" % why) if why else "", drawn[1])))
    # Survival
    mm = [float(x[0]) for x in D.get("mmdeath", [])]
    want = sorted(fx["deaths"])
    ok = len(mm) == len(want) and all(abs(a - b) <= DEATH_TOL for a, b in zip(sorted(mm), want))
    res.append(("survival.deaths", "PASS" if ok else "FAIL",
                "fixture %s, listed %s" % ([round(x, 1) for x in want], [round(x, 1) for x in sorted(mm)])))
    if want:
        l10 = D.get("last10", [None])[0]
        if l10 and l10[0] == "none" and len(l10) > 1 and l10[1] == "nocounted":
            # the Deep dive cleanup: Stay Alive's section 2 is the last death
            # that COUNTED; when the last pull has none, that death is an
            # earlier pull's and no last 10 s is drawn (the cast data is the
            # last pull's)
            res.append(("survival.last10", "PASS", "the last pull has no death that counted: no last 10 s drawn"))
        elif not l10 or l10[0] == "none":
            res.append(("survival.last10", "FAIL", "no 'Your last 10 s' for the newest death (%s)" % (l10[1] if l10 else "-")))
        else:
            at = float(l10[0])
            got = sorted((int(x.split("@")[0]), round(float(x.split("@")[1]), 1)) for x in l10[1].split(",") if x) if len(l10) > 1 else []
            presses, used, _amb = recount_presses(fx, items, at + 0.1)   # castAt keeps floor(t, 0.1)
            exp = []
            for t, sid in presses + used:
                tt = math.floor(t * 10 + 1e-9) / 10      # the recorder keeps 0.1 s (castAt, itemAt)
                if t >= 0 and at - LAST_WINDOW <= tt <= at:
                    exp.append((sid, round(tt, 1)))
            exp.sort()
            drawn = D.get("last10drawn", [["no"]])[0][0] == "yes"
            amb_set = {(sid, round(math.floor(t * 10 + 1e-9) / 10, 1)) for t, sid in recount_presses.ambiguous}
            exp = [x for x in exp if x not in amb_set]
            got = [x for x in got if x not in amb_set]
            # per ability, in time order: two casts in the same tenth can swap
            # places under the stub's float clock (98.3 floored to 98.2)
            def by_id(xs):
                d = {}
                for sid, t in xs:
                    d.setdefault(sid, []).append(t)
                return {k: sorted(v) for k, v in d.items()}
            be, bg = by_id(exp), by_id(got)
            ok = len(exp) == len(got) and set(be) == set(bg) and all(
                len(be[k]) == len(bg[k]) and all(abs(a - b) <= 0.1 + 1e-6 for a, b in zip(be[k], bg[k])) for k in be)
            res.append(("survival.last10", "PASS" if ok and drawn else "FAIL",
                        "window %.1f-%.1f s: fixture %d casts, addon %d%s" % (
                            at - LAST_WINDOW, at, len(exp), len(got), "" if drawn else ", not drawn")))
    # set C: each perturbation's own expected output
    for x in (fx.get("extra", {}).get("expect") or []):
        res.append(expect_check(fx, x, D, _texts, out))
    # 1.10.3: ruling 9.1 L1 to L11
    res.extend(lead_checks(fx, out, D, rows, items, baseline_for(D)))
    # rule 3
    f3, _ex, _own = rule3(rows)
    G0 = parse_g(out)
    landed = {t: bool(G0.get(t, {}).get("landed")) for t in G0}
    f3now = [f for f in f3 if landed.get(f.split(":")[0], True)]
    st3 = "PASS" if not f3 else ("FAIL" if f3now else "AWAIT")
    shown = f3now or f3
    res.append(("all.rule3_rows", st3,
                (shown[0] + (" (+%d more rows)" % (len(shown) - 1) if len(shown) > 1 else "")
                 + ("" if f3now else " (awaiting B: the tab has not landed)")) if f3 else "every numbered row"))
    return res, f3


# ===================================================================
# 1.10.3, RULING 009 SECTION 9.1: L1 to L11 (and L12's expectations).
# The templates below are THIS TEST'S OWN COPY of section 1.3, word for
# word; nothing is read from the addon. A check on a tab whose own file
# does not yet call B's T.LeadCard is "awaiting A/B" (AWAIT), never PASS:
# the release line counts it as not passed.
# ===================================================================
MID = "·"
_N = r"\d+(?:\.\d+)?"
_T = r"\d+:\d\d"
DIFF_NAMES = {14: "Normal", 15: "Heroic", 16: "Mythic", 17: "Raid Finder"}
_SCOPE = r"(?:(?P<D>Mythic|Heroic|Normal|Raid Finder) pulls? on this boss|pulls? on this boss, all difficulties)"


def difficulty_name(did):
    """{D} for a raid difficulty id (ruling 13 D3), None when unnamed."""
    return DIFF_NAMES.get(did)


LEAD_TEMPLATES = {
    "EXECUTION": [
        ("E1", r"(?P<X>.+): you cast it (?P<a>%s) times a minute\. 8 in 10 top players cast it (?P<lo>%s) to (?P<hi>%s) times\." % (_N, _N, _N)),
        ("E2", r"(?P<X>.+): you didn't cast it\. 8 in 10 top players cast it (?P<lo>%s) to (?P<hi>%s) times a minute\." % (_N, _N)),
        ("E3", r"(?P<X>.+): (?:you used it (?P<n>\d+) times|you used it (?P<once>once)|you (?P<zero>didn't use it)) in the (?P<t>%s)"
               r" counted\. Over that long, 8 in 10 top players use it (?P<lo>%s) to (?P<hi>%s) times\." % (_T, _N, _N)),
        # after task 10c: a key says "this run" (U); a boss pull says "this
        # pull", checked in L2 against the fixture
        ("E4", r"Nothing is outside top players' range on this (?P<U>pull|run)\. All (?P<n>\d+) compared abilities are inside it\."),
        # [R3 1.10.3, ruling 12.2(a)] E5 gives no reason; E10/E11 say "I don't know"
        ("E5", r"(?P<b>\d+) below top players' range, (?P<c>\d+) above\. I'm not singling one out on this (?P<U>pull|run)\."),
        ("E10", r"I don't know which of these to single out: this pull was (?P<D>\w+), and top players' figures come"
                r" from (?P<R>\w+) kills\. (?P<b>\d+) below their range, (?P<c>\d+) above\."),
        ("E11", r"I don't know which of these to single out: this pull's difficulty wasn't saved, and top players'"
                r" figures come from (?P<R>\w+) kills\. (?P<b>\d+) below their range, (?P<c>\d+) above\."),
        # CHANGED task 10c (owner, Dec 20, 2026): E6, E7, E8 and E12 are the
        # title "Casting isn't compared on this pull" with the reason, word
        # for word, as the card's basis. lead_text() reads them as one line,
        # title. basis, so each is matched whole as before
        ("E6", r"Casting isn't compared on this (?P<U>pull|run)\. You were alive for (?P<t>%s), and top players'"
               r" figures come from whole kills\." % _T),
        ("E7", r"Casting isn't compared on this (?P<U>pull|run)\. It lasted (?P<t>%s), and top players' figures"
               r" come from whole kills\." % _T),
        ("E8", r"Casting isn't compared on this (?P<U>pull|run)\. (?P<caveat>(?!You were alive for |It lasted |None of its abilities ).+)"),
        ("E9", r"Too few logs to say \((?P<N>\d+)\)\."),
        # 1.10.4, ruling 14.1: nothing in below, above or inside, 10 logs or more
        ("E12", r"Casting isn't compared on this (?P<U>pull|run)\. None of its abilities has a top players' range\."),
    ],
    "BUILD": [
        # 1.10.4, ruling 14.11: B1 says what "most" means
        # 10d (owner's screenshots): plain words, "most" still said as 8 in 10
        ("B1", r"You're missing (?P<n>\d+) talents that at least 8 in 10 top players take\."),
        ("B2", r"(?P<X>.+): (?P<k>\d+) of (?P<N>\d+) top players take it, and you don't\."),
        # B3: the 1.10.2 hero-tree sentences, unchanged (Core.lua:2786 to 2800)
        ("B3", r"None of the top players sampled here run (?P<m>.+); all (?P<n>\d+) run (?P<t>.+)\."),
        ("B3", r"At most (?P<p>\d+)% of top players here run (?P<m>.+): (?P<k>\d+) found, while (?P<t>.+) filled all (?P<n>\d+) places\."),
        ("B3", r"(?P<p>\d+)% of the top (?P<n>\d+) players here run (?P<m>.+); most run (?P<t>.+)\."),
        ("B3", r"(?P<p>\d+)% of top players here run (?P<m>.+) \((?P<k>\d+) of (?P<n>\d+)\); the rest run (?P<t>.+)\."),
        # [R3 1.10.3, ruling 12.2(c)] B4 and B4b in the singular as the addon prints them; B5 states both rules
        ("B4", r"(?P<n>\d+) talents? you take that none of the (?P<N>\d+) top players take\."),
        ("B4b", r"(?P<n>\d+) talents? you take that fewer than half of the (?P<N>\d+) top players take\."),
        ("B5", r"No talent you don't take that 8 in 10 of the (?P<N>\d+) top players take, and none you take that"
               r" fewer than half of them take\."),
        ("B6", r"Too few players to say \((?P<N>\d+)\)\."),
    ],
    "SURVIVAL": [
        # a count of 1 reads in the singular ("1 pull"): the only liberty taken
        # fix2, ruling 13 D3: the selected pull's difficulty {D}, or, when it
        # is unknown, every pull with ", all difficulties" - one or the other
        # 10d: a melee hit names its attacker, "<attacker> melee hits have"
        # screenshot fix 4 (Dec 26): S1 and S2 speak of the deaths that
        # counted, as Focus does ("before the pull was lost")
        ("S1", r"(?P<X>.+ melee hits(?= have)|.+(?= has)) (?:has|have) killed you (?P<k>\d+) times before the pull was"
               r" lost, in (?P<n>\d+) %s\." % _SCOPE),
        ("S2", r"(?P<d>\d+) deaths? in (?P<n>\d+) %s, all after the pull was lost\." % _SCOPE),
        ("S2", r"(?P<d>\d+) deaths? in (?P<n>\d+) %s\. 1 came before the pull was lost\." % _SCOPE),
        ("S2", r"(?P<d>\d+) deaths? in (?P<n>\d+) %s\. (?P<k>\d+) came before the pull was lost, each to a different"
               r" cause\." % _SCOPE),
        # 1.10.4, ruling 14.15 (12.2d): S2 with D3's difficulty (a summary
        # without the counted deaths)
        ("S2", r"(?P<d>\d+) deaths? in (?P<n>\d+) %s\. No cause has killed you more than once\." % _SCOPE),
        ("S3", r"No deaths in (?P<n>\d+) %s\." % _SCOPE),
        ("S4", r"No pull recorded for (?P<boss>.+) yet\."),
    ],
}
BASIS = re.compile(r"Counted (?:until you died at (?P<died>%s)|over the whole pull, (?P<whole>%s)) %s compared with "
                   r"(?P<N>\d+) top players' cast logs on (?P<diff>\w+) kills" % (_T, _T, MID))
# section 1.3: may not appear in any lead
LEAD_BANNED = ("try", "use", "consider", "should", "worth", "because", "so you", "too", "low", "high", "enough",
               "wasted", "missed", "better", "worse", "good", "poor", "usually", "often", "always", "keeps",
               "percentile", "copy the reference build", "worth checking what they buy you",
               "a place for it in your casting may help")
# L10: the longer banned list, on every tab
BANNED_1103 = ("to review", "nothing to review", "in line", "state unknown", "group tool", "pattern resolved",
               "update hindsight", "take each one", "no longer", "usually", "keeps killing",
               "the hit that killed you", "not used")
# 1.10.4, ruling 14.9: one state, one name - "no deaths", never "clean"
RETIRED_1104 = ("clean", "your last 10 s", "recurring pattern", "recurring patterns", "of those deaths",
                "no single cause has killed you 3 times")
RETIRED_RX = (re.compile(r"\w x\d+\b"), re.compile(r"\(\d+(?:\.\d+)? each\)"))   # " x2"; TREND's "(1.00 each)"
BANNED_1104 = {"SURVIVAL": RETIRED_1104, "OVERVIEW": RETIRED_1104,
               # 14.21: the opener card speaks for one log; "{k} of {N} top
               # players open with {X}" is its own counted clause (OPENER_OK)
               "EXECUTION": ("top players' opener",)}
OPENER_CLAIM = re.compile(r"(?<!\d of \d )(?<!\d of \d\d )(?<!\d\d of \d\d )(?<!\d of \d\d\d )top players open with", re.I)
CAST_MORE = re.compile(r"\bCast .+ more\b")
LEAD_TABS = ("OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL")


NOT_COMPARED_TITLE = "Casting isn't compared on this pull"
NOT_COMPARED_TITLES = (NOT_COMPARED_TITLE, "Casting isn't compared on this run")


# THE DEEP DIVE CLEANUP (owner's brief, Dec 26): each page's questions, word
# for word as in the drawings, in order. A tank's Casting adds "Is your
# mitigation up?" as section 2.
DD_Q = {
    "further": "Are you getting further each pull?",
    "pulls": "Every pull, newest first",
    "cooldowns": "Are you pressing your cooldowns at the right time?",
    "mitigation": "Is your mitigation up?",
    "casting": "Are you casting enough of each spell?",
    "gaps": "Do you stop casting?",
    # UPDATED (owner, Dec 27; DDTalents2.html): Talents' section 1
    "right": "Is your build right?",
    "tree": "Your tree against theirs",
    "build": "Want to try a top player's build?",
    "killed": "What killed you before the pull was lost?",
    "lastDeath": "Your last death that counted: could you have lived?",
    "defend": "When do top players defend on this boss?",
}


def dd_questions(tab, role):
    keys = {"OVERVIEW": ("further", "pulls"), "BUILD": ("right", "build"),  # the tree is a fold (owner, Dec 27)
            "SURVIVAL": ("killed", "lastDeath", "defend"),
            "EXECUTION": ("cooldowns", "mitigation", "casting", "gaps") if role == "TANK"
            else ("cooldowns", "casting", "gaps")}[tab]
    return [DD_Q[k] for k in keys]


# the words the brief itself puts in an answer ("You missed Time Spiral at
# 1:47 ..."), allowed in that section's answer only
DD_BRIEF_WORDS = {DD_Q["cooldowns"]: ("missed",)}
# Casting's answer on a compared pull (the brief: "5 spells below top
# players' range. Echo is the biggest gap.")
DD_CAST_ANSWERS = (r"(?P<n>\d+) spells below top players' range\. (?P<X>.+) is the biggest gap\.",
                   r"(?P<n>1) spell below top players' range: (?P<X>.+)\.",
                   r"No spell is below top players' range\.",
                   # the owner's review of cd1916b: every row below is one
                   # Focus doesn't count for the role ("Also below" fold)
                   r"No spell counted for your role is below top players' range\.")
# follow-up 2 to the cleanup (owner, Dec 26): "Focus and Deep dive must
# never disagree". On a pull the tab compares but Focus's casting block
# doesn't (Coach.lua's CastingWait: a difficulty top players' data doesn't
# cover, under 3 minutes alive), Casting's answer is Focus's line, its chip
# "Not compared yet", every row your own figure (ddlead template "focus").
# Only these two lines can arise there; the rest come with a not-compared
# tab, whose lead's own sentence is drawn
FOCUS_WAIT = (r"Casting is compared on (?P<diffs>[A-Za-z ]+?) pulls\.",
              r"Casting is compared after 3 minutes alive\.")


def page_state(G, exs):
    """Whether Casting's page compares: the tab's state (NS.ExecutionSummary),
    except that a page drawing Focus's line (ddlead "focus") is not compared."""
    ddl = G.get("EXECUTION", {}).get("ddlead")
    if ddl and ddl.get("template") == "focus":
        return "notCompared"
    return exs[0]


def lead_text(lead):
    """A lead card's words as its template reads them: the sentence, or for
    the not-compared title (task 10c) the title and its basis, as one line."""
    sen = (lead or {}).get("sentence", "")
    if sen in NOT_COMPARED_TITLES:
        return sen + ". " + (lead or {}).get("basis", "")
    return sen


def match_template(tab, sentence):
    """[(id, groupdict)] of every template of `tab` the sentence matches whole."""
    out = []
    for tid, rx in LEAD_TEMPLATES.get(tab, []):
        m = re.fullmatch(rx, sentence)
        if m:
            out.append((tid, m.groupdict()))
    return out


# 1.10.3 (A's report, item 7): only a template's FREE-TEXT placeholders can
# carry a banned word - the ability, talent or boss as named, E8's caveat,
# B3's tree names. Its fixed words, E3's "you didn't use it" and "use it"
# among them, are the ruling's own (section 1.3) and are not scanned.
FREE_GROUPS = ("X", "caveat", "m", "t", "boss")


def lead_banned(match):
    """Banned words in a matched template's free-text placeholders."""
    _tid, gd = match
    out = []
    for g in FREE_GROUPS:
        out += banned_in(gd.get(g) or "", LEAD_BANNED)
    return out


ROW_LABEL = re.compile(r"(?P<name>.+) \u00b7 id (?P<id>\d+)")


def row_for_label(rows, label):
    """(row, why): the recount's row a lead names "as the row names it"
    (1.3). Rows that share a name are labelled "Name · id N" and found by
    that id and name; a bare name that two rows share is ambiguous."""
    m = ROW_LABEL.fullmatch(label)
    cands = [r for r in rows if "p10" in r]
    if m:
        hit = [r for r in cands if r["id"] == int(m.group("id")) and r["name"] == m.group("name")]
        return (hit[0], "") if hit else (None, "no compared row %s with id %s in the recount" % (m.group("name"), m.group("id")))
    hit = [r for r in cands if r["name"] == label]
    if len(hit) == 1:
        return hit[0], ""
    if not hit:
        return None, "no compared row named %s in the recount" % label
    return None, "%d rows share the name %s: the lead must carry its id label" % (len(hit), label)


def banned_in(text, words):
    low = " " + re.sub(r"[^a-z0-9%' ]+", " ", text.lower()) + " "
    return [w for w in words if (" " + w + " ") in low]


def fmt_rate(v):
    """A rate as the ruling has rows print it (Rotation's NS.FmtRate).
    1.10.4, ruling 14.6: one format per unit, never trimmed. UPDATED (owner,
    Dec 22): one decimal at most, rounded half up ("0.0", "1.8", "0.3")."""
    return "%.1f" % (math.floor(v * 10 + 0.5 + 1e-9) / 10)


def clock(sec):
    sec = int(math.floor(sec + 1e-9))
    return "%d:%02d" % (sec // 60, sec % 60)


def counted_window(fx):
    """Ruling section 3: time to the first death, the pull's length otherwise."""
    d = first_death(fx)
    return (d, "death") if d is not None else (fx["dur"], "pull")


def recount_lead(fx, D, items, drawn_order):
    """Ruling 1.4, recomputed here from the fixture and the bucket's own
    numbers. Returns a dict: state ('compared' / 'notCompared'), template
    expected when not compared or when nothing may lead, the groups'
    counts, every row's verdict, and `pick` (the row that must lead)."""
    win, wkind = counted_window(fx)
    T = win / 60.0
    ctx = {}
    lc = (D.get("lctx") or [[]])[0]
    for i in range(0, len(lc) - 1, 2):
        ctx[lc[i]] = lc[i + 1]
    g = (D.get("guard") or [[]])[0]
    facts = dict(zip(g[0::2], g[1::2]))
    cast_n = int(float(ctx["castSamples"])) if ctx.get("castSamples") not in (None, "nil") else 0
    out = {"window": win, "kind": wkind, "castSamples": cast_n, "rows": [], "pick": None,
           "below": 0, "above": 0, "inside": 0, "fight": 0, "variable": 0,
           "cooldowns": 0}          # 1.10.4, ruling 14.3: the cooldowns group is retired (always 0)
    if win < 180:
        out.update(state="notCompared", template="E6" if wkind == "death" else "E7")
        return out
    if ctx.get("warnEncounter") == "yes" or ctx.get("belowMax") == "yes" or ctx.get("identityGap") not in (None, "nil") \
            or ctx.get("blended") == "yes":
        out.update(state="notCompared", template="E8")
        return out
    if cast_n < 10:
        out.update(state="notCompared", template="E9")
        return out
    out["state"] = "compared"
    same_diff = DIFF_ID.get((facts.get("refdiff") or "").lower()) == fx["diff"]
    until = win if first_death(fx) is not None else fx["dur"] + 1e-6
    mine, _amb = recount_counts(fx, items, until)
    # 1.10.4, ruling 14.16(c): a repeat exactly 0.15 s after the one before
    # can go either way on a float clock; per row the recount carries
    # n_min = n - amb_row and n_max = n
    amb_by = {}
    for _t, sid in (getattr(recount_presses, "ambiguous", None) or []):
        amb_by[sid] = amb_by.get(sid, 0) + 1
    addon_n = {int(c[0]): int(c[1]) for c in D.get("count", [])}
    # 1.10.4 (the coordinator's 11-18 run): the threshold counts the
    # abilities TESTED, as Rotation.lua does (theirCPM after ReferenceCasts'
    # drops and the castLinks claims): one reference row each (an lrow
    # without "noref"). lctx k, the profile's whole cpm list, also counts the
    # claimed and dropped ids, and on c3c3707b4d9a put 8 fixtures' rows a hair
    # under the threshold the addon applies.
    lrows = D.get("lrow", [])
    k = sum(1 for r in lrows if r[2] == "-") if lrows else int(ctx.get("k", "0"))
    thr = 2.5 + 0.5 * math.log(max(k, 1) / 5.0) / math.log(2)
    run_s = float(ctx["runSeconds"]) if ctx.get("runSeconds") not in (None, "nil") else 0
    names = {}
    for r in lrows:
        names[r[6]] = names.get(r[6], 0) + 1
    cd_kind = {int(r[0]): r[1] for r in D.get("lcd", [])}
    # the Deep dive cleanup, addition A (owner, Dec 26): a spell with its own
    # row on the cooldown timeline is judged there, in no cast-rate group
    timeline = {int(r[0]) for r in D.get("ltl", [])}

    def sides(c, p10, p90, per_fight):
        rate = c / T
        if per_fight:
            band = "below" if c <= p10 * T - 1 else "above" if c >= p90 * T + 1 else "within"
            return band, band
        band = "below" if rate < p10 else "above" if rate > p90 else "within"
        # ruling 13 D1: the GROUP is the whole-cast test
        side = "below" if (c + 1) / T < p10 else "above" if (c - 1) / T > p90 else "within"
        return band, side

    for r in lrows:
        sid, ident, noref, sit, ctxl, dist, name = int(r[0]), r[1] != "-", r[2] != "-", r[3] != "-", r[4] != "-", r[5], r[6]
        row = {"id": sid, "name": name.replace("_", " "), "samename": names[name] > 1}
        out["rows"].append(row)
        if sid in timeline:
            row.update(group="timeline", kind="-", why=1)
            continue
        # 1.10.4, ruling 14.1: KIND DECIDES THE GROUP FIRST, then the whole
        # cast. 1 not compared (above); 2 not matched; 3 situational or
        # contextual: the fight; 4 no range; 5 variable; 6 below or above by
        # the whole cast; 7 inside, per minute and per use alike.
        if ident or noref:
            row.update(group="notMatched", kind="-", why=1)
            continue
        if sit or ctxl:
            row.update(group="fight", kind="situational" if sit else "contextual", why=1)
            out["fight"] += 1
            continue
        if dist == "-":
            row.update(group="noRange", kind="-", why=1)
            continue
        p10, p50, p90, mad, n = [float(x) if x not in ("nil", "-") else None for x in dist.split(",")]
        if n is None or n < 5 or p10 is None or p90 is None:
            row.update(group="noRange", kind="-", why=1)
            continue
        spread = p90 - p10
        if spread >= max(p50 or 0, 0.1):
            row.update(group="variable", kind="variable", why=1, p10=p10, p50=p50, p90=p90)
            out["variable"] += 1
            continue
        per_kill = (p50 or 0) * ((run_s / 60.0) if run_s > 0 else T)
        # screenshot fix 12 (Dec 26): a healing cooldown on the timeline
        # (cdRows "heal") reads in uses, as the addon's RotationDiff
        per_fight = per_kill <= 6 or cd_kind.get(sid) == "heal"
        n_max = mine.get(sid, 0)
        amb_row = amb_by.get(sid, 0)
        n_min = n_max - amb_row
        c = n_max
        boundary = False
        if amb_row and sides(n_min, p10, p90, per_fight) != sides(n_max, p10, p90, per_fight):
            boundary = True
            got = addon_n.get(sid)
            if got is not None and n_min <= got <= n_max:
                c = got                       # on the boundary: the addon's count decides
        band, side = sides(c, p10, p90, per_fight)
        rate = c / T
        if per_fight:
            z = (c - (p50 or 0) * T) / max((mad or 0) * T, 1)
        else:
            z = (rate - (p50 or 0)) / max(mad or 0, 0.1, (p50 or 0) * 0.10)
        kind = "deviation" if band != "within" and abs(z) >= thr else "typical"
        group = side if side != "within" else "inside"
        out[group] += 1
        row.update(group=group, kind=kind, n=c, nmin=n_min, nmax=n_max, amb=amb_row, boundary=boundary,
                   T=T, p10=p10, p50=p50, p90=p90, perFight=per_fight, rate=rate)
        # the five conditions
        if kind != "deviation" or side == "within":
            row["why"] = 1
        elif not same_diff:
            row["why"] = 2
        elif band == "below" and not ((c + 1) / T < p10):
            row["why"] = 4
        elif band == "above" and not ((c - 1) / T > p90):
            row["why"] = 4
        else:
            row["why"] = None
    out["boundary"] = sum(r.get("amb", 0) for r in out["rows"] if r.get("boundary"))
    order = {nm: i for i, nm in enumerate(drawn_order)}
    cands = [r for r in out["rows"] if r.get("why") is None]
    # the list's own order where the tab doesn't show it (Dec 28): the above
    # rows sit in a closed fold, so drawn_order holds the below rows only, and
    # two above rows fell back to spell id. Rotation.lua sorts its rows by
    # the gap to their typical, biggest first, then by id; Arms' Slam (1464,
    # 5.5 against 2.8 a minute) leads before Charge (100, 2.2 against 1.0)
    theirs = {int(k): float(v) for k, v in D.get("refcpm", [])}
    theirs.update({int(k): float(v) for k, v in D.get("refp50", [])})

    def gap(r):
        return abs(r.get("rate", 0) - theirs.get(r["id"], r.get("p50") or 0))
    cands.sort(key=lambda r: (r["group"] != "below", order.get(r["name"], 10 ** 6), -round(gap(r), 6), r["id"]))
    if cands:
        out["pick"] = cands[0]
        r = cands[0]
        out["template"] = "E3" if r["perFight"] else ("E1" if r["n"] > 0 else "E2")
    elif out["below"] + out["above"] > 0:
        # [R3 1.10.3, ruling 12.2(a)]: a difficulty that differs (E10) or wasn't saved (E11)
        refd = (facts.get("refdiff") or "").lower()
        if refd in DIFF_ID and fx.get("diff") in (None, 0):
            out["template"] = "E11"
        elif refd in DIFF_ID and not same_diff:
            out["template"] = "E10"
        else:
            out["template"] = "E5"
    elif out["inside"] > 0:
        out["template"] = "E4"
    else:
        # 1.10.4, ruling 14.1: no row in below, above or inside, 10 logs or more
        out.update(state="notCompared", template="E12")
    return out


def _st(ok, landed):
    return "PASS" if ok else ("FAIL" if landed else "AWAIT")


def _rows_of(rows, tab):
    return [r for r in rows if r[0] == tab]


def lead_checks(fx, out, D, rows, items, baseline=None):
    """L1 to L11 for one fixture. Returns [(check, status, detail)]."""
    res = []
    G = parse_g(out)
    GO = parse_g(out, "GO")
    if not G:
        return [("lead.facts", "FAIL", "specsim.lua printed no G lines")]
    landed = {t: bool(G.get(t, {}).get("landed")) for t in ("OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS")}
    ex_rows = _rows_of(rows, "EXECUTION")
    headers = {}
    for tab, kind, y, _sec, texts, _c in rows:
        if kind == "header":
            headers.setdefault(tab, []).append(y)
    # ---- L1 (CHANGED, the Deep dive cleanup, owner's brief, Dec 26): no
    # lead card and no coach card on any Deep dive page ("Focus is the short
    # version"); each page draws the brief's sections, in order, each titled
    # with its question word for word, and an answer under every title
    role = G.get("EXECUTION", {}).get("role", "-")
    for tab in LEAD_TABS:
        t = G.get(tab, {})
        leads, cards = t.get("lead", []), t.get("coachcard", [])
        secs = t.get("ddsec", [])
        want = dd_questions(tab, role)
        got = [x["question"] for x in secs]
        bad1 = []
        if leads or cards:
            bad1.append("%d lead cards, %d coach cards" % (len(leads), len(cards)))
        if got != want:
            bad1.append("sections %s, want %s" % (" | ".join(got) or "none", " | ".join(want)))
        if [x["n"] for x in secs] != list(range(1, len(secs) + 1)):
            bad1.append("numbered %s" % [x["n"] for x in secs])
        if any(not x["answer"].strip() for x in secs):
            bad1.append("a section with no answer")
        if any(secs[i]["y"] >= secs[i + 1]["y"] for i in range(len(secs) - 1)):
            bad1.append("sections out of order on the page")
        res.append(("lead.L1_one_card." + tab, _st(not bad1, landed[tab]),
                    "; ".join(bad1) if bad1 else "%d sections, the brief's questions, an answer under each" % len(secs)))
    # ---- L2 (CHANGED, the Deep dive cleanup): the answers. Section 1.3's
    # banned words stay banned in every answer, but for the words the brief
    # itself gives an answer (DD_BRIEF_WORDS); "this pull" and "this run"
    # name the right one; Stay Alive's top line names the pull's difficulty.
    # Casting's answer is one of its closed set (DD_CAST_ANSWERS) on a
    # compared pull; on one that is not compared it is the lead's own
    # sentence, so the closed set of section 1.3 is checked on it, as on the
    # card before
    tab_lead = {}
    unit = "run" if fx.get("kind") == "key" else "pull"
    other = "pull" if unit == "run" else "run"
    for tab in ("BUILD", "EXECUTION", "SURVIVAL"):
        t = G.get(tab, {})
        bad = []
        for x in t.get("ddsec", []):
            if tab == "EXECUTION" and x["question"] == DD_Q["casting"] and t.get("ddlead"):
                continue      # the lead's own sentence: its template's words, checked below
            ok_words = DD_BRIEF_WORDS.get(x["question"], ())
            bad += ["%s (%s)" % (w, x["question"][:30]) for w in banned_in(x["answer"], LEAD_BANNED) if w not in ok_words]
            if ("this " + other) in x["answer"]:
                bad.append("says \"this %s\" on a %s" % (other, "key" if unit == "run" else "boss pull"))
        if tab == "SURVIVAL":
            top = t.get("ddtop", "")
            want_d = difficulty_name(fx.get("diff"))
            if not top:
                bad.append("no top line")
            elif want_d and fx.get("kind") != "key" and not re.search(r"\d+ %s pulls?\b" % want_d, top):
                bad.append("the top line names no %s pull: \"%s\"" % (want_d, top[:80]))
            tab_lead[tab] = top
        if tab == "EXECUTION":
            ddl = t.get("ddlead")
            cast = next((x for x in t.get("ddsec", []) if x["question"] == DD_Q["casting"]), None)
            if ddl and ddl["template"] == "focus":
                # follow-up 2: Focus's line, its chip, word for word
                sen = ddl["text"] + ("" if re.search(r"[.!?]$", ddl["text"]) else ".")
                tab_lead[tab] = sen
                if not any(re.fullmatch(rx, sen) for rx in FOCUS_WAIT):
                    bad.append("Focus's line is outside its closed set: \"%s\"" % sen[:100])
                if not cast or cast["answer"] != sen:
                    bad.append("the answer \"%s\" is not Focus's line" % (cast or {}).get("answer", "")[:80])
                if not cast or cast.get("chip") != "Not compared yet":
                    bad.append("Casting's chip \"%s\" beside Focus's \"Not compared yet\"" % (cast or {}).get("chip", ""))
            elif ddl:
                sen = lead_text({"sentence": ddl["text"], "basis": ddl["basis"]})
                tab_lead[tab] = sen
                ms = match_template(tab, sen)
                if len({m[0] for m in ms}) != 1:
                    bad.append("matches %d templates: \"%s\"" % (len(ms), sen[:120]))
                else:
                    if ms[0][0] == "E8":
                        cav = ms[0][1]["caveat"]
                        others_ = [" | ".join(r[4]) for r in ex_rows if sen not in " | ".join(r[4])]
                        if not any(cav in o for o in others_):
                            bad.append("E8's caveat is not drawn on the tab")
                    bad += lead_banned(ms[0])
                    if ms[0][1].get("U") and ms[0][1]["U"] != unit:
                        bad.append("says \"this %s\" on a %s" % (ms[0][1]["U"], "key" if unit == "run" else "boss pull"))
                    if cast and cast["answer"] != ddl["text"] + ("" if re.search(r"[.!?]$", ddl["text"]) else "."):
                        bad.append("the answer \"%s\" is not the lead's sentence" % cast["answer"][:80])
            elif cast and not any(re.fullmatch(rx, cast["answer"]) for rx in DD_CAST_ANSWERS):
                bad.append("Casting's answer is outside its closed set: \"%s\"" % cast["answer"][:100])
            elif cast:
                tab_lead[tab] = cast["answer"]
        res.append(("lead.L2_closed_set." + tab, _st(not bad, landed[tab]),
                    "; ".join(bad) if bad else "every answer in the brief's words: \"%s\"" % tab_lead.get(tab, "")[:100]))
        # follow-up 2 (owner, Dec 26): "Focus and Deep dive must never
        # disagree": Casting's chip is Focus's casting chip
        # Focus's card 2 (owner, Dec 27): every cooldown of a minute or more,
        # 7 rows at most, not pressed, late, recharging, on time, then the
        # rest and the uses-only rows; the chip counts the not pressed and
        # late ones
        if tab == "EXECUTION" and t.get("card2", {}).get("head"):
            c2, bad2 = t["card2"], []
            order = {"miss": 1, "late": 2, "recharging": 3, "ok": 4, "other": 5, "uses": 6}
            if c2["head"] != "COOLDOWNS \u00b7 WHEN YOU PRESSED THEM":
                bad2.append("head \"%s\"" % c2["head"])
            if c2["shown"] != len(c2["rows"]) or c2["shown"] > 7 or c2["shown"] != min(c2["all"], 7):
                bad2.append("%d rows shown of %d" % (c2["shown"], c2["all"]))
            ks = [order.get(r["cat"], 99) for r in c2["rows"]]
            if ks != sorted(ks):
                bad2.append("out of order: " + ", ".join(r["cat"] for r in c2["rows"]))
            for r in c2["rows"]:
                if r["cd"] != "-" and float(r["cd"]) < 60:
                    bad2.append("%s's cooldown is %s s" % (r["name"], r["cd"]))
                if not r["status"]:
                    bad2.append("%s has no status" % r["name"])
            nm = sum(1 for r in c2["rows"] if r["cat"] == "miss")
            nl = sum(1 for r in c2["rows"] if r["cat"] == "late")
            if c2["all"] <= 7:
                want = ("%d missed, %d late" % (nm, nl) if nm and nl else "%d missed" % nm if nm else
                        "%d late" % nl if nl else None)
                if want and (c2["chip"] != want or c2["tone"] != "amber"):
                    bad2.append("chip \"%s\", rows say \"%s\"" % (c2["chip"], want))
                if not want and c2["tone"] == "amber":
                    bad2.append("amber with no row not pressed or late")
            dds = next((x for x in t.get("ddsec", []) if x["question"] == DD_Q.get("cooldowns")), None)
            if dds and dds.get("chip") and c2["chip"] and dds["chip"] != c2["chip"]:
                bad2.append("Deep dive's chip \"%s\", Focus's \"%s\"" % (dds["chip"], c2["chip"]))
            res.append(("lead.card2", _st(not bad2, landed[tab]),
                        "; ".join(bad2) if bad2 else "%d of %d rows, \"%s\"" % (c2["shown"], c2["all"], c2["chip"])))
        if tab == "EXECUTION" and "focuschip" in t:
            cast = next((x for x in t.get("ddsec", []) if x["question"] == DD_Q["casting"]), None)
            fc, dc = t["focuschip"], (cast or {}).get("chip", "")
            NC = "Not compared yet"
            if fc == NC or dc == NC:
                res.append(("lead.L2_focus_agrees", _st(fc == dc, landed[tab]),
                            "Focus \"%s\", Deep dive \"%s\"" % (fc, dc)))
            else:
                # a compared pull: Deep dive's "below" count always equals
                # Focus's (owner's review of cd1916b; was INFO, the owner's
                # decision pending). The rows Focus doesn't count for the
                # role are the fold "Also below, not counted for your role"
                res.append(("lead.L2_focus_count", _st(fc == dc, landed[tab]),
                            "Focus \"%s\", Deep dive \"%s\"" % (fc, dc)))
    # ---- L3, L4, L5 (Execution)
    exs = (D.get("execsum") or [["none"]])[0]
    if exs[0] == "none" or "lrow" not in D and "lctx" not in D:
        res.append(("lead.L4_may_lead", "INFO" if "exec_none" in D else _st(False, landed["EXECUTION"]),
                    "no comparison model (%s)" % (" ".join(D["exec_none"][0]) if "exec_none" in D else "no ExecutionSummary")))
    else:
        # CHANGED (the Deep dive cleanup): the below rows are the rate rows
        # under "Are you casting enough of each spell?", above its first fold
        # and the next section
        below_order = [r[4][0] for r in dd_below_rows(G, ex_rows)]
        rc = recount_lead(fx, D, items, below_order)
        got_t, got_id = exs[1], exs[2]
        want_t = rc["template"]
        want_id = str(rc["pick"]["id"]) if rc["pick"] else "-"
        ok4 = got_t == want_t and (got_id == want_id or want_id == "-")
        det = "addon %s %s; recount %s %s (window %.1f s, %s)" % (got_t, got_id, want_t, want_id, rc["window"], rc["kind"])
        if rc["pick"] and rc["pick"]["samename"] and not ok4:
            det += "; the recount's row shares its name with another row: the addon skips such rows, ruling 1.4 does not (for the judge)"
        if not ok4:
            why = {r["id"]: r.get("why") for r in rc["rows"]}
            if got_id not in ("-", "nil") and got_id.isdigit():
                det += "; the addon's row fails condition %s here" % why.get(int(got_id))
        res.append(("lead.L4_may_lead", _st(ok4, landed["EXECUTION"]), det))
        # L5: the empty and not-compared templates exactly when they hold
        _L5 = ("E4", "E5", "E6", "E7", "E8", "E9", "E10", "E11", "E12")
        ok5 = got_t == want_t if want_t in _L5 or got_t in _L5 else True
        ebars = G.get("EXECUTION", {}).get("bar", [])
        pal = dict(x.split("=") for x in (D.get("palette") or [[""]])[0][0].split(",") if "=" in x)
        gold = pal.get("gold")
        # task 12d (owner's brief, Dec 26): the cooldown timeline's amber is
        # its own, from look/screens/cooldowns-*.png (a missed window, a late
        # press, its legend's "missed"), drawn on any pull as task 12's
        # picture was; gold here means a cast verdict, which the timeline
        # never draws. Its widgets carry hsTag "cdtimeline"; nothing else is
        # left out.
        egold = [c for c in G.get("EXECUTION", {}).get("colour", []) if c["hex"] == gold
                 and c.get("ctx") != "cdtimeline"]
        nc_bad = ""
        pstate = page_state(G, exs)
        if want_t in ("E6", "E7", "E8", "E9", "E12") or pstate == "notCompared":
            if ebars:
                nc_bad = "%d range bars drawn on a pull that is not compared" % len(ebars)
            elif egold:
                nc_bad = "gold on a pull that is not compared (%s)" % (egold[0]["text"] or egold[0]["ctx"])
        res.append(("lead.L5_true_when_empty", _st(ok5 and not nc_bad, landed["EXECUTION"]),
                    "addon %s, recount %s%s" % (got_t, want_t, ("; " + nc_bad) if nc_bad else "")))
        # the summary's counts equal the recount's groups and the drawn headers
        # (on a page that compares: follow-up 2)
        if pstate == "compared":
            # CHANGED (the Deep dive cleanup): no group headers; below is the
            # section's chip ("4 below"), above the fold "Above their range
            # · N" (none drawn: 0)
            cast = next((x for x in G.get("EXECUTION", {}).get("ddsec", []) if x["question"] == DD_Q["casting"]), {})
            mb = re.match(r"(\d+) below$", cast.get("chip", ""))
            hb = int(mb.group(1)) if mb else (0 if cast.get("answer", "").startswith("No spell") else None)
            # the owner's review of cd1916b: the chip counts Focus's rows,
            # the fold "Also below, not counted for your role · N" the rest
            fx_ = next((f for f in G.get("EXECUTION", {}).get("fold", []) if f["key"] == "dd.exec.alsoBelow"), None)
            if hb is not None and fx_:
                hb += int(fx_["count"] or 0)
            fa = next((f for f in G.get("EXECUTION", {}).get("fold", []) if f["key"] == "dd.exec.above"), None)
            ha = fa["count"] if fa else 0
            okc = (int(exs[3]), int(exs[4])) == (rc["below"], rc["above"]) and (hb, ha) == (rc["below"], rc["above"])
            res.append(("lead.L3_counts", _st(okc, landed["EXECUTION"]),
                        "below/above: summary %s/%s, headers %s/%s, recount %d/%d (kind first, 14.1)%s" % (
                            exs[3], exs[4], hb, ha, rc["below"], rc["above"],
                            ("; boundary: %d repeats at exactly 0.15 s" % rc["boundary"]) if rc.get("boundary") else "")))
        # L3: every number in the sentence. CHANGED (the Deep dive cleanup):
        # on a pull that is not compared the sentence is the lead's, drawn as
        # Casting's answer with its basis under it; on a compared pull it is
        # "N spells below top players' range. X is the biggest gap.": N is
        # the recount's below, and X's drawn row is true to the recount
        ddl = G.get("EXECUTION", {}).get("ddlead")
        sen = lead_text({"sentence": ddl["text"], "basis": ddl["basis"]}) if ddl else ""
        ms = match_template("EXECUTION", sen) if ddl else []
        bad3, notes3 = [], []
        cast = next((x for x in G.get("EXECUTION", {}).get("ddsec", []) if x["question"] == DD_Q["casting"]), None)
        if not ddl and cast:
            m = next((m for rx in DD_CAST_ANSWERS for m in [re.fullmatch(rx, cast["answer"])] if m), None)
            if not m:
                bad3.append("Casting's answer \"%s\"" % cast["answer"][:80])
            else:
                gd = m.groupdict()
                n = int(gd["n"]) if gd.get("n") else 0
                # the owner's review of cd1916b: the answer counts Focus's
                # rows; "Also below, not counted for your role · N" the rest
                fx3 = next((f for f in G.get("EXECUTION", {}).get("fold", []) if f["key"] == "dd.exec.alsoBelow"), None)
                nx = int(fx3["count"] or 0) if fx3 else 0
                if n + nx != rc["below"]:
                    bad3.append("%d below + %d also below, recount %d" % (n, nx, rc["below"]))
                if gd.get("X"):
                    row, why = row_for_label(rc["rows"], gd["X"])
                    drawn = next((r for r in ex_rows if r[4] and r[4][0] == gd["X"] and r[1] == "cells"), None)
                    if not row:
                        bad3.append(why)
                    elif row.get("group") != "below":
                        bad3.append("%s is %s in the recount, not below" % (gd["X"], row.get("group")))
                    elif not drawn:
                        bad3.append("no drawn row for %s" % gd["X"])
                    else:
                        if row["perFight"]:
                            lo, hi = "%.1f" % (row["p10"] * row["T"]), "%.1f" % (row["p90"] * row["T"])
                        else:
                            lo, hi = fmt_rate(row["p10"]), fmt_rate(row["p90"])
                        cells = " | ".join(drawn[5] or drawn[4])
                        if ("%s to %s" % (lo, hi)) not in cells:
                            bad3.append("%s draws \"%s\", the bucket %s to %s" % (gd["X"], cells[:80], lo, hi))
                        # the row's own figure, anywhere in [n_min, n_max]
                        # (14.16c; half the last printed digit, as E1's)
                        mf = re.search(r"\byou (\d+(?:\.\d+)?)( uses?)?\b", cells)
                        if not mf:
                            bad3.append("%s's row draws no figure of yours: \"%s\"" % (gd["X"], cells[:80]))
                        elif row["perFight"] and mf.group(2):
                            if not (row["nmin"] <= int(float(mf.group(1))) <= row["nmax"]):
                                bad3.append("you %s uses, recount %d" % (mf.group(1), row["n"]))
                        else:
                            a_ = float(mf.group(1))
                            lo_a, hi_a = row["nmin"] / row["T"], row["nmax"] / row["T"]
                            if not (lo_a - RATE_TOL - 0.05 <= a_ <= hi_a + RATE_TOL + 0.05):
                                bad3.append("you %s, recount %.3f%s" % (mf.group(1), row["rate"], (" (%d to %d casts: %d repeats at"
                                            " exactly 0.15 s)" % (row["nmin"], row["nmax"], row["amb"])) if row["amb"] else ""))
                        if row["amb"]:
                            notes3.append("boundary: %d repeats at exactly 0.15 s" % row["amb"])
            res.append(("lead.L3_true_to_row", _st(not bad3, landed["EXECUTION"]),
                        "; ".join(bad3) if bad3 else "\"%s\": the count is the recount's, the row's band the bucket's%s" % (
                            cast["answer"][:80], ("; " + "; ".join(notes3)) if notes3 else "")))
        elif ms:
            tid, gd = ms[0]
            win, wk = rc["window"], rc["kind"]
            if tid in ("E1", "E2", "E3"):
                row, why = row_for_label(rc["rows"], gd["X"])
                drawn = next((r for r in ex_rows if r[4] and r[4][0] == gd["X"] and r[1] == "cells"), None)
                if not row:
                    bad3.append(why)
                else:
                    if tid == "E3":
                        n = int(gd["n"]) if gd.get("n") else (1 if gd.get("once") else 0)
                        if not (row["nmin"] <= n <= row["nmax"]):
                            bad3.append("uses %d, recount %d" % (n, row["n"]))
                        elif row["amb"]:
                            notes3.append("boundary: %d repeats at exactly 0.15 s" % row["amb"])
                        if gd["t"] != clock(win):
                            bad3.append("time %s, window %s" % (gd["t"], clock(win)))
                        lo, hi = "%.1f" % (row["p10"] * row["T"]), "%.1f" % (row["p90"] * row["T"])
                    else:
                        # 1.10.4, ruling 14.6: half the last printed digit (one decimal
                        # since the owner's Dec 22 ruling: 0.05); 14.16c: anywhere in [n_min, n_max] / T
                        lo_a, hi_a = row["nmin"] / row["T"], row["nmax"] / row["T"]
                        a_ = float(gd["a"]) if tid == "E1" else 0.0
                        if tid == "E1" and not (lo_a - RATE_TOL - 0.05 <= a_ <= hi_a + RATE_TOL + 0.05):
                            bad3.append("a %s, recount %.3f%s" % (gd["a"], row["rate"], (" (%d to %d casts: %d repeats at"
                                        " exactly 0.15 s)" % (row["nmin"], row["nmax"], row["amb"])) if row["amb"] else ""))
                        elif tid == "E1" and row["amb"]:
                            notes3.append("boundary: %d repeats at exactly 0.15 s" % row["amb"])
                        if tid == "E2" and row["n"] != 0:
                            bad3.append("\"didn't cast it\", recount %d casts" % row["n"])
                        lo, hi = fmt_rate(row["p10"]), fmt_rate(row["p90"])
                    if (gd["lo"], gd["hi"]) != (lo, hi):
                        bad3.append("band %s to %s, bucket %s to %s" % (gd["lo"], gd["hi"], lo, hi))
                    if not drawn:
                        bad3.append("no drawn row for %s" % gd["X"])
                    else:
                        cells = " | ".join(drawn[5] or drawn[4])
                        if ("%s to %s" % (gd["lo"], gd["hi"])) not in cells:
                            bad3.append("row draws \"%s\"" % cells[:80])
                        if tid == "E1" and ("you " + gd["a"]) not in cells:
                            bad3.append("row's own figure differs: \"%s\"" % cells[:80])
            elif tid == "E4":
                n = rc["below"] + rc["above"] + rc["inside"]
                if int(gd["n"]) != n:
                    bad3.append("%s compared, recount %d" % (gd["n"], n))
            elif tid in ("E5", "E10", "E11"):
                if (int(gd["b"]), int(gd["c"])) != (rc["below"], rc["above"]):
                    bad3.append("%s below %s above, recount %d %d" % (gd["b"], gd["c"], rc["below"], rc["above"]))
            elif tid in ("E6", "E7"):
                if gd["t"] != clock(win):
                    bad3.append("time %s, window %s" % (gd["t"], clock(win)))
            elif tid == "E9":
                if int(gd["N"]) != rc["castSamples"]:
                    bad3.append("N %s, cast logs %d" % (gd["N"], rc["castSamples"]))
            basis = (ddl or {}).get("basis", "")
            if tid in ("E1", "E2", "E3", "E4", "E5", "E10", "E11"):
                m = BASIS.fullmatch(basis)
                if not m:
                    bad3.append("basis line \"%s\"" % basis[:100])
                else:
                    t = m.group("died") or m.group("whole")
                    if bool(m.group("died")) != (wk == "death") or t != clock(win):
                        bad3.append("basis %s, window %s (%s)" % (t, clock(win), wk))
                    if int(m.group("N")) != rc["castSamples"]:
                        bad3.append("basis N %s, cast logs %d" % (m.group("N"), rc["castSamples"]))
            res.append(("lead.L3_true_to_row", _st(not bad3, landed["EXECUTION"]),
                        "; ".join(bad3) if bad3 else "%s: every number equals its row and the recount%s" % (
                            tid, ("; " + "; ".join(notes3)) if notes3 else "")))
        elif ddl and ddl["template"] == "focus":
            # follow-up 2: Focus's line is true of the pull: the pull's
            # difficulty is not one it names, or the counted window is under
            # 3 minutes
            sen = ddl["text"] + ("" if re.search(r"[.!?]$", ddl["text"]) else ".")
            m = re.fullmatch(FOCUS_WAIT[0], sen)
            dn = difficulty_name(fx.get("diff"))
            if m:
                if dn and dn in m.group("diffs"):
                    bad3.append("\"%s\" on a %s pull" % (sen, dn))
            elif re.fullmatch(FOCUS_WAIT[1], sen):
                if rc["window"] >= 180:
                    bad3.append("\"%s\", counted window %.1f s" % (sen, rc["window"]))
            else:
                bad3.append("Focus's line \"%s\"" % sen[:80])
            res.append(("lead.L3_true_to_row", _st(not bad3, landed["EXECUTION"]),
                        "; ".join(bad3) if bad3 else "\"%s\": true of this pull (%s, %.1f s counted)" % (
                            sen[:80], dn or "?", rc["window"])))
        else:
            res.append(("lead.L3_true_to_row", _st(False, landed["EXECUTION"]), "no template to read numbers from"))
        res.extend(l14_checks(fx, out, D, rows, rc))
    # ---- L11: the Overview's lead is a tab's lead, byte for byte
    ov = G.get("OVERVIEW", {})
    ovl = ov.get("lead", [])
    head = ov.get("coachhead")
    if head:
        # CHANGED (the Deep dive cleanup, owner's brief, Dec 26): "No Short
        # version box on any Deep dive page. Focus is the short version."
        # Deep dive's Coach Summary draws no coach card and no lead card; the
        # coach's card, title and proof word for word, is Focus's, read in
        # coach mode (summary_check, the SUMMARY lines)
        cards = ov.get("coachcard", [])
        bad11 = []
        if cards or ovl:
            bad11.append("%d coach cards, %d lead cards on Deep dive" % (len(cards), len(ovl)))
        res.append(("overview.L11_lead_is_a_tab_lead", _st(not bad11, landed["OVERVIEW"]),
                    "; ".join(bad11) if bad11 else "no card on Deep dive; the coach's first item: \"%s\"" % head["title"][:100]))
    elif not ovl:
        res.append(("overview.L11_lead_is_a_tab_lead", _st(True, landed["OVERVIEW"]), "no card on Deep dive"))
    else:
        res.append(("overview.L11_lead_is_a_tab_lead", _st(False, landed["OVERVIEW"]),
                    "a lead card on Deep dive: \"%s\"" % ovl[0]["sentence"][:100]))
    # REMOVED (cleanup 2, owner, Dec 27): overview.L11_execution_line checked
    # NS.Areas' Casting line, which no screen drew after BY AREA left Coach
    # Summary; NS.Areas is gone. The Casting page's counts are checked
    # against the summary in the L-checks above.
    # ---- L6: folds lose nothing
    go_rows = [r for r in parse_rows(out, "WO")]
    if not GO:
        res.append(("folds.L6", "INFO" if not any(G.get(t, {}).get("fold") for t in G) else "FAIL", "no fold drawn on any tab"))
    else:
        for tab in ("EXECUTION", "SURVIVAL", "OVERVIEW", "BUILD"):
            fo = GO.get(tab, {}).get("fold", [])
            if not fo:
                continue
            trows = sorted([r for r in go_rows if r[0] == tab], key=lambda r: r[2])
            # the fold's range ends at the next fold or section header OF THE
            # OPEN DRAW (opening a fold moves everything under it)
            ys = sorted([f["y"] for f in fo] + [r[2] for r in trows if r[1] == "header"])
            bad6, cav = [], []
            for f in fo:
                if not f["open"]:
                    bad6.append("%s did not open" % f["key"])
                    continue
                nxt = min([y for y in ys if y > f["y"]] + [10 ** 6])
                inside = [r for r in trows if f["y"] + 40 <= r[2] < nxt and r[4] and r[4][0] not in ("Show", "Hide")]
                held = fold_items(f["key"], inside)
                if f["count"] is not None and held != f["count"]:
                    bad6.append("%s says %d, holds %d when open" % (f["key"], f["count"], held))
                cav += ["%s: %s" % (f["key"], " | ".join(r[4])[:80]) for r in inside if "I don't know" in " | ".join(r[4])]
            res.append(("folds.L6_count_equals_rows." + tab, _st(not bad6, landed[tab]), "; ".join(bad6) or "%d folds" % len(fo)))
            res.append(("folds.L6_no_caveat_inside." + tab, _st(not cav, landed[tab]), cav[0] if cav else "no \"I don't know\" line in a fold"))
        # nothing removed: every id the last released code placed ON THIS
        # REFERENCE is still on Execution, folds open (ruling 14.16a: code
        # against code, on one reference)
        if baseline is not None and baseline.get("__missing__"):
            res.append(("folds.L6_nothing_removed", "FAIL", "no baseline for reference %s" % baseline["__missing__"]))
        elif baseline is not None:
            base = baseline.get(fx["id"])
            rel = baseline.get("__release__", "the last release")
            if base is None:
                res.append(("folds.L6_nothing_removed", "FAIL", "no %s baseline for this fixture" % rel))
            else:
                text = "\n".join(" | ".join(r[4] + r[5]) for r in go_rows if r[0] == "EXECUTION") + "\n" + \
                    "\n".join(f["title"] + " " + f["detail"] for f in GO.get("EXECUTION", {}).get("fold", []))
                text += "\n" + "\n".join(" | ".join(r[4]) for r in ex_rows)
                # the owner's review of cd1916b: a spell that fires by itself
                # or is logged with another cast is left out of "Not compared,
                # and why" on purpose (the player can't press it); the page
                # says which (ncleft), and only those names are excused
                left_out = {nm for nm, _tg in G.get("EXECUTION", {}).get("ncleft", [])}
                gone = sorted({nm for _id, nm in base if nm not in text and nm not in left_out})
                res.append(("folds.L6_nothing_removed", _st(not gone, landed["EXECUTION"]),
                            ("%d of %s's rows absent with every fold open: %s" % (len(gone), rel, ", ".join(gone[:5])))
                            if gone else "every one of %s's %d placed ids is drawn" % (rel, len(base))))
    # ---- L7: one bar, and its legend
    for tab in ("OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS"):
        t = G.get(tab, {})
        pal = dict(x.split("=") for x in (D.get("palette") or [[""]])[0][0].split(",") if "=" in x)
        blues = {pal.get("blue")}
        looks = [c for c in t.get("colour", []) + GO.get(tab, {}).get("colour", [])
                 if c["kind"] == "texa" and c["hex"] in blues and (c["ctx"] == "-" or c["ctx"].startswith("row:"))]
        res.append(("bars.L7_one_component." + tab, _st(not looks, landed[tab]),
                    ("a translucent band drawn outside T.RangeBar beside \"%s\"" % looks[0]["row"][:80]) if looks
                    else "%d bars, all T.RangeBar" % len(t.get("bar", []))))
        if t.get("bar"):
            res.append(("bars.L7_legend." + tab, _st(t.get("legends", 0) >= 1, landed[tab]), "%d legends" % t.get("legends", 0)))
    # ---- L8: colour
    pal = dict(x.split("=") for x in (D.get("palette") or [[""]])[0][0].split(",") if "=" in x)
    compared = page_state(G, exs) == "compared"      # follow-up 2: the page's own state
    # The header every tab draws (UI.lua: class, spec, hero tree, data age)
    # is B's (B1, B10), whichever tab it is drawn on: a colour on a string
    # drawn identically on all five tabs is judged once, as the header's.
    tabs5 = ("OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS")
    ckey = lambda c: (c["hex"], c["kind"], c["text"] or c["row"])
    # the colours of both draws: folds closed, and every fold open
    allcol = {t: G.get(t, {}).get("colour", []) + GO.get(t, {}).get("colour", []) for t in tabs5}
    sets = [{ckey(c) for c in allcol[t] if c["ctx"] == "-"} for t in tabs5]
    cnt = {}
    for st in sets:
        for k in st:
            cnt[k] = cnt.get(k, 0) + 1
    chrome = {k for k, n in cnt.items() if n >= 3}       # drawn alike on 3 or more tabs
    for tab in tabs5:
        cols = [c for c in allcol[tab] if not (c["ctx"] == "-" and ckey(c) in chrome)]
        bad8 = colour_faults(tab, cols, pal, compared)
        res.append(("colour.L8." + tab, _st(not bad8, landed[tab]), bad8[0] if bad8 else "no green; gold, coral, violet as ruled"))
    chrome_c = [{"hex": h, "text": t if k == "text" else "", "kind": k, "ctx": "-", "row": t} for h, k, t in sorted(chrome)]
    bad8 = colour_faults("OVERVIEW", chrome_c, pal, compared)
    res.append(("colour.L8.header", _st(not bad8, landed["OVERVIEW"]),
                bad8[0] if bad8 else "the header every tab shares: no green, no violet on data"))
    # ---- L10: words
    for tab in ("OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS"):
        hits = []
        for r in rows:
            if r[0] != tab:
                continue
            t = " | ".join(r[4])
            hits += ["\"%s\" in \"%s\"" % (w, t[:70]) for w in banned_in(t, BANNED_1103 + BANNED_1104.get(tab, ()))]
            # task 10c: SPEC-2.0's rung 4 title is "Cast <ability> more"; the
            # coach card may say it, and only when it is the coach's own
            # rung 4 title, word for word
            ch = G.get("OVERVIEW", {}).get("coachhead") or {}
            rung4 = (r[3] == "COACH CARD" and ch.get("rung") == "4" and r[4] and r[4][0] == ch.get("title")
                     and re.fullmatch(r"Cast .+ more", ch.get("title", "")))
            if CAST_MORE.search(t) and not rung4:
                hits.append("\"Cast ... more\" in \"%s\"" % t[:70])
            if tab in ("SURVIVAL", "OVERVIEW"):
                hits += ["retired \"%s\" in \"%s\"" % (rx.search(t).group(0), t[:70]) for rx in RETIRED_RX if rx.search(t)]
            if tab == "EXECUTION" and OPENER_CLAIM.search(t):
                hits.append("\"top players open with\" without its count in \"%s\"" % t[:70])
        res.append(("words.L10." + tab, _st(not hits, landed[tab]), hits[0] if hits else "none of the 1.10.3 list"))
    return res


# ===================================================================
# 1.10.4, RULING 14.5: L14, ONE SCREEN, ONE ANSWER. The screen is read
# the way a player reads it: a row's group is the header or fold it is
# drawn under (its height on the page), never the row's own label; gold is
# what is drawn gold; the kinds are recomputed here from the fixture's
# lrow facts (situational and contextual flags, p10/p50/p90), not read
# from the addon. Run with folds closed (G/W) and opened (GO/WO).
# ===================================================================
GROUP_HEAD = re.compile(r"^(Below their range|Above their range|Top players vary too much|Not matched|No range|"
                        r"What you cast|No casts recorded in the time counted) %s \d+" % MID)
HEAD_KEY = {"Below their range": "below", "Above their range": "above", "Top players vary too much": "variable",
            "Not matched": "notMatched", "No range": "noRange", "What you cast": "own",
            "No casts recorded in the time counted": "own"}
FOLD_KEY = {"exec.inside": "inside", "exec.cooldowns": "cooldowns", "exec.fight": "fight",
            "exec.sequences": "sequences", "exec.notcompared": "notcompared",
            # the Deep dive cleanup: Casting's folds
            "dd.exec.above": "above", "dd.exec.inside": "inside", "dd.exec.notcompared": "notcompared",
            "dd.exec.own": "own", "dd.exec.ownNone": "own",
            # the owner's review of cd1916b: below rows Focus doesn't count
            # for the role are below, in their own fold
            "dd.exec.alsoBelow": "below"}
NOTHING = ("Nothing meaningfully different", "Nothing is outside", "Nothing stands out", "nothing to review")
ALL_COMPARED = re.compile(r"\bAll \d+ compared abilities")
COUNTS_LINE = re.compile(r"(\d+) below %s (\d+) above %s (\d+) inside" % (MID, MID))
OV_EXEC = re.compile(r"(\d+) below top players' range, (\d+) above")
SOME_OUTSIDE = re.compile(r"\b([1-9]\d*) (?:below|above)\b")
# a tank's uptime row (Coach.lua's UptimeBlock, task 12c round 3), and the
# mitigation chip that counts those below typical: "1 below typical"
UPTIME_ROW = re.compile(r"^(?P<name>[^|]+) \| up (?P<mine>\d+)% of the time · top tanks typically (?P<typ>\d+)%$")
UPTIME_CHIP = re.compile(r"\b([1-9]\d*) below typical\b")


def dd_below_rows(G, ex_rows):
    """The Deep dive cleanup: Casting's rate rows drawn directly under "Are
    you casting enough of each spell?" (the below rows, biggest gap first),
    above its first fold and the next section's title."""
    secs = sorted(G.get("EXECUTION", {}).get("ddsec", []), key=lambda x: x["y"])
    cast = next((x for x in secs if x["question"] == DD_Q["casting"]), None)
    if not cast:
        return []
    nxt = min([x["y"] for x in secs if x["y"] > cast["y"]] + [10 ** 6])
    folds = [f["y"] for f in G.get("EXECUTION", {}).get("fold", []) if cast["y"] < f["y"] < nxt]
    stop = min(folds + [nxt])
    return [r for r in sorted(ex_rows, key=lambda r: r[2]) if r[1] == "cells" and r[4] and cast["y"] < r[2] < stop
            and r[3] == DD_Q["casting"]]


def screen_groups(g, wrows):
    """[(xrow, group)]: each drawn rate row under the last group header or
    fold drawn above it on the Execution tab."""
    marks = []
    for _tab, kind, y, _sec, texts, _c in wrows:
        t0 = (texts[0] if texts else "").strip()
        m = GROUP_HEAD.match(t0)
        if m and kind != "cells":
            marks.append((y, HEAD_KEY[m.group(1)]))
        elif kind == "header" and DD_Q["casting"] in texts:
            # the Deep dive cleanup: the rows directly under "Are you casting
            # enough of each spell?" are the below group (no header of their own)
            marks.append((y, "below"))
        elif kind == "header":
            marks.append((y, "section"))
    for f in g.get("fold", []):
        marks.append((f["y"], FOLD_KEY.get(f["key"], "fold:%s" % f["key"])))
    marks.sort(key=lambda m: m[0])
    out = []
    for x in g.get("xrow", []):
        grp = "none"
        for y, k in marks:
            if y < x["y"]:
                grp = k
            else:
                break
        out.append((x, grp))
    return out


def kinds_of(D):
    """{id: kind} recomputed from the fixture's lrow facts (14.1's table,
    rows 2 to 5): notMatched, situational, contextual, noRange, variable,
    or 'compared' (typical or deviation: the whole cast decides)."""
    out = {}
    # the Deep dive cleanup, addition A: a timeline spell is in no rate group
    timeline = {r[0] for r in D.get("ltl", [])}
    for r in D.get("lrow", []):
        sid, ident, noref, sit, ctxl, dist = r[0], r[1] != "-", r[2] != "-", r[3] != "-", r[4] != "-", r[5]
        if sid in timeline:
            out[sid] = "timeline"
        elif ident or noref:
            out[sid] = "notMatched"
        elif sit:
            out[sid] = "situational"
        elif ctxl:
            out[sid] = "contextual"
        elif dist == "-":
            out[sid] = "noRange"
        else:
            p10, p50, p90, _mad, n = [float(x) if x not in ("nil", "-") else None for x in dist.split(",")]
            if n is None or n < 5 or p10 is None or p90 is None:
                out[sid] = "noRange"
            elif p90 - p10 >= max(p50 or 0, 0.1):
                out[sid] = "variable"
            else:
                out[sid] = "compared"
    return out


def _names_in(text, names):
    # `names` longest first; a name found is taken out of the text, so a
    # shorter name inside it isn't found again (screenshot fix 7, Dec 26:
    # "Shield Charge: you didn't cast it" read as naming Charge too)
    out = []
    for nm in names:
        rx = r"(?<![\w'])%s(?![\w'])" % re.escape(nm)
        if re.search(rx, text):
            out.append(nm)
            text = re.sub(rx, "\x00", text)
    return out


def l14_checks(fx, out, D, rows, rc=None):
    """L14 (a) to (e) for one fixture. [(check, status, detail)]."""
    res = []
    G, GO = parse_g(out), parse_g(out, "GO")
    exs = (D.get("execsum") or [["none"]])[0]
    if exs[0] == "none":
        return [("screen.L14", "FAIL", "no NS.ExecutionSummary")]
    compared = page_state(G, exs) == "compared"      # follow-up 2: the page's own state
    w_ex = [r for r in rows if r[0] == "EXECUTION"]
    wo_ex = [r for r in parse_rows(out, "WO") if r[0] == "EXECUTION"]
    g_ex, go_ex = G.get("EXECUTION", {}), GO.get("EXECUTION", {}) or G.get("EXECUTION", {})
    closed = screen_groups(g_ex, w_ex)
    opened = screen_groups(go_ex, wo_ex or w_ex)
    b = sum(1 for _x, k in opened if k == "below")
    c = sum(1 for _x, k in opened if k == "above")
    i = sum(1 for _x, k in opened if k == "inside")
    lead = (g_ex.get("lead") or [{}])[0]
    sen = lead_text(lead)
    ms = match_template("EXECUTION", sen)
    tid, gd = (ms[0] if ms else ("none", {}))
    ex_text = [" | ".join(r[4]) for r in w_ex + wo_ex]
    ov_text = [" | ".join(r[4]) for r in rows if r[0] == "OVERVIEW" and r[3] != "COACH CARD"]
    # task 10c: the coach card's rung 7, "Keep going. Nothing stands out.",
    # says what it checked ("Checked: deaths"). Beside rows below or above
    # it may say it only when casts are not among the things checked;
    # otherwise it is read like every other Overview line
    ch = G.get("OVERVIEW", {}).get("coachhead") or {}
    for r in rows:
        if r[0] == "OVERVIEW" and r[3] == "COACH CARD":
            t = " | ".join(r[4])
            honest = (ch.get("rung") == "7" and ch.get("proof", "").startswith("Checked: ")
                      and "casts" not in ch.get("proof", "") and ch.get("proof", "") in t)
            if not honest:
                ov_text.append(t)
    # ---- (c) no "nothing" beside something (every state)
    # the mitigation chip counts uptime rows, not cast rows (Dec 28): "N below
    # typical" stands when N uptime rows are drawn below their typical
    up_below = len({m.group("name") for t in ex_text for m in [UPTIME_ROW.match(t)]
                    if m and int(m.group("mine")) < int(m.group("typ"))})
    bad = []
    for tab, texts in (("EXECUTION", ex_text), ("OVERVIEW", ov_text)):
        for t in texts:
            if b + c > 0:
                hit = [w for w in NOTHING if w in t] + (["All ... compared abilities"] if ALL_COMPARED.search(t) else [])
                if hit:
                    bad.append("%s: \"%s\" beside %d below, %d above (\"%s\")" % (tab, hit[0], b, c, t[:70]))
            else:
                m = SOME_OUTSIDE.search(t)
                mu = UPTIME_CHIP.search(t) if tab == "EXECUTION" else None
                if m and not (mu and int(mu.group(1)) == up_below):
                    bad.append("%s: \"%s\" drawn with no row below or above (\"%s\")" % (tab, m.group(0), t[:70]))
    res.append(("screen.L14c_no_nothing_beside_something", "FAIL" if bad else "PASS",
                bad[0] + (" (+%d more)" % (len(bad) - 1) if len(bad) > 1 else "") if bad
                else "%d below, %d above; no \"nothing\" line and no stray count" % (b, c)))
    # ---- (d) one ability named: outside a row, a fold, and its notes, only the lead's row
    # the Deep dive cleanup: a spell with its own timeline row is judged and
    # named on the timeline (section 1's answer, the plan's chips), not a
    # cast-rate row (addition A); Casting's answer names the biggest gap,
    # the lead's row as the card did
    tl_ids = {r[0] for r in D.get("ltl", [])}
    names = sorted({r[6].replace("_", " ") for r in D.get("lrow", []) if r[0] not in tl_ids}, key=len, reverse=True)
    lead_name = None
    if tid in ("E1", "E2", "E3"):
        lead_name = ROW_LABEL.sub(lambda m: m.group("name"), gd.get("X", ""))
    cast = next((x for x in g_ex.get("ddsec", []) if x["question"] == DD_Q["casting"]), None)
    mx = cast and next((m for rx in DD_CAST_ANSWERS for m in [re.fullmatch(rx, cast["answer"])] if m), None)
    if mx and mx.groupdict().get("X"):
        lead_name = mx.group("X")
    fold_titles = {f["title"] for f in g_ex.get("fold", [])}
    # 14.21, 14.22: exactly the widgets tagged hindsightOpener or
    # hindsightIdentity are exempt (specsim.lua's "opener" lines carry both)
    opener = {(y_, t_) for y_, t_ in g_ex.get("opener", [])}
    bad = []
    for _tab, kind, _y, _sec, texts, _cells in w_ex:
        if kind in ("cells", "header"):
            continue
        # the Deep dive cleanup: section 1, the cooldown timeline, names each
        # press by design (the brief: "You missed Time Spiral at 1:47", the
        # plan's "0:59 Time Dilation" chips); the rule is about the cast-rate
        # rows, which section 2 holds
        if _sec in (DD_Q["cooldowns"], DD_Q["mitigation"]):
            continue
        t = " | ".join(texts)
        if (_y, t) in opener:
            continue
        if texts and (texts[0] in fold_titles or any(ft and ft in t for ft in fold_titles)):
            continue
        hit = [nm for nm in _names_in(t, names) if nm != lead_name]
        if hit:
            bad.append("\"%s\" named outside its row under %s (\"%s\")" % (hit[0], tid, t[:80]))
    srcs = sorted({re.sub(r"\s{2,}.*|:.*", "", b_.split('("', 1)[1])[:24] for b_ in bad})
    # 14.21: until A tags the opener card and WHEN IT SLIPPED reads the lead,
    # a failing (d) is awaiting A - never a pass, and it blocks the same
    landed_d = bool(g_ex.get("probe", {}).get("l14d"))
    res.append(("screen.L14d_one_ability_named", ("FAIL" if landed_d else "AWAIT") if bad else "PASS",
                bad[0] + (" (+%d more; sources: %s)" % (len(bad) - 1, " / ".join(srcs)) if len(bad) > 1 else "") if bad
                else "no ability named outside its row but the lead's (%s)" % (lead_name or "none")))
    if not compared:
        # follow-up 2: a page Focus doesn't compare, though the tab does,
        # draws every row as your own figure: none below, above or inside
        if exs[0] == "compared":
            res.append(("screen.L14_focus_not_compared", "FAIL" if b + c + i else "PASS",
                        "%d below, %d above, %d inside drawn on a page Focus doesn't compare" % (b, c, i) if b + c + i
                        else "Focus doesn't compare this pull: every row your own figure, none below, above or inside"))
        return res
    # ---- (a) gold is the groups, both draws; their counts everywhere
    bad = []
    for label, grp in (("folds closed", closed), ("folds open", opened)):
        for x, k in grp:
            out_ = k in ("below", "above")
            if x["gold"] and not out_:
                bad.append("%s: %s is gold under %s" % (label, x["label"] or x["id"], k))
            elif out_ and not x["gold"]:
                bad.append("%s: %s is under %s and not gold" % (label, x["label"] or x["id"], k))
    counts = [tuple(int(v) for v in m.groups()) for t in ex_text for m in [COUNTS_LINE.search(t)] if m]
    want = (b, c)
    if counts and counts[0][:2] != want:
        bad.append("counts line %d below %d above; drawn under the headers %d, %d" % (counts[0][0], counts[0][1], b, c))
    if (int(exs[3]), int(exs[4])) != want:
        bad.append("summary %s below %s above; drawn %d, %d" % (exs[3], exs[4], b, c))
    if tid in ("E5", "E10", "E11") and (int(gd["b"]), int(gd["c"])) != want:
        bad.append("%s says %s below %s above; drawn %d, %d" % (tid, gd["b"], gd["c"], b, c))
    ov = [tuple(int(v) for v in m.groups()) for t in ov_text for m in [OV_EXEC.search(t)] if m]
    if ov and ov[0] != want:
        bad.append("Overview says %d below %d above; drawn %d, %d" % (ov[0] + want))
    for t in ex_text:
        m = re.match(r"(Below|Above) their range %s (\d+)" % MID, t)
        if m and int(m.group(2)) != (b if m.group(1) == "Below" else c):
            bad.append("\"%s\" heads %d rows" % (t[:40], b if m.group(1) == "Below" else c))
            break
    res.append(("screen.L14a_gold_is_groups", "FAIL" if bad else "PASS",
                bad[0] + (" (+%d more)" % (len(bad) - 1) if len(bad) > 1 else "") if bad
                else "%d below, %d above: gold, headers, counts line, summary, lead and Overview agree" % want))
    # ---- (b) kind decides the group, recomputed here
    kinds = kinds_of(D)
    bad = []
    for x, k in opened:
        kd = kinds.get(str(x["id"]))
        if kd in ("situational", "contextual", "variable"):
            home = "variable" if kd == "variable" else "fight"
            if k != home or x["bar"] or x["gold"]:
                bad.append("%s (%s) is under %s%s" % (x["label"] or x["id"], kd, k, ", with a bar" if x["bar"] else ""))
    res.append(("screen.L14b_kind_decides_group", "FAIL" if bad else "PASS",
                bad[0] + (" (+%d more)" % (len(bad) - 1) if len(bad) > 1 else "") if bad
                else "every situational and contextual row under the fight, every variable row under its own head"))
    # ---- (e) the counts add up
    bad = []
    if counts and counts[0][2] != i:
        bad.append("counts line %d inside; the Inside fold holds %d when open" % (counts[0][2], i))
    if int(exs[6]) != b + c + i:
        bad.append("summary compared %s; drawn below + above + inside %d" % (exs[6], b + c + i))
    if tid == "E4" and int(gd["n"]) != b + c + i:
        bad.append("E4 says %s compared; drawn %d" % (gd["n"], b + c + i))
    res.append(("screen.L14e_counts_add_up", "FAIL" if bad else "PASS",
                bad[0] + (" (+%d more)" % (len(bad) - 1) if len(bad) > 1 else "") if bad
                else "%d + %d + %d = %d compared" % (b, c, i, b + c + i)))
    return res


def fold_items(key, inside):
    """What a fold holds when open: its rows (a rate, cooldown or sequence
    row draws as cells). The not-compared fold also lists items in its
    notes ("Cast by top players and not available to you: A, B."), and its
    count is the items named (ruling 009 section 8 row 10)."""
    # a table's column-header row ("RESULT | PULL | TIME") holds no figure
    # the Deep dive cleanup: a Deep dive page's rows are its lines (kind
    # "dd") and its list rows; "Not compared, and why" lists one row an
    # item, a number or not ("Tranquility | fires by itself")
    if key and key.startswith("dd.") and key.endswith("notcompared"):
        return sum(1 for r in inside if r[1] == "cells" and not re.fullmatch(r"[A-Z |]+", " | ".join(r[4])))
    if key and (key.startswith("dd.build.") or key.startswith("dd.stay.") or key.startswith("build.")):
        return sum(1 for r in inside if r[1] in ("cells", "dd", "row") and NUM.search(" ".join(r[4]))
                   and not re.fullmatch(r"[A-Z |]+", " | ".join(r[4])))
    n = sum(1 for r in inside if r[1] == "cells" and NUM.search(" ".join(r[4])))
    if key and key.endswith("notcompared"):
        for r in inside:
            if r[1] == "cells":
                continue
            t = " | ".join(r[4])
            m = re.search(r":\s+(.+?)(?:\.\s|\.$|$)", t)
            if not m or re.fullmatch(r"[\w' ]+ %s \d+" % MID, t.strip()):
                continue
            names = re.split(r",\s*|\s+and\s+", m.group(1))
            more = re.search(r"and (\d+) more", m.group(1))
            n += len([x for x in names if x and not re.fullmatch(r"\d+ more", x)]) + (int(more.group(1)) if more else 0)
    return n


def _hue(hx):
    r, g, b = [int(hx[i:i + 2], 16) / 255.0 for i in (0, 2, 4)]
    mx, mn = max(r, g, b), min(r, g, b)
    if mx - mn < 1e-6:
        return None, 0.0, mx
    if mx == r:
        h = (60 * ((g - b) / (mx - mn)) + 360) % 360
    elif mx == g:
        h = 60 * ((b - r) / (mx - mn)) + 120
    else:
        h = 60 * ((r - g) / (mx - mn)) + 240
    return h, (mx - mn) / mx, mx


DEATH_WORDS = re.compile(r"\b(deaths?|died|dead|dies|killed you|kill(ed)? you|DEATHS?)\b", re.I)
FIGURE = re.compile(r"^(you\s+)?\d+(\.\d+)?(\s+uses?)?$")


DD_GREENS = ("health", "longest", "on_track")


def colour_faults(tab, colours, pal, compared):
    """L8 on one tab: no green; gold only on a 'you' marker or figure
    outside the band on a compared row (never Build, Survival, Settings,
    never the lead's label); coral only on deaths; violet only on controls."""
    bad = []
    gold, coral, violet = pal.get("gold"), pal.get("coral"), pal.get("violet")
    for c in colours:
        hx = c["hex"]
        # task 12d (owner's brief, Dec 26): the cooldown timeline's colours
        # are its board's (look/screens/cooldowns-*.png): green active, on
        # time, a kill, a tank's covered hit; amber missed and late; coral
        # the death. harness_colours pins its five greens, harness_cdtimeline
        # what each one marks. Its widgets carry hsTag "cdtimeline".
        if c.get("ctx") == "cdtimeline":
            continue
        h, sat, val = _hue(hx)
        # the Deep dive cleanup (owner's brief, Dec 26): the drawings' own
        # greens, each marked with its reason (hindsightGreen) - health on a
        # last-hits bar, your longest pull, a chip that says on track - as
        # harness_colours allows them; any other green still fails
        if c.get("ctx", "").split(":", 1)[-1] in DD_GREENS and c.get("ctx", "").startswith("green:"):
            if h is not None and 75 <= h <= 165:
                continue
        what = c["text"][:60] or c["row"][:60] or c["ctx"]
        if h is not None and 75 <= h <= 165 and sat >= 0.35 and val >= 0.35:
            bad.append("green #%s on \"%s\"" % (hx, what))
        elif hx == gold:
            # fix2, ruling 13 D1: gold only on a row in the below or above
            # group (a bar's marker, or the row's figure), the lead card's
            # bar, and the legend's "a cast or more outside" swatch
            grp = c["ctx"].split(":", 1)[1] if ":" in c["ctx"] else None
            ok = tab in ("EXECUTION", "OVERVIEW") and compared and (
                c["ctx"].startswith("legend-outside")
                or (c["ctx"].startswith("barmark-outside") and grp in ("below", "above", "lead"))
                or (c["kind"] == "text" and c["ctx"].startswith("row:") and grp in ("below", "above")
                    and FIGURE.match(c["text"].strip())))
            if c["ctx"] == "leadlabel" or not ok:
                bad.append("gold #%s on \"%s\" (%s)" % (hx, what, c["ctx"]))
        elif hx == coral:
            ok = DEATH_WORDS.search(c["text"] or "") or (c["kind"] != "text" and (tab == "SURVIVAL" or DEATH_WORDS.search(c["row"])))
            if not ok:
                bad.append("coral #%s on \"%s\"" % (hx, what))
        elif hx == violet:
            if c["ctx"] != "control":
                bad.append("violet #%s on \"%s\" (not a control)" % (hx, what))
    return bad


def parse_rows(out, prefix="W"):
    rows = []
    pre = prefix + " "
    for line in out.splitlines():
        if line.startswith(pre):
            head, _, rest = line[len(pre):].partition(" || ")
            texts_s, _, cells_s = rest.partition(" || ")
            h = head.split(" ", 3)
            rows.append((h[0], h[1], int(h[2]), h[3] if len(h) > 3 else "-",
                         texts_s.split(" | "), [c for c in cells_s.split(" | ") if c]))
    return rows


def read_baseline(path):
    """spec_fixtures' 1.10.2 row ids (specsim.py --write-baseline on the
    1.10.2 addon): {fixture id: [(id, name)]}."""
    if not path or not os.path.exists(path):
        return None
    out = {}
    for line in open(path, encoding="utf-8"):
        if line.startswith("#"):
            continue                    # the Heroic baseline's header
        f = line.rstrip("\n").split(" ", 2)
        if len(f) == 3:
            out.setdefault(f[0], []).append((int(f[1]), f[2]))
        elif len(f) == 1 and f[0]:
            out.setdefault(f[0], [])
    return out


RELEASED = os.path.join(HERE, "released.txt")
REF = {"sha12": None, "heroic12": None}
_BASE = {}


def last_release(path=RELEASED):
    """(version, reference sha256) of the last release (released.txt's
    last line), or (None, None)."""
    try:
        lines = [l.split() for l in open(path, encoding="utf-8") if l.strip() and not l.startswith("#")]
    except OSError:
        return None, None
    return (lines[-1][0], lines[-1][1]) if lines else (None, None)


def reference_sha(specdata_path):
    """ReferenceMeta.sha256 as the SpecData.lua states it, or None."""
    try:
        with open(specdata_path, encoding="utf-8", errors="replace") as fh:
            head = fh.read(400000)
    except OSError:
        return None
    m = re.search(r'sha256\s*=\s*"([0-9a-f]{64})"', head)
    return m.group(1) if m else None


def baseline_path(sha12, release=None):
    """1.10.4, ruling 14.16a: the last released code's placed ids on THIS
    reference: specsim_rows-<release>-<sha12>.txt."""
    release = release or last_release()[0]
    return os.path.join(HERE, "records", "specsim_rows-%s-%s.txt" % (release, sha12))


def _baseline():
    """L6's baseline for the reference this run reads; {"__missing__":
    sha12} when there is none (L6 then fails, never passes)."""
    key = REF.get("sha12")
    if key not in _BASE:
        rel = last_release()[0]
        b = read_baseline(baseline_path(key, rel)) if key else None
        _BASE[key] = dict(b, __release__=rel) if b is not None else {"__missing__": key or "unknown"}
    return _BASE[key]


def heroic_baseline_path(sha12):
    """(owner, Dec 29) L6's baseline for a pull compared with HEROIC data: no
    released code has drawn Heroic data, so the rows the code drew when that
    data was committed (2.0, before its release) are the baseline, on this
    Heroic reference: specsim_rows-heroic-<sha12>.txt, its header dated."""
    return os.path.join(HERE, "records", "specsim_rows-heroic-%s.txt" % sha12)


def _heroic_baseline():
    key = REF.get("heroic12")
    k = "heroic:%s" % key
    if k not in _BASE:
        b = read_baseline(heroic_baseline_path(key)) if key else None
        _BASE[k] = dict(b, __release__="the Heroic baseline") if b is not None else {"__missing__": "heroic " + (key or "unknown")}
    return _BASE[k]


def compared_on(D):
    """The difficulty of the profile the pull was compared with, lower case
    ("mythic", "heroic"), from the guard facts; "" when there is none."""
    g = (D.get("guard") or [[]])[0]
    return (dict(zip(g[0::2], g[1::2])).get("refdiff") or "").lower()


def baseline_for(D):
    """L6's baseline for this pull: the Heroic one when it was compared with
    Heroic data, else the last release's (Mythic's reference)."""
    return _heroic_baseline() if compared_on(D) == "heroic" else _baseline()


def write_heroic_baseline(results, path, sha12):
    """Every Heroic-compared fixture's placed ids, under a dated header."""
    import datetime
    rows, n = [], 0
    for fx, _res, out, _f in results:
        _r, data, _w, _t = parse(out)
        D = {}
        for d in data:
            D.setdefault(d[0], []).append(d[1:])
        if compared_on(D) != "heroic":
            continue
        n += 1
        ids = [(d[1], d[3].replace("_", " ")) for d in data if d[0] == "place"]
        rows += ["%s %s %s" % (fx["id"], i, nm) for i, nm in ids] or [fx["id"]]
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("# HEROIC baseline for L6, written %s: the rows the code drew on the pulls compared\n"
                 "# with Heroic data %s, when that data was committed (no release had drawn it yet)\n"
                 % (datetime.date.today().isoformat(), sha12))
        for r in rows:
            fh.write(r + "\n")
    return n


def write_baseline(results, path):
    """Every fixture's placed ids, as L6 reads them."""
    with open(path, "w", encoding="utf-8") as fh:
        for fx, _res, out, _f in results:
            _r, data, _w, _t = parse(out)
            ids = [(d[1], d[3].replace("_", " ")) for d in data if d[0] == "place"]
            if not ids:
                fh.write("%s\n" % fx["id"])
            for i, nm in ids:
                fh.write("%s %s %s\n" % (fx["id"], i, nm))


def expect_check(fx, x, D, texts, out=""):
    """One set C expectation, decided from this fixture's own output (the
    ones that compare with the control are finished in compare_controls)."""
    name = (fx.get("extra", {}).get("perturb") or ["?"])[0]
    cid = "setC.%s" % name
    k, _, v = x.partition(" ")
    gr = D.get("gapref", [["none"]])[0]
    row = D.get("gaprow", [["0", "norange", ""]])[0]
    alltext = "\n".join(texts)
    g = D.get("guard", [[]])[0]
    facts = dict(zip(g[0::2], g[1::2]))
    if k in ("range", "toofew", "mismatch") and fx["diff"] not in (14, 15, 16, 17):
        return (cid, "INFO", "difficulty %d has no name in the stub (GetDifficultyInfo is not answered), "
                "so no gap row: predicted only" % fx["diff"])
    if k in ("range", "toofew", "mismatch") and facts.get("blended") == "yes":
        return (cid, "INFO", "mixed reference here: no gap row is drawn at all, so the guard cannot be reached")
    if k == "range":
        if facts.get("hasrange") != "yes":
            return (cid, "INFO", "this bucket carries no gap range, so the control cannot show one")
        ok = gr[0] == "row" and gr[2] == "range" and row[1] == "range"
        return (cid, "PASS" if ok else "FAIL", "every guard holds: range %s (addon %s)" % (row[1], " ".join(gr[:3])))
    if k == "below":
        band = {b[0]: b[1] for b in D.get("band", [])}
        if v not in band:
            # 1.10.4: the reference places the halved id elsewhere (on
            # c3c3707b4d9a, Mutilate 1329 is claimed "triggered" by its own
            # castLinks and 27576 is the compared row): no row to read
            pl = next((x[1] for x in D.get("place", []) if x[0] == v), None)
            return (cid + ".below", "INFO", "%s %s is not a compared row on this reference (placed %s)" % (
                v, fx["names"].get(int(v), ""), pl or "nowhere"))
        if band.get(v) == "nil":
            return (cid + ".below", "INFO", "%s %s: the reference records no spread for it, so no band" % (
                v, fx["names"].get(int(v), "")))
        return (cid + ".below", "PASS" if band.get(v) == "below" else "FAIL",
                "%s %s: band %s" % (v, fx["names"].get(int(v), ""), band.get(v)))
    if k == "leads" and False:
        g = D.get("guard", [[]])[0]
        facts = dict(zip(g[0::2], g[1::2]))
        firstx = next((f for f in D.get("execfinding", [])), None)
        if facts.get("blended") == "yes" or not D.get("rate") or (
                firstx and "not_compared" in firstx[3]):
            return (cid + ".leads", "INFO", "Execution is not compared on this fixture (%s)" % (
                firstx[3].replace("_", " ") if firstx else "mixed reference or no rows"))
        first = next((f for f in D.get("execfinding", [])), None)
        ok = first is not None and first[1] == v
        return (cid + ".leads", "PASS" if ok else "FAIL",
                "first Execution finding: %s" % (" ".join(first) if first else "none"))
    if k == "todeath":
        mins = float(D.get("mins", [["0"]])[0][0])
        ok = abs(mins - float(v) / 60.0) < 1e-3
        return (cid, "PASS" if ok else "FAIL", "rates over %.3f min, death at %s s" % (mins, v))
    if k == "bucket":
        b = D.get("bucket", [["-"]])[0]
        if b[0] != "split":
            return (cid, "INFO", "the reference here is not split by hero tree (%s)" % " ".join(b[3:]))
        return (cid, "PASS" if b[1] == v else "FAIL", "bucket's tree %s, swapped to %s (%s)" % (b[1], v, " ".join(b[4:])))
    if k == "toofew":
        g = D.get("guard", [[]])[0]
        facts = dict(zip(g[0::2], g[1::2]))
        if facts.get("hasrange") != "yes":
            return (cid, "INFO", "this bucket carries no gap range to give 9 logs (it reads: %s)" % (
                "Too few logs" if "Too few logs" in alltext else "no line"))
        ok = gr[0] == "row" and gr[2] == "few" and ("Too few logs to say (%s)." % v) in alltext and row[1] == "norange"
        return (cid, "PASS" if ok else "FAIL", "withheld %s; drawn line %s" % (
            gr[2] if len(gr) > 2 else gr, "present" if ("Too few logs to say (%s)" % v) in alltext else "absent"))
    if k == "mismatch":
        line = "top players' range is from %s kills" % v.capitalize()
        ok = gr[0] == "row" and gr[2] == "difficulty" and line in alltext and row[1] == "norange" \
            and float(gr[1]) >= 0 and int(row[0]) > 0
        return (cid, "PASS" if ok else "FAIL", "own figure %s, mismatch line %s, range %s" % (
            gr[1] if len(gr) > 1 else "-", "drawn" if line in alltext else "absent", row[1]))
    if k == "wcldrop":
        # DE1: the reference side reads this pull without the interrupt
        # (Warcraft Logs drops it); gaps.py must close the empower and
        # agree with the client, which did see it
        t_drop, sid = float(v.split()[0]), int(v.split()[1])
        life = [e for e in fx["ev"] if e["_t"] >= 0 and not (
            e["type"] == "empowerend" and abs(e["_t"] - t_drop) < 1e-6 and e["abilityGameID"] == sid)]
        secs = gaps.log_gaps(life, failed="log")["deadSeconds"]
        gs = D.get("gapsecs", [None])[0]
        if not gs:
            return (cid, "FAIL", "no gap figure")
        stop = float(gs[1])
        want, got = secs / (stop / 60), float(gs[0]) / (stop / 60)
        return (cid, "PASS" if abs(want - got) <= GAP_TOL else "FAIL",
                "client (saw the interrupt) %.2f s/min, gaps.py without it %.2f s/min" % (got, want))
    # ---- 1.10.3, ruling 9.1 L12 ----
    if k in ("notcompared", "compared"):
        exs = (D.get("execsum") or [["none"]])[0]
        G = parse_g(out)
        landed = bool(G.get("EXECUTION", {}).get("landed"))
        want_w = float(v.split()[1])
        if exs[0] == "none":
            return (cid, _st(False, landed), "no NS.ExecutionSummary")
        got_w = float(exs[7])
        if k == "notcompared":
            bars = len(G.get("EXECUTION", {}).get("bar", []))
            ok = exs[0] == "notCompared" and exs[1] == "E6" and abs(got_w - want_w) < 0.01 and bars == 0
            return (cid, _st(ok, landed), "state %s %s, window %.3f s (want not compared, E6, %.3f s), %d bars" % (
                exs[0], exs[1], got_w, want_w, bars))
        ctx = dict(zip((D.get("lctx") or [[]])[0][0::2], (D.get("lctx") or [[]])[0][1::2]))
        if ctx.get("blended") == "yes" or ctx.get("castSamples") in (None, "nil") or float(ctx.get("castSamples", 0)) < 10 \
                or ctx.get("identityGap") not in (None, "nil") or ctx.get("warnEncounter") == "yes" or ctx.get("belowMax") == "yes":
            return (cid, "INFO", "not compared for another reason on this base (%s %s)" % (exs[0], exs[1]))
        ok = exs[0] == "compared" and abs(got_w - want_w) < 0.01
        return (cid, _st(ok, landed), "state %s %s, window %.3f s (want compared, %.3f s)" % (exs[0], exs[1], got_w, want_w))
    if k == "notlead":
        exs = (D.get("execsum") or [["none"]])[0]
        seam = (D.get("seam") or [["-", "none"]])[0]
        landed = bool(parse_g(out).get("EXECUTION", {}).get("landed"))
        if seam[1] == "none":
            return (cid, "INFO", "the control has no leading row to narrow (%s)" % (exs[1] if len(exs) > 1 else "-"))
        ok = exs[0] != "none" and exs[2] != seam[1]
        return (cid, _st(ok, landed), "narrowed %s; the lead is now %s %s" % (seam[1], exs[1] if len(exs) > 1 else "-",
                                                                             exs[2] if len(exs) > 2 else "-"))
    if k in ("leadsame", "drawnsame", "pullcounts"):
        return (cid, "INFO", "decided against the control")
    if k == "leads":
        return (cid + ".leads", "INFO", "decided against the control")
    if k in ("gaprise", "countsequal", "filtered"):
        if k == "filtered":
            fl = D.get("filtered", [[""]])[0]
            got = dict(t.split(":") for t in (fl[0].split(",") if fl and fl[0] else []))
            return (cid + ".filtered", "PASS" if v in got else "FAIL",
                    "p.filtered %s" % (("has " + v) if v in got else "lacks " + v))
        return (cid, "INFO", "decided against the control")
    return (cid, "FAIL", "unknown expectation " + x)


def compare_controls(results):
    """C2 and C3 against C0 of the same base."""
    by = {}
    for fx, res, out, _f3 in results:
        if fx.get("set") == "C":
            by[(fx["extra"].get("base", ["?"])[0], fx["extra"].get("perturb", ["?"])[0])] = (fx, res, out)
    for (base, name), (fx, res, out) in by.items():
        c0 = by.get((base, "C0"))
        if name in ("C12a", "C12b", "C13", "C14") and c0:
            res.extend(compare_l12(fx, out, c0[0], c0[2], name))
            continue
        if name not in ("C1", "C2", "C3") or not c0:
            continue
        _r, data, _w, _t = parse(out)
        _r0, data0, _w0, _t0 = parse(c0[2])
        D = {}
        for d in data:
            D.setdefault(d[0], []).append(d[1:])
        D0 = {}
        for d in data0:
            D0.setdefault(d[0], []).append(d[1:])
        if name == "C1":
            # Ruling 7.3: "its row reads below and leads Execution". Amended
            # to what Priorities can promise: it leads, unless the control's
            # own lead (a larger shortfall that halving cannot outrank) still
            # leads and the halved ability is listed as a finding too.
            top = next((x.split()[1] for x in fx["extra"]["expect"] if x.startswith("leads")), None)
            f1 = [f for f in D.get("execfinding", [])]
            f0 = [f for f in D0.get("execfinding", [])]
            g = D.get("guard", [[]])[0]
            facts = dict(zip(g[0::2], g[1::2]))
            es = (D.get("execsum") or [["none"]])[0]
            if facts.get("blended") == "yes" or not D.get("rate") or (f1 and "not_compared" in f1[0][3]) \
                    or es[0] == "notCompared":
                res.append(("setC.C1.leads", "INFO", "Execution is not compared on this fixture"))
                continue
            # a band of nil is a row of yours the reference has no rate for
            # (Dec 28: today's top Guardians on Nek'zali don't cast Moonfire):
            # shown, never compared, so no more a compared row than a missing one
            if top not in {b[0] for b in D.get("band", []) if len(b) > 1 and b[1] not in ("nil", "-", None)}:
                pl = next((x[1] for x in D.get("place", []) if x[0] == top), None)
                res.append(("setC.C1.leads", "INFO", "halved %s is not a compared row on this reference (placed %s)" % (
                    top, pl or "nowhere")))
                continue
            kind = {b[0]: (b[2] if len(b) > 2 else "-") for b in D.get("band", [])}.get(top)
            if kind not in ("deviation", None, "-", "nil"):
                res.append(("setC.C1.leads", "INFO", "halved %s reads %s but is '%s' (a wide or fight-decided "
                            "spread), which Priorities never raises as a finding" % (
                                top, {b[0]: b[1] for b in D.get("band", [])}.get(top), kind)))
                continue
            leads = bool(f1) and f1[0][1] == top
            keep = {r[0] for r in D.get("ratekeep", [])}
            kept = bool(f1) and bool(f0) and f1[0][3] == f0[0][3] and (
                any(f[1] == top for f in f1) or top in keep)
            res.append(("setC.C1.leads", "PASS" if leads or kept else "FAIL",
                        "first Execution finding %s; the control's %s; halved %s %s" % (
                            f1[0][3] if f1 else "none", f0[0][3] if f0 else "none", top,
                            "leads" if leads else ("a kept deviation under the control's larger lead" if kept else "neither leads nor is a kept deviation"))))
        elif name == "C2":
            g0, g1 = D0.get("gapsecs", [None])[0], D.get("gapsecs", [None])[0]
            if not (g0 and g1):
                res.append(("setC.C2", "FAIL", "no gap figure"))
                continue
            s0, st0 = float(g0[0]), float(g0[1])
            s1, st1 = float(g1[0]), float(g1[1])
            want = (s0 + 10.0) / ((st0 + 10.0) / 60.0)
            got = s1 / (st1 / 60.0)
            res.append(("setC.C2", "PASS" if abs(want - got) <= GAP_TOL else "FAIL",
                        "figure %.2f s/min; control %.2f s + 10 s over %.2f min = %.2f" % (got, s0, (st0 + 10) / 60, want)))
        else:
            c_0 = sorted(tuple(c) for c in D0.get("count", []))
            c_1 = sorted(tuple(c) for c in D.get("count", []))
            res.append(("setC.C3", "PASS" if c_0 == c_1 else "FAIL",
                        "counts %s the control's (J1)" % ("equal" if c_0 == c_1 else "differ from")))


_SC = r"in (?P<n>\d+) (?:(?:Mythic|Heroic|Normal|Raid Finder) )?pulls? on this boss"
SURV_COUNT = (re.compile(r"(?P<d>\d+) deaths? " + _SC),
              re.compile(r"No deaths " + _SC),
              re.compile(r"has killed you \d+ times " + _SC))


def surv_counts_of(sen):
    """(pulls, deaths) from a Survival lead, {D} or not (ruling 13 D3)."""
    for rx in SURV_COUNT:
        m = rx.search(sen)
        if m:
            gd = m.groupdict()
            return int(gd["n"]), int(gd.get("d") or 0)
    return None


def _surv_counts(out):
    """(pulls, deaths) as Survival's lead states them, or None. CHANGED (the
    Deep dive cleanup): Stay Alive's top line states them now."""
    for line in out.splitlines():
        if line.startswith("G SURVIVAL ddtop "):
            m = re.match(r"(?P<d>\d+) deaths? in (?P<n>\d+) (?:(?:Mythic|Heroic|Normal|Raid Finder) )?pulls?\b",
                         line.partition(" || ")[2])
            if m:
                return int(m.group("n")), int(m.group("d"))
    for line in out.splitlines():
        if line.startswith("G SURVIVAL lead "):
            sen = line.partition(" || ")[2].split(" || ")[0]
            got = surv_counts_of(sen)
            if got:
                return got
    return None


def compare_l12(fx, out, fx0, out0, name):
    """Ruling 9.1 L12, against the control C0 of the same base."""
    _r, data, _w, texts = parse(out)
    _r0, data0, _w0, texts0 = parse(out0)
    D, D0 = {}, {}
    for d in data:
        D.setdefault(d[0], []).append(d[1:])
    for d in data0:
        D0.setdefault(d[0], []).append(d[1:])
    G = parse_g(out)
    cid = "setC.%s" % name
    x = next((e for e in fx["extra"].get("expect", []) if e.split()[0] in ("leadsame", "drawnsame", "pullcounts")), "")
    if name in ("C12a", "C12b"):
        sid = x.split()[2] if len(x.split()) > 2 else "?"
        e, e0 = (D.get("execsum") or [["none"]])[0], (D0.get("execsum") or [["none"]])[0]
        landed = bool(G.get("EXECUTION", {}).get("landed"))
        if e0[0] == "none" or e[0] == "none":
            return [(cid, _st(False, landed), "no NS.ExecutionSummary")]
        if e0[2] == sid:
            return [(cid, "INFO", "the control's own lead is %s, the ability moved one cast" % sid)]
        # (owner, Dec 29) the same when the ability is the control's only row
        # outside top players' range: moving it changes the counts the lead
        # states ("1 below" to "nothing outside"), as moving the lead would
        out_rows = {m.group(1) for m in re.finditer(r"^G EXECUTION xrow -?\d+ (\d+) (?:below|above) ", out0, re.M)}
        if e0[0] == "compared" and int(e0[3]) + int(e0[4]) == 1 and out_rows == {sid}:
            return [(cid, "INFO", "the control's only row outside top players' range is %s, the ability moved one cast" % sid)]
        ok = (e[1], e[2]) == (e0[1], e0[2])
        return [(cid, _st(ok, landed), "lead %s %s; the control's %s %s (%s one cast %s its band)" % (
            e[1], e[2], e0[1], e0[2], sid, "above" if name == "C12a" else "after the cast was removed, the same")) ]
    if name == "C13":
        probe = bool(G.get("OVERVIEW", {}).get("probe", {}).get("pullsave"))
        a = [t for t in texts]
        b = [t for t in texts0]
        diff = next(((u, v) for u, v in zip(a, b) if u != v), None) or ((a[len(b)], "") if len(a) > len(b) else
                                                                     ("", b[len(a)]) if len(b) > len(a) else None)
        ok = a == b
        return [(cid, _st(ok, probe), "everything drawn equals the control's" if ok else
                 "first difference: \"%s\" (control \"%s\")%s" % (diff[0][:70], diff[1][:70],
                                                                  "" if probe else " (awaiting B8: EndPull still saves a 0 s pull)"))]
    if name == "C14":
        c, c0 = _surv_counts(out), _surv_counts(out0)
        landed = bool(G.get("SURVIVAL", {}).get("landed"))
        if c is None or c0 is None:
            return [(cid, _st(False, landed), "Survival's lead states no pull and death count%s" % (
                "" if landed else " (awaiting B7)"))]
        ok = c == (c0[0] + 1, c0[1] + 1)
        return [(cid, _st(ok, landed), "pulls %d deaths %d; the control's %d and %d" % (c + c0))]
    return []


def _dedup_equal(exp, got):
    """The recorder keeps a same-id repeat inside 0.15 s once (NoteCast)."""
    out, last = [], None
    for sid, t in sorted(exp, key=lambda x: x[1]):
        if last and last[0] == sid and t - last[1] < DEDUP + 0.05:
            continue
        out.append((sid, t))
        last = (sid, t)
    return sorted(x[0] for x in out) == sorted(x[0] for x in got)


def run(addon, fdir, jobs, only=None, sets=("A", "C"), cmd=None):
    cmd = cmd or lua_cmd()
    sha = reference_sha(os.path.join(addon, "SpecData.lua"))
    REF["sha12"] = sha[:12] if sha else None
    hsha = reference_sha(os.path.join(addon, "SpecData_Heroic.lua"))
    REF["heroic12"] = hsha[:12] if hsha else None
    work = workspace(addon)
    items = read_items(fdir)
    fixtures = []
    for s in sets:
        d = os.path.join(fdir, s)
        if os.path.isdir(d):
            for f in sorted(os.listdir(d)):
                if f.endswith(".fix") and (not only or any(o in f for o in only.split(","))):
                    fixtures.append(read_fixture(os.path.join(d, f)))
    try:
        par = replay_parity(cmd, work, [fx for fx in fixtures if fx.get("set") == "A"])
        with ThreadPoolExecutor(max_workers=jobs) as ex:
            outs = list(ex.map(lambda fx: run_one(cmd, work, fx["path"], fdir), fixtures))
            pouts = list(ex.map(lambda fx: run_one(cmd, work, fx["path"], fdir, "parity")
                                if fx.get("set") == "A" else "", fixtures))
    finally:
        shutil.rmtree(work, ignore_errors=True)
    results = []
    for fx, out, pout in zip(fixtures, outs, pouts):
        m = re.search(r"PARITY (\d+) ([\d.]+)", pout)
        mine = (int(m.group(1)), float(m.group(2))) if m else None
        rp = par.get(fx["id"])
        res, f3 = checks_for(fx, out, items, None)
        if fx.get("set") != "A":
            pass
        elif mine and rp:
            same = mine[0] == rp[0] and abs(mine[1] - rp[1]) <= 0.02     # float clocks 11 s apart
            res.append(("execution.mapping_parity", "PASS" if same else "FAIL",
                        "specsim %d gaps %.2f s, replay_gaps.lua %d gaps %.2f s" % (mine + rp)))
        else:
            res.append(("execution.mapping_parity", "FAIL", "no parity output (%s / %s)" % (mine, rp)))
        results.append((fx, res, out, f3))
    return results


def _template(row):
    t = re.sub(r"\d+(\.\d+)?", "N", row)
    t = re.sub(r"^BUILD: [^|]+ \| N of N", "BUILD: <talent> | N of N", t)
    t = re.sub(r"^BUILD: [A-Z' -]+ \| [A-Z' -]+(\s+N%)? \| [A-Z' -]+ \|.*", "BUILD: <CLASS> | <HERO> | <SPEC> | N% ... (tree share labels)", t)
    t = re.sub(r"^BUILD: N more: .*", "BUILD: N more: <talent> (N of N), ...", t)
    t = re.sub(r"^OVERVIEW: [^|]+ \| N/N skip", "OVERVIEW: <talent> | N/N skip", t)
    return t


def headline(ns, nfx, sp, failed, awaiting):
    """The line the gate reads. "all pass" only with no failing check and
    no check awaiting A's or B's work (1.10.3): awaiting is never a pass."""
    return "per-spec simulation: %d of 40 specs, %d fixtures, %s" % (
        ns, nfx, "all pass" if sp == ns and not failed and not awaiting else "%d of %d specs pass" % (sp, ns))


def calibration_status(cache_dir=None):
    """Set B (ruling 7.3): leave-one-out calibration from the build cache's
    per-log lifecycle (the data engineer's hook: blueprint_fetch's
    encode_life rows, stored by a --fresh build). Never counted as passed:
    it reports what the cache holds and that calibration is not run."""
    import glob as _glob
    import json as _json
    try:
        import blueprint_fetch as bf
    except Exception as e:                                    # noqa: BLE001
        return "unavailable", "calibration (set B) NOT run: blueprint_fetch unreadable (%s)" % type(e).__name__
    cache_dir = cache_dir or os.environ.get("BLUEPRINT_CACHE") or str(bf.CACHE)
    builds = sorted(_glob.glob(os.path.join(cache_dir, "build_*.json")), key=os.path.getmtime)
    if not builds:
        return "nocache", "calibration (set B) NOT run: needs --fresh build cache (no build cache in %s)" % cache_dir
    try:
        with open(builds[-1], encoding="utf-8") as fh:
            bundle = _json.load(fh)
        rows, _bare = bf._cast_log_rows(bundle.get("bundle", bundle) if isinstance(bundle, dict) else {})
    except Exception as e:                                    # noqa: BLE001
        return "unreadable", "calibration (set B) NOT run: %s unreadable (%s)" % (os.path.basename(builds[-1]), type(e).__name__)
    with_life = sum(1 for r in rows if isinstance(r.get("life"), dict) and r["life"].get("v") == 1)
    if not with_life:
        return "old", ("calibration (set B) NOT run: needs --fresh build cache (%d cached cast logs, none carry "
                       "their lifecycle)" % len(rows))
    return "ready", ("calibration (set B) NOT run in this run: %d of %d cached cast logs carry their lifecycle; "
                     "py specsim.py <addon> --calibration replays them (ruling 14.17)" % (with_life, len(rows)))


def summarise(results, fdir):
    summarise.awaiting = {}
    lines = []
    specs = {}
    for fx, res, _out, _f3 in results:
        specs.setdefault(fx["key"], []).append((fx, res))
    all_keys = ["%s:%s" % v for _k, v in sorted(trait_data.SPEC_ID_NAMES.items())]
    passed_specs, failed_checks = 0, {}
    for fx, res, _out, _f3 in results:
        for cid, st, det in res:
            if st == "FAIL":
                failed_checks.setdefault(cid, []).append((fx["id"], det))
            elif st == "AWAIT":
                summarise.awaiting.setdefault(cid, []).append((fx["id"], det))
    for key in all_keys:
        rs = specs.get(key)
        if not rs:
            lines.append("not simulated  %s" % key)
            continue
        st = {}
        for fx, res in rs:
            for cid, s, _ in res:
                st[s] = st.get(s, 0) + 1
        ok = st.get("FAIL", 0) == 0 and st.get("AWAIT", 0) == 0
        passed_specs += ok
        label = "pass" if ok else ("FAIL" if st.get("FAIL", 0) else "AWAIT A/B")
        lines.append("%-14s %-28s %d fixtures  %s" % (label, key, len(rs),
                                                    "  ".join("%s %d" % (k, st[k]) for k in STATUSES if k in st)))
    return passed_specs, len(specs), lines, failed_checks


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("addon")
    ap.add_argument("--fixtures", default=FIXTURES)
    ap.add_argument("--jobs", type=int, default=max(1, min(8, os.cpu_count() or 1)))
    ap.add_argument("--only")
    ap.add_argument("--out", help="write the full per-fixture report here")
    ap.add_argument("--repeat", action="store_true", help="run everything twice and require identical output")
    ap.add_argument("--repeat-sample", action="store_true",
                    help="run one set A fixture per spec a second time and require identical output")
    ap.add_argument("--repeat-set-a", action="store_true",
                    help="as --repeat-sample, and the Lua 5.4 double run covers EVERY set A fixture (ruling "
                         "14.16d: the gate passes it when the package's reference is new)")
    ap.add_argument("--calibration", nargs="?", const="", default=None, metavar="CACHE_DIR",
                    help="set B (ruling 14.17): replay the build cache's top players' logs against a reference "
                         "without them; with no folder, BLUEPRINT_CACHE or the generator's cache")
    ap.add_argument("--calibration-full", action="store_true", help="set B over every usable log, not 10 per "
                    "(spec, encounter)")
    ap.add_argument("--write-baseline", metavar="PATH",
                    help="run the given (1.10.2) addon and write every fixture's placed ids, for L6's 'nothing removed'")
    ap.add_argument("--write-heroic-baseline", action="store_true",
                    help="run this addon and write the Heroic-compared fixtures' placed ids to "
                         "records/specsim_rows-heroic-<sha12>.txt, L6's baseline on Heroic data")
    a = ap.parse_args(argv)
    if a.write_heroic_baseline:
        results = run(a.addon, a.fixtures, a.jobs, a.only)
        if not REF.get("heroic12"):
            print("no SpecData_Heroic.lua with a sha256 in %s" % a.addon)
            return 1
        path = heroic_baseline_path(REF["heroic12"])
        n = write_heroic_baseline(results, path, REF["heroic12"])
        print("wrote %s: %d fixtures" % (path, n))
        return 0
    if a.repeat_set_a:
        a.repeat_sample = True
    if a.write_baseline:
        results = run(a.addon, a.fixtures, a.jobs, a.only)
        write_baseline(results, a.write_baseline)
        print("wrote %s: %d fixtures" % (a.write_baseline, len(results)))
        return 0
    if a.calibration is not None:
        # 1.10.4, ruling 14.17: set B, run
        import calibration
        try:
            import blueprint_fetch as bf
            default = str(bf.CACHE)
        except Exception:                                    # noqa: BLE001
            default = None
        cache = a.calibration or os.environ.get("BLUEPRINT_CACHE") or default
        st, line, worst, block, adv = calibration.calibrate(a.addon, cache, a.jobs, a.calibration_full, a.fixtures)
        print(line)
        for w in worst:
            print(w)
        for b in block:
            print("  block: " + b)
        for x in adv:
            print("  advisory: " + x)
        return 0 if st == "PASS" else 1
    t0 = time.time()
    results = run(a.addon, a.fixtures, a.jobs, a.only)
    compare_controls(results)
    report = []
    for fx, res, out, f3 in results:
        report.append("== %s  %s  hero %s  %s  %s" % (fx["id"], fx["key"], fx.get("hero"), fx["diff"],
                                                     "kill" if fx["kill"] else "wipe"))
        for cid, st, det in res:
            report.append("  %-5s %-34s %s" % (st, cid, det))
        for x in f3[1:]:
            report.append("        rule3: %s" % x)
    digest = hashlib.sha256("\n".join(o for _f, _r, o, _ in results).encode()).hexdigest()[:16]
    rep_ok = None
    if a.repeat_sample:
        firsts = {}
        for fx, _r, out, _f in results:
            if fx.get("set") == "A" and fx["key"] not in firsts:
                firsts[fx["key"]] = (fx, out)
        names = ",".join(os.path.basename(fx["path"]) for fx, _o in firsts.values())
        again = {fx["id"]: out for fx, _r, out, _f in run(a.addon, a.fixtures, a.jobs, names, sets=("A",))}
        diff = [fx["id"] for fx, out in firsts.values() if again.get(fx["id"]) != out]
        rep_ok = not diff
        digest = "one set A fixture per spec re-run, %d fixtures%s" % (
            len(firsts), (", differ: " + ", ".join(diff[:3])) if diff else "")
    rep54 = None
    if a.repeat_sample or a.repeat:
        # 1.10.3 T7 (ruling 9.2): the second run, under Lua 5.4. The owner's
        # PC has only 5.4; the game runs 5.1, where the same order falls out
        # of the same session, but not of the next one. Two runs under 5.4
        # are compared with each other, never with the 5.1 run.
        c54 = lua54_cmd()
        if c54 is None:
            rep54 = "second run under Lua 5.4 NOT run: no Lua 5.4 found here"
        else:
            firsts54 = {}
            for fx, _r, _out, _f in results:
                if fx.get("set") == "A" and (a.repeat_set_a or fx["key"] not in firsts54):
                    firsts54[fx["id"] if a.repeat_set_a else fx["key"]] = fx
            names = ",".join(os.path.basename(fx["path"]) for fx in firsts54.values())
            if not names:
                rep54 = "second run under Lua 5.4 NOT run: no set A fixture in this run"
            else:
                r1 = {fx["id"]: out for fx, _r, out, _f in run(a.addon, a.fixtures, a.jobs, names, sets=("A",), cmd=c54)}
                r2 = {fx["id"]: out for fx, _r, out, _f in run(a.addon, a.fixtures, a.jobs, names, sets=("A",), cmd=c54)}
                diffs = [(i, run_difference(r1[i], r2.get(i, ""))) for i in sorted(r1)]
                diffs = [(i, d) for i, d in diffs if d]
                rep54 = "second run identical under Lua 5.4: %s (%s run twice, %d fixtures%s)" % (
                    "yes" if not diffs else "NO", "every set A fixture" if a.repeat_set_a else "one set A fixture per spec",
                    len(r1),
                    "" if not diffs else "; %d differ, %d in order only, e.g. %s: %s" % (
                        len(diffs), sum(1 for _i, d in diffs if d[0] == "order"), diffs[0][0], diffs[0][1][1][:140]))
    if a.repeat:
        again = run(a.addon, a.fixtures, a.jobs, a.only)
        compare_controls(again)
        d2 = hashlib.sha256("\n".join(o for _f, _r, o, _ in again).encode()).hexdigest()[:16]
        rep_ok = d2 == digest
        digest = "whole run, sha256 %s" % digest
    sp, ns, lines, failed = summarise(results, a.fixtures)
    nfx = len(results)
    awaiting = summarise.awaiting
    head = [headline(ns, nfx, sp, failed, awaiting)]
    # 1.10.3: what passes now, what fails now, and what awaits A's or B's
    # work (a check on a tab whose file does not call T.LeadCard yet, or
    # on B8's recorder change). Awaiting is never a pass.
    nchk = {"PASS": 0, "FAIL": 0, "AWAIT": 0, "INFO": 0, "PEND": 0}
    for _fx, res, _o, _f in results:
        for _c, st, _d in res:
            nchk[st] = nchk.get(st, 0) + 1
    head.append("checks: %d pass now, %d fail now, %d awaiting A/B (%d checks), %d info" % (
        nchk["PASS"], nchk["FAIL"], nchk["AWAIT"], len(awaiting), nchk["INFO"]))
    if rep_ok is not None:
        head.append("second run identical: %s (%s)" % ("yes" if rep_ok else "NO", digest))
    if rep54:
        head.append(rep54)
    head.append("runtime %.0f s" % (time.time() - t0))
    head.append(calibration_status()[1])
    tmpl = {}
    for _fx, _res, _out, f3 in results:
        for x in set(_template(y) for y in f3):
            tmpl[x] = tmpl.get(x, 0) + 1
    lines += ["", "rule 3, distinct rows without unit or comparison (fixtures):"] + \
        ["  %3d  %s" % (n, t) for t, n in sorted(tmpl.items(), key=lambda kv: (-kv[1], kv[0]))]
    text = "\n".join(head + lines + ["", "awaiting A/B:"] +
                     ["  %-34s %3d fixtures, e.g. %s: %s" % (c, len(v), v[0][0], v[0][1][:150])
                      for c, v in sorted(awaiting.items())] + ["", "failing checks:"] +
                     ["  %-34s %3d fixtures, e.g. %s: %s" % (c, len(v), v[0][0], v[0][1][:150])
                      for c, v in sorted(failed.items())])
    print(text)
    if a.out:
        with open(a.out, "w", encoding="utf-8") as fh:
            fh.write(text + "\n\n" + "\n".join(report) + "\n")
    return 0 if (sp == ns and not failed and not awaiting and rep_ok is not False and not (rep54 and ": NO" in rep54)) else 1


if __name__ == "__main__":
    sys.exit(main())
