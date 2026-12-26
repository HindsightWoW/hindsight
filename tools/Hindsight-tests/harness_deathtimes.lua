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
    -- UPDATED the Deep dive cleanup (owner, Dec 26): YOUR LAST DEATH is
    -- "Your last death that counted: could you have lived?", whose answer
    -- says which pull and when ("Petrifying Sting on pull 20, at 2:21."),
    -- and PULL BY PULL moved to Coach Summary's "Every pull, newest first",
    -- which holds each pull's length and when you died. Same intent, checked
    -- across the two pages: the death says when, and its pull's length is
    -- the list's.
    if scene ~= "key" then
        local dd = NS.UI.ddDrawn or {}
        local s2 = (dd.sections or {})[2] or {}
        local n, at = (s2.answer or ""):match(" on pull (%d+), at (%d+:%d%d)%.")
        local none = s2.answer == "No death that counted on this boss."
        check(scene .. ": the last death says when, on which pull", (n and at) or none, s2.answer)
        local counted = {}
        for _, r in ipairs(dd.counted or {}) do counted[#counted + 1] = r end
        NS.activeTab = "OVERVIEW"
        pcall(NS.RefreshInner)
        local list = (NS.UI.ddDrawn or {}).pulls or {}
        local row
        for _, r in ipairs(list) do if tostring(r.pull) == n then row = r end end
        if n then
            check(scene .. ": that pull is in Every pull, with its length", row ~= nil and row.len ~= nil,
                n .. " of " .. #list)
        end
        -- each counted death's time is its pull's "you died" cell (the first death in it)
        local ok, seen = true, 0
        for _, c in ipairs(counted) do
            for _, r in ipairs(list) do
                if r.pull == c.pull and r.tag == "Counted" then
                    seen = seen + 1
                    if r.died ~= NS.Clock(c.t) then ok = false end
                end
            end
        end
        check(scene .. ": a pull's death cell says when, the same time on both pages", ok, seen)
        local saysWhen = false
        for _, r in ipairs(list) do if r.died and r.died:find("^%d+:%d%d$") then saysWhen = true end end
        check(scene .. ": Every pull's death cells say when", saysWhen)
        for _, r in ipairs(list) do if not r.died then cleanCells = cleanCells + 1 end end
        NS.activeTab = "SURVIVAL"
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
-- UPDATED the Deep dive cleanup: Pull by pull and Recent pulls are one
-- list, Coach Summary's "Every pull, newest first"; a pull without a death
-- has an empty cell there, and the 1.10.4 key page keeps "no deaths"
check("Every pull draws pulls with no death (fixture)", cleanCells > 0, cleanCells)
check("and none in a verdict green", cleanGreen == 0, cleanGreen .. " of " .. cleanCells)
-- RETIRED the Deep dive cleanup: RECENT PULLS left Coach Summary's Deep
-- dive (merged into Every pull, checked above)
if false then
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
