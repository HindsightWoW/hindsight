-- harness_loadout.lua
--
-- What the build comparison does when it cannot read your talents.
--
-- MyTalents returns an empty table AND a reason when the talent API is
-- not answering. BuildDiff took the table, dropped the reason, and
-- compared the reference against nothing - so every talent the field
-- takes came back as one the player was missing. Run against a real
-- profile that is 71 talents wide, the Overview headlined "71 talents
-- most of the field takes" at HIGH confidence, on a character whose
-- talents had simply not loaded yet.
--
-- This is reachable in the client rather than theoretical: Refresh
-- runs on login and through loading screens, which is when C_Traits is
-- briefly unavailable. It is also the exact failure the addon's rules
-- name first - absence of evidence rendered as maximum divergence -
-- and the confidence attached made it worse, because the number was
-- large and certain and completely invented.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-50s got %-14s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua" })

-- A reference that takes four talents, so a broken comparison has
-- something to be wrong about.
local prof = {
    spec = "Discipline",
    samples = 15,
    nodes = { [900] = 15, [901] = 14, [902] = 13, [903] = 12 },
    entries = { [800] = 15, [801] = 14, [802] = 13, [803] = 12 },
}
NS.HeroProfile = function()
    return prof, "Priest:Discipline",
        { mode = "hero", name = "Voidweaver", samples = 15 }
end
NS.MyProfile = function() return prof, "Priest:Discipline" end

local EMPTY = { nodes = {}, entries = {}, spells = {},
                nodeList = {}, entryList = {}, spellList = {}, granted = 0 }

print("an unreadable loadout returns nothing, with the reason")
NS.MyTalents = function() return EMPTY, "no active talent config" end
local diff, why = NS.BuildDiff()
check("no diff produced", diff, nil)
check("the reason travels", why, "no active talent config")

print("and it does not become a screen of findings")
-- The real damage was downstream: Priorities turns each missing talent
-- into a row, and the Overview headlines the group. One nil here is
-- worth more than any number of caveats further down.
local pr = NS.Priorities and NS.Priorities() or {}
local build = 0
for _, p in ipairs(pr) do
    if p.area == "BUILD" then build = build + 1 end
end
check("no BUILD findings invented", build, 0)

print("a reason is always given, whatever MyTalents says")
-- MyTalents has several failure paths and only some carry a string.
-- A caller that shows `why` must never be handed nil for it.
NS.MyTalents = function() return EMPTY end
local _, why2 = NS.BuildDiff()
check("a reason is synthesised", type(why2), "string")

print("a readable loadout still compares")
NS.MyTalents = function()
    return { nodes = { [900] = 1 }, entries = { [800] = 1 }, spells = {},
             nodeList = { 900 }, entryList = { 800 }, spellList = {},
             granted = 0 }
end
local ok3 = NS.BuildDiff()
check("a diff is produced", type(ok3), "table")

print(failed == 0 and "harness_loadout: all passed"
    or ("harness_loadout: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
