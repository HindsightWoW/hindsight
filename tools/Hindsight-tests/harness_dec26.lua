-- harness_dec26.lua
--
-- The owner's in-game screenshots, Dec 26 (Ula'tek Mythic, Preservation),
-- on made-up pulls and data:
--   1. one list of top players' moments for a defensive (NS.TopDefMoments):
--      only inside your longest pull on this boss; under a death only a
--      moment at it or up to 15 s before it; the plan, the timeline's row
--      box and its top lane all read it
--   2. one plan line per window, from the windows the timeline shows
--      (NS.PlanWindows): a moment inside its spell's kept window is that
--      window; every plan line has its box or window on its own row; a
--      spell's window lands on its own row
--   3. Dream Breath on the timeline: Stasis's let-out Dream Breath (355941,
--      GameLists' storedRelease) is no row and no press, even where an
--      older build listed it; Casting's side is harness_dec26cast

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local SCALES, ZEPHYR, TD, REWIND, TIP, SPIRAL = 363916, 374227, 357170, 363534, 370553, 374968
local NAMES = { [SCALES] = "Obsidian Scales", [ZEPHYR] = "Zephyr", [TD] = "Time Dilation", [REWIND] = "Rewind",
    [TIP] = "Tip the Scales", [SPIRAL] = "Time Spiral" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or realName(id) end

local function pull(o)
    o = o or {}
    local p = { castAt = {}, castID = {}, duration = o.duration or 192, diedAt = o.diedAt, kind = "boss",
        difficultyID = 16, specKey = "Evoker:Preservation", role = "HEALER", encounterID = 3492,
        filtAt = o.filtAt, filtID = o.filtID }
    for _, c in ipairs(o.casts or {}) do
        p.castAt[#p.castAt + 1] = c[2]; p.castID[#p.castID + 1] = c[1]
    end
    return p
end
-- Ula'tek's numbers as the November build ships them, made up around them
local function prof()
    return {
        cdRows = { { SCALES, 27, "def" }, { REWIND, 180, "raid" }, { ZEPHYR, 132, "raid" }, { TD, 64, "ext" } },
        cdWindows = { { TD, 59, 88 }, { REWIND, 106, 110 } }, cdWindowsDiff = "mythic",
        defMoments = { [tostring(SCALES)] = { { 103, 80 }, { 131, 70 }, { 214, 100 }, { 581, 85 } },
            [tostring(ZEPHYR)] = { { 130, 65 } }, [tostring(TD)] = { { 85, 80 } } },
        defMomentsDiff = "mythic",
        phases = { ["1"] = { sec = 0 }, ["2"] = { sec = 174 } },
    }
end
local function clocks(ms)
    local t = {}
    for _, m in ipairs(ms or {}) do t[#t + 1] = NS.Clock(m.t) end
    return table.concat(t, " ")
end

-- ============================================================
print("1. one list of top players' moments for a defensive")
do
    local realLP, realDK = NS.LongestPullOnBoss, NS.SelectedDeathKey
    -- your longest pull on this boss, from the saved record
    NS.SelectedDeathKey = function() return "3492", { pulls = { { duration = 120 }, { dur = 278 }, { duration = 66 } } } end
    check("the longest pull: the record's longest", NS.LongestPullOnBoss(pull()) == 278, NS.LongestPullOnBoss(pull()))
    NS.SelectedDeathKey = function() return nil end
    check("no record: the pull's own length", NS.LongestPullOnBoss(pull()) == 192, NS.LongestPullOnBoss(pull()))
    NS.SelectedDeathKey = realDK

    NS.LongestPullOnBoss = function() return 278 end
    local p, pr = pull({ diedAt = 188 }), prof()
    local ms = NS.TopDefMoments(SCALES, p, pr)
    check("inside your longest pull (4:38): 1:43, 2:11, 3:34; never 9:41", clocks(ms) == "1:43 2:11 3:34", clocks(ms))
    check("under a death at 1:37: nothing (1:43 is after it)",
        NS.TopDefMoments(SCALES, p, pr, { death = 97 }) == nil, clocks(NS.TopDefMoments(SCALES, p, pr, { death = 97 })))
    check("under a death at 1:50: 1:43, 7 s before it",
        clocks(NS.TopDefMoments(SCALES, p, pr, { death = 110 })) == "1:43")
    check("under a death at 1:58: 1:43 is exactly 15 s before it",
        clocks(NS.TopDefMoments(SCALES, p, pr, { death = 118 })) == "1:43")
    check("under a death at 1:59: 16 s, nothing", NS.TopDefMoments(SCALES, p, pr, { death = 119 }) == nil)
    check("a death with no time: nothing under it", NS.TopDefMoments(SCALES, p, pr, { death = false }) == nil)
    check("a shorter longest pull (3:20): 3:34 goes too",
        clocks(NS.TopDefMoments(SCALES, p, pr, { reach = 200 })) == "1:43 2:11")

    -- the plan: Scales at the same moments, cut at the phase change (2:54)
    local plan = NS.NextPullPlan(p, pr)
    local scalesAt = {}
    for _, line in ipairs(plan and plan.lines or {}) do
        for _, id in ipairs(line.ids) do if id == SCALES then scalesAt[#scalesAt + 1] = line end end
    end
    check("the plan has Scales twice (3:34 is after the phase change)", #scalesAt == 2, #scalesAt)
    check("the plan never names 9:41", not table.concat(NS.PlanText(plan), " | "):find("9:41", 1, true),
        table.concat(NS.PlanText(plan), " | "))

    -- the timeline: the Scales row shows a box at each of those moments
    local tl = NS.CooldownTimeline(p, pr)
    local row
    for _, r in ipairs(tl.rows) do if r.id == SCALES then row = r end end
    local boxes = {}
    for _, b in ipairs(row and row.boxes or {}) do boxes[#boxes + 1] = NS.Clock(b.t) end
    check("the Scales row: a box at 1:43 and 2:11, the plan's moments", table.concat(boxes, " ") == "1:43 2:11",
        table.concat(boxes, " "))
    check("each box is the moment's 3 s either side", row and row.boxes and row.boxes[1].a == 100 and row.boxes[1].b == 106)
    -- REWRITTEN (owner's review of cd1916b): every row with a top-player
    -- box gets a verdict like the others. Scales pressed at neither box,
    -- both closed 10 s before the death at 3:08: "Not pressed", amber,
    -- each box "not used" (was: not judged, the row read its uses)
    check("judged: Scales unpressed at both boxes reads 'Not pressed', amber", row and row.status == "Not pressed"
        and row.statusTone == "gold", row and (tostring(row.status) .. " / " .. tostring(row.statusTone)))
    check("each Scales box is judged 'not used', with the spell ready", row and row.boxes and #row.boxes == 2
        and row.boxes[1].verdict == "not used" and row.boxes[2].verdict == "not used"
        and not row.boxes[1].recharging and not row.boxes[2].recharging)
    local lane = {}
    for _, m in ipairs(tl.moments) do
        for _, w in ipairs(m.who) do if w.id == SCALES then lane[#lane + 1] = NS.Clock(m.t) end end
    end
    check("the top lane: the same moments, to the death", table.concat(lane, " ") == "1:43 2:11", table.concat(lane, " "))
    NS.LongestPullOnBoss = function() return 120 end
    tl = NS.CooldownTimeline(p, pr)
    row = nil
    for _, r in ipairs(tl.rows) do if r.id == SCALES then row = r end end
    check("a longest pull of 2:00: one box, 1:43", row and row.boxes and #row.boxes == 1 and row.boxes[1].t == 103)
    -- on screen: the row's boxes are drawn
    NS.LongestPullOnBoss = function() return 278 end
    local realTL = NS.CooldownTimeline
    -- REWRITTEN (owner, Dec 27: Deep dive's cooldown answer counts by card
    -- 2's rule, a minute or more): Scales at the game's 90 s, as the game
    -- gave it on Ula'tek, so the answer still names its boxes. At the
    -- build's 27 s it is under a minute, so it isn't named (checked below).
    local scalesCd = 90
    NS.CooldownTimeline = function()
        local t = realTL(p, pr)
        for _, r in ipairs(t.rows or {}) do if r.id == SCALES then r.realCd = scalesCd end end
        return t
    end
    pcall(SlashCmdList.HINDSIGHT, "demo healer")
    HindsightCharDB.view = "deep"
    print = quiet; P.draw("EXECUTION"); print = P.realPrint
    local drawnRow
    for _, r in ipairs(NS.UI.timingDrawn and NS.UI.timingDrawn.rows or {}) do if r.id == SCALES then drawnRow = r end end
    local db = {}
    for _, b in ipairs(drawnRow and drawnRow.boxes or {}) do db[#db + 1] = NS.Clock(b.t) end
    check("the screen draws the Scales row's two boxes", table.concat(db, " ") == "1:43 2:11", table.concat(db, " "))
    check("each a box with a width", drawnRow and drawnRow.boxes[1] and drawnRow.boxes[1].x[2] > drawnRow.boxes[1].x[1])
    -- owner's review of cd1916b: unpressed, they draw as missed (dashed
    -- amber), and section 1's answer names them
    check("both Scales boxes draw as missed (dashed amber)", drawnRow and drawnRow.boxes[1] and drawnRow.boxes[1].missed
        and drawnRow.boxes[2] and drawnRow.boxes[2].missed)
    local s1 = (NS.UI.ddDrawn and NS.UI.ddDrawn.sections or {})[1]
    check("section 1's answer: \"You didn't press Obsidian Scales at 1:43 or 2:11.\"", s1 and tostring(s1.answer)
        :find("You didn't press Obsidian Scales at 1:43 or 2:11.", 1, true) ~= nil, s1 and s1.answer)
    scalesCd = 27
    print = quiet; P.draw("EXECUTION"); print = P.realPrint
    s1 = (NS.UI.ddDrawn and NS.UI.ddDrawn.sections or {})[1]
    check("at the build's 27 s, under a minute, the answer doesn't name it", s1 and tostring(s1.answer)
        :find("Obsidian Scales", 1, true) == nil, s1 and s1.answer)
    pcall(SlashCmdList.HINDSIGHT, "demo off")
    NS.CooldownTimeline = realTL
    NS.LongestPullOnBoss = realLP
end

-- ============================================================
-- OWNER'S REVIEW OF cd1916b, ITEM 9: every timeline row with a top-player
-- box gets a verdict like the others. Zephyr (132 s cooldown) has a box at
-- 2:10 (2:07 to 2:13); pressed at 0:51 it was still recharging then
print("1b. every box judged as a window is")
do
    local realLP = NS.LongestPullOnBoss
    NS.LongestPullOnBoss = function() return 278 end
    local function rowOf(tl, id) for _, r in ipairs(tl.rows) do if r.id == id then return r end end end
    local tl = NS.CooldownTimeline(pull({ diedAt = 188, casts = { { ZEPHYR, 51 } } }), prof())
    local z = rowOf(tl, ZEPHYR)
    check("Zephyr pressed at 0:51, recharging at its 2:10 box: \"Pressed at 0:51, recharging at 2:10\"",
        z and z.status == "Pressed at 0:51, recharging at 2:10" and z.statusTone == "gold", z and z.status)
    check("that box is not drawn as missed: its press came early", z and z.boxes and z.boxes[1].recharging == 51)
    -- pressed inside its box: on time, and the press is green
    tl = NS.CooldownTimeline(pull({ diedAt = 188, casts = { { ZEPHYR, 131 } } }), prof())
    z = rowOf(tl, ZEPHYR)
    check("Zephyr pressed at 2:11, inside its box: \"On time, 2:11\"", z and z.status == "On time, 2:11"
        and z.statusTone == "green", z and z.status)
    check("and its press is green", z and z.presses[1] and z.presses[1].tone == "green", z and z.presses[1] and z.presses[1].tone)
    -- late: 10 s or more after the box closed
    tl = NS.CooldownTimeline(pull({ diedAt = 188, casts = { { ZEPHYR, 150 } } }), prof())
    z = rowOf(tl, ZEPHYR)
    check("Zephyr pressed at 2:30, 17 s after its box: \"Late, 2:30\"", z and z.status == "Late, 2:30", z and z.status)
    -- never pressed, ready: "Not pressed", as a window
    tl = NS.CooldownTimeline(pull({ diedAt = 188 }), prof())
    z = rowOf(tl, ZEPHYR)
    check("Zephyr never pressed: \"Not pressed\"", z and z.status == "Not pressed" and z.boxes[1].verdict == "not used", z and z.status)
    -- a box the death came inside the grace of: not judged, as a window
    tl = NS.CooldownTimeline(pull({ diedAt = 138 }), prof())
    z = rowOf(tl, ZEPHYR)
    check("died at 2:18, 5 s after Zephyr's box closed: not judged", z and z.boxes and z.boxes[1].verdict == "not judged"
        and z.status == "You died 5 s after it closed", z and z.status)
    -- Scales (27 s here) pressed in its first box only: ready again at
    -- 2:07, so the second box (2:08 to 2:14) is the one that went wrong
    tl = NS.CooldownTimeline(pull({ diedAt = 188, casts = { { SCALES, 100 } } }), prof())
    local sc = rowOf(tl, SCALES)
    -- REWRITTEN (owner's Sunday review, item 2: a row with several windows
    -- gets a verdict covering each): was "Not pressed"
    check("Scales pressed at 1:40 only: \"1 of 2: not pressed at 2:11, on time 1:40\"", sc and sc.boxes[1].verdict == "on time"
        and sc.boxes[2].verdict == "not used" and not sc.boxes[2].recharging
        and sc.status == "1 of 2: not pressed at 2:11, on time 1:40", sc and sc.status)
    -- pressed at 1:44 it is still recharging at 2:08: said, not missed
    tl = NS.CooldownTimeline(pull({ diedAt = 188, casts = { { SCALES, 104 } } }), prof())
    sc = rowOf(tl, SCALES)
    -- REWRITTEN (item 2): both boxes said (was "Pressed at 1:44, recharging at 2:11")
    check("Scales pressed at 1:44, still recharging at 2:08: \"On time 1:44, recharging at 2:11\"",
        sc and sc.status == "On time 1:44, recharging at 2:11" and sc.boxes[2].recharging == 104, sc and sc.status)
    NS.LongestPullOnBoss = realLP
end

-- ============================================================
print("2. one plan line per window, from the timeline's windows")
do
    local realLP = NS.LongestPullOnBoss
    NS.LongestPullOnBoss = function() return 278 end
    local p, pr = pull({ diedAt = 188, casts = { { TD, 85 }, { REWIND, 106.8 } } }), prof()
    pr.cdWindows = { { TD, 59, 88 }, { REWIND, 106, 110 }, { SPIRAL, 107, 111 } }
    local text = table.concat(NS.PlanText(NS.NextPullPlan(p, pr)), " | ")
    -- RESTORED (owner, Dec 27, after 3b19d02): a raid movement cooldown
    -- with a window top players' 9 in 10 pass keeps its plan line
    -- (GameLists' byWindow); 3b19d02 had taken Time Spiral's out
    check("Time Dilation once: its window's start, not again at its moment inside it (1:25)",
        text == "0:59 Time Dilation | 1:43 Obsidian Scales | 1:46 Rewind | 1:47 Time Spiral | 2:10 Zephyr | 2:11 Obsidian Scales", text)
    -- follow-up 2 (owner): one number everywhere, from the one function.
    -- The plan joined presses within 3 s at the first one's time, so it
    -- said Obsidian Scales at 2:10 (Zephyr's) and Rewind at 1:43 (Scales')
    -- while the timeline and Stay Alive said 2:11 and 1:46. Every spell on
    -- a plan line is at its own time in NS.PlanWindows
    local plan2, wl = NS.NextPullPlan(p, pr), NS.PlanWindows(p, pr)
    local off = {}
    for _, line in ipairs(plan2 and plan2.lines or {}) do
        for _, id in ipairs(line.ids) do
            local hit = false
            for _, w in ipairs(wl or {}) do
                if w.id == id and NS.Clock(w.t) == NS.Clock(line.t) then hit = true end
            end
            if not hit then off[#off + 1] = tostring(id) .. "@" .. NS.Clock(line.t) end
        end
    end
    check("every plan spell at its own time in NS.PlanWindows", #off == 0, table.concat(off, " "))
    local sc = {}
    for _, m in ipairs(NS.TopDefMoments(SCALES, p, pr) or {}) do
        if m.t < (plan2.phaseAt or math.huge) then sc[#sc + 1] = NS.Clock(m.t) end
    end
    local pl = {}
    for _, line in ipairs(plan2.lines) do
        for _, id in ipairs(line.ids) do if id == SCALES then pl[#pl + 1] = NS.Clock(line.t) end end
    end
    check("Obsidian Scales: the plan's times are its moments before the phase change (1:43 2:11)",
        table.concat(pl, " ") == table.concat(sc, " ") and table.concat(pl, " ") == "1:43 2:11", table.concat(pl, " ") .. " / " .. table.concat(sc, " "))
    local list = NS.PlanWindows(p, pr)
    local tdMoments = 0
    for _, w in ipairs(list) do if w.id == TD and w.moment then tdMoments = tdMoments + 1 end end
    check("the shared list: Time Dilation's moment is its window", tdMoments == 0, tdMoments)
    -- every plan line's spells: a window or a box at that time on their row
    local tl = NS.CooldownTimeline(p, pr)
    local byId = {}
    for _, r in ipairs(tl.rows) do byId[r.id] = r end
    local missing = {}
    for _, w in ipairs(list) do
        if w.a >= 0 and w.t < 174 and w.b <= tl.stop then
            local r, found = byId[w.id], false
            for _, x in ipairs(r and r.windows or {}) do if x.a == w.a and x.b == w.b then found = true end end
            for _, x in ipairs(r and r.boxes or {}) do if x.t == w.t then found = true end end
            if not found then missing[#missing + 1] = NS.Clock(w.t) .. " " .. tostring(w.id) end
        end
    end
    check("every plan line shows on its row's timeline", #missing == 0, table.concat(missing, ", "))
    check("Time Dilation's row: one box, its window (no moment box)", byId[TD] and #byId[TD].windows == 1
        and not byId[TD].boxes, byId[TD] and byId[TD].boxes and #byId[TD].boxes)
    -- a moment outside its spell's window is a line and a box of its own
    pr.defMoments[tostring(TD)] = { { 85, 80 }, { 160, 70 } }
    text = table.concat(NS.PlanText(NS.NextPullPlan(p, pr)), " | ")
    check("a Time Dilation moment outside its window (2:40): its own line", text:find("2:40 Time Dilation", 1, true) ~= nil, text)
    tl = NS.CooldownTimeline(p, pr)
    for _, r in ipairs(tl.rows) do byId[r.id] = r end
    check("and its own box on Time Dilation's row", byId[TD].boxes and #byId[TD].boxes == 1 and byId[TD].boxes[1].t == 160)
    -- a spell's kept window lands on its own row, never on another's
    pr.cdRows[#pr.cdRows + 1] = { TIP, 118, "heal" }
    pr.cdWindows[#pr.cdWindows + 1] = { TIP, 31, 61 }
    tl = NS.CooldownTimeline(pull({ diedAt = 188, casts = { { TIP, 40 } } }), pr)
    byId = {}
    for _, r in ipairs(tl.rows) do byId[r.id] = r end
    check("Tip the Scales' window (0:31 to 1:01) is on Tip the Scales' row", byId[TIP] and #byId[TIP].windows == 1
        and byId[TIP].windows[1].a == 31)
    check("and Time Dilation's row keeps its own one", byId[TD] and #byId[TD].windows == 1 and byId[TD].windows[1].a == 59)
    text = table.concat(NS.PlanText(NS.NextPullPlan(p, pr)), " | ")
    check("the plan: a line for each", text:find("0:31 Tip the Scales", 1, true) and text:find("0:59 Time Dilation", 1, true), text)
    NS.LongestPullOnBoss = realLP
end

-- ============================================================
print("3. Dream Breath on the timeline")
do
    local LETOUT, STASIS, REL = 355941, 370537, 370564
    check("GameLists: 355941 is let out by Stasis's release", NS.GameLists.storedRelease[LETOUT] == REL)
    local pr = prof()
    -- as the November build listed it, before screenshot fix 3
    table.insert(pr.cdRows, 1, { LETOUT, 80, "heal" })
    table.insert(pr.cdRows, 2, { STASIS, 91, "heal" })
    local p = pull({ diedAt = 188, casts = { { STASIS, 4.2 }, { 355936, 5.4 }, { 355936, 6.5 }, { STASIS, 99.3 } },
        filtAt = { 36.4, 36.4, 36.8, 120.5, 120.5, 121.0 }, filtID = { REL, LETOUT, LETOUT, REL, LETOUT, LETOUT } })
    local tl = NS.CooldownTimeline(p, pr)
    local let, st
    for _, r in ipairs(tl.rows) do
        if r.id == LETOUT then let = r end
        if r.id == STASIS then st = r end
    end
    check("no row for the let-out Dream Breath (it said \"4 uses\")", let == nil)
    check("Stasis keeps its row and its 2 presses", st and st.uses == 2, st and st.uses)
end

NS.SpellName = realName
P.done("harness_dec26")
