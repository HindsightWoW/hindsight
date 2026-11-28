-- harness_findinglog.lua
--
-- EACH PULL'S FINDINGS, REMEMBERED (2.0 P0 step 2). Recurring patterns and
-- pull comparison need to know what Hindsight found on past pulls, not just
-- the latest. Two seconds after a pull is saved (once the late meter read
-- and the survival module's own save are done) the findings Hindsight shows
-- for that pull are logged as ids, under the encounter:
--   HindsightCharDB.findingLog[<encounterID>] =
--     { titles = { [id] = title }, pulls = { { t = savedAt, ids = {...} } } }
-- Only for the encounter on screen (the findings it shows), never in the
-- demo, never a secret value, the last 20 pulls an encounter, and kept
-- exactly as long as the encounter's pull is.

dofile("sweepstub.lua")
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

local queue = {}
M.set("C_Timer", { After = function(_, fn) queue[#queue + 1] = fn end,
    NewTicker = function() return { Cancel = function() end } end,
    NewTimer = function() return { Cancel = function() end } end })
local function runTimers()
    local q = queue
    queue = {}
    for _, fn in ipairs(q) do pcall(fn) end
end
local now = 5000
M.set("GetTime", function() return now end)
local clock = 1791000000
M.set("time", function() clock = clock + 60; return clock end)

local function pull(encID, name)
    S.fire("ENCOUNTER_START", encID, name, 16, 20)
    now = now + 200
    S.fire("ENCOUNTER_END", encID, name, 16, 20, 0)
    runTimers()
end
local function log(encID) return HindsightCharDB.findingLog and HindsightCharDB.findingLog[tostring(encID)] end

print("a recorded pull logs the findings it shows")
HindsightCharDB.findingLog = nil
pull(3420, "Sszorak")
do
    local e = log(3420)
    local shown = {}
    for _, f in ipairs(NS.Priorities() or {}) do shown[#shown + 1] = f.id end
    check("the pull's findings are logged under its encounter",
        e and #e.pulls == 1 and #e.pulls[1].ids == #shown and #shown > 0,
        e and #e.pulls .. " pulls, " .. #(e.pulls[1] and e.pulls[1].ids or {}) .. " ids vs " .. #shown)
    check("as the same ids the screens show",
        e and table.concat(e.pulls[1].ids, ",") == table.concat(shown, ","))
    check("stamped with the pull's save time",
        e and e.pulls[1].t == HindsightCharDB.pulls["3420"].savedAt)
    local id1 = shown[1]
    check("with each id's title, once per encounter", e and id1 and type(e.titles[id1]) == "string")
end

print("each pull is its own entry; the same pull is never counted twice")
do
    pull(3420, "Sszorak")
    check("a second pull adds a second entry", #log(3420).pulls == 2)
    NS.LogFindings(HindsightCharDB.pulls["3420"])
    check("logging the same pull again replaces it", #log(3420).pulls == 2)
end

print("the last 20 pulls an encounter")
do
    for _ = 1, 22 do pull(3420, "Sszorak") end
    local e = log(3420)
    check("never more than 20", #e.pulls == 20, #e.pulls)
    check("the newest kept, the oldest dropped",
        e.pulls[20].t == HindsightCharDB.pulls["3420"].savedAt and e.pulls[1].t < e.pulls[20].t)
end

print("only what Hindsight shows for that pull")
-- (encounter ids in the list are strings, as the addon stores them)
do
    -- the window is on another fight: those findings belong to it, not this pull
    local p = HindsightCharDB.pulls["3420"]
    HindsightDB.encounter = "3379"
    local before = #log(3420).pulls
    local stored = NS.LogFindings({ encounterID = 3420, savedAt = p.savedAt + 999 })
    check("a pull whose encounter is not on screen is not logged",
        stored == nil and #log(3420).pulls == before)
    HindsightDB.encounter = "3420"
    NS.DemoToggle("tank")
    local demoEnc = NS.SelectedEncounter().id
    local had = log(demoEnc) and #log(demoEnc).pulls or 0
    local d = NS.LogFindings({ encounterID = demoEnc, savedAt = clock + 5 })
    check("the demo logs nothing",
        d == nil and (log(demoEnc) and #log(demoEnc).pulls or 0) == had)
    NS.DemoOff()
end

print("never a secret value")
do
    _G.issecretvalue = function(v) return type(v) == "string" and v:find("BUILD:skip", 1, true) ~= nil end
    HindsightDB.encounter = "3420"
    HindsightCharDB.findingLog[tostring(3420)] = nil
    pull(3420, "Sszorak")
    _G.issecretvalue = nil
    local e = log(3420)
    local last = e.pulls[#e.pulls]
    local leaked = false
    for _, id in ipairs(last.ids) do if id:find("BUILD:skip", 1, true) then leaked = true end end
    check("an id built from a secret is skipped, not saved", not leaked and #last.ids > 0)
    check("and its title is not saved either", e.titles["BUILD:skip"] == nil)
end

print("kept as long as the encounter's pull")
do
    HindsightCharDB.findingLog["99999"] = { titles = {}, pulls = { { t = 1, ids = {} } } }
    pull(3420, "Sszorak")
    check("a log whose encounter's pull is gone is dropped", log(99999) == nil)
    check("a log whose pull is kept stays", log(3420) ~= nil)
    log(3420).titles["BUILD:gone"] = "A finding no logged pull has any more"
    pull(3420, "Sszorak")
    check("a title no logged pull uses is dropped", log(3420).titles["BUILD:gone"] == nil)
end

print("/hind debug says what is logged")
do
    HindsightDB.encounter = "3420"
    local line = NS.FindingLogLine()
    check("it names the pull count and the last pull's findings",
        line:find("pulls here; last pull:", 1, true) ~= nil and line:find("BUILD:", 1, true) ~= nil, line)
    HindsightDB.encounter = "3379"
    check("and says plainly when nothing is logged",
        NS.FindingLogLine() == "finding log: nothing logged for this encounter yet", NS.FindingLogLine())
end

print(failed == 0 and "harness_findinglog: all passed" or ("harness_findinglog: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
