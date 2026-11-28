#!/usr/bin/env python3
"""Tank reference data.

Every tank spec has been fetched with metric=dps, so the reference for
a Blood DK has been the fifteen Blood DKs who did the most DAMAGE.

The obvious fix - identify tank busters, check whether they were
mitigated - does not survive maintenance. WoWAnalyzer implements
exactly that, keyed on a per-boss `softMitigationChecks` list, and one
of its 61 boss files carries the data. Per-boss curation is a debt that
resets every tier, and a stale list coaches against the wrong
abilities without failing.

So these test what needs no boss knowledge: mitigation uptime, damage
taken, and the guards that keep a wrong number from being printed as a
fact.
"""


import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from blueprint_fetch import TANK_MITIGATION, is_tank_spec


class FakeWCL:
    """Stands in for the client, returning canned tables."""

    def __init__(self, damage=None, buffs=None, raise_on=None):
        self.damage, self.buffs, self.raise_on = damage, buffs, raise_on

    def _table(self, code, fight, src, data_type, extra=""):
        if self.raise_on == data_type:
            raise RuntimeError("boom")
        return self.damage if data_type == "DamageTaken" else self.buffs


def bind(fake):
    """Borrow the real method, feed it the fake's tables."""
    from blueprint_fetch import WCL
    fake.tank_tables = WCL.tank_tables.__get__(fake, FakeWCL)
    return fake


FIGHT = {"startTime": 0, "endTime": 300000}      # 300 seconds

failed = 0


def check(label, got, want):
    global failed
    ok = got == want
    if not ok:
        failed += 1
    print("  %s %-52s got %-16s want %s"
          % ("ok " if ok else "FAIL", label, repr(got)[:16], repr(want)[:16]))


def main():
    global failed

    print("the config covers exactly the tank specs")
    # THE KEY FORMAT MUST MATCH. The first version keyed on
    # "DeathKnight:Blood" while TANK_SPECS says ("Death Knight",
    # "Blood") - they never match, so every tank would have silently
    # received no mitigation data while the run reported success.
    from blueprint_fetch import TANK_SPECS, tank_buffs
    check("no tank spec lacks config",
          sorted(set(TANK_SPECS) - set(TANK_MITIGATION)), [])
    check("no config for a non-tank",
          sorted(set(TANK_MITIGATION) - set(TANK_SPECS)), [])
    check("six tank specs", len(TANK_MITIGATION), 6)
    check("Guardian is a tank", is_tank_spec("Druid", "Guardian"), True)
    check("Balance is not", is_tank_spec("Druid", "Balance"), False)
    check("spaced class names resolve",
          is_tank_spec("Death Knight", "Blood"), True)
    check("and return buffs", tank_buffs("Death Knight", "Blood"), [195181])
    check("a non-tank returns nothing", tank_buffs("Druid", "Balance"), [])
    from blueprint_fetch import tank_buttons
    for key, buttons in TANK_MITIGATION.items():
        for b in buttons:
            ok = (isinstance(b, dict) and isinstance(b.get("id"), int)
                  and b["id"] > 0 and b.get("auras")
                  and all(isinstance(a, int) and a > 0 for a in b["auras"]))
            if not ok:
                print("  FAIL bad button for %s: %r" % (key, b))
                failed += 1
    check("every spec has usable buttons", True, True)

    print("the buff ids are AURA ids, not cast ids")
    # THE BUG THIS SHAPE EXISTS FOR. tank_tables matches on the Buffs
    # table's `guid`, which is the aura. For these three the button and
    # the buff it applies are different spells sharing a NAME, so the
    # original check - resolve each id's name in the client data -
    # passed while the table asked for cast ids a buff list can never
    # contain. Uptime came back empty, damage taken did not, and the
    # record looked valid.
    #
    # Confirmed twice, so this is a pin and not a preference:
    #   SimC 12.1.0.69497   spell.shield_block_buff = find_spell(132404)
    #                       spells.sotr_buff        = find_spell(132403)
    #                       spec.demon_spikes_buff  = find_spell(203819)
    #   shipped SpecData    2565, 53600 and 203720 appear in the cast
    #                       rates; 132404, 132403 and 203819 never do.
    SPLIT = {
        ("Warrior", "Protection"):      (2565,   132404),
        ("Paladin", "Protection"):      (53600,  132403),
        ("Demon Hunter", "Vengeance"):  (203720, 203819),
    }
    for spec, (cast_id, aura_id) in SPLIT.items():
        got = None
        for b in tank_buttons(*spec):
            if b["id"] == cast_id:
                got = b["auras"]
        check("%s %s asks for the aura" % spec, got, [aura_id])

    print("uptime is reported under the BUTTON id")
    # The addon compares against the id a player recognises and the id
    # its own tracking keys on. Making it translate 132404 back to
    # Shield Block would be a second copy of this mapping.
    w = bind(FakeWCL(damage={"entries": [{"total": 100}]},
                     buffs={"auras": [{"guid": 132404,
                                       "totalUptime": 150000}]}))
    r = w.tank_tables("abc", FIGHT, 1,
                      [{"id": 2565, "auras": [132404]}])
    check("keyed on the cast id", list(r["mitigation"]), ["2565"])
    check("with the aura's uptime", r["mitigation"]["2565"], 0.5)

    print("two aura ids for one button take the max, not the sum")
    # Celestial Brew resolves to two ids. They are one buff, so adding
    # them would invent uptime that never happened - and could break
    # 100% on a button that was up for half the fight.
    w = bind(FakeWCL(damage={"entries": [{"total": 100}]},
                     buffs={"auras": [{"guid": 322507, "totalUptime": 150000},
                                      {"guid": 425965, "totalUptime": 90000}]}))
    r = w.tank_tables("abc", FIGHT, 1,
                      [{"id": 322507, "auras": [322507, 425965]}])
    check("one row, not two", list(r["mitigation"]), ["322507"])
    check("the larger of the two", r["mitigation"]["322507"], 0.5)

    print("the old flat shape still measures something")
    # A caller passing bare ints is the previous config shape. Matching
    # nothing and reporting a clean empty result is the failure this
    # structure exists to stop, so the shorthand is coerced rather than
    # ignored.
    w = bind(FakeWCL(damage={"entries": [{"total": 100}]},
                     buffs={"auras": [{"guid": 195181,
                                       "totalUptime": 300000}]}))
    r = w.tank_tables("abc", FIGHT, 1, [195181])
    check("bare int works", r["mitigation"]["195181"], 1.0)

    print("a normal tank parse")
    w = bind(FakeWCL(
        damage={"entries": [{"total": 900000}, {"total": 300000}]},
        buffs={"auras": [{"guid": 192081, "totalUptime": 213000}]}))
    r = w.tank_tables("abc", FIGHT, 1, [192081])
    check("damage taken summed", r["damageTaken"], 1200000)
    check("dtps over the fight", r["dtps"], 4000.0)
    check("uptime as a fraction", r["mitigation"]["192081"], 0.71)
    check("fight length recorded", r["seconds"], 300)

    print("two mitigations stay separate")
    # Summing would report >100%; averaging would hide a tank who keeps
    # one perfectly and never presses the other.
    w = bind(FakeWCL(
        damage={"entries": [{"total": 100}]},
        buffs={"auras": [{"guid": 2565, "totalUptime": 150000},
                         {"guid": 190456, "totalUptime": 240000}]}))
    r = w.tank_tables("abc", FIGHT, 1, [2565, 190456])
    check("both reported", sorted(r["mitigation"]), ["190456", "2565"])
    check("shield block", r["mitigation"]["2565"], 0.5)
    check("ignore pain", r["mitigation"]["190456"], 0.8)

    print("impossible uptime is dropped, not printed")
    # A buff cannot be up longer than the fight. 340% as a fact is
    # worse than a gap.
    w = bind(FakeWCL(damage={"entries": [{"total": 100}]},
                     buffs={"auras": [{"guid": 192081,
                                       "totalUptime": 1020000}]}))
    r = w.tank_tables("abc", FIGHT, 1, [192081])
    check("not reported", r["mitigation"], {})

    print("buffs we did not ask about are ignored")
    w = bind(FakeWCL(damage={"entries": [{"total": 100}]},
                     buffs={"auras": [{"guid": 999999, "totalUptime": 300000},
                                      {"guid": 192081, "totalUptime": 150000}]}))
    r = w.tank_tables("abc", FIGHT, 1, [192081])
    check("only the tracked one", list(r["mitigation"]), ["192081"])

    print("a half-record is never returned")
    # A mitigation percentage computed against an unknown fight length
    # is not a smaller truth, it is a wrong one.
    check("no damage table", bind(FakeWCL(damage=None, buffs={})).tank_tables(
        "abc", FIGHT, 1, [192081]), None)
    check("no buff table", bind(FakeWCL(damage={}, buffs=None)).tank_tables(
        "abc", FIGHT, 1, [192081]), None)
    check("zero-length fight",
          bind(FakeWCL(damage={}, buffs={})).tank_tables(
              "abc", {"startTime": 5, "endTime": 5}, 1, [192081]), None)
    check("missing times",
          bind(FakeWCL(damage={}, buffs={})).tank_tables(
              "abc", {}, 1, [192081]), None)

    print("a failing table costs one parse, not the rebuild")
    for which in ("DamageTaken", "Buffs"):
        try:
            r = bind(FakeWCL(damage={}, buffs={},
                             raise_on=which)).tank_tables(
                "abc", FIGHT, 1, [192081])
        except Exception as exc:                      # noqa: BLE001
            print("  FAIL %s raised: %s" % (which, exc))
            failed += 1
            r = "raised"
        if r is not None and r != "raised":
            print("  FAIL %s returned a record anyway" % which)
            failed += 1
    check("both failures contained", True, True)

    print("garbage fields cannot raise")
    for bad in ({"entries": [{"total": "abc"}]}, {"entries": [None]},
                {"entries": "nope"}, {}):
        for badbuff in ({"auras": [{"guid": "x", "totalUptime": "y"}]},
                        {"auras": [None]}, {}):
            try:
                bind(FakeWCL(damage=bad, buffs=badbuff)).tank_tables(
                    "abc", FIGHT, 1, [192081])
            except Exception as exc:                  # noqa: BLE001
                print("  FAIL raised on %r/%r: %s" % (bad, badbuff, exc))
                failed += 1
    check("survives malformed tables", True, True)

    print("the alternate schema key is accepted")
    # WCL returns auras under "entries" on some schema versions.
    w = bind(FakeWCL(damage={"entries": [{"total": 100}]},
                     buffs={"entries": [{"id": 195181,
                                         "uptime": 150000}]}))
    r = w.tank_tables("abc", FIGHT, 1, [195181])
    check("entries/id/uptime works", r["mitigation"]["195181"], 0.5)

    print("aggregation weights by fight length")
    # A 90-second pull and a nine-minute one are not one sample each.
    from blueprint_fetch import merge_tank, tank_profile
    prof = {}
    merge_tank(prof, {"damageTaken": 100, "seconds": 100,
                      "mitigation": {"2565": 1.0}})
    merge_tank(prof, {"damageTaken": 900, "seconds": 900,
                      "mitigation": {"2565": 0.0}})
    p = tank_profile(prof["_tank"])
    check("dtps over total time", p["dtps"], 1.0)
    # 100s at 100% and 900s at 0% is 10%, not the 50% a per-parse mean
    # would report.
    check("uptime is time-weighted", p["mitigation"]["2565"]["pct"], 0.1)
    check("both parses counted", p["samples"], 2)

    print("a button only carries its own denominator")
    # A buff table cannot tell "took the talent and never pressed it"
    # apart from "did not take it". Folding untalented parses in would
    # report the field pressing a button badly when the field does not
    # run it at all.
    prof = {}
    merge_tank(prof, {"damageTaken": 100, "seconds": 100,
                      "mitigation": {"2565": 0.5, "190456": 0.9}})
    merge_tank(prof, {"damageTaken": 100, "seconds": 100,
                      "mitigation": {"190456": 0.7}})
    p = tank_profile(prof["_tank"])
    check("shield block from one parse", p["mitigation"]["2565"]["samples"], 1)
    check("its pct is not halved", p["mitigation"]["2565"]["pct"], 0.5)
    check("ignore pain from two", p["mitigation"]["190456"]["samples"], 2)
    check("averaged across both", p["mitigation"]["190456"]["pct"], 0.8)

    print("self-healing divides by the damage taken in the SAME parses")
    # The hero overheal bug, arriving from the other direction: a
    # numerator gathered from some parses over a denominator gathered
    # from all of them understates the ratio silently.
    prof = {}
    merge_tank(prof, {"damageTaken": 1000, "seconds": 100,
                      "mitigation": {}, "selfHealing": 400})
    merge_tank(prof, {"damageTaken": 1000, "seconds": 100,
                      "mitigation": {}})            # heal table failed
    p = tank_profile(prof["_tank"])
    check("40%, not 20%", p["selfHealing"]["pct"], 0.4)
    check("and says how many", p["selfHealing"]["samples"], 1)

    print("zero self-healing is never asserted")
    # Every tank spec heals itself. Nothing coming back means the query
    # failed, and "the field self-heals for 0% of damage taken" is a
    # confident wrong answer.
    prof = {}
    merge_tank(prof, {"damageTaken": 1000, "seconds": 100, "mitigation": {}})
    p = tank_profile(prof["_tank"])
    check("field absent, not zero", "selfHealing" in p, False)
    check("nothing at all is nothing", tank_profile(None), None)
    check("a zero-length accumulator is dropped",
          tank_profile({"n": 1, "seconds": 0, "taken": 0, "mit": {}}), None)

    print("the button map travels with the data")
    p = tank_profile(prof["_tank"], "Warrior", "Protection")
    check("buttons emitted", p["buttons"], {"2565": [132404],
                                            "190456": [190456]})
    check("and omitted per hero bucket",
          "buttons" in tank_profile(prof["_tank"]), False)

    print("the emitted block is Lua, not Python")
    # buttons = { ["2565"] = { 132404 } } is the first dict field with a
    # LIST inside it. The emitter's dict branch used to interpolate the
    # third level with str(), which emits [132404] - a syntax error that
    # takes the entire addon down, since a data file that does not parse
    # is a data file that does not load.
    from blueprint_fetch import emit_lua
    text = emit_lua({"warrior_protection": {
        "spec": "Protection", "class": "Warrior", "role": "tank",
        "tank": tank_profile(prof["_tank"], "Warrior", "Protection"),
    }})
    for bad in ("[132404]", "'", "None", "True", "False"):
        if bad in text:
            print("  FAIL python repr in output: %r" % bad)
            failed += 1
    check("no python repr", True, True)
    check("nested list emitted as a Lua table",
          "{ 132404 }" in text, True)

    print("the block survives consensus()")
    # consensus() rebuilds the profile field by field, so a tank block
    # that is fetched perfectly and not copied there never reaches the
    # data file. That is how the difficulty rung and per-hero topBuild
    # both went missing while every upstream stage reported success -
    # testing tank_profile() alone would reproduce it exactly.
    from blueprint_fetch import consensus
    acc = {}
    for _ in range(4):
        merge_tank(acc, {"damageTaken": 1000, "seconds": 100,
                         "mitigation": {"2565": 0.6}, "selfHealing": 200})
    spec = {
        "spec": "Protection", "class": "Warrior", "role": "tank",
        "samples": 15, "runs": 15, "seen": set(),
        "nodes": {"112112": 15}, "loadouts": {}, "hero": {},
        "enchants": {}, "gems": {}, "items": {},
        "_tank": acc["_tank"],
    }
    out = consensus({"Warrior:Protection": spec}, min_samples=1)
    prof = out.get("Warrior:Protection") or {}
    check("tank field emitted", "tank" in prof, True)
    check("mitigation reached it",
          (prof.get("tank") or {}).get("mitigation", {})
          .get("2565", {}).get("pct"), 0.6)
    check("self-healing reached it",
          (prof.get("tank") or {}).get("selfHealing", {}).get("pct"), 0.2)
    check("buttons reached it",
          (prof.get("tank") or {}).get("buttons"),
          {"2565": [132404], "190456": [190456]})

    print("TANK TESTS " + ("PASSED" if failed == 0 else "%d FAILED" % failed))
    raise SystemExit(0 if failed == 0 else 1)


if __name__ == "__main__":
    main()
