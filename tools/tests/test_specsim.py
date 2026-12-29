#!/usr/bin/env python3
"""specsim.py's independent recount and its readers (roadmap 1.14).

The harness is only as good as the arithmetic it compares the addon with,
so that arithmetic is tested here on hand-written fixtures whose answers
are worked out by hand: which casts the recorder keeps, the gap figure to
the first death, the X1 guard order, the rule-3 row reader, and set B's
state from a build cache.
"""
import json
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import specsim  # noqa: E402

failed = 0


def check(name, cond, got=None):
    global failed
    if cond:
        print("  ok    " + name)
    else:
        failed += 1
        print("  FAIL  %s%s" % (name, "" if got is None else "  (got %r)" % (got,)))


def fx_of(events, deaths=(), dur=100.0, nocast=(), diff=15, kill=True):
    return {"ev": [{"_t": t, "type": k, "abilityGameID": s, "interrupted": False} for t, k, s in events],
            "deaths": list(deaths), "res": [], "dur": dur, "nocast": set(nocast), "diff": diff,
            "kill": kill, "names": {}}


def test_presses():
    print("the recorder's presses, recounted")
    fx = fx_of([(-12.0, "cast", 1), (-5.0, "cast", 2),            # outside / inside the 10 s ring
                (1.0, "cast", 3), (1.1, "cast", 3),               # a repeat inside 0.15 s: once
                (2.0, "cast", 3), (2.15, "cast", 3),              # on the boundary: ambiguous
                (3.0, "empowerstart", 4), (3.0, "cast", 4), (3.5, "cast", 4), (4.0, "empowerend", 4),
                (5.0, "cast", 9), (6.0, "cast", 7), (50.0, "cast", 3)], nocast=[7])
    p, used, amb = specsim.recount_presses(fx, {9}, 40.0)
    ids = [s for _t, s in p]
    check("pre-pull inside the ring counts, outside does not", 2 in ids and 1 not in ids, ids)
    check("a same-id repeat inside 0.15 s counts once", ids.count(3) == 3, ids)
    check("the 0.15 s boundary is reported as ambiguous", amb == 1, amb)
    check("one count per empower of the same spell", ids.count(4) == 1, ids)
    check("an item use is kept apart", used == [(5.0, 9)] and 9 not in ids, used)
    check("an id the client cannot press is left out", 7 not in ids, ids)
    check("nothing at or after the first death", 50.0 not in [t for t, _s in p])


def test_gap():
    print("the gap figure, gaps.py to the first death")
    fx = fx_of([(-0.5, "cast", 1), (2.3, "cast", 1), (12.3, "cast", 1), (13.0, "cast", 1)], dur=60.0)
    secs, stop = specsim.recount_gap(fx)
    # the counter opens with the pull: 0 to 2.3 is a gap (a pre-pull GCD
    # is not carried in, as the reference's fight events carry none), then 3.3 to 12.3
    check("whole pull: 2.3 + 9.0, nothing from before the pull", (secs, stop) == (11.3, 60.0), (secs, stop))
    fx = fx_of([(0.5, "cast", 1), (10.5, "cast", 1), (20.0, "cast", 1), (40.0, "cast", 1)],
               deaths=[30.0], dur=60.0)
    secs, stop = specsim.recount_gap(fx)
    # 1.5 to 10.5 (9.0), 11.5 to 20.0 (8.5), 21.0 to the death at 30 (9.0); the 40 s cast is after it
    check("the death closes the gap open at it: 9.0 + 8.5 + 9.0", (secs, stop) == (26.5, 30.0), (secs, stop))


def test_guards():
    print("X1's guards, in GapReference's order")
    base = {"listed": "yes", "refdiff": "heroic", "n": "20", "version": "2", "hasrange": "yes",
            "blended": "no", "mode": "hero"}
    fx = fx_of([], dur=120.0)
    check("every guard holds: the range", specsim.expected_guard(fx, dict(base)) is None)
    check("unlisted", specsim.expected_guard(fx, dict(base, listed="no")) == "unlisted")
    check("difficulty", specsim.expected_guard(fx, dict(base, refdiff="mythic")) == "difficulty")
    check("outcome", specsim.expected_guard(fx_of([], dur=120.0, kill=False), dict(base)) == "outcome")
    check("few under 10 logs", specsim.expected_guard(fx, dict(base, n="9")) == "few")
    check("version below 2", specsim.expected_guard(fx, dict(base, version="nil")) == "version")
    check("difficulty before outcome", specsim.expected_guard(
        fx_of([], dur=120.0, kill=False), dict(base, refdiff="mythic")) == "difficulty")
    check("under 30 s to the death: no row", specsim.expected_guard(
        fx_of([], deaths=[20.0], dur=120.0), dict(base)) == "norow")


def test_rule3():
    print("rule 3, read from the row structure")
    rows = [("EXECUTION", "cells", 10, "CAST RATES", ["ABILITY", "YOURS", "REFERENCE"], ["ABILITY"]),
            ("EXECUTION", "cells", 30, "CAST RATES", ["Echo", "8.3", "11.2"], ["Echo"]),
            ("EXECUTION", "row", 60, "CASTING GAPS", ["Time in gaps over 2s, a minute", "9.7s Heroic"], []),
            ("EXECUTION", "row", 84, "CASTING GAPS", ["I don't know how this compares: ..."], []),
            ("EXECUTION", "row", 120, "THE EVIDENCE", ["Gaps over 2s in 213s", "1"], []),
            ("SETTINGS", "row", 10, "DATA", ["Addon version", "1.10.2"], []),
            ("EXECUTION", "row", 150, "CAST RATES", ["BELOW THEIR RANGE  ·  3"], []),
            ("EXECUTION", "frame", 170, "THE EVIDENCE", ["SPELL MIX", "Nothing meaningfully different", "1 cast log  ·  thin sample"], [])]
    fails, _ex, _own = specsim.rule3(rows)
    check("a cell row takes its unit and comparison from its column header", not any("Echo" in f for f in fails), fails)
    check("a figure with its 'I don't know' note under it passes", not any("9.7s" in f for f in fails), fails)
    check("a figure with no comparison fails", any("Gaps over 2s in" in f for f in fails), fails)
    check("Settings provenance and group counts are not measurements",
          not any("1.10.2" in f or "BELOW" in f for f in fails), fails)
    check("the reference's own sample size is not a measurement, singular too",
          not any("SPELL MIX" in f for f in fails), fails)


def test_fixture_tags():
    print("fixture event markers (judge 3f): predicted is not interrupted")
    tmp = tempfile.mkdtemp(prefix="specsim_fx_")
    try:
        p = os.path.join(tmp, "x.fix")
        with open(p, "w") as fh:
            fh.write("FIXTURE x\nspec 262 Shaman:Elemental\ndur 60.000\n"
                     "ev 1.000 begincast 5\nev 1.999 castfailed 5 predicted\n"
                     "ev 3.000 empowerstart 7\nev 3.400 empowerend 7 interrupted\nend\n")
        ev = specsim.read_fixture(p)["ev"]
        check("a predicted failure is read as predicted, not interrupted",
              ev[1]["predicted"] is True and ev[1]["interrupted"] is False, ev[1])
        check("an interrupted empower end is still interrupted", ev[3]["interrupted"] is True
              and not ev[3]["predicted"], ev[3])
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def test_rule3_tree_legend():
    # judge 1.10.2 item 5: the tree's share labels pass only beside a legend
    # row in the same tree section that names the "%"
    print("rule 3: the talent tree's % labels and their legend (item 5)")
    tree = ("BUILD", "frame", 330, "TALENT TREE", ["SHAMAN", "FARSEER", "ELEMENTAL", "68%", "64%"], [])
    legend = ("BUILD", "row", 302, "TALENT TREE", ["BLUE RING = they take it, you don't     SOLID = you both take it"
                                                   "     % = share of the 25 top players who take it"], [])
    bare = ("BUILD", "row", 302, "TALENT TREE", ["BLUE RING = they take it, you don't     SOLID = you both take it"], [])
    f, _e, _o = specsim.rule3([legend, tree])
    check("with the legend naming %: the tree labels pass", not any("68%" in x for x in f), f)
    f, _e, _o = specsim.rule3([bare, tree])
    check("without it: they fail", any("68%" in x for x in f), f)
    other = ("BUILD", "row", 990, "YOUR UNIQUE CHOICES", ["Windveil", "60%"], [])
    f, _e, _o = specsim.rule3([legend, tree, other])
    check("the legend speaks for its own section only", any("Windveil" in x for x in f), f)
    # judge item 12: the SEQUENCE PATTERNS basis names the reference's own sample, singular too
    f, _e, _o = specsim.rule3([("EXECUTION", "row", 600, "SEQUENCE PATTERNS",
                                ["Share of casts, pooled across 1 top player's cast log."], [])])
    check("'pooled across 1 top player's cast log' is the reference's sample size", f == [], f)
    # judge item 1: TONIGHT's "Last pull" row is the pull's own length, an identifier
    f, _e, _o = specsim.rule3([("OVERVIEW", "row", 40, "TONIGHT", ["Last pull", "3:39"], [])])
    check("'Last pull | 3:39' is a pull's length, not a measurement", f == [], f)
    f, _e, _o = specsim.rule3([("OVERVIEW", "row", 40, "TONIGHT", ["Last pull", "3:39  ·  296 casts"], [])])
    check("but a cast count on it still fails", len(f) == 1, f)


def test_rule3_s2_note():
    # judge 1.10.2 item 3: one muted line under the S2 pair says why it has no
    # comparison; it speaks for both rows above it (48 px under the first)
    print("rule 3: the S2 pair's own-pull note (item 3)")
    pair = [("EXECUTION", "row", 226, "CASTING GAPS", ["Typical gap between casts", "0.15s"], []),
            ("EXECUTION", "row", 250, "CASTING GAPS", ["Gaps over 2s in 213s", "1"], [])]
    note = ("EXECUTION", "row", 274, "CASTING GAPS",
            ["Your own pull only: top players' logs give no figure for these."], [])
    f, _e, _o = specsim.rule3(pair + [note])
    check("with the note under the pair: both rows pass", f == [], f)
    f, _e, _o = specsim.rule3(pair)
    check("without it: both fail", len(f) == 2, f)
    far = ("EXECUTION", "row", 400, "CASTING GAPS", [note[4][0]], [])
    f, _e, _o = specsim.rule3(pair + [far])
    check("a note far below speaks for nothing", len(f) == 2, f)
    other = [("EXECUTION", "row", 226, "CASTING GAPS", ["Typical gap between casts", "0.15s"], []),
             ("EXECUTION", "row", 270, "CASTING GAPS", ["I don't know how this compares."], [])]
    f, _e, _o = specsim.rule3(other)
    check("the other notes keep their 40 px window", len(f) == 1, f)


def test_generator_death():
    # judge 1.10.2 item 14 (J5): the generator's rule on the fixture's own
    # events (gaps.log_gaps until the first death, everything after it fed
    # as Warcraft Logs would hold it) against the client's figure
    print("generator against client on a death (item 14)")
    fx = fx_of([(t, "cast", 1) for t in (1, 6, 11, 16, 21, 26)], deaths=[30.0], dur=120.0)
    check("no res: 23.0 s over 30 s", specsim.generator_death(fx) == (23.0, 30.0), specsim.generator_death(fx))
    fx = fx_of([(t, "cast", 1) for t in (1, 6, 11, 16, 21, 26, 28.5, 45, 46)], deaths=[30.0], dur=120.0)
    check("res'd, last cast at 28.5 s: 20.0 s", specsim.generator_death(fx) == (20.0, 30.0), specsim.generator_death(fx))
    check("no death, or one inside 30 s: not compared",
          specsim.generator_death(fx_of([(1.0, "cast", 1)], dur=60.0)) is None
          and specsim.generator_death(fx_of([(1.0, "cast", 1)], deaths=[20.0], dur=60.0)) is None)


def test_calibration():
    print("set B: never counted as passed")
    tmp = tempfile.mkdtemp(prefix="specsim_cache_")
    try:
        st, text = specsim.calibration_status(tmp)
        check("no cache: needs --fresh", st == "nocache" and "NOT run: needs --fresh build cache" in text, text)
        with open(os.path.join(tmp, "build_25_1_x.json"), "w") as fh:
            json.dump({"3420": {}, "__acc_3420": {"Evoker:Preservation": {"parses": [
                {"gapRule": 2}, {"gapRule": 2}]}}}, fh)
        st, text = specsim.calibration_status(tmp)
        check("old rows: still needs --fresh", st == "old" and "NOT run" in text, text)
        with open(os.path.join(tmp, "build_25_1_y.json"), "w") as fh:
            json.dump({"3420": {}, "__acc_3420": {"Evoker:Preservation": {"parses": [
                {"gapRule": 2, "life": {"v": 1, "ids": [1], "ev": "c0:0"}}, {"gapRule": 2}]}}}, fh)
        os.utime(os.path.join(tmp, "build_25_1_y.json"), (2e9, 2e9))
        st, text = specsim.calibration_status(tmp)
        check("lifecycle rows: counted, and still NOT run", st == "ready" and "1 of 2" in text and "NOT run" in text, text)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def test_second_run():
    """1.10.3 T7: the owner's PC has only Lua 5.4, which walks a table in a
    different order on every run. The second-run check must name what
    differs, and the simulation's own printed facts must not depend on
    that order (the addon's ties are the addon's to break)."""
    print("second run: what differs, and this tool's own lines under Lua 5.4")
    a = "T X one\nW X row 10 S || a || \nW X row 34 S || b || \nEND"
    check("identical: nothing to report", specsim.run_difference(a, a) is None)
    kind, line = specsim.run_difference(a, "T X one\nW X row 10 S || b || \nW X row 34 S || a || \nEND")
    check("the same rows in another order: 'order', naming the first moved line",
          kind == "order" and ("|| a ||" in line or "|| b ||" in line), (kind, line))
    d = specsim.run_difference("T X a\nT X b\nEND", "T X b\nT X a\nEND")
    check("two strings swapped is a difference (order), never 'identical'", d is not None and d[0] == "order", d)
    kind, line = specsim.run_difference(a, a.replace("one", "two"))
    check("a different string: 'content'", kind == "content" and ("two" in line or "one" in line), (kind, line))
    kind, line = specsim.run_difference(a, a + "\nT X extra")
    check("an extra line: 'content'", kind == "content" and "extra" in line, (kind, line))
    check("a row at another height with the same text is order, not content",
          specsim.run_difference("W X row 10 S || a || ", "W X row 34 S || a || ")[0] == "order")
    cmd = specsim.lua54_cmd()
    addon = os.environ.get("HINDSIGHT_DIR")
    fix = os.path.join(specsim.FIXTURES, "A", "A-2026-10-14_1442-p01-1468-1.fix")
    if not cmd or not addon or not os.path.exists(fix):
        print("  skip  own lines under Lua 5.4 (needs Lua 5.4, HINDSIGHT_DIR and the fixtures)")
        return
    work = specsim.workspace(addon)
    try:
        outs = [specsim.run_one(cmd, work, fix, specsim.FIXTURES) for _ in range(4)]
    finally:
        shutil.rmtree(work, ignore_errors=True)
    own = [[l for l in o.splitlines() if l.startswith(specsim.OWN_WALKS)] for o in outs]
    check("the fixture ran (its own lines are there)", len(own[0]) > 20 and "END " in outs[0], len(own[0]))
    check("refcpm, refp50, count and filtered print in the same order on 4 runs under Lua 5.4",
          all(o == own[0] for o in own[1:]))




# ---------------------------------------------------------------- 1.10.3
def _lead_D(rows, k=20, cast_n=20, refdiff="heroic", run_s=600, extra=None):
    """D as specsim.lua prints it: lctx, guard and one lrow per rate row
    (id, name, p10, p50, p90, mad, n; '-' for no distribution)."""
    D = {"lctx": [["k", str(k), "runSeconds", str(run_s), "castSamples", str(cast_n), "warnEncounter", "no",
                   "belowMax", "no", "identityGap", "nil", "blended", "no"]],
         "guard": [["listed", "no", "refdiff", refdiff]]}
    D["lrow"] = []
    for sid, name, dist, flags in rows:
        D["lrow"].append([str(sid), flags.get("identity", "-"), flags.get("noref", "-"), flags.get("sit", "-"), "-",
                          dist if isinstance(dist, str) else ",".join(str(x) for x in dist), name.replace(" ", "_")])
    D.update(extra or {})
    return D


def test_templates():
    print("1.10.3 L2: the closed set, the test's own copy")
    m = specsim.match_template
    ok = [("EXECUTION", "Stasis: you cast it 1.14 times a minute. 8 in 10 top players cast it 0.59 to 0.7 times.", "E1"),
          ("EXECUTION", "Stasis: you didn't cast it. 8 in 10 top players cast it 0.59 to 0.7 times a minute.", "E2"),
          ("EXECUTION", "Rewind: you used it once in the 5:03 counted. Over that long, 8 in 10 top players use it 1.0 to 3.0 times.", "E3"),
          ("EXECUTION", "Nothing is outside top players' range on this pull. All 9 compared abilities are inside it.", "E4"),
          # [R3 1.10.3, ruling 12.2(a)] E5 gives no reason; E10 and E11 say "I don't know"
          ("EXECUTION", "4 below top players' range, 3 above. I'm not singling one out on this pull.", "E5"),
          ("EXECUTION", "I don't know which of these to single out: this pull was Heroic, and top players' figures come from Mythic kills. 1 below their range, 0 above.", "E10"),
          ("EXECUTION", "I don't know which of these to single out: this pull's difficulty wasn't saved, and top players' figures come from Mythic kills. 4 below their range, 3 above.", "E11"),
          # CHANGED task 10c (owner): E6, E7, E8 and E12 are the title
          # "Casting isn't compared on this pull" with the reason as the
          # card's basis; lead_text() reads the two as one line
          ("EXECUTION", "Casting isn't compared on this pull. You were alive for 1:45, and top players' figures come from whole kills.", "E6"),
          ("EXECUTION", "Casting isn't compared on this pull. It lasted 2:04, and top players' figures come from whole kills.", "E7"),
          ("EXECUTION", "Casting isn't compared on this pull. A blend of two rotations is not a target anyone plays, so these are measurements rather than comparisons.", "E8"),
          ("EXECUTION", "Too few logs to say (9).", "E9"),
          # CHANGED 1.10.4 (ruling 14.11): B1 says what "most" means
          ("BUILD", "You're missing 2 talents that at least 8 in 10 top players take.", "B1"),
          ("BUILD", "Rescue: 21 of 25 top players take it, and you don't.", "B2"),
          ("BUILD", "None of the top players sampled here run Chronowarden; all 25 run Flameshaper.", "B3"),
          # [R3 1.10.3, ruling 12.2(c)] B4b, and B5 stating both rules
          ("BUILD", "1 talent you take that fewer than half of the 25 top players take.", "B4b"),
          ("BUILD", "3 talents you take that fewer than half of the 25 top players take.", "B4b"),
          ("BUILD", "1 talent you take that none of the 25 top players take.", "B4"),
          ("BUILD", "No talent you don't take that 8 in 10 of the 25 top players take, and none you take that fewer than half of them take.", "B5"),
          # CHANGED fix2 (ruling 13 D3): S1 to S3 name the selected pull's difficulty
          # CHANGED screenshot fix 4 (Dec 26): S1 and S2 count the deaths before the pull was lost
          ("SURVIVAL", "Unworthy has killed you 4 times before the pull was lost, in 12 Mythic pulls on this boss.", "S1"),
          # CHANGED 10d: melee names its attacker ("<attacker> melee hits have")
          ("SURVIVAL", "Blightscale Viper melee hits have killed you 3 times before the pull was lost, in 6 Mythic pulls on this boss.", "S1"),
          ("SURVIVAL", "22 deaths in 21 Mythic pulls on this boss. 3 came before the pull was lost, each to a different cause.", "S2"),
          ("SURVIVAL", "1 death in 1 Heroic pull on this boss. 1 came before the pull was lost.", "S2"),
          ("SURVIVAL", "4 deaths in 3 Mythic pulls on this boss, all after the pull was lost.", "S2"),
          # CHANGED 1.10.4 (ruling 14.15, 12.2d): S2's second sentence
          ("SURVIVAL", "3 deaths in 12 Heroic pulls on this boss. No cause has killed you more than once.", "S2"),
          ("EXECUTION", "Casting isn't compared on this pull. None of its abilities has a top players' range.", "E12"),
          ("SURVIVAL", "No deaths in 1 Raid Finder pull on this boss.", "S3")]
    for tab, sen, tid in ok:
        got = [t for t, _g in m(tab, sen)]
        check("%s matches exactly %s" % (sen[:40], tid), got == [tid], got)
    check("E6 is not also read as E8", [t for t, _ in m("EXECUTION", [x for x in ok if x[2] == "E6"][0][1])] == ["E6"])
    # after task 10c: a key says "this run"; the same templates, U = run
    for sen, tid in (("Casting isn't compared on this run. None of its abilities has a top players' range.", "E12"),
                     ("4 below top players' range, 3 above. I'm not singling one out on this run.", "E5"),
                     ("Nothing is outside top players' range on this run. All 9 compared abilities are inside it.", "E4")):
        got = m("EXECUTION", sen)
        check("a key's %s says run" % tid, [t for t, _ in got] == [tid] and got[0][1].get("U") == "run", got)
    check("lead_text joins a key's title and its basis too",
          specsim.lead_text({"sentence": "Casting isn't compared on this run", "basis": "None of its abilities has a top players' range."})
          == "Casting isn't compared on this run. None of its abilities has a top players' range.")
    check("E12 is not also read as E8", [t for t, _ in m("EXECUTION", [x for x in ok if x[2] == "E12"][0][1])] == ["E12"])
    # task 10c: the card's title and its basis, read as one line
    lt = specsim.lead_text
    check("lead_text joins the not-compared title and its basis",
          lt({"sentence": "Casting isn't compared on this pull", "basis": "It lasted 2:04, and top players' figures come from whole kills."})
          == "Casting isn't compared on this pull. It lasted 2:04, and top players' figures come from whole kills.")
    check("lead_text leaves any other sentence alone, basis and all",
          lt({"sentence": "Too few logs to say (9).", "basis": "x"}) == "Too few logs to say (9).")
    check("the title alone is in no template", not m("EXECUTION", "Casting isn't compared on this pull. "))
    for old in ("I don't know how your casting compares on this pull. It lasted 2:04, and top players' figures come from whole kills.",
                "I don't know how your casting compares on this pull: no ability on it can be compared with top players' range."):
        check("the replaced wording is out of the set: %s" % old[:50], not m("EXECUTION", old))
    bad = ["Stasis: you cast it 1.1 times a minute. Top players cast it 0.6 to 0.7.",           # the mock-up's line
           "Stasis: you cast it 1.14 times a minute. 8 in 10 top players cast it 0.59 to 0.7 times. You should try less.",
           "Stasis: you should cast it 1.14 times a minute. 8 in 10 top players cast it 0.59 to 0.7 times."]
    for sen in bad:
        check("not in the set: %s" % sen[:50], not [t for t, _ in m("EXECUTION", sen) if t != "E8"], m("EXECUTION", sen))
    # [R3 1.10.3] the replaced wording is out of the closed set (judge 12.3)
    check("the old E5 is no longer in the set", not m("EXECUTION", "4 below top players' range, 3 above. I'm not singling"
          " one out: each is within one cast of the range, or depends on the fight."))
    check("the old B5 is no longer in the set", not m("BUILD", "No talent where you differ from most of the 25 top players."))
    check("'should' in a placeholder is a banned word", specsim.banned_in("you should cast it", specsim.LEAD_BANNED) == ["should"])
    check("the action string is banned in a lead",
          specsim.banned_in("Worth checking what they buy you", specsim.LEAD_BANNED) != [])
    # CHANGED 1.10.4 (ruling 14.6): one format, never trimmed. CHANGED (owner, Dec 22): one decimal
    # at most on every screen, half up, as NS.FmtRate now prints
    check("fmt_rate prints as the row does", (specsim.fmt_rate(0.70), specsim.fmt_rate(0.59), specsim.fmt_rate(12.8),
                                              specsim.fmt_rate(0.0), specsim.fmt_rate(0.25))
          == ("0.7", "0.6", "12.8", "0.0", "0.3"))
    check("the old B1 ('most') is no longer in the set", not m("BUILD", "2 talents most top players take, and you don't."))
    check("the 1.10.4 B1 is no longer in the set (10d)",
          not m("BUILD", "2 talents 8 in 10 or more of the 25 top players take, and you don't."))
    check("S1: 'have' only after melee hits", not m("SURVIVAL", "Unworthy have killed you 4 times before the pull was lost, in 12 Mythic pulls on this boss."))
    # screenshot fix 4 (Dec 26): the every-death S1 is no longer in the set
    check("the every-death S1 is no longer in the set", not m("SURVIVAL", "Unworthy has killed you 4 times in 12 Mythic pulls on this boss."))
    check("the old legend is no longer read as one (10d)",
          not specsim.LEGEND_KN.search("x/25 = how many of the 25 top players take it")
          and specsim.LEGEND_KN.search("Numbers: how many of the 25 top players take it"))
    check("the old S2 is no longer in the set", not m("SURVIVAL", "3 deaths in 12 Heroic pulls on this boss. No single cause has killed you 3 times."))
    check("clock floors to m:ss", specsim.clock(105.9) == "1:45" and specsim.clock(303.025) == "5:03")
    check("the basis line reads", bool(specsim.BASIS.fullmatch(
        "Counted until you died at 6:53 · compared with 20 top players' cast logs on Heroic kills")))


def test_recount_lead():
    print("1.10.3 L4: ruling 1.4 recomputed from the fixture (the ruling's A3 cases)")
    casts = lambda sid, n, span: [(span * (i + 0.5) / n, "cast", sid) for i in range(n)]
    # A3: a 300 s window, band 0.59 to 0.70, 4 casts -> above, but (4-1)/5 = 0.6 is inside: E5, not E1
    fx = fx_of(casts(370537, 4, 300.0), dur=300.0)
    D = _lead_D([(370537, "Stasis", (0.59, 0.65, 0.70, 0.01, 20), {})])
    r = specsim.recount_lead(fx, D, set(), [])
    # CHANGED fix2 (ruling 13 D1): a row one cast from the band is INSIDE,
    # so nothing is outside and the lead is E4 (it was E5, "counted above")
    check("4 casts one cast over a 0.59-0.70 band: inside, E4", r["template"] == "E4" and r["pick"] is None, r["template"])
    check("it is not counted above", r["above"] == 0 and r["inside"] == 1, (r["above"], r["inside"]))
    # ten casts short: leads, E1
    fx = fx_of(casts(355913, 10, 300.0) + casts(370537, 4, 300.0), dur=300.0)
    D = _lead_D([(370537, "Stasis", (0.59, 0.65, 0.70, 0.01, 20), {}), (355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 20), {})])
    r = specsim.recount_lead(fx, D, set(), ["Emerald Blossom"])
    check("ten casts short of the band: E1 naming it", r["template"] == "E1" and r["pick"]["id"] == 355913,
          (r["template"], r["pick"] and r["pick"]["id"]))
    # below before above: an above row that passes does not lead over a below row
    fx = fx_of(casts(355913, 10, 300.0) + casts(1, 40, 300.0), dur=300.0)
    D = _lead_D([(1, "Over", (2.0, 2.2, 2.4, 0.05, 20), {}), (355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 20), {})])
    r = specsim.recount_lead(fx, D, set(), ["Emerald Blossom"])
    check("below before above", r["pick"] and r["pick"]["id"] == 355913, r["pick"])
    # equal rows: the lower spell id
    fx = fx_of(casts(9, 10, 300.0) + casts(7, 10, 300.0), dur=300.0)
    D = _lead_D([(9, "Nine", (4.0, 4.5, 5.0, 0.1, 20), {}), (7, "Seven", (4.0, 4.5, 5.0, 0.1, 20), {})])
    r = specsim.recount_lead(fx, D, set(), [])
    check("equal rows: the lower spell id", r["pick"] and r["pick"]["id"] == 7, r["pick"])
    # condition 3: the counted window is to the first death (105 s of 521): E6
    fx = fx_of(casts(355913, 3, 100.0), deaths=[105.0], dur=521.0)
    r = specsim.recount_lead(fx, _lead_D([(355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 20), {})]), set(), [])
    check("a death at 1:45 of 8:41: E6, window 105 s", (r["template"], r["window"]) == ("E6", 105.0), (r["template"], r["window"]))
    fx = fx_of(casts(355913, 3, 100.0), dur=124.0)
    r = specsim.recount_lead(fx, _lead_D([(355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 20), {})]), set(), [])
    check("a 124 s pull, no death: E7", r["template"] == "E7", r["template"])
    fx = fx_of(casts(355913, 10, 181.0), deaths=[181.0], dur=400.0)
    r = specsim.recount_lead(fx, _lead_D([(355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 20), {})]), set(), [])
    check("a death at 181 s is compared", r["state"] == "compared", r["state"])
    # condition 1: a field as wide as its middle is 'variable', never a lead
    fx = fx_of(casts(355913, 1, 300.0), dur=300.0)
    r = specsim.recount_lead(fx, _lead_D([(355913, "Wide", (0.4, 2.0, 4.0, 0.5, 20), {})]), set(), [])
    check("a variable row does not lead", r["pick"] is None and r["rows"][0]["kind"] == "variable", r["rows"][0].get("kind"))
    # condition 1: situational rows are the fight's ("Depends on the fight"), not below or above
    fx = fx_of(casts(355913, 1, 300.0), dur=300.0)
    r = specsim.recount_lead(fx, _lead_D([(355913, "Hover", (4.0, 4.5, 5.0, 0.1, 20), {"sit": "situational"})]), set(), [])
    check("a situational row is in no group and does not lead", r["pick"] is None and r["below"] == 0, r["below"])
    # condition 2: another difficulty's reference: nothing may lead
    fx = fx_of(casts(355913, 10, 300.0), dur=300.0)
    r = specsim.recount_lead(fx, _lead_D([(355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 20), {})], refdiff="mythic"), set(), [])
    # [R3 1.10.3, ruling 12.2(a)] a mismatch is E10; a difficulty not saved is E11
    check("a Mythic reference on a Heroic pull: E10", r["template"] == "E10" and r["pick"] is None, r["template"])
    fx = fx_of(casts(355913, 10, 300.0), dur=300.0, diff=None)
    r = specsim.recount_lead(fx, _lead_D([(355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 20), {})], refdiff="mythic"), set(), [])
    check("a pull whose difficulty wasn't saved: E11", r["template"] == "E11" and r["pick"] is None, r["template"])
    fx = fx_of(casts(355913, 10, 300.0), dur=300.0, diff=16)
    r = specsim.recount_lead(fx, _lead_D([(355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 20), {})], refdiff="mythic"), set(), [])
    check("same difficulty, the row one cast from the band... or leading", r["template"] in ("E1", "E5"), r["template"])
    # E9: fewer than 10 cast logs
    r = specsim.recount_lead(fx, _lead_D([(355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 9), {})], cast_n=9), set(), [])
    check("9 cast logs: E9", r["template"] == "E9", r["template"])
    # E4: compared, nothing outside
    fx = fx_of(casts(355913, 22, 300.0), dur=300.0)
    r = specsim.recount_lead(fx, _lead_D([(355913, "Emerald Blossom", (4.0, 4.5, 5.0, 0.1, 20), {})]), set(), [])
    check("everything inside: E4", r["template"] == "E4" and r["inside"] == 1, (r["template"], r["inside"]))


def test_colours_words():
    print("1.10.3 L8 and L10: colour and the longer banned list")
    pal = {"gold": "f2b84b", "coral": "ff8a8a", "violet": "9d8cff", "blue": "8db8ff"}
    c = lambda hx, ctx="-", text="", kind="text", row="": {"hex": hx, "ctx": ctx, "text": text, "kind": kind, "row": row}
    f = specsim.colour_faults
    check("green fails anywhere", f("OVERVIEW", [c("3ddc84", text="kill")], pal, True) != [])
    # CHANGED fix2 (ruling 13 D1): gold belongs to a row in the below or above
    # group, so the context now carries the row's group
    check("gold on a marker outside the band passes on Execution", f("EXECUTION", [c("f2b84b", "barmark-outside:below", kind="tex")], pal, True) == [])
    check("gold on the figure of a compared row passes", f("EXECUTION", [c("f2b84b", "row:below", text="you 6.93")], pal, True) == [])
    check("gold on a pull that is not compared fails", f("EXECUTION", [c("f2b84b", "barmark-outside:below", kind="tex")], pal, False) != [])
    check("gold on Build fails", f("BUILD", [c("f2b84b", text="21")], pal, True) != [])
    check("gold on the lead's label fails", f("EXECUTION", [c("f2b84b", "leadlabel", "LOOK AT THIS FIRST")], pal, True) != [])
    check("gold on a word fails", f("EXECUTION", [c("f2b84b", text="above their range")], pal, True) != [])
    check("coral on a death passes", f("OVERVIEW", [c("ff8a8a", text="2 deaths")], pal, True) == [])
    check("coral elsewhere fails", f("OVERVIEW", [c("ff8a8a", text="22 days old")], pal, True) != [])
    check("violet on a control passes", f("EXECUTION", [c("9d8cff", "control", "Show")], pal, True) == [])
    check("violet on data fails", f("EXECUTION", [c("9d8cff", text="Execution")], pal, True) != [])
    b = specsim.banned_in
    check("'nothing to review' is banned", "nothing to review" in b("Execution · nothing to review", specsim.BANNED_1103))
    check("'In line' is banned", "in line" in b("DEATHS | In line", specsim.BANNED_1103))
    check("'Cast X more' is banned", bool(specsim.CAST_MORE.search("Cast Emerald Blossom more")))
    check("'online' is not 'in line'", b("players online", specsim.BANNED_1103) == [])


def _out(lines):
    return "\n".join(lines) + "\n"


def test_lead_checks():
    print("1.10.3 L1, L6, AWAIT: one card, folds, and what awaits A/B")
    base = ["G EXECUTION landed yes", "G BUILD landed no", "G OVERVIEW landed no", "G SURVIVAL landed no",
            "G SETTINGS landed no", "D palette gold=f2b84b,coral=ff8a8a,violet=9d8cff,blue=8db8ff"]
    rows = [("EXECUTION", "header", 108, "WHERE YOU DIFFER", ["WHERE YOU DIFFER"], [])]
    fx = fx_of([], dur=300.0)
    fx["id"] = "X"
    D = {"palette": [["gold=f2b84b,coral=ff8a8a,violet=9d8cff,blue=8db8ff"]]}
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(base), D, rows, set()))
    check("no card on a landed tab fails L1", res["lead.L1_one_card.EXECUTION"][0] == "FAIL", res["lead.L1_one_card.EXECUTION"])
    check("no card on a tab not landed awaits", res["lead.L1_one_card.BUILD"][0] == "AWAIT", res["lead.L1_one_card.BUILD"])
    one = base + ["G EXECUTION lead 4 120 E9 b3b7c8 || Too few logs to say (9). || "]
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(one), D, rows, set()))
    # REWRITTEN (the Deep dive cleanup, owner's brief, Dec 26): "No Short
    # version box on any Deep dive page"; L1 is now the brief's sections, in
    # order, each titled with its question, an answer under each. A lead card
    # fails; the sections pass; a tank's page has "Is your mitigation up?"
    check("a lead card on a Deep dive page fails L1", res["lead.L1_one_card.EXECUTION"][0] == "FAIL", res["lead.L1_one_card.EXECUTION"])
    q = specsim.DD_Q
    secs = ["G EXECUTION role DAMAGER",
            "G EXECUTION ddsec 1 4 38 || %s || 2 of 4 on time. || 2 missed" % q["cooldowns"],
            "G EXECUTION ddsec 2 300 334 || %s || No spell is below top players' range. || On track" % q["casting"],
            "G EXECUTION ddsec 3 600 634 || %s || You never went more than 3 s without casting. || Not compared yet" % q["gaps"]]
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(base + secs), D, rows, set()))
    check("the brief's sections, in order, with answers, pass L1", res["lead.L1_one_card.EXECUTION"][0] == "PASS",
          res["lead.L1_one_card.EXECUTION"])
    swapped = [secs[0], secs[2].replace("ddsec 2 300 334", "ddsec 2 600 634"), secs[3].replace("ddsec 3 600 634", "ddsec 3 300 334")]
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(base + [secs[0]] + swapped[1:] ), D, rows, set()))
    check("sections drawn out of order fail L1", res["lead.L1_one_card.EXECUTION"][0] == "FAIL", res["lead.L1_one_card.EXECUTION"])
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(base + [secs[0].replace("DAMAGER", "TANK")] + secs[1:]),
                                                              D, rows, set()))
    check("a tank's page without \"Is your mitigation up?\" fails L1", res["lead.L1_one_card.EXECUTION"][0] == "FAIL",
          res["lead.L1_one_card.EXECUTION"])
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(base + secs[:2] + [secs[3].replace(
        "You never went more than 3 s without casting.", "")]), D, rows, set()))
    check("a section with no answer fails L1", res["lead.L1_one_card.EXECUTION"][0] == "FAIL", res["lead.L1_one_card.EXECUTION"])
    two = one + ["G EXECUTION lead 300 120 E9 b3b7c8 || Too few logs to say (9). || "]
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(two), D, rows, set()))
    check("two cards fail L1", res["lead.L1_one_card.EXECUTION"][0] == "FAIL", res["lead.L1_one_card.EXECUTION"])
    low = base + ["G EXECUTION lead 200 120 E9 b3b7c8 || Too few logs to say (9). || "]
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(low), D, rows, set()))
    check("a card below a table fails L1", res["lead.L1_one_card.EXECUTION"][0] == "FAIL", res["lead.L1_one_card.EXECUTION"])
    # L6: a fold that says 3 and holds 2 when opened; an "I don't know" line inside one
    fold = one + ["G EXECUTION fold exec.inside 3 0 400 || Inside their range · 3 || A, B, C",
                  "GO EXECUTION fold exec.inside 3 1 400 || Inside their range · 3 || A, B, C",
                  "GO EXECUTION fold exec.other 1 1 520 || Other · 1 || x",
                  "WO EXECUTION cells 444 WHERE YOU DIFFER || A | you 1 || A | you 1",
                  "WO EXECUTION cells 468 WHERE YOU DIFFER || B | you 1 || B | you 1",
                  "WO EXECUTION row 564 WHERE YOU DIFFER || I don't know how this compares. || "]
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(fold), D, rows, set()))
    check("a fold count off by one fails L6", res["folds.L6_count_equals_rows.EXECUTION"][0] == "FAIL",
          res["folds.L6_count_equals_rows.EXECUTION"])
    check("an 'I don't know' line inside a fold fails L6", res["folds.L6_no_caveat_inside.EXECUTION"][0] == "FAIL",
          res["folds.L6_no_caveat_inside.EXECUTION"])
    fixed = [l for l in fold if "exec.other" not in l and "I don't know" not in l] + [
        "WO EXECUTION cells 492 WHERE YOU DIFFER || C | you 1 || C | you 1"]
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(fixed), D, rows, set(), {"X": [(1, "A"), (2, "C")]}))
    check("a fold that holds its count passes L6", res["folds.L6_count_equals_rows.EXECUTION"][0] == "PASS",
          res["folds.L6_count_equals_rows.EXECUTION"])
    check("every 1.10.2 row still drawn passes", res["folds.L6_nothing_removed"][0] == "PASS", res["folds.L6_nothing_removed"])
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(fixed), D, rows, set(), {"X": [(9, "Gone")]}))
    check("a 1.10.2 row that is drawn nowhere fails", res["folds.L6_nothing_removed"][0] == "FAIL", res["folds.L6_nothing_removed"])
    # 1.10.4, ruling 14.16a: the baseline is the last release on THIS reference
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(fixed), D, rows, set(), {"__missing__": "c3c3707b4d9a"}))
    check("14.16a: no baseline for the package's reference FAILS, naming it",
          res["folds.L6_nothing_removed"] == ("FAIL", "no baseline for reference c3c3707b4d9a"), res["folds.L6_nothing_removed"])
    check("14.16a: the baseline file is named by the last release and the reference",
          specsim.baseline_path("c3c3707b4d9a", "1.10.3").endswith("specsim_rows-1.10.3-c3c3707b4d9a.txt"))
    check("14.16a: released.txt's last line is 1.10.4 on e0efdd774482",
          specsim.last_release()[0] == "1.10.4" and specsim.last_release()[1].startswith("e0efdd774482"), specsim.last_release())
    tmp = tempfile.mkdtemp(prefix="specsim_ref_")
    try:
        with open(os.path.join(tmp, "SpecData.lua"), "w") as fh:
            fh.write('NS.ReferenceMeta = { generated = "x", sha256 = "%s" }\n' % ("c3c3707b4d9a" + "0" * 52))
        check("14.16a: the package's reference is read from ReferenceMeta.sha256",
              specsim.reference_sha(os.path.join(tmp, "SpecData.lua"))[:12] == "c3c3707b4d9a")
        specsim.REF["sha12"] = "ffffffffffff"
        check("14.16a: a reference with no baseline file gives the missing marker",
              specsim._baseline() == {"__missing__": "ffffffffffff"}, specsim._baseline())
        specsim.REF["sha12"] = None
        # ADDED (owner, Dec 29): a pull compared with Heroic data has its own
        # baseline (no release drew Heroic data), named by the Heroic reference
        check("Heroic: the baseline file is named by the Heroic reference",
              specsim.heroic_baseline_path("1489eec5949a").endswith("specsim_rows-heroic-1489eec5949a.txt"))
        specsim.REF["sha12"], specsim.REF["heroic12"] = "ffffffffffff", "eeeeeeeeeeee"
        hD = {"guard": [["listed", "yes", "refdiff", "heroic", "kill", "true"]]}
        mD = {"guard": [["listed", "yes", "refdiff", "Mythic", "kill", "true"]]}
        check("Heroic: a Heroic-compared pull reads the Heroic baseline, never the release's",
              specsim.baseline_for(hD) == {"__missing__": "heroic eeeeeeeeeeee"}, specsim.baseline_for(hD))
        check("Heroic: a Mythic-compared pull keeps the last release's",
              specsim.baseline_for(mD) == {"__missing__": "ffffffffffff"}, specsim.baseline_for(mD))
        hb = os.path.join(tmp, "heroic.txt")
        with open(hb, "w", encoding="utf-8") as fh:
            fh.write("# HEROIC baseline for L6, written 2026-12-29\nX 1 A\nY\n")
        check("Heroic: the dated header is not a fixture", specsim.read_baseline(hb) == {"X": [(1, "A")], "Y": []},
              specsim.read_baseline(hb))
        specsim.REF["sha12"], specsim.REF["heroic12"] = None, None
        specsim._BASE.clear()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    # L7: a translucent band outside T.RangeBar
    look = one + ["G EXECUTION colour 8db8ff texa - ||  || Stasis | you 1.14"]
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(look), D, rows, set()))
    check("a second bar renderer fails L7", res["bars.L7_one_component.EXECUTION"][0] == "FAIL", res["bars.L7_one_component.EXECUTION"])
    bar = one + ["G EXECUTION bar 1 0.5 0.6 0.7 1 f2b84b 0", "G EXECUTION legends 0"]
    res = dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(bar), D, rows, set()))
    check("a bar with no legend fails L7", res["bars.L7_legend.EXECUTION"][0] == "FAIL", res["bars.L7_legend.EXECUTION"])


def test_focus_wait():
    # follow-up 2 to the cleanup (owner, Dec 26): a pull the tab compares and
    # Focus doesn't. Casting's answer is Focus's line, its chip Focus's
    print("follow-up 2: Focus and Deep dive never disagree")
    base = ["G EXECUTION landed yes", "G BUILD landed no", "G OVERVIEW landed no", "G SURVIVAL landed no",
            "G SETTINGS landed no"]
    rows = [("EXECUTION", "header", 108, "X", ["X"], [])]
    fx = fx_of([], dur=300.0)
    fx["id"] = "X"
    D = {"palette": [["gold=f2b84b,coral=ff8a8a,violet=9d8cff,blue=8db8ff"]]}
    q = specsim.DD_Q
    line = "Casting is compared on Mythic pulls"

    def page(answer, chip, focus):
        return base + ["G EXECUTION role DAMAGER",
                       "G EXECUTION ddsec 1 4 38 || %s || 2 of 4 on time. || 2 missed" % q["cooldowns"],
                       "G EXECUTION ddsec 2 300 334 || %s || %s || %s" % (q["casting"], answer, chip),
                       "G EXECUTION ddsec 3 600 634 || %s || You never went more than 3 s without casting. || On track" % q["gaps"],
                       "G EXECUTION ddlead focus || %s || " % line,
                       "G EXECUTION focuschip || %s" % focus]

    def run(lines):
        return dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(lines), D, rows, set()))
    res = run(page(line + ".", "Not compared yet", "Not compared yet"))
    check("Focus's line, Focus's chip: L2 passes", res["lead.L2_closed_set.EXECUTION"][0] == "PASS",
          res["lead.L2_closed_set.EXECUTION"])
    check("and the chips agree", res["lead.L2_focus_agrees"][0] == "PASS", res["lead.L2_focus_agrees"])
    res = run(page(line + ".", "2 below", "Not compared yet"))
    check("mutation: \"2 below\" beside Focus's \"Not compared yet\" fails", res["lead.L2_focus_agrees"][0] == "FAIL"
          and res["lead.L2_closed_set.EXECUTION"][0] == "FAIL", (res["lead.L2_focus_agrees"], res["lead.L2_closed_set.EXECUTION"]))
    res = run(page("2 spells below top players' range. A is the biggest gap.", "Not compared yet", "Not compared yet"))
    check("mutation: a below count under Focus's line fails L2", res["lead.L2_closed_set.EXECUTION"][0] == "FAIL",
          res["lead.L2_closed_set.EXECUTION"])
    res = run([l.replace(line, "Casting is compared soon") for l in page(line + ".", "Not compared yet", "Not compared yet")])
    check("mutation: a line outside Focus's closed set fails L2", res["lead.L2_closed_set.EXECUTION"][0] == "FAIL",
          res["lead.L2_closed_set.EXECUTION"])
    res = run(page(line + ".", "Not compared yet", "3 below"))
    check("mutation: Deep dive \"Not compared yet\" beside Focus's \"3 below\" fails", res["lead.L2_focus_agrees"][0] == "FAIL",
          res["lead.L2_focus_agrees"])


def test_focus_count():
    # the owner's review of cd1916b: on a compared pull Deep dive's "below"
    # count always equals Focus's (was INFO, the owner's decision pending)
    print("review of cd1916b: Deep dive's below count is Focus's")
    base = ["G EXECUTION landed yes", "G BUILD landed no", "G OVERVIEW landed no", "G SURVIVAL landed no",
            "G SETTINGS landed no"]
    rows = [("EXECUTION", "header", 108, "X", ["X"], [])]
    fx = fx_of([], dur=300.0)
    fx["id"] = "X"
    D = {"palette": [["gold=f2b84b,coral=ff8a8a,violet=9d8cff,blue=8db8ff"]]}
    q = specsim.DD_Q

    def page(chip, focus):
        return base + ["G EXECUTION role DAMAGER",
                       "G EXECUTION ddsec 2 300 334 || %s || 3 spells below top players' range. A is the biggest gap. || %s"
                       % (q["casting"], chip),
                       "G EXECUTION focuschip || %s" % focus]

    def run(lines):
        return dict((c, (s, d)) for c, s, d in specsim.lead_checks(fx, _out(lines), D, rows, set()))
    res = run(page("3 below", "3 below"))
    check("the same count passes", res["lead.L2_focus_count"][0] == "PASS", res["lead.L2_focus_count"])
    res = run(page("5 below", "3 below"))
    check("mutation: Deep dive \"5 below\" beside Focus's \"3 below\" fails", res["lead.L2_focus_count"][0] == "FAIL",
          res["lead.L2_focus_count"])
    check("the closed set has the answer for a page whose only below rows are uncounted", specsim.DD_CAST_ANSWERS[-1]
          == r"No spell counted for your role is below top players' range\.")


def test_await_is_not_a_pass():
    print("1.10.3: a spec with a check awaiting A/B is not counted as passed")
    fx = {"key": "Evoker:Preservation", "id": "X"}
    results = [(fx, [("a", "PASS", ""), ("b", "AWAIT", "awaiting B")], "", [])]
    sp, ns, lines, failed = specsim.summarise(results, None)
    check("not passed", sp == 0 and ns == 1, (sp, ns))
    check("listed as awaiting", "b" in specsim.summarise.awaiting and not failed, specsim.summarise.awaiting)
    check("its line says so", any(l.startswith("AWAIT A/B") for l in lines), [l for l in lines if "Preservation" in l])
    check("the headline does not say all pass", not specsim.headline(1, 1, 1, {}, {"b": [("X", "")]}).endswith("all pass"),
          specsim.headline(1, 1, 1, {}, {"b": [("X", "")]}))
    check("with nothing failing or awaiting it does", specsim.headline(34, 599, 34, {}, {}) ==
          "per-spec simulation: 34 of 40 specs, 599 fixtures, all pass")


def test_readers_1103():
    print("1.10.3 readers: what the new layout really draws")
    m = specsim._measures
    check("a fold or group title's count is not a measurement", m("What you cast · 18") == [] and m("Inside their range · 3 | Fire Breath") == [])
    check("the gap strip's axis with its death label is a clock", m("0:00 | died 3:59") == [])
    check("but a cast count beside it still is", m("died 3:59 | 12 casts") != [])
    rows = [("EXECUTION", "header", 86, "YOUR CASTS", ["YOUR CASTS"], []),
            ("EXECUTION", "row", 112, "YOUR CASTS", ["Your own figures. Not compared on this pull."], []),
            ("EXECUTION", "cells", 400, "YOUR CASTS", ["Moonfire", "you 24.4 a minute", "97 casts"], ["Moonfire"]),
            ("EXECUTION", "header", 900, "CAST RATES", ["CAST RATES"], []),
            ("EXECUTION", "cells", 930, "CAST RATES", ["Echo", "you 8.3 a minute", "21 casts"], ["Echo"])]
    f, _e, _o = specsim.rule3(rows)
    check("a section headed 'Not compared on this pull' speaks for its rows", not any("Moonfire" in x for x in f), f)
    check("and for no other section", any("Echo" in x for x in f), f)
    ins = [("E", "row", 1, "s", ["No range · 3"], []), ("E", "cells", 2, "s", ["Disintegrate", "you 0.0"], ["a"]),
           ("E", "row", 3, "s", ["Triggered by your other casts rather than pressed: Twin Flame. It fired for you too"], []),
           ("E", "row", 4, "s", ["Cast by top players and not available to you: Vessel, Potion."], []),
           ("E", "row", 5, "s", ["A count can't be part of a use: a cooldown is outside their range only when it is a whole use past it."], [])]
    check("the not-compared fold counts its rows and the items its notes name", specsim.fold_items("exec.notcompared", ins[:4]) == 4,
          specsim.fold_items("exec.notcompared", ins[:4]))
    check("another fold counts its rows only", specsim.fold_items("exec.cooldowns", ins) == 1, specsim.fold_items("exec.cooldowns", ins))
    tbl = [("S", "cells", 1, "s", ["RESULT", "PULL", "TIME"], ["RESULT"]), ("S", "cells", 2, "s", ["kill", "Pull 1", "5:03"], ["kill"])]
    check("a table's column-header row is not a row the fold holds", specsim.fold_items("surv.pulls", tbl) == 1,
          specsim.fold_items("surv.pulls", tbl))
    check("section 2's basis line is the window's own length", m("Counted over the whole pull, 5:03") == []
          and m("Counted until you died at 1:45") == [])
    check("but a figure beside it is still a measurement", m("Counted over the whole pull, 5:03 | 12 casts") != [])
    tn = [("OVERVIEW", "header", 380, "TONIGHT", ["TONIGHT"], []),
          ("OVERVIEW", "row", 415, "TONIGHT", ["Session", "2 pulls  \u00b7  1:50 break"], []),
          ("OVERVIEW", "row", 439, "TONIGHT", ["In combat for 73% of tonight's session"], []),
          ("OVERVIEW", "row", 470, "TONIGHT", ["Healing done", "1.2M"], [])]
    f, _e, _o = specsim.rule3(tn)
    check("TONIGHT's own-session counts are the player's own history (ruling 8 row 13)",
          not any("Session" in x or "In combat" in x for x in f), f)
    check("a figure there with no unit still fails", any("Healing done" in x for x in f), f)


def test_lead_words_and_labels():
    print("1.10.3 L2, L3: the ruling's own words pass; anything looser fails; rows found by their label")
    m = specsim.match_template
    zero = "Rewind: you didn't use it in the 5:03 counted. Over that long, 8 in 10 top players use it 1.0 to 3.0 times."
    ms = m("EXECUTION", zero)
    check("E3's own 'you didn't use it' and 'use it' are the template, not banned",
          [t for t, _ in ms] == ["E3"] and specsim.lead_banned(ms[0]) == [], (ms, ms and specsim.lead_banned(ms[0])))
    free = "Use Rewind: you used it 2 times in the 5:03 counted. Over that long, 8 in 10 top players use it 1.0 to 3.0 times."
    ms = m("EXECUTION", free)
    check("a free-text 'use' in the ability's place still fails", ms and specsim.lead_banned(ms[0]) == ["use"],
          ms and specsim.lead_banned(ms[0]))
    extra = "Stasis: you cast it 1.14 times a minute. 8 in 10 top players cast it 0.59 to 0.7 times. Use it less."
    check("a 'use' after the template matches no template", [t for t, _ in m("EXECUTION", extra) if t != "E8"] == [])
    rows = [{"id": 64844, "name": "Divine Hymn", "p10": 1}, {"id": 64843, "name": "Divine Hymn", "p10": 1},
            {"id": 2061, "name": "Flash Heal", "p10": 1}]
    r, why = specsim.row_for_label(rows, "Divine Hymn \u00b7 id 64844")
    check("'Name · id N' finds that id", r and r["id"] == 64844, (r, why))
    r, why = specsim.row_for_label(rows, "Divine Hymn \u00b7 id 99999")
    check("a wrong id finds nothing", r is None and "99999" in why, (r, why))
    r, why = specsim.row_for_label(rows, "Flash Heal \u00b7 id 64844")
    check("an id under another name finds nothing", r is None, (r, why))
    r, why = specsim.row_for_label(rows, "Divine Hymn")
    check("a bare name two rows share is ambiguous, not a guess", r is None and "2 rows" in why, (r, why))
    r, why = specsim.row_for_label(rows, "Flash Heal")
    check("a bare name one row has finds it", r and r["id"] == 2061, (r, why))


def test_fix2():
    print("fix2 (ruling 13): D1 whole-cast groups, D3 difficulty, L8 gold by group, F5 the DEATHS key")
    casts = lambda sid, n, span: [(span * (i + 0.5) / n, "cast", sid) for i in range(n)]
    # the owner's shape: 7:12 counted
    fx = fx_of(casts(355936, 20, 432.0) + casts(370537, 4, 432.0) + casts(364343, 8, 432.0), dur=432.0)
    D = _lead_D([(355936, "Dream Breath", (2.58, 2.66, 2.75, 0.01, 20), {}),
                 (370537, "Stasis", (0.59, 0.65, 0.70, 0.01, 20), {}),
                 (364343, "Echo", (1.4, 1.65, 1.9, 0.01, 20), {})])
    r = specsim.recount_lead(fx, D, set(), ["Echo"])
    g = {x["name"]: x["group"] for x in r["rows"]}
    check("D1: Dream Breath 2.77 against 2.58 to 2.75 over 7:12 is inside", g.get("Dream Breath") == "inside", g)
    check("D1: Stasis 0.55 against 0.59 to 0.70 is inside", g.get("Stasis") == "inside", g)
    check("D1: Echo, 2 casts under its band, is below", g.get("Echo") == "below", g)
    check("D1: counts 1 below, 0 above, 2 inside", (r["below"], r["above"], r["inside"]) == (1, 0, 2),
          (r["below"], r["above"], r["inside"]))
    # screenshot fix 7 (Dec 26): a name inside a longer name isn't named on its own
    got = specsim._names_in("Shield Charge: you didn't cast it.", ["Shield Charge", "Charge"])
    check("\"Shield Charge\" names Shield Charge, not Charge", got == ["Shield Charge"], got)
    got = specsim._names_in("Charge, then Shield Charge.", ["Shield Charge", "Charge"])
    check("both named when both are there", got == ["Shield Charge", "Charge"], got)
    m = specsim.match_template
    # CHANGED screenshot fix 4 (Dec 26): S1 counts the deaths before the pull was lost
    for sen, tid in (("Venom Rupture has killed you 42 times before the pull was lost, in 126 pulls on this boss, all difficulties.", "S1"),
                     ("2 deaths in 5 pulls on this boss, all difficulties, all after the pull was lost.", "S2"),
                     ("2 deaths in 5 Mythic pulls on this boss. No cause has killed you more than once.", "S2"),
                     ("2 deaths in 5 pulls on this boss, all difficulties. No cause has killed you more than once.", "S2"),
                     ("No deaths in 5 Normal pulls on this boss.", "S3")):
        check("D3: %s" % sen[:50], [t for t, _ in m("SURVIVAL", sen)] == [tid], m("SURVIVAL", sen))
    for sen in ("2 deaths in 5 pulls on this boss. No single cause has killed you 3 times.",
                "No deaths in 5 Mythic pulls on this boss, all difficulties.",
                "No deaths in 5 Ascended pulls on this boss."):
        check("D3: not in the set: %s" % sen[:50], m("SURVIVAL", sen) == [], m("SURVIVAL", sen))
    check("D3: the difficulty named must be the pull's", specsim.difficulty_name(16) == "Mythic"
          and specsim.difficulty_name(17) == "Raid Finder" and specsim.difficulty_name(233) is None)
    check("D3: C14 reads 'in n {D} pulls'", specsim.surv_counts_of("1 death in 2 Heroic pulls on this boss. No single "
                                                                   "cause has killed you 3 times.") == (2, 1))
    f3, _e, _o = specsim.rule3([("OVERVIEW", "row", 340, "THE THREE AREAS",
                                 ["SURVIVAL    1 death in 1 Heroic pull on this boss"], [])])
    check("D3: the Overview's Survival line says what it counts over", f3 == [], f3)
    pal = {"gold": "f2b84b", "coral": "ff8a8a", "violet": "9d8cff", "blue": "8db8ff"}
    c = lambda hx, ctx="-", text="", kind="text", row="": {"hex": hx, "ctx": ctx, "text": text, "kind": kind, "row": row}
    f = specsim.colour_faults
    check("L8: a gold marker on a below row passes", f("EXECUTION", [c("f2b84b", "barmark-outside:below", kind="tex")], pal, True) == [])
    check("L8: a gold marker on an inside row fails", f("EXECUTION", [c("f2b84b", "barmark-outside:inside", kind="tex")], pal, True) != [])
    check("L8: a gold figure on an inside row fails", f("EXECUTION", [c("f2b84b", "row:inside", text="you 2.77")], pal, True) != [])
    check("L8: a gold figure on an above row passes", f("EXECUTION", [c("f2b84b", "row:above", text="you 3.4")], pal, True) == [])
    check("F5: the timeline's DEATHS key may be coral (12.2 e)",
          f("OVERVIEW", [c("ff8a8a", "control", kind="tex", row="DEATHS")], pal, True) == [])
    check("F5: coral on another key still fails",
          f("OVERVIEW", [c("ff8a8a", "control", kind="tex", row="BOSS ABILITIES")], pal, True) != [])
    base = ["G EXECUTION landed yes", "G BUILD landed yes", "G OVERVIEW landed yes", "G SURVIVAL landed yes",
            "G SETTINGS landed yes"]
    D0 = {"palette": [["gold=f2b84b,coral=ff8a8a,violet=9d8cff,blue=8db8ff"]]}
    fx = fx_of([], dur=300.0, diff=15)
    fx["id"] = "X"
    # REWRITTEN (the Deep dive cleanup): Stay Alive has no lead card; its top
    # line states the counts, and D3 holds there: it names the pull's difficulty
    out = "\n".join(base + ["G SURVIVAL ddtop || 0 deaths in 1 Mythic pull."]) + "\n"
    res = dict((k, (st, d)) for k, st, d in specsim.lead_checks(fx, out, D0, [], set()))
    check("D3: a Heroic pull's top line that names Mythic fails L2", res["lead.L2_closed_set.SURVIVAL"][0] == "FAIL",
          res["lead.L2_closed_set.SURVIVAL"])
    out = "\n".join(base + ["G SURVIVAL ddtop || 0 deaths in 1 Heroic pull."]) + "\n"
    res = dict((k, (st, d)) for k, st, d in specsim.lead_checks(fx, out, D0, [], set()))
    check("D3: naming Heroic passes", res["lead.L2_closed_set.SURVIVAL"][0] == "PASS", res["lead.L2_closed_set.SURVIVAL"])
    out = "\n".join(base + ["G SURVIVAL lead 4 74 S3 b3b7c8 || No deaths in 1 Heroic pull on this boss. || "]) + "\n"
    res = dict((k, (st, d)) for k, st, d in specsim.lead_checks(fx, out, D0, [], set()))
    check("D3: no top line fails L2", res["lead.L2_closed_set.SURVIVAL"][0] == "FAIL", res["lead.L2_closed_set.SURVIVAL"])
    out = "\n".join(base + ["G EXECUTION colour 8db8ff texa row:below ||  || Stasis | you 1.14"]) + "\n"
    res = dict((k, (st, d)) for k, st, d in specsim.lead_checks(fx, out, D0, [], set()))
    check("L7: a band drawn inside a rate row, outside T.RangeBar, fails", res["bars.L7_one_component.EXECUTION"][0] == "FAIL",
          res["bars.L7_one_component.EXECUTION"])


# ---------------------------------------------------------------- 1.10.4
def _owner_pull(mut=None):
    """Ruling 14.1's owner pull after the ruling, drawn as specsim.lua prints
    it (folds closed: G/W; opened: GO/WO), or with one of 14.5's four
    mutations: 'groups' (ExecutionGroupOf without the contextual and variable
    branches), 'spellmix' (the SPELL MIX card restored), 'perminute' (the
    counts line counting per-minute rows only), 'e5' (E5's {b} off by one)."""
    MIDc = "·"
    below = [(1256581, "Merithra's Blessing"), (363916, "Obsidian Scales")]
    inside = [(370553, "Tip the Scales")]                          # a per-use row, inside (14.3)
    fight = [(364343, "Echo"), (361469, "Living Flame")]
    variable = [(366155, "Reversion"), (374227, "Zephyr")]
    if mut == "groups":
        below = below + fight + variable
        fight, variable = [], []
    b, c, i = len(below), 0, len(inside)
    lead_b = b + 1 if mut == "e5" else b
    counts_i = 0 if mut == "perminute" else i
    sen = "%d below top players' range, %d above. I'm not singling one out on this pull." % (lead_b, c)
    L = ["G EXECUTION landed yes", "G OVERVIEW landed yes", "G EXECUTION probe l14d yes"]
    for pre in ("G", "GO"):
        L.append("%s EXECUTION lead 4 96 E5 b3b7c8 || %s || Counted over the whole pull, 7:12 %s compared with 20 top "
                 "players' cast logs on Mythic kills" % (pre, sen, MIDc))
    W = [("row", 134, "%d below %s %d above %s %d inside | casts a minute" % (b, MIDc, c, MIDc, counts_i)),
         ("row", 208, "Below their range %s %d" % (MIDc, b))]
    y = 232
    xr = []
    for sid, nm in below:
        xr.append((y, sid, "below", 1, 1, nm)); W.append(("cells", y, nm + " | you 1.00")); y += 24
    W.append(("row", y, "Above their range %s 0" % MIDc)); y += 24
    folds_y = y
    G_rows, GO_rows = list(W), list(W)
    G = list(L)
    # closed: five fold headers 50 px apart
    keys = [("exec.inside", "Inside their range, or within one cast of it", i), ("exec.fight", "Depends on the fight", len(fight)),
            ("exec.sequences", "What you cast after what", 0), ("exec.notcompared", "Not compared, and why", len(variable))]
    for n, (k, t, cnt) in enumerate(keys):
        G.append("G EXECUTION fold %s %d 0 %d || %s %s %d || x" % (k, cnt, folds_y + 50 * n, t, MIDc, cnt))
    for (yy, sid, grp, bar, gold, nm) in xr:
        G.append("G EXECUTION xrow %d %d %s %d %d || %s" % (yy, sid, grp, bar, gold, nm))
    # opened: rows under each fold
    yy = folds_y
    GO = []
    xo = list(xr)
    for k, t, cnt in keys:
        GO.append("GO EXECUTION fold %s %d 1 %d || %s %s %d || x" % (k, cnt, yy, t, MIDc, cnt)); yy += 50
        lst = {"exec.inside": inside, "exec.fight": fight}.get(k, [])
        if k == "exec.notcompared" and variable:
            GO_rows.append(("row", yy, "Top players vary too much %s %d" % (MIDc, len(variable)))); yy += 24
            lst = variable
        for sid, nm in lst:
            grp = {"exec.inside": "inside", "exec.fight": "fight"}.get(k, "variable")
            bar = 1 if grp == "inside" else 0
            xo.append((yy, sid, grp, bar, 0, nm)); GO_rows.append(("cells", yy, nm + " | you 1")); yy += 24
    for (y2, sid, grp, bar, gold, nm) in xo:
        GO.append("GO EXECUTION xrow %d %d %s %d %d || %s" % (y2, sid, grp, bar, gold, nm))
    if mut == "spellmix":
        G_rows.append(("frame", 1600, "SPELL MIX | Nothing meaningfully different"))
    out = "\n".join(G + GO + ["W EXECUTION %s %d S || %s || " % (k, y2, t) for k, y2, t in G_rows]
                    + ["WO EXECUTION %s %d S || %s || " % (k, y2, t) for k, y2, t in GO_rows]
                    + ["W OVERVIEW row 300 THE THREE AREAS || EXECUTION | %d below top players' range, %d above || " % (b, c)]) + "\n"
    D = {"execsum": [["compared", "E5", "-", str(b), str(c), str(i), str(b + c + i), "432.000", "pull"]]}
    D["lrow"] = []
    for sid, nm in [(1256581, "Merithra's Blessing"), (363916, "Obsidian Scales"), (370553, "Tip the Scales")]:
        D["lrow"].append([str(sid), "-", "-", "-", "-", "3.0,3.5,4.0,0.1,20", nm.replace(" ", "_")])
    for sid, nm in [(364343, "Echo"), (361469, "Living Flame")]:
        D["lrow"].append([str(sid), "-", "-", "-", "contextual", "11.4,12.8,14.4,0.5,20", nm.replace(" ", "_")])
    D["lrow"].append(["366155", "-", "-", "-", "-", "2.1,3.5,7.3,1.0,20", "Reversion"])
    D["lrow"].append(["374227", "-", "-", "-", "-", "0.7,0.8,1.7,0.2,20", "Zephyr"])
    return out, D


def test_rule3_1104():
    print("1.10.4 rule 3: the ruled strings of 14.12c, 14.13b and 14.21 are read as what they are")
    rows = [("EXECUTION", "row", 900, "WHEN YOU CAST IT", ["Emerald Blossom   Longest gap 0:27 (3:56 to 4:23)."], []),
            ("EXECUTION", "row", 950, "WHEN YOU CAST IT", ["Voracious Heart of Ula'tek   Longest without it: 2:11 (1:00 to 3:11)."], []),
            ("OVERVIEW", "row", 400, "SESSION", ["On average 2:12 between pulls"], []),
            ("SURVIVAL", "frame", 100, "-", ["5", "CAUSES THAT KILLED YOU TWICE OR MORE"], []),
            ("SURVIVAL", "frame", 100, "-", ["1", "CAUSE THAT KILLED YOU TWICE OR MORE"], [])]
    rows.append(("EXECUTION", "row", 990, "WHEN YOU CAST IT", ["Divine Hymn \u00b7 id 64844   Longest gap 2:00 (0:06 to 2:06)."], []))
    f3, _e, _o = specsim.rule3(rows)
    check("the ruled strings pass, a row label's id included", f3 == [], f3)
    bad = [("EXECUTION", "row", 900, "WHEN YOU CAST IT", ["Emerald Blossom   Longest gap 0:27 (3:56 to 4:23), 12 casts"], []),
           ("OVERVIEW", "row", 400, "SESSION", ["On average 2:12 between pulls, 3 more"], []),
           ("BUILD", "row", 400, "TALENT TREE", ["Rescue | 23/25"], [])]
    f3, _e, _o = specsim.rule3(bad)
    check("anything added to them, or a k/N label with no legend, still fails", len(f3) == 3, f3)
    ok = [("BUILD", "row", 300, "TALENT TREE", ["Numbers: how many of the 25 top players take it"], []),
          ("BUILD", "row", 400, "TALENT TREE", ["Rescue | 23/25"], []),
          ("SURVIVAL", "row", 500, "CAUSES", ["2 more causes have killed you twice or more on Mythic."], []),
          ("SURVIVAL", "row", 600, "DEATHS", ["What you cast in your last 10 seconds, oldest first: Echo twice \u00b7 Living Flame 3 times"], [])]
    f3, _e, _o = specsim.rule3(ok)
    check("14.11 k/N under its legend, 14.12c '{m} more causes', 14.12a the last-10-seconds line: pass", f3 == [], f3)
    words = specsim.BANNED_1104["SURVIVAL"]
    check("L10 retired on Survival and Overview: clean, Your last 10 s, RECURRING PATTERN, of those deaths, S2's old line",
          all(specsim.banned_in(t, words) for t in ("3 clean", "Your last 10 s: Echo", "3 RECURRING PATTERNS",
                                                    "ready at 11 of 11 of those deaths",
                                                    "No single cause has killed you 3 times.")))
    check("L10 retired: ' x2' and TREND's '(1.00 each)'", all(any(rx.search(t) for rx in specsim.RETIRED_RX)
                                                            for t in ("Echo x2", "20 deaths (1.00 each)")))


def test_l14():
    print("1.10.4 L14 (ruling 14.5): one screen, one answer, and its four mutations")
    fx = fx_of([], dur=432.0, diff=16)
    fx["id"] = "X"

    def l14(mut=None):
        out, D = _owner_pull(mut)
        _r, _d, rows, _t = specsim.parse(out)
        return {k: (st, d) for k, st, d in specsim.l14_checks(fx, out, D, rows)}
    ok = l14()
    for k in ("a_gold_is_groups", "b_kind_decides_group", "c_no_nothing_beside_something", "d_one_ability_named",
              "e_counts_add_up"):
        check("the owner's pull after 14.1: L14%s passes" % k, ok["screen.L14" + k][0] == "PASS", ok["screen.L14" + k])
    r = l14("groups")
    check("mutation 1, ExecutionGroupOf without contextual and variable: fails (b)",
          r["screen.L14b_kind_decides_group"][0] == "FAIL" and "Echo (contextual)" in r["screen.L14b_kind_decides_group"][1],
          r["screen.L14b_kind_decides_group"])
    r = l14("spellmix")
    check("mutation 2, the SPELL MIX card restored: fails (c)", r["screen.L14c_no_nothing_beside_something"][0] == "FAIL",
          r["screen.L14c_no_nothing_beside_something"])
    r = l14("perminute")
    check("mutation 3, the counts line counting per-minute rows only: fails (e)",
          r["screen.L14e_counts_add_up"][0] == "FAIL", r["screen.L14e_counts_add_up"])
    r = l14("e5")
    check("mutation 4, E5 printed with {b} off by one: fails (a)", r["screen.L14a_gold_is_groups"][0] == "FAIL",
          r["screen.L14a_gold_is_groups"])
    # (a) gold on a row under Inside, and a white row under Below
    out, D = _owner_pull()
    bad = out.replace("GO EXECUTION xrow 232 1256581 below 1 1", "GO EXECUTION xrow 232 1256581 below 1 0")
    _r, _d, rows, _t = specsim.parse(bad)
    r = {k: (st, d) for k, st, d in specsim.l14_checks(fx, bad, D, rows)}
    check("(a) a white row under Below fails", r["screen.L14a_gold_is_groups"][0] == "FAIL", r["screen.L14a_gold_is_groups"])
    # (c) with nothing outside, a stray "1 below" count fails
    out2 = out.replace("2 below top players' range, 0 above || ", "1 below top players' range, 0 above || ")
    D2 = dict(D)
    x = out2.replace("Below their range · 2", "Below their range · 0")
    x = "\n".join(l for l in x.splitlines() if " below 1 1 ||" not in l)
    _r, _d, rows, _t = specsim.parse(x)
    r = {k: (st, d) for k, st, d in specsim.l14_checks(fx, x, D2, rows)}
    check("(c) no row below or above, and a count of 1 below drawn: fails",
          r["screen.L14c_no_nothing_beside_something"][0] == "FAIL", r["screen.L14c_no_nothing_beside_something"])
    # (d) an ability named outside its row under E5
    y = out.replace("W OVERVIEW", "W EXECUTION frame 1500 WHEN IT SLIPPED || Reversion   Longest gap 0:27 || \nW OVERVIEW", 1)
    _r, _d, rows, _t = specsim.parse(y)
    r = {k: (st, d) for k, st, d in specsim.l14_checks(fx, y, D, rows)}
    check("(d) a strip naming Reversion under E5: fails", r["screen.L14d_one_ability_named"][0] == "FAIL"
          and "Reversion" in r["screen.L14d_one_ability_named"][1], r["screen.L14d_one_ability_named"])
    # 14.21: before A tags the opener card and moves WHEN IT SLIPPED to the
    # lead, a failing (d) awaits A (never a pass); the tagged opener is exempt
    y2 = y.replace("G EXECUTION probe l14d yes", "G EXECUTION probe l14d no")
    _r, _d, rows, _t = specsim.parse(y2)
    r = {k: (st, d) for k, st, d in specsim.l14_checks(fx, y2, D, rows)}
    check("(d) before A lands: AWAIT, not PASS", r["screen.L14d_one_ability_named"][0] == "AWAIT", r["screen.L14d_one_ability_named"])
    op = "Your first cast differs from one top player's opener: Reversion there, Zephyr in yours."
    z = out.replace("W OVERVIEW", "W EXECUTION frame 1500 THE EVIDENCE || %s || \nW OVERVIEW" % op, 1)
    _r, _d, rows, _t = specsim.parse(z)
    r = {k: (st, d) for k, st, d in specsim.l14_checks(fx, z, D, rows)}
    check("(d) the opener card untagged: fails", r["screen.L14d_one_ability_named"][0] == "FAIL", r["screen.L14d_one_ability_named"])
    z = z + "G EXECUTION opener 1500 || %s\n" % op
    _r, _d, rows, _t = specsim.parse(z)
    r = {k: (st, d) for k, st, d in specsim.l14_checks(fx, z, D, rows)}
    check("(d) the opener card tagged hindsightOpener: exempt (14.21)", r["screen.L14d_one_ability_named"][0] == "PASS",
          r["screen.L14d_one_ability_named"])
    idn = "1 spell identity could not be reconciled between your cast log and top players: Reversion."
    z2 = out.replace("W OVERVIEW", "W EXECUTION frame 1400 WHERE YOU DIFFER || %s || \nW OVERVIEW" % idn, 1)
    _r, _d, rows, _t = specsim.parse(z2)
    r = {k: (st, d) for k, st, d in specsim.l14_checks(fx, z2, D, rows)}
    check("(d) the identity notice untagged: fails", r["screen.L14d_one_ability_named"][0] == "FAIL", r["screen.L14d_one_ability_named"])
    z2 += "G EXECUTION opener 1400 || %s\n" % idn
    _r, _d, rows, _t = specsim.parse(z2)
    r = {k: (st, d) for k, st, d in specsim.l14_checks(fx, z2, D, rows)}
    check("(d) the identity notice tagged hindsightIdentity: exempt (14.22)", r["screen.L14d_one_ability_named"][0] == "PASS",
          r["screen.L14d_one_ability_named"])
    check("L10: \"top players open with\" without its count is banned; with \"k of N\" it is not (14.21)",
          specsim.OPENER_CLAIM.search("Top players open with Echo.") and not specsim.OPENER_CLAIM.search(
              "17 of 25 top players open with Echo.") and specsim.banned_in("Your opener matches top players' opener.",
                                                                          specsim.BANNED_1104["EXECUTION"]))


def test_recount_kind_first():
    print("1.10.4: recount_lead kind first (14.1), the threshold's k, the 0.15 s boundary (14.16c)")
    casts = lambda sid, n, span: [(span * (i + 0.5) / n, "cast", sid) for i in range(n)]
    fx = fx_of(casts(364343, 4, 432.0) + casts(1, 25, 432.0), dur=432.0)
    D = _lead_D([(364343, "Echo", (11.4, 12.8, 14.4, 0.5, 20), {}), (1, "Steady", (3.0, 3.5, 4.0, 0.1, 20), {})])
    D["lrow"][0][4] = "contextual"
    r = specsim.recount_lead(fx, D, set(), [])
    rows = {x["id"]: x for x in r["rows"]}
    check("a contextual row far below is the fight's, not below", rows[364343]["group"] == "fight" and r["below"] == 0,
          (rows[364343]["group"], r["below"]))
    D = _lead_D([(366155, "Reversion", (2.1, 3.5, 7.3, 1.0, 20), {})])
    r = specsim.recount_lead(fx_of(casts(1, 1, 432.0), dur=432.0), D, set(), [])
    check("a variable row is its own group; nothing else compared: E12, not E9",
          r["rows"][0]["group"] == "variable" and r["template"] == "E12", (r["rows"][0]["group"], r["template"]))
    D = _lead_D([(370553, "Tip the Scales", (0.25, 0.3, 0.35, 0.05, 20), {})], run_s=600)
    r = specsim.recount_lead(fx_of(casts(370553, 2, 432.0), dur=432.0), D, set(), [])
    check("a per-use row inside is in Inside (cooldowns retired, 14.3)", r["rows"][0]["perFight"] and r["inside"] == 1
          and r["cooldowns"] == 0 and r["template"] == "E4", (r["inside"], r["cooldowns"], r["template"]))
    # k: the abilities tested (reference rows), not the profile's whole cpm list
    sid = 61295
    fx = fx_of(casts(sid, 23, 181.0), deaths=[181.0], dur=288.0)
    rows19 = [(sid, "Riptide", (11.37, 11.77, 11.97, 0.155, 20), {})] + [
        (1000 + j, "R%d" % j, (1.0, 1.1, 1.2, 0.05, 20), {}) for j in range(18)]
    D = _lead_D(rows19, k=21)
    r = specsim.recount_lead(fx, D, set(), [])
    rip = [x for x in r["rows"] if x["id"] == sid][0]
    check("Riptide z -3.52: k = 19 reference rows (threshold 3.46), a deviation as the addon reads it",
          rip["kind"] == "deviation", rip["kind"])
    D = _lead_D(rows19[:1] + rows19[3:], k=21)
    r = specsim.recount_lead(fx, D, set(), [])
    rip = [x for x in r["rows"] if x["id"] == sid][0]
    check("... and with 17 rows tested it is still read from the rows, not lctx k", rip["kind"] == "deviation", rip["kind"])
    # the 0.15 s boundary: three repeats at exactly 0.15 s after a cast
    sid = 415388
    ev = [(350.0 * (i + 0.5) / 100, "cast", sid) for i in range(100)] + [(t + 0.15, "cast", sid) for t in (1.75, 5.25, 12.25)]
    fx = fx_of(ev, dur=350.0)
    D = _lead_D([(sid, "Reclamation", (24.0, 25.0, 26.0, 0.3, 20), {})], run_s=350)
    n_all, amb = specsim.recount_counts(fx, set(), 1e9)
    D["count"] = [[str(sid), str(n_all[sid] - 2)]]
    r = specsim.recount_lead(fx, D, set(), [])
    row = r["rows"][0]
    check("the recount carries n_min = n - amb and n_max = n (3 repeats)",
          (row["nmin"], row["nmax"], row["amb"]) == (n_all[sid] - 3, n_all[sid], 3), (row["nmin"], row["nmax"], row["amb"]))


def test_l3_boundary():
    print("1.10.4 L3 (14.16c): the addon's count anywhere in [n_min, n_max] passes; outside fails")
    sid, T = 415388, 350.0 / 60
    casts = lambda n: [(350.0 * (i + 0.5) / n, "cast", sid) for i in range(n)]
    ev = casts(100) + [(t + 0.15, "cast", sid) for t in (1.75, 5.25, 12.25)]
    fx = fx_of(ev, dur=350.0)
    pr, _u, amb = specsim.recount_presses(fx, set(), 1e9)
    n = len(pr)
    D = _lead_D([(sid, "Reclamation", (24.0, 25.0, 26.0, 0.3, 20), {})], run_s=350)
    D["execsum"] = [["compared", "E1", str(sid), "1", "0", "0", "1", "350.000", "pull"]]
    MIDc = "·"

    # CHANGED (owner, Dec 22): rows print one decimal at most, so the fixture does too
    # REWRITTEN (the Deep dive cleanup): no lead card; Casting's answer names
    # the biggest gap ("1 spell below top players' range: Reclamation."), and
    # that row's own figure and band are read against the recount, as E1's were
    def l3(count):
        a = specsim.fmt_rate(count / T)
        sec = specsim.DD_Q["casting"]
        out = "\n".join(["G EXECUTION landed yes", "G BUILD landed yes", "G SURVIVAL landed yes", "G OVERVIEW landed yes",
                         "G SETTINGS landed yes", "G EXECUTION role HEALER",
                         "G EXECUTION ddsec 2 200 234 || %s || 1 spell below top players' range: Reclamation. || 1 below" % sec,
                         "W EXECUTION header 200 %s || 2 | %s || " % (sec, sec),
                         "W EXECUTION cells 262 %s || Reclamation | you %s | 24.0 to 26.0 || Reclamation | you %s | typical 25.0 | 8 in 10: 24.0 to 26.0" % (sec, a, a)]) + "\n"
        D2 = dict(D, count=[[str(sid), str(count)]])
        _r, _d, rows, _t = specsim.parse(out)
        res = {k: (st, d) for k, st, d in specsim.lead_checks(fx, out, D2, rows, set())}
        return res["lead.L3_true_to_row"]
    check("the 0.15 s repeats are counted as ambiguous", amb == 3, amb)
    st = l3(n - amb)
    check("the client's clock dropped every boundary repeat: passes, and names the boundary",
          st[0] == "PASS" and "boundary: 3 repeats" in st[1], st)
    st = l3(n - amb - 1)
    check("mutation: the addon's count shifted by amb + 1 fails L3", st[0] == "FAIL", st)


if __name__ == "__main__":
    test_presses()
    test_gap()
    test_guards()
    test_rule3()
    test_calibration()
    test_fixture_tags()
    test_rule3_tree_legend()
    test_rule3_s2_note()
    test_generator_death()
    test_second_run()
    test_templates()
    test_recount_lead()
    test_colours_words()
    test_lead_checks()
    test_focus_wait()
    test_focus_count()
    test_await_is_not_a_pass()
    test_readers_1103()
    test_lead_words_and_labels()
    test_fix2()
    test_rule3_1104()
    test_l14()
    test_recount_kind_first()
    test_l3_boundary()
    print("SPECSIM TESTS %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
    sys.exit(1 if failed else 0)
