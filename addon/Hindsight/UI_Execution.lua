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
local SectionPanel, RowDivider = UI.SectionPanel, UI.RowDivider
local HeaderStripe = UI.HeaderStripe
local Cells, CellDividers = UI.Cells, UI.CellDividers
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
        if #by[k] > 0 then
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
local TakeBar, Badge, Stripe = UI.TakeBar, UI.Badge, UI.Stripe
local SpellName, DrawWhatToChange = UI.SpellName, UI.DrawWhatToChange

-- ============================================================
-- ROTATION tab
-- ============================================================

-- CAN THIS COMPARISON CARRY A NUMBER AT ALL?
--
-- One predicate, because there are four independent reasons a
-- comparison cannot be scored and they were handled one at a time. A
-- live screenshot showed the banner "Reference for The Twin Fangs is
-- raid data; you pulled a key. Raid cast rates do not apply to key
-- play." directly above three rows calling the player "under" in red,
-- and a scorecard reading 85% Close alignment. The blended path had
-- already learned to stay quiet; this one had not.
--
-- A warning the rest of the panel ignores is worse than no warning: it
-- tells the reader the numbers are wrong and then shows them anyway,
-- so they trust the numbers and not the warning.
local function Unscorable(data)
    -- 1.10.3: one rule with the lead and the Overview (NS.ExecutionState)
    if data and NS.ExecutionState and NS.ExecutionState(data) ~= "compared" then return true end
    local sc = data and data.scores
    if sc and (sc.identityGap or sc.blended) then return true end
    -- these live on the diff itself, not under scores
    if data and (data.warnShort or data.warnEncounter) then return true end
    return false
end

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
--   - the status column: task 12's words for the row's windows, else its
--     uses on this pull
-- Sizes from look/screens/CooldownsHealer.html: 180 px names, 22 px
-- icons, 30 px rows, 22 px tracks. Stripes are Media/stripe.tga over a
-- flat fill, so the bar still shows if the image doesn't load. No kept
-- window and no row (data before task 12d): one plain line, no frame.
-- UI.timingDrawn says what was drawn (harness_cdtimeline).
local TIMING_TITLE = "WHEN YOU PRESS YOUR COOLDOWNS"
local TIMING_NONE = "On this boss, top players don't press their cooldowns at set times."
local TIMELINE_NOTE = "Active time arrives with the next data update."
UI.TIMING_TITLE, UI.TIMING_NONE, UI.TIMELINE_NOTE = TIMING_TITLE, TIMING_NONE, TIMELINE_NOTE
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

local function DrawCooldownTiming(y, data)
    local drawn = { rows = {}, moments = {} }
    UI.timingDrawn = drawn
    -- raid bosses only: a key has no windows
    if type(data) == "table" and data.kind == "key" then return y end
    local tl = NS.CooldownTimeline and NS.CooldownTimeline() or nil
    if type(tl) ~= "table" then return y end
    local ct = type(tl.timing) == "table" and tl.timing or {}
    if #tl.rows == 0 then
        drawn.none = TIMING_NONE
        if ct.any then
            -- task 12's line: every window closes after that moment
            drawn.none = ((tl.died and "You died at " or "The pull ended at ") .. NS.Clock(tl.stop))
                .. ". Every window where top players press a cooldown closes after that."
        end
        local _; _, y = TakeNote(y, drawn.none)
        return y - T.gap
    end
    local died, stop = tl.died, math.max(tonumber(tl.stop) or 0, 1)
    y = TakeHeader(TIMING_TITLE, y)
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
    local TW = RW - TL.name - TL.gap - TL.status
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
        ll:SetText(T.hex(T.muted, "BIG HITS"))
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
                    GameTooltip:SetText("Big hit at " .. NS.Clock(mm.t))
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
        f.status:SetWidth(TL.status)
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
        -- plan's line for it; not judged, so never dashed
        row.boxes = {}
        for _, w in ipairs(r.boxes or {}) do
            local x0 = X(math.max(0, w.a)); local x1 = math.max(X(math.min(w.b, stop)), x0 + TL.track)
            TLRect(f, "box", TL_BOX, 0.75, x0, ty, x1 - x0, TL.track, 1)
            TLRect(f, "boxLine", TL_BOXLINE, 1, x0, ty, x1 - x0, 1, 2)
            TLRect(f, "boxLine", TL_BOXLINE, 1, x0, ty + TL.track - 1, x1 - x0, 1, 2)
            TLRect(f, "boxLine", TL_BOXLINE, 1, x0, ty, 1, TL.track, 2)
            TLRect(f, "boxLine", TL_BOXLINE, 1, x1 - 1, ty, 1, TL.track, 2)
            row.boxes[#row.boxes + 1] = { a = w.a, b = w.b, t = w.t, x = { x0, x1 } }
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
        local _; _, y = TakeNote(y, TIMELINE_NOTE)
        drawn.note = TIMELINE_NOTE
    end
    SectionPanel(top, y, nil)
    return y - T.margin
end

-- YOUR PLAN FOR NEXT PULL (spec research, Dec 25): under the cooldown
-- picture, the spec's kept windows and its defensives' moments for this
-- boss and difficulty (NS.NextPullPlan), as plain lines, and a box to copy
-- them as a personal note in MRT's or NSRT's format (a button for each).
-- Phase 1 only; the lines after the first phase change are left out, and
-- it says so. Draft until tested in game. UI.planDrawn says what was drawn
-- (harness_specresearch).
local PLAN_TITLE = "YOUR PLAN FOR NEXT PULL"
local PLAN_CUT = "Lines after the first phase change are left out."
UI.PLAN_TITLE, UI.PLAN_CUT = PLAN_TITLE, PLAN_CUT
local function DrawNextPlan(y, data)
    UI.planDrawn = nil
    if type(data) == "table" and data.kind == "key" then return y end
    local okP, plan = pcall(NS.NextPullPlan)
    if not okP or type(plan) ~= "table" then return y end
    local enc = NS.SelectedEncounter and NS.SelectedEncounter() or nil
    plan.encID = plan.encID or (enc and enc.id)
    local boss = enc and enc.name or nil
    local okN, player = pcall(UnitName, "player")
    player = okN and player or nil
    UI.planFormat = (UI.planFormat == "nsrt") and "nsrt" or "mrt"
    local drawn = { lines = {}, format = UI.planFormat, cut = plan.cut }
    UI.planDrawn = drawn
    y = TakeHeader(PLAN_TITLE, y)
    local top = y
    -- the data's difficulty: Mythic's with the benchmark on (task 14)
    local dn = plan.dataName or plan.diffName
    local intro = "From top players' timing on this boss" .. (dn and (" on " .. dn) or "")
        .. ". Draft until tested in game."
    local _; _, y = TakeNote(y, intro)
    drawn.intro = intro
    -- a small table, as the cooldown picture: its head says whose timing
    -- the lines are, each line a time and what to press
    local PF = { 0.14, 0.86 }
    local hrow; hrow, y = TakeRow(y)
    Cells(hrow, nil, PF, { T.hex(T.muted, "TIME"), T.hex(T.muted, "WHAT TOP PLAYERS PRESS") }, { "LEFT", "LEFT" })
    for _, line in ipairs(NS.PlanText(plan)) do
        local row; row, y = TakeRow(y)
        local clock, rest = line:match("^(%S+) (.*)$")
        Cells(row, nil, PF, { T.hex(T.blue, clock or ""), T.hex(T.text, rest or line) }, { "LEFT", "LEFT" })
        drawn.lines[#drawn.lines + 1] = line
    end
    if plan.cut then
        _, y = TakeNote(y, PLAN_CUT)
    end
    -- the note to copy, in the format chosen
    local note = NS.PlanNote(plan, UI.planFormat, player, boss)
    drawn.note = note
    local pool = T.SharedPool(content, "nextplan")
    pool.used = pool.used + 1
    local f = pool[pool.used]
    if not f then
        f = CreateFrame("Frame", nil, content)
        f.hsTag = "nextplan"
        f.round = T.Round(f, "round10", T.bg, T.border)
        local eb = CreateFrame("EditBox", nil, f)
        eb:SetMultiLine(true)
        eb:SetFontObject("GameFontHighlightSmall")
        eb:SetPoint("TOPLEFT", 14, -36)
        eb:SetPoint("BOTTOMRIGHT", -14, 8)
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
        f.mrt = T.Button(f, 64, 20, "MRT")
        f.mrt:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -8)
        f.nsrt = T.Button(f, 64, 20, "NSRT")
        f.nsrt:SetPoint("LEFT", f.mrt, "RIGHT", 8, 0)
        f.mrt:SetScript("OnClick", function() UI.planFormat = "mrt"; if NS.Refresh then NS.Refresh() end end)
        f.nsrt:SetScript("OnClick", function() UI.planFormat = "nsrt"; if NS.Refresh then NS.Refresh() end end)
        pool[pool.used] = f
    end
    -- the chosen format reads as chosen: its label in the text colour
    f.mrt.txt:SetTextColor(unpack(UI.planFormat == "mrt" and T.text or T.muted))
    f.nsrt.txt:SetTextColor(unpack(UI.planFormat == "nsrt" and T.text or T.muted))
    local n = 1
    for _ in note:gmatch("\n") do n = n + 1 end
    local h = 44 + n * 14
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", content, "TOPLEFT", 14, y - 4)
    f:SetSize(CONTENT_W - 28, h)
    f.eb.__locked = note
    f.eb:SetText(note)
    f:Show()
    f.hindsightPlan = { format = UI.planFormat, note = note }
    y = y - h - 10
    _, y = TakeNote(y, "Click the note to select it, press Ctrl+C, then paste it into your personal note.")
    SectionPanel(top, y, nil)
    return y - T.margin
end

local function DrawRotation(y)
    -- Panel and rule cursors for the three modules on this tab. At
    -- function scope because each is set inside the branch that draws
    -- its section and read after it - the same pattern, and the same
    -- reason, as Survival.
    local opPanelTop, opTop, OP_F
    -- Whether any rate row will draw a population band. Computed from
    -- the DATA, not set while drawing: the legend is rendered before
    -- the rows, so a flag raised inside the row loop would always still
    -- be false when the legend asked for it.
    local hasField = false
    local crPanelTop, crTop, CR_F
    local gapPanelTop, castTop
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

    -- loud caveats stay above everything, in words (ruling 1.2)
    if data.otherBuild then
        local _; _, y = TakeNote(y, string.format(
            "Recorded on %s, and compared with top players on %s."
            .. " You are on a different build now.",
            tostring(data.otherBuild), tostring(data.otherBuild)), T.text)
    end
    -- the caveats that withdraw the comparison, each its own line; an E8
    -- card quotes the first of them unchanged (NS.ExecutionCaveats)
    for _, line in ipairs(NS.ExecutionCaveats(data)) do
        local _; _, y = TakeNote(y, line, T.text)
        if line == data.warnEncounter then
            _, y = TakeNote(y, "Cast rates depend on the fight; openers and habits transfer.")
        end
    end
    if data.kind == "key" then
        local _; _, y = TakeNote(y, "A whole key, trash included. Rates show the shape of your mix; run lengths differ.")
    end

    -- [A 1.10.4] 14.4: one cast or use in a row's own units, which the
    -- range bar is scaled in (T.RangeBarLayout): 1 for a per-use row, 60 /
    -- window for a per-minute row. nil without a window: no bar.
    local function BarUnit(rr)
        if rr.perFight then return 1 end
        local w = tonumber(data.window) or 0
        return (w > 0) and (60 / w) or nil
    end

    -- ---- the lead card: one sentence from the closed set ----
    do
        local lead = sum.lead or {}
        local bar
        local lr = lead.row
        if lr and compared then
            if lr.perFight then
                bar = { lo = lr.loUses, hi = lr.hiUses, typical = lr.theirUses, you = lr.mineUses }
            else
                bar = { lo = lr.p10, hi = lr.p90, typical = lr.p50 or lr.theirs, you = lr.mine }
            end
            -- D1: the lead row is always in the below or above group
            -- (1.4 condition 4 is the whole-cast test), so its mark is gold
            local lg = NS.ExecutionGroupOf(lr, true, data.window)
            bar.outside = (lg == "below" or lg == "above")
            bar.unit = BarUnit(lr)       -- 14.4: T.LeadCard forwards it
        end
        local card, h = T.LeadCard(content, { x = 0, y = y, w = FULL_W, sentence = lead.text or "",
            basis = lead.basis, bar = bar, area = "EXECUTION", template = lead.template })
        card.hindsightLead = { template = lead.template, text = lead.text, basis = lead.basis,
                               rowId = lead.rowId }
        legendDrawn = (card.bar ~= nil)
        drawn.lead = { y = y, h = h, template = lead.template, text = lead.text }
        y = y - h - T.gap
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
        local oldFig = T.RangeFigureOf and T.RangeFigureOf(row)
        if oldFig then oldFig:SetText(""); oldFig:Hide() end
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
            c4 = T.hex(T.muted, Timed(rr) and UI.EXEC_TIMED_NOTE or "the fight decides this one")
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
                lo = bl, hi = bh, typical = bt, you = by, outside = outside, unit = BarUnit(rr),
                figureOn = row })      -- the edge figure is the row's (owner, Dec 23)
        end
        return yy
    end
    local function GroupHead(yy, key, title, n)
        drawn.groups[key] = { y = yy, n = n }
        local gh; gh, yy = TakeRow(yy)
        gh.left:SetText(T.hex(T.text2, title .. " \194\183 " .. n))
        gh.hindsightGroup, gh.hindsightGroupN = key, n
        return yy
    end
    local function Names(list, max)
        local t = {}
        for i = 1, math.min(max, #list) do t[#t + 1] = tostring(list[i].name or list[i]) end
        local s = table.concat(t, ", ")
        if #list > max then s = s .. string.format(" and %d more", #list - max) end
        return s
    end
    local function Fold(yy, o)
        o.x, o.y, o.w = 0, yy, FULL_W
        local f, open, h = T.Fold(content, o)
        f.hindsightFold = { key = o.key, count = o.count }
        drawn.folds[#drawn.folds + 1] = { key = o.key, count = o.count, open = open, y = yy, fold = f }
        return open, yy - h - 6
    end
    local function Legend(yy)
        if legendDrawn then return yy end
        legendDrawn = true
        local _, lh = T.RangeLegend(content, 14, yy, FULL_W - 28)
        return yy - (lh or 16) - 4
    end

    -- task 12: shown on any difficulty; when the casts are compared it
    -- comes after where you differ
    if not compared then y = DrawCooldownTiming(y, data); y = DrawNextPlan(y, data) end

    if compared then
        -- ---- where you differ: the two groups outside the range, open ----
        y = TakeHeader("WHERE YOU DIFFER FROM TOP PLAYERS", y)
        local cy = y
        local cl; cl, y = TakeRow(y)
        cl.left:SetText(T.hex(T.text2, string.format("%d below \194\183 %d above \194\183 %d inside",
            sum.below, sum.above, sum.inside)))
        cl.right:SetText(T.hex(T.muted, (data.kind == "key") and "casts a minute; a cooldown reads in uses this run"
            or "casts a minute; a cooldown reads in uses this pull"))
        cl.hindsightCounts = { below = sum.below, above = sum.above, inside = sum.inside }
        drawn.counts = { y = cy }
        -- [A 1.10.3 fix2, D1] one rule for every row, said once under the
        -- counts, word for word (judge-plan section 13). It replaces the
        -- cooldown fold's "A count can't be part of a use" sentence.
        do
            local ry = y
            local _; _, y = TakeNote(y, "A row counts as below or above only when it is at least"
                .. " one whole cast or use past top players' range. Closer than that, its mark can"
                .. " sit just outside the band; it stays white and is listed as inside.")
            drawn.rangeRule = { y = ry }
        end
        if data.allOver then
            local _; _, y = TakeNote(y, data.allOver)
        end
        if sum.below + sum.above > 0 then y = Legend(y) end
        y = GroupHead(y, "below", GROUP_TITLE.below, #groups.below)
        for _, rr in ipairs(groups.below) do y = RateRow(y, rr, "below") end
        y = GroupHead(y, "above", GROUP_TITLE.above, #groups.above)
        for _, rr in ipairs(groups.above) do y = RateRow(y, rr, "above") end
        SectionPanel(cy, y, nil)
        y = y - T.margin

        -- task 12: when you press your cooldowns, then the plan for the
        -- next pull (spec research, Dec 25)
        y = DrawCooldownTiming(y, data)
        y = DrawNextPlan(y, data)

        -- ---- the rest, folded; each fold names what it holds ----
        local open
        open, y = Fold(y, { key = "exec.inside", title = GROUP_TITLE.inside, count = #groups.inside,
            detail = (#groups.inside > 0) and Names(groups.inside, 4) or "None on this pull" })
        if open then
            if #groups.inside > 0 then y = Legend(y) end
            for _, rr in ipairs(groups.inside) do y = RateRow(y, rr, "inside") end
            y = y - T.gap
        end
        -- [A 1.10.4] 14.3: the exec.cooldowns fold is retired; its rows
        -- inside their range are in the Inside fold, after the per-minute
        -- rows. A saved state under its key is ignored.
        local fightOwn, fightTimed = {}, 0
        for _, rr in ipairs(groups.fight) do
            if Timed(rr) then fightTimed = fightTimed + 1 else fightOwn[#fightOwn + 1] = rr end
        end
        drawn.fightTimed = fightTimed
        open, y = Fold(y, { key = "exec.fight", title = GROUP_TITLE.fight, count = #fightOwn,
            detail = (#fightOwn > 0) and Names(fightOwn, 4)
                or (fightTimed > 0 and UI.EXEC_TIMED_NOTE) or "None on this pull" })
        if open then
            -- [A 1.10.4] 14.1: the explainer says which kinds the fold holds
            local sit, ctxNames = 0, {}
            for _, rr in ipairs(fightOwn) do
                if rr.kind == "contextual" then ctxNames[#ctxNames + 1] = tostring(rr.name or rr.id)
                else sit = sit + 1 end
            end
            local note
            if sit > 0 and #ctxNames == 0 then
                note = "Interrupts, taunts and movement: assignments and positioning decide these, so they"
                    .. " are shown and not compared."
            elseif sit == 0 and #ctxNames > 0 then
                note = "How often top players cast these changes a lot from one boss to the next, so they"
                    .. " are shown and not compared."
            elseif sit > 0 then
                note = "Interrupts, taunts and movement: assignments and positioning decide some of these."
                    .. " How often top players cast " .. table.concat(ctxNames, ", ") .. " changes a lot"
                    .. " from one boss to the next. All are shown and not compared."
            end
            if note then
                local _; _, y = TakeNote(y, note)
            end
            for _, rr in ipairs(groups.fight) do y = RateRow(y, rr, "fight") end
            y = y - T.gap
        end
    else
        -- ---- not compared: your own figures, and no band anywhere ----
        y = TakeHeader("YOUR CASTS ON THIS PULL", y)
        local ownTop = y
        local nl; nl, y = TakeRow(y)
        nl.left:SetText(T.hex(T.text2, "Your own figures. Not compared on this pull."))
        nl.hindsightCounts = { notCompared = true }
        local cast, none = {}, {}
        for _, rr in ipairs(groups.own) do
            if (rr.mine or 0) > 0 then cast[#cast + 1] = rr else none[#none + 1] = rr end
        end
        y = GroupHead(y, "own", GROUP_TITLE.own, #cast)
        for _, rr in ipairs(cast) do y = RateRow(y, rr, "own") end
        SectionPanel(ownTop, y, nil)
        y = y - T.margin
        -- what you didn't cast is a list of zeros: folded, and named
        if #none > 0 then
            local open
            open, y = Fold(y, { key = "exec.ownNone", title = "No casts recorded in the time counted",
                count = #none, detail = Names(none, 4) })
            if open then
                y = y - T.gap
                local noneTop = y
                for _, rr in ipairs(none) do y = RateRow(y, rr, "own") end
                SectionPanel(noneTop, y, nil)
                y = y - T.margin
            end
        end
    end

    -- ---- what you cast after what (sequence patterns) ----
    do
        local nLogs = tonumber(data.castSamples)
        local few = (nLogs or 0) < NS.LEAD_MIN_LOGS
        local follows = (not few) and data.follows or {}
        local nRows = math.min(5, #follows)
        local detail
        if few then
            -- the 10-log floor (ruling section 5): said on the fold itself
            detail = nLogs and string.format("Too few logs to say (%d)", nLogs) or "Too few logs to say"
        elseif not compared then
            detail = "Your own shares. Not compared on this pull"
        else
            -- what the shares rest on, in 1.10.2's words (fix1 item 12)
            detail = string.format("Share of casts, pooled across %d top players' cast logs.", nLogs)
        end
        -- nothing to open: no fold that says "0"
        local open = false
        if few or nRows > 0 then
            open, y = Fold(y, { key = "exec.sequences", title = "What you cast after what",
                count = (not few) and nRows or nil, detail = detail })
        end
        if open and nRows > 0 then
            local SQ_F = { 0.40, 0.25, 0.35 }
            for i = 1, nRows do
                local fu = follows[i]
                drawn.seq = drawn.seq + 1
                local row; row, y = TakeRow(y)
                Stripe(row, i)
                if fu.bID then
                    row.tile:Show()
                    row.tile.icon:SetTexture(NS.SpellTexture and NS.SpellTexture(fu.bID) or 134400)
                    row.tile.frame:SetColorTexture(T.border[1], T.border[2], T.border[3], 0.9)
                    row.spellID, row.spellLabel = fu.bID, fu.bName
                    T.WireSpellTip(row)
                end
                Cells(row, nil, SQ_F, {
                    string.format("after %s  %s", T.hex(T.text2, fu.aName), T.hex(T.text, fu.bName)),
                    T.hex(T.text2, "you ") .. T.hex(T.text, fu.mine .. "%")
                        .. (fu.myN and T.hex(T.muted, string.format(" of your %d %s",
                            fu.myN, fu.myN == 1 and "cast" or "casts")) or ""),
                    compared and (T.hex(T.text2, "top players ") .. T.hex(T.blue, fu.theirs .. "%")) or "",
                }, { "LEFT", "LEFT", "LEFT" })
                if fu.bID and row.cells and row.cells[1] then
                    row.cells[1]:ClearAllPoints()
                    row.cells[1]:SetPoint("LEFT", row, "LEFT", 32, 0)
                    row.cells[1]:SetWidth(math.floor(CONTENT_W * SQ_F[1]) - 36)
                end
                row.hindsightSeq = { a = fu.aID, b = fu.bID }
            end
            local _; _, y = TakeNote(y, "Procs are only partly visible to addons; a difference may"
                .. " have a reason this can't see.")
            y = y - T.gap
        end
    end

    -- ---- not compared, and why: the count is the items it names ----
    do
        -- [A 1.10.4] 14.14: every item once. One `seen` set covers every
        -- note in the fold, and the refDropped notice is one of its items
        -- ("{n} not something a player casts"), no longer a notice outside
        -- it: screenshot 06 named Twin Flame in both.
        local seen, procs, echoes, dropped, others = {}, {}, {}, {}, {}
        local function take(into, nm, extra)
            nm = tostring(nm)
            -- named once (Twin Flame was in two notes under two ids)
            if not seen[nm] then seen[nm] = true; into[#into + 1] = { name = nm .. (extra or "") } end
        end
        for _, e in ipairs(data.otherTree or {}) do if e.proc then take(procs, e.name) end end
        for _, e in ipairs(data.notDecisions or {}) do
            local nm = e.name or ("spell " .. tostring(e.id))
            take(echoes, nm, (e.kind == "echo" and e.withName) and (" (logged with " .. e.withName .. ")")
                or " (triggered by other casts)")
        end
        for _, id in ipairs(data.refDroppedIds or {}) do
            take(dropped, SpellName and SpellName(id) or ("Spell " .. tostring(id)))
        end
        -- a consumable top players use, that you didn't: its own line, above
        -- the fold (screenshot fix 13, Dec 26); a used one stays as it was
        local useLines = {}
        for _, e in ipairs(data.otherTree or {}) do
            if e.consumable and e.topUse and not e.proc then take(useLines, e.name) end
        end
        for _, e in ipairs(data.otherTree or {}) do if not e.proc then take(others, e.name) end end
        for _, e in ipairs(useLines) do
            local n; n, y = TakeNote(y, string.format("Top players use %s. You didn't.", e.name))
            n.hindsightConsumable = e.name
        end
        local nm, nr, nv = #groups.notMatched, #groups.noRange, #(groups.variable or {})
        local nu = #(groups.countUnknown or {})
        local parts = {}
        if nm > 0 then parts[#parts + 1] = nm .. " not matched" end
        if nr > 0 then parts[#parts + 1] = nr .. " with no range" end
        if nv > 0 then parts[#parts + 1] = nv .. " where top players vary too much" end   -- 14.1
        if nu > 0 then parts[#parts + 1] = nu .. " whose count isn't known" end   -- owner, Dec 23
        if #procs > 0 then parts[#parts + 1] = #procs .. " triggered, not pressed" end
        if #echoes > 0 then parts[#parts + 1] = #echoes .. " logged with another cast" end
        if #dropped > 0 then parts[#parts + 1] = #dropped .. " not something a player casts" end
        if #others > 0 then parts[#parts + 1] = #others .. " you don't have" end
        local count = nm + nr + nv + nu + #procs + #echoes + #dropped + #others
        local open
        open, y = Fold(y, { key = "exec.notcompared", title = "Not compared, and why", count = count,
            -- on a pull that is not compared, the reason is the lead card's
            detail = (count > 0) and table.concat(parts, ", ")
                or (compared and "Nothing was left out" or "Only the whole pull, as the card above says") })
        if open and count > 0 then
            if nm > 0 then
                y = GroupHead(y, "notMatched", GROUP_TITLE.notMatched, nm)
                for _, rr in ipairs(groups.notMatched) do y = RateRow(y, rr, "notMatched") end
            end
            if nr > 0 then
                y = GroupHead(y, "noRange", GROUP_TITLE.noRange, nr)
                for _, rr in ipairs(groups.noRange) do y = RateRow(y, rr, "noRange") end
            end
            -- [A 1.10.4] 14.1: after "No range", one note under its head
            if nv > 0 then
                y = GroupHead(y, "variable", GROUP_TITLE.variable, nv)
                local _; _, y = TakeNote(y, "Top players' own figures for these are spread wider than their"
                    .. " typical figure, so none of yours is called below or above their range.")
                for _, rr in ipairs(groups.variable) do y = RateRow(y, rr, "variable") end
            end
            if nu > 0 then
                y = GroupHead(y, "countUnknown", GROUP_TITLE.countUnknown, nu)
                local _; _, y = TakeNote(y, "The game set some of these presses aside without saving when,"
                    .. " so how many came before you died isn't known. None of them is called below.")
                for _, rr in ipairs(groups.countUnknown) do y = RateRow(y, rr, "countUnknown") end
            end
            local function note(list, text)
                if #list == 0 then return end
                local all = {}
                for i, e in ipairs(list) do all[i] = e.name end
                local n; n, y = TakeNote(y, string.format(text, table.concat(all, ", ")))
                n.hindsightNotCompared = #list
                drawn.notes = drawn.notes + #list
            end
            note(procs, "Triggered by your other casts rather than pressed: %s. It fired for you"
                .. " too; top players' logs count it as a cast.")
            note(echoes, "Recorded alongside another cast rather than pressed on its own: %s.")
            -- 14.14: the old notice's text, unchanged, counted by its names
            if #dropped > 0 then
                local all = {}
                for i, e in ipairs(dropped) do all[i] = e.name end
                local n; n, y = TakeNote(y, string.format(
                    "%s in top players' logs %s not something a player casts (procs and"
                    .. " spawned effects the log counts anyway), so %s excluded%s.",
                    #dropped .. (#dropped == 1 and " ability" or " abilities"),
                    #dropped == 1 and "was" or "were",
                    #dropped == 1 and "it is" or "they are",
                    ": " .. table.concat(all, ", ")))
                n.hindsightNotCompared = #dropped
                drawn.notes = drawn.notes + #dropped
            end
            note(others, "Cast by top players and not available to you: %s. That covers the other"
                .. " hero tree, trinkets, consumables and racials; this can't tell which.")
            y = y - T.gap
        end
    end

    -- L1 (ruling 006): CASTING GAPS COMES BEFORE OPENER AND CAST RATES.
    -- It sat about 1.4 screens down, under a ~560 px rate table, so the
    -- one measurement a player can act on without the reference (and
    -- 005's X1 line) was off the first screen. Moved whole: nothing in
    -- it depends on the sections below.
    -- ---- uptime (DPS) / overheal + casting pattern (healers) ----
    -- X1 (rulings 005, 007): one neutral row, only when the reference
    -- carries top players' gap range AND GapCheck lists this spec. No
    -- colour, no verdict, no "room for" sentence (that waits for a
    -- reader who is not the author).
    local function GapRefRow(yy)
        local g = data.gapRef
        if not g then return yy end
        local r; r, yy = TakeRow(yy)
        r.left:SetText("Time in gaps over 2s, a minute")
        -- both difficulties, always (owner, 2026-10-25); after a death the
        -- figure runs to it and says so (ruling 6.1). Top players' range
        -- only when every guard held; otherwise one "I don't know" line.
        local shown = g.p10 and g.p90 and not g.withheld
        r.right:SetText(T.hex(T.text, string.format("%.1fs", g.mine))
            .. T.hex(T.muted, " " .. tostring(g.mineDiff or "")
                .. (g.untilDeath and (", until you died at " .. mmss(g.untilDeath)) or "")
                .. (shown and (string.format("  \194\183  top players %.1f to %.1fs", g.p10, g.p90)
                    .. (g.refDiff and (" " .. g.refDiff) or "")) or "")))
        -- AE7: ruling 005's caveat, on every state of the row
        local caveat = string.format("Checked against combat logs on %d %s of this spec.",
                g.checked or 0, (g.checked == 1) and "pull" or "pulls")
            .. " Counted the same way for both, after an assumed 1.0 s global cooldown."
            .. " Their time includes this boss's downtime. This can't see why a gap happened."
            -- ruling 005's may-not-say list governs the hover too (judge 4.5)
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
        if not shown and g.unknown then
            local _; _, yy = TakeNote(yy, g.unknown)
        end
        return yy
    end
    y = y - T.gap
    -- OVERHEAL IS NOT MEASURABLE ON 12.x, so the section becomes what
    -- the client actually reports: healing done. Probing the live API
    -- showed the session, source and spell records carry totalAmount,
    -- amountPerSecond, overkillAmount, isAvoidable and isDeadly - and
    -- no overheal at any level. The combat log route addons used to
    -- compute it is closed to addons on this patch.
    local ohGone = healerView and data.overhealUnavailable
    y = TakeHeader(ohGone and "HEALING"
        or (healerView and "OVERHEAL" or "CASTING GAPS"), y)
    castTop = y          -- every block here sits on its panel, a healer's too

    local function short(n)
        n = tonumber(n) or 0
        if n >= 1e6 then return string.format("%.1fM", n / 1e6) end   -- one decimal at most (owner, Dec 22)
        if n >= 1e3 then return string.format("%.0fK", n / 1e3) end
        return tostring(math.floor(n))
    end

    if ohGone then
        local rh; rh, y = TakeRow(y)
        rh.left:SetText(T.hex(T.text2, "Healing done"))
        -- [F1 1.10.3] What the figures are over (rule 3). Both come from
        -- the game's meter, over the meter's own window: total / per
        -- second. Claim the whole pull only when that window matches it
        -- (the owner's 7:23 wipe: 94.75M at 342K a second is 4:37).
        local unit = (data.kind == "key") and "run" or "pull"
        local dur = tonumber(data.duration) or 0
        local hps = tonumber(data.healingPerSec)
        local meterSecs = (hps and hps > 0) and (tonumber(data.healingDone) or 0) / hps or nil
        local matches = meterSecs and dur > 0 and math.abs(meterSecs - dur) <= math.max(5, dur * 0.03)
        local windowTxt, meterNote
        if matches then
            windowTxt = string.format("   over the whole %s, %s", unit, mmss(dur))
        elseif meterSecs and dur > 0 then
            windowTxt = ""
            meterNote = string.format("The game's meter counted %s of this %s %s.",
                mmss(meterSecs), mmss(dur), unit)
        else
            windowTxt = "   from the game's meter"
        end
        rh.right:SetText(T.hex(T.text, short(data.healingDone))
            .. (hps and T.hex(T.muted, "   " .. short(hps) .. " a second") or "")
            .. T.hex(T.muted, windowTxt))
        rh.hindsightHealing = { duration = data.duration, meterSeconds = meterSecs }
        if meterNote then
            local rm; rm, y = TakeRow(y)
            rm.left:SetWidth(CONTENT_W - INSET - 20)
            rm.left:SetText(T.hex(T.muted, meterNote))
        end
        local rn2; rn2, y = TakeRow(y)
        rn2.left:SetWidth(CONTENT_W - INSET - 20)
        -- Say why the comparison is gone rather than leaving a reader
        -- to wonder where the card went.
        rn2.left:SetText(T.hex(T.muted,
            "Overheal is not measurable on this patch: the client reports"
            .. " healing done but not overhealing."))
        y = y - 4
        -- 12.x healers land here, not under CASTING PATTERN: the X1 row
        -- was missing for every healer on this patch (Sszorak, 10-25)
        y = GapRefRow(y)
    elseif healerView then
        local oh = data.scores and data.scores.overheal
        if oh then
            local r0; r0, y = TakeRow(y)
            r0.left:SetText("Healing that landed on full health")
            -- yours in your colour, never green/amber/red (house rule 1;
            -- re-derived: the only verdict colour left on the tab)
            r0.right:SetText(T.hex(T.mine,
                string.format("%.0f%%", (oh.pct or 0) * 100))
                .. (oh.refPct and T.hex(T.muted, string.format("   vs %.0f%%",
                    oh.refPct * 100)) or ""))
            if oh.worst then
                local nm = NS.SpellName and NS.SpellName(oh.worst.id)
                    or ("spell " .. tostring(oh.worst.id))
                local rw; rw, y = TakeRow(y)
                rw.left:SetText("Most overhealed")
                rw.right:SetText(T.hex(T.text2, nm) .. T.hex(T.muted,
                    string.format("   %.0f%% over", (oh.worst.pct or 0) * 100))
                    .. (oh.worst.refPct and T.hex(T.muted,
                        string.format("  ·  they run %.0f%%",
                            oh.worst.refPct * 100)) or ""))
            end
        else
            local r0; r0, y = TakeRow(y)
            r0.left:SetWidth(CONTENT_W - INSET - 20)
            -- THREE DIFFERENT FAULTS, ONE MESSAGE.
            --
            -- "No healing recorded this pull" was shown to a healer who
            -- had just healed a raid boss. It can mean the tracking
            -- never turned on, that every event failed the source
            -- check, or that the client returned the amounts as secret
            -- values - and a reader cannot tell which, so a bug report
            -- cannot either. Say what was actually seen.
            local lp = NS.SelectedPull and NS.SelectedPull()
            local d = lp and lp.healDiag
            local msg
            if not d or (d.seen or 0) == 0 then
                msg = "No healing recorded this pull."
                    .. " Heal tracking runs only for healers, and only"
                    .. " between pull start and end."
            elseif (d.kept or 0) > 0 then
                msg = "Healing was recorded but none of it overhealed."
            elseif (d.secret or 0) > 0 then
                msg = string.format(
                    "Healing happened (%d events) but the client returned"
                    .. " the amounts as protected values, so none of it"
                    .. " could be measured.", d.seen)
            else
                msg = string.format(
                    "%d heal events were seen, none from you - so there is"
                    .. " nothing of yours to measure.", d.seen)
            end
            r0.left:SetText(T.hex(T.muted, msg))
        end
        y = y - 4
        y = TakeHeader("CASTING PATTERN", y)
        y = GapRefRow(y)
        castTop = y
    else
        castTop = castTop or y
        local r; r, y = TakeRow(y)
        -- "Median gap between casts" invites the reader to check it
        -- against casts/min and conclude the addon is broken: a live
        -- screenshot read 0.21s beside 37.8 casts/min, which implies
        -- 1.6s. Both are right - this measures DEAD AIR after a cast
        -- finished, not the interval between cast starts - but only
        -- the label was telling them otherwise.
        -- "CASTING GAPS", not "dead time".
        --
        -- "Dead time" is analyst language and reads, to a player, like
        -- a claim about being dead - on the SURVIVAL-adjacent side of
        -- an addon that also reports deaths, which is the worst
        -- possible collision. It measures the silence after a cast
        -- finishes, and "gap" says that without a second meaning.
        r.left:SetText("Typical gap between casts")
        -- S2 (ruling 005): NO VERDICT COLOUR WITHOUT A REFERENCE. Green
        -- under 1.3 s and amber over it was a fixed line drawn by this
        -- file, not anything top players did; neutral until the gap
        -- reference (X1) exists.
        r.right:SetText(T.hex(T.text, string.format("%.1fs", data.median or 0)))
        local r2; r2, y = TakeRow(y)
        r2.left:SetText(string.format("Gaps over 2s in %.0fs", data.duration or 0))
        -- What the number is measuring, once, under the pair it
        -- applies to. The section heading used to carry the whole
        -- explanation and a reader comparing 0.21s against 37.8
        -- casts/min had nothing nearby to reconcile them.
        r2.right:SetText(T.hex(T.text, tostring(data.dead or 0)))
        -- Rule 3: the pair has no comparison, and says why (fix1 item 3).
        local _; _, y = TakeNote(y,
            (data.kind == "key") and "Your own run only: top players' logs give no figure for these."
            or "Your own pull only: top players' logs give no figure for these.")
        y = GapRefRow(y)
    end

    -- where the silence was, across the whole pull
    -- 1.10.3 A7 (fix 3): the strip covers what the number counts. After
    -- a death on a boss pull that is 0:00 to the death, with the gap the
    -- death closed; it ran to the pull's end while its number stopped.
    local stripDur = tonumber(data.stripStop) or data.duration
    local stripSpans = data.stripStop and data.stripSpans or data.deadSpans
    if stripSpans and stripDur and stripDur > 0 then
        -- A TRACK HAS TO BE VISIBLE TO BE A TRACK.
        --
        -- This painted itself in T.panel - the colour of the surface
        -- behind it - so the strip WAS the background and four marks
        -- floated in space with no indication of where the pull began
        -- or ended. T.border is the hairline value and reads as a
        -- recessed channel, which is what this is.
        --
        -- Inset to match the tables. Bars do not go through Cells, so
        -- the systemic fix there never reached this one and it ran to
        -- the panel border like everything else used to.
        local STRIP_W = CONTENT_W - 28
        local strip = TakeBar(y - 2, STRIP_W)
        strip:ClearAllPoints()
        strip:SetPoint("TOPLEFT", 14, y - 2)
        strip:SetSize(STRIP_W, 10)
        strip:SetPct(1, T.border)
        strip.hindsightStrip = { stop = stripDur, died = data.stripStop and true or false }
        strip.spans = strip.spans or {}
        for _, s in ipairs(strip.spans) do s:Hide() end

        -- Merge spans that touch or overlap once mapped to pixels. On a
        -- long pull with many pauses the segments abut and the strip
        -- renders as one solid bar, which says nothing at all - the
        -- opposite of what a timeline is for.
        local merged = {}
        do
            local ordered = {}
            for _, sp in ipairs(stripSpans) do ordered[#ordered + 1] = sp end
            table.sort(ordered, function(a, b) return (a.at or 0) < (b.at or 0) end)
            local minPx = (stripDur / math.max(1, CONTENT_W)) * 2
            for _, sp in ipairs(ordered) do
                local last = merged[#merged]
                if last and (sp.at or 0) <= (last.at + last.len + minPx) then
                    last.len = math.max(last.len,
                        (sp.at or 0) + (sp.len or 0) - last.at)
                else
                    merged[#merged + 1] = { at = sp.at or 0, len = sp.len or 0 }
                end
            end
            -- a strip that is almost entirely marked is not a timeline,
            -- it is a solid bar: say it in words instead
            local covered = 0
            for _, sp in ipairs(merged) do covered = covered + sp.len end
            if covered > stripDur * 0.9 then merged = {} end
        end

        for i, span in ipairs(merged) do
            local seg = strip.spans[i]
            if not seg then
                seg = T.Fill(strip, T.text2, 0.75, "OVERLAY")
                strip.spans[i] = seg
            end
            -- For a healer these marks are information, not a verdict:
            -- holding a GCD to react is correct play. Neutral colour.
            -- TRAVEL, NOT DOWNTIME (1.9.0): a gap mostly out of combat (a
            -- key's walk between packs, data.ooc) is grey; a gap in a
            -- fight stays red.
            local ooc = 0
            for _, o in ipairs(data.ooc or {}) do
                local a = math.max(span.at, o[1] or 0)
                local b = math.min(span.at + span.len, o[2] or stripDur)
                if b > a then ooc = ooc + (b - a) end
            end
            local travel = span.len > 0 and ooc / span.len >= 0.5
            -- S2, amended by 006: a fixed 2 s cut-off is no reference,
            -- so a gap in a fight is neutral for every role, not red.
            -- Travel in a key keeps its darker grey, which is a fact
            -- about the run (out of combat), not a verdict.
            if travel and not healerView then
                seg:SetColorTexture(T.wipe[1], T.wipe[2], T.wipe[3], 0.8)
            else
                -- Neutral means neutral: an accent colour reads as
                -- a category, and these marks are not a category.
                seg:SetColorTexture(T.text2[1], T.text2[2],
                    T.text2[3], 0.75)
            end
            seg.hindsightGap = healerView and "healer" or (travel and "travel" or "combat")
            seg.hindsightSpan = { at = span.at, len = span.len }
            local x = STRIP_W * (span.at / stripDur)
            local w = math.max(2, STRIP_W * (span.len / stripDur))
            seg:ClearAllPoints()
            seg:SetPoint("TOPLEFT", strip, "TOPLEFT", x, 0)
            seg:SetSize(w, 10)
            seg:Show()
        end
        y = y - 16

        -- AN AXIS, because a strip with no scale is a texture.
        --
        -- UI_Timeline carries that sentence as a comment and acts on
        -- it; this strip never did. Four marks floated on nothing with
        -- the only clue to scale buried in a caption - "344s" - so a
        -- reader could see THAT there were gaps and not WHEN, which is
        -- the one thing a position on a track is for.
        --
        -- The marks were already proportional: a two second gap in a
        -- five minute pull is seven pixels and a twelve second gap is
        -- forty. They looked identical because they WERE all about two
        -- seconds, which the axis now lets a reader work out instead of
        -- assuming the chart is broken.
        if (stripDur or 0) > 0 then
            local ax; ax, y = TakeRow(y)
            ax.left:SetText(T.hex(T.muted, "0:00"))
            ax.right:SetText(T.hex(T.muted, (data.stripStop and "died " or "") .. mmss(stripDur)))
            ax.hindsightStripAxis = true
            y = y - 2
        end
        -- A whole keystone includes walking between packs. Painting
        -- travel the same red as a dropped GCD invites the reader to
        -- treat both as mistakes; the label has to say what the marks
        -- actually contain. Measured row: the key variant wraps.
        local _c
        _c, y = TakeNote(y, healerView
            -- [A 1.10.4] 14.2: reworded, word for word (no "often", no dash)
            and ((data.kind == "key") and "Run start to end" or (data.stripStop and "Pull start to your death" or "Pull start to end")) .. " \194\183 marks show"
                .. " when you were not casting. For a healer that can be correct; the strip shows the shape of"
                .. " the fight and is not compared."
            or ((data and data.kind == "key" and data.ooc and #data.ooc > 0)
                and "Run start to end  ·  marks show where you were not casting  ·  darker grey: out of combat, between packs")
            or ((data and data.kind == "key")
                and "Run start to end  ·  marks show where you were not casting - in a key this includes moving between packs, so clusters between fights are travel"
                or ((data.stripStop and "Pull start to your death" or "Pull start to end") .. "  ·  marks show where you were not casting")))
    end
    -- The third module gets its tile like the two above it. Only when
    -- something was drawn: a healer view with no gap strip would
    -- otherwise get an empty box.
    drawn.gapEnd = y
    if castTop and y < castTop then
        SectionPanel(castTop, y, nil)
    end
    -- [A 1.10.4] 14.2: the gap block ends with the margin every section
    -- ends with, panel or not (a healer's HEALING block has no panel, and
    -- THE EVIDENCE sat directly under its caption)
    y = y - T.margin

    -- ---- the 1.10.2 evidence, kept whole under the folds (nothing removed) ----
    do
        local before = y
        local lr = sum.lead and sum.lead.row
        y = DrawWhy(y, data, sum, lr and NS.RowLabel(lr, lr.name and (nameCount[lr.name] or 0) > 1))
        if y ~= before then y = y - T.margin end
    end

    -- ---- scorecards ----
    if data.scores then
        local healer = (data.role == "HEALER")
        -- Built by appending, not as a literal with a conditional
        -- entry: a nil at index 1 of a table constructor makes ipairs
        -- stop immediately, which would have hidden every card rather
        -- than one.
        local cards = {}
        -- The RAMP card scores the opener positions, and the opener
        -- section is hidden for healers because a healer's first casts
        -- are dictated by incoming damage rather than a fixed order. A
        -- score whose evidence the tab does not show is a number the
        -- reader cannot check, so the card goes with it.
        if not healer then
            cards[#cards + 1] = { key = "opener", title = "OPENER" }
        end
        -- [A 1.10.4] 14.2: THE SPELL MIX CARD IS NOT DRAWN. Its one job
        -- (005's S1: one ability in its own units) is the lead card's now,
        -- from the same row; a second card could only repeat the lead or
        -- contradict it ("Nothing meaningfully different" beside rows
        -- outside, 106 fixtures in 17 specs). scores.priority is still
        -- computed (NS.SpellMixPick, harness_spellmix); nothing draws it.
        -- "UPTIME 94" reads as "I had 94% uptime". The number is a
        -- density-and-gaps comparison, not an uptime percentage. For a
        -- key the card is a total, not a rate, so it is not "casting"
        -- in the same sense at all.
        cards[#cards + 1] = (healer and not data.overhealUnavailable)
            and { key = "overheal", title = "OVERHEAL" }
            -- was `isKey`, an undefined global declared in a different
            -- function - so it was always nil and the M+ WORKLOAD label
            -- was dead code
            or { key = "uptime",
                 -- "Workload" is an analysis word; a run's cast count is
                 -- CAST VOLUME (2026-10-01).
                 title = (data.kind == "key") and "CAST VOLUME" or "CASTING" }
        -- THE TANK VIEW (Phase C, 2026-09-30). Mitigation uptime and
        -- self-healing were computed for every tank pull and drawn nowhere.
        -- MITIGATION is the weakest button's uptime against the field - or
        -- its press rate where the client refused aura data mid-fight;
        -- SELF-HEALING the share of damage taken healed back.
        local tsc = data.scores or {}
        if tsc.mitigation or tsc.mitigationRate then
            cards[#cards + 1] = { key = tsc.mitigation and "mitigation" or "mitigationRate",
                                  title = "MITIGATION" }
        end
        if tsc.selfHealing then
            cards[#cards + 1] = { key = "selfHealing", title = "SELF-HEALING" }
        end
        content.cards = content.cards or {}
        local shown = 0
        for _, spec in ipairs(cards) do
            if data.scores[spec.key] then shown = shown + 1 end
        end
        -- [A 1.10.4] 14.2: THE EVIDENCE draws only when it holds a card
        -- (a healer whose overheal isn't measurable has none on this patch)
        drawn.evidenceY = (shown > 0) and y or nil
        -- Say what the numbers are computed over. A key's cast mix is
        -- dominated by trash, which is correct and also not what a
        -- reader assumes when they see a scorecard.
        if shown > 0 then y = TakeHeader((data.kind == "key")
            -- NOT "SCORECARD". The cards beneath carry casts/min,
            -- positions matched and cast-mix overlap - measurements in
            -- native units, each with its sample size, and every one of
            -- them labelled "not scored". The heading was the last
            -- place the old vocabulary survived, and a section called
            -- SCORECARD tells the reader to look for a score before
            -- they have read a single number.
            -- "THE EVIDENCE" now that WHAT TO CHANGE sits above it.
            -- The cards did not move and neither did their numbers -
            -- but a section titled MEASUREMENTS under a section titled
            -- WHAT TO CHANGE invites the reader to start over rather
            -- than to check the claim they just read.
            and "THE EVIDENCE  ·  WHOLE KEY, TRASH INCLUDED"
            or "THE EVIDENCE", y) end
        -- One height, named once, for the same reason the Overview
        -- cards needed it: the size and the y-advance below the row
        -- were two literals two hundred lines apart that had to agree.
        local MCARD_H = 146
        -- A key shows two cards, not three: sized to fill the row so
        -- the scorecard does not look like something failed to load.
        -- [A 1.10.4] 14.2: one card spans the full content width (the
        -- half-width cap left the empty half screenshot 06 shows), and the
        -- dead captionBeside local is gone.
        local cw = (CONTENT_W - T.gap * (math.max(1, shown) - 1)) / math.max(1, shown)
        local drawn = 0
        for i, spec in ipairs(cards) do
            local s = data.scores[spec.key]
            local c = content.cards[i]
            if not c then
                c = CreateFrame("Frame", nil, content)
                c.round = T.Round(c, "round10", T.panel, T.border)
                -- Every element anchored from the TOP with explicit
                -- offsets. Mixing TOPLEFT and BOTTOMLEFT anchors meant
                -- the spacing between the alignment word and the
                -- evidence line was the result of arithmetic nobody
                -- could see - and it came out as a 2px overlap, so the
                -- two lines of text sat on top of each other.
                -- Offsets are: label, number, word, evidence, bar,
                -- confidence. Each gap is at least the line height.
                c.title = T.Label(c, T.type.micro, T.muted)
                c.title:SetPoint("TOPLEFT", 20, -14)
                -- metricSm, not metric. At 34px these were the largest
                -- objects in the addon, on the tab the reviews call its
                -- weakest - and the Overview cards that point AT this
                -- tab now head their answers at 18px. A measurement
                -- printed twice the size of the finding that sent you
                -- to it inverts what the screen is for.
                --
                -- Every offset below moves with it. The old comment
                -- here recorded that the 34px descender did not clear
                -- -66, which is the kind of thing that is only ever
                -- learned by breaking it: the gaps are proportional to
                -- the number, not fixed.
                c.num = T.Label(c, T.type.metricSm, T.text, "GameFontNormalHuge", "semibold")
                c.num:SetPoint("TOPLEFT", 20, -32)
                c.word = T.Label(c, T.type.body, T.text2)
                c.word:SetPoint("TOPLEFT", 20, -68)
                -- the evidence line: your value against the reference's,
                -- in the two colours reserved for exactly that pairing
                c.evidence = T.Label(c, T.type.label, T.text2)
                c.evidence:SetPoint("TOPLEFT", 20, -88)
                c.bar = T.Bar(c, 10, 3)
                c.bar:SetPoint("TOPLEFT", 20, -108)
                c.detail = T.Label(c, T.type.micro, T.muted)
                c.detail:SetPoint("TOPLEFT", 20, -118)
                content.cards[i] = c
            end
            c:Hide()
            if s then
                drawn = drawn + 1
                -- A MEASUREMENT, NOT A GRADE.
                --
                -- This ran good/warn/danger, so a low opener score drew
                -- a red bar - three lines below a comment explaining
                -- that the LABEL is kept neutral precisely so the card
                -- does not read as a red/green report card. The bar was
                -- undoing the thing the label was careful about.
                --
                -- Red and green are the two colours this product has
                -- agreed never to put on a comparison: they say right
                -- and wrong, and the engine reports differences and
                -- declines to rank them. The number and the word
                -- already carry "low" - a reader does not need to be
                -- told twice, once in a colour that means failure.
                --
                -- So the same grammar as every other chart: your value
                -- in T.mine against the reference's own hue. The card
                -- stops grading and goes back to measuring.
                local col = T.mine
                c:ClearAllPoints()
                -- Position by how many have been DRAWN, not by index. A
                -- key has no opener score, so keying on the index left
                -- an empty slot where the first card would have been and
                -- pushed the other two off to the right.
                c:SetPoint("TOPLEFT", (drawn - 1) * (cw + T.gap), y)
                c:SetSize(cw, MCARD_H)
                c.title:SetText(spec.title)
                -- Three logs cannot support a two-digit point estimate.
                -- Below five samples the number is rounded to the nearest
                -- five and marked approximate, so the presentation itself
                -- carries the uncertainty instead of a caption doing all
                -- the work underneath a confident "94".
                local low = (s.samples or 0) < 5
                -- NATIVE UNITS AS THE HEADLINE.
                --
                -- Every score already carried its own evidence - "13 of
                -- 15 positions matched", "49.2 vs 52.1 casts/min" - and
                -- rendered it as a subtitle under a 0-100 number. The
                -- big number was the dominant visual, so three cards
                -- read as three performance scores no matter what the
                -- text underneath said. Removing the overall score and
                -- then keeping three per-card scores kept the mental
                -- model intact.
                --
                -- The evidence IS the measurement. A reader can check
                -- "13 of 15"; nobody can check "87". So the pair moves
                -- up and the normalised value goes away entirely -
                -- it was only ever a re-encoding of numbers already on
                -- the card.
                if s.mine then
                    c.num:SetText(T.hex(T.mine, s.mine))
                elseif low then
                    c.num:SetText(string.format("~%d",
                        math.floor(s.value / 5) * 5))
                else
                    c.num:SetText(string.format("%d", math.floor(s.value + 0.5)))
                end
                local blended = Unscorable(data)
                c.num:SetTextColor(unpack(
                    (s.mine or blended) and T.text or col))
                -- The number carries the signal; the label describes the
                -- relationship. Keeping the label in neutral text stops
                -- the card reading as a red/green report card.
                --
                -- Against a BLENDED reference there is no relationship
                -- to describe. "43% - Low alignment" in red is what a
                -- Voidweaver sees for playing their own tree correctly,
                -- because half the reference is Oracle. The figure is
                -- real and stays; the verdict is an artefact and goes.
                if blended then
                    -- L2: say WHY there is no verdict. SPELL MIX keeps
                    -- the ability it names (S1).
                    -- say the true reason: "mixed reference" was printed
                    -- for a short pull too
                    local whyNot = (data.scores and data.scores.blended) and "mixed reference" or "not compared"
                    c.word:SetText((s.ability and s.unit)
                        and (s.unit .. "  \194\183  " .. whyNot)
                        or whyNot)
                    c.word:SetTextColor(unpack(T.muted))
                else
                    -- MEASUREMENTS, NOT GRADES (2026-10-01). This printed the
                    -- score's verdict ("High alignment") - beside "99%
                    -- reference" on an 86% Shuffle uptime. Under the number,
                    -- what the number measures; the reference on the line
                    -- below; no evaluative word. (s.label is still computed:
                    -- it ranks findings. It is no longer shown.)
                    c.word:SetText(s.unit or "")
                    c.word:SetTextColor(unpack(T.text2))
                end
                -- Evidence over summary: "13 of 15 · reference 15 of 15"
                -- is checkable by a reader; "87" is a thing to believe.
                if s.mine then
                    -- The headline now carries YOUR value, so this line
                    -- carries the reference and the unit. Repeating
                    -- "13 of 15" directly under "13 of 15" spent the
                    -- most valuable row on the card saying nothing.
                    -- The reference, as a fact. The unit moved up to the line
                    -- under the number.
                    -- [A 1.10.3 fix2, F4] a card whose figure is the 8-in-10
                    -- range (SPELL MIX) says so, as the rows and lead do
                    local ev = s.theirs
                        and (T.hex(T.muted, (s.theirsLabel or "reference") .. " ") .. T.hex(T.reference, s.theirs))
                        or ""
                    c.evidence:SetWidth(cw - 24)
                    c.evidence:SetText(ev)
                    c.evidence:Show()
                else
                    c.evidence:Hide()
                end
                -- Evidence, not confidence, and computed from the real
                -- counts. This passed (samples, samples, samples) - so it
                -- asked "did all N of N agree?" and of course answered
                -- HIGH, every time, for every scorecard. A label that
                -- cannot say anything but "high" is not a label; it is
                -- decoration that looks like a claim. Sample size alone
                -- is what a scorecard actually knows, so ask only that.
                -- Sample context, not a confidence verdict.
                --
                -- This called NS.Confidence(samples, samples, samples) -
                -- asking "did all N of N agree?" - then overrode the
                -- answer with a hand-written high/low split, so the
                -- general confidence API was being forced onto a card
                -- that has better information than it. A scorecard
                -- already shows its own evidence pair; how much data
                -- stands behind it is a fact, and "HIGH CONFIDENCE" on
                -- top of that is a claim the card does not need to make.
                --
                -- Agreement belongs on the finding, which can say
                -- "8 of 10 reference parses agree". Here, just the n.
                local nlog = s.samples or 0
                -- SAY THE SPECIFIC THING, ONCE.
                --
                -- This branch printed "reference blends both hero
                -- trees" on all three cards, directly above a paragraph
                -- saying the same sentence with its reasoning, under a
                -- banner at the top of the tab saying it a third time.
                -- Four statements of one fact, three of them in amber,
                -- on a tab whose problem is that it is already dense.
                --
                -- The identity-gap case stays, because it carries a
                -- NUMBER the paragraph does not repeat per card and the
                -- reader cannot derive. Without one, the card falls
                -- back to its sample size, which is the thing that
                -- belongs in that row anyway.
                --
                -- data.scores.identityGap, not a bare `gap`. This
                -- read a GLOBAL that is never assigned, so it was
                -- always nil and the branch never ran: the card
                -- said "reference blends both hero trees" even when
                -- the real reason was an unmatched identity, which
                -- is a different problem with a different fix.
                --
                -- It compiled, because Lua reads an undefined global
                -- as nil, and no test renders this card. The
                -- explanation two hundred lines below has said it
                -- correctly all along, from the same field.
                local idGap = data.scores and data.scores.identityGap
                if blended and idGap then
                    c.detail:SetText(T.hex(T.text2, string.format(
                        "%.0f%% of the reference is unidentified",
                        idGap * 100)))
                else
                    c.detail:SetText((nlog > 0)
                        and T.hex(T.muted,
                            NS.Plural(nlog, "cast log")
                            .. (nlog < 5 and "  ·  thin sample" or ""))
                        or T.hex(T.muted, s.extra or s.detail or ""))
                end
                c.detail:SetWidth(cw - 24)
                c.word:SetWidth(cw - 24)
                c.bar:SetWidth(cw - 24)
                -- THE BAR IS THE TWO NUMBERS (2026-10-01). It filled to the
                -- internal score, coloured by verdict: nearly full for 86%
                -- uptime against 99% - a picture saying "fine" beside numbers
                -- saying "short". Now your mark and the reference's tick, the
                -- gap between them (T.Bar SetPair, as the cast table draws a
                -- row with no field range). No reference number, no bar.
                local function num(x)
                    return x and tonumber(tostring(x):match("[%d%.]+"))
                end
                -- A range ("11.0 to 12.9") is not one number; a card
                -- that names its bar values (SPELL MIX, S1) says which.
                local mv = s.barMine or num(s.mine)
                local tv = s.barTheirs or num(s.theirs)
                -- 1.10.3 A6: T.RangeBar is the only comparison bar, and a
                -- card has two numbers and no range, so it draws none.
                c.bar:Hide()
                c:Show()
            end
        end
        if drawn > 0 then y = y - MCARD_H - T.gap end

        -- The OVERALL bar is gone. It averaged three measurements that
        -- do not share a scale, printed a grade word next to it, and
        -- then disclaimed itself in small text underneath - which is not
        -- how a reader parses a big coloured number.
        local note
        -- Count the cards ACTUALLY drawn. This said "Three" always, and
        -- a key renders two (no opener in a whole-run comparison), so
        -- the caption contradicted the screen directly above it. A
        -- reader who counts is being told the addon cannot.
        local WORDS = { "One", "Two", "Three", "Four" }
        if data.scores.identityGap or data.scores.blended then
            -- said once, at the top of the tab, as its loud caveat (1.10.3)
            note = nil
        elseif drawn > 0 then
            -- Only when cards were drawn: "0 independent comparisons"
            -- printed above a table of comparisons contradicted it.
            -- Separate comparisons, not a total - said without the word
            -- "score", which a denial still puts in the reader's head
            -- (judge 3a, ruling 7.3's word rule).
            -- [A 1.10.4] 14.2: one card, no caption ("One comparison with
            -- top players' range." had nothing to add together)
            if drawn > 1 then note, y = TakeNote(y, string.format(
                "%s comparisons with top players' range."
                .. " Each measures a different thing, and they are not"
                .. " added together.",
                WORDS[drawn] or tostring(drawn))) end
        end
        -- DAMAGE TAKEN (tank view, 2026-09-30): context, not a verdict -
        -- it depends on the group and the fight as much as on the tank, so
        -- one plain line rather than a scored card.
        local tc = data.tankContext
        if tc and tc.dtps and tc.refDtps and tc.refDtps > 0 then
            local pct = math.floor((tc.dtps / tc.refDtps - 1) * 100 + 0.5)
            local cmp = (pct > 0) and string.format(" (%d%% more)", pct)
                or (pct < 0) and string.format(" (%d%% less)", -pct) or ""
            local dr; dr, y = TakeRow(y)
            dr.left:SetText(T.hex(T.text2, "Damage taken  ")
                .. T.hex(T.text, string.format("%dk per second", math.floor(tc.dtps / 1000 + 0.5)))
                .. T.hex(T.muted, string.format("  \194\183  the reference tanks took %dk%s",
                    math.floor(tc.refDtps / 1000 + 0.5), cmp)))
        end
        y = y - 4
    end

    -- ---- opener as two icon strips ----
    -- OPENER IS A DPS CONCEPT.
    --
    -- A damage rotation has a correct opening sequence and positions
    -- are meaningful ordinals. A healer's first casts are dictated by
    -- what the fight does and who takes damage, so "position 5 differed"
    -- compares two things that were never trying to be the same. Fifteen
    -- rows of mostly-grey positions is also the largest block on the
    -- tab, and for a healer it is the least informative.
    --
    -- The ramp score built from these positions is suppressed with it -
    -- scoring a comparison the tab no longer shows would leave a number
    -- with nothing behind it.
    -- The selected encounter's pull, not the last one anywhere: on a
    -- character who healed a key and then dpsed a boss, the wrong one
    -- decides whether this whole tab speaks in healer terms.
    local selPull = NS.SelectedPull and NS.SelectedPull()
    local isHealer = (selPull and selPull.role == "HEALER")
        or (NS.IsHealer and NS.IsHealer())
    if data.opener and not isHealer then
        -- Remembered per character, defaulting to collapsed: the
        -- summary answers the question and the strip is for checking it.
        local openerOpen = HindsightCharDB and HindsightCharDB.openerOpen
        y = TakeHeader("OPENER", y)
        opPanelTop = y
        -- ONE CAPTION, NOT THREE.
        --
        -- These were three separate rows above an eleven-row list -
        -- where the opener starts, where the field stops agreeing, and
        -- what was left out - each a full sentence, each true, and
        -- together taller than the header they sat under. They are all
        -- qualifiers of the same list, so they read as one line with
        -- the addon's own separator between them.
        --
        -- Every clause is still conditional, so a plain pull with no
        -- pre-pull casts and nothing dropped shows only the sentence
        -- that matters: where the parses stop agreeing.
        local bits = {}
        if data.prePull and data.prePull > 0 then
            bits[#bits + 1] = string.format(
                "%s from before the pull (the ten seconds before combat"
                .. " count)", NS.Plural(data.prePull, "position"))
        end
        if data.openerVariesAfter and data.openerVariesAfter >= 1 then
            bits[#bits + 1] = string.format(
                "the parses agree through position %d, then it is"
                .. " preference", data.openerVariesAfter)
        end
        if data.openerDropped then
            -- Still said rather than silently renumbered: a reader who
            -- popped a toy mid-opener should know why it is not listed.
            -- Raid buffs join the list, because they are now dropped
            -- too and a reader who pre-buffed should know why their
            -- Fortitude is not position 1.
            bits[#bits + 1] = "toys, trinkets and raid buffs left out"
        end
        if openerOpen and #bits > 0 then
            local cap
            cap, y = TakeNote(y, table.concat(bits, "  ·  "))
        end
        -- TWO COLUMNS, TWO HEADINGS, EACH OVER ITS OWN COLUMN.
        --
        -- This was one string with ten spaces in the middle, so "Your
        -- last pull" landed about a third of the way across while the
        -- casts it labels are right-aligned at the far edge - eight
        -- hundred pixels away, over nothing. Spacing text with spaces
        -- only works when the thing below it is spaced with spaces too.
        --
        -- The rows underneath already put the reference on the left and
        -- your cast on the right; the heading now uses the same two
        -- anchors, so it moves with them at any window width.
        -- THE ANSWER, THEN THE STRIP.
        --
        -- Fifteen rows is the largest block on this tab and a reader
        -- has to compare two spell names per row to extract one fact:
        -- where they stopped matching. State that fact, and keep the
        -- rows for the reader who wants to check it.
        --
        -- Collapsed by default. Anyone who has already read the
        -- divergence point does not need thirteen rows confirming it,
        -- and the preference is remembered.
        local firstDiff = nil
        for i = 1, #data.opener do
            local o = data.opener[i]
            -- `noCast` excluded with `weak`: "you diverged at Halo"
            -- must name a cast you actually made instead. A position
            -- you have no entry for is not where you went your own way.
            if not o.weak and not o.same and not o.noCast then
                firstDiff = i break
            end
        end
        local sum; sum, y = TakeRow(y)
        sum.left:SetWidth(CONTENT_W - 200)
        -- NAME BOTH SIDES, AND DO NOT COUNT TO ZERO.
        --
        -- Two faults in one sentence, both visible on a live screen.
        --
        -- "matches through position 0" came from firstDiff - 1 with no
        -- floor: diverging on the very first cast counted back to a
        -- position that does not exist. Zero of anything reads as a
        -- rendering fault, and this one sat above a table that was
        -- working correctly.
        --
        -- "then diverges at Mind Blast" named only the REFERENCE's
        -- spell. Mind Blast is what THEY cast; the player cast Vampiric
        -- Touch. So a reader who knows their own opener - which is
        -- everyone reading this row - sees an ability they did not press
        -- named as the thing they did, and concludes the two columns are
        -- the wrong way round. Naming the pair costs four words and
        -- removes the doubt.
        --
        -- The pair is safe to name: firstDiff already skips `noCast`,
        -- so a divergence always has a cast of the player's to report.
        -- [A 1.10.4] 14.21(2): the words are NS.OpenerLine's (Rotation.lua):
        -- one top player's opener, and "{k} of {N}" only when known. The
        -- summary line and the rows are tagged hindsightOpener: a sequence
        -- fact, the one exemption the simulation's L14(d) allows.
        local function OpenerLine()
            return T.hex(T.text, NS.OpenerLine(data.opener, data.samples))
        end
        sum.left:SetText(OpenerLine())
        sum.hindsightOpener = true
        sum.left.hindsightOpener, sum.right.hindsightOpener = true, true
        sum.right:SetText(T.hex(T.action,
            openerOpen and "hide full opener" or "show full opener"))
        sum:SetScript("OnMouseUp", function()
            HindsightCharDB = HindsightCharDB or {}
            HindsightCharDB.openerOpen = not openerOpen
            if NS.Refresh then NS.Refresh() end
        end)
        sum:SetScript("OnEnter", function(sb) sb.hl:Show() end)
        sum:SetScript("OnLeave", function(sb) sb.hl:Hide() end)
        y = y - 4

        -- FOUR COLUMNS: position, what the field opened with, what you
        -- did, and a badge saying whether those agree.
        --
        -- The verdict used to trail your cast name inline - "Void Volley
        -- (off by one)" - so it moved with the length of the spell and
        -- no two rows agreed on where the answer lived. A badge in its
        -- own column can be scanned down in one pass, which is the only
        -- thing anyone does with this list.
        -- A COLUMN FOR HOW MANY OF THEM AGREED.
        --
        -- The reference sequence is ONE log - the highest-ranked parse
        -- that had casts - and the heading said "REFERENCE (of 20)",
        -- which reads as twenty players agreeing on it. They do not.
        -- Measured over the shipped artifact, per-position agreement
        -- has a median of 0.20 and 84% of positions sit below half, so
        -- the typical row is one player's choice that three others
        -- happened to share.
        --
        -- openerAgree has carried the real number all along and nothing
        -- showed it. Putting it on the row beats any threshold the addon
        -- could pick, because the reader can then discount a 3-of-20 row
        -- themselves instead of being told it is the reference. The
        -- width comes out of MATCH, which only ever holds a short badge.
        OP_F = { 0.07, 0.31, 0.31, 0.13, 0.18 }
        if openerOpen then
        local r; r, y = TakeRow(y)
        Cells(r, nil, OP_F, {
            T.hex(T.muted, "#"),
            -- "TOP PARSE", because that is what openers[0] is. Calling
            -- it the reference promised a consensus the data does not
            -- contain.
            T.hex(T.muted, "TOP PARSE"),
            T.hex(T.muted, "YOUR LAST PULL"),
            T.hex(T.muted, "AGREED"),
            T.hex(T.muted, "MATCH"),
        }, CENTRED)
        y = y - 2
        RowDivider(y, nil, 4)
        y = y - 6
        end
        opTop = y
        local varied = 0
        for i = 1, (openerOpen and math.min(15, #data.opener) or 0) do
            local o = data.opener[i]
            local row; row, y = TakeRow(y)
            Stripe(row, i)
            T.EvidenceRow(row, {
                icon = o.theirIcon or 134400,
                -- The opener names the REFERENCE spell in the icon
                -- column, so that is the one the tooltip describes.
                spellID = o.theirID, spellLabel = o.theirName,
                accent = o.weak and T.border
                    or (o.same and T.border) or T.text2,
            })
            -- A position the field does not agree on is drawn grey:
            -- shown for context, not scored against you.
            row.tile.icon:SetDesaturated(o.weak and true or false)
            if o.weak then varied = varied + 1 end

            local mine = o.yourName or "nothing"
            -- Blank rather than "0 of 20" when agreement is unknown:
            -- an encounter built before openerAgree existed has no
            -- number here, and printing a zero would claim nobody
            -- agreed rather than that nobody counted.
            local agreeTxt = o.agree
                and string.format("%d of %d", o.agree, data.samples or 1)
                or "-"
            Cells(row, nil, OP_F, {
                T.hex(T.muted, tostring(i)),
                T.hex(o.weak and T.muted or T.text2, o.theirName),
                T.hex(o.weak and T.muted or T.text, mine),
                T.hex(T.muted, agreeTxt),
                "",
            }, { "CENTER", "LEFT", "LEFT", "CENTER", "CENTER" })
            -- 14.21(2): an opener row, exempt from L14(d) as a sequence fact
            row.hindsightOpener, row.hindsightOpenerRow = true, true
            for _, c in ipairs(row.cells or {}) do c.hindsightOpener = true end
            -- the reference icon owns the second cell's gutter
            local refX = math.floor(CONTENT_W * OP_F[1])
            row.cells[2]:ClearAllPoints()
            row.cells[2]:SetPoint("LEFT", row, "LEFT", refX + 24, 0)
            row.cells[2]:SetWidth(math.floor(CONTENT_W * OP_F[2]) - 24)
            if row.tile then
                row.tile:ClearAllPoints()
                row.tile:SetPoint("LEFT", row, "LEFT", refX, 0)
            end

            -- The badge says one of three things and never a verdict on
            -- the player: matched, matched a position out, or differed.
            local badgeX = -(math.floor(CONTENT_W * OP_F[5]) / 2)
            if o.weak then
                Badge(row, o.same and "match" or "varies", T.border, badgeX)
            elseif o.same then
                Badge(row, "match", T.border, badgeX)
            elseif o.noCast then
                -- Muted, and worded as the absence it is. Amber here
                -- would rank "we have no cast from you" alongside "you
                -- cast something else", which is a claim the data does
                -- not support.
                Badge(row, "no cast", T.border, badgeX)
            elseif o.near then
                -- The head of a run says how long the run is, so one
                -- inserted cast reads as one event. Six consecutive
                -- "off by one" badges described a single extra cast six
                -- times, which looks like six mistakes.
                Badge(row, (o.shiftRun and o.shiftRun > 1)
                    and ((o.shiftDir == -1) and "skipped a cast" or
                         "extra cast here")
                    or "off by one", T.text2, badgeX)
            elseif o.shifted then
                -- The rest of the run. It MATCHED, a slot over, because
                -- of the cast flagged above - so it is not warning
                -- coloured and not a divergence. Saying nothing at all
                -- would be worse: the reader would see the reference
                -- and their own cast side by side on different rows
                -- with no explanation of why they are offset.
                Badge(row, "shifted", T.border, badgeX)
            else
                Badge(row, "differs", T.text2, badgeX)
            end
        end
        local opBottom = y
        -- Only with the strip open: with it collapsed there are no
        -- greyed rows on screen for this sentence to be about.
        if openerOpen then
            -- SAY WHAT THE LEFT COLUMN IS.
            --
            -- Without this the table is a sequence under a heading, and
            -- every reader assumes a consensus. It is one log, and the
            -- AGREED column is the only thing on screen that says how
            -- alone it is.
            local row; row, y = TakeRow(y)
            row.left:SetWidth(CONTENT_W - INSET - 10)
            row.left:SetText(T.hex(T.muted,
                "The sequence is the highest-ranked parse, not a consensus."
                .. " AGREED is how many of the "
                .. tostring(data.samples or 1)
                .. " logs cast the same thing at that position."))
            if varied > 0 then
                local r2; r2, y = TakeRow(y)
                r2.left:SetWidth(CONTENT_W - INSET - 10)
                r2.left:SetText(T.hex(T.muted, string.format(
                    "%d position%s greyed: top players vary there, so there"
                    .. " is nothing to compare with.",
                    varied, varied == 1 and "" or "s")))
            end
        end
        if opTop and OP_F then
            CellDividers(opTop, opBottom, nil, OP_F)
        end
        if opPanelTop then SectionPanel(opPanelTop, y, nil) end
        y = y - T.margin
    end



    y = y - T.gap
    -- This caption wraps too, so it needs a measured row like the
    -- notices below rather than TakeRow's fixed 24px step.
    -- PX2: no overheal claim where the client cannot report overheal.
    local capText = healerView and ((ohGone
        and "This sees what you cast and how much you healed - not who you healed or whether they needed it. Target choice is most of healing and none of it is here.")
        or "This sees what you cast and how much of it overhealed - not who you healed or whether they needed it. Target choice is most of healing and none of it is here.")
        or nil
    if capText then
        local _cap
        _cap, y = TakeNote(y, capText)
    end

    -- Notices: caveats about this comparison, collected, each on screen.
    local notices = {}
    if data.identityMismatches and #data.identityMismatches > 0 then
        -- named, not only counted (1.10.3, ruling 1.2 / L6): every ability
        -- the tab accounts for appears on it by name, once
        local names, seenN = {}, {}
        for _, m in ipairs(data.identityMismatches) do
            for _, id in ipairs({ m.referenceID, m.observedID }) do
                local nm = id and (SpellName and SpellName(id) or ("Spell " .. tostring(id)))
                if nm and not seenN[nm] then seenN[nm] = true; names[#names + 1] = nm end
            end
        end
        notices[#notices + 1] = { caveat = true, text = string.format(
            "%d spell %s could not be reconciled between your cast log and"
            .. " top players' logs, so %s excluded from the comparison: %s. This"
            .. " is an identity limitation, not a behaviour finding.",
            #data.identityMismatches,
            #data.identityMismatches == 1 and "identity" or "identities",
            #data.identityMismatches == 1 and "it was" or "they were",
            table.concat(names, ", ")) }
    end
    if data.suspectedIdentity and #data.suspectedIdentity > 0 then
        -- Two rows that are probably one button. Presented as a question
        -- with the command to answer it, never merged automatically:
        -- matching rates is evidence, and quietly equating two abilities
        -- on evidence alone would be a worse error than the two rows.
        local top = data.suspectedIdentity[1]
        local more = #data.suspectedIdentity - 1
        notices[#notices + 1] = { colour = T.text, caveat = true, text = string.format(
            "Possible identity difference: top players cast %s at %.1f/min"
            .. " and you cast %s at %.1f/min, but neither casts the other."
            .. " These may be one ability under two ids.%s"
            .. "  Confirm with /hind replaces %d %d, or ignore this if they"
            .. " really are different abilities.",
            tostring(top.referenceName), top.referenceRate,
            tostring(top.observedName), top.observedRate,
            more > 0 and string.format(" (%d other pair%s like this.)",
                more, more == 1 and "" or "s") or "",
            top.referenceID, top.observedID) }
    end
    -- [A 1.10.4] 14.14: the abilities left out as not pressed (refDropped)
    -- are an item of "Not compared, and why", named there once.

    -- 1.10.3 (ruling 1.2): a fold never hides a caveat, so every notice
    -- draws. Two of 1.10.2's five (other hero tree, logged with another
    -- cast) are items of "Not compared, and why", named with its count;
    -- the three left always fit, which is what the old "+N more" fold
    -- showed anyway at three or fewer.
    for _, n in ipairs(notices) do
        local w
        w, y = TakeNote(y, n.text, n.colour)
        -- the identity caveats name what they count (L6) and stay on
        -- screen (14.14, ruling 1.2): tagged, so the simulation's L14(d)
        -- can tell a loud caveat from a sentence singling an ability out
        if n.caveat and type(w) == "table" then
            w.hindsightIdentity = true
            if w.left then w.left.hindsightIdentity = true end
        end
    end
    drawn.noticesShown = #notices

    return y
end

UI.draws.EXECUTION = DrawRotation
