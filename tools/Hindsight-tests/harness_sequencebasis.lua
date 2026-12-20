-- harness_sequencebasis.lua
--
-- SEQUENCE PATTERNS SAYS WHAT ITS PERCENTAGES REST ON (fix1 item 12;
-- approved item 1.8, rule 4).
--
-- A row read "after Verdant Embrace ... 0%  100%" with nothing saying how
-- many logs or casts it rests on. Now:
--   * one muted line under the header: "Share of casts, pooled across N
--     top players' cast logs." - N is the profile's castSamples;
--   * each row: "of your N casts" - N is the player's own casts of A that
--     were followed by another cast (the pull's p.trans[A], summed).
-- Per-row "logs with A" waits for the generator (judge item 19).
-- Mutations that must fail: the basis line removed; the row count taken
-- from anything but the pull's own transitions.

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

local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

realPrint("the healer demo")
NS.DemoToggle("healer")
local p = NS.SelectedPull and NS.SelectedPull() or HindsightCharDB.lastPull
-- The demo pull carries no p.trans (Demo.lua builds none, so the demo
-- never draws this section). Built here from the pull's own cast order,
-- exactly as NoteCast counts it: each cast after the one before.
check("the demo pull has a cast order (fixture sanity)", p and p.castID and #p.castID > 10, p and p.castID and #p.castID)
if p and p.castID and not p.trans then
    p.trans = {}
    for i = 2, #p.castID do
        local a, b = p.castID[i - 1], p.castID[i]
        p.trans[a] = p.trans[a] or {}
        p.trans[a][b] = (p.trans[a][b] or 0) + 1
    end
end
if NS.InvalidateDiff then NS.InvalidateDiff("seqbasis") end
local d = NS.RotationDiff() or {}
local prof = NS.CastProfile and select(1, NS.CastProfile())
check("the demo has sequence rows (fixture sanity)", d.follows and #d.follows > 0, d.follows and #d.follows)
check("and a cast-log count (fixture sanity)", tonumber(d.castSamples) and d.castSamples > 0, d.castSamples)
check("the count is the profile's castSamples", prof and tonumber(d.castSamples) == tonumber(prof.castSamples or prof.openerSamples),
    tostring(d.castSamples) .. " vs " .. tostring(prof and prof.castSamples))

-- the player's own casts of A followed by another cast, from the pull
local function ownN(aID)
    local t = (p and p.trans) or {}
    local mine = t[aID]
    if not mine then
        for k, v in pairs(t) do if NS.Canon and NS.Canon(k) == aID then mine = v end end
    end
    local n = 0
    for _, c in pairs(mine or {}) do n = n + c end
    return n
end
local okN = true
for _, fu in ipairs(d.follows or {}) do
    if fu.myN ~= ownN(fu.aID) or (fu.myN or 0) < 1 then okN = false end
end
check("each row carries your own count of A, from the pull", okN,
    d.follows and d.follows[1] and (tostring(d.follows[1].myN) .. " vs " .. ownN(d.follows[1].aID)))

for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
NS.activeTab = "EXECUTION"
-- [A 1.10.3] ruling A4: the section is the fold "What you cast after
-- what"; its line names the cast logs, and its rows draw when it is open
NS.T.SetFold("exec.sequences", true)
local ok, err = pcall(NS.RefreshInner)
check("the tab draws", ok, err)
local list = {}
for _, w in ipairs(S.widgets) do
    if w.__kind == "FontString" and w.__shown and w.__text ~= "" then list[#list + 1] = w end
end
local head, basis, basisW
for i, w in ipairs(list) do
    local t = plain(w.__text)
    if t:find("^What you cast after what") then head = i end
    if head and not basis and i > head and t:find("^Share of casts, pooled across") then basis, basisW = t, w end
end
check("SEQUENCE PATTERNS is drawn (the fold, 1.10.3)", head ~= nil)
local want = string.format("Share of casts, pooled across %d top players' cast logs.", tonumber(d.castSamples) or -1)
check("one line under the header names the cast logs", basis == want, basis)
-- UPDATED task 10c: it is the fold's line naming what it holds, and the
-- restyled fold draws that line in secondary text (T.text2), as Focus's
-- quiet lines; never a figure's colour
check("in muted text", basisW and basisW.__text:find(T.hex(T.text2, ""):sub(1, 10), 1, true) == 1
    and not basisW.__text:find(T.hex(T.gold, ""):sub(1, 10), 1, true), basisW and basisW.__text)
local rowsSeen, rowsOK = 0, true
for _, fu in ipairs(d.follows or {}) do
    if rowsSeen >= 5 then break end
    rowsSeen = rowsSeen + 1
    local needle = string.format("of your %d casts", fu.myN or -1)
    local found = false
    for _, w in ipairs(list) do
        local t = plain(w.__text)
        if t:find(needle, 1, true) and t:find(tostring(fu.mine) .. "%", 1, true) then found = true end
    end
    if not found then rowsOK = false end
end
check("each drawn row says 'of your N casts' beside your share", rowsSeen > 0 and rowsOK)

-- One cast log (25 set A fixtures: thin hero buckets): the line still says
-- what it is compared with, in the singular ("1 top players' cast logs"
-- is wrong, and "1 top player's cast log" named no comparison - sim rule 3).
do
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local dd, w = rd(...)
        if type(dd) ~= "table" then return dd, w end
        local c = {}
        for k, v in pairs(dd) do c[k] = v end
        c.castSamples = 1
        return c, w
    end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if NS.InvalidateDiff then NS.InvalidateDiff("seqbasis1") end
    pcall(NS.RefreshInner)
    local one
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text):find("^Share of casts") then one = plain(w.__text) end
    end
    NS.RotationDiff = rd
    -- [A 1.10.3] ruling 5 and A8: the sequence 10-log floor. One cast log
    -- is "Too few logs to say (1)", on the fold's own line, and no rows.
    local tooFew
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text) == "Too few logs to say (1)" then tooFew = true end
    end
    check("one cast log: said in the singular, against the reference", tooFew and one == nil, one)
end

-- 10d (the owner's screenshots): enough logs and nothing to show drew a
-- fold that said "0" and opened on nothing. Now there is no fold at all;
-- too few logs still draws it, saying so.
do
    local rd = NS.RotationDiff
    local function withFollows(n, follows)
        NS.RotationDiff = function(...)
            local dd, w = rd(...)
            if type(dd) ~= "table" then return dd, w end
            local c = {}
            for k, v in pairs(dd) do c[k] = v end
            c.castSamples, c.follows = n, follows
            return c, w
        end
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        if NS.InvalidateDiff then NS.InvalidateDiff("seqempty") end
        local okD = pcall(NS.RefreshInner)
        NS.RotationDiff = rd
        local fold = 0
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and plain(w.__text):find("^What you cast after what") then fold = fold + 1 end
        end
        return okD, fold
    end
    local okE, foldE = withFollows(20, {})
    check("an empty 'What you cast after what' draws no fold", okE and foldE == 0, foldE)
    local okF, foldF = withFollows(20, d.follows)
    check("... and with rows, the fold is drawn (fixture sanity)", okF and foldF == 1, foldF)
    local okN, foldN = withFollows(20, nil)
    check("no follows at all: no fold, no error", okN and foldN == 0, foldN)
end
NS.DemoOff()

print = realPrint
print(failed == 0 and "harness_sequencebasis: PASS" or ("harness_sequencebasis: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
