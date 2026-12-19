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
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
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
-- The row whose text reads s, for its click script.
local function rowFor(s)
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and has(w.__text, s) then
            local p = w.__parent
            if p and p.scripts and p.scripts.OnMouseUp then return p end
        end
    end
end

print("F1: the real defaults")
local c = MythicMirrorCharDB or {}
check("InitDB ran: Healthstone is tracked by default (fixture)",
    type(c.defItems) == "table" and c.defItems[1] == 5512, c.defItems and #c.defItems)

print("F2: the guide on a fresh character")
check("NS.IsFirstRun is true", NS.IsFirstRun and NS.IsFirstRun() == true)
local ov = render()
check("GETTING STARTED is drawn", has(ov, "GETTING STARTED"))
check("it offers the demo", has(ov, "/hind demo"))
check("step 1 says defensives are detected", has(ov, "1. Your defensives are detected"))
check("step 1 says where to check them", has(ov, "Check them in Settings"))
check("step 1 no longer asks the player to set them",
    not has(ov, "Set your defensives"))
check("step 3 names the card", has(ov, "WHAT TO LOOK AT FIRST shows where to start"))
check("step 3 no longer names the removed findings list",
    not has(ov, "findings list"))
check("the demo line comes before the steps",
    (ov:find("/hind demo", 1, true) or 1e9) < (ov:find("1. Your defensives", 1, true) or 0))

print("F3: the demo from the guide")
local demoRow = rowFor("/hind demo")
check("the demo line is clickable", demoRow ~= nil)
if demoRow then
    pcall(demoRow.scripts.OnMouseUp, demoRow)
    check("clicking it starts the demo", NS.DemoScene ~= nil)
    check("no guide inside the demo", not has(render(), "GETTING STARTED"))
    NS.DemoToggle("off")
    check("the demo leaves no pull behind", not (HindsightCharDB and HindsightCharDB.lastPull))
    check("the guide is back after the demo", has(render(), "GETTING STARTED"))
end

print("F4: gone once there is history")
HindsightCharDB.lastPull = { savedAt = 1, duration = 200, counts = {} }
check("a pull: no guide", NS.IsFirstRun() == false and not has(render(), "GETTING STARTED"))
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
