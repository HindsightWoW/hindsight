-- harness_withheld.lua
--
-- RULING 002: COUNT THE CASTS THE CLIENT WITHHELD.
--
-- A cast whose spell id arrives secret is dropped (it cannot be named),
-- and until 1.9.3 nothing said so. The pull now counts its cast events
-- and how many were withheld, so P0a can say what it could read, and gate
-- G1 can check the count against the player's own log. Driven through the
-- real event handlers, as harness_pullsave is.

local M = dofile("wowstub.lua")
local SECRET = { [999001] = true, [999002] = true }
M.set("issecretvalue", function(v) return SECRET[v] == true end)

local failed = 0
local function check(name, cond, got)
    if cond then
        print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

-- Frames that keep their scripts, so events can be delivered.
local frames = {}
M.set("CreateFrame", function()
    local fr = { scripts = {} }
    setmetatable(fr, { __index = function(_, k)
        if k == "SetScript" then
            return function(self, n, fn) self.scripts[n] = fn; return self end
        end
        return function() return fr end
    end })
    frames[#frames + 1] = fr
    return fr
end)
local now = 1000
M.set("GetTime", function() return now end)
M.set("C_Timer", { After = function() end,
                   NewTicker = function() return { Cancel = function() end } end })
local mapID = nil
M.set("C_ChallengeMode", {
    GetActiveChallengeMapID = function() return mapID end,
    GetMapUIInfo = function() return "Voidscar Arena" end,
})
M.set("GetInstanceInfo", function()
    if mapID then return "Voidscar Arena", "party", 8 end
    return "The Venomous Abyss", "raid", 14
end)
M.set("UnitClass", function() return "Rogue", "ROGUE", 4 end)
M.set("GetSpecialization", function() return 1 end)
M.set("GetSpecializationInfo", function() return 259, "Assassination" end)

-- The recording half of the addon, in toc order. The UI files draw and
-- need a real client; nothing in them saves a pull.
local NS = {}
for _, file in ipairs({ "SpecData.lua", "Theme.lua", "MM_Core.lua",
        "MM_Verdicts.lua", "MM_Analysis.lua", "MM_Session.lua",
        "Core.lua", "Encode.lua", "Rotation.lua" }) do
    local f = assert(loadfile("Hindsight/" .. file))
    local ok, err = pcall(f, "Hindsight", NS)
    if not ok then error(("could not load %s: %s"):format(file, tostring(err))) end
end

local function fire(ev, ...)
    for _, fr in ipairs(frames) do
        local h = fr.scripts.OnEvent
        if h then h(fr, ev, ...) end
    end
end
local function caught()
    local list = (MythicMirrorDB and MythicMirrorDB.errors) or {}
    local first = list[1]
    return #list, first and first.msg
end

fire("ADDON_LOADED", "Hindsight")
fire("PLAYER_LOGIN")
fire("PLAYER_ENTERING_WORLD")

local function cast(id)
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-guid", id)
    now = now + 1.5
end

print("W1: outside a pull nothing is counted")
cast(1752); cast(999001)
check("no pull, no counter", NS.pull == nil)

print("W2: a boss pull counts its cast events and the withheld ones")
fire("ENCOUNTER_START", 3420, "Sszorak", 14, 20)
for _ = 1, 6 do cast(1752) end
cast(999001); cast(999002); cast(999001)
fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "x", 999001)   -- not yours
fire("UNIT_SPELLCAST_SUCCEEDED", "boss1", "x", 999002)    -- the boss's
now = now + 120
fire("ENCOUNTER_END", 3420, "Sszorak", 14, 20, 0)
local lp = HindsightCharDB and HindsightCharDB.lastPull or {}
check("9 of your cast events seen", lp.castEvents == 9, lp.castEvents)
check("3 withheld", lp.castWithheld == 3, lp.castWithheld)
check("withheld ids are not recorded as casts",
    not ((lp.counts or {})[999001] or (lp.counts or {})[999002]))
check("readable casts still recorded", ((lp.counts or {})[1752] or 0) >= 1,
    (lp.counts or {})[1752])
check("the debug line says it",
    NS.WithheldLine(lp) == "own casts withheld: 3 of 9 cast events", NS.WithheldLine(lp))

print("W3: nothing withheld, and an older pull")
fire("ENCOUNTER_START", 3420, "Sszorak", 14, 20)
cast(1752); cast(1752)
now = now + 60
fire("ENCOUNTER_END", 3420, "Sszorak", 14, 20, 0)
lp = HindsightCharDB.lastPull or {}
check("zero withheld reads as zero",
    NS.WithheldLine(lp) == "own casts withheld: 0 of 2 cast events", NS.WithheldLine(lp))
fire("ENCOUNTER_START", 3420, "Sszorak", 14, 20)
now = now + 30
fire("ENCOUNTER_END", 3420, "Sszorak", 14, 20, 0)
lp = HindsightCharDB.lastPull or {}
check("a pull with no casts reads 0 of 0, not 'not counted'",
    NS.WithheldLine(lp) == "own casts withheld: 0 of 0 cast events", NS.WithheldLine(lp))
check("a pull from before 1.9.3 says it was not counted",
    NS.WithheldLine({ savedAt = 1 }) == "own casts withheld: not counted on this pull")
check("no pull says the same", NS.WithheldLine(nil):find("not counted", 1, true) ~= nil)
local n, msg = caught()
check("no error caught", n == 0, msg)

print(failed == 0 and "harness_withheld: PASS" or ("harness_withheld: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
