-- harness_shortwindow.lua
--
-- 1.10.3 A1 (ruling 2026-11-15, section 3): THE SHORT-PULL GUARD READS
-- THE COUNTED WINDOW.
--
-- "Reference rates come from full kills. A short pull is mostly opener."
-- Under 180 s the addon has always withdrawn the comparison. Ruling 6.1
-- (1.10.2) moved every rate to "counted until the first death", and the
-- guard went on reading the pull's length: a death at 1:45 of an 8:41
-- wipe is a 105 s window that was compared as 521 s. Two casts of a
-- 90-second cooldown in 1:45 read "above their range".
--   * counted window = time to the first death on a boss pull with one,
--     the pull's length otherwise;
--   * under 180 s: state "notCompared", no Execution finding, and the
--     pull is logged as not compared (ex = false);
--   * 180 s or more: compared, and the basis line says where it stops.
-- The drawn half (A5: own figures only, no range bar) is at the end.
-- Mutations that must fail: the guard reading p.duration again; the
-- finding still raised on a short window; a range bar drawn on it.

local M = dofile("wowstub.lua")
local F = dofile("a_execfix.lua")
local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        fails = fails + 1
        print(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
M.set("IsPlayerSpell", function() return true end)
M.set("IsSpellKnown", function() return true end)
M.set("IsSpellKnownOrOverridesKnown", function() return true end)
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
F.install(M, NS, F.prof(20))
local function state(rot)
    if type(NS.ExecutionSummaryOf) ~= "function" then return { lead = {} } end
    return NS.ExecutionSummaryOf(rot)
end
-- the owner's pull 100: two casts of the 0.59-0.70 ability by 1:45
local EARLY = { [F.FILL] = 18, [F.SHORT] = 2, [F.OVER] = 4, [F.NARROW] = 2, [F.TWIN_A] = 6, [F.TWIN_B] = 6, [F.CD] = 1 }

print("a 521 s pull with a death at 105 s (the owner's pull 100)")
local rot = F.run(EARLY, { duration = 521, diedAt = 105 })
check("RotationDiff answers", type(rot) == "table")
check("the guard fires: warnShort is set", rot and rot.warnShort ~= nil, rot and rot.warnShort)
local s = state(rot)
check("state is 'notCompared'", s.state == "notCompared", s.state)
check("window 105 s, counted to the death", s.window == 105 and s.windowKind == "death",
    tostring(s.window) .. "/" .. tostring(s.windowKind))
-- UPDATED task 10c (owner): the title is "Casting isn't compared on this
-- pull" and the reason is its basis, word for word
check("E6, word for word", s.lead and s.lead.template == "E6" and s.lead.text ==
    "Casting isn't compared on this pull" and s.lead.basis ==
    "You were alive for 1:45, and top players' figures come from whole kills.", s.lead and (tostring(s.lead.text) .. " / " .. tostring(s.lead.basis)))
check("why: the reason alone", s.why == "You were alive for 1:45, and top players' figures come from whole kills.", s.why)
check("no counts below, above or inside", s.below == 0 and s.above == 0 and s.inside == 0)
check("NS.ExecutionCompared is false: the pull is logged ex = false", NS.ExecutionCompared(rot) == false)
do
    local n = 0
    for _, f in ipairs(NS.Priorities() or {}) do if f.area == "EXECUTION" then n = n + 1 end end
    check("no Execution finding", n == 0, n)
end
check("the player's own figures stay (2 casts in 1:45 is 1.14 a minute)", (function()
    for _, r in ipairs(rot and rot.ratesAll or {}) do
        if r.id == F.NARROW then return math.abs(r.mine - 2 / (105 / 60)) < 0.001 end
    end
end)() == true)

print("the same pull, death at 181 s")
rot = F.run(EARLY, { duration = 521, diedAt = 181 })
s = state(rot)
check("compared", s.state == "compared", s.state)
check("no warnShort", rot and rot.warnShort == nil, rot and rot.warnShort)
check("the basis line says where the count stops", s.lead and s.lead.basis ==
    "Counted until you died at 3:01 \194\183 compared with 20 top players' cast logs on Mythic kills",
    s.lead and s.lead.basis)
rot = F.run(EARLY, { duration = 521, diedAt = 179 })
check("death at 179 s: not compared", state(rot).state == "notCompared")

print("a short pull with no death")
rot = F.run(EARLY, { duration = 124 })
s = state(rot)
check("not compared", s.state == "notCompared", s.state)
check("E7, word for word", s.lead and s.lead.template == "E7" and s.lead.text ==
    "Casting isn't compared on this pull" and s.lead.basis ==
    "It lasted 2:04, and top players' figures come from whole kills.", s.lead and (tostring(s.lead.text) .. " / " .. tostring(s.lead.basis)))
rot = F.run(F.inside(), { duration = 300 })
check("a 300 s kill: compared, as before", state(rot).state == "compared" and rot.warnShort == nil)

print("a key keeps the whole run")
F.sel.kind = "dungeon"
rot = F.run(F.inside(), { duration = 1500, pull = { kind = "key", diedAt = 60, activeDuration = 1500 } })
check("a death at 1:00 of a 25:00 key is not a short window", rot and rot.warnShort == nil and rot.window == 1500,
    rot and tostring(rot.window))

if fails > 0 then print("\nshort window (logic): " .. fails .. " FAILED") os.exit(1) end
print("\nshort window (logic): all good")

-- A5, DRAWN (ruling section 3 rule 2, L5): on a pull that is not compared
-- the tab draws the player's own figures and count only: no range bar,
-- band, tick, below or above group, legend or gold, anywhere on the tab.
-- The healer demo's pull, cut to a death at 1:45 (pull 100's shape).
-- In 1.10.2 the full table and its bars drew here (image 5).
print("\nA5: what the tab draws on that pull")
dofile("sweepstub.lua")
-- Release 1, task 9: this harness pins the 1.10.4 Execution or Build tab,
-- which Deep dive draws unchanged; Quick Wins in Focus is harness_quickwins'.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local SN = S.NS
local realPrint = print
print = function() end
SN.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
pcall(SlashCmdList.HINDSIGHT, "demo healer")
local dp = SN.SelectedPull and SN.SelectedPull()
print = realPrint
check("the demo pull is there (fixture sanity)", type(dp) == "table" and (dp.duration or 0) > 180)
if type(dp) == "table" then dp.diedAt = 105 end
local function drawExec()
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if SN.InvalidateDiff then SN.InvalidateDiff("shortwindow") end
    SN.activeTab = "EXECUTION"
    -- UPDATED (Deep dive cleanup): Deep dive's folds are dd.exec.*; every
    -- one is opened as well, so nothing may hide a bar
    for _, k in ipairs({ "exec.inside", "exec.cooldowns", "exec.fight", "exec.sequences", "exec.notcompared",
                         "dd.exec.above", "dd.exec.inside", "dd.exec.notcompared", "dd.exec.own", "dd.exec.ownNone" }) do
        SN.T.SetFold(k, true)      -- every fold open: nothing may hide a bar
    end
    local ok, err = pcall(SN.RefreshInner)
    local txt, gold, bars, legends = {}, 0, 0, 0
    local goldHex = SN.T.hex(SN.T.gold, ""):sub(1, 10)
    for _, w in ipairs(S.widgets) do
        if w.__shown then
            if w.__kind == "FontString" and w.__text ~= "" then
                txt[#txt + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
                if w.__text:find(goldHex, 1, true) then gold = gold + 1 end
            end
            if w.hsTag == "rangebar" then bars = bars + 1 end
            if w.hsTag == "rangelegend" then legends = legends + 1 end
        end
    end
    return ok, err, table.concat(txt, "\n"), gold, bars, legends
end
local ok, err, txt, gold, bars, legends = drawExec()
check("the tab draws", ok, err)
local D = SN.UI.execDrawn or { rows = {}, groups = {} }
check("the lead card is E6, word for word", D.lead and D.lead.template == "E6" and D.lead.text ==
    "Casting isn't compared on this pull", D.lead and D.lead.text)
check("and the reason is drawn on the tab, word for word, as its basis",
    txt:find("\nYou were alive for 1:45, and top players' figures come from whole kills.\n", 1, true) ~= nil)
check("zero range bars on the tab", bars == 0, bars)
check("no legend (there is no bar to explain)", legends == 0, legends)
check("no gold anywhere on the tab", gold == 0, gold)
-- UPDATED (Deep dive cleanup): no group heads on the page; no below rows
-- recorded (dd.below) and no above fold either
local function hasFold(k)
    for _, f in ipairs(((SN.UI.ddDrawn or {}).folds) or {}) do if f.key == k then return true end end
end
check("no below or above group", D.groups.below == nil and D.groups.above == nil
    and (SN.UI.ddDrawn or {}).below == nil and not hasFold("dd.exec.above") and not hasFold("dd.exec.inside"))
local own, other = 0, 0
for _, r in ipairs(D.rows) do if r.group == "own" then own = own + 1 else other = other + 1 end end
check("every rate row is the player's own figure", own > 0 and other == 0, own .. " own, " .. other .. " other")
check("each row says its count over the time counted", txt:find("\nyou %d[%d.]* a minute\n%d+ casts?\n") ~= nil)
check("no band words on a row ('8 in 10:' or 'typical')",
    not txt:find("8 in 10:", 1, true) and not txt:find("\ntypical ", 1, true))

-- the same pull at a 181 s death: compared, with its bars (the guard is
-- the only thing that changed)
if type(dp) == "table" then dp.diedAt = 181 end
ok, err, txt, gold, bars, legends = drawExec()
D = SN.UI.execDrawn or { rows = {}, groups = {} }
-- UPDATED (Deep dive cleanup): no group heads; a compared pull records its
-- below rows (dd.below) and draws their bars
local DDs = SN.UI.ddDrawn or {}
check("at 181 s: compared, bars drawn", DDs.below ~= nil and bars > 0, bars)
pcall(SlashCmdList.HINDSIGHT, "demo off")

if fails > 0 then print("\nshort window (drawn): " .. fails .. " FAILED") os.exit(1) end
print("\nshort window (drawn): all good")
