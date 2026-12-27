-- harness_healcount.lua
--
-- QUICK WINS BLOCK 1, THE CHIP'S COUNT IS REACHABLE (owner, Dec 27: the
-- healing card's chip said "5 below" and showed 4 rows; Reversion was
-- missing). Coach.lua keeps the rows its chip counts (b.below), shown or
-- not; when Focus can't show them all (5 rows at most, and fewer when the
-- page runs out of room) it adds "+N more" to Casting, N the below rows not
-- shown. So the below rows shown plus N is always the chip's count.
--   * the demo healer's block 1: b.below is the chip's number
--   * 6 below, 5 rows from Coach: 5 shown, "+1 more"
--   * squeezed (a long sentence, the page out of room): rows go and "+N
--     more" grows to match; nothing overlaps, the page fits
--   * every below row shown: no "+N more"
--   * the tank's block 1 (uptime and presses) counts the same way

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); NS.DemoToggle("healer"); print = P.realPrint
HindsightCharDB.view = "focus"
local VIEW_H = 830 - 88

local realBoard = NS.CoachBoard
local function shown()
    P.draw("EXECUTION")
    local rows = 0
    for _, e in ipairs(UI.coachLayout or {}) do
        if e.key and e.key:match("^block1%.name%d+$") then rows = rows + 1 end
    end
    local link = UI.quickParts and UI.quickParts.blocks[1] and UI.quickParts.blocks[1].moreLink
    local more = (link and link.__shown) and link.hindsightMore or 0
    local text = (link and link.__shown) and P.plain(link.txt and link.txt.__text) or nil
    return rows, more, text, link
end
local function fake(nBelow, nInside, below, why)
    NS.CoachBoard = function(...)
        local bd = realBoard(...)
        local b = bd and bd.blocks and bd.blocks[1]
        if b then
            b.rows, b.kind, b.tone, b.line = {}, "rates", "amber", nil
            local names = { "Reversion", "Echo", "Verdant Embrace", "Living Flame", "Dream Breath", "Spiritbloom", "Emerald Blossom" }
            for i = 1, nBelow + nInside do
                b.rows[i] = { id = 366155, name = names[i] or ("Spell " .. i), mine = 1, lo = 2, hi = 3,
                    state = (i <= nBelow) and "below" or "inside", leads = (i <= nBelow) }
            end
            b.below = below
            b.chip = string.format("%d below", below)
            -- a sentence is a list of parts ({ text }), as Coach.lua's Rich
            b.why = { { why or "Top players cast these whenever they're ready. You cast Reversion 1 times a minute." } }
        end
        return bd
    end
end
local function belowShown(n)
    local b = UI.board.blocks[1]
    local k = 0
    for i = 1, n do if b.rows[i] and b.rows[i].state == "below" then k = k + 1 end end
    return k
end

print("the demo healer: Coach keeps the chip's count")
NS.CoachBoard = realBoard
local bd = NS.CoachBoard()
local b1 = bd.blocks[1]
local chipN = tonumber(tostring(b1.chip or ""):match("^(%d+) below"))
check("block 1 is a rates block (fixture sanity)", b1.kind == "rates", b1.kind)
check("b.below is the chip's number", chipN == nil and (b1.below or 0) == 0 or b1.below == chipN, tostring(b1.below) .. " / " .. tostring(b1.chip))
local rows, more = shown()
check("shown below rows plus \"+N more\" is the chip's count", belowShown(rows) + more == (chipN or 0),
    belowShown(rows) .. " + " .. more .. " vs " .. tostring(chipN))

print("6 below, Coach's 5 rows")
fake(5, 0, 6)
local rows, more, text = shown()
check("5 rows shown", rows == 5, rows)
check("\"+1 more\"", more == 1 and text == "+1 more", text)
local bad = C.check(NS, UI.content.quickWins)
check("nothing overlaps", #bad == 0, bad[1])

print("squeezed: a long sentence, the page out of room")
local long = string.rep("Top players cast these whenever they are ready, and so should you. ", 6)
fake(5, 0, 5, long)
local rows, more, text = shown()
check("some rows went (fixture sanity)", rows < 5, rows)
check("\"+N more\" makes up the chip's 5", belowShown(rows) + more == 5 and text == ("+" .. more .. " more"),
    rows .. " shown, " .. tostring(text))
local bad, _, lines = C.check(NS, UI.content.quickWins)
check("nothing overlaps", #bad == 0, bad[1])
local h = 0
for _, e in ipairs(UI.coachLayout or {}) do if e.y and e.h then h = math.max(h, e.y + e.h) end end
check("the page fits the view, no scrolling", h <= VIEW_H + 0.5, h)

print("every below row shown")
fake(3, 2, 3)
local rows, more = shown()
check("5 rows, no \"+N more\"", rows == 5 and more == 0, rows .. " / " .. more)
fake(4, 0, 4)
local rows, more = shown()
check("4 below, 4 rows: no \"+N more\"", rows == 4 and more == 0, rows .. " / " .. more)

print("the tank's block 1 counts the same way")
NS.CoachBoard = realBoard
print = quiet; NS.DemoToggle("tank"); print = P.realPrint
bd = NS.CoachBoard()
b1 = bd.blocks[1]
chipN = tonumber(tostring(b1.chip or ""):match("^(%d+) below"))
check("b.below is the chip's number", (chipN == nil and (b1.below or 0) >= 0) or b1.below == chipN,
    tostring(b1.below) .. " / " .. tostring(b1.chip))
local rows, more = shown()
check("shown below rows plus \"+N more\" is the chip's count", chipN == nil or belowShown(rows) + more == chipN,
    belowShown(rows) .. " + " .. more .. " vs " .. tostring(chipN))

NS.CoachBoard = realBoard
print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.done("harness_healcount")
