-- harness_recurshort.lua
--
-- "ON K OF YOUR LAST N PULLS" COUNTS EVERY SHORT ABILITY (AE8, 1.10.2).
--
-- Priorities raises at most one rate finding per pull (the top
-- shortfall), and the finding log stored exactly that list - so an
-- ability that was below its range on every pull, but second on the
-- list, counted as "first time". The log now keeps a separate `short`
-- list: every ability below its range that pull, by the same rule the
-- finding uses. "On k of n" counts from it; what is shown is unchanged.
-- An entry logged before the list existed is read from its ids as before.
-- Mutations that must fail: no short list logged; Recurrence reading
-- only ids.

dofile("sweepstub.lua")
local S, NS = SWEEP, SWEEP.NS
NS.Print = function() end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

local realR = NS.RotationDiff
NS.RotationDiff = function()
    return { rates = {
        { id = 101, name = "Alpha", mine = 2.0, theirs = 6.0, delta = -4.0, p10 = 5, p50 = 6, p90 = 7, band = "below", n = 20 },
        { id = 102, name = "Beta",  mine = 3.0, theirs = 5.0, delta = -2.0, p10 = 4, p50 = 5, p90 = 6, band = "below", n = 20 },
        { id = 103, name = "Gamma", mine = 9.0, theirs = 5.0, delta = 4.0, p10 = 4, p50 = 5, p90 = 6, band = "above", n = 20 } },
        follows = {}, scores = {}, samples = 20, castSamples = 20 }
end
HindsightDB.encounter = "3420"
HindsightCharDB.pulls = { ["3420"] = { encounterID = 3420, savedAt = 1000 } }
HindsightCharDB.findingLog = nil

print("the log keeps every short ability")
local ids = {}
for _, f in ipairs(NS.Priorities() or {}) do if f.area == "EXECUTION" then ids[#ids + 1] = f.id end end
check("the shown findings are unchanged: one rate finding, the top one",
    table.concat(ids, ",") == "EXECUTION:rate:101", table.concat(ids, ","))
local e = NS.LogFindings(HindsightCharDB.pulls["3420"])
local last = e and e.pulls[#e.pulls]
local logged = {}
for _, id in ipairs((last and last.ids) or {}) do if id:find("^EXECUTION:") then logged[#logged + 1] = id end end
check("the entry logs the shown Execution ids as before", table.concat(logged, ",") == "EXECUTION:rate:101",
    table.concat(logged, ","))
check("and a short list with both abilities below their range",
    last and type(last.short) == "table" and table.concat(last.short, ",") == "EXECUTION:rate:101,EXECUTION:rate:102",
    last and type(last.short) == "table" and table.concat(last.short, ",") or "no short list")

print("on k of n counts from it")
-- three earlier pulls: Beta short on two of them, never the top one
HindsightCharDB.findingLog["3420"].pulls = {
    { t = 700, ids = { "EXECUTION:rate:101" }, short = { "EXECUTION:rate:101", "EXECUTION:rate:102" }, ex = true, gr = 2 },
    { t = 800, ids = { "EXECUTION:rate:101" }, short = { "EXECUTION:rate:101" }, ex = true, gr = 2 },
    { t = 900, ids = { "EXECUTION:rate:101" }, short = { "EXECUTION:rate:101", "EXECUTION:rate:102" }, ex = true, gr = 2 },
    { t = 1000, ids = { "EXECUTION:rate:101" }, short = { "EXECUTION:rate:101", "EXECUTION:rate:102" }, ex = true, gr = 2 },
}
local seen, total = NS.Recurrence({ area = "EXECUTION", id = "EXECUTION:rate:102", title = "Beta" })
check("Beta, short on 2 of 3 earlier pulls and this one: on 3 of 4", seen == 3 and total == 4,
    tostring(seen) .. " of " .. tostring(total))
seen, total = NS.Recurrence({ area = "EXECUTION", id = "EXECUTION:rate:101", title = "Alpha" })
check("Alpha, short every time: on 4 of 4", seen == 4 and total == 4, tostring(seen) .. " of " .. tostring(total))
-- an entry logged before 1.10.2 has no short list: its ids decide
HindsightCharDB.findingLog["3420"].pulls[1].short = nil
seen, total = NS.Recurrence({ area = "EXECUTION", id = "EXECUTION:rate:102", title = "Beta" })
check("an old entry without the list is read from its ids", seen == 2 and total == 4,
    tostring(seen) .. " of " .. tostring(total))

NS.RotationDiff = realR
print(failed == 0 and "harness_recurshort: PASS" or ("harness_recurshort: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
