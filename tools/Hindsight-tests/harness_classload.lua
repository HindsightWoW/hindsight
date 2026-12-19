-- harness_classload.lua
--
-- Load only your class (release 1, task 9c). The game loads
-- SpecData_Shared.lua and the 13 SpecData_<CLASS>.lua files; each class
-- file returns at its top unless UnitClass("player") gives its token. The
-- full SpecData.lua stays in the folder for the tools, and the toc never
-- lists it. Here the addon is loaded as the game loads it:
--
--   1. a class with no file (a token no file knows): the whole addon loads
--      with no error, lists every boss, says the full file's totals in
--      Settings' "Covers" line, /hind debug and the selftest, coaches on
--      deaths, and every role's demo works
--   2. every class: the data files and the engine load with no error; the
--      class sees its own profiles only, and the full file's totals
--   3. the toc loads the split files, never the full ones, so a
--      SpecData.lua left in a player's folder does no harm

SWEEP_ONE_CLASS = "NOCLASS"
local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
local MM = NS.MM
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local CLASS_OF = {
    DEATHKNIGHT = "Death Knight", DEMONHUNTER = "Demon Hunter", DRUID = "Druid", EVOKER = "Evoker",
    HUNTER = "Hunter", MAGE = "Mage", MONK = "Monk", PALADIN = "Paladin", PRIEST = "Priest",
    ROGUE = "Rogue", SHAMAN = "Shaman", WARLOCK = "Warlock", WARRIOR = "Warrior",
}
local TOKENS = {}
for t in pairs(CLASS_OF) do TOKENS[#TOKENS + 1] = t end
table.sort(TOKENS)

-- the profiles loaded, by class name
local function loadedClasses(ns)
    local out, n = {}, 0
    for _, set in pairs((ns.Reference or {}).__byEncounter or {}) do
        for key in pairs(set) do
            local cls = type(key) == "string" and key:match("^([^:_][^:]*):")
            if cls then out[cls] = (out[cls] or 0) + 1; n = n + 1 end
        end
    end
    return out, n
end
local function has(lines, s)
    for _, l in ipairs(lines) do if tostring(l):find(s, 1, true) then return true end end
    return false
end
local printed = {}
local function capture(fn)
    printed = {}
    local was = print
    print = function(...)
        local t = {}
        for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
        printed[#printed + 1] = P.plain(table.concat(t, " "))
    end
    local wasP = NS.Print
    NS.Print = print
    local ok, err = pcall(fn)
    NS.Print, print = wasP, was
    return ok, err, printed
end

local facts = NS.ReferenceMeta and NS.ReferenceMeta.facts
check("the shared file carries the build facts", type(facts) == "table" and (facts.profiles or 0) > 0)
facts = facts or {}

print("1. a class with no file")
check("the whole addon loads with no error", #S.loadErr == 0, S.loadErr[1])
local _, nLoaded = loadedClasses(NS)
check("no profile is loaded", nLoaded == 0, nLoaded)
check("every boss is listed", #NS.Encounters() == facts.encounters, #NS.Encounters())
check("the profile total is the full file's", NS.ProfileCount() == facts.profilesAll, NS.ProfileCount())
local h = NS.DataHealth()
check("DataHealth: the full file's totals", h.specs == facts.specs and h.encounters == facts.encounters
    and h.profiles == facts.profiles and h.withDist == facts.withDist and h.ctxSpecs == facts.ctxSpecs,
    h.specs .. " specs, " .. h.encounters .. " encounters, " .. h.profiles .. " profiles")
check("... and what that data drives", h.drives == "1.9.0", h.drives)
-- Settings' "Covers" line
HindsightCharDB.view = "focus"
local ok, err = pcall(P.draw, "SETTINGS")
check("Settings draws", ok, err)
local covers = string.format("%d specs on %d bosses and dungeons", facts.specs or 0, facts.encounters or 0)
check("Settings' Covers line: " .. covers, ok and P.screen():find(covers, 1, true) ~= nil)
-- /hind debug and the selftest
local okD, errD, out = capture(function() SlashCmdList.HINDSIGHT("debug") end)
check("/hind debug runs", okD, errD)
check("/hind debug: the full file's population",
    has(out, string.format("Population: %d profiles across %d encounters", facts.profiles or 0, facts.encounters or 0)), out[1])
local okS, errS
okS, errS, out = capture(function() NS.SelfTest() end)
check("the selftest runs", okS, errS)
check("the selftest: every encounter", has(out, string.format("%d encounters", facts.encounters or 0)))
-- deaths: coached as they are for any class
do
    local F = dofile("fixture_counted_deaths.lua")
    local KEY = "3492-16"
    local pulls = dofile("fixture_pulls.lua")(F[KEY], MM)
    for i, p in ipairs(pulls) do p.ts = 1000 + i; p.date = string.format("2026-12-01 20:%02d", i % 60) end
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
    print = quiet; NS.SetEncounter("3492"); print = P.realPrint
    check("Ula'tek is selected", (NS.SelectedEncounter() or {}).id == "3492")
    check("no profile: none for this class", NS.MyProfile() == nil)
    local okC, list = pcall(NS.Coach)
    check("the coach runs", okC, not okC and list or nil)
    local top = okC and list[1] or {}
    check("it coaches on deaths: Caustic Waves", top.tab == "SURVIVAL" and tostring(top.title):find("Caustic Waves", 1, true),
        top.title)
    for _, tab in ipairs({ "OVERVIEW", "EXECUTION", "SURVIVAL" }) do
        local okT, e = pcall(P.draw, tab)
        check("Focus " .. tab .. " draws", okT, e)
    end
    MythicMirrorCharDB.encounters[KEY] = nil
end
-- demos for every role, raid and key
for _, d in ipairs({ "dps", "healer", "tank", "dps key", "healer key", "tank key" }) do
    print = quiet; local okDemo, e = pcall(NS.DemoToggle, d); print = P.realPrint
    local prof = NS.MyProfile()
    local okC, list = pcall(NS.Coach)
    local drew = true
    for _, tab in ipairs({ "OVERVIEW", "EXECUTION", "SURVIVAL" }) do
        local okT = pcall(P.draw, tab)
        drew = drew and okT
    end
    check("demo " .. d .. ": its profile, a coach item, every screen", okDemo and NS.DemoScene ~= nil and prof ~= nil
        and okC and list[1] ~= nil and drew, e or (not okC and list) or "no profile")
end
print = quiet; NS.DemoToggle("off"); print = P.realPrint
_, nLoaded = loadedClasses(NS)
check("the demo leaves no profile behind", nLoaded == 0, nLoaded)

print("2. every class loads its own data, and only its own")
local M = S.M
local wasClass = rawget(_G, "UnitClass")
local files = { "SpecData_Shared.lua" }
for _, t in ipairs(TOKENS) do files[#files + 1] = "SpecData_" .. t .. ".lua" end
for _, f in ipairs({ "Theme.lua", "Core.lua", "Rotation.lua" }) do files[#files + 1] = f end
M.ONE_CLASS = true
for _, tok in ipairs(TOKENS) do
    M.set("UnitClass", function() return CLASS_OF[tok], tok, 0 end)
    local ns = {}
    local okL, e = pcall(M.mustLoad, files, ns)
    local classes, n = loadedClasses(ns)
    local mine = classes[CLASS_OF[tok]] or 0
    local hh = okL and ns.DataHealth and ns.DataHealth() or {}
    check(string.format("%s: loads with no error, %d profiles, all its own; every boss; the full file's totals", tok, n),
        okL and n > 0 and mine == n and #ns.Encounters() == facts.encounters
        and ns.ProfileCount() == facts.profilesAll and hh.specs == facts.specs,
        e or string.format("%d of %d its own, %d bosses", mine, n, okL and #ns.Encounters() or -1))
end
M.ONE_CLASS = nil
M.set("UnitClass", wasClass)

print("3. the toc loads the split files, never the full ones")
local toc = assert(io.open("Hindsight/Hindsight.toc", "rb")):read("*a")
local listed = {}
for line in toc:gmatch("[^\r\n]+") do listed[line] = true end
check("SpecData.lua is not loaded: a copy left in a player's folder does nothing", not listed["SpecData.lua"])
check("SpecData_Heroic.lua is not loaded either", not listed["SpecData_Heroic.lua"])
local all = listed["SpecData_Shared.lua"]
for _, t in ipairs(TOKENS) do all = all and listed["SpecData_" .. t .. ".lua"] end
check("the shared file and all 13 class files are", all)
check("the toc keeps CRLF line endings", toc:find("\r\n", 1, true) ~= nil and not toc:find("[^\r]\n"))

P.done("harness_classload")
