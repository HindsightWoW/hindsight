-- harness_castdedup.lua
--
-- RULING 15.3 (castRule 2): ONE PRESS RULE, TWO PLACES. The client keeps a
-- same-id repeat inside 0.15 s of the last COUNTED event once (Rotation.lua
-- NoteCast); the reference counts with casts.count_presses. This drives the
-- REAL client with cast_dedup_fixtures.lua and prints one DEDUPLINE per
-- fixture; test_cast_dedup.py runs count_presses on the same file and
-- requires the same lines. On its own it checks the ruled answers.
dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local realPrint = print
print = function() end
NS.Print = function() end
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else failed = failed + 1; realPrint(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or "")) end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
-- an exact clock: the fixture's own milliseconds, never a sum of steps
local CLK = 1000
S.M.set("GetTime", function() return CLK end)
local fixtures, cur = {}, nil
for line in (dofile("cast_dedup_fixtures.lua") .. "\n"):gmatch("([^\n]*)\n") do
    local name = line:match("^= (.+)$")
    if name then cur = { name = name, ev = {} }; fixtures[#fixtures + 1] = cur
    elseif cur and line:match("^%d") then
        local ms, s = line:match("^(%S+)%s+(%d+)")
        cur.ev[#cur.ev + 1] = { ms = tonumber(ms), spell = tonumber(s) }
    end
end
local got = {}
for _, fx in ipairs(fixtures) do
    CLK = 0.1
    S.fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    local p = NS.pull
    local n0 = p and p.events or 0
    for _, e in ipairs(fx.ev) do
        -- the fixture's milliseconds as seconds, with no offset: 0.65 - 0.5 is
        -- 0.15 or more in floats, while 1000.65 - 1000.5 is not (the 0.15 s
        -- boundary itself is float-ambiguous in the game too: ruling 14.16c)
        CLK = e.ms / 1000
        S.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-guid", e.spell)
    end
    local n = (p and p.events or 0) - n0
    CLK = CLK + 5
    S.fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 1)
    got[fx.name] = n
    realPrint(("DEDUPLINE %s | %d"):format(fx.name, n))
end
local want = { ["same id at +0"] = 1, ["same id at +50"] = 1, ["same id at +149.9"] = 1, ["same id at +150"] = 2,
               ["same id at +151"] = 2, ["another id between two same-id events"] = 3,
               ["three same-id events at 100 ms steps"] = 2, ["two events per press, five presses"] = 5 }
for name, n in pairs(want) do check(name .. ": " .. n .. " counted", got[name] == n, got[name]) end
realPrint(failed == 0 and "HARNESS PASS" or ("HARNESS FAIL (" .. failed .. ")"))
os.exit(failed == 0 and 0 or 1)
