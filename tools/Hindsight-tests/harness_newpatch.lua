-- harness_newpatch.lua
--
-- Task 16 (PLAN-2.0), ready for new patches: a made-up spec, boss and hero
-- tree, with no top-player data at all. The addon still coaches deaths,
-- moves the follow-up on, says task 13's progress, and nothing errors.
--   1. the made-up player: a spec id the lists don't have (an Evoker's
--      "Chronowarden", 1499), a hero tree no data names (99), and a raid
--      boss the data doesn't have (99001), selected as a stub
--   2. death coaching: the cause that keeps killing you leads
--   3. the follow-up: past it, then killed again, pull by pull
--   4. task 13's progress line, from the pulls' own summaries
--   5. every screen in both views draws, with no error

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

-- ---- 1. the made-up player --------------------------------------------
print("1. a spec, hero tree and boss no data knows")
local SPEC, HERO, ENC = 1499, 99, 99001
local KEY = ENC .. "-16"
S.M.set("UnitClass", function() return "Evoker", "EVOKER", 13 end)
S.M.set("GetSpecialization", function() return 4 end)
S.M.set("GetSpecializationInfo", function() return SPEC, "Chronowarden", "", 1, "DAMAGER", 4 end)
S.M.set("C_ClassTalents", { GetActiveHeroTalentSpec = function() return HERO end, GetActiveConfigID = function() return 1 end })
local realSub = C_Traits.GetSubTreeInfo
C_Traits.GetSubTreeInfo = function(_, sid) return { name = (sid == HERO) and "Timeweaver" or "?", isActive = sid == HERO } end
S.M.set("GetInstanceInfo", function() return "The Hollow Vault", "raid", 16, "Mythic", 20 end)
local errors = {}
NS.InvalidateDiff("test")
print = quiet
NS.AutoSelectEncounter("The Nameless Warden", ENC)
print = P.realPrint
local key, specID, unknown = NS.ResolveSpecKey()
check("the spec id isn't on the list", NS.GameLists.specs[SPEC] == nil and unknown == true, tostring(key))
local prof = NS.MyProfile()
check("no top-player data for it", prof == nil)
local sel = NS.SelectedEncounter()
check("the boss selected as itself, a stub", sel and sel.id == tostring(ENC) and sel.stub == true, sel and sel.id)

-- the boss's pulls, as MythicMirror keeps them: Shattering Gloom kills you
-- around 1:20 on three pulls
local function pull(dur, deaths, others, ts)
    local ds, gd = {}, {}
    for _, d in ipairs(deaths or {}) do
        ds[#ds + 1] = { t = d[1], cause = d[2], spellName = d[2] }
        gd[#gd + 1] = { name = "Tester", t = d[1] + 0.3 }
    end
    for j, t in ipairs(others or {}) do gd[#gd + 1] = { name = "Raider" .. j, t = t } end
    table.sort(gd, function(a, b) return a.t < b.t end)
    return { duration = dur, success = false, deaths = ds, groupDeaths = gd, groupSize = 20, ts = ts,
        date = os.date("%Y-%m-%d %H:%M", ts) }
end
local T0 = 1797900000
local pulls = {}
-- the pull record Rotation.lua saves, for the boss: casts of spells no data names
local function record(p, i)
    local died = p.deaths[1] and p.deaths[1].t or nil
    HindsightCharDB.pulls = HindsightCharDB.pulls or {}
    HindsightCharDB.pulls[tostring(ENC)] = { encounterID = ENC, difficultyID = 16, kind = "boss", duration = p.duration,
        diedAt = died, kill = false, startedAt = p.ts, savedAt = p.ts + p.duration, specKey = key,
        castAt = { 2, 5, 9, 40 }, castID = { 999001, 999002, 999001, 999003 }, label = "The Nameless Warden" }
    HindsightCharDB.lastPull = HindsightCharDB.pulls[tostring(ENC)]
end
local function add(p)
    pulls[#pulls + 1] = p
    record(p, #pulls)
    MythicMirrorCharDB.encounters[KEY] = { name = "The Nameless Warden", pulls = pulls }
    local okA, errA = pcall(NS.CoachAfterPull, KEY, { key = KEY, name = "The Nameless Warden", pulls = pulls })
    if not okA then errors[#errors + 1] = "CoachAfterPull: " .. tostring(errA) end
    if NS.CoachAfterCasts then
        local okC, errC = pcall(NS.CoachAfterCasts, KEY)
        if not okC then errors[#errors + 1] = "CoachAfterCasts: " .. tostring(errC) end
    end
end
time = function(t) if t then return os.time(t) end return T0 + #pulls * 300 + 400 end
HindsightCharDB.coachFollow = {}
HindsightCharDB.castLog = {}
for i = 1, 3 do add(pull(110, { { 78 + i, "Shattering Gloom" } }, { 120, 121, 122 }, T0 + i * 300)) end

-- ---- 2. death coaching --------------------------------------------------
print("2. death coaching with no top-player data")
local ok, items = pcall(NS.Coach)
check("the coach answers", ok, tostring(items))
local head = ok and items[1] or nil
check("its headline is the death: Shattering Gloom", head and head.cause == "Shattering Gloom" and head.tab == "SURVIVAL",
    head and head.title)
check("compared with your own deaths", NS.CoachComparison() == "Your own deaths", NS.CoachComparison())
local function draw(tab, view)
    HindsightCharDB.view = view or "focus"
    local q = print; print = quiet
    local okD, err = pcall(P.draw, tab)
    print = q
    if not okD then errors[#errors + 1] = tab .. "/" .. (view or "focus") .. ": " .. tostring(err) end
    return okD
end
local function entry(k)
    for _, e in ipairs(UI.coachLayout or {}) do if e.key == k then return e end end
end
local function textOf(k)
    local e = entry(k)
    return e and e.fs and C.visible(e.fs) and P.plain(e.fs.__text or "") or nil
end
draw("OVERVIEW")
check("Coach Summary leads with it", (textOf("card.title") or ""):find("Shattering Gloom", 1, true) ~= nil, textOf("card.title"))
local bad, words = C.check(NS)
check("Coach Summary is sound", #bad == 0 and words <= 120, bad[1] or words)
draw("SURVIVAL")
local sa = {}
for _, e in ipairs(UI.coachLayout or {}) do if e.fs and C.visible(e.fs) then sa[#sa + 1] = P.plain(e.fs.__text or "") end end
check("Stay Alive names it", table.concat(sa, "\n"):find("Shattering Gloom", 1, true) ~= nil)

-- ---- 3. the follow-up ---------------------------------------------------
print("3. the follow-up, pull by pull")
add(pull(150, {}, { 130, 131, 132 }, T0 + 4 * 300))          -- past 1:20 alive
local np = NS.CoachNextPull()
check("past it: \"You got past it on your last pull\"", np.follow == "You got past it on your last pull", np.follow)
add(pull(95, { { 80, "Shattering Gloom" } }, { 120, 121 }, T0 + 5 * 300))
draw("OVERVIEW")
local all = {}
for _, e in ipairs(UI.coachLayout or {}) do if e.fs and C.visible(e.fs) then all[#all + 1] = P.plain(e.fs.__text or "") end end
check("killed again: said so", table.concat(all, "\n"):find("killed you again", 1, true) ~= nil, table.concat(all, " | "))

-- ---- 4. task 13's progress --------------------------------------------
print("4. your own progress, from the pulls' own summaries")
local log = HindsightCharDB.castLog[KEY] or {}
check("a summary saved for each pull", #log == #pulls, #log)
check("each with its time alive, with no top-player data", (function()
    for _, s in ipairs(log) do if not tonumber(s.alive) then return false end end
    return #log > 0 end)(), log[1] and tostring(log[1].alive))
-- five more pulls, alive longer each time: ten in all
for i = 6, 10 do add(pull(200, { { 170, "Shattering Gloom" } }, { 180, 181 }, T0 + i * 300)) end
np = NS.CoachNextPull()
local pg = np.tonight and np.tonight.progress
check("ten pulls: the progress line", pg and pg.better == true, pg and NS.CoachRichText(pg.text))
draw("OVERVIEW")
check("drawn under the bars", (textOf("last.progress") or ""):find("^You're living longer") ~= nil, textOf("last.progress"))
bad, words = C.check(NS)
check("Coach Summary still sound", #bad == 0 and words <= 120, bad[1] or words)

-- ---- 5. every screen ---------------------------------------------------
print("5. every screen in both views, no error")
for _, view in ipairs({ "focus", "deep" }) do
    for _, tab in ipairs({ "OVERVIEW", "SURVIVAL", "EXECUTION", "BUILD", "SETTINGS" }) do
        check(view .. ": " .. tab .. " draws", draw(tab, view))
    end
end
check("nothing errored", #errors == 0, errors[1])

C_Traits.GetSubTreeInfo = realSub
P.done("harness_newpatch")
