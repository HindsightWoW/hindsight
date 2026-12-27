-- harness_prune.lua
--
-- DEATH HISTORY 4 (owner, Dec 27): the prune at login, on the death
-- history only, once each boss's lasting summary exists:
--   * each boss and difficulty keeps its newest 100 pulls;
--   * "defensives ready at death" stays on the newest 20 pulls only, and a
--     pruned death reads "not known", never "none was ready";
--   * a boss not pulled in 90 days loses its pulls and keeps its summary;
--   * a session cut in two keeps its numbers;
--   * what it removed is logged (pruneLog, and one chat line).

local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
local MM = NS.MM
local H, DAY = 3600, 86400
local NOW = os.time({ year = 2026, month = 12, day = 27, hour = 21, min = 0, sec = 0 })
S.M.set("time", function(t) if t then return os.time(t) end return NOW end)

local READY = { "avail", "availChecked", "availGroup", "tools", "toolsRegistered" }
local function death(t, name)
    return { t = t, spellName = name, cause = name, causeID = 77, pressed = { 1 }, pressedChecked = true,
        avail = { "Obsidian Scales" }, availChecked = true, availGroup = {}, tools = { { sid = 363916, ready = true } },
        toolsRegistered = 3 }
end
local function pulls(n, t0, gap, name)
    local out = {}
    for i = 1, n do
        local ts = t0 + (i - 1) * gap
        out[i] = { ts = ts, date = os.date("%Y-%m-%d %H:%M", ts), duration = 200, success = false,
            deaths = { death(60 + i % 30, name) }, groupDeaths = {} }
        out[i].id = i
    end
    return out
end

-- A: 130 pulls, the last 50 in one session tonight (so the cut at 30 lands
-- in the session before: 50 there, pulls 31-50 of it are kept)
local A = {}
for _, p in ipairs(pulls(80, NOW - 10 * DAY, 300, "Venom")) do A[#A + 1] = p end
for _, p in ipairs(pulls(50, NOW - 50 * 300 - 600, 300, "Venom")) do A[#A + 1] = p end
for i, p in ipairs(A) do p.id = i end
-- B: last pulled 100 days ago. C: 30 days ago, 10 pulls.
local B = pulls(12, NOW - 100 * DAY, 300, "Old Boss Hit")
local C = pulls(10, NOW - 30 * DAY, 300, "Recent Hit")
MythicMirrorCharDB.encounters = {
    ["5001-16"] = { name = "Boss A", pulls = A },
    ["5002-16"] = { name = "Boss B", pulls = B },
    ["5003-15"] = { name = "Boss C", pulls = C },
}
MythicMirrorCharDB.runs = { ["999"] = { name = "A dungeon", runs = { { date = "2026-01-01 10:00", deaths = {} } } } }
MythicMirrorCharDB.sessionLog = { { ts = NOW - 200 * DAY, endTs = NOW - 200 * DAY, dur = 1 } }
MythicMirrorCharDB.deathSummary, MythicMirrorCharDB.deathSummaryV = nil, nil
HindsightDB.chatLevel = "normal"

-- the login, as the game runs it
local said = {}
local realPrint = print
print = function(...) said[#said + 1] = table.concat({ ... }, " ") end
S.fire("PLAYER_LOGIN")
print = realPrint
local E = MythicMirrorCharDB.encounters

print("each boss keeps its newest 100 pulls")
do
    local a = E["5001-16"].pulls
    check("130 pulls become 100", #a == 100, #a)
    check("the newest 100: the 31st to the 130th", a[1].id == 31 and a[100].id == 130,
        tostring(a[1].id) .. ".." .. tostring(a[100].id))
    check("C's 10 are left alone", #E["5003-15"].pulls == 10)
end

print("defensives ready stays on the newest 20 pulls only")
do
    local a = E["5001-16"].pulls
    local oldHas, newMiss, keptOther = false, false, true
    for i, p in ipairs(a) do
        local d = p.deaths[1]
        for _, f in ipairs(READY) do
            if i <= 80 and d[f] ~= nil then oldHas = true end
            if i > 80 and d[f] == nil then newMiss = true end
        end
        if not (d.t and d.spellName and d.pressed and d.pressedChecked) then keptOther = false end
    end
    check("gone from the older 80", not oldHas)
    check("kept on the newest 20", not newMiss)
    check("everything else on a death is kept (what, when, what you pressed)", keptOther)
    -- a pruned death reads "not known", never "none was ready"
    local d = a[1].deaths[1]
    local tools = NS.CoachResolveTools and NS.CoachResolveTools(d) or {}
    check("a pruned death has no ready list to read (not known)", #tools == 0 and d.availChecked == nil, #tools)
    local s = MM.BuildEncounterSummary(E["5001-16"])
    local checked = 0
    for _, c in ipairs(s and s.clusters or {}) do checked = checked + (c.checkedN or 0) end
    check("the summary counts only the deaths still checked (20)", checked == 20, checked)
end

print("a boss not pulled in 90 days loses its pulls, keeps its summary")
do
    check("Boss B's pulls are gone", E["5002-16"] == nil)
    local r = MM.DeathSummaryOf("5002-16")
    check("its summary stays: 12 pulls, 12 deaths to its hit", r and r.pulls == 12
        and r.causes["Old Boss Hit"] and r.causes["Old Boss Hit"].deaths == 12, r and r.pulls)
    local ra = MM.DeathSummaryOf("5001-16")
    check("and Boss A's summary still counts all 130", ra and ra.pulls == 130, ra and ra.pulls)
end

print("only the death history")
do
    check("keys are not touched", #MythicMirrorCharDB.runs["999"].runs == 1)
    check("nor the session log", #MythicMirrorCharDB.sessionLog == 1)
end

print("a session cut in two keeps its numbers")
do
    local a = E["5001-16"].pulls
    local at, sessions = NS.PullSessions(a)
    -- the first kept pull is the 31st of the 80-pull session
    check("the first kept pull is still pull 31 of its session", at[1].n == 31 and at[50].n == 80,
        tostring(at[1].n) .. ", " .. tostring(at[50].n))
    check("tonight's session starts at 1", at[51].n == 1 and at[100].n == 50, at[51].n)
    check("two sessions", #sessions == 2, #sessions)
    check("the cut session knows it had 80 and keeps 50 (Every pull: \"80 pulls, 50 kept\")",
        sessions[1].base == 30 and sessions[1].count == 50, tostring(sessions[1].base))
end

print("what it removed is logged")
do
    local log = MythicMirrorCharDB.pruneLog or {}
    local last = log[#log] or {}
    check("one log entry", #log == 1, #log)
    check("30 pulls, 80 deaths' defensives, 1 boss of 12 pulls",
        last.pulls == 30 and last.ready == 80 and last.idle == 1 and last.idlePulls == 12,
        string.format("%s/%s/%s/%s", tostring(last.pulls), tostring(last.ready), tostring(last.idle), tostring(last.idlePulls)))
    local line
    for _, l in ipairs(said) do if l:find("Death history tidied", 1, true) then line = l end end
    check("and said once in chat", line ~= nil and line:find("30 old pulls removed (each boss keeps its newest 100)", 1, true)
        and line:find("80 deaths older than your last 20 pulls", 1, true)
        and line:find("12 pulls on 1 boss not pulled in 90 days removed, their summaries kept", 1, true), line)
    -- the next login finds nothing more to do
    said = {}
    print = function(...) said[#said + 1] = table.concat({ ... }, " ") end
    S.fire("PLAYER_LOGIN")
    print = realPrint
    local again = false
    for _, l in ipairs(said) do if l:find("Death history tidied", 1, true) then again = true end end
    check("the next login removes nothing and says nothing", not again and #(MythicMirrorCharDB.pruneLog or {}) == 1)
end

print("no prune without the summaries")
do
    MythicMirrorCharDB.encounters = { ["5004-16"] = { name = "Boss D", pulls = pulls(5, NOW - 120 * DAY, 300, "X") } }
    MythicMirrorCharDB.deathSummary = {}
    MythicMirrorCharDB.deathSummaryV = MM.DEATH_SUMMARY_V
    MM.PruneDeathHistory(NOW)
    check("a boss with no summary keeps its pulls, however old", #(MythicMirrorCharDB.encounters["5004-16"].pulls) == 5)
end

P.done("harness_prune")
