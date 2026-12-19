-- harness_release1bugs.lua
--
-- Release 1, task 1 (docs/coach/RELEASE-1-PLAN.md): two bugs new users
-- meet first, pinned so they stay fixed. The third bug, two fonts, is
-- harness_font.lua's.
--
-- 1. Rotation messages use "@" as a line break. The Execution tab splits
--    on it; the Overview's Execution line (NS.Areas) printed it raw.
-- 2. "/hind demo dps" opened Execution on "Too few logs to say (5)": the
--    scene's hero tree had 5 cast logs, under NS.LEAD_MIN_LOGS (10). The
--    fix picks a scene with enough logs; the limit stays.

local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
if NS.Frame then NS.Frame:Show() end
local quiet = function() end

print("bug 1: no raw \"@\" in the Overview's Execution line")
do
    local real = NS.ExecutionSummary
    local WHY = "No Windwalker cast logs for this encounter.@Pull something on this spec to compare."
    for _, st in ipairs({ "noPull", "notCompared" }) do
        NS.ExecutionSummary = function()
            return { state = st, why = WHY, below = 0, above = 0, inside = 0, compared = 0 }
        end
        local a = (NS.Areas() or {}).execution or {}
        local line, sub = tostring(a.line or ""), tostring(a.sub or "")
        check(st .. ": the line has no \"@\"", not line:find("@", 1, true), line)
        check(st .. ": the sub line has no \"@\"", not sub:find("@", 1, true), sub)
        check(st .. ": both sentences are still said",
            (line .. " " .. sub):find("No Windwalker cast logs for this encounter.", 1, true) ~= nil
            and (line .. " " .. sub):find("Pull something on this spec to compare.", 1, true) ~= nil,
            line .. " | " .. sub)
        local txt = P.draw("OVERVIEW")
        check(st .. ": the drawn Overview has no \"@\"", not txt:find("@", 1, true))
    end
    NS.ExecutionSummary = real
end

print("bug 2: the damage demo's Execution tab compares")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    local ex = NS.ExecutionSummary and NS.ExecutionSummary() or {}
    check("dps demo: Execution is compared", ex.state == "compared", ex.state)
    local txt = P.draw("EXECUTION")
    check("dps demo: Execution never says \"Too few logs to say\"",
        not txt:find("Too few logs to say", 1, true))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

P.done("harness_release1bugs")
