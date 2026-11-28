-- harness_settingsstyle.lua
--
-- RULING 009 (1.10.3), B9: SETTINGS, RESTYLED ONLY. The ruling names
-- harness_states for this; that file checks state colours through the
-- bare wowstub and draws nothing, so the drawn checks live here.
--   * the option names and their choices are 1.10.2's, in 1.10.2's order
--     (the list below was printed from 1.10.2's Settings tab with
--     dump_settings.lua); no new toggle (house rule 5);
--   * a 22-day-old reference's age is not amber or gold (image 8 showed
--     "22 days old" in amber); it keeps its date and age, in plain text.

local P = dofile("b_prelude.lua")
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain
if NS.Frame then NS.Frame:Show() end

local OPTIONS_1102 = {
    "Chat messages", "Everything", "Pull results", "Quiet",
    "Pull summary popup", "Never", "Wipes only", "Every pull", "Smart",
    "Minimap button", "Hidden", "Shown",
    "Open on a ready check", "Off", "On",
    "Automatic combat logging", "Off", "On",
}
-- UPDATED 1.10.4 (judge 14.7): Settings reads NS.DataAgeDays() when it
-- draws, so the 22-day age is set there, not in DataHealth's cache.
local realAge = NS.DataAgeDays
NS.DataAgeDays = function() return 22 end
local txt = P.draw("SETTINGS")
NS.DataAgeDays = realAge
local lines = {}
for l in txt:gmatch("[^\n]+") do lines[#lines + 1] = l end
-- the options section: from "Chat messages" to the line before DATA HEALTH
local opts, on = {}, false
for _, l in ipairs(lines) do
    if l == "Chat messages" then on = true end
    -- UPDATED 1.10.3 (judge section 13, D4): the section is ABOUT THE DATA
    if l == "DATA HEALTH" or l == "ABOUT THE DATA" then on = false end
    if on and #l < 40 and not l:find("[%.%-]", 1) and l:upper() ~= l then opts[#opts + 1] = l end
end
check("the option names and choices are 1.10.2's, in order",
    table.concat(opts, "|") == table.concat(OPTIONS_1102, "|"), table.concat(opts, "|"))
local ageRow
for _, w in ipairs(S.widgets) do
    if w.__kind == "FontString" and w.__shown and plain(w.__text):find("^%d+%-%d+%-%d+  \194\183  22 days old") then
        ageRow = w.__text
    end
end
check("the reference keeps its date and age", ageRow ~= nil)
local amber = { 1.000, 0.784, 0.341 }
check("a 22-day-old reference is not amber or gold", ageRow and not P.hasCode(ageRow, amber)
    and not P.hasCode(ageRow, T.gold) and not P.hasCode(ageRow, T.coral), ageRow)
check("nor an instruction", not txt:find("update Hindsight", 1, true))

print("14.7: Settings reads the age when it draws, not the cached one")
do
    -- DataHealth caches once. Cached on 11-18 (age 0) and drawn on 11-20,
    -- the row must read the clock's "2 days old", not the cache's "today".
    local realDH2 = NS.DataHealth
    NS.DataHealth = function(...)
        local h = realDH2(...)
        if type(h) == "table" then h.ageDays = 0 end
        return h
    end
    NS.DataAgeDays = function() return 2 end
    P.draw("SETTINGS")
    NS.DataHealth = realDH2
    NS.DataAgeDays = realAge
    local row
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text):find("^%d+%-%d+%-%d+  \194\183  ") then
            row = plain(w.__text)
        end
    end
    check("the stale cache's 'today' gives way to '2 days old'",
        row and row:find("  \194\183  2 days old", 1, true) ~= nil, row)
end

print("F7: 'Open on a ready check' leaves no word alone on a line (3c8d4b15)")
do
    -- [F7 1.10.3, in-game] "...Hiding during combat is separate and always"
    -- then "on." alone. The stub measures 0.55 em a glyph, a little
    -- narrower than the game font, so the detail must fit one line with a
    -- tenth to spare.
    P.draw("SETTINGS")
    local got
    for _, w in ipairs(S.widgets) do
        local t = w.__kind == "FontString" and w.__shown and plain(w.__text)
        if t and t:find("^Opens the window once") then
            local per = math.floor(((w.__w and w.__w > 0) and w.__w or 1e9) / ((rawget(w, "__size") or 12) * 0.55))
            got = { #t, per, t }
        end
    end
    check("the detail fits one line with a tenth to spare", got and got[1] <= 0.9 * got[2],
        got and string.format("%d chars, %d a line: %s", got[1], got[2], got[3]))
    check("it still says hiding in combat is separate and always on", got
        and got[3]:find("separate", 1, true) and got[3]:find("always on", 1, true))
end

print("D4: ABOUT THE DATA in player words; the rest goes to /hind debug (judge section 13)")
do
    local t = P.draw("SETTINGS")
    local h = NS.DataHealth()
    local gone = {}
    for _, w in ipairs({ "checksum", "segmentation", "buckets", "Distributions", "Fight-determined",
                         "Drives", "profiles", "DATA HEALTH" }) do
        if t:find(w, 1, true) then gone[#gone + 1] = w end
    end
    check("the tab draws none of the moved facts' words", #gone == 0, table.concat(gone, ", "))
    check("the header is ABOUT THE DATA, columns FACT and VALUE",
        t:find("\nABOUT THE DATA\n", 1, true) ~= nil and t:find("\nFACT\nVALUE\n", 1, true) ~= nil)
    check("'Hindsight version' and its value", t:find("\nHindsight version\n" .. tostring(h.version) .. "\n", 1, true) ~= nil)
    check("'Top players' data from' with the date and age",
        t:find("\nTop players' data from\n" .. h.generated .. "  \194\183  ", 1, true) ~= nil)
    check("'Game version of that data' is the major.minor.patch (12.1.5)",
        t:find("\nGame version of that data\n12.1.5\n", 1, true) ~= nil)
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
    check("'Covers' counts specs and encounters", t:find(string.format("\nCovers\n%d specs on %d bosses and dungeons\n", ns, encs), 1, true) ~= nil,
        string.format("%d specs on %d", ns, encs))
    check("the muted /hind debug line", t:find("\nTechnical details for a bug report: type /hind debug.\n", 1, true) ~= nil)
    -- /hind debug prints every moved fact
    local lines = {}
    local realPrint, realNP = print, NS.Print
    print = function(...) local x = {} for i = 1, select("#", ...) do x[#x + 1] = tostring((select(i, ...))) end lines[#lines + 1] = table.concat(x, " ") end
    NS.Print = function(m) lines[#lines + 1] = tostring(m) end
    pcall(SlashCmdList.HINDSIGHT, "debug")
    print, NS.Print = realPrint, realNP
    local out = plain(table.concat(lines, "\n"))
    local miss = {}
    for _, want in ipairs({ "Reference checksum: " .. h.checksum, "Season: " .. h.season,
            "Game build: " .. tostring(NS.ReferenceMeta.traitBuild),
            string.format("Population: %d profiles across %d encounters", h.profiles, h.encounters),
            string.format("Hero segmentation: %d profiles split, %d buckets", h.segmented, h.buckets),
            "Distributions: ", "Fight-determined marks: ", "Drives: Hindsight " .. h.drives }) do
        if not out:find(want, 1, true) then miss[#miss + 1] = want end
    end
    check("/hind debug prints each moved fact", #miss == 0, table.concat(miss, " | "))
end
P.done("harness_settingsstyle")
