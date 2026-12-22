-- harness_art.lua
--
-- The addon's art (release 1, task 10; SPEC-2.0, "Art"), from Media/:
--
--   - every file the code names is in Media/, at a power-of-two size
--   - logo-64.png: the minimap button and the window title
--   - addon-icon-64.tga: the addon list, through the toc's IconTexture
--   - the white icons, tinted from the palette: target = Coach Summary,
--     bolt = Quick Wins, shield = Stay Alive, gear = Settings. REWRITTEN in
--     task 10c (LOOK.md): each sits on a 28 px tile, lit in its tab's own
--     colour (amber, blue, coral, grey) on the active tab, muted on a grey
--     tile on the rest. It was violet on the active tab, which the look
--     replaced.
--   - card-light.png over the main fix card, behind its text
--   - first-run.png on the first-run screen, 2:1, straight on the
--     window's background, above the sentence and the button
--
-- harness_art_missing.lua loads the same addon with every image failing.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end

-- ---- the files ----------------------------------------------------------
local function bytes(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local b = f:read("*a"); f:close(); return b
end
local function u32(b, i) return ((b:byte(i) * 256 + b:byte(i + 1)) * 256 + b:byte(i + 2)) * 256 + b:byte(i + 3) end
local function u16le(b, i) return b:byte(i) + b:byte(i + 1) * 256 end
local function size(path)
    local b = bytes(path)
    if not b then return nil end
    if path:find("%.png$") and b:sub(2, 4) == "PNG" then return u32(b, 17), u32(b, 21) end
    if path:find("%.tga$") then return u16le(b, 13), u16le(b, 15) end
    return nil
end
local function pow2n(n)
    if not n or n < 1 then return false end
    while n > 1 do if n % 2 ~= 0 then return false end n = n / 2 end
    return true
end

print("1. every file the code names is in Media, at a power-of-two size")
local named = {}
for _, f in pairs(T.ART) do named[#named + 1] = f end
named[#named + 1] = "addon-icon-64.tga"
table.sort(named)
for _, f in ipairs(named) do
    local w, h = size("Hindsight/Media/" .. f)
    check(f .. ": there, " .. tostring(w) .. " x " .. tostring(h), w and pow2n(w) and pow2n(h), w)
end
local fw, fh = size("Hindsight/Media/first-run.png")
check("first-run.png is 2:1", fw and fw == 2 * fh)
check("T.MEDIA is the addon's own Media folder", T.MEDIA == "Interface\\AddOns\\Hindsight\\Media\\", T.MEDIA)
local function path(name) return T.MEDIA .. T.ART[name] end

print("2. the logo and the addon list icon")
local toc = bytes("Hindsight/Hindsight.toc") or ""
check("toc: IconTexture is Media's addon-icon-64",
    toc:find("## IconTexture: Interface\\AddOns\\Hindsight\\Media\\addon-icon-64\r\n", 1, true) ~= nil)
check("toc: CRLF kept", toc:find("\r\n", 1, true) and not toc:find("[^\r]\n"))
local mm = rawget(_G, "HindsightMinimapButton")
check("minimap button: the logo", mm and mm.logo and mm.logo:GetTexture() == path("logo"), mm and mm.logo and mm.logo:GetTexture())
-- owner, Dec 21: the old ring and bars showed through the logo
local function oldShown()
    local n = 0
    for _, w in ipairs(S.widgets) do
        if w.__kind == "Texture" and w.__parent == mm and w ~= mm.logo and w.__shown then n = n + 1 end
    end
    return n
end
check("minimap button: one icon, the old mark hidden under the logo", oldShown() == 0, oldShown())
-- the first login after an upgrade: the client says no the first time
SWEEP_ART_FAILS = true
NS.MinimapSettleArt()
check("the logo doesn't load: the old mark comes back", oldShown() == 5, oldShown())
SWEEP_ART_FAILS = nil
NS.MinimapSettleArt()
check("asked again (login, and 2 s after): the logo, and the old mark hidden again",
    oldShown() == 0 and mm.logo:GetTexture() == path("logo"), oldShown())
local n = 0
for k in pairs(_G) do
    if type(k) == "string" and k:find("Hindsight", 1, true) and k:find("Minimap", 1, true) then n = n + 1 end
end
check("one minimap button", n == 1 and rawget(_G, "LibDBIcon10_Hindsight") == nil, n)
-- REWRITTEN in task 10c: 32 px, the look's 42 px logo fitted to this rail
check("window title: the logo, 32 px", UI.titleLogo and UI.titleLogo:GetTexture() == path("logo")
    and UI.titleLogo.__w == 32 and UI.titleLogo.__h == 32)

print("3. the tab icons, tinted from the palette")
print = quiet; NS.Frame:Show(); print = P.realPrint
local want = { OVERVIEW = "target", EXECUTION = "bolt", SURVIVAL = "shield", SETTINGS = "gear" }
local function tint(b) return b.icon and b.icon.__vc end
local function near(c, rgb, a) return c and math.abs(c[1] - rgb[1]) < 1e-6 and math.abs(c[2] - rgb[2]) < 1e-6
    and math.abs(c[3] - rgb[3]) < 1e-6 and math.abs((c[4] or 1) - a) < 1e-6 end
for key, icon in pairs(want) do
    local b = UI.tabButtons["row:" .. key]
    check(key .. ": " .. icon, b and b.icon and b.icon:GetTexture() == path(icon), b and b.icon and b.icon:GetTexture())
end
local LIT = { OVERVIEW = { T.gold, T.look.tileAmber }, EXECUTION = { T.blue, T.look.tileBlue },
              SURVIVAL = { T.coral, T.look.tileCoral }, SETTINGS = { T.text, T.look.tileGrey } }
local function tileOf(b) return b.tile and b.tile.round.fillColour end
for key in pairs(want) do
    NS.SetTab(key)
    local okAll = true
    for other in pairs(want) do
        local b = UI.tabButtons["row:" .. other]
        local on = (other == key)
        local wantIcon = on and LIT[other][1] or T.muted
        local wantTile = on and LIT[other][2] or T.look.barEmpty
        if not (near(tint(b), wantIcon, 1) and P.same(tileOf(b), wantTile) and b.tile.__w == 28) then okAll = false end
    end
    check("on " .. key .. ": its tile in its own colour, the others grey and muted", okAll)
end
NS.SetTab("BUILD")
check("Quick Wins' tile stays lit on its Talents screen", near(tint(UI.tabButtons["row:EXECUTION"]), T.blue, 1)
    and P.same(tileOf(UI.tabButtons["row:EXECUTION"]), T.look.tileBlue))

print("4. the light on the fix card")
HindsightCharDB.view = "focus"
print = quiet; NS.DemoToggle("dps"); print = P.realPrint
P.draw("OVERVIEW")
local card = UI.coachParts and UI.coachParts.card
check("the card has its light", card and card.light and card.light:GetTexture() == path("cardLight"))
local ORDER = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }
-- REWRITTEN in task 10c: the card's stripe is gone and its fill and border
-- are the rounded panel's (T.Round); the light sits over the fill, under the
-- border (the same layer, a lower sublevel) and under the text
local fillT = card.round.fillTex or card.round.flat
local lineT = card.round.lineTex or card.round.edges[1]
local function above(a, b)
    if ORDER[a.__layer] ~= ORDER[b.__layer] then return ORDER[a.__layer] > ORDER[b.__layer] end
    return (a.__sub or 0) > (b.__sub or 0)
end
check("... drawn under the text and the border, over the fill: " .. tostring(card.light.__layer) .. " under "
    .. tostring(card.title.__layer), ORDER[card.light.__layer] < ORDER[card.title.__layer]
    and above(lineT, card.light) and above(card.light, fillT))
card.scripts.OnEnter(card)
check("hover: the light thins, so the hover shows", card.light.__alpha and card.light.__alpha < 1)
card.scripts.OnLeave(card)
check("... and comes back", card.light.__alpha == 1)
-- UPDATED task 12b: the smaller items are gone; the three cards take
-- their place, and still have no light of their own
local item = UI.coachParts.cards and UI.coachParts.cards[1]
check("only the fix card has it, not the three cards", item and item.light == nil)
print = quiet; NS.DemoToggle("off"); print = P.realPrint

print("5. the first-run picture")
HindsightCharDB.lastPull, HindsightCharDB.pulls = nil, nil
MythicMirrorCharDB.encounters, MythicMirrorCharDB.runs = {}, {}
check("a first run", NS.IsFirstRun())
P.draw("OVERVIEW")
local FR = UI.firstRunParts
check("first-run.png", FR and FR.picture:GetTexture() == path("firstRun"))
check("2:1 on screen", FR and FR.picture.__w == 2 * FR.picture.__h, FR and (FR.picture.__w .. "x" .. FR.picture.__h))
check("straight on the window's background: no card or panel behind it", FR and FR.box.bg == nil)
local C = dofile("summary_check.lua")
local bad, words, lines = C.check(NS, UI.content.firstRun)
-- REWRITTEN in task 10c: the headline, the sentence and the button sit over
-- the picture, on purpose, on its dark left half (owner's diff; they sat
-- below it before). summary_check lets words on a picture marked "under"
-- only on its left half; checked here again, part by part.
check("the headline, the sentence and the button, sound", #bad == 0 and #lines == 3, bad[1] or #lines)
local pic, parts = nil, {}
for _, e in ipairs(UI.coachLayout) do
    if e.key == "picture" then pic = e
    elseif e.key == "first.title" or e.key == "first.text" or e.key == "button" then parts[#parts + 1] = e end
end
check("the picture takes the words", pic and pic.under == true and pic.w == UI.CONTENT_W)
local onLeft = pic and #parts == 3
for _, e in ipairs(parts) do
    if not pic or e.x < pic.x or e.x + e.w > pic.x + pic.w / 2 or e.y < pic.y or e.y + (e.h or 0) > pic.y + pic.h then
        onLeft = false
    end
end
check("all three on the picture's left half", onLeft, #parts)
-- the rule bites: a title 700 px wide runs past the half
for i, e in ipairs(UI.coachLayout) do if e.key == "first.title" then table.remove(UI.coachLayout, i) break end end
UI.coachKit.Place(FR.title, FR.box, "first.title", 32, 64, 700)
local bad2 = C.check(NS, UI.content.firstRun)
check("a title past the half is caught", bad2[1] and bad2[1]:find("runs past the left half of picture", 1, true), bad2[1])
P.draw("OVERVIEW")

P.done("harness_art")
