-- harness_recurrence.lua
--
-- HOW OFTEN AN EXECUTION FINDING HAS COME UP (2.0 P1). From the finding log
-- (harness_findinglog): "on 5 of your last 7 pulls", or "first time in your
-- last 7 pulls". Honest counting:
--   * Execution findings only. Build findings are your setup - "7 of 7"
--     would only say you have not respecced. Survival has its own
--     cross-pull death patterns already.
--   * Only pulls where Execution was actually compared count. A pull it was
--     not compared on (short pull, other fight's reference, mixed or
--     unmatched reference, below max level) says nothing either way; old
--     log entries that do not say are left out, not guessed.
--   * At least 3 compared pulls, the last 20 at most, never in the demo.
-- Shown as one muted phrase where an Execution finding already appears.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S, NS, M = SWEEP, SWEEP.NS, SWEEP.M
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

print("what counts as compared")
do
    local C = NS.ExecutionCompared
    check("NS.ExecutionCompared is reachable", type(C) == "function")
    if type(C) == "function" then
        -- [A 1.10.3] ruling 1.3 E9 and 1.4 cond. 2: fewer than 10 cast logs
        -- is "Too few logs to say", not a comparison, so a normal
        -- comparison now carries its cast logs (castSamples = 20).
        check("a normal comparison counts", C({ rates = {}, scores = {}, castSamples = 20 }) == true)
        check("fewer than 10 cast logs does not (E9)", C({ rates = {}, scores = {}, castSamples = 9 }) == false)
        check("no comparison does not", C(nil) == false)
        for _, why in ipairs({ "warnShort", "warnEncounter", "belowMaxLevel" }) do
            check(why .. " does not", C({ [why] = true, scores = {}, castSamples = 20 }) == false)
        end
        for _, why in ipairs({ "identityGap", "blended" }) do
            check(why .. " does not", C({ scores = { [why] = 0.3 }, castSamples = 20 }) == false)
        end
    end
end

print("a logged pull says whether Execution was compared")
do
    local queue = {}
    M.set("C_Timer", { After = function(_, fn) queue[#queue + 1] = fn end,
        NewTicker = function() return { Cancel = function() end } end,
        NewTimer = function() return { Cancel = function() end } end })
    local now = 5000
    M.set("GetTime", function() return now end)
    HindsightDB.encounter = "3420"
    S.fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    now = now + 200
    S.fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
    for _, fn in ipairs(queue) do pcall(fn) end
    local e = HindsightCharDB.findingLog and HindsightCharDB.findingLog["3420"]
    local last = e and e.pulls[#e.pulls]
    local want = NS.ExecutionCompared and NS.ExecutionCompared(NS.RotationDiff())
    check("the entry carries ex, matching the comparison",
        last and type(last.ex) == "boolean" and last.ex == want,
        last and tostring(last.ex) .. " vs " .. tostring(want))
    check("and the gap rule it was counted under (007, H1)",
        last and last.gr == NS.GAP_RULE, last and tostring(last.gr))
end

-- A crafted log for the selected encounter, and its saved pull at t = 1000.
local ID = "EXECUTION:rate:355913"
local function setup(entries)
    HindsightDB.encounter = "3420"
    HindsightCharDB.pulls = HindsightCharDB.pulls or {}
    HindsightCharDB.pulls["3420"] = HindsightCharDB.pulls["3420"] or {}
    HindsightCharDB.pulls["3420"].savedAt = 1000
    HindsightCharDB.findingLog = { ["3420"] = { titles = {}, pulls = entries } }
end
local function E(t, has, ex)
    return { t = t, ids = has and { ID, "BUILD:skip" } or { "BUILD:skip" }, ex = ex }
end
local F = { area = "EXECUTION", id = ID, title = "Dream Breath" }

print("the count")
do
    local R = NS.Recurrence
    check("NS.Recurrence is reachable", type(R) == "function")
    if type(R) == "function" then
        setup({ E(100, true, true), E(200, false, true), E(300, true, true),
                E(400, true, true), E(500, false, true), E(600, true, true) })
        local seen, total = R(F)
        check("this pull plus the six before it: on 5 of 7", seen == 5 and total == 7,
            tostring(seen) .. "/" .. tostring(total))
        check("in words", NS.RecurText(F) == "on 5 of your last 7 pulls", NS.RecurText(F))

        setup({ E(100, true, true), E(200, true, false), E(300, true, nil),
                E(400, false, true), E(500, true, true) })
        seen, total = R(F)
        check("a pull it was not compared on, or an old entry that does not say, is left out",
            seen == 3 and total == 4, tostring(seen) .. "/" .. tostring(total))

        setup({ E(100, true, true), E(200, true, true), E(1000, true, true) })
        seen, total = R(F)
        check("this pull's own entry is not counted twice", seen == 3 and total == 3,
            tostring(seen) .. "/" .. tostring(total))

        setup({ E(100, false, true), E(200, false, true), E(300, false, true) })
        check("the first time says so", NS.RecurText(F) == "first time in your last 4 pulls",
            NS.RecurText(F))

        setup({ E(100, true, true) })
        check("fewer than 3 compared pulls: nothing", R(F) == nil and NS.RecurText(F) == nil)

        local many = {}
        for k = 1, 30 do many[k] = E(k * 10, k > 25, true) end
        setup(many)
        seen, total = R(F)
        check("the last 20 pulls at most", total == 20 and seen == 6,
            tostring(seen) .. "/" .. tostring(total))

        setup({ E(100, true, true), E(200, true, true), E(300, true, true) })
        check("not for a Build finding", R({ area = "BUILD", id = "BUILD:skip" }) == nil)
        check("not for a Survival finding", R({ area = "SURVIVAL", id = "SURVIVAL:cause:1" }) == nil)
        check("not for a finding marked not comparable",
            R({ area = "EXECUTION", id = ID, limit = "COMPARABILITY" }) == nil)
        NS.DemoToggle("tank")
        check("not in the demo", R(F) == nil)
        NS.DemoOff()

        -- RULING 007, H1: 1.10.0 counted Evoker empower holds as gaps, so
        -- its Downtime entries are not counted; other findings and other
        -- classes are untouched, and new entries carry the rule.
        local D = { area = "EXECUTION", id = "EXECUTION:downtime", title = "Downtime" }
        local function DE(t, has, gr)
            return { t = t, ids = has and { "EXECUTION:downtime", ID } or { ID }, ex = true, gr = gr }
        end
        local olds = { DE(100, true), DE(200, true), DE(300, true), DE(400, true, NS.GAP_RULE),
                       DE(500, true, NS.GAP_RULE), DE(600, false, NS.GAP_RULE) }
        setup(olds)
        HindsightCharDB.pulls["3420"].specKey = "Evoker:Devastation"
        seen, total = R(D)
        check("Evoker: Downtime from before the 1.10.1 gap rule is not counted",
            seen == 3 and total == 4, tostring(seen) .. "/" .. tostring(total))
        seen, total = R(F)
        check("Evoker: other findings still count every entry", seen == 7 and total == 7,
            tostring(seen) .. "/" .. tostring(total))
        HindsightCharDB.pulls["3420"].specKey = "Priest:Shadow"
        seen, total = R(D)
        check("not an Evoker: Downtime counts every entry", seen == 6 and total == 7,
            tostring(seen) .. "/" .. tostring(total))
        HindsightCharDB.pulls["3420"].specKey = nil
        check("NS.GAP_RULE is set", type(NS.GAP_RULE) == "number" and NS.GAP_RULE >= 2, NS.GAP_RULE)
    end
end

print("one quiet phrase where the finding already appears")
do
    setup({ E(100, true, true), E(200, false, true), E(300, true, true),
            E(400, true, true), E(500, false, true), E(600, true, true) })
    local realP = NS.Priorities
    local exec = { area = "EXECUTION", id = ID, kind = "observed", conf = "medium",
        title = "Dream Breath", detail = "4.0 per minute against their 6.0.",
        weight = 70, samples = 19, spellID = 355913 }
    local build = { area = "BUILD", id = "BUILD:skip", kind = "observed", conf = "high",
        title = "3 talents no reference player takes", detail = "x.", weight = 80,
        agree = 25, samples = 25, agreeWord = "skip them" }
    local function texts()
        local t = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return "\n" .. table.concat(t, "\n") .. "\n"
    end
    local function draw(tab, list)
        NS.Priorities = function() return list end
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = tab
        pcall(NS.RefreshInner)
        return texts()
    end
    local PHRASE = "on 5 of your last 7 pulls"
    -- UPDATED 1.10.3 (ruling 009, B5; Builder B): the Overview's lead is
    -- the tab's lead sentence verbatim ("it chooses; it never rewrites"),
    -- and its Execution line is A's summary; the recurrence phrase stays
    -- on the Execution tab (checked below). So the Overview adds it to
    -- neither, whichever area leads.
    -- UPDATED task 10c (owner, Dec 20): the first card is the coach's own
    -- (content.deepCoach, NS.Coach's first title, as Focus); the areas are
    -- "BY AREA". The phrase is on neither.
    local function firstCard()
        local head = (NS.Coach and NS.Coach() or {})[1]
        local c = NS.UI.content.deepCoach
        if head then
            return c and c.__shown and (c.title.__text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") == head.title
        end
        return false
    end
    -- UPDATED the Deep dive cleanup (owner, Dec 26): Coach Summary's Deep
    -- dive drops the FOR NEXT PULL box and BY AREA; no card is drawn there,
    -- and the phrase is still on neither order
    local function noCard()
        local c = NS.UI.content.deepCoach
        return not (c and c.__shown and c.title and c.title.__shown)
    end
    local t = draw("OVERVIEW", { exec, build })
    check("the Overview, when Execution leads: no phrase, no card", t:find(PHRASE, 1, true) == nil and noCard())
    t = draw("OVERVIEW", { build, exec })
    check("the Overview, when it does not: no phrase, no BY AREA", t:find(PHRASE, 1, true) == nil
        and t:find("\nBY AREA\n", 1, true) == nil and noCard())
    -- The stub character has no cast data, so the Execution tab stops at
    -- "nothing recorded"; its WHAT TO CHANGE is the shared drawer, called
    -- here as the tab calls it once there is data.
    NS.Priorities = function() return { build, exec } end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "BUILD"
    pcall(NS.RefreshInner)
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    pcall(NS.UI.DrawWhatToChange, -10, "EXECUTION", "agree")
    t = texts()
    check("the Execution tab's WHAT TO CHANGE", t:find(PHRASE, 1, true) ~= nil)
    local n = 0
    for _ in t:gmatch(PHRASE) do n = n + 1 end
    check("once, not repeated", n == 1, n)
    -- Drawn without blanking labels first: a reused card must clear its own
    -- phrase (draw() blanks every label, which would hide a leftover).
    draw("OVERVIEW", { build, exec })
    NS.Priorities = function() return { build } end
    NS.activeTab = "OVERVIEW"
    pcall(NS.RefreshInner)
    local stale = {}
    for _, c in ipairs((NS.UI.content and NS.UI.content.evCards) or {}) do
        if c.recur and (c.recur.__text or "") ~= "" then stale[#stale + 1] = c.recur.__text end
    end
    check("gone when no Execution finding is shown, on reused cards too", #stale == 0, stale[1])
    NS.Priorities = realP
end

print(failed == 0 and "harness_recurrence: all passed" or ("harness_recurrence: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
