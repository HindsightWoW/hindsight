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
    if w.__kind == "Texture" and w.__parent == mm and w.__rgba and w.__shown then marks = marks + 1 end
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

-- task 10c: the look's pieces fall back to flat fills and borders
print("4. Coach Summary's states, with the look's images missing")
print = quiet; NS.DemoToggle("tank"); print = P.realPrint
local realCoach = NS.Coach
local fixItem = { id = "f", rung = 2, title = "Watch for Caustic Waves", proof = "4 of your last 10 counted deaths",
    check = "x", basis = "y", tab = "SURVIVAL", cause = "Caustic Waves",
    follow = { since = 2, streak = 2, of = 3, moment = 72, last = "past" } }
local states = {
    { "a fix, followed", { fixItem, { id = "q", rung = 6, title = "Check 4 talents", proof = "p", tab = "BUILD" } } },
    { "fixed", { { id = "x", rung = 2, fixed = true, title = "Keep it up: Caustic Waves is fixed",
        proof = "3 pulls in a row past 1:12 without it", tab = "SURVIVAL", cause = "Caustic Waves" } } },
    { "on track", { { id = "x", rung = 7, compared = true, title = "Keep going. Nothing stands out.",
        proof = "Checked: deaths, casts and talents", tab = "EXECUTION" } } },
    { "nothing stands out", { { id = "x", rung = 7, title = "Keep going. Nothing stands out.",
        proof = "Checked: deaths", tab = "OVERVIEW" } } },
}
for _, st in ipairs(states) do
    NS.Coach = function() return st[2] end
    local okD, e = pcall(P.draw, "OVERVIEW")
    local b3 = okD and C.check(NS) or { tostring(e) }
    local card = UI.coachParts.card
    check(st[1] .. ": draws, sound, on a flat card", okD and #b3 == 0 and not card.round.round
        and card.round.flat.__shown, b3[1])
end
local card = UI.coachParts.card
NS.Coach = function() return states[1][2] end
P.draw("OVERVIEW")
check("the amber button still says where it goes, without its arrow",
    card.button.__shown and P.plain(card.link.__text) == "Open Stay Alive" and not card.button.arrow.__shown)
check("the rail's lit row is a flat card", not UI.tabButtons["row:OVERVIEW"].active.round
    and UI.tabButtons["row:OVERVIEW"].active.flat.__shown)
-- (the stub fails every file here, the game's own too; in game the close
-- button falls back to the game's stop glyph)
print = quiet; UI.closeButton.scripts.OnClick(UI.closeButton); print = P.realPrint
check("close still closes", not NS.Frame:IsShown())
print = quiet; NS.Frame:Show(); print = P.realPrint
check("the picker keeps its glyph", UI.dropdown.arrow.__shown and not UI.dropdown.chevron.__shown)
NS.Coach = realCoach
print = quiet; NS.DemoToggle("off"); print = P.realPrint

P.done("harness_art_missing")
