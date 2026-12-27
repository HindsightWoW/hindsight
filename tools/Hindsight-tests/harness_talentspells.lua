-- harness_talentspells.lua
--
-- CLEANUP 4 (owner, Dec 27): a newly talented spell's row shows without a
-- /reload. The castable cache (Rotation.lua, LooksCastable) was cleared
-- only on a spec change, so a spell the client called "not in your
-- spellbook" before a talent change stayed that way for the session: its
-- row stayed off the Casting page. Now TRAIT_CONFIG_UPDATED,
-- PLAYER_TALENT_UPDATE and SPELLS_CHANGED clear it.
--
-- Checked:
--   * the three events are registered;
--   * before any of them, the cache still answers (the old answer stands);
--   * after each one, the client is asked again and the spell is castable;
--   * the Casting comparison then counts the spell instead of leaving it
--     out as not in the spellbook;
--   * SPELLS_CHANGED redraws once for a burst, never in combat.

local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check

local NEW = 987001        -- a spell the player talents during the session
local known = {}
local asked = 0
local function answer(id) if id == NEW then asked = asked + 1 end return known[id] == true end
S.M.set("IsPlayerSpell", answer)
S.M.set("IsSpellKnown", answer)
S.M.set("IsSpellKnownOrOverridesKnown", answer)
local combat = false
S.M.set("InCombatLockdown", function() return combat end)
-- Only Core.lua's timers are queued: the stub sends every event to every
-- frame, so a frame that in game registers only PLAYER_LOGIN (Minimap.lua)
-- would queue its own here too.
local queued = {}
S.M.set("C_Timer", { After = function(_, fn)
        local src = debug.getinfo(2, "S").short_src or ""
        if src:find("Core.lua", 1, true) and not src:find("MM_Core", 1, true) then queued[#queued + 1] = fn end
    end,
    NewTicker = function() return { Cancel = function() end } end,
    NewTimer = function() return { Cancel = function() end } end })
local function runTimers()
    local q = queued
    queued = {}
    for _, fn in ipairs(q) do fn() end
    return #q
end

print("the three events are registered")
do
    local raw = io.open("Hindsight/Core.lua"):read("*a")
    for _, ev in ipairs({ "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "SPELLS_CHANGED" }) do
        check(ev .. " is registered", raw:find('RegisterEvent, f, "' .. ev .. '"', 1, true) ~= nil)
    end
    check("NS.ResetCastable exists", type(NS.ResetCastable) == "function")
end

print("a talent change makes a newly talented spell castable")
for _, ev in ipairs({ "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "SPELLS_CHANGED" }) do
    known[NEW] = nil
    NS.ResetCastable()
    check(ev .. ": not castable before the talent", NS.Pressable(NEW) == false)
    known[NEW] = true             -- talented now; the cache still says no
    local n = asked
    check(ev .. ": the cached answer stands until an event", NS.Pressable(NEW) == false and asked == n)
    S.fire(ev)
    check(ev .. ": castable after the event", NS.Pressable(NEW) == true)
    runTimers()
end

print("the Casting comparison counts the spell once it is talented")
do
    NS.CurrentSpecKey = NS.CurrentSpecKey or function() return "X:1" end
    local prof = { cpm = { [tostring(NEW)] = 4.0 } }
    known[NEW] = nil
    S.fire("SPELLS_CHANGED"); runTimers()
    -- ReferenceCasts returns the compared rates keyed by id first, and the
    -- reference's spells the client says you don't have fifth ("foreign")
    local function listed()
        local out, _, _, _, foreign = NS.ReferenceCasts(prof, { [NEW] = 0 }, 5)
        return (out or {})[NEW] ~= nil, (foreign or {})[NEW] ~= nil
    end
    local in1, f1 = listed()
    known[NEW] = true
    local in2, f2 = listed()
    check("before: left out as not in the spellbook, even once talented",
        not in1 and f1 and not in2 and f2, tostring(in1) .. "/" .. tostring(in2))
    S.fire("PLAYER_TALENT_UPDATE"); runTimers()
    local in3, f3 = listed()
    check("after the talent: compared", in3 and not f3, tostring(in3))
end

print("SPELLS_CHANGED redraws once for a burst, never in combat")
do
    runTimers()
    local inv = 0
    local realInv = NS.InvalidateDiff
    NS.InvalidateDiff = function(...) inv = inv + 1; return realInv(...) end
    for _ = 1, 25 do S.fire("SPELLS_CHANGED") end
    check("25 events queue one redraw", #queued == 1, #queued)
    runTimers()
    check("which invalidates once", inv == 1, inv)
    combat = true
    for _ = 1, 5 do S.fire("SPELLS_CHANGED") end
    runTimers()
    check("in combat: no redraw", inv == 1, inv)
    known[NEW] = false
    check("but the cache is still cleared", NS.Pressable(NEW) == false)
    combat = false
    NS.InvalidateDiff = realInv
end

P.done("harness_talentspells")
