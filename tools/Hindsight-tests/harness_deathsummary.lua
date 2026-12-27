-- harness_deathsummary.lua
--
-- DEATH HISTORY 3 (owner, Dec 27): a summary record per boss and
-- difficulty, updated after each pull: kills, total pulls, best kill time,
-- longest pull, deaths per cause, the last pull each cause killed you on.
-- "Hasn't killed you in N pulls" reads it, so it counts back past the
-- session the page reads and past pulls pruned from the file. Built once
-- from the saved pulls at the first login.
--
-- Checked:
--   * the record built from saved pulls is what the pulls say (counted
--     directly here, and against the summary over the same pulls);
--   * a pull saved through the recorder updates it as a rebuild would;
--   * it is built once, not at every login;
--   * Stay Alive's "hasn't killed you" reads it, and keeps saying the
--     same after the old pulls leave the file;
--   * on the owner's saved file (when present), every boss's record is
--     what its pulls say.

local P = dofile("b_prelude.lua")
local S, NS, check, plain = P.S, P.NS, P.check, P.plain
if NS.Frame then NS.Frame:Show() end
local quiet = function() end
local MM = NS.MM
local H = 3600
local NOW = os.time({ year = 2026, month = 12, day = 27, hour = 21, min = 0, sec = 0 })
S.M.set("time", function(t) if t then return os.time(t) end return NOW end)

-- what the pulls say, counted here without the addon's code
local function direct(pulls)
    local r = { pulls = 0, kills = 0, longest = 0, causes = {} }
    for _, p in ipairs(pulls) do
        if not MM.IsZeroLengthPull(p) then
            r.pulls = r.pulls + 1
            local d = tonumber(p.duration) or 0
            if p.success then
                r.kills = r.kills + 1
                if not r.bestKill or d < r.bestKill then r.bestKill = d end
            end
            if d > r.longest then r.longest = d end
            for _, x in ipairs(p.deaths or {}) do
                local nm = x.spellName or x.cause
                if nm then
                    local c = r.causes[nm] or { deaths = 0 }
                    c.deaths = c.deaths + 1
                    c.lastPull = r.pulls
                    r.causes[nm] = c
                end
            end
        end
    end
    return r
end
local function same(rec, want)
    if type(rec) ~= "table" then return false, "no record" end
    for _, k in ipairs({ "pulls", "kills", "bestKill", "longest" }) do
        if rec[k] ~= want[k] then return false, k .. " " .. tostring(rec[k]) .. " ~= " .. tostring(want[k]) end
    end
    for nm, c in pairs(want.causes) do
        local g = rec.causes[nm]
        if not g or g.deaths ~= c.deaths or g.lastPull ~= c.lastPull then return false, "cause " .. nm end
    end
    for nm in pairs(rec.causes) do if not want.causes[nm] then return false, "extra cause " .. nm end end
    return true
end

print("the record built from saved pulls is what they say")
local KEY, sel
do
    -- the demo's boss, then the demo off: the recorder saves nothing in a demo
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    sel = NS.SelectedEncounter()
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
    HindsightDB.encounter = tostring(sel.id)
    check("the boss is selected (fixture sanity)", tostring((NS.SelectedEncounter() or {}).id) == tostring(sel.id))
    KEY = tostring(sel.id) .. "-16"
    local pulls = {}
    local function pull(ts, dur, ok, ...)
        local ds = {}
        for i, nm in ipairs({ ... }) do ds[i] = { t = 30 + i, spellName = nm, cause = nm } end
        pulls[#pulls + 1] = { ts = ts, date = os.date("%Y-%m-%d %H:%M", ts), duration = dur, success = ok,
            deaths = ds, groupDeaths = {} }
    end
    -- an old session: Old Cleave kills you three times, then a kill
    pull(NOW - 50 * H, 300, false, "Old Cleave"); pull(NOW - 50 * H + 400, 320, false, "Old Cleave")
    pull(NOW - 50 * H + 800, 280, false, "Old Cleave", "Burn")
    pull(NOW - 50 * H + 1200, 410, true)
    for i = 1, 6 do pull(NOW - 50 * H + 1200 + i * 400, 200 + i, false, "Burn") end
    pull(NOW - 50 * H + 4400, 1, false)                  -- no length, no death: no pull
    pull(NOW - 50 * H + 4800, 390, true)
    -- tonight
    pull(NOW - 1200, 180, false, "Venom Rupture"); pull(NOW - 800, 120, false); pull(NOW - 400, 150, false, "Venom Rupture")
    MythicMirrorCharDB.encounters = { [KEY] = { name = sel.name, pulls = pulls } }
    local n = MM.BuildDeathSummaries(true)
    local rec = MM.DeathSummaryOf(KEY)
    check("one record, for the boss and difficulty", n == 1 and rec ~= nil, n)
    local ok, why = same(rec, direct(pulls))
    check("pulls, kills, best kill, longest, each cause's deaths and last pull", ok, why)
    check("best kill is the fastest kill (6:30), longest the longest pull (6:50)",
        rec.bestKill == 390 and rec.longest == 410, tostring(rec.bestKill) .. " / " .. tostring(rec.longest))
    check("a pull with no length and no death is not counted", rec.pulls == 14, rec.pulls)
    local s = MM.BuildEncounterSummary(MythicMirrorCharDB.encounters[KEY])
    check("and agrees with the summary over the same pulls",
        s and s.pulls == rec.pulls and s.kills == rec.kills and s.bestDur == rec.longest,
        s and (s.pulls .. "/" .. s.kills .. "/" .. s.bestDur))
    check("built once: a second login does not rebuild it", MM.BuildDeathSummaries() == nil)
end

print("a pull saved by the recorder updates it as a rebuild would")
do
    local fire, adv = S.fire, S.adv
    HindsightCharDB.lastPull = nil
    fire("ENCOUNTER_START", tonumber(sel.id), sel.name, 16, 20)
    adv(95)
    fire("ENCOUNTER_END", tonumber(sel.id), sel.name, 16, 20, 1)
    local rec = MM.DeathSummaryOf(KEY)
    local pulls = MythicMirrorCharDB.encounters[KEY].pulls
    check("the pull was saved (fixture sanity)", #pulls == 16, #pulls)
    local ok, why = same(rec, direct(pulls))
    check("the record counts it, as a rebuild from the pulls would", ok, why)
    check("a kill: 15 pulls, 3 kills", rec.pulls == 15 and rec.kills == 3, rec.pulls .. "/" .. rec.kills)
end

print("Stay Alive's 'hasn't killed you' reads the record")
do
    HindsightCharDB.view = "deep"
    local realSP = NS.SelectedPull
    local lp = realSP and realSP()
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID = 16
        return c
    end
    local function line()
        local t = P.draw("SURVIVAL")
        local l = t:match("([^\n%.]*hasn't killed you in [^\n]-%.)")
        return l and (l:gsub("^%s+", "")) or nil
    end
    -- Old Cleave: 3 deaths, last on pull 3 of 15; tonight's page reads 4 pulls
    local l1 = line()
    check("tonight's page names a cause from the earlier session, counted over every pull",
        l1 == "Old Cleave hasn't killed you in 12 Mythic pulls.", l1)
    -- the earlier session's pulls leave the file (as the prune will)
    local pulls = MythicMirrorCharDB.encounters[KEY].pulls
    local keep = {}
    for i = 12, #pulls do keep[#keep + 1] = pulls[i] end
    MythicMirrorCharDB.encounters[KEY].pulls = keep
    local l2 = line()
    check("and says the same after the old pulls leave the file", l2 == l1, l2)
    NS.SelectedPull = realSP
end

print("the owner's saved file: every boss's record is what its pulls say")
local SV
for _, p in ipairs({ os.getenv("HINDSIGHT_SV") or "", "sv.lua" }) do
    local fh = p ~= "" and io.open(p)
    if fh then fh:close(); SV = p; break end
end
if not SV then
    print("  skip  the owner's SavedVariables are not on this machine: this section did not run (set HINDSIGHT_SV)")
else
    local env = setmetatable({}, { __index = _G })
    local fh = io.open(SV); local src = fh:read("*a"); fh:close()
    assert(load(src, "=sv", "t", env))()
    MythicMirrorCharDB = env.MythicMirrorCharDB
    MythicMirrorCharDB.deathSummary, MythicMirrorCharDB.deathSummaryV = nil, nil
    local n = MM.BuildDeathSummaries()
    local bad, total = nil, 0
    for key, enc in pairs(MythicMirrorCharDB.encounters or {}) do
        if #(enc.pulls or {}) > 0 then
            total = total + 1
            local ok, why = same(MM.DeathSummaryOf(key), direct(enc.pulls))
            if not ok then bad = bad or (tostring(key) .. ": " .. tostring(why)) end
            local s = MM.BuildEncounterSummary(key)
            local rec = MM.DeathSummaryOf(key)
            if s and rec and not (s.pulls == rec.pulls and s.kills == rec.kills and s.bestDur == rec.longest) then
                bad = bad or (tostring(key) .. ": summary " .. s.pulls .. "/" .. s.kills)
            end
        end
    end
    check("built at the first login: one record a boss and difficulty", n == total, tostring(n) .. " of " .. total)
    check("each is what its pulls say, and what the summary over them says", bad == nil, bad)
end

P.done("harness_deathsummary")
