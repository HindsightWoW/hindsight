-- harness_dec27b.lua
--
-- THE OWNER'S FOLLOW-UPS TO 804b4f4 (Dec 27).
--
--   1. a trinket's row (card 2, the timeline, task 12's windows) only when
--      the player wears it (the same on-use spell) or pressed it; else no
--      row, no verdict, no chip count. Its press is set aside (filtID,
--      not in the spellbook), and its verdict sees it
--   2. what isn't a cooldown is never a row: Rake, Cat Form, Water
--      Walking, Drain Life, Demonic Circle (GameLists' notTimed)
--   3. what the player doesn't time is never a row: Time Warp, Bloodlust,
--      Soulstone, Leg Sweep and the like; in Deep dive's casting they sit
--      under "Not compared" with "the raid decides"
--   4. one button, one row: Alter Time's return, Unity Within,
--      Frostwyrm's Fury's second id (GameLists' releases), Odyn's Fury's
--      two (sameCast): one row, one count
--   5. a potion is never a card 2 or timeline row, nor a window; the burst
--      fold still judges it. Potion of Recklessness is a potion

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
NS.Refresh = function() end
local function demo(d) print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. d); print = P.realPrint end
local function rich(x) return NS.CoachRichText and NS.CoachRichText(x or {}) or "" end

local IV, TRK, POT, RECK = 12472, 1297761, 1236616, 1236994
local RAKE, CAT, WW, DL, DC = 1822, 768, 546, 234153, 48018
local TW, BL, SS, LEG, ROAR = 80353, 2825, 20707, 119381, 106898
local AT, ATR, FWF, FWF2, CC, UNITY = 342245, 342247, 279302, 1265384, 443028, 443591
local ODYN, ODYN2, ODYN3 = 385059, 385060, 385062
local MYTHIC = 16
local NAMES = { [IV] = "Icy Veins", [TRK] = "Voracious Heart of Ula'tek", [POT] = "Light's Potential",
    [RAKE] = "Rake", [CAT] = "Cat Form", [WW] = "Water Walking", [DL] = "Drain Life", [DC] = "Demonic Circle",
    [TW] = "Time Warp", [BL] = "Bloodlust", [SS] = "Soulstone", [LEG] = "Leg Sweep", [ROAR] = "Stampeding Roar",
    [AT] = "Alter Time", [FWF] = "Frostwyrm's Fury", [ODYN] = "Odyn's Fury", [CC] = "Celestial Conduit",
    [RECK] = "Potion of Recklessness" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or realName(id) end

-- the game: every spell here has a 2-minute cooldown, and you know it
local CS = rawget(_G, "C_Spell")
local realBase, realCharges = CS and CS.GetSpellBaseCooldown, CS and CS.GetSpellCharges
CS.GetSpellBaseCooldown = function() return 120000 end
CS.GetSpellCharges = function() return nil end
local realCan, realKnown = NS.CanPress, NS.RefSpellKnown
NS.CanPress = function() return true end
NS.RefSpellKnown = function() return true end
local realWorn = NS.EquippedOnUseSpells
local WORN = {}
NS.EquippedOnUseSpells = function() return WORN end

local function pull(o)
    o = o or {}
    local p = { castAt = {}, castID = {}, filtAt = {}, filtID = {}, duration = o.duration or 300, kill = true,
        difficultyID = o.diff or MYTHIC, specKey = "Mage:Frost", role = o.role or "DAMAGER", kind = "boss",
        preAt = o.preAt, preID = o.preID }
    for _, c in ipairs(o.casts or {}) do p.castAt[#p.castAt + 1] = c[2]; p.castID[#p.castID + 1] = c[1] end
    for _, c in ipairs(o.filt or {}) do p.filtAt[#p.filtAt + 1] = c[2]; p.filtID[#p.filtID + 1] = c[1] end
    return p
end
local function timing(p, prof) return NS.CooldownTiming(p, prof) end
local function tlRows(p, prof)
    local tl = NS.CooldownTimeline(p, prof)
    local by = {}
    for _, r in ipairs(tl and tl.rows or {}) do by[r.id] = r end
    return by, tl
end
local function card2(p, prof)
    demo("dps")
    local rot = P.deep(NS.RotationDiff())
    rot.window = 300
    local b = NS.CoachBoard({ rot = rot, role = "DAMAGER", pull = p, prof = prof,
        timing = NS.CooldownTiming(p, prof) }).blocks[2]
    demo("off")
    local by = {}
    for _, r in ipairs(b.rows or {}) do by[r.id] = r end
    return b, by
end

-- ======================================================================
print("1. a trinket's row only when you wear it or pressed it")
do
    local prof = { cdRows = { { IV, 120, "burst" } }, cdWindowsDiff = "mythic", cdWindowsItems = { TRK },
        cdWindows = { { IV, 20, 40 }, { TRK, 20, 40 } } }
    local p = pull({ casts = { { IV, 25 } } })
    WORN = {}
    local ct = timing(p, prof)
    check("not worn, not pressed: no window of its own", ct and ct.ids and ct.ids[IV] and not ct.ids[TRK])
    local n = 0
    for _, r in ipairs(ct and ct.rows or {}) do if r.id == TRK then n = n + 1 end end
    check("  no verdict", n == 0, n)
    local by = tlRows(p, prof)
    check("  no timeline row", by[IV] and not by[TRK])
    check("  and it's back with the cast rates (not a timeline id)", not NS.TimelineIds(p, prof)[TRK])
    local b, cb = card2(p, prof)
    check("  no card 2 row", cb[IV] and not cb[TRK])
    check("  and no chip count: green, \"1 of 1 on time\"", b.tone == "green" and b.chip == "1 of 1 on time", b.chip)

    WORN = { [TRK] = true }
    ct = timing(p, prof)
    check("worn (the same on-use spell): its window", ct and ct.ids and ct.ids[TRK])
    by = tlRows(p, prof)
    check("  its timeline row", by[TRK] ~= nil)
    b, cb = card2(p, prof)
    check("  its card 2 row, not pressed", cb[TRK] and cb[TRK].cat == "miss", cb[TRK] and cb[TRK].cat)
    check("  and the chip counts it: \"1 missed\"", b.chip == "1 missed", b.chip)

    WORN = {}
    -- the game sets a trinket's press aside (not in the spellbook): filtID
    local pp = pull({ casts = { { IV, 25 } }, filt = { { TRK, 30 } } })
    ct = timing(pp, prof)
    check("not worn now, but pressed on the pull: its window", ct and ct.ids and ct.ids[TRK])
    local v
    for _, r in ipairs(ct and ct.rows or {}) do if r.id == TRK then v = r.verdict end end
    check("  its set-aside press is seen: on time, never \"not used\"", v ~= nil and v ~= "not used"
        and v ~= "late", v)
    by = tlRows(pp, prof)
    check("  its timeline row has the press", by[TRK] and by[TRK].uses == 1, by[TRK] and by[TRK].uses)
    check("a spell that isn't on the items list is always kept", NS.ItemTimed(IV, p, prof, {}) == true)
    check("no items list: kept", NS.ItemTimed(TRK, p, { cdWindows = {} }, {}) == true)
end

-- ======================================================================
print("2. forms, damage over time, channels and movement are never rows")
do
    local ROWS = { { IV, 120, "burst" }, { RAKE, 0, "burst" }, { CAT, 0, "burst" }, { WW, 0, "def" },
        { DL, 0, "def" }, { DC, 30, "def" } }
    local prof = { cdRows = ROWS, cdWindowsDiff = "mythic",
        cdWindows = { { IV, 20, 40 }, { RAKE, 5, 15 }, { DC, 50, 60 } } }
    local p = pull({ casts = { { IV, 25 }, { RAKE, 6 }, { CAT, 1 }, { WW, 90 }, { DL, 100 }, { DC, 55 } } })
    for _, id in ipairs({ RAKE, CAT, WW, DL, DC }) do
        check(NAMES[id] .. ": on GameLists' notTimed", NS.NotTimed(id))
    end
    local ct = timing(p, prof)
    check("their windows aren't judged", ct.ids[IV] and not ct.ids[RAKE] and not ct.ids[DC])
    local by = tlRows(p, prof)
    local left = {}
    for _, id in ipairs({ RAKE, CAT, WW, DL, DC }) do if by[id] then left[#left + 1] = NAMES[id] end end
    check("no timeline row for Rake, Cat Form, Water Walking, Drain Life, Demonic Circle", #left == 0 and by[IV] ~= nil,
        table.concat(left, ", "))
    local _, cb = card2(p, prof)
    left = {}
    for id in pairs(cb) do if id ~= IV then left[#left + 1] = NAMES[id] or tostring(id) end end
    check("card 2: Icy Veins only", cb[IV] and #left == 0, table.concat(left, ", "))
    local ids = NS.TimelineIds(p, prof)
    check("they stay with the cast rates (not timeline ids)", ids[IV] and not ids[RAKE] and not ids[CAT]
        and not ids[DL])
end

-- ======================================================================
print("3. the raid's calls are never rows; \"the raid decides\"")
do
    local ROWS = { { IV, 120, "burst" }, { TW, 300, "raid" }, { BL, 300, "raid" }, { SS, 600, "raid" },
        { LEG, 60, "raid" }, { ROAR, 120, "raid" } }
    local prof = { cdRows = ROWS, cdWindowsDiff = "mythic", cdWindows = { { IV, 20, 40 }, { TW, 0, 10 } } }
    local p = pull({ casts = { { IV, 25 }, { TW, 2 }, { SS, 50 }, { LEG, 70 } } })
    local ct = timing(p, prof)
    check("Time Warp's window isn't judged", not ct.ids[TW])
    local by = tlRows(p, prof)
    local left = {}
    for _, id in ipairs({ TW, BL, SS, LEG, ROAR }) do if by[id] then left[#left + 1] = NAMES[id] end end
    check("no timeline row for Time Warp, Bloodlust, Soulstone, Leg Sweep, Stampeding Roar", #left == 0,
        table.concat(left, ", "))
    local b, cb = card2(p, prof)
    check("card 2: Icy Veins only, on time", cb[IV] and not cb[TW] and not cb[SS] and b.chip == "1 of 1 on time",
        b.chip)
    check("reasons: the raid's, and utility", NS.NotTimedReason(TW) == "raid" and NS.NotTimedReason(BL) == "raid"
        and NS.NotTimedReason(SS) == "raid" and NS.NotTimedReason(LEG) == "utility", NS.NotTimedReason(LEG))

    -- the casting: the classifier marks them, Deep dive tags them
    local cprof = { spec = "Frost", samples = 20, castSamples = 20, role = "dps",
        cpm = { [tostring(IV)] = 0.6, [tostring(TW)] = 0.2, [tostring(LEG)] = 0.4, [tostring(DC)] = 0.3,
            [tostring(RAKE)] = 5 },
        cpmDist = {
            [tostring(IV)] = { 0.5, 0.55, 0.6, 0.65, 0.7, 0.05, 20 },
            [tostring(TW)] = { 0.2, 0.2, 0.2, 0.2, 0.2, 0.0, 20 },
            [tostring(LEG)] = { 0.2, 0.3, 0.4, 0.5, 0.6, 0.1, 20 },
            [tostring(DC)] = { 0.1, 0.2, 0.3, 0.4, 0.5, 0.1, 20 },
            [tostring(RAKE)] = { 4, 4.5, 5, 5.5, 6, 0.5, 20 },
        } }
    local rHero, rMy, rOver = NS.HeroProfile, NS.MyProfile, NS.SpecKeyOverride
    NS.HeroProfile = function() return cprof, "Mage:Frost", { mode = "hero", name = "x", samples = 20 } end
    NS.MyProfile = function() return cprof, "Mage:Frost" end
    NS.SpecKeyOverride = "Mage:Frost"
    local saved = HindsightCharDB.lastPull
    HindsightCharDB.lastPull = { role = "DAMAGER", spec = "Frost", specKey = "Mage:Frost",
        counts = { [IV] = 3, [TW] = 1, [LEG] = 0, [DC] = 2, [RAKE] = 25 }, seq = { IV },
        events = 100, start = 0, stop = 300, duration = 300, identity = 2 }
    NS.InvalidateDiff("dec27b")
    local out = NS.RotationDiff() or {}
    local all = {}
    for _, r in ipairs(out.ratesAll or out.rates or {}) do all[r.id] = r end
    check("Time Warp: not compared, the raid decides", all[TW] and all[TW].kind == "situational"
        and all[TW].raidDecides == true, all[TW] and all[TW].kind)
    check("Leg Sweep: the same", all[LEG] and all[LEG].kind == "situational" and all[LEG].raidDecides == true,
        all[LEG] and all[LEG].kind)
    check("Demonic Circle: movement, the fight decides", all[DC] and all[DC].kind == "situational"
        and not all[DC].raidDecides, all[DC] and all[DC].kind)
    check("Rake: a cast rate as before (a damage over time spell, not a call)", all[RAKE]
        and all[RAKE].kind ~= "situational" and not all[RAKE].raidDecides, all[RAKE] and all[RAKE].kind)
    HindsightCharDB.lastPull = saved
    NS.HeroProfile, NS.MyProfile, NS.SpecKeyOverride = rHero, rMy, rOver
    NS.InvalidateDiff("dec27b")

    -- Deep dive's "Not compared, and why"
    demo("dps")
    HindsightCharDB.view = "deep"
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = P.deep(d)
        c.ratesAll = c.ratesAll or {}
        c.ratesAll[#c.ratesAll + 1] = { id = TW, name = "Time Warp", mine = 0.2, theirs = 0.2, p50 = 0.2, p10 = 0.2,
            p90 = 0.2, n = 20, band = "within", kind = "situational", raidDecides = true }
        c.ratesAll[#c.ratesAll + 1] = { id = SS, name = "Soulstone", mine = 0, theirs = 0.1, p50 = 0.1, p10 = 0.1,
            p90 = 0.1, n = 20, band = "within", kind = "situational", raidDecides = true }
        return c, w
    end
    if NS.T.SetFold then NS.T.SetFold("dd.exec.notcompared", true) end
    P.draw("EXECUTION")
    NS.RotationDiff = rd
    local tags, help = {}, {}
    for _, it in ipairs((UI.ddDrawn or {}).notCompared or {}) do tags[tostring(it.name)] = it.tag end
    for _, s in ipairs((UI.ddDrawn or {}).sections or {}) do
        for _, l in ipairs(s.help or {}) do help[#help + 1] = P.plain(l) end
    end
    local h = "\n" .. table.concat(help, "\n") .. "\n"
    check("Not compared: Time Warp, \"the raid decides\"", tags["Time Warp"] == "the raid decides", tags["Time Warp"])
    check("Not compared: Soulstone, \"the raid decides\"", tags["Soulstone"] == "the raid decides", tags["Soulstone"])
    check("its \"?\": the raid decides when they go out",
        h:find("\nTime Warp, Soulstone: the raid decides when these go out, so they are shown and not compared.\n",
            1, true) ~= nil, h)
    local sum = table.concat((UI.ddDrawn or {}).ncSummary or {}, ", ")
    check("the fold's summary counts them", sum:find("2 the raid decides", 1, true) ~= nil, sum)
    if NS.T.SetFold then NS.T.SetFold("dd.exec.notcompared", false) end
    demo("off")
end

-- ======================================================================
print("4. one button, one row, one count")
do
    local g = NS.GameLists
    check("releases: Alter Time's return, Unity Within, Frostwyrm's Fury's second id",
        NS.COOLDOWN_TIMING.releases[ATR] == AT and NS.COOLDOWN_TIMING.releases[UNITY] == CC
        and NS.COOLDOWN_TIMING.releases[FWF2] == FWF)
    check("Odyn's Fury's two other ids are logged with it (sameCast)", g.sameCast[ODYN2] == ODYN
        and g.sameCast[ODYN3] == ODYN)
    local ROWS = { { AT, 60, "def" }, { ATR, 60, "def" }, { FWF, 90, "burst" }, { FWF2, 90, "burst" },
        { ODYN, 45, "burst" }, { ODYN2, 45, "burst" }, { CC, 90, "heal" }, { UNITY, 90, "heal" } }
    local prof = { cdRows = ROWS, cdWindowsDiff = "mythic",
        cdWindows = { { AT, 10, 30 }, { ATR, 12, 40 }, { FWF, 50, 70 }, { FWF2, 52, 75 }, { ODYN2, 100, 120 } } }
    local p = pull({ casts = { { AT, 15 }, { ATR, 18 }, { FWF, 55 }, { FWF2, 58 }, { ODYN, 110 }, { ODYN2, 110.1 },
        { ODYN3, 110.2 }, { CC, 200 }, { UNITY, 201 } } })
    local ct = timing(p, prof)
    check("a release's own window isn't judged (Alter Time's, Frostwyrm's Fury's)", ct.ids[AT] and ct.ids[FWF]
        and not ct.ids[ATR] and not ct.ids[FWF2])
    check("nor Odyn's Fury's second id's (logged with its press)", not ct.ids[ODYN2])
    local nAT = 0
    for _, r in ipairs(ct.rows) do if r.id == AT or r.id == ATR then nAT = nAT + 1 end end
    check("  Alter Time: one verdict", nAT == 1, nAT)
    local by, tl = tlRows(p, prof)
    local ids = {}
    for _, r in ipairs(tl.rows) do ids[#ids + 1] = NAMES[r.id] or tostring(r.id) end
    check("timeline: Alter Time, Frostwyrm's Fury, Odyn's Fury, Celestial Conduit, one row each",
        table.concat(ids, ", ") == "Alter Time, Frostwyrm's Fury, Odyn's Fury, Celestial Conduit", table.concat(ids, ", "))
    check("  each counted once", by[AT].uses == 1 and by[FWF].uses == 1 and by[ODYN].uses == 1 and by[CC].uses == 1,
        by[AT].uses .. " " .. by[FWF].uses .. " " .. by[ODYN].uses .. " " .. by[CC].uses)
    local tids = NS.TimelineIds(p, prof)
    check("  the second ids leave the cast rates with their press", tids[ATR] and tids[FWF2] and tids[UNITY])
    local b, cb = card2(p, prof)
    local n = 0
    for _ in pairs(cb) do n = n + 1 end
    check("card 2: four rows, never a second Alter Time", n == 4 and cb[AT] and not cb[ATR] and not cb[FWF2], n)
end

-- ======================================================================
print("5. a potion is never a card 2 or timeline row")
do
    check("Potion of Recklessness is a potion (GameLists)", NS.GameLists.consumables[RECK] == "potion")
    local ROWS = { { IV, 120, "burst" }, { POT, 300, "burst" }, { RECK, 300, "burst" } }
    local prof = { cdRows = ROWS, cdWindowsDiff = "mythic", cdWindows = { { IV, 20, 40 }, { POT, 20, 40 },
        { RECK, 20, 40 } }, itemBurst = { { POT, IV, 5, "potion" } }, itemBurstDiff = "mythic" }
    local p = pull({ casts = { { IV, 25 }, { POT, 80 } } })
    local ct = timing(p, prof)
    check("no potion window is judged", ct.ids[IV] and not ct.ids[POT] and not ct.ids[RECK])
    local by = tlRows(p, prof)
    check("no potion timeline row", by[IV] and not by[POT] and not by[RECK])
    local b, cb = card2(p, prof)
    check("card 2: no potion row, no chip count", cb[IV] and not cb[POT] and not cb[RECK]
        and b.chip == "1 of 1 on time", b.chip)
    local r = NS.ItemBurst(p, prof, {})
    check("the burst fold still judges it: 55 s after Icy Veins", r and r[1] and r[1].item == POT
        and math.floor(r[1].apart + 0.5) == 55, r and r[1] and r[1].apart)
end

CS.GetSpellBaseCooldown, CS.GetSpellCharges = realBase, realCharges
NS.CanPress, NS.RefSpellKnown, NS.EquippedOnUseSpells = realCan, realKnown, realWorn
P.done("harness_dec27b")
