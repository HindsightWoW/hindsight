-- Spec keys must not be built from localized strings.
--
-- The key was `UnitClass("player")` (localized) .. ":" ..
-- `GetSpecializationInfo(idx)`'s second return (also localized), looked
-- up against SpecData keys that are English. On a deDE client that is
-- "Priester:Disziplin" against "Priest:Discipline": no match, no
-- reference, an empty panel, and no error to explain it. Every
-- non-English client was in that state, and nothing in the addon said
-- so - the self test reported "spec resolves" because the key was a
-- perfectly well-formed string.
--
-- This harness drives the resolver under a translated client and pins
-- the property that matters: the key depends on the numeric spec id
-- ONLY, and is byte-identical whatever language the client speaks.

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

-- Point the client at a spec, in a given language.
local function client(specID, className, specName, token)
    M.set("GetSpecialization", function() return 1 end)
    M.set("GetSpecializationInfo", function() return specID, specName end)
    M.set("UnitClass", function() return className, token end)
end

client(256, "Priest", "Discipline", "PRIEST")
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
assert(type(NS.ResolveSpecKey) == "function", "ResolveSpecKey is missing")

-- ---- the shipped defect, pinned -----------------------------------
-- Same character, four clients. The key must not move.
local LOCALES = {
    { "enUS", "Priest",   "Discipline" },
    { "deDE", "Priester", "Disziplin" },
    { "frFR", "Prêtre",   "Discipline" },
    { "ruRU", "Жрец",     "Послушание" },
    { "koKR", "사제",      "수양" },
}
local first
for _, L in ipairs(LOCALES) do
    client(256, L[2], L[3], "PRIEST")
    local key, id, unknown = NS.ResolveSpecKey()
    first = first or key
    check(L[1] .. " resolves to the English key", key == "Priest:Discipline", key)
    check(L[1] .. " is not flagged unknown", unknown == false)
    check(L[1] .. " reports the numeric id", id == 256, id)
end
check("every locale produced the same key", first == "Priest:Discipline", first)

-- ---- the whole table has to match SpecData ------------------------
-- A typo here is a spec that silently gets no reference, which is the
-- exact failure this change exists to remove. The key list is the one
-- the generator emits.
local EMITTED = {
    ["Death Knight:Blood"] = true, ["Death Knight:Frost"] = true,
    ["Death Knight:Unholy"] = true, ["Demon Hunter:Devourer"] = true,
    ["Demon Hunter:Havoc"] = true, ["Demon Hunter:Vengeance"] = true,
    ["Druid:Balance"] = true, ["Druid:Feral"] = true,
    ["Druid:Guardian"] = true, ["Druid:Restoration"] = true,
    ["Evoker:Augmentation"] = true, ["Evoker:Devastation"] = true,
    ["Evoker:Preservation"] = true, ["Hunter:Beast Mastery"] = true,
    ["Hunter:Marksmanship"] = true, ["Hunter:Survival"] = true,
    ["Mage:Arcane"] = true, ["Mage:Fire"] = true, ["Mage:Frost"] = true,
    ["Monk:Brewmaster"] = true, ["Monk:Mistweaver"] = true,
    ["Monk:Windwalker"] = true, ["Paladin:Holy"] = true,
    ["Paladin:Protection"] = true, ["Paladin:Retribution"] = true,
    ["Priest:Discipline"] = true, ["Priest:Holy"] = true,
    ["Priest:Shadow"] = true, ["Rogue:Assassination"] = true,
    ["Rogue:Outlaw"] = true, ["Rogue:Subtlety"] = true,
    ["Shaman:Elemental"] = true, ["Shaman:Enhancement"] = true,
    ["Shaman:Restoration"] = true, ["Warlock:Affliction"] = true,
    ["Warlock:Demonology"] = true, ["Warlock:Destruction"] = true,
    ["Warrior:Arms"] = true, ["Warrior:Fury"] = true,
    ["Warrior:Protection"] = true,
}
local bad, mapped = {}, 0
for id, key in pairs(NS.SPEC_KEY_BY_ID or {}) do
    mapped = mapped + 1
    if not EMITTED[key] then bad[#bad + 1] = id .. "=" .. key end
end
check("every mapped key exists in SpecData", #bad == 0, table.concat(bad, ", "))
-- 40 emitted, one of which (Devourer) has no published id yet.
check("the table covers all but the unmapped spec", mapped >= 39, mapped)

-- ---- an unknown id announces itself -------------------------------
-- A spec added after this build must not resolve silently to nothing.
client(9999, "Demon Hunter", "Devourer", "DEMONHUNTER")
local key, id, unknown = NS.ResolveSpecKey()
check("unknown id is flagged", unknown == true)
check("unknown id still resolves its class from the token",
    key == "Demon Hunter:Devourer", key)
check("unknown id is reported", id == 9999, id)

-- On a translated client an unknown id cannot resolve the spec name,
-- but the CLASS must still come from the token, never the localized
-- name - otherwise the fallback invents a key like "Jäger:Überleben".
client(9999, "Dämonenjäger", "Verschlinger", "DEMONHUNTER")
local dkey = NS.ResolveSpecKey()
check("unknown id uses the class token, not the localized class name",
    tostring(dkey):find("Demon Hunter:", 1, true) == 1, dkey)

-- ---- no silent nil ------------------------------------------------
M.set("GetSpecialization", function() return nil end)
M.set("GetSpecializationInfo", function() return nil end)
check("CurrentSpecKey always returns a string",
    type(NS.CurrentSpecKey()) == "string", type(NS.CurrentSpecKey()))

if fails > 0 then
    print(("harness_speckey: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_speckey: all passed")
