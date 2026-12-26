-- harness_axis.lua
--
-- THE TIMELINE'S AXIS (task 10c). The marks under the pull and run strips
-- ("0:30", "1:00", ... "22:00") stop short of the end time drawn at the
-- strip's right end. Once the lanes narrowed to sit inside their panel, a
-- mark a third of a step from the end ran into the end time: "22:0023:07"
-- on a 23:07 key. On every demo, each mark's label ends at least 8 px
-- before the end time begins, measured at the label's own width.

local P = dofile("b_prelude.lua")
local NS, check, plain = P.NS, P.check, P.plain
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local GAP = 8
-- the strip's right end: the panel's inner edge, 14 px in from the content's
local RIGHT = UI.CONTENT_W - 14

-- each axis label's x, as SetPoint gave it (the stub keeps only y)
local function record(lb)
    if rawget(lb, "__axisHooked") then return end
    local real = lb.SetPoint
    lb.SetPoint = function(self, a, rel, b, x, y)
        self.__axisX = type(x) == "number" and x or nil
        return real(self, a, rel, b, x, y)
    end
    lb.__axisHooked = true
end

local function marks()
    local out = {}
    for _, lb in ipairs(UI.content.tlAxis or {}) do
        if lb.__shown and lb.__axisX then
            out[#out + 1] = { x = lb.__axisX, w = lb:GetStringWidth(), text = plain(lb.__text) }
        end
    end
    return out
end

local function drawn(view)
    HindsightCharDB.view = view
    P.draw("OVERVIEW")
    for _, lb in ipairs(UI.content.tlAxis or {}) do record(lb) end
    P.draw("OVERVIEW")
    return marks()
end

-- UPDATED the Deep dive cleanup (owner, Dec 26): Coach Summary's Deep dive
-- on a boss no longer draws the pull timeline (casts, boss abilities,
-- deaths); a key's page keeps its run strip, so the axis checks run on the
-- keys, and a boss pull must draw no axis at all
print("1. every key demo: the last mark ends clear of the end time")
for _, d in ipairs({ "dps", "healer", "tank" }) do
    print = quiet; NS.DemoToggle(d); print = P.realPrint
    local m = drawn("deep")
    check(d .. ": Coach Summary's Deep dive draws no pull timeline on a boss", #m == 0, #m)
end
local total = 0
for _, d in ipairs({ "dps key", "healer key", "tank key" }) do
    print = quiet; NS.DemoToggle(d); print = P.realPrint
    local m = drawn("deep")
    total = total + #m
    -- the end time is "m:ss" of the strip's length; its width at the
    -- stub's measure is that of the longest label drawn, or "00:00"
    local endW = 5 * 6
    for _, k in ipairs(m) do endW = math.max(endW, k.w) end
    local worst, bad = nil, nil
    for _, k in ipairs(m) do
        local room = (RIGHT - endW) - (k.x + k.w / 2)
        if not worst or room < worst then worst = room end
        if room < GAP then bad = bad or (k.text .. " ends " .. room .. " px before the end time") end
    end
    check(d .. ": the axis draws marks (fixture sanity)", #m >= 2, #m)
    check(d .. ": every mark ends at least " .. GAP .. " px before the end time", bad == nil, bad or ("closest " .. tostring(worst)))
end
print = quiet; NS.DemoToggle("off"); print = P.realPrint
check("marks were read (fixture sanity)", total > 0, total)

print("2. the 23:07 key: 22:00 is left out, 20:00 is kept")
do
    print = quiet; NS.DemoToggle("tank key"); print = P.realPrint
    local m = drawn("deep")
    local has = {}
    for _, k in ipairs(m) do has[k.text] = true end
    check("the key's run is drawn with its marks (fixture sanity)", #m > 0, #m)
    check("the key's last mark is not 22:00", not has["22:00"])
    check("20:00 is still drawn", has["20:00"] == true)
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

P.done("harness_axis")
