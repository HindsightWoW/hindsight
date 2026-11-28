-- harness_rank.lua
--
-- A PATTERN OUTRANKS A ONE-OFF (2.0 P1). Confidence says how sure Hindsight
-- is that a finding is real. An Execution gap seen on most of your recent
-- compared pulls is more surely a pattern; one seen for the first time in
-- many is more likely a one-off. So, from the finding log:
--   * medium -> high: on at least 60% of 5 or more compared pulls
--   * high -> medium: the first time in 5 or more compared pulls
-- Never: a finding already capped by a thin reference, a low one, one marked
-- not comparable, or in the demo (no history). Findings sort by confidence
-- first, so a lifted pattern can lead the Overview.

dofile("sweepstub.lua")
local S, NS, M = SWEEP, SWEEP.NS, SWEEP.M
NS.Print = function() end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

-- A real pull on Sszorak (not the demo), then a crafted Execution comparison.
local queue = {}
M.set("C_Timer", { After = function(_, fn) queue[#queue + 1] = fn end,
    NewTicker = function() return { Cancel = function() end } end,
    NewTimer = function() return { Cancel = function() end } end })
local now = 5000
M.set("GetTime", function() return now end)
HindsightDB.encounter = "3420"
S.fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
now = now + 200
S.fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
HindsightCharDB.pulls["3420"].savedAt = 1000

local realRot = NS.RotationDiff
local function useRot(mine, theirs, samples)
    NS.RotationDiff = function()
        return { scores = {}, samples = samples or 19, follows = {},
            rates = { { name = "Mind Blast", id = 8092, mine = mine, theirs = theirs,
                delta = mine - theirs, band = "below", p10 = theirs - 1, p50 = theirs,
                p90 = theirs + 1, n = 20 } } }
    end
end
local ID = "EXECUTION:rate:8092"
local function history(list)
    local pulls = {}
    for k, has in ipairs(list) do
        pulls[k] = { t = k * 10, ex = true, ids = has and { ID } or {} }
    end
    HindsightCharDB.findingLog = { ["3420"] = { titles = {}, pulls = pulls } }
end
local function find()
    if NS.InvalidateDiff then NS.InvalidateDiff("rank") end
    for _, f in ipairs(NS.Priorities() or {}) do
        if f.id == ID then return f end
    end
end

print("fixture")
useRot(6, 8)
history({})
local base = find()
check("a moderate gap is a medium finding (fixture sanity)", base and base.conf == "medium",
    base and base.conf)
useRot(4, 8)
local big = find()
check("a large gap is a high finding (fixture sanity)", big and big.conf == "high", big and big.conf)

print("a pattern is surer")
useRot(6, 8)
history({ true, true, false, true, true, true })   -- this pull + 5 of 6 = 6 of 7
local f = find()
check("on 6 of 7 compared pulls: medium becomes high", f and f.conf == "high", f and f.conf)
history({ true, false, true, false })              -- 3 of 5: exactly 60%
f = find()
check("on 3 of 5: 60% is enough", f and f.conf == "high", f and f.conf)
history({ true, false, false, false })             -- 2 of 5
f = find()
check("on 2 of 5: stays medium", f and f.conf == "medium", f and f.conf)
history({ true, true, true })                      -- 4 of 4: too few pulls
f = find()
check("4 compared pulls are too few to change it", f and f.conf == "medium", f and f.conf)

print("a one-off is less sure")
useRot(4, 8)
history({ false, false, false, false, false })    -- first time in 6
f = find()
check("first time in 6 compared pulls: high becomes medium", f and f.conf == "medium", f and f.conf)
history({ false, false, false })                  -- first time in 4
f = find()
check("first time in 4: too few to change it", f and f.conf == "high", f and f.conf)

print("what recurrence never overrides")
useRot(4, 8, 6)                                   -- a large gap on a thin reference: capped to medium
history({ true, true, true, true, true })
f = find()
check("a finding capped by a thin reference stays capped", f and f.conf == "medium" and f.capped,
    f and tostring(f.conf) .. "/" .. tostring(f.capped))
useRot(6, 8)
NS.RotationDiff = (function(inner)
    return function() local r = inner(); r.warnEncounter = "another fight"; return r end
end)(NS.RotationDiff)
f = find()
check("a finding marked not comparable is not lifted", f and f.conf ~= "high", f and f.conf)
NS.RotationDiff = realRot

print("a lifted pattern ranks higher")
-- Findings sort by confidence, then weight. Lifted to high, the Execution
-- finding passes every medium one (here the hero-tree finding); the high
-- Build findings, heavier, still lead.
do
    -- Its own medium competitor, whatever the reference data holds: a
    -- hero-tree finding at medium (20 players, 40% on your tree). The first
    -- version leaned on the stub character's data having one, and failed on
    -- newer data that does not.
    local realHS, realMP = NS.HeroSplit, NS.MyProfile
    NS.MyProfile = function(...) return realMP(...) or {} end   -- the finding needs a profile
    NS.HeroSplit = function() return { total = 20, topIsMine = false, topName = "Other Tree",
        pctKind = "exact", mine = 8, topN = 12, pct = 0.4, myName = "My Tree", fieldN = 20 } end
    useRot(6, 8)
    local function pos(list)
        for i, x in ipairs(list) do if x.id == ID then return i, list end end
    end
    history({})
    local before, bl = pos(NS.Priorities() or {})
    history({ true, true, true, true, true, true })
    local after, al = pos(NS.Priorities() or {})
    check("it moves up", before and after and after < before,
        tostring(before) .. " -> " .. tostring(after))
    local passedMedium = true
    for i = 1, (after or 1) - 1 do
        if al[i].conf ~= "high" then passedMedium = false end
    end
    check("only high findings stay above it", after and passedMedium)
    local hero
    for _, x in ipairs(al) do if x.id == "BUILD:herotree" then hero = x end end
    check("the medium competitor is there (fixture sanity)", hero and hero.conf == "medium",
        hero and hero.conf)
    NS.HeroSplit, NS.MyProfile = realHS, realMP
end

print("the demo is untouched")
do
    NS.RotationDiff = realRot
    NS.DemoToggle("tank")
    local a = {}
    for _, x in ipairs(NS.Priorities() or {}) do a[#a + 1] = x.id .. "=" .. x.conf end
    check("demo findings and confidence as before (no history in the demo)",
        #a > 0 and table.concat(a, ","):find(ID, 1, true) == nil, table.concat(a, ","))
    NS.DemoOff()
end
NS.RotationDiff = realRot

print(failed == 0 and "harness_rank: all passed" or ("harness_rank: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
