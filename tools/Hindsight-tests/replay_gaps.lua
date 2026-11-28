-- replay_gaps.lua <events file> <order>
--
-- RULING 007 (X0 offline): replay a logged fight through the REAL
-- client's gap counter (Rotation.lua), with UnitCastingInfo and
-- UnitChannelInfo answering the way the game does - casting from a
-- hardcast's START to its end, channelling for an empower's whole hold.
-- harness_gapparity stubs both to nil, which is why it never saw
-- 1.10.0's empower gaps.
--
-- Not a harness (no "harness_" prefix, so the gate does not run it).
-- replay_gaps.py writes the events file from a combat log and runs this
-- against whichever addon is in Hindsight/ beside it.
--
-- events file:  "= <name>|<encounterID>|<duration>"  then  "<t> <type> <spell>"
--   type: begincast | cast | castfailed | empowerstart | empowerend
-- order: "succ_stop" (SUCCEEDED then STOP when a hardcast completes) or
--        "stop_succ". The game's order is not documented; replaying both
--        and comparing with recorded pulls says which.

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local realPrint = print
print = function() end
NS.Print = function() end
local path, order = arg[1], arg[2] or "succ_stop"
for _, e in ipairs(S.loadErr) do realPrint("LOADERR " .. e) end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

local CAST, CHAN = nil, nil
S.M.set("UnitCastingInfo", function(u) if u == "player" and CAST then return "Spell", "", 0, 0, 0, false, "g", false, CAST end end)
S.M.set("UnitChannelInfo", function(u) if u == "player" and CHAN then return "Spell", "", 0, 0, 0, false, false, CHAN, true, 3 end end)

local fights, cur = {}, nil
for line in io.lines(path) do
    local hdr = line:match("^= (.+)$")
    if hdr then
        local name, enc, dur = hdr:match("^(.-)|(%d+)|([%d%.]+)$")
        cur = { name = name, enc = tonumber(enc), dur = tonumber(dur), ev = {} }
        fights[#fights + 1] = cur
    elseif cur then
        local t, k, s = line:match("^(%S+)%s+(%S+)%s+(%d+)")
        if t then cur.ev[#cur.ev + 1] = { t = tonumber(t), k = k, s = tonumber(s) } end
    end
end

local function go(ev, s) S.fire(ev, "player", "cast-guid", s) end
for _, f in ipairs(fights) do
    CAST, CHAN = nil, nil
    S.fire("ENCOUNTER_START", f.enc, f.name, 16, 20)
    local p = NS.pull
    local now = 0
    for _, e in ipairs(f.ev) do
        if e.t >= 0 then
            S.adv(e.t - now); now = e.t
            if e.k == "begincast" then
                CAST = e.s; go("UNIT_SPELLCAST_START", e.s)
            elseif e.k == "cast" then
                if CAST == e.s then
                    if order == "stop_succ" then
                        CAST = nil; go("UNIT_SPELLCAST_STOP", e.s); go("UNIT_SPELLCAST_SUCCEEDED", e.s)
                    else
                        go("UNIT_SPELLCAST_SUCCEEDED", e.s); CAST = nil; go("UNIT_SPELLCAST_STOP", e.s)
                    end
                else
                    go("UNIT_SPELLCAST_SUCCEEDED", e.s)
                end
            elseif e.k == "castfailed" then
                if CAST == e.s then CAST = nil; go("UNIT_SPELLCAST_STOP", e.s) end
            elseif e.k == "empowerstart" then
                CHAN = e.s; go("UNIT_SPELLCAST_EMPOWER_START", e.s)
            elseif e.k == "empowerend" then
                CHAN = nil; go("UNIT_SPELLCAST_EMPOWER_STOP", e.s)
            end
        end
    end
    if f.dur and f.dur > now then S.adv(f.dur - now) end
    S.fire("ENCOUNTER_END", f.enc, f.name, 16, 20, 1)
    local secs = 0
    for _, d in ipairs((p and p.dead) or {}) do secs = secs + d.len end
    realPrint(string.format("REPLAY %s|%d|%.2f", f.name, #((p and p.dead) or {}), secs))
    S.adv(30)
end
