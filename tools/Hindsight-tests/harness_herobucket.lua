-- harness_herobucket.lua
--
-- Which hero tree does a reference bucket play?
--
-- This harness used to define its own local `Select` and test that.
-- It passed, every time, while the thing it modelled was unreachable:
-- Core.lua answered the same question in TWO places - a node-based
-- inference and a read of the generator's declared `subTree` key -
-- each commented as the one tried first. The inference ran first and
-- returned, so the declared key was dead code from the day it shipped.
-- The rebuild filled that key in for 234 of 337 buckets and a live
-- client still reported "bucket's build uses 14 of your hero nodes".
--
-- A harness that reimplements the code under test cannot catch that.
-- It is the same two-sources-of-truth failure as the bug it missed,
-- one level up. So this now loads Core.lua and calls the real
-- NS.BucketSubTree.
--
-- Ids are shared ground: the client reports Archon as 19 and the game
-- data the generator read says 19 too. No translation, no names.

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
assert(type(NS.BucketSubTree) == "function", "BucketSubTree is missing")

-- Entry ids 900-903 are Archon (19), 910-913 are Voidweaver (18).
NS.HeroEntryToSubTree = function()
    return { [900] = 19, [901] = 19, [902] = 19, [903] = 19,
             [910] = 18, [911] = 18, [912] = 18, [913] = 18 }
end

local function build(...)
    local t = {}
    for _, e in ipairs({ ... }) do t[#t + 1] = { e = e } end
    return t
end

print("a declared subTree is read")
-- The whole point of the key. A bucket that states its tree must not
-- need its nodes inspected at all.
local sub, n, src = NS.BucketSubTree({ subTree = 19 })
check("id returned", sub, 19)
check("source is the declaration", src, "declared")
check("weight is at least one", n and n >= 1, true)

print("declared beats derived when they disagree")
-- The declared id comes from the game's trait data by way of the
-- generator. The derived one is a majority vote over whatever entry
-- ids landed in a top build. When they conflict the declaration is the
-- fact and the vote is an inference - and the vote used to win.
sub, n, src = NS.BucketSubTree({ subTree = 18, topBuild = build(900, 901, 902) })
check("declaration wins", sub, 18)
check("not the three Archon nodes", src, "declared")

print("no declaration falls back to the nodes")
-- Data built before the generator emitted the key, and any bucket
-- whose split came from clustering rather than client data, must
-- behave exactly as before.
sub, n, src = NS.BucketSubTree({ topBuild = build(910, 911, 912) })
check("inferred", sub, 18)
check("source says so", src, "nodes")
check("node count reported", n, 3)

print("weak node evidence is still not an identification")
-- One stray match, or a tie, was never enough and still is not.
check("one node", NS.BucketSubTree({ topBuild = build(900) }), nil)
check("a tie", NS.BucketSubTree({ topBuild = build(900, 901, 910, 911) }), nil)
check("no build at all", NS.BucketSubTree({}), nil)
check("not a table", NS.BucketSubTree("nonsense"), nil)

print("a declaration stands without a build to read")
-- A bucket can declare its tree and carry no topBuild. The old code
-- returned early on exactly that shape, before it ever looked.
check("still answered", (NS.BucketSubTree({ subTree = 19 })), 19)

print("a declaration stands when the client cannot be asked")
-- The node path needs an active config to mean anything. The declared
-- id never did, so losing the client must not lose the answer.
M.set("C_ClassTalents", { GetActiveConfigID = function() return nil end })
check("declared survives", (NS.BucketSubTree({ subTree = 19 })), 19)
check("inference does not", NS.BucketSubTree({ topBuild = build(910, 911, 912) }), nil)

print(failed == 0 and "harness_herobucket: all passed"
    or ("harness_herobucket: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
