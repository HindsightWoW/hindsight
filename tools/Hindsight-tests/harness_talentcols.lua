-- harness_talentcols.lua
--
-- TALENTS, SECTION 1: "IS YOUR BUILD RIGHT?" (owner, Dec 27;
-- look/screens/deepdive/DDTalents2.html). Two columns side by side:
--   TAKE THESE        the talents at least 8 in 10 top players take that
--                     you don't (the ones Quick Wins lists)
--   POINTS TO FREE UP the talents you take that none or almost none of
--                     them do (1 in 10 at most), fewest first
-- each row with its tree (class, spec or hero) and "n of 25". The answer:
-- "N talents most top players take that you don't. A swap stays inside one
-- tree: free a point on the right, spend it on the left." A column longer
-- than the other stops at its length (4 rows at least, 6 at most) with
-- "+N more, in the tree below". The old fold "You take these, and none of
-- the 25 do" is gone (it is the right column).
-- A count of 0 draws no bar, not even its empty track, and keeps its
-- "0 of 25" (owner, Dec 27 evening).
-- Checked on a made-up healer, damage dealer and tank, each with its own
-- class, spec and hero tree, talents in all three.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end
local function has(txt, s) return txt:find(s, 1, true) ~= nil end

-- a made-up character: its trees' names, and each talent's tree (class x
-- 0..1000, spec x 5000..6000, hero nodes by subTree), its count of 25,
-- and whether you take it
local function node(id, name, x, hero)
    return { id = id, x = x, y = 0, active = false, isHero = hero or false, isTalent = true, icon = 134400,
        name = name, spellID = id, passive = false, edges = {} }
end
local function scene(def)
    local nodes, byName, missing, extra, split = {}, {}, {}, {}, {}
    for i, t in ipairs(def.talents) do
        local x = (t.tree == "class") and (i * 50) or ((t.tree == "spec") and (5000 + i * 50) or (2500 + i * 50))
        local n = node(9000 + i, t.name, x, t.tree == "hero")
        nodes[#nodes + 1] = n
        byName[t.name] = { { tree = 1, node = n } }
        local e = { name = t.name, count = t.count, icon = 134400, spellID = 9000 + i }
        if t.mine then
            if t.count < 25 / 2 then extra[#extra + 1] = e end
        elseif t.count / 25 >= 0.8 then missing[#missing + 1] = e
        else split[#split + 1] = e end
    end
    -- as NS.BuildDiff orders them: by count, then name
    local function by(a, b) if a.count ~= b.count then return a.count > b.count end return a.name < b.name end
    table.sort(missing, by)
    table.sort(extra, by)
    return {
        diff = { samples = 25, missing = missing, extra = extra, split = split, rate = {} },
        map = { trees = { { nodes = nodes, minX = 0, maxX = 6000, minY = 0, maxY = 600 } }, byName = byName },
        titles = def.titles,
    }
end
local SCENES = {
    { role = "healer", titles = { "Evoker", "Flameshaper", "Preservation" }, talents = {
        { name = "Rescue", tree = "class", count = 25 }, { name = "Draconic Instincts", tree = "hero", count = 23 },
        { name = "Blast Furnace", tree = "class", count = 21 }, { name = "Unravel", tree = "class", count = 21 },
        { name = "Spiritbloom", tree = "spec", count = 20 }, { name = "Echo", tree = "spec", count = 18 },
        { name = "Extended Flight", tree = "class", count = 0, mine = true },
        { name = "Foci of Life", tree = "spec", count = 0, mine = true },
        { name = "Leaping Flames", tree = "class", count = 2, mine = true },
        { name = "Dream Flight", tree = "spec", count = 3, mine = true },        -- 3 of 25: more than 1 in 10
        { name = "Lifebind", tree = "spec", count = 11, mine = true },          -- fewer than half, not a point to free
        { name = "Time Lord", tree = "spec", count = 15 },                      -- a split, not listed
    -- 5 to take beside 3 to free: 4 lines at least, so 3 and "+2 more"
    }, take = { "Rescue", "Draconic Instincts", "Blast Furnace" }, takeMore = 2,
       free = { "Extended Flight", "Foci of Life", "Leaping Flames" } },
    { role = "dps", titles = { "Hunter", "Pack Leader", "Survival" }, talents = {
        { name = "Pathfinding", tree = "class", count = 25 }, { name = "Sic 'Em", tree = "spec", count = 24 },
        { name = "Twin Fangs", tree = "hero", count = 22 },
        { name = "Tar Trap", tree = "class", count = 0, mine = true }, { name = "Bombardier", tree = "spec", count = 1, mine = true },
        { name = "Ranger", tree = "spec", count = 2, mine = true }, { name = "Lunge", tree = "spec", count = 0, mine = true },
        { name = "Born To Kill", tree = "spec", count = 0, mine = true }, { name = "Tip of the Spear", tree = "spec", count = 1, mine = true },
        { name = "Flanker's Advantage", tree = "spec", count = 0, mine = true },
    }, take = { "Pathfinding", "Sic 'Em", "Twin Fangs" },
       -- 7 to free beside 3 to take: 4 rows at least, so 3 and "+4 more"
       free = { "Born To Kill", "Flanker's Advantage", "Lunge" }, freeMore = 4 },   -- 0 of 25 first, by name
    { role = "tank", titles = { "Monk", "Shado-Pan", "Brewmaster" }, talents = {
        { name = "Celestial Flames", tree = "spec", count = 25 }, { name = "Against All Odds", tree = "hero", count = 25 },
        { name = "Fast Feet", tree = "class", count = 24 }, { name = "Ferocity of Xuen", tree = "class", count = 23 },
        { name = "Chi Proficiency", tree = "class", count = 22 }, { name = "Strength of Spirit", tree = "class", count = 22 },
        { name = "Expeditious Fortification", tree = "class", count = 21 }, { name = "Bounce Back", tree = "class", count = 20 },
        { name = "Vigorous Expulsion", tree = "class", count = 20 },
        { name = "Summon White Tiger Statue", tree = "class", count = 0, mine = true },
    }, take = { "Against All Odds", "Celestial Flames", "Fast Feet" }, takeMore = 6,   -- 25 of 25 by name
       free = { "Summon White Tiger Statue" } },
}
local TREE = {}
for _, sc in ipairs(SCENES) do
    TREE[sc.role] = {}
    for _, t in ipairs(sc.talents) do
        TREE[sc.role][t.name] = sc.titles[(t.tree == "class") and 1 or ((t.tree == "hero") and 2 or 3)] .. " tree"
    end
end

local realBD, realTM, realCT = NS.BuildDiff, NS.TreeMap, NS.ColumnTitles
local allZeros = 0
for _, def in ipairs(SCENES) do
    print(def.role)
    demo(def.role)
    HindsightCharDB.view = "deep"
    local sc = scene(def)
    NS.BuildDiff = function() return sc.diff end
    NS.TreeMap = function() return sc.map end
    NS.ColumnTitles = sc.titles
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    local txt = P.draw("BUILD")
    local dd = UI.ddDrawn or {}
    local s1 = (dd.sections or {})[1] or {}
    check("section 1 asks \"Is your build right?\"", s1.question == "Is your build right?", s1.question)
    local nTake = #sc.diff.missing
    check("the answer, word for word", s1.answer == string.format("%d talents most top players take that you don't."
        .. " A swap stays inside one tree: free a point on the right, spend it on the left.", nTake), s1.answer)
    check("both column heads", has(txt, "\nTAKE THESE\n") and has(txt, "\nPOINTS TO FREE UP\n"))
    local names = {}
    for _, r in ipairs(dd.take or {}) do names[#names + 1] = r.name end
    check("TAKE THESE: " .. table.concat(def.take, ", "), table.concat(names, "|") == table.concat(def.take, "|"),
        table.concat(names, ", "))
    names = {}
    for _, r in ipairs(dd.free or {}) do names[#names + 1] = r.name end
    check("POINTS TO FREE UP: " .. table.concat(def.free, ", "), table.concat(names, "|") == table.concat(def.free, "|"),
        table.concat(names, ", "))
    local trees, counts = true, true
    for _, list in ipairs({ dd.take or {}, dd.free or {} }) do
        for _, r in ipairs(list) do
            if r.tree ~= TREE[def.role][r.name] then trees = false end
            local want
            for _, t in ipairs(def.talents) do if t.name == r.name then want = t.count end end
            if r.count ~= want or r.of ~= 25 or not has(txt, "\n" .. r.name .. "\n" .. r.tree .. "\n" .. want .. " of 25\n") then
                counts = false
            end
        end
    end
    check("each row's tree (class, spec or hero)", trees)
    check("each row: its name, its tree, \"n of 25\"", counts)
    check("never a split talent or one more than 1 in 10 take on the right", not has(txt, "\nTime Lord\n")
        and not has(txt, "\nDream Flight\n") and not has(txt, "\nLifebind\n"))
    local tm, fm = def.takeMore or 0, def.freeMore or 0
    check(("the longer column: \"+N more, in the tree below\" (%d left, %d right)"):format(tm, fm),
        (dd.takeMore or 0) == tm and (dd.freeMore or 0) == fm
        and (tm == 0 or has(txt, "\n+" .. tm .. " more, in the tree below\n"))
        and (fm == 0 or has(txt, "\n+" .. fm .. " more, in the tree below\n")))
    local c = dd.columns
    check("side by side: the same top, the right one past the left", c and c.xR >= c.xL + c.w + 20
        and c.xR + c.w <= UI.CONTENT_W - UI.INSET + 0.5)
    -- the rows sit in their column
    local inCol, seen = true, 0
    for _, w in ipairs(S.widgets) do
        if w.hindsightTalentRow and w.__shown then
            local x = w.hindsightTalentRow.x
            local kind = w.hindsightTalentRow.kind
            local want = (kind == "take") and c.xL or c.xR
            seen = seen + 1
            if not x or math.abs(x - want) > 0.5 then inCol = false end
        end
    end
    check("each row in its own column", inCol and seen == #(dd.take or {}) + #(dd.free or {}), seen)
    local bars, zeros = true, 0
    for _, w in ipairs(S.widgets) do
        if w.hindsightTalentRow and w.__shown then
            local n = w.hindsightTalentRow.count
            local drawn = (w.track and w.track.__shown) or (w.fill and w.fill.__shown)
            if n == 0 then
                zeros = zeros + 1
                if drawn or P.plain(w.num and w.num.__text) ~= "0 of 25" then bars = false end
            elseif not (w.track and w.track.__shown) then
                bars = false
            end
        end
    end
    check("a count of 0: no bar, and \"0 of 25\"; any other count: its bar", bars, zeros)
    allZeros = allZeros + zeros
    check("no \"You take these\" fold", not has(txt, "You take these, and"))
    check("the right column's line", has(txt, "\nYou take them. " .. (fm > 0 and "Almost none" or
        (def.role == "tank" and "None" or "Almost none")) .. " of the 25 do.\n"))
end
NS.BuildDiff, NS.TreeMap, NS.ColumnTitles = realBD, realTM, realCT
check("rows with a count of 0 were drawn (fixture)", allZeros > 0, allZeros)
demo("off")
HindsightCharDB.view = "focus"
P.done("harness_talentcols")
