-- summary_check.lua - Coach Summary's layout, read one way by
-- harness_summary and by specsim's coach mode (release 1, task 7).
--
-- The screen records every box it places (UI.coachLayout: key, x, y, w,
-- h, and the FontString). The text is measured HERE, not with the stub's
-- answer, and on the generous side - 0.55 em a glyph, 1.3 em a line, at
-- the string's own size - so a layout that reserved too little height for
-- a wrapped line shows as that line running into the next box.
--
--   C.check(NS) -> problems, words, lines
--     problems  every overlap, overflow, size under 12 px, text outside
--               its box or the content width
--     words     what the reader sees, counted: sentences and titles.
--               The chart's labels (the dots' names, the missed windows',
--               "Died 3:08", the axis's times: layout entries marked
--               chart) aren't counted (owner, Dec 22); they're still
--               checked for overlaps and size like everything else
--     lines     the screen's text, top to bottom
local C = {}

local function plain(t)
    return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""))
end
C.plain = plain

-- a UTF-8 string's length in characters, not bytes
local function chars(s)
    local _, n = s:gsub("[^\128-\191]", "")
    return n
end

function C.visible(w)
    while w do
        if not w.__shown then return false end
        w = w.__parent
    end
    return true
end

local function sizeOf(fs)
    return rawget(fs, "__size") or fs.__fontSize or 12
end

-- an em's share a glyph takes: 0.55 for the look's font; harness_fit sets
-- 0.6 for the game's wider label font (non-Latin clients, or no Outfit)
C.EM = 0.55

-- width on one line, and height wrapped at w
function C.measure(fs, w)
    local s, size = plain(fs.__text), sizeOf(fs)
    local glyph = size * C.EM
    local oneLine = chars(s) * glyph
    if s == "" then return 0, 0 end
    local lines, used = 1, 0
    for word in s:gmatch("%S+") do
        local ww = chars(word) * glyph
        if used == 0 then used = ww
        elseif used + glyph + ww <= w then used = used + glyph + ww
        else lines = lines + 1; used = ww end
    end
    return oneLine, lines * size * 1.3
end

local function overlaps(a, b)
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end
local function inside(a, b)
    return a.x >= b.x - 0.5 and a.y >= b.y - 0.5 and a.x + a.w <= b.x + b.w + 0.5 and a.y + a.h <= b.y + b.h + 0.5
end

-- which box a text belongs in, by its key
-- (Stay Alive, task 8: "last.hit1" is in the box "last", "defs.line1" in
-- "defs": the part before the dot, when a box of that name was recorded)
local function boxOf(key, boxes)
    if key:find("^card%.") then return "card" end
    local i = key:match("^item(%d)%.")
    if i then return "item" .. i end
    -- Quick Wins' three blocks (task 12c): "block2.chip" is in "block2"
    local q = key:match("^block(%d)%.")
    if q then return "block" .. q end
    if key:find("^row%d") then return "pulls" end
    -- a heading sits above its box ("pulls.head"), never inside it
    local pre = key:match("^(%a+)%.")
    if pre and boxes and boxes[pre] and not key:find("%.head$") then return pre end
    return nil
end

-- container: the Focus screen's frame (default Coach Summary's; Stay
-- Alive's is UI.content.stayAlive). Both record into UI.coachLayout.
function C.check(NS, container)
    local UI = NS.UI
    local box = container or (UI.content and UI.content.coachSummary)
    local bad, lines, words = {}, {}, 0
    if not (box and C.visible(box)) then
        bad[1] = "the Focus screen is not on screen"
        return bad, 0, lines
    end
    local CW = UI.CONTENT_W
    local boxes, texts = {}, {}
    for _, e in ipairs(UI.coachLayout or {}) do
        if e.box then
            boxes[e.key] = e
        elseif e.fs and C.visible(e.fs) and plain(e.fs.__text) ~= "" then
            local one, h = C.measure(e.fs, e.w)
            local r = { key = e.key, x = e.x, y = e.y, w = e.w, h = math.max(h, 1), one = one, fs = e.fs,
                oneLine = e.one }
            texts[#texts + 1] = r
            if sizeOf(e.fs) < 12 then bad[#bad + 1] = e.key .. ": text under 12 px (" .. sizeOf(e.fs) .. ")" end
        end
    end
    -- the one-line rows are cut to their width by the game; here they must fit
    for _, t in ipairs(texts) do
        if (t.key:find("^row%d") or t.key:find("%.sub$") or t.key:find("%.head$") or t.key == "card.link"
            or t.key == "card.label" or t.oneLine) and t.one > t.w + 0.5 then
            bad[#bad + 1] = ("%s: %q needs %d px, has %d"):format(t.key, plain(t.fs.__text), t.one, t.w)
        end
        if t.x < 0 or t.x + t.w > CW + 0.5 then bad[#bad + 1] = t.key .. ": outside the content width" end
        local bk = boxOf(t.key, boxes)
        if bk then
            local b = boxes[bk]
            if not b then bad[#bad + 1] = t.key .. ": its box " .. bk .. " is not recorded"
            elseif not inside(t, b) then
                bad[#bad + 1] = ("%s: runs out of %s (text %d..%d, box %d..%d)"):format(t.key, bk,
                    t.y, t.y + t.h, b.y, b.y + b.h)
            end
        else
            for k, b in pairs(boxes) do
                -- a picture words may sit on (b.under: the first run's,
                -- task 10c) takes them on its left half only, where it is dark
                if overlaps(t, b) then
                    if not b.under then bad[#bad + 1] = t.key .. ": overlaps " .. k
                    elseif t.x + t.w > b.x + b.w / 2 + 0.5 then
                        bad[#bad + 1] = ("%s: runs past the left half of %s (to %d, half %d)"):format(t.key, k,
                            t.x + t.w, b.x + b.w / 2)
                    end
                end
            end
        end
    end
    for i = 1, #texts do
        for j = i + 1, #texts do
            if overlaps(texts[i], texts[j]) then
                bad[#bad + 1] = texts[i].key .. " overlaps " .. texts[j].key
            end
        end
    end
    local bl = {}
    for k, b in pairs(boxes) do
        bl[#bl + 1] = b
        if b.x < 0 or b.x + b.w > CW + 0.5 then bad[#bad + 1] = k .. ": outside the content width" end
    end
    for i = 1, #bl do
        for j = i + 1, #bl do
            if overlaps(bl[i], bl[j]) then
                local pic, other = bl[i], bl[j]
                if other.under then pic, other = other, pic end
                if not pic.under or other.under then
                    bad[#bad + 1] = bl[i].key .. " overlaps " .. bl[j].key
                elseif other.x + other.w > pic.x + pic.w / 2 + 0.5 then
                    bad[#bad + 1] = other.key .. ": runs past the left half of " .. pic.key
                end
            end
        end
    end
    -- what the reader sees: every shown string in the container, wherever
    -- it was placed from, so a string the layout forgot to record counts
    local recorded, chart = {}, {}
    for _, t in ipairs(texts) do recorded[t.fs] = true end
    for _, e in ipairs(UI.coachLayout or {}) do if e.chart and e.fs then chart[e.fs] = true end end
    local seen = {}
    for _, w in ipairs(SWEEP.widgets) do
        if w.__kind == "FontString" and plain(w.__text) ~= "" and C.visible(w) then
            local p, under = w.__parent, false
            while p do
                if p == box then under = true; break end
                p = p.__parent
            end
            if under then
                seen[#seen + 1] = w
                if not recorded[w] then bad[#bad + 1] = "a string not in the layout: " .. plain(w.__text) end
                if sizeOf(w) < 12 then bad[#bad + 1] = "text under 12 px: " .. plain(w.__text) end
                -- a word and its full stop never wrap apart (owner, Dec 22,
                -- round 3): no colour change between a word and the
                -- punctuation right after it
                local raw = tostring(w.__text)
                local cut = raw:gsub("|T.-|t", "")
                if cut:find("[^%s|]|r[%.,;:!%?%)]") or cut:find("[^%s|]|r|c%x%x%x%x%x%x%x%x[%.,;:!%?%)]")
                    or cut:find("[^%s|]|c%x%x%x%x%x%x%x%x[%.,;:!%?%)]") then
                    bad[#bad + 1] = "a full stop may wrap apart from its word: " .. plain(raw)
                end
            end
        end
    end
    table.sort(texts, function(a, b) if a.y ~= b.y then return a.y < b.y end return a.x < b.x end)
    -- one line per row of the screen: strings at the same height side by side
    local lastY
    for _, t in ipairs(texts) do
        local s = plain(t.fs.__text)
        if lastY and math.abs(t.y - lastY) < 1 then lines[#lines] = lines[#lines] .. "  |  " .. s
        else lines[#lines + 1] = s end
        lastY = t.y
    end
    for _, w in ipairs(seen) do
        if not chart[w] then
            for _ in plain(w.__text):gmatch("%S+") do words = words + 1 end
        end
    end
    return bad, words, lines
end

return C
