-- harness_selftest_hero.lua
--
-- NO HERO TALENTS YET IS NOT A FAILURE (2026-09-29).
--
-- On a new level-30 Monk the self test printed "FAIL hero tree resolves"
-- and "FAIL hero entry set built", then "Do not release". Hero talents
-- unlock near max level: below it, no hero tree is expected, and every
-- player running the self test on a levelling character was told the
-- addon was broken. Below max level these are information; at max
-- level a missing hero tree is still a real FAIL.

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

local NS = M.mustLoad({ "SpecData.lua", "Theme.lua", "Core.lua", "Rotation.lua" })
local lines = {}
NS.Print = function(msg) lines[#lines + 1] = tostring(msg) end
local realPrint = print
NS.CurrentHeroTree = function() return nil, nil end
NS.HeroEntrySet = function() return {} end
M.set("GetMaxLevelForLatestExpansion", function() return 90 end)

local function run(level)
    M.set("UnitLevel", function() return level end)
    lines = {}
    local _print = print
    print = function(...) lines[#lines + 1] = table.concat({ ... }, " ") end
    pcall(NS.SelfTest)
    print = _print
    local out = {}
    for _, l in ipairs(lines) do
        local plain = l:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        if plain:find("hero tree resolves", 1, true)
           or plain:find("hero entry set built", 1, true) then
            out[#out + 1] = plain
        end
    end
    return out
end

print = realPrint
local low = run(30)
check("both hero checks ran at level 30", #low == 2, #low)
local lowFail = false
for _, l in ipairs(low) do if l:find("FAIL", 1, true) then lowFail = true end end
check("below max level, no hero tree is not a FAIL", not lowFail, table.concat(low, " | "))
check("and it says why", (low[1] or ""):find("no hero talents yet", 1, true) ~= nil, low[1])

local high = run(90)
local highFail = 0
for _, l in ipairs(high) do if l:find("FAIL", 1, true) then highFail = highFail + 1 end end
check("at max level, a missing hero tree is still a FAIL", highFail == 2, highFail)

print(fails == 0 and "harness_selftest_hero: all passed"
    or ("harness_selftest_hero: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
