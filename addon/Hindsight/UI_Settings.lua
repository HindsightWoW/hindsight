-- Hindsight UI_Settings.lua
-- The SETTINGS tab: every option as a click-to-cycle row, plus the
-- COMMANDS panel. Extracted from UI.lua in the 2026-09-05 split; the
-- body is unchanged, only the shared names below are now bound from
-- the surface UI.lua publishes (it loads first - see the .toc).

local ADDON_NAME, NS = ...
local T = NS.T
local UI = NS.UI

local CONTENT_W, CENTRED = UI.CONTENT_W, UI.CENTRED
local SectionPanel, RowDivider = UI.SectionPanel, UI.RowDivider
local HeaderStripe = UI.HeaderStripe
local Cells, CellDividers = UI.Cells, UI.CellDividers
local TakeHeader, TakeRow, FitRow = UI.TakeHeader, UI.TakeRow, UI.FitRow


-- ---- settings, as a tab ---------------------------------------------
--
-- The options lived behind a gear icon in the header, in a separate
-- window - discoverable only by someone who already suspected it was
-- there, and impossible to reach while reading the panel it configures.
-- The rail has room, so they become a place rather than a popup.
--
-- Rows are the same rows the rest of the addon uses, so a setting looks
-- like everything else and needs no new vocabulary: label on the left,
-- current value on the right, click to change.
local SETTING_ROWS = {
    {
        group = "WHAT HINDSIGHT SAYS",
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
        group = "WHERE THE WINDOW LIVES",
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
        cycle = function()
            if NS.ToggleMinimapButton then NS.ToggleMinimapButton() end
        end,
    },
    {
        group = "WHAT HINDSIGHT SAYS",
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
        cycle = function()
            if not (MythicMirrorDB and MythicMirrorDB.settings) then return end
            -- Same order the slash command cycles in, so the two
            -- surfaces cannot disagree about what comes next.
            local NEXT = { all = "smart", smart = "wipes",
                           wipes = "off", off = "all" }
            local m = MythicMirrorDB.settings.popup or "smart"
            MythicMirrorDB.settings.popup = NEXT[m] or "smart"
        end,
    },
    {
        group = "RECORDING",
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
        cycle = function()
            if not (MythicMirrorDB and MythicMirrorDB.settings) then return end
            MythicMirrorDB.settings.autolog =
                (not MythicMirrorDB.settings.autolog) or nil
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
        -- settings consolidation this addon actually needs; seven
        -- groups for five settings would be ceremony.
        group = "WHERE THE WINDOW LIVES",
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
        cycle = function()
            HindsightDB = HindsightDB or {}
            HindsightDB.noAuto = (not HindsightDB.noAuto) or nil
        end,
    },
}

-- Published so the round trip can be tested. Each row's setter and
-- getter were individually correct while disagreeing with each other,
-- which no test could see without holding both at once.
UI.__settingRows = SETTING_ROWS

local function DrawSettings(y)
    y = TakeHeader("SETTINGS", y)
    local top = y
    -- Same table shape as every other list in the addon, so a setting
    -- looks like a row of data rather than a new kind of object.
    local ST_F = { 0.62, 0.38 }
    HeaderStripe(y, nil)
    local hd; hd, y = TakeRow(y)
    Cells(hd, nil, ST_F,
        { T.hex(T.muted, "SETTING"), T.hex(T.muted, "CURRENT") }, CENTRED)
    hd.cells[1]:ClearAllPoints()
    hd.cells[1]:SetPoint("LEFT", hd, "LEFT", 28, 0)
    hd.cells[1]:SetJustifyH("LEFT")
    y = y - 2
    RowDivider(y, nil, 4)
    y = y - 6
    -- (No table-wide top marker: the column rules are drawn per group
    -- now, each from its own heading down, so there is nothing left for
    -- a single span to anchor.)

    -- GROUPED, so five unrelated switches stop reading as one list.
    --
    -- Every setting sat in one undifferentiated table under a single
    -- SETTING / CURRENT header, in the order they happened to be
    -- written. A player looking for "stop it talking in chat" had to
    -- read all five to find out which one that was.
    --
    -- Headed by what the group DOES rather than by a category noun:
    -- "WHAT HINDSIGHT SAYS" tells a reader whether to keep looking;
    -- "NOTIFICATIONS" makes them guess what the author filed where.
    -- RENDERED BY GROUP, not by the order the rows happen to sit in.
    --
    -- The first version tagged group STARTS by position, and the array
    -- order is Chat / Minimap / Pull summary / Autolog / Ready check -
    -- so "Pull summary popup" landed under WHERE THE WINDOW LIVES and
    -- "Open on a ready check" under RECORDING. Both plainly wrong, and
    -- grouping that misfiles things is worse than no grouping: it
    -- actively sends a reader to the wrong place.
    --
    -- Every row carries its own group now and the draw walks the
    -- groups, so adding a setting anywhere in the array cannot silently
    -- reorganise the screen.
    local GROUP_ORDER = {
        "WHAT HINDSIGHT SAYS",
        "WHERE THE WINDOW LIVES",
        "RECORDING",
    }
    local ordered, seen = {}, {}
    for _, g in ipairs(GROUP_ORDER) do
        for _, opt in ipairs(SETTING_ROWS) do
            if opt.group == g and not seen[opt] then
                seen[opt] = true
                ordered[#ordered + 1] = opt
            end
        end
    end
    -- Anything untagged still draws, at the end, rather than vanishing.
    -- A setting that exists and cannot be reached is the worst outcome
    -- here, and a new row with no group is the likeliest mistake.
    for _, opt in ipairs(SETTING_ROWS) do
        if not seen[opt] then
            seen[opt] = true
            ordered[#ordered + 1] = opt
        end
    end

    local lastGroup, segTop = nil, nil
    for i, opt in ipairs(ordered) do
        if opt.group and opt.group ~= lastGroup then
            lastGroup = opt.group
            -- Space above the heading and not below it, so the heading
            -- belongs to the rows it introduces rather than floating
            -- between two groups equally.
            -- COLUMN RULES RUN PER GROUP, not down the whole table.
            --
            -- CellDividers drew one continuous vertical from the top of
            -- SETTINGS to the bottom, straight through the group
            -- heading rows - which are full-width text with no columns
            -- at all. A rule crossing a heading says the heading is a
            -- cell in a table, and it is not.
            --
            -- Closing the previous group's rule here gives each group
            -- its own grid, which is also what makes the groups read as
            -- separate rather than as three labels in one long list.
            if segTop then
                CellDividers(segTop, y + 4, nil, ST_F)
                segTop = nil
            end
            if i > 1 then y = y - T.gap end
            local gh; gh, y = TakeRow(y)
            gh.left:SetText(T.hex(T.muted, opt.group))
            gh.left:ClearAllPoints()
            gh.left:SetPoint("LEFT", gh, "LEFT", 28, 0)
            y = y - 2
            RowDivider(y, nil, 4)
            y = y - 6
            segTop = y
        elseif i > 1 then
            RowDivider(y + 4, nil, 4)
            y = y - 4
        end
        local r; r, y = TakeRow(y)
        Cells(r, nil, ST_F, { T.hex(T.text, opt.title), "" },
            { "LEFT", "CENTER" })
        r.cells[1]:ClearAllPoints()
        r.cells[1]:SetPoint("LEFT", r, "LEFT", 28, 0)
        -- EVERY CHOICE ON SCREEN, EACH ONE CLICKABLE.
        --
        -- The row used to show only the CURRENT value and cycle to the
        -- next on click. That hides two things a settings screen exists
        -- to show: what the other choices are, and that there is a
        -- choice at all - a reader seeing "Quiet" has no way to know
        -- whether the alternative is "Loud", "Everything", or nothing.
        -- Cycling also makes reaching the third of three options a
        -- guessing game, and there is no way back except round again.
        --
        -- Now the options sit side by side in the CURRENT column, the
        -- active one lit and the rest muted, and each is its own click
        -- target. One click reaches any state from any state.
        -- THE WHOLE ROW STILL CYCLES.
        --
        -- Before the chips existed, clicking anywhere on a setting row
        -- advanced it. The chips are better - every choice visible, one
        -- click to any of them - but removing the row handler took away
        -- an affordance people had already learned, and clicking the
        -- setting's NAME then did nothing at all. Both work now: click
        -- a chip to pick one, or the row to step to the next.
        r.__opts, r.__set = opt.options, opt.set
        r.__cur = opt.get()
        r:SetScript("OnMouseUp", function(sb)
            local l, nextLabel = sb.__opts, nil
            if l and sb.__set then
                for i2 = 1, #l do
                    if l[i2] == sb.__cur then
                        nextLabel = l[(i2 % #l) + 1] break
                    end
                end
                sb.__set(nextLabel or l[1])
                if NS.Refresh then NS.Refresh() end
            end
        end)
        r:SetScript("OnEnter", function(sb) sb.hl:Show() end)
        r:SetScript("OnLeave", function(sb) sb.hl:Hide() end)

        r.opts = r.opts or {}
        for _, b in ipairs(r.opts) do b:Hide() end
        local list = opt.options or { opt.get() }
        local current = opt.get()
        -- Laid out right to left from the row's right edge, so the set
        -- ends where every other value column on this screen ends
        -- however many options a setting has.
        local ox = -16
        for oi = #list, 1, -1 do
            local label = list[oi]
            local b = r.opts[oi]
            if not b then
                b = CreateFrame("Button", nil, r)
                b:SetHeight(18)
                -- SAY IT EXPLICITLY, rather than relying on defaults
                -- and on a pooled parent's leftover state.
                --
                -- These buttons live on rows that come out of the
                -- shared pool, so their parent arrives carrying
                -- whatever the last screen left on it: a frame level, a
                -- mouse flag, a click registration. A Button is
                -- clickable by default, but "by default" is doing a lot
                -- of work when the frame under it has been four other
                -- things this session.
                b:EnableMouse(true)
                b:RegisterForClicks("LeftButtonUp")
                b.bg = T.Fill(b, T.card, 0.9, "BACKGROUND")
                b.bg:SetAllPoints(b)
                b.txt = T.Label(b, T.type.micro, T.muted)
                b.txt:SetPoint("CENTER")
                r.opts[oi] = b
            end
            b.txt:SetText(label)
            local on = (label == current)
            b.txt:SetTextColor(unpack(on and T.action or T.muted))
            b.bg:SetColorTexture(T.card[1], T.card[2], T.card[3],
                on and 0.95 or 0.35)
            local wpx = math.max(46, (b.txt:GetStringWidth() or 40) + 18)
            b:SetWidth(wpx)
            b:ClearAllPoints()
            b:SetPoint("RIGHT", r, "RIGHT", ox, 0)
            -- Above its own row AND above any row drawn after it. Rows
            -- are siblings at the same level, so the one created last
            -- wins a click where they overlap - and the description row
            -- immediately below each setting is created immediately
            -- after it.
            if r.GetFrameLevel and b.SetFrameLevel then
                b:SetFrameLevel(r:GetFrameLevel() + 5)
            end
            ox = ox - wpx - 6
            b.__set, b.__label = opt.set, label
            b:SetScript("OnClick", function(sb)
                if sb.__set then sb.__set(sb.__label) end
                if NS.Refresh then NS.Refresh() end
            end)
            b:Show()
        end
        local d; d, y = TakeRow(y)
        d.left:SetPoint("TOPLEFT", 28, -2)
        d.left:SetWidth(CONTENT_W - 200)
        d.left:SetText(T.hex(T.muted, opt.detail))
        y = FitRow(d, y, 28)
    end
    y = y - 6
    -- The last group still needs closing; nothing follows it to do so.
    if segTop then CellDividers(segTop, y, nil, ST_F) end
    SectionPanel(top, y, nil)
    y = y - T.margin

    -- Everything that is genuinely a command stays a command, and this
    -- is where a reader finds out they exist.
    -- DATA HEALTH.
    --
    -- Phase 6 asks for season, generated date, patch, population,
    -- segmentation, integrity, versions and checksum on one screen.
    -- The reason is this month: 1.8.0 shipped carrying the 1.0
    -- artifact and every feature added since 1.4.0 was silently
    -- dormant. Nothing in the client said so, and finding it needed a
    -- tool written afterwards.
    --
    -- DRIVES is the line that matters. The rest is provenance; that one
    -- is the question "can this data run this addon", which is the one
    -- that was answered wrong for a fortnight.
    local h = NS.DataHealth and NS.DataHealth() or nil
    if h then
        -- [B 1.10.3 fix2] D4 (judge section 13): ABOUT THE DATA, four rows
        -- in player words. The rest (checksum, season, the full build,
        -- population, segmentation, distributions, marks, drives) is for
        -- a bug report and prints, unchanged, from /hind debug.
        y = TakeHeader("ABOUT THE DATA", y)
        local topH = y
        HeaderStripe(y, nil)
        local hh; hh, y = TakeRow(y)
        Cells(hh, nil, ST_F,
            { T.hex(T.muted, "FACT"), T.hex(T.muted, "VALUE") }, CENTRED)
        hh.cells[1]:ClearAllPoints()
        hh.cells[1]:SetPoint("LEFT", hh, "LEFT", 28, 0)

        -- "-1 DAYS OLD" IS NOT A THING.
        --
        -- DataAgeDays dates the build at noon, so between midnight and
        -- midday on the day it was generated the arithmetic comes out
        -- negative and the screen read "-1 days old" - on the freshest
        -- possible artifact, which is the worst moment to look wrong.
        -- [B 1.10.4] 14.7: read the age when drawing. DataHealth caches
        -- once, so its ageDays went stale across midnight.
        local age = NS.DataAgeDays and NS.DataAgeDays() or nil
        local ageTxt
        if age == nil then
            ageTxt = "age unknown"
        elseif age <= 0 then
            ageTxt = "today"
        elseif age == 1 then
            ageTxt = "1 day old"
        else
            ageTxt = age .. " days old"
        end
        local rows = {
            { "Hindsight version", h.version, T.text },
            -- plain text at any age, as B9
            { "Top players' data from", h.generated .. "  ·  " .. ageTxt, T.text },
            { "Game version of that data",
              tostring(h.patch):match("^(%d+%.%d+%.%d+)") or h.patch, T.text },
            { "Covers", string.format("%d specs on %d bosses and dungeons",
                h.specs or 0, h.encounters), T.text },
        }
        for _, r in ipairs(rows) do
            local rw; rw, y = TakeRow(y)
            Cells(rw, nil, ST_F, {
                T.hex(T.muted, r[1]),
                T.hex(r[3], tostring(r[2] or "?")),
            }, { "LEFT", "LEFT" })
            rw.cells[1]:ClearAllPoints()
            rw.cells[1]:SetPoint("LEFT", rw, "LEFT", 28, 0)
        end
        local dbg; dbg, y = TakeRow(y)
        dbg.left:SetPoint("LEFT", dbg, "LEFT", 28, 0)
        dbg.left:SetText(T.hex(T.muted, "Technical details for a bug report: type /hind debug."))
        y = y - 6
        SectionPanel(topH, y, nil)
        y = y - T.margin
    end

    y = TakeHeader("COMMANDS", y)
    local top2 = y
    for _, c in ipairs({
        { "/hind", "open this window" },
        { "/hind def", "choose which defensives are tracked" },
        { "/hind selftest", "check the addon against your client" },
        { "/hind chat", "quiet, normal or verbose" },
        { "/hind demo", "see the panels with sample data" },
        { "/hind scale 0.9", "resize the window" },
    }) do
        local r; r, y = TakeRow(y)
        -- Fixed columns, because "/hind chat quiet|normal|verbose" is
        -- long enough to run under its own description - it wrapped
        -- mid-word into the row below on a live client.
        Cells(r, nil, { 0.34, 0.66 }, {
            T.hex(T.action, c[1]),
            T.hex(T.muted, c[2]),
        }, { "LEFT", "LEFT" })
        r.cells[1]:ClearAllPoints()
        r.cells[1]:SetPoint("LEFT", r, "LEFT", 28, 0)
    end
    y = y - 6
    SectionPanel(top2, y, nil)
    return y - T.margin
end

UI.draws.SETTINGS = DrawSettings
