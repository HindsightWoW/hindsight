-- harness_progress.lua
--
-- Task 13 (PLAN-2.0), your own progress: time alive over the last five
-- pulls on one boss and difficulty against the five before, from the
-- castLog summaries. Only with ten pulls or more, only when it changed by
-- 15 s or more; worse said plainly, never blamed; across nights, the
-- earlier session named ("since Monday", Core's NS.SessionName). The line
-- goes under Coach Summary's pull bars. It needs no top-player data.
--   1. the rule: better, worse, no real change, too few pulls
--   2. across nights
--   3. drawn under the bars, and counted in the screen's words
--   4. the owner's Dec 21 file, when HINDSIGHT_SV_DEC21 names it

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local realTime = time
local function at(now) time = function(t) if t then return realTime(t) end return now end end
local function clock(y, m, d, h, mi) return os.time({ year = y, month = m, day = d, hour = h, min = mi or 0 }) end

-- a log: one summary a pull, `alive` seconds each, five minutes apart
local function log(alive, t0)
    local out = {}
    for i, a in ipairs(alive) do out[i] = { ts = (t0 or 1797900000) + i * 300, dur = a + 5, alive = a, out = "w" } end
    return out
end
local function said(pg) return pg and NS.CoachRichText(pg.text) or nil end

-- ============================================================
print("1. better, worse, no real change, too few pulls")
do
    at(1797900000 + 20 * 300)          -- during the session
    local up = NS.CoachProgress(log({ 100, 100, 100, 100, 100, 151, 151, 151, 151, 151 }))
    check("better: \"You're living longer: 2:31 on average, up from 1:40.\"",
        said(up) == "You're living longer: 2:31 on average, up from 1:40.", said(up))
    check("and marked better", up and up.better == true and up.now == 151 and up.before == 100)
    local down = NS.CoachProgress(log({ 160, 160, 160, 160, 160, 115, 115, 115, 115, 115 }))
    check("worse, plainly: \"Shorter pulls lately: 1:55 on average, down from 2:40.\"",
        said(down) == "Shorter pulls lately: 1:55 on average, down from 2:40.", said(down))
    check("and never blamed: no \"you\" in it", said(down) and not said(down):lower():find("you", 1, true))
    check("14 s apart: no line", NS.CoachProgress(log({ 100, 100, 100, 100, 100, 114, 114, 114, 114, 114 })) == nil)
    check("15 s apart: a line", NS.CoachProgress(log({ 100, 100, 100, 100, 100, 115, 115, 115, 115, 115 })) ~= nil)
    check("14 s worse: no line", NS.CoachProgress(log({ 114, 114, 114, 114, 114, 100, 100, 100, 100, 100 })) == nil)
    check("nine pulls: too few", NS.CoachProgress(log({ 100, 100, 100, 100, 151, 151, 151, 151, 151 })) == nil)
    check("no summaries: none", NS.CoachProgress(nil) == nil and NS.CoachProgress({}) == nil)
    -- the last five against the five before: older pulls don't count
    local long = NS.CoachProgress(log({ 300, 300, 300, 100, 100, 100, 100, 100, 151, 151, 151, 151, 151 }))
    check("thirteen pulls: the last ten only", said(long) == "You're living longer: 2:31 on average, up from 1:40.", said(long))
    -- the averages in whole seconds, the same numbers it says
    local avg = NS.CoachProgress(log({ 100, 100, 100, 100, 101, 115, 115, 115, 115, 116 }))
    check("averages rounded to the second: 100.2 and 115.2, 15 s apart", avg and avg.before == 100 and avg.now == 115)
    -- a summary with no time alive (no casts recorded) doesn't count
    local l = log({ 100, 100, 100, 100, 100, 151, 151, 151, 151, 151 })
    table.insert(l, 6, { ts = l[5].ts + 10, dur = 200, why = "none" })
    check("a summary with no time alive is skipped", said(NS.CoachProgress(l)) == said(up))
    l[6] = nil
    table.remove(l, 1)
    check("and isn't counted toward the ten", NS.CoachProgress(l) == nil)
    time = realTime
end

-- ============================================================
print("2. across nights: \"since Monday\"")
do
    local mon = clock(2026, 12, 21, 21)          -- Monday 9 pm
    local fri = clock(2026, 12, 25, 20)          -- Friday 8 pm
    local l = log({ 100, 100, 100, 100, 100 }, mon)
    for i, s in ipairs(log({ 151, 151, 151, 151, 151 }, fri)) do l[5 + i] = s end
    at(fri + 6 * 300)
    check("Monday's five, then tonight's: \"You're living longer since Monday: ...\"",
        said(NS.CoachProgress(l)) == "You're living longer since Monday: 2:31 on average, up from 1:40.",
        said(NS.CoachProgress(l)))
    for i = 6, 10 do l[i].alive = 115 end
    for i = 1, 5 do l[i].alive = 160 end
    check("worse across nights: \"Shorter pulls since Monday: ...\"",
        said(NS.CoachProgress(l)) == "Shorter pulls since Monday: 1:55 on average, down from 2:40.",
        said(NS.CoachProgress(l)))
    -- the five before over two sessions: no day named
    l[1].ts = mon - 2 * 86400
    check("the five before over two nights: \"lately\"", (said(NS.CoachProgress(l)) or ""):find("^Shorter pulls lately") ~= nil,
        said(NS.CoachProgress(l)))
    l[1].ts = mon + 300
    -- the last five over two sessions (two of Monday's): no day named
    local m = log({ 160, 160, 160, 160, 160, 115, 115 }, mon)
    for i, s in ipairs(log({ 115, 115, 115 }, fri)) do m[7 + i] = s end
    check("Monday's pulls in the last five too: \"lately\"",
        (said(NS.CoachProgress(m)) or ""):find("^Shorter pulls lately") ~= nil, said(NS.CoachProgress(m)))
    -- two weeks on: its date
    at(fri + 14 * 86400)
    local d = l
    for i = 6, 10 do d[i].ts = fri + 14 * 86400 - (11 - i) * 300 end
    check("over a week ago: its date, \"since Dec 21\"", (said(NS.CoachProgress(d)) or ""):find("since Dec 21:", 1, true) ~= nil,
        said(NS.CoachProgress(d)))
    -- the same day, an earlier session: never "since earlier today"
    local morning = clock(2026, 12, 25, 9)
    local e = log({ 160, 160, 160, 160, 160 }, morning)
    for i, s in ipairs(log({ 115, 115, 115, 115, 115 }, fri)) do e[5 + i] = s end
    at(fri + 6 * 300)
    check("this morning's session: \"lately\", never \"since earlier today\"",
        (said(NS.CoachProgress(e)) or ""):find("^Shorter pulls lately") ~= nil, said(NS.CoachProgress(e)))
    time = realTime
end

-- ============================================================
print("3. under Coach Summary's pull bars")
do
    local C = dofile("summary_check.lua")
    local KEY = "3492-16"
    local realSel = NS.SelectedPull
    local p = { encounterID = 3492, difficultyID = 16, duration = 160, diedAt = 151 }
    NS.SelectedPull = function() return p end
    for _, e in ipairs(NS.Encounters()) do
        if tostring(e.id) == "3492" then print = quiet; NS.SetEncounter(e.id); print = P.realPrint end
    end
    HindsightCharDB.lastPull = { duration = 160, label = "Ula'tek" }
    HindsightCharDB.castLog = HindsightCharDB.castLog or {}
    local function entry(key)
        for _, e in ipairs(UI.coachLayout or {}) do if e.key == key then return e end end
    end
    local function textOf(key)
        local e = entry(key)
        return e and e.fs and C.visible(e.fs) and e.fs.__text or nil
    end
    local function draw()
        HindsightCharDB.view = "focus"
        local q = print; print = quiet; P.draw("OVERVIEW"); print = q
        return C.check(NS)
    end
    at(1797900000 + 20 * 300)
    HindsightCharDB.castLog[KEY] = log({ 100, 100, 100, 100, 100, 151, 151, 151, 151, 151 })
    local bad, words = draw()
    local tn = UI.nextPull and UI.nextPull.tonight
    check("the bars drawn, with their progress", tn and tn.progress and tn.progress.better)
    local pr, bars = entry("last.progress"), entry("last.tonight")
    check("the line on screen", P.plain(textOf("last.progress") or "") == "You're living longer: 2:31 on average, up from 1:40.",
        P.plain(textOf("last.progress") or ""))
    check("better in green", P.hasCode(textOf("last.progress") or "", T.green))
    check("under the bars", pr and bars and pr.y >= bars.y + 12, pr and pr.y)
    check("nothing overlaps or runs out of its box", #bad == 0, bad[1])
    check("120 words at most", words <= 120, words)
    -- worse: plain colour, never coral or amber
    HindsightCharDB.castLog[KEY] = log({ 160, 160, 160, 160, 160, 115, 115, 115, 115, 115 })
    bad = draw()
    local wt = textOf("last.progress") or ""
    check("worse on screen, plainly", P.plain(wt) == "Shorter pulls lately: 1:55 on average, down from 2:40.", P.plain(wt))
    check("not in coral or amber", not P.hasCode(wt, T.coral) and not P.hasCode(wt, T.gold))
    check("worse: nothing overlaps", #bad == 0, bad[1])
    -- too few: no line, and no room kept for it
    HindsightCharDB.castLog[KEY] = log({ 100, 100, 100, 100, 151, 151, 151, 151, 151 })
    draw()
    check("nine pulls: no line", textOf("last.progress") == nil)
    check("and no room kept", not (UI.nextPull.tonight and UI.nextPull.tonight.progress))
    -- no top-player data: still said (it reads the summaries only)
    local realMP = NS.MyProfile
    NS.MyProfile = function() return nil end
    HindsightCharDB.castLog[KEY] = log({ 100, 100, 100, 100, 100, 151, 151, 151, 151, 151 })
    local ok = pcall(draw)
    check("no top-player data: no error", ok)
    check("and the line still there", P.plain(textOf("last.progress") or "") ~= "")
    NS.MyProfile = realMP
    HindsightCharDB.castLog[KEY] = nil
    HindsightCharDB.lastPull = nil
    NS.SelectedPull = realSel
    time = realTime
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
    at(clock(2026, 12, 25, 13))
    local lg = HindsightCharDB.castLog and HindsightCharDB.castLog["3492-16"] or {}
    local pg = NS.CoachProgress(lg)
    local n, a, b = 0, 0, 0
    for _, s in ipairs(lg) do if tonumber(s.alive) then n = n + 1 end end
    for i = n - 4, n do a = a + (lg[i].alive or 0) end
    for i = n - 9, n - 5 do b = b + (lg[i].alive or 0) end
    P.realPrint(string.format("  Ula'tek Mythic: %d pulls with a time alive; last five %s, five before %s; says: %s",
        n, NS.CoachClock(a / 5), NS.CoachClock(b / 5), said(pg) or "nothing (under 15 s apart)"))
    check("the file read: Ula'tek's summaries", n >= 10, n)
    time = realTime
end

P.done("harness_progress")
