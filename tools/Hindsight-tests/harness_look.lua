-- harness_look.lua
--
-- The shared pieces of the look (release 1, task 10c; docs/coach/look/
-- LOOK.md): rounded panel, label, button, bar, follow-up pips, icon tile
-- and rounded spell icon.
--
--   1. the image files ship in Media/, every one LOOK.md names
--   2. drawn from them: each shape sliced at LOOK.md's margin, tinted,
--      at the sizes LOOK.md gives (label 26 high, bar 12, pip 22 x 8)
--   3. a bar shorter than its height is drawn at its height; at zero it
--      is left out
--   4. if a file doesn't load, or the client can't slice, every piece
--      draws today's flat fill and hairline border in the same colours,
--      and still works

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local parent = CreateFrame("Frame", nil, UIParent)

local function exists(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

print("1. the files")
for _, name in ipairs({ "round14-fill", "round14-line", "round10-fill", "round10-line", "round8-fill",
                        "round8-line", "pill", "bar", "pip", "icon-mask", "icon-arrow-right",
                        "icon-chevron", "icon-close" }) do
    check("Media/" .. name .. ".tga", exists("Hindsight/Media/" .. name .. ".tga"))
end

local function sliced(t, m)
    return t and t.__slice and t.__slice[1] == m and t.__slice[2] == m and t.__slice[3] == m and t.__slice[4] == m
        and t.__sliceMode ~= nil   -- Enum.UITextureSliceMode.Stretched (the stub's Enum is a stand-in)
end

print("2. drawn from the images")
do
    for shape, m in pairs({ round14 = 14, round10 = 10, round8 = 8 }) do
        local f = CreateFrame("Frame", nil, parent)
        local r = T.Round(f, shape, T.card, T.border)
        check(shape .. ": rounded, fill and border from its files", r.round
            and r.fillTex:GetTexture() == T.MEDIA .. shape .. "-fill.tga"
            and r.lineTex:GetTexture() == T.MEDIA .. shape .. "-line.tga")
        check(shape .. ": sliced at " .. m .. ", stretched", sliced(r.fillTex, m) and sliced(r.lineTex, m))
        check(shape .. ": tinted, border over fill", P.same(r.fillTex.__vc, T.card) and P.same(r.lineTex.__vc, T.border)
            and r.fillTex.__layer == "BACKGROUND" and r.lineTex.__layer == "BORDER")
        r:Paint(T.look.tileAmber, T.look.fixLine)
        check(shape .. ": repainted", P.same(r.fillTex.__vc, T.look.tileAmber) and P.same(r.lineTex.__vc, T.look.fixLine)
            and P.same(r.fillColour, T.look.tileAmber))
        r:Paint(T.card, nil)
        check(shape .. ": no border when none is asked for", r.fillTex.__shown and not r.lineTex.__shown)
        r:SetShown(false)
        check(shape .. ": hides", not r.fillTex.__shown)
        r:SetShown(true)
        check(shape .. ": shows again, as painted", r.fillTex.__shown and not r.lineTex.__shown)
    end

    local tag = T.Tag(parent)
    local w = tag:Set("FOR NEXT PULL", T.gold, T.look.tileAmber)
    check("label: a pill 26 high, sliced at 13", tag.__h == 26 and sliced(tag.round.fillTex, 13)
        and tag.round.fillTex:GetTexture() == T.MEDIA .. "pill.tga")
    check("label: amber on its amber background", P.hasCode(tag.txt.__text, T.gold)
        and P.same(tag.round.fillColour, T.look.tileAmber))
    -- UPDATED (owner's screenshots, "FOR NEX..."): the text's width is the
    -- measure or the safe estimate from its letters, whichever is wider
    check("label: 12 px text, 12 px each side", tag.txt.__size == 12
        and w == math.max(T.TextWidth(tag.txt, "FOR NEXT PULL", 12), T.SafeWidth("FOR NEXT PULL", 12)) + 24
        and tag.__w == w, w)

    local b = T.RoundButton(parent, 46, "amber")
    local bw = b:Set("Open Stay Alive")
    check("amber button: gold, dark text, an arrow", P.same(b.round.fillColour, T.gold)
        and P.hasCode(b.txt.__text, T.look.onAmber) and b.arrow.__shown and b.arrow:GetTexture() == T.MEDIA .. "icon-arrow-right.tga")
    check("amber button: 20 px each side, 10 to the 18 px arrow", bw == 20 + b.textW + 10 + 18 + 20 and b.__h == 46, bw)
    check("amber button: rounded at 10", b.round.round and sliced(b.round.fillTex, 10))
    b.scripts.OnEnter(b)
    check("amber button: lighter on hover", not P.same(b.round.fillColour, T.gold))
    b.scripts.OnLeave(b)
    check("... and back", P.same(b.round.fillColour, T.gold))
    local pb = T.RoundButton(parent, 36, "plain")
    local pw = pb:Set("Deep dive")
    check("plain button: panel, border, no arrow", P.same(pb.round.fillColour, T.panel)
        and P.same(pb.round.lineColour, T.border) and not pb.arrow.__shown and pw == 20 + pb.textW + 20)

    local bar = T.RoundBar(parent, 12)
    check("bar: a track and a fill, sliced at 6", sliced(bar.track.fillTex, 6) and sliced(bar.fill.fillTex, 6)
        and bar.track.fillTex:GetTexture() == T.MEDIA .. "bar.tga")
    local fw = bar:Set(0.5, T.coral, 600)
    check("bar: half of 600 is 300, coral on the empty track", fw == 300 and bar.fillF.__w == 300 and bar.__w == 600
        and P.same(bar.fill.fillColour, T.coral) and P.same(bar.track.fillColour, T.look.barEmpty), fw)
    check("bar: 12 high", bar.__h == 12 and bar.fillF.__h == 12)
    check("bar: shorter than 12 px is drawn at 12", bar:Set(0.001, T.coral, 600) == 12 and bar.fillF.__shown)
    check("bar: at zero it is left out", bar:Set(0, T.coral, 600) == 0 and not bar.fillF.__shown)
    check("bar: never past its track", bar:Set(1.7, T.coral, 600) == 600)

    local pips = T.Pips(parent, 3)
    pips:Set(2, T.green, T.look.pipEmpty)
    check("pips: three, 22 x 8, 5 apart", #pips.pips == 3 and pips.pips[1].__w == 22 and pips.pips[1].__h == 8
        and pips.__w == 3 * 22 + 2 * 5)
    check("pips: two filled green, one empty", P.same(pips.pips[1].round.fillColour, T.green)
        and P.same(pips.pips[2].round.fillColour, T.green) and P.same(pips.pips[3].round.fillColour, T.look.pipEmpty))
    check("pips: sliced at 4", sliced(pips.pips[1].round.fillTex, 4))
    pips:Set(0)
    check("pips: none filled", P.same(pips.pips[1].round.fillColour, T.look.pipEmpty))

    local tile = T.Tile(parent, 42, "bolt")
    tile:Set("shield", T.coral, T.look.tileCoral)
    check("tile: rounded at 8, its colour", sliced(tile.round.fillTex, 8) and P.same(tile.round.fillColour, T.look.tileCoral))
    check("tile: the icon, tinted, about half its size", tile.glyph:GetTexture() == T.MEDIA .. "icon-shield.png"
        and P.same(tile.glyph.__vc, T.coral) and tile.glyph.__w == 23 and tile.glyph.__shown, tile.glyph.__w)

    local icon = T.SpellIcon(parent, 96)
    check("spell icon: rounded by the mask", icon.masked and icon.tex.__mask == icon.mask
        and icon.mask:GetTexture() == T.MEDIA .. "icon-mask.tga")
    check("spell icon: shows its texture", icon:Set(136243) and icon.tex:GetTexture() == 136243 and icon.__shown)
    check("spell icon: none, hidden", icon:Set(nil) == nil and not icon.__shown)
end

local function flatChecks(why)
    local f = CreateFrame("Frame", nil, parent)
    local r = T.Round(f, "round14", T.card, T.look.fixLine)
    check(why .. ": the panel is flat", not r.round and r.fillTex == nil and r.lineTex == nil)
    check(why .. ": ... today's fill and hairline border, in its colours", P.same(r.flat.__rgba, T.card)
        and #r.edges == 4 and P.same(r.edges[1].__rgba, T.look.fixLine) and r.flat.__shown and r.edges[1].__shown)
    r:Paint(T.look.tileGreen, T.look.fixLineGreen)
    check(why .. ": ... and repaints", P.same(r.flat.__rgba, T.look.tileGreen) and P.same(r.edges[2].__rgba, T.look.fixLineGreen))
    r:Paint(T.card, nil)
    check(why .. ": ... a border can still be left out", not r.edges[1].__shown and r.flat.__shown)
    local tag = T.Tag(parent)
    tag:Set("FIXED", T.green, T.look.tileGreen)
    check(why .. ": the label is a flat block, still labelled", not tag.round.round and P.same(tag.round.flat.__rgba, T.look.tileGreen)
        and P.plain(tag.txt.__text) == "FIXED")
    local bar = T.RoundBar(parent, 12)
    check(why .. ": the bar is flat and still measures", bar:Set(0.25, T.coral, 400) == 100
        and P.same(bar.fill.flat.__rgba, T.coral) and P.same(bar.track.flat.__rgba, T.look.barEmpty))
    local pips = T.Pips(parent, 3)
    pips:Set(1, T.green)
    check(why .. ": the pips are flat", P.same(pips.pips[1].round.flat.__rgba, T.green)
        and P.same(pips.pips[2].round.flat.__rgba, T.look.pipEmpty))
    return f
end

print("3. a file that doesn't load")
SWEEP_ART_FAILS = true
do
    flatChecks("no file")
    local b = T.RoundButton(parent, 46, "amber")
    local w = b:Set("Open Stay Alive")
    check("no file: the amber button is flat gold, without its arrow, still labelled", not b.round.round
        and P.same(b.round.flat.__rgba, T.gold) and not b.arrow.__shown and w == 20 + b.textW + 20
        and P.plain(b.txt.__text) == "Open Stay Alive")
    local tile = T.Tile(parent, 42, "bolt")
    tile:Set("bolt", T.blue, T.look.tileBlue)
    check("no file: the tile keeps its colour, no icon", P.same(tile.round.flat.__rgba, T.look.tileBlue)
        and not tile.glyph.__shown)
    local icon = T.SpellIcon(parent, 40)
    check("no file: the spell icon is square, and shows", not icon.masked and icon.tex.__mask == nil
        and icon:Set(136243) and icon.__shown)
end
SWEEP_ART_FAILS = nil

print("4. a client without slicing")
SWEEP_NO_SLICE = true
do
    flatChecks("no slicing")
    local b = T.RoundButton(parent, 46, "amber")
    b:Set("Open Stay Alive")
    check("no slicing: the button is flat, the arrow (not sliced) still shows", not b.round.round and b.arrow.__shown)
end
SWEEP_NO_SLICE = nil

print("5. counted, for /hind look")
check("rounded and flat pieces are counted", T.lookStats.round > 0 and T.lookStats.flat > 0,
    T.lookStats.round .. " / " .. T.lookStats.flat)
do
    local said = {}
    local realP = NS.Print
    NS.Print = function(s) said[#said + 1] = P.plain(s) end
    print = function(s) said[#said + 1] = P.plain(s) end
    pcall(SlashCmdList.HINDSIGHT, "look")
    print = P.realPrint
    NS.Print = realP
    local all = table.concat(said, " / ")
    check("/hind look says slicing, masks and the counts", all:find("slicing:yes", 1, true)
        and all:find("masks:yes", 1, true) and all:find("rounded:%d+ flat:%d+"), all)
    check("... and which files loaded", all:find("round14-fill.tga=yes", 1, true) ~= nil, all)
end

P.done("harness_look")
