-- Hindsight Theme.lua
-- One place for the palette, spacing and widget construction, so the
-- rest of the addon never hand-picks a colour or a magic number.
-- Design target: obsidian and violet, information dense, restrained
-- accent use - a competitive tool rather than a fantasy UI.

local ADDON_NAME, NS = ...

-- The one protected-call helper for the whole root namespace.
-- LIMIT: returns at most FOUR values, by design. Use NS.CallN when you
-- need more (the combat log returns eighteen). The limit exists because
-- the scrubbing below has to inspect each value individually; making it
-- variadic would either skip the scrub or allocate per call. Theme
-- loads before every other hand-written file, so anything after this
-- line can rely on NS.Call existing. Scrubs 12.0 secret values the
-- same way MM.SafeCall does, so the two halves behave identically.
function NS.Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local function pass(ok, a, b, c, d)
        if not ok then return nil end
        if issecretvalue then
            if a ~= nil and issecretvalue(a) then return nil end
            if b ~= nil and issecretvalue(b) then b = nil end
            if c ~= nil and issecretvalue(c) then c = nil end
            if d ~= nil and issecretvalue(d) then d = nil end
        end
        return a, b, c, d
    end
    return pass(pcall(fn, ...))
end

-- "1 times" and "1 samples" read as machine output; a raider-facing
-- tool should not talk like that. Same shape as MM's helper.
-- Third argument is a full REPLACEMENT word, not a suffix, matching
-- NS.MM.Plural exactly. The two used to disagree: this one appended
-- ("abilityies") while MM's substituted ("ies"), so the same call gave
-- different output depending on which half of the addon made it.
function NS.Plural(n, word, plural)
    n = tonumber(n) or 0
    return n .. " " .. (n == 1 and word or (plural or word .. "s"))
end

-- select("#", ...) is the only reliable way to count a result list that
-- may contain nils, and it only works inside a vararg function. One hop
-- through here gives both the true count and the values.
local function Pack(...) return select("#", ...), { ... } end

-- Same protection, unlimited arity, for the handful of APIs that return
-- more than four values. Allocates a table per call, so it is NOT the
-- default: use NS.Call unless you actually need the tail. Having this as
-- a named boundary is the point - the previous version relied on a
-- comment warning future readers that Call truncates, and a comment is
-- not something you can accidentally obey.
function NS.CallN(fn, ...)
    if type(fn) ~= "function" then return nil end
    -- Count with select("#"), never with #. The length operator is
    -- undefined on a table containing nil holes, and the scrub below
    -- CREATES holes - so `#res` was read once before scrubbing and once
    -- after, and could shrink in between. On the CLEU path that meant one
    -- secret source name could silently truncate the return list and drop
    -- spellID/amount/overhealing entirely.
    --
    -- table.pack does not exist in 5.1, and calling pcall twice to count
    -- the results would run fn twice. Capture count and values in one
    -- vararg hop instead.
    local n, res = Pack(pcall(fn, ...))
    if not res[1] then return nil end
    if issecretvalue then
        for i = 2, n do
            if res[i] ~= nil and issecretvalue(res[i]) then res[i] = nil end
        end
    end
    return unpack(res, 2, n)
end


-- ---- confidence -----------------------------------------------------
-- Confidence was a coloured word next to a finding. Making it a real
-- system means every number can state how much of it to believe, which
-- is the one thing this addon does that others do not.
--
-- `agree` is how many of `total` sampled parses agree; `samples` is how
-- many comparable logs existed at all. Sample size dominates: 10/10
-- agreement across 3 logs is not high confidence, it is three people.
function NS.Confidence(agree, total, samples)
    samples = tonumber(samples) or tonumber(total) or 0
    total = tonumber(total) or 0
    agree = tonumber(agree) or 0
    -- Sample size dominates agreement, always. Unanimity across three
    -- logs is three people agreeing, and reporting that as "mixed"
    -- (because the share was high but the count was low) described the
    -- wrong limitation entirely.
    if samples < 5 then
        return "low", "Low sample", string.format(
            "Only %d comparable %s.", samples, samples == 1 and "log" or "logs")
    end
    local share = (total > 0) and (agree / total) or 0
    if share >= 0.9 then
        return "high", "High confidence", string.format(
            "%d of %d reference players agree.", agree, total)
    end
    if share >= 0.7 then
        return "moderate", "Moderate confidence", string.format(
            "%d of %d reference players agree.", agree, total)
    end
    if share >= 0.4 then
        return "mixed", "Mixed evidence", string.format(
            "%d of %d reference players did this; the rest did not.", agree, total)
    end
    -- This branch used to return "Low sample" - but it is reached only
    -- when the sample is large enough (>= 5) and the parses DISAGREE.
    -- "Low sample · only 2 of 10 sampled parses" told the reader the
    -- wrong thing entirely: the limitation is not how much data we
    -- have, it is that strong players do not do this. Those are
    -- opposite conclusions. A player reading "low sample" waits for
    -- better data; a player reading "low agreement" learns that the
    -- field is genuinely split.
    return "sparse", "Low agreement", string.format(
        "Only %d of %d reference players do this.", agree, total)
end

local T = {}
NS.T = T

-- ---- palette -------------------------------------------------------
-- THREE SURFACES THAT ACTUALLY STEP.
--
-- Measured in perceptual lightness, the old ladder ran L* 2.8 / 6.7 /
-- 10.3 - steps of 4.0 and 3.5. Present, but slight enough that panels
-- read as outlined regions rather than as raised surfaces, which is
-- why every screen looked like one flat sheet with hairlines on it.
--
-- (Contrast RATIO is the wrong tool here and said 1.08:1 for both
-- steps, which would have meant invisible. At these luminances the
-- +0.05 in that formula swamps the difference; L* is what tracks
-- perception in the dark.)
--
-- Now 3.2 / 7.8 / 14.0: steps of 4.6 and 6.2, so a card sits on a
-- panel sits on the base without a border having to do the work.
--
-- The neutral is also pulled off blue-black - #222329 against the old
-- #181C25 - because a near-black with a blue cast is what every other
-- addon on the shelf looks like.
-- 1.10.3 (ruling 009): the chair's option-A palette. Three surfaces,
-- three greys, and four hues with one meaning each (see below).
T.bg        = { 0.071, 0.078, 0.114 }   -- #12141D: every surface is a step lighter than the mock-up (owner,
                                        -- after 10c): a raised game contrast crushed the old
                                        -- step darker so base-to-panel keeps its
                                        -- L* 4 step (harness_surfaces)
T.panel     = { 0.106, 0.118, 0.173 }   -- #1B1E2C
T.card      = { 0.149, 0.165, 0.231 }   -- #262A3B, raised
T.border    = { 0.227, 0.243, 0.329 }   -- #3A3E54, the 1 px hairline
T.text      = { 0.925, 0.929, 0.953 }   -- #ECEDF3, bright: you, figures
T.text2     = { 0.702, 0.718, 0.788 }   -- #B3B7C9, secondary
T.muted     = { 0.557, 0.576, 0.671 }   -- #8E93AB, quiet

-- ONE MEANING PER HUE (ruling 009, section 8). No green anywhere.
--   gold    outside top players' range: a "you" marker or figure on a
--           compared row, the same gold above and below. Never a label,
--           never on Build, Survival, Settings or the Overview.
--   blue    top players: the band, the tick, their figures.
--   coral   deaths.
--   violet  controls and navigation, never data.
T.gold      = { 0.949, 0.722, 0.294 }   -- #F2B84B
T.blue      = { 0.553, 0.722, 1.000 }   -- #8DB8FF
T.coral     = { 1.000, 0.541, 0.541 }   -- #FF8A8A
T.violet    = { 0.616, 0.549, 1.000 }   -- #9D8CFF
-- Release 1, task 7 (SPEC-2.0, "Colors"): green comes back with ONE
-- meaning, fixed or on track, and only in Focus. Gold is the spec's amber
-- there: the fix to work on. Deep dive keeps the rules above.
T.green     = { 0.400, 0.851, 0.565 }   -- #66D990

-- The 1.10.2 names that survive point at the hues above.
T.warning   = T.gold        -- was amber ("worth a look"): gold's one job
T.danger    = T.coral
T.info      = T.blue
-- RETIRED, and drawn by nothing. They keep their 1.10.2 values for one
-- reason: a dozen harness guards say "no green on this row" by looking
-- for these exact colours, and those guards must keep biting.
-- harness_colours fails if any file but this one names them.
T.success   = { 0.239, 0.863, 0.518 }   -- #3DDC84, the green that is gone
T.voidblue  = { 0.298, 0.788, 0.941 }   -- #4CC9F0, the second blue that is gone

-- ---- colour grammar -------------------------------------------------
-- Violet was doing section markers, active tab, hover, menu border,
-- corners, progress AND glow, which made it read as "the highlight
-- colour" rather than as Hindsight's identity. One job per colour:
--
--   violet    identity and interaction (tabs, corners, controls)
--   reference anything belonging to the SAMPLED PARSES, never to you
--   text      your own values
--   success   agreement with the reference
--   warning   a difference worth noticing
--   danger    a difference that cost you something
--
-- The product is YOU vs REFERENCE, so that pairing gets its own two
-- tokens and they are used nowhere else.
-- THE TWO TOKENS THAT CARRY THE PRODUCT NEED TO DIFFER BY HUE.
--
-- These were a grey-blue and white - the same white as body text. The
-- grammar above says one job per colour, and then gave the most
-- important pairing in the addon two neutrals. Every chart came out
-- greyscale: a grey band, a grey-white bar, a white marker and a grey
-- tick on a grey track, five shapes and one hue. The eye had nothing
-- to sort by but position, which is the slowest sort it can do.
--
-- CHROMA ON THE FIELD, NEUTRAL ON YOU - and not the other way round.
--
-- A warm token for "you" was tried first and rejected on measurement:
-- sand #E8C79D sits at hue 33 and warning amber #FFC857 at hue 40,
-- seven degrees apart at the same brightness. "This is your value"
-- would have read as "this is a problem" wherever the two met, which
-- is precisely what the grammar exists to prevent.
--
-- So the field takes the colour and you stay the brightest thing on
-- the row. That is the right way round anyway: your value is what the
-- reader is hunting for, and the brightest mark is the easiest to
-- find. The band, the median tick and every reference figure now carry
-- real blue instead of grey, which is what makes the chart stop
-- reading as five shades of nothing.
T.reference = T.blue        -- top players: band, tick, their figures
T.mine      = { 0.980, 0.984, 0.992 }   -- you: near-white, the brightest
                                        -- thing on the row (unchanged)

-- ---- ONE MEANING PER COLOUR (2026-09-28) ---------------------------
-- Screens chose colours by habit: a wipe was red in recent pulls,
-- violet in the progress bars, grey in pull by pull. These names are
-- the meanings; screens use the names, never a hue picked on the spot.
-- 1.10.3: a kill is bright text and a wipe is quiet text. Neither is a
-- colour: green was a verdict (ruling 009, fix 11). T.kill is retired
-- with T.success, above; T.Outcome is the one way to write the word.
T.kill      = T.success
T.wipe      = T.muted
T.cost      = T.danger      -- deaths: the thing to act on
T.attention = T.warning     -- worth a look
T.field     = T.reference   -- the reference players
T.you       = T.mine        -- the player
T.nav       = T.violet      -- navigation and brand, never data

-- ---- 8px grid ------------------------------------------------------
T.pad, T.gap, T.margin, T.row = 12, 8, 16, 24

-- One type scale. Every size in the addon comes from here so nothing
-- drifts to an arbitrary value.
-- One scale, named. Three different sizes were being passed as raw
-- integers off the same font object, which is how a type scale drifts.
T.type = {
    display  = 22,   -- wordmark
    -- 30 -> 34: this number is the anchor of the Execution tab, and at
    -- 30 it competed with the body text around it. The card offsets in
    -- UI.lua were re-spaced for the taller glyph.
    --
    -- HEADLINE MEASUREMENTS, not scores. The addon does not grade: it
    -- reports counts, rates and sample sizes, and out.overall is nil on
    -- purpose. These sizes are for a number worth looking at - 4.2/min,
    -- 8 of 9 - and the old comment described a scorecard this data
    -- model deliberately refuses to produce.
    metric   = 34,   -- headline measurement
    metricSm = 26,   -- headline measurement, compact
    title    = 15,   -- spec name
    body     = 13,   -- rows and list items (12 until Deep dive took the look)
    label    = 12,   -- captions, subtitle
    -- Floor raised: 9px and 10px were being used for text people
    -- actually need to read, between pulls, at whatever UI scale they
    -- run. Anything below `micro` is now reserved for numeric badges
    -- over icons, where the glyph is short and the context is obvious.
    micro    = 12,   -- section headers, column labels, captions
    tiny     = 10,   -- badges over icons only
    -- The area cards' headline. It was the literal 22 at its call site
    -- - the last hardcoded size on this screen - which is how it ended
    -- up bigger than anything else on the tab including the findings it
    -- is only meant to point at. Named, and reduced: the card says
    -- which tab to open, and the tab says what happened.
    card     = 18,   -- area card headline
    lead     = 26,   -- the lead card's one sentence (1.10.3)
}

function T.hex(c, s)
    return string.format("|cff%02x%02x%02x%s|r",
        math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), s)
end

-- The one way to write a pull's outcome, so no screen picks its own
-- colour or case for it again (harness_colours).
function T.Outcome(success)
    return success and T.hex(T.text, "kill") or T.hex(T.wipe, "wipe")
end

-- ---- construction --------------------------------------------------

function T.Fill(parent, c, a, layer, sub)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetColorTexture(c[1], c[2], c[3], a or 1)
    return t
end

-- THE ADDON'S OWN ART (release 1, task 10), from Media/. Every image is
-- drawn over something that already works without it: a flat fill, a
-- label, a button. A file the game cannot load leaves that showing, and
-- nothing is placed by an image's size. Icons are white, tinted with
-- SetVertexColor from the palette.
T.MEDIA = "Interface\\AddOns\\" .. tostring(ADDON_NAME or "Hindsight") .. "\\Media\\"
T.ART = {
    logo = "logo-64.png",
    cardLight = "card-light.png",
    firstRun = "first-run.png",
    target = "icon-target.png", bolt = "icon-bolt.png", shield = "icon-shield.png", gear = "icon-gear.png",
    check = "icon-check.png", skull = "icon-skull.png", hourglass = "icon-hourglass.png",
    arrowUp = "icon-arrow-up.png",
    -- task 10c (docs/coach/look): white TGAs, tinted, sliced at 1:1
    round14Fill = "round14-fill.tga", round14Line = "round14-line.tga",
    round10Fill = "round10-fill.tga", round10Line = "round10-line.tga",
    round8Fill = "round8-fill.tga", round8Line = "round8-line.tga",
    pill = "pill.tga", bar = "bar.tga", pip = "pip.tga", iconMask = "icon-mask.tga",
    arrowRight = "icon-arrow-right.tga", chevron = "icon-chevron.tga", close = "icon-close.tga",
    -- task 12d: the cooldown timeline's recharge, a 16 px tile of white stripes, repeated
    stripe = "stripe.tga",
}
-- t.__loaded: false when the game said the file didn't load (SetTexture
-- answered false or errored). A piece that depends on its image reads it
-- and keeps today's flat look instead.
function T.Art(parent, name, layer, sub)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub)
    t.__art = T.ART[name] or name
    local ok, res = pcall(t.SetTexture, t, T.MEDIA .. t.__art)
    t.__loaded = (ok and res ~= false) and true or false
    return t
end
-- the same texture, another file (a tile changing its icon)
function T.SetArt(t, name)
    t.__art = T.ART[name] or name
    local ok, res = pcall(t.SetTexture, t, T.MEDIA .. t.__art)
    t.__loaded = (ok and res ~= false) and true or false
    return t.__loaded
end

-- 1px hairline borders rather than chunky frames
function T.Border(parent, c, a)
    local edges = {}
    local spec = {
        { "TOPLEFT", "TOPRIGHT", nil, 1 },
        { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 1 },
        { "TOPLEFT", "BOTTOMLEFT", 1, nil },
        { "TOPRIGHT", "BOTTOMRIGHT", 1, nil },
    }
    for _, s in ipairs(spec) do
        local t = T.Fill(parent, c or T.border, a or 1, "BORDER")
        t:SetPoint(s[1]) t:SetPoint(s[2])
        if s[3] then t:SetWidth(s[3]) end
        if s[4] then t:SetHeight(s[4]) end
        edges[#edges + 1] = t
    end
    return edges
end

function T.Panel(parent, colour)
    local f = CreateFrame("Frame", nil, parent)
    f.bg = T.Fill(f, colour or T.card, 0.94)
    f.bg:SetAllPoints()
    f.edges = T.Border(f, T.border, 0.9)
    return f
end

-- ---- the look (release 1, task 10c; docs/coach/look/LOOK.md) ----------
--
-- Shared pieces for Focus, the sidebar and the header: a rounded panel,
-- a label, a button, a bar, follow-up pips, an icon tile and a rounded
-- spell icon. Each is drawn from a white TGA in Media/, tinted with
-- SetVertexColor and sliced at 1:1 (SetTextureSliceMargins, stretched).
--
-- THE SCREEN STILL WORKS WITHOUT THEM. If the client has no slicing, or
-- the game says a file didn't load, a piece draws today's flat fill and
-- hairline border instead, in the same colours, and nothing is placed by
-- an image's size. T.lookStats counts both ways (/hind look).

-- LOOK.md's colours, beside the palette's. Each keeps its one meaning:
-- amber the fix, coral deaths, green fixed or on track, blue top players.
T.look = {
    fixLine      = { 0.478, 0.388, 0.204 },   -- #7A6334, the fix card's border
    fixLineGreen = { 0.227, 0.459, 0.341 },   -- #3A7557, the same, fixed or on track
    barEmpty     = { 0.157, 0.169, 0.227 },   -- #282B3A, an empty bar; a resting sidebar tile
    barOff       = { 0.353, 0.373, 0.478 },   -- #5A5F7A, a pull bar that didn't count
    pipEmpty     = { 0.267, 0.290, 0.408 },   -- #444A68, an empty follow-up bar
    tileAmber    = { 0.239, 0.204, 0.122 },   -- #3D341F, tile and label backgrounds
    tileCoral    = { 0.271, 0.165, 0.208 },   -- #452A35
    tileGreen    = { 0.133, 0.239, 0.196 },   -- #223D32
    tileBlue     = { 0.133, 0.220, 0.322 },   -- #223852
    tileGrey     = { 0.176, 0.192, 0.278 },   -- #2D3147
    onAmber      = { 0.102, 0.078, 0.031 },   -- #1A1408, text on the amber button
    health       = { 0.275, 0.557, 0.396 },   -- #468E65, your health when a hit landed
    segOn        = { 0.231, 0.247, 0.337 },   -- #3B3F56, the header switch's lit side (Main.html)
}

-- each shape's files and its slice margin (LOOK.md, "Image files")
T.SHAPES = {
    round14 = { fill = "round14Fill", line = "round14Line", margin = 14 },
    round10 = { fill = "round10Fill", line = "round10Line", margin = 10 },
    round8  = { fill = "round8Fill",  line = "round8Line",  margin = 8 },
    pill    = { fill = "pill", margin = 13 },
    bar     = { fill = "bar", margin = 6 },
    pip     = { fill = "pip", margin = 4 },
}
T.lookStats = { round = 0, flat = 0 }

-- a sliced texture over the whole frame, or nil when it can't be one
local function Sliced(frame, art, margin, layer, sub)
    local t = T.Art(frame, art, layer, sub)
    t:SetAllPoints()
    local ok = t.__loaded and t.SetTextureSliceMargins ~= nil
        and pcall(t.SetTextureSliceMargins, t, margin, margin, margin, margin)
    if ok and t.SetTextureSliceMode then
        local mode = (Enum and Enum.UITextureSliceMode and Enum.UITextureSliceMode.Stretched) or 0
        pcall(t.SetTextureSliceMode, t, mode)
    end
    if not ok then t:Hide(); return nil end
    return t
end

local function Tint(t, c, a)
    t:SetVertexColor(c[1], c[2], c[3], a or 1)
end

-- A ROUNDED PANEL over the whole of `frame`: fill, then border. `fill` or
-- `line` nil leaves that part out. Returns a handle:
--   r.round          true when drawn from the images, false when flat
--   r:Paint(fill, line, fillAlpha, lineAlpha)   recolour (hover, state)
--   r:SetShown(v)
--   r.fillColour, r.lineColour   the colours it was last painted with
function T.Round(frame, shape, fill, line, layer)
    local s = T.SHAPES[shape] or T.SHAPES.round10
    local r = { shape = shape, shown = true }
    local fl = layer or "BACKGROUND"
    r.fillTex = Sliced(frame, s.fill, s.margin, fl, -8)
    r.lineTex = s.line and Sliced(frame, s.line, s.margin, "BORDER", 1) or nil
    r.round = r.fillTex ~= nil and (s.line == nil or r.lineTex ~= nil)
    if r.round then
        T.lookStats.round = T.lookStats.round + 1
    else
        T.lookStats.flat = T.lookStats.flat + 1
        if r.fillTex then r.fillTex:Hide() end
        if r.lineTex then r.lineTex:Hide() end
        r.fillTex, r.lineTex = nil, nil
        r.flat = T.Fill(frame, fill or T.panel, 1, fl, -8)
        r.flat:SetAllPoints()
        r.edges = T.Border(frame, line or T.border, 1)
    end
    function r:Paint(fc, lc, fa, la)
        self.fillColour, self.lineColour = fc, lc
        self.fillAlpha, self.lineAlpha = fa or 1, la or 1
        local on = self.shown
        if self.round then
            if fc then Tint(self.fillTex, fc, fa) end
            self.fillTex:SetShown(on and fc ~= nil)
            if self.lineTex then
                if lc then Tint(self.lineTex, lc, la) end
                self.lineTex:SetShown(on and lc ~= nil)
            end
        else
            if fc then self.flat:SetColorTexture(fc[1], fc[2], fc[3], fa or 1) end
            self.flat:SetShown(on and fc ~= nil)
            for _, e in ipairs(self.edges) do
                if lc then e:SetColorTexture(lc[1], lc[2], lc[3], la or 1) end
                e:SetShown(on and lc ~= nil)
            end
        end
    end
    function r:SetShown(v)
        self.shown = v and true or false
        self:Paint(self.fillColour, self.lineColour, self.fillAlpha, self.lineAlpha)
    end
    r:Paint(fill, line)
    return r
end

-- The same rounded panel, placed by its caller: two textures on `parent`,
-- or nil where the images can't be drawn and the caller keeps its flat one.
function T.RoundPatch(parent, shape, fill, line)
    local s = T.SHAPES[shape] or T.SHAPES.round10
    local a = Sliced(parent, s.fill, s.margin, "BACKGROUND", -8)
    local b = a and Sliced(parent, s.line, s.margin, "BACKGROUND", -7)
    if not (a and b) then if a then a:Hide() end return nil end
    Tint(a, fill); Tint(b, line)
    T.lookStats.round = T.lookStats.round + 1
    return a, b
end

-- a string's width, measured with room to spare: a font a UI addon
-- swapped in can run wider than the one measured at load
function T.TextWidth(fs, text, size)
    local plain = tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local _, n = plain:gsub("[^\128-\191]", "")
    local got = fs.GetStringWidth and fs:GetStringWidth() or 0
    -- the look's own font is the one measured, so its width needs no spare
    if got > 0 and T.CanUseOwnFont and T.CanUseOwnFont() then return math.ceil(got) + 2 end
    return math.ceil(math.max(got, n * (size or 12) * 0.6))
end

-- A TOOLTIP SITS BESIDE WHAT'S HOVERED (owner, Dec 22): anchored to the
-- element by explicit points, not left to the game's default spot, which
-- ElvUI and others move to a screen corner. The points are set again each
-- time the tooltip shows, while the element still owns it. `anchor` is
-- the side, as the game names it ("ANCHOR_TOP", "ANCHOR_RIGHT", ...).
local TIP_SIDE = {
    ANCHOR_TOP = { "BOTTOM", "TOP", 0, 6 },         ANCHOR_BOTTOM = { "TOP", "BOTTOM", 0, -6 },
    ANCHOR_RIGHT = { "BOTTOMLEFT", "TOPRIGHT", 4, 0 }, ANCHOR_LEFT = { "BOTTOMRIGHT", "TOPLEFT", -4, 0 },
    ANCHOR_BOTTOMLEFT = { "TOPRIGHT", "BOTTOMLEFT", 0, -6 }, ANCHOR_TOPLEFT = { "BOTTOMLEFT", "TOPLEFT", 0, 6 },
}
local tipAt = { owner = nil, side = nil }
local function TipPlace(tt)
    local o, p = tipAt.owner, tipAt.side
    if not (o and p and tt.ClearAllPoints and tt.SetPoint) then return end
    if tt.GetOwner and tt:GetOwner() ~= o then return end
    tt:ClearAllPoints()
    tt:SetPoint(p[1], o, p[2], p[3], p[4])
end
function T.TipOwner(owner, anchor)
    local tt = GameTooltip
    if not tt then return end
    tt:SetOwner(owner, "ANCHOR_NONE")
    tipAt.owner, tipAt.side = owner, TIP_SIDE[anchor or ""] or TIP_SIDE.ANCHOR_TOP
    TipPlace(tt)
    if not tipAt.hooked and tt.HookScript then
        tipAt.hooked = true
        tt:HookScript("OnShow", TipPlace)
        tt:HookScript("OnHide", function() tipAt.owner = nil end)
    end
end

-- A HEADLINE NEVER LEAVES ITS LAST WORD ALONE ON A LINE (owner, Dec 22).
-- Wrapped at w in fs's own font, measured word by word; when the last
-- line would hold one word, the word before it goes down with it. The
-- text as it is when nothing needs moving.
function T.NoWidow(fs, text, w, size)
    text = tostring(text or "")
    if text:find("\n") or text:find("|") then return text end
    local words = {}
    for x in text:gmatch("%S+") do words[#words + 1] = x end
    if #words < 3 or not (fs and fs.SetText) then return text end
    local function width(t) fs:SetText(t); return T.TextWidth(fs, t, size) end
    local lines, cur = 0, nil
    for _, wd in ipairs(words) do
        local try = cur and (cur .. " " .. wd) or wd
        if not cur or width(try) <= w then cur = try else lines, cur = lines + 1, wd end
    end
    fs:SetText(text)
    if lines == 0 or cur:find(" ") then return text end
    local n = #words
    return table.concat(words, " ", 1, n - 2) .. "\n" .. words[n - 1] .. " " .. words[n]
end

-- THE NARROWEST A PILL OR BUTTON MAY BE (owner's screenshots, first open
-- after login: "FOR NEX..."). A label whose SetFont answered false is
-- measured in the font it inherited, which is narrower than Outfit, so
-- the measure alone can't be trusted. An estimate from the text itself,
-- letter by letter, at least as wide as Outfit SemiBold draws it (measured
-- with the real file: capitals up to 0.69 em, mixed case 0.52 to 0.57)
function T.SafeWidth(text, size)
    local plain = tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local em = 0
    for ch in plain:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if ch == " " then em = em + 0.30
        elseif ch:match("^[%u%d]$") then em = em + 0.74
        else em = em + 0.57 end
    end
    return math.ceil(em * (size or 12))
end

-- A LABEL: a pill 26 px high, its text 12 px with 12 px each side.
-- tag.txt is the tag's own string (pass one to adopt it); tag:Set returns
-- the width it took.
T.TAG_H, T.TAG_PAD, T.TAG_SIZE = 26, 12, 12
function T.Tag(parent, fs)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(60, T.TAG_H)
    f.round = T.Round(f, "pill", T.look.tileGrey, nil)
    f.txt = fs or T.Label(f, T.TAG_SIZE, T.text, nil, "semibold")
    f.txt:SetWordWrap(false)
    -- ITS OWN TEXT IS ANCHORED HERE (owner's in-game review of cd1916b:
    -- every Deep dive chip an empty pill). A font string with no anchor
    -- is never drawn. Focus's callers centre the text themselves
    -- (ClearAllPoints first, so this is replaced there); Deep dive's
    -- sections, the plan's times and Every pull's tags never did. An
    -- adopted label is the caller's to place.
    if not fs then f.txt:SetPoint("CENTER", f, "CENTER", 0, 0) end
    f.hindsightTag = true            -- harness_deepdive: every shown tag has visible text
    function f:Set(text, colour, tint)
        self.txt:SetText(T.hex(colour or T.text, text or ""))
        self.round:Paint(tint or T.look.tileGrey)
        local size = self.txt.__size or T.TAG_SIZE
        local w = math.max(T.TextWidth(self.txt, text, size), T.SafeWidth(text, size)) + T.TAG_PAD * 2
        self:SetWidth(w)
        return w
    end
    return f
end

-- A BUTTON, rounded (round10). style "amber": the fix's one action, gold
-- with dark text and an arrow; "plain": panel and border, as the header's.
-- b.txt is the label (pass one to adopt it); b:Set(text) returns its width.
function T.RoundButton(parent, h, style, fs)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(100, h or 36)
    b.style = style or "plain"
    b.round = T.Round(b, "round10", T.panel, T.border)
    b.txt = fs or T.Label(b, 15, T.text, nil, "semibold")
    b.txt:SetWordWrap(false)
    b.arrow = T.Art(b, "arrowRight", "ARTWORK")
    b.arrow:SetSize(18, 18)
    b.arrow:SetPoint("RIGHT", b, "RIGHT", -20, 0)
    local function paint(s, hover)
        if s.style == "amber" then
            local c = hover and { math.min(1, T.gold[1] * 1.06), math.min(1, T.gold[2] * 1.08),
                math.min(1, T.gold[3] * 1.15) } or T.gold
            s.round:Paint(c, c)
            Tint(s.arrow, T.look.onAmber)
        else
            s.round:Paint(hover and T.card or T.panel, T.border)
            Tint(s.arrow, hover and T.text or T.text2)
        end
    end
    b.Paint = paint
    function b:Set(text)
        local amber = self.style == "amber"
        self.txt:SetText(T.hex(amber and T.look.onAmber or T.text2, text or ""))
        local size = self.txt.__size or 15
        local tw = math.max(T.TextWidth(self.txt, text, size), T.SafeWidth(text, size))
        -- the arrow only on the amber button, and only if its file loaded
        local arrow = amber and self.arrow.__loaded
        self.arrow:SetShown(arrow and true or false)
        local w = 20 + tw + (arrow and (10 + 18) or 0) + 20
        self:SetWidth(w)
        self.textW = tw
        paint(self)
        return w
    end
    b:SetScript("OnEnter", function(s) paint(s, true) end)
    b:SetScript("OnLeave", function(s) paint(s) end)
    return b
end

-- A BAR, 12 px high with round ends: a track and a fill. bar:Set(frac,
-- colour, w) draws the fill over w px; shorter than its height it can't
-- hold both ends, so it's drawn at the height, and at zero it's left out.
function T.RoundBar(parent, h)
    local f = CreateFrame("Frame", nil, parent)
    h = h or 12
    f:SetSize(100, h)
    f.track = T.Round(f, "bar", T.look.barEmpty, nil)
    f.fillF = CreateFrame("Frame", nil, f)
    f.fillF:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    f.fillF:SetSize(h, h)
    f.fill = T.Round(f.fillF, "bar", T.text2, nil)
    function f:Set(frac, colour, w, track)
        w = math.max(h, math.floor(w or 100))
        self:SetSize(w, h)
        self.track:Paint(track or T.look.barEmpty)
        frac = tonumber(frac) or 0
        if frac <= 0 then
            self.fillF:Hide()
            self.fillW = 0
            return 0
        end
        local fw = math.max(h, math.floor(w * math.min(1, frac) + 0.5))
        self.fillF:SetSize(fw, h)
        self.fill:Paint(colour or T.text2)
        self.fillF:Show()
        self.fillW = fw
        return fw
    end
    return f
end

-- FOLLOW-UP BARS: n pips, 22 x 8, 5 apart. pips:Set(k, on, off) fills
-- the first k. Returns the width they take.
T.PIP_W, T.PIP_H, T.PIP_GAP = 22, 8, 5
function T.Pips(parent, n)
    local f = CreateFrame("Frame", nil, parent)
    n = n or 3
    f:SetSize(n * T.PIP_W + (n - 1) * T.PIP_GAP, T.PIP_H)
    f.pips = {}
    for i = 1, n do
        local p = CreateFrame("Frame", nil, f)
        p:SetSize(T.PIP_W, T.PIP_H)
        p:SetPoint("TOPLEFT", f, "TOPLEFT", (i - 1) * (T.PIP_W + T.PIP_GAP), 0)
        p.round = T.Round(p, "pip", T.look.pipEmpty, nil)
        f.pips[i] = p
    end
    function f:Set(k, on, off)
        self.filled = math.max(0, math.min(#self.pips, math.floor(tonumber(k) or 0)))
        for i, p in ipairs(self.pips) do
            p.round:Paint(i <= self.filled and (on or T.green) or (off or T.look.pipEmpty))
        end
        return self:GetWidth()
    end
    return f
end

-- AN ICON TILE: a rounded square (round8) with one white icon on it,
-- tinted. tile:Set(icon, glyphColour, tint). If the icon's file doesn't
-- load, the tile still shows its colour.
function T.Tile(parent, size, icon)
    local f = CreateFrame("Frame", nil, parent)
    size = size or 28
    f:SetSize(size, size)
    f.round = T.Round(f, "round8", T.look.barEmpty, nil)
    f.glyph = T.Art(f, icon or "target", "ARTWORK")
    f.glyph:SetPoint("CENTER", f, "CENTER", 0, 0)
    function f:Resize(sz)
        self:SetSize(sz, sz)
        local g = math.floor(sz * 0.55 + 0.5)
        self.glyph:SetSize(g, g)
    end
    f:Resize(size)
    function f:Set(name, colour, tint)
        if name and name ~= self.icon then
            self.icon = name
            T.SetArt(self.glyph, name)
        end
        self.glyph:SetShown(self.glyph.__loaded and true or false)
        if colour then Tint(self.glyph, colour) end
        self.glyphColour = colour
        self.round:Paint(tint or T.look.barEmpty)
    end
    f.icon = icon or "target"
    return f
end

-- A SPELL ICON, rounded by icon-mask. Without the mask (no file, or no
-- MaskTexture) it is today's square icon with its edge trimmed.
-- icon:Set(texture) shows it and returns true; nil hides it.
function T.SpellIcon(parent, size)
    local f = CreateFrame("Frame", nil, parent)
    size = size or 40
    f:SetSize(size, size)
    f.tex = f:CreateTexture(nil, "ARTWORK")
    f.tex:SetAllPoints()
    f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.masked = false
    if f.CreateMaskTexture and f.tex.AddMaskTexture then
        local m = f:CreateMaskTexture()
        local ok, res = pcall(m.SetTexture, m, T.MEDIA .. T.ART.iconMask, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        if ok and res ~= false then
            m:SetAllPoints(f.tex)
            f.masked = pcall(f.tex.AddMaskTexture, f.tex, m) and true or false
            f.mask = m
        end
    end
    function f:Resize(sz) self:SetSize(sz, sz) end
    function f:Set(texture)
        if not texture then self:Hide(); return nil end
        self.tex:SetTexture(texture)
        self.texture = texture
        self:Show()
        return true
    end
    return f
end

-- weight is accepted and ignored: it maps to a bundled face when one is
-- available, and there is not one right now.
-- NOTE: `weight` is accepted for call-site readability only. Without
-- bundling a variable-weight font face there is no way to honour it, so
-- it is documented as decorative rather than silently pretending. If a
-- font is ever bundled, this is the one place to wire it up.
-- ---- the typeface ---------------------------------------------------
--
-- Every label uses the game's current label font: the font of
-- GameFontHighlightSmall, whatever the client or a UI addon (ElvUI and
-- the like) has made it.
--
-- Release 1, task 1. The bundled Inter files never loaded on the
-- owner's client: SetFont found them and answered false. Each label
-- then kept the label font of the moment it was made, so the sidebar,
-- built at load, read Friz Quadrata and the content, built after ElvUI
-- changed the label font, read ElvUI's. The owner dropped Inter. Labels
-- are recorded as they are made, and every one gets the current label
-- font each time the window opens (T.ApplyLabelFont, from UI.lua).
--
-- T.Number keeps the number font, which exists to line digits up.
-- `weight` is accepted for call-site readability only: the label font
-- has one weight.
local labels = setmetatable({}, { __mode = "k" })
local labelProbe, fontProbe, ApplyFont

-- The game's current label font (path, flags), or nil when it can't be
-- read. The probe is re-linked to the font object on every call, so it
-- reads the font as it is now, not as it was when the probe was made.
function T.LabelFont()
    if not labelProbe then
        labelProbe = UIParent and UIParent.CreateFontString
            and UIParent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if not labelProbe then return nil end
        labelProbe:Hide()
    end
    if labelProbe.SetFontObject then
        pcall(labelProbe.SetFontObject, labelProbe, "GameFontHighlightSmall")
    end
    local path, _, flags = labelProbe:GetFont()
    if type(path) ~= "string" or path == "" then return nil end
    return path, flags
end

-- true when the client took the font (SetFont answers false for a file
-- it hasn't read yet)
local function SetSized(fs, path, flags)
    local ok, res = pcall(fs.SetFont, fs, path, fs.__size or T.type.body, flags or "")
    return ok and res ~= false
end

local function NewLabel(parent, size, colour, font)
    local fs = parent:CreateFontString(nil, "OVERLAY",
        font or "GameFontHighlightSmall")
    fs:SetTextColor(unpack(colour or T.text))
    fs.__size = size or T.type.body
    fs:SetJustifyH("LEFT")
    -- air between wrapped lines: they touched in the owner's screenshots
    if fs.SetSpacing then fs:SetSpacing(3) end
    return fs
end

-- THE LOOK'S OWN FONT (after task 10c; docs/coach/look/LOOK.md): Outfit, in
-- three weights, from Media/. The look needs weights and even spacing,
-- which the game's label font doesn't have. Only where Outfit has the
-- letters: Russian, Korean and Chinese clients keep the game's font, and so
-- does any client that can't load the files. Asked again each time the
-- window opens, in case the client answers late.
T.FONTS = { regular = "Outfit-Regular.ttf", medium = "Outfit-Medium.ttf", semibold = "Outfit-SemiBold.ttf" }
local LATIN = { enUS = true, enGB = true, deDE = true, frFR = true, esES = true, esMX = true,
    itIT = true, ptBR = true, ptPT = true }
local ownFont
-- IS THE FILE THERE, NOT "DID IT LOAD". Since patch 12.0.7 the client reads
-- addon fonts in the background: SetFont answers false for a good file that
-- isn't read yet, and reads it once a visible string uses it. Hindsight took
-- that false for "can't load" and kept the label font, on the owner's client
-- for good (Dec 20: the screenshots show ElvUI's font, not Outfit; it is
-- also why Inter "never loaded"). C_UIFileAsset.IsKnownFile answers the
-- question that matters. Clients without it are asked the old way.
local function CanUseOwnFont()
    if ownFont ~= nil then return ownFont end
    ownFont = false
    local loc = GetLocale and GetLocale() or "enUS"
    if not LATIN[loc] or not (UIParent and UIParent.CreateFontString) then return false end
    local known = C_UIFileAsset and C_UIFileAsset.IsKnownFile
    fontProbe = fontProbe or UIParent:CreateFontString(nil, "OVERLAY")
    for _, file in pairs(T.FONTS) do
        local ok, res
        if known then ok, res = pcall(known, T.MEDIA .. file)
        else ok, res = pcall(fontProbe.SetFont, fontProbe, T.MEDIA .. file, 12, "") end
        if not ok or res == false then return false end
    end
    ownFont = true
    return true
end
T.CanUseOwnFont = CanUseOwnFont
-- READ BEFORE THEY ARE NEEDED. One faint letter in each weight, on screen
-- for as long as the client takes, makes it read the files at load. Until
-- they are read, text is measured in another font, so an open window is
-- drawn again when they arrive.
local warmers
function T.WarmFonts()
    if warmers or not CanUseOwnFont() or not (C_Timer and C_Timer.After) then return end
    warmers = {}
    for _, file in pairs(T.FONTS) do
        -- it starts with a font of its own, so it has text to show
        local w = UIParent:CreateFontString(nil, "BACKGROUND", "GameFontHighlightSmall")
        w:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
        w.file = T.MEDIA .. file
        local ok, res = pcall(w.SetFont, w, w.file, 8, "")
        w.ready = ok and res ~= false
        w:SetText("a")
        w:SetAlpha(0.02)
        warmers[#warmers + 1] = w
    end
    local function Redraw()
        if T.ApplyLabelFont then T.ApplyLabelFont() end
        if NS.Refresh and NS.Frame and NS.Frame:IsShown() then NS.Refresh() end
    end
    for _, s in ipairs({ 0.2, 1, 3, 8 }) do
        C_Timer.After(s, function()
            local late, waiting = false, false
            for _, w in ipairs(warmers) do
                if not w.ready then
                    local ok, res = pcall(w.SetFont, w, w.file, 8, "")
                    w.ready = ok and res ~= false
                    w:SetText("a")
                    if w.ready then late = true else waiting = true end
                end
            end
            -- the last look redraws whatever SetFont says
            if late or (waiting and s == 8) then Redraw() end
            if s == 8 then for _, w in ipairs(warmers) do w:Hide() end end
        end)
    end
end

-- NOT READY YET (owner's screenshots, first open after login). When
-- SetFont answers false the label stays in the font it inherited, and
-- whatever is measured from it is measured in that font. The open window
-- is drawn again shortly after: 0.1 s, at most 5 tries, not in combat. A
-- tab drawn for the first time makes its labels then, so it asks too.
-- A round where every label took the font gives the tries back.
local FONT_RETRY_S, FONT_RETRY_MAX = 0.1, 5
local fontRetry = { queued = false, tries = 0, failed = false }
T.fontRetry = fontRetry
local function QueueFontRedraw()
    if fontRetry.queued or fontRetry.tries >= FONT_RETRY_MAX then return end
    if not (C_Timer and C_Timer.After) then return end
    fontRetry.queued = true
    C_Timer.After(FONT_RETRY_S, function()
        fontRetry.queued = false
        fontRetry.tries = fontRetry.tries + 1
        if InCombatLockdown and InCombatLockdown() then return end
        fontRetry.failed = false
        if T.ApplyLabelFont then T.ApplyLabelFont() end
        if NS.Refresh and NS.Frame and NS.Frame:IsShown() then NS.Refresh() end
        if not fontRetry.failed then fontRetry.tries = 0 end
    end)
end

ApplyFont = function(fs)
    if CanUseOwnFont() then
        if not SetSized(fs, T.MEDIA .. (T.FONTS[fs.__weight] or T.FONTS.regular), "") then
            fontRetry.failed = true
            QueueFontRedraw()
        end
        if fs.SetShadowOffset then fs:SetShadowOffset(0, 0) end
        return
    end
    local path, flags = T.LabelFont()
    if not path then                                         -- what it inherited
        local p, _, fl = fs:GetFont()
        path, flags = p, fl
    end
    if type(path) == "string" then SetSized(fs, path, flags) end
end

function T.Label(parent, size, colour, font, weight)
    local fs = NewLabel(parent, size, colour, font)
    fs.__weight = T.FONTS[weight or ""] and weight or "regular"
    ApplyFont(fs)
    labels[fs] = true
    return fs
end

-- a label at another size, in its own weight (a card's title, made to fit)
function T.SetLabelSize(fs, size)
    if fs.__size == size then return end
    fs.__size = size
    ApplyFont(fs)
end

-- Every label the current label font, at its own size. Returns how many.
function T.ApplyLabelFont()
    ownFont = nil                                            -- ask again
    local n = 0
    for fs in pairs(labels) do
        ApplyFont(fs)
        n = n + 1
    end
    return n
end

-- numbers get the number font so columns line up; never relabelled
function T.Number(parent, size, colour)
    local fs = NewLabel(parent, size, colour, "NumberFontNormal")
    local path, _, flags = fs:GetFont()
    if type(path) == "string" then SetSized(fs, path, flags) end
    return fs
end

function T.SectionHeader(parent, text)
    -- Focus's heading: quiet capitals over a panel. The panel does the
    -- separating, so the tick and the rule it had are gone (Deep dive
    -- took the look, release 2).
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(18)
    local fs = T.Label(f, 13, T.muted, nil, "semibold")
    fs:SetPoint("LEFT", 0, 0)
    fs:SetText(text)
    f.text = fs
    return f
end

-- icons live inside rounded-ish containers rather than floating
function T.IconTile(parent, size, accent)
    local f = CreateFrame("Frame", nil, parent)
    size = size or 28
    f:SetSize(size, size)
    f.frame = T.Fill(f, accent or T.border, 0.85, "ARTWORK", 0)
    f.frame:SetAllPoints()
    f.icon = f:CreateTexture(nil, "ARTWORK", nil, 1)
    f.icon:SetPoint("TOPLEFT", 1, -1)
    f.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    -- rounded, as Focus's icons; square where the client has no masks
    if f.CreateMaskTexture and f.icon.AddMaskTexture then
        for _, tex in ipairs({ f.frame, f.icon }) do
            local m = f:CreateMaskTexture()
            local ok, res = pcall(m.SetTexture, m, T.MEDIA .. T.ART.iconMask, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            if ok and res ~= false then
                m:SetAllPoints(tex)
                pcall(tex.AddMaskTexture, tex, m)
            end
        end
    end
    return f
end

-- `icon` takes a texture path and replaces the text glyph. A typed "="
-- standing in for a settings button reads as unfinished placeholder UI,
-- which is exactly the kind of small tell that makes a panel feel
-- homemade next to otherwise careful work.
-- Confidence is information, not alarm: it uses the neutral/reference
-- end of the palette so it never competes with an actual finding.
-- Renamed from ConfidenceColour. This colours EVIDENCE STRENGTH -
-- how much data stands behind a claim (high/moderate/mixed from
-- NS.Confidence). Core has a separate FindingColour for how sure we
-- are a FINDING deserves attention (high/medium/contextual). Both
-- vocabularies contain "high" and both functions were called
-- ConfidenceColour, so passing one's value to the other returned
-- muted with no error. Distinct names, no silent miss.
function T.EvidenceColour(level)
    if level == "high" then return T.text end
    if level == "moderate" then return T.reference end
    if level == "mixed" then return T.text2 end   -- 1.10.3: gold is not evidence
    return T.muted
end
-- older call sites still use the previous name
T.ConfidenceColour = T.EvidenceColour

function T.Button(parent, w, h, text, icon)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.bg = T.Fill(b, T.panel, 1)
    b.bg:SetAllPoints()
    b.edges = T.Border(b, T.border, 1)
    b.txt = T.Label(b, 11, T.text2)
    b.txt:SetPoint("CENTER")
    b.txt:SetJustifyH("CENTER")
    b.txt:SetText(text or "")
    if icon then
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetPoint("CENTER")
        b.icon:SetSize(h - 8, h - 8)
        b.icon:SetTexture(icon)
        -- Desaturate first, or SetVertexColor only tints the artwork's
        -- own colour: Blizzard's gear and stop textures are gold, so the
        -- header buttons came out gold on a panel with no gold in it.
        b.icon:SetDesaturated(true)
        b.icon:SetVertexColor(T.text2[1], T.text2[2], T.text2[3], 1)
        b.txt:SetText("")   -- icon replaces the glyph
    end
    b.SetText = function(s, t) if not s.icon then s.txt:SetText(t) end end
    b:SetScript("OnEnter", function(s)
        s.bg:SetColorTexture(T.violet[1] * 0.25, T.violet[2] * 0.25,
            T.violet[3] * 0.45, 1)
        s.txt:SetTextColor(unpack(T.text))
        if s.icon then s.icon:SetVertexColor(unpack(T.text)) end
    end)
    b:SetScript("OnLeave", function(s)
        s.bg:SetColorTexture(T.panel[1], T.panel[2], T.panel[3], 1)
        s.txt:SetTextColor(unpack(T.text2))
        if s.icon then s.icon:SetVertexColor(unpack(T.text2)) end
    end)
    return b
end

-- thin gradient bars instead of chunky status bars
function T.Bar(parent, w, h, colour)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, h or 4)
    -- Border-tinted track, not panel: panel-on-panel was invisible on
    -- unstriped rows and barely-there on striped ones, so in the CPM
    -- chart alternate rows appeared to have tracks of different
    -- lengths - the eye read the median mark as "end of track". A
    -- track has one job: show where 100% is, on every row equally.
    f.track = T.Fill(f, T.border, 0.45, "ARTWORK", 0)
    f.track:SetAllPoints()
    f.fill = T.Fill(f, colour or T.violet, 1, "ARTWORK", 1)
    f.fill:SetPoint("TOPLEFT")
    f.fill:SetPoint("BOTTOMLEFT")
    -- SetField's two marks, built with the bar rather than on first
    -- use. Lazy creation needs `if not s.med then` at the draw site,
    -- and a truthy-but-wrong value there fails inside a render rather
    -- than at setup - which is exactly what happened under the test
    -- stub. Building them here removes the branch, lets TakeBar reset
    -- them unconditionally, and costs two hidden textures on a pool of
    -- a few dozen bars.
    f.med = T.Fill(f, T.text2, 0.55, "OVERLAY", 2)
    f.med:SetWidth(1)
    f.med:Hide()
    -- YOU ARE THE LOUDEST MARK ON THE ROW. At 2px against a filled
    -- band, the legend said "bar = you" and the eye found the band
    -- instead - the one value the reader is looking for was the
    -- faintest thing present.
    f.you = T.Fill(f, T.text, 1, "OVERLAY", 3)
    f.you:SetWidth(4)
    f.you:Hide()
    -- DEVIATION AS A LENGTH, not a position.
    --
    -- The band sits at the same 30-70% of every row by construction, so
    -- fifteen rows drew fifteen identical grey rectangles and all the
    -- information lived in a 4px tick's OFFSET from a constant shape.
    -- Offset is among the hardest things for an eye to judge; the table
    -- read as wallpaper with specks on it, and every row had to be
    -- inspected individually.
    --
    -- This fills from the band's edge to the marker, so how far outside
    -- the field you are becomes a BAR LENGTH - the one comparison eyes
    -- are reliably good at. A row inside the field draws none of it and
    -- is quiet, which is correct: ordinary needs no ink.
    --
    -- One colour, deliberately. Direction is already unambiguous from
    -- which side the bar extends, so colouring it too is redundant -
    -- and any two-colour scheme reads as good and bad, which is the one
    -- claim this engine refuses to make. Colour stays free for the
    -- distinction the data does draw: scored or not.
    f.dev = T.Fill(f, T.mine, 0.55, "ARTWORK", 2)
    f.dev:Hide()
    -- TWO NUMBERS WITH NO FIELD BEHIND THEM.
    --
    -- For abilities the reference cast too rarely to have a spread. A
    -- band would be a lie there and a blank row is unreadable, so this
    -- draws the pair: a dot for you, a dot for them, a thin connector
    -- between. The connector's length is the gap, which is the only
    -- honest thing the row has to say.
    --
    -- Deliberately not a filled bar. A fill would look like the
    -- deviation bar on the rows above it and mean something different,
    -- which is the two-languages problem this table just got rid of.
    f.SetPair = function(s, mine, theirs, maxRate, c)
        s.pairMine, s.pairTheirs = mine, theirs   -- what was drawn (harnesses)
        local width = s:GetWidth()
        if not width or width < 2 then width = w end
        local m = math.max(0.5, math.min(1, (mine or 0) / (maxRate or 1)))
        local t = math.max(0.5, math.min(1, (theirs or 0) / (maxRate or 1)))
        local x1, x2 = math.min(m, t) * width, math.max(m, t) * width
        s.fill:ClearAllPoints()
        s.fill:SetPoint("LEFT", x1, 0)
        s.fill:SetWidth(math.max(1, x2 - x1))
        s.fill:SetHeight(2)
        s.fill:SetColorTexture(T.border[1], T.border[2], T.border[3], 0.9)

        s.med:ClearAllPoints()
        s.med:SetPoint("TOP", s, "TOPLEFT", t * width, 5)
        s.med:SetHeight(6)
        s.med:Show()

        if c then s.you:SetColorTexture(c[1], c[2], c[3], 1) end
        s.you:ClearAllPoints()
        s.you:SetPoint("TOP", s, "TOPLEFT", m * width, 4)
        s.you:SetHeight(8)
        s.you:Show()
        if s.dev then s.dev:Hide() end
    end

    f.SetPct = function(s, pct, c)
        pct = math.max(0, math.min(1, pct or 0))
        local width = s:GetWidth()
        if not width or width < 2 then width = w end
        s.fill:SetWidth(math.max(1, width * pct))
        if c then s.fill:SetColorTexture(c[1], c[2], c[3], 1) end
    end

    -- THE TRACK IS THE FIELD, NOT AN ARBITRARY MAXIMUM.
    --
    -- SetPct plots a rate against a maximum shared across the rows, so
    -- each row's marks sit wherever that row's numbers happen to land.
    -- It cannot say whether a gap is unusual: 3.8 against 4.2 is way
    -- out if the field runs 4.0 to 4.4 and ordinary if it runs 2.0 to
    -- 7.0, and both draw the same picture.
    --
    -- SetField plots the POPULATION instead. p10 to p90 always occupies
    -- the middle two fifths of the track, so the band means the same
    -- thing on every row and the marker's distance from it reads
    -- directly as how far outside the field you are. No shared maximum
    -- is needed and rows become comparable to each other, which is the
    -- thing a per-row scale could never offer.
    --
    -- Everything the marks are drawn from - p10, p50, p90 and the
    -- sample count - is already in the artifact and was being computed
    -- and discarded.
    local BAND_LO, BAND_HI = 0.30, 0.70
    f.SetField = function(s, mine, p10, p50, p90, c)
        local width = s:GetWidth()
        if not width or width < 2 then width = w end
        -- The fill is the band; the marker is you.
        -- The band is now a quiet baseline rather than the loudest
        -- shape on the row: it says where ordinary is, and the
        -- deviation bar says how far from it you are. At full row
        -- height it competed with the thing it was the backdrop for.
        s.fill:SetWidth(math.max(1, width * (BAND_HI - BAND_LO)))
        s.fill:ClearAllPoints()
        s.fill:SetPoint("LEFT", width * BAND_LO, 0)
        s.fill:SetHeight(4)
        -- THE BAND HAS TO LOOK LIKE SOMETHING. It was drawn in T.border,
        -- which is also the empty track at 0.45 alpha - so the field
        -- read as a slightly-less-empty trough and the row looked like
        -- a bar that had failed to draw. It is the population, which is
        -- the most informative shape on the row; it gets a colour of
        -- its own.
        s.fill:SetColorTexture(T.reference[1], T.reference[2],
            T.reference[3], 0.30)

        -- A degenerate band is a field quoting one number, not a field
        -- agreeing precisely. Spread the span so the marker cannot be
        -- flung to an end by a rounding difference - the same argument
        -- the MAD floor makes in Rotation.
        local lo, hi = p10 or 0, p90 or 0
        local span = hi - lo
        local floor = math.max(0.1, (p50 or 0) * 0.10)
        if span < floor then
            local mid = (lo + hi) / 2
            lo, hi = mid - floor / 2, mid + floor / 2
            span = hi - lo
        end
        -- OUTSIDE THE BAND, DISTANCE MUST STILL READ.
        --
        -- This clamped to 0.01 and 0.99, so everything far out pinned
        -- to the same pixel: eleven times the field and four times it
        -- drew an identical picture. The whole claim of this chart is
        -- that how far outside you are is the point, and outside was
        -- exactly where it stopped being legible.
        --
        -- Outside the band the scale compresses instead of stopping -
        -- each further band-width of difference costs half the previous
        -- one, so a bigger gap always lands further out and nothing can
        -- leave the track. Inside the band the mapping is untouched,
        -- because inside is where the linear reading matters.
        local function at(v)
            local t = (v - lo) / span
            if t >= 0 and t <= 1 then
                return BAND_LO + t * (BAND_HI - BAND_LO)
            end
            local over = (t < 0) and -t or (t - 1)
            -- Geometric: 1 band-width out spends half the remaining
            -- room, 2 spends three quarters, and it never reaches 0 or 1.
            local frac = 1 - 0.5 ^ over
            if t < 0 then
                return BAND_LO * (1 - frac) + 0.015 * frac
            end
            return BAND_HI + (0.985 - BAND_HI) * frac
        end
        s.med:ClearAllPoints()
        s.med:SetPoint("TOP", s, "TOPLEFT", width * at(p50 or 0), 3)
        s.med:SetHeight(10)
        s.med:Show()

        if c then s.you:SetColorTexture(c[1], c[2], c[3], 1) end
        local mx = width * at(mine or 0)
        s.you:ClearAllPoints()
        s.you:SetPoint("TOP", s, "TOPLEFT", mx, 2)
        s.you:SetHeight(16)
        s.you:Show()

        -- From the band edge you crossed, to you. Zero length inside.
        local edge = nil
        if (mine or 0) < lo then edge = width * BAND_LO
        elseif (mine or 0) > hi then edge = width * BAND_HI end
        if edge then
            local x1, x2 = math.min(edge, mx), math.max(edge, mx)
            s.dev:ClearAllPoints()
            s.dev:SetPoint("LEFT", x1, 0)
            s.dev:SetWidth(math.max(1, x2 - x1))
            s.dev:SetHeight(10)
            if c then s.dev:SetColorTexture(c[1], c[2], c[3], 0.55) end
            s.dev:Show()
        else
            s.dev:Hide()
        end
    end
    return f
end

-- Angular corner accents: the one element meant to be recognisably
-- Hindsight at a glance, without adding clutter.
-- CORNER BRACKETS, REDUCED.
--
-- These were 2px and ten long at 0.9 alpha, and the comment here used
-- to call them "the one element meant to be recognisably Hindsight at
-- a glance". That is the part that changed. Heavy angular brackets are
-- what a reskinned unit frame looks like; the things a reader actually
-- recognises this addon by are the wordmark and its violet hairline,
-- the rail down the left edge, and the evidence grammar in every row.
--
-- So they stay - a bare rectangle loses the frame's one deliberate
-- edge - but as a mark rather than a statement: one pixel, and dim
-- enough that they register only when the eye is at the corner.
-- Alpha is a parameter now because it was the only one of the four
-- that was not, and it is the one doing the reduction.
function T.Corners(frame, colour, len, thick, alpha)
    colour, len, thick = colour or T.border, len or 10, thick or 1   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
    alpha = alpha or 0.55
    local out = {}
    local spec = {
        { "TOPLEFT", 1, -1, 1, -1 }, { "TOPRIGHT", -1, -1, -1, -1 },
        { "BOTTOMLEFT", 1, 1, 1, 1 }, { "BOTTOMRIGHT", -1, 1, -1, 1 },
    }
    for _, s in ipairs(spec) do
        local h = T.Fill(frame, colour, alpha, "OVERLAY")
        h:SetSize(len, thick)
        h:SetPoint(s[1], s[2], s[3])
        local v = T.Fill(frame, colour, alpha, "OVERLAY")
        v:SetSize(thick, len)
        v:SetPoint(s[1], s[4], s[5])
        out[#out + 1] = h
        out[#out + 1] = v
    end
    return out
end

-- traffic-light judgement used everywhere a number is compared
-- How far a rate sits from the reference, and how loudly to say it.
--
-- This used to return a colour and a verdict: green "on target", amber
-- "over", red "under". Three problems with that, and they compound.
--
-- Red said a rate below the field was harm, when red is reserved for
-- something that actually cost the player. "On target" said the
-- reference is a target, when it is fifteen people's median and the
-- addon's whole argument is that it is evidence rather than an
-- instruction. And "under" is a verdict on the reader; "less often" is
-- a description of what happened, which is the same fact without the
-- judgement.
--
-- The comment at the call site already made half of this case: casting
-- MORE than the field was flagged amber, it implied a mistake, and it
-- made people distrust the column. Casting less is the same kind of
-- difference and deserved the same treatment.
--
-- Emphasis now comes from CONTRAST rather than hue. A row that diverges
-- is bright; a row within noise is muted. That still lets the eye find
-- the divergent rows in a list of twenty - which was the real job the
-- colour was doing - without telling anyone they failed.
-- `band` is "below" | "within" | "above" when the artifact carries a
-- distribution for this ability, and nil when it does not.
--
-- The plus-or-minus-ten-percent band below was a stand-in for "is this
-- far enough from the middle to mention", written when the reference
-- carried only a median. It treats every ability as equally variable,
-- which none of them are: ten percent off a filler nobody counts is
-- noise, and ten percent off a rate the whole field holds to within
-- two is the finding on the page. Where a distribution exists the
-- field's own middle 80% decides, and the ratio is the fallback.
--
-- Still brightness only - no danger, no warning, no row rendered as a
-- failure. That was the right call and this does not revisit it. The
-- magnitude now lives in where the marker sits against the band, which
-- is a statement about the data rather than a verdict on the player.
function T.Divergence(mine, theirs, band)
    if not theirs or theirs <= 0 then
        return T.text, "not in the reference"
    end
    if band then
        if band == "within" then return T.muted, "" end
        return T.text, (band == "above") and "more often" or "less often"
    end
    local ratio = mine / theirs
    if ratio >= 0.9 and ratio <= 1.1 then return T.muted, "" end
    if ratio > 1.1 then return T.text, "more often" end
    return T.text, "less often"
end

-- ONE RELATIONSHIP, ONE RENDERING.
--
-- "Your value against the reference's" is the single most repeated idea
-- in this addon, and it was hand-composed at every site, so it came out
-- differently at each one:
--
--   findings      yours (T.mine) » theirs (T.voidblue)
--   follow-ups    theirs (T.reference) vs yours (T.muted)
--
-- Two orders, two separators, and - the part that actually misleads -
-- two different colours for the reference. T.voidblue is #4CC9F0, a
-- bright cyan; T.reference is #8398B3, a muted grey-blue. A reader
-- scanning one screen saw the reference in two colours and had no way
-- to know they meant the same thing. Cyan is also doing six unrelated
-- jobs elsewhere (spec title, menu headings, slash commands, frost
-- school, info notices), so it answers no question at all.
--
-- The grammar this fixes on: YOURS FIRST, then the separator, then the
-- reference. Yours first because the row is about the player and the
-- reference is the context; every finding sentence in the addon reads
-- in that order already.
--
-- Not a frame. The call sites own pooled rows and set text on them, so
-- this returns a string and stays compatible with all of them - the
-- same shape T.EvidenceRow settled on.
function T.ComparePair(mine, theirs, opts)
    opts = opts or {}
    local fmt = opts.fmt or "%.1f"
    local function show(v)
        if type(v) == "number" then return string.format(fmt, v) end
        return tostring(v or "")
    end
    -- Unscored rows dim the reference rather than dropping it: the
    -- comparison still happened, we just aren't claiming it means
    -- anything here.
    local refCol = opts.unscored and T.text2 or T.reference
    -- `dim` is the cast-rate rows' divergence emphasis, not a free
    -- colour slot: a rate inside the 10% band recedes, exactly as
    -- T.Divergence decided. One parameter with one meaning beats a
    -- component that takes any colour and drifts back into six
    -- renderings.
    local mineCol = opts.dim and T.muted or T.mine
    local out = T.hex(mineCol, show(mine))
        .. " " .. T.hex(T.muted, "\194\187") .. " "
        .. T.hex(refCol, show(theirs))
    if opts.unit and opts.unit ~= "" then
        out = out .. T.hex(T.muted, " " .. opts.unit)
    end
    return out
end

-- STATES ARE NOT OUTCOMES.
--
-- The defensives card rendered ON COOLDOWN in T.success, ACTIVE AT
-- DEATH in T.success and READY AT DEATH in T.warning, so green had
-- quietly come to mean "a state we could determine" and amber meant
-- "the interesting one". Neither is what those colours say. Green
-- claims a good outcome for a cooldown that merely happened to be
-- unavailable; amber puts a caution on the reader for a fact the card's
-- own comment insists is not a verdict - we know the cooldown was up,
-- not that pressing it would have mattered, nor that they were free to
-- press it, nor that they were not holding it for something worse.
--
-- So this uses no hue at all. Emphasis is brightness, exactly as
-- T.Divergence settled it: the line the summary asks you to weigh is
-- bright, context is mid, and what cannot be reviewed recedes. The
-- words already say which state it is; the colour only has to say
-- where to look.
function T.StateColour(state)
    -- you had it and did not press it: the one the summary asks about
    if state == "ready" then return T.text end
    -- you pressed it and died anyway: context for the damage, not a win
    if state == "active" then return T.text2 end
    -- nothing to review in either case
    return T.muted           -- cooldown, unknown, missing
end

-- The class, in the game's own colour.
--
-- Takes the display name the reference data uses ("Death Knight"),
-- not the token, because that is what the profile key carries and it
-- is always English there - RAID_CLASS_COLORS is keyed by the token,
-- which is the same string uppercased with the space removed.
--
-- Falls back to T.text2 rather than to nothing: a header line that is
-- sometimes invisible is worse than one that is sometimes plain, and
-- RAID_CLASS_COLORS is absent in every test harness.
function T.ClassColour(className)
    if not className or className == "" then return T.text2 end
    local token = string.upper(className):gsub("%s", "")
    local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[token]
    -- TYPE-CHECKED, not just present. SetTextColor with a non-number
    -- raises, and an error thrown while drawing the header takes the
    -- whole window with it. A UI replacement that rewrites this table,
    -- or a class the client knows and this build does not, is a
    -- plain-coloured spec name - never a broken frame.
    if c and type(c.r) == "number" and type(c.g) == "number"
       and type(c.b) == "number" then
        return { c.r, c.g, c.b }
    end
    return T.text2
end

-- WHAT CYAN WAS ACTUALLY FOR.
--
-- T.voidblue was doing nine jobs: the reference's numbers, finding
-- confidence, menu headings, slash commands, clickable onboarding
-- steps, an info card accent, healer gap marks, the minimap dot, and
-- frost damage. A colour with nine meanings has none, and the first
-- two were actively misleading - both are fixed above.
--
-- The rest divide into two real ideas and a pile of things that were
-- never cyan for a reason. Added as tokens rather than renamed in
-- place, per the spec's own warning about mechanical sweeps across
-- 210 KB with no render tests.
-- CLICKABLE TEXT IS NOT THE SAME TOKEN AS THE ACCENT.
--
-- This was T.violet, which measures 3.45:1 on the card surface - below
-- the 4.5:1 small text needs. It failed before the surfaces were
-- stepped too (3.77:1), so this is an inherited fault the step
-- exposed rather than one it caused.
--
-- Same hue, lifted until it passes: 5.42:1. T.violet keeps every
-- large-area job - the tab highlight, section markers, bar fills -
-- where 3.45:1 is fine and the deeper colour is better. This token
-- exists only for text a finger is meant to land on, which is the
-- text most likely to be read in a hurry on a raid night.
T.action = { 0.608, 0.529, 1.000 }   -- #9B87FF: control text (unchanged)
-- Frost keeps the colour it always had, because that one is not ours
-- to choose - it is the game's spell-school convention and a player
-- reads it without being told. It gets its own token so that
-- restyling the addon cannot silently recolour a damage school.
T.schoolFrost = { 0.298, 0.788, 0.941 }

-- A pill: background block plus centred label. Used for counts and
-- statuses so numbers read as badges rather than loose text.
function T.Pill(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(15)
    f.bg = T.Fill(f, T.card, 1, "ARTWORK", 0)
    f.bg:SetAllPoints()
    f.txt = T.Label(f, 10, T.text)
    f.txt:SetPoint("CENTER")
    f.txt:SetJustifyH("CENTER")
    f.Set = function(s, text, colour, tint)
        s.txt:SetText(text)
        s.txt:SetTextColor(unpack(colour or T.text))
        local t = tint or T.card
        s.bg:SetColorTexture(t[1], t[2], t[3], tint and 0.22 or 1)
        local wdt = (s.txt.GetStringWidth and s.txt:GetStringWidth() or 24) + 12
        s:SetWidth(math.max(24, wdt))
    end
    return f
end

-- Bullet glyphs render as empty boxes in the game font, so draw one.
function T.Dot(parent, size)
    local t = parent:CreateTexture(nil, "ARTWORK")
    t:SetSize(size or 7, size or 7)
    return t
end

function T.Glow(parent, colour, alpha)
    local t = parent:CreateTexture(nil, "BACKGROUND", nil, -1)
    t:SetColorTexture(colour[1], colour[2], colour[3], alpha or 0.10)
    t:SetBlendMode("ADD")
    return t
end

-- ---- EvidenceRow ----------------------------------------------------
--
-- The shape six places in UI.lua build by hand: an icon on the left, a
-- title, and a measurement right-aligned. Findings, build differences,
-- field splits and death patterns are all this row, and each site
-- reassembles it from IconTile, Dot, ClearAllPoints and a SetPoint at
-- x=28 that has to match the other five or the list comes out ragged.
--
-- Takes a row already checked out of the pool rather than creating one.
-- The pooling, the y cursor and the row height are UI.lua's business
-- and stay there; what moves here is only the arrangement of what is
-- inside a row, which is the part that has to be identical everywhere.
--
-- WHAT IT DOES NOT DO: decide colour from a value, choose wording, or
-- read anything about the analysis. It is handed a title, an evidence
-- string and a colour, and it places them. A component that looked at
-- the number and picked the colour would be the analytical model
-- leaking into the presentation layer, which is the one thing this
-- separation exists to prevent.
--
-- opts:
--   icon      texture id or path; a dot is drawn in its place when nil
--   accent    colour for the icon frame, or the dot
--   title     already-coloured string
--   evidence  already-coloured string, right-aligned
--   titleW    width for the title, so long names truncate rather than
--             running under the evidence
-- THE ROW CARRIES A SPELL ID; THIS IS WHAT READS IT.
--
-- EvidenceRow has stored `row.spellID` since it was written, under a
-- comment saying it is carried so the row can offer the game's own
-- tooltip. Nothing ever read it. BUILD has tooltips only because it
-- wires its own OnEnter after calling EvidenceRow; EXECUTION does not,
-- so its opener rows, its cast table and its sequence patterns - the
-- most icon-dense screen in the addon - showed a picture and no name.
-- Version 1.1.2 fixed exactly this bug one layer down, on the icon.
--
-- Wired here rather than at each call site because the call sites are
-- where it was forgotten.
--
-- Chained, not replaced. A caller that already has an OnEnter (a row
-- highlight, a click affordance) keeps it and gets the tooltip after,
-- so this cannot silently remove behaviour by being called first.
--
-- Rows are pooled, so the handler reads `s.spellID` at hover time
-- rather than closing over the value: a recycled row shows the spell it
-- currently holds, not the one it held two draws ago.
function T.WireSpellTip(row)
    if not row or row.__spellTipWired then return end
    row.__spellTipWired = true
    local prevEnter = row.GetScript and row:GetScript("OnEnter")
    local prevLeave = row.GetScript and row:GetScript("OnLeave")
    row:SetScript("OnEnter", function(s, ...)
        if prevEnter then prevEnter(s, ...) end
        if s.spellID then
            T.TipOwner(s, "ANCHOR_RIGHT")
            -- pcall because an id the client cannot resolve raises
            -- rather than returning nil, and a tooltip is never worth
            -- taking a tab down for.
            if pcall(GameTooltip.SetSpellByID, GameTooltip, s.spellID) then
                GameTooltip:Show()
            end
        end
    end)
    row:SetScript("OnLeave", function(s, ...)
        if prevLeave then prevLeave(s, ...) end
        GameTooltip:Hide()
    end)
end

function T.EvidenceRow(row, opts)
    opts = opts or {}
    local accent = opts.accent or T.border
    -- Carried so the row can offer the game's own tooltip. The icon
    -- alone tells a reader who already knows the spell what it is; the
    -- reader who does not is the one this addon exists for.
    row.spellID = opts.spellID or row.spellID
    row.spellLabel = opts.spellLabel or opts.title or row.spellLabel
    if row.spellID then T.WireSpellTip(row) end
    if opts.icon then
        row.tile:Show()
        row.tile.icon:SetTexture(opts.icon)
        row.tile.frame:SetColorTexture(accent[1], accent[2], accent[3], 0.9)
        if row.dot then row.dot:Hide() end
    else
        -- The dot centres in the space an icon would occupy. It used to
        -- sit at x=2 with its text at 16 while icon rows started at 28,
        -- so a list mixing the two came out ragged and the dot read as a
        -- rendering fault rather than a deliberate marker.
        row.tile:Hide()
        row.dot = row.dot or T.Dot(row, 7)
        row.dot:SetColorTexture(accent[1], accent[2], accent[3], 1)
        row.dot:ClearAllPoints()
        row.dot:SetPoint("LEFT", 13, 0)
        row.dot:Show()
    end
    row.left:ClearAllPoints()
    row.left:SetPoint("LEFT", 34, 0)
    if opts.titleW then row.left:SetWidth(opts.titleW) end
    row.left:SetText(opts.title or "")
    row.right:SetText(opts.evidence or "")
    return row
end


-- ====================================================================
-- 1.10.3 SHARED PIECES (ruling 009, section 10: Builder B's contract)
--
-- T.RangeBar, T.LeadCard and T.Fold are the ONLY comparison bar, lead
-- card and fold. Every tab calls these and draws none of its own. Each
-- is pooled per parent and hidden by T.HideShared(), which
-- NS.RefreshInner calls first, so nothing paints over the next tab.
-- Each widget carries `hsTag` so a test can tell it from a look-alike.
-- Square corners, the existing 1 px hairline, the shipped Inter weights.
-- ====================================================================
local shared = setmetatable({}, { __mode = "k" })   -- parent -> pools

local function SharedPool(parent, kind)
    local p = shared[parent]
    if not p then p = {}; shared[parent] = p end
    local k = p[kind]
    if not k then k = { used = 0 }; p[kind] = k end
    return k
end

local function HideSharedOf(p)
    for _, k in pairs(p) do
        for i = 1, #k do k[i]:Hide() end
        k.used = 0
    end
end

-- a pool of one kind of widget on `parent`, hidden with the others by
-- T.HideShared (task 12's cooldown picture keeps its bands in one)
T.SharedPool = SharedPool

-- Hide every shared widget of `parent`, or of every parent.
function T.HideShared(parent)
    if parent then
        if shared[parent] then HideSharedOf(shared[parent]) end
        return
    end
    for _, p in pairs(shared) do HideSharedOf(p) end
    NS.leads = {}
end

-- ---- pixel snapping --------------------------------------------------
-- One physical pixel in `frame`'s units. At a fractional UI scale a
-- "1" wide texture can vanish or double; a width of T.Px(frame, 1) and
-- an offset that is a whole number of them cannot.
function T.Px(frame, n)
    local px = 1
    local ph
    if GetPhysicalScreenSize then
        local _, h = GetPhysicalScreenSize()
        ph = h
    end
    local sc = frame and frame.GetEffectiveScale and frame:GetEffectiveScale()
    if type(ph) == "number" and ph > 0 and type(sc) == "number" and sc > 0 then
        px = 768 / ph / sc
    end
    return (n or 1) * px
end

local function SnapTo(v, px)
    return math.floor(v / px + 0.5) * px
end

-- ---- the range bar ---------------------------------------------------
-- Where the marks go, as numbers, so a test and the widget agree.
-- [B 1.10.4] 14.4: THE BAR IS SCALED IN CASTS. The band used to fill 30%
-- to 70% of every bar, so distance was measured in band widths, a unit
-- that appears nowhere else: Rewind at 1 use against 1.4 to 1.7 (inside
-- by D1, white) sat clamped at the bar's edge. Now the axis runs from
-- A = lo - unit to B = hi + unit over 10% to 90% of the bar:
--   f(v) = 0.1 + 0.8 * (v - A) / (B - A), clamped to [0, 1]
-- so a row inside by D1 has its marker between 10% and 90%, and a row a
-- whole cast or use outside sits in the outer tenth or at the edge: the
-- marker is gold exactly when it is in the outer tenths.
-- `unit` is one cast or use in the row's units: 1 for a per-use row,
-- 60 / window (seconds) for a per-minute row. It is required.
-- Returns nil when there is no range or no unit: no bar.
function T.RangeBarLayout(lo, hi, typical, you, w, px, unit)
    lo, hi, you = tonumber(lo), tonumber(hi), tonumber(you)
    typical = tonumber(typical)
    unit = tonumber(unit)
    w = tonumber(w) or 0
    if not (lo and hi and you) or hi < lo or w <= 0 then return nil end
    if not unit or unit <= 0 then return nil end
    px = px or 1
    local A, B = lo - unit, hi + unit
    local function raw(v) return 0.1 + 0.8 * (v - A) / (B - A) end
    local function pos(v)
        local f = raw(v)
        if f < 0 then f = 0 elseif f > 1 then f = 1 end
        return f
    end
    local L = {}
    L.markW = math.max(px, SnapTo(4, px))
    local bx0, bx1 = pos(lo) * w, pos(hi) * w
    if bx1 - bx0 >= px then
        L.bandX = SnapTo(bx0, px)
        L.bandW = math.max(px, SnapTo(bx1 - bx0, px))
    else
        -- a band of no width: a thin mark at its place
        L.bandW = math.max(px, SnapTo(4, px))
        L.bandX = SnapTo(bx0 - L.bandW / 2, px)
    end
    if typical then
        local tx = pos(typical) * w
        if tx > w - px then tx = w - px end
        L.tickX = SnapTo(tx, px)
    end
    -- the marker's own place on the axis, unclamped (a test reads it),
    -- and the marker centred on it, kept inside the bar
    L.youF = raw(you)
    L.unit = unit
    local mx = pos(you) * w - L.markW / 2
    if mx < 0 then mx = 0 elseif mx > w - L.markW then mx = w - L.markW end
    L.markX = SnapTo(mx, px)
    -- where the mark falls against the band, as geometry only. It does
    -- not decide the colour: [A 1.10.3 fix2, D1] T.RangeBar takes
    -- `outside` from the caller.
    L.side = (you < lo and "below") or (you > hi and "above") or "inside"
    L.outside = L.side ~= "inside"
    return L
end

-- T.RangeBar(parent, o) -> bar, or nil when there is no range.
--   o.x, o.y   TOPLEFT offset in parent      o.w, o.h   size (h 14)
--   o.lo, o.hi the band's two ends (where 8 in 10 top players fall)
--   o.typical  their typical (the middle top player); optional
--   o.you      the player's figure
--   o.outside  true when the caller counts the row below or above its
--              range: at least one whole cast or use past the band
--   o.unit     one cast or use in the row's units (1 for a per-use row,
--              60 / window for a per-minute row). REQUIRED [B 1.10.4,
--              14.4]: without it the bar returns nil and draws nothing.
-- [A 1.10.3 fix2, D1, judge-plan section 13] The marker always sits at
-- its true position, even just past the band, and is gold ONLY when
-- o.outside is true; white otherwise. The bar no longer compares o.you
-- with lo and hi for its colour: that made a fifth of a cast gold.
-- A pull that is not compared draws no bar: do not call this for it.
-- a row's edge figure (o.figureOn), one per row frame; T.RangeFigureOf
-- gives it back so a row drawn without a bar can hide it
local RANGE_FIGURE = {}
function T.RangeFigureOf(frame) return frame and RANGE_FIGURE[frame] or nil end
function T.RangeBar(parent, o)
    local px = T.Px(parent, 1)
    local w, h = o.w or 160, o.h or 14
    local L = T.RangeBarLayout(o.lo, o.hi, o.typical, o.you, w, px, o.unit)
    if not L then return nil end
    local pool = SharedPool(parent, "bar")
    pool.used = pool.used + 1
    local bar = pool[pool.used]
    if not bar then
        bar = CreateFrame("Frame", nil, parent)
        bar.hsTag = "rangebar"
        bar.track = T.Fill(bar, T.border, 1, "ARTWORK", 0)
        bar.band = T.Fill(bar, T.blue, 0.24, "ARTWORK", 1)
        bar.tick = T.Fill(bar, T.blue, 1, "ARTWORK", 2)
        bar.mark = T.Fill(bar, T.mine, 1, "ARTWORK", 3)
        -- a mark held at the left edge: an arrow and its number (owner,
        -- Dec 23: at the edge it looked like 0)
        bar.low = T.Art(bar, "arrowRight", "OVERLAY")
        bar.low:SetTexCoord(1, 0, 0, 1)
        bar.ownNum = T.Label(bar, T.type.micro, T.gold, nil, "semibold")
        if bar.ownNum.SetWordWrap then bar.ownNum:SetWordWrap(false) end
        bar.lowNum = bar.ownNum
        pool[pool.used] = bar
    end
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", parent, "TOPLEFT", o.x or 0, o.y or 0)
    bar:SetSize(w, h)
    local bandH = math.max(px, SnapTo(math.min(8, h), px))
    local top = -SnapTo((h - bandH) / 2, px)
    bar.track:ClearAllPoints()
    bar.track:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, -SnapTo(h / 2 - 1, px))
    bar.track:SetSize(w, math.max(px, SnapTo(2, px)))
    bar.track:SetColorTexture(T.border[1], T.border[2], T.border[3], 1)
    bar.track:Show()
    bar.band:ClearAllPoints()
    bar.band:SetPoint("TOPLEFT", bar, "TOPLEFT", L.bandX, top)
    bar.band:SetSize(L.bandW, bandH)
    bar.band:SetColorTexture(T.blue[1], T.blue[2], T.blue[3], 0.24)
    bar.band:Show()
    if L.tickX then
        bar.tick:ClearAllPoints()
        bar.tick:SetPoint("TOPLEFT", bar, "TOPLEFT", L.tickX, top)
        bar.tick:SetSize(px, bandH)
        bar.tick:SetColorTexture(T.blue[1], T.blue[2], T.blue[3], 1)
        bar.tick:Show()
    else
        bar.tick:Hide()
    end
    local outside = o.outside == true
    local c = outside and T.gold or T.mine
    bar.mark:ClearAllPoints()
    bar.mark:SetPoint("TOPLEFT", bar, "TOPLEFT", L.markX, 0)
    bar.mark:SetSize(L.markW, h)
    bar.mark:SetColorTexture(c[1], c[2], c[3], 1)
    bar.mark:Show()
    -- below the axis's start (L.youF < 0): the mark is held at the edge, so
    -- an arrow pointing off the bar and the figure say where it really is
    if L.youF < 0 then
        local a = math.max(px, SnapTo(10, px))
        bar.low:ClearAllPoints()
        bar.low:SetPoint("TOPLEFT", bar, "TOPLEFT", L.markX + L.markW + SnapTo(2, px), -SnapTo((h - a) / 2, px))
        bar.low:SetSize(a, a)
        bar.low:SetVertexColor(c[1], c[2], c[3], 1)
        bar.low:Show()
        local v = tonumber(o.you) or 0
        -- with its unit, and that it's below (a figure alone reads as a
        -- score): "2.6/min, below", "0 uses, below"
        local txt = o.youText
        if not txt then
            if L.unit == 1 then
                local n = math.floor(v + 0.5)
                txt = string.format("%d %s, below", n, n == 1 and "use" or "uses")
            else
                txt = string.format("%.1f/min, below", v)
            end
        end
        -- on the caller's row when it gives one (o.figureOn): the figure is
        -- that row's, and reads with it
        local fs = bar.ownNum
        if o.figureOn then
            fs = RANGE_FIGURE[o.figureOn]
            if not fs then
                fs = T.Label(o.figureOn, T.type.micro, T.gold, nil, "semibold")
                if fs.SetWordWrap then fs:SetWordWrap(false) end
                RANGE_FIGURE[o.figureOn] = fs
                -- hidden with the bars by T.HideShared, so it never stays
                -- on a pooled row the next tab reuses
                local figs = SharedPool(parent, "rowFigure")
                figs[#figs + 1] = fs
            end
            bar.ownNum:SetText(""); bar.ownNum:Hide()
        end
        bar.lowNum = fs
        fs:SetText(T.hex(c, txt))
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", bar, "TOPLEFT", L.markX + L.markW + SnapTo(2, px) + a + SnapTo(2, px), -SnapTo(h / 2, px))
        fs:Show()
        bar.lowText = txt
    else
        bar.low:Hide()
        bar.ownNum:SetText("")
        bar.ownNum:Hide()
        if o.figureOn and RANGE_FIGURE[o.figureOn] then
            RANGE_FIGURE[o.figureOn]:SetText(""); RANGE_FIGURE[o.figureOn]:Hide()
        end
        bar.lowNum = bar.ownNum
        bar.lowText = nil
    end
    bar.layout, bar.outside, bar.side = L, outside, L.side
    bar.lo, bar.hi, bar.typical, bar.you = o.lo, o.hi, o.typical, o.you
    bar:Show()
    return bar
end

-- The legend, once on any tab that draws a bar. Returns frame, height.
-- "8 in 10" may not be dropped (ruling 006 L2), and "typical" is
-- defined here and nowhere else.
T.RANGE_LEGEND = {
    { "band",    "shaded band = where 8 in 10 top players fall" },
    { "tick",    "thin tick = their typical (the middle top player)" },
    -- [A 1.10.3 fix2, D1] word for word (judge-plan section 13): gold is
    -- a whole cast or use past the band, not any distance past it
    { "inside",  "you" },
    { "outside", "you, a cast or more outside" },
}
function T.RangeLegend(parent, x, y, w)
    local pool = SharedPool(parent, "legend")
    pool.used = pool.used + 1
    local lg = pool[pool.used]
    local px = T.Px(parent, 1)
    if not lg then
        lg = CreateFrame("Frame", nil, parent)
        lg.hsTag = "rangelegend"
        lg.items = {}
        for i, it in ipairs(T.RANGE_LEGEND) do
            local sw = T.Fill(lg, T.blue, 1, "ARTWORK")
            local fs = T.Label(lg, T.type.micro, T.muted)
            fs:SetText(T.hex(T.muted, it[2]))
            lg.items[i] = { kind = it[1], sw = sw, fs = fs, label = it[2] }
        end
        pool[pool.used] = lg
    end
    lg:ClearAllPoints()
    lg:SetPoint("TOPLEFT", parent, "TOPLEFT", x or 0, y or 0)
    w = w or 600
    local cx, cy, lineH = 0, 0, 16
    for _, it in ipairs(lg.items) do
        local sww, swh, c, a = 4, 12, T.mine, 1
        if it.kind == "band" then sww, swh, c, a = 22, 8, T.blue, 0.24
        elseif it.kind == "tick" then sww, swh, c = px, 10, T.blue
        elseif it.kind == "outside" then c = T.gold end
        -- set on every call: a pooled legend must not depend on text set
        -- when it was first made
        it.fs:SetText(T.hex(T.muted, it.label or ""))
        local tw = (it.fs:GetStringWidth() or 0)
        local need = sww + 6 + tw
        if cx > 0 and cx + need > w then cx, cy = 0, cy + lineH end
        it.sw:ClearAllPoints()
        it.sw:SetPoint("TOPLEFT", lg, "TOPLEFT", cx, -(cy + (lineH - swh) / 2))
        it.sw:SetSize(sww, swh)
        it.sw:SetColorTexture(c[1], c[2], c[3], a)
        it.fs:ClearAllPoints()
        it.fs:SetPoint("TOPLEFT", lg, "TOPLEFT", cx + sww + 6, -(cy + 2))
        cx = cx + need + 18
    end
    local h = cy + lineH
    lg:SetSize(w, h)
    lg:Show()
    return lg, h
end

-- ---- the control ------------------------------------------------------
-- "Show", "Hide", "Open", "Copy build code": a Button frame with the
-- hairline, a label in the control violet and a highlight. Navigation
-- only; it never carries data.
function T.LinkButton(parent, text, h)
    -- rounded and quiet, as the header's own buttons (the look); amber is
    -- the coach's one action and stays his
    local b = CreateFrame("Button", nil, parent)
    b.round = T.Round(b, "round8", T.look.tileGrey, T.border)
    b.txt = T.Label(b, 13, T.text, nil, "medium")
    b.txt:SetPoint("CENTER")
    b.txt:SetJustifyH("CENTER")
    b.SetLabel = function(s, t)
        s.txt:SetText(T.hex(T.text, t or ""))
        local tw = s.txt:GetStringWidth() or 0
        s:SetSize(math.max(60, math.ceil(tw) + 28), math.max(28, h or 28))
    end
    b:SetLabel(text)
    b:SetScript("OnEnter", function(s) s.round:Paint(T.look.segOn, T.muted) end)
    b:SetScript("OnLeave", function(s) s.round:Paint(T.look.tileGrey, T.border) end)
    return b
end

-- ---- the count strip ---------------------------------------------------
-- "{k} of {N} players take it", drawn: N cells with k filled when N is
-- 30 or fewer, one two-tone bar above that. The text always draws
-- beside it; the strip never stands alone.
function T.CountStrip(parent, k, n)
    local pool = SharedPool(parent, "strip")
    pool.used = pool.used + 1
    local st = pool[pool.used]
    if not st then
        st = CreateFrame("Frame", nil, parent)
        st.hsTag = "countstrip"
        st.bar = T.RoundBar(st, 12)
        st.bar:SetPoint("TOPLEFT", st, "TOPLEFT", 0, 0)
        pool[pool.used] = st
    end
    k, n = tonumber(k) or 0, tonumber(n) or 0
    if k > n then k = n end
    local w = 260
    st:SetSize(w, 12)
    st.bar:Set(n > 0 and k / n or 0, T.blue, w)
    st.bar:Show()
    st.k, st.n = k, n
    st:Show()
    return st
end

-- ---- the lead card -----------------------------------------------------
-- T.LeadCard(parent, o) -> card, height
--   o.x, o.y, o.w   TOPLEFT offset and width
--   o.sentence      ONE sentence from ruling 009's closed templates
--   o.rows          optional { { icon=, name=, k=, n=, text= }, ... }
--   o.bar           optional { lo=, hi=, typical=, you= }: the shared
--                   range bar and its legend, inside the card
--   o.basis         optional line: what was counted, against whom
--   o.link          optional { text=, onClick= }: at most one
--   o.area, o.template   recorded in NS.leads[area] for /hind debug
-- The label is secondary text, never gold: gold means "outside top
-- players' range", and a label is not a figure. The height follows the
-- wrapped sentence.
-- What the tab found, not what to do: the coach's fix card is the one
-- place that says what to do, so this no longer says "look at this first".
T.LEAD_LABEL = "THE SHORT VERSION"
function T.LeadCard(parent, o)
    local pool = SharedPool(parent, "lead")
    pool.used = pool.used + 1
    local card = pool[pool.used]
    local PADX, PADY = 24, 20
    if not card then
        card = CreateFrame("Frame", nil, parent)
        card.hsTag = "leadcard"
        card.round = T.Round(card, "round14", T.card, T.border)
        card.tag = T.Tag(card)
        card.tag:SetPoint("TOPLEFT", card, "TOPLEFT", PADX, -PADY)
        card.label = card.tag.txt
        card.label:SetPoint("CENTER", card.tag, "CENTER", 0, 0)
        card.sentence = T.Label(card, T.type.lead, T.text, nil, "semibold")
        card.sentence:SetJustifyH("LEFT")
        card.sentence:SetJustifyV("TOP")
        if card.sentence.SetWordWrap then card.sentence:SetWordWrap(true) end
        card.basis = T.Label(card, 14, T.text2)
        card.basis:SetJustifyH("LEFT")
        card.basis:SetJustifyV("TOP")
        card.link = T.LinkButton(card, "", 24)
        card.rows = {}
        pool[pool.used] = card
    end
    T.HideShared(card)      -- the bar, legend and strips inside it
    local w = o.w or 600
    local inner = w - 2 * PADX
    card:ClearAllPoints()
    card:SetPoint("TOPLEFT", parent, "TOPLEFT", o.x or 0, o.y or 0)
    card.tag:Set(o.label or T.LEAD_LABEL, T.text2, T.look.tileGrey)
    local cur = PADY + T.TAG_H + 10
    card.sentence:ClearAllPoints()
    card.sentence:SetPoint("TOPLEFT", card, "TOPLEFT", PADX, -cur)
    card.sentence:SetWidth(inner)
    card.sentence:SetText(T.NoWidow(card.sentence, o.sentence or "", inner, T.type.lead))
    local sh = math.ceil(card.sentence:GetStringHeight() or 0)
    if sh < T.type.lead then sh = T.type.lead end
    cur = cur + sh + 10

    for i = 1, #card.rows do card.rows[i]:Hide() end
    card.rowsUsed = 0
    for i, rd in ipairs(o.rows or {}) do
        local r = card.rows[i]
        if not r then
            r = CreateFrame("Frame", nil, card)
            r:SetHeight(34)
            r.tile = T.SpellIcon(r, 28)
            r.tile:SetPoint("LEFT", r, "LEFT", 0, 0)
            r.icon = r.tile.tex
            r.name = T.Label(r, 15, T.text, nil, "medium")
            r.name:SetPoint("LEFT", r, "LEFT", 42, 0)
            r.name:SetWidth(250)
            if r.name.SetWordWrap then r.name:SetWordWrap(false) end
            r.text = T.Label(r, 14, T.text2)
            card.rows[i] = r
        end
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", card, "TOPLEFT", PADX, -cur)
        r:SetWidth(inner)
        r.tile:Set(rd.icon)
        r.name:SetText(rd.name or "")
        T.HideShared(r)
        local tx = 310
        r.strip = nil
        if rd.k and rd.n then
            local st = T.CountStrip(r, rd.k, rd.n)
            st:ClearAllPoints()
            st:SetPoint("LEFT", r, "LEFT", tx, 0)
            r.strip = st
            tx = tx + 260 + 18
        end
        r.text:ClearAllPoints()
        r.text:SetPoint("LEFT", r, "LEFT", tx, 0)
        r.text:SetText(T.hex(T.text2, rd.text or ""))
        r.spellID = rd.spellID
        r:Show()
        card.rowsUsed = i
        cur = cur + 34
    end
    if card.rowsUsed > 0 then cur = cur + 6 end

    card.bar, card.legend = nil, nil
    if o.bar then
        local bar = T.RangeBar(card, { x = PADX, y = -cur, w = inner, h = 20,
            lo = o.bar.lo, hi = o.bar.hi, typical = o.bar.typical, you = o.bar.you,
            outside = o.bar.outside,   -- [A 1.10.3 fix2, D1] the caller's flag
            unit = o.bar.unit })       -- [B 1.10.4] 14.4: forwarded; the caller passes it
        if bar then
            card.bar = bar
            cur = cur + 20 + 8
            local lg, lh = T.RangeLegend(card, PADX, -cur, inner)
            card.legend = lg
            cur = cur + lh + 8
        end
    end

    if o.basis and o.basis ~= "" then
        card.basis:ClearAllPoints()
        card.basis:SetPoint("TOPLEFT", card, "TOPLEFT", PADX, -cur)
        card.basis:SetWidth(inner)
        card.basis:SetText(T.hex(T.muted, o.basis))
        card.basis:Show()
        cur = cur + math.max(14, math.ceil(card.basis:GetStringHeight() or 0)) + 8
    else
        card.basis:SetText("")
        card.basis:Hide()
    end

    if o.link and o.link.text then
        card.link:SetLabel(o.link.text)
        card.link:ClearAllPoints()
        card.link:SetPoint("TOPRIGHT", card, "TOPRIGHT", -PADX, -cur)
        card.link:SetScript("OnClick", o.link.onClick)
        card.link:Show()
        cur = cur + 28 + 4
    else
        card.link:SetScript("OnClick", nil)
        card.link:Hide()
    end

    local h = cur + PADY - 8
    card:SetSize(w, h)
    card.template, card.area = o.template, o.area
    if o.area then
        NS.leads = NS.leads or {}
        NS.leads[o.area] = { template = o.template, text = o.sentence }
    end
    card:Show()
    return card, h
end

-- ---- the fold ----------------------------------------------------------
-- State lives in HindsightCharDB.folds[key] (true open, false closed,
-- nil = the caller's default), so it persists per character and reads
-- safely on an empty database.
function T.FoldOpen(key, default)
    local db = HindsightCharDB
    local v
    if type(db) == "table" and type(db.folds) == "table" then v = db.folds[key] end
    if v == nil then return default and true or false end
    return v and true or false
end

function T.SetFold(key, open)
    if type(HindsightCharDB) ~= "table" then HindsightCharDB = {} end
    if type(HindsightCharDB.folds) ~= "table" then HindsightCharDB.folds = {} end
    HindsightCharDB.folds[key] = open and true or false
end

-- T.Fold(parent, o) -> fold, isOpen, height
--   o.x, o.y, o.w   TOPLEFT offset and width
--   o.key           the saved-state key, e.g. "exec.inside"
--   o.title         "Inside their range"      o.count   3 (optional)
--   o.detail        a line NAMING what it holds: names or a description
--   o.default       true for a fold that starts open
-- The caller draws the rows under it when isOpen. A fold never holds a
-- caveat or an "I don't know" line: those stay on screen (ruling 006).
T.FOLD_H = 60
function T.Fold(parent, o)
    local pool = SharedPool(parent, "fold")
    pool.used = pool.used + 1
    local fold = pool[pool.used]
    if not fold then
        fold = CreateFrame("Frame", nil, parent)
        fold.hsTag = "fold"
        fold.round = T.Round(fold, "round10", T.panel, T.border)
        fold.title = T.Label(fold, 15, T.text, nil, "semibold")
        fold.title:SetPoint("TOPLEFT", fold, "TOPLEFT", 20, -11)
        fold.detail = T.Label(fold, T.type.body, T.text2)
        fold.detail:SetPoint("TOPLEFT", fold, "TOPLEFT", 20, -33)
        if fold.detail.SetWordWrap then fold.detail:SetWordWrap(false) end
        fold.button = T.LinkButton(fold, "Show", 24)
        fold.button:SetPoint("RIGHT", fold, "RIGHT", -16, 0)
        fold.button:SetScript("OnClick", function(b)
            local f = b.fold
            T.SetFold(f.key, not f.open)
            if f.onToggle then f.onToggle(not f.open) end
            if NS.Refresh then NS.Refresh() end
        end)
        fold.button.fold = fold
        pool[pool.used] = fold
    end
    local w = o.w or 400
    fold:ClearAllPoints()
    fold:SetPoint("TOPLEFT", parent, "TOPLEFT", o.x or 0, o.y or 0)
    fold:SetSize(w, T.FOLD_H)
    local open = T.FoldOpen(o.key, o.default)
    local title = o.title or ""
    if o.count ~= nil then title = title .. " \194\183 " .. tostring(o.count) end
    fold.title:SetText(title)
    fold.detail:SetWidth(w - 20 - 110)
    fold.detail:SetText(T.hex(T.text2, o.detail or ""))
    fold.button:SetLabel(open and "Hide" or "Show")
    fold.key, fold.count, fold.open, fold.onToggle = o.key, o.count, open, o.onToggle
    fold:Show()
    return fold, open, T.FOLD_H
end
