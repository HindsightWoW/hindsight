-- Hindsight UI_Survival.lua
-- The SURVIVAL tab: what killed you, the damage that led to it, which
-- defensives were available, and the patterns across the night. This
-- is the tab the rest of the addon is measured against - problem,
-- then evidence, then context - so it moved LAST and unchanged.
-- Extracted from UI.lua in the 2026-09-05 split; only the shared names
-- below are now bound from the surface UI.lua publishes (it loads
-- first). Renders MythicMirror's analysis inside this shell; the
-- recording layer runs regardless of which tab is open, so this is
-- purely a view.

local ADDON_NAME, NS = ...
local T = NS.T
local UI = NS.UI

local Call = NS.Call
local CONTENT_W, CENTRED = UI.CONTENT_W, UI.CENTRED
local INSET = UI.INSET   -- rows start INSET in from the panel's edge (UI.lua): a full-width line is that much narrower
local content = UI.content
local ColW = UI.ColW
local SectionPanel, RowDivider = UI.SectionPanel, UI.RowDivider
local HeaderStripe = UI.HeaderStripe
local Cells, CellDividers = UI.Cells, UI.CellDividers
local TakeHeader, TakeRow, TakeNote = UI.TakeHeader, UI.TakeRow, UI.TakeNote
local TakeBar, Badge, Stripe = UI.TakeBar, UI.Badge, UI.Stripe
local FitRow = UI.FitRow

-- ============================================================
-- DEATHS tab
-- ============================================================
-- Renders MythicMirror's analysis inside this shell. The recording layer
-- runs regardless of which tab is open, so this is purely a view.

local function MMSummary()
    local MM = NS.MM
    if not MM then return nil, "Death recording is not loaded." end

    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    local name = sel and sel.name
    local isDungeon = sel and sel.kind == "dungeon"

    local hist = MM.Hist and MM.Hist() or nil
    if not hist then return nil, "Death recording is not available." end

    -- BOTH RETURNS. The first is a bare encounter id now that
    -- history is merged across difficulties, so it is a label rather
    -- than a lookup; the second is the merged table and is what the
    -- summary builders need. Taking only the first is what made this
    -- tab go blank.
    local selectedKey, selectedHist
    if NS.SelectedDeathKey then
        selectedKey, selectedHist = NS.SelectedDeathKey()
    end

    if isDungeon and MM.BuildRunSummary then
        local key = selectedKey
        -- If the selected dungeon has a live/just-finished run, the exact
        -- mapID key is authoritative. Do not fall back to another dungeon
        -- with the same display name.
        if not key and MM.lastRunKey and tostring(MM.lastRunKey) == tostring(sel and sel.id)
            and hist.runs[MM.lastRunKey] then
            key = MM.lastRunKey
        end
        if key then return MM.BuildRunSummary(key), nil, nil end
        -- A key's deaths are only written to history when the RUN ends.
        -- Die three times, alt-tab to look, and the tab says "nothing
        -- recorded" - which reads as the addon being broken, because from
        -- where the player is standing it is. Say what is actually true.
        local live = MM.run
        if live and live.deaths and #live.deaths > 0 then
            local names = {}
            for i = 1, math.min(3, #live.deaths) do
                names[i] = tostring(live.deaths[i].spellName
                    or live.deaths[i].cause or "?")
            end
            return nil, string.format(
                "%s recorded in this run so far (%s).@They are saved when the"
                .. " key ends - finish or leave the dungeon and they appear here.",
                NS.Plural(#live.deaths, "death"), table.concat(names, ", "))
        end
        return nil, "No runs recorded in " .. tostring(name) .. " yet."
    end

    if MM.BuildEncounterSummary then
        local key = selectedKey
        if key then
            -- THIRD RETURN: the record the summary was built from.
            --
            -- PULL BY PULL used to find its own encounter, by walking
            -- pairs(hist.encounters) and breaking on the first name that
            -- CONTAINED the selection. Three things wrong with that and
            -- all three were visible on one screen: pairs order is
            -- unspecified, so with a boss stored under two difficulty
            -- keys it took an arbitrary bucket; a substring match
            -- cross-matches bosses whose names contain one another; and
            -- the tiles above it went through SelectedDeathKey and got
            -- the MERGED record, so the two halves of the tab counted
            -- different pulls. A live screenshot read 17 PULLS and 11
            -- DEATHS above a table listing six pulls and three deaths.
            --
            -- The merge that fixes it already existed - the note in
            -- Core.lua's SelectedDeathKey describes this defect
            -- exactly - and the table simply never got converted. So
            -- hand the record down rather than letting a second caller
            -- re-derive it: one lookup, one answer, and no way for the
            -- two to disagree again.
            -- tonight's pulls, or the last 20 (owner, Dec 22): never a
            -- total over every saved pull in a headline or a tile
            local rec = NS.RecentRec and NS.RecentRec(selectedHist) or selectedHist
            return MM.BuildEncounterSummary(rec or key), nil, rec
        end
    end

    local n = 0
    for _ in pairs(hist.encounters or {}) do n = n + 1 end
    if n > 0 then
        return nil, string.format(
            "Nothing recorded on %s yet. %d other encounter%s have history.",
            tostring(name or "this encounter"), n, n == 1 and "" or "s")
    end
    return nil, "No pulls recorded yet."
end

-- [B 1.10.3] B7: SURVIVAL'S LEAD, from ruling 009's closed templates S1
-- to S4 (section 1.3), word for word. One source for the tab's card, the
-- Overview's lead and /hind debug. `s` is the encounter summary, `rec`
-- the merged history it was built from, `sel` the selected encounter.
-- Returns { template, text, sub } or nil (a key: no template covers it).
local function Clock(t)
    -- [F3 1.10.3] cut the seconds, as every other clock on the tabs does
    -- (the cause table under this card said 9:22 where this said 9:23)
    t = math.floor(tonumber(t) or 0)
    return string.format("%d:%02d", math.floor(t / 60), t % 60)
end
-- The earliest and latest time into a pull at which this cause killed
-- you, from the deaths themselves (never the first three of a list).
local function CauseTimes(c, rec)
    local lo, hi
    -- a row grouped by attacker (melee: MM.DeathCauseKey) matches by
    -- that key; the bare label is the same for every attacker
    local MM = NS.MM
    local byKey = type(c.key) == "string" and c.key:find("^melee:") and MM and MM.DeathCauseKey
    for _, p in ipairs((rec and rec.pulls) or {}) do
        for _, d in ipairs(p.deaths or {}) do
            local same
            if byKey then
                same = MM.DeathCauseKey(d) == c.key
            else
                same = (c.causeID and d.causeID == c.causeID)
                    or (not c.causeID and (d.spellName or d.cause) == (c.spellName or c.cause))
            end
            local t = tonumber(d.t)
            if same and t then
                if not lo or t < lo then lo = t end
                if not hi or t > hi then hi = t end
            end
        end
    end
    if not lo and type(c.times) == "table" then
        for _, t in ipairs(c.times) do
            t = tonumber(t)
            if t and (not lo or t < lo) then lo = t end
            if t and (not hi or t > hi) then hi = t end
        end
    end
    return lo, hi
end
NS.SurvivalCauseTimes = CauseTimes

-- A melee hit has no spell, so no icon: the rows beside it have one, and a
-- bare dot read as a fault. The game's own melee picture.
local MELEE_ICON = "Interface\\Icons\\Ability_MeleeDamage"
local MELEE_SPELL = 6603   -- the damage meter's id for a swing (Auto Attack)
-- the game's melee label is translated (MM_Core, _G.MELEE): "Melee" too
local function IsMelee(name)
    local lab = NS.MM and NS.MM.MELEE_LABEL
    name = tostring(name or "")
    return name:match("^Melee") ~= nil
        or (type(lab) == "string" and lab ~= "" and name:sub(1, #lab) == lab)
end
local function HitIcon(icon, name)
    if icon then return icon end
    return IsMelee(name) and MELEE_ICON or nil
end
NS.SurvivalHitIcon = HitIcon   -- harness_survivallead
local function CauseName(c)
    local nm = c.spellName or tostring(c.cause or "?"):gsub("%s*%b()%s*$", "")
    return tostring(nm)
end
local function CauseSource(c)
    return tostring(c.cause or ""):match("%(([^()]+)%)%s*$")
end
function NS.SurvivalLeadOf(s, rec, sel)
    if sel and sel.kind == "dungeon" then return nil end
    if not s then
        local head = NS.NoPullText and NS.NoPullText(sel)
        if not head then return nil end
        return { template = "S4", text = head }
    end
    if s.runs and not s.pulls then return nil end
    local n = tonumber(s.pulls) or 0
    -- [B 1.10.3 fix2] D3: "{n} {D} pulls", or "{n} pulls ... on this
    -- boss, all difficulties" when the selected pull's difficulty is
    -- unknown (rec.difficultyName absent), word for word (section 13).
    local pulls = NS.ScopedPulls(n, rec, true)     -- "... on this boss"
    local all = NS.ScopeSuffix(rec)
    -- THE DEATHS THAT COUNTED, AS FOCUS SPEAKS OF THEM (screenshot fix 4,
    -- Dec 26): this led with what killed you most over every death ("melee
    -- hits have killed you 3 times") while Focus said 19 of 22 came after
    -- the pull was lost. The summary's counted causes (countedClusters,
    -- the deaths NS.MM.DeathCounted calls counted) lead now.
    local counted = tonumber(s.countedDeaths)
    local c = s.countedClusters and s.countedClusters[1]
    local m = c and c.members and c.members[1]
    if c and m and (c.n or 0) >= 2 then
        local lo, hi
        for _, x in ipairs(c.members) do
            local t = tonumber(x.t)
            if t and (not lo or t < lo) then lo = t end
            if t and (not hi or t > hi) then hi = t end
        end
        local src = CauseSource(m)
        -- nobody "casts" melee, and Focus names the attacker: so does this
        local melee = src and (CauseName(m) == "Melee" or CauseName(m) == (NS.MM and NS.MM.MELEE_LABEL))
        local L = { template = "S1", text = string.format("%s killed you %d times before the pull was lost, in %s%s.",
            melee and (src .. " melee hits have") or (CauseName(m) .. " has"), c.n, pulls, all) }
        if melee then src = nil end
        local parts = {}
        if src then parts[#parts + 1] = "Cast by " .. src .. "." end
        if lo and hi then
            parts[#parts + 1] = string.format("Earliest at %s, latest at %s.", Clock(lo), Clock(hi))
        end
        if #parts > 0 then L.sub = table.concat(parts, " ") end
        return L
    end
    local d = tonumber(s.totalDeaths) or 0
    if d > 0 and counted then
        -- no cause killed you twice before the pull was lost
        local text
        if counted == 0 then
            text = string.format("%s in %s%s, all after the pull was lost.", NS.Plural(d, "death"), pulls, all)
        elseif counted == 1 then
            text = string.format("%s in %s%s. 1 came before the pull was lost.", NS.Plural(d, "death"), pulls, all)
        else
            text = string.format("%s in %s%s. %d came before the pull was lost, each to a different cause.",
                NS.Plural(d, "death"), pulls, all, counted)
        end
        return { template = "S2", text = text }
    end
    if d > 0 then
        return { template = "S2", text = string.format(
            -- [B 1.10.4] 14.15 (S2, 12.2d): S1 takes any cause with 2 or
            -- more deaths, so here every cause killed you once; say that.
            "%s in %s%s. No cause has killed you more than once.",
            NS.Plural(d, "death"), pulls, all) }
    end
    return { template = "S3", text = string.format("No deaths in %s%s.", pulls, all) }
end
function NS.SurvivalLead()
    local ok, s, why, rec = pcall(MMSummary)
    if not ok then return nil end
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    return NS.SurvivalLeadOf(s, rec, sel)
end

-- [B 1.10.4] 14.12c: how many causes killed you twice or more. A boss
-- summary counts it before its list is cut to three; a key's summary
-- (s.places) is counted here, by the same n >= 2 test.
local function RecurringCount(s)
    if type(s) ~= "table" then return 0 end
    if s.recurringCauses then return s.recurringCauses end
    local n = 0
    for _, c in ipairs(s.clusters or s.places or {}) do
        if (c.n or c.count or 0) >= 2 then n = n + 1 end
    end
    return n
end

-- WHAT HIT YOU (1.9.1), as a function (the Deep dive cleanup, Dec 26:
-- Stay Alive's Deep dive folds it under section 3; a key's page keeps it).
-- WHAT HIT YOU (1.9.1). The game's damage meter names every ability
-- that hit you once the pull is over - readable where the fight's own
-- events are secret (a live Coiled Altar pull: 16 abilities). Largest
-- first, with the game's own avoidable and deadly labels. A key's
-- meter covers the whole run.
-- `record(title, count, detail, open)`: told about the fold it draws
local function WhatHitYou(y, record)
    local lpH = NS.SelectedPull and NS.SelectedPull()
    local ts = lpH and lpH.dm and lpH.dm.takenSpells
    local rows, total = {}, 0
    for id, v in pairs(type(ts) == "table" and ts or {}) do
        if type(v) == "table" and tonumber(v.amount) and v.amount > 0 then
            local nm = v.name or (NS.SpellName and NS.SpellName(tonumber(id)))
                or ("Spell " .. tostring(id))
            -- the game's meter calls a swing Auto Attack (spell 6603): it is
            -- "Melee" here, as everywhere (owner's Sunday review, item 7)
            local melee = tonumber(id) == MELEE_SPELL
            if melee then nm = tostring((NS.MM and NS.MM.MELEE_LABEL) or "Melee") end
            rows[#rows + 1] = { id = tonumber(id), name = nm, amount = v.amount, melee = melee,
                                avoidable = v.avoidable, deadly = v.deadly }
            total = total + v.amount
        end
    end
    if #rows > 0 then
        table.sort(rows, function(a, b) return a.amount > b.amount end)
        local function short(n)
            if n >= 1e6 then return string.format("%.1fM", n / 1e6) end
            if n >= 1e3 then return string.format("%.0fK", n / 1e3) end
            return tostring(math.floor(n))
        end
        -- A panel with columns, share drawn as a bar - the way YOUR
        -- LAST DEATH draws the hits before a death (1.9.1: bare rows
        -- looked out of place). Red for the game's "deadly", amber for
        -- its "avoidable", neutral otherwise.
        -- Deep dive (record given): a card like the page's others, its top
        -- at y + over, cardGap under the card above (UI.DD.L; owner, Dec
        -- 27 evening)
        local DL = record and UI.DD and UI.DD.L
        if DL then y = y + DL.over else y = y - T.gap end
        -- [B 1.10.3] B7: a T.Fold that names what it holds (the
        -- three largest), folded by default; the table when open.
        local top3 = {}
        for i = 1, math.min(3, #rows) do
            top3[i] = string.format("%s %s", tostring(rows[i].name), short(rows[i].amount))
        end
        local hyTitle = (lpH.kind == "key") and "What hit you most, whole run" or "What hit you most, last pull"
        local hyFold, hyOpen, fh = T.Fold(content, { x = 0, y = y, w = CONTENT_W, key = "surv.hityou",
            title = hyTitle, count = #rows, detail = table.concat(top3, ", "), default = false })
        if record then record(hyTitle, #rows, table.concat(top3, ", "), hyOpen, y) end
        local hyTop = y
        -- Deep dive: the table draws inside the fold's card (owner, Dec 27
        -- evening), under its head; elsewhere in a panel of its own below
        y = y - fh - (hyOpen and (DL and 4 or 16) or 6)
        if hyOpen then
        -- NOTE carries the game's own labels; with none on any row the
        -- column would sit empty, so it appears only when used.
        local anyLabel = false
        for i = 1, #rows do  -- [F2 1.10.3] every row: the fold's count is #rows
            if rows[i].deadly or rows[i].avoidable then anyLabel = true end
        end
        local HY_F = anyLabel and { 0.46, 0.16, 0.22, 0.16 } or { 0.56, 0.18, 0.26 }
        local HY_J = anyLabel and { "LEFT", "CENTER", "CENTER", "CENTER" }
            or { "LEFT", "CENTER", "CENTER" }
        local topHY = y
        local hh; hh, y = TakeRow(y)
        local heads = { T.hex(T.muted, "ABILITY"), T.hex(T.muted, "DAMAGE"),
                        T.hex(T.muted, "SHARE") }
        if anyLabel then heads[4] = T.hex(T.muted, "NOTE") end
        Cells(hh, nil, HY_F, heads, HY_J)
        hh.cells[1]:ClearAllPoints()
        hh.cells[1]:SetPoint("LEFT", hh, "LEFT", 34, 0)
        y = y - 2
        RowDivider(y, nil, 4)
        y = y - 6
        local BARW = 90
        local shareX = math.floor(CONTENT_W * (HY_F[1] + HY_F[2] + HY_F[3] / 2))
        for i = 1, #rows do  -- [F2 1.10.3] every row: the fold's count is #rows
            local h = rows[i]
            local r; r, y = TakeRow(y)
            Stripe(r, i)
            local icon = h.melee and MELEE_ICON or (h.id and h.id > 0 and C_Spell and C_Spell.GetSpellTexture
                and C_Spell.GetSpellTexture(h.id) or nil)
            local accent = h.deadly and T.cost or (h.avoidable and T.text2) or T.text2
            -- The id is set or cleared every draw: pooled rows otherwise
            -- keep the previous use's spellID (EvidenceRow keeps it).
            r.spellID = (h.id and h.id > 0) and h.id or nil
            T.EvidenceRow(r, { icon = icon, accent = accent, title = h.name })
            r:EnableMouse(true)
            local note = (h.deadly and h.avoidable) and T.hex(T.cost, "deadly, avoidable")
                or (h.deadly and T.hex(T.cost, "deadly"))
                or (h.avoidable and T.hex(T.text2, "avoidable")) or ""
            local vals = { T.hex(T.text, h.name), T.hex(T.text, short(h.amount)), "" }
            if anyLabel then vals[4] = note end
            Cells(r, nil, HY_F, vals, HY_J)
            r.cells[1]:ClearAllPoints()
            r.cells[1]:SetPoint("LEFT", r, "LEFT", 34, 0)
            r.cells[1]:SetWidth(math.floor(CONTENT_W * HY_F[1]) - 34)
            if r.tile then
                r.tile:ClearAllPoints()
                r.tile:SetPoint("LEFT", r, "LEFT", 2, 0)
            end
            local b = TakeBar(y + 22, BARW)
            b:ClearAllPoints()
            b:SetPoint("CENTER", r, "LEFT", shareX, 0)
            b:SetPct(h.amount / math.max(1, total), accent)
            b.hindsightHitBar = true
            r.hindsightHit = { name = h.name, amount = h.amount }
            r.__hit = { name = h.name, amount = h.amount, pct = h.amount / math.max(1, total),
                        avoidable = h.avoidable, deadly = h.deadly }
            r.__hit.id = r.spellID
            -- WHAT HIT YOU HOVERS (1.9.1): the damage meter gives every
            -- ability its real spell id, so the game's own spell tooltip
            -- (icon, name, what it does), then the damage and its share.
            -- No id (the demo's invented abilities): the name instead.
            r:SetScript("OnEnter", function(sf)
                if sf.hl then sf.hl:Show() end
                T.TipOwner(sf, "ANCHOR_TOP")
                GameTooltip:ClearLines()
                local ok = sf.__hit.id and GameTooltip.SetSpellByID
                    and pcall(GameTooltip.SetSpellByID, GameTooltip, sf.__hit.id)
                if not ok then GameTooltip:AddLine(sf.__hit.name, 1, 1, 1) end
                GameTooltip:AddLine(string.format("%s  \194\183  %d%% of the damage you took",
                    short(sf.__hit.amount), math.floor(sf.__hit.pct * 100 + 0.5)), 0.7, 0.7, 0.7)
                if sf.__hit.deadly then
                    GameTooltip:AddLine("The game marks this deadly.", 0.85, 0.4, 0.4)
                end
                if sf.__hit.avoidable then
                    GameTooltip:AddLine("The game marks this avoidable.", 0.9, 0.7, 0.3)
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function(sf)
                if sf.hl then sf.hl:Hide() end
                GameTooltip:Hide()
            end)
        end
        CellDividers(topHY, y, nil, HY_F)
        if not DL then SectionPanel(topHY, y, nil) end
        -- [B 1.10.3] fix 5: the labels sentence only when a row has one
        local note; note, y = TakeNote(y - 12, T.hex(T.muted,
            "From the game's damage meter." .. (anyLabel
                and " \"Avoidable\" and \"deadly\" are the game's own labels." or "")))
        local _ = note
        if DL then
            -- the fold's card grows to hold the table and its note
            UI.DD.pending = { fold = hyFold, top = hyTop, rec = {} }
            return UI.DD.Settle(y - T.gap)
        end
        end   -- hyOpen
        y = y - T.gap
    end
    return y
end

local function DrawDeaths(y)
    -- Deaths recorded outside any pull, newest first. Fetched before
    -- the early return below, because that return is exactly the case
    -- they exist to cover.
    local function LooseDeaths()
        local ld = MythicMirrorCharDB and MythicMirrorCharDB.looseDeaths
        if not ld then return nil end
        local zoneNow = (NS.MM and NS.MM.CurrentZone and NS.MM.CurrentZone())
        local list = zoneNow and ld[zoneNow]
        if list and list[1] then return list, zoneNow end
        -- No match for where we are standing: take the most recent from
        -- anywhere rather than showing nothing.
        local best, bestZone
        for zone, l in pairs(ld) do
            if l[1] and (not best or (l[1].at or 0) > (best[1].at or 0)) then
                best, bestZone = l, zone
            end
        end
        if best then return best, bestZone end
        return nil
    end
    -- The zone as it may be SHOWN: CurrentZone records "?" when the
    -- client would not say, which is not a place to print.
    local function ShownZone(z)
        if z and z ~= "" and z ~= "?" then return z end
        return nil
    end

    local s, why, encRec = MMSummary()
    if not s then
        -- NO ENCOUNTER DATA IS NOT THE SAME AS NO DEATHS.
        --
        -- MMSummary returns nil when nothing has been recorded against
        -- the selected encounter, and this returned immediately - so a
        -- player who died six times on trash in a dungeon that is not a
        -- keystone saw "nothing recorded yet" while the addon held
        -- every one of those deaths, cause included.
        local loose, lzone = LooseDeaths()
        if loose and loose[1] then
            lzone = ShownZone(lzone)
            y = TakeHeader("DEATHS OUTSIDE A RECORDED PULL"
                .. (lzone and ("  ·  " .. string.upper(lzone)) or ""), y)
            local intro; intro, y = TakeRow(y)
            intro.left:SetWidth(CONTENT_W - INSET - 20)
            intro.left:SetText(T.hex(T.muted,
                "Trash and open-world deaths are not part of a boss pull or"
                .. " a keystone run, so there is nothing to compare them"
                .. " against - but what killed you is still worth seeing."))
            y = y - 4
            for i = 1, math.min(6, #loose) do
                local d = loose[i]
                local r; r, y = TakeRow(y)
                Stripe(r, i)
                T.EvidenceRow(r, {
                    icon = d.icon
                        or (NS.SpellTexture and NS.SpellTexture(d.causeID))
                        or 134400,
                    accent = T.danger,
                })
                -- d.cause already carries "Spell (Source)" from
                -- CauseLabel; d.spellName is the bare ability. Prefer
                -- the labelled form so a melee death reads "Melee
                -- (Enthralled Shaman)" rather than a bare "Melee" that
                -- names no attacker.
                r.left:SetText(T.hex(T.text,
                    tostring(d.cause or d.spellName or "cause not recorded")))
                local bits = {}
                if d.amount and NS.MM and NS.MM.FormatNum then
                    bits[#bits + 1] = NS.MM.FormatNum(d.amount)
                end
                if d.blizzAvoidable and d.blizzAvoidable > 0 then
                    bits[#bits + 1] = T.hex(T.text2, "the game marks it as telegraphed")
                end
                r.right:SetText(T.hex(T.muted, table.concat(bits, "  ·  ")))
            end
            y = y - 6
            local tail; tail, y = TakeRow(y)
            tail.left:SetWidth(CONTENT_W - INSET - 20)
            tail.left:SetText(T.hex(T.muted,
                "Pull a boss or run a keystone and this tab compares your"
                .. " deaths across pulls instead."))
            return y
        end
        -- [B 1.10.3] B7: S4 leads a boss with no pull
        do
            local sel = NS.SelectedEncounter and NS.SelectedEncounter()
            local L = NS.SurvivalLeadOf(nil, nil, sel)
            if L then
                local _, h = T.LeadCard(content, { x = 0, y = y, w = CONTENT_W,
                    sentence = L.text, area = "SURVIVAL", template = L.template })
                y = y - h - T.gap
            end
        end
        y = TakeHeader("NOTHING RECORDED YET", y)
        for line in tostring(why or "Nothing recorded yet."):gmatch("[^@]+") do
            local r; r, y = TakeRow(y)
            r.left:SetWidth(CONTENT_W - INSET - 20)
            r.left:SetText(T.hex(T.text2, line))
        end
        local r2; r2, y = TakeRow(y)
        r2.left:SetWidth(CONTENT_W - INSET - 20)
        r2.left:SetText(T.hex(T.muted,
            "Deaths record themselves, including what killed you and which"
            .. " defensives were available at the time."))
        y = y - 6
        local r3; r3, y = TakeRow(y)
        r3.left:SetWidth(CONTENT_W - INSET - 20)
        r3.left:SetText(T.hex(T.action, "/hind demo")
            .. T.hex(T.muted, "   shows this tab with a synthetic death."))
        return y
    end

    -- [B 1.10.3] B7: the lead card, above every table
    do
        local sel = NS.SelectedEncounter and NS.SelectedEncounter()
        local L = NS.SurvivalLeadOf(s, encRec, sel)
        if L then
            local _, h = T.LeadCard(content, { x = 0, y = y, w = CONTENT_W,
                sentence = L.text, basis = L.sub, area = "SURVIVAL", template = L.template })
            y = y - h - T.gap
        end
    end
    -- ONE SENTENCE, NOT THREE TILES (owner, Dec 23): "22 deaths in 21
    -- pulls tonight. 6 causes killed you twice or more." The deaths are
    -- counted in the pulls they came from, with the record's scope
    -- (NS.ScopedPulls), and the recurring count is RecurringCount(s): every
    -- cause with 2 or more deaths, before the list's cap of three.
    for _, c in ipairs(content.mmTiles or {}) do c:Hide() end
    y = TakeHeader("THIS ENCOUNTER", y)
    do
        local n = tonumber(s.pulls or s.runs) or 0
        local dN = tonumber(s.totalDeaths) or 0
        local word = (dN == 1) and "death" or "deaths"
        local where
        if s.runs and not s.pulls then
            where = string.format("%d %s", n, n == 1 and "run" or "runs")
        else
            where = NS.ScopedPulls(n, encRec)
        end
        local rN = RecurringCount(s)
        local rec = (rN == 0) and "No cause killed you twice or more."
            or string.format("%d %s killed you twice or more.", rN,
                rN == 1 and "cause" or "causes")
        local rw; rw, y = TakeRow(y)
        rw.left:SetText(T.hex(T.text, string.format("%d %s in %s. %s", dN, word, where, rec)))
        content.mmLine = rw
        -- TOP PLAYERS PRESS A DEFENSIVE YOU DIDN'T (owner, Dec 23): the
        -- same line as Stay Alive's Focus, from NS.CoachDefensiveUses.
        content.mmDefUses = nil
        local okU, du = pcall(NS.CoachDefensiveUses)
        if okU and du and du.line then
            local K = UI.coachKit
            local ru; ru, y = TakeRow(y)
            ru.left:SetText((K and K.Rich) and K.Rich(du.line) or NS.CoachRichText(du.line))
            content.mmDefUses = ru
        end
        y = y - T.margin + 4
    end
    -- [B 1.10.3 fix2] D3: one muted line under THIS ENCOUNTER when other
    -- difficulties hold pulls, word for word.
    -- "Also 15 pulls on Heroic; ..., not counted here." is gone (owner,
    -- Dec 22): the tiles say what they count

    if NS.MM and NS.MM.standaloneDetected then
        local rw; rw, y = TakeRow(y)
        rw.left:SetText(T.hex(T.text2,
            "MythicMirror is also enabled - counts here may be doubled from before."))
        y = y - 2
    end

    -- Without a tracked defensive there is nothing to report about
    -- defensive state; the death itself remains fully visible.
    local cdb = MythicMirrorCharDB or {}
    local nDef = #(cdb.defensives or {}) + #(cdb.defItems or {})
    if nDef == 0 then
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.text2,
            "No defensives tracked - deaths cannot show what you had available."))
        local r2; r2, y = TakeRow(y)
        r2.left:SetText(T.hex(T.action, "Click here, or type /hind def, to set them up."))
        r2:SetScript("OnMouseUp", function()
            if NS.ToggleSettings then NS.ToggleSettings() end
        end)
        y = y - 4
    end

    -- what keeps killing you
    --
    -- topRD is declared out here because the panel is closed after the
    -- if/else, and the else branch draws a row too - the "no repeating
    -- cause yet" case still deserves a panel around it. Declared inside
    -- the `if`, it was a global for the close and nil for that branch.
    local clusters = s.clusters or s.places
    -- The tiles above are their own row of cards; this table started
    -- immediately under them with only a header tick between, so the
    -- two read as one block. Every other section on this tab is
    -- separated by a full margin.
    y = y - T.margin
    local topRD = nil
    local rdTop, RD_F = nil, nil
    if clusters and #clusters > 0 then
        -- The header must not claim recurrence the rows disprove. A
        -- live screenshot showed "0 RECURRING PATTERNS" in the tile
        -- directly above a section headed RECURRING DEATH PATTERNS
        -- listing a single 1x cause. The tile was right; the header
        -- was describing a different question. Same n >= 2 test in
        -- both places, so they cannot disagree again.
        local recurs = false
        for _, c in ipairs(clusters) do
            if (c.n or c.count or 0) >= 2 then recurs = true break end
        end
        -- [B 1.10.3] ruling 009 section 8 row 8: the count is deaths,
        -- not pulls (a pull can hold two), and "keeps killing" claims a
        -- frequency the list does not count.
        -- [B 1.10.3 fix2] D3: the list counts one difficulty; say which
        local Dh = encRec and encRec.difficultyName
        -- a key: "in this dungeon" (owner, after task 10c)
        local isRun = s.runs and not s.pulls
        y = TakeHeader((recurs and (isRun and "WHAT KILLED YOU MOST OFTEN IN THIS DUNGEON" or "WHAT KILLED YOU MOST OFTEN ON THIS BOSS")
            or "DEATHS BY CAUSE") .. (Dh and ("  \194\183  " .. Dh:upper()) or ""), y)
        -- The panel starts BELOW the header. A section title inside its
        -- own tile reads as a row of the table; outside it, it labels
        -- the tile - which is what "YOUR LAST DEATH" was already doing
        -- and why that one looked right and these did not.
        topRD = y
        -- Column headings are drawn AFTER the caption below, not here.
        -- Placed at the top they sat above a sentence and then a rule,
        -- so the rule separated the caption from the rows rather than
        -- the headings from the rows - and the headings ended up
        -- labelling a paragraph.
        local rdHeadings = true
        -- The summary keeps only the strongest three causes, so on a
        -- rough night the counts above do not add up to the list below.
        -- Say so rather than leaving the reader to notice it themselves
        -- and conclude one of the two numbers is wrong.
        -- Counted over `clusters` - the list the loop below draws. It
        -- counted s.clusters, which is nil for a RUN summary (those use
        -- s.places), so a key rendered "Showing the 0 strongest causes,
        -- covering 0 of your 2 deaths" directly above a listed cause -
        -- both numbers wrong, above a list disproving them.
        do
            local shown = math.min(6, #clusters)
            local listed = 0
            -- `c.n or c.count` - the same fallback the row loop uses.
            -- Reading only .n was right for boss clusters and silently
            -- zero for run clusters, which name the field `count`, so a
            -- key read "covering 0 of your 2 deaths" directly above a
            -- listed cause. Two wrong numbers over a list disproving them.
            for i = 1, shown do
                local c = clusters[i]
                listed = listed + (c.n or c.count or 0)
            end
            -- The "Showing the N strongest causes" note is gone: the
            -- header says RECURRING DEATH PATTERNS, which already tells
            -- the reader this is a selection rather than every death,
            -- and the tile above gives the total. Three statements of
            -- one fact, and the only one with a sentence in it was the
            -- one nobody needed.
        end
        -- CAUSE | KIND | DEFENSIVE | TIMES | WHEN. The verdict chips
        -- used to trail the cause name inline, so a row with two chips
        -- pushed its own timings off the right edge and no two rows
        -- lined up.
        --
        -- The second column was headed FROM, which promises a source -
        -- the mob, the phase, somewhere to look. What it actually holds
        -- is the verdict word: avoidable, telegraphed, unavoidable. A
        -- heading that names something the column does not contain
        -- costs the reader a second on every row.
        -- THREE COLUMNS, NOT FIVE.
        --
        -- KIND and DEFENSIVE were their own columns and were empty on
        -- every screenshot this addon has ever produced - a verdict
        -- needs the death to be user-marked, on the curated avoidable
        -- list, or telegraphed AND fatal twice AND with tools up half
        -- the time, so most real causes have none. That left 34% of the
        -- widest table on the tab holding two dots per row.
        --
        -- The verdict is not dropped: it becomes a chip after the cause
        -- name, present only when there is one. A column reserves space
        -- for the best case on every row; a chip costs nothing on the
        -- rows that have nothing to say, which is most of them.
        RD_F = { 0.52, 0.10, 0.38 }
        -- Everything but the name column is centred. Right-aligned
        -- values sat hard against the next rule while their headings
        -- did the same, so a column read as two edges with a gap in
        -- the middle rather than as a column.
        local RD_J = { "LEFT", "CENTER", "RIGHT" }
        if rdHeadings then
            HeaderStripe(y, nil)
            local ch; ch, y = TakeRow(y)
            Cells(ch, nil, RD_F,
                { T.hex(T.muted, "CAUSE"), T.hex(T.muted, "TIMES"),
                  T.hex(T.muted, "WHEN") }, RD_J)
            y = y - 2
            RowDivider(y, nil, 4)
            y = y - 6
        end
        rdTop = y
        for i = 1, math.min(6, #clusters) do
            local c = clusters[i]
            local r; r, y = TakeRow(y)
            Stripe(r, i)
            -- Unconditional now. This used to skip the whole block when
            -- a cause had no icon, which left those rows starting at
            -- x=0 while every other row in the same list started at 28 -
            -- so a list mixing them came out ragged. EvidenceRow draws a
            -- dot in the icon's place and keeps the text origin, which
            -- is the raggedness the component exists to remove.
            T.EvidenceRow(r, {
                icon = c.icon
                    or (c.causeID and NS.SpellTexture
                        and NS.SpellTexture(c.causeID))
                    or (c.causeID and 134400) or HitIcon(nil, c.cause),
                accent = (c.verdict == "AVOIDABLE" and T.danger)
                    or (c.verdict == "TELEGRAPHED - TOOLS READY" and T.text2)
                    or T.border,
            })
            local n = c.n or c.count or 0
            local function clock(t)
                -- NS.MM: FormatTime is defined in MM_Core, on the
                -- MythicMirror namespace; on this one it was nil and
                -- only the fallback below ever ran.
                local fmt = NS.MM and NS.MM.FormatTime
                return fmt and fmt(t)
                    or string.format("%d:%02d", (t or 0) / 60, (t or 0) % 60)
            end
            -- The two verdict chips become their own column each: what
            -- the fight did (telegraphed or not) and what you had
            -- (a defensive up). Bundled inline they read as the single
            -- conclusion "you should have pressed something", which
            -- neither fact establishes on its own.
            local fromTxt, defTxt = "", ""
            if c.verdict == "AVOIDABLE" then
                fromTxt = T.hex(T.danger, "avoidable")
            elseif c.verdict == "TELEGRAPHED - TOOLS READY" then
                -- [B 1.10.3] row 7: whose warning, and how often
                fromTxt = T.hex(T.text2, "The game marks it as telegraphed")
                -- "one was ready" left the reader asking: one what? At
                -- least one personal defensive was off cooldown; the count
                -- is not known on this line, so it is not claimed.
                -- Neutral, not reference blue: blue is top players'
                -- numbers, and on this fact it read as their verdict.
                -- [B 1.10.4] 14.8: "11 of 11 of those deaths" read as a
                -- stammer. Three forms, by count.
                local a, cN = c.availN or 0, c.checkedN or 0
                local ready
                if cN <= 0 then
                    ready = nil
                elseif a < cN then
                    ready = string.format("a defensive was ready at %d of these %d deaths", a, cN)
                elseif cN == 2 then
                    -- screenshot fix 5 (Dec 26): "at all 2 of these" read oddly
                    ready = "a defensive was ready at both of these deaths"
                elseif cN >= 2 then
                    ready = string.format("a defensive was ready at all %d of these deaths", cN)
                else
                    ready = "a defensive was ready at this death"
                end
                if ready then defTxt = T.hex(T.text2, ready) end
            elseif c.verdict == "UNAVOIDABLE" then
                fromTxt = T.hex(T.muted, "unavoidable")
            end
            local when = ""
            -- [B 1.10.3] row 4: the first three of a sorted list are the
            -- earliest by construction; say the two ends instead.
            local lo, hi = CauseTimes(c, encRec)
            -- screenshot fix 5 (Dec 26): "earliest 2:17, latest 2:17" when
            -- the two ends read the same clock: say it once.
            if lo and hi and n > 1 and clock(lo) == clock(hi) then
                when = (n == 2) and ("both at " .. clock(lo))
                    or string.format("all %d at %s", n, clock(lo))
            elseif lo and hi and n > 1 and hi > lo then
                when = string.format("earliest %s, latest %s", clock(lo), clock(hi))
            elseif lo and n == 1 then
                when = "at " .. clock(lo)
            elseif c.mean then
                when = "around " .. clock(c.mean)
            end
            -- The chips ride with the name. Still two separate facts -
            -- what the fight did, and what you had - kept apart so they
            -- do not merge into the single conclusion "you should have
            -- pressed something", which neither establishes alone.
            -- [B 1.10.3 fix2] F7 (76607fd4): the notes ran past the name
            -- into the next row. They now take their own line under the
            -- name, and the row grows to hold what it draws (below).
            -- [B 1.10.4] 14.8: the notes it has, joined with " · ", one
            -- space each side; never a run of spaces with no separator.
            local notes = {}
            if fromTxt ~= "" then notes[#notes + 1] = fromTxt end
            if defTxt ~= "" then notes[#notes + 1] = defTxt end
            local chips = ""
            if #notes > 0 then chips = "\n" .. table.concat(notes, " \194\183 ") end
            Cells(r, nil, RD_F, {
                T.hex(T.text, tostring(c.cause or "cause not recorded"))
                    .. chips,
                T.hex(T.text2, NS.Plural(n, "time")),
                T.hex(T.muted, when),
            }, RD_J)
            -- The icon sits in the first cell's gutter, so the cause
            -- column reads icon-then-name like every other table here.
            r.cells[1]:ClearAllPoints()
            r.cells[1]:SetPoint("LEFT", r, "LEFT", 32, 0)
            r.cells[1]:SetWidth(math.floor(ColW(nil) * RD_F[1]) - 32)
            -- [B 1.10.3 fix2] F7: grow the row to its wrapped cause cell
            do
                local h1 = math.ceil(r.cells[1]:GetStringHeight() or 0) + 8
                if h1 > 20 then
                    r:SetHeight(h1)
                    y = y - (h1 - 20)
                end
            end

            -- The tool has to be able to hear "no it isn't". Shift-click
            -- says avoidable, ctrl-click says unavoidable - and the
            -- player's ruling outranks Blizzard's telegraph flag and our
            -- shipped data both.
            r.__cid, r.__cname = c.causeID, c.spellName or c.cause
            r:SetScript("OnMouseUp", function(sb)
                local MM = NS.MM
                if not MM then return end
                if IsControlKeyDown and IsControlKeyDown() then
                    if MM.MarkUnavoidable then
                        MM.MarkUnavoidable(sb.__cid, sb.__cname)
                        NS.Refresh()
                    end
                elseif IsShiftKeyDown and IsShiftKeyDown() then
                    if MM.FlagSpell then
                        MM.FlagSpell(sb.__cid, sb.__cname)
                        NS.Refresh()
                    end
                end
            end)
            r:SetScript("OnEnter", function(sb)
                sb.hl:Show()
                T.TipOwner(sb, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine(tostring(sb.__cname or "?"), 1, 0.82, 0)
                -- "TREAT AS", not "mark". The addon does not know
                -- whether a death was avoidable - that is a judgement
                -- about a fight it cannot see, and MM_Verdicts is
                -- careful never to claim it. "Mark avoidable" reads
                -- like filing a fact; "treat as" reads like telling
                -- the addon how to handle it, which is what it is.
                GameTooltip:AddLine("Shift-click: treat as avoidable",
                    0.7, 0.7, 0.7)
                GameTooltip:AddLine("Ctrl-click: treat as unavoidable",
                    0.7, 0.7, 0.7)
                GameTooltip:Show()
            end)
        end
        -- One framing line, only when it applies: repeated deaths at
        -- one clock time are the fight doing the same thing to you at
        -- the same moment. That is the reading this section exists to
        -- produce, so say it once - under the list, not per row.
        do
            local anyTight = false
            for i = 1, math.min(6, #clusters) do
                local c = clusters[i]
                if (c.n or 0) >= 2 and c.mean ~= nil
                    and not (c.times and #c.times > 1) then
                    anyTight = true
                    break
                end
            end
            if anyTight then
                local tn
                tn, y = TakeNote(y,
                    "Deaths that repeat at one clock time point to a"
                    .. " phase: look at what the fight does there, not"
                    .. " only at the ability that landed.")
            end
        end
        -- [B 1.10.4] 14.12c: the tile counts every cause that killed you
        -- twice or more; the list keeps three. Say how many it leaves out.
        do
            local listedRec = 0
            for i = 1, math.min(6, #clusters) do
                if ((clusters[i].n or clusters[i].count or 0)) >= 2 then listedRec = listedRec + 1 end
            end
            local m = RecurringCount(s) - listedRec
            if m > 0 then
                local tn
                tn, y = TakeNote(y, string.format("%d more %s killed you twice or more %s.",
                    m, m == 1 and "cause has" or "causes have",
                    Dh and ("on " .. Dh) or (isRun and "in this dungeon" or "on this boss")))
            end
        end
    else
        y = TakeHeader("DEATHS BY CAUSE", y)
        topRD = y
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.text, "No repeating death cause yet."))
    end
    -- One rule, left of the count column, matching the two tables
    -- below it. Only when rows were drawn: rdTop is nil on the "no
    -- repeating cause yet" branch, and a rule with nothing beside it
    -- is a line down an empty panel.
    if rdTop and y < rdTop and RD_F then
        CellDividers(rdTop, y, nil, RD_F)
    end
    if topRD then SectionPanel(topRD, y, nil) end
    y = y - T.margin

    -- The two things the standalone card led with: what killed you, and
    -- what you had available when it did. Without these the tab is just a
    -- tally.
    local deaths = s.lastPullDeaths or s.lastRunDeaths
    local newest = deaths and deaths[#deaths]
    -- A death outside a pull still belongs on this tab.
    --
    -- Trash in a dungeon that is not a keystone produces neither an
    -- encounter nor a run, so the death attaches to nothing and the tab
    -- showed nothing at all for a death that plainly happened. The
    -- cause, the damage into it and the defensives that were up are
    -- local facts needing no reference, so they are shown - labelled
    -- as outside a recorded pull, because that is true and the reader
    -- should not think it belongs to the selected encounter.
    --
    -- ONLY when this encounter has no recorded pulls. It also ran when
    -- the encounter HAD pulls and the latest was simply clean, so a
    -- tile reading "11 DEATHS IN PULLS" sat above a death that was not
    -- one of the eleven - taken, when no zone matched, from anywhere.
    -- A clean last pull is news in its own right and is said so.
    local looseUsed, looseZone = false, nil
    local hasPulls = ((tonumber(s.pulls) or tonumber(s.runs) or 0) > 0)
    local lastPullClean = hasPulls and not newest
    -- LooseDeaths, not a second copy of it: this block re-implemented
    -- the same search inline, and the copies had already drifted.
    if not newest and not hasPulls then
        local list, z = LooseDeaths()
        if list and list[1] then
            newest = list[1]
            looseUsed, looseZone = true, ShownZone(z)
        end
    end
    if lastPullClean then
        y = y - T.gap
        local _
        _, y = TakeNote(y, "Your last pull here had no deaths.", T.text2)
    end
    if newest then
        y = y - T.gap

        -- The one-line summary that used to sit here - icon, ability,
        -- damage, timestamp - is gone. The table below opens with that
        -- exact event on its "death" row, with the same number, and the
        -- header already says YOUR LAST DEATH. It was a caption for a
        -- table that captions itself.

        local events = {}
        for _, e in ipairs(newest.recap or {}) do
            if not e.mine and (tonumber(e.amt) or 0) > 0 then
                events[#events + 1] = e
            end
        end
        -- The recap arrives most-recent-first, which put the killing blow
        -- at the left of a chart whose whole point is that time runs
        -- rightwards. Sort by timestamp where we have one, else reverse.
        local haveTs = true
        for _, e in ipairs(events) do
            if tonumber(e.ts) == nil then haveTs = false break end
        end
        if haveTs then
            table.sort(events, function(a, b) return tonumber(a.ts) < tonumber(b.ts) end)
        else
            local rev = {}
            for i = #events, 1, -1 do rev[#rev + 1] = events[i] end
            events = rev
        end
        -- SIDE BY SIDE. The two panels answer one question together -
        -- what hit you, and what you had available while it did - and
        -- stacking them put a scroll between the question and half its
        -- answer.
        --
        -- Declared HERE, outside the events block, because the
        -- defensives panel is drawn outside it too: a character can have
        -- defensives recorded and no damage events. Declared inside,
        -- every one of these became a global the moment the second
        -- panel read it - which the global check caught, doing exactly
        -- the job it exists for.
        -- Equal halves. 56/44 gave the left table more room than it
        -- needed and left the right one clipping its own status column;
        -- two tables that sit beside each other should be the same
        -- object twice, not a big one and a small one.
        local dcolL = { x = 0, w = math.floor((CONTENT_W - T.gap * 6) * 0.5) }
        local dcolR = { x = dcolL.w + T.gap * 6,
                        w = CONTENT_W - dcolL.w - T.gap * 6 }
        local yL, yR = y, y
        -- BOTH TITLES ON ONE LINE. "YOUR LAST DEATH" was a full-width
        -- header above the split, so the right column's title landed a
        -- row lower and the two tables started at different heights -
        -- which reads as the right one being a sub-section of the left.
        -- They are peers, so they get their headers at the same y, one
        -- per column.
        -- A death from another zone names it: without the place, a
        -- death outside any pull still read as this encounter's.
        yL = TakeHeader(looseUsed
            and (looseZone
                and ("YOUR LAST DEATH  ·  " .. tostring(looseZone):upper()
                    .. ", OUTSIDE A PULL")
                or "YOUR LAST DEATH  ·  OUTSIDE A RECORDED PULL")
            or (function()
                -- When, and out of how long a pull (PX14): "7:41 into a
                -- 7:43 wipe" and "0:40 into a 7:43 wipe" are different
                -- deaths.
                local t, dur = tonumber(newest.t), tonumber(s.lastDur)
                if not (s.lastPullDeaths and t and dur and dur > 0) then
                    return "YOUR LAST DEATH"
                end
                local function mm(v)
                    v = math.floor(v)
                    return string.format("%d:%02d", math.floor(v / 60), v % 60)
                end
                local word = (s.lastSuccess == true) and "KILL"
                    or (s.lastSuccess == false) and "WIPE" or "PULL"
                return string.format("YOUR LAST DEATH  \194\183  %s INTO A %s %s",
                    mm(t), mm(dur), word)
            end)(), yL, dcolL)
        -- a death after the pull was lost, as Focus counts it
        -- (NS.MM.DeathCounted, screenshot fix 4): said in grey under the
        -- title
        content.lastDeathLost = nil
        if not looseUsed and NS.MM and NS.MM.DeathCounted and NS.MM.DeathCounted(s, newest) == false then
            local rl; rl, yL = TakeRow(yL, dcolL)
            rl.left:SetText(T.hex(T.muted, "After the pull was lost"))
            content.lastDeathLost = rl
        end
        local topDL = yL
        local DT_F, dtBottom = nil, nil
        if #events > 0 then
            -- 150, down from 210. The strip needs room for an axis, a
            -- row of icons and their numbers - not for a plot area that
            -- was mostly empty above the tallest bar.
            -- CH/BASE/ICON/LEFT were the chart's plot geometry and the
            -- chart is gone. Nothing measures itself against a fixed
            -- height any more - the table is as tall as its rows.
            local shown = math.min(14, #events)
            local first = #events - shown + 1
            local maxAmt, totalDmg = 1, 0
            for i = first, #events do
                local a = tonumber(events[i].amt) or 0
                maxAmt = math.max(maxAmt, a)
                totalDmg = totalDmg + a
            end
            totalDmg = math.max(1, totalDmg)
            -- (the running-total line is gone: testers read it as noise;
            -- the caption already states the window total, and the space
            -- now belongs to defensive coverage)

            -- SIDE BY SIDE. The two panels answer one question
            -- together - what hit you, and what you had available while
            -- it did - and stacking them put a scroll between the
            -- question and half its answer.
            -- ---- the last seconds, as rows -------------------------
            --
            -- Third attempt at this panel, and the first two are the
            -- argument for this one. It was a column chart with a
            -- square-root height axis; then a hand-positioned icon
            -- strip on a linear time axis. Both were bespoke absolute
            -- layout, both needed pixel offsets nobody could verify
            -- without a screenshot, and both came out crowded.
            --
            -- The rows in this addon are already good: they align, they
            -- stripe, they take an icon, they wrap, and every other
            -- table on this screen uses them. So the last nine seconds
            -- are a table - time, ability, damage, and a bar showing
            -- each hit's share of the total.
            --
            -- What is lost: the visual sense of clustering, which the
            -- time column now states in numbers instead. What is
            -- gained: it is legible, it cannot overlap, and the killing
            -- blow is one glance away rather than one decode away.
            local lastTs = tonumber(events[#events].ts) or 0
            local selfHit = false
            -- WHAT WAS AVAILABLE, ON THE ROW THAT KILLED YOU.
            --
            -- The damage window and the defensive states were two
            -- tables side by side with a sentence underneath asking the
            -- reader to cross-reference them. "661K Calcified Corpse"
            -- on the left and "Dispersion READY unused" on the right is
            -- the single most coachable fact this addon produces, and
            -- it was split across six inches of screen.
            --
            -- Named on the death row itself, personal tools only. Group
            -- cooldowns answering "what could I have pressed for
            -- MYSELF" first is how "you died with Barrier up" reads as
            -- a personal miss - the same reason the list below sorts
            -- them second.
            --
            -- NOT a band across the timeline. The window is under three
            -- seconds and cooldowns are minutes; `remain` is a snapshot
            -- at the moment of death, so there is no extent to draw.
            -- This states a fact at an instant, which is what the data
            -- is.
            -- The readyNames list that used to be built here is gone
            -- with its only consumer. It walked `newest.tools` filtering
            -- out group cooldowns, which is the same walk and the same
            -- filter the defensives panel does for itself a few hundred
            -- lines down - so this was a second implementation of one
            -- question, kept alive only to feed a cell it overflowed.
            -- Leaving it populated but unread would be worse than
            -- either: the next reader has no way to tell dead code from
            -- code whose consumer they have not found yet.

            DT_F = { 0.16, 0.44, 0.18, 0.22 }
            local DT_J = { "CENTER", "LEFT", "CENTER", "CENTER" }
            local hdr; hdr, yL = TakeRow(yL, dcolL)
            Cells(hdr, dcolL, DT_F,
                { T.hex(T.muted, "WHEN"), T.hex(T.muted, "WHAT HIT YOU"),
                  T.hex(T.muted, "DAMAGE"), T.hex(T.muted, "SHARE") }, CENTRED)
            yL = yL - 2
            RowDivider(yL, dcolL, 4)
            yL = yL - 6

            -- Narrower column, narrower bar. 130 was sized for a
            -- full-width row and would have eaten the damage column.
            local BARW = 70
            for i = #events, first, -1 do
                local e = events[i]
                local isKill = (i == #events)
                local amt = tonumber(e.amt) or 0
                local r; r, yL = TakeRow(yL, dcolL)
                Stripe(r, #events - i + 1)
                T.EvidenceRow(r, {
                    icon = HitIcon(e.icon, e.name),
                    accent = isKill and T.danger
                        or (e.mine and T.text2) or T.border,   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
                    title = tostring(e.name or "?"),
                })
                -- Time first, because "how long before I died" is the
                -- question this panel exists to answer, and it is the
                -- column a reader scans down.
                local dt = lastTs - (tonumber(e.ts) or 0)
                Cells(r, dcolL, DT_F, {
                    T.hex(isKill and T.danger or T.text2,
                        isKill and "last hit" or string.format("-%.1fs", dt)),
                    T.hex(isKill and T.text or T.text2,
                        tostring(e.name or "?"))
                        -- NO READY-DEFENSIVE TEXT IN THIS CELL AT ALL.
                        --
                        -- The cell is given an explicit width of about
                        -- 205px and the row is 20px tall, and row height
                        -- and the y-advance are one number here - so a
                        -- row cannot grow to fit its text and the text
                        -- has to fit the row. Appending the list put
                        -- roughly 460px in it and it wrapped to three
                        -- lines, the second and third drawn over the
                        -- rows beneath: a live screenshot showed
                        -- "3 were ready: Fade, Desperate Prayer,
                        -- Healthstone" printed across the two Splinters
                        -- hits below the killing blow.
                        --
                        -- Shortening it to a bare count was not enough.
                        -- With one defensive the line reads
                        -- "Ruinous Collapse   Fade was ready" - forty
                        -- characters, still two lines, still 8px into
                        -- the next row. The geometry check caught that
                        -- attempt, which is the point of having one.
                        --
                        -- So it goes. Nothing is lost: YOUR DEFENSIVES
                        -- AT DEATH sits immediately to the right at the
                        -- same height and already carries all of it -
                        -- a row per defensive with a READY badge, a
                        -- used/unused column, and a summary line
                        -- counting them split by kind. This cell was
                        -- the third copy and the only one that did not
                        -- fit its container.
                        ,
                    T.hex(isKill and T.danger or T.text,
                        (NS.MM and NS.MM.FormatNum and NS.MM.FormatNum(amt))
                            or tostring(amt)),
                    "",
                }, DT_J)
                -- The icon belongs to the "what hit you" cell, so that
                -- cell starts after it rather than under it.
                local nameX = math.floor(dcolL.w * DT_F[1])
                r.cells[2]:ClearAllPoints()
                r.cells[2]:SetPoint("LEFT", r, "LEFT", nameX + 30, 0)
                r.cells[2]:SetWidth(math.floor(dcolL.w * DT_F[2]) - 30)
                if r.tile then
                    r.tile:ClearAllPoints()
                    r.tile:SetPoint("LEFT", r, "LEFT", nameX, 0)
                end
                if e.mine and not isKill then selfHit = true end

                -- A share bar, because "367K" means nothing until you
                -- know it was most of what killed you. Linear, and of
                -- the window total rather than of the largest hit, so
                -- the bars add up to the whole.
                local b; b = TakeBar(yL + 22, BARW)
                b:ClearAllPoints()
                b:SetPoint("RIGHT", r, "RIGHT", -4, 0)
                b:SetPct(amt / math.max(1, totalDmg),
                    isKill and T.danger or (e.mine and T.text2) or T.muted)
                r.__tipEvent = e
                r:SetScript("OnEnter", function(sf)
                    sf.hl:Show()
                    T.TipOwner(sf, "ANCHOR_TOP")
                    GameTooltip:AddLine(tostring(sf.__tipEvent.name or "?"))
                    if sf.__tipEvent.src then
                        GameTooltip:AddLine("Source: "
                            .. tostring(sf.__tipEvent.src), 0.7, 0.7, 0.7)
                    end
                    GameTooltip:AddLine(string.format("%.0f%% of the damage"
                        .. " in this window",
                        (tonumber(sf.__tipEvent.amt) or 0) / totalDmg * 100),
                        0.7, 0.7, 0.7)
                    GameTooltip:Show()
                end)
                r:SetScript("OnLeave", function(sf)
                    sf.hl:Hide()
                    GameTooltip:Hide()
                end)
            end
            -- Where the DATA ends. The rules are drawn later, once both
            -- panels are sized, and drawing them to the panel bottom ran
            -- them through "bar = share of the damage" and the total -
            -- a column rule through a sentence, which is exactly the
            -- kind of thing a table is supposed to stop.
            dtBottom = yL
            yL = yL - 6

            -- Defensive coverage, stated rather than shaded. The bands
            -- were the one thing the chart did well; as a sentence they
            -- survive the chart's removal.
            local fromTs = tonumber(events[first].ts)
            local mits = (NS.MitigationIn and fromTs and lastTs)
                and NS.MitigationIn(fromTs - 1, lastTs + 1) or {}
            local mitCount = #mits
            local cap; cap, yL = TakeRow(yL, dcolL)
            if mitCount > 0 then
                local names = {}
                for i, m in ipairs(mits) do
                    if i > 3 then break end
                    names[#names + 1] = m.name
                end
                local rm; rm, yL = TakeRow(yL, dcolL)
                rm.left:SetText(T.hex(T.text,
                    "Mitigation active: " .. table.concat(names, ", ")))
            end
            -- "Damage before you died" dropped: it names the chart,
            -- and the chart already sits under a header that says YOUR
            -- LAST DEATH with the killing blow and its time on the row
            -- above. A legend should decode marks, not caption the
            -- picture - so it starts at the first mark.
            -- Only name marks that are actually on this chart. Most
            -- deaths involve nothing self-inflicted, and a legend entry
            -- for a colour that never appears sends the reader hunting
            -- for an amber bar that is not there.
            -- The legend is nearly empty now, which is the point: a
            -- table needs no key. "green strip" went with the strips,
            -- and "height is scaled" went with the heights.
            local legend = T.hex(T.muted,
                "last hit = the last hit before you died  \194\183  bar = share of the damage in this window")
            if selfHit then
                legend = legend .. "  ·  " .. T.hex(T.text2,
                    "amber = self-inflicted")
            end
            cap.left:SetWidth(CONTENT_W - INSET - 10)
            cap.left:SetText(legend)
            local rt; rt, yL = TakeRow(yL, dcolL)
            rt.left:SetText(T.hex(T.muted, string.format(
                "%s taken across %.1f seconds.",
                (NS.MM and NS.MM.FormatNum and NS.MM.FormatNum(totalDmg))
                    or tostring(math.floor(totalDmg)),
                math.max(0, (tonumber(events[#events].ts) or 0)
                    - (tonumber(events[first].ts) or 0)))))
        end

        -- YOUR LAST 10 S (1.10.0, ruling 003). What you cast before the
        -- death, on the recorder's own clock, from the same pull. Boss
        -- pulls only. A fact, never a cause: nothing here says what the
        -- casts should have been. (The "During:" line that would have
        -- named the boss ability was measured and withdrawn: 0 of 30
        -- deaths matched, see DECISIONS.md 003.)
        if not looseUsed and s.lastPullDeaths and s.lastPullDeaths[1] then
            local sel10 = NS.SelectedEncounter and NS.SelectedEncounter()
            local pull10 = sel10 and NS.PullFor and NS.PullFor(sel10.id)
            if not (pull10 and pull10.kind == "key") then
                local r10 = NS.LastSeconds and NS.LastSeconds(pull10, newest, s.lastPullTs)
                local row; row, yL = TakeRow(yL, dcolL)
                row.left:SetWidth(dcolL.w - 20)
                if r10 then
                    row.left:SetText(T.hex(T.text2, NS.LastSecondsText(r10)))
                    -- [B 1.10.4] 14.12a: the row grows to its wrapped lines
                    yL = FitRow(row, yL, 0)
                    if r10.hidden > 0 then
                        local hr; hr, yL = TakeRow(yL, dcolL)
                        hr.left:SetWidth(dcolL.w - 20)
                        hr.left:SetText(T.hex(T.muted, string.format(
                            "The game hid %d %s in these 10 seconds.", r10.hidden,
                            r10.hidden == 1 and "cast" or "casts")))
                    end
                else
                    row.left:SetText(T.hex(T.muted,
                        "I don't know what you cast before this death."))
                end
            end
        end

        -- what you had off cooldown at that moment
        --
        -- Column offsets live out here with the cursor they belong to:
        -- the rules are drawn after the table, outside the branch that
        -- fills it, so anything declared inside would be nil there.
        local topDR = nil
        local dTopR, DF_F, dfBottom = nil, nil, nil
        if newest.tools and #newest.tools > 0 then
            -- Drawn here rather than above the branch, and still level
            -- with the left title: yR has not moved yet, so this header
            -- lands at the same y as the other one. A character with no
            -- tracked defensives gets no title and no empty panel.
            yR = TakeHeader("YOUR DEFENSIVES AT DEATH", yR, dcolR)
            topDR = yR
            -- One set of offsets for the labels AND the rules, so a
            -- column line can never end up somewhere its heading is not.
            dTopR = yR
            -- [B 1.10.3 fix2] F7 (390b95ae): DETAIL was 0.24 and "1:39 left
            -- · raid cooldown" wrapped over the next row; the spell column
            -- had room to give.
            DF_F = { 0.38, 0.21, 0.41 }
            local dh; dh, yR = TakeRow(yR, dcolR)
            Cells(dh, dcolR, DF_F,
                { T.hex(T.muted, "SPELL"), T.hex(T.muted, "AT DEATH"),
                  T.hex(T.muted, "DETAIL") }, CENTRED)
            yR = yR - 2
            RowDivider(yR, dcolR, 4)
            yR = yR - 6
            -- Personal tools first, group tools after: the question this
            -- list answers is "what could I have pressed for MYSELF",
            -- and group cooldowns answering it first is how "you died
            -- with Barrier up" reads as a personal miss. Resolved at
            -- draw time from the spell id, not the stored flag, so
            -- records written before the flag existed sort correctly.
            -- Sorted copy - never reorder saved data in a render pass.
            local ordered = {}
            -- decided from the pull's own casts where the game didn't
            -- say (owner, Dec 23), as Stay Alive in Focus does
            local resolved = NS.CoachResolveTools and NS.CoachResolveTools(newest) or newest.tools
            for _, t in ipairs(resolved) do ordered[#ordered + 1] = t end
            -- NS.MM, not NS: both lookups are defined in MM_Core, on the
            -- MythicMirror namespace. Called on this one they were nil,
            -- the guards were always false, and an older record without
            -- `external` could never count as a group defensive.
            local MM = NS.MM or {}
            local function isGrp(t)
                if t.external ~= nil then return t.external and true or false end
                if t.sid and MM.IsExternalDefensive
                    and MM.IsExternalDefensive(t.sid) then return true end
                -- records from older versions may lack the id entirely
                return (MM.IsExternalDefensiveByName
                    and MM.IsExternalDefensiveByName(t.name)) and true or false
            end
            -- [B 1.10.4] 14.10: a group tool's kind, "raid" or "ally".
            -- A tool flagged as group with no known kind stays "raid",
            -- as every group tool read before.
            local function grpKind(t)
                if not isGrp(t) then return nil end
                return (t.sid and MM.ExternalKind and MM.ExternalKind(t.sid))
                    or (MM.ExternalKindByName and MM.ExternalKindByName(t.name))
                    or "raid"
            end
            do  -- stable partition: personal keep order, then group keep order
                local personal, grp = {}, {}
                for _, t in ipairs(ordered) do
                    if isGrp(t) then grp[#grp + 1] = t
                    else personal[#personal + 1] = t end
                end
                ordered = personal
                for _, t in ipairs(grp) do ordered[#ordered + 1] = t end
            end
            -- a row that says "can't tell" says nothing (owner, Dec 22):
            -- left out; when every row would, one line says so
            do
                local known = {}
                for _, t in ipairs(ordered) do if not t.unknown then known[#known + 1] = t end end
                if #ordered > 0 and #known == 0 then
                    local rw; rw, yR = TakeRow(yR, dcolR)
                    rw.left:SetWidth(CONTENT_W - INSET - 20)
                    rw.left:SetText(T.hex(T.muted, "Hindsight couldn't read your defensives for this death."))
                end
                ordered = known
            end
            for i, t in ipairs(ordered) do
                if i > 6 then break end                local rt; rt, yR = TakeRow(yR, dcolR)
                Stripe(rt, i)
                -- Resolve the icon at draw time if the record predates
                -- icon capture (or came from demo): a question mark next
                -- to "Unending Resolve" is a rendering failure the reader
                -- has to interpret.
                local ticon = t.icon
                if not ticon or ticon == 134400 then
                    if t.sid and NS.SpellTexture then
                        ticon = NS.SpellTexture(t.sid)
                    elseif t.iid and C_Item and C_Item.GetItemIconByID then
                        ticon = Call(C_Item.GetItemIconByID, t.iid)
                    end
                end
                -- Arrangement happens below, once the state colour is
                -- known. Only the resolved texture is carried down.
                -- These rows never had a tooltip, with real data either.
                -- "Unending Resolve was ready" is much more useful when
                -- you can check what it actually does without leaving.
                rt.__sid, rt.__iid = t.sid, t.iid
                rt.__prov = (t.fromCasts and "Ready: not pressed in the pull or the 40 s before it")
                    or (t.derived and "State read from your cast history")
                    or (t.fromAura and "State read from an aura")
                    or "State read from the cooldown API"
                rt:SetScript("OnEnter", function(sb)
                    sb.hl:Show()
                    if not (sb.__sid or sb.__iid) then return end
                    T.TipOwner(sb, "ANCHOR_RIGHT")
                    local ok
                    if sb.__sid then
                        ok = pcall(GameTooltip.SetSpellByID, GameTooltip, sb.__sid)
                    else
                        ok = pcall(GameTooltip.SetItemByID, GameTooltip, sb.__iid)
                    end
                    -- Where the state came from, now that the column
                    -- does not carry it. Auditable on demand rather
                    -- than restated on every row.
                    if ok and sb.__prov then
                        GameTooltip:AddLine(" ")
                        GameTooltip:AddLine(sb.__prov, 0.6, 0.62, 0.68)
                    end
                    if ok then GameTooltip:Show() else GameTooltip:Hide() end
                end)
                rt:SetScript("OnLeave", function(sb)
                    sb.hl:Hide()
                    GameTooltip:Hide()
                end)
                local col = (t.missing or t.unknown) and T.muted
                    or (t.active and T.text)
                    or (t.ready and T.danger or T.text)
                T.EvidenceRow(rt, {
                    icon = ticon or 134400,
                    accent = col,
                    title = t.name or "?",
                    -- EvidenceRow wires the game's own tooltip whenever
                    -- a spellID is present, and this tab was the only
                    -- one naming spells without passing one - the
                    -- comment above even says these rows never had a
                    -- tooltip. The reader is being asked whether a
                    -- defensive would have covered the damage that
                    -- killed them; what it does is exactly the thing
                    -- they need and the only place to find it was
                    -- elsewhere.
                    spellID = t.sid,
                })
                -- THREE COLUMNS: name, status, detail.
                --
                -- These were one right-aligned string, so "ON COOLDOWN
                -- · 1:22 REMAINED · FROM CAST HISTORY" and "READY AT
                -- DEATH · FROM CAST HISTORY" ended at the same pixel and
                -- agreed nowhere else. Scanning six of them meant
                -- re-finding the status word on every line.
                --
                -- Status goes in the fixed middle column, everything
                -- that qualifies it - the time left, where we learned
                -- it, whether it is a group tool - goes right.
                local state, detail, badge = nil, {}, nil
                if t.missing then state = "NOT IN BAGS"
                elseif t.active then
                    -- the single most useful line this card can print
                    state, badge = "ACTIVE AT DEATH", T.text2
                elseif t.unknown then state = "can't tell"   -- [B 1.10.3] row 6
                elseif t.ready then
                    -- Was READY - unused, in danger red. That is a
                    -- verdict, and it is one the data cannot support:
                    -- we know the cooldown was available, not that it
                    -- would have mattered against this damage, nor
                    -- that the player was free to press it, nor that
                    -- they were not holding it for something worse.
                    -- State the fact, let the reader judge.
                    --
                    -- Amber was the second draft of the same mistake.
                    -- It is quieter than red and it still puts a
                    -- caution on the reader. This is now the brightest
                    -- state and no colour at all - see T.StateColour.
                    -- "AVAILABLE", not "READY". Both state the same
                    -- cooldown fact, and "ready" carries an implication
                    -- the data does not support: ready FOR THIS, which
                    -- is the judgement the sentence underneath
                    -- explicitly hands back to the reader. The weaker
                    -- word is the honest one.
                    --
                    -- The substantive de-escalation already happened -
                    -- see T.StateColour, where this state lost its
                    -- amber and became plain text. This is the last of
                    -- it.
                    state, badge = "ready", T.border   -- [B 1.10.3] row 6: plain
                else
                    state, badge = "on cooldown", T.border
                    detail[#detail + 1] = string.format("%d:%02d left",
                        math.floor((t.remain or 0) / 60), (t.remain or 0) % 60)
                end
                -- derived from our own cast log, not the cooldown API:
                -- say so, so the claim is auditable
                -- Provenance moved to the tooltip. "from cast history"
                -- on six of six rows says the same thing six times and
                -- crowds the only column with a varying value in it.
                -- The claim is still auditable - hover any row - it just
                -- stops being the loudest thing in the table.
                -- A group cooldown sitting ready is a different claim
                -- from a personal one: it is usually budgeted for the
                -- group, and pressing it on yourself is a judgement
                -- call. Name it, so READY AT DEATH cannot be read as
                -- "you personally failed to press this".
                -- [B 1.10.4] 14.10: "external" for a tool cast on one ally
                local gk = grpKind(t)
                if gk then
                    detail[#detail + 1] = (gk == "ally") and "external" or "raid cooldown"
                end
                Cells(rt, dcolR, DF_F, {
                    T.hex(T.text, tostring(t.name or "?")),
                    "",
                    T.hex(T.muted, #detail > 0
                        and table.concat(detail, "  ·  ") or ""),
                }, { "LEFT", "CENTER", "CENTER" })
                -- the icon owns the first cell's gutter
                rt.cells[1]:ClearAllPoints()
                rt.cells[1]:SetPoint("LEFT", rt, "LEFT", 32, 0)
                rt.cells[1]:SetWidth(math.floor(dcolR.w * DF_F[1]) - 32)
                -- and the badge sits centred in the second, which is
                -- where its heading is
                Badge(rt, state, badge or T.border,
                    -(math.floor(dcolR.w * DF_F[3])
                      + math.floor(dcolR.w * DF_F[2]) / 2))
            end
            -- The list above stops at 6; this counted all of them, so a
            -- character tracking seven defensives saw six rows under a
            -- line that said seven were ready. A reader who counts is
            -- being told the addon cannot.
            -- Counted over `ordered` - the list the rows actually drew
            -- from - and split by kind, because "4 defensives were
            -- ready" that includes Barrier and Vampiric Embrace states
            -- a personal miss the data does not support.
            local ready, readyShown, readyGrp = 0, 0, 0
            local readyRaid, readyAlly = 0, 0
            for i, t in ipairs(ordered) do
                if t.ready and not t.missing then
                    if isGrp(t) then
                        readyGrp = readyGrp + 1
                        if grpKind(t) == "ally" then readyAlly = readyAlly + 1
                        else readyRaid = readyRaid + 1 end
                    else
                        ready = ready + 1
                        if i <= 6 then readyShown = readyShown + 1 end
                    end
                end
            end
            -- "+1 more tracked defensive not shown." removed. The
            -- summary two rows down already says "(N listed above)"
            -- whenever the list is truncated, and it says it inside the
            -- sentence that matters. A whole row spent announcing that
            -- a list was cut short, above a line that mentions the same
            -- fact in passing, is the list apologising for itself.
            -- a death recorded before a defensive was registered can only
            -- ever list what was tracked at the time
            local cdbNow = MythicMirrorCharDB or {}
            local tracked = #(cdbNow.defensives or {}) + #(cdbNow.defItems or {})
            -- Not under demo: the synthetic death lists two tools while
            -- the character genuinely tracks more, and "this death was
            -- recorded when only 2 were set up" is a confusing thing to
            -- say about a death that never happened.
            -- "You now track 6 - this death was recorded when only 5 were
            -- set up." is gone (owner, Dec 22)
            local _ = tracked
            if ready > 0 or readyGrp > 0 then
                -- Same boundary as the other table: the rules belong
                -- to the rows, not to the sentence underneath them.
                dfBottom = yR
                yR = yR - 6
                local rn; rn, yR = TakeRow(yR, dcolR)
                rn.left:SetWidth(CONTENT_W - INSET - 20)
                -- Label it as a prompt, not a finding. In warning
                -- yellow with no framing it read as a verdict; the
                -- addon knows the cooldown was up and nothing more.
                -- "Worth reviewing" hands the judgement back, which is
                -- where it belongs - the player knows whether they
                -- could react, and whether they were holding it.
                local parts = {}
                if ready > 0 then
                    parts[#parts + 1] = string.format(
                        "%d personal %s ready when you died%s."
                        .. " Whether %s this damage is your call.",
                        ready, ready == 1 and "defensive was" or "defensives were",
                        (ready > readyShown)
                            and string.format(" (%d listed above)", readyShown)
                            or "", ready == 1 and "it fits" or "they fit")
                end
                -- [B 1.10.4] 14.10: one clause per kind, joined with
                -- " and "; "also ready" after a personal part, "ready
                -- when you died" without one. No dash.
                if readyGrp > 0 then
                    local clauses = {}
                    if readyRaid > 0 then
                        clauses[#clauses + 1] = string.format("%d raid %s", readyRaid,
                            readyRaid == 1 and "cooldown" or "cooldowns")
                    end
                    if readyAlly > 0 then
                        clauses[#clauses + 1] = string.format("%d %s", readyAlly,
                            readyAlly == 1 and "external" or "externals")
                    end
                    local verb = (readyGrp == 1) and "was" or "were"
                    parts[#parts + 1] = string.format("%s %s %s: a call for the group, not just you.",
                        table.concat(clauses, " and "), verb,
                        (ready > 0) and "also ready" or "ready when you died")
                end
                -- Bounded and measured. In a half-width column this
                -- sentence ran off the panel and stopped mid-word at
                -- "Whether it fit th" - a summary that cannot finish
                -- its own sentence undermines the table above it.
                rn.left:SetWidth(dcolR.w - 20)
                rn.left:SetText(T.hex(T.text2, table.concat(parts, " ")))
                yR = FitRow(rn, yR, 0)
            end
        elseif (newest.toolsRegistered or 0) == 0 then
            local rn; rn, yR = TakeRow(yR, dcolR)
            rn.left:SetText(T.hex(T.muted,
                "No defensives tracked, so nothing could be checked."))
        end
        -- [B 1.10.3] Moved out of "if a defensive was ready": with none
        -- ready the column rules were never drawn and y never moved past
        -- the two tables, so the next section was drawn over them
        -- (found by the simulation's L6 fold count; pre-existing in 1.10.2).
        -- Column rules, drawn last because a vertical line has to know
        -- how far the table ran.
        if dTopR and DF_F then
            CellDividers(dTopR, dfBottom or yR, dcolR, DF_F)
        end
        if topDL and DT_F and dtBottom and dtBottom < topDL then
            CellDividers(topDL, dtBottom, dcolL, DT_F)
        end

        -- BOTH PANELS END TOGETHER. Closed at their own cursors they
        -- came out different heights, which reads as one panel having
        -- failed to finish rather than as two tables of different
        -- lengths. The shorter one gets trailing space instead.
        local dEnd = math.min(yL, yR)
        SectionPanel(topDL, dEnd, dcolL)
        if topDR then SectionPanel(topDR, dEnd, dcolR) end
        y = dEnd - T.margin
    end

    y = WhatHitYou(y)

    -- are you improving
    -- Only when there is a PRIOR window to compare against. Without one
    -- the row printed "0.91 deaths each" under a header already saying
    -- 10 deaths over 11 pulls - the same fact, restated to two decimal
    -- places, which is false precision dressed as a trend.
    local trendTop
    if s.delta and s.delta.prior ~= nil then
        y = y - T.gap
        y = TakeHeader("TREND", y)
        trendTop = y
        local d = s.delta
        local r; r, y = TakeRow(y)
        -- Two equal windows, both sizes and both counts printed, in
        -- neutral colours: your own history, not a verdict (v2 1.9).
        -- [B 1.10.4] 14.12b: D3's difficulty on a boss ("Last 20 Mythic
        -- pulls"). The summary sets unitPlural = "pulls" on every boss, so
        -- the old `not d.unitPlural` test never named it. A key keeps "runs".
        local isRuns = (d.unit == "run")
        local unitP = d.unitPlural or "pulls"
        if not isRuns and encRec and encRec.difficultyName then
            unitP = encRec.difficultyName .. " pulls"
        end
        local nPrior = d.priorWindow or d.window
        local recentN = d.recentDeaths or math.floor(d.recent * d.window + 0.5)
        local priorN = d.priorDeaths or math.floor(d.prior * nPrior + 0.5)
        -- ONE SENTENCE (owner, Dec 23): "11 deaths in your last 10 pulls,
        -- 10 in the 10 before." Equal windows: the counts alone; a per-pull
        -- rate repeats the same fact. Unequal: the rate too, "{x} a pull".
        local function rate(per)
            if nPrior == d.window then return "" end
            return string.format(" (%s a %s)", NS.FmtRate(per or 0), d.unit or "pull")   -- one decimal (owner, Dec 22)
        end
        r.left:SetText(T.hex(T.text, string.format("%s in your last %d %s%s, %d in the %d before%s.",
            NS.Plural(recentN or 0, "death"), d.window, unitP, rate(d.recent),
            priorN or 0, nPrior, rate(d.prior))))
        r.right:SetText("")
    end
    if s.retired then
        local r; r, y = TakeRow(y)
        -- [B 1.10.3 fix2] D3: "{n} {D} pulls" (a key's runs keep their unit)
        local D = (not s.retired.unit) and encRec and encRec.difficultyName
        r.left:SetText(T.hex(T.text2, string.format(
            "%s hasn't killed you in %d %s%s.", s.retired.name, s.retired.pulls,
            D and (D .. " ") or "", s.retired.unit or "pulls")))
    end
    if trendTop then SectionPanel(trendTop, y, nil); y = y - T.gap end

    return y
end

UI.draws.SURVIVAL = DrawDeaths
-- the encounter summary and its record, for Coach Summary's Deep dive
UI.MMSummary = MMSummary

-- ============================================================
-- STAY ALIVE, FOCUS (release 1, task 8)
-- ============================================================
--
-- Top to bottom: the top counted cause, worded as on Coach Summary (the
-- coach's death fix and its follow-up line; else the top named cause);
-- one line for the deaths that came after the pull was lost; the last
-- death that counted - when, what killed you, its last four hits and who
-- dealt them; then what each defensive was doing (SPEC-2.0, "Why a button
-- wasn't pressed"). 90 words at most, 12 px or larger.
--
-- Everything comes from NS.CoachSurvival(); this screen chooses nothing.
-- No counted deaths: a calm card, and nothing else but the lost line. A
-- part with nothing to say is left out, never drawn empty. Drawn in one
-- container (content.stayAlive), hidden by RefreshInner, with every box
-- recorded in UI.coachLayout, as Coach Summary (summary_check.lua).
-- Deep dive draws DrawStayDeep (below); a key keeps the 1.10.4 tab (DrawDeaths).

local SA_WORDS = 90
local SA_HITS = 4
local SA_DEFS = 3
local SA_CAUSES = 4
-- over the hits, on the right, when their health was saved (LOOK.md)
local SA_BARS_NOTE = "Bars: your health when each hit landed"
local SA = {}
-- the look (task 10c; LOOK.md, StayAlive.html)
local SL = { side = 340, gap = 20, head = 13, headGap = 10, pad = 22, icon = 40, when = 17, name = 16, src = 13,
    amt = 16, bar = 12, text = 15, rowH = 68, rowMin = 50, viewH = 722 }

local function SABuild(K)
    if SA.box then return end
    local box = CreateFrame("Frame", nil, content)
    SA.box = box
    content.stayAlive = box
    UI.stayParts = SA
    local function panel()
        local p = CreateFrame("Frame", nil, box)
        p.round = T.Round(p, "round10", T.panel, T.border)
        return p
    end
    local function head(right)
        local h = K.Label(box, SL.head, true, (not right) and "semibold" or nil)
        if right then h:SetJustifyH("RIGHT") end
        return h
    end
    SA.card = K.FixCard(box)
    SA.lastHead, SA.lastNote, SA.defHead, SA.causeHead, SA.causeNote = head(), head(true), head(), head(), head(true)
    SA.last = panel()
    SA.last.when = K.Label(SA.last, SL.when, true, "semibold")
    SA.last.hits = {}
    for i = 1, SA_HITS do
        local r = {}
        r.icon = T.SpellIcon(SA.last, SL.icon)
        r.tile = T.Tile(SA.last, SL.icon, "skull")
        r.name = K.Label(SA.last, SL.name, true, "medium")
        r.src = K.Label(SA.last, SL.src, true)
        r.amt = K.Label(SA.last, SL.amt, true, "semibold")
        r.amt:SetJustifyH("RIGHT")
        r.bar = T.RoundBar(SA.last, SL.bar)
        SA.last.hits[i] = r
    end
    SA.defs = panel()
    SA.defs.note = K.Label(SA.defs, SL.text)
    SA.defs.lines = {}
    -- the main defensive's row, then the others (task 12c part 4c)
    for i = 1, SA_DEFS + 1 do
        local r = {}
        r.icon = T.SpellIcon(SA.defs, SL.icon)
        r.tile = T.Tile(SA.defs, SL.icon, "shield")
        r.name = K.Label(SA.defs, SL.name, true, "medium")
        r.what = K.Label(SA.defs, 14, true)
        r.sub = K.Label(SA.defs, 13, true)
        SA.defs.lines[i] = r
    end
    -- what killed you, over every counted death
    SA.causes = panel()
    SA.causes.rows = {}
    for i = 1, SA_CAUSES do
        local r = {}
        r.icon = T.SpellIcon(SA.causes, 32)
        r.tile = T.Tile(SA.causes, 32, "skull")
        r.name = K.Label(SA.causes, SL.name, true, "medium")
        r.bar = T.RoundBar(SA.causes, SL.bar)
        r.n = K.Label(SA.causes, SL.text, true)
        r.n:SetJustifyH("RIGHT")
        SA.causes.rows[i] = r
    end
    SA.lostTile = T.Art(box, "skull", "ARTWORK")
    SA.lostTile:SetSize(16, 16)
    SA.lostTile:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1)
    SA.lost = K.Label(box, SL.text, true)
    SA.defUsesTile = T.Art(box, "shield", "ARTWORK")
    SA.defUsesTile:SetSize(16, 16)
    SA.defUsesTile:SetVertexColor(T.gold[1], T.gold[2], T.gold[3], 1)
    SA.defUses = K.Label(box, SL.text, true)
end

-- "Obsidian Scales was ready" -> its name and what it was doing
local function SADefensive(s)
    local n = s:match("^(.-) was ready$")
    if n then return n, "Was ready", true end
    local a, b = s:match("^(.-): (.+)$")
    if a then return a, b:sub(1, 1):upper() .. b:sub(2), false end
    return nil, s, false
end

local function DrawStayAlive(y)
    local K = UI.coachKit
    if not K then return DrawDeaths(y) end
    SABuild(K)
    UI.coachLayout = {}
    local box, card = SA.box, SA.card
    local CW = CONTENT_W
    local okS, st = pcall(NS.CoachSurvival)
    if not okS or type(st) ~= "table" then st = {} end
    local unit = st.unit or "pull"
    local Clock = K.Clock

    -- what each part says, before any of it is placed
    local head = st.top
    local labelText, accent, title, proof, followText
    if head then
        -- amber is the coach's fix; the top cause the coach didn't pick is grey
        accent = head.fixed and T.green or (head.top and T.muted or T.gold)
        -- a lead that won a tie is what to watch for next pull (owner, Dec 28)
        labelText = head.fixed and "FIXED" or ((head.top and not (head.lead and head.lead.tie)) and "TOP CAUSE"
            or ("FOR NEXT " .. unit:upper()))
        title, proof, followText = head.title, head.proof, K.FollowLine(head)
        if head.proofRich then proof = K.Rich(head.proofRich) end
        -- a death fix: Coach Summary's proof and follow-up (task 12c part 4a)
        local dw = NS.CoachDeathWords and NS.CoachDeathWords(head)
        if dw then
            if dw.why then proof = K.Rich(dw.why) end
            followText = dw.follow and T.hex(T.green, dw.follow) or K.FollowLine(head)
        end
    else
        accent, labelText = T.muted, "DEATHS"
        if (st.counted or 0) > 0 then
            title = "No one cause stands out"
            proof = NS.Plural(st.counted, "counted death")
        elseif (st.total or 0) > 0 then
            title = "No deaths that counted"
        else
            title = unit == "key" and "No deaths in this dungeon" or "No deaths on this boss"
        end
    end
    -- a personal defensive top players press here, not pressed on the pull
    -- shown (owner, Dec 23): in the #1 card as the thing to do, under its
    -- proof, which stays ("Watch for Mother's Wrath" / "It killed you at
    -- 1:37 on pull 19." / "Top players press Obsidian Scales at 1:42 and
    -- 2:10 on this boss. You didn't press it." / the follow-up), only when
    -- one of its moments is within 15 s of the card's death (spec
    -- research, Dec 25); otherwise its own line, not under the death
    local actionText = st.action and K.Rich(st.action) or nil
    -- UNDER THE LAST COUNTED DEATH, JUDGED ON ITS OWN PULL (owner's Sunday
    -- review, item 5): "Top players press Obsidian Scales at 1:43, 8 s
    -- before. You didn't press it." (NS.CoachDeathMoment), ahead of the
    -- last pull's line, which a press on the last pull leaves out
    local defUsesText
    local lastMoment = st.last and st.last.moment
    if not actionText and not (head and head.defUses) then
        if lastMoment and lastMoment.line then defUsesText = K.Rich(lastMoment.line)
        elseif st.defUses then defUsesText = K.Rich(st.defUses.line) end
    end
    local lostText
    if (st.lost or 0) > 0 then
        lostText = string.format("%s came after the %s was lost", NS.Plural(st.lost, "death"),
            unit == "key" and "fight" or "pull")
    end
    local last = st.last
    local whenText, hits, defs = nil, {}, {}
    local mainDef = last and last.main
    if last then
        local ago = (last.ago == 1) and ("on the last " .. unit)
            or string.format("%d %s ago", last.ago or 0, unit == "key" and "keys" or "pulls")
        whenText = T.hex(T.coral, K.Cut(last.shown or last.cause or "Cause not saved", 6))
            .. T.hex(T.text2, "  \194\183  at " .. Clock(last.t) .. ", " .. ago)
        local MM = NS.MM
        for i, h in ipairs(last.hits or {}) do
            -- long names cut, so a long one never pushes hits off the screen
            local parts = { K.Cut(h.name or "?", 4) }
            if h.src and h.src ~= "" then parts[#parts + 1] = K.Cut(h.src, 4) end
            if h.amt then parts[#parts + 1] = (MM and MM.FormatNum and MM.FormatNum(h.amt)) or tostring(h.amt) end
            -- the killing blow is the last of them
            hits[#hits + 1] = { words = table.concat(parts, " "), name = parts[1], src = (h.src and h.src ~= "") and parts[2] or nil,
                amt = h.amt and parts[#parts] or nil, ago = h.ago, hp = h.hp, share = h.share, kill = i == #last.hits,
                -- a melee hit: the sword, as Deep dive draws it (owner's
                -- Sunday review, item 7), never the skull
                icon = h.icon or (h.sid and NS.SpellTexture and NS.SpellTexture(h.sid)) or HitIcon(nil, h.name), sid = h.sid }
        end
        for i, s in ipairs(last.defensives or {}) do
            if i <= SA_DEFS then defs[#defs + 1] = s end
        end
    end
    -- every counted cause with a name, the most frequent first
    local causes, causeTop = {}, 0
    for _, row in ipairs(st.summary and st.summary.countedClusters or {}) do
        if row.name and row.name ~= "?" and (row.n or 0) > 0 and #causes < SA_CAUSES then
            causes[#causes + 1] = row
            causeTop = math.max(causeTop, row.n)
        end
    end
    local CAUSE_NOTE = "Deaths that counted"
    local function total()
        local n = K.Words(labelText) + K.Words(title) + K.Words(proof) + K.Words(actionText) + K.Words(followText)
            + K.Words(lostText) + K.Words(defUsesText)
        if #causes > 1 then
            n = n + K.Words("WHAT KILLS YOU") + K.Words(CAUSE_NOTE)
            for _, c in ipairs(causes) do n = n + K.Words(K.Cut(c.name, 4)) + 1 end
        end
        if whenText then n = n + K.Words("LAST DEATH THAT COUNTED") + K.Words(whenText) end
        -- the hits are a chart, the bars of your health: their names, times,
        -- sources and amounts are chart labels and don't count, as Quick
        -- Wins' evidence rows (owner, Dec 25); nor does the bars' legend
        -- (owner, Dec 22). summary_check skips them (chart)
        if #defs > 0 or mainDef then n = n + K.Words("DEFENSIVES") end
        for _, s in ipairs(defs) do n = n + K.Words(s) end
        if mainDef then n = n + K.Words(mainDef.name) + K.Words(mainDef.what) + K.Words(mainDef.sub) end
        return n
    end
    -- the word limit drops the defensives' last lines, never the fix (the
    -- hits don't count: a chart)
    -- what you did in the last seconds tells more than the list of causes
    if #hits > 0 and #defs > 0 then causes = {} end
    -- with the thing to do in the card, its follow-up goes first (owner,
    -- Dec 23)
    if actionText and total() >= SA_WORDS then followText = nil end
    while total() >= SA_WORDS and #causes > 2 do table.remove(causes) end
    if total() >= SA_WORDS then causes = {} end
    while total() >= SA_WORDS and #defs > 1 do table.remove(defs) end
    UI.coachWords = total()

    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
    box:SetWidth(CW)
    box:Show()

    local CL = K.CL
    local top = 0
    local banner = math.abs(y or 0)      -- demo mode's banner sits above
    -- the card: as Coach Summary's, without the button (this is the tab)
    local tex, glyph, gc, tint
    if head then
        local _, isKey, pulls = K.Recent()
        tex, glyph, gc, tint = K.IconFor(head, pulls, isKey)
        -- a melee lead: the sword (item 7)
        local m1 = head.top and head.lead and head.lead.row and head.lead.row.members and head.lead.row.members[1]
        if not tex and m1 and NS.MM and NS.MM.MeleeAttacker and NS.MM.MeleeAttacker(m1) then tex = MELEE_ICON end
        if head.top and not tex then glyph, gc, tint = "skull", T.coral, T.look.tileCoral end
    else
        local clean = (st.total or 0) == 0 or (st.counted or 0) == 0
        glyph, gc, tint = clean and "check" or "skull", T.muted, T.look.tileGrey
    end
    top = top + K.DrawFix(card, box, top, CW, { label = labelText, accent = accent,
        tone = (head and head.fixed) and "good" or ((not head or head.top) and "plain" or "fix"),
        title = title, proof = proof, action = actionText, follow = followText, streak = K.Streak(head),
        tex = tex, glyph = glyph, glyphColour = gc, tint = tint }) + CL.block
    card.tab, card.tip = nil, nil
    if head then card.tip = K.Tip({ check = head.check, basis = head.basis }) end

    local function Head(fs, key, text, x, w, at)
        fs:SetText(T.hex(T.muted, text))
        K.Centre(fs, box, key, x, at, 18, w)
    end
    -- sid: the spell, for the game's tooltip on its icon (task 12b)
    local function Icon(r, tex2, parent, x, ry, rh, size, g, gcol, tt, sid)
        if not r.icon.__tip then K.SpellTip(r.icon); r.icon.__tip = true end
        r.icon.spellID = sid
        local w = tex2 and r.icon or r.tile
        if tex2 then r.icon:Set(tex2); r.tile:Hide() else r.icon:Set(nil); r.tile:Set(g, gcol, tt); r.tile:Show() end
        w:ClearAllPoints()
        w:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -(ry + math.floor((rh - size) / 2)))
    end
    local lostH = (lostText and (CL.block + 20) or 0) + (defUsesText and (CL.block + 20) or 0)

    -- the last death that counted: its hits, oldest first, with your health
    -- when each landed; beside it, what your defensives were doing
    local p, dp = SA.last, SA.defs
    local hasDefs = whenText and (#defs > 0 or mainDef)
    local leftW = hasDefs and (CW - SL.side - SL.gap) or CW
    local bottom = top
    if whenText then
        -- bars: each hit's health as a share of max health, the number
        -- Deep dive draws too (NS.HitHealthShare)
        local bars = false
        for _, h in ipairs(hits) do bars = bars or h.share ~= nil end
        Head(SA.lastHead, "head.last", "LAST DEATH THAT COUNTED", 0, leftW - 320, top)
        if bars then
            Head(SA.lastNote, "note.last", SA_BARS_NOTE, leftW - 310, 310, top)
            UI.coachLayout[#UI.coachLayout].chart = true
        else
            SA.lastNote:SetText(""); SA.lastNote:Hide()
        end
        local py0 = top + 18 + SL.headGap
        local whenH = 52
        p.when:SetText(whenText)
        K.Centre(p.when, p, "last.when", SL.pad, (#hits > 0) and 6 or 0, whenH, leftW - SL.pad * 2, 0, py0)
        local room = SL.viewH - banner - py0 - whenH - 18 - lostH
        local rh = #hits > 0 and math.max(SL.rowMin, math.min(SL.rowH, math.floor(room / #hits))) or 0
        local tx = SL.pad + SL.icon + 16
        local barX = tx + 230 + 76
        for i = 1, SA_HITS do
            local r, h = p.hits[i], hits[i]
            if h then
                local ry = whenH + 4 + (i - 1) * rh
                Icon(r, h.icon, p, SL.pad, ry, rh, SL.icon, "skull", h.kill and T.coral or T.muted,
                    h.kill and T.look.tileCoral or T.look.tileGrey, h.sid)
                local two = h.src ~= nil
                local mid = math.floor(rh / 2)
                r.name:SetText(T.hex(T.text, h.name))
                K.Centre(r.name, p, "last.hit" .. i, tx, ry + (two and (mid - 21) or 0), two and 22 or rh, 226, 0, py0)
                UI.coachLayout[#UI.coachLayout].chart = true
                if two then
                    r.src:SetText(T.hex(T.text2, h.ago or "") .. T.hex(T.muted, (h.ago and "  \194\183  " or "") .. h.src))
                    K.Centre(r.src, p, "last.src" .. i, tx, ry + mid + 2, 18, 226, 0, py0)
                    UI.coachLayout[#UI.coachLayout].chart = true
                else
                    r.src:SetText(""); r.src:Hide()
                end
                r.amt:SetText(T.hex(h.kill and T.coral or T.text, h.amt or ""))
                K.Centre(r.amt, p, "last.amt" .. i, tx + 226, ry, rh, 62, 0, py0)
                UI.coachLayout[#UI.coachLayout].chart = true
                if h.share then
                    r.bar:Set(h.share, h.kill and T.coral or T.look.health, leftW - barX - SL.pad)
                    r.bar.share = h.share   -- harness_stayalive
                    r.bar:ClearAllPoints()
                    r.bar:SetPoint("TOPLEFT", p, "TOPLEFT", barX, -(ry + math.floor((rh - SL.bar) / 2)))
                    r.bar:Show()
                else
                    r.bar:Hide()
                end
            else
                r.icon:Hide(); r.tile:Hide(); r.bar:Hide()
                for _, fs in ipairs({ r.name, r.src, r.amt }) do fs:SetText(""); fs:Hide() end
            end
        end
        local ph = whenH + ((#hits > 0) and (#hits * rh + 14) or 0)
        -- the defensives decide the height when there are more of them
        local dNote, dRows = nil, {}
        for _, s in ipairs(defs) do
            local n, what, ready = SADefensive(s)
            if n then dRows[#dRows + 1] = { n, what, ready } else dNote = what end
            -- one line in the side panel (owner, Dec 23)
            if dNote == "No defensive pressed in the 10 seconds before" then dNote = "No defensive in the last 10 s" end
        end
        -- the main defensive first, with its second line; the note above
        -- already says "in the 10 seconds before"
        if mainDef then
            local what = mainDef.what
            if dNote and what == "Not pressed in the last 10 s" then what = "Not pressed" end
            table.insert(dRows, 1, { mainDef.name, what, mainDef.ready, sub = mainDef.sub,
                icon = mainDef.icon, sid = mainDef.sid })
        end
        local dNoteH = dNote and (K.Height(dp.note, SL.side - SL.pad * 2, dNote) + 14) or 0
        local dh = 18 + dNoteH + 6
        for _, dd in ipairs(dRows) do dh = dh + (dd.sub and 78 or 58) end
        -- level with the hits; with none saved, the one line keeps its own height
        if hasDefs and #hits > 0 then ph = math.max(ph, dh); dh = ph end
        p:ClearAllPoints()
        p:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -py0)
        p:SetSize(leftW, ph)
        p:Show()
        UI.coachLayout[#UI.coachLayout + 1] = { key = "last", x = 0, y = py0, w = leftW, h = ph, box = true }
        if hasDefs then
            local sx = CW - SL.side
            Head(SA.defHead, "head.defs", "DEFENSIVES", sx, SL.side, top)
            dp:ClearAllPoints()
            dp:SetPoint("TOPLEFT", box, "TOPLEFT", sx, -py0)
            dp:SetSize(SL.side, dh)
            dp:Show()
            UI.coachLayout[#UI.coachLayout + 1] = { key = "defs", x = sx, y = py0, w = SL.side, h = dh, box = true }
            local dy = 18
            if dNote then
                dp.note:SetText(T.hex(T.text2, dNote))
                K.Place(dp.note, dp, "defs.note", SL.pad, dy, SL.side - SL.pad * 2, sx, py0)
                dy = dy + dNoteH
            else
                dp.note:SetText(""); dp.note:Hide()
            end
            -- a defensive's icon, from the death's own snapshot
            local iconOf, sidOf = {}, {}
            for _, src in ipairs({ last.d and last.d.tools, last.d and last.d.pressed }) do
                for _, x in ipairs(type(src) == "table" and src or {}) do
                    if x.name and not iconOf[x.name] then
                        iconOf[x.name] = x.icon or (x.sid and NS.SpellTexture and NS.SpellTexture(x.sid)) or nil
                        sidOf[x.name] = x.sid
                    end
                end
            end
            for i = 1, SA_DEFS + 1 do
                local r, dd = dp.lines[i], dRows[i]
                if dd then
                    Icon(r, dd.icon or iconOf[dd[1]], dp, SL.pad, dy, 46, SL.icon, "shield", T.muted, T.look.tileGrey,
                        dd.sid or sidOf[dd[1]])
                    local w = SL.side - SL.pad * 2 - SL.icon - 14
                    r.name:SetText(T.hex(T.text, dd[1]))
                    r.name:SetText(T.hex(T.text, K.Cut(dd[1], 4)))
                    K.Centre(r.name, dp, "defs.line" .. i, SL.pad + SL.icon + 14, dy + 1, 22, w, sx, py0)
                    r.what:SetText(T.hex(dd[3] and T.gold or T.text2, dd[2]))
                    K.Centre(r.what, dp, "defs.what" .. i, SL.pad + SL.icon + 14, dy + 24, 20, w, sx, py0)
                    if dd.sub then
                        r.sub:SetText(T.hex(T.muted, dd.sub))
                        K.Centre(r.sub, dp, "defs.sub" .. i, SL.pad + SL.icon + 14, dy + 46, 20, w, sx, py0)
                        dy = dy + 78
                    else
                        r.sub:SetText(""); r.sub:Hide()
                        dy = dy + 58
                    end
                else
                    r.icon:Hide(); r.tile:Hide()
                    for _, fs in ipairs({ r.name, r.what, r.sub }) do fs:SetText(""); fs:Hide() end
                end
            end
        end
        bottom = py0 + (hasDefs and math.max(ph, dh) or ph)
    else
        SA.lastHead:SetText(""); SA.lastHead:Hide()
        SA.lastNote:SetText(""); SA.lastNote:Hide()
        p:Hide()
    end
    if not hasDefs then
        SA.defHead:SetText(""); SA.defHead:Hide()
        dp:Hide()
    end

    -- what kills you: the counted causes, when there is room for them
    local cp, n = SA.causes, #causes
    local cTop = (whenText and (bottom + CL.block)) or top
    local cRoom = SL.viewH - banner - cTop - 18 - SL.headGap - 24 - lostH
    while n > 1 and cRoom / n < 40 do n = n - 1 end
    if n > 1 then
        local crh = math.max(40, math.min(58, math.floor(cRoom / n)))
        Head(SA.causeHead, "head.causes", "WHAT KILLS YOU", 0, CW - 300, cTop)
        Head(SA.causeNote, "note.causes", CAUSE_NOTE, CW - 290, 290, cTop)
        local py0 = cTop + 18 + SL.headGap
        local ph = 24 + n * crh
        cp:ClearAllPoints()
        cp:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -py0)
        cp:SetSize(CW, ph)
        cp:Show()
        UI.coachLayout[#UI.coachLayout + 1] = { key = "causes", x = 0, y = py0, w = CW, h = ph, box = true }
        local nx = SL.pad + 32 + 16
        local bx = nx + 260
        for i = 1, SA_CAUSES do
            local r, c = cp.rows[i], (i <= n) and causes[i] or nil
            if c then
                local ry = 12 + (i - 1) * crh
                local melee = NS.MM and NS.MM.MeleeAttacker and c.members and c.members[1] and NS.MM.MeleeAttacker(c.members[1])
                local ic = (not melee) and (c.icon or (c.id and NS.SpellTexture and NS.SpellTexture(c.id))) or nil
                if melee then ic = MELEE_ICON end   -- the sword, as Deep dive (item 7)
                Icon(r, ic, cp, SL.pad, ry, crh, 32, "skull", T.coral, T.look.tileCoral, (not melee) and c.id or nil)
                r.name:SetText(T.hex(T.text, K.Cut(c.name, 4)))
                K.Centre(r.name, cp, "causes.name" .. i, nx, ry, crh, 250, 0, py0)
                r.bar:Set(c.n / causeTop, T.coral, CW - bx - SL.pad - 56)
                r.bar:ClearAllPoints()
                r.bar:SetPoint("TOPLEFT", cp, "TOPLEFT", bx, -(ry + math.floor((crh - SL.bar) / 2)))
                r.bar:Show()
                r.n:SetText(T.hex(T.text, tostring(c.n)))
                K.Centre(r.n, cp, "causes.n" .. i, CW - SL.pad - 40, ry, crh, 40, 0, py0)
            else
                r.icon:Hide(); r.tile:Hide(); r.bar:Hide()
                r.name:SetText(""); r.name:Hide(); r.n:SetText(""); r.n:Hide()
            end
        end
        bottom = py0 + ph
    else
        SA.causeHead:SetText(""); SA.causeHead:Hide(); SA.causeNote:SetText(""); SA.causeNote:Hide()
        cp:Hide()
    end

    if defUsesText then
        bottom = bottom + ((whenText or n > 1) and CL.block or 0)
        SA.defUses:SetText(T.hex(T.text, defUsesText))
        K.Centre(SA.defUses, box, "defuses", 28, bottom, 20, CW - 28)
        SA.defUsesTile:ClearAllPoints()
        SA.defUsesTile:SetPoint("TOPLEFT", box, "TOPLEFT", 2, -(bottom + 2))
        SA.defUsesTile:SetShown(SA.defUsesTile.__loaded and true or false)
        bottom = bottom + 20
    else
        SA.defUsesTile:Hide()
        SA.defUses:SetText(""); SA.defUses:Hide()
    end
    if lostText then
        bottom = bottom + ((whenText or n > 1 or defUsesText) and CL.block or 0)
        SA.lostTile:ClearAllPoints()
        SA.lostTile:SetPoint("TOPLEFT", box, "TOPLEFT", 2, -(bottom + 2))
        SA.lostTile:SetShown(SA.lostTile.__loaded and true or false)
        SA.lost:SetText(T.hex(T.text2, lostText))
        K.Centre(SA.lost, box, "lost", 28, bottom, 20, CW - 28)
        bottom = bottom + 20
    else
        SA.lostTile:Hide()
        SA.lost:SetText(""); SA.lost:Hide()
    end

    box:SetHeight(math.max(1, bottom))
    return y - bottom
end

UI.focusDraws.SURVIVAL = DrawStayAlive

-- ============================================================
-- STAY ALIVE, DEEP DIVE (the Deep dive cleanup, Dec 26;
-- look/screens/deepdive/DDStay.html)
-- ============================================================
-- A top line (not a section): your deaths, how many came before the pull
-- was lost, and your last 10 pulls against the 10 before. Then:
--   1 "What killed you before the pull was lost?"  the deaths that
--     counted (NS.MM.DeathCounted), newest first: pull, when, what killed
--     you and its source, whether the game marks it telegraphed, and
--     "Could you have lived?" from the death's own defensive snapshot
--     (left empty when that isn't known). The rest folded.
--   2 "Your last death that counted: could you have lived?"  every hit
--     the game saved before it, oldest first, with your health when each
--     landed (as Focus draws them, all hits kept), and your defensives
--   3 "When do top players defend on this boss?"  one strip, 0:00 to your
--     longest pull: top players' moments for your main defensive (all of
--     them inside it, NS.TopDefMoments) and your counted deaths, each with
--     its name and time (the owner's review of cd1916b took off the third
--     lane, Casting's "Top players' defensives": the moments' own lane
--     says it). "What hit you most, last pull" folded under it.
-- A key, or a boss with nothing recorded, keeps its page (DrawDeaths).
-- Removed from this page: the lead card (the short version), THIS
-- ENCOUNTER, What killed you most often (section 1 replaces it), Pull by
-- pull (moved to Coach Summary's "Every pull, newest first"), YOUR LAST
-- DEATH's tables (section 2 replaces them) and TREND (the top line).
local SD_LOST_NAMES = 3
local function SDClock(t)
    t = math.max(0, math.floor(tonumber(t) or 0))
    return string.format("%d:%02d", math.floor(t / 60), t % 60)
end
local function DrawStayDeep(y)
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    if sel and sel.kind == "dungeon" then return DrawDeaths(y) end
    local okS, s, _, encRec = pcall(MMSummary)
    if not okS or not s or (s.runs and not s.pulls) then return DrawDeaths(y) end
    local DD = UI.DD
    local dd = DD.Begin("SURVIVAL")
    local MM = NS.MM
    local pulls = (type(encRec) == "table" and type(encRec.pulls) == "table") and encRec.pulls or {}
    local function counted(d)
        if MM and MM.DeathCounted then return MM.DeathCounted(s, d) ~= false end
        return true
    end
    -- every death, with its pull's number (as Coach Summary numbers them:
    -- within its session, death history 1, owner, Dec 27)
    local numOf = {}
    do
        local okK, _, full = pcall(NS.SelectedDeathKey)
        local src = (okK and type(full) == "table" and type(full.pulls) == "table") and full.pulls or pulls
        local at = NS.PullSessions(src)
        for i, q in ipairs(src) do numOf[q] = at[i] and at[i].n end
    end
    local countedList, lostList = {}, {}
    for i, q in ipairs(pulls) do
        for _, d in ipairs(type(q.deaths) == "table" and q.deaths or {}) do
            local e = { pull = numOf[q] or i, idx = i, d = d, t = tonumber(d.t) or 0 }
            if counted(d) then countedList[#countedList + 1] = e else lostList[#lostList + 1] = e end
        end
    end
    local function newest(a, b) if a.idx ~= b.idx then return a.idx > b.idx end return a.t > b.t end
    table.sort(countedList, newest)
    table.sort(lostList, newest)
    local nC = tonumber(s.countedDeaths) or #countedList
    local dN = tonumber(s.totalDeaths) or (#countedList + #lostList)

    -- the top line
    do
        local where = NS.ScopedPulls and NS.ScopedPulls(tonumber(s.pulls) or #pulls, encRec)
            or NS.Plural(tonumber(s.pulls) or #pulls, "pull")
        local parts = { string.format("%s in %s.", NS.Plural(dN, "death"), where) }
        if dN > 0 then
            if nC == 0 then parts[#parts + 1] = "None came before the pull was lost."
            elseif nC == 1 then parts[#parts + 1] = "1 came before the pull was lost: that one is yours to fix."
            else parts[#parts + 1] = string.format("%d came before the pull was lost: those are yours to fix.", nC) end
        end
        local dl = s.delta
        if dl and dl.prior ~= nil then
            local nPrior = dl.priorWindow or dl.window
            local recentN = dl.recentDeaths or math.floor(dl.recent * dl.window + 0.5)
            local priorN = dl.priorDeaths or math.floor(dl.prior * nPrior + 0.5)
            local unitP = dl.unitPlural or "pulls"
            local function rate(per)
                if nPrior == dl.window then return "" end
                return string.format(" (%s a %s)", NS.FmtRate(per or 0), dl.unit or "pull")
            end
            parts[#parts + 1] = string.format("%s in your last %d %s%s, %d in the %d before%s.",
                NS.Plural(recentN or 0, "death"), dl.window, unitP, rate(dl.recent), priorN or 0, nPrior, rate(dl.prior))
        end
        -- "hasn't killed you": its own line under the counts, in green
        local good
        if s.retired then
            local D = (not s.retired.unit) and encRec and encRec.difficultyName
            good = string.format("%s hasn't killed you in %d %s%s.", s.retired.name, s.retired.pulls,
                D and (D .. " ") or "", s.retired.unit or "pulls")
        end
        y = DD.Top(y, table.concat(parts, " "), good)
    end

    -- what each death's cells say
    local function Cause(d)
        local nm = d.spellName or tostring(d.cause or ""):gsub("%s*%b()%s*$", "")
        local src = tostring(d.cause or ""):match("%(([^()]+)%)%s*$")
        -- "?" is the recorder's "the client would not say": never printed
        nm = tostring(nm)
        if nm == "" or nm == "?" then nm = "Cause not saved" end
        return nm, src
    end
    local function Telegraphed(d)
        if d.blizzAvoidable then return "Yes" end
        if d.causeID or d.spellName then return "No" end
        return ""
    end
    -- from what's known: a defensive ready and not pressed, pressed too
    -- late, or none ready; empty when the death's snapshot doesn't say
    local function Lived(d)
        local main = NS.CoachMainDefensive and NS.CoachMainDefensive(d)
        if main and main.ready then return main.name .. " was ready, not pressed" end
        local lines = NS.CoachDefensives and NS.CoachDefensives(d) or {}
        for _, l in ipairs(lines) do
            local n = l:match("^(.-) was ready$")
            if n then return n .. " was ready, not pressed" end
        end
        for _, l in ipairs(lines) do
            local n = l:match("^(.-): pressed too late$")
            if n then return n .. " was pressed too late" end
        end
        -- the death's own list of personal defensives ready when it came
        -- (the cause list's "a defensive was ready", MM_Analysis)
        if d.availChecked then
            local MMn = NS.MM
            local av = MMn and MMn.PressableNames and MMn.PressableNames(d.avail) or d.avail
            if type(av) == "table" and av[1] then return tostring(av[1]) .. " was ready, not pressed" end
        end
        local any, allDown = false, true
        for _, t in ipairs(NS.CoachResolveTools and NS.CoachResolveTools(d) or {}) do
            if not t.external then
                any = true
                if t.ready ~= false then allDown = false end
            end
        end
        if any and allDown then return "No defensive was ready" end
        return ""
    end
    local W = CONTENT_W - 2 * INSET
    local COLS = { 0, 0.10, 0.19, 0.48, 0.61 }
    local function cell(text, k, yy, colour, size)
        local fs = DD.Label(size or 13)
        fs:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + math.floor(W * COLS[k]), yy)
        fs:SetWidth(math.floor(W * ((COLS[k + 1] or 1) - COLS[k])) - 8)
        if fs.SetWordWrap then fs:SetWordWrap(false) end
        fs:SetText(T.hex(colour or T.text, text))
        return fs
    end
    -- each header starts where its column's values do (the icon, for
    -- WHAT KILLED YOU)
    local function Heads(yy, lived)
        local hs = {}
        hs[1] = cell("PULL", 1, yy, T.muted, 12); hs[2] = cell("WHEN", 2, yy, T.muted, 12)
        hs[3] = cell("WHAT KILLED YOU", 3, yy, T.muted, 12)
        hs[4] = cell("TELEGRAPHED", 4, yy, T.muted, 12)
        if lived then hs[5] = cell("COULD YOU HAVE LIVED?", 5, yy, T.muted, 12) end
        if UI.ddDrawn then UI.ddDrawn.killHeads = hs end
        return yy - 22
    end
    -- a row as DDStay draws it (owner's review of cd1916b): the ability's
    -- icon, its name beside it and the source on the line under the name,
    -- left-aligned with it; the one-line cells level with the middle
    local KILL_ICON = 24
    local function DeathRow(yy, e, lived, into)
        local d = e.d
        local nm, src = Cause(d)
        local dim = not lived
        -- A TOP-PLAYER MOMENT WITHIN 15 S BEFORE THE DEATH (owner's Sunday
        -- review, item 6), judged on the death's own pull (NS.CoachDeathMoment):
        -- "Obsidian Scales was ready, not pressed \194\183 top players press it
        -- at 3:34", the moment on its own line under the verdict (the column
        -- holds one of them)
        local lv = lived and Lived(d) or nil
        local momentTxt
        if lived and NS.CoachDeathMoment then
            local okM, mo = pcall(NS.CoachDeathMoment, d)
            if okM and type(mo) == "table" then
                local at = SDClock(mo.t)
                momentTxt = (lv ~= "" and lv:sub(1, #mo.name) == mo.name) and ("top players press it at " .. at)
                    or ("top players press " .. mo.name .. " at " .. at)
                if lv == "" then momentTxt = momentTxt:sub(1, 1):upper() .. momentTxt:sub(2) end
            end
        end
        -- every row one height, a source under the name or not (owner's
        -- Sunday review, item 9)
        local H = 44
        local one = yy - math.floor(H / 2) + 7          -- a one-line cell, centred on the row
        cell("Pull " .. e.pull, 1, one, T.text2)
        cell(SDClock(e.t), 2, one, dim and T.muted or T.coral)
        local cx = INSET + math.floor(W * COLS[3])
        local ic = DD.Take("sdKillIcon", function() return T.Fill(content, T.text, 1, "ARTWORK") end)
        local tex = d.icon or (d.causeID and NS.SpellTexture and NS.SpellTexture(d.causeID))
            or HitIcon(nil, nm) or 134400
        ic:SetTexture(tex)
        ic:SetVertexColor(1, 1, 1, 1)
        ic:SetSize(KILL_ICON, KILL_ICON)
        ic:SetPoint("TOPLEFT", content, "TOPLEFT", cx, yy - math.floor((H - KILL_ICON) / 2))
        local nx = cx + KILL_ICON + 10
        local nw = math.floor(W * (COLS[4] - COLS[3])) - KILL_ICON - 10 - 8
        local nameY = src and (yy - math.floor(H / 2) + 16) or one
        local nf = DD.Label(13)
        nf:SetPoint("TOPLEFT", content, "TOPLEFT", nx, nameY)
        nf:SetWidth(nw)
        if nf.SetWordWrap then nf:SetWordWrap(false) end
        nf:SetText(T.hex(dim and T.text2 or T.text, nm))
        local sf
        if src then
            sf = DD.Label(12)
            sf:SetPoint("TOPLEFT", content, "TOPLEFT", nx, nameY - 18)
            sf:SetWidth(nw)
            if sf.SetWordWrap then sf:SetWordWrap(false) end
            sf:SetText(T.hex(T.muted, src))
        end
        local tg = Telegraphed(d)
        cell(tg, 4, one, T.text2)
        local lvFs, mFs
        if lived then
            local tone = (lv ~= "" and lv ~= "No defensive was ready") and T.gold or T.text2
            if momentTxt and lv ~= "" then
                local y1 = yy - math.floor(H / 2) + 16
                lvFs = cell(lv, 5, y1, tone)
                mFs = cell(momentTxt, 5, y1 - 18, T.text2, 12)
            elseif momentTxt then
                lvFs = cell(momentTxt, 5, one, T.text2)
            else
                lvFs = cell(lv, 5, one, tone)
            end
        end
        local full = lv
        if momentTxt then full = (lv ~= "") and (lv .. " \194\183 " .. momentTxt) or momentTxt end
        into[#into + 1] = { pull = e.pull, t = e.t, cause = nm, src = src, telegraphed = tg, lived = full,
            livedFs = lvFs, momentFs = mFs, icon = tex, iconX = cx, nameX = nx, srcX = sf and nx or nil, nameFs = nf, srcFs = sf }
        return yy - H
    end

    -- ---- 1. WHAT KILLED YOU BEFORE THE PULL WAS LOST? ----
    do
        y = DD.Settle(y)   -- an open fold above: its card first (DD.Settle)
        local top = y
        local chip, tone
        if nC > 0 then chip, tone = string.format("%d to fix", nC), "amber"
        else chip, tone = "On track", "green" end
        y = DD.Section(y, 1, UI.DD_Q.killed, { chip = chip, tone = tone, help = { UI.DD_Q.killed,
            "A death counts when it came before the pull was lost: that's the one that cost the pull. Deaths after it are folded below.",
            "Telegraphed: the game marks the ability as one you can see coming.",
            "Could you have lived: what your defensives were doing when you died, from what the game saved. Empty when it didn't say." } })
        local answer
        if #countedList == 0 then
            answer = (dN > 0) and "No death came before the pull was lost." or "No deaths on this boss."
        else
            local by, topN, topName = {}, 0, nil
            for _, e in ipairs(countedList) do
                local nm = Cause(e.d)
                by[nm] = (by[nm] or 0) + 1
                if by[nm] > topN then topN, topName = by[nm], nm end
            end
            local nCauses = 0
            for _ in pairs(by) do nCauses = nCauses + 1 end
            if #countedList == 1 then
                answer = string.format("1 death, to %s.", topName)
            elseif nCauses == #countedList then
                answer = string.format("%d deaths, each from a different ability.", #countedList)
            elseif nCauses == 1 then
                answer = string.format("%d deaths, %s to %s.", #countedList, (#countedList == 2) and "both" or "all", topName)
            else
                answer = string.format("%d deaths; %s killed you %d times.", #countedList, topName, topN)
            end
            local ready = 0
            for _, e in ipairs(countedList) do
                if Lived(e.d):find("was ready, not pressed", 1, true) then ready = ready + 1 end
            end
            if ready == #countedList then
                answer = answer .. ((#countedList == 1) and " A defensive was ready and you didn't press it."
                    or " Each time a defensive was ready and you didn't press it.")
            elseif ready > 0 then
                answer = answer .. string.format(" %s a defensive was ready and you didn't press it.",
                    (ready == 1) and "Once" or (ready .. " times"))
            end
        end
        y = DD.Answer(y, answer)
        dd.counted = {}
        if #countedList > 0 then
            y = Heads(y, true)
            for _, e in ipairs(countedList) do y = DeathRow(y, e, true, dd.counted) end
        end
        y = DD.Close(top, y)
        -- the deaths after the pull was lost, folded
        if #lostList > 0 then
            local by, order = {}, {}
            for _, e in ipairs(lostList) do
                local nm = Cause(e.d)
                if IsMelee(nm) then nm = tostring(e.d.cause or nm) end
                if not by[nm] then by[nm] = 0; order[#order + 1] = nm end
                by[nm] = by[nm] + 1
            end
            table.sort(order, function(a, b) if by[a] ~= by[b] then return by[a] > by[b] end return a < b end)
            local parts, named = {}, 0
            for i = 1, math.min(SD_LOST_NAMES, #order) do
                parts[#parts + 1] = order[i] .. " " .. by[order[i]]
                named = named + by[order[i]]
            end
            local summary = table.concat(parts, ", ")
            if #lostList > named then summary = summary .. string.format(" and %d more", #lostList - named) end
            summary = summary .. ". Not where your fix is."
            local open
            open, y = DD.Fold(y, "dd.stay.lost", "Deaths after the pull was lost", #lostList, summary)
            dd.lost = {}
            if open then
                y = Heads(y, false)
                for _, e in ipairs(lostList) do y = DeathRow(y, e, false, dd.lost) end
                y = y - T.gap
            end
        end
    end

    -- ---- 2. YOUR LAST DEATH THAT COUNTED: COULD YOU HAVE LIVED? ----
    local okC, st = pcall(NS.CoachSurvival)
    st = (okC and type(st) == "table") and st or {}
    local last = st.last
    do
        y = DD.Settle(y)   -- an open fold above: its card first (DD.Settle)
        local top = y
        y = DD.Section(y, 2, UI.DD_Q.lastDeath, { help = { UI.DD_Q.lastDeath,
            "Every hit the game saved before the death, oldest first. The bar is your health when each one landed; the last is the killing blow.",
            "Your defensives: what each was doing, from the death's own snapshot and what you pressed in the 10 s before." } })
        if not last then
            y = DD.Answer(y, "No death that counted on this boss.")
        else
            local d = last.d
            dd.lastDeath = d
            local hits = NS.CoachDeathHits and NS.CoachDeathHits(d) or {}
            -- its pull: the one that holds it
            local pullN
            for i, q in ipairs(pulls) do
                for _, x in ipairs(type(q.deaths) == "table" and q.deaths or {}) do if x == d then pullN = i end end
            end
            if not pullN and last.ago then pullN = #pulls - last.ago + 1 end
            local took, span = 0, nil
            for _, h in ipairs(hits) do
                took = took + (tonumber(h.amt) or 0)
                if h.before and (not span or h.before > span) then span = h.before end
            end
            local fmt = (MM and MM.FormatNum) or function(n) return tostring(math.floor(n)) end
            local a = string.format("%s on pull %s, at %s.", tostring(last.shown or last.cause or "Cause not saved"),
                tostring(pullN or "?"), SDClock(last.t))
            if took > 0 then
                a = a .. string.format(" You took %s in the last %s", fmt(took),
                    span and string.format("%.1f s", span) or (NS.Plural(#hits, "hit")))
                local lines = NS.CoachDefensives and NS.CoachDefensives(d) or {}
                if lines[1] == "No defensive pressed in the 10 seconds before" then
                    a = a .. " and pressed no defensive."
                else
                    a = a .. "."
                end
            end
            y = DD.Answer(y, a)
            -- the hits on the left, your defensives on the right
            local SIDE = 340   -- 300, plus room for the defensives' icons (Dec 27 evening)
            local LW = W - SIDE - 20
            -- bars: each hit's health as a share of max health, the number
            -- Focus draws too (NS.HitHealthShare)
            local bars = false
            for _, h in ipairs(hits) do bars = bars or h.share ~= nil end
            -- THE LAST 5, THEN "SHOW 5 MORE" (owner, Dec 27 evening): the
            -- five nearest the death, oldest first, the killing blow last;
            -- each click shows five earlier ones. A new death starts at 5.
            local HITS_STEP = 5
            if UI.ddHitsFor ~= d then UI.ddHitsFor, UI.ddHitsN = d, HITS_STEP end
            local nShow = math.min(#hits, UI.ddHitsN or HITS_STEP)
            local first = #hits - nShow + 1
            local head = DD.Label(12, "semibold")
            head:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y)
            head:SetWidth(LW)
            head:SetText(T.hex(T.muted, string.format("THE LAST %d %s", nShow, (nShow == 1) and "HIT" or "HITS")
                .. (bars and "  \194\183  BAR: YOUR HEALTH WHEN IT LANDED" or "")))
            local dh = DD.Label(12, "semibold")
            dh:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + LW + 20, y)
            dh:SetWidth(SIDE)
            dh:SetText(T.hex(T.muted, "YOUR DEFENSIVES"))
            y = y - 22
            local yL, yR = y, y
            dd.hits = {}
            for i = first, #hits do
                local h = hits[i]
                local kill = (i == #hits)
                local ic = DD.Take("sdIcon", function() return T.Fill(content, T.text, 1, "ARTWORK") end)
                local tex = h.icon or (h.sid and NS.SpellTexture and NS.SpellTexture(h.sid)) or HitIcon(nil, h.name) or 134400
                ic:SetTexture(tex)
                ic:SetVertexColor(1, 1, 1, 1)
                ic:SetSize(28, 28)
                ic:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, yL)
                local nmL = DD.Label(14, "medium")
                nmL:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + 38, yL)
                nmL:SetWidth(220)
                if nmL.SetWordWrap then nmL:SetWordWrap(false) end
                nmL:SetText(T.hex(T.text, tostring(h.name)))
                local sub = DD.Label(12)
                sub:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + 38, yL - 17)
                sub:SetWidth(220)
                if sub.SetWordWrap then sub:SetWordWrap(false) end
                sub:SetText(T.hex(T.text2, h.ago or "") .. T.hex(T.muted, (h.src and h.src ~= "")
                    and (((h.ago and "  \194\183  ") or "") .. h.src) or ""))
                local amt = DD.Label(14, "semibold")
                amt:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + 262, yL)
                amt:SetWidth(70)
                amt:SetText(T.hex(kill and T.coral or T.text, h.amt and fmt(h.amt) or ""))
                if h.share then
                    local bx, bw = INSET + 340, LW - 340
                    local tr = DD.Take("sdTrack", function() return T.Fill(content, T.look.barEmpty, 1, "ARTWORK") end)
                    tr:SetColorTexture(T.look.barEmpty[1], T.look.barEmpty[2], T.look.barEmpty[3], 1)
                    tr:SetPoint("TOPLEFT", content, "TOPLEFT", bx, yL - 8)
                    tr:SetSize(bw, 10)
                    local c = kill and T.coral or T.look.health
                    local fl = DD.Take("sdFill", function() return T.Fill(content, T.look.health, 1, "OVERLAY") end)
                    fl:SetColorTexture(c[1], c[2], c[3], 1)
                    fl.hindsightGreen = (not kill) and "health" or nil   -- health, as Focus draws it
                    fl:SetPoint("TOPLEFT", content, "TOPLEFT", bx, yL - 8)
                    fl:SetSize(math.max(2, math.floor(bw * h.share + 0.5)), 10)
                end
                dd.hits[#dd.hits + 1] = { name = h.name, ago = h.ago, src = h.src, amt = h.amt, hp = h.hp,
                    share = h.share, icon = tex }
                yL = yL - 40
            end
            dd.hitsTotal, dd.hitsMore = #hits, nil
            if nShow < #hits then
                local label = string.format("Show %d more", math.min(HITS_STEP, #hits - nShow))
                DD.Button(label, INSET, yL - 2, function()
                    UI.ddHitsN = nShow + HITS_STEP
                    if NS.Refresh then NS.Refresh() end
                end)
                dd.hitsMore = label
                yL = yL - 34
            end
            -- your defensives at death: the 1.10.4 table's rows, personal
            -- first, then group tools, each with its state and kind
            local function isGrp(t)
                if t.external ~= nil then return t.external and true or false end
                if t.sid and MM and MM.IsExternalDefensive and MM.IsExternalDefensive(t.sid) then return true end
                return (MM and MM.IsExternalDefensiveByName and MM.IsExternalDefensiveByName(t.name)) and true or false
            end
            local function grpKind(t)
                if not isGrp(t) then return nil end
                return (t.sid and MM and MM.ExternalKind and MM.ExternalKind(t.sid))
                    or (MM and MM.ExternalKindByName and MM.ExternalKindByName(t.name)) or "raid"
            end
            local resolved = (NS.CoachResolveTools and NS.CoachResolveTools(d)) or d.tools or {}
            local personal, grp = {}, {}
            for _, t in ipairs(resolved) do
                if isGrp(t) then grp[#grp + 1] = t else personal[#personal + 1] = t end
            end
            for _, t in ipairs(grp) do personal[#personal + 1] = t end
            -- a row that says "can't tell" says nothing (owner, Dec 22)
            local known = {}
            for _, t in ipairs(personal) do if not t.unknown then known[#known + 1] = t end end
            -- what you pressed, from the pull's own casts (Focus's lines)
            local pressedAs = {}
            local lines = NS.CoachDefensives and NS.CoachDefensives(d) or {}
            for _, l in ipairs(lines) do
                local n, rest = l:match("^(.-): (.+)$")
                if n then pressedAs[n] = rest end
            end
            local function SideLine(text, colour, size)
                local fs = DD.Label(size or 13)
                fs:SetPoint("TOPLEFT", content, "TOPLEFT", INSET + LW + 20, yR)
                fs:SetWidth(SIDE)
                fs:SetText(T.hex(colour or T.text2, text))
                yR = yR - math.max(18, math.ceil(fs:GetStringHeight() or 0)) - 4
                return fs
            end
            dd.defs = {}
            local MAXDEF = 6
            -- a defensive's icon, from the death's own snapshot (as Focus finds it)
            local function iconOfDef(name)
                for _, src in ipairs({ d.tools, d.pressed }) do
                    for _, x in ipairs(type(src) == "table" and src or {}) do
                        if x.name == name then
                            local ic = x.icon or (x.sid and NS.SpellTexture and NS.SpellTexture(x.sid))
                            if ic then return ic end
                        end
                    end
                end
            end
            if #personal > 0 and #known == 0 then
                SideLine("Hindsight couldn't read your defensives for this death.", T.muted)
            elseif #resolved == 0 and tonumber(d.toolsRegistered or (last.d and last.d.toolsRegistered)) == 0 then
                SideLine("No defensives tracked, so nothing could be checked.", T.muted)
            elseif #known == 0 and lines[1] == "No defensive pressed in the 10 seconds before" then
                SideLine("No defensive in the last 10 s", T.text)
            end
            local ready, readyShown, readyRaid, readyAlly = 0, 0, 0, 0
            for i, t in ipairs(known) do
                local state, detail = nil, {}
                if t.missing then state = "not in bags"
                elseif t.active then state = "active at death"
                elseif pressedAs[tostring(t.name)] then state = pressedAs[tostring(t.name)]
                elseif t.ready then state = "ready"
                else
                    state = "on cooldown"
                    detail[#detail + 1] = string.format("%d:%02d left", math.floor((t.remain or 0) / 60), (t.remain or 0) % 60)
                end
                local gk = grpKind(t)
                if gk then detail[#detail + 1] = (gk == "ally") and "external" or "raid cooldown" end
                if t.ready and not t.missing then
                    if gk == "ally" then readyAlly = readyAlly + 1
                    elseif gk then readyRaid = readyRaid + 1
                    else
                        ready = ready + 1
                        if i <= MAXDEF then readyShown = readyShown + 1 end
                    end
                end
                if i <= MAXDEF then
                    -- FOCUS'S WORDING, WITH ITS ICON (owner, Dec 27 evening):
                    -- "Was ready", each state with a capital, the spell's
                    -- icon (a shield when the death saved none) on the left
                    if state == "ready" then state = "Was ready"
                    else state = state:sub(1, 1):upper() .. state:sub(2) end
                    local DX = INSET + LW + 20
                    local tex = t.icon or (t.sid and NS.SpellTexture and NS.SpellTexture(t.sid)) or iconOfDef(t.name)
                    if tex then
                        local ic = DD.Take("sdDefIcon", function() return T.Fill(content, T.text, 1, "ARTWORK") end)
                        ic:SetTexture(tex)
                        ic:SetVertexColor(1, 1, 1, 1)
                        ic:SetSize(28, 28)
                        ic:SetPoint("TOPLEFT", content, "TOPLEFT", DX, yR - 4)
                        ic.hindsightDefIcon = tostring(t.name)
                    else
                        local sh = DD.Take("sdDefShield", function()
                            local a = T.Art(content, "shield", "ARTWORK")
                            a:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1)
                            return a
                        end)
                        sh:SetSize(20, 20)
                        sh:SetPoint("TOPLEFT", content, "TOPLEFT", DX + 4, yR - 8)
                        sh.hindsightDefIcon = tostring(t.name)
                    end
                    local nm = DD.Label(14, "medium")
                    nm:SetPoint("TOPLEFT", content, "TOPLEFT", DX + 38, yR)
                    nm:SetWidth(SIDE - 38)
                    nm:SetText(T.hex(T.text, tostring(t.name or "?")))
                    local st = DD.Label(13)
                    st:SetPoint("TOPLEFT", content, "TOPLEFT", DX + 38, yR - 18)
                    st:SetWidth(SIDE - 38)
                    st:SetText(T.hex((t.ready and not gk) and T.text or T.text2, state))
                    if #detail > 0 then
                        local dt = DD.Label(13)
                        dt:SetPoint("TOPLEFT", content, "TOPLEFT", DX + 38 + 110, yR - 18)
                        dt:SetWidth(SIDE - 38 - 110)
                        dt:SetText(T.hex(T.muted, table.concat(detail, "  \194\183  ")))
                    end
                    dd.defs[#dd.defs + 1] = { name = t.name, what = state, detail = table.concat(detail, " \194\183 "), y = yR,
                        icon = tex, shield = not tex }
                    yR = yR - 44
                end
            end
            -- the owner's sentence: what was ready, by kind; the call is yours
            local parts = {}
            if ready > 0 then
                parts[#parts + 1] = string.format("%d personal %s ready when you died%s. Whether %s this damage is your call.",
                    ready, ready == 1 and "defensive was" or "defensives were",
                    (ready > readyShown) and string.format(" (%d listed above)", readyShown) or "",
                    ready == 1 and "it fits" or "they fit")
            end
            if readyRaid + readyAlly > 0 then
                local clauses = {}
                if readyRaid > 0 then clauses[#clauses + 1] = string.format("%d raid %s", readyRaid, readyRaid == 1 and "cooldown" or "cooldowns") end
                if readyAlly > 0 then clauses[#clauses + 1] = string.format("%d %s", readyAlly, readyAlly == 1 and "external" or "externals") end
                parts[#parts + 1] = string.format("%s %s %s: a call for the group, not just you.", table.concat(clauses, " and "),
                    (readyRaid + readyAlly == 1) and "was" or "were", (ready > 0) and "also ready" or "ready when you died")
            end
            if #parts > 0 then
                dd.defSentence = table.concat(parts, " ")
                SideLine(dd.defSentence, T.text2, 12)
            end
            y = math.min(yL, yR) - 4
            -- what you cast in your last 10 seconds (1.10.0, ruling 003), from
            -- the same pull on the recorder's clock: a fact, never a cause.
            -- The cast data is the last pull's, so said for its deaths only.
            local onLast = false
            for _, x in ipairs(s.lastPullDeaths or {}) do if x == d then onLast = true end end
            local sel10 = NS.SelectedEncounter and NS.SelectedEncounter()
            local pull10 = sel10 and NS.PullFor and NS.PullFor(sel10.id)
            if onLast and not (pull10 and pull10.kind == "key") then
                local r10 = NS.LastSeconds and NS.LastSeconds(pull10, d, s.lastPullTs)
                local y0 = y
                if r10 then
                    y = DD.Line(y, NS.LastSecondsText(r10), T.text2)
                    dd.last10 = { text = NS.LastSecondsText(r10), h = y0 - y }
                    if r10.hidden > 0 then
                        y = DD.Line(y, string.format("The game hid %d %s in these 10 seconds.", r10.hidden,
                            r10.hidden == 1 and "cast" or "casts"), T.muted)
                    end
                else
                    y = DD.Line(y, "I don't know what you cast before this death.", T.muted)
                end
            end
        end
        y = DD.Close(top, y)
    end

    -- ---- 3. WHEN DO TOP PLAYERS DEFEND ON THIS BOSS? ----
    do
        y = DD.Settle(y)   -- an open fold above: its card first (DD.Settle)
        local top = y
        local p = NS.SelectedPull and NS.SelectedPull() or nil
        local okM, dm = pcall(NS.CoachDefendMoments or function() end, p)
        dm = okM and dm or nil
        y = DD.Section(y, 3, UI.DD_Q.defend, { help = { UI.DD_Q.defend,
            "Blue marks: when top players press your main defensive on this boss, on its own difficulty: every moment inside your longest pull here.",
            "Coral dots: your deaths that counted, with what killed you and when." } })
        local reach = (dm and dm.reach) or (NS.LongestPullOnBoss and NS.LongestPullOnBoss(p)) or nil
        if not dm then
            y = DD.Answer(y, "Top players' defensive timing isn't in the data for this boss yet.")
        else
            local times = {}
            for _, m in ipairs(dm.moments) do times[#times + 1] = SDClock(m.t) end
            local list = (#times <= 1) and (times[1] or "") or (table.concat(times, ", ", 1, #times - 1) .. " and " .. times[#times])
            local a = string.format("They press %s at %s.", dm.name, list)
            -- the pull's own presses: a spell it doesn't list wasn't pressed
            local n
            if type(p) == "table" and type(p.counts) == "table" then
                n = tonumber(p.counts[dm.sid] or p.counts[tostring(dm.sid)]) or 0
            end
            if n == 0 then a = a .. " You didn't press it last pull."
            elseif n then a = a .. string.format(" You pressed it %s last pull.", NS.Plural(n, "time")) end
            -- when Focus says it, Focus's sentence: one coach, one fact. It
            -- names every moment the strip below shows, not only Focus's
            -- first two (owner's review of cd1916b: "at 1:43, 2:11 and 3:34")
            local okU, u = pcall(NS.CoachDefensiveUses or function() end)
            if okU and type(u) == "table" and tonumber(u.sid) == tonumber(dm.sid) and u.line and NS.CoachRichText then
                a = string.format("Top players press %s at %s on this boss. You didn't press it.",
                    tostring(u.name or dm.name), list)
            end
            y = DD.Answer(y, a)
            dd.moments = times
        end
        if reach and reach > 0 then
            -- THE LANE NAMES ON ONE LINE, LEFT-ALIGNED (owner's review of
            -- cd1916b): the label column is as wide as its longest name
            local labels = { "Your deaths that counted" }
            if dm then labels[2] = "Top players' " .. dm.name end
            local LW = 160
            for _, s in ipairs(labels) do LW = math.max(LW, T.SafeWidth(s, 12) + 4) end
            local X0 = INSET + LW + 10
            local SW = W - LW - 10
            local function X(t) return X0 + math.floor(SW * math.max(0, math.min(1, (tonumber(t) or 0) / reach)) + 0.5) end
            dd.laneLabels = {}
            local function lane(yy, label)
                local lb = DD.Label(12)
                lb:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, yy)
                lb:SetWidth(LW)
                if lb.SetWordWrap then lb:SetWordWrap(false) end
                lb:SetText(T.hex(T.text2, label))
                dd.laneLabels[#dd.laneLabels + 1] = { text = label, w = LW, fs = lb }
                local tr = DD.Take("sdLane", function() return T.Fill(content, T.look.barEmpty, 1, "ARTWORK") end)
                tr:SetColorTexture(T.look.barEmpty[1], T.look.barEmpty[2], T.look.barEmpty[3], 1)
                tr:SetPoint("TOPLEFT", content, "TOPLEFT", X0, yy - 6)
                tr:SetSize(SW, 2)
            end
            if dm then
                lane(y, "Top players' " .. dm.name)
                for _, m in ipairs(dm.moments) do
                    local mk = DD.Take("sdMoment", function() return T.Fill(content, T.info, 1, "OVERLAY") end)
                    mk:SetColorTexture(T.info[1], T.info[2], T.info[3], 1)
                    mk:SetPoint("TOPLEFT", content, "TOPLEFT", X(m.t) - 2, y)
                    mk:SetSize(4, 14)
                    local lb = DD.Label(12)
                    lb:SetPoint("TOPLEFT", content, "TOPLEFT", X(m.t) - 18, y - 16)
                    lb:SetWidth(40)
                    lb:SetText(T.hex(T.info, SDClock(m.t)))
                end
                y = y - 40
            end
            lane(y, "Your deaths that counted")
            dd.deathMarks, dd.deathMarkBoxes = {}, {}
            local byTime = {}
            for _, e in ipairs(countedList) do byTime[#byTime + 1] = e end
            table.sort(byTime, function(a, b) return a.t < b.t end)
            for i, e in ipairs(byTime) do
                local dot = DD.Take("sdDeath", function() return T.Fill(content, T.coral, 1, "OVERLAY") end)
                dot:SetColorTexture(T.coral[1], T.coral[2], T.coral[3], 1)
                dot:SetPoint("TOPLEFT", content, "TOPLEFT", X(e.t) - 4, y - 2)
                dot:SetSize(8, 8)
                -- melee with its source (owner's Sunday review, item 7):
                -- "Melee (Blightscale Viper) 1:51"
                local nm0, src0 = Cause(e.d)
                local isMelee = NS.MM and NS.MM.MeleeAttacker and NS.MM.MeleeAttacker(e.d)
                local text = ((isMelee and src0) and (nm0 .. " (" .. src0 .. ")") or nm0) .. " " .. SDClock(e.t)
                local lb = DD.Label(12)
                -- two rows of names, so neighbours don't overlap. A name that
                -- would run past the strip's right end ends there instead,
                -- right-aligned (owner's Sunday review, item 8: "Dread Roar
                -- 4..." was cut off), on its row above the axis's "longest"
                local tw = T.SafeWidth(text, 12)
                local lx, LBW = X(e.t) - 40, math.max(150, math.ceil(tw) + 4)
                local right = lx + tw > X0 + SW
                if right then lx = X0 + SW - LBW end
                local ly = y - 14 - ((i % 2 == 0) and 15 or 0)
                lb:SetPoint("TOPLEFT", content, "TOPLEFT", lx, ly)
                lb:SetWidth(LBW)
                if lb.SetJustifyH then lb:SetJustifyH(right and "RIGHT" or "LEFT") end
                lb:SetText(T.hex(T.text2, text))
                dd.deathMarks[#dd.deathMarks + 1] = text
                dd.deathMarkBoxes[#dd.deathMarkBoxes + 1] = { x = lx, y = ly, w = LBW, right = right, text = text,
                    stripEnd = X0 + SW }
            end
            y = y - 50
            -- (no third lane: the owner's review of cd1916b dropped "Top
            -- players' defensives" here; the lane above says it. It stays on
            -- Casting's cooldown timeline)
            -- the axis: every minute, then the longest pull
            local t = 0
            while t < reach - 20 do
                local ax = DD.Label(12)
                ax:SetPoint("TOPLEFT", content, "TOPLEFT", X(t) - 12, y)
                ax:SetWidth(40)
                ax:SetText(T.hex(T.muted, SDClock(t)))
                t = t + 60
            end
            local ae = DD.Label(12)
            ae:SetPoint("TOPLEFT", content, "TOPLEFT", X0 + SW - 110, y)
            ae:SetWidth(110)
            if ae.SetJustifyH then ae:SetJustifyH("RIGHT") end
            ae:SetText(T.hex(T.muted, "longest " .. SDClock(reach)))
            dd.reach = reach
            y = y - 22
        end
        y = DD.Close(top, y)
        -- what hit you most, last pull: folded
        y = WhatHitYou(y, function(title, count, detail, open, fy)
            if UI.ddDrawn then
                UI.ddDrawn.folds[#UI.ddDrawn.folds + 1] = { key = "surv.hityou", title = title, count = count,
                    summary = detail, open = open, y = fy, section = 3 }
            end
        end)
    end
    return y
end

UI.draws.SURVIVAL = DrawStayDeep
