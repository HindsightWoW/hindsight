-- harness_planchips.lua
--
-- CASTING'S PLAN FOR NEXT PULL, ONE ROW OF TIME CHIPS (owner, Dec 27:
-- "back to one row of time chips under the timeline with a Copy note
-- button, as in docs/coach/look/screens/deepdive/DDCasting.html, not the
-- tall line-per-time panel. Copy note keeps the MRT/NSRT text."). The
-- panel's checks (harness_oldscreens section 4, after 5891a0f) are
-- rewritten here for the row:
--   * inside the cooldown section, under the timeline: "NEXT PULL", the
--     lines as chips in time order on ONE row, the time and the names
--     each in its own label, and Copy note in amber at the row's right,
--     its label its own and anchored, no arrow
--   * where the times come from, and "draft until tested", in the "?"
--   * more lines than fit: REWRITTEN (owner, Dec 27 evening: "wrap to a
--     second row instead of +N more, so every press shows"). Every line a
--     chip, in time order; a chip that doesn't fit starts the next row,
--     under the first; never under the button; the rows' height is the
--     section's, so the next line sits under the last row; no "+N more".
--     The note still holds every line. (Was: the chips that fit, then
--     "+N more" on one row.)
--   * Copy note opens the note under the row (Hide note), selectable, MRT
--     and NSRT to choose from, how to copy it; closing puts the row back
--   * no lines: no row; a key: no plan

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local function has(txt, s) return txt:find(s, 1, true) ~= nil end
local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end

local NAMES = { [363916] = "Obsidian Scales", [357170] = "Time Dilation", [363534] = "Rewind", [374968] = "Time Spiral",
    [374227] = "Zephyr", [370960] = "Emerald Communion", [359816] = "Dream Flight", [370537] = "Stasis" }
local realNP, realSN = NS.NextPullPlan, NS.SpellName
NS.SpellName = function(id) return NAMES[id] or (realSN and realSN(id)) end
local function plan(lines) NS.NextPullPlan = function() return { lines = lines, encID = 3445, diffName = "Mythic" } end end
local function shown(kind)
    local out = {}
    for _, w in ipairs(S.widgets) do if w[kind] and w.__shown then out[#out + 1] = w end end
    return out
end
local function btn()
    for _, w in ipairs(S.widgets) do if w.hindsightPlanButton and w.__shown then return w end end
end
local function box()
    for _, w in ipairs(S.widgets) do if w.hsTag == "nextplan" and w.__shown then return w end end
end

demo("healer")
HindsightCharDB.view = "deep"
UI.planNoteOpen, UI.planFormat = false, "mrt"

print("1. the row")
plan({ { t = 59, ids = { 357170 } }, { t = 103, ids = { 363916 } }, { t = 106, ids = { 363534, 374968 } },
    { t = 130, ids = { 363916, 374227 } } })
local txt = P.draw("EXECUTION")
local d = UI.planDrawn
check("drawn", d ~= nil)
check("\"NEXT PULL\" in quiet capitals", d and d.title == "NEXT PULL" and has(txt, "\nNEXT PULL\n"))
check("not the panel: no Draft pill, no heading of its own", not has(txt, "YOUR PLAN FOR NEXT PULL") and not has(txt, "\nDraft\n"))
local chips = d and d.chips or {}
check("every line a chip, in time order", #chips == 4 and chips[1].text == "0:59 Time Dilation"
    and chips[3].text == "1:46 Rewind, Time Spiral" and chips[4].text == "2:10 Obsidian Scales, Zephyr", #chips)
local oneRow = true
for _, c in ipairs(chips) do oneRow = oneRow and c.y == chips[1].y and c.h == 32 end
check("one row, 32 px chips", oneRow)
local inOrder = true
for i = 2, #chips do inOrder = inOrder and chips[i].x >= chips[i - 1].x + chips[i - 1].w end
check("side by side, never over each other", inOrder)
-- the chip's own labels: the time (blue) and the names
local frames = shown("hindsightDD")
local timeBlue = false
for _, f in ipairs(frames) do
    if f.time and f.time.__shown and P.plain(f.time.__text) == "0:59" then
        timeBlue = P.hasCode(f.time.__text, T.blue) and f.names and P.plain(f.names.__text) == "Time Dilation"
    end
end
check("a chip: the time in blue, the names beside it", timeBlue)
-- inside the cooldown section, under the timeline
local secs = (UI.ddDrawn or {}).sections or {}
local s1, s2 = secs[1], secs[2]
check("in section 1 (the cooldowns), under its timeline", s1 and s1.question == UI.DD_Q.cooldowns
    and d.y < s1.y and (not s2 or d.y > s2.y), tostring(d.y) .. " " .. tostring(s1 and s1.y) .. " " .. tostring(s2 and s2.y))
-- Copy note, amber, at the row's right
local b = btn()
check("Copy note, amber", b ~= nil and b.style == "amber" and P.plain(b.txt.__text) == "Copy note" and d.button == "Copy note")
check("  its label the button's own, anchored", b and b.txt.__parent == b
    and rawget(b.txt, "__anch") and rawget(b.txt, "__anch").CENTER)
check("  no arrow", b and b.arrow and not b.arrow.__shown)
check("  on the row, at its right, after the last chip", b and d.buttonX >= chips[#chips].x + chips[#chips].w
    and math.abs(d.buttonX + d.buttonW - (UI.CONTENT_W - UI.INSET)) <= 1)
check("the note is closed", box() == nil)
local help = table.concat((s1 and s1.help) or {}, "\n")
check("where the times come from, in the \"?\"", has(help, "From top players' timing on this boss on Mythic."))
check("a draft until tested, in the \"?\"", has(help, "draft until it's tested in game"))

print("2. more lines than fit")
local many = {}
local ids = { 357170, 363916, 363534, 374968, 374227, 370960, 359816, 370537, 363916 }
for i, id in ipairs(ids) do many[i] = { t = 20 * i, ids = { id, ids[(i % #ids) + 1] } } end
plan(many)
P.draw("EXECUTION")
d = UI.planDrawn
chips = d.chips
local last = chips[#chips]
check("every line a chip: nine", #chips == #many, #chips)
local times, want = {}, {}
for i, c in ipairs(chips) do times[i] = c.time end
for i, e in ipairs(many) do want[i] = NS.Clock(e.t) end
check("  in time order", table.concat(times, " ") == table.concat(want, " "), table.concat(times, " "))
check("  no \"+N more\"", d.more == nil and #shown("hindsightMore") == 0)
check("  a second row (fixture sanity: nine don't fit on one)", (d.rows or 1) >= 2, d.rows)
local x0 = chips[1].x
local rowOK, under = true, true
for i, c in ipairs(chips) do
    if i > 1 and c.row == chips[i - 1].row then
        rowOK = rowOK and c.y == chips[i - 1].y and c.x >= chips[i - 1].x + chips[i - 1].w
    elseif i > 1 then
        -- a new row: under the one above, from the first chip's x
        rowOK = rowOK and c.x == x0 and c.y <= chips[i - 1].y - c.h
    end
    under = under and c.x + c.w <= d.buttonX - 8
end
check("  each row side by side; a new row starts under the first chip", rowOK)
check("  never under the button", under)
-- the section goes on under the last row
local secs2 = (UI.ddDrawn or {}).sections or {}
local s2b = secs2[2]
check("  the next section starts under the last row", s2b and s2b.y < last.y - last.h, s2b and (s2b.y .. " vs " .. (last.y - last.h)))
-- the note, from Copy note, still holds every line
local bm = btn()
if bm and bm.scripts and bm.scripts.OnClick then
    print = quiet; pcall(bm.scripts.OnClick, bm); print = P.realPrint
end
check("  (Copy note: the note opens)", UI.planNoteOpen == true)
P.draw("EXECUTION")
d = UI.planDrawn
local n = 0
for _ in (d.note or ""):gmatch("{time:") do n = n + 1 end
check("  and holds every line", n == #many, n)
UI.planNoteOpen = false

print("3. Copy note")
plan({ { t = 60, ids = { 357170 } }, { t = 130, ids = { 363916 } } })
P.draw("EXECUTION")
b = btn()
if b and b.scripts and b.scripts.OnClick then
    print = quiet; pcall(b.scripts.OnClick, b); print = P.realPrint
else
    UI.planNoteOpen = true
end
txt = P.draw("EXECUTION")
d = UI.planDrawn
local bx = box()
check("opened: Hide note", d.open and d.button == "Hide note" and has(txt, "Hide note"))
check("opened: MRT's note in the box", bx and bx.eb and bx.eb.__shown and bx.hindsightPlan
    and bx.hindsightPlan.note == "{time:1:00} {spell:357170}\n{time:2:10} {spell:363916}", bx and bx.hindsightPlan and bx.hindsightPlan.note)
check("opened: under the row", bx and bx.__y and bx.__y <= d.y - 32, bx and (bx.__y .. " vs " .. d.y))
check("opened: MRT and NSRT to choose from", bx and bx.mrt.__shown and bx.nsrt.__shown)
check("opened: how to copy it", has(txt, UI.PLAN_COPY))
check("opened: the chips stay", #d.chips == 2)
UI.planFormat = "nsrt"
P.draw("EXECUTION")
bx = box()
check("NSRT chosen: its note in the box", bx and bx.hindsightPlan and bx.hindsightPlan.note:find("^EncounterID:3445;") ~= nil)
UI.planNoteOpen, UI.planFormat = false, "mrt"
txt = P.draw("EXECUTION")
check("closed again: the note gone, the row back", box() == nil and #UI.planDrawn.chips == 2 and not has(txt, UI.PLAN_COPY))

print("4. nothing to plan")
plan({})
txt = P.draw("EXECUTION")
check("no lines: no row", not has(txt, "\nNEXT PULL\n") and #((UI.planDrawn or {}).chips or {}) == 0)
demo("off")
demo("key")
HindsightCharDB.view = "deep"
plan({ { t = 60, ids = { 357170 } } })
txt = P.draw("EXECUTION")
local kp = NS.SelectedPull and NS.SelectedPull()
check("a key selected (fixture sanity)", kp and kp.kind == "key")
check("a key: no plan", UI.planDrawn == nil and not has(txt, "\nNEXT PULL\n"))

NS.NextPullPlan, NS.SpellName = realNP, realSN
demo("off")
HindsightCharDB.view = "focus"
P.done("harness_planchips")
