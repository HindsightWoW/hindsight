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
--   4. REWRITTEN 10d. The client is asked whether the file ships
--      (C_UIFileAsset.IsKnownFile), not whether it has been read: SetFont
--      answers false for a good file not read yet (in game, Dec 20: known
--      true, SetFont false, drawn in Outfit). A known file is used; one
--      faint letter a weight makes the client read the files at load, and
--      the open window is drawn again when they arrive (T.WarmFonts: four
--      looks, then done). A file not known keeps the label font; a client
--      without IsKnownFile is asked the old way, with SetFont;
--   5. T.Number keeps the number font, which exists to line digits up.
--
-- The stub (sweepstub.lua) gives each FontString its template's font as
-- it is now (SWEEP.fonts), answers false for Media fonts while
-- SWEEP_FONT_FALSE says so, knows a Media file that is on disk unless
-- SWEEP_FONT_UNKNOWN, has no IsKnownFile while SWEEP_OLD_CLIENT, and this
-- harness sets GetLocale.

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

-- the boxes holding a build code, in Deep dive (NS.LoadoutBox) and Quick
-- Wins, drawn on the damage example: each box's font (10d)
local function codeBoxes()
    local out, realView = {}, HindsightCharDB.view
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    for _, view in ipairs({ "deep", "focus" }) do
        HindsightCharDB.view = view
        P.draw("BUILD")
        for _, w in ipairs(S.widgets) do
            if w.__kind == "EditBox" and w.__shown and (w.__text or "") ~= "" and w.__parent and w.__parent.__shown then
                out[#out + 1] = { view = view, font = (w:GetFont()) }
            end
        end
    end
    HindsightCharDB.view = realView
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
    return out
end
local function boxesRead(want)
    local b, views, good = codeBoxes(), {}, 0
    for _, x in ipairs(b) do views[x.view] = true; if want(x.font) then good = good + 1 end end
    -- UPDATED task 12c (owner's brief, Dec 22): Quick Wins shows its talents
    -- as one strip and no longer holds the build code; Deep dive does
    return views.deep and not views.focus and good == #b, good .. " of " .. #b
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
    local okB, gotB = boxesRead(function(p) return p == OUTFIT.regular end)
    check("the build code, in Deep dive (Quick Wins has none), reads Outfit", okB, gotB)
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
    if loc == "ruRU" then
        S.fonts.GameFontHighlightSmall = TOXI
        local okB, gotB = boxesRead(function(p) return p == TOXI end)
        check(loc .. ": the build code reads the label font, in Deep dive", okB, gotB)
    end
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

print("5. a Latin client that can't use the files: the label font")
rawset(_G, "GetLocale", function() return "enUS" end)
do
    -- REWRITTEN 10d: the client is asked whether the file ships
    -- (C_UIFileAsset.IsKnownFile), not whether it has been read yet
    SWEEP_FONT_UNKNOWN = true
    S.fonts.GameFontHighlightSmall = TOXI
    open()
    local lab = split(labels())
    check("a file the client doesn't know: the own font is not used", T.CanUseOwnFont() == false)
    check("... every label reads the label font", count(lab, function(p) return p == TOXI end) == #lab,
        count(lab, function(p) return p == TOXI end) .. " of " .. #lab)
    SWEEP_FONT_UNKNOWN = nil
    -- an old client, without IsKnownFile, is asked the old way: SetFont
    SWEEP_OLD_CLIENT, SWEEP_FONT_FALSE = true, true
    open()
    lab = split(labels())
    check("an old client whose SetFont says no: the label font", T.CanUseOwnFont() == false
        and count(lab, function(p) return p == TOXI end) == #lab)
    SWEEP_FONT_FALSE = nil
    open()
    check("an old client whose SetFont says yes: Outfit", T.CanUseOwnFont() == true
        and count(split(labels()), isOutfit) == #lab)
    SWEEP_OLD_CLIENT = nil
end

print("6. the file is known and not read yet: Outfit, and a redraw when it arrives")
-- A fresh Theme.lua for each case: T.WarmFonts runs once a session, and
-- the addon's already ran when it loaded.
local function fresh(shown)
    local ns = { refreshed = 0 }
    ns.Frame = { IsShown = function() return shown end }
    ns.Refresh = function() ns.refreshed = ns.refreshed + 1 end
    local chunk = assert(loadfile("Hindsight/Theme.lua"))
    chunk("Hindsight", ns)
    return ns, ns.T
end
-- T.WarmFonts' looks in the list; the 0.1 s redraw after a SetFont that
-- answered false (section 7) apart, in .retry
local function withTimers(fn)
    local timers, realAfter = { retry = {} }, C_Timer.After
    C_Timer.After = function(s, f)
        if s == 0.1 then timers.retry[#timers.retry + 1] = { s = s, fn = f }
        else timers[#timers + 1] = { s = s, fn = f } end
    end
    local ok, err = pcall(fn, timers)
    C_Timer.After = realAfter
    if not ok then check("no error", false, err) end
    return timers
end
local function warmersOf()
    local out = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__parent == UIParent and w.__alpha == 0.02 then out[#out + 1] = w end
    end
    return out
end
do
    -- Dec 20 in game: IsKnownFile true, SetFont false, and drawn in Outfit
    SWEEP_FONT_FALSE = true
    S.fonts.GameFontHighlightSmall = TOXI
    local ns, T2, lab
    local before = #warmersOf()
    local timers = withTimers(function()
        ns, T2 = fresh(true)
        check("known, SetFont false: the own font is used", T2.CanUseOwnFont() == true)
        lab = { T2.Label(UIParent, 14, T2.text), T2.Label(UIParent, 18, T2.text, nil, "semibold") }
        T2.WarmFonts()
    end)
    local warm = warmersOf()
    check("one faint letter a weight, to make the client read the files", #warm - before == 3, #warm - before)
    local shown = 0
    for i = before + 1, #warm do if warm[i].__shown and warm[i].__text == "a" then shown = shown + 1 end end
    check("... each on screen, with its letter", shown == 3, shown)
    check("looked at four times: 0.2, 1, 3 and 8 seconds", #timers == 4 and timers[1].s == 0.2 and timers[2].s == 1
        and timers[3].s == 3 and timers[4].s == 8, #timers)
    timers[1].fn()
    check("not read yet: no redraw", ns.refreshed == 0, ns.refreshed)
    SWEEP_FONT_FALSE = nil                                  -- the files arrive
    timers[2].fn()
    check("they arrive: the open window is drawn again, once", ns.refreshed == 1, ns.refreshed)
    check("... and the labels read Outfit, in their weights", lab[1]:GetFont() == OUTFIT.regular
        and lab[2]:GetFont() == OUTFIT.semibold, tostring(lab[1]:GetFont()))
    timers[3].fn(); timers[4].fn()
    check("the later looks draw nothing more", ns.refreshed == 1, ns.refreshed)
    local hidden = 0
    for i = before + 1, #warm do if not warm[i].__shown then hidden = hidden + 1 end end
    check("the last look takes the letters away", hidden == 3, hidden)
    local again = withTimers(function() T2.WarmFonts(); T2.WarmFonts() end)
    check("no endless timers: asked again, nothing is scheduled", #again == 0, #again)
end
do
    -- the files never arrive: the last look draws again anyway, once
    SWEEP_FONT_FALSE = true
    local ns, T2
    local timers = withTimers(function() ns, T2 = fresh(true); T2.WarmFonts() end)
    for _, t in ipairs(timers) do t.fn() end
    check("never read: one redraw, at the last look", ns.refreshed == 1 and #timers == 4, ns.refreshed)
    SWEEP_FONT_FALSE = nil
    -- a closed window is not drawn; its labels still move
    SWEEP_FONT_FALSE = true
    local lab
    timers = withTimers(function()
        ns, T2 = fresh(false); lab = T2.Label(UIParent, 14, T2.text); T2.WarmFonts()
    end)
    SWEEP_FONT_FALSE = nil
    timers[1].fn()
    check("a closed window: not drawn, its labels move to Outfit", ns.refreshed == 0 and lab:GetFont() == OUTFIT.regular,
        ns.refreshed .. " / " .. tostring(lab:GetFont()))
end
do
    -- the cases that keep the label font, with no error and no timer
    local function case(name, setup, undo)
        local ns, T2, ok
        local timers = withTimers(function()
            setup()
            ns, T2 = fresh(true)
            ok = T2.CanUseOwnFont() == false
            T2.WarmFonts()
        end)
        undo()
        check(name .. ": the label font, no timer", ok and #timers == 0, #timers)
    end
    case("a file the client doesn't know", function() SWEEP_FONT_UNKNOWN = true end, function() SWEEP_FONT_UNKNOWN = nil end)
    local realAsset = C_UIFileAsset
    case("IsKnownFile errors", function()
        rawset(_G, "C_UIFileAsset", { IsKnownFile = function() error("no") end })
    end, function() rawset(_G, "C_UIFileAsset", realAsset) end)
    case("a Russian client, the file known", function() rawset(_G, "GetLocale", function() return "ruRU" end) end,
        function() rawset(_G, "GetLocale", function() return "enUS" end) end)
    case("no C_UIFileAsset and SetFont says no", function() rawset(_G, "C_UIFileAsset", false); SWEEP_FONT_FALSE = true end,
        function() rawset(_G, "C_UIFileAsset", realAsset); SWEEP_FONT_FALSE = nil end)
end
do
    -- a file missing from Media: a fresh Theme told to use one
    local ns, T2
    local timers = withTimers(function()
        ns, T2 = fresh(true)
        T2.FONTS.medium = "Outfit-Missing.ttf"
        T2.WarmFonts()
    end)
    check("a file missing from Media: the label font, no timer", T2.CanUseOwnFont() == false and #timers == 0, #timers)
    -- no C_Timer at all: Outfit is still used, nothing is scheduled
    local realTimer = C_Timer
    rawset(_G, "C_Timer", false)
    local okNT, errNT = pcall(function()
        local _, T3 = fresh(true)
        return T3.CanUseOwnFont() == true and (T3.WarmFonts() or true)
    end)
    rawset(_G, "C_Timer", realTimer)
    check("no C_Timer: no error", okNT and errNT == true, errNT)
end

print("7. SetFont says no: the open window is drawn again, 0.1 s later, 5 tries at most")
-- owner's screenshots: on the first open after login the fix card's label
-- read "FOR NEX...": measured in the font the label inherited
do
    SWEEP_FONT_FALSE = true
    local ns, T2, labs = nil, nil, {}
    local timers = withTimers(function()
        ns, T2 = fresh(true)
        for i = 1, 3 do labs[i] = T2.Label(UIParent, 14, T2.text) end
    end)
    check("three labels not ready: one redraw queued, at 0.1 s", #timers.retry == 1 and timers.retry[1].s == 0.1,
        #timers.retry)
    local fired, more = 0, 0
    local function fire()
        local nxt = withTimers(function() timers.retry[1].fn() end)
        fired = fired + 1
        timers.retry = nxt.retry
        return #nxt.retry
    end
    more = fire()
    check("still not ready: drawn again, and asked again", ns.refreshed == 1 and more == 1, ns.refreshed .. "/" .. more)
    local realCombat = rawget(_G, "InCombatLockdown")
    rawset(_G, "InCombatLockdown", function() return true end)
    local before = ns.refreshed
    more = fire()
    check("in combat: not drawn, the try counted", ns.refreshed == before and more == 0 and T2.fontRetry.tries == 2,
        ns.refreshed .. "/" .. T2.fontRetry.tries)
    rawset(_G, "InCombatLockdown", realCombat)
    -- out of combat, the next label asks again; three more tries, then none
    local q = withTimers(function() T2.Label(UIParent, 14, T2.text); T2.Label(UIParent, 14, T2.text) end)
    check("two more labels not ready: one redraw queued", #q.retry == 1, #q.retry)
    timers.retry = q.retry
    local n = 0
    while #timers.retry > 0 and n < 20 do fire(); n = n + 1 end
    check("at most 5 tries, then no more timers", T2.fontRetry.tries == 5 and #timers.retry == 0 and n <= 3,
        T2.fontRetry.tries .. " tries, " .. n .. " fired")
    -- the files are ready: a round where every label takes Outfit
    SWEEP_FONT_FALSE = nil
    T2.fontRetry.tries = 4
    q = withTimers(function()
        SWEEP_FONT_FALSE = 1                         -- one more label not ready
        T2.Label(UIParent, 14, T2.text)
    end)
    timers.retry = q.retry
    before = ns.refreshed
    more = fire()
    check("ready: drawn again, every label in Outfit, nothing more queued", ns.refreshed == before + 1 and more == 0
        and labs[1]:GetFont() == OUTFIT.regular, tostring(labs[1]:GetFont()))
    check("... and the tries are given back for a tab drawn later", T2.fontRetry.tries == 0, T2.fontRetry.tries)
    SWEEP_FONT_FALSE = true
    q = withTimers(function() T2.Label(UIParent, 14, T2.text) end)
    check("a tab drawn for the first time, its labels not ready: asked again", #q.retry == 1, #q.retry)
    SWEEP_FONT_FALSE = nil
    -- the label font: never asks
    local q2 = withTimers(function()
        rawset(_G, "GetLocale", function() return "ruRU" end)
        local _, T3 = fresh(true); T3.Label(UIParent, 14, T3.text)
        rawset(_G, "GetLocale", function() return "enUS" end)
    end)
    check("the label font: no redraw queued", #q2.retry == 0, #q2.retry)
end

print("8. a pill or a button is never narrower than its text could draw")
do
    -- widths measured with the real Outfit SemiBold file (pillow), at the
    -- size each is drawn: pills 12 px, buttons 15 px
    local real = { { "FOR NEXT PULL", 12, 93 }, { "ON TRACK", 12, 63 }, { "FIXED", 12, 35 }, { "LAST PULL", 12, 64 },
        { "TOP CAUSE", 12, 70 }, { "FOR NEXT KEY", 12, 86 }, { "WORTH A LOOK", 12, 95 }, { "DEATHS", 12, 50 },
        { "Open Talents", 15, 98 }, { "Open Quick Wins", 15, 124 }, { "Open Stay Alive", 15, 116 },
        { "See an example", 15, 113 }, { "Open Casting", 15, 99 }, { "Deep dive", 15, 74 }, { "Focus", 15, 43 } }
    local short = {}
    for _, r in ipairs(real) do
        if T.SafeWidth(r[1], r[2]) < r[3] then short[#short + 1] = r[1] .. " " .. T.SafeWidth(r[1], r[2]) end
    end
    check("the safe estimate is as wide as Outfit draws each label", #short == 0, short[1])
    -- a label measured in the font it inherited (SetFont said no): narrow
    local tag = T.Tag(NS.Frame)
    tag.txt.GetStringWidth = function() return 40 end
    local w = tag:Set("FOR NEXT PULL", T.gold, T.look.tileAmber)
    check("a pill measured too narrow still holds 'FOR NEXT PULL' and its padding", w >= 93 + 24, w)
    local b = T.RoundButton(NS.Frame, 46, "plain")
    b.txt.GetStringWidth = function() return 30 end
    local bw = b:Set("Open Quick Wins")
    check("a button measured too narrow still holds 'Open Quick Wins'", b.textW >= 124 and bw >= 124 + 40, bw)
    check("colour codes don't count as letters", T.SafeWidth(T.hex(T.gold, "FIXED"), 12) == T.SafeWidth("FIXED", 12))
end

P.done("harness_font")
