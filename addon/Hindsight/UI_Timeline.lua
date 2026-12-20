-- Hindsight UI_Timeline.lua
-- The pull timeline strip: your casts, the boss mod's mechanic calls,
-- and your death, per pull, with per-track checkboxes. Drawn by the
-- Overview through UI.DrawTimeline. Extracted from UI.lua in the
-- 2026-09-05 split; the body is unchanged, only the shared names below
-- are now bound from the surface UI.lua publishes (it loads first).

local ADDON_NAME, NS = ...
local T = NS.T
local UI = NS.UI

local CONTENT_W = UI.CONTENT_W - 28   -- inside the panel, 14 px each side
local X0 = 14
local content = UI.content
local SectionPanel = UI.SectionPanel
local TakeHeader, TakeRow = UI.TakeHeader, UI.TakeRow

-- ---- the pull timeline ---------------------------------------------
--
-- WHAT IS AND IS NOT ON THIS STRIP.
--
-- Three tracks, all of them things that happened in YOUR pull: the
-- casts you made, the mechanics the boss mod called out, and the moment
-- you died. The concept art has a fourth - the reference's casts on
-- their own row - and it stays off, because SpecData carries no per-cast
-- reference times. It has medians for first use and an opener as
-- ordinals. Drawing a REFERENCE row would mean inventing timestamps and
-- laying them under real ones on a shared axis, which is the single
-- most misleading thing this addon could do.
--
-- The mechanics come from BigWigs (or DBM), recorded per pull. They are
-- warnings rather than the combat log on purpose: a boss has forty
-- spell ids of which four matter, and choosing between them is work the
-- boss mods already did.
local TL_TRACKS = {
    -- White is you, and violet is navigation only (harness_colours).
    { key = "casts",  label = "Your casts", colour = T.you },
    { key = "mech",   label = "Boss abilities", colour = T.text2 },
    { key = "deaths", label = "Deaths",     colour = T.danger },
}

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

local function DrawTimeline(y, data, opts)
    local runMode = opts and opts.run
    local TRACKS = runMode and RUN_TRACKS or TL_TRACKS
    local dur = data and data.duration or 0
    if not dur or dur <= 0 then return y end
    -- BOSS CASTS JOIN BOSS-MOD MESSAGES AS ONE LIST OF MECHANICS.
    -- Merged once, here, in time order, so every path below - the lane
    -- check, the grouped rows, the hover marks - sees both without
    -- knowing there are two sources. A shallow copy: the saved pull is
    -- never written to.
    -- THE BOSS-ABILITIES LANE, MERGED (1.9.1): BigWigs messages (with the
    -- spell id, for the game's tooltip - the old merge dropped it), the
    -- boss's own casts when the client reveals them, and BigWigs bar stops
    -- (NS.BarTicks: named, no id; "Abyssal Rain \194\183 2nd").
    local barTicks = (not runMode) and NS.BarTicks and NS.BarTicks(data) or {}
    if (data.bossAt and #data.bossAt > 0) or #barTicks > 0 then
        local rows = {}
        for i = 1, #(data.mechAt or {}) do
            rows[#rows + 1] = { data.mechAt[i], data.mechName and data.mechName[i],
                                data.mechID and data.mechID[i] }
        end
        for i = 1, #(data.bossAt or {}) do
            rows[#rows + 1] = { data.bossAt[i], data.bossName and data.bossName[i] }
        end
        local ORD = { "1st", "2nd", "3rd" }
        for _, k in ipairs(barTicks) do
            local nm = k.name
            if k.n then nm = nm .. " \194\183 " .. (ORD[k.n] or (k.n .. "th")) end
            rows[#rows + 1] = { k.t, nm }
        end
        table.sort(rows, function(a, b) return a[1] < b[1] end)
        local merged = {}
        for k, v in pairs(data) do merged[k] = v end
        merged.mechAt, merged.mechName, merged.mechID = {}, {}, {}
        for i, r in ipairs(rows) do
            merged.mechAt[i], merged.mechName[i], merged.mechID[i] = r[1], r[2], r[3]
        end
        data = merged
    end
    local hasCasts = data.castAt and #data.castAt > 0
    local hasMech = data.mechAt and #data.mechAt > 0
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

    y = TakeHeader(string.format(runMode and "YOUR RUN  ·  %s  ·  %d:%02d"
        or "PULL TIMELINE  ·  %s  ·  %d:%02d",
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

    local function XAt(sec)
        local r = sec / dur
        if r < 0 then r = 0 elseif r > 1 then r = 1 end
        return math.floor(CONTENT_W * r)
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

    -- ONE ROW PER MECHANIC, not one row for all of them.
    --
    -- The strip drew every mechanic into a single amber lane, so eleven
    -- identical ticks said a mechanic happened eleven times and never
    -- which one. The name was recorded all along and reachable only by
    -- hovering each tick in turn, which is not reading a chart.
    --
    -- The earlier note here argued against labels because eleven names
    -- across 1100px would smear - correct, for labels ON the marks. The
    -- answer is the gutter this strip already has: name it once on the
    -- left, put its own times on its own line. Three mechanics become
    -- three readable rows instead of one anonymous one, which is what a
    -- boss timeline looks like everywhere else.
    --
    -- Capped, because a fight with twenty distinct warnings would push
    -- everything else off the tab. The commonest are kept - they are
    -- the ones a pattern could live in - and the tail is pooled into a
    -- single row rather than dropped, because "and eight others" is a
    -- fact and silence is not.
    local function mechTracks()
        -- WHAT KILLED YOU IS A BOSS ABILITY TOO.
        --
        -- Mechanic rows come from boss-mod announcements, and a mod
        -- announces only what it is configured to. On one encounter
        -- that was six "Adds (n)" warnings and nothing else, so the
        -- strip showed one row of adds while SURVIVAL, a tab over,
        -- listed Shatter, Frost Orb and Unending Tides with their
        -- exact times - read from the death records, which this
        -- never received.
        local haveMech = data.mechAt and #data.mechAt > 0
        local haveDeath = data.deathAt and #data.deathAt > 0
        if not (haveMech or haveDeath) then return {} end
        -- Boss-mod counters ("Adds (3)", "Add (3) soon") are stripped
        -- so every firing of one mechanic lands on one row. The rule
        -- and its reasons live with the recorder: NS.MechBaseName in
        -- Rotation.lua.
        local baseName = NS.MechBaseName

        local byName, order, killer = {}, {}, {}
        -- Deaths first, so a killing ability keeps its row when the cap
        -- bites: what actually killed you outranks what a boss mod was
        -- configured to shout about.
        for i = 1, (haveDeath and #data.deathAt or 0) do
            local nm = baseName((data.deathName and data.deathName[i])
                or "Death")
            if not byName[nm] then byName[nm] = {}; order[#order + 1] = nm end
            byName[nm][#byName[nm] + 1] = data.deathAt[i]
            killer[nm] = true
        end
        for i = 1, (haveMech and #data.mechAt or 0) do
            local nm = baseName((data.mechName and data.mechName[i])
                or "Mechanic")
            if not byName[nm] then
                byName[nm] = {}
                order[#order + 1] = nm
            end
            byName[nm][#byName[nm] + 1] = data.mechAt[i]
        end
        table.sort(order, function(a, b)
            local ca, cb = #byName[a], #byName[b]
            -- Killing abilities to the top, then by how often, then
            -- by name so a tie cannot reshuffle rows between draws.
            if killer[a] ~= killer[b] then
                return killer[a] and true or false
            end
            if ca ~= cb then return ca > cb end
            return a < b
        end)
        local out = {}
        -- EVERY ABILITY, ITS OWN LANE (2026-09-29). Capped at six with the
        -- rest folded into "N others", a boss with more abilities never
        -- showed some of them by name. One lane each, a tick per cast.
        for i = 1, #order do
            local nm = order[i]
            out[#out + 1] = { key = "mech", label = nm,
                              colour = killer[nm] and T.danger or T.text2,
                              times = byName[nm] }
        end
        return out
    end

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

    local tracks = {}
    for _, tr in ipairs(TRACKS) do
        if tr.key == "mech" then
            -- THREE LANES (2026-09-30, your note): casts, boss abilities,
            -- deaths. A lane per ability spread the strip thin; one lane
            -- where every tick names itself on hover says more.
            local _ = mechTracks
            tracks[#tracks + 1] = tr
        else
            tracks[#tracks + 1] = tr
        end
    end

    local lanesTop = y   -- where the lanes begin: the gridlines run from here
    for _, tr in ipairs(tracks) do
      if tr.key == "group" then
        -- A section label, not a lane: no line, no ticks.
        local g; g, y = TakeRow(y, { x = X0, w = CONTENT_W })
        g.left:SetText(T.hex(T.muted, tr.label))
      else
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
                    GameTooltip:SetOwner(s, "ANCHOR_TOP")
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
            if tr.key == "casts" and hasCasts then
                for i = 1, #data.castAt do Mark(data.castAt[i], 1, 0.75) end
            elseif tr.key == "mech" and tr.times then
                -- This row's own times, named once in the gutter. The
                -- hover stays: it carries the timestamp, which the row
                -- label cannot.
                for _, sec in ipairs(tr.times) do
                    -- 3px, not 2. A single-pixel-plus tick on a 1400px
                    -- strip is a speck; at three it reads as an event
                    -- without becoming a block that hides how close
                    -- two casts were.
                    Mark(sec, 3, 0.85)
                    MechHot(sec, tr.label)
                end
            elseif tr.key == "mech" and hasMech then
                -- THE MARK SAYS WHEN. THE NAME SAYS WHAT.
                --
                -- The recorder has written `mechName` alongside
                -- `mechAt` since it was added - BigWigs hands over the
                -- label with the warning, and Demo generates both - and
                -- this strip has only ever drawn the times. A row of
                -- identical amber ticks tells you a mechanic happened
                -- eleven times and never which one, which is the least
                -- useful half of what was recorded.
                --
                -- A hover area rather than a label: eleven names across
                -- 1100px would overlap into a smear, and the strip's
                -- job is shape at a glance.
                -- One lane (2026-09-30): numbered repeats hover as their
                -- base ("Adds"), and abilities that killed you are red.
                local base = NS.MechBaseName or function(v) return v end
                local killed = {}
                for _, d in ipairs(deathList) do
                    if d[2] then killed[base(d[2])] = true end
                end
                for i = 1, #data.mechAt do
                    local nm = base((data.mechName and data.mechName[i]) or "Mechanic")
                    Mark(data.mechAt[i], 2, 0.85, killed[nm] and T.cost or nil)
                    MechHot(data.mechAt[i], nm, data.mechID and data.mechID[i])
                end
            elseif tr.key == "bosses" and data.encAt then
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
                        GameTooltip:SetOwner(s, "ANCHOR_TOP")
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
            elseif tr.key == "mech" and not hasMech and data.bossDiag
                and ((data.bossDiag.secret or 0) > 0 or (data.bossDiag.blizz or 0) > 0) then
                -- WITHHELD, NOT ABSENT (1.9.0). A live raid pull: BigWigs sent
                -- nothing, all 184 boss casts were withheld, and Blizzard's
                -- timeline events carried spellID and spellName as secrets.
                -- Nothing named an ability, so the lane says why it is empty
                -- rather than looking broken.
                -- What the game WILL say after the pull: the abilities that
                -- hit you, from its damage meter (1.9.1).
                local ts = data.dm and data.dm.takenSpells
                local top = {}
                for id, v in pairs(type(ts) == "table" and ts or {}) do
                    if type(v) == "table" and tonumber(v.amount) then
                        top[#top + 1] = { name = v.name or (NS.SpellName and NS.SpellName(tonumber(id)))
                            or ("Spell " .. tostring(id)), amount = v.amount }
                    end
                end
                table.sort(top, function(a, b) return a.amount > b.amount end)
                if #top > 0 then
                    local names = {}
                    for i = 1, math.min(3, #top) do names[i] = top[i].name end
                    lbl.right:SetText(T.hex(T.muted, "No boss mod  \194\183  hit you most: ")
                        .. T.hex(T.text2, table.concat(names, ", ")))
                else
                    lbl.right:SetText(T.hex(T.muted,
                        "Boss abilities are hidden from addons on this client"))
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
                        GameTooltip:SetOwner(s, "ANCHOR_TOP")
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
    local _ = XAt
    SectionPanel(topTL, y, nil)
    return y - 4
end

UI.DrawTimeline = DrawTimeline
