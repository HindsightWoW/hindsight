-- harness_ejnames.lua
--
-- RULING 005, 1.10.1: RAID INSTANCE NAMES FROM THE ENCOUNTER JOURNAL.
--
-- Warcraft Logs files a whole tier under one zone, so the reference's
-- __zone needed a hand-kept generator table to put Nymrissa and Kith'ix
-- under their own instances. The owner's 12.1.5 client listed every raid
-- boss under its real instance from the journal, by encounter id
-- (2026-10-17), with world bosses under an "instance" named after the
-- tier ("Midnight"). This pins:
--   * a raid boss takes the journal's instance over the reference label;
--   * the tier-named pseudo-instance is never used;
--   * dungeons keep the reference's label;
--   * no journal API, combat, or an open journal: the reference label,
--     and a retry later (combat / open journal only);
--   * the player's selected journal tier is put back;
--   * the zone match picks the boss in the journal's instance.

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
NS.Print = function() end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do print("  load error: " .. e) end

-- The journal, as the owner's client printed it (ids from the reference
-- in this package; 3420 renamed so the journal visibly wins).
local TIERS = { [1] = "Classic", [12] = "Midnight" }
local INSTANCES = {
    { id = 900, name = "Midnight", bosses = { { "Lu'ashal", 3454 } } },
    { id = 901, name = "The Tidebound Grotto", bosses = { { "Nymrissa Wavecaller", 3379 } } },
    -- 12993 is a Warcraft Logs DUNGEON id; if the journal ever used the
    -- same number for a raid boss, the dungeon must keep its own label
    { id = 902, name = "Journal Abyss", bosses = { { "Sszorak", 3420 }, { "The Twin Fangs", 3421 },
                                                    { "Collider", 12993 } } },
}
local current, selectedInstance, calls = 3, nil, 0
local function install()
    EJ_GetNumTiers = function() return 12 end
    EJ_GetCurrentTier = function() return current end
    EJ_SelectTier = function(t) current = t; calls = calls + 1 end
    EJ_GetTierInfo = function(t) return TIERS[t] end
    EJ_GetInstanceByIndex = function(i, isRaid)
        if not isRaid then return nil end
        local x = INSTANCES[i]
        if x then return x.id, x.name end
    end
    EJ_SelectInstance = function(j) selectedInstance = j end
    EJ_GetEncounterInfoByIndex = function(k, j)
        for _, x in ipairs(INSTANCES) do
            if x.id == j then
                local b = x.bosses[k]
                if b then return b[1], "", 0, 0, "", j, b[2] end
                return nil
            end
        end
    end
end
local function zoneOf(id)
    for _, e in ipairs(NS.Encounters() or {}) do
        if tostring(e.id) == tostring(id) then return e.zone, e.kind end
    end
end

S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
local by = NS.Reference.__byEncounter
check("the reference has the bosses this test uses",
    by["3420"] and by["3379"] and by["12993"] and true or false)
local refZone3420 = by["3420"].__zone

print("no journal API: the reference's label")
EJ_GetNumTiers, EJ_SelectTier = nil, nil
NS.ResetInstanceNames()
check("Sszorak keeps the reference zone", zoneOf("3420") == refZone3420, zoneOf("3420"))

print("in combat, then out of it")
install(); NS.ResetInstanceNames()
S.M.set("InCombatLockdown", function() return true end)
check("in combat: nothing read", NS.InstanceNames() == nil)
check("and the journal untouched", calls == 0, calls)
check("in combat: the reference label", zoneOf("3420") == refZone3420, zoneOf("3420"))
S.M.set("InCombatLockdown", function() return false end)

print("the journal open: left alone")
EncounterJournal = { IsShown = function() return true end }
check("open journal: nothing read", NS.InstanceNames() == nil and calls == 0, calls)
EncounterJournal = nil

print("out of combat, journal closed")
local names = NS.InstanceNames() or {}
check("Sszorak under the journal's instance", zoneOf("3420") == "Journal Abyss", zoneOf("3420"))
check("Nymrissa under hers", zoneOf("3379") == "The Tidebound Grotto", zoneOf("3379"))
check("the tier-named world-boss list is not an instance", names["3454"] == nil, names["3454"])
check("a dungeon keeps the reference label",
    select(2, zoneOf("12993")) == "dungeon" and zoneOf("12993") == by["12993"].__zone, zoneOf("12993"))
check("the player's journal tier is put back", current == 3, current)
local before = calls
NS.Encounters(); NS.Encounters()
check("read once, not on every redraw", calls == before, calls - before)

print("the zone match uses the journal's instance")
SWEEP_ZONE = "Journal Abyss"
S.M.set("GetInstanceInfo", function() return SWEEP_ZONE, "raid", 16 end)
HindsightDB.encounter = "12993"
NS.AutoSelectEncounter(nil, nil)
check("standing in the journal's instance selects a boss there",
    HindsightDB.encounter == "3420" or HindsightDB.encounter == "3421", HindsightDB.encounter)

print("a journal that errors")
NS.ResetInstanceNames()
EJ_GetInstanceByIndex = function() error("journal not ready") end
check("an error reads as no journal", NS.InstanceNames() == nil)
check("and the tier is still put back", current == 3, current)
check("the reference label stands", zoneOf("3420") == refZone3420, zoneOf("3420"))

print(failed == 0 and "harness_ejnames: PASS" or ("harness_ejnames: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
