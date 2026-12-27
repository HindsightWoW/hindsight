-- harness_firstrun.lua
--
-- C4 (ruling 001): THE FIRST-RUN GUIDE SHOWS ON A FRESH CHARACTER.
--
-- The guide used to need zero defensives AND zero items, but the real
-- InitDB tracks Healthstone by default, so it never showed. The old stub
-- started characters with an empty item list and hid that. Here the
-- saved variables start EMPTY and the addon's own InitDB fills them, so
-- the test sees the defaults a player gets.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pinned the 1.10.4 Overview, which Deep
-- dive drew unchanged; Coach Summary in Focus is harness_summary's.
-- REWRITTEN (the cleanup, owner, Dec 27): Deep dive's fresh character
-- now gets the first-run screen Focus shows (headline, sentence, "See an
-- example"), not the old Overview's GETTING STARTED steps, so F2 and F3
-- check that screen and its button. F1 and F4 (the defaults, and when a
-- character stops being new) are unchanged.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
NS.Print = function() end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

for _, e in ipairs(S.loadErr) do print("  load error: " .. e) end

-- A fresh character: nothing saved. InitDB runs on ADDON_LOADED.
HindsightDB, HindsightCharDB = {}, { view = "deep" }   -- Deep dive: see the top
MythicMirrorDB, MythicMirrorCharDB = nil, nil
S.fire("ADDON_LOADED", "Hindsight")
S.fire("PLAYER_LOGIN")

local function render()
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" then w.__text = "" end
    end
    NS.activeTab = "OVERVIEW"
    local ok, err = pcall(NS.RefreshInner)
    if not ok then print("  draw error: " .. tostring(err)) end
    local all = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
    end
    return "\n" .. table.concat(all, "\n") .. "\n"
end
local function has(txt, s) return txt:find(s, 1, true) ~= nil end

print("F1: the real defaults")
local c = MythicMirrorCharDB or {}
check("InitDB ran: Healthstone is tracked by default (fixture)",
    type(c.defItems) == "table" and c.defItems[1] == 5512, c.defItems and #c.defItems)

print("F2: the first-run screen on a fresh character")
local UI = NS.UI
check("NS.IsFirstRun is true", NS.IsFirstRun and NS.IsFirstRun() == true)
local ov = render()
check("the headline", has(ov, UI.FIRST_RUN_TITLE))
check("the sentence", has(ov, UI.FIRST_RUN_TEXT))
check("the button", has(ov, UI.FIRST_RUN_BUTTON))
check("the screen is shown", UI.content.firstRun and UI.content.firstRun:IsShown())
check("not the old guide", not has(ov, "GETTING STARTED") and not has(ov, "1. Your defensives"))
check("no By area, no pull timeline, no short version", not has(ov, "BY AREA")
    and not has(ov, "PULL TIMELINE") and not has(ov, "THE SHORT VERSION"))

print("F3: the demo from the first-run screen")
local btn = UI.firstRunParts and UI.firstRunParts.button
check("the button is clickable", btn and btn.scripts and btn.scripts.OnClick ~= nil)
if btn and btn.scripts and btn.scripts.OnClick then
    pcall(btn.scripts.OnClick, btn)
    check("clicking it starts the demo", NS.DemoScene ~= nil)
    check("no first-run screen inside the demo", not has(render(), UI.FIRST_RUN_TITLE))
    NS.DemoToggle("off")
    check("the demo leaves no pull behind", not (HindsightCharDB and HindsightCharDB.lastPull))
    check("the first-run screen is back after the demo", has(render(), UI.FIRST_RUN_TITLE))
end

print("F4: gone once there is history")
HindsightCharDB.lastPull = { savedAt = 1, duration = 200, counts = {} }
check("a pull: no first-run screen", NS.IsFirstRun() == false and not has(render(), UI.FIRST_RUN_TITLE))
HindsightCharDB.lastPull = nil
MythicMirrorCharDB.encounters = { ["3009"] = { pulls = {} } }
check("encounter history alone: no guide", NS.IsFirstRun() == false)
MythicMirrorCharDB.encounters = {}
MythicMirrorCharDB.runs = { { deaths = {} } }
check("a key's history alone: no guide", NS.IsFirstRun() == false)
MythicMirrorCharDB.runs = {}
MythicMirrorCharDB.defensives = { 22812 }
check("defensives do not hide the guide", NS.IsFirstRun() == true)

print(failed == 0 and "harness_firstrun: PASS" or ("harness_firstrun: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
