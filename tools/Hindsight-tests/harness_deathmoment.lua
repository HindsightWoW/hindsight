-- harness_deathmoment.lua
--
-- A TOP-PLAYER MOMENT UNDER THE LAST COUNTED DEATH, JUDGED ON THE DEATH'S
-- OWN PULL (owner's Sunday raid review, item 5). Under the last counted
-- death (pull 20, 1:51) top players' Obsidian Scales moment at 1:43 is 8 s
-- before, and Focus said nothing: Scales was pressed on the last pull, and
-- the line was judged there.
--   * NS.CoachDeathMoment: the class's first personal defensive with a top
--     players' moment at the death or up to 15 s before it, the closest;
--     pressed or not from that death's own snapshot
--   * its line: "Top players press Obsidian Scales at 1:43, 8 s before.
--     You didn't press it."; none when the death's snapshot shows it
--     pressed, or on cooldown; none with no moment in those 15 s
--   * Stay Alive Focus draws it under the last counted death, though the
--     last pull pressed Scales

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); NS.DemoToggle("healer"); print = P.realPrint

local SCALES = 363916
local realName = NS.SpellName
NS.SpellName = function(id) return (tonumber(id) == SCALES) and "Obsidian Scales" or realName(id) end
local realDM, realLP = NS.DefensiveMoments, NS.LongestPullOnBoss
NS.DefensiveMoments = function(sid)
    if tonumber(sid) == SCALES then return { { t = 103, pct = 80 }, { t = 131, pct = 70 }, { t = 214, pct = 100 } } end
    return nil
end
NS.LongestPullOnBoss = function() return 278 end
local BOSS = { kind = "boss", specKey = "Evoker:Preservation", difficultyID = 16, encounterID = 3492, duration = 225 }
local function death(t, o)
    local d = { t = t, spellName = "Blight Vein", cause = "Blight Vein", causeID = 1317955, pressedChecked = true, pressed = {} }
    for k, v in pairs(o or {}) do d[k] = v end
    return d
end
local function line(m) return m and m.line and NS.CoachRichText(m.line) or nil end

print("NS.CoachDeathMoment")
local m = NS.CoachDeathMoment(death(111.9), BOSS)
check("a death at 1:51: Obsidian Scales at 1:43, 8 s before", m and m.sid == SCALES and m.t == 103 and m.before == 8,
    m and (tostring(m.t) .. " " .. tostring(m.before)))
check("  \"Top players press Obsidian Scales at 1:43, 8 s before. You didn't press it.\"",
    line(m) == "Top players press Obsidian Scales at 1:43, 8 s before. You didn't press it.", line(m))
m = NS.CoachDeathMoment(death(111.9, { pressed = { { sid = SCALES, name = "Obsidian Scales", ago = 3 } } }), BOSS)
check("pressed in the death's own 10 s: no line", m and m.pressed and line(m) == nil, line(m))
m = NS.CoachDeathMoment(death(111.9, { tools = { { sid = SCALES, name = "Obsidian Scales", ready = false, remain = 40 } } }), BOSS)
check("on cooldown at the death: no line", m and m.ready == false and line(m) == nil, line(m))
m = NS.CoachDeathMoment(death(218.05), BOSS)
check("a death at 3:38: the 3:34 moment, 4 s before", m and m.t == 214 and m.before == 4, m and tostring(m.t))
check("no moment in the 15 s before 2:05 (1:43 is 22 s before): nothing",
    NS.CoachDeathMoment(death(125), BOSS) == nil)
check("a key: nothing", NS.CoachDeathMoment(death(111.9), { kind = "key", specKey = "Evoker:Preservation" }) == nil)

print("Stay Alive Focus: under the last counted death")
-- the last counted death is pull 20's at 1:51; the last pull (shown) pressed Scales
local MM = NS.MM
local sel = NS.SelectedEncounter()
local id = tostring(sel and sel.id)
local pulls = {}
for i = 1, 20 do
    pulls[i] = { ts = 1000 + i * 100, date = "2026-12-27 21:00", duration = 300, dur = 300, success = false,
        deaths = (i == 20) and { death(111.9) } or {}, groupDeaths = {} }
end
pulls[21] = { ts = 1000 + 21 * 100, date = "2026-12-27 21:00", duration = 225, dur = 225, success = false, deaths = {}, groupDeaths = {} }
local hist = { encounters = { [id .. "-16"] = { name = sel.name, pulls = pulls } }, runs = {}, sessionLog = {} }
local realH, realSP = MM.Hist, NS.SelectedPull
local lp = realSP and realSP()
MM.Hist = function() return hist end
NS.SelectedPull = function()
    local c = {}
    for k, v in pairs(lp or {}) do c[k] = v end
    c.difficultyID, c.specKey, c.kind, c.diedAt = 16, "Evoker:Preservation", "boss", 224
    c.castAt, c.castID = { 208 }, { SCALES }
    return c
end
local sv = NS.CoachSurvival()
check("the last counted death: 1:51", sv.last and math.floor(sv.last.t) == 111, sv.last and sv.last.t)
check("its moment, judged on its own pull", line(sv.last and sv.last.moment)
    == "Top players press Obsidian Scales at 1:43, 8 s before. You didn't press it.", line(sv.last and sv.last.moment))
HindsightCharDB.view = "focus"
print = quiet; P.draw("SURVIVAL"); print = P.realPrint
local drawn
for _, e in ipairs(UI.coachLayout or {}) do if e.key == "defuses" and e.fs then drawn = P.plain(e.fs.__text or "") end end
check("Focus draws it", drawn == "Top players press Obsidian Scales at 1:43, 8 s before. You didn't press it.", drawn)

MM.Hist, NS.SelectedPull = realH, realSP
NS.DefensiveMoments, NS.LongestPullOnBoss, NS.SpellName = realDM, realLP, realName
pcall(SlashCmdList.HINDSIGHT, "demo off")
P.done("harness_deathmoment")
