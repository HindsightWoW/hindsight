"""One shipped data file per class (release 1, task 9c).

The build writes one full file (SpecData.lua, and SpecData_Heroic.lua for
Heroic). The split step writes what ships: SpecData_Shared.lua and one
SpecData_<CLASS>.lua per class token, each returning at its top unless
UnitClass("player") gives its token. Offline, on small made-up Mythic and
Heroic files (Heroic from the real emitter), checked with real Lua:

  - the split files add up exactly to the full files, value for value,
    with and without a Heroic file; nothing Heroic is written without one
  - every class loads only its own profiles, contextual marks and spell
    relations; a class with no data, or a token no file knows, loads the
    shared file and no profile, and every boss is still listed
  - the build facts are the full file's, by NS.DataHealth's rules
  - each class file starts with its guard; the split is the same bytes
    every time
  - verify catches a changed value, a missing file and another class's
    profile in a class file
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402
import split_specdata as ss  # noqa: E402
from luafind import find_lua  # noqa: E402

failed = 0


def check(label, cond, got=""):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond else "  (got %s)" % (str(got)[:300],)))


lua = find_lua(prefer="5.1", extra_dirs=[HERE])[0]
if not lua:
    print("  (no Lua found: the split cannot run here)")
    print("SPLIT TESTS SKIPPED")
    sys.exit(0)

# A Mythic full file in the emitter's layout, with the values an exact
# copy has to survive: floats that print long, a big integer, negatives,
# a string with quotes and a newline, booleans, nested lists.
MYTHIC = r'''-- made-up Mythic data for test_split_specdata.py
local ADDON_NAME, NS = ...
NS.ReferenceMeta = {
    sha256 = "0123456789abcdef",
    generated = "2026-11-27",
    season = "season-mn-2",
    traitBuild = "12.1.5.61000",
    perTree = 25,
    spellRelations = {
        ["Monk:Windwalker"] = { ["100780"] = { 1, 2 } },
        ["Mage:Fire"] = { ["133"] = { 3 } },
    },
}
NS.Reference = { __byEncounter = {} }
NS.Reference.__contextual = { ["Monk:Windwalker"] = { 107428, 113656 }, ["Death Knight:Blood"] = { 49998 } }
NS.Reference.__byEncounter["3492"] = { __name = "Ula'tek", __zone = "The Venomous Abyss", __kind = "raid", __partition = 2, __logsPatch = "12.1.5" }
for k, v in pairs({
    ["Monk:Windwalker"] = { class = "Monk", spec = "Windwalker", samples = 25, difficulty = "mythic",
        cpm = { ["100780"] = 1.1949999999999998, ["113656"] = 0.1 + 0.2 }, hp = 3000000000, d = -2.5,
        heroes = { { samples = 12 }, { samples = 13 } }, cpmDist = { ["100780"] = { 1, 2, 3 } },
        loadoutSource = "Some\"one\nEU", stratified = true, tooFew = false },
    ["Mage:Fire"] = { class = "Mage", spec = "Fire", samples = 25, difficulty = "mythic", cpm = { ["133"] = 30.5 } },
    ["Death Knight:Blood"] = { class = "Death Knight", spec = "Blood", appearances = 27, difficulty = "mythic",
        castLinks = { ["49998"] = 1 } },
}) do NS.Reference.__byEncounter["3492"][k] = v end
NS.Reference.__byEncounter["12813"] = { __name = "Murder Row", __zone = "Mythic+ Dungeons", __kind = "dungeon", __mapID = 587 }
for k, v in pairs({
    ["Monk:Windwalker"] = { class = "Monk", spec = "Windwalker", samples = 20, keystone = { min = 12, max = 15 } },
    ["Death Knight:Blood"] = { class = "Death Knight", spec = "Blood", samples = 18 },
}) do NS.Reference.__byEncounter["12813"][k] = v end
'''

# made-up Heroic data, written by the real emitter (task 9b's wrapper)
HPROF = {"class": "Monk", "spec": "Windwalker", "samples": 22, "difficulty": "heroic",
         "nodes": {"111": 22}, "cpm": {"100780": 10.25}, "castSamples": 20}


def heroic_text():
    bf.EMIT_DIFFICULTY = "heroic"
    try:
        return bf.emit_lua({"__multi": {"3492": {
            "__name": "Ula'tek", "__zone": "The Venomous Abyss", "__kind": "raid",
            "Monk:Windwalker": dict(HPROF),
            "Mage:Fire": dict(HPROF, **{"class": "Mage", "spec": "Fire", "cpm": {"133": 28.0}}),
        }}})
    finally:
        bf.EMIT_DIFFICULTY = None


PROBE = r'''
-- load the shared file and every class file as the game would for one class
local dir, token = arg[1], arg[2]
UnitClass = function() return "Class", token, 0 end
local NS = {}
local function load(n) local f = assert(loadfile(dir .. "/" .. n)); f("Hindsight", NS) end
load("SpecData_Shared.lua")
for _, t in ipairs({ "DEATHKNIGHT", "DEMONHUNTER", "DRUID", "EVOKER", "HUNTER", "MAGE", "MONK",
                     "PALADIN", "PRIEST", "ROGUE", "SHAMAN", "WARLOCK", "WARRIOR" }) do
    load("SpecData_" .. t .. ".lua")
end
local function keys(t)
    local o = {}
    for k in pairs(t or {}) do if type(k) == "string" and k:sub(1, 2) ~= "__" then o[#o + 1] = k end end
    table.sort(o)
    return table.concat(o, ",")
end
local by = NS.Reference.__byEncounter
print("RAID=" .. keys(by["3492"]))
print("DUNGEON=" .. keys(by["12813"]))
print("HEADERS=" .. tostring(by["3492"].__name) .. "|" .. tostring(by["12813"].__name))
print("CTX=" .. keys(NS.Reference.__contextual))
print("REL=" .. keys(NS.ReferenceMeta.spellRelations))
local f = NS.ReferenceMeta.facts or {}
print("FACTS=" .. tostring(f.encounters) .. "/" .. tostring(f.specs) .. "/" .. tostring(f.profiles)
    .. "/" .. tostring(f.profilesAll) .. "/" .. tostring((f.perEncounter or {})["3492"]))
local H = NS.ReferenceByDifficulty and NS.ReferenceByDifficulty.heroic
print("HEROIC=" .. (H and keys(H.ref.__byEncounter["3492"]) or "none"))
print("HMETA=" .. (H and tostring(H.meta.difficulty) .. "|" .. tostring(H.meta.generated) .. "|"
    .. tostring(H.ref.__byEncounter["3492"].__logsPatch) .. "|" .. tostring((H.meta.facts or {}).profiles) or "none"))
local m = by["3492"]["Monk:Windwalker"]
if m then
    print("EXACT=" .. tostring(m.cpm["100780"] == 1.1949999999999998) .. "," .. tostring(m.cpm["113656"] == 0.1 + 0.2)
        .. "," .. tostring(m.hp == 3000000000) .. "," .. tostring(m.loadoutSource == "Some\"one\nEU"))
end
'''


def probe(d, token):
    p = os.path.join(d, "probe.lua")
    with open(p, "w", encoding="utf-8") as fh:
        fh.write(PROBE)
    r = subprocess.run([lua, p, d, token], capture_output=True, text=True)
    out = dict(ln.split("=", 1) for ln in r.stdout.splitlines() if "=" in ln)
    return out, r


def write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)


with tempfile.TemporaryDirectory() as root:
    addon = os.path.join(root, "addon")
    os.makedirs(addon)
    full = os.path.join(addon, "SpecData.lua")
    write(full, MYTHIC)

    print("1. Mythic only (no Heroic file): the split adds up exactly")
    code, lines = ss.split(addon)
    check("split runs", code == 0, lines)
    check("all 14 files written", all(os.path.exists(os.path.join(addon, f)) for f in ss.SPLIT_FILES))
    ok, lines = ss.verify(addon)
    check("verify passes", ok, lines)
    check("... says Mythic", any("exactly to the full file (Mythic)" in ln for ln in lines), lines)
    shared = open(os.path.join(addon, ss.SHARED), encoding="utf-8").read()
    check("no Heroic file: nothing Heroic in the shared file", "ReferenceByDifficulty" not in shared)
    check("no class file mentions Heroic", not any(
        "ReferenceByDifficulty" in open(os.path.join(addon, f), encoding="utf-8").read() for f in ss.SPLIT_FILES[1:]))

    print("2. each class loads its own, and only its own")
    out, r = probe(addon, "MONK")
    check("Monk loads", r.returncode == 0, r.stderr)
    check("Monk: its raid and dungeon profiles only",
          out.get("RAID") == "Monk:Windwalker" and out.get("DUNGEON") == "Monk:Windwalker", out)
    check("Monk: its contextual marks and spell relations only",
          out.get("CTX") == "Monk:Windwalker" and out.get("REL") == "Monk:Windwalker", out)
    check("values copied exactly (long floats, big integers, quoted strings)", out.get("EXACT") == "true,true,true,true", out)
    out, _ = probe(addon, "DEATHKNIGHT")
    check("Death Knight: its own, by the two-word class name",
          out.get("RAID") == "Death Knight:Blood" and out.get("DUNGEON") == "Death Knight:Blood"
          and out.get("CTX") == "Death Knight:Blood" and out.get("REL") == "", out)
    for tok in ("EVOKER", "NOCLASS"):
        out, r = probe(addon, tok)
        what = "a class with no data" if tok == "EVOKER" else "a token no file knows"
        check(what + ": loads without an error", r.returncode == 0, r.stderr)
        check(what + ": no profile", out.get("RAID") == "" and out.get("DUNGEON") == "", out)
        check(what + ": every boss's header is still there", out.get("HEADERS") == "Ula'tek|Murder Row", out)
        check(what + ": the full file's facts", out.get("FACTS") == "2/3/5/5/3", out.get("FACTS"))

    print("3. the class files themselves")
    for f in ss.SPLIT_FILES[1:]:
        tok = re.match(r"SpecData_(\w+)\.lua$", f).group(1)
        code_lines = [ln for ln in open(os.path.join(addon, f), encoding="utf-8").read().splitlines()
                      if ln.strip() and not ln.startswith("--")]
        if code_lines[1:3] != ['local _, token = UnitClass("player")', 'if token ~= "%s" then return end' % tok]:
            check(f + " starts with its guard", False, code_lines[:3])
            break
    else:
        check("every class file returns at its top for any other class", True)
    before = {f: open(os.path.join(addon, f), "rb").read() for f in ss.SPLIT_FILES}
    ss.split(addon)
    check("the split is the same bytes every time",
          all(open(os.path.join(addon, f), "rb").read() == before[f] for f in ss.SPLIT_FILES))

    print("4. with a Heroic file")
    write(os.path.join(addon, "SpecData_Heroic.lua"), heroic_text())
    code, lines = ss.split(addon)
    check("split runs", code == 0, lines)
    ok, lines = ss.verify(addon)
    check("verify passes, Mythic and Heroic", ok and any("(Mythic and Heroic)" in ln for ln in lines), lines)
    out, r = probe(addon, "MONK")
    check("Monk gets its Heroic profile", r.returncode == 0 and out.get("HEROIC") == "Monk:Windwalker", out)
    check("... and Mythic is unchanged", out.get("RAID") == "Monk:Windwalker" and out.get("DUNGEON") == "Monk:Windwalker", out)
    hm = out.get("HMETA", "").split("|")
    check("Heroic's meta, boss header and facts ship in the shared file",
          hm[:1] == ["heroic"] and re.match(r"\d{4}-\d\d-\d\d$", hm[1] if len(hm) > 1 else "")
          and hm[3:4] == ["2"], out.get("HMETA"))
    out, _ = probe(addon, "EVOKER")
    check("Evoker: no Heroic profile, no error", out.get("HEROIC") == "", out)
    out, _ = probe(addon, "MAGE")
    check("Mage gets its own Heroic profile", out.get("HEROIC") == "Mage:Fire", out)

    print("5. verify catches a bad split")
    good = os.path.join(root, "good")
    shutil.copytree(addon, good)
    monk = os.path.join(addon, "SpecData_MONK.lua")
    text = open(monk, encoding="utf-8").read()
    write(monk, text.replace("30.5", "31.5").replace('["samples"]=25', '["samples"]=24', 1))
    ok, lines = ss.verify(addon)
    check("a changed value fails", not ok and any("do not add up" in ln for ln in lines), lines)
    write(monk, text)
    mage = open(os.path.join(addon, "SpecData_MAGE.lua"), encoding="utf-8").read()
    body = [ln for ln in mage.splitlines() if 'by["3492"]["Mage:Fire"]' in ln][0]
    write(monk, text.replace("\nend\n", "\n" + body + "\nend\n", 1))
    os.remove(os.path.join(addon, "SpecData_MAGE.lua"))
    ok, lines = ss.verify(addon)
    check("a missing class file fails", not ok and any("missing" in ln for ln in lines), lines)
    write(os.path.join(addon, "SpecData_MAGE.lua"), mage.replace(body, ""))
    ok, lines = ss.verify(addon)
    check("another class's profile in a class file fails",
          not ok and any("MONK loads another class's profile: Mage:Fire" in ln for ln in lines), lines)
    ok, _ = ss.verify(good)
    check("the untouched copy still passes", ok)

print("SPLIT TESTS " + ("PASSED" if failed == 0 else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
