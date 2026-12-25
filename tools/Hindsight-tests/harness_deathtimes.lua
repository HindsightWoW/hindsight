-- harness_deathtimes.lua
--
-- A DEATH SAYS WHEN, AND A COUNT SAYS OUT OF WHAT (PX14, PX16), AND "A
-- DEFENSIVE WAS AVAILABLE" CARRIES NO VERDICT COLOUR.
--
-- Survival printed "117" over "DEATHS IN PULLS" beside "124" over
-- "PULLS" - two tiles the reader had to divide - and YOUR LAST DEATH
-- never said when in the pull it came: "7:41 into a 7:43 wipe" is a
-- different story from "0:40 into a 7:43 wipe". PULL BY PULL said
-- "1 death" with no time. "a defensive was available" was drawn in the
-- reference blue, the colour of top players' numbers, which made a fact
-- about the player's cooldowns read like the reference's verdict.
-- Rules checked on the demo's healer, tank, DPS and key scenes:
--   * the deaths tile names its denominator: "DEATHS IN <n> PULLS"
--     (or RUNS), n equal to the pulls tile;
--   * YOUR LAST DEATH says "m:ss into a m:ss wipe/kill", the pull length
--     equal to that pull's TIME in PULL BY PULL;
--   * a PULL BY PULL death cell says when ("1 death at m:ss");
--   * "a defensive was available" is not drawn in the reference,
--     success, warning or danger colour.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
NS.Print = function() end
local emit = print
local failed = 0
local function check(name, cond, got)
    if cond then emit("  ok    " .. name)
    else
        failed = failed + 1
        emit(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

-- UPDATED 1.10.3 (ruling 009, B7): "Pull by pull" and "What hit you
-- most" are shared T.Folds, folded by default. This file checks their
-- rows, so it opens both for every draw (the widget's own way in).
do
    local fo = NS.T.FoldOpen
    NS.T.FoldOpen = function(k, d)
        if k == "surv.pulls" or k == "surv.hityou" then return true end
        return fo(k, d)
    end
end
local T = NS.T
local function plain(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function hexOf(c)
    return (T.hex(c, ""):match("^|c(%x%x%x%x%x%x%x%x)") or "?"):lower()
end
local function draw()
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" then w.__text = "" end
    end
    NS.activeTab = "SURVIVAL"
    local ok, err = pcall(NS.RefreshInner)
    if not ok then emit("  draw error: " .. tostring(err)) end
    local raw, txt = {}, {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            raw[#raw + 1] = w.__text
            txt[#txt + 1] = plain(w.__text)
        end
    end
    return raw, "\n" .. table.concat(txt, "\n") .. "\n"
end

local cleanCells, cleanGreen = 0, 0
for _, scene in ipairs({ "healer", "tank", "dps", "key" }) do
    NS.DemoToggle(scene)
    local raw, txt = draw()
    local unit = (scene == "key") and "runs?" or "pulls?"
    -- UPDATED 1.10.3 (judge section 13, D3): a boss pull's tiles name the
    -- difficulty they count, "{D} PULLS" and "DEATHS IN {n} {D} PULLS".
    -- UPDATED task 10c: one line each, in sentence case: "Mythic pulls",
    -- "deaths in {n} Mythic pulls"
    if scene ~= "key" then unit = "Mythic pulls?" end
    -- UPDATED Dec 23 (owner): the tiles are one sentence, "22 deaths in 21
    -- pulls tonight. 6 causes killed you twice or more."; the deaths still
    -- name their denominator in it
    local nPulls = txt:match("\n%d+ deaths? in (%d+) " .. unit .. "[ .][^\n]*\n")
    check(scene .. ": the deaths tile names its denominator", nPulls ~= nil,
        (nPulls or "?") .. " / " .. (txt:match("\n(%d+ deaths? in[^\n]*)\n") or "no deaths tile"))
    if scene ~= "key" then
        local at, len, word = txt:match("YOUR LAST DEATH  \194\183  (%d+:%d%d) INTO A (%d+:%d%d) (%a+)")
        word = word and word:lower()
        check(scene .. ": the last death says when, and in how long a pull",
            at ~= nil and (word == "wipe" or word == "kill" or word == "pull"),
            txt:match("\n(YOUR LAST DEATH[^\n]*)\n"))
        -- the same pull's length in PULL BY PULL (its newest row)
        local firstTime = txt:match("\nPull %d+\n(%d+:%d%d)\n")
        check(scene .. ": that length matches the pull's TIME in PULL BY PULL",
            len ~= nil and len == firstTime, (len or "?") .. " vs " .. (firstTime or "?"))
        check(scene .. ": a pull's death cell says when",
            txt:find("\n%d+ deaths? at %d+:%d%d\n") ~= nil
                or txt:find("\n%d+ deaths?, first at %d+:%d%d\n") ~= nil,
            txt:match("\n(%d+ deaths?[^\n]*)\n"))
    end
    local defRow
    for _, t in ipairs(raw) do
        if plain(t):find("a defensive was available", 1, true) then defRow = t end
    end
    if defRow then
        local bad = {}
        for _, tok in ipairs({ "reference", "success", "warning", "danger", "kill", "cost", "info" }) do
            if T[tok] and defRow:lower():find("|c" .. hexOf(T[tok]) .. "a defensive", 1, true) then
                bad[#bad + 1] = tok
            end
        end
        check(scene .. ": 'a defensive was available' carries no verdict colour", #bad == 0,
            table.concat(bad, ","))
    end
    -- PULL BY PULL "clean" (judge 1.10.2 nit): green is for a kill or "in
    -- line" (UI_PRINCIPLES), and "clean" is neither - neutral text.
    -- UPDATED 1.10.4 (judge 14.9): the cell reads "no deaths"; same rule.
    for _, t in ipairs(raw) do
        if plain(t) == "no deaths" then
            cleanCells = cleanCells + 1
            if t:lower():find("|c" .. hexOf(T.success), 1, true)
               or t:lower():find("|c" .. hexOf(T.kill), 1, true) then
                cleanGreen = cleanGreen + 1
            end
        end
    end
    NS.DemoToggle("off")
end
check("PULL BY PULL draws 'no deaths' cells (fixture)", cleanCells > 0, cleanCells)
check("and none in a verdict green", cleanGreen == 0, cleanGreen .. " of " .. cleanCells)
-- Its twin on the Overview: RECENT PULLS "no deaths", same rule.
do
    local nd, green = 0, 0
    for _, scene in ipairs({ "healer", "tank", "dps" }) do
        NS.DemoToggle(scene)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = "OVERVIEW"
        pcall(NS.RefreshInner)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and plain(w.__text) == "no deaths" then
                nd = nd + 1
                if w.__text:lower():find("|c" .. hexOf(T.success), 1, true)
                   or w.__text:lower():find("|c" .. hexOf(T.kill), 1, true) then green = green + 1 end
            end
        end
        NS.DemoToggle("off")
    end
    check("RECENT PULLS draws 'no deaths' cells (fixture)", nd > 0, nd)
    check("and none in a verdict green", green == 0, green .. " of " .. nd)
end

emit(failed == 0 and "harness_deathtimes: all passed"
    or ("harness_deathtimes: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
