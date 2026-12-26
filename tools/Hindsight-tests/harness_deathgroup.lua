-- harness_deathgroup.lua
--
-- Locks the death-grouping behaviour against the two errors a live
-- raid night produced on 0.9.11's RECURRING DEATH PATTERNS panel:
--
--   OVERSTATED: a 25s time window holding a Caustic Globule death and
--   a death to something else rendered as "Caustic Globule 2x".
--
--   UNDERSTATED: Stone Breaker killed the player on two pulls, at 1:53
--   and 3:51. Too far apart to cluster by time, so it rendered as
--   "1x" - directly above a pull-by-pull list showing both deaths.
--
-- Grouping by cause makes n true by construction. Time survives as the
-- descriptor: a cause that kills at one point still reports "around
-- X", which is the phase signal time clustering existed to surface.

local TIME_CLUSTER_WINDOW = 25

-- Mirrors GroupByCause in MM_Analysis.lua.
local function GroupByCause(deaths)
    local byKey, order = {}, {}
    for _, d in ipairs(deaths) do
        local key = d.causeID and ("id:" .. tostring(d.causeID))
            or ("nm:" .. tostring(d.spellName or d.cause or "?"))
        local g = byKey[key]
        if not g then
            g = { n = 0, members = {} }
            byKey[key] = g
            order[#order + 1] = g
        end
        g.n = g.n + 1
        g.members[#g.members + 1] = d
    end
    for _, g in ipairs(order) do
        table.sort(g.members, function(a, b) return (a.t or 0) < (b.t or 0) end)
        local lo, hi = g.members[1].t or 0, g.members[#g.members].t or 0
        g.first = lo
        g.spread = (#g.members > 1) and ((hi - lo) > TIME_CLUSTER_WINDOW)
    end
    table.sort(order, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return (a.first or 0) < (b.first or 0)
    end)
    return order
end

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %s %-52s got %s want %s",
        ok and "ok  " or "FAIL", label, tostring(got), tostring(want)))
end

-- The actual night: 7 pulls, 7 deaths, from the pull-by-pull list.
local night = {
    { t = 31,  causeID = 101, spellName = "Toxic Fumes" },     -- pull 1
    { t = 97,  causeID = 102, spellName = "Caustic Globule" }, -- pull 2
    { t = 231, causeID = 103, spellName = "Stone Breaker" },   -- pull 3
    { t = 442, causeID = 104, spellName = "Ravenous Feast" },  -- pull 4
    { t = 463, causeID = 105, spellName = "Corrosive Spit" },  -- pull 5
    { t = 113, causeID = 103, spellName = "Stone Breaker" },   -- pull 6
    { t = 365, causeID = 102, spellName = "Caustic Globule" }, -- pull 7
}

print("death grouping - the observed raid night")
local g = GroupByCause(night)

local byName = {}
for _, grp in ipairs(g) do byName[grp.members[1].spellName] = grp end

-- UNDERSTATEMENT: Stone Breaker killed twice and must now say so.
check("Stone Breaker counted", byName["Stone Breaker"].n, 2)
check("Stone Breaker reads as spread (113s vs 231s)",
    byName["Stone Breaker"].spread, true)

-- Caustic Globule also killed twice, at 97s and 365s - far apart, so it
-- reports WHERE rather than a single misleading "around".
check("Caustic Globule counted", byName["Caustic Globule"].n, 2)
check("Caustic Globule reads as spread", byName["Caustic Globule"].spread, true)

-- Single causes stay single. No cause may claim a death it did not take.
check("Toxic Fumes counted", byName["Toxic Fumes"].n, 1)
check("Ravenous Feast counted", byName["Ravenous Feast"].n, 1)
check("Corrosive Spit counted", byName["Corrosive Spit"].n, 1)

-- Total is conserved: every death lands in exactly one group.
local total = 0
for _, grp in ipairs(g) do total = total + grp.n end
check("every death accounted for exactly once", total, #night)
check("distinct causes", #g, 5)

-- The recurring tile counts causes with n >= 2. On this night that is
-- Caustic Globule and Stone Breaker; 0.9.11 reported 1.
local recurring = 0
for _, grp in ipairs(g) do if grp.n >= 2 then recurring = recurring + 1 end end
check("recurring causes (0.9.11 said 1)", recurring, 2)

print("phase behaviour - one cause killing repeatedly at one point")
local phase = {
    { t = 93, causeID = 200, spellName = "Shadow Crash" },
    { t = 99, causeID = 200, spellName = "Shadow Crash" },
    { t = 105, causeID = 200, spellName = "Shadow Crash" },
}
local pg = GroupByCause(phase)
check("one group", #pg, 1)
check("counted", pg[1].n, 3)
-- Not spread: still renders "around 1:39", which is the phase reading.
check("tight window keeps the around-X reading", pg[1].spread, false)

print("mixed window no longer inflates a single cause")
-- The overstatement case: two deaths 6s apart, different abilities.
-- Time clustering made this one row reading "2x" under one name.
local mixed = {
    { t = 90, causeID = 301, spellName = "Caustic Globule" },
    { t = 96, causeID = 302, spellName = "Toxic Fumes" },
}
local mg = GroupByCause(mixed)
check("splits into two causes", #mg, 2)
check("neither claims more than one death", mg[1].n, 1)

-- Deaths the log could not attribute group together rather than each
-- inventing its own row.
print("unattributed deaths")
local unknown = {
    { t = 10 }, { t = 400 },
    { t = 50, causeID = 400, spellName = "Real Ability" },
}
local ug = GroupByCause(unknown)
check("unknowns share one group", #ug, 2)

-- ---- drawn: the Survival tab (judge 2026-11-20, 14.8 and 14.12) ------
-- The checks above mirror GroupByCause. These draw the tab, through the
-- widget stub, on the tank demo with its summary edited.
local P = dofile("b_prelude.lua")
-- Release 1, task 8: this harness pins the 1.10.4 Stay Alive tab, which
-- Deep dive draws unchanged; Stay Alive in Focus is harness_stayalive's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S, NS, T, plain = P.S, P.NS, P.T, P.plain
if NS.Frame then NS.Frame:Show() end
local realFO = T.FoldOpen
T.FoldOpen = function() return true end
local quiet = function() end
local function drawWith(edit)
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local realB = MM.BuildEncounterSummary
    MM.BuildEncounterSummary = function(...)
        local s = realB(...)
        if type(s) == "table" then edit(s) end
        return s
    end
    local txt = P.draw("SURVIVAL")
    MM.BuildEncounterSummary = realB
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
    return txt
end
local function causeRow(txt)
    for l in txt:gmatch("[^\n]+") do
        if l:find("telegraphed", 1, true) and l:find("defensive was ready", 1, true) then return l end
    end
    for l in txt:gmatch("[^\n]+") do
        if l:find("defensive was ready", 1, true) then return l end
    end
end
local function telegraphed(a, c)
    return function(s)
        local cl = s.clusters and s.clusters[1]
        if cl then
            cl.n = math.max(2, cl.n or 0)
            cl.verdict, cl.availN, cl.checkedN = "TELEGRAPHED - TOOLS READY", a, c
        end
    end
end

-- UPDATED the Deep dive cleanup (owner, Dec 26): "What killed you most
-- often" left Deep dive, replaced by "What killed you before the pull was
-- lost?": one row a counted death, with its own Telegraphed and "Could you
-- have lived?" cells, so the cause row's two notes are per death now. Same
-- intent: the ready count the answer gives is the rows' own.
print("14.8: the counted deaths' cells, and the answer counts them")
local txt = drawWith(function() end)
local dd = NS.UI.ddDrawn or {}
local rows = dd.counted or {}
local s1 = (dd.sections or {})[1] or {}
P.check("section 1 is the counted deaths (fixture: 2)", s1.question == NS.UI.DD_Q.killed and #rows == 2, #rows)
local ready = 0
for _, r in ipairs(rows) do
    if (r.lived or ""):find("was ready, not pressed", 1, true) then ready = ready + 1 end
end
P.check("one cause, said once: '2 deaths, both to Ruinous Collapse.'",
    (s1.answer or ""):find("^2 deaths, both to Ruinous Collapse%.") ~= nil, s1.answer)
P.check("ready at both: 'Each time a defensive was ready and you didn't press it.'",
    ready == 2 and (s1.answer or ""):find(" Each time a defensive was ready and you didn't press it.", 1, true) ~= nil,
    ready .. ": " .. tostring(s1.answer))
local okTg = true
for _, r in ipairs(rows) do
    if r.telegraphed ~= "Yes" and r.telegraphed ~= "No" and r.telegraphed ~= "" then okTg = false end
end
P.check("each row's Telegraphed reads Yes, No, or nothing when the cause isn't known", okTg)
P.check("no run of spaces between the notes", not txt:find("telegraphed   ", 1, true))
P.check("no 'of those deaths'", not txt:find("of those deaths", 1, true))

-- 14.12c: the tile counts every cause that killed you twice or more,
-- not the three the list keeps. Screenshot 03 read "3 RECURRING
-- PATTERNS" beside a Pull by pull with more causes than that recurring.
print("14.12c: the recurring-causes tile counts every cause, not the three listed")
local function drawHist(causes)
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local sel = NS.SelectedEncounter()
    local id = tostring(sel and sel.id)
    local M = { name = sel.name, pulls = {} }
    local ts = 1000
    for ci, k in ipairs(causes) do
        for _ = 1, k do
            ts = ts + 100
            M.pulls[#M.pulls + 1] = { ts = ts, date = "2026-11-18 21:00", duration = 300, dur = 300,
                success = false, groupDeaths = {},
                deaths = { { t = 30 + ci, causeID = 900 + ci, spellName = "Cause " .. ci,
                             cause = "Cause " .. ci .. " (Boss)" } } }
        end
    end
    local hist = { encounters = { [id .. "-16"] = M }, runs = {}, sessionLog = {} }
    local realH, realSP = MM.Hist, NS.SelectedPull
    local lp = realSP and realSP()
    MM.Hist = function() return hist end
    NS.SelectedPull = function()
        local c = {}
        for k2, v in pairs(lp or {}) do c[k2] = v end
        c.difficultyID = 16
        return c
    end
    local txt = "\n" .. P.draw("SURVIVAL") .. "\n"
    local sm = MM.BuildEncounterSummary(M)
    MM.Hist, NS.SelectedPull = realH, realSP
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
    -- UPDATED Dec 23 (owner): the tiles are one sentence, "N deaths in
    -- P pulls. R causes killed you twice or more."; the count is read
    -- from it
    -- UPDATED the Deep dive cleanup (owner, Dec 26): THIS ENCOUNTER and
    -- its recurring-causes count left Deep dive; the top line counts every
    -- death and pull instead. Same intent: the page counts all of them,
    -- not the rows it lists.
    local topN, topP = txt:match("\n(%d+) deaths? in (%d+) [^\n]-pulls?[^\n]*\n")
    return txt, tonumber(topN), tonumber(topP), sm
end
local t5, d5, p5, s5 = drawHist({ 2, 2, 2, 2, 2, 1 })
P.check("the summary counts 5 recurring causes before the cap", s5 and s5.recurringCauses == 5, s5 and s5.recurringCauses)
P.check("the top line counts all 11 deaths in 11 pulls", d5 == 11 and p5 == 11, tostring(d5) .. " / " .. tostring(p5))
P.check("no 'RECURRING PATTERNS' on the tab", not t5:find("RECURRING PATTERN", 1, true))
local t4, d4 = drawHist({ 2, 2, 2, 2 })
P.check("four recurring: 8 deaths", d4 == 8, d4)
local t1, d1, p1 = drawHist({ 2, 1 })
P.check("one recurring: 3 deaths in 3 pulls", d1 == 3 and p1 == 3, tostring(d1) .. " / " .. tostring(p1))
P.check("and no 'more' line", not t1:find("more cause", 1, true))

failed = failed + P.failed
T.FoldOpen = realFO
print(failed == 0 and "harness_deathgroup: all passed"
    or ("harness_deathgroup: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
