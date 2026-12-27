-- harness_buildlist.lua
--
-- BUILD'S LISTS SAY EVERYTHING THEY COUNT (PX9), UNDER A COACHING HEADER
-- (PX10).
--
-- REFERENCE CHOICES YOU MISSED drew 8 rows and then "N more, all taken by
-- fewer of the reference than those above" - false whenever the ninth
-- ties the eighth, and the talents it stood for were never named. The
-- same line closed YOUR UNIQUE CHOICES, where "taken by fewer" is not
-- even the question. Rules checked:
--   * up to 12 rows, each named with its count;
--   * past 12, the rest are named with their counts in one line;
--   * no "all taken by fewer" sentence anywhere;
--   * the findings block's header reads WHERE YOU DIFFER FROM TOP PLAYERS
--     (no "WHAT TO CHANGE"), with no sentence row added under it;
--   * every talent count says what it counts, on its own row (judge
--     1.10.2 item 4, rule 3): "21 of 25 players take it", "25 of 25
--     players skip it" - on Build's lists, the overflow line, WHERE TOP
--     PLAYERS SPLIT, and the Overview's talent chips and card rows.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
NS.Print = function() end
local emit = print
local failed = 0
local function check(name, cond, got)
    if cond then emit("  ok    " .. name)
    else
        failed = failed + 1
        emit(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
local function plain(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
-- Texts in draw order (widgets are pooled, so order by y, top first).
local function drawBuild()
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" then w.__text = "" end
    end
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    NS.activeTab = "BUILD"
    local ok, err = pcall(NS.RefreshInner)
    if not ok then emit("  draw error: " .. tostring(err)) end
    local all = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            all[#all + 1] = plain(w.__text)
        end
    end
    return "\n" .. table.concat(all, "\n") .. "\n"
end

local function list(n, base, prefix, step)
    local t = {}
    for i = 1, n do
        t[i] = { name = prefix .. " " .. i, count = math.max(0, base - math.floor((i - 1) / step)),
                 icon = 1, spellID = 5000 + i + (prefix == "Extra" and 100 or 0) }
    end
    return t
end

HindsightCharDB.buildFolds = { unique = false }   -- unfold YOUR UNIQUE CHOICES
local realB = NS.BuildDiff
-- 15 missed talents, counts in ties of three (25, 25, 25, 24, ...): the
-- 9th ties the 8th, which "all taken by fewer" got wrong.
NS.BuildDiff = function()
    return { samples = 25, missing = list(15, 25, "Missed", 3),
             extra = list(14, 3, "Extra", 5),
             -- [1.10.3 D2] a 3-of-25 talent rides in diff.split (under the 80%
             -- rule) but is not a genuine split: it must not be drawn there.
             split = { { name = "Split 1", count = 19, icon = 1, spellID = 4999 },
                       { name = "Split rare", count = 3, icon = 1, spellID = 4998 } } }
end
NS.T.SetFold("dd.build.missingMore", false)
local txt = drawBuild()

-- REWRITTEN (owner, Dec 27; look/screens/deepdive/DDTalents2.html):
-- section 1 is "Is your build right?", two columns side by side. TAKE
-- THESE is the talents Quick Wins lists, POINTS TO FREE UP the talents you
-- take that at most 1 in 10 of them do; each row is the name and "n of
-- 25", its column's line saying what the count is ("Most top players take
-- them. You don't."). A column longer than the other stops at its length
-- (4 rows at least, 6 at most) with "+N more, in the tree below": the
-- folds "More you're missing" and "You take these, and none of the 25 do"
-- are these columns now. Same rule as before: every talent on the page
-- with its own count, none in a sentence of "taken by fewer".
print("IS YOUR BUILD RIGHT?: TAKE THESE, five rows, the rest in the tree")
do
    local named = 0
    for i = 1, 5 do
        if txt:find("\nMissed " .. i .. "\n25 of 25\n", 1, true) or txt:find("\nMissed " .. i .. "\n24 of 25\n", 1, true) then
            named = named + 1
        end
    end
    check("the first 5 each have their own row, with their count", named == 5, named)
    check("the column says what the count is", txt:find("\nTAKE THESE\n", 1, true) ~= nil
        and txt:find("\nMost top players take them. You don't.\n", 1, true) ~= nil)
    check("the 6th is in the tree, not a row", not txt:find("\nMissed 6\n", 1, true))
    check("\"+10 more, in the tree below\"", txt:find("\n+10 more, in the tree below\n", 1, true) ~= nil)
    local dd = NS.UI.ddDrawn or {}
    check("drawn: the 5, in order", dd.take and #dd.take == 5 and dd.take[1].name == "Missed 1" and dd.take[5].name == "Missed 5"
        and dd.takeMore == 10)
    local f
    for _, x in ipairs(dd.folds or {}) do if x.key == "dd.build.missingMore" then f = x end end
    check("no \"More you're missing\" fold", f == nil)
    check("no 'all taken by fewer' line", not txt:find("taken by fewer", 1, true))
end

print("POINTS TO FREE UP: at most 1 in 10 of them, fewest first, the same rule")
do
    local dd = NS.UI.ddDrawn or {}
    -- Extra 1 to 5: 3 of 25 (more than 1 in 10); 6 to 10: 2; 11 to 14: 1
    check("3 of 25 is not a point to free up", not txt:find("\nExtra 1\n", 1, true) and not txt:find("\nExtra 5\n", 1, true))
    check("fewest first: Extra 11 to 14 (1 of 25), then Extra 6 (2 of 25)", dd.free and #dd.free == 5
        and dd.free[1].name == "Extra 11" and dd.free[4].name == "Extra 14" and dd.free[5].name == "Extra 6",
        dd.free and dd.free[1] and dd.free[1].name)
    check("each with its count", txt:find("\nExtra 11\n1 of 25\n", 1, true) ~= nil
        and txt:find("\nExtra 6\n2 of 25\n", 1, true) ~= nil)
    check("the column says what the count is", txt:find("\nPOINTS TO FREE UP\n", 1, true) ~= nil
        and txt:find("\nYou take them. Almost none of the 25 do.\n", 1, true) ~= nil)
    check("\"+4 more, in the tree below\"", dd.freeMore == 4 and txt:find("\n+4 more, in the tree below\n", 1, true) ~= nil)
    local f
    for _, x in ipairs(dd.folds or {}) do if x.key == "build.unique" then f = x end end
    check("no \"You take these\" fold", f == nil and not txt:find("You take these, and", 1, true))
end

-- UPDATED the Deep dive cleanup: TOP PLAYERS SPLIT ON THESE is a fold under
-- section 1, and its note is in section 1's "?", word for word
print("WHERE TOP PLAYERS SPLIT: the same words, plus the player's own choice")
NS.T.SetFold("dd.build.split", true)
txt = drawBuild()
do
    local help = table.concat(((((NS.UI.ddDrawn or {}).sections or {})[1] or {}).help) or {}, "\n")
    -- UPDATED 1.10.3 (judge section 13, D2): the row says the player's own
    -- choice, word for word "{k} of {N} players take it · you don't"; it
    -- ended at "take it" before.
    check("a split row reads '19 of 25 top players take it · you don't'",
        txt:find("\nSplit 1\n19 of 25 top players take it \194\183 you don't\n", 1, true) ~= nil)
    -- UPDATED 1.10.4 (judge 14.11): the note says what the split is
    check("the note, in the \"?\", word for word",
        help:find("\nTop players split on these: fewer than 8 in 10 of the 25 top players take each of these,"
            .. " and at least 2 in 10 do: both choices are in use. You don't take these;"
            .. " Hindsight isn't pointing either way.", 1, true) ~= nil, help)
    check("a talent 3 of 25 take is not under TOP PLAYERS SPLIT",
        not txt:find("Split rare", 1, true))
end

print("the findings header (PX10)")
do
    local realP = NS.Priorities
    NS.Priorities = function()
        return { { area = "BUILD", conf = "high", kind = "observed", id = "BUILD:take:1",
            title = "Missed 1", detail = "All 25 reference players take this.",
            agree = 25, samples = 25, weight = 100 } }
    end
    local t = drawBuild()
    -- UPDATED the Deep dive cleanup (owner, Dec 26): no "Short version" box
    -- on any Deep dive page (Focus is the short version). Same intent: the
    -- first thing is the difference, as section 1's question and answer
    check("no lead card on the tab", not t:find("\nTHE SHORT VERSION\n", 1, true))
    check("WHAT TO CHANGE is gone", not t:find("WHAT TO CHANGE", 1, true))
    local s1 = ((NS.UI.ddDrawn or {}).sections or {})[1] or {}
    -- REWRITTEN (owner, Dec 27): "Is your build right?", the owner's answer
    check("section 1 asks 'Is your build right?'", s1.question == "Is your build right?", s1.question)
    check("its answer counts them",
        s1.answer == "15 talents most top players take that you don't. A swap stays inside one tree:"
        .. " free a point on the right, spend it on the left.", s1.answer)
    check("and its \"?\" says what 'most' means", table.concat(s1.help or {}, "\n"):find("at least 8 in 10 top players take it", 1, true) ~= nil)
    NS.Priorities = realP
end

NS.BuildDiff = realB

print("the Overview's talent counts say what they count")
-- The chips under WHAT TO LOOK AT FIRST and the rows on a Build card
-- read "21/25" and "25/25 skip": the unit was nowhere on the row.
local function drawOverview()
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" then w.__text = "" end
    end
    NS.activeTab = "OVERVIEW"
    local ok, err = pcall(NS.RefreshInner)
    if not ok then emit("  draw error: " .. tostring(err)) end
    local all = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            all[#all + 1] = plain(w.__text)
        end
    end
    return "\n" .. table.concat(all, "\n") .. "\n"
end
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    NS.DemoToggle(scene)
    local realP = NS.Priorities
    local pri = realP() or {}
    local take, skip, death
    for _, f in ipairs(pri) do
        if f.id == "BUILD:take-group" then take = f end
        if f.id == "BUILD:skip" then skip = f end
        if f.area == "SURVIVAL" and not death then death = f end
    end
    check(scene .. ": fixture has a take group, a skip group and a death", take and skip and death)
    if take and skip and death then
        local n = take.samples
        -- the fix card's chips: the take group, then the skip group
        NS.Priorities = function() return { take, skip, death } end
        local t1 = drawOverview()
        -- UPDATED the Deep dive cleanup (owner, Dec 26): Coach Summary's
        -- Deep dive drops By area and FOR NEXT PULL, so it shows no talent
        -- count at all; the counts are Build's (checked above), and no
        -- "N/M" chip is drawn anywhere
        check(scene .. ": Coach Summary's Deep dive names no talent count",
            not t1:find(" players take it\n", 1, true) and not t1:find("talents that at least 8 in 10", 1, true))
        check(scene .. ": no 'N/M' chip", not t1:find("\n%d+/%d+[^\n]*\n"))
        NS.Priorities = function() return { skip, take, death } end
        local t2 = drawOverview()
        check(scene .. ": no 'N/M skip' chip", not t2:find("\n%d+/%d+ skip\n"))
        NS.Priorities = function() return { death, skip } end
        local t3 = drawOverview()
        check(scene .. ": no 'N/M' card row", not t3:find("\n%d+/%d+[^\n]*\n"))
    end
    NS.Priorities = realP
    NS.DemoToggle("off")
end

print("one missed talent on the Overview: 'take it', never 'agree'")
-- "Time Spiral · 22 of 25 agree" on the owner's Twin Fangs fix card; the
-- talent group says "take each one" (R3), Build says "take it".
do
    NS.BuildDiff = function()
        return { samples = 25, missing = { { name = "Time Spiral", count = 22, icon = 1, spellID = 374968 } },
                 extra = {}, split = {} }
    end
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    local f1
    for _, f in ipairs(NS.Priorities() or {}) do
        if f.id and f.id:find("^BUILD:take:") then f1 = f end
    end
    check("fixture: a single missed-talent finding", f1 ~= nil)
    if f1 then
        local realP = NS.Priorities
        NS.Priorities = function() return { f1 } end
        -- UPDATED the Deep dive cleanup: the Overview no longer quotes
        -- Build; Build's Deep dive says it, "take" and never "agree"
        local t = drawBuild()
        -- REWRITTEN (owner, Dec 27): the owner's answer; the row's count in
        -- the look's words, its column saying what it counts
        check("its answer reads '1 talent most top players take that you don't. ...'",
            (((NS.UI.ddDrawn or {}).sections or {})[1] or {}).answer == "1 talent most top players take that you don't."
            .. " A swap stays inside one tree: free a point on the right, spend it on the left.")
        check("no 'agree'", not t:find("of 25 agree", 1, true))
        check("its row reads '22 of 25'", t:find("\nTime Spiral\n22 of 25\n", 1, true) ~= nil)
        NS.Priorities = realP
    end
    NS.BuildDiff = realB
end

-- ---------------------------------------------------------------------
-- 1.10.3, ruling 009 B6 (and fix 1): Build's lead, word for word from
-- the closed templates B1 to B6; each talent its own count; no "take
-- each one"; ties by count, then name, then spell id, so two runs and
-- a shuffled input agree.
emit("B6: the lead's templates, word for word")
do
    local L = NS.BuildLeadOf
    check("NS.BuildLeadOf exists", type(L) == "function")
    if type(L) == "function" then
        local two = { samples = 25, extra = {}, split = {}, missing = {
            { name = "Rescue", count = 21, spellID = 370665 },
            { name = "Blast Furnace", count = 20, spellID = 375510 } } }
        local a = L(two)
        -- UPDATED 1.10.4 (judge 14.11): "most" says what it counts
        check("B1", a.template == "B1" and a.text == "You're missing 2 talents that at least 8 in 10 top players take.", a.text)   -- UPDATED 10d
        check("B1 rows: each its own count, in order", a.rows[1].name == "Rescue"
            and a.rows[1].text == "21 of 25 players take it" and a.rows[2].name == "Blast Furnace"
            and a.rows[2].text == "20 of 25 players take it")
        local b = L({ samples = 25, extra = {}, split = {}, missing = { { name = "Rescue", count = 21 } } })
        check("B2", b.template == "B2" and b.text == "Rescue: 21 of 25 top players take it, and you don't.", b.text)
        local c = L({ samples = 25, extra = {}, split = {}, missing = {} }, "None of the top players sampled here run Scalecommander; all 25 run Flameshaper.")
        check("B3 quotes the hero-tree sentence unchanged", c.template == "B3"
            and c.text == "None of the top players sampled here run Scalecommander; all 25 run Flameshaper.", c.text)
        local d = L({ samples = 25, missing = {}, split = {}, extra = {
            { name = "Extended Flight", count = 0 }, { name = "Foci of Life" }, { name = "Spark", count = 3 } } })
        check("B4 counts only what none of them take", d.template == "B4"
            and d.text == "2 talents you take that none of the 25 top players take.", d.text)
        -- [R2 1.10.3, ruling 12.2(c)] B4b: talents you take that fewer than
        -- half of top players take (diff.extra) but not none; B5 states both
        -- rules, so it is true whenever it draws.
        local g = L({ samples = 25, missing = {}, split = {}, extra = { { name = "Spark", count = 3 } } })
        check("B4b, singular", g.template == "B4b"
            and g.text == "1 talent you take that fewer than half of the 25 top players take.", g.text)
        local g2 = L({ samples = 25, missing = {}, split = {}, extra = {
            { name = "Spark", count = 3 }, { name = "Unravel", count = 11 } } })
        check("B4b, plural", g2.template == "B4b"
            and g2.text == "2 talents you take that fewer than half of the 25 top players take.", g2.text)
        local e = L({ samples = 25, missing = {}, split = {}, extra = {} })
        check("B5", e.template == "B5" and e.text == "No talent you don't take that 8 in 10 of the 25 top"
            .. " players take, and none you take that fewer than half of them take.", e.text)
        local f = L({ samples = 3, tooFew = true, missing = {}, split = {}, extra = {} })
        check("B6", f.template == "B6" and f.text == "Too few players to say (3).", f.text)
        local banned = { "try", "use ", "consider", "should", "worth", "because", "enough",
                         "better", "worse", "usually", "often", "always", "each one" }
        local bad = {}
        for _, x in ipairs({ a, b, c, d, e, f, g, g2 }) do
            for _, w in ipairs(banned) do
                if (" " .. x.text:lower()):find(w, 1, true) then bad[#bad + 1] = x.template .. ":" .. w end
            end
        end
        -- ("too" is not listed: B6 is the ruling's own "Too few players to say")
        check("no banned word in any Build lead", #bad == 0, table.concat(bad, ", "))
    end
end

emit("B6: Rescue 21 and Blast Furnace 20 on the tab: no 'take each one'")
do
    local realBD = NS.BuildDiff
    NS.BuildDiff = function()
        return { samples = 25, extra = {}, split = {}, missing = {
            { name = "Rescue", count = 21, icon = 1, spellID = 370665 },
            { name = "Blast Furnace", count = 20, icon = 1, spellID = 375510 } } }
    end
    local t = drawBuild()
    -- UPDATED the Deep dive cleanup: the answer under section 1, not a lead card
    -- REWRITTEN (owner, Dec 27): the owner's answer, the look's counts
    check("the answer is drawn", t:find("\n2 talents most top players take that you don't.", 1, true) ~= nil)
    check("Rescue, then its own count", t:find("\nRescue\n21 of 25\n", 1, true) ~= nil)
    check("Blast Furnace, then its own count", t:find("\nBlast Furnace\n20 of 25\n", 1, true) ~= nil)
    check("Rescue before Blast Furnace", (t:find("\nRescue\n", 1, true) or 1e9) < (t:find("\nBlast Furnace\n", 1, true) or 0))
    check("no 'take each one' on Build", not t:find("take each one", 1, true))
    local cards = 0
    for _, w in ipairs(S.widgets) do if w.hsTag == "leadcard" and w.__shown then cards = cards + 1 end end
    check("no lead card (Focus is the short version)", cards == 0, cards)
    NS.BuildDiff = realBD
    for _, scene in ipairs({ "healer", "dps", "tank" }) do
        NS.DemoToggle(scene)
        local bad
        for _, f in ipairs(NS.Priorities() or {}) do
            for _, k in ipairs({ "title", "detail", "evidence", "agreeWord" }) do
                if type(f[k]) == "string" and f[k]:find("each one", 1, true) then bad = f.id .. "." .. k end
            end
        end
        check(scene .. ": no finding says 'take each one'", bad == nil, bad)
        local tb = drawBuild()
        check(scene .. ": nor the Build tab", not tb:find("each one", 1, true))
        NS.DemoToggle("off")
    end
end

emit("B6: ties by count, then name, then spell id; a shuffled input gives the same lists")
do
    NS.DemoToggle("healer")
    local realRN = NS.RefNodes
    local function lists()
        if NS.InvalidateDiff then NS.InvalidateDiff("test") end
        local d = NS.BuildDiff()
        local out = {}
        for _, k in ipairs({ "missing", "split", "extra" }) do
            local t = {}
            for _, m in ipairs(d and d[k] or {}) do t[#t + 1] = tostring(m.name) .. "=" .. tostring(m.count) end
            out[#out + 1] = k .. ":" .. table.concat(t, ",")
        end
        return table.concat(out, " | "), d
    end
    local base, d0 = lists()
    -- equal counts, in the reverse of their natural order, and rotated
    local function shuffled(rot)
        return function(prof)
            local src = realRN(prof)
            local o = {}
            for i = #src, 1, -1 do o[#o + 1] = src[i] end
            for _ = 1, rot do table.insert(o, 1, table.remove(o)) end
            return o
        end
    end
    local same = true
    for rot = 0, 3 do
        NS.RefNodes = shuffled(rot)
        local l = lists()
        if l ~= base then same = false end
    end
    NS.RefNodes = realRN
    check("four shuffled inputs, one answer", same and base ~= "", base:sub(1, 120))
    local okOrder = true
    for _, k in ipairs({ "missing", "split", "extra" }) do
        local l = d0 and d0[k] or {}
        for i = 2, #l do
            local a, b = l[i - 1], l[i]
            local ca, cb = a.count or 0, b.count or 0
            if ca < cb or (ca == cb and tostring(a.name) > tostring(b.name))
               or (ca == cb and a.name == b.name and (a.spellID or 0) > (b.spellID or 0)) then
                okOrder = false
            end
        end
    end
    check("each list by count, then name, then spell id", okOrder)
    NS.DemoToggle("off")
end

-- ---------------------------------------------------------------------
-- 14.11 (judge 2026-11-20): Build says what "most" means. "2 talents most
-- top players take" (23 and 22 of 25) sat above a split list whose 19
-- and 17 of 25 "most" also covers. One figure reads the same in the
-- lead, the list, the tree and the Overview.
emit("14.11: Build says what 'most' means")
-- UPDATED (owner, Dec 27; DDTalents2.html): the whole tree is a fold,
-- closed by default; opened here to check what it draws (open, as before)
NS.T.SetFold("dd.build.tree", true)
do
    local realBD, realTM = NS.BuildDiff, NS.TreeMap
    local function node(id, name, x)
        return { id = id, x = x, y = 0, active = false, isHero = false, isTalent = true,
                 icon = 134400, name = name, spellID = id, passive = false, edges = {} }
    end
    local nodes = { node(8001, "Rescue", 0), node(8002, "Blast Furnace", 600),
                    node(8003, "Draconic Instincts", 1200), node(8004, "Spark of Insight", 1800),
                    node(8005, "Filler", 9000), node(8006, "Filler 2", 9600) }
    local byName = {}
    for _, n in ipairs(nodes) do byName[n.name] = { { node = n } } end
    NS.TreeMap = function() return { byName = byName, trees = { { nodes = nodes, minX = 0,
        maxX = 9600, minY = 0, maxY = 600 } } } end
    local D = { samples = 25, extra = {},
        missing = { { name = "Rescue", count = 23, icon = 1, spellID = 8001 },
                    { name = "Blast Furnace", count = 22, icon = 1, spellID = 8002 } },
        split = { { name = "Draconic Instincts", count = 19, icon = 1, spellID = 8003 },
                  { name = "Spark of Insight", count = 17, icon = 1, spellID = 8004 } },
        rate = { ["Rescue"] = 23, ["Blast Furnace"] = 22, ["Draconic Instincts"] = 19,
                 ["Spark of Insight"] = 17, ["Filler"] = 25, ["Filler 2"] = 25 } }
    NS.BuildDiff = function() return D end
    local L = NS.BuildLeadOf(D)
    check("B1: 'You're missing 2 talents that at least 8 in 10 top players take.'",   -- UPDATED 10d
        L and L.template == "B1" and L.text == "You're missing 2 talents that at least 8 in 10 top players take.",
        L and L.text)
    local t = drawBuild()
    -- UPDATED the Deep dive cleanup: the answer, and the split note in "?"
    -- REWRITTEN (owner, Dec 27): the answer is the owner's, "N talents
    -- most top players take that you don't"; what "most" means is said in
    -- the section's "?" ("at least 8 in 10"), as 14.11 asks
    check("the answer is drawn", t:find("\n2 talents most top players take that you don't.", 1, true) ~= nil)
    local help = table.concat(((((NS.UI.ddDrawn or {}).sections or {})[1] or {}).help) or {}, "\n")
    check("'most' said in the \"?\": at least 8 in 10", help:find("at least 8 in 10 top players take it", 1, true) ~= nil)
    check("the split note, word for word", help:find("fewer than 8 in 10 of the 25 top players take each of these,"
        .. " and at least 2 in 10 do: both choices are in use. You don't take these;"
        .. " Hindsight isn't pointing either way.", 1, true) ~= nil)
    check("the tree label under Rescue reads '23/25'", t:find("\n23/25\n", 1, true) ~= nil)
    check("and the split's '19/25'", t:find("\n19/25\n", 1, true) ~= nil)
    check("no node label in percent", not t:find("\n%d+%%\n"))
    -- UPDATED 10d (owner's screenshots): the legend in plain words
    -- UPDATED the Deep dive cleanup: on one line, in the drawing's words
    check("the legend: 'Number: how many of 25 take it'",
        t:find("Number: how many of 25 take it", 1, true) ~= nil)
    check("the old legend is gone", not t:find("x/25 =", 1, true))
    -- REWRITTEN (the cleanup, owner, Dec 27): BY AREA's Build line, the
    -- lead without its full stop, went with BY AREA; the lead it quoted is
    -- read instead. The names under it were BY AREA's own and went too.
    local a = NS.BuildLead and NS.BuildLead()
    check("the Build lead counts the 2 missed",
        a and a.text == "You're missing 2 talents that at least 8 in 10 top players take.", a and a.text)
    -- the take group's finding title (Core.lua ~3616)
    local title
    for _, f in ipairs(NS.Priorities() or {}) do
        if f.id == "BUILD:take-group" then title = f.title end
    end
    check("the take group's title, when drawn, says '8 in 10 or more'",
        title == nil or title:find("8 in 10 or more of the", 1, true) ~= nil
        or title:find("every reference player takes", 1, true) ~= nil, title)
    -- the hero column's share of the field reads as a count too
    -- ("25/43", not "58%"): no figure on the tree is a percentage
    local hn = { node(8101, "Hero A", 4800), node(8102, "Hero B", 5400) }
    hn[1].isHero, hn[2].isHero = true, true
    for _, x in ipairs(hn) do nodes[#nodes + 1] = x; byName[x.name] = { { node = x } } end
    D.heroShare = { name = "Flameshaper", pct = 58, samples = 25, total = 43 }
    D.samples = 43
    local th = drawBuild()
    check("14.11: the hero column's share reads '25/43'", th:find("[%u%-' ]+   25/43\n") ~= nil,
        th:match("\n([^\n]*Flameshaper[^\n]*)\n") or th:match("\n([^\n]*%d+%%[^\n]*)\n"))
    check("14.11: no percentage anywhere on the tree", not th:find("%d+%%"), th:match("\n([^\n]*%d+%%[^\n]*)\n"))
    NS.BuildDiff, NS.TreeMap = realBD, realTM
end

emit(failed == 0 and "harness_buildlist: all passed"
    or ("harness_buildlist: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
