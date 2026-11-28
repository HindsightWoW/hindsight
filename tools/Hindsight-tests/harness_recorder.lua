-- harness_recorder.lua
--
-- THE RECORDER, DRIVEN THROUGH ITS REAL EVENT HANDLERS (1.10.2).
--
-- 1. Pre-pull casts (J1, DE2). NotePre buffers every SUCCEEDED before
--    ENCOUNTER_START and SplicePrePull added each one to p.counts - with
--    none of the filters NoteCast applies. A Twin Flame proc from a
--    pre-pull Emerald Blossom became a counted press, and so did a
--    pre-pull potion. The splice now applies the same item and Pressable
--    filters: a proc or an item goes to p.filtered, never p.counts.
-- 2. Counts at the first death (AE3, roadmap 1.2). p.counts keeps every
--    cast after a combat res while the rate divides by time to death.
--    PLAYER_DEAD now snapshots the counts (p.countsAtDeath) and when the
--    player was last busy (p.busyAtDeath), so rates and gaps stop there.
-- 3. Kill or wipe (ruling 6.2). ENCOUNTER_END's success flag is saved on
--    the pull as p.kill; the difficulty from ENCOUNTER_START as before.
-- This is a harness: it predicts the client (ruling 007). The owner's
-- next raid with a death and a res decides.
-- Mutations that must fail: the splice without its filters; no snapshot
-- at the death; p.kill not recorded.

local M = dofile("wowstub.lua")
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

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
M.set("C_Timer", { After = function() end, NewTicker = function() return { Cancel = function() end } end })
M.set("GetInstanceInfo", function() return "The Venomous Abyss", "raid", 15 end)
M.set("UnitClass", function() return "Evoker", "EVOKER", 13 end)
M.set("GetSpecialization", function() return 2 end)
M.set("GetSpecializationInfo", function() return 1468, "Preservation" end)
M.set("UnitChannelInfo", function() return nil end)
M.set("UnitCastingInfo", function() return nil end)
-- The client's own answer, as the owner's file shows it: Twin Flame
-- (1265991) is not in the spellbook, Emerald Blossom (355913) is.
local TF, EB, ECHO, POT = 1265991, 355913, 364343, 431932
M.set("IsPlayerSpell", function(id) return id ~= TF and id ~= POT end)
M.set("IsSpellKnown", function(id) return id ~= TF and id ~= POT end)
M.set("IsSpellKnownOrOverridesKnown", function() return false end)

local NS = {}
for _, file in ipairs({ "SpecData.lua", "Theme.lua", "MM_Core.lua", "MM_Verdicts.lua", "MM_Analysis.lua",
        "MM_Session.lua", "Core.lua", "Encode.lua", "Rotation.lua" }) do
    local f = assert(loadfile("Hindsight/" .. file))
    local ok, err = pcall(f, "Hindsight", NS)
    if not ok then error(("could not load %s: %s"):format(file, tostring(err))) end
end
NS.Print = function() end
-- the potion is an item use, read from the bags at the pull's start
NS.ItemSpells = function() return { [POT] = true } end
local function fire(ev, ...)
    for _, fr in ipairs(frames) do
        local h = fr.scripts.OnEvent
        if h then h(fr, ev, ...) end
    end
end
local function cast(id) fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id) end
fire("ADDON_LOADED", "Hindsight"); fire("PLAYER_LOGIN"); fire("PLAYER_ENTERING_WORLD")

print("pre-pull casts go through the same filters as the pull's own")
cast(EB); now = now + 0.05; cast(TF); now = now + 1; cast(POT); now = now + 2
fire("ENCOUNTER_START", 3470, "Nek'zali the Soulcoiler", 16, 20)
local p = NS.pull
check("a pull started", p ~= nil)
p = p or { counts = {} }
check("the pre-pull press is counted", (p.counts[EB] or 0) == 1, p.counts[EB])
check("the pre-pull proc is not counted (J1)", p.counts[TF] == nil, p.counts[TF])
check("and is filed with what the client set aside", ((p.filtered or {})[TF] or 0) == 1, (p.filtered or {})[TF])
check("the pre-pull potion is not counted", p.counts[POT] == nil, p.counts[POT])
check("and is filed too", ((p.filtered or {})[POT] or 0) == 1, (p.filtered or {})[POT])
check("the proc is not spliced into the opener", (function()
    for _, id in ipairs(p.seq or {}) do if id == TF or id == POT then return false end end
    return true end)())
check("the difficulty is recorded", p.difficultyID == 16, p.difficultyID)

print("counts and gaps stop at the first death; a res does not move them")
now = now + 1; cast(ECHO)                  -- t = 1
now = now + 4; cast(ECHO)                  -- t = 5
now = now + 5; cast(EB)                    -- t = 10, busy to 11
now = now + 9                              -- t = 19: idle since 11
fire("PLAYER_DEAD")
check("the death is timed on the pull clock", p.diedAt and math.abs(p.diedAt - 19) < 1e-6, p.diedAt)
check("the counts are kept as they stood at the death", type(p.countsAtDeath) == "table"
    and p.countsAtDeath[ECHO] == 2 and p.countsAtDeath[EB] == 2, p.countsAtDeath and p.countsAtDeath[ECHO])
check("and when the player was last busy", p.busyAtDeath and math.abs(p.busyAtDeath - 11) < 1e-6, p.busyAtDeath)
now = now + 0.5; fire("PLAYER_DEAD")       -- a double-fired PLAYER_DEAD
now = now + 30; cast(ECHO); now = now + 2; cast(ECHO)   -- after a combat res
check("the snapshot is not moved by casts after the res", p.countsAtDeath and p.countsAtDeath[ECHO] == 2,
    p.countsAtDeath and p.countsAtDeath[ECHO])
check("p.counts still holds the whole pull", p.counts[ECHO] == 4, p.counts[ECHO])
now = now + 10
fire("ENCOUNTER_END", 3470, "Nek'zali the Soulcoiler", 16, 20, 0)
local saved = HindsightCharDB.pulls and HindsightCharDB.pulls["3470"]
check("the pull is saved", saved ~= nil)
check("a wipe is recorded as one (ruling 6.2)", saved and saved.kill == false, saved and tostring(saved.kill))

print("a kill")
fire("ENCOUNTER_START", 3420, "Sszorak", 15, 20)
now = now + 1; cast(EB); now = now + 40
fire("ENCOUNTER_END", 3420, "Sszorak", 15, 20, 1)
saved = HindsightCharDB.pulls["3420"]
check("a kill is recorded as one", saved and saved.kill == true, saved and tostring(saved.kill))
check("no death, no snapshot", saved and saved.countsAtDeath == nil)

print(failed == 0 and "harness_recorder: PASS" or ("harness_recorder: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
