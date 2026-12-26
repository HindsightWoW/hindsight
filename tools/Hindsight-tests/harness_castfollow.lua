-- harness_castfollow.lua
--
-- FOLLOW-UP ON CASTING FIXES (task 11, docs/coach/PLAN-2.0.md). A casting
-- fix (rung 3 or 4) shown on the fix card is followed like a death fix:
-- three compared pulls in a row with it out of "below": fixed, said once;
-- five compared pulls with no change and another casting fix: rotated out.
-- A pull that couldn't be compared (too short, another spec, hero tree or
-- difficulty) counts neither way. Talents: done when taken, no message;
-- five pulls unchanged, they rest until the night's first pull. Replaying
-- the saved summaries in order gives the same answer twice.

local P = dofile("b_prelude.lua")
local NS, check, plain = P.NS, P.check, P.plain
local UI = NS.UI
local L = NS.COACH_LIMITS
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local SID, OTHER = 107428, 113656
local A, B = "4:" .. SID, "4:" .. OTHER
local SPEC, HERO = "MONK-269", "Conduit of the Celestials"
local T0 = 1765000000

-- one pull's summary: g is RSK's group ("b", "i", "a"), n its casts
local function S(i, g, o)
    o = o or {}
    local s = { ts = T0 + i * 600, dur = 300, alive = 300, out = "w", spec = o.spec or SPEC,
        hero = (o.hero == false) and nil or (o.hero or HERO) }
    if o.why then s.why = o.why; s.alive = 90; return s end
    s.cmp = true
    s.c = string.format("%d:%d:30:%s,%d:%d:20:%s", SID, o.n or (g == "b" and 19 or 31), g or "b",
        OTHER, o.on or 15, o.og or "b")
    s.fx = o.fx
    s.hd = o.hd
    s.tm = o.tm
    return s
end
local function step(cs, s)
    NS.CoachCastJudge(cs, s); NS.CoachCastRotate(cs, s); NS.CoachCastPick(cs, s)
    return cs
end
local function fresh() return NS.CoachCastState({}) end

print("1. fixed: shown, then three compared pulls in range")
do
    local cs = fresh()
    step(cs, S(1, "b", { fx = A, hd = A }))
    check("the shown fix is followed", cs.cur and cs.cur.code == A and cs.cur.since == 0 and cs.cur.last == nil)
    step(cs, S(2, "i"))
    check("1 of 3 after a pull in range", cs.cur and cs.cur.streak == 1 and cs.cur.last == "good" and cs.cur.lastN == 31)
    step(cs, S(3, "a"))
    check("above the range counts for a fix that wants more", cs.cur and cs.cur.streak == 2)
    step(cs, S(4, "i"))
    check("three in a row: fixed", cs.fixed and cs.fixed.code == A and cs.fixed.pulls == 3 and cs.cur == nil)
    check("and done", cs.done[A] ~= nil)
    step(cs, S(5, "i"))
    check("said once: gone on the next pull", cs.fixed == nil)
    step(cs, S(6, "i", { hd = A }))
    check("a done fix isn't followed again while it stays in range", cs.cur == nil)
    step(cs, S(7, "b", { fx = A, hd = A }))
    check("below again on a compared pull: it can come back", cs.done[A] == nil and cs.cur and cs.cur.code == A)
end

print("2. not fixed: a pull below resets the run")
do
    local cs = fresh()
    step(cs, S(1, "b", { fx = A, hd = A }))
    step(cs, S(2, "i")); step(cs, S(3, "i"))
    step(cs, S(4, "b", { fx = A, hd = A }))
    check("below again: streak 0, last bad", cs.cur and cs.cur.streak == 0 and cs.cur.last == "bad"
        and cs.cur.lastN == 19 and cs.cur.lastLo == 30)
    check("never fixed", cs.fixed == nil and cs.done[A] == nil)
end

print("3. too short, another spec, hero tree or difficulty: neither way")
do
    local cs = fresh()
    step(cs, S(1, "b", { fx = A, hd = A }))
    step(cs, S(2, "i"))
    for i, o in ipairs({ { why = "short" }, { spec = "MONK-270" }, { hero = "Shado-Pan" }, { why = "diff" },
                         { why = "data" }, { why = "none" } }) do
        local want = o.why or (o.spec and "spec") or "hero"
        step(cs, S(2 + i, "i", o))
        check("a pull on " .. want .. " counts neither way", cs.cur and cs.cur.streak == 1 and cs.cur.since == 1
            and cs.cur.last == want, cs.cur and (tostring(cs.cur.last) .. " " .. tostring(cs.cur.streak)))
    end
    step(cs, S(20, "i")); step(cs, S(21, "i"))
    check("the runs either side still add up", cs.fixed and cs.fixed.pulls == 3)
end

print("4. rotated out: five compared pulls, and another casting fix")
do
    local cs = fresh()
    step(cs, S(1, "b", { fx = A .. "," .. B, hd = A }))
    for i = 2, 5 do step(cs, S(i, "b", { fx = A .. "," .. B })) end
    check("four compared pulls: still followed", cs.cur and cs.cur.code == A and cs.cur.since == 4)
    step(cs, S(6, "b", { fx = A .. "," .. B, hd = B }))
    check("the fifth: rested, and the next fix is followed", cs.rested[A] ~= nil and cs.cur and cs.cur.code == B)
    local cs2 = fresh()
    step(cs2, S(1, "b", { fx = A, hd = A }))
    for i = 2, 9 do step(cs2, S(i, "b", { fx = A, hd = A })) end
    check("with no other casting fix it stays", cs2.cur and cs2.cur.code == A and not next(cs2.rested))
    local cs3 = fresh()
    step(cs3, S(1, "b", { fx = A, hd = A }))
    for i = 2, 12 do step(cs3, S(i, "b", { why = "short" })) end
    check("short pulls never rotate it out", cs3.cur and cs3.cur.code == A and cs3.cur.since == 0)
    -- the rest ends after ROTATE_PULLS pulls
    for i = 7, 6 + L.ROTATE_PULLS do step(cs, S(i, "b", { fx = A .. "," .. B })) end
    check("the rest ends after " .. L.ROTATE_PULLS .. " pulls", cs.rested[A] == nil)
end

print("5. never \"fixed\" for something not shown as the fix")
do
    local cs = fresh()
    step(cs, S(1, "b", { fx = A }))           -- a death fix was on the card
    for i = 2, 5 do step(cs, S(i, "i")) end
    check("not followed, never fixed", cs.cur == nil and cs.fixed == nil and not next(cs.done))
    step(cs, S(6, "b", { fx = A, hd = A, why = "short" }))
    check("a pull that couldn't be compared starts nothing", cs.cur == nil)
end

print("6. talents: done when taken, resting after five pulls unchanged")
do
    local cs = fresh()
    step(cs, S(1, "i", { tm = 2 }))
    for i = 2, 5 do step(cs, S(i, "i", { tm = 2 })) end
    check("four pulls unchanged: not resting yet", not cs.talRest and cs.tal and cs.tal.since == 4)
    step(cs, S(6, "i", { tm = 2 }))
    check("the fifth: they rest", cs.talRest ~= nil and cs.tal == nil)
    step(cs, S(7, "i", { tm = 2 }))
    check("still resting the same night", cs.talRest ~= nil)
    local night = S(8, "i", { tm = 2 }); night.ts = T0 + 7 * 600 + L.NIGHT_GAP
    step(cs, night)
    check("the night's first pull: back", cs.talRest == nil and cs.tal and cs.tal.n == 2)
    step(cs, S(40, "i", { tm = 1 }))
    check("one taken: a change, counted from there", cs.tal and cs.tal.n == 1 and cs.tal.since == 0)
    step(cs, S(41, "i", { tm = 0 }))
    check("all taken: done, with no message", cs.tal == nil and cs.fixed == nil)
    local cs2 = fresh()
    step(cs2, S(1, "i", { tm = 2 }))
    for i = 2, 9 do step(cs2, S(i, "i", { why = "diff" })) end
    check("pulls with talents not judged don't count", not cs2.talRest and cs2.tal.since == 0)
end

print("6b. the build key: the spec key, then the hero tree")
do
    local sp, hr = NS.CoachSplitBuild({ specKey = "Monk:Windwalker", buildKey = "Monk:Windwalker:64" })
    check("spec and hero tree", sp == "Monk:Windwalker" and hr == "64", tostring(sp) .. " / " .. tostring(hr))
    sp, hr = NS.CoachSplitBuild({ specKey = "Monk:Windwalker", buildKey = "Monk:Windwalker:nohero" })
    check("no hero tree", sp == "Monk:Windwalker" and hr == nil)
    sp, hr = NS.CoachSplitBuild({ specKey = "Monk:Windwalker" })
    check("a pull with no build key", sp == "Monk:Windwalker" and hr == nil)
end

print("7. pulls saved before this version")
do
    local st = { n = 4, done = {}, rested = {} }          -- a death follow-up from release 1
    local cs = NS.CoachCastState(st)
    check("a follow-up saved before task 11 loads", cs and cs.n == 0 and st.cast == cs)
    local ok = pcall(NS.CoachCastJudge, cs, nil)
    check("a pull with no summary is judged without an error", ok)
    st.cast.cur = { code = A, rung = 4, sid = SID, dir = "more", spec = SPEC, hero = HERO, since = 0, streak = 0 }
    NS.CoachCastJudge(cs, { ts = T0 })                      -- an old pull: no casts saved
    check("and counts neither way", cs.cur.streak == 0 and cs.cur.since == 0 and cs.cur.last == "none")
    local items = NS.CoachApplyFollow({ { id = "x", rung = 7, title = "Keep going. Nothing stands out." } },
        { n = 1, done = {}, rested = {} }, {})
    check("the coach reads a follow-up with no casting part", #items == 1)
    local rep = NS.CoachCastReplay({ { ts = T0 }, {}, { why = "none" } })
    check("replaying old pulls follows nothing", rep.cur == nil and rep.fixed == nil and rep.n == 3)
end

print("8. replaying the saved pulls twice gives the same result")
local function ser(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. "=" .. ser(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
end
do
    -- 40 pulls: shown, a bad pull, short pulls, a spec swap, fixed, the
    -- next fix rotated in, talents left alone
    local log, gs = {}, { "b", "i", "b", "i", "i", "i", "b", "b", "i", "a" }
    for i = 1, 40 do
        local o = { fx = A .. "," .. B, tm = (i < 30) and 2 or 0 }
        if i % 7 == 0 then o.why = "short" end
        if i == 13 then o.spec = "MONK-270" end
        local g = gs[(i - 1) % #gs + 1]
        if g ~= "b" then o.fx = B end
        o.hd = (i == 1 and A) or ((i > 20) and B) or nil
        log[#log + 1] = S(i, g, o)
    end
    local one, two = ser(NS.CoachCastReplay(log)), ser(NS.CoachCastReplay(log))
    check("the same state twice", one == two)
    local live = fresh()
    for _, s in ipairs(log) do step(live, s) end
    check("and the same as following them one at a time", ser(live) == one)
    local r = NS.CoachCastReplay(log)
    P.realPrint("    replay: " .. ser({ cur = r.cur and r.cur.code, streak = r.cur and r.cur.streak,
        done = r.done, rested = r.rested, tal = r.tal, talRest = r.talRest and true or nil, n = r.n }))
end

print("9. what the coach says: the fix card's words")
local rot = { kind = "boss", difficultyID = 16, refDifficultyID = 16, refDifficulty = "Mythic", window = 300 }
local ROW = { id = SID, name = "Rising Sun Kick", mine = 3.8, p10 = 6.1, perFight = false }
local function coach(cs, o)
    o = o or {}
    local st = { n = 1, done = {}, rested = {}, cast = cs }
    return NS.Coach({ rot = rot, below = o.below or {}, role = o.role or "DAMAGER", follow = st,
        spec = o.spec or SPEC, hero = (o.hero == false) and nil or (o.hero or HERO), unit = "pull" })
end
local K = UI.coachKit
local function line(it) return it and plain(K.FollowLine(it) or "") or "" end
do
    local cs = fresh()
    step(cs, S(1, "b", { fx = A, hd = A }))
    cs.cur.title, cs.cur.name = "Cast Rising Sun Kick more", "Rising Sun Kick"
    local h = coach(cs, { below = { ROW } })[1]
    check("shown: the coach's own card, no line yet", h and h.title == "Cast Rising Sun Kick more"
        and h.proof == "You cast it 19 times; top players 30 or more" and line(h) == "", h and (h.title .. " / " .. tostring(h.proof)))
    step(cs, S(2, "i"))
    h = coach(cs)[1]
    check("after the 1st good pull", h and h.title == "Cast Rising Sun Kick more"
        and h.proof == "Top players cast it 30 or more times" and line(h) == "Last pull: you cast it 31 times (1 of 3)"
        and K.Streak(h) == 1, h and (tostring(h.proof) .. " / " .. line(h)))
    P.realPrint("    1st good: " .. h.title .. " | " .. tostring(h.proof) .. " | " .. line(h) .. " | bars " .. K.Streak(h))
    step(cs, S(3, "i", { n = 33 }))
    h = coach(cs)[1]
    check("after the 2nd", line(h) == "Last pull: you cast it 33 times (2 of 3)" and K.Streak(h) == 2, line(h))
    P.realPrint("    2nd good: " .. h.title .. " | " .. tostring(h.proof) .. " | " .. line(h) .. " | bars " .. K.Streak(h))
    step(cs, S(4, "a", { n = 36 }))
    h = coach(cs)[1]
    check("after the 3rd: fixed, said once", h and h.fixed and h.title == "Keep it up: Rising Sun Kick is fixed"
        and h.proof == "3 pulls in a row in top players' range" and UI.CoachAccent(h) == NS.T.green, h and h.title)
    P.realPrint("    3rd good: " .. h.title .. " | " .. tostring(h.proof) .. " | label " .. tostring(K.LabelFor(h, false)))
    step(cs, S(5, "i"))
    h = coach(cs)[1]
    check("and gone on the next pull", not (h and h.fixed) and not (h and h.id == "EXECUTION:cast:" .. SID))

    local cb = fresh()
    step(cb, S(1, "b", { fx = A, hd = A })); cb.cur.title, cb.cur.name = "Cast Rising Sun Kick more", "Rising Sun Kick"
    step(cb, S(2, "i"))
    step(cb, S(3, "b", { fx = A }))
    h = coach(cb, { below = { ROW } })[1]
    check("after a bad pull: the line says it, the proof isn't repeated", h and h.title == "Cast Rising Sun Kick more"
        and h.proof == nil and line(h) == "Last pull: you cast it 19 times; top players 30 or more" and K.Streak(h) == 0, line(h))
    P.realPrint("    bad: " .. h.title .. " | " .. tostring(h.proof) .. " | " .. line(h) .. " | bars " .. K.Streak(h))
    step(cb, S(4, "i", { why = "short" }))
    h = coach(cb)[1]
    check("a short pull says so", line(h) == "Last pull was too short to compare, so it doesn't count", line(h))
    step(cb, S(5, "i", { spec = "MONK-270" }))
    check("a pull on another spec says so", line(coach(cb)[1]) == "Last pull was on another spec, so it doesn't count")
    step(cb, S(6, "i", { hero = "Shado-Pan" }))
    check("a pull on another hero tree says so", line(coach(cb)[1]) == "Last pull was on another hero tree, so it doesn't count")
    check("not shown while you play another spec", not (coach(cb, { spec = "MONK-270" })[1] or {}).follow)
    check("not shown while you play another hero tree", not (coach(cb, { hero = "Shado-Pan" })[1] or {}).follow)

    local c5 = fresh()
    step(c5, S(1, "b", { fx = A, hd = A })); c5.cur.title, c5.cur.name = "Cast Rising Sun Kick more", "Rising Sun Kick"
    for i = 2, 6 do step(c5, S(i, "b", { fx = A, n = 19 })) end
    h = coach(c5, { below = { ROW } })[1]
    check("after 5 pulls with no change, and nothing else to give a turn: the same fix", h and h.title == "Cast Rising Sun Kick more"
        and line(h) == "Last pull: you cast it 19 times; top players 30 or more", line(h))
    P.realPrint("    5 unchanged: " .. h.title .. " | " .. tostring(h.proof) .. " | " .. line(h))

    -- tanks: cooldowns only. UPDATED task 12b part 3 (owner, Dec 22): a
    -- healer is shown a rung 4 fix only for a spell top players press
    -- whenever it's ready; this one has no range to say so
    local ch = fresh()
    step(ch, S(1, "b", { fx = A, hd = A }))
    check("a healer is never shown a rung 4 fix for a spell without a narrow range",
        not (coach(ch, { role = "HEALER" })[1] or {}).follow)
    -- a cooldown fix (rung 3) is followed in uses
    local cu = fresh()
    local C3 = "3:" .. SID
    step(cu, S(1, "b", { fx = C3, hd = C3 })); cu.cur.title, cu.cur.name = "Use Rising Sun Kick more", "Rising Sun Kick"
    step(cu, S(2, "i", { n = 3 }))
    h = coach(cu, { role = "HEALER" })[1]
    check("a healer's cooldown fix is followed, in uses", h and h.title == "Use Rising Sun Kick more"
        and line(h) == "Last pull: you used it 3 times (1 of 3)", line(h))
    -- talents resting
    local ct = fresh()
    for i = 1, 6 do step(ct, S(i, "i", { tm = 2 })) end
    local items = NS.CoachApplyFollow({ { id = "BUILD:talents", rung = 6, title = "Check 2 talents" } },
        { n = 1, done = {}, rested = {}, cast = ct }, {})
    check("resting talents are left out", #items == 0)
    -- they are back before the next night's first pull, while they can
    -- still be changed: 6 hours with no pull, nothing new pulled yet
    local realTime, savedLP = time, HindsightCharDB.lastPull
    local last = T0 + 6 * 600
    HindsightCharDB.lastPull = { savedAt = last }
    local function talentsAt(now)
        time = function(t) if t then return realTime(t) end return now end
        local its = NS.CoachApplyFollow({ { id = "BUILD:talents", rung = 6, title = "Check 2 talents" } },
            { n = 1, done = {}, rested = {}, cast = ct }, {})
        time = realTime
        return its
    end
    check("resting on the same night", #talentsAt(last + 600) == 0 and ct.talRest ~= nil)
    local back = talentsAt(last + L.NIGHT_GAP)
    check("6 hours without a pull, before any new pull: shown again",
        #back == 1 and back[1].rung == 6 and ct.talRest ~= nil)
    HindsightCharDB.lastPull = savedLP
end

print("10. in the window: Focus and Deep dive, the same card, and it fits")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    local head = NS.Coach()[1]
    local code = NS.CoachFixCode(head)
    check("the damage example leads with a casting fix (fixture sanity)", code ~= nil, head and head.title)
    -- the demo's own follow-up state, as DeathInputs reads it
    local _, rec = NS.SelectedDeathKey()
    local key = select(1, NS.SelectedDeathKey())
    local sizeKey = rec and rec.difficultyID and (tostring(key) .. "-" .. rec.difficultyID)
    check("the example has a boss and difficulty (fixture sanity)", sizeKey ~= nil)
    if code and sizeKey then
        local st = NS.CoachFollowState(sizeKey)
        local cs = NS.CoachCastState(st)
        local spec, hero = NS.CoachSplitBuild(NS.SelectedPull())
        cs.cur = { code = code, rung = head.rung, sid = head.spellID, dir = "more", spec = spec, hero = hero,
            since = 1, streak = 1, last = "bad", lastN = 19, lastLo = 30, title = head.title, name = head.name }
        local function card(view)
            HindsightCharDB.view = view
            P.draw("OVERVIEW")
            local c = view == "focus" and UI.coachParts.card or UI.content.deepCoach
            return c and plain(c.title.__text), c and c.follow.__shown and plain(c.follow.__text) or nil,
                NS.lastDraw and NS.lastDraw.height, UI.coachWords
        end
        local ft, ff, fh, fw = card("focus")
        HindsightCharDB.view = "deep"
        P.draw("OVERVIEW")
        local dc = UI.content.deepCoach
        check("Focus: the same title, with the line", ft == head.title and ff == "Last pull: you cast it 19 times; top players 30 or more", ff)
        -- UPDATED the Deep dive cleanup (owner, Dec 26): Coach Summary's
        -- Deep dive drops the FOR NEXT PULL box: Focus is the one place the
        -- card and its follow-up line are drawn, so Deep dive can't disagree
        check("Deep dive draws no second card", not (dc and dc.__shown and dc.title and dc.title.__shown),
            dc and dc.title and tostring(dc.title.__text))
        check("Focus fits (no scrolling)", fh and fh <= 830 - 88, fh)
        -- UPDATED task 12b (owner, Dec 22): Coach Summary allows 120 words (was 90)
        check("Focus stays at 120 words or under", fw and fw <= 120, fw)
        HindsightCharDB.view = "focus"
        P.draw("BUILD")
        local q = NS.CoachQuickWins()
        local qf = q.casting.fixes[1]
        check("Quick Wins' card carries the same line", qf and line(qf) == ff, qf and line(qf))
        local qh = NS.lastDraw and NS.lastDraw.height
        -- UPDATED task 12c (owner's brief, Dec 22): Quick Wins' word limit is
        -- Coach Summary's, 120 (was under 90)
        check("Quick Wins fits and stays at 120 words or under", qh and qh <= 830 - 88 and UI.coachWords <= 120,
            tostring(qh) .. " px, " .. tostring(UI.coachWords) .. " words")
        st.cast = nil
    end
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("11. what it adds to the saved file")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    local rot2 = NS.RotationDiff()
    local s = NS.CoachCastSummary(rot2, NS.SelectedPull(), T0)
    s.fx, s.hd, s.tm = A, A, 2
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
    check("the example's pull can be compared (fixture sanity)", s.cmp == true, s.why)
    -- as WoW writes SavedVariables: one key a line, tabs for depth
    local function sv(v, d)
        if type(v) == "string" then return string.format("%q", v) end
        if type(v) ~= "table" then return tostring(v) end
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        local out = { "{\n" }
        for _, k in ipairs(keys) do
            out[#out + 1] = string.rep("\t", d + 1) .. '["' .. tostring(k) .. '"] = ' .. sv(v[k], d + 1) .. ",\n"
        end
        out[#out + 1] = string.rep("\t", d) .. "}"
        return table.concat(out)
    end
    local one = #sv(s, 2) + 2
    local n = 0
    for _ in tostring(s.c):gmatch("[^,]+") do n = n + 1 end
    P.realPrint(("    one pull: %d bytes, %d abilities; 30 pulls on 10 bosses: %.0f KB"):format(one, n, one * 300 / 1024))
    check("30 pulls on 10 bosses stay under 300 KB", one * 300 < 300 * 1024, one * 300)
    -- the log keeps 30 a boss and difficulty
    HindsightCharDB.castLog = {}
    for i = 1, 45 do
        local log = HindsightCharDB.castLog["1-16"] or {}
        log[#log + 1] = S(i, "i")
        while #log > L.CAST_LOG do table.remove(log, 1) end
        HindsightCharDB.castLog["1-16"] = log
    end
    check("the log keeps the last " .. L.CAST_LOG, #HindsightCharDB.castLog["1-16"] == L.CAST_LOG
        and HindsightCharDB.castLog["1-16"][1].ts == T0 + 16 * 600)
end

print("12. after a pull in game: the summary is saved and the follow-up moves")
do
    -- outside the example; the same path MM_Core's EndPull takes
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    local rot3, p3 = NS.RotationDiff(), NS.SelectedPull()
    local _, rec = NS.SelectedDeathKey()
    -- a pull saved in game carries its encounter id; the example's doesn't
    p3.encounterID = p3.encounterID or (NS.SelectedEncounter() or {}).id
    local key = tostring(p3 and p3.encounterID) .. "-" .. tostring(p3 and p3.difficultyID)
    local realDemo = NS.DemoActive
    NS.DemoActive = function() return false end
    HindsightCharDB.castLog = {}
    local st = NS.CoachFollowState(key)
    st.cast = nil
    local okA, cs, s = pcall(NS.CoachAfterCasts, key)
    check("it runs", okA and cs ~= nil, tostring(cs))
    check("the pull's summary is saved", okA and HindsightCharDB.castLog[key] and #HindsightCharDB.castLog[key] == 1
        and HindsightCharDB.castLog[key][1] == s)
    check("the shown fix is followed from the next pull", okA and cs and cs.cur and cs.cur.code == NS.CoachFixCode(NS.Coach()[1])
        and cs.cur.title ~= nil, okA and cs and cs.cur and cs.cur.code)
    local ok2 = pcall(NS.CoachAfterCasts, "9999-16")
    check("another boss's key: no error, nothing compared", ok2 and HindsightCharDB.castLog["9999-16"][1].why == "none")
    check("the example is never recorded", (function() NS.DemoActive = realDemo; return NS.CoachAfterCasts(key) == nil end)())
    NS.DemoActive = realDemo
    st.cast = nil
    HindsightCharDB.castLog = nil
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
    local _ = rot3 and rec
end

P.done("harness_castfollow")
