-- harness_firstrun_focus.lua
--
-- First run in Focus (release 1, task 10; SPEC-2.0, "The screens"):
-- before the first pull, Coach Summary is one sentence and a "See an
-- example" button. The button opens the demo for the player's own role,
-- and every role's example leads with a real fix - the healer's and the
-- tank's raid examples too, whose deaths used to fall in a wipe's last
-- seconds, where they don't count.
--
--   - a fresh character: the sentence and the button, nothing else; under
--     90 words, 12 px or larger, nothing overlapping
--   - the button opens the example for the player's role
--   - every role's raid and key example leads with a fix (rung 1 to 6)
--   - leaving the example brings the first run back; a pull ends it
--
-- Prints the first-run text and each role's example (the report).

local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end

-- a fresh character, as harness_firstrun starts one
HindsightDB, HindsightCharDB = {}, { view = "focus" }
MythicMirrorDB, MythicMirrorCharDB = nil, nil
print = quiet
S.fire("ADDON_LOADED", "Hindsight")
S.fire("PLAYER_LOGIN")
NS.Frame:Show()
print = P.realPrint
HindsightCharDB.view = "focus"

local function has(lines, s)
    for _, l in ipairs(lines) do if tostring(l):find(s, 1, true) then return true end end
    return false
end
local function firstRunScreen()
    P.draw("OVERVIEW")
    return C.check(NS, UI.content.firstRun)
end

print("1. a fresh character")
check("it is a first run", NS.IsFirstRun() == true)
local bad, words, lines = firstRunScreen()
P.realPrint("    FIRST RUN: " .. table.concat(lines, " | "))
check("the sentence", has(lines, UI.FIRST_RUN_TEXT))
check("the button: \"See an example\"", has(lines, "See an example"))
-- UPDATED task 10c: the look adds a headline over the sentence (owner's
-- diff, "Pull a boss or run a key"); still nothing else
check("the headline", UI.FIRST_RUN_TITLE and has(lines, UI.FIRST_RUN_TITLE))
check("nothing else on the screen", #lines == 3, #lines)
check("one sentence", select(2, UI.FIRST_RUN_TEXT:gsub("[%.!?]", "")) == 1)
check("under 90 words, 12 px or larger, nothing overlapping", #bad == 0 and words < 90, bad[1] or words)
check("no coach card behind it", not (UI.content.coachSummary and UI.content.coachSummary:IsShown()))

print("2. the button opens the example for your role")
local btn = UI.firstRunParts.button
print = quiet; btn.scripts.OnClick(btn); print = P.realPrint
check("the example is on", NS.DemoScene ~= nil)
check("... for your role", NS.DemoScene and NS.DemoScene.role == NS.PlayerRole(), NS.DemoScene and NS.DemoScene.role)
check("... on a raid boss", (NS.SelectedEncounter() or {}).kind ~= "dungeon")
P.draw("OVERVIEW")
check("Coach Summary shows the example's card, not the first run",
    UI.content.coachSummary:IsShown() and not UI.content.firstRun:IsShown())
print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.draw("OVERVIEW")
check("leaving the example brings the first run back", NS.IsFirstRun() and UI.content.firstRun:IsShown())

print("3. every role's example leads with a real fix")
for _, d in ipairs({ "dps", "healer", "tank", "dps key", "healer key", "tank key" }) do
    print = quiet; NS.DemoToggle(d); print = P.realPrint
    local head = NS.Coach()[1] or {}
    P.realPrint(string.format("    EXAMPLE %-10s %s | %s", d, tostring(head.title), tostring(head.proof)))
    check(d .. ": a fix (rung 1 to 6), with its proof", head.rung and head.rung <= 6 and head.proof and head.proof ~= "",
        tostring(head.rung) .. " " .. tostring(head.title))
    P.draw("OVERVIEW")
    local b2, w2 = C.check(NS)
    -- UPDATED task 12b (owner, Dec 22): Coach Summary allows 120 words (was 90)
    check(d .. ": the card is sound", #b2 == 0 and w2 <= 120, b2[1] or w2)
end
-- UPDATED task 12b part 3 (owner, Dec 22): a healer may now get a casting
-- fix for a spell top players press whenever it's ready, and casting
-- (rung 4) comes before an early death (rung 5) on the ladder. The healer
-- example's lead is that fix; its death still counts and is still on the
-- list, in Stay Alive, which is what this check was for.
print = quiet; NS.DemoToggle("tank"); print = P.realPrint
do
    local head = NS.Coach()[1] or {}
    check("tank raid: leads with its death, in Stay Alive", head.tab == "SURVIVAL" and head.cause ~= nil, head.title)
end
print = quiet; NS.DemoToggle("healer"); print = P.realPrint
do
    local list = NS.Coach()
    local head = list[1] or {}
    local death
    for _, it in ipairs(list) do if it.tab == "SURVIVAL" and it.cause ~= nil then death = it break end end
    local ready
    for _, r in ipairs((NS.RotationDiff() or {}).ratesAll or {}) do
        if r.id == head.spellID then ready = NS.CoachReadyCast(r) end
    end
    check("healer raid: leads with a ready-whenever spell's casting fix, or its death",
        (head.tab == "SURVIVAL" and head.cause ~= nil) or (head.rung == 4 and ready == true), head.title)
    check("healer raid: its death still counts, in Stay Alive", death ~= nil)
end
print = quiet; NS.DemoToggle("dps"); print = P.realPrint
check("dps raid: still leads with its casting", (NS.Coach()[1] or {}).tab == "EXECUTION")
print = quiet; NS.DemoToggle("off"); print = P.realPrint

print("4. a pull ends the first run")
HindsightCharDB.lastPull = { duration = 120, label = "Ula'tek" }
P.draw("OVERVIEW")
check("no first run once a pull is saved", not NS.IsFirstRun() and not UI.content.firstRun:IsShown())
HindsightCharDB.lastPull = nil

P.done("harness_firstrun_focus")
