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
--
-- UPDATED (owner, Dec 27 night, /hind cds in game: Time Dilation "game
-- 1s", Rewind "game 0s"; the 0-only fix didn't catch them): any game
-- answer under 2 s, 0 or global-cooldown level, is unknown and the
-- build's value is used. Time Dilation now answers 1 s, Rewind 0, and
-- /hind cds prints "game said Ns: unknown, build's used" for both.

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
local BASE = { [TD] = 1000, [REWIND] = 0, [SCALES] = 0 }   -- ms: 1 s and 0, as the game said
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
do
    local d, _, how, said = NS.RealCooldown(TD)
    check("Time Dilation: the game says 1 s, so unknown", d == nil and said == 1 and how == "C_Spell.GetSpellBaseCooldown",
        tostring(d) .. " " .. tostring(how) .. " " .. tostring(said))
    d, _, how, said = NS.RealCooldown(REWIND)
    check("Rewind: the game says 0, so unknown", d == nil and said == 0 and how == "C_Spell.GetSpellBaseCooldown",
        tostring(d) .. " " .. tostring(how) .. " " .. tostring(said))
    BASE[TD] = 1999
    check("1.999 s is still unknown", NS.RealCooldown(TD) == nil)
    BASE[TD] = 2000
    check("2 s is the game's answer", NS.RealCooldown(TD) == 2)
    BASE[TD] = 1000
    -- C_Spell says 1 s, the global call knows: the global's answer
    rawset(_G, "GetSpellBaseCooldown", function(id) return (id == TD) and 64000 or BASE[id] end)
    local d1, _, how1 = NS.RealCooldown(TD)
    check("C_Spell says 1 s, the global call 64 s: 64 s, from the global call", d1 == 64 and how1 == "GetSpellBaseCooldown",
        tostring(d1) .. " " .. tostring(how1))
    rawset(_G, "GetSpellBaseCooldown", function(id) return BASE[id] end)
end
check("Obsidian Scales: the recharge, 90 s", NS.RealCooldown(SCALES) == 90)

print("the timeline")
local tl = NS.CooldownTimeline()
local byId = {}
for _, r in ipairs(tl and tl.rows or {}) do byId[r.id] = r end
check("Time Dilation goes by the build's 64 s", byId[TD] and byId[TD].realCd == 64 and byId[TD].cdFrom == "build",
    byId[TD] and tostring(byId[TD].realCd))
check("Rewind by the build's 180 s", byId[REWIND] and byId[REWIND].realCd == 180 and byId[REWIND].cdFrom == "build",
    byId[REWIND] and tostring(byId[REWIND].realCd))

print("/hind cds")
do
    local out = {}
    local realPrint, chat = print, rawget(_G, "DEFAULT_CHAT_FRAME")
    local realAdd = chat and chat.AddMessage
    print = function(...) local t = {} for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
        out[#out + 1] = table.concat(t, " ") end
    if chat then chat.AddMessage = function(_, m) out[#out + 1] = tostring(m) end end
    local okC, errC = pcall(SlashCmdList.HINDSIGHT, "cds")
    print = realPrint
    if chat then chat.AddMessage = realAdd end
    check("/hind cds runs", okC, errC)
    -- a row's line, by its spell id: "  Time Dilation (357170): ..."
    local function line(id)
        for _, l in ipairs(out) do if l:find("(" .. id .. "):", 1, true) then return l end end
        return ""
    end
    check("Time Dilation: \"game said 1s: unknown, build's used\", build 64s, on card 2",
        line(TD):find("game said 1s: unknown, build's used", 1, true) ~= nil
        and line(TD):find("build 64s, card 2 yes", 1, true) ~= nil, line(TD))
    check("Rewind: \"game said 0s: unknown, build's used\", build 180s, on card 2",
        line(REWIND):find("game said 0s: unknown, build's used", 1, true) ~= nil
        and line(REWIND):find("build 180s, card 2 yes", 1, true) ~= nil, line(REWIND))
    check("Obsidian Scales: the game's 90 s", line(SCALES):find("game 90s (GetSpellCharges)", 1, true) ~= nil,
        line(SCALES))
end

print("the defensives' cache reads the game by the same rule")
do
    local MM = NS.MM
    local c = rawget(_G, "MythicMirrorCharDB")
    local savedDefs = c and c.defensives
    local realAD = MM.ActiveDefensives
    MM.ActiveDefensives = function() return { TD, REWIND } end
    rawset(_G, "GetSpellBaseCooldown", function(id) return BASE[id] end)
    MM.cdBase[TD], MM.cdBase[REWIND] = nil, nil
    if c then c.defensives = { TD, REWIND } end
    local okK, errK = pcall(MM.CacheCooldowns)
    check("CacheCooldowns runs", okK, errK)
    check("1 s and 0 leave no base cooldown", MM.cdBase[TD] == nil and MM.cdBase[REWIND] == nil,
        tostring(MM.cdBase[TD]) .. " " .. tostring(MM.cdBase[REWIND]))
    rawset(_G, "GetSpellBaseCooldown", function(id) return (id == TD) and 64000 or BASE[id] end)
    pcall(MM.CacheCooldowns)
    check("C_Spell says 1 s, the global call 64 s: 64 s", MM.cdBase[TD] == 64, tostring(MM.cdBase[TD]))
    rawset(_G, "GetSpellBaseCooldown", function(id) return BASE[id] end)
    MM.cdBase[TD], MM.cdBase[REWIND] = nil, nil
    MM.cdInfo[TD], MM.cdInfo[REWIND] = nil, nil
    MM.ActiveDefensives = realAD
    if c then c.defensives = savedDefs end
end

print("the 60 s filter")
do
    local tl2 = NS.CooldownTimeline()
    local by = {}
    for _, r in ipairs(tl2 and tl2.rows or {}) do by[r.id] = r end
    check("neither goes by the game's answer", by[TD] and by[TD].cdFrom == "build" and by[REWIND] and by[REWIND].cdFrom == "build")
end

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
