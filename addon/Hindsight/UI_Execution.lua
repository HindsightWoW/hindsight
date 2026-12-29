-- Hindsight UI_Execution.lua
-- The EXECUTION tab: the two or three things worth changing, then the
-- evidence - opener, cast rates, sequences, gaps, and the healer's
-- ramp and overheal in place of the DPS uptime. Extracted from UI.lua
-- in the 2026-09-05 split; the body is unchanged, only the shared
-- names below are now bound from the surface UI.lua publishes (it
-- loads first).

local ADDON_NAME, NS = ...
local T = NS.T
local UI = NS.UI

local CONTENT_W, CENTRED = UI.CONTENT_W, UI.CENTRED
local INSET = UI.INSET   -- rows start INSET in from the panel's edge (UI.lua): a full-width line is that much narrower
local content = UI.content
local SectionPanel = UI.SectionPanel
local Cells = UI.Cells
local TakeHeader, TakeRow, TakeNote = UI.TakeHeader, UI.TakeRow, UI.TakeNote
-- [A 1.10.4] 14.21(2): rows are pooled, so a row tagged hindsightOpener on
-- one draw must not carry the tag into another use: every row this tab
-- takes starts untagged, and the opener tags its own again.
do
    local takeRow = TakeRow
    local function untag(w)
        if type(w) == "table" then w.hindsightOpener, w.hindsightOpenerRow, w.hindsightIdentity = nil, nil, nil end
        -- nor a rate row's tag, once the row is reused for a heading or a note
        if type(w) == "table" then w.hindsightRate = nil end
    end
    local takeNote = TakeNote
    TakeNote = function(y, text, color)
        local r, yy = takeNote(y, text, color)
        if type(r) == "table" then untag(r); untag(r.left); untag(r.right) end
        return r, yy
    end
    TakeRow = function(y, col)
        local r, yy = takeRow(y, col)
        if r then
            untag(r); untag(r.left); untag(r.right); untag(r.mid)
            for _, c in ipairs(r.cells or {}) do untag(c) end
        end
        return r, yy
    end
end

-- GROUPING THE CASTS TABLE. 1.10.3 (ruling A2, A4): one rule, the
-- one NS.ExecutionGroupOf (Rotation.lua) applies, and one title per group,
-- which the tab draws. WORTH A LOOK is gone: what used to be a finding
-- is the lead card, and its row keeps its group (ruling 1.4, "rows keep
-- their groups"). Returns { header = title, n = count, key = group }
-- then { rr = row } for each row, in the tab's order; empty groups are
-- left out here (the tab itself always draws the two open headers with
-- their count, and every fold with its count).
local GROUP_TITLE = {
    below = "Below their range", above = "Above their range",
    -- [A 1.10.3 fix2, D1] a row within one cast of the band is listed
    -- here (judge-plan section 13), so the title says so, word for word
    -- [A 1.10.4] 14.3: the Cooldowns group is retired (its rows are inside);
    -- 14.1: `variable` is a named group inside "Not compared, and why"
    inside = "Inside their range, or within one cast of it",
    fight = "Depends on the fight", variable = "Top players vary too much",
    notMatched = "Not matched", noRange = "No range", own = "What you cast",
    countUnknown = "Count not known",      -- owner, Dec 23
    -- the Deep dive cleanup, addition A: judged on the cooldown timeline,
    -- never listed with the cast rates
    timeline = "On the cooldown timeline",
}
UI.EXEC_GROUP_TITLE = GROUP_TITLE
-- `window` (seconds, optional): the counted window the whole-cast test
-- reads (D1); a non-number third argument is ignored.
local function GroupRateRows(list, compared, window)
    if type(window) ~= "number" then window = nil end
    -- the one grouping (Rotation.lua): kind first, then the whole cast
    local by = NS.ExecutionGroupList(list, compared ~= false, window)
    local out = {}
    for _, k in ipairs(NS.EXEC_GROUP_ORDER) do
        if #by[k] > 0 and k ~= "timeline" then
            out[#out + 1] = { header = GROUP_TITLE[k], n = #by[k], key = k }
            for _, rr in ipairs(by[k]) do out[#out + 1] = { rr = rr } end
        end
    end
    return out
end
UI.GroupRateRows = GroupRateRows

-- WHEN IT SLIPPED (Phase C, 2026-09-30). For each flagged ability, the
-- longest stretch of the pull without it - start and end of the pull
-- counted, since not casting at the end is still a gap - drawn as a strip
-- of your casts with that gap shaded, and said once against the field.
local function LongestGap(times, duration)
    local t = {}
    for _, v in ipairs(times or {}) do t[#t + 1] = v end
    table.sort(t)
    local prev, a, b = 0, 0, 0
    for _, v in ipairs(t) do
        if v - prev > b - a then a, b = prev, v end
        prev = v
    end
    if (duration or 0) - prev > b - a then a, b = prev, duration end
    return a, b
end
UI.LongestGap = LongestGap

local function mmss(sec)
    sec = math.floor(tonumber(sec) or 0)
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

-- [A 1.10.4] 14.21(1): DRAWN ONLY FOR THE LEAD'S ROW. This read
-- NS.Priorities, so on a pull whose lead singled nothing out (E10 on the
-- owner's 1468 fixture) it named Emerald Blossom outside its row, and
-- "WHEN IT SLIPPED" was a verdict in a header. It reads the Execution
-- summary's lead row (the same NS.ExecutionSummaryOf the lead card reads):
-- one strip under E1 to E3, nothing and no header under E4 to E12. The
-- label is the ability's name as the lead names it (NS.RowLabel); the
-- sentences drop "Top players cast it every {x}s" and "use it {y} times a
-- fight", which restated the typical figure on a second clock.
-- (harness_execution "14.21(1)")
local function DrawWhy(y, data, sum, label)
    local lead = sum and sum.lead
    local r = lead and lead.row
    local tpl = lead and lead.template
    if not (r and r.id and (tpl == "E1" or tpl == "E2" or tpl == "E3")) then return y end
    -- the counted window (1.10.3 A7): a gap is never drawn past the death
    local dur = tonumber(data and (data.stripStop or data.duration))
    if not dur or dur <= 0 or not (data.castAt and data.castID) then
        return y
    end
    y = TakeHeader("WHEN YOU CAST IT", y)
    local whyTop = y
    content.whyStrips = content.whyStrips or {}
    local W = UI.CONTENT_W - 28
    local spellID = r.id
    local times = {}
    for k, id in ipairs(data.castID) do
        if ((NS.Canon and NS.Canon(id)) or id) == spellID and (data.castAt[k] or 0) <= dur then
            times[#times + 1] = data.castAt[k]
        end
    end
    local a, b = LongestGap(times, dur)
    local sentence
    if r.perFight then
        sentence = string.format("Longest without it: %s (%s to %s).", mmss(b - a), mmss(a), mmss(b))
    else
        sentence = string.format("Longest gap %s (%s to %s).", mmss(b - a), mmss(a), mmss(b))
    end
    local row; row, y = TakeRow(y)
    row.left:SetText(T.hex(T.text, tostring(label or r.name or "?")) .. "   "
        .. T.hex(T.text2, sentence))
    -- the strip: your casts of it, the longest gap shaded
    local s = content.whyStrips[1]
    if not s then
        s = CreateFrame("Frame", nil, content)
        s.bg = T.Fill(s, T.panel, 1, "BACKGROUND")
        s.bg:SetAllPoints()
        s.gap = T.Fill(s, T.text2, 0.28, "BORDER")
        s.ticks = {}
        content.whyStrips[1] = s
    end
    s:ClearAllPoints()
    s:SetPoint("TOPLEFT", content, "TOPLEFT", 14, y - 2)
    s:SetSize(W, 12)
    s.gap:ClearAllPoints()
    s.gap:SetPoint("TOPLEFT", s, "TOPLEFT", math.floor(W * a / dur), 0)
    s.gap:SetSize(math.max(1, math.floor(W * (b - a) / dur)), 12)
    for k, at in ipairs(times) do
        local tk = s.ticks[k]
        if not tk then
            tk = T.Fill(s, T.you, 0.9, "ARTWORK")
            s.ticks[k] = tk
        end
        tk:ClearAllPoints()
        tk:SetPoint("TOPLEFT", s, "TOPLEFT", math.floor(W * math.min(1, at / dur)), 0)
        tk:SetSize(2, 12)
        tk:Show()
    end
    for k = #times + 1, #s.ticks do s.ticks[k]:Hide() end
    s.hindsightWhy = { spellID = spellID, ticks = #times, gapFrom = a, gapTo = b, duration = dur }
    s:Show()
    for i = 2, #content.whyStrips do content.whyStrips[i]:Hide() end
    y = y - 24
    UI.SectionPanel(whyTop, y, nil)
    return y - T.margin
end
local Badge, Stripe = UI.Badge, UI.Stripe
local SpellName = UI.SpellName

-- ============================================================
-- ROTATION tab
-- ============================================================

-- WHEN YOU PRESS YOUR COOLDOWNS: THE TIMELINE (PLAN-2.0 task 12d; it
-- replaces task 12's rows). One row per cooldown, defensive and
-- mitigation button (NS.CooldownTimeline, from the build's cdRows), up to
-- the death or the end of the pull:
--   - each press: a solid bar while it was active (when the build has an
--     active time), then a striped bar while it recharged; with no active
--     time, a mark and the stripes from the press
--   - task 12's kept windows as blue boxes on their rows; a window judged
--     "not used" as a dashed amber box
--   - the death line in coral ("Died 3:08"), else the end in green on a
--     kill ("Kill 4:00") or grey ("Ended 4:00")
--   - the top lane: this spec's big-hit moments on this boss; a tank's
--     carries a check when a solid bar covered it and "!" when none
--     did; with no active times, the mark alone (task 12d follow-up 2)
--   - the status column: task 12's words for the row's windows and its
--     top-player boxes (judged the same way, owner's review of cd1916b;
--     an unpressed box is dashed amber), else its uses on this pull
-- Sizes from look/screens/CooldownsHealer.html: 180 px names, 22 px
-- icons, 30 px rows, 22 px tracks. Stripes are Media/stripe.tga over a
-- flat fill, so the bar still shows if the image doesn't load. No kept
-- window and no row (data before task 12d): one plain line, no frame.
-- UI.timingDrawn says what was drawn (harness_cdtimeline).
local TIMING_TITLE = "WHEN YOU PRESS YOUR COOLDOWNS"
local TIMING_NONE = "On this boss, top players don't press their cooldowns at set times."
local TIMELINE_NOTE = "Active time arrives with the next data update."
UI.TIMING_TITLE, UI.TIMING_NONE, UI.TIMELINE_NOTE = TIMING_TITLE, TIMING_NONE, TIMELINE_NOTE
-- the top lane's words, here and on Stay Alive's strip (follow-up 3)
UI.DEF_LANE = "Top players' defensives"
local TL = { name = 180, row = 30, track = 22, solid = 16, stripe = 8, mark = 4, status = 230, gap = 14,
    lane = 26, top = 18, axis = 22, tile = 22, ring = 14 }
UI.TIMELINE_LAYOUT = TL
local TL_TONE = { green = T.green, amber = T.gold, white = { 0.788, 0.800, 0.855 } }   -- #C9CCDA
local TL_WORD = { green = T.green, gold = T.gold, text = T.text, text2 = T.text2, muted = T.muted }
local TL_BOX = { 0.173, 0.290, 0.451 }        -- rgba(44,74,115,.75), a kept window
local TL_BOXLINE = { 0.243, 0.392, 0.592 }    -- #3E6497
local TL_TRACK = { 0.082, 0.094, 0.141 }      -- #151824
local TL_RULE = { 0.118, 0.133, 0.196 }       -- #1E2232, between rows
local TL_REST = { 0.788, 0.800, 0.855 }       -- the recharge's fill, at 10%

-- textures a pooled frame reuses, by kind; every draw starts with none shown
local function TLReset(f)
    for _, k in ipairs(f.kinds) do
        local list = f.tex[k]
        for i = 1, #list do list[i]:Hide() end
        list.used = 0
    end
end
local function TLTex(f, kind, make)
    local list = f.tex[kind]
    if not list then
        list = { used = 0 }
        f.tex[kind] = list
        f.kinds[#f.kinds + 1] = kind
    end
    list.used = list.used + 1
    local t = list[list.used]
    if not t then
        t = make(f)
        list[list.used] = t
    end
    t:ClearAllPoints()
    t:Show()
    return t
end
local function TLFrame(pool, make)
    pool.used = pool.used + 1
    local f = pool[pool.used]
    if not f then
        f = CreateFrame("Frame", nil, content)
        f.hsTag = "cdtimeline"
        f.tex, f.kinds = {}, {}
        if make then make(f) end
        pool[pool.used] = f
    end
    TLReset(f)
    f:ClearAllPoints()
    f:Show()
    return f
end
local function TLFill(c, a, sub)
    return function(f) return T.Fill(f, c, a or 1, "ARTWORK", sub or 1) end
end
local function TLRect(f, kind, c, a, x, y, w, h, sub)
    local t = TLTex(f, kind, TLFill(c, a, sub))
    t:SetColorTexture(c[1], c[2], c[3], a or 1)
    t:SetPoint("TOPLEFT", f, "TOPLEFT", x, -y)
    t:SetSize(math.max(1, w), math.max(1, h))
    return t
end
-- the striped recharge: a flat fill, and the stripe tile over it
local function TLStripe(f, x, y, w, h)
    TLRect(f, "stripeBase", TL_REST, 0.10, x, y, w, h, 1)
    local art = TLTex(f, "stripeArt", function(fr)
        local t = fr:CreateTexture(nil, "ARTWORK", nil, 2)
        local ok, res = pcall(t.SetTexture, t, T.MEDIA .. T.ART.stripe, "REPEAT", "REPEAT")
        t.__loaded = (ok and res ~= false) and true or false
        return t
    end)
    if not art.__loaded then art:Hide(); return end
    art:SetPoint("TOPLEFT", f, "TOPLEFT", x, -y)
    art:SetSize(math.max(1, w), h)
    pcall(art.SetTexCoord, art, 0, math.max(1, w) / 16, 0, h / 16)
    art:SetVertexColor(1, 1, 1, 0.16)
end
-- a dashed edge round a box, 2 px, 4 on and 3 off
local function TLDashed(f, x, y, w, h, c)
    local function run(x0, y0, len, horiz)
        local k = 0
        while k < len do
            local n = math.min(4, len - k)
            if horiz then TLRect(f, "dash", c, 1, x0 + k, y0, n, 2, 4)
            else TLRect(f, "dash", c, 1, x0, y0 + k, 2, n, 4) end
            k = k + 7
        end
    end
    run(x, y, w, true); run(x, y + h - 2, w, true)
    run(x, y, h, false); run(x + w - 2, y, h, false)
end
local function TLLabel(f, kind, size, weight)
    return TLTex(f, kind, function(fr) return T.Label(fr, size, T.text, nil, weight) end)
end

-- `bare` (Deep dive, Dec 26): no header and no panel of its own, and no
-- note under it (the section's "?" carries it): the section draws those
-- the timeline's one line when it has no row (task 12's line, or none)
local function TimingNone(tl)
    if type(tl) ~= "table" or #tl.rows > 0 then return nil end
    local ct = type(tl.timing) == "table" and tl.timing or {}
    if ct.any then
        return ((tl.died and "You died at " or "The pull ended at ") .. NS.Clock(tl.stop))
            .. ". Every window where top players press a cooldown closes after that."
    end
    return TIMING_NONE
end

local function DrawCooldownTiming(y, data, bare)
    local drawn = { rows = {}, moments = {} }
    UI.timingDrawn = drawn
    -- raid bosses only: a key has no windows
    if type(data) == "table" and data.kind == "key" then return y end
    local tl = NS.CooldownTimeline and NS.CooldownTimeline() or nil
    if type(tl) ~= "table" then return y end
    local ct = type(tl.timing) == "table" and tl.timing or {}
    if #tl.rows == 0 then
        -- task 12's line: every window closes after that moment
        drawn.none = TimingNone(tl)
        if bare then return y end
        local _; _, y = TakeNote(y, drawn.none)
        return y - T.gap
    end
    local died, stop = tl.died, math.max(tonumber(tl.stop) or 0, 1)
    if not bare then y = TakeHeader(TIMING_TITLE, y) end
    local top = y
    -- the head: whose windows, and the legend
    -- what is compared and what isn't: the boxes are top players', the
    -- uses are yours (rule 3: every figure says which)
    local who = ct.any and ("Boxes: top players on " .. tostring(ct.diffName or "Mythic") .. ". Uses: yours, not compared on this pull.")
        or "Your presses: not compared on this pull."
    -- every frame here is placed on `content` itself, as TakeRow's rows
    -- are, so its y is the page's (specsim reads each row where it is)
    local X0 = UI.ColX(nil)
    local RW = CONTENT_W - 28
    local yHead = y
    local hr; hr, y = TakeRow(y)
    Cells(hr, nil, { 0.5, 0.5 }, { T.hex(T.text2, who), "" }, { "LEFT", "LEFT" })
    drawn.header = who
    local lp = T.SharedPool(content, "cdtimelineLegend")
    local lg = TLFrame(lp)
    lg:SetPoint("TOPLEFT", content, "TOPLEFT", X0 + RW - 560, yHead)
    lg:SetSize(560, 24)
    local items = {
        { "active", function(fr, x) TLRect(fr, "sw", T.green, 1, x, 7, 18, 10, 1) end },
        { "recharging", function(fr, x) TLStripe(fr, x, 8, 18, 8) end },
        { "when 9 in 10 top players press it", function(fr, x)
            TLRect(fr, "sw", TL_BOX, 0.75, x, 7, 18, 10, 1)
            TLRect(fr, "swl", TL_BOXLINE, 1, x, 7, 18, 1, 2); TLRect(fr, "swl", TL_BOXLINE, 1, x, 16, 18, 1, 2)
            TLRect(fr, "swl", TL_BOXLINE, 1, x, 7, 1, 10, 2); TLRect(fr, "swl", TL_BOXLINE, 1, x + 17, 7, 1, 10, 2) end },
        { "missed", function(fr, x) TLDashed(fr, x, 7, 18, 10, T.gold) end },
    }
    -- right to left, so the legend ends where the row ends
    local x = 560
    local words = {}
    for i = #items, 1, -1 do
        local fs = TLLabel(lg, "lgText", 12)
        fs:SetText(T.hex(T.text2, items[i][1]))
        local w = T.TextWidth(fs, items[i][1], 12)
        x = x - w
        fs:SetPoint("TOPLEFT", lg, "TOPLEFT", x, -5)
        x = x - 6 - 18
        items[i][2](lg, x)
        x = x - 16
        table.insert(words, 1, items[i][1])
    end
    drawn.legend = words
    -- the picture: one frame for the lanes, the line and the axis
    local TX = TL.name
    -- the status column: 230 px, wider when a status needs it (owner's
    -- follow-up to f328f9c: a tank's "Pressed at 1:01, recharging at 1:15
    -- \194\183 62% up" is cut short at 230), at most 120 px wider; the
    -- track gives up the room
    local SW = TL.status
    for _, r in ipairs(tl.rows) do SW = math.max(SW, T.SafeWidth(r.status or "", 13)) end
    SW = math.min(SW, TL.status + 120)
    drawn.statusW = SW
    local TW = RW - TL.name - TL.gap - SW
    local function X(t)
        local f = (t or 0) / stop
        if f < 0 then f = 0 elseif f > 1 then f = 1 end
        return math.floor(TX + f * TW + 0.5)
    end
    drawn.track = { TX, TX + TW }
    local lane = #tl.moments > 0
    local rowsTop = TL.top + (lane and TL.lane or 0)
    local H = rowsTop + #tl.rows * TL.row + TL.axis
    local bp = T.SharedPool(content, "cdtimeline")
    local block = TLFrame(bp)
    local yBlock = y
    local anchor; anchor, y = TakeRow(y)
    block:SetPoint("TOPLEFT", content, "TOPLEFT", X0, yBlock)
    block:SetSize(RW, H)
    block:SetFrameLevel((anchor:GetFrameLevel() or 1) + 1)
    -- the death or the end
    local lx = X(tl.stop)
    local lc = died and T.coral or (tl.kill and T.green or T.muted)
    local lword = (died and "Died " or (tl.kill and "Kill " or "Ended ")) .. NS.Clock(tl.stop)
    -- in its own frame, above the rows, so no row's track covers it
    local lf = TLFrame(T.SharedPool(content, "cdtimelineLine"))
    lf:SetPoint("TOPLEFT", content, "TOPLEFT", X0 + lx - 1, yBlock - (TL.top - 2))
    lf:SetSize(2, H - TL.top - TL.axis + 2)
    lf:SetFrameLevel(block:GetFrameLevel() + 3)
    TLRect(lf, "line", lc, 1, 0, 0, 2, H - TL.top - TL.axis + 2, 6)
    local sl = TLLabel(block, "stopWord", 12, "semibold")
    sl:SetText(T.hex(lc, lword))
    sl:SetPoint("TOPRIGHT", block, "TOPLEFT", lx + 1, -1)
    drawn.line = { x = lx, word = lword, colour = died and "coral" or (tl.kill and "green" or "grey") }
    -- the top lane
    if lane then
        local ll = TLLabel(block, "laneWord", 12, "semibold")
        -- what the marks are: moments when most top players press a
        -- defensive (tools/bighits.py), not your pull's hits (follow-up 3
        -- to the Deep dive cleanup: Stay Alive draws the same marks under
        -- the same words)
        ll:SetText(T.hex(T.muted, UI.DEF_LANE))
        ll:SetPoint("TOPLEFT", block, "TOPLEFT", 0, -(TL.top + 7))
        local mp = T.SharedPool(content, "cdtimelineMoment")
        for _, m in ipairs(tl.moments) do
            local mx = X(m.t)
            local mf = TLFrame(mp, function(fr)
                fr:EnableMouse(true)
                fr:SetScript("OnEnter", function(s)
                    if InCombatLockdown and InCombatLockdown() then return end
                    local mm = s.hindsightMoment
                    if not (mm and GameTooltip) then return end
                    T.TipOwner(s, "ANCHOR_TOP")
                    GameTooltip:SetText("Top players defend at " .. NS.Clock(mm.t))
                    for _, w in ipairs(mm.who or {}) do
                        local nm = (NS.SpellName and NS.SpellName(w.id)) or ("spell " .. tostring(w.id))
                        GameTooltip:AddLine(w.pct .. "% of top players press " .. nm .. " here", 1, 1, 1, true)
                    end
                    if mm.up ~= nil then
                        GameTooltip:AddLine(mm.up and "You had something up." or "You had nothing up.", 1, 1, 1, true)
                    end
                    GameTooltip:Show()
                end)
                fr:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
            end)
            mf:SetPoint("TOPLEFT", content, "TOPLEFT", X0 + mx - TL.ring / 2, yBlock - (TL.top + 2))
            mf:SetSize(TL.ring, TL.lane - 4)
            mf:SetFrameLevel(block:GetFrameLevel() + 2)
            mf.hindsightMoment = m
            TLRect(mf, "tick", T.muted, 0.7, TL.ring / 2 - 1, 0, 2, TL.lane - 4, 1)
            local mark
            if m.up ~= nil then
                local c = m.up and T.green or T.gold
                local ring = TLTex(mf, "ring", function(fr) return T.Art(fr, "round14Fill", "ARTWORK", 2) end)
                ring:SetPoint("TOPLEFT", mf, "TOPLEFT", 0, -math.floor((TL.lane - 4 - TL.ring) / 2))
                ring:SetSize(TL.ring, TL.ring)
                if ring.__loaded then ring:SetVertexColor(c[1], c[2], c[3], 1) else ring:SetColorTexture(c[1], c[2], c[3], 1) end
                if m.up then
                    local ck = TLTex(mf, "check", function(fr) return T.Art(fr, "check", "ARTWORK", 3) end)
                    ck:SetPoint("CENTER", ring, "CENTER", 0, 0)
                    ck:SetSize(10, 10)
                    if ck.__loaded then ck:SetVertexColor(T.bg[1], T.bg[2], T.bg[3], 1) else ck:Hide() end
                    mark = "check"
                else
                    local bang = TLLabel(mf, "bang", 11, "semibold")
                    bang:SetText(T.hex(T.bg, "!"))
                    bang:SetPoint("CENTER", ring, "CENTER", 0, 0)
                    mark = "!"
                end
            else
                TLRect(mf, "dot", T.text2, 1, TL.ring / 2 - 3, math.floor((TL.lane - 4) / 2) - 3, 6, 6, 2)
            end
            drawn.moments[#drawn.moments + 1] = { t = m.t, x = mx, up = m.up, mark = mark, n = #(m.who or {}) }
        end
    end
    -- the rows
    local rp = T.SharedPool(content, "cdtimelineRow")
    for i, r in ipairs(tl.rows) do
        local f = TLFrame(rp, function(fr)
            fr.tile = T.IconTile(fr, TL.tile)
            fr.tile:SetPoint("LEFT", fr, "LEFT", 0, 0)
            fr.name = T.Label(fr, 14, T.text)
            fr.name:SetPoint("LEFT", fr, "LEFT", TL.tile + 10, 0)
            fr.name:SetJustifyH("LEFT")
            if fr.name.SetWordWrap then fr.name:SetWordWrap(false) end
            fr.status = T.Label(fr, 13, T.text, nil, "semibold")
            fr.status:SetJustifyH("LEFT")
            if fr.status.SetWordWrap then fr.status:SetWordWrap(false) end
            fr:EnableMouse(true)
            -- its two strings are its cells: a table row, as task 12's were
            fr.cells = { fr.name, fr.status }
        end)
        local ry = rowsTop + (i - 1) * TL.row
        f:SetPoint("TOPLEFT", content, "TOPLEFT", X0, yBlock - ry)
        f:SetSize(RW, TL.row)
        f:SetFrameLevel(block:GetFrameLevel() + 1)
        local name = (NS.SpellName and NS.SpellName(r.id)) or ("spell " .. tostring(r.id))
        f.spellID, f.spellLabel = r.id, name
        T.WireSpellTip(f)
        f.tile.icon:SetTexture(NS.SpellTexture and NS.SpellTexture(r.id) or 134400)
        f.tile.icon:SetDesaturated(false)
        f.name:SetWidth(TL.name - TL.tile - 14)
        f.name:SetText(T.hex(T.text, name))
        f.status:ClearAllPoints()
        f.status:SetPoint("LEFT", f, "LEFT", TX + TW + TL.gap, 0)
        f.status:SetWidth(SW)
        f.status:SetText(T.hex(TL_WORD[r.statusTone] or T.text2, r.status or ""))
        TLRect(f, "rule", TL_RULE, 1, 0, 0, RW, 1, 0)
        local ty = math.floor((TL.row - TL.track) / 2)
        TLRect(f, "track", TL_TRACK, 1, TX, ty, TW, TL.track, 0)
        local row = { id = r.id, name = name, status = r.status, statusTone = r.statusTone, presses = {}, windows = {} }
        for _, w in ipairs(r.windows) do
            local x0 = X(math.max(0, w.a)); local x1 = math.max(X(w.b), x0 + TL.track)
            local missed = (w.verdict == "not used")
            TLRect(f, "box", TL_BOX, 0.75, x0, ty, x1 - x0, TL.track, 1)
            if missed then
                TLDashed(f, x0, ty, x1 - x0, TL.track, T.gold)
            else
                TLRect(f, "boxLine", TL_BOXLINE, 1, x0, ty, x1 - x0, 1, 2)
                TLRect(f, "boxLine", TL_BOXLINE, 1, x0, ty + TL.track - 1, x1 - x0, 1, 2)
                TLRect(f, "boxLine", TL_BOXLINE, 1, x0, ty, 1, TL.track, 2)
                TLRect(f, "boxLine", TL_BOXLINE, 1, x1 - 1, ty, 1, TL.track, 2)
            end
            row.windows[#row.windows + 1] = { a = w.a, b = w.b, x = { x0, x1 }, missed = missed, verdict = w.verdict }
        end
        -- a defensive's moments (screenshot fix 1): the same box, as the
        -- plan's line for it, judged as a window is (owner's review of
        -- cd1916b): one you didn't press, with the spell ready, is dashed
        -- amber, as a missed window
        row.boxes = {}
        for _, w in ipairs(r.boxes or {}) do
            local x0 = X(math.max(0, w.a)); local x1 = math.max(X(math.min(w.b, stop)), x0 + TL.track)
            local missed = (w.verdict == "not used") and not w.recharging
            TLRect(f, "box", TL_BOX, 0.75, x0, ty, x1 - x0, TL.track, 1)
            if missed then
                TLDashed(f, x0, ty, x1 - x0, TL.track, T.gold)
            else
                TLRect(f, "boxLine", TL_BOXLINE, 1, x0, ty, x1 - x0, 1, 2)
                TLRect(f, "boxLine", TL_BOXLINE, 1, x0, ty + TL.track - 1, x1 - x0, 1, 2)
                TLRect(f, "boxLine", TL_BOXLINE, 1, x0, ty, 1, TL.track, 2)
                TLRect(f, "boxLine", TL_BOXLINE, 1, x1 - 1, ty, 1, TL.track, 2)
            end
            row.boxes[#row.boxes + 1] = { a = w.a, b = w.b, t = w.t, x = { x0, x1 }, missed = missed,
                verdict = w.verdict, press = w.press, recharging = w.recharging }
        end
        for _, p in ipairs(r.presses) do
            local c = TL_TONE[p.tone] or TL_TONE.white
            local px = X(math.max(0, p.t))
            local got = { t = p.t, x = px, tone = p.tone }
            local edge = px
            if p.a1 then
                local ax = math.max(X(p.a1), px + TL.mark)
                TLRect(f, "solid", c, 1, px, math.floor((TL.row - TL.solid) / 2), ax - px, TL.solid, 3)
                got.solid = { px, ax }
                edge = ax
            else
                TLRect(f, "mark", c, 1, px, math.floor((TL.row - TL.solid) / 2), TL.mark, TL.solid, 3)
                got.mark = true
                edge = px + TL.mark
            end
            if p.r1 then
                local rx = X(p.r1)
                if rx > edge then
                    TLStripe(f, edge, math.floor((TL.row - TL.stripe) / 2), rx - edge, TL.stripe)
                    got.stripe = { edge, rx }
                end
            end
            row.presses[#row.presses + 1] = got
        end
        drawn.rows[#drawn.rows + 1] = row
    end
    -- the axis: every minute (every two past eight), up to the line
    local step = (stop > 480) and 120 or 60
    local ax = {}
    local t = 0
    while t <= stop do
        local fs = TLLabel(block, "axis", 12)
        fs:SetText(T.hex(T.muted, NS.Clock(t)))
        fs:SetPoint("TOP", block, "TOPLEFT", X(t), -(rowsTop + #tl.rows * TL.row + 6))
        ax[#ax + 1] = NS.Clock(t)
        t = t + step
    end
    drawn.axis = ax
    -- the block is one TakeRow tall: step past the rest of it
    y = y + 28 - H - 4
    if not tl.anyActive then
        drawn.note = TIMELINE_NOTE
        if not bare then local _; _, y = TakeNote(y, TIMELINE_NOTE) end
    end
    if bare then return y - 4 end
    SectionPanel(top, y, nil)
    return y - T.margin
end

-- YOUR PLAN FOR NEXT PULL (spec research, Dec 25; Deep dive, Dec 26; one
-- row of time chips again, owner Dec 27, look/screens/deepdive/
-- DDCasting.html; was the board's panel). Under the cooldown timeline,
-- inside its section: a hairline, "NEXT PULL" in quiet capitals, the spec's
-- kept windows and its defensives' moments for this boss and difficulty
-- (NS.NextPullPlan, from NS.PlanWindows) as time chips on one row ("0:59
-- Time Dilation", the time in blue), and "Copy note" in amber at the
-- right. Chips that don't fit beside it are one "+N more" chip, which opens
-- the note too: the note holds every line. Copy note opens a box under the
-- row with the note, selectable, in MRT's or NSRT's format (a toggle for
-- each). Phase 1 only; the lines after the first phase change are left
-- out. The section's "?" says so, where the times come from, and that it's
-- a draft until tested in game. UI.planDrawn says what was drawn
-- (harness_specresearch, harness_oldscreens, harness_planchips).
local PLAN_TITLE = "NEXT PULL"
local PLAN_CUT = "Lines after the first phase change are left out."
local PLAN_COPY = "Click the note to select it, press Ctrl+C, then paste it into your personal note."
UI.PLAN_TITLE, UI.PLAN_CUT, UI.PLAN_COPY = PLAN_TITLE, PLAN_CUT, PLAN_COPY
local PL = { head = 12, chip = 14, chipH = 32, chipPad = 12, chipIn = 8, chipGap = 10, rowH = 36, padX = 14,
    padY = 10, btnH = 36, btn = 14, rowGap = 8 }
-- a rounded button with its label at `size`, centred, and no arrow (the
-- board's Copy note has none). b:Set(text) returns its width
local function PlanButton(parent, h, style, size)
    local b = T.RoundButton(parent, h, style, nil)
    b.txt:SetText("")
    b.txt:Hide()
    local fs = T.Label(b, size, T.text, nil, "semibold")
    fs:SetWordWrap(false)
    fs:SetPoint("CENTER", b, "CENTER", 0, 0)
    fs.__size, fs.__one = size, true
    b.txt = fs
    local set = b.Set
    function b:Set(text)
        set(self, text)
        self.arrow:Hide()
        local w = self.textW + 36
        self:SetWidth(w)
        return w
    end
    return b
end
UI.PlanButton = PlanButton      -- Talents' Copy build, the same button
-- the note, open: a dark box with MRT and NSRT to choose from
local function PlanBox()
    return UI.DD.Take("planbox", function()
        local f = CreateFrame("Frame", nil, content)
        f.hsTag = "nextplan"
        -- a Deep dive line: specsim reads the box's lines as one row
        f.hindsightDD = true
        f.round = T.Round(f, "round10", T.bg, T.border)
        local eb = CreateFrame("EditBox", nil, f)
        eb:SetMultiLine(true)
        eb:SetFontObject("GameFontHighlightSmall")
        eb:SetPoint("TOPLEFT", PL.padX, -46)
        eb:SetPoint("BOTTOMRIGHT", -PL.padX, PL.padY)
        eb:SetAutoFocus(false)
        eb:SetMaxLetters(0)
        eb:SetScript("OnMouseUp", function(s) s:SetFocus(); s:HighlightText() end)
        eb:SetScript("OnEscapePressed", function(s) s:ClearFocus() end)
        eb:SetScript("OnEditFocusGained", function(s) s:HighlightText() end)
        -- read-only: put the text back if anything edits it
        eb:SetScript("OnTextChanged", function(s, user)
            if user and s.__locked and s:GetText() ~= s.__locked then
                s:SetText(s.__locked)
                s:HighlightText()
            end
        end)
        f.eb = eb
        local function toggle(label, fmt)
            local b = PlanButton(f, 28, "plain", 13)
            b:SetScript("OnClick", function() UI.planFormat = fmt; if NS.Refresh then NS.Refresh() end end)
            b.label = label
            return b
        end
        f.mrt = toggle("MRT", "mrt")
        f.mrt:SetPoint("TOPLEFT", f, "TOPLEFT", PL.padX, -PL.padY)
        f.nsrt = toggle("NSRT", "nsrt")
        f.nsrt:SetPoint("LEFT", f.mrt, "RIGHT", 8, 0)
        return f
    end)
end
local function TogglePlanNote()
    UI.planNoteOpen = not UI.planNoteOpen
    if NS.Refresh then NS.Refresh() end
end
-- a time chip: 32 px, round, dark blue; the time in blue, the names white.
-- names nil: one word only ("+2 more"). Returns the chip and its width
local function PlanChip(time, names)
    local f = UI.DD.Take("planchip", function()
        local c = CreateFrame("Button", nil, content)
        c.hindsightDD = true
        c.round = T.Round(c, "round8", T.look.tileBlue, nil)
        c.time = T.Label(c, PL.chip, T.blue, nil, "semibold")
        c.time:SetWordWrap(false)
        c.time.__one = true
        c.time:SetPoint("LEFT", c, "LEFT", PL.chipPad, 0)
        c.names = T.Label(c, PL.chip, T.text)
        c.names:SetWordWrap(false)
        c.names.__one = true
        c.names:SetPoint("LEFT", c.time, "RIGHT", PL.chipIn, 0)
        return c
    end)
    local tw = T.SafeWidth(time, PL.chip)
    f.time:SetText(T.hex(names and T.blue or T.text2, time))
    f.time:SetWidth(tw + 2)
    local w = PL.chipPad + tw
    if names then
        local nw = T.SafeWidth(names, PL.chip)
        f.names:SetText(T.hex(T.text, names))
        f.names:SetWidth(nw + 2)
        f.names:Show()
        w = w + PL.chipIn + nw
    else
        f.names:SetText("")
        f.names:Hide()
    end
    w = w + PL.chipPad
    f:SetSize(w, PL.chipH)
    f:SetScript("OnClick", nil)
    f.hindsightMore = nil
    return f, w
end
local function DrawNextPlan(y, data, help)
    UI.planDrawn = nil
    if type(data) == "table" and data.kind == "key" then return y end
    local okP, plan = pcall(NS.NextPullPlan)
    if not okP or type(plan) ~= "table" then return y end
    local DD = UI.DD
    local enc = NS.SelectedEncounter and NS.SelectedEncounter() or nil
    plan.encID = plan.encID or (enc and enc.id)
    local boss = enc and enc.name or nil
    local okN, player = pcall(UnitName, "player")
    player = okN and player or nil
    UI.planFormat = (UI.planFormat == "nsrt") and "nsrt" or "mrt"
    local open = UI.planNoteOpen and true or false
    local drawn = { lines = {}, chips = {}, format = UI.planFormat, cut = plan.cut, open = open }
    UI.planDrawn = drawn
    -- the data's difficulty: Mythic's with the benchmark on (task 14)
    local dn = plan.dataName or plan.diffName
    drawn.intro = "From top players' timing on this boss" .. (dn and (" on " .. dn) or "")
        .. ". Paste it into your MRT or NSRT personal note."
    for _, line in ipairs(NS.PlanText(plan)) do drawn.lines[#drawn.lines + 1] = line end
    if type(help) == "table" then
        help[#help + 1] = "Next pull: " .. drawn.intro
        help[#help + 1] = "Your plan for next pull is a draft until it's tested in game."
        if plan.cut then help[#help + 1] = PLAN_CUT end
    end
    if #drawn.lines == 0 then return y end
    local W = CONTENT_W - 2 * INSET
    -- the hairline over the row
    local rule = DD.Take("planrule", function()
        local f = CreateFrame("Frame", nil, content)
        f.tex = T.Fill(f, T.border, 1, "ARTWORK")
        f.tex:SetAllPoints(f)
        return f
    end)
    rule:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y - 4)
    rule:SetSize(W, 1)
    y = y - 4 - 12
    local rowTop = y
    drawn.title, drawn.y = PLAN_TITLE, rowTop
    -- "NEXT PULL", quiet capitals, at the row's middle
    local head = DD.Label(PL.head, "semibold")
    if head.SetWordWrap then head:SetWordWrap(false) end
    local hw = T.SafeWidth(PLAN_TITLE, PL.head)
    head:SetWidth(hw + 4)
    head:SetText(T.hex(T.muted, PLAN_TITLE))
    head:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, rowTop - math.floor((PL.rowH - PL.head) / 2))
    -- Copy note, amber, at the right of the row
    local btn = DD.Take("planbtn", function()
        local b = PlanButton(content, PL.btnH, "amber", PL.btn)
        b:SetScript("OnClick", TogglePlanNote)
        return b
    end)
    drawn.button = open and "Hide note" or "Copy note"
    local bw = btn:Set(drawn.button)
    btn:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + W - bw, rowTop)
    btn.hindsightPlanButton = true
    drawn.buttonX, drawn.buttonW = INSET + W - bw, bw
    -- EVERY PRESS A CHIP (owner, Dec 27 evening: "wrap to a second row
    -- instead of +N more, so every press shows"): a chip that doesn't fit
    -- before the button starts the next row, under the first chip
    local x0 = INSET + hw + 14
    local right = INSET + W - bw - 16
    local cy = rowTop - math.floor((PL.rowH - PL.chipH) / 2)
    local x = x0
    local rows = 1
    for _, line in ipairs(drawn.lines) do
        local time, names = line:match("^(%S+) (.+)$")
        time = time or line
        local need = PL.chipPad * 2 + T.SafeWidth(time, PL.chip) + (names and (PL.chipIn + T.SafeWidth(names, PL.chip)) or 0)
        if x > x0 and x + need > right then
            rows = rows + 1
            x, cy = x0, cy - PL.chipH - PL.rowGap
        end
        local c, w = PlanChip(time, names)
        c:SetPoint("TOPLEFT", content, "TOPLEFT", x, cy)
        drawn.chips[#drawn.chips + 1] = { text = line, time = time, names = names, x = x, y = cy, w = w, h = PL.chipH,
            row = rows }
        x = x + w + PL.chipGap
    end
    drawn.rows = rows
    y = rowTop - PL.rowH - (rows - 1) * (PL.chipH + PL.rowGap) - 8
    -- the note to copy, in the format chosen
    local note = NS.PlanNote(plan, UI.planFormat, player, boss)
    drawn.note = note
    -- (the pools hide every piece before a draw: closed, nothing to hide)
    if not open then return y end
    -- open: the note in a box under the row
    local f = PlanBox()
    f:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y)
    for _, b in ipairs({ f.mrt, f.nsrt }) do
        b:Set(b.label)
        -- the chosen format reads as chosen: its label in the text colour
        local on = (b == f.mrt) == (UI.planFormat == "mrt")
        b.txt:SetText(T.hex(on and T.text or T.muted, b.label))
        b:Show()
    end
    local lines = 1
    for _ in note:gmatch("\n") do lines = lines + 1 end
    local h = 46 + lines * 16 + PL.padY
    f.eb.__locked = note
    f.eb:SetText(note)
    f.eb:Show()
    f.hindsightPlan = { format = UI.planFormat, note = note }
    f:SetSize(W, h)
    y = y - h - 10
    y = DD.Line(y, PLAN_COPY, T.muted)
    return y
end

local function DrawRotation(y)
    -- Panel and rule cursors for the three modules on this tab. At
    -- function scope because each is set inside the branch that draws
    -- its section and read after it - the same pattern, and the same
    -- reason, as Survival.
    local OP_F
    local legendDrawn = false   -- the legend once (A6)
    -- WHAT THIS DRAW PUT ON SCREEN, for the harnesses (harness_folds,
    -- harness_firstscreen): the lead card's box, each group header, each
    -- fold with its count, and every rate row with its group. Rebuilt on
    -- every draw, so nothing stale survives a pooled row's reuse.
    local drawn = { rows = {}, folds = {}, groups = {}, seq = 0, notes = 0 }
    UI.execDrawn = drawn
    local data, why
    if NS.RotationDiff then data, why = NS.RotationDiff() end
    if not data and NS.NotInReferenceLine and NS.NotInReferenceLine() then
        -- A boss newer than the reference (ruling 004): the pull WAS
        -- recorded, so "nothing recorded yet" would be false.
        y = TakeHeader("NOT IN THE REFERENCE YET", y)
        local r; r, y = TakeRow(y)
        r.left:SetWidth(CONTENT_W - INSET - 20)
        r.left:SetText(T.hex(T.text2, NS.NotInReferenceLine()))
        return y
    end
    if not data then
        -- A designed empty state: what is missing, what fills it, and a
        -- way to see the tab populated right now. This was a single grey
        -- sentence sitting above 700px of nothing.
        y = TakeHeader("NOTHING RECORDED YET", y)
        for line in (why or "Nothing to compare yet."):gmatch("[^@]+") do
            local r; r, y = TakeRow(y)
            r.left:SetWidth(CONTENT_W - INSET - 20)
            r.left:SetText(T.hex(T.text2, line))
        end
        local r2; r2, y = TakeRow(y)
        r2.left:SetWidth(CONTENT_W - INSET - 20)
        r2.left:SetText(T.hex(T.muted,
            -- Same false promise as the Overview checklist carried:
            -- a dummy records nothing. Recording begins on
            -- ENCOUNTER_START or CHALLENGE_MODE_START and on nothing
            -- else, so a player told to test on a dummy sees an empty
            -- addon and concludes it is broken. One did.
            "Casts record themselves on a raid or dungeon BOSS, or in a key,"
            .. " and this fills in with your opener, cast mix and casting"
            .. " pattern. Trash and target dummies are not recorded."))
        y = y - 6
        local r3; r3, y = TakeRow(y)
        r3.left:SetWidth(CONTENT_W - INSET - 20)
        r3.left:SetText(T.hex(T.action, "/hind demo")
            .. T.hex(T.muted, "   fills every tab with a synthetic pull so you"
                .. " can see what this looks like. Nothing is saved."))
        return y
    end


    -- ================================================================
    -- 1.10.3, OPTION A (ruling 2026-11-15, section 10, A4 to A9).
    -- One thing first, then where you differ, then the rest folded.
    -- The state, the counts and the lead come from NS.ExecutionSummaryOf
    -- (Rotation.lua): the Overview reads the same function, so its line
    -- and these headers cannot disagree. The lead card, every range bar
    -- and every fold are B's shared components (T.LeadCard, T.RangeBar,
    -- T.Fold); this file draws none of its own.
    -- ================================================================
    local sum = NS.ExecutionSummaryOf(data)
    local compared = (sum.state == "compared")
    local healerView = (data.role == "HEALER")
    local FULL_W = CONTENT_W          -- cards and folds reach the panels' edge
    local groups = sum.groups or NS.ExecutionGroups(data)
    -- Focus's blocks (NS.CoachBoard), read before the rows are grouped:
    -- Deep dive is their proof, so the two can't disagree
    local pull = NS.SelectedPull and NS.SelectedPull() or nil
    local prof
    if NS.MyProfile then
        local okP, p0 = pcall(NS.MyProfile)
        prof = okP and p0 or nil
    end
    local board
    if NS.CoachBoard then
        local okB, b0 = pcall(NS.CoachBoard)
        board = okB and type(b0) == "table" and b0 or nil
    end
    local role = (board and board.role) or data.role or "DAMAGER"
    local blocks = (board and board.blocks) or {}
    local winB = blocks[2]
    local mitB = (role == "TANK") and blocks[1] or nil
    local rateB = (role == "TANK") and blocks[3] or blocks[1]
    -- FOCUS AND DEEP DIVE NEVER DISAGREE (follow-up 2 to the Deep dive
    -- cleanup, Dec 26). When Focus's casting block says "Not compared yet"
    -- (a Heroic pull with the Mythic benchmark off, a pull under 3
    -- minutes, ...), this page doesn't compare either: every row is your
    -- own figure, with no below or above, and Focus's line is the answer.
    local focusWait = nil
    if rateB and rateB.tone == "grey" and rateB.chip == "Not compared yet" then
        focusWait = (type(rateB.line) == "table" and NS.CoachRichText) and NS.CoachRichText(rateB.line) or nil
        if compared then
            compared = false
            groups = NS.ExecutionGroups(data, false)
        end
    end

    -- loud caveats stay on screen, in words (ruling 1.2). Deep dive starts
    -- with its first question, so they are drawn in "Are you casting
    -- enough of each spell?", under its answer: the comparison they qualify
    local loud = {}
    if data.otherBuild then
        loud[#loud + 1] = string.format(
            "Recorded on %s, and compared with top players on %s."
            .. " You are on a different build now.",
            tostring(data.otherBuild), tostring(data.otherBuild))
    end
    -- the caveats that withdraw the comparison, each its own line (an E8
    -- lead's basis is the first of them, unchanged: NS.ExecutionCaveats)
    for _, line in ipairs(NS.ExecutionCaveats(data)) do loud[#loud + 1] = line end

    -- [A 1.10.4] 14.4: one cast or use in a row's own units, which the
    -- range bar is scaled in (T.RangeBarLayout): 1 for a per-use row, 60 /
    -- window for a per-minute row. nil without a window: no bar.
    local function BarUnit(rr)
        if rr.perFight then return 1 end
        local w = tonumber(data.window) or 0
        return (w > 0) and (60 / w) or nil
    end

    -- ---- one row, for every group ----
    local nameCount = {}
    for _, key in ipairs(NS.EXEC_GROUP_ORDER) do
        for _, r0 in ipairs(groups[key]) do
            if r0.name then nameCount[r0.name] = (nameCount[r0.name] or 0) + 1 end
        end
    end
    local ROW_F = { 0.27, 0.15, 0.13, 0.17, 0.28 }
    local ROW_WIDE = { 0.27, 0.15, 0.13, 0.45 }       -- a row with no bar
    local stripeN = 0
    -- task 12 (owner, Dec 21): a "depends on the fight" spell with a kept
    -- window for this boss, on that window's own difficulty, is timed: its
    -- row points to WHEN YOU PRESS YOUR COOLDOWNS, and the fold's count,
    -- names and note leave it out
    local timedIDs = {}
    do
        local ct = (data.kind ~= "key") and NS.CooldownTiming and NS.CooldownTiming() or nil
        if type(ct) == "table" and ct.same and type(ct.ids) == "table" then timedIDs = ct.ids end
    end
    local function Timed(rr) return rr.id ~= nil and timedIDs[tonumber(rr.id)] == true end
    UI.EXEC_TIMED_NOTE = "Timed, see When you press"   -- the timing section is above (owner, Dec 23)
    local function RateRow(yy, rr, group)
        drawn.rows[#drawn.rows + 1] = { id = rr.id, group = group, y = yy }
        stripeN = stripeN + 1
        local row; row, yy = TakeRow(yy)
        Stripe(row, stripeN)
        -- two rows sharing a name are told apart by id, never merged
        local label = NS.RowLabel(rr, rr.name and (nameCount[rr.name] or 0) > 1)
        if rr.id then
            row.tile:Show()
            row.tile.icon:SetTexture(NS.SpellTexture and NS.SpellTexture(rr.id) or 134400)
            row.tile.icon:SetDesaturated(false)
            row.tile.frame:SetColorTexture(T.border[1], T.border[2], T.border[3], 0.9)
            row.spellID, row.spellLabel = rr.id, label
            T.WireSpellTip(row)
        end
        local you, typ, lo, hi = NS.RowCells(rr)
        local outside = (group == "below" or group == "above")
        local unit = rr.perFight and ((rr.mineUses == 1) and " use" or " uses") or ""
        -- [A 1.10.4] 14.6: the typical cell of a per-use row gains its unit
        local typU = rr.perFight and " uses" or ""
        local c2, c3, c4 = "", "", ""
        local hasBar = false
        row.hindsightBar = nil     -- a pooled row keeps no bar from its last use
        -- one expression for both: a row top players DO cast, too rarely
        -- for a rate, is never "not matched" (harness_refrare)
        local tag = rr.refRare and "rarely cast" or "not matched"
        if group == "own" then
            -- not compared: the player's figure and count, nothing else
            local n = math.floor((rr.mine or 0) * ((tonumber(data.window) or 0) / 60) + 0.5)
            c2 = T.hex(T.text2, "you ") .. T.hex(T.text, NS.FmtRate(rr.mine)) .. T.hex(T.text2, " a minute")
            c3 = T.hex(T.text2, NS.Plural(n, "cast"))
        elseif group == "notMatched" then
            c2 = T.hex(T.text2, "you ") .. T.hex(T.text, NS.FmtRate(rr.mine))
            c3 = T.hex(T.muted, tag)
            c4 = T.hex(T.muted, rr.identity and "same ability under another id?"
                or "not in the reference for this fight")
        elseif group == "noRange" then
            c2 = T.hex(T.text2, "you ") .. T.hex(T.text, NS.FmtRate(rr.mine))
            if rr.refRare then
                c3 = T.hex(T.muted, tag)
                c4 = T.hex(T.muted, "cast by top players, too rarely to compare")
            else
                c3 = T.hex(T.text2, "typical ") .. T.hex(T.blue, NS.FmtRate(rr.theirs))
                c4 = T.hex(T.muted, "no range: fewer than 5 top players cast it")
            end
        elseif group == "countUnknown" then
            -- the game set some aside without a time: how many came
            -- before the death isn't saved, so no figure and no verdict
            c2 = T.hex(T.text2, "you ") .. T.hex(T.muted, "not known")
            c3 = T.hex(T.text2, "typical ") .. T.hex(T.blue, typ .. typU)
            c4 = T.hex(T.muted, "some presses saved without a time")
        elseif group == "fight" then
            c2 = T.hex(T.text2, "you ") .. T.hex(T.text, you .. unit)
            c3 = T.hex(T.text2, "typical ") .. T.hex(T.blue, typ .. typU)
            c4 = T.hex(T.muted, Timed(rr) and UI.EXEC_TIMED_NOTE
                or (rr.raidDecides and "the raid decides this one" or "the fight decides this one"))
        elseif group == "variable" then
            -- [A 1.10.4] 14.1: no bar and no gold; the range in muted text
            c2 = T.hex(T.text2, "you ") .. T.hex(T.text, you .. unit)
            c3 = T.hex(T.text2, "typical ") .. T.hex(T.blue, typ .. typU)
            c4 = T.hex(T.muted, "8 in 10: " .. NS.Span(lo, hi))
        else
            c2 = T.hex(T.text2, "you ") .. T.hex(outside and T.gold or T.text, you .. unit)
            c3 = T.hex(T.text2, "typical ") .. T.hex(T.blue, typ .. typU)
            c4 = T.hex(T.text2, "8 in 10: ") .. T.hex(T.blue, NS.Span(lo, hi))
            hasBar = true
        end
        -- a row with no bar gives its reason the bar's column too, and a
        -- reason that still wraps makes the row taller, so it never runs
        -- into the next row (owner, Dec 23)
        if hasBar then
            Cells(row, nil, ROW_F, { T.hex(T.text, label), c2, c3, c4, "" },
                { "LEFT", "LEFT", "LEFT", "LEFT", "LEFT" })
        else
            Cells(row, nil, ROW_WIDE, { T.hex(T.text, label), c2, c3, c4 },
                { "LEFT", "LEFT", "LEFT", "LEFT" })
        end
        do
            local lines = 1
            for _, c in ipairs(row.cells or {}) do
                if c.GetNumLines and (c:GetText() or "") ~= "" then
                    lines = math.max(lines, tonumber(c:GetNumLines()) or 1)
                end
            end
            if lines > 1 then
                local extra = (lines - 1) * 16
                row:SetHeight(24 + extra)
                yy = yy - extra
            end
        end
        if rr.id and row.cells and row.cells[1] then
            row.cells[1]:ClearAllPoints()
            row.cells[1]:SetPoint("LEFT", row, "LEFT", 32, 0)
            row.cells[1]:SetWidth(math.floor(CONTENT_W * ROW_F[1]) - 36)
        end
        row.hindsightRate = { id = rr.id, group = group, you = you, typical = typ, lo = lo, hi = hi,
                              outside = outside, perFight = rr.perFight and true or false }
        if hasBar then
            local barX = 14          -- where a row starts (UI.lua, INSET)
            for k = 1, 4 do barX = barX + math.floor((CONTENT_W - 28) * ROW_F[k]) end
            local BARW = math.floor((CONTENT_W - 28) * ROW_F[5]) - 16
            local bl, bh, bt, by
            if rr.perFight then
                bl, bh, bt, by = rr.loUses, rr.hiUses, rr.theirUses, rr.mineUses
            else
                bl, bh, bt, by = rr.p10, rr.p90, rr.p50 or rr.theirs, rr.mine
            end
            -- [A 1.10.3 fix2, D1] the marker sits at its true position,
            -- even just past the band (the cooldown clamp to the band's
            -- edge is gone), and is gold only for a row in the below or
            -- above group: the bar takes `outside` from here and no longer
            -- compares the figure with the band itself.
            row.hindsightBar = T.RangeBar(content, { x = barX, y = yy + 23, w = BARW, h = 14,
                lo = bl, hi = bh, typical = bt, you = by, outside = outside, unit = BarUnit(rr) })
            -- no figure at a held mark's edge (owner, Dec 27): it was drawn
            -- over the track, and the "you" column gives the number
        end
        return yy
    end
    local function Names(list, max)
        local t = {}
        for i = 1, math.min(max, #list) do t[#t + 1] = tostring(list[i].name or list[i]) end
        local s = table.concat(t, ", ")
        if #list > max then s = s .. string.format(" and %d more", #list - max) end
        return s
    end
    local function Legend(yy)
        if legendDrawn then return yy end
        legendDrawn = true
        local _, lh = T.RangeLegend(content, 14, yy, FULL_W - 28)
        return yy - (lh or 16) - 4
    end

    -- ================================================================
    -- QUICK WINS > CASTING, DEEP DIVE (the Deep dive cleanup, Dec 26;
    -- look/screens/deepdive/DDCasting.html). The proof behind Quick Wins
    -- in Focus, one question a section, its answer on the line under it:
    --   1 "Are you pressing your cooldowns at the right time?"  the
    --     cooldown timeline, then the plan as time chips and "Copy note"
    --   2 a tank's "Is your mitigation up?"  Quick Wins' block 1 rows
    --   then "Are you casting enough of each spell?"  the below rows, in
    --     Quick Wins' order; above and inside folded
    --   then "Do you stop casting?"  the gap strip, then healing or damage
    --     done; "Not compared, and why" folded under it, one row a spell
    --     with its reason
    -- The chips and answers come from NS.CoachBoard, the blocks Focus
    -- shows, so the two can't disagree. Explanations are in each "?".
    -- Removed from this page: the lead card (THE SHORT VERSION), WHERE YOU
    -- DIFFER's counts and range-rule note, the plan's table and big note
    -- box, What you cast after what, CASTING PATTERN and its notes, WHEN
    -- YOU CAST IT, THE EVIDENCE cards, the opener, and the closing caption.
    -- Back as folds after the last section, each only with a finding for
    -- the pull (follow-up 1): What you cast after what, the opener, burst
    -- cooldowns together, cast volume and a tank's self-healing; a tank's
    -- mitigation card's rest under section 2.
    -- ================================================================
    local DD = UI.DD
    local dd = DD.Begin("EXECUTION")
    dd.role = role
    dd.focusWait = focusWait
    local function rich(x) return (type(x) == "table" and NS.CoachRichText) and NS.CoachRichText(x) or nil end
    local Clock = NS.Clock
    local num = 0
    local function Next() num = num + 1; return num end
    local function short(n)
        n = tonumber(n) or 0
        if n >= 1e6 then return string.format("%.1fM", n / 1e6) end   -- one decimal at most (owner, Dec 22)
        if n >= 1e3 then return string.format("%.0fK", n / 1e3) end
        return tostring(math.floor(n))
    end
    -- a row of two columns: a name, then its figures
    local function Pair(yy, left, right, id)
        local row; row, yy = TakeRow(yy)
        if id then
            row.tile:Show()
            row.tile.icon:SetTexture(NS.SpellTexture and NS.SpellTexture(id) or 134400)
            row.tile.icon:SetDesaturated(false)
            row.tile.frame:SetColorTexture(T.border[1], T.border[2], T.border[3], 0.9)
            row.spellID, row.spellLabel = id, left
            T.WireSpellTip(row)
        end
        Cells(row, nil, { 0.40, 0.60 }, { T.hex(T.text, left), right }, { "LEFT", "LEFT" })
        if id and row.cells and row.cells[1] then
            row.cells[1]:ClearAllPoints()
            row.cells[1]:SetPoint("LEFT", row, "LEFT", 32, 0)
            row.cells[1]:SetWidth(math.floor(CONTENT_W * 0.40) - 36)
        end
        return yy, row
    end
    -- a "Not compared, and why" row: the name, your figure when it is a
    -- rate row (the numbers stay), its reason tag, and the row's old
    -- detail (typical, 8 in 10, the identity question)
    local function NcRow(yy, it, fr)
        fr = fr or ROW_WIDE
        local rr, group = it.rr, it.group
        if rr then drawn.rows[#drawn.rows + 1] = { id = rr.id, group = group, y = yy } end
        local row; row, yy = TakeRow(yy)
        local label = rr and NS.RowLabel(rr, rr.name and (nameCount[rr.name] or 0) > 1) or it.name
        if it.id then
            row.tile:Show()
            row.tile.icon:SetTexture(NS.SpellTexture and NS.SpellTexture(it.id) or 134400)
            row.tile.icon:SetDesaturated(false)
            row.tile.frame:SetColorTexture(T.border[1], T.border[2], T.border[3], 0.9)
            row.spellID, row.spellLabel = it.id, label
            T.WireSpellTip(row)
        end
        local c2, c4 = "", ""
        if rr then
            local you, typ, lo, hi = NS.RowCells(rr)
            local unit = rr.perFight and ((rr.mineUses == 1) and " use" or " uses") or ""
            local typU = rr.perFight and " uses" or ""
            if group == "countUnknown" then
                c2 = T.hex(T.text2, "you ") .. T.hex(T.muted, "not known")
            elseif group == "notMatched" or group == "noRange" then
                c2 = T.hex(T.text2, "you ") .. T.hex(T.text, NS.FmtRate(rr.mine))
            else
                c2 = T.hex(T.text2, "you ") .. T.hex(T.text, you .. unit)
            end
            if group == "notMatched" then
                c4 = rr.identity and "same ability under another id?" or "not in the reference for this fight"
            elseif group == "noRange" then
                c4 = rr.refRare and "cast by top players, too rarely to compare"
                    or ("typical " .. NS.FmtRate(rr.theirs) .. ", fewer than 5 top players cast it")
            elseif group == "variable" then
                c4 = "typical " .. typ .. typU .. ", 8 in 10: " .. NS.Span(lo, hi)
            else
                c4 = "typical " .. typ .. typU
            end
        end
        Cells(row, nil, fr, { T.hex(T.text, label), c2, T.hex(T.muted, it.tag), T.hex(T.muted, c4) },
            { "LEFT", "LEFT", "LEFT", "LEFT" })
        if it.id and row.cells and row.cells[1] then
            row.cells[1]:ClearAllPoints()
            row.cells[1]:SetPoint("LEFT", row, "LEFT", 32, 0)
            row.cells[1]:SetWidth(math.floor(CONTENT_W * fr[1]) - 36)
        end
        row.hindsightNotCompared = it.tag
        row.hindsightReasonW = row.cellW and row.cellW[3]
        return yy
    end
    -- every row the tab knows, by id, with its group
    local rowOf = {}
    for _, key in ipairs(NS.EXEC_GROUP_ORDER) do
        for _, r0 in ipairs(groups[key] or {}) do
            local k = tostring(r0.id or r0.name)
            if not rowOf[k] then rowOf[k] = { rr = r0, group = key } end
        end
    end

    -- ---- 1. ARE YOU PRESSING YOUR COOLDOWNS AT THE RIGHT TIME? ----
    do
        y = DD.Settle(y)   -- an open fold above: its card first (DD.Settle)
        local top = y
        local help = { UI.DD_Q.cooldowns,
            "Each row is a cooldown. A blue box is when 9 in 10 top players press it on this boss; a dashed amber box is a window you missed.",
            "A solid bar is the cooldown active; stripes, recharging. \"Late\" is 10 s or more after a window closes.",
            "A window that closes after you died, or as the pull ended, isn't judged." }
        y = DD.Section(y, Next(), UI.DD_Q.cooldowns, { chip = winB and winB.chip, tone = winB and winB.tone, help = help })
        local answer
        local c = winB and winB.counts
        -- the top-player boxes you didn't press, with the spell ready
        -- (owner's review of cd1916b): "You didn't press Obsidian Scales
        -- at 1:43 or 2:11." Worked out first: a spell named here isn't
        -- named again in "You missed" (owner, Dec 27 evening: "missed
        -- Obsidian Scales at 1:40" and "didn't press Obsidian Scales at
        -- 1:43 or 2:11" in one answer). One sentence per spell, at the
        -- timeline's and Stay Alive's moments.
        local boxSaid, boxLines = {}, {}
        if data.kind ~= "key" then
            local okT, tl = pcall(NS.CooldownTimeline or function() end)
            -- only the cooldowns the count covers (card 2's rule, owner, Dec
            -- 27): a shorter one is never named under "2 of 2 on time"
            local counted = winB and winB.counted
            for _, r in ipairs(okT and type(tl) == "table" and tl.rows or {}) do
                local at = {}
                local boxes = (not counted or counted[tonumber(r.id) or r.id]) and r.boxes or {}
                for _, w in ipairs(boxes) do
                    if w.verdict == "not used" and not w.recharging then at[#at + 1] = Clock(math.max(0, w.t or w.a)) end
                end
                -- a row with several windows: the timeline's verdict covering
                -- each (owner's Sunday review, item 2), "Obsidian Scales, 1 of
                -- 3: not pressed at 1:43 or 2:11, on time 3:28.", and none of
                -- its windows again under "You missed" or "late". A kept
                -- window is told only on its own difficulty (c); a box always
                local nm = (NS.SpellName and NS.SpellName(r.id)) or ("spell " .. tostring(r.id))
                local told = c or #(r.windows or {}) == 0
                if r.multi and told and (not counted or counted[tonumber(r.id) or r.id]) then
                    boxLines[#boxLines + 1] = string.format("%s, %s.", nm, r.multi)
                    boxSaid[tonumber(r.id) or r.id] = "all"
                elseif #at > 0 then
                    local list = (#at == 1) and at[1] or (table.concat(at, ", ", 1, #at - 1) .. " or " .. at[#at])
                    boxLines[#boxLines + 1] = string.format("You didn't press %s at %s.", nm, list)
                    boxSaid[tonumber(r.id) or r.id] = true
                end
            end
        end
        if data.kind == "key" then
            answer = "Cooldown timing is compared on raid bosses only."
        elseif c and c.judged > 0 then
            answer = string.format("%d of %d on time.", c.onTime, c.judged)
            -- the wrong ones, by spell, in time order
            local order, by = {}, {}
            local wrong = {}
            for _, w in ipairs(winB.wrong or {}) do
                local said = boxSaid[tonumber(w.id) or w.id]
                if not (said == "all" or (w.verdict == "not used" and said)) then wrong[#wrong + 1] = w end
            end
            table.sort(wrong, function(a, b) return (a.a or 0) < (b.a or 0) end)
            for _, w in ipairs(wrong) do
                local k = tostring(w.name) .. "|" .. tostring(w.verdict)
                if not by[k] then
                    by[k] = { name = w.name, verdict = w.verdict, times = {} }
                    order[#order + 1] = by[k]
                end
                local at = (w.verdict == "late") and w.t or w.a
                by[k].times[#by[k].times + 1] = Clock(math.max(0, tonumber(at) or 0))
            end
            local missed, late = {}, {}
            for _, e in ipairs(order) do
                local s = e.name .. " at " .. table.concat(e.times, " and ")
                if e.verdict == "late" then late[#late + 1] = s else missed[#missed + 1] = s end
            end
            if #missed > 0 then answer = answer .. " You missed " .. table.concat(missed, " and ") .. "." end
            if #late > 0 then answer = answer .. " You pressed " .. table.concat(late, " and ") .. ", late." end
        elseif c and (c.recharging or 0) > 0 then
            -- every timed cooldown was recharging (never a miss, so never
            -- in "of N"): nothing to count
            answer = "Each was still recharging when top players press it. Saving it for that moment would have it ready."
        elseif c then
            -- "too" is a word the brief's answers never use (specsim L2;
            -- reached on Heroic pulls once their own windows shipped)
            answer = "The pull ended before any window could be judged."
        else
            -- no row on the timeline: its own line, as the tab said it
            local okT, tl = pcall(NS.CooldownTimeline or function() end)
            answer = (okT and TimingNone(tl)) or rich(winB and winB.line) or rich(winB and winB.why) or TIMING_NONE
        end
        if data.kind ~= "key" then
            dd.boxMissed = {}
            for _, s in ipairs(boxLines) do
                dd.boxMissed[#dd.boxMissed + 1] = s
                answer = (answer and answer ~= "") and (answer .. " " .. s) or s
            end
        end
        y = DD.Answer(y, answer)
        y = DrawCooldownTiming(y, data, true)
        if UI.timingDrawn and UI.timingDrawn.note then help[#help + 1] = UI.timingDrawn.note end
        -- the plan: one row of time chips under the timeline, in its section
        y = DrawNextPlan(y, data, help)
        y = DD.Close(top, y)
    end

    -- ---- 2. A TANK'S "IS YOUR MITIGATION UP?" ----
    if role == "TANK" then
        y = DD.Settle(y)   -- an open fold above: its card first (DD.Settle)
        local top = y
        local help = { UI.DD_Q.mitigation }
        for _, m in ipairs((mitB and mitB.more) or {}) do help[#help + 1] = rich(m) end
        if mitB and mitB.tone == "grey" and mitB.line then help[#help + 1] = rich(mitB.line) end
        y = DD.Section(y, Next(), UI.DD_Q.mitigation, { chip = mitB and mitB.chip, tone = mitB and mitB.tone, help = help })
        y = DD.Answer(y, rich(mitB and mitB.why) or rich(mitB and mitB.line) or "No mitigation of yours was measured on this pull.")
        local pct = function(x) return string.format("%d%%", math.floor((tonumber(x) or 0) * 100 + 0.5)) end
        for _, r in ipairs((mitB and mitB.rows) or {}) do
            local got = rowOf[tostring(r.id or r.name)]
            if r.uptime then
                local row
                y, row = Pair(y, r.name, T.hex(T.text2, "up ") .. T.hex(r.state == "below" and T.gold or T.text, pct(r.mine))
                    .. T.hex(T.text2, " of the time \194\183 top tanks typically ") .. T.hex(T.blue, pct(r.typical)), r.id)
                row.hindsightUptime = { id = r.id, mine = r.mine, typical = r.typical, state = r.state }
            elseif got then
                y = RateRow(y, got.rr, got.group)
            end
        end
        -- damage taken: context, not a verdict (tank view, 2026-09-30)
        local tc = data.tankContext
        if tc and tc.dtps and tc.refDtps and tc.refDtps > 0 then
            local pc = math.floor((tc.dtps / tc.refDtps - 1) * 100 + 0.5)
            local cmp = (pc > 0) and string.format(" (%d%% more)", pc) or (pc < 0) and string.format(" (%d%% less)", -pc) or ""
            y = DD.Line(y, string.format("Damage taken %dK a second \194\183 the reference tanks took %dK%s",
                math.floor(tc.dtps / 1000 + 0.5), math.floor(tc.refDtps / 1000 + 0.5), cmp))
        end
        y = DD.Close(top, y)
        -- THE MITIGATION CARD'S REST (follow-up 1 to the Deep dive cleanup).
        -- Its finding, your weakest button against top tanks' typical, is
        -- one of the rows above (the same uptime, worked out the same way,
        -- NS.TankUptime and NS.TankUptimeRef). What the card held besides:
        -- which button is weakest, how many top tanks' logs the figure
        -- rests on, and the time yours is counted over. Folded here, only
        -- when the card's weakest button is below top tanks' typical (the
        -- rows' own rule); its press-rate form only when casting is
        -- compared, since it is a cast rate.
        local sc = data.scores or {}
        local s = sc.mitigation or ((compared and sc.mitigationRate) or nil)
        local w = s and type(s.buttons) == "table" and s.buttons[1] or nil
        local below = false
        if w and sc.mitigation then
            below = (tonumber(w.mine) or 0) < (tonumber(w.ref) or 0)
                and math.floor(w.mine * 100 + 0.5) < math.floor(w.ref * 100 + 0.5)
        elseif w then
            local got = rowOf[tostring(w.id)]
            below = got ~= nil and got.group == "below"
        end
        if below then
            local nm = (NS.SpellName and NS.SpellName(w.id)) or ("spell " .. tostring(w.id))
            local summary
            if sc.mitigation then
                summary = string.format("Your weakest mitigation is %s, up %d%% of the time; top tanks typically %d%%.",
                    nm, math.floor(w.mine * 100 + 0.5), math.floor(w.ref * 100 + 0.5))
            else
                summary = string.format("Your least-pressed mitigation is %s, %s times a minute; top tanks typically %s.",
                    nm, NS.FmtRate(w.mine), NS.FmtRate(w.ref))
            end
            dd.extra = dd.extra or {}
            dd.extra[#dd.extra + 1] = { key = "dd.exec.mitigation", summary = summary }
            local open
            open, y = DD.Fold(y, "dd.exec.mitigation", "Mitigation", nil, summary)
            if open then
                local n = tonumber(s.samples)
                if sc.mitigation then
                    -- the card's own time (its "from your presses over N s")
                    local secs = tonumber(tostring(s.extra or ""):match("over (%d+)s"))
                    y = DD.Line(y, "Uptime, yours and top tanks', worked out from presses and how long each one lasts."
                        .. (secs and (" Yours over " .. Clock(secs) .. ".") or ""), T.text2)
                else
                    y = DD.Line(y, "Uptime couldn't be worked out, so this counts presses. Pressing as often as top tanks"
                        .. " doesn't prove the presses were spaced well.", T.text2)
                end
                if n and n > 0 then y = DD.Line(y, string.format("Top tanks' figure: %s.", NS.Plural(n, "log")), T.muted) end
                y = y - T.gap
            end
        end
    end

    -- ---- ARE YOU CASTING ENOUGH OF EACH SPELL? ----
    -- the help is the page's old notes, word for word (the unit caption,
    -- the one-cast rule), plus addition A's one line
    local castHelp = { UI.DD_Q.casting,
        (data.kind == "key") and "Casts a minute; a cooldown reads in uses this run."
            or "Casts a minute; a cooldown reads in uses this pull.",
        "A row counts as below or above only when it is at least one whole cast or use past top players'"
            .. " range. Closer than that, its mark can sit just outside the band; it stays white and is listed as inside.",
        "A cooldown with its own row on the timeline is judged there, not here." }
    if data.warnEncounter then castHelp[#castHelp + 1] = "Cast rates depend on the fight; openers and habits transfer." end
    if data.kind == "key" then
        castHelp[#castHelp + 1] = "A whole key, trash included. Rates show the shape of your mix; run lengths differ."
    end
    local ncItems = {}       -- "Not compared, and why": { name, tag, id }
    do
        y = DD.Settle(y)   -- an open fold above: its card first (DD.Settle)
        local top = y
        -- the below rows, biggest gap first, as Quick Wins lists them
        local list, seen, also = {}, {}, {}
        if compared then
            local keep = (NS.CoachCastKeep and NS.CoachCastKeep(role, pull, prof)) or function() return true end
            local okC, crows = pcall(NS.CoachCastRows or function() return {} end, data, keep)
            for _, cr in ipairs(okC and crows or {}) do
                local got = rowOf[tostring(cr.id or cr.name)]
                if cr.state == "below" and got and got.group == "below" and not seen[got.rr] then
                    seen[got.rr] = true
                    list[#list + 1] = got.rr
                end
            end
            -- A ROW BELOW THAT FOCUS DOESN'T COUNT FOR THIS ROLE (a cooldown
            -- counted in uses, or one the role's check leaves out) is in its
            -- own fold under the section (owner's review of cd1916b: Deep
            -- dive's "below" count always equals Focus's)
            for _, rr in ipairs(groups.below) do
                if not seen[rr] then seen[rr] = true; also[#also + 1] = rr end
            end
        end
        -- on a compared pull the chip counts the rows below that Focus
        -- counts (the drawing's "4 below", NS.CoachCastRows with the role's
        -- keep: Focus's own count), so it never disagrees with Focus or
        -- with the answer under it
        local chip, tone = rateB and rateB.chip, rateB and rateB.tone
        if compared then
            if #list > 0 then chip, tone = string.format("%d below", #list), "amber"
            else chip, tone = "On track", "green" end
        end
        y = DD.Section(y, Next(), UI.DD_Q.casting, { chip = chip, tone = tone, help = castHelp })
        if compared then
            -- what the counts rest on (the lead's basis), in the "?"
            local lb = sum.lead and sum.lead.basis
            if lb and lb ~= "" then castHelp[#castHelp + 1] = lb end
            dd.below = {}
            if #list == 0 and #also > 0 then
                y = DD.Answer(y, "No spell counted for your role is below top players' range.")
            elseif #list == 0 then
                y = DD.Answer(y, "No spell is below top players' range.")
            elseif #list == 1 then
                y = DD.Answer(y, string.format("1 spell below top players' range: %s.", tostring(list[1].name)))
            else
                y = DD.Answer(y, string.format("%d spells below top players' range. %s is the biggest gap.", #list,
                    tostring(list[1].name)))
            end
            if data.allOver then castHelp[#castHelp + 1] = data.allOver end
            for _, line in ipairs(loud) do y = DD.Line(y, line, T.text) end
            -- the rows' unit stays on the page (every number has its unit,
            -- WORKING_RULES rule 3), in the "?" too
            if #list > 0 then y = DD.Line(y, castHelp[2], T.muted) end
            if #list > 0 then y = Legend(y) end
            for _, rr in ipairs(list) do
                dd.below[#dd.below + 1] = rr.id
                y = RateRow(y, rr, "below")
            end
        else
            -- not compared: the lead's sentence is the answer, its reason
            -- (the tab's own caveat line, word for word) the line under it,
            -- and your own figures, folded
            -- the tab compares but Focus doesn't (follow-up 2): Focus's line
            local lead = sum.lead or {}
            if sum.state == "compared" then lead = { template = "focus", text = focusWait or "Casting isn't compared on this pull" } end
            drawn.lead = { y = y, template = lead.template, text = lead.text, basis = lead.basis }
            local t0 = (lead.text and lead.text ~= "") and lead.text or "Casting isn't compared on this pull"
            y = DD.Answer(y, t0 .. (t0:find("[%.!?]$") and "" or "."))
            if lead.basis and lead.basis ~= "" then y = DD.Line(y, lead.basis, T.text) end
            for _, line in ipairs(loud) do
                if line ~= lead.basis then y = DD.Line(y, line, T.text) end
            end
        end
        -- a consumable top players use, that you didn't (screenshot fix 13),
        -- set apart from the rows with the potion's icon so it doesn't read
        -- as one more row (owner's review of cd1916b)
        do
            local said, first = {}, true
            for _, e in ipairs(data.otherTree or {}) do
                if e.consumable and e.topUse and not e.proc and not said[e.name] then
                    said[e.name] = true
                    if first then y = y - 12; first = false end
                    local tex = (e.id and NS.SpellTexture and NS.SpellTexture(e.id)) or 134400
                    local ic = DD.Take("execPotIcon", function() return T.Fill(content, T.text, 1, "ARTWORK") end)
                    ic:SetTexture(tex)
                    ic:SetVertexColor(1, 1, 1, 1)
                    ic:SetSize(20, 20)
                    ic:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y + 3)
                    local yy = y
                    y = DD.Line(y, string.format("Top players use %s. You didn't.", e.name), T.text,
                        INSET + 30, CONTENT_W - 2 * INSET - 30)
                    y = y - 6
                    dd.potions = dd.potions or {}
                    dd.potions[#dd.potions + 1] = { name = e.name, icon = tex, y = yy, iconFrame = ic }
                end
            end
        end
        -- the identity caveats stay on screen, tagged (14.14, ruling 1.2)
        local function Caveat(text)
            local w; w, y = TakeNote(y, text, T.text)
            if type(w) == "table" then
                w.hindsightIdentity = true
                if w.left then w.left.hindsightIdentity = true end
            end
        end
        if data.identityMismatches and #data.identityMismatches > 0 then
            local names, seenN = {}, {}
            for _, m in ipairs(data.identityMismatches) do
                for _, id in ipairs({ m.referenceID, m.observedID }) do
                    local nm = id and (SpellName and SpellName(id) or ("Spell " .. tostring(id)))
                    if nm and not seenN[nm] then seenN[nm] = true; names[#names + 1] = nm end
                end
            end
            Caveat(string.format(
                "%d spell %s could not be reconciled between your cast log and"
                .. " top players' logs, so %s excluded from the comparison: %s. This"
                .. " is an identity limitation, not a behaviour finding.",
                #data.identityMismatches,
                #data.identityMismatches == 1 and "identity" or "identities",
                #data.identityMismatches == 1 and "it was" or "they were",
                table.concat(names, ", ")))
        end
        if data.suspectedIdentity and #data.suspectedIdentity > 0 then
            -- two rows that are probably one button: a question with the
            -- command to answer it, never merged automatically
            local s1 = data.suspectedIdentity[1]
            local more = #data.suspectedIdentity - 1
            Caveat(string.format(
                "Possible identity difference: top players cast %s at %.1f/min"
                .. " and you cast %s at %.1f/min, but neither casts the other."
                .. " These may be one ability under two ids.%s"
                .. "  Confirm with /hind replaces %d %d, or ignore this if they"
                .. " really are different abilities.",
                tostring(s1.referenceName), tonumber(s1.referenceRate) or 0,
                tostring(s1.observedName), tonumber(s1.observedRate) or 0,
                more > 0 and string.format(" (%d other pair%s like this.)",
                    more, more == 1 and "" or "s") or "",
                s1.referenceID, s1.observedID))
        end
        y = DD.Close(top, y)
        -- the rest, folded
        local open
        dd.alsoBelow = {}
        if compared and #also > 0 then
            for _, rr in ipairs(also) do dd.alsoBelow[#dd.alsoBelow + 1] = rr.id end
            open, y = DD.Fold(y, "dd.exec.alsoBelow", "Also below, not counted for your role", #also, Names(also, 4))
            if open then
                y = Legend(y)
                for _, rr in ipairs(also) do y = RateRow(y, rr, "below") end
                y = y - T.gap
            end
        end
        if compared then
            if #groups.above > 0 then
                open, y = DD.Fold(y, "dd.exec.above", GROUP_TITLE.above, #groups.above, Names(groups.above, 4))
                if open then
                    y = Legend(y)
                    for _, rr in ipairs(groups.above) do y = RateRow(y, rr, "above") end
                    y = y - T.gap
                end
            end
            -- the one-cast rule in the title again (owner, Dec 28)
            open, y = DD.Fold(y, "dd.exec.inside", "Inside their range, or within one cast", #groups.inside,
                (#groups.inside > 0) and Names(groups.inside, 4) or "None on this pull")
            if open then
                if #groups.inside > 0 then y = Legend(y) end
                for _, rr in ipairs(groups.inside) do y = RateRow(y, rr, "inside") end
                y = y - T.gap
            end
        else
            local cast, none = {}, {}
            for _, rr in ipairs(groups.own) do
                if (rr.mine or 0) > 0 then cast[#cast + 1] = rr else none[#none + 1] = rr end
            end
            open, y = DD.Fold(y, "dd.exec.own", GROUP_TITLE.own, #cast, (#cast > 0) and Names(cast, 4) or "Nothing on this pull")
            if open then
                for _, rr in ipairs(cast) do y = RateRow(y, rr, "own") end
                y = y - T.gap
            end
            if #none > 0 then
                open, y = DD.Fold(y, "dd.exec.ownNone", "No casts recorded in the time counted", #none, Names(none, 4))
                if open then
                    for _, rr in ipairs(none) do y = RateRow(y, rr, "own") end
                    y = y - T.gap
                end
            end
        end
    end

    -- the "Not compared, and why" rows, one a spell, each with its reason
    -- tag (addition C: "varies" is "top players vary too much"). A rate
    -- row keeps its own figure. Every spell is named once: one `seen` set
    -- covers the rows and the notes (14.14). The fold's old notes, word
    -- for word, are its section's "?".
    local ncHelp = {}
    do
        local seen = {}
        -- NOT LISTED: a spell that fires by itself or is logged with another
        -- cast. The player can't press it (owner's review of cd1916b); its
        -- note stays in the "?", and the fold counts only what it shows
        local UNPRESSABLE = { ["fires by itself"] = true, ["logged with another cast"] = true }
        dd.ncLeftOut = {}
        -- sum: the item's group in the fold's summary, a noun (owner, Dec
        -- 26, after 5b0e1b9: "3 you don't have, 1 consumable", never "1 10
        -- of 20 top players use it"); else its reason
        local function add(name, tag, id, rr, group, sum)
            name = tostring(name or ("Spell " .. tostring(id)))
            if seen[name] then return false end
            seen[name] = true
            if UNPRESSABLE[tag] then
                dd.ncLeftOut[#dd.ncLeftOut + 1] = { name = name, tag = tag, id = id }
                return true
            end
            ncItems[#ncItems + 1] = { name = name, tag = tag, id = id, rr = rr, group = group, sum = sum }
            return true
        end
        -- the fight decides: interrupts, taunts, movement, and contextual
        -- the raid decides: Bloodlust, Soulstone and utility (owner, Dec 27)
        local sit, ctxNames, raidNames = 0, {}, {}
        for _, rr in ipairs(groups.fight) do
            if rr.raidDecides then
                if add(rr.name, "the raid decides", rr.id, rr, "fight") then
                    raidNames[#raidNames + 1] = tostring(rr.name or rr.id)
                end
            elseif add(rr.name, "the fight decides", rr.id, rr, "fight") then
                if rr.kind == "contextual" then ctxNames[#ctxNames + 1] = tostring(rr.name or rr.id)
                else sit = sit + 1 end
            end
        end
        if #raidNames > 0 then
            ncHelp[#ncHelp + 1] = table.concat(raidNames, ", ") .. ": the raid decides when "
                .. (#raidNames == 1 and "this goes" or "these go") .. " out, so "
                .. (#raidNames == 1 and "it is" or "they are") .. " shown and not compared."
        end
        if sit > 0 and #ctxNames == 0 then
            ncHelp[#ncHelp + 1] = "Interrupts, taunts and movement: assignments and positioning decide these, so they"
                .. " are shown and not compared."
        elseif sit == 0 and #ctxNames > 0 then
            ncHelp[#ncHelp + 1] = "How often top players cast these changes a lot from one boss to the next, so they"
                .. " are shown and not compared."
        elseif sit > 0 then
            ncHelp[#ncHelp + 1] = "Interrupts, taunts and movement: assignments and positioning decide some of these."
                .. " How often top players cast " .. table.concat(ctxNames, ", ") .. " changes a lot"
                .. " from one boss to the next. All are shown and not compared."
        end
        for _, rr in ipairs(groups.notMatched) do
            add(rr.name, rr.refRare and "rarely cast" or "not matched", rr.id, rr, "notMatched")
        end
        for _, rr in ipairs(groups.noRange) do
            add(rr.name, rr.refRare and "rarely cast" or "no range", rr.id, rr, "noRange")
        end
        for _, rr in ipairs(groups.variable or {}) do add(rr.name, "top players vary too much", rr.id, rr, "variable") end
        if #(groups.variable or {}) > 0 then
            ncHelp[#ncHelp + 1] = "Top players' own figures for these are spread wider than their"
                .. " typical figure, so none of yours is called below or above their range."
        end
        for _, rr in ipairs(groups.countUnknown or {}) do add(rr.name, "count not known", rr.id, rr, "countUnknown") end
        if #(groups.countUnknown or {}) > 0 then
            ncHelp[#ncHelp + 1] = "The game set some of these presses aside without saving when,"
                .. " so how many came before you died isn't known. None of them is called below."
        end
        local procs, echoes, dropped, others = {}, {}, {}, {}
        for _, e in ipairs(data.otherTree or {}) do
            if e.proc and add(e.name, "fires by itself", e.id) then procs[#procs + 1] = tostring(e.name) end
        end
        for _, e in ipairs(data.notDecisions or {}) do
            local nm = e.name or ("spell " .. tostring(e.id))
            if e.kind == "echo" and e.withName then
                if add(nm, "logged with another cast", e.id) then
                    echoes[#echoes + 1] = tostring(nm) .. " (logged with " .. e.withName .. ")"
                end
            elseif add(nm, "fires by itself", e.id) then
                echoes[#echoes + 1] = tostring(nm) .. " (triggered by other casts)"
            end
        end
        for _, id in ipairs(data.refDroppedIds or {}) do
            local nm = SpellName and SpellName(id) or ("Spell " .. tostring(id))
            if add(nm, "fires by itself", id) then dropped[#dropped + 1] = nm end
        end
        -- a consumable top players use, that you didn't, has its own line
        -- above. Any other consumable is never "you don't have it": anyone
        -- can use a potion (owner's review of cd1916b). It reads how many
        -- top players use it when the reference says, else that they vary
        local nLogs = tonumber(data.castSamples) or 0
        for _, e in ipairs(data.otherTree or {}) do
            if e.consumable and not e.proc and not e.topUse then
                local u = tonumber(e.users)
                add(e.name, (u and nLogs > 0 and u <= nLogs) and string.format("%d of %d top players use it", u, nLogs)
                    or "top players vary too much", e.id, nil, nil, "consumable")
            elseif not e.proc and not e.consumable and add(e.name, "you don't have it", e.id, nil, nil, "you don't have") then
                others[#others + 1] = tostring(e.name)
            end
        end
        if #procs > 0 then
            ncHelp[#ncHelp + 1] = string.format("Triggered by your other casts rather than pressed: %s. It fired for you"
                .. " too; top players' logs count it as a cast.", table.concat(procs, ", "))
        end
        if #echoes > 0 then
            ncHelp[#ncHelp + 1] = string.format("Recorded alongside another cast rather than pressed on its own: %s.",
                table.concat(echoes, ", "))
        end
        if #dropped > 0 then
            ncHelp[#ncHelp + 1] = string.format(
                "%s in top players' logs %s not something a player casts (procs and"
                .. " spawned effects the log counts anyway), so %s excluded%s.",
                #dropped .. (#dropped == 1 and " ability" or " abilities"),
                #dropped == 1 and "was" or "were",
                #dropped == 1 and "it is" or "they are",
                ": " .. table.concat(dropped, ", "))
        end
        if #others > 0 then
            ncHelp[#ncHelp + 1] = string.format("Cast by top players and not available to you: %s. That covers the other"
                .. " hero tree, trinkets and racials; this can't tell which.", table.concat(others, ", "))
        end
    end

    -- ---- DO YOU STOP CASTING? ----
    do
        y = DD.Settle(y)   -- an open fold above: its card first (DD.Settle)
        local top = y
        local gB = NS.CoachGapsBlock and NS.CoachGapsBlock(pull, data, prof) or nil
        local help = { UI.DD_Q.gaps,
            "A gap is time with nothing cast or channelled, counted to your death. Each mark is a gap over 3 s." }
        if healerView then help[#help + 1] = "For a healer, some gaps are time with nothing to respond to." end
        if gB and gB.tone == "grey" and gB.line then help[#help + 1] = rich(gB.line) end
        -- PX2: what the healing figure can and can't see, word for word;
        -- no overheal claim where the client can't report overheal
        if healerView then
            help[#help + 1] = data.overhealUnavailable
                and "This sees what you cast and how much you healed - not who you healed or whether they needed it. Target choice is most of healing and none of it is here."
                or "This sees what you cast and how much of it overhealed - not who you healed or whether they needed it. Target choice is most of healing and none of it is here."
        end
        -- the folded "Not compared, and why" sits in this section: its notes
        for _, w in ipairs(ncHelp) do help[#help + 1] = w end
        y = DD.Section(y, Next(), UI.DD_Q.gaps, { chip = gB and gB.chip, tone = gB and gB.tone, help = help })
        local spans = gB and gB.gaps or nil
        local answer
        if spans and #spans > 0 then
            local L1 = gB.longest and gB.longest[1]
            answer = string.format("You went more than 3 s without casting %s.", NS.Plural(#spans, "time"))
            if L1 then answer = answer .. string.format(" The longest: %.1f s at %s.", L1.len, Clock(L1.at)) end
        elseif gB and gB.tone == "green" then
            answer = rich(gB.line) or rich(gB.why) or "You never went more than 3 s without casting."
        else
            -- card 3 not compared for the spec has no line (item 10): no gap
            -- over 3 s to say
            answer = rich(gB and gB.line) or (gB and gB.tone == "grey" and gB.chip == "Not compared yet"
                and "You never went more than 3 s without casting.") or "Gaps are compared on raid bosses only."
        end
        y = DD.Answer(y, answer)
        dd.gaps = {}
        if spans and #spans > 0 and (tonumber(gB.stop) or 0) > 0 then
            local stop = tonumber(gB.stop)
            local W = CONTENT_W - 2 * INSET
            local track = DD.Take("gapTrack", function() return T.Fill(content, T.border, 1, "ARTWORK") end)
            track:SetColorTexture(T.border[1], T.border[2], T.border[3], 1)
            track:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y - 2)
            track:SetSize(W, 10)
            track.hindsightStrip = { stop = stop, died = gB.died and true or false }
            for _, sp in ipairs(spans) do
                local seg = DD.Take("gapSeg", function() return T.Fill(content, T.text2, 0.75, "OVERLAY") end)
                seg:SetColorTexture(T.text2[1], T.text2[2], T.text2[3], 0.75)
                local x = math.floor(W * (sp.at / stop))
                seg:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + x, y - 2)
                seg:SetSize(math.max(2, math.floor(W * (sp.len / stop))), 10)
                seg.hindsightSpan = { at = sp.at, len = sp.len }
                dd.gaps[#dd.gaps + 1] = { at = sp.at, len = sp.len }
            end
            -- every gap shown is labelled under the strip: "4.6 s at 1:55".
            -- Labels go in lanes, 16 px apart: each takes the first lane
            -- whose last label ends before it starts, so none overlap.
            dd.gapLabels, dd.gapLabelBoxes = {}, {}
            local order = {}
            for _, sp in ipairs(spans) do order[#order + 1] = sp end
            table.sort(order, function(a, b) return a.at < b.at end)
            local LBL_W, LANE_H, laneEnd = 92, 16, {}
            for _, sp in ipairs(order) do
                local text = string.format("%.1f s at %s", sp.len, Clock(sp.at))
                local x = math.floor(W * (sp.at / stop))
                x = math.max(0, math.min(W - LBL_W, x - 20))
                local lane = 1
                while laneEnd[lane] and laneEnd[lane] > x - 6 do lane = lane + 1 end
                laneEnd[lane] = x + LBL_W
                local fs = DD.Label(12)
                local ly = y - 16 - (lane - 1) * LANE_H
                fs:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + x, ly)
                fs:SetWidth(LBL_W + 8)
                fs:SetText(T.hex(T.text2, text))
                dd.gapLabels[#dd.gapLabels + 1] = text
                dd.gapLabelBoxes[#dd.gapLabelBoxes + 1] = { text = text, x = x, w = LBL_W, lane = lane, y = ly }
            end
            local extra = (math.max(1, #laneEnd) - 1) * LANE_H
            dd.gapLanes = math.max(1, #laneEnd)
            local a0 = DD.Label(12)
            a0:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y - 32 - extra)
            a0:SetWidth(60)
            a0:SetText(T.hex(T.muted, "0:00"))
            local a1 = DD.Label(12)
            a1:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + W - 120, y - 32 - extra)
            a1:SetWidth(120)
            if a1.SetJustifyH then a1:SetJustifyH("RIGHT") end
            dd.gapAxis = (gB.died and "died " or "") .. Clock(stop)
            dd.gapStop = stop
            a1:SetText(T.hex(T.muted, dd.gapAxis))
            y = y - 52 - extra
        end
        -- X1 (rulings 005, 007): one neutral row, only when the reference
        -- carries top players' gap range AND GapCheck lists this spec. No
        -- colour, no verdict. Its caveat is the row's hover, word for word.
        local g = data.gapRef
        if g then
            local r; r, y = TakeRow(y)
            r.left:SetText("Time in gaps over 2s, a minute")
            -- both difficulties, always; after a death the figure runs to
            -- it and says so. Top players' range only when every guard
            -- held; otherwise one "I don't know" line.
            local shown = g.p10 and g.p90 and not g.withheld
            r.right:SetText(T.hex(T.text, string.format("%.1fs", g.mine or 0))
                .. T.hex(T.muted, " " .. tostring(g.mineDiff or "")
                    .. (g.untilDeath and (", until you died at " .. mmss(g.untilDeath)) or "")
                    .. (shown and (string.format("  \194\183  top players %.1f to %.1fs", g.p10, g.p90)
                        .. (g.refDiff and (" " .. g.refDiff) or "")) or "")))
            local caveat = string.format("Checked against combat logs on %d %s of this spec.",
                    g.checked or 0, (g.checked == 1) and "pull" or "pulls")
                .. " Counted the same way for both, after an assumed 1.0 s global cooldown."
                .. " Their time includes this boss's downtime. This can't see why a gap happened."
                .. (healerView and " For a healer, some gaps are time with nothing to respond to." or "")
                .. " Gaps of a minute or more are left out on both sides."
            if shown and NS.RangeHover then
                NS.RangeHover(r, { n = g.n }, caveat)
            elseif r.EnableMouse and r.SetScript then
                r.hindsightRangeText = caveat
                r:EnableMouse(true)
                r:SetScript("OnEnter", function(self)
                    if not GameTooltip then return end
                    T.TipOwner(self, "ANCHOR_TOP")
                    GameTooltip:ClearLines()
                    GameTooltip:AddLine(self.hindsightRangeText or "", 0.8, 0.8, 0.85, true)
                    GameTooltip:Show()
                end)
                r:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
            end
            if not shown and g.unknown then y = DD.Line(y, g.unknown) end
        end
        -- one line: what you did, from the game's meter
        local dm = type(pull) == "table" and pull.dm or nil
        local line, meterNote, overLine
        if healerView then
            local hd = tonumber(data.healingDone) or (dm and tonumber(dm.healing))
            local hps = tonumber(data.healingPerSec) or (dm and tonumber(dm.healingPerSec))
            if hd then
                line = "Healing done " .. short(hd) .. (hps and (", " .. short(hps) .. " a second.") or ".")
                if data.overhealUnavailable then
                    line = line .. " Who you healed and overheal can't be read on this patch."
                end
                -- [F1 1.10.3] the per-second figure is the meter's, over its
                -- own window: when that isn't the pull, say what it counted
                local dur = tonumber(data.duration) or 0
                local meterSecs = (hps and hps > 0) and hd / hps or nil
                if meterSecs and dur > 0 and math.abs(meterSecs - dur) > math.max(5, dur * 0.03) then
                    meterNote = string.format("The game's meter counted %s of this %s %s.", mmss(meterSecs), mmss(dur),
                        (data.kind == "key") and "run" or "pull")
                end
            end
            -- a client that still reports overheal (not this patch)
            if not data.overhealUnavailable then
                local oh = data.scores and data.scores.overheal
                if oh then
                    overLine = string.format("Healing that landed on full health %.0f%%", (oh.pct or 0) * 100)
                        .. (oh.refPct and string.format(", vs %.0f%%", oh.refPct * 100) or "")
                    if oh.worst then
                        local nm = NS.SpellName and NS.SpellName(oh.worst.id) or ("spell " .. tostring(oh.worst.id))
                        overLine = overLine .. string.format(". Most overhealed: %s, %.0f%% over", nm, (oh.worst.pct or 0) * 100)
                            .. (oh.worst.refPct and string.format(", they run %.0f%%", oh.worst.refPct * 100) or "")
                    end
                    overLine = overLine .. "."
                else
                    -- say what was actually seen: three faults, three lines
                    local d = type(pull) == "table" and pull.healDiag or nil
                    if not d or (d.seen or 0) == 0 then
                        overLine = "No healing recorded this pull."
                            .. " Heal tracking runs only for healers, and only"
                            .. " between pull start and end."
                    elseif (d.kept or 0) > 0 then
                        overLine = "Healing was recorded but none of it overhealed."
                    elseif (d.secret or 0) > 0 then
                        overLine = string.format(
                            "Healing happened (%d events) but the client returned"
                            .. " the amounts as protected values, so none of it"
                            .. " could be measured.", d.seen)
                    else
                        overLine = string.format(
                            "%d heal events were seen, none from you - so there is"
                            .. " nothing of yours to measure.", d.seen)
                    end
                end
            end
        else
            local dmg, dps = dm and tonumber(dm.damage), dm and tonumber(dm.damagePerSec)
            if dmg then line = "Damage done " .. short(dmg) .. (dps and (", " .. short(dps) .. " a second.") or ".") end
        end
        if line then
            y = DD.Line(y, line, T.text)
            dd.doneLine = line
        end
        if meterNote then y = DD.Line(y, meterNote, T.muted) end
        if overLine then y = DD.Line(y, overLine) end
        y = DD.Close(top, y)
        -- not compared, and why: folded, one row a spell with its reason
        local parts = {}
        local byTag, tagOrder = {}, {}
        local PLURAL = { consumable = "consumables" }
        for _, it in ipairs(ncItems) do
            local k = it.sum or it.tag
            if not byTag[k] then byTag[k] = 0; tagOrder[#tagOrder + 1] = k end
            byTag[k] = byTag[k] + 1
        end
        for _, k in ipairs(tagOrder) do
            parts[#parts + 1] = byTag[k] .. " " .. ((byTag[k] > 1 and PLURAL[k]) or k)
        end
        dd.ncSummary = parts
        local open
        open, y = DD.Fold(y, "dd.exec.notcompared", "Not compared, and why", #ncItems,
            (#ncItems > 0) and table.concat(parts, ", ") or "Nothing was left out")
        dd.notCompared = ncItems
        if open then
            -- THE REASON COLUMN FITS ITS LONGEST REASON (owner's review of
            -- cd1916b: "top players vary too much" wrapped into the next row
            -- at 13 of the row's width). The name and your figure keep theirs
            local tagW = 0
            for _, it in ipairs(ncItems) do tagW = math.max(tagW, T.SafeWidth(it.tag, T.type.body)) end
            local f3 = math.max(ROW_WIDE[3], math.min(0.30, (tagW + 16) / (CONTENT_W - 2 * INSET)))
            local fr = { ROW_WIDE[1], ROW_WIDE[2], f3, 1 - ROW_WIDE[1] - ROW_WIDE[2] - f3 }
            for _, it in ipairs(ncItems) do y = NcRow(y, it, fr) end
            y = y - T.gap
        end
    end

    -- ================================================================
    -- THE BLOCKS THAT CARRIED A FINDING (follow-up 1 to the Deep dive
    -- cleanup, Dec 26). bb6444a took them off this page; each is back as a
    -- fold after the last section, drawn only when it has a finding for
    -- this pull, the finding its one-line summary. The rows inside are the
    -- old blocks' own. A tank's mitigation card is under section 2.
    --   What you cast after what  a follow-up 20 points or more under top
    --                             players' (data.follows), on a pull whose
    --                             casting is compared
    --   Your opener               where it first differs from one top
    --                             player's (NS.OpenerLine); not a healer's
    --   Burst cooldowns together  NS.BurstDrift's pair (damage dealers), and
    --                             NS.ItemBurst's potion and trinket lines
    --                             (every role, owner, Dec 27)
    --   Cast volume               at least one whole cast under the card's
    --                             reference, on a compared pull
    --   Self-healing              a tank's share healed back under top
    --                             tanks', on a compared pull
    -- ================================================================
    dd.extra = dd.extra or {}
    local function numOf(x) return x and tonumber(tostring(x):match("[%d%.]+")) end
    local function Extra(key, title, count, summary)
        dd.extra[#dd.extra + 1] = { key = key, summary = summary }
        local open
        open, y = DD.Fold(y, key, title, count, summary)
        return open
    end

    -- ---- what you cast after what ----
    do
        local nLogs = tonumber(data.castSamples) or 0
        local follows = (compared and nLogs >= NS.LEAD_MIN_LOGS and data.follows) or {}
        local nRows = math.min(5, #follows)
        if nRows > 0 then
            local f1 = follows[1]
            local summary = string.format("After %s, top players cast %s next %d%% of the time. You: %d%%.",
                tostring(f1.aName), tostring(f1.bName), f1.theirs or 0, f1.mine or 0)
            if Extra("dd.exec.sequences", "What you cast after what", nRows, summary) then
                -- what the shares rest on, in 1.10.2's words (fix1 item 12)
                y = DD.Line(y, string.format("Share of casts, pooled across %d top players' cast logs.", nLogs), T.text2)
                local SQ_F = { 0.40, 0.25, 0.35 }
                for i = 1, nRows do
                    local fu = follows[i]
                    drawn.seq = drawn.seq + 1
                    local row; row, y = TakeRow(y)
                    Stripe(row, i)
                    if fu.bID then
                        row.tile:Show()
                        row.tile.icon:SetTexture(NS.SpellTexture and NS.SpellTexture(fu.bID) or 134400)
                        row.tile.icon:SetDesaturated(false)
                        row.tile.frame:SetColorTexture(T.border[1], T.border[2], T.border[3], 0.9)
                        row.spellID, row.spellLabel = fu.bID, fu.bName
                        T.WireSpellTip(row)
                    end
                    Cells(row, nil, SQ_F, {
                        string.format("after %s  %s", T.hex(T.text2, fu.aName), T.hex(T.text, fu.bName)),
                        T.hex(T.text2, "you ") .. T.hex(T.text, fu.mine .. "%")
                            .. (fu.myN and T.hex(T.muted, string.format(" of your %d %s",
                                fu.myN, fu.myN == 1 and "cast" or "casts")) or ""),
                        T.hex(T.text2, "top players ") .. T.hex(T.blue, fu.theirs .. "%"),
                    }, { "LEFT", "LEFT", "LEFT" })
                    if fu.bID and row.cells and row.cells[1] then
                        row.cells[1]:ClearAllPoints()
                        row.cells[1]:SetPoint("LEFT", row, "LEFT", 32, 0)
                        row.cells[1]:SetWidth(math.floor(CONTENT_W * SQ_F[1]) - 36)
                    end
                    row.hindsightSeq = { a = fu.aID, b = fu.bID }
                end
                y = DD.Line(y, "Procs are only partly visible to addons; a difference may have a reason this can't see.",
                    T.muted)
                y = y - T.gap
            end
        end
    end

    -- ---- your opener ----
    -- a healer's first casts follow the fight's damage, so a healer has none
    if type(data.opener) == "table" and role ~= "HEALER" and not healerView then
        local first
        for i, o in ipairs(data.opener) do
            if not o.weak and not o.same and not o.noCast then first = i; break end
        end
        if first then
            local nPos = math.min(15, #data.opener)
            -- NS.OpenerLine's words: one top player's opener, and "{k} of
            -- {N}" only when known (14.21(2))
            local open = Extra("dd.exec.opener", "Opener", nPos, NS.OpenerLine(data.opener, data.samples))
            -- the summary is a sequence fact: tagged, as the old summary line was
            local fr = UI.ddDrawn and UI.ddDrawn.folds[#UI.ddDrawn.folds]
            if fr and fr.fold and fr.fold.detail then fr.fold.detail.hindsightOpener = true end
            if open then
                local bits = {}
                if data.prePull and data.prePull > 0 then
                    bits[#bits + 1] = string.format("%s from before the pull (the ten seconds before combat count)",
                        NS.Plural(data.prePull, "position"))
                end
                if data.openerVariesAfter and data.openerVariesAfter >= 1 then
                    bits[#bits + 1] = string.format("the parses agree through position %d, then it is preference",
                        data.openerVariesAfter)
                end
                if data.openerDropped then bits[#bits + 1] = "toys, trinkets and raid buffs left out" end
                if #bits > 0 then y = DD.Line(y, table.concat(bits, "  \194\183  "), T.muted) end
                OP_F = { 0.07, 0.31, 0.31, 0.13, 0.18 }
                local hr; hr, y = TakeRow(y)
                Cells(hr, nil, OP_F, { T.hex(T.muted, "#"), T.hex(T.muted, "TOP PARSE"), T.hex(T.muted, "YOUR LAST PULL"),
                    T.hex(T.muted, "AGREED"), T.hex(T.muted, "MATCH") }, CENTRED)
                local varied = 0
                for i = 1, nPos do
                    local o = data.opener[i]
                    local row; row, y = TakeRow(y)
                    Stripe(row, i)
                    T.EvidenceRow(row, { icon = o.theirIcon or 134400, spellID = o.theirID, spellLabel = o.theirName,
                        accent = (o.weak or o.same) and T.border or T.text2 })
                    row.tile.icon:SetDesaturated(o.weak and true or false)
                    if o.weak then varied = varied + 1 end
                    -- blank rather than "0 of 20" when agreement is unknown
                    local agreeTxt = o.agree and string.format("%d of %d", o.agree, data.samples or 1) or "-"
                    Cells(row, nil, OP_F, {
                        T.hex(T.muted, tostring(i)),
                        T.hex(o.weak and T.muted or T.text2, o.theirName),
                        T.hex(o.weak and T.muted or T.text, o.yourName or "nothing"),
                        T.hex(T.muted, agreeTxt),
                        "",
                    }, { "CENTER", "LEFT", "LEFT", "CENTER", "CENTER" })
                    -- 14.21(2): an opener row, exempt from L14(d) as a sequence fact
                    row.hindsightOpener, row.hindsightOpenerRow = true, true
                    for _, c in ipairs(row.cells or {}) do c.hindsightOpener = true end
                    local refX = math.floor(CONTENT_W * OP_F[1])
                    row.cells[2]:ClearAllPoints()
                    row.cells[2]:SetPoint("LEFT", row, "LEFT", refX + 24, 0)
                    row.cells[2]:SetWidth(math.floor(CONTENT_W * OP_F[2]) - 24)
                    if row.tile then
                        row.tile:ClearAllPoints()
                        row.tile:SetPoint("LEFT", row, "LEFT", refX, 0)
                    end
                    -- matched, matched a position out, or differed: never a verdict
                    local badgeX = -(math.floor(CONTENT_W * OP_F[5]) / 2)
                    if o.weak then Badge(row, o.same and "match" or "varies", T.border, badgeX)
                    elseif o.same then Badge(row, "match", T.border, badgeX)
                    elseif o.noCast then Badge(row, "no cast", T.border, badgeX)
                    elseif o.near then
                        Badge(row, (o.shiftRun and o.shiftRun > 1)
                            and ((o.shiftDir == -1) and "skipped a cast" or "extra cast here")
                            or "off by one", T.text2, badgeX)
                    elseif o.shifted then Badge(row, "shifted", T.border, badgeX)
                    else Badge(row, "differs", T.text2, badgeX) end
                end
                y = DD.Line(y, "The sequence is the highest-ranked parse, not a consensus. AGREED is how many of the "
                    .. tostring(data.samples or 1) .. " logs cast the same thing at that position.", T.muted)
                if varied > 0 then
                    y = DD.Line(y, string.format("%d position%s greyed: top players vary there, so there is nothing to"
                        .. " compare with.", varied, varied == 1 and "" or "s"), T.muted)
                end
                y = y - T.gap
            end
        end
    end

    -- ---- burst cooldowns together ----
    -- two cooldowns (damage dealers), and a potion or on-use trinket with
    -- one of your cooldowns or a potion before the pull (owner, Dec 27:
    -- every role, where a claim passes for the spec and boss)
    do
        local r, fx
        if role == "DAMAGER" and NS.BurstDrift and NS.CoachAlignFix then
            local okA, r0 = pcall(NS.BurstDrift)
            r = okA and type(r0) == "table" and r0 or nil
            fx = r and NS.CoachAlignFix({ role = "DAMAGER", unit = "pull", align = r }) or nil
            if not (fx and fx.proof) then fx = nil end
        end
        local items = {}
        if NS.ItemBurst and data.kind ~= "key" then
            local okI, i0 = pcall(NS.ItemBurst)
            items = okI and type(i0) == "table" and i0 or {}
        end
        dd.itemBurst = items
        local summary = (fx and (fx.proof .. ".")) or (items[1] and NS.ItemBurstLine(items[1])) or nil
        if summary and Extra("dd.exec.burst", "Burst cooldowns together", nil, summary) then
            local function times(list)
                local t = {}
                for _, s0 in ipairs(list or {}) do t[#t + 1] = Clock(math.max(0, s0)) end
                return (#t > 0) and table.concat(t, ", ") or "none"
            end
            if fx then
                local na, nb = tostring(fx.name), (NS.SpellName and NS.SpellName(r.b)) or ("spell " .. tostring(r.b))
                local pr = NS.CooldownPresses and NS.CooldownPresses(pull, { [r.a] = true, [r.b] = true }) or {}
                y = DD.Line(y, string.format("Your %s: %s. Your %s: %s.", na, times(pr[r.a]), nb, times(pr[r.b])), T.text2)
                y = DD.Line(y, string.format("Your %s at %s had no %s within %d s. 9 in 10 top players or more press every"
                    .. " %s within %d s of a %s.", na, Clock(math.max(0, r.at or 0)), nb, math.floor(r.apart + 0.5),
                    na, math.floor((r.limit or 0) + 0.5), nb), T.text2)
                y = y - T.gap
            end
            for k, f in ipairs(items) do
                -- the summary's own line isn't said twice
                if fx or k > 1 then y = DD.Line(y, NS.ItemBurstLine(f), T.text) end
                if f.pre then
                    y = DD.Line(y, "No potion in the 40 s before the pull. 9 in 10 top players or more drink one then.", T.text2)
                else
                    local ni = (NS.SpellName and NS.SpellName(f.item)) or ("spell " .. tostring(f.item))
                    local nc = (NS.SpellName and NS.SpellName(f.cd)) or ("spell " .. tostring(f.cd))
                    local pr = NS.CooldownPresses and NS.CooldownPresses(pull, { [f.item] = true, [f.cd] = true }) or {}
                    y = DD.Line(y, string.format("Your %s: %s. Your %s: %s.", ni, times(pr[f.item]), nc, times(pr[f.cd])), T.text2)
                    y = DD.Line(y, string.format("9 in 10 top players or more %s it within %d s of a %s.",
                        (f.kind == "trinket") and "press" or "drink", math.floor((f.limit or 0) + 0.5), nc), T.text2)
                end
                y = y - T.gap
            end
        end
    end

    -- ---- cast volume ----
    do
        local s = (data.scores or {}).uptime
        local mine, theirs = s and numOf(s.mine), s and numOf(s.theirs)
        if compared and not healerView and mine and theirs then
            local key = data.kind == "key"
            -- one whole cast: a rate needs (n + 1) / T under theirs, a run's
            -- total n + 1 under theirs (the rows' rule, NS.WholeCastSide)
            local under
            if key then
                under = mine + 1 < theirs
            else
                local T0 = tonumber(s.mins) or 0
                under = T0 > 0 and (math.floor(mine * T0 + 0.5) + 1) / T0 < theirs
            end
            if under then
                local summary = key
                    and string.format("You cast %d comparable spells over the run; top players %d.", mine, theirs)
                    or string.format("You cast %s comparable spells a minute; top players' typical rates add up to %s.",
                        s.mine, s.theirs)
                if Extra("dd.exec.volume", "Cast volume", nil, summary) then
                    y = DD.Line(y, "Comparable spells: the ones top players' figures cover, so a spell only you have"
                        .. " doesn't count.", T.text2)
                    if s.extra then y = DD.Line(y, tostring(s.extra), T.text2) end
                    local n = tonumber(s.samples)
                    if n and n > 0 then y = DD.Line(y, string.format("Top players' figure: %s.", NS.Plural(n, "cast log")), T.muted) end
                    y = y - T.gap
                end
            end
        end
    end

    -- ---- a tank's self-healing ----
    do
        local s = (data.scores or {}).selfHealing
        local mine, theirs = s and numOf(s.mine), s and numOf(s.theirs)
        if compared and role == "TANK" and mine and theirs and mine < theirs then
            local summary = string.format("You healed back %s of the damage you took; top tanks %s.", s.mine, s.theirs)
            if Extra("dd.exec.selfheal", "Self-healing", nil, summary) then
                y = DD.Line(y, "The game reports all the healing you did, heals on others too, so yours is at most this.",
                    T.text2)
                local n = tonumber(s.samples)
                if n and n > 0 then y = DD.Line(y, string.format("Top tanks' figure: %s.", NS.Plural(n, "log")), T.muted) end
                y = y - T.gap
            end
        end
    end

    -- Deep dive's sections, as drawn, for the harnesses
    drawn.sections = dd.sections
    return y
end

UI.draws.EXECUTION = DrawRotation
