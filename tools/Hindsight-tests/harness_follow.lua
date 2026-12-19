-- harness_follow.lua
--
-- Follow-up on deaths (release 1, task 5), and the Ula'tek history read
-- the way the game reads it.
--
-- After each pull, NS.CoachAfterPull moves the boss's follow-up on: the
-- current fix, when it was first shown, the pulls since. A death fix is
-- done after 3 pulls in a row past the usual moment without a counted
-- death to it; a shorter pull counts neither way; after 5 pulls not done
-- the next fix gets a turn; "fixed" is said once, and only for a fix
-- that reached rung 1 or 2. Replaying the Ula'tek
-- fixture pull by pull gives the same sequence twice.

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local MM = NS.MM
NS.Priorities = function() return {} end
NS.BuildDiff = function() return nil end

-- a pull: deaths as { t, cause }; kills, so every death counts (no group data)
local function pull(dur, deaths, kill)
    local ds = {}
    for _, d in ipairs(deaths or {}) do ds[#ds + 1] = { t = d[1], cause = d[2], spellName = d[2] } end
    return { duration = dur, success = kill ~= false, deaths = ds, groupDeaths = {} }
end
local function fresh(key)
    HindsightCharDB.coachFollow = {}
    return { key = key, name = "Boss", pulls = {} }
end
local function add(enc, key, p)
    p.date = string.format("2026-12-01 20:%02d", #enc.pulls % 60)
    enc.pulls[#enc.pulls + 1] = p
    return NS.CoachAfterPull(key, enc)
end
local function headOf(st, enc)
    local s = MM.BuildEncounterSummary(enc)
    local last = MM.PullDeathsThatMattered(enc.pulls[#enc.pulls], enc.key)
    return NS.Coach({ deaths = { summary = s, lastCounted = last }, below = {}, follow = st })[1] or {}
end

local K = "9001-16"

print("1. a fix is adopted, and done after 3 pulls past the moment")
do
    local enc = fresh(K)
    local st
    for i = 1, 3 do st = add(enc, K, pull(120, { { 70 + i, "Slam" } })) end
    check("the fix is Slam", st.cur and st.cur.cause == "Slam", st.cur and st.cur.cause)
    check("three deaths to it: it reached rung 2", st.cur and st.cur.rung == 2, st.cur and st.cur.rung)
    -- one counted death on the last pull is already a fix (rung 5)
    check("first shown on the first pull, with the time", st.cur and st.cur.shownPull == 1 and st.cur.shownAt ~= nil,
        st.cur and st.cur.shownPull)
    check("the usual moment is the median of those deaths", st.cur and st.cur.moment == 72, st.cur and st.cur.moment)
    check("the headline follows it", headOf(st, enc).cause == "Slam")
    st = add(enc, K, pull(120, {}))
    st = add(enc, K, pull(120, {}))
    check("two clean pulls: not done yet", st.cur and st.cur.streak == 2 and st.fixed == nil)
    local h = headOf(st, enc)
    check("the item carries the follow-up", h.follow and h.follow.streak == 2 and h.follow.of == 3 and h.follow.since == 4,
        h.follow and h.follow.since)
    st = add(enc, K, pull(120, {}))
    check("three in a row: fixed", st.fixed and st.fixed.cause == "Slam" and st.cur == nil)
    h = headOf(st, enc)
    check("'fixed' leads, once", h.fixed == true and h.title == "Keep it up: Slam is fixed", h.title)
    check("its proof", h.proof == "3 pulls in a row past 1:12 without it", h.proof)
    st = add(enc, K, pull(120, {}))
    h = headOf(st, enc)
    check("the next pull: 'fixed' is not said again", not h.fixed, h.title)
    check("and Slam is not picked again from its old deaths", h.cause ~= "Slam", h.title)
    st = add(enc, K, pull(120, { { 71, "Slam" } }))
    check("it killed you again: it can be the fix again", st.done.Slam == nil)
end

print("2. not done: a death to it resets the run")
do
    local enc = fresh(K)
    local st = add(enc, K, pull(120, { { 71, "Slam" } }))
    st = add(enc, K, pull(120, {}))
    check("one clean pull: 1", st.cur.streak == 1, st.cur.streak)
    st = add(enc, K, pull(120, { { 75, "Slam" } }))
    check("a death to it: back to 0", st.cur and st.cur.cause == "Slam" and st.cur.streak == 0, st.cur and st.cur.streak)
    st = add(enc, K, pull(120, { { 40, "Cleave" } }))
    check("dying to something else before the moment counts neither way", st.cur.streak == 0, st.cur.streak)
    st = add(enc, K, pull(120, { { 100, "Cleave" } }))
    check("dying to something else after the moment counts", st.cur.streak == 1, st.cur.streak)
end

print("3. too short: a pull that ends before the moment counts neither way")
do
    local enc = fresh(K)
    local st = add(enc, K, pull(120, { { 71, "Slam" } }))
    st = add(enc, K, pull(120, {}))
    st = add(enc, K, pull(50, {}, false))
    check("a 50 s pull, moment 1:11: still 1", st.cur.streak == 1, st.cur.streak)
    st = add(enc, K, pull(71, {}, false))
    check("ending at the moment is not past it", st.cur.streak == 1, st.cur.streak)
    st = add(enc, K, pull(120, {}))
    st = add(enc, K, pull(120, {}))
    check("then two that get past it: done", st.done.Slam ~= nil and st.cur == nil)
end

print("3b. a rung 5 fix that is done goes away without a message")
do
    local enc = fresh(K)
    local st = add(enc, K, pull(120, { { 71, "Slam" } }))
    check("one early death: a rung 5 fix", st.cur and st.cur.cause == "Slam" and st.cur.rung == 5,
        st.cur and st.cur.rung)
    for _ = 1, 3 do st = add(enc, K, pull(120, {})) end
    check("done", st.done.Slam ~= nil and st.cur == nil)
    check("no 'fixed' message", st.fixed == nil)
    local h = headOf(st, enc)
    check("the headline doesn't say it", not h.fixed and not tostring(h.title):find("fixed", 1, true), h.title)
end

print("3c. a carried-over rung 5 proof says how many pulls ago (owner, after task 7)")
do
    local enc = fresh(K)
    local st = add(enc, K, pull(120, { { 71, "Slam" } }))
    local h = headOf(st, enc)
    check("the pull it killed you: on the last pull, with the time", h.proof == "It killed you at 1:11 on the last pull",
        h.proof)
    st = add(enc, K, pull(120, {}))
    h = headOf(st, enc)
    check("a pull later: 2 pulls ago, no time", h.cause == "Slam" and h.proof == "It killed you 2 pulls ago", h.proof)
    check("the saved item is not rewritten", st.cur.item.proof == "It killed you at 1:11 on the last pull")
    st = add(enc, K, pull(50, {}, false))
    h = headOf(st, enc)
    check("counted from the last pull it killed you on", h.proof == "It killed you 3 pulls ago", h.proof)
    -- it killed you again, after something else killed you first: the
    -- follow line says so, so the proof is left out
    st = add(enc, K, pull(120, { { 40, "Cleave" }, { 75, "Slam" } }))
    h = headOf(st, enc)
    check("killed you again (carried): the line says it, no proof", h.cause == "Slam" and h.follow
        and h.follow.last == "hit" and h.proof == nil, tostring(h.proof))
    -- the first death to kill you on this pull, so rung 5 gives the item
    -- afresh (two deaths to it: not yet rung 2)
    enc = fresh(K)
    st = add(enc, K, pull(120, { { 71, "Slam" } }))
    st = add(enc, K, pull(120, {}))
    st = add(enc, K, pull(120, { { 72, "Slam" } }))
    h = headOf(st, enc)
    check("killed you again (this pull's rung 5): no proof either", h.cause == "Slam" and h.rung == 5
        and h.follow.last == "hit" and h.proof == nil, tostring(h.proof))
end

print("3d. a follow-up saved on plain Melee is dropped")
do
    local LABEL = MM.MELEE_LABEL
    HindsightCharDB.coachFollow = { [K] = { n = 4, cur = { cause = LABEL, rung = 2, since = 2, streak = 1 },
        done = { [LABEL] = 2, Slam = 1 }, rested = { [LABEL] = 3 }, fixed = { cause = LABEL, rung = 2 } } }
    local st = NS.CoachFollowState(K)
    check("the fix on plain Melee is gone", st.cur == nil)
    check("and its done, rested and fixed marks", st.done[LABEL] == nil and st.rested[LABEL] == nil and st.fixed == nil)
    check("other causes are kept", st.done.Slam == 1)
    HindsightCharDB.coachFollow = { [K] = { n = 1, cur = { cause = "Blightscale Viper", rung = 5 }, done = {}, rested = {} } }
    check("a fix on a named attacker is kept", NS.CoachFollowState(K).cur ~= nil)
end

print("4. rotated out: after 5 pulls not done, the next fix gets a turn")
do
    local enc = fresh(K)
    local st
    -- Slam is the fix from pull 1; then three deaths to Cleave, each
    -- before Slam's moment, so Slam is neither done nor reset
    for i = 1, 3 do st = add(enc, K, pull(120, { { 70 + i, "Slam" } })) end
    local first, other = "Slam", "Cleave"
    check("Slam is the fix (fixture sanity)", st.cur and st.cur.cause == first)
    st = add(enc, K, pull(120, { { 40, "Cleave" } }))
    st = add(enc, K, pull(120, { { 41, "Cleave" } }))
    check("4 pulls: still Slam", st.cur and st.cur.cause == first and st.cur.since == 4, st.cur and st.cur.since)
    st = add(enc, K, pull(120, { { 42, "Cleave" } }))
    check("5 pulls not done: " .. other .. " gets a turn", st.cur and st.cur.cause == other, st.cur and st.cur.cause)
    check(first .. " rests", st.rested[first] ~= nil)
    check("the headline moved", headOf(st, enc).cause == other)
    for _ = 1, 5 do st = add(enc, K, pull(30, {}, false)) end
    check("after resting 5 pulls it can come back", st.rested[first] == nil)

    -- with no other fix to give a turn to, the fix stays
    enc = fresh(K)
    for i = 1, 3 do st = add(enc, K, pull(120, { { 70 + i, "Slam" } })) end
    for _ = 1, 6 do st = add(enc, K, pull(30, {}, false)) end
    check("nothing else to work on: it stays", st.cur and st.cur.cause == "Slam" and next(st.rested) == nil)
end

print("5. replaying Ula'tek pull by pull gives the same sequence twice")
local F = dofile("fixture_counted_deaths.lua")
local B = F["3492-16"]
local function ulatekPulls() return dofile("fixture_pulls.lua")(B, MM) end
local function replay()
    HindsightCharDB.coachFollow = {}
    local enc = { key = "3492-16", name = B.name, pulls = {} }
    local seq, fixedN, rotations, last = {}, 0, 0, nil
    for _, p in ipairs(ulatekPulls()) do
        enc.pulls[#enc.pulls + 1] = p
        local st = NS.CoachAfterPull("3492-16", enc)
        local cur = st.cur and st.cur.cause or "-"
        if st.fixed then fixedN = fixedN + 1 end
        if last and last ~= "-" and cur ~= last and not st.fixed then rotations = rotations + 1 end
        seq[#seq + 1] = cur .. (st.fixed and ("|fixed:" .. st.fixed.cause) or "") .. "|" .. tostring(st.cur and st.cur.streak)
        last = cur
    end
    return table.concat(seq, ";"), fixedN, rotations, enc
end
local a, fa, ra = replay()
local b, fb, rb = replay()
check("the same sequence twice", a == b)
check("the same fixed and rotation counts", fa == fb and ra == rb)
P.realPrint(("  info  Ula'tek, %d pulls: %d fixed, %d rotations"):format(#B.pulls, fa, ra))

print("6. Ula'tek from saved history, through the boss picker")
do
    HindsightCharDB.coachFollow = {}
    local pulls = ulatekPulls()
    MythicMirrorCharDB.encounters["3492-16"] = { name = B.name, pulls = pulls }
    local ula
    for _, e in ipairs(NS.Encounters()) do
        if tostring(e.id) == "3492" then ula = e end
    end
    check("Ula'tek is in the picker", ula ~= nil)
    if ula then
        print = function() end
        NS.SetEncounter(ula.id)
        print = P.realPrint
        check("it is the selected boss", tostring(NS.SelectedEncounter().id) == "3492")
        local key, rec = NS.SelectedDeathKey()
        check("its saved history is found", key ~= nil and rec and #rec.pulls == #pulls, rec and #rec.pulls)
        check("on Mythic", rec and rec.difficultyID == 16, rec and rec.difficultyID)
        local list = NS.Coach()
        local h = list[1] or {}
        check("the headline: Caustic Waves", h.title and h.title:find("Caustic Waves", 1, true), h.title)
        check("rung 2", h.rung == 2, h.rung)
        check("proof: 4 of the last 10 counted", h.proof == "4 of your last 10 counted deaths", h.proof)
    end
    MythicMirrorCharDB.encounters["3492-16"] = nil
end

P.done("harness_follow")
