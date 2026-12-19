-- harness_mattered.lua
--
-- Deaths that mattered (release 1, task 2; docs/coach/SPEC-2.0.md).
--
-- A death counts only if at most two others in the group were already
-- dead (at most one in a five-player group), with 0.75 s allowed for
-- the 0.5 s group poll. With no group data, a death in the last 10 s of
-- a wipe is the one that doesn't count. In a key, each death is judged
-- inside its own fight. BuildEncounterSummary keeps every death for
-- Deep dive and adds the counted version beside it.
--
-- Part 6 replays one raider's real Mythic history (anonymised) and must
-- give the plan's table exactly (fixture_counted_deaths.lua, beside this
-- file: no names, dates or realm; published with the owner's consent).

local M = dofile("wowstub.lua")
local ROOT = M.mustLoad({ "Theme.lua", "Core.lua", "MM_Core.lua", "MM_Analysis.lua" })
local NS = ROOT.MM

local failed = 0
local function check(label, cond, got)
    if not cond then failed = failed + 1 end
    print(string.format("  %-4s %s%s", cond and "ok" or "FAIL", label,
        (not cond and got ~= nil) and ("  (got " .. tostring(got) .. ")") or ""))
end

-- a group death list: { name, t } pairs
local function group(list)
    local out = {}
    for _, e in ipairs(list) do out[#out + 1] = { name = e[1], t = e[2] } end
    return out
end
local function times(ts)
    local out = {}
    for i, t in ipairs(ts) do out[#out + 1] = { name = "Other" .. i, t = t } end
    return out
end

print("1. the rule")
do
    local d = { t = 50 }
    check("raid: two already dead, it counts", NS.DeathMattered(d, times({ 10, 20 }), 20))
    check("raid: three already dead, it doesn't", not NS.DeathMattered(d, times({ 10, 20, 30 }), 20))
    check("five-player: one already dead, it counts", NS.DeathMattered(d, times({ 10 }), 5))
    check("five-player: two already dead, it doesn't", not NS.DeathMattered(d, times({ 10, 20 }), 5))
    -- the poll stamps a death up to 0.5 s late; 0.75 s is the margin
    check("within 0.75 s before is not already dead", NS.DeathMattered(d, times({ 10, 20, 49.3 }), 20))
    check("just over 0.75 s before is", not NS.DeathMattered(d, times({ 10, 20, 49.2 }), 20))
    check("after you is not before you", NS.DeathMattered(d, times({ 60, 61, 62 }), 20))
    check("no one else dead, it counts", NS.DeathMattered(d, {}, 20))
end

print("2. your own entry is left out by name")
do
    local p = { duration = 100, success = false,
        deaths = { { t = 50, cause = "X" } },
        groupDeaths = group({ { "A", 10 }, { "Tester", 30 }, { "B", 40 } }) }
    -- with your entry counted as another death it would be three
    check("your earlier death (a battle res) is not another's", #NS.PullDeathsThatMattered(p, "1-16") == 1)
    p.groupDeaths[2].name = "Tester-Realm"
    check("with a realm on the name too", #NS.PullDeathsThatMattered(p, "1-16") == 1)
    p.groupDeaths[2].name = "C"
    check("a third member's death is counted", #NS.PullDeathsThatMattered(p, "1-16") == 0)
end

print("3. group size")
do
    check("recorded size wins", NS.PullGroupSize({ groupSize = 5 }, "1-16") == 5)
    check("a keystone boss with no size: five", NS.PullGroupSize({}, "2000-8") == 5)
    check("a heroic dungeon with no size: five", NS.PullGroupSize({}, "2000-2") == 5)
    check("mythic raid with no size: a raid", NS.PullGroupSize({}, "3492-16") == 20)
    check("no difficulty: a raid", NS.PullGroupSize({}, "manual-Test") == 20)
    local p = { duration = 100, success = false, deaths = { { t = 50 } },
        groupDeaths = group({ { "A", 10 }, { "B", 20 } }) }
    check("two already dead in a dungeon: not counted", #NS.PullDeathsThatMattered(p, "2000-23") == 0)
    check("two already dead in a raid: counted", #NS.PullDeathsThatMattered(p, "2000-16") == 1)
end

print("4. no group data: skip the last 10 s of a wipe")
do
    local p = { duration = 100, success = false,
        deaths = { { t = 30 }, { t = 89.9 }, { t = 90 }, { t = 99 } }, groupDeaths = {} }
    check("empty list: deaths before the last 10 s count", #NS.PullDeathsThatMattered(p, "1-16") == 2)
    p.success = true
    check("a kill has no lost tail", #NS.PullDeathsThatMattered(p, "1-16") == 4)
    p.success = false
    p.groupDeaths = times({ 10, 20, 25 })
    check("with group data, the rule decides (fixture sanity)", #NS.PullDeathsThatMattered(p, "1-16") == 0)
    NS.groupWatchBroken = true
    check("watch broken: the tail rule decides", #NS.PullDeathsThatMattered(p, "1-16") == 2)
    NS.groupWatchBroken = false
end

print("5. keys: each death inside its own fight")
do
    local run = {
        deaths = {
            { t = 300, boss = "Boss", pullAt = 1000, cause = "Slam" },   -- second boss pull
            { t = 600, cause = "Cleave" },                               -- trash
            { t = 900, boss = "Old", cause = "Old" },                    -- saved before pullAt
        },
        groupDeaths = {
            -- the first pull of Boss wiped: three dead, then released
            { name = "A", t = 100, boss = "Boss", pullAt = 900 },
            { name = "B", t = 101, boss = "Boss", pullAt = 900 },
            { name = "C", t = 102, boss = "Boss", pullAt = 900 },
            { name = "Tester", t = 103, boss = "Boss", pullAt = 900 },
            -- second pull: one dead before you
            { name = "A", t = 290, boss = "Boss", pullAt = 1000 },
            { name = "Tester", t = 300.3, boss = "Boss", pullAt = 1000 },
            -- trash: two died long ago, one just before you
            { name = "B", t = 400 }, { name = "C", t = 410 },
            { name = "D", t = 590 },
            { name = "Tester", t = 600.2 },
            -- an old boss record: two deaths in the 30 s before
            { name = "A", t = 880, boss = "Old" }, { name = "B", t = 885, boss = "Old" },
            { name = "Tester", t = 900.2, boss = "Old" },
        },
    }
    local got = NS.RunDeathsThatMattered(run)
    local set = {}
    for _, d in ipairs(got) do set[d.cause] = true end
    check("a boss death is judged against its own pull, not the last one", set.Slam)
    check("a trash death ignores deaths over 30 s before", set.Cleave)
    check("an old boss record with two dead before it: not counted", not set.Old)
    check("two of three", #got == 2, #got)
    run.groupDeaths = {}
    check("no group data in a key: every death counts", #NS.RunDeathsThatMattered(run) == 3)
end

print("6. BuildEncounterSummary: every death, and the counted version beside it")
do
    local enc = { key = "1-16", name = "Boss", pulls = {} }
    for i = 1, 4 do
        enc.pulls[i] = { duration = 100, success = false, date = "2026-12-0" .. i .. " 20:00",
            deaths = { { t = 50, cause = "Late", spellName = "Late", causeID = 2 } },
            groupDeaths = times({ 10, 20, 30, 50.2 }) }
    end
    enc.pulls[5] = { duration = 100, success = false, date = "2026-12-05 20:00",
        deaths = { { t = 15, cause = "Early", spellName = "Early", causeID = 1 } },
        groupDeaths = times({ 10, 15.3, 30 }) }
    local s = NS.BuildEncounterSummary(enc)
    check("every death is still in the total", s.totalDeaths == 5, s.totalDeaths)
    check("and the all-deaths ranking still leads with the late one",
        s.clusters[1] and s.clusters[1].n == 4, s.clusters[1] and s.clusters[1].n)
    check("one death mattered", s.countedDeaths == 1, s.countedDeaths)
    check("four came after the pull was lost", s.lostDeaths == 4, s.lostDeaths)
    check("the counted ranking leads with the early one",
        s.countedClusters[1] and s.countedClusters[1].name == "Early" and s.countedClusters[1].n == 1)
    check("the last 10 counted", s.countedRecentOf == 1 and s.countedRecent[1].name == "Early")
    -- one name under two spell IDs is one cause to the player
    enc.pulls[6] = { duration = 100, success = false, date = "2026-12-06 20:00",
        deaths = { { t = 15, cause = "Early", spellName = "Early", causeID = 99 } }, groupDeaths = {} }
    s = NS.BuildEncounterSummary(enc)
    check("counted causes group by name, across spell IDs",
        s.countedClusters[1].name == "Early" and s.countedClusters[1].n == 2 and #s.countedClusters == 1,
        #s.countedClusters)
    local ids = 0
    for _, c in ipairs(s.clusters) do if c.n == 1 then ids = ids + 1 end end
    check("the all-deaths ranking still splits them by ID, as in 1.10.4", ids == 2, ids)
end

print("7. the fixture gives the plan's table")
local fx = io.open("fixture_counted_deaths.lua", "r")
check("fixture_counted_deaths.lua is beside this harness", fx ~= nil)
if fx then
    fx:close()
    local F = dofile("fixture_counted_deaths.lua")
    local want = {
        ["3492-16"] = { 101, 13, "Caustic Waves", 5, "Caustic Waves", 4 },
        ["3429-16"] = { 176, 67, "Venom Rupture", 19 },
        ["3420-16"] = { 113, 31, "Virulence", 11, "Virulence", 4 },
        ["3421-16"] = { 56, 21, "Visceral Burst", 10, "Visceral Burst", 6 },
    }
    local seen = 0
    for key, w in pairs(want) do
        local b = F[key]
        check(key .. " is in the fixture", b ~= nil)
        if b then
            seen = seen + 1
            -- as the addon saves them: melee as "Melee (attacker)"
            local enc = { key = key, name = b.name, pulls = dofile("fixture_pulls.lua")(b, NS) }
            local s = NS.BuildEncounterSummary(enc)
            local top, rec = s.countedClusters[1] or {}, s.countedRecent[1] or {}
            check(b.name .. ": " .. w[1] .. " deaths", s.totalDeaths == w[1], s.totalDeaths)
            check(b.name .. ": " .. w[2] .. " counted", s.countedDeaths == w[2], s.countedDeaths)
            check(b.name .. ": top counted cause " .. w[3] .. " " .. w[4],
                top.name == w[3] and top.n == w[4], tostring(top.name) .. " " .. tostring(top.n))
            -- the fixture's own top three, melee named by its attacker
            -- (owner, after task 7): Ula'tek's three melee deaths were all
            -- Blightscale Viper
            local want3 = {}
            for i, e in ipairs(b.expect.top) do
                want3[i] = (e[1] == "Melee" and key == "3492-16" and "Blightscale Viper" or e[1]) .. " " .. e[2]
            end
            local got3 = {}
            for i = 1, 3 do
                local r = s.countedClusters[i] or {}
                got3[i] = tostring(r.name) .. " " .. tostring(r.n)
            end
            check(b.name .. ": the top three, " .. table.concat(want3, ", "),
                table.concat(got3, ", ") == table.concat(want3, ", "), table.concat(got3, ", "))
            local plain = false
            for _, r in ipairs(s.countedClusters) do if r.name == NS.MELEE_LABEL then plain = true end end
            check(b.name .. ": no counted cause is plain Melee", not plain)
            -- Deep dive's all-deaths ranking splits melee by attacker too
            -- (fix after task 7): Ula'tek's 43 melee deaths are 37 Blightscale
            -- Viper, 3 Rawling, 2 Wretch and 1 Gore Rattle, not 43 to one
            if key == "3492-16" then
                local c1 = s.clusters[1] or {}
                check(b.name .. ": all deaths, the top row is Blightscale Viper's 37",
                    c1.cause == NS.MELEE_LABEL .. " (Blightscale Viper)" and c1.n == 37,
                    tostring(c1.cause) .. " " .. tostring(c1.n))
            end
            if w[5] then
                check(b.name .. ": in the last 10 counted, " .. w[5] .. " " .. w[6],
                    s.countedRecentOf == 10 and rec.name == w[5] and rec.n == w[6],
                    tostring(rec.name) .. " " .. tostring(rec.n))
            else
                check(b.name .. ": in the last 10 counted, none reaches 3",
                    s.countedRecentOf == 10 and (rec.n or 0) < 3, rec.n)
            end
        end
    end
    check("all four bosses replayed", seen == 4, seen)
end

if failed > 0 then
    print(("harness_mattered: %d FAILED"):format(failed)); os.exit(1)
end
print("harness_mattered: all passed")
