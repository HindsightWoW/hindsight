-- harness_buildfindings.lua
--
-- CONFIDENCE COMES FROM AGREEMENT, AND EVIDENCE READS THE WAY IT POINTS.
--
-- "Talents the reference does not take" set its confidence from how
-- many talents there were: 2 read MEDIUM and 4 read HIGH on identical
-- evidence (0 of 27, 0 of 43). Its evidence read "HIGH · 0 of 27 take
-- any" - high confidence in zero. Now:
--   confidence  from the players who skip them, on the same 80%
--               consensus rule as "talents every player takes"
--   evidence    "27 of 27 skip them"
--   title       "2 talents no reference player takes" / "few ... take"

local M = dofile("wowstub.lua")
local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        fails = fails + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua" })
NS.RotationDiff = function() return nil end

local function extras(counts)
    local out = {}
    for i, c in ipairs(counts) do
        out[i] = { name = "Talent " .. i, count = c, icon = 1, spellID = 1000 + i }
    end
    return out
end
local function finding(samples, counts)
    NS.BuildDiff = function()
        return { samples = samples, missing = {}, extra = extras(counts) }
    end
    for _, f in ipairs(NS.Priorities() or {}) do
        if f.area == "BUILD" and f.title and f.title:find("talents") then return f end
    end
end

print("the same evidence, the same confidence")
local two = finding(27, { 0, 0 })
local four = finding(27, { 0, 0, 0, 0 })
check("two talents found", two ~= nil)
check("four talents found", four ~= nil)
check("2 talents that 27 of 27 skip: high", two and two.conf == "high", two and two.conf)
check("4 talents that 27 of 27 skip: high too", four and four.conf == "high",
    four and four.conf)

print("evidence reads the way it points")
check("it counts the players who skip them", two and two.agree == 27, two and two.agree)
check("in words that say so", two and two.agreeWord == "skip them",
    two and two.agreeWord)
check("none take them: 'no reference player takes'",
    two and two.title == "2 talents no reference player takes", two and two.title)
local some = finding(27, { 5, 1 })
check("some take one: 'few reference players take'",
    some and some.title == "2 talents few reference players take", some and some.title)
check("and the skip count is the lower bound", some and some.agree == 22,
    some and some.agree)

print("the Overview cards count the findings, not the differences")
-- A4 (2026-09-28): the Build card read "6 differences" above two build
-- findings; the Execution card counted rows by its own "1/min short"
-- rule and missed per-fight findings. The Overview chooses from the
-- tabs' findings and never re-counts: "N to review" is the N rows below.
do
    NS.BuildDiff = function()
        return { samples = 27, extra = extras({ 0, 0, 0, 0, 14 }),  -- 4 strong + a split
                 missing = { { name = "Breath of Fire", count = 27, icon = 1, spellID = 2001 },
                             { name = "Purifying Brew", count = 27, icon = 1, spellID = 2002 },
                             { name = "Some split", count = 13, icon = 1, spellID = 2003 } } }
    end
    NS.RotationDiff = function()
        return { samples = 20, castSamples = 20, scores = {},
            rates = {
                { id = 100, name = "Blackout Kick", mine = 6.3, theirs = 11.4, delta = -5.1,
                  p10 = 9.3, p90 = 12.7, band = "below", kind = "deviation" },
                { id = 101, name = "Invoke Niuzao", mine = 0.2, theirs = 0.6, delta = -0.4,
                  perFight = true, band = "below", kind = "deviation",
                  mineUses = 1, theirUses = 4.2, loUses = 3.5, hiUses = 5.0 },
            },
            ratesAll = {} }
    end
    local counts = {}
    for _, f in ipairs(NS.Priorities() or {}) do
        counts[f.area] = (counts[f.area] or 0) + 1
    end
    local a = NS.Areas() or {}
    -- UPDATED 1.10.3 (ruling 009, B5): "N to review" and its amber are
    -- retired. Build's line counts what its tab counts (the missed
    -- talents, by the lead's rule); Execution's line is A's summary, so
    -- per-fight rows are in its counts there; no area carries a status
    -- colour; Build's line names the talents.
    local d0 = NS.BuildDiff() or {}
    -- UPDATED 1.10.4 (judge 14.11): Overview's Build line is the Build
    -- lead without its full stop; with 2 or more missed it is B1.
    local nMiss = #(d0.missing or {})
    check("the Build card counts its findings",
        -- UPDATED 10d (owner's screenshots): B1 in plain words
        a.build and (nMiss < 2 or a.build.line == string.format(
            "You're missing %d talents that at least 8 in 10 top players take",
            nMiss)), a.build and a.build.line)
    local okE, ex0 = pcall(NS.ExecutionSummary)   -- this file loads no Rotation.lua
    ex0 = (okE and type(ex0) == "table") and ex0 or {}
    -- (this file loads no Rotation.lua: then no summary, and no line)
    check("the Execution card counts its findings, per-fight ones included",
        (not okE and a.execution == nil) or a.execution and (ex0.state ~= "compared" or a.execution.line:find(string.format("^%d below", ex0.below or -1)) ~= nil),
        a.execution and a.execution.line)
    check("worth a look is amber, whatever the count",
        a.build and a.build.kind == "info" and (a.execution == nil or a.execution.kind == "info"))
    check("the card quotes its top finding", a.build and d0.missing and d0.missing[1]
        and (a.build.sub or ""):find(d0.missing[1].name, 1, true) ~= nil, a.build and a.build.sub)

    NS.BuildDiff = function() return { samples = 27, extra = {}, missing = {} } end
    NS.RotationDiff = function()
        return { samples = 20, castSamples = 20, scores = {}, rates = {}, ratesAll = {} }
    end
    a = NS.Areas() or {}
    -- UPDATED 1.10.3 (ruling 009, B5; R2 ruling 12.2(c) wording): nothing to act on reads the tab's
    -- own words (B5 template, A's summary), never "in line", never green.
    check("nothing to act on reads 'in line', in green",
        a.build and a.build.line == "No talent you don't take that 8 in 10 of the 27 top players take,"
        .. " and none you take that fewer than half of them take"
        and a.build.kind ~= "good" and (a.execution == nil or (not a.execution.line:find("in line", 1, true)
        and a.execution.kind ~= "good")),
        tostring(a.build and a.build.line) .. " / " .. tostring(a.execution and a.execution.line))
end

print(fails == 0 and "harness_buildfindings: all passed"
    or ("harness_buildfindings: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
