-- harness_settingsstyle.lua
--
-- RULING 009 (1.10.3), B9: SETTINGS, RESTYLED ONLY. The ruling names
-- harness_states for this; that file checks state colours through the
-- bare wowstub and draws nothing, so the drawn checks live here.
--   * the option names and their choices are 1.10.2's (the list below was
--     printed from 1.10.2's Settings tab with dump_settings.lua); no new
--     toggle (house rule 5);
--   * a 22-day-old reference's age is not amber or gold (image 8 showed
--     "22 days old" in amber); it keeps its date and age, in plain text.
--
-- UPDATED task 10c (owner, Dec 20, 2026): ONE SETTINGS SCREEN in both
-- views. Deep dive's tables are gone; the screen is a row a setting (title,
-- one short line, a rounded switch) and a quiet foot with the version, the
-- data's date and age (read from the clock), its patch, what it covers, and
-- the commands. So every check runs in Focus and in Deep dive, on the same
-- screen. The order is the screen's: what Hindsight says (chat, popup),
-- where the window lives (ready check, minimap), recording (logging).
-- The 90-word limit is the coaching screens'; Settings names five switches
-- and their choices, about 130 words.
--
-- UPDATED task 14 (PLAN-2.0, owner, Dec 25): one new setting, asked for by
-- the task: "Compare Heroic and Normal pulls with Mythic top players", On
-- or Off, last on the screen (what you are compared with). The five of
-- 1.10.2 keep their names, choices and order; the counts below are six
-- settings and 15 choices (were five and 13).

local P = dofile("b_prelude.lua")
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain
if NS.Frame then NS.Frame:Show() end
local C = dofile("summary_check.lua")

local OPTIONS_1102 = {
    "Chat messages", "Everything", "Pull results", "Quiet",
    "Pull summary popup", "Never", "Wipes only", "Every pull", "Smart",
    "Minimap button", "Hidden", "Shown",
    "Open on a ready check", "Off", "On",
    "Automatic combat logging", "Off", "On",
    -- task 14's
    "Compare Heroic and Normal pulls with Mythic top players", "Off", "On",
}
local ORDER = { "Chat messages", "Pull summary popup", "Open on a ready check", "Minimap button",
    "Automatic combat logging", "Compare Heroic and Normal pulls with Mythic top players" }
-- each setting's choices, from 1.10.2's list above
local want, cur = {}, nil
for _, l in ipairs(OPTIONS_1102) do
    if l == "Chat messages" or l == "Pull summary popup" or l == "Minimap button" or l == "Open on a ready check"
        or l == "Automatic combat logging" or l == "Compare Heroic and Normal pulls with Mythic top players" then
        cur = l; want[l] = {}
    else
        want[cur][#want[cur] + 1] = l
    end
end
local function sorted(t) local c = {} for i, v in ipairs(t) do c[i] = v end table.sort(c) return table.concat(c, "|") end
local amber = { 1.000, 0.784, 0.341 }
local realAge, realDH = NS.DataAgeDays, NS.DataHealth
local FS

local function foot() return plain(FS.foot.__text or "") end
local function foot2() return plain(FS.foot2.__text or "") end

local screens = {}
for _, view in ipairs({ "focus", "deep" }) do
    HindsightCharDB.view = view
    local V = view == "focus" and "Focus: " or "Deep dive: "
    print(view == "focus" and "one Settings screen: Focus" or "the same screen: Deep dive")
    NS.DataAgeDays = function() return 22 end
    local txt = P.draw("SETTINGS")
    NS.DataAgeDays = realAge
    -- the screen's own text: every string inside its box (the header differs by view)
    local mine = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and (w.__text or "") ~= "" then
            local p = w.__parent
            while p and p ~= NS.UI.settingsParts.box do p = p.__parent end
            if p then mine[#mine + 1] = plain(w.__text) end
        end
    end
    screens[view] = table.concat(mine, "|")
    FS = NS.UI.settingsParts
    check(V .. "draws the Settings screen", FS and FS.box and FS.box.__shown)
    if not (FS and FS.box) then P.done("harness_settingsstyle") end
    local bad = C.check(NS, FS.box)
    check(V .. "12 px or larger, every string in the layout, nothing overlapping", #bad == 0, bad[1])

    -- B9: 1.10.2's names and choices, and nothing new
    local seen, okChoices, buttons = {}, 0, 0
    for _, r in ipairs(FS.rows) do
        local name = plain(r.title.__text or "")
        if r.title.__shown then
            seen[#seen + 1] = name
            local got = {}
            for _, b in ipairs(r.opts) do if b.__shown then got[#got + 1] = plain(b.txt.__text); buttons = buttons + 1 end end
            if want[name] and sorted(got) == sorted(want[name]) then okChoices = okChoices + 1 end
        end
    end
    check(V .. "1.10.2's five settings and task 14's, in the screen's order", table.concat(seen, "|") == table.concat(ORDER, "|"),
        table.concat(seen, "|"))
    check(V .. "each with its choices, and no other", okChoices == 6 and buttons == 15, okChoices .. " / " .. buttons)
    check(V .. "no table of the old screen", not txt:find("\nSETTING\nCURRENT\n", 1, true)
        and not txt:find("ABOUT THE DATA", 1, true) and not txt:find("\nCOMMANDS\n", 1, true))

    -- a 22-day-old reference keeps its date and age, in plain text
    local h = NS.DataHealth()
    local day = NS.DataDateShort(h.generated)
    local raw = FS.foot.__text or ""
    check(V .. "the reference keeps its date and age", foot():find("Top players' data from " .. day .. " (22 days old)", 1, true) ~= nil,
        foot())
    check(V .. "a 22-day-old reference is not amber, gold or coral", not P.hasCode(raw, amber) and not P.hasCode(raw, T.gold)
        and not P.hasCode(raw, T.coral) and P.hasCode(raw, T.muted), raw)
    check(V .. "nor an instruction", not txt:find("update Hindsight", 1, true))

    -- 14.7: the age read from the clock when it draws, never DataHealth's
    -- cached one. Cached on 11-18 (age 0) and drawn on 11-20: "2 days old".
    NS.DataHealth = function(...)
        local x = realDH(...)
        if type(x) == "table" then x.ageDays = 0 end
        return x
    end
    NS.DataAgeDays = function() return 2 end
    P.draw("SETTINGS")
    local two = foot()
    NS.DataAgeDays = function() return 0 end
    P.draw("SETTINGS")
    local today = foot()
    NS.DataAgeDays = function() return 1 end
    P.draw("SETTINGS")
    local one = foot()
    NS.DataHealth, NS.DataAgeDays = realDH, realAge
    check(V .. "14.7: the stale cache's 'today' gives way to '2 days old'",
        two:find("Top players' data from " .. day .. " (2 days old)", 1, true) ~= nil, two)
    check(V .. "age 0 reads 'today', age 1 '1 day old'", today:find("(today)", 1, true) ~= nil
        and one:find("(1 day old)", 1, true) ~= nil, today .. " / " .. one)

    -- D4: the data in player words; the rest goes to /hind debug
    local t = P.draw("SETTINGS")
    local gone = {}
    for _, w in ipairs({ "checksum", "segmentation", "buckets", "Distributions", "Fight-determined",
                         "Drives", "profiles", "DATA HEALTH" }) do
        if t:find(w, 1, true) then gone[#gone + 1] = w end
    end
    check(V .. "D4: the tab draws none of the moved facts' words", #gone == 0, table.concat(gone, ", "))
    local f = foot()
    check(V .. "the version", f:find("Hindsight " .. tostring(h.version) .. "  \194\183  ", 1, true) == 1, f)
    check(V .. "the data's patch is the major.minor.patch (12.1.5)", f:find("  \194\183  Patch 12.1.5  \194\183  ", 1, true) ~= nil, f)
    -- counted here, independently: distinct specs and encounters in the reference
    local specs, encs = {}, 0
    for _, enc in pairs((NS.Reference or {}).__byEncounter or {}) do
        if type(enc) == "table" then
            encs = encs + 1
            for k, prof in pairs(enc) do
                local sp = tostring(k):match("^([^:]+:[^:]+)")
                if type(prof) == "table" and sp and (prof.samples or prof.appearances) then specs[sp] = true end
            end
        end
    end
    local ns = 0
    for _ in pairs(specs) do ns = ns + 1 end
    check(V .. "what it covers counts specs and encounters", f:find(string.format("%d specs on %d bosses and dungeons", ns, encs), 1, true) ~= nil,
        string.format("%d specs on %d: %s", ns, encs, f))
    local f2 = foot2()
    check(V .. "the commands: /hind def, scale, demo and debug, quiet", f2:find("/hind def", 1, true)
        and f2:find("/hind scale 0.9", 1, true) and f2:find("/hind demo", 1, true)
        and f2:find("/hind debug for a bug report", 1, true) and P.hasCode(FS.foot2.__text, T.muted), f2)

    -- F7 (3c8d4b15): "on." sat alone on a second line. The ready-check line
    -- keeps its three facts and fits one line with a tenth to spare (the
    -- stub measures 0.55 em, a little narrower than the game's font)
    local got
    for _, r in ipairs(FS.rows) do
        local d = r.detail.__shown and plain(r.detail.__text or "")
        if d and plain(r.title.__text or "") == "Open on a ready check" then
            local per = math.floor(((r.detail.__w and r.detail.__w > 0) and r.detail.__w or 1e9) / ((rawget(r.detail, "__size") or 12) * 0.55))
            got = { #d, per, d }
        end
    end
    check(V .. "F7: the ready-check line fits one line with a tenth to spare", got and got[1] <= 0.9 * got[2],
        got and string.format("%d chars, %d a line: %s", got[1], got[2], got[3]))
    check(V .. "F7: it still says once a session, and always hides in combat", got
        and got[3]:find("Once a session", 1, true) and got[3]:find("Always hides in combat", 1, true))

    -- each choice sets its value, lights its button and only its button
    local rowsOf = {}
    for _, o in ipairs(NS.UI.__settingRows or {}) do rowsOf[o.title] = o end
    local set, lit, total = 0, 0, 0
    for i, r in ipairs(FS.rows) do
        local name = plain(r.title.__text)
        for _, b in ipairs(r.opts) do
            if b.__shown then
                local label = plain(b.txt.__text)
                total = total + 1
                print = function() end
                b.scripts.OnClick(b)
                P.draw("SETTINGS")
                print = P.realPrint
                local on, others = nil, 0
                for _, b2 in ipairs(FS.rows[i].opts) do
                    if b2.__shown then
                        local isOn = b2.round.fillColour == T.look.segOn
                        if plain(b2.txt.__text) == label then on = isOn elseif isOn then others = others + 1 end
                    end
                end
                if on and others == 0 then lit = lit + 1 end
                local o = rowsOf[name]
                if o and o.get() == label then set = set + 1 end
            end
        end
    end
    check(V .. "each choice sets its value", set == total and total == 15, set .. " of " .. total)
    check(V .. "each choice lights its button, and only it", lit == total, lit .. " of " .. total)
end
HindsightCharDB.view = "focus"

print("one screen")
check("Deep dive draws the very screen Focus does", screens.focus == screens.deep and #screens.focus > 200,
    #screens.focus .. " / " .. #screens.deep)
check("the old screen is gone from the code", NS.UI.draws.SETTINGS == NS.UI.focusDraws.SETTINGS)

print("/hind debug prints every fact the screen moved there (D4)")
do
    local h = NS.DataHealth()
    local lines = {}
    local realPrint, realNP = print, NS.Print
    print = function(...) local x = {} for i = 1, select("#", ...) do x[#x + 1] = tostring((select(i, ...))) end lines[#lines + 1] = table.concat(x, " ") end
    NS.Print = function(m) lines[#lines + 1] = tostring(m) end
    pcall(SlashCmdList.HINDSIGHT, "debug")
    print, NS.Print = realPrint, realNP
    local out = plain(table.concat(lines, "\n"))
    local miss = {}
    for _, w in ipairs({ "Reference checksum: " .. h.checksum, "Season: " .. h.season,
            "Game build: " .. tostring(NS.ReferenceMeta.traitBuild),
            string.format("Population: %d profiles across %d encounters", h.profiles, h.encounters),
            string.format("Hero segmentation: %d profiles split, %d buckets", h.segmented, h.buckets),
            "Distributions: ", "Fight-determined marks: ", "Drives: Hindsight " .. h.drives }) do
        if not out:find(w, 1, true) then miss[#miss + 1] = w end
    end
    check("/hind debug prints each moved fact", #miss == 0, table.concat(miss, " | "))
end
P.done("harness_settingsstyle")
