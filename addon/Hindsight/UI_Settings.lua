-- Hindsight UI_Settings.lua
-- The SETTINGS tab: every option as a row of choices, each one a click,
-- then the data's facts and the commands worth knowing. One screen in
-- both views (owner, Dec 20, 2026); Deep dive's tables are gone.
-- Extracted from UI.lua in the 2026-09-05 split; it loads after UI.lua
-- (see the .toc) and before UI_Overview.lua, so UI.coachKit is read when
-- the screen draws, not when this file loads.

local ADDON_NAME, NS = ...
local T = NS.T
local UI = NS.UI

local CONTENT_W = UI.CONTENT_W


-- ---- settings, as a tab ---------------------------------------------
--
-- The options lived behind a gear icon in the header, in a separate
-- window - discoverable only by someone who already suspected it was
-- there, and impossible to reach while reading the panel it configures.
-- The rail has room, so they become a place rather than a popup.
--
-- One definition per setting: its title, its long detail (the Blizzard
-- panel's tooltip, Settings.lua), its choices, and a getter and setter.
-- The tab below draws every choice at once; one click reaches any of them.
local SETTING_ROWS = {
    {
        title = "Chat messages",
        detail = "How much Hindsight says in your chat frame. It used to"
            .. " announce every pull, which on a progression night is"
            .. " hundreds of lines.",
        get = function()
            -- ChatLevel LIVES ON NS.MM, NOT NS.
            --
            -- MM_Core.lua opens with `local NS = ROOT.MM`, so every
            -- function it defines hangs off the MythicMirror table
            -- rather than the addon root the UI files use. `NS.ChatLevel`
            -- from here has always been nil, so this fell through to its
            -- own `or "quiet"` default on every draw: the setting wrote
            -- correctly, the addon's chat verbosity really did change,
            -- and the row went on showing Quiet forever.
            --
            -- Read the stored value directly. It is one field, this is
            -- the only reader outside MM, and reaching across two
            -- namespaces to fetch a string is how the bug got in.
            local lvl = HindsightDB and HindsightDB.chatLevel
            return (lvl == "normal" and "Pull results")
                or (lvl == "verbose" and "Everything")
                or "Quiet"
        end,
        options = { "Quiet", "Pull results", "Everything" },
        set = function(label)
            HindsightDB = HindsightDB or {}
            local lvl = (label == "Quiet" and "quiet")
                or (label == "Pull results" and "normal") or "verbose"
            HindsightDB.chatLevel = lvl
            -- SAYS SO IN CHAT, ALWAYS.
            --
            -- Every other setting on this screen shows its effect
            -- somewhere you can see: the minimap button appears, the
            -- popup stops, logging starts. This one changes how much
            -- the addon talks, which is invisible until the next pull -
            -- so if the click did not register there is no way to tell
            -- that apart from a setting that did nothing visible.
            --
            -- Printed outside the level system on purpose. A
            -- confirmation that respected the level would go silent at
            -- Quiet, which is exactly the setting people pick first.
            if NS.Print then
                NS.Print("chat messages: " .. label)
            elseif DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("Hindsight: chat messages: "
                    .. label)
            end
        end,
    },
    {
        title = "Minimap button",
        detail = "Turn off if you dock Hindsight into Titan, ElvUI,"
            .. " Bazooka or another addon bar - it registers there"
            .. " automatically.",
        get = function()
            return (HindsightDB and HindsightDB.hideMinimap) and "Hidden"
                or "Shown"
        end,
        options = { "Shown", "Hidden" },
        set = function(label)
            local want = (label == "Hidden")
            local now = (HindsightDB and HindsightDB.hideMinimap) and true or false
            if want ~= now and NS.ToggleMinimapButton then
                NS.ToggleMinimapButton()
            end
        end,
    },
    {
        title = "Pull summary popup",
        detail = "The card that appears after a pull. Smart shows it on a kill, on a death, and when you set a new deathless streak.",
        -- FOUR STATES, AND THE DEFAULT IS ONE OF THEM.
        --
        -- The store has had four modes since it was written - all,
        -- smart, wipes, off - and "smart" is the DEFAULT. This screen
        -- offered three and let smart fall through to "Wipes only",
        -- which is false: smart also shows the card on a kill and on a
        -- new deathless streak.
        --
        -- Worse than a wrong label. With no Smart button, the first
        -- click on this row moved every new user off the default
        -- permanently and gave them no way back - the classic "I
        -- changed a setting and now it behaves differently and I cannot
        -- undo it".
        get = function()
            local m = MythicMirrorDB and MythicMirrorDB.settings
                and MythicMirrorDB.settings.popup
            if m == "all" then return "Every pull" end
            if m == "wipes" then return "Wipes only" end
            if m == "off" then return "Never" end
            return "Smart"          -- the stored default
        end,
        options = { "Smart", "Every pull", "Wipes only", "Never" },
        set = function(label)
            if not (MythicMirrorDB and MythicMirrorDB.settings) then return end
            MythicMirrorDB.settings.popup =
                (label == "Every pull" and "all")
                or (label == "Wipes only" and "wipes")
                or (label == "Never" and "off")
                or "smart"
        end,
    },
    {
        title = "Automatic combat logging",
        -- SAYS WHAT IT IS NOT, because a player concluded otherwise.
        --
        -- "My combat log is on and working, but Hindsight tells me
        -- nothing recorded." Entirely reasonable: the setting lives in
        -- Hindsight's own panel and names a file, so the file looks
        -- like the input. It is not - Hindsight records from live play
        -- and never reads that file, which is why a 377 MB log and an
        -- empty tab are perfectly consistent.
        --
        -- Third report of this shape after the target-dummy line and
        -- the --loadouts message: text written by someone who knows how
        -- it works, read by someone who does not.
        detail = "Switches on the game's own log so a run can be"
            .. " uploaded to Warcraft Logs afterwards. Hindsight does"
            .. " not read that file - it records from live play, and"
            .. " works with this off.",
        get = function()
            return (MythicMirrorDB and MythicMirrorDB.settings
                and MythicMirrorDB.settings.autolog) and "On" or "Off"
        end,
        options = { "On", "Off" },
        set = function(label)
            if not (MythicMirrorDB and MythicMirrorDB.settings) then return end
            MythicMirrorDB.settings.autolog = (label == "On") or nil
        end,
    },
    {
        -- REACHABLE FROM BOTH SURFACES NOW.
        --
        -- This one existed only on the Blizzard panel, hand-built there
        -- alongside two settings that ALSO live in this table. So the
        -- addon had two definitions of the minimap button and of combat
        -- logging - two definitions of one setting are two settings,
        -- and they can disagree - while a player who never opens
        -- Interface > AddOns could not reach auto-open at all.
        --
        -- One definition, rendered twice. That is the whole of the
        -- settings consolidation this addon actually needs.
        title = "Open on a ready check",
        -- [B 1.10.3 fix2] F7 (3c8d4b15): "on." sat alone on a second
        -- line; the same three facts, shorter, so it fits one line.
        detail = "Opens the window once a session at a ready check,"
            .. " only when something is worth acting on."
            .. " Combat hiding is separate and always on.",
        get = function()
            return (HindsightDB and HindsightDB.noAuto) and "Off" or "On"
        end,
        options = { "On", "Off" },
        set = function(label)
            HindsightDB = HindsightDB or {}
            HindsightDB.noAuto = (label == "Off") or nil
        end,
    },
    {
        -- BENCHMARK AGAINST MYTHIC (task 14; PLAN-2.0): off by default.
        -- Core's NS.BenchMythic reads it; the header says so in amber.
        title = "Compare Heroic and Normal pulls with Mythic top players",
        detail = "Off: each raid pull is compared with top players on its"
            .. " own difficulty. On: Heroic and Normal pulls are compared"
            .. " with Mythic top players, and the header says so. Cooldown"
            .. " timing keeps your difficulty when there is data for it.",
        get = function()
            return (HindsightDB and HindsightDB.benchMythic) and "On" or "Off"
        end,
        options = { "On", "Off" },
        set = function(label)
            HindsightDB = HindsightDB or {}
            HindsightDB.benchMythic = (label == "On") or nil
            -- the data compared with changed: the drop rule (Coach.lua)
            if NS.CoachRecheckFollow then NS.CoachRecheckFollow("benchmark") end
        end,
    },
}

-- Published so the round trip can be tested. Each row's setter and
-- getter were individually correct while disagreeing with each other,
-- which no test could see without holding both at once.
UI.__settingRows = SETTING_ROWS

-- ============================================================
-- SETTINGS (task 10c; docs/coach/look/LOOK.md)
-- ============================================================
--
-- The settings from the rows above: a title, one short line, and a rounded
-- switch. The data's facts and the commands are two quiet lines at the foot.
local FOCUS_DETAIL = {
    ["Chat messages"] = "One line after each pull, or nothing at all",
    ["Pull summary popup"] = "A small card after a pull. Smart shows it on a kill, a death or a new deathless streak",
    ["Minimap button"] = "Hide it if another addon bar shows Hindsight",
    ["Open on a ready check"] = "Once a session, if there is something to act on. Always hides in combat",
    ["Automatic combat logging"] = "Turns on the game's log, for uploading to Warcraft Logs",
    ["Compare Heroic and Normal pulls with Mythic top players"] = "Off compares each pull with its own difficulty. On, the header says so in amber",
}
-- last: what you are compared with (task 14)
local FOCUS_ORDER = { "Chat messages", "Pull summary popup", "Open on a ready check", "Minimap button", "Automatic combat logging",
    "Compare Heroic and Normal pulls with Mythic top players" }
local FS = {}
local FS_ROW, FS_SEG = 92, 36

local function FSBuild(K)
    if FS.box then return end
    local box = CreateFrame("Frame", nil, UI.content)
    FS.box = box
    UI.content.focusSettings = box
    UI.settingsParts = FS
    FS.title = K.Label(box, 34, true, "semibold")
    FS.panel = CreateFrame("Frame", nil, box)
    FS.panel.round = T.Round(FS.panel, "round10", T.panel, T.border)
    FS.rows = {}
    for i = 1, #FOCUS_ORDER do
        local r = {}
        r.title = K.Label(FS.panel, 17, true, "semibold")
        r.detail = K.Label(FS.panel, 14)      -- two lines in a wider font
        r.rule = T.Fill(FS.panel, T.border, 0.6, "ARTWORK")
        r.seg = CreateFrame("Frame", nil, FS.panel)
        r.seg.round = T.Round(r.seg, "round10", T.bg, T.border)
        r.opts = {}
        FS.rows[i] = r
    end
    FS.foot = K.Label(box, 13, true)
    FS.foot2 = K.Label(box, 13, true)
end

local function DrawFocusSettings(y)
    local K = UI.coachKit
    if not K then return y end             -- UI_Overview.lua did not load
    FSBuild(K)
    UI.coachLayout = {}
    local box, CW = FS.box, CONTENT_W
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", UI.content, "TOPLEFT", 0, y)
    box:SetWidth(CW)
    box:Show()
    local top, words = 0, 1
    FS.title:SetText(T.hex(T.text, "Settings"))
    K.Place(FS.title, box, "head.title", 0, top, CW)
    top = top + K.Height(FS.title, CW, "Settings") + 20
    local byTitle = {}
    for _, o in ipairs(SETTING_ROWS) do byTitle[o.title] = o end
    local n = 0
    for i, name in ipairs(FOCUS_ORDER) do
        local r, opt = FS.rows[i], byTitle[name]
        if opt then
            local ry = n * FS_ROW
            n = n + 1
            local cur = opt.get()
            -- the switch first: what it leaves is the words' width
            local x = 4
            for oi, label in ipairs(opt.options) do
                local b = r.opts[oi]
                if not b then
                    b = CreateFrame("Button", nil, r.seg)
                    b.round = T.Round(b, "round8", nil, nil)
                    b.txt = K.Label(b, 14, true, "medium")
                    b.txt:SetJustifyH("CENTER")
                    r.opts[oi] = b
                end
                local on = label == cur
                b.txt:SetText(T.hex(on and T.text or T.text2, label))
                local w = math.max(T.TextWidth(b.txt, label, 14), T.SafeWidth(label, 14)) + 32
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", r.seg, "TOPLEFT", x, -4)
                b:SetSize(w, FS_SEG)
                b.round:Paint(on and T.look.segOn or nil)
                b.__x, b.__w = x, w
                b:SetScript("OnClick", function()
                    opt.set(label)
                    if NS.Refresh then NS.Refresh() end
                end)
                b:SetScript("OnEnter", function(s) if label ~= opt.get() then s.round:Paint(T.card) end end)
                b:SetScript("OnLeave", function(s) s.round:Paint(label == opt.get() and T.look.segOn or nil) end)
                b:Show()
                words = words + K.Words(label)
                x = x + w + 4
            end
            r.seg:ClearAllPoints()
            r.seg:SetPoint("TOPRIGHT", FS.panel, "TOPRIGHT", -24, -(ry + math.floor((FS_ROW - FS_SEG - 8) / 2)))
            r.seg:SetSize(x, FS_SEG + 8)
            r.seg:Show()
            -- each choice centred on its button, and in the layout, so the
            -- checks see it: the switch sits at the panel's right
            local segX, segY = CW - 24 - x, top + ry + math.floor((FS_SEG + 8 - FS_SEG) / 2)
                + math.floor((FS_ROW - FS_SEG - 8) / 2)
            for oi = 1, #opt.options do
                local b = r.opts[oi]
                K.Centre(b.txt, b, "settings.opt" .. i .. "." .. oi, 0, 0, FS_SEG, b.__w, segX + b.__x, segY)
            end
            for oi = #opt.options + 1, #r.opts do r.opts[oi]:Hide() end
            local tw = CW - 24 * 2 - x - 24
            r.title:SetText(T.hex(T.text, name))
            K.Centre(r.title, FS.panel, "settings.title" .. i, 24, ry + 22, 24, tw, 0, top)
            r.detail:SetText(T.hex(T.text2, FOCUS_DETAIL[name] or ""))
            -- one line, centred in its slot; two (a wider font), from the
            -- slot's top down, so it never rides up into the title
            if K.Height(r.detail, tw, FOCUS_DETAIL[name] or "") > 24 then
                if r.detail.SetJustifyV then r.detail:SetJustifyV("TOP") end
                r.detail:SetHeight(0)                 -- its own height again, not Centre's slot
                K.Place(r.detail, FS.panel, "settings.detail" .. i, 24, ry + 48, tw, 0, top)
            else
                K.Centre(r.detail, FS.panel, "settings.detail" .. i, 24, ry + 48, 20, tw, 0, top)
            end
            words = words + K.Words(name) + K.Words(FOCUS_DETAIL[name])
            r.rule:ClearAllPoints()
            r.rule:SetPoint("TOPLEFT", FS.panel, "TOPLEFT", 24, -ry)
            r.rule:SetSize(CW - 48, 1)
            r.rule:SetShown(n > 1)
        end
    end
    FS.panel:ClearAllPoints()
    FS.panel:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -top)
    FS.panel:SetSize(CW, n * FS_ROW)
    FS.panel:Show()
    UI.coachLayout[#UI.coachLayout + 1] = { key = "settings", x = 0, y = top, w = CW, h = n * FS_ROW, box = true }
    top = top + n * FS_ROW + 18
    local h = NS.DataHealth and NS.DataHealth() or nil
    local facts = {}
    if h then
        facts[#facts + 1] = "Hindsight " .. tostring(h.version)
        facts[#facts + 1] = "Top players' data from " .. (NS.DataDateShort and NS.DataDateShort(h.generated) or tostring(h.generated))
        -- the age read from the clock now, never DataHealth's cached one
        local age = NS.DataAgeDays and NS.DataAgeDays()
        if age then facts[#facts] = facts[#facts] .. " (" .. (age == 0 and "today" or NS.Plural(age, "day") .. " old") .. ")" end
        local patch = tostring(h.patch or ""):match("^(%d+%.%d+%.%d+)")
        if patch then facts[#facts + 1] = "Patch " .. patch end
        facts[#facts + 1] = string.format("%d specs on %d bosses and dungeons", h.specs or 0, h.encounters or 0)
    end
    local foot = table.concat(facts, "  \194\183  ")
    FS.foot:SetText(T.hex(T.muted, foot))
    K.Centre(FS.foot, box, "foot", 2, top, 20, CW - 4)
    top = top + 24
    local foot2 = "/hind def picks your defensives  \194\183  /hind scale 0.9 resizes the window  \194\183  /hind demo shows sample data  \194\183  /hind debug for a bug report"
    FS.foot2:SetText(T.hex(T.muted, foot2))
    K.Centre(FS.foot2, box, "foot2", 2, top, 20, CW - 4)
    top = top + 20
    UI.coachWords = words + K.Words(foot) + K.Words(foot2)
    box:SetHeight(top)
    return y - top
end
UI.focusDraws.SETTINGS = DrawFocusSettings
-- The same settings in both views: one screen (owner, Dec 20). It carries
-- what the old tables had: the data's date, age, patch and cover, and the
-- commands worth knowing.
UI.draws.SETTINGS = DrawFocusSettings
