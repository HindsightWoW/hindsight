-- harness_castlists.lua
--
-- TWO KINDS OF CAST TIMES THAT WERE LOST (task 12 research, after the
-- owner's saved pulls). Driven through the recorder's real event handlers,
-- as harness_recorder.
--
-- 1. Set aside, with times. NoteCast files a cast the client reports but
--    the player can't press (not Pressable) in p.filtered: a count, no
--    time. Stasis's release (370564) is one, and it is what says when
--    Stasis was pressed. Its time now goes to p.filtAt / p.filtID, apart
--    from castAt: the first 12 of an id in a pull, 100 in all.
-- 2. Before the pull, with negative times. The pre-pull buffer kept 10 s.
--    It keeps 40 s now, and every press in them goes to p.preAt / p.preID.
--    The opener, counts and events keep the 10 s rule.
-- Nothing compared or shown reads either list, and a secret value never
-- reaches them.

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
-- Stasis (370537) is pressed; its release (370564) and Twin Flame
-- (1265991) are reported but not in the spellbook. Ids 900001 to 900020
-- stand for more of those. 666 is a secret value.
local STASIS, REL, TF, EB, ECHO, POT, SECRET = 370537, 370564, 1265991, 355913, 364343, 431932, 666
local function pressable(id) return id ~= TF and id ~= POT and id ~= REL and not (id > 900000) end
M.set("IsPlayerSpell", pressable)
M.set("IsSpellKnown", pressable)
M.set("IsSpellKnownOrOverridesKnown", function() return false end)
M.set("issecretvalue", function(v) return v == SECRET end)

local NS = {}
for _, file in ipairs({ "SpecData.lua", "Theme.lua", "MM_Core.lua", "MM_Verdicts.lua", "MM_Analysis.lua",
        "MM_Session.lua", "Core.lua", "Encode.lua", "Rotation.lua" }) do
    local f = assert(loadfile("Hindsight/" .. file))
    local ok, err = pcall(f, "Hindsight", NS)
    if not ok then error(("could not load %s: %s"):format(file, tostring(err))) end
end
NS.Print = function() end
NS.ItemSpells = function() return { [POT] = true } end
local function fire(ev, ...)
    for _, fr in ipairs(frames) do
        local h = fr.scripts.OnEvent
        if h then h(fr, ev, ...) end
    end
end
local function cast(id) fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id) end
fire("ADDON_LOADED", "Hindsight"); fire("PLAYER_LOGIN"); fire("PLAYER_ENTERING_WORLD")
local function has(list, v) for _, x in ipairs(list or {}) do if x == v then return true end end return false end

print("1. presses before the pull: 40 s kept, with negative times; the opener keeps 10 s")
check("the limits (fixture sanity)", NS.PRE_LIMITS and NS.PRE_LIMITS.keep == 40 and NS.PRE_LIMITS.opener == 10
    and NS.FILT_LIMITS and NS.FILT_LIMITS.perId == 12 and NS.FILT_LIMITS.max == 100)
local start = now + 50
now = start - 45; cast(EB)               -- too early: past 40 s
now = start - 35; cast(STASIS)           -- Stasis, 35 s before
now = start - 20; cast(TF)               -- a proc: set aside, not a press
now = start - 15; cast(ECHO)
now = start - 6; cast(SECRET)            -- a secret value
now = start - 5; cast(EB)                -- inside the opener's 10 s
now = start - 3; cast(POT)               -- a potion: an item, not a press
now = start
fire("ENCOUNTER_START", 3420, "Sszorak", 15, 20)
local p = NS.pull or {}
check("the presses of the last 40 s, in order, with negative times", p.preAt and #p.preAt == 3
    and p.preAt[1] == -35 and p.preAt[2] == -15 and p.preAt[3] == -5
    and p.preID[1] == STASIS and p.preID[2] == ECHO and p.preID[3] == EB,
    p.preAt and table.concat(p.preAt, ",") .. " / " .. table.concat(p.preID or {}, ","))
check("not the one 45 s before, the proc, the potion or the secret value",
    not has(p.preID, TF) and not has(p.preID, POT) and not has(p.preID, SECRET) and #(p.preID or {}) == 3)
-- the opener, counts and events as the 10 s rule makes them
check("the opener takes only the last 10 s", p.seq and #p.seq == 1 and p.seq[1] == EB and p.prePull == 1,
    p.seq and table.concat(p.seq, ","))
check("counts: only the press inside the 10 s", p.counts[EB] == 1 and p.counts[STASIS] == nil and p.counts[ECHO] == nil)
check("the potion inside the 10 s is set aside, as before; nothing older is",
    ((p.filtered or {})[POT] or 0) == 1 and (p.filtered or {})[TF] == nil)
check("castAt holds none of them", #(p.castAt or {}) == 0)

print("2. set aside in the pull, with times: 12 of an id, 100 in all")
now = start + 2; cast(STASIS)
now = start + 20; cast(REL)              -- the release: reported, not pressable
for i = 1, 15 do now = now + 0.5; cast(TF) end
check("the release is kept with its time", p.filtAt and p.filtAt[1] == 20 and p.filtID[1] == REL,
    p.filtAt and p.filtAt[1])
local tf = 0
for _, id in ipairs(p.filtID or {}) do if id == TF then tf = tf + 1 end end
check("12 of one id kept, the count still says 15", tf == 12 and p.filtered[TF] == 15, tf .. " / " .. tostring(p.filtered[TF]))
for id = 900001, 900010 do
    for _ = 1, 12 do now = now + 0.2; cast(id) end
end
check("100 in all", #p.filtAt == 100 and #p.filtID == 100, #p.filtAt)
check("every count is still kept", p.filtered[900010] == 12)
now = now + 1; cast(SECRET)
check("a secret value is never kept", not has(p.filtID, SECRET) and not has(p.castID, SECRET))
check("castAt holds the press, not what was set aside", #p.castAt == 1 and p.castID[1] == STASIS
    and not has(p.castID, REL) and not has(p.castID, TF))
check("the times are on the pull clock, to 0.1 s", p.filtAt[2] == 20.5, p.filtAt[2])
now = now + 5
fire("ENCOUNTER_END", 3420, "Sszorak", 15, 20, 1)
local saved = HindsightCharDB.pulls and HindsightCharDB.pulls["3420"]
check("both lists are saved with the pull", saved and saved.preAt and saved.filtAt and #saved.filtAt == 100)

print("3. a pull with neither")
now = now + 120                          -- the buffer is long past
fire("ENCOUNTER_START", 3421, "The Mother", 15, 20)
p = NS.pull or {}
now = now + 1; cast(EB)
now = now + 1; cast(ECHO)
now = now + 30
fire("ENCOUNTER_END", 3421, "The Mother", 15, 20, 1)
saved = HindsightCharDB.pulls["3421"]
check("no list is made", saved and saved.preAt == nil and saved.preID == nil and saved.filtAt == nil
    and saved.filtID == nil)
check("the casts are as before", saved and #saved.castAt == 2 and saved.counts[EB] == 1 and saved.counts[ECHO] == 1)

print(failed == 0 and "harness_castlists: PASS" or ("harness_castlists: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
