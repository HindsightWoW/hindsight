-- harness_talstrip.lua
--
-- QUICK WINS' TALENTS STRIP (owner, Dec 27 evening): "each 'n of 25' sits
-- right after its name, evenly spaced." For every role's demo, with the
-- strip's talents made up (short and long names): each count starts 8 px
-- after its name's drawn width (the label's own measure, not an estimate),
-- each name's box is that width, and every item starts 22 px after the
-- one before it ends. Nothing overlaps or runs out of its box.

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
HindsightCharDB.view = "focus"

local realBoard = NS.CoachBoard
local MADE = { { name = "Lunge", count = 22 }, { name = "Born To Kill", count = 19 },
    { name = "Flanker's Advantage", count = 17 }, { name = "Sic 'Em", count = 12 } }
NS.CoachBoard = function(...)
    local bd = realBoard(...)
    if bd then
        bd.talents = { missing = {}, extra = {}, of = 25 }
        for i, m in ipairs(MADE) do bd.talents.missing[i] = { name = m.name, count = m.count, icon = 134400 } end
    end
    return bd
end

for _, scene in ipairs({ "healer", "dps", "tank" }) do
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. scene); P.draw("EXECUTION"); print = P.realPrint
    local s = UI.quickParts and UI.quickParts.talents
    local shown = s and s.shownTalents or 0
    check(scene .. ": the strip shows talents (fixture sanity)", shown >= 2, shown)
    local e = {}
    for _, x in ipairs(UI.coachLayout or {}) do if x.key then e[x.key] = x end end
    local prevEnd
    local gaps = {}
    for i = 1, shown do
        local nm, ct = e["tal.name" .. i], e["tal.count" .. i]
        local drawn = s.items[i].name:GetStringWidth()
        check(("%s: %s's box is its drawn width"):format(scene, MADE[i].name), nm and math.abs(nm.w - (math.ceil(drawn) + 2)) <= 0,
            nm and (nm.w .. " for " .. drawn))
        check(("%s:   its \"%d of 25\" 8 px after it"):format(scene, MADE[i].count), nm and ct and ct.x == nm.x + nm.w + 8,
            nm and ct and (ct.x - nm.x - nm.w))
        local startX = nm and (nm.x - 22 - 8)      -- the icon (22) and its 8 px before the name
        if prevEnd and startX then gaps[#gaps + 1] = startX - prevEnd end
        prevEnd = ct and (ct.x + ct.w)
    end
    local even = #gaps > 0
    for _, g in ipairs(gaps) do if g ~= 22 then even = false end end
    check(scene .. ": evenly spaced, 22 px between items", even, table.concat(gaps, ", "))
    local bad = C.check(NS, UI.content.quickWins)
    check(scene .. ": nothing overlaps or runs out of its box", #bad == 0, bad[1])
end
NS.CoachBoard = realBoard
print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo off"); print = P.realPrint
P.done("harness_talstrip")
