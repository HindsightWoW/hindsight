-- harness_coachsession.lua
--
-- DEATH HISTORY 2 (owner, Dec 27): the coach's look-backs read one
-- session, tonight's (else the last one, or the last 20 pulls when they
-- carry no time): NS.RecentRec, the rule Stay Alive and its trend read.
-- Before this, the coach's summary, its "last killed you", its longest
-- pull and its follow-up looked back over every saved pull on the boss.
--
-- The history: two days ago, a session where Old Cleave killed you three
-- times and one pull lasted 9:00; tonight, three pulls, the longest 3:00,
-- Venom Rupture twice.

local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
if NS.Frame then NS.Frame:Show() end
local quiet = function() end
local H = 3600
local NOW = os.time({ year = 2026, month = 12, day = 27, hour = 21, min = 0, sec = 0 })
S.M.set("time", function(t) if t then return os.time(t) end return NOW end)

print = quiet; NS.DemoToggle("tank"); print = P.realPrint
local MM = NS.MM
local sel = NS.SelectedEncounter()
local id = tostring(sel and sel.id)
local pulls = {}
local function pull(ts, dur, deathAt, name)
    pulls[#pulls + 1] = { ts = ts, date = os.date("%Y-%m-%d %H:%M", ts), duration = dur, success = false,
        deaths = deathAt and { { t = deathAt, causeID = 7000 + #pulls, spellName = name, cause = name } } or {},
        groupDeaths = {} }
end
pull(NOW - 50 * H, 300, 40, "Old Cleave"); pull(NOW - 50 * H + 600, 540, 45, "Old Cleave")
pull(NOW - 50 * H + 1200, 300, 50, "Old Cleave")
pull(NOW - 1200, 180, 70, "Venom Rupture"); pull(NOW - 800, 120, nil); pull(NOW - 400, 150, 90, "Venom Rupture")
local hist = { encounters = { [id .. "-16"] = { name = sel.name, pulls = pulls } }, runs = {}, sessionLog = {} }
local realH, realSP = MM.Hist, NS.SelectedPull
local lp = realSP and realSP()
MM.Hist = function() return hist end
NS.SelectedPull = function()
    local c = {}
    for k, v in pairs(lp or {}) do c[k] = v end
    c.difficultyID = 16
    c.duration = 150
    return c
end

print("the coach reads tonight's session")
do
    check("its longest pull on this boss is tonight's 3:00, not the 9:00 two days ago",
        NS.LongestPullOnBoss({ duration = 10 }) == 180, NS.LongestPullOnBoss({ duration = 10 }))
    check("a cause from an earlier session has no 'last killed you'",
        NS.CoachDeathAt({ cause = "Old Cleave", tab = "SURVIVAL" }) == nil,
        NS.CoachDeathAt({ cause = "Old Cleave", tab = "SURVIVAL" }))
    check("tonight's cause has, at its last time", NS.CoachDeathAt({ cause = "Venom Rupture", tab = "SURVIVAL" }) == 90,
        NS.CoachDeathAt({ cause = "Venom Rupture", tab = "SURVIVAL" }))
    local said = {}
    for _, it in ipairs(NS.Coach() or {}) do said[#said + 1] = P.plain(tostring(it.title) .. " " .. tostring(it.proof or "")) end
    local all = table.concat(said, " | ")
    check("no coach item names the earlier session's cause", not all:find("Old Cleave", 1, true), all)
    check("the coach still speaks about tonight", all:find("Venom Rupture", 1, true) ~= nil, all)
end

print("the follow-up after a pull looks back over the session too")
do
    local key = id .. "-16"
    HindsightCharDB.coachFollow = {}
    local enc = { key = key, name = sel.name, pulls = pulls }
    pcall(NS.CoachAfterPull, key, enc)
    local st = NS.CoachFollowState and NS.CoachFollowState(key)
    local cur = st and st.cur
    check("the follow-up is about tonight's cause", cur and cur.cause == "Venom Rupture", cur and cur.cause)
end

print("no coach look-back reads the whole saved record")
do
    local raw = io.open("Hindsight/Coach.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")
    local n = 0
    for _ in code:gmatch("pcall%(NS%.SelectedDeathKey%)") do n = n + 1 end
    -- two: DeathKeyRecent itself, and SelectedIsKey, which reads only the selection
    check("SelectedDeathKey is read only through DeathKeyRecent (and for the selection)", n == 2, n)
end

MM.Hist, NS.SelectedPull = realH, realSP
print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.done("harness_coachsession")
