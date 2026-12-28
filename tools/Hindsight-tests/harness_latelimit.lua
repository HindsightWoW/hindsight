-- harness_latelimit.lua
--
-- LATE HAS A LIMIT, AND RECHARGING WINS (owner's Sunday raid review,
-- item 1). Zephyr read "Late, 3:18" for its 2:10 box: pressed at 0:50 it
-- was still recharging at 2:10, and the 3:18 press is 68 s past the box.
--   * a press more than 20 s after a window or box closed (the 10 s grace,
--     then 10 s of late) is never that window's press: the window reads
--     "Not pressed"
--   * a press 10 to 20 s after it is still "Late"
--   * a spell still recharging at a box from an earlier press says so
--     ("Pressed at 0:50, recharging at 2:10"), even with a later press
--     inside the limit: never late, never in the chip, its press not amber
--   * card 2's rows (and so Coach Summary and Deep dive, which count them)
--     count it as recharging, not late
-- Made-up pulls on Ula'tek's November numbers, as harness_dec26.

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local SCALES, ZEPHYR, TD, REWIND = 363916, 374227, 357170, 363534
local NAMES = { [SCALES] = "Obsidian Scales", [ZEPHYR] = "Zephyr", [TD] = "Time Dilation", [REWIND] = "Rewind" }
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
local function prof()
    return {
        cdRows = { { SCALES, 90, "def" }, { REWIND, 180, "raid" }, { ZEPHYR, 120, "raid" }, { TD, 64, "ext" } },
        cdWindows = { { TD, 59, 88 }, { REWIND, 106, 110 } }, cdWindowsDiff = "mythic",
        defMoments = { [tostring(ZEPHYR)] = { { 130, 65 } } },
        defMomentsDiff = "mythic",
    }
end
local function rowOf(tl, id) for _, r in ipairs(tl.rows or {}) do if r.id == id then return r end end end
local function catOf(rows, id) for _, r in ipairs(rows) do if r.id == id then return r.cat, r end end end

local realLP = NS.LongestPullOnBoss
NS.LongestPullOnBoss = function() return 278 end

print("the rule's numbers")
check("the grace is 10 s and the late 10 s more", NS.COOLDOWN_TIMING.grace == 10 and NS.COOLDOWN_TIMING.late == 10,
    tostring(NS.COOLDOWN_TIMING.late))

print("task 12's kept windows: Time Dilation's 0:59 to 1:28")
local rows = NS.CooldownTimingRows({ { TD, 59, 88 } }, pull({ casts = { { TD, 105 } } }))
check("pressed at 1:45, 17 s after it closed: late, that press", rows[1].verdict == "late" and rows[1].t == 105,
    rows[1].verdict .. " " .. tostring(rows[1].t))
rows = NS.CooldownTimingRows({ { TD, 59, 88 } }, pull({ casts = { { TD, 108 } } }))
check("pressed at 1:48, exactly 20 s after: still late", rows[1].verdict == "late" and rows[1].t == 108, rows[1].verdict)
rows = NS.CooldownTimingRows({ { TD, 59, 88 } }, pull({ casts = { { TD, 109 } } }))
check("pressed at 1:49, 21 s after: never that window's press, \"not used\"", rows[1].verdict == "not used"
    and rows[1].t == nil, rows[1].verdict .. " " .. tostring(rows[1].t))
rows = NS.CooldownTimingRows({ { TD, 59, 88 } }, pull({ casts = { { TD, 166 } } }))
check("pressed at 2:46, 78 s after: \"not used\"", rows[1].verdict == "not used" and rows[1].t == nil, rows[1].verdict)
rows = NS.CooldownTimingRows({ { TD, 59, 88 } }, pull({ casts = { { TD, 95 } } }))
check("pressed at 1:35, inside the grace: on time, 7 s after", rows[1].verdict == "on time" and rows[1].after == 7,
    rows[1].verdict)

print("Zephyr's 2:10 box (2:07 to 2:13)")
local tl = NS.CooldownTimeline(pull({ casts = { { ZEPHYR, 50 }, { ZEPHYR, 198 } } }), prof())
local z = rowOf(tl, ZEPHYR)
check("pressed at 0:50 and 3:18: \"Pressed at 0:50, recharging at 2:10\", not \"Late, 3:18\"",
    z and z.status == "Pressed at 0:50, recharging at 2:10", z and z.status)
check("  the 3:18 press is not the box's", z and z.boxes and z.boxes[1].press ~= 198, z and z.boxes and tostring(z.boxes[1].press))
check("  and neither press is amber", z and z.presses[1].tone ~= "amber" and z.presses[2].tone ~= "amber",
    z and (z.presses[1].tone .. " " .. z.presses[2].tone))
local cr = NS.CoachCooldownRows(tl)
local cat, crow = catOf(cr, ZEPHYR)
check("  card 2 counts it as recharging, never late", cat == "recharging", cat)
check("  its row says so", crow and crow.text == "Pressed at 0:50, recharging at 2:10", crow and crow.text)

tl = NS.CooldownTimeline(pull({ casts = { { ZEPHYR, 50 }, { ZEPHYR, 150 } } }), prof())
z = rowOf(tl, ZEPHYR)
check("pressed at 0:50 and 2:30 (late, inside the limit): recharging wins",
    z and z.status == "Pressed at 0:50, recharging at 2:10", z and z.status)
check("  the 2:30 press is not amber", z and z.presses[2] and z.presses[2].tone ~= "amber", z and z.presses[2] and z.presses[2].tone)
check("  card 2: recharging", catOf(NS.CoachCooldownRows(tl), ZEPHYR) == "recharging", catOf(NS.CoachCooldownRows(tl), ZEPHYR))

tl = NS.CooldownTimeline(pull({ casts = { { ZEPHYR, 150 } } }), prof())
z = rowOf(tl, ZEPHYR)
check("pressed only at 2:30, 17 s after: \"Late, 2:30\", an amber press", z and z.status == "Late, 2:30"
    and z.presses[1].tone == "amber", z and z.status)
check("  card 2: late", catOf(NS.CoachCooldownRows(tl), ZEPHYR) == "late", catOf(NS.CoachCooldownRows(tl), ZEPHYR))

tl = NS.CooldownTimeline(pull({ casts = { { ZEPHYR, 198 } } }), prof())
z = rowOf(tl, ZEPHYR)
check("pressed only at 3:18, 65 s after: \"Not pressed\"", z and z.status == "Not pressed", z and z.status)
check("  card 2: missed", catOf(NS.CoachCooldownRows(tl), ZEPHYR) == "miss", catOf(NS.CoachCooldownRows(tl), ZEPHYR))

NS.LongestPullOnBoss = realLP
NS.SpellName = realName
P.done("harness_latelimit")
