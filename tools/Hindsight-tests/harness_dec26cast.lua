-- harness_dec26cast.lua
--
-- The owner's in-game screenshots, Dec 26: Casting's side, on a made-up
-- reference and pull through the real NS.RotationDiff (a_execfix.lua).
--   3. Dream Breath counted once: Stasis lets out each Dream Breath stored
--      in it as 355941, the press already logged as 355936 when it went
--      in (GameLists' storedRelease). The let-out id is no row and adds no
--      cast; Casting files it as logged with Stasis. A Dream Breath press
--      (its start and release) is one cast; so is Fire Breath's.
--   4. Soulcoiler Ritual Vessel's 1291894: REWRITTEN (owner, Dec 27): its
--      tooltip says "Use:" and GetItemSpell gives 1291894, so it is the
--      trinket's own press, judged as any trinket: a cast-rate row, a
--      timeline row where the build lists one, never "triggered" (the Dec 26
--      firesByItself listing is undone)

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
local NS = M.mustLoad({ "GameLists.lua", "Theme.lua", "Core.lua", "Rotation.lua" })
local DREAM, LETOUT, STASIS, REL, FIRE = 355936, 355941, 370537, 370564, 357208
local NAMES = { [DREAM] = "Dream Breath", [LETOUT] = "Dream Breath", [STASIS] = "Stasis", [REL] = "Stasis",
    [FIRE] = "Fire Breath" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or (realName and realName(id)) or ("Spell " .. tostring(id)) end

local prof = F.prof(20)
local function add(id, lo, mid, hi)
    prof.cpm[tostring(id)] = mid
    prof.cpmDist[tostring(id)] = { lo, (lo + mid) / 2, mid, (mid + hi) / 2, hi, 0.05, 20 }
end
-- Ula'tek's figures, as the November build ships them
add(DREAM, 2.5, 2.6, 2.6)
add(LETOUT, 1.28, 1.3, 1.39)
add(FIRE, 1.78, 1.91, 2.4)
F.install(M, NS, prof)

print("3. Dream Breath counted once")
do
    local counts = F.inside()
    counts[DREAM] = 7          -- pull 21: 7 presses, two of them into each Stasis
    counts[FIRE] = 3           -- one cast a press, start and release
    counts[STASIS] = 2
    -- the client set aside each let-out Dream Breath and the releases
    local filtAt = { 36.4, 36.4, 36.8, 120.5, 120.5, 121.0 }
    local filtID = { REL, LETOUT, LETOUT, REL, LETOUT, LETOUT }
    local rot = F.run(counts, { duration = 192, diedAt = 188, pull = { filtAt = filtAt, filtID = filtID,
        filtered = { [LETOUT] = 4, [REL] = 2 } } })
    rot = rot or {}
    local row, letRow
    for _, r in ipairs(rot.ratesAll or rot.rates or {}) do
        if r.id == DREAM then row = r end
        if r.id == LETOUT then letRow = r end
    end
    check("Dream Breath has its row", row ~= nil)
    local T = (tonumber(rot.window) or 188) / 60
    check("its count: the 7 presses, not 7 + 4", row and math.floor(row.mine * T + 0.5) == 7,
        row and string.format("%.2f a minute over %.0f s", row.mine, rot.window or 0))
    check("the let-out id is no row", letRow == nil)
    local nd
    for _, e in ipairs(rot.notDecisions or {}) do if e.id == LETOUT then nd = e end end
    check("it is recorded with another cast", nd ~= nil and nd.kind == "echo", nd and nd.kind)
    -- the game names it (Stasis); the stub's lookup doesn't know the id
    check("logged with Stasis's release", nd and nd.with == REL and nd.withName ~= nil, nd and nd.with)
    local fire
    for _, r in ipairs(rot.ratesAll or rot.rates or {}) do if r.id == FIRE then fire = r end end
    check("Fire Breath: 3 presses, 3 casts", fire and math.floor(fire.mine * T + 0.5) == 3,
        fire and string.format("%.2f", fire.mine))
    -- an empowered press is one cast: the recorder counts a channel's
    -- SUCCEEDED once (Rotation.lua: channelCounted), start and release alike
    local src = io.open("Hindsight/Rotation.lua"):read("*a")
    check("the recorder counts an empowered press once",
        src:find("UNIT_SPELLCAST_EMPOWER_START", 1, true) ~= nil and src:find("if not p.channelCounted then", 1, true) ~= nil)
end

print("4. Soulcoiler Ritual Vessel's 1291894 is a press")
do
    local VESSEL = 1291894
    NAMES[VESSEL] = "Soulcoiler Ritual Vessel"
    check("GameLists: 1291894 no longer fires by itself", NS.GameLists.firesByItself ~= nil
        and NS.GameLists.firesByItself[VESSEL] == nil)
    -- as the six healers' data ship it: about 0.4 a minute, in 18 of 20 logs
    prof.cpm[tostring(VESSEL)] = 0.42
    prof.cpmDist[tostring(VESSEL)] = { 0.34, 0.39, 0.42, 0.45, 0.47, 0.03, 18 }
    local counts = F.inside()
    counts[VESSEL] = 2         -- the client logged it twice on this pull
    local rot = F.run(counts, { duration = 192, diedAt = 188 }) or {}
    local row
    for _, r in ipairs(rot.ratesAll or rot.rates or {}) do if r.id == VESSEL then row = r end end
    check("it is a cast-rate row: 2 presses in 3:08, 0.64 a minute", row ~= nil and math.abs((row.mine or 0) - 2 * 60 / 188) < 0.01,
        row and row.mine)
    local nd
    for _, e in ipairs(rot.notDecisions or {}) do if e.id == VESSEL then nd = e end end
    check("never set aside as triggered by your other casts", nd == nil, nd and nd.kind)
    local other = false
    for _, e in ipairs(rot.otherTree or {}) do if e.id == VESSEL then other = true end end
    check("never \"you don't have it\" (not the other hero tree)", not other)
    -- a press: its timeline row where the build lists one
    local p = { castAt = { 30, 150 }, castID = { VESSEL, VESSEL }, duration = 192, diedAt = 188, difficultyID = 16,
        specKey = "Evoker:Preservation", role = "HEALER" }
    local tl = NS.CooldownTimeline(p, { cdRows = { { VESSEL, 90, "long" }, { STASIS, 91, "heal" } },
        cdWindowsDiff = "mythic" })
    local tlRow
    for _, r in ipairs(tl and tl.rows or {}) do if r.id == VESSEL then tlRow = r end end
    check("a timeline row with its 2 presses", tl ~= nil and tlRow ~= nil and tlRow.uses == 2, tlRow and tlRow.uses)
    prof.cpm[tostring(VESSEL)], prof.cpmDist[tostring(VESSEL)] = nil, nil
end

NS.SpellName = realName
if fails > 0 then
    print("harness_dec26cast: " .. fails .. " FAIL")
    os.exit(1)
end
print("harness_dec26cast: PASS")
