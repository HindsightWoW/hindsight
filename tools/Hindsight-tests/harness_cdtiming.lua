-- harness_cdtiming.lua
--
-- WHEN YOU PRESS YOUR COOLDOWNS (release 2.0, task 12; LATER.md section 2,
-- part 8). The build saves, per spec and boss, the windows where 9 in 10
-- top players press a cooldown (prof.cdWindows, start -1 "before the
-- pull"), with the difficulty they came from. This harness covers:
--
--   1. the rows: early, on time, late, not used; nearest window, not use
--      number (a skipped first use); 10 s grace; closed after you died
--   2. a press before the pull: the before-pull list, a release with no
--      press before it (its time, or in an old pull only its count)
--   3. the coach line: wording, rung 3 after the uses fix and ahead of
--      talents, one line a pull (the earliest), never "early", only on
--      the windows' difficulty (a Heroic pull: the picture, no line)
--   4. the picture in Deep dive (task 12d's timeline): boxes, press
--      colours, "Not pressed", the line, windows after it left out, the
--      header's difficulty, no window and no row (one plain line, no
--      frame), a key (nothing)
--   5. Focus: under 90 words, no scroll, with the timing fix at the top
--   6. the follow-up (task 11), as for other cooldown fixes
--   7. "Depends on the fight": a spell with a kept window for this boss
--      and difficulty points to the picture and isn't counted (Dec 21)
--   8. a repeated fix (Dec 21): the proof counts from the 2nd pull in a
--      row; after 5, the next item leads for one pull, then it's back

local P = dofile("b_prelude.lua")
local NS, check, plain = P.NS, P.check, P.plain
local UI = NS.UI
local T = NS.T
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local STASIS, REL, REWIND, TD = 370537, 370564, 363534, 357170
local MYTHIC, HEROIC = 16, 15
local realTiming = NS.CooldownTiming
-- the client's names, which the stub doesn't have
local NAMES = { [STASIS] = "Stasis", [REWIND] = "Rewind", [TD] = "Time Dilation" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or realName(id) end
-- Preservation on 3420 (as the build keeps it) and Rewind on 3492
local WINDOWS = { { STASIS, -1, 9 }, { STASIS, 89, 109 }, { STASIS, 181, 209 } }
local PROF = { cdWindows = WINDOWS, cdWindowsDiff = "mythic" }
local function pull(o)
    o = o or {}
    local p = { castAt = {}, castID = {}, duration = o.duration or 300, diedAt = o.diedAt,
        difficultyID = o.diff or MYTHIC, specKey = "Evoker:Preservation", filtered = o.filtered,
        filtAt = o.filtAt, filtID = o.filtID, preAt = o.preAt, preID = o.preID, kind = o.kind }
    for _, c in ipairs(o.casts or {}) do
        p.castAt[#p.castAt + 1] = c[2]; p.castID[#p.castID + 1] = c[1]
    end
    return p
end
local function rowsOf(p, prof)
    local ct = realTiming(p, prof or PROF)
    local out = {}
    for _, r in ipairs(ct.rows) do out[#out + 1] = r end
    return out, ct
end
local function verdicts(rows)
    local t = {}
    for _, r in ipairs(rows) do t[#t + 1] = r.verdict end
    return table.concat(t, ",")
end

print("1. early, on time, late, not used; nearest window; 10 s grace; closed after you died")
do
    local rows = rowsOf(pull({ casts = { { STASIS, 4 }, { STASIS, 70 }, { STASIS, 225 } } }))
    check("on time, early, late", verdicts(rows) == "on time,early,late", verdicts(rows))
    check("each window keeps its own press", rows[1].t == 4 and rows[2].t == 70 and rows[3].t == 225)
    rows = rowsOf(pull({ casts = { { STASIS, 116 }, { STASIS, 190 } } }))
    check("a skipped first use: only that window is not used; 116 is the second's, 7 s after (grace)",
        verdicts(rows) == "not used,on time,on time", verdicts(rows))
    rows = rowsOf(pull({ casts = { { STASIS, 5 }, { STASIS, 119 } } }))
    check("10 s after the window: still on time", rows[2].verdict == "on time", rows[2].verdict)
    rows = rowsOf(pull({ casts = { { STASIS, 5 }, { STASIS, 120 } } }))
    check("11 s after: late", rows[2].verdict == "late", rows[2].verdict)
    local ct
    rows, ct = rowsOf(pull({ diedAt = 150, casts = { { STASIS, 5 } } }))
    check("you died at 2:30: the window closing at 3:29 isn't drawn", #rows == 2 and ct.stop == 150, #rows)
    check("the one that closed before is judged: not used", rows[2].verdict == "not used" and rows[2].judged)
    rows = rowsOf(pull({ diedAt = 115, casts = { { STASIS, 5 } } }))
    check("closed 6 s before you died: drawn, not judged", #rows == 2 and rows[2].drawn and not rows[2].judged)
    -- task 12 fixes: the row's verdict follows the coach's rule
    check("unpressed, and you died inside the grace: \"not judged\", never \"not used\"",
        rows[2].verdict == "not judged", rows[2].verdict)
    rows = rowsOf(pull({ casts = { { STASIS, 5 }, { STASIS, 118 }, { STASIS, 170 } } }))
    check("9 s after the window: on time to the coach, but not inside it", rows[2].verdict == "on time"
        and not rows[2].inside and rows[2].after == 9, rows[2].after)
    check("inside the window: inside", rows[1].inside and rows[1].after == nil)
    check("11 s before: early, 11 s before", rows[3].verdict == "early" and rows[3].before == 11
        and not rows[3].inside, rows[3].before)
end

print("2. a press before the pull")
do
    local rows = rowsOf(pull({ preAt = { -20 }, preID = { STASIS }, casts = { { STASIS, 95 } } }))
    check("the before-pull list: on time in the first window", rows[1].t == -20 and rows[1].verdict == "on time"
        and rows[2].t == 95, rows[1].t)
    rows = rowsOf(pull({ filtAt = { 14, 120 }, filtID = { REL, REL }, casts = { { STASIS, 95 } } }))
    check("a release at 0:14 with no press before it: a press before the pull", rows[1].t == -1
        and rows[1].verdict == "on time", rows[1].t)
    rows = rowsOf(pull({ filtAt = { 120 }, filtID = { REL }, casts = { { STASIS, 95 } } }))
    check("a release after its press: nothing added", rows[1].verdict == "not used" and rows[2].t == 95)
    rows = rowsOf(pull({ filtered = { [REL] = 2 }, casts = { { STASIS, 95 } } }))
    check("an old pull without the new lists: 2 releases, 1 press, so one before the pull",
        rows[1].t == -1 and rows[1].verdict == "on time" and rows[2].t == 95, rows[1].t)
    rows = rowsOf(pull({ filtered = { [REL] = 1 }, casts = { { STASIS, 95 } } }))
    check("an old pull, as many releases as presses: none added", rows[1].verdict == "not used")
    rows = rowsOf(pull({ casts = {} }))
    check("a pull with neither list and no release: not used", rows[1].verdict == "not used")
end

-- the coach, on inputs handed in
local function timingFor(p) return realTiming(p, PROF) end
local function coach(p, extra)
    local c = { role = "HEALER", unit = "pull", timing = timingFor(p), below = {} }
    for k, v in pairs(extra or {}) do c[k] = v end
    return NS.Coach(c)
end

print("3. the coach line")
do
    local items = coach(pull({ casts = { { STASIS, 5 }, { STASIS, 95 }, { STASIS, 211 } }, duration = 300 }))
    local it = items[1]
    -- 211 is inside the grace: on time; nothing to say
    check("on time everywhere: no timing line", not (it and it.timing), it and it.title)
    -- REWRITTEN (owner's Sunday review, item 1: late has a limit): a press
    -- more than 20 s after its window closed is never that window's, so the
    -- late press is now 3:47, 18 s after 3:29 (was 3:51, 22 s after)
    items = coach(pull({ casts = { { STASIS, 5 }, { STASIS, 95 }, { STASIS, 227 } }, duration = 300 }))
    it = items[1]
    check("late: the line", it and it.timing and it.rung == 3, it and it.title)
    check("its title", it and plain(it.title) == "You pressed Stasis at 3:47", it and it.title)
    check("its proof", it and plain(it.proof) == "Most top players press it between 3:01 and 3:29", it and it.proof)
    check("rung 3, Execution, compared with top players on Mythic", it and it.tab == "EXECUTION"
        and it.basis == "Top players on Mythic")
    check("8 words at most; two numbers at most", it and NS.CoachWords(it.title) <= 8
        and select(2, tostring(it.proof):gsub("%d[%d:]*", "")) <= 2)
    -- and the old press, 22 s after: past the limit, so not pressed
    items = coach(pull({ casts = { { STASIS, 5 }, { STASIS, 95 }, { STASIS, 231 } }, duration = 300 }))
    it = items[1]
    check("pressed 22 s after 3:29: \"You didn't press Stasis\"", it and it.timing
        and plain(it.title) == "You didn't press Stasis", it and it.title)
    items = coach(pull({ casts = { { STASIS, 95 } }, duration = 300 }))
    it = items[1]
    check("not used, before the pull: \"by 0:09\"", it and plain(it.title) == "You didn't press Stasis"
        and plain(it.proof) == "Most top players press it by 0:09", it and (it.title .. " / " .. tostring(it.proof)))
    items = coach(pull({ casts = { { STASIS, 5 } }, duration = 300 }))
    check("one line a pull: the earliest window (1:29 to 1:49)",
        #items >= 1 and plain(items[1].proof) == "Most top players press it between 1:29 and 1:49"
        and not (items[2] and items[2].timing), items[1] and items[1].proof)
    items = coach(pull({ casts = { { STASIS, 5 }, { STASIS, 40 }, { STASIS, 150 } }, duration = 300 }))
    check("early is never said", not (items[1] and items[1].timing and items[1].proof:find("1:29")))
    items = coach(pull({ casts = { { STASIS, 5 }, { STASIS, 118 }, { STASIS, 170 } }, duration = 300 }))
    check("9 s after and 11 s before: no line names either", not (items[1] and items[1].timing), items[1] and items[1].title)
    items = coach(pull({ diedAt = 218, casts = { { STASIS, 5 }, { STASIS, 95 } } }))
    check("unpressed, died 9 s after it closed: no line", not (items[1] and items[1].timing), items[1] and items[1].title)
    items = coach(pull({ diff = HEROIC, casts = {}, duration = 300 }))
    check("a Heroic pull against Mythic windows: no line", not (items[1] and items[1].timing))
    -- Rewind on Ula'tek (3492), the owner's wording
    local prof2 = { cdWindows = { { REWIND, 106, 110 } }, cdWindowsDiff = "mythic" }
    local c2 = { role = "HEALER", unit = "pull", timing = realTiming(pull({ casts = {}, duration = 200 }), prof2), below = {} }
    it = NS.Coach(c2)[1]
    check("\"Most top players press Rewind between 1:46 and 1:50. You didn't.\"", it
        and plain(it.title) == "You didn't press Rewind" and plain(it.proof) == "Most top players press it between 1:46 and 1:50",
        it and (it.title .. " / " .. tostring(it.proof)))
    -- the order: after rung 3's uses, ahead of rung 4 and talents
    local R = NS.COACH_RUNGS
    local r3, r4, r6 = R[3], R[4], R[6]
    R[3] = function() return { id = "EXECUTION:cooldown:1", rung = 3, title = "Use Stasis more", proof = "p",
        check = "c", basis = "b", tab = "EXECUTION", spellID = 1 } end
    R[4] = function() return { id = "EXECUTION:cast:2", rung = 4, title = "Cast Echo more", proof = "p",
        check = "c", basis = "b", tab = "EXECUTION", spellID = 2 } end
    R[6] = function() return { id = "BUILD:talents", rung = 6, title = "Check 2 talents", proof = "p",
        check = "c", basis = "b", tab = "BUILD" } end
    items = coach(pull({ casts = { { STASIS, 5 }, { STASIS, 95 }, { STASIS, 231 } }, duration = 300 }))
    check("after the uses fix, ahead of rung 4 and talents", items[1] and items[1].id == "EXECUTION:cooldown:1"
        and items[2] and items[2].timing and items[3] and items[3].rung == 4,
        (items[1] and items[1].id or "-") .. " / " .. (items[2] and items[2].id or "-") .. " / " .. (items[3] and items[3].id or "-"))
    R[3], R[4], R[6] = r3, r4, r6
end

print("4. the picture in Deep dive")
-- REWRITTEN task 12d (owner, Dec 26): the section is now the cooldown
-- timeline (one row per button, NS.CooldownTimeline), not one table row
-- per window, so these checks read its rows, boxes and presses. The rules
-- they pin are task 12's, unchanged: green only inside the window, amber
-- late, white early or after it inside the grace; "Not pressed" only when
-- judged; a window you died inside the grace of is never called missed;
-- windows after the line aren't drawn; the header names the windows'
-- difficulty; no window: one plain line; a key: nothing. The timeline's
-- own checks are in harness_cdtimeline.
local CT, TLP, TLPROF
NS.CooldownTiming = function() return CT end
local realTimeline = NS.CooldownTimeline
NS.CooldownTimeline = function() return TLP and realTimeline(TLP, TLPROF or PROF) or nil end
local function setPull(p, prof)
    TLP, TLPROF = p, prof or PROF
    CT = realTiming(p, TLPROF)
end
local function deepExec()
    HindsightCharDB.view = "deep"
    local scr = P.draw("EXECUTION")
    return UI.timingDrawn or {}, scr
end
local function row(d, id)
    for _, r in ipairs(d.rows or {}) do if r.id == id then return r end end
end
local function tones(r)
    local t = {}
    for _, x in ipairs(r and r.presses or {}) do t[#t + 1] = x.tone end
    return table.concat(t, ",")
end
pcall(SlashCmdList.HINDSIGHT, "demo healer")
do
    setPull(pull({ diedAt = 218, casts = { { STASIS, 5 }, { STASIS, 125 } } }))
    local d, scr = deepExec()
    local r = row(d, STASIS)
    -- UPDATED the Deep dive cleanup (owner, Dec 26): the timeline sits under
    -- section 1's question, which is its title now
    check("drawn: the title and the windows' difficulty", scr:find("\n" .. UI.DD_Q.cooldowns .. "\n", 1, true) ~= nil
        and d.header == "Boxes: top players on Mythic. Uses: yours, not compared on this pull.", d.header)
    check("one row for the spell, its three windows as boxes in time order", r and #r.windows == 3
        and r.windows[1].a == -1 and r.windows[2].a == 89 and r.windows[3].a == 181, r and #r.windows)
    check("before the pull: its box starts where the track does", r and r.windows[1].x[1] == d.track[1])
    check("on time: green; late: amber", tones(r) == "green,amber", tones(r))
    -- REWRITTEN (owner's Sunday review, item 2: a row with several windows
    -- gets a verdict covering each; the 3:29 one isn't judged): was "Late, 2:05"
    check("the row covers each window it judged: \"1 of 2: late 2:05, on time 0:05\" in amber",
        r and r.status == "1 of 2: late 2:05, on time 0:05" and r.statusTone == "gold", r and r.status)
    -- task 12's fix (owner's review of 3420, Dec 20), kept: this window
    -- closed at 3:29 and you died at 3:38, inside the 10 s grace, so it is
    -- not judged and never drawn missed
    check("closed 9 s before you died, unpressed: not missed", r and r.windows[3].verdict == "not judged"
        and not r.windows[3].missed)
    check("and no \"Not pressed\" on screen", not scr:find("Not pressed", 1, true))
    check("the line where you died, in coral, after every box", d.line and d.line.word == "Died 3:38"
        and d.line.colour == "coral" and r and r.windows[3].x[2] <= d.line.x, d.line and d.line.word)
    check("the on-time press sits inside its box", r and r.presses[1].x >= r.windows[1].x[1]
        and r.presses[1].x <= r.windows[1].x[2])
    setPull(pull({ diedAt = 150, casts = { { STASIS, 5 } } }))
    d = deepExec()
    r = row(d, STASIS)
    check("windows that closed after the line aren't drawn", r and #r.windows == 2, r and #r.windows)
    -- the window's end plus 10 s came before you died: missed, in amber
    -- REWRITTEN (item 2): was "Not pressed"
    check("missed: a dashed amber box, \"1 of 2: not pressed at 1:29, on time 0:05\"", r and r.windows[2].missed
        and r.status == "1 of 2: not pressed at 1:29, on time 0:05" and r.statusTone == "gold", r and r.status)
    setPull(pull({ casts = { { STASIS, 5 }, { STASIS, 70 } } }))
    d, scr = deepExec()
    r = row(d, STASIS)
    check("the pull ran on past the grace: the last box missed", r and r.windows[3].missed)
    -- REWRITTEN (item 2): the verdict covering each window (was "Not pressed")
    check("\"2 of 3: not pressed at 3:01, on time 0:05 and 1:10\" on screen, in amber", r
        and r.status == "2 of 3: not pressed at 3:01, on time 0:05 and 1:10"
        and scr:find(r.status, 1, true) ~= nil and r.statusTone == "gold", r and r.status)
    check("early: a white press", tones(r) == "green,white", tones(r))
    -- 3420: a press at 1:58 against 1:29 to 1:49
    local ONE = { cdWindows = { { STASIS, 89, 109 } }, cdWindowsDiff = "mythic" }
    setPull(pull({ casts = { { STASIS, 118 } } }), ONE)
    d = deepExec()
    r = row(d, STASIS)
    check("after the window, inside the grace: white, \"9 s after\", not \"On time\"",
        r and tones(r) == "white" and r.status == "9 s after" and r.statusTone == "text", r and r.status)
    check("and its press right of the box", r and r.presses[1].x > r.windows[1].x[2])
    setPull(pull({ casts = { { STASIS, 70 } } }), ONE)
    r = row(deepExec(), STASIS)
    check("early: \"19 s before\" in white", r and r.status == "19 s before" and tones(r) == "white", r and r.status)
    setPull(pull({ casts = { { STASIS, 95 } } }), ONE)
    r = row(deepExec(), STASIS)
    check("green and \"On time\" only inside the box", r and r.status == "On time, 1:35" and r.statusTone == "green"
        and tones(r) == "green", r and r.status)
    setPull(pull({ duration = 214, casts = {} }), { cdWindows = { { STASIS, 181, 209 } }, cdWindowsDiff = "mythic" })
    d = deepExec()
    r = row(d, STASIS)
    check("the pull ended inside the grace: \"The pull ended 5 s after it closed\", grey",
        r and r.status == "The pull ended 5 s after it closed" and r.statusTone == "muted", r and r.status)
    check("and its line in grey, \"Ended 3:34\"", d.line and d.line.word == "Ended 3:34" and d.line.colour == "grey",
        d.line and d.line.word)
    setPull(pull({ diff = HEROIC, casts = { { STASIS, 5 } } }))
    d = deepExec()
    check("a Heroic pull: the picture, named for Mythic", row(d, STASIS) and d.header == "Boxes: top players on Mythic. Uses: yours, not compared on this pull.")
    setPull(pull({ casts = {} }), { cdWindowsDiff = "mythic" })
    d, scr = deepExec()
    check("no kept window and no row: one plain line", d.none == UI.TIMING_NONE and scr:find(UI.TIMING_NONE, 1, true) ~= nil)
    check("and no empty frame: no title, no rows", not scr:find(UI.TIMING_TITLE, 1, true) and #(d.rows or {}) == 0)
    setPull(pull({ diedAt = 60, casts = { { STASIS, 5 } } }), { cdWindows = { { REWIND, 106, 110 } }, cdWindowsDiff = "mythic" })
    d, scr = deepExec()
    check("every window after you died: one plain line, no frame", d.none and d.none:find("You died at 1:00", 1, true)
        and not scr:find(UI.TIMING_TITLE, 1, true), d.none)
end
pcall(SlashCmdList.HINDSIGHT, "demo off")
pcall(SlashCmdList.HINDSIGHT, "demo healer key")
do
    setPull(pull({ casts = {} }))
    local d, scr = deepExec()
    check("a key: nothing drawn", not scr:find(UI.TIMING_TITLE, 1, true) and not scr:find(UI.TIMING_NONE, 1, true))
    check("and a key pull has no windows at all", realTiming(pull({ kind = "key" }), PROF) == nil)
    check("nor a timeline", realTimeline(pull({ kind = "key" }), PROF) == nil)
end
pcall(SlashCmdList.HINDSIGHT, "demo off")

print("5. Focus, with the timing fix at the top")
pcall(SlashCmdList.HINDSIGHT, "demo healer")
do
    local R = NS.COACH_RUNGS
    local saved = { R[1], R[2], R[3], R[5] }
    for _, k in ipairs({ 1, 2, 5 }) do R[k] = function() return nil end end
    R[3] = function() return nil end
    -- with the uses fix off, the timing fix leads
    local rTiming = NS.CoachTimingFix
    CT = realTiming(pull({ casts = { { STASIS, 5 } }, diedAt = 240 }), PROF)
    local head = (NS.Coach() or {})[1]
    check("the coach leads with it (fixture sanity)", head and head.timing, head and head.title)
    for _, view in ipairs({ "focus" }) do
        HindsightCharDB.view = view
        P.draw("OVERVIEW")
        -- UPDATED task 12b (owner, Dec 22): Coach Summary allows 120 words (was 90)
        check("Coach Summary: 120 words at most", (UI.coachWords or 999) <= 120, UI.coachWords)
        local h = NS.lastDraw and NS.lastDraw.height or 0
        check("Coach Summary: doesn't scroll (742 px)", h + 88 <= 830, h)
        P.draw("BUILD")
        local q = NS.CoachQuickWins()
        local has = false
        for _, f in ipairs(q.casting.fixes or {}) do has = has or (f.timing and true or false) end
        check("Quick Wins carries it with the cooldown fixes", has)
        local h2 = NS.lastDraw and NS.lastDraw.height or 0
        check("Quick Wins: doesn't scroll", h2 + 88 <= 830, h2)
    end
    R[1], R[2], R[3], R[5] = saved[1], saved[2], saved[3], saved[4]
    local _ = rTiming
end
pcall(SlashCmdList.HINDSIGHT, "demo off")
NS.CooldownTiming = realTiming

print("6. the follow-up, as for other cooldown fixes")
do
    local CODE = "3w:" .. STASIS
    local function S(i, w, o)
        o = o or {}
        return { ts = 1765000000 + i * 600, dur = 300, alive = 300, spec = "Evoker:Preservation", hero = "Chronowarden",
            why = o.why or "short", w = w, wdiff = o.wdiff, fx = o.fx, hd = o.hd, wl = o.wl }
    end
    local function step(cs, s) NS.CoachCastJudge(cs, s); NS.CoachCastRotate(cs, s); NS.CoachCastPick(cs, s); return cs end
    local item = { rung = 3, timing = true, spellID = STASIS }
    check("its own code, apart from the uses fix", NS.CoachFixCode(item) == CODE, NS.CoachFixCode(item))
    local cs = NS.CoachCastState({})
    step(cs, S(1, STASIS .. ":b", { fx = CODE, hd = CODE }))
    check("shown: followed, even on a pull too short for the casting comparison", cs.cur and cs.cur.code == CODE)
    step(cs, S(2, STASIS .. ":g"))
    check("on time: 1 of 3", cs.cur and cs.cur.streak == 1 and cs.cur.last == "good")
    step(cs, S(3, nil))
    check("no window closed in time: neither way", cs.cur and cs.cur.streak == 1 and cs.cur.last == "short")
    step(cs, S(4, nil, { wdiff = true }))
    check("another difficulty: neither way", cs.cur and cs.cur.streak == 1 and cs.cur.last == "diff")
    step(cs, S(5, STASIS .. ":b"))
    check("late again: back to 0", cs.cur and cs.cur.streak == 0 and cs.cur.last == "bad")
    step(cs, S(6, STASIS .. ":g")); step(cs, S(7, STASIS .. ":g")); step(cs, S(8, STASIS .. ":g"))
    check("three in a row: fixed, and done", cs.fixed and cs.fixed.code == CODE and cs.fixed.timing and cs.done[CODE] ~= nil)
    step(cs, S(9, STASIS .. ":g"))
    check("said once", cs.fixed == nil)
    step(cs, S(10, STASIS .. ":b", { fx = CODE, hd = CODE }))
    check("wrong again: it comes back", cs.done[CODE] == nil and cs.cur and cs.cur.code == CODE)
    -- the follow line, in Focus's words
    local K = UI.coachKit
    local line = K.FollowLine({ follow = { kind = "cast", timing = true, last = "good", streak = 2, of = 3 } })
    check("the follow line: \"Last pull: you pressed it when top players do (2 of 3)\"",
        plain(line) == "Last pull: you pressed it when top players do (2 of 3)", plain(line))
    -- REWRITTEN task 12c part 5 (owner, Dec 22): the line says what
    -- happened, never "late, or not at all"
    line = K.FollowLine({ follow = { kind = "cast", timing = true, last = "bad" } })
    check("not pressed: \"Last pull: not pressed\"", plain(line) == "Last pull: not pressed", plain(line))
    line = K.FollowLine({ follow = { kind = "cast", timing = true, last = "bad", lastAt = 125, lastLate = 14 } })
    check("late: \"Last pull: pressed at 2:05, 14 s late\"", plain(line) == "Last pull: pressed at 2:05, 14 s late", plain(line))
    -- the press read from that pull's summary, and only for a bad pull
    step(cs, S(11, STASIS .. ":b", { wl = STASIS .. ":125:14" }))
    check("a late pull's summary gives the press and how late", cs.cur and cs.cur.lastAt == 125 and cs.cur.lastLate == 14,
        cs.cur and tostring(cs.cur.lastAt))
    step(cs, S(12, STASIS .. ":b"))
    check("a pull where it wasn't pressed has none", cs.cur and cs.cur.lastAt == nil)
    step(cs, S(13, STASIS .. ":g", { wl = STASIS .. ":125:14" }))
    check("a good pull has none", cs.cur and cs.cur.lastAt == nil)
    -- the fixed card
    local okF, st = pcall(function()
        local s0 = { cast = { n = 1, done = {}, rested = {}, fixed = { code = CODE, sid = STASIS, rung = 3, name = "Stasis",
            pulls = 3, timing = true } }, n = 0, done = {}, rested = {} }
        return NS.CoachApplyFollow({}, s0, {})
    end)
    check("fixed: \"Keep it up: Stasis is fixed\"", okF and st[1] and plain(st[1].title) == "Keep it up: Stasis is fixed"
        and st[1].proof == "3 pulls in a row when top players press it", okF and st[1] and st[1].proof)
end

print("7b. the saved summary keeps a late press (task 12c part 5)")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    local p3 = NS.SelectedPull()
    p3.encounterID = p3.encounterID or (NS.SelectedEncounter() or {}).id
    local key = tostring(p3 and p3.encounterID) .. "-" .. tostring(p3 and p3.difficultyID)
    local realDemo, realCT = NS.DemoActive, NS.CooldownTiming
    NS.DemoActive = function() return false end
    NS.CooldownTiming = function()
        return { any = true, same = true, stop = 300, rows = {
            { id = STASIS, a = 150, b = 180, t = 200, verdict = "late", judged = true },
            { id = STASIS, a = 250, b = 260, verdict = "not used", judged = true },
            { id = 4242, a = 30, b = 40, verdict = "not used", judged = true } } }
    end
    HindsightCharDB.castLog = {}
    local okA, _, sm = pcall(NS.CoachAfterCasts, key)
    check("saved: the first window gone wrong, when it was late: press and seconds late",
        okA and sm and sm.wl == STASIS .. ":200:20", okA and sm and tostring(sm.wl) or tostring(_))
    NS.DemoActive, NS.CooldownTiming = realDemo, realCT
    HindsightCharDB.castLog = {}
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("8. a repeated fix: counted, and one pull for the next item after 5")
do
    local TS = 374968                                -- Time Spiral, on 3492
    local CODE = "3w:" .. TS
    local PROOF = "Most top players press it between 1:47 and 1:51"
    -- UPDATED Dec 22 (owner): two numbers at most, so a repeated fix's
    -- window says only its end: "3 pulls in a row. Most top players press it by 1:51."
    local BY = "Most top players press it by 1:51"
    local function S(i, w, o)
        o = o or {}
        return { ts = 1765000000 + i * 300, dur = 240, alive = 240, spec = "Evoker:Preservation", hero = "37",
            why = "short", w = w, fx = o.fx, hd = o.hd }
    end
    local cs = NS.CoachCastState({})
    local function step(s) NS.CoachCastJudge(cs, s); NS.CoachCastRotate(cs, s); NS.CoachCastPick(cs, s) end
    local DEATH = { id = "SURVIVAL:early:Mother's Wrath", rung = 5, cause = "Mother's Wrath", title = "Watch for Mother's Wrath",
        proof = "It killed you at 1:37 on the last pull", check = "c", basis = "Your own deaths", tab = "SURVIVAL" }
    local TAL = { id = "BUILD:talents", rung = 6, title = "Check 4 talents", proof = "p", check = "c", basis = "b", tab = "BUILD" }
    local function lead(found, st)
        st = st or { n = 0, done = {}, rested = {}, cast = cs }
        local out = NS.CoachApplyFollow(found or {}, st, { spec = "Evoker:Preservation", hero = "37", role = "HEALER" })
        return out[1], out
    end
    local bad = TS .. ":b"
    step(S(1, bad, { fx = CODE, hd = CODE }))
    cs.cur.title, cs.cur.name, cs.cur.proof = "You didn't press Time Spiral", "Time Spiral", PROOF
    local it = lead()
    check("the pull it is shown on: the proof as it was", it and it.proof == PROOF, it and it.proof)
    step(S(2, bad))
    it = lead()
    check("the 2nd pull in a row: \"2 pulls in a row. Most top players...\"",
        it and it.proof == "2 pulls in a row. " .. BY, it and it.proof)
    step(S(3, nil))
    it = lead()
    check("a pull that counts neither way leaves the count", it and it.proof == "2 pulls in a row. " .. BY, it and it.proof)
    step(S(4, bad))
    it = lead()
    check("\"3 pulls in a row. Most top players press it by 1:51\": two numbers at most",
        it and it.proof == "3 pulls in a row. " .. BY, it and it.proof)
    check("still at most 8 words in the title", it and NS.CoachWords(it.title) <= 8)
    step(S(5, bad)); step(S(6, bad))
    check("5 in a row: the next pull goes to the next item", cs.cur and cs.cur.bad == 5 and cs.cur.yield, cs.cur and cs.cur.bad)
    local out
    it, out = lead({ DEATH })
    check("the next item leads for one pull", it and it.id == DEATH.id and out[2] and out[2].timing and out[2].yielded,
        it and it.id)
    it = lead({ TAL }, { n = 0, done = {}, rested = {}, cast = cs })
    check("talents still not done but resting stay resting: nothing else, so it stays in front",
        (function() cs.talRest = 1; local a = lead({ TAL }); cs.talRest = nil; return a and a.timing end)())
    it = lead({})
    check("with no other item it stays in front", it and it.timing)
    -- the turn, when nothing else could take it: still owed
    local cs3 = NS.CoachCastState({})
    local function step3(s) NS.CoachCastJudge(cs3, s); NS.CoachCastRotate(cs3, s); NS.CoachCastPick(cs3, s) end
    step3(S(1, bad, { fx = CODE, hd = CODE }))
    for i = 2, 5 do step3(S(i, bad, { hd = CODE })) end
    check("5 in a row, and it still led (nothing else): the turn is owed", cs3.cur.yield and cs3.cur.pending)
    step3(S(6, bad, { hd = CODE }))
    check("so on the next pull the next item leads, if there is one", cs3.cur.yield and cs3.cur.bad == 6)
    step3(S(7, bad, { hd = "x" }))
    check("another item led after it: the turn is taken, none owed", cs3.cur.yield and not cs3.cur.pending)
    step3(S(8, bad, { hd = CODE }))
    check("and the pull after, it leads again", not cs3.cur.yield and not cs3.cur.pending)
    for i = 9, 11 do step3(S(i, bad, { hd = CODE })) end
    step3(S(12, TS .. ":g", { hd = CODE }))
    check("a good pull drops a turn still owed", not cs3.cur.yield and not cs3.cur.pending and cs3.cur.bad == 0)
    -- back to the first run: on pull 6 the next item led (hd isn't the fix)
    step(S(7, bad))
    it = lead({ DEATH })
    check("then the repeated fix leads again, still counted: 6 in a row", it and it.timing
        and it.proof == "6 pulls in a row. " .. BY and not cs.cur.yield, it and it.proof)
    for i = 8, 11 do step(S(i, bad)) end
    check("and the next item's turn again after 5 more (10 in a row)", cs.cur.bad == 10 and cs.cur.yield)
    step(S(12, TS .. ":g"))
    it = lead({ DEATH })
    -- UPDATED Dec 22 (owner): a pull where you did it is on track, in green,
    -- "Time Spiral on time", with the follow-up line under it
    check("a good pull: the count starts again", cs.cur.bad == 0 and not cs.cur.yield)
    check("and the card: \"Time Spiral on time\", on track, no \"You didn't press\"", it and it.timing
        and plain(it.title) == "Time Spiral on time" and it.onTrack and it.proof == nil, it and it.title)
    local K = UI.coachKit
    check("green, labelled ON TRACK", it and UI.CoachAccent(it) == T.green and K.LabelFor(it, false) == "ON TRACK",
        it and K.LabelFor(it, false))
    check("the follow-up line under it", it and plain(K.FollowLine(it)) == "Last pull: you pressed it when top players do (1 of 3)",
        it and plain(K.FollowLine(it)))
    local most = 0
    for i = 13, 17 do
        step(S(i, bad))
        local a = lead({})
        most = math.max(most, select(2, tostring(a and a.proof or ""):gsub("%d[%d:]*", "")))
    end
    check("every repeated proof: two numbers at most", most == 2, most)
    check("after a good pull, 5 in a row again: the next item's turn again", cs.cur.bad == 5 and cs.cur.yield)
    -- death fixes keep their own rules: a followed death fix stays first
    local st = { n = 3, done = {}, rested = {}, cast = cs,
        cur = { cause = "Mother's Wrath", item = DEATH, since = 1, streak = 1, last = "past" } }
    it = lead({ DEATH }, st)
    check("a followed death fix keeps its place in front", it and it.cause == "Mother's Wrath")
    -- a casting count fix (rung 3 uses) is counted the same way
    local cs2 = NS.CoachCastState({})
    local function C(i, g) return { ts = 1765000000 + i * 300, cmp = true, spec = "Evoker:Preservation", hero = "37",
        c = "1:0:2:" .. g, fx = "3:1", hd = (i == 1) and "3:1" or nil } end
    for i = 1, 3 do NS.CoachCastJudge(cs2, C(i, "b")); NS.CoachCastRotate(cs2, C(i, "b")); NS.CoachCastPick(cs2, C(i, "b")) end
    local o2 = NS.CoachApplyFollow({}, { n = 0, done = {}, rested = {}, cast = cs2 }, { spec = "Evoker:Preservation", hero = "37",
        role = "HEALER" })
    check("a uses fix: \"3 pulls in a row. Top players use it 2 or more times\"",
        o2[1] and o2[1].proof == "3 pulls in a row. Top players use it 2 or more times", o2[1] and o2[1].proof)
end

-- UPDATED the Deep dive cleanup (owner, Dec 26, addition A): a spell with
-- its own row on the cooldown timeline appears in no cast-rate list, not
-- even "Depends on the fight": the timeline is where it's judged. Was: the
-- row stayed in the fold, marked "Timed, see When you press".
print("7. \"Depends on the fight\": a timed spell is judged on the timeline only")
pcall(SlashCmdList.HINDSIGHT, "demo healer")
do
    HindsightCharDB.view = "deep"
    T.SetFold("dd.exec.notcompared", true)
    NS.CooldownTiming = function() return nil end
    if NS.InvalidateDiff then NS.InvalidateDiff("harness") end
    P.draw("EXECUTION")
    local function listed(id)
        local dd = UI.ddDrawn or {}
        for _, it in ipairs(dd.notCompared or {}) do if tonumber(it.id) == tonumber(id) then return it.tag end end
        for _, r in ipairs(dd.below or {}) do
            if tonumber(type(r) == "table" and r.id or r) == tonumber(id) then return "below" end
        end
        for _, r in ipairs((UI.execDrawn or {}).rows or {}) do
            if tonumber(r.id) == tonumber(id) and r.group ~= "timeline" then return r.group end
        end
    end
    local id, before = nil, #((UI.ddDrawn or {}).notCompared or {})
    for _, it in ipairs((UI.ddDrawn or {}).notCompared or {}) do
        if it.tag == "the fight decides" and it.id then id = id or it.id end
    end
    check("fixture: a \"the fight decides\" row with a spell id", id ~= nil and before > 0)
    local function ct(same) return { any = true, same = same, rows = { { id = tonumber(id or 0), a = 60, b = 80,
        verdict = "not used", judged = true } }, stop = 300,
        ids = { [tonumber(id or 0)] = true }, diffName = "Mythic" } end
    for _, same in ipairs({ true, false }) do
        NS.CooldownTiming = function() return ct(same) end
        if NS.InvalidateDiff then NS.InvalidateDiff("harness") end
        local scr = P.draw("EXECUTION")
        local where = (same and "on the windows' difficulty" or "on another difficulty")
        check(where .. ": the spell is in no cast-rate list", listed(id) == nil, listed(id))
        check(where .. ": the fold's count leaves it out", #((UI.ddDrawn or {}).notCompared or {}) == before - 1,
            before .. " -> " .. #((UI.ddDrawn or {}).notCompared or {}))
        check(where .. ": no \"Timed\" note", not scr:find(UI.EXEC_TIMED_NOTE, 1, true))
    end
    NS.CooldownTiming = realTiming
    if NS.InvalidateDiff then NS.InvalidateDiff("harness") end
end
pcall(SlashCmdList.HINDSIGHT, "demo off")

P.done("harness_cdtiming")
