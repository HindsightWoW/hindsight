-- harness_dec28.lua
--
-- The owner's Monday fixes (Dec 28), Sunday's pulls on Ula'tek, then a
-- morning of keys:
--   1. Coach Summary Deep dive: the session line under the chart describes
--      the chart's session ("27 pulls · 62% in combat · 1:59 between pulls"
--      under Sunday's 27 pulls), not the latest pulls of any kind (it read
--      "4 pulls · 44% in combat · 4:15 between pulls", the morning's keys)
--   2. "before your first pull" counts only pulls of the screen's kind of
--      content: the keys took "Check 4 talents · Before your first pull
--      today" off the raid boss. A key run is saved with no savedAt; its
--      start and length say when it ended
--   3. the #1 fix card for a cooldown: its follow line counts the pulls in
--      a row it wasn't pressed ("Not pressed on your last 3 pulls"), the
--      plan note's time when the plan holds it, and "See the timeline"
--      opens Casting's cooldown section in Deep dive
--   4. melee is "Melee from <source>" in the last three places (Stay Alive's
--      title and its last death, Deep dive's answer), and Stay Alive's Focus
--      card reads "FOR NEXT PULL" when the lead won a tie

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
-- runs before section 1: a #1 fix drawn on a screen is followed after
print("2. before your first pull: the screen's kind of content")
do
    demo("healer")
    local savedLP, savedPulls = HindsightCharDB.lastPull, HindsightCharDB.pulls
    local raid = { encounterID = 3492, kind = "boss", difficultyID = 16, savedAt = SUN + 2 * 3600 + 45 * 60 }
    -- the morning's key, saved with no savedAt (no encounter id): it ended
    -- at 8:16, its start and length
    local key = { kind = "key", startedAt = MON, duration = 1582 }
    -- the screen's boss: the demo's pull on it, saved at a given time (the
    -- coach reads the selected boss's pull; with none, the last pull)
    local id = tostring(NS.SelectedEncounter().id)
    local function bossAt(ts)
        local c = {}
        for k, v in pairs(savedLP or {}) do c[k] = v end
        c.kind, c.difficultyID, c.savedAt = "boss", 16, ts
        return { [id] = c }
    end
    HindsightCharDB.pulls = { ["3492"] = raid }
    HindsightCharDB.lastPull = key
    at(clock(2026, 12, 28, 11, 18))
    check("a raid boss at 11:18, no raid pull since Sunday: before the first pull", NS.CoachNightsFirst(false) == true)
    at(clock(2026, 12, 28, 10, 0))
    check("a dungeon at 10:00, the key ended at 8:16: not the first", NS.CoachNightsFirst(true) == false)
    check("a raid boss at 10:00: still before the first raid pull", NS.CoachNightsFirst(false) == true)
    at(clock(2026, 12, 28, 11, 30))
    check("a dungeon at 11:30, over 3 hours after the key: before the first key", NS.CoachNightsFirst(true) == true)
    -- a raid pull this morning: the keys after it don't make it the first
    HindsightCharDB.pulls = { ["3492"] = { encounterID = 3492, kind = "boss", difficultyID = 16, savedAt = MON - 600 } }
    at(clock(2026, 12, 28, 9, 0))
    check("a raid pull at 7:40, a raid boss at 9:00: not the first", NS.CoachNightsFirst(false) == false)
    check("a dungeon boss outside a key counts as a dungeon's",
        (function()
            HindsightCharDB.pulls = { ["3492"] = raid, ["2139"] = { encounterID = 2139, kind = "boss", difficultyID = 23, savedAt = MON + 3600 } }
            HindsightCharDB.lastPull = HindsightCharDB.pulls["2139"]
            at(MON + 3600 + 600)
            return NS.CoachNightsFirst(true) == false and NS.CoachNightsFirst(false) == true
        end)())
    -- the coach on the raid boss's screen, before it is drawn (a drawn #1
    -- fix is followed after). At 10:00 the key ended under 3 hours ago, so
    -- only the raid rule says "before the first pull"
    HindsightCharDB.lastPull = key
    HindsightCharDB.pulls = bossAt(clock(2026, 12, 28, 9, 30))
    at(clock(2026, 12, 28, 10, 0))
    local head = NS.Coach()[1]
    check("after a raid pull at 9:30, at 10:00 the talents don't lead", head and head.rung ~= 6, head and head.title)
    -- the screen: Sunday's raid pull, then the morning's key
    HindsightCharDB.pulls = bossAt(SUN + 2 * 3600 + 45 * 60)
    head = NS.Coach()[1]
    check("at 10:00, Sunday's raid pull the last, the key after it: the talents lead",
        head and head.rung == 6 and head.nightsFirst == true, head and head.title)
    at(clock(2026, 12, 28, 11, 18))
    head = NS.Coach()[1]
    check("at 11:18 too", head and head.rung == 6 and head.nightsFirst == true, head and head.title)
    draw("focus", "OVERVIEW")
    check("with its context line, 'Before your first pull today'",
        UI.nextPull and UI.nextPull.context == "Before your first pull today", UI.nextPull and UI.nextPull.context)
    HindsightCharDB.lastPull, HindsightCharDB.pulls = savedLP, savedPulls
    time = realTime
    demo("off")
end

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

-- ============================================================
print("3. the #1 fix card for a cooldown")
do
    demo("healer")
    local K = UI.coachKit
    local function line(f) return P.plain(K.FollowLine({ follow = f }) or "") end
    local base = { kind = "cast", timing = true, last = "bad" }
    local f3 = { missed = 3 }
    for k, v in pairs(base) do f3[k] = v end
    check("3 pulls in a row: 'Not pressed on your last 3 pulls'", line(f3) == "Not pressed on your last 3 pulls", line(f3))
    local f1 = { missed = 1 }
    for k, v in pairs(base) do f1[k] = v end
    check("1: 'Last pull: not pressed', as before", line(f1) == "Last pull: not pressed", line(f1))
    -- the count, from the shown boss's summaries, the last first
    local realSP = NS.SelectedPull
    NS.SelectedPull = function() return { encounterID = 3492, difficultyID = 16 } end
    local savedCL = HindsightCharDB.castLog
    local TS = 374968
    local function s(w, wl) return { ts = SUN, dur = 300, w = w, wl = wl } end
    HindsightCharDB.castLog = { ["3492-16"] = { s(TS .. ":b"), s(TS .. ":g"), s(TS .. ":b"), s("357170:g," .. TS .. ":b"), s(TS .. ":b") } }
    check("on time, then 3 not pressed: 3", NS.CoachMissedInARow(TS) == 3, NS.CoachMissedInARow(TS))
    table.insert(HindsightCharDB.castLog["3492-16"], s(TS .. ":b", "357170:90:12"))
    check("another spell's late press doesn't end it: 4", NS.CoachMissedInARow(TS) == 4, NS.CoachMissedInARow(TS))
    table.insert(HindsightCharDB.castLog["3492-16"], s(TS .. ":b", TS .. ":115:4"))
    check("a late press of its own ends it: 0", NS.CoachMissedInARow(TS) == 0, NS.CoachMissedInARow(TS))
    table.insert(HindsightCharDB.castLog["3492-16"], s(TS .. ":b"))
    check("not pressed after it: 1", NS.CoachMissedInARow(TS) == 1, NS.CoachMissedInARow(TS))
    table.insert(HindsightCharDB.castLog["3492-16"], s(nil))
    check("a pull where it wasn't judged ends it: 0", NS.CoachMissedInARow(TS) == 0, NS.CoachMissedInARow(TS))
    HindsightCharDB.castLog = savedCL
    NS.SelectedPull = realSP
    -- the button: Deep dive's Casting page, at its cooldown section
    HindsightCharDB.view = "focus"
    UI.scrolledTo = nil
    print = quiet; UI.OpenSection("EXECUTION", "cooldowns"); print = P.realPrint
    check("'See the timeline' opens Deep dive's Casting page", HindsightCharDB.view == "deep" and NS.activeTab == "EXECUTION",
        tostring(HindsightCharDB.view) .. " " .. tostring(NS.activeTab))
    check("at its cooldown section", UI.scrolledTo and UI.scrolledTo.question == UI.DD_Q.cooldowns,
        UI.scrolledTo and UI.scrolledTo.question)
    check("asked once: the next draw doesn't move it", NS._scrollToSection == nil)
    HindsightCharDB.view = "focus"
    demo("off")
end

-- ============================================================
print("4. melee by its source, and a tied lead is for next pull")
do
    local KEY = "3492-16"
    local LABEL = NS.MM.MELEE_LABEL
    local savedEnc, savedFollow = MythicMirrorCharDB.encounters[KEY], HindsightCharDB.coachFollow
    local function death(t, cause, who)
        local d = who and { t = t, spellName = LABEL, cause = LABEL .. " (" .. who .. ")" }
            or { t = t, cause = cause, spellName = cause, causeID = 1292403 }
        return { duration = 200, success = false, deaths = { d }, groupDeaths = { { name = "Tester", t = t + 0.3 } }, groupSize = 20 }
    end
    -- the last pull: a wipe with no death of yours, so the card is the lead
    local function none() return { duration = 200, success = false, deaths = {}, groupDeaths = {}, groupSize = 20 } end
    local function useHistory(pulls)
        HindsightCharDB.coachFollow = {}
        for i, p in ipairs(pulls) do p.ts = 1000 + i; p.date = string.format("2026-12-01 20:%02d", i % 60) end
        MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
        for _, e in ipairs(NS.Encounters()) do
            if tostring(e.id) == "3492" then print = quiet; NS.SetEncounter(e.id); print = P.realPrint end
        end
    end
    local function entry(key)
        for _, e in ipairs(UI.coachLayout or {}) do
            if e.key == key and e.fs and e.fs.__shown then return P.plain(e.fs.__text or "") end
        end
    end
    local VIPER, WAVES = "Blightscale Viper", "Caustic Waves"
    -- tied, 2 and 2: the newest leads
    useHistory({ death(44, WAVES), death(111, nil, VIPER), death(44, WAVES), death(111, nil, VIPER), none() })
    local st = NS.CoachSurvival()
    check("the lead won a tie (fixture sanity)", st.top and st.top.top and st.top.lead and st.top.lead.tie == true)
    draw("focus", "SURVIVAL")
    check("Stay Alive's title: 'Watch for melee from Blightscale Viper'", entry("card.title") == "Watch for melee from Blightscale Viper",
        entry("card.title"))
    check("a lead that won a tie reads 'FOR NEXT PULL', not 'TOP CAUSE'", entry("card.label") == "FOR NEXT PULL", entry("card.label"))
    check("its last death: 'Melee from Blightscale Viper · at 1:51, 2 pulls ago'",
        entry("last.when") == "Melee from Blightscale Viper  \194\183  at 1:51, 2 pulls ago", entry("last.when"))
    local deep = draw("deep", "SURVIVAL")
    check("Deep dive: 'Melee from Blightscale Viper on pull 4, at 1:51.'",
        deep:find("Melee from Blightscale Viper on pull 4, at 1:51.", 1, true) ~= nil, deep:match("[^\n]* on pull [^\n]*"))
    check("the cause stays the attacker", st.top.cause == VIPER, st.top.cause)
    -- a lead on its count: still the top cause
    useHistory({ death(111, nil, VIPER), death(44, WAVES), death(111, nil, VIPER), none() })
    draw("focus", "SURVIVAL")
    check("a lead on its count, 2 to 1: 'TOP CAUSE'", entry("card.label") == "TOP CAUSE", entry("card.label"))
    check("and melee by its source", entry("card.title") == "Watch for melee from Blightscale Viper", entry("card.title"))
    -- a spell: as before
    useHistory({ death(44, WAVES), death(111, nil, VIPER), death(44, WAVES), none() })
    draw("focus", "SURVIVAL")
    check("a spell's title is its name: 'Watch for Caustic Waves'", entry("card.title") == "Watch for Caustic Waves", entry("card.title"))
    check("and its last death too: 'Caustic Waves · at 0:44, 2 pulls ago'",
        entry("last.when") == "Caustic Waves  \194\183  at 0:44, 2 pulls ago", entry("last.when"))
    MythicMirrorCharDB.encounters[KEY], HindsightCharDB.coachFollow = savedEnc, savedFollow
    HindsightCharDB.view = "focus"
end

P.done("harness_dec28")
