-- harness_dec27c.lua
--
-- THE OWNER'S FOLLOW-UPS TO 3b19d02 (Dec 27).
--
--   1. raid utility and movement cooldowns (GameLists' byWindow: Time
--      Spiral, Stampeding Roar, Leg Sweep...): no row by default; with a
--      window top players' 9 in 10 pass on the boss, the row, its verdict
--      and its plan line. Short movement (Roll), forms and the like: never
--   2. Innervate per spec (GameLists' notTimedFor): Restoration keeps its
--      row; on Balance, Feral and Guardian it is "the raid decides"
--   3. a raid-wide cooldown on a damage dealer or a tank (Rallying Cry,
--      Darkness, Zephyr...): the box stays, its verdict reads "Top players'
--      raids use it at 1:43", and it never counts in the chip. A healer's
--      is judged as before

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
NS.Refresh = function() end
local function demo(d) print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. d); print = P.realPrint end
local function rich(x) return NS.CoachRichText and NS.CoachRichText(x or {}) or "" end

local IV, SPIRAL, LEG, ROLL, RAKE = 12472, 374968, 119381, 109132, 1822
local INNERVATE, RALLY, DARK, REWIND = 29166, 97462, 196718, 363534
local MYTHIC = 16
local NAMES = { [IV] = "Icy Veins", [SPIRAL] = "Time Spiral", [LEG] = "Leg Sweep", [ROLL] = "Roll", [RAKE] = "Rake",
    [INNERVATE] = "Innervate", [RALLY] = "Rallying Cry", [DARK] = "Darkness", [REWIND] = "Rewind" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or realName(id) end

local CS = rawget(_G, "C_Spell")
local realBase, realCharges = CS and CS.GetSpellBaseCooldown, CS and CS.GetSpellCharges
CS.GetSpellBaseCooldown = function() return 120000 end
CS.GetSpellCharges = function() return nil end
local realCan, realKnown, realWorn = NS.CanPress, NS.RefSpellKnown, NS.EquippedOnUseSpells
NS.CanPress = function() return true end
NS.RefSpellKnown = function() return true end
NS.EquippedOnUseSpells = function() return {} end

local function pull(o)
    o = o or {}
    local p = { castAt = {}, castID = {}, duration = o.duration or 300, kill = true, difficultyID = MYTHIC,
        specKey = o.spec or "Mage:Frost", role = o.role or "DAMAGER", kind = "boss" }
    for _, c in ipairs(o.casts or {}) do p.castAt[#p.castAt + 1] = c[2]; p.castID[#p.castID + 1] = c[1] end
    return p
end
local function tl(p, prof)
    local t = NS.CooldownTimeline(p, prof)
    local by = {}
    for _, r in ipairs(t and t.rows or {}) do by[r.id] = r end
    return by, t
end
local function card2(p, prof)
    demo("dps")
    local rot = P.deep(NS.RotationDiff())
    rot.window = 300
    local b = NS.CoachBoard({ rot = rot, role = p.role, pull = p, prof = prof,
        timing = NS.CooldownTiming(p, prof) }).blocks[2]
    demo("off")
    local by = {}
    for _, r in ipairs(b.rows or {}) do by[r.id] = r end
    return b, by
end
local function planText(p, prof)
    return table.concat(NS.PlanText(NS.NextPullPlan(p, prof)) or {}, " | ")
end

-- ======================================================================
print("1. raid utility and movement: a row only with a window")
do
    check("Time Spiral, Leg Sweep: byWindow; Roll and Rake never",
        NS.NotTimed(SPIRAL) and not NS.RowNever(SPIRAL) and NS.NotTimed(LEG) and not NS.RowNever(LEG)
        and NS.RowNever(ROLL) and NS.RowNever(RAKE))
    local rows = { { IV, 120, "burst" }, { SPIRAL, 120, "raid" }, { LEG, 60, "raid" } }
    local p = pull({ spec = "Evoker:Preservation", role = "HEALER", casts = { { IV, 25 }, { SPIRAL, 108 } } })
    -- no window: no row, even on the build's rows
    local prof = { cdRows = rows, cdWindowsDiff = "mythic", cdWindows = { { IV, 20, 40 } } }
    local by = tl(p, prof)
    check("no window: no Time Spiral or Leg Sweep row", by[IV] and not by[SPIRAL] and not by[LEG])
    check("  and no plan line", not planText(p, prof):find("Time Spiral", 1, true), planText(p, prof))
    -- top players' 9 in 10 window at 1:47
    prof = { cdRows = rows, cdWindowsDiff = "mythic",
        cdWindows = { { IV, 20, 40 }, { SPIRAL, 107, 111 }, { LEG, 150, 160 }, { ROLL, 50, 55 }, { RAKE, 5, 10 } } }
    local ct = NS.CooldownTiming(p, prof)
    check("with its window: Time Spiral and Leg Sweep are judged", ct.ids[SPIRAL] and ct.ids[LEG])
    check("  Roll (short movement) and Rake never", not ct.ids[ROLL] and not ct.ids[RAKE])
    by = tl(p, prof)
    check("Time Spiral's row: pressed at 1:48, on time", by[SPIRAL] and by[SPIRAL].status == "On time, 1:48",
        by[SPIRAL] and by[SPIRAL].status)
    check("Leg Sweep's row: not pressed", by[LEG] and by[LEG].status == "Not pressed", by[LEG] and by[LEG].status)
    check("no Roll or Rake row", not by[ROLL] and not by[RAKE])
    local b, cb = card2(p, prof)
    check("card 2: Time Spiral on time, Leg Sweep missed", cb[SPIRAL] and cb[SPIRAL].cat == "ok" and cb[LEG]
        and cb[LEG].cat == "miss" and b.chip == "1 missed", b.chip)
    local text = planText(p, prof)
    check("the plan: \"1:47 Time Spiral\"", text:find("1:47 Time Spiral", 1, true) ~= nil, text)
    check("  and nothing for Roll", not text:find("Roll", 1, true), text)
    -- NS.TimelineIds asks NS.CooldownTiming for the pull's own windows
    local realCT = NS.CooldownTiming
    NS.CooldownTiming = function(pp, pf) return realCT(pp, pf or prof) end
    local ids = NS.TimelineIds(p, prof)
    NS.CooldownTiming = realCT
    check("with its row it leaves the cast rates", ids[SPIRAL] and not ids[ROLL])
end

-- ======================================================================
print("2. Innervate, per spec")
do
    check("Balance, Feral, Guardian: the raid's", NS.NotTimedReason(INNERVATE, "Druid:Balance") == "raid"
        and NS.NotTimedReason(INNERVATE, "Druid:Feral") == "raid" and NS.NotTimedReason(INNERVATE, "Druid:Guardian") == "raid")
    check("Restoration: no reason, a cooldown", NS.NotTimedReason(INNERVATE, "Druid:Restoration") == nil
        and not NS.NotTimed(INNERVATE, "Druid:Restoration"))
    local prof = { cdRows = { { INNERVATE, 180, "def" } }, cdWindowsDiff = "mythic", cdWindows = { { INNERVATE, 30, 50 } } }
    local resto = pull({ spec = "Druid:Restoration", role = "HEALER", casts = { { INNERVATE, 35 } } })
    local by = tl(resto, prof)
    check("Restoration keeps its row and its window", by[INNERVATE] and by[INNERVATE].status == "On time, 0:35",
        by[INNERVATE] and by[INNERVATE].status)
    for _, spec in ipairs({ "Druid:Balance", "Druid:Feral", "Druid:Guardian" }) do
        local p = pull({ spec = spec, role = (spec == "Druid:Guardian") and "TANK" or "DAMAGER", casts = { { INNERVATE, 35 } } })
        local b2 = tl(p, prof)
        local ct = NS.CooldownTiming(p, prof)
        check(spec .. ": no row, no window", not b2[INNERVATE] and not (ct.ids and ct.ids[INNERVATE]))
        check(spec .. ": back with the cast rates", not NS.TimelineIds(p, prof)[INNERVATE])
    end
    -- the casting: "the raid decides" on Balance, not on Restoration
    local cprof = { spec = "Balance", samples = 20, castSamples = 20, role = "dps",
        cpm = { [tostring(INNERVATE)] = 0.3, [tostring(IV)] = 5 },
        cpmDist = { [tostring(INNERVATE)] = { 0.2, 0.25, 0.3, 0.35, 0.4, 0.05, 20 },
            [tostring(IV)] = { 4, 4.5, 5, 5.5, 6, 0.5, 20 } } }
    local rHero, rMy, rOver = NS.HeroProfile, NS.MyProfile, NS.SpecKeyOverride
    local saved = HindsightCharDB.lastPull
    local function classify(spec, role)
        NS.HeroProfile = function() return cprof, spec, { mode = "hero", name = "x", samples = 20 } end
        NS.MyProfile = function() return cprof, spec end
        NS.SpecKeyOverride = spec
        HindsightCharDB.lastPull = { role = role, spec = spec:match(":(.+)"), specKey = spec,
            counts = { [INNERVATE] = 1, [IV] = 25 }, seq = { IV }, events = 100, start = 0, stop = 300, duration = 300,
            identity = 2 }
        NS.InvalidateDiff("dec27c")
        local out = NS.RotationDiff() or {}
        for _, r in ipairs(out.ratesAll or out.rates or {}) do if r.id == INNERVATE then return r end end
    end
    local r = classify("Druid:Balance", "DAMAGER")
    check("Balance's Innervate: not compared, the raid decides", r and r.kind == "situational" and r.raidDecides == true,
        r and r.kind)
    r = classify("Druid:Restoration", "HEALER")
    check("Restoration's Innervate: never \"the raid decides\"", r and not r.raidDecides, r and r.kind)
    HindsightCharDB.lastPull = saved
    NS.HeroProfile, NS.MyProfile, NS.SpecKeyOverride = rHero, rMy, rOver
    NS.InvalidateDiff("dec27c")
end

-- ======================================================================
print("3. a raid-wide cooldown on a damage dealer or a tank")
do
    check("Rallying Cry, Darkness, Rewind: GameLists' raidWide", NS.GameLists.raidWide[RALLY]
        and NS.GameLists.raidWide[DARK] and NS.GameLists.raidWide[REWIND])
    local prof = { cdRows = { { IV, 120, "burst" }, { RALLY, 180, "raid" } }, cdWindowsDiff = "mythic",
        cdWindows = { { IV, 20, 40 }, { RALLY, 103, 110 } } }
    local p = pull({ casts = { { IV, 25 } } })
    local ct = NS.CooldownTiming(p, prof)
    local w
    for _, r in ipairs(ct.rows) do if r.id == RALLY then w = r end end
    check("its window stays, never judged", w and w.verdict == "raid" and w.judged == false, w and w.verdict)
    check("  never the coach's miss", NS.CooldownTimingMiss(ct) == nil)
    local by = tl(p, prof)
    check("the timeline: \"Top players' raids use it at 1:43\"", by[RALLY]
        and by[RALLY].status == "Top players' raids use it at 1:43" and #by[RALLY].windows == 1,
        by[RALLY] and by[RALLY].status)
    local b, cb = card2(p, prof)
    check("card 2: its row says so", cb[RALLY] and cb[RALLY].cat == "raid"
        and cb[RALLY].text == "Top players' raids use it at 1:43", cb[RALLY] and cb[RALLY].text)
    check("  and the chip doesn't count it: \"1 of 1 on time\"", b.tone == "green" and b.chip == "1 of 1 on time", b.chip)
    check("  nor Deep dive's answer", b.counts and b.counts.judged == 1 and b.counts.missed == 0,
        b.counts and b.counts.judged)
    -- only the raid's: grey, the sentence says when the raids use it
    b = card2(p, { cdRows = { { RALLY, 180, "raid" } }, cdWindowsDiff = "mythic", cdWindows = { { RALLY, 103, 110 } } })
    check("only a raid-wide row: grey, \"Top players' raids use Rallying Cry at 1:43.\"", b.tone == "grey"
        and rich(b.why) == "Top players' raids use Rallying Cry at 1:43.", rich(b.why))
    -- a tank's Darkness (the build ships it as "def"; the list says raid-wide)
    local tp = pull({ spec = "Demon Hunter:Vengeance", role = "TANK", casts = { { IV, 25 } } })
    local tprof = { cdRows = { { IV, 120, "burst" }, { DARK, 180, "def" } }, cdWindowsDiff = "mythic",
        cdWindows = { { IV, 20, 40 }, { DARK, 103, 110 } } }
    by = tl(tp, tprof)
    check("a tank's Darkness: the same words", by[DARK] and by[DARK].status == "Top players' raids use it at 1:43",
        by[DARK] and by[DARK].status)
    b = card2(tp, tprof)
    check("  not in the chip", b.chip == "1 of 1 on time", b.chip)
    -- the box at a top players' moment (defMoments): the same, never "You
    -- didn't press it"
    local realLP = NS.LongestPullOnBoss
    NS.LongestPullOnBoss = function() return 300 end
    local mprof = { cdRows = { { IV, 120, "burst" }, { DARK, 180, "def" } }, cdWindowsDiff = "mythic",
        cdWindows = { { IV, 20, 40 } }, defMoments = { [tostring(DARK)] = { { 103, 60 } } }, defMomentsDiff = "mythic" }
    by = tl(tp, mprof)
    local bx = by[DARK] and by[DARK].boxes and by[DARK].boxes[1]
    check("a tank's Darkness box at 1:43: kept, not judged", bx and bx.verdict == "raid" and bx.judged == false,
        bx and bx.verdict)
    check("  its words: \"Top players' raids use it at 1:43\"", by[DARK]
        and by[DARK].status == "Top players' raids use it at 1:43", by[DARK] and by[DARK].status)
    b = card2(tp, mprof)
    check("  card 2: a raid row, not counted", b.chip == "1 of 1 on time", b.chip)
    NS.LongestPullOnBoss = realLP
    -- a healer's raid cooldown: judged as before
    local hp = pull({ spec = "Evoker:Preservation", role = "HEALER", casts = { { IV, 25 } } })
    local hprof = { cdRows = { { IV, 120, "heal" }, { REWIND, 180, "raid" } }, cdWindowsDiff = "mythic",
        cdWindows = { { IV, 20, 40 }, { REWIND, 103, 110 } } }
    by = tl(hp, hprof)
    check("a healer's Rewind: \"Not pressed\"", by[REWIND] and by[REWIND].status == "Not pressed",
        by[REWIND] and by[REWIND].status)
    b = card2(hp, hprof)
    check("  and the chip counts it: \"1 missed\"", b.chip == "1 missed", b.chip)
    check("  the coach's miss is it", (NS.CooldownTimingMiss(NS.CooldownTiming(hp, hprof)) or {}).id == REWIND)
end

CS.GetSpellBaseCooldown, CS.GetSpellCharges = realBase, realCharges
NS.CanPress, NS.RefSpellKnown, NS.EquippedOnUseSpells = realCan, realKnown, realWorn
P.done("harness_dec27c")
