-- harness_execution.lua
--
-- PHASE C: THE EXECUTION TAB, GROUPED (2026-09-30).
--
-- Twenty rows sorted by cast count put the one that matters among
-- per-fight cooldowns, taunts and rows with no field range, all alike.
-- Rows are grouped, in this order:
--   WORTH A LOOK                   the rows that are findings
--   ABOVE THE FIELD                more than nine in ten players
--   IN LINE
--   COOLDOWNS · USES THIS PULL     (1.10.2; BELOW THEIR RANGE: harness_ratestruth)
--   SITUATIONAL · DEPENDS ON THE FIGHT  interrupts, taunts, movement
--   NO RANGE · TOO FEW PLAYERS     "median only"
-- Two rows sharing a name (Gift of the Ox: 124503 and 124506) are told
-- apart by id, never merged - in the key scene one is above the field
-- and the other is the finding.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
local M = S.M
NS.Print = function() end
-- UPDATED (Deep dive cleanup, Dec 26): Deep dive's folds are dd.exec.*;
-- "Depends on the fight" is part of "Not compared, and why". Opening an
-- old fold here opens the one that now holds its rows.
do
    local realSetFold = NS.T.SetFold
    local NEW = { ["exec.inside"] = "dd.exec.inside", ["exec.fight"] = "dd.exec.notcompared",
                  ["exec.notcompared"] = "dd.exec.notcompared", ["exec.above"] = "dd.exec.above" }
    NS.T.SetFold = function(k, v, ...)
        realSetFold(k, v, ...)
        if NEW[k] then realSetFold(NEW[k], v, ...) end
    end
    -- the above fold, open as the old open group was
    realSetFold("dd.exec.above", true)
end
-- Deep dive's record of the page (UI.ddDrawn): its sections, folds, "?"
local function DDR() return NS.UI.ddDrawn or { sections = {}, folds = {} } end
local function ddFold(key)
    for _, f in ipairs(DDR().folds or {}) do if f.key == key then return f end end
end
local function ddSection(q)
    for _, s in ipairs(DDR().sections or {}) do if s.question == q then return s end end
end
local function ddHelp()
    local t = {}
    for _, s in ipairs(DDR().sections or {}) do
        for _, l in ipairs(s.help or {}) do t[#t + 1] = (tostring(l):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    end
    return "\n" .. table.concat(t, "\n") .. "\n"
end
local function ddGroups()
    local g = {}
    for _, r in ipairs((NS.UI.execDrawn or {}).rows or {}) do g[r.id] = r.group end
    return g
end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

print("the grouping rule")
local G = NS.UI.GroupRateRows
check("GroupRateRows is reachable", type(G) == "function")
if type(G) == "function" then
    local rows = {
        { id = 1, name = "In Line",  mine = 9, theirs = 9, p10 = 7, p90 = 11, n = 20, band = "within" },
        { id = 2, name = "Flagged",  mine = 5, theirs = 11, p10 = 9, p90 = 13, n = 20, band = "below" },
        { id = 3, name = "Above",    mine = 20, theirs = 11, p10 = 9, p90 = 13, n = 20, band = "above" },
        { id = 4, name = "Cooldown", mine = 1, theirs = 1, perFight = true, mineUses = 3, p10 = 1, p90 = 2, n = 20 },
        { id = 5, name = "Taunt",    mine = 2, theirs = 2, kind = "situational" },
        { id = 6, name = "No Range", mine = 1, theirs = 1 },
    }
    local entries = G(rows, { [2] = true })
    local order, where, cur = {}, {}, nil
    for _, e in ipairs(entries) do
        if e.header then order[#order + 1] = e.header; cur = e.header
        else where[e.rr.name] = cur end
    end
    -- 1.10.2: the cooldown group reads "USES THIS PULL" - its numbers are
    -- top players' rate over a pull this long, not per fight (AE11).
    -- [A 1.10.3] ruling A4: below and above first and open, then the
    -- folds in the ruled order. WORTH A LOOK is retired: a finding's row
    -- keeps its group, and the lead card names it (ruling 1.4).
    -- [A 1.10.3 fix2, D1] judge-plan section 13: the inside group's title
    -- is now "Inside their range, or within one cast of it", word for word
    -- [A 1.10.4] 14.3: the Cooldowns group is retired; a per-fight row
    -- inside its range is in the Inside group, after the per-minute rows
    check("the groups, in order", table.concat(order, "|") == table.concat({
        "Below their range", "Above their range", "Inside their range, or within one cast of it",
        "Depends on the fight", "No range" }, "|"),
        table.concat(order, "|"))
    check("a finding is worth a look", where["Flagged"] == "Below their range")
    check("above their range", where["Above"] == "Above their range")
    check("in line", where["In Line"] == "Inside their range, or within one cast of it")   -- D1 title
    check("a per-fight cooldown inside its range is inside (14.3)",
        where["Cooldown"] == "Inside their range, or within one cast of it")
    check("a taunt is situational", where["Taunt"] == "Depends on the fight")
    check("no range", where["No Range"] == "No range")
    local empty = G({ rows[1] }, {})
    local heads = 0
    for _, e in ipairs(empty) do if e.header then heads = heads + 1 end end
    check("an empty group draws no header", heads == 1, heads)
end

print("the tab, drawn")
do
    -- Gift of the Ox is cast as 124503 and 124506 (the Brewmaster
    -- reference); the client names both "Gift of the Ox", the stub does not.
    local realCS = _G.C_Spell
    local cs = {}
    for k, v in pairs(realCS or {}) do cs[k] = v end
    cs.GetSpellName = function(id)
        local n = ({ [124503] = "Gift of the Ox", [124506] = "Gift of the Ox" })[tonumber(id)]
        return n or (realCS and realCS.GetSpellName and realCS.GetSpellName(id))
    end
    M.set("C_Spell", cs)
    -- UPDATED (owner's review of cd1916b): a row below that Focus doesn't
    -- count for this role is in the fold "Also below, not counted for your
    -- role", one click away; it is opened so the rows are drawn
    NS.T.SetFold("dd.exec.alsoBelow", true)
    NS.DemoToggle("tank key")
    if NS.InvalidateDiff then NS.InvalidateDiff("names") end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "EXECUTION"
    local ok = pcall(NS.RefreshInner)
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
    end
    t = "\n" .. table.concat(t, "\n") .. "\n"
    check("the tab draws", ok)
    -- [A 1.10.3] ruling A4 and 1.4: WORTH A LOOK is retired. One lead card
    -- comes first, and the row it names keeps its group ("rows keep their
    -- groups"). Same intent: the finding is what the tab leads with.
    -- UPDATED (Deep dive cleanup, Dec 26): no lead card; the page is the
    -- brief's sections, in order, each titled by its question. A tank's
    -- page: cooldowns, mitigation, casting, gaps
    local Q, order = NS.UI.DD_Q, {}
    for _, s in ipairs(DDR().sections or {}) do order[#order + 1] = s.question end
    check("the sections lead, in order", table.concat(order, "|")
        == table.concat({ Q.cooldowns, Q.mitigation, Q.casting, Q.gaps }, "|"), table.concat(order, "|"))
    local goxA = t:find("Gift of the Ox \194\183 id 124503", 1, true)
    local goxB = t:find("Gift of the Ox \194\183 id 124506", 1, true)
    check("two rows sharing a name are told apart by id", goxA ~= nil and goxB ~= nil)
    check("a name nobody shares carries no id",
        not t:find("\194\183 id %d+\n.-Keg Smash \194\183 id"))
    NS.DemoOff()
    M.set("C_Spell", realCS)
end

print("when it slipped")
-- For each flagged ability: when in the pull it slipped - its longest gap,
-- the pull's start and end counted - drawn as a strip of your casts with
-- the gap shaded, and said in one sentence against the field's rate.
do
    local LG = NS.UI.LongestGap
    check("LongestGap is reachable", type(LG) == "function")
    if type(LG) == "function" then
        local a, b = LG({ 10, 20, 150 }, 247)
        check("the longest gap is found", a == 20 and b == 150, tostring(a) .. "-" .. tostring(b))
        a, b = LG({ 10, 20, 30 }, 247)
        check("the end of the pull counts", a == 30 and b == 247, tostring(a) .. "-" .. tostring(b))
        a, b = LG({}, 247)
        check("no casts at all is the whole pull", a == 0 and b == 247)
    end
    NS.DemoToggle("tank")
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "EXECUTION"
    pcall(NS.RefreshInner)
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
    end
    t = "\n" .. table.concat(t, "\n") .. "\n"
    -- [A 1.10.4] 14.21(1): the strip is the lead row's, only under E1 to
    -- E3, and the header reads "WHEN YOU CAST IT"; the old tails are gone
    local flagged = {}
    local sumW = NS.ExecutionSummary()
    local lt = sumW.lead and sumW.lead.template
    if sumW.lead and sumW.lead.row and (lt == "E1" or lt == "E2" or lt == "E3") then
        flagged[1] = { spellID = sumW.lead.row.id }
    end
    -- RETIRED (Deep dive cleanup, Dec 26): WHEN YOU CAST IT left the page
    -- (the brief's Casting page has no per-spell strip). Checked instead:
    -- it is drawn nowhere, under any lead. NS.UI.LongestGap stays checked.
    flagged = {}
    check("WHEN YOU CAST IT is drawn nowhere on Deep dive",
        not t:find("WHEN YOU CAST IT", 1, true) and not t:find("WHEN IT SLIPPED", 1, true), tostring(lt))
    local strips = {}
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.hindsightWhy then strips[#strips + 1] = w.hindsightWhy end
    end
    check("no strip for any ability", #strips == 0, #strips)
    local lp = HindsightCharDB.lastPull
    local okTicks, okGap = true, true
    for _, st in ipairs(strips) do
        local times = {}
        for i, id in ipairs(lp.castID or {}) do
            if ((NS.Canon and NS.Canon(id)) or id) == st.spellID then times[#times + 1] = lp.castAt[i] end
        end
        if st.ticks ~= #times then okTicks = false end
        local a, b = LG(times, st.duration)
        if st.gapFrom ~= a or st.gapTo ~= b then okGap = false end
    end
    check("a tick for every cast of that ability", okTicks)
    check("the shaded gap is the longest one", okGap)
    check("no second-clock tail anywhere",
        not t:find("Top players cast it every", 1, true) and not t:find("times a fight", 1, true))
    NS.activeTab = "BUILD"
    pcall(NS.RefreshInner)
    local stray = 0
    for _, w in ipairs(S.widgets) do if w.__shown and w.hindsightWhy then stray = stray + 1 end end
    check("the strips are gone on another tab", stray == 0, stray)
    NS.DemoOff()
end

print("the tank view")
-- Mitigation uptime and self-healing were computed for every tank pull and
-- drawn nowhere: a Brewmaster got the damage-dealer layout. Tanks now get
-- MITIGATION and SELF-HEALING cards; a damage dealer gets neither.
do
    local function execText(scene)
        NS.DemoToggle(scene)
        if NS.InvalidateDiff then NS.InvalidateDiff("tank") end
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "EXECUTION"
        pcall(NS.RefreshInner)
        local t = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        local rot = NS.RotationDiff() or {}
        local okB, board = pcall(NS.CoachBoard)
        local rec = { sections = DDR().sections, mit = ddSection(NS.UI.DD_Q.mitigation), board = okB and board or nil }
        NS.DemoOff()
        return "\n" .. table.concat(t, "\n") .. "\n", rot, rec
    end
    -- UPDATED (Deep dive cleanup, Dec 26): THE EVIDENCE cards (MITIGATION,
    -- SELF-HEALING, CAST VOLUME) left the page. A tank's mitigation is
    -- section 2, "Is your mitigation up?", with the press rows and uptime
    -- Quick Wins shows (NS.CoachBoard's block 1): its answer is the block's
    -- own sentence, and each uptime row is drawn with the block's figures.
    local tk, rot, rec = execText("tank")
    local sc = rot.scores or {}
    check("the tank pull is scored for mitigation (fixture sanity)",
        sc.mitigation ~= nil, sc.mitigation and sc.mitigation.mine)
    local mitB = rec.board and rec.board.blocks and rec.board.blocks[1]
    check("a tank's 'Is your mitigation up?' section", rec.mit ~= nil and rec.mit.n == 2, rec.mit and rec.mit.n)
    local said = mitB and NS.CoachRichText((mitB.why or mitB.line)) or nil
    check("its answer is Quick Wins' own sentence", rec.mit and said and rec.mit.answer == said,
        rec.mit and rec.mit.answer)
    local upOk = true
    for _, r in ipairs((mitB and mitB.rows) or {}) do
        if r.uptime then
            local found = false
            for _, w in ipairs(S.widgets) do
                local u = w.hindsightUptime
                if u and u.id == r.id and u.mine == r.mine and u.typical == r.typical then found = true end
            end
            if not found then upOk = false end
        end
    end
    check("every uptime row is drawn with Quick Wins' figures", upOk)
    local tkk, _, reck = execText("tank key")
    check("the tank's key has it too", reck.mit ~= nil)
    -- MEASUREMENTS, NOT GRADES (2026-10-01): "86% · High alignment" sat
    -- beside "99% reference". Under the number, what it measures; below,
    -- the reference; no evaluative word.
    check("no card grades itself", not tk:find("alignment", 1, true)
        and not tkk:find("alignment", 1, true))
    -- RETIRED with the cards: "uptime on your weakest mitigation", the
    -- card's bar and CAST VOLUME. Still checked: no evidence card is drawn,
    -- and nothing says WORKLOAD
    local cards = 0
    for _, c in ipairs(NS.UI.content.cards or {}) do if c.__shown then cards = cards + 1 end end
    check("no evidence card on the page", not tk:find("\nMITIGATION\n", 1, true)
        and not tk:find("\nSELF-HEALING\n", 1, true) and not tkk:find("\nCAST VOLUME\n", 1, true), cards)
    check("nothing says WORKLOAD", not tkk:find("WORKLOAD", 1, true))
    -- Damage taken per second: context, not a verdict - one line.
    local tc = rot.tankContext or {}
    check("the tank pull has damage-taken context (fixture sanity)", tc.dtps and tc.refDtps)
    if tc.dtps and tc.refDtps then
        -- UPDATED (Deep dive cleanup): one line in section 2, in the page's
        -- unit ("559K a second"); the figures are unchanged
        local mineK = string.format("%dK", math.floor(tc.dtps / 1000 + 0.5))
        local refK = string.format("%dK", math.floor(tc.refDtps / 1000 + 0.5))
        check("damage taken is said, yours and the reference tanks'",
            tk:find("Damage taken " .. mineK .. " a second \194\183 the reference tanks took " .. refK, 1, true) ~= nil,
            mineK .. " / " .. refK)
    end
    local dps = execText("dps")
    check("a damage dealer gets no damage-taken line", not dps:find("reference tanks took", 1, true))
    local _, _, recd = execText("dps")
    check("a damage dealer gets no mitigation section", recd.mit == nil and not dps:find("\nMITIGATION\n", 1, true)
        and not dps:find("\nSELF-HEALING\n", 1, true))
end

print("in line still shows the evidence")
-- The healer's dungeon scene drew "Nothing meaningfully different" and no
-- table: being in line left nothing to look at. The table lists every
-- ability, the line sits above it, and no toggle offers an empty view.
do
    NS.DemoToggle("healer key")
    if NS.InvalidateDiff then NS.InvalidateDiff("nodiff") end
    local rot = NS.RotationDiff() or {}
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "EXECUTION"
    pcall(NS.RefreshInner)
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
    end
    t = "\n" .. table.concat(t, "\n") .. "\n"
    check("the scene has nothing different (fixture sanity)",
        rot.ratesClean == true and #(rot.ratesAll or {}) > 0, #(rot.ratesAll or {}))
    -- [A 1.10.4] 14.2: the SPELL MIX card is retired; the lead card says
    -- so (E4), and nothing says "Nothing meaningfully different"
    -- (this scene has no kept deviation, but rows a whole cast above: the
    -- lead says the counts, E5, and no card says "nothing")
    -- UPDATED (Deep dive cleanup): no lead card; section 2's answer says
    -- so, and the rows are still listed, in the above and inside folds,
    -- their counts the summary's
    local sum = NS.ExecutionSummary()
    local sec = ddSection(NS.UI.DD_Q.casting)
    check("it says so", sec and sec.answer == "No spell is below top players' range."
        and not t:find("Nothing meaningfully different", 1, true), sec and sec.answer)
    local fa, fi = ddFold("dd.exec.above"), ddFold("dd.exec.inside")
    local groups = (fa and fa.count or 0) + (fi and fi.count or 0)
    check("and still lists the abilities, grouped", groups > 0 and groups == (sum.above or 0) + (sum.inside or 0)
        and (fa == nil) == ((sum.above or 0) == 0), groups)
    check("with no toggle to an empty view", not t:find("show only differences", 1, true))
    NS.DemoOff()
end

print("a key's casting strip tells travel from downtime")
-- Every gap over 2s was red, including walking between packs - the
-- caption admitted it afterwards. Out-of-combat stretches are recorded in
-- a key (p.ooc); a gap that is mostly out of combat is grey, the rest red.
do
    NS.DemoToggle("tank key")
    if NS.InvalidateDiff then NS.InvalidateDiff("ooc") end
    local rot = NS.RotationDiff() or {}
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "EXECUTION"
    pcall(NS.RefreshInner)
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
    end
    t = table.concat(t, "\n")
    check("the key pull carries its out-of-combat stretches (fixture sanity)",
        rot.ooc and #rot.ooc == 3, rot.ooc and #rot.ooc)
    local travel, combat = 0, 0
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.hindsightGap == "travel" then travel = travel + 1 end
        if w.__shown and w.hindsightGap == "combat" then combat = combat + 1 end
    end
    -- RETIRED (Deep dive cleanup, Dec 26): the gap strip is "Do you stop
    -- casting?", which compares raid bosses only (Focus's gap check); a key
    -- draws no strip, so no travel segments and no colour caption. Checked:
    -- none is drawn, and the section says why
    local gs = ddSection(NS.UI.DD_Q.gaps)
    check("a key draws no gap strip, travel or combat", travel == 0 and combat == 0, travel .. "/" .. combat)
    check("and says gaps are compared on raid bosses", gs and gs.answer ~= nil and gs.answer ~= "", gs and gs.answer)
    -- Pooled bars are reused: the strip's gap segments must not survive
    -- a reset, or a raid pull after a key shows the key's marks on
    -- whatever bar is handed out next (seen on a refreshed DemoData).
    NS.activeTab = "BUILD"
    pcall(NS.RefreshInner)
    local left = 0
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.hindsightGap then left = left + 1 end
    end
    check("no gap segment outlives its strip", left == 0, left)
    NS.activeTab = "EXECUTION"
    NS.DemoToggle("tank")
    pcall(NS.RefreshInner)
    local rt = 0
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.hindsightGap == "travel" then rt = rt + 1 end
    end
    check("a raid pull has no travel", rt == 0, rt)
    NS.DemoOff()
end

print("the S2 pair says it has no comparison (fix1 item 3, rule 3)")
-- "Typical gap between casts · 0.15s" and "Gaps over 2s in 213s · 1"
-- stated no comparison and no reason. One muted line under the pair.
do
    local S2NOTE = "Your own pull only: top players' logs give no figure for these."
    for _, scene in ipairs({ "dps", "tank" }) do
        NS.DemoToggle(scene)
        if NS.InvalidateDiff then NS.InvalidateDiff("s2") end
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "EXECUTION"
        pcall(NS.RefreshInner)
        local typical, gaps, note
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                local t = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
                if t == "Typical gap between casts" then typical = w end
                if t:find("^Gaps over 2s in") then gaps = w end
                if t == S2NOTE then note = w end
            end
        end
        -- RETIRED (Deep dive cleanup, Dec 26): CASTING PATTERN's pair
        -- ("Typical gap between casts", "Gaps over 2s in ...") left the page
        -- with its caption. Checked: neither the pair nor its line is drawn
        check(scene .. ": no pair, and no line for it", typical == nil and gaps == nil and note == nil)
        NS.DemoOff()
    end
    NS.DemoToggle("healer")
    if NS.InvalidateDiff then NS.InvalidateDiff("s2h") end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "EXECUTION"
    pcall(NS.RefreshInner)
    local stray = false
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and (w.__text or ""):find("Your own pull only", 1, true) then stray = true end
    end
    check("healer: no S2 pair, so no line for it", not stray)
    NS.DemoOff()
end

-- fix1 items 6, 7, 8 (judge §3c, J3, J4). Shared pieces.
local function plainT(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function drawWith(scene, patch)
    NS.DemoToggle(scene)
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        patch(c)
        return c, w
    end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if NS.InvalidateDiff then NS.InvalidateDiff("fix1") end
    NS.activeTab = "EXECUTION"
    local ok, err = pcall(NS.RefreshInner)
    if not ok then print("  draw error: " .. tostring(err)) end
    local list = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then list[#list + 1] = plainT(w.__text) end
    end
    NS.RotationDiff = rd
    NS.DemoOff()
    return list
end
-- Draw order of the rate rows: the group each named row sits under.
local function groupsOf(list)
    local where, n, cur = {}, {}, nil
    for _, t in ipairs(list) do
        -- [A 1.10.3] the groups are titled by UI.EXEC_GROUP_TITLE (ruling A4)
        local g, k
        for _, title in pairs(NS.UI.EXEC_GROUP_TITLE or {}) do
            local kk = t:match("^" .. title:gsub("%p", "%%%0") .. " \194\183 (%d+)$")
            if kk then g, k = title, kk end
        end
        if g then cur = g; n[g] = tonumber(k)
        elseif cur and not where[t] then where[t] = cur end
    end
    return where, n
end

print("an identity row is not compared (fix1 item 6, J4)")
do
    local G = NS.UI.GroupRateRows
    local entries = G({
        { id = 7, name = "Earthquake", mine = 0.2, theirs = 1.3, p10 = 0.8, p90 = 1.9, n = 20, band = "below", identity = true },
        { id = 8, name = "Low", mine = 0.2, theirs = 1.3, p10 = 0.8, p90 = 1.9, n = 20, band = "below" },
    }, {})
    local where, cur = {}, nil
    for _, e in ipairs(entries) do
        if e.header then cur = e.header else where[e.rr.name] = cur end
    end
    -- [A 1.10.3] ruling 5: NOT MATCHED is its own named group, inside the
    -- "Not compared, and why" fold, and its header never says "too few"
    check("an identity row with a range goes to the no-range group",
        where["Earthquake"] == "Not matched", where["Earthquake"])
    check("the ordinary row below its range stays BELOW", where["Low"] == "Below their range", where["Low"])

    -- RotationDiff: 201 is compared AND in an identity pair; 301 is not in
    -- the spellbook (otherTree) AND in an identity pair.
    S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
    local realCS = _G.C_Spell
    local names = { [101] = "Alpha", [201] = "Earthquake", [301] = "Quake Shard", [404] = "Earthshock",
                    [405] = "Shardshock", [501] = "Dream Breath", [502] = "Dream Breath", [601] = "Other Tree" }
    local cs = {}
    for k, v in pairs(realCS or {}) do cs[k] = v end
    cs.GetSpellName = function(id) return names[tonumber(id)] or (realCS and realCS.GetSpellName and realCS.GetSpellName(id)) end
    M.set("C_Spell", cs)
    local unpressable = { [301] = true, [502] = true, [601] = true }
    M.set("IsPlayerSpell", function(id) return not unpressable[tonumber(id)] end)
    M.set("IsSpellKnown", function(id) return not unpressable[tonumber(id)] end)
    M.set("IsSpellKnownOrOverridesKnown", function() return false end)
    NS.SpecKeyOverride = "Shaman:Elemental"
    local prof = {
        runSeconds = 300,
        cpm = { ["101"] = 20, ["201"] = 6, ["301"] = 3, ["501"] = 4, ["502"] = 2, ["601"] = 2.5 },
        cpmDist = { ["101"] = { 18, 19, 20, 21, 22, 1, 20 }, ["201"] = { 5, 5.5, 6, 6.5, 7, 0.3, 20 },
                    ["501"] = { 3.5, 3.8, 4, 4.2, 4.5, 0.2, 20 } },
    }
    local pull = { kind = "boss", label = "Fixture", specKey = "Shaman:Elemental", identity = 2,
                   events = 100, duration = 120, activeDuration = 120,
                   counts = { [101] = 40, [201] = 0, [404] = 12, [501] = 8 }, seq = {} }
    local realHP, realSP, realIM = NS.HeroProfile, NS.SelectedPull, NS.IdentityMismatches
    NS.HeroProfile = function() return prof, "Shaman:Elemental", { mode = "unsegmented" } end
    NS.SelectedPull = function() return pull end
    NS.IdentityMismatches = function() return { { referenceID = 201, observedID = 404 }, { referenceID = 301, observedID = 405 } } end
    if NS.InvalidateDiff then NS.InvalidateDiff("fix1-ident") end
    local ok, out = pcall(NS.RotationDiff)
    check("the diff runs", ok and type(out) == "table", out)
    out = (ok and type(out) == "table") and out or {}
    local row201
    for _, r in ipairs(out.ratesAll or {}) do if r.id == 201 then row201 = r end end
    check("the compared row of an identity id is drawn (fixture sanity)", row201 ~= nil)
    check("it carries identity = true", row201 and row201.identity == true, row201 and tostring(row201.identity))
    local kept = false
    for _, r in ipairs(out.rates or {}) do if r.id == 201 then kept = true end end
    check("and is never a finding (0 against 6, far outside the range)", not kept)
    local inOther, other601 = false, false
    for _, r in ipairs(out.otherTree or {}) do
        if r.id == 301 then inOther = true end
        if r.id == 601 then other601 = true end
    end
    check("an identity id is not also listed as the other hero tree", not inOther)
    check("an id in no identity pair still is (fixture sanity)", other601)

    print("a same-name sibling is accounted for (fix1 item 7)")
    local sn = out.sameName or {}
    check("the dropped sibling is recorded against the compared id", sn[502] == 501, tostring(sn[502]))
    local row501, row502, other502 = false, false, false
    for _, r in ipairs(out.ratesAll or {}) do
        if r.id == 501 then row501 = true end
        if r.id == 502 then row502 = true end
    end
    for _, r in ipairs(out.otherTree or {}) do if r.id == 502 then other502 = true end end
    check("the compared id is a rate row (fixture sanity)", row501)
    check("the sibling is drawn nowhere", not row502 and not other502)
    check("an id with its own name is not in sameName", sn[601] == nil and sn[301] == nil)

    NS.HeroProfile, NS.SelectedPull, NS.IdentityMismatches, NS.SpecKeyOverride = realHP, realSP, realIM, nil
    M.set("C_Spell", realCS)
    M.set("IsPlayerSpell", function() return true end)
    M.set("IsSpellKnown", function() return true end)
    if NS.InvalidateDiff then NS.InvalidateDiff("fix1-ident-off") end
end

print("the headline is true to its groups (fix1 items 6 and 8, J3)")
do
    local rr = {
        { id = 101, name = "Alpha", mine = 9, theirs = 9, p10 = 7, p50 = 9, p90 = 11, n = 20, band = "within", kind = "typical" },
        { id = 102, name = "Beta", mine = 6, theirs = 9, p10 = 7, p50 = 9, p90 = 11, n = 20, band = "below", kind = "typical" },
        { id = 103, name = "Gamma", mine = 12, theirs = 9, p10 = 7, p50 = 9, p90 = 11, n = 20, band = "above", kind = "typical" },
        -- a cooldown below its range: drawn under COOLDOWNS, not BELOW
        { id = 104, name = "Cooldown", mine = 0.2, theirs = 0.6, p10 = 0.5, p50 = 0.6, p90 = 0.8, n = 20, band = "below",
          perFight = true, mineUses = 0, theirUses = 1.2, kind = "typical" },
        -- an identity row with a range: drawn "not matched", never BELOW
        { id = 105, name = "Earthquake", mine = 0.2, theirs = 1.3, p10 = 0.8, p50 = 1.3, p90 = 1.9, n = 20, band = "below",
          identity = true, kind = "typical" },
        { id = 106, name = "Taunt", mine = 0.1, theirs = 1.3, p10 = 0.8, p50 = 1.3, p90 = 1.9, n = 20, band = "below",
          kind = "situational" },
    }
    -- [A 1.10.3] castSamples = 20: the dps demo's bucket has 5 cast logs,
    -- which ruling 1.3 E9 makes "Too few logs to say" (not compared), and
    -- this fixture is about a compared pull. shortWindow cleared with
    -- warnShort (the guard's flag since A1). The "not compared, and why"
    -- fold is opened: the identity row is drawn there (ruling 5).
    NS.T.SetFold("exec.notcompared", true)
    NS.T.SetFold("exec.inside", true)     -- UPDATED: the inside rows are a fold on Deep dive
    NS.T.SetFold("dd.exec.alsoBelow", true)   -- UPDATED (review of cd1916b): below rows Focus doesn't count
    local list = drawWith("dps", function(c) c.rates = {}; c.ratesAll = rr; c.ratesClean = true
        c.castSamples = 20; c.shortWindow = nil
        c.warnShort, c.allOver, c.otherBuild = nil, nil, nil end)
    -- UPDATED (Deep dive cleanup, Dec 26): the counts line left the page.
    -- The counts are section 2's answer (below), the above fold's and the
    -- inside fold's; each must equal the rows drawn under it.
    local sec = ddSection(NS.UI.DD_Q.casting)
    local head = sec and sec.answer
    local gg = ddGroups()
    local NAMES = { [101] = "Alpha", [102] = "Beta", [103] = "Gamma", [104] = "Cooldown", [105] = "Earthquake", [106] = "Taunt" }
    local where, n = {}, {}
    local TT0 = NS.UI.EXEC_GROUP_TITLE or {}
    for id, g in pairs(gg) do
        if NAMES[id] then where[NAMES[id]] = TT0[g]; n[TT0[g]] = (n[TT0[g]] or 0) + 1 end
    end
    check("a headline is drawn (fixture sanity)", head ~= nil, head)
    local TT = NS.UI.EXEC_GROUP_TITLE or {}
    check("Earthquake (identity) is not under BELOW, IN LINE or ABOVE",
        where["Earthquake"] ~= TT.below and where["Earthquake"] ~= TT.inside
        and where["Earthquake"] ~= TT.above, where["Earthquake"])
    check("Earthquake draws 'not matched'", (function()
        for i, t in ipairs(list) do if t == "Earthquake" and list[i + 2] == "not matched" then return true end end
        return false end)())
    local hb = head and tonumber(head:match("^(%d+) spells? below"))
    local hi = ddFold("dd.exec.inside") and ddFold("dd.exec.inside").count
    local ha = ddFold("dd.exec.above") and ddFold("dd.exec.above").count or 0
    -- REWRITTEN (owner's review of cd1916b): the answer counts the below
    -- rows Focus counts for the role; the rest are the fold "Also below,
    -- not counted for your role". Together they are the BELOW group's n
    local hx = ddFold("dd.exec.alsoBelow") and ddFold("dd.exec.alsoBelow").count or 0
    check("headline 'below' + the 'Also below' fold = the BELOW group's n", hb ~= nil and hb + hx == (n[TT.below] or 0),
        tostring(hb) .. " + " .. tostring(hx) .. " vs " .. tostring(n[TT.below]))
    check("headline 'inside' = the IN LINE group's n", hi ~= nil and hi == (n[TT.inside] or 0),
        tostring(hi) .. " vs " .. tostring(n[TT.inside]))
    check("headline 'above' = the ABOVE group's n", ha ~= nil and ha == (n[TT.above] or 0),
        tostring(ha) .. " vs " .. tostring(n[TT.above]))
    -- [A 1.10.3] the cooldown is a whole use below (its band says so), and
    -- ruling A4 / E3 draw it with the rows outside the range: 2 below.
    -- REWRITTEN (owner's review of cd1916b): Focus counts per-minute rows
    -- only, so the answer reads 1 below (Beta) and the cooldown is the one
    -- row in "Also below, not counted for your role"
    check("and reads 1 inside, 1 below + 1 also below, 1 above", hb == 1 and hx == 1 and hi == 1 and ha == 1,
        tostring(hb) .. "+" .. tostring(hx) .. "/" .. tostring(hi) .. "/" .. tostring(ha))
    check("the cooldown a whole use below is drawn under Below their range",
        where["Cooldown"] == TT.below, where["Cooldown"])
    -- all inside once the cooldown and identity rows are set aside
    -- [A 1.10.3] the identity row is never counted (fix1 item 6): with
    -- Alpha inside and the identity row the only one below, the line reads
    -- 0 below, and the lead is E4 over the 1 compared ability
    list = drawWith("dps", function(c) c.rates = {}; c.ratesAll = { rr[1], rr[5] }; c.ratesClean = true
        c.castSamples = 20; c.shortWindow = nil
        c.warnShort, c.allOver, c.otherBuild = nil, nil, nil end)
    -- UPDATED (Deep dive cleanup): the lead card is gone; the summary's
    -- lead is still E4, and the page says 0 below, no above fold, 1 inside
    sec = ddSection(NS.UI.DD_Q.casting)
    local fi2 = ddFold("dd.exec.inside")
    check("only identity rows outside: '0 below · 0 above · 1 inside'",
        sec and sec.answer == "No spell is below top players' range." and ddFold("dd.exec.above") == nil
        and fi2 and fi2.count == 1, sec and sec.answer)
    local s4 = NS.ExecutionSummaryOf({ rates = {}, ratesAll = { rr[1], rr[5] }, ratesClean = true, castSamples = 20,
        kind = "boss" })
    check("and the lead is E4 over the 1 compared ability", s4.lead and s4.lead.template == "E4"
        and s4.lead.text == "Nothing is outside top players' range on this pull. All 1 compared abilities are inside it.",
        s4.lead and s4.lead.text)
    NS.T.SetFold("exec.notcompared", false)
    NS.T.SetFold("exec.inside", false)
end

-- 1.10.3 fix2, D1 (judge-plan section 13): ONE MEANING FOR "OUTSIDE
-- THEIR RANGE". The owner's pull (screenshots 226f19b3, 275caacc): 7:12
-- counted, Dream Breath 2.77 against 2.58 to 2.75 was gold under "Above
-- their range" (a fifth of a cast over), Stasis 0.55 against 0.59 to 0.70
-- gold under "Below" (a third of a cast under), while Tip the Scales 4
-- against 2.0 to 3.7 was drawn white at the band's edge under Cooldowns.
-- A row is below or above only when it is a whole cast or use past the
-- band: (n + 1) / T < lo, (n - 1) / T > hi. Gold only in those groups,
-- every marker at its true position. Mutations that must fail:
-- ExecutionGroupOf back to r.band; T.RangeBar colouring by its own
-- lo/hi comparison; the cooldown clamp kept; the old sentence kept.
print("D1: one meaning for 'outside their range' (owner's 7:12 pull)")
do
    local T = NS.T
    local DB, ST, EC, TS = 355936, 370537, 364343, 370553
    local function rows()
        return {
            { id = DB, name = "Dream Breath", mine = 2.77, theirs = 2.69, p50 = 2.69, p10 = 2.58, p90 = 2.75,
              n = 20, band = "above", kind = "deviation", z = 3 },
            { id = ST, name = "Stasis", mine = 0.55, theirs = 0.64, p50 = 0.64, p10 = 0.59, p90 = 0.70,
              n = 20, band = "below", kind = "deviation", z = -3 },
            -- 8 casts in 7:12 against a band whose low end is 10.1 casts
            { id = EC, name = "Echo", mine = 8 / 7.2, theirs = 1.6, p50 = 1.6, p10 = 1.4, p90 = 1.9,
              n = 20, band = "below", kind = "deviation", z = -4 },
            { id = TS, name = "Tip the Scales", mine = 4 / 7.2, theirs = 0.4, p10 = 0.28, p90 = 0.51, n = 20,
              perFight = true, mineUses = 4, theirUses = 2.9, loUses = 2.0, hiUses = 3.7, band = "within" },
        }
    end
    local function patch(c)
        c.rates = {}; c.ratesAll = rows(); c.ratesClean = true
        c.castSamples = 20; c.window = 432; c.windowKind = "pull"; c.kind = "boss"
        c.difficultyID, c.refDifficultyID, c.refDifficulty = 16, 16, "Mythic"
        c.shortWindow, c.warnShort, c.allOver, c.otherBuild = nil, nil, nil, nil
        c.warnEncounter, c.belowMaxLevel = nil, nil
        c.scores = {}
    end
    NS.T.SetFold("exec.inside", true)
    -- the groups, from the one source
    local g = NS.ExecutionGroups((function() local c = {}; patch(c); return c end)())
    local gid = {}
    for k, list in pairs(g) do for _, r in ipairs(list) do gid[r.id] = k end end
    check("D1: Dream Breath 2.77 against 2.58 to 2.75 over 7:12 is inside (a fifth of a cast over)",
        gid[DB] == "inside", gid[DB])
    check("D1: Stasis 0.55 against 0.59 to 0.70 is inside (a third of a cast under)", gid[ST] == "inside", gid[ST])
    check("D1: a row 2 casts under the band is below", gid[EC] == "below", gid[EC])
    -- [A 1.10.4] 14.3: one inside; the cooldown is listed with the inside rows
    check("D1: a cooldown under a whole use past its band is inside (14.3)", gid[TS] == "inside", gid[TS])

    -- the drawn tab
    local list = drawWith("dps", patch)
    -- where each row was drawn, from the tab's own record (widget order
    -- is pool order, not draw order)
    local GT = NS.UI.EXEC_GROUP_TITLE or {}
    local where = {}
    for _, r in ipairs((NS.UI.execDrawn or {}).rows or {}) do
        local nm = (r.id == DB and "Dream Breath") or (r.id == ST and "Stasis") or (r.id == EC and "Echo")
            or (r.id == TS and "Tip the Scales")
        if nm then where[nm] = GT[r.group] end
    end
    local insideTitle = "Inside their range, or within one cast of it"
    local SENT = "A row counts as below or above only when it is at least one whole cast or use past"
        .. " top players' range. Closer than that, its mark can sit just outside the band; it stays"
        .. " white and is listed as inside."
    local nSent, oldSent, foldTitle, counts, aboveHead, legendLast = 0, false, nil, nil, nil, {}
    for i, t in ipairs(list) do
        if t == SENT then nSent = nSent + 1 end
        if t:find("A count can't be part of a use", 1, true) then oldSent = true end
        if t:find("^Inside their range") then foldTitle = t end
        if t:find("^%d+ below \194\183 %d+ above \194\183 %d+ inside$") then counts = i end
        if t:find("^Above their range") then aboveHead = t end
        if t == "you, a cast or more outside" then legendLast[#legendLast + 1] = t end
    end
    -- [A 1.10.4] 14.3: Tip the Scales is counted inside too (2 + 1)
    -- UPDATED (Deep dive cleanup): the fold is the brief's "Inside their
    -- range · N"; the one-cast rule is said in section 2's "?"
    -- REWRITTEN (owner, Dec 28): the title says the one-cast rule again,
    -- "Inside their range, or within one cast · N". The count is unchanged
    check("D1: the inside fold's title, word for word", foldTitle == "Inside their range, or within one cast \194\183 3", foldTitle)
    check("D1: Dream Breath is drawn under the inside fold, not under 'Above their range'",
        where["Dream Breath"] == insideTitle, where["Dream Breath"])
    -- UPDATED: an empty fold isn't drawn, so no "Above their range" at all
    check("D1: no 'Above their range' rows (0)", aboveHead == nil and ddFold("dd.exec.above") == nil, aboveHead)
    check("D1: Stasis is drawn under the inside fold", where["Stasis"] == insideTitle, where["Stasis"])
    check("D1: Echo is drawn under 'Below their range'", where["Echo"] == "Below their range", where["Echo"])
    -- UPDATED (Deep dive cleanup): the counts are the answer and the folds
    local sec = ddSection(NS.UI.DD_Q.casting)
    local fi = ddFold("dd.exec.inside")
    check("D1: the page reads 1 below, 0 above, 3 inside (14.3: the uses row counts)",
        sec and sec.answer == "1 spell below top players' range: Echo." and fi and fi.count == 3
        and ddFold("dd.exec.above") == nil, sec and sec.answer)
    -- the sentence is section 2's "?", once, and never on the page
    local _, nHelp = ddHelp():gsub(SENT:gsub("%p", "%%%0"), "")
    check("D1: the new sentence, word for word, once, in the \"?\"", nHelp == 1 and nSent == 0, nHelp .. "/" .. nSent)
    check("D1: the cooldown sentence is gone", not oldSent)
    -- the bars: one per compared row, plus the lead card's
    local bars = {}
    for _, w in ipairs(S.widgets) do
        if w.hsTag == "rangebar" and w.__shown then bars[#bars + 1] = w end
    end
    local function barOf(lo, inLead)
        for _, b in ipairs(bars) do
            if b.lo == lo and ((b.__parent and b.__parent.hsTag == "leadcard") == (inLead and true or false)) then
                return b
            end
        end
    end
    local function same(a, c) return a and c and math.abs(a[1] - c[1]) < 1e-6 and math.abs(a[2] - c[2]) < 1e-6
        and math.abs(a[3] - c[3]) < 1e-6 end
    local bDB, bST, bEC, bTS, bLead = barOf(2.58), barOf(0.59), barOf(1.4), barOf(2.0), barOf(1.4, true)
    check("D1: Dream Breath's marker is white", bDB and same(bDB.mark.__rgba, T.mine) and bDB.outside == false,
        bDB and tostring(bDB.outside))
    check("D1: Dream Breath's marker sits at its true place, right of the band",
        bDB and bDB.layout.markX + bDB.layout.markW / 2 > bDB.layout.bandX + bDB.layout.bandW,
        bDB and bDB.layout.markX)
    check("D1: Stasis's marker is white, left of the band", bST and same(bST.mark.__rgba, T.mine)
        and bST.layout.markX + bST.layout.markW / 2 < bST.layout.bandX, bST and bST.layout.markX)
    check("D1: the row 2 casts under is gold", bEC and same(bEC.mark.__rgba, T.gold), bEC and tostring(bEC.outside))
    check("D1: Tip the Scales (4 uses against 2.0 to 3.7) is white at its true place, past the band",
        bTS and same(bTS.mark.__rgba, T.mine)
        and bTS.layout.markX + bTS.layout.markW / 2 > bTS.layout.bandX + bTS.layout.bandW,
        bTS and bTS.layout.markX)
    -- RETIRED (Deep dive cleanup): no lead card, so no lead bar or legend
    check("D1: no lead card bar", bLead == nil)
    -- the legend, on the tab and on the lead card
    local nLeg, leadLeg = 0, nil
    for _, w in ipairs(S.widgets) do
        if w.hsTag == "rangelegend" and w.__shown then
            nLeg = nLeg + 1
            if w.__parent and w.__parent.hsTag == "leadcard" then leadLeg = w end
        end
    end
    local function lastTwo(lg)
        local it = lg and lg.items or {}
        local a, b = it[#it - 1], it[#it]
        return a and b and a.label == "you" and b.label == "you, a cast or more outside"
            and same(a.sw.__rgba, T.mine) and same(b.sw.__rgba, T.gold)
    end
    check("D1: legend's last two: 'you' (white) and 'you, a cast or more outside' (gold)",
        T.RANGE_LEGEND[#T.RANGE_LEGEND - 1] and T.RANGE_LEGEND[#T.RANGE_LEGEND - 1][2] == "you"
        and T.RANGE_LEGEND[#T.RANGE_LEGEND][2] == "you, a cast or more outside", #legendLast)
    check("D1: no lead card legend", leadLeg == nil)
    check("D1: no legend still says 'you, outside' or 'you, inside'",
        not table.concat(list, "\n"):find("you, outside", 1, true)
        and not table.concat(list, "\n"):find("you, inside", 1, true))
    -- the Overview's counts read the same summary
    local rd = NS.RotationDiff
    NS.DemoToggle("dps")
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        patch(c)
        return c, w
    end
    if NS.InvalidateDiff then NS.InvalidateDiff("d1") end
    local sum = NS.ExecutionSummary()
    NS.RotationDiff = rd
    NS.DemoOff()
    check("D1: NS.ExecutionSummary counts 1 below, 0 above, 3 inside (14.3)",
        sum.below == 1 and sum.above == 0 and sum.inside == 3, sum.below .. "/" .. sum.above .. "/" .. sum.inside)
    -- REMOVED (the cleanup, owner, Dec 27): "the Overview's Execution line
    -- reads ..." checked BY AREA's line, which went with NS.Areas; the
    -- counts it printed are the summary's, checked just above
    NS.T.SetFold("exec.inside", false)
end

-- [A 1.10.4] 14.1 (judge-plan section 14.1, BLOCKER): A ROW'S KIND DECIDES
-- ITS GROUP FIRST. Screenshot 08 drew five gold rows under "Below" and one
-- under "Above"; four of them were `contextual` or `variable`, which the
-- addon's own rules say are no finding either way. Contextual rows go to
-- "Depends on the fight", variable rows to "Top players vary too much"
-- inside "Not compared, and why"; only typical and deviation rows reach
-- the whole-cast test. Mutation that must fail: delete the contextual and
-- variable branches from NS.ExecutionGroupOf.
print("14.1 owner 11-20: a row's kind decides its group")
do
    local EC, LF, MB, OS, RV, ZE, DB = 364343, 361469, 1256581, 363916, 366155, 374227, 355936
    local NAME = { [EC] = "Echo", [LF] = "Living Flame", [MB] = "Merithra's Blessing", [OS] = "Obsidian Scales",
                   [RV] = "Reversion", [ZE] = "Zephyr", [DB] = "Dream Breath" }
    local W = 432        -- 7:12 counted
    local T7 = W / 60
    local function rows()
        return {
            { id = EC, name = "Echo", mine = 9.29, theirs = 12.8, p50 = 12.8, p10 = 11.4, p90 = 14.4, n = 20,
              band = "below", kind = "contextual", z = -4 },
            { id = LF, name = "Living Flame", mine = 0.69, theirs = 2.1, p50 = 2.1, p10 = 1.13, p90 = 3.38, n = 20,
              band = "below", kind = "contextual", z = -4 },
            { id = MB, name = "Merithra's Blessing", mine = 3.33, theirs = 3.9, p50 = 3.9, p10 = 3.56, p90 = 4.33,
              n = 20, band = "below", kind = "typical", z = -2 },
            { id = OS, name = "Obsidian Scales", mine = 2 / T7, theirs = 4.2 / T7, p10 = 3.4 / T7, p90 = 5.6 / T7, n = 20,
              perFight = true, mineUses = 2, theirUses = 4.2, loUses = 3.4, hiUses = 5.6, band = "below", kind = "typical" },
            { id = RV, name = "Reversion", mine = 0, theirs = 3.5 / T7, p10 = 2.1 / T7, p90 = 7.3 / T7, n = 20,
              perFight = true, mineUses = 0, theirUses = 3.5, loUses = 2.1, hiUses = 7.3, band = "below", kind = "variable" },
            { id = ZE, name = "Zephyr", mine = 3 / T7, theirs = 0.8 / T7, p10 = 0.7 / T7, p90 = 1.7 / T7, n = 20,
              perFight = true, mineUses = 3, theirUses = 0.8, loUses = 0.7, hiUses = 1.7, band = "above", kind = "variable" },
            { id = DB, name = "Dream Breath", mine = 2.7, theirs = 2.69, p50 = 2.69, p10 = 2.58, p90 = 2.75, n = 20,
              band = "within", kind = "typical" },
        }
    end
    local function patchWith(rowsFn)
        return function(c)
            c.rates = {}; c.ratesAll = rowsFn(); c.ratesClean = true
            c.castSamples = 20; c.window = W; c.windowKind = "pull"; c.kind = "boss"
            c.difficultyID, c.refDifficultyID, c.refDifficulty = 16, 16, "Mythic"
            c.shortWindow, c.warnShort, c.allOver, c.otherBuild = nil, nil, nil, nil
            c.warnEncounter, c.belowMaxLevel = nil, nil
            c.notDecisions, c.otherTree, c.refDropped, c.refDroppedIds = nil, nil, nil, nil
            c.identityMismatches, c.suspectedIdentity = nil, nil
            c.scores = {}
        end
    end
    local patch = patchWith(rows)
    local g = NS.ExecutionGroups((function() local c = {}; patch(c); return c end)())
    local gid = {}
    for k, list in pairs(g) do for _, r in ipairs(list) do gid[r.id] = k end end
    check("14.1: Echo (contextual) is under fight", gid[EC] == "fight", gid[EC])
    check("14.1: Living Flame (contextual) is under fight", gid[LF] == "fight", gid[LF])
    check("14.1: Reversion (variable) is under variable", gid[RV] == "variable", gid[RV])
    check("14.1: Zephyr (variable) is under variable", gid[ZE] == "variable", gid[ZE])
    check("14.1: Merithra's Blessing (typical, a whole cast under) is below", gid[MB] == "below", gid[MB])
    check("14.1: Obsidian Scales (typical, 2 uses against 3.4 to 5.6) is below", gid[OS] == "below", gid[OS])
    -- UPDATED Dec 23 (owner): "Count not known" joins "Not compared, and
    -- why", after "No range"; the ruled order is otherwise the same
    -- UPDATED Deep dive cleanup, addition A (owner): "timeline" (spells with
    -- their own cooldown-timeline row) ends the order and is drawn in no list
    check("14.1: GROUP_ORDER, as ruled", table.concat(NS.EXEC_GROUP_ORDER, ",")
        == "below,above,inside,fight,variable,notMatched,noRange,countUnknown,own,timeline", table.concat(NS.EXEC_GROUP_ORDER, ","))
    -- the summary
    local sum = NS.ExecutionSummaryOf((function() local c = {}; patch(c); return c end)())
    local E5 = "2 below top players' range, 0 above. I'm not singling one out on this pull."
    check("14.1: the lead is E5, '2 below ..., 0 above'", sum.lead and sum.lead.template == "E5"
        and sum.lead.text == E5, sum.lead and sum.lead.text)
    check("14.1: compared = below + above + inside (2 + 0 + 1)", sum.compared == 3, sum.compared)
    -- the drawn tab, every fold open
    NS.T.SetFold("exec.inside", true); NS.T.SetFold("exec.fight", true); NS.T.SetFold("exec.notcompared", true)
    NS.T.SetFold("dd.exec.alsoBelow", true)
    local list = drawWith("dps", patch)
    local counts, fightNote, varHead, varNote, foldDetail
    for _, t in ipairs(list) do
        if t:find("^%d+ below \194\183 %d+ above \194\183 %d+ inside$") then counts = t end
        if t == "How often top players cast these changes a lot from one boss to the next, so they are shown"
            .. " and not compared." then fightNote = t end
        if t:find("^Top players vary too much") then varHead = t end
        if t == "Top players' own figures for these are spread wider than their typical figure, so none of"
            .. " yours is called below or above their range." then varNote = t end
        if t:find("where top players vary too much", 1, true) then foldDetail = t end
    end
    -- UPDATED (Deep dive cleanup): the counts are section 2's answer and
    -- the folds; the lead card (E5, checked on the summary above) is gone
    local sec = ddSection(NS.UI.DD_Q.casting)
    local fi = ddFold("dd.exec.inside")
    -- REWRITTEN (owner's review of cd1916b): Deep dive's "below" is Focus's
    -- count: Merithra's Blessing. Obsidian Scales, counted in uses, is the
    -- fold "Also below, not counted for your role · 1". Still 2 below
    local fx = ddFold("dd.exec.alsoBelow")
    check("14.1: the page reads '1 below + 1 also below · 0 above · 1 inside'",
        sec and sec.answer == "1 spell below top players' range: Merithra's Blessing." and fx and fx.count == 1
        and fi and fi.count == 1 and ddFold("dd.exec.above") == nil, sec and sec.answer)
    check("14.1: no lead card draws E5", (function()
        for _, t in ipairs(list) do if t == E5 then return false end end return true end)())
    -- the fold's notes, word for word, are its section's "?"
    local h = ddHelp()
    fightNote = h:find("\nHow often top players cast these changes a lot from one boss to the next, so they are shown"
        .. " and not compared.\n", 1, true)
    varNote = h:find("\nTop players' own figures for these are spread wider than their typical figure, so none of"
        .. " yours is called below or above their range.\n", 1, true)
    local nVar = 0
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.hindsightNotCompared == "top players vary too much" then nVar = nVar + 1 end
    end
    varHead = (nVar > 0) and ("Top players vary too much \194\183 " .. nVar) or nil
    local nc = ddFold("dd.exec.notcompared")
    foldDetail = nc and nc.summary
    local dr = NS.UI.execDrawn or {}
    local gOf = {}
    for _, r in ipairs(dr.rows or {}) do gOf[r.id] = r.group end
    check("14.1: Echo and Living Flame are drawn under fight", gOf[EC] == "fight" and gOf[LF] == "fight",
        tostring(gOf[EC]) .. "/" .. tostring(gOf[LF]))
    check("14.1: Reversion and Zephyr are drawn under variable", gOf[RV] == "variable" and gOf[ZE] == "variable",
        tostring(gOf[RV]) .. "/" .. tostring(gOf[ZE]))
    check("14.1: the contextual-only explainer, word for word", fightNote ~= nil)
    -- UPDATED: no group head; two rows tagged "top players vary too much"
    check("14.1: two rows tagged 'top players vary too much'",
        varHead == "Top players vary too much \194\183 2", varHead)
    check("14.1: the variable note, word for word", varNote ~= nil)
    check("14.1: the fold's detail names '2 top players vary too much'",
        foldDetail and foldDetail:find("2 top players vary too much", 1, true) ~= nil, foldDetail)
    -- bars and gold: one bar per below/above/inside row, none for fight or
    -- variable; gold only on the two below rows
    local barIds, goldRows = {}, {}
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.hindsightRate then
            if w.hindsightBar then barIds[w.hindsightRate.id] = true end
            if w.hindsightRate.outside then goldRows[#goldRows + 1] = w.hindsightRate.id end
        end
    end
    check("14.1: no bar on a fight or variable row",
        not barIds[EC] and not barIds[LF] and not barIds[RV] and not barIds[ZE])
    check("14.1: bars on the below rows and the inside row", barIds[MB] and barIds[OS] and barIds[DB])
    table.sort(goldRows)
    check("14.1: no gold outside the two below rows", #goldRows == 2
        and ((goldRows[1] == OS and goldRows[2] == MB) or (goldRows[1] == MB and goldRows[2] == OS)),
        table.concat(goldRows, ","))
    local goldBars = 0
    for _, w in ipairs(S.widgets) do
        if w.hsTag == "rangebar" and w.__shown and w.outside
            and not (w.__parent and w.__parent.hsTag == "leadcard") then goldBars = goldBars + 1 end
    end
    check("14.1: two gold markers on the tab's bars", goldBars == 2, goldBars)
    -- the Overview reads the same summary
    local rd = NS.RotationDiff
    NS.DemoToggle("dps")
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        patch(c)
        return c, w
    end
    if NS.InvalidateDiff then NS.InvalidateDiff("14.1") end
    -- REWRITTEN (the cleanup, owner, Dec 27): BY AREA's line went with
    -- NS.Areas; its counts are read where it read them, the summary
    local sum14 = NS.ExecutionSummary()
    NS.RotationDiff = rd
    NS.DemoOff()
    check("14.1: the summary counts 2 below top players' range, 0 above",
        sum14 and sum14.state == "compared" and sum14.below == 2 and sum14.above == 0,
        sum14 and (tostring(sum14.below) .. "/" .. tostring(sum14.above)))

    -- E12: every row is fight or variable, with 20 cast logs
    -- UPDATED task 10c (owner): E12 is the title "Casting isn't compared on
    -- this pull", with its reason as the basis, as E6 to E8
    local E12_TITLE = "Casting isn't compared on this pull"
    local E12 = "None of its abilities has a top players' range."
    local function onlyFightVariable()
        local t = {}
        for _, r in ipairs(rows()) do
            if r.kind == "contextual" or r.kind == "variable" then t[#t + 1] = r end
        end
        return t
    end
    local patch12 = patchWith(onlyFightVariable)
    local s12 = NS.ExecutionSummaryOf((function() local c = {}; patch12(c); return c end)())
    check("14.1 E12: every row fight or variable, 20 logs: the lead is E12",
        s12.lead and s12.lead.template == "E12" and s12.lead.text == E12_TITLE and s12.lead.basis == E12,
        s12.lead and (tostring(s12.lead.text) .. " / " .. tostring(s12.lead.basis)))
    check("14.1 E12: the state is notCompared, with E12's sentence as the reason",
        s12.state == "notCompared" and s12.why == E12, tostring(s12.state) .. " / " .. tostring(s12.why))
    local l12 = drawWith("dps", patch12)
    local tooFew = false
    for _, t in ipairs(l12) do if t:find("Too few logs to say", 1, true) then tooFew = true end end
    check("14.1 E12: never 'Too few logs to say' with 20 logs in hand", not tooFew)
    -- UPDATED (Deep dive cleanup): the title is section 2's answer, and the
    -- reason, word for word, the line under it
    local drawn12, title12 = false, false
    for _, t in ipairs(l12) do
        if t == E12 then drawn12 = true end
        if t == E12_TITLE .. "." then title12 = true end
    end
    local s12d = ddSection(NS.UI.DD_Q.casting)
    check("14.1 E12: the tab draws the title, and the reason word for word as its basis", drawn12 and title12
        and s12d and s12d.answer == E12_TITLE .. "." and s12d.lines and s12d.lines[1] == E12)
    -- the Overview's Execution line: "Not compared on this pull", E12 as its reason
    do
        local rd = NS.RotationDiff
        NS.DemoToggle("dps")
        NS.RotationDiff = function(...)
            local d, w = rd(...)
            if type(d) ~= "table" then return d, w end
            local c = {}
            for k, v in pairs(d) do c[k] = v end
            patch12(c)
            return c, w
        end
        if NS.InvalidateDiff then NS.InvalidateDiff("14.1-e12") end
        -- REWRITTEN (the cleanup, owner, Dec 27): BY AREA's line went with
        -- NS.Areas; the summary it read says not compared, with E12's reason
        local ex12 = NS.ExecutionSummary() or {}
        NS.RotationDiff = rd
        NS.DemoOff()
        local why12 = type(ex12.why) == "string" and (ex12.why:gsub("@", " ")) or nil
        check("14.1 E12: the summary is not compared, with E12's sentence as the reason",
            ex12.state == "notCompared" and why12 == E12, tostring(ex12.state) .. " / " .. tostring(why12))
    end
    -- fewer than 10 logs: E9 stands
    local s9 = NS.ExecutionSummaryOf((function() local c = {}; patch12(c); c.castSamples = 6; return c end)())
    check("14.1 E12: with 6 logs E9 stands", s9.lead and s9.lead.template == "E9", s9.lead and s9.lead.template)
    NS.T.SetFold("exec.inside", false); NS.T.SetFold("exec.fight", false); NS.T.SetFold("exec.notcompared", false)
end

-- [A 1.10.4] 14.4 (A's half): THE RANGE BAR IS SCALED IN CASTS, and the
-- caller passes the unit: 1 for a per-use row, 60 / window for a per-minute
-- row, on every row's bar and on the lead card's (T.LeadCard forwards it,
-- B). Without it T.RangeBar draws nothing (harness_rangebar, B).
-- Mutation that must fail: drop `unit` from RateRow's T.RangeBar call.
print("14.4: the unit is passed to every range bar")
do
    local W = 300
    local rows = {
        { id = 7001, name = "Low Rate", mine = 3, theirs = 6, p50 = 6, p10 = 5, p90 = 7, n = 20, band = "below",
          kind = "deviation", z = -5 },
        { id = 7002, name = "Inside Rate", mine = 6, theirs = 6, p50 = 6, p10 = 5, p90 = 7, n = 20, band = "within",
          kind = "typical" },
        { id = 7003, name = "A Cooldown", mine = 0.4, theirs = 0.6, p10 = 0.4, p90 = 0.8, n = 20, perFight = true,
          mineUses = 2, theirUses = 3, loUses = 2, hiUses = 4, band = "within", kind = "typical" },
    }
    local seen, leadUnit = {}, "none"
    local realRB, realLC = NS.T.RangeBar, NS.T.LeadCard
    NS.T.RangeBar = function(parent, o)
        if not (parent and parent.hsTag == "leadcard") then seen[#seen + 1] = { lo = o.lo, unit = o.unit } end
        return realRB(parent, o)
    end
    NS.T.LeadCard = function(parent, o)
        if o.bar then leadUnit = o.bar.unit end
        return realLC(parent, o)
    end
    NS.T.SetFold("exec.inside", true)
    drawWith("dps", function(c)
        c.rates = {}; c.ratesAll = rows; c.ratesClean = true
        c.castSamples = 20; c.window = W; c.windowKind = "pull"; c.kind = "boss"
        c.difficultyID, c.refDifficultyID, c.refDifficulty = 16, 16, "Mythic"
        c.shortWindow, c.warnShort, c.allOver, c.otherBuild = nil, nil, nil, nil
        c.warnEncounter, c.belowMaxLevel = nil, nil
        c.scores = {}
    end)
    NS.T.RangeBar, NS.T.LeadCard = realRB, realLC
    NS.T.SetFold("exec.inside", false)
    local byLo = {}
    for _, s in ipairs(seen) do byLo[s.lo] = s.unit end
    local per = 60 / W
    check("14.4: a per-minute row's bar gets unit = 60 / window", byLo[5] and math.abs(byLo[5] - per) < 1e-9,
        tostring(byLo[5]))
    check("14.4: a per-use row's bar gets unit = 1", byLo[2] == 1, tostring(byLo[2]))
    check("14.4: every row bar has a unit", #seen == 3 and byLo[5] and byLo[2], #seen)
    -- RETIRED (Deep dive cleanup): no lead card, so no lead bar
    check("14.4: no lead card bar is drawn", leadUnit == "none", tostring(leadUnit))
end

-- [A 1.10.4] 14.21(1): WHEN IT SLIPPED IS DRAWN ONLY FOR THE LEAD'S ROW.
-- It read NS.Priorities, so on the owner's E10 pull (A-...-p01-1468-1) it
-- named Emerald Blossom outside its row while the lead singled nothing
-- out (L14(d)). It reads the Execution summary's lead row now: one strip
-- under E1 to E3, nothing (no header) under E4 to E12; the header is "WHEN
-- YOU CAST IT"; the sentences lose their second-clock tails. Mutation that
-- must fail: read NS.Priorities again.
print("14.21(1): WHEN YOU CAST IT, for the lead's row only")
do
    local W = 300
    local rows = {
        { id = 7001, name = "Low Rate", mine = 3, theirs = 6, p50 = 6, p10 = 5, p90 = 7, n = 20, band = "below",
          kind = "deviation", z = -5 },
        { id = 7002, name = "Inside Rate", mine = 6, theirs = 6, p50 = 6, p10 = 5, p90 = 7, n = 20, band = "within",
          kind = "typical" },
    }
    local castID, castAt = {}, {}
    for i = 1, 15 do castID[#castID + 1] = 7001; castAt[#castAt + 1] = i * 10 end   -- 10 s .. 150 s
    for i = 1, 30 do castID[#castID + 1] = 7002; castAt[#castAt + 1] = i * 10 end
    local function patchDiff(diff)
        return function(c)
            c.rates = {}; c.ratesAll = rows; c.ratesClean = true
            c.castSamples = 20; c.window = W; c.windowKind = "pull"; c.kind = "boss"
            c.difficultyID, c.refDifficultyID, c.refDifficulty = diff, 16, "Mythic"
            c.shortWindow, c.warnShort, c.allOver, c.otherBuild = nil, nil, nil, nil
            c.warnEncounter, c.belowMaxLevel = nil, nil
            c.castID, c.castAt, c.duration, c.stripStop = castID, castAt, W, nil
            c.scores = {}
        end
    end
    -- the findings list still names an Execution ability (as on the owner's pull)
    local realPr = NS.Priorities
    NS.Priorities = function()
        return { { area = "EXECUTION", spellID = 7002, title = "Emerald Blossom", unit = "/ min", theirs = 6,
                   id = "EXECUTION:x", conf = "medium", kind = "observed" } }
    end
    local function strips()
        local out = {}
        for _, w in ipairs(S.widgets) do if w.__shown and w.hindsightWhy then out[#out + 1] = w.hindsightWhy end end
        return out
    end
    -- RETIRED (Deep dive cleanup, Dec 26): WHEN YOU CAST IT left the page.
    -- Still checked: under E1 and E10 no strip is drawn, and nothing names
    -- the findings list's ability outside its row.
    local function leadOf(diff)
        local c = {}; patchDiff(diff)(c)
        local s = NS.ExecutionSummaryOf(c)
        return s.lead and s.lead.template
    end
    local list = drawWith("dps", patchDiff(16))
    local t = "\n" .. table.concat(list, "\n") .. "\n"
    local st = strips()
    check("14.21 E1: the lead is E1 on Low Rate (fixture sanity)", leadOf(16) == "E1", leadOf(16))
    check("14.21 E1: no WHEN YOU CAST IT header and no strip", #st == 0
        and not t:find("WHEN YOU CAST IT", 1, true) and not t:find("WHEN IT SLIPPED", 1, true), #st)
    check("14.21 E1: no 'Top players cast it every'", not t:find("Top players cast it every", 1, true))
    check("14.21 E1: no 'Emerald Blossom' anywhere", not t:find("Emerald Blossom", 1, true))
    list = drawWith("dps", patchDiff(15))     -- a Heroic pull against Mythic logs: E10
    t = "\n" .. table.concat(list, "\n") .. "\n"
    st = strips()
    check("14.21 E10: the lead is E10 (fixture sanity)", leadOf(15) == "E10", leadOf(15))
    check("14.21 E10: no WHEN YOU CAST IT header and no strip", #st == 0
        and not t:find("WHEN YOU CAST IT", 1, true) and not t:find("WHEN IT SLIPPED", 1, true), #st)
    check("14.21 E10: no 'Emerald Blossom' outside its row", not t:find("Emerald Blossom", 1, true))
    NS.Priorities = realPr
end

-- [A 1.10.4] 14.1: the fight fold's explainer when it holds both kinds,
-- word for word, the contextual names joined ", "; every row's last cell
-- stays "the fight decides this one".
print("14.1: the fight explainer, both kinds")
do
    NS.T.SetFold("exec.fight", true)
    local list = drawWith("dps", function(c)
        c.rates = {}
        c.ratesAll = {
            { id = 1766, name = "Kick", mine = 1, theirs = 1, p50 = 1, p10 = 0.5, p90 = 2, n = 20, band = "within",
              kind = "situational" },
            { id = 364343, name = "Echo", mine = 9.29, theirs = 12.8, p50 = 12.8, p10 = 11.4, p90 = 14.4, n = 20,
              band = "below", kind = "contextual" },
            { id = 361469, name = "Living Flame", mine = 0.69, theirs = 2.1, p50 = 2.1, p10 = 1.13, p90 = 3.38, n = 20,
              band = "below", kind = "contextual" },
            { id = 355936, name = "Dream Breath", mine = 2.7, theirs = 2.69, p50 = 2.69, p10 = 2.58, p90 = 2.75, n = 20,
              band = "within", kind = "typical" },
        }
        c.castSamples = 20; c.window = 432; c.windowKind = "pull"; c.kind = "boss"
        c.difficultyID, c.refDifficultyID, c.refDifficulty = 16, 16, "Mythic"
        c.shortWindow, c.warnShort, c.warnEncounter, c.belowMaxLevel = nil, nil, nil, nil
        c.scores = {}
    end)
    NS.T.SetFold("exec.fight", false)
    -- UPDATED (Deep dive cleanup): the explainer is the "?" of the section
    -- holding "Not compared, and why", word for word; each fight row's
    -- reason tag is "the fight decides"
    local t = "\n" .. table.concat(list, "\n") .. "\n"
    check("14.1: both kinds: the explainer, word for word", ddHelp():find("\nInterrupts, taunts and movement: assignments and"
        .. " positioning decide some of these. How often top players cast Echo, Living Flame changes a lot from one"
        .. " boss to the next. All are shown and not compared.\n", 1, true) ~= nil)
    local _, n = t:gsub("\nthe fight decides\n", "")
    check("14.1: each fight row's reason is 'the fight decides'", n == 3, n)
end

-- [A 1.10.4] 14.21(2): the opener card on the tab reads NS.OpenerLine's
-- words, and its widgets (the summary line and its rows) carry
-- hindsightOpener = true, the one exemption L14(d) allows.
print("14.21(2): the opener card's words and its tag")
do
    -- REWRITTEN (follow-up 1 to the Deep dive cleanup, Dec 26): the opener
    -- is back on Casting as a fold, its summary NS.OpenerLine's words, so
    -- the checks before the cleanup hold again, with the fold open through
    -- its saved state (HindsightCharDB.folds) instead of openerOpen
    HindsightCharDB.folds = HindsightCharDB.folds or {}
    HindsightCharDB.folds["dd.exec.opener"] = true
    local list = drawWith("dps", function(c) end)
    local t = "\n" .. table.concat(list, "\n") .. "\n"
    local line = t:match("\n(Your opener[^\n]*)") or t:match("\n(Your first cast[^\n]*)")
    check("14.21(2): the summary line is drawn (fixture sanity)", line ~= nil)
    check("14.21(2): it says one top player's", line and line:find("one top player's", 1, true) ~= nil, line)
    check("14.21(2): never 'top players' opener'", not t:find("top players' opener", 1, true))
    check("14.21(2): never a bare 'top players open with'",
        not t:gsub("%d+ of %d+ top players open with", ""):find("top players open with", 1, true))
    local tagged, untagged = 0, 0
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.__kind == "FontString" and w.__text ~= "" then
            local txt = plainT(w.__text)
            local p = w.__parent
            local isOp = (txt == line) or (p and p.hindsightOpener)
            if txt == line then
                if w.hindsightOpener or (p and p.hindsightOpener) then tagged = tagged + 1 else untagged = untagged + 1 end
            end
        end
    end
    check("14.21(2): the summary line's widgets carry hindsightOpener", tagged >= 1 and untagged == 0,
        tagged .. "/" .. untagged)
    local rowsTagged = 0
    for _, w in ipairs(S.widgets) do if w.__shown and w.hindsightOpener == true and w.hindsightOpenerRow then rowsTagged = rowsTagged + 1 end end
    check("14.21(2): the opener's rows carry it too", rowsTagged > 0, rowsTagged)
    HindsightCharDB.folds["dd.exec.opener"] = nil
end

print(failed == 0 and "harness_execution: all passed"
    or ("harness_execution: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
