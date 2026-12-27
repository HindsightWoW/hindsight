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
--   4. REWRITTEN (owner, Dec 27, after 5891a0f): Casting's plan is one
--      row of time chips under the timeline again (look/screens/deepdive/
--      DDCasting.html), not the board's panel. Its checks moved, rewritten
--      for the chips, to harness_planchips.lua; here only that no path
--      draws the panel's heading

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

print("4. the plan for next pull on Casting: never the board's panel")
do
    demo("dps")
    HindsightCharDB.view = "deep"
    local realNP = NS.NextPullPlan
    NS.NextPullPlan = function() return { lines = { { t = 60, ids = { 357170 } }, { t = 130, ids = { 363916 } } },
        encID = 3445, diffName = "Mythic" } end
    local txt = P.draw("EXECUTION")
    check("drawn (fixture sanity)", UI.planDrawn ~= nil)
    check("not the panel: no \"YOUR PLAN FOR NEXT PULL\", no Draft pill", not has(txt, "YOUR PLAN FOR NEXT PULL")
        and not has(txt, "\nDraft\n"))
    NS.NextPullPlan = realNP
    demo("off")
end

HindsightCharDB.view = "focus"
P.done("harness_oldscreens")
