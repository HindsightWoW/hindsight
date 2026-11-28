-- harness_verdictmerge.lua
--
-- Merging recurring death causes keeps the STRONGEST verdict.
--
-- The merge carried a comment saying it kept the strongest verdict
-- across a group, and only ever promoted "AVOIDABLE". Everything else
-- was dropped, so a cause whose first occurrence had no verdict and
-- whose later ones were TELEGRAPHED - TOOLS READY merged to nil.
--
-- SURVIVAL renders a muted dot where there is no verdict, which is
-- right - but a live screen showed three recurring causes and three
-- pairs of dots in KIND and DEFENSIVE. Two columns that never work
-- read as broken, not as "nothing to say".
--
-- Driven through the real merge, because a copy of a ranking rule here
-- would agree with itself and prove nothing.

local M = dofile("wowstub.lua")
-- NS.MM, not NS. MM_Analysis exports onto the MM sub-table, which is
-- how Core reaches it (NS.MM.BuildEncounterSummary). Reading it off NS
-- gave nil and the harness said so rather than quietly passing.
local NS = M.mustLoad({ "MM_Analysis.lua" }).MM

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-44s got %-28s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

-- NS.StrongestVerdict, the extracted decision. A first version of this
-- file guessed at NS.MergeCauses, which does not exist - the merge is
-- buried inside BuildEncounterSummary, which needs a whole pull
-- history to reach. The harness reported NO ENTRY POINT rather than
-- passing on nothing, which is the only reason the guess was caught.
local function mergedVerdict(verdicts)
    local v = nil
    for _, x in ipairs(verdicts) do
        v = NS.StrongestVerdict(v, x ~= "" and x or nil)
    end
    return v or "nil"
end

print("the strongest verdict survives, in either order")
-- THE BUG. Nothing then telegraphed used to merge to nil, because only
-- AVOIDABLE was promoted.
check("nothing then telegraphed",
    mergedVerdict({ "", "TELEGRAPHED - TOOLS READY" }),
    "TELEGRAPHED - TOOLS READY")
check("telegraphed then nothing",
    mergedVerdict({ "TELEGRAPHED - TOOLS READY", "" }),
    "TELEGRAPHED - TOOLS READY")

print("avoidable outranks everything")
-- A cause once judged avoidable must not be softened by a later pull
-- where the tools happened to be down.
check("telegraphed then avoidable",
    mergedVerdict({ "TELEGRAPHED - TOOLS READY", "AVOIDABLE" }), "AVOIDABLE")
check("avoidable then unavoidable",
    mergedVerdict({ "AVOIDABLE", "UNAVOIDABLE" }), "AVOIDABLE")

print("unavoidable still beats nothing")
check("nothing then unavoidable",
    mergedVerdict({ "", "UNAVOIDABLE" }), "UNAVOIDABLE")

print("and no verdict at all stays no verdict")
-- Unknown stays unknown: the dot is correct when nothing was judged.
check("nothing at all", mergedVerdict({ "", "" }), "nil")

print("the verdict is a chip, not two reserved columns")
-- KIND and DEFENSIVE were their own columns and were empty on every
-- screenshot this addon has produced. A verdict needs the death to be
-- user-marked, on the curated avoidable list, or telegraphed AND fatal
-- twice AND with tools up half the time - so most real causes have
-- none, and 34% of the widest table on the tab held two dots per row.
--
-- A column reserves space for the best case on every row. A chip costs
-- nothing on the rows with nothing to say, which is most of them.
do
    local raw = io.open("Hindsight/UI_Survival.lua"):read("*a")
    local lines = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        lines[#lines + 1] = cut and line:sub(1, cut - 1) or line
    end
    local code = table.concat(lines, "\n")

    check("the table is three columns", code:find("RD_F = { 0.52, 0.10, 0.38 }",
        1, true) ~= nil, true)
    check("the dead headers are gone",
        code:find('T.hex(T.muted, "DEFENSIVE")', 1, true), nil)
    -- Not dropped - carried with the cause when there IS one.
    -- UPDATED 1.10.4 (judge 14.8): the notes are joined with " · ",
    -- never with a run of spaces.
    check("the verdict still renders", code:find('table.concat(notes, " \\194\\183 ")', 1, true)
        ~= nil, true)
    -- STILL TWO FACTS. What the fight did and what you had, kept apart
    -- so they do not merge into "you should have pressed something",
    -- which neither establishes alone.
    -- BOTH APPENDS, not just both names. A first version checked that
    -- "fromTxt" and "defTxt" appeared anywhere, and they still do in
    -- the assignment block above - so deleting the defensive chip
    -- entirely left the check passing.
    check("and stays two separate chips",
        code:find('notes[#notes + 1] = fromTxt', 1, true) ~= nil
        and code:find('notes[#notes + 1] = defTxt', 1, true) ~= nil,
        true)
end

print(failed == 0 and "harness_verdictmerge: all passed"
    or ("harness_verdictmerge: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
