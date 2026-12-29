"""The addon's hand-kept lists in one data file (task 16).

addon/Hindsight/GameLists.lua holds every hand-kept list of game ids as
NS.GameLists; the addon reads it, and the tools read the same file through
tools/gamelists.py. These tests pin the reader on made-up text, then check
the shipped file: every list is there, the counts the plan names hold, and
each addon file reads its list from NS.GameLists rather than keeping its
own copy.
"""
import os
import sys
import tempfile
from pathlib import Path

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import gamelists as G  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


print("1. the reader")
with tempfile.TemporaryDirectory() as d:
    Path(d, "GameLists.lua").write_text("""-- a comment
local _, NS = ...
NS.GameLists = {
    -- a list
    ids = { 1, 22, 333 },   -- trailing comment
    keyed = { [5512] = "Healthstone", [7] = 'single', },
    named = { WARRIOR = { 871 }, ok = true, no = false },
    nested = { ["Monk:Brewmaster"] = { buttons = { 1, 2 }, notPressed = {} } },
    --[[ a block
    comment ]]
    text = { "a \\"quoted\\" word" },
}
""", encoding="utf-8")
    g = G.load(d)
    check("a list", g["ids"] == [1, 22, 333], g["ids"])
    check("[key] = value, both quotes, a trailing comma", g["keyed"] == {5512: "Healthstone", 7: "single"}, g["keyed"])
    check("name = value, true and false", g["named"] == {"WARRIOR": [871], "ok": True, "no": False}, g["named"])
    check("nested, an empty table", g["nested"] == {"Monk:Brewmaster": {"buttons": [1, 2], "notPressed": {}}}, g["nested"])
    check("block comments skipped, escaped quotes", g["text"] == ['a "quoted" word'], g["text"])
    Path(d, "GameLists.lua").write_text("local x = {}\n", encoding="utf-8")
    try:
        G.load(d)
        check("no NS.GameLists: says so", False)
    except ValueError as e:
        check("no NS.GameLists: says so", "NS.GameLists" in str(e))
    Path(d, "GameLists.lua").write_text("NS.GameLists = { a = function() end }\n", encoding="utf-8")
    try:
        G.load(d)
        check("code in the file: refused", False)
    except (ValueError, AssertionError, IndexError):
        check("code in the file: refused", True)

addon = os.environ.get("HINDSIGHT_DIR") or str(G.ADDON)
print("2. the shipped file:", addon)
g = G.load(addon)
want = {"specs", "classes", "defensives", "racials", "externals", "items", "raidBuffs", "situational",
        "tankMitigation", "utility", "cantPress",
        "sameButton",   # Dec 26, task 12d follow-up 3: one button's two ids (Shield Charge)
        "storedRelease",   # Dec 26, screenshot fix 3: a stored press let out later (Stasis's Dream Breath)
        # "rateCheck" (Dec 26, fix 7) retired in follow-up 1: ratecheck.py now judges every row
        "consumables",     # Dec 26, screenshot fix 13: potions anyone can use
        "sameCast",        # Dec 26, Deep dive cleanup B: a second id of one press (Verdant Embrace's heal)
        "firesByItself",   # Dec 26, after 5b0e1b9: a trinket's id that fires by itself (Soulcoiler Ritual Vessel)
        # REWRITTEN (owner, Dec 27, after 804b4f4): three new lists. notTimed:
        # never a timeline or card 2 row; releases: a second id of one
        # button, drawn on its press; tankBurst: a tank's damage cooldowns
        "notTimed", "releases", "tankBurst",
        # REWRITTEN (owner, Dec 27, after 3b19d02): three more. notTimedFor:
        # a spell and spec pair (Innervate); byWindow: raid utility and
        # movement, a row only with a window; raidWide: never counted on a
        # damage dealer or a tank
        "notTimedFor", "byWindow", "raidWide"}
check("every list", set(g) == want, sorted(set(g) ^ want))
check("40 specs, 13 classes", len(g["specs"]) == 40 and len(g["classes"]) == 13, (len(g["specs"]), len(g["classes"])))
check("92 class defensives (PLAN-2.0 task 16)", sum(len(v) for v in g["defensives"].values()) == 92)
check("every class has its defensives", set(g["defensives"]) == set(g["classes"]), sorted(set(g["defensives"]) ^ set(g["classes"])))
check("a spec key's class is a class", all(k.split(":")[0] in g["classes"].values() for k in g["specs"].values()))
check("six tank specs, each a spec key", len(g["tankMitigation"]) == 6
      and set(g["tankMitigation"]) <= set(g["specs"].values()))
check("group tools are raid or ally", set(g["externals"].values()) <= {"raid", "ally"})
check("situational kinds", set(g["situational"].values()) <= {"interrupt", "taunt", "movement"})
check("utility kinds", set(g["utility"].values()) <= {"taunt", "movement"})
check("every id a whole number", all(isinstance(x, int) for x in G.defensive_ids(addon)))
# Dec 25 (owner): entries that can't be pressed, each on a list above
listed = set(g["racials"]) | set(g["externals"]) | set(g["raidBuffs"]) | set(g["situational"]) | set(g["utility"])
listed |= {x for v in g["defensives"].values() for x in v}
listed |= {x for m in g["tankMitigation"].values() for v in m.values() for x in v}
check("can't press: proc, passive, buff or pet", set(g["cantPress"].values()) <= {"proc", "passive", "buff", "pet"})
check("can't press: each on a list", set(g["cantPress"]) <= listed, sorted(set(g["cantPress"]) - listed))
check("can't press: the owner's three", {45182, 109298, 381748} <= set(g["cantPress"]))
# Dec 26 (owner, PLAN-2.0 task 12d part 1): Heroic Leap's button stays and the logs' id joins it
check("Heroic Leap: 6544 and 52174, both movement",
      g["situational"].get(6544) == "movement" and g["situational"].get(52174) == "movement")
# Dec 26 (owner, task 12d follow-up 3): Shield Charge is one button; the timeline counts either id on it
check("Shield Charge: 385954 is 385952's button", g.get("sameButton") == {385954: 385952}, g.get("sameButton"))
# Dec 26 (screenshot fix 3): Stasis lets out a stored Dream Breath as 355941; not a press
check("Dream Breath's 355941 is let out by Stasis's release", g.get("storedRelease") == {355941: 370564}, g.get("storedRelease"))
# Dec 26 (screenshot fix 7, follow-up 1, owner): every cast-rate row is checked per boss, so the
# list of the two it used to check is gone (pinned here so it doesn't come back as a half-rule)
check("no rateCheck list: every row is checked", "rateCheck" not in g)
# Dec 26 (Deep dive cleanup, addition B): Verdant Embrace's heal id is logged with every Verdant Embrace
# REWRITTEN (owner, Dec 27, after 804b4f4: one button, one row): Odyn's
# Fury's 385060 and 385062 are logged with its 385059 on every press
# REWRITTEN (owner, Dec 29, set B's two "Exterminate" rows: one button, one
# row): Exterminate's second strike 441426 is logged with its 441424
check("sameCast: 361195 is logged with Verdant Embrace (360995), Odyn's Fury's two with 385059, "
      "Exterminate's 441426 with 441424",
      g.get("sameCast") == {361195: 360995, 385060: 385059, 385062: 385059, 441426: 441424}, g.get("sameCast"))
# REWRITTEN (owner, Dec 27): Soulcoiler Ritual Vessel's 1291894 is its on-use spell ("Use:",
# GetItemSpell), a press like any trinket's; the Dec 26 listing is undone and the list is empty
check("firesByItself: empty, 1291894 no longer in it", g.get("firesByItself") == {}, g.get("firesByItself"))
# Dec 26 (screenshot fix 13): potions are never "not available to you"
# REWRITTEN (owner, Dec 27, after 804b4f4: "Add Potion of Recklessness to
# GameLists as a potion")
check("consumables: Light's Potential, Lightfused Mana Potion and Potion of Recklessness, all potions",
      g.get("consumables") == {1236616: "potion", 1236648: "potion", 1236994: "potion"}, g.get("consumables"))
# Dec 27 (owner, after 804b4f4)
check("releases: Stasis, Alter Time, Unity Within, Frostwyrm's Fury",
      g.get("releases") == {370564: 370537, 342247: 342245, 443591: 443028, 1265384: 279302}, g.get("releases"))
nt = g.get("notTimed") or {}
check("notTimed: Rake, Cat Form, Water Walking, Drain Life, Demonic Circle",
      all(i in nt for i in (1822, 768, 546, 234153, 48018)), sorted(nt))
check("notTimed: Time Warp, Bloodlust, Heroism, Soulstone are the raid's",
      all(nt.get(i) == "raid" for i in (80353, 2825, 32182, 20707)))
# REWRITTEN (owner, Dec 27, after 3b19d02: raid utility and movement
# cooldowns get their row where a window passes). Was: Stampeding Roar, Leg
# Sweep, Wind Rush Totem, Sigil of Chains are notTimed "utility"
bw = g.get("byWindow") or {}
check("byWindow: Time Spiral, Stampeding Roar, Wind Rush Totem, Sigil of Chains, Leg Sweep",
      all(i in bw for i in (374968, 106898, 192077, 202138, 119381)), sorted(bw))
check("  and none of them on notTimed", not (set(bw) & set(nt)), sorted(set(bw) & set(nt)))
check("byWindow: movement or utility", set(bw.values()) <= {"movement", "utility"}, sorted(set(bw.values())))
check("notTimed: every reason is one of six, never utility",
      set(nt.values()) <= {"form", "dot", "channel", "cast", "movement", "raid"}, sorted(set(nt.values())))
check("short movement stays off: Roll and Shimmer are situational, not byWindow",
      109132 in (g.get("situational") or {}) and 212653 in (g.get("situational") or {})
      and 109132 not in bw and 212653 not in bw)
ntf = g.get("notTimedFor") or {}
check("notTimedFor: Innervate is the raid's on Balance, Feral and Guardian, not Restoration",
      all((ntf.get(s) or {}).get(29166) == "raid" for s in ("Druid:Balance", "Druid:Feral", "Druid:Guardian"))
      and "Druid:Restoration" not in ntf, ntf)
check("notTimedFor: every spec is one of the 40", set(ntf) <= set(g["specs"].values()),
      sorted(set(ntf) - set(g["specs"].values())))
rw = g.get("raidWide") or {}
check("raidWide: Rallying Cry, Anti-Magic Zone, Darkness, Zephyr",
      all(rw.get(i) is True for i in (97462, 51052, 196718, 374227)), sorted(rw))
tb = g.get("tankBurst") or {}
check("tankBurst: the six tank specs, each with Dancing Rune Weapon, Metamorphosis, Incarnation, Avatar and the like",
      sorted(tb) == ["Death Knight:Blood", "Demon Hunter:Vengeance", "Druid:Guardian", "Monk:Brewmaster",
                     "Paladin:Protection", "Warrior:Protection"]
      and 49028 in tb["Death Knight:Blood"] and 187827 in tb["Demon Hunter:Vengeance"]
      and 102558 in tb["Druid:Guardian"] and 107574 in tb["Warrior:Protection"], tb)

print("3. the addon reads its lists from NS.GameLists")
src = {f: (Path(addon) / f).read_text(encoding="utf-8") for f in ("MM_Core.lua", "Rotation.lua", "Coach.lua")}
reads = [("MM_Core.lua", "local CLASS_DEFENSIVES = ROOT.GameLists.defensives"),
         ("MM_Core.lua", "local RACIAL_DEFENSIVES = ROOT.GameLists.racials"),
         ("MM_Core.lua", "local EXTERNAL_DEFENSIVES = ROOT.GameLists.externals"),
         ("MM_Core.lua", "local KNOWN_ITEMS = ROOT.GameLists.items"),
         ("MM_Core.lua", "local CANT_PRESS = ROOT.GameLists.cantPress"),
         ("Rotation.lua", "local SPEC_KEY_BY_ID = NS.GameLists.specs"),
         ("Rotation.lua", "local CLASS_BY_TOKEN = NS.GameLists.classes"),
         ("Rotation.lua", "local RAID_BUFFS = NS.GameLists.raidBuffs"),
         ("Rotation.lua", "NS.SITUATIONAL = NS.GameLists.situational"),
         ("Coach.lua", "local TANK_MITIGATION = NS.GameLists.tankMitigation")]
for f, line in reads:
    check("%s: %s" % (f, line.split("=")[0].strip()), line in src[f])
toc = (Path(addon) / "Hindsight.toc").read_bytes()
files = [ln.strip() for ln in toc.decode("utf-8").splitlines() if ln.strip() and not ln.startswith("#")]
check("Hindsight.toc loads GameLists.lua first", files and files[0] == "GameLists.lua", files[:2])
check("and keeps its CRLF line endings", toc.count(b"\r\n") == toc.count(b"\n"))

print("test_gamelists: %s" % ("PASSED" if not failed else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
