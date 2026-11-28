-- harness_downtime.lua
--
-- NO FINDING FROM A HIDDEN SCORE (AE10, house rule 1; roadmap 1.7).
--
-- The DPS "Downtime" finding (WHAT TO CHANGE, observed) was raised when
-- 0.65 x density + 0.35 x (100 - 6 x gaps a minute) fell under 60: fixed
-- weights, a fixed 6 per gap, no reference for the gap part. Two pulls
-- with the same casts a minute against the same reference got different
-- answers from the weights alone (ae_downtime_trigger.lua: 61.20 -> none,
-- 59.10 -> Downtime). A finding comes from a comparison with top players'
-- own range, never from a weighted score. The reference carries no range
-- for casts a minute in total, and X1's finding sentence waits for its
-- toggle (ruling 7.2), so no Downtime finding is raised today; the CASTING
-- card still prints "your casts a minute vs theirs".
-- Mutations that must fail: the weighted trigger restored in Priorities;
-- the 0.65/0.35 weights restored in RotationDiff.

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local realPrint = print
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
print = function() end
NS.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

realPrint("Priorities: no finding from the score")
do
    local realR = NS.RotationDiff
    local function weighted(myTotal, theirTotal, perMin)
        local density = math.max(0, math.min(100, 100 * math.min(1, myTotal / theirTotal)))
        return density * 0.65 + math.max(0, math.min(100, 100 - perMin * 6)) * 0.35
    end
    local got = {}
    for _, perMin in ipairs({ 3.0, 4.0 }) do
        local v = weighted(20, 40, perMin)
        NS.RotationDiff = function()
            return { rates = {}, follows = {}, samples = 20, castSamples = 20,
                scores = { uptime = { value = v, samples = 20, mine = "20.0", theirs = "40.0",
                    detail = string.format("20 vs 40 casts/min  \194\183  %.1f gaps over 2s per min", perMin) } } }
        end
        local found = false
        for _, f in ipairs(NS.Priorities() or {}) do if f.id == "EXECUTION:downtime" then found = true end end
        got[#got + 1] = found
    end
    NS.RotationDiff = realR
    check("same casts a minute, 3 or 4 gaps a minute: the same answer", got[1] == got[2],
        tostring(got[1]) .. "/" .. tostring(got[2]))
    check("and no Downtime finding from the score at all", not got[1] and not got[2])
end

realPrint("RotationDiff: the internal value does not weigh gaps")
do
    local prof = { runSeconds = 300, cpm = { ["101"] = 20, ["102"] = 20 } }
    local pull
    local realHP, realSP = NS.HeroProfile, NS.SelectedPull
    NS.HeroProfile = function() return prof, "Priest:Shadow", { mode = "unsegmented" } end
    NS.SelectedPull = function() return pull end
    NS.SpecKeyOverride = "Priest:Shadow"
    local function uptime(gaps)
        pull = { kind = "boss", label = "Fixture", specKey = "Priest:Shadow", identity = 2, events = 40,
                 role = "DAMAGER", duration = 120, activeDuration = 120,
                 counts = { [101] = 20, [102] = 20 }, seq = {}, gaps = gaps }
        if NS.InvalidateDiff then NS.InvalidateDiff("test") end
        local out = NS.RotationDiff()
        return out and out.scores and out.scores.uptime
    end
    local a = uptime({ 1, 1, 1 })
    local b = uptime({ 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3 })
    check("the CASTING card is still drawn from casts a minute", a and a.mine == "20.0" and a.theirs == "40.0",
        a and (tostring(a.mine) .. " vs " .. tostring(a.theirs)))
    check("two pulls differing only in gaps carry the same value", a and b and a.value == b.value,
        a and b and (tostring(a.value) .. " / " .. tostring(b.value)))
    NS.HeroProfile, NS.SelectedPull, NS.SpecKeyOverride = realHP, realSP, nil
end

print = realPrint
print(failed == 0 and "harness_downtime: PASS" or ("harness_downtime: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
