"""Patch-day check of the addon's hand-kept lists (task 16, part 2).

tools/list_check.py lists the GameLists.lua entries top players never cast
and the ids the offline data lacks; it removes nothing, and calls nothing
gone: only the owner's in-game check does. These tests
pin its rules on made-up lists and casts, then, when the November cache is
on this machine (offline: a file read), run it on the shipped lists.
"""
import os
import sys
import tempfile
from pathlib import Path

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import list_check as LC  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


LISTS = {
    "classes": {"EVOKER": "Evoker", "MONK": "Monk"},
    "specs": {1468: "Evoker:Preservation", 268: "Monk:Brewmaster", 9999: "Evoker:Made Up"},
    "defensives": {"EVOKER": [363916, 374348], "MONK": [115203, 122278]},
    "racials": [20594],
    "externals": {357170: "ally"},
    "items": {5512: "Healthstone"},
    "raidBuffs": {364342: True},
    "situational": {351338: "interrupt"},
    "utility": {6795: "taunt"},
    "tankMitigation": {"Monk:Brewmaster": {"buttons": [119582, 363916], "cooldowns": [115203], "notPressed": [124503]}},
    "cantPress": {122278: "passive"},     # Dec 25: listed apart, never "never cast"
}
CASTS = {"Evoker:Preservation": {363916, 357170, 364342}, "Monk:Brewmaster": {115203, 119582, 351338}}
TALENTS = {374348, 363916, 115203, 6795}

print("1. the rules")
r = LC.check(LISTS, CASTS, TALENTS, {1468, 268})
never = {(l, o, s) for l, o, s in r["never"]}
unknown = {s for _l, _o, s in r["unknown"]}
check("a class defensive its class never casts", ("class defensives", "Evoker", 374348) in never, sorted(never))
check("one its class casts is fine", ("class defensives", "Evoker", 363916) not in never)
check("by class: a Monk casting it doesn't count for an Evoker", ("class defensives", "Monk", 115203) not in never)
check("the shared lists: anyone casting it counts", not any(l in ("group tools", "raid buffs", "situational") for l, _o, _s in never))
check("a racial nobody casts", ("racials", "anyone", 20594) in never)
check("the tank lists by spec: a Preservation cast doesn't count for Brewmaster",
      ("tank buttons", "Monk:Brewmaster", 363916) in never)
check("notPressed is never 'never cast'", not any(l == "tank notPressed" for l, _o, _s in never))
check("unknown: not a talent and nobody casts it (a marked one too: the game decides)",
      unknown == {20594, 124503, 122278}, sorted(unknown))
check("a talent nobody casts is only never cast", 374348 not in unknown)
check("a spec id the talent data doesn't name", (9999, "Evoker:Made Up", "not in the talent data") in r["specs"], r["specs"])
check("a spec with no top-player data", (9999, "Evoker:Made Up", "no top-player data in the cache") in r["specs"])
check("a spec with both: nothing said", not any(s[0] == 1468 for s in r["specs"]))
check("items listed as not checked", r["items"] == [5512])
check("every entry counted", sum(r["counts"].values()) == 2 + 2 + 1 + 1 + 1 + 1 + 1 + 2 + 1 + 1, dict(r["counts"]))
check("can't press: listed apart, with its kind", r["cant"] == [("class defensives", "Monk", 122278, "passive")], r["cant"])
check("can't press: never 'never cast'", not any(s == 122278 for _l, _o, s in r["never"]))

print("2. the in-game lines")
lines = LC.run_lines(list(range(100000, 100060)))
check("each under a chat line's 255 characters", all(len(x) <= LC.RUN_MAX for x in lines), [len(x) for x in lines])
check("every id once", sorted(int(i) for x in lines for i in x.split("{")[1].split("}")[0].split(",")) == list(range(100000, 100060)))
check("read-only: prints names, nothing else", all(x.startswith("/run for _,i in ipairs({") and x.endswith("})do print(i,C_Spell.GetSpellName(i))end") for x in lines))

print("3. names from the list's own comments")
with tempfile.TemporaryDirectory() as d:
    Path(d, "GameLists.lua").write_text("NS.GameLists = {\n    racials = {\n        20594,   -- Stoneform (Dwarf)\n    },\n"
                                         "    externals = {\n        [33206]  = \"ally\",  -- Pain Suppression\n    },\n}\n", encoding="utf-8")
    nm = LC.names(d, rows=[{"id_spell": 374348, "name": "Renewing Blaze"}])
    check("a list item's comment", nm.get(20594) == "Stoneform (Dwarf)", nm.get(20594))
    check("a keyed entry's comment", nm.get(33206) == "Pain Suppression", nm.get(33206))
    check("the talent data's name", nm.get(374348) == "Renewing Blaze")

print("4. the shipped lists against the November cache")
if not LC.CACHE.exists():
    print("  skip the November cache is not on this machine")
else:
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "report.md"
        rc = LC.main(["--out", str(out), "--addon", os.environ.get("HINDSIGHT_DIR") or str(LC.gamelists.ADDON)])
        text = out.read_text(encoding="utf-8") if out.exists() else ""
        check("runs, and writes the report", rc == 0 and text.startswith("# GameLists.lua: entries to look at"), rc)
        # 213 since Dec 26 (PLAN-2.0 task 12d part 1): Heroic Leap 52174 joins situational
        check("213 entries checked", "213 entries checked" in text, text.splitlines()[4] if text else None)
        check("never calls an id gone from the offline data",
              "Not in the offline data" in text and "doesn't make an id gone" in text and "Not known to the game data" not in text)
        check("the marked entries listed apart", "## Can't be pressed (6)" in text)
        check("it removes nothing: GameLists.lua unchanged",
              LC.gamelists.load(os.environ.get("HINDSIGHT_DIR") or LC.gamelists.ADDON)["defensives"]["EVOKER"]
              == [363916, 374348, 363534, 370960, 357170, 374227])

print("test_list_check: %s" % ("PASSED" if not failed else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
