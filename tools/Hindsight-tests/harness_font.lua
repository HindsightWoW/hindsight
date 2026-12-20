-- harness_font.lua
--
-- Which font every label uses, and when.
--
-- REWRITTEN in task 10c. Release 1, task 1 dropped the bundled Inter font
-- (it never loaded: SetFont answered false) and pinned the rule that
-- replaced it: no font ships, and every label follows the game's current
-- label font. The look (docs/coach/look/LOOK.md, "The font") brings a font
-- back, Outfit, in three weights, with what was learnt from Inter built in:
--
--   1. Outfit ships in Media/ with its licence, and nothing else does;
--   2. on a Latin client that can load the files, every T.Label reads
--      Outfit in its own weight, at its own size, and stays on it when a
--      UI addon changes the game's label font;
--   3. on a Russian, Korean or Chinese client, or one that can't load the
--      files, every T.Label reads the game's current label font and
--      follows it each time the window opens, as release 1 pinned;
--   4. the client answers false the first time a file is asked for and
--      loads it because it was asked: the window asks again (T.WarmFonts),
--      and when the answer turns yes every label moves to Outfit;
--   5. T.Number keeps the number font, which exists to line digits up.
--
-- The stub (sweepstub.lua) gives each FontString its template's font as
-- it is now (SWEEP.fonts), answers false for Media fonts while
-- SWEEP_FONT_FALSE says so, and this harness sets GetLocale.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local quiet = function() end

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a"); f:close(); return s
end
local function code(src)                 -- comments are not code
    local out = {}
    for line in ((src or "") .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        out[#out + 1] = cut and line:sub(1, cut - 1) or line
    end
    return table.concat(out, "\n")
end

local MEDIA = "Interface\\AddOns\\Hindsight\\Media\\"
local OUTFIT = { regular = MEDIA .. "Outfit-Regular.ttf", medium = MEDIA .. "Outfit-Medium.ttf",
    semibold = MEDIA .. "Outfit-SemiBold.ttf" }
local FRIZ = "Fonts\\FRIZQT__.TTF"
local TOXI = "Interface\\AddOns\\ElvUI_ToxiUI\\Media\\Fonts\\ToxiUI.ttf"
local EXPR = "Fonts\\ARIALN.TTF"
local NUMF = "Fonts\\NUMBERFONT_TEST.TTF"
local function isOutfit(p) return p == OUTFIT.regular or p == OUTFIT.medium or p == OUTFIT.semibold end

print("1. Outfit ships, with its licence, and nothing else")
do
    for _, f in ipairs({ "Outfit-Regular.ttf", "Outfit-Medium.ttf", "Outfit-SemiBold.ttf" }) do
        local b = read("Hindsight/Media/" .. f)
        -- a TrueType file starts 00 01 00 00
        check(f .. " ships, a TrueType file", b ~= nil and #b > 10000 and b:sub(1, 4) == "\0\1\0\0", b and #b)
    end
    local ofl = read("Hindsight/Media/Outfit-OFL.txt")
    check("Outfit-OFL.txt ships: the SIL Open Font License", ofl ~= nil and ofl:find("SIL OPEN FONT LICENSE", 1, true) ~= nil
        and ofl:find("Outfit", 1, true) ~= nil)
    check("T.FONTS names the three files, one a weight", T.FONTS and T.FONTS.regular == "Outfit-Regular.ttf"
        and T.FONTS.medium == "Outfit-Medium.ttf" and T.FONTS.semibold == "Outfit-SemiBold.ttf")
    local n = 0
    for _ in pairs(T.FONTS or {}) do n = n + 1 end
    check("and no other", n == 3, n)
    local theme = code(read("Hindsight/Theme.lua"))
    check("Theme.lua names no font file but through T.FONTS",
        select(2, theme:gsub("%.[tT][tT][fF]", "")) == 3 and not theme:find("%.[oO][tT][fF]"))
    check("Inter is gone", read("Hindsight/Media/OFL.txt") == nil and read("Hindsight/Media/README.txt") == nil
        and read("Hindsight/Media/Inter-VariableFont_opsz,wght.ttf") == nil)
    check("the old custom-font code is gone", T.CustomFont == nil and T.fontFiles == nil and T.Weight == nil
        and T.FontCheck == nil and T.customFont == nil)
    check("no /hind fontcheck", not code(read("Hindsight/Core.lua")):find('"fontcheck"', 1, true))
end

-- the FontStrings T.Label and T.Number made (the probes on UIParent aside)
local function labels()
    local out = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__fontPath and w.__parent ~= UIParent then out[#out + 1] = w end
    end
    return out
end
local function split(list)
    local lab, num = {}, {}
    for _, w in ipairs(list) do
        if w.__template == "NumberFontNormal" then num[#num + 1] = w else lab[#lab + 1] = w end
    end
    return lab, num
end
local function count(lab, want)
    local n = 0
    for _, w in ipairs(lab) do if want(w:GetFont(), w) then n = n + 1 end end
    return n
end
local function open()
    if NS.Frame:IsShown() then print = quiet; NS.Toggle(); print = P.realPrint end
    print = quiet; NS.Toggle(); print = P.realPrint
end

print("2. a Latin client: every label reads Outfit, in its weight, at its size")
if NS.Frame then NS.Frame:Hide() end
do
    check("the client is Latin (fixture sanity)", (GetLocale and GetLocale() or "enUS") == "enUS")
    check("the files load", T.CanUseOwnFont() == true)
    local lab = split(labels())
    check("labels were made (fixture sanity)", #lab >= 20, #lab)
    check("each reads Outfit", count(lab, isOutfit) == #lab, count(lab, isOutfit) .. " of " .. #lab)
    check("each in its own weight", count(lab, function(p, w) return p == OUTFIT[w.__weight] end) == #lab)
    check("each at its own size", count(lab, function(_, w) return w.__fontSize == w.__size end) == #lab)
    local r, m, s = T.Label(NS.Frame, 14, T.text), T.Label(NS.Frame, 14, T.text, nil, "medium"),
        T.Label(NS.Frame, 18, T.text, nil, "semibold")
    check("regular by default, medium and semibold when asked", r:GetFont() == OUTFIT.regular
        and m:GetFont() == OUTFIT.medium and s:GetFont() == OUTFIT.semibold)
    check("an unknown weight is regular", T.Label(NS.Frame, 12, T.text, nil, "black"):GetFont() == OUTFIT.regular)
    local mark
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__template == "GameFontNormalHuge" and P.plain(w.__text or "") == "Hindsight" then
            mark = w
        end
    end
    check("the wordmark is semibold", mark and mark:GetFont() == OUTFIT.semibold, mark and mark:GetFont())
end

print("3. a UI addon changes the game's label font: Outfit stays")
S.fonts.NumberFontNormal = NUMF
local num = T.Number(NS.Frame, 14, T.text)         -- made under the number font
S.fonts.GameFontHighlightSmall = TOXI
do
    open()
    check("the window is open", NS.Frame:IsShown())
    for _, tab in ipairs({ "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }) do P.draw(tab) end
    local lab, nums = split(labels())
    check("every label on every tab still reads Outfit", count(lab, isOutfit) == #lab, count(lab, isOutfit) .. " of " .. #lab)
    check("T.Number keeps the number font", num:GetFont() == NUMF and count(nums, function(p) return not isOutfit(p) end) == #nums)
    check("T.TextWidth trusts the measure in Outfit: 2 px spare", T.TextWidth({ GetStringWidth = function() return 100 end },
        "abc", 14) == 102)
end

print("4. a Russian, Korean or Chinese client: the game's label font, and it follows")
for _, loc in ipairs({ "ruRU", "koKR", "zhCN", "zhTW" }) do
    rawset(_G, "GetLocale", function() return loc end)
    S.fonts.GameFontHighlightSmall = TOXI
    open()
    check(loc .. ": the own font is not used", T.CanUseOwnFont() == false)
    local lab = split(labels())
    local titles = 0
    for _, w in ipairs(lab) do
        if (w.__template == "GameFontNormalHuge" or w.__template == "GameFontNormalLarge") and w:GetFont() == TOXI then
            titles = titles + 1
        end
    end
    check(loc .. ": every label reads the label font", count(lab, function(p) return p == TOXI end) == #lab,
        count(lab, function(p) return p == TOXI end) .. " of " .. #lab)
    check(loc .. ": each at its own size", count(lab, function(_, w) return w.__fontSize == w.__size end) == #lab)
    check(loc .. ": the wordmark and the header's larger labels too", titles >= 2, titles)
    check(loc .. ": T.Number keeps the number font", num:GetFont() == NUMF)
    check(loc .. ": T.TextWidth keeps its spare, 0.6 em a letter",
        T.TextWidth({ GetStringWidth = function() return 10 end }, "abcdefghij", 20) == 120)
end
do
    -- drawn after opening, and the next change of label font
    for _, tab in ipairs({ "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }) do P.draw(tab) end
    local lab = split(labels())
    check("every label on every tab reads it after drawing", count(lab, function(p) return p == TOXI end) == #lab)
    S.fonts.GameFontHighlightSmall = EXPR
    open()
    lab = split(labels())
    check("every label follows the next change when the window opens", count(lab, function(p) return p == EXPR end) == #lab,
        count(lab, function(p) return p == EXPR end) .. " of " .. #lab)
    -- a label font that can't be read changes nothing
    local real = T.LabelFont
    T.LabelFont = function() return nil end
    T.ApplyLabelFont()
    local fresh = T.Label(NS.Frame, 12, T.text)
    check("an unreadable label font: a new label draws in the font it inherited", fresh:GetFont() == EXPR, fresh:GetFont())
    T.LabelFont = real
    check("... and the labels are as they were", count(lab, function(p) return p == EXPR end) == #lab)
end

print("5. a Latin client that can't load the files: the label font")
rawset(_G, "GetLocale", function() return "enUS" end)
do
    SWEEP_FONT_FALSE = true
    S.fonts.GameFontHighlightSmall = TOXI
    open()
    local lab = split(labels())
    check("the own font is not used", T.CanUseOwnFont() == false)
    check("every label reads the label font", count(lab, function(p) return p == TOXI end) == #lab,
        count(lab, function(p) return p == TOXI end) .. " of " .. #lab)
    SWEEP_FONT_FALSE = nil
end

print("6. the first answer is no; the window asks again, and moves to Outfit")
do
    local timers = {}
    local realAfter = C_Timer.After
    C_Timer.After = function(s, fn) timers[#timers + 1] = { s = s, fn = fn } end
    local refreshed = 0
    local realRefresh = NS.Refresh
    NS.Refresh = function(...) refreshed = refreshed + 1; return realRefresh(...) end
    SWEEP_FONT_FALSE = 1                            -- only the first ask fails
    S.fonts.GameFontHighlightSmall = TOXI
    open()                                          -- ApplyLabelFont, then WarmFonts
    local lab = split(labels())
    check("first: no, so the label font for now", count(lab, function(p) return p == TOXI end) == #lab)
    check("asks again: 0.1, 0.5 and 2 seconds", #timers == 3 and timers[1].s == 0.1 and timers[2].s == 0.5
        and timers[3].s == 2, #timers)
    refreshed = 0
    timers[1].fn()
    lab = split(labels())
    check("the second ask: yes, every label reads Outfit", count(lab, isOutfit) == #lab, count(lab, isOutfit) .. " of " .. #lab)
    check("... in its own weight", count(lab, function(p, w) return p == OUTFIT[w.__weight] end) == #lab)
    check("... and the open window redraws once", refreshed == 1, refreshed)
    refreshed = 0
    timers[2].fn(); timers[3].fn()
    check("the later asks do nothing once it is yes", refreshed == 0 and count(split(labels()), isOutfit) == #lab, refreshed)
    -- loaded at once: nothing to ask again
    timers = {}
    T.ApplyLabelFont()
    T.WarmFonts()
    check("when the files load at once, no ask is scheduled", #timers == 0, #timers)
    C_Timer.After, NS.Refresh = realAfter, realRefresh
    SWEEP_FONT_FALSE = nil
end

P.done("harness_font")
