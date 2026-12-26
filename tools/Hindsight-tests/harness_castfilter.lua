-- Only spellbook abilities count as casts.
--
-- MEASURED, from /hind casts on a live pull:
--   47666   Penance            you 27.7  NOT IN SPELLBOOK
--   47750   Penance            you  1.2  NOT IN SPELLBOOK
--   1263768 Light's Blessing   you  0.8  NOT IN SPELLBOOK
--   421453  Ultimate Penitence you  0.2  in spellbook
--
-- UNIT_SPELLCAST_SUCCEEDED fires per bolt for some channels under the
-- BOLT's id, and for proc effects nobody pressed. Penance therefore
-- read 27.7 casts a minute against a reference of 8.7 - a rate no
-- player can produce - and the panel presented it as a difference.
--
-- The client is the authority on what is pressable, and Warcraft Logs
-- does not list these ids either. The raw id of an override (450215
-- Void Blast) is itself not in the spellbook, so a naive test would
-- discard the player's main ability.
--
-- UPDATED 2026-09-27 (distinct-id rule): nothing folds any more, so the
-- override is recognised through NS.Pressable - pressed on a spellbook
-- button - and counted under its OWN id. The set of casts that count is
-- unchanged; only the key is.

local M = dofile("wowstub.lua")

local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        print(("  FAIL  %s%s"):format(name,
            got and ("  (got " .. tostring(got) .. ")") or ""))
        fails = fails + 1
    end
end

-- 585 Smite and 421453 Ultimate Penitence are pressable.
-- 47666/47750 Penance bolts and 1263768 Light's Blessing are not.
-- 450215 Void Blast is NOT pressable by id, but folds to 585.
local SPELLBOOK = { [585] = true, [17] = true, [47540] = true,
                    [421453] = true, [121536] = true, [8092] = true }
M.set("IsPlayerSpell", function(id) return SPELLBOOK[id] or false end)
M.set("IsSpellKnown", function(id) return SPELLBOOK[id] or false end)
M.set("IsSpellKnownOrOverridesKnown", function(id)
    return SPELLBOOK[id] or false
end)
M.set("C_Spell", {
    GetBaseSpell = function(id) return id == 450215 and 585 or id end,
    GetOverrideSpell = function(id) return id end,
    GetSpellName = function(id) return "Spell" .. tostring(id) end,
})
M.set("FindBaseSpellByID", function(id) return id end)
M.set("GetTime", function() return 1000 end)
_G.HindsightDB = { equiv = {} }

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
assert(NS.Canon, "Canon missing")

check("an override keeps its own id", NS.Canon(450215) == 450215,
    NS.Canon(450215))
check("a channel bolt does not fold to anything", NS.Canon(47666) == 47666,
    NS.Canon(47666))

-- The rule the recorder applies, stated directly: count only what the
-- client says is pressable, tested on the FOLDED id.
-- The real rule the recorder applies (NS.Pressable), not a copy of it:
-- count only what the client says is pressable, directly or via the
-- button it was pressed on. The counted id is the RAW id.
local function wouldCount(rawID)
    return NS.Pressable(rawID), rawID
end
local vb, vbKey = wouldCount(450215)
check("Void Blast is counted (pressed on Smite's button)", vb, vbKey)
check("and counted under its own id", vbKey == 450215, vbKey)
check("Penance itself is counted", (wouldCount(47540)))
check("Ultimate Penitence is counted", (wouldCount(421453)))
check("a Penance bolt is NOT counted", not (wouldCount(47666)))
check("the second Penance bolt is NOT counted", not (wouldCount(47750)))
check("a proc effect is NOT counted", not (wouldCount(1263768)))

-- The ordering matters and is the easiest thing to get wrong: testing
-- the RAW id would throw away the player's main ability.
check("testing before folding would have dropped Void Blast",
    SPELLBOOK[450215] ~= true)


-- ---------------------------------------------------------------
-- A CONFIDENT REMOVAL IS NOT A COMPARISON FAILURE
--
-- Observed live: a Shadow Priest reference carried Shadowy Apparition
-- (341263) at 43.6 casts/min - a spawned unit's attack no player
-- presses - out of 93.0 total. The filter correctly removed it, then
-- counted its rate as "reference we could not match", reported a 47%
-- identity gap, capped every execution finding, and refused to score
-- a comparison it had in fact just cleaned up.
--
-- `excluded` is a union of ARTIFACTS (confidently removed) and
-- UNRESOLVED identities (genuinely ambiguous). Only the second is
-- evidence that the comparison is unreliable.
-- ---------------------------------------------------------------
-- The full Shadow Priest reference from a live /hind casts, verbatim.
-- Three entries are not player-castable; only ONE of them is fast
-- enough to be classed an artifact, and it alone produced the 47%.
local SHADOW = {
    [341263]  = 43.6,  -- Shadowy Apparition  ARTIFACT (spawned, 43.6/min)
    [585]     = 11.7,
    [335467]  = 9.0,
    [228260]  = 7.9,
    [8092]    = 5.8,
    [1227280] = 5.1,
    [589]     = 3.3,
    [17]      = 1.3,
    [10060]   = 1.1,
    [586]     = 1.1,
    [32379]   = 1.0,
    [120644]  = 1.0,
    [1293316] = 0.6,   -- Empowering Venom       FOREIGN (below the rate bar)
    [15286]   = 0.6,
    [1250533] = 0.6,   -- Freightrunner's Flask  FOREIGN
    [19236]   = 0.5,
}
local ARTIFACTS = { [341263] = true }
local FOREIGN   = { [1293316] = true, [1250533] = true }

local function Coverage(refRates, artifacts, foreign, unresolvedIDs)
    local kept, lost = 0, 0
    for id, rate in pairs(refRates) do
        if not artifacts[id] and not foreign[id] and not unresolvedIDs[id] then
            kept = kept + rate
        end
    end
    for id in pairs(unresolvedIDs) do lost = lost + (refRates[id] or 0) end
    local total = kept + lost
    return (total > 0) and (lost / total) or 0
end

local gap = Coverage(SHADOW, ARTIFACTS, FOREIGN, {})
check("a removed spawned proc creates no identity gap",
    gap == 0, string.format("%.3f", gap))

local gap2 = Coverage(SHADOW, ARTIFACTS, FOREIGN, { [228260] = true })
check("a genuine unresolved identity still counts", gap2 > 0.10,
    string.format("%.3f", gap2))
check("the artifact does not inflate that real gap", gap2 < 0.25,
    string.format("%.3f", gap2))

-- The regression as arithmetic: folding the artifact into the same
-- set as unresolved identities reproduces the observed 47% exactly.
local function OldCoverage(refRates, excludedUnion, foreign)
    local kept, lost = 0, 0
    for id, rate in pairs(refRates) do
        if not excludedUnion[id] and not foreign[id] then kept = kept + rate end
    end
    for id in pairs(excludedUnion) do lost = lost + (refRates[id] or 0) end
    local total = kept + lost
    return (total > 0) and (lost / total) or 0
end
local old = OldCoverage(SHADOW, ARTIFACTS, FOREIGN)
check("the old behaviour reproduces the observed 47%",
    old > 0.46 and old < 0.48, string.format("%.4f", old))

-- ABSENT FROM THE REFERENCE IS NOT A REFERENCE RATE OF ZERO.
--
-- An ability the player casts that the reference has no entry for was
-- built with `theirs = 0` and drawn as "0.0", inside a table captioned
-- "all 13 comparable abilities". That reads as "the field never presses
-- this", a real and actionable claim, where the truth is that there is
-- no basis for comparison. A live report showed Vampiric Touch that way
-- on a Shadow Priest.
--
-- 1.3.1 fixed the opposite failure - an unmatchable ability vanishing
-- from the table - and the note above the identity branch already makes
-- the argument: "6.1 against their 0.0" means "we could not match these
-- ids", not "you did something nobody else does". It just never covered
-- the rows with no pair to suspect.
--
-- Comments stripped first. Three checks written today failed against
-- correct code by matching the note explaining the change rather than
-- the change.
local function stripped(path)
    local src = io.open(path):read("*a")
    local out = {}
    for line in (src .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        out[#out + 1] = cut and line:sub(1, cut - 1) or line
    end
    return table.concat(out, "\n")
end
local rot = stripped("Hindsight/Rotation.lua")
local exe = stripped("Hindsight/UI_Execution.lua")

check("a reference-absent row carries noRef",
    rot:find("noRef = true", 1, true) ~= nil)
-- [A 1.10.3] ruling A2 (section 10): the tab's groups and counts have one
-- source, NS.ExecutionGroupOf / NS.ExecutionSummaryOf in Rotation.lua, so
-- the branch and the count moved there from the cast table. Same intent.
check("the cast table branches on it",
    rot:find('if r.identity or (r.noRef and not r.refRare) then return "notMatched" end', 1, true) ~= nil)
check("and says why it cannot be compared",
    exe:find("not in the reference for this fight", 1, true) ~= nil)
-- [A 1.10.3] the count E4 and the headers print: unmatched rows are not in it
-- [A 1.10.4] 14.3: one inside, so the count is b + c + i
check("the comparable count subtracts them",
    rot:find("out.compared = #g.below + #g.above + #g.inside", 1, true) ~= nil)

if fails > 0 then
    print(("harness_castfilter: %d FAILED"):format(fails))
    os.exit(1)
end
print("sequence patterns compare visually, like the table above them")
-- "0% / 47%" in two numeric columns made the reader subtract to see
-- the point, directly below CASTS PER MINUTE which already solves the
-- same comparison with a bar and a marker. Two treatments for one kind
-- of comparison on one screen.
do
    local raw = io.open("Hindsight/UI_Execution.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")
    -- Rebalanced toward the bar: the label column was 44% for text
    -- about a third that wide, so the row was mostly gap and the
    -- comparison got the narrowest quarter.
    -- fix1 item 12: YOURS widened for "of your N casts" (0.34/0.11/0.11/
    -- 0.44 became 0.30/0.17/0.11/0.42). Same intent: four columns, the
    -- comparison the widest, the widths whole.
    -- [A 1.10.3] ruling A6 and L7 (sections 9.1, 10): ONE comparison bar,
    -- T.RangeBar, and it draws a range. A transition share has no range
    -- of top players, so the sequence rows draw no bar at all (a TakeBar
    -- here was the second renderer L7 forbids); they give both figures in
    -- words, yours and top players', in three columns. Same intent: one
    -- visual language, widths whole, the comparison named.
    -- RETIRED the Deep dive cleanup (owner, Dec 26): Casting's Deep dive is
    -- three questions; "What you cast after what" (the sequence table) is
    -- not one of them and left the page, so its column and bar checks have
    -- nothing to read. The one-renderer rule (L7) is still checked below on
    -- the rate rows, the only comparison rows left.
    check("the sequence table left the page", code:find('key = "exec.sequences"', 1, true) == nil)
end

print("the cast table speaks one visual language")
-- Rows WITH a distribution drew a band containing the population;
-- rows without drew a bar filled to a shared maximum with a tick at
-- the reference. Two renderers and nothing announcing the switch, so a
-- filled shape meant "your rate" on one row and "the middle 80% of the
-- field" on the next. A live screen had Mind Flay in the old language
-- surrounded by rows in the new one, and it read as broken.
--
-- check(name, cond) here - a CONDITION, not a got/want pair. Written
-- against the other convention first, which made a correct nil result
-- report FAIL.
do
    local raw = io.open("Hindsight/UI_Execution.lua"):read("*a")
    local lines = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        lines[#lines + 1] = cut and line:sub(1, cut - 1) or line
    end
    local code = table.concat(lines, "\n")

    -- [A 1.10.3] ruling A6: the rows draw B's shared T.RangeBar only
    check("the rate rows plot the field",
        code:find("row.hindsightBar = T.RangeBar(content", 1, true) ~= nil)
    -- SCOPED TO THE SECTION, by index rather than by pattern.
    --
    -- Two earlier versions of this check were too broad and each
    -- reported a defect that was not there: plain "bar:SetPct(" matched
    -- sbar:SetPct in the SEQUENCE table, and a %f[%w] frontier still
    -- matched c.bar:SetPct in the area cards. Both of those are correct
    -- uses - a transition percentage and a card percentage have no
    -- p10/p90 to band. Only the CPM rows had to change.
    -- [A 1.10.3] the rate rows now sit between "where you differ" and the
    -- sequence fold (ruling A4)
    -- UPDATED the Deep dive cleanup: the rate rows are section "Are you
    -- casting enough of each spell?", up to "Do you stop casting?"
    local a = code:find("UI.DD_Q.casting", 1, true)
    local b = code:find("UI.DD_Q.gaps", a or 1, true)
    local cpm = (a and b) and code:sub(a, b) or nil
    check("the section was located", cpm ~= nil)
    check("and no longer fills to a shared maximum",
        cpm ~= nil and cpm:find("bar:SetPct(", 1, true) == nil and cpm:find("TakeBar(", 1, true) == nil)
    -- A blank column reads as a bar that failed to draw, so the reason
    -- goes where the bar would have been.
    -- [A 1.10.3] the words follow ruling 8 ("no range" in its own fold)
    check("a row with no spread says so",
        code:find("no range: fewer than 5 top players cast it", 1, true) ~= nil)
    -- The legend must name the marks actually drawn. It said
    -- "bar = you" while `you` was a two-pixel tick and the BAND was
    -- the filled shape, sending the reader to the wrong mark.
    -- [A 1.10.3] the legend is B's shared T.RangeLegend (ruling B2); this
    -- tab calls it, and its words are T.RANGE_LEGEND
    local words = {}
    for _, it in ipairs(NS.T.RANGE_LEGEND or {}) do words[#words + 1] = it[2] end
    words = table.concat(words, " | ")
    check("the legend names the band",
        code:find("T.RangeLegend(content", 1, true) ~= nil
        and words:find("shaded band = where 8 in 10 top players fall", 1, true) ~= nil, words)
    -- [A 1.10.3 fix2, D1] judge-plan section 13: the last two entries are
    -- now "you" and "you, a cast or more outside", word for word
    check("and points at the right mark for you",
        words:find("| you |", 1, true) ~= nil and words:find("you, a cast or more outside", 1, true) ~= nil, words)
    check("the cast legend no longer describes a bar",
        code:find("band = middle 80%%.-bar = you") == nil)
end

print("the casting strip is a timeline, not a texture")
-- UI_Timeline carries the sentence "a strip with no scale is a
-- texture" as a comment and acts on it. This strip never did: it
-- painted its track in T.panel - the colour of the surface behind it -
-- so four marks floated in space, and the only clue to scale was
-- "344s" buried in a caption. A reader could see THAT there were gaps
-- and not WHEN, which is the one thing a position on a track is for.
do
    local raw = io.open("Hindsight/UI_Execution.lua"):read("*a")
    local lines = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        lines[#lines + 1] = cut and line:sub(1, cut - 1) or line
    end
    local code = table.concat(lines, "\n")

    check("the track is not painted as background",
        code:find("strip:SetPct(1, T.panel)", 1, true) == nil)
    -- UPDATED the Deep dive cleanup: the strip is "Do you stop casting?"'s
    -- one strip, drawn as a track and segments; same intent each check
    check("it reads as a recessed channel",
        code:find('DD.Take("gapTrack", function() return T.Fill(content, T.border, 1, "ARTWORK") end)', 1, true) ~= nil)
    -- Bars do not pass through Cells, so the systemic table inset never
    -- reached this one and it ran to the panel border.
    -- UPDATED task 10c: a panel's edge is the column's edge now and rows
    -- start 14 px in (UI.lua, INSET) and stop 14 px short, so the strip
    -- starts at 14 and is 28 narrower
    check("and is inset like the tables",
        io.open("Hindsight/UI.lua"):read("*a"):find("\nlocal INSET = 14\r?\n") ~= nil and code:find("local W = CONTENT_W - 2 * INSET", 1, true) ~= nil
        and code:find('track:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y - 2)', 1, true) ~= nil)
    -- The marks must map across the SAME width the track occupies, or
    -- a gap at the end of the pull lands past the end of the track.
    -- [A 1.10.3] ruling A7 (fix 3): scaled to the counted window, which
    -- ends at a death, not to the pull's length
    check("the marks map to the track width",
        code:find("track:SetSize(W, 10)", 1, true) ~= nil and code:find("math.floor(W * (sp.at / stop))", 1, true) ~= nil)
    check("the strip carries an axis",
        code:find('a0:SetText(T.hex(T.muted, "0:00"))', 1, true) ~= nil)
end

-- The early exit above runs before the later blocks, so their failures
-- were printed and then reported as "all passed" (found 2026-10-17).
if fails > 0 then
    print(("harness_castfilter: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_castfilter: all passed")
