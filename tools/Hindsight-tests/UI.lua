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

local W, H = 1120, 830
-- Floor for the fit-to-content resize below. Low enough that a clean
-- night does not pad itself out, high enough that the header, tab strip
-- and a couple of rows never crowd each other.
local MIN_H = 320
local CONTENT_W = W - T.margin * 2

local Call = NS.Call   -- shared helper, defined in Theme.lua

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

-- 0.97, not 0.90: over a boss room the content area was visibly
-- transparent, which reads as unfinished rather than sleek. Analysis
-- text needs a solid floor.
local bg = T.Fill(f, T.bg, 0.97)
bg:SetAllPoints()
T.Border(f, T.border, 0.55)
T.Corners(f, T.violet, 10, 1)

-- a single violet edge rather than a title bar
local edge = T.Fill(f, T.violet, 1, "BORDER")
edge:SetPoint("TOPLEFT")
edge:SetPoint("BOTTOMLEFT")
edge:SetWidth(3)

local title = T.Label(f, T.type.display, T.text, "GameFontNormalHuge", "semibold")
title:SetPoint("TOPLEFT", T.margin, -T.pad)
title:SetText("HINDSIGHT")

-- a hairline under the wordmark, the width of the word: small signature
local titleRule = T.Fill(f, T.violet, 0.8, "ARTWORK")
titleRule:SetPoint("TOPLEFT", T.margin, -T.pad - 26)
titleRule:SetSize(88, 2)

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
local specLabel = T.Label(f, T.type.title, T.violet, "GameFontNormalLarge", "medium")
local subtitle = T.Label(f, T.type.label, T.muted)

local function LayoutHeader()
    -- GetStringWidth returns 0 until the font resolves, so keep a
    -- sensible floor rather than stacking everything on the wordmark
    local w = (title.GetStringWidth and title:GetStringWidth()) or 0
    if w < 60 then w = 158 end
    local sepX = T.margin + w + 16
    headSep:ClearAllPoints()
    headSep:SetPoint("TOPLEFT", sepX, -T.pad - 1)
    specLabel:ClearAllPoints()
    specLabel:SetPoint("TOPLEFT", sepX + 18, -T.pad + 1)
    subtitle:ClearAllPoints()
    subtitle:SetPoint("TOPLEFT", sepX + 18, -T.pad - 20)
    titleRule:SetWidth(math.max(40, w * 0.62))
end
LayoutHeader()
NS.LayoutHeader = LayoutHeader

-- Encounter picker. The comparison is only honest against the fight the
-- data came from, so this belongs in the header, not a caveat at the end.
-- One rail: dropdown, settings, close - evenly spaced on the 8px grid
-- and sharing a baseline. These drifted apart because each was anchored
-- by eye against a different token, leaving 20px / 4px gaps and the
-- dropdown sitting 4px lower than the two buttons.
local HDR_BTN = 22
local dropdown = CreateFrame("Button", nil, f)
dropdown:SetSize(230, HDR_BTN)
dropdown:SetPoint("TOPRIGHT", -(T.gap * 3 + HDR_BTN * 2), -T.gap)
dropdown.bg = T.Fill(dropdown, T.panel, 1)
dropdown.bg:SetAllPoints()
T.Border(dropdown, T.border, 1)
dropdown.txt = T.Label(dropdown, T.type.label, T.text2)
dropdown.txt:SetPoint("LEFT", 8, 0)
dropdown.arrow = T.Label(dropdown, T.type.micro, T.muted)
dropdown.arrow:SetPoint("RIGHT", -8, 0)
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
                hd = T.Label(menu, T.type.tiny, T.voidblue)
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
dropdown:SetScript("OnEnter", function(s) s.txt:SetTextColor(unpack(T.text)) end)
dropdown:SetScript("OnLeave", function(s) s.txt:SetTextColor(unpack(T.text2)) end)
f:SetScript("OnHide", CloseMenu)

local cog = T.Button(f, 22, 22, nil,
    "Interface\\GossipFrame\\BinderGossipIcon")   -- gear glyph
cog:SetPoint("TOPRIGHT", -(T.gap * 2 + HDR_BTN), -T.gap)
cog:SetScript("OnClick", function()
    CloseMenu()
    if NS.ToggleSettings then NS.ToggleSettings() end
end)

local close = T.Button(f, 22, 22, nil,
    "Interface\\Buttons\\UI-StopButton")          -- close glyph
close:SetPoint("TOPRIGHT", -T.gap, -T.gap)
close:SetScript("OnClick", function() f:Hide() end)

-- ---- tabs ----------------------------------------------------------
-- BUILD / ROTATION / DEATHS were implementation categories. Players ask
-- "how am I doing", "what should I change", "what did I do", "why did I
-- die" - so the overview leads and the rest are named for the question
-- they answer.
local TABS = { "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL" }
NS.activeTab = "BUILD"
local tabButtons = {}

-- The talent the reader last clicked in a difference list. The lists
-- name a talent; the tree shows where it sits; nothing connected the
-- two, so the reader matched an icon by eye across sixty nodes. One
-- shared value turns two panels into one screen.
local focusTalent = nil


local function SetTab(name)
    -- Leaving BUILD drops the highlight. A ring still lit on a talent
    -- the reader clicked three tabs ago is a state they did not ask to
    -- keep and have no obvious way to clear.
    if name ~= "BUILD" then focusTalent = nil end
    NS.activeTab = name
    for n, b in pairs(tabButtons) do
        local on = (n == name)
        b.txt:SetTextColor(unpack(on and T.text or T.muted))
        b.underline:SetShown(on)
    end
    NS.Refresh()
end

local tabX = T.margin
for i, name in ipairs(TABS) do
    local b = CreateFrame("Button", nil, f)
    b:SetPoint("TOPLEFT", tabX, -56)
    b.txt = T.Label(b, T.type.body, T.muted, nil, "medium")
    b.txt:SetPoint("LEFT", 2, 0)
    b.txt:SetText(name)
    -- width follows the label so the gaps between tabs are even
    -- GetStringWidth returns 0 if the font hasn't resolved yet; never
    -- let a tab collapse below a clickable width
    local w = math.max(60, (b.txt.GetStringWidth and b.txt:GetStringWidth() or 0) + 4)
    b:SetSize(w, 26)
    b.underline = T.Fill(b, T.violet, 1, "ARTWORK")
    b.underline:SetPoint("BOTTOMLEFT", 0, 0)
    b.underline:SetSize(w, 2)
    -- (no glow under the active tab: the underline is enough, and the
    -- glow read as gamey on a panel whose job is to look like an
    -- instrument rather than a UI effect)
    tabX = tabX + w + 28
    b:SetScript("OnClick", function() SetTab(name) end)
    b:SetScript("OnEnter", function(s)
        if NS.activeTab ~= name then s.txt:SetTextColor(unpack(T.text2)) end
    end)
    b:SetScript("OnLeave", function(s)
        if NS.activeTab ~= name then s.txt:SetTextColor(unpack(T.muted)) end
    end)
    tabButtons[name] = b
end

local tabRule = T.Fill(f, T.border, 1, "ARTWORK")
tabRule:SetPoint("TOPLEFT", T.margin, -82)
tabRule:SetPoint("TOPRIGHT", -T.margin, -82)
tabRule:SetHeight(1)

-- ---- scrollable content -------------------------------------------
local scroll = CreateFrame("ScrollFrame", "HindsightScroll", f)
scroll:SetPoint("TOPLEFT", T.margin, -94)
scroll:SetPoint("BOTTOMRIGHT", -T.margin, T.margin)
local content = CreateFrame("Frame", nil, scroll)
content:SetSize(CONTENT_W, 1)
scroll:SetScrollChild(content)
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
        for _, w in ipairs(list) do w:Hide() end
        used[kind] = 0
    end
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
local function ColX(col) return (col and col.x) or 0 end
local function ColW(col) return (col and col.w) or CONTENT_W end

local function TakeHeader(text, y, col)
    used.headers = used.headers + 1
    local h = pool.headers[used.headers]
    if not h then
        h = T.SectionHeader(content, text)
        pool.headers[used.headers] = h
    end
    h.text:SetText(text)
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", ColX(col), y)
    h:SetWidth(ColW(col))
    h:Show()
    return y - 26
end

local function TakeRow(y, col)
    used.rows = used.rows + 1
    local r = pool.rows[used.rows]
    if not r then
        r = CreateFrame("Frame", nil, content)
        r:SetHeight(20)
        r.left = T.Label(r, T.type.body, T.text)
        r.left:SetPoint("LEFT", 0, 0)
        r.right = T.Label(r, T.type.body, T.text2)
        r.right:SetPoint("RIGHT", 0, 0)
        r.right:SetJustifyH("RIGHT")
        r.tile = T.IconTile(r, 20)
        r.tile:SetPoint("LEFT", 0, 0)
        r.hl = T.Fill(r, T.text, 0.04, "BACKGROUND")
        r.hl:SetAllPoints()
        r.hl:Hide()
        r:EnableMouse(true)
        pool.rows[used.rows] = r
    end
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", ColX(col), y)
    r:SetWidth(ColW(col))
    -- Height is state that survives a pool checkout, exactly like the
    -- anchors and handlers below. A row grown to fit a wrapped notice
    -- stayed tall when it was recycled into a one-line list item, which
    -- put a 40px gap in the middle of an otherwise even column.
    r:SetHeight(20)
    r.left:SetJustifyV("MIDDLE")
    r.tile:Hide()
    if r.pill then r.pill:Hide() end
    if r.dot then r.dot:Hide() end
    r.spellID = nil
    r:SetScript("OnEnter", function(s) s.hl:Show() end)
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
    -- Clear the click handler too. Rows are pooled across every tab, so
    -- a handler set on a Build difference row would still fire when the
    -- same frame was recycled into Survival - clicking a death would
    -- silently change which talent is highlighted. Handlers survive a
    -- pool checkout exactly like anchors and justification do, and this
    -- is the third time that has bitten.
    r:SetScript("OnMouseUp", nil)
    r.talentName = nil
    -- and the jump targets. A finding row recycled into another tab
    -- would otherwise still carry "go to BUILD" - clicking an unrelated
    -- line would navigate away, which is worse than a dead click
    -- because the reader cannot tell what they did wrong.
    r.jumpTo, r.jumpTalent = nil, nil
    if not r.stripe then
        r.stripe = T.Fill(r, T.text, 0.035, "BACKGROUND")
        r.stripe:SetAllPoints()
    end
    r.stripe:Hide()
    r:Show()
    return r, y - 24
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
    r.left:SetWidth(CONTENT_W - 10)
    r.left:SetJustifyH("LEFT")
    r.left:SetJustifyV("TOP")
    r.left:SetText(T.hex(color or T.muted, text))
    local h = r.left:GetStringHeight() or 0
    h = math.max(20, math.ceil(h) + 6)
    r:SetHeight(h)
    -- TakeRow already applied its fixed 24px step; correct it to the
    -- height this row really needs.
    return r, y + 24 - h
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
    local h = fs:GetStringHeight() or 0
    h = math.max(20, math.ceil(h) + 4)
    r:SetHeight(h)
    -- TakeRow already applied its fixed 24px step; correct it.
    return y + 24 - h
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
local TREE_H, DOT = 300, 5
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
            g.colOf, g.rowOf = {}, {}
            for i, v in ipairs(xs) do g.colOf[v] = i - 1 end
            for i, v in ipairs(ys) do g.rowOf[v] = i - 1 end
            g.cols, g.rows = #xs, #ys
            out[#out + 1] = g
            for _, n in ipairs(g.nodes) do n.group = #out end
        end
    end
    tree.clusters = out
    return out
end

local function TakeTree(tree, marks, x, y, w, label, activeSet, accent)
    used.trees = used.trees + 1
    local c = pool.trees[used.trees]
    if not c then
        c = CreateFrame("Frame", nil, content)
        c.nodes, c.lines, c.rings, c.hots, c.glows, c.dots = {}, {}, {}, {}, {}, {}
        c.bg = T.Fill(c, T.panel, 0.42)
        c.bg:SetAllPoints()
        T.Border(c, T.border, 0.45)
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
    for _, b in pairs(c.badges or {}) do b:Hide() b.bg:Hide() end

    local function isOn(n)
        if activeSet then return activeSet[n.id] and true or false end
        return n.active
    end

    -- lay each sub-tree out in its own column, scaled to fill it
    local clusters = SplitClusters(tree)
    local gap, padTop, padBot = 20, 46, 20

    local totalCols, maxRows = 0, 1
    for _, g in ipairs(clusters) do
        totalCols = totalCols + math.max(1, g.cols)
        maxRows = math.max(maxRows, g.rows)
    end
    local avail = w - gap * (#clusters + 1)
    -- One cell size for the whole panel. Allocating width proportionally
    -- let the sparse hero tree stretch while the dense spec tree crammed.
    local cellW = math.min(56, avail / math.max(1, totalCols))
    local cellH = math.min(48, (TREE_H - padTop - padBot) / math.max(1, maxRows - 1))
    local cell = math.min(cellW, cellH)   -- icon size follows the tighter axis

    local spent = 0
    for _, g in ipairs(clusters) do spent = spent + math.max(1, g.cols) * cellW end
    local lead = math.max(gap, (w - spent - gap * (#clusters - 1)) / 2)
    local place, cursor = {}, lead
    for i, g in ipairs(clusters) do
        local cw = math.max(1, g.cols) * cellW
        place[i] = { x = cursor, w = cw }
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
        l:SetText(clusters[i].label or "")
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
        return p.x + cellW / 2 + col * cellW, -top - row * cellH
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

    NODE = math.max(16, math.floor(cell * 0.72))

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
            if focused then rc = T.warning end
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
            ring:Show()

            -- No unanimity glow. The tree had four visual channels at
            -- once - dim/bright, ring colour, glow, badge - and the
            -- glow was the redundant one: it meant "all of them take
            -- this", which the badge already states as 8/8. Removing a
            -- channel that duplicates a number makes the remaining
            -- three mean something. Three signals a reader can hold:
            -- dim = agreement, ring = difference, badge = how many.

            if mark and m.count and m.total then
                c.badges = c.badges or {}
                local b = c.badges[ni]
                if not b then
                    b = T.Label(c, T.type.tiny, T.text)
                    b.bg = T.Fill(c, T.bg, 0.85, "ARTWORK", 3)
                    c.badges[ni] = b
                end
                b:ClearAllPoints()
                b:SetPoint("CENTER", tex, "BOTTOMRIGHT", -2, 4)
                b:SetText(T.hex(rc, tostring(m.count)))
                b.bg:ClearAllPoints()
                b.bg:SetPoint("CENTER", b, "CENTER")
                b.bg:SetWidth(12)
                b.bg:SetHeight(10)
                b.bg:Show()
                b:Show()
            end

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
                GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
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

local function DrawBuild(y)
    -- ONE lookup path. This gated on MyProfile() while every comparison
    -- below it runs on HeroProfile(), so the empty-state check and the
    -- thing being compared could disagree: MyProfile finds a spec-wide
    -- profile, the screen renders, and HeroProfile then reports nomatch
    -- into a layout that already promised data. Ask the same question
    -- the content asks.
    -- `or` truncates for the same reason `and` does, so key was always
    -- nil on the HeroProfile branch.
    local prof, key
    if NS.HeroProfile then prof, key = NS.HeroProfile()
    else prof, key = NS.MyProfile() end
    if not prof then prof, key = NS.MyProfile() end
    if not prof then
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.warning, "No reference data for " .. tostring(key)))
        return y
    end

    local nProfiles = (NS.ProfileCount and NS.ProfileCount()) or 0
    if nProfiles == 0 then
        y = TakeHeader("NO REFERENCE DATA", y)
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.warning,
            "Hindsight ships with top-parse data for every spec, and none was found."))
        local r2; r2, y = TakeRow(y)
        r2.left:SetText(T.hex(T.muted,
            "SpecData.lua is missing from the addon folder - reinstall should fix it."))
        local r3; r3, y = TakeRow(y)
        r3.left:SetText(T.hex(T.muted,
            "The SURVIVAL tab works without it: your own pulls are recorded locally."))
        return y
    end

    local diff = NS.BuildDiff and NS.BuildDiff() or nil
    if not diff then
        local _, key = NS.MyProfile()
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.warning,
            string.format("No data for %s on this encounter.", tostring(key))))
        local r2; r2, y = TakeRow(y)
        r2.left:SetText(T.hex(T.muted,
            "Pick another encounter from the dropdown, or this spec may have too few"
            .. " logged parses to draw from yet."))
        return y
    end

    -- one sentence, the thing to fix first
    -- the tree map: where the differences actually are
    -- Who am I being compared against? First line, before anything
    -- else, because every number below it is relative to this
    -- population and a reader who misses it misreads the whole tab.
    -- Same rule as the Overview header: only put the hero name next to
    -- the count when the count IS that hero tree's population.
    local hSeg = diff.hero
        and (diff.hero.mode == "hero" or diff.hero.mode == "thin")
    local hTag
    if hSeg and diff.hero.name then
        hTag = diff.hero.name:upper()
    elseif diff.hero and diff.hero.name
        and diff.hero.mode == "unsegmented" then
        hTag = diff.hero.name:upper() .. "  ·  SPEC-WIDE REFERENCE"
    end
    y = TakeHeader(string.format("BUILD COMPARISON%s%s",
        hTag and ("  ·  " .. hTag) or "",
        diff.samples and ("  ·  " .. diff.samples
            .. (diff.samples == 1 and " REFERENCE PLAYER"
                or " REFERENCE PLAYERS")) or ""), y)

    -- The tree is a MAP, not the answer. It used to render first and
    -- fill most of the panel, so the findings - the reason the tab
    -- exists - sat below the fold and a reader had to infer them
    -- from ring colours before scrolling to the list that states
    -- them plainly. Deferred to a function and called after the
    -- differences, so the order is: who am I compared against,
    -- how do I differ, and only then where those talents sit.
    local function DrawTree()
    local map = NS.TreeMap and NS.TreeMap()
        if map and #map.trees > 0 then
            local marks = {}
            for _, m in ipairs(diff.missing) do
                for _, hit in ipairs((map.byName[m.name]) or {}) do
                    marks[hit.node.id] = { kind = "missing", icon = m.icon,
                        name = m.name, count = m.count, total = diff.samples }
                end
            end
            for _, ex in ipairs(diff.extra) do
                -- extras carry {name, count, icon} now, not a bare string
                local nm = (type(ex) == "table") and ex.name or ex
                for _, hit in ipairs((map.byName[nm]) or {}) do
                    if not marks[hit.node.id] then
                        marks[hit.node.id] = { kind = "extra", name = nm,
                            count = (type(ex) == "table") and ex.count or nil,
                            total = diff.samples }
                    end
                end
            end
            -- The tree says WHERE. It gets a plain label and a line
            -- explaining its own grammar, so the reader is not decoding
            -- ring colours to discover findings the lists above already
            -- stated in words.
            -- Mark the focused talent even when it is NOT a difference:
        -- clicking a field split, or a talent you and the reference
        -- agree on, must still point at something. Without this the
        -- click silently did nothing on exactly the rows a curious
        -- reader is most likely to try.
        if focusTalent then
            for _, hit in ipairs((map.byName[focusTalent]) or {}) do
                marks[hit.node.id] = marks[hit.node.id] or { kind = nil }
                marks[hit.node.id].focus = true
                marks[hit.node.id].icon = marks[hit.node.id].icon
                    or hit.node.icon
            end
        end

        y = TakeHeader("TALENT TREE", y)
            local ts; ts, y = TakeRow(y)
            ts.left:SetWidth(CONTENT_W - 10)
            ts.left:SetText(T.hex(T.muted,
                "Where those differences sit. Shared choices are"
                .. " de-emphasised so divergence carries the picture."))
            -- The legend renders BEFORE the tree. Buried under a
            -- 400px panel it was read last, after the reader had
            -- already guessed at the ring grammar; a legend the eye
            -- meets after the data is an answer key, not a legend.
            local legend; legend, y = TakeRow(y)
            legend.left:SetWidth(CONTENT_W - 10)
            -- Three words, three colours, in the order the eye meets them.
            -- The old legend was three full sentences explaining a
            -- four-channel grammar; a legend that needs a paragraph is a
            -- sign the grammar is too complicated, not that the wording
            -- was bad. With the glow gone there are only three states left
            -- and they can be named in three words each.
            -- FOUR states are drawn, and the legend named three - one of
            -- them wrongly. "DIM = you agree" described the faded tier, but
            -- that tier is every talent NEITHER of you takes: on a tree of
            -- sixty nodes where you spend thirty points, most of the screen
            -- is dim, so the legend told the reader they agreed with the
            -- reference about almost everything. Agreement is the SOLID
            -- tier; faded is nobody's pick.
            --
            -- Each line now states the full condition, because half a
            -- condition ("the reference takes it") is true of the agreed
            -- nodes too, and those are not blue.
            -- Four coloured segments; wraps on a narrower window, so it
            -- needs its real height like the other full-width captions.
            legend.left:SetWidth(CONTENT_W - 10)
            legend.left:SetJustifyV("TOP")
            -- T.info for the missing ring, not T.reference: the ring
            -- colour matches the rings actually drawn below, which
            -- were lifted from the grey-blue reference token because
            -- at 1px against the tree's native node art they vanished.
            legend.left:SetText(string.format("%s     %s     %s     %s",
                T.hex(T.info, "BLUE RING = they take it, you don't"),
                T.hex(T.mine, "VIOLET RING = you take it, they mostly don't"),
                T.hex(T.text2, "SOLID = you both take it"),
                T.hex(T.muted, "FADED = neither")))
            local lh = legend.left:GetStringHeight() or 0
            if lh > 20 then
                legend:SetHeight(math.ceil(lh) + 6)
                y = y - (math.ceil(lh) + 6 - 20)
            end
            y = y - 4
            TakeTree(map.trees[1], marks, 0, y, CONTENT_W, nil, nil, T.violet)
            y = y - TREE_H - 4
        end
    end

    -- TWO SECTIONS, NOT TWO COLUMNS.
    --
    -- This was one table where row i showed missing[i] on the left and
    -- extra[i] on the right: two items with no relationship to each
    -- other, sharing a line. The layout implied a pairing that does not
    -- exist - "Mental Decay" opposite "Collapsing Void" reads as though
    -- one trades for the other - and it forced both lists to the same
    -- length, so ten of one and two of the other left eight half-empty
    -- rows. Each side also got half the width, which is why the right
    -- column had no icons and its counts were bolted on as text.
    --
    -- Separate sections cost nothing but vertical space and let each
    -- list say what it is, at full width, with the same grammar:
    -- icon, name, how many of the reference did this.
    local addN, dropN = #diff.missing, #diff.extra

    local function DiffRow(entry, i, isAdd)
        local r; r, y = TakeRow(y)
        Stripe(r, i)
        local name = (type(entry) == "table") and entry.name or entry
        local count = (type(entry) == "table") and entry.count or nil
        local icon = (type(entry) == "table") and entry.icon or nil
        local unanimous = isAdd and count and diff.samples
            and count >= diff.samples

        T.EvidenceRow(r, {
            icon = icon or 134400,
            accent = unanimous and T.reference or T.border,
            title = tostring(name),
            titleW = CONTENT_W - 140,
        })

        -- Every row carries its count, on both lists. A bare name
        -- cannot be judged: "3 of 24" and "11 of 24" are different
        -- findings, and 0/24 - nobody does this - is the strongest
        -- finding of all.
        if diff.samples then
            r.right:SetText(T.hex(unanimous and T.reference or T.muted,
                string.format("%d of %d", count or 0, diff.samples)))
        end
        if type(entry) == "table" and entry.spellID then
            r.spellID = entry.spellID
            r:SetScript("OnEnter", function(s)
                s.hl:Show()
                if s.spellID then
                    GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                    if pcall(GameTooltip.SetSpellByID, GameTooltip, s.spellID) then
                        GameTooltip:Show()
                    end
                end
            end)
        end

        -- Click a row, the node lights up. Clicking the same row again
        -- clears it, so the highlight is never something the reader has
        -- to work out how to dismiss.
        r.talentName = tostring(name)
        r:SetScript("OnMouseUp", function(s)
            focusTalent = (focusTalent == s.talentName) and nil or s.talentName
            if NS.Refresh then NS.Refresh() end
        end)
    end

    local function DiffSection(title, subtitle, list, isAdd)
        if #list == 0 then return end
        y = TakeHeader(string.format("%s  ·  %d", title, #list), y)
        if subtitle then
            local sh; sh, y = TakeRow(y)
            sh.left:SetWidth(CONTENT_W - 10)
            sh.left:SetText(T.hex(T.muted, subtitle))
        end
        local SHOW = 8
        for i = 1, math.min(SHOW, #list) do DiffRow(list[i], i, isAdd) end
        if #list > SHOW then
            local r; r, y = TakeRow(y)
            r.left:SetText(T.hex(T.muted, string.format(
                "%d more, all taken by fewer of the reference than those above",
                #list - SHOW)))
        end
        y = y - 4
    end

    -- The count, before the lists. "2 DIFFERENCES" answers "how far
    -- off am I" in one glance, which is the question a player opens
    -- this tab with. It is deliberately a COUNT and not a score: two
    -- differences is a fact, "BUILD 84" is an opinion dressed as one.
    -- TREE FIRST.
    --
    -- The map is the thing a player recognises instantly - they know
    -- their own tree by shape. Putting three lists above it meant
    -- scrolling past text to reach the picture that makes the text
    -- make sense. Tree, then the specifics of what it is showing.
    -- Now the tree, as a map of what was just described.
    -- The map only marks differences (missing and extra), so with none
    -- of either it is three full trees of de-emphasised icons saying
    -- nothing - half a screen spent illustrating the absence of
    -- content. The one-line "no build differences" above already
    -- carries the whole finding; the map returns when it has marks.
    if addN > 0 or dropN > 0 then
        y = y - T.gap
        DrawTree()
    else
        local rt; rt, y = TakeRow(y)
        rt.left:SetWidth(CONTENT_W - 20)
        rt.left:SetText(T.hex(T.muted,
            "Tree map hidden - nothing to mark. It returns when your"
            .. " build and the reference diverge."))
    end

    -- the single most actionable thing: hand them the build
    if not diff.loadout then
        y = y - T.gap
        y = TakeHeader("REFERENCE BUILD", y)
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.muted,
            "No import string in the data. Rebuild with --loadouts to fetch one."))
    end

    if addN == 0 and dropN == 0 then
        y = TakeHeader("NO BUILD DIFFERENCES", y)
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.success,
            "Your build matches the reference on every talent it records."))
        y = y - 4
    else
        -- "ADD" told the player they need the talent. The evidence
        -- supports a weaker claim: most of the reference took it.
        -- "REFERENCE CHOICE" is what the data actually says.
        DiffSection("REFERENCE CHOICES YOU MISSED",
            "Sorted by how many of the sampled parses take each one.",
            diff.missing, true)
        DiffSection("YOUR UNIQUE CHOICES",
            "Fewer than half the sampled parses take these. Not wrong -"
            .. " just not what most of them did.",
            diff.extra, false)
    end

    -- Coin-flip picks, listed separately and styled quietly. Mixing a
    -- 5/10 preference into "top parsers take these" is what made copying
    -- a named build and then being told the build is wrong look like a
    -- bug: the parser you copied is one of the five who skip it.
    if diff.split and #diff.split > 0 then
        y = y - 4
        y = TakeHeader("FIELD SPLITS  ·  PREFERENCES, NOT RULES", y)
        for i = 1, math.min(6, #diff.split) do
            local m = diff.split[i]
            local r; r, y = TakeRow(y)
            Stripe(r, i)
            T.EvidenceRow(r, {
                icon = m.icon or 134400,
                title = T.hex(T.text2, m.name),
                titleW = CONTENT_W - 140,
                evidence = T.hex(T.muted, string.format("%d of %d take it",
                    m.count or 0, diff.samples or 0)),
            })
        end
        -- No caption row here: the section header already says
        -- PREFERENCES, NOT RULES, and the screenshots showed the
        -- tooltip cue line repeating it word for word directly
        -- underneath. The header is the statement; a second copy is
        -- exactly the density this pass exists to remove.
    end

    if diff.loadout then
        y = y - T.gap
        y = TakeHeader("REFERENCE BUILD", y)
        -- One line of provenance, not three of prose. This said
        -- "Paste into the talent frame's import box", then "from a top
        -- parse - the build they killed with", then a sentence
        -- explaining why it disagrees with the split list. All true,
        -- all needed once, none of it worth three rows above a field
        -- the reader is about to click into. The claim that matters is
        -- that this is ONE observed loadout and not a recommendation.
        local r; r, y = TakeRow(y)
        r.left:SetWidth(CONTENT_W - 20)
        r.left:SetText(T.hex(T.muted, string.format(
            "One sampled %sloadout%s - not a consensus, and not a"
            .. " recommendation. Select the text and copy it into the"
            .. " talent frame's import box.",
            (diff.hero and diff.hero.name) and (diff.hero.name .. " ") or "",
            diff.loadoutSource and (" from " .. diff.loadoutSource) or "")))
        -- If the encoder couldn't place every logged talent, say so here
        -- rather than letting the user discover unspent points in the
        -- talent frame with no explanation.
        local aud = NS.lastEncodeAudit
        if aud and #(aud.unmatched or {}) > 0 then
            local ra; ra, y = TakeRow(y)
            ra.left:SetWidth(CONTENT_W - 20)
            ra.left:SetText(T.hex(T.warning, string.format(
                "%d logged talent%s didn't match your tree - the import may leave points unspent. /hind debug names them.",
                #aud.unmatched, #aud.unmatched == 1 and "" or "s")))
        end
        if diff.loadoutStale then
            local r3; r3, y = TakeRow(y)
            r3.left:SetText(T.hex(T.warning, string.format(
                "Only %d%% of this matches the logged build - they have likely respecced since.",
                diff.loadoutMatch or 0)))
            local r4; r4, y = TakeRow(y)
            r4.left:SetText(T.hex(T.muted,
                "This loadout is one sample; the comparison above"
                .. " represents the field."))
        elseif diff.loadoutMatch then
            local r3; r3, y = TakeRow(y)
            r3.left:SetText(T.hex(T.success, string.format(
                "%d%% match with the build they logged.", diff.loadoutMatch)))
        end
        local box = NS.LoadoutBox(diff.loadout)
        box:ClearAllPoints()
        box:SetPoint("TOPLEFT", 0, y)
        box:SetSize(CONTENT_W, 44)
        box:Show()
        y = y - 52
    end

    return y
end

-- ============================================================
-- ROTATION tab
-- ============================================================

-- CAN THIS COMPARISON CARRY A NUMBER AT ALL?
--
-- One predicate, because there are four independent reasons a
-- comparison cannot be scored and they were handled one at a time. A
-- live screenshot showed the banner "Reference for The Twin Fangs is
-- raid data; you pulled a key. Raid cast rates do not apply to key
-- play." directly above three rows calling the player "under" in red,
-- and a scorecard reading 85% Close alignment. The blended path had
-- already learned to stay quiet; this one had not.
--
-- A warning the rest of the panel ignores is worse than no warning: it
-- tells the reader the numbers are wrong and then shows them anyway,
-- so they trust the numbers and not the warning.
local function Unscorable(data)
    local sc = data and data.scores
    if sc and (sc.identityGap or sc.blended) then return true end
    -- these live on the diff itself, not under scores
    if data and (data.warnShort or data.warnEncounter) then return true end
    return false
end

local function DrawRotation(y)
    local data, why
    if NS.RotationDiff then data, why = NS.RotationDiff() end
    if not data then
        -- A designed empty state: what is missing, what fills it, and a
        -- way to see the tab populated right now. This was a single grey
        -- sentence sitting above 700px of nothing.
        y = TakeHeader("NOTHING RECORDED YET", y)
        for line in (why or "Nothing to compare yet."):gmatch("[^@]+") do
            local r; r, y = TakeRow(y)
            r.left:SetWidth(CONTENT_W - 20)
            r.left:SetText(T.hex(T.text2, line))
        end
        local r2; r2, y = TakeRow(y)
        r2.left:SetWidth(CONTENT_W - 20)
        r2.left:SetText(T.hex(T.muted,
            "Casts record themselves. Pull a boss, or even a target dummy,"
            .. " and this fills in with your opener, cast mix and casting pattern."))
        y = y - 6
        local r3; r3, y = TakeRow(y)
        r3.left:SetWidth(CONTENT_W - 20)
        r3.left:SetText(T.hex(T.voidblue, "/hind demo")
            .. T.hex(T.muted, "   fills every tab with a synthetic pull so you"
                .. " can see what this looks like. Nothing is saved."))
        return y
    end

    if data.warnEncounter then
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.warning, data.warnEncounter))
        local r2; r2, y = TakeRow(y)
        r2.left:SetText(T.hex(T.muted,
            "Cast rates depend on the fight; openers and habits transfer."))
    end

    -- ---- scorecards ----
    if data.scores then
        -- Say what the numbers are computed over. A key's cast mix is
        -- dominated by trash, which is correct and also not what a
        -- reader assumes when they see a scorecard.
        y = TakeHeader((data.kind == "key")
            -- NOT "SCORECARD". The cards beneath carry casts/min,
            -- positions matched and cast-mix overlap - measurements in
            -- native units, each with its sample size, and every one of
            -- them labelled "not scored". The heading was the last
            -- place the old vocabulary survived, and a section called
            -- SCORECARD tells the reader to look for a score before
            -- they have read a single number.
            and "MEASUREMENTS  ·  WHOLE KEY, TRASH INCLUDED"
            or "MEASUREMENTS", y)
        local healer = (data.role == "HEALER")
        -- Built by appending, not as a literal with a conditional
        -- entry: a nil at index 1 of a table constructor makes ipairs
        -- stop immediately, which would have hidden every card rather
        -- than one.
        local cards = {}
        -- The RAMP card scores the opener positions, and the opener
        -- section is hidden for healers because a healer's first casts
        -- are dictated by incoming damage rather than a fixed order. A
        -- score whose evidence the tab does not show is a number the
        -- reader cannot check, so the card goes with it.
        if not healer then
            cards[#cards + 1] = { key = "opener", title = "OPENER" }
        end
        cards[#cards + 1] =
            { key = "priority", title = healer and "SPELL MIX" or "PRIORITY" }
        -- "UPTIME 94" reads as "I had 94% uptime". The number is a
        -- density-and-gaps comparison, not an uptime percentage. For a
        -- key the card is a total, not a rate, so it is not "casting"
        -- in the same sense at all.
        cards[#cards + 1] = (healer and not data.overhealUnavailable)
            and { key = "overheal", title = "OVERHEAL" }
            -- was `isKey`, an undefined global declared in a different
            -- function - so it was always nil and the M+ WORKLOAD label
            -- was dead code
            or { key = "uptime",
                 title = (data.kind == "key") and "WORKLOAD" or "CASTING" }
        content.cards = content.cards or {}
        -- A key shows two cards, not three: sized to fill the row so
        -- the scorecard does not look like something failed to load.
        local shown = 0
        for _, spec in ipairs(cards) do
            if data.scores[spec.key] then shown = shown + 1 end
        end
        shown = math.max(1, shown)
        local cw = (CONTENT_W - T.gap * (shown - 1)) / shown
        -- Two or three cards fill the row by design (a half-empty row
        -- reads as a load failure). A SINGLE surviving card stretching
        -- the full content width read as a banner, not a card - cap it
        -- at half and let the rest of the row breathe.
        if shown == 1 then cw = math.min(cw, (CONTENT_W - T.gap) / 2) end
        local drawn = 0
        for i, spec in ipairs(cards) do
            local s = data.scores[spec.key]
            local c = content.cards[i]
            if not c then
                c = CreateFrame("Frame", nil, content)
                c.bg = T.Fill(c, T.card, 0.93)
                c.bg:SetAllPoints()
                T.Border(c, T.border, 0.6)
                -- Every element anchored from the TOP with explicit
                -- offsets. Mixing TOPLEFT and BOTTOMLEFT anchors meant
                -- the spacing between the alignment word and the
                -- evidence line was the result of arithmetic nobody
                -- could see - and it came out as a 2px overlap, so the
                -- two lines of text sat on top of each other.
                -- Offsets are: label, number, word, evidence, bar,
                -- confidence. Each gap is at least the line height.
                c.title = T.Label(c, T.type.micro, T.muted)
                c.title:SetPoint("TOPLEFT", 12, -10)
                c.num = T.Label(c, T.type.metric, T.text, "GameFontNormalHuge", "semibold")
                c.num:SetPoint("TOPLEFT", 12, -28)
                -- Offsets re-spaced for the 34px metric: at 30px the
                -- number's descender cleared -66; at 34px it did not.
                c.word = T.Label(c, T.type.body, T.text2)
                c.word:SetPoint("TOPLEFT", 12, -72)
                -- the evidence line: your value against the reference's,
                -- in the two colours reserved for exactly that pairing
                c.evidence = T.Label(c, T.type.label, T.text2)
                c.evidence:SetPoint("TOPLEFT", 12, -92)
                c.bar = T.Bar(c, 10, 3)
                c.bar:SetPoint("TOPLEFT", 12, -112)
                c.detail = T.Label(c, T.type.micro, T.muted)
                c.detail:SetPoint("TOPLEFT", 12, -122)
                content.cards[i] = c
            end
            c:Hide()
            if s then
                drawn = drawn + 1
                local col = (s.kind == "good" and T.success)
                    or (s.kind == "warn" and T.warning) or T.danger
                c:ClearAllPoints()
                -- Position by how many have been DRAWN, not by index. A
                -- key has no opener score, so keying on the index left
                -- an empty slot where the first card would have been and
                -- pushed the other two off to the right.
                c:SetPoint("TOPLEFT", (drawn - 1) * (cw + T.gap), y)
                c:SetSize(cw, 146)
                c.title:SetText(spec.title)
                -- Three logs cannot support a two-digit point estimate.
                -- Below five samples the number is rounded to the nearest
                -- five and marked approximate, so the presentation itself
                -- carries the uncertainty instead of a caption doing all
                -- the work underneath a confident "94".
                local low = (s.samples or 0) < 5
                -- NATIVE UNITS AS THE HEADLINE.
                --
                -- Every score already carried its own evidence - "13 of
                -- 15 positions matched", "49.2 vs 52.1 casts/min" - and
                -- rendered it as a subtitle under a 0-100 number. The
                -- big number was the dominant visual, so three cards
                -- read as three performance scores no matter what the
                -- text underneath said. Removing the overall score and
                -- then keeping three per-card scores kept the mental
                -- model intact.
                --
                -- The evidence IS the measurement. A reader can check
                -- "13 of 15"; nobody can check "87". So the pair moves
                -- up and the normalised value goes away entirely -
                -- it was only ever a re-encoding of numbers already on
                -- the card.
                if s.mine then
                    c.num:SetText(T.hex(T.mine, s.mine))
                elseif low then
                    c.num:SetText(string.format("~%d",
                        math.floor(s.value / 5) * 5))
                else
                    c.num:SetText(string.format("%d", math.floor(s.value + 0.5)))
                end
                local blended = Unscorable(data)
                c.num:SetTextColor(unpack(
                    (s.mine or blended) and T.text or col))
                -- The number carries the signal; the label describes the
                -- relationship. Keeping the label in neutral text stops
                -- the card reading as a red/green report card.
                --
                -- Against a BLENDED reference there is no relationship
                -- to describe. "43% - Low alignment" in red is what a
                -- Voidweaver sees for playing their own tree correctly,
                -- because half the reference is Oracle. The figure is
                -- real and stays; the verdict is an artefact and goes.
                if blended then
                    c.word:SetText("not scored")
                    c.word:SetTextColor(unpack(T.muted))
                else
                    c.word:SetText(s.label)
                    c.word:SetTextColor(unpack(T.text2))
                end
                -- Evidence over summary: "13 of 15 · reference 15 of 15"
                -- is checkable by a reader; "87" is a thing to believe.
                if s.mine then
                    -- The headline now carries YOUR value, so this line
                    -- carries the reference and the unit. Repeating
                    -- "13 of 15" directly under "13 of 15" spent the
                    -- most valuable row on the card saying nothing.
                    local ev = s.theirs
                        and (T.hex(T.reference, s.theirs)
                             .. T.hex(T.muted, " reference"))
                        or ""
                    if s.unit then
                        ev = (ev ~= "" and (ev .. T.hex(T.muted, "  ·  ")) or "")
                            .. T.hex(T.muted, s.unit)
                    end
                    c.evidence:SetWidth(cw - 24)
                    c.evidence:SetText(ev)
                    c.evidence:Show()
                else
                    c.evidence:Hide()
                end
                -- Evidence, not confidence, and computed from the real
                -- counts. This passed (samples, samples, samples) - so it
                -- asked "did all N of N agree?" and of course answered
                -- HIGH, every time, for every scorecard. A label that
                -- cannot say anything but "high" is not a label; it is
                -- decoration that looks like a claim. Sample size alone
                -- is what a scorecard actually knows, so ask only that.
                -- Sample context, not a confidence verdict.
                --
                -- This called NS.Confidence(samples, samples, samples) -
                -- asking "did all N of N agree?" - then overrode the
                -- answer with a hand-written high/low split, so the
                -- general confidence API was being forced onto a card
                -- that has better information than it. A scorecard
                -- already shows its own evidence pair; how much data
                -- stands behind it is a fact, and "HIGH CONFIDENCE" on
                -- top of that is a claim the card does not need to make.
                --
                -- Agreement belongs on the finding, which can say
                -- "8 of 10 reference parses agree". Here, just the n.
                local nlog = s.samples or 0
                -- SAY THE SPECIFIC THING, ONCE.
                --
                -- This branch printed "reference blends both hero
                -- trees" on all three cards, directly above a paragraph
                -- saying the same sentence with its reasoning, under a
                -- banner at the top of the tab saying it a third time.
                -- Four statements of one fact, three of them in amber,
                -- on a tab whose problem is that it is already dense.
                --
                -- The identity-gap case stays, because it carries a
                -- NUMBER the paragraph does not repeat per card and the
                -- reader cannot derive. Without one, the card falls
                -- back to its sample size, which is the thing that
                -- belongs in that row anyway.
                --
                -- data.scores.identityGap, not a bare `gap`. This
                -- read a GLOBAL that is never assigned, so it was
                -- always nil and the branch never ran: the card
                -- said "reference blends both hero trees" even when
                -- the real reason was an unmatched identity, which
                -- is a different problem with a different fix.
                --
                -- It compiled, because Lua reads an undefined global
                -- as nil, and no test renders this card. The
                -- explanation two hundred lines below has said it
                -- correctly all along, from the same field.
                local idGap = data.scores and data.scores.identityGap
                if blended and idGap then
                    c.detail:SetText(T.hex(T.warning, string.format(
                        "%.0f%% of the reference is unidentified",
                        idGap * 100)))
                else
                    c.detail:SetText((nlog > 0)
                        and T.hex(nlog < 5 and T.warning or T.muted,
                            NS.Plural(nlog, "cast log")
                            .. (nlog < 5 and "  ·  thin sample" or ""))
                        or T.hex(T.muted, s.extra or s.detail or ""))
                end
                c.detail:SetWidth(cw - 24)
                c.word:SetWidth(cw - 24)
                c.bar:SetWidth(cw - 24)
                -- A coloured bar is a verdict drawn as geometry. Muted
                -- when there is nothing to render a verdict about.
                c.bar:SetPct(s.value / 100, blended and T.border or col)
                c:Show()
            end
        end
        if drawn > 0 then y = y - 146 - T.gap end

        -- The OVERALL bar is gone. It averaged three measurements that
        -- do not share a scale, printed a grade word next to it, and
        -- then disclaimed itself in small text underneath - which is not
        -- how a reader parses a big coloured number.
        local note
        -- Count the cards ACTUALLY drawn. This said "Three" always, and
        -- a key renders two (no opener in a whole-run comparison), so
        -- the caption contradicted the screen directly above it. A
        -- reader who counts is being told the addon cannot.
        local WORDS = { "One", "Two", "Three", "Four" }
        if data.scores.identityGap then
            note, y = TakeNote(y, string.format(
                "These are your own figures. They are not scored, because"
                .. " %.0f%% of the reference's casts are abilities this"
                .. " client cannot match to anything you cast - most often"
                .. " a spell that replaces another while an effect is"
                .. " active. Comparing against what is left would report a"
                .. " difference that is not there.",
                data.scores.identityGap * 100))
        elseif data.scores.blended then
            -- The caption normally frames these as comparisons. Against
            -- a blended reference they are measurements without a
            -- comparison, and saying "independent comparison" would
            -- re-assert exactly what the cards just stopped claiming.
            note, y = TakeNote(y,
                "These are your own figures, shown against a reference that"
                .. " mixes both hero trees. They are not scored, because a"
                .. " blend of two rotations is not a target anyone plays.")
        else
            note, y = TakeNote(y, string.format(
                "%s independent comparison%s against the sampled parses."
                .. " Each measures a different thing; there is no combined"
                .. " score.",
                WORDS[drawn] or tostring(drawn), drawn == 1 and "" or "s"))
        end
        y = y - 4
    end

    -- ---- opener as two icon strips ----
    -- OPENER IS A DPS CONCEPT.
    --
    -- A damage rotation has a correct opening sequence and positions
    -- are meaningful ordinals. A healer's first casts are dictated by
    -- what the fight does and who takes damage, so "position 5 differed"
    -- compares two things that were never trying to be the same. Fifteen
    -- rows of mostly-grey positions is also the largest block on the
    -- tab, and for a healer it is the least informative.
    --
    -- The ramp score built from these positions is suppressed with it -
    -- scoring a comparison the tab no longer shows would leave a number
    -- with nothing behind it.
    local isHealer = (HindsightCharDB and HindsightCharDB.lastPull
        and HindsightCharDB.lastPull.role == "HEALER")
        or (NS.IsHealer and NS.IsHealer())
    if data.opener and not isHealer then
        y = TakeHeader("OPENER", y)
        if data.prePull and data.prePull > 0 then
            local pp; pp, y = TakeRow(y)
            pp.left:SetWidth(CONTENT_W - 10)
            pp.left:SetText(T.hex(T.muted, string.format(
                "The first %s came from before the pull. Casts in the ten"
                .. " seconds before combat count toward the opener.",
                NS.Plural(data.prePull, "position"))))
        end
        if data.openerVariesAfter and data.openerVariesAfter >= 1 then
            local ov; ov, y = TakeRow(y)
            ov.left:SetWidth(CONTENT_W - 10)
            ov.left:SetText(T.hex(T.reference, string.format(
                "The sampled parses agree through position %d, then diverge."
                .. " Differences after that are preference, not a rule.",
                data.openerVariesAfter)))
        end
        if data.openerDropped then
            -- Say it rather than silently renumbering. A reader who
            -- popped a toy mid-opener should know why it is not listed.
            local dn
            dn, y = TakeNote(y,
                "Toys, trinkets and dungeon-event abilities are left out of"
                .. " these positions - they are not rotational choices.")
        end
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.muted, string.format(
            "One reference parse (of %d sampled)          Your last pull",
            data.samples or 1)))
        y = y - 4
        -- The full first ten in order. Hiding the varied positions broke
        -- the sequence, so they stay in place but sit greyed: shown for
        -- context, not scored against you.
        local varied = 0
        for i = 1, math.min(15, #data.opener) do
            local o = data.opener[i]
            local row; row, y = TakeRow(y)
            Stripe(row, i)
            T.EvidenceRow(row, {
                icon = o.theirIcon or 134400,
                accent = o.weak and T.border
                    or (o.same and T.success)
                    or (o.near and T.warning) or T.danger,
            })
            -- Desaturation is this list's own idea - a position the
            -- field does not agree on is drawn grey - and it is set
            -- after the arrangement rather than becoming a component
            -- option. One caller wanting one thing is not a shared
            -- concern, and every option added here is one more way for
            -- six lists to look slightly different.
            row.tile.icon:SetDesaturated(o.weak and true or false)

            local num = T.hex(T.muted, string.format("%d.", i))
            if o.weak then
                varied = varied + 1
                row.left:SetText(string.format("%s %s", num,
                    T.hex(T.muted, o.theirName)))
                -- Still say "same" when it IS the same, just muted.
                -- A greyed position means the sampled parses did not
                -- agree with each other, so the position is not scored -
                -- but printing the identical spell name on both sides
                -- with no verdict reads as a mismatch. The reader cannot
                -- tell "not scored, and you matched anyway" from "not
                -- scored, and you did something different", and those
                -- are very different things to look at.
                row.right:SetText(o.same and T.hex(T.muted, "same")
                    or T.hex(T.muted, o.yourName or "-"))
            else
                row.left:SetText(string.format("%s %s", num, o.theirName))
                -- Amber for divergence, not red. Red is reserved for
                -- something that COST you - a death, a missing enchant.
                -- Opening in a different order than the sampled parses
                -- is a difference, and the line above this list already
                -- says the field itself stops agreeing after position N.
                -- Painting every divergence red made a preference look
                -- like a mistake and diluted red everywhere else.
                --
                -- Now no hue either. Amber still cautioned the reader
                -- about a preference, and green called matching the
                -- field a success - while the greyed branch four lines
                -- up was already writing "same" in muted. Two branches
                -- of one list disagreed about what matching means.
                -- Brightness carries it in both: the position you did
                -- differently is the one to look at, and agreeing with
                -- the field recedes.
                row.right:SetText(o.same and T.hex(T.muted, "same")
                    or (o.near and T.hex(T.text,
                        (o.yourName or "nothing") .. "   ")
                        .. T.hex(T.muted, "(off by one)"))
                    or T.hex(T.text, o.yourName or "nothing"))
            end
        end
        if varied > 0 then
            local row; row, y = TakeRow(y)
            row.left:SetText(T.hex(T.muted, string.format(
                "%d greyed position%s varied between the sampled parses.",
                varied, varied == 1 and "" or "s")))
        end
    end

    -- ---- cast rates as paired bars ----
    if data.rates and #data.rates > 0 then
        y = y - T.gap
        -- For a key the card above compares TOTALS over the run, so say
        -- what this list is: rates, kept because they show the shape of
        -- the mix even when run lengths differ.
        y = TakeHeader((data.kind == "key")
            and "CASTS PER MINUTE  ·  RATES, FOR SHAPE" or "CASTS PER MINUTE", y)
        if data.allOver then
            local w; w, y = TakeRow(y)
            w.left:SetText(T.hex(T.muted, data.allOver))
        end
        if data.warnShort then
            local w; w, y = TakeRow(y)
            w.left:SetText(T.hex(T.warning, data.warnShort))
        end
        local lbl; lbl, y = TakeRow(y)
        lbl.left:SetText(T.hex(T.muted, "Bar = yours   ·   Line = their median"))
        local maxRate = 1
        for _, rr in ipairs(data.rates) do
            maxRate = math.max(maxRate, rr.mine, rr.theirs)
        end
        -- ONE RULE FOR WHETHER A COMPARISON CAN CARRY A VERDICT.
        --
        -- The scorecard above already refuses to score a blended or
        -- identity-gapped reference, and the Overview says the gap is
        -- "likely the data rather than you". These rows did not get
        -- the message: a live screenshot showed the caption explaining
        -- that 47% of the reference could not be matched, directly
        -- above three rows accusing the player of being "under" in
        -- red. The same evidence cannot be too weak to score in one
        -- panel and strong enough to accuse in the next.
        --
        -- The figures stay - they are real measurements and a reader
        -- may want them - but the verdict word and the colour go, the
        -- same trade the scorecard makes.
        local unscored = Unscorable(data)
        for i = 1, math.min(6, #data.rates) do
            local rr = data.rates[i]
            local row; row, y = TakeRow(y)
            Stripe(row, i)
            -- Casting MORE than the reference is almost always a target
            -- count difference. Flagging it amber implied a mistake and
            -- made people distrust the whole column.
            -- YOURS IN YOUR COLOUR, THEIRS IN THEIRS.
            --
            -- The number used to be coloured by how close it sat to the
            -- reference - green on target, red under - which grades the
            -- reader in the one place this addon is most careful not
            -- to. The pair now reads the way every other comparison in
            -- the interface does: yours, then the field's, in the two
            -- colours reserved for exactly that relationship.
            --
            -- Emphasis comes from brightness. A rate within noise is
            -- muted and a divergent one is bright, so the eye still
            -- finds the rows worth reading in a list of twenty without
            -- any of them being marked as a failure.
            local col, word
            if unscored then
                col, word = T.text, ""
            else
                col, word = T.Divergence(rr.mine, rr.theirs)
            end
            row.left:SetText(T.hex(col == T.muted and T.text2 or T.text,
                rr.name))
            -- The last pair site still writing its own string. It read
            -- "5.2 vs 9.3" while the findings list read "4.2 » 5.8" -
            -- one relationship, two spellings, on two tabs. The
            -- divergence emphasis survives as `dim`, which is the only
            -- thing this row needed that the component did not have.
            row.right:SetText(T.ComparePair(rr.mine, rr.theirs,
                { dim = (col == T.muted) })
                .. ((word ~= "") and ("  " .. T.hex(T.muted, word)) or ""))
            -- The bar IS the comparison; at 4px tall and 180px wide it
            -- was a decoration next to the numbers rather than a chart
            -- the eye can read in two seconds. Thicker track, wider
            -- run, and a marker heavy enough to register as "their
            -- median" instead of a stray hairline. Width and the mark
            -- position must share one constant or the marker lies.
            local BARW = 260
            local bar = TakeBar(y + 2, BARW)
            bar:ClearAllPoints()
            bar:SetPoint("TOPLEFT", 160, y + 16)
            bar:SetHeight(8)
            bar:SetPct(rr.mine / maxRate, unscored and T.border or col)
            if not bar.mark then
                bar.mark = T.Fill(bar, T.text, 0.9, "OVERLAY")
            end
            bar.mark:SetWidth(3)
            bar.mark:ClearAllPoints()
            bar.mark:SetPoint("TOP", bar, "TOPLEFT",
                math.max(1, BARW * (rr.theirs / maxRate)), 3)
            bar.mark:SetHeight(14)
            bar.mark:Show()
        end
    elseif data.ratesClean then
        y = y - T.gap
        y = TakeHeader("CASTS PER MINUTE", y)
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.success, "Nothing meaningfully different."))
    end

    -- ---- follow-ups ----
    if data.follows and #data.follows > 0 then
        y = y - T.gap
        -- "FOLLOW-UPS YOU USE LESS" states the conclusion in the
        -- header. Sequence habits are the most context-sensitive thing
        -- this tab measures - proc state, target choice and mechanics
        -- all move them - so the header now names the measurement and
        -- lets the reader draw the conclusion.
        y = TakeHeader("SEQUENCE PATTERNS", y)
        -- Same no-verdict rule as the cast-rate rows above.
        local fuUnscored = Unscorable(data)
        for i = 1, math.min(5, #data.follows) do
            local fu = data.follows[i]
            local row; row, y = TakeRow(y)
            row.left:SetText(string.format("after %s  %s",
                T.hex(T.text2, fu.aName), T.hex(T.text, fu.bName)))
            -- The reference's own figure was rendered in danger red.
            -- Blue is the reference colour everywhere else in the
            -- addon, and red is reserved for things that cost you -
            -- this row was spending it on the reference behaving
            -- normally.
            --
            -- ORDER FLIPPED, deliberately. This read "theirs vs yours"
            -- while the findings list read "yours » theirs", so the
            -- same relationship arrived in two orders on two tabs. One
            -- grammar, and it is the one every finding sentence in the
            -- addon already uses: yours first, reference as context.
            row.right:SetText(T.ComparePair(
                fu.mine .. "%", fu.theirs .. "%",
                { unscored = fuUnscored }))
        end
    end

    -- ---- uptime (DPS) / overheal + casting pattern (healers) ----
    local healerView = (data.role == "HEALER")
    y = y - T.gap
    -- OVERHEAL IS NOT MEASURABLE ON 12.x, so the section becomes what
    -- the client actually reports: healing done. Probing the live API
    -- showed the session, source and spell records carry totalAmount,
    -- amountPerSecond, overkillAmount, isAvoidable and isDeadly - and
    -- no overheal at any level. The combat log route addons used to
    -- compute it is closed to addons on this patch.
    local ohGone = healerView and data.overhealUnavailable
    y = TakeHeader(ohGone and "HEALING"
        or (healerView and "OVERHEAL" or "CASTING"), y)

    local function short(n)
        n = tonumber(n) or 0
        if n >= 1e6 then return string.format("%.2fM", n / 1e6) end
        if n >= 1e3 then return string.format("%.0fK", n / 1e3) end
        return tostring(math.floor(n))
    end

    if ohGone then
        local rh; rh, y = TakeRow(y)
        rh.left:SetText(T.hex(T.text2, "Healing done"))
        rh.right:SetText(T.hex(T.text, short(data.healingDone))
            .. (data.healingPerSec
                and T.hex(T.muted, "   " .. short(data.healingPerSec)
                    .. " per second") or ""))
        local rn2; rn2, y = TakeRow(y)
        rn2.left:SetWidth(CONTENT_W - 20)
        -- Say why the comparison is gone rather than leaving a reader
        -- to wonder where the card went.
        rn2.left:SetText(T.hex(T.muted,
            "Overheal is not measurable on this patch: the client reports"
            .. " healing done but not overhealing."))
        y = y - 4
    elseif healerView then
        local oh = data.scores and data.scores.overheal
        if oh then
            local r0; r0, y = TakeRow(y)
            r0.left:SetText("Healing that landed on full health")
            r0.right:SetText(T.hex(oh.kind == "good" and T.success
                    or oh.kind == "warn" and T.warning or T.danger,
                string.format("%.0f%%", (oh.pct or 0) * 100))
                .. (oh.refPct and T.hex(T.muted, string.format("   vs %.0f%%",
                    oh.refPct * 100)) or ""))
            if oh.worst then
                local nm = NS.SpellName and NS.SpellName(oh.worst.id)
                    or ("spell " .. tostring(oh.worst.id))
                local rw; rw, y = TakeRow(y)
                rw.left:SetText("Most wasted")
                rw.right:SetText(T.hex(T.text2, nm) .. T.hex(T.muted,
                    string.format("   %.0f%% over", (oh.worst.pct or 0) * 100))
                    .. (oh.worst.refPct and T.hex(T.muted,
                        string.format("  ·  they run %.0f%%",
                            oh.worst.refPct * 100)) or ""))
            end
        else
            local r0; r0, y = TakeRow(y)
            r0.left:SetWidth(CONTENT_W - 20)
            -- THREE DIFFERENT FAULTS, ONE MESSAGE.
            --
            -- "No healing recorded this pull" was shown to a healer who
            -- had just healed a raid boss. It can mean the tracking
            -- never turned on, that every event failed the source
            -- check, or that the client returned the amounts as secret
            -- values - and a reader cannot tell which, so a bug report
            -- cannot either. Say what was actually seen.
            local lp = HindsightCharDB and HindsightCharDB.lastPull
            local d = lp and lp.healDiag
            local msg
            if not d or (d.seen or 0) == 0 then
                msg = "No healing recorded this pull."
                    .. " Heal tracking runs only for healers, and only"
                    .. " between pull start and end."
            elseif (d.kept or 0) > 0 then
                msg = "Healing was recorded but none of it overhealed."
            elseif (d.secret or 0) > 0 then
                msg = string.format(
                    "Healing happened (%d events) but the client returned"
                    .. " the amounts as protected values, so none of it"
                    .. " could be measured.", d.seen)
            else
                msg = string.format(
                    "%d heal events were seen, none from you - so there is"
                    .. " nothing of yours to measure.", d.seen)
            end
            r0.left:SetText(T.hex(T.muted, msg))
        end
        y = y - 4
        y = TakeHeader("CASTING PATTERN", y)
    else
        local r; r, y = TakeRow(y)
        -- "Median gap between casts" invites the reader to check it
        -- against casts/min and conclude the addon is broken: a live
        -- screenshot read 0.21s beside 37.8 casts/min, which implies
        -- 1.6s. Both are right - this measures DEAD AIR after a cast
        -- finished, not the interval between cast starts - but only
        -- the label was telling them otherwise.
        r.left:SetText("Median dead time between casts")
        r.right:SetText(T.hex(data.median and data.median <= 1.3 and T.success or T.warning,
            string.format("%.2fs", data.median or 0)))
        local r2; r2, y = TakeRow(y)
        r2.left:SetText(string.format("Gaps over 2s in %.0fs", data.duration or 0))
        r2.right:SetText(T.hex(T.warning, tostring(data.dead or 0)))
    end

    -- where the silence was, across the whole pull
    if data.deadSpans and data.duration and data.duration > 0 then
        local strip = TakeBar(y - 2, CONTENT_W)
        strip:ClearAllPoints()
        strip:SetPoint("TOPLEFT", 0, y - 2)
        strip:SetSize(CONTENT_W, 10)
        strip:SetPct(1, T.panel)
        strip.spans = strip.spans or {}
        for _, s in ipairs(strip.spans) do s:Hide() end

        -- Merge spans that touch or overlap once mapped to pixels. On a
        -- long pull with many pauses the segments abut and the strip
        -- renders as one solid bar, which says nothing at all - the
        -- opposite of what a timeline is for.
        local merged = {}
        do
            local ordered = {}
            for _, sp in ipairs(data.deadSpans) do ordered[#ordered + 1] = sp end
            table.sort(ordered, function(a, b) return (a.at or 0) < (b.at or 0) end)
            local minPx = (data.duration / math.max(1, CONTENT_W)) * 2
            for _, sp in ipairs(ordered) do
                local last = merged[#merged]
                if last and (sp.at or 0) <= (last.at + last.len + minPx) then
                    last.len = math.max(last.len,
                        (sp.at or 0) + (sp.len or 0) - last.at)
                else
                    merged[#merged + 1] = { at = sp.at or 0, len = sp.len or 0 }
                end
            end
            -- a strip that is almost entirely marked is not a timeline,
            -- it is a solid bar: say it in words instead
            local covered = 0
            for _, sp in ipairs(merged) do covered = covered + sp.len end
            if covered > data.duration * 0.9 then merged = {} end
        end

        for i, span in ipairs(merged) do
            local seg = strip.spans[i]
            if not seg then
                seg = T.Fill(strip, T.danger, 0.85, "OVERLAY")
                strip.spans[i] = seg
            end
            -- For a healer these marks are information, not a verdict:
            -- holding a GCD to react is correct play. Neutral colour.
            if healerView then
                seg:SetColorTexture(T.voidblue[1], T.voidblue[2],
                    T.voidblue[3], 0.75)
            else
                seg:SetColorTexture(T.danger[1], T.danger[2], T.danger[3], 0.85)
            end
            local x = CONTENT_W * (span.at / data.duration)
            local w = math.max(2, CONTENT_W * (span.len / data.duration))
            seg:ClearAllPoints()
            seg:SetPoint("TOPLEFT", strip, "TOPLEFT", x, 0)
            seg:SetSize(w, 10)
            seg:Show()
        end
        y = y - 16
        -- A whole keystone includes walking between packs. Painting
        -- travel the same red as a dropped GCD invites the reader to
        -- treat both as mistakes; the label has to say what the marks
        -- actually contain. Measured row: the key variant wraps.
        local _c
        _c, y = TakeNote(y, healerView
            and "Pull start to end  ·  marks show when you were not casting - for a healer that is often correct, it is here to show the shape of the fight"
            or ((data and data.kind == "key")
                and "Run start to end  ·  red marks where you were not casting - in a key this includes moving between packs, so clusters between fights are travel, not dropped GCDs"
                or "Pull start to end  ·  red marks where you were not casting"))
    end

    y = y - T.gap
    -- This caption wraps too, so it needs a measured row like the
    -- notices below rather than TakeRow's fixed 24px step.
    local capText = healerView
        and "This sees what you cast and how much of it overhealed - not who you healed or whether they needed it. Target choice is most of healing and none of it is here."
        or "Procs are only partly visible to addons; a difference may have a reason this can't see."
    local _cap
    _cap, y = TakeNote(y, capText)

    -- Notices are collected rather than each drawing its own row.
    --
    -- Every one of these is a caveat the addon is right to make, but on
    -- a bad pull four of them stack up as four paragraphs of muted grey
    -- before the reader reaches a single finding. The honesty is not
    -- negotiable; the volume is. Show the two that most change how the
    -- numbers should be read, and put the rest behind a click.
    local notices = {}
    if data.otherTree and #data.otherTree > 0 then
        -- Abilities the sampled parses cast that this character cannot:
        -- the other hero tree, or an untaken talent. Named rather than
        -- scored - a build difference is BUILD's conversation.
        local names = {}
        for i = 1, math.min(4, #data.otherTree) do
            names[i] = tostring(data.otherTree[i].name)
        end
        if #data.otherTree > 4 then
            names[#names + 1] = string.format("and %d more",
                #data.otherTree - 4)
        end
        notices[#notices + 1] = { text = string.format(
            "Not in your spellbook, so not compared: %s."
            .. " Usually the other hero talent tree; occasionally a data"
            .. " error, corrected in the next data update.",
            table.concat(names, ", ")) }
    end
    if data.identityMismatches and #data.identityMismatches > 0 then
        notices[#notices + 1] = { text = string.format(
            "%d spell %s could not be reconciled between your cast log and"
            .. " the reference, so %s excluded from execution scoring. This"
            .. " is an identity limitation, not a behaviour finding.",
            #data.identityMismatches,
            #data.identityMismatches == 1 and "identity" or "identities",
            #data.identityMismatches == 1 and "it was" or "they were") }
    end
    if data.suspectedIdentity and #data.suspectedIdentity > 0 then
        -- Two rows that are probably one button. Presented as a question
        -- with the command to answer it, never merged automatically:
        -- matching rates is evidence, and quietly equating two abilities
        -- on evidence alone would be a worse error than the two rows.
        local top = data.suspectedIdentity[1]
        local more = #data.suspectedIdentity - 1
        notices[#notices + 1] = { colour = T.warning, text = string.format(
            "Possible identity difference: the reference casts %s at %.1f/min"
            .. " and you cast %s at %.1f/min, but neither casts the other."
            .. " These may be one ability under two ids.%s"
            .. "  Confirm with /hind replaces %d %d, or ignore this if they"
            .. " really are different abilities.",
            tostring(top.referenceName), top.referenceRate,
            tostring(top.observedName), top.observedRate,
            more > 0 and string.format(" (%d other pair%s like this.)",
                more, more == 1 and "" or "s") or "",
            top.referenceID, top.observedID) }
    end
    if data.refDropped and data.refDropped > 0 then
        -- Say when reference abilities were excluded, and why. Quietly
        -- dropping data would be its own kind of dishonesty, even when
        -- dropping it is correct.
        notices[#notices + 1] = { text = string.format(
            "%s in the reference %s not something a player casts (procs and"
            .. " spawned effects the log counts anyway), so %s excluded.",
            data.refDropped .. (data.refDropped == 1 and " ability" or " abilities"),
            data.refDropped == 1 and "was" or "were",
            data.refDropped == 1 and "it is" or "they are") }
    end

    local SHOW = 2
    local expanded = HindsightDB and HindsightDB.noticesOpen
    local shown = (expanded or #notices <= SHOW + 1) and #notices
        or math.min(SHOW, #notices)
    for i = 1, shown do
        local n = notices[i]
        local _
        _, y = TakeNote(y, n.text, n.colour)
    end
    if shown < #notices then
        local hidden = #notices - shown
        local mr
        mr, y = TakeNote(y, string.format("+%d more note%s about this"
            .. " comparison  (click to show)", hidden,
            hidden == 1 and "" or "s"), T.text2)
        mr:SetScript("OnMouseUp", function()
            HindsightDB.noticesOpen = true
            if NS.Refresh then NS.Refresh() end
        end)
    elseif expanded and #notices > SHOW + 1 then
        local lr
        lr, y = TakeNote(y, "(show fewer)", T.text2)
        lr:SetScript("OnMouseUp", function()
            HindsightDB.noticesOpen = nil
            if NS.Refresh then NS.Refresh() end
        end)
    end

    return y
end

-- ============================================================

-- a read-only box you can select and copy from
local loadoutBox
function NS.LoadoutBox(text)
    if not loadoutBox then
        loadoutBox = CreateFrame("Frame", nil, content)
        loadoutBox.bg = T.Fill(loadoutBox, T.panel, 1)
        loadoutBox.bg:SetAllPoints()
        T.Border(loadoutBox, T.violet, 0.5)
        local eb = CreateFrame("EditBox", nil, loadoutBox)
        eb:SetMultiLine(true)
        eb:SetFontObject("GameFontHighlightSmall")
        eb:SetPoint("TOPLEFT", 6, -6)
        eb:SetPoint("BOTTOMRIGHT", -6, 6)
        eb:SetAutoFocus(false)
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
    loadoutBox.eb.__locked = text
    loadoutBox.eb:SetText(text or "")
    return loadoutBox
end

local function DrawError(msg)
    Reset()
    local r = TakeRow(-4)
    r.left:SetText(T.hex(T.danger, "Hindsight hit an error while drawing:"))
    local r2; r2, _ = TakeRow(-26)
    r2.left:SetWidth(CONTENT_W)
    r2.left:SetText(T.hex(T.text2, tostring(msg)))
    content:SetHeight(80)
end

function NS.Refresh()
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
        heroTag = "SPEC-WIDE REFERENCE"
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
    if prof and prof.castSamples and prof.castSamples ~= prof.samples then
        ctx[#ctx + 1] = prof.castSamples .. " CAST LOGS"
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
    y = TakeHeader(string.format("%s%s%s",
        string.upper(tostring(sel and sel.name or "no encounter")),
        heroTag and ("  ·  " .. heroTag) or "",
        (#ctx > 0) and ("  ·  " .. table.concat(ctx, "  ·  ")) or ""), y)

    -- Defined BEFORE it is called, and LOCAL. A Lua local is assigned
    -- when execution reaches the definition, so defining this after
    -- the call site left it nil and the findings silently absent -
    -- cards and a session summary with no answer above them, and
    -- nothing would error. Dropping `local` would have leaked a global
    -- named DrawFindings instead, which the scope check would catch
    -- but only after it shipped.
    local function DrawFindings(y, col)
        local all = NS.Priorities and NS.Priorities() or {}

        -- The Overview is ALLOWED to suppress. A LOW finding is one we
        -- have said outright we cannot see enough to judge; putting it
        -- in "things worth looking at" contradicts its own label and
        -- spends a slot that a stronger finding could use. Keep them
        -- only when there is nothing better - one weak lead beats an
        -- empty screen, but never crowds out a strong one.
        local pri, weak = {}, {}
        for _, p in ipairs(all) do
            if p.conf == "low" or p.conf == "sparse" then
                weak[#weak + 1] = p
            else
                pri[#pri + 1] = p
            end
        end
        if #pri < 2 then
            for _, p in ipairs(weak) do
                if #pri >= 2 then break end
                pri[#pri + 1] = p
            end
        end
        if #pri == 0 then
            y = TakeHeader("NOTHING FLAGGED", y, col)
            local r; r, y = TakeRow(y, col)
            r.left:SetText(T.hex(T.success,
                "No differences worth acting on for this encounter."))
            return y
        end

        y = y - 4

        -- ONE RANKED LIST, the analysis's own order.
        --
        -- This section's third arrangement, and each one learned from
        -- the last. The first put the area right-aligned on each row as
        -- "BUILD >" - the category at the far edge of the screen from
        -- the thing it categorised. The second grouped under area
        -- headers, which fixed the adjacency and quietly threw away the
        -- one thing NS.Priorities computes that nothing else does: the
        -- ORDER. A reader saw "build things, then survival things" when
        -- the analysis had decided the survival finding mattered most.
        --
        -- This keeps both lessons. Priority order, rank numbers so the
        -- order reads as deliberate, and the area sitting directly
        -- beside the name where the first arrangement should have put
        -- it.
        y = TakeHeader(string.format("WORTH LOOKING AT  ·  %d",
            math.min(4, #pri)), y, col)
        for i = 1, math.min(4, #pri) do
            local p = pri[i]
            -- NOT `col`. This was a colour table named col, inside a
            -- function whose column parameter is also named col, so
            -- every TakeRow in this loop was handed a colour where a
            -- column belonged - ColW found no .w, fell back to the
            -- full content width, and the findings drew their
            -- evidence across the Recent Pulls column. It compiled,
            -- it ran, and it looked like a layout problem.
            local confCol = NS.ConfidenceColour and NS.ConfidenceColour(p.conf)
                or T.muted
            -- (the first-finding special case is gone: both branches of
            -- the old `hero` conditional rendered identically, a leftover
            -- from a visual design that no longer exists)
            local r; r, y = TakeRow(y, col)
            Stripe(r, i)
            -- Four identical grey rows read as a log. One hero finding with
            -- its icon, plus three compact rows, reads as a recommendation.
            -- The icon-or-dot arrangement, and the x=28 text origin that
            -- has to match every other list, now live in T.EvidenceRow.
            T.EvidenceRow(r, {
                icon = p.icon, accent = confCol,
                -- Rank first, muted, so the order reads as a decision
                -- rather than an accident of iteration; then the name;
                -- then the area, small and adjacent, where the first
                -- arrangement of this list should have put it.
                title = T.hex(T.muted, string.format("%02d", i))
                    .. "   " .. T.hex(T.text, p.title)
                    .. "   " .. T.hex(T.muted, p.area or ""),
            })
            -- The area doubles as the destination, so say so. Without a
            -- cue nobody discovers the row is clickable, and an
            -- interaction nobody finds is the same as one that does not
            -- exist.
            -- The area is the heading now, so the row carries only the
            -- affordance that it is clickable.
            r.right:SetText(T.hex(T.reference, "\226\128\186"))

            -- Click a finding, land on the tab that explains it - and
            -- for a talent, on the node itself. This is what turns four
            -- tabs into one investigation: the Overview names the
            -- thing, the tab shows the evidence, and the reader never
            -- has to hunt for what they were just told about.
            r.jumpTo = p.area
            r.jumpTalent = (p.area == "BUILD") and p.title or nil
            r:SetScript("OnMouseUp", function(sb)
                if not sb.jumpTo then return end
                if sb.jumpTalent then focusTalent = sb.jumpTalent end
                SetTab(sb.jumpTo)
            end)
            if p.spellID then
                r.spellID = p.spellID
                r:SetScript("OnEnter", function(sb)
                    sb.hl:Show()
                    if sb.spellID then
                        GameTooltip:SetOwner(sb, "ANCHOR_RIGHT")
                        if pcall(GameTooltip.SetSpellByID, GameTooltip, sb.spellID) then
                            GameTooltip:Show()
                        end
                    end
                end)
            end

            local r2; r2, y = TakeRow(y, col)
            r2.left:SetWidth(ColW(col) - 190)
            r2.left:SetText(T.hex(T.text2, p.detail))
            y = FitRow(r2, y, 18)
            -- THE PAIR, WHEN THERE IS ONE.
            --
            -- Findings that compare a rate now carry mine and theirs as
            -- values rather than only inside the sentence. Rendered in
            -- the two colours reserved for exactly this relationship -
            -- yours and the reference's - it gives the row a number a
            -- reader can scan before they read the prose.
            --
            -- Build findings have no pair: "13 of 15 take this" is a
            -- count, not a comparison of two measurements, and forcing
            -- it into the same shape would invent a value for the
            -- player side that does not exist.
            -- Held, not written: the confidence and evidence are set on
            -- this same label a few lines below, so writing here would
            -- be overwritten and the pair would never appear. Both
            -- belong on the row, so they are composed once at the end.
            local pairText
            if p.mine and p.theirs then
                pairText = T.ComparePair(p.mine, p.theirs,
                                         { unit = p.unit })
            end
            -- 2 of 3 and 87 of 100 are very different claims, so say which
            -- Confidence, stated as evidence rather than as a label. "8 of 10
            -- sampled parses agree" is something a reader can weigh; "HIGH"
            -- is something they have to trust.
            -- The label states WHY, and the why comes from `limit`
            -- rather than from confidence. Every "contextual" finding
            -- used to render "fight-dependent" no matter what caused
            -- it, so a finding capped because 47% of the reference was
            -- unidentifiable told the reader the FIGHT explained it -
            -- directly above an action line saying the opposite.
            -- confCol, not col. This read the colour and wrote it back
            -- to the same name; after the rename that name is the
            -- COLUMN, so it would have assigned a column table into a
            -- colour and then handed it to T.hex.
            local confText, col2 = string.upper(p.conf), confCol
            if p.limit == "DATA_QUALITY" then
                confText = "CANNOT COMPARE"
                col2 = T.muted
            elseif p.limit == "COMPARABILITY" then
                confText = "NOT A FAIR COMPARISON"
                col2 = T.muted
            elseif p.conf == "contextual" then
                confText = "CONTEXTUAL - fight-dependent"
            end
            confCol = col2
            local ev = ""
            if p.agree and p.samples then
                ev = T.hex(T.reference, string.format("%d of %d agree",
                    p.agree, p.samples))
            elseif p.samples then
                ev = T.hex(T.reference, NS.Plural(p.samples, "sample"))
            end
            r2.right:SetText((pairText
                    and (pairText .. T.hex(T.muted, "  ·  ")) or "")
                .. T.hex(confCol, confText)
                .. (ev ~= "" and (T.hex(T.muted, "  ·  ") .. ev) or ""))

            -- Guarded: findings after the first capped execution one
            -- deliberately carry no action, because the caption that
            -- explains the cap is stated once for the group rather
            -- than repeated verbatim under every row.
            if p.limitWhy and p.limitWhy ~= "" then
                local r3; r3, y = TakeRow(y, col)
                r3.left:ClearAllPoints()
                r3.left:SetPoint("LEFT", 18, 0)
                r3.left:SetWidth(ColW(col) - 40)
                r3.left:SetText(T.hex(T.muted,
                    "Not scored because " .. p.limitWhy .. "."))
                y = FitRow(r3, y, 18)
            elseif p.action and p.action ~= "" then
                local r3; r3, y = TakeRow(y, col)
                r3.left:ClearAllPoints()
                r3.left:SetPoint("LEFT", 18, 0)
                r3.left:SetWidth(ColW(col) - 40)
                r3.left:SetText(T.hex(T.muted, p.action))
                y = FitRow(r3, y, 18)
            end
            if p.note then
                local r4; r4, y = TakeRow(y, col)
                r4.left:ClearAllPoints()
                r4.left:SetPoint("LEFT", 18, 0)
                r4.left:SetWidth(ColW(col) - 40)
                r4.left:SetText(T.hex(T.muted, p.note))
                y = FitRow(r4, y, 18)
            end
            y = y - 6
        end
        y = y - 2

        -- the glossary line earns its row only when one of those labels is
        -- actually on screen
        -- Explain only the labels actually on screen. It printed the
        -- CONTEXTUAL sentence whenever ANY qualified label appeared, so a
        -- list showing only HIGH and LOW carried a definition of a word
        -- the reader could not see - which reads as the addon talking to
        -- itself, and quietly teaches people to skip the small print.
        local seenC, seenL = false, false
        for i = 1, math.min(4, #pri) do
            local cf = pri[i].conf
            if cf == "contextual" then seenC = true end
            if cf == "low" or cf == "sparse" then seenL = true end
        end
        if seenC or seenL then
            y = y - 4
            -- Glossary, not finding: the definitions live in a tooltip
            -- so the list above stays the last thing the eye holds.
            -- TakeRow resets scripts per checkout, so this is pool-safe.
            local note; note, y = TakeRow(y, col)
            note.left:SetWidth(ColW(col) - 20)
            -- Verb has to agree: with one label this read "What
            -- CONTEXTUAL mean" on a live raid screenshot.
            local words, verb
            if seenC and seenL then
                words, verb = "CONTEXTUAL and LOW", "mean"
            else
                words, verb = (seenC and "CONTEXTUAL" or "LOW"), "means"
            end
            note.left:SetText(T.hex(T.muted,
                "What " .. words .. " " .. verb .. "  ·  hover"))
            local showC, showL = seenC, seenL
            note:SetScript("OnEnter", function(s)
                s.hl:Show()
                GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                GameTooltip:SetText("Finding labels", 1, 1, 1)
                if showC then
                    GameTooltip:AddLine("CONTEXTUAL - the fight explains"
                        .. " the difference.", 0.7, 0.72, 0.77, true)
                end
                if showL then
                    GameTooltip:AddLine("LOW - we cannot see enough to"
                        .. " judge it.", 0.7, 0.72, 0.77, true)
                end
                GameTooltip:Show()
            end)
        end
        return y
    end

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
    local cards = {
        { key = "build",     title = "BUILD",     tab = "BUILD" },
        { key = "execution", title = "EXECUTION", tab = "EXECUTION" },
        { key = "survival",  title = "SURVIVAL",  tab = "SURVIVAL" },
    }
    content.ovCards = content.ovCards or {}
    local cw = (CONTENT_W - T.gap * 2) / 3
    for i, spec in ipairs(cards) do
        local a = areas[spec.key]
        local c = content.ovCards[i]
        if not c then
            c = CreateFrame("Button", nil, content)
            c.bg = T.Fill(c, T.card, 0.93)
            c.bg:SetAllPoints()
            T.Border(c, T.border, 0.6)
            c.accent = T.Fill(c, T.violet, 1, "ARTWORK")
            c.accent:SetPoint("TOPLEFT")
            c.accent:SetPoint("BOTTOMLEFT")
            c.accent:SetWidth(3)
            c.title = T.Label(c, T.type.micro, T.muted)
            c.title:SetPoint("TOPLEFT", 16, -12)
            c.status = T.Label(c, 22, T.text, "GameFontNormalHuge")
            c.status:SetPoint("TOPLEFT", 16, -28)
            c.sub = T.Label(c, T.type.micro, T.muted)
            c.sub:SetPoint("BOTTOMLEFT", 16, 14)
            -- Leaves room for the "view" affordance sharing this
            -- baseline. At cw-30 the sub text ran underneath it, and
            -- "reference is not hero-matched" collided with "view" into
            -- one unreadable smear at the card's corner.
            c.sub:SetWidth(cw - 78)
            c.sub:SetJustifyH("LEFT")
            -- AND IT CANNOT WRAP.
            --
            -- Width alone only decides WHERE it wraps, not whether. A
            -- detail string one character too long grew a second line
            -- that rendered below the anchor - through the card's
            -- bottom border and across the "view" label - so the fix
            -- above (shortening the string) held only until the next
            -- string. Wrapping off clips instead, which is a visible
            -- truncation in one card rather than text spilling over the
            -- frame edge. Every detail line these cards carry is
            -- written to fit; this is what happens when one is not.
            if c.sub.SetWordWrap then c.sub:SetWordWrap(false) end
            -- The card has been clickable all along - OnMouseUp opens
            -- the tab - and nothing said so. An interaction nobody
            -- discovers is the same as one that does not exist, and the
            -- concept's cards each carry a "View Build" line for
            -- exactly this reason. Violet, because in this interface
            -- violet marks the interactive, not the important.
            c.go = T.Label(c, T.type.micro, T.violet)
            c.go:SetPoint("BOTTOMRIGHT", -14, 14)
            c.go:SetJustifyH("RIGHT")
            -- a thin meter under the status word: the word says the
            -- verdict, the bar says how close to the edge it is
            c.meterBg = T.Fill(c, T.border, 0.35, "ARTWORK")
            c.meterBg:SetPoint("BOTTOMLEFT", 16, 34)
            c.meterBg:SetHeight(3)
            c.meter = T.Fill(c, T.violet, 1, "ARTWORK", 1)
            c.meter:SetPoint("BOTTOMLEFT", 16, 34)
            c.meter:SetHeight(3)
            -- a very low-alpha wash, kept because it tints the card to
            -- the status colour rather than adding a visible glow
            -- No glow wash. The 3px accent bar already carries the
            -- card's identity; the glow only added weight.
            c.glow = T.Glow(c, T.violet, 0)
            c.glow:SetAllPoints()
            c:SetScript("OnEnter", function(s) s.bg:SetColorTexture(
                T.card[1] * 1.5, T.card[2] * 1.5, T.card[3] * 1.6, 0.95) end)
            c:SetScript("OnLeave", function(s) s.bg:SetColorTexture(
                T.card[1], T.card[2], T.card[3], 0.93) end)
            content.ovCards[i] = c
        end
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", (i - 1) * (cw + T.gap), y)
        c:SetSize(cw, 100)
        c.title:SetText(spec.title)
        -- On THESE cards, not the Execution scorecard. The first
        -- attempt anchored on this same line of text, which is unique -
        -- in the wrong card system. A uniqueness check proves one
        -- occurrence, not the right one, and the label was created here
        -- and written there: the Execution tab crashed on a field that
        -- was never made for it.
        c.go:SetText("view \194\187")
        if a then
            -- RED MEANS SOMETHING COST YOU.
            --
            -- Status returns "bad" for its most severe tier in every
            -- area, and this mapped every "bad" to danger - so six
            -- talent differences rendered in the same red as ten
            -- deaths. A build difference is not harm; it is a choice
            -- the field made differently, and the addon's own colour
            -- grammar reserves red for an outcome that actually cost
            -- the player something.
            --
            -- The severity still comes from the analysis. What is
            -- decided here is how severity LOOKS in an area where the
            -- worst case is still not harm, which is presentation.
            local harmArea = (spec.key == "survival")
            local col = (a.kind == "good" and T.success)
                or (a.kind == "warn" and T.warning)
                or (a.kind == "info" and T.voidblue)
                or (harmArea and T.danger or T.warning)
            -- `col` here is the AREA CARD colour defined four lines
            -- above, not the findings loop's confidence colour. A
            -- rename that swept the whole function caught these three
            -- uses and left their definition alone, so the card block
            -- indexed a nil global and the whole tab failed to draw.
            c.accent:SetColorTexture(col[1], col[2], col[3], 1)
            c.glow:SetColorTexture(col[1], col[2], col[3], 0)
            c.glow:Show()
            -- The COUNT is the headline, not a status word. "CLOSE"
            -- and "LIMITED" are grades wearing different clothes:
            -- they compress evidence into a verdict, which is the one
            -- thing this addon does not do anywhere else. The detail
            -- line already held the real answer - "1 difference, 0
            -- taken by all 21" - so it moves up and the word moves
            -- down to caption it. Navigation, not judgement.
            c.status:SetText(a.count or a.label)
            c.status:SetTextColor(unpack(
                a.count and (a.kind == "good" and T.text or col) or col))
            c.sub:SetText(T.hex(T.muted, a.detail or ""))
            if a.meter then
                local frac = math.max(0.04, math.min(1, a.meter))
                c.meterBg:SetWidth(cw - 32)
                c.meter:SetWidth((cw - 32) * frac)
                c.meter:SetColorTexture(col[1], col[2], col[3], 0.9)
                c.meterBg:Show() c.meter:Show()
            else
                c.meterBg:Hide() c.meter:Hide()
            end
        else
            c.accent:SetColorTexture(T.border[1], T.border[2], T.border[3], 1)
            c.glow:Hide()
            c.meterBg:Hide() c.meter:Hide()
            -- A designed empty state says what is missing and what would
            -- fill it. "NO DATA" says neither, and reads like a failure.
            c.status:SetText("NOT YET")
            c.status:SetTextColor(unpack(T.muted))
            local why = (spec.key == "survival")
                    and "Records deaths as you pull this boss."
                or (spec.key == "execution")
                    and "Fills in after your first pull here."
                or "Needs reference data for your spec on this fight."
            c.sub:SetText(why)
        end
        c:SetScript("OnMouseUp", function() SetTab(spec.tab) end)
        c:Show()
    end
    y = y - 110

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
    local bandTop = y
    local colL = { x = 0, w = math.floor(CONTENT_W * 0.58) }
    local colR = { x = colL.w + T.gap * 2,
                   w = CONTENT_W - colL.w - T.gap * 2 }
    local yL, yR = bandTop, bandTop

    yL = DrawFindings(yL, colL)
    yL = yL - T.gap


    -- First-run journey: a brand-new install has no pulls, no
    -- defensives, no death history - three NO DATA cards and a warning
    -- list carry nobody. Walk them in, in order, then get out of the way.
    local cdb0 = MythicMirrorCharDB or {}
    local firstRun = not (HindsightCharDB and HindsightCharDB.lastPull)
        and (#(cdb0.defensives or {}) + #(cdb0.defItems or {})) == 0
    if firstRun then
        local hist0 = NS.MM and NS.MM.Hist and NS.MM.Hist()
        for _ in pairs((hist0 and hist0.encounters) or {}) do firstRun = false break end
    end
    if firstRun then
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
        yL = yL - 6
        local steps = {
            "1. Set your defensives (click here, or /hind def) so deaths can show what you had available.",
            "2. Pull something - a boss, a key, even a target dummy. Casts and deaths record themselves.",
            "3. Come back. The cards above fill in and the findings list tells you what to look at first.",
        }
        for i, txt in ipairs(steps) do
            local r; r, yL = TakeRow(yL, colL)
            r.left:ClearAllPoints()
            r.left:SetPoint("LEFT", 2, 0)
            r.left:SetWidth(colL.w - 20)
            r.left:SetText(T.hex(i == 1 and T.voidblue or T.text2, txt))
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

    -- The overview read thin: three cards, a short list, and a footnote
    -- floating in empty space. Between the cards and the findings, give
    -- the between-pulls glance a raider actually wants: tonight's pace
    -- and the last pull, one line each. Renders only when data exists.
    local lp = HindsightCharDB and HindsightCharDB.lastPull
    local pace = NS.MM and NS.MM.SessionPace and NS.MM.SessionPace()
    if lp or pace then
        local function mmss(sec)
            sec = math.max(0, math.floor(tonumber(sec) or 0))
            return string.format("%d:%02d", sec / 60, sec % 60)
        end
        yL = TakeHeader("TONIGHT", yL, colL)
        if pace then
            local r; r, yL = TakeRow(yL, colL)
            r.left:SetText(T.hex(T.text2, "Session"))
            r.right:SetText(T.hex(T.text,
                NS.Plural(pace.pulls or 0, "pull"))
                .. (pace.avgDown and T.hex(T.muted,
                    "  ·  avg break " .. mmss(pace.avgDown)) or "")
                .. (pace.combatPct and T.hex(T.muted, string.format(
                    "  ·  %.0f%% of the night in combat", pace.combatPct)) or ""))
        end
        if lp then
            local r; r, yL = TakeRow(yL, colL)
            r.left:SetText(T.hex(T.text2, "Last pull"))
            r.right:SetText(T.hex(T.text, tostring(lp.label or "?"))
                .. T.hex(T.muted, "  ·  " .. mmss(lp.duration or 0)
                    .. "  ·  " .. NS.Plural(lp.events or 0, "cast")))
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
        strip:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
        strip:SetSize(colL.w, 1)
        strip:Show()
        for _, t in ipairs(content.pullTiles) do t:Hide() end
        for _, t in ipairs(content.pullDots) do t:Hide() end
        for _, t in ipairs(content.pullHots) do t:Hide() end
        if content.pullBest then content.pullBest:Hide() end

        local sel2 = NS.SelectedEncounter and NS.SelectedEncounter()
        local mh = NS.MM and NS.MM.Hist and NS.MM.Hist()
        local encKey = (mh and NS.SelectedDeathKey) and select(1, NS.SelectedDeathKey()) or nil
        local pulls = encKey and mh.encounters[encKey]
            and mh.encounters[encKey].pulls or nil

        if pulls and #pulls >= 3 then
            local showN = math.min(28, #pulls)
            local firstP = #pulls - showN + 1
            local bestDur, kills, clean = 0, 0, 0
            for i = 1, #pulls do
                local d = tonumber(pulls[i].dur or pulls[i].duration) or 0
                if d > bestDur then bestDur = d end
                if pulls[i].success then kills = kills + 1 end
                if #(pulls[i].deaths or {}) == 0 then clean = clean + 1 end
            end
            bestDur = math.max(1, bestDur)

            local function mmss2(sec)
                sec = math.max(0, math.floor(tonumber(sec) or 0))
                return string.format("%d:%02d", sec / 60, sec % 60)
            end

            local rlab; rlab, yL = TakeRow(yL, colL)
            rlab.left:SetText(T.hex(T.text2, "Prog"))
            rlab.right:SetText(T.hex(T.muted, string.format(
                "%s  ·  best %s  ·  %s clean",
                NS.Plural(#pulls, "pull"), mmss2(bestDur), tostring(clean))))

            local STRIP_H, DOT_LANE = 40, 10
            local tw = math.max(6, math.min(16,
                (colL.w - 40) / showN - 4))
            local tgap = 4
            -- yL, not y. The prog strip is a 1px anchor frame at the
            -- top of the content area and its tiles are placed relative
            -- to it, so this offset IS the strip's vertical position.
            -- The rename that moved this section into the left column
            -- caught every assignment and every TakeRow call and missed
            -- this read, so the bars drew at the top of the content
            -- area, on top of the findings.
            local yTop = yL - 2

            -- hairline at your best pull, so the staircase has a target
            content.pullBest = content.pullBest
                or T.Fill(strip, T.violet, 0.35, "BACKGROUND")
            content.pullBest:ClearAllPoints()
            content.pullBest:SetPoint("TOPLEFT", strip, "TOPLEFT",
                0, yTop - 1)
            content.pullBest:SetSize(showN * (tw + tgap), 1)
            content.pullBest:Show()

            for i = firstP, #pulls do
                local p = pulls[i]
                local idx = i - firstP + 1
                local dur = tonumber(p.dur or p.duration) or 0
                local hgt = math.max(3, (dur / bestDur) * STRIP_H)
                local x = (idx - 1) * (tw + tgap)

                local t = content.pullTiles[idx]
                if not t then
                    t = T.Fill(strip, T.card, 1, "ARTWORK")
                    content.pullTiles[idx] = t
                end
                if p.success then
                    t:SetColorTexture(T.success[1], T.success[2], T.success[3], 0.85)
                else
                    t:SetColorTexture(T.violet[1] * 0.85, T.violet[2] * 0.85,
                        T.violet[3] * 0.95, 0.75)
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
                        GameTooltip:AddLine("no deaths", 0.4, 0.85, 0.5)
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
            yL = yL - STRIP_H - DOT_LANE - 12
        elseif pulls and #pulls > 0 then
            -- a deliberate empty state beats one lone tile that looks
            -- like a rendering artifact
            local rlab; rlab, yL = TakeRow(yL, colL)
            rlab.left:SetText(T.hex(T.text2, "Prog"))
            rlab.right:SetText(T.hex(T.muted, string.format(
                "%s so far - three and this fills in",
                NS.Plural(#pulls, "pull"))))
        end
        yL = yL - 6
    end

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
        local k5 = (mh5 and NS.SelectedDeathKey)
            and select(1, NS.SelectedDeathKey()) or nil
        local enc5 = k5 and mh5 and mh5.encounters and mh5.encounters[k5]
        local plist = enc5 and enc5.pulls
        if type(plist) == "table" and #plist > 0 then
            yR = TakeHeader("RECENT PULLS", yR, colR)
            local shown = 0
            for i = #plist, 1, -1 do
                if shown >= 5 then break end
                local pu = plist[i]
                if type(pu) == "table" then
                    shown = shown + 1
                    local nd = #(pu.deaths or {})
                    local mins = math.floor((pu.duration or 0) / 60)
                    local secs = math.floor((pu.duration or 0) % 60)
                    local rr; rr, yR = TakeRow(yR, colR)
                    T.EvidenceRow(rr, {
                        accent = pu.success and T.success or T.danger,
                        titleW = colR.w - 150,
                        title = string.format("%s   %s",
                            T.hex(pu.success and T.success or T.danger,
                                pu.success and "Kill" or "Wipe"),
                            T.hex(T.muted, tostring(pu.date or ""))),
                        evidence = string.format("%s   %s",
                            T.hex(T.text2, (nd == 0) and "no deaths"
                                or NS.Plural(nd, "death")),
                            T.hex(T.text2, string.format("%d:%02d",
                                mins, secs))),
                    })
                end
            end
            yR = yR - 6
        end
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
        local k4 = (mh4 and NS.SelectedDeathKey)
            and select(1, NS.SelectedDeathKey()) or nil
        local okC, chg = pcall(function()
            return k4 and NS.MM.WhatChanged and NS.MM.WhatChanged(k4) or nil
        end)
        if okC and type(chg) == "table" and chg.rows and #chg.rows > 0 then
            yL = TakeHeader("WHAT CHANGED", yL, colL)
            local cap; cap, yL = TakeRow(yL, colL)
            cap.left:SetWidth(colL.w - 20)
            cap.left:SetText(T.hex(T.muted, string.format(
                "your last %d pulls against the %d before",
                chg.window, chg.window)))
            for i = 1, math.min(3, #chg.rows) do
                local rowd = chg.rows[i]
                local label, col
                if rowd.state == "resolved" then
                    label, col = "PATTERN RESOLVED", T.success
                elseif rowd.state == "improved" then
                    label, col = "LESS OFTEN", T.success
                elseif rowd.state == "worse" then
                    -- Amber, not red. Red is reserved for something that
                    -- actually cost you - the deaths themselves - and a
                    -- change in how often is not the same event as the
                    -- harm.
                    label, col = "MORE OFTEN", T.warning
                else
                    label, col = "UNCHANGED", T.muted
                end
                local rw; rw, yL = TakeRow(yL, colL)
                rw.left:SetWidth(colL.w - 170)
                rw.left:SetText(T.hex(T.text, tostring(rowd.name or "?")))
                rw.right:SetText(string.format("%s   %s",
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
                        rowd.was, rowd.now)),
                    T.hex(col, label)))
            end
            yL = yL - 6
        end
    end

    -- Rejoin at whichever column ran longer.
    y = math.min(yL, yR)

    -- A positive counterweight to the findings list: the thing that
    -- used to kill you and has stopped. It was buried three scrolls down
    -- on another tab, and it is the most motivating line the addon can
    -- produce.
    do
        local sel3 = NS.SelectedEncounter and NS.SelectedEncounter()
        local mh3 = NS.MM and NS.MM.Hist and NS.MM.Hist()
        local k3 = (mh3 and NS.SelectedDeathKey)
            and select(1, NS.SelectedDeathKey()) or nil
        local sum3 = k3 and NS.MM.BuildEncounterSummary
            and select(2, pcall(NS.MM.BuildEncounterSummary, k3)) or nil
        if type(sum3) == "table" then
            -- shapes per MM_Analysis: retired is a single record with
            -- .name/.pulls; streak is { current, record, newRecord }
            local line
            local r0 = sum3.retired
            if r0 and (r0.pulls or 0) >= 3 then
                line = string.format("%s hasn't killed you in %s.",
                    tostring(r0.name or "That"),
                    NS.Plural(r0.pulls or 0, "pull"))
            elseif sum3.streak and (sum3.streak.current or 0) >= 2 then
                line = string.format("%s without dying%s.",
                    NS.Plural(sum3.streak.current, "pull"),
                    sum3.streak.newRecord and " - a new best" or "")
            end
            if line then
                local rr; rr, y = TakeRow(y)
                rr.left:SetWidth(CONTENT_W - 20)
                -- The green already says this is the good news; the
                -- marker was a box on a live client.
                rr.left:SetText(T.hex(T.success, line))
                y = y - 4
            end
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
-- DEATHS tab
-- ============================================================
-- Renders MythicMirror's analysis inside this shell. The recording layer
-- runs regardless of which tab is open, so this is purely a view.

local function MMSummary()
    local MM = NS.MM
    if not MM then return nil, "Death recording is not loaded." end

    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    local name = sel and sel.name
    local isDungeon = sel and sel.kind == "dungeon"

    local hist = MM.Hist and MM.Hist() or nil
    if not hist then return nil, "Death recording is not available." end

    local selectedKey = NS.SelectedDeathKey and select(1, NS.SelectedDeathKey()) or nil

    if isDungeon and MM.BuildRunSummary then
        local key = selectedKey
        -- If the selected dungeon has a live/just-finished run, the exact
        -- mapID key is authoritative. Do not fall back to another dungeon
        -- with the same display name.
        if not key and MM.lastRunKey and tostring(MM.lastRunKey) == tostring(sel and sel.id)
            and hist.runs[MM.lastRunKey] then
            key = MM.lastRunKey
        end
        if key then return MM.BuildRunSummary(key), nil, true end
        -- A key's deaths are only written to history when the RUN ends.
        -- Die three times, alt-tab to look, and the tab says "nothing
        -- recorded" - which reads as the addon being broken, because from
        -- where the player is standing it is. Say what is actually true.
        local live = MM.run
        if live and live.deaths and #live.deaths > 0 then
            local names = {}
            for i = 1, math.min(3, #live.deaths) do
                names[i] = tostring(live.deaths[i].spellName
                    or live.deaths[i].cause or "?")
            end
            return nil, string.format(
                "%s recorded in this run so far (%s).@They are saved when the"
                .. " key ends - finish or leave the dungeon and they appear here.",
                NS.Plural(#live.deaths, "death"), table.concat(names, ", "))
        end
        return nil, "No runs recorded in " .. tostring(name) .. " yet."
    end

    if MM.BuildEncounterSummary then
        local key = selectedKey
        if key then return MM.BuildEncounterSummary(key), nil, false end
    end

    local n = 0
    for _ in pairs(hist.encounters or {}) do n = n + 1 end
    if n > 0 then
        return nil, string.format(
            "Nothing recorded on %s yet. %d other encounter%s have history.",
            tostring(name or "this encounter"), n, n == 1 and "" or "s")
    end
    return nil, "No pulls recorded yet."
end

local function DrawDeaths(y)
    -- Deaths recorded outside any pull, newest first. Fetched before
    -- the early return below, because that return is exactly the case
    -- they exist to cover.
    local function LooseDeaths()
        local ld = MythicMirrorCharDB and MythicMirrorCharDB.looseDeaths
        if not ld then return nil end
        local zoneNow = (NS.MM and NS.MM.CurrentZone and NS.MM.CurrentZone())
        local list = zoneNow and ld[zoneNow]
        if list and list[1] then return list, zoneNow end
        -- No match for where we are standing: take the most recent from
        -- anywhere rather than showing nothing.
        local best, bestZone
        for zone, l in pairs(ld) do
            if l[1] and (not best or (l[1].at or 0) > (best[1].at or 0)) then
                best, bestZone = l, zone
            end
        end
        if best then return best, bestZone end
        return nil
    end

    local s, why = MMSummary()
    if not s then
        -- NO ENCOUNTER DATA IS NOT THE SAME AS NO DEATHS.
        --
        -- MMSummary returns nil when nothing has been recorded against
        -- the selected encounter, and this returned immediately - so a
        -- player who died six times on trash in a dungeon that is not a
        -- keystone saw "nothing recorded yet" while the addon held
        -- every one of those deaths, cause included.
        local loose, lzone = LooseDeaths()
        if loose and loose[1] then
            y = TakeHeader("DEATHS OUTSIDE A RECORDED PULL"
                .. (lzone and ("  ·  " .. string.upper(lzone)) or ""), y)
            local intro; intro, y = TakeRow(y)
            intro.left:SetWidth(CONTENT_W - 20)
            intro.left:SetText(T.hex(T.muted,
                "Trash and open-world deaths are not part of a boss pull or"
                .. " a keystone run, so there is nothing to compare them"
                .. " against - but what killed you is still worth seeing."))
            y = y - 4
            for i = 1, math.min(6, #loose) do
                local d = loose[i]
                local r; r, y = TakeRow(y)
                Stripe(r, i)
                T.EvidenceRow(r, {
                    icon = d.icon
                        or (NS.SpellTexture and NS.SpellTexture(d.causeID))
                        or 134400,
                    accent = T.danger,
                })
                -- d.cause already carries "Spell (Source)" from
                -- CauseLabel; d.spellName is the bare ability. Prefer
                -- the labelled form so a melee death reads "Melee
                -- (Enthralled Shaman)" rather than a bare "Melee" that
                -- names no attacker.
                r.left:SetText(T.hex(T.text,
                    tostring(d.cause or d.spellName or "cause not recorded")))
                local bits = {}
                if d.amount and NS.MM and NS.MM.FormatNum then
                    bits[#bits + 1] = NS.MM.FormatNum(d.amount)
                end
                if d.blizzAvoidable and d.blizzAvoidable > 0 then
                    bits[#bits + 1] = T.hex(T.warning, "TELEGRAPHED")
                end
                r.right:SetText(T.hex(T.muted, table.concat(bits, "  ·  ")))
            end
            y = y - 6
            local tail; tail, y = TakeRow(y)
            tail.left:SetWidth(CONTENT_W - 20)
            tail.left:SetText(T.hex(T.muted,
                "Pull a boss or run a keystone and this tab compares your"
                .. " deaths across pulls instead."))
            return y
        end
        y = TakeHeader("NOTHING RECORDED YET", y)
        for line in tostring(why or "Nothing recorded yet."):gmatch("[^@]+") do
            local r; r, y = TakeRow(y)
            r.left:SetWidth(CONTENT_W - 20)
            r.left:SetText(T.hex(T.text2, line))
        end
        local r2; r2, y = TakeRow(y)
        r2.left:SetWidth(CONTENT_W - 20)
        r2.left:SetText(T.hex(T.muted,
            "Deaths record themselves, including what killed you and which"
            .. " defensives were available at the time."))
        y = y - 6
        local r3; r3, y = TakeRow(y)
        r3.left:SetWidth(CONTENT_W - 20)
        r3.left:SetText(T.hex(T.voidblue, "/hind demo")
            .. T.hex(T.muted, "   shows this tab with a synthetic death."))
        return y
    end

    -- headline numbers, same shape as the rotation scorecards
    y = TakeHeader("THIS ENCOUNTER", y)
    local tiles = {
        -- "1 RUNS" reads as broken. NS.Plural returns "1 run"; the tile
        -- label wants the bare word, so pluralise by count directly.
        { value = tostring(s.pulls or s.runs or 0),
          label = (function()
              local n = tonumber(s.pulls or s.runs) or 0
              if s.runs and not s.pulls then
                  return n == 1 and "RUN" or "RUNS"
              end
              return n == 1 and "PULL" or "PULLS"
          end)() },
        -- "DEATHS IN PULLS", not "YOUR DEATHS": the screenshot showed
        -- this tile reading 0 directly above a section titled YOUR
        -- LAST DEATH. Both were correct - the tile counts recorded
        -- pulls, the section shows a death outside one - but a reader
        -- meets the contradiction before the explanation. Scope the
        -- label and the contradiction never forms.
        { value = tostring(s.totalDeaths or 0),
          label = ((tonumber(s.totalDeaths) or 0) == 1)
              and "DEATH IN PULLS" or "DEATHS IN PULLS" },
        -- A dash reads as "broken", not as "none yet". Derive it from
        -- the pulls we already have rather than depending on a running
        -- counter that only exists once you have died at least once.
        -- bestClean is computed from the pulls on screen; streak.record
        -- is an all-time counter that can exceed the number of pulls
        -- being shown, which reads as a contradiction.
        -- Recurring patterns, not a streak. A clean streak is a
        -- PROGRESSION statistic - it says how the night is going, not
        -- what killed you - and it sat in the top row of a tab whose
        -- job is investigating deaths. The count of repeating causes
        -- is the thing this screen is actually about, and it is the
        -- number the section below expands on.
        -- Count only causes that actually RECUR. This counted every
        -- cluster, so a boss that killed you once each in three
        -- different ways reported "3 RECURRING PATTERNS" above a list
        -- reading 1x, 1x, 1x - and the Overview card, which uses the
        -- n >= 2 test, said "1 recurring cause" on the same data. Same
        -- definition in both places, and the one the word means.
        { value = tostring((function()
              local n = 0
              for _, c in ipairs(s.clusters or {}) do
                  if (c.n or 0) >= 2 then n = n + 1 end
              end
              if n == 0 and not s.clusters and s.places then
                  return #s.places
              end
              return n
          end)()),
          label = (function()
              local n = 0
              for _, c in ipairs(s.clusters or {}) do
                  if (c.n or 0) >= 2 then n = n + 1 end
              end
              if n == 0 and not s.clusters and s.places then n = #s.places end
              -- "1 RECURRING PATTERNS" on a live screenshot. Same
              -- count expression as the value above, so the two can
              -- never disagree about which word to use.
              return n == 1 and "RECURRING PATTERN" or "RECURRING PATTERNS"
          end)() },
    }
    content.mmTiles = content.mmTiles or {}
    local cw = (CONTENT_W - T.gap * 2) / 3
    for i, d in ipairs(tiles) do
        local c = content.mmTiles[i]
        if not c then
            c = CreateFrame("Frame", nil, content)
            c.bg = T.Fill(c, T.card, 0.93)
            c.bg:SetAllPoints()
            T.Border(c, T.border, 0.6)
            c.num = T.Label(c, T.type.metricSm, T.text, "GameFontNormalHuge")
            c.num:SetPoint("TOPLEFT", 12, -12)
            c.lab = T.Label(c, T.type.micro, T.muted)
            c.lab:SetPoint("BOTTOMLEFT", 12, 10)
            content.mmTiles[i] = c
        end
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", (i - 1) * (cw + T.gap), y)
        c:SetSize(cw, 66)
        c.num:SetText(d.value)
        c.lab:SetText(d.label)
        c:Show()
    end
    y = y - 74

    if NS.MM and NS.MM.standaloneDetected then
        local rw; rw, y = TakeRow(y)
        rw.left:SetText(T.hex(T.warning,
            "MythicMirror is also enabled - counts here may be doubled from before."))
        y = y - 2
    end

    -- Without a tracked defensive there is nothing to report about
    -- defensive state; the death itself remains fully visible.
    local cdb = MythicMirrorCharDB or {}
    local nDef = #(cdb.defensives or {}) + #(cdb.defItems or {})
    if nDef == 0 then
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.warning,
            "No defensives tracked - deaths cannot show what you had available."))
        local r2; r2, y = TakeRow(y)
        r2.left:SetText(T.hex(T.voidblue, "Click here, or type /hind def, to set them up."))
        r2:SetScript("OnMouseUp", function()
            if NS.ToggleSettings then NS.ToggleSettings() end
        end)
        y = y - 4
    end

    -- what keeps killing you
    local clusters = s.clusters or s.places
    if clusters and #clusters > 0 then
        -- The header must not claim recurrence the rows disprove. A
        -- live screenshot showed "0 RECURRING PATTERNS" in the tile
        -- directly above a section headed RECURRING DEATH PATTERNS
        -- listing a single 1x cause. The tile was right; the header
        -- was describing a different question. Same n >= 2 test in
        -- both places, so they cannot disagree again.
        local recurs = false
        for _, c in ipairs(clusters) do
            if (c.n or c.count or 0) >= 2 then recurs = true break end
        end
        y = TakeHeader(recurs and "RECURRING DEATH PATTERNS"
            or "DEATHS BY CAUSE", y)
        -- The summary keeps only the strongest three causes, so on a
        -- rough night the counts above do not add up to the list below.
        -- Say so rather than leaving the reader to notice it themselves
        -- and conclude one of the two numbers is wrong.
        -- Counted over `clusters` - the list the loop below draws. It
        -- counted s.clusters, which is nil for a RUN summary (those use
        -- s.places), so a key rendered "Showing the 0 strongest causes,
        -- covering 0 of your 2 deaths" directly above a listed cause -
        -- both numbers wrong, above a list disproving them.
        do
            local shown = math.min(6, #clusters)
            local listed = 0
            -- `c.n or c.count` - the same fallback the row loop uses.
            -- Reading only .n was right for boss clusters and silently
            -- zero for run clusters, which name the field `count`, so a
            -- key read "covering 0 of your 2 deaths" directly above a
            -- listed cause. Two wrong numbers over a list disproving them.
            for i = 1, shown do
                local c = clusters[i]
                listed = listed + (c.n or c.count or 0)
            end
            local total = s.totalDeaths or listed
            if total > listed then
                local tr
                tr, y = TakeNote(y, string.format(
                    "Showing the %d strongest cause%s, covering %d of your %d"
                    .. " deaths here. The rest did not repeat.",
                    shown, shown == 1 and "" or "s", listed, total))
            end
        end
        for i = 1, math.min(6, #clusters) do
            local c = clusters[i]
            local r; r, y = TakeRow(y)
            Stripe(r, i)
            -- Unconditional now. This used to skip the whole block when
            -- a cause had no icon, which left those rows starting at
            -- x=0 while every other row in the same list started at 28 -
            -- so a list mixing them came out ragged. EvidenceRow draws a
            -- dot in the icon's place and keeps the text origin, which
            -- is the raggedness the component exists to remove.
            T.EvidenceRow(r, {
                icon = c.icon
                    or (c.causeID and NS.SpellTexture
                        and NS.SpellTexture(c.causeID))
                    or (c.causeID and 134400) or nil,
                accent = (c.verdict == "AVOIDABLE" and T.danger)
                    or (c.verdict == "TELEGRAPHED - TOOLS READY" and T.warning)
                    or T.border,
            })
            local n = c.n or c.count or 0
            local verdict = ""
            if c.verdict == "AVOIDABLE" then
                verdict = "  " .. T.hex(T.danger, "AVOIDABLE")
            elseif c.verdict == "TELEGRAPHED - TOOLS READY" then
                -- Two separate facts, rendered as two chips. Bundled,
                -- they read as the conclusion "you should have pressed
                -- something" - which neither fact establishes. Apart,
                -- the reader draws their own.
                verdict = "  " .. T.hex(T.warning, "TELEGRAPHED")
                    .. "  " .. T.hex(T.reference, "DEFENSIVE READY")
            elseif c.verdict == "UNAVOIDABLE" then
                verdict = "  " .. T.hex(T.muted, "UNAVOIDABLE")
            end
            local function clock(t)
                return NS.FormatTime and NS.FormatTime(t)
                    or string.format("%d:%02d", (t or 0) / 60, (t or 0) % 60)
            end
            -- WHEN leads when the deaths cluster at one point. Four
            -- deaths at 1:33 is a PHASE problem - the most actionable
            -- fact on this tab - and it was a muted timestamp on the
            -- right edge. The clock takes the headline position in
            -- full-strength text; the ability follows it. A cause that
            -- killed at several different points keeps the old layout,
            -- because there the ability is the pattern, not the time.
            local tight = (c.mean ~= nil)
                and not (c.times and #c.times > 1)
            if tight then
                r.left:SetText(T.hex(T.text, "around " .. clock(c.mean))
                    .. "   " .. T.hex(T.text2,
                        tostring(c.cause or "cause not recorded")) .. verdict)
                r.right:SetText(T.hex(T.text2, string.format("%dx", n)))
            else
                r.left:SetText(string.format("%s%s",
                    tostring(c.cause or "cause not recorded"), verdict))
                local when
                if c.times and #c.times > 1 then
                    -- a cause that killed you at several points says
                    -- WHERE, which is the actionable part
                    local parts = {}
                    for j = 1, math.min(3, #c.times) do parts[j] = clock(c.times[j]) end
                    when = "  at " .. table.concat(parts, ", ")
                        .. (#c.times > 3 and " ..." or "")
                elseif c.mean then
                    when = "  around " .. clock(c.mean)
                end
                r.right:SetText(T.hex(T.text2, string.format("%dx", n))
                    .. (when and T.hex(T.muted, when) or ""))
            end

            -- The tool has to be able to hear "no it isn't". Shift-click
            -- says avoidable, ctrl-click says unavoidable - and the
            -- player's ruling outranks Blizzard's telegraph flag and our
            -- shipped data both.
            r.__cid, r.__cname = c.causeID, c.spellName or c.cause
            r:SetScript("OnMouseUp", function(sb)
                local MM = NS.MM
                if not MM then return end
                if IsControlKeyDown and IsControlKeyDown() then
                    if MM.MarkUnavoidable then
                        MM.MarkUnavoidable(sb.__cid, sb.__cname)
                        NS.Refresh()
                    end
                elseif IsShiftKeyDown and IsShiftKeyDown() then
                    if MM.FlagSpell then
                        MM.FlagSpell(sb.__cid, sb.__cname)
                        NS.Refresh()
                    end
                end
            end)
            r:SetScript("OnEnter", function(sb)
                sb.hl:Show()
                GameTooltip:SetOwner(sb, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine(tostring(sb.__cname or "?"), 1, 0.82, 0)
                GameTooltip:AddLine("Shift-click: mark avoidable", 0.7, 0.7, 0.7)
                GameTooltip:AddLine("Ctrl-click: mark unavoidable", 0.7, 0.7, 0.7)
                GameTooltip:Show()
            end)
        end
        -- One framing line, only when it applies: repeated deaths at
        -- one clock time are the fight doing the same thing to you at
        -- the same moment. That is the reading this section exists to
        -- produce, so say it once - under the list, not per row.
        do
            local anyTight = false
            for i = 1, math.min(6, #clusters) do
                local c = clusters[i]
                if (c.n or 0) >= 2 and c.mean ~= nil
                    and not (c.times and #c.times > 1) then
                    anyTight = true
                    break
                end
            end
            if anyTight then
                local tn
                tn, y = TakeNote(y,
                    "Deaths that repeat at one clock time are a phase"
                    .. " problem - look at what the fight does there,"
                    .. " not just at the ability that landed.")
            end
        end
    else
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.success, "No repeating death cause yet."))
    end

    -- The two things the standalone card led with: what killed you, and
    -- what you had available when it did. Without these the tab is just a
    -- tally.
    local deaths = s.lastPullDeaths or s.lastRunDeaths
    local newest = deaths and deaths[#deaths]
    -- A death outside a pull still belongs on this tab.
    --
    -- Trash in a dungeon that is not a keystone produces neither an
    -- encounter nor a run, so the death attaches to nothing and the tab
    -- showed nothing at all for a death that plainly happened. The
    -- cause, the damage into it and the defensives that were up are
    -- local facts needing no reference, so they are shown - labelled
    -- as outside a recorded pull, because that is true and the reader
    -- should not think it belongs to the selected encounter.
    local looseUsed = false
    if not newest then
        local zoneNow = (NS.MM and NS.MM.CurrentZone and NS.MM.CurrentZone())
            or nil
        local ld = MythicMirrorCharDB and MythicMirrorCharDB.looseDeaths
        local list = ld and (ld[zoneNow or ""] or nil)
        if not list and ld then
            -- no zone match: take the most recent from anywhere
            local bestAt
            for _, l in pairs(ld) do
                if l[1] and (not bestAt or (l[1].at or 0) > bestAt) then
                    bestAt, list = l[1].at or 0, l
                end
            end
        end
        if list and list[1] then
            newest = list[1]
            looseUsed = true
        end
    end
    if newest then
        y = y - T.gap
        y = TakeHeader(looseUsed
            and "YOUR LAST DEATH  ·  OUTSIDE A RECORDED PULL"
            or "YOUR LAST DEATH", y)

        local r; r, y = TakeRow(y)
        T.EvidenceRow(r, {
            icon = newest.icon
                or (NS.SpellTexture and NS.SpellTexture(newest.causeID))
                or 134400,
            accent = T.danger,
            title = T.hex(T.text, tostring(newest.spellName or newest.cause
                or "cause not recorded")),
        })
        local meta = {}
        if newest.amount and NS.MM and NS.MM.FormatNum then
            local amtTxt = NS.MM.FormatNum(newest.amount)
            if newest.overkill and tonumber(newest.overkill)
               and tonumber(newest.overkill) > 0 then
                -- the margin matters: 50K over lethal is a near-miss a
                -- defensive covers; 500K over is a mechanic failure
                amtTxt = amtTxt .. " (" .. NS.MM.FormatNum(newest.overkill)
                    .. " over lethal)"
            end
            meta[#meta + 1] = amtTxt
        end
        if newest.t then
            meta[#meta + 1] = string.format("at %d:%02d",
                math.floor(newest.t / 60), newest.t % 60)
        end
        r.right:SetText(T.hex(T.muted, table.concat(meta, "  ·  ")))

        if newest.tickedAfter then
            local rt; rt, y = TakeRow(y)
            rt.left:SetText(T.hex(T.muted,
                newest.tickedAfter .. " kept ticking afterwards."))
        end

        if not newest.recap or #newest.recap == 0 then
            local rt; rt, y = TakeRow(y)
            rt.left:SetText(T.hex(T.warning,
                "Timeline unavailable for this death. The death itself is recorded; "
                .. "the client did not provide a readable recap."))
        end

        -- The hits that killed you, as a chart: column height is damage,
        -- time runs left to right, and the killing blow is the last bar.
        -- A sentence listing spell names cannot show that four ticks and
        -- one big hit are different problems.
        local events = {}
        for _, e in ipairs(newest.recap or {}) do
            if not e.mine and (tonumber(e.amt) or 0) > 0 then
                events[#events + 1] = e
            end
        end
        -- The recap arrives most-recent-first, which put the killing blow
        -- at the left of a chart whose whole point is that time runs
        -- rightwards. Sort by timestamp where we have one, else reverse.
        local haveTs = true
        for _, e in ipairs(events) do
            if tonumber(e.ts) == nil then haveTs = false break end
        end
        if haveTs then
            table.sort(events, function(a, b) return tonumber(a.ts) < tonumber(b.ts) end)
        else
            local rev = {}
            for i = #events, 1, -1 do rev[#rev + 1] = events[i] end
            events = rev
        end
        if #events > 0 then
            local CH, BASE, ICON, LEFT = 210, 42, 20, 52
            local shown = math.min(14, #events)
            local first = #events - shown + 1
            local maxAmt, totalDmg = 1, 0
            for i = first, #events do
                local a = tonumber(events[i].amt) or 0
                maxAmt = math.max(maxAmt, a)
                totalDmg = totalDmg + a
            end
            totalDmg = math.max(1, totalDmg)
            -- (the running-total line is gone: testers read it as noise;
            -- the caption already states the window total, and the space
            -- now belongs to defensive coverage)

            content.dmgChart = content.dmgChart or (function()
                local c = CreateFrame("Frame", nil, content)
                c.bg = T.Fill(c, T.panel, 0.45)
                c.bg:SetAllPoints()
                T.Border(c, T.border, 0.45)
                c.bars, c.icons, c.hots, c.labels = {}, {}, {}, {}
                c.axis = T.Fill(c, T.border, 0.8, "ARTWORK")
                return c
            end)()
            local c = content.dmgChart
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", 0, y)
            c:SetSize(CONTENT_W, CH)
            c:Show()
            for _, t in ipairs(c.bars) do t:Hide() end
            for _, t in ipairs(c.icons) do t:Hide() end
            for _, t in ipairs(c.hots) do t:Hide() end
            for _, t in ipairs(c.labels) do t:Hide() end
            for _, t in ipairs(c.times or {}) do t:Hide() end
            for _, t in ipairs(c.cumDots or {}) do t:Hide() end
            for _, t in ipairs(c.cumLines or {}) do t:Hide() end
            for _, t in ipairs(c.iconTxt or {}) do t:Hide() end
            for _, t in ipairs(c.overCaps or {}) do t:Hide() end
            for _, t in ipairs(c.ribbons or {}) do t:Hide() end

            c.axis:ClearAllPoints()
            c.axis:SetPoint("BOTTOMLEFT", LEFT, BASE)
            c.axis:SetPoint("BOTTOMRIGHT", -12, BASE)
            c.axis:SetHeight(1)
            c.axis:Show()

            -- a Y axis so the bars mean something in absolute terms
            local usableH0 = CH - BASE - 22
            c.grid = c.grid or {}
            c.gridLbl = c.gridLbl or {}
            for gi = 1, 3 do
                local frac = gi / 3
                local g = c.grid[gi]
                if not g then
                    g = T.Fill(c, T.border, 0.35, "BACKGROUND")
                    c.grid[gi] = g
                end
                g:ClearAllPoints()
                g:SetPoint("BOTTOMLEFT", LEFT, BASE + frac * usableH0)
                g:SetPoint("BOTTOMRIGHT", -12, BASE + frac * usableH0)
                g:SetHeight(1)
                g:Show()

                local lb = c.gridLbl[gi]
                if not lb then
                    lb = T.Label(c, T.type.tiny, T.muted)
                    lb:SetJustifyH("RIGHT")
                    lb:SetWidth(LEFT - 16)
                    c.gridLbl[gi] = lb
                end
                lb:ClearAllPoints()
                lb:SetPoint("BOTTOMLEFT", 6, BASE + frac * usableH0 - 5)
                -- labels follow the same square-root scale as the bars
                local v = maxAmt * (frac * frac)
                lb:SetText((NS.MM and NS.MM.FormatNum and NS.MM.FormatNum(v))
                    or tostring(math.floor(v)))
                lb:Show()
            end

            local vaxis = c.vaxis
            if not vaxis then
                vaxis = T.Fill(c, T.border, 0.6, "ARTWORK")
                c.vaxis = vaxis
            end
            vaxis:ClearAllPoints()
            vaxis:SetPoint("BOTTOMLEFT", LEFT, BASE)
            vaxis:SetPoint("TOPLEFT", LEFT, -6)
            vaxis:SetWidth(1)
            vaxis:Show()

            local slot = (CONTENT_W - LEFT - 24) / shown
            -- Bars were laid out by index while the labels underneath
            -- read in seconds, so a 2s lull and a 0.3s double-tap drew
            -- identically - flattening the one pattern this chart exists
            -- to show. Position by timestamp when we have one.
            local plotW0 = CONTENT_W - LEFT - 24
            local tA = tonumber(events[first].ts)
            local tB = tonumber(events[#events].ts)
            local timed = tA and tB and (tB - tA) > 0.25
            local tSpan = timed and (tB - tA) or 1
            local function xAtRaw(i)
                if not timed then return LEFT + (i - first + 0.5) * slot end
                local ts = tonumber(events[i].ts) or tA
                -- leave a half-slot margin so the first and last bars
                -- (the killing blow especially) are never clipped
                local m = math.min(slot, plotW0 * 0.08) / 2
                return LEFT + m + ((ts - tA) / tSpan) * (plotW0 - m * 2)
            end

            -- MINIMUM SEPARATION.
            --
            -- Time-positioning is right - a 2s lull and a 0.3s
            -- double-tap must not draw identically - but it means hits
            -- landing within a few hundred ms sit on top of each other,
            -- and the icons, value labels and time ticks all pile into
            -- the same few pixels. Shrinking the icons helped and did
            -- not fix it, because the positions themselves collide.
            --
            -- So push overlapping points apart to a readable minimum
            -- while KEEPING THEIR ORDER, then, if the spread ran past
            -- the right edge, slide the whole run back. The result is
            -- still time-ordered and still shows lulls as gaps; only
            -- sub-threshold spacing is distorted, and the tick labels
            -- underneath keep stating the true times.
            local xs = {}
            for i = first, #events do xs[i] = xAtRaw(i) end
            if timed then
                local MINSEP = math.min(ICON + 3, plotW0 / math.max(1, shown))
                for i = first + 1, #events do
                    if xs[i] - xs[i - 1] < MINSEP then
                        xs[i] = xs[i - 1] + MINSEP
                    end
                end
                local overshoot = xs[#events] - (LEFT + plotW0)
                if overshoot > 0 then
                    -- pull the run back, then re-settle leftwards so the
                    -- shift cannot push the first bar off the axis
                    for i = first, #events do xs[i] = xs[i] - overshoot end
                    for i = #events - 1, first, -1 do
                        if xs[i + 1] - xs[i] < MINSEP then
                            xs[i] = xs[i + 1] - MINSEP
                        end
                    end
                    if xs[first] < LEFT + 2 then
                        local back = (LEFT + 2) - xs[first]
                        for i = first, #events do xs[i] = xs[i] + back end
                    end
                end
            end
            local function xAt(i) return xs[i] or xAtRaw(i) end
            -- narrowest real spacing decides bar width, so hits landing
            -- in the same instant stay distinguishable
            local minGapPx = plotW0
            if timed then
                for i = first + 1, #events do
                    local d = xAt(i) - xAt(i - 1)
                    if d > 0.5 and d < minGapPx then minGapPx = d end
                end
            end

            -- shaded bands where a tracked defensive was active
            local fromTs = tonumber(events[first].ts)
            local toTs = tonumber(events[#events].ts)
            c.bands = c.bands or {}
            c.bandIcons = c.bandIcons or {}
            for _, b in ipairs(c.bands) do b:Hide() end
            for _, b in ipairs(c.bandIcons) do b:Hide() end
            local mits = (NS.MitigationIn and fromTs and toTs)
                and NS.MitigationIn(fromTs - 1, toTs + 1) or {}
            local span = math.max(0.1, (toTs or 1) - (fromTs or 0))
            for mi, m in ipairs(mits) do
                if mi > 4 then break end
                local x1 = math.max(0, (m.start - fromTs) / span)
                local x2 = math.min(1, (m.stop - fromTs) / span)
                if x2 > x1 then
                    local band = c.bands[mi]
                    if not band then
                        band = T.Fill(c, T.success, 0.12, "BACKGROUND")
                        c.bands[mi] = band
                    end
                    local plotW = CONTENT_W - LEFT - 24
                    -- Soft edges, deliberately. The epoch conversion behind
                    -- these bands has one-second granularity, on a chart
                    -- whose x axis resolves to tenths - so a hard boundary
                    -- would claim a precision we cannot deliver on the one
                    -- chart built to answer "was it up when I died?".
                    -- 0.17 on this background rendered as a filled green box that
                    -- swallowed the bars inside it. A band is context, not a
                    -- subject; it should sit behind the data, not in front.
                    -- A FLOOR STRIP, not a full-height wash. Filling the
                    -- whole plot height painted a solid green block over
                    -- the left quarter of the chart, and the damage bars
                    -- inside it stopped reading as bars at all - the
                    -- context swallowed the subject on the one chart
                    -- built to be read carefully. As a strip along the
                    -- base it still answers "was it up, and for how
                    -- long", which is the only question it exists to
                    -- answer, and the bars stay legible on top of it.
                    band:SetColorTexture(T.success[1], T.success[2],
                        T.success[3], 0.55)
                    band:ClearAllPoints()
                    -- Along the TOP of the plot. The floor is crowded -
                    -- axis at BASE, spell icons below it - and anchoring
                    -- there clipped them. Nothing lives above the tallest
                    -- bar, so a coverage strip up there collides with
                    -- nothing and still reads left-to-right as time.
                    band:SetPoint("TOPLEFT", c, "TOPLEFT",
                        LEFT + x1 * plotW, -(6 + (mi - 1) * 6))
                    band:SetSize(math.max(3, (x2 - x1) * plotW), 3)
                    band:Show()

                    local bi = c.bandIcons[mi]
                    if not bi then
                        bi = c:CreateTexture(nil, "ARTWORK", nil, 3)
                        bi:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                        c.bandIcons[mi] = bi
                    end
                    bi:SetTexture(m.icon)
                    -- Icon sits ON the strip, left-aligned, so a reader
                    -- can tell which defensive the strip belongs to
                    -- without a legend.
                    -- Icon at the strip's left edge so each strip names
                    -- its own defensive; stacked strips stay distinct.
                    bi:SetSize(10, 10)
                    bi:ClearAllPoints()
                    bi:SetPoint("RIGHT", band, "LEFT", -2, 0)
                    bi:Show()
                end
            end
            c.__mitCount = #mits
            local barW = math.max(10, math.min(46, slot * 0.72))
            if timed then
                barW = math.max(6, math.min(barW, minGapPx - 2))
            end
            local usableH = CH - BASE - 22
            -- x of the last time label drawn, so the next one can tell
            -- whether it would land on top of it
            -- Decide which ticks get a label BEFORE drawing any of
            -- them, walking right to left so the kill wins ties.
            --
            -- The old rule drew left to right and exempted the kill from
            -- collision entirely, so a hit landing near the end printed
            -- its tick straight through "death". Priority cannot be
            -- resolved in a single forward pass: by the time the kill is
            -- reached its neighbour is already on screen. Working
            -- backwards from the most important label lets the less
            -- important one be dropped instead.
            local MIN_PX = 34
            local showLabel = {}
            do
                local lastX
                for i = #events, first, -1 do
                    local cx = xAt(i)
                    local isKill = (i == #events)
                    if isKill or not lastX or (lastX - cx) >= MIN_PX then
                        showLabel[i] = true
                        lastX = cx
                    end
                end
            end
            -- Same collision pass for the VALUE labels above the bars.
            -- Only the time axis had one, so two hits landing within a
            -- few pixels of each other printed their amounts on top of
            -- one another - two 37K ticks rendered as "3737K", which
            -- reads as a single 3.7M hit. Right to left so the killing
            -- blow's amount always survives.
            local VAL_MIN_PX = 26
            local showValue = {}
            do
                local lastX
                for i = #events, first, -1 do
                    local cx = xAt(i)
                    local isKill = (i == #events)
                    if isKill or not lastX or (lastX - cx) >= VAL_MIN_PX then
                        showValue[i] = true
                        lastX = cx
                    end
                end
            end
            local lastLabelX = nil

            for i = first, #events do
                local e = events[i]
                local idx = i - first + 1
                local isKill = (i == #events)
                local amt = tonumber(e.amt) or 0
                -- A 1.6M killing blow next to 39k ticks makes every other
                -- bar a sliver on a linear scale. Square root keeps the
                -- big hit dominant while leaving the rest readable.
                local h = math.max(6, math.sqrt(amt / maxAmt) * usableH)
                local cx = xAt(i)

                local bar = c.bars[idx]
                if not bar then
                    bar = T.Fill(c, T.danger, 1, "ARTWORK", 1)
                    c.bars[idx] = bar
                end
                local col = isKill and T.danger
                    or (e.mine and T.warning) or T.violet
                bar:SetColorTexture(col[1], col[2], col[3], isKill and 1 or 0.7)
                bar:ClearAllPoints()
                bar:SetPoint("BOTTOM", c, "BOTTOMLEFT", cx, BASE + 1)
                bar:SetSize(barW, h)
                bar:Show()

                -- Overkill cap: the portion of the killing blow that
                -- exceeded your remaining health, drawn lighter. "Died to
                -- 1.6M with 1.1M wasted" says instantly that no defensive
                -- was going to save you.
                c.overCaps = c.overCaps or {}
                local ov = c.overCaps[idx]
                local overAmt = isKill and tonumber(newest and newest.overkill) or nil
                if overAmt and overAmt > 0 and amt > 0 then
                    if not ov then
                        ov = T.Fill(c, T.danger, 0.45, "ARTWORK", 2)
                        c.overCaps[idx] = ov
                    end
                    local frac = math.min(0.95, overAmt / amt)
                    ov:SetColorTexture(T.danger[1], T.danger[2], T.danger[3], 0.42)
                    ov:ClearAllPoints()
                    ov:SetPoint("BOTTOM", bar, "BOTTOM", 0, h * (1 - frac))
                    ov:SetSize(barW, h * frac)
                    ov:Show()
                elseif ov then
                    ov:Hide()
                end

                -- School ribbon on the bar's top edge: "all shadow" vs
                -- "physical then shadow" is exactly what decides which
                -- defensive would have mattered.
                c.ribbons = c.ribbons or {}
                local rb = c.ribbons[idx]
                local sch0 = tonumber(e.school) or 0
                if sch0 > 0 then
                    if not rb then
                        rb = T.Fill(c, T.text, 1, "OVERLAY")
                        c.ribbons[idx] = rb
                    end
                    local rc = (sch0 >= 32 and sch0 < 64 and T.violet)
                        or (sch0 >= 16 and sch0 < 32 and T.voidblue)
                        or (sch0 >= 8 and sch0 < 16 and T.success)
                        or (sch0 >= 4 and sch0 < 8 and T.danger)
                        or (sch0 >= 2 and sch0 < 4 and T.warning)
                        or (sch0 >= 64 and T.info) or T.text2
                    rb:SetColorTexture(rc[1], rc[2], rc[3], 0.95)
                    rb:ClearAllPoints()
                    rb:SetPoint("BOTTOM", bar, "TOP", 0, 0)
                    rb:SetSize(barW, 2)
                    rb:Show()
                elseif rb then
                    rb:Hide()
                end

                local ic = c.icons[idx]
                if not ic then
                    ic = c:CreateTexture(nil, "ARTWORK", nil, 2)
                    ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                    c.icons[idx] = ic
                end
                local tex = e.icon
                -- 134400 is the red "?" - old records stored the fallback
                -- literally, which defeated the school tile below
                if tex == 134400 then tex = nil end
                tex = tex or (NS.SpellTexture and NS.SpellTexture(e.sid))
                if tex == 134400 then tex = nil end
                c.iconTxt = c.iconTxt or {}
                local gl = c.iconTxt[idx]
                if tex then
                    ic:SetTexture(tex)
                    ic:SetVertexColor(1, 1, 1, isKill and 1 or 0.85)
                    if gl then gl:Hide() end
                else
                    -- no icon resolves for this event; a red "?" reads as
                    -- an error. Paint the damage SCHOOL instead - it is
                    -- real information (shadow vs fire tells you which
                    -- defensive would have mattered).
                    local sch = tonumber(e.school) or 0
                    local scol = (sch >= 32 and sch < 64 and T.violet)   -- shadow
                        or (sch >= 16 and sch < 32 and T.voidblue)       -- frost
                        or (sch >= 8 and sch < 16 and T.success)         -- nature
                        or (sch >= 4 and sch < 8 and T.danger)           -- fire
                        or (sch >= 2 and sch < 4 and T.warning)          -- holy
                        or (sch >= 64 and T.info)                        -- arcane
                        or T.text2                                       -- physical
                    ic:SetColorTexture(scol[1] * 0.35, scol[2] * 0.35,
                        scol[3] * 0.4, isKill and 1 or 0.85)
                    -- the ability's initial on the tile: enough to tell
                    -- two unknown-icon hits apart without a tooltip
                    if not gl then
                        gl = T.Label(c, T.type.tiny, T.text)
                        gl:SetJustifyH("CENTER")
                        c.iconTxt[idx] = gl
                    end
                    gl:ClearAllPoints()
                    gl:SetPoint("CENTER", ic, "CENTER", 0, 0)
                    gl:SetWidth(ICON)
                    -- name may resolve NOW even though it didn't at record
                    -- time (spell cache warms up); try before giving up
                    local nm2 = e.name
                        or (e.sid and Call(C_Spell and C_Spell.GetSpellName, e.sid))
                    if nm2 then
                        gl:SetText(T.hex(scol, tostring(nm2):sub(1, 1):upper()))
                    else
                        -- a record with no name, no id, no school - from a
                        -- build before those were captured. A "?" reads as
                        -- a bug; a quiet dot reads as "unidentified hit".
                        gl:SetText(T.hex(T.muted, "·"))
                    end
                    gl:Show()
                end
                -- Icons are placed at the bar's TIME position, so a
                -- burst of hits in the same second stacks them on top of
                -- one another - three overlapping squares that read as a
                -- rendering fault rather than as "these landed together".
                -- Labels already suppress on collision; icons had no
                -- equivalent, which is what made a clustered death look
                -- broken while a spread-out one looked fine.
                --
                -- Shrink rather than hide: the icon IS the information
                -- here (which ability, which school), so a smaller tile
                -- that still reads beats a missing one. Floor at 10px,
                -- below which the artwork is unreadable anyway and the
                -- tooltip carries it.
                local iconSize = ICON
                if timed and minGapPx < ICON + 2 then
                    iconSize = math.max(10, math.min(ICON, minGapPx - 2))
                end
                ic:SetSize(iconSize, iconSize)
                ic:ClearAllPoints()
                ic:SetPoint("CENTER", c, "BOTTOMLEFT", cx, BASE - ICON / 2 - 4)
                ic:SetDesaturated(false)
                ic:Show()
                if gl then gl:SetWidth(iconSize) end

                local lb = c.labels[idx]
                if not lb then
                    lb = T.Label(c, T.type.tiny, T.muted)
                    lb:SetJustifyH("CENTER")
                    c.labels[idx] = lb
                end
                lb:SetWidth(slot + 8)
                lb:ClearAllPoints()
                lb:SetPoint("BOTTOM", bar, "TOP", 0, 2)
                -- label the killing blow and anything substantial; every
                -- bar labelled at 14 columns is unreadable
                if showValue[i]
                    and (isKill or shown <= 8 or amt >= maxAmt * 0.18) then
                    lb:SetText(T.hex(isKill and T.danger or T.text2,
                        (NS.MM and NS.MM.FormatNum and NS.MM.FormatNum(amt))
                        or tostring(math.floor(amt))))
                    lb:Show()
                else
                    lb:Hide()
                end

                -- how long before death each hit landed
                c.times = c.times or {}
                local tl = c.times[idx]
                if not tl then
                    tl = T.Label(c, T.type.tiny, T.muted)
                    tl:SetJustifyH("CENTER")
                    c.times[idx] = tl
                end
                tl:SetWidth(slot)
                tl:ClearAllPoints()
                tl:SetPoint("TOP", c, "BOTTOMLEFT", cx, -2)
                local lastTs = tonumber(events[#events].ts)
                local ts = tonumber(e.ts)
                -- Suppress a tick that would land on top of "death".
                -- The killing blow and the hit half a second before it
                -- printed "-0.2s" and "death" over each other, which is
                -- both unreadable and slightly absurd on the one chart
                -- built to be read carefully.
                -- Collision avoidance in PIXELS, not seconds. The old
                -- rule only suppressed ticks within 1.2s of the kill,
                -- so a burst of hits early in the window still printed
                -- "-48.6s -46.9s45.6s" on top of each other. What makes
                -- two labels unreadable is how close they are on screen,
                -- which depends on the window length - so measure that.
                if lastTs and ts and showLabel[i]
                    and (isKill or shown <= 8 or idx % 2 == 1) then
                    local d = lastTs - ts
                    tl:SetText(isKill and T.hex(T.danger, "death")
                        or T.hex(T.muted, string.format("-%.1fs", d)))
                else
                    tl:SetText("")
                end
                tl:Show()

                local hot = c.hots[idx]
                if not hot then
                    hot = CreateFrame("Button", nil, c)
                    hot:SetScript("OnLeave", function() GameTooltip:Hide() end)
                    c.hots[idx] = hot
                end
                hot:ClearAllPoints()
                hot:SetPoint("BOTTOM", c, "BOTTOMLEFT", cx, 2)
                hot:SetSize(math.max(barW, ICON) + 4, CH - 4)
                hot.e = e
                hot:SetScript("OnEnter", function(s)
                    GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                    local ok = s.e.sid
                        and pcall(GameTooltip.SetSpellByID, GameTooltip, s.e.sid)
                    if not ok then
                        GameTooltip:ClearLines()
                        GameTooltip:AddLine(tostring(s.e.name or "?"), 1, 0.82, 0)
                    end
                    if s.e.src then
                        GameTooltip:AddLine("Source: " .. tostring(s.e.src), 0.7, 0.7, 0.7)
                    end
                    GameTooltip:AddLine("Hit you for "
                        .. ((NS.MM and NS.MM.FormatNum and NS.MM.FormatNum(s.e.amt))
                            or tostring(s.e.amt)), 1, 0.4, 0.4)
                    GameTooltip:Show()
                end)
                hot:Show()
            end

            -- (the HP line is gone: its Y axis was a linear scale on a
            -- square-root damage axis, normalised to the largest HP value
            -- in its own window - two incompatible scales on one axis,
            -- and a line that could only ever start high and end at zero.
            -- The space belongs to defensive coverage instead.)

            y = y - CH - 16
            local cap; cap, y = TakeRow(y)
            if (c.__mitCount or 0) > 0 then
                local names = {}
                for i, m in ipairs(mits) do
                    if i > 3 then break end
                    names[#names + 1] = m.name
                end
                local rm; rm, y = TakeRow(y)
                rm.left:SetText(T.hex(T.success,
                    "Mitigation active: " .. table.concat(names, ", ")))
            end
            local legend = string.format("%s  ·  %s  ·  %s",
                T.hex(T.muted, "Damage before you died"),
                T.hex(T.danger, "killing blow"),
                T.hex(T.warning, "self-inflicted"))
            if (c.__mitCount or 0) > 0 then
                legend = legend .. "  ·  " .. T.hex(T.success,
                    "green strip = defensive active (±1s)")
            end
            -- The y axis is square-root compressed so a 1.3M killing blow
            -- does not flatten every tick before it into nothing. That is
            -- the right call for readability and a lie by omission if the
            -- reader assumes it is linear.
            legend = legend .. T.hex(T.muted,
                "  ·  height is scaled, not linear")
            cap.left:SetWidth(CONTENT_W - 10)
            cap.left:SetText(legend)
            local rt; rt, y = TakeRow(y)
            rt.left:SetText(T.hex(T.muted, string.format(
                "%s taken across %.1f seconds.",
                (NS.MM and NS.MM.FormatNum and NS.MM.FormatNum(totalDmg))
                    or tostring(math.floor(totalDmg)),
                math.max(0, (tonumber(events[#events].ts) or 0)
                    - (tonumber(events[first].ts) or 0)))))
        end

        -- what you had off cooldown at that moment
        if newest.tools and #newest.tools > 0 then
            y = y - 4
            y = TakeHeader("YOUR DEFENSIVES AT DEATH", y)
            -- Personal tools first, group tools after: the question this
            -- list answers is "what could I have pressed for MYSELF",
            -- and group cooldowns answering it first is how "you died
            -- with Barrier up" reads as a personal miss. Resolved at
            -- draw time from the spell id, not the stored flag, so
            -- records written before the flag existed sort correctly.
            -- Sorted copy - never reorder saved data in a render pass.
            local ordered = {}
            for _, t in ipairs(newest.tools) do ordered[#ordered + 1] = t end
            local function isGrp(t)
                if t.external ~= nil then return t.external and true or false end
                if t.sid and NS.IsExternalDefensive
                    and NS.IsExternalDefensive(t.sid) then return true end
                -- records from older versions may lack the id entirely
                return (NS.IsExternalDefensiveByName
                    and NS.IsExternalDefensiveByName(t.name)) and true or false
            end
            do  -- stable partition: personal keep order, then group keep order
                local personal, grp = {}, {}
                for _, t in ipairs(ordered) do
                    if isGrp(t) then grp[#grp + 1] = t
                    else personal[#personal + 1] = t end
                end
                ordered = personal
                for _, t in ipairs(grp) do ordered[#ordered + 1] = t end
            end
            for i, t in ipairs(ordered) do
                if i > 6 then break end                local rt; rt, y = TakeRow(y)
                Stripe(rt, i)
                -- Resolve the icon at draw time if the record predates
                -- icon capture (or came from demo): a question mark next
                -- to "Unending Resolve" is a rendering failure the reader
                -- has to interpret.
                local ticon = t.icon
                if not ticon or ticon == 134400 then
                    if t.sid and NS.SpellTexture then
                        ticon = NS.SpellTexture(t.sid)
                    elseif t.iid and C_Item and C_Item.GetItemIconByID then
                        ticon = Call(C_Item.GetItemIconByID, t.iid)
                    end
                end
                -- Arrangement happens below, once the state colour is
                -- known. Only the resolved texture is carried down.
                -- These rows never had a tooltip, with real data either.
                -- "Unending Resolve was ready" is much more useful when
                -- you can check what it actually does without leaving.
                rt.__sid, rt.__iid = t.sid, t.iid
                rt:SetScript("OnEnter", function(sb)
                    sb.hl:Show()
                    if not (sb.__sid or sb.__iid) then return end
                    GameTooltip:SetOwner(sb, "ANCHOR_RIGHT")
                    local ok
                    if sb.__sid then
                        ok = pcall(GameTooltip.SetSpellByID, GameTooltip, sb.__sid)
                    else
                        ok = pcall(GameTooltip.SetItemByID, GameTooltip, sb.__iid)
                    end
                    if ok then GameTooltip:Show() else GameTooltip:Hide() end
                end)
                rt:SetScript("OnLeave", function(sb)
                    sb.hl:Hide()
                    GameTooltip:Hide()
                end)
                local col = (t.missing or t.unknown) and T.muted
                    or (t.active and T.success)
                    or (t.ready and T.danger or T.success)
                T.EvidenceRow(rt, {
                    icon = ticon or 134400,
                    accent = col,
                    title = t.name or "?",
                })
                local state
                if t.missing then state = T.hex(T.muted, "NOT IN BAGS")
                elseif t.active then
                    -- the single most useful line this card can print
                    state = T.hex(T.StateColour("active"), "ACTIVE AT DEATH")
                elseif t.unknown then
                    state = T.hex(T.muted, "STATE UNKNOWN")
                elseif t.ready then
                    -- Was READY - unused, in danger red. That is a
                    -- verdict, and it is one the data cannot support:
                    -- we know the cooldown was available, not that it
                    -- would have mattered against this damage, nor
                    -- that the player was free to press it, nor that
                    -- they were not holding it for something worse.
                    -- State the fact, let the reader judge.
                    --
                    -- Amber was the second draft of the same mistake.
                    -- It is quieter than red and it still puts a
                    -- caution on the reader. This is now the brightest
                    -- state and no colour at all - see T.StateColour.
                    state = T.hex(T.StateColour("ready"), "READY AT DEATH")
                else state = T.hex(T.StateColour("cooldown"), string.format(
                    "ON COOLDOWN · %d:%02d REMAINED",
                    math.floor((t.remain or 0) / 60), (t.remain or 0) % 60)) end
                -- derived from our own cast log, not the cooldown API:
                -- say so, so the claim is auditable
                if t.derived then
                    -- how we know, not just what we know
                    state = state .. T.hex(T.muted, "  · FROM CAST HISTORY")
                elseif t.fromAura then
                    state = state .. T.hex(T.muted, "  · AURA")
                end
                -- A group cooldown sitting ready is a different claim
                -- from a personal one: it is usually budgeted for the
                -- group, and pressing it on yourself is a judgement
                -- call. Name it, so READY AT DEATH cannot be read as
                -- "you personally failed to press this".
                if isGrp(t) then
                    state = state .. T.hex(T.muted, "  · GROUP TOOL")
                end
                rt.right:SetText(state)
            end
            -- The list above stops at 6; this counted all of them, so a
            -- character tracking seven defensives saw six rows under a
            -- line that said seven were ready. A reader who counts is
            -- being told the addon cannot.
            -- Counted over `ordered` - the list the rows actually drew
            -- from - and split by kind, because "4 defensives were
            -- ready" that includes Barrier and Vampiric Embrace states
            -- a personal miss the data does not support.
            local ready, readyShown, readyGrp = 0, 0, 0
            for i, t in ipairs(ordered) do
                if t.ready and not t.missing then
                    if isGrp(t) then
                        readyGrp = readyGrp + 1
                    else
                        ready = ready + 1
                        if i <= 6 then readyShown = readyShown + 1 end
                    end
                end
            end
            if #newest.tools > 6 then
                local rm; rm, y = TakeRow(y)
                rm.left:SetText(T.hex(T.muted, string.format(
                    "+%d more tracked %s not shown.",
                    #newest.tools - 6,
                    (#newest.tools - 6) == 1 and "defensive" or "defensives")))
            end
            -- a death recorded before a defensive was registered can only
            -- ever list what was tracked at the time
            local cdbNow = MythicMirrorCharDB or {}
            local tracked = #(cdbNow.defensives or {}) + #(cdbNow.defItems or {})
            -- Not under demo: the synthetic death lists two tools while
            -- the character genuinely tracks more, and "this death was
            -- recorded when only 2 were set up" is a confusing thing to
            -- say about a death that never happened.
            if tracked > #newest.tools and not NS.demo then
                local rw; rw, y = TakeRow(y)
                rw.left:SetText(T.hex(T.muted, string.format(
                    "You now track %d - this death was recorded when only %d were set up.",
                    tracked, #newest.tools)))
            end
            if ready > 0 or readyGrp > 0 then
                local rn; rn, y = TakeRow(y)
                rn.left:SetWidth(CONTENT_W - 20)
                -- Label it as a prompt, not a finding. In warning
                -- yellow with no framing it read as a verdict; the
                -- addon knows the cooldown was up and nothing more.
                -- "Worth reviewing" hands the judgement back, which is
                -- where it belongs - the player knows whether they
                -- could react, and whether they were holding it.
                local parts = {}
                if ready > 0 then
                    parts[#parts + 1] = string.format(
                        "%d personal %s ready when you died%s."
                        .. " Whether it fit this damage is your call.",
                        ready, ready == 1 and "defensive was" or "defensives were",
                        (ready > readyShown)
                            and string.format(" (%d listed above)", readyShown)
                            or "")
                end
                if readyGrp > 0 then
                    parts[#parts + 1] = string.format(
                        "%d group %s also up - a call for the group,"
                        .. " not just you.",
                        readyGrp,
                        readyGrp == 1 and "cooldown was" or "cooldowns were")
                end
                rn.left:SetText(T.hex(T.muted, "Worth reviewing:  ")
                    .. T.hex(T.text2, table.concat(parts, "  ")))
            end
        elseif (newest.toolsRegistered or 0) == 0 then
            local rn; rn, y = TakeRow(y)
            rn.left:SetText(T.hex(T.muted,
                "No defensives tracked, so nothing could be checked."))
        end
    end

    -- Per-pull history: the tab was thin because one summary cannot fill
    -- a screen, but the pull-by-pull record can and is worth reading.
    local enc = nil
    if NS.MM and NS.MM.Hist then
        local sel = NS.SelectedEncounter and NS.SelectedEncounter()
        for key, v in pairs(NS.MM.Hist().encounters or {}) do
            local n = tostring(v.name or key):lower()
            local want = tostring(sel and sel.name or ""):lower()
            if n == want or n:find(want, 1, true) then enc = v break end
        end
    end
    if enc and enc.pulls and #enc.pulls > 0 then
        y = y - T.gap
        -- "wipe ... clean" looks self-contradictory until you know the two
    -- columns answer different questions. Say so once, in the header.
    y = TakeHeader("PULL BY PULL  ·  RESULT, THEN YOUR OWN DEATHS", y)
        local n = #enc.pulls
        for i = n, math.max(1, n - 9), -1 do
            local p = enc.pulls[i]
            local r; r, y = TakeRow(y)
            Stripe(r, n - i + 1)
            local nd = #(p.deaths or {})
            local result = p.success and T.hex(T.success, "KILL")
                or T.hex(T.muted, "wipe")
            r.left:SetText(string.format("%s  Pull %d  %s",
                result, i, T.hex(T.muted, p.duration
                    and string.format("%d:%02d", math.floor(p.duration / 60),
                        p.duration % 60) or "")))
            if nd == 0 then
                r.right:SetText(T.hex(T.success, "clean"))
            else
                local cause = p.deaths[#p.deaths]
                r.right:SetText(string.format("%s  %s",
                    T.hex(T.danger, nd .. (nd == 1 and " death" or " deaths")),
                    T.hex(T.muted, tostring((cause and cause.spellName) or ""))))
            end
        end
        if n > 10 then
            local r; r, y = TakeRow(y)
            r.left:SetText(T.hex(T.muted, string.format("... and %d earlier", n - 10)))
        end
    end

    -- are you improving
    -- Only when there is a PRIOR window to compare against. Without one
    -- the row printed "0.91 deaths each" under a header already saying
    -- 10 deaths over 11 pulls - the same fact, restated to two decimal
    -- places, which is false precision dressed as a trend.
    if s.delta and s.delta.prior ~= nil then
        y = y - T.gap
        y = TakeHeader("TREND", y)
        local d = s.delta
        local r; r, y = TakeRow(y)
        local trend
        if d.prior > 0 then
            local pct = (d.recent - d.prior) / d.prior
            trend = (pct <= -0.1 and T.hex(T.success, string.format("down from %.2f", d.prior)))
                or (pct >= 0.1 and T.hex(T.danger, string.format("up from %.2f", d.prior)))
                or T.hex(T.muted, string.format("flat vs %.2f", d.prior))
        elseif d.recent > 0 then
            -- was clean, now dying: the one case the prior>0 guard
            -- silently swallowed, and the most worth saying
            trend = T.hex(T.danger, "up from none")
        else
            trend = T.hex(T.success, "still none")
        end
        r.left:SetText(string.format("Last %d %s", d.window, d.unitPlural or "pulls"))
        r.right:SetText(string.format("%s deaths each%s",
            T.hex(T.text, string.format("%.2f", d.recent)),
            trend and ("  " .. trend) or ""))
    end
    if s.retired then
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.success, string.format(
            "%s hasn't killed you in %d %s.", s.retired.name, s.retired.pulls,
            s.retired.unit or "pulls")))
    end

    return y
end

function NS.RefreshInner()
    Reset()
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
    if content.dmgChart then content.dmgChart:Hide() end
    -- The header must describe the reference the tabs BELOW it actually
    -- used. It read MyProfile - the unsegmented spec profile - and
    -- announced "24 sampled parses" while every comparison underneath
    -- ran on a hero bucket of 10. Three different numbers for one
    -- concept on one screen, with the largest at the top.
    local myProf, key, heroInfo = NS.HeroProfile()
    local meta = NS.ReferenceMeta or {}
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
    specLabel:SetText(hName or specText)
    -- The spec moves into the context line beneath, where it sits with
    -- the rest of the provenance rather than competing with the tree.
    NS._headerSpecText = specText
    local age = NS.DataAgeDays and NS.DataAgeDays()
    local ageTxt = ""
    if age and age >= 21 then
        ageTxt = T.hex(T.danger, string.format("  ·  %d days old - update Hindsight", age))
    elseif age and age >= 10 then
        ageTxt = T.hex(T.warning, string.format("  ·  %d days old", age))
    end
    -- THE CLASS, IN ITS OWN COLOUR.
    --
    -- The identity block is a hero tree, a spec and a class, and until
    -- now all three arrived as one muted string - so the line that
    -- says WHO this screen is about looked exactly like the line that
    -- says where the data came from. The spec now carries the game's
    -- class colour, which is the one colour a WoW player reads without
    -- being taught, and the provenance stays muted behind it.
    --
    -- Dropped entirely when there is no hero tree, because then the
    -- headline above IS the spec and printing it twice, six pixels
    -- apart, in two colours, reads as a rendering fault.
    local identity = ""
    if hName then
        identity = T.hex(T.ClassColour(cls), specText) .. T.hex(T.muted, "  ·  ")
    end
    subtitle:SetText(identity .. T.hex(T.muted, string.format(
        -- P1-3: the header claimed 10 for numbers built from 3 cast
        -- logs. For an addon whose pitch is honest confidence, that was
        -- the one place it overstated - so each section states its own n.
        --
        -- "N sampled parses" was still doing it in miniature: N counted
        -- BUILDS, while the scorecards below run on cast logs, a smaller
        -- population - "24 parses" over cards saying "3 cast logs" is
        -- an 8x gap in one screen with the largest number on top. Two
        -- populations, two names, stated once where every tab inherits
        -- them.
        -- The spec leads this line now that the hero tree leads the one
        -- above it. Together they read "VOIDWEAVER / Shadow Priest ·
        -- 15 sampled heroic builds", which is the population, the
        -- class, and the evidence, in that order of specificity.
        "%s sampled%s builds%s%s  ·  Data %s",
        tostring((myProf or {}).samples or "?"),
        -- On a fresh tier the generator falls back to heroic per spec
        -- when mythic is too thin. Say which, every time: heroic advice
        -- presented as mythic is the kind of quiet lie this addon exists
        -- not to tell.
        -- Data generated before the difficulty ladder existed has no
        -- difficulty field at all, and concatenating nil left a double
        -- space in the header ("10 top  builds"). Only add the word when
        -- there is one.
        ((myProf or {}).difficulty and (" " .. myProf.difficulty)) or "",
        (function()
            local cs = tonumber((myProf or {}).castSamples
                or (myProf or {}).openerSamples)
            return cs and string.format("  ·  %s with cast data",
                NS.Plural and NS.Plural(cs, "log") or (cs .. " logs")) or ""
        end)(),
        -- The hero tree used to be named here. It is the headline now,
        -- so repeating it spends a segment on a word already three
        -- times the size directly above. What still belongs here is the
        -- case where the player HAS a tree and the data cannot
        -- distinguish it - the reference is spec-wide, and a reader who
        -- is not told that will read it as their tree's.
        (heroInfo and heroInfo.mode == "unsegmented")
            and "  ·  spec-wide reference" or "",
        tostring(meta.generated or "?"))) .. ageTxt)

    local y = -4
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
        warnTxt = "This encounter's reference is not split by hero tree,"
            .. " so the comparison below is against Discipline as a whole."
        if heroInfo.name then
            warnTxt = string.format(
                "This encounter's reference is not split by hero tree, so"
                .. " the comparison below is against your spec as a whole"
                .. " rather than %s specifically. Figures are shown but"
                .. " not scored.", tostring(heroInfo.name))
        end
        warnCol = T.warning
    elseif heroInfo and heroInfo.mode == "thin" then
        warnTxt = string.format(
            "Only %d %s parses behind this - thin, but it is your tree.",
            heroInfo.samples or 0, heroInfo.name or "matching")
        warnCol = T.warning
    end
    if warnTxt then
        local b = content.heroBanner
        if not b then
            b = CreateFrame("Frame", nil, content)
            b.bg = T.Fill(b, T.warning, 0.10, "BACKGROUND")
            b.bg:SetAllPoints(b)
            b.rule = T.Fill(b, T.warning, 0.9, "ARTWORK")
            b.rule:SetPoint("TOPLEFT")
            b.rule:SetPoint("BOTTOMLEFT")
            b.rule:SetWidth(2)
            b.txt = T.Label(b, T.type.small, T.text2)
            b.txt:SetPoint("LEFT", b, "LEFT", 10, 0)
            b.txt:SetPoint("RIGHT", b, "RIGHT", -8, 0)
            b.txt:SetJustifyH("LEFT")
            content.heroBanner = b
        end
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 0, y)
        b:SetWidth(CONTENT_W)
        b.bg:SetColorTexture(warnCol[1], warnCol[2], warnCol[3], 0.10)
        b.rule:SetColorTexture(warnCol[1], warnCol[2], warnCol[3], 0.9)
        b.txt:SetText(T.hex(warnCol, warnTxt))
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


    if NS.activeTab == "OVERVIEW" then y = DrawOverview(y)
    elseif NS.activeTab == "BUILD" then y = DrawBuild(y)
    elseif NS.activeTab == "SURVIVAL" then y = DrawDeaths(y)
    else y = DrawRotation(y) end
    local h = math.max(1, -y + 20)
    content:SetHeight(h)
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
    local CHROME = 94 + T.margin          -- header + tabs, then bottom margin
    local wanted = math.min(H, math.max(MIN_H, h + CHROME))
    f.tabH = f.tabH or {}
    local tabKey = NS.activeTab or "OVERVIEW"
    f.tabH[tabKey] = math.max(f.tabH[tabKey] or MIN_H, wanted)
    local target = f.tabH[tabKey]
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
            t:SetPoint("BOTTOMLEFT", T.margin, T.margin + (6 - i) * 3)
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

-- A short fade and rise on open. Cheap, native, and the single clearest
-- signal that a window was designed rather than assembled.
local intro = f:CreateAnimationGroup()
local fade = intro:CreateAnimation("Alpha")
fade:SetFromAlpha(0) fade:SetToAlpha(1)
fade:SetDuration(0.16) fade:SetSmoothing("OUT")
local rise = intro:CreateAnimation("Translation")
rise:SetOffset(0, -10) rise:SetDuration(0.16) rise:SetSmoothing("OUT")

-- exposed so the minimap button can jump straight to a tab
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
