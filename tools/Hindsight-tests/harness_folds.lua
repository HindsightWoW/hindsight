-- harness_folds.lua
--
-- RULING 006, L3: ALL FOUR FOLDS, BY BEHAVIOUR.
--
-- Four things fold away and remember it: OPENER (HindsightCharDB.
-- openerOpen), the cast-rate "show only differences" view
-- (HindsightCharDB.ratesTopOnly), the extra notes (HindsightDB.
-- noticesOpen) and Build's sections (HindsightCharDB.buildFolds). Before
-- this file no harness clicked ratesTopOnly or noticesOpen at all. Each
-- is checked for: its default; that a click changes the screen; that the
-- choice survives a SavedVariables round-trip; that a click works on an
-- empty database; that the folded line names what it hides; and that
-- nothing of it is left painted after a tab switch.

dofile("sweepstub.lua")
-- Release 1, task 9: this harness pins the 1.10.4 Execution or Build tab,
-- which Deep dive draws unchanged; Quick Wins in Focus is harness_quickwins'.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
local realPrint = print
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
print = function() end
NS.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

local HDR = {}
local realSH = NS.T.SectionHeader
NS.T.SectionHeader = function(parent, text, ...)
    local h = realSH(parent, text, ...)
    HDR[#HDR + 1] = h
    return h
end
local function plain(t)
    return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function draw(tab)
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    NS.activeTab = tab
    local ok, err = pcall(NS.RefreshInner)
    if not ok then realPrint("  draw error: " .. tostring(err)) end
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then t[#t + 1] = plain(w.__text) end
    end
    return table.concat(t, "\n")
end
-- the shown row whose text contains `needle`, and its click
local function clickText(needle)
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text):find(needle, 1, true) then
            local row = w.__parent
            local fn = row and row.scripts and row.scripts.OnMouseUp
            if fn then return pcall(fn, row) end
        end
    end
    return nil, "no clickable row with " .. needle
end
-- Build's header is the control: the hit row sits 2 px under the header
local function clickHeader(prefix)
    local hy
    for _, h in ipairs(HDR) do
        if h.__shown and h.text and plain(h.text.__text):sub(1, #prefix) == prefix then hy = h.__y end
    end
    if not hy then return nil, "no header " .. prefix end
    for _, w in ipairs(S.widgets) do
        if w.__kind == "Frame" and w.__shown and w.__y == hy - 2 and w.scripts.OnMouseUp then
            return pcall(w.scripts.OnMouseUp, w)
        end
    end
    return nil, "no hit row under " .. prefix
end
local function deep(v)
    if type(v) ~= "table" then return v end
    local o = {}
    for k, x in pairs(v) do o[k] = deep(x) end
    return o
end
local function roundTrip()
    HindsightDB, HindsightCharDB = deep(HindsightDB), deep(HindsightCharDB)
end
NS.Refresh = function() end      -- clicks call Refresh; the test redraws itself

-- A GENUINELY MISSING SAVED VARIABLE. The stub answers any unknown global
-- with a permissive table, so `HindsightDB = nil` read back as a table
-- and these checks passed against code that indexes nil (found while
-- writing this file: the notices fold was unguarded). Read as nil now.
local G = getmetatable(_G)
local missing = {}
local oldIndex = G.__index
G.__index = function(t, k) if missing[k] then return nil end return oldIndex(t, k) end
local function asNil(name)
    local was = rawget(_G, name)
    S.M.set(name, nil); rawset(_G, name, nil); missing[name] = true
    return was
end
local function restore(name, v) missing[name] = nil; S.M.set(name, v) end

pcall(SlashCmdList.HINDSIGHT, "demo dps")

print = realPrint
-- REWRITTEN (follow-up 1 to the Deep dive cleanup, Dec 26): the opener is
-- back on Casting, a Deep dive fold after the last section (it had been
-- removed in the cleanup). The checks before the cleanup, on that fold:
-- folded by default, its line says where the opener differs, a click
-- opens it, open survives a round-trip, nothing of it on another tab, a
-- click on an empty database works.
realPrint("OPENER")
HindsightCharDB.folds = nil
local t = draw("EXECUTION")
local function ddFold(key)
    for _, f in ipairs((NS.UI.ddDrawn or {}).folds or {}) do if f.key == key then return f end end
end
local function clickDD(key)
    local f = ddFold(key)
    local b = f and f.fold and f.fold.button
    local fn = b and b.scripts and b.scripts.OnClick
    if fn then return pcall(fn, b) end
    return nil
end
local of = ddFold("dd.exec.opener")
check("folded by default", of ~= nil and not of.open)
check("the folded line says what it hides (where the opener differs)", of ~= nil
    and (of.summary:find("^Your opener") ~= nil or of.summary:find("^Your first cast") ~= nil), of and of.summary)
check("closed, no opener row is drawn", not t:find("TOP PARSE", 1, true))
local ok = clickDD("dd.exec.opener")
t = draw("EXECUTION"); of = ddFold("dd.exec.opener")
check("a click opens it", ok and of and of.open and HindsightCharDB.folds["dd.exec.opener"] == true
    and t:find("TOP PARSE", 1, true) ~= nil)
roundTrip(); t = draw("EXECUTION"); of = ddFold("dd.exec.opener")
check("open survives a SavedVariables round-trip", of and of.open and t:find("TOP PARSE", 1, true) ~= nil)
local sv = draw("SURVIVAL")
check("nothing of it painted on another tab", not sv:find("TOP PARSE", 1, true) and not sv:find("Your opener", 1, true))
HindsightCharDB.folds = nil
draw("EXECUTION")
local cdb = asNil("HindsightCharDB")
ok = clickDD("dd.exec.opener")
check("a click on an empty database works", ok and rawget(_G, "HindsightCharDB")
    and HindsightCharDB.folds and HindsightCharDB.folds["dd.exec.opener"] == true)
restore("HindsightCharDB", cdb); HindsightCharDB.folds = nil
local ok
local sv
local cdb

-- [A 1.10.3] ruling A4 and L6 (sections 1.2, 9.1, 10). The cast-rate
-- "show only differences" view (HindsightCharDB.ratesTopOnly) is replaced
-- by five folds: "Inside their range", "Cooldowns", "Depends on the
-- fight", "What you cast after what", "Not compared, and why". Below and
-- above draw open, always. Same checks as before, per fold: its default,
-- that a click changes the screen, a round-trip, an empty database, that
-- its line names what it hides, nothing painted on another tab. Added:
-- each fold's count equals what it shows when open, and with every fold
-- open the rows drawn are every row 1.10.2 drew (nothing removed).
-- UPDATED (Deep dive cleanup, Dec 26): Deep dive's Casting page has the
-- brief's folds, recorded in UI.ddDrawn: "Above their range" (when there
-- is any), "Inside their range" and "Not compared, and why" (which now
-- holds "Depends on the fight"). The checks per fold are the same.
realPrint("EXECUTION: the Deep dive folds")
pcall(SlashCmdList.HINDSIGHT, "demo healer")      -- a compared scene (20 cast logs)
NS.Refresh = function() end
-- UPDATED (follow-up 1): "What you cast after what" is back after them,
-- the demo healer having a follow-up 20 points or more under top players'
local KEYS = { "dd.exec.above", "dd.exec.inside", "dd.exec.notcompared", "dd.exec.sequences" }
HindsightCharDB.folds = nil
t = draw("EXECUTION")
local D = NS.UI.execDrawn or { folds = {}, rows = {}, groups = {} }
local DD = NS.UI.ddDrawn or { folds = {}, sections = {} }
local byKey, order = {}, {}
for _, f in ipairs(DD.folds) do byKey[f.key] = f; order[#order + 1] = f.key end
local sumH = NS.ExecutionSummary()
local allThere, allClosed = byKey["dd.exec.inside"] ~= nil and byKey["dd.exec.notcompared"] ~= nil
    and ((byKey["dd.exec.above"] ~= nil) == ((sumH.above or 0) > 0)), true
for _, f in ipairs(DD.folds) do if f.open then allClosed = false end end
local want3 = {}
for _, k in ipairs(KEYS) do if byKey[k] then want3[#want3 + 1] = k end end
check("the folds are drawn, in the ruled order", allThere and table.concat(order, ",") == table.concat(want3, ","),
    table.concat(order, ","))
check("every fold is closed by default", allClosed)
local secC = nil
for _, s in ipairs(DD.sections) do if s.question == NS.UI.DD_Q.casting then secC = s end end
check("below draws open, with its count, above the folds",
    secC and secC.answerY and byKey["dd.exec.inside"] and secC.answerY > byKey["dd.exec.inside"].y
    and #(DD.below or {}) == (sumH.below or 0), secC and secC.answer)
local closedRows = {}
for _, r in ipairs(D.rows) do closedRows[r.group] = (closedRows[r.group] or 0) + 1 end
check("closed, no inside, above or not-compared row is drawn",
    not closedRows.inside and not closedRows.above and not closedRows.fight and not closedRows.variable
    and not closedRows.noRange and not closedRows.notMatched)
-- REWRITTEN (owner, Dec 28): the inside fold reads "Inside their range,
-- or within one cast · N" again (was "Inside their range · N")
check("each fold's line names what it holds",
    t:find("Inside their range, or within one cast \194\183 %d+") ~= nil
    and t:find("Not compared, and why \194\183 %d+") ~= nil and not t:find("Cooldowns \194\183", 1, true)
    and byKey["dd.exec.inside"].summary ~= "" and byKey["dd.exec.notcompared"].summary ~= "")
-- a click: the fold's own button
local function clickFold(key)
    for _, f in ipairs((NS.UI.ddDrawn or {}).folds or {}) do
        if f.key == key then
            local b = f.fold and f.fold.button
            local fn = b and b.scripts and b.scripts.OnClick
            if fn then return pcall(fn, b) end
        end
    end
    return nil, "no fold " .. key
end
ok = clickFold("dd.exec.inside")
t = draw("EXECUTION")
D = NS.UI.execDrawn
local nIn = 0
for _, r in ipairs(D.rows) do if r.group == "inside" then nIn = nIn + 1 end end
local inF
for _, f in ipairs(NS.UI.ddDrawn.folds) do if f.key == "dd.exec.inside" then inF = f end end
check("a click opens it", ok and inF and inF.open and HindsightCharDB.folds["dd.exec.inside"] == true)
check("and shows as many rows as its count", inF and nIn == inF.count and nIn > 0, nIn .. " vs " .. tostring(inF and inF.count))
roundTrip(); t = draw("EXECUTION")
D = NS.UI.execDrawn
inF = nil
for _, f in ipairs(NS.UI.ddDrawn.folds) do if f.key == "dd.exec.inside" then inF = f end end
check("open survives a SavedVariables round-trip", inF and inF.open)
sv = draw("SURVIVAL")
check("nothing of it painted on another tab", not sv:find("Inside their range", 1, true))
HindsightCharDB.folds = nil
draw("EXECUTION")
cdb = asNil("HindsightCharDB")
ok = clickFold("dd.exec.notcompared")
check("a click on an empty database works", ok and rawget(_G, "HindsightCharDB")
    and HindsightCharDB.folds and HindsightCharDB.folds["dd.exec.notcompared"] == true)
restore("HindsightCharDB", cdb)

-- every fold open: each count equals what it shows; every row is drawn
for _, k in ipairs(KEYS) do NS.T.SetFold(k, true) end
t = draw("EXECUTION")
D = NS.UI.execDrawn
local rot = NS.RotationDiff() or {}
local per = {}
for _, r in ipairs(D.rows) do per[r.group] = (per[r.group] or 0) + 1 end
local okCount, detail = true, {}
local ncShown = 0
for _, w in ipairs(S.widgets) do if w.__shown and w.hindsightNotCompared then ncShown = ncShown + 1 end end
for _, f in ipairs(NS.UI.ddDrawn.folds) do
    local shown
    if f.key == "dd.exec.inside" then shown = per.inside or 0
    elseif f.key == "dd.exec.above" then shown = per.above or 0
    elseif f.key == "dd.exec.sequences" then shown = D.seq or 0
    else shown = ncShown end
    if f.count ~= nil and shown ~= f.count then okCount = false end
    detail[#detail + 1] = f.key .. " " .. tostring(f.count) .. "/" .. shown
end
check("each fold's count equals its rows when opened", okCount, table.concat(detail, ", "))
-- addition A: a spell with its own cooldown-timeline row is drawn in no
-- cast-rate list; every other rate row is drawn, once
local drawnIds, want, missingIds, onTimeline, timelineDrawn = {}, 0, {}, 0, {}
for _, r in ipairs(D.rows) do drawnIds[r.id] = (drawnIds[r.id] or 0) + 1 end
for _, r in ipairs(rot.ratesAll or {}) do
    if NS.ExecutionGroupOf(r, true) == "timeline" then
        onTimeline = onTimeline + 1
        if drawnIds[r.id] then timelineDrawn[#timelineDrawn + 1] = tostring(r.id) end
    else
        want = want + 1
        if not drawnIds[r.id] then missingIds[#missingIds + 1] = tostring(r.id) end
    end
end
check("all folds open: every rate row not on the timeline is drawn (nothing removed)",
    want > 0 and #missingIds == 0, table.concat(missingIds, ","))
check("and each row once", #D.rows == want, #D.rows .. " vs " .. want)
check("addition A: no timeline spell in a cast-rate list", #timelineDrawn == 0, table.concat(timelineDrawn, ","))
-- [A 1.10.3] A6 (ruling 8, L7, L8): every comparison bar is the shared
-- T.RangeBar; its marker is gold exactly on a row outside the band; one
-- legend on the tab; each compared row reads "you {a}" and "typical {m}".
do
    local bars, goldOut, goldIn, legends = 0, 0, 0, 0
    for _, w in ipairs(S.widgets) do
        -- a row's bar; the lead card's own bar (its parent is the card) is
        -- the leading row's, outside by definition, and counted apart
        if w.__shown and w.hsTag == "rangebar" and not (w.__parent and w.__parent.hsTag == "leadcard") then
            bars = bars + 1
            if w.outside then goldOut = goldOut + 1 end
        end
        if w.__shown and w.hsTag == "rangelegend" then legends = legends + 1 end
    end
    local outsideRows = (per.below or 0) + (per.above or 0)
    check("A6: bars are the shared T.RangeBar, one per compared row with a range", bars > 0, bars)
    check("A6: gold markers = rows drawn below or above (no gold inside)", goldOut == outsideRows,
        goldOut .. " vs " .. outsideRows)
    check("A6: the legend once", legends == 1, legends)
    check("A6: rows read 'you' and 'typical', no REFERENCE column",
        t:find("\nyou [%d.]+\ntypical [%d.]+\n") ~= nil and not t:find("\nREFERENCE\n", 1, true))
end
-- closed again: the same ids are accounted for by the counts (L6)
HindsightCharDB.folds = nil
t = draw("EXECUTION")
D = NS.UI.execDrawn
-- UPDATED (Deep dive cleanup): the closed folds are above and inside (rate
-- rows) and "Not compared, and why" (rate rows and other items, one each)
local accounted = #D.rows
for _, f in ipairs(NS.UI.ddDrawn.folds) do
    if f.key == "dd.exec.inside" or f.key == "dd.exec.above" then
        accounted = accounted + (f.count or 0)
    end
end
local nm = 0
for _, r in ipairs(rot.ratesAll or {}) do
    local g = NS.ExecutionGroupOf(r, true)
    if g == "notMatched" or g == "noRange" or g == "variable" or g == "fight" or g == "countUnknown" then nm = nm + 1 end
end
local ncF
for _, f in ipairs(NS.UI.ddDrawn.folds) do if f.key == "dd.exec.notcompared" then ncF = f end end
check("all folds closed: drawn rows plus fold counts account for every row",
    accounted + nm == want and ncF and ncF.count >= nm, (accounted + nm) .. " vs " .. want)
pcall(SlashCmdList.HINDSIGHT, "demo off")
pcall(SlashCmdList.HINDSIGHT, "demo dps")

realPrint("NOTES: every caveat on screen (1.10.3)")
-- [A 1.10.3] ruling 1.2: "a fold never hides a caveat". The other-tree
-- and logged-with notes are items of "Not compared, and why" (named with
-- its count, above); the three caveats left are all drawn as text, and
-- the "+N more note" fold (HindsightDB.noticesOpen) is gone.
-- [release 1, task 1] the scene's own "Not compared" count, so the check
-- below counts only the two items injected here: the damage demo moved to
-- Conduit of the Celestials, whose own data has one ability with no range
local baseNC = tonumber((draw("EXECUTION"):match("Not compared, and why \194\183 (%d+)"))) or 0
-- UPDATED (Deep dive cleanup): the caveats are drawn as text on the page
local function noticesShown()
    local n = 0
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.hindsightIdentity then n = n + 1 end
    end
    return n
end
local realRD = NS.RotationDiff
NS.RotationDiff = function(...)
    local d, why = realRD(...)
    if type(d) ~= "table" then return d, why end
    local c = {}
    for k, v in pairs(d) do c[k] = v end
    c.refDropped = 3
    c.otherTree = { { id = 1, name = "Other Tree Spell", rate = 2 } }
    c.notDecisions = { { id = 2, name = "Echo", kind = "echo" } }
    c.identityMismatches = { { id = 3, name = "Mismatch" } }
    c.suspectedIdentity = { { referenceName = "Ref", referenceRate = 2.0, observedName = "Mine",
                              observedRate = 2.1, referenceID = 4, observedID = 5 } }
    return c, why
end
HindsightDB.noticesOpen = nil
t = draw("EXECUTION")
-- [A 1.10.4] 14.14: the "not something a player casts" notice is an item
-- of "Not compared, and why" now (named there once); the two identity
-- caveats stay on screen as loud caveats (ruling 1.2)
check("folded by default, naming how many are hidden: none is folded now",
    not t:find("more note", 1, true) and noticesShown() == 2, noticesShown())
check("a click shows them all: both caveats are drawn text",
    t:find("could not be reconciled", 1, true) ~= nil and t:find("Possible identity difference", 1, true) ~= nil
    and not t:find("in top players' logs were not something a player casts", 1, true))
-- UPDATED (Deep dive cleanup): "Echo" with no logged-with name is tagged
-- "fires by itself" (the old "triggered by other casts"), as before.
-- REWRITTEN (owner's review of cd1916b): a spell that fires by itself is
-- no row of the fold and isn't counted (the player can't press it), so
-- only the other-tree spell is named there (was: both, baseNC + 2).
-- REWRITTEN (owner, Dec 26, after 5b0e1b9): the summary's labels are
-- nouns, "1 you don't have" (was "1 you don't have it", the row's tag)
local ncParts = {}
for _, s in ipairs((NS.UI.ddDrawn or {}).ncSummary or {}) do ncParts[s] = true end
local leftEcho = false
for _, it in ipairs((NS.UI.ddDrawn or {}).ncLeftOut or {}) do if it.name == "Echo" then leftEcho = true end end
check("the other-tree spell is named in 'Not compared, and why'; Echo is left out, uncounted",
    t:find("Not compared, and why \194\183 " .. (baseNC + 1), 1, true) ~= nil and leftEcho
    and not t:find("fires by itself", 1, true) and ncParts["1 you don't have"] and not ncParts["1 you don't have it"],
    t:match("Not compared, and why[^\n]*"))
local adb = asNil("HindsightDB")
t = draw("EXECUTION")
check("an empty database draws them all", t:find("could not be reconciled", 1, true) ~= nil)
restore("HindsightDB", adb)
sv = draw("SURVIVAL")
check("nothing of it painted on another tab", not sv:find("could not be reconciled", 1, true))
NS.RotationDiff = realRD

-- UPDATED 1.10.3 (ruling 009, B4 and B6; Builder B): Build's YOUR UNIQUE
-- CHOICES is now the shared T.Fold "You take these, and ... do · N"
-- (state in HindsightCharDB.folds["build.unique"]); its control is the
-- fold's Show/Hide button, not the header. REFERENCE CHOICES YOU MISSED
-- became the lead card's rows, which never fold. Same intent: folded by
-- default with its count and what it holds, a click opens it, the choice
-- survives a round-trip and an empty database, nothing left painted.
-- REWRITTEN (owner, Dec 27; DDTalents2.html): "You take these, and none
-- of the 25 do" is no longer a fold: it is section 1's column POINTS TO
-- FREE UP, beside TAKE THESE, both on screen ("Is your build right?").
-- Same intent as before for what the fold held: shown with its count and
-- what it holds, nothing left painted on another tab. (The page's fold
-- checks move to the tree's fold, Talents' only fold under section 1.)
realPrint("BUILD: points to free up, a column (no fold)")
local function buildFold()
    for _, w in ipairs(S.widgets) do
        if w.hsTag == "fold" and w.__shown and w.key == "build.unique" then return w end
    end
end
HindsightCharDB.buildFolds = nil; HindsightCharDB.folds = nil
t = draw("BUILD")
local dd = NS.UI.ddDrawn or {}
check("no \"You take these\" fold", buildFold() == nil and not t:find("You take these, and", 1, true))
check("the column instead, with its count on each row", t:find("\nPOINTS TO FREE UP\n", 1, true) ~= nil
    and dd.free and #dd.free > 0 and t:find("\n" .. tostring(dd.free[1].name) .. "\n" .. dd.free[1].count .. " of %d+\n") ~= nil,
    dd.free and #dd.free)
-- UPDATED (Deep dive cleanup): no lead card; the missed talents are
-- section 1's rows, unfolded. UPDATED (owner, Dec 27): section 1 is "Is
-- your build right?", its TAKE THESE column
check("the missed talents are on screen, unfolded (section 1's rows)",
    t:find("\n" .. NS.UI.DD_Q.right .. "\n", 1, true) ~= nil and not t:find("THE SHORT VERSION", 1, true)
    and t:find("\nTAKE THESE\n", 1, true) ~= nil and dd.take and #dd.take > 0)
sv = draw("SURVIVAL")
check("nothing of it painted on another tab", not sv:find("POINTS TO FREE UP", 1, true) and not sv:find("TAKE THESE", 1, true))

-- THE WHOLE TREE, A FOLD (owner, Dec 27; DDTalents2.html): "Your tree
-- against theirs · the whole tree", closed by default, the legend its
-- line; a click opens it and the page remembers (HindsightCharDB.folds),
-- through a round-trip and from an empty database; "+N more, in the tree
-- below" opens it too; nothing of it on another tab.
realPrint("BUILD: the whole tree (T.Fold)")
local function treeFold()
    for _, w in ipairs(S.widgets) do
        if w.hsTag == "fold" and w.__shown and w.key == "dd.build.tree" then return w end
    end
end
local function treeShown(txt)
    -- open, the tree's own lines: the full legend, or why the tree isn't drawn
    return txt:find("Number: how many of", 1, true) ~= nil or txt:find("Only the differences stand out", 1, true) ~= nil
        or txt:find("tree isn't shown", 1, true) ~= nil or txt:find("hasn't shown the talent tree", 1, true) ~= nil
        or txt:find("Nothing to mark", 1, true) ~= nil
end
HindsightCharDB.folds = nil
t = draw("BUILD")
local tf = treeFold()
check("closed by default", tf ~= nil and tf.open == false and (NS.UI.ddDrawn or {}).treeOpen == false)
check("its title: 'Your tree against theirs · the whole tree'", tf and plain(tf.title.__text) == "Your tree against theirs \194\183 the whole tree",
    tf and plain(tf.title.__text))
check("its line: the legend", tf and (plain(tf.detail.__text) == NS.UI.TREE_LEGEND
    or plain(tf.detail.__text) == "Nothing to mark: your build and theirs match."), tf and plain(tf.detail.__text))
check("closed, nothing of the tree drawn", not treeShown(t))
check("not a numbered section: section 2 is the build to try", (((NS.UI.ddDrawn or {}).sections or {})[2] or {}).question
    == NS.UI.DD_Q.build)
local okT = tf and pcall(tf.button.scripts.OnClick, tf.button)
t = draw("BUILD")
check("a click opens it", okT and treeFold() and treeFold().open == true and HindsightCharDB.folds["dd.build.tree"] == true
    and treeShown(t))
roundTrip(); t = draw("BUILD")
check("open survives a round-trip", treeFold() and treeFold().open == true and treeShown(t))
HindsightCharDB.folds = nil
draw("BUILD")
cdb = asNil("HindsightCharDB")
tf = treeFold()
okT = tf and pcall(tf.button.scripts.OnClick, tf.button)
check("a click on an empty database works", okT == true and rawget(_G, "HindsightCharDB")
    and HindsightCharDB.folds ~= nil and HindsightCharDB.folds["dd.build.tree"] == true)
restore("HindsightCharDB", cdb); HindsightCharDB.folds = nil
-- "+N more, in the tree below" opens it
do
    local realBD = NS.BuildDiff
    local many = {}
    for i = 1, 9 do many[i] = { name = "Missed " .. i, count = 25, icon = 1, spellID = 7000 + i } end
    NS.BuildDiff = function() return { samples = 25, missing = many, extra = {}, split = {}, rate = {} } end
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    t = draw("BUILD")
    local more
    for _, w in ipairs(S.widgets) do if w.hindsightTreeMore and w.__shown then more = w end end
    check("\"+N more, in the tree below\" is drawn (fixture sanity)", more ~= nil and t:find("more, in the tree below", 1, true) ~= nil)
    local okM = more and pcall(more.scripts.OnClick, more)
    draw("BUILD")
    check("  a click on it opens the tree", okM and HindsightCharDB.folds and HindsightCharDB.folds["dd.build.tree"] == true
        and treeFold() and treeFold().open == true)
    NS.BuildDiff = realBD
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    HindsightCharDB.folds = nil
end
sv = draw("SURVIVAL")
check("nothing of it painted on another tab", treeFold() == nil and not sv:find("Your tree against theirs", 1, true))

pcall(SlashCmdList.HINDSIGHT, "demo off")

-- [A 1.10.4] 14.3 (judge-plan 14.3): ONE "INSIDE". The counts line said
-- "6 inside" while a "Cooldowns · 4" fold held four more rows inside their
-- range. Uses rows inside go in the Inside fold, after the per-minute rows;
-- the exec.cooldowns fold is retired; b + c + i = compared. Mutation that
-- must fail: count only per-minute rows.
realPrint("14.3: one inside (uses rows in the Inside fold)")
local function withRows(rows, extra)
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local d, why = rd(...)
        if type(d) ~= "table" then return d, why end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        c.rates = {}; c.ratesAll = rows; c.ratesClean = true
        c.castSamples = 20; c.window = 432; c.windowKind = "pull"; c.kind = "boss"
        c.difficultyID, c.refDifficultyID, c.refDifficulty = 16, 16, "Mythic"
        c.shortWindow, c.warnShort, c.allOver, c.otherBuild = nil, nil, nil, nil
        c.warnEncounter, c.belowMaxLevel = nil, nil
        c.notDecisions, c.otherTree, c.refDropped, c.refDroppedIds = nil, nil, nil, nil
        c.identityMismatches, c.suspectedIdentity, c.filtered = nil, nil, nil
        c.scores = {}
        if extra then extra(c) end
        return c, why
    end
    return function() NS.RotationDiff = rd end
end
do
    pcall(SlashCmdList.HINDSIGHT, "demo dps")
    NS.Refresh = function() end
    local rows = {}
    for i = 1, 6 do
        rows[#rows + 1] = { id = 9100 + i, name = "Rate " .. i, mine = 5, theirs = 5, p50 = 5, p10 = 4, p90 = 6,
                            n = 20, band = "within", kind = "typical" }
    end
    for i = 1, 4 do
        rows[#rows + 1] = { id = 9200 + i, name = "Use " .. i, mine = 3 / 7.2, theirs = 3 / 7.2, p10 = 2 / 7.2,
                            p90 = 4 / 7.2, n = 20, perFight = true, mineUses = 3, theirUses = 3, loUses = 2,
                            hiUses = 4, band = "within", kind = "typical" }
    end
    -- the per-use rows first in the list: the fold still draws them after
    local ordered = {}
    for i = 7, 10 do ordered[#ordered + 1] = rows[i] end
    for i = 1, 6 do ordered[#ordered + 1] = rows[i] end
    local undo = withRows(ordered)
    HindsightCharDB.folds = nil
    NS.T.SetFold("dd.exec.inside", true)
    t = draw("EXECUTION")
    local D3 = NS.UI.execDrawn or { folds = {}, rows = {} }
    -- UPDATED (Deep dive cleanup): the counts are the answer and the folds
    check("14.3: the page reads '0 below · 0 above · 10 inside'",
        t:find("\nNo spell is below top players' range.\n", 1, true) ~= nil
        -- REWRITTEN (owner, Dec 28): the fold's title says the one-cast rule again; still 10
        and t:find("\nInside their range, or within one cast \194\183 10\n", 1, true) ~= nil and not t:find("Above their range", 1, true),
        t:match("\n(Inside their range[^\n]*)\n"))
    local inRows, cdFold = {}, false
    for _, r in ipairs(D3.rows) do if r.group == "inside" then inRows[#inRows + 1] = r.id end end
    for _, f in ipairs(D3.folds) do if f.key == "exec.cooldowns" then cdFold = true end end
    check("14.3: the Inside fold, opened, holds 10 rows", #inRows == 10, #inRows)
    check("14.3: per-minute rows first, then the uses rows", inRows[6] and inRows[6] < 9200
        and inRows[7] and inRows[7] > 9200, table.concat(inRows, ","))
    check("14.3: no fold is keyed exec.cooldowns", not cdFold)
    -- UPDATED (Deep dive cleanup): the note is in section 2's "?"
    local hh = {}
    for _, s in ipairs((NS.UI.ddDrawn or {}).sections or {}) do for _, l in ipairs(s.help or {}) do hh[#hh + 1] = l end end
    check("14.3: the right-hand note stays",
        table.concat(hh, "\n"):find("Casts a minute; a cooldown reads in uses this pull.", 1, true) ~= nil)
    local sum = NS.ExecutionSummary()
    check("14.3: b + c + i = compared", sum.compared == sum.below + sum.above + sum.inside and sum.inside == 10,
        tostring(sum.compared) .. " / " .. tostring(sum.inside))
    undo()
    HindsightCharDB.folds = nil
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

-- [A 1.10.4] 14.14 (judge-plan 14.14): "NOT COMPARED, AND WHY" HOLDS EVERY
-- ITEM ONCE. Screenshot 06 named Twin Flame in a notice under the evidence
-- card and counted it in the fold as "1 triggered, not pressed". The
-- refDropped notice is an item of the fold ("{n} not something a player
-- casts"), and one seen set covers every note in it. Mutation that must
-- fail: a separate seen set per note.
realPrint("14.14: Twin Flame named once, inside the fold")
do
    pcall(SlashCmdList.HINDSIGHT, "demo dps")
    NS.Refresh = function() end
    local TF = 1265991
    local tfName = (NS.UI.SpellName and NS.UI.SpellName(TF)) or (NS.SpellName and NS.SpellName(TF)) or ("Spell " .. TF)
    local rows = { { id = 9301, name = "Rate A", mine = 5, theirs = 5, p50 = 5, p10 = 4, p90 = 6, n = 20,
                     band = "within", kind = "typical" } }
    local undo = withRows(rows, function(c)
        c.refDropped = 2; c.refDroppedIds = { TF, 9399 }
        c.otherTree = { { id = TF, name = tfName, proc = true }, { id = 9398, name = "Other Tree Spell" } }
    end)
    HindsightCharDB.folds = nil
    t = draw("EXECUTION")
    local D4 = NS.UI.execDrawn or { folds = {} }
    local nf
    for _, f in ipairs((NS.UI.ddDrawn or {}).folds or {}) do if f.key == "dd.exec.notcompared" then nf = f end end
    local _, nClosed = t:gsub(tfName:gsub("%p", "%%%0"), "")
    check("14.14 closed: Twin Flame is named nowhere outside the fold", nClosed == 0, nClosed)
    check("14.14 closed: no notice outside the fold says 'not something a player casts'",
        not t:find("in top players' logs was not something a player casts", 1, true)
        and not t:find("in top players' logs were not something a player casts", 1, true))
    -- distinct names: Twin Flame (proc), Other Tree Spell, spell 9399 (dropped)
    -- REWRITTEN (owner's review of cd1916b): Twin Flame and spell 9399 fire
    -- by themselves, so the fold leaves them out and counts what it shows:
    -- Other Tree Spell (was: 3, with "2 fires by itself" in the ruled order)
    local left = {}
    for _, it in ipairs((NS.UI.ddDrawn or {}).ncLeftOut or {}) do left[#left + 1] = it.name end
    check("14.14: the fold's count is the names it shows (1); the 2 that fire by themselves left out",
        nf and nf.count == 1 and #left == 2, (nf and nf.count) .. " / " .. table.concat(left, ", "))
    -- REWRITTEN (owner, Dec 26, after 5b0e1b9): the summary's labels are
    -- nouns (was '1 you don't have it', the row's tag)
    check("14.14: its line is '1 you don't have', no 'fires by itself'",
        nf and nf.summary == "1 you don't have", nf and nf.summary)
    NS.T.SetFold("dd.exec.notcompared", true)
    t = draw("EXECUTION")
    local _, nOpen = t:gsub(tfName:gsub("%p", "%%%0"), "")
    check("14.14 open: Twin Flame is no row on the tab (its note in the \"?\" names it)", nOpen == 0, nOpen)
    -- UPDATED (Deep dive cleanup): the note is the fold's section's "?",
    -- word for word
    local hh = {}
    for _, s in ipairs((NS.UI.ddDrawn or {}).sections or {}) do for _, l in ipairs(s.help or {}) do hh[#hh + 1] = l end end
    check("14.14 open: the note text is unchanged, in the fold's \"?\"",
        table.concat(hh, "\n"):find("1 ability in top players' logs was not something a player casts (procs and spawned effects"
            .. " the log counts anyway), so it is excluded: ", 1, true) ~= nil)
    undo()
    HindsightCharDB.folds = nil
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

print(failed == 0 and "harness_folds: PASS" or ("harness_folds: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
