-- harness_art_missing.lua
--
-- If an image doesn't load, the screen still works (release 1, task 10).
-- Every SetTexture here fails, as a missing or unreadable file does in
-- game: nothing is drawn and nothing errors. Then:
--
--   - the addon loads with no error
--   - the first run still says its sentence and offers its button, and
--     the button still opens the example
--   - the tabs still name themselves; the minimap button keeps its drawn
--     mark; the window keeps its wordmark
--   - every Focus screen draws, sound, for every role's example

SWEEP_ART_FAILS = true
local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local function has(lines, s)
    for _, l in ipairs(lines) do if tostring(l):find(s, 1, true) then return true end end
    return false
end

check("the addon loads with no error", #S.loadErr == 0, S.loadErr[1])
check("no image loaded", UI.titleLogo:GetTexture() == nil and UI.tabButtons["row:OVERVIEW"].icon:GetTexture() == nil)
-- read before any draw: the test's draw clears every string first
local tabNames = {}
for _, key in ipairs({ "OVERVIEW", "EXECUTION", "SURVIVAL", "SETTINGS" }) do
    local b = UI.tabButtons["row:" .. key]
    tabNames[key] = b and P.plain(b.txt.__text) or ""
end

print("1. the first run")
HindsightCharDB.view = "focus"
HindsightCharDB.lastPull, HindsightCharDB.pulls = nil, nil
MythicMirrorCharDB.encounters, MythicMirrorCharDB.runs = {}, {}
local ok, err = pcall(P.draw, "OVERVIEW")
check("draws", ok, err)
local bad, _, lines = C.check(NS, UI.content.firstRun)
check("the sentence and the button, sound", #bad == 0 and has(lines, UI.FIRST_RUN_TEXT) and has(lines, "See an example"),
    bad[1])
local btn = UI.firstRunParts.button
print = quiet; btn.scripts.OnClick(btn); print = P.realPrint
check("the button opens the example", NS.DemoScene ~= nil)
print = quiet; NS.DemoToggle("off"); print = P.realPrint

print("2. the window's own parts")
for _, key in ipairs({ "OVERVIEW", "EXECUTION", "SURVIVAL", "SETTINGS" }) do
    check(key .. ": the tab still names itself: " .. tabNames[key], tabNames[key] ~= "")
end
local mm = rawget(_G, "HindsightMinimapButton")
local marks = 0
for _, w in ipairs(S.widgets) do
    if w.__kind == "Texture" and w.__parent == mm and w.__rgba then marks = marks + 1 end
end
check("the minimap button keeps its drawn mark", marks >= 3, marks)

print("3. every role's example, every Focus screen")
for _, d in ipairs({ "dps", "healer", "tank", "dps key" }) do
    print = quiet; NS.DemoToggle(d); print = P.realPrint
    local okAll, why = true, nil
    for _, tab in ipairs({ "OVERVIEW", "EXECUTION", "SURVIVAL", "SETTINGS" }) do
        local okT, e = pcall(P.draw, tab)
        if not okT then okAll, why = false, tab .. ": " .. tostring(e) end
    end
    P.draw("OVERVIEW")
    local b2 = C.check(NS)
    check(d .. ": every screen draws; the fix card is sound", okAll and #b2 == 0, why or b2[1])
end
print = quiet; NS.DemoToggle("off"); print = P.realPrint

P.done("harness_art_missing")
