-- harness_nav.lua
--
-- RULING 009 (1.10.3), B10: NAVIGATION AND HEADER.
--
-- REWRITTEN in release 1, task 6 (docs/coach/RELEASE-1-PLAN.md): the rail
-- used to show the five internal keys with 1.10.3's sub-labels ("What to
-- look at first", "Talents", "What you cast", "Deaths", "Options"). The
-- spec's screens replace them: four rows, Coach Summary, Quick Wins, Stay
-- Alive and Settings, each with the question it answers, and Quick Wins
-- covering EXECUTION and BUILD with a sub-row for each. The five internal
-- keys stay, because slash commands, saved folds and tests use them.
-- The header is one line, as the mock-up: the hero tree with the spec
-- beside it in secondary text, then "Compared with N top <tree> players
-- on <Difficulty> · M with cast logs · data from <Mon D>".

local P = dofile("b_prelude.lua")
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain
local UI = NS.UI

print("four rows over the five internal keys")
check("the internal keys are published", type(UI.TABS) == "table")
check("still five", UI.TABS and #UI.TABS == 5, UI.TABS and #UI.TABS)
check("in order", UI.TABS and table.concat(UI.TABS, ",") == "OVERVIEW,BUILD,EXECUTION,SURVIVAL,SETTINGS")
local labels = {}
for _, r in ipairs(UI.RAIL or {}) do labels[#labels + 1] = r.label end
check("four rows, the spec's names", table.concat(labels, ",") == "Coach Summary,Quick Wins,Stay Alive,Settings",
    table.concat(labels, ","))
-- UPDATED task 10c: Quick Wins' line is the look's "Casts and talents"
-- (LOOK.md, words the owner approved; was "What to press or change")
local WANT = { OVERVIEW = "What to work on next", EXECUTION = "Casts and talents",
               SURVIVAL = "Why you keep dying", SETTINGS = "Options" }
local all = {}
for _, w in ipairs(S.widgets) do
    if w.__kind == "FontString" and w.__text ~= "" then all[plain(w.__text)] = (all[plain(w.__text)] or 0) + 1 end
end
for tab, sub in pairs(WANT) do
    check(tab .. " reads '" .. sub .. "'", all[sub] == 1 and UI.TAB_SUB and UI.TAB_SUB[tab] == sub, all[sub])
end
for _, l in ipairs({ "Coach Summary", "Quick Wins", "Stay Alive", "Casting", "Talents" }) do
    check("the rail says '" .. l .. "' once", all[l] == 1, all[l])
end
for _, old in ipairs({ "What to look at first", "What you cast", "Deaths", "OVERVIEW", "EXECUTION",
                       "SURVIVAL", "What to focus on", "Talents and choices", "Rotation and casts",
                       "Deaths and damage", "Options and commands" }) do
    check("'" .. old .. "' is not on the rail", all[old] == nil, all[old])
end
local n = 0
for _ in pairs(UI.TAB_SUB or {}) do n = n + 1 end
check("one sub-label per internal key", n == 5, n)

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
        -- UPDATED task 10c: three spaces between tree and spec, as the look
        -- (Main.html; was "  ·  ")
        if hero and hero.name and t:find(hero.name .. "   ", 1, true) == 1 and not t:find("\194\183", 1, true) then
            head = w.__text
        end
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
