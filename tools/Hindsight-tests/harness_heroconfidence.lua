-- harness_heroconfidence.lua
--
-- HOW a hero tree was established, not just that it was.
--
-- Four routes reach a hero-specific comparison and all four used to
-- collapse into mode = "hero", which downstream reads as permission to
-- score. They are not equally strong:
--
--   declared  the generator wrote down what the client reported
--   build     inferred from which talents the reference took
--   cast      inferred from which spells were NOT cast
--   unknown   no hero-specific claim is being made
--
-- The cast route is an argument from absence, and it is weakest exactly
-- where hero trees modify existing spells rather than adding new ones -
-- the case where nothing is missing to notice. The roadmap has carried
-- that risk since before it was written down; this makes it legible.
--
-- Its own file with a fresh namespace per case, because the last time
-- these checks were bolted onto an existing harness they passed
-- against a fixture that never reached the code.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local A, B = 100, 200      -- an ability from each tree

-- The same stub set harness_blend uses. A first version built its own
-- and died on a nil client call inside MyProfile - the point of these
-- checks is the confidence field, not rediscovering which parts of the
-- client HeroProfile touches on its way there.
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
local realHeroProfile = NS.HeroProfile

local function heroInfo(heroes, mineIds)
    local prof = { spec = "Shadow", cpm = { [A] = 5 }, opener = {},
                   samples = 25, castSamples = 20, heroes = heroes }
    NS.MyProfile = function() return prof, "Priest:Shadow" end
    NS.CurrentHeroTree = function() return 19, "Archon" end
    NS.HeroEntrySet = function()
        local t = {} for _, e in ipairs(mineIds or {}) do t[e] = true end
        return t
    end
    NS.AllHeroEntrySet = function()
        local t = {} for _, e in ipairs(mineIds or {}) do t[e] = true end
        return t
    end
    local _p, _k, info = realHeroProfile()
    return info or {}
end

print("a bucket whose subTree the generator declared")
-- The strongest route: not inferred at all.
local h = heroInfo({
    { subTree = 19, samples = 25, castSamples = 20, cpm = { [A] = 5 } },
    { subTree = 18, samples = 25, castSamples = 20, cpm = { [B] = 5 } },
}, { 500001 })
check("mode is hero", h.mode, "hero")
check("confidence is declared", h.confidence, "declared")

print("an unsegmented reference makes no hero claim")
-- Not a failure and not a pass: the encounter's data is not split.
local h2 = heroInfo(nil, { 500001 })
check("mode is unsegmented", h2.mode, "unsegmented")
check("confidence is unknown", h2.confidence, "unknown")

print("every route records a confidence")
-- THE POINT. A route that records nothing is indistinguishable from
-- the strongest one at the point of use, which is how four different
-- kinds of evidence became one word.
for _, c in ipairs({ h, h2 }) do
    check("confidence present", type(c.confidence), "string")
end

print("the vocabulary is closed")
-- Four values, no others. A fifth spelling appearing somewhere is a
-- consumer that will silently fall through every branch.
local allowed = { declared = true, build = true, cast = true,
                  unknown = true }
for _, c in ipairs({ h, h2 }) do
    check("'" .. tostring(c.confidence) .. "' is one of the four",
        allowed[c.confidence] == true, true)
end

print("the screen says how the tree was established, when it matters")
-- Four routes reach a hero-specific comparison and the state has
-- existed since it was added with nothing reading it. A tree inferred
-- from cast ABSENCE is materially weaker than one the client declared,
-- and weakest exactly where hero trees modify existing spells rather
-- than adding new ones - the case where nothing is missing to notice.
do
    -- UPDATED (B4 cleanup): the Reference panel is gone; how the tree was
    -- known moved to the header ("vs 25 Shado-Pan players · tree inferred
    -- from casts"), which lives in UI.lua. Same intent, both files read.
    local raw = io.open("Hindsight/UI_Overview.lua"):read("*a")
        .. "\n" .. io.open("Hindsight/UI.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")

    check("the panel reads the confidence",
        code:find("hi.confidence", 1, true) ~= nil, true)
    check("cast inference is named",
        code:find("inferred from casts", 1, true) ~= nil, true)
    check("build inference is named",
        code:find("inferred from talents", 1, true) ~= nil, true)
    -- DECLARED CARRIES NO QUALIFIER. A note on the strongest route is
    -- noise; its absence is the signal.
    check("declared is not annotated",
        code:find("declared by the client", 1, true), nil)
end

print(failed == 0 and "harness_heroconfidence: all passed"
    or ("harness_heroconfidence: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
