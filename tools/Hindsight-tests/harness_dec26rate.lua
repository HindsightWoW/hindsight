-- harness_dec26rate.lua
--
-- The owner's in-game screenshots, Dec 26 (Ula'tek Mythic, Preservation),
-- screenshot fix 7, on made-up profiles: one count of "below" everywhere.
--   * a personal defensive (the profile's cdRows, kind "def": Obsidian
--     Scales) belongs to Stay Alive and the timeline: never a casting
--     finding, so it sits with "Depends on the fight", not "below";
--   * a spell on GameLists' rateCheck (Reversion, Echo) is compared only on
--     the bosses where the build's leave-one-out check passed (the
--     profile's rateFair: true), and left to the fight where it failed
--     (false); with no entry it reads as before.
-- And screenshot fix 12: a healing cooldown on the timeline (cdRows "heal":
-- Stasis) reads in uses, as the other cooldowns do, and a range whose two
-- ends print the same reads once ("8 in 10: 0.7", not "0.7 to 0.7").

local M = dofile("wowstub.lua")
local P = { failed = 0 }
local function check(label, cond, got)
    if not cond then P.failed = P.failed + 1 end
    print(string.format("  %-4s %s%s", cond and "ok" or "FAIL", label,
        (cond or got == nil) and "" or ("  (got " .. tostring(got) .. ")")))
end

local NS = M.mustLoad({ "GameLists.lua", "Theme.lua", "Core.lua", "Rotation.lua", "Coach.lua" })

local REV, ECHO, SCALES, TD = 366155, 364343, 363916, 357170
local DUR = 300
-- Reversion's field: wide next to its typical (so not "pressed whenever
-- ready"), but not so wide the field disagrees with itself
local REVD = { 0.79, 1.0, 1.2, 1.4, 1.61, 0.2, 20 }
local TIGHT = { 13.1, 13.6, 14.0, 14.6, 15.08, 0.4, 20 }
local SCD = { 0.39, 0.45, 0.5, 0.55, 0.62, 0.05, 20 }

local function run(o)
    local prof = {
        spec = "Preservation", samples = 25, castSamples = 20,
        cpm = { [tostring(REV)] = 1.2, [tostring(ECHO)] = 14.0, [tostring(SCALES)] = 0.5, [tostring(TD)] = 0.5 },
        cpmDist = { [tostring(REV)] = REVD, [tostring(ECHO)] = TIGHT, [tostring(SCALES)] = SCD, [tostring(TD)] = SCD },
        cdRows = { { SCALES, 90, "def" }, { TD, 64, "ext" } },
        rateFair = o.rateFair, runSeconds = 420,   -- Ula'tek's kills run about 7 minutes
    }
    NS.HeroProfile = function() return prof, "Evoker:Preservation", { mode = "hero", name = "Flameshaper", samples = 25 } end
    NS.MyProfile = function() return prof, "Evoker:Preservation" end
    NS.Reference = NS.Reference or {}
    NS.Reference.__contextual = o.ctx
    local counts, seq = { [REV] = 1, [ECHO] = 40, [SCALES] = 0, [TD] = 2 }, {}
    for id, n in pairs(counts) do for _ = 1, n do seq[#seq + 1] = id end end
    HindsightCharDB.lastPull = {
        role = "HEALER", spec = "Preservation", specKey = "Evoker:Preservation",
        counts = counts, seq = seq, events = #seq, start = 0, stop = DUR, duration = DUR,
    }
    NS.SpecKeyOverride = "Evoker:Preservation"
    NS.InvalidateDiff("test")
    local out = NS.RotationDiff()
    local rows = {}
    for _, r in ipairs((out and out.ratesAll) or {}) do rows[r.id] = r end
    for _, r in ipairs((out and out.rates) or {}) do rows[r.id] = rows[r.id] or r end
    return rows, out
end
local function group(r, out)
    return r and NS.ExecutionGroupOf(r, true, out and out.window or DUR)
end

print("1. a personal defensive is not a casting finding")
do
    local rows, out = run({})
    local s, td = rows[SCALES], rows[TD]
    check("Obsidian Scales (cdRows \"def\") is left to the fight", s and s.kind == "contextual" and s.defensive == true, s and s.kind)
    -- UPDATED Deep dive cleanup, addition A (owner): a spell with its own
    -- row on the cooldown timeline is judged there and sits in no cast-rate
    -- list, so Obsidian Scales' group is now "timeline", still never below
    check("so it is never in the below group", group(s, out) == "timeline", group(s, out))
    check("Time Dilation (cdRows \"ext\") is not touched", td and not td.defensive and td.kind ~= "contextual", td and td.kind)
end

print("2. Reversion and Echo: compared only where the leave-one-out check passed")
do
    local rows, out = run({})
    local r = rows[REV]
    check("no rateFair: Reversion reads as before (not left to the fight)", r and r.kind ~= "contextual" and not r.fair, r and r.kind)
    check("and it is below, as before", group(r, out) == "below", group(r, out))
    rows, out = run({ rateFair = { [tostring(REV)] = false, [tostring(ECHO)] = false } })
    r = rows[REV]
    check("check failed (Ula'tek, 4 of 20 told wrongly): left to the fight", r and r.kind == "contextual" and not r.fair, r and r.kind)
    check("so it is not counted below", group(r, out) == "fight", group(r, out))
    check("Echo, failed: left to the fight", rows[ECHO] and rows[ECHO].kind == "contextual", rows[ECHO] and rows[ECHO].kind)
    rows, out = run({ rateFair = { [tostring(REV)] = true }, ctx = { ["Evoker:Preservation"] = { [tostring(REV)] = true } } })
    r = rows[REV]
    check("check passed: compared, even with the spec-wide mark", r and r.kind ~= "contextual" and r.fair == true, r and r.kind)
    check("and below where it is below", group(r, out) == "below", group(r, out))
    rows = run({ ctx = { ["Evoker:Preservation"] = { [tostring(ECHO)] = true } } })
    check("no entry and the spec-wide mark: left to the fight, as before", rows[ECHO] and rows[ECHO].kind == "contextual",
        rows[ECHO] and rows[ECHO].kind)
end

print("3. the coach's casting card counts a fair spell (Coach.lua's ReadyCast)")
do
    local RC = NS.CoachReadyCast
    local rows = run({})
    check("Reversion's field is too wide to call \"pressed whenever ready\"", RC and RC(rows[REV]) == false)
    rows = run({ rateFair = { [tostring(REV)] = true } })
    check("passed the check: the casting card counts it", RC and RC(rows[REV]) == true)
    rows = run({ rateFair = { [tostring(REV)] = false } })
    check("failed the check: it doesn't", RC and RC(rows[REV]) == false)
end

print("4. a healing cooldown on the timeline reads in uses (screenshot fix 12)")
do
    local STASIS = 370537
    -- Stasis at 0.95 a minute over 7-minute kills: 6.7 uses, past the 6 a
    -- kill under which a row is counted in uses anyway
    local function stasis(kind)
        local rows = {}
        local prof = {
            spec = "Preservation", samples = 25, castSamples = 20,
            cpm = { [tostring(STASIS)] = 0.95 }, cpmDist = { [tostring(STASIS)] = { 0.9, 0.92, 0.95, 0.97, 1.0, 0.03, 20 } },
            cdRows = kind and { { STASIS, 90, kind } } or {}, runSeconds = 420,
        }
        NS.HeroProfile = function() return prof, "Evoker:Preservation", { mode = "hero", name = "Flameshaper", samples = 25 } end
        NS.MyProfile = function() return prof, "Evoker:Preservation" end
        HindsightCharDB.lastPull = { role = "HEALER", spec = "Preservation", specKey = "Evoker:Preservation",
            counts = { [STASIS] = 3 }, seq = { STASIS, STASIS, STASIS }, events = 3, start = 0, stop = DUR, duration = DUR }
        NS.InvalidateDiff("test")
        local out = NS.RotationDiff()
        for _, r in ipairs((out and out.ratesAll) or {}) do if r.id == STASIS then return r end end
        for _, r in ipairs((out and out.rates) or {}) do if r.id == STASIS then return r end end
    end
    local r = stasis("heal")
    check("Stasis, a healing cooldown on the timeline, reads in uses", r and r.perFight == true, r and tostring(r.perFight))
    r = stasis(nil)
    check("the same rate with no timeline row reads per minute, as before", r and not r.perFight, r and tostring(r.perFight))
    r = stasis("burst")
    check("a burst cooldown past 6 a kill reads per minute, as before", r and not r.perFight, r and tostring(r.perFight))
    check("\"0.7 to 0.7\" reads \"0.7\"", NS.Span("0.7", "0.7") == "0.7", NS.Span("0.7", "0.7"))
    check("two figures stay a range", NS.Span("0.6", "1.3") == "0.6 to 1.3", NS.Span("0.6", "1.3"))
    check("numbers too", NS.Span(2, 2) == "2" and NS.Span(2, 3) == "2 to 3")
end

NS.Reference.__contextual = nil
print(P.failed == 0 and "harness_dec26rate: PASS" or ("harness_dec26rate: " .. P.failed .. " FAIL"))
os.exit(P.failed == 0 and 0 or 1)
