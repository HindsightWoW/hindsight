-- harness_dec25.lua
--
-- The owner's in-game screenshots, Dec 25:
--   1. "tonight" is true: a raid night is one session, the pulls with less
--      than 3 hours between them (NS.SESSION_GAP, one rule everywhere).
--      Only the current session is tonight; an earlier one is named by its
--      day ("Monday: 21 pulls ...", "22 deaths in 21 Mythic pulls on
--      Monday"), or its date when it was over a week ago
--   2. before a new session's first pull, talents' context line: "Before
--      your first pull today", or in the evening "Before tonight's first
--      pull" (harness_nextpull checks both on the card)
--   3. Stay Alive's hit rows are a chart: their labels don't count toward
--      the word limit, so the follow-up stays when the screen is under it
-- Section 4 runs on the owner's Dec 21 saved file when HINDSIGHT_SV_DEC21
-- names it (docs/coach/sv/Hindsight-2026-12-21.lua); elsewhere it says it
-- did not run.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end
local realTime = time
local function at(now) time = function(t) if t then return realTime(t) end return now end end
local function clock(y, m, d, h, mi) return os.time({ year = y, month = m, day = d, hour = h, min = mi or 0 }) end

-- ============================================================
print("1. one session: less than 3 hours between pulls")
do
    local MON = clock(2026, 12, 21, 21, 30)
    local list = {}
    -- an afternoon session, then Monday night's: 3 h 30 between them
    for i = 1, 3 do list[#list + 1] = { ts = MON - 4 * 3600 + (i - 1) * 300 } end
    for i = 1, 5 do list[#list + 1] = { ts = MON + (i - 1) * 300 } end
    local tsOf = function(x) return x.ts end
    check("a 3 h 30 gap starts a new session", NS.SessionFirst(list, tsOf) == 4, NS.SessionFirst(list, tsOf))
    local close = { { ts = MON }, { ts = MON + 3 * 3600 - 60 } }
    check("2 h 59 between pulls: one session", NS.SessionFirst(close, tsOf) == 1, NS.SessionFirst(close, tsOf))
    local apart = { { ts = MON }, { ts = MON + 3 * 3600 } }
    check("3 hours between pulls: two", NS.SessionFirst(apart, tsOf) == 2, NS.SessionFirst(apart, tsOf))
    check("the session is its own pulls", #NS.SessionOf(list, tsOf) == 5, #NS.SessionOf(list, tsOf))
    local last = MON + 4 * 300
    at(last + 3600)
    check("still going (an hour after the last pull): tonight", NS.SessionName(MON, last).word == "tonight")
    at(clock(2026, 12, 25, 13))
    local n = NS.SessionName(MON, last)
    check("on Friday, Monday's session is \"on Monday\"", n.word == "on Monday" and n.head == "Monday", n.word)
    at(clock(2026, 12, 22, 1, 30))
    check("past midnight, under 3 hours later: still tonight", NS.SessionName(MON, MON + 3 * 3600).word == "tonight")
    at(clock(2026, 12, 22, 12))
    check("the next day: the day it started", NS.SessionName(MON, MON + 3 * 3600).word == "on Monday",
        NS.SessionName(MON, MON + 3 * 3600).word)
    at(clock(2026, 12, 28, 21))
    n = NS.SessionName(MON, last)
    check("a week later: its date", n.word == "on Dec 21" and n.head == "Dec 21", n.word)
    at(clock(2026, 12, 21, 23, 59))
    n = NS.SessionName(clock(2026, 12, 21, 13), clock(2026, 12, 21, 14))
    check("earlier the same day, ended over 3 hours ago: \"earlier today\"", n.word == "earlier today", n.word)
    -- Deep dive's totals: the session's name, "on this boss" before the day
    at(clock(2026, 12, 25, 13))
    local rec = NS.RecentRec({ pulls = list, difficultyName = "Mythic" })
    check("the recent record is the last session", #rec.pulls == 5 and rec.scope == "tonight", #rec.pulls)
    check("said with its day", NS.ScopedPulls(5, rec) == "5 Mythic pulls on Monday", NS.ScopedPulls(5, rec))
    check("on this boss, then the day", NS.ScopedPulls(5, rec, true) == "5 Mythic pulls on this boss on Monday",
        NS.ScopedPulls(5, rec, true))
    at(last + 600)
    rec = NS.RecentRec({ pulls = list, difficultyName = "Mythic" })
    check("tonight's, as before", NS.ScopedPulls(5, rec, true) == "5 Mythic pulls tonight on this boss",
        NS.ScopedPulls(5, rec, true))
    time = realTime
end

-- ============================================================
print("2. the evening starts at 5 pm")
do
    at(clock(2026, 12, 25, 16, 59))
    check("4:59 pm: not the evening", NS.IsEvening() == false)
    at(clock(2026, 12, 25, 17))
    check("5 pm: the evening", NS.IsEvening() == true)
    at(clock(2026, 12, 25, 23, 30))
    check("11:30 pm: the evening", NS.IsEvening() == true)
    time = realTime
end

-- ============================================================
print("3. Stay Alive's hit rows are a chart")
do
    demo("healer")
    HindsightCharDB.view = "focus"
    print = quiet; P.draw("SURVIVAL"); print = P.realPrint
    local hits, charted = 0, 0
    for _, e in ipairs(UI.coachLayout or {}) do
        local k = tostring(e.key)
        if k:match("^last%.hit%d") or k:match("^last%.src%d") or k:match("^last%.amt%d") then
            hits = hits + 1
            if e.chart then charted = charted + 1 end
        end
    end
    check("hit rows drawn (fixture)", hits > 0, hits)
    check("every hit label is a chart label", charted == hits, charted .. " of " .. hits)
    demo("off")
end

-- ============================================================
print("4. the owner's Dec 21 file, on Friday Dec 25")
local SV = os.getenv("HINDSIGHT_SV_DEC21")
local fh = SV and SV ~= "" and io.open(SV)
if not fh then
    print("  skip  the owner's Dec 21 file is not on this machine: this section did not run (set HINDSIGHT_SV_DEC21)")
else
    fh:close()
    dofile(SV)
    HindsightDB = HindsightDB or {}
    HindsightDB.encounter = "3492"
    UnitClass = function() return "Evoker", "EVOKER", 13 end
    GetSpecialization = function() return 2 end
    GetSpecializationInfo = function() return 1468, "Preservation", "", 1, "HEALER", 4 end
    local saved = tonumber(HindsightCharDB.lastPull and HindsightCharDB.lastPull.savedAt)
    local C = dofile("summary_check.lua")
    local function text(view, tab)
        HindsightCharDB.view = view
        local q = print; print = quiet; local t = P.draw(tab); print = q
        return tostring(t or "")
    end
    local function entry(key)
        for _, e in ipairs(UI.coachLayout or {}) do
            if e.key == key and e.fs and e.fs.__shown then return P.plain(e.fs.__text or "") end
        end
    end
    -- Friday 1 pm: Monday's session is over
    at(clock(2026, 12, 25, 13))
    local all = {}
    for _, view in ipairs({ "focus", "deep" }) do
        for _, tab in ipairs({ "OVERVIEW", "SURVIVAL", "EXECUTION", "BUILD" }) do
            local t = text(view, tab)
            all[#all + 1] = t
            if view == "focus" and tab == "OVERVIEW" then
                for _, e in ipairs(UI.coachLayout or {}) do
                    local s = e.fs and e.fs.__shown and P.plain(e.fs.__text or "") or ""
                    if s ~= "" then all[#all + 1] = s end
                end
            end
        end
    end
    local joined = table.concat(all, "\n")
    check("no screen in either view says \"tonight\"", not joined:lower():find("tonight", 1, true),
        joined:lower():match("[^\n]*tonight[^\n]*"))
    text("focus", "OVERVIEW")
    -- UPDATED (screenshot fix 9, Dec 26): "best 4:36" read as the pull's
    -- length beside Deep dive's "longest 4:38"; it is how long you lived.
    -- The same numbers, the owner's wording
    check("Coach Summary's bars: \"Monday: 21 pulls, you lived up to 4:36, last pull 3:08.\"",
        entry("last.tonight") == "Monday: 21 pulls, you lived up to 4:36, last pull 3:08.", entry("last.tonight"))
    check("the talents card: \"Before your first pull today\"", entry("card.context") == "Before your first pull today",
        entry("card.context"))
    local bad, words = C.check(NS)
    check("Coach Summary: no problem, at most 120 words", #bad == 0 and words <= 120, table.concat(bad, "; ") .. " " .. words)
    local deep = text("deep", "SURVIVAL")
    check("Deep dive: \"22 deaths in 21 Mythic pulls on Monday\"",
        deep:find("22 deaths in 21 Mythic pulls on Monday.", 1, true) ~= nil, deep:match("[^\n]*deaths in[^\n]*"))
    deep = text("deep", "OVERVIEW")
    check("Deep dive's session block: \"SESSION · MONDAY\"", deep:find("SESSION  \194\183  MONDAY", 1, true) ~= nil,
        deep:match("[^\n]*SESSION[^\n]*"))
    -- Stay Alive: the follow-up stays, under the limit
    text("focus", "SURVIVAL")
    check("Stay Alive keeps its follow-up", entry("card.follow") == "You got past it on your last 2 pulls", entry("card.follow"))
    bad, words = C.check(NS, UI.content.stayAlive)
    check("Stay Alive: no problem, under 90 words", #bad == 0 and words < 90, table.concat(bad, "; ") .. " " .. words)
    check("and its count says so", (UI.coachWords or 0) < 90, UI.coachWords)
    -- a minute after Monday's last pull: tonight, as before
    if saved then
        at(saved + 60)
        text("focus", "OVERVIEW")
        check("during the session: \"Tonight: 21 pulls ...\"", (entry("last.tonight") or ""):find("^Tonight: 21 pulls") ~= nil,
            entry("last.tonight"))
    end
    time = realTime
end

P.done("harness_dec25")
