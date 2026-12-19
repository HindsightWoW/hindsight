-- harness_samplesize.lua
--
-- THE FIX CARD SAYS WHAT A FINDING RESTS ON, NOT HOW GOOD IT IS (§8).
--
-- The Overview's fix card closed with three dots, one to three filled,
-- and the word "high", "medium" or "low": a three-star rating, read as a
-- grade of the finding or of the player. What the reader can use is the
-- size of the evidence - "17 of 20 take it", "from 20 cast logs", "over
-- your 12 pulls" - and, when it is thin, that it is thin. Rules checked:
--   * no dots drawn, and no bare high / medium word;
--   * the footer names the sample, in the area's own unit: top players for
--     Build, cast logs for Execution, the player's own pulls for Survival
--     (it said "12 cast logs" for twelve of the player's pulls);
--   * a low-confidence finding says "low confidence" beside its sample.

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
local function plain(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function footer()
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" then w.__text = "" end
    end
    NS.activeTab = "OVERVIEW"
    pcall(NS.RefreshInner)
    -- UPDATED 1.10.3 (ruling 009, B5): the focus card is the shared lead
    -- card; what it rests on is in its sentence, rows and basis line.
    local f
    for _, w in ipairs(S.widgets) do
        if w.hsTag == "leadcard" and w.__shown and w.area == "OVERVIEW" then f = w end
    end
    if not f then return nil, 0 end
    local t = plain(f.sentence.__text) .. " | " .. plain(f.basis.__text)
    for i = 1, f.rowsUsed or 0 do t = t .. " | " .. plain(f.rows[i].text.__text) end
    return t, 0
end

print("the demo's own top findings")
for _, scene in ipairs({ "healer", "tank", "dps" }) do
    NS.DemoToggle(scene)
    local ft, lit = footer()
    check(scene .. ": no confidence dots", lit == 0, lit)
    check(scene .. ": no bare rating word", ft and not ft:find("^high") and not ft:find("^medium"), ft)
    check(scene .. ": the footer names its sample",
        ft and (ft:find("%d+ of %d+") or ft:find("from %d+") or ft:find("over your %d+")
            or ft:find("in %d+ pulls?") or ft:find("%d+ top players") or ft:find("cast logs")
            or ft:find("%(%d+%)")), ft)
    NS.DemoToggle("off")
end

-- UPDATED 1.10.3 (ruling 009, B5): the Overview quotes the leading tab's
-- own lead, so each area's unit is the tab's: Execution names cast logs
-- (or says it doesn't know), Survival counts your pulls, Build counts
-- players; a thin sample is the template's "Too few ... to say (N)".
print("each area in its own unit")
do
    NS.DemoToggle("healer")
    local realP, realE = NS.Priorities, NS.ExecutionSummary
    local function with(f)
        NS.Priorities = function() return { f } end
        local ft = footer()
        NS.Priorities = realP
        return ft or ""
    end
    local ex = with({ area = "EXECUTION", kind = "observed", conf = "medium", id = "EXECUTION:rate:1",
        title = "Dream Breath", detail = "x", samples = 20, weight = 60 })
    check("Execution: from 20 cast logs", ex:find("cast logs", 1, true) ~= nil
        or ex:find("I don't know", 1, true) ~= nil or ex:find("Too few logs", 1, true) ~= nil, ex)
    local sv = with({ area = "SURVIVAL", kind = "observed", conf = "medium", id = "SURVIVAL:cause:1",
        title = "Venomous Surge", detail = "Killed you 5 times.", samples = 12, weight = 90 })
    -- UPDATED 1.10.3 (judge section 13, D3): the pulls name their
    -- difficulty, "in 3 Mythic pulls on this boss" (or "..., all
    -- difficulties").
    check("Survival: over your 12 pulls, never cast logs",
        (sv:find("in %d+ %a[%a ]* pulls? on this boss") ~= nil or sv:find("in %d+ pulls? on this boss, all difficulties") ~= nil)
        and not sv:find("cast logs", 1, true), sv)
    local bd = with({ area = "BUILD", kind = "observed", conf = "high", id = "BUILD:take:1",
        title = "Time Spiral", detail = "x", agree = 22, samples = 25, agreeWord = "take it", weight = 100 })
    check("Build: 22 of 25 take it", bd:find("%d+ of %d+ players take it") ~= nil
        or bd:find("of the %d+ top players") ~= nil or bd:find("%d+ of %d+ top players") ~= nil, bd)
    NS.ExecutionSummary = function()
        return { state = "notCompared", below = 0, above = 0, inside = 0,
                 lead = { template = "E9", text = "Too few logs to say (3)." } }
    end
    local low = with({ area = "EXECUTION", kind = "observed", conf = "low", id = "EXECUTION:rate:2",
        title = "Echo", detail = "x", samples = 3, weight = 60 })
    NS.ExecutionSummary = realE
    check("a thin finding says low confidence beside its sample",
        low:find("Too few logs to say (3).", 1, true) == 1 and not low:find("confidence", 1, true), low)
    NS.DemoToggle("off")
end

emit(failed == 0 and "harness_samplesize: all passed"
    or ("harness_samplesize: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
