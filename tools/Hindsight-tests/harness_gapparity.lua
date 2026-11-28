-- harness_gapparity.lua
--
-- RULING 005, X1: ONE GAP COUNTER, TWO PLACES.
--
-- X1 compares your time in gaps over 2 s with top players'. The client
-- counts gaps from UNIT_SPELLCAST_* events (Rotation.lua); the reference
-- will count them from logs (gaps.py). If the two rules drift, the
-- comparison is between two different measurements. This drives the
-- REAL client with the fixtures in gap_fixtures.lua and prints one
-- canonical line per fixture; test_gaps.py runs gaps.py on the same file
-- and requires the same lines (it runs this harness when Lua is there).
-- On its own, this harness also checks a few answers by hand.

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local realPrint = print
print = function() end
NS.Print = function() end
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
-- WHAT THE GAME ANSWERS. The client's instant branch asks
-- UnitCastingInfo/UnitChannelInfo whether something is running. This
-- harness used to stub both to nil, and so could not see 1.10.0's
-- empower gaps: in the game UnitChannelInfo reports an empower for its
-- whole hold, so the SUCCEEDED at the empower's start read as "busy
-- already" and neither closed the gap nor held a GCD. Replaying seven of
-- the owner's logged pulls through 1.10.0 with these answers reproduced
-- the gaps the client recorded on all seven (ruling 007). Every fixture
-- now runs both ways, and the two must agree.
local GAME, CAST, CHAN = false, nil, nil
S.M.set("UnitChannelInfo", function(u) if GAME and u == "player" and CHAN then return "Spell", "", 0, 0, 0, false, false, CHAN, true, 3 end end)
S.M.set("UnitCastingInfo", function(u) if GAME and u == "player" and CAST then return "Spell", "", 0, 0, 0, false, "g", false, CAST end end)

local EV = { START = "UNIT_SPELLCAST_START", STOP = "UNIT_SPELLCAST_STOP",
             CHSTART = "UNIT_SPELLCAST_CHANNEL_START", CHSTOP = "UNIT_SPELLCAST_CHANNEL_STOP",
             EMPSTART = "UNIT_SPELLCAST_EMPOWER_START", EMPSTOP = "UNIT_SPELLCAST_EMPOWER_STOP",
             SUCC = "UNIT_SPELLCAST_SUCCEEDED" }
local fixtures, cur = {}, nil
local FIXTURES = dofile("gap_fixtures.lua")
for line in (FIXTURES .. "\n"):gmatch("([^\n]*)\n") do
    local name = line:match("^= (.+)$")
    if name then cur = { name = name, ev = {} }; fixtures[#fixtures + 1] = cur
    elseif cur and line:match("^%d") then
        local t, k, s = line:match("^(%S+)%s+(%S+)%s+(%d+)")
        cur.ev[#cur.ev + 1] = { t = tonumber(t), kind = k, spell = tonumber(s) }
    end
end

local function run(fx)
    S.fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    local p = NS.pull
    local t0 = 0
    CAST, CHAN = nil, nil
    for _, e in ipairs(fx.ev) do
        S.adv(e.t - t0); t0 = e.t
        local k = e.kind
        if k == "START" then CAST = e.spell
        elseif k == "CHSTART" or k == "EMPSTART" then CHAN = e.spell
        elseif k == "CHSTOP" or k == "EMPSTOP" then CHAN = nil end
        if k == "STOP" then CAST = nil end
        S.fire(EV[k], "player", "cast-guid", e.spell)
    end
    local gaps, dead, secs, spans = #(p.gaps or {}), #(p.dead or {}), 0, {}
    for _, d in ipairs(p.dead or {}) do
        secs = secs + d.len
        spans[#spans + 1] = string.format("%.2f+%.2f", d.at, d.len)
    end
    fx.counts = {}
    for id, n in pairs(p.counts or {}) do fx.counts[id] = n end
    S.adv(5); S.fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
    return string.format("%s | gaps %d | dead %d | %.2f s | %s", fx.name, gaps, dead, secs, table.concat(spans, " "))
end

local stubbed = {}
GAME = false
for _, fx in ipairs(fixtures) do stubbed[#stubbed + 1] = run(fx) end
local lines = {}
GAME = true
for _, fx in ipairs(fixtures) do lines[#lines + 1] = run(fx) end
for _, l in ipairs(lines) do realPrint("GAPLINE " .. l) end

check("fixtures read", #fixtures >= 5, #fixtures)
for i, l in ipairs(lines) do
    check("with the game's casting answers, same as without: " .. fixtures[i].name,
        l == stubbed[i], l .. "  vs  " .. stubbed[i])
end
-- by hand: instants at 0.5, 1.5, 2.6, 6.0, 6.9 with a 1 s GCD leave one
-- gap over 2 s, from 3.6 to 6.0 (2.4 s)
check("instants: one gap over 2 s of 2.40 s", lines[1]:find("| dead 1 | 2.40 s | 3.60+2.40", 1, true) ~= nil, lines[1])
check("a hardcast closes its own gap", lines[2]:find("| dead 1 | 3.30 s | 1.70+3.30", 1, true) ~= nil, lines[2])
check("an instant during a hardcast is no gap", lines[3]:find("| dead 1 | 4.00 s | 2.50+4.00", 1, true) ~= nil, lines[3])
check("inside a channel nothing is a gap", lines[4]:find("| dead 1 | 4.00 s | 5.00+4.00", 1, true) ~= nil, lines[4])
check("a pause over a minute is not kept", lines[6]:find("| dead 1 | 2.50 s | 76.00+2.50", 1, true) ~= nil, lines[6])
-- 1.10.1: the empower hold (2.0-4.5) is busy, so the only gap over 2 s
-- is 6.6 -> 9.0; on 1.10.0 the hold read as idle and 3.0 -> 5.6 was a
-- second one
check("an empowered hold is not a gap", lines[7]:find("| dead 1 | 2.40 s | 6.60+2.40", 1, true) ~= nil, lines[7])

-- counted once each: two channels in a row are two casts (the second
-- used to inherit the first one's "already counted"), and an empowered
-- cast is one cast, not one per event
check("two channels in a row count as two casts", (fixtures[8].counts[301] or 0) == 2, fixtures[8].counts[301])
check("an empowered cast counts once", (fixtures[7].counts[355936] or 0) == 1, fixtures[7].counts[355936])

print = realPrint
print(failed == 0 and "harness_gapparity: PASS" or ("harness_gapparity: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
