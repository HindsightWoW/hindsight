-- harness_dec28.lua
--
-- The owner's Monday fixes (Dec 28), Sunday's pulls on Ula'tek, then a
-- morning of keys:
--   1. Coach Summary Deep dive: the session line under the chart describes
--      the chart's session ("27 pulls · 62% in combat · 1:59 between pulls"
--      under Sunday's 27 pulls), not the latest pulls of any kind (it read
--      "4 pulls · 44% in combat · 4:15 between pulls", the morning's keys)

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end
local realTime = time
local function at(now) time = function(t) if t then return realTime(t) end return now end end
local function clock(y, m, d, h, mi) return os.time({ year = y, month = m, day = d, hour = h, min = mi or 0 }) end
local function draw(view, tab)
    HindsightCharDB.view = view
    local q = print; print = quiet; local t = P.draw(tab); print = q
    return tostring(t or "")
end

local SUN = clock(2026, 12, 27, 21, 0)
local MON = clock(2026, 12, 28, 7, 50)

-- ============================================================
print("1. Deep dive's session line is the chart's session")
do
    demo("healer")
    local MM = NS.MM
    local realSP = NS.SelectedPull
    local lp = realSP and realSP()
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.encounterID, c.difficultyID = 3492, 16
        return c
    end
    -- Sunday: 5 pulls of 5:00, 1:40 apart (ts is when each was saved, its end)
    local savedCL = HindsightCharDB.castLog
    HindsightCharDB.castLog = { ["3492-16"] = {} }
    for i = 1, 5 do
        local st = SUN + (i - 1) * 400
        table.insert(HindsightCharDB.castLog["3492-16"], { ts = st + 300, dur = 300, alive = 300, out = "w" })
    end
    -- the session log: Sunday's 5, then Monday morning's 4 dungeon pulls, the latest
    local hist = MM.Hist()
    local savedLog = hist.sessionLog
    local log = {}
    hist.sessionLog = log
    for i = 1, 5 do
        local st = SUN + (i - 1) * 400
        log[#log + 1] = { ts = st, endTs = st + 300, dur = 300, name = "Ula'tek", success = false, myDeaths = 1 }
    end
    for i = 1, 4 do
        local st = MON + (i - 1) * 600
        log[#log + 1] = { ts = st, endTs = st + 130, dur = 130, name = "a dungeon boss", success = true, myDeaths = 0 }
    end
    at(clock(2026, 12, 28, 11, 18))
    local txt = draw("deep", "OVERVIEW")
    local line = txt:match("\n(%d+ pulls?  [^\n]*)\n")
    check("the line counts the chart's 5 Sunday pulls: '5 pulls · 79% in combat · 1:40 between pulls'",
        line == "5 pulls  \194\183  79% in combat  \194\183  1:40 between pulls", line)
    check("not the morning's 4 dungeon pulls", not txt:find("4 pulls  \194\183", 1, true), line)
    -- the session log's own latest session is still the morning's
    local pace = MM.SessionPace()
    check("SessionPace() with no list: the session log's latest session (4 pulls)", pace and pace.pulls == 4,
        pace and pace.pulls)
    local given = MM.SessionPace({ { ts = 0, endTs = 100, dur = 100 }, { ts = 160, endTs = 260, dur = 100 } })
    check("SessionPace(list): that list (2 pulls, 1:00 apart, 77% in combat)", given and given.pulls == 2
        and math.floor(given.avgDown + 0.5) == 60 and math.floor(given.combatPct + 0.5) == 77,
        given and (given.pulls .. " " .. given.avgDown .. " " .. given.combatPct))
    hist.sessionLog = savedLog
    HindsightCharDB.castLog = savedCL
    NS.SelectedPull = realSP
    time = realTime
    demo("off")
end

P.done("harness_dec28")
