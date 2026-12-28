-- harness_card2names.lua
--
-- QUICK WINS CARD 2, NAMES WHOLE (owner, Dec 27: "Obsidian..." was cut
-- off). On card 2 (cooldowns, when you pressed them) a cooldown's name is
-- never cut: its column is as wide as the longest name (100 px at least,
-- the look's 130 where the statuses fit beside it); the track gives way
-- first, and a status that still doesn't fit wraps onto more lines, its row
-- growing. Checked on the demo's healer with card 2's rows renamed:
--   * every name is drawn whole and fits its column;
--   * every status is drawn whole (no "..."), and its lines, as the label
--     wraps them at its width, fit its row;
--   * a one-line row keeps the look's 27 px;
--   * nothing overlaps or runs out of its box (summary_check);
--   * short names keep the look's 130 px column.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); NS.DemoToggle("healer"); print = P.realPrint
HindsightCharDB.view = "focus"

local DOTS = "\226\128\166"
local realBoard = NS.CoachBoard
local function withRows(names, texts)
    NS.CoachBoard = function(...)
        local bd = realBoard(...)
        -- card 2 as Coach.lua's CooldownsBlock makes it (the demo's healer
        -- has no cooldown windows): one row a name, a window and a press
        local b = bd and bd.blocks and bd.blocks[2]
        if b then
            b.kind, b.cooldowns, b.stop, b.tone, b.chip = "windows", true, 300, "amber", "1 late"
            b.why, b.line, b.more = "You pressed one cooldown late.", nil, { "Why." }
            b.rows = {}
            for i = 1, #names do
                b.rows[i] = { id = 363916, name = names[i], text = texts[i], tone = (i == 1) and "amber" or "green",
                    verdict = (i == 1) and "late" or "on time", a = 40 * i, b = 40 * i + 30, t = 40 * i + 12, presses = {} }
            end
            b.all, b.more_n = #names, 0
        end
        return bd
    end
end
local function layout()
    P.draw("EXECUTION")
    local names, stats = {}, {}
    for _, e in ipairs(UI.coachLayout or {}) do
        local i = e.key and e.key:match("^block2%.name(%d+)$")
        if i then names[tonumber(i)] = e end
        local j = e.key and e.key:match("^block2%.status(%d+)$")
        if j then stats[tonumber(j)] = e end
    end
    return names, stats
end

print("long names, long statuses")
local NAMES = { "Obsidian Scales", "Soulcoiler Ritual Vessel", "Blessing of the Bronze", "Aspect of the Turtle" }
local TEXTS = { "Pressed at 0:50, recharging at 2:10", "0 uses \194\183 top players 3", "Late, 2:31", "On time, 1:25" }
withRows(NAMES, TEXTS)
local names, stats = layout()
check("card 2 drew its four rows (fixture sanity)", names[4] ~= nil and stats[4] ~= nil)
for i, want in ipairs(NAMES) do
    local e = names[i]
    local got = e and P.plain(e.fs.__text) or "?"
    check(("name %d drawn whole: %s"):format(i, want), got == want, got)
    check(("  and it fits its column (%d px)"):format(e and e.w or 0), e and T.SafeWidth(want, 15) <= e.w,
        e and (math.ceil(T.SafeWidth(want, 15)) .. " > " .. e.w))
end
for i, want in ipairs(TEXTS) do
    local e = stats[i]
    local got = e and P.plain(e.fs.__text) or "?"
    check(("status %d drawn whole"):format(i), got == want and not got:find(DOTS, 1, true), got)
    local slotH = e and (e.fs.__h or e.h) or 0
    -- REWRITTEN (owner, Dec 27 evening: "every row the same height unless
    -- its status really wraps"): the lines the drawn label takes at its
    -- width, as measured, not a 0.6 em estimate wider than the font (which
    -- grew a row whose status fits on one line). Still the full line
    -- height for each line, and the row must hold them all.
    local need = (e and e.fs:GetNumLines() or 1) * 14 * 1.3
    check(("  and its lines fit its row (%d px for %d)"):format(math.floor(slotH), math.ceil(need)), e and need <= slotH + 0.5)
end
local s2 = stats[2]
check("a one-line row keeps the look's 27 px (7 rows still fit)", s2 and (s2.fs.__h or s2.h) == 27, s2 and (s2.fs.__h or s2.h))
local bad = C.check(NS, UI.content.quickWins)
check("nothing overlaps or runs out of its box", #bad == 0, bad[1])

print("short names keep the look's column")
withRows({ "Stasis", "Rewind", "Zephyr" }, { "On time, 1:25", "Late, 2:31", "Not pressed" })
names = layout()
check("130 px", names[1] and names[1].w == 130, names[1] and names[1].w)
NS.CoachBoard = realBoard

print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.done("harness_card2names")
