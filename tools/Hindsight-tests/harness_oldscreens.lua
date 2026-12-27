-- harness_oldscreens.lua
--
-- The cleanup (owner, Dec 27), item 1: no path still draws the old
-- screens. Each path gets the new layout or a one-line empty state in the
-- new style:
--   1. a fresh character in Deep dive: the first-run screen Focus shows,
--      not the old Overview (THE SHORT VERSION, BY AREA, GETTING STARTED,
--      the PULL TIMELINE note)
--   2. a dungeon with no key, in Deep dive: one line in a panel, not the
--      PULL TIMELINE note
--   3. the demo's boss pull with a dungeon selected, in Deep dive: the
--      same empty state, not the boss pull's timeline
--   4. Casting's plan for next pull: the board's panel (heading, Draft
--      pill, its line, the lines in a dark box, Copy note in amber), not
--      time chips and a half-width note box; a key draws none

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
local function has(txt, s) return txt:find(s, 1, true) ~= nil end
local OLD = { "THE SHORT VERSION", "BY AREA", "GETTING STARTED", "PULL TIMELINE", "WHAT TO LOOK AT FIRST" }
local function noOld(txt)
    for _, s in ipairs(OLD) do if has(txt, s) then return false, s end end
    return true
end
local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end

print = quiet; NS.Frame:Show(); print = P.realPrint
local list = NS.Encounters()
local raid, dung
for _, e in ipairs(list) do
    if e.kind == "dungeon" then dung = dung or e elseif not raid then raid = e end
end
check("a raid boss and a dungeon in the list (fixture sanity)", raid ~= nil and dung ~= nil)

print("1. a fresh character in Deep dive")
do
    HindsightCharDB.view = "deep"
    check("a first run (fixture sanity)", NS.IsFirstRun())
    local deep = P.draw("OVERVIEW")
    local layout = UI.coachLayout
    HindsightCharDB.view = "focus"
    local focus = P.draw("OVERVIEW")
    local fLayout = UI.coachLayout
    HindsightCharDB.view = "deep"
    -- the page under the header (each view keeps its own header line)
    local function page(t) local i = t:find(UI.FIRST_RUN_TITLE, 1, true); return i and t:sub(i) or "" end
    check("the first-run headline, sentence and button", has(deep, UI.FIRST_RUN_TITLE)
        and has(deep, UI.FIRST_RUN_TEXT) and has(deep, UI.FIRST_RUN_BUTTON))
    check("the same screen as Focus's", page(deep) ~= "" and page(deep) == page(focus), deep:sub(1, 300))
    local same = type(layout) == "table" and type(fLayout) == "table" and #layout == #fLayout and #layout > 0
    for i = 1, same and #layout or 0 do
        local a, b = layout[i], fLayout[i]
        same = same and a.key == b.key and a.x == b.x and a.y == b.y and a.w == b.w
    end
    check("laid out as Focus's (picture, words, button)", same, type(layout) == "table" and #layout)
    local ok, s = noOld(deep)
    check("none of the old Overview", ok, s)
    -- every tab's selector still works: a dungeon chosen on a fresh character
    HindsightDB.encounter = dung.id
    local d2 = P.draw("OVERVIEW")
    check("a dungeon chosen: still the first-run screen", has(d2, UI.FIRST_RUN_TITLE) and noOld(d2))
    HindsightDB.encounter = nil
end

-- not a first run: one saved pull on the raid boss
HindsightCharDB.lastPull = { encounterID = raid.id, label = raid.name, duration = 120, kind = "boss",
    castAt = {}, castID = {}, started = 0, savedAt = 1 }
HindsightCharDB.pulls = { [raid.id] = HindsightCharDB.lastPull }

print("2. a dungeon with no key, in Deep dive")
do
    check("not a first run (fixture sanity)", not NS.IsFirstRun())
    HindsightCharDB.view = "deep"
    HindsightDB.encounter = dung.id
    local txt = P.draw("OVERVIEW")
    local head = NS.NoPullText(NS.SelectedEncounter())
    check("one line: no key here yet", has(txt, head) and has(head, "No key recorded for " .. dung.name), head)
    check("the demo offered under it", has(txt, "To see a finished example first, type /hind demo."))
    check("no old note under it", not has(txt, "This dungeon is compared as a whole Mythic+ key"))
    local ok, s = noOld(txt)
    check("no PULL TIMELINE", ok, s)
    check("not the first-run screen", not has(txt, UI.FIRST_RUN_TITLE))
    HindsightDB.encounter = nil
end

print("3. the demo's boss pull with a dungeon selected, in Deep dive")
for _, scene in ipairs({ "dps", "healer" }) do
    demo(scene)
    HindsightCharDB.view = "deep"
    local keep = HindsightDB.encounter
    HindsightDB.encounter = dung.id
    local txt = P.draw("OVERVIEW")
    local lp = NS.SelectedPull and NS.SelectedPull()
    check(scene .. ": the selected pull is a boss pull (fixture sanity)", lp and lp.kind ~= "key")
    local ok, s = noOld(txt)
    check(scene .. ": no boss pull timeline", ok, s)
    check(scene .. ": the empty state, with the demo's own line", has(txt, "No key recorded for " .. dung.name)
        and has(txt, "Fills in after a Mythic+ key here.") and not has(txt, "type /hind demo"))
    HindsightDB.encounter = keep
    demo("off")
end
do
    -- the demo's key still draws its run
    demo("key")
    HindsightCharDB.view = "deep"
    local txt = P.draw("OVERVIEW")
    local kp = NS.SelectedPull and NS.SelectedPull()
    check("the demo's key is a key (fixture sanity)", kp and kp.kind == "key")
    check("the demo's key: its run, not the empty state", not has(txt, "No key recorded") and noOld(txt))
    demo("off")
end

print("4. the plan for next pull on Casting")
do
    demo("dps")
    HindsightCharDB.view = "deep"
    local realNP, realSN = NS.NextPullPlan, NS.SpellName
    NS.SpellName = function(id)
        if id == 363916 then return "Obsidian Scales" end
        if id == 357170 then return "Time Dilation" end
        return realSN and realSN(id)
    end
    NS.NextPullPlan = function() return { lines = { { t = 60, ids = { 357170 } }, { t = 130, ids = { 363916 } } },
        encID = 3445, diffName = "Mythic" } end
    UI.planNoteOpen, UI.planFormat = false, "mrt"
    local txt = P.draw("EXECUTION")
    local d = UI.planDrawn
    check("drawn", d ~= nil)
    check("the heading in quiet capitals", has(txt, "YOUR PLAN FOR NEXT PULL") and d.title == "YOUR PLAN FOR NEXT PULL")
    check("the Draft pill", d.draft == "Draft" and has(txt, "\nDraft\n"))
    check("its line", has(txt, "From top players' timing on this boss on Mythic. Paste it into your MRT or NSRT personal note."))
    -- the lines, one a row inside the dark box, in order
    local box
    for _, w in ipairs(S.widgets) do
        if w.hsTag == "nextplan" and w.__shown then box = w end
    end
    check("the dark box is shown", box ~= nil)
    local rows = {}
    for _, fs in ipairs(box and box.rows or {}) do
        if fs.__shown then rows[#rows + 1] = P.plain(fs.__text) end
    end
    check("one line a row, in time order", rows[1] == "1:00 Time Dilation" and rows[2] == "2:10 Obsidian Scales"
        and #rows == 2, table.concat(rows, " | "))
    check("the box takes the page's width", box and box.__w and box.__w >= UI.CONTENT_W - 2 * UI.INSET - 1, box and box.__w)
    local chips = 0
    for _, c in ipairs((UI.ddDrawn or {}).chips or {}) do
        if c.text == rows[1] or c.text == rows[2] then chips = chips + 1 end
    end
    check("no time chips any more", chips == 0, chips)
    check("the note box is closed", box and not (box.eb and box.eb.__shown))
    -- Copy note: amber, at the bottom right of the panel
    local btn
    for _, w in ipairs(S.widgets) do
        if w.hindsightPlanButton and w.__shown then btn = w end
    end
    check("Copy note, amber", btn ~= nil and btn.style == "amber" and P.plain(btn.txt.__text) == "Copy note"
        and d.button == "Copy note")
    -- a label with no anchor is never drawn in game: it sits on the button
    check("its label is the button's own, anchored", btn and btn.txt.__parent == btn
        and rawget(btn.txt, "__anch") and rawget(btn.txt, "__anch").CENTER)
    check("no arrow on it, as the board's", btn and btn.arrow and not btn.arrow.__shown)
    check("the plan after the cooldown section: its heading below section 1's lines",
        (txt:find("YOUR PLAN FOR NEXT PULL", 1, true) or 0) > (txt:find(UI.DD_Q.cooldowns, 1, true) or 1e9))
    -- open: the note in the box, selectable, with the format toggles
    if btn and btn.scripts and btn.scripts.OnClick then
        print = quiet; pcall(btn.scripts.OnClick, btn); print = P.realPrint
    else
        UI.planNoteOpen = true
    end
    txt = P.draw("EXECUTION")
    d = UI.planDrawn
    check("opened: Hide note", d.open and d.button == "Hide note" and has(txt, "Hide note"))
    check("opened: the note in the box", box and box.eb and box.eb.__shown and box.hindsightPlan
        and box.hindsightPlan.note == "{time:1:00} {spell:357170}\n{time:2:10} {spell:363916}", box and box.hindsightPlan and box.hindsightPlan.note)
    check("opened: MRT and NSRT to choose from", box and box.mrt.__shown and box.nsrt.__shown)
    check("opened: the lines give way to the note", box and not (box.rows[1] and box.rows[1].__shown))
    check("opened: how to copy it", has(txt, UI.PLAN_COPY))
    UI.planFormat = "nsrt"
    P.draw("EXECUTION")
    check("NSRT chosen: its note in the box", box.hindsightPlan and box.hindsightPlan.note:find("^EncounterID:3445;") ~= nil)
    UI.planNoteOpen, UI.planFormat = false, "mrt"
    txt = P.draw("EXECUTION")
    check("closed again: the lines back", box.rows[1].__shown and not box.eb.__shown and not has(txt, UI.PLAN_COPY))
    -- no lines: no panel
    NS.NextPullPlan = function() return { lines = {}, encID = 3445, diffName = "Mythic" } end
    txt = P.draw("EXECUTION")
    check("no lines: no panel", not has(txt, "YOUR PLAN FOR NEXT PULL"))
    NS.NextPullPlan, NS.SpellName = realNP, realSN
    demo("off")
    -- a key draws no plan
    demo("key")
    HindsightCharDB.view = "deep"
    NS.NextPullPlan = function() return { lines = { { t = 60, ids = { 357170 } } }, encID = 3445, diffName = "Mythic" } end
    txt = P.draw("EXECUTION")
    local kp = NS.SelectedPull and NS.SelectedPull()
    check("a key selected (fixture sanity)", kp and kp.kind == "key")
    check("a key: no plan", UI.planDrawn == nil and not has(txt, "YOUR PLAN FOR NEXT PULL"))
    NS.NextPullPlan = realNP
    demo("off")
end

HindsightCharDB.view = "focus"
P.done("harness_oldscreens")
