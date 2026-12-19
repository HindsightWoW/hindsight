-- harness_art.lua
--
-- The addon's art (release 1, task 10; SPEC-2.0, "Art"), from Media/:
--
--   - every file the code names is in Media/, at a power-of-two size
--   - logo-64.png: the minimap button and the window title
--   - addon-icon-64.tga: the addon list, through the toc's IconTexture
--   - the white icons, tinted from the palette: target = Coach Summary,
--     bolt = Quick Wins, shield = Stay Alive, gear = Settings; violet on
--     the active tab, muted on the rest, as the drawn glyphs were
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
check("window title: the logo, 22 px", UI.titleLogo and UI.titleLogo:GetTexture() == path("logo")
    and UI.titleLogo.__w == 22 and UI.titleLogo.__h == 22)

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
for key in pairs(want) do
    NS.SetTab(key)
    local okAll = true
    for other in pairs(want) do
        local b = UI.tabButtons["row:" .. other]
        local on = (other == key) or (key == "EXECUTION" and other == "EXECUTION")
        if not near(tint(b), on and T.violet or T.muted, on and 1 or 0.7) then okAll = false end
    end
    check("on " .. key .. ": its icon violet, the others muted", okAll)
end
NS.SetTab("BUILD")
check("Quick Wins' icon stays lit on its Talents screen", near(tint(UI.tabButtons["row:EXECUTION"]), T.violet, 1))

print("4. the light on the fix card")
HindsightCharDB.view = "focus"
print = quiet; NS.DemoToggle("dps"); print = P.realPrint
P.draw("OVERVIEW")
local card = UI.coachParts and UI.coachParts.card
check("the card has its light", card and card.light and card.light:GetTexture() == path("cardLight"))
local ORDER = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }
check("... drawn under the text and the accent: " .. tostring(card.light.__layer) .. " under "
    .. tostring(card.title.__layer), ORDER[card.light.__layer] < ORDER[card.title.__layer]
    and ORDER[card.light.__layer] < ORDER[card.accent.__layer] and ORDER[card.light.__layer] > ORDER[card.bg.__layer])
card.scripts.OnEnter(card)
check("hover: the light thins, so the hover shows", card.light.__alpha and card.light.__alpha < 1)
card.scripts.OnLeave(card)
check("... and comes back", card.light.__alpha == 1)
local item = UI.coachParts.items[1]
check("only the fix card has it, not the smaller items", item and item.light == nil)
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
check("the sentence and the button sit below it, sound", #bad == 0 and #lines == 2, bad[1] or #lines)
local pic, txt
for _, e in ipairs(UI.coachLayout) do
    if e.key == "picture" then pic = e elseif e.key == "first.text" then txt = e end
end
check("the sentence starts below the picture", pic and txt and txt.y >= pic.y + pic.h)

P.done("harness_art")
