-- harness_cdtimeline.lua
--
-- THE COOLDOWN TIMELINE (PLAN-2.0 task 12d). Deep dive's "When you press
-- your cooldowns" draws one row per button the build lists (prof.cdRows,
-- tools/cdrows.py: { spell id, measured cooldown s, kind[, active s] }),
-- task 12's kept windows on their rows, and the defensives' big-hit
-- moments in a lane on top. This harness covers:
--
--   1. the rows: the build's, a window's spell it lacks, what is left out
--      (a release, can't be pressed, a spell you don't have), the order
--   2. the presses: a mark and the recharge without an active time; a
--      solid bar then the recharge with one; both stop at the next press
--      and at the line; no cooldown, only the mark; a press before the pull
--   3. the status column: uses, "Ready all pull", a tank's uptime
--   4. the top lane: moments merged within 3 s, its difficulty, the line;
--      a tank's check or "!" only from active times (follow-up 2): a
--      solid bar over it, "!" when every guard row has one and none does
--   5. the screen: legend, line words, the note while no row has an active
--      time and none once one has (no code change), stripes, axis, marks
--   6. a tank's uptime from the bars (NS.TankUptime, Dec 26): refreshes,
--      a press before the pull, the death, no active time, saved figures
--   7. one button, two ids (GameLists' sameButton, follow-up 3): Shield
--      Charge's 385954 on 385952's row
--   8. a tank's defensive and mitigation rows with boxes: the box's
--      verdict and the uptime (owner's follow-up to f328f9c)

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local STASIS, REL, REWIND, TD, SCALES, ZEPHYR, BRONZE = 370537, 370564, 363534, 357170, 363916, 374227, 381748
local DREAM, TIP = 355941, 370553
local MYTHIC, HEROIC = 16, 15
local NAMES = { [STASIS] = "Stasis", [REWIND] = "Rewind", [TD] = "Time Dilation", [SCALES] = "Obsidian Scales",
    [ZEPHYR] = "Zephyr", [DREAM] = "Dream Breath", [TIP] = "Tip the Scales" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or realName(id) end

local function pull(o)
    o = o or {}
    local p = { castAt = {}, castID = {}, duration = o.duration or 300, diedAt = o.diedAt, kill = o.kill,
        difficultyID = o.diff or MYTHIC, specKey = "Evoker:Preservation", role = o.role or "HEALER",
        filtAt = o.filtAt, filtID = o.filtID, preAt = o.preAt, preID = o.preID, kind = o.kind }
    for _, c in ipairs(o.casts or {}) do
        p.castAt[#p.castAt + 1] = c[2]; p.castID[#p.castID + 1] = c[1]
    end
    return p
end
-- Preservation's rows as the November build ships them, plus a release
-- and one that can't be pressed (neither should show)
local ROWS = { { DREAM, 80, "heal" }, { STASIS, 91, "heal" }, { TIP, 118, "heal" }, { REL, 81, "heal" },
    { SCALES, 27, "def" }, { REWIND, 180, "raid" }, { ZEPHYR, 132, "raid" }, { TD, 64, "ext" },
    { BRONZE, 60, "heal" } }
local function prof(o)
    o = o or {}
    return { cdRows = o.rows or ROWS, cdWindows = o.windows, cdWindowsDiff = "mythic",
        defMoments = o.moments, defMomentsDiff = o.mdiff or "mythic" }
end
local TL = NS.CooldownTimeline
local function ids(tl)
    local t = {}
    for _, r in ipairs(tl.rows) do t[#t + 1] = tostring(r.id) end
    return table.concat(t, ",")
end
local function rowOf(tl, id)
    for _, r in ipairs(tl.rows) do if r.id == id then return r end end
end

print("1. the rows")
do
    local tl = TL(pull({ casts = { { STASIS, 30 } } }), prof())
    -- screenshot fix 3 (Dec 26): Dream Breath's 355941, the first row of the
    -- November build, is Stasis letting out a Dream Breath already pressed
    -- (GameLists' storedRelease), so it is no row now (this check listed it)
    check("the build's rows, in the spec file's kind order", ids(tl) == table.concat({ STASIS, TIP, SCALES,
        REWIND, ZEPHYR, TD }, ","), ids(tl))
    check("a stored press let out later isn't a row (Dream Breath's 355941)", not rowOf(tl, DREAM))
    check("a release isn't a row: drawn as its press", not rowOf(tl, REL))
    check("one that can't be pressed isn't a row (cantPress)", not rowOf(tl, BRONZE))
    tl = TL(pull({ casts = {} }), prof({ windows = { { REWIND, 106, 110 }, { STASIS, 89, 109 }, { 999111, 30, 40 } } }))
    check("rows with a kept window first, by their first window", ids(tl):find("^999111," .. STASIS .. "," .. REWIND .. ",") ~= nil, ids(tl))
    check("a window's spell the build lacks still gets its row", rowOf(tl, 999111) ~= nil)
    tl = TL(pull({ diedAt = 60, casts = {} }), prof({ rows = {}, windows = { { 999111, 30, 40 }, { 999333, 100, 110 } } }))
    check("but not one whose windows all close after the line", rowOf(tl, 999111) ~= nil and not rowOf(tl, 999333))
    local real = NS.RefSpellKnown
    NS.RefSpellKnown = function(id) return id ~= ZEPHYR and id ~= TD end
    tl = TL(pull({ casts = { { TD, 50 } } }), prof())
    check("a spell you don't have, unpressed: no row", not rowOf(tl, ZEPHYR))
    check("one you pressed: a row, known or not", rowOf(tl, TD) ~= nil)
    NS.RefSpellKnown = real
    tl = TL(pull({ role = "TANK", casts = {} }), prof({ rows = { { 107574, 49, "long" }, { 871, 25, "def" }, { 2565, 6, "mit" } } }))
    check("a tank's rows: mitigation first, as the tank board", ids(tl) == "2565,871,107574", ids(tl))
    tl = TL(pull({ casts = {} }), { cdWindowsDiff = "mythic" })
    check("no rows in the data and no window: no rows", #tl.rows == 0)
    check("a key: nothing", TL(pull({ kind = "key" }), prof()) == nil)
end

print("2. the presses")
do
    local tl = TL(pull({ casts = { { STASIS, 30 }, { STASIS, 100 }, { REWIND, 250 }, { SCALES, 290 } } }), prof())
    local s = rowOf(tl, STASIS)
    check("no active time: no solid bar", s.presses[1].a1 == nil and s.presses[2].a1 == nil)
    check("the recharge stops at the next press (100 s, not 30 + 91)", s.presses[1].r1 == 100, s.presses[1].r1)
    check("and runs its measured cooldown otherwise (100 + 91)", s.presses[2].r1 == 191, s.presses[2].r1)
    check("it stops at the line: Rewind at 4:10 recharges to 5:00", rowOf(tl, REWIND).presses[1].r1 == 300)
    check("a press at 4:50 recharges to the line too", rowOf(tl, SCALES).presses[1].r1 == 300)
    local rows = { { STASIS, 91, "heal", 8 }, { SCALES, 27, "def", 12 }, { 999222, 0, "burst" } }
    tl = TL(pull({ diedAt = 104, casts = { { STASIS, 30 }, { STASIS, 35 }, { SCALES, 100 }, { 999222, 40 }, { STASIS, 200 } } }),
        prof({ rows = rows }))
    s = rowOf(tl, STASIS)
    check("an active time: a solid bar for it (30 to 38)... cut by the next press at 35", s.presses[1].a1 == 35, s.presses[1].a1)
    check("then the stripes, which start where it ends", s.presses[1].r1 == 35)
    check("the second: active 35 to 43, recharge to the line at 1:44", s.presses[2].a1 == 43 and s.presses[2].r1 == 104,
        s.presses[2].a1 .. " " .. tostring(s.presses[2].r1))
    check("presses after you died aren't drawn", #s.presses == 2, #s.presses)
    check("a solid bar stops at the line", rowOf(tl, SCALES).presses[1].a1 == 104)
    local b = rowOf(tl, 999222)
    check("no measured cooldown: only the mark", b.presses[1].a1 == nil and b.presses[1].r1 == nil)
    check("anyActive when one row has an active time", tl.anyActive == true)
    -- Stasis pressed before the pull: a release with no press before it
    tl = TL(pull({ casts = {}, filtAt = { 14 }, filtID = { REL } }), prof())
    s = rowOf(tl, STASIS)
    check("a release with no press before it: a press before the pull", s.presses[1] and s.presses[1].t < 0)
    check("its recharge runs from it, drawn from 0:00", s.presses[1].r1 and s.presses[1].r1 > 0, s.presses[1] and s.presses[1].r1)
    -- set aside by the client (filtAt), as the casts table counts them (owner,
    -- Dec 23). This used Dream Breath's 355941, no row since screenshot fix
    -- 3; a made-up set-aside spell keeps the rule checked
    local SETASIDE = 999222
    local rows2 = { { SETASIDE, 80, "heal" } }
    for _, e in ipairs(ROWS) do rows2[#rows2 + 1] = e end
    tl = TL(pull({ casts = { { SETASIDE, 100 } }, filtAt = { 20, 60 }, filtID = { SETASIDE, REL } }), prof({ rows = rows2 }))
    local dr = rowOf(tl, SETASIDE)
    check("a press set aside as not pressable is drawn, in time order", dr.uses == 2 and dr.presses[1].t == 20
        and dr.presses[2].t == 100, dr.uses)
    check("a release set aside isn't drawn twice: Stasis has its one press before the pull", #rowOf(tl, STASIS).presses == 1)
end

print("3. the status column")
do
    local tl = TL(pull({ casts = { { TD, 20 }, { TD, 120 }, { REWIND, 80 } } }), prof())
    check("2 uses", rowOf(tl, TD).status == "2 uses" and rowOf(tl, TD).statusTone == "text2", rowOf(tl, TD).status)
    check("1 use", rowOf(tl, REWIND).status == "1 use")
    check("none: \"Ready all pull\", in grey", rowOf(tl, SCALES).status == "Ready all pull" and rowOf(tl, SCALES).statusTone == "muted")
    local rows = { { 2565, 6, "mit", 6 }, { 871, 25, "def" } }
    tl = TL(pull({ role = "TANK", duration = 100, casts = { { 2565, 0 }, { 2565, 10 }, { 2565, 20 }, { 2565, 97 } } }), prof({ rows = rows }))
    check("a tank's mitigation button with an active time: its uptime, \"21% up\"", rowOf(tl, 2565).status == "21% up",
        rowOf(tl, 2565).status)
    tl = TL(pull({ role = "TANK", duration = 100, casts = { { 2565, 0 } } }), prof({ rows = { { 2565, 6, "mit" } } }))
    check("with no active time: its uses", rowOf(tl, 2565).status == "1 use")
end

print("4. the top lane")
do
    local M = { [tostring(SCALES)] = { { 130, 85 }, { 213, 100 } }, [tostring(ZEPHYR)] = { { 132, 60 } },
        [tostring(REWIND)] = { { 107, 95 } }, [tostring(TD)] = { { 284, 75 } } }
    local tl = TL(pull({ diedAt = 280, casts = {} }), prof({ moments = M }))
    local ts = {}
    for _, m in ipairs(tl.moments) do ts[#ts + 1] = m.t end
    check("every defensive's moments, those within 3 s as one, up to the line", table.concat(ts, ",") == "107,130,213",
        table.concat(ts, ","))
    check("a merged moment keeps both, the most pressed first", #tl.moments[2].who == 2 and tl.moments[2].who[1].id == SCALES)
    check("not a tank: no check or \"!\"", tl.moments[1].up == nil)
    tl = TL(pull({ diff = HEROIC, casts = {} }), prof({ moments = M }))
    check("another difficulty: no lane", #tl.moments == 0)
    -- a tank: something up, or nothing
    local rows = { { 2565, 6, "mit" }, { 871, 25, "def" }, { 107574, 49, "long" } }
    local TM = { ["871"] = { { 60, 90 }, { 120, 80 }, { 200, 70 } } }
    tl = TL(pull({ role = "TANK", casts = { { 2565, 58 }, { 107574, 120 }, { 871, 197.5 } } }), prof({ rows = rows, moments = TM }))
    local up = {}
    for _, m in ipairs(tl.moments) do up[#up + 1] = tostring(m.up) end
    -- REWRITTEN task 12d follow-up 2 (owner, Dec 26): "a press within 3 s"
    -- gave almost every hit a check for a tank pressing Shield Block every
    -- few seconds, a meaningless check. With no active times: no check and
    -- no "!", the marks only.
    check("no active times: no check and no \"!\" on any moment", table.concat(up, ",") == "nil,nil,nil",
        table.concat(up, ","))
    check("the marks stay, with who presses what", #tl.moments == 3 and #tl.moments[1].who == 1)
    tl = TL(pull({ role = "TANK", casts = { { 2565, 58 }, { 871, 197.5 } } }),
        prof({ rows = { { 2565, 6, "mit", 6 }, { 871, 25, "def" } }, moments = TM }))
    up = {}
    for _, m in ipairs(tl.moments) do up[#up + 1] = tostring(m.up) end
    check("one guard timed: a check where its bar covers it (58 to 64 covers 1:00), else nothing, never \"!\"",
        table.concat(up, ",") == "true,nil,nil", table.concat(up, ","))
    rows = { { 2565, 6, "mit", 6 }, { 871, 25, "def", 8 } }
    tl = TL(pull({ role = "TANK", casts = { { 2565, 55 }, { 871, 112 }, { 2565, 205 } } }), prof({ rows = rows, moments = TM }))
    up = {}
    for _, m in ipairs(tl.moments) do up[#up + 1] = tostring(m.up) end
    check("active times: a solid bar over the moment (55 to 61 covers 1:00; 112 to 120 covers 2:00; 3:25 is after 3:20)",
        table.concat(up, ",") == "true,true,false", table.concat(up, ","))
end

print("5. the screen")
local TLP, TLPROF
NS.CooldownTimeline = function() return TLP and TL(TLP, TLPROF) or nil end
local function deep(p, pr)
    TLP, TLPROF = p, pr
    HindsightCharDB.view = "deep"
    local scr = P.draw("EXECUTION")
    return UI.timingDrawn or {}, scr
end
local function rowD(d, id)
    for _, r in ipairs(d.rows or {}) do if r.id == id then return r end end
end
pcall(SlashCmdList.HINDSIGHT, "demo healer")
do
    local M = { [tostring(SCALES)] = { { 130, 85 } } }
    local d, scr = deep(pull({ diedAt = 188, casts = { { STASIS, 30 }, { STASIS, 125 }, { TD, 85 } } }),
        prof({ moments = M, windows = { { TD, 59, 88 }, { STASIS, 181, 186 } } }))
    check("the legend: active, recharging, the windows, missed", table.concat(d.legend or {}, "|")
        == "active|recharging|when 9 in 10 top players press it|missed", table.concat(d.legend or {}, "|"))
    -- 6, was 7: Dream Breath's 355941 is no row (screenshot fix 3)
    check("one row a button", #(d.rows or {}) == 6, #(d.rows or {}))
    check("the death line: \"Died 3:08\", coral", d.line and d.line.word == "Died 3:08" and d.line.colour == "coral")
    check("the line at the track's right end", d.line and d.track and math.abs(d.line.x - d.track[2]) <= 1)
    local s = rowD(d, STASIS)
    check("no active time: a mark, then the stripes from it", s and s.presses[1].mark and s.presses[1].stripe
        and s.presses[1].stripe[1] == s.presses[1].x + UI.TIMELINE_LAYOUT.mark, s and s.presses[1].stripe and s.presses[1].stripe[1])
    -- UPDATED the Deep dive cleanup (owner, Dec 26): no paragraphs on the
    -- page; the note is in section 1's "?" help, word for word
    local h1 = table.concat((((UI.ddDrawn or {}).sections or {})[1] or {}).help or {}, "\n")
    check("the note: active time arrives with the next data update", d.note == UI.TIMELINE_NOTE
        and h1:find("Active time arrives with the next data update.", 1, true) ~= nil
        and scr:find("Active time arrives with the next data update.", 1, true) == nil)
    -- REWRITTEN (follow-up 3 to the Deep dive cleanup, Dec 26): the lane's
    -- marks are when most top players press a defensive (bighits.py), not
    -- your pull's hits, so it says so; Stay Alive's strip uses the same words
    check("the top lane, \"Top players' defensives\"", #(d.moments or {}) == 1
        and NS.UI.DEF_LANE == "Top players' defensives" and scr:find("Top players' defensives", 1, true) ~= nil
        and not scr:find("BIG HITS", 1, true))
    check("the axis, every minute, up to the line", table.concat(d.axis or {}, ",") == "0:00,1:00,2:00,3:00",
        table.concat(d.axis or {}, ","))
    check("a window: a blue box on its row", rowD(d, TD) and #rowD(d, TD).windows == 1 and not rowD(d, TD).windows[1].missed)
    check("the status column on screen", scr:find("On time, 1:25", 1, true) ~= nil)
    -- durations arrive: the same code draws the solid bar and drops the note
    local rows = {}
    for _, r in ipairs(ROWS) do rows[#rows + 1] = { r[1], r[2], r[3], (r[1] == STASIS) and 8 or nil } end
    d, scr = deep(pull({ diedAt = 188, casts = { { STASIS, 30 } } }), prof({ rows = rows }))
    s = rowD(d, STASIS)
    check("with an active time: a solid bar, then the stripes where it ends", s and s.presses[1].solid
        and s.presses[1].stripe and s.presses[1].stripe[1] == s.presses[1].solid[2], s and s.presses[1].solid)
    check("and no note", d.note == nil and not scr:find("Active time arrives", 1, true))
    d = deep(pull({ duration = 240, kill = true, casts = {} }), prof())
    check("a kill: \"Kill 4:00\", green", d.line and d.line.word == "Kill 4:00" and d.line.colour == "green", d.line and d.line.word)
    check("no lane without moments", #(d.moments or {}) == 0)
    d = deep(pull({ duration = 240, kill = false, casts = {} }), prof())
    check("a wipe you lived through: \"Ended 4:00\", grey", d.line and d.line.word == "Ended 4:00" and d.line.colour == "grey")
    d = deep(pull({ duration = 600, casts = {} }), prof())
    check("past eight minutes the axis steps two", table.concat(d.axis or {}, ",") == "0:00,2:00,4:00,6:00,8:00,10:00",
        table.concat(d.axis or {}, ","))
    -- a tank: the check and the "!"
    local TM = { ["871"] = { { 60, 90 }, { 120, 80 } } }
    -- UPDATED task 12d follow-up 2: the row has its active time (8 s), so
    -- 59 to 67 covers 1:00 and 2:00 is "!"; without one, marks only
    d = deep(pull({ role = "TANK", casts = { { 871, 59 } } }), prof({ rows = { { 871, 25, "def", 8 } }, moments = TM }))
    check("a tank's lane: a check, then \"!\"", d.moments and d.moments[1] and d.moments[1].mark == "check"
        and d.moments[2] and d.moments[2].mark == "!", d.moments and d.moments[1] and d.moments[1].mark)
    d = deep(pull({ role = "TANK", casts = { { 871, 59 } } }), prof({ rows = { { 871, 25, "def" } }, moments = TM }))
    check("no active time: both marks drawn, neither a check nor \"!\"", d.moments and #d.moments == 2
        and d.moments[1].mark == nil and d.moments[2].mark == nil, d.moments and #d.moments)
    -- the stripe's art: a white tile the art check knows
    check("the stripe tile is one of the addon's images", NS.T.ART.stripe == "stripe.tga")
end
pcall(SlashCmdList.HINDSIGHT, "demo off")

-- 6. A TANK'S UPTIME FROM THE BARS (owner's test, Dec 26): in combat the
-- game lists none of your buffs, so NS.TankUptime works it out from the
-- presses and each button's active time, a press while it is up
-- refreshing the bar (tools/buffbars.py's rule), to the death or the end
print("6. a tank's uptime, from the bars")
do
    local U = NS.TankUptime
    local function near(a, b) return type(a) == "number" and math.abs(a - b) < 1e-9 end
    local tprof = { tank = { mitigation = { ["2565"] = { pct = 0.9 } }, buttons = { ["2565"] = { 132404 }, ["190456"] = {} } },
        cdRows = { { 2565, 16, "mit", 6 }, { 190456, 0, "mit", 20 }, { 871, 25, "def", 8 } } }
    local p = pull({ role = "TANK", duration = 100, casts = { { 2565, 0 }, { 2565, 3 }, { 2565, 50 } } })
    local up, secs = U(p, tprof)
    check("a refresh is one bar: 0-9 and 50-56, 15%, not 3 presses x 6 s", up and near(up["2565"], 0.15),
        up and up["2565"])
    check("over the whole pull", secs == 100, secs)
    check("a button in the tank's list, never pressed: 0%", up and up["190456"] == 0, up and up["190456"])
    check("a defensive isn't mitigation", up and up["871"] == nil)
    local tl = TL(p, tprof)
    check("the timeline's status is the same number: \"15% up\"", rowOf(tl, 2565) and rowOf(tl, 2565).status == "15% up",
        rowOf(tl, 2565) and rowOf(tl, 2565).status)
    up = U(pull({ role = "TANK", duration = 100, preAt = { -2 }, preID = { 2565 } }), tprof)
    check("a press before the pull counts from the pull: 4 s", up and near(up["2565"], 0.04), up and up["2565"])
    up, secs = U(pull({ role = "TANK", duration = 100, diedAt = 50, casts = { { 2565, 45 }, { 2565, 60 } } }), tprof)
    check("to the death: 45-50 of 50 s, 10%", up and near(up["2565"], 0.1) and secs == 50, up and up["2565"])
    local noAct = { tank = tprof.tank, cdRows = { { 2565, 16, "mit" } } }
    local none, why = U(pull({ role = "TANK", duration = 100, casts = { { 2565, 0 } } }), noAct)
    check("no active time in the build: nothing, and why", none == nil and tostring(why):find("active time", 1, true) ~= nil,
        tostring(why))
    local saved = pull({ role = "TANK", duration = 100 })
    saved.mitigation = { ["2565"] = 0 }
    check("a pull's saved sampler figures are never read", U(saved, noAct) == nil)
    saved.demo, saved.mitigation = true, { ["2565"] = 0.77 }
    check("the demo's made-up pull keeps its figures", (U(saved, noAct) or {})["2565"] == 0.77)
    check("no tank data: nothing", U(pull({ duration = 100 }), { cdRows = tprof.cdRows }) == nil)
    -- top tanks' side, counted the same way (task 12d follow-up 1)
    local R = NS.TankUptimeRef
    check("top tanks' figure is the counted one", R({ pct = 0.9, counted = 0.7 }, pull({})) == 0.7)
    check("the logs' figure alone isn't judged", R({ pct = 0.9 }, pull({})) == nil)
    local dp = pull({})
    dp.demo = true
    check("the demo's made-up pull keeps the logs' figure", R({ pct = 0.9 }, dp) == 0.9)
end

-- 7. ONE BUTTON, TWO IDS (task 12d follow-up 3): Shield Charge's 385954
-- (GameLists' sameButton) draws on 385952's row and its presses count there
print("7. one button, two ids")
do
    local SC, SC2 = 385952, 385954
    local tl = TL(pull({ role = "TANK", casts = { { SC2, 30 }, { SC, 100 } } }),
        prof({ rows = { { SC, 45, "long" }, { SC2, 48, "long" } } }))
    check("an older build's two rows draw as one, 385952", rowOf(tl, SC) ~= nil and rowOf(tl, SC2) == nil, ids(tl))
    check("a press of either id counts on it: 2 uses", rowOf(tl, SC) and rowOf(tl, SC).status == "2 uses",
        rowOf(tl, SC) and rowOf(tl, SC).status)
    tl = TL(pull({ role = "TANK", casts = { { SC2, 30 } } }), prof({ rows = { { SC, 45, "long" } } }))
    local r = rowOf(tl, SC)
    check("the other id alone: its press on the button's row, at 0:30", r and #r.presses == 1 and r.presses[1].t == 30,
        r and #r.presses)
    check("the list is GameLists'", NS.GameLists.sameButton[SC2] == SC)
end

-- 8. BOTH, ON A TANK (owner's follow-up to f328f9c): a tank's defensive
-- or mitigation row with boxes shows the box's verdict and its uptime,
-- "On time, 1:25 \194\183 62% up"; tanks need the uptime. The uptime is
-- the bars' own (presses refreshing, to the line), and the verdict keeps
-- its colour. A row without boxes, and a healer's, are as before
print("8. a tank's rows with boxes: the verdict and the uptime")
do
    local rows = { { 871, 25, "def", 8 }, { 2565, 16, "mit", 6 }, { 107574, 90, "long", 20 }, { 190456, 0, "mit", 20 } }
    local mom = { ["871"] = { { 60, 80 }, { 150, 70 } }, ["2565"] = { { 30, 90 } } }
    local casts = { { 871, 59 }, { 2565, 0 }, { 2565, 3 }, { 2565, 31 }, { 107574, 10 }, { 190456, 100 } }
    local tl = TL(pull({ role = "TANK", duration = 200, casts = casts }), prof({ rows = rows, moments = mom }))
    local m, d = rowOf(tl, 2565), rowOf(tl, 871)
    -- 0 to 9 (3 refreshes the bar) and 31 to 37: 15 s of 200
    check("mitigation with a box: \"On time, 0:31 \194\183 8% up\", green", m and m.status == "On time, 0:31 \194\183 8% up"
        and m.statusTone == "green", m and m.status)
    -- 59 to 67: 8 s of 200; the 2:30 box went unpressed, the 1:00 one on time
    -- REWRITTEN (owner's Sunday review, item 2: a row with several windows
    -- gets a verdict covering each): was "Not pressed \194\183 4% up"
    check("a defensive with boxes: \"1 of 2: not pressed at 2:30, on time 0:59 \194\183 4% up\", gold",
        d and d.status == "1 of 2: not pressed at 2:30, on time 0:59 \194\183 4% up" and d.statusTone == "gold", d and d.status)
    check("the uptime is the bars' own figure", m and m.upPct == 8 and d and d.upPct == 4, m and m.upPct)
    check("a mitigation button without a box: its uptime alone, as before", rowOf(tl, 190456)
        and rowOf(tl, 190456).status == "10% up", rowOf(tl, 190456) and rowOf(tl, 190456).status)
    check("a cooldown that isn't a defensive: its uses", rowOf(tl, 107574) and rowOf(tl, 107574).status == "1 use")
    -- recharging from an earlier press: those words, then the uptime
    -- (pressed at 1:01 for the 1:00 box; 25 s later it is still recharging
    -- at the 1:15 box)
    tl = TL(pull({ role = "TANK", duration = 200, casts = { { 871, 61 } } }),
        prof({ rows = { { 871, 25, "def", 8 } }, moments = { ["871"] = { { 60, 80 }, { 75, 70 } } } }))
    d = rowOf(tl, 871)
    -- REWRITTEN (item 2): the 1:00 box on time and the 1:15 one recharging,
    -- both said (was "Pressed at 1:01, recharging at 1:15")
    check("a box it was recharging at keeps its words, then the uptime: \"On time 1:01, recharging at 1:15 \194\183 4% up\"",
        d and d.status == "On time 1:01, recharging at 1:15 \194\183 4% up" and d.statusTone == "gold", d and d.status)
    -- a healer's defensive with boxes: the verdict alone
    tl = TL(pull({ role = "HEALER", duration = 200, casts = { { 871, 59 } } }), prof({ rows = { { 871, 25, "def", 8 } },
        moments = { ["871"] = { { 60, 80 }, { 150, 70 } } } }))
    d = rowOf(tl, 871)
    -- REWRITTEN (item 2): the verdict covering both boxes (was "Not pressed")
    check("a healer's: the verdict alone, no uptime", d and d.status == "1 of 2: not pressed at 2:30, on time 0:59"
        and d.upPct == nil, d and d.status)
    -- on screen: the status column draws both, and fits its width
    pcall(SlashCmdList.HINDSIGHT, "demo tank")
    -- the defensive's 1:00 box alone here, so every status fits 230 px (item
    -- 2's verdict covering both boxes is longer)
    local mom1 = { ["871"] = { { 60, 80 } }, ["2565"] = { { 30, 90 } } }
    local dd, scr = deep(pull({ role = "TANK", duration = 200, casts = casts }), prof({ rows = rows, moments = mom1 }))
    local ms = rowD(dd, 2565)
    check("drawn: \"On time, 0:31 \194\183 8% up\" in the status column", ms and ms.status == "On time, 0:31 \194\183 8% up"
        and scr:find("On time, 0:31 \194\183 8% up", 1, true) ~= nil, ms and ms.status)
    local function widest(rr)
        local w = 0
        for _, r in ipairs(rr.rows or {}) do w = math.max(w, NS.T.SafeWidth(r.status, 13)) end
        return w
    end
    check("every status fits its column, at its 230 px when they do", widest(dd) > 0 and widest(dd) <= dd.statusW
        and dd.statusW == UI.TIMELINE_LAYOUT.status, tostring(widest(dd)) .. " in " .. tostring(dd.statusW))
    -- the longest: recharging, then a two-digit uptime; the column widens
    -- so it isn't cut short, and the track gives up the room
    local track0 = dd.track and (dd.track[2] - dd.track[1])
    dd = deep(pull({ role = "TANK", duration = 100, casts = { { 871, 61 }, { 2565, 0 }, { 2565, 3 } } }),
        prof({ rows = { { 871, 25, "def", 8 }, { 2565, 16, "mit", 6 } }, moments = { ["871"] = { { 60, 80 }, { 75, 70 } } } }))
    local long = rowD(dd, 871)
    -- REWRITTEN (item 2): was "Pressed at 1:01, recharging at 1:15 \194\183 8% up"
    check("drawn: \"On time 1:01, recharging at 1:15 \194\183 8% up\"", long
        and long.status == "On time 1:01, recharging at 1:15 \194\183 8% up", long and long.status)
    check("a longer status widens its column: it fits", widest(dd) <= dd.statusW and dd.statusW > UI.TIMELINE_LAYOUT.status,
        tostring(widest(dd)) .. " in " .. tostring(dd.statusW))
    check("and the track gives up the room", track0 and dd.track
        and (dd.track[2] - dd.track[1]) == track0 - (dd.statusW - UI.TIMELINE_LAYOUT.status),
        dd.track and (dd.track[2] - dd.track[1]))
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

P.done("harness_cdtimeline")
