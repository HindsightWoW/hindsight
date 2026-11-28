-- harness_execlead.lua
--
-- 1.10.3 A2 AND A3 (ruling 2026-11-15, sections 1.3 to 1.5 and 2).
--
-- NS.ExecutionSummary() is the one source for Execution's group headers,
-- its lead card and the Overview's line. The lead is one sentence from a
-- closed set (E1 to E9), and a row may lead only when:
--   1  it is a `deviation` (outside the band, past the threshold, not
--      situational, fight-determined, variable or unmatched);
--   2  the comparison stands (same difficulty, 10 or more cast logs...);
--   3  the counted window is 180 s or more;
--   4  one cast would not change the answer.
-- Below rows come before above rows; ties break by the lower spell id.
-- In 1.10.2 none of this exists: there is no NS.ExecutionSummary.
-- The templates below are this test's own copy, not read from the addon.
-- Mutations that must fail: the one-cast test removed (case "4 casts");
-- above rows tried before below rows; the id tie-break removed; "8 in
-- 10" dropped from E1; E4 printed with a row outside; the difficulty
-- test removed; the 10-log floor removed.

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
local function name(id) return NS.SpellName and NS.SpellName(id) or ("Spell " .. id) end
local BASIS_PULL = "Counted over the whole pull, 5:00 \194\183 compared with 20 top players' cast logs on Mythic kills"
local function summary(counts, o)
    F.run(counts, o)
    if type(NS.ExecutionSummary) ~= "function" then return { lead = {} } end
    return NS.ExecutionSummary()
end
local function with(t) local c = F.inside(); for k, v in pairs(t) do c[k] = v end; return c end

print("A2: the function and its contract")
check("NS.ExecutionSummary exists", type(NS.ExecutionSummary) == "function")
local s = summary(F.inside())
check("state is 'compared' on a 5:00 kill", s.state == "compared", s.state)
check("window 300 s, counted over the pull", s.window == 300 and s.windowKind == "pull",
    tostring(s.window) .. "/" .. tostring(s.windowKind))
check("counts are numbers", type(s.below) == "number" and type(s.above) == "number" and type(s.inside) == "number")

print("E4: nothing outside")
check("no row below or above", s.below == 0 and s.above == 0, s.below .. "/" .. s.above)
check("E4, word for word", s.lead and s.lead.template == "E4" and s.lead.text ==
    "Nothing is outside top players' range on this pull. All 10 compared abilities are inside it.",
    s.lead and s.lead.text)
-- [A 1.10.4] 14.3: the cooldowns inside are Inside rows now (8 + 2 = 10)
check("its count is the Inside rows, the cooldowns inside among them (8 + 2; the interrupt is not compared)",
    s.inside == 10 and s.compared == 10, tostring(s.inside) .. "/" .. tostring(s.compared))
check("the basis line", s.lead and s.lead.basis == BASIS_PULL, s.lead and s.lead.basis)
check("no row is named", s.lead and s.lead.rowId == nil)

print("A3: the judge's case - band 0.59 to 0.70, 4 casts in a 300 s window")
s = summary(with({ [F.NARROW] = 4 }))
-- [A 1.10.3 fix2, D1] judge-plan section 13: a row is above only when it
-- is a whole cast past the band. One cast fewer is 0.6, inside, so 0.8
-- against 0.70 is now listed inside ("within one cast of it"), the lead
-- is E4, and the E5 wording moves to the cooldown case below (4 uses).
check("the row is inside: one cast fewer is 0.6, inside the band (D1)", s.above == 0 and s.below == 0,
    s.below .. "/" .. s.above)
check("it does not lead", s.lead and s.lead.template ~= "E1"
    and s.lead.rowId == nil, s.lead and s.lead.template)
check("so the lead is E4 (D1)", s.lead and s.lead.template == "E4", s.lead and s.lead.template)

print("condition 4 alone: far past the threshold, and one cast from the band")
do
    -- a 180 s window, everything else inside its range
    local c = { [F.FILL] = 30, [F.SHORT] = 13, [F.OVER] = 7, [F.NARROW] = 2, [F.TWIN_A] = 10, [F.TWIN_B] = 10,
                [F.CD] = 2, [F.KICK] = 2, [F.EDGE] = 3, [F.EDGE_LO] = 4, [F.CD2] = 2 }
    local function kindOf(id)
        for _, r in ipairs(NS.RotationDiff().ratesAll or {}) do if r.id == id then return r.kind .. "/" .. tostring(r.band) end end
    end
    local x = summary(c, { duration = 180 })
    check("3 casts in 3:00 against 0.6 to 0.7: a deviation above", kindOf(F.EDGE) == "deviation/above", kindOf(F.EDGE))
    -- [A 1.10.3 fix2, D1] 2 casts would be 0.67, inside: so it is listed
    -- inside (within one cast of the band), not above, and cannot lead
    check("it does not lead: 2 casts would be 0.67, inside, so it is listed inside (D1)",
        x.above == 0 and x.lead and x.lead.rowId == nil and x.lead.template == "E4", x.lead and x.lead.text)
    c[F.EDGE] = 4
    x = summary(c, { duration = 180 })
    check("4 casts: one fewer is still 1.0, above 0.7, so it leads", x.lead and x.lead.rowId == F.EDGE, x.lead and x.lead.text)
    c[F.EDGE] = 2; c[F.EDGE_LO] = 2
    x = summary(c, { duration = 180 })
    check("2 casts in 3:00 against 1.0 to 1.6: a deviation below", kindOf(F.EDGE_LO) == "deviation/below", kindOf(F.EDGE_LO))
    -- [A 1.10.3 fix2, D1] one more cast is 1.0, not under 1.0: listed inside
    check("it does not lead: one more cast is 1.0, not under 1.0, so it is listed inside (D1)",
        x.below == 0 and x.lead and x.lead.rowId == nil, x.lead and x.lead.text)
    c[F.EDGE_LO] = 1
    x = summary(c, { duration = 180 })
    check("1 cast: one more is 0.67, still under 1.0, so it leads", x.lead and x.lead.rowId == F.EDGE_LO, x.lead and x.lead.text)
    -- a cooldown over 20:00: 4.0 to 14.0 uses; 3 uses is a whole use below
    local d = {}
    for k, v in pairs(F.inside()) do d[k] = v * 4 end
    d[F.CD2] = 3
    x = summary(d, { duration = 1200 })
    check("a cooldown at 3 uses against 4.0 to 14.0: a deviation below", kindOf(F.CD2) == "deviation/below", kindOf(F.CD2))
    check("it does not lead: one more use is 4, not under 4.0", x.below == 1 and x.lead and x.lead.rowId == nil,
        x.lead and x.lead.text)
    d[F.CD2] = 2
    x = summary(d, { duration = 1200 })
    check("2 uses: it leads (E3)", x.lead and x.lead.rowId == F.CD2 and x.lead.template == "E3", x.lead and x.lead.text)
end

print("A3: ten clear casts short")
s = summary(with({ [F.SHORT] = 10 }))
check("one row below", s.below == 1 and s.above == 0, s.below .. "/" .. s.above)
-- [A 1.10.4] 14.6: per-minute figures are always two decimals ("2.00")
check("E1 naming it, word for word", s.lead and s.lead.template == "E1" and s.lead.text ==
    name(F.SHORT) .. ": you cast it 2.00 times a minute. 8 in 10 top players cast it 4.00 to 5.00 times.",
    s.lead and s.lead.text)
check("rowId is its spell id", s.lead and s.lead.rowId == F.SHORT, s.lead and s.lead.rowId)
check("the basis line rides with it", s.lead and s.lead.basis == BASIS_PULL, s.lead and s.lead.basis)

print("E2: an ability not cast at all")
s = summary(with({ [F.SHORT] = 0 }))
check("E2, word for word", s.lead and s.lead.template == "E2" and s.lead.text ==
    name(F.SHORT) .. ": you didn't cast it. 8 in 10 top players cast it 4.00 to 5.00 times a minute.",
    s.lead and s.lead.text)

print("E3: a cooldown a whole use outside")
do
    local c = {}
    for k, v in pairs(F.inside()) do c[k] = v * 2 end
    c[F.CD] = 0
    s = summary(c, { duration = 600 })
    check("the cooldown is counted below (0 uses against 5.0 to 7.0)", s.below == 1, s.below)
    check("E3, word for word", s.lead and s.lead.template == "E3" and s.lead.text ==
        name(F.CD) .. ": you didn't use it in the 10:00 counted. Over that long, 8 in 10 top players use it"
        .. " 5.0 to 7.0 times.", s.lead and s.lead.text)
    c[F.CD] = 1
    s = summary(c, { duration = 600 })
    check("1 use in 10:00 against 5.0 to 7.0: 'once'", s.lead and s.lead.template == "E3" and s.lead.text ==
        name(F.CD) .. ": you used it once in the 10:00 counted. Over that long, 8 in 10 top players use it"
        .. " 5.0 to 7.0 times.", s.lead and s.lead.text)
    c[F.CD] = 4
    s = summary(c, { duration = 600 })
    -- the whole-use rule draws it below (4 <= 5.0 - 1); one more use is 5,
    -- not under 5.0, so condition 4 keeps it off the lead (ruling 1.4)
    check("4 uses against 5.0 to 7.0: drawn below, and it does not lead (one use from the range)",
        s.below == 1 and s.lead and s.lead.template == "E5" and s.lead.rowId == nil, s.lead and s.lead.template)
    -- [R1 1.10.3, ruling 12.2(a)] E5 no longer gives a reason: "each is within
    -- one cast of the range" was false on a difficulty mismatch and on rows
    -- outside the band that the threshold does not call a deviation.
    -- [A 1.10.3 fix2, D1] moved here from the 0.59-to-0.70 case, which is
    -- now inside; same template, same words, this pull's counts.
    check("E5, word for word, with the header counts", s.lead and s.lead.template == "E5" and s.lead.text ==
        "1 below top players' range, 0 above. I'm not singling one out on this pull.", s.lead and s.lead.text)
    check("E5 claims no reason", s.lead and s.lead.text and not s.lead.text:find("within one cast", 1, true),
        s.lead and s.lead.text)
    check("never E4 beside a row outside", s.lead and s.lead.template ~= "E4")
end
s = summary(with({ [F.CD] = 7 }))
check("7 uses against 2.5 to 3.5: above, 'you used it 7 times'", s.above == 1 and s.lead
    and s.lead.text:find(": you used it 7 times in the 5:00 counted.", 1, true) ~= nil, s.lead and s.lead.text)

print("order: below before above")
s = summary(with({ [F.SHORT] = 10, [F.OVER] = 30 }))
check("one below, one above", s.below == 1 and s.above == 1, s.below .. "/" .. s.above)
check("the above row has the higher rate (drawn first by rate), the below row still leads",
    s.lead and s.lead.rowId == F.SHORT, s.lead and s.lead.rowId)
s = summary(with({ [F.OVER] = 30 }))
check("an above row leads when no below row may", s.lead and s.lead.template == "E1"
    and s.lead.rowId == F.OVER, s.lead and s.lead.rowId)

print("ties: the lower spell id")
for i = 1, 3 do
    s = summary(with({ [F.TWIN_A] = 5, [F.TWIN_B] = 5 }))
    check("equal rows, run " .. i .. ": the lower id leads", s.lead and s.lead.rowId == math.min(F.TWIN_A, F.TWIN_B),
        s.lead and s.lead.rowId)
end
-- the findings list too (rot.rates, which NS.ReviewFindings and SPELL MIX
-- read): equal rows in id order, so two runs agree under Lua 5.4 (L13)
do
    local rot = F.run(with({ [F.TWIN_A] = 5, [F.TWIN_B] = 5 }))
    local ia, ib
    for i, r in ipairs(rot and rot.rates or {}) do
        if r.id == F.TWIN_A then ia = i elseif r.id == F.TWIN_B then ib = i end
    end
    check("equal rows in rot.rates: the lower id first", ia and ib and ia < ib, tostring(ia) .. "/" .. tostring(ib))
end
-- the abilities left out as not pressed are returned by id, so the tab can
-- name them (L6; a count alone left Twin Flame named nowhere)
do
    local realP = NS.Pressable
    local cpm = { ["1265991"] = 45, ["555"] = 30, ["355913"] = 10 }
    M.set("IsPlayerSpell", function(id) return id ~= 1265991 and id ~= 555 end)
    M.set("IsSpellKnown", function(id) return id ~= 1265991 and id ~= 555 end)
    M.set("IsSpellKnownOrOverridesKnown", function(id) return id ~= 1265991 and id ~= 555 end)
    local _, dropped, _, _, _, _, _, ids = NS.ReferenceCasts({ cpm = cpm }, { [355913] = 50 }, 5)
    M.set("IsPlayerSpell", function() return true end)
    M.set("IsSpellKnown", function() return true end)
    M.set("IsSpellKnownOrOverridesKnown", function() return true end)
    check("not-pressed abilities come back by id, in order", dropped == 2 and type(ids) == "table"
        and ids[1] == 555 and ids[2] == 1265991, tostring(dropped) .. " / " .. tostring(ids and table.concat(ids, ",")))
    local rot = F.run(F.inside())
    check("and RotationDiff carries them (refDroppedIds)", rot and type(rot.refDroppedIds) == "table",
        rot and tostring(rot.refDroppedIds))
end
-- [A 1.10.4] 14.16(b): ONE ID, ONE PLACE. On c3c3707b4d9a Twin Flame
-- (1265991) is dropped by ReferenceCasts (faster than a player presses,
-- not pressable) AND claimed by the new castLinks as triggered, so it was
-- placed `notDecisions+excluded` (accounting_ref "1 in two"). The claim is
-- the one place: removed from `excluded`, `droppedIds` and the count.
-- Mutation that must fail: remove the `excluded` line.
do
    local TF = 1265991
    local p = F.prof(20)
    p.cpm[tostring(TF)] = 45
    p.castLinks = { triggered = { TF } }
    local was = F.p
    F.p = p
    M.set("IsPlayerSpell", function(id) return id ~= TF end)
    M.set("IsSpellKnown", function(id) return id ~= TF end)
    M.set("IsSpellKnownOrOverridesKnown", function(id) return id ~= TF end)
    local counts = F.inside(); counts[TF] = 30
    local rot = F.run(counts)
    M.set("IsPlayerSpell", function() return true end)
    M.set("IsSpellKnown", function() return true end)
    M.set("IsSpellKnownOrOverridesKnown", function() return true end)
    F.p = was
    rot = rot or {}
    local inND, inDropped = false, false
    for _, e in ipairs(rot.notDecisions or {}) do if e.id == TF then inND = true end end
    for _, id in ipairs(rot.refDroppedIds or {}) do if id == TF then inDropped = true end end
    check("14.16b: Twin Flame is claimed as triggered (notDecisions)", inND)
    check("14.16b: and not also excluded", not (rot.excluded or {})[TF])
    check("14.16b: nor in refDroppedIds", not inDropped)
    check("14.16b: and the dropped count is lowered", (rot.refDropped or 0) == 0, rot.refDropped)
    F.run(F.inside())
end
-- [A 1.10.4] 14.16(d): TIES BREAK BY ID, NOT BY TABLE ORDER. Under Lua 5.4
-- "What you cast after what" differed between runs ("after Battle Stance
-- Revenge" in one run and not the next): the outer walk was `pairs`, an
-- equal share kept whichever came first, and the sorts had no tie-break.
-- Here `pairs` is made to walk forwards and then backwards; the result
-- must not change. Mutation that must fail: remove the bID tie-break.
do
    local realPairs = pairs
    local function orderedPairs(rev)
        return function(t)
            local ks = {}
            for k in realPairs(t) do ks[#ks + 1] = k end
            table.sort(ks, function(a, b)
                local x, y = tostring(a), tostring(b)
                if rev then return x > y end
                return x < y
            end)
            local i = 0
            return function()
                repeat
                    i = i + 1
                    local k = ks[i]
                    if k == nil then return nil end
                    local v = t[k]
                    if v ~= nil then return k, v end
                until false
            end, t, nil
        end
    end
    local p = F.prof(20)
    p.trans = {
        [tostring(F.FILL)] = { [tostring(F.SHORT)] = 40, [tostring(F.OVER)] = 40 },
        [tostring(F.TWIN_A)] = { [tostring(F.FILL)] = 40 },
    }
    p.cpm["9001"], p.cpm["9002"] = 1.0, 1.0
    p.cpm["9101"], p.cpm["9102"] = 2.0, 2.0
    p.castLinks = { triggered = { 9102, 9101 } }
    local was = F.p
    F.p = p
    M.set("IsPlayerSpell", function(id) return id ~= 9001 and id ~= 9002 end)
    M.set("IsSpellKnown", function(id) return id ~= 9001 and id ~= 9002 end)
    M.set("IsSpellKnownOrOverridesKnown", function(id) return id ~= 9001 and id ~= 9002 end)
    local function shape(rev)
        _G.pairs = orderedPairs(rev)
        local ok, rot = pcall(F.run, F.inside(), { pull = { trans = {
            [F.FILL] = { [F.FILL] = 10 }, [F.TWIN_A] = { [F.TWIN_A] = 5 } } } })
        _G.pairs = realPairs
        rot = ok and rot or {}
        local t = {}
        for _, f in ipairs(rot.follows or {}) do t[#t + 1] = tostring(f.aID) .. ">" .. tostring(f.bID) end
        local nd = {}
        for _, e in ipairs(rot.notDecisions or {}) do nd[#nd + 1] = tostring(e.id) end
        local ft = {}
        for _, e in ipairs(rot.otherTree or {}) do ft[#ft + 1] = tostring(e.id) end
        return table.concat(t, ","), table.concat(nd, ","), table.concat(ft, ","), ok and "" or tostring(rot)
    end
    local f1, n1, o1, e1 = shape(false)
    local f2, n2, o2, e2 = shape(true)
    M.set("IsPlayerSpell", function() return true end)
    M.set("IsSpellKnown", function() return true end)
    M.set("IsSpellKnownOrOverridesKnown", function() return true end)
    F.p = was
    check("14.16d: the diff runs under both walks", e1 == "" and e2 == "", e1 .. e2)
    check("14.16d: an equal share keeps the lower b id, and equal gaps sort by aID then bID",
        f1 == F.FILL .. ">" .. F.SHORT .. "," .. F.TWIN_A .. ">" .. F.FILL, f1)
    check("14.16d: 'What you cast after what' is the same whichever way pairs walks", f1 == f2, f1 .. " | " .. f2)
    check("14.16d: notDecisions with equal rates sort by id, either walk", n1 == "9101,9102" and n1 == n2, n1 .. " | " .. n2)
    check("14.16d: otherTree with equal rates sort by id, either walk", o1:find("9001,9002", 1, true) ~= nil and o1 == o2,
        o1 .. " | " .. o2)
    F.run(F.inside())
end
-- [A 1.10.4] 14.15 (12.2b carried): E3 WITH 0 USES BESIDE A SAME-NAMED ROW.
-- "You didn't use it" beside a row of the same name that holds the uses
-- may be false (one button, two ids). One rule for "you didn't": the e2Twin
-- test covers a per-use row at 0 uses too. Mutation that must fail: drop
-- the per-use branch.
do
    local function rot(rows)
        return { castSamples = 20, window = 300, windowKind = "pull", kind = "boss",
                 difficultyID = 16, refDifficultyID = 16, refDifficulty = "Mythic", ratesAll = rows, rates = {} }
    end
    local zero = { id = 370537, name = "Stasis", mine = 0, theirs = 0.7, p10 = 0.6, p90 = 0.8, n = 20,
                   perFight = true, mineUses = 0, theirUses = 3.5, loUses = 3, hiUses = 4, band = "below",
                   kind = "deviation", zUses = -5 }
    local twin = { id = 370564, name = "Stasis", mine = 0.7, theirs = 0.7, p10 = 0.6, p90 = 0.8, n = 20,
                   perFight = true, mineUses = 3, theirUses = 3.5, loUses = 3, hiUses = 4, band = "within",
                   kind = "typical" }
    local s1 = NS.ExecutionSummaryOf(rot({ zero, twin }))
    check("14.15: a 0-use row beside a same-named row does not lead", s1.lead and s1.lead.rowId ~= 370537
        and s1.lead.template == "E5", s1.lead and (tostring(s1.lead.template) .. " " .. tostring(s1.lead.rowId)))
    local alone = {}
    for k, v in pairs(zero) do alone[k] = v end
    local s2 = NS.ExecutionSummaryOf(rot({ alone }))
    check("14.15: alone, the same row leads with E3", s2.lead and s2.lead.template == "E3" and s2.lead.rowId == 370537,
        s2.lead and tostring(s2.lead.template))
end
-- [A 1.10.4] 14.1 row 3 before row 4: KIND DECIDES FIRST, RANGE OR NOT.
-- r.kind was set only inside the branch with a cpmDist distribution, so a
-- contextual id with none (Disintegrate on Preservation; Shield of the
-- Righteous on A-...-p01-65-1) fell to "No range". A contextual or
-- situational row is under "Depends on the fight" whether or not it has a
-- range. Mutation that must fail: set the kind only when a distribution
-- exists again.
do
    local DIS, SIT = 356995, 351338     -- a contextual id and a situational one, neither with a distribution
    local p = F.prof(20)
    p.cpm[tostring(DIS)] = 2.0
    p.cpm[tostring(SIT)] = 0.8
    NS.Reference = NS.Reference or {}
    local realCtx = NS.Reference.__contextual
    NS.Reference.__contextual = { ["Evoker:Preservation"] = { [tostring(DIS)] = true } }
    local was = F.p
    F.p = p
    local counts = F.inside(); counts[DIS] = 6; counts[SIT] = 2
    local rot = F.run(counts) or {}
    F.p = was
    NS.Reference.__contextual = realCtx
    local rd, rs
    for _, r in ipairs(rot.ratesAll or {}) do
        if r.id == DIS then rd = r elseif r.id == SIT then rs = r end
    end
    check("14.1 row 3: the contextual row without a distribution is drawn (fixture sanity)", rd ~= nil and rd.p10 == nil)
    check("14.1 row 3: it is kind contextual", rd and rd.kind == "contextual", rd and tostring(rd.kind))
    check("14.1 row 3: and grouped under fight, not No range",
        rd and NS.ExecutionGroupOf(rd, true, rot.window) == "fight", rd and NS.ExecutionGroupOf(rd, true, rot.window))
    check("14.1 row 3: a situational row without a distribution is under fight too",
        rs and rs.kind == "situational" and NS.ExecutionGroupOf(rs, true, rot.window) == "fight",
        rs and (tostring(rs.kind) .. "/" .. NS.ExecutionGroupOf(rs, true, rot.window)))
    F.run(F.inside())
end
-- the CASTING card's sums run in a fixed key order (NS.KeysInOrder): under
-- Lua 5.4 `pairs` order changes run to run, and "reference 182.7" read
-- "182.8" on the next run (tools seat, FOR-A-AND-B-lua54-ties.md)
do
    local ks = NS.KeysInOrder and NS.KeysInOrder({ [30] = 1, [2] = 1, x = 1, ["5"] = 1, [1256581] = 1 }) or {}
    local t = {}
    for i, k in ipairs(ks) do t[i] = tostring(k) end
    check("keys in a fixed order: numbers by value, then text", table.concat(t, ",") == "2,5,30,1256581,x",
        table.concat(t, ","))
end

print("what may not lead")
s = summary(with({ [F.KICK] = 0 }))
check("an interrupt (situational) is not counted below and does not lead", s.below == 0 and s.lead
    and s.lead.template == "E4", s.lead and s.lead.template)
s = summary(with({ [F.SHORT] = 10 }), { pull = { difficultyID = 15 } })
check("a Heroic pull against Mythic logs: rows keep their group", s.state == "compared" and s.below == 1, s.below)
-- [R1 1.10.3, ruling 12.2(a)] a difficulty mismatch has its own "I don't
-- know" form (E10); a pull whose difficulty wasn't saved has E11.
check("and no row leads (condition 2): E10, word for word", s.lead and s.lead.rowId == nil
    and s.lead.template == "E10" and s.lead.text == "I don't know which of these to single out: this pull"
    .. " was Heroic, and top players' figures come from Mythic kills. 1 below their range, 0 above.",
    s.lead and s.lead.text)
s = summary(with({ [F.SHORT] = 10 }), { pull = { difficultyID = false } })
check("a pull whose difficulty wasn't saved: E11, word for word", s.lead and s.lead.rowId == nil
    and s.lead.template == "E11" and s.lead.text == "I don't know which of these to single out: this pull's"
    .. " difficulty wasn't saved, and top players' figures come from Mythic kills. 1 below their range, 0 above.",
    s.lead and s.lead.text)
s = summary(with({ [F.KICK] = 0 }), { pull = { difficultyID = 15 } })
check("nothing outside on a mismatch: E4 stands (it claims no row)", s.lead and s.lead.template == "E4",
    s.lead and s.lead.template)
check("the basis line names the reference's difficulty", s.lead and s.lead.basis
    and s.lead.basis:find("on Mythic kills", 1, true) ~= nil, s.lead and s.lead.basis)

print("two rows under one name (one button under two ids is a data question)")
do
    local realCS = C_Spell
    M.set("C_Spell", { GetSpellName = function(id)
        if id == F.TWIN_A or id == F.TWIN_B then return "Stasis" end
        return "Spell " .. tostring(id) end })
    local x = summary(with({ [F.TWIN_A] = 0 }))
    check("the row is below", x.below == 1, x.below)
    check("'Stasis: you didn't cast it' is not said while another Stasis row holds casts",
        x.lead and x.lead.rowId == nil and x.lead.template == "E5", x.lead and x.lead.text)
    -- ruling 1.4 has no same-name condition: a row WITH casts that passes
    -- 1.4 leads under its name (E1); only "you didn't cast it" (E2) beside
    -- a same-named row that holds casts is withheld, since it would be
    -- false (simulation L4/L5, C10-C-257)
    x = summary(with({ [F.TWIN_A] = 2 }))
    check("a same-named row with casts, past 1.4: it leads (E1)",
        x.lead and x.lead.rowId == F.TWIN_A and x.lead.template == "E1", x.lead and x.lead.text)
    -- ruling 1.3: {X} is the ability "as the row names it"; two rows that
    -- share a name are drawn "Stasis · id N", so the lead says that too
    -- (simulation L3: "no drawn row for Divine Hymn")
    check("and names it as its row does: 'Stasis \194\183 id N'",
        x.lead and x.lead.text:sub(1, #("Stasis \194\183 id " .. F.TWIN_A .. ": ")) == "Stasis \194\183 id " .. F.TWIN_A .. ": ",
        x.lead and x.lead.text)
    M.set("C_Spell", realCS)
end

print("E9: fewer than 10 cast logs")
F.p = F.prof(9)
s = summary(with({ [F.SHORT] = 10 }))
check("not compared", s.state == "notCompared", s.state)
check("E9, word for word", s.lead and s.lead.template == "E9" and s.lead.text == "Too few logs to say (9).",
    s.lead and s.lead.text)
check("no counts", s.below == 0 and s.above == 0 and s.inside == 0)
F.p = F.prof(10)
s = summary(with({ [F.SHORT] = 10 }))
check("10 logs: compared, and the row leads", s.state == "compared" and s.lead and s.lead.rowId == F.SHORT, s.state)
F.p = F.prof(20)

print("a death: the basis line says where the count stops")
s = summary(with({ [F.SHORT] = 10 }), { duration = 521, diedAt = 300 })
check("windowKind is 'death'", s.windowKind == "death" and s.window == 300, tostring(s.windowKind))
check("basis: counted until you died at 5:00", s.lead and s.lead.basis ==
    "Counted until you died at 5:00 \194\183 compared with 20 top players' cast logs on Mythic kills",
    s.lead and s.lead.basis)

print("no lead carries advice, a cause, a verdict or a frequency word (ruling 1.3)")
do
    local BANNED = { "try", "use it more", "consider", "should", "worth", "because", "so you", " too ", " low", "high",
        "enough", "wasted", "missed", "better", "worse", "good", "poor", "usually", "often", "always", "keeps",
        "percentile", "may help", "room for" }
    local texts = {}
    for _, c in ipairs({ F.inside(), with({ [F.NARROW] = 4 }), with({ [F.SHORT] = 10 }), with({ [F.SHORT] = 0 }),
                         with({ [F.CD] = 7 }), with({ [F.OVER] = 30 }) }) do
        local x = summary(c); texts[#texts + 1] = (x.lead and x.lead.text or "") .. " " .. (x.lead and x.lead.basis or "")
    end
    local bad
    for _, t in ipairs(texts) do
        for _, w in ipairs(BANNED) do if t:lower():find(w, 1, true) then bad = w .. " in: " .. t end end
    end
    check("six leads, none with a banned word", bad == nil, bad)
end

print("no pull")
do
    NS.SelectedPull = function() return nil end
    HindsightCharDB.lastPull = nil
    NS.InvalidateDiff("test")
    local x = type(NS.ExecutionSummary) == "function" and NS.ExecutionSummary() or {}
    check("state is 'noPull' and there is no lead", x.state == "noPull" and x.lead == nil, x.state)
end

print(fails == 0 and "\nexecution lead: all good" or ("\nexecution lead: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
