-- harness_glyphs.lua
--
-- The game font renders Latin-1 and does not render the Geometric
-- Shapes block.
--
-- Observed on a live client: U+25BE beside the encounter name, U+25B2
-- before "8 pulls without dying", and U+2192 between the two numbers in
-- What Changed all came out as empty boxes. Each one reads as a
-- rendering fault rather than as the thing it was meant to say - the
-- arrow especially, since "0 [] 3" looks broken where "0 >> 3" does
-- not.
--
-- U+00B7 is used 48 times across the file and renders correctly, which
-- is the evidence that Latin-1 is safe and the higher blocks are not.
--
-- This is a source check rather than a render test: no headless harness
-- can ask the game what a font supports, but it can hold the line that
-- only characters already proven on a live client get used.

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-14s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

-- Every codepoint above 127 that is allowed to appear in a UI string.
-- Adding one here should mean it has been seen rendering on a client.
local ALLOWED = { [0xB7] = "middle dot", [0xB1] = "plus-minus",
                  [0xAB] = "left guillemet", [0xBB] = "right guillemet" }

local function scan(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local src = f:read("*a")
    f:close()
    -- Minimal UTF-8 decode: enough to recover codepoints from the
    -- two- and three-byte sequences a source file realistically holds.
    local bad, line = {}, 1
    local i = 1
    while i <= #src do
        local b = src:byte(i)
        if b == 10 then line = line + 1 end
        local cp, len
        if b < 0x80 then cp, len = b, 1
        elseif b >= 0xC0 and b < 0xE0 then
            cp = (b - 0xC0) * 0x40 + ((src:byte(i + 1) or 0) - 0x80)
            len = 2
        elseif b >= 0xE0 and b < 0xF0 then
            cp = (b - 0xE0) * 0x1000
                + (((src:byte(i + 1) or 0) - 0x80) * 0x40)
                + ((src:byte(i + 2) or 0) - 0x80)
            len = 3
        else cp, len = b, 1 end
        if cp > 127 and not ALLOWED[cp] then
            bad[#bad + 1] = string.format("U+%04X at line %d", cp, line)
        end
        i = i + len
    end
    return bad
end

for _, f in ipairs({ "Hindsight/UI.lua", "Hindsight/Theme.lua",
                     "Hindsight/Core.lua", "Hindsight/Rotation.lua" }) do
    local bad = scan(f)
    if bad == nil then
        print(string.format("  --   %-44s not present", f))
    else
        check(f, #bad, 0)
        for _, b in ipairs(bad) do print("        " .. b) end
    end
end

print("percentage labels appear only on contested nodes")
-- A live tree showed 96, 96, 92, 96, 96 down one column. One player in
-- twenty-five skipping something is not a disagreement, and five
-- near-identical numbers cost as much attention as five different ones
-- while carrying none. Suppressing only 100% was not enough.
--
-- Source-checked because the rule is a threshold, not a drawing: the
-- render harness proves labels appear, and this proves WHICH.
do
    local raw = io.open("Hindsight/UI.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")
    -- UPDATED 2026-10-01: the threshold is the Build tab's own consensus
    -- line (80%, CONSENSUS_PCT) with a floor at the "few take it" line -
    -- an 89% read as contested under the old 90% rule. Same intents; the
    -- behaviour is pinned in harness_tree (NodeLabelled).
    check("a contested threshold exists",
        code:find("CONSENSUS_PCT", 1, true) ~= nil, true)
    check("and it is not simply 'below unanimous'",
        code:find("pct < 100", 1, true), nil)
    -- Marked nodes must survive it: "all 25 took this and you did not"
    -- is a 100% and the strongest thing the panel can say.
    check("marked nodes keep their label",
        code:find("if marked then return true end", 1, true) ~= nil, true)
end

print("the evidence section folds, the answer section does not")
-- YOUR UNIQUE CHOICES rendered eight rows all reading "0 of 30" -
-- eight lines carrying one fact, below a finding that already said it.
-- The list is evidence for a conclusion the reader has been given.
--
-- REFERENCE CHOICES YOU MISSED must NOT fold: it names things most of
-- the field took and you did not. Hiding an answer to save space is a
-- different trade from hiding its supporting detail.
do
    local raw = io.open("Hindsight/UI_Build.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")

    -- UPDATED 1.10.3 (ruling 009, B4 and B6): the fold is the shared
    -- T.Fold (state per character in HindsightCharDB.folds, a Show/Hide
    -- button that says how to open it), and the missed talents are the
    -- lead card's rows. Same intent: the evidence folds, the answer
    -- does not, and the choice persists.
    -- UPDATED the Deep dive cleanup (owner, Dec 26): no lead card; the
    -- missing talents are section 1's rows, the first SHOWN of them
    -- unfolded and the rest in "More you're missing"; folds are UI.DD's,
    -- which is T.Fold. Same intent: the answer does not fold, the
    -- evidence does, and the choice persists.
    -- REWRITTEN (owner, Dec 27; DDTalents2.html): section 1 is two columns,
    -- TAKE THESE and POINTS TO FREE UP, side by side on the first screen;
    -- neither folds ("You take these, and none of the 25 do" and "More
    -- you're missing" are gone), and a column longer than the other points
    -- to the tree. Same intent: the answer does not fold.
    check("points to free up are a column, not a fold",
        code:find('"POINTS TO FREE UP"', 1, true) ~= nil and not code:find('DD.Fold(y, "build.unique"', 1, true), true)
    check("the missing talents don't fold either: the rest are \"in the tree below\"",
        code:find('"+%d more, in the tree below"', 1, true) ~= nil
        and not code:find('DD.Fold(y, "dd.build.missingMore"', 1, true)
        and not code:find('DD.Fold%(y, "dd.build.missing"%s*,'), true)
    local ui = io.open("Hindsight/UI.lua"):read("*a")
    check("the state is persisted",
        ui:find("local f, open, h = T.Fold(content, { x = 0, y = y, w = CONTENT_W, key = key,", 1, true) ~= nil, true)
    -- REWRITTEN (owner, Dec 27): the fold 1.10.2's saved choice opened
    -- is gone, so the choice is no longer read
    check("1.10.2's saved choice is no longer read", not code:find("buildFolds.unique", 1, true), true)
    local th = io.open("Hindsight/Theme.lua"):read("*a")
    check("a folded header says how to open it",
        th:find('fold.button:SetLabel(open and "Hide" or "Show")', 1, true) ~= nil, true)
end

print(failed == 0 and "harness_glyphs: all passed"
    or ("harness_glyphs: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
