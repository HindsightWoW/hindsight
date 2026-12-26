-- harness_spellmix.lua
--
-- RULING 005 S1 and S2, and RULING 006 L2.
--
-- S1: SPELL MIX's headline was "N%" overlap of the whole cast mix, a
-- figure combining every ability that reads as a grade. It now names the
-- one ability furthest outside top players' range, in its own units
-- ("9.1 · Blackout Kick · a minute · reference 11.0 to 12.9"), or
-- "Nothing meaningfully different". The overlap stays internal (ranking).
-- S2: no verdict colour on the gap rows or the gap strip until a gap
-- reference exists (005's X1); key travel keeps its grey.
-- L2: "field", "not scored" and "Not enough comparable data" appear
-- nowhere a player reads, except the hero banners, kept under 006's
-- banner rule (findings are still raised there); the legend keeps
-- "8 in 10".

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
        realPrint(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
local chat = {}
print = function(...)
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
    chat[#chat + 1] = table.concat(t, " ")
end
NS.Print = function(m) chat[#chat + 1] = tostring(m) end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

local function plain(t)
    return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function draw(tab)
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    NS.activeTab = tab
    local ok, err = pcall(NS.RefreshInner)
    if not ok then realPrint("  draw error: " .. tostring(err)) end
    local list = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            list[#list + 1] = { raw = w.__text, text = plain(w.__text), w = w }
        end
    end
    return list
end
local function joined(list)
    local t = {}
    for _, x in ipairs(list) do t[#t + 1] = x.text end
    return table.concat(t, "\n")
end
local function card(list)
    for i, x in ipairs(list) do
        if x.text == "SPELL MIX" then
            return { title = x, num = list[i + 1], word = list[i + 2], ev = list[i + 3] }
        end
    end
end

-- ---- S1 ----------------------------------------------------------------
print = realPrint
realPrint("S1: SPELL MIX names one ability")
local chatCapture = print
for _, scene in ipairs({ "dps", "healer", "tank" }) do
    print = function(...) end
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    local list = draw("EXECUTION")
    local c = card(list)
    local rot = NS.RotationDiff()
    local pr = rot and rot.scores and rot.scores.priority
    print = realPrint
    -- [A 1.10.4] judge-plan 14.2: THE SPELL MIX CARD IS RETIRED. Its job is
    -- the lead card's, from the same row; a second card could only repeat
    -- the lead or contradict it. scores.priority stays computed, so what
    -- this harness checked on the card it now checks on the score the card
    -- was drawn from (NS.SpellMixPick, the row's own cells).
    check(scene .. ": the card is not drawn (14.2)", c == nil)
    if pr and pr.ability then
        c = { num = { text = tostring(pr.mine or "") }, word = { text = tostring(pr.unit or "") },
              ev = { text = tostring(pr.theirsLabel or "") .. " " .. tostring(pr.theirs or "") } }
    end
    if c then
        -- [A 1.10.3 fix2, F4] the headline is printed by NS.FmtRate, the
        -- rows' formatter: two decimals under 10 ("2.77"), so one or two
        check(scene .. ": the headline is one ability's rate, not a percentage",
            c.num.text:match("^%d+%.%d%d?$") ~= nil and not c.num.text:find("%", 1, true), c.num.text)
        check(scene .. ": it names the ability and its unit",
            c.word.text:find("a minute", 1, true) ~= nil or c.word.text:find("uses this pull", 1, true) ~= nil,
            c.word.text)
        -- [A 1.10.3 fix2, F4] (screenshot 066985b7) the card read
        -- "reference 0.5 to 1.0" under a row and a lead saying "8 in 10:
        -- 0.48 to 1.02". One figure reads the same everywhere on the tab:
        -- the card says who ("8 in 10 top players") and uses the rows'
        -- cells (NS.RowCells), word for word.
        check(scene .. ": the reference is its range",
            c.ev.text:match("^8 in 10 top players %d+%.%d+ to %d+%.%d+$") ~= nil, c.ev.text)
        local prow
        for _, r in ipairs((rot.ratesAll and #rot.ratesAll > 0) and rot.ratesAll or rot.rates or {}) do
            if pr and r.id == pr.ability then prow = r end
        end
        if prow then
            local you, _, lo, hi = NS.RowCells(prow)
            check(scene .. ": F4: the card's range is the row's, same digits",
                c.ev.text == "8 in 10 top players " .. lo .. " to " .. hi, c.ev.text .. " vs " .. lo .. " to " .. hi)
            check(scene .. ": F4: the card's headline is the row's 'you' figure", c.num.text == you,
                c.num.text .. " vs " .. you)
            check(scene .. ": F4: never 'reference' on the card", not c.ev.text:find("reference", 1, true), c.ev.text)
        else
            check(scene .. ": F4: the card's ability has a row", false, pr and pr.ability)
        end
        -- it is the row furthest outside the range among the flagged rows
        local best, bz
        for _, r in ipairs(rot.rates or {}) do
            local z = math.abs((r.perFight and r.zUses) or r.z or 0)
            -- [A 1.10.3 fix2, D1 follow-up] only a row in the below or above group
            local grp = NS.ExecutionGroupOf(r, true, rot.window)
            if r.kind == "deviation" and r.p10 and (grp == "below" or grp == "above")
                and (not bz or z > bz) then best, bz = r, z end
        end
        check(scene .. ": the furthest-out ability", best and pr.ability == best.id, pr and pr.ability)
        check(scene .. ": the combined figure stays internal", type(pr.value) == "number"
            and not tostring(pr.mine):find("%", 1, true))
    end
    local all = joined(list)
    check(scene .. ": no overlap figure anywhere on the tab", not all:find("overlap", 1, true)
        and not all:lower():find("alignment", 1, true))
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

realPrint("S1: which ability")
local P = NS.SpellMixPick
-- [A 1.10.3 fix2, D1 follow-up] the card names only a row in the below or
-- above group; with no window the group is the row's band, so these rows
-- carry the band a deviation always has
local rows = {
    { id = 1, kind = "deviation", band = "above", p10 = 1, p90 = 2, z = 3.0 },
    { id = 2, kind = "deviation", band = "below", p10 = 1, p90 = 2, z = -5.0 },
    { id = 3, kind = "variable", band = "above", p10 = 1, p90 = 2, z = 9.0 },
    { id = 4, kind = "deviation", band = "above", p10 = 1, p90 = 2, perFight = true, z = 0.1, zUses = 4.0 },
    { id = 5, kind = "deviation", z = 8.0 },
}
check("the furthest outside, either direction", P(rows) and P(rows).id == 2, P(rows) and P(rows).id)
check("only rows that were flagged", P({ rows[3] }) == nil)
check("a per-fight row is judged in uses", P({ rows[1], rows[4] }).id == 4)
check("a row with no range is never named", P({ rows[5] }) == nil)
check("nothing flagged: nothing named", P({}) == nil and P(nil) == nil)

-- [A 1.10.3 fix2, D1 follow-up] the card follows D1 (planner's reading of
-- judge-plan section 13): it may name only a row in the below or above
-- group, a whole cast or use past the band over the counted window. The
-- owner's 7:12 pull: Dream Breath 2.77 against 2.58 to 2.75 and Stasis
-- 0.55 against 0.59 to 0.70 are listed inside, so neither is named, even
-- with the larger z; Echo, 2 casts under, is. Mutation: pick by band again.
realPrint("S1 + D1: only a row in the below or above group is named")
do
    local W = 432
    local DB = { id = 355936, kind = "deviation", band = "above", mine = 2.77, p10 = 2.58, p90 = 2.75, z = 9.0 }
    local ST = { id = 370537, kind = "deviation", band = "below", mine = 0.55, p10 = 0.59, p90 = 0.70, z = -8.0 }
    local EC = { id = 364343, kind = "deviation", band = "below", mine = 8 / 7.2, p10 = 1.4, p90 = 1.9, z = -4.0, n = 20 }
    local pk = P({ DB, ST, EC }, W)
    check("D1: a row just past the band but listed inside is never the card's name",
        pk and pk.id == EC.id, pk and pk.id)
    check("D1: only rows within one cast: nothing named (the card says 'Nothing meaningfully different')",
        P({ DB, ST }, W) == nil, P({ DB, ST }, W) and P({ DB, ST }, W).id)
    local g = NS.ExecutionGroupOf(EC, true, W)
    check("D1: the named row is in the below or above group", g == "below" or g == "above", g)
end

realPrint("S1: nothing outside the range")
print = function() end
-- [A 1.10.3] the tank scene: the dps demo's bucket has 5 cast logs, which
-- ruling 1.3 E9 makes "not compared", so its card says that instead
pcall(SlashCmdList.HINDSIGHT, "demo tank")
local realSit = getmetatable(NS.SITUATIONAL)
setmetatable(NS.SITUATIONAL, { __index = function() return true end })
local l0 = draw("EXECUTION")
local c0 = card(l0)
local p0 = NS.RotationDiff() and NS.RotationDiff().scores and NS.RotationDiff().scores.priority
setmetatable(NS.SITUATIONAL, realSit)
print = realPrint
-- [A 1.10.4] 14.2: no card, so no "Nothing meaningfully different"; the
-- score names no ability
check("names nothing, and nothing says 'Nothing meaningfully different' (14.2)", c0 == nil
    and not joined(l0):find("Nothing meaningfully different", 1, true) and p0 and p0.ability == nil,
    p0 and tostring(p0.ability))

realPrint("S1: a few-times-a-fight ability is counted in uses")
local realMax = NS.PER_FIGHT_MAX
NS.PER_FIGHT_MAX = 1e9
print = function() end
local lu = draw("EXECUTION")
local pu = NS.RotationDiff() and NS.RotationDiff().scores and NS.RotationDiff().scores.priority
print = realPrint
NS.PER_FIGHT_MAX = realMax
-- [A 1.10.4] 14.2: the card is not drawn; its score keeps the fields
check("no SPELL MIX card (14.2)", card(lu) == nil)
local cu = pu and pu.ability and { num = { text = tostring(pu.mine or "") }, word = { text = tostring(pu.unit or "") },
    ev = { text = tostring(pu.theirsLabel or "") .. " " .. tostring(pu.theirs or "") } }
-- [A 1.10.3 fix2, F4] "8 in 10 top players", and the rows' "%.1f" uses
-- (NS.RowCells), not rounded whole numbers: the row reads "2.0 to 3.7"
check("uses this pull, against a range of uses", cu and cu.word.text:find("uses this pull", 1, true) ~= nil
    and cu.num.text:match("^%d+$") ~= nil and cu.ev.text:match("^8 in 10 top players %d+%.%d to %d+%.%d$") ~= nil,
    cu and (cu.num.text .. " | " .. cu.word.text .. " | " .. cu.ev.text))

realPrint("S1 + L2: a mixed reference keeps the ability and says why")
local realHP = NS.HeroProfile
NS.HeroProfile = function(...)
    local p, k, h = realHP(...)
    return p, k, { mode = "unsegmented", name = h and h.name }
end
print = function() end
local lb = draw("EXECUTION")
print = realPrint
NS.HeroProfile = realHP
-- [A 1.10.4] 14.2: no card on a mixed reference either; the loud caveat
-- at the top of the tab says why, once
check("no SPELL MIX card on a mixed reference (14.2)", card(lb) == nil)
check("never 'not scored' on the tab", not joined(lb):find("not scored", 1, true))

-- ---- S2 ----------------------------------------------------------------
realPrint("S2: no verdict colour without a reference")
-- UPDATED the Deep dive cleanup (owner, Dec 26): the strip is "Do you stop
-- casting?"'s, from the coach's own gaps, which a pull counted under an
-- older gap rule doesn't show (task 12c); the fixture's pull is counted
-- under today's rule, with two gaps of its own over 3 s (the demo's are
-- 2.8 s), so
-- the strip is drawn and its colours can be read
local realSPm = NS.SelectedPull
NS.SelectedPull = function(...)
    local p = realSPm(...)
    if type(p) ~= "table" then return p end
    local c = {}
    for k, v in pairs(p) do c[k] = v end
    c.gapRule = NS.GAP_RULE
    c.dead = { { at = 40, len = 4.6 }, { at = 100, len = 3.5 } }
    return c
end
print = function() end
local list = draw("EXECUTION")
print = realPrint
NS.SelectedPull = realSPm
local function hexOf(c) return T.hex(c, "") :sub(1, 10) end
local function rowRight(label)
    for _, x in ipairs(list) do
        if x.text == label then
            local row = x.w.__parent
            return row and row.right and row.right.__text or ""
        end
    end
end
-- RETIRED the Deep dive cleanup (owner, Dec 26): CASTING PATTERN's rows,
-- "Typical gap between casts" and "Gaps over 2s in", left the page; "Do you
-- stop casting?" is one strip of the gaps with their labels. The rule (no
-- verdict colour without a reference) is checked on the strip's own marks
-- and labels below.
check("the pattern rows left the page", rowRight("Typical gap between casts") == nil)
local labels = (NS.UI.ddDrawn or {}).gapLabels or {}
local neutral = #labels > 0
for _, x in ipairs(list) do
    for _, l in ipairs(labels) do
        if x.text == l and x.w.__text:sub(1, 10) ~= hexOf(T.text2) then neutral = false end
    end
end
check("the gap labels in neutral text", neutral, #labels)
local function same(a, b) return a and b and math.abs(a[1] - b[1]) < 1e-6 and math.abs(a[2] - b[2]) < 1e-6
    and math.abs(a[3] - b[3]) < 1e-6 end
local nSeg, redSeg = 0, 0
for _, w in ipairs(S.widgets) do
    -- UPDATED the Deep dive cleanup: the strip's segments are marked hindsightSpan
    if (w.hindsightGap or w.hindsightSpan) and w.__shown and w.__rgba then
        nSeg = nSeg + 1
        if same(w.__rgba, T.danger) or same(w.__rgba, T.warning) or same(w.__rgba, T.success) then
            redSeg = redSeg + 1
        end
    end
end
check("the strip draws its marks", nSeg > 0, nSeg)
check("no red, amber or green mark on the strip", redSeg == 0, redSeg)
check("the strip's note no longer says red", not joined(list):find("red marks", 1, true)
    and not joined(list):find("red: not casting", 1, true))
pcall(SlashCmdList.HINDSIGHT, "demo off")

print = function() end
pcall(SlashCmdList.HINDSIGHT, "demo dps key")
list = draw("EXECUTION")
print = realPrint
local travel, combatRed = 0, 0
for _, w in ipairs(S.widgets) do
    if w.hindsightGap and w.__shown and w.__rgba then
        if w.hindsightGap == "travel" and same(w.__rgba, T.wipe) then travel = travel + 1 end
        if w.hindsightGap == "combat" and same(w.__rgba, T.danger) then combatRed = combatRed + 1 end
    end
end
check("key: no red marks in a fight", combatRed == 0, combatRed)
-- UPDATED (Deep dive cleanup, Dec 26): no paragraphs on the page; the
-- caveat is in the cast-rate section's "?", word for word
local keyHelp = {}
for _, sec in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
    if sec.question == NS.UI.DD_Q.casting then
        for _, l in ipairs(sec.help or {}) do keyHelp[#keyHelp + 1] = l end
    end
end
check("key: the cast-rate caveat says rates show shape",
    table.concat(keyHelp, "\n"):find("Rates show the shape of your mix; run lengths differ.", 1, true) ~= nil)
pcall(SlashCmdList.HINDSIGHT, "demo off")

realPrint("L2: the range's statistic is one hover deeper")
print = function() end
pcall(SlashCmdList.HINDSIGHT, "demo dps")
local ov = joined(draw("OVERVIEW"))
local hov
for _, w in ipairs(S.widgets) do
    if w.__shown and w.hindsightRangeText and w.scripts and w.scripts.OnEnter then hov = w end
end
pcall(SlashCmdList.HINDSIGHT, "demo off")
print = realPrint
-- UPDATED 1.10.3 (ruling 009, B5 and L7; Builder B): the Overview's
-- range bar went with its fix and evidence cards. It quotes a tab's lead
-- and draws no bar; a bar on the Overview would need its legend, whose
-- "8 in 10" is checked on Execution above. Same intent: no range on the
-- Overview without its population.
local ovBars = 0
for _, w in ipairs(S.widgets) do if w.hsTag == "rangebar" and w.__shown then ovBars = ovBars + 1 end end
check("the Overview says 'top players' beside the range",
    not ov:find("top players %d+%.%d to %d+%.%d") or ov:find("8 in 10 top players", 1, true) ~= nil)
check("and the band carries a hover naming the population",
    (hov == nil and ovBars == 0) or (hov and hov.hindsightRangeText:find("8 in 10", 1, true) ~= nil),
    hov and hov.hindsightRangeText)

-- ---- L2: banned wording, everywhere a player reads ---------------------
realPrint("L2: plain wording")
local BANNER_OK = {   -- 006: hero banners keep their wording; findings are still raised under them
    "are shown for shape and not scored.",
    "by tree, so figures are shown for shape and not scored.",
    "shown for comparison, not scored.",
}
local function strip(t)
    for _, b in ipairs(BANNER_OK) do t = t:gsub(b:gsub("%p", "%%%0"), "") end
    return t
end
local seen, hits = {}, {}
chat = {}
print = function(...)
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
    chat[#chat + 1] = table.concat(t, " ")
end
for _, scene in ipairs({ "dps", "healer", "tank", "dps key" }) do
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    for _, tab in ipairs({ "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }) do
        seen[#seen + 1] = joined(draw(tab))
    end
    for _, cmd in ipairs({ "rot", "casts", "selftest", "how", "version" }) do
        pcall(SlashCmdList.HINDSIGHT, cmd)
    end
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end
print = realPrint
local everything = strip(plain(table.concat(seen, "\n") .. "\n" .. table.concat(chat, "\n")))
for _, bad in ipairs({ "not scored", "Not scored", "Not enough comparable data" }) do
    if everything:find(bad, 1, true) then hits[#hits + 1] = bad end
end
for line in everything:gmatch("[^\n]+") do
    if line:lower():find("%f[%a]field%f[%A]") then hits[#hits + 1] = line:sub(1, 80) end
end
check("no 'field', 'not scored' or 'Not enough comparable data' anywhere a player reads",
    #hits == 0, hits[1])
check("the legend keeps '8 in 10'", everything:find("where 8 in 10 top players fall", 1, true) ~= nil)
check("the overheal row no longer says 'wasted'", not everything:lower():find("wasted", 1, true))

print(failed == 0 and "harness_spellmix: PASS" or ("harness_spellmix: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
