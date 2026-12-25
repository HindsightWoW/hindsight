-- harness_specresearch.lua
--
-- From the spec research (docs/coach/specs/), Dec 25:
--   1. Stay Alive's defensive line names the moments, not a count: the
--      times where more than half of the top players still in the fight
--      press that defensive (bighits.py: prof.defMoments). Only on the
--      moments' own difficulty, a raid boss, the data's spec. Under a death
--      fix only when a moment is within 15 s of that death (harness_dec23
--      section 7 checks the card itself)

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

P.done("harness_specresearch")
