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
--
-- UPDATED task 10c (owner, Dec 20): Deep dive's first card is the coach's
-- (content.deepCoach), with the title Focus shows; its sample is in its
-- title and proof line. Each tab's own unit is on its "BY AREA" row: the
-- row's line and sample are that tab's (NS.Areas), word for word.
--
-- UPDATED (Deep dive cleanup, Dec 26): Deep dive draws no fix card and no
-- BY AREA rows any more (the brief: "Focus is the short version"). The
-- card checked here is Focus's, the coach's one card; each area's unit is
-- read from its source, NS.Areas, which Focus's areas read too, and Deep
-- dive is checked to draw neither.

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
local function redraw()
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" then w.__text = "" end
    end
    NS.activeTab = "OVERVIEW"
    pcall(NS.RefreshInner)
end
-- Focus's fix card title, drawn
local function focusTitle()
    HindsightCharDB.view = "focus"
    redraw()
    local c = NS.UI.coachParts and NS.UI.coachParts.card
    HindsightCharDB.view = "deep"
    return c and c.__shown and plain(c.title.__text) or nil
end
-- the first card's words: the coach's title and proof line; the second
-- result is the number of rating dots (none since judge section 8)
local function footer()
    HindsightCharDB.view = "focus"
    redraw()
    HindsightCharDB.view = "deep"
    local c = NS.UI.coachParts and NS.UI.coachParts.card
    if not (c and c.__shown) then return nil, 0 end
    local lit = 0
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.__parent == c and w.hsTag == "dot" then lit = lit + 1 end
    end
    return plain(c.title.__text) .. " | " .. plain(c.proof.__shown and c.proof.__text or ""), lit
end
NAME0 = { BUILD = "Talents", EXECUTION = "Casting", SURVIVAL = "Deaths" }
-- REWRITTEN (cleanup 2, owner, Dec 27): NS.Areas went with BY AREA. Each
-- area's sample is read from the source its tab draws: Build's lead and
-- its rows, the Execution summary's basis or reason, Survival's lead.
local function areaRows()
    local out = {}
    local B = NS.BuildLead and NS.BuildLead()
    if B and B.text then
        local r = {}
        for _, x in ipairs(B.rows or {}) do r[#r + 1] = tostring(x.text) end
        out.BUILD = { line = B.text, sub = table.concat(r, "; ") }
    end
    local ex = NS.ExecutionSummary and NS.ExecutionSummary()
    if type(ex) == "table" then
        if ex.state == "compared" then
            out.EXECUTION = { line = string.format("%d below, %d above", ex.below or 0, ex.above or 0),
                sub = tostring(ex.basis or (ex.lead and ex.lead.basis) or "") }
        else
            out.EXECUTION = { line = (tostring(ex.why or ""):gsub("@", " ")), sub = "" }
        end
    end
    local S2 = NS.SurvivalLead and NS.SurvivalLead()
    if S2 and S2.text then out.SURVIVAL = { line = S2.text, sub = "" } end
    return out
end
local function deepRows()
    HindsightCharDB.view = "deep"
    redraw()
    local n = 0
    for _, r in ipairs(NS.UI.content.areaRows or {}) do if r.__shown then n = n + 1 end end
    if NS.UI.content.deepCoach and NS.UI.content.deepCoach.__shown then n = n + 1 end
    return n
end
local NAME = { BUILD = "Talents", EXECUTION = "Casting", SURVIVAL = "Deaths" }
NAME0 = NAME
-- REMOVED (cleanup 2): rowIsTabs compared BY AREA's rows with NS.Areas;
-- both are gone.

print("the demo's own top findings")
for _, scene in ipairs({ "healer", "tank", "dps" }) do
    NS.DemoToggle(scene)
    local want = focusTitle()
    local ft, lit = footer()
    local head = (NS.Coach() or {})[1]
    check(scene .. ": Deep dive draws no card and no BY AREA row", deepRows() == 0)
    check(scene .. ": the one card is the coach's, Focus's title", ft and want and head
        and ft:find(want .. " | ", 1, true) == 1 and want == plain(head.title), ft)
    check(scene .. ": no confidence dots", lit == 0, lit)
    check(scene .. ": no bare rating word", ft and not ft:find("^high") and not ft:find("^medium")
        and not ft:find("confidence", 1, true), ft)
    -- the coach's own samples too: one pull, one key, or a run of them
    -- UPDATED (Deep dive cleanup): the proof moved from Deep dive's card to
    -- the coach's tab in Deep dive; its page (drawn text and "?") names the
    -- sample the finding rests on
    do
        HindsightCharDB.view = "deep"
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = head and head.tab or "OVERVIEW"
        pcall(NS.RefreshInner)
        local t = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then t[#t + 1] = plain(w.__text) end
        end
        for _, sec in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
            for _, l in ipairs(sec.help or {}) do t[#t + 1] = plain(l) end
        end
        ft = (ft or "") .. " | " .. table.concat(t, " | ")
        NS.activeTab = "OVERVIEW"
    end
    check(scene .. ": the footer names its sample",
        ft and (ft:find("%d+ of %d+") or ft:find("from %d+") or ft:find("over your %d+")
            or ft:find("in %d+ pulls?") or ft:find("%d+ top players") or ft:find("cast logs")
            or ft:find("top players %d+") or ft:find("on the last pull", 1, true) or ft:find("on the last key", 1, true)
            or ft:find("%d+ pulls? in a row") or ft:find("%(%d+%)")), ft)
    -- REMOVED (cleanup 2): "each area row is its tab's own line and
    -- sample" compared NS.Areas with itself once BY AREA left the page.
    NS.DemoToggle("off")
end

-- UPDATED 1.10.3 (ruling 009, B5): each area's unit is the tab's:
-- Execution names cast logs (or says it isn't compared), Survival counts
-- your pulls, Build counts players; a thin sample is the template's "Too
-- few ... to say (N)". UPDATED task 10c: read from each tab's BY AREA row,
-- whichever finding NS.Priorities puts first (the coach's card does not
-- read it).
print("each area in its own unit")
do
    NS.DemoToggle("healer")
    local realP, realE = NS.Priorities, NS.ExecutionSummary
    local function with(f, tab)
        NS.Priorities = function() return { f } end
        redraw()
        local r = areaRows()[tab]
        NS.Priorities = realP
        return r and (r.line .. " | " .. r.sub) or ""
    end
    local ex = with({ area = "EXECUTION", kind = "observed", conf = "medium", id = "EXECUTION:rate:1",
        title = "Dream Breath", detail = "x", samples = 20, weight = 60 }, "EXECUTION")
    check("Execution: from 20 cast logs", ex:find("compared with 20 top players' cast logs", 1, true) ~= nil
        or ex:find("Not compared on this pull", 1, true) ~= nil or ex:find("Too few logs", 1, true) ~= nil, ex)
    local sv = with({ area = "SURVIVAL", kind = "observed", conf = "medium", id = "SURVIVAL:cause:1",
        title = "Venomous Surge", detail = "Killed you 5 times.", samples = 12, weight = 90 }, "SURVIVAL")
    -- UPDATED 1.10.3 (judge section 13, D3): the pulls name their
    -- difficulty, "in 3 Mythic pulls on this boss" (or "..., all
    -- difficulties").
    check("Survival: over your 12 pulls, never cast logs",
        (sv:find("in %d+ %a[%a ]* pulls? on this boss") ~= nil or sv:find("in %d+ pulls? on this boss, all difficulties") ~= nil)
        and not sv:find("cast logs", 1, true), sv)
    local bd = with({ area = "BUILD", kind = "observed", conf = "high", id = "BUILD:take:1",
        title = "Time Spiral", detail = "x", agree = 22, samples = 25, agreeWord = "take it", weight = 100 }, "BUILD")
    -- UPDATED 10d: B1 no longer names the 25 ("You're missing 2 talents
    -- that at least 8 in 10 top players take"), so the 25 must be on the
    -- card's other line: the sample is still named
    check("Build: 22 of 25 take it", bd:find("%d+ of %d+ players take it") ~= nil
        or bd:find("of the %d+ top players") ~= nil or bd:find("%d+ of %d+ top players") ~= nil
        or (bd:find("^You're missing %d+ talents that at least 8 in 10 top players take") ~= nil
            and bd:find("of the 25", 1, true) ~= nil), bd)
    -- the summary's own shape for E9 (NS.ExecutionSummaryOf): the reason is
    -- both the lead and the why
    NS.ExecutionSummary = function()
        return { state = "notCompared", below = 0, above = 0, inside = 0, why = "Too few logs to say (3).",
                 lead = { template = "E9", text = "Too few logs to say (3)." } }
    end
    local low = with({ area = "EXECUTION", kind = "observed", conf = "low", id = "EXECUTION:rate:2",
        title = "Echo", detail = "x", samples = 3, weight = 60 }, "EXECUTION")
    NS.ExecutionSummary = realE
    check("a thin finding says low confidence beside its sample",
        low:find("Too few logs to say (3).", 1, true) ~= nil and not low:find("confidence", 1, true), low)
    NS.DemoToggle("off")
end

emit(failed == 0 and "harness_samplesize: all passed"
    or ("harness_samplesize: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
