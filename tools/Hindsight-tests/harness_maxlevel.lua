-- harness_maxlevel.lua
--
-- Hindsight compares max-level raid and keystone play. Below that, the
-- reference is not a comparison.
--
-- A level 80 Guardian against level 90 parses produced Ironfur at
-- 3.5/min against 23.6, and 5,207 damage taken per second against
-- 134,867. Every one of those is a true measurement and a false
-- comparison, and the addon presented them as findings because nothing
-- told it the two sides were not comparable.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local LEVEL, CAP_LATEST, CAP_PLAYER = 90, 90, 90
M.set("UnitLevel", function() return LEVEL end)
M.set("GetMaxLevelForLatestExpansion", function() return CAP_LATEST end)
M.set("GetMaxLevelForPlayerExpansion", function() return CAP_PLAYER end)
M.set("C_ClassTalents", {
    GetActiveConfigID = function() return 77 end,
    GetActiveHeroTalentSpec = function() return 19 end,
})

local NS = M.mustLoad({ "Theme.lua", "Core.lua" })
assert(type(NS.AtMaxLevel) == "function", "AtMaxLevel is missing")

print("at the cap, the comparison stands")
check("max level", (NS.AtMaxLevel()), true)

print("below the cap it does not")
LEVEL = 80
check("ten levels down", (NS.AtMaxLevel()), false)
local _, lvl, cap = NS.AtMaxLevel()
check("reports the level", lvl, 80)
check("and the cap", cap, 90)

print("the LATEST cap is used, not the account's")
-- GetMaxLevelForPlayerExpansion reports the cap for what the account
-- owns. A player who has not bought the current expansion is capped
-- lower and is STILL not comparable to current-tier parses, so using
-- their own cap would call them max level and score them against a
-- reference ten levels above. The two APIs agree on a live client and
-- diverge only for exactly this case.
LEVEL, CAP_PLAYER, CAP_LATEST = 80, 80, 90
check("account-capped is still not comparable", (NS.AtMaxLevel()), false)

print("it falls back rather than gating everyone")
-- An addon that silently withholds every comparison because an API
-- moved is worse than one that shows it to a few levelling players.
LEVEL = 90
M.set("GetMaxLevelForLatestExpansion", nil)
M.set("GetMaxLevelForPlayerExpansion", nil)
M.set("MAX_PLAYER_LEVEL", nil)
check("no cap API at all", (NS.AtMaxLevel()), true)
M.set("UnitLevel", nil)
check("no level either", (NS.AtMaxLevel()), true)

print(failed == 0 and "harness_maxlevel: all passed"
    or ("harness_maxlevel: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
