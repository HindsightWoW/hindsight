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
    -- ONE COACH. Deep dive used to lead with its own sentence ("Melee has
    -- killed you 37 times"), so the two views gave two answers. The coach's
    -- fix card opens both; the tabs below keep their own counts.
    local K = UI.coachKit
    if K and NS.Coach and not (NS.IsFirstRun and NS.IsFirstRun()) then
        local okC, items = pcall(NS.Coach)
        local head = okC and type(items) == "table" and items[1] or nil
        if head then
            local card = content.deepCoach
            if not card then
                card = K.FixCard(content)
                content.deepCoach = card
            end
            UI.coachLayout = {}
            local _, isKey, pulls = K.Recent()
            local tex, glyph, gc, tint = K.IconFor(head, pulls, isKey)
            local tab = ({ SURVIVAL = "Open Stay Alive", EXECUTION = "Open Casting", BUILD = "Open Talents" })[head.tab]
            local onTrack = (head.rung == 7 and head.compared) or head.onTrack
            local green = head.fixed or onTrack
            local h = K.DrawFix(card, content, -y, CONTENT_W, { label = K.LabelFor(head, isKey), accent = UI.CoachAccent(head),
                tone = green and "good" or (head.rung == 7 and "plain" or "fix"), title = head.title, proof = head.proof,
                follow = K.FollowLine(head), streak = K.Streak(head), link = (not green) and tab or nil,
                tex = tex, glyph = glyph, glyphColour = gc, tint = tint })
            card.tab, card.tip = head.tab, K.Tip(head, (not green) and tab or nil)
            -- for /hind debug, as every tab's lead
            NS.leads = NS.leads or {}
            NS.leads.OVERVIEW = { template = "coach" .. tostring(head.rung or ""), text = head.title, tab = head.tab }
            return y - h - T.gap * 2
        end
    end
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

local AREA_LOOK = {
    BUILD     = { name = "Talents",  glyph = "bolt",   colour = "blue",  tint = "tileBlue" },
    -- grey, not amber: amber is the fix's alone (LOOK.md), and this row is
    -- drawn whatever Casting says, "all inside their range" included
    EXECUTION = { name = "Casting",  glyph = "target", colour = "text2", tint = "tileGrey" },
    SURVIVAL  = { name = "Deaths",   glyph = "shield", colour = "coral", tint = "tileCoral" },
}
local AREA_H = 78
local function DrawAreas(y)
    local areas = NS.Areas and NS.Areas() or {}
    local colW = math.floor((CONTENT_W - T.gap * 6) * NS.COL_SPLIT)
    local col = { x = 0, w = colW }
    for _, b in ipairs(content.areaOpen or {}) do b:Hide() end
    for _, r in ipairs(content.areaRows or {}) do r:Hide() end
    local shown = {}
    for _, k in ipairs(AREA_ORDER) do if areas[k[1]] then shown[#shown + 1] = { k[2], areas[k[1]] } end end
    if #shown == 0 then return y end
    y = TakeHeader("BY AREA", y, col)
    local top = y
    content.areaRows = content.areaRows or {}
    -- the panel ends 14 px past the column, where every other one does
    local w = colW + 14
    for i, e in ipairs(shown) do
        local tab, a = e[1], e[2]
        local look = AREA_LOOK[tab]
        local r = content.areaRows[i]
        if not r then
            r = CreateFrame("Frame", nil, content)
            r.tile = T.Tile(r, 44, "bolt")
            r.tile:SetPoint("LEFT", r, "LEFT", 18, 0)
            r.line = T.Label(r, 16, T.text, nil, "semibold")
            r.line:SetPoint("TOPLEFT", r, "TOPLEFT", 78, -16)
            r.sub = T.Label(r, 13, T.text2)
            r.sub:SetPoint("TOPLEFT", r, "TOPLEFT", 78, -41)
            -- they wrap, and the row grows to hold them: kept to one line,
            -- a hero tree's line (90 letters) or a long list of talents ran
            -- past the 560 px beside the button and the client cut it "..."
            for _, fs in ipairs({ r.line, r.sub }) do
                fs:SetJustifyH("LEFT")
                if fs.SetJustifyV then fs:SetJustifyV("TOP") end
                if fs.SetWordWrap then fs:SetWordWrap(true) end
            end
            r.rule = T.Fill(r, T.border, 0.6, "ARTWORK")
            r.rule:SetHeight(1)
            r.rule:SetPoint("TOPLEFT", r, "TOPLEFT", 18, 0)
            r.rule:SetPoint("TOPRIGHT", r, "TOPRIGHT", -18, 0)
            content.areaRows[i] = r
        end
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y + 4)
        r:SetSize(w, AREA_H)
        r.tile:Set(look.glyph, T[look.colour], T.look[look.tint])
        r.rule:SetShown(i > 1)
        local b = AreaButton(i)
        b:SetLabel("Open")
        b:ClearAllPoints()
        b:SetPoint("RIGHT", r, "RIGHT", -18, 0)
        b:SetScript("OnClick", function() if SetTab then SetTab(tab) end end)
        b:Show()
        local tw = w - 78 - 18 - 18 - (b:GetWidth() or 60)
        r.line:SetWidth(tw)
        r.sub:SetWidth(tw)
        r.line:SetText(T.hex(T.text, tostring(a.line or "")))
        r.sub:SetText(T.hex(T.text2, look.name) .. T.hex(T.muted,
            (a.sub and a.sub ~= "") and ("  \194\183  " .. tostring(a.sub)) or ""))
        r.hindsightArea = { tab = tab, line = a.line, sub = a.sub }
        -- the sample under the line as it wrapped; the row 78 px, or taller
        local lh = math.max(20, math.ceil(r.line:GetStringHeight() or 20))
        local sh = math.max(16, math.ceil(r.sub:GetStringHeight() or 16))
        r.sub:ClearAllPoints()
        r.sub:SetPoint("TOPLEFT", r, "TOPLEFT", 78, -(16 + lh + 5))
        local rh = math.max(AREA_H, 16 + lh + 5 + sh + 16)
        r:SetHeight(rh)
        r:Show()
        y = y - rh
    end
    SectionPanel(top, y, col)
    return y - T.margin
end

-- "2026-12-14 23:42" -> "Dec 14, 23:42"
local function ShortDate(s)
    local day, at = tostring(s or ""):match("^(%d+%-%d+%-%d+)%s+(%d+:%d+)")
    if not (day and NS.DataDateShort) then return tostring(s or "") end
    return NS.DataDateShort(day) .. ", " .. at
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
                        T.hex(T.muted, ShortDate(pu.date)),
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
            -- a key: the last run in this dungeon (owner, after task 10c)
            local lpLabel = (sel and sel.kind == "dungeon") and "Last run in this dungeon" or "Last pull on this boss"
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
                    t:SetColorTexture(T.green[1], T.green[2], T.green[3], 1)
                else
                    -- wipe: neutral grey (T.wipe), not violet - violet
                    -- is navigation, and a wipe is progress, not error
                    t:SetColorTexture(T.look.barOff[1], T.look.barOff[2], T.look.barOff[3], 1)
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
            pk.left:SetText(T.hex(T.muted, "Taller: a longer pull. Red dots: your deaths"))
            pk.right:SetText(kills > 0 and T.hex(T.green, "Green: a kill") or "")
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

-- ============================================================
-- COACH SUMMARY, FOCUS (release 1, task 7)
-- ============================================================
--
-- Top to bottom: the fix, its proof, how last pull's fix went, up to two
-- smaller items, recent pulls. 90 words at most (SPEC-2.0, rule 8).
--
-- Every line of advice comes from NS.Coach() and the follow-up state it
-- carries (item.follow, item.fixed); this screen chooses nothing. "How
-- last pull's fix went" is drawn only for a followed death fix - the only
-- fixes tracked in release 1 - and is simply absent otherwise. Rung 7 is
-- a calm card of its own, then recent pulls: no filler advice.
--
-- Colours keep the spec's one meaning each: amber (gold) the fix to work
-- on, green fixed or on track (rung 7 only when casts or cooldowns were
-- compared; else a grey "LAST PULL"), coral deaths, white and grey
-- everything else. Flat colour on the card; its art comes in task 10. Text is 12 px
-- or larger. Deep dive keeps the 1.10.4 Overview (UI.draws.OVERVIEW).
--
-- Everything is drawn inside one container frame, hidden by RefreshInner,
-- so nothing here can show on another tab. Each box placed is recorded in
-- UI.coachLayout (harness_summary checks overlap, width and words).

local CS_WORDS = 90
-- over Recent pulls, on the right, when a shown pull has a counted death
local CS_PULL_NOTE = "Red: a death that counted"
local CS_ROWS = 5            -- recent pulls shown, at most
local CS_CAUSE_WORDS = 3     -- a long cause name in a pull row is cut
local CS_PAD = 24
local CS_SIZE = { label = 12, title = T.type.lead, proof = 14, follow = 13, link = 13,
                  item = 14, sub = 12, head = 12, row = 13 }
local CS_TAB = { SURVIVAL = "Stay Alive", EXECUTION = "Quick Wins", BUILD = "Quick Wins" }

local function CSPlain(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function CSWords(s)
    local n = 0
    for _ in CSPlain(s):gmatch("%S+") do n = n + 1 end
    return n
end
-- NS.Clock's rule: the seconds cut, as Deep dive cuts them (one pull read
-- 2:45 here and 2:44 there)
local function CSClock(t)
    t = math.max(0, tonumber(t) or 0)
    if NS.Clock then return NS.Clock(t) end
    t = math.floor(t)
    return string.format("%d:%02d", math.floor(t / 60), t % 60)
end
local function CSCut(s, n)
    local w = {}
    for x in tostring(s or ""):gmatch("%S+") do w[#w + 1] = x end
    if #w <= n then return table.concat(w, " ") end
    local out = {}
    for i = 1, n do out[i] = w[i] end
    return table.concat(out, " ") .. "\226\128\166"
end

local CS = {}    -- the container and its pooled widgets

local function CSLabel(parent, size, oneLine, weight)
    local fs = T.Label(parent, size, T.text, nil, weight)
    if oneLine and fs.SetWordWrap then fs:SetWordWrap(false) end
    fs.__one = oneLine and true or nil     -- summary_check: must fit on one line
    return fs
end

-- a box the reader can click: flat fill, hairline border
local function CSBox(parent, colour)
    local b = CreateFrame("Button", nil, parent)
    b.bg = T.Fill(b, colour, 1)
    b.bg:SetAllPoints()
    b.edges = T.Border(b, T.border, 1)
    b.colour = colour
    b:SetScript("OnEnter", function(s)
        if s.tab then s.bg:SetColorTexture(T.border[1], T.border[2], T.border[3], 1) end
        -- the card's light thins so the hover still shows through (task 10)
        if s.tab and s.light then s.light:SetAlpha(0.55) end
        if s.tip and GameTooltip then
            GameTooltip:SetOwner(s, "ANCHOR_TOP")
            for i, line in ipairs(s.tip) do
                if i == 1 then GameTooltip:SetText(line, 1, 1, 1) else GameTooltip:AddLine(line, nil, nil, nil, true) end
            end
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function(s)
        s.bg:SetColorTexture(s.colour[1], s.colour[2], s.colour[3], 1)
        if s.light then s.light:SetAlpha(1) end
        if GameTooltip then GameTooltip:Hide() end
    end)
    b:SetScript("OnClick", function(s)
        if s.tab and SetTab then SetTab(s.tab) end
    end)
    return b
end

-- THE LOOK (task 10c; LOOK.md, "Coach Summary"; sizes from Main.html and
-- Fixed.html). Coach Summary's own sizes: the kit's (CS_SIZE) stay as the
-- other Focus screens use them until they get the look too.
local CL = {
    cardH = 216, padX = 32, icon = 96, gap = 28, label = 12, title = 36, proof = 17, follow = 15,
    btnH = 46, btn = 15, head = 13, headGap = 10, block = 20,
    itemH = 84, itemPad = 20, itemTile = 42, itemTitle = 17, itemSub = 14, itemGap = 16,
    rowH = 48, rowMax = 58, viewH = 722, panelY = 12, panelX = 20, time = 16, cause = 15, bar = 12, causeCol = 400,
}
UI.COACH_LOOK = CL

-- a clickable rounded box: the tab it opens, a tooltip, and a lighter
-- fill on hover
local function CSHover(b)
    b:SetScript("OnEnter", function(s)
        if s.tab then s.round:Paint(s.hoverFill or T.card, s.lineColour) end
        -- the card's light thins so the hover still shows through (task 10)
        if s.tab and s.light then s.light:SetAlpha(0.55) end
        if s.tip and GameTooltip then
            GameTooltip:SetOwner(s, "ANCHOR_TOP")
            for i, line in ipairs(s.tip) do
                if i == 1 then GameTooltip:SetText(line, 1, 1, 1) else GameTooltip:AddLine(line, nil, nil, nil, true) end
            end
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function(s)
        s.round:Paint(s.fillColour, s.lineColour)
        if s.light then s.light:SetAlpha(1) end
        if GameTooltip then GameTooltip:Hide() end
    end)
    b:SetScript("OnClick", function(s)
        if s.tab and SetTab then SetTab(s.tab) end
    end)
end

-- place a string at (x, top) inside `parent`, `w` wide; returns its height
local function CSPlace(fs, parent, key, x, top, w, ox, oy)
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -top)
    fs:SetWidth(w)
    fs:Show()
    local h = math.ceil(fs:GetStringHeight() or 0)
    UI.coachLayout[#UI.coachLayout + 1] = { key = key, x = (ox or 0) + x, y = (oy or 0) + top, w = w, h = h,
        fs = fs, size = fs.__size, one = fs.__one }
    return h
end

-- a string's height at width w, on the generous side: what the game
-- measures, or 0.55 em a character wrapped at w and 1.3 em a line,
-- whichever is more. The next line must never sit on a wrapped title.
local function CSHeight(fs, w, text)
    fs:SetWidth(w)
    local got = math.ceil(fs:GetStringHeight() or 0)
    local plain = CSPlain(text)
    if plain == "" then return got end
    local size = fs.__size or 12
    -- the game's label font (non-Latin clients, or no Outfit) runs wider
    local em = (T.CanUseOwnFont and T.CanUseOwnFont()) and 0.55 or 0.6
    local glyph, lines, used = size * em, 1, 0
    for word in plain:gmatch("%S+") do
        local _, n = word:gsub("[^\128-\191]", "")
        local ww = n * glyph
        if used == 0 then used = ww
        elseif used + glyph + ww <= w then used = used + glyph + ww
        else lines = lines + 1; used = ww end
    end
    return math.max(got, math.ceil(lines * size * 1.3))
end

-- one line, centred on a height: the string takes the whole slot and the
-- game centres it, so it sits level with the bar or icon beside it
local function CSCentre(fs, parent, key, x, slotTop, slotH, w, ox, oy)
    CSPlace(fs, parent, key, x, slotTop, w, ox, oy)
    if fs.SetJustifyV then fs:SetJustifyV("MIDDLE") end
    fs:SetHeight(slotH)
end

-- THE FIX CARD, one for every Focus screen (LOOK.md): icon, label, title,
-- proof, follow-up bars and line, and a button when there is one.
local function CSFixCard(box)
    -- the fix card: rounded (round14), its border amber, green or plain
    local card = CreateFrame("Button", nil, box)
    card.fillColour, card.lineColour, card.hoverFill = T.card, T.look.fixLine, T.border
    card.round = T.Round(card, "round14", T.card, T.look.fixLine)
    CSHover(card)
    -- painted light over the fix card, behind its text (task 10; SPEC-2.0,
    -- "Changes to the prototype": light on the headline card only, from
    -- an image). If it doesn't load, the card's fill shows. 1 px inside
    -- the border, which the light's own edge would otherwise cover.
    card.light = T.Art(card, "cardLight", "BORDER", -8)
    card.light:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
    card.light:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -1, 1)
    -- what the fix is about: the spell's own icon, or a tile
    card.icon = T.SpellIcon(card, CL.icon)
    card.icon:SetPoint("LEFT", card, "LEFT", CL.padX, 0)
    card.tile = T.Tile(card, CL.icon, "target")
    card.tile:SetPoint("LEFT", card, "LEFT", CL.padX, 0)
    card.tag = T.Tag(card)
    card.label = card.tag.txt
    card.label.__one = true            -- summary_check: must fit on one line
    card.title = CSLabel(card, CL.title, nil, "semibold")
    card.proof = CSLabel(card, CL.proof)
    card.pips = T.Pips(card, 3)
    card.follow = CSLabel(card, CL.follow)
    card.button = T.RoundButton(card, CL.btnH, "amber", nil)
    card.link = card.button.txt
    card.link.__size = CL.btn
    card.link.__one = true
    card.button:SetScript("OnClick", function() if card.tab and SetTab then SetTab(card.tab) end end)
    return card
end

-- Draws it at `top`, CW wide; returns its height. o:
--   label, accent, title, proof, follow (text), streak, link (button text),
--   tone   "fix" amber, "good" green, "plain" grey
--   tex    a spell icon, else glyph, glyphColour, tint: a tile
local function CSDrawFix(card, box, top, CW, o)
    local green, grey = o.tone == "good", o.tone == "plain"
    card:ClearAllPoints()
    card:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -top)
    card.fillColour = T.card
    card.lineColour = green and T.look.fixLineGreen or (grey and T.border or T.look.fixLine)
    card.round:Paint(card.fillColour, card.lineColour)
    -- the amber light is the fix's alone (LOOK.md)
    card.light:SetShown(not green and not grey)
    card.light:SetAlpha(1)
    if o.tex then
        card.icon:Set(o.tex)
        card.tile:Hide()
    else
        card.icon:Set(nil)
        card.tile:Set(o.glyph or "target", o.glyphColour or T.muted, o.tint or T.look.tileGrey)
        card.tile:Show()
    end
    card.iconKind = o.tex and "spell" or o.glyph
    local bw = 0
    if o.link then
        card.button.style = grey and "plain" or "amber"
        bw = card.button:Set(o.link)
        card.button:SetHeight(CL.btnH)
        card.button:ClearAllPoints()
        card.button:SetPoint("RIGHT", card, "RIGHT", -CL.padX, 0)
        card.button:Show()
    else
        card.link:SetText("")
        card.button:Hide()
    end
    local textX = CL.padX + CL.icon + CL.gap
    local textW = CW - textX - CL.padX - (bw > 0 and (bw + CL.gap) or 0)
    local tagW = card.tag:Set(o.label, o.accent,
        green and T.look.tileGreen or (grey and T.look.tileGrey or T.look.tileAmber))
    card.title:SetText(T.hex(T.text, o.title or ""))
    local hasProof = o.proof and o.proof ~= ""
    card.proof:SetText(hasProof and T.hex(T.text2, o.proof) or "")
    local pipsW = T.PIP_W * 3 + T.PIP_GAP * 2
    card.follow:SetText(o.follow or "")
    -- measured first, so the block sits in the middle of the card
    local titleH = CSHeight(card.title, textW, o.title)
    local proofH = hasProof and CSHeight(card.proof, textW, o.proof) or 0
    local followH = o.follow and math.max(20, CSHeight(card.follow, textW - pipsW - 12, o.follow)) or 0
    local blockH = T.TAG_H + 10 + titleH + (hasProof and (10 + proofH) or 0) + (o.follow and (12 + followH) or 0)
    local cardH = math.max(CL.cardH, blockH + 48)
    local ty = math.floor((cardH - blockH) / 2)
    card.tag:ClearAllPoints()
    card.tag:SetPoint("TOPLEFT", card, "TOPLEFT", textX, -ty)
    card.tag:Show()
    CSCentre(card.label, card, "card.label", textX + T.TAG_PAD, ty, T.TAG_H, tagW - T.TAG_PAD * 2, 0, top)
    ty = ty + T.TAG_H + 10
    CSPlace(card.title, card, "card.title", textX, ty, textW, 0, top)
    ty = ty + titleH
    if hasProof then
        CSPlace(card.proof, card, "card.proof", textX, ty + 10, textW, 0, top)
        ty = ty + 10 + proofH
    else
        card.proof:Hide()
    end
    -- one bar filled for each pull in a row past the moment; none after a
    -- pull where it killed you again (its line is coral, CSFollowLine)
    if o.follow then
        ty = ty + 12
        card.pips:Set(o.streak or 0, T.green, T.look.pipEmpty)
        card.pips:ClearAllPoints()
        card.pips:SetPoint("TOPLEFT", card, "TOPLEFT", textX, -(ty + math.floor((followH - T.PIP_H) / 2)))
        card.pips:Show()
        CSCentre(card.follow, card, "card.follow", textX + pipsW + 12, ty, followH, textW - pipsW - 12, 0, top)
    else
        card.pips:Hide()
        card.follow:Hide()
    end
    if o.link then
        CSCentre(card.link, card, "card.link", CW - CL.padX - bw + 20, math.floor((cardH - CL.btnH) / 2), CL.btnH,
            card.button.textW, 0, top)
    end
    card:SetSize(CW, cardH)
    card:EnableMouse(true)
    card:Show()
    UI.coachLayout[#UI.coachLayout + 1] = { key = "card", x = 0, y = top, w = CW, h = cardH, box = true }
    return cardH
end
local function CSStreak(head)
    local f = head and head.follow
    return (f and f.last ~= "hit") and (tonumber(f.streak) or 0) or 0
end

local function CSBuild()
    if CS.box then return end
    local box = CreateFrame("Frame", nil, content)
    CS.box = box
    content.coachSummary = box
    UI.coachParts = CS      -- harness_summary clicks the card and the items
    CS.card = CSFixCard(box)
    CS.itemHead = CSLabel(box, CL.head, true, "semibold")
    CS.items = {}
    for i = 1, 2 do
        local b = CreateFrame("Button", nil, box)
        b.fillColour, b.lineColour, b.hoverFill = T.panel, T.border, T.card
        b.round = T.Round(b, "round10", T.panel, T.border)
        CSHover(b)
        b.tile = T.Tile(b, CL.itemTile, "bolt")
        b.tile:SetPoint("LEFT", b, "LEFT", CL.itemPad, 0)
        b.title = CSLabel(b, CL.itemTitle, nil, "semibold")
        b.sub = CSLabel(b, CL.itemSub, true)
        b.arrow = T.Art(b, "arrowRight", "ARTWORK")
        b.arrow:SetSize(18, 18)
        b.arrow:SetPoint("RIGHT", b, "RIGHT", -CL.itemPad, 0)
        b.arrow:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1)
        b.arrow:SetShown(b.arrow.__loaded)
        CS.items[i] = b
    end
    CS.pullHead = CSLabel(box, CL.head, true, "semibold")
    CS.pullNote = CSLabel(box, CL.head, true)      -- what the red means
    CS.pullNote:SetJustifyH("RIGHT")
    CS.pullPanel = CreateFrame("Frame", nil, box)
    CS.pullPanel.round = T.Round(CS.pullPanel, "round10", T.panel, T.border)
    CS.rows = {}
    for i = 1, CS_ROWS do
        local r = {}
        r.time = CSLabel(CS.pullPanel, CL.time, true, "semibold")
        r.time:SetJustifyH("RIGHT")
        r.bar = T.RoundBar(CS.pullPanel, CL.bar)
        r.cause = CSLabel(CS.pullPanel, CL.cause, true)
        r.best = CSLabel(CS.pullPanel, CL.cause, true)
        r.best:SetJustifyH("RIGHT")
        CS.rows[i] = r
    end
end

-- the selected boss's (or key's) saved pulls, newest first, as rows
local function CSRecent()
    local MM = NS.MM
    if not (MM and NS.SelectedDeathKey) then return {}, false end
    local ok, key, rec, sel = pcall(NS.SelectedDeathKey)
    if not ok or not key then return {}, false end
    local isKey = sel and sel.kind == "dungeon"
    local list
    if isKey then
        local runs = rec or (MM.Hist and MM.Hist().runs and MM.Hist().runs[key])
        list = runs and runs.runs
    else
        list = (rec and rec.pulls) or (MM.Hist and (MM.Hist().encounters[key] or {}).pulls)
    end
    if type(list) ~= "table" or #list == 0 then return {}, isKey end
    local sizeKey = (rec and rec.difficultyID) and (tostring(key) .. "-" .. rec.difficultyID) or key
    -- the true best: a kill beats a wipe, then the fastest kill or the
    -- longest wipe; for keys, the highest timed key, then the fastest.
    -- The first pull to reach it, so only one is ever marked.
    local function score(p)
        if isKey then
            if p.status ~= "timed" then return nil end
            return (tonumber(p.level) or 0) * 1e6 - (tonumber(p.timeSec) or 0)
        end
        local d = tonumber(p.duration) or 0
        if p.success then return 1e6 - d end
        return d
    end
    -- one pull is not a best of anything: marked from two pulls on
    local bestI, bestS
    for i, p in ipairs(#list >= 2 and list or {}) do
        local s = type(p) == "table" and score(p)
        if s and (not bestS or s > bestS) then bestI, bestS = i, s end
    end
    local rows = {}
    for i = #list, 1, -1 do
        if #rows >= CS_ROWS then break end
        local p = list[i]
        if type(p) == "table" then
            local counted = {}
            local okC, cl
            if isKey then okC, cl = pcall(MM.RunDeathsThatMattered, p)
            else okC, cl = pcall(MM.PullDeathsThatMattered, p, sizeKey) end
            for _, d in ipairs(okC and cl or {}) do counted[d] = true end
            local first, firstCounted
            for _, d in ipairs(p.deaths or {}) do
                first = first or d
                if counted[d] then firstCounted = d; break end
            end
            local d = firstCounted or first
            local what
            if d then
                local nm = MM.CauseName and MM.CauseName(d)
                what = T.hex(firstCounted and T.coral or T.text2, nm and CSCut(nm, CS_CAUSE_WORDS) or ("died at " .. CSClock(d.t)))
            elseif isKey then
                what = T.hex(T.text2, p.status == "timed" and "timed" or "no deaths")
            else
                what = T.Outcome(p.success)
            end
            local t = CSClock(isKey and p.timeSec or p.duration)
            if isKey then t = "+" .. tostring(tonumber(p.level) or 0) .. " " .. t end
            -- the bar (task 10c): its length, coral for a death that
            -- counted, green for a kill (or a timed key)
            rows[#rows + 1] = { time = t, what = what, best = (i == bestI),
                dur = tonumber(isKey and p.timeSec or p.duration) or 0, counted = firstCounted ~= nil,
                kill = (isKey and p.status == "timed") or (not isKey and p.success and true) or false }
        end
    end
    return rows, isKey, list
end

-- the icon of what killed you: the newest saved death to this cause that
-- carries one. A melee hit has none of its own (LOOK.md: a skull tile).
local function CSDeathIcon(list, cause, isKey)
    local MM = NS.MM
    if not (MM and MM.CauseName and type(list) == "table" and cause) then return nil end
    for i = #list, math.max(1, #list - 20), -1 do
        local p = list[i]
        for _, d in ipairs(type(p) == "table" and p.deaths or {}) do
            if MM.CauseName(d) == cause then
                if MM.MeleeAttacker and MM.MeleeAttacker(d) then return nil, true end
                local ic = d.icon or (d.causeID and NS.SpellTexture and NS.SpellTexture(d.causeID))
                if ic then return ic end
            end
        end
    end
    return nil
end

-- What the card shows on its left (LOOK.md, "Icon"): a spell icon, or a
-- tile with its glyph, glyph colour and tile colour.
local function CSIconFor(head, list, isKey)
    local onTrack = (head.rung == 7 and head.compared) or head.onTrack
    if head.fixed or onTrack then return nil, "check", T.green, T.look.tileGreen end
    if head.rung == 7 then return nil, "target", T.muted, T.look.tileGrey end
    if head.tab == "BUILD" then return nil, "bolt", T.blue, T.look.tileBlue end
    if head.spellID then
        local tex = NS.SpellTexture and NS.SpellTexture(head.spellID)
        if tex then return tex end
        return nil, "bolt", T.gold, T.look.tileAmber
    end
    if head.tab == "SURVIVAL" then
        local tex = CSDeathIcon(list, head.cause, isKey)
        if tex then return tex end
        return nil, "skull", T.coral, T.look.tileCoral
    end
    return nil, "target", T.gold, T.look.tileAmber
end

-- "How last pull's fix went": a followed death fix only (item.follow)
-- a casting fix's pull that counts neither way, and why (task 11)
local CS_CAST_NEITHER = {
    short = "Last pull was too short to compare, so it doesn't count",
    spec  = "Last pull was on another spec, so it doesn't count",
    hero  = "Last pull was on another hero tree, so it doesn't count",
    diff  = "Last pull was on another difficulty, so it doesn't count",
    data  = "Last pull couldn't be compared, so it doesn't count",
    none  = "Last pull couldn't be compared, so it doesn't count",
}
UI.CAST_NEITHER = CS_CAST_NEITHER
local function CSFollowLine(it)
    -- task 11: a casting fix (rungs 3 and 4), followed like a death fix
    local cf = it and not it.fixed and it.follow
    if cf and cf.kind == "cast" and cf.timing then
        -- task 12: a cooldown's timing
        if cf.last == "good" then
            return T.hex(T.green, string.format("Last pull: you pressed it when top players do (%d of %d)",
                cf.streak or 0, cf.of or 3))
        elseif cf.last == "bad" then
            return T.hex(T.text, "Last pull: you pressed it late, or not at all")
        elseif cf.last and CS_CAST_NEITHER[cf.last] then
            return T.hex(T.text2, CS_CAST_NEITHER[cf.last])
        end
        return nil
    end
    if cf and cf.kind == "cast" then
        local verb = cf.uses and "used" or "cast"
        if cf.last == "good" then
            return T.hex(T.green, string.format("Last pull: you %s it %s (%d of %d)", verb,
                NS.Plural(cf.lastN or 0, "time"), cf.streak or 0, cf.of or 3))
        elseif cf.last == "bad" then
            return T.hex(T.text, string.format("Last pull: you %s it %s; top players %d or more", verb,
                NS.Plural(cf.lastN or 0, "time"), cf.lastLo or 0))
        elseif cf.last and CS_CAST_NEITHER[cf.last] then
            return T.hex(T.text2, CS_CAST_NEITHER[cf.last])
        end
        return nil
    end
    -- a death fix carries its cause
    local f = it and it.cause and not it.fixed and it.follow
    if not (f and f.last) then return nil end
    if f.last == "hit" then
        return T.hex(T.coral, f.lastAt and ("Last pull: it killed you again at " .. CSClock(f.lastAt))
            or "Last pull: it killed you again")
    elseif f.last == "past" then
        return T.hex(T.green, string.format("Last pull: you got past %s (%d of %d)",
            CSClock(f.moment), f.streak or 0, f.of or 3))
    elseif f.last == "short" and f.moment then
        return T.hex(T.text2, "Last pull: you didn't reach " .. CSClock(f.moment) .. ", so it doesn't count")
    end
    return nil
end

-- link: the card's button, when it has one. The tooltip says the
-- button's own words (owner's screenshots: Deep dive's button read "Open
-- Talents" and its tooltip "Click to open Quick Wins")
local function CSTip(it, link)
    local tip = {}
    if it.check and it.check ~= "" then tip[#tip + 1] = "Checked by: " .. it.check end
    if it.basis and it.basis ~= "" then tip[#tip + 1] = "Compared with: " .. it.basis end
    if link and link ~= "" then
        tip[#tip + 1] = "Click to " .. (link:gsub("^Open ", "open "))
    elseif CS_TAB[it.tab] then
        tip[#tip + 1] = "Click to open " .. CS_TAB[it.tab]
    end
    return tip
end

-- FIRST RUN (release 1, task 10; SPEC-2.0, "The screens"): before the
-- first pull, one sentence and a "See an example" button, which opens the
-- demo for the player's own role. Every role's raid example leads with a
-- real fix (Demo.lua, RaidDeathAt).
local FR_TITLE = "Pull a boss or run a key"
local FR_TEXT = "After each boss pull or key, Hindsight shows one thing to work on, "
    .. "and after the next one, whether you did it."
local FR_BUTTON = "See an example"
UI.FIRST_RUN_TEXT, UI.FIRST_RUN_BUTTON, UI.FIRST_RUN_TITLE = FR_TEXT, FR_BUTTON, FR_TITLE
local FR = {}

local function FRBuild()
    if FR.box then return end
    local box = CreateFrame("Frame", nil, content)
    FR.box = box
    content.firstRun = box
    UI.firstRunParts = FR
    -- the first-run picture (task 10), 2:1, straight on the window's own
    -- background, not on a card, so its dark edges melt into it. If it
    -- doesn't load, the space stays the window's colour and the sentence
    -- and the button below still work.
    FR.picture = T.Art(box, "firstRun", "ARTWORK")
    FR.title = CSLabel(box, 38, nil, "semibold")
    FR.text = CSLabel(box, 18)
    if FR.text.SetSpacing then FR.text:SetSpacing(6) end
    local b = T.RoundButton(box, CL.btnH, "amber", nil)
    b.txt.__size, b.txt.__one = CL.btn, true
    -- the player's own role, on a raid boss
    b:SetScript("OnClick", function() if NS.DemoToggle then NS.DemoToggle("") end end)
    FR.button = b
end

local function DrawFirstRun(y)
    FRBuild()
    UI.coachLayout = {}
    local box, CW = FR.box, CONTENT_W
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
    box:SetWidth(CW)
    box:Show()
    -- 2:1 across the window; its left and top are dark, so the words sit there
    local pw = CW
    FR.picture:ClearAllPoints()
    FR.picture:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
    FR.picture:SetSize(pw, pw / 2)
    FR.picture:Show()
    -- under: the words sit on it, on its left half only (where it is dark)
    UI.coachLayout[#UI.coachLayout + 1] = { key = "picture", x = 0, y = 0, w = pw, h = pw / 2, box = true, under = true }
    local tw, top = 470, 64
    local titleW = math.min(600, math.floor(pw / 2) - 32 - 16)
    FR.title:SetText(T.hex(T.text, FR_TITLE))
    CSPlace(FR.title, box, "first.title", 32, top, titleW)
    top = top + CSHeight(FR.title, titleW, FR_TITLE) + 16
    FR.text:SetText(T.hex(T.text2, FR_TEXT))
    CSPlace(FR.text, box, "first.text", 32, top, tw)
    top = top + math.ceil(CSHeight(FR.text, tw, FR_TEXT) * 1.25) + 28
    local b = FR.button
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", box, "TOPLEFT", 32, -top)
    local bw = b:Set(FR_BUTTON)
    CSCentre(b.txt, b, "button.label", 20, 0, CL.btnH, b.textW, 32, top)
    b:EnableMouse(true)
    b:Show()
    UI.coachLayout[#UI.coachLayout + 1] = { key = "button", x = 32, y = top, w = bw, h = CL.btnH, box = true }
    UI.coachWords = CSWords(FR_TITLE) + CSWords(FR_TEXT) + CSWords(FR_BUTTON)
    local total = math.max(top + CL.btnH, pw / 2)
    box:SetHeight(total)
    return y - total
end

-- The fix's label colour: green for fixed or on track, muted for a last-
-- pull report, gold for a fix to make. One rule for this card and for the
-- chat line after a pull (NS.CoachChatLine).
function UI.CoachAccent(head)
    head = head or {}
    local onTrack = (head.rung == 7 and head.compared) or head.onTrack
    return (head.fixed or onTrack) and T.green or (head.rung == 7 and T.muted or T.gold)
end

-- "FOR NEXT PULL", "FIXED", "ON TRACK" or "LAST PULL": one rule for both views
local function CSLabelFor(head, isKey)
    local unit = isKey and "KEY" or "PULL"
    return head.fixed and "FIXED" or (head.onTrack and "ON TRACK")
        or (head.rung == 7 and (head.compared and "ON TRACK" or ("LAST " .. unit)) or ("FOR NEXT " .. unit))
end

local function DrawCoachSummary(y)
    if NS.IsFirstRun and NS.IsFirstRun() then
        if CS.box then CS.box:Hide() end
        return DrawFirstRun(y)
    end
    if FR.box then FR.box:Hide() end
    CSBuild()
    UI.coachLayout = {}
    local box, card = CS.box, CS.card
    local CW = CONTENT_W
    local okC, list = pcall(NS.Coach)
    if not okC or type(list) ~= "table" or not list[1] then list = {} end
    local head = list[1] or { rung = 7, title = "Keep going. Nothing stands out.", tab = "OVERVIEW" }
    local small = { list[2], list[3] }
    local rows, isKey, pulls = CSRecent()

    -- what each part says, before any of it is placed: the word limit
    -- drops the oldest recent pulls first, never advice
    -- rung 7 is "on track" only when casts or cooldowns were compared
    -- (item.compared, from the coach); otherwise it reports the last pull
    local onTrack = (head.rung == 7 and head.compared) or head.onTrack
    local accent = UI.CoachAccent(head)
    local green = head.fixed or onTrack
    local grey = head.rung == 7 and not onTrack
    -- a key is a key, never a pull (owner, after task 7)
    local labelText = CSLabelFor(head, isKey)
    -- LOOK.md: fixed and on track have no button
    local linkText = (not green) and CS_TAB[head.tab] and ("Open " .. CS_TAB[head.tab]) or nil
    local followText = CSFollowLine(head)
    local function total()
        local n = CSWords(labelText) + CSWords(head.title) + CSWords(head.proof)
            + CSWords(followText) + CSWords(linkText)
        if small[1] then n = n + CSWords("AFTER THAT") end
        for _, it in ipairs(small) do n = n + CSWords(it.title) + CSWords(CS_TAB[it.tab]) end
        if #rows > 0 then n = n + CSWords("RECENT PULLS") end
        local counted = false
        for _, r in ipairs(rows) do
            n = n + CSWords(r.time) + CSWords(r.what) + (r.best and 1 or 0)
            counted = counted or r.counted
        end
        -- the note over the rows, when a shown pull has a counted death
        if counted then n = n + CSWords(CS_PULL_NOTE) end
        return n
    end
    while #rows > 1 and total() >= CS_WORDS do table.remove(rows) end
    UI.coachWords = total()

    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
    box:SetWidth(CW)
    box:Show()

    -- THE FIX CARD
    local top = 0
    local tex, glyph, gc, tint = CSIconFor(head, pulls, isKey)
    top = top + CSDrawFix(card, box, top, CW, { label = labelText, accent = accent,
        tone = green and "good" or (grey and "plain" or "fix"), title = head.title, proof = head.proof,
        follow = followText, streak = CSStreak(head), link = linkText,
        tex = tex, glyph = glyph, glyphColour = gc, tint = tint }) + CL.block
    card.tab = CS_TAB[head.tab] and head.tab or nil
    card.tip = CSTip(head, linkText)
    local h = CSHeight
    local function Centre(fs, slotTop, slotH, parent, key, x, w)
        CSCentre(fs, parent, key, x, slotTop, slotH, w, 0, top)
    end

    -- AFTER THAT: one or two cards, each a tile, a title, its tab and an
    -- arrow; only those there are
    local ITEM_TILE = {
        SURVIVAL = { "shield", T.coral, T.look.tileCoral },
        EXECUTION = { "bolt", T.blue, T.look.tileBlue },
        BUILD = { "bolt", T.blue, T.look.tileBlue },
    }
    if small[1] then
        CS.itemHead:SetText(T.hex(T.muted, "AFTER THAT"))
        top = top + CSPlace(CS.itemHead, box, "items.head", 0, top, CW) + CL.headGap
        -- two share the row; one takes all of it
        local iw = small[2] and math.floor((CW - CL.itemGap) / 2) or CW
        local tx = CL.itemPad + CL.itemTile + 16
        local tw = iw - tx - 16 - 18 - CL.itemPad
        local rowH = CL.itemH
        local hs = {}
        for i = 1, 2 do
            local b, it = CS.items[i], small[i]
            if it then
                b.title:SetText(T.hex(T.text, it.title or ""))
                b.sub:SetText(T.hex(T.muted, CS_TAB[it.tab] or ""))
                hs[i] = { h(b.title, tw, it.title), h(b.sub, tw, CS_TAB[it.tab]) }
                rowH = math.max(rowH, hs[i][1] + 3 + hs[i][2] + 24)
            end
        end
        for i = 1, 2 do
            local b, it = CS.items[i], small[i]
            if it then
                local bx = (i - 1) * (iw + CL.itemGap)
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", box, "TOPLEFT", bx, -top)
                b:SetSize(iw, rowH)
                local look = ITEM_TILE[it.tab] or ITEM_TILE.EXECUTION
                b.tile:Set(look[1], look[2], look[3])
                b.round:Paint(b.fillColour, b.lineColour)
                local iy = math.floor((rowH - (hs[i][1] + 3 + hs[i][2])) / 2) + 2
                CSPlace(b.title, b, "item" .. i .. ".title", tx, iy, tw, bx, top)
                iy = iy + hs[i][1] + 3
                CSPlace(b.sub, b, "item" .. i .. ".sub", tx, iy, tw, bx, top)
                b.tab = CS_TAB[it.tab] and it.tab or nil
                b.tip = CSTip(it)
                b:EnableMouse(true)
                b:Show()
                UI.coachLayout[#UI.coachLayout + 1] = { key = "item" .. i, x = bx, y = top, w = iw, h = rowH, box = true }
            else
                b:Hide()
            end
        end
        top = top + rowH + CL.block
    else
        CS.itemHead:Hide()
        for i = 1, 2 do CS.items[i]:Hide() end
    end

    -- RECENT PULLS: one bar each, against the longest shown; coral where
    -- the death counted, green for a kill; what killed you to its right,
    -- and only the true best marked
    if #rows > 0 then
        CS.pullHead:SetText(T.hex(T.muted, isKey and "RECENT KEYS" or "RECENT PULLS"))
        top = top + CSPlace(CS.pullHead, box, "pulls.head", 0, top, CW - 280) + CL.headGap
        -- the window never scrolls for the oldest pull
        while #rows > 3 and (CL.viewH - math.abs(y or 0) - top - CL.panelY * 2 - 4) / #rows < 32 do table.remove(rows) end
        UI.coachWords = total()          -- what is left on screen
        local counted = false
        for _, d in ipairs(rows) do counted = counted or d.counted end
        if counted then
            CS.pullNote:SetText(T.hex(T.muted, CS_PULL_NOTE))
            CSPlace(CS.pullNote, box, "note.pulls", CW - 260, top - CL.headGap - math.ceil(CS.pullHead:GetStringHeight() or 13), 260)
        else
            CS.pullNote:Hide()
        end
        -- the rows share what is left of the window, 32 to 58 px each
        local rowH = math.floor((CL.viewH - math.abs(y or 0) - top - CL.panelY * 2 - 4) / #rows)
        rowH = math.max(32, math.min(CL.rowMax, rowH))
        local panel = CS.pullPanel
        panel:ClearAllPoints()
        panel:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -top)
        local timeW = isKey and 96 or 52
        local barX = CL.panelX + timeW + 18
        local barW = CW - CL.panelX * 2 - timeW - 18 - CL.causeCol
        local causeX = barX + barW + 18
        local bestW = 48
        local longest = 0
        for _, d in ipairs(rows) do longest = math.max(longest, d.dur or 0) end
        for i = 1, CS_ROWS do
            local r, d = CS.rows[i], rows[i]
            if d then
                local ry = CL.panelY + (i - 1) * rowH
                r.time:SetText(T.hex(T.text, d.time))
                Centre(r.time, ry, rowH, panel, "row" .. i .. ".time", CL.panelX, timeW)
                local colour = d.counted and T.coral or (d.kill and T.green or T.look.barOff)
                r.bar:Set(longest > 0 and (d.dur / longest) or 0, colour, barW)
                r.bar:ClearAllPoints()
                r.bar:SetPoint("TOPLEFT", panel, "TOPLEFT", barX, -(ry + math.floor((rowH - CL.bar) / 2)))
                r.bar:Show()
                r.cause:SetText(d.what)
                Centre(r.cause, ry, rowH, panel, "row" .. i .. ".what", causeX, CW - CL.panelX - causeX - bestW)
                if d.best then
                    r.best:SetText(T.hex(T.text, "best"))
                    Centre(r.best, ry, rowH, panel, "row" .. i .. ".best", CW - CL.panelX - bestW + 4, bestW - 4)
                else
                    r.best:SetText(""); r.best:Hide()
                end
            else
                r.time:SetText(""); r.time:Hide()
                r.cause:SetText(""); r.cause:Hide()
                r.best:SetText(""); r.best:Hide()
                r.bar:Hide()
            end
        end
        local ph = CL.panelY * 2 + #rows * rowH
        panel:SetSize(CW, ph)
        panel:Show()
        UI.coachLayout[#UI.coachLayout + 1] = { key = "pulls", x = 0, y = top, w = CW, h = ph, box = true }
        top = top + ph
    else
        CS.pullHead:Hide()
        CS.pullNote:Hide()
        CS.pullPanel:Hide()
    end

    box:SetHeight(math.max(1, top))
    return y - top
end

UI.focusDraws.OVERVIEW = DrawCoachSummary

-- Coach Summary's parts, for the other Focus screens (Stay Alive, task 8),
-- so every Focus screen is drawn, measured and checked the same way
UI.coachKit = { Label = CSLabel, Box = CSBox, Place = CSPlace, Words = CSWords, Cut = CSCut,
    Clock = CSClock, FollowLine = CSFollowLine, Height = CSHeight, Centre = CSCentre, FixCard = CSFixCard,
    DrawFix = CSDrawFix, LabelFor = CSLabelFor, Tip = CSTip, Streak = CSStreak, IconFor = CSIconFor, Recent = CSRecent, CL = CL, SIZE = CS_SIZE, PAD = CS_PAD, TAB = CS_TAB }
