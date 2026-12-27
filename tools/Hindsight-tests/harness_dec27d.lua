-- harness_dec27d.lua
--
-- THE OWNER'S FOLLOW-UPS TO ac448c7 (Dec 27).
--
--   1. a raid-wide cooldown on a damage dealer or a tank (Rallying Cry,
--      Darkness, Anti-Magic Zone, Zephyr...) is never a plan line: the
--      plan is what the player presses, the raid's note holds assignments.
--      Its box stays on the timeline. A healer keeps theirs
--   2. rows, plan lines and verdicts only for buttons the player has:
--      Preservation's Rescue window at 4:36 on Ula'tek shows nothing to a
--      player without Rescue talented (NS.HasButton: the spellbook, or a
--      press on the pull)

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
NS.Refresh = function() end
local function demo(d) print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. d); print = P.realPrint end

local IV, RALLY, DARK, ZEPHYR, REWIND = 12472, 97462, 196718, 374227, 363534
local STASIS, SPIRAL, RESCUE, TRK = 370537, 374968, 370665, 1297761
local MYTHIC = 16
local NAMES = { [IV] = "Icy Veins", [RALLY] = "Rallying Cry", [DARK] = "Darkness", [ZEPHYR] = "Zephyr",
    [REWIND] = "Rewind", [STASIS] = "Stasis", [SPIRAL] = "Time Spiral", [RESCUE] = "Rescue",
    [TRK] = "Voracious Heart of Ula'tek" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or realName(id) end

local CS = rawget(_G, "C_Spell")
local realBase, realCharges = CS and CS.GetSpellBaseCooldown, CS and CS.GetSpellCharges
CS.GetSpellBaseCooldown = function() return 120000 end
CS.GetSpellCharges = function() return nil end
local realCan, realKnown, realWorn, realPress = NS.CanPress, NS.RefSpellKnown, NS.EquippedOnUseSpells, NS.Pressable
local realLP = NS.LongestPullOnBoss
NS.CanPress = function() return true end
NS.RefSpellKnown = function() return true end
NS.EquippedOnUseSpells = function() return {} end
NS.LongestPullOnBoss = function() return 300 end
-- the player's spellbook: everything but what NOT holds
local NOT = {}
NS.Pressable = function(id) return not NOT[tonumber(id)] end

local function pull(o)
    o = o or {}
    local p = { castAt = {}, castID = {}, duration = o.duration or 330, kill = true, difficultyID = MYTHIC,
        specKey = o.spec or "Mage:Frost", role = o.role or "DAMAGER", kind = "boss", encounterID = 3492 }
    for _, c in ipairs(o.casts or {}) do p.castAt[#p.castAt + 1] = c[2]; p.castID[#p.castID + 1] = c[1] end
    return p
end
local function planText(p, prof)
    return table.concat(NS.PlanText(NS.NextPullPlan(p, prof)) or {}, " | ")
end
local function tl(p, prof)
    local t = NS.CooldownTimeline(p, prof)
    local by = {}
    for _, r in ipairs(t and t.rows or {}) do by[r.id] = r end
    return by
end
-- the windows are worked out before the demo scene goes on: a demo's
-- made-up player has every button (NS.HasButton); this pull is the player's
local function card2(p, prof)
    local ct = NS.CooldownTiming(p, prof)
    demo("dps")
    local rot = P.deep(NS.RotationDiff())
    rot.window = 300
    local b = NS.CoachBoard({ rot = rot, role = p.role, pull = p, prof = prof, timing = ct }).blocks[2]
    demo("off")
    local by = {}
    for _, r in ipairs(b.rows or {}) do by[r.id] = r end
    return b, by
end

-- ======================================================================
print("1. a raid-wide cooldown is never a plan line on a damage dealer or a tank")
do
    -- a window (Rallying Cry) and a top players' moment (Darkness)
    local prof = { cdRows = { { IV, 120, "burst" }, { RALLY, 180, "raid" }, { DARK, 180, "def" } },
        cdWindowsDiff = "mythic", cdWindows = { { IV, 20, 40 }, { RALLY, 103, 110 } },
        defMoments = { [tostring(DARK)] = { { 160, 60 } } }, defMomentsDiff = "mythic" }
    local p = pull({ casts = { { IV, 25 } } })
    local text = planText(p, prof)
    check("damage dealer: the plan has Icy Veins only", text == "0:20 Icy Veins", text)
    local by = tl(p, prof)
    check("  the timeline keeps Rallying Cry's box", by[RALLY] and #by[RALLY].windows == 1
        and by[RALLY].status == "Top players' raids use it at 1:43", by[RALLY] and by[RALLY].status)
    check("  and Darkness's", by[DARK] and by[DARK].boxes and #by[DARK].boxes == 1
        and by[DARK].status == "Top players' raids use it at 2:40", by[DARK] and by[DARK].status)
    local tp = pull({ spec = "Demon Hunter:Vengeance", role = "TANK", casts = { { IV, 25 } } })
    text = planText(tp, prof)
    check("tank: no Rallying Cry or Darkness line", text == "0:20 Icy Veins", text)
    -- Zephyr on Augmentation: the build ships it "raid"
    local aug = { cdRows = { { IV, 120, "burst" }, { ZEPHYR, 120, "raid" } }, cdWindowsDiff = "mythic",
        cdWindows = { { IV, 20, 40 }, { ZEPHYR, 103, 110 } } }
    text = planText(pull({ spec = "Evoker:Augmentation", casts = { { IV, 25 } } }), aug)
    check("Augmentation: no Zephyr line", text == "0:20 Icy Veins", text)
    -- a healer keeps theirs
    local hprof = { cdRows = { { STASIS, 90, "heal" }, { REWIND, 180, "raid" }, { ZEPHYR, 120, "raid" } },
        cdWindowsDiff = "mythic", cdWindows = { { STASIS, 20, 40 }, { REWIND, 103, 110 } },
        defMoments = { [tostring(ZEPHYR)] = { { 160, 60 } } }, defMomentsDiff = "mythic" }
    text = planText(pull({ spec = "Evoker:Preservation", role = "HEALER" }), hprof)
    check("healer: Rewind's and Zephyr's lines stay", text == "0:20 Stasis | 1:43 Rewind | 2:40 Zephyr", text)
end

-- ======================================================================
print("2. Rescue untalented: nothing")
do
    -- Preservation on Ula'tek as the build ships it: Time Spiral at 1:47,
    -- Rescue at 4:36
    local prof = { cdRows = { { STASIS, 90, "heal" } }, cdWindowsDiff = "mythic",
        cdWindows = { { STASIS, 20, 40 }, { SPIRAL, 107, 111 }, { RESCUE, 276, 280 } } }
    local p = pull({ spec = "Evoker:Preservation", role = "HEALER", casts = { { STASIS, 25 }, { SPIRAL, 108 } } })
    NOT = { [RESCUE] = true }
    check("NS.HasButton: no Rescue in the spellbook, none pressed: no", NS.HasButton(RESCUE, p) == false)
    local ct = NS.CooldownTiming(p, prof)
    check("no Rescue window judged", ct.ids[STASIS] and ct.ids[SPIRAL] and not ct.ids[RESCUE])
    check("  never the coach's miss", NS.CooldownTimingMiss(ct) == nil)
    local by = tl(p, prof)
    check("no Rescue row on the timeline", by[STASIS] and by[SPIRAL] and not by[RESCUE])
    local text = planText(p, prof)
    check("no Rescue plan line", text == "0:20 Stasis | 1:47 Time Spiral", text)
    local b, cb = card2(p, prof)
    check("card 2: no Rescue row, no count: \"2 of 2 on time\"", not cb[RESCUE] and b.chip == "2 of 2 on time", b.chip)
    check("not Rescue's own: Time Spiral's 1:47 stays", cb[SPIRAL] and cb[SPIRAL].cat == "ok")
    -- talented: it comes back, missed
    NOT = {}
    ct = NS.CooldownTiming(p, prof)
    check("Rescue talented: its window is judged, not pressed", ct.ids[RESCUE]
        and (NS.CooldownTimingMiss(ct) or {}).id == RESCUE)
    by = tl(p, prof)
    check("  its row: \"Not pressed\"", by[RESCUE] and by[RESCUE].status == "Not pressed", by[RESCUE] and by[RESCUE].status)
    text = planText(p, prof)
    check("  its plan line: 4:36", text == "0:20 Stasis | 1:47 Time Spiral | 4:36 Rescue", text)
    b = card2(p, prof)
    check("  and the chip counts it", b.chip == "1 missed", b.chip)
    -- not in the spellbook now, but pressed on the pull: yours
    NOT = { [RESCUE] = true }
    local pr = pull({ spec = "Evoker:Preservation", role = "HEALER", casts = { { STASIS, 25 }, { RESCUE, 277 } } })
    check("pressed on the pull: a button you have", NS.HasButton(RESCUE, pr) and NS.CooldownTiming(pr, prof).ids[RESCUE])
    -- a defensive's moment needs the button too
    local mprof = { cdRows = { { STASIS, 90, "heal" } }, cdWindowsDiff = "mythic", cdWindows = { { STASIS, 20, 40 } },
        defMoments = { [tostring(RESCUE)] = { { 200, 60 } } }, defMomentsDiff = "mythic" }
    text = planText(p, mprof)
    check("a top players' moment for a spell you don't have: no line", text == "0:20 Stasis", text)
    -- a trinket keeps its own rule (worn or pressed), never the spellbook's
    NOT = { [TRK] = true }
    NS.EquippedOnUseSpells = function() return { [TRK] = true } end
    local iprof = { cdRows = { { STASIS, 90, "heal" } }, cdWindowsDiff = "mythic", cdWindowsItems = { TRK },
        cdWindows = { { STASIS, 20, 40 }, { TRK, 20, 40 } } }
    check("a worn trinket (never in the spellbook) keeps its window", NS.CooldownTiming(p, iprof).ids[TRK])
    -- a demo scene's made-up player has every button its data names
    NOT = { [RESCUE] = true }
    NS.DemoScene = { castable = {} }
    check("a demo scene: every button is the scene's", NS.HasButton(RESCUE, p) == true)
    NS.DemoScene = nil
    NS.EquippedOnUseSpells = function() return {} end
    NOT = {}
end

CS.GetSpellBaseCooldown, CS.GetSpellCharges = realBase, realCharges
NS.CanPress, NS.RefSpellKnown, NS.EquippedOnUseSpells, NS.Pressable = realCan, realKnown, realWorn, realPress
NS.LongestPullOnBoss = realLP
P.done("harness_dec27d")
