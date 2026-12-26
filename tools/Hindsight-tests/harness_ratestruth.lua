-- harness_ratestruth.lua
--
-- CAST RATES SAY WHAT THE ROWS SHOW (1.10.2).
--
-- 1. Rates to the first death (AE3, roadmap 1.2). A boss pull's rates
--    divide by time to the first death, so they count the casts made by
--    then - PLAYER_DEAD's snapshot (p.countsAtDeath), not p.counts, which
--    keeps every cast after a combat res. The owner's 10-24 Sszorak wipe
--    showed Dream Breath "8 per fight against 4.7" that way (PX1). A pull
--    saved before the snapshot takes back the casts timed after the death.
--    Tested against the snapshot, not castAt: castAt and counts differ on
--    17 of 24 saved pulls (the pre-pull splice).
-- 2. A proc counted through the old splice (J1) is not a rate row on a
--    pull saved before the fix: the client's own p.filtered says it was
--    set aside as not pressable. It is named as triggered (DE2).
-- 3. Which rows are cooldowns (PX21): top players' uses in their own
--    kill, not this pull's length; compared in uses "this pull" (AE11).
-- 4. The headline is true to the rows (PX1): a BELOW THEIR RANGE group,
--    counts of rows inside and outside the range, no green verdict.
-- 5. The healer footer does not claim overheal it cannot measure (PX2);
--    the healer table shows cooldowns before the rest (PX21).
-- Mutations that must fail: rates from p.counts after a death; the
-- splice-leak guard removed; membership by this pull's length; the
-- BELOW group removed; the old green "every ability is within" headline.

dofile("sweepstub.lua")
-- Release 1, task 9: this harness pins the 1.10.4 Execution or Build tab,
-- which Deep dive draws unchanged; Quick Wins in Focus is harness_quickwins'.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
local T = NS.T
local realPrint = print
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
print = function() end
NS.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

local TF = 1265991
S.M.set("IsPlayerSpell", function(id) return id ~= TF end)
S.M.set("IsSpellKnown", function(id) return id ~= TF end)
S.M.set("IsSpellKnownOrOverridesKnown", function() return false end)
NS.SpecKeyOverride = "Evoker:Preservation"
-- d = { p10, p25, p50, p75, p90, mad, n }
local prof = {
    runSeconds = 300,
    cpm = { ["101"] = 20, ["102"] = 1.0, ["103"] = 2.0, [tostring(TF)] = 18 },
    cpmDist = { ["101"] = { 18, 19, 20, 21, 22, 1, 20 }, ["102"] = { 0.8, 0.9, 1.0, 1.1, 1.2, 0.1, 20 },
                ["103"] = { 1.8, 1.9, 2.0, 2.1, 2.2, 0.1, 20 }, [tostring(TF)] = { 16, 17, 18, 19, 20, 1, 20 } },
}
local pull
local realHP, realSP = NS.HeroProfile, NS.SelectedPull
NS.HeroProfile = function() return prof, "Evoker:Preservation", { mode = "unsegmented" } end
NS.SelectedPull = function() return pull end
local function diff(p)
    pull = p
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    local out, why = NS.RotationDiff()
    local rows = {}
    for _, r in ipairs((out and out.ratesAll) or {}) do rows[r.id] = r end
    return out, rows, why
end
local function base(o)
    local p = { kind = "boss", label = "Fixture", specKey = "Evoker:Preservation", identity = 2,
                events = 100, duration = 120, counts = {}, seq = {} }
    for k, v in pairs(o or {}) do p[k] = v end
    return p
end

realPrint("rates to the first death (AE3)")
do
    local out, rows, why = diff(base({ diedAt = 60, activeDuration = 60,
        counts = { [101] = 40 }, countsAtDeath = { [101] = 20 } }))
    check("the diff runs", out ~= nil, why)
    check("a rate counts the casts to the death: 20 in 1 min = 20.0, not 40.0",
        rows[101] and math.abs(rows[101].mine - 20) < 1e-9, rows[101] and rows[101].mine)
    out, rows = diff(base({ diedAt = 60, activeDuration = 60, counts = { [101] = 40 },
        castAt = { 10, 20, 70, 80 }, castID = { 101, 101, 101, 101 } }))
    check("saved before the snapshot: the casts timed after the death come off (40 - 2)",
        rows[101] and math.abs(rows[101].mine - 38) < 1e-9, rows[101] and rows[101].mine)
    out, rows = diff(base({ kind = "key", diedAt = 60, activeDuration = 120,
        counts = { [101] = 40 }, countsAtDeath = { [101] = 20 } }))
    check("a key keeps the whole run (both sides are whole runs)",
        rows[101] and math.abs(rows[101].mine - 20) < 1e-9, rows[101] and rows[101].mine)
    out, rows = diff(base({ activeDuration = 120, counts = { [101] = 40 } }))
    check("no death: every cast", rows[101] and math.abs(rows[101].mine - 20) < 1e-9, rows[101] and rows[101].mine)
end

realPrint("a proc counted through the old splice (J1, DE2)")
do
    local out, rows = diff(base({ activeDuration = 120, counts = { [101] = 40, [TF] = 1 }, filtered = { [TF] = 63 } }))
    check("no Twin Flame rate row", rows[TF] == nil, rows[TF] and rows[TF].mine)
    local proc
    for _, e in ipairs((out and out.otherTree) or {}) do if e.id == TF then proc = e end end
    check("it is named with what the client set aside, as triggered", proc and proc.proc == true)
    out, rows = diff(base({ activeDuration = 120, counts = { [101] = 40, [TF] = 1 } }))
    check("an id the client never set aside stays a row (the guard reads the file, not a guess)", rows[TF] ~= nil)
end

realPrint("which rows are cooldowns (PX21)")
do
    -- 102: 1.0 a minute, 5 uses in their 5-minute kill: a cooldown.
    -- 103: 2.0 a minute, 10 uses in their kill: not, however short the pull.
    local _, rows = diff(base({ duration = 90, activeDuration = 90, counts = { [101] = 30, [102] = 1, [103] = 3 } }))
    check("a 5-use-a-kill ability is compared in uses", rows[102] and rows[102].perFight == true)
    check("a 10-use-a-kill ability is not, even on a 90 s wipe", rows[103] and not rows[103].perFight,
        rows[103] and tostring(rows[103].perFight))
    _, rows = diff(base({ duration = 600, activeDuration = 600, counts = { [101] = 200, [102] = 10, [103] = 20 } }))
    check("and a cooldown stays one on a 10-minute pull", rows[102] and rows[102].perFight == true,
        rows[102] and tostring(rows[102].perFight))
    check("its uses are this pull's (1.0 a minute x 10 minutes)", rows[102] and math.abs((rows[102].theirUses or 0) - 10) < 1e-9,
        rows[102] and rows[102].theirUses)
end
NS.HeroProfile, NS.SelectedPull, NS.SpecKeyOverride = realHP, realSP, nil

realPrint("the grouping rule (PX1, PX21)")
do
    local G = NS.UI.GroupRateRows
    local rows = {
        { id = 1, name = "In Line",  mine = 9, theirs = 9, p10 = 7, p90 = 11, n = 20, band = "within" },
        { id = 2, name = "Flagged",  mine = 5, theirs = 11, p10 = 9, p90 = 13, n = 20, band = "below" },
        { id = 3, name = "Low",      mine = 8, theirs = 11, p10 = 9, p90 = 13, n = 20, band = "below" },
        { id = 4, name = "Cooldown", mine = 1, theirs = 1, perFight = true, mineUses = 3, p10 = 1, p90 = 2, n = 20 },
    }
    local function order(healer)
        local o, where, cur = {}, {}, nil
        for _, e in ipairs(G(rows, { [2] = true }, healer)) do
            if e.header then o[#o + 1] = e.header; cur = e.header else where[e.rr.name] = cur end
        end
        return table.concat(o, "|"), where
    end
    local o, where = order(false)
    -- [A 1.10.3] ruling A4: WORTH A LOOK is retired (the lead card names
    -- the finding; its row keeps its group), and one order holds for every
    -- role: below and above open, then the folds. A cooldown a whole use
    -- outside its range is drawn with those two groups (E3), so a healer
    -- still meets an outside cooldown first; the rest fold under Cooldowns.
    check("a row below its range that is not a finding is BELOW THEIR RANGE, not IN LINE",
        where["Low"] == "Below their range", where["Low"])
    -- [A 1.10.3 fix2, D1] judge-plan section 13: the inside group's title
    -- is now "Inside their range, or within one cast of it", word for word
    local IN = "Inside their range, or within one cast of it"
    -- [A 1.10.4] 14.3: the Cooldowns group is retired; a cooldown inside
    -- its range is listed inside, after the per-minute rows
    check("the groups, in order", o == "Below their range|" .. IN, o)
    check("the cooldown inside its range is inside", where["Cooldown"] == IN, where["Cooldown"])
    o = order(true)
    check("a healer's table: the same order", o == "Below their range|" .. IN, o)
end

local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function drawWith(scene, patch)
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        patch(c)
        return c, w
    end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    NS.activeTab = "EXECUTION"
    local ok, err = pcall(NS.RefreshInner)
    if not ok then realPrint("  draw error: " .. tostring(err)) end
    local list = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then list[#list + 1] = w end
    end
    NS.RotationDiff = rd
    pcall(SlashCmdList.HINDSIGHT, "demo off")
    return list
end
local function hexOf(c) return T.hex(c, ""):sub(1, 10) end
-- Deep dive's record (the Deep dive cleanup, Dec 26): sections, folds, "?"
local function ddSec(q)
    for _, s in ipairs((NS.UI.ddDrawn or {}).sections or {}) do if s.question == q then return s end end
end
local function ddFold(k)
    for _, f in ipairs((NS.UI.ddDrawn or {}).folds or {}) do if f.key == k then return f end end
end
local function ddHelp()
    local t = {}
    for _, s in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
        for _, l in ipairs(s.help or {}) do t[#t + 1] = plain(l) end
    end
    return table.concat(t, "\n")
end

realPrint("the headline, drawn (PX1)")
do
    local rr = {
        { id = 101, name = "Alpha", mine = 9, theirs = 9, p10 = 7, p50 = 9, p90 = 11, n = 20, band = "within", kind = "typical" },
        { id = 102, name = "Beta", mine = 6, theirs = 9, p10 = 7, p50 = 9, p90 = 11, n = 20, band = "below", kind = "typical" },
        { id = 103, name = "Gamma", mine = 12, theirs = 9, p10 = 7, p50 = 9, p90 = 11, n = 20, band = "above", kind = "typical" },
        { id = 104, name = "Delta", mine = 3, theirs = 3, n = nil },
    }
    -- [A 1.10.3] castSamples = 20: the dps demo's bucket has 5 cast logs,
    -- E9 under ruling 1.3; this fixture is a compared pull. The headline is
    -- the counts line, which always draws (ruling 4 item 6, A4).
    -- UPDATED (Deep dive cleanup, Dec 26): the counts line left the page.
    -- The headline is section 2's answer (the rows below); above and inside
    -- are its folds, each with its count.
    local function answerOf(list)
        local s = ddSec(NS.UI.DD_Q.casting)
        local a = s and s.answer
        for _, w in ipairs(list) do if a and plain(w.__text) == a then return a, w end end
        return a, nil
    end
    local list = drawWith("dps", function(c) c.rates = {}; c.ratesAll = rr; c.ratesClean = true
        c.castSamples = 20; c.shortWindow = nil
        c.warnShort, c.allOver, c.otherBuild = nil, nil, nil end)
    local head, headW = answerOf(list)
    local fa, fi = ddFold("dd.exec.above"), ddFold("dd.exec.inside")
    check("a headline is drawn", head ~= nil and headW ~= nil, head)
    check("it does not claim every ability is within range", head and not head:find("every ability is within", 1, true), head)
    check("it counts the rows: 1 inside, 1 below, 1 above", head == "1 spell below top players' range: Beta."
        and fa and fa.count == 1 and fi and fi.count == 1, head)
    check("no green on it", headW and not headW.__text:find(hexOf(T.success), 1, true), headW and headW.__text)
    local below = false
    for _, id in ipairs((NS.UI.ddDrawn or {}).below or {}) do if id == 102 then below = true end end
    check("Beta sits under BELOW THEIR RANGE", below)
    list = drawWith("dps", function(c) c.rates = {}; c.ratesAll = { rr[1] }; c.ratesClean = true
        c.castSamples = 20; c.shortWindow = nil
        c.warnShort, c.allOver, c.otherBuild = nil, nil, nil end)
    head, headW = answerOf(list)
    fi = ddFold("dd.exec.inside")
    check("all inside: it says so, and still no green", head == "No spell is below top players' range."
        and fi and fi.count == 1 and headW and not headW.__text:find(hexOf(T.success), 1, true), head)
end

realPrint("re-derived: no comparison headline over a mixed reference; one card, one comparison")
do
    local rr = {
        { id = 101, name = "Alpha", mine = 9, theirs = 9, p10 = 7, p50 = 9, p90 = 11, n = 20, band = "within", kind = "typical" },
    }
    local list = drawWith("dps", function(c) c.rates = {}; c.ratesAll = rr; c.ratesClean = true
        c.warnShort, c.allOver, c.otherBuild = nil, nil, nil
        c.castSamples = 20; c.shortWindow = nil
        c.scores = { blended = true } end)
    -- [A 1.10.3] the headline is the counts line now (A4); a mixed
    -- reference is not compared (E8), so none is drawn
    local head = false
    for _, w in ipairs(list) do
        if plain(w.__text):find("^%d+ below \194\183 %d+ above \194\183 %d+ inside$") then head = true end
    end
    check("a mixed reference ('shown for reference, not compared') gets no comparison headline", not head)
    -- fix1 item 2 (judge §3a): the old caption denied a "combined score",
    -- which still puts grading in the reader's head (ruling 7.3's word
    -- rule). Expected text changed to the judge's wording.
    list = drawWith("healer", function(c) c.overhealUnavailable = true end)
    local one, odd = false, false
    for _, w in ipairs(list) do
        local t = plain(w.__text)
        if t == "One comparison with top players' range." then one = true end
        if t:find("One independent comparison", 1, true) then odd = true end
    end
    -- [A 1.10.4] 14.2: one card spans the content width with no caption
    -- ("One comparison with top players' range." had nothing to add up)
    check("a single card carries no caption (14.2)", not one and not odd)
    for _, scene in ipairs({ "dps", "tank", "healer" }) do
        list = drawWith(scene, function(c) end)
        local many, scoreWord = false, nil
        for _, w in ipairs(list) do
            local t = plain(w.__text)
            if t:find("comparisons with top players' range. Each measures a different thing,"
                .. " and they are not added together.", 1, true) then many = true end
            if t:lower():find("score", 1, true) then scoreWord = t end
        end
        check(scene .. ": no 'score' anywhere on the Execution tab, not even denied", scoreWord == nil, scoreWord)
        -- RETIRED (Deep dive cleanup, Dec 26): THE EVIDENCE cards left the
        -- page, so no caption about adding them together is drawn
        if scene ~= "healer" then
            check(scene .. ": no cards, so no caption about adding them together", not many)
        end
    end
end

realPrint("per-fight rows read 'this pull' (AE11)")
do
    local list = drawWith("healer", function(c) end)
    local fight, thisPull, cooldowns = false, false, false
    for _, w in ipairs(list) do
        local t = plain(w.__text)
        if t:find("/fight", 1, true) then fight = true end
        if t:find("this pull", 1, true) then thisPull = true end
        if t:find("^Cooldowns \194\183 %d+$") then cooldowns = true end   -- [A 1.10.3] the fold (A4)
    end
    -- [A 1.10.4] 14.3: the Cooldowns fold is retired
    check("the healer demo draws no Cooldowns fold (14.3)", not cooldowns)
    check("no '/fight' anywhere on the tab", not fight)
    -- UPDATED (Deep dive cleanup): the unit caption is section 2's "?"
    check("a per-fight row says 'this pull'", thisPull or ddHelp():find("uses this pull", 1, true) ~= nil)
end

realPrint("the healer footer (PX2)")
do
    -- UPDATED (Deep dive cleanup): the footer is "Do you stop casting?"'s
    -- "?", word for word, beside the healing line it explains
    local list = drawWith("healer", function(c) c.overhealUnavailable = true end)
    local foot
    for l in (ddHelp() .. "\n"):gmatch("(.-)\n") do
        if l:find("^This sees what you cast") then foot = l end
    end
    check("the footer is drawn", foot ~= nil)
    check("it does not claim overheal it cannot measure", foot and not foot:lower():find("overheal", 1, true), foot)
    list = drawWith("healer", function(c) c.overhealUnavailable = nil end)
    foot = nil
    for l in (ddHelp() .. "\n"):gmatch("(.-)\n") do
        if l:find("^This sees what you cast") then foot = l end
    end
    check("where overheal is measured, it may say so", foot and foot:find("overheal", 1, true), foot)
end

print = realPrint
print(failed == 0 and "harness_ratestruth: PASS" or ("harness_ratestruth: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
