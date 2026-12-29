#!/usr/bin/env python3
"""1.10.3 T11: the gate compares a new reference with the one it replaces,
and reads the build's log.

The 2026-11-16 --fresh build lost 6 specs on Nymrissa and 38 of 40 on
Kith'ix to Warcraft Logs 503s, and the gate printed `ok` throughout
("297 profiles with hero data, 407 buckets", against 339 and 467 before).
Now:
  * an encounter that loses specs against the previous reference blocks,
    naming the encounter and the specs;
  * a previous encounter missing from the new reference blocks;
  * fewer hero profiles or buckets is said, with both numbers;
  * the same shape is a note;
  * a build log with failed Warcraft Logs queries blocks (the new
    "FAILED QUERIES" block, and the old code's 5xx lines and "could not
    resolve encounter");
  * with no --previous, the newest stamped copy in
    %USERPROFILE%/hindsight-builds that is not the package's own file is
    used; with none, it says the comparison was NOT run (never a pass).
"""
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import release_gate as rg  # noqa: E402

failed = 0


def check(name, cond, got=None):
    global failed
    if cond:
        print("  ok    " + name)
    else:
        failed += 1
        print("  FAIL  %s%s" % (name, "" if got is None else "  (got %r)" % (got,)))


def specdata(encs):
    """A SpecData.lua in the emitter's layout: {eid: (name, [spec keys])}."""
    out = ['NS.Reference = NS.Reference or {}', 'NS.Reference.__byEncounter = {}']
    for eid, (name, specs) in encs.items():
        out.append('NS.Reference.__byEncounter["%s"] = { __name = "%s", __zone = "The Venomous Abyss", __kind = "raid" }' % (eid, name))
        out.append("for k, v in pairs({")
        for s in specs:
            out.append('    ["%s"] = {' % s)
            out.append("        samples = 25,")
            out.append("    },")
        out.append('}) do NS.Reference.__byEncounter["%s"][k] = v end' % eid)
    return "\n".join(out) + "\n"


SPECS = ["Evoker:Preservation", "Evoker:Augmentation", "Mage:Fire", "Demon Hunter:Havoc"]
PREV = {"3379": ("Nymrissa Wavecaller", SPECS), "3513": ("Kith'ix", SPECS), "3470": ("Nek'zali", SPECS)}
NOW = {"3379": ("Nymrissa Wavecaller", SPECS[1:3]), "3513": ("Kith'ix", SPECS[:2]), "3470": ("Nek'zali", SPECS)}

tmp = tempfile.mkdtemp(prefix="gate_ref_")
try:
    def write(name, text):
        p = os.path.join(tmp, name)
        with open(p, "w", encoding="utf-8") as fh:
            fh.write(text)
        return p

    prev, now = write("SpecData-prev.lua", specdata(PREV)), write("SpecData.lua", specdata(NOW))

    print("an encounter that loses specs blocks")
    sp, sn = rg.reference_shape(prev), rg.reference_shape(now)
    check("the shape reads specs per encounter", len(sp["encounters"]["3513"]) == 4 and len(sn["encounters"]["3513"]) == 2,
          {k: len(v) for k, v in sn["encounters"].items()})
    res = rg.compare_references(sp, sn)
    blocks = [m for lvl, m in res if lvl == "block"]
    check("Kith'ix blocks, naming what it lost",
          any("Kith'ix (3513)" in m and "4 to 2" in m and "Mage:Fire" in m for m in blocks), blocks)
    check("Nymrissa blocks too", any("Nymrissa Wavecaller (3379)" in m and "4 to 2" in m for m in blocks), blocks)
    check("an unchanged encounter does not", not any("3470" in m for m in blocks), blocks)

    print("a missing encounter blocks; fewer hero profiles is said; the same shape is a note")
    gone = dict(NOW)
    gone.pop("3470")
    res = rg.compare_references(sp, rg.reference_shape(write("SpecData-gone.lua", specdata(gone))))
    check("Nek'zali missing blocks", any(lvl == "block" and "Nek'zali (3470)" in m and "missing" in m for lvl, m in res), res)
    sp2, sn2 = dict(sp, hero=(339, 467)), dict(sp, hero=(297, 407))
    res = rg.compare_references(sp2, sn2)
    check("fewer hero profiles and buckets, both numbers",
          any("339" in m and "297" in m and "467" in m and "407" in m for _l, m in res), res)
    res = rg.compare_references(sp, sp)
    check("the same shape is a note", res and all(lvl == "note" for lvl, _m in res), res)
    other = rg.reference_shape(write("SpecData-other.lua", specdata({"9999": ("Next tier", SPECS)})))
    res = rg.compare_references(sp, other)
    check("a different encounter set (a new tier) is not compared, and says NOT",
          any(lvl == "advisory" and "NOT" in m for lvl, m in res) and not any(lvl == "block" for lvl, _m in res), res)

    print("a build log with failed queries blocks")
    # CHANGED (owner, Dec 29): a log counts as clean only with build output in
    # it; every blueprint_fetch log opens with its trait data line
    TRAIT = "  trait data: build 12.1.5.70391, 795 hero entries\n"
    new_log = write("new.log", TRAIT + "-- encounter 3513 --\n  FAILED QUERIES: 3 Warcraft Logs queries failed\n")
    old_log = write("old.log", TRAIT + "-- encounter 3470 --\n  40 specs for Nek'zali\n-- encounter 3379 --\n"
                    "  [HTTP 503] https://www.warcraftlogs.com/api/v2/client\n"
                    "  [HTTP 502] https://www.warcraftlogs.com/api/v2/client\n"
                    "-- encounter 3513 --\n  (could not resolve encounter 3513)\n"
                    "  [HTTP 503] https://www.warcraftlogs.com/api/v2/client\n")
    rio_log = write("rio.log", TRAIT + "-- encounter 3429 --\n  [HTTP 500] https://raider.io/api/v1/characters/profile\n")
    clean = write("clean.log", TRAIT + "-- encounter 3470 --\n  40 specs for Nek'zali\n")
    lvl, msg = rg.read_build_log(new_log)
    check("the new FAILED QUERIES block blocks", lvl == "block", (lvl, msg))
    lvl, msg = rg.read_build_log(old_log)
    check("the old code's 5xx lines block, per encounter", lvl == "block" and "3379: 2" in msg and "3513: 1" in msg, (lvl, msg))
    check("and the failed lookup is named", "could not resolve encounter 3513" in msg, msg)
    lvl, msg = rg.read_build_log(rio_log)
    check("Raider.io 5xx (build strings) is advisory, not a block", lvl == "advisory", (lvl, msg))
    lvl, msg = rg.read_build_log(clean)
    check("a clean log is a note", lvl == "note", (lvl, msg))

    # ADDED (owner, Dec 29): PowerShell's `>` writes UTF-16; read as UTF-8 such
    # a log matched nothing and passed as clean
    def write_bytes(name, b):
        q = os.path.join(tmp, name)
        with open(q, "wb") as fh:
            fh.write(b)
        return q
    bad = TRAIT + "-- encounter 3513 --\n  FAILED QUERIES: 3 Warcraft Logs queries failed\n"
    for enc, label in (("utf-16", "UTF-16 with its mark"), ("utf-16-le", "UTF-16 LE, no mark"),
                       ("utf-16-be", "UTF-16 BE, no mark"), ("utf-8-sig", "UTF-8 with its mark")):
        lvl, msg = rg.read_build_log(write_bytes("bad-%s.log" % enc, bad.encode(enc)))
        check("%s: failed queries still block" % label, lvl == "block" and "failed queries" in msg, (lvl, msg))
        lvl, msg = rg.read_build_log(write_bytes("clean-%s.log" % enc, (TRAIT + "-- encounter 3470 --\n").encode(enc)))
        check("%s: a clean log is a note" % label, lvl == "note", (lvl, msg))
    lvl, msg = rg.read_build_log(write_bytes("junk.log", b"\xff\x00\xd8\x00\x00\xdc\x80\x81"))
    check("a log neither UTF-8 nor UTF-16 blocks, never clean", lvl == "block" and "unreadable" in msg, (lvl, msg))
    lvl, msg = rg.read_build_log(write("empty.log", ""))
    check("an empty log blocks, never clean", lvl == "block" and "unreadable" in msg, (lvl, msg))
    lvl, msg = rg.read_build_log(write("other.log", "-- encounter 3470 --\n"))
    check("a file with no build output blocks, never clean", lvl == "block" and "no build output" in msg, (lvl, msg))
    lvl, msg = rg.read_build_log(os.path.join(tmp, "nowhere.log"))
    check("a missing log blocks", lvl == "block" and "unreadable" in msg, (lvl, msg))

    print("the previous reference is found, never the package's own file")
    home = os.path.join(tmp, "home")
    builds = os.path.join(home, "hindsight-builds")
    os.makedirs(builds)
    shutil.copy(now, os.path.join(builds, "SpecData-88c4d74e56f1.lua"))     # the package's own copy
    shutil.copy(prev, os.path.join(builds, "SpecData-283dba547a4a.lua"))
    os.utime(os.path.join(builds, "SpecData-283dba547a4a.lua"), (1, 1))      # older
    got = rg.find_previous(now, env={"USERPROFILE": home})
    check("the stamped copy that differs from the package", got and got.endswith("SpecData-283dba547a4a.lua"), got)
    check("none there: None", rg.find_previous(now, env={"USERPROFILE": os.path.join(tmp, "nobody")}) is None)

    print("wired into the gate")
    rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
    rg.check_reference_history(tmp, previous=prev, build_log=old_log)
    check("blocks on both", len(rg.BLOCKERS) >= 2, [b[0] for b in rg.BLOCKERS])
    rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
    rg.check_reference_history(tmp, previous=None, build_log=None, env={"USERPROFILE": os.path.join(tmp, "nobody")})
    check("no previous reference: NOT compared, an advisory",
          any("NOT" in a[0] for a in rg.ADVISORIES) and not rg.BLOCKERS, (rg.ADVISORIES, rg.BLOCKERS))
    # the gate's main() runs it, with the arguments it was given (a removal
    # check: the whole gate takes minutes to run, the call is one line)
    import inspect
    src = inspect.getsource(rg.main)
    check("main() runs the check with --previous and --build-log",
          "check_reference_history(d, args.previous, args.build_log)" in src)
    a = rg.parse_args(["Hindsight", "--previous", "p.lua", "--build-log", "b.log"])
    check("the gate takes --previous and --build-log", (a.target, a.previous, a.build_log) == ("Hindsight", "p.lua", "b.log"), a)

    print("1.10.4, ruling 14.15: a new reference needs --previous and --build-log")
    REL = "e0efdd774482ed4bd339222a7fd854f8c5225cc4758836994e91f876ce99ecf7"
    NEW = "c3c3707b4d9a6efb551e3a0dae51bb2de31ecd4ab301e61cc1933625ad6c6316"

    def pkg(name, sha):
        d = os.path.join(tmp, name)
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "SpecData.lua"), "w", encoding="utf-8") as fh:
            fh.write('NS.ReferenceMeta = { generated = "2026-11-18", sha256 = "%s" }\n' % sha + specdata(NOW))
        return d
    newpkg, oldpkg = pkg("pkg_new", NEW), pkg("pkg_old", REL)
    prev_rel = os.path.join(pkg("prev", REL), "SpecData.lua")
    rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
    is_new = rg.check_new_reference(newpkg, None, None)
    want = ("BLOCKED: a new reference (c3c3707b4d9a) needs --previous <last released SpecData.lua> and --build-log "
            "<the build's log>")
    check("the new reference and no arguments: BLOCKED, word for word, as a blocker (not an advisory)",
          is_new and [b[0] for b in rg.BLOCKERS] == [want] and not any(want in a[0] for a in rg.ADVISORIES),
          (rg.BLOCKERS, rg.ADVISORIES))
    rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
    rg.check_new_reference(newpkg, prev_rel, None)
    check("--previous alone still blocks", [b[0] for b in rg.BLOCKERS] == [want], rg.BLOCKERS)
    rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
    is_new = rg.check_new_reference(newpkg, prev_rel, clean)
    check("both given: no blocker, and the package is gated as new", is_new and not rg.BLOCKERS, rg.BLOCKERS)
    rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
    rg.check_new_reference(newpkg, os.path.join(newpkg, "SpecData.lua"), clean)
    check("--previous that is not the last release's reference blocks",
          any("--previous is reference c3c3707b4d9a" in b[0] for b in rg.BLOCKERS), rg.BLOCKERS)
    rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
    is_new = rg.check_new_reference(oldpkg, None, None)
    check("the released reference (e0efdd774482) and no arguments: no blocker", not is_new and not rg.BLOCKERS,
          rg.BLOCKERS)
    src = inspect.getsource(rg.main)
    check("main() runs it, and passes the answer to the simulation and set B",
          "check_new_reference(d, args.previous, args.build_log)" in src and "check_simulation(d, new_ref)" in src
          and "check_calibration(d, new_ref)" in src)
    check("a new reference runs every set A fixture twice under Lua 5.4 (14.16d)",
          '"--repeat-set-a" if new_reference else "--repeat-sample"' in inspect.getsource(rg.check_simulation))

    print("the Heroic build's log is read too (owner, Dec 29)")
    hpkg = os.path.join(tmp, "pkg_heroic")
    os.makedirs(hpkg, exist_ok=True)
    with open(os.path.join(hpkg, "SpecData_Shared.lua"), "w", encoding="utf-8") as fh:
        fh.write('NS.ReferenceByDifficulty["heroic"] = { meta = { sha256 = "%s" } }\n' % NEW)
    for pk_, log, new_, want in ((hpkg, new_log, True, "block"), (hpkg, clean, True, "note"),
                                 (hpkg, rio_log, False, "advisory"), (hpkg, None, True, "block"),
                                 (hpkg, None, False, None), (newpkg, None, True, None),
                                 (newpkg, clean, True, "advisory")):
        rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
        rg.check_heroic_log(pk_, log, new_)
        got = "block" if rg.BLOCKERS else "advisory" if rg.ADVISORIES else "note" if rg.NOTES else None
        check("%s, log %s, new %s: %s" % ("Heroic data" if pk_ == hpkg else "no Heroic data",
                                         os.path.basename(log) if log else "none", new_, want), got == want,
              (rg.BLOCKERS, rg.ADVISORIES, rg.NOTES))
    rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
    rg.check_heroic_log(hpkg, None, True)
    check("the missing Heroic log is named", any("--heroic-build-log" in b[0] for b in rg.BLOCKERS), rg.BLOCKERS)
    rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
    rg.check_heroic_log(hpkg, new_log, True)
    check("a Heroic block says Heroic", rg.BLOCKERS and rg.BLOCKERS[0][0].startswith("Heroic "), rg.BLOCKERS)
    check("main() runs it with --heroic-build-log and the new-reference answer",
          "check_heroic_log(d, args.heroic_build_log, new_ref)" in inspect.getsource(rg.main))
    a = rg.parse_args(["Hindsight", "--heroic-build-log", "h.log"])
    check("the gate takes --heroic-build-log", a.heroic_build_log == "h.log", a)

    print("test_reemit gets 600 s, every other test 180 s (owner, Dec 29)")
    check("test_reemit's limit", rg.TIMEOUT_TEST_LONG == {"test_reemit.py": 600}, rg.TIMEOUT_TEST_LONG)
    check("the others'", rg.TIMEOUT_TEST == 180, rg.TIMEOUT_TEST)

    print("14.16a: the reference-rows line")
    import reference_rows
    rec = reference_rows.result_path("e0efdd774482", "c3c3707b4d9a")
    had = os.path.exists(rec)
    saved = open(rec, encoding="utf-8").read() if had else None
    try:
        for line, blocks in (("reference rows: 50 placed ids differ across 20 specs (20 castLinks, 5 under 5 players, "
                              "20 absent, 5 identity or other tree, 0 other)", False),
                             ("reference rows: 51 placed ids differ across 20 specs (20 castLinks, 5 under 5 players, "
                              "20 absent, 5 identity or other tree, 1 other)", True)):
            with open(rec, "w", encoding="utf-8") as fh:
                fh.write("# test\n" + line + "\n")
            rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
            rg.check_reference_rows(newpkg, prev_rel)
            got = bool(rg.BLOCKERS)
            check("%s: %s" % ("1 other" if blocks else "0 other", "blocks" if blocks else "an advisory, printed whole"),
                  got == blocks and (blocks or any(a[0] == line for a in rg.ADVISORIES)), (rg.BLOCKERS, rg.ADVISORIES))
        os.remove(rec)
        rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
        rg.check_reference_rows(newpkg, prev_rel)
        check("no record for the pair: blocks, NOT computed", any("NOT computed" in b[0] for b in rg.BLOCKERS), rg.BLOCKERS)
    finally:
        if had:
            with open(rec, "w", encoding="utf-8") as fh:
                fh.write(saved)
        elif os.path.exists(rec):
            os.remove(rec)

    print("15.3: a reference without castRule 2 blocks")
    for meta, want_block in (('castRule = 2,', False), ('castRule = 1,', True), ('', True)):
        d = os.path.join(tmp, "pkg_cr%d" % len(meta))
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "SpecData.lua"), "w", encoding="utf-8") as fh:
            fh.write('NS.ReferenceMeta = { generated = "2026-11-18", %s sha256 = "%s" }\n' % (meta, NEW))
        rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
        rg.check_cast_rule(d)
        msg = [b[0] for b in rg.BLOCKERS]
        check("ReferenceMeta %s: %s" % (meta or "no castRule", "BLOCKED" if want_block else "no blocker"),
              bool(msg) == want_block and (not want_block or msg[0] == (
                  "BLOCKED: reference c3c3707b4d9a counts same-id repeats the client drops (castRule %s); rebuild "
                  "with --recount-from-cache" % ("1" if "1" in meta else "missing"))), msg)
    check("main() runs it", "check_cast_rule(d)" in inspect.getsource(rg.main))

    print("15.2: a new package must not carry the last release's version")
    rel = os.path.join(tmp, "released.txt")
    pk = os.path.join(tmp, "pkg_ver")
    os.makedirs(pk, exist_ok=True)
    def toc(v):
        with open(os.path.join(pk, "Hindsight.toc"), "w") as fh:
            fh.write("## Title: Hindsight\n## Version: %s\nCore.lua\n" % v)
    toc("1.10.3")
    with open(rel, "w") as fh:
        fh.write("1.10.3 %s %s\n" % (REL, rg.package_digest(pk)))
    rg.BLOCKERS.clear(); rg.check_version_bumped(pk, rel)
    check("the released package itself, 1.10.3: no blocker", not rg.BLOCKERS, rg.BLOCKERS)
    with open(os.path.join(pk, "Core.lua"), "w") as fh:
        fh.write("-- changed\n")
    rg.BLOCKERS.clear(); rg.check_version_bumped(pk, rel)
    check("a changed package still 1.10.3: BLOCKED word for word",
          [b[0] for b in rg.BLOCKERS] == ["BLOCKED: version 1.10.3 is the last release's; bump Hindsight.toc"], rg.BLOCKERS)
    toc("1.10.4")
    rg.BLOCKERS.clear(); rg.check_version_bumped(pk, rel)
    check("the same change at 1.10.4: no blocker", not rg.BLOCKERS, rg.BLOCKERS)
    check("main() runs it", "check_version_bumped(d)" in inspect.getsource(rg.main))

    print("14.17: set B's line")
    ok = ["calibration (set B): 7000 top players' logs replayed ... runtime 9.0 min -> PASS", "  advisory: x"]
    bad = ["calibration (set B): 7000 top players' logs replayed ... runtime 9.0 min -> BLOCKED", "  block: lead on 900"]
    for lines, rc, new, want_block in ((ok, 0, True, False), (bad, 1, True, True), (ok, 1, True, True),
                                       (["calibration (set B) NOT run: needs --fresh build cache"], 0, True, True),
                                       (["calibration (set B) NOT run: needs --fresh build cache"], 0, False, False)):
        rg.BLOCKERS.clear(); rg.NOTES.clear(); rg.ADVISORIES.clear()
        rg.report_calibration(lines, rc, new)
        check("%s, exit %d, %s reference: %s" % (lines[0][-25:], rc, "new" if new else "released",
                                                 "blocks" if want_block else "does not block"),
              bool(rg.BLOCKERS) == want_block, (rg.BLOCKERS, rg.NOTES, rg.ADVISORIES))
finally:
    shutil.rmtree(tmp, ignore_errors=True)

print("GATE REFERENCE %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
