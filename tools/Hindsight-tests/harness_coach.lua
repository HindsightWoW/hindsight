-- harness_coach.lua
--
-- The coaching engine, with no screen (release 1, task 4). NS.Coach()
-- returns the headline and up to two more, highest rung first. Each rung
-- has a case here that fails when that rung is removed
-- (NS.COACH_RUNGS[r] = nil), and the limits the plan sets are pinned:
-- another difficulty turns rungs 3, 4 and 6 off, healers and tanks never
-- get rung 4, under three minutes alive turns rungs 3 and 4 off, and no
-- item says "I don't know", "not compared" or "too few". The Ula'tek
-- fixture (fixture_counted_deaths.lua) leads with Caustic Waves: its
-- saved deaths don't say what was pressed, so that is rung 2.

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local MM = NS.MM
local R = NS.COACH_RUNGS

check("NS.Coach exists", type(NS.Coach) == "function")
check("seven rungs", type(R) == "table" and #R == 7)

-- ---- inputs, built by hand ---------------------------------------------
local MYTHIC = { difficultyID = 16, refDifficultyID = 16, refDifficulty = "Mythic", window = 300, role = "DAMAGER" }
local HEROIC = { difficultyID = 15, refDifficultyID = 16, refDifficulty = "Mythic", window = 300, role = "DAMAGER" }
local function deaths(n, pressed, name, t0)
    local m = {}
    for i = 1, n do
        m[i] = { t = (t0 or 70) + i, spellName = name or "Caustic Waves",
            pressedChecked = pressed ~= nil or nil, pressed = pressed }
    end
    return { summary = { countedRecent = { { n = n, name = name or "Caustic Waves", members = m } },
        countedRecentOf = 10 }, lastCounted = {} }
end
local COOLDOWN = { perFight = true, mineUses = 1, theirUses = 4, loUses = 3, name = "Stasis", id = 370537 }
local CORE = { perFight = false, mine = 2.1, p10 = 3.0, name = "Kill Command", id = 34026 }
-- Rung 6 counts NS.BuildDiff().missing, one talent at a time (fix after
-- task 7): NS.Priorities groups two or more as "BUILD:take-group", which
-- the rung used to miss, so Priorities here only ever holds that group.
-- How many of 15 top players take each missing talent:
local TALENTS = { 14, 15, 10 }                              -- 10: 2 in 3, not 8 in 10
local realPri, realDiff = NS.Priorities, NS.BuildDiff
local function talents(counts, of)
    NS.Priorities = function()
        return { { id = "BUILD:take-group", agree = 14, samples = of or 15 } }
    end
    NS.BuildDiff = function()
        local miss = {}
        for i, k in ipairs(counts) do miss[i] = { name = "Talent " .. i, count = k, spellID = i } end
        return { samples = of or 15, missing = miss, split = {}, extra = {} }
    end
end
local function untalent() NS.Priorities = function() return {} end; NS.BuildDiff = function() return nil end end
untalent()

local function coach(c) return NS.Coach(c) end
local function head(c) return (coach(c) or {})[1] or {} end
local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end

-- one case per rung: its inputs, and the rung it must lead with
local CASES = {
    [1] = function() return { deaths = deaths(3, {}), rot = MYTHIC, below = {} } end,
    [2] = function() return { deaths = deaths(3, nil), rot = MYTHIC, below = {} } end,
    [3] = function() return { rot = MYTHIC, below = { COOLDOWN } } end,
    [4] = function() return { rot = MYTHIC, below = { CORE } } end,
    [5] = function() return { rot = MYTHIC, below = {},
        deaths = { summary = { countedRecent = {} }, lastCounted = { { t = 70.4, spellName = "Fester Burst" } } } } end,
    [6] = function() talents(TALENTS); return { rot = MYTHIC, below = {} } end,
    [7] = function() return { rot = MYTHIC, below = {} } end,
}

print("1. each rung leads its own case, and the case changes without it")
for rung = 1, 7 do
    local h = head(CASES[rung]())
    check(("rung %d leads its case"):format(rung), h.rung == rung, h.rung)
    local keep = R[rung]
    if rung == 7 then
        -- rung 7 is the floor: without it, its case has no item at all
        R[7] = function() return nil end
        local ok, list = pcall(coach, CASES[7]())
        check("rung 7 removed: its case has no headline", (not ok) or not (list and list[1]), ok and list and list[1] and list[1].rung)
    else
        R[rung] = nil
        local h2 = head(CASES[rung]())
        check(("rung %d removed: its case no longer leads with it"):format(rung), h2.rung ~= rung, h2.rung)
    end
    R[rung] = keep
    untalent()
end

print("2. the items")
do
    local h = head(CASES[1]())
    check("rung 1: use a defensive, for the cause", h.title and h.title:find("^Use a defensive for Caustic Waves"), h.title)
    check("rung 1: deaths at one moment give the time", h.title and h.title:find("around 1:12", 1, true), h.title)
    h = head(CASES[2]())
    check("rung 2: watch for it", h.title and h.title:find("^Watch for Caustic Waves"), h.title)
    check("rung 2: proof counts the last counted deaths", h.proof == "3 of your last 10 counted deaths", h.proof)
    check("rung 2: basis is your own deaths", h.basis == "Your own deaths" and h.tab == "SURVIVAL")
    -- older deaths (no record of what was pressed) count toward rung 2 only
    local mixed = deaths(4, {})
    mixed.summary.countedRecent[1].members[1].pressedChecked = nil
    mixed.summary.countedRecent[1].members[2].pressedChecked = nil
    check("half of them unchecked: rung 2, not rung 1", head({ deaths = mixed, rot = MYTHIC, below = {} }).rung == 2)
    local pressed = deaths(3, { { sid = 1, ago = 2 } })
    check("a defensive pressed each time: rung 2", head({ deaths = pressed, rot = MYTHIC, below = {} }).rung == 2)
    check("two deaths to it is not a pattern", head({ deaths = deaths(2, {}), rot = MYTHIC, below = {} }).rung == 7)
    h = head(CASES[3]())
    check("rung 3: use it more", h.title == "Use Stasis more" and h.tab == "EXECUTION", h.title)
    check("rung 3: names the comparison", h.basis == "Top players on Mythic", h.basis)
    local one = copy(COOLDOWN); one.mineUses = 3
    check("rung 3: one use short is not enough", head({ rot = MYTHIC, below = { one } }).rung == 7)
    h = head(CASES[4]())
    check("rung 4: cast it more", h.title == "Cast Kill Command more", h.title)
    h = head(CASES[5]())
    check("rung 5: watch for it", h.title == "Watch for Fester Burst" and h.proof:find("1:10", 1, true), h.proof)
    local nocause = { summary = {}, lastCounted = { { t = 99 } } }
    h = head({ deaths = nocause, rot = MYTHIC, below = {} })
    check("rung 5 with no cause: the time, never 'nothing stands out'", h.rung == 5 and h.title == "Stay alive past 1:39", h.title)
    h = head(CASES[6]())
    check("rung 6: check the talents 8 in 10 take", h.title == "Check 2 talents" and h.tab == "BUILD", h.title)
    check("rung 6: proof", h.proof == "At least 14 of 15 top players take each", h.proof)
    untalent()
    h = head(CASES[7]())
    check("rung 7: keep going", h.title == "Keep going. Nothing stands out." and h.tab == "OVERVIEW", h.title)
end

print("3. what turns rungs off")
do
    local all = function(rot, role)
        talents(TALENTS)
        local list = coach({ rot = rot, below = { COOLDOWN, CORE }, role = role })
        untalent()
        local seen = {}
        for _, it in ipairs(list) do seen[it.rung] = true end
        return seen
    end
    local s = all(MYTHIC)
    check("on the data's difficulty: 3, 4 and 6", s[3] and s[4] and s[6])
    s = all(HEROIC)
    check("another difficulty: 3, 4 and 6 are off", not s[3] and not s[4] and not s[6] and s[7])
    s = all(MYTHIC, "HEALER")
    check("healers: rung 4 is off", s[3] and not s[4])
    s = all(MYTHIC, "TANK")
    check("tanks: rung 4 is off", s[3] and not s[4])
    -- task 12b part 3 (owner, Dec 22): a healer gets a casting fix only for
    -- a spell top players press whenever it's ready: their 8 in 10 range
    -- narrow next to their typical, and not "depends on the fight"
    local READY = { perFight = false, mine = 2.9, p10 = 3.98, p50 = 4.45, p90 = 4.89, kind = "typical",
        name = "Merithra's Blessing", id = 1256581 }
    local WIDE = { perFight = false, mine = 0.3, p10 = 0.79, p50 = 1.1, p90 = 1.61, kind = "typical",
        name = "Reversion", id = 366155 }
    local function healer(row, role)
        local list = coach({ rot = MYTHIC, below = { row }, role = role or "HEALER" })
        for _, it in ipairs(list) do if it.rung == 4 then return it end end
        return nil
    end
    local hf = healer(READY)
    check("healers: a narrow range (4.0 to 4.9 around 4.5): rung 4", hf and hf.title == "Cast Merithra's Blessing more",
        hf and hf.title)
    check("healers: a wide range (0.8 to 1.6 around 1.1): no rung 4", healer(WIDE) == nil)
    local ctx = copy(READY); ctx.kind = "contextual"
    check("healers: \"depends on the fight\": no rung 4, however narrow", healer(ctx) == nil)
    check("tanks: still none, however narrow", healer(READY, "TANK") == nil)
    check("the rule: spread at most 40% of the typical", NS.CoachReadyCast(READY) and not NS.CoachReadyCast(WIDE))
    local short = copy(MYTHIC); short.window = 179
    s = all(short)
    check("under three minutes alive: 3 and 4 are off", not s[3] and not s[4] and s[6])
end

print("4. three items at most, one per cause, and the words")
do
    talents(TALENTS)
    local c = { deaths = deaths(3, {}), rot = MYTHIC, below = { COOLDOWN, CORE } }
    c.deaths.lastCounted = { { t = 71, spellName = "Caustic Waves" } }
    local list = coach(c)
    check("the headline and two more", #list == 3, #list)
    check("highest rung first", list[1].rung == 1 and list[2].rung == 3 and list[3].rung == 4)
    local causes = 0
    for _, it in ipairs(list) do if it.cause == "Caustic Waves" then causes = causes + 1 end end
    check("Caustic Waves once, not as rungs 1, 2 and 5", causes == 1, causes)
    c.nightsFirst = true
    list = coach(c)
    check("before the night's first pull, talents come first", list[1].rung == 6, list[1].rung)
    untalent()
    local long = deaths(3, nil, "The Very Long Name Of An Ability")
    local h = head({ deaths = long, rot = MYTHIC, below = {} })
    check("a long cause drops the time to stay within 8 words", NS.CoachWords(h.title) <= 8, h.title)
    -- every case: fields, words, numbers, banned phrases
    local bad = {}
    for rung = 1, 7 do
        for _, it in ipairs(coach(CASES[rung]())) do
            for _, k in ipairs({ "id", "rung", "title", "proof", "check", "basis", "tab" }) do
                if it[k] == nil or it[k] == "" then bad[#bad + 1] = rung .. " no " .. k end
            end
            if NS.CoachWords(it.title) > 8 then bad[#bad + 1] = it.title end
            local nums = 0
            for _ in tostring(it.proof):gmatch("%d[%d:%.]*") do nums = nums + 1 end
            if nums > 2 then bad[#bad + 1] = it.proof end
            local text = (it.title .. " " .. it.proof .. " " .. it.check .. " " .. it.basis):lower()
            for _, b in ipairs({ "i don't know", "not compared", "too few" }) do
                if text:find(b, 1, true) then bad[#bad + 1] = text end
            end
        end
        untalent()
    end
    check("every item: all fields, 8 words, two numbers, none of the banned phrases", #bad == 0, bad[1])
end

print("5. the Ula'tek fixture leads with Caustic Waves")
do
    local F = dofile("fixture_counted_deaths.lua")
    local b = F["3492-16"]
    local enc = { key = "3492-16", name = b.name, pulls = dofile("fixture_pulls.lua")(b, MM) }
    local s = MM.BuildEncounterSummary(enc)
    local last = MM.PullDeathsThatMattered(enc.pulls[#enc.pulls], "3492-16")
    local list = coach({ deaths = { summary = s, lastCounted = last }, rot = HEROIC, below = {} })
    local h = list[1] or {}
    check("headline: Caustic Waves", h.title and h.title:find("Caustic Waves", 1, true), h.title)
    check("rung 2: what was pressed isn't saved on those deaths", h.rung == 2, h.rung)
    check("proof: 4 of the last 10 counted", h.proof == "4 of your last 10 counted deaths", h.proof)
end

print("6. read from the addon itself")
do
    NS.Priorities, NS.BuildDiff = realPri, realDiff
    local ok, list = pcall(NS.Coach)
    check("NS.Coach() with no inputs runs", ok, not ok and list or nil)
    check("and returns an item", ok and type(list) == "table" and list[1] ~= nil)
end

print("7. after task 7 (owner): melee by its attacker, whole casts, what rung 7 checked")
do
    local LABEL = MM.MELEE_LABEL
    local function melee(t, who)
        return { t = t, spellName = LABEL, cause = who and (LABEL .. " (" .. who .. ")") or LABEL }
    end
    check("the game's melee label is read, a string", type(LABEL) == "string")
    local isM, who = MM.MeleeAttacker(melee(10, "Blightscale Viper"))
    check("a melee death names its attacker", isM and who == "Blightscale Viper", who)
    check("the attacker is the cause", MM.CauseName(melee(10, "Blightscale Viper")) == "Blightscale Viper")
    isM, who = MM.MeleeAttacker(melee(10))
    check("no attacker saved: melee, with no name to coach on", isM and who == nil and MM.CauseName(melee(10)) == nil)
    check("a spell with an ID is never melee, whatever it is called",
        not MM.MeleeAttacker({ t = 1, spellName = LABEL, cause = LABEL, causeID = 123 }))
    -- the label is translated: recognised by the label saved, not the word
    MM.MELEE_LABEL = "Nahkampf"
    check("a translated label: the attacker still", MM.CauseName({ t = 1, spellName = "Nahkampf",
        cause = "Nahkampf (Blightscale Viper)" }) == "Blightscale Viper")
    check("and the English word is just a name there", MM.CauseName({ t = 1, spellName = "Melee",
        cause = "Melee (Blightscale Viper)" }) == "Melee")
    MM.MELEE_LABEL = LABEL
    -- two attackers are two causes
    local pulls = {}
    for i, who2 in ipairs({ "Blightscale Viper", "Blightscale Viper", "Blightscale Rawling", "Blightscale Viper" }) do
        pulls[i] = { duration = 120, success = true, deaths = { melee(60 + i, who2) }, groupDeaths = {},
            date = "2026-01-01 20:0" .. i }
    end
    local s = MM.BuildEncounterSummary({ key = "9001-16", name = "Boss", pulls = pulls })
    local rows = {}
    for _, r in ipairs(s.countedClusters) do rows[r.name] = r.n end
    check("two attackers, two causes", rows["Blightscale Viper"] == 3 and rows["Blightscale Rawling"] == 1,
        tostring(rows["Blightscale Viper"]) .. "/" .. tostring(rows["Blightscale Rawling"]))
    check("never plain Melee", rows[LABEL] == nil)
    local h = head({ deaths = { summary = s, lastCounted = {} }, rot = HEROIC, below = {} })
    check("the headline names the attacker", tostring(h.title):find("^Watch for Blightscale Viper"), h.title)
    -- no attacker: never "Melee" as a headline
    h = head({ deaths = { summary = { countedRecent = {} }, lastCounted = { melee(83) } }, rot = HEROIC, below = {} })
    check("rung 5, melee with no attacker: stay alive past the time", h.title == "Stay alive past 1:23", h.title)
    local blind = {}
    for i = 1, 4 do blind[i] = melee(60 + i) end
    local cw = {}
    for i = 1, 3 do cw[i] = { t = 80 + i, spellName = "Caustic Waves" } end
    h = head({ deaths = { summary = { countedRecent = { { n = 4, name = "?", members = blind },
        { n = 3, name = "Caustic Waves", members = cw } }, countedRecentOf = 10 }, lastCounted = {} },
        rot = HEROIC, below = {} })
    check("unnamed melee on top: the first named cause leads", tostring(h.title):find("^Watch for Caustic Waves"), h.title)

    -- rung 4 in whole casts over the time compared: 2.8 a minute over
    -- 5 minutes is 14 casts; top players' 4.5 a minute is 22.5, rounded down
    local core = copy(CORE); core.mine, core.p10 = 2.8, 4.5
    h = head({ rot = MYTHIC, below = { core } })
    check("rung 4: whole casts", h.proof == "You cast it 14 times; top players 22 or more", h.proof)
    core.mine = 0.2
    check("one cast: time, not times", head({ rot = MYTHIC, below = { core } }).proof
        == "You cast it 1 time; top players 22 or more")

    -- rung 7 says only what was checked
    h = head({ deaths = { summary = { countedRecent = {} }, lastCounted = {} }, rot = HEROIC, below = {} })
    check("another difficulty: deaths only", h.rung == 7 and h.proof == "Checked: deaths" and h.compared == false, h.proof)
    h = head({ rot = HEROIC, below = {} })
    check("nothing to read: says so", h.proof == "No pull to check yet", h.proof)
    local realState = NS.ExecutionState
    NS.ExecutionState = function() return "compared" end
    talents({})
    h = head({ deaths = { summary = { countedRecent = {} }, lastCounted = {} }, rot = MYTHIC, below = {} })
    check("same difficulty, compared: deaths, casts and talents", h.proof == "Checked: deaths, casts and talents"
        and h.compared == true, h.proof)
    local healer = copy(MYTHIC); healer.role = "HEALER"
    h = head({ deaths = { summary = { countedRecent = {} }, lastCounted = {} }, rot = healer, below = {} })
    check("a healer: cooldowns, not casts", h.proof == "Checked: deaths, cooldowns and talents" and h.compared == true,
        h.proof)
    local short = copy(MYTHIC); short.window = 100
    h = head({ deaths = { summary = { countedRecent = {} }, lastCounted = {} }, rot = short, below = {} })
    check("under three minutes alive: casts weren't compared", h.proof == "Checked: deaths and talents"
        and h.compared == false, h.proof)
    NS.ExecutionState = realState
    untalent()
end

print("8. rung 6 counts missing talents one by one (fix after task 7)")
do
    local realState = NS.ExecutionState
    NS.ExecutionState = function() return "compared" end
    local plain = { deaths = { summary = { countedRecent = {} }, lastCounted = {} }, rot = MYTHIC, below = {} }
    for _, case in ipairs({
        { { 15 }, "Check 1 talent", "All 15 top players take it" },
        { { 15, 13 }, "Check 2 talents", "At least 13 of 15 top players take each" },
        { { 15, 15, 14, 12 }, "Check 4 talents", "At least 12 of 15 top players take each" },
    }) do
        talents(case[1])
        local h = head(plain)
        check(("%d missing: rung 6, %q"):format(#case[1], case[2]),
            h.rung == 6 and h.title == case[2] and h.proof == case[3], tostring(h.title) .. " / " .. tostring(h.proof))
        -- rung 7 itself, asked directly, never says talents were fine
        local r7 = R[7](plain)
        check(("%d missing: rung 7 never lists talents"):format(#case[1]),
            not tostring(r7.proof):find("talents", 1, true), r7.proof)
    end
    talents({ 11, 10 })                 -- under 8 in 10: not missing for the coach
    local h = head(plain)
    check("taken by fewer than 8 in 10: no rung 6, and talents were checked",
        h.rung == 7 and h.proof == "Checked: deaths, casts and talents", h.proof)
    talents({ 15, 15 }, 3)
    NS.BuildDiff = (function(f) return function() local d = f(); d.tooFew = true; return d end end)(NS.BuildDiff)
    h = head(plain)
    check("too few top players: no rung 6, and talents weren't checked",
        h.rung == 7 and h.proof == "Checked: deaths and casts", h.proof)
    NS.BuildDiff = function() return nil end
    h = head(plain)
    check("no build to compare: talents weren't checked", h.proof == "Checked: deaths and casts", h.proof)
    NS.ExecutionState = realState
    untalent()
end

P.done("harness_coach")
