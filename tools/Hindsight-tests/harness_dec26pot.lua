-- harness_dec26pot.lua
--
-- The owner's in-game screenshots, Dec 26 (Ula'tek Mythic, Preservation),
-- screenshot fix 13, on made-up data: "Light's Potential, Lightfused Mana
-- Potion" sat under "Cast by top players and not available to you", but a
-- potion is always available. A consumable (GameLists' consumables) that
-- top players use on this boss (the build's useFair) and you didn't gets
-- its own line in Casting: "Top players use Light's Potential. You didn't."
-- Elsewhere it stays where it was.
--   5. (owner, Dec 26, after 5b0e1b9) the fold's summary groups by nouns,
--      "2 you don't have, 1 consumable"; Soulcoiler Ritual Vessel's 1291894
--      is left out as its proc is; Freightrunner's Flask is a trinket, not
--      a consumable, so it stays "you don't have it"

local P = dofile("b_prelude.lua")
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local NS, T, check = P.NS, P.T, P.check
local quiet = function() end
if NS.Frame then NS.Frame:Show() end
local realFO = T.FoldOpen
T.FoldOpen = function() return true end
print = quiet; NS.DemoToggle("dps"); print = P.realPrint

local POT, MANA, OTHER = 1236616, 1236648, 9398
check("GameLists: both potions are consumables", NS.GameLists.consumables[POT] == "potion"
    and NS.GameLists.consumables[MANA] == "potion")

local realRD = NS.RotationDiff
-- the spells "Not compared, and why" tags "you don't have it", as one line
local function notHave()
    local out = {}
    for _, it in ipairs(((NS.UI or {}).ddDrawn or {}).notCompared or {}) do
        if it.tag == "you don't have it" then out[#out + 1] = tostring(it.name) end
    end
    return table.concat(out, ", ")
end
-- a row's reason tag in "Not compared, and why", by name
local function tagOf(name)
    for _, it in ipairs(((NS.UI or {}).ddDrawn or {}).notCompared or {}) do
        if it.name == name then return it.tag end
    end
    return nil
end
local function draw(other, notDec)
    NS.RotationDiff = function(...)
        local d, why = realRD(...)
        if type(d) ~= "table" then return d, why end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        c.otherTree = other
        if notDec then c.notDecisions = notDec end
        return c, why
    end
    local t = P.draw("EXECUTION")
    NS.RotationDiff = realRD
    return t
end

print("1. a potion top players use here, and you didn't: its own line")
do
    local t = draw({
        { id = POT, name = "Light's Potential", theirs = 0.2, consumable = true, topUse = true },
        { id = MANA, name = "Lightfused Mana Potion", theirs = 0.1, consumable = true },
        { id = OTHER, name = "Other Tree Spell", theirs = 2 },
    })
    check("\"Top players use Light's Potential. You didn't.\"", t:find("\nTop players use Light's Potential. You didn't.\n", 1, true) ~= nil)
    -- REWRITTEN (owner, Dec 26, after 5b0e1b9): the summary's labels are
    -- nouns, "1 you don't have" (was "1 you don't have it", the row's tag);
    -- the demo's own groups come first
    local summ = table.concat(((NS.UI or {}).ddDrawn or {}).ncSummary or {}, ", ")
    check("the fold counts what it lists: 1 you don't have, 1 consumable", (", " .. summ .. ","):find(", 1 you don't have,", 1, true)
        ~= nil and (", " .. summ .. ","):find(", 1 consumable,", 1, true) ~= nil and not summ:find("have it", 1, true), summ)
    -- UPDATED the Deep dive cleanup (owner, Dec 26): "Cast by top players and
    -- not available to you" is a row each in the folded "Not compared, and
    -- why", tagged "you don't have it"; read from those rows
    local na = notHave()
    check("and it is no longer \"not available to you\"", not na:find("Light's Potential", 1, true), na)
    -- REWRITTEN (owner's review of cd1916b): a consumable never reads "you
    -- don't have it". The mana potion, not fair to say here and with no
    -- count of users, reads "top players vary too much" (was: stayed under
    -- "you don't have it")
    check("the mana potion is never \"you don't have it\"", not na:find("Lightfused Mana Potion", 1, true), na)
    check("it reads \"top players vary too much\"", tagOf("Lightfused Mana Potion") == "top players vary too much",
        tagOf("Lightfused Mana Potion"))
    check("a spell of the other hero tree stays where it was", na:find("Other Tree Spell", 1, true) ~= nil, na)
    check("no \"Top players use\" line for the mana potion", not t:find("Top players use Lightfused", 1, true))
    -- with the reference's count of top players' logs that used it
    draw({ { id = MANA, name = "Lightfused Mana Potion", theirs = 0.1, consumable = true, users = 3 } })
    local tg = tagOf("Lightfused Mana Potion")
    check("with a count: \"3 of N top players use it\"", tg ~= nil and tg:match("^3 of %d+ top players use it$") ~= nil, tg)
    draw({ { id = MANA, name = "Lightfused Mana Potion", theirs = 0.1, consumable = true, users = 999 } })
    check("a count over the logs: \"top players vary too much\"", tagOf("Lightfused Mana Potion") == "top players vary too much",
        tagOf("Lightfused Mana Potion"))
end

print("2. used this pull (the client set it aside): no \"You didn't\"")
do
    local t = draw({ { id = POT, name = "Light's Potential", theirs = 0.2, consumable = true, topUse = true, proc = true } })
    check("no \"You didn't\" when you used it", not t:find("Top players use Light's Potential", 1, true))
end

print("3. where the check didn't pass: as before")
do
    local t = draw({ { id = POT, name = "Light's Potential", theirs = 0.2, consumable = true } })
    check("no line", not t:find("Top players use", 1, true))
    -- REWRITTEN (owner's review of cd1916b): never "you don't have it"
    -- (was: still under not available)
    check("never \"you don't have it\"", not notHave():find("Light's Potential", 1, true), notHave())
    check("it reads \"top players vary too much\"", tagOf("Light's Potential") == "top players vary too much",
        tagOf("Light's Potential"))
end

print("4. Rotation marks the entry from the profile")
do
    local src = io.open("Hindsight/Rotation.lua"):read("*a")
    check("a consumable entry carries topUse from prof.useFair",
        src:find('e.topUse = (type(prof.useFair) == "table" and prof.useFair[tostring(id)] == true) or nil', 1, true) ~= nil)
    -- owner's review of cd1916b: how many of top players' logs used it,
    -- the build's own count (cpmDist's seventh figure)
    check("and users from prof.cpmDist's count of logs", src:find('e.users = type(d) == "table" and tonumber(d[7]) or nil', 1, true) ~= nil)
end

print("5. the summary's nouns, a trinket's own proc id, and a trinket that isn't a consumable")
do
    local VESSEL, FLASK = 1291894, 1250533
    check("Freightrunner's Flask (1250533) isn't a consumable: a trinket", NS.GameLists.consumables[FLASK] == nil)
    local nLogs
    draw({ { id = OTHER, name = "Other Tree Spell", theirs = 2 },
        { id = FLASK, name = "Freightrunner's Flask", theirs = 0.67 },
        { id = 9397, name = "Another Spell", theirs = 1 },
        { id = MANA, name = "Lightfused Mana Potion", theirs = 0.1, consumable = true, users = 10 } },
        { { id = VESSEL, name = "Soulcoiler Ritual Vessel", kind = "triggered", theirs = 0.42, mine = 0.6 } })
    local dd = (NS.UI or {}).ddDrawn or {}
    check("Freightrunner's Flask reads \"you don't have it\"", tagOf("Freightrunner's Flask") == "you don't have it",
        tagOf("Freightrunner's Flask"))
    local tg = tagOf("Lightfused Mana Potion") or ""
    nLogs = tonumber(tg:match("^10 of (%d+) top players use it$"))
    check("the potion: \"10 of N top players use it\"", nLogs ~= nil, tg)
    local s = table.concat(dd.ncSummary or {}, ", ")
    check("the summary groups by nouns: \"... 3 you don't have, 1 consumable\"", s:find(", 3 you don't have, 1 consumable$") ~= nil, s)
    check("no reason's own words in it", not s:find("have it", 1, true) and not s:find("use it", 1, true), s)
    check("never a number then a reason's number (\"1 10 of 20\")", not s:find("%d+ %d+ of"), s)
    local left
    for _, it in ipairs(dd.ncLeftOut or {}) do if it.id == VESSEL then left = it end end
    check("Soulcoiler Ritual Vessel is left out, as a proc: \"fires by itself\"", left ~= nil
        and left.tag == "fires by itself" and tagOf("Soulcoiler Ritual Vessel") == nil, left and left.tag)
    -- two consumables: the plural
    draw({ { id = MANA, name = "Lightfused Mana Potion", theirs = 0.1, consumable = true, users = 10 },
        { id = POT, name = "Light's Potential", theirs = 0.2, consumable = true } })
    s = table.concat(((NS.UI or {}).ddDrawn or {}).ncSummary or {}, ", ")
    check("two: \"2 consumables\"", s:find(", 2 consumables$") ~= nil, s)
end

T.FoldOpen = realFO
print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.done("harness_dec26pot")
