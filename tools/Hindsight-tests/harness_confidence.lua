-- Confidence caps and the action text that rides with them.
--
-- The Overview once listed a finding as one of "2 things worth looking
-- at", told the reader "Work it into your priority", and then labelled
-- it LOW with a footnote saying the addon cannot see enough to judge
-- it. An imperative under a label that has just withdrawn the evidence
-- for it is the addon arguing with itself, and it is the failure mode
-- this whole product is meant to avoid.
--
-- The rule: confidence and action are one decision. If the sample is
-- too thin to judge, the row says so instead of instructing.

local M = dofile("wowstub.lua")
local NS = M.mustLoad({ "Theme.lua", "Core.lua" })

local fails = 0
local function check(name, cond, got)
    if cond then
        print("  ok    " .. name)
    else
        print(("  FAIL  %s%s"):format(name,
            got and ("  (got " .. tostring(got) .. ")") or ""))
        fails = fails + 1
    end
end

assert(type(NS.Priorities) == "function", "NS.Priorities is missing")

-- An imperative is a sentence telling the reader to do something. A
-- LOW-confidence row must not contain one.
local IMPERATIVES = {
    "Work it into", "Press ", "Use it", "Cast ", "Add ", "Drop ",
    "Fix ", "Take ", "Swap ",
}
local function hasImperative(s)
    s = tostring(s or "")
    for _, phrase in ipairs(IMPERATIVES) do
        if s:find(phrase, 1, true) then return phrase end
    end
    return nil
end

-- Build findings with a controllable sample size and let the real
-- confidence pass run over them.
local function findingsWith(samples)
    NS.HeroProfile = function()
        return { spec = "Discipline", cpm = { ["585"] = 6.0 }, opener = { 585 },
                 samples = samples, castSamples = samples },
               "Priest:Discipline",
               { mode = "hero", name = "Voidweaver", samples = samples }
    end
    NS.MyProfile = function()
        return { spec = "Discipline", cpm = { ["585"] = 6.0 }, opener = { 585 },
                 samples = samples, castSamples = samples },
               "Priest:Discipline"
    end
    -- Priorities reads rot.rates (not .rows), and only treats a gap as
    -- a finding when delta < -1 against a real reference rate.
    NS.RotationDiff = function()
        -- samples is a TOP-LEVEL field on the diff (rot.samples), which
        -- is what the finding copies and what the cap then reads.
        return { samples = samples, scores = {}, rates = {
            { name = "Smite", id = 585, spellID = 585,
              mine = 3.6, theirs = 6.6, delta = -3.0 },
        } }
    end
    NS.BuildDiff = function() return nil end
    local ok, out = pcall(NS.Priorities)
    if not ok then return nil, out end
    return out or {}
end

-- Any finding the cap marks LOW must not also instruct.
local thin = findingsWith(3) or {}
local sawLow, cleanLow = false, true
for _, p in ipairs(thin) do
    if p.conf == "low" then
        sawLow = true
        local bad = hasImperative(p.action)
        if bad then
            cleanLow = false
            check("LOW finding carries no imperative", false,
                ("%q contains %q"):format(tostring(p.action), bad))
        end
    end
end
if sawLow and cleanLow then
    check("LOW findings carry no imperative", true)
elseif not sawLow then
    -- Not a pass and not a failure of the rule - the fixture did not
    -- reach the branch. Say so rather than reporting a green tick for
    -- an assertion that never ran.
    print("  note  no LOW finding produced by this fixture"
        .. " - cap branch not exercised")
end

-- The cap itself: a finding backed by fewer than 5 samples must never
-- be presented as HIGH confidence.
local overclaimed = {}
for _, p in ipairs(thin) do
    local n = tonumber(p.samples) or 0
    if n > 0 and n < 5 and p.conf == "high" then
        overclaimed[#overclaimed + 1] = tostring(p.title or p.name or "?")
    end
end
check("no finding claims HIGH on under 5 samples",
    #overclaimed == 0, table.concat(overclaimed, ", "))

-- A capped row should say what it is: a lead, not a verdict.
local saidLead = false
for _, p in ipairs(thin) do
    if p.conf == "low" and tostring(p.action):find("verdict", 1, true) then
        saidLead = true
    end
end
if sawLow then
    check("capped findings name themselves as a lead, not a verdict", saidLead)
end

-- DOWNTIME IS CAPPED LIKE EVERYTHING ELSE.
-- It carried no sample count, so the cap never saw it: on a hero tree
-- with one cast log it headlined at MEDIUM beside a correctly-capped
-- finding from the same log. Driven through the real Priorities.
local function downtimeWith(samples)
    NS.RotationDiff = function()
        return { samples = samples, castSamples = samples, rates = {},
                 scores = { uptime = { value = 30, samples = samples,
                                       detail = "gappy" } } }
    end
    NS.BuildDiff = function() return nil end
    for _, p in ipairs(NS.Priorities() or {}) do
        if p.title == "Downtime" then return p end
    end
end
-- 1.10.2 (AE10, house rule 1): Downtime is no longer raised from the
-- internal score at all - its producer was the weighted score this cap
-- once missed. The expectation changes from "capped" to "absent at any
-- sample count"; harness_downtime pins the rule itself.
local thinDown = downtimeWith(1)
check("no Downtime finding from a score, on one log", thinDown == nil,
    thinDown and thinDown.conf)
local richDown = downtimeWith(20)
check("nor on twenty", richDown == nil, richDown and richDown.conf)

-- TWO CONSENSUS TALENTS ARE ONE FINDING, NOT THE SAME SENTENCE TWICE.
-- Grouping started at three, so exactly two missing talents showed as
-- two rows each reading "All 26 reference players take this." Driven
-- through the real Priorities.
local function buildFindings(missing)
    NS.RotationDiff = function() return nil end
    NS.BuildDiff = function()
        return { samples = 26, missing = missing, extra = {} }
    end
    local out = {}
    for _, p in ipairs(NS.Priorities() or {}) do
        if p.area == "BUILD" then out[#out + 1] = p end
    end
    return out
end
local two = buildFindings({ { name = "Mind Devourer", count = 26 },
                            { name = "Psychic Link", count = 26 } })
check("two consensus talents make one finding", #two == 1, #two)
check("titled as a group",
    two[1] and two[1].title == "2 talents every reference player takes",
    two[1] and two[1].title)
check("naming both", two[1] and tostring(two[1].detail):find("Mind Devourer", 1, true)
    and tostring(two[1].detail):find("Psychic Link", 1, true) and true, two[1] and two[1].detail)
local one = buildFindings({ { name = "Mind Devourer", count = 26 } })
check("one stays a finding of its own",
    #one == 1 and one[1].title == "Mind Devourer", one[1] and one[1].title)

-- With a healthy sample the cap must NOT fire: over-capping would make
-- the addon useless on exactly the data it is best on.
local rich = findingsWith(20) or {}
local wronglyCapped = false
for _, p in ipairs(rich) do
    if p.capped then wronglyCapped = true end
end
check("a 20-sample finding is not capped", not wronglyCapped)

if fails > 0 then
    print(("harness_confidence: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_confidence: all passed")
