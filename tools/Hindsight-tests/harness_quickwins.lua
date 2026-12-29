-- harness_quickwins.lua
--
-- Quick Wins in Focus. REWRITTEN in task 12c (owner's brief, Dec 22:
-- "Quick Wins by role"; look/screens/quick-wins-healer.png, -dps.png,
-- -tank.png). Release 1's screen (a fix card, "MISSING TALENTS", "POINTS TO
-- MOVE", "n others look good", the talent string box, under 90 words) is
-- replaced; its checks are rewritten here for the new screen. The coach's
-- own casting rules (NS.CoachQuickWins, which Coach Summary still uses)
-- keep their checks.
--
--   - one screen for EXECUTION and BUILD; the rail's Casting and Talents
--     sub-rows show only in Deep dive; the old slash commands still run
--   - a top line saying what the role is judged on, and the pull's length
--   - three numbered blocks by role, each with a verdict chip, one "why"
--     sentence, its evidence, a link to Deep dive and "Why?"
--       healer: healing spells pressed whenever ready, raid cooldowns,
--               casting gaps
--       damage: core spells, burst cooldowns, the right target (grey)
--       tank:   mitigation uptime, defensives, your damage
--   - a block with nothing to say is one green line; one that can't be
--     judged is grey, "Not compared yet", with one line saying why
--   - never "look good" or "On track" while something is below range
--   - talents: one strip at the bottom, "N to check", "Open talents"
--   - the pull shown only; 120 words at most (chart labels don't count),
--     no scrolling, nothing overlaps
--   - Deep dive's Execution and Build are unchanged

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local SHOW = os.getenv("HS_SHOW_SCREENS")   -- print each screen (the report)
local VIEW_H = 830 - 88                      -- the Focus view, no scrolling

local function draw(name, tab)
    HindsightCharDB.view = "focus"
    P.draw(tab or "EXECUTION")
    local bad, words, lines = C.check(NS, UI.content.quickWins)
    if SHOW then
        P.realPrint("  == " .. name .. ": " .. words .. " words")
        for _, l in ipairs(lines) do P.realPrint("     " .. l) end
    end
    return bad, words, lines
end
-- the grey chip is the one place the screen may say "not compared"
-- (task 12c: a block that can't be judged is grey, "Not compared yet")
local function banned(lines)
    local text = table.concat(lines, "\n"):lower():gsub("not compared yet", "")
    return text:find("i don't know", 1, true) or text:find("not compared", 1, true) or text:find("too few", 1, true)
end
local function sound(name, tab)
    local bad, words, lines = draw(name, tab)
    check(name .. ": nothing overlaps, runs out of its box or is under 12 px", #bad == 0, bad[1])
    check(name .. ": 120 words or under (chart labels don't count)", words <= 120, words)
    check(name .. ": fits the view, no scrolling", NS.lastDraw and NS.lastDraw.height <= VIEW_H,
        NS.lastDraw and NS.lastDraw.height)
    check(name .. ": never \"I don't know\", \"too few\", or \"not compared\" outside the grey chip", not banned(lines))
    check(name .. ": never \"look good\"", not table.concat(lines, "\n"):find("look good", 1, true))
    return lines, words
end
local function has(lines, s)
    for _, l in ipairs(lines) do if l:find(s, 1, true) then return true end end
    return false
end
local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end

-- the demo's own pull and talents, changed one way for a case
local realRot, realDiff = NS.RotationDiff, NS.BuildDiff
local function withRot(fn) NS.RotationDiff = function() local r = P.deep(realRot()); fn(r); return r end end
local function withDiff(fn) NS.BuildDiff = function() local d = P.deep(realDiff()); fn(d); return d end end
local function restore() NS.RotationDiff, NS.BuildDiff = realRot, realDiff end
local function talents(n, of)
    local t = {}
    for i = 1, n do
        t[i] = { name = "Talent " .. string.char(64 + i), count = of - (i > 2 and 1 or 0),
            icon = 1000 + i, spellID = 5000 + i }
    end
    return t
end
-- every row inside top players' range: nothing below
local function allInside(r)
    for _, list in ipairs({ r.rates or {}, r.ratesAll or {} }) do
        for _, x in ipairs(list) do
            if x.p10 and x.p90 then x.mine = (x.p10 + x.p90) / 2 end
            if x.perFight then x.mineUses = math.floor((x.theirUses or 0) + 0.5) end
            x.band = nil
            if x.kind == "deviation" then x.kind = "typical" end
        end
    end
end
local function shownBlock(n) local b = UI.quickParts.blocks[n]; return b and b.__shown and b end

print("1. one screen for casting and talents; the sub-rows only in Deep dive")
do
    demo("dps")
    local rows = UI.tabButtons
    HindsightCharDB.view = "focus"
    print = quiet; NS.SetTab("EXECUTION"); print = P.realPrint
    check("Focus: the Casting and Talents sub-rows are hidden",
        not rows["sub:EXECUTION"].__shown and not rows["sub:BUILD"].__shown)
    local qy, sy = rows["row:EXECUTION"].__y, rows["row:SURVIVAL"].__y
    -- REWRITTEN in task 10c: the look's rows are 54 px, 4 px apart (58; was
    -- 52 and 56 in 10c part 2, 46 before)
    check("Focus: Stay Alive sits right under Quick Wins", qy and sy and (qy - sy) == 58, tostring(qy) .. " " .. tostring(sy))
    local _, _, a = draw("EXECUTION")
    local _, _, b = draw("BUILD", "BUILD")
    check("EXECUTION and BUILD draw the same screen", table.concat(a, "\n") == table.concat(b, "\n") and #a > 0)
    check("it shows three numbered blocks and the talents strip",
        shownBlock(1) and shownBlock(2) and shownBlock(3) and UI.quickParts.talents.__shown
        and P.plain(UI.quickParts.blocks[3].num.__text) == "3" and has(a, "TALENTS"))
    print = quiet; NS.SetViewMode("deep"); print = P.realPrint
    check("Deep dive: both sub-rows show", rows["sub:EXECUTION"].__shown and rows["sub:BUILD"].__shown)
    check("Deep dive: Stay Alive is below them",
        (rows["row:EXECUTION"].__y - rows["row:SURVIVAL"].__y) == 58 + 22 * 2)
    print = quiet; NS.SetViewMode("focus"); print = P.realPrint
    -- old slash commands still work: the keys are unchanged
    local bad = {}
    for _, c in ipairs({ "talents", "rotation", "rot", "casts" }) do
        print = quiet
        local ok, err = pcall(SlashCmdList.HINDSIGHT, c)
        print = P.realPrint
        if not ok then bad[#bad + 1] = c .. ": " .. tostring(err) end
    end
    check("old slash commands still run", #bad == 0, bad[1])
    print = quiet; NS.SetTab("BUILD"); print = P.realPrint
    check("SetTab(\"BUILD\") in Focus draws Quick Wins", UI.content.quickWins.__shown)
end

print("2. each role's demo: the top line, the blocks and the coach's rules")
local TOP = {
    DAMAGER = "Damage dealer: judged on core spells, burst cooldowns and the right target.",
    -- UPDATED (owner, Dec 27 evening): "cooldowns", was "raid cooldowns"
    HEALER = "Healer: judged on healing spells, cooldowns and casting gaps.",
    -- REWRITTEN (owner's follow-up to f328f9c): the marks are top players'
    -- defensive moments, not big hits; this pinned "defensives against big
    -- hits", the replaced wording
    TANK = "Tank: judged on mitigation, defensives when top players press them, and your damage.",
}
-- REWRITTEN (owner, Dec 27): block 2 is every cooldown of a minute or
-- more for every role, under one title (was BURST COOLDOWNS, RAID
-- COOLDOWNS and DEFENSIVES by role)
local HEADS = {
    DAMAGER = { "CORE SPELLS", "COOLDOWNS \194\183 WHEN YOU PRESSED THEM", "THE RIGHT TARGET" },
    HEALER = { "SPELLS TO PRESS WHENEVER READY", "COOLDOWNS \194\183 WHEN YOU PRESSED THEM", "CASTING GAPS" },
    TANK = { "MITIGATION", "COOLDOWNS \194\183 WHEN YOU PRESSED THEM", "YOUR DAMAGE" },
}
local DEMOS = { "dps", "healer", "tank", "dps key", "healer key", "tank key" }
for _, d in ipairs(DEMOS) do
    demo(d)
    local lines = sound("demo " .. d)
    local bd = UI.board
    local role = bd and bd.role
    check(d .. ": the top line says what the role is judged on, and the length",
        bd and lines[1] and lines[1]:find(TOP[role], 1, true) == 1 and lines[1]:find(" Last %a+, %d+:%d%d%.$") ~= nil,
        lines[1])
    local headsOk = true
    for n, h in ipairs(HEADS[role] or {}) do
        if not (bd.blocks[n] and bd.blocks[n].head:find(h, 1, true)) then headsOk = false end
    end
    check(d .. ": the three blocks are the role's", headsOk)
    -- the chip follows the block: grey "Not compared yet" with one line;
    -- amber only with something wrong; green never with a row below
    local chipsOk, why = true, nil
    for n, b in ipairs(bd.blocks) do
        local below = 0
        for _, r in ipairs(b.rows or {}) do
            if r.state == "below" or r.tone == "amber" then below = below + 1 end
        end
        if b.tone == "grey" and not (b.chip == "Not compared yet" and b.line and not b.rows) then chipsOk, why = false, n end
        if b.tone == "green" and below > 0 then chipsOk, why = false, n end
        if b.tone == "amber" and below == 0 then chipsOk, why = false, n end
    end
    check(d .. ": each chip says what its block found", chipsOk, why)
    if role == "DAMAGER" then
        check(d .. ": the right target is grey, \"Not compared yet\"", bd.blocks[3].tone == "grey"
            and has(lines, "Hindsight can't see damage per target yet."))
    end
    -- the coach's own casting rules (Coach Summary uses them)
    local q = NS.CoachQuickWins()
    check(d .. ": casting compared", q.casting.compared == true)
    check(d .. ": at most two fixes", #q.casting.fixes <= 2)
    -- UPDATED task 12b part 3 (owner, Dec 22): a healer may get a casting
    -- fix for a spell top players press whenever it's ready
    -- (NS.CoachReadyCast); tanks still get cooldowns only
    local rowOf = {}
    for _, k in ipairs(NS.EXEC_GROUP_ORDER) do
        for _, r in ipairs(NS.ExecutionGroups(NS.RotationDiff(), true)[k] or {}) do rowOf[tonumber(r.id)] = r end
    end
    if q.role ~= "DAMAGER" then
        local ok = true
        for _, it in ipairs(q.casting.fixes) do
            if it.rung ~= 3 and not (q.role == "HEALER" and it.rung == 4 and NS.CoachReadyCast(rowOf[tonumber(it.spellID)])) then
                ok = false
            end
        end
        check(d .. ": tanks get cooldowns only; healers a cast only when top players press it whenever it's ready", ok)
    end
    local g = NS.ExecutionGroups(NS.RotationDiff(), true)
    local n = 0
    for _, k in ipairs({ "inside", "above" }) do
        for _, r in ipairs(g[k]) do
            if q.role == "DAMAGER" or r.perFight or (q.role == "HEALER" and NS.CoachReadyCast(r)) then n = n + 1 end
        end
    end
    check(d .. ": the count is what was really compared (" .. n .. ")", q.casting.good == n)
    local coach = NS.Coach()
    for _, it in ipairs(coach) do
        if it.rung == 3 or it.rung == 4 then
            check(d .. ": the coach's casting fix is the model's first", q.casting.fixes[1] and q.casting.fixes[1].id == it.id)
            break
        end
    end
end

print("3. the rows: below range first, each with you and their 8 in 10")
do
    demo("dps")
    local lines = sound("dps rows")
    local b = UI.board.blocks[1]
    local order, seenInside = true, false
    for _, r in ipairs(b.rows or {}) do
        if r.state ~= "below" then seenInside = true elseif seenInside then order = false end
    end
    check("below range first", order and b.rows and b.rows[1].state == "below")
    local first = b.rows[1]
    check("a row says you and them", has(lines, "you " .. NS.FmtRate(first.mine) .. " a min")
        and has(lines, "top " .. NS.FmtRate(first.lo) .. " to " .. NS.FmtRate(first.hi)))
    local nb = 0
    for _, r in ipairs(b.rows) do if r.state == "below" then nb = nb + 1 end end
    check("the chip counts them", b.chip == nb .. " below", b.chip)
    check("the why names the furthest below", NS.CoachRichText(b.why):find(first.name, 1, true) ~= nil)
    check("five rows at most", #b.rows <= 5)
end

print("4. links: to the detail in Deep dive; \"Why?\" opens the reasons in place")
do
    demo("dps")
    draw("dps")
    local f = UI.quickParts.blocks[1]
    check("block 1 links to every cast", f.link.__shown and P.plain(f.link.txt.__text) == "See every cast")
    print = quiet; f.whyLink.scripts.OnClick(f.whyLink); print = P.realPrint
    local _, words, lines = draw("dps, why open")
    check("\"Why?\" opens block 1's reasons", UI.quickParts.whyOpen == 1 and has(lines, "Counted over")
        and P.plain(f.whyLink.txt.__text) == "Close")
    check("open, it still fits and stays at 120 words", NS.lastDraw.height <= VIEW_H and words <= 120, words)
    print = quiet; f.whyLink.scripts.OnClick(f.whyLink); print = P.realPrint
    local _, _, back = draw("dps, why closed")
    check("clicking again closes it", UI.quickParts.whyOpen == nil and not has(back, "Counted over"))
    print = quiet; f.link.scripts.OnClick(f.link); print = P.realPrint
    check("the link opens Deep dive's Execution", NS.ViewMode() == "deep" and NS.activeTab == "EXECUTION")
    HindsightCharDB.view = "focus"
end

print("5. talents: one strip, \"N to check\", \"Open talents\"")
do
    demo("dps")
    local of = realDiff().samples
    withDiff(function(d) d.missing = talents(6, d.samples) end)
    local lines = sound("six missing")
    local s = UI.quickParts.talents
    local shown = 0
    for _, r in ipairs(s.items) do if r.name.__shown and P.plain(r.name.__text) ~= "" then shown = shown + 1 end end
    check("the chip counts every one", has(lines, "6 to check"))
    check("four at most, in the strip's width", shown >= 1 and shown <= 4, shown)
    -- Dec 23 (owner): never drops one silently; the rest are "+N more"
    local moreN = s.more.__shown and tonumber(P.plain(s.more.__text or ""):match("^%+(%d+) more$"))
    check("the rest are counted: names shown + \"+N more\" = 6", moreN and shown + moreN == 6,
        tostring(shown) .. " + " .. tostring(moreN))
    check("the names shown are the first ones, in order", shown == 0 or P.plain(s.items[shown].name.__text) == "Talent " .. string.char(64 + shown))
    check("each with \"x of y\"", has(lines, "Talent A  |  " .. of .. " of " .. of))
    check("each with its icon", s.items[1].icon.__shown and s.items[1].icon.spellID == 5001)
    local asked
    local was = GameTooltip.SetSpellByID
    rawset(GameTooltip, "SetSpellByID", function(self, id) asked = id; return self end)
    if s.items[2].icon.scripts.OnEnter then s.items[2].icon.scripts.OnEnter(s.items[2].icon) end
    rawset(GameTooltip, "SetSpellByID", was)
    check("hover shows the game's tooltip for that talent", asked == 5002, asked)
    check("\"Open talents\" is shown", s.link.__shown and P.plain(s.link.txt.__text) == "Open talents")
    print = quiet; s.link.scripts.OnClick(s.link); print = P.realPrint
    check("and opens Deep dive's Build", NS.ViewMode() == "deep" and NS.activeTab == "BUILD")
    HindsightCharDB.view = "focus"
    check("the talent string is not on this screen (Deep dive has it)", not (UI.quickParts.build))
    restore()
    withDiff(function(d) d.missing = talents(2, d.samples) end)
    sound("two missing")
    local s2 = UI.quickParts.talents
    check("two missing: both named, no \"+N more\"", P.plain(s2.items[2].name.__text or "") == "Talent B"
        and not (s2.more.__shown and P.plain(s2.more.__text or "") ~= ""))
    restore()
    withDiff(function(d) d.missing = {}; d.extra = {} end)
    lines = sound("nothing missing")
    check("nothing missing: green, said plainly", has(lines, "On track")
        and has(lines, "You take every talent most top players take") and not s.link.__shown)
    restore()
end

print("6. a Heroic pull with no data for its difficulty")
do
    demo("dps")
    -- REWRITTEN (owner, Dec 29): was "casting is grey" on any Heroic pull,
    -- written when only Mythic data shipped. Heroic data ships now, so the
    -- rule is grey when there is no data for the pull's own difficulty: this
    -- spec's Heroic profiles are taken out, and the line names only the
    -- difficulties there is data for
    local key = NS.ResolveSpecKey and (NS.ResolveSpecKey())
    local H = type(NS.ReferenceByDifficulty) == "table" and NS.ReferenceByDifficulty.heroic
    local by = type(H) == "table" and type(H.ref) == "table" and H.ref.__byEncounter
    local held = {}
    for eid, set in pairs(type(by) == "table" and by or {}) do
        if type(set) == "table" and key and set[key] then held[eid] = set[key]; set[key] = nil end
    end
    withRot(function(r) r.difficultyID = 15; r.difficulty = "Heroic" end)
    local lines = sound("Heroic pull")
    local b = UI.board.blocks[1]
    local names = table.concat(NS.ReferenceDifficulties(), " and ")
    check("no data for the pull's difficulty: casting is grey, the line names the difficulties there are",
        b.tone == "grey" and names == "Mythic" and has(lines, "Casting is compared on Mythic pulls"), names)
    check("Mythic talents are optional, never \"to check\"", has(lines, "Optional") and not has(lines, "to check"))
    check("the coach makes no fix of it", #NS.CoachQuickWins().casting.fixes == 0)
    for eid, prof in pairs(held) do by[eid][key] = prof end
    restore()
end

print("7. not compared, for each reason: grey, one line, never \"I don't know\"")
do
    demo("dps")
    local cases = {
        { "E9", function(r) r.castSamples = 3 end, "Casting is compared when more top players' logs are in" },
        { "E8 level", function(r) r.belowMaxLevel = { level = 80, cap = 90 } end, "Casting is compared at level 90" },
        { "E8 blend", function(r) r.scores = r.scores or {}; r.scores.blended = true end,
            "Casting is compared when top players' data is split by hero tree" },
        { "E7 pull", function(r) r.shortWindow = true; r.windowKind = "pull" end, "Casting is compared after 3 minutes alive" },
        { "short", function(r) r.window = 100; r.windowKind = "death"; r.shortWindow = true end,
            "Casting is compared after 3 minutes alive" },
    }
    for _, c in ipairs(cases) do
        withRot(c[2])
        local lines = sound("not compared, " .. c[1])
        local f = UI.quickParts.blocks[1]
        check(c[1] .. ": " .. c[3], has(lines, c[3]) and UI.board.blocks[1].tone == "grey"
            and has(lines, "Not compared yet") and not f.link.__shown and not f.whyLink.__shown)
        restore()
    end
    NS.RotationDiff = function() return nil end
    local lines = sound("no pull yet")
    check("no pull: after your first pull", has(lines, "Casting is compared after your first pull"))
    restore()
end

print("8. nothing below: green; a block with nothing to say is one green line")
do
    demo("dps")
    withRot(allInside)
    local lines = sound("all inside")
    local b = UI.board.blocks[1]
    check("all inside: green \"On track\", naming what is inside", b.tone == "green" and b.chip == "On track"
        and has(lines, "inside top players' range") and not has(lines, " below"))
    restore()
    -- no core spell at all on the pull: one green line, no rows, no links
    withRot(function(r) r.rates = {}; r.ratesAll = {} end)
    lines = sound("nothing to say")
    b = UI.board.blocks[1]
    local f = UI.quickParts.blocks[1]
    check("one green line", b.tone == "green" and not b.rows and not b.why and b.line
        and has(lines, "No core spell to compare on this pull.") and not f.link.__shown and not f.whyLink.__shown)
    check("the line is green", P.hasCode(f.why.__text, T.green))
    restore()
end

print("9. cooldown windows: the chip, the rows, the why")
do
    demo("dps")
    local function board(rows, role)
        return NS.CoachBoard({ rot = realRot(), role = role or "DAMAGER", pull = { kind = "boss", duration = 200 },
            timing = { any = true, same = true, stop = 200, rows = rows } })
    end
    local ok1 = { id = 1001, a = 30, b = 40, t = 35, verdict = "inside", inside = true, judged = true }
    local ok2 = { id = 1002, a = 90, b = 100, t = 95, verdict = "inside", inside = true, judged = true }
    local miss = { id = 1003, a = 120, b = 130, verdict = "not used", judged = true }
    local late = { id = 1004, a = 60, b = 70, t = 85, verdict = "late", judged = true }
    local b = board({ ok1, ok2 }).blocks[2]
    check("all on time: green \"2 of 2 on time\"", b.tone == "green" and b.chip == "2 of 2 on time", b.chip)
    b = board({ ok1, miss, ok2 }).blocks[2]
    check("one not pressed: amber \"1 missed\"", b.tone == "amber" and b.chip == "1 missed", b.chip)
    check("the missed one first, so a short list shows it", b.rows[1].id == 1003 and b.rows[1].text == "Not pressed")
    check("the why says when top players press it",
        NS.CoachRichText(b.why):find("You didn't press it.", 1, true) ~= nil, NS.CoachRichText(b.why))
    b = board({ late, ok1 }).blocks[2]
    check("one late: amber \"1 late\", how late", b.tone == "amber" and b.chip == "1 late"
        and NS.CoachRichText(b.why):find("15 s late", 1, true) ~= nil, NS.CoachRichText(b.why or {}))
    b = board({}).blocks[2]
    check("no window: grey", b.tone == "grey" and b.chip == "Not compared yet")
    local kb = NS.CoachBoard({ rot = realRot(), role = "DAMAGER", pull = { kind = "key", duration = 900 },
        timing = { any = true, same = true, rows = { ok1 } } }).blocks[2]
    check("in a key: grey, compared on raid bosses only", kb.tone == "grey"
        and NS.CoachRichText(kb.line):find("raid bosses", 1, true) ~= nil)
end

print("10. tanks and healers: grey for what can't be seen")
do
    demo("tank")
    local t = NS.CoachBoard({ rot = realRot(), role = "TANK", pull = { kind = "boss", duration = 200 },
        prof = { tank = { mitigation = { ["132404"] = { pct = 0.8 } } } } })
    -- UPDATED task 12c round 3: grey only when there are no press rows
    -- either (this pull names no spec, so no mitigation buttons)
    check("tank, no sampler figures and no buttons: grey, says why", t.blocks[1].tone == "grey"
        and NS.CoachRichText(t.blocks[1].line):find("hides your buffs", 1, true) ~= nil)
    -- UPDATED Dec 26: uptime comes from the presses and the button's
    -- active time (NS.TankUptime), never a pull's saved figures: in combat
    -- the game lists no buffs. 20 presses of a 6 s buff in 200 s: 60%.
    local at, id = {}, {}
    for k = 0, 19 do at[#at + 1], id[#id + 1] = k * 10, 132404 end
    -- UPDATED task 12d follow-up 1: top tanks' figure is counted the same
    -- way (ref.counted, tools/tankup.py); the logs' own figure (pct) alone
    -- isn't judged
    local t2 = NS.CoachBoard({ rot = realRot(), role = "TANK", pull = { kind = "boss", duration = 200,
        castAt = at, castID = id }, prof = { tank = { mitigation = { ["132404"] = { pct = 0.8, counted = 0.8 } } },
        cdRows = { { 132404, 0, "mit", 6 } } } })
    check("tank, below typical uptime: amber", t2.blocks[1].tone == "amber" and t2.blocks[1].chip:find("below", 1, true))
    local t4 = NS.CoachBoard({ rot = realRot(), role = "TANK", pull = { kind = "boss", duration = 200,
        castAt = at, castID = id }, prof = { tank = { mitigation = { ["132404"] = { pct = 0.8 } } },
        cdRows = { { 132404, 0, "mit", 6 } } } })
    check("top tanks' figure not counted the same way: grey, not judged", t4.blocks[1].tone == "grey"
        and NS.CoachRichText(t4.blocks[1].line):find("isn't judged", 1, true) ~= nil,
        NS.CoachRichText(t4.blocks[1].line or {}))
    local t3 = NS.CoachBoard({ rot = realRot(), role = "TANK", pull = { kind = "boss", duration = 200,
        mitigation = { ["132404"] = 0 } }, prof = { tank = { mitigation = { ["132404"] = { pct = 0.8 } } } } })
    check("a pull's saved sampler figures are never read: grey, says why", t3.blocks[1].tone == "grey"
        and NS.CoachRichText(t3.blocks[1].line):find("hides your buffs", 1, true) ~= nil)
    demo("healer")
    local h = NS.CoachBoard({ rot = realRot(), role = "HEALER", pull = { kind = "boss", duration = 200 } })
    -- ruling 007: GapCheck lists no spec yet, so gaps are never judged
    check("healer: casting gaps grey until the gap count is checked", h.blocks[3].tone == "grey"
        and h.blocks[3].chip == "Not compared yet")
end

print("11. the pull shown only")
do
    demo("dps")
    draw("dps")
    local p = NS.SelectedPull()
    local len = NS.CountedWindow and NS.CountedWindow(p) or p.duration
    check("the top line gives the shown pull's length", UI.board.top:find("Last pull, " .. NS.Clock(len) .. ".", 1, true) ~= nil,
        UI.board.top)
    local realSel = NS.SelectedPull
    NS.SelectedPull = function() local q = P.deep(realSel()); q.duration = 125; q.deaths = {}; return q end
    draw("dps, another pull")
    local len2 = NS.CountedWindow and NS.CountedWindow(NS.SelectedPull()) or 125
    check("another pull selected: its own length", UI.board.top:find("Last pull, " .. NS.Clock(len2) .. ".", 1, true) ~= nil,
        UI.board.top)
    NS.SelectedPull = realSel
end

print("12. healers: cooldowns, and casts top players press whenever they're ready")
do
    demo("healer")
    -- UPDATED task 12b part 3 (owner, Dec 22): a cast short by plenty on a
    -- healer is a fix only when top players press it whenever it's ready
    local q = NS.CoachQuickWins({ rot = realRot(), role = "HEALER" })
    local rowOf = {}
    for _, k in ipairs(NS.EXEC_GROUP_ORDER) do
        for _, r in ipairs(NS.ExecutionGroups(realRot(), true)[k] or {}) do rowOf[tonumber(r.id)] = r end
    end
    for _, it in ipairs(q.casting.fixes) do
        check("healer fix: a cooldown, or a cast top players press whenever it's ready",
            it.rung == 3 or (it.rung == 4 and NS.CoachReadyCast(rowOf[tonumber(it.spellID)])))
    end
    local d = NS.CoachQuickWins({ rot = realRot(), role = "DAMAGER" })
    check("the same pull for a damage dealer counts every row", d.casting.good >= q.casting.good)
    -- the board's block 1 keeps only those casts
    local bd = NS.CoachBoard({ rot = realRot(), role = "HEALER", pull = { kind = "boss", duration = 200 } })
    local onlyReady = true
    for _, r in ipairs(bd.blocks[1].rows or {}) do
        if not NS.CoachReadyCast(rowOf[tonumber(r.id)]) then onlyReady = false end
    end
    check("healer block 1: only spells top players press whenever ready", onlyReady)
end

print("14. task 12c round 2: own gaps in grey, blocks their own height, tank damage only")
do
    -- healer block 3: not compared (ruling 007), but the player's own gaps
    demo("healer")
    local spec = NS.SelectedPull().specKey
    local function gapPull(extra)
        local p = { kind = "boss", duration = 200, gapRule = NS.GAP_RULE, specKey = spec, difficultyID = 16, kill = true,
            dead = { { at = 10, len = 4.2 }, { at = 50, len = 6.5 }, { at = 100, len = 2 }, { at = 140, len = 3.6 },
                { at = 170, len = 5.1 } } }
        for k, v in pairs(extra or {}) do p[k] = v end
        return p
    end
    local prof = { gapDist = { 1, 2, 3, 20 }, gap3Dist = { 0.5, 1, 2, 20 } }
    local b = NS.CoachBoard({ rot = realRot(), role = "HEALER", pull = gapPull(), prof = prof }).blocks[3]
    check("own gaps: grey \"Not compared yet\"", b.tone == "grey" and b.chip == "Not compared yet")
    -- REWRITTEN (owner's Sunday review, item 10): the line is gone, the grey
    -- chip says it (was "Your own gaps. Compared once Hindsight's gap count
    -- is checked for your spec.")
    check("own gaps: no line under the chip", b.line == nil, b.line and NS.CoachRichText(b.line))
    check("own gaps: the strip's gaps over 3 s, to the first death", b.kind == "gaps" and #b.gaps == 4 and b.stop == 200)
    check("own gaps: the three longest, longest first", #b.longest == 3 and b.longest[1].len == 6.5
        and b.longest[2].len == 5.1 and b.longest[3].len == 4.2)
    check("own gaps: no comparison said", not b.why and not b.rows)
    local bd = NS.CoachBoard({ rot = realRot(), role = "HEALER", pull = gapPull({ diedAt = 120 }), prof = prof }).blocks[3]
    check("own gaps: up to the death", bd.died and bd.stop <= 120 and #bd.gaps <= 2, bd.stop)
    local old = NS.CoachBoard({ rot = realRot(), role = "HEALER", pull = gapPull({ gapRule = 1 }), prof = prof }).blocks[3]
    check("a pull counted the old way: no gaps shown", old.tone == "grey" and not old.gaps)
    -- drawn: the strip and its times, nothing amber
    local realSel = NS.SelectedPull
    NS.SelectedPull = function()
        local q = P.deep(realSel())
        q.gapRule, q.dead, q.diedAt, q.kind = NS.GAP_RULE, gapPull().dead, nil, "boss"
        return q
    end
    local lines = sound("healer, own gaps")
    local f = UI.quickParts.blocks[3]
    local cols = {}
    for _, seg in ipairs(f.pool.segs) do
        local fill = seg.fill
        local was = fill.SetColorTexture
        fill.SetColorTexture = function(self, r, g, b2, a) cols[#cols + 1] = { r, g, b2 }; return was(self, r, g, b2, a) end
    end
    draw("healer, own gaps again")
    local gold = false
    for _, c in ipairs(cols) do if c[1] == T.gold[1] and c[2] == T.gold[2] and c[3] == T.gold[3] then gold = true end end
    check("drawn: the strip, with its gaps", f.pool.segs.used == 4 and #cols == 4, f.pool.segs.used)
    check("drawn: no amber anywhere in it", not gold and UI.board.blocks[3].tone == "grey")
    check("drawn: the three longest, as \"6.5 s at 0:50\"", has(lines, "6.5 s at 0:50"))
    -- owner, Dec 27 evening: "Label every gap shown, or say Your 3 longest gaps"
    check("drawn: they are named \"Your 3 longest gaps\"", has(lines, "Your 3 longest gaps"))
    -- REWRITTEN (owner, Dec 27 evening: "Cards in one row are the same
    -- height (card 3 matches card 2)"): two blocks side by side, one height.
    -- Was: each as tall as its own content (task 12c round 2).
    local e2, e3
    for _, e in ipairs(UI.coachLayout) do
        if e.key == "block2" then e2 = e.h elseif e.key == "block3" then e3 = e.h end
    end
    check("side by side, one height", e2 and e3 and e2 == e3, tostring(e2) .. " / " .. tostring(e3))
    NS.SelectedPull = realSel
    -- a tank's damage block lists no mitigation or defensive spell
    demo("tank")
    local tp = NS.SelectedPull()
    local tprof = NS.MyProfile and NS.MyProfile()
    local notDamage = NS.CoachTankNotDamage(tp, tprof)
    check("tank: Purifying Brew and Celestial Brew are not damage", notDamage[119582] and notDamage[322507])
    for _, d in ipairs({ "tank", "tank key" }) do
        demo(d)
        local tb = NS.CoachBoard()
        local clean = true
        for _, r in ipairs(tb.blocks[3].rows or {}) do if notDamage[tonumber(r.id)] then clean = false end end
        check(d .. ": your damage lists no mitigation or defensive spell", clean and #(tb.blocks[3].rows or {}) > 0)
    end
end

print("15. task 12c round 3: tank block 1 counts the mitigation buttons")
do
    demo("tank")
    local tp = NS.SelectedPull()
    local tprof = NS.MyProfile and NS.MyProfile()
    local buttons = NS.CoachTankMitigation[tp.specKey].buttons
    local isButton = {}
    for _, id in ipairs(buttons) do isButton[id] = true end
    for bid in pairs(tprof and tprof.tank and tprof.tank.buttons or {}) do isButton[tonumber(bid)] = true end
    local function pull(mit)
        return { kind = "boss", duration = 200, specKey = tp.specKey, mitigation = mit }
    end
    -- no sampler figures: the press rows alone fill the block
    local b = NS.CoachBoard({ rot = realRot(), role = "TANK", pull = pull(nil), prof = tprof }).blocks[1]
    local onlyPress, onlyButtons = true, true
    for _, r in ipairs(b.rows or {}) do
        if r.uptime then onlyPress = false end
        if not isButton[tonumber(r.id)] then onlyButtons = false end
    end
    check("no sampler figures: not grey, the press rows fill it", b.tone ~= "grey" and b.rows and #b.rows > 0 and onlyPress)
    check("the rows are the mitigation buttons only", onlyButtons)
    check("Purifying Brew is counted", (function()
        for _, r in ipairs(b.rows) do if tonumber(r.id) == 119582 then return true end end
        return false end)())
    check("Gift of the Ox's orbs are never a press row", (function()
        for _, r in ipairs(b.rows) do if tonumber(r.id) == 124503 or tonumber(r.id) == 124506 then return false end end
        return true end)())
    local saysWhy = false
    for _, m in ipairs(b.more or {}) do
        if NS.CoachRichText(m):find("hides your buffs", 1, true) then saysWhy = true end
    end
    check("\"Why?\" still says why there is no uptime", saysWhy)
    check("each press row has their 8 in 10", b.rows[1].lo and b.rows[1].hi)
    -- with uptime: uptime first, then the presses. UPDATED Dec 26: the
    -- uptime comes from the presses and each button's active time
    -- (NS.TankUptime), not the sampler's saved figures, which in combat
    -- read nothing. A 10 s buff pressed every 20 s of 200: 50% each.
    local acts, up = {}, pull(nil)
    up.castAt, up.castID = {}, {}
    for bid in pairs(tprof.tank.mitigation) do
        acts[#acts + 1] = { tonumber(bid), 0, "mit", 10 }
        for k = 0, 9 do up.castAt[#up.castAt + 1], up.castID[#up.castID + 1] = k * 20, tonumber(bid) end
    end
    -- UPDATED task 12d follow-up 1: top tanks' figure counted the same way
    -- (ref.counted); the demo profile carries only the logs' own figure
    local cmit = {}
    for bid, ref in pairs(tprof.tank.mitigation) do
        cmit[bid] = setmetatable({ counted = tonumber(ref.pct) }, { __index = ref })
    end
    local uprof = setmetatable({ cdRows = acts, tank = setmetatable({ mitigation = cmit }, { __index = tprof.tank }) },
        { __index = tprof })
    local b2 = NS.CoachBoard({ rot = realRot(), role = "TANK", pull = up, prof = uprof }).blocks[1]
    check("with uptime: its row first, the presses after", b2.rows[1].uptime and b2.rows[2] and not b2.rows[2].uptime)
    check("low uptime: amber, the uptime sentence", b2.tone == "amber"
        and NS.CoachRichText(b2.why):find("Top tanks keep", 1, true) == 1)
    local b3 = NS.CoachBoard({ rot = realRot(), role = "TANK", pull = up,
        prof = setmetatable({ cdRows = acts }, { __index = tprof }) }).blocks[1]
    local anyUp = false
    for _, r in ipairs(b3.rows or {}) do if r.uptime then anyUp = true end end
    check("top tanks' figure not counted the same way: no uptime row, the presses alone", not anyUp
        and b3.rows and #b3.rows > 0)
    -- drawn: sound, with press rows
    local _, _, lines = draw("tank, presses")
    check("drawn: the press rows show \"you\" and \"top\"", has(lines, "a min") and has(lines, "top typical"))
    -- every spec: a button is never in "Your damage"
    for spec, m in pairs(NS.CoachTankMitigation) do
        local nd = NS.CoachTankNotDamage({ specKey = spec }, nil)
        local ok = true
        for _, k in ipairs({ "buttons", "cooldowns", "notPressed" }) do
            for _, id in ipairs(m[k] or {}) do if not nd[id] then ok = false end end
        end
        check(spec .. ": every listed spell is kept off \"Your damage\"", ok)
    end
end

print("16. the owner's tank list calls (Dec 23)")
do
    local function inList(spec, k, id)
        for _, x in ipairs(NS.CoachTankMitigation[spec][k] or {}) do if x == id then return true end end
        return false
    end
    local W = "Warrior:Protection"
    check("Last Stand is a Protection Warrior cooldown, not a button", inList(W, "cooldowns", 12975)
        and not inList(W, "buttons", 12975))
    check("Demoralizing Shout is a Protection Warrior cooldown", inList(W, "cooldowns", 1160)
        and not inList(W, "buttons", 1160))
    check("kept: Celestial Brew, Rune Tap, Soul Barrier", inList("Monk:Brewmaster", "buttons", 322507)
        and inList("Death Knight:Blood", "buttons", 194679) and inList("Demon Hunter:Vengeance", "cooldowns", 263648))
    local V = "Demon Hunter:Vengeance"
    check("Soul Cleave stays in Vengeance's \"Your damage\"", not NS.CoachTankNotDamage({ specKey = V }, nil)[228477])
end

print("13. Deep dive's Execution and Build are unchanged")
do
    demo("dps")
    HindsightCharDB.view = "deep"
    local e = P.draw("EXECUTION")
    local b = P.draw("BUILD")
    check("Deep dive draws no Quick Wins screen", not UI.content.quickWins.__shown)
    -- UPDATED the Deep dive cleanup (owner, Dec 26): Deep dive's Casting is
    -- its own page now, the proof behind Focus: it opens with its question
    check("Deep dive's Execution is the Deep dive page", e:find("\n" .. UI.DD_Q.cooldowns .. "\n", 1, true) ~= nil
        and e:find("\n" .. UI.DD_Q.casting .. "\n", 1, true) ~= nil)
    check("Deep dive's Build has its tree text", b ~= "" and b ~= e)
    HindsightCharDB.view = "focus"
    P.draw("EXECUTION")
    P.draw("SURVIVAL")
    check("another tab hides Quick Wins", not UI.content.quickWins.__shown)
end

-- 14. NEVER "BIG HITS" (owner's follow-up to f328f9c): the defensives'
-- marks are top players' defensive moments, so no Focus or Deep dive
-- screen, for any role, calls them big hits; the words are the tank
-- heading's ("when top players press them") or the lane's ("Top players'
-- defensives"). The source check covers the "?" notes and tooltips too
print("14. never \"big hits\", every role")
do
    local where = {}
    for _, d in ipairs(DEMOS) do
        demo(d)
        HindsightCharDB.view = "focus"
        local s = P.draw("EXECUTION")
        if s:lower():find("big hit", 1, true) then where[#where + 1] = d .. " Focus" end
        HindsightCharDB.view = "deep"
        for _, tab in ipairs({ "OVERVIEW", "SURVIVAL", "EXECUTION", "BUILD" }) do
            s = P.draw(tab)
            if s:lower():find("big hit", 1, true) then where[#where + 1] = d .. " Deep dive " .. tab end
        end
    end
    HindsightCharDB.view = "focus"
    check("no screen says \"big hits\" (6 demos, Focus and Deep dive's 4 pages)", #where == 0, where[1])
    local bad = {}
    for _, f in ipairs({ "Coach", "Rotation", "Theme", "UI", "UI_Build", "UI_Execution", "UI_Overview",
            "UI_Survival", "UI_Timeline", "Core" }) do
        local n = 0
        for line in io.lines("Hindsight/" .. f .. ".lua") do
            n = n + 1
            local code = line:gsub("%-%-.*$", "")
            for str in code:gmatch('"([^"]*)"') do
                if str:lower():find("big hit", 1, true) then bad[#bad + 1] = f .. ".lua:" .. n end
            end
        end
    end
    check("no string in the screens' code says \"big hits\"", #bad == 0, bad[1])
    local tank = NS.COACH_BOARD and NS.COACH_BOARD.TANK
    -- REWRITTEN (owner, Dec 27): the tank's block 2 heading is card 2's
    -- one title for every role, "COOLDOWNS \194\183 WHEN YOU PRESSED THEM"
    -- (was "DEFENSIVES \194\183 WHEN TOP PLAYERS PRESS THEM"); the line keeps
    -- "when top players press them"
    check("the tank's line says \"when top players press them\", its block 2 the one title", tank
        and tank.on:find("defensives when top players press them", 1, true) ~= nil
        and tank.heads[2] == "COOLDOWNS \194\183 WHEN YOU PRESSED THEM", tank and tank.on)
    check("the timeline's lane says \"Top players' defensives\"", UI.DEF_LANE == "Top players' defensives")
end

demo("off")
P.done("harness_quickwins")
