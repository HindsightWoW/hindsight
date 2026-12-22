-- harness_quickwins.lua
--
-- Quick Wins in Focus (release 1, task 9; SPEC-2.0, "The screens").
-- One screen for casting and talents, for EXECUTION and BUILD alike:
--
--   - the rail's Casting and Talents sub-rows show only in Deep dive;
--     SetTab("BUILD") and the old slash commands still open Quick Wins
--   - casting: at most two fixes, by the coach's own rules (rung 3's
--     cooldowns, then rung 4's casts); healers and tanks get cooldowns
--     only; then "n others look good", counting only what was compared,
--     and clicking it opens them in Deep dive
--   - talents: each missing one with its icon and "x of y take it", four
--     at most, then "and n more"; one line naming the talents you take
--     that none of them do
--   - the talent string in a selected text box, "Press Ctrl+C", labelled
--     as one top player's build; hover shows the game's talent tooltip
--   - casting not compared: left out, with one grey line saying when it
--     will be; never "I don't know"
--   - nothing to change: said calmly
--   - 90 words at most without the talent string, 12 px or larger, no
--     overlap
--   - Deep dive's Execution and Build are unchanged

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local SHOW = os.getenv("HS_SHOW_SCREENS")   -- print each screen (the report)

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
local function sound(name, tab)
    local bad, words, lines = draw(name, tab)
    check(name .. ": nothing overlaps, runs out of its box or is under 12 px", #bad == 0, bad[1])
    check(name .. ": under 90 words", words < 90, words)
    local text = table.concat(lines, "\n"):lower()
    check(name .. ": never \"I don't know\", \"not compared\" or \"too few\"",
        not text:find("i don't know", 1, true) and not text:find("not compared", 1, true)
        and not text:find("too few", 1, true))
    return lines, words
end
local function has(lines, s)
    for _, l in ipairs(lines) do if l:find(s, 1, true) then return true end end
    return false
end
local function count(lines, pat)
    local n = 0
    for _, l in ipairs(lines) do if l:find(pat) then n = n + 1 end end
    return n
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
    check("it shows casting and talents", has(a, "CASTING") and has(a, "MISSING TALENTS"))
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

print("2. each role's demo")
local DEMOS = { "dps", "healer", "tank", "dps key", "healer key", "tank key" }
for _, d in ipairs(DEMOS) do
    demo(d)
    local lines = sound("demo " .. d)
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
    -- the count is the rows compared and in or over the range
    local g = NS.ExecutionGroups(NS.RotationDiff(), true)
    local n = 0
    for _, k in ipairs({ "inside", "above" }) do
        for _, r in ipairs(g[k]) do
            if q.role == "DAMAGER" or r.perFight or (q.role == "HEALER" and NS.CoachReadyCast(r)) then n = n + 1 end
        end
    end
    check(d .. ": the count is what was really compared (" .. n .. ")", q.casting.good == n)
    check(d .. ": the line says it", n == 0 or has(lines, tostring(n) .. (#q.casting.fixes > 0 and " other" or " abilit")))
    -- the fixes are the coach's own: Coach Summary's casting item is the first
    local coach = NS.Coach()
    for _, it in ipairs(coach) do
        if it.rung == 3 or it.rung == 4 then
            check(d .. ": the coach's casting fix is shown first", q.casting.fixes[1] and q.casting.fixes[1].id == it.id)
            break
        end
    end
end

print("3. talents: icon, \"x of y take it\", four at most, and the points to move")
do
    demo("dps")
    local of = realDiff().samples
    withDiff(function(d)
        d.missing = talents(6, d.samples)
        d.extra = { { name = "Odd Pick", count = 0 }, { name = "Rare Pick", count = 3 }, { name = "Unseen", count = nil } }
    end)
    local lines = sound("six missing")
    check("four rows, then \"and 2 more\"", count(lines, " take it$") == 4 and has(lines, "and 2 more"))
    check("each row says \"x of y take it\"", has(lines, "Talent A  |  " .. of .. " of " .. of .. " take it"))
    -- wording from the owner after task 9: "A · B · +2 more. None of them take these."
    -- REWRITTEN in task 10c: the points to move are their own panel on the
    -- right (QuickWins.html): a heading, the owner's line "None of them take
    -- these", then one row a talent, with its icon. Was one sentence.
    local ep = UI.quickParts.extra
    local named = {}
    for _, r in ipairs(ep.rows) do if r.name.__shown then named[#named + 1] = P.plain(r.name.__text) end end
    check("the points to move name only what none of them take",
        has(lines, "POINTS TO MOVE") and has(lines, "None of them take these")
        and table.concat(named, "|") == "Odd Pick|Unseen" and not has(lines, "Rare Pick")
        and ep.rows[1].icon.__shown and ep.rows[2].icon.__shown and not ep.more.__shown, table.concat(named, "|"))
    local tp = UI.quickParts.talents
    check("each row has its icon", tp.rows[1].icon.__shown and tp.rows[4].icon.__shown)
    -- hover: the game's own talent tooltip
    local asked
    local was = GameTooltip.SetSpellByID
    rawset(GameTooltip, "SetSpellByID", function(self, id) asked = id; return self end)
    tp.rows[2].scripts.OnEnter(tp.rows[2])
    rawset(GameTooltip, "SetSpellByID", was)
    check("hover shows the game's tooltip for that talent", asked == 5002, asked)
    -- the talent string
    local eb = UI.quickParts.build.eb
    check("the talent string is in a text box", eb.__shown and eb.__text ~= "" and eb.__text == realDiff().loadout)
    check("labelled as one top player's build, with Ctrl+C", has(lines, "ONE TOP PLAYER'S BUILD") and has(lines, "Ctrl+C"))
    eb.scripts.OnMouseUp(eb)
    check("clicking it selects it (read-only, no length cap)", eb.scripts.OnTextChanged ~= nil)
    check("its text is 12 px", (eb.__fontSize or 0) >= 12, eb.__fontSize)
    restore()
end

print("4. a Heroic pull")
do
    demo("dps")
    withRot(function(r) r.difficultyID = 15; r.difficulty = "Heroic" end)
    local lines = sound("Heroic pull")
    check("casting is left out, with when it will be compared",
        has(lines, "Casting is compared on Mythic pulls") and not has(lines, "look good"))
    check("Mythic talents are optional, never a fix", has(lines, "OPTIONAL: WHAT MYTHIC PLAYERS RUN")
        and not has(lines, "MISSING TALENTS") and not has(lines, "Points to move"))
    check("the coach makes no fix of it", #NS.CoachQuickWins().casting.fixes == 0)
    restore()
end

print("5. a short Mythic pull with four missing talents")
do
    demo("dps")
    withRot(function(r) r.window = 100; r.windowKind = "death"; r.shortWindow = true end)
    withDiff(function(d) d.missing = talents(4, d.samples) end)
    local lines = sound("short pull, four missing")
    check("casting: one grey line, no fix and no count", has(lines, "Casting is compared after 3 minutes alive")
        and not has(lines, "look good") and #NS.CoachQuickWins().casting.fixes == 0)
    -- REWRITTEN in task 10c: the look's secondary grey (T.text2), beside a
    -- grey tile, never green or gold (was T.muted)
    check("the grey line is grey", (function()
        local fs = UI.quickParts.castWait
        local tile = UI.quickParts.cast.tile
        return fs.__shown and P.hasCode(fs.__text, T.text2) and not P.hasCode(fs.__text, T.green)
            and not P.hasCode(fs.__text, T.gold) and tile.glyph and tile.glyph.__shown
    end)())
    -- (the talents' own "and n more" is read from their panel: the points
    -- to move have theirs on the right)
    local rowsShown = 0
    for _, r in ipairs(UI.quickParts.talents.rows) do
        if r.__shown and P.plain(r.count.__text):find(" take it$") then rowsShown = rowsShown + 1 end
    end
    check("four talents, no \"and n more\"", rowsShown == 4 and not has(lines, "and 0 more")
        and not UI.quickParts.talents.more.__shown, rowsShown)
    restore()
end

print("6. not compared, for each reason: one grey line, never \"I don't know\"")
do
    demo("dps")
    local cases = {
        { "E9", function(r) r.castSamples = 3 end, "Casting is compared when more top players' logs are in" },
        { "E8 level", function(r) r.belowMaxLevel = { level = 80, cap = 90 } end, "Casting is compared at level 90" },
        { "E8 blend", function(r) r.scores = r.scores or {}; r.scores.blended = true end,
            "Casting is compared when top players' data is split by hero tree" },
        { "E7 pull", function(r) r.shortWindow = true; r.windowKind = "pull" end, "Casting is compared after 3 minutes alive" },
    }
    for _, c in ipairs(cases) do
        withRot(c[2])
        local lines = sound("not compared, " .. c[1])
        check(c[1] .. ": " .. c[3], has(lines, c[3]) and not has(lines, "look good"))
        restore()
    end
    NS.RotationDiff = function() return nil end
    local lines = sound("no pull yet")
    check("no pull: after your first pull", has(lines, "Casting is compared after your first pull"))
    restore()
end

print("7. \"n others look good\" opens them in Deep dive")
do
    demo("dps")
    draw("dps")
    local good = UI.quickParts.good
    check("the line is shown, in the link colour", good.__shown and P.hasCode(good.txt.__text, T.action))
    print = quiet; good.scripts.OnClick(good); print = P.realPrint
    check("clicking it opens Deep dive's Execution", NS.ViewMode() == "deep" and NS.activeTab == "EXECUTION")
    HindsightCharDB.view = "focus"
end

print("8. nothing to change, said calmly")
do
    demo("dps")
    withRot(allInside)
    withDiff(function(d) d.missing = {}; d.extra = {} end)
    local lines = sound("nothing to change")
    local q = NS.CoachQuickWins()
    check("the coach says nothing to change", q.nothing == true and #q.casting.fixes == 0)
    check("a calm card first", lines[1] == "ON TRACK" and has(lines, "Nothing to change")
        and has(lines, "Your casting and talents are in line with top players"))
    check("and the parts say why", has(lines, "abilities look good") and has(lines, "TALENTS")
        and not has(lines, "MISSING TALENTS") and has(lines, "You take every talent most top players take"))
    check("no talent string with nothing to take", not UI.quickParts.build.__shown)
    restore()
    -- healers and tanks are compared on cooldowns: the card says so
    for _, d in ipairs({ "healer", "tank" }) do
        demo(d)
        withRot(allInside)
        withDiff(function(x) x.missing = {}; x.extra = {} end)
        local l = sound("nothing to change, " .. d)
        check(d .. ": \"Your cooldowns and talents are in line with top players\"",
            has(l, "Your cooldowns and talents are in line with top players"))
        restore()
    end
end

print("8b. more than three to move: \"+n more\"")
do
    demo("dps")
    withDiff(function(d)
        d.missing = talents(2, d.samples)
        d.extra = {}
        for i = 1, 5 do d.extra[i] = { name = "Pick " .. i, count = 0 } end
    end)
    local lines = sound("five to move")
    -- REWRITTEN in task 10c: one row a talent, in order, as many as the
    -- column has the height for, then "and n more" for the rest (was one
    -- sentence with three names and "+2 more")
    local ep = UI.quickParts.extra
    local named = {}
    for _, r in ipairs(ep.rows) do if r.name.__shown then named[#named + 1] = P.plain(r.name.__text) end end
    local inOrder = #named >= 1
    for i, nm in ipairs(named) do if nm ~= "Pick " .. i then inOrder = false end end
    check("Points to move: the first picks in order, then \"and n more\" for the rest",
        inOrder and has(lines, "None of them take these") and ep.more.__shown
        and P.plain(ep.more.__text) == "and " .. (5 - #named) .. " more", table.concat(named, "|"))
    restore()
end

print("9. healers: cooldowns, and casts top players press whenever they're ready")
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
end

print("10. Deep dive's Execution and Build are unchanged")
do
    demo("dps")
    HindsightCharDB.view = "deep"
    local e = P.draw("EXECUTION")
    local b = P.draw("BUILD")
    check("Deep dive draws no Quick Wins screen", not UI.content.quickWins.__shown)
    check("Deep dive's Execution is the 1.10.4 tab", e:find("Counted", 1, true) ~= nil)
    check("Deep dive's Build has its tree text", b ~= "" and b ~= e)
    HindsightCharDB.view = "focus"
    P.draw("EXECUTION")
    P.draw("SURVIVAL")
    check("another tab hides Quick Wins", not UI.content.quickWins.__shown)
end

demo("off")
P.done("harness_quickwins")
