-- harness_card2rows.lua
--
-- QUICK WINS CARD 2'S ROWS (owner, Dec 27 evening): "every row the same
-- height unless its status really wraps. Mini bars: make them readable
-- (wider, with a visible window box) or remove them". The mini bars are
-- removed: a name, then its status. Checked on the demo's healer with card
-- 2's rows made up (as harness_card2names does):
--   * no track, window box, press dot or missed ring is drawn on card 2,
--     for rows missed, late, recharging, on time and with no window
--   * the status starts 14 px after the name column
--   * statuses that fit on one line: every row the look's 27 px
--   * one status too long for one line: that row alone grows, by its
--     measured lines, and the others stay 27 px

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); NS.DemoToggle("healer"); print = P.realPrint
HindsightCharDB.view = "focus"

local realBoard = NS.CoachBoard
local KINDS = {
    { verdict = "not used", tone = "amber" },
    { verdict = "late", tone = "amber" },
    { verdict = "not used", tone = "grey", recharging = 50 },
    { verdict = "on time", tone = "green" },
    { tone = "white", nowindow = true },
}
local function withRows(names, texts)
    NS.CoachBoard = function(...)
        local bd = realBoard(...)
        local b = bd and bd.blocks and bd.blocks[2]
        if b then
            b.kind, b.cooldowns, b.stop, b.tone, b.chip = "windows", true, 300, "amber", "1 missed, 1 late"
            b.why, b.line, b.more = "You didn't press one cooldown.", nil, { "Why." }
            b.rows = {}
            for i = 1, #names do
                local k = KINDS[(i - 1) % #KINDS + 1]
                local r = { id = 363916, name = names[i], text = texts[i], tone = k.tone, verdict = k.verdict,
                    recharging = k.recharging, presses = { 20 * i } }
                if not k.nowindow then r.a, r.b, r.t = 40 * i, 40 * i + 30, 40 * i + 12 end
                b.rows[i] = r
            end
            b.all, b.more_n = #names, 0
        end
        return bd
    end
end
local function draw()
    print = quiet; P.draw("EXECUTION"); print = P.realPrint
    local names, stats = {}, {}
    for _, e in ipairs(UI.coachLayout or {}) do
        local i = e.key and e.key:match("^block2%.name(%d+)$")
        if i then names[tonumber(i)] = e end
        local j = e.key and e.key:match("^block2%.status(%d+)$")
        if j then stats[tonumber(j)] = e end
    end
    return names, stats
end
-- a row's height: its status label's box (K.Centre sizes it to the row)
local function rowH(e) return e and (e.fs.__h or e.h) end
local function shownIn(list)
    local n = 0
    for _, x in ipairs(list or {}) do if x.__shown then n = n + 1 end end
    return n
end

print("five rows, every kind, statuses that fit")
local NAMES = { "Obsidian Scales", "Rewind", "Time Spiral", "Time Dilation", "Stasis" }
local SHORT = { "Not pressed", "Late, 2:31", "Pressed at 0:50, recharging at 2:10", "On time, 1:25", "1 use \194\183 top players 2" }
withRows(NAMES, SHORT)
local names, stats = draw()
check("card 2 drew five rows (fixture sanity)", stats[5] ~= nil)
local pool = UI.quickParts and UI.quickParts.blocks[2].pool
check("no mini bar track", pool and shownIn(pool.tracks) == 0, pool and shownIn(pool.tracks))
check("no window box", pool and shownIn(pool.bands) == 0, pool and shownIn(pool.bands))
check("no press dot", pool and shownIn(pool.marks) == 0, pool and shownIn(pool.marks))
check("no missed ring", pool and shownIn(pool.rings) == 0, pool and shownIn(pool.rings))
for i = 1, 5 do
    local n, s = names[i], stats[i]
    check(("row %d: the status 14 px after the name column"):format(i), n and s and s.x == n.x + n.w + 14,
        n and s and (s.x - n.x - n.w))
    check(("row %d: 27 px, one line"):format(i), s and rowH(s) == 27 and s.fs:GetNumLines() == 1, rowH(s))
end

print("one status too long for a line")
local LONG = { "Not pressed", "Late, 2:31", "Pressed at 0:50 and at 1:40, recharging at 2:10 and again at 3:20,"
    .. " both times before the window top players press it in", "On time, 1:25", "1 use \194\183 top players 2" }
withRows(NAMES, LONG)
names, stats = draw()
local s3 = stats[3]
local n3 = s3 and s3.fs:GetNumLines() or 0
check("its status wraps (measured)", n3 >= 2, n3)
check("  its row grows to hold its lines", s3 and rowH(s3) >= math.ceil(n3 * 14 * 1.3), rowH(s3))
for _, i in ipairs({ 1, 2, 4, 5 }) do
    check(("  row %d stays 27 px"):format(i), rowH(stats[i]) == 27, rowH(stats[i]))
end

NS.CoachBoard = realBoard
print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.done("harness_card2rows")
