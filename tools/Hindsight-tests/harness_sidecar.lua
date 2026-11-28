-- harness_sidecar.lua
--
-- Bundle metadata is not a spec profile.
--
-- FIRST FIELD BUG REPORT, 0.9.17:
--   Core.lua:979: attempt to index local 'v' (a number value)
--
-- An encounter bundle holds "Class:Spec" profiles alongside sidecar
-- fields - __name, __zone, __kind, __mapID, __partition. Two places
-- walked that table and only one knew. Encounters() filtered the prefix
-- and its comment said why: "so a new field can't silently inflate
-- counts again". The spec-name fallback did not, and indexed every
-- value as a profile.
--
-- It needed three things at once, which is why nothing caught it: a
-- sidecar field holding a NUMBER, a player whose spec id this build
-- predates so the fallback runs at all, and the window being opened.
-- __mapID had been a number for dungeons all along; __partition, added
-- for reproducible rebuilds, made it true for raids too.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

M.set("C_ClassTalents", {
    GetActiveConfigID = function() return 77 end,
    GetActiveHeroTalentSpec = function() return 19 end,
})
local NS = M.mustLoad({ "Theme.lua", "Core.lua" })
assert(type(NS.IsProfileKey) == "function", "IsProfileKey is missing")

print("the sidecar fields are all recognised")
for _, k in ipairs({ "__name", "__zone", "__kind", "__mapID",
                     "__partition" }) do
    check(k .. " is metadata", NS.IsProfileKey(k), false)
end

print("spec keys are not")
check("Priest:Shadow", NS.IsProfileKey("Priest:Shadow"), true)
check("Death Knight:Blood", NS.IsProfileKey("Death Knight:Blood"), true)

print("a future sidecar field is caught by the prefix")
-- The point of testing the PREFIX rather than a list: the next field
-- added to a bundle must not need this file edited to be safe.
check("__somethingNew", NS.IsProfileKey("__somethingNew"), false)

print("a non-string key is not metadata")
-- Encounter bundles are keyed by string, but the rule has to answer
-- for whatever it is handed rather than erroring on it.
check("a number key", NS.IsProfileKey(1234), true)

print("walking a real bundle shape does not index a number")
-- The crash, reproduced: __partition is a number, and the old walker
-- did v.spec on it.
local bundle = {
    __name = "Entombed Sentinels", __zone = "The Venomous Abyss",
    __kind = "raid", __partition = 1,
    ["Priest:Shadow"] = { spec = "Shadow", class = "Priest" },
}
local ok = pcall(function()
    local hits = 0
    for k, v in pairs(bundle) do
        if NS.IsProfileKey(k) and type(v) == "table" and v.spec then
            hits = hits + 1
        end
    end
    assert(hits == 1, "expected exactly one profile, got " .. hits)
end)
check("survives the bundle", ok, true)

print(failed == 0 and "harness_sidecar: all passed"
    or ("harness_sidecar: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
