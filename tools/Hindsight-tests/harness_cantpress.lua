-- harness_cantpress.lua
--
-- Entries that can't be pressed (owner, Dec 25; GameLists.lua's cantPress).
-- The list check found procs, passives and buffs on the hand-kept lists:
-- Cheating Death and Narrow Escape fire on their own, Blessing of the
-- Bronze's 381748 is the buff, not the button. They stay on their lists,
-- but no screen may say they were ready or that you didn't press them.
-- The game's own passive check (IsSpellPassive, task 3) misses a proc and
-- a buff, and deaths saved before the mark still list them, so here the
-- game calls nothing passive:
--   1. the mark: the owner's three, and each one on a list
--   2. a death's snapshot leaves them out; the saved list keeps them
--   3. the class presets never add one; the Settings list doesn't offer one
--   4. a death saved before the mark: the coach's lines and the TOOLS
--      READY verdict leave them out, and a name a real button shares stays
--   5. Quick Wins' "You didn't press": never one of them
--   6. drawn: Stay Alive in Deep dive and in Focus never names one

local M = dofile("wowstub.lua")
local NOW = 1000
M.set("GetTime", function() return NOW end)
M.set("issecretvalue", function() return false end)
M.set("issecrettable", function() return false end)
local NAMES = {
    [109298] = "Narrow Escape", [109304] = "Exhilaration", [186265] = "Aspect of the Turtle",
    [272679] = "Fortitude of the Bear", [45182] = "Cheating Death", [65116] = "Stoneform",
    [20594] = "Stoneform", [209258] = "Last Resort", [381748] = "Blessing of the Bronze",
}
local function nameOf(sid) return NAMES[sid] or ("Spell" .. sid) end
M.set("C_Spell", {
    GetSpellName = function(sid) return nameOf(sid) end,
    GetSpellTexture = function() return 1 end,
    GetSpellCharges = function() return nil end,
    GetSpellCooldown = function() return { startTime = 0, duration = 0 } end,   -- every one off cooldown
    GetSpellBaseCooldown = function() return nil end,
    IsSpellPassive = function() return false end,                              -- the game calls none passive
})

local ROOT = M.mustLoad({ "GameLists.lua", "MM_Core.lua", "MM_Analysis.lua" })
local MM = ROOT.MM
ROOT.ClockOffset = function() return 0 end
ROOT.AuraUp = function() return false end
ROOT.MitLog = {}
ROOT.SpellName = nameOf

local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        fails = fails + 1
        print("  FAIL  " .. name .. (got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
local function has(list, x) for _, v in ipairs(list or {}) do if v == x then return true end end return false end
local function toolOf(tools, sid) for _, t in ipairs(tools or {}) do if t.sid == sid then return t end end return nil end

local G = ROOT.GameLists
local CANT = { 45182, 109298, 209258, 381748, 65116, 272679 }

print("1. the mark")
do
    check("the owner's three: Cheating Death, Narrow Escape, Blessing of the Bronze's buff",
        G.cantPress[45182] and G.cantPress[109298] and G.cantPress[381748])
    local n = 0
    for _ in pairs(G.cantPress) do n = n + 1 end
    check("six marked", n == 6, n)
    for _, sid in ipairs(CANT) do check(nameOf(sid) .. " (" .. sid .. ") can't be pressed", MM.CanPress(sid) == false) end
    check("a real button can: Exhilaration", MM.CanPress(109304) == true)
    check("and Stoneform's button, 20594", MM.CanPress(20594) == true)
    check("the same answer on the root namespace", ROOT.CanPress(109298) == false and ROOT.CanPress(109304) == true)
    check("the lists keep them: Narrow Escape still a Hunter defensive", has(G.defensives.HUNTER, 109298))
end

print("2. a death's snapshot")
do
    MythicMirrorCharDB.defensives = { 109304, 109298, 272679, 45182 }
    MM.watchSince = 0
    local avail, checked, tools, registered = MM.SnapshotAvailability()
    check("Exhilaration was ready", toolOf(tools, 109304) and toolOf(tools, 109304).ready == true)
    check("Narrow Escape, Fortitude of the Bear and Cheating Death aren't tools",
        not toolOf(tools, 109298) and not toolOf(tools, 272679) and not toolOf(tools, 45182))
    check("nor up", has(avail, "Exhilaration") and not has(avail, "Narrow Escape") and not has(avail, "Cheating Death"))
    check("nor registered", registered == 1 + #(MythicMirrorCharDB.defItems or {}), registered)
    check("the saved list is untouched", #MythicMirrorCharDB.defensives == 4)
end

print("3. the class presets")
do
    M.set("UnitClass", function() return "Hunter", "HUNTER", 3 end)
    MythicMirrorCharDB.defensives, MythicMirrorCharDB.removedByUser = {}, {}
    local realPrint = print
    print = function() end
    MM.ApplyClassPresets()
    print = realPrint
    local d = MythicMirrorCharDB.defensives
    check("a Hunter's real buttons added: Turtle, Exhilaration", has(d, 186265) and has(d, 109304))
    check("Narrow Escape and Fortitude of the Bear not added", not has(d, 109298) and not has(d, 272679))
    check("the class list itself keeps them", has(MM.ClassPresetList("HUNTER"), 109298))
    local src = assert(io.open("Hindsight/Settings.lua")):read("*a")
    check("Settings offers a preset only if it can be pressed",
        src:find("local can = not (MM().CanPress and not MM().CanPress(sid))", 1, true) ~= nil)
end

print("4. the TOOLS READY verdict, on deaths saved before the mark")
do
    local function enc(avail)
        local pulls = {}
        for i = 1, 2 do
            pulls[i] = { duration = 200, success = false, date = "2026-12-25 20:0" .. i, ts = 1797900000 + i * 600,
                deaths = { { t = 80, cause = "Shattering Gloom", spellName = "Shattering Gloom", causeID = 99,
                    blizzAvoidable = true, availChecked = true, avail = avail } } }
        end
        return { name = "The Nameless Warden", key = "99001-16", pulls = pulls }
    end
    local function verdict(avail)
        local s = MM.BuildEncounterSummary(enc(avail))
        local c = s and s.clusters and s.clusters[1]
        return c and c.verdict, c and c.availN
    end
    local v, n = verdict({ "Exhilaration" })
    check("a real button ready: TELEGRAPHED - TOOLS READY", v == "TELEGRAPHED - TOOLS READY", v)
    v, n = verdict({ "Narrow Escape" })
    check("only Narrow Escape: no TOOLS READY", v ~= "TELEGRAPHED - TOOLS READY" and n == 0, tostring(v) .. " " .. tostring(n))
    v = verdict({ "Cheating Death", "Blessing of the Bronze" })
    check("only a proc and a buff: no TOOLS READY", v ~= "TELEGRAPHED - TOOLS READY", v)
    v = verdict({ "Stoneform" })
    check("Stoneform stays: 20594 is its button, and shares the name", v == "TELEGRAPHED - TOOLS READY", v)
    local d = enc({ "Narrow Escape" }).pulls[1].deaths[1]
    check("the saved death is untouched", #d.avail == 1)
end

if fails > 0 then print(("harness_cantpress (part 1): %d FAILED"):format(fails)) end
local fails1 = fails

-- ---- the coach and the screens, on the whole addon --------------------
local P = dofile("b_prelude.lua")
local S, NS = P.S, P.NS
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

print("4b. the coach's lines, on a death saved before the mark")
local function oldDeath()
    return { t = 80, pressedChecked = true, pressed = {}, availChecked = true,
        avail = { "Narrow Escape", "Exhilaration" },
        tools = {
            { name = "Narrow Escape", sid = 109298, kind = "spell", ready = true },
            { name = "Exhilaration", sid = 109304, kind = "spell", ready = true },
            { name = "Cheating Death", sid = 45182, kind = "spell", ready = true },
        } }
end
do
    local d = oldDeath()
    local rt = NS.CoachResolveTools(d)
    check("resolved tools: Exhilaration only", #rt == 1 and rt[1].sid == 109304, #rt)
    local lines = table.concat(NS.CoachDefensives(d), " | ")
    check("'Exhilaration was ready'", lines:find("Exhilaration was ready", 1, true) ~= nil, lines)
    check("never 'Narrow Escape was ready' nor Cheating Death", not lines:find("Narrow Escape", 1, true)
        and not lines:find("Cheating Death", 1, true), lines)
    check("the saved death keeps its tools", #d.tools == 3)
end

print("5. Quick Wins' 'You didn't press'")
do
    local ct = { same = true, rows = {
        { id = 109298, judged = true, verdict = "not used" },
        { id = 109304, judged = true, verdict = "not used" },
    } }
    local r = NS.CooldownTimingMiss(ct)
    check("the miss is Exhilaration, never Narrow Escape", r and r.id == 109304, r and r.id)
    ct.rows[2] = nil
    check("a marked one alone: no miss", NS.CooldownTimingMiss(ct) == nil)
end

print("6. drawn: Stay Alive never names one")
do
    rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {})
    local realName = C_Spell and C_Spell.GetSpellName
    local function drawWith(view)
        HindsightCharDB.view = view
        print = quiet; NS.DemoToggle("dps"); print = P.realPrint
        local MM2 = NS.MM
        local realB = MM2.BuildEncounterSummary
        MM2.BuildEncounterSummary = function(...)
            local s = realB(...)
            if type(s) == "table" and s.lastPullDeaths and s.lastPullDeaths[#s.lastPullDeaths] then
                local last = s.lastPullDeaths[#s.lastPullDeaths]
                last.tools, last.pressed, last.pressedChecked = oldDeath().tools, {}, true
            end
            return s
        end
        -- UPDATED the Deep dive cleanup (owner, Dec 26): Deep dive's Stay
        -- Alive lists defensives for deaths that counted only, and the
        -- demo's deaths all came after the pull was lost; the fixture's
        -- death counts, so the same defensive list is drawn
        local realC = MM2.DeathCounted
        MM2.DeathCounted = function() return true end
        local ok, txt = pcall(P.draw, "SURVIVAL")
        MM2.DeathCounted = realC
        MM2.BuildEncounterSummary = realB
        print = quiet; NS.DemoToggle("off"); print = P.realPrint
        return ok, ok and txt or tostring(txt)
    end
    for _, view in ipairs({ "deep", "focus" }) do
        local ok, txt = drawWith(view)
        check(view .. ": Stay Alive draws", ok, not ok and txt or nil)
        check(view .. ": no Narrow Escape, no Cheating Death",
            ok and not txt:find("Narrow Escape", 1, true) and not txt:find("Cheating Death", 1, true))
    end
    local ok, txt = drawWith("deep")
    check("deep: Exhilaration is listed", ok and txt:find("Exhilaration", 1, true) ~= nil)
    HindsightCharDB.view = nil
end

fails = fails + P.failed
if fails > 0 then
    print(("harness_cantpress: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_cantpress: all passed")
