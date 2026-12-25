-- harness_specresearch.lua
--
-- From the spec research (docs/coach/specs/), Dec 25:
--   1. Stay Alive's defensive line names the moments, not a count: the
--      times where more than half of the top players still in the fight
--      press that defensive (bighits.py: prof.defMoments). Only on the
--      moments' own difficulty, a raid boss, the data's spec. Under a death
--      fix only when a moment is within 15 s of that death (harness_dec23
--      section 7 checks the card itself)
--   2. burst alignment for damage dealers: two cooldowns top players press
--      together (burstpairs.py: prof.burstPairs); the coach says so when
--      the pull's presses drifted past the pair's limit

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

-- ============================================================
print("1. a defensive's moments")
do
    local prof = { defMomentsDiff = "mythic",
        defMoments = { ["363916"] = { { 213, 60 }, { 102, 55 }, { 130, 70 } } } }
    local pull = { kind = "boss", difficultyID = 16, specKey = "Evoker:Preservation" }
    local ms = NS.DefensiveMoments(363916, pull, prof)
    check("three moments, in time order", ms and #ms == 3 and ms[1].t == 102 and ms[2].t == 130 and ms[3].t == 213)
    check("each with its share of top players", ms and ms[2].pct == 70)
    check("another defensive: none", NS.DefensiveMoments(374348, pull, prof) == nil)
    check("a Heroic pull against Mythic moments: none",
        NS.DefensiveMoments(363916, { kind = "boss", difficultyID = 15 }, prof) == nil)
    check("a key: none", NS.DefensiveMoments(363916, { kind = "key", difficultyID = 16 }, prof) == nil)
    check("no difficulty in the data: none",
        NS.DefensiveMoments(363916, pull, { defMoments = prof.defMoments }) == nil)
    -- the data's own spec only, as the cooldown windows
    local realMP = NS.MyProfile
    NS.MyProfile = function() return prof, "Evoker:Devastation" end
    check("a pull on another spec than the data's: none", NS.DefensiveMoments(363916, pull) == nil)
    NS.MyProfile = function() return prof, "Evoker:Preservation" end
    check("the data's spec: its moments", NS.DefensiveMoments(363916, pull) ~= nil)
    NS.MyProfile = realMP

    -- the card's thing to do: only with a moment within 15 s of its death
    local uses = { line = { { "x" } }, name = "Obsidian Scales", moments = ms }
    local head = { tab = "SURVIVAL", cause = "Mother's Wrath" }
    local realDA = NS.CoachDeathAt
    local function action(t)
        NS.CoachDeathAt = function() return t end
        local a = NS.CoachDefUsesAction(head, uses)
        NS.CoachDeathAt = realDA
        return a and NS.CoachRichText(a)
    end
    check("death at 1:37: the moment at 1:42 first, then the most pressed (2:10)",
        action(97) == "Top players press Obsidian Scales at 1:42 and 2:10 on this boss. You didn't press it.", action(97))
    check("death at 3:20: 3:33 is 13 s away, named with 2:10",
        action(200) == "Top players press Obsidian Scales at 2:10 and 3:33 on this boss. You didn't press it.", action(200))
    check("16 s from every moment: not under the death", action(86) == nil, action(86))
    check("15 s exactly: under it", action(87) ~= nil)
    check("no death time on the card: not under it", action(nil) == nil)
    head.fixed = true
    check("a fixed card: not under it", action(97) == nil)
end

-- ============================================================
print("2. burst alignment for damage dealers")
do
    local BOS, FF = 1249658, 279302
    local prof = { burstPairsDiff = "mythic", burstPairs = { { BOS, FF, 5 } } }
    local function pull(at, id, extra)
        local p = { kind = "boss", difficultyID = 16, duration = 300, castAt = at, castID = id }
        for k, v in pairs(extra or {}) do p[k] = v end
        return p
    end
    check("pressed together: no drift",
        NS.BurstDrift(pull({ 20, 22, 140, 141 }, { BOS, FF, BOS, FF }), prof) == nil)
    local r = NS.BurstDrift(pull({ 20, 22, 140, 180 }, { BOS, FF, BOS, FF }), prof)
    check("the second Breath 40 s from the nearest Fury: drifted 40 s",
        r and r.a == BOS and r.b == FF and r.at == 140 and r.apart == 40, r and r.apart)
    check("5 s apart: within the limit", NS.BurstDrift(pull({ 20, 25 }, { BOS, FF }), prof) == nil)
    check("6 s apart: past it", NS.BurstDrift(pull({ 20, 26 }, { BOS, FF }), prof) ~= nil)
    check("a Breath in the last 5 s before you died isn't judged",
        NS.BurstDrift(pull({ 20, 22, 140 }, { BOS, FF, BOS }, { diedAt = 143 }), prof) == nil)
    check("a Fury after you died doesn't count",
        NS.BurstDrift(pull({ 20, 100 }, { BOS, FF }, { diedAt = 60 }), prof) == nil)
    check("Fury never pressed: not judged", NS.BurstDrift(pull({ 20 }, { BOS }), prof) == nil)
    check("a Heroic pull against Mythic pairs: not judged",
        NS.BurstDrift(pull({ 20, 60 }, { BOS, FF }, { difficultyID = 15 }), prof) == nil)
    check("a key: not judged", NS.BurstDrift(pull({ 20, 60 }, { BOS, FF }, { kind = "key" }), prof) == nil)
    check("no pairs for the spec: nothing", NS.BurstDrift(pull({ 20, 60 }, { BOS, FF }), {}) == nil)

    -- the coach's line, damage dealers only
    local realSN = NS.SpellName
    NS.SpellName = function(id)
        if id == BOS then return "Breath of Sindragosa" elseif id == FF then return "Frostwyrm's Fury" end
        return realSN and realSN(id)
    end
    local it = NS.CoachAlignFix({ role = "DAMAGER", unit = "pull", align = r })
    check("the title: what to do", it and it.title == "Press Breath of Sindragosa with Frostwyrm's Fury", it and it.title)
    check("the proof, word for word", it and it.proof
        == "Top players press Breath of Sindragosa with Frostwyrm's Fury. Yours were 40 s apart", it and it.proof)
    check("one number in the proof", it and select(2, it.proof:gsub("%d+", "")) == 1)
    check("a cooldown fix: rung 3, on Deep dive's casting tab", it and it.rung == 3 and it.tab == "EXECUTION")
    check("no follow-up code, never the cooldown's own uses", it and NS.CoachFixCode(it) == nil)
    check("a healer: not said", NS.CoachAlignFix({ role = "HEALER", unit = "pull", align = r }) == nil)
    check("a tank: not said", NS.CoachAlignFix({ role = "TANK", unit = "pull", align = r }) == nil)
    check("nothing drifted: not said", NS.CoachAlignFix({ role = "DAMAGER", unit = "pull" }) == nil)
    NS.SpellName = realSN
end

P.done("harness_specresearch")
