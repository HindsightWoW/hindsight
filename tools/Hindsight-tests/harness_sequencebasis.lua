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

-- RETIRED the Deep dive cleanup (owner, Dec 26): Casting's Deep dive is
-- three questions (cooldowns, casting enough, gaps) and "What you cast
-- after what" is none of them, so the fold left the page with its basis
-- line and rows. The sequence figures it drew are still checked above, on
-- the diff (castSamples, each row's own count from the pull).
for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
NS.activeTab = "EXECUTION"
NS.T.SetFold("exec.sequences", true)
local ok, err = pcall(NS.RefreshInner)
check("the tab draws", ok, err)
local drawnSeq = false
for _, w in ipairs(S.widgets) do
    if w.__kind == "FontString" and w.__shown then
        local t = plain(w.__text)
        if t:find("^What you cast after what") or t:find("^Share of casts, pooled across") then drawnSeq = true end
    end
end
check("no sequence fold on the tab, even with rows and the fold saved open", not drawnSeq and d.follows and #d.follows > 0)
NS.DemoOff()

print = realPrint
print(failed == 0 and "harness_sequencebasis: PASS" or ("harness_sequencebasis: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
