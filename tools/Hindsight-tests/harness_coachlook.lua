-- harness_coachlook.lua
--
-- The look on the sidebar, the header and Coach Summary (release 1, task
-- 10c; docs/coach/look/LOOK.md, sizes from screens/Main.html and Fixed.html).
-- What the screen says is harness_summary's; this is how it looks:
--
--   1. the sidebar: the logo and word, 52 px rows with 28 px tiles, the
--      lit row a rounded card with its tab's colour, Settings at the foot
--   2. the header: picker, Focus switch and close, 36 px, right to left,
--      12 px apart; no gear; Deep dive's content where it was
--   3. Coach Summary in each state: a fix, a fix being followed (and after
--      it killed you again), fixed, on track, nothing stands out, and no
--      next item. REWRITTEN for task 12b (owner, Dec 22): the sizes are
--      NextPull.html's, and the three cards replace "After that"
--   4. the last pull (task 12b; it replaced recent pulls): rounded bands,
--      a bar a pull, the panel rounded
--   5. every state, sound, with every image missing (harness_art_missing
--      loads the whole addon that way)

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
local CL = UI.COACH_LOOK
local NL = UI.NEXT_LOOK       -- task 12b: Coach Summary's own sizes (NextPull.html)
print = quiet; NS.Frame:Show(); print = P.realPrint
local SHOW = os.getenv("HS_SHOW_SCREENS")

local function entry(key)
    for _, e in ipairs(UI.coachLayout or {}) do if e.key == key then return e end end
    return nil
end
local function textOf(key)
    local e = entry(key)
    return e and e.fs and C.visible(e.fs) and P.plain(e.fs.__text) or nil
end

print("1. the sidebar")
do
    check("the logo, 32 px, and the word beside it", UI.titleLogo.__w == 32)
    local rows = UI.tabButtons
    HindsightCharDB.view = "focus"
    print = quiet; NS.SetViewMode("focus"); NS.SetTab("OVERVIEW"); print = P.realPrint
    local ov, qw = rows["row:OVERVIEW"], rows["row:EXECUTION"]
    -- UPDATED task 10c: rows 54 px (the owner raised them from 52)
    check("rows 54 px high, 8 px in, with 28 px tiles", ov.__h == 54 and ov.tile.__w == 28
        and rows["row:SURVIVAL"].__h == 54)
    check("the lit row is a rounded card with a border", ov.lit and P.same(ov.active.fillColour, T.card)
        and P.same(ov.active.lineColour, T.border) and ov.active.round)
    check("... its tile amber, Coach Summary's colour", P.same(ov.tile.round.fillColour, T.look.tileAmber)
        and P.same(ov.icon.__vc, T.gold))
    check("the rest rest on the rail: no card, a grey tile, a muted icon", not qw.lit and qw.active.fillColour == nil
        and P.same(qw.tile.round.fillColour, T.look.barEmpty) and P.same(qw.icon.__vc, T.muted))
    check("titles 15 px, bright when lit, secondary when not", ov.txt.__size == 15
        and P.same(ov.txt.__tc, T.text) and P.same(qw.txt.__tc, T.text2))
    qw.scripts.OnEnter(qw)
    check("hover: a faint card, the title bright", P.same(qw.active.fillColour, T.card) and qw.active.lineColour == nil)
    qw.scripts.OnLeave(qw)
    check("... and back", qw.active.fillColour == nil)
    local set = rows["row:SETTINGS"]
    -- the window fits its content; in game its OnSizeChanged lays the rail out
    NS.Frame:SetHeight(830)
    NS.LayoutRail()
    check("Settings at the foot of the rail", set.railY == 830 - T.margin - 54, set.railY)
    NS.Frame:SetHeight(320)
    NS.LayoutRail()
    check("on a short window, it follows the others", set.railY < 320 and set.railY > rows["row:SURVIVAL"].railY, set.railY)
    NS.Frame:SetHeight(830)
    NS.LayoutRail()
end

print("2. the header")
do
    local close, box, dd = UI.closeButton, UI.viewBox, UI.dropdown
    check("close, the switch and the picker, 36 px", close.__h == 36 and box.__h == 36 and dd.__h == 36
        and dd.__w == 220)
    check("close has the look's cross", close.glyph:GetTexture() == T.MEDIA .. "icon-close.tga")
    check("the picker has the chevron, not the glyph", dd.chevron.__shown and not dd.arrow.__shown)
    check("all three rounded", close.round.round and box.round.round and dd.round.round)
    local f, d = UI.viewSeg.focus, UI.viewSeg.deep
    check("Focus first, then Deep dive, inside the box", f.__h == 28 and d.__h == 28)
    check("the lit side is a block, the other the box", P.same(f.round.fillColour, T.look.segOn) and d.round.fillColour == nil)
    local gear = false
    for _, w in ipairs(S.widgets) do
        if w.__kind == "Texture" and w.__tex == "Interface\\GossipFrame\\BinderGossipIcon" then gear = true end
    end
    check("no gear in the header: Settings is the rail's", not gear)
    local spec = NS.UI.header.spec
    check("the spec line 18 px, the Focus line 13", spec.__size == 18 and NS.UI.header.focus.__size == 13)
end

-- ---- Coach Summary's states ------------------------------------------
HindsightCharDB.view = "focus"
print = quiet; NS.DemoToggle("tank"); print = P.realPrint
local realCoach = NS.Coach
local function handed(list) NS.Coach = function() return list end end
local function draw(name)
    P.draw("OVERVIEW")
    local bad, words, lines = C.check(NS)
    -- UPDATED task 12b (owner, Dec 22): 120 words on Coach Summary (was 90)
    check(name .. ": sound, " .. words .. " words", #bad == 0 and words <= 120, bad[1])
    if SHOW then
        P.realPrint("  == " .. name)
        for _, l in ipairs(lines) do P.realPrint("     " .. l) end
    end
    return lines
end
local card = function() return UI.coachParts.card end
local two = {
    { id = "q", rung = 6, title = "Check 4 talents", proof = "p", check = "x", basis = "y", tab = "BUILD" },
    { id = "s", rung = 2, title = "Watch for Blightscale Viper", proof = "p", check = "x", basis = "y", tab = "SURVIVAL",
      cause = "Blightscale Viper" },
}
local function fix(extra)
    local it = { id = "SURVIVAL:repeat:Caustic Waves", rung = 2, title = "Watch for Caustic Waves",
        proof = "4 of your last 10 counted deaths", check = "Deaths to Caustic Waves", basis = "Your own deaths",
        tab = "SURVIVAL", cause = "Caustic Waves" }
    for k, v in pairs(extra or {}) do it[k] = v end
    return it
end

print("3a. a fix")
do
    handed({ fix(), two[1], two[2] })
    draw("a fix")
    local c = card()
    -- UPDATED task 12b: NextPull.html's card, 150 px at least, its label
    -- "YOUR #1 FIX FOR NEXT PULL", the title 32 px and the why 16
    check("the card: 150 px or more, the fix's amber border", entry("card").h >= 150
        and P.same(c.round.lineColour, T.look.fixLine) and c.round.shape == "round14", entry("card").h)
    check("the amber light behind it", c.light.__shown)
    check("the label: amber on amber, 26 px", P.same(c.tag.round.fillColour, T.look.tileAmber) and c.tag.__h == 26
        and textOf("card.label") == "YOUR #1 FIX FOR NEXT PULL")
    check("the title 32 px, the why 16", c.title.__size == 32 and c.proof.__size == 16)
    check("the amber button opens Stay Alive", c.button.__shown and c.button.style == "amber"
        and textOf("card.link") == "Open Stay Alive" and c.button.__h == 46)
    print = quiet; c.button.scripts.OnClick(c.button); print = P.realPrint
    check("... and it does", NS.activeTab == "SURVIVAL")
    NS.activeTab = "OVERVIEW"
    draw("a fix, again")     -- Stay Alive drew over the layout record
    c = card()
    check("the icon: what killed you, or a coral skull tile", (c.iconKind == "spell" and c.icon.__shown)
        or (c.iconKind == "skull" and P.same(c.tile.round.fillColour, T.look.tileCoral)), c.iconKind)
    -- UPDATED task 12b: an 84 px icon, 30 px in, 26 px before the text
    check("the text starts right of the 84 px icon", entry("card.title").x == 30 + 84 + 26 and NL.icon == 84)
    check("no follow-up bars on an unfollowed fix", not c.pips.__shown)
    check("the next item: a quiet link under the button", textOf("card.next") == "Or check 4 talents"
        and entry("card.next").y > entry("card.link").y)
    -- REWRITTEN task 12b: "After that" is gone; three rounded cards stand
    -- side by side, 16 px apart, each a chip and a link with its arrow
    local cs = UI.coachParts.cards
    check("three rounded cards, side by side, 16 px apart", entry("survival") and entry("casting") and entry("cooldowns")
        and cs[1].round.shape == "round10" and entry("casting").x == entry("survival").w + 16
        and entry("cooldowns").x == 2 * (entry("survival").w + 16))
    check("... the same height", entry("survival").h == entry("casting").h and entry("casting").h == entry("cooldowns").h)
    check("... Stay alive: a coral chip and link", P.same(cs[1].chip.round.fillColour, T.look.tileCoral)
        and P.hasCode(entry("survival.link").fs.__text, T.coral))
    check("... each link with its arrow, if it loads", cs[1].link.arrow:GetTexture() == T.MEDIA .. "icon-arrow-right.tga")
end

print("3b. a fix being followed")
do
    handed({ fix({ follow = { since = 2, streak = 2, of = 3, moment = 72, last = "past" } }), two[1] })
    draw("followed, past the moment")
    local c = card()
    check("three bars, two filled green", c.pips.__shown and c.pips.filled == 2
        and P.same(c.pips.pips[1].round.fillColour, T.green) and P.same(c.pips.pips[3].round.fillColour, T.look.pipEmpty))
    -- REWRITTEN Dec 22 fixes: a death fix's follow-up gives progress,
    -- "You got past it on your last N pulls" in green (owner, item 4)
    check("the line beside them", textOf("card.follow") == "You got past it on your last 2 pulls"
        and entry("card.follow").x == entry("card.title").x + 3 * 22 + 2 * 5 + 12)
    -- UPDATED task 12b: the card grows for the line, and holds it
    check("the line inside the card", entry("card.follow").y + entry("card.follow").h <= entry("card").h)
    handed({ fix({ follow = { since = 3, streak = 0, of = 3, moment = 72, last = "hit", lastAt = 75 } }), two[1] })
    draw("followed, it killed you again")
    check("after it killed you again: the bars empty, the line coral", c.pips.filled == 0
        and P.hasCode(entry("card.follow").fs.__text, T.coral))
end

print("3c. fixed")
do
    handed({ fix({ id = "SURVIVAL:fixed:Caustic Waves", fixed = true, title = "Keep it up: Caustic Waves is fixed",
        proof = "3 pulls in a row past 1:12 without it",
        follow = { since = 3, streak = 3, of = 3, moment = 72, last = "past" } }), two[1], two[2] })
    draw("fixed")
    local c = card()
    check("green border, green check tile", P.same(c.round.lineColour, T.look.fixLineGreen)
        and c.iconKind == "check" and P.same(c.tile.round.fillColour, T.look.tileGreen) and P.same(c.tile.glyph.__vc, T.green))
    check("no amber light, no button", not c.light.__shown and not c.button.__shown and textOf("card.link") == nil)
    check("a green label on green", P.same(c.tag.round.fillColour, T.look.tileGreen))
end

print("3d. on track")
do
    handed({ { id = "x", rung = 7, compared = true, title = "Keep going. Nothing stands out.",
        proof = "Checked: deaths, casts and talents", tab = "EXECUTION" } })
    draw("on track")
    local c = card()
    check("green border, check tile, no light, no button", P.same(c.round.lineColour, T.look.fixLineGreen)
        and c.iconKind == "check" and not c.light.__shown and not c.button.__shown)
end

print("3e. nothing stands out")
do
    handed({ { id = "x", rung = 7, title = "Keep going. Nothing stands out.", proof = "Checked: deaths", tab = "OVERVIEW" } })
    draw("nothing stands out")
    local c = card()
    check("plain border, grey target tile, grey label", P.same(c.round.lineColour, T.border)
        and c.iconKind == "target" and P.same(c.tile.round.fillColour, T.look.tileGrey)
        and P.same(c.tag.round.fillColour, T.look.tileGrey) and not c.light.__shown)
end

-- REWRITTEN task 12b: "no smaller items" is now "no next item": no link,
-- and the cards sit NextPull.html's 18 px under the card
print("3f. no next item")
do
    handed({ fix() })
    draw("no next item")
    check("no 'Or' link", textOf("card.next") == nil and not UI.coachParts.card.orLink.__shown)
    check("the cards sit 18 px under the card", entry("survival").y == entry("card").h + 18)
end

-- REWRITTEN task 12b: Recent pulls are replaced by the last pull; the
-- tank demo has no cooldown windows, so tonight's bars (castLog) and the
-- panel are the look here (harness_summary checks the timeline's parts)
print("4. the last pull")
do
    handed({ fix() })
    HindsightCharDB.castLog = HindsightCharDB.castLog or {}
    -- the demo keeps no pull of its own: one is handed in
    local realSel = NS.SelectedPull
    NS.SelectedPull = function() return { encounterID = 3492, difficultyID = 16, duration = 150 } end
    local key = "3492-16"
    if key then
        HindsightCharDB.castLog[key] = { { ts = 1, dur = 200, alive = 200, out = "w" }, { ts = 2, dur = 260, alive = 260, out = "k" },
            { ts = 3, dur = 150, alive = 150, out = "w" } }
    end
    draw("the last pull")
    local NP = UI.nextParts
    check("the panel is rounded", NP.panel.round.round and NP.panel.__shown)
    check("a bar a pull, 10 px wide, rounded", key and (NP.pool.bars.used or 0) == 3
        and NP.pool.bars[1].__w == 10 and NP.pool.bars[1].round.shape == "pip")
    -- UPDATED round 3 (owner, Dec 22): spare height goes to the bars, 34
    -- px tall at least and 56 at most
    check("the longest is the tallest", key and NP.pool.bars[2].__h >= 34 and NP.pool.bars[2].__h <= 56
        and NP.pool.bars[3].__h < NP.pool.bars[1].__h and NP.pool.bars[1].__h < NP.pool.bars[2].__h, NP.pool.bars[2].__h)
    if key then HindsightCharDB.castLog[key] = nil end
    NS.SelectedPull = realSel
end

NS.Coach = realCoach
print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.done("harness_coachlook")
