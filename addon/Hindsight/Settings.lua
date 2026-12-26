-- Hindsight Settings.lua
--
-- The defensive picker. MythicMirror's own config frame did not come
-- across in the merge, which left no way to register defensives - and
-- without that list the defensives-at-death panel has nothing to show.
--
-- Everything trackable is listed and clicked, rather than typed or
-- shift-clicked: name parsing could not resolve every ability, and
-- shift-click capture depends on an edit box holding focus, which it
-- does not reliably do.

local ADDON_NAME, NS = ...
local T = NS.T

local function MM() return NS.MM end

local Call = NS.Call   -- shared helper, defined in Theme.lua

local ROWS = 13
local f = CreateFrame("Frame", "HindsightSettings", UIParent)
f:SetSize(360, 440)
f:SetPoint("CENTER", 260, 0)
f:SetMovable(true)
f:EnableMouse(true)
f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", function(s) s:StartMoving() end)
f:SetScript("OnDragStop", function(s) s:StopMovingOrSizing() end)
-- DIALOG, not FULLSCREEN_DIALOG: a settings panel of ours has no
-- business floating above the game's own dialogs.
f:SetFrameStrata("DIALOG")
f:SetFrameLevel(120)
f:Hide()
tinsert(UISpecialFrames, "HindsightSettings")

local bg = T.Fill(f, T.bg, 0.96)
bg:SetAllPoints()
T.Border(f, T.border, 0.6)
T.Corners(f, T.border, 10, 1)    -- same mark as the main frame

local title = T.Label(f, T.type.title, T.text, "GameFontNormalLarge")
title:SetPoint("TOPLEFT", 16, -14)
title:SetText("TRACKED DEFENSIVES")

local hint = T.Label(f, T.type.label, T.muted)
hint:SetPoint("TOPLEFT", 16, -36)
hint:SetWidth(320)
hint:SetJustifyH("LEFT")
hint:SetText("Deaths record which of these were off cooldown. "
    .. "Add your health potion as well as your Healthstone - separate cooldowns.")

local close = T.Button(f, 22, 22, "x")
close:SetPoint("TOPRIGHT", -8, -8)
close:SetScript("OnClick", function() f:Hide() end)

-- ============================================================
-- Candidates
-- ============================================================

local function Tracked(kind, id)
    local c = MythicMirrorCharDB
    if not c then return false end
    local list = (kind == "item") and c.defItems or c.defensives
    for _, v in ipairs(list or {}) do
        if v == id then return true end
    end
    return false
end

local function BagCandidates()
    local out, seen = {}, {}
    if not (C_Container and C_Container.GetContainerNumSlots) then return out end
    for bag = 0, 5 do
        local slots = Call(C_Container.GetContainerNumSlots, bag) or 0
        for slot = 1, slots do
            local id = Call(C_Container.GetContainerItemID, bag, slot)
            if id and not seen[id] then
                -- classID, not English names: substring matching left the
                -- list permanently empty on non-enUS clients
                local getInstant = (C_Item and C_Item.GetItemInfoInstant)
                    or GetItemInfoInstant
                local _, _, _, _, _, classID = Call(getInstant, id)
                local name = Call(C_Item and C_Item.GetItemInfo, id)
                if name and classID == 0 then
                    -- usability is checked in a second pass below - the
                    -- first version of this filter dropped EVERYTHING
                    -- ("none found") when GetItemSpell itself was
                    -- unavailable, hiding the user's own potions
                    local sName = Call(C_Item and C_Item.GetItemSpell, id)
                        or Call(GetItemSpell, id)
                    seen[id] = true
                    out[#out + 1] = { kind = "item", id = id, name = name,
                        hasUse = sName ~= nil,
                        icon = Call(C_Item and C_Item.GetItemIconByID, id) or 134400 }
                end
            end
        end
    end
    -- Fail-open filtering: only cut items without a use effect when the
    -- API demonstrably works (at least one item DID resolve a use spell).
    -- If nothing resolved, the API is the problem, not the items - keep
    -- the whole list rather than show "none found" over a bag of potions.
    local anyUse = false
    for _, e in ipairs(out) do
        if e.hasUse then anyUse = true break end
    end
    if anyUse then
        local kept = {}
        for _, e in ipairs(out) do
            if e.hasUse then kept[#kept + 1] = e end
        end
        out = kept
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

local function SpellCandidates()
    local out, seen = {}, {}
    local c = MythicMirrorCharDB or {}
    local function add(sid)
        if seen[sid] then return end
        seen[sid] = true
        out[#out + 1] = { kind = "spell", id = sid,
            name = Call(C_Spell and C_Spell.GetSpellName, sid) or ("Spell " .. sid),
            icon = (NS.SpellTexture and NS.SpellTexture(sid)) or 134400 }
    end
    for _, sid in ipairs(c.defensives or {}) do add(sid) end
    local presets = MM() and MM().ClassPresetList and MM().ClassPresetList() or {}
    for _, sid in ipairs(presets) do
        -- not one that can't be pressed (GameLists' cantPress)
        local can = not (MM().CanPress and not MM().CanPress(sid))
        local known = can and (Call(IsPlayerSpell, sid) or Call(IsSpellKnown, sid))
        if known then add(sid) end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- ============================================================
-- Rows
-- ============================================================

local rows, entries, offset = {}, {}, 0
local UpdateScrollTrack   -- forward declaration; defined below the rows

local function Refresh()
    for i = 1, ROWS do
        local r, e = rows[i], entries[i + offset]
        if not e then r:Hide()
        else
            r:Show()
            r.entry = e
            if e.header then
                r.icon:Hide() r.check:Hide()
                -- The drawn box is pooled with the row: a header row
                -- reusing a checkbox row would otherwise keep the
                -- square beside its label.
                if r.box then r.box:Hide() r.mark:Hide() end
                r.label:ClearAllPoints()
                r.label:SetPoint("LEFT", 6, 0)
                r.label:SetText(T.hex(T.text, e.name))
                r:EnableMouse(false)
            else
                r:EnableMouse(true)
                r.icon:SetTexture(e.icon) r.icon:Show()
                r.check:Show()
                local on = Tracked(e.kind, e.id)
                -- A drawn box, not "[x]". The timeline's track filters
                -- already draw a 9px square with a filled mark, and two
                -- checkbox styles in one addon means one of them reads
                -- as unfinished - the bracketed one, since it is also
                -- the only place raw punctuation stands in for a
                -- control.
                if not r.box then
                    r.box = T.Fill(r, T.border, 1, "ARTWORK")
                    r.box:SetPoint("LEFT", r.check, "LEFT", 0, 0)
                    r.box:SetSize(9, 9)
                    r.mark = T.Fill(r, T.action, 1, "OVERLAY")   -- 1.10.3 (B): a control, so violet; no green
                    r.mark:SetPoint("LEFT", r.check, "LEFT", 2, 0)
                    r.mark:SetSize(5, 5)
                end
                r.check:SetText("  ")
                r.box:Show()
                r.mark:SetShown(on and true or false)
                r.label:ClearAllPoints()
                r.label:SetPoint("LEFT", 54, 0)
                r.label:SetText(on and e.name or T.hex(T.text2, e.name))
            end
        end
    end
    if UpdateScrollTrack then UpdateScrollTrack() end
end

for i = 1, ROWS do
    local r = CreateFrame("Button", nil, f)
    r:SetSize(328, 25)
    r:SetPoint("TOPLEFT", 16, -70 - (i - 1) * 26)
    r.hl = T.Fill(r, T.text, 0.05, "BACKGROUND")
    r.hl:SetAllPoints() r.hl:Hide()
    r.check = T.Label(r, T.type.body, T.text2)
    r.check:SetPoint("LEFT", 2, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(20, 20)
    r.icon:SetPoint("LEFT", 28, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.label = T.Label(r, T.type.body, T.text)
    r.label:SetWidth(260)
    r:SetScript("OnEnter", function(s) s.hl:Show() end)
    r:SetScript("OnLeave", function(s) s.hl:Hide() end)
    r:SetScript("OnClick", function(s)
        local e = s.entry
        if not e or e.header then return end
        -- The frame is a named global (UISpecialFrames needs that), so
        -- another addon can Show() it before ToggleSettings initialises
        MythicMirrorCharDB = MythicMirrorCharDB or {}
        local c = MythicMirrorCharDB
        c.defensives = c.defensives or {}
        c.defItems = c.defItems or {}
        local list = (e.kind == "item") and c.defItems or c.defensives
        local removed = false
        for idx, v in ipairs(list) do
            if v == e.id then
                table.remove(list, idx)
                removed = true
                if e.kind == "spell" then
                    c.removedByUser = c.removedByUser or {}
                    c.removedByUser[e.id] = true
                end
                break
            end
        end
        if not removed then
            if MM() and MM().AddUnique then MM().AddUnique(list, e.id) end
            if e.kind == "spell" and c.removedByUser then c.removedByUser[e.id] = nil end
        end
        Refresh()
    end)
    r:Hide()
    rows[i] = r
end

f:EnableMouseWheel(true)
f:SetScript("OnMouseWheel", function(_, delta)
    offset = math.min(math.max(0, #entries - ROWS), math.max(0, offset - delta))
    Refresh()
end)

-- A visible affordance that there IS more: a slim track on the right
-- edge with a thumb sized and placed by scroll position. "Scroll for
-- more" in the footer told nobody how much more, or where they were.
local LIST_TOP, LIST_H = 70, ROWS * 26
local track = T.Fill(f, T.border, 0.35)
track:SetSize(4, LIST_H)
track:SetPoint("TOPRIGHT", -8, -LIST_TOP)
local thumb = T.Fill(f, T.violet, 0.9)
thumb:SetWidth(4)
thumb:SetPoint("TOPRIGHT", -8, -LIST_TOP)

function UpdateScrollTrack()   -- assigns the forward-declared local
    local n = #entries
    if n <= ROWS then track:Hide() thumb:Hide() return end
    track:Show() thumb:Show()
    local h = math.max(18, LIST_H * ROWS / n)
    local maxOff = n - ROWS
    local yTop = (LIST_H - h) * (offset / maxOff)
    thumb:SetHeight(h)
    thumb:SetPoint("TOPRIGHT", -8, -(LIST_TOP + yTop))
end

local footer = T.Label(f, T.type.tiny, T.muted)
footer:SetPoint("BOTTOMLEFT", 16, 14)
footer:SetWidth(320)
footer:SetJustifyH("LEFT")
footer:SetText("Scroll for more. Nothing listed? Put the item in your bags, "
    .. "or use /mmdebug def add <name>.")

-- Register with Blizzard's own options panel. For a lot of users that
-- list is where addons live, and an addon absent from it reads as one
-- that has no settings at all.
local function RegisterBlizzCategory()
    if NS._blizzCat then return end
    if not (Settings and Settings.RegisterCanvasLayoutCategory
        and Settings.RegisterAddOnCategory) then return end
    local panel = CreateFrame("Frame")
    panel.name = "Hindsight"

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("Hindsight")

    local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    sub:SetWidth(520)
    sub:SetJustifyH("LEFT")
    sub:SetText("Settings also live in the addon window itself (/hind).")

    -- Real controls. This panel used to render a list of slash commands,
    -- which meant every setting the addon has - auto-open, scale, the
    -- ready-check reminder, the minimap button, combat logging - was
    -- reachable only by typing something the player was never told
    -- about. Someone who opens Interface > AddOns expects switches.
    local y = -70

    local function AddCheck(label, tip, get, set)
        local cb = CreateFrame("CheckButton", nil, panel,
            "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 16, y)
        local t = cb.Text or _G[(cb:GetName() or "") .. "Text"]
        if t then t:SetText(label) end
        cb:SetChecked(get() and true or false)
        cb:SetScript("OnClick", function(b) set(b:GetChecked() and true or false) end)
        if tip and tip ~= "" then
            cb:SetScript("OnEnter", function(b)
                T.TipOwner(b, "ANCHOR_RIGHT")
                GameTooltip:SetText(label, 1, 1, 1)
                GameTooltip:AddLine(tip, 0.8, 0.8, 0.8, true)
                GameTooltip:Show()
            end)
            cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        y = y - 30
        return cb
    end

    -- ONE DEFINITION, RENDERED TWICE.
    --
    -- Three settings were hand-built here, two of which ALSO live in
    -- UI.__settingRows and were maintained separately. Two definitions
    -- of one setting are two settings: their wording drifted apart
    -- already ("stops when you leave" here, "the file grows quickly"
    -- there) and nothing stopped their behaviour drifting next.
    --
    -- So this panel now renders whatever the addon defines. A setting
    -- added to the table appears in both places; a setting added to
    -- only one place is no longer possible.
    --
    -- Not every row is a checkbox. Chat messages has three values, so
    -- anything with more than two options gets a button that steps
    -- through them - the same behaviour the in-window row already has,
    -- rather than a second interaction model to learn.
    -- Through NS.UI, the way UI_Settings itself reaches it. An earlier
    -- draft wrote bare `UI`, which is not a local in this file - it
    -- would have resolved to a nil global, left `rows` empty, and shown
    -- the "not loaded yet" message forever while looking like working
    -- code.
    local rows = (NS.UI and NS.UI.__settingRows) or {}
    if #rows == 0 then
        -- Said, not silent. An empty panel looks like an addon with no
        -- settings, which is the exact impression registering here was
        -- meant to avoid.
        local warn = panel:CreateFontString(nil, "ARTWORK",
            "GameFontHighlightSmall")
        warn:SetPoint("TOPLEFT", 16, y)
        warn:SetText("Settings are not loaded yet. Open /hind once.")
    end

    for _, opt in ipairs(rows) do
        local two = (#(opt.options or {}) == 2)
        if two then
            AddCheck(opt.title, opt.detail,
                function() return opt.get() == opt.options[1] end,
                function(v) opt.set(opt.options[v and 1 or 2]) end)
        else
            local btn = CreateFrame("Button", nil, panel,
                "UIPanelButtonTemplate")
            btn:SetPoint("TOPLEFT", 18, y + 2)
            btn:SetSize(220, 22)
            local function label()
                btn:SetText(opt.title .. ": " .. tostring(opt.get()))
            end
            label()
            btn:SetScript("OnClick", function()
                local cur, nxt = opt.get(), opt.options[1]
                for k, o in ipairs(opt.options) do
                    if o == cur then
                        nxt = opt.options[k + 1] or opt.options[1]
                    end
                end
                opt.set(nxt)
                label()
            end)
            if opt.detail and opt.detail ~= "" then
                btn:SetScript("OnEnter", function(b)
                    T.TipOwner(b, "ANCHOR_RIGHT")
                    GameTooltip:SetText(opt.title, 1, 1, 1)
                    GameTooltip:AddLine(opt.detail, 0.8, 0.8, 0.8, true)
                    GameTooltip:Show()
                end)
                btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
            end
            y = y - 30
        end
    end

    local ok, cat = pcall(Settings.RegisterCanvasLayoutCategory, panel, "Hindsight")
    if ok and cat then
        pcall(Settings.RegisterAddOnCategory, cat)
        NS._blizzCat = cat
    end
end

local regF = CreateFrame("Frame")
regF:RegisterEvent("PLAYER_LOGIN")
regF:SetScript("OnEvent", function() pcall(RegisterBlizzCategory) end)

function NS.ToggleSettings()
    if f:IsShown() then f:Hide() return end
    MythicMirrorCharDB = MythicMirrorCharDB or {}
    MythicMirrorCharDB.defensives = MythicMirrorCharDB.defensives or {}
    MythicMirrorCharDB.defItems = MythicMirrorCharDB.defItems or {}

    entries, offset = {}, 0
    entries[#entries + 1] = { header = true, name = "DEFENSIVE ABILITIES" }
    local spells = SpellCandidates()
    if #spells == 0 then
        entries[#entries + 1] = { header = true, name = "  none detected for this spec" }
    end
    for _, e in ipairs(spells) do entries[#entries + 1] = e end

    entries[#entries + 1] = { header = true, name = "CONSUMABLES IN YOUR BAGS" }
    local bags = BagCandidates()
    if #bags == 0 then
        entries[#entries + 1] = { header = true, name = "  none found" }
    end
    for _, e in ipairs(bags) do entries[#entries + 1] = e end

    Refresh()
    f:Show()
end
