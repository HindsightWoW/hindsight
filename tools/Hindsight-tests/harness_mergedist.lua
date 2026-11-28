-- harness_mergedist.lua  (NEW - reproduces a live Preservation screen)
--
-- Two reference ids that fold into ONE row must be compared as one
-- population. Live: Reversion (0.92/min) and Merithra's Blessing
-- (4.09/min) folded on a Preservation client; the row showed the player's
-- combined 4.3 against Reversion's 0.9 median and band.
local M = dofile("wowstub.lua")
local failed = 0
local function check(label, ok, detail)
    if ok then print("  ok   " .. label .. "  " .. tostring(detail or ""))
    else failed = failed + 1; print("  FAIL " .. label .. "  " .. tostring(detail or "")) end
end
local A, B = 366155, 1256581
C_Spell = C_Spell or {}
C_Spell.GetSpellName = function(id) return (id == A or id == B) and "Merithra's Blessing" or ("spell " .. id) end
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

local DUR = 436
-- The live client renders Reversion under its override name, so the two
-- ids collide in the display-name merge pass.
local prof = {
    spec = "Preservation", samples = 25, castSamples = 20, role = "healer",
    cpm     = { [tostring(A)] = 0.92, [tostring(B)] = 4.085 },
    cpmDist = { [tostring(A)] = { 0.6, 0.81, 0.92, 1.24, 1.34, 0.205, 18 },
                [tostring(B)] = { 3.75, 3.87, 4.08, 4.26, 4.36, 0.21, 20 } },
}
NS.HeroProfile = function() return prof, "Evoker:Preservation",
    { mode = "hero", name = "Flameshaper", samples = 25 } end
NS.MyProfile = function() return prof, "Evoker:Preservation" end
local n = math.floor(4.3 * DUR / 60 + 0.5)
local seq = {}; for _ = 1, n do seq[#seq + 1] = B end
HindsightCharDB.lastPull = { role = "HEALER", spec = "Preservation",
    specKey = "Evoker:Preservation", counts = { [B] = n }, seq = seq,
    events = n, start = 0, stop = DUR, duration = DUR }
NS.SpecKeyOverride = "Evoker:Preservation"
NS.InvalidateDiff("test")
local out = NS.RotationDiff()
local row
for _, list in ipairs({ out and out.rates or {}, out and out.ratesAll or {} }) do
    for _, r in ipairs(list) do if (r.id == A or r.id == B) and (r.mine or 0) > 0 then row = row or r end end
end
check("merged row exists", row ~= nil)
if row then
    local desc = string.format("mine %.2f theirs %.2f band %s", row.mine or -1, row.theirs or -1, tostring(row.band))
    check("reference side is not a single member's median (0.92)", math.abs((row.theirs or 0) - 0.92) > 0.05, desc)
    check("player is not flagged 'above' a band that describes only one member", row.band ~= "above", desc)
end
for _, list in ipairs({ out and out.rates or {}, out and out.ratesAll or {} }) do for _, r in ipairs(list) do print("   row", r.id, NS.Canon(r.id), r.mine, r.theirs, r.band) end end
print(failed == 0 and "harness_mergedist: all passed" or ("harness_mergedist: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
