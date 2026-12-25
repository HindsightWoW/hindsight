-- harness_benchmark.lua
--
-- Task 14 (PLAN-2.0), benchmark against Mythic. A setting, off by default:
-- "Compare Heroic and Normal pulls with Mythic top players". When on, a
-- Heroic or Normal raid pull is compared with Mythic top players, and the
-- header says "compared with top players on Mythic" in amber. The
-- cooldown windows and the plan keep the pull's own difficulty when that
-- data exists (owner, Dec 25). Off: as before (harness_heroic).
--   1. off, each difficulty: as before
--   2. on, each difficulty: Heroic and Normal compared with Mythic; Mythic,
--      Raid Finder and keys unchanged
--   3. the header, in amber, in both views
--   4. the cooldown windows and the plan: the pull's own difficulty first
--   5. no Mythic data: the pull's own difficulty, else your own deaths
--   6. the setting itself: off by default, one click each way

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end
local function has(lines, s)
    for _, l in ipairs(lines) do if l:find(s, 1, true) then return true end end
    return false
end
local function quick()
    HindsightCharDB.view = "focus"
    local q = print; print = quiet; P.draw("EXECUTION"); print = q
    local bad, words, lines = C.check(NS, UI.content.quickWins)
    return lines, bad, words
end
local realPull = NS.SelectedPull
local function onDifficulty(id)
    NS.InvalidateDiff("test")
    NS.SelectedPull = function()
        local p = realPull()
        if type(p) ~= "table" then return p end
        local c = {}
        for k, v in pairs(p) do c[k] = v end
        c.difficultyID = id
        return c
    end
end
local function bench(on) HindsightDB = HindsightDB or {}; HindsightDB.benchMythic = on or nil; NS.InvalidateDiff("test") end
-- made-up Heroic data: the demo's Mythic profile, relabelled Heroic
local function heroicData(windows)
    local sel = NS.SelectedEncounter()
    local prof, key = NS.MyProfile()
    local h = P.deep(prof)
    h.difficulty = "heroic"
    h.cdWindows, h.cdWindowsDiff, h.defMoments, h.defMomentsDiff = nil, nil, nil, nil
    if windows then h.cdWindows, h.cdWindowsDiff = windows, "heroic" end
    NS.ReferenceByDifficulty = { heroic = {
        meta = { difficulty = "heroic", generated = "2026-12-19" },
        ref = { __byEncounter = { [sel.id] = { __name = sel.name, __kind = "raid", [key] = h } },
            __contextual = NS.Reference.__contextual },
    } }
    NS.InvalidateDiff("test")
    return h
end
local function noHeroic() NS.ReferenceByDifficulty = nil; NS.InvalidateDiff("test") end
local function castRungs()
    for _, it in ipairs(NS.Coach()) do if it.rung == 3 or it.rung == 4 or it.rung == 6 then return true end end
    return false
end
local DIFFS = { { 16, "Mythic" }, { 15, "Heroic" }, { 14, "Normal" }, { 17, "Raid Finder" } }

demo("dps")
local mprof = NS.MyProfile()
check("the demo's profile is Mythic's", mprof and mprof.difficulty == "mythic")

-- ============================================================
print("1. off (the default): each difficulty as before")
bench(false)
noHeroic()
for _, d in ipairs(DIFFS) do
    onDifficulty(d[1])
    local want = d[1] == 16 and "Top players on Mythic" or "Your own deaths"
    check(d[2] .. ": " .. want, NS.CoachComparison() == want, NS.CoachComparison())
    check(d[2] .. ": not benchmarked", NS.CoachBenchmarked() == false)
end
onDifficulty(15)
check("Heroic, no Heroic data: \"Casting is compared on Mythic pulls\"", has(quick(), "Casting is compared on Mythic pulls"))
check("... and no casting or talent rung", not castRungs())
local h = heroicData()
onDifficulty(15)
check("Heroic with Heroic data: Heroic's profile, as before", (NS.MyProfile()) == h)
check("... compared with top players on Heroic", NS.CoachComparison() == "Top players on Heroic", NS.CoachComparison())

-- ============================================================
print("2. on: Heroic and Normal compared with Mythic top players")
bench(true)
for _, withHeroic in ipairs({ false, true }) do
    local tag = withHeroic and " (Heroic data too)" or " (no Heroic data)"
    if withHeroic then heroicData() else noHeroic() end
    for _, d in ipairs({ { 15, "Heroic" }, { 14, "Normal" } }) do
        onDifficulty(d[1])
        local p = NS.MyProfile()
        check(d[2] .. tag .. ": Mythic's profile", p and p.difficulty == "mythic")
        local rot = NS.RotationDiff()
        check(d[2] .. tag .. ": compared with top players on Mythic", NS.CoachComparison(rot) == "Top players on Mythic",
            NS.CoachComparison(rot))
        check(d[2] .. tag .. ": benchmarked", NS.CoachBenchmarked(rot) == true)
        check(d[2] .. tag .. ": casting is compared", NS.ExecutionState(rot) == "compared", NS.ExecutionState(rot))
        local lines, bad, words = quick()
        check(d[2] .. tag .. ": Quick Wins has no \"compared on\" line", not has(lines, "Casting is compared on"))
        check(d[2] .. tag .. ": talents judged, not optional", not has(lines, "Optional"))
        check(d[2] .. tag .. ": Quick Wins is sound", #bad == 0 and words <= 120, bad[1] or words)
        check(d[2] .. tag .. ": the casting and talent rungs are on", castRungs())
        for _, it in ipairs(NS.Coach()) do
            if it.rung == 3 or it.rung == 4 or it.rung == 6 then
                check(d[2] .. tag .. ": its basis names Mythic: " .. tostring(it.basis), it.basis == "Top players on Mythic")
            end
        end
    end
end
noHeroic()
onDifficulty(16)
check("on, Mythic pull: compared with Mythic, not benchmarked", NS.CoachComparison() == "Top players on Mythic"
    and NS.CoachBenchmarked() == false)
onDifficulty(17)
check("on, Raid Finder: your own deaths, as before", NS.CoachComparison() == "Your own deaths"
    and NS.CoachBenchmarked() == false)
demo("dps key")
bench(true)
check("on, a key: unchanged, never benchmarked", NS.CoachBenchmarked() == false)
demo("dps")

-- ============================================================
print("3. the header says so, in amber")
local function header(view)
    HindsightCharDB.view = view
    local q = print; print = quiet; P.draw("OVERVIEW"); print = q
    local H = UI.header
    return view == "focus" and (H.focus.__text or "") or (H.sub.__text or "")
end
bench(true)
onDifficulty(15)
local f = header("focus")
check("Focus: \"compared with top players on Mythic\"", P.plain(f):find("compared with top players on Mythic", 1, true) ~= nil,
    P.plain(f))
check("... in amber", P.hasCode(f, T.gold))
local dd = header("deep")
check("Deep dive: on Mythic, in amber", P.plain(dd):find("on Mythic", 1, true) ~= nil and P.hasCode(dd, T.gold), P.plain(dd))
bench(false)
f = header("focus")
check("off, Heroic: no amber in the header", not P.hasCode(f, T.gold), P.plain(f))
onDifficulty(16)
bench(true)
f = header("focus")
check("on, Mythic pull: no amber", not P.hasCode(f, T.gold) and P.plain(f):find("top players on Mythic", 1, true) ~= nil,
    P.plain(f))
bench(true)
onDifficulty(14)
for _, tab in ipairs({ "OVERVIEW", "SURVIVAL", "EXECUTION" }) do
    HindsightCharDB.view = "focus"
    local q = print; print = quiet; local ok = pcall(P.draw, tab); print = q
    check("on, Normal: " .. tab .. " draws", ok)
end

-- ============================================================
print("4. cooldown windows and the plan: the pull's own difficulty first")
local SID = 137639
noHeroic()
NS.SelectedPull = realPull
NS.InvalidateDiff("test")
mprof = NS.MyProfile()      -- the demo was switched to a key and back: its profile again
mprof.cdWindows, mprof.cdWindowsDiff = { { SID, 20, 40 } }, "mythic"
mprof.defMoments, mprof.defMomentsDiff = nil, nil
bench(true)
heroicData({ { SID, 50, 70 } })
onDifficulty(15)
local ct = NS.CooldownTiming()
check("Heroic data with windows: Heroic's windows", ct and ct.any and ct.diffName == "Heroic" and ct.same,
    ct and tostring(ct.diffName))
local plan = NS.NextPullPlan(NS.SelectedPull())
check("... the plan from them, on Heroic", plan and plan.lines[1] and plan.lines[1].t == 50 and plan.dataName == "Heroic",
    plan and plan.lines[1] and plan.lines[1].t)
heroicData()           -- Heroic data, no windows
onDifficulty(15)
ct = NS.CooldownTiming()
check("Heroic data without windows: Mythic's, judged", ct and ct.any and ct.diffName == "Mythic" and ct.same,
    ct and tostring(ct.diffName))
plan = NS.NextPullPlan(NS.SelectedPull())
check("... the plan from Mythic's, and says so", plan and plan.lines[1].t == 20 and plan.dataName == "Mythic"
    and plan.diffName == "Heroic", plan and plan.dataName)
check("... the NSRT note keeps the pull's difficulty", NS.PlanNote(plan, "nsrt", "Tester", "Boss"):find("Difficulty:Heroic;", 1, true) ~= nil)
noHeroic()
onDifficulty(14)
ct = NS.CooldownTiming()
check("Normal: Mythic's windows, judged", ct and ct.diffName == "Mythic" and ct.same)
bench(false)
onDifficulty(15)
ct = NS.CooldownTiming()
check("off, Heroic: Mythic's windows not judged, as before", ct and ct.any and not ct.same)
check("off, Heroic: no plan", NS.NextPullPlan(NS.SelectedPull()) == nil)
heroicData({ { SID, 50, 70 } })
onDifficulty(15)
ct = NS.CooldownTiming()
check("off, Heroic data: Heroic's windows, as before", ct and ct.diffName == "Heroic" and ct.same)
mprof.cdWindows, mprof.cdWindowsDiff = nil, nil
noHeroic()

-- ============================================================
print("5. on, with no Mythic data for the spec")
bench(true)
local sel = NS.SelectedEncounter()
local set = NS.ActiveSet()
local _, key = NS.MyProfile()
local saved = set[key]
local hh = heroicData()
set[key] = nil
NS.InvalidateDiff("test")
onDifficulty(15)
check("Heroic data: the pull's own difficulty's", (NS.MyProfile()) == hh)
check("... compared with top players on Heroic, not benchmarked", NS.CoachComparison() == "Top players on Heroic"
    and NS.CoachBenchmarked() == false)
f = header("focus")
check("... no amber", not P.hasCode(f, T.gold), P.plain(f))
noHeroic()
onDifficulty(14)
check("no data at all: your own deaths", NS.CoachComparison() == "Your own deaths")
local okAll = true
for _, tab in ipairs({ "OVERVIEW", "SURVIVAL", "EXECUTION" }) do
    HindsightCharDB.view = "focus"
    local q = print; print = quiet; local ok = pcall(P.draw, tab); print = q
    okAll = okAll and ok
end
check("... and every screen draws", okAll)
set[key] = saved
NS.InvalidateDiff("test")

-- ============================================================
print("6. the setting")
local row
for _, o in ipairs(UI.__settingRows or {}) do
    if o.title == "Compare Heroic and Normal pulls with Mythic top players" then row = o end
end
check("in Settings, in the owner's words", row ~= nil)
HindsightDB.benchMythic = nil
check("off by default", row and row.get() == "Off")
row.set("On")
check("On sets it", HindsightDB.benchMythic == true and NS.BenchMythicOn())
row.set("Off")
check("Off clears it", HindsightDB.benchMythic == nil and not NS.BenchMythicOn())

NS.SelectedPull = realPull
bench(false)
P.done("harness_benchmark")
