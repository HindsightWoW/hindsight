-- harness_livedmoment.lua
--
-- "COULD YOU HAVE LIVED?" NAMES A TOP-PLAYER MOMENT JUST BEFORE THE DEATH
-- (owner's Sunday raid review, item 6). When top players press a personal
-- defensive within 15 s before a counted death (NS.CoachDeathMoment), the
-- cell says so: "Obsidian Scales was ready, not pressed · top players
-- press it at 3:34" (pull 16, Blight Vein 3:38).
--   * the verdict on its line, the moment on the line under it, both
--     inside the column
--   * another defensive's verdict names the moment's spell
--   * a death with no moment in those 15 s keeps its words alone
-- Stay Alive's Deep dive, on made-up pulls (harness_dec26alive's shape).

local P = dofile("b_prelude.lua")
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local NS, check = P.NS, P.check
local UI = NS.UI
local quiet = function() end
if NS.Frame then NS.Frame:Show() end
print = quiet; NS.DemoToggle("healer"); print = P.realPrint

local SCALES = 363916
local realName = NS.SpellName
NS.SpellName = function(id) return (tonumber(id) == SCALES) and "Obsidian Scales" or realName(id) end
local realDM, realLP = NS.DefensiveMoments, NS.LongestPullOnBoss
NS.DefensiveMoments = function(sid)
    if tonumber(sid) == SCALES then return { { t = 103, pct = 80 }, { t = 131, pct = 70 }, { t = 214, pct = 100 } } end
    return nil
end
NS.LongestPullOnBoss = function() return 278 end

local MM = NS.MM
local sel = NS.SelectedEncounter()
local id = tostring(sel and sel.id)
local function death(t, name, o)
    local d = { t = t, spellName = name, cause = name, causeID = 1317955, pressedChecked = true, pressed = {} }
    for k, v in pairs(o or {}) do d[k] = v end
    return d
end
local scalesReady = { availChecked = true, avail = { "Obsidian Scales" } }
local stoneReady = { availChecked = true, avail = { "Healthstone" } }
local function pull(i, deaths)
    return { ts = 1000 + i * 100, date = "2026-12-27 21:00", duration = 300, dur = 300, success = false,
        deaths = deaths, groupDeaths = {} }
end
local pulls = {
    pull(1, { death(218.05, "Blight Vein", scalesReady) }),    -- 3:38, the 3:34 moment 4 s before
    pull(2, { death(111.9, "Rot Bite", stoneReady) }),          -- 1:51, the 1:43 moment; Healthstone's verdict
    pull(3, { death(274.2, "Dread Roar", scalesReady) }),       -- 4:34, no moment in the 15 s before
    pull(4, {}),
}
local hist = { encounters = { [id .. "-16"] = { name = sel.name, pulls = pulls } }, runs = {}, sessionLog = {} }
local realH, realSP = MM.Hist, NS.SelectedPull
local lp = realSP and realSP()
MM.Hist = function() return hist end
NS.SelectedPull = function()
    local c = {}
    for k, v in pairs(lp or {}) do c[k] = v end
    c.difficultyID, c.specKey, c.kind = 16, "Evoker:Preservation", "boss"
    return c
end
print = quiet; P.draw("SURVIVAL"); print = P.realPrint
local dd = UI.ddDrawn or {}
local function rowAt(t) for _, r in ipairs(dd.counted or {}) do if math.floor(r.t or 0) == t then return r end end end

local r = rowAt(218)
check("Blight Vein at 3:38: \"Obsidian Scales was ready, not pressed \194\183 top players press it at 3:34\"",
    r and r.lived == "Obsidian Scales was ready, not pressed \194\183 top players press it at 3:34", r and r.lived)
check("  the verdict on its line, the moment under it", r and r.livedFs and r.momentFs
    and P.plain(r.livedFs.__text or "") == "Obsidian Scales was ready, not pressed"
    and P.plain(r.momentFs.__text or "") == "top players press it at 3:34", r and r.momentFs and r.momentFs.__text)
local function fits(fs)
    local w = fs and fs.GetWidth and fs:GetWidth() or 0
    return fs and NS.T.SafeWidth(P.plain(fs.__text or ""), fs.__size or 13) <= w
end
check("  both inside the column", r and fits(r.livedFs) and fits(r.momentFs))
r = rowAt(111)
check("Rot Bite at 1:51, Healthstone ready: the moment names its spell",
    r and r.lived == "Healthstone was ready, not pressed \194\183 top players press Obsidian Scales at 1:43", r and r.lived)
r = rowAt(274)
check("Dread Roar at 4:34, no moment in the 15 s before: its words alone",
    r and r.lived == "Obsidian Scales was ready, not pressed" and r.momentFs == nil, r and r.lived)

MM.Hist, NS.SelectedPull = realH, realSP
NS.DefensiveMoments, NS.LongestPullOnBoss, NS.SpellName = realDM, realLP, realName
pcall(SlashCmdList.HINDSIGHT, "demo off")
P.done("harness_livedmoment")
