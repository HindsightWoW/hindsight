-- harness_font.lua
--
-- Every label uses the game's current label font, and follows it.
--
-- REWRITTEN in release 1, task 1. This harness used to pin the bundled
-- Inter font: candidate lists per weight, the renamed file first, the
-- variable font last, and the game font as a silent fallback. In game,
-- Inter never loaded (/hind fontcheck on the owner's client: SetFont
-- found each file and answered false), and every label kept the label
-- font of the moment it was made. The sidebar, built at load, read Friz
-- Quadrata; the content, built after ElvUI changed the label font, read
-- ElvUI's. The owner dropped Inter, so the Media folder, the probe and
-- the candidate lists are gone, and what this pins now is the rule that
-- replaced them:
--
--   1. no bundled font is asked for, and none ships;
--   2. every T.Label, sidebar and header included, takes the game's
--      current label font each time the window opens, at its own size;
--   3. T.Number keeps the number font, which exists to line digits up.
--
-- The stub (sweepstub.lua) gives each FontString its template's font as
-- it is now, so this harness changes the label font after load the way
-- a UI addon does (SWEEP.fonts), then opens the window.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local quiet = function() end

local function read(path)
    local f = io.open(path, "r")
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

print("1. no bundled font")
do
    local theme = code(read("Hindsight/Theme.lua"))
    check("Theme.lua names no font file", not theme:find("%.[tT][tT][fF]") and not theme:find("%.[oO][tT][fF]"))
    -- REWRITTEN in task 10: Media holds the addon's images now (T.Art), so
    -- the rule is the one this check was for: no FONT is asked for there.
    check("Theme.lua asks for no font under Media", not theme:find("Media[^\n]*%.[tToO][tT][fF]"))
    check("the custom-font code is gone", T.CustomFont == nil and T.fontFiles == nil and T.Weight == nil
        and T.FontCheck == nil and T.customFont == nil)
    check("no /hind fontcheck", not code(read("Hindsight/Core.lua")):find('"fontcheck"', 1, true))
    check("no Media folder ships", read("Hindsight/Media/OFL.txt") == nil and read("Hindsight/Media/README.txt") == nil
        and read("Hindsight/Media/Inter-VariableFont_opsz,wght.ttf") == nil)
end

-- the FontStrings T.Label and T.Number made: each had a font set on it
local function labels()
    local out = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__fontPath then out[#out + 1] = w end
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

local FRIZ = "Fonts\\FRIZQT__.TTF"
local TOXI = "Interface\\AddOns\\ElvUI_ToxiUI\\Media\\Fonts\\ToxiUI.ttf"
local EXPR = "Fonts\\ARIALN.TTF"
local NUMF = "Fonts\\NUMBERFONT_TEST.TTF"

print("2. at load, every label has the game's label font")
if NS.Frame then NS.Frame:Hide() end
do
    local lab = split(labels())
    local bad = 0
    for _, w in ipairs(lab) do if w:GetFont() ~= FRIZ then bad = bad + 1 end end
    check("labels were made (fixture sanity)", #lab >= 20, #lab)
    check("each reads the label font", bad == 0, bad)
end

print("3. the game font changes after load; opening the window follows it")
S.fonts.NumberFontNormal = NUMF
local num = T.Number(NS.Frame, 14, T.text)         -- made under the number font
S.fonts.GameFontHighlightSmall = TOXI              -- a UI addon changes the label font
do
    local lab, nums = split(labels())
    local still = 0
    for _, w in ipairs(lab) do if w:GetFont() == FRIZ then still = still + 1 end end
    check("before opening, the labels still read the old font (fixture sanity)", still == #lab, still)
    local sizes = {}
    for _, w in ipairs(lab) do sizes[w] = select(2, w:GetFont()) end
    local numFonts = {}
    for _, w in ipairs(nums) do numFonts[w] = w:GetFont() end

    print = quiet; NS.Toggle(); print = P.realPrint
    check("the window is open", NS.Frame:IsShown())

    local follow, kept, titles = 0, 0, 0
    for _, w in ipairs(lab) do
        local path, size = w:GetFont()
        if path == TOXI then follow = follow + 1 end
        if size == sizes[w] then kept = kept + 1 end
        if w.__template == "GameFontNormalHuge" or w.__template == "GameFontNormalLarge" then
            titles = titles + ((path == TOXI) and 1 or 0)
        end
    end
    check("every existing label follows the new label font", follow == #lab, follow .. " of " .. #lab)
    check("each keeps its own size", kept == #lab, kept .. " of " .. #lab)
    check("the sidebar title and the header's larger labels follow too", titles >= 2, titles)
    local numsKept = 0
    for _, w in ipairs(nums) do if w:GetFont() == numFonts[w] then numsKept = numsKept + 1 end end
    check("T.Number labels keep the number font", numsKept == #nums and num:GetFont() == NUMF,
        numsKept .. " of " .. #nums .. ", " .. tostring(num:GetFont()))

    -- labels drawn after opening are made under the new font
    for _, tab in ipairs({ "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }) do P.draw(tab) end
    local lab2 = split(labels())
    local late = 0
    for _, w in ipairs(lab2) do if w:GetFont() ~= TOXI then late = late + 1 end end
    check("every label on every tab reads it after drawing", late == 0, late)
end

print("4. it is re-read each time the window opens")
do
    print = quiet; NS.Toggle(); print = P.realPrint            -- close
    check("the window is closed", not NS.Frame:IsShown())
    S.fonts.GameFontHighlightSmall = EXPR
    print = quiet; NS.Toggle(); print = P.realPrint            -- open again
    local lab = split(labels())
    local bad = 0
    for _, w in ipairs(lab) do if w:GetFont() ~= EXPR then bad = bad + 1 end end
    check("every label follows the second change", bad == 0, bad .. " of " .. #lab)
    check("T.Number still keeps the number font", num:GetFont() == NUMF, num:GetFont())
end

print("5. a label font that can't be read changes nothing")
do
    local lab = split(labels())
    local real = T.LabelFont
    T.LabelFont = function() return nil end
    check("T.ApplyLabelFont touches nothing", T.ApplyLabelFont() == 0)
    local fresh = T.Label(NS.Frame, 12, T.text)
    check("a new label still draws, in the font it inherited", fresh ~= nil and fresh:GetFont() == EXPR,
        fresh and fresh:GetFont())
    T.LabelFont = real
    local bad = 0
    for _, w in ipairs(lab) do if w:GetFont() ~= EXPR then bad = bad + 1 end end
    check("the labels are as they were", bad == 0, bad)
end

P.done("harness_font")
