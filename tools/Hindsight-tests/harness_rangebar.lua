-- harness_rangebar.lua
--
-- RULING 009 (1.10.3), B2: ONE COMPARISON DRAWING.
--
-- T.RangeBar is the only comparison bar: a shaded band (where 8 in 10 top
-- players fall), a thin tick (their typical), a marker (you). The marker
-- is gold exactly when the player's figure is outside the band, and the
-- same gold above and below. No band, no bar: a row with no range draws
-- nothing. The legend defines every mark once.

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local T = NS.T
local realPrint = print
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
print = function() end
NS.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
print = realPrint

local function same(a, b)
    return type(a) == "table" and type(b) == "table"
        and math.abs(a[1] - b[1]) < 0.002 and math.abs(a[2] - b[2]) < 0.002
        and math.abs(a[3] - b[3]) < 0.002
end
local function near(a, b) return type(a) == "number" and math.abs(a - b) < 0.51 end

print("the component exists")
check("T.RangeBar", type(T.RangeBar) == "function")
check("T.RangeBarLayout", type(T.RangeBarLayout) == "function")
check("T.RangeLegend", type(T.RangeLegend) == "function")
if not (type(T.RangeBar) == "function" and type(T.RangeBarLayout) == "function") then
    print("harness_rangebar: " .. (failed) .. " FAIL")
    os.exit(1)
end

-- UPDATED 1.10.4 (judge 14.4): the layout needs the row's unit (one cast
-- or use); with lo 2, hi 4 and unit 1 the band still spans 30% to 70%.
print("positions from (lo, hi, typical, you)")
local L = T.RangeBarLayout(2, 4, 3, 3, 200, 1, 1)
check("the band sits at 30% to 70% of the width", near(L.bandX, 60) and near(L.bandW, 80),
    tostring(L.bandX) .. "/" .. tostring(L.bandW))
check("the tick is at the typical figure", near(L.tickX, 100), L.tickX)
check("you at the typical figure sits on the tick", near(L.markX + L.markW / 2, 100), L.markX)
check("inside: not outside", L.outside == false and L.side == "inside")
L = T.RangeBarLayout(2, 4, 3, 2.5, 200, 1, 1)
check("you between lo and typical sits between them", L.markX + L.markW / 2 > 60 and L.markX + L.markW / 2 < 100, L.markX)
L = T.RangeBarLayout(2, 4, 3, 1, 200, 1, 1)
check("below the band: left of it, outside", L.markX + L.markW / 2 < 60 and L.outside == true and L.side == "below", L.markX)
L = T.RangeBarLayout(2, 4, 3, 5, 200, 1, 1)
check("above the band: right of it, outside", L.markX + L.markW / 2 > 140 and L.outside == true and L.side == "above", L.markX)
L = T.RangeBarLayout(2, 4, 3, 2, 200, 1, 1)
check("exactly on the low edge is inside", L.outside == false)
L = T.RangeBarLayout(2, 4, 3, 4, 200, 1, 1)
check("exactly on the high edge is inside", L.outside == false)
L = T.RangeBarLayout(2, 4, 3, 400, 200, 1, 1)
check("a far figure stays on the bar", L.markX >= 0 and L.markX + L.markW <= 200, L.markX)
L = T.RangeBarLayout(2, 4, 3, 0, 200, 1, 1)
check("zero stays on the bar", L.markX >= 0 and L.outside == true, L.markX)
L = T.RangeBarLayout(0.7, 0.7, 0.7, 0.7, 200, 1, 1)
check("a band of no width still draws, you inside", L.bandW >= 1 and L.outside == false, L.bandW)
L = T.RangeBarLayout(0.7, 0.7, 0.7, 0.9, 200, 1, 1)
check("and a figure past it is outside", L.outside == true and L.side == "above")
check("no range, no layout", T.RangeBarLayout(nil, 4, 3, 3, 200, 1, 1) == nil
    and T.RangeBarLayout(2, nil, 3, 3, 200, 1, 1) == nil)
L = T.RangeBarLayout(2, 4, nil, 3, 200, 1, 1)
check("no typical figure: no tick", L ~= nil and L.tickX == nil)

-- 14.4 (judge 2026-11-20): THE BAR IS SCALED IN CASTS. The band filled
-- 30 to 70% of every bar, so distance was in band widths: Rewind at 1 use
-- against 1.4 to 1.7 (white, inside by D1) sat clamped at the bar's edge,
-- and Blessing of the Bronze at 0 against 0.8 to 4.0 sat closer in.
-- T.RangeBarLayout(lo, hi, typical, you, w, px, unit): the axis runs from
-- lo - unit to hi + unit over 10% to 90% of the bar; `unit` is one cast or
-- use in the row's units (1 a use; 60 / window a minute) and is required.
print("14.4: the bar is scaled in casts")
do
    local function centreF(L, w) return (L.markX + L.markW / 2) / w end
    local W = 1000
    local R = T.RangeBarLayout(1.4, 1.7, 1.5, 1, W, 1, 1)
    check("Rewind (1 use against 1.4 to 1.7, unit 1): the marker sits at 10% or more",
        R and centreF(R, W) >= 0.1, R and centreF(R, W))
    local O = T.RangeBarLayout(3.4, 5.6, 4.2, 2, W, 1, 1)
    check("Obsidian Scales (2 uses against 3.4 to 5.6, unit 1): the marker sits at 10% or less",
        O and O.youF and O.youF <= 0.1, O and O.youF)
    check("no unit: no layout", T.RangeBarLayout(1.4, 1.7, 1.5, 1, W, 1) == nil)
    local host0 = CreateFrame("Frame")
    check("no unit: T.RangeBar draws nothing",
        T.RangeBar(host0, { w = 200, lo = 2, hi = 4, typical = 3, you = 3 }) == nil)
    -- 200 random rows: "marker in the outer tenths" equals "outside by D1"
    math.randomseed(14004)
    local bad, done = {}, 0
    for i = 1, 200 do
        local perUse = (i % 2 == 0)
        local lo, hi, you, unit, outside
        if perUse then
            lo = math.random(0, 60) / 10
            hi = lo + math.random(0, 40) / 10
            you = math.random(0, 12)
            unit = 1
            outside = (you <= lo - 1) or (you >= hi + 1)
        else
            local window = math.random(60, 600)
            local Tm = window / 60
            unit = 60 / window
            lo = math.random(0, 400) / 100
            hi = lo + math.random(0, 300) / 100
            local n = math.random(0, math.floor((hi + 2) * Tm))
            you = n / Tm
            outside = ((n + 1) / Tm < lo) or ((n - 1) / Tm > hi)
        end
        local L = T.RangeBarLayout(lo, hi, (lo + hi) / 2, you, W, 1, unit)
        if L then
            done = done + 1
            local f = L.youF or (L.markX + L.markW / 2) / W
            local outer = perUse and (f <= 0.1 + 1e-9 or f >= 0.9 - 1e-9) or (f < 0.1 - 1e-9 or f > 0.9 + 1e-9)
            if outer ~= outside then
                bad[#bad + 1] = string.format("%s lo %.2f hi %.2f you %.3f f %.3f", perUse and "use" or "min", lo, hi, you, f)
            end
        end
    end
    check("200 random rows: the marker is in the outer tenths exactly when the row is outside by D1",
        done == 200 and #bad == 0, done .. " rows; " .. (bad[1] or ""))
    -- a row inside by D1 never sits at the bar's very edge
    local I = T.RangeBarLayout(1.4, 1.7, 1.5, 1, 200, 1, 1)
    check("an inside row's marker is not clamped to the edge", I and I.markX > 0, I and I.markX)
end

print("the widget")
-- UPDATED 1.10.4 (judge 14.4): every bar below passes unit = 1

local host = CreateFrame("Frame")
local function shownTex(bar)
    local n = 0
    for _, k in ipairs({ "track", "band", "tick", "mark" }) do
        if bar[k] and bar[k].__shown then n = n + 1 end
    end
    return n
end
local bar = T.RangeBar(host, { x = 10, y = -20, w = 200, lo = 2, hi = 4, typical = 3, you = 3, unit = 1 })
check("tagged as the shared bar", bar and bar.hsTag == "rangebar", bar and bar.hsTag)
check("band, tick, marker and track drawn", bar and shownTex(bar) == 4, bar and shownTex(bar))
check("the band is the top players' blue, translucent",
    bar and same(bar.band.__rgba, T.reference) and bar.band.__rgba[4] < 0.5)
check("the tick is the top players' blue", bar and same(bar.tick.__rgba, T.reference))
check("the tick is one pixel wide", bar and bar.tick.__w == T.Px(host, 1), bar and bar.tick.__w)
check("inside: the marker is the bright \"you\" white, not gold",
    bar and same(bar.mark.__rgba, T.mine) and not same(bar.mark.__rgba, T.gold))
check("it records what it drew", bar and bar.outside == false and bar.side == "inside")
-- [A 1.10.3 fix2, D1] judge-plan section 13: gold only when the CALLER
-- counts the row below or above (a whole cast or use past the band); the
-- bar no longer compares `you` with lo and hi for its colour. So the gold
-- bars pass outside = true, and a mark just past the band without it is
-- white, drawn at its true position.
local below = T.RangeBar(host, { x = 10, y = -50, w = 200, lo = 2, hi = 4, typical = 3, you = 1, outside = true, unit = 1 })
local above = T.RangeBar(host, { x = 10, y = -80, w = 200, lo = 2, hi = 4, typical = 3, you = 9, outside = true, unit = 1 })
check("below the band: gold", below and same(below.mark.__rgba, T.gold))
check("above the band: the same gold", above and same(above.mark.__rgba, T.gold))
local near = T.RangeBar(host, { x = 10, y = -95, w = 200, lo = 2, hi = 4, typical = 3, you = 4.2, unit = 1 })
check("D1: just past the band, not counted outside: white", near and same(near.mark.__rgba, T.mine)
    and near.outside == false)
check("D1: ... and drawn at its true place, right of the band", near
    and near.layout.markX + near.layout.markW / 2 > near.layout.bandX + near.layout.bandW, near and near.layout.markX)
local flagged = T.RangeBar(host, { x = 10, y = -100, w = 200, lo = 2, hi = 4, typical = 3, you = 3.9, outside = true, unit = 1 })
check("D1: the caller's flag decides, not the figure", flagged and same(flagged.mark.__rgba, T.gold))
check("three bars are three widgets", bar ~= below and below ~= above and above ~= near)
local none = T.RangeBar(host, { x = 10, y = -110, w = 200, you = 3 })
check("no range draws no bar", none == nil)
check("square: no mask, no rounded texture", bar and bar.mask == nil)

print("pixel snapping")
do
    local was = rawget(_G, "GetPhysicalScreenSize")
    S.M.set("GetPhysicalScreenSize", function() return 2560, 1440 end)
    local px = T.Px(host, 1)
    check("one pixel at 1440p is 768/1440 of a unit", math.abs(px - 768 / 1440) < 1e-6, px)
    local b2 = T.RangeBar(host, { x = 10, y = -140, w = 200, lo = 2, hi = 4, typical = 3.3, you = 2.2, unit = 1 })
    local function whole(v) local q = v / px; return math.abs(q - math.floor(q + 0.5)) < 1e-6 end
    check("the tick is one physical pixel", b2 and math.abs(b2.tick.__w - px) < 1e-6, b2 and b2.tick.__w)
    check("the tick sits on a pixel", b2 and whole(b2.layout.tickX), b2 and b2.layout.tickX)
    check("the marker sits on a pixel", b2 and whole(b2.layout.markX), b2 and b2.layout.markX)
    check("the band sits on pixels", b2 and whole(b2.layout.bandX) and whole(b2.layout.bandW))
    S.M.set("GetPhysicalScreenSize", was)
end

print("the legend")
local lg, lh = T.RangeLegend(host, 10, -170, 600)
local words = {}
for _, w in ipairs(S.widgets) do
    if w.__kind == "FontString" and w.__shown and w.__text ~= "" then words[#words + 1] = w.__text end
end
local all = table.concat(words, "\n"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
check("the band keeps 8 in 10", all:find("shaded band = where 8 in 10 top players fall", 1, true) ~= nil)
check("typical is defined once", all:find("thin tick = their typical (the middle top player)", 1, true) ~= nil)
-- [A 1.10.3 fix2, D1] the last two entries, word for word (section 13)
check("you, and a cast or more outside", T.RANGE_LEGEND[3][2] == "you"
    and T.RANGE_LEGEND[4][2] == "you, a cast or more outside"
    and all:find("you, a cast or more outside", 1, true) ~= nil and not all:find("you, outside", 1, true))
check("the legend has a height", type(lh) == "number" and lh > 0, lh)
check("the legend is tagged", lg and lg.hsTag == "rangelegend")

print("nothing left painted")
T.HideShared(host)
check("hidden by the shared reset", bar and not bar.__shown and not below.__shown and lg and not lg.__shown)
local again = T.RangeBar(host, { x = 10, y = -20, w = 200, lo = 2, hi = 4, typical = 3, you = 9, outside = true, unit = 1 })   -- D1
check("the pool is reused", again == bar)
check("a reused bar takes the new colour", same(again.mark.__rgba, T.gold))
-- (owner, Dec 23) a mark held at the left edge looked like 0: an arrow
-- says where it is; inside the axis, no arrow.
-- REWRITTEN (owner, Dec 27): the figure beside the arrow ("7.9/min,
-- below") was drawn over the bar's track; the row's "you" column already
-- gives the number. So no figure is drawn, on a row or not. Its text is
-- still worked out (lowText), and its numbers are still checked.
do
    local f = CreateFrame("Frame", nil, UIParent)
    local low = T.RangeBar(f, { x = 0, y = 0, w = 160, lo = 7, hi = 9, typical = 8, you = 0.4, unit = 0.4, outside = true })
    check("far below: held at the edge", low and low.layout.youF < 0 and low.layout.markX == 0)
    check("far below: the arrow at the edge, in the mark's amber", low.low.__shown and same(low.low.__vc, T.gold))
    check("far below: no figure drawn", not low.lowNum.__shown and (low.lowNum.__text or "") == "")
    check("its figure's text is still worked out", low.lowText == "0.4/min, below", low.lowText)
    local uses = T.RangeBar(f, { x = 0, y = 20, w = 160, lo = 5, hi = 7, you = 0, unit = 1, outside = true })
    check("a per-use row says a whole number of uses", uses and uses.lowText == "0 uses, below", uses and uses.lowText)
    local rowF = CreateFrame("Frame", nil, f)
    local onRow = T.RangeBar(f, { x = 0, y = 60, w = 160, lo = 7, hi = 9, you = 1.2, unit = 0.4, outside = true, figureOn = rowF })
    check("given a row, nothing is drawn on it either", onRow.low.__shown and not onRow.lowNum.__shown
        and onRow.lowNum.__parent ~= rowF and T.RangeFigureOf == nil)
    local near = T.RangeBar(f, { x = 0, y = 40, w = 160, lo = 7, hi = 9, you = 6.5, unit = 1, outside = false })
    check("on the axis: no arrow, no figure", near and not near.low.__shown and not near.lowNum.__shown)
    local high = T.RangeBar(f, { x = 0, y = 80, w = 160, lo = 7, hi = 9, you = 30, unit = 1, outside = true })
    -- REWRITTEN (owner, Dec 27 evening: "-> at the right edge for
    -- above-range rows, as <- is for below"). Was: "no arrow".
    check("far above: held at the right edge, no left arrow, no figure", high and high.layout.markX == 160 - high.layout.markW
        and not high.low.__shown and not high.lowNum.__shown)
    check("far above: the right arrow, left of the mark, in its amber", high.high and high.high.__shown
        and same(high.high.__vc, T.gold) and high.high.__ox + high.high.__w <= high.layout.markX,
        high.high and high.high.__ox)
    check("far below: no right arrow", low.high and not low.high.__shown)
    check("on the axis: no right arrow either", near.high and not near.high.__shown)
end
-- drawn on the content frame, gone after a redraw of any tab
local content = NS.UI and NS.UI.content
if content then
    local cb = T.RangeBar(content, { x = 0, y = -10, w = 200, lo = 1, hi = 2, typical = 1.5, you = 3, unit = 1 })
    NS.activeTab = "SETTINGS"
    pcall(NS.RefreshInner)
    check("gone after the next draw of another tab", cb and not cb.__shown)
else
    check("the content frame is published", false)
end

print(failed == 0 and "harness_rangebar: PASS" or ("harness_rangebar: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
