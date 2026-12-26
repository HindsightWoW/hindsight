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
            -- before the night's first pull, the talents by name, as Coach
            -- Summary says them (owner, Dec 23)
            local proof = head.proof
            if head.nightsFirst and NS.CoachTalentWhy then
                local w = NS.CoachTalentWhy(head)
                if w then proof = NS.CoachRichText(w) end
            end
            local h = K.DrawFix(card, content, -y, CONTENT_W, { label = K.LabelFor(head, isKey), accent = UI.CoachAccent(head), spellID = head.spellID,
                tone = green and "good" or (head.rung == 7 and "plain" or "fix"), title = head.title, proof = proof,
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

-- keyDeep: a key's Coach Summary in Deep dive (the Deep dive cleanup): the
-- brief's removals apply, so no fix card (FOR NEXT PULL), no BY AREA and
-- no DEATHS: WHAT CHANGED. The run's own panels stay.
local function DrawOverview(y, keyDeep)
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
    if not keyDeep then y = DrawLead(y) end
    local cardTop = y
    if not keyDeep then y = DrawAreas(y) end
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
        -- (owner, Dec 25) TONIGHT only while the session goes on (Core's
        -- one rule); an earlier one names its day, "SESSION · MONDAY"
        local tnToday, tnHead = true, "TONIGHT"
        if pace and pace.name and not pace.name.now then
            tnToday = false
            tnHead = "SESSION  \194\183  " .. tostring(pace.name.head):upper()
        elseif pace and not pace.name and pace.today == false and pace.dateLabel then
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
            encHist = NS.RecentRec and NS.RecentRec(encHist) or encHist   -- tonight, or the last 20 (owner, Dec 22)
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
                    T.TipOwner(sb, "ANCHOR_TOP")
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
        if not keyDeep and okC and type(chg) == "table" and chg.rows and #chg.rows > 0 then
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
                    -- in words (owner, Dec 22): "0 before, 1 now", not "0 » 1"
                    T.hex(T.text2, string.format("%d before, %d now",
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
        h3 = NS.RecentRec and NS.RecentRec(h3) or h3        -- tonight, or the last 20 (owner, Dec 22)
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

-- ============================================================
-- COACH SUMMARY, DEEP DIVE (the Deep dive cleanup, Dec 26; DDSummary.html)
-- ============================================================
-- Two questions, each with its answer under it:
--   1 "Are you getting further each pull?"  how long you lived (Coach's
--     TonightBars, the bars Focus shows), your last 10 pulls against the
--     10 before (NS.CoachLivedAverages), one bar a pull with its death's
--     dot (coral: counted, grey: after the pull was lost; NS.MM.DeathCounted)
--     and the session's pace (NS.MM.SessionPace)
--   2 "Every pull, newest first"  one list for the pulls, replacing Recent
--     pulls and Stay Alive's Pull by pull: the last 6, then all of them
-- A key keeps its page (DrawOverview): the brief covers boss pulls.
-- Removed from this page: FOR NEXT PULL, By area, Deaths: what changed,
-- the pull timeline, Recent pulls and the Session block (its figures are
-- section 1's last line).
local CSD_ROWS = 6
local CSD_BAR_H = 90
local function CSDClock(t)
    t = math.max(0, tonumber(t) or 0)
    if NS.Clock then return NS.Clock(t) end
    t = math.floor(t)
    return string.format("%d:%02d", math.floor(t / 60), t % 60)
end
local function DrawCoachDeep(y)
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    if sel and sel.kind == "dungeon" then return DrawOverview(y, true) end
    -- a fresh character: the first-run guide (ruling 001), not an empty page
    if NS.IsFirstRun and NS.IsFirstRun() then return DrawOverview(y) end
    local DD = UI.DD
    DD.Begin("OVERVIEW")
    local L = DD.L
    local INSET = UI.INSET
    local p = NS.SelectedPull and NS.SelectedPull() or nil
    local okT, tn = pcall(NS.CoachTonightBars or function() end, p)
    tn = okT and tn or nil
    local s, rec
    if UI.MMSummary then
        local ok, s0, _, r0 = pcall(UI.MMSummary)
        if ok then s, rec = s0, r0 end
    end
    local pulls = (type(rec) == "table" and type(rec.pulls) == "table") and rec.pulls or {}
    local function counted(d)
        if not d then return nil end
        if NS.MM and NS.MM.DeathCounted then return NS.MM.DeathCounted(s, d) ~= false end
        return true
    end
    local U = "pull"

    -- 1. ARE YOU GETTING FURTHER EACH PULL?
    local top = y
    local bars = tn and tn.bars or {}
    local avg = NS.CoachLivedAverages and NS.CoachLivedAverages(bars) or nil
    local chip, tone
    if avg and avg.shorter then chip, tone = "Shorter lately", "amber"
    elseif avg and avg.longer then chip, tone = "Longer lately", "green" end
    y = DD.Section(y, 1, UI.DD_Q.further, { chip = chip, tone = tone, help = {
        "Are you getting further each pull?",
        "Each bar is one pull on this boss: how long you lived, to your first death, else to the pull's end. Green is your longest.",
        "A coral dot is a death that counted: it came before the pull was lost. A grey dot is a death after the pull was lost.",
        "Shorter lately or Longer lately: your last 10 pulls' average against the 10 before, when they're 5 s or more apart." } })
    if #bars == 0 and #pulls == 0 then
        y = DD.Answer(y, "Nothing recorded on this boss yet.")
        y = DD.Line(y, "To see a finished example first, type /hind demo.", T.muted)
        return DD.Close(top, y)
    end
    if #bars == 0 then
        -- pulls in the death record, but no cast log to say how long you lived
        y = DD.Answer(y, "How long you lived isn't saved for these pulls.")
    else
        local best = tn.best and bars[tn.best]
        local parts = {}
        if best and best.kill then
            parts[1] = string.format("Your fastest kill took %s, on pull %d.", CSDClock(best.dur), tn.best)
        elseif best then
            parts[1] = string.format("You lived up to %s, on pull %d.", CSDClock(best.dur), tn.best)
        else
            parts[1] = string.format("You lived %s on your one pull.", CSDClock(bars[#bars].dur))
        end
        if avg and avg.before then
            parts[2] = string.format("Your last %d pulls: %s on average, %s in the %d before.", avg.n,
                CSDClock(avg.now), CSDClock(avg.before), avg.n)
        elseif avg then
            parts[2] = string.format("Your last %d pulls: %s on average.", avg.n, CSDClock(avg.now))
        end
        y = DD.Answer(y, table.concat(parts, " "))
        -- the bars: one a pull, its height how long you lived
        do
            local x0, w = INSET, CONTENT_W - 2 * INSET
            local n = #bars
            local gap = 4
            local bw = math.max(4, math.min(28, math.floor((w - gap * (n - 1)) / n)))
            local longest = 1
            for _, b in ipairs(bars) do longest = math.max(longest, tonumber(b.len) or 0, tonumber(b.dur) or 0) end
            -- each bar's pull in the death record: the one that ended when it did
            local log
            if p and p.encounterID and p.difficultyID and HindsightCharDB and HindsightCharDB.castLog then
                local night = HindsightCharDB.castLog[tostring(p.encounterID) .. "-" .. tostring(p.difficultyID)]
                log = NS.CoachTonight and night and NS.CoachTonight(night, function(q) return q.ts end) or nil
            end
            local base = y - CSD_BAR_H
            for i, b in ipairs(bars) do
                local h = math.max(2, math.floor(CSD_BAR_H * (tonumber(b.dur) or 0) / longest + 0.5))
                local bar = DD.Take("csbar", function() return T.Fill(content, T.look.barEmpty, 1, "ARTWORK") end)
                local c = (i == tn.best) and T.green or T.look.barEmpty
                bar:SetColorTexture(c[1], c[2], c[3], 1)
                bar.hindsightGreen = (i == tn.best) and "longest" or nil   -- the drawing's "Green: your longest"
                bar:SetSize(bw, h)
                local bx = x0 + (i - 1) * (bw + gap)
                bar:SetPoint("TOPLEFT", content, "TOPLEFT", bx, base + h)
                local lab = DD.Label(12)
                lab:SetPoint("TOPLEFT", content, "TOPLEFT", bx - 4, base - 4)
                lab:SetWidth(bw + 8)
                lab:SetJustifyH("CENTER")
                lab:SetText(T.hex(T.muted, tostring(i)))
                local d
                local s1 = log and log[i]
                if s1 and tonumber(s1.ts) then
                    for _, q in ipairs(pulls) do
                        local endTs = (tonumber(q.ts) or 0) + (tonumber(q.duration) or 0)
                        if math.abs(endTs - tonumber(s1.ts)) <= 30 then d = q.deaths and q.deaths[1] end
                    end
                end
                if d then
                    local dot = DD.Take("csdot", function() return T.Fill(content, T.coral, 1, "OVERLAY") end)
                    local dc = counted(d) and T.coral or T.muted
                    dot:SetColorTexture(dc[1], dc[2], dc[3], 1)
                    dot:SetSize(8, 8)
                    dot:SetPoint("TOPLEFT", content, "TOPLEFT", bx + math.floor((bw - 8) / 2), base + h + 12)
                end
            end
            y = base - 22
        end
        -- the key, on one line. Its dots are 8 px textures, as the chart's
        -- own (owner's review of cd1916b: the "\226\151\143" it wrote drew as an
        -- empty box in the game's font)
        do
            local KS, lx = DD.L.line, INSET
            local function part(text, dot)
                if dot then
                    local t = DD.Take("cskeydot", function() return T.Fill(content, T.coral, 1, "OVERLAY") end)
                    t:SetColorTexture(dot[1], dot[2], dot[3], 1)
                    t:SetSize(8, 8)
                    t:SetPoint("TOPLEFT", content, "TOPLEFT", lx, y - 4)
                    t.hindsightKeyDot = true
                    lx = lx + 8 + 6
                end
                local fs = DD.Label(KS)
                if fs.SetWordWrap then fs:SetWordWrap(false) end
                fs:SetText(text)
                local w = math.max(T.TextWidth(fs, text, KS), T.SafeWidth(text, KS)) + 2
                fs:SetWidth(w)
                fs:SetPoint("TOPLEFT", content, "TOPLEFT", lx, y)
                fs.hindsightGreen = nil
                lx = lx + w + 16
                return fs
            end
            part(T.hex(T.text2, "Bar: how long you lived"))
            local key = part(T.hex(T.green, "Green: your longest"))
            key.hindsightGreen = "longest"
            part(T.hex(T.coral, "a death that counted"), T.coral)
            part(T.hex(T.muted, "after the pull was lost"), T.muted)
            local cur = UI.ddDrawn and UI.ddDrawn.sections[#UI.ddDrawn.sections]
            if cur then
                cur.lines = cur.lines or {}
                cur.lines[#cur.lines + 1] = "Bar: how long you lived  \194\183  Green: your longest  \194\183  "
                    .. "a death that counted  \194\183  after the pull was lost"
            end
            y = y - 22
        end
    end
    do
        local pace = NS.MM and NS.MM.SessionPace and NS.MM.SessionPace() or nil
        if pace and pace.pulls then
            local bits = { NS.Plural(pace.pulls, U) }
            if pace.combatPct then bits[#bits + 1] = string.format("%.0f%% in combat", pace.combatPct) end
            if pace.avgDown then bits[#bits + 1] = CSDClock(pace.avgDown) .. " between pulls" end
            y = DD.Line(y, table.concat(bits, "  \194\183  "), T.text2)
        end
    end
    y = DD.Close(top, y)

    -- 2. EVERY PULL, NEWEST FIRST
    if #pulls == 0 then return y end
    top = y
    local nCounted = 0
    for _, q in ipairs(pulls) do
        if q.deaths and q.deaths[1] and counted(q.deaths[1]) then nCounted = nCounted + 1 end
    end
    y = DD.Section(y, 2, UI.DD_Q.pulls, { help = {
        "Every pull, newest first",
        "Each pull's length, when you died and what killed you: the first of your deaths in it.",
        "Counted: the death came before the pull was lost, so it's yours to fix. After the pull was lost: the pull was already lost when you died." } })
    y = DD.Answer(y, string.format("Your death counted on %d of %s.", nCounted, NS.Plural(#pulls, U)))
    local W = CONTENT_W - 2 * INSET
    local COLS = { 0, 0.14, 0.27, 0.40, 0.78 }
    local function cell(text, k, yy, colour)
        local fs = DD.Label(13)
        fs:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + math.floor(W * COLS[k]), yy)
        fs:SetWidth(math.floor(W * ((COLS[k + 1] or 1) - COLS[k])) - 8)
        if fs.SetWordWrap then fs:SetWordWrap(false) end
        fs:SetText(T.hex(colour or T.text, text))
        return fs
    end
    cell("PULL", 1, y, T.muted); cell("LENGTH", 2, y, T.muted); cell("YOU DIED", 3, y, T.muted); cell("CAUSE", 4, y, T.muted)
    y = y - 22
    local showAll = T.FoldOpen("deep.pulls", false)
    local shown = 0
    local list = {}
    for i = #pulls, 1, -1 do
        if not showAll and shown >= CSD_ROWS then break end
        shown = shown + 1
        local q = pulls[i]
        local d = q.deaths and q.deaths[1]
        local lost = d and not counted(d)
        cell("Pull " .. i, 1, y, T.text2)
        cell(q.duration and CSDClock(q.duration) or "\194\183", 2, y, T.text2)
        -- a pull with no death of yours reads "no deaths", never "clean" (14.9)
        cell(d and tonumber(d.t) and CSDClock(d.t) or (d and "\226\128\148" or "no deaths"), 3, y,
            d and (lost and T.muted or T.coral) or T.text2)
        cell(d and tostring(d.spellName or d.cause or "") or "", 4, y, lost and T.muted or T.text)
        local tag
        if d and lost then
            cell("after the pull was lost", 5, y, T.muted)
            tag = "after the pull was lost"
        elseif d then
            local c = DD.Take("cspullchip", function() local t = T.Tag(content); t.txt.__one = true; return t end)
            c:Set("Counted", T.coral, T.look.tileAmber)
            c:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + math.floor(W * COLS[5]), y + 3)
            tag = "Counted"
        end
        list[#list + 1] = { pull = i, tag = tag, len = q.duration and CSDClock(q.duration) or nil,
            died = d and tonumber(d.t) and CSDClock(d.t) or nil, cause = d and tostring(d.spellName or d.cause or "") or nil }
        y = y - 26
    end
    if UI.ddDrawn then UI.ddDrawn.pulls = list end
    if #pulls > CSD_ROWS then
        local label = showAll and string.format("Show the last %d", CSD_ROWS)
            or string.format("Show all %s", NS.Plural(#pulls, U))
        DD.Button(label, INSET, y, function()
            T.SetFold("deep.pulls", not T.FoldOpen("deep.pulls", false))
            if NS.Refresh then NS.Refresh() end
        end)
        if UI.ddDrawn then UI.ddDrawn.showAll = label end
        y = y - 34
    end
    return DD.Close(top, y)
end

UI.draws.OVERVIEW = DrawCoachDeep

-- ============================================================
-- COACH SUMMARY, FOCUS (release 1, task 7)
-- ============================================================
--
-- The shared parts of every Focus screen: the fix card, its follow-up
-- line, labels, measuring. Coach Summary itself (task 12b) is drawn
-- further down, from NS.CoachNextPull(); it replaced task 7's screen (the
-- fix, "After that" and Recent pulls).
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

local CS_ROWS = 5            -- recent pulls shown, at most
local CS_CAUSE_WORDS = 3     -- a long cause name in a pull row is cut
local CS_PAD = 24
local CS_SIZE = { label = 12, title = T.type.lead, proof = 14, follow = 13, link = 13,
                  item = 14, sub = 12, head = 12, row = 13 }
-- a talent fix's button opens Talents and says so (screenshot fix 12, Dec 26:
-- it said "Open Quick Wins")
local CS_TAB = { SURVIVAL = "Stay Alive", EXECUTION = "Quick Wins", BUILD = "Talents" }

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
            T.TipOwner(s, "ANCHOR_TOP")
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
            T.TipOwner(s, "ANCHOR_TOP")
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

-- TOOLTIPS IN FOCUS (task 12b): a spell icon or a timeline dot shows the
-- game's own spell tooltip (s.spellID); a chip or a bar one line of ours
-- (s.tipLine), saying what it counts. Never in combat.
local function CSSpellTip(f)
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(s)
        if InCombatLockdown and InCombatLockdown() then return end
        if not GameTooltip then return end
        T.TipOwner(s, "ANCHOR_TOP")
        if s.spellID and pcall(GameTooltip.SetSpellByID, GameTooltip, s.spellID) then
            GameTooltip:Show()
        elseif s.tipLine then
            GameTooltip:SetText(s.tipLine, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    f:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
end
UI.FocusTip = CSSpellTip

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
    card.iconHit = CreateFrame("Button", nil, card)
    card.iconHit:SetAllPoints(card.icon)
    CSSpellTip(card.iconHit)
    card.iconHit:SetScript("OnClick", function() if card.tab and SetTab then SetTab(card.tab) end end)
    card.tag = T.Tag(card)
    card.label = card.tag.txt
    card.label.__one = true            -- summary_check: must fit on one line
    card.title = CSLabel(card, CL.title, nil, "semibold")
    card.proof = CSLabel(card, CL.proof)
    card.action = CSLabel(card, CL.proof)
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
--   label, accent, title, proof, action (the thing to do, under the
--   proof), follow (text), streak, link (button text),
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
    card.iconHit.spellID = o.tex and o.spellID or nil
    card.iconHit:SetShown(card.iconHit.spellID ~= nil)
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
    -- never its last word alone on a line (owner, Dec 22)
    card.title:SetText(T.hex(T.text, T.NoWidow(card.title, o.title or "", textW, card.title.__size)))
    local hasProof = o.proof and o.proof ~= ""
    card.proof:SetText(hasProof and T.hex(T.text2, o.proof) or "")
    local hasAction = o.action and o.action ~= ""
    card.action:SetText(hasAction and T.hex(T.text2, o.action) or "")
    local pipsW = T.PIP_W * 3 + T.PIP_GAP * 2
    card.follow:SetText(o.follow or "")
    -- measured first, so the block sits in the middle of the card
    local titleH = CSHeight(card.title, textW, o.title)
    local proofH = hasProof and CSHeight(card.proof, textW, o.proof) or 0
    local actionH = hasAction and CSHeight(card.action, textW, o.action) or 0
    local followH = o.follow and math.max(20, CSHeight(card.follow, textW - pipsW - 12, o.follow)) or 0
    local blockH = T.TAG_H + 10 + titleH + (hasProof and (10 + proofH) or 0)
        + (hasAction and (6 + actionH) or 0) + (o.follow and (12 + followH) or 0)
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
    if hasAction then
        CSPlace(card.action, card, "card.action", textX, ty + 6, textW, 0, top)
        ty = ty + 6 + actionH
    else
        card.action:Hide()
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
    if head.tab == "BUILD" then
        -- before the night's first pull: the first talent's own icon (owner, Dec 22)
        local first = head.nightsFirst and head.talents and head.talents[1]
        local tex = first and (first.icon or (first.spellID and NS.SpellTexture and NS.SpellTexture(first.spellID)))
        if tex then return tex end
        return nil, "bolt", T.blue, T.look.tileBlue
    end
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
            -- what happened, never "late, or not at all" (owner, Dec 22)
            if cf.lastAt then
                return T.hex(T.text, string.format("Last pull: pressed at %s, %d s late", NS.Clock(cf.lastAt),
                    cf.lastLate or 0))
            end
            return T.hex(T.text, "Last pull: not pressed")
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

-- ============================================================
-- COACH SUMMARY FOR THE NEXT PULL (task 12b; look/screens/next-pull.png,
-- sizes from NextPull.html, fitted to today's window)
-- ============================================================
--
-- Top to bottom: the #1 fix (icon, "YOUR #1 FIX FOR NEXT PULL" and a
-- context line, the title, one sentence saying why, the amber button and
-- a quiet link to the next item); three cards, Stay alive, Casting and
-- Cooldowns (a chip, a title, two lines at most, a link and "Why?");
-- then LAST PULL: the timeline of cooldowns against top players' windows
-- and tonight's pulls, or a card's "Why?" in its place. Everything it
-- says comes from NS.CoachNextPull() (Coach.lua): this draws, and works
-- out nothing. 120 words at most (owner, Dec 22), no scrolling, and it
-- fits with the game's wider label font (harness_fit). Every spell icon
-- and dot shows the game's tooltip, every chip a line saying what it
-- counts, never in combat.
local NP_WORDS = 120
local NP_WHY_H = 120        -- a card's Why?: its panel, at least
local NP_CARD_LINES = 3     -- a card's text under its title, at most
-- white dots are presses outside a window (owner, Dec 23)
local NP_LEGEND = "Blue: when 9 in 10 top players press it  \194\183  White: pressed outside the window"
local NP_OTHER = "Other cooldowns"
UI.COACH_WORDS = NP_WORDS
local NL = {
    cardH = 150, padX = 30, icon = 84, gap = 26, title = 32, why = 16, follow = 14, ctx = 13, orLink = 13,
    block = 18, cardGap = 16, cPad = 20, cPadX = 22, cLabel = 12, cTitle = 20, cLine = 14, cLink = 14, cWhy = 12, cTitleMin = 14,
    head = 13, headGap = 10, dot = 14, band = 22, tick = 12, name = 12, barW = 10, barGap = 4, barMax = 34, barTall = 56, tlPad = 18,
    tlGap = 18, rowH = 26, rowMax = 34, rowMin = 20, barMin = 20, rowIcon = 18, rowName = 13, rowLabelW = 190, rowBand = 8, rowDot = 12,
    rowRing = 16, otherDot = 8, progGap = 10, prog = 14,
}
UI.NEXT_LOOK = NL

local NP = {}    -- the widgets, pooled
UI.nextParts = NP

-- parts { text, strong } as one string: strong white, "best" green
-- A part that starts with no space (a full stop after a strong number,
-- "1.78 to 2.40.") keeps that start in the part before's colour run, so
-- the word and its stop never wrap apart (owner, Dec 22, round 3)
local function NPRich(parts, base)
    local t, prev = {}, nil
    for _, p in ipairs(parts or {}) do
        local colour = (p[2] == "best") and T.green or (p[2] and T.text or (base or T.text2))
        local text = tostring(p[1] or "")
        if prev and prev.text ~= "" and not prev.text:find("%s$") then
            local glue, rest = text:match("^(%S+)(.*)$")
            if glue then prev.text, text = prev.text .. glue, rest end
        end
        prev = { colour = colour, text = text }
        t[#t + 1] = prev
    end
    local out = {}
    for _, q in ipairs(t) do if q.text ~= "" then out[#out + 1] = T.hex(q.colour, q.text) end end
    return table.concat(out)
end
local function NPText(parts) return NS.CoachRichText and NS.CoachRichText(parts) or "" end

-- parts { text, strong } cut by whole words, with an ellipsis, until they
-- wrap to `maxLines` lines at w (measured as summary_check measures: 0.6
-- em a glyph, the game's wider label font)
local function NPFitLines(parts, size, w, maxLines)
    local toks = {}
    local carry = ""      -- a part's trailing space belongs before the next word
    for _, p in ipairs(parts or {}) do
        local text = tostring(p[1] or "")
        for sp, word in text:gmatch("(%s*)(%S+)") do
            toks[#toks + 1] = { carry .. sp, word, p[2] }
            carry = ""
        end
        carry = carry .. (text:match("(%s+)$") or "")
        if not text:find("%S") then carry = text end
    end
    local function lines(n)
        local glyph, count, used = size * 0.6, 1, 0
        for i = 1, n do
            local _, c = toks[i][2]:gsub("[^\128-\191]", "")
            local ww = c * glyph + ((i == n and n < #toks) and glyph or 0)
            if used == 0 then used = ww
            elseif used + glyph + ww <= w then used = used + glyph + ww
            else count = count + 1; used = ww end
        end
        return count
    end
    local n = #toks
    while n > 1 and lines(n) > maxLines do n = n - 1 end
    if n == #toks then return parts end
    local out = {}
    for i = 1, n do out[#out + 1] = { toks[i][1] .. toks[i][2], toks[i][3] } end
    out[#out + 1] = { "\226\128\166" }
    return out
end

-- one line at `size`, cut by whole words with an ellipsis until it fits
-- w, measured as wide as the game's label font runs (0.6 em a glyph)
local function NPFit(text, size, w)
    text = tostring(text or "")
    local function width(t)
        local _, n = t:gsub("[^\128-\191]", "")
        return math.max(T.SafeWidth(t, size), n * size * 0.6)
    end
    if width(text) <= w then return text end
    local words = {}
    for x in text:gmatch("%S+") do words[#words + 1] = x end
    while #words > 1 do
        table.remove(words)
        local t = table.concat(words, " ") .. "\226\128\166"
        if width(t) <= w then return t end
    end
    -- one word too long for the line: cut it by letters
    local one = words[1] or ""
    local chars = {}
    for ch in one:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
    while #chars > 1 do
        table.remove(chars)
        local t = table.concat(chars) .. "\226\128\166"
        if width(t) <= w then return t end
    end
    return one
end

-- a card's title, never cut (owner, Dec 22): the title on one line; else
-- its fewer words (short) on one line; else the title on two lines; else
-- smaller, down to NL.cTitleMin. Measured as summary_check measures.
-- Returns { text, size, lines, h }.
local function NPTitle(title, short, w)
    local function width(t, size)
        local _, n = t:gsub("[^\128-\191]", "")
        return math.max(T.SafeWidth(t, size), n * size * 0.6)
    end
    local function lines(t, size)
        local n, used, space = 1, 0, size * 0.6
        for word in t:gmatch("%S+") do
            local ww = width(word, size)
            if ww > w then return nil end
            if used == 0 then used = ww
            elseif used + space + ww <= w then used = used + space + ww
            else n, used = n + 1, ww end
        end
        return n
    end
    local function out(t, size, n) return { text = t, size = size, lines = n, h = n * math.ceil(size * 1.2) + (n - 1) * 3 } end
    local size = NL.cTitle
    if width(title, size) <= w then return out(title, size, 1) end
    if short and width(short, size) <= w then return out(short, size, 1) end
    for sz = NL.cTitle, NL.cTitleMin, -1 do
        local n = lines(title, sz)
        if n and n <= 2 then return out(title, sz, n) end
        if short then
            n = lines(short, sz)
            if n and n <= 2 then return out(short, sz, n) end
        end
    end
    return out(short or title, NL.cTitleMin, 2)
end

local NPTip = CSSpellTip

-- a text link: words, an arrow when its file loads, a tab to open
local function NPLink(parent, size, noArrow)
    local b = CreateFrame("Button", nil, parent)
    b.txt = CSLabel(b, size, true, "semibold")
    b.arrow = T.Art(b, "arrowRight", "ARTWORK")
    b.arrow:SetSize(14, 14)
    function b:Set(text, colour)
        self.txt:SetText(T.hex(colour or T.text2, text or ""))
        self.colour = colour
        local tw = math.max(T.TextWidth(self.txt, text, size), T.SafeWidth(text, size))
        self.textW = tw
        local arrow = (not noArrow) and self.arrow.__loaded and true or false
        if arrow then
            self.arrow:SetVertexColor((colour or T.text2)[1], (colour or T.text2)[2], (colour or T.text2)[3], 1)
            self.arrow:ClearAllPoints()
            self.arrow:SetPoint("LEFT", self, "LEFT", tw + 6, 0)
        end
        self.arrow:SetShown(arrow)
        local w = tw + (arrow and 20 or 0)
        self:SetSize(w, size + 6)
        return w
    end
    b:SetScript("OnClick", function(s)
        if s.why and NP.ToggleWhy then return NP.ToggleWhy(s.why) end
        if s.tab and SetTab then SetTab(s.tab) end
    end)
    return b
end

local function NPBuild()
    if NP.box then return end
    local box = CreateFrame("Frame", nil, content)
    NP.box = box
    content.coachSummary = box      -- RefreshInner hides it; summary_check reads it
    -- the #1 fix
    local card = CreateFrame("Button", nil, box)
    card.fillColour, card.lineColour, card.hoverFill = T.card, T.look.fixLine, T.border
    card.round = T.Round(card, "round14", T.card, T.look.fixLine)
    CSHover(card)
    card.light = T.Art(card, "cardLight", "BORDER", -8)
    card.light:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
    card.light:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -1, 1)
    card.icon = T.SpellIcon(card, NL.icon)
    card.tile = T.Tile(card, NL.icon, "target")
    card.iconHit = CreateFrame("Button", nil, card)
    NPTip(card.iconHit)
    card.iconHit:SetScript("OnClick", function() if card.tab and SetTab then SetTab(card.tab) end end)
    card.tag = T.Tag(card)
    card.label = card.tag.txt
    card.label.__one = true
    card.ctx = CSLabel(card, NL.ctx, true)
    card.title = CSLabel(card, NL.title, nil, "semibold")
    card.proof = CSLabel(card, NL.why)    -- the why sentence (harnesses read card.proof)
    card.action = CSLabel(card, NL.why)   -- a death fix's thing to do, under the why
    card.pips = T.Pips(card, 3)
    card.follow = CSLabel(card, NL.follow)
    card.button = T.RoundButton(card, CL.btnH, "amber", nil)
    card.link = card.button.txt
    card.link.__size, card.link.__one = CL.btn, true
    card.button:SetScript("OnClick", function() if card.tab and SetTab then SetTab(card.tab) end end)
    card.orLink = NPLink(card, NL.orLink)
    NP.card = card
    UI.coachParts = NP      -- the harnesses click the card and the three cards
    -- three cards
    NP.cards = {}
    for i = 1, 3 do
        local b = CreateFrame("Button", nil, box)
        b.fillColour, b.lineColour, b.hoverFill = T.panel, T.border, T.card
        b.round = T.Round(b, "round10", T.panel, T.border)
        CSHover(b)
        b.label = CSLabel(b, NL.cLabel, true, "semibold")
        b.chip = T.Tag(b)
        b.chip.txt.__one = true
        b.chipHit = CreateFrame("Frame", nil, b)
        NPTip(b.chipHit)
        b.title = CSLabel(b, NL.cTitle, true, "semibold")
        b.body = CSLabel(b, NL.cLine)
        b.link = NPLink(b, NL.cLink)
        b.whyLink = NPLink(b, NL.cWhy, true)    -- a small text button beside the title
        NP.cards[i] = b
    end
    -- last pull
    NP.head = CSLabel(box, NL.head, true, "semibold")
    NP.note = CSLabel(box, NL.head, true)
    NP.note:SetJustifyH("RIGHT")
    local panel = CreateFrame("Frame", nil, box)
    panel.round = T.Round(panel, "round10", T.panel, T.border)
    NP.panel = panel
    NP.track = T.Fill(panel, T.look.barEmpty, 1, "ARTWORK", 0)
    NP.axis = T.Fill(panel, T.look.barEmpty, 1, "ARTWORK", 0)
    NP.deathLine = T.Fill(panel, T.coral, 1, "ARTWORK", 4)
    NP.deathLabel = CSLabel(panel, NL.name, true, "semibold")
    NP.pool = { bands = {}, dots = {}, rings = {}, ticks = {}, tickLabels = {}, names = {}, missLabels = {}, bars = {}, why = {},
        icons = {}, rowLines = {} }
    NP.tonight = CSLabel(panel, 14, true)
    NP.progress = CSLabel(panel, NL.prog, true)     -- task 13: your own progress, under the bars
end

local function Take(list, make)
    list.used = (list.used or 0) + 1
    local x = list[list.used]
    if not x then x = make(); list[list.used] = x end
    return x
end
local function HideRest(list)
    for i = (list.used or 0) + 1, #list do
        local x = list[i]
        if x.Hide then x:Hide() end
        if x.SetText then x:SetText("") end
    end
end

-- the three cards' tones: chip text colour, chip fill, link colour
local TONE = {
    coral = function() return T.coral, T.look.tileCoral, T.coral end,
    amber = function() return T.gold, T.look.tileAmber, T.gold end,
    green = function() return T.green, T.look.tileGreen, T.green end,
    grey = function() return T.text2, T.look.tileGrey, T.text2 end,
}

local function DrawNextPull(y)
    if NS.IsFirstRun and NS.IsFirstRun() then
        if NP.box then NP.box:Hide() end
        return DrawFirstRun(y)
    end
    if FR.box then FR.box:Hide() end
    NPBuild()
    UI.coachLayout = {}
    local box, CW = NP.box, CONTENT_W
    local okN, np = pcall(NS.CoachNextPull)
    if not okN or type(np) ~= "table" then np = { head = { rung = 7, title = "Keep going. Nothing stands out.", tab = "OVERVIEW" }, cards = {} } end
    UI.nextPull = np
    local head = np.head
    local _, isKey, pulls = CSRecent()

    -- ---- what each part says, and the word count ----
    local onTrack = (head.rung == 7 and head.compared) or head.onTrack
    local green = head.fixed or onTrack
    local grey = head.rung == 7 and not onTrack
    local labelText = head.fixed and "FIXED" or (onTrack and "ON TRACK")
        or (grey and (isKey and "LAST KEY" or "LAST PULL")) or (isKey and "YOUR #1 FIX FOR NEXT KEY" or "YOUR #1 FIX FOR NEXT PULL")
    local linkText = (not green) and CS_TAB[head.tab] and ("Open " .. CS_TAB[head.tab]) or nil
    local whyText = np.why and NPRich(np.why) or (head.proof and T.hex(T.text2, head.proof)) or nil
    local whyPlain = np.why and NPText(np.why) or head.proof
    -- a death fix: the top-players defensive line as the thing to do, under
    -- the proof, as on Stay Alive (owner, Dec 23)
    local actionText = np.action and NPRich(np.action) or nil
    local actionPlain = np.action and NPText(np.action) or nil
    -- a death fix's progress, in green (owner, Dec 22), else the kit's line
    local followText = np.follow and T.hex(T.green, np.follow) or CSFollowLine(head)
    local orText = (not green) and np.orLink or nil
    local cards = np.cards or {}
    local tl, tn = np.timeline, np.tonight
    local whyCard
    for _, c in ipairs(cards) do if NP.whyOpen and c.key == NP.whyOpen and c.why then whyCard = c end end
    if not whyCard then NP.whyOpen = nil end
    local whyList = {}
    for _, w in ipairs(whyCard and whyCard.why or {}) do whyList[#whyList + 1] = w end
    -- each card's body: both its lines (owner, Dec 22: a card is never just
    -- a title), cut to the lines its card has room for when it's drawn
    local cw = math.floor((CW - NL.cardGap * 2) / 3)
    local ctw = cw - NL.cPadX * 2
    local function both(c)
        local out = {}
        local l1, l2 = (c.lines or {})[1], (c.lines or {})[2]
        for _, p in ipairs(l1 or {}) do out[#out + 1] = p end
        if l2 then
            out[#out + 1] = { " " }
            for _, p in ipairs(l2) do out[#out + 1] = p end
        end
        return out
    end
    for _, c in ipairs(cards) do c.bodyParts = both(c) end
    local ctxText = (labelText ~= "FIXED") and np.context or nil
    -- the legend is drawn in the timeline's card now, as a chart label
    local noteText = nil
    -- the words: sentences and titles, every string the reader reads. The
    -- chart's labels - the dots' names, the missed windows', "Died 3:08"
    -- and the axis's times - don't count (owner, Dec 22)
    local function total()
        local n = CSWords(labelText) + CSWords(ctxText) + CSWords(head.title) + CSWords(whyPlain)
            + CSWords(actionPlain) + CSWords(followText) + CSWords(linkText) + CSWords(orText)
        for _, c in ipairs(cards) do
            n = n + CSWords(c.label) + CSWords(c.chip) + CSWords(c.title) + CSWords(NPText(c.bodyParts))
                + CSWords(c.link) + (c.why and 1 or 0)
        end
        if whyCard then
            n = n + CSWords(whyCard.label) + 1
            for _, w in ipairs(whyList) do n = n + CSWords(NPText(w)) end
        elseif tl or tn then
            n = n + 2 + CSWords(noteText)
            if tn then n = n + CSWords(NPText(tn.text)) end
            if tn and tn.progress then n = n + CSWords(NPText(tn.progress.text)) end
        end
        return n
    end
    -- over the limit, in this order, never the advice: the link to the
    -- next item; the context line; the note over the timeline; last of
    -- all, the cards' second lines, one card at a time
    local steps = {
        -- with the thing to do in the card, its follow-up goes first
        -- (owner, Dec 23)
        function() if actionText then followText = nil end end,
        function() orText = nil end,
        -- the context line, unless it's why the talents come first (owner,
        -- Dec 25: "Before your first pull today"); that one goes last
        function() if not np.contextKeep then ctxText = nil end end,
        function() noteText = nil end,
        -- one card at a time, from the right, so as many as fit stay
        function() if cards[3] then cards[3].bodyParts = (cards[3].lines or {})[1] or {} end end,
        function() if cards[2] then cards[2].bodyParts = (cards[2].lines or {})[1] or {} end end,
        function() if cards[1] then cards[1].bodyParts = (cards[1].lines or {})[1] or {} end end,
        -- a card's Why? open, still over: the #1 fix's follow-up line, never
        -- a card's line under its title (owner, Dec 22: never just a title)
        function() if whyCard then followText = nil end end,
        -- still over: of three sentences or more, the first, which says
        -- again what the card's own line says; the advice stays
        function() if whyCard and #whyList > 2 then table.remove(whyList, 1) end end,
        function() ctxText = nil end,
    }
    for _, step in ipairs(steps) do
        if total() <= NP_WORDS then break end
        step()
    end

    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
    box:SetWidth(CW)
    box:Show()

    -- ---- THE #1 FIX ----
    local card = NP.card
    card:ClearAllPoints()
    card:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
    card.lineColour = green and T.look.fixLineGreen or (grey and T.border or T.look.fixLine)
    card.fillColour = T.card
    card.round:Paint(card.fillColour, card.lineColour)
    card.light:SetShown(not green and not grey)
    card.light:SetAlpha(1)
    local tex, glyph, gc, tint = CSIconFor(head, pulls, isKey)
    if tex then card.icon:Set(tex); card.tile:Hide()
    else
        card.icon:Set(nil)
        card.tile:Set(glyph or "target", gc or T.muted, tint or T.look.tileGrey)
        card.tile:Show()
    end
    card.iconKind = tex and "spell" or glyph
    card.iconHit.spellID = head.spellID or (head.nightsFirst and head.talents and head.talents[1] and head.talents[1].spellID)
    card.iconHit.tipLine = head.check
    local bw, orW = 0, 0
    if linkText then
        card.button.style = "amber"
        bw = card.button:Set(linkText)
        card.button:SetHeight(CL.btnH)
        card.button:Show()
    else
        card.link:SetText("")
        card.button:Hide()
    end
    if orText then
        orW = card.orLink:Set(orText, T.muted)
        card.orLink.tab = CS_TAB[np.orTab] and np.orTab or nil
        card.orLink:Show()
    else
        card.orLink:Hide()
    end
    local rightW = math.max(bw, orW)
    local textX = NL.padX + NL.icon + NL.gap
    local textW = CW - textX - NL.padX - (rightW > 0 and (rightW + NL.gap) or 0)
    local tagW = card.tag:Set(labelText, UI.CoachAccent(head),
        green and T.look.tileGreen or (grey and T.look.tileGrey or T.look.tileAmber))
    card.title:SetText(T.hex(T.text, head.title or ""))
    card.proof:SetText(whyText or "")
    card.action:SetText(actionText or "")
    card.follow:SetText(followText or "")
    card.ctx:SetText(ctxText and T.hex(T.muted, ctxText) or "")
    local pipsW = T.PIP_W * 3 + T.PIP_GAP * 2
    local titleH = CSHeight(card.title, textW, head.title)
    local whyH = whyText and CSHeight(card.proof, textW, whyPlain) or 0
    local actionH = actionText and CSHeight(card.action, textW, actionPlain) or 0
    local followH = followText and math.max(20, CSHeight(card.follow, textW - pipsW - 12, followText)) or 0
    local blockH = T.TAG_H + 8 + titleH + (whyText and (8 + whyH) or 0)
        + (actionText and (6 + actionH) or 0) + (followText and (12 + followH) or 0)
    local cardH = math.max(NL.cardH, blockH + 44)
    local ty = math.floor((cardH - blockH) / 2)
    card.icon:ClearAllPoints(); card.icon:SetPoint("LEFT", card, "LEFT", NL.padX, 0)
    card.tile:ClearAllPoints(); card.tile:SetPoint("LEFT", card, "LEFT", NL.padX, 0)
    card.iconHit:ClearAllPoints(); card.iconHit:SetPoint("LEFT", card, "LEFT", NL.padX, 0)
    card.iconHit:SetSize(NL.icon, NL.icon)
    card.tag:ClearAllPoints()
    card.tag:SetPoint("TOPLEFT", card, "TOPLEFT", textX, -ty)
    card.tag:Show()
    CSCentre(card.label, card, "card.label", textX + T.TAG_PAD, ty, T.TAG_H, tagW - T.TAG_PAD * 2, 0, 0)
    if ctxText then
        CSCentre(card.ctx, card, "card.context", textX + tagW + 12, ty, T.TAG_H, math.max(40, textW - tagW - 12), 0, 0)
    else
        card.ctx:Hide()
    end
    ty = ty + T.TAG_H + 8
    CSPlace(card.title, card, "card.title", textX, ty, textW, 0, 0)
    ty = ty + titleH
    if whyText then
        CSPlace(card.proof, card, "card.proof", textX, ty + 8, textW, 0, 0)
        ty = ty + 8 + whyH
    else
        card.proof:Hide()
    end
    if actionText then
        CSPlace(card.action, card, "card.action", textX, ty + 6, textW, 0, 0)
        ty = ty + 6 + actionH
    else
        card.action:Hide()
    end
    if followText then
        ty = ty + 12
        card.pips:Set(CSStreak(head), T.green, T.look.pipEmpty)
        card.pips:ClearAllPoints()
        card.pips:SetPoint("TOPLEFT", card, "TOPLEFT", textX, -(ty + math.floor((followH - T.PIP_H) / 2)))
        card.pips:Show()
        CSCentre(card.follow, card, "card.follow", textX + pipsW + 12, ty, followH, textW - pipsW - 12, 0, 0)
    else
        card.pips:Hide()
        card.follow:Hide()
    end
    -- the button, and the next item's link under it, right-aligned
    local rx = CW - NL.padX
    local stackH = (linkText and CL.btnH or 0) + (orText and ((linkText and 10 or 0) + NL.orLink + 6) or 0)
    local sy = math.floor((cardH - stackH) / 2)
    if linkText then
        card.button:ClearAllPoints()
        card.button:SetPoint("TOPLEFT", card, "TOPLEFT", rx - bw, -sy)
        CSCentre(card.link, card, "card.link", rx - bw + 20, sy, CL.btnH, card.button.textW, 0, 0)
        sy = sy + CL.btnH + 10
    end
    if orText then
        card.orLink:ClearAllPoints()
        card.orLink:SetPoint("TOPLEFT", card, "TOPLEFT", rx - orW, -sy)
        CSPlace(card.orLink.txt, card.orLink, "card.next", 0, 0, card.orLink.textW, rx - orW, sy)
    end
    card:SetSize(CW, cardH)
    card.tab = CS_TAB[head.tab] and head.tab or nil
    card.tip = CSTip(head, linkText)
    card:EnableMouse(true)
    card:Show()
    UI.coachLayout[#UI.coachLayout + 1] = { key = "card", x = 0, y = 0, w = CW, h = cardH, box = true }
    local top = cardH + NL.block

    -- ---- THE ROOM: the cards are as tall as their content, the links
    -- right under the text; the height left goes to the timeline's
    -- panel: taller bars (up to NL.barTall), the timeline centred in it
    -- (owner, Dec 22, round 3) ----
    local showTl = (tl or tn) and true or false
    -- the timeline, as rows (owner, Dec 22 screenshots): the legend top
    -- right, "Died 3:08" under it at the coral line, a row a cooldown
    -- with a window and one for the others, the axis right under them;
    -- then tonight's bars
    local TL
    local function layout(rowH)
        if not tl then return nil end
        local L = { rowH = rowH }
        L.nRows = #(tl.rows or {}) + ((#(tl.other or {}) > 0) and 1 or 0)
        L.otherRow = #(tl.other or {}) > 0
        -- as wide as the game's label font runs (0.6 em a glyph), like summary_check
        local function wide(t, size) return math.ceil(math.max(T.SafeWidth(t, size), #t * size * 0.6)) + 4 end
        L.legendW = wide(NP_LEGEND, NL.head)
        L.diedW = wide("Died " .. CSClock(tl.stop), NL.name)
        L.X0, L.X1 = NL.tlPad + NL.rowLabelW, CW - NL.tlPad - 8
        L.nameX, L.nameW = NL.tlPad + NL.rowIcon + 8, NL.rowLabelW - NL.rowIcon - 20
        L.diedY = NL.tlPad - 2
        L.rowsY = tl.died and (L.diedY + 16 + 8) or NL.tlPad
        L.axisY = L.rowsY + math.max(1, L.nRows) * rowH + 4
        L.tlH = L.axisY + 7 + 14
        return L
    end
    local function panelH(L, bh)
        if not showTl then return 0 end
        -- task 13: the progress line's room, under the bars
        local prog = (tn and tn.progress) and (NL.progGap + NL.prog + 4) or 0
        return (L and L.tlH or NL.tlPad) + (tn and ((L and NL.tlGap or 0) + bh + prog) or 0) + NL.tlPad
    end
    local headTxt = whyCard and (whyCard.label .. ": WHY") or (isKey and "LAST KEY" or "LAST PULL")
    NP.head:SetText(T.hex(T.muted, headTxt))
    local headH = CSHeight(NP.head, CW - 320, headTxt)
    -- each card's text, measured: its height is the tallest card's. The
    -- title is never cut (owner, Dec 22): on one line, else in fewer
    -- words, else on two lines, else smaller; "Why?" sits beside it
    local textH = 0
    for i = 1, 3 do
        local b, c = NP.cards[i], cards[i]
        if c then
            c.whyW = c.why and b.whyLink:Set(NP.whyOpen == c.key and "Close" or "Why?", T.text2) or 0
            c.fit = c.title and NPTitle(c.title, c.short, ctw - (c.why and (c.whyW + 10) or 0)) or nil
            c.bodyParts = NPFitLines(c.bodyParts, NL.cLine, ctw, NP_CARD_LINES)
            c.bodyH = CSHeight(b.body, ctw, NPText(c.bodyParts))
            local tH = c.fit and (c.fit.h + 8) or (c.why and (NL.cWhy + 6 + 8) or 0)
            c.textH = tH + c.bodyH
            textH = math.max(textH, c.textH)
        end
    end
    local chH = NL.cPad + T.TAG_H + 10 + textH + 12 + NL.cLink + 6 + NL.cPad
    local avail = CL.viewH - math.abs(y or 0) - (top + chH + NL.block + headH + NL.headGap)
    -- the height left: the bars first (up to NL.barTall), then the rows
    -- (up to NL.rowMax); the panel fits what it holds, no empty band
    local barH, rowH = NL.barMax, NL.rowH
    TL = layout(rowH)
    local tlPanelH = panelH(TL, barH)
    if showTl then
        local spare = avail - tlPanelH
        if tn and spare > 0 then
            local add = math.min(NL.barTall - NL.barMax, spare)
            barH, spare = barH + add, spare - add
        end
        if TL and TL.nRows > 0 and spare > 0 then
            rowH = rowH + math.min(NL.rowMax - NL.rowH, math.floor(spare / TL.nRows))
            TL = layout(rowH)
        end
        tlPanelH = panelH(TL, barH)
        -- too little room (many cooldowns): the rows close up, to
        -- NL.rowMin (the ring's height and 4 px), then the bars shrink
        local over = tlPanelH - avail
        if over > 0 and TL and TL.nRows > 0 then
            rowH = math.max(NL.rowMin, rowH - math.ceil(over / TL.nRows))
            TL = layout(rowH)
            tlPanelH = panelH(TL, barH)
            over = tlPanelH - avail
        end
        if over > 0 and tn then
            barH = math.max(NL.barMin, barH - over)
            tlPanelH = panelH(TL, barH)
        end
    end
    for i = 1, 3 do
        local b, c = NP.cards[i], cards[i]
        local K = (c and c.key) or ("card" .. i)       -- summary_check: its texts are "<key>.<part>"
        if c then
            local bx = (i - 1) * (cw + NL.cardGap)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", box, "TOPLEFT", bx, -top)
            b:SetSize(cw, chH)
            b.round:Paint(b.fillColour, b.lineColour)
            local tcol, tfill, lcol = TONE[c.tone or "grey"]()
            b.label:SetText(T.hex(T.muted, c.label))
            CSCentre(b.label, b, K .. ".label", NL.cPadX, NL.cPad, T.TAG_H, ctw - 130, bx, top)
            local chipW = b.chip:Set(c.chip, tcol, tfill)
            b.chip:ClearAllPoints()
            b.chip:SetPoint("TOPLEFT", b, "TOPLEFT", cw - NL.cPadX - chipW, -NL.cPad)
            b.chip:Show()
            CSCentre(b.chip.txt, b, K .. ".chip", cw - NL.cPadX - chipW + T.TAG_PAD, NL.cPad, T.TAG_H,
                chipW - T.TAG_PAD * 2, bx, top)
            b.chipHit:ClearAllPoints()
            b.chipHit:SetPoint("TOPLEFT", b, "TOPLEFT", cw - NL.cPadX - chipW, -NL.cPad)
            b.chipHit:SetSize(chipW, T.TAG_H)
            b.chipHit.tipLine = c.tip
            local cy = NL.cPad + T.TAG_H + 10
            local tw = ctw - (c.why and (c.whyW + 10) or 0)
            if c.why then
                -- "Why?": a small text button at the title's right
                b.whyLink.why = c.key
                b.whyLink:ClearAllPoints()
                b.whyLink:SetPoint("TOPLEFT", b, "TOPLEFT", cw - NL.cPadX - c.whyW, -(cy + 4))
                b.whyLink:Show()
                CSPlace(b.whyLink.txt, b.whyLink, K .. ".why", 0, 0, b.whyLink.textW, bx + cw - NL.cPadX - c.whyW, top + cy + 4)
            else
                b.whyLink:Hide()
            end
            if c.fit then
                T.SetLabelSize(b.title, c.fit.size)
                b.title:SetWordWrap(c.fit.lines > 1)
                b.title.__one = (c.fit.lines == 1) or nil
                if b.title.SetMaxLines then b.title:SetMaxLines(2) end
                b.title:SetText(T.hex(T.text, c.fit.text))
                CSPlace(b.title, b, K .. ".title", NL.cPadX, cy, tw, bx, top)
                cy = cy + c.fit.h + 8
            else
                b.title:SetText(""); b.title:Hide()
                if c.why then cy = cy + NL.cWhy + 6 + 8 end
            end
            local nothing = c.nothing or (c.tone == "green" and not c.title)
            b.body:SetText(NPRich(c.bodyParts, nothing and T.green or T.text2))
            if b.body.SetMaxLines then b.body:SetMaxLines(NP_CARD_LINES) end
            CSPlace(b.body, b, K .. ".body", NL.cPadX, cy, ctw, bx, top)
            -- one link, the tab's, right under the text (owner, Dec 22)
            local ly = cy + c.bodyH + 12
            local lw = b.link:Set(c.link, lcol)
            b.link.tab = c.tab
            b.link:ClearAllPoints()
            b.link:SetPoint("TOPLEFT", b, "TOPLEFT", NL.cPadX, -ly)
            b.link:Show()
            CSPlace(b.link.txt, b.link, K .. ".link", 0, 0, b.link.textW, bx + NL.cPadX, top + ly)
            b.tab = c.tab
            b.tip = { c.label:sub(1, 1) .. c.label:sub(2):lower(), "Click to " .. (c.link or ""):gsub("^Open ", "open ") }
            b:EnableMouse(true)
            b:Show()
            UI.coachLayout[#UI.coachLayout + 1] = { key = K, x = bx, y = top, w = cw, h = chH, box = true }
        else
            b:Hide()
        end
    end
    top = top + chH + NL.block

    -- ---- LAST PULL, or a card's "Why?" in its place ----
    local panel = NP.panel
    for _, k in ipairs({ "bands", "dots", "rings", "ticks", "tickLabels", "names", "missLabels", "bars", "why", "icons", "rowLines" }) do NP.pool[k].used = 0 end
    local tlShown = showTl and not whyCard
    if whyCard or tlShown then
        -- the head leaves the legend its own width (owner, Dec 23: the
        -- legend says what white is, and is wider than the 320 it had)
        local headW = CW - 320
        if tlShown and TL and #(tl.rows or {}) > 0 and TL.legendW then headW = math.min(headW, CW - TL.legendW - 16) end
        local hh = math.max(CSPlace(NP.head, box, "last.head", 0, top, headW), headH)
        -- the legend, top right over the timeline's card (a chart label)
        if tlShown and TL and #(tl.rows or {}) > 0 then
            NP.note:SetText(T.hex(T.muted, NP_LEGEND))
            CSPlace(NP.note, box, "note.last", CW - TL.legendW, top, TL.legendW)
            UI.coachLayout[#UI.coachLayout].chart = true
        else
            NP.note:SetText(""); NP.note:Hide()
        end
        top = top + hh + NL.headGap
        -- the why's sentences take the timeline's room (more if they need it)
        local ph = whyCard and math.max(tlPanelH, NP_WHY_H) or tlPanelH
        panel:ClearAllPoints()
        panel:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -top)
        panel:SetSize(CW, ph)
        panel:Show()
        local lastBox = { key = "last", x = 0, y = top, w = CW, h = ph, box = true }
        UI.coachLayout[#UI.coachLayout + 1] = lastBox
        local function place(fs, key, x, yy, w) return CSPlace(fs, panel, key, x, yy, w, 0, top) end
        if whyCard then
            NP.track:Hide(); NP.axis:Hide(); NP.deathLine:Hide(); NP.deathLabel:Hide(); NP.tonight:Hide()
            NP.progress:SetText(""); NP.progress:Hide()
            local wy = 24
            for j, w in ipairs(whyList) do
                local fs = Take(NP.pool.why, function() return CSLabel(panel, 16) end)
                fs:SetText(NPRich(w))
                wy = wy + place(fs, "last.why" .. j, 28, wy, CW - 56) + 12
            end
            if wy + 12 > ph then ph = wy + 12; panel:SetSize(CW, ph); lastBox.h = ph end
        else
            local L = TL                     -- the rows' layout, measured above
            local X0, X1 = L and L.X0, L and L.X1
            local hasTl = tl ~= nil
            local oy = NL.tlPad
            -- the chart's labels: on screen, not counted in the words (owner, Dec 22)
            local function chart(fs, key, x, yy, w)
                local h = place(fs, key, x, yy, w)
                UI.coachLayout[#UI.coachLayout].chart = true
                return h
            end
            NP.track:Hide()
            -- the legend, top right of the card
            if hasTl then
                local function X(t) return math.floor(X0 + (X1 - X0) * math.max(0, math.min(1, t / tl.stop)) + 0.5) end
                local function rowY(i) return L.rowsY + math.floor((i - 0.5) * L.rowH + 0.5) end
                local function name(txt, key, i, colour)
                    local fs = Take(NP.pool.names, function() return CSLabel(panel, NL.rowName, true) end)
                    fs:SetText(T.hex(colour or T.text2, NPFit(txt, NL.rowName, L.nameW)))
                    chart(fs, key, L.nameX, rowY(i) - 8, L.nameW)
                end
                local function line(i)
                    local f = Take(NP.pool.rowLines, function() return T.Fill(panel, T.look.barEmpty, 1, "ARTWORK", 0) end)
                    f:ClearAllPoints(); f:SetPoint("TOPLEFT", panel, "TOPLEFT", X0, -rowY(i)); f:SetSize(X1 - X0, 1); f:Show()
                end
                local function dot(i, t, size, col, id, info)
                    local f = Take(NP.pool.dots, function()
                        local fr = CreateFrame("Frame", nil, panel)
                        fr.fill = T.Art(fr, "pill", "ARTWORK", 5)
                        fr.fill:SetAllPoints()
                        NPTip(fr)
                        return fr
                    end)
                    local x = X(t)
                    f:ClearAllPoints(); f:SetPoint("TOPLEFT", panel, "TOPLEFT", x - size / 2, -(rowY(i) - size / 2))
                    f:SetSize(size, size)
                    if f.fill.__loaded then f.fill:SetVertexColor(col[1], col[2], col[3], 1)
                    else f.fill:SetColorTexture(col[1], col[2], col[3], 1) end
                    f.spellID = id
                    f.hindsightDot = info
                    f:Show()
                end
                for i, row in ipairs(tl.rows or {}) do
                    -- the spell: its icon and name on the left
                    local ic = Take(NP.pool.icons, function()
                        local fr = T.SpellIcon(panel, NL.rowIcon)
                        NPTip(fr)
                        return fr
                    end)
                    ic:ClearAllPoints(); ic:SetPoint("TOPLEFT", panel, "TOPLEFT", NL.tlPad, -(rowY(i) - NL.rowIcon / 2))
                    ic:Set(NS.SpellTexture and NS.SpellTexture(row.id) or nil)
                    ic.spellID = row.id
                    name(row.name, "last.name" .. i, i)
                    line(i)
                    -- its windows: a thin blue band, no thicker than the dots
                    for _, w in ipairs(row.windows) do
                        local f = Take(NP.pool.bands, function()
                            local fr = CreateFrame("Frame", nil, panel)
                            fr.round = T.Round(fr, "pip", T.blue, nil)
                            return fr
                        end)
                        local x0, x1 = X(w.a), math.max(X(w.b), X(w.a) + 6)
                        f:ClearAllPoints(); f:SetPoint("TOPLEFT", panel, "TOPLEFT", x0, -(rowY(i) - NL.rowBand / 2))
                        f:SetSize(x1 - x0, NL.rowBand)
                        f.round:Paint({ T.blue[1] * 0.6 + T.panel[1] * 0.4, T.blue[2] * 0.6 + T.panel[2] * 0.4,
                            T.blue[3] * 0.6 + T.panel[3] * 0.4 })
                        f.hindsightBand = { id = row.id, a = w.a, b = w.b, row = i }
                        f:Show()
                    end
                    -- its presses: green inside the window, white early, amber late
                    for _, pr in ipairs(row.presses) do
                        local col = (pr.state == "inside") and T.green or ((pr.state == "early") and T.text or T.gold)
                        dot(i, pr.t, NL.rowDot, col, row.id, { id = row.id, t = pr.t, inside = pr.state == "inside", state = pr.state, row = i })
                    end
                    -- a window missed: a dashed amber ring on its row
                    for _, m in ipairs(row.missed) do
                        local f = Take(NP.pool.rings, function()
                            local fr = CreateFrame("Frame", nil, panel)
                            fr.dash = {}
                            for k = 1, 8 do fr.dash[k] = T.Fill(fr, T.gold, 1, "ARTWORK", 6) end
                            NPTip(fr)
                            return fr
                        end)
                        local x = X(m.t)
                        local r = NL.rowRing
                        f:ClearAllPoints(); f:SetPoint("TOPLEFT", panel, "TOPLEFT", x - r / 2, -(rowY(i) - r / 2))
                        f:SetSize(r, r)
                        for k, d in ipairs(f.dash) do
                            local ang = (k - 1) * math.pi / 4
                            d:ClearAllPoints()
                            d:SetPoint("CENTER", f, "CENTER", math.floor(math.cos(ang) * (r / 2 - 1.5) + 0.5),
                                math.floor(math.sin(ang) * (r / 2 - 1.5) + 0.5))
                            d:SetSize(3, 3)
                            d:Show()
                        end
                        f.hindsightMissed = { id = row.id, t = m.t, row = i }
                        f.spellID = row.id
                        f:Show()
                    end
                end
                -- the rest of your cooldowns: small white dots, names in the tooltip only
                if L.otherRow then
                    local i = L.nRows
                    name(NP_OTHER, "last.name.other", i, T.muted)
                    line(i)
                    for _, d in ipairs(tl.other) do
                        dot(i, d.t, NL.otherDot, T.text, d.id, { id = d.id, t = d.t, other = true, row = i })
                    end
                end
                -- the death, or the end: one coral line through every row
                local x = X(tl.stop)
                local lineTop, lineBot = L.rowsY - 4, L.rowsY + L.nRows * L.rowH + 4
                NP.deathLine:ClearAllPoints(); NP.deathLine:SetPoint("TOPLEFT", panel, "TOPLEFT", x - 1, -lineTop)
                NP.deathLine:SetSize(2, lineBot - lineTop); NP.deathLine:Show()
                if tl.died then
                    local txt = "Died " .. CSClock(tl.stop)
                    NP.deathLabel:SetText(T.hex(T.coral, txt))
                    NP.deathLabel:SetJustifyH("RIGHT")
                    chart(NP.deathLabel, "last.died", math.floor(x + 1 - L.diedW), L.diedY, math.ceil(L.diedW))
                else
                    NP.deathLabel:SetText(""); NP.deathLabel:Hide()
                end
                -- the axis, right under the last row: each time on its tick
                local ay = L.axisY
                NP.axis:ClearAllPoints(); NP.axis:SetPoint("TOPLEFT", panel, "TOPLEFT", X0, -ay)
                NP.axis:SetSize(X1 - X0, 1); NP.axis:Show()
                for t = 0, tl.stop, 60 do
                    local tk = Take(NP.pool.ticks, function() return T.Fill(panel, T.muted, 1, "ARTWORK", 1) end)
                    local tx = X(t)
                    tk:ClearAllPoints(); tk:SetPoint("TOPLEFT", panel, "TOPLEFT", tx, -ay); tk:SetSize(1, 5); tk:Show()
                    local fs = Take(NP.pool.tickLabels, function() return CSLabel(panel, NL.tick, true) end)
                    fs:SetText(T.hex(T.muted, CSClock(t)))
                    if fs.SetJustifyH then fs:SetJustifyH("CENTER") end
                    chart(fs, "last.tick" .. math.floor(t), tx - 20, ay + 7, 40)
                end
                oy = L.tlH + NL.tlGap
            else
                NP.axis:Hide(); NP.deathLine:Hide(); NP.deathLabel:Hide()
            end
            -- tonight: one small bar a pull, the best green and the last white
            if tn then
                local longest = 0
                for _, bar in ipairs(tn.bars) do longest = math.max(longest, bar.dur) end
                local bxx = NL.tlPad
                for j, bar in ipairs(tn.bars) do
                    local f = Take(NP.pool.bars, function()
                        local fr = CreateFrame("Frame", nil, panel)
                        fr.round = T.Round(fr, "pip", T.look.barOff, nil)
                        NPTip(fr)
                        return fr
                    end)
                    local h = math.max(4, math.floor(barH * (longest > 0 and bar.dur / longest or 0) + 0.5))
                    f:ClearAllPoints(); f:SetPoint("TOPLEFT", panel, "TOPLEFT", bxx, -(oy + barH - h))
                    f:SetSize(NL.barW, h)
                    f.round:Paint((j == tn.best) and T.green or ((j == tn.last) and T.text or T.look.barOff))
                    f.tipLine = bar.kill and string.format("Pull %d: a kill, %s", j, CSClock(bar.dur))
                        or string.format("Pull %d: alive %s", j, CSClock(bar.dur))
                    f.hindsightBar = { dur = bar.dur, best = j == tn.best, last = j == tn.last }
                    f:Show()
                    bxx = bxx + NL.barW + NL.barGap
                end
                NP.tonight:SetText(NPRich(tn.text))
                place(NP.tonight, "last.tonight", bxx + 10, oy + barH - 20, CW - bxx - 60)
                -- task 13: your own progress, under the bars: better in
                -- green, worse in the plain text colour, never blamed
                local pg = tn.progress
                if pg then
                    NP.progress:SetText(NPRich(pg.text, pg.better and T.green or T.text2))
                    place(NP.progress, "last.progress", NL.tlPad, oy + barH + NL.progGap, CW - NL.tlPad * 2)
                else
                    NP.progress:SetText(""); NP.progress:Hide()
                end
            else
                NP.tonight:SetText(""); NP.tonight:Hide()
                NP.progress:SetText(""); NP.progress:Hide()
            end
        end
        top = top + ph
    else
        NP.head:Hide(); NP.note:Hide(); panel:Hide()
    end
    for _, k in ipairs({ "bands", "dots", "rings", "ticks", "tickLabels", "names", "missLabels", "bars", "why", "icons", "rowLines" }) do HideRest(NP.pool[k]) end
    UI.coachWords = total()          -- after the cards' bodies were cut to fit
    box:SetHeight(math.max(1, top))
    return y - top
end

-- "Why?" swaps the timeline for a card's sentences; again, or another card's, swaps back
function NP.ToggleWhy(key)
    NP.whyOpen = (NP.whyOpen ~= key) and key or nil
    if NS.Refresh then NS.Refresh() end
end
UI.NextPullWhy = NP.ToggleWhy

UI.focusDraws.OVERVIEW = DrawNextPull

-- Coach Summary's parts, for the other Focus screens (Stay Alive, task 8),
-- so every Focus screen is drawn, measured and checked the same way
UI.coachKit = { Label = CSLabel, Box = CSBox, Place = CSPlace, Words = CSWords, Cut = CSCut,
    Clock = CSClock, FollowLine = CSFollowLine, Height = CSHeight, Centre = CSCentre, FixCard = CSFixCard,
    DrawFix = CSDrawFix, SpellTip = CSSpellTip, Rich = NPRich, Link = NPLink, LabelFor = CSLabelFor, Tip = CSTip, Streak = CSStreak, IconFor = CSIconFor, Recent = CSRecent, CL = CL, SIZE = CS_SIZE, PAD = CS_PAD, TAB = CS_TAB }
