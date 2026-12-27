-- harness_tree.lua
--
-- THE TREE KEEPS BLIZZARD'S SHAPE, AND A HERO NODE IS COUNTED AMONG
-- THE PLAYERS WHO CAN TAKE IT (2026-09-30).
--
-- Side by side with the game's talent frame the Build tree looked wonky:
--   1. Nodes were placed by RANK: every distinct posX became the next
--      column. A node Blizzard puts half-way between two columns got a
--      whole column of its own, so the Monk class tree drew 8 columns and
--      12 rows where the game draws 7 and 10, and the lines bent.
--   2. Every hero node read "58%": taken by 25 Shado-Pan players out of
--      43 in the whole field. Among the 25 who can take it, it is 25 of
--      25 - unanimous, and unlabelled like every other unanimous node.

dofile("sweepstub.lua")
-- Release 1, task 9: this harness pins the 1.10.4 Execution or Build tab,
-- which Deep dive draws unchanged; Quick Wins in Focus is harness_quickwins'.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local NS = SWEEP.NS
local UI = NS.UI
-- UPDATED (owner, Dec 27; DDTalents2.html): the whole tree is a fold,
-- closed by default; opened here to check what it draws (open, as before)
HindsightCharDB.folds = HindsightCharDB.folds or {}
HindsightCharDB.folds["dd.build.tree"] = true
local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        fails = fails + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

print("positions keep their proportions")
check("SplitClusters is reachable", type(UI.SplitClusters) == "function")
if type(UI.SplitClusters) == "function" then
    -- One class tree: full columns 600 apart, one node half-way (900).
    local nodes = {}
    for _, x in ipairs({ 0, 600, 1200, 1800 }) do
        -- six rows, like a real tree: full steps outnumber the half-step
        for _, yv in ipairs({ 0, 600, 1200, 1800, 2400, 3000 }) do
            nodes[#nodes + 1] = { x = x, y = yv, isHero = false }
        end
    end
    nodes[#nodes + 1] = { x = 900, y = 900, isHero = false }
    -- A spec tree far to the right, as in the game: SplitClusters cuts
    -- class from spec at the widest horizontal gap.
    for _, x in ipairs({ 9000, 9600 }) do
        for _, yv in ipairs({ 0, 600 }) do
            nodes[#nodes + 1] = { x = x, y = yv, isHero = false }
        end
    end
    local clusters = UI.SplitClusters({ nodes = nodes })
    local g = clusters[1]
    check("a half-way node sits half-way (1.5 columns in)",
        g and math.abs((g.colOf[900] or -1) - 1.5) < 1e-6, g and g.colOf[900])
    check("and its row half-way too (1.5 rows down)",
        g and math.abs((g.rowOf[900] or -1) - 1.5) < 1e-6, g and g.rowOf[900])
    check("the tree keeps its four columns, not five",
        g and math.abs(g.cols - 4) < 1e-6, g and g.cols)
    check("and its six rows, not seven", g and math.abs(g.rows - 6) < 1e-6, g and g.rows)
end

print("an irregular tree keeps its rows (live Evoker tree collapsed to one row)")
-- The Preservation tree drew its class and spec sections as a single row.
-- With no repeated gap, "most common, larger on a tie" picked the LARGEST
-- gap as the unit and every row landed within one row of the first. A unit
-- may never exceed a real gap: adjacent rows stay at least ~a row apart.
do
    local nodes = {}
    local ys = { 0, 590, 1230, 1790, 2445, 3010, 3655, 4180, 6900 }   -- every gap unique
    for i, yv in ipairs(ys) do
        nodes[#nodes + 1] = { x = (i % 3) * 600, y = yv, isHero = false }
    end
    for _, x in ipairs({ 9000, 9600 }) do
        nodes[#nodes + 1] = { x = x, y = 0, isHero = false }
    end
    local g = UI.SplitClusters({ nodes = nodes })[1]
    local rows = {}
    for _, yv in ipairs(ys) do rows[#rows + 1] = g and g.rowOf[yv] or 0 end
    local minStep = math.huge
    for i = 2, #rows do minStep = math.min(minStep, rows[i] - rows[i - 1]) end
    check("no two rows collapse together", minStep >= 0.8, minStep)
    check("the tree spans many rows, not one", g and g.rows >= 8, g and g.rows)
end

print("jitter is not a row (live Flameshaper section: y gaps 1x3 600x2 598 599)")
-- /hind treedump on a live Preservation Evoker: the hero section's nodes
-- sit a unit apart in three places (1200, 1201, 1202, 1203). Counted as the
-- commonest gap, "1" became the unit: 2401 rows - and since every section
-- shares one row height, the class and spec sections flattened into a line.
-- Jitter (under 10% of the largest gap) is not counted at all.
do
    local nodes = {}
    -- class section, regular
    for col = 0, 3 do
        for row = 0, 5 do nodes[#nodes + 1] = { x = col * 600, y = row * 600, isHero = false } end
    end
    -- hero section: the live gaps 600, 600, 1, 1, 1, 598, 599
    local hy = { 0, 600, 1200, 1201, 1202, 1203, 1801, 2400 }
    for i, yv in ipairs(hy) do nodes[#nodes + 1] = { x = 4200 + (i % 4) * 600, y = yv, isHero = true } end
    -- spec section, far right
    for col = 0, 3 do
        for row = 0, 5 do nodes[#nodes + 1] = { x = 9600 + col * 600, y = row * 600, isHero = false } end
    end
    local cl = UI.SplitClusters({ nodes = nodes })
    local hero
    for _, g in ipairs(cl) do if g.isHero or (g.uy and g.rows and g.rows > 0 and g ~= cl[1] and g ~= cl[#cl]) then hero = g end end
    hero = hero or cl[2]
    check("the hero section measures in rows, not jitter", hero and hero.uy and hero.uy >= 590,
        hero and hero.uy)
    check("so it spans about five rows, not thousands", hero and hero.rows and hero.rows <= 6,
        hero and hero.rows)
end

print("a hero node is counted among its own tree's players")
check("NodePct is reachable", type(UI.NodePct) == "function")
if type(UI.NodePct) == "function" then
    local share = { name = "Shado-Pan", pct = 58, samples = 25 }
    check("25 of the 25 Shado-Pan players: 100%, not 58%",
        UI.NodePct({ isHero = true }, 25, 43, share) == 100,
        UI.NodePct({ isHero = true }, 25, 43, share))
    check("a class node is still counted over the whole field",
        UI.NodePct({ isHero = false }, 25, 43, share) == 58)
    check("without a hero count it falls back to the field",
        UI.NodePct({ isHero = true }, 25, 43, { pct = 58 }) == 58)
end

print("node shapes: passive talents round, the rest square")
-- As the game draws them: a passive talent is a circle, an active ability
-- a square. Two halves: which nodes are passive (the client says, via
-- NS.NodeIsPassive), and the Build tab drawing them - from a small tree,
-- since the stub's talent fixture carries no node positions.
do
    local M = SWEEP.M
    local realCS = _G.C_Spell
    local cs = {}
    for k, v in pairs(realCS or {}) do cs[k] = v end
    cs.IsSpellPassive = function(id) return (tonumber(id) or 1) % 2 == 0 end
    M.set("C_Spell", cs)
    check("NodeIsPassive is reachable", type(NS.NodeIsPassive) == "function")
    if type(NS.NodeIsPassive) == "function" then
        check("the client's answer is used", NS.NodeIsPassive(1002) == true
            and NS.NodeIsPassive(1001) == false)
        check("no spell is not passive", NS.NodeIsPassive(nil) == false)
    end
    local realTM = NS.TreeMap
    local nodes = {}
    local k = 0
    for col = 0, 3 do
        for row = 0, 2 do
            k = k + 1
            nodes[#nodes + 1] = { id = 5000 + k, x = col * 600, y = row * 600, active = (k % 3 == 0),
                isHero = false, isTalent = true, icon = 134400, name = "T" .. k,
                spellID = 1000 + k, passive = ((1000 + k) % 2 == 0), edges = {} }
        end
    end
    for col = 0, 1 do
        k = k + 1
        nodes[#nodes + 1] = { id = 5000 + k, x = 9000 + col * 600, y = 0, active = false,
            isHero = false, isTalent = true, icon = 134400, name = "S" .. k,
            spellID = 1000 + k, passive = ((1000 + k) % 2 == 0), edges = {} }
    end
    NS.TreeMap = function() return { byName = {}, trees = { { nodes = nodes, minX = 0,
        maxX = 9600, minY = 0, maxY = 1200 } } } end
    NS.activeTab = "BUILD"
    pcall(NS.RefreshInner)
    local wantRound, wantSquare = 0, 0
    for _, n in ipairs(nodes) do
        if n.passive then wantRound = wantRound + 1 else wantSquare = wantSquare + 1 end
    end
    local round, square = 0, 0
    for _, w in ipairs(SWEEP.widgets) do
        if w.__shown and w.hindsightShape == "round" then round = round + 1 end
        if w.__shown and w.hindsightShape == "square" then square = square + 1 end
    end
    check("every passive node is drawn round", round == wantRound, round .. " vs " .. wantRound)
    check("every other node is drawn square", square == wantSquare, square .. " vs " .. wantSquare)
    -- Pooled textures: flip every node and redraw - a node round last time
    -- and square now must have lost its mask, not only its label.
    for _, n in ipairs(nodes) do n.passive = not n.passive end
    pcall(NS.RefreshInner)
    local stale = 0
    for _, w in ipairs(SWEEP.widgets) do
        if w.__shown and w.hindsightShape == "square" and w.hsMasked then stale = stale + 1 end
    end
    check("a reused node that is no longer passive loses its round mask", stale == 0, stale)
    NS.TreeMap = realTM
    M.set("C_Spell", realCS)
end

print("choice nodes are octagons, as the game draws them")
-- /hind atlascheck on a live client: talents-node-choice-mask exists
-- (64x64). Choice nodes use it; a client without it keeps them square.
do
    local M = SWEEP.M
    local realTx = _G.C_Texture
    local function drawWith(hasAtlas)
        M.set("C_Texture", { GetAtlasInfo = function(name)
            if hasAtlas and name == "talents-node-choice-mask" then return { width = 64, height = 64 } end
        end })
        local nodes = {}
        for k = 1, 6 do
            nodes[#nodes + 1] = { id = 7000 + k, x = (k - 1) * 600, y = 0, active = true,
                isHero = false, isTalent = true, icon = 134400, name = "C" .. k,
                spellID = 2001 + 2 * k, passive = false, choice = (k <= 3), edges = {} }
        end
        nodes[#nodes + 1] = { id = 7100, x = 9000, y = 0, active = false, isHero = false,
            isTalent = true, icon = 134400, name = "S", spellID = 3001, passive = false, edges = {} }
        local realTM = NS.TreeMap
        NS.TreeMap = function() return { byName = {}, trees = { { nodes = nodes } } } end
        NS.activeTab = "BUILD"
        pcall(NS.RefreshInner)
        NS.TreeMap = realTM
        local oct, atlasOk = 0, true
        for _, w in ipairs(SWEEP.widgets) do
            if w.__shown and w.hindsightShape == "octagon" then
                oct = oct + 1
                if w.hindsightMask ~= "talents-node-choice-mask" then atlasOk = false end
            end
        end
        return oct, atlasOk
    end
    local oct, ok = drawWith(true)
    check("every choice node is drawn as an octagon", oct == 3, oct)
    check("with the game's own choice mask", ok)
    oct = drawWith(false)
    check("a client without the mask keeps them square", oct == 0, oct)
    M.set("C_Texture", realTx)
end

print("/hind treedump saves the real tree (for real-coordinate fixtures)")
-- Tree tests used idealised grids; a live tree's 1-unit jitter broke the
-- layout in release. treedump now saves each node's real coordinates under
-- the spec's key in HindsightDB, so real trees can become fixtures.
do
    local realTM, realRK = NS.TreeMap, NS.ResolveSpecKey
    local nodes = {
        { id = 1, x = 0, y = 0, isHero = false }, { id = 2, x = 600, y = 1201, isHero = false },
        { id = 3, x = 9000, y = 600, isHero = true },
    }
    NS.TreeMap = function() return { byName = {}, trees = { { nodes = nodes } } } end
    NS.ResolveSpecKey = function() return "Test:Spec" end
    _G.HindsightDB = _G.HindsightDB or {}
    HindsightDB.treeDumps = nil
    pcall(NS.TreeDump)
    local d = HindsightDB.treeDumps and HindsightDB.treeDumps["Test:Spec"]
    check("the dump is saved under the spec's key", d ~= nil and d.nodes and #d.nodes == 3,
        d and d.nodes and #d.nodes)
    local n2 = d and d.nodes and d.nodes[2] or {}
    check("with each node's real coordinates and hero flag",
        n2.x == 600 and n2.y == 1201 and d.nodes[3].hero == true, tostring(n2.y))
    NS.TreeMap, NS.ResolveSpecKey = realTM, realRK
end

print("every spec's real tree lays out cleanly (trait_data.inc, 40 specs)")
-- The game's own talent data: every spec's class, spec and hero tree on
-- Blizzard's grid (make_tree_shapes.py). Each must split into three
-- sections, measure 600-unit rows and columns, span no more rows than the
-- grid has, and put no two nodes on one spot.
do
    local ok, shapes = pcall(dofile, "tree_shapes.lua")
    check("the real tree shapes load", ok and type(shapes) == "table")
    local bad, n = {}, 0
    for key, list in pairs(ok and shapes or {}) do
        n = n + 1
        local nodes = {}
        for _, v in ipairs(list) do nodes[#nodes + 1] = { x = v[1], y = v[2], isHero = v[3] } end
        local cl = UI.SplitClusters({ nodes = nodes })
        local why
        if #cl ~= 3 then why = #cl .. " sections" end
        for gi, g in ipairs(cl) do
            if not why then
                if g.ux ~= 600 or g.uy ~= 600 then why = "section " .. gi .. " unit " .. tostring(g.ux) .. "/" .. tostring(g.uy)
                elseif g.rows > (g.isHero and 6 or 12) then why = "section " .. gi .. " " .. g.rows .. " rows" end
            end
        end
        if not why then
            local spot = {}
            for _, nd in ipairs(nodes) do
                local g = cl[nd.group or 1]
                local k = (nd.group or 1) .. ":" .. tostring(g.colOf and g.colOf[nd.x]) .. ":" .. tostring(g.rowOf[nd.y])
                if spot[k] then why = "two nodes on one spot" break end
                spot[k] = true
            end
        end
        if why then bad[#bad + 1] = key .. " (" .. why .. ")" end
    end
    check("all 40 specs are present", n == 40, n)
    check("every spec lays out cleanly", #bad == 0, table.concat(bad, ", "))
end

print("percentages only where they explain a difference")
-- A Mistweaver tree carried 89%, 89%, 89%, 82% on shared nodes: the tree
-- labelled anything under 90% as contested, while the Build tab calls 80%+
-- consensus. Now: a difference (marked), or a genuine split (20-79%).
do
    local L = NS.UI.NodeLabelled
    check("NodeLabelled is reachable", type(L) == "function")
    if type(L) == "function" then
        check("a difference is always labelled", L(100, true) == true and L(5, true) == true)
        check("a split is labelled", L(60, false) == true and L(20, false) == true
            and L(79, false) == true)
        check("consensus is quiet (89%, 82%, 80%)", L(89, false) == false and L(82, false) == false
            and L(80, false) == false)
        check("a choice few take, that you also skip, is quiet", L(10, false) == false)
        check("no rate, no label", L(nil, false) == false)
    end
end

print("a ringed node always says its count (screenshot fix 8, Dec 26)")
-- A Flameshaper hero node drew its blue ring with no number under it: the
-- ring came from the missing talent, found by its name, while the number
-- was looked up by the node's own name. A choice node's entries have two
-- names, and the tree's rates held neither.
do
    local realTM, realBD = NS.TreeMap, NS.BuildDiff
    local node = { id = 8001, x = 9000, y = 0, active = false, isHero = true, isTalent = true,
        icon = 134400, name = "Option A", spellID = 4001, passive = false, choice = true, edges = {} }
    local others = {}
    for k = 1, 4 do
        others[#others + 1] = { id = 8100 + k, x = (k - 1) * 600, y = 0, active = true, isHero = false,
            isTalent = true, icon = 134400, name = "N" .. k, spellID = 4100 + k, passive = true, edges = {} }
    end
    others[#others + 1] = node
    NS.TreeMap = function()
        return { byName = { ["Option B"] = { { node = node } } }, trees = { { nodes = others } } }
    end
    NS.BuildDiff = function()
        local d = realBD and realBD()
        d = type(d) == "table" and d or {}
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        c.missing = { { name = "Option B", count = 18, icon = 134400 } }
        c.extra, c.rate, c.samples = {}, {}, 30
        c.heroShare = { name = "Flameshaper", pct = 67, samples = 20, total = 30 }
        c.tooFew, c.heroBlind = nil, nil
        return c
    end
    NS.activeTab = "BUILD"
    for _, w in ipairs(SWEEP.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    local ok, err = pcall(NS.RefreshInner)
    NS.TreeMap, NS.BuildDiff = realTM, realBD
    local found
    for _, w in ipairs(SWEEP.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text == "18/20" then found = true end
    end
    check("the Build tab draws", ok, err)
    check("the ringed hero node says 18/20: the missing talent's count over Flameshaper's players", found == true)
end

print(fails == 0 and "harness_tree: all passed" or ("harness_tree: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
