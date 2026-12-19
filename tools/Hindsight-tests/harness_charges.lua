-- harness_charges.lua
--
-- What was pressed, and what was ready (release 1, task 3).
--
-- In combat the game hides cooldowns and charges, which is exactly when
-- a death snapshot runs. SnapshotAvailability used to ignore charges:
-- a two-charge defensive with one spent read "on cooldown", and a spell
-- watched longer than its cooldown read "ready" by default. Now each
-- defensive's charges and recharge are read out of combat
-- (CacheCooldowns), and NS.EstimateCharges runs them forward through
-- the presses logged since. When that isn't certain the answer is
-- "can't tell" - never "ready".
--
-- Covers, as the plan asks: one charge, two charges with one spent, two
-- spent, and unreadable. Then the snapshot itself, the presses saved
-- with a death, and (owner, task 3) passives left out: a tracked
-- defensive the game reports as passive has no button to press.

local M = dofile("wowstub.lua")
local NOW = 1000
M.set("GetTime", function() return NOW end)
M.set("issecretvalue", function() return false end)
M.set("issecrettable", function() return false end)

-- what the game answers; nil = hidden (secret in combat)
local CHARGES, CD = {}, {}
local PASSIVE = {}          -- [sid] = true, or "error" for an unreadable answer
M.set("C_Spell", {
    GetSpellName = function(sid) return "Spell" .. sid end,
    GetSpellTexture = function() return 1 end,
    GetSpellCharges = function(sid) return CHARGES[sid] end,
    GetSpellCooldown = function(sid)
        local c = CD[sid]
        if not c then error("secret") end           -- unreadable, as in combat
        return { startTime = c[1], duration = c[2] }
    end,
    GetSpellBaseCooldown = function() return nil end,
    IsSpellPassive = function(sid)
        if PASSIVE[sid] == "error" then error("secret") end
        return PASSIVE[sid] == true
    end,
})

local ROOT = M.mustLoad({ "MM_Core.lua" })
local MM = ROOT.MM
ROOT.ClockOffset = function() return 0 end
ROOT.AuraUp = function() return false end
ROOT.MitLog = {}
local function press(sid, t) ROOT.MitLog[#ROOT.MitLog + 1] = { sid = sid, name = "Spell" .. sid, start = t } end

local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        fails = fails + 1
        print("  FAIL  " .. name .. (got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
local function near(a, b) return type(a) == "number" and math.abs(a - b) < 0.01 end

local ONE, TWO = 498, 871           -- Divine Protection; Shield Wall (2 charges here)
MythicMirrorCharDB.defensives = { ONE, TWO }

print("1. the estimate on its own")
do
    local one = { max = 1, recharge = 120, anchorT = 1000, anchorP = 1 }
    local e = MM.EstimateCharges(one, { 1010 }, 1050)
    check("one charge, pressed 40 s ago: not ready", e.state == "notReady", e.state)
    check("back in 80 s", near(e.remain, 80), e.remain)
    e = MM.EstimateCharges(one, { 1010 }, 1131)
    check("one charge, recharged: ready, 1 of 1", e.state == "ready" and e.charges == 1 and e.max == 1, e.state)

    local two = { max = 2, recharge = 120, anchorT = 1000, anchorP = 2 }
    e = MM.EstimateCharges(two, { 1010 }, 1050)
    check("two charges, one spent: ready", e.state == "ready", e.state)
    check("with 1 of 2 left", e.charges == 1 and e.max == 2, e.charges)
    e = MM.EstimateCharges(two, { 1010, 1020 }, 1050)
    check("two charges, both spent: not ready", e.state == "notReady", e.state)
    check("the first is back in 80 s", near(e.remain, 80), e.remain)
    e = MM.EstimateCharges(two, { 1010, 1020 }, 1131)
    check("both spent, one recharged: ready, 1 of 2", e.state == "ready" and e.charges == 1, e.charges)
    e = MM.EstimateCharges(two, { 1010, 1020 }, 1251)
    check("both recharged: 2 of 2", e.state == "ready" and e.charges == 2, e.charges)
    e = MM.EstimateCharges({ max = 2, recharge = 120, anchorT = 1000, anchorP = 1.5 }, {}, 1030)
    check("a part-recharged anchor counts on: 1.75 is 1 charge", e.state == "ready" and e.charges == 1, e.charges)
    e = MM.EstimateCharges(two, { 1010, 1020 }, 1129)
    check("1.5 s or less from a charge: can't tell, not 'not ready'", e.state == "unknown", e.state)
end

print("2. unreadable: can't tell, never ready")
do
    check("nothing read at all", MM.EstimateCharges(nil, {}, 1050).state == "unknown")
    check("no recharge cached", MM.EstimateCharges({ max = 2 }, {}, 1050).state == "unknown")
    check("never read out of combat, nothing watched",
        MM.EstimateCharges({ max = 1, recharge = 120 }, {}, 1050).state == "unknown")
    local e = MM.EstimateCharges({ max = 1, recharge = 120 }, {}, 1050, 1000)
    check("watched 50 s of a 120 s cooldown: can't tell", e.state == "unknown", e.state)
    e = MM.EstimateCharges({ max = 1, recharge = 120 }, {}, 1121, 1000)
    check("watched a whole recharge with no press: ready (it can't not be)", e.state == "ready", e.state)
    e = MM.EstimateCharges({ max = 2, recharge = 120 }, { 1130 }, 1135, 1000)
    check("two charges, unknown start, one press: can't tell how many", e.state == "unknown"
        or (e.state == "ready" and e.charges == nil), e.state)
    e = MM.EstimateCharges({ max = 1, recharge = 120, anchorT = 1000, anchorP = 1 }, { 1010, 1030 }, 1050)
    check("a press the recharge can't explain: can't tell", e.state == "unknown", e.state)
end

print("3. the cache, read out of combat")
do
    CHARGES[TWO] = { currentCharges = 2, maxCharges = 2, cooldownStartTime = 0, cooldownDuration = 120 }
    CD[ONE] = { 0, 0 }
    NOW = 1000
    MM.CacheCooldowns()
    local a, b = MM.cdInfo[TWO], MM.cdInfo[ONE]
    check("two charges: max and recharge cached", a and a.max == 2 and a.recharge == 120)
    check("two charges: full at the anchor", a and a.anchorP == 2 and a.anchorT == 1000)
    check("one charge: ready at the anchor, recharge unknown yet", b and b.anchorP == 1 and b.recharge == nil)
    CD[ONE] = { 990, 60 }               -- on cooldown: its real length shows
    MM.CacheCooldowns()
    check("one charge on cooldown: recharge and part-way anchor", near(MM.cdInfo[ONE].recharge, 60)
        and near(MM.cdInfo[ONE].anchorP, 10 / 60), MM.cdInfo[ONE].anchorP)
    CD[ONE] = { 0, 0 }
    MM.CacheCooldowns()
    -- into combat: both hidden; the cache keeps its anchor
    CHARGES[TWO], CD[ONE] = nil, nil
    MM.CacheCooldowns()
    check("in combat the cache keeps the last real read", MM.cdInfo[TWO].anchorP == 2 and MM.cdInfo[TWO].anchorT == 1000)
end

print("4. the death snapshot")
local function tool(tools, sid)
    for _, t in ipairs(tools) do if t.sid == sid then return t end end
end
local function inAvail(avail, sid)
    for _, n in ipairs(avail) do if n == "Spell" .. sid then return true end end
    return false
end
do
    -- in combat: hidden; Shield Wall pressed once, Divine Protection once
    press(TWO, 1010); press(ONE, 1020)
    NOW = 1050
    local avail, _, tools = MM.SnapshotAvailability()
    local two, one = tool(tools, TWO), tool(tools, ONE)
    check("two charges, one spent: ready, 1 of 2", two.ready == true and two.charges == 1 and two.maxCharges == 2)
    check("and counted as up", inAvail(avail, TWO))
    check("one charge, spent: not ready (recharge from the cooldown read)", one.ready == false and one.unknown == nil,
        tostring(one.ready))
    check("and not counted as up", not inAvail(avail, ONE))
    press(TWO, 1040)
    avail, _, tools = MM.SnapshotAvailability()
    two = tool(tools, TWO)
    check("two spent: not ready", two.ready == false and two.charges == 0)
    check("and not counted as up", not inAvail(avail, TWO))

    -- unreadable and never cached: can't tell
    local NEW = 22812
    MythicMirrorCharDB.defensives = { ONE, TWO, NEW }
    MM.watchSince = 1040
    avail, _, tools = MM.SnapshotAvailability()
    local n = tool(tools, NEW)
    check("never read: can't tell", n.unknown == true and n.ready == nil, tostring(n.ready))
    check("and never counted as up", not inAvail(avail, NEW))
    MythicMirrorCharDB.defensives = { ONE, TWO }

    -- a full log that may have dropped presses: can't tell
    local saved = ROOT.MitLog
    ROOT.MitLog = {}
    for i = 1, 60 do press(ONE, 1001 + i * 0.1) end
    ROOT.MIT_LOG_MAX = 60
    local e = MM.EstimateSpell(TWO, 1050)
    check("a full log starting after the anchor: can't tell", e.state == "unknown", e.state)
    ROOT.MitLog = saved

    -- out of combat, readable: the game's own count
    CHARGES[TWO] = { currentCharges = 1, maxCharges = 2, cooldownStartTime = 1040, cooldownDuration = 120 }
    CD[TWO] = { 1040, 120 }              -- the cooldown shows the next charge only
    avail, _, tools = MM.SnapshotAvailability()
    two = tool(tools, TWO)
    check("readable, 1 of 2: ready, whatever the cooldown says", two.ready == true and two.charges == 1 and not two.derived)
    CHARGES[TWO].currentCharges = 0
    avail, _, tools = MM.SnapshotAvailability()
    two = tool(tools, TWO)
    check("readable, 0 of 2: not ready, back at the recharge", two.ready == false and near(two.remain, 110), two.remain)
    CHARGES[TWO], CD[TWO] = nil, nil
end

print("5. what was pressed in the 10 s before a death")
do
    ROOT.MitLog = {}
    press(ONE, 1035); press(TWO, 1046.04); press(33206, 1048)   -- 33206: Pain Suppression, a group tool
    MM.IsExternalDefensive = MM.IsExternalDefensive or function() return false end
    local p = MM.PressedBefore(1050, 10)
    check("presses in the window are saved", #p == 1, #p)
    check("with when: 4 s before", p[1] and p[1].sid == TWO and near(p[1].ago, 4), p[1] and p[1].ago)
    check("a group tool is left out", (function() for _, x in ipairs(p) do if x.sid == 33206 then return false end end return true end)())
    press(TWO, 1049)
    p = MM.PressedBefore(1050, 10)
    check("oldest first", #p == 2 and p[1].ago > p[2].ago)
    ROOT.MitLog = nil
    check("no cast log: nil, not 'nothing pressed'", MM.PressedBefore(1050, 10) == nil)
end

print("6. /hind defcheck exists and is read-only")
do
    local f = io.open("Hindsight/Core.lua", "r"); local src = f:read("*a"); f:close()
    local body = src:match('elseif cmd == "defcheck" then(.-)\n    elseif cmd == ')
    check("the command is there", body ~= nil)
    check("it prints charges, recharge, last press and the estimate", body
        and body:find("charges", 1, true) and body:find("recharge", 1, true)
        and body:find("last press", 1, true) and body:find("estimate", 1, true))
    check("it writes nothing", body and not body:find("MythicMirrorCharDB%.[%w_]+%s*=")
        and not body:find("CacheCooldowns", 1, true) and not body:find("table.insert", 1, true))
end

print("7. a passive tracked defensive is left out, for every class")
do
    -- Renewing Blaze (Evoker) has had no button since Midnight: Obsidian
    -- Scales triggers it. 31230 (Cheat Death, Rogue) stands for any other
    -- class: the rule asks the game, not a class list.
    local BLAZE, CHEAT, UNREAD = 374348, 31230, 55233
    PASSIVE[BLAZE], PASSIVE[CHEAT], PASSIVE[UNREAD] = true, true, "error"
    MythicMirrorCharDB.defensives = { ONE, TWO, BLAZE, CHEAT, UNREAD }
    MM.watchSince = 0
    NOW = 5000
    MM.cdInfo[BLAZE], MM.cdInfo[CHEAT] = nil, nil
    CD[BLAZE], CD[CHEAT] = { 0, 0 }, { 0, 0 }
    MM.CacheCooldowns()
    check("the cache skips passives", MM.cdInfo[BLAZE] == nil and MM.cdInfo[CHEAT] == nil)
    local avail, _, tools, registered = MM.SnapshotAvailability()
    check("Renewing Blaze is not in the snapshot", tool(tools, BLAZE) == nil)
    check("nor another class's passive", tool(tools, CHEAT) == nil)
    check("neither counts as up", not inAvail(avail, BLAZE) and not inAvail(avail, CHEAT))
    check("nor as registered", registered == 3 + #(MythicMirrorCharDB.defItems or {}), registered)
    check("an unreadable passive flag keeps the spell", tool(tools, UNREAD) ~= nil)
    check("the saved list is untouched", #MythicMirrorCharDB.defensives == 5)
    CD[BLAZE], CD[CHEAT] = nil, nil
    MythicMirrorCharDB.defensives = { ONE, TWO }
end

if fails > 0 then print(("harness_charges: %d FAILED"):format(fails)); os.exit(1) end
print("harness_charges: all passed")
