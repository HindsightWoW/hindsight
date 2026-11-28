-- harness_castfields.lua
--
-- RULING 6.4 (AE1, DE5): A HERO-TREE VIEW CARRIES ITS OWN TREE'S FIGURES.
--
-- NS.CastProfile builds the player's hero-tree view by copying
-- NS.CAST_FIELDS from the bucket. A field left off that list falls
-- through to the spec-wide profile, which mixes both trees: 1.10.1 showed
-- the gap row's range (gapDist) from the blend while every rate on the
-- tab was the player's own tree. The contract: every field a hero bucket
-- carries in the shipped reference is either in NS.CAST_FIELDS or on the
-- named build-only list NS.BUILD_ONLY_FIELDS. A new bucket field that is
-- on neither fails here, before it can reach a screen from the wrong tree.
-- Mutations that must fail: gapDist removed from CAST_FIELDS; a bucket
-- field on neither list.

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local realPrint = print
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
print = function() end
NS.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

local CF, BO = NS.CAST_FIELDS, NS.BUILD_ONLY_FIELDS
check("NS.CAST_FIELDS exists", type(CF) == "table")
check("NS.BUILD_ONLY_FIELDS exists (the named build-only list)", type(BO) == "table")
CF, BO = CF or {}, BO or {}

realPrint("the contract, over every hero bucket in the shipped reference")
local seen, buckets = {}, 0
for _, e in pairs(NS.Reference.__byEncounter or {}) do
    for _, prof in pairs(e) do
        if type(prof) == "table" and type(prof.heroes) == "table" then
            for _, b in pairs(prof.heroes) do
                if type(b) == "table" then
                    buckets = buckets + 1
                    for k in pairs(b) do seen[k] = true end
                end
            end
        end
    end
end
check("the reference has hero buckets to read", buckets > 100, buckets)
local orphan, both = {}, {}
for k in pairs(seen) do
    if not CF[k] and not BO[k] then orphan[#orphan + 1] = k end
    if CF[k] and BO[k] then both[#both + 1] = k end
end
table.sort(orphan); table.sort(both)
check("every bucket field is a cast field or named build-only", #orphan == 0, table.concat(orphan, ","))
check("no field is on both lists", #both == 0, table.concat(both, ","))
check("gapDist is a cast field (AE1)", CF.gapDist == true)
check("tank is a cast field (a hero tree's own mitigation figures)", CF.tank == true)

realPrint("NS.CastProfile, on a split profile")
do
    local bucket = { cpm = { ["1"] = 5 }, cpmDist = {}, castSamples = 6,
                     gapDist = { 0.79, 1.1, 2.28, 6 }, tank = { dtps = 2 }, nodes = { "b" } }
    local prof = { cpm = { ["1"] = 4 }, castSamples = 20, gapDist = { 1.03, 2.59, 4.19, 20 },
                   tank = { dtps = 1 }, nodes = { "p" }, heroes = { [1] = bucket } }
    local realHP = NS.HeroProfile
    NS.HeroProfile = function() return prof, "Mage:Frost", { mode = "hero", bucket = bucket, name = "tree 1" }, bucket end
    local view = NS.CastProfile()
    check("the view's gap range is the bucket's, not the blend's", view and view.gapDist == bucket.gapDist,
        view and view.gapDist and view.gapDist[4])
    check("the view's tank figures are the bucket's", view and view.tank == bucket.tank)
    check("the view's rates are the bucket's (unchanged)", view and view.cpm == bucket.cpm)
    check("build fields stay the profile's (BUILD reads the profile)", view and view.nodes == prof.nodes)
    local noRange = { cpm = { ["1"] = 5 }, castSamples = 4 }
    NS.HeroProfile = function() return prof, "Mage:Frost", { mode = "hero", bucket = noRange, name = "tree 1" }, noRange end
    view = NS.CastProfile()
    check("a bucket without a range reads nil, never the blend's", view and view.gapDist == nil)
    NS.HeroProfile = realHP
end

print = realPrint
print(failed == 0 and "harness_castfields: PASS" or ("harness_castfields: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
