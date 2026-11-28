-- Hindsight UI_Overview.lua
-- The OVERVIEW tab (1.10.3, ruling 009 option A):
--   lead card        one tab's lead sentence, verbatim (NS.OverviewLead),
--                    with that tab's rows and an "Open <tab>" button
--   the three areas  one line per tab from its own source (NS.Areas),
--                    each with an Open button
--   deaths changed   the counts only, before then last (14.13)
--   right column     THIS RUN (keys), TONIGHT, RECENT PULLS
--   bottom           the raid pull timeline (casts, boss abilities,
--                    deaths - every tick named on hover), or for a key its
--                    run (boss pulls and deaths over the whole run)
-- The Overview chooses from the tabs' findings and never rewrites them;
-- every finding is listed in full on its own tab. The findings table,
-- the three big area cards and the Reference panel were removed in the
-- Phase B cleanup (harness_focus checks what replaced each).

local ADDON_NAME, NS = ...
local T = NS.T
local UI = NS.UI

-- WHERE THE OVERVIEW SPLITS: the left column (strip, fix card, evidence
-- cards) and the right column. One constant, read by every left-column
-- element - two hard numbers once drifted apart and overlapped.
NS.COL_SPLIT = 0.64

local CONTENT_W = UI.CONTENT_W
local content = UI.content
local ColW = UI.ColW
local SectionPanel, RowDivider = UI.SectionPanel, UI.RowDivider
local HeaderStripe = UI.HeaderStripe
local Cells, CellDividers = UI.Cells, UI.CellDividers
local TakeHeader, TakeRow = UI.TakeHeader, UI.TakeRow
local FitRow, Stripe = UI.FitRow, UI.Stripe
-- The tab bar's switcher: the strip, the fix card and the evidence cards
-- all open the tab that explains them.
local SetTab = UI.SetTab

-- ============================================================
-- [B 1.10.3] B5 (ruling 009): THE LEAD AND THE THREE AREAS
-- ============================================================
--
-- The lead is one tab's lead sentence, verbatim (NS.OverviewLead: the
-- tab chosen by NS.Priorities' order and NS.CanLead). The Overview
-- chooses; it never rewrites. Under it, "The three areas": one line per
-- tab from that tab's own source (NS.Areas), each with an Open button.
-- Replaces 1.10.2's status strip ("N to review"), its WHAT TO LOOK AT
-- FIRST card (a finding's title, "Cast X more") and its evidence cards:
-- the same three areas, said by the tabs themselves.

local LEAD_TAB_NAME = { BUILD = "Build", EXECUTION = "Execution", SURVIVAL = "Survival" }
local LEAD_ROWS = 5

local function DrawLead(y)
    local L, area
    if NS.OverviewLead then L, area = NS.OverviewLead() end
    if not L then return y end
    local colW = CONTENT_W
    local rows
    if type(L.rows) == "table" and #L.rows > 0 then
        rows = {}
        for i = 1, math.min(LEAD_ROWS, #L.rows) do rows[i] = L.rows[i] end
    end
    local _, h = T.LeadCard(content, { x = 0, y = y, w = colW,
        sentence = L.text, rows = rows, basis = L.basis or L.sub,
        area = "OVERVIEW", template = area .. " " .. tostring(L.template),
        link = { text = "Open " .. (LEAD_TAB_NAME[area] or area),
                 onClick = function() if SetTab then SetTab(area) end end } })
    return y - h - T.gap * 2
end

local AREA_ORDER = { { "build", "BUILD" }, { "execution", "EXECUTION" }, { "survival", "SURVIVAL" } }
local function AreaButton(i)
    content.areaOpen = content.areaOpen or {}
    local b = content.areaOpen[i]
    if not b then
        b = T.LinkButton(content, "Open", 24)
        content.areaOpen[i] = b
    end
    return b
end

local function DrawAreas(y)
    local areas = NS.Areas and NS.Areas() or {}
    local colW = math.floor((CONTENT_W - T.gap * 6) * NS.COL_SPLIT)
    local col = { x = 0, w = colW }
    for _, b in ipairs(content.areaOpen or {}) do b:Hide() end
    local any = false
    for _, k in ipairs(AREA_ORDER) do if areas[k[1]] then any = true end end
    if not any then return y end
    y = TakeHeader("THE THREE AREAS", y, col)
    local top = y
    for i, k in ipairs(AREA_ORDER) do
        local a = areas[k[1]]
        if a then
            local r; r, y = TakeRow(y, col)
            r.left:SetWidth(colW - 120)
            r.left:SetText(T.hex(T.muted, (LEAD_TAB_NAME[k[2]] or k[2]):upper())
                .. "    " .. T.hex(T.text, tostring(a.line or "")))
            local b = AreaButton(i)
            b:ClearAllPoints()
            b:SetPoint("RIGHT", r, "RIGHT", -8, -6)
            local tab = k[2]
            b:SetScript("OnClick", function() if SetTab then SetTab(tab) end end)
            b:Show()
            local sr; sr, y = TakeRow(y, col)
            -- [1.10.4] 96, not 120: the Open button is ~60px at -8, and the
            -- 14px the box gutter took made Execution's basis line wrap
            -- "kills" under the label (owner's screenshots, 11-27).
            sr.left:SetWidth(colW - 96)
            sr.left:SetText(T.hex(T.muted, "            " .. tostring(a.sub or "")))
            y = y - 6
        end
    end
    SectionPanel(top, y, col)
    return y - T.margin
end

local function DrawOverview(y)
    local areas = NS.Areas and NS.Areas() or {}
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()

    -- Title carries the population too. Every number below is relative
    -- to it, and a reader who misses that misreads the screen.
    --
    -- The hero name and the sample count must describe the SAME thing.
    -- This read CurrentHeroTree (the PLAYER's tree) next to
    -- prof.samples (the population count), so an unsegmented profile
    -- rendered "VOIDWEAVER · 24 REFERENCE PLAYERS" - 24 is the whole
    -- spec, including the other tree, and the juxtaposition claims 24
    -- Voidweavers. Ask HeroProfile which population it actually
    -- returned and label accordingly.
    local prof, _, hInfo
    if NS.HeroProfile then prof, _, hInfo = NS.HeroProfile() end
    local segmented = hInfo and (hInfo.mode == "hero" or hInfo.mode == "thin")
    -- The hero tree is the window's headline now, so the encounter row
    -- does not repeat it. What it still says is the case the headline
    -- cannot: that the player has a tree and THIS encounter's data does
    -- not distinguish it, which is a property of the encounter rather
    -- than of the character.
    local heroTag
    if hInfo and hInfo.name and hInfo.mode == "unsegmented" then
        -- Third copy of this phrase. The header was reworded because
        -- "spec-wide" reads as "not for this boss"; the label says
        -- which axis is actually missing.
        heroTag = "BOTH HERO TREES"
    end
    local _ = segmented
    -- WHO YOU ARE BEING COMPARED AGAINST, in terms a reader can check.
    --
    -- "Top Logs (95th percentile)" was the obvious label and it asserts
    -- a statistic nothing computes: the cohort is the top N ranked
    -- parses, selected by rank, not a percentile band. Every part of
    -- the line below is a number the data actually carries.
    --
    -- The DIFFICULTY belongs here and not only on the Build tab. Most
    -- Season 2 raid profiles fell back to heroic when mythic could not
    -- field ten parses, and a reference labelled only by the encounter
    -- silently invites the reader to assume mythic.
    --
    -- Cast logs are stated separately from players because they are a
    -- different and usually smaller number - fifteen builds behind five
    -- cast logs is a real and common shape, and one figure would hide
    -- which half of the comparison is thin.
    local ctx = {}
    if prof and prof.samples then
        ctx[#ctx + 1] = prof.samples .. " REFERENCE PLAYERS"
    end
    -- The cast-log count of the data Execution SCORES against - your
    -- tree's bucket - not the blend's. Otherwise the header would say
    -- 20 logs while the findings under it stand on 8.
    local castProf = NS.CastProfile and NS.CastProfile()
    local castN = castProf and castProf.castSamples
    if prof and castN and castN ~= prof.samples then
        ctx[#ctx + 1] = castN .. " CAST LOGS"
    end
    if prof and prof.difficulty then
        ctx[#ctx + 1] = tostring(prof.difficulty):upper()
    end
    -- Keys, for dungeons. The reference is not "top logs" in any
    -- abstract sense; it is these key levels, and a +14 player and a
    -- +20 player should both be able to see which they are reading.
    local ks = prof and prof.keystone
    if ks and ks.min and ks.max then
        ctx[#ctx + 1] = (ks.min == ks.max)
            and ("KEY " .. ks.min)
            or string.format("KEYS %d-%d", ks.min, ks.max)
    end
    -- THIS MOVED. It used to be a full-width strip across the top:
    -- "NEK'ZALI THE SOULCOILER · 15 REFERENCE PLAYERS · 10 CAST LOGS ·
    -- MYTHIC". Two problems with that position. The encounter name was
    -- already in the dropdown eight pixels above it, and the strip
    -- spent the widest row on the screen on facts the reader consults
    -- once and then stops seeing - directly above the three cards that
    -- are the actual answer.
    --
    -- The right column below runs empty under Recent Pulls on almost
    -- every encounter, which is where a reference block belongs: beside
    -- the findings it qualifies, readable when wanted, out of the way
    -- when not. Built here, drawn there.
    local quickCtx = ctx
    local quickHero = heroTag

    -- Defined BEFORE it is called, and LOCAL. A Lua local is assigned
    -- when execution reaches the definition, so defining this after
    -- the call site left it nil and the findings silently absent -
    -- cards and a session summary with no answer above them, and
    -- nothing would error. Dropping `local` would have leaked a global
    -- named DrawFindings instead, which the scope check would catch
    -- but only after it shipped.
    -- Rank narrow, finding wide, the two evidence columns equal. The
    -- title column carries the icon tile as well as the text, so it
    -- keeps the lion's share.
    -- THE CONCEPT'S ROW: rank, finding, the you-against-them pair, the
    -- evidence behind it, and the affordance that it opens. Five
    -- columns because a comparison and a sample size are different
    -- kinds of fact; sharing one cell is what produced
    -- "5.3 » 9.7 / min · 10 samples" overflowing a 127px column.
    local FIND_F = { 0.06, 0.44, 0.20, 0.26, 0.04 }
    local FIND_J = { "LEFT", "LEFT", "LEFT", "RIGHT", "RIGHT" }


    -- Then the specific findings, grouped by area.
    -- TRIAGE FIRST, THEN DETAIL.
    --
    -- The three area cards are the synopsis: how the build, the
    -- execution and the survival of this pull came out, in three
    -- numbers. They belong at the top, because the reader decides
    -- which tab to open from them. The findings below say what to
    -- look at inside whichever area the cards pointed at.

    -- Status rather than a number: "100 minus a penalty I invented"
    -- cannot survive the question "why am I a 78?".
    -- Held before the cards are drawn: in the concept the right column
    -- starts level with them, so RECENT PULLS runs the full height of
    -- the cards AND the findings beside it rather than beginning below
    -- everything. One band, two columns of different content.
    -- B2: the status strip (the three big cards are gone).
    -- [B 1.10.3] B5: the strip is gone; the lead, then the three areas

    -- THE BAND STARTS HERE.
    --
    -- Findings on the left, pull history on the right, from the top of
    -- the content area. Previously the findings ran full width and the
    -- history sat below them, which on an encounter with four findings
    -- put the pull list under the fold - and the pull list is how a
    -- reader orients before they read anything else.
    --
    -- The findings still dominate: they take the wider column and the
    -- right column holds only short, factual rows.
    -- Phase B: the number one fix leads the page.
    -- [B 1.10.3] L1: the lead card sits above every table, the side
    -- column's included, so it takes the full width and both columns
    -- start under it.
    y = DrawLead(y)
    local cardTop = y
    y = DrawAreas(y)
    local bandTop = y
    -- GUTTER WIDE ENOUGH FOR TWO PANEL EDGES.
    --
    -- The columns were 16px apart and each panel reaches 8px past its
    -- column on both sides, so the left panel's right edge landed
    -- exactly on the right panel's left edge - two tiles fused into one
    -- outline with a seam down it. 32 leaves 8px of background visible
    -- between them, which is what makes them read as separate cards.
    local GUTTER = T.gap * 6
    -- TWO THIRDS AND ONE THIRD, matching the concept and the card row
    -- above it. At 0.58 the seam between the columns fell 104px from
    -- the nearest card boundary, so every edge below the cards
    -- disagreed with every edge above them. At 2/3 the seam lands on
    -- the third card, which means RECENT PULLS begins exactly where
    -- SURVIVAL begins - and RECENT PULLS is a list of pulls and their
    -- deaths, so the column literally sits under the card it reports
    -- on.
    -- 0.64, was 0.66. The extra window width alone would have given the
    -- right column 34 more pixels; the ratio gives it 57. The left
    -- column holds findings, which wrap; the right holds numbers, which
    -- clip. Clipping is the worse failure, so the fixed-width content
    -- gets the slack.
    local colL = { x = 0, w = math.floor((CONTENT_W - GUTTER) * NS.COL_SPLIT) }
    -- ROOM FOR THE PANEL BORDER, not just for the text.
    --
    -- SectionPanel insets 14px either side of a column. For the right
    -- column that put its border 14px PAST the content, where the
    -- window frame hid it - so the panel read as three-sided. Clamping
    -- the panel to CONTENT_W made the border appear, but then it landed
    -- exactly where the content ends: "55% fighting" and the TIME
    -- column of RECENT PULLS touched the line.
    --
    -- Fixed by reserving the inset here instead. The column is 14px
    -- narrower, the panel fills the space it vacates, and right-aligned
    -- numbers have air between them and the border. Taking it off the
    -- COLUMN rather than clipping the panel is what makes the two agree
    -- about where the edge is.
    local PANEL_INSET = 14
    local colR = { x = colL.w + GUTTER,
                   w = CONTENT_W - colL.w - GUTTER - PANEL_INSET }
    local yL, yR = bandTop, cardTop
    -- Held so the findings tile can be closed against the taller
    -- column after both have been drawn.
    local findingsTop, findingsBot
    -- The last section in the left column, held open until the right
    -- column's height is known.
    local lastLeftTop, lastLeftBot
    local lastRightTop

    do
        NS.__findingsTop = nil
        -- The panel is CLOSED LATER, once the right column's height is
        -- known. TONIGHT moved right, so the left column is one section
        -- against three and its tile ended ~200px above the other -
        -- which reads as a half-finished screen rather than as two
        -- columns. Closing it against the taller column makes the band
        -- a rectangle whatever either side contains.
        findingsTop, findingsBot = NS.__findingsTop, yL
        lastLeftTop, lastLeftBot = findingsTop, yL
        if findingsTop and yL < findingsTop then
            yL = yL - T.margin
        else
            findingsTop = nil
        end
    end
    yL = yL - T.gap


    -- First-run journey: a brand-new install has no pulls and no death
    -- history, so the cards carry nobody. Walk them in, then get out of
    -- the way. (NS.IsFirstRun: no pull and no encounter history. It no
    -- longer counts defensives: Healthstone is tracked by default, so
    -- that count was never zero and the guide never showed. Ruling 001.)
    if NS.IsFirstRun() then
        yL = TakeHeader("GETTING STARTED", yL, colL)
        -- What a new user has to understand before the numbers mean
        -- anything: what is being compared, and what the addon does NOT
        -- claim. Two lines, once, then it never appears again.
        local intro; intro, yL = TakeRow(yL, colL)
        intro.left:SetWidth(colL.w - 20)
        intro.left:SetText(T.hex(T.text2,
            "Hindsight compares your pulls against strong logged parses for your spec on this fight."))
        local intro2; intro2, yL = TakeRow(yL, colL)
        intro2.left:SetWidth(colL.w - 20)
        intro2.left:SetText(T.hex(T.muted,
            "It does not define a correct rotation. Where strong players disagree, it says so."))
        -- The demo first: a finished example shows what the cards mean
        -- before the player has a pull of their own.
        local demo; demo, yL = TakeRow(yL, colL)
        demo.left:SetWidth(colL.w - 20)
        demo.left:SetText(T.hex(T.action,
            "To see a finished example first, click here or type /hind demo."))
        demo:SetScript("OnMouseUp", function()
            if NS.DemoToggle then NS.DemoToggle("") end
        end)
        yL = yL - 6
        local steps = {
            -- Defensives are registered for the class automatically
            -- (ApplyClassPresets); the step says where to check them,
            -- not that the player must set them.
            "1. Your defensives are detected for your class. Check them in Settings (click here, or /hind def).",
            -- NOT A TARGET DUMMY. This line used to say "a boss, a key,
            -- even a target dummy", and a dummy records NOTHING:
            -- recording starts on ENCOUNTER_START or
            -- CHALLENGE_MODE_START, which the game fires for a boss
            -- encounter and for a key, and for nothing else. Trash,
            -- dummies, delves and open world fire neither.
            --
            -- So the first thing the addon told a new player to do was
            -- the one thing that cannot work, and a user reported
            -- exactly that: "no data even after many pulls". They were
            -- following the instructions.
            "2. Pull a raid or dungeon BOSS, or start a key. Casts and deaths record themselves.",
            "   Trash and target dummies are not recorded - the game only marks a boss or a key.",
            "3. Come back. The cards above fill in, and WHAT TO LOOK AT FIRST shows where to start.",
        }
        for i, txt in ipairs(steps) do
            local r; r, yL = TakeRow(yL, colL)
            r.left:ClearAllPoints()
            r.left:SetPoint("LEFT", 2, 0)
            r.left:SetWidth(colL.w - 20)
            r.left:SetText(T.hex(i == 1 and T.action or T.text2, txt))
            if i == 1 then
                r:SetScript("OnMouseUp", function()
                    if NS.ToggleSettings then NS.ToggleSettings() end
                end)
            end
        end
        yL = yL - 8
    end

    -- BEFORE YOU PULL removed.
    --
    -- Enchants and gems are a pre-raid checklist, not a retrospective.
    -- Hindsight is what you open AFTER a pull to learn from it, and a
    -- permanent green "READY" row spent a section of the most valuable
    -- screen restating something the player settled before they zoned
    -- in. The gear check still runs; it simply no longer occupies the
    -- overview.


    -- Recent Pulls and What Changed continue the same two columns the
    -- findings opened, so the right column reads as one panel rather
    -- than two that happen to be the same width.
    -- RECENT PULLS.
    --
    -- The most recent attempts on this encounter, newest first. No
    -- grades and no findings column: a stored pull holds date,
    -- duration, success and deaths, and nothing else. The concept art
    -- shows "3 to review" per pull, which would mean re-running the
    -- whole analysis against a pull whose cast data was overwritten the
    -- moment the next one started.
    --
    -- Colour only on the result, and restrained: a kill is not praise
    -- and a wipe is not a rebuke, they are what happened. Duration and
    -- deaths stay neutral because a 4:12 wipe is not worse than a 6:43
    -- wipe in any sense this addon can establish.
    do
        local mh5 = NS.MM and NS.MM.Hist and NS.MM.Hist()
        -- The merged history, not a lookup: RECENT PULLS went blank
        -- when the key stopped naming a stored bucket.
        local k5, h5
        if mh5 and NS.SelectedDeathKey then k5, h5 = NS.SelectedDeathKey() end
        local enc5 = h5 or (k5 and mh5 and mh5.encounters
            and mh5.encounters[k5])
        local plist = enc5 and enc5.pulls
        if type(plist) == "table" and #plist > 0 then
            -- WHOSE PULLS, AND AT WHAT DIFFICULTY.
            --
            -- The rows carried a result, a date, deaths and a duration,
            -- and nothing said which fight they were. In the concept
            -- each row names its boss, because that list spans
            -- encounters; here the history key is
            -- "encounterID-difficultyID", so every pull in this list is
            -- the same boss at the same difficulty by construction.
            -- Repeating the name five times would be noise, so it goes
            -- in the header once - which is also where a reader looks
            -- to find out what a section is about.
            --
            -- Difficulty comes off the key rather than from the current
            -- group: browsing last week's Heroic pulls while standing
            -- in a Mythic raid must say Heroic.
            local difficultyOf = {
                [14] = "Normal", [15] = "Heroic", [16] = "Mythic",
                [17] = "Raid Finder", [23] = "Mythic", [8] = "Mythic+",
            }
            local encName5 = (enc5 and enc5.name)
                or (sel and sel.name) or nil
            local diffID5 = tonumber(tostring(k5 or ""):match("%-(%d+)$"))
            local diffName5 = diffID5 and difficultyOf[diffID5] or nil
            local rpTitle = "RECENT PULLS"
            if encName5 then
                rpTitle = rpTitle .. "  ·  " .. string.upper(encName5)
            end
            if diffName5 then
                rpTitle = rpTitle .. "  ·  " .. string.upper(diffName5)
            end
            yR = TakeHeader(rpTitle, yR, colR)
            local topRP = yR
            -- Same treatment as the findings table: name the columns,
            -- rule under the heading, hairline between rows. These rows
            -- have carried a result, a date, a death count and a
            -- duration since they were written, and nothing has ever
            -- said which was which.
            local RP_F = { 0.26, 0.34, 0.22, 0.18 }
            local RP_J = { "LEFT", "LEFT", "LEFT", "RIGHT" }
            HeaderStripe(yR, colR)
            local ph; ph, yR = TakeRow(yR, colR)
            Cells(ph, colR, RP_F, {
                T.hex(T.muted, "RESULT"), T.hex(T.muted, "DATE"),
                T.hex(T.muted, "DEATHS"), T.hex(T.muted, "TIME"),
            }, RP_J)
            local rpHead = yR
            yR = yR - 2
            RowDivider(yR, colR, 4)
            yR = yR - 6
            local shown = 0
            for i = #plist, 1, -1 do
                if shown >= 5 then break end
                local pu = plist[i]
                if type(pu) == "table" then
                    shown = shown + 1
                    local nd = #(pu.deaths or {})
                    local mins = math.floor((pu.duration or 0) / 60)
                    local secs = math.floor((pu.duration or 0) % 60)
                    if shown > 1 then
                        RowDivider(yR + 4, colR, 4)
                        yR = yR - 3
                    end
                    local rr; rr, yR = TakeRow(yR, colR)
                    -- FOUR CELLS, NOT TWO PAIRS. "RESULT · DATE" on the
                    -- left and "DEATHS · TIME" on the right named four
                    -- columns while drawing two, so nothing lined up
                    -- under its own heading and there was no rule to
                    -- follow down.
                    --
                    -- KILL green, wipe red; deaths red, none green. The
                    -- outcome of a pull is the one place on this screen
                    -- where the reader wants the colour to do the
                    -- reading for them, and a list of five pulls is
                    -- scanned rather than read.
                    Cells(rr, colR, RP_F, {
                        T.Outcome(pu.success),
                        T.hex(T.muted, tostring(pu.date or "")),
                        -- neutral, as PULL BY PULL's "clean": green is a kill
                        (nd == 0) and T.hex(T.text2, "no deaths")
                            or T.hex(T.danger, NS.Plural(nd, "death")),
                        T.hex(T.text2, string.format("%d:%02d",
                            mins, secs)),
                    }, RP_J)

                end
            end
            yR = yR - 6
            -- The rules run from the TOP of the heading row, not from
            -- under it, so each column is a lane the heading sits
            -- inside rather than a label hovering above a gap.
            CellDividers(topRP, yR, colR, RP_F)
            SectionPanel(topRP, yR, colR)
            yR = yR - T.margin
        end
    end

    -- TONIGHT sits in the right column, between RECENT PULLS and
    -- REFERENCE: the night's shape, the pulls that made it and the
    -- data behind the comparison are one reading order, and they
    -- were split across both columns. Moving it also balances the
    -- band, which previously ran three sections deep on the left
    -- and two on the right and left a void at bottom-right.
    -- The overview read thin: three cards, a short list, and a footnote
    -- floating in empty space. Between the cards and the findings, give
    -- the between-pulls glance a raider actually wants: tonight's pace
    -- and the last pull, one line each. Renders only when data exists.
    -- "Last pull" here means the last pull ON THIS ENCOUNTER. Reading
    -- the global slot put "Entombed Sentinels 2:24" under a header
    -- that said Ula'tek, which is the same confusion this section was
    -- added to remove.
    --
    -- The session pace beside it stays global on purpose: it is about
    -- the night, not the boss, and its own label says so.
    local lp = NS.SelectedPull and NS.SelectedPull()
    local pace = NS.MM and NS.MM.SessionPace and NS.MM.SessionPace()
    if lp or pace then
        local function mmss(sec)
            sec = math.max(0, math.floor(tonumber(sec) or 0))
            return string.format("%d:%02d", sec / 60, sec % 60)
        end
        -- THIS RUN (B5): for a key, the run's own facts - level, result,
        -- time against the timer, party deaths and time lost - read from the
        -- run summary the Survival tab uses.
        do
            local rs
            if sel and sel.kind == "dungeon" and NS.MM and NS.MM.BuildRunSummary
               and NS.SelectedDeathKey then
                local key = NS.SelectedDeathKey()
                if key then
                    local okR, s = pcall(NS.MM.BuildRunSummary, key)
                    if okR then rs = s end
                end
            end
            if rs then
                local function mmss(sec)
                    sec = math.floor(tonumber(sec) or 0)
                    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
                end
                yR = TakeHeader("THIS RUN", yR, colR)
                local topRun = yR
                local r
                r, yR = TakeRow(yR, colR)
                local result = (rs.status == "timed") and T.hex(T.text, "in time")
                    or (rs.status == "depleted") and T.hex(T.text2, "over time")
                    or (rs.status == "abandoned") and T.hex(T.muted, "abandoned")
                    or ""
                r.left:SetText(T.hex(T.text, string.format("+%s %s",
                    tostring(rs.level or "?"), tostring(rs.name or ""))))
                r.right:SetText(result)
                if rs.timeSec and rs.timeLimit and rs.timeLimit > 0 then
                    RowDivider(yR + 4, colR, 4); yR = yR - 3
                    r, yR = TakeRow(yR, colR)
                    r.left:SetText(T.hex(T.text2, "Time"))
                    r.right:SetText(T.hex(T.text, mmss(rs.timeSec))
                        .. T.hex(T.muted, " of " .. mmss(rs.timeLimit)))
                    -- the timer, drawn: how much of it the run used
                    local bar = content.runTimer
                    if not bar then
                        bar = CreateFrame("Frame", nil, content)
                        bar.bg = T.Fill(bar, T.panel, 1, "BACKGROUND")
                        bar.bg:SetAllPoints()
                        bar.fill = T.Fill(bar, T.text, 1, "ARTWORK")
                        bar.fill:SetPoint("TOPLEFT", 0, 0)
                        bar.fill:SetPoint("BOTTOMLEFT", 0, 0)
                        content.runTimer = bar
                    end
                    local bw = (colR.w or 200) - 24
                    local frac = math.min(1, rs.timeSec / rs.timeLimit)
                    local fc = (rs.timeSec <= rs.timeLimit) and T.text or T.text2
                    bar.fill:SetColorTexture(fc[1], fc[2], fc[3], 1)
                    bar.fill:SetWidth(math.max(1, math.floor(bw * frac)))
                    bar:ClearAllPoints()
                    bar:SetPoint("TOPLEFT", content, "TOPLEFT", (colR.x or 0) + 12, yR - 2)
                    bar:SetSize(bw, 6)
                    bar.hindsightFrac = frac
                    bar:Show()
                    yR = yR - 12
                end
                if rs.partyDeaths then
                    RowDivider(yR + 4, colR, 4); yR = yR - 3
                    r, yR = TakeRow(yR, colR)
                    r.left:SetText(T.hex(T.text2, "Party deaths"))
                    r.right:SetText(T.hex(T.text, tostring(rs.partyDeaths))
                        .. T.hex(T.muted, "  \194\183  yours " .. tostring(rs.totalDeaths or 0)))
                end
                if rs.timeLost and rs.timeLost > 0 then
                    RowDivider(yR + 4, colR, 4); yR = yR - 3
                    r, yR = TakeRow(yR, colR)
                    r.left:SetText(T.hex(T.text2, "Lost to deaths"))
                    r.right:SetText(T.hex(T.text2, mmss(rs.timeLost)))
                end
                SectionPanel(topRun, yR, colR)
                yR = yR - T.gap * 2
            end
        end
        -- [B 1.10.3 fix2] F6: TONIGHT only when the session is today. It
        -- showed 11-16's 21 pulls on 11-17; an earlier session names its
        -- date ("SESSION · NOV 16"). With no time on record, as before.
        -- (MM_Session's SessionPace dates the session; no clock here.)
        local tnToday, tnHead = true, "TONIGHT"
        if pace and pace.today == false and pace.dateLabel then
            tnToday = false
            tnHead = "SESSION  \194\183  " .. pace.dateLabel
        end
        yR = TakeHeader(tnHead, yR, colR)
        local topTN = yR
        -- Session, Last pull and Prog are three records, so they get
        -- the rule between them that every other list has. `tnRow`
        -- keeps the "divider before all but the first" logic in one
        -- place rather than repeating it at each of the three sites.
        local tnFirst = true
        local function tnRule()
            if not tnFirst then
                RowDivider(yR + 4, colR, 4)
                yR = yR - 3
            end
            tnFirst = false
        end
        if pace then
            tnRule()
            local r; r, yR = TakeRow(yR, colR)
            r.left:SetText(T.hex(T.text2, "Session"))
            -- TERSE, BECAUSE THE COLUMN IS 334px WIDE.
            --
            -- These rows were written for a 603px column and moved into
            -- a third of the content width, where "3 pulls · avg break
            -- 4:05 · 40% of the night in combat" ran straight through
            -- its own label - a live screenshot showed "Session" and
            -- "3 pulls" overprinted as "S3-pulls". The facts stay; the
            -- sentence around them goes.
            -- [A 1.10.4] 14.13(b): "2:12 break" could read as one break of
            -- 2 h 12 min. The row is the count; the average is its own row.
            r.right:SetText(T.hex(T.text, NS.Plural(pace.pulls or 0, "pull")))
            -- [B 1.10.3] fix 12: "70% fighting" - of what? Its own row.
            if pace.combatPct then
                local rc; rc, yR = TakeRow(yR, colR)
                rc.left:SetWidth(colR.w - 10)
                rc.left:SetText(T.hex(T.muted, string.format(
                    tnToday and "In combat for %.0f%% of tonight's session"
                        or "In combat for %.0f%% of that session", pace.combatPct)))
            end
            if pace.avgDown then
                local ra; ra, yR = TakeRow(yR, colR)
                ra.left:SetWidth(colR.w - 10)
                ra.left:SetText(T.hex(T.muted, "On average " .. mmss(pace.avgDown) .. " between pulls"))
            end
        end
        if lp then
            tnRule()
            local r; r, yR = TakeRow(yR, colR)
            -- [1.10.4] the Session rows are the night's, whatever was
            -- pulled; this row is the selected boss's. Under TONIGHT, a
            -- 7:30 from Monday read as tonight's pull (owner, 11-27), so
            -- it says whose it is, and its day when that is not today.
            local lpLabel = "Last pull on this boss"
            local day = NS.MM and NS.MM.DayLabelIfNotToday and NS.MM.DayLabelIfNotToday(lp.ts or lp.startedAt)
            if day then lpLabel = lpLabel .. "  \194\183  " .. day end
            r.left:SetText(T.hex(T.text2, lpLabel))
            -- The encounter name can be anything up to "Broodtwister
            -- Ovi'nax", so it is the first thing dropped when the row
            -- has to fit: the header two panels up already names the
            -- fight, and the reader is looking at its data.
            -- No cast count (J2): `lp.events` counts every SUCCEEDED event,
            -- procs and items included (296 shown against 129 presses), and
            -- it was compared with nothing. Execution carries casts a minute.
            r.right:SetText(T.hex(T.text, mmss(lp.duration or 0)))
        end

        -- Prog strip v2. The old version drew a fixed-height tile per
        -- pull, which said nothing a one-line summary didn't. On a prog
        -- boss DURATION IS PROGRESS, so bar height = pull length against
        -- your best, and the rising staircase is the thing a raider
        -- actually wants to see. Deaths sit below the bar instead of
        -- eating into it, and a hairline marks your best pull.
        -- ONE CONTAINER, ONE HIDE.
        --
        -- These were four parallel arrays of textures parented directly
        -- to `content`, each hidden by its own loop in two places. Any
        -- widget that misses a loop - or is created after one runs -
        -- survives the tab switch and paints over whatever the next tab
        -- draws, which is how the death dots ended up on EXECUTION and
        -- BUILD. Parenting to a container makes the leak structurally
        -- impossible: hiding the parent hides every child, including
        -- ones added later.
        local strip = content.progStrip
        if not strip then
            strip = CreateFrame("Frame", nil, content)
            content.progStrip = strip
            content.pullTiles, content.pullDots, content.pullHots = {}, {}, {}
        end
        strip:ClearAllPoints()
        -- COLUMN X, NOT ZERO. Every bar, death dot and hover zone
        -- anchors to this frame, so this one point places the whole
        -- strip. It was a bare 0 because the strip only ever lived in
        -- the left column, where 0 IS the column; moved to the right
        -- column with TONIGHT, the bars stayed at x=0 and drew across
        -- the findings panel while leaving a hole in their own tile.
        strip:SetPoint("TOPLEFT", content, "TOPLEFT", colR.x, 0)
        strip:SetSize(colR.w, 1)
        strip:Show()
        for _, t in ipairs(content.pullTiles) do t:Hide() end
        -- PAIRS, NOT IPAIRS, FOR THE DOTS.
        --
        -- Death dots are indexed (pull - 1) * 3 + k, so a night where
        -- pull 1 died and pull 2 did not leaves index 1 filled and 2..3
        -- empty. `ipairs` stops at the first nil, so only the very first
        -- dot was ever hidden and every other one stayed on screen from
        -- whichever draw last created it - which is why the dots
        -- appeared to drift away from their bars: they were not drifting,
        -- they were leftovers from a longer night still sitting at their
        -- old x.
        --
        -- The tiles and hot zones above are densely indexed by pull, so
        -- ipairs is correct for them and only this one was wrong.
        for _, t in pairs(content.pullDots) do t:Hide() end
        for _, t in ipairs(content.pullHots) do t:Hide() end
        if content.pullBest then content.pullBest:Hide() end

        local sel2 = NS.SelectedEncounter and NS.SelectedEncounter()
        local mh = NS.MM and NS.MM.Hist and NS.MM.Hist()
        local encKey, encHist
        if mh and NS.SelectedDeathKey then
            encKey, encHist = NS.SelectedDeathKey()
        end
        local pulls = (encHist and encHist.pulls)
            or (encKey and mh.encounters[encKey]
                and mh.encounters[encKey].pulls) or nil

        if pulls and #pulls >= 3 then
            local showN = math.min(28, #pulls)
            local firstP = #pulls - showN + 1
            local bestDur, kills, noDeaths = 0, 0, 0
            for i = 1, #pulls do
                local d = tonumber(pulls[i].dur or pulls[i].duration) or 0
                if d > bestDur then bestDur = d end
                if pulls[i].success then kills = kills + 1 end
                if #(pulls[i].deaths or {}) == 0 then noDeaths = noDeaths + 1 end
            end
            bestDur = math.max(1, bestDur)

            -- ONE RUNAWAY PULL MUST NOT FLATTEN THE OTHER TWENTY-FOUR.
            --
            -- Every bar was drawn against the LONGEST pull. A history
            -- containing a 43:00 entry - a pull left running, not an
            -- attempt - put every real 6:35 attempt at 15% height, so
            -- the strip was one spike and a row of stubs and said
            -- nothing about progression at all.
            --
            -- Scaled to the ninth decile instead, which tracks the
            -- attempts that actually happened, and anything above it
            -- tops out. The outlier still draws, at full height, where
            -- it is obviously an outlier rather than the ruler
            -- everything else is measured by.
            local scaleDur
            do
                local sorted = {}
                for i = 1, #pulls do
                    sorted[#sorted + 1] =
                        tonumber(pulls[i].dur or pulls[i].duration) or 0
                end
                table.sort(sorted)
                local idx = math.max(1, math.ceil(#sorted * 0.9))
                scaleDur = math.max(1, sorted[idx] or bestDur)
            end

            local function mmss2(sec)
                sec = math.max(0, math.floor(tonumber(sec) or 0))
                return string.format("%d:%02d", sec / 60, sec % 60)
            end

            tnRule()
            local rlab; rlab, yR = TakeRow(yR, colR)
            rlab.left:SetText(T.hex(T.text2, "Prog"))
            -- [B 1.10.3 fix2] D3: Prog counts the selected pull's
            -- difficulty (SelectedDeathKey filters) and names it
            -- [A 1.10.4] 14.9: one state, one name. A pull with no death of
            -- yours is "no deaths" everywhere: "clean" claimed more than the
            -- count does (a wipe with no death of yours isn't clean for the
            -- raid). Word for word, one space each side of the dot.
            rlab.right:SetText(T.hex(T.muted, string.format(
                "%s \194\183 longest %s \194\183 %s with no deaths",
                NS.ScopedPulls(#pulls, encHist), mmss2(bestDur), tostring(noDeaths))))
            -- "best 43:00" called the longest pull the best one. On a
            -- progression boss the longest attempt usually IS the
            -- furthest you got, which is why the word was chosen - but
            -- it is not true of a pull nobody was fighting in, and the
            -- screen has no way to tell those apart. "longest" is the
            -- fact; "best" was an interpretation of it.
            if rlab.right.SetMaxLines then rlab.right:SetMaxLines(1) end

            local STRIP_H, DOT_LANE = 40, 10
            local tw = math.max(6, math.min(16,
                (colR.w - 40) / showN - 4))
            local tgap = 4
            -- yR, not y. The prog strip is a 1px anchor frame at the
            -- top of the content area and its tiles are placed relative
            -- to it, so this offset IS the strip's vertical position.
            -- The rename that moved this section into the left column
            -- caught every assignment and every TakeRow call and missed
            -- this read, so the bars drew at the top of the content
            -- area, on top of the findings.
            local yTop = yR - 2

            -- hairline at your best pull, so the staircase has a target
            content.pullBest = content.pullBest
                or T.Fill(strip, T.muted, 0.35, "BACKGROUND")   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
            content.pullBest:ClearAllPoints()
            content.pullBest:SetPoint("TOPLEFT", strip, "TOPLEFT",
                0, yTop - 1)
            content.pullBest:SetSize(showN * (tw + tgap), 1)
            content.pullBest:Show()

            for i = firstP, #pulls do
                local p = pulls[i]
                local idx = i - firstP + 1
                local dur = tonumber(p.dur or p.duration) or 0
                local hgt = math.max(3,
                    math.min(STRIP_H, (dur / scaleDur) * STRIP_H))
                local x = (idx - 1) * (tw + tgap)

                local t = content.pullTiles[idx]
                if not t then
                    t = T.Fill(strip, T.card, 1, "ARTWORK")
                    content.pullTiles[idx] = t
                end
                if p.success then
                    t:SetColorTexture(T.text[1], T.text[2], T.text[3], 0.85)
                else
                    -- wipe: neutral grey (T.wipe), not violet - violet
                    -- is navigation, and a wipe is progress, not error
                    t:SetColorTexture(T.wipe[1], T.wipe[2], T.wipe[3], 0.75)
                end
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", strip, "TOPLEFT", x, yTop - (STRIP_H - hgt))
                t:SetSize(tw, hgt)
                t:Show()

                -- deaths as dots BELOW the bar, capped at three
                local nd = #(p.deaths or {})
                for k = 1, math.min(3, nd) do
                    local di = (idx - 1) * 3 + k
                    local dot = content.pullDots[di]
                    if not dot then
                        dot = T.Fill(strip, T.danger, 0.95, "ARTWORK", 1)
                        content.pullDots[di] = dot
                    end
                    dot:ClearAllPoints()
                    dot:SetPoint("TOPLEFT", strip, "TOPLEFT",
                        x + math.floor(tw / 2) - 1,
                        yTop - STRIP_H - 3 - (k - 1) * 3)
                    dot:SetSize(2, 2)
                    dot:Show()
                end

                local hot = content.pullHots[idx]
                if not hot then
                    hot = CreateFrame("Button", nil, strip)
                    hot:SetScript("OnLeave", function() GameTooltip:Hide() end)
                    content.pullHots[idx] = hot
                end
                hot:ClearAllPoints()
                hot:SetPoint("TOPLEFT", strip, "TOPLEFT", x, yTop)
                hot:SetSize(tw + tgap, STRIP_H + DOT_LANE)
                hot.p, hot.i, hot.dur = p, i, dur
                hot:SetScript("OnEnter", function(sb)
                    GameTooltip:SetOwner(sb, "ANCHOR_TOP")
                    GameTooltip:ClearLines()
                    GameTooltip:AddLine(string.format("Pull %d", sb.i), 1, 0.82, 0)
                    GameTooltip:AddLine(string.format("%s  ·  %s",
                        mmss2(sb.dur), sb.p.success and "KILL" or "wipe"),
                        0.8, 0.8, 0.8)
                    local dl = sb.p.deaths or {}
                    if #dl == 0 then
                        -- 14.9: plain text; this was the addon's last green
                        GameTooltip:AddLine("no deaths", T.text2[1], T.text2[2], T.text2[3])
                    else
                        for k = 1, math.min(3, #dl) do
                            GameTooltip:AddLine(tostring(dl[k].spellName
                                or dl[k].cause or "died"), 1, 0.4, 0.4)
                        end
                        if #dl > 3 then
                            GameTooltip:AddLine(string.format("+%d more", #dl - 3),
                                0.6, 0.6, 0.6)
                        end
                    end
                    GameTooltip:Show()
                end)
                hot:Show()
            end
            -- 12 -> 2. The strip's own bottom lane already carries the
            -- death dots, so the extra padding sat between the bars and
            -- the panel's bottom edge as dead space with nothing in it.
            yR = yR - STRIP_H - DOT_LANE - 2

            -- A KEY, because this strip encodes four things silently.
            --
            -- Bar height is pull length against your best, green is a
            -- kill, grey a wipe (T.wipe), and the hairline across the top is
            -- the best itself. None of it was stated anywhere, so a
            -- reader saw a row of coloured bars and had to guess -
            -- which is the same failure as an axis-less timeline, one
            -- panel over.
            --
            -- Under the strip and muted: it is a key, not a finding.
            local pk; pk, yR = TakeRow(yR, colR)
            pk.left:SetText(T.hex(T.muted, "taller = longer pull"))
            pk.right:SetText(T.Outcome(true)
                .. T.hex(T.muted, "  ·  ")
                .. T.Outcome(false))
            yR = yR - 2
        elseif pulls and #pulls > 0 then
            -- a deliberate empty state beats one lone tile that looks
            -- like a rendering artifact
            tnRule()
            local rlab; rlab, yR = TakeRow(yR, colR)
            rlab.left:SetText(T.hex(T.text2, "Prog"))
            rlab.right:SetText(T.hex(T.muted, string.format(
                "%s so far - three and this fills in",
                NS.ScopedPulls(#pulls, encHist))))   -- [B 1.10.3 fix2] D3
        end
        yR = yR - 6
        SectionPanel(topTN, yR, colR)
            yR = yR - T.margin
    end


    -- WHAT CHANGED - you against your own recent pulls.
    --
    -- The one comparison on this screen with no reference in it. Both
    -- sides are the reader's own pulls, so it works at any level, on any
    -- spec, and on an encounter the reference barely covers - which for
    -- a lot of readers makes it the most trustworthy panel here.
    --
    -- Deaths only, and that is a storage limit rather than a choice: a
    -- stored pull holds date, duration, success and deaths. Cast rates
    -- and opener agreement live on lastPull and are overwritten every
    -- pull, so the other two rows the concept shows have nothing behind
    -- them yet.
    --
    -- The WORDING lives here and the FACT lives in the analysis. It
    -- returns state = "resolved" and this decides that reads as PATTERN
    -- RESOLVED; a sentence chosen in MM_Analysis would put phrasing in
    -- the layer that should only hold measurements.
    do
        local mh4 = NS.MM and NS.MM.Hist and NS.MM.Hist()
        local k4, h4
        if mh4 and NS.SelectedDeathKey then k4, h4 = NS.SelectedDeathKey() end
        local okC, chg = pcall(function()
            return k4 and NS.MM.WhatChanged
                and NS.MM.WhatChanged(h4 or k4) or nil
        end)
        if okC and type(chg) == "table" and chg.rows and #chg.rows > 0 then
            yL = TakeHeader("DEATHS: WHAT CHANGED", yL, colL)
            local topWC = yL
            local cap; cap, yL = TakeRow(yL, colL)
            cap.left:SetWidth(colL.w - 20)
            -- [A 1.10.4] 14.13(a): the caption reads in the order of the
            -- numbers (before, then last), and the rows carry the counts
            -- alone. "1 » 2 more often" rested on one death over five
            -- pulls: two counts can't carry a frequency (house rule 4), so
            -- no "more often", "less often" or "the same" anywhere.
            cap.left:SetText(T.hex(T.muted, string.format(
                "Deaths by cause: the %d %spulls before, then your last %d",   -- D3: the difficulty
                chg.window, (h4 and h4.difficultyName) and (h4.difficultyName .. " ") or "",
                chg.window)))
            for i = 1, math.min(3, #chg.rows) do
                local rowd = chg.rows[i]
                local rw; rw, yL = TakeRow(yL, colL)
                rw.left:SetWidth(colL.w - 170)
                rw.left:SetText(T.hex(T.text, tostring(rowd.name or "?")))
                rw.right:SetText(string.format("%s",
                    -- GLYPHS: LATIN-1 ONLY.
                    --
                    -- The game font renders U+00B7 and U+00B1 and does
                    -- not render the Geometric Shapes block. This was
                    -- U+2192 and came out as an empty box - "0 [] 3" -
                    -- which reads as a rendering fault rather than a
                    -- change. The two other non-Latin-1 characters in
                    -- this file, U+25B2 and U+25BE, are boxes on a live
                    -- client for the same reason.
                    T.hex(T.text2, string.format("%d \194\187 %d",
                        rowd.was, rowd.now))))
            end
            yL = yL - 6
            -- [B 1.10.3 fix2] F7 (398cbf7f): closed at its own rows. It
            -- was the panel stretched to meet the right column, and drew
            -- far taller than its caption and three rows. The findings
            -- panel above closes at its own content too.
            SectionPanel(topWC, yL, colL)
            if lastLeftTop == findingsTop then lastLeftTop, lastLeftBot = nil, nil end
            yL = yL - T.margin
        end
    end

    -- Rejoin at whichever column ran longer.
    -- Both columns are done, so the findings tile can take the band's
    -- full height. `math.min` because y runs negative downward: the
    -- smaller number is the lower edge.
    -- Closed at its own content, not stretched to the right column.
    -- The stretch was added when the left column held findings ALONE
    -- and ended 200px short; with WHAT CHANGED beneath them the left
    -- column carries its own height, and the stretch just drew an
    -- empty tile behind and below the panel under it.
    -- BOTH COLUMNS END LEVEL.
    --
    -- The two columns hold different sections and always will - three
    -- short tables on the right, findings and changes on the left - so
    -- their natural heights never match, and the shorter one left a
    -- ragged step of bare background that made the whole band look
    -- unfinished. The last panel in each column is held open until both
    -- are measured, then closed at the lower of the two.
    --
    -- Only the LAST panel stretches. Stretching every panel would open
    -- gaps between sections; stretching the last one just gives the
    -- column a straight bottom edge.
    local bandBot = math.min(lastLeftBot or yL, yR)
    if findingsTop and findingsTop ~= lastLeftTop then
        SectionPanel(findingsTop, findingsBot, colL)
    end
    if lastLeftTop then
        SectionPanel(lastLeftTop, bandBot, colL)
    end
    if lastRightTop then
        SectionPanel(lastRightTop, bandBot, colR)
    end
    y = math.min(yL, yR)

    -- A positive counterweight to the findings list: the thing that
    -- used to kill you and has stopped. It was buried three scrolls down
    -- on another tab, and it is the most motivating line the addon can
    -- produce.
    do
        local sel3 = NS.SelectedEncounter and NS.SelectedEncounter()
        local mh3 = NS.MM and NS.MM.Hist and NS.MM.Hist()
        local k3, h3
        if mh3 and NS.SelectedDeathKey then k3, h3 = NS.SelectedDeathKey() end
        local sum3 = k3 and NS.MM.BuildEncounterSummary
            and select(2, pcall(NS.MM.BuildEncounterSummary, h3 or k3)) or nil
        if type(sum3) == "table" then
            -- shapes per MM_Analysis: retired is a single record with
            -- .name/.pulls; streak is { current, record, newRecord }
            local line
            local r0 = sum3.retired
            if r0 and (r0.pulls or 0) >= 3 then
                -- [B 1.10.3 fix2] D3: "{n} {D} pulls"
                line = string.format("%s hasn't killed you in %s.",
                    tostring(r0.name or "That"),
                    NS.ScopedPulls(r0.pulls or 0, h3))
            elseif sum3.streak and (sum3.streak.current or 0) >= 2 then
                line = string.format("%s without dying%s.",
                    NS.ScopedPulls(sum3.streak.current, h3),
                    sum3.streak.newRecord and " - a new best" or "")
            end
            if line then
                -- IN A PANEL, like everything else on this screen.
                -- Drawn bare it was one green sentence floating in the
                -- gap between WHAT CHANGED and the timeline, aligned
                -- with nothing - which reads as text that escaped its
                -- container rather than as the good news it is.
                -- A MARGIN ABOVE IT, like every other section.
                --
                -- The two columns above now close at a shared bottom
                -- edge, and this panel started at exactly that edge -
                -- so its tile sat flush against WHAT CHANGED and
                -- REFERENCE with no background between them, reading as
                -- one panel bleeding into another rather than as a
                -- separate note.
                y = y - T.margin
                local topSt = y
                local rr; rr, y = TakeRow(y)
                rr.left:SetPoint("LEFT", 16, 0)
                rr.left:SetWidth(CONTENT_W - 40)
                -- [B 1.10.3] fix 4: plain secondary text, the same as on
                -- Survival. Green was a verdict colour.
                rr.left:SetText(T.hex(T.text2, line))
                y = y - 6
                SectionPanel(topSt, y, nil)
                y = y - T.margin
            end
        end
    end

    -- The pull itself, last: the panels above say how this pull
    -- compared, and this says what it WAS. A reader who disagrees with
    -- a finding comes here to check it against the fight.
    --
    -- Read from the stored pull, NOT through RotationDiff. That
    -- function returns nil when the spec has no reference on this
    -- encounter - correctly, since it exists to compare - and the
    -- timeline is the one panel here with nothing to compare. On a
    -- fight the data does not cover, it is the only thing on the screen
    -- that still works.
    do
        local lp = NS.SelectedPull and NS.SelectedPull()
        if lp and lp.kind == "key" then
            -- A KEY GETS ITS RUN (B5), not the pull timeline: boss pulls and
            -- your deaths over the whole run (UI_Timeline run mode).
            y = UI.DrawTimeline(y - T.gap, lp, { run = true })
        elseif lp then
            y = UI.DrawTimeline(y - T.gap, lp)
        else
            -- SAY THE TAB IS FINISHED. With no pull for this encounter
            -- the Overview simply stopped after What Changed, leaving a
            -- third of the panel blank - which reads as content that
            -- failed to draw rather than as "there is nothing here
            -- yet". One row costs less than that doubt.
            local sel4 = NS.SelectedEncounter and NS.SelectedEncounter()
            y = TakeHeader("PULL TIMELINE", y - T.gap)
            -- TakeNote, not TakeRow: the dungeon wording runs to two
            -- lines, and a fixed-height row would draw the next section
            -- on top of the second one.
            local head4, detail4 = NS.NoPullText(sel4)
            local _
            _, y = UI.TakeNote(y, head4 .. " " .. detail4, T.muted)
        end
    end

    -- DrawOverview must still return y: the findings block used to
    -- be its tail and ended with `return y`. Moving it left the
    -- function falling off the end, so the caller got nil and the
    -- panel height calculation errored - caught by the demo harness,
    -- which renders every tab.
    return y
end

UI.draws.OVERVIEW = DrawOverview
