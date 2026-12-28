-- harness_gaplabels.lua
--
-- EVERY GAP LABELLED (owner, Dec 27 evening): Deep dive's "Do you stop
-- casting?" labels every gap the strip shows, not only the longest. The
-- demo pulls have no gaps, so the healer demo's gap block is given four
-- gaps far apart, then eight close together:
--   * one label for each gap on the strip, "4.6 s at 1:55", same order
--   * no two labels overlap: labels that would touch go to the next lane
--   * the "0:00" axis sits below the last lane of labels

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local content = UI.content
local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function clock(s) s = math.floor((s or 0) + 0.5); return string.format("%d:%02d", math.floor(s / 60), s % 60) end

local function axisY()
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.__parent == content and w.__kind == "FontString" and plain(w.__text) == "0:00"
            and type(w.__y) == "number" then
            return w.__y
        end
    end
end

local function look(name)
    local dd = UI.ddDrawn or {}
    local gaps, labels, boxes = dd.gaps or {}, dd.gapLabels or {}, dd.gapLabelBoxes or {}
    check(name .. ": the strip shows gaps", #gaps > 0, #gaps)
    check(name .. ": one label for each gap", #labels == #gaps, #labels .. " labels, " .. #gaps .. " gaps")
    local sorted = {}
    for _, g in ipairs(gaps) do sorted[#sorted + 1] = g end
    table.sort(sorted, function(a, b) return a.at < b.at end)
    local same = #labels == #sorted
    for i, g in ipairs(sorted) do
        if labels[i] ~= string.format("%.1f s at %s", g.len, clock(g.at)) then same = false end
    end
    check(name .. ": each label names its gap, in order", same, labels[1])
    local overlap
    for i = 1, #boxes do
        for j = i + 1, #boxes do
            local a, b = boxes[i], boxes[j]
            if a.lane == b.lane and a.x < b.x + b.w and b.x < a.x + a.w then overlap = a.text .. " / " .. b.text end
        end
    end
    check(name .. ": no two labels overlap", overlap == nil, overlap)
    local low = math.huge
    for _, b in ipairs(boxes) do low = math.min(low, b.y) end
    local ay = axisY()
    check(name .. ": the axis sits below the last lane", ay and ay <= low - 16, tostring(ay) .. " vs " .. low)
    return dd
end

HindsightCharDB.view = "deep"
local real = NS.CoachGapsBlock
local function withGaps(list)
    NS.CoachGapsBlock = function(...)
        local b = real and real(...) or nil
        if not b then return b end
        local c = {}
        for k, v in pairs(b) do c[k] = v end
        c.stop, c.died, c.tone = 200, false, "grey"
        c.gaps = list
        local byLen = {}
        for _, g in ipairs(list) do byLen[#byLen + 1] = g end
        table.sort(byLen, function(a, b2) return a.len > b2.len end)
        c.longest = { byLen[1], byLen[2], byLen[3] }
        return c
    end
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo healer"); P.draw("EXECUTION"); print = P.realPrint
    local dd = UI.ddDrawn or {}
    NS.CoachGapsBlock = real
    return dd
end

print("four gaps far apart")
withGaps({ { at = 10, len = 3.4 }, { at = 60, len = 5.1 }, { at = 110, len = 3.9 }, { at = 170, len = 4.2 } })
local dd = look("four apart")
check("four apart: one lane is enough", dd.gapLanes == 1, dd.gapLanes)

print("eight gaps close together")
local close = {}
for i = 1, 8 do close[i] = { at = 20 + i * 4, len = 3.2 + i * 0.1 } end
withGaps(close)
dd = look("eight close")
check("eight close: the labels take more than one lane", (dd.gapLanes or 1) > 1, dd.gapLanes)

P.done("harness_gaplabels")
