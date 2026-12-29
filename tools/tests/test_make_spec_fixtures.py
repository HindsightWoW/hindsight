#!/usr/bin/env python3
"""make_spec_fixtures.py: set A fixtures for the per-spec simulation (1.14).

A hand-written log (every line shaped like WoW's own) drives the tool
through each rule ruling 7.3 names, and every rule is checked on the
written fixture, not on the tool's internals:
  spec from COMBATANT_INFO field 25; hero tree via trait_data;
  difficulty and kill/wipe; UNIT_DIED (unconscious ones dropped) and the
  first res; the lifecycle with SPELL_EMPOWER_INTERRUPT as an
  interrupted empowerend; the 10 s pre-pull ring; castability from the
  fixture's talents (and p.filtered for Preservation); no name or GUID
  in any byte written; a regeneration is byte-identical; a spec with no
  fixture is reported "not simulated".
With the owner's logs present, the real set is regenerated twice and
compared byte for byte, and no player name from those logs may appear.
"""
import glob
import os
import re
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import make_spec_fixtures as msf  # noqa: E402
import trait_data  # noqa: E402

LOGS = os.environ.get("HINDSIGHT_LOGS", "/mnt/user-data/uploads/Logs/WoWCombatLog-*.txt")
SV = os.environ.get("HINDSIGHT_SV", "/mnt/user-data/uploads/Psychostep--SavedVariables/Hindsight.lua")
failed = 0
WORD = re.compile(r"[^\W\d_]+", re.UNICODE)


def check(name, cond, got=None):
    global failed
    if cond:
        print("  ok    " + name)
    else:
        failed += 1
        print("  FAIL  %s%s" % (name, "" if got is None else "  (got %r)" % (got,)))


TD = msf.Talents(os.path.join(HERE, "trait_data.inc"))
# Real game data for the fixture's talents: one Flameshaper hero entry,
# one Preservation spec entry that replaces a baseline spell (if any),
# one untaken spec entry.
PRES = 1468
pres_rows = TD.rows_for(PRES)
HERO = next(r for r in pres_rows if r["id_sub_tree"] == 37 and r["tree_index"] == 3 and r["id_spell"])
OTHER_HERO = next(r for r in pres_rows if r["id_sub_tree"] not in (0, 37) and r["tree_index"] == 3
                  and r["id_spell"])
REPL = next((r for r in TD.rows if r["id_replace_spell"] and r["tree_index"] in (1, 2)
             and r["id_class"] == HERO["id_class"]
             and (not r["id_spec"] or PRES in r["id_spec"])), None)
TAKEN = [(HERO["id_node"], HERO["id_trait_node_entry"], 1)]
if REPL:
    TAKEN.append((REPL["id_node"], REPL["id_trait_node_entry"], 1))
ELE = 262


def ci(t, guid, spec, talents):
    tal = ",".join("(%d,%d,%d)" % x for x in talents)
    stats = ",".join(["1"] * 23)          # fields 2..24
    return "%s  COMBATANT_INFO,%s,%s,%d,[%s],(0,0,0,0),[],[],[]\n" % (t, guid, stats, spec, tal)


def cast(t, ev, guid, name, sid, sname="Spell"):
    return '%s  %s,%s,"%s",0x512,0x80000000,0000000000000000,nil,0x80000000,0x80000000,%d,"%s",0x4\n' % (
        t, ev, guid, name, sid, sname)


def died(t, guid, name, unconscious=0):
    return '%s  UNIT_DIED,0000000000000000,nil,0x80000000,0x80000000,%s,"%s",0x512,0x80000000,%d\n' % (
        t, guid, name, unconscious)


def resd(t, src, sname, dst, dname):
    return '%s  SPELL_RESURRECT,%s,"%s",0x512,0x80000000,%s,"%s",0x512,0x80000000,20484,"Rebirth",0x8\n' % (
        t, src, sname, dst, dname)


A, AN = "Player-1234-0ABCDEF1", "Zzyxqtest-Realmname-US"      # Preservation
B, BN = "Player-1234-0ABCDEF2", "Qqvwtest-Realmname-US"       # Elemental


def ts(sec):
    whole = int(sec)
    ms = int(round((sec - whole) * 1000))
    return "10/16/2026 10:%02d:%02d.%03d-4" % (whole // 60, whole % 60, ms)


def synth_log():
    L = ['10/16/2026 10:00:00.000-4  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,1,BUILD_VERSION,12.1.5,PROJECT_ID,1\n']
    L.append(cast(ts(5.0), "SPELL_CAST_SUCCESS", A, AN, 111))       # 15 s before: outside the ring
    L.append(cast(ts(14.0), "SPELL_CAST_SUCCESS", A, AN, 222))      # 6 s before: in it
    L.append("%s  ENCOUNTER_START,3513,\"Kith'ix\",15,20,3095\n" % ts(20.0))
    L.append(ci(ts(20.0), A, PRES, TAKEN))
    L.append(ci(ts(20.0), B, ELE, []))
    L.append(cast(ts(21.0), "SPELL_CAST_START", A, AN, 361469))
    L.append(cast(ts(22.5), "SPELL_CAST_SUCCESS", A, AN, 361469))
    L.append(cast(ts(23.0), "SPELL_EMPOWER_START", A, AN, 382614))
    L.append(cast(ts(23.4), "SPELL_EMPOWER_INTERRUPT", A, AN, 382614))
    L.append(cast(ts(24.0), "SPELL_CAST_START", A, AN, 361469))
    L.append(cast(ts(24.3), "SPELL_CAST_FAILED", A, AN, 361469))
    L.append(cast(ts(25.0), "SPELL_CAST_SUCCESS", B, BN, 188196))
    # B did not write this log, so the log has no SPELL_CAST_FAILED of B's:
    # a start with no end before B's next start (judge 3f)
    L.append(cast(ts(26.0), "SPELL_CAST_START", B, BN, 188196))
    L.append(cast(ts(26.5), "SPELL_CAST_START", B, BN, 51505))
    L.append(cast(ts(28.0), "SPELL_CAST_SUCCESS", B, BN, 51505))
    L.append(died(ts(30.0), A, AN))
    L.append(died(ts(31.0), B, BN, unconscious=1))                  # not a death
    L.append(resd(ts(40.0), B, BN, A, AN))
    L.append(cast(ts(41.0), "SPELL_CAST_SUCCESS", A, AN, 361469))
    L.append(cast(ts(45.0), "SPELL_CAST_START", A, AN, 355913))     # the writer's own: left as logged
    L.append(cast(ts(46.0), "SPELL_CAST_START", A, AN, 361469))
    L.append(cast(ts(47.5), "SPELL_CAST_SUCCESS", A, AN, 361469))
    L.append("%s  ENCOUNTER_END,3513,\"Kith'ix\",15,20,0,60000\n" % ts(80.0))
    # a dungeon boss: excluded, and said so
    L.append("%s  ENCOUNTER_START,3207,\"The Hoardmonger\",8,5,2825\n" % ts(100.0))
    L.append(ci(ts(100.0), A, PRES, TAKEN))
    L.append(cast(ts(101.0), "SPELL_CAST_SUCCESS", A, AN, 361469))
    L.append("%s  ENCOUNTER_END,3207,\"The Hoardmonger\",8,5,1,60000\n" % ts(110.0))
    return "".join(L)


def read_fix(path):
    out = {"talent": [], "ev": [], "death": [], "res": [], "spell": []}
    for line in open(path, encoding="utf-8"):
        k, _, v = line.rstrip("\n").partition(" ")
        if k in out:
            out[k].append(v)
        else:
            out[k] = v
    return out


def all_bytes(d):
    blob = b""
    for root, _dirs, files in os.walk(d):
        for f in sorted(files):
            with open(os.path.join(root, f), "rb") as fh:
                blob += f.encode() + b"\0" + fh.read()
    return blob


def test_synthetic():
    print("set A from a hand-written log")
    tmp = tempfile.mkdtemp(prefix="specfx_")
    try:
        log = os.path.join(tmp, "WoWCombatLog-101626_100000.txt")
        with open(log, "w", encoding="utf-8") as fh:
            fh.write(synth_log())
        sv = os.path.join(tmp, "sv.lua")
        with open(sv, "w", encoding="utf-8") as fh:
            fh.write('HindsightCharDB = { pulls = { { specKey = "Evoker:Preservation", '
                     'filtered = { [1265991] = 3, [361195] = 1 }, itemID = { 1295247 } }, '
                     '{ specKey = "Priest:Shadow", filtered = { [999] = 1 } } } }\n')
        out1, out2 = os.path.join(tmp, "o1"), os.path.join(tmp, "o2")
        msf.build([log], out1, os.path.join(HERE, "trait_data.inc"), sv, 3, quiet=True)
        msf.build([log], out2, os.path.join(HERE, "trait_data.inc"), sv, 3, quiet=True)
        files = sorted(os.listdir(os.path.join(out1, "A")))
        check("one fixture per player on the raid boss pull", len(files) == 2, files)
        fa = [f for f in files if "-%d-" % PRES in f]
        fb = [f for f in files if "-%d-" % ELE in f]
        check("each named by log date, pull and spec, not by player", fa and fb
              and fa[0] == "A-2026-10-16_1000-p01-1468-1.fix", files)
        a = read_fix(os.path.join(out1, "A", fa[0]))
        check("spec from COMBATANT_INFO field 25", a["spec"] == "1468 Evoker:Preservation", a["spec"])
        check("hero tree via trait_data", a["hero"] == "37 Flameshaper", a["hero"])
        check("difficulty from ENCOUNTER_START", a["enc"] == "3513 15 20", a["enc"])
        check("wipe from ENCOUNTER_END", a["outcome"] == "wipe", a["outcome"])
        check("duration from start to end", a["dur"] == "60.000", a["dur"])
        check("the player's death at 10.0 s", a["death"] == ["10.000"], a["death"])
        check("and the res at 20.0 s", a["res"] == ["20.000 resurrect"], a["res"])
        b = read_fix(os.path.join(out1, "A", fb[0]))
        check("an unconscious-on-death UNIT_DIED is not a death", b["death"] == [], b["death"])
        check("a player with no hero talents reads none", b["hero"] == "0 -", b["hero"])
        ev = a["ev"]
        check("the empower interrupt closes the hold, marked",
              "3.400 empowerend 382614 interrupted" in ev, ev)
        check("a failed cast is kept", "4.300 castfailed 361469" in ev, ev)
        check("spell names come from the log (game data)", "361469 Spell" in a["spell"], a["spell"])
        # JUDGE 3f / ITEM 17: the combat log records failed casts only for the
        # player who wrote it. Every other player's failures are inferred
        # (gaps.infer_failed, as the reference does), marked predicted; the
        # writer keeps the logged ones.
        check("the log's writer keeps logged failures", a.get("failures") == "logged", a.get("failures"))
        check("and gets none inferred", not any(e.endswith(" predicted") for e in ev), ev)
        check("so the writer's own start with no end stays as logged", "25.000 begincast 355913" in ev
              and not any(" castfailed 355913" in e for e in ev), ev)
        check("another player's failures are predicted", b.get("failures") == "predicted", b.get("failures"))
        check("inferred just before that player's next start, marked predicted",
              "6.499 castfailed 188196 predicted" in b["ev"], b["ev"])
        check("a start that completes is not failed", not any(" castfailed 51505" in e for e in b["ev"]), b["ev"])
        evs = lambda f: [(float(x.split()[0]), x.split()[1], int(x.split()[2])) for x in f["ev"]]
        check("unended starts: 0 for the other player, 1 (as logged) for the writer",
              (msf.unended_starts(evs(b)), msf.unended_starts(evs(a))) == (0, 1),
              (msf.unended_starts(evs(b)), msf.unended_starts(evs(a))))
        check("pre-pull casts inside 10 s are kept, negative", "-6.000 cast 222" in ev, ev)
        check("and none from before the ring", not any(" 111" in e for e in ev), ev)
        check("events are in time order",
              [float(e.split()[0]) for e in ev] == sorted(float(e.split()[0]) for e in ev))
        noc = set(a["nocast"].split())
        check("castability: a taken talent's spell is castable", str(HERO["id_spell"]) not in noc)
        check("an untaken hero tree's spell is not", str(OTHER_HERO["id_spell"]) in noc)
        if REPL:
            check("a baseline spell a taken talent replaces is not",
                  str(REPL["id_replace_spell"]) in noc or REPL["id_replace_spell"] == REPL["id_spell"])
        check("Preservation adds the owner's p.filtered (a file)",
              {"1265991", "361195"} <= noc and "999" not in noc, sorted(noc)[:5])
        check("and is labelled so", a["castsrc"] == "predicted+file", a["castsrc"])
        check("other specs are labelled predicted", b["castsrc"] == "predicted", b["castsrc"])
        man = open(os.path.join(out1, "MANIFEST.txt"), encoding="utf-8").read()
        check("the manifest counts simulated specs", "coverage 2 of 40 specs, 2 fixtures (set A)" in man)
        check("and the unended starts, writer and others",
              "unended cast starts: 1 in the log writer's fixtures (as logged), 0 in other players' "
              "(1 failure predicted)" in man, [l for l in man.splitlines() if "unended" in l])
        cfiles = sorted(os.listdir(os.path.join(out1, "C")))
        always = {"C0", "C4", "C6", "C7"}
        per = {}
        for f in cfiles:
            per.setdefault(f.split("-C-")[1].split("-")[0], set()).add(f.split("-C-")[0])
        check("set C: every simulated spec has the control and the guard perturbations",
              sorted(per) == ["1468", "262"] and all(always <= v for v in per.values()), per)
        check("and the manifest counts them", "set C: %d perturbations" % len(cfiles) in man)
        check("and names a spec with no fixture as not simulated",
              re.search(r"not simulated\s+Demon Hunter:Vengeance", man) is not None)
        check("and the excluded dungeon boss", "The Hoardmonger, difficulty 8" in man)
        check("item-use ids from the character file", open(os.path.join(out1, "items.txt")).read().endswith("item 1295247\n"))
        check("trees are written for simulated specs only",
              sorted(os.listdir(os.path.join(out1, "trees"))) == ["1468.tree", "262.tree"])
        blob = all_bytes(out1)
        for frag in ("Zzyxqtest", "Qqvwtest", "Realmname", "0ABCDEF", "Player-"):
            check("no %r in any byte written" % frag, frag.encode() not in blob)
        check("a regeneration is byte-identical", blob == all_bytes(out2))
        # regenerating over an older set removes what no longer belongs
        with open(os.path.join(out1, "A", "stale.fix"), "w") as fh:
            fh.write("x")
        msf.build([log], out1, os.path.join(HERE, "trait_data.inc"), sv, 3, quiet=True)
        check("a stale fixture is removed on regeneration", blob == all_bytes(out1))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def test_predicted_not_a_res():
    print("a failure inferred after a death is not a res (judge 3f)")
    tmp = tempfile.mkdtemp(prefix="specfx_res_")
    try:
        L = ['10/16/2026 10:00:00.000-4  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,1,BUILD_VERSION,12.1.5,PROJECT_ID,1\n',
             "%s  ENCOUNTER_START,3513,\"Kith'ix\",15,20,3095\n" % ts(20.0),
             ci(ts(20.0), A, PRES, TAKEN), ci(ts(20.0), B, ELE, []),
             cast(ts(21.0), "SPELL_CAST_START", A, AN, 361469), cast(ts(21.2), "SPELL_CAST_FAILED", A, AN, 361469),
             cast(ts(22.0), "SPELL_CAST_SUCCESS", B, BN, 188196),
             cast(ts(50.0), "SPELL_CAST_START", B, BN, 188196),          # cut short by the death
             died(ts(50.5), B, BN),
             cast(ts(79.5), "SPELL_CAST_START", A, AN, 361469),       # writer: as logged
             "%s  ENCOUNTER_END,3513,\"Kith'ix\",15,20,0,60000\n" % ts(80.0)]
        log = os.path.join(tmp, "WoWCombatLog-101626_100000.txt")
        with open(log, "w", encoding="utf-8") as fh:
            fh.write("".join(L))
        o = os.path.join(tmp, "o")
        msf.build([log], o, os.path.join(HERE, "trait_data.inc"), None, 3, quiet=True)
        fb = [f for f in os.listdir(os.path.join(o, "A")) if "-%d-" % ELE in f][0]
        b = read_fix(os.path.join(o, "A", fb))
        # a cast open at the death fails at the death (the owner's log: FAILED
        # "Interrupted" 15 ms before UNIT_DIED), not 1 s after its start
        check("the inferred failure is written, predicted, just before the death",
              "30.499 castfailed 188196 predicted" in b["ev"], b["ev"])
        check("the death has no res", b["death"] == ["30.500"] and b["res"] == [], (b["death"], b["res"]))
        # a start just before the end: its failure would fall after ENCOUNTER_END,
        # which the replay would read as a longer pull; nothing outside the pull
        evs, n = msf.predict_failures([(59.5, "begincast", 5, False)])
        kept = msf.within_pull(evs, 60.0)
        check("a last start with no start after it doubles nothing: not unended",
              (msf.unended_starts([(1.0, "begincast", 5)]),
               msf.unended_starts([(1.0, "begincast", 5), (3.0, "begincast", 6)])) == (0, 1))
        check("an inferred failure after the pull's end is not written",
              n == 1 and kept == [(59.5, "begincast", 5, False)], (evs, kept))
        # ADDED (owner, Dec 29): set B's empower with no logged end ends as the
        # game ends it, just before the next cast of another spell
        # (gaps.close_unended); one with its end, or nothing after it, gets none
        evs, n = msf.predict_empower_ends([(10.0, "empowerstart", 7, ""), (10.0, "cast", 7, ""),
                                           (11.0, "cast", 8, ""), (20.0, "empowerstart", 7, ""),
                                           (20.0, "cast", 7, ""), (20.6, "empowerend", 7, ""),
                                           (30.0, "empowerstart", 9, "")])
        check("an unended empower ends just before the next cast of another spell, predicted",
              n == 1 and (10.999, "empowerend", 7, "predicted") in evs, evs)
        # 1.10.3 T10: a cast started in the death's own millisecond is not cut
        # by it (its start is not before the death), so its inferred failure
        # lands AFTER the death. It is still no sign of life: no res.
        # (Since M17.9 this is the one case the res rule's "predicted" filter
        # decides; without it, M17.4 had nothing to bite on.)
        L2 = [L[0], L[1], L[2], L[3], L[4], L[5], L[6],
              cast(ts(50.5), "SPELL_CAST_START", B, BN, 188196), died(ts(50.5), B, BN), L[9], L[10]]
        log2 = os.path.join(tmp, "WoWCombatLog-101626_110000.txt")
        with open(log2, "w", encoding="utf-8") as fh:
            fh.write("".join(L2))
        o2 = os.path.join(tmp, "o2")
        msf.build([log2], o2, os.path.join(HERE, "trait_data.inc"), None, 3, quiet=True)
        fb2 = [f for f in os.listdir(os.path.join(o2, "A")) if "-%d-" % ELE in f][0]
        b2 = read_fix(os.path.join(o2, "A", fb2))
        check("a cast started at the death's own time: its failure falls after the death",
              any(x.endswith("castfailed 188196 predicted") and float(x.split()[0]) > 30.5 for x in b2["ev"]), b2["ev"])
        check("and is not read as a res", b2["death"] == ["30.500"] and b2["res"] == [], (b2["death"], b2["res"]))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def test_sampling():
    print("sampling keeps the cases each tab needs")
    def fx(kill, deaths, res, sub=37):
        return {"kill": kill, "deaths": deaths, "res": res, "events": [], "pre": [], "sub": sub}
    cands = [("a", "", fx(True, [], [])), ("b", "", fx(True, [], [])),
             ("c", "", fx(False, [50.0], [None])), ("d", "", fx(False, [50.0], [(60.0, "resurrect")])),
             ("e", "", fx(True, [], [], sub=36))]
    pick = [c[0] for c in msf.sample(cands, 3)]
    check("a kill, a death and a death with a res first", pick == ["a", "c", "d"], pick)
    pick = [c[0] for c in msf.sample(cands, 4)]
    check("then the other hero tree", pick == ["a", "c", "d", "e"], pick)


def test_set_c():
    print("set C: each perturbation with its expected output")
    base = "\n".join([
        "FIXTURE A-x-p01-1468-1", "format 1", "set A", "source x", "spec 1468 Evoker:Preservation",
        "hero 37 Flameshaper", "enc 3513 15 20", "encname Kith'ix", "outcome wipe", "dur 100.000",
        "castsrc predicted+file", "nocast 1265991 361195"] +
        ["talent %d %d %d" % t for t in TAKEN] + ["death 50.000", "res 60.000 resurrect"] +
        ["ev %.3f cast 361469" % (i * 1.5) for i in range(10)] +          # 0..13.5, 10 casts
        ["ev 30.000 cast 355913", "ev 31.000 cast 355913"] +               # a 15 s gap before 30
        ["end"]) + "\n"
    out = dict(msf.perturb("A-x-p01-1468-1", base, TD))
    names = sorted(n.split("-C-")[0] for n in out)
    # 1.10.3 T4 (ruling 9.1, L12): the set grew by the judge's six new
    # mutations, so this list is longer than "C0 to C7". The intent stands:
    # the exact set is named. A 100 s pull is too short for C9 and C10.
    check("C0 to C7, and L12's C11 to C14 (a 100 s pull has no C9 or C10)",
          names == sorted(["C%d" % i for i in range(8)] + ["C11", "C12a", "C12b", "C13", "C14"]), names)
    fx = {n.split("-C-")[0]: read_fix_text(v) for n, v in out.items()}
    c0 = fx["C0"]
    check("every one names its base and perturbation and expects something",
          all(f["base"] == "A-x-p01-1468-1" and f["perturb"] and f["expect"] for f in fx.values()))
    check("the control makes every guard hold", c0["outcome"] == "kill" and c0["gapcheck"] == "yes"
          and c0["gapversion"] == "2" and c0["bucketn"] == "20" and c0["refdiff"] == "heroic", c0)
    check("and drops the deaths", c0["death"] == [] and c0["res"] == [])
    check("and expects the range", c0["expect"] == ["range"], c0["expect"])
    c1 = fx["C1"]
    n1 = sum(1 for e in c1["ev"] if e.endswith(" cast 361469"))
    check("C1 halves the most-cast ability", n1 == 5 and c1["expect"] == ["below 361469", "leads 361469"],
          (n1, c1["expect"]))
    c2 = fx["C2"]
    check("C2 adds 10 s inside the longest counted gap", c2["dur"] == "110.000"
          and "40.000 cast 355913" in c2["ev"] and "13.500 cast 361469" in c2["ev"]
          and c2["expect"] == ["gaprise 10.0"], (c2["dur"], c2["ev"][-2:]))
    c3 = fx["C3"]
    check("C3 adds a pre-pull proc the client sets aside", "-2.000 cast 361195" in c3["ev"]
          and c3["expect"] == ["countsequal C0", "filtered 361195"], c3["expect"])
    c4 = fx["C4"]
    check("C4 adds a death at 40 % and a res", c4["death"] == ["40.000"] and c4["res"] == ["55.000 resurrect"]
          and c4["expect"] == ["todeath 40.000"], (c4["death"], c4["res"]))
    c5 = fx["C5"]
    check("C5 swaps to the other hero tree", c5["hero"] == "38 Chronowarden" and c5["expect"] == ["bucket 38"]
          and str(HERO["id_trait_node_entry"]) not in " ".join(c5["talent"]), c5["hero"])
    check("C6 gives the bucket 9 logs", fx["C6"]["bucketn"] == "9" and fx["C6"]["expect"] == ["toofew 9"])
    check("C7 moves the reference to another difficulty", fx["C7"]["refdiff"] == "mythic"
          and fx["C7"]["expect"] == ["mismatch mythic"])
    emp = base.replace("ev 30.000 cast 355913", "ev 20.000 empowerstart 357208\nev 20.000 cast 357208\n"
                       "ev 21.000 empowerend 357208\nev 21.500 cast 361469\nev 30.000 cast 355913")
    out8 = dict(msf.perturb("A-x-p01-1468-1", emp, TD))
    c8 = [read_fix_text(v) for n, v in out8.items() if n.startswith("C8-")]
    check("C8 marks an empower's end as an interrupt Warcraft Logs drops",
          len(c8) == 1 and "21.000 empowerend 357208 interrupted" in c8[0]["ev"]
          and c8[0]["expect"] == ["wcldrop 21.000 357208"], c8 and c8[0]["expect"])
    check("no C8 without an empower", not any(n.startswith("C8-") for n in out))
    c2b = [read_fix_text(v) for n, v in out.items() if n.startswith("C2-")][0]
    check("C2 never inserts into a gap with an event inside it", "13.500 cast 361469" in c2b["ev"])
    inside = "\n".join([l for l in base.splitlines() if not l.startswith("ev ")][:-1] +
                        ["ev 0.500 cast 361469", "ev 10.000 castfailed 355913", "ev 30.000 cast 361469", "end"]) + "\n"
    out_in = dict(msf.perturb("A-x-p01-1468-1", inside, TD))
    check("no C2 when the only counted gap has an event inside it",
          not any(n.startswith("C2-") for n in out_in), sorted(out_in))
    again = dict(msf.perturb("A-x-p01-1468-1", base, TD))
    check("set C regenerates byte-identical", again == out)
    pred = base.replace("ev 30.000 cast 355913", "ev 20.000 begincast 361469\nev 20.999 castfailed 361469 predicted\n"
                        "ev 30.000 cast 355913")
    c0p = [read_fix_text(v) for n, v in msf.perturb("A-x-p01-1468-1", pred, TD) if n.startswith("C0-")][0]
    check("set C keeps a predicted failure, still marked", "20.999 castfailed 361469 predicted" in c0p["ev"]
          and not any(e.endswith("interrupted") for e in c0p["ev"]), c0p["ev"])


def test_set_c_l12():
    """1.10.3 T4: ruling 9.1 L12's six mutations, each with its known answer."""
    print("set C, L12: short windows, the one-cast rule, zero-length pulls")
    head = ["FIXTURE A-x-p01-1468-1", "format 2", "set A", "source x", "spec 1468 Evoker:Preservation",
            "hero 37 Flameshaper", "enc 3513 15 20", "encname Kith'ix", "outcome wipe", "dur 300.000",
            "castsrc predicted+file", "nocast 1265991 361195"] + ["talent %d %d %d" % t for t in TAKEN]
    evs = (["ev %.3f cast 361469" % (i * 1.5) for i in range(10)] +                 # 10 casts
           ["ev 30.000 cast 355913", "ev 31.000 cast 355913"] +
           ["ev %.3f cast 355913" % t for t in range(40, 300, 20)])                 # 13 more: 15 casts
    base = "\n".join(head + ["death 50.000", "res 60.000 resurrect"] + evs + ["end"]) + "\n"
    out = dict(msf.perturb("A-x-p01-1468-1", base, TD))
    fx = {n.split("-C-")[0]: read_fix_text(v) for n, v in out.items()}
    check("a 300 s pull has all of C9, C10, C11, C12a, C12b, C13, C14",
          {"C9", "C10", "C11", "C12a", "C12b", "C13", "C14"} <= set(fx), sorted(fx))
    c0 = fx["C0"]
    for n in ("C9", "C10", "C11", "C12a", "C13", "C14"):
        check("%s keeps the control's casts and length" % n, fx[n]["ev"] == c0["ev"] and fx[n]["dur"] == c0["dur"])
    check("C9: a first death at 100 s, no res, expected not compared",
          fx["C9"]["death"] == ["100.000"] and fx["C9"]["res"] == [] and fx["C9"]["expect"] == ["notcompared death 100.000"],
          (fx["C9"]["death"], fx["C9"]["expect"]))
    check("C10: the same at 181 s, expected compared",
          fx["C10"]["death"] == ["181.000"] and fx["C10"]["res"] == [] and fx["C10"]["expect"] == ["compared death 181.000"],
          (fx["C10"]["death"], fx["C10"]["expect"]))
    check("the control has no death (so C9 and C10 move one thing)", c0["death"] == [])
    check("C11: the leading ability's band is narrowed at run time; it must not lead",
          fx["C11"].get("seam") == "narrowlead" and fx["C11"]["expect"] == ["notlead narrowed"], fx["C11"].get("seam"))
    # the second most-cast ability with 3 or more casts: 361469 (10); 355913 has 15
    check("C12a: the chosen row is put one cast above its band, casts untouched",
          fx["C12a"].get("seam") == "refband 361469 onecast 0" and fx["C12a"]["expect"] == ["leadsame C0 361469"],
          (fx["C12a"].get("seam"), fx["C12a"]["expect"]))
    n0 = sum(1 for e in c0["ev"] if e.endswith("cast 361469"))
    n1 = sum(1 for e in fx["C12b"]["ev"] if e.endswith("cast 361469"))
    check("C12b: one cast of it removed, the same band (counted from the cast put back)",
          (n0, n1) == (10, 9) and fx["C12b"].get("seam") == "refband 361469 onecast 1"
          and fx["C12b"]["expect"] == ["leadsame C0 361469"], (n0, n1, fx["C12b"].get("seam")))
    check("C12b removes nothing else", len(c0["ev"]) - len(fx["C12b"]["ev"]) == 1
          and [e for e in c0["ev"] if not e.endswith("cast 361469")] == [e for e in fx["C12b"]["ev"] if not e.endswith("cast 361469")])
    check("C13: a 0.0 s pull with no death joins the history; everything drawn must equal the control's",
          fx["C13"].get("histpull") == "0.000 -" and fx["C13"]["expect"] == ["drawnsame C0"], fx["C13"].get("histpull"))
    check("C14: a 1.0 s pull with a death joins it; one more pull and one more death",
          fx["C14"].get("histpull") == "1.000 0.500" and fx["C14"]["expect"] == ["pullcounts 1 1"], fx["C14"].get("histpull"))
    short = base.replace("dur 300.000", "dur 189.000")
    names = {n.split("-C-")[0] for n, _v in msf.perturb("A-x-p01-1468-1", short, TD)}
    check("no C9 or C10 on a pull under 190 s (181 s must sit inside it)", not ({"C9", "C10"} & names), sorted(names))
    few = base.replace("ev 30.000 cast 355913\nev 31.000 cast 355913\n", "")
    few = "\n".join(l for l in few.splitlines() if "cast 355913" not in l or l in ("ev 40.000 cast 355913", "ev 60.000 cast 355913")) + "\n"
    f2 = {n.split("-C-")[0]: read_fix_text(v) for n, v in msf.perturb("A-x-p01-1468-1", few, TD)}
    check("C12 falls back to the most-cast ability when no other has 3 casts",
          f2["C12a"].get("seam") == "refband 361469 onecast 0", f2["C12a"].get("seam"))
    one = "\n".join(head + ["ev 5.000 cast 361469", "ev 9.000 cast 361469", "end"]) + "\n"
    names = {n.split("-C-")[0] for n, _v in msf.perturb("A-x-p01-1468-1", one, TD)}
    check("no C12 when no ability has 3 casts", not ({"C12a", "C12b"} & names), sorted(names))
    check("L12's set regenerates byte-identical", dict(msf.perturb("A-x-p01-1468-1", base, TD)) == out)
    check("the manifest's list names every one", all(any(p.startswith(n + "-") for p in msf.PERTURBATIONS)
                                                    for n in ("C9", "C10", "C11", "C12a", "C12b", "C13", "C14")), msf.PERTURBATIONS)


def read_fix_text(text):
    out = {"talent": [], "ev": [], "death": [], "res": [], "spell": [], "expect": []}
    for line in text.splitlines():
        k, _, v = line.partition(" ")
        if k in out:
            out[k].append(v)
        else:
            out[k] = v
    return out


def real_names(paths):
    names = set()
    rx = re.compile(r',Player-[^,]+,"([^"-]+)-')
    for p in paths:
        with open(p, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if "COMBATANT_INFO" in line:
                    continue
                for m in rx.finditer(line):
                    names.add(m.group(1))
    return names


def test_real_logs():
    logs = sorted(glob.glob(LOGS))
    if not logs:
        print("the owner's logs: not present here, skipped")
        return
    print("the owner's logs (%d)" % len(logs))
    tmp = tempfile.mkdtemp(prefix="specfx_real_")
    try:
        o1, o2 = os.path.join(tmp, "1"), os.path.join(tmp, "2")
        sv = SV if os.path.isfile(SV) else None
        s1 = msf.build(logs, o1, os.path.join(HERE, "trait_data.inc"), sv, 3, quiet=True)
        s2 = msf.build(logs, o2, os.path.join(HERE, "trait_data.inc"), sv, 3, quiet=True)
        b1 = all_bytes(o1)
        check("regenerated from the same logs: byte-identical", b1 == all_bytes(o2))
        man = open(os.path.join(o1, "MANIFEST.txt"), encoding="utf-8").read()
        ul = [l for l in man.splitlines() if l.startswith("unended cast starts:")]
        check("no unended cast start left for players who did not write the log (judge 3f)",
              len(ul) == 1 and " 0 in other players' " in ul[0], ul)
        print("        " + (ul[0] if ul else "no unended line"))
        check("the same coverage both times", s1 == s2, (s1, s2))
        names = real_names(logs)
        # Whole words only, and a word the tool writes from game data
        # (a talent, hero tree, spec or boss name) or from its own
        # vocabulary is not a leak: a player named "Archon" collides
        # with the hero tree, not with anything read from that player.
        text = "\n".join(ln for ln in b1.decode("utf-8", "replace").splitlines()
                         if not ln.startswith("sha256 "))     # hex digests are not words
        words = set(w.lower() for w in WORD.findall(text))
        game = set()
        for r in TD.rows:
            game |= set(w.lower() for w in WORD.findall(r["name"] or ""))
        for v in trait_data.HERO_TREE_NAMES.values():
            game |= set(w.lower() for w in WORD.findall(v))
        for c, sp in trait_data.SPEC_ID_NAMES.values():
            game |= set(w.lower() for w in WORD.findall(c + " " + sp))
        for line in open(os.path.join(o1, "MANIFEST.txt"), encoding="utf-8"):
            if not line.startswith("sha256"):
                game |= set(w.lower() for w in WORD.findall(line))
        for f in os.listdir(os.path.join(o1, "A")):
            for line in open(os.path.join(o1, "A", f), encoding="utf-8"):
                if line.startswith(("encname ", "spell ")):     # boss and spell names: game data
                    game |= set(w.lower() for w in WORD.findall(line.split(" ", 1)[1]))
        if os.path.exists(os.path.join(o1, "names.txt")):
            for line in open(os.path.join(o1, "names.txt"), encoding="utf-8"):
                game |= set(w.lower() for w in WORD.findall(line))
        leaked = sorted(n for n in names if n.lower() in words and n.lower() not in game)
        check("none of the %d player names in the logs reaches a fixture" % len(names), not leaked,
              ["<%d chars>" % len(n) for n in leaked[:3]])
        coll = sorted(n for n in names if n.lower() in words and n.lower() in game)
        print("        (%d names are also game words the tool writes, e.g. hero tree names; not leaks)"
              % len(coll))
        check("no GUID reaches a fixture", b"Player-" not in b1)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    test_synthetic()
    test_predicted_not_a_res()
    test_sampling()
    test_set_c()
    test_set_c_l12()
    test_real_logs()
    print("MAKE_SPEC_FIXTURES TESTS %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
    sys.exit(1 if failed else 0)
