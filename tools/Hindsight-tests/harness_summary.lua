-- harness_summary.lua
--
-- Coach Summary in Focus (release 1, task 7; SPEC-2.0, "The screens"),
-- REWRITTEN for task 12b (owner, Dec 22; look/screens/next-pull.png): the
-- #1 fix with why and a link to the next item, three cards (Stay alive,
-- Casting, Cooldowns) each with a chip and "Why?", then the last pull's
-- timeline and tonight's pulls; 120 words at most (was 90), no
-- overlapping text. "After that" and Recent pulls are gone; their checks
-- are rewritten below, each with its reason.
--
--   - every line of advice comes from NS.Coach() and its follow-up: the
--     screen shows what it is handed and works out none of its own
--   - "how last pull's fix went" only for a followed death fix; for any
--     other fix the line is absent, with no gap and no "not tracked"
--   - rung 7 is a calm card and recent pulls, with no filler advice
--   - fewer than two smaller items: only those there are, no empty box
--   - recent pulls: time and what killed you, coral for deaths that
--     counted, and only the true best marked
--   - clicking the fix or an item opens its tab
--   - the spec's colours: amber (gold) the fix, green fixed or on track,
--     coral deaths; text 12 px or larger
--   - the look (task 10c, LOOK.md): the card's border amber for a fix,
--     green fixed or on track, plain otherwise; its icon or tile; the
--     follow-up bars; a bar per recent pull (harness_coachlook has more)
--   - long spell names, the window's limits, every role's demo, the first
--     run (all 96 set A pulls: coach_report.py, the same check)
--
-- The layout is read by summary_check.lua, which measures the text itself
-- on the generous side, so a box that reserved too little shows as text
-- running into the next one.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
-- the window is open, as when a reader looks: the prelude leaves it
-- hidden, and a hidden window shows no text at all
print = quiet; NS.Frame:Show(); print = P.realPrint

local SHOW = os.getenv("HS_SHOW_SCREENS")   -- print each screen (the report)

local function draw(name)
    HindsightCharDB.view = "focus"
    P.draw("OVERVIEW")
    local bad, words, lines = C.check(NS)
    if SHOW then
        P.realPrint("  == " .. name .. ": " .. words .. " words")
        for _, l in ipairs(lines) do P.realPrint("     " .. l) end
    end
    return bad, words, lines
end
local function sound(name)
    local bad, words, lines = draw(name)
    check(name .. ": nothing overlaps, runs out of its box or is under 12 px", #bad == 0, bad[1])
    -- UPDATED task 12b (owner, Dec 22): 120 words on this screen (was 90)
    check(name .. ": 120 words at most", words <= 120, words)
    return lines, words
end
local function entry(key)
    for _, e in ipairs(UI.coachLayout or {}) do if e.key == key then return e end end
    return nil
end
local function textOf(key)
    local e = entry(key)
    return e and e.fs and C.visible(e.fs) and e.fs.__text or nil
end
local function has(lines, s)
    for _, l in ipairs(lines) do if l:find(s, 1, true) then return true end end
    return false
end
local function allText()
    local t = {}
    for _, e in ipairs(UI.coachLayout or {}) do
        if e.fs and C.visible(e.fs) then t[#t + 1] = e.fs.__text end
    end
    return table.concat(t, "\n")
end

-- ---- saved history for Ula'tek on Mythic, the way the game keeps it --------
local KEY = "3492-16"
local function pull(dur, kill, deaths, others)
    local ds, gd = {}, {}
    for _, d in ipairs(deaths or {}) do
        ds[#ds + 1] = { t = d[1], cause = d[2], spellName = d[2] }
        gd[#gd + 1] = { name = "Tester", t = d[1] + 0.3 }
    end
    for j, t in ipairs(others or {}) do gd[#gd + 1] = { name = "Raider" .. j, t = t } end
    table.sort(gd, function(a, b) return a.t < b.t end)
    return { duration = dur, success = kill, deaths = ds, groupDeaths = gd, groupSize = 20 }
end
local function useHistory(pulls)
    HindsightCharDB.coachFollow = {}
    for i, p in ipairs(pulls) do
        p.ts = 1000 + i
        p.date = string.format("2026-12-01 20:%02d", i % 60)
    end
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
    for _, e in ipairs(NS.Encounters()) do
        if tostring(e.id) == "3492" then
            print = quiet; NS.SetEncounter(e.id); print = P.realPrint
        end
    end
end
-- the follow-up moved on pull by pull, as MM_Core's EndPull does
local function replay(pulls)
    useHistory({})
    local enc = { key = KEY, name = "Ula'tek", pulls = {} }
    for i, p in ipairs(pulls) do
        p.ts, p.date = 1000 + i, string.format("2026-12-01 20:%02d", i % 60)
        enc.pulls[#enc.pulls + 1] = p
        NS.CoachAfterPull(KEY, enc)
    end
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
end
local function clearHistory() MythicMirrorCharDB.encounters[KEY] = nil; HindsightCharDB.coachFollow = {} end

local realCoach = NS.Coach
local function handed(items) NS.Coach = function() return items end end
local function engine() NS.Coach = realCoach end

-- ============================================================
print("1. every role's demo, and the first run")
-- REWRITTEN for task 10: before the first pull, Coach Summary is the
-- first-run screen (one sentence and "See an example"), not the calm card
-- it showed after task 7. harness_firstrun_focus covers it in full.
HindsightCharDB.view = "focus"
P.draw("OVERVIEW")
local fbad, fwords, firstLines = C.check(NS, UI.content.firstRun)
check("first run: sound, under 90 words", #fbad == 0 and fwords < 90, fbad[1] or fwords)
check("first run: the sentence and the button, no card", has(firstLines, UI.FIRST_RUN_TEXT)
    and has(firstLines, "See an example") and not has(firstLines, "Keep going. Nothing stands out.")
    and not (UI.content.coachSummary and UI.content.coachSummary.__shown))
for _, sc in ipairs({ "dps", "healer", "tank", "dps key", "healer key", "tank key" }) do
    print = quiet; NS.DemoToggle(sc); print = P.realPrint
    local lines = sound("demo " .. sc)
    check("demo " .. sc .. ": shows the coach's headline", has(lines, (NS.Coach()[1] or {}).title or "?"))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
print("2. what is on screen is what NS.Coach() handed it")
do
    useHistory({ pull(200, false, {}, {}), pull(180, false, {}, {}) })
    local items = {
        -- UPDATED task 12b: a casting item carries its spell, as the coach's do
        { id = "a", rung = 3, title = "Use Alpha Strike more", proof = "You used it 1 time; top players 4 or more",
          check = "Uses of Alpha Strike", basis = "Top players on Mythic", tab = "EXECUTION", spellID = 1, name = "Alpha Strike" },
        { id = "b", rung = 5, title = "Watch for Beta Wave", proof = "It killed you at 1:10 on the last pull",
          check = "Deaths to Beta Wave", basis = "Your own deaths", tab = "SURVIVAL", cause = "Beta Wave" },
        { id = "c", rung = 6, title = "Check 2 talents", proof = "All 20 top players take each",
          check = "Talents on the next pull", basis = "Top players on Mythic", tab = "BUILD" },
    }
    handed(items)
    local lines = sound("three items handed in")
    check("the headline is item 1, verbatim", P.plain(textOf("card.title") or "") == items[1].title)
    -- REWRITTEN task 12b (owner, Dec 22): under the title the card says
    -- why in a sentence (what top players do, what you did), from the
    -- proof's own figures; item 2 is a quiet link ("Or ..."), and the
    -- smaller items' boxes are gone (three cards stand under the fix)
    local why = P.plain(textOf("card.proof") or "")
    check("its why: the proof's figures and the spell", why == "Top players use Alpha Strike 4 times or more. You used it 1 time.", why)
    check("item 2 is the quiet link, in its own words", P.plain(textOf("card.next") or "") == "Or watch for Beta Wave",
        P.plain(textOf("card.next") or ""))
    check("item 3 and the proofs of 2 and 3 are not on screen", not has(lines, items[3].title)
        and not has(lines, items[2].proof) and not has(lines, items[3].proof))
    check("three cards: Stay alive, Casting, Cooldowns", P.plain(textOf("survival.label") or "") == "STAY ALIVE"
        and P.plain(textOf("casting.label") or "") == "CASTING" and P.plain(textOf("cooldowns.label") or "") == "COOLDOWNS")
    -- nothing on screen but what NS.Coach and NS.CoachNextPull handed it,
    -- the labels and the clocks
    local corpus = {}
    local function add(x) if x and x ~= "" then corpus[#corpus + 1] = P.plain(x) end end
    local function rich(parts)
        local t = {}
        for _, q in ipairs(parts or {}) do t[#t + 1] = q[1] end
        return table.concat(t)
    end
    local np = UI.nextPull
    add(np.context); add(np.orLink); add(np.why and rich(np.why))
    -- UPDATED Dec 28 (owner): the dashes' label is the coach's too
    add(np.pipsLabel)
    for _, it in ipairs(items) do add(it.title); add(it.proof) end
    for _, c in ipairs(np.cards) do
        add(c.label); add(c.chip); add(c.title); add(c.link)
        local l = c.lines or {}
        add(l[1] and rich(l[1])); add(l[2] and rich(l[2]))
        if l[1] and l[2] then add(rich(l[1]) .. " " .. rich(l[2])) end
    end
    if np.tonight then add(rich(np.tonight.text)) end
    for _, m in ipairs(np.timeline and np.timeline.missed or {}) do add(m.name) end
    for _, d in ipairs(np.timeline and np.timeline.dots or {}) do add(d.name) end
    local fixed = { ["YOUR #1 FIX FOR NEXT PULL"] = true, ["Open Quick Wins"] = true, ["Why?"] = true,
        -- UPDATED Dec 23 (owner): the legend says what white dots are
        ["LAST PULL"] = true, ["Blue: when 9 in 10 top players press it  \194\183  White: pressed outside the window"] = true }
    local stray
    for _, e in ipairs(UI.coachLayout) do
        local t = e.fs and C.visible(e.fs) and P.plain(e.fs.__text) or ""
        local ok = t == "" or fixed[t] or t:match("^%d+:%d%d$") or t:match("^Died %d+:%d%d$")
        for _, x in ipairs(corpus) do ok = ok or x == t or x:sub(1, #t - 3) .. "\226\128\166" == t end
        if not ok then stray = t end
    end
    check("no advice of its own", stray == nil, stray)

    -- REWRITTEN task 12b: the smaller items are gone; the three cards and
    -- the "Or" link open their tabs
    print("3. clicking the fix, a card or the next item opens its tab")
    local CS = UI.coachParts
    local function click(w) NS.activeTab = "OVERVIEW"; draw("x"); w.scripts.OnClick(w); return NS.activeTab end
    print = quiet
    local a = click(CS.card)
    local b = click(CS.cards[1])
    local c = click(CS.cards[2])
    local d = click(CS.cards[3])
    local e = click(CS.card.orLink)
    NS.activeTab = "OVERVIEW"; draw("x")
    print = P.realPrint
    check("the fix opens Quick Wins (EXECUTION)", a == "EXECUTION", a)
    check("Stay alive opens Stay Alive", b == "SURVIVAL", b)
    check("Casting and Cooldowns open Quick Wins", c == "EXECUTION" and d == "EXECUTION", tostring(c) .. " " .. tostring(d))
    check("the next item's link opens its tab", e == "SURVIVAL", e)
    check("each has a tooltip: what it is checked by, what it was compared with",
        CS.card.tip and CS.card.tip[1] == "Checked by: Uses of Alpha Strike"
        and CS.card.tip[2] == "Compared with: Top players on Mythic")

    -- REWRITTEN task 12b: "fewer than two smaller items" is now "no next
    -- item": no "Or" link, and nothing in its place
    print("4. one item: no link to a next one")
    handed({ items[1] })
    lines = sound("one item handed in")
    check("no 'Or' link", textOf("card.next") == nil and not CS.card.orLink.__shown)
    -- the cards sit straight under the fix, NextPull.html's 16 px between
    check("and the three cards sit straight under the card",
        entry("survival") and entry("card")
        and entry("survival").y == entry("card").y + entry("card").h + UI.NEXT_LOOK.block)

    print("5. how last pull's fix went: a followed death fix only")
    local base = { id = "SURVIVAL:repeat:Slam", rung = 2, title = "Watch for Slam",
        proof = "4 of your last 10 counted deaths", check = "Deaths to Slam", basis = "Your own deaths",
        tab = "SURVIVAL", cause = "Slam" }
    local function with(follow)
        local it = {}
        for k, v in pairs(base) do it[k] = v end
        it.follow = follow
        return it
    end
    handed({ with(nil) })
    draw("no follow")
    local plainH = entry("card").h
    check("no follow-up: no line", textOf("card.follow") == nil)
    handed({ with({ since = 2, streak = 2, of = 3, moment = 72, last = "past" }) })
    sound("follow: past")
    local f = textOf("card.follow") or ""
    -- REWRITTEN Dec 22 fixes: a death fix's follow-up gives progress,
    -- "You got past it on your last N pulls" in green (owner, item 4)
    check("past the moment: says so, in green", P.plain(f) == "You got past it on your last 2 pulls"
        and P.hasCode(f, T.green), P.plain(f))
    -- REWRITTEN task 12b: the card is 150 px at least (NextPull.html) and
    -- grows to hold the follow-up line, which sits inside it
    check("the card is 150 px or more, and the line fits inside", entry("card").h >= plainH and plainH >= 150
        and entry("card.follow") and entry("card.follow").y + entry("card.follow").h <= entry("card").h)
    handed({ with({ since = 3, streak = 0, of = 3, moment = 72, last = "hit", lastAt = 75 }) })
    sound("follow: hit")
    f = textOf("card.follow") or ""
    check("it killed you again: says when, in coral", P.plain(f) == "Last pull: it killed you again at 1:15"
        and P.hasCode(f, T.coral), P.plain(f))
    handed({ with({ since = 1, streak = 0, of = 3, moment = 72, last = "short" }) })
    sound("follow: short")
    f = textOf("card.follow") or ""
    check("too short: says it doesn't count, in grey", P.plain(f) == "Last pull: you didn't reach 1:12, so it doesn't count"
        and not P.hasCode(f, T.green) and not P.hasCode(f, T.coral), P.plain(f))
    handed({ with({ since = 0, streak = 0, of = 3, moment = 72 }) })
    draw("follow: first shown")
    check("the pull it was first shown: no line yet", textOf("card.follow") == nil)
    -- any other fix: no line, no gap, no "not tracked"
    handed({ items[1] })
    draw("not a death fix")
    local cardA = entry("card").h
    local other = {}
    for k, v in pairs(items[1]) do other[k] = v end
    other.follow = { since = 2, streak = 1, of = 3, moment = 60, last = "past" }   -- never for a cast fix
    handed({ other })
    draw("not a death fix, follow-up handed in anyway")
    check("a casting fix: no line, even if one is handed in", textOf("card.follow") == nil)
    -- the same card as with no follow-up at all: no gap left for it
    check("and no gap: the card is the height it is without one", entry("card").h == cardA, entry("card").h)
    -- UPDATED task 12b: the cards' chips say "On track" (the owner's
    -- words), so this is about the fix card's lines
    local cardText = {}
    for _, e2 in ipairs(UI.coachLayout) do
        if e2.key:find("^card%.") and e2.fs and C.visible(e2.fs) then cardText[#cardText + 1] = e2.fs.__text end
    end
    check("no 'not tracked', or any word about tracking", not table.concat(cardText, " "):lower():find("track", 1, true))
    -- "fixed": the card says it; the proof is how it went
    handed({ { id = "SURVIVAL:fixed:Slam", rung = 2, fixed = true, title = "Keep it up: Slam is fixed",
        proof = "3 pulls in a row past 1:12 without it", check = "Deaths to Slam", basis = "Your own deaths",
        tab = "SURVIVAL", cause = "Slam",
        follow = { since = 3, streak = 3, of = 3, moment = 72, last = "past" } } })
    sound("fixed")
    check("fixed: labelled in green, no second line", P.plain(textOf("card.label") or "") == "FIXED"
        and P.hasCode(textOf("card.label") or "", T.green) and textOf("card.follow") == nil)
    engine()
end

-- ============================================================
print("6. the follow-up line, from the engine")
do
    -- three deaths to Slam, each before the others died: counted
    local hist = {}
    for i = 1, 3 do hist[#hist + 1] = pull(120, false, { { 70 + i, "Slam" } }, { 100, 101, 102 }) end
    hist[#hist + 1] = pull(130, false, {}, { 110, 111, 112 })
    replay(hist)
    local lines = sound("engine: one pull past Slam's moment")
    check("the headline is Slam", has(lines, "Watch for Slam"))
    -- REWRITTEN Dec 22 fixes: a death fix's follow-up gives progress,
    -- "You got past it on your last N pulls" in green (owner, item 4)
    check("the line: past the moment, the last pull", has(lines, "You got past it on your last pull"))
    hist[#hist + 1] = pull(120, false, { { 74, "Slam" } }, { 100, 101, 102 })
    replay(hist)
    lines = sound("engine: Slam killed you again")
    check("the line: it killed you again", has(lines, "Last pull: it killed you again at 1:14"))
    hist[#hist + 1] = pull(50, false, {}, { 40, 41, 42 })
    replay(hist)
    lines = sound("engine: a short pull")
    -- the moment is the median, 72.5 s: 1:12, cut as NS.Clock and Deep
    -- dive cut it (was 1:13, rounded; fix after task 7)
    check("the line: too short to count", has(lines, "Last pull: you didn't reach 1:12, so it doesn't count"))
    -- one pull, one time on every screen: 164.6 s is 2:44, never 2:45
    hist[#hist + 1] = pull(164.6, false, {}, { 40, 41, 42 })
    replay(hist)
    lines = sound("engine: a pull of 164.6 s")
    -- UPDATED task 12b: Recent pulls are gone; tonight's line (section 8)
    -- shows a pull's time. Nothing here rounds it up.
    check("nothing rounds 164.6 s up, as NS.Clock cuts it", not has(lines, "2:45") and NS.Clock(164.6) == "2:44")
    clearHistory()
end

-- ============================================================
print("7. rung 7: a calm card, then the three cards")
do
    useHistory({ pull(240, false, {}, {}), pull(301, true, {}, {}) })
    local lines = sound("rung 7")
    local head = NS.Coach()[1]
    check("the coach has nothing to work on (fixture sanity)", head and head.rung == 7, head and head.rung)
    check("the card says so", P.plain(textOf("card.title") or "") == "Keep going. Nothing stands out.")
    -- owner, after task 7: the proof says only what was checked, and the
    -- green "ON TRACK" needs casts or cooldowns compared. No reference
    -- here, so only deaths: a grey "LAST PULL"
    check("the proof: what was checked", P.plain(textOf("card.proof") or "") == "Checked: deaths",
        P.plain(textOf("card.proof") or ""))
    -- UPDATED task 12b: a card's chip may be green ("On track"); the fix
    -- card itself has none
    local function cardAll()
        local t = {}
        for _, e2 in ipairs(UI.coachLayout) do
            if e2.key:find("^card%.") and e2.fs and C.visible(e2.fs) then t[#t + 1] = e2.fs.__text end
        end
        return table.concat(t, "\n")
    end
    check("only deaths checked: a grey LAST PULL", P.plain(textOf("card.label") or "") == "LAST PULL"
        and P.hasCode(textOf("card.label") or "", T.muted) and not P.hasCode(cardAll(), T.green))
    check("no amber", not P.hasCode(allText(), T.gold))
    check("no link and nothing to click", textOf("card.link") == nil and UI.coachParts.card.tab == nil)
    -- REWRITTEN task 12b: no next item, no filler; the three cards follow
    check("no next item, no filler", textOf("card.next") == nil)
    check("then the three cards", entry("survival") and entry("casting") and entry("cooldowns"))
    check("nothing to say: a card says so in one line, in green", P.hasCode(textOf("survival.chip") or "", T.green)
        and P.plain(textOf("survival.chip") or "") == "On track"
        -- UPDATED round 3 (owner, Dec 22): Stay alive counts tonight's pulls
        and P.plain(textOf("survival.body") or "") == "No death that counted tonight."
        and P.hasCode(textOf("survival.body") or "", T.green), P.plain(textOf("survival.body") or ""))
    -- REWRITTEN in task 10c: the card's left stripe is gone in the look;
    -- its border says the state (LOOK.md: plain here), on the card's fill
    local card = UI.coachParts.card
    check("the card's border is plain", P.same(card.round.lineColour, T.border))
    check("the card's fill is the card colour", P.same(card.round.fillColour, T.card))
    check("a grey target tile, no amber light, no button", card.iconKind == "target"
        and P.same(card.tile.round.fillColour, T.look.tileGrey) and not card.light.__shown
        and not card.button.__shown)
    print = quiet; UI.coachParts.card.scripts.OnClick(UI.coachParts.card); print = P.realPrint
    check("clicking it goes nowhere", NS.activeTab == "OVERVIEW")
    -- casts compared, nothing found: on track, in green
    local r7 = {}
    for k, v in pairs(head) do r7[k] = v end
    r7.proof, r7.compared = "Checked: deaths, casts and talents", true
    handed({ r7 })
    sound("rung 7, casts compared")
    -- REWRITTEN in task 10c: green is the border now, not a stripe
    check("casts compared: a green ON TRACK", P.plain(textOf("card.label") or "") == "ON TRACK"
        and P.hasCode(textOf("card.label") or "", T.green)
        and P.same(UI.coachParts.card.round.lineColour, T.look.fixLineGreen))
    engine()
    clearHistory()
end

-- ============================================================
print("7b. no proof: the follow line already says it killed you again")
do
    -- a player with a card has a pull: not the first-run screen (task 10)
    HindsightCharDB.lastPull = { duration = 200, label = "Ula'tek" }
    handed({ { id = "SURVIVAL:early:Slam", rung = 5, title = "Watch for Slam", proof = nil,
        check = "Deaths to Slam", basis = "Your own deaths", tab = "SURVIVAL", cause = "Slam",
        follow = { since = 2, streak = 0, of = 3, moment = 72, last = "hit", lastAt = 75 } } })
    local lines = sound("rung 5, killed you again")
    check("no proof line", textOf("card.proof") == nil)
    check("the follow line says it", has(lines, "Last pull: it killed you again at 1:15"))
    -- REWRITTEN in task 10c: 12 px under the title, the look's gap before
    -- the follow-up row (it was 8, the flat card's)
    check("and the line sits where the proof would", entry("card.follow")
        and entry("card.follow").y >= entry("card.title").y + entry("card.title").h + 12
        and not entry("card.proof"))
    engine()
    HindsightCharDB.lastPull = nil
end

print("7c. melee: the attacker, or the time")
do
    local LABEL = NS.MM.MELEE_LABEL
    local function meleePull(t, who)
        local p = pull(120, false, {}, {})
        p.deaths = { { t = t, spellName = LABEL, cause = who and (LABEL .. " (" .. who .. ")") or LABEL } }
        p.groupDeaths = { { name = "Tester", t = t + 0.3 } }
        return p
    end
    useHistory({ meleePull(61, "Blightscale Viper"), meleePull(83) })
    local lines = sound("melee pulls")
    -- REWRITTEN task 12b: Recent pulls' rows are gone; the Stay alive card
    -- names a cause, and never Melee (checked below with every line)
    check("and the headline is the time, not Melee", P.plain(textOf("card.title") or "") == "Stay alive past 1:23",
        P.plain(textOf("card.title") or ""))
    -- REWRITTEN (owner's Sunday review, item 7): the card names melee with
    -- its source, "Melee from Blightscale Viper"; never a bare "Melee"
    check("no line says Melee without its source", (function()
        local all, at = allText(), 1
        while true do
            local i, j = all:find(LABEL, at, true)
            if not i then return true end
            if all:sub(j + 1, j + 6) ~= " from " then return false end
            at = j + 1
        end
    end)(), allText())
    clearHistory()
end

-- REWRITTEN task 12b (owner, Dec 22): Recent pulls are replaced by the
-- last pull's timeline and one bar a pull tonight. Same intents: the true
-- best marked (a kill beats a longer wipe), the time as NS.Clock cuts it,
-- and every colour with its one meaning.
print("8. the last pull and tonight: windows, presses, the death, the best")
do
    local realSel, realCT = NS.SelectedPull, NS.CooldownTiming
    local p = { encounterID = 3492, difficultyID = 16, duration = 200, diedAt = 150,
        castAt = { 30, 95, 120 }, castID = { 111, 222, 111 } }
    NS.SelectedPull = function() return p end
    NS.CooldownTiming = function()
        return { any = true, same = true, stop = 150, died = true, ids = { [111] = true, [222] = true, [333] = true },
            rows = { { id = 111, a = 20, b = 40, t = 30, verdict = "on time", judged = true, inside = true },
                     { id = 222, a = 60, b = 80, t = 95, verdict = "late", judged = true },
                     { id = 333, a = 100, b = 110, verdict = "not used", judged = true } } }
    end
    HindsightCharDB.castLog = HindsightCharDB.castLog or {}
    HindsightCharDB.castLog[KEY] = {
        { ts = 1000, dur = 250, alive = 250, out = "w" },
        { ts = 1100, dur = 280, alive = 280, out = "k" },      -- the kill: the true best
        { ts = 1200, dur = 330, alive = 330, out = "w" },      -- longer, but a wipe
        { ts = 1300, dur = 170, alive = 164.6, out = "w" },    -- the last: 2:44, never 2:45
    }
    useHistory({ pull(250, false, {}, {}), pull(200, false, {}, {}) })
    HindsightCharDB.lastPull = { duration = 200, label = "Ula'tek" }
    local lines = sound("last pull and tonight")
    local tl, tn = UI.nextPull.timeline, UI.nextPull.tonight
    check("the timeline runs to the death", tl and tl.stop == 150 and tl.died)
    check("a blue band for each window", tl and #tl.bands == 3)
    local inside, outside = 0, 0
    for _, d in ipairs(tl and tl.dots or {}) do if d.inside then inside = inside + 1 else outside = outside + 1 end end
    check("a dot for each press: one inside its band, two outside", inside == 1 and outside == 2, inside .. " " .. outside)
    local pool = UI.nextParts.pool
    local function colourOf(f) return f.fill.__vc or f.fill.__rgba end
    -- REWRITTEN (owner, Dec 22 screenshots): the timeline is rows, one a
    -- cooldown with a window; a press is green inside its window, white
    -- early, amber late; a missed window a dashed amber ring on its row
    local greenDot, whiteDot, amberDot = 0, 0, 0
    for i = 1, pool.dots.used or 0 do
        local f = pool.dots[i]
        if P.same(colourOf(f), T.green) then greenDot = greenDot + 1
        elseif P.same(colourOf(f), T.text) then whiteDot = whiteDot + 1
        elseif P.same(colourOf(f), T.gold) then amberDot = amberDot + 1 end
    end
    check("a row a cooldown with a window, in the order they open", tl and #tl.rows == 3 and tl.rows[1].id == 111
        and tl.rows[2].id == 222 and tl.rows[3].id == 333 and #tl.other == 0)
    -- REWRITTEN (owner's Sunday review, item 3: one colour rule with Deep
    -- dive): the 2:00 press of 111 is no window's, so white, as Deep dive
    -- draws it (was amber: the nearest window's "late")
    check("green inside its window, amber late, white the press no window took", greenDot == 1 and amberDot == 1
        and whiteDot == 1, greenDot .. " " .. amberDot .. " " .. whiteDot)
    local okD, dtl = pcall(NS.CooldownTimeline)
    local deepTone = {}
    for _, r in ipairs(okD and type(dtl) == "table" and dtl.rows or {}) do
        for _, x in ipairs(r.presses or {}) do deepTone[r.id .. ":" .. x.t] = x.tone end
    end
    local COL = { green = T.green, amber = T.gold, white = T.text }
    check("every dot in Deep dive's colour for that press", (pool.dots.used or 0) == 3 and (function()
        for i = 1, pool.dots.used or 0 do
            local d = pool.dots[i].hindsightDot
            local want = d and COL[deepTone[d.id .. ":" .. d.t] or ""]
            if not (want and P.same(colourOf(pool.dots[i]), want)) then return false end
        end
        return true end)())
    check("each press on its own spell's row", (function()
        for i = 1, pool.dots.used or 0 do
            local d = pool.dots[i].hindsightDot
            if not (d and tl.rows[d.row] and tl.rows[d.row].id == d.id) then return false end
        end
        return true end)())
    check("a dashed amber ring for the window missed, on its row", (pool.rings.used or 0) == 1 and pool.rings[1].__shown
        and P.same(pool.rings[1].dash[1].__rgba, T.gold) and pool.rings[1].hindsightMissed.row == 3)
    check("each row named on the left", P.plain(textOf("last.name1") or "") ~= "" and P.plain(textOf("last.name3") or "") ~= "")
    check("the bands no thicker than the dots", (function()
        for i = 1, pool.bands.used or 0 do if pool.bands[i].__h > UI.NEXT_LOOK.rowDot then return false end end
        return (pool.bands.used or 0) == 3 end)())
    -- UPDATED (owner, Dec 27 evening): the legend says green "on time" and
    -- the dashed amber "missed" too; UPDATED (owner's Sunday review, item
    -- 3): and amber "late", so every colour drawn is named
    -- on two lines now, so "LAST PULL" keeps its room
    check("the legend, top right (UPDATED Dec 23: and what white is)", P.plain(textOf("note.last") or "")
        .. "  \194\183  " .. P.plain(textOf("note.last2") or "")
        == "Blue: when 9 in 10 top players press it  \194\183  Green: on time  \194\183  White: pressed outside the window"
        .. "  \194\183  Amber: late  \194\183  Dashed amber: missed"
        and entry("note.last").x + entry("note.last").w <= entry("card").w + 1
        and entry("note.last2").x + entry("note.last2").w <= entry("card").w + 1
        and entry("note.last2").y >= entry("note.last").y + entry("note.last").h,
        P.plain(textOf("note.last") or "") .. " / " .. P.plain(textOf("note.last2") or ""))
    check("a coral line where you died", UI.nextParts.deathLine.__shown and P.same(UI.nextParts.deathLine.__rgba, T.coral)
        and P.plain(textOf("last.died") or "") == "Died 2:30")
    check("tonight: four bars", (pool.bars.used or 0) == 4)
    check("the kill is the best, in green; the last in white", tn and tn.best == 2
        and P.same(pool.bars[2].round.fillColour, T.green) and P.same(pool.bars[4].round.fillColour, T.text))
    check("its line: the pulls, the best and the last, cut as NS.Clock cuts",
        P.plain(textOf("last.tonight") or "") == "Tonight: 4 pulls, best 4:40, last 2:44", P.plain(textOf("last.tonight") or ""))
    check("the best in green", P.hasCode(textOf("last.tonight") or "", T.green))
    check("a pull before a long gap is another night", (function()
        HindsightCharDB.castLog[KEY][1].ts = 1000 - 7 * 3600
        local np = NS.CoachNextPull()
        HindsightCharDB.castLog[KEY][1].ts = 1000
        return np.tonight and #np.tonight.bars == 3
    end)())
    -- every colour has its one meaning: amber the fix and what to fix,
    -- coral deaths, green on time or fixed
    local goldAt, coralAt = {}, {}
    for _, e in ipairs(UI.coachLayout) do
        if e.fs and C.visible(e.fs) then
            if P.hasCode(e.fs.__text, T.gold) then goldAt[#goldAt + 1] = e.key end
            if P.hasCode(e.fs.__text, T.coral) then coralAt[#coralAt + 1] = e.key end
        end
    end
    local okGold = true
    for _, k in ipairs(goldAt) do
        -- UPDATED (owner, Dec 22): Cooldowns is amber when a window is
        -- missed or late, its chip and link with it
        okGold = okGold and (k == "card.label" or k:find("^casting%.") or k:find("^cooldowns%.")
            or k:find("^last%.missed")) and true or false
    end
    local okCoral = true
    for _, k in ipairs(coralAt) do
        okCoral = okCoral and (k:find("^survival%.") or k == "last.died") and true or false
    end
    check("amber: the fix, Casting's fix, Cooldowns with a window missed", okGold, table.concat(goldAt, ","))
    check("coral: deaths only", okCoral, table.concat(coralAt, ","))
    NS.SelectedPull, NS.CooldownTiming = realSel, realCT
    HindsightCharDB.castLog[KEY] = nil
    HindsightCharDB.lastPull = nil
    clearHistory()
end

-- ============================================================
print("9. long spell names, and the most words the screen can hold")
do
    local long = "Essence of the Shadowbound Abyssal Void Tempest Unleashed"
    local word = "Xalatathsunbearablyoverwhelmingvoidstorm"
    local hist = {}
    for i = 1, 3 do hist[#hist + 1] = pull(120, false, { { 60 + i, long } }, { 100, 101 }) end
    hist[#hist + 1] = pull(140, false, { { 50, word } }, { 120 })
    hist[#hist + 1] = pull(125, false, {}, { 110 })
    replay(hist)
    local lines = sound("long names from the engine")
    check("the headline is cut with an ellipsis", has(lines, "Watch for Essence of the Shadowbound Abyssal Void\226\128\166"))
    -- REWRITTEN (owner, Dec 22): a card's title is never cut with an
    -- ellipsis; it takes fewer words, two lines or a smaller size, and
    -- still nothing runs out of its box (summary_check)
    check("no card's title is cut", (function()
        for _, k in ipairs({ "survival", "casting", "cooldowns" }) do
            local t = textOf(k .. ".title")
            if t and t:find("\226\128\166", 1, true) then return false end
        end
        return true end)())
    check("... the long name is there, whole", (function()
        for _, k in ipairs({ "survival", "casting", "cooldowns" }) do
            local t = P.plain(textOf(k .. ".title") or "")
            if t:find(long, 1, true) or t:find(word, 1, true) then return true end
        end
        return false end)())
    -- the longest of everything at once: a rung 1 proof, the follow line,
    -- a long next item, pulls each killed by a long name
    local five = {}
    for i = 1, 6 do five[#five + 1] = pull(600 + i, false, { { 60, long } }, {}) end
    useHistory(five)
    handed({
        { id = "a", rung = 1, title = "Use a defensive for Essence of the Shadowbound\226\128\166",
          proof = "4 of your last 10 counted deaths, most with no defensive pressed",
          check = "x", basis = "y", tab = "SURVIVAL", cause = long,
          follow = { since = 2, streak = 2, of = 3, moment = 612, last = "past" } },
        { id = "b", rung = 3, title = "Use Unbreakable Determination of the Ancients more", proof = "p",
          check = "x", basis = "y", tab = "EXECUTION" },
        { id = "c", rung = 6, title = "Check 12 talents", proof = "p", check = "x", basis = "y", tab = "BUILD" },
    })
    local _, words = sound("every part at its longest")
    P.realPrint(("  info  the longest screen: %d words"):format(words))
    engine()

    print("10. the window's limits")
    -- the width is fixed (UI.lua: 1420, the content CONTENT_W); the height
    -- fits the content between a 320 px floor and 830 px, and /hind scale
    -- shrinks the whole window down to half. The longest screen must fit
    -- in the window without scrolling.
    handed({
        { id = "a", rung = 1, title = "Use a defensive for Essence of the Shadowbound\226\128\166",
          proof = "4 of your last 10 counted deaths, most with no defensive pressed",
          check = "x", basis = "y", tab = "SURVIVAL", cause = long,
          follow = { since = 2, streak = 2, of = 3, moment = 612, last = "past" } },
        { id = "b", rung = 3, title = "Use Unbreakable Determination of the Ancients more", proof = "p",
          check = "x", basis = "y", tab = "EXECUTION" },
        { id = "c", rung = 6, title = "Check 12 talents", proof = "p", check = "x", basis = "y", tab = "BUILD" },
    })
    draw("tallest")
    local h = NS.lastDraw and NS.lastDraw.height or 1e9
    check("the tallest screen fits the window: no scrolling", h + 72 + T.margin <= 830, h)
    check("and nothing is wider than the content", (function()
        for _, e in ipairs(UI.coachLayout) do if e.x + e.w > UI.CONTENT_W + 0.5 then return false end end
        return true end)())
    engine()
    clearHistory()
end

-- ============================================================
print("11. Ula'tek from the fixture, pull by pull as the game saves it")
do
    local F = dofile("fixture_counted_deaths.lua")
    local B = F[KEY]
    local pulls = dofile("fixture_pulls.lua")(B, NS.MM)
    -- saved history alone, as on the first look after an update: the
    -- coach's ladder (task 4) leads with Caustic Waves
    useHistory(pulls)
    local lines = sound("Ula'tek, saved history")
    check("the headline: Caustic Waves", has(lines, "Watch for Caustic Waves"))
    -- then pull by pull, so the follow-up has moved on as in game: the
    -- screen shows whatever the coach leads with
    replay(pulls)
    lines = sound("Ula'tek, pull by pull")
    check("the headline is the coach's", has(lines, (NS.Coach()[1] or {}).title or "?"))
    clearHistory()
end

-- ============================================================
print("12. Focus only: Deep dive and the other tabs never show it")
do
    HindsightCharDB.lastPull = { duration = 200, label = "Ula'tek" }   -- not a first run (task 10)
    HindsightCharDB.view = "focus"
    P.draw("OVERVIEW")
    check("drawn in Focus", UI.content.coachSummary.__shown)
    P.draw("SURVIVAL")
    check("gone on another tab", not UI.content.coachSummary.__shown)
    HindsightCharDB.view = "deep"
    P.draw("OVERVIEW")
    check("gone in Deep dive", not UI.content.coachSummary.__shown)
    HindsightCharDB.view = nil
    HindsightCharDB.lastPull = nil
end

-- ============================================================
print("13. the header in Focus, and keys say key (fix after task 7)")
do
    -- SPEC-2.0, "The screens": spec, boss, difficulty and what you are
    -- compared with; sample size and data date in the tooltip; a short
    -- warning when the data is over 30 days old or from an older patch
    local H = UI.header
    check("the header's parts are there", H and H.sub and H.focus and H.tip)
    local function line() return P.plain(H.focus.__text) end
    local meta = NS.ReferenceMeta
    local realGen, realBuild = meta.generated, rawget(_G, "GetBuildInfo")
    local function aged(days) meta.generated = os.date("%Y-%m-%d", os.time() - days * 86400) end
    local function client(v) rawset(_G, "GetBuildInfo", function() return v, "1", "", 120105 end) end
    clearHistory(); engine()
    useHistory({ pull(200, false, {}, {}) })
    local patch = NS.DataPatch()
    check("the data's patch is known", patch == "12.1.5", patch)

    aged(10); client(patch)
    draw("header: fresh data")
    check("Focus: boss, difficulty, what you're compared with", line()
        == "Ula'tek  \194\183  Mythic  \194\183  compared with your own deaths", line())
    check("Focus: 12 px, shown, the 11 px line hidden", H.focus.__size >= 12 and H.focus.__shown
        and not H.sub.__shown)
    check("Focus: no sample size or date on the line", not line():find("top", 1, true)
        and not line():lower():find("data from", 1, true))
    local tip = table.concat(H.tip.tip or {}, "\n")
    check("the tooltip: the sample size", tip:find("Compared with 25 top", 1, true) ~= nil, tip)
    check("the tooltip: the data's date and patch", tip:find("Data from ", 1, true)
        and tip:find("10 days old, patch 12.1.5", 1, true), tip)
    check("the tooltip can be hovered", H.tip.__shown and H.tip.scripts and H.tip.scripts.OnEnter ~= nil)

    -- the warning only when the screen compares with top players (owner,
    -- after task 8): on your own deaths, the data's age doesn't matter
    aged(45); client("12.2.0")
    draw("header: old data, your own deaths")
    check("own deaths only: no warning, however old the data", not line():find("Data is", 1, true), line())
    client(patch)
    local realCmp = NS.CoachComparison
    NS.CoachComparison = function() return "Top players on Mythic" end
    aged(31)
    draw("header: old data")
    check("over 30 days old: a short warning", line():find("Data is 31 days old", 1, true) ~= nil, line())
    aged(30)
    draw("header: 30 days")
    check("30 days is not over 30", not line():find("Data is", 1, true), line())
    client("12.2.0")
    draw("header: newer client")
    check("an older patch: a short warning", line():find("Data is from an older patch, 12.1.5", 1, true) ~= nil, line())
    aged(45)
    draw("header: both")
    check("both: one warning", line():find("Data is 45 days old, from patch 12.1.5", 1, true) ~= nil, line())
    client("12.1.0")
    aged(5)
    draw("header: a client older than the data")
    check("data newer than the client: no warning", not line():find("Data is", 1, true), line())
    NS.CoachComparison = realCmp

    HindsightCharDB.view = "deep"; P.draw("OVERVIEW")
    local deep = P.plain(H.sub.__text)
    check("Deep dive: its own line, as in 1.10.4", deep:find("^Compared with 25 top")
        and deep:find("data from", 1, true) and H.sub.__shown, deep)
    check("Deep dive: no Focus line, no tooltip", not H.focus.__shown and not H.tip.__shown)
    -- Owner's check, Dec 29: Focus said "Data is from an older patch,
    -- 12.1.5" while Deep dive said only "data from Dec 28". Both say the
    -- same thing now, from NS.DataWarning.
    check("Deep dive: data newer than the client, no warning", not deep:find("Data is", 1, true), deep)
    client("12.1.7"); P.draw("OVERVIEW")
    deep = P.plain(H.sub.__text)
    check("Deep dive: an older patch, in Focus's words", deep:find("data from", 1, true)
        and deep:find("  \194\183  Data is from an older patch, 12.1.5", 1, true) ~= nil, deep)
    client(patch); P.draw("OVERVIEW")
    deep = P.plain(H.sub.__text)
    check("Deep dive: the data's own patch, no warning", not deep:find("older patch", 1, true), deep)
    aged(45); P.draw("OVERVIEW")
    deep = P.plain(H.sub.__text)
    check("Deep dive: old data, the same warning", deep:find("Data is 45 days old", 1, true) ~= nil, deep)
    HindsightCharDB.view = "focus"
    local realCmp2 = NS.CoachComparison
    NS.CoachComparison = function() return "Top players on Mythic" end
    client("12.1.7"); aged(5)
    draw("header: Focus and Deep dive agree")
    local fw = line():match("(Data is .*)$")
    HindsightCharDB.view = "deep"; P.draw("OVERVIEW")
    deep = P.plain(H.sub.__text)
    check("the two screens: word for word", fw == "Data is from an older patch, 12.1.5"
        and deep:sub(-#fw) == fw, tostring(fw) .. " | " .. deep)
    NS.CoachComparison = realCmp2
    client(patch)

    -- a key says key, never pull: the coach's words and the card's label
    for _, sc in ipairs({ "dps key", "healer key", "tank key" }) do
        print = quiet; NS.DemoToggle(sc); print = P.realPrint
        local _, _, lines = draw("demo " .. sc)
        check(sc .. ": the header names the key level and top players' keys",
            line():find("  \194\183  +20  \194\183  compared with top players' keys", 1, true) ~= nil, line())
        check(sc .. ": FOR NEXT KEY", has(lines, "FOR NEXT KEY"))
        local said = table.concat(lines, " ")
        for _, it in ipairs(NS.Coach()) do said = said .. " " .. tostring(it.check) end
        check(sc .. ": no 'pull' anywhere the coach speaks", not said:lower():find("pull", 1, true), said)
        print = quiet; NS.DemoToggle("off"); print = P.realPrint
    end
    print = quiet; NS.DemoToggle("healer key"); print = P.realPrint
    check("rung 5 in a key: on the last key", (NS.Coach()[1] or {}).proof == "It killed you at 10:24 on the last key")
    handed({ { id = "OVERVIEW:none", rung = 7, title = "Keep going. Nothing stands out.", proof = "Checked: deaths",
        check = "The next key", basis = "Your own deaths", tab = "OVERVIEW", compared = false } })
    local _, _, lines = draw("key, rung 7")
    check("rung 7 in a key: LAST KEY", has(lines, "LAST KEY") and not has(lines, "LAST PULL"))
    engine()
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
    check("rung 7 with nothing to read, in a key", NS.COACH_RUNGS[7]({ unit = "key" }).proof == "No key to check yet")
    check("and on a boss", NS.COACH_RUNGS[7]({}).proof == "No pull to check yet")

    meta.generated = realGen
    rawset(_G, "GetBuildInfo", realBuild)
    clearHistory()
    HindsightCharDB.view = nil
end

P.done("harness_summary")
