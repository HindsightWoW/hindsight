-- harness_herotie.lua
--
-- 1.10.3 (planner fix after the owner's gate on Lua 5.4, 2026-11-17).
-- NS.HeroSplit picks "the tree top players run" by walking
-- prof.heroPopulation with pairs(). On a tie (25 and 25) the walk order
-- decided the answer: Lua 5.4 randomises it per run, so the Overview
-- read "Top players here run Void-Scarred (25 of 50). You play
-- Annihilator" on one run and "This reference mixes both hero trees" on
-- the next (simulation C13 against its control, Devourer). In the game
-- (5.1) the order is fixed but arbitrary, so on a tie the sentence could
-- name the other tree as "the one top players run", which a tie doesn't
-- support.
-- The rule: on a tie the player's own tree counts as top (no claim that
-- top players run the other one); between two trees that are not the
-- player's, the lower key. The same for prof.heroField.
-- Mutation that must fail: the tie rule removed (">" only).

local M = dofile("wowstub.lua")
local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        fails = fails + 1
        print(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
local NS = M.mustLoad({ "Theme.lua", "Core.lua" })
NS.HeroTreeName = function(k) return k and ("Tree" .. tostring(k)) or nil end

local function split(pop, mine, field)
    NS.CurrentHeroTree = function() return mine, "Tree" .. tostring(mine) end
    return NS.HeroSplit({ heroPopulation = pop, heroField = field }, mine)
end

print("a tie in heroPopulation: the player's own tree counts as top")
-- the reference keys trees by string ("35"), as SpecData writes them;
-- Lua 5.4 seeds string hashes per run, so the walk order varies
for _, keys in ipairs({ { "35", "36" }, { "36", "35" }, { "61", "62" }, { "62", "61" }, { "7", "1000" }, { "1000", "7" } }) do
    local a, b = keys[1], keys[2]
    local pop = { [a] = 25, [b] = 25 }
    local s = split(pop, a)
    check(("tie %s/%s, you play %s: top is yours"):format(a, b, a), s and s.topIsMine == true and s.topSub == a,
        s and tostring(s.topSub))
end

print("a clear majority still names the other tree")
local s = split({ ["35"] = 25, ["36"] = 12 }, "36")
check("25 against 12, you play the 12: top is 35", s and s.topSub == "35" and s.topIsMine == false, s and tostring(s.topSub))

print("a tie in heroField: the same rule")
for _, keys in ipairs({ { "35", "36" }, { "36", "35" } }) do
    local a, b = keys[1], keys[2]
    s = split({ [a] = 25, [b] = 25 }, a, { [a] = 400, [b] = 400 })
    check(("field tie %s/%s, you play %s: top is yours"):format(a, b, a), s and s.topIsMine == true, s and tostring(s.topSub))
end

print("the same answer every run")
local seen = {}
for i = 1, 20 do
    local pop = {}
    if i % 2 == 0 then pop["36"] = 25; pop["35"] = 25 else pop["35"] = 25; pop["36"] = 25 end
    local x = split(pop, "99")  -- neither tree is the player's: the lower key
    seen[tostring(x and x.topSub)] = true
end
local n = 0; for _ in pairs(seen) do n = n + 1 end
check("neither tree yours, tied: always the lower key (35)", n == 1 and seen["35"] == true, next(seen))

print(fails == 0 and "harness_herotie: all passed" or ("harness_herotie: " .. fails .. " FAILED"))
