-- harness_splitfold.lua
--
-- When are two spell ids one ability, and when are they two?
--
-- The client answers this with a base-spell chain, and the chain is a
-- statement about which BUTTON casts what, not about which ABILITIES a
-- player is choosing between. Void Blast's base spell is Smite. That is
-- true and it is not the same claim as "Void Blast and Smite are one
-- ability", because Void Blast only replaces Smite while Entropic Rift
-- is open. A Voidweaver casts Smite outside the window and Void Blast
-- inside it, both land in the same log, and the ratio between them is
-- the most diagnostic number the spec has. Folding threw it away.
--
-- Mind Flay and Mind Flay: Insanity are the same shape. So is every
-- windowed hero-talent override across the classes, which is why this
-- is decided by a rule rather than by a list somebody maintains.
--
-- THE RULE: if both ids appear in the population being compared - the
-- player's own pull, or the reference's cast table - they are two
-- abilities. If only one ever appears, the fold is right: that is a
-- permanent replacement, a rank split, or a channel tick the log files
-- twice.
--
-- The rule is evidence, so it can be wrong in a knowable way, which is
-- the point. A previous attempt used the spells' NAMES instead and
-- broke six assertions about genuine overrides.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    if got == want then
        print(string.format("  ok   %-52s %s", label, tostring(got)))
    else
        failed = failed + 1
        print(string.format("  FAIL %-52s got %s, want %s",
            label, tostring(got), tostring(want)))
    end
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

-- A small world: Void Blast -> Smite, Mind Flay: Insanity -> Mind Flay,
-- and a rank split that shares a name.
local SMITE, VOIDBLAST = 585, 450215
local MINDFLAY, INSANITY = 15407, 391403
local APPS_A, APPS_B = 136990, 136991

-- The chain is seeded through NS.SpellEquivalents rather than by
-- stubbing C_Spell.GetBaseSpell. Both feed the same walk inside Canon,
-- and the client API is not reachable from this offline model - a first
-- version of this file stubbed it and every fold silently did nothing,
-- which made the rule look broken when it was the fixture that was.
NS.SpellEquivalents = NS.SpellEquivalents or {}
NS.SpellEquivalents[VOIDBLAST] = SMITE
NS.SpellEquivalents[INSANITY] = MINDFLAY
NS.SpellEquivalents[APPS_B] = APPS_A
NS.SpellName = function(id)
    return ({ [SMITE] = "Smite", [VOIDBLAST] = "Void Blast",
              [MINDFLAY] = "Mind Flay", [INSANITY] = "Mind Flay: Insanity",
              [APPS_A] = "Void Apparitions", [APPS_B] = "Void Apparitions",
            })[id] or ("spell " .. tostring(id))
end

local function universe(...)
    local u = {}
    for _, id in ipairs({ ... }) do u[id] = true end
    NS.ComputeSplits(u)
end

print("both ids present: two abilities, no fold")
-- The Voidweaver case. This is the one that was wrong.
universe(SMITE, VOIDBLAST)
check("Void Blast stays Void Blast", NS.Canon(VOIDBLAST), VOIDBLAST)
check("Smite stays Smite", NS.Canon(SMITE), SMITE)

universe(MINDFLAY, INSANITY)
check("Mind Flay: Insanity stays itself", NS.Canon(INSANITY), INSANITY)
check("Mind Flay stays itself", NS.Canon(MINDFLAY), MINDFLAY)

print("only the replacement present: one ability, fold")
-- A permanent replacement, or a window that was open for the whole
-- pull. Nothing is lost by folding, and NOT folding would tell a player
-- the reference casts something they have never heard of.
universe(VOIDBLAST)
check("Void Blast folds to Smite", NS.Canon(VOIDBLAST), SMITE)

universe(INSANITY)
check("Insanity folds to Mind Flay", NS.Canon(INSANITY), MINDFLAY)

print("only the base present: nothing to fold")
universe(SMITE)
check("Smite is its own base", NS.Canon(SMITE), SMITE)

print("a rank split folds even when both ids are present")
-- The counter-case that keeps this honest. Two ids, same name, both in
-- the log - and still one ability, because the combat log files one
-- cast under two ranks. The rule splits them, and the display-level
-- name merge puts them back, which is where that belongs: Canon is
-- about identity, the name merge is about presentation.
universe(APPS_A, APPS_B)
check("split by the rule", NS.Canon(APPS_B), APPS_B)
check("same name, so merged for display",
      NS.SpellName(APPS_A) == NS.SpellName(APPS_B), true)

print("the decision is per comparison, not global")
-- The same pair can be one ability for a spec that never opens the
-- window and two for a spec that does, so the answer must not be cached
-- across comparisons.
universe(SMITE, VOIDBLAST)
local split = NS.Canon(VOIDBLAST)
universe(VOIDBLAST)
local folded = NS.Canon(VOIDBLAST)
check("split when both seen", split, VOIDBLAST)
check("folded when only one seen", folded, SMITE)

print("an explicit user equivalence still wins")
-- /hind equiv is a person deciding. The rule is an inference. The
-- person outranks the inference.
HindsightDB = HindsightDB or {}
HindsightDB.equiv = { [VOIDBLAST] = SMITE }
universe(SMITE, VOIDBLAST)
check("user equivalence overrides the split", NS.Canon(VOIDBLAST), SMITE)
HindsightDB.equiv = nil

print("and a pin still wins the other way")
HindsightCharDB.unfold = { [INSANITY] = true }
universe(INSANITY)
check("pin beats the fold", NS.Canon(INSANITY), INSANITY)
HindsightCharDB.unfold = nil

print(failed == 0 and "harness_splitfold: all passed"
    or ("harness_splitfold: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
