-- harness_multiwin.lua
--
-- A ROW WITH SEVERAL WINDOWS GETS A VERDICT COVERING EACH (owner's Sunday
-- raid review, item 2). Obsidian Scales read "Not pressed" while a 3:28
-- press sat by its 3:34 box.
--   * the timeline's status and card 2's row: "1 of 3: not pressed at 1:43
--     or 2:11, on time 3:28"; card 2 still counts the row once, missed
--   * Deep dive's answer: "Obsidian Scales, 1 of 3: not pressed at 1:43 or
--     2:11, on time 3:28.", and never "You didn't press Obsidian Scales"
--   * a press within 10 s before a box is its own, on time; one further
--     before it, the spell still recharging at it, is recharging
--   * recharging is named but never in "of N"; with one judged, no count
--   * task 12's kept windows: the same words
--   * only when they went different ways: every window missed is still
--     "Not pressed", every one on time its first window's words
--   * a row with one window keeps its words
--   * a kept window's verdict is told in Deep dive only on its own
--     difficulty; a box always
-- Made-up pulls on Ula'tek's November numbers, as harness_dec26.

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); NS.DemoToggle("healer"); print = P.realPrint

local SCALES, ZEPHYR, TD = 363916, 374227, 357170
local NAMES = { [SCALES] = "Obsidian Scales", [ZEPHYR] = "Zephyr", [TD] = "Time Dilation" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or realName(id) end

local function pull(o)
    o = o or {}
    local p = { castAt = {}, castID = {}, duration = o.duration or 260, diedAt = o.diedAt, kind = "boss",
        difficultyID = 16, specKey = "Evoker:Preservation", role = "HEALER", encounterID = 3492 }
    for _, c in ipairs(o.casts or {}) do
        p.castAt[#p.castAt + 1] = c[2]; p.castID[#p.castID + 1] = c[1]
    end
    return p
end
local function prof(o)
    o = o or {}
    return {
        cdRows = { { SCALES, 90, "def" }, { ZEPHYR, 120, "raid" }, { TD, 64, "ext" } },
        cdWindows = o.windows or { { TD, 59, 88 } }, cdWindowsDiff = "mythic",
        defMoments = { [tostring(SCALES)] = { { 103, 80 }, { 131, 70 }, { 214, 100 } },
            [tostring(ZEPHYR)] = { { 130, 65 } } },
        defMomentsDiff = "mythic",
    }
end
local function rowOf(tl, id) for _, r in ipairs(tl.rows or {}) do if r.id == id then return r end end end
local function cardRow(rows, id) for _, r in ipairs(rows) do if r.id == id then return r end end end

local realLP, realCT, realTL = NS.LongestPullOnBoss, NS.CooldownTiming, NS.CooldownTimeline
NS.LongestPullOnBoss = function() return 278 end

print("Obsidian Scales: boxes at 1:43, 2:11 and 3:34, pressed at 3:28")
local p, pr = pull({ casts = { { SCALES, 208 }, { TD, 70 } } }), prof()
local tl = realTL(p, pr)
local sc = rowOf(tl, SCALES)
local WANT = "1 of 3: not pressed at 1:43 or 2:11, on time 3:28"
check("the timeline: \"" .. WANT .. "\"", sc and sc.status == WANT, sc and sc.status)
check("  amber: two went wrong", sc and sc.statusTone == "gold", sc and sc.statusTone)
check("  the 3:34 box is on time, its press 6 s before the moment", sc and sc.boxes[3].verdict == "early"
    and not sc.boxes[3].recharging, sc and sc.boxes[3].verdict)
local rows, n = NS.CoachCooldownRows(tl)
local c2 = cardRow(rows, SCALES)
check("card 2's row says the same", c2 and c2.text == WANT, c2 and c2.text)
local nSc = 0
for _, r in ipairs(rows) do if r.id == SCALES then nSc = nSc + 1 end end
check("  and counts it once, missed", c2 and c2.cat == "miss" and nSc == 1, c2 and c2.cat)

-- Deep dive, on this timeline
local ct = realCT(p, pr)
NS.CooldownTiming = function() return ct end
NS.CooldownTimeline = function() return tl end
local function deepAnswer()
    HindsightCharDB.view = "deep"
    print = quiet; P.draw("EXECUTION"); print = P.realPrint
    HindsightCharDB.view = "focus"
    for _, sec in ipairs((UI.ddDrawn or {}).sections or {}) do
        if sec.question == UI.DD_Q.cooldowns then return tostring(sec.answer or "") end
    end
    return ""
end
local dd = deepAnswer()
check("Deep dive: \"Obsidian Scales, " .. WANT .. ".\"", dd:find("Obsidian Scales, " .. WANT .. ".", 1, true) ~= nil, dd)
check("  never \"You didn't press Obsidian Scales\" or \"You missed Obsidian Scales\"",
    dd:find("press Obsidian Scales", 1, true) == nil and dd:find("missed Obsidian Scales", 1, true) == nil, dd)
check("  the count is card 2's: \"1 of 3 on time.\" (Time Dilation on time; Scales and Zephyr missed)",
    dd:find("^1 of 3 on time%.") ~= nil, dd)
NS.CooldownTiming, NS.CooldownTimeline = realCT, realTL

print("a press 20 s before a box: recharging from it; 8 s before: on time")
tl = realTL(pull({ casts = { { SCALES, 80 } } }), prof())
sc = rowOf(tl, SCALES)
check("Scales pressed at 1:20, 20 s before the 1:43 box (1:40 to 1:46): recharging at it",
    sc and sc.boxes[1].recharging == 80, sc and tostring(sc.boxes[1].verdict) .. " " .. tostring(sc.boxes[1].recharging))
check("  \"Not pressed at 3:34, recharging at 1:43 and 2:11\"",
    sc and sc.status == "Not pressed at 3:34, recharging at 1:43 and 2:11", sc and sc.status)
tl = realTL(pull({ casts = { { SCALES, 92 } } }), prof())
sc = rowOf(tl, SCALES)
check("pressed at 1:32, 8 s before it: that box's own, on time", sc and sc.boxes[1].verdict == "early"
    and not sc.boxes[1].recharging, sc and tostring(sc.boxes[1].verdict) .. " " .. tostring(sc.boxes[1].recharging))
check("  \"1 of 2: not pressed at 3:34, on time 1:32, recharging at 2:11\"",
    sc and sc.status == "1 of 2: not pressed at 3:34, on time 1:32, recharging at 2:11", sc and sc.status)

print("one judged, one recharging: no count")
tl = realTL(pull({ diedAt = 188, casts = { { SCALES, 104 } } }), prof())
sc = rowOf(tl, SCALES)
check("Scales pressed at 1:44, dead at 3:08: \"On time 1:44, recharging at 2:11\"",
    sc and sc.status == "On time 1:44, recharging at 2:11", sc and sc.status)

print("task 12's kept windows: Time Dilation's 0:59 to 1:28 and 2:50 to 3:00")
tl = realTL(pull({ casts = { { TD, 105 }, { TD, 175 } } }), prof({ windows = { { TD, 59, 88 }, { TD, 170, 180 } } }))
local td = rowOf(tl, TD)
check("pressed at 1:45 and 2:55: \"1 of 2: late 1:45, on time 2:55\"",
    td and td.status == "1 of 2: late 1:45, on time 2:55", td and td.status)
tl = realTL(pull({ casts = { { TD, 70 }, { TD, 175 } } }), prof({ windows = { { TD, 59, 88 }, { TD, 170, 180 } } }))
td = rowOf(tl, TD)
check("both on time: its first window's words, \"On time, 1:10\"",
    td and td.status == "On time, 1:10" and td.statusTone == "green", td and td.status)
tl = realTL(pull({ casts = { { TD, 70 } } }), prof({ windows = { { TD, 59, 88 }, { TD, 170, 180 } } }))
td = rowOf(tl, TD)
check("one on time, one not pressed: \"1 of 2: not pressed at 2:50, on time 1:10\"",
    td and td.status == "1 of 2: not pressed at 2:50, on time 1:10", td and td.status)
tl = realTL(pull(), prof())
sc = rowOf(tl, SCALES)
check("Scales never pressed: still \"Not pressed\", every box missed", sc and sc.status == "Not pressed", sc and sc.status)

print("another difficulty: a kept window's verdict isn't told in Deep dive")
do
    local p2 = pull({ casts = { { TD, 105 }, { TD, 175 } } })
    local pr2 = prof({ windows = { { TD, 59, 88 }, { TD, 170, 180 } } })
    pr2.cdWindowsDiff = "heroic"
    local tl2, ct2 = realTL(p2, pr2), realCT(p2, pr2)
    NS.CooldownTiming = function() return ct2 end
    NS.CooldownTimeline = function() return tl2 end
    local a = deepAnswer()
    check("Heroic windows on a Mythic pull: no \"Time Dilation, 1 of 2\" in the answer",
        a:find("Time Dilation, ", 1, true) == nil, a)
    NS.CooldownTiming, NS.CooldownTimeline = realCT, realTL
end

print("a row with one window keeps its words")
tl = realTL(pull({ casts = { { TD, 70 } } }), prof())
check("Zephyr never pressed, one box: \"Not pressed\"", rowOf(tl, ZEPHYR) and rowOf(tl, ZEPHYR).status == "Not pressed",
    rowOf(tl, ZEPHYR) and rowOf(tl, ZEPHYR).status)
check("Time Dilation, one window: \"On time, 1:10\"", rowOf(tl, TD) and rowOf(tl, TD).status == "On time, 1:10",
    rowOf(tl, TD) and rowOf(tl, TD).status)

NS.LongestPullOnBoss = realLP
NS.SpellName = realName
pcall(SlashCmdList.HINDSIGHT, "demo off")
P.done("harness_multiwin")
