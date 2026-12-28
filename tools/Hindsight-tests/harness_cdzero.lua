-- harness_cdzero.lua
--
-- A 0 FROM THE GAME IS "UNKNOWN", NEVER A 0 s COOLDOWN (owner, Dec 27
-- evening, Ula'tek, Preservation): Time Dilation (1:25) and Rewind (1:46)
-- were pressed on time, but the game's base cooldown call said 0 for
-- them, so they fell under card 2's minute and dropped out of card 2,
-- Coach Summary ("Nothing else on time last pull") and Deep dive ("0 of 3
-- on time"). Through the real timeline (NS.CooldownTimeline), made up
-- around Ula'tek's pull:
--   * the game: 0 for Time Dilation and Rewind, nothing for Time Spiral,
--     Obsidian Scales' recharge 90 s with 2 charges
--   * the build: Time Dilation 64 s, Rewind 180 s, Time Spiral 120 s,
--     Obsidian Scales 27 s
--   * Time Dilation pressed at 1:25 in its window, Rewind at 1:46 in its,
--     Time Spiral not in its window, Obsidian Scales at neither moment
-- All three screens: Time Dilation and Rewind on time, Time Spiral and
-- Obsidian Scales missed.

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); NS.DemoToggle("healer"); print = P.realPrint

local SCALES, TD, REWIND, SPIRAL = 363916, 357170, 363534, 374968
local NAMES = { [SCALES] = "Obsidian Scales", [TD] = "Time Dilation", [REWIND] = "Rewind", [SPIRAL] = "Time Spiral" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or realName(id) end

-- what the game answers
local CS = rawget(_G, "C_Spell")
local realBase, realCharges, realGlobal = CS.GetSpellBaseCooldown, CS.GetSpellCharges, rawget(_G, "GetSpellBaseCooldown")
local BASE = { [TD] = 0, [REWIND] = 0, [SCALES] = 0 }
CS.GetSpellBaseCooldown = function(id) return BASE[id] end
rawset(_G, "GetSpellBaseCooldown", function(id) return BASE[id] end)
CS.GetSpellCharges = function(id)
    if id == SCALES then return { currentCharges = 2, maxCharges = 2, cooldownStartTime = 0, cooldownDuration = 90 } end
end

local p = { castAt = { 85, 106 }, castID = { TD, REWIND }, duration = 240, kind = "boss", difficultyID = 16,
    specKey = "Evoker:Preservation", role = "HEALER", encounterID = 3492 }
local pr = {
    cdRows = { { SCALES, 27, "def" }, { REWIND, 180, "raid" }, { TD, 64, "ext" }, { SPIRAL, 120, "ext" } },
    cdWindows = { { TD, 80, 90 }, { REWIND, 100, 110 }, { SPIRAL, 150, 160 } }, cdWindowsDiff = "mythic",
    defMoments = { [tostring(SCALES)] = { { 103, 80 }, { 131, 70 } } }, defMomentsDiff = "mythic",
}
local realTL, realCT, realLP, realCoach = NS.CooldownTimeline, NS.CooldownTiming, NS.LongestPullOnBoss, NS.Coach
NS.LongestPullOnBoss = function() return 240 end
NS.CooldownTimeline = function() return realTL(p, pr) end
NS.CooldownTiming = function() return realCT(p, pr) end
-- the #1 fix is a death, so no screen leaves a cooldown out for it
NS.Coach = function() return { { id = "SURVIVAL:repeat:Slam", rung = 2, title = "Watch for Slam", tab = "SURVIVAL",
    proof = "4 of your last 10 counted deaths", check = "Deaths to Slam", basis = "Your own deaths", cause = "Slam" } } end

print("the lookup")
check("Time Dilation: the game says 0, so unknown", NS.RealCooldown(TD) == nil)
check("Rewind: the same", NS.RealCooldown(REWIND) == nil)
check("Obsidian Scales: the recharge, 90 s", NS.RealCooldown(SCALES) == 90)

print("the timeline")
local tl = NS.CooldownTimeline()
local byId = {}
for _, r in ipairs(tl and tl.rows or {}) do byId[r.id] = r end
check("Time Dilation goes by the build's 64 s", byId[TD] and byId[TD].realCd == 64 and byId[TD].cdFrom == "build",
    byId[TD] and tostring(byId[TD].realCd))
check("Rewind by the build's 180 s", byId[REWIND] and byId[REWIND].realCd == 180 and byId[REWIND].cdFrom == "build",
    byId[REWIND] and tostring(byId[REWIND].realCd))

print("card 2")
HindsightCharDB.view = "focus"
print = quiet; P.draw("EXECUTION"); print = P.realPrint
local b2 = UI.board and UI.board.blocks and UI.board.blocks[2]
local cat = {}
for _, r in ipairs(b2 and b2.rows or {}) do cat[r.id] = r.cat end
check("Time Dilation on time", cat[TD] == "ok", cat[TD])
check("Rewind on time", cat[REWIND] == "ok", cat[REWIND])
check("Time Spiral missed", cat[SPIRAL] == "miss", cat[SPIRAL])
check("Obsidian Scales missed", cat[SCALES] == "miss", cat[SCALES])
check("the chip: \"2 missed\"", b2 and b2.chip == "2 missed", b2 and b2.chip)

print("Coach Summary")
print = quiet; P.draw("OVERVIEW"); print = P.realPrint
local card = UI.nextPull and UI.nextPull.cards and UI.nextPull.cards[3]
check("the same chip", card and b2 and card.chip == b2.chip, card and card.chip)
local said = ""
for _, l in ipairs(card and card.lines or {}) do said = said .. " " .. NS.CoachRichText(l) end
check("it never says \"Nothing else on time\"", not said:find("Nothing else on time", 1, true), said)

print("Deep dive")
HindsightCharDB.view = "deep"
print = quiet; P.draw("EXECUTION"); print = P.realPrint
HindsightCharDB.view = "focus"
local answer = ""
for _, sec in ipairs((UI.ddDrawn or {}).sections or {}) do
    if sec.question == UI.DD_Q.cooldowns then answer = tostring(sec.answer or "") end
end
check("\"2 of 4 on time.\"", answer:find("^2 of 4 on time%.") ~= nil, answer)
check("  it names Time Spiral and Obsidian Scales as missed", answer:find("Time Spiral", 1, true) ~= nil
    and answer:find("Obsidian Scales", 1, true) ~= nil, answer)
check("  and never Time Dilation or Rewind", not answer:find("Time Dilation", 1, true)
    and not answer:find("Rewind", 1, true), answer)
-- item 2 (owner, Dec 27 evening): one sentence per spell, at the
-- timeline's and Stay Alive's moments ("missed Obsidian Scales at 1:40"
-- and "didn't press Obsidian Scales at 1:43 or 2:11" in one answer)
local nScales = select(2, answer:gsub("Obsidian Scales", ""))
check("  Obsidian Scales named once", nScales == 1, nScales .. ": " .. answer)
check("  at the timeline's moments, 1:43 or 2:11", answer:find("You didn't press Obsidian Scales at 1:43 or 2:11.", 1, true)
    ~= nil, answer)
check("  never at the box's edge, 1:40", not answer:find("1:40", 1, true), answer)
check("  Time Spiral once, at its window", select(2, answer:gsub("Time Spiral", "")) == 1
    and answer:find("You missed Time Spiral at 2:30.", 1, true) ~= nil, answer)
do
    local mom = {}
    for _, m in ipairs(tl and tl.moments or {}) do
        for _, w in ipairs(m.who or {}) do if w.id == SCALES then mom[#mom + 1] = NS.Clock(m.t) end end
    end
    check("  the timeline's top lane has the same moments", table.concat(mom, " ") == "1:43 2:11", table.concat(mom, " "))
end

CS.GetSpellBaseCooldown, CS.GetSpellCharges = realBase, realCharges
rawset(_G, "GetSpellBaseCooldown", realGlobal)
NS.CooldownTimeline, NS.CooldownTiming, NS.LongestPullOnBoss, NS.Coach = realTL, realCT, realLP, realCoach
NS.SpellName = realName
print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.done("harness_cdzero")
