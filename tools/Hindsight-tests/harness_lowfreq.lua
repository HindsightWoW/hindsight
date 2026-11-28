-- harness_lowfreq.lua
--
-- LOW-FREQUENCY ABILITIES ARE COUNTED, NOT RATED; SITUATIONAL ONES ARE
-- SHOWN, NOT SCORED. (2026-09-27, from 55 holdout logs.)
--
-- Rule 2. A cooldown used twice a fight has a per-minute rate set mostly
-- by fight length, and a field of whole-number counts produces bands
-- like "0.9 to 0.9". The addon compares these in USES: the field's rate
-- times THIS pull's length (so a 4-minute wipe is not held to a
-- 7-minute kill), with a tolerance of one whole use outside the field's
-- range, because a count cannot be off by 0.3.
--
-- Rule 3. Interrupts, taunts and movement depend on assignments and
-- positioning the addon cannot see. They keep their row and never
-- become a finding. Only ids verified for 12.1 (trait data, or named by
-- Warcraft Logs in a validation report) are listed; none are guessed.

local M = dofile("wowstub.lua")
local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        fails = fails + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

M.set("IsPlayerSpell", function() return true end)
M.set("IsSpellKnown", function() return true end)
M.set("IsSpellKnownOrOverridesKnown", function() return true end)
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

local REWIND, EMERALD, COUNTERSPELL, TOLL = 363534, 355913, 2139, 375576
local DILATION = 357170          -- a cooldown the field uses ~4 times
local DUR = 420                                   -- a 7-minute pull
local prof = { spec = "Preservation", samples = 20, castSamples = 20, role = "healer",
    cpm = { [tostring(REWIND)] = 0.3, [tostring(EMERALD)] = 10.0,
            [tostring(COUNTERSPELL)] = 0.7, [tostring(TOLL)] = 0.91,
            [tostring(DILATION)] = 0.6 },
    cpmDist = {
        [tostring(REWIND)] = { 0.2, 0.25, 0.3, 0.35, 0.4, 0.05, 14 },
        [tostring(EMERALD)] = { 9.0, 9.5, 10.0, 10.5, 11.0, 0.5, 20 },
        [tostring(COUNTERSPELL)] = { 0.5, 0.6, 0.7, 0.8, 0.9, 0.1, 18 },
        [tostring(TOLL)] = { 0.91, 0.91, 0.91, 0.91, 0.91, 0.0, 20 },
        [tostring(DILATION)] = { 0.55, 0.57, 0.6, 0.63, 0.65, 0.03, 18 },
    } }
NS.HeroProfile = function() return prof, "Evoker:Preservation",
    { mode = "hero", name = "Flameshaper", samples = 20 } end
NS.MyProfile = function() return prof, "Evoker:Preservation" end
NS.SpecKeyOverride = "Evoker:Preservation"

local function run(counts, dur)
    HindsightCharDB.lastPull = { role = "HEALER", spec = "Preservation",
        specKey = "Evoker:Preservation", counts = counts, seq = { EMERALD },
        events = 100, start = 0, stop = dur, duration = dur, identity = 2 }
    NS.InvalidateDiff("test")
    local out = NS.RotationDiff() or {}
    local all, found = {}, {}
    for _, r in ipairs(out.ratesAll or out.rates or {}) do all[r.id] = r end
    for _, r in ipairs(out.rates or {}) do found[r.id] = r end
    return all, found, out
end

print("rule 2: a cooldown is compared in uses per fight")
local all, found = run({ [EMERALD] = 70, [REWIND] = 0, [COUNTERSPELL] = 5, [TOLL] = 6, [DILATION] = 0 }, DUR)
local rw = all[REWIND]
check("Rewind has a row", rw ~= nil)
check("it is a per-fight row", rw and rw.perFight == true)
check("your uses are a count", rw and rw.mineUses == 0, rw and rw.mineUses)
check("the field's uses are scaled to this pull",
    rw and rw.theirUses and math.abs(rw.theirUses - 2.1) < 0.01, rw and rw.theirUses)
-- UPDATED (holdout, 2026-09-27): a per-fight row now clears the same
-- robust z as every per-minute row, in uses with a one-use floor. The
-- tolerance-only rule raised findings on held-out top players from 0.28
-- to 0.42; with the z check it is 0.21. 0 where the field uses 1.4-2.8
-- is a 2.1-use gap: shown in the table, not told as advice.
check("0 where the field uses 1.4 to 2.8 is shown, not a finding",
    found[REWIND] == nil and all[REWIND].band == "below", all[REWIND] and all[REWIND].band)
check("0 where the field uses about 4.2 is a finding",
    found[DILATION] ~= nil)
check("a core ability stays per minute", all[EMERALD] and not all[EMERALD].perFight)

all, found = run({ [EMERALD] = 70, [REWIND] = 1, [COUNTERSPELL] = 5, [TOLL] = 6, [DILATION] = 4 }, DUR)
check("one use, just under the field, is within the one-use tolerance",
    found[REWIND] == nil and all[REWIND] and all[REWIND].band == "within",
    all[REWIND] and all[REWIND].band)

print("a wipe is held to its own length")
all, found = run({ [EMERALD] = 30, [REWIND] = 0, [COUNTERSPELL] = 2, [TOLL] = 3, [DILATION] = 2 }, 180)
check("in 3 minutes the field would use Rewind about 0.9 times",
    all[REWIND] and all[REWIND].theirUses and math.abs(all[REWIND].theirUses - 0.9) < 0.01,
    all[REWIND] and all[REWIND].theirUses)
check("so none is not a finding", found[REWIND] == nil)

print("an ability used often stays per minute")
all, found = run({ [EMERALD] = 70, [REWIND] = 2, [COUNTERSPELL] = 5, [TOLL] = 6, [DILATION] = 4 }, DUR)
check("Divine Toll at about 6.4 a fight is per minute",
    all[TOLL] and not all[TOLL].perFight, all[TOLL] and tostring(all[TOLL].perFight))

print("rule 3: situational abilities are shown, never scored")
all, found = run({ [EMERALD] = 70, [REWIND] = 2, [COUNTERSPELL] = 0, [TOLL] = 6, [DILATION] = 4 }, DUR)
check("Counterspell keeps its row", all[COUNTERSPELL] ~= nil)
check("marked situational", all[COUNTERSPELL] and all[COUNTERSPELL].kind == "situational",
    all[COUNTERSPELL] and all[COUNTERSPELL].kind)
check("and never a finding, even at zero", found[COUNTERSPELL] == nil)
check("the list holds only verified ids",
    NS.SITUATIONAL and NS.SITUATIONAL[2139] == "interrupt"
    and NS.SITUATIONAL[115546] == "taunt" and NS.SITUATIONAL[109132] == "movement")

print("the finding speaks in uses")
all, found = run({ [EMERALD] = 70, [REWIND] = 2, [COUNTERSPELL] = 5, [TOLL] = 6, [DILATION] = 0 }, DUR)
local fnd
for _, f in ipairs(NS.Priorities and NS.Priorities() or {}) do
    if f.spellID == DILATION then fnd = f end
end
check("a per-fight finding exists", fnd ~= nil)
check("its numbers are uses", fnd and fnd.unit == "uses", fnd and fnd.unit)
check("its sentence is in uses, not per minute",
    fnd and fnd.detail and fnd.detail:find("times") ~= nil
    and fnd.detail:find("per minute") == nil, fnd and fnd.detail)

print("bug 5: fewer than five reference players is not a field")
-- Live demo: "Light's Blessing 0.0 per minute against their 1.6" at HIGH
-- confidence, on a row reading "no spread recorded" - a racial fewer than
-- five reference players cast. With distributions in the data, such a
-- row is shown and never scored.
do
    local RACIAL = 1263768
    prof.cpm[tostring(RACIAL)] = 1.6          -- no cpmDist entry: under 5 users
    local _, found = run({ [EMERALD] = 70, [REWIND] = 2, [COUNTERSPELL] = 5,
                           [TOLL] = 6, [DILATION] = 4 }, DUR)
    check("a row without a spread is not a finding", found[RACIAL] == nil)
    local told = false
    for _, f in ipairs(NS.Priorities() or {}) do
        if f.spellID == RACIAL then told = true end
    end
    check("and is never told as advice", told == false)
    -- Data that carries no distributions at all keeps the old fallback.
    local saved = prof.cpmDist
    prof.cpmDist = nil
    _, found = run({ [EMERALD] = 70, [REWIND] = 2, [COUNTERSPELL] = 5,
                     [TOLL] = 6, [DILATION] = 4 }, DUR)
    check("data with no distributions still uses the fallback", found[RACIAL] ~= nil)
    prof.cpmDist = saved
    prof.cpm[tostring(RACIAL)] = nil
end

print("below max level: shown for shape, never told as advice")
-- Found on a level-30 Monk: the score cards were withdrawn with no
-- reason on screen, and the rate findings were still told - "Blackout
-- Kick below nine in ten of them", measured against max-level parses.
do
    M.set("UnitLevel", function() return 30 end)
    M.set("GetMaxLevelForLatestExpansion", function() return 90 end)
    local all, found, out = run({ [EMERALD] = 70, [REWIND] = 0, [COUNTERSPELL] = 5,
                                  [TOLL] = 6, [DILATION] = 0 }, DUR)
    check("the reason is carried", out.belowMaxLevel ~= nil
        and out.belowMaxLevel.level == 30 and out.belowMaxLevel.cap == 90)
    check("no rate is a finding", next(found) == nil)
    local told = 0
    for _, f in ipairs(NS.Priorities() or {}) do if f.spellID then told = told + 1 end end
    check("and none is told as advice", told == 0, told)
    check("every rate is still shown", all[EMERALD] ~= nil and all[DILATION] ~= nil)
    M.set("UnitLevel", function() return 90 end)
    all, found = run({ [EMERALD] = 70, [REWIND] = 0, [COUNTERSPELL] = 5,
                       [TOLL] = 6, [DILATION] = 0 }, DUR)
    check("at max level the finding returns", found[DILATION] ~= nil)
end

print(fails == 0 and "harness_lowfreq: all passed" or ("harness_lowfreq: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
