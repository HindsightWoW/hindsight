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
--   5. the drop rule (owner, Dec 28): on load and when the benchmark
--      setting changes, a saved casting follow-up the data no longer
--      supports (no window, no range, below the bar) is dropped and logged,
--      so the coach picks the next fix; death fixes stay; never in the
--      demo. And the #1 fix card's dashes read "3 on-time pulls in a row
--      marks it fixed"
--   6. chat messages say "Hindsight:" everywhere, never "MythicMirror:"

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

-- ============================================================
print("5. the drop rule: a saved fix the data no longer supports goes")
do
    local SPEC = "Evoker:Preservation"
    local savedRef, savedBy, savedFollow, savedDrop = NS.Reference, NS.ReferenceByDifficulty, HindsightCharDB.coachFollow, HindsightCharDB.coachDropped
    local savedBench = HindsightDB.benchMythic
    -- top players' data: boss 3492 with Time Spiral's window gone (Dec 28)
    NS.Reference = { __byEncounter = { ["3492"] = { [SPEC] = {
        cdWindows = { { 357170, 10, 20 } },
        cpm = { ["361469"] = 3, ["355913"] = 5 }, rateFair = { ["355913"] = false },
        heroes = { { subTree = 37, cpm = { ["361469"] = 3, ["366155"] = 2 } } } } } } }
    NS.ReferenceByDifficulty = { heroic = { meta = {}, ref = { __byEncounter = { ["3492"] = { [SPEC] = {
        cdWindows = { { 370553, 0, 5 } }, cpm = { ["361469"] = 3 } } } } } } }
    local function cast(code, extra)
        local sid = tonumber(code:match(":(%d+)$"))
        local cur = { code = code, sid = sid, spec = SPEC, rung = tonumber(code:match("^(%d)")), name = "spell " .. sid }
        if code:match("^3w:") then cur.timing, cur.rung = true, 3 end
        for k, v in pairs(extra or {}) do cur[k] = v end
        return { n = 1, done = {}, rested = {}, cast = { n = 1, done = {}, rested = {}, cur = cur } }
    end
    local function fresh()
        HindsightCharDB.coachDropped = nil
        HindsightCharDB.coachFollow = {
            ["3492-16"] = cast("3w:374968", { name = "Time Spiral" }),     -- no window now
            ["3492-17"] = cast("3w:357170"),                               -- its window is there
            ["3492-14"] = cast("4:355913"),                                -- left to the fight
            ["3492-20"] = cast("4:999"),                                   -- no rate at all
            ["3492-21"] = cast("4:366155", { hero = "37" }),               -- the hero tree's bucket has it
            ["3492-22"] = cast("3:361469"),                                -- the spec's rate is there
            ["4000-16"] = cast("3w:374968"),                               -- a boss with no data: can't say
        }
        -- a death fix with the timing one: never dropped (your own deaths)
        HindsightCharDB.coachFollow["3492-16"].cur = { cause = "Caustic Waves", since = 1, streak = 1 }
    end
    local function cur(k) local st = HindsightCharDB.coachFollow[k]; return st.cast.cur end
    local function why(k)
        for _, e in ipairs(HindsightCharDB.coachDropped or {}) do if e.key == k then return e.why end end
    end
    HindsightDB.benchMythic = nil
    fresh()
    local out = NS.CoachRecheckFollow("load")
    check("a timing fix with no window now is dropped: 'no window'", cur("3492-16") == nil and why("3492-16") == "no window",
        why("3492-16"))
    check("the death fix on the same boss stays", HindsightCharDB.coachFollow["3492-16"].cur
        and HindsightCharDB.coachFollow["3492-16"].cur.cause == "Caustic Waves")
    check("a timing fix whose window is there stays", cur("3492-17") ~= nil and why("3492-17") == nil)
    check("a casting fix the rate check leaves to the fight is dropped: 'below the bar'",
        cur("3492-14") == nil and why("3492-14") == "below the bar", why("3492-14"))
    check("a casting fix with no top-player rate is dropped: 'no range'", cur("3492-20") == nil and why("3492-20") == "no range",
        why("3492-20"))
    check("a hero tree's rate, in its bucket only: stays", cur("3492-21") ~= nil, why("3492-21"))
    check("a cooldown's uses with the spec's rate: stays", cur("3492-22") ~= nil, why("3492-22"))
    check("a boss with no data: stays (nothing to check it against)", cur("4000-16") ~= nil, why("4000-16"))
    check("3 dropped, and said so", #out == 3 and #(HindsightCharDB.coachDropped or {}) == 3, #out)
    local all = {}
    for _, d in ipairs(HindsightCharDB.coachDropped or {}) do all[d.key] = d end
    local ts = all["3492-16"] or {}
    check("the log says what, where, why and on which data",
        ts.code == "3w:374968" and ts.name == "Time Spiral" and ts.on == "load" and tonumber(ts.at)
        and ts.data == (NS.ReferenceMeta and NS.ReferenceMeta.sha256 and NS.ReferenceMeta.sha256:sub(1, 12)),
        tostring(ts.code) .. " " .. tostring(ts.data))
    -- run again: nothing more to drop, and the log keeps the 3
    local again = NS.CoachRecheckFollow("load")
    check("a second check drops nothing more", #again == 0 and #HindsightCharDB.coachDropped == 3, #again)
    -- the log keeps the last 30
    HindsightCharDB.coachDropped = {}
    for i = 1, 30 do HindsightCharDB.coachDropped[i] = { key = "old" .. i } end
    HindsightCharDB.coachFollow = { ["3492-16"] = cast("3w:374968") }
    NS.CoachRecheckFollow("load")
    check("the log keeps the last 30", #HindsightCharDB.coachDropped == 30 and HindsightCharDB.coachDropped[30].key == "3492-16"
        and HindsightCharDB.coachDropped[1].key == "old2", #HindsightCharDB.coachDropped)
    -- Heroic: its own windows; with the benchmark on, Mythic's comparison,
    -- and the windows of its own difficulty when it has them
    HindsightCharDB.coachFollow = { ["3492-15"] = cast("3w:370553") }
    NS.CoachRecheckFollow("load")
    check("Heroic: a window in Heroic's own data stays", cur("3492-15") ~= nil)
    HindsightCharDB.coachFollow = { ["3492-15"] = cast("3w:357170") }
    NS.CoachRecheckFollow("load")
    check("Heroic: a window only Mythic's data has is dropped", cur("3492-15") == nil)
    HindsightDB.benchMythic = true
    HindsightCharDB.coachFollow = { ["3492-15"] = cast("3w:370553") }
    NS.CoachRecheckFollow("benchmark")
    check("benchmark on: the windows stay Heroic's own", cur("3492-15") ~= nil)
    HindsightCharDB.coachFollow = { ["3492-15"] = cast("4:355913") }
    NS.CoachRecheckFollow("benchmark")
    check("benchmark on: the rate check is Mythic's", cur("3492-15") == nil and HindsightCharDB.coachDropped[#HindsightCharDB.coachDropped].why == "below the bar")
    HindsightDB.benchMythic = nil
    -- the setting itself checks again (UI_Settings' setter)
    local row
    for _, o in ipairs(UI.__settingRows or {}) do
        if o.title == "Compare Heroic and Normal pulls with Mythic top players" then row = o end
    end
    HindsightCharDB.coachFollow = { ["3492-15"] = cast("4:355913") }
    if row then row.set("On") end
    check("turning the benchmark on checks again: Mythic's rate check drops it", row ~= nil and cur("3492-15") == nil)
    if row then row.set("Off") end
    HindsightDB.benchMythic = nil
    -- the demo: nothing changes
    NS.Reference, NS.ReferenceByDifficulty = savedRef, savedBy
    fresh()
    demo("healer")
    local during = NS.CoachRecheckFollow("load")
    check("during the demo nothing is dropped", #during == 0 and cur("3492-20") ~= nil and HindsightCharDB.coachDropped == nil)
    -- the coach picks the next fix: a saved timing fix on the demo's boss,
    -- for a spell with no window, leads until it is dropped
    -- (the coach keeps it under the death key and its difficulty)
    local p = NS.SelectedPull()
    local dk, rec = NS.SelectedDeathKey()
    local key = tostring(dk) .. "-" .. tostring(rec and rec.difficultyID)
    local spec, hero = NS.CoachSplitBuild(p)
    HindsightCharDB.coachFollow = { [key] = { n = 1, done = {}, rested = {}, cast = { n = 2, done = {}, rested = {},
        cur = { code = "3w:999999", sid = 999999, rung = 3, timing = true, spec = spec, hero = hero, name = "Old Spell",
            since = 1, streak = 0, shownPull = 1, bad = 1, last = "bad" } } } }
    local head = NS.Coach()[1]
    check("before: the saved fix leads", head and head.spellID == 999999, head and head.title)
    -- the #1 fix card's dashes get their label
    draw("focus", "OVERVIEW")
    local np = UI.nextPull or {}
    check("the dashes' label: '3 on-time pulls in a row marks it fixed'",
        np.pipsLabel == "3 on-time pulls in a row marks it fixed", np.pipsLabel)
    local lab, fol
    for _, en in ipairs(UI.coachLayout or {}) do
        if en.key == "card.pipsLabel" and en.fs and en.fs.__shown then lab = en end
        if en.key == "card.follow" and en.fs and en.fs.__shown then fol = en end
    end
    local labText = lab and P.plain(lab.fs.__text or "") or nil
    check("drawn under the dashes and their line", labText == "3 on-time pulls in a row marks it fixed"
        and fol and lab.y >= fol.y + fol.h, labText)
    local realDA = NS.DemoActive
    NS.DemoActive = function() return false end
    local d = NS.CoachRecheckFollow("load")
    NS.DemoActive = realDA
    head = NS.Coach()[1]
    check("dropped ('no window'), the coach picks the next fix", #d == 1 and d[1].why == "no window"
        and head and head.spellID ~= 999999, head and head.title)
    demo("off")
    HindsightCharDB.coachFollow, HindsightCharDB.coachDropped = savedFollow, savedDrop
    HindsightDB.benchMythic = savedBench
    HindsightCharDB.view = "focus"
end

-- ============================================================
print("6. chat says 'Hindsight:', never 'MythicMirror:'")
do
    local said = {}
    local q = print
    print = function(m) said[#said + 1] = tostring(m) end
    -- (the prelude quiets NS.Print; the death recorder prints for itself)
    NS.MM.Print("two")
    NS.MM.Note("three", "quiet")              -- said at every chat level
    print = q
    local function plain(i) return P.plain(said[i] or "") end
    check("the death recorder's: 'Hindsight: two'", plain(1) == "Hindsight: two", plain(1))
    check("its notes too: 'Hindsight: three'", plain(2) == "Hindsight: three", plain(2))
    local none = true
    for _, m in ipairs(said) do if m:find("MythicMirror", 1, true) then none = false end end
    check("no 'MythicMirror' in any of them", none)
end

P.done("harness_dec28")
