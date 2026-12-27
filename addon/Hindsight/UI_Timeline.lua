-- Hindsight UI_Timeline.lua
-- A key's run strip: where each boss was pulled and where you died, over
-- the whole run, with a checkbox per lane. Drawn by Deep dive's key page
-- through UI.DrawTimeline. Extracted from UI.lua in the 2026-09-05 split.
-- (The cleanup, Dec 27: the boss pull's timeline - your casts, boss
-- abilities and deaths - is gone; no screen drew it any more.)

local ADDON_NAME, NS = ...
local T = NS.T
local UI = NS.UI

local CONTENT_W = UI.CONTENT_W - 28   -- inside the panel, 14 px each side
local X0 = 14
local content = UI.content
local SectionPanel = UI.SectionPanel
local TakeHeader, TakeRow = UI.TakeHeader, UI.TakeRow

local function TimelineOn(key)
    local db = HindsightCharDB and HindsightCharDB.timeline
    if not db then return true end          -- default: everything shown
    if db[key] == nil then return true end
    return db[key] and true or false
end

-- A KEY'S RUN (B5): two lanes - where each boss was pulled, and where you
-- died - over the whole run. The casts bar is solid across 23 minutes and
-- the mechanics lane is dozens of trash warnings; neither says anything at
-- this scale. Boss names are printed on the strip, not only on hover.
local RUN_TRACKS = {
    { key = "bosses", label = "Boss pulls",  colour = T.text },
    { key = "deaths", label = "Your deaths", colour = T.danger },
}

local function DrawTimeline(y, data)
    local TRACKS = RUN_TRACKS
    local dur = data and data.duration or 0
    if not dur or dur <= 0 then return y end
    local hasCasts = data.castAt and #data.castAt > 0
    -- boss casts counted with the boss mod's messages, as the merge they
    -- fed did (a run has no bar ticks)
    local hasMech = (data.mechAt and #data.mechAt > 0) or (data.bossAt and #data.bossAt > 0)
    if not hasCasts and not hasMech and not data.diedAt then
        -- Say why it is empty ONCE, and only where a reader is looking
        -- for it. Cast times and mechanics started being recorded in
        -- this version, so every pull before it has a duration and
        -- nothing to draw - which without this line reads as broken.
        y = TakeHeader("PULL TIMELINE", y)
        local topE = y
        local r; r, y = TakeRow(y)
        r.left:SetWidth(CONTENT_W - 20)
        r.left:SetText(T.hex(T.muted,
            "Nothing recorded for this pull. Cast times and boss-mod"
            .. " mechanics are new, so the timeline fills in from your"
            .. " next pull onward."))
        SectionPanel(topE, y, nil)
        return y - 4
    end

    y = TakeHeader(string.format("YOUR RUN  ·  %s  ·  %d:%02d",
        tostring(data.label or "last pull"),
        math.floor(dur / 60), math.floor(dur % 60)), y)
    local topTL = y

    -- The filters. Checkboxes rather than a legend, because the tracks
    -- overlap on a busy pull and the only way to read one is to turn
    -- the others off.
    content.tlBoxes = content.tlBoxes or {}
    local bx = 0
    for i, tr in ipairs(TRACKS) do
        local cb = content.tlBoxes[i]
        if not cb then
            cb = CreateFrame("Button", nil, content)
            cb:SetSize(120, 16)
            cb.box = T.Fill(cb, T.border, 1, "ARTWORK")
            cb.box:SetPoint("LEFT", 0, 0)
            cb.box:SetSize(9, 9)
            cb.mark = T.Fill(cb, T.violet, 1, "OVERLAY")
            cb.mark:SetPoint("LEFT", 2, 0)
            cb.mark:SetSize(5, 5)
            cb.txt = T.Label(cb, T.type.micro, T.muted)
            cb.txt:SetPoint("LEFT", 15, 0)
            content.tlBoxes[i] = cb
        end
        cb:ClearAllPoints()
        cb:SetPoint("TOPLEFT", X0 + bx, y - 2)
        cb.txt:SetText(tr.label)
        -- [B 1.10.3 fix2] F5 (398cbf7f): the three keys were one violet
        -- square each and no longer told the lanes apart. The swatch is
        -- its own lane's mark colour (white casts, grey boss abilities,
        -- coral deaths); gold stays reserved for "outside the range".
        local lc = tr.colour or T.text2
        cb.mark:SetColorTexture(lc[1], lc[2], lc[3], 1)
        cb.mark:SetShown(TimelineOn(tr.key))
        cb:SetScript("OnClick", function()
            HindsightCharDB = HindsightCharDB or {}
            HindsightCharDB.timeline = HindsightCharDB.timeline or {}
            local t2 = HindsightCharDB.timeline
            t2[tr.key] = not TimelineOn(tr.key)
            NS.Refresh()
        end)
        cb:Show()
        bx = bx + 130
    end
    y = y - 26

    -- One row per track, so a dense cast row cannot bury a single
    -- death. Rows are thin: this is a strip chart, not a gantt.
    content.tlTicks = content.tlTicks or {}
    content.tlHots = content.tlHots or {}
    local used, hotUsed = 0, 0
    local function Tick(x, w, h, dy, colour, alpha)
        used = used + 1
        local t2 = content.tlTicks[used]
        if not t2 then
            t2 = T.Fill(content, T.text2, 1, "OVERLAY")
            content.tlTicks[used] = t2
        end
        t2:ClearAllPoints()
        t2:SetPoint("TOPLEFT", X0 + x, dy)
        t2:SetSize(w, h)
        t2:SetColorTexture(colour[1], colour[2], colour[3], alpha or 0.9)
        t2:Show()
    end

    -- Lanes are 14px of mark inside a 24px row, and the label sits in
    -- a fixed 110px gutter rather than on its own line above the lane -
    -- three tracks each spending a row on a name and a row on marks is
    -- six rows to show three things.
    -- 14 -> 18. With one lane per mechanic the strip gained rows, and
    -- at 14px a name, its lane and its marks were pressed together
    -- hard enough that the eye had to work to tell which mark belonged
    -- to which row. Four pixels per lane costs about 30px on a tab
    -- that scrolls and buys back the readability the extra rows spent.
    local ROW_H, LANE = 20, 130

    -- EVERY DEATH, WITH ITS KILLER, built once for both lanes: the death
    -- ticks name it on hover and the abilities lane draws it red. From the
    -- comparison's deathAt/deathName pair when present; otherwise from the
    -- pull's own death records (the Overview draws from the raw pull),
    -- read as Rotation reads them - the spell name first, then the cause.
    local deathList = {}
    for i, t in ipairs(data.deathAt or {}) do
        deathList[#deathList + 1] = { t, data.deathName and data.deathName[i] }
    end
    if #deathList == 0 and type(data.deaths) == "table" then
        for _, d in ipairs(data.deaths) do
            local when = type(d) == "table" and tonumber(d.t)
            local what = type(d) == "table" and (d.spellName or d.cause)
            if when then
                deathList[#deathList + 1] = { when,
                    (type(what) == "string" and what ~= "") and what or nil }
            end
        end
    end
    if #deathList == 0 and data.diedAt then deathList[1] = { data.diedAt, nil } end

    local lanesTop = y   -- where the lanes begin: the gridlines run from here
    for _, tr in ipairs(TRACKS) do
        local on = TimelineOn(tr.key)
        local lbl; lbl, y = TakeRow(y, { x = X0, w = CONTENT_W })
        lbl.left:SetText(T.hex(on and T.text2 or T.border, tr.label))
        -- the lane behind the ticks, so an empty track still reads as a
        -- track rather than as a missing row
        Tick(LANE, CONTENT_W - LANE, 1, y + ROW_H, T.border, on and 0.5 or 0.25)
        if on then
            local W2 = CONTENT_W - LANE
            local function Mark(sec, w, alpha, colour)
                local x = LANE + math.floor(W2 * math.min(1,
                    math.max(0, sec / dur)))
                Tick(x, w, ROW_H - 4, y + ROW_H + (ROW_H - 4) / 2,
                    colour or tr.colour, alpha)
            end
            -- Anchored to exactly the mark's own rect, only wider. A
            -- 2px hit area is not something a hand can find, and
            -- computing the geometry a second time is how a hover ends
            -- up describing the tick next to the one under the cursor.
            local function MechHot(sec, name, sid)
                local x = LANE + math.floor(W2 * math.min(1,
                    math.max(0, sec / dur)))
                hotUsed = hotUsed + 1
                local h2 = content.tlHots[hotUsed]
                if not h2 then
                    h2 = CreateFrame("Button", nil, content)
                    h2:SetScript("OnLeave", function()
                        GameTooltip:Hide()
                    end)
                    content.tlHots[hotUsed] = h2
                end
                h2:ClearAllPoints()
                h2:SetPoint("TOPLEFT", X0 + x - 4,
                    y + ROW_H + (ROW_H - 4) / 2)
                h2:SetSize(9, ROW_H - 4)
                h2.mechName, h2.mechAt = name, sec
                h2.hotKind, h2.deathName, h2.mechID = nil, nil, sid
                -- ABOVE THE ROWS (2026-09-30). Every pooled row is mouse-
                -- enabled and the lane rows cover these ticks, so in game
                -- the rows took the mouse and no tooltip ever showed.
                h2:SetFrameLevel((content:GetFrameLevel() or 1) + 20)
                h2:EnableMouse(true)
                h2:SetScript("OnEnter", function(s)
                    T.TipOwner(s, "ANCHOR_TOP")
                    GameTooltip:ClearLines()
                    -- An unnamed mechanic still gets a tooltip saying
                    -- so. Silence would read as a broken hover rather
                    -- than as a boss mod that gave no label.
                    -- With a spell id, the game's own tooltip: icon, name
                    -- and what it does. Without one, the boss mod's name.
                    -- ONE SHAPE FOR EVERY TICK (1.9.1): name, then time. The
                    -- game's spell tooltip could only appear on ticks with a
                    -- real spell id - bar stops and text-keyed messages have
                    -- none - and a lane mixing the two read as inconsistent.
                    GameTooltip:AddLine(s.mechName or "Mechanic (unnamed)", 1, 1, 1)
                    GameTooltip:AddLine(string.format("at %d:%02d",
                        math.floor(s.mechAt / 60),
                        math.floor(s.mechAt % 60)), 0.7, 0.7, 0.7)
                    GameTooltip:Show()
                end)
                h2:Show()
            end
            if tr.key == "bosses" and data.encAt then
                -- The key's boss PULLS (encAt/encName, ENCOUNTER_START in a
                -- key) - never bossAt, which holds every boss CAST and would
                -- print each one as a pull.
                -- Each boss pull: a tick, its name printed beside it, and a
                -- hover with the name and the time.
                content.tlBossLbl = content.tlBossLbl or {}
                for i, t in ipairs(data.encAt) do
                    local nm = (data.encName and data.encName[i]) or "Boss"
                    Mark(t, 3, 1)
                    MechHot(t, nm)
                    local h = content.tlHots[hotUsed]
                    h.hotKind = "boss"
                    h:SetScript("OnEnter", function(s)
                        T.TipOwner(s, "ANCHOR_TOP")
                        GameTooltip:ClearLines()
                        GameTooltip:AddLine(s.mechName or "Boss", 1, 1, 1)
                        GameTooltip:AddLine(string.format("pulled at %d:%02d",
                            math.floor(s.mechAt / 60), math.floor(s.mechAt % 60)),
                            0.7, 0.7, 0.7)
                        GameTooltip:Show()
                    end)
                    local lb = content.tlBossLbl[i]
                    if not lb then
                        lb = T.Label(content, T.type.micro, T.text2)
                        content.tlBossLbl[i] = lb
                    end
                    local bx = LANE + math.floor(W2 * math.min(1, math.max(0, t / dur)))
                    lb:ClearAllPoints()
                    lb:SetPoint("LEFT", content, "TOPLEFT", X0 + bx + 6, y + ROW_H / 2 + 2)
                    lb:SetText(T.hex(T.text2, nm))
                    lb:Show()
                end
            elseif tr.key == "deaths" and #deathList > 0 then
                -- Each death, and on hover what killed you - the cause the
                -- Survival tab reads from the same death records.
                local list = deathList
                for _, d in ipairs(list) do
                    Mark(d[1], 3, 1)
                    MechHot(d[1], "You died")
                    local h = content.tlHots[hotUsed]
                    h.hotKind, h.deathName = "death", d[2]
                    h:SetScript("OnEnter", function(s)
                        T.TipOwner(s, "ANCHOR_TOP")
                        GameTooltip:ClearLines()
                        GameTooltip:AddLine("You died", 1, 0.3, 0.43)
                        if s.deathName then
                            GameTooltip:AddLine("Killed by " .. s.deathName, 1, 1, 1)
                        end
                        GameTooltip:AddLine(string.format("%d:%02d",
                            math.floor(s.mechAt / 60), math.floor(s.mechAt % 60)),
                            0.7, 0.7, 0.7)
                        GameTooltip:Show()
                    end)
                end
            end
        end
    end

    -- The axis, in minutes. A strip with no scale is a texture.
    --
    -- Start label sits under the lanes rather than at the panel edge,
    -- so "0:00" lines up with where the marks actually begin.
    -- A TIME AXIS YOU CAN READ (2026-09-30): marked every 30 seconds
    -- (every 60 past six minutes, 120 past fifteen, so a long fight stays
    -- legible), with a faint line through the lanes at each mark - so a
    -- tick's time reads by eye, not only on hover.
    local axisTop = y
    local axis; axis, y = TakeRow(y, { x = X0 + LANE, w = CONTENT_W - LANE })
    axis.left:SetText(T.hex(T.muted, "0:00"))
    axis.right:SetText(T.hex(T.muted, string.format("%d:%02d",
        math.floor(dur / 60), math.floor(dur % 60))))
    do
        local step = (dur <= 360) and 30 or (dur <= 900) and 60 or 120
        local W3 = CONTENT_W - LANE
        content.tlAxis = content.tlAxis or {}
        local n = 0
        -- A MARK CLEAR OF THE END TIME. A third of a step from the end was
        -- not enough once the lanes narrowed (task 10c): on a 23:07 key
        -- "22:00" ran into "23:07". Measured in pixels, the room for two
        -- labels side by side.
        local END_CLEAR = 56
        for t = step, dur - step / 3, step do
            local x = LANE + math.floor(W3 * (t / dur))
            if W3 - (x - LANE) >= END_CLEAR then
                n = n + 1
                local lb = content.tlAxis[n]
                if not lb then
                    lb = T.Label(content, T.type.micro, T.muted)
                    content.tlAxis[n] = lb
                end
                lb:ClearAllPoints()
                lb:SetPoint("TOP", content, "TOPLEFT", X0 + x, axisTop - 5)
                lb:SetText(T.hex(T.muted, string.format("%d:%02d",
                    math.floor(t / 60), math.floor(t % 60))))
                lb:Show()
                -- the faint line up through every lane above this mark
                Tick(x, 1, lanesTop - axisTop, lanesTop, T.border, 0.55)
            end
        end
        for i = n + 1, #content.tlAxis do content.tlAxis[i]:Hide() end
    end

    for i = used + 1, #content.tlTicks do content.tlTicks[i]:Hide() end
    -- Pooled frames outlive the draw that made them. A pull with three
    -- mechanics after one with eleven leaves eight hover areas over
    -- empty lane, each still describing a mechanic from the previous
    -- pull - the same class of bug as the death markers that persisted
    -- on the progress strip.
    for i = hotUsed + 1, #content.tlHots do content.tlHots[i]:Hide() end
    SectionPanel(topTL, y, nil)
    return y - 4
end

UI.DrawTimeline = DrawTimeline
