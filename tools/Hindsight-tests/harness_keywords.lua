-- harness_keywords.lua
--
-- A KEY IS A RUN IN A DUNGEON (owner, after task 10c). Deep dive said "on
-- this boss" and "pull" on a key: "What killed you most often on this
-- boss", "Last pull on this boss", "Your own pull only". On every key demo,
-- every Deep dive tab says "in this dungeon" and "run" instead; a boss demo
-- keeps "on this boss" and "pull". TONIGHT's session rows count the night,
-- and "Boss pulls" are the bosses inside the key: both stay.
--
-- And the Opener tile in plain words: no "parses", no "positions".

local P = dofile("b_prelude.lua")
local NS, check, plain = P.NS, P.check, P.plain
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local TABS = { "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL" }
local HELP = {}
local function screen(tab)
    HindsightCharDB.view = "deep"
    local s = plain(P.draw(tab))
    -- the page's "?" lines (the Deep dive cleanup moved its notes there)
    local h = {}
    for _, sec in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
        for _, l in ipairs(sec.help or {}) do h[#h + 1] = plain(l) end
    end
    HELP[tab] = table.concat(h, "\n")
    return s
end

-- the lines a key may still have: the night's session, the bosses in it
local NIGHT = { "^%d+ pulls?$", "between pulls$", "^Boss pulls$" }
local function nightLine(l)
    for _, p in ipairs(NIGHT) do if l:find(p) then return true end end
    return false
end

print("1. a key says dungeon and run")
for _, d in ipairs({ "dps key", "healer key", "tank key" }) do
    print = quiet; NS.DemoToggle(d); print = P.realPrint
    check(d .. ": a key is selected (fixture sanity)", (NS.SelectedEncounter() or {}).kind == "dungeon")
    local bad, all = nil, {}
    for _, tab in ipairs(TABS) do
        local s = screen(tab)
        all[tab] = s
        for line in (s .. "\n"):gmatch("(.-)\n") do
            local l = line:gsub("^%s+", ""):gsub("%s+$", "")
            local low = l:lower()
            if (low:find("this boss") or low:find("pull")) and not nightLine(l) then
                bad = bad or (tab .. ": " .. l)
            end
        end
    end
    check(d .. ": no \"this boss\" and no \"pull\" outside the night's rows", bad == nil, bad)
    check(d .. ": the last run is \"Last run in this dungeon\"", all.OVERVIEW:find("Last run in this dungeon", 1, true) ~= nil)
    check(d .. ": the deaths list is \"in this dungeon\"",
        all.SURVIVAL:find("WHAT KILLED YOU MOST OFTEN IN THIS DUNGEON", 1, true) ~= nil
        or all.SURVIVAL:find("DEATHS BY CAUSE", 1, true) ~= nil)
    -- UPDATED (Deep dive cleanup): the unit caption is in the "?"
    check(d .. ": the casting rows are \"this run\"",
        HELP.EXECUTION:find("uses this run", 1, true) ~= nil or all.EXECUTION:find("Casting isn't compared on this run", 1, true) ~= nil)
    check(d .. ": and the \"?\" never says pull", not HELP.EXECUTION:lower():find("this pull", 1, true), HELP.EXECUTION)
end

print("2. a boss keeps boss and pull")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    check("a boss is selected (fixture sanity)", (NS.SelectedEncounter() or {}).kind ~= "dungeon")
    local ov, ex = screen("OVERVIEW"), screen("EXECUTION")
    local sv = screen("SURVIVAL")
    -- UPDATED (Deep dive cleanup, Dec 26): "Last pull on this boss" was
    -- the Overview card, "Your own pull only" the CASTING PATTERN caption
    -- and "WHAT KILLED YOU MOST OFTEN ON THIS BOSS" a Stay Alive section:
    -- all three left the page. A boss still says boss and pull: Coach
    -- Summary's pulls, the unit caption (now in the "?"), and Stay Alive's
    -- third question.
    local exh = HELP.EXECUTION
    -- REWRITTEN (death history 1, owner, Dec 27): the answer names the
    -- pulls it counts, as Stay Alive does ("of 3 Mythic pulls", "... on
    -- Monday"): still pulls, never runs
    check("\"Every pull, newest first\" counts pulls", ov:find("Every pull, newest first", 1, true) ~= nil
        and ov:find("Your death counted on %d+ of %d+ %a* ?pulls?[%a ]*%.") ~= nil)
    check("\"uses this pull\"", exh:find("uses this pull", 1, true) ~= nil)
    check("\"on this boss\"", sv:find("When do top players defend on this boss?", 1, true) ~= nil)
    check("no \"this run\" on a boss", not (ov .. ex .. sv):find("this run", 1, true))
end

print("3. Execution's own sentences: \"this run\" in a key, \"this pull\" on a boss")
do
    local base = { kind = "key", window = 600 }
    check("the helper is there", type(NS.ExecutionOnThis) == "function")
    check("a key's sentence says run", NS.ExecutionOnThis(base, "Casting isn't compared on this pull")
        == "Casting isn't compared on this run")
    check("a boss's sentence says pull", NS.ExecutionOnThis({ kind = "boss" }, "Casting isn't compared on this pull")
        == "Casting isn't compared on this pull")
end

print("4. the Opener tile in plain words")
for _, d in ipairs({ "dps", "healer", "tank" }) do
    print = quiet; NS.DemoToggle(d); print = P.realPrint
    local ex = screen("EXECUTION")
    -- the damage example draws the Opener tile; the healer and tank
    -- examples draw other tiles, and are checked for the old words only
    -- RETIRED (Deep dive cleanup, Dec 26): the Opener tile left the Casting
    -- page. Its words are still checked through NS.OpenerDetail (5.), and
    -- the old small line must not come back
    if d == "dps" then
        check(d .. ": not the old small line", not ex:find("exact,", 1, true) and not ex:find("one cast off", 1, true))
    end
    check(d .. ": no \"parses\"", not ex:lower():find("parses", 1, true))
    check(d .. ": no \"positions\"", not ex:lower():find("positions", 1, true))
end
print = quiet; NS.DemoToggle("off"); print = P.realPrint

-- the tile shows this line when there are no cast logs to name
print("5. the Opener tile's small line")
check("one early or late", NS.OpenerDetail(4, 1, 6) == "4 of 6, plus 1 that was one cast early or late",
    NS.OpenerDetail(4, 1, 6))
check("two early or late", NS.OpenerDetail(3, 2, 6) == "3 of 6, plus 2 that were one cast early or late",
    NS.OpenerDetail(3, 2, 6))
check("none early or late", NS.OpenerDetail(5, 0, 6) == "5 of 6 opening casts matched", NS.OpenerDetail(5, 0, 6))

P.done("harness_keywords")
