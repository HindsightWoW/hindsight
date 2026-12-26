-- harness_trend.lua
--
-- SURVIVAL'S TREND AND THE OVERVIEW'S WHAT CHANGED (v2 1.9, AE9).
--
-- TREND compared the last 20 pulls with as few as ONE before them
-- ("0.20 deaths each, down from 1.00", green), never said how many pulls
-- the prior covered, and painted the result green or red - a verdict
-- colour on the player's own history (house rule 1). WHAT CHANGED called
-- one death going to none "PATTERN RESOLVED".
--
-- Rules checked:
--   * TREND uses two equal windows, n against n, n >= 5, and none below;
--   * the row prints both window sizes, in neutral colours (no success,
--     kill, danger or cost colour);
--   * keys (runs) follow the same rule;
--   * "resolved" needs 2 or more deaths before; one death to none is
--     "improved" (LESS OFTEN); WHAT CHANGED's labels carry no verdict colour.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
NS.Print = function() end
local emit = print
local failed = 0
local function check(name, cond, got)
    if cond then emit("  ok    " .. name)
    else
        failed = failed + 1
        emit(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
local MM = NS.MM
local T = NS.T

local function enc(deathsPerPull)
    local e = { name = "Sszorak", key = "x", pulls = {} }
    for i, n in ipairs(deathsPerPull) do
        local d = {}
        for k = 1, n do d[k] = { causeID = 1306120, spellName = "Venomous Surge", t = 30 } end
        e.pulls[i] = { date = "2026-10-24 20:00", duration = 180, success = false, deaths = d }
    end
    return e
end
local function rep(v, n) local t = {} for i = 1, n do t[i] = v end return t end

print("TREND: two equal windows, at least 5 a side")
do
    local l = rep(0, 21); l[1] = 1
    for _, i in ipairs({ 5, 9, 14, 18 }) do l[i] = 1 end
    local d = MM.BuildEncounterSummary(enc(l)).delta
    check("21 pulls: a trend is drawn", d ~= nil)
    check("the prior window is as long as the recent one",
        d and d.priorWindow == d.window, d and (tostring(d.window) .. " vs " .. tostring(d.priorWindow)))
    check("and at least 5 pulls", d and d.window >= 5, d and d.window)
    check("the recent window is the last 10 (21 pulls, n = 10)", d and d.window == 10, d and d.window)
    check("its deaths are counted, not only averaged",
        d and d.recentDeaths == 2 and d.priorDeaths == 2,
        d and (tostring(d.recentDeaths) .. "/" .. tostring(d.priorDeaths)))
    local d9 = MM.BuildEncounterSummary(enc(rep(1, 9))).delta
    check("9 pulls: no trend (4 against 4 is too few)", d9 == nil or d9.prior == nil,
        d9 and d9.window)
    local d10 = MM.BuildEncounterSummary(enc(rep(1, 10))).delta
    check("10 pulls: 5 against 5", d10 and d10.window == 5 and d10.priorWindow == 5,
        d10 and d10.window)
    local d50 = MM.BuildEncounterSummary(enc(rep(0, 50))).delta
    check("50 pulls: 20 against 20", d50 and d50.window == 20 and d50.priorWindow == 20,
        d50 and d50.window)
end

print("TREND for keys: the same rule over runs")
do
    local hist = MM.Hist()
    hist.runs = hist.runs or {}
    local runs = {}
    for i = 1, 11 do
        runs[i] = { level = 10, status = "timed", timeSec = 1800, deaths = (i == 1) and
            { { spellName = "Fall", t = 10 } } or {} }
    end
    hist.runs["k1"] = { name = "The Blinding Vale", timeLimit = 2000, runs = runs }
    local s = MM.BuildRunSummary("k1")
    local d = s and s.delta
    check("11 runs: 5 against 5, never 10 against 1",
        d and d.window == 5 and d.priorWindow == 5, d and (tostring(d.window) .. " vs " .. tostring(d.priorWindow)))
    hist.runs["k1"] = nil
end

print("TREND on the Survival tab: both sizes, neutral colours")
do
    local l = rep(0, 12)
    l[2], l[3], l[9] = 1, 1, 1
    local e = enc(l)
    local realSel, realKey = NS.SelectedEncounter, NS.SelectedDeathKey
    NS.SelectedEncounter = function() return { id = 3420, name = "Sszorak", kind = "raid" } end
    NS.SelectedDeathKey = function() return "x", e end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "SURVIVAL"
    local ok, err = pcall(NS.RefreshInner)
    check("Survival draws", ok, err)
    local trendRow
    local texts = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            texts[#texts + 1] = w.__text
        end
    end
    local plainAll = {}
    for i, t in ipairs(texts) do
        local p = t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        plainAll[i] = p
        -- both halves of the row: the windows (left) and the counts (right)
        -- UPDATED 1.10.4 (judge 14.12b): equal windows print the counts alone
        if p:find("the 6 before", 1, true) or p:find("^%d+ deaths? \194\183 %d+ deaths?$") then
            trendRow = (trendRow or "") .. t
        end
    end
    local joined = table.concat(plainAll, "\n")
    -- UPDATED the Deep dive cleanup (owner, Dec 26): TREND is Stay Alive's
    -- top line now, not a section; the same sentence, inside it
    local top = ((NS.UI.ddDrawn or {}).top or {}).text or ""
    check("the trend is in the top line", top:find("in your last 6 pulls", 1, true) ~= nil, top)
    check("the row names the recent window (6 pulls)", joined:find("ast 6 pulls", 1, true) ~= nil)
    check("and the window before it (6 pulls)", joined:find("the 6 before", 1, true) ~= nil)
    -- UPDATED 1.10.4 (judge 14.12b): "{a} deaths · {b} deaths" when the
    -- windows are equal; the per-pull rate repeated the same fact.
    -- (recent first: 1 death in the last 6, 2 in the 6 before)
    -- UPDATED Dec 23 (owner): one sentence, "1 death in your last 6
    -- pulls, 2 in the 6 before."
    check("both counts are printed (1 death, then 2)",
        top:find(" 1 death in your last 6 pulls, 2 in the 6 before.", 1, true) ~= nil, top)
    local bad = {}
    for _, tok in ipairs({ "success", "kill", "danger", "cost" }) do
        local c = T[tok]
        if c then
            local h = T.hex(c, ""):match("^|c(%x%x%x%x%x%x%x%x)")
            if h and trendRow and trendRow:lower():find(h:lower(), 1, true) then bad[#bad + 1] = tok end
        end
    end
    check("no green or red on the TREND row", trendRow and #bad == 0, table.concat(bad, ","))
    NS.SelectedEncounter, NS.SelectedDeathKey = realSel, realKey
end

print("WHAT CHANGED: resolved needs 2 or more deaths before")
do
    local w = MM.WhatChanged(enc({ 0, 1, 0, 0, 0, 0, 0, 0 }))
    local r = w and w.rows[1]
    check("1 death to none is fewer, not resolved", r and r.state == "improved", r and r.state)
    local w2 = MM.WhatChanged(enc({ 1, 1, 0, 0, 0, 0, 0, 0 }))
    local r2 = w2 and w2.rows[1]
    check("2 deaths to none is resolved", r2 and r2.state == "resolved", r2 and r2.state)
end

print("WHAT CHANGED on the Overview: no verdict colour")
do
    local e = enc({ 1, 1, 0, 0, 0, 0, 0, 0 })
    local realSel, realKey = NS.SelectedEncounter, NS.SelectedDeathKey
    NS.DemoToggle("healer")
    NS.SelectedDeathKey = function() return "x", e end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "OVERVIEW"
    pcall(NS.RefreshInner)
    local row
    for _, w in ipairs(S.widgets) do
        -- REWRITTEN (owner, Dec 22): the counts in words, not "2 \194\187 0"
        if w.__kind == "FontString" and w.__shown and w.__text:find("2 before, 0 now", 1, true) then row = w.__text end
    end
    -- UPDATED 1.10.3 (ruling 009, B5): five pulls cannot say a cause is
    -- gone (section 8 row 3), and nothing on the panel says RESOLVED or
    -- "no longer". [A 1.10.4] 14.13: nor "less often": the stopped cause
    -- reads its two counts, "2 » 0", and nothing else.
    local said = false
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and (w.__text:find("RESOLVED", 1, true)
           or w.__text:find("no longer", 1, true)) then said = true end
    end
    -- RETIRED the Deep dive cleanup (owner, Dec 26): "Deaths: what changed"
    -- left Coach Summary's Deep dive, so the stopped cause's row isn't drawn
    -- there; MM.WhatChanged's states are still checked above, and nothing
    -- on the Overview may say RESOLVED or "no longer"
    check("nothing on the Overview says a cause is resolved", not said)
    check("and the row left the page", row == nil, row)
    NS.SelectedEncounter, NS.SelectedDeathKey = realSel, realKey
    NS.DemoToggle("off")
end

emit(failed == 0 and "harness_trend: all passed"
    or ("harness_trend: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
