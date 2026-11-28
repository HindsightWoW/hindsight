-- harness_distinctids.lua
--
-- EVERY SPELL ID IS ITS OWN ACTION.
--
-- Product decision (2026-09-27): transformed spells are distinct spells.
-- Voidform and Void Volley, Mind Flay and Mind Flay: Insanity, Frostbolt
-- and Glacial Spike each get their own row, compared against the field's
-- rate for that exact id. Nothing folds one id into another unless the
-- PLAYER says so with /hind equiv.
--
-- The old fold was also inconsistent by construction: the client answers
-- GetBaseSpell for an active override in combat and not out of it, so the
-- player's Void Blast folded to Smite while the reference kept Void Blast
-- ("one ability, two rows, a six-fold difference that does not exist").
--
-- What must NOT change: the set of casts that count. The castability
-- filter used to test the FOLDED id, because an override's raw id is not
-- in the spellbook. It now tests the raw id OR what the client / the
-- hand-kept list says the button was pressed as - for counting only,
-- never for which row the cast lands in. A channel bolt still does not
-- count.
--
-- Pinned:
--   identity   no client fold, no built-in fold, /hind equiv still folds
--   recorder   raw ids counted; overrides counted; bolts not; nothing
--              written to the player's equiv table; pull marked
--   migration  auto-learned folds cleared once; a later user fold kept
--   RotationDiff
--              no display-name merge; echo/triggered ids are not rows
--              but are listed; a pull recorded under folding is legacy;
--              a pressed-via reference ability is compared, not
--              labelled unavailable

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

-- Frames that keep their scripts, so events can be delivered.
local frames = {}
M.set("CreateFrame", function()
    local fr = { scripts = {} }
    setmetatable(fr, { __index = function(_, k)
        if k == "SetScript" then
            return function(self, n, fn) self.scripts[n] = fn; return self end
        end
        return function() return fr end
    end })
    frames[#frames + 1] = fr
    return fr
end)
local now = 1000
M.set("GetTime", function() return now end)
M.set("C_Timer", { After = function() end,
                   NewTicker = function() return { Cancel = function() end } end })
M.set("C_ChallengeMode", { GetActiveChallengeMapID = function() return nil end,
                           GetMapUIInfo = function() return "x" end })
M.set("GetInstanceInfo", function() return "The Venomous Abyss", "raid", 14 end)
M.set("UnitClass", function() return "Priest", "PRIEST", 5 end)

-- 585 Smite, 15407 Mind Flay, 116 Frostbolt: pressable.
-- 450215 Void Blast, 391403 Mind Flay: Insanity: overrides the client
--   maps to a base IN COMBAT. 199786 Glacial Spike: aura-driven, the
--   client maps it to nothing; the hand-kept list does.
-- 47666 Penance bolt: not pressable, maps to nothing.
local SPELLBOOK = { [585] = true, [15407] = true, [116] = true,
                    [1001] = true, [1002] = true, [360995] = true,
                    [355913] = true, [197835] = true, [31935] = true, [31936] = true }
local BASE = { [450215] = 585, [391403] = 15407 }
M.set("IsPlayerSpell", function(id) return SPELLBOOK[id] or false end)
M.set("IsSpellKnown", function(id) return SPELLBOOK[id] or false end)
M.set("IsSpellKnownOrOverridesKnown", function(id) return SPELLBOOK[id] or false end)
local NAMES = { [1001] = "Blizzard", [1002] = "Blizzard",
    -- Rule 4: an echo is one press only between same-named ids.
    [360995] = "Verdant Embrace", [361195] = "Verdant Embrace",
    [1297761] = "Voracious Heart of Ula'tek", [106951] = "Berserk",
    -- Either-order pairs (12.1.5): Shuriken Storm's two ids; a pair the
    -- client can press both of; a pair with different names.
    [197835] = "Shuriken Storm", [212743] = "Shuriken Storm",
    [31935] = "Avenger's Shield", [31936] = "Avenger's Shield",
    [777001] = "Alpha", [777002] = "Beta" }
M.set("C_Spell", {
    GetBaseSpell = function(id) return BASE[id] or id end,
    GetOverrideSpell = function(id) return id end,
    GetSpellName = function(id) return NAMES[id] or ("Spell" .. tostring(id)) end,
})
M.set("FindBaseSpellByID", function(id) return BASE[id] or id end)

-- An existing install: the old recorder wrote its folds here.
_G.HindsightDB = { equiv = { [450215] = 585, [391403] = 15407 } }
_G.HindsightCharDB = {}

local NS = {}
for _, file in ipairs({ "SpecData.lua", "Theme.lua", "MM_Core.lua",
        "MM_Verdicts.lua", "MM_Analysis.lua", "MM_Session.lua",
        "Core.lua", "Encode.lua", "Rotation.lua" }) do
    local f = assert(loadfile("Hindsight/" .. file))
    local ok, err = pcall(f, "Hindsight", NS)
    if not ok then error(("could not load %s: %s"):format(file, tostring(err))) end
end
local function fire(ev, ...)
    for _, fr in ipairs(frames) do
        local h = fr.scripts.OnEvent
        if h then h(fr, ev, ...) end
    end
end

print("migration: auto-learned folds are cleared once")
fire("ADDON_LOADED", "Hindsight")
check("the old folds are gone",
    next(HindsightDB.equiv or {}) == nil, HindsightDB.equiv and next(HindsightDB.equiv))
HindsightDB.equiv = HindsightDB.equiv or {}
HindsightDB.equiv[7] = 8                       -- the player's own choice
fire("ADDON_LOADED", "Hindsight")
check("a fold the player makes afterwards survives the next load",
    HindsightDB.equiv[7] == 8)
if NS.CanonReset then NS.CanonReset() end

print("identity: nothing folds unless the player says so")
check("Void Blast stays Void Blast", NS.Canon(450215) == 450215, NS.Canon(450215))
check("Mind Flay: Insanity stays itself", NS.Canon(391403) == 391403, NS.Canon(391403))
check("Glacial Spike stays itself", NS.Canon(199786) == 199786, NS.Canon(199786))
check("Void Blast (450983) stays itself", NS.Canon(450983) == 450983, NS.Canon(450983))
check("the player's /hind equiv still folds", NS.Canon(7) == 8, NS.Canon(7))
check("no built-in same_action remains",
    next(NS.AbilityRelations.sameAction) == nil,
    next(NS.AbilityRelations.sameAction))
check("the saved pull cannot seed folds any more",
    (NS.SeedEquivFromPull and NS.SeedEquivFromPull() or 0) == 0)

print("recorder: raw ids, the same casts counted as before")
fire("ENCOUNTER_START", 3492, "Ula'tek", 14, 20)
check("a pull started", NS.pull ~= nil)
local function cast(id) now = now + 1.5; fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id) end
cast(585); cast(450215); cast(391403); cast(199786); cast(47666)
local c = NS.pull and NS.pull.counts or {}
check("Smite counted", c[585] == 1, c[585])
check("Void Blast counted under its own id", c[450215] == 1, c[450215])
check("and not under Smite", c[585] == 1, c[585])
check("Mind Flay: Insanity counted under its own id", c[391403] == 1, c[391403])
check("Glacial Spike counted (the hand-kept list says it is Frostbolt's button)",
    c[199786] == 1, c[199786])
check("a Penance bolt is still not counted", c[47666] == nil, c[47666])
check("nothing written to the player's equiv table",
    HindsightDB.equiv[450215] == nil and HindsightDB.equiv[391403] == nil)
check("the pull is marked with the distinct-id rule", NS.pull and NS.pull.identity == 2,
    NS.pull and NS.pull.identity)

print("a button learned in combat is remembered out of combat")
-- The client answers GetBaseSpell(450215) = 585 only while the override
-- is up. The reference is checked out of combat, so the recorder keeps
-- what it saw - in its own table, for castability only.
check("the recorder learned Void Blast is pressed on Smite",
    HindsightDB.pressedVia and HindsightDB.pressedVia[450215] == 585,
    HindsightDB.pressedVia and HindsightDB.pressedVia[450215])
check("and learned nothing for an id that is its own button",
    HindsightDB.pressedVia[585] == nil)
check("and nothing for a bolt the client maps to nothing",
    HindsightDB.pressedVia[47666] == nil)
BASE[450215] = nil                             -- the override drops
check("the client no longer links them", C_Spell.GetBaseSpell(450215) == 450215)
check("Void Blast is still recognised as a press", NS.Pressable(450215) == true)
check("and still is not folded", NS.Canon(450215) == 450215, NS.Canon(450215))

print("RotationDiff")
local prof = { spec = "Shadow", samples = 20, castSamples = 20, role = "dps",
    cpm = { ["1001"] = 0.8, ["1002"] = 1.9, ["360995"] = 0.5,
            ["361195"] = 0.5, ["1265991"] = 12.0, ["355913"] = 10.0,
            ["199786"] = 3.5, ["1297761"] = 0.5, ["106951"] = 0.5,
            ["197835"] = 2.0, ["212743"] = 2.0, ["31935"] = 1.0, ["31936"] = 1.0,
            ["777001"] = 1.0, ["777002"] = 1.0 },
    castLinks = { echo = { ["361195"] = 360995, ["1297761"] = 106951 },
                  triggered = { 1265991 },
                  pair = { { 197835, 212743 }, { 31935, 31936 }, { 777001, 777002 } } } }
NS.HeroProfile = function() return prof, "Priest:Shadow",
    { mode = "hero", name = "t", samples = 20 } end
NS.MyProfile = function() return prof, "Priest:Shadow" end
local function pullWith(extra)
    local lp = { role = "DAMAGER", spec = "Shadow", specKey = "Priest:Shadow",
        counts = { [1001] = 5, [360995] = 2, [361195] = 2, [355913] = 40,
                   [1297761] = 2, [106951] = 2, [197835] = 8, [31935] = 4, [31936] = 4 },
        seq = { 355913, 1001 }, events = 49, start = 0, stop = 240,
        duration = 240, identity = 2 }
    for k, v in pairs(extra or {}) do lp[k] = v end
    return lp
end
HindsightCharDB.lastPull = pullWith()
NS.SpecKeyOverride = "Priest:Shadow"
if NS.InvalidateDiff then NS.InvalidateDiff("test") end
local out = NS.RotationDiff() or {}
local rowsById, nameCount = {}, {}
for _, list in ipairs({ out.rates or {}, out.ratesAll or {} }) do
    for _, r in ipairs(list) do
        rowsById[r.id] = r
        if r.name then nameCount[r.name] = (nameCount[r.name] or 0) + 1 end
    end
end
check("both Blizzard ids keep their own row",
    rowsById[1001] ~= nil and rowsById[1002] ~= nil)
check("the 1001 row compares against 1001's own rate",
    rowsById[1001] and math.abs(rowsById[1001].theirs - 0.8) < 0.01,
    rowsById[1001] and rowsById[1001].theirs)
check("an echo id is not a row of its own", rowsById[361195] == nil)
check("a triggered id is not a row of its own", rowsById[1265991] == nil)
local nd = {}
for _, e in ipairs(out.notDecisions or {}) do nd[e.id] = e end
check("the echo is listed as recorded with its press", nd[361195] ~= nil
    and nd[361195].with == 360995)
check("the triggered id is listed", nd[1265991] ~= nil)
check("a macro'd trinket firing with Berserk keeps its own row (rule 4)",
    rowsById[1297761] ~= nil and nd[1297761] == nil)
check("an either-order pair keeps the id this client can press",
    rowsById[197835] ~= nil, rowsById[197835] and "row" or "none")
check("and lists the other as recorded with it",
    rowsById[212743] == nil and nd[212743] ~= nil and nd[212743].with == 197835)
check("a pair the client can press both of makes no claim",
    nd[31935] == nil and nd[31936] == nil)
check("a pair with different names makes no claim", nd[777001] == nil and nd[777002] == nil)
check("Glacial Spike is compared, not called unavailable",
    rowsById[199786] ~= nil, rowsById[199786] and "row" or "none")

print("a pull recorded under folding is not compared cast-for-cast")
HindsightCharDB.lastPull = pullWith({ identity = false, ownVariant = { [585] = 450215 } })
if NS.InvalidateDiff then NS.InvalidateDiff("test") end
-- Uses the tab's existing "cannot compare this pull" channel: nil plus
-- a "Head@detail" message, the same one "recorded on another spec" uses.
local old, why = NS.RotationDiff()
check("not compared", old == nil, old and "a diff")
check("and says it was recorded before the update",
    type(why) == "string" and why:find("before the latest update") ~= nil, why)
HindsightCharDB.lastPull = pullWith({ identity = false, ownVariant = { [585] = 585 } })
if NS.InvalidateDiff then NS.InvalidateDiff("test") end
local clean = NS.RotationDiff() or {}
check("an older pull with no fold in it is still compared",
    #(clean.rates or clean.ratesAll or {}) > 0)

print(fails == 0 and "harness_distinctids: all passed"
    or ("harness_distinctids: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
