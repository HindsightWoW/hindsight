-- harness_shippedrelations.lua
--
-- The 60 talent replacements SpecData now ships, registered so the
-- comparison can use them.
--
-- The live symptom this answers: /hind debug reported
--   talent overrides registered: 0  (from 138 granted spells,
--                                    138 probed at runtime)
-- The runtime probe asks the client which of the player's granted
-- spells override something, and for talent replacements the client
-- says nothing at all. The game's trait data does say, the generator
-- now emits it per Class:Spec, and this is the code that reads it.
--
-- REPLACEMENT, NEVER SAME_ACTION. Void Blast reported as Smite is one
-- player, one loadout, one press under two ids - an artefact, safe to
-- fold. Shimmer against Blink is two players who chose differently.
-- Folding that would claim their rates match when they are not
-- pressing the same button.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-48s got %-14s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

-- 258 is Shadow Priest, so ResolveSpecKey lands on "Priest:Shadow"
-- through the id table rather than a localized name.
M.set("GetSpecialization", function() return 1 end)
M.set("GetSpecializationInfo", function() return 258, "Shadow" end)
M.set("UnitClass", function() return "Priest", "PRIEST" end)

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
assert(type(NS.RegisterShippedRelations) == "function",
    "RegisterShippedRelations is missing")

local function reset()
    NS.AbilityRelations.sameAction = {}
    NS.AbilityRelations.replacement = {}
end

print("nothing shipped, nothing registered")
-- Data built before the generator emitted spellRelations. Must be a
-- clean zero, not an error.
NS.ReferenceMeta = {}
reset()
check("no table", NS.RegisterShippedRelations(), 0)
NS.ReferenceMeta = { spellRelations = "not a table" }
check("wrong type", NS.RegisterShippedRelations(), 0)

print("only this spec's pairs are registered")
-- Pairs are scoped: four separate Paladin talents replace Crusader
-- Strike, and a Priest must not inherit any of them.
NS.ReferenceMeta = { spellRelations = {
    ["Priest:Shadow"] = { replacement = { { 14914, 589 }, { 1246517, 34861 } } },
    ["Paladin:Protection"] = { replacement = { { 53595, 35395 } } },
} }
reset()
check("two registered", NS.RegisterShippedRelations(), 2)
check("mine is related", NS.AbilityRelation(14914, 589), "replacement")
check("the other spec is not", NS.AbilityRelation(53595, 35395), nil)

print("registered as REPLACEMENT, not same_action")
-- The distinction the whole design rests on. same_action feeds Canon()
-- and would merge two different buttons into one row.
check("not folded", NS.AbilityRelations.sameAction[14914], nil)
check("recorded as replacement", NS.AbilityRelations.replacement[14914], 589)
check("and Canon is untouched", NS.SpellEquivalents[14914], nil)

print("the relation reads in both directions")
-- IdentityMismatches asks about the pair whichever side it met first.
check("forward", NS.AbilityRelation(14914, 589), "replacement")
check("reverse", NS.AbilityRelation(589, 14914), "replacement")

print("junk in the table cannot register or raise")
NS.ReferenceMeta = { spellRelations = { ["Priest:Shadow"] = { replacement = {
    { 14914, 589 },          -- good
    { 999, 999 },            -- a spell does not replace itself
    { "x", 589 },            -- not a number
    { 700 },                 -- half a pair
    {},                      -- nothing at all
} } } }
reset()
check("only the usable one", NS.RegisterShippedRelations(), 1)
check("self-pair rejected", NS.AbilityRelation(999, 999), nil)

print("an unknown spec registers nothing")
M.set("GetSpecialization", function() return nil end)
M.set("GetSpecializationInfo", function() return nil end)
M.set("UnitClass", function() return nil end)
reset()
check("no key, no pairs", NS.RegisterShippedRelations(), 0)

print("overrides in the file are NOT registered")
-- The file also carries pairs where a talent's own spell id is not the
-- id that gets cast. Those are a castability fact and nothing reads
-- castability from a relation table yet. Registering them as
-- same_action would fold ids for a consumer that does not exist.
M.set("GetSpecialization", function() return 1 end)
M.set("GetSpecializationInfo", function() return 258, "Shadow" end)
NS.ReferenceMeta = { spellRelations = { ["Priest:Shadow"] = {
    replacement = { { 14914, 589 } },
    override    = { { 388917, 115203 } },
} } }
reset()
check("replacement only", NS.RegisterShippedRelations(), 1)
check("override not folded", NS.AbilityRelation(388917, 115203), nil)

print("choice-node alternatives register too")
-- Frost Mage's Blizzard is two spell ids on one node, both named
-- Blizzard. A live reference carried both at 0.8 and 1.9 casts a
-- minute, so the field's usage split across two rows and one read as
-- "you are missing 1.9/min" to whoever picked the other. Neither id
-- declares a replacement or an override - only the node relates them.
M.set("GetSpecializationInfo", function() return 64, "Frost" end)
M.set("UnitClass", function() return "Mage", "MAGE" end)
NS.ReferenceMeta = { spellRelations = { ["Mage:Frost"] = {
    replacement = { { 212653, 1953 } },
    choice      = { { 190356, 1248829 } },
} } }
reset()
local nrep, nchoice = NS.RegisterShippedRelations()
check("replacements counted", nrep, 1)
check("choices counted separately", nchoice, 1)
check("the Blizzard pair relates",
    NS.AbilityRelation(190356, 1248829), "replacement")

print("a choice is a build difference, never a fold")
-- Folding two options of a choice node would report matching rates for
-- two different buttons.
check("not same_action", NS.AbilityRelations.sameAction[190356], nil)
check("Canon untouched", NS.SpellEquivalents[190356], nil)

print("the two counts are reported apart")
-- One total would hide which list is empty, and they fail for
-- different reasons: no replacements is normal for a spec, no choices
-- would mean the data predates them.
check("stored for the diagnostic", NS._shippedRelations, 1)
check("and so is the other", NS._shippedChoices, 1)

NS.ReferenceMeta = { spellRelations = { ["Mage:Frost"] = {
    choice = { { 190356, 1248829 } } } } }
reset()
nrep, nchoice = NS.RegisterShippedRelations()
check("choices work with no replacements", nchoice, 1)
check("and report zero, not nil", nrep, 0)

print(failed == 0 and "harness_shippedrelations: all passed"
    or ("harness_shippedrelations: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
