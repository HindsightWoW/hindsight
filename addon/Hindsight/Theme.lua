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
T.bg        = { 0.047, 0.051, 0.071 }   -- #0C0D12: the mock-up's #0D0E14, one
                                        -- step darker so base-to-panel keeps its
                                        -- L* 4 step (harness_surfaces)
T.panel     = { 0.082, 0.090, 0.133 }   -- #151722
T.card      = { 0.110, 0.122, 0.180 }   -- #1C1F2E, raised
T.border    = { 0.165, 0.180, 0.259 }   -- #2A2E42, the 1 px hairline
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
    body     = 12,   -- rows and list items
    label    = 11,   -- captions, subtitle
    -- Floor raised: 9px and 10px were being used for text people
    -- actually need to read, between pulls, at whatever UI scale they
    -- run. Anything below `micro` is now reserved for numeric badges
    -- over icons, where the glyph is short and the context is obvious.
    micro    = 11,   -- section headers, column labels, captions
    tiny     = 10,   -- badges over icons only
    -- The area cards' headline. It was the literal 22 at its call site
    -- - the last hardcoded size on this screen - which is how it ended
    -- up bigger than anything else on the tab including the findings it
    -- is only meant to point at. Named, and reduced: the card says
    -- which tab to open, and the tab says what happened.
    card     = 18,   -- area card headline
    lead     = 22,   -- the lead card's one sentence (1.10.3)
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

-- weight is accepted and ignored: it maps to a bundled face when one is
-- available, and there is not one right now.
-- NOTE: `weight` is accepted for call-site readability only. Without
-- bundling a variable-weight font face there is no way to honour it, so
-- it is documented as decorative rather than silently pretending. If a
-- font is ever bundled, this is the one place to wire it up.
-- ---- the typeface ---------------------------------------------------
--
-- Every label in this addon renders in FRIZQT__.TTF, the game's default,
-- because that is what a FontString inherits and nothing ever asked for
-- anything else. It is a display face: wide, loosely tracked, with
-- almost no difference between its weights at 11px. On a panel whose
-- whole job is dense tabular reading, it is the single largest reason
-- the interface does not look like the design.
--
-- WoW will render any TrueType file inside the AddOns folder, so the
-- fix is a font file and a path - no API, no library. What follows is
-- the plumbing for that: every label asks for the custom face and
-- silently keeps the game font when there is none, which is the state
-- until someone drops the files in.
--
-- DROP-IN LOCATION (this is the whole contract):
--   Hindsight/media/Hindsight-Regular.ttf
--   Hindsight/media/Hindsight-Medium.ttf     (optional)
--   Hindsight/media/Hindsight-Semibold.ttf   (optional)
-- Any missing weight falls back to Regular; a missing Regular falls
-- back to the game font, and nothing breaks either way.
--
-- LICENSING IS THE REAL CONSTRAINT, not the code. The file ships inside
-- the addon, so it must be redistributable - the SIL Open Font License
-- covers Inter, Roboto, Source Sans and most of what the concept looks
-- like. A font lifted from a design tool almost certainly is not.
local FONT_DIR = "Interface\\AddOns\\Hindsight\\Media\\"

-- CANDIDATES, not one path.
--
-- The first version demanded Hindsight-Regular.ttf and expected three
-- files to be renamed by hand. What actually happens is that someone
-- extracts the Google Fonts zip into the folder and ends up with
-- Inter-VariableFont_opsz,wght.ttf and a static/ subfolder of eighteen
-- weights. The addon then kept the game font - correct behaviour, and
-- a terrible experience, because it looked like it had worked.
--
-- So each weight is a LIST, tried in order, covering what the download
-- actually contains. A renamed file still wins, because a deliberate
-- name should beat a guess.
--
-- The variable font is last on every list: FreeType renders it at its
-- default instance, so all three weights would come out identical.
-- Usable, but only when no static file is there.
local function fpaths(...)
    local out = {}
    for _, n in ipairs({ ... }) do out[#out + 1] = FONT_DIR .. n end
    return out
end
T.fontFiles = {
    regular = fpaths("Hindsight-Regular.ttf",
        "Inter_18pt-Regular.ttf", "static\\Inter_18pt-Regular.ttf",
        "Inter-Regular.ttf", "Inter-VariableFont_opsz,wght.ttf"),
    medium = fpaths("Hindsight-Medium.ttf",
        "Inter_18pt-Medium.ttf", "static\\Inter_18pt-Medium.ttf",
        "Inter-Medium.ttf", "Inter-VariableFont_opsz,wght.ttf"),
    semibold = fpaths("Hindsight-Semibold.ttf",
        "Inter_18pt-SemiBold.ttf", "static\\Inter_18pt-SemiBold.ttf",
        "Inter-SemiBold.ttf", "Inter-VariableFont_opsz,wght.ttf"),
}

-- Probed once, at load, by actually trying to render with each file.
-- SetFont returns false for a path that is not there, and asking the
-- question 40 times a redraw for a file that will never appear is
-- pointless - so ask once and remember.
local fontProbe = nil
local function CustomFont(weight)
    if fontProbe == nil then
        fontProbe = {}
        -- Guarded, because this runs before anything else asks for a
        -- label and a nil here would take every label with it. UIParent
        -- is always present on a live client and never in a harness,
        -- which is exactly the case a guard is for.
        local probe = UIParent and UIParent.CreateFontString
            and UIParent:CreateFontString(nil, "OVERLAY",
                "GameFontHighlightSmall")
        if not probe then
            T.customFont = false
            return nil
        end
        for name, list in pairs(T.fontFiles) do
            for _, file in ipairs(list) do
                local ok = pcall(probe.SetFont, probe, file, 12, "")
                -- pcall succeeding is not enough: SetFont returns false
                -- rather than raising when the file is missing.
                if ok and probe:GetFont() == file then
                    fontProbe[name] = file
                    break
                end
            end
        end
        probe:Hide()
        T.customFont = fontProbe.regular ~= nil
    end
    if not fontProbe.regular then return nil end
    return fontProbe[weight or "regular"] or fontProbe.regular
end
T.CustomFont = CustomFont

function T.Label(parent, size, colour, font, weight)
    local fs = parent:CreateFontString(nil, "OVERLAY",
        font or "GameFontHighlightSmall")
    fs:SetTextColor(unpack(colour or T.text))
    size = size or T.type.body
    local path, _, flags = fs:GetFont()
    -- The custom face when there is one, the inherited game font
    -- otherwise. `font` is still honoured for the number font, which
    -- exists to line digits up and should not be overridden by a
    -- proportional face.
    local want = (font == nil) and CustomFont(weight) or nil
    if want then
        local ok = pcall(fs.SetFont, fs, want, size, flags or "")
        if not ok or fs:GetFont() ~= want then want = nil end
    end
    if not want and path then
        pcall(fs.SetFont, fs, path, size, flags)
    end
    fs:SetJustifyH("LEFT")
    fs.__size = size
    return fs
end

-- Re-weight an existing label.
--
-- T.Label picks a weight when it builds the FontString, but a row's
-- labels are pooled and reused by whatever draws next, so weight has to
-- be settable after the fact. Only meaningful once a custom face is
-- installed: the game font has one weight, so this is a no-op there
-- rather than a lie.
function T.Weight(fs, weight)
    if not fs or not fs.GetFont then return fs end
    local want = CustomFont(weight)
    if not want then return fs end
    local _, size, flags = fs:GetFont()
    pcall(fs.SetFont, fs, want, size or fs.__size or T.type.body, flags or "")
    return fs
end

-- numbers get the mono-ish number font so columns line up
function T.Number(parent, size, colour)
    return T.Label(parent, size, colour, "NumberFontNormal", "medium")
end

function T.SectionHeader(parent, text)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(18)
    local tick = T.Fill(f, T.muted, 1, "ARTWORK")   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
    tick:SetPoint("LEFT", 0, 0)
    -- Taller tick: at 10px against an 18px header it read as a stray
    -- mark rather than a section marker.
    tick:SetSize(2, 12)
    -- HEADERS HAVE TO OUTRANK THE ROWS THEY INTRODUCE.
    --
    -- This was micro (11px) in text2, sitting above body rows at 12px
    -- in text - a section header both SMALLER and DIMMER than its own
    -- content, which is the hierarchy upside down. Nothing on the
    -- screen led, so every tab read as one undifferentiated list.
    --
    -- The size stays (row heights and the whole layout grid are built
    -- on it, and uppercase at 11px is a legitimate header register).
    -- The contrast does the work instead: full-strength text against
    -- text2 rows, which is the difference the eye actually uses to find
    -- structure when scanning.
    local fs = T.Label(f, T.type.micro, T.text, nil, "medium")
    fs:SetPoint("LEFT", 9, 0)
    fs:SetText(text)
    f.text = fs
    local rule = T.Fill(f, T.border, 0.7, "ARTWORK")
    rule:SetPoint("LEFT", fs, "RIGHT", 12, 0)
    rule:SetPoint("RIGHT", 0, 0)
    rule:SetHeight(1)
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
            GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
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
    local b = CreateFrame("Button", nil, parent)
    b.bg = T.Fill(b, T.panel, 1)
    b.bg:SetAllPoints()
    b.edges = T.Border(b, T.border, 1)
    b.txt = T.Label(b, T.type.label, T.action, nil, "semibold")
    b.txt:SetPoint("CENTER")
    b.txt:SetJustifyH("CENTER")
    b.SetLabel = function(s, t)
        s.txt:SetText(T.hex(T.action, t or ""))
        local tw = s.txt:GetStringWidth() or 0
        s:SetSize(math.max(52, math.ceil(tw) + 24), h or 24)
    end
    b:SetLabel(text)
    b:SetScript("OnEnter", function(s)
        s.bg:SetColorTexture(T.violet[1] * 0.25, T.violet[2] * 0.25,
            T.violet[3] * 0.45, 1)
    end)
    b:SetScript("OnLeave", function(s)
        s.bg:SetColorTexture(T.panel[1], T.panel[2], T.panel[3], 1)
    end)
    return b
end

-- ---- the count strip ---------------------------------------------------
-- "{k} of {N} players take it", drawn: N cells with k filled when N is
-- 30 or fewer, one two-tone bar above that. The text always draws
-- beside it; the strip never stands alone.
T.COUNT_CELLS_MAX = 30
function T.CountStrip(parent, k, n)
    local pool = SharedPool(parent, "strip")
    pool.used = pool.used + 1
    local st = pool[pool.used]
    if not st then
        st = CreateFrame("Frame", nil, parent)
        st.hsTag = "countstrip"
        st.cells = {}
        st.track = T.Fill(st, T.border, 1, "ARTWORK", 0)
        st.fill = T.Fill(st, T.blue, 1, "ARTWORK", 1)
        pool[pool.used] = st
    end
    k, n = tonumber(k) or 0, tonumber(n) or 0
    if k > n then k = n end
    for i = 1, #st.cells do st.cells[i]:Hide() end
    st.track:Hide(); st.fill:Hide()
    st.cellsShown = 0
    local cw, ch, gap = 7, 12, 2
    if n > 0 and n <= T.COUNT_CELLS_MAX then
        for i = 1, n do
            local c = st.cells[i]
            if not c then
                c = T.Fill(st, T.border, 1, "ARTWORK", 1)
                st.cells[i] = c
            end
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", st, "TOPLEFT", (i - 1) * (cw + gap), 0)
            c:SetSize(cw, ch)
            local col = (i <= k) and T.blue or T.border
            c:SetColorTexture(col[1], col[2], col[3], 1)
            c:Show()
        end
        st.cellsShown = n
        st:SetSize(n * (cw + gap) - gap, ch)
    else
        local w = 25 * (cw + gap) - gap
        st:SetSize(w, ch)
        st.track:ClearAllPoints()
        st.track:SetPoint("TOPLEFT", st, "TOPLEFT", 0, 0)
        st.track:SetSize(w, ch)
        st.track:Show()
        if n > 0 and k > 0 then
            st.fill:ClearAllPoints()
            st.fill:SetPoint("TOPLEFT", st, "TOPLEFT", 0, 0)
            st.fill:SetSize(w * k / n, ch)
            st.fill:Show()
        end
    end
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
T.LEAD_LABEL = "LOOK AT THIS FIRST"
function T.LeadCard(parent, o)
    local pool = SharedPool(parent, "lead")
    pool.used = pool.used + 1
    local card = pool[pool.used]
    local PADX, PADY = 16, 14
    if not card then
        card = CreateFrame("Frame", nil, parent)
        card.hsTag = "leadcard"
        card.bg = T.Fill(card, T.panel, 1)
        card.bg:SetAllPoints()
        card.edges = T.Border(card, T.border, 1)
        card.label = T.Label(card, T.type.micro, T.text2, nil, "semibold")
        card.label:SetPoint("TOPLEFT", card, "TOPLEFT", PADX, -PADY)
        card.sentence = T.Label(card, T.type.lead, T.text, nil, "semibold")
        card.sentence:SetJustifyH("LEFT")
        card.sentence:SetJustifyV("TOP")
        if card.sentence.SetWordWrap then card.sentence:SetWordWrap(true) end
        card.basis = T.Label(card, T.type.body, T.muted)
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
    card.label:SetText(T.hex(T.text2, o.label or T.LEAD_LABEL))
    local cur = PADY + 14 + 8
    card.sentence:ClearAllPoints()
    card.sentence:SetPoint("TOPLEFT", card, "TOPLEFT", PADX, -cur)
    card.sentence:SetWidth(inner)
    card.sentence:SetText(o.sentence or "")
    local sh = math.ceil(card.sentence:GetStringHeight() or 0)
    if sh < T.type.lead then sh = T.type.lead end
    cur = cur + sh + 10

    for i = 1, #card.rows do card.rows[i]:Hide() end
    card.rowsUsed = 0
    for i, rd in ipairs(o.rows or {}) do
        local r = card.rows[i]
        if not r then
            r = CreateFrame("Frame", nil, card)
            r:SetHeight(26)
            r.icon = r:CreateTexture(nil, "ARTWORK")
            r.icon:SetPoint("LEFT", r, "LEFT", 0, 0)
            r.icon:SetSize(20, 20)
            r.name = T.Label(r, 14, T.text, nil, "semibold")
            r.name:SetPoint("LEFT", r, "LEFT", 28, 0)
            r.name:SetWidth(170)
            if r.name.SetWordWrap then r.name:SetWordWrap(false) end
            r.text = T.Label(r, T.type.body, T.text2)
            card.rows[i] = r
        end
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", card, "TOPLEFT", PADX, -cur)
        r:SetWidth(inner)
        if rd.icon then r.icon:SetTexture(rd.icon); r.icon:Show() else r.icon:Hide() end
        r.name:SetText(rd.name or "")
        T.HideShared(r)
        local tx = 206
        r.strip = nil
        if rd.k and rd.n then
            local st = T.CountStrip(r, rd.k, rd.n)
            st:ClearAllPoints()
            st:SetPoint("LEFT", r, "LEFT", tx, 0)
            r.strip = st
            tx = tx + 223 + 12
        end
        r.text:ClearAllPoints()
        r.text:SetPoint("LEFT", r, "LEFT", tx, 0)
        r.text:SetText(T.hex(T.text2, rd.text or ""))
        r.spellID = rd.spellID
        r:Show()
        card.rowsUsed = i
        cur = cur + 26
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
        cur = cur + 24 + 4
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
T.FOLD_H = 44
function T.Fold(parent, o)
    local pool = SharedPool(parent, "fold")
    pool.used = pool.used + 1
    local fold = pool[pool.used]
    if not fold then
        fold = CreateFrame("Frame", nil, parent)
        fold.hsTag = "fold"
        fold.bg = T.Fill(fold, T.panel, 1)
        fold.bg:SetAllPoints()
        fold.edges = T.Border(fold, T.border, 1)
        fold.title = T.Label(fold, 13, T.text, nil, "semibold")
        fold.title:SetPoint("TOPLEFT", fold, "TOPLEFT", 14, -8)
        fold.detail = T.Label(fold, T.type.body, T.muted)
        fold.detail:SetPoint("TOPLEFT", fold, "TOPLEFT", 14, -25)
        if fold.detail.SetWordWrap then fold.detail:SetWordWrap(false) end
        fold.button = T.LinkButton(fold, "Show", 24)
        fold.button:SetPoint("RIGHT", fold, "RIGHT", -12, 0)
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
    fold.detail:SetWidth(w - 14 - 96)
    fold.detail:SetText(T.hex(T.muted, o.detail or ""))
    fold.button:SetLabel(open and "Hide" or "Show")
    fold.key, fold.count, fold.open, fold.onToggle = o.key, o.count, open, o.onToggle
    fold:Show()
    return fold, open, T.FOLD_H
end
