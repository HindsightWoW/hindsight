-- Talent overrides: each id is its own action, and the override is
-- still recognised as a PRESS.
--
-- The failure this pins, taken from a live pull:
--
--   450215  Void Blast    you  0.0   ref 21.6   NOT CASTABLE
--   585     Void Blast    you 18.6   ref  2.9   castable
--
--   1253593 Void Shield   you  0.0   ref  6.5   NOT CASTABLE
--   17      Void Shield   you  5.5   ref  3.3   castable
--
-- One button each, split across two ids and compared against itself.
-- The player's casts had been folded onto 585 in combat while the
-- reference, folded out of combat, kept 450215.
--
-- REWRITTEN 2026-09-27 for the distinct-id rule. This file used to pin
-- "talent overrides must fold to one action". The product decision is
-- now that every spell id is its own action: Void Blast is compared as
-- Void Blast. The live failure above is prevented without folding -
-- both sides keep 450215 and meet on one row - and what still matters
-- from the old contract is that an override is recognised as a press
-- (castability), not discarded as a proc. Each section below keeps its
-- scenario and asserts the new contract for it.
local M = dofile("wowstub.lua")
local fails = 0
local function check(name, cond, got)
    if cond then
        print("  ok    " .. name)
    else
        print(("  FAIL  %s%s"):format(name,
            got and ("  (got " .. tostring(got) .. ")") or ""))
        fails = fails + 1
    end
end

-- A talent tree in which Void Blast overrides Smite and Void Shield
-- overrides Power Word: Shield, exactly as the live client reports.
local OVERRIDES = {
    [1] = { granted = 450215,  replaced = 585 },   -- Void Blast / Smite
    [2] = { granted = 1253593, replaced = 17  },   -- Void Shield / PW:S
    [3] = { granted = 47540 },                     -- Penance, no override
}
M.set("C_ClassTalents", {
    GetActiveConfigID = function() return 77 end,
    GetActiveHeroTalentSpec = function() return 18 end,
})
M.set("C_Traits", {
    GetConfigInfo = function() return { treeIDs = { 900 } } end,
    GetTreeNodes = function() return { 1, 2, 3 } end,
    GetNodeInfo = function(_, nid)
        return { entryIDs = { nid }, subTreeID = 18 }
    end,
    GetEntryInfo = function(_, eid) return { definitionID = eid } end,
    GetDefinitionInfo = function(did)
        local o = OVERRIDES[did]
        return o and { spellID = o.granted,
                       overriddenSpellID = o.replaced } or {}
    end,
    GetSubTreeInfo = function() return { isActive = true } end,
})
-- GetBaseSpell knows nothing about talent overrides; that is the whole
-- reason this registration has to exist.
M.set("C_Spell", { GetBaseSpell = function(id) return id end })
M.set("FindBaseSpellByID", function(id) return id end)

-- The replaced ids are in the spellbook; the override ids are not.
local BOOK = { [585] = true, [17] = true, [47540] = true, [116] = true }
M.set("IsPlayerSpell", function(id) return BOOK[id] or false end)
M.set("IsSpellKnown", function(id) return BOOK[id] or false end)
M.set("IsSpellKnownOrOverridesKnown", function(id) return BOOK[id] or false end)

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
assert(type(NS.RegisterTalentOverrides) == "function",
    "RegisterTalentOverrides is missing")

print("talent overrides: distinct ids, recognised as presses")
check("before registration an override id is not a known press",
    NS.Pressable(450215) == false)
local n = NS.RegisterTalentOverrides()
check("registration found the override pairs", n == 2, n)
check("Void Blast keeps its own id", NS.Canon(450215) == 450215, NS.Canon(450215))
check("Void Shield keeps its own id", NS.Canon(1253593) == 1253593, NS.Canon(1253593))
check("Smite keeps its own id", NS.Canon(585) == 585, NS.Canon(585))
check("the pair is recorded as pressed_via, not same_action",
    NS.AbilityRelations.pressedVia[450215] == 585
    and NS.AbilityRelation(450215, 585) == nil,
    NS.AbilityRelation(450215, 585))
check("so Void Blast counts as a press", NS.Pressable(450215) == true)
check("and so does Void Shield", NS.Pressable(1253593) == true)
check("an ability with no override is untouched", NS.Canon(47540) == 47540)
check("unrelated ids stay distinct", NS.Canon(585) ~= NS.Canon(17))

print("Glacial Spike: its own row, pressed on Frostbolt")
-- Icicles: "Upon generating 5 Icicles, Frostbolt upgrades to Glacial
-- Spike for its next cast." IsPlayerSpell(199786) is false for every
-- Frost Mage, so without the hand-kept link it would be discarded.
check("Glacial Spike keeps its own id", NS.Canon(199786) == 199786, NS.Canon(199786))
check("Frostbolt keeps its own id", NS.Canon(116) == 116)
check("Glacial Spike counts as a press", NS.Pressable(199786) == true)
check("the link is pressed_via", NS.AbilityRelations.pressedVia[199786] == 116)
-- Frostfire Bolt is a talent replacement: never folded, before or now.
check("a talent replacement is not folded", NS.Canon(431044) ~= NS.Canon(116))

print("the dynamic case: found by the runtime probe, still not folded")
M.set("C_Traits", {
    GetConfigInfo = function() return { treeIDs = { 900 } } end,
    GetTreeNodes = function() return { 1 } end,
    GetNodeInfo = function() return { entryIDs = { 1 }, subTreeID = 18 } end,
    GetEntryInfo = function() return { definitionID = 1 } end,
    GetDefinitionInfo = function() return { spellID = 450215 } end,
    GetSubTreeInfo = function() return { isActive = true } end,
})
M.set("C_Spell", {
    GetBaseSpell = function(id) return id == 450215 and 585 or id end,
    GetOverrideSpell = function(id) return id end,
})
for k in pairs(NS.AbilityRelations.pressedVia) do NS.AbilityRelations.pressedVia[k] = nil end
NS.CanonReset()
local n2 = NS.RegisterTalentOverrides()
check("the runtime probe finds a dynamic override", n2 >= 1, n2)
check("and records it as pressed_via", NS.AbilityRelations.pressedVia[450215] == 585)
check("without folding it", NS.Canon(450215) == 450215, NS.Canon(450215))

M.set("C_Spell", {
    GetBaseSpell = function(id) return id end,
    GetOverrideSpell = function(id) return id end,
})
for k in pairs(NS.AbilityRelations.pressedVia) do NS.AbilityRelations.pressedVia[k] = nil end
NS.CanonReset()
NS.RegisterTalentOverrides()
check("no link is invented when the client reports none",
    NS.AbilityRelations.pressedVia[450215] == nil)

print("recovering folds from the saved pull is retired")
-- It used to copy the recorder's folds into the player's /hind equiv
-- table. With every id its own action it must write nothing.
_G.HindsightDB = { equiv = {} }
_G.HindsightCharDB = { lastPull = { ownVariant = {
    [585] = 450215, [17] = 1253593, [8092] = 8092 } } }
local seeded = NS.SeedEquivFromPull()
check("seeding writes nothing", seeded == 0 and next(HindsightDB.equiv) == nil, seeded)
check("the reference's Void Blast stays Void Blast", NS.Canon(450215) == 450215,
    NS.Canon(450215))

print(fails == 0 and "harness_overrides: all passed"
    or ("harness_overrides: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
