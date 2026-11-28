-- harness_pullmerge.lua
--
-- Your own pulls are one night, not one difficulty.
--
-- Pulls are stored keyed "<encounter>-<difficulty>". SelectedDeathKey
-- used to return exactly one of those buckets - the difficulty you were
-- standing in, else the most recently touched - so a screen showing
-- RECENT PULLS said NORMAL underneath a mythic reference, and the
-- SURVIVAL card counted four pulls while PULL BY PULL listed six
-- directly beneath it. Each panel was right about its own bucket and
-- none was right about the night.
--
-- Difficulty belongs to the REFERENCE: the generator fetches the
-- hardest difficulty with enough data and steps down only when it does
-- not, so what a player is measured against does not depend on which
-- difficulty they pulled. Splitting their own attempts by it divides
-- the one thing that is theirs and enables no comparison.
--
-- Merged at read time, so nothing on disk changes.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-50s got %-10s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

-- Only the two files this exercises. Loading the whole .toc drags in
-- the UI, which needs the render harness's scaffolding to survive its
-- own load - a dependency this test has no reason to take on.
local NS = M.mustLoad({ "Core.lua", "MM_Analysis.lua" })

-- Two difficulty buckets for one encounter, deliberately out of order
-- between the buckets so the sort has something to do. Normal holds the
-- older attempts, Mythic the newer ones.
local history = {
    encounters = {
        ["3497-14"] = { name = "The Lost Explorers", pulls = {
            { ts = 100, date = "2026-08-23", success = false, deaths = {} },
            { ts = 300, date = "2026-08-23", success = true,  deaths = {} },
        } },
        ["3497-16"] = { name = "The Lost Explorers", pulls = {
            { ts = 200, date = "2026-08-26", success = true,  deaths = {} },
            { ts = 400, date = "2026-08-27", success = true,  deaths = {} },
        } },
        -- A different boss, to prove the prefix match does not sweep in
        -- an encounter whose id merely starts with the same digits.
        ["34970-16"] = { name = "Somebody Else", pulls = {
            { ts = 500, date = "2026-08-28", success = true, deaths = {} },
        } },
    },
}
NS.MM = NS.MM or {}
NS.MM.Hist = function() return history end
NS.SelectedEncounter = function()
    return { id = 3497, name = "The Lost Explorers", kind = "raid" }
end

-- UPDATED 1.10.3 (judge section 13, D3): the ruling overrules this file's
-- premise for COUNTING. Survival and the Overview count only the selected
-- pull's difficulty and name it; every difficulty is merged only when
-- that difficulty is unknown (a pull saved before 10-25), and the screen
-- then says "all difficulties". The checks below that expect four pulls
-- now run with a selected pull of unknown difficulty; the D3 section
-- after them pins Mythic.
local pinned = {}            -- the selected pull; no difficultyID = unknown
NS.SelectedPull = function() return pinned end

print("a selected pull of unknown difficulty: every difficulty's pulls are one history")
local key, enc = NS.SelectedDeathKey()
check("and it says so (allDifficulties)", enc and enc.allDifficulties, true)
check("no 'Also' line when everything is counted", NS.ScopeAlsoLine and NS.ScopeAlsoLine(enc), nil)
check("the key carries no difficulty", key, "3497")
check("all four pulls are present", enc and #enc.pulls or 0, 4)
check("the encounter keeps its name", enc and enc.name,
    "The Lost Explorers")

print("a longer id starting with the same digits is not swept in")
-- "3497" is a prefix of "34970". Matching on the id alone would pull
-- another boss's night into this one.
local sawOther = false
for _, p in ipairs((enc or {}).pulls or {}) do
    if p.ts == 500 then sawOther = true end
end
check("the other encounter stayed out", sawOther, false)

print("the merged pulls are in time order")
-- BuildEncounterSummary reads pulls[#pulls] as the most recent. Two
-- buckets concatenated arrive in table-iteration order, which is not an
-- order at all, so the "last pull" could come from either.
local ordered = true
for i = 2, #((enc or {}).pulls or {}) do
    if (enc.pulls[i].ts or 0) < (enc.pulls[i - 1].ts or 0) then
        ordered = false
    end
end
check("oldest first", ordered, true)
check("the last pull is the newest", enc and enc.pulls[#enc.pulls].ts, 400)

print("the summary accepts the merged history")
-- The merge is stored under no single key, so a summary that only
-- looked keys up would return nil and empty the panels that used to
-- disagree, instead of making them agree.
-- It hangs off the MM namespace, which is where Core reaches for it.
local Build = NS.MM and NS.MM.BuildEncounterSummary
if Build then
    local s = Build(enc)
    check("a summary is built at all", s ~= nil, true)
    check("it counts every pull", s and s.pulls, 4)
    check("and every kill across difficulties", s and s.kills, 3)
else
    check("BuildEncounterSummary is loaded", false, true)
end

print("D3: a Mythic pull selected counts only Mythic, and names the rest")
do
    pinned = { difficultyID = 16 }
    local _, m = NS.SelectedDeathKey()
    check("two Mythic pulls", m and #m.pulls or 0, 2)
    check("the Normal ones are not among them", m and m.pulls[1].ts == 200 and m.pulls[2].ts == 400, true)
    check("named Mythic", m and m.difficultyName, "Mythic")
    check("'5 Mythic pulls' wording", NS.ScopedPulls and NS.ScopedPulls(5, m), "5 Mythic pulls")
    check("the other difficulty, word for word", NS.ScopeAlsoLine and NS.ScopeAlsoLine(m),
        "Also 2 pulls on Normal, not counted here.")
    local s2 = NS.MM.BuildEncounterSummary(m)
    check("the summary counts 2 pulls, 2 kills", s2 and (s2.pulls .. "/" .. s2.kills), "2/2")
    history.encounters["3497-15"] = { name = "The Lost Explorers", pulls = {
        { ts = 150, date = "2026-08-24", success = true, deaths = {} } } }
    local _, m3 = NS.SelectedDeathKey()
    check("one clause per difficulty, joined with '; '", NS.ScopeAlsoLine(m3),
        "Also 1 pull on Heroic; 2 pulls on Normal, not counted here.")
    history.encounters["3497-15"] = nil
    pinned = nil             -- no stored pull: the newest recorded pull's difficulty
    local _, m4 = NS.SelectedDeathKey()
    check("no stored pull: the newest pull's difficulty (Mythic)", m4 and (#m4.pulls .. " " .. tostring(m4.difficultyName)), "2 Mythic")
    pinned = {}
end

print("an encounter with no pulls still reports nothing")
NS.SelectedEncounter = function()
    return { id = 9999, name = "Never Pulled", kind = "raid" }
end
local k2, e2 = NS.SelectedDeathKey()
check("no key", k2, nil)
check("no history", e2, nil)

print("the key it returns is a LABEL, not a lookup")
-- THE REGRESSION THIS FILE DID NOT CATCH.
--
-- When history began being merged across difficulty buckets, the first
-- return stopped naming a stored bucket - by design, since the merge is
-- stored under no single key. Five consumers were still doing
-- `encounters[key]` with it: Survival, RECENT PULLS, the progress
-- strip, WhatChanged and the retired-cause summary. All five silently
-- went blank, and a blank tab reads as a broken addon.
--
-- The earlier tests here proved the MERGE was right and said nothing
-- about what callers do with it. So this asserts the property the
-- callers actually depend on.
-- Reset the selection: the previous case deliberately points at an
-- encounter with no pulls, and leaving it there makes everything below
-- read as a merge failure rather than an empty selection.
NS.SelectedEncounter = function()
    return { id = 3497, name = "The Lost Explorers", kind = "raid" }
end
local key, enc = NS.SelectedDeathKey()
check("the key names no stored bucket",
    (history.encounters or {})[key], nil)
check("but the history comes back whole", enc and #enc.pulls or 0, 4)
check("and it carries the key for labelling", enc and enc.key, key)

print("the summary builders take the table")
-- Both accept a table now. Passing the bare key returns nil, which is
-- what a blank tab looks like from the inside.
if NS.MM and NS.MM.BuildEncounterSummary then
    check("a table builds a summary",
        NS.MM.BuildEncounterSummary(enc) ~= nil, true)
    check("the bare key does not",
        NS.MM.BuildEncounterSummary(key), nil)
end
if NS.MM and NS.MM.WhatChanged then
    check("WhatChanged accepts a table",
        pcall(NS.MM.WhatChanged, enc), true)
end

print(failed == 0 and "harness_pullmerge: all passed"
    or ("harness_pullmerge: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
