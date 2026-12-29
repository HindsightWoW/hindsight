-- Hindsight UI.lua
-- The window: you on the left, the best parses on the right, with the
-- differences called out. Two tabs - BUILD and ROTATION - because they
-- answer different questions and cramming both into one view buries the
-- one you came for.

local ADDON_NAME, NS = ...
local T = NS.T

-- No per-file version string. This said "3.1.0-merge" for months after
-- the MythicMirror merge it was named for, alongside a Core of 0.5.0 and
-- a Rotation of 1.0.0 - three numbers that always ship together and can
-- only ever disagree. The TOC version is the version.

-- WIDER BY EXACTLY THE SIDEBAR.
--
-- The tabs moved from a strip under the header to a rail down the left
-- side, which costs SIDEBAR_W of horizontal room. 1120 -> 1280 buys it
-- back precisely: content was 1120 - 32 = 1088 before, and is
-- 1280 - 160 - 32 = 1088 now. Every column fraction, card width and
-- wrap point below is computed from CONTENT_W, so none of them move.
-- 160 -> 200, and the window with it, so CONTENT_W is unchanged.
--
-- The tab icons pushed every label from x=14 to x=40, and two of the
-- five descriptions no longer fit: "Talents and choices" and "Options
-- and commands" ran past the rail's edge and printed over the panels.
-- Measured, not guessed - at 11px they need 115px and 121px of a rail
-- that had 114px left after the icon.
--
-- Widening the rail rather than shortening the words: the description
-- under each tab is what tells a new player what the tab is for, and
-- this addon is for people who do not already know.
local SIDEBAR_W = 200
-- 1420, was 1320. The Overview's right column is a third of the
-- content width, so at 1320 it came out at 354px and the things that
-- live there do not fit: "9 pulls  3:29 break  47% fighting" ran to
-- the panel edge, and RECENT PULLS had four columns in the space.
--
-- Widening the window rather than shrinking the text, for the same
-- reason the rail was widened: the right column is provenance - how
-- many pulls, which difficulty, how big the reference is - and
-- abbreviating it is abbreviating the evidence.
--
-- `/hind scale` still exists for smaller screens, and the window
-- fits-to-content vertically, so this costs width only when there is
-- width to spare.
local W, H = 1420, 830
-- Floor for the fit-to-content resize below. Low enough that a clean
-- night does not pad itself out, high enough that the header, tab strip
-- and a couple of rows never crowd each other.
local MIN_H = 320
-- [1.10.4] PANEL_GUTTER: a section box draws 14px outside its column, so the
-- content starts 14px in and the box's left border lands where the header
-- title starts, mirroring the right side (owner's screenshots, 11-27).
local PANEL_GUTTER = 14
local CONTENT_W = W - SIDEBAR_W - T.margin * 2 - PANEL_GUTTER

local Call = NS.Call   -- shared helper, defined in Theme.lua

-- The internal surface the UI files share. UI.lua was a single 6,000
-- line closure, which meant every tab shared every upvalue and no tab
-- could leave the file. The tab renderers now live in UI_*.lua files
-- that load after this one (the MM_* files already proved the shape),
-- and everything they draw with - the widget pools, the table
-- primitives, the content frame - is published on this table at the
-- end of this file. Internal, not API: nothing outside the UI files
-- should reach into it.
NS.UI = NS.UI or {}
local UI = NS.UI
-- Each UI_*.lua registers its renderer here under its tab name;
-- RefreshInner dispatches through it.
UI.draws = {}
-- Release 1, task 6: Focus's own screens register here (tasks 7 to 9).
-- A key with none draws its Deep dive screen, which is 1.10.4's.
UI.focusDraws = {}

-- (the diff cache lives in Core.lua now, next to the functions it
-- wraps and keyed on state rather than on the frame clock)

-- ============================================================
-- Shell
-- ============================================================

local f = CreateFrame("Frame", "HindsightFrame", UIParent)
f:SetSize(W, H)
f:SetPoint("CENTER")
f:SetMovable(true)
f:EnableMouse(true)
f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", function(s) s:StartMoving() end)
f:SetScript("OnDragStop", function(s) s:StopMovingOrSizing() s:SetUserPlaced(true) end)
f:SetClampedToScreen(true)
f:SetFrameStrata("HIGH")
f:Hide()
tinsert(UISpecialFrames, "HindsightFrame")
NS.Frame = f
-- Every label, sidebar and header included, takes the game's current
-- label font each time the window opens: a UI addon may change it after
-- the labels were made (release 1, task 1; Theme.lua, the typeface).
f:HookScript("OnShow", function()
    if T.ApplyLabelFont then T.ApplyLabelFont() end
    if T.WarmFonts then T.WarmFonts() end
end)
if T.WarmFonts then T.WarmFonts() end

-- 0.97, not 0.90: over a boss room the content area was visibly
-- transparent, which reads as unfinished rather than sleek. Analysis
-- text needs a solid floor.
local bg = T.Fill(f, T.bg, 1)            -- solid, as the look: nothing shows through
bg:SetAllPoints()
T.Border(f, T.border, 0.55)
T.Corners(f, T.border, 10, 1)   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral

-- a single violet edge rather than a title bar
local edge = T.Fill(f, T.border, 1, "BORDER")   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
edge:SetPoint("TOPLEFT")
edge:SetPoint("BOTTOMLEFT")
edge:SetWidth(3)

-- ---- the rail ------------------------------------------------------
--
-- Tabs down the left instead of across the top. The window is a
-- dashboard and a dashboard's navigation is a place, not a line of
-- text: a rail gives each tab a full row, room for a description
-- under its name, and an active state you can see from the far side of
-- the screen.
local sidebar = CreateFrame("Frame", nil, f)
sidebar:SetPoint("TOPLEFT", 3, 0)      -- clear of the violet edge
sidebar:SetPoint("BOTTOMLEFT", 3, 0)
sidebar:SetWidth(SIDEBAR_W - 3)
sidebar.hsTag = "rail"   -- a test can tell the rail from the screen beside it
-- solid, as the look (task 10c): the rail is the panel colour
sidebar.bg = T.Fill(sidebar, T.panel, 1)
sidebar.bg:SetAllPoints()
-- One hairline, not a border box: the rail is part of the window, not
-- a card floating inside it.
sidebar.rule = T.Fill(sidebar, T.border, 0.8, "ARTWORK")
sidebar.rule:SetPoint("TOPRIGHT")
sidebar.rule:SetPoint("BOTTOMRIGHT")
sidebar.rule:SetWidth(1)

-- the logo beside the wordmark (task 10); the word stands alone if the
-- file doesn't load. Task 10c: the look's 42 px logo and 19 px word, fitted
-- to this rail's width (LOOK.md, "What stays"): 32 px and 18 px, the word
-- centred on the logo.
local LOGO = 32
local titleLogo = T.Art(sidebar, "logo", "ARTWORK")
titleLogo:SetSize(LOGO, LOGO)
titleLogo:SetPoint("TOPLEFT", 14, -14)
NS.UI.titleLogo = titleLogo
local title = T.Label(sidebar, 18, T.text, "GameFontNormalHuge", "semibold")
title:SetPoint("LEFT", titleLogo, "RIGHT", 10, 0)
title:SetText("Hindsight")

-- the hairline under the wordmark is gone in the look; kept, hidden, so
-- LayoutHeader's measure still has somewhere to go
local titleRule = T.Fill(sidebar, T.border, 0.8, "ARTWORK")   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
titleRule:SetPoint("TOPLEFT", 14 + LOGO + 10, -T.pad - 24)
titleRule:SetSize(88, 2)
titleRule:Hide()

-- DEMO, SAID WHERE IT CANNOT SCROLL AWAY.
--
-- Demo mode replaces the pull, the deaths, the session and the pull
-- history with synthesised data, and Demo.lua's own header has claimed
-- since it was written that "the window shows a banner the whole time
-- so nobody can mistake it for their own pull". No such banner existed
-- anywhere in the UI. A player who ran /hind demo, alt-tabbed, and came
-- back was reading invented deaths on a tab that names their boss, with
-- nothing on screen to say so.
--
-- Two markers, because they fail differently. This one sits under the
-- wordmark and cannot scroll off; the banner below the header explains
-- what is fake and how to leave. A caption alone can be scrolled past,
-- and a tag alone does not tell a new user what to do about it.
--
-- Violet, not amber: amber is the data-caveat colour ("your reference
-- is spec-wide"), and those two statements must not look alike. This
-- one is not a caveat about the data, it is a statement that the data
-- is not yours.
-- WHAT THE ADDON IS FOR, under its name. The concept puts "Your
-- Performance Coach" here, and it earns the line: a player who opens
-- this for the first time sees a wordmark and five nouns, none of
-- which say that the thing in front of them compares their pull
-- against people who did it well. It is also the promise the rest of
-- the interface has to keep.
local tagline = T.Label(sidebar, T.type.micro, T.muted)
tagline:SetPoint("TOPLEFT", 14, -54)
tagline:SetText("Your performance coach")
tagline:Hide()                            -- the look has no tagline (LOOK.md)

local demoTag = T.Label(sidebar, T.type.micro, T.text2, nil, "semibold")   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
demoTag:SetPoint("TOPLEFT", 16, -52)
demoTag:SetText("DEMO DATA")
demoTag:Hide()
NS.UI.demoTag = demoTag

-- The header used to hardcode "the wordmark runs ~140px", which was true
-- of an eight-letter name and false the moment it changed. Measure it
-- instead: the separator and the context column follow the actual text.
local headSep = T.Fill(f, T.border, 0.8, "ARTWORK")
headSep:SetSize(1, 32)

-- VIOLET, not cyan. The hero tree is the addon's identity line and
-- violet is the identity colour - the rail, the wordmark rule, the
-- section ticks. Cyan was doing this job alongside six others (menu
-- headings, slash commands, info notices, the frost school, timeline
-- segments, and until today the reference's own numbers), which is
-- how a reader ends up unable to tell what any of them mean.
-- 1.10.3: bright text. Violet is controls only (ruling 009, section 8).
-- Task 10c: the look's 18 px spec line over a 13 px context line (Main.html),
-- in the 60 px header that stays (LOOK.md, "What stays").
local specLabel = T.Label(f, 18, T.text, "GameFontNormalLarge", "semibold")
local subtitle = T.Label(f, T.type.label, T.muted)
-- Focus's cards start PANEL_GUTTER further in than Deep dive's panel
-- borders; the header's text lines up with whichever is showing
local HEAD_TOP, SUB_TOP = -10, -34

local function LayoutHeader()
    -- The wordmark lives in the rail now, so the identity block no
    -- longer has to measure it and dodge - it starts at a fixed x, the
    -- same one the content below uses. The separator that used to
    -- divide wordmark from identity has nothing left to divide; the
    -- rail's own hairline does that job.
    local w = (title.GetStringWidth and title:GetStringWidth()) or 0
    if w < 60 then w = 118 end
    headSep:Hide()
    local x = SIDEBAR_W + T.margin + PANEL_GUTTER   -- both views start at the same edge now
    specLabel:ClearAllPoints()
    specLabel:SetPoint("TOPLEFT", x, HEAD_TOP)
    subtitle:ClearAllPoints()
    subtitle:SetPoint("TOPLEFT", x, SUB_TOP)
    titleRule:SetWidth(math.max(40, w * 0.72))
end
LayoutHeader()
NS.LayoutHeader = LayoutHeader

-- FOCUS'S HEADER (release 1; SPEC-2.0, "The screens"): the spec above,
-- then "<boss> · <difficulty> · compared with <who>", and a short warning
-- when the data is old. The sample size and the data's date are in this
-- tooltip, over both lines. Deep dive keeps its 1.10.4 line, with no tooltip.
-- its own line, 12 px (Focus's smallest text), where Deep dive's 11 px
-- subtitle sits; the subtitle is hidden in Focus
local focusSub = T.Label(f, 13, T.muted)
focusSub:SetPoint("TOPLEFT", subtitle, "TOPLEFT", 0, 0)
focusSub:SetWordWrap(false)
focusSub:Hide()
local headTip = CreateFrame("Frame", nil, f)
headTip:SetPoint("TOPLEFT", specLabel, "TOPLEFT", 0, 0)
headTip:SetHeight(40)
headTip:EnableMouse(true)
headTip:SetScript("OnEnter", function(s)
    if not (GameTooltip and s.tip) then return end
    T.TipOwner(s, "ANCHOR_BOTTOMLEFT")
    for i, line in ipairs(s.tip) do
        if i == 1 then GameTooltip:SetText(line, 1, 1, 1) else GameTooltip:AddLine(line, nil, nil, nil, true) end
    end
    GameTooltip:Show()
end)
headTip:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
headTip:Hide()
NS.UI.header = { spec = specLabel, sub = subtitle, focus = focusSub, tip = headTip }

-- "12.1.5" -> { 12, 1, 5 }
local function PatchNums(s)
    local a, b, c = tostring(s or ""):match("^(%d+)%.(%d+)%.?(%d*)")
    if not a then return nil end
    return { tonumber(a), tonumber(b), tonumber(c) or 0 }
end
-- The patch the top players' logs come from: the boss's own (__logsPatch),
-- else the data's, else the client build its talents were read from.
function NS.DataPatch()
    -- Heroic's own meta and boss header on a Heroic pull (task 9c)
    local meta, _, hset = (NS.ActiveMeta or function() return NS.ReferenceMeta or {} end)()
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    local by = NS.Reference and NS.Reference.__byEncounter
    local hdr = hset or (sel and by and by[sel.id])
    local lp = (type(hdr) == "table" and hdr.__logsPatch) or meta.logsPatch
    if lp ~= nil then return tostring(lp) end
    return tostring(meta.traitBuild or ""):match("^(%d+%.%d+%.?%d*)")
end
NS.DATA_OLD_DAYS = 30
-- The header's short warning, or nil: data over 30 days old, or from a
-- patch older than the game's.
function NS.DataWarning()
    local age = NS.DataAgeDays and NS.DataAgeDays()
    local old = age and age > NS.DATA_OLD_DAYS
    local patch = NS.DataPatch()
    local dp = PatchNums(patch)
    local okV, ver = pcall(GetBuildInfo)
    local cp = okV and PatchNums(ver) or nil
    local older = false
    if dp and cp then
        for i = 1, 3 do
            if cp[i] ~= dp[i] then older = cp[i] > dp[i]; break end
        end
    end
    if old and older then return string.format("Data is %d days old, from patch %s", age, patch) end
    if old then return string.format("Data is %d days old", age) end
    if older then return "Data is from an older patch, " .. patch end
    return nil
end

-- Encounter picker. The comparison is only honest against the fight the
-- data came from, so this belongs in the header, not a caveat at the end.
-- One rail: dropdown, settings, close - evenly spaced on the 8px grid
-- and sharing a baseline. These drifted apart because each was anchored
-- by eye against a different token, leaving 20px / 4px gaps and the
-- dropdown sitting 4px lower than the two buttons.
-- Task 10c (LOOK.md; Main.html): picker, Focus switch and close, rounded,
-- right to left with 12 px between them. The look's 44 px controls in an
-- 84 px header become 36 px in this 60 px one, centred in it.
local HDR_BTN = 36
local HDR_Y = -12
local HDR_GAP = 12

-- the close button: a rounded square with the look's cross; the game's
-- own stop glyph if that file doesn't load
local close = CreateFrame("Button", nil, f)
close:SetSize(HDR_BTN, HDR_BTN)
close:SetPoint("TOPRIGHT", -T.margin, HDR_Y)
close.round = T.Round(close, "round10", T.panel, T.border)
close.glyph = T.Art(close, "close", "ARTWORK")
if not close.glyph.__loaded then
    close.glyph:SetTexture("Interface\\Buttons\\UI-StopButton")
    close.glyph:SetDesaturated(true)
end
close.glyph:SetSize(16, 16)
close.glyph:SetPoint("CENTER")
close.glyph:SetVertexColor(T.text2[1], T.text2[2], T.text2[3], 1)
close:SetScript("OnEnter", function(s)
    s.round:Paint(T.card, T.border)
    s.glyph:SetVertexColor(T.text[1], T.text[2], T.text[3], 1)
end)
close:SetScript("OnLeave", function(s)
    s.round:Paint(T.panel, T.border)
    s.glyph:SetVertexColor(T.text2[1], T.text2[2], T.text2[3], 1)
end)
close:SetScript("OnClick", function() f:Hide() end)
UI.closeButton = close

-- the Focus / Deep dive switch sits in a rounded box of its own, left of
-- close; its two buttons are made below, with the view mode
local viewBox = CreateFrame("Frame", nil, f)
viewBox:SetSize(160, HDR_BTN)
viewBox:SetPoint("RIGHT", close, "LEFT", -HDR_GAP, 0)
viewBox.round = T.Round(viewBox, "round10", T.panel, T.border)
UI.viewBox = viewBox

local dropdown = CreateFrame("Button", nil, f)
dropdown:SetSize(220, HDR_BTN)
dropdown:SetPoint("RIGHT", viewBox, "LEFT", -HDR_GAP, 0)
dropdown.round = T.Round(dropdown, "round10", T.panel, T.border)
UI.dropdown = dropdown
dropdown.txt = T.Label(dropdown, 15, T.text)
-- BOUNDED ON BOTH SIDES, so a long encounter name cannot run under
-- the arrow. Anchored only on the left, the label grew to whatever
-- the name needed and the last characters of something like
-- "Broodtwister Ovi'nax" sat beneath the chevron - which reads as a
-- rendering fault rather than as a name that did not fit.
--
-- Clipped rather than wrapped: a selector that grows to two lines
-- changes the header height, and the header is the one row on the
-- screen that must never move.
dropdown.txt:SetPoint("LEFT", 14, 0)
dropdown.txt:SetPoint("RIGHT", -36, 0)
dropdown.txt:SetWordWrap(false)
dropdown.txt:SetJustifyH("LEFT")
-- the look's chevron; the "»" glyph below if its file doesn't load
dropdown.chevron = T.Art(dropdown, "chevron", "ARTWORK")
dropdown.chevron:SetSize(16, 16)
dropdown.chevron:SetPoint("RIGHT", -12, 0)
dropdown.chevron:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1)
dropdown.chevron:SetShown(dropdown.chevron.__loaded)
dropdown.arrow = T.Label(dropdown, T.type.micro, T.muted)
dropdown.arrow:SetPoint("RIGHT", -12, 0)
dropdown.arrow:SetShown(not dropdown.chevron.__loaded)
-- Latin-1 only: the game font does not render the
-- Geometric Shapes block, so U+25BE came out as an empty
-- box beside the encounter name and read as a broken
-- control rather than a dropdown cue.
dropdown.arrow:SetText("\194\187")

local menu = CreateFrame("Frame", nil, f)
menu:SetFrameStrata("DIALOG")
menu:Hide()
menu.bg = T.Fill(menu, T.card, 0.98)
menu.bg:SetAllPoints()
-- neutral outline: violet belongs to the SELECTED entry inside the
-- menu, not to the whole popup, which made it read like a warning
T.Border(menu, T.border, 0.9)
menu.items = {}

local function CloseMenu() menu:Hide() end

dropdown:SetScript("OnClick", function()
    if menu:IsShown() then CloseMenu() return end
    local list = NS.Encounters and NS.Encounters() or {}
    for _, it in ipairs(menu.items) do it:Hide() end
    for _, hd in pairs(menu.heads or {}) do hd:Hide() end
    local h = 6
    local lastZone
    for i, e in ipairs(list) do
        -- a heading whenever the instance changes
        if e.zone and e.zone ~= lastZone then
            lastZone = e.zone
            menu.heads = menu.heads or {}
            local hd = menu.heads[i]
            if not hd then
                hd = T.Label(menu, T.type.tiny, T.muted)   -- a heading, like every other one
                menu.heads[i] = hd
            end
            hd:ClearAllPoints()
            hd:SetPoint("TOPLEFT", 8, -h + 2)
            hd:SetText(string.upper(e.zone))
            hd:Show()
            h = h + 16
        end
        local it = menu.items[i]
        if not it then
            it = CreateFrame("Button", nil, menu)
            it:SetHeight(22)
            it.txt = T.Label(it, T.type.label, T.text2)
            it.txt:SetPoint("LEFT", 8, 0)
            it.hl = T.Fill(it, T.violet, 0.18, "BACKGROUND")
            it.hl:SetAllPoints()
            it.hl:Hide()
            it:SetScript("OnEnter", function(s) s.hl:Show() end)
            it:SetScript("OnLeave", function(s) s.hl:Hide() end)
            menu.items[i] = it
        end
        it:SetPoint("TOPLEFT", 1, -h + 3)
        it:SetPoint("TOPRIGHT", -1, -h + 3)
        it.txt:SetText("   " .. e.name)
        it:SetScript("OnClick", function()
            CloseMenu()
            if NS.SetEncounter then NS.SetEncounter(e.id) end
        end)
        it:Show()
        h = h + 22
    end
    menu:ClearAllPoints()
    menu:SetPoint("TOPLEFT", dropdown, "BOTTOMLEFT", 0, -2)
    menu:SetSize(dropdown:GetWidth(), h)
    menu:Show()
end)
dropdown:SetScript("OnEnter", function(s) s.round:Paint(T.card, T.border) end)
dropdown:SetScript("OnLeave", function(s) s.round:Paint(T.panel, T.border) end)
f:SetScript("OnHide", CloseMenu)
-- A closed window starts its height afresh next time (session high-water
-- mark, RefreshInner). Hooked, not set: CloseMenu still runs.
f:HookScript("OnHide", function() f.hsHigh = nil end)

-- THE GEAR IS GONE (task 10c): the look's header has the picker, the
-- switch and close, and Settings is the sidebar's last row.

-- ---- Focus / Deep dive (release 1, task 6) ------------------------
-- One switch in the header, saved per character (HindsightCharDB.view).
-- Focus is the default. Deep dive is 1.10.4's screens, unchanged.
function NS.ViewMode()
    local v = HindsightCharDB and HindsightCharDB.view
    return (v == "deep") and "deep" or "focus"
end
local viewSeg = {}
-- the lit side: a rounded block (#2B2F45) and bright text; the other side
-- is the box's own colour, in secondary text (task 10c, Main.html)
local function PaintView()
    local mode = NS.ViewMode()
    for m, b in pairs(viewSeg) do
        local on = (m == mode)
        b.round:Paint(on and T.look.segOn or nil, nil)
        b.txt:SetTextColor(unpack(on and T.text or T.text2))
    end
    if NS.LayoutHeader then NS.LayoutHeader() end
end
NS.PaintView = PaintView
function NS.SetViewMode(m)
    if m ~= "deep" then m = "focus" end
    HindsightCharDB = HindsightCharDB or {}
    HindsightCharDB.view = m
    PaintView()
    NS._resetScroll = true
    if NS.Refresh then NS.Refresh() end
end
do
    -- Focus first, as the look; 4 px inside the box and between the two,
    -- each 16 px either side of its word
    local SEG_H, SEG_PAD = HDR_BTN - 8, 4
    local x = SEG_PAD
    for _, seg in ipairs({ { "focus", "Focus" }, { "deep", "Deep dive" } }) do
        local m = seg[1]
        -- parented to the window, drawn over the box
        local b = CreateFrame("Button", nil, f)
        b:SetFrameLevel((viewBox:GetFrameLevel() or 1) + 1)
        b.round = T.Round(b, "round8", T.look.segOn, nil)
        b.txt = T.Label(b, 13, T.text2)
        b.txt:SetPoint("CENTER")
        b.txt:SetJustifyH("CENTER")
        b.txt:SetText(seg[2])
        local w = math.max(T.TextWidth(b.txt, seg[2], 13), T.SafeWidth(seg[2], 13)) + 32
        b:SetSize(w, SEG_H)
        b:SetPoint("TOPLEFT", viewBox, "TOPLEFT", x, -SEG_PAD)
        x = x + w + SEG_PAD
        b:SetScript("OnClick", function() CloseMenu(); NS.SetViewMode(m) end)
        b:SetScript("OnEnter", function(s)
            if NS.ViewMode() ~= m then s.txt:SetTextColor(unpack(T.text)) end
        end)
        b:SetScript("OnLeave", function() PaintView() end)
        viewSeg[m] = b
    end
    viewBox:SetWidth(x)
    UI.viewSeg = viewSeg
    PaintView()
    f:HookScript("OnShow", PaintView)
end

-- (the close button is made with the header's other controls, above)

-- ---- tabs ----------------------------------------------------------
-- BUILD / ROTATION / DEATHS were implementation categories. Players ask
-- "how am I doing", "what should I change", "what did I do", "why did I
-- die" - so the overview leads and the rest are named for the question
-- they answer.
local TABS = { "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }
NS.activeTab = "BUILD"
local tabButtons = {}

-- The talent the reader last clicked in a difference list. The lists
-- name a talent; the tree shows where it sits; nothing connected the
-- two, so the reader matched an icon by eye across sixty nodes. One
-- shared value turns two panels into one screen.
--
-- A field on UI rather than a local: three files touch it now - the
-- tab bar clears it, Build toggles it, Overview's jump rows set it,
-- and the tree in this file reads it.
UI.focusTalent = nil


-- Published so the header gear can reach it; it is declared below the
-- header and Lua would otherwise see nil at the point the handler runs.
local function SetTab(name)
    -- Leaving BUILD drops the highlight. A ring still lit on a talent
    -- the reader clicked three tabs ago is a state they did not ask to
    -- keep and have no obvious way to clear.
    if name ~= "BUILD" then UI.focusTalent = nil end
    NS.activeTab = name
    -- A new tab starts at the top. Read by the layout pass, because
    -- the scroll frame is created further down this file and is not in
    -- scope here.
    NS._resetScroll = true
    for n, b in pairs(tabButtons) do
        -- a row is lit for every key it covers (Quick Wins: EXECUTION
        -- and BUILD); a sub-row only for its own key
        local on = b.covers and b.covers[name] or (n == name)
        if UI.PaintRail then UI.PaintRail(b, on) end
    end
    NS.Refresh()
end
NS.SetTab = SetTab
-- a tab's Deep dive page, scrolled to one section (owner, Dec 28: the #1
-- fix card's "See the timeline" opens Casting's cooldown section). key: a
-- UI.DD_Q name, "cooldowns"
function UI.OpenSection(tab, key)
    if NS.SetViewMode then NS.SetViewMode("deep") end
    NS._scrollToSection = UI.DD_Q and UI.DD_Q[key] or nil
    SetTab(tab)
end


-- What each tab is for, in the reader's words rather than ours. A rail
-- has room for this and a text strip did not, which is most of why the
-- rail is worth the horizontal space: "EXECUTION" alone does not tell a
-- new player whether their rotation lives there.
-- 1.10.3 (B10): the mock-up's sub-labels. Each says what the tab holds
-- in the player's words.
-- Release 1, task 6: the spec's four tabs (docs/coach/SPEC-2.0.md, "The
-- screens"), each with the question it answers. The internal keys stay,
-- because slash commands, saved folds and tests use them: Quick Wins is
-- EXECUTION and BUILD, with a sub-row for each.
local TAB_SUB = {
    OVERVIEW  = "What to work on next",
    BUILD     = "Talents",
    EXECUTION = "Casts and talents",
    SURVIVAL  = "Why you keep dying",
    SETTINGS  = "Options",
}
local RAIL = {
    { key = "OVERVIEW",  label = "Coach Summary" },
    { key = "EXECUTION", label = "Quick Wins", covers = { EXECUTION = true, BUILD = true },
      subs = { { key = "EXECUTION", label = "Casting" }, { key = "BUILD", label = "Talents" } } },
    { key = "SURVIVAL",  label = "Stay Alive" },
    { key = "SETTINGS",  label = "Settings" },
}
UI.TABS, UI.TAB_SUB, UI.RAIL = TABS, TAB_SUB, RAIL

-- THE ROWS (task 10c; LOOK.md, Main.html). The look's 58 px rows in a
-- 232 px rail become 52 px rows in this 200 px one, 4 px apart, with
-- 28 px icon tiles (LOOK.md, "What stays"). The lit row is a rounded card
-- with a border; its tile takes the tab's colour: amber Coach Summary, blue
-- Quick Wins, coral Stay Alive, grey Settings. The rest rest on the rail,
-- their tiles grey, their icons muted. Titles 15 px; the descriptions stay
-- 11 px, which is what fits beside a tile in this width (measured in
-- 1.10.3: "What to press or change" needs about 121 px at 11 px).
local TAB_H, TAB_GAP, TAB_TOP, SUB_H = 54, 4, 78, 22
local ROW_X, ROW_W = 8, SIDEBAR_W - 3 - 16
local TILE, TILE_X, TEXT_X = 28, 10, 48
local RAIL_ICONS = { OVERVIEW = "target", EXECUTION = "bolt", SURVIVAL = "shield", SETTINGS = "gear" }
local RAIL_TINT = {
    OVERVIEW  = { T.gold,  T.look.tileAmber },
    EXECUTION = { T.blue,  T.look.tileBlue },
    SURVIVAL  = { T.coral, T.look.tileCoral },
    SETTINGS  = { T.text,  T.look.tileGrey },
}
UI.RAIL_ICONS, UI.RAIL_TINT = RAIL_ICONS, RAIL_TINT

-- one row's look, lit or not (SetTab, and hover)
function UI.PaintRail(b, on, hover)
    b.lit = on and true or false
    if b.isSub then
        b.txt:SetTextColor(unpack(on and T.text or (hover and T.text2 or T.muted)))
        b.underline:SetShown(on and true or false)
        return
    end
    if on then
        b.active:Paint(T.card, T.border)
    elseif hover then
        b.active:Paint(T.card, nil, 0.6)
    else
        b.active:Paint(nil, nil)
    end
    b.txt:SetTextColor(unpack((on or hover) and T.text or T.text2))
    b.sub:SetTextColor(unpack(T.muted))
    local tint = RAIL_TINT[b.key] or RAIL_TINT.SETTINGS
    if on then
        b.tile:Set(RAIL_ICONS[b.key], tint[1], tint[2])
    else
        b.tile:Set(RAIL_ICONS[b.key], T.muted, T.look.barEmpty)
    end
end

for _, row in ipairs(RAIL) do
    local name = row.key
    local b = CreateFrame("Button", nil, sidebar)
    b:SetSize(ROW_W, TAB_H)
    b.key = name
    b.covers = row.covers or { [name] = true }
    b.active = T.Round(b, "round8", T.card, T.border)
    b.tile = T.Tile(b, TILE, RAIL_ICONS[name] or "target")
    b.tile:SetPoint("LEFT", b, "LEFT", TILE_X, 0)
    -- the tab's icon (task 10), on its tile now
    b.icon = b.tile.glyph
    b.txt = T.Label(b, 15, T.text2, nil, "semibold")
    b.txt:SetPoint("BOTTOMLEFT", b, "LEFT", TEXT_X, 0)
    b.txt:SetText(row.label)
    b.sub = T.Label(b, 12, T.muted)
    b.sub:SetPoint("TOPLEFT", b, "LEFT", TEXT_X, -2)
    -- 10d: inside the tile, on one line, whatever the font. Measured with
    -- the real files at 12 px, "What to work on next" is 121 px in Outfit
    -- and 113 in Arial, in 127; a wider UI font ends in "..." rather than
    -- running past the tile's edge
    b.sub:SetWidth(ROW_W - TEXT_X - 6)
    if b.sub.SetWordWrap then b.sub:SetWordWrap(false) end
    b.sub:SetText(TAB_SUB[name] or "")
    b:SetScript("OnClick", function()
        -- Quick Wins keeps whichever of its two the reader was on
        if not (b.covers[NS.activeTab]) then SetTab(name) end
    end)
    b:SetScript("OnEnter", function(s)
        if not s.covers[NS.activeTab] then UI.PaintRail(s, false, true) end
    end)
    b:SetScript("OnLeave", function(s)
        UI.PaintRail(s, s.covers[NS.activeTab] and true or false)
    end)
    UI.PaintRail(b, false)
    tabButtons["row:" .. name] = b
    -- sub-rows (Deep dive): one per internal key the row covers, their
    -- words under the row's title, a short bar in the row's colour when lit
    for _, sr in ipairs(row.subs or {}) do
        local sb = CreateFrame("Button", nil, sidebar)
        sb:SetSize(ROW_W, SUB_H)
        sb.isSub = true
        sb.key = sr.key
        sb.underline = T.Fill(sb, (RAIL_TINT[name] or RAIL_TINT.SETTINGS)[1], 1, "ARTWORK")
        sb.underline:SetPoint("TOPLEFT", TEXT_X - 10, -6)
        sb.underline:SetPoint("BOTTOMLEFT", TEXT_X - 10, 6)
        sb.underline:SetWidth(2)
        sb.txt = T.Label(sb, T.type.label, T.muted)
        sb.txt:SetPoint("LEFT", TEXT_X, 0)
        sb.txt:SetText(sr.label)
        local key = sr.key
        sb:SetScript("OnClick", function() SetTab(key) end)
        sb:SetScript("OnEnter", function(s)
            if NS.activeTab ~= key then UI.PaintRail(s, false, true) end
        end)
        sb:SetScript("OnLeave", function(s) UI.PaintRail(s, NS.activeTab == key) end)
        sb.covers = { [key] = true }
        UI.PaintRail(sb, false)
        tabButtons["sub:" .. key] = sb
    end
end
UI.tabButtons = tabButtons

-- Release 1, task 9: in Focus, Quick Wins is one screen for casting and
-- talents, so its Casting and Talents sub-rows show only in Deep dive and
-- the rows below close up. The keys stay: SetTab("BUILD") and the old
-- slash commands still work, and open Quick Wins in Focus.
-- Task 10c: Settings sits at the foot of the rail, as the look, when the
-- window is tall enough; on a short window it follows the others.
local function LayoutRail()
    local deep = NS.ViewMode() == "deep"
    local y = TAB_TOP
    for _, row in ipairs(RAIL) do
        local b = tabButtons["row:" .. row.key]
        if b then
            local at = y
            if row.key == "SETTINGS" then
                local h = f:GetHeight() or H
                at = math.max(y + 12, h - T.margin - TAB_H)
            end
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", ROW_X, -at)
            b.railY = at
            y = at + TAB_H + TAB_GAP
        end
        for _, sr in ipairs(row.subs or {}) do
            local sb = tabButtons["sub:" .. sr.key]
            if sb then
                if deep then
                    sb:ClearAllPoints()
                    sb:SetPoint("TOPLEFT", ROW_X, -(y - TAB_GAP))
                    sb.railY = y - TAB_GAP
                    y = y + SUB_H
                    sb:Show()
                else
                    sb:Hide()
                end
            end
        end
    end
end
NS.LayoutRail = LayoutRail
LayoutRail()
f:HookScript("OnSizeChanged", function() LayoutRail() end)

-- The rule under the header now starts where the rail ends, because it
-- separates the header from the content and the rail is neither.
local tabRule = T.Fill(f, T.border, 1, "ARTWORK")
tabRule:SetPoint("TOPLEFT", SIDEBAR_W, -60)     -- task 10c: edge to edge, as the look
tabRule:SetPoint("TOPRIGHT", -1, -60)
tabRule:SetHeight(1)

-- ---- scrollable content -------------------------------------------
local scroll = CreateFrame("ScrollFrame", "HindsightScroll", f)
-- [1.10.4] ROOM FOR THE PANELS' LEFT BORDER.
--
-- SectionPanel draws its box 14px outside the column, and the left
-- column starts at x=0 - the scroll frame's own edge, which clips. So
-- every full-width or left-column box lost its left border (owner's
-- screenshots, 11-27). The scroll frame starts 1px left of the title and
-- the content sits PANEL_PAD inside it, so a box's border meets the title, on a holder that is
-- the real scroll child: nothing that positions against `content`
-- moves, and the clip line is now left of the borders.
local PANEL_PAD = 1 + PANEL_GUTTER
scroll:SetPoint("TOPLEFT", SIDEBAR_W + T.margin - 1, -72)
scroll:SetPoint("BOTTOMRIGHT", -T.margin, T.margin)
local holder = CreateFrame("Frame", nil, scroll)
holder:SetSize(CONTENT_W + PANEL_PAD, 1)
scroll:SetScrollChild(holder)
holder:Show()
local content = CreateFrame("Frame", nil, holder)
content:SetPoint("TOPLEFT", holder, "TOPLEFT", PANEL_PAD, 0)
content:SetSize(CONTENT_W, 1)
content:Show()
scroll:EnableMouseWheel(true)
scroll:SetScript("OnMouseWheel", function(s, d)
    local cur = s:GetVerticalScroll()
    local maxs = math.max(0, content:GetHeight() - s:GetHeight())
    s:SetVerticalScroll(math.max(0, math.min(maxs, cur - d * 40)))
end)

-- ============================================================
-- Widget pools
-- ============================================================

local pool = { rows = {}, tiles = {}, headers = {}, bars = {}, trees = {} }
local used = { rows = 0, tiles = 0, headers = 0, bars = 0, trees = 0 }

local function Reset()
    for kind, list in pairs(pool) do
        for _, w in ipairs(list) do
            w:Hide()
            -- A pooled bar that was the casting strip carries its gap
            -- segments as children; reused as a cast-row bar it would
            -- show the previous tab's red and grey marks across the row
            -- (found when a raid pull followed a key). Cleared here, like
            -- the row cells below.
            if w.spans then
                for _, sp in ipairs(w.spans) do sp:Hide() end
            end
            -- Belt as well as braces: hiding the row hides its cells on
            -- a live client, but a row that is re-shown before Cells or
            -- TakeRow runs would otherwise flash the previous tab's
            -- text. Clearing here means no path can leak it.
            if w.cells then
                for i = 1, #w.cells do w.cells[i]:SetText("") end
            end
        end
        used[kind] = 0
    end
    for _, d in ipairs(content.divs or {}) do d:Hide() end
    content.__divN = 0
    for _, d in ipairs(content.cdivs or {}) do d:Hide() end
    content.__cdivN = 0
    for _, pn in ipairs(content.panels or {}) do
        pn.bg:Hide()
        for _, e in ipairs(pn.edges) do e:Hide() end
    end
    content.__panelN = 0
    -- THE TIMELINE OWNS WIDGETS TOO, AND THEY WERE NOT ON THIS LIST.
    --
    -- Every other thing drawn into `content` is either a pooled row or
    -- a divider/panel, and Reset hides all of those. The pull timeline
    -- builds its checkboxes and tick marks directly on `content` and
    -- showed them itself, so nothing ever took them down: once a pull
    -- with cast data had been drawn, its ticks stayed on screen at
    -- their last anchor for the rest of the session, on every tab.
    --
    -- Live screenshots showed the cast and mechanic strips ruled
    -- straight across the talent tree, the casts-per-minute table, the
    -- death breakdown and the COMMANDS panel - while the Overview's own
    -- PULL TIMELINE section, four hundred pixels lower, correctly said
    -- "nothing recorded for this pull". The strip on screen belonged to
    -- a pull the reader was no longer looking at.
    --
    -- Hidden here rather than by DrawTimeline's early return, because
    -- there are three ways to leave that function without drawing and
    -- the next one added would leak again. Reset is where "nothing from
    -- the last draw survives" is enforced for everything else.
    for _, hs in ipairs(content.hstripes or {}) do hs:Hide() end
    content.__hstripeN = 0
    for _, cb in ipairs(content.tlBoxes or {}) do cb:Hide() end
    for _, tk in ipairs(content.tlTicks or {}) do tk:Hide() end
    -- The mechanic hover areas belong here for the reason written
    -- above. DrawTimeline hides its own leftovers within a draw, which
    -- covers a pull with fewer mechanics than the last one - but a tab
    -- that never draws the timeline never runs that loop, so nine
    -- invisible buttons sat over SETTINGS still describing a mechanic
    -- from a pull two tabs ago. harness_render caught it.
    for _, hh in ipairs(content.tlHots or {}) do hh:Hide() end
end

-- COLUMNS.
--
-- Everything on a tab stacked full width down one y cursor, which is
-- why the Overview reads as a long scroll rather than a dashboard: the
-- findings and the pull history are equally wide, so neither dominates
-- and the eye has no starting point.
--
-- `col` is optional and defaults to the full width, so all 88 existing
-- call sites keep behaving exactly as before. A caller that wants two
-- columns runs its own y cursor for each and takes the lower of the two
-- when they rejoin.
--
-- x and w rather than a grid object: the layout is two columns, once,
-- on one tab. A general grid would be more machinery than the problem
-- has.
--
-- A PANEL'S EDGE IS THE COLUMN'S EDGE, as in Focus. Panels used to reach
-- 14 px left of the rows they hold, so on the left side they, the lead
-- card, the folds and the headings had two edges. A column at the content's
-- left edge now starts its rows 14 px in, and its panel at 0.
local INSET = 14
local function ColX(col) local x = (col and col.x) or 0; return x < INSET and INSET or x end
local function ColW(col)
    local x, w = (col and col.x) or 0, (col and col.w) or CONTENT_W
    return x < INSET and (w - (INSET - x)) or w
end

-- ---- section panels -------------------------------------------------
--
-- Every section drew straight onto the tab background, so a reader had
-- nothing but a header tick and some whitespace to tell where one ended
-- and the next began - the whole Overview read as one long column of
-- rows. The concept groups each area onto its own tile, and that is the
-- entire difference between a list and a dashboard.
--
-- A texture on `content` at BACKGROUND, not a frame: rows are child
-- frames, so anything drawn on the parent's background layer is behind
-- all of them without touching frame levels or draw order.
--
-- Called AFTER a section is drawn, because the panel has to know where
-- the section ended - which is the y cursor, and nothing else knows it.
local function SectionPanel(yTop, yBot, col)
    -- A MISSING PANEL IS NOT WORTH A BLANK TAB.
    --
    -- Every caller pairs a `local topX = y` with a close further down,
    -- and a branch that skips the declaration - or a close that ends up
    -- outside the block that declared it - hands this function nil and
    -- takes the whole draw with it. That is what happened: the Survival
    -- tab rendered three tiles and then stopped, with the rest of the
    -- panel simply absent.
    --
    -- Drawing no background is a cosmetic loss. Erroring mid-draw loses
    -- everything below it, so the guard is worth more than the tile.
    if type(yTop) ~= "number" or type(yBot) ~= "number" then return end
    content.panels = content.panels or {}
    content.__panelN = (content.__panelN or 0) + 1
    local pn = content.panels[content.__panelN]
    if not pn then
        -- Fill plus four hairlines, all at BACKGROUND. The area cards
        -- get their edge from T.Border, which needs a frame - and a
        -- frame child of `content` sits at the same level as the rows
        -- and would cover them. Textures on the parent's background
        -- layer are behind everything without touching draw order, so
        -- the border is drawn rather than borrowed.
        -- T.card at full strength, not T.panel at a third.
        --
        -- T.panel is #12151C against a #090A0E window - four points of
        -- luminance, then multiplied by 0.38, which on most monitors is
        -- no tile at all. The area cards at the top of this tab use
        -- T.card, and they are the thing these are meant to match.
        -- rounded, as Focus's panels, where the client can slice; the
        -- flat fill and hairlines otherwise
        local a, b = T.RoundPatch(content, "round10", T.panel, T.border)
        if a then
            pn = { bg = a, edges = { b }, rounded = true }
        else
            pn = { bg = T.Fill(content, T.panel, 1, "BACKGROUND"), edges = {} }
            for i = 1, 4 do
                pn.edges[i] = T.Fill(content, T.border, 0.8, "BACKGROUND")
            end
        end
        content.panels[content.__panelN] = pn
    end
    -- 14, not 8. A row's icon tile sits at the column's left edge, so
    -- an 8px inset put a 20px icon seven pixels from the border - close
    -- enough to read as hanging off the panel. The gutter above is
    -- widened to match, or two 14px insets meet in the middle again.
    local x, w = ColX(col) - 14, ColW(col) + 28
    -- CLAMPED TO THE CONTENT, or the right-hand border is not there.
    --
    -- The 28px of inset splits 14 either side, so a column flush with
    -- the right of the content pushes its panel 14px past it: the right
    -- edge landed within a few pixels of the window frame and read as a
    -- panel with three sides. It has been that way since the inset was
    -- widened; the wider window only made it obvious.
    --
    -- Clamping the width rather than narrowing the column, because the
    -- ROWS should still use the full column - it is only the border
    -- that has to stay inside.
    if x + w > CONTENT_W then w = CONTENT_W - x end
    local h = math.max(1, (yTop - yBot)) + 14
    local top = yTop + 8
    pn.bg:ClearAllPoints()
    pn.bg:SetPoint("TOPLEFT", x, top)
    pn.bg:SetSize(w, h)
    pn.bg:Show()
    -- top, bottom, left, right
    local e = pn.edges
    if pn.rounded then
        e[1]:ClearAllPoints()
        e[1]:SetPoint("TOPLEFT", x, top)
        e[1]:SetSize(w, h)
        e[1]:Show()
        return pn
    end
    e[1]:ClearAllPoints(); e[1]:SetPoint("TOPLEFT", x, top)
    e[1]:SetSize(w, 1); e[1]:Show()
    e[2]:ClearAllPoints(); e[2]:SetPoint("TOPLEFT", x, top - h + 1)
    e[2]:SetSize(w, 1); e[2]:Show()
    e[3]:ClearAllPoints(); e[3]:SetPoint("TOPLEFT", x, top)
    e[3]:SetSize(1, h); e[3]:Show()
    e[4]:ClearAllPoints(); e[4]:SetPoint("TOPLEFT", x + w - 1, top)
    e[4]:SetSize(1, h); e[4]:Show()
    return pn
end


-- A hairline between rows. Same background-layer trick as the panels:
-- a table needs its rows separated by something, and whitespace alone
-- stops working the moment a row wraps to two lines - which these do.
-- How far a full-width table stops short of its own panel border.
-- SectionPanel insets 14px either side of a column, so a full-width
-- panel's right border lands exactly at CONTENT_W - which is also
-- where the last column ends. Every right-aligned value in the addon
-- therefore sat ON the border: "25 of 25" on BUILD, "off by one" on
-- the opener, TIME on RECENT PULLS, every chevron.
--
-- The Overview's right column reserves this in its own width; nothing
-- else did. Taken here instead of at forty call sites, because this is
-- the one funnel every header and every row passes through.
local TABLE_INSET = 14
-- THE SAME ON A COLUMN FLUSH WITH THE RIGHT EDGE (task 10c). Its panel is
-- clamped to the content (SectionPanel), so it has no 14 px past the rows
-- on that side: its rows stopped on the border, as full-width ones once
-- did (Stay Alive's defensives table). A column that already leaves the
-- room, as the Overview's right column does, is left alone.
local function RightInset(col)
    if col == nil then return TABLE_INSET end
    return (ColX(col) + ColW(col) > CONTENT_W - TABLE_INSET) and TABLE_INSET or 0
end
-- [1.10.4] A row icon sits 6px inside its row, not on the row's edge: flush,
-- the stripe began at the icon's own border and the icon read as cut off
-- (owner's screenshots, 11-27). The name beside it starts at 32.
NS.UI_TILE_X = 2

local function RowDivider(y, col, inset)
    content.divs = content.divs or {}
    content.__divN = (content.__divN or 0) + 1
    local d = content.divs[content.__divN]
    if not d then
        d = T.Fill(content, T.border, 0.55, "BACKGROUND")
        content.divs[content.__divN] = d
    end
    -- A DIVIDER SPANS EXACTLY THE TABLE IT DIVIDES.
    --
    -- This started 4px in from the left and ran the full column width,
    -- which since full-width tables began reserving TABLE_INSET puts
    -- the right end 14px PAST where the text stops. Every rule in the
    -- addon was 4 in on one side and 14 out on the other, and none of
    -- them lined up with the rows above or below. Sixteen call sites
    -- all passing inset 4 made the code look uniform while the drawing
    -- was not.
    --
    -- Both edges come from the same place the cells do now, so a rule
    -- always ends where the last column ends. No arbitrary lead-in: a
    -- divider that starts before the text is a different line from one
    -- that starts with it, and the eye notices.
    -- The `inset` parameter is accepted and no longer offsets anything.
    -- All sixteen call sites pass 4, which is not a choice any of them
    -- made - it is one value copied fifteen times. Honouring it would
    -- leave the left end 4px inside the text and the right end level
    -- with it, which is the asymmetry this is fixing. Left in the
    -- signature so the call sites do not all have to change in the same
    -- commit as the geometry.
    local right = RightInset(col)
    d:ClearAllPoints()
    d:SetPoint("TOPLEFT", ColX(col), y)
    d:SetSize(math.max(1, ColW(col) - right), 1)
    d:Show()
    return d
end


-- A stripe behind a table's heading row.
--
-- The headings were the same weight and colour as the muted text in
-- the rows beneath them, so the eye had to read the first row to learn
-- it was reading a table. A band a shade lighter than the panel gives
-- the grid a top edge, which is what lets a reader lock onto the
-- columns instead of parsing them.
--
-- Pooled with the dividers, and drawn on the same BACKGROUND layer, so
-- it sits under the text and behind the column rules that cross it.
-- NO BAND AND NO COLUMN RULES since Deep dive took the look: a panel, a
-- quiet heading row and one hairline under it say "table" already, and the
-- grid read as a spreadsheet. The calls stay; they draw nothing.
local function HeaderStripe() end

-- A vertical rule between columns, spanning a table's rows.
--
-- Row dividers separate records; column dividers separate FIELDS, and
-- a table with three values per row reads as three columns only once
-- something says where one ends. Same background layer as the panels,
-- so it sits behind every row and needs no draw-order handling.
--
-- Takes the same x the labels take, so the rule and the text it
-- separates cannot drift apart.
local function ColDivider() end


-- ---- real table cells ----------------------------------------------
--
-- A row has left, mid and right. That was enough while tables had two
-- or three values; it is not enough for "cause, source, defensive,
-- times, when", and every attempt to stretch it added another hand
-- measured offset that the column rule then had to guess at.
--
-- So: give a row N cells at fractional widths. The widths are declared
-- once per table and drive the headings, the values AND the dividers,
-- which is the only way a rule can be guaranteed to sit where its
-- heading is.
--
-- Fractions rather than pixels because these tables now live in half
-- width columns as often as full width ones.
-- Headings are always centred over their column. The values below may
-- be left aligned - a name with an icon has to be - but a heading that
-- inherits that alignment sits at one edge of a column it is supposed
-- to label the whole of.
local CENTRED = setmetatable({}, { __index = function() return "CENTER" end })

local function Cells(r, col, fracs, texts, justify)
    r.cells = r.cells or {}
    -- The full-width case, and a column flush with the right edge
    -- (RightInset). Any other column's border sits outside its own
    -- width already, and subtracting twice would open a gap.
    local W = ColW(col) - RightInset(col)
    local x = 0
    for i, f in ipairs(fracs) do
        local cell = r.cells[i]
        if not cell then
            cell = T.Label(r, T.type.body, T.text2)
            r.cells[i] = cell
        end
        local w = math.floor(W * f)
        -- Kept so a caller can place something inside a cell (the
        -- confidence dots) from real offsets, not from GetPoint.
        r.cellX = r.cellX or {}
        r.cellW = r.cellW or {}
        r.cellX[i], r.cellW[i] = x, w
        cell:ClearAllPoints()
        cell:SetPoint("LEFT", r, "LEFT", x, 0)
        cell:SetWidth(w)
        cell:SetJustifyH((justify and justify[i]) or "LEFT")
        cell:SetText((texts and texts[i]) or "")
        cell:Show()
        x = x + w
    end
    -- Anything the previous user of this pooled row left behind.
    for i = #fracs + 1, #r.cells do r.cells[i]:SetText("") end
    -- left/right are the two-column API; a cell row uses neither.
    r.left:SetText("")
    r.right:SetText("")
    if r.mid then r.mid:SetText("") r.mid:Hide() end
    return r
end

-- The rules that go with those cells, at the same boundaries.
local function CellDividers(yTop, yBot, col, fracs)
    if type(yTop) ~= "number" or type(yBot) ~= "number" then return end
    if yBot >= yTop then return end
    -- THE SAME WIDTH THE CELLS WERE LAID OUT AGAINST.
    --
    -- This used the raw column width while Cells uses it minus
    -- TABLE_INSET, so every vertical rule was positioned against a
    -- table 14px wider than the one on screen. The error is small at
    -- the first boundary and compounds: on the cast table the rules
    -- landed -2, 0 and +2 from their own column edges, so the grid
    -- looked hand-drawn rather than misaligned by a clear amount -
    -- which is the worse failure, because nothing looks deliberate.
    local W, x = ColW(col) - RightInset(col), 0
    for i = 1, #fracs - 1 do
        x = x + math.floor(W * fracs[i])
        -- Six pixels of air before the next column's text. Sitting on
        -- the boundary itself, the rule touched the first character of
        -- every left-aligned cell.
        ColDivider(yTop, yBot, x - 6, col)
    end
end


local function TakeHeader(text, y, col)
    used.headers = used.headers + 1
    local h = pool.headers[used.headers]
    if not h then
        h = T.SectionHeader(content, text)
        pool.headers[used.headers] = h
    end
    h.text:SetText(text)
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", ColX(col) - INSET, y - 4)
    h:SetWidth(ColW(col) + INSET)
    h:Show()
    return y - 36
end

local ROW = 28          -- a row and the gap under it
local function TakeRow(y, col)
    used.rows = used.rows + 1
    local r = pool.rows[used.rows]
    if not r then
        r = CreateFrame("Frame", nil, content)
        r:SetHeight(24)
        r.left = T.Label(r, T.type.body, T.text)
        r.left:SetPoint("LEFT", 0, 0)
        r.right = T.Label(r, T.type.body, T.text2)
        r.right:SetPoint("RIGHT", 0, 0)
        r.right:SetJustifyH("RIGHT")
        -- A THIRD COLUMN, for tables that have three things to say.
        --
        -- Two anchors force everything after the name into one string,
        -- and a string whose length varies - "ON COOLDOWN · 1:22
        -- REMAINED" against "READY AT DEATH" - cannot line up with the
        -- row above it. The result is a ragged column that the eye has
        -- to re-find on every line.
        --
        -- Right-anchored at a fixed offset so the badge sits in the
        -- same place on every row whatever follows it. Hidden unless a
        -- caller asks, so no existing two-column row moves.
        r.mid = T.Label(r, T.type.micro, T.text2, nil, "medium")
        -- Far enough left that the right column has room. At -196 the
        -- badge sat on top of "1:22 left · from cast history".
        r.mid:SetPoint("CENTER", r, "RIGHT", -260, 0)
        r.mid:SetJustifyH("CENTER")
        r.mid:Hide()
        -- A badge behind the status word. A coloured word is a colour
        -- the reader has to look AT; a filled block is one they see
        -- while scanning past, which is the whole point of a status
        -- column in a table they read after a wipe.
        r.midBg = T.Fill(r, T.border, 0.5, "BACKGROUND")
        r.midBg:SetPoint("CENTER", r.mid, "CENTER", 0, 0)
        r.midBg:Hide()
        r.tile = T.IconTile(r, 22)
        r.tile:SetPoint("LEFT", NS.UI_TILE_X or 6, 0)
        r.hl = T.Fill(r, T.text, 0.04, "BACKGROUND")
        r.hl:SetAllPoints()
        r.hl:Hide()
        r:EnableMouse(true)
        pool.rows[used.rows] = r
    end
    r:ClearAllPoints()
    -- THE ROW ENDS WHERE THE TABLE ENDS.
    --
    -- r.right anchors to the row's RIGHT edge, and a full-width row was
    -- the full content width - which is exactly where the panel border
    -- is drawn. So every right-hand label in the addon sat on the line:
    -- the gap count on CASTING, the times on TONIGHT, the counts on
    -- BUILD. Cells was fixed for tables; this is the same fault for the
    -- two-and-three-label rows, and it is the reason the edge still
    -- looked wrong after the tables were corrected.
    r:SetPoint("TOPLEFT", ColX(col), y)
    r:SetWidth(ColW(col) - RightInset(col))
    -- Height is state that survives a pool checkout, exactly like the
    -- anchors and handlers below. A row grown to fit a wrapped notice
    -- stayed tall when it was recycled into a one-line list item, which
    -- put a 40px gap in the middle of an otherwise even column.
    r:SetHeight(24)
    if r.mid then r.mid:SetText("") r.mid:Hide() end
    -- Pooled rows are reused by every section: confidence dots drawn on a
    -- finding row must not follow it into the next table.
    if r.confDots then r.confDots:Hide() r.confDots.hindsightConf = nil end
    if r.midBg then r.midBg:Hide() end
    -- CLEAR THE CELLS TOO.
    --
    -- Rows are pooled across tabs. A row that Survival filled with five
    -- cells and Execution then reuses as a plain left/right row keeps
    -- those cells - so "Caustic Waves (Ula'tek)" and the whole
    -- CAUSE/FROM/DEFENSIVE header drew on top of the Execution tab.
    -- Only the code that WRITES cells knew about them; the code that
    -- recycles rows did not, which is how a leak like this survives a
    -- release gate that never renders a frame.
    if r.cells then
        for i = 1, #r.cells do
            r.cells[i]:SetText("")
            r.cells[i]:Hide()
        end
    end
    -- AND PUT THE ICON BACK.
    --
    -- Three tables move the tile into a cell's gutter - the opener's
    -- reference column, the death table's "what hit you", the pull
    -- log's cause. Rows are pooled across tabs, so a row that had its
    -- tile pushed 200px right kept it there when a plain EvidenceRow
    -- list reused it, and the icon landed in the middle of the name:
    -- "Masterm[icon]nd", "Cau[icon]Waves", "Desperate [icon]ayer".
    --
    -- The same leak as the stale cells, one property further in.
    -- Anything a caller moves has to be restored by the code that
    -- recycles the row, not by the next caller remembering to.
    if r.tile then
        r.tile:ClearAllPoints()
        r.tile:SetPoint("LEFT", NS.UI_TILE_X or 6, 0)
    end
    -- the right-hand label too: Talents' missing list moves it after its
    -- bar (owner's review of cd1916b)
    r.right:ClearAllPoints()
    r.right:SetPoint("RIGHT", 0, 0)
    r.right:SetJustifyH("RIGHT")
    r.left:SetJustifyV("MIDDLE")
    -- Option buttons a caller hung on this row. SETTINGS attaches a set
    -- of them per row, and a pooled row carrying them into another tab
    -- put toggle chips on top of the Overview - caught by the render
    -- harness the moment they were added, which is exactly the bug
    -- class it was built for.
    if r.opts then
        for _, b in ipairs(r.opts) do b:Hide() end
    end
    r.tile:Hide()
    if r.pill then r.pill:Hide() end
    if r.dot then r.dot:Hide() end
    r.spellID, r.spellLabel, r.dist = nil, nil, nil
    -- a "Not compared, and why" row's tags don't follow the row into the
    -- next table (harness_deepdive counts the fold's rows by them)
    r.hindsightNotCompared, r.hindsightReasonW = nil, nil
    -- THE ROW'S ICON GETS THE GAME'S OWN TOOLTIP.
    --
    -- `r.spellID` was cleared here on every checkout and set by
    -- nobody, so the field existed and did nothing: every spell icon
    -- in the addon - opener rows, cast rates, death causes, talent
    -- lists - was a picture with no way to ask what it was. A reader
    -- who does not recognise an icon is exactly the reader this addon
    -- is for.
    --
    -- On the ROW rather than the tile, because the tile is 20px and
    -- the row is the target the reader is already hovering to get the
    -- highlight. EvidenceRow and the cast tables set r.spellID when
    -- they know it; when they do not, hovering just highlights as
    -- before.
    r:SetScript("OnEnter", function(s)
        s.hl:Show()

        -- WHY IS THIS A FINDING?
        --
        -- The distribution the claim rests on, on hover. The sentence
        -- says "the field runs 4.0 to 4.4"; this shows the shape of
        -- that field and where the reader sits in it, which is the
        -- difference between being told and being shown.
        if s.dist then
            local d = s.dist
            T.TipOwner(s, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(tostring(s.spellLabel or "This ability"),
                1, 0.82, 0)
            GameTooltip:AddLine(string.format(
                "Top players in the reference: %d", d.n or 0), 0.7, 0.7, 0.8)
            GameTooltip:AddLine(" ")
            -- A crude scale, drawn in text so it works in any client
            -- and cannot drift from the numbers beside it.
            local lo, hi = d.p10 or 0, d.p90 or 0
            local span = math.max(hi - lo, 0.0001)
            local pos = math.max(0, math.min(1, ((d.mine or 0) - lo) / span))
            local cells = 20
            local at = math.floor(pos * (cells - 1)) + 1
            local bar = ""
            for i = 1, cells do
                bar = bar .. (i == at and "|cffff4d6d#|r" or "|cff3a4763-|r")
            end
            GameTooltip:AddLine(bar, 1, 1, 1)
            GameTooltip:AddDoubleLine(
                string.format("%.1f", lo), string.format("%.1f", hi),
                0.6, 0.6, 0.7, 0.6, 0.6, 0.7)
            GameTooltip:AddLine(" ")
            GameTooltip:AddDoubleLine("you", string.format("%.1f", d.mine or 0),
                0.8, 0.8, 0.9, 1, 1, 1)
            -- "reference median". The tooltip's other line says "you",
            -- so this should name the same counterpart the rest of the
            -- addon uses. "Field" is the analyst's word and appears
            -- nowhere a player can look it up.
            GameTooltip:AddDoubleLine("reference median",
                string.format("%.1f", d.p50 or 0), 0.8, 0.8, 0.9,
                0.8, 0.8, 0.9)
            GameTooltip:Show()
            return
        end

        if not s.spellID then return end
        T.TipOwner(s, "ANCHOR_RIGHT")
        -- pcall: an id the client cannot resolve must not take the
        -- draw down, and SetSpellByID errors on unknown ids.
        local shown = pcall(GameTooltip.SetSpellByID, GameTooltip, s.spellID)
        if not shown then
            GameTooltip:ClearLines()
            GameTooltip:AddLine(tostring(s.spellLabel or "Unknown"), 1, 0.82, 0)
            GameTooltip:AddLine("spell " .. tostring(s.spellID), 0.6, 0.6, 0.7)
        end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function(s) s.hl:Hide() GameTooltip:Hide() end)
    r.left:ClearAllPoints()
    r.left:SetPoint("LEFT", 0, 0)
    -- Relative to the COLUMN, not the content area. A right-column row
    -- given CONTENT_W - 100 would run its title straight under its own
    -- evidence and out past the panel edge.
    r.left:SetWidth(math.max(40, ColW(col) - 100))
    r.left:SetJustifyH("LEFT")
    -- Reset the RIGHT label too. Rows are pooled and reused across
    -- tabs, r.left was being restored on every take and r.right was
    -- not - so the Build tab's left-justified extras column poisoned
    -- whichever rows it touched, and the opener list rendered
    -- "nothing" left-aligned on positions 7-8 and right-aligned on
    -- 9-10 depending on which frames happened to be recycled. State
    -- that survives a pool checkout is a bug even when it looks like
    -- a formatting slip.
    r.right:ClearAllPoints()
    r.right:SetPoint("RIGHT", 0, 0)
    r.right:SetJustifyH("RIGHT")
    r.right:SetWidth(0)
    r.right:SetText("")
    -- AND THE LEFT LABEL'S TEXT, for the same reason and one argument
    -- further.
    --
    -- The note above restored r.left's ANCHORS on every take and left
    -- r.right's text uncleared; both halves of that got fixed except
    -- this one. r.left keeps its text across a checkout, so a row that
    -- is taken and never given any text renders whatever the previous
    -- occupant of that pool slot left in it.
    --
    -- Rows like that exist on purpose. BUILD's collapsible sections
    -- take a row purely as a click target for the header - it sets
    -- EnableMouse and OnMouseUp and no text at all - and anchor it over
    -- the header itself. So on a real build the section heading rendered
    -- with an unrelated sentence printed across it: a live screenshot
    -- showed "YOUR UNIQUE CHOICES · 1 (click to show)" with
    -- "7.7 per minute against their 12.9" on top of it.
    --
    -- It is intermittent, which is why it survived. Whether anything
    -- shows depends on which pool slot the click target happens to get
    -- and whether that slot's last user wrote r.left or went through
    -- Cells (which clears both). Demo data never reaches the code path
    -- at all, because a collapsible diff section needs a real talent
    -- difference to have anything to collapse.
    --
    -- Cleared here rather than at the one call site, because the next
    -- invisible row added would leak again, and because "a row you did
    -- not write text into shows no text" is the property, not a fact
    -- about BUILD.
    r.left:SetText("")
    -- Clear the click handler too. Rows are pooled across every tab, so
    -- a handler set on a Build difference row would still fire when the
    -- same frame was recycled into Survival - clicking a death would
    -- silently change which talent is highlighted. Handlers survive a
    -- pool checkout exactly like anchors and justification do, and this
    -- is the third time that has bitten.
    r:SetScript("OnMouseUp", nil)
    -- The mouse flag is deliberately NOT cleared here. Rows are
    -- EnableMouse(true) once at creation and callers rely on that;
    -- clearing it on checkout would have silently killed every
    -- clickable row in the addon, since nothing turns it back on.
    -- A row with no handler swallowing a click is the lesser problem,
    -- and rows do not overlap each other in any current layout.
    r.talentName = nil
    -- and the jump targets. A finding row recycled into another tab
    -- would otherwise still carry "go to BUILD" - clicking an unrelated
    -- line would navigate away, which is worse than a dead click
    -- because the reader cannot tell what they did wrong.
    r.jumpTo, r.jumpTalent = nil, nil
    if not r.stripe then
        -- 0.06, not 0.035. Zebra striping only works if the eye can
        -- see it: at 3.5% over a panel that is itself now a lighter
        -- tile, alternate rows were indistinguishable and a fifteen-pull
        -- list bled into one block.
        r.stripe = T.Fill(r, T.text, 0.03, "BACKGROUND")
        r.stripe:SetAllPoints()
    end
    r.stripe:Hide()
    r:Show()
    return r, y - ROW
end

-- A full-width explanatory row that OWNS ITS OWN HEIGHT.
--
-- TakeRow steps y by a fixed 24px, which is right for a one-line list
-- item and wrong for every notice on the Execution tab: those set a
-- wrapping label roughly CONTENT_W wide, and anything past about 175
-- characters wrapped onto a second line that the next row was then
-- drawn on top of. Fifteen call sites did this. Measure the wrapped
-- text and step by what it actually occupies.
local function TakeNote(y, text, color)
    local r
    r, y = TakeRow(y)
    r.left:ClearAllPoints()
    r.left:SetPoint("TOPLEFT", 0, -2)
    r.left:SetWidth(CONTENT_W - INSET - 10)
    r.left:SetJustifyH("LEFT")
    r.left:SetJustifyV("TOP")
    r.left:SetText(T.hex(color or T.muted, text))
    local h = r.left:GetStringHeight() or 0
    h = math.max(20, math.ceil(h) + 6)
    r:SetHeight(h)
    -- TakeRow already applied its fixed 24px step; correct it to the
    -- height this row really needs.
    return r, y + ROW - h
end


-- The same correction, for rows that are not full-width notices.
--
-- TakeNote fixed this for fifteen call sites by measuring the wrapped
-- text; the findings list has three more that it does not cover -
-- detail, action and note - because those sit inside a COLUMN and
-- anchor their text at an indent. A finding whose sentence ran one
-- character past the column wrapped onto a second line, and the fixed
-- 24px step drew the next row straight through it: "at most 0 of 15
-- parses take any one of them" and "Not wrong - but that is 4 points"
-- landed on the same pixels.
--
-- Anchoring TOPLEFT rather than LEFT matters as much as the measuring.
-- A centred two-line string grows in both directions, so it collides
-- with the row above as well as the one below, and no amount of extra
-- height fixes that.
local function FitRow(r, y, x)
    local fs = r.left
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", x or 0, -2)
    fs:SetJustifyV("TOP")
    -- BREATHING ROOM UNDER WRAPPED TEXT.
    --
    -- Four pixels of padding split two above and two below, so a
    -- two-line row left the next divider sitting on the descenders of
    -- its own last line. On SETTINGS, where every row is a title and a
    -- wrapped explanation, that read as text running over the rule -
    -- and it got worse the moment any description grew.
    --
    -- Ten, so a wrapped row keeps six pixels clear beneath it. Taken
    -- here rather than at the eight call sites, because a row that
    -- wraps is the same shape wherever it appears and the padding is
    -- not a per-screen decision.
    local h = fs:GetStringHeight() or 0
    h = math.max(20, math.ceil(h) + 10)
    r:SetHeight(h)
    -- TakeRow already applied its fixed 24px step; correct it.
    return y + ROW - h
end


-- Fills the middle column as a coloured badge rather than plain text.
--
-- The colour grammar is deliberately NOT the mockup's green-for-ready.
-- Green reads as "this went well", and a defensive sitting ready while
-- you died is the one row on the card worth reviewing - it is the
-- question, not the reassurance. Amber is the attention colour
-- everywhere else in this addon, so it is the attention colour here.
-- On cooldown is a neutral fact and recedes.
local function Badge(row, text, colour, dx)
    -- The badge column sits a fixed distance from the row's right
    -- edge, and a row is as wide as its column - so a hardcoded offset
    -- that suits the full width puts the badge off the end of a half
    -- width one. Callers in a narrow column pass their own.
    row.mid:ClearAllPoints()
    row.mid:SetPoint("CENTER", row, "RIGHT", dx or -260, 0)
    row.mid:SetText(T.hex(T.text, text))
    row.mid:Show()
    local w = math.max(64, (row.mid:GetStringWidth() or 40) + 16)
    row.midBg:SetColorTexture(colour[1], colour[2], colour[3], 0.22)
    row.midBg:SetSize(w, 15)
    row.midBg:Show()
end

local function Stripe(row, i)
    if row.stripe and i % 2 == 0 then row.stripe:Show() end
end

local function TakeBar(y, w)
    used.bars = used.bars + 1
    local b = pool.bars[used.bars]
    if not b then
        b = T.Bar(content, w or 200, 4)
        pool.bars[used.bars] = b
    end
    -- a pooled bar keeps the width, height, and child textures of its
    -- LAST user: a CPM row reusing the uptime strip rendered with the
    -- strip's red gap segments still showing across it. Reset everything
    -- a taker could have customised.
    b:SetWidth(w or 200)
    b:SetHeight(4)
    if b.spans then for _, sp in ipairs(b.spans) do sp:Hide() end end
    if b.mark then b.mark:Hide() end
    -- SetField's two marks, reset for the same reason as the rest.
    --
    -- A bar drawn as a population band carries a median tick and a
    -- "you" marker, both created lazily on first use. A row that takes
    -- this bar and calls SetPct instead would otherwise show the
    -- previous row's band marks across an absolute bar - the same leak
    -- the comment above describes, one texture pair later. The fill is
    -- also re-anchored by SetField, so put it back where a plain bar
    -- expects it.
    if b.med then b.med:Hide() end
    if b.you then b.you:Hide() end
    -- And the deviation bar, for exactly the same reason. It is drawn
    -- only when you fall OUTSIDE the field, so a row inside the field
    -- never touches it - which means an unreset one would leave the
    -- previous row's deviation sitting under a row that has none. The
    -- most convincing possible wrong number: a bar with no cause.
    if b.dev then b.dev:Hide() end
    b.fill:ClearAllPoints()
    b.fill:SetPoint("TOPLEFT")
    b.fill:SetPoint("BOTTOMLEFT")
    -- SetField re-anchors the fill to LEFT with a fixed height; a plain
    -- bar expects it full-height from the top-left.
    b.fill:SetHeight(0)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", 0, y)
    b:Show()
    return b
end

-- The tree, rebuilt.
--
-- Three things were wrong before: all ~100 nodes shared one coordinate
-- space so the dense clusters overlapped, every node drew a full icon so
-- sixty untaken talents competed with the four that mattered, and any
-- node without a resolvable icon showed a question mark.
--
-- Now: the tree is split into its real sub-trees (class / hero / spec)
-- on the natural gaps in posX and each is scaled independently, untaken
-- talents are dim dots rather than icons, and only taken or differing
-- nodes get artwork.
-- 300, not 410. At 410 the tree still filled half the panel after the
-- reorder, pushing the reference build off-screen entirely - so the
-- reader scrolled past a picture to reach the one thing on this tab
-- they can act on. A map should be legible, not dominant; the node
-- size is derived from this, so the layout scales down with it.
-- 540, and the arithmetic matters rather than the taste.
--
-- Row spacing is (TREE_H - padTop - padBot) / (rows - 1), and the icon
-- is a fraction of that spacing. At 300 the spec tree's eleven rows got
-- about 29px each with a 21px icon in them, leaving 8px of gap for a
-- 10px label - so every rate printed into the icon below it. Raising
-- the panel to 360 moved that to 33 and it was still short.
--
-- 460 gave 39px a row, which still put the digits against the icon
-- above them. 540 gives 47, and with the icon at 0.66 of the cell
-- rather than 0.72 that is roughly 26px of art and 21px of clear space
-- for a 10px label.
--
-- This is close to the ceiling: cellH is capped at 48, so an
-- eleven-row tree stops gaining anything above about 546. If a spec
-- still crowds after this, the lever is the 0.66 or the cap, not the
-- height.
local TREE_H, DOT = 540, 5
local NODE = 26

local function SplitClusters(tree)
    if tree.clusters then return tree.clusters end

    -- Hero nodes are identified by subTreeID, not position. Everything
    -- else is class or spec, split on the single widest horizontal gap.
    local hero, plain = {}, {}
    for _, n in ipairs(tree.nodes) do
        if n.isHero then hero[#hero + 1] = n else plain[#plain + 1] = n end
    end

    local cut
    if #plain > 1 then
        local xs = {}
        for _, n in ipairs(plain) do xs[#xs + 1] = n.x end
        table.sort(xs)
        local widest = -1
        for i = 2, #xs do
            local g = xs[i] - xs[i - 1]
            if g > widest then widest, cut = g, (xs[i] + xs[i - 1]) / 2 end
        end
    end

    local groups = { { nodes = {} }, { nodes = {} }, { nodes = {} } }
    for _, n in ipairs(plain) do
        local g = (cut and n.x > cut) and 3 or 1      -- 1 class, 3 spec
        groups[g].nodes[#groups[g].nodes + 1] = n
        n.group = g
    end
    for _, n in ipairs(hero) do
        groups[2].nodes[#groups[2].nodes + 1] = n
        n.group = 2
    end

    local out = {}
    for gi, g in ipairs(groups) do
        if #g.nodes > 0 then
            g.minX, g.maxX = math.huge, -math.huge
            g.minY, g.maxY = math.huge, -math.huge
            for _, n in ipairs(g.nodes) do
                g.minX, g.maxX = math.min(g.minX, n.x), math.max(g.maxX, n.x)
                g.minY, g.maxY = math.min(g.minY, n.y), math.max(g.maxY, n.y)
            end
            g.label = (NS.ColumnNames or { "CLASS", "HERO", "SPEC" })[gi]

            local xs, ys, sx, sy = {}, {}, {}, {}
            for _, n in ipairs(g.nodes) do
                if not sx[n.x] then sx[n.x] = true xs[#xs + 1] = n.x end
                if not sy[n.y] then sy[n.y] = true ys[#ys + 1] = n.y end
            end
            table.sort(xs) table.sort(ys)
            -- PROPORTIONAL, NOT RANKED (2026-09-30). Each distinct posX
            -- used to become the next column, so a node Blizzard puts
            -- half-way between two columns got a whole column of its own
            -- and the tree stretched - 8 columns and 12 rows where the
            -- game draws 7 and 10. Now a position is its distance from
            -- the sub-tree's edge in units of its typical spacing - the
            -- MOST COMMON gap, the larger on a tie - so a half-step lands
            -- half-way (harness_tree). Not the median: half-steps make two
            -- short gaps each, and a median of them halved the unit,
            -- doubling the columns and halving every icon.
            local function unit(vals)
                -- The most common REAL gap, when it repeats and is no more
                -- than twice the smallest real gap (a half-step tree: 600
                -- against 300); otherwise the smallest real gap. "Real"
                -- excludes jitter - gaps under 10% of the largest - before
                -- anything is counted. A live Flameshaper section had nodes
                -- one unit apart in three places; "1" became the commonest
                -- gap, the section measured 2401 rows, and since sections
                -- share one row height the class and spec trees flattened
                -- into a line (harness_tree; /hind treedump showed it).
                local gaps, maxG = {}, 0
                for i = 2, #vals do
                    local d = math.floor(vals[i] - vals[i - 1] + 0.5)
                    if d > 0 then
                        gaps[#gaps + 1] = d
                        if d > maxG then maxG = d end
                    end
                end
                if maxG == 0 then return 1 end
                local freq, best, bestN, minG = {}, nil, 0, nil
                for _, d in ipairs(gaps) do
                    if d >= maxG * 0.1 then
                        freq[d] = (freq[d] or 0) + 1
                        if freq[d] > bestN or (freq[d] == bestN and d > best) then
                            best, bestN = d, freq[d]
                        end
                        if not minG or d < minG then minG = d end
                    end
                end
                if bestN >= 2 and best <= 2 * minG then return best end
                return minG
            end
            local ux, uy = unit(xs), unit(ys)
            g.ux, g.uy = ux, uy   -- kept for /hind treedump
            g.colOf, g.rowOf = {}, {}
            for _, v in ipairs(xs) do g.colOf[v] = (v - xs[1]) / ux end
            for _, v in ipairs(ys) do g.rowOf[v] = (v - ys[1]) / uy end
            g.cols = (#xs > 0) and ((xs[#xs] - xs[1]) / ux + 1) or 0
            g.rows = (#ys > 0) and ((ys[#ys] - ys[1]) / uy + 1) or 0
            out[#out + 1] = g
            for _, n in ipairs(g.nodes) do n.group = #out end
        end
    end
    tree.clusters = out
    return out
end

UI.SplitClusters = SplitClusters

-- A node's take rate, over the players who could take it (2026-09-30).
-- Only a hero tree's own players can take its nodes, so a hero node over
-- the whole field printed the tree's share - "58%" on every Shado-Pan
-- node - where the truth was 25 of 25, unanimous (harness_tree).
local function NodePct(n, cnt, total, heroShare)
    if not cnt then return nil end
    local denom = total
    if n and n.isHero and heroShare and tonumber(heroShare.samples)
       and heroShare.samples > 0 then
        denom = heroShare.samples
    end
    if not denom or denom <= 0 then return nil end
    return math.min(100, math.floor((cnt / denom) * 100 + 0.5))
end
UI.NodePct = NodePct
-- [B 1.10.4] 14.11: the same figure as a count over its own n, for the
-- tree's labels. Returns k, n or nil.
function UI.NodeCount(n, cnt, total, heroShare)
    if not cnt then return nil end
    local denom = total
    if n and n.isHero and heroShare and tonumber(heroShare.samples)
       and heroShare.samples > 0 then
        denom = heroShare.samples
    end
    if not denom or denom <= 0 then return nil end
    return math.min(denom, math.floor(cnt + 0.5)), denom
end

-- WHICH NODES CARRY A PERCENTAGE (2026-10-01). A Mistweaver tree read
-- 89%, 89%, 89%, 82% across shared nodes: anything under 90% was labelled
-- "contested", while the Build tab calls 80% and over consensus. Shared
-- choices are meant to be quiet so divergence carries the picture. A
-- label now marks a difference (you and the field differ), or a genuine
-- split - the band the Build tab lists under FIELD SPLITS, from the "few
-- take it" line (20%) to consensus (80%) (harness_tree).
local SPLIT_LO, CONSENSUS_PCT = 20, 80
local function NodeLabelled(pct, marked)
    if not pct then return false end
    if marked then return true end
    return pct >= SPLIT_LO and pct < CONSENSUS_PCT
end
UI.NodeLabelled = NodeLabelled

local function TakeTree(tree, marks, x, y, w, label, activeSet, accent,
                        rates, total, heroShare)
    used.trees = used.trees + 1
    local c = pool.trees[used.trees]
    if not c then
        c = CreateFrame("Frame", nil, content)
        c.nodes, c.lines, c.rings, c.hots, c.glows, c.dots = {}, {}, {}, {}, {}, {}
        c.rates = {}
        c.round = T.Round(c, "round10", T.panel, T.border)
        c.title = T.Label(c, T.type.micro, T.muted)
        c.title:SetPoint("TOPLEFT", 10, -7)
        pool.trees[used.trees] = c
    end
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", x, y)
    c:SetSize(w, TREE_H)
    c.title:SetText(label or "")
    c:Show()

    for _, t in ipairs(c.nodes) do t:Hide() end
    for _, l in ipairs(c.lines) do l:Hide() end
    for _, r in ipairs(c.rings) do r:Hide() end
    for _, g in ipairs(c.glows) do g:Hide() end
    for _, d in ipairs(c.dots) do d:Hide() end
    for _, h in ipairs(c.hots) do h:Hide() end
    for _, r in ipairs(c.rates or {}) do r:Hide() end
    for _, b in pairs(c.badges or {}) do b:Hide() b.bg:Hide() end

    local function isOn(n)
        if activeSet then return activeSet[n.id] and true or false end
        return n.active
    end

    -- lay each sub-tree out in its own column, scaled to fill it
    local clusters = SplitClusters(tree)
    local gap, padTop, padBot = 20, 46, 20

    -- Column widths FIRST, because the cell size is derived from their
    -- total. Computing cellW from the raw node counts and then widening
    -- a column afterwards spends width the panel was never measured for,
    -- and the tree runs off the right edge of its own canvas.
    local colW = {}
    for i, g in ipairs(clusters) do colW[i] = math.max(1, g.cols) end
    if #clusters >= 3 then
        -- THE TWO OUTER TREES GET THE SAME WIDTH.
        --
        -- Each column was sized to its own node count, so the class tree
        -- came out wider than the spec tree and the panel sat lopsided -
        -- two things that are peers, drawn at different scales, for no
        -- reason a reader could see. The hero tree keeps its own width
        -- because it genuinely is a smaller object; padding it to match
        -- would put a third of the panel into empty space.
        local side = math.max(colW[1], colW[#clusters])
        colW[1], colW[#clusters] = side, side
    end

    local totalCols, maxRows = 0, 1
    for i, g in ipairs(clusters) do
        totalCols = totalCols + colW[i]
        maxRows = math.max(maxRows, g.rows)
    end
    local avail = w - gap * (#clusters + 1)
    -- One cell size for the whole panel. Allocating width proportionally
    -- let the sparse hero tree stretch while the dense spec tree crammed.
    local cellW = math.min(56, avail / math.max(1, totalCols))
    local cellH = math.min(48, (TREE_H - padTop - padBot) / math.max(1, maxRows - 1))
    local cell = math.min(cellW, cellH)   -- icon size follows the tighter axis

    -- Widened, never narrowed: every column still gets at least the
    -- room its own nodes need.
    local spent = 0
    for i = 1, #clusters do spent = spent + colW[i] * cellW end
    local lead = math.max(gap, (w - spent - gap * (#clusters - 1)) / 2)
    local place, cursor = {}, lead
    for i, g in ipairs(clusters) do
        local cw = colW[i] * cellW
        -- Nodes are centred inside the column rather than pinned to its
        -- left edge, or the widened tree would hang off to one side of
        -- its own heading.
        place[i] = { x = cursor, w = cw,
                     pad = (cw - math.max(1, g.cols) * cellW) / 2 }
        cursor = cursor + cw + gap
    end

    c.colLabels = c.colLabels or {}
    for _, l in ipairs(c.colLabels) do l:Hide() end
    for i = 1, #clusters do
        local l = c.colLabels[i]
        if not l then
            l = T.Label(c, T.type.tiny, T.muted)
            c.colLabels[i] = l
        end
        l:ClearAllPoints()
        l:SetJustifyH("CENTER")
        l:SetWidth(place[i].w)
        l:SetPoint("TOP", c, "TOPLEFT", place[i].x + place[i].w / 2, -14)
        -- The hero column carries its share of the field. It is always
        -- column two - the cluster order is class, hero, spec - and the
        -- share is only ever present when the reference actually splits
        -- by tree, so no column gets a number that means nothing.
        local txt = clusters[i].label or ""
        if i == 2 and heroShare and heroShare.pct then
            -- [B 1.10.4] 14.11: a count, as the node labels and the lists
            -- say it ("25/43"); the percentage only when the total is not
            -- known (a summary from before the field existed)
            local k, N = tonumber(heroShare.samples), tonumber(heroShare.total)
            txt = txt .. T.hex(T.text2, (k and N and N > 0)
                and string.format("   %d/%d", k, N)
                or string.format("   %d%%", heroShare.pct))
        end
        l:SetText(txt)
        l:Show()
    end

    local function pos(n)
        local g = clusters[n.group or 1]
        local p = place[n.group or 1]
        if not (g and p) then return 0, 0 end
        local usableH = TREE_H - padTop - padBot
        local col = g.colOf[n.x] or 0
        local row = g.rowOf[n.y] or 0
        -- centre each sub-tree vertically within the panel
        local blockH = (g.rows - 1) * cellH
        local top = padTop + math.max(0, (usableH - blockH) / 2)
        return p.x + (p.pad or 0) + cellW / 2 + col * cellW,
               -top - row * cellH
    end

    -- edges: only where something is taken, so untaken branches don't
    -- fill the panel with grey spaghetti
    local li = 0
    for _, n in ipairs(tree.nodes) do
        if isOn(n) then
            local x1, y1 = pos(n)
            for _, targetID in ipairs(n.edges or {}) do
                local t = tree.byID[targetID]
                if t and t.group == n.group and isOn(t) then
                    li = li + 1
                    local line = c.lines[li]
                    if not line then
                        line = c:CreateLine(nil, "ARTWORK")
                        line:SetThickness(1)
                        c.lines[li] = line
                    end
                    local x2, y2 = pos(t)
                    line:SetStartPoint("TOPLEFT", c, x1, y1)
                    line:SetEndPoint("TOPLEFT", c, x2, y2)
                    local lc = accent or T.violet
                    line:SetColorTexture(lc[1], lc[2], lc[3], 0.32)
                    line:Show()
                end
            end
        end
    end

    -- 0.66, not 0.72: the last few pixels of icon were coming out of
    -- the gap the rate labels live in. A slightly smaller node with a
    -- readable number under it beats a bigger node with a number
    -- printed through its neighbour.
    --
    -- AND CAPPED AT 30. Without a ceiling the icon is a fixed fraction
    -- of the row, so making the panel taller made the art bigger and
    -- the gap stayed almost the same - 460 to 540 bought three pixels.
    -- Above 30px the node is not more legible, it is just larger, so
    -- past that everything the extra height buys goes to the label.
    NODE = math.max(16, math.min(30, math.floor(cell * 0.66)))

    local ni, di, hotN = 0, 0, 0
    for _, n in ipairs(tree.nodes) do
        local m = marks[n.id]
        local mark = m and m.kind
        local on = isOn(n)
        local nx, ny = pos(n)

        local hasArt = ((m and m.icon) or n.icon) and true or false
        if not hasArt then
            -- untaken: a dim dot holds the shape without competing
            di = di + 1
            local d = c.dots[di]
            if not d then
                d = c:CreateTexture(nil, "ARTWORK", nil, 0)
                c.dots[di] = d
            end
            local dc = (on or mark) and (accent or T.violet) or T.border
            d:SetColorTexture(dc[1], dc[2], dc[3], (on or mark) and 0.8 or 0.55)
            d:SetSize(DOT, DOT)
            d:ClearAllPoints()
            d:SetPoint("CENTER", c, "TOPLEFT", nx, ny)
            d:Show()
        else
            ni = ni + 1
            local size = NODE
            local tex = c.nodes[ni]
            if not tex then
                tex = c:CreateTexture(nil, "ARTWORK", nil, 2)
                tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                c.nodes[ni] = tex
            end
            tex:ClearAllPoints()
            tex:SetPoint("CENTER", c, "TOPLEFT", nx, ny)
            tex:SetWidth(size)
            tex:SetHeight(size)
            tex:SetTexture((m and m.icon) or n.icon)
            -- SHAPES AS THE GAME DRAWS THEM (2026-09-30): a passive talent
            -- round, an active ability square. Pooled textures: a node that
            -- was round last draw has its mask removed when it is not now.
            c.masks = c.masks or {}
            -- Choice nodes are octagons (the game's own choice mask, when
            -- the client has it - /hind atlascheck), passives round, the
            -- rest square. Masks are pooled per node: re-pointed every draw.
            local CHOICE_MASK = "talents-node-choice-mask"
            local shape = (n.choice and NS.HasAtlas(CHOICE_MASK)) and "octagon"
                or (n.passive and "round") or "square"
            local function PointMask(m)
                if shape == "octagon" then
                    m:SetAtlas(CHOICE_MASK)
                    m.hindsightMask = CHOICE_MASK
                else
                    m:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask",
                        "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
                    m.hindsightMask = "round"
                end
            end
            n.__shape = shape
            local mk = c.masks[ni]
            if shape ~= "square" then
                if not mk then
                    mk = c:CreateMaskTexture()
                    c.masks[ni] = mk
                end
                PointMask(mk)
                mk:ClearAllPoints()
                mk:SetAllPoints(tex)
                if not tex.hsMasked then tex:AddMaskTexture(mk); tex.hsMasked = true end
            elseif tex.hsMasked and mk then
                tex:RemoveMaskTexture(mk)
                tex.hsMasked = nil
            end
            tex.hindsightShape = shape
            tex.hindsightMask = (shape ~= "square") and mk and mk.hindsightMask or nil
            -- HOW MANY OF THEM TOOK IT, on the node.
            --
            -- The ring says "they take it" or "you take it"; the number
            -- says how strongly. 15 of 15 and 8 of 15 are the same ring
            -- and very different advice, and the reader had to find the
            -- talent in a list below to tell them apart.
            --
            -- ONLY WHERE THE NUMBER SAYS SOMETHING.
            --
            -- First attempt printed a rate on every node the field
            -- took, and on a real tree that is a screen of "100%" -
            -- sixty labels, of which four carry information, colliding
            -- with the icons in the row below. A percentage that is the
            -- same everywhere is decoration.
            --
            -- So: below unanimous, or a difference. A 93% is worth
            -- reading because it means someone skipped it; a 100% next
            -- to fifty other 100%s is not. Marked nodes keep theirs
            -- even at 100%, because "all 15 took this and you did not"
            -- is the strongest thing this panel can say.
            -- screenshot fix 8 (Dec 26): a ringed node always says its
            -- count. The ring comes from the marked talent, found by ITS
            -- name; a choice or hero node whose own name differs (or whose
            -- count isn't in the tree's rates) drew a blue ring with no
            -- number under it. The marked talent's rate first, then the
            -- node's, then the count the lists print for it.
            local cnt = (m and m.name and rates and rates[m.name])
                or (n.name and rates and rates[n.name])
                or (m and tonumber(m.count))
            local pct = NodePct(n, cnt, total, heroShare)
            -- CONTESTED, NOT MERELY SUB-UNANIMOUS.
            --
            -- Suppressing only 100% was not enough. A live tree showed
            -- 96, 96, 92, 96, 96 down a column - one player in
            -- twenty-five skipping something is not a disagreement, and
            -- five near-identical numbers cost as much attention as
            -- five different ones while carrying none.
            --
            -- A tenth of the field is the line: at 90% or above the
            -- node is effectively unanimous and the icon's own state
            -- already says you took it or did not. Below that the
            -- number answers a real question - how split is this?
            --
            -- Marked nodes keep theirs at any value, because "all 25
            -- took this and you did not" is the strongest thing this
            -- panel can say, and that is exactly a 100%.
            if NodeLabelled(pct, mark and true or false) then
                local lab = c.rates[ni]
                if not lab then
                    lab = T.Label(c, T.type.tiny, T.muted, nil, "medium")
                    c.rates[ni] = lab
                end
                lab:ClearAllPoints()
                -- Three pixels of air. Anchored flush to the icon's
                -- bottom edge the digits read as part of the artwork
                -- rather than as a label about it, and on the busier
                -- columns they touched the border of the node itself.
                -- Three is what the row spacing affords: the gap under
                -- a 26px icon in a 39px row is 13, and the label is 10.
                lab:SetPoint("TOP", tex, "BOTTOM", 0, -3)
                -- [B 1.10.4] 14.11: "{k}/{N}", the count the lists say
                -- ("23/25", not "92%"), over the same n NodePct used.
                local k, nN = UI.NodeCount(n, cnt, total, heroShare)
                lab:SetText(k and (k .. "/" .. nN) or (pct .. "%"))
                -- READABLE FIRST. These were T.muted at 0.7 alpha,
                -- inherited from the "agreement recedes" rule that
                -- governs the icons - but that rule applies to the
                -- sixty nodes, and the surviving labels are only the
                -- handful that carry information. Something worth
                -- printing is worth reading, so the tier below full
                -- text is the floor: bright on a difference, plain
                -- elsewhere.
                lab:SetTextColor(unpack(mark and T.text or T.text2))
                lab:SetAlpha(1)
                lab:Show()
            end
            -- Three tiers, not two. The whole point of this panel is
            -- "where do I diverge", and drawing agreement at the same
            -- brightness as divergence gives the eye sixty equal targets.
            --   marked (a difference)  -> full brightness, ringed
            --   taken and agreed       -> present but quiet
            --   untaken                -> nearly gone
            -- Three tiers, with a CONTRAST FLOOR. Agreement should
            -- recede so divergence carries the panel, but on a non-OLED
            -- panel in a lit room the previous floor (0.32) took the
            -- structure of the tree with it - you could no longer see
            -- the shape you were diverging from.
            if mark then
                tex:SetVertexColor(1, 1, 1, 1)
                tex:SetDesaturated(false)
            elseif on then
                tex:SetVertexColor(0.86, 0.86, 0.90, 0.85)
                tex:SetDesaturated(false)
            else
                tex:SetVertexColor(0.55, 0.55, 0.62, 0.45)
                tex:SetDesaturated(true)
            end
            tex:Show()

            local ring = c.rings[ni]
            if not ring then
                ring = c:CreateTexture(nil, "ARTWORK", nil, 1)
                c.rings[ni] = ring
            end
            -- Red reads as "you made a mistake". A talent the reference
            -- takes and you don't is a DIVERGENCE, not an error - and
            -- the addon's own colour grammar already has the right two
            -- tokens for exactly this pairing. Red stays reserved for
            -- things that killed you.
            --   reference blue = they take it, you don't
            --   violet (yours) = you take it, most of them don't
            -- T.info rather than T.reference for the missing ring: it
            -- stays in the blue/reference family (red remains reserved
            -- for things that killed you) but at ring width the muted
            -- grey-blue sank into the node art and the panel's whole
            -- point - WHERE you diverge - got lost. Vivid blue reads.
            local rc = (mark == "missing" and T.info)
                or (mark == "extra" and T.mine) or (accent or T.violet)
            -- The clicked talent gets a thicker ring in the warning
            -- tone: distinct from both difference colours, so it reads
            -- as "this is the one you asked about" rather than as a
            -- third category of difference.
            local focused = m and m.focus
            if focused then rc = T.violet end
            ring:SetColorTexture(rc[1], rc[2], rc[3],
                (focused and 1) or (mark and 1) or (isOn(n) and 0.6 or 0))
            -- Difference rings 3 -> 5: at 3px extra over the icon the
            -- ring was ~1.5px per side, thinner than the node border
            -- art it sat on. Focused stays the thickest tier.
            local rs = size + (focused and 8 or (mark and 5 or 2))
            ring:SetWidth(rs)
            ring:SetHeight(rs)
            ring:ClearAllPoints()
            ring:SetPoint("CENTER", tex, "CENTER")
            -- the ring follows the node's shape
            c.ringMasks = c.ringMasks or {}
            local rmk = c.ringMasks[ni]
            local rshape = n.__shape or "square"
            if rshape ~= "square" then
                if not rmk then
                    rmk = c:CreateMaskTexture()
                    c.ringMasks[ni] = rmk
                end
                if rshape == "octagon" then
                    rmk:SetAtlas("talents-node-choice-mask")
                else
                    rmk:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask",
                        "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
                end
                rmk:ClearAllPoints()
                rmk:SetAllPoints(ring)
                if not ring.hsMasked then ring:AddMaskTexture(rmk); ring.hsMasked = true end
            elseif ring.hsMasked and rmk then
                ring:RemoveMaskTexture(rmk)
                ring.hsMasked = nil
            end
            ring:Show()

            -- No unanimity glow. The tree had four visual channels at
            -- once - dim/bright, ring colour, glow, badge - and the
            -- glow was the redundant one: it meant "all of them take
            -- this", which the badge already states as 8/8. Removing a
            -- channel that duplicates a number makes the remaining
            -- three mean something.
            --
            -- AND THEN THE BADGE BECAME THE REDUNDANT ONE. Two rules
            -- were written months apart and both shipped: this one
            -- made the badge the "how many" channel, and the rate rule
            -- above kept a percentage on every MARKED node even at
            -- 100%. So a marked node drew "14" in a chip on the icon
            -- and "93%" directly beneath it - one fact, twice, in two
            -- notations.
            --
            -- The percentage is the one that survives. The badge no
            -- longer says 8/8 as the argument above assumes; it says
            -- "14", and a bare number on artwork could be a rank, a
            -- point count or a node id. It also sits ON the icon,
            -- which is where the collision was. Three signals still:
            -- dim = agreement, ring = difference, rate = how many.


            hotN = hotN + 1
            local hot = c.hots[hotN]
            if not hot then
                hot = CreateFrame("Button", nil, c)
                hot:SetScript("OnLeave", function() GameTooltip:Hide() end)
                c.hots[hotN] = hot
            end
            hot:SetSize(size + 4, size + 4)
            hot:ClearAllPoints()
            hot:SetPoint("CENTER", tex, "CENTER")
            hot.sid, hot.label = n.spellID, (m and m.name) or n.name
            hot:SetScript("OnEnter", function(s)
                T.TipOwner(s, "ANCHOR_RIGHT")
                local shown = s.sid
                    and pcall(GameTooltip.SetSpellByID, GameTooltip, s.sid)
                if not shown then
                    GameTooltip:ClearLines()
                    GameTooltip:AddLine(tostring(s.label or "Talent"), 1, 0.82, 0)
                end
                GameTooltip:Show()
            end)
            hot:Show()
        end
    end
    return c
end

-- ============================================================
-- BUILD tab
-- ============================================================

local function SpellName(id)
    if not id or id == 0 then return "(varies)" end
    return Call(C_Spell and C_Spell.GetSpellName, id) or ("spell " .. id)
end

-- ---- what to change -------------------------------------------------
--
-- The findings block that leads Build and Execution. Written twice,
-- nearly identically, within an hour of each other - which is exactly
-- the "every tab invents its own card" problem, committed by the person
-- complaining about it.
--
-- One implementation, so the two tabs cannot drift: same rank numbers,
-- same evidence phrasing, same panel, same filter. `evidence` differs
-- because "13 of 15 take it" and "13 of 15 agree" are about different
-- things - a talent is taken, a rate is agreed on.
local function DrawWhatToChange(y, area, evidenceWord)
    -- The list the strip counts (NS.ReviewFindings, PX3): a finding we
    -- cannot see well enough to judge never headlines a tab.
    local mine = NS.ReviewFindings and NS.ReviewFindings(area) or {}
    if #mine == 0 then return y end

    -- A CAPPED FINDING CANNOT SIT UNDER AN IMPERATIVE.
    --
    -- When the reference is blended or cannot be matched to the
    -- player's spellbook, Priorities() marks every execution finding
    -- `limit` and strips its action, with the reason written down one
    -- screen up: "an action is an imperative, and the whole point of
    -- the limit is that we have not earned the right to issue one."
    -- This block then put those same findings under a heading reading
    -- WHAT TO CHANGE, which is an imperative in three words, and
    -- dropped the limit on the floor.
    --
    -- A live screenshot showed the result: the banner said nothing on
    -- the tab was scored, all three evidence tiles said "not scored",
    -- the Overview card said "not comparable" - and the tab still
    -- opened with "01 Void Volley, 0.5 per minute against their 7.4".
    -- Overview was the honest one, rendering CANNOT COMPARE beside it.
    -- The tab that owns a finding must not be less careful than the
    -- summary of it.
    local capped = 0
    local why
    for _, pf in ipairs(mine) do
        if pf.limit then
            capped = capped + 1
            why = why or pf.limitWhy
        end
    end
    local allCapped = (capped == #mine)

    -- The same words Overview uses for the same states, so a reader
    -- moving between the two screens is not asked to learn a second
    -- vocabulary for one fact.
    local function limitWord(pf)
        if pf.limit == "DATA_QUALITY" then return "CANNOT COMPARE" end
        if pf.limit == "COMPARABILITY" then return "NOT A FAIR COMPARISON" end
        return nil
    end

    -- PX10: what the block shows, in coaching voice - not an imperative.
    y = TakeHeader(allCapped and "WORTH LOOKING AT" or "WHERE YOU DIFFER FROM TOP PLAYERS", y)
    local top = y
    -- Skipped when the tab banner has already said it. The heading
    -- changing from WHAT TO CHANGE to WORTH LOOKING AT, plus the badge
    -- on each row, still carries the state without a third sentence.
    if allCapped and why and not NS.__bannerSaidIt then
        -- Once for the group, as Priorities() already decided when it
        -- set limitWhy on the first of them only.
        local w; w, y = TakeRow(y)
        w.left:ClearAllPoints()
        w.left:SetPoint("TOPLEFT", 28, -2)
        w.left:SetWidth(CONTENT_W - 60)
        w.left:SetText(T.hex(T.muted,
            "Comparison limited - " .. tostring(why) .. "."))
        y = FitRow(w, y, 28)
    end
    for i = 1, #mine do
        local pf = mine[i]
        local r; r, y = TakeRow(y)
        Stripe(r, i)
        T.EvidenceRow(r, { icon = pf.icon, accent = T.border })   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
        -- The distribution behind a rate finding, on hover. Same data
        -- the sentence quotes, shown as a position in the field.
        if pf.p10 and pf.p90 then
            r.dist = { p10 = pf.p10, p50 = pf.p50, p90 = pf.p90,
                       n = pf.refN, mine = pf.mine }
            r.spellLabel = pf.title
        end
        r.left:SetText(string.format("%s   %s",
            T.hex(T.muted, string.format("%02d", i)),
            T.hex(T.text, tostring(pf.title or ""))))
        local lw = limitWord(pf)
        if lw then
            -- The limit displaces the evidence figure rather than
            -- joining it. "10 samples" beside a finding nothing can be
            -- concluded from reads as backing for it.
            r.right:SetText(T.hex(T.muted, lw))
        elseif pf.evidence then   -- [B 1.10.3] a finding's own figure, as written
            r.right:SetText(T.hex(T.reference, pf.evidence))
        elseif pf.agree and pf.samples then
            r.right:SetText(T.hex(T.reference, string.format(
                -- The finding's own word first: "skip them" counts players
                -- skipping, and the tab's "take it" there would say the
                -- opposite ("27 of 27 take it" for talents 27 skip).
                "%d of %d %s", pf.agree, pf.samples,
                pf.agreeWord or evidenceWord)))
        elseif pf.samples then
            r.right:SetText(T.hex(T.muted, string.format(
                "%d samples", pf.samples)))
        end
        -- How often it has come up (2.0 P1), beside its evidence.
        local recur = NS.RecurText and NS.RecurText(pf)
        if recur then
            local had = r.right:GetText()
            r.right:SetText(((had and had ~= "") and (had .. T.hex(T.muted, "   \194\183   ")) or "")
                .. T.hex(T.muted, recur))
        end
        if pf.detail and pf.detail ~= "" then
            local d; d, y = TakeRow(y)
            d.left:ClearAllPoints()
            d.left:SetPoint("TOPLEFT", 28, -2)
            d.left:SetWidth(CONTENT_W - 220)
            d.left:SetText(T.hex(T.text2, tostring(pf.detail)))
            y = FitRow(d, y, 28)
        end
    end
    y = y - 6
    SectionPanel(top, y, nil)
    return y - T.margin
end


-- (moved to UI_Build.lua - see the UI split note at the top of this file)

-- (moved to UI_Execution.lua - see the UI split note at the top of this file)

-- ============================================================

-- a read-only box you can select and copy from
local loadoutBox
function NS.LoadoutBox(text)
    if not loadoutBox then
        loadoutBox = CreateFrame("Frame", nil, content)
        loadoutBox.round = T.Round(loadoutBox, "round10", T.bg, T.border)
        loadoutBox.bg = T.Fill(loadoutBox, T.bg, 0)
        loadoutBox.bg:SetAllPoints()
        --   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
        local eb = CreateFrame("EditBox", nil, loadoutBox)
        eb:SetMultiLine(true)
        eb:SetFontObject("GameFontHighlightSmall")
        -- level with the box's middle for a one-line code; two lines fit too
        eb:SetPoint("TOPLEFT", 14, -14)
        eb:SetPoint("BOTTOMRIGHT", -14, 4)
        eb:SetAutoFocus(false)
        -- NO LENGTH CAP. An EditBox defaults to 255 characters, and a
        -- talent loadout string for a fully specced tree runs past that
        -- on several classes - so the box silently truncated the import
        -- and the player pasted a string the game rejected. It looked
        -- like the addon exported a broken build; it exported a fine one
        -- and then cut it off on the way to the screen.
        eb:SetMaxLetters(0)
        -- Click anywhere to select the whole thing. Ctrl+A works, but
        -- the box is read-only and looks like a label, so nobody thinks
        -- to click into it first.
        eb:SetScript("OnMouseUp", function(s)
            s:SetFocus()
            s:HighlightText()
        end)
        eb:SetScript("OnEscapePressed", function(s) s:ClearFocus() end)
        eb:SetScript("OnEditFocusGained", function(s) s:HighlightText() end)
        -- read-only: put the text back if anything edits it
        eb:SetScript("OnTextChanged", function(s, user)
            if user and s.__locked and s:GetText() ~= s.__locked then
                s:SetText(s.__locked)
                s:HighlightText()
            end
        end)
        loadoutBox.eb = eb
    end
    -- 10d: the code in the look's font, as Quick Wins' box; the label font
    -- where Outfit isn't used. Set on every draw, so it moves to Outfit
    -- with the labels when the files arrive (T.WarmFonts redraws)
    local eb = loadoutBox.eb
    local path, flags = T.MEDIA .. T.FONTS.regular, ""
    if not (T.CanUseOwnFont and T.CanUseOwnFont()) then path, flags = T.LabelFont() end
    if path then pcall(eb.SetFont, eb, path, T.type.label, flags or "") end
    eb.__size = T.type.label
    loadoutBox.eb.__locked = text
    loadoutBox.eb:SetText(text or "")
    return loadoutBox
end

local function DrawError(msg)
    Reset()
    local r = TakeRow(-4)
    r.left:SetText(T.hex(T.danger, "Hindsight hit an error while drawing:"))
    local r2; r2, _ = TakeRow(-26)
    r2.left:SetWidth(CONTENT_W - INSET * 2)     -- the row's own width
    r2.left:SetText(T.hex(T.text2, tostring(msg)))
    content:SetHeight(80)
    holder:SetHeight(80)
end

-- "2026-10-24" -> "Oct 24". Not os.date: the reference's own stamp.
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun",
                 "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
function NS.DataDateShort(stamp)
    local _, m, d = tostring(stamp or ""):match("^(%d+)-(%d+)-(%d+)$")
    m, d = tonumber(m), tonumber(d)
    if not (m and d and MONTHS[m]) then return tostring(stamp or "?") end
    return MONTHS[m] .. " " .. d
end

function NS.Refresh()
    -- The broker first, and outside the shown check: a bar block should
    -- be right whether or not the window is open.
    if NS.UpdateBroker then pcall(NS.UpdateBroker) end
    if not f:IsShown() then return end
    local ok, err = pcall(NS.RefreshInner)
    if not ok then
        DrawError(err)
        print("|cff7a5af8Hindsight|r error: " .. tostring(err))
    end
end

-- ============================================================
-- OVERVIEW
-- ============================================================
-- The first screen should answer "what should I fix", not present a
-- dashboard. Three scores for orientation, then the findings ranked by
-- how confident we are in them.


-- (moved to UI_Timeline.lua - see the UI split note at the top of this file)


-- (moved to UI_Settings.lua - see the UI split note at the top of this file)

-- (moved to UI_Overview.lua - see the UI split note at the top of this file)

-- (moved to UI_Survival.lua - see the UI split note at the top of this file)

function NS.RefreshInner()
    Reset()
    -- 1.10.3: the shared lead cards, range bars, legends and folds
    T.HideShared()
    if loadoutBox then loadoutBox:Hide() end
    for _, c in ipairs(content.cards or {}) do c:Hide() end
    for _, c in ipairs(content.mmTiles or {}) do c:Hide() end
    for _, c in ipairs(content.ovCards or {}) do c:Hide() end
    -- One container, one hide. The four parallel loops that used to live
    -- here could only hide widgets they knew about, so anything created
    -- after they ran survived the tab switch and painted over the next
    -- tab - which is exactly how the prog strip's death dots turned up
    -- on EXECUTION and BUILD.
    if content.progStrip then content.progStrip:Hide() end
    -- Phase B's fix card is a named widget too: hidden here, or it
    -- would paint over whichever tab is opened next.
    if content.focusCard then content.focusCard:Hide() end
    -- Release 1, task 7: Coach Summary in Focus draws into one container
    if content.coachSummary then content.coachSummary:Hide() end
    if content.stayAlive then content.stayAlive:Hide() end
    if content.quickWins then content.quickWins:Hide() end
    if content.firstRun then content.firstRun:Hide() end
    if content.focusSettings then content.focusSettings:Hide() end
    -- the rail follows the switch (task 9: no sub-rows in Focus)
    if NS.LayoutRail then NS.LayoutRail() end
    for _, p in ipairs(content.stripPills or {}) do p:Hide() end
    -- The timeline's 30-second axis labels are named widgets too: without
    -- this they stayed painted over whichever tab opened next (caught by
    -- harness_render: seven labels on BUILD).
    for _, lb in ipairs(content.tlAxis or {}) do lb:Hide() end
    for _, c in ipairs(content.evCards or {}) do c:Hide() end
    for _, lb in ipairs(content.tlBossLbl or {}) do lb:Hide() end
    if content.runTimer then content.runTimer:Hide() end
    for _, st in ipairs(content.whyStrips or {}) do st:Hide() end
    if content.dmgChart then content.dmgChart:Hide() end
    -- The header must describe the reference the tabs BELOW it actually
    -- used. It read MyProfile - the unsegmented spec profile - and
    -- announced "24 sampled parses" while every comparison underneath
    -- ran on a hero bucket of 10. Three different numbers for one
    -- concept on one screen, with the largest at the top.
    local myProf, key, heroInfo = NS.HeroProfile()
    -- the data this pull is compared with: Heroic's on a Heroic pull (9c)
    local meta = NS.ActiveMeta and NS.ActiveMeta() or NS.ReferenceMeta or {}
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    dropdown.txt:SetText(sel and sel.name or "no data")
    local cls, spec = tostring(key):match("^(.-):(.*)$")
    -- HERO TREE LEADS, spec second.
    --
    -- The hero tree IS the comparison population. A Voidweaver and an
    -- Archon are the same spec and different references, and reading
    -- "Shadow Priest" at the top of a screen built from Archon parses
    -- tells you the half that does not distinguish them.
    --
    -- It falls back to the spec when the tree is unknown, rather than
    -- showing a blank identity: a header that sometimes has no title is
    -- worse than one that is sometimes less specific.
    local hName
    if NS.HeroProfile then
        local _, _, hInfo = NS.HeroProfile()
        hName = hInfo and hInfo.name
    end
    local specText = spec and (spec .. " " .. cls) or tostring(key)
    -- 1.10.3 (B10): "Flameshaper · Preservation Evoker", the spec in
    -- secondary text on the same line. No class colour: a Monk's or an
    -- Evoker's is green, and there is no green anywhere (fix 11).
    specLabel:SetText(hName and (hName .. T.hex(T.text2, "   " .. specText))
        or specText)
    -- The spec moves into the context line beneath, where it sits with
    -- the rest of the provenance rather than competing with the tree.
    NS._headerSpecText = specText
    -- 1.10.3 (fix 8): the data's age is quiet text, "data from Oct 24".
    -- It was red with "update Hindsight" on every tab: red means deaths,
    -- and that was an instruction. Settings keeps the full date and age.
    -- WHO YOU ARE COMPARED WITH, NAMED, FIRST (2026-09-28).
    --
    -- History kept short: the header once claimed 10 players for numbers
    -- built from 3 cast logs (P1-3), so it states both populations; it
    -- names the axis a mixed reference is missing ("both hero trees"),
    -- and it says when the player's tree is a minority. It read "25
    -- reference players · mythic · 17 logs with cast data" above a Build
    -- tab saying "43 of 43" - true, but the reader had to work out whose
    -- 25. Now: "vs 25 Shado-Pan players · 17 with cast logs · mythic".
    -- 1.10.3 (B10): one line, as the mock-up: "Compared with 25 top
    -- Flameshaper players on Mythic · 20 with cast logs · data from Oct 24".
    local who
    local onDiff = ""
    do
        local df = (myProf or {}).difficulty
        if type(df) == "string" and df ~= "" then
            onDiff = " on " .. df:sub(1, 1):upper() .. df:sub(2)
        end
    end
    do
        local all = tonumber((myProf or {}).samples)
        local matched = heroInfo and (heroInfo.mode == "hero" or heroInfo.mode == "thin")
        local mine = matched and tonumber(heroInfo.samples)
        if mine and heroInfo.name then
            who = string.format("Compared with %d top %s players%s", mine, heroInfo.name, onDiff)
            -- HOW THE TREE WAS KNOWN (moved from the Reference panel, B4
            -- cleanup). Said only when it is NOT declared: a tree inferred
            -- from casts is the weakest route - an argument from absence -
            -- and the reader should know the comparison rests on it. A
            -- qualifier on the declared route is noise; its absence is the
            -- signal (harness_heroconfidence).
            local hi = heroInfo
            if hi.confidence == "cast" then
                who = who .. "  \194\183  tree inferred from casts"
            elseif hi.confidence == "build" then
                who = who .. "  \194\183  tree inferred from talents"
            end
            -- A minority tree, stated as a fact rather than a label:
            -- off-meta is a legitimate thing to be.
            if all and all > 0 and mine * 2 < all then
                who = who .. string.format("  ·  %d of %d top players run your tree",
                    mine, all)
            end
        elseif heroInfo and heroInfo.mode == "unsegmented" then
            who = string.format("Compared with %s top players, both hero trees%s", tostring(all or "?"), onDiff)
        else
            who = string.format("Compared with %s top players%s", tostring(mine or all or "?"), onDiff)
        end
    end
    local castTxt = ""
    do
        local cp
        if NS.CastProfile then cp = NS.CastProfile() or {} else cp = myProf or {} end
        local cs = tonumber(cp.castSamples or cp.openerSamples)
        if cs then castTxt = string.format("  ·  %d with cast logs", cs) end
    end
    local keyTxt = ((((myProf or {}).keystone or {}).min and myProf.keystone.max)
            and ((myProf.keystone.min == myProf.keystone.max)
                and string.format("  \194\183  key %d", myProf.keystone.min)
                or string.format("  \194\183  keys %d-%d", myProf.keystone.min,
                    myProf.keystone.max))
            or "")
    -- task 14: compared with Mythic top players by the setting, in amber
    local benchWho = NS.CoachBenchmarked and NS.CoachBenchmarked() or false
    -- THE SAME WARNING AS FOCUS (Dec 29): Focus said "Data is from an
    -- older patch, 12.1.5" while this line said only "data from Dec 28".
    -- Both screens say it, in the same words, from NS.DataWarning. This
    -- line always compares with top players, so it is never left out.
    local ddWarn = NS.DataWarning and NS.DataWarning() or nil
    subtitle:SetText(T.hex(benchWho and T.gold or T.muted, who) .. T.hex(T.muted, string.format("%s%s  \194\183  data from %s",
        castTxt, keyTxt, NS.DataDateShort(meta.generated)))
        .. (ddWarn and (T.hex(T.muted, "  \194\183  ") .. T.hex(T.text2, ddWarn)) or ""))
    -- Focus: boss, difficulty and what you are compared with; the line
    -- above (sample size, data date) moves into the tooltip
    local headTip = NS.UI.header and NS.UI.header.tip
    local focusSub = NS.UI.header and NS.UI.header.focus
    if NS.ViewMode() == "focus" and headTip and focusSub then
        local parts = {}
        if sel and sel.name then parts[1] = sel.name end
        local okK, _, rec = pcall(NS.SelectedDeathKey or function() end)
        rec = okK and rec or nil
        local diff
        if sel and sel.kind == "dungeon" then
            local runs = rec and rec.runs
            local last = type(runs) == "table" and runs[#runs]
            diff = (last and tonumber(last.level)) and ("+" .. tonumber(last.level)) or "Mythic+"
        else
            diff = rec and rec.difficultyName
            if not diff and NS.SelectedPull then
                local okP, sp = pcall(NS.SelectedPull)
                diff = okP and sp and NS.DifficultyName and NS.DifficultyName(sp.difficultyID) or nil
            end
        end
        if diff then parts[#parts + 1] = diff end
        local cmp = NS.CoachComparison and NS.CoachComparison() or "Your own deaths"
        local cmpText = "compared with " .. cmp:sub(1, 1):lower() .. cmp:sub(2)
        -- task 14: a Heroic or Normal pull compared with Mythic top players,
        -- by the setting: "compared with top players on Mythic", in amber
        local bench = NS.CoachBenchmarked and NS.CoachBenchmarked() or false
        if not bench then parts[#parts + 1] = cmpText end
        -- the data's age matters only when the screen compares with top
        -- players (owner, after task 8); your own deaths need no data
        local warn = cmp ~= "Your own deaths" and NS.DataWarning and NS.DataWarning() or nil
        local line = T.hex(T.muted, table.concat(parts, "  \194\183  "))
        if bench then
            line = (#parts > 0 and (line .. T.hex(T.muted, "  \194\183  ")) or "") .. T.hex(T.gold, cmpText)
        end
        if warn then line = line .. T.hex(T.muted, "  \194\183  ") .. T.hex(T.text2, warn) end
        focusSub:SetText(line)
        focusSub:Show()
        subtitle:Hide()
        local age = NS.DataAgeDays and NS.DataAgeDays()
        local dated = "Data from " .. NS.DataDateShort(meta.generated)
        if age then dated = dated .. (age >= 1 and (", " .. NS.Plural(math.floor(age), "day") .. " old") or ", today") end
        local patch = NS.DataPatch and NS.DataPatch()
        if patch then dated = dated .. ", patch " .. patch end
        headTip.tip = { "Top players' data", who .. castTxt .. keyTxt, dated }
        if warn then headTip.tip[#headTip.tip + 1] = warn end
        local w = math.max(specLabel:GetStringWidth() or 0, focusSub:GetStringWidth() or 0)
        headTip:SetWidth(math.max(40, math.ceil(w)))
        headTip:Show()
    else
        if headTip then headTip:Hide() end
        if focusSub then focusSub:Hide() end
        subtitle:Show()
    end

    local y = -4

    -- THE DEMO BANNER, ABOVE EVERYTHING ELSE ON THE TAB.
    --
    -- First, because it changes what every number below it means. The
    -- hero caveat under it qualifies the reference; this one says the
    -- PULL is invented - the deaths, the casts, the session, the pull
    -- history. It names the way out, because a player who does not know
    -- they are in demo mode also does not know the command to leave.
    --
    -- The rail tag is set here too, so one condition drives both and
    -- they cannot disagree.
    local inDemo = NS.DemoActive and NS.DemoActive()
    if NS.UI.demoTag then NS.UI.demoTag:SetShown(inDemo and true or false) end
    if inDemo then
        local d = content.demoBanner
        if not d then
            d = CreateFrame("Frame", nil, content)
            d.round = T.Round(d, "round8", T.panel, T.border)
            d.bg = T.Fill(d, T.text2, 0, "BACKGROUND")   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
            d.bg:SetAllPoints(d)
            d.rule = T.Fill(d, T.text2, 0, "ARTWORK")
            d.rule:SetPoint("TOPLEFT")
            d.rule:SetPoint("BOTTOMLEFT")
            d.rule:SetWidth(2)
            d.txt = T.Label(d, T.type.body, T.text)
            d.txt:SetPoint("LEFT", d, "LEFT", 14, 0)
            d.txt:SetPoint("RIGHT", d, "RIGHT", -8, 0)
            d.txt:SetJustifyH("LEFT")
            content.demoBanner = d
        end
        d:ClearAllPoints()
        d:SetPoint("TOPLEFT", 0, y)
        d:SetWidth(CONTENT_W)
        -- Names the scene ("DEMO - Windwalker Monk, Shado-Pan, on
        -- Sszorak") so every screenshot says what it shows.
        -- Shorter (2026-09-28): the same three facts - invented, not
        -- saved, how to leave - in a line a player takes in at a glance.
        d.txt:SetText(T.hex(T.text, (NS.DemoLabel and NS.DemoLabel()) or "DEMO DATA")
            .. T.hex(T.text2, "   \194\183  sample data, none of it yours, nothing saved"
                .. "  \194\183  ")
            .. T.hex(T.action, "/hind demo off")
            .. T.hex(T.text2, " to return to your own data."))
        local dh = math.max(22, math.ceil(d.txt:GetStringHeight() or 0) + 10)
        d:SetHeight(dh)
        d:Show()
        y = y - dh - T.gap
    elseif content.demoBanner then
        content.demoBanner:Hide()
    end
    -- THE WARNING GETS ITS OWN LINE.
    --
    -- Appending it made a sixth comma-segment on a row already carrying
    -- five facts, and the Shadow case ran to the window edge. Worse, it
    -- put a caveat in the same visual register as the data description,
    -- so the one line the reader most needs to notice looked like more
    -- metadata. A caveat is a different kind of statement from "24
    -- builds, generated Tuesday" and should not share its row.
    --
    -- Drawn as the first content row rather than a header line: the
    -- header has no vertical room under the subtitle before the tab
    -- strip, and this way it sits directly above the numbers it
    -- qualifies, on every tab.
    local warnTxt, warnCol
    if heroInfo and (heroInfo.mode == "nomatch"
        or heroInfo.mode == "unsegmented") then
        -- WORDING MATTERS MORE THAN THE COLOUR HERE.
        --
        -- "No reference for your hero tree" in red, on every tab, reads
        -- as "this addon does not support your build" - to a player
        -- running the most common build in the game. What is actually
        -- true is narrower and much less alarming: this encounter's
        -- sample was not split by hero tree, so the comparison is
        -- against the spec as a whole. That is a limit of the data, not
        -- a verdict on the player, and it is amber, not red.
        -- SHORTER, because two thirds of it is now said elsewhere.
        --
        -- It ran to two full lines: not split by hero tree, so the
        -- comparison is against the spec as a whole rather than the
        -- hero tree, figures shown but not scored. The header line has
        -- said "spec-wide reference" since the identity block was
        -- rebuilt, and the Overview's REFERENCE block says it again as
        -- a labelled row - so the banner was the third telling, at the
        -- top of every tab, in the widest row on screen.
        --
        -- What only the banner can say is the CONSEQUENCE: these
        -- figures include players of the other hero tree, which is why
        -- nothing is scored. That is one line, and it is the line a
        -- reader needs before they trust a talent count.
        -- "your whole spec, not <tree>" reads as a complaint about the
        -- encounter when <tree> is also the page headline. Lead with
        -- the encounter being right, so the sentence cannot be heard as
        -- saying the wrong fight was loaded, and say the population is
        -- ample - the reason nothing is scored is attribution, not
        -- volume, and "not scored" over 25 players and 10 cast logs
        -- reads as a shortage of data unless it says otherwise.
        -- Plain words (2026-09-28). The lead names THIS fight (a
        -- "spec-wide" wording was once read as "not for this boss"), and
        -- it says the data is plentiful - the limit is splitting by tree,
        -- not quantity. "Enough data, not enough attribution" said that
        -- in words a player should not have to decode.
        warnTxt = "This fight's reference mixes both hero trees. There's"
            .. " plenty of data, but it can't be split by tree, so figures"
            .. " are shown for shape, not compared with yours."
        if heroInfo.name then
            warnTxt = string.format(
                "This fight's reference mixes %s with the other hero"
                .. " tree. There's plenty of data, but it can't be split"
                .. " by tree, so figures are shown for shape, not"
                .. " compared with yours.",
                tostring(heroInfo.name))
        end
        -- WHOSE FIGURES THESE ARE. The population says which tree the
        -- top players run, and that is the most useful thing on the
        -- page for a player on the other one: it can be acted on
        -- before the next pull. Same count as the Overview finding.
        local sp = NS.HeroSplit and NS.HeroSplit(myProf)
        if sp and sp.total > 0 and not sp.topIsMine and sp.topName then
            warnTxt = string.format(
                "Top players here run %s (%d of %d). You play %s, so"
                .. " these are their figures: shown for reference,"
                .. " not compared with yours.",
                sp.topName, sp.topN, sp.total,
                tostring(sp.myName or heroInfo.name or "the other tree"))
        elseif sp and sp.total > 0 and sp.share < NS.HERO_BLEND_MIN_SHARE then
            warnTxt = string.format(
                "This reference mixes both hero trees: %d of %d top"
                .. " players here run %s. Figures are shown but not"
                .. " compared with yours until the data is split by tree.",
                sp.mine, sp.total,
                tostring(sp.myName or heroInfo.name or "yours"))
        end
        warnCol = T.text   -- 1.10.3: loud by brightness; gold is not a caveat colour
    elseif heroInfo and heroInfo.mode == "thin" then
        warnTxt = string.format(
            "Only %d %s parses behind this - thin, but it is your tree.",
            heroInfo.samples or 0, heroInfo.name or "matching")
        warnCol = T.text   -- 1.10.3: loud by brightness; gold is not a caveat colour
    end
    -- SAID ONCE PER TAB, AT THE TOP.
    --
    -- This banner states the reference limitation authoritatively, and
    -- the sections below it were each restating the same fact in their
    -- own words: the findings block prefaced itself with "Not scored -
    -- the reference for this encounter mixes both hero trees", the
    -- evidence caption explained blending again in a second sentence,
    -- and the cards carried "not scored" apiece. On a healer's
    -- EXECUTION tab that came to six statements of one fact before any
    -- number the reader came for.
    --
    -- The badges stay - they are two words, attached to the thing they
    -- qualify. The SENTENCES go, because this one already said it.
    NS.__bannerSaidIt = (warnTxt ~= nil)
    if warnTxt then
        local b = content.heroBanner
        if not b then
            b = CreateFrame("Frame", nil, content)
            b.bg = T.Fill(b, T.text2, 0.10, "BACKGROUND")
            b.bg:SetAllPoints(b)
            b.rule = T.Fill(b, T.text2, 0.9, "ARTWORK")
            b.rule:SetPoint("TOPLEFT")
            b.rule:SetPoint("BOTTOMLEFT")
            b.rule:SetWidth(2)
            -- T.type.body, not T.type.small. There is no `small` in the
            -- scale - it is metric, metricSm, title, body, label, micro,
            -- tiny - so this passed nil, and T.Label's `size or
            -- T.type.body` fallback caught it. The banner has been
            -- rendering at body size all along, by accident, and would
            -- have kept doing so silently if the scale ever changed
            -- underneath it. Say the size it actually uses.
            b.txt = T.Label(b, T.type.body, T.text2)
            b.txt:SetPoint("LEFT", b, "LEFT", 10, 0)
            b.txt:SetPoint("RIGHT", b, "RIGHT", -8, 0)
            b.txt:SetJustifyH("LEFT")
            content.heroBanner = b
        end
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 0, y)
        b:SetWidth(CONTENT_W)
        -- THE RULE IS THE WARNING. THE SENTENCE IS A SENTENCE.
        --
        -- Amber tint, amber rule and amber text made the widest object
        -- on every tab the caveat rather than the data - and the text
        -- colour was carrying no information the 2px rule beside it did
        -- not already carry. Both warn states use the same amber, so
        -- colouring the words distinguishes nothing; it only makes them
        -- harder to read at 11px on a tinted ground.
        --
        -- The marker stays at full strength, because a reader has to
        -- notice this exists. The words go back to body colour, because
        -- once noticed they have to be read.
        b.bg:SetColorTexture(warnCol[1], warnCol[2], warnCol[3], 0.06)
        b.rule:SetColorTexture(warnCol[1], warnCol[2], warnCol[3], 0.9)
        b.txt:SetText(T.hex(T.text2, warnTxt))
        -- MEASURE, DO NOT ASSUME 22.
        --
        -- The hero-tree notice is two lines at this width and the frame
        -- was a fixed 22px, so the label overflowed a box half its size
        -- and the first line was clipped away above the content edge -
        -- on the Build tab the banner read only "scored.", which is the
        -- tail of a sentence whose point was in the part that vanished.
        --
        -- The text is already anchored LEFT and RIGHT inside the frame,
        -- so it wraps to the real width and GetStringHeight reports what
        -- that wrapping actually needs. Anything that wraps has to be
        -- measured; a constant is a guess that happens to be right for
        -- one string.
        local th = math.ceil(b.txt:GetStringHeight() or 0)
        local bh = math.max(22, th + 10)
        b:SetHeight(bh)
        b:Show()
        y = y - bh - T.gap
    elseif content.heroBanner then
        content.heroBanner:Hide()
    end


    -- Through the table the tab files register into, not an if-chain:
    -- the renderers live in their own files now and this file cannot
    -- name them at load time. EXECUTION stays the fallback for an
    -- unrecognised tab name, exactly as the old else-branch had it.
    local drawFn = (NS.ViewMode() == "focus" and UI.focusDraws[NS.activeTab])
        or UI.draws[NS.activeTab] or UI.draws.EXECUTION
    y = drawFn(y)
    -- a Deep dive page that ends on an open fold: its card holds its rows
    if UI.DD and UI.DD.pending then y = UI.DD.Settle(y) end
    local h = math.max(1, -y + 20)
    content:SetHeight(h)
    holder:SetHeight(h)
    content:Show()

    -- FIT THE WINDOW TO WHAT IS IN IT - BUT ONLY ONCE PER SESSION.
    --
    -- The frame was a fixed 830px whatever the tab held, so a clean
    -- night - two pulls, no deaths - drew a third of a screen of
    -- content above half a screen of nothing. Empty space reads as
    -- "something failed to load", which is the opposite of the message
    -- a clean night should send.
    --
    -- Resizing per TAB fixed the emptiness and introduced something
    -- worse: the window jumped on every tab click, so the tab strip
    -- moved under the cursor mid-click. A window that changes size when
    -- you navigate inside it feels broken even when each individual
    -- size is correct. (Resolved below: the jump came from the CENTER
    -- anchor, not from per-tab sizing itself.)
    -- Per-tab height, window pinned by its TOP edge.
    --
    -- The session-wide ratchet fixed the tab strip jumping under the
    -- cursor, but at the cost the screenshots finally showed: open a
    -- tall tab once and OVERVIEW spends the rest of the session as a
    -- third of content over half a window of nothing - with the game
    -- bleeding through the translucent floor of the empty region.
    --
    -- The strip jumped because the frame is CENTER-anchored, so a
    -- resize moves BOTH edges. Re-anchoring by the top-left corner
    -- before the resize means only the bottom edge moves - the header
    -- and tab strip hold still - and per-tab sizing becomes safe.
    -- Each tab keeps its own ratchet so content growth inside a tab
    -- still never shrinks the window mid-read.
    -- 72, not 94: the tab strip that used to sit between the header and
    -- the content is a rail now, so the chrome above the scroll area is
    -- just the header. Left at 94 the window padded itself with 22px of
    -- nothing on every short tab.
    --
    -- The rail also sets a floor the old layout did not have - four tab
    -- rows plus the wordmark need room whatever the content does, or a
    -- clean night shrinks the window until the navigation is cut off.
    local CHROME = 72 + T.margin          -- header, then bottom margin
    -- #TABS, not 4: the rail grew a Settings entry and a hardcoded
    -- count would have let the window shrink until the last tab was
    -- cut off - the exact failure this floor exists to prevent.
    local RAIL_MIN = 74 + #TABS * 46 + T.margin
    -- SESSION HIGH-WATER MARK (1.9.0). Fit the tab on open; grow when a
    -- taller tab needs room; never shrink while the window is open; start
    -- fresh when it is closed. Pinned by its top edge, so only the bottom
    -- moves, and at most a few times a session. (A fixed 830 left a third
    -- of a short tab empty; per-tab sizing moved the window on every click.)
    local want = math.min(H, math.max(MIN_H, RAIL_MIN, h + CHROME))
    -- Focus keeps one size, so the window never jumps between its tabs
    if NS.ViewMode and NS.ViewMode() == "focus" then want = H end
    local target = math.max(f.hsHigh or 0, want)
    f.hsHigh = target
    if math.abs((f:GetHeight() or 0) - target) > 1 then
        local top, left = f:GetTop(), f:GetLeft()
        f:SetHeight(target)
        if top and left then
            -- offsets live in the frame's own scaled space; GetTop and
            -- GetLeft report effective coordinates, so divide by scale
            -- or a /hind scale user drifts on every tab switch
            local sc = f:GetScale() or 1
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left / sc, top / sc)
        end
    end

    -- a soft fade at the bottom edge when content continues below
    if not f.scrollFade then
        f.scrollFade = {}
        for i = 1, 6 do
            local t = T.Fill(f, T.bg, 0, "OVERLAY")
            -- Starts at the rail, not the window edge: the fade marks
            -- the bottom of the SCROLL area, and the rail is not in it.
            t:SetPoint("BOTTOMLEFT", SIDEBAR_W + T.margin,
                T.margin + (6 - i) * 3)
            t:SetPoint("BOTTOMRIGHT", -T.margin, T.margin + (6 - i) * 3)
            t:SetHeight(3)
            f.scrollFade[i] = t
        end
    end
    -- Derived, not queried. The scroll frame is anchored to the window
    -- edges, so its height does not reflect the SetHeight above until
    -- the next layout pass - reading it here showed the "more below"
    -- fade using the PREVIOUS tab's dimensions, one frame stale. The
    -- content only actually overflows when it wanted more than the
    -- window is allowed to grow to.
    -- THE SCROLL POSITION HAS TO BE CLAMPED, AND RESET ON A TAB CHANGE.
    --
    -- Nothing ever touched it. Scroll down on a long tab, switch to a
    -- short one, and the offset stays - so the panel draws its first
    -- rows above the top of the viewport and they are simply not there.
    -- The Overview lost its banner and the top half of all three cards
    -- that way, which reads as a rendering fault rather than as
    -- "you are scrolled down forty pixels".
    --
    -- It has always been able to happen; the rail made it likely,
    -- because the window changed height and every tab's content moved
    -- at once.
    local visible = math.max(1, scroll:GetHeight() or 1)
    local maxScroll = math.max(0, h - visible)
    if NS._resetScroll then
        scroll:SetVerticalScroll(0)
        NS._resetScroll = nil
    elseif (scroll:GetVerticalScroll() or 0) > maxScroll then
        scroll:SetVerticalScroll(maxScroll)
    end
    -- a button that opens a Deep dive section (UI.OpenSection): the page
    -- scrolled to that section's title, once, on the draw that asked
    local wantQ = NS._scrollToSection
    if wantQ then
        NS._scrollToSection = nil
        for _, sec in ipairs(UI.ddDrawn and UI.ddDrawn.sections or {}) do
            if sec.question == wantQ and tonumber(sec.y) then
                UI.scrolledTo = { question = wantQ, offset = math.max(0, math.min(maxScroll, -sec.y - 12)) }
                scroll:SetVerticalScroll(UI.scrolledTo.offset)
                break
            end
        end
    end

    local overflow = (h + CHROME) > H
    for i, t in ipairs(f.scrollFade) do
        t:SetAlpha(overflow and (0.16 * i) or 0)
    end

    NS.lastDraw = {
        rows = used.rows, headers = used.headers, trees = used.trees,
        height = h, contentW = content:GetWidth(),
        scrollW = scroll:GetWidth(), scrollH = scroll:GetHeight(),
        shown = content:IsShown(),
    }
end

-- ONE DRAW, ONE ANSWER (perf, owner, Dec 27). A page asked NS.Encounters()
-- for the same list dozens of times a draw (every SelectedEncounter), and
-- the recount of every boss's profiles was 70% of a page's time: Coach
-- Summary took about 23 ms on the owner's file, over a 60 fps frame. The
-- reference does not change while a page draws, so a draw keeps what it
-- worked out in NS.drawMemo, and drops it when the draw ends, error or not:
-- the next draw starts clean (the demo and a new SpecData change it
-- between draws).
do
    local drawPage = NS.RefreshInner
    function NS.RefreshInner(...)
        local outer = NS.drawMemo
        NS.drawMemo = outer or {}
        local ok, err = pcall(drawPage, ...)
        NS.drawMemo = outer
        if not ok then error(err, 0) end
    end
end

-- A short fade and rise on open. Cheap, native, and the single clearest
-- signal that a window was designed rather than assembled.
local intro = f:CreateAnimationGroup()
local fade = intro:CreateAnimation("Alpha")
fade:SetFromAlpha(0) fade:SetToAlpha(1)
fade:SetDuration(0.16) fade:SetSmoothing("OUT")
local rise = intro:CreateAnimation("Translation")
rise:SetOffset(0, -10) rise:SetDuration(0.16) rise:SetSmoothing("OUT")

-- exposed so the minimap button can jump straight to a tab
-- ============================================================
-- The shared surface, published last so every name above exists
-- ============================================================
-- The UI_*.lua tab files load after this one (see the .toc) and bind
-- these at their own load time. Publishing is one block in one place
-- so the surface can be read in ten seconds; a name a tab file needs
-- that is not on this list is a decision, not an accident.
UI.f, UI.content, UI.scroll = f, content, scroll
UI.CONTENT_W, UI.TREE_H, UI.CENTRED = CONTENT_W, TREE_H, CENTRED
UI.SetTab = SetTab
UI.ColX, UI.ColW = ColX, ColW
UI.INSET = INSET          -- where a full-width row starts, and how far short it stops
UI.SectionPanel, UI.RowDivider, UI.ColDivider = SectionPanel, RowDivider, ColDivider
UI.HeaderStripe = HeaderStripe
UI.Cells, UI.CellDividers = Cells, CellDividers
-- "top players 11.0 to 12.9" on a card, with the statistic one level
-- deeper (ruling 006, L2): hovering the band says what the range is.
function NS.RangeHover(bar, row, extra)
    if not (bar and bar.SetScript and bar.EnableMouse) then return end
    local n = row and tonumber(row.n)
    bar.hindsightRangeText = (n and string.format("Where 8 in 10 of %d logs fall", n)
        or "Where 8 in 10 top players fall") .. (extra and (". " .. extra) or "")
    bar:EnableMouse(true)
    bar:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        T.TipOwner(self, "ANCHOR_TOP")
        GameTooltip:ClearLines()
        GameTooltip:AddLine(self.hindsightRangeText or "", 0.8, 0.8, 0.85, true)
        GameTooltip:Show()
    end)
    bar:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
end

UI.TakeHeader, UI.TakeRow, UI.TakeNote = TakeHeader, TakeRow, TakeNote
UI.TakeBar, UI.TakeTree = TakeBar, TakeTree

-- ============================================================
-- DEEP DIVE'S PARTS (the Deep dive cleanup, Dec 26; docs/coach/look/
-- screens/deepdive). Deep dive is the proof behind Focus: each section
-- answers one question, its title is that question, one line under it is
-- the answer, and the proof sits under that. Explanations live in the "?"
-- beside the title (its tooltip), never on the page. Long lists are a
-- fold (T.Fold: open or closed is saved in HindsightCharDB.folds, a
-- setting, so it stays how the player left it). Every page records what
-- it drew in UI.ddDrawn (harness_deepdive).
-- ============================================================
local DD = {}
UI.DD = DD
DD.L = { disc = 24, q = 17, answer = 15, line = 13, chipH = 24, help = 20, gap = 14, chipGap = 8 }
-- ONE SPACE BETWEEN CARDS (owner, Dec 27 evening: "One spacing value
-- between all cards and folds (16 px); nothing touches"). A section's
-- panel reaches `over` above the y its title is given (SectionPanel: 4 +
-- 8), so every card on the page sits at y + over: a fold, a section. Each
-- returns its bottom less cardGap and over, so the next card's top is
-- cardGap under it, whatever the two are.
DD.L.cardGap, DD.L.over = 16, 12
DD.L.headGap = 12      -- title to chip, chip to "?" (owner, Dec 27 evening)
-- every section's title: its question, word for word as in the drawings
UI.DD_Q = {
    further = "Are you getting further each pull?",
    pulls = "Every pull, newest first",
    cooldowns = "Are you pressing your cooldowns at the right time?",
    mitigation = "Is your mitigation up?",
    casting = "Are you casting enough of each spell?",
    gaps = "Do you stop casting?",
    missing = "Which talents are you missing?",
    right = "Is your build right?",       -- Talents' section 1 (owner, Dec 27)
    tree = "Your tree against theirs",
    build = "Want to try a top player's build?",
    killed = "What killed you before the pull was lost?",
    lastDeath = "Your last death that counted: could you have lived?",
    defend = "When do top players defend on this boss?",
}
local DD_TONE = {
    amber = function() return T.gold, T.look.tileAmber end,
    green = function() return T.green, T.look.tileGreen end,
    grey = function() return T.text2, T.look.tileGrey end,
    coral = function() return T.coral, T.look.tileAmber end,
    -- the drawing's "4 to check" (DDTalents): a count to look at, not a fault
    blue = function() return T.blue, T.look.tileBlue end,
}
local function DDTake(kind, make)
    local p = T.SharedPool(content, "dd." .. kind)
    p.used = p.used + 1
    local w = p[p.used]
    if not w then w = make(); p[p.used] = w end
    w:ClearAllPoints()
    w:Show()
    return w
end
DD.Take = DDTake
local function DDLabel(size, weight)
    local fs = DDTake("label" .. size .. (weight or ""), function()
        local fs = T.Label(content, size, T.text, nil, weight)
        fs.hindsightDD = true      -- a Deep dive line (specsim reads each as its own row)
        return fs
    end)
    -- A POOLED LABEL STARTS PLAIN EVERY TIME (owner's review of cd1916b:
    -- Stay Alive's headers and sources drawn off their columns). The pool
    -- is shared by every page, and a label one page centred or set right
    -- (Coach Summary's bar numbers, an axis's end) kept it on the next.
    fs:SetJustifyH("LEFT")
    if fs.SetJustifyV then fs:SetJustifyV("TOP") end
    if fs.SetWordWrap then fs:SetWordWrap(true) end
    return fs
end
DD.Label = DDLabel
-- a tooltip of plain lines on any frame
local function DDTip(f, lines)
    f.ddTip = lines
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(s)
        if not (GameTooltip and s.ddTip and s.ddTip[1]) then return end
        T.TipOwner(s, "ANCHOR_TOP")
        GameTooltip:ClearLines()
        for i, line in ipairs(s.ddTip) do
            if i == 1 then GameTooltip:SetText(line, 1, 1, 1, 1, true)
            else GameTooltip:AddLine(line, 0.8, 0.8, 0.85, true) end
        end
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
end
DD.Tip = DDTip

-- the page starts: what it draws is recorded here
function DD.Begin(tab)
    DD.pending = nil
    UI.ddDrawn = { tab = tab, sections = {}, folds = {}, top = nil, chips = {} }
    return UI.ddDrawn
end
local function DDCur() local d = UI.ddDrawn; return d and d.sections[#d.sections] end

-- a line above the sections, not a section (Stay Alive's counts). good:
-- a second line under it, in green (owner, Dec 27 evening: "hasn't
-- killed you" on its own line, so the counts stay one line)
function DD.Top(y, text, good)
    local fs = DDLabel(DD.L.answer)
    fs:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y)
    fs:SetWidth(CONTENT_W - 2 * INSET)
    fs:SetText(T.hex(T.text, text))
    if UI.ddDrawn then UI.ddDrawn.top = { text = text, y = y, fs = fs } end
    local bot = y - math.max(20, math.ceil(fs:GetStringHeight() or 0))
    if good and good ~= "" then
        local g = DDLabel(DD.L.answer)
        g:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, bot - 6)
        g:SetWidth(CONTENT_W - 2 * INSET)
        g:SetText(T.hex(T.green, good))
        if UI.ddDrawn then UI.ddDrawn.top.good, UI.ddDrawn.top.goodY = good, bot - 6 end
        bot = bot - 6 - math.max(20, math.ceil(g:GetStringHeight() or 0))
    end
    if UI.ddDrawn then UI.ddDrawn.top.bottom = bot end
    -- the first card under it starts cardGap below the line
    return bot - DD.L.cardGap - DD.L.over
end

-- a section's head: its number, the question word for word, a chip, and
-- "?" with the section's explanation as a tooltip. o.chip, o.tone
-- (amber, green, grey, coral), o.help (lines)
function DD.Section(y, n, question, o)
    o = o or {}
    y = DD.Settle(y)
    local L = DD.L
    local disc = DDTake("disc", function()
        local f = CreateFrame("Frame", nil, content)
        f:SetSize(L.disc, L.disc)
        f.round = T.Round(f, "pill", T.look.barEmpty, nil)
        f.num = T.Label(f, 13, T.text, nil, "semibold")
        f.num:SetPoint("CENTER")
        f.num:SetJustifyH("CENTER")
        f.hindsightDD = true
        return f
    end)
    disc:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y)
    disc.num:SetText(tostring(n))
    -- THE TITLE IS CENTRED ON ITS NUMBER (owner, Dec 27 evening): its
    -- line, as drawn (its measured height), centred on the circle's
    -- centre. The chip and "?" sit L.headGap after the title as drawn: its
    -- measured width, not an estimate.
    local q = DDLabel(L.q, "semibold")
    local tx = INSET + L.disc + 12
    if q.SetWordWrap then q:SetWordWrap(false) end
    q:SetWidth(CONTENT_W)            -- wide while it is measured: never cut
    q:SetText(T.hex(T.text, question))
    local qw = q.GetUnboundedStringWidth and q:GetUnboundedStringWidth() or nil
    qw = tonumber(qw) or tonumber(q:GetStringWidth())
    if not qw or qw <= 0 then qw = T.SafeWidth(question, L.q) end
    qw = math.ceil(qw)
    q:SetWidth(qw + 2)
    local mid = y - L.disc / 2       -- the circle's centre: the head's line
    local qh = tonumber(q:GetStringHeight()) or 0
    if qh <= 0 then qh = L.q end
    q:SetPoint("TOPLEFT", content, "TOPLEFT", tx, math.floor(mid + qh / 2 + 0.5))
    local x = tx + qw + L.headGap
    local rec = { n = n, question = question, chip = o.chip, help = o.help, y = y, answer = nil,
        disc = disc, title = q, titleX = tx, titleW = qw, titleH = qh, mid = mid }
    if o.chip and o.chip ~= "" then
        local chip = DDTake("chip", function()
            local t = T.Tag(content)
            t.txt.__one = true
            t.hindsightDD = true
            return t
        end)
        local c, tint = (DD_TONE[o.tone or "grey"] or DD_TONE.grey)()
        local w = chip:Set(o.chip, c, tint)
        -- green means fixed or on track (LOOK.md); marked so the colour
        -- harness can tell it from a stray green
        chip.hindsightGreen = (o.tone == "green") and "on track" or nil
        local chH = (chip.GetHeight and tonumber(chip:GetHeight())) or L.chipH
        chip:SetPoint("TOPLEFT", content, "TOPLEFT", x, math.floor(mid + chH / 2 + 0.5))
        rec.chipX, rec.chipW, rec.chipFrame = x, w, chip
        x = x + w + L.headGap
    end
    if o.help and o.help[1] then
        local hb = DDTake("help", function()
            local f = CreateFrame("Frame", nil, content)
            f:SetSize(L.help, L.help)
            f.round = T.Round(f, "pill", T.look.tileGrey, T.border)
            f.txt = T.Label(f, 12, T.text2, nil, "semibold")
            f.txt:SetPoint("CENTER")
            f.txt:SetText("?")
            f.hindsightDD = true
            return f
        end)
        hb:SetPoint("TOPLEFT", content, "TOPLEFT", x, math.floor(mid + L.help / 2 + 0.5))
        rec.helpX = x
        hb.txt:SetText("?")       -- written on every draw (harness_render: no stale text)
        DDTip(hb, o.help)
        rec.helpFrame = hb
    end
    if UI.ddDrawn then UI.ddDrawn.sections[#UI.ddDrawn.sections + 1] = rec end
    return y - L.disc - 10
end

-- the answer, in plain words, one line under the title
function DD.Answer(y, text)
    local fs = DDLabel(DD.L.answer)
    fs:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y)
    fs:SetWidth(CONTENT_W - 2 * INSET)
    fs:SetText(T.hex(T.text, text))
    local cur = DDCur()
    if cur then cur.answer, cur.answerY = text, y end
    return y - math.max(20, math.ceil(fs:GetStringHeight() or 0)) - 8
end

-- a short line of proof (a caption, a total)
function DD.Line(y, text, colour, x, w)
    local fs = DDLabel(DD.L.line)
    fs:SetPoint("TOPLEFT", content, "TOPLEFT", x or INSET, y)
    fs:SetWidth(w or (CONTENT_W - 2 * INSET))
    fs:SetText(T.hex(colour or T.text2, text))
    local cur = DDCur()
    if cur then cur.lines = cur.lines or {}; cur.lines[#cur.lines + 1] = text end
    fs.hindsightGreen = nil
    return y - math.max(18, math.ceil(fs:GetStringHeight() or 0)) - 4, fs
end

-- a folded list: "title · count", one line of summary, Show. Open or
-- closed is saved (T.Fold). Returns open, y
function DD.Fold(y, key, title, count, summary, default)
    y = DD.Settle(y)
    -- a card like a section's panel: its top at y + over (DD.L)
    local L = DD.L
    local top = y + L.over
    y = top
    local f, open, h = T.Fold(content, { x = 0, y = y, w = CONTENT_W, key = key, title = title,
        count = count, detail = summary, default = default and true or false })
    f.hindsightFold = { key = key, count = count }
    -- a pooled fold keeps no tag from its last use: only Casting's opener
    -- fold sets it again (follow-up 1; the L14(d) exemption, 14.21(2))
    f.hindsightOpener = nil
    if f.detail then f.detail.hindsightOpener = nil end
    local rec = { key = key, title = title, count = count, summary = summary, open = open, y = top,
        section = DDCur() and DDCur().n, fold = f }
    if UI.ddDrawn then UI.ddDrawn.folds[#UI.ddDrawn.folds + 1] = rec end
    if open then
        -- ITS ROWS DRAW INSIDE IT (owner, Dec 27 evening: "Open folds: their
        -- rows draw inside the fold's own card, which grows to hold them,
        -- not loose below it"). They start under its head; DD.Settle grows
        -- the card to the y they end at, at the next card or the page's end.
        DD.pending = { fold = f, top = top, rec = rec }
        return open, top - h
    end
    rec.h = h
    return open, top - h - L.cardGap - L.over
end

-- an open fold's card, grown to hold its rows: y is under the last of them
-- (with the rows' own closing gap, T.gap, as the card's inner margin). The
-- next card goes cardGap below it. Called by the next card (DD.Section,
-- DD.Fold) and at the page's end (UI.lua's draw).
function DD.Settle(y)
    local pd = DD.pending
    if not pd then return y end
    DD.pending = nil
    local h = math.max(T.FOLD_H, math.ceil(pd.top - y))
    -- the card is a panel behind the page (SectionPanel, on the content's
    -- background layer), as a section's is: the fold's own fill is on its
    -- frame, above the content, and would cover the rows' text. Its frame
    -- grows with it (no fill of its own now) so its box is the card's.
    if pd.fold.round and pd.fold.round.SetShown then pd.fold.round:SetShown(false) end
    pd.fold:SetHeight(h)
    SectionPanel(pd.top - 8, pd.top - h + 6, nil)
    pd.rec.h, pd.rec.rowsEnd = h, y
    return pd.top - h - DD.L.cardGap - DD.L.over
end

-- chips in a row that wrap to the next when they don't fit (the plan's
-- times). items: { text, ... }. Returns y under the last row
function DD.Chips(y, items, x0, w)
    local L = DD.L
    local x, top = x0 or INSET, y
    local right = (x0 or INSET) + (w or (CONTENT_W - 2 * INSET))
    for _, text in ipairs(items or {}) do
        local chip = DDTake("timechip", function()
            local t = T.Tag(content)
            t.txt.__one = true
            t.hindsightDD = true
            return t
        end)
        local cw = chip:Set(text, T.text, T.look.tileGrey)
        if x > (x0 or INSET) and x + cw > right then
            x, top = (x0 or INSET), top - L.chipH - 6
        end
        chip:SetPoint("TOPLEFT", content, "TOPLEFT", x, top)
        if UI.ddDrawn then UI.ddDrawn.chips[#UI.ddDrawn.chips + 1] = { text = text, x = x, y = top } end
        x = x + cw + L.chipGap
    end
    return top - L.chipH - 8, x
end

-- a plain button with a label; returns it
function DD.Button(text, x, y, onClick)
    local b = DDTake("button", function()
        local lb = T.LinkButton(content, text, 26)
        return lb
    end)
    b:SetLabel(text)
    b:SetPoint("TOPLEFT", content, "TOPLEFT", x, y)
    b:SetScript("OnClick", onClick)
    return b
end

-- the panel behind a section, from its title to its last line
function DD.Close(yTop, yBot)
    SectionPanel(yTop + 4, yBot + 6, nil)
    return yBot - DD.L.cardGap - DD.L.over
end
UI.FitRow, UI.Badge, UI.Stripe = FitRow, Badge, Stripe
UI.SpellName = SpellName
UI.DrawWhatToChange = DrawWhatToChange

-- Renderers not yet extracted register here the same way the extracted
-- ones do in their own files; each line leaves as its tab does.

function NS.SetTabPublic(name) SetTab(name) end

function NS.Toggle()
    if f:IsShown() then
        f:Hide()
    else
        -- Re-measure on open. The height holds at the session's tallest
        -- tab so navigating does not move the window, but that hold has
        -- to end somewhere or one look at a rough night's SURVIVAL tab
        -- leaves the window tall for the rest of the evening.
        f.sessionH = nil
        f:Show()
        NS.Refresh()
        pcall(function() intro:Stop() intro:Play() end)
    end
end

-- Open at the moment the information is actionable, and vanish when the
-- pull starts. An analysis window on screen during combat is clutter.
local ctx = CreateFrame("Frame")
ctx:RegisterEvent("READY_CHECK")
ctx:RegisterEvent("PLAYER_REGEN_DISABLED")
ctx:RegisterEvent("PLAYER_REGEN_ENABLED")
ctx:SetScript("OnEvent", NS.Guarded(function(_, event)
    -- Hiding in combat is PROTECTIVE and must not be opt-out along with
    -- auto-open. noAuto ships true, so gating both behind it meant the
    -- window never hid in combat for anybody by default - the exact
    -- behaviour the comment below calls "the fastest route to an
    -- uninstall". Handle the hide first, unconditionally.
    if event == "PLAYER_REGEN_DISABLED" then
        -- hide during combat and STAY hidden. In an M+ run combat drops
        -- every 30-60s between packs; a window that springs back each
        -- time is the fastest route to an uninstall.
        if f:IsShown() then f:Hide() end
        return
    end
    -- Everything below is auto-OPEN, which is what /hind auto governs.
    if HindsightDB and HindsightDB.noAuto then return end
    if event == "READY_CHECK" then
        -- Once per session. Ready checks come every pull on a prog
        -- night; the first one is the actionable moment, the rest are
        -- interruptions.
        if NS.readyOpened then return end
        local ok, diff = pcall(NS.BuildDiff)
        -- only interrupt when there is something worth acting on
        if ok and diff and diff.headlineKind ~= "success" then
            NS.readyOpened = true
            SetTab("OVERVIEW")
            f:Show()
            NS.Refresh()
        end
    end
end, "ui-ctx"))

-- saved window scale (set via /hind scale); DB may not exist yet at file
-- load, so apply at login as well
local scaleF = CreateFrame("Frame")
scaleF:RegisterEvent("PLAYER_LOGIN")

-- The window is a fixed 1120x830. On a 1366x768 laptop that is taller
-- than the screen, and SetClampedToScreen keeps it on-screen without
-- shrinking it - so the bottom of every tab was simply unreachable. The
-- remedy existed (/hind scale) but no one finds a slash command they
-- were never told about. Fit it on first open instead, and only then:
-- once the player has set a scale themselves, that choice is theirs.
function NS.FitToScreen(force)
    if HindsightDB and HindsightDB.scale and not force then return end
    local uiH = UIParent and UIParent:GetHeight()
    local uiW = UIParent and UIParent:GetWidth()
    if not uiH or not uiW or uiH <= 0 then return end
    -- Leave a little room so the frame is not flush against the edges.
    local need = math.min((uiH * 0.94) / H, (uiW * 0.94) / W)
    local fit = math.min(1, need)
    -- Below 0.5 the text stops being readable; a clipped window the
    -- player can drag beats an unreadable one they cannot.
    if fit < 0.5 then fit = 0.5 end
    if fit < 0.999 then
        f:SetScale(fit)
        if not HindsightDB then return end
        -- Remember it as an auto value, distinct from a chosen one, so a
        -- later resolution change can re-fit but a manual /hind scale is
        -- never overwritten.
        HindsightDB.autoScale = fit
        return fit
    end
end

scaleF:SetScript("OnEvent", function()
    local v = HindsightDB and tonumber(HindsightDB.scale)
    if v and v >= 0.5 and v <= 2 then
        f:SetScale(v)
    else
        local fit = NS.FitToScreen()
        if fit and NS.Print and not (HindsightDB and HindsightDB.autoScaleTold) then
            if HindsightDB then HindsightDB.autoScaleTold = true end
            NS.Print(string.format(
                "window scaled to %.0f%% to fit your screen - /hind scale 1.0"
                .. " to override", fit * 100))
        end
    end
    if NS.LayoutHeader then NS.LayoutHeader() end
end)

SetTab("OVERVIEW")
