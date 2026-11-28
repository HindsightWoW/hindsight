-- harness_nav.lua
--
-- RULING 009 (1.10.3), B10: NAVIGATION AND HEADER.
--
-- Still five tabs (house rule 5: no new tabs). Each says what it holds in
-- the player's words: "What to look at first", "Talents", "What you
-- cast", "Deaths", "Options". The header is one line, as the mock-up:
-- the hero tree with the spec beside it in secondary text, then
-- "Compared with N top <tree> players on <Difficulty> · M with cast logs
-- · data from <Mon D>". (The ruling names harness_surfaces for this; that
-- file is the surface-contrast guard, so the checks live here.)

local P = dofile("b_prelude.lua")
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain
local UI = NS.UI

print("five tabs, and their sub-labels")
check("the tab list is published", type(UI.TABS) == "table")
check("exactly five", UI.TABS and #UI.TABS == 5, UI.TABS and #UI.TABS)
check("in order", UI.TABS and table.concat(UI.TABS, ",") == "OVERVIEW,BUILD,EXECUTION,SURVIVAL,SETTINGS")
local WANT = { OVERVIEW = "What to look at first", BUILD = "Talents", EXECUTION = "What you cast",
               SURVIVAL = "Deaths", SETTINGS = "Options" }
local all = {}
for _, w in ipairs(S.widgets) do
    if w.__kind == "FontString" and w.__text ~= "" then all[plain(w.__text)] = (all[plain(w.__text)] or 0) + 1 end
end
for tab, sub in pairs(WANT) do
    check(tab .. " reads '" .. sub .. "'", all[sub] == 1 and UI.TAB_SUB and UI.TAB_SUB[tab] == sub, all[sub])
end
for _, old in ipairs({ "What to focus on", "Talents and choices", "Rotation and casts",
                       "Deaths and damage", "Options and commands" }) do
    check("'" .. old .. "' is gone", all[old] == nil)
end
local n = 0
for _ in pairs(UI.TAB_SUB or {}) do n = n + 1 end
check("no sixth sub-label", n == 5, n)

print("the header line")
print = function() end
pcall(SlashCmdList.HINDSIGHT, "demo tank")
print = P.realPrint
P.draw("OVERVIEW")
local _, _, hero = NS.HeroProfile()
local prof = NS.HeroProfile()
local cp = NS.CastProfile() or {}
local head, sub
for _, w in ipairs(S.widgets) do
    if w.__kind == "FontString" and w.__text ~= "" then
        local t = plain(w.__text)
        if t:find("^Compared with ") then sub = w.__text end
        if hero and hero.name and t:find(hero.name .. "  \194\183  ", 1, true) == 1 then head = w.__text end
    end
end
check("the hero tree, then the spec on the same line", head ~= nil)
check("the tree is bright and the spec secondary", head and P.hasCode(head, T.text2)
    and not P.hasCode(head, T.violet), head)
local diff = prof and prof.difficulty
local want = hero and string.format("Compared with %d top %s players%s  \194\183  %d with cast logs",
    hero.samples or -1, hero.name or "?", diff and (" on " .. diff:sub(1, 1):upper() .. diff:sub(2)) or "",
    cp.castSamples or -1)
check("'Compared with N top <tree> players on <Difficulty> · M with cast logs'",
    sub and want and plain(sub):find(want, 1, true) == 1, sub and plain(sub))
check("it ends with the data's date, as a month and a day", sub and plain(sub):find("  \194\183  data from %a%a%a %d+$") ~= nil)
check("no 'vs', no 'reference'", sub and not plain(sub):find("vs ", 1, true) and not plain(sub):lower():find("reference", 1, true))
print = function() end
pcall(SlashCmdList.HINDSIGHT, "demo off")
print = P.realPrint
P.done("harness_nav")
