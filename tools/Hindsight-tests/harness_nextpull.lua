-- harness_nextpull.lua
--
-- Coach Summary for the next pull (task 12b; PLAN-2.0; owner, Dec 22):
-- the parts harness_summary doesn't read.
--
--   1. the three cards' chips: coral "N to watch", amber "N to fix", green
--      "k of n on time" or "On track", grey "Not compared"; each a line
--      saying what it counts
--   2. "Why?": two or three sentences in place of the timeline; "Close",
--      or another card's "Why?", puts it back or swaps it; never more than
--      120 words, nothing overlapping
--   3. tooltips: the fix's spell icon, a dot and a missed window show the
--      game's spell tooltip; a chip and a bar a line of ours; none in combat
--   4. a key: no timeline, no "pull" anywhere, Cooldowns "Not compared"
--   5. a healer's casting fix only for a spell top players press whenever
--      it's ready (task 12b part 3), and its "Why?" says so

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local function entry(key)
    for _, e in ipairs(UI.coachLayout or {}) do if e.key == key then return e end end
    return nil
end
local function textOf(key)
    local e = entry(key)
    return e and e.fs and C.visible(e.fs) and P.plain(e.fs.__text) or nil
end
local function draw(name)
    HindsightCharDB.view = "focus"
    print = quiet; P.draw("OVERVIEW"); print = P.realPrint
    local bad, words, lines = C.check(NS)
    check(name .. ": sound, 120 words at most", #bad == 0 and words <= 120, bad[1] or words)
    return lines, words
end

-- a boss pull with three cooldown windows: one on time, one late, one missed
local KEY = "3492-16"
local realSel, realCT, realCoach = NS.SelectedPull, NS.CooldownTiming, NS.Coach
local pull = { encounterID = 3492, difficultyID = 16, duration = 200, diedAt = 150,
    castAt = { 30, 95 }, castID = { 111, 222 } }
local function useTimeline()
    NS.SelectedPull = function() return pull end
    NS.CooldownTiming = function()
        return { any = true, same = true, stop = 150, died = true, ids = { [111] = true, [222] = true, [333] = true },
            rows = { { id = 111, a = 20, b = 40, t = 30, verdict = "on time", judged = true, inside = true },
                     { id = 222, a = 60, b = 80, t = 95, verdict = "late", judged = true },
                     { id = 333, a = 100, b = 110, verdict = "not used", judged = true } } }
    end
    HindsightCharDB.castLog = HindsightCharDB.castLog or {}
    HindsightCharDB.castLog[KEY] = { { ts = 1, dur = 200, alive = 200, out = "w" }, { ts = 2, dur = 150, alive = 150, out = "w" } }
end
local function restore()
    NS.SelectedPull, NS.CooldownTiming, NS.Coach = realSel, realCT, realCoach
    if HindsightCharDB.castLog then HindsightCharDB.castLog[KEY] = nil end
end
local fixItem = { id = "SURVIVAL:repeat:Slam", rung = 2, title = "Watch for Slam", proof = "4 of your last 10 counted deaths",
    check = "Deaths to Slam", basis = "Your own deaths", tab = "SURVIVAL", cause = "Slam" }

-- ============================================================
print("1. the chips")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    useTimeline()
    draw("demo with three windows")
    local np = UI.nextPull
    local cd = np.cards[3]
    -- REWRITTEN (owner, Dec 22): a chip's colour is its news; one window
    -- missed and one late is amber, and says so
    check("Cooldowns: amber, the windows missed and late", cd.tone == "amber" and cd.chip == "1 missed, 1 late", cd.chip)
    -- an area card never repeats the #1 fix (owner, Dec 22): here the #1
    -- fix is Spell 222's late window, so the card shows the next, 333's
    check("the #1 fix here is Spell 222's window (fixture sanity)", np.head.timing and np.head.spellID == 222, np.head.title)
    check("... its title: the first window late or missed that isn't the #1 fix", cd.title == "Spell 333 missed", cd.title)
    check("... the chip drawn amber", P.hasCode(entry("cooldowns.chip").fs.__text, T.gold)
        and P.same(UI.nextParts.cards[3].chip.round.fillColour, T.look.tileAmber))
    -- green only when every window is on time
    local realCT2 = NS.CooldownTiming
    NS.CooldownTiming = function()
        return { any = true, same = true, stop = 150, died = true, ids = { [111] = true, [222] = true },
            rows = { { id = 111, a = 20, b = 40, t = 30, verdict = "on time", judged = true, inside = true },
                     { id = 222, a = 60, b = 80, t = 70, verdict = "on time", judged = true, inside = true } } }
    end
    draw("every window on time")
    check("every window on time: green, 2 of 2 on time", UI.nextPull.cards[3].tone == "green"
        and UI.nextPull.cards[3].chip == "2 of 2 on time"
        and P.same(UI.nextParts.cards[3].chip.round.fillColour, T.look.tileGreen), UI.nextPull.cards[3].chip)
    NS.CooldownTiming = realCT2
    draw("demo with three windows, again")
    local cast = np.cards[2]
    check("Casting: an amber 'N to fix' when there is a fix", cast.tone ~= "amber" or cast.chip:find("^%d+ to fix$") ~= nil, cast.chip)
    local sv = np.cards[1]
    check("Stay alive: coral 'N to watch', green 'On track', or grey 'Not compared'",
        (sv.tone == "coral" and sv.chip:find("^%d+ to watch$")) or (sv.tone == "green" and sv.chip == "On track")
        or (sv.tone == "grey" and sv.chip == "Not compared"), tostring(sv.tone) .. " " .. tostring(sv.chip))
    local allTips = true
    for i = 1, 3 do
        local hit = UI.nextParts.cards[i].chipHit
        allTips = allTips and type(hit.tipLine) == "string" and hit.tipLine ~= "" and hit.__shown ~= false
    end
    check("every chip has a line saying what it counts", allTips)
    -- another difficulty, or no windows: grey "Not compared"
    NS.CooldownTiming = function() return { any = true, same = false, diffName = "Mythic", stop = 150, rows = {} } end
    draw("windows from another difficulty")
    check("windows on another difficulty: grey 'Not compared'", UI.nextPull.cards[3].tone == "grey"
        and UI.nextPull.cards[3].chip == "Not compared"
        and textOf("cooldowns.body") == "Compared on Mythic pulls.", textOf("cooldowns.body"))
    check("... drawn grey", P.same(UI.nextParts.cards[3].chip.round.fillColour, T.look.tileGrey))
    restore()
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
print("2. Why?")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    useTimeline()
    draw("timeline")
    check("the timeline shows (fixture sanity)", UI.nextParts.panel.__shown and (UI.nextParts.pool.dots.used or 0) == 2)
    local cards = UI.nextParts.cards
    local function whyOf(i) return cards[i].whyLink end
    check("Cooldowns has a Why?", whyOf(3).__shown and P.plain(whyOf(3).txt.__text) == "Why?")
    print = quiet; whyOf(3).scripts.OnClick(whyOf(3)); print = P.realPrint
    local _, words = draw("Cooldowns' why")
    local sentences = {}
    for _, e in ipairs(UI.coachLayout) do
        if e.key:find("^last%.why") and e.fs and C.visible(e.fs) then sentences[#sentences + 1] = P.plain(e.fs.__text) end
    end
    check("two or three sentences in place of the timeline", #sentences >= 2 and #sentences <= 3
        and (UI.nextParts.pool.dots.used or 0) == 0, #sentences)
    -- the card's item is now Spell 333's missed window (the #1 fix is 222's)
    check("what top players do, and what you did", sentences[1]
        == "9 in 10 top players press Spell 333 between 1:40 and 1:50. You didn't press it.", sentences[1])
    check("what to try: right after the cooldown you pressed on time nearby, or by the window's end",
        sentences[2] == "Next pull, press it by 1:50.", sentences[2])
    check("its heading says whose why", textOf("last.head") == "COOLDOWNS: WHY")
    check("the link now says Close", P.plain(whyOf(3).txt.__text) == "Close")
    -- another card's Why? swaps it
    local other
    for i = 1, 2 do if cards[i].whyLink.__shown then other = i end end
    if other then
        print = quiet; whyOf(other).scripts.OnClick(whyOf(other)); print = P.realPrint
        draw("another card's why")
        check("another card's Why? swaps it", textOf("last.head") == UI.nextPull.cards[other].label .. ": WHY")
        print = quiet; whyOf(other).scripts.OnClick(whyOf(other)); print = P.realPrint
    else
        print = quiet; whyOf(3).scripts.OnClick(whyOf(3)); print = P.realPrint
    end
    draw("closed")
    check("Close puts the timeline back", textOf("last.head") == "LAST PULL" and (UI.nextParts.pool.dots.used or 0) == 2)
    restore()
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
print("3. tooltips, never in combat")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    useTimeline()
    draw("tooltips")
    local tipSpell, tipText, shown
    local GT = GameTooltip
    local realSet, realText, realShow, realOwner = GT.SetSpellByID, GT.SetText, GT.Show, GT.SetOwner
    GT.SetSpellByID = function(_, id) tipSpell = id end
    GT.SetText = function(_, t) tipText = t end
    GT.Show = function() shown = true end
    GT.SetOwner = function() end
    local function hover(f)
        tipSpell, tipText, shown = nil, nil, false
        f.scripts.OnEnter(f)
        return tipSpell, tipText, shown
    end
    local head = UI.nextPull.head
    local card = UI.nextParts.card
    local sid = hover(card.iconHit)
    check("the fix's icon: the game's tooltip for its spell", head.spellID and sid == head.spellID and shown,
        tostring(sid) .. " / " .. tostring(head.spellID))
    local dot = UI.nextParts.pool.dots[1]
    sid = hover(dot)
    check("a dot: the game's tooltip for what you pressed", sid == 111 and shown, sid)
    local ring = UI.nextParts.pool.rings[1]
    sid = hover(ring)
    check("a missed window: the game's tooltip for its spell", sid == 333 and shown, sid)
    local _, line = hover(UI.nextParts.cards[3].chipHit)
    check("a chip: one line saying what it counts", line == UI.nextPull.cards[3].tip and shown, line)
    _, line = hover(UI.nextParts.pool.bars[2])
    check("a bar: the pull and how long you stayed in it", line == "Pull 2: alive 2:30", line)
    -- the other Focus screens: Stay Alive's and Quick Wins' fix cards
    print = quiet; P.draw("EXECUTION"); print = P.realPrint
    -- UPDATED task 12c (owner's brief, Dec 22): Quick Wins has no fix card
    -- now; the first row drawn, in any block, carries its spell's icon
    local qc
    for n = 1, 3 do
        local qb = UI.quickParts and UI.quickParts.blocks and UI.quickParts.blocks[n]
        local ic = qb and qb.__shown and qb.pool.icons[1]
        if not qc and ic and ic.__shown and ic.spellID then qc = ic end
    end
    sid = qc and qc.__shown and hover(qc)
    check("Quick Wins' first row: the game's tooltip on its icon too", sid ~= nil and sid == (qc and qc.spellID) and shown,
        tostring(sid))
    print = quiet; P.draw("OVERVIEW"); print = P.realPrint
    -- in combat: nothing
    local realCombat = InCombatLockdown
    InCombatLockdown = function() return true end
    sid, line, shown = hover(card.iconHit)
    local a = shown
    hover(dot); local b = shown
    hover(UI.nextParts.cards[3].chipHit); local c = shown
    InCombatLockdown = realCombat
    check("in combat: no tooltip anywhere", not a and not b and not c)
    GT.SetSpellByID, GT.SetText, GT.Show, GT.SetOwner = realSet, realText, realShow, realOwner
    restore()
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
print("4. a key")
do
    print = quiet; NS.DemoToggle("dps key"); print = P.realPrint
    local lines = draw("a key")
    check("no timeline in a key", UI.nextPull.timeline == nil and not UI.nextParts.panel.__shown)
    check("Cooldowns: Not compared, on raid bosses", UI.nextPull.cards[3].chip == "Not compared"
        and textOf("cooldowns.body") == "Cooldown timing is compared on raid bosses.", textOf("cooldowns.body"))
    local said = table.concat(lines, " ")
    for _, c in ipairs(UI.nextPull.cards) do
        for _, w in ipairs(c.why or {}) do for _, q in ipairs(w) do said = said .. q[1] end end
        said = said .. " " .. tostring(c.tip)
    end
    check("no 'pull' anywhere", not said:lower():find("pull", 1, true), said)
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
print("5. a healer's casting fix, and its why")
do
    local ready = { id = 1, name = "Ready Bolt", mine = 1, p10 = 4.0, p50 = 4.4, p90 = 4.8, kind = "typical" }
    local wide = { id = 2, name = "Wide Heal", mine = 1, p10 = 2.0, p50 = 4.0, p90 = 6.0, kind = "typical" }
    check("narrow next to their typical: pressed whenever ready", NS.CoachReadyCast(ready) == true)
    check("wide: depends on what needs healing", NS.CoachReadyCast(wide) == false)
    check("'depends on the fight' never", NS.CoachReadyCast({ p10 = 4, p50 = 4.4, p90 = 4.8, kind = "contextual" }) == false)
    print = quiet; NS.DemoToggle("healer"); print = P.realPrint
    draw("healer demo")
    local cast = UI.nextPull.cards[2]
    local head = UI.nextPull.head
    check("the healer demo has a casting fix (a spell pressed whenever ready)", cast.tone == "amber", cast.chip)
    -- the demo's one casting fix is the #1 fix, and an area card never
    -- repeats the #1 fix (owner, Dec 22): the card says "On track", in
    -- green, and has no why of its own. (Its "press it whenever it's
    -- ready" sentence was this card's why; with a second fix it returns.)
    check("... it's the #1 fix", head.tab == "EXECUTION" and not head.timing and head.spellID ~= nil, head.title)
    -- REWRITTEN (owner, Dec 22): a chip's count is shown in its card, so
    -- the one fix is named, as the #1 fix, with no title of its own
    -- UPDATED (owner, Dec 23): the card counts every row below range, in
    -- Quick Wins' order (NS.CoachCastRows), not the coach's two fixes; the
    -- healer demo has a second row below, so the card names that one
    local rows, nBelow = NS.CoachCastRows(NS.RotationDiff(), NS.CoachCastKeep("HEALER"))
    if nBelow <= 1 then
        check("... so the card doesn't repeat it: it names it as the #1 fix",
            cast.title == nil and #cast.lines == 1
            and NS.CoachRichText(cast.lines[1]):find("^Only .+, your #1 fix%. Everything else is inside their range%.$") ~= nil,
            cast.lines and cast.lines[1] and NS.CoachRichText(cast.lines[1]))
    else
        local nextRow
        for _, r in ipairs(rows) do if r.state == "below" and r.id ~= head.spellID and not nextRow then nextRow = r end end
        local want = (nBelow - 1 > 0) and string.format("%d more below range.", nBelow - 1) or "Everything else is inside their range."
        check("... so the card doesn't repeat it: it names the next row below, and counts the rest",
            nextRow and cast.spellID == nextRow.id and cast.chip == nBelow .. " to fix"
            and NS.CoachRichText(cast.lines[2]) == want, tostring(cast.title) .. " / " .. tostring(cast.chip))
    end
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
-- (owner, Dec 22 screenshots) Rewind and Time Spiral drew as one blob:
-- windows 1 s apart sit on rows of their own, and nothing overlaps
print("6. the timeline's rows: windows 1 s apart never overlap")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    NS.SelectedPull = function()
        return { encounterID = 3492, difficultyID = 16, duration = 200, diedAt = 188,
            castAt = { 106, 107.5, 20, 60 }, castID = { 111, 222, 444, 555 } }
    end
    NS.CooldownTiming = function()
        return { any = true, same = true, stop = 188, died = true, ids = { [111] = true, [222] = true },
            rows = { { id = 111, a = 106, b = 110, t = 106, verdict = "on time", judged = true, inside = true },
                     { id = 222, a = 107, b = 111, verdict = "not used", judged = true } } }
    end
    HindsightCharDB.castLog = HindsightCharDB.castLog or {}
    HindsightCharDB.castLog[KEY] = { { ts = 1, dur = 200, alive = 188, out = "w" } }
    draw("windows 1 s apart")
    local tl = UI.nextPull.timeline
    check("two rows, one a spell", tl and #tl.rows == 2 and tl.rows[1].id ~= tl.rows[2].id)
    local pool = UI.nextParts.pool
    local ys = {}
    for i = 1, pool.bands.used or 0 do
        local b = pool.bands[i]
        ys[#ys + 1] = { y = b.__y, h = b.__h, row = b.hindsightBand.row }
    end
    check("each window on its own row", #ys == 2 and ys[1].row ~= ys[2].row)
    check("... the rows apart by more than a band", #ys == 2 and math.abs(ys[1].y - ys[2].y) >= ys[1].h + 4,
        #ys == 2 and math.abs(ys[1].y - ys[2].y))
    check("the missed window: a ring on Spell 222's row", (pool.rings.used or 0) == 1
        and tl.rows[pool.rings[1].hindsightMissed.row].id == 222)
    -- presses of cooldowns with no window: no dot is drawn for a spell
    -- that isn't a cooldown, and the death line runs through every row
    local np = UI.nextParts
    check("the death: one coral line through every row", np.deathLine.__shown
        and np.deathLine.__h >= 2 * UI.NEXT_LOOK.rowMin)
    check("the axis right under the last row", (function()
        local e = entry("last.tick0")
        local lastRow = entry("last.name" .. #tl.rows) or entry("last.name.other")
        return e and lastRow and e.y > lastRow.y and e.y - lastRow.y <= UI.NEXT_LOOK.rowMax + 24 end)())
    restore()
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
print("7. talents first, before the night's first pull")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    NS.Coach = function()
        return { { id = "BUILD:talents", rung = 6, title = "Check 4 talents", tab = "BUILD", nightsFirst = true,
            proof = "At least 21 of 25 top players take each", check = "Talents on the next pull",
            talents = { { name = "Rescue", icon = 4622460, spellID = 370665 }, { name = "Draconic Instincts" },
                { name = "Blast Furnace" }, { name = "Unravel" } } } }
    end
    -- UPDATED Dec 25 (owner): "Before your first pull today", or in the
    -- evening "Before tonight's first pull"; both, by the clock
    local realEve = NS.IsEvening
    NS.IsEvening = function() return false end
    draw("talents first, by day")
    check("by day, the context says why talents lead", UI.nextPull.context == "Before your first pull today", UI.nextPull.context)
    check("by day, the card shows \"Before your first pull today\"", UI.nextParts.card.ctx.__shown
        and P.plain(UI.nextParts.card.ctx.__text or "") == "Before your first pull today", UI.nextParts.card.ctx.__text)
    NS.IsEvening = function() return true end
    draw("talents first")
    NS.IsEvening = realEve
    local np = UI.nextPull
    check("the context says why talents lead", np.context == "Before tonight's first pull", np.context)
    check("the proof names them", NS.CoachRichText(np.why or {})
        == "Rescue, Draconic Instincts, Blast Furnace and Unravel. At least 21 of 25 top players take each.",
        NS.CoachRichText(np.why or {}))
    check("the icon is the first talent's", UI.nextParts.card.icon.texture == 4622460
        and UI.nextParts.card.iconHit.spellID == 370665)
    -- Dec 23 (owner): the context line is on the card, and Deep dive's
    -- lead names the talents too
    check("the card shows \"Before tonight's first pull\"", UI.nextParts.card.ctx.__shown
        and P.plain(UI.nextParts.card.ctx.__text or "") == "Before tonight's first pull",
        UI.nextParts.card.ctx.__text)
    -- RETIRED the Deep dive cleanup (owner, Dec 26): Coach Summary's Deep
    -- dive drops the FOR NEXT PULL box (Focus is the short version), so
    -- this card is drawn once, in Focus, and Deep dive can't word it
    -- differently. The talents themselves are Talents' Deep dive rows
    -- (harness_buildlist, harness_deepdive).
    HindsightCharDB.view = "deep"
    local deep = P.draw("OVERVIEW")
    HindsightCharDB.view = "focus"
    check("Deep dive's Coach Summary draws no second card", not deep:find("FOR NEXT PULL", 1, true)
        and not deep:find("Before tonight's first pull", 1, true))
    restore()
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
print("8. a card: one link under its text, Why? beside its title")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    useTimeline()
    draw("cards")
    local any = false
    for _, k in ipairs({ "survival", "casting", "cooldowns" }) do
        local why, title, body, link = entry(k .. ".why"), entry(k .. ".title"), entry(k .. ".body"), entry(k .. ".link")
        if why and title then
            any = true
            check(k .. ": Why? on the title's row, at its right", math.abs(why.y - title.y) <= 8 and why.x >= title.x + title.w)
        end
        check(k .. ": the link right under the text", link and body and link.y >= body.y + body.h
            and link.y - (body.y + body.h) <= 16, link and body and (link.y - (body.y + body.h)))
    end
    check("a Why? to test (fixture sanity)", any)
    restore()
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
print("9. Stay alive's line never starts with the #1 fix (owner, Dec 22)")
do
    local realSv, realKey = NS.CoachSurvival, NS.SelectedDeathKey
    NS.SelectedDeathKey = nil
    NS.CoachSurvival = function()
        return { summary = { countedClusters = { { name = "Slam", members = { { t = 97 } } },
                                                 { name = "Sting", members = { { t = 141 } } },
                                                 { name = "Bite", members = { { t = 160 } } } } },
                 top = { cause = "Slam" } }
    end
    NS.Coach = function() return { fixItem } end
    local np = NS.CoachNextPull()
    local sv = np.cards[1]
    local line = NS.CoachRichText(sv.lines[1] or {})
    check("the title is the next cause, not the #1 fix", sv.title == "Sting at 2:21", sv.title)
    check("the line doesn't start with the #1 fix", line:find("^Slam") == nil, line)
    check("... and says the #1 fix is above, and the other cause to watch",
        line == "A death that counted on this boss. Slam is your #1 fix above. Also Bite.", line)
    NS.CoachSurvival, NS.SelectedDeathKey = realSv, realKey
end

restore()
P.done("harness_nextpull")
