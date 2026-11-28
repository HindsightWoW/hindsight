-- calib.lua <batch.fix> <fixture dir>
--
-- 1.10.4, RULING 14.17: SET B, CALIB MODE. One Lua process per spec replays
-- many top players' cast logs (make_spec_fixtures.set_b, in memory, never
-- in spec_fixtures/) through the addon's own recorder and comparison,
-- each against its bucket rebuilt WITHOUT that player (the fixture's loo
-- lines, from blueprint_fetch.cpm_medians and cpm_dist). It DOES NOT DRAW:
-- that is what makes 14,400 replays affordable. The drawn sample is
-- specsim.lua's job (M4).
--
-- The batch file holds fixtures one after another, each starting with its
-- FIXTURE line; every fixture in one batch is the same spec. Prints, per
-- fixture:
--   CAL <id> <state> <template> <leadRowId> <bucket used> <loo applied>
--   CR <id> <spellID> <group> <kind> <client count> <generator count>
--   CX <id> <spellID> <place>        an id the client claims or sets aside
--   CERR <id> <error>                a Lua error (the runner blocks on it)
local BATCH, DIR = arg[1], arg[2]
local realPrint = print

-- ---- the batch -------------------------------------------------------------
local FX = {}
do
    local cur
    for line in io.lines(BATCH) do
        local k, v = line:match("^(%S+)%s?(.*)$")
        if k == "FIXTURE" then
            cur = { id = v, ev = {}, loo = {}, gen = {}, nocast = {} }
            FX[#FX + 1] = cur
        elseif not cur then
            -- nothing before the first fixture
        elseif k == "spec" then
            local id, key = v:match("^(%d+) (%S+)$"); cur.specID, cur.key = tonumber(id), key:gsub("_", " ")
        elseif k == "hero" then
            local id = v:match("^(%d+)"); cur.sub = tonumber(id); if cur.sub == 0 then cur.sub = nil end
        elseif k == "enc" then
            cur.enc = v:match("^(%d+)")
        elseif k == "dur" then cur.dur = tonumber(v)
        elseif k == "castable" then
            cur.castable = {}
            for id in v:gmatch("%d+") do cur.castable[tonumber(id)] = true end
        elseif k == "gen" then
            local id, n = v:match("^(%d+) (%d+)$"); cur.gen[tonumber(id)] = tonumber(n)
        elseif k == "loo" then
            local tag, cs, run = v:match("^(%S+) cs (%d+) run (%S+)$")
            cur.loo[tag] = cur.loo[tag] or { cpm = {}, dist = {} }
            cur.loo[tag].castSamples, cur.loo[tag].runSeconds = tonumber(cs), tonumber(run)
        elseif k == "loocpm" then
            local tag, id, m = v:match("^(%S+) (%d+) (%S+)$")
            cur.loo[tag].cpm[id] = tonumber(m)
        elseif k == "loodist" then
            local tag, id, rest = v:match("^(%S+) (%d+) (.*)$")
            local d = {}
            for x in rest:gmatch("%S+") do d[#d + 1] = tonumber(x) end
            cur.loo[tag].dist[id] = d
        elseif k == "ev" then
            local t, typ, s = v:match("^(%S+) (%S+) (%d+)")
            cur.ev[#cur.ev + 1] = { t = tonumber(t), k = typ, s = tonumber(s) }
        end
    end
end
if #FX == 0 then realPrint("END 0") return end
local fx1 = FX[1]
local cls, specName = fx1.key:match("^(.+):(.+)$")
local TOKEN = cls:upper():gsub(" ", "")

-- ---- the spec's talent tree (trait_data), for the hero tree ----------------
local SUBS = {}
do
    local f = io.open(DIR .. "/trees/" .. fx1.specID .. ".tree")
    if f then
        for line in f:lines() do
            local id, nm = line:match("^subtree (%d+) (.*)$")
            if id then SUBS[tonumber(id)] = nm end
        end
        f:close()
    end
end
local NAMES = {}
do
    local f = io.open(DIR .. "/names.txt")
    if f then
        for line in f:lines() do
            local id, nm = line:match("^spell (%d+) (.*)$")
            if id then NAMES[tonumber(id)] = nm end
        end
        f:close()
    end
end

-- ---- the client, as that spec -------------------------------------------------
dofile("sweepstub.lua")
local S = SWEEP
local NS, M = S.NS, S.M
local CLK = 1000
M.set("GetTime", function() return CLK end)
S.adv = function(sec) CLK = CLK + sec end
local CLOCK0 = 1790000000
M.set("time", function() return CLOCK0 + math.floor(GetTime()) end)
M.set("date", function(fmt, t) return os.date(fmt or "%c", t or (CLOCK0 + math.floor(GetTime()))) end)
M.set("GetServerTime", function() return CLOCK0 + math.floor(GetTime()) end)
local ROLE
for _, enc in pairs(NS.Reference and NS.Reference.__byEncounter or {}) do
    local p = type(enc) == "table" and enc[fx1.key]
    if type(p) == "table" and p.role then ROLE = p.role break end
end
local ROLE_TOKEN = ({ tank = "TANK", healer = "HEALER" })[ROLE or ""] or "DAMAGER"
M.set("UnitClass", function() return cls, TOKEN, 1 end)
M.set("GetSpecialization", function() return 1 end)
M.set("GetSpecializationInfo", function() return fx1.specID, specName, "", 0, ROLE_TOKEN end)
M.set("GetSpecializationRole", function() return ROLE_TOKEN end)
M.set("UnitGUID", function() return "Player-0-SIMPLAYER" end)
M.set("UnitName", function() return "Simplayer" end)
M.set("UnitLevel", function() return 90 end)
M.set("GetMaxLevelForLatestExpansion", function() return 90 end)
-- castability from the log (ruling 14.17): what the log itself casts, nothing else
local CUR
local function castable(id) return (CUR and CUR.castable and CUR.castable[tonumber(id) or 0]) and true or false end
M.set("IsPlayerSpell", castable)
M.set("IsSpellKnown", castable)
M.set("IsSpellKnownOrOverridesKnown", function() return false end)
local DEAD = false
M.set("UnitIsDeadOrGhost", function() return DEAD end)
M.set("C_ClassTalents", {
    GetActiveConfigID = function() return 1 end,
    GetActiveHeroTalentSpec = function() return CUR and CUR.sub end,
    GetHeroTalentSpecsForClassSpec = function()
        local out = {}
        for id in pairs(SUBS) do out[#out + 1] = id end
        table.sort(out); return out
    end,
})
M.set("C_Traits", {
    GetConfigInfo = function() return { treeIDs = { 1 } } end,
    GetTreeNodes = function() return {} end,
    GetNodeInfo = function() return nil end,
    GetEntryInfo = function() return nil end,
    GetDefinitionInfo = function() return nil end,
    GetSubTreeInfo = function(_, sid) return { name = SUBS[sid], isActive = (CUR and sid == CUR.sub) } end,
    GetTreeHash = function() return {} end,
})
local function SN(id) id = tonumber(id); return id and (NAMES[id] or ("Spell " .. id)) end
M.set("C_Spell", { GetSpellName = SN, GetSpellTexture = function() return 136243 end,
    GetSpellInfo = function(id) return { name = SN(id), iconID = 136243, spellID = id } end })
M.set("GetSpellInfo", function(id) return SN(id), nil, 136243 end)
NS.ItemSpells = function() return {} end
NS._classFile, NS._className, NS._role, NS._activeSubFor = nil, nil, nil, nil
print = function() end
NS.Print = function() end
local ZONE, KIND, MAPID, DIFF = "Raid", "raid", nil, 16
M.set("GetInstanceInfo", function() return ZONE, KIND == "dungeon" and "party" or "raid", DIFF, "", 20 end)
M.set("C_ChallengeMode", { GetActiveChallengeMapID = function() return MAPID end,
    GetMapUIInfo = function() return ZONE end, GetActiveKeystoneInfo = function() return 10, {}, false end })
-- sweepstub's fire walks every frame ever made (thousands of pooled UI
-- frames) for each event; a key's 1,800 casts made that most of the run.
-- The same handlers in the same order, from the frames that have one,
-- rebuilt whenever a frame is added.
do
    local hs, n = {}, -1
    S.fire = function(ev, ...)
        if #S.frames ~= n then
            hs, n = {}, #S.frames
            for _, fr in ipairs(S.frames) do if fr.scripts.OnEvent then hs[#hs + 1] = fr end end
        end
        for _, fr in ipairs(hs) do
            local h = fr.scripts.OnEvent
            if h then local ok, err = pcall(h, fr, ev, ...); if not ok then realPrint("CERR - RAW ERR " .. tostring(ev) .. " " .. tostring(err)) end end
        end
    end
end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN"); S.fire("PLAYER_ENTERING_WORLD", true, false)
S.fire("PLAYER_ALIVE")
-- the stub's Settings API registers no category, so Settings.lua builds its
-- Blizzard options panel again on every event (1,914 panels in one key);
-- the client builds it once. Calib mode draws nothing: mark it built.
NS._blizzCat = NS._blizzCat or true

-- ---- the held-out reference: the bucket without this player ----------------
-- Everything but cpm, cpmDist, castSamples and runSeconds is the shipped
-- reference's ("leave-one-out covers rates only").
local realCP = NS.CastProfile
local APPLIED = "-"
NS.CastProfile = function(...)
    local prof, key, hero, bucket = realCP(...)
    if type(prof) ~= "table" or not CUR then return prof, key, hero, bucket end
    local tag = "spec"
    if type(bucket) == "table" and bucket ~= prof and bucket.subTree then tag = "bucket" .. tostring(bucket.subTree) end
    local loo = CUR.loo[tag]
    if not loo then APPLIED = "missing:" .. tag; return prof, key, hero, bucket end
    APPLIED = tag
    local c = {}
    for k, v in pairs(prof) do c[k] = v end
    c.cpm, c.cpmDist = {}, {}
    for id, m in pairs(loo.cpm) do c.cpm[id] = m end
    for id, d in pairs(loo.dist) do c.cpmDist[id] = d end
    c.castSamples, c.runSeconds = loo.castSamples, loo.runSeconds
    return c, key, hero, bucket
end

-- ---- one pull: specsim.lua's (and replay_gaps.lua's) mapping, unchanged ------
local CAST, CHAN = nil, nil
S.M.set("UnitCastingInfo", function(u) if u == "player" and CAST then return "Spell", "", 0, 0, 0, false, "g", false, CAST end end)
S.M.set("UnitChannelInfo", function(u) if u == "player" and CHAN then return "Spell", "", 0, 0, 0, false, false, CHAN, true, 3 end end)
local function go(ev, s) S.fire(ev, "player", "cast-guid", s) end
local function map(e)
    if e.k == "begincast" then
        CAST = e.s; go("UNIT_SPELLCAST_START", e.s)
    elseif e.k == "cast" then
        if CAST == e.s then
            go("UNIT_SPELLCAST_SUCCEEDED", e.s); CAST = nil; go("UNIT_SPELLCAST_STOP", e.s)
        else
            go("UNIT_SPELLCAST_SUCCEEDED", e.s)
        end
    elseif e.k == "castfailed" then
        if CAST == e.s then CAST = nil; go("UNIT_SPELLCAST_STOP", e.s) end
    elseif e.k == "empowerstart" then
        CHAN = e.s; go("UNIT_SPELLCAST_EMPOWER_START", e.s)
    elseif e.k == "empowerend" then
        CHAN = nil; go("UNIT_SPELLCAST_EMPOWER_STOP", e.s)
    end
end
-- end of the shared mapping

local function sortedIds(t)
    local ks = {}
    for k in pairs(t or {}) do ks[#ks + 1] = tonumber(k) end
    table.sort(ks)
    return ks
end

local BASE = 2000
-- the frames and widgets that exist after load: a pull's own (a toast, a
-- pooled row) are dropped after each log, or every event would walk them
local NFRAMES, NWIDGETS = #S.frames, #S.widgets
for _, fx in ipairs(FX) do
    CUR = fx
    APPLIED = "-"
    local hdr = NS.Reference.__byEncounter[fx.enc] or {}
    ZONE, KIND, MAPID = hdr.__name or "Raid", hdr.__kind or "raid", hdr.__mapID
    local prof0 = hdr[fx.key]
    DIFF = KIND == "dungeon" and 8 or (({ normal = 14, heroic = 15, mythic = 16, lfr = 17 })[
        tostring(type(prof0) == "table" and prof0.difficulty or "mythic"):lower()] or 16)
    HindsightDB.encounter = fx.enc
    NS._activeSubFor = nil
    -- castability is this log's own (14.17): Rotation.lua caches IsPlayerSpell's
    -- answers per spec key, and learns pressedVia in combat; a batch is one spec,
    -- so both are cleared before each log (a one-call change of key resets the cache)
    do
        local realKey = NS.CurrentSpecKey
        NS.CurrentSpecKey = function() return "__calib_reset__" end
        pcall(NS.ReferenceCasts, { cpm = {} }, {}, 1)
        NS.CurrentSpecKey = realKey
    end
    if HindsightDB then HindsightDB.pressedVia = nil end
    local ok, err = pcall(function()
        CAST, CHAN, DEAD = nil, nil, false
        BASE = BASE + 20000
        CLK = BASE
        -- the pull: a boss pull's ENCOUNTER_START, or a key's timer
        if KIND == "dungeon" then
            S.fire("CHALLENGE_MODE_START", MAPID)
        else
            S.fire("ENCOUNTER_START", tonumber(fx.enc), ZONE, DIFF, 20)
        end
        for _, e in ipairs(fx.ev) do
            if e.t >= 0 then CLK = BASE + e.t; map(e) end
        end
        CLK = BASE + fx.dur
        if KIND == "dungeon" then
            S.fire("CHALLENGE_MODE_COMPLETED")
        else
            S.fire("ENCOUNTER_END", tonumber(fx.enc), ZONE, DIFF, 20, 1)
        end
        S.adv(2)
        if NS.InvalidateDiff then NS.InvalidateDiff("calib") end
        local p = HindsightCharDB and HindsightCharDB.lastPull
        local d, why = NS.RotationDiff()
        local sm = NS.ExecutionSummaryOf(d, why)
        local compared = sm.state == "compared"
        realPrint(("CAL %s %s %s %s %s %s %d || %s"):format(fx.id, tostring(sm.state), tostring(sm.lead and sm.lead.template or "-"),
            tostring(sm.lead and sm.lead.rowId or "-"), tostring(APPLIED), tostring(p and p.kind or "-"), DIFF,
            (tostring(sm.why or ""):gsub("\n", " / "))))
        if type(d) == "table" then
            local counts = (p and NS.RateCounts(p)) or {}
            local seen = {}
            local list = (d.ratesAll and #d.ratesAll > 0) and d.ratesAll or d.rates or {}
            table.sort(list, function(a, b) return (tonumber(a.id) or 0) < (tonumber(b.id) or 0) end)
            for _, r in ipairs(list) do
                local id = tonumber(r.id)
                seen[id] = true
                realPrint(("CR %s %d %s %s %d %s"):format(fx.id, id, NS.ExecutionGroupOf(r, compared, d.window),
                    tostring(r.kind), counts[id] or 0, tostring(fx.gen[id] or "-")))
            end
            for _, r in ipairs(d.notDecisions or {}) do
                realPrint(("CX %s %d notDecisions %d %s"):format(fx.id, tonumber(r.id), counts[tonumber(r.id)] or 0, tostring(fx.gen[tonumber(r.id)] or "-")))
            end
            for _, id in ipairs(sortedIds(d.excluded)) do
                if not seen[id] then
                    realPrint(("CX %s %d excluded %d %s"):format(fx.id, id, counts[id] or 0, tostring(fx.gen[id] or "-")))
                end
            end
            for _, id in ipairs(d.refDroppedIds or {}) do
                id = tonumber(id)
                realPrint(("CX %s %d dropped %d %s"):format(fx.id, id, counts[id] or 0, tostring(fx.gen[id] or "-")))
            end
        end
    end)
    if not ok then realPrint(("CERR %s %s"):format(fx.id, (tostring(err):gsub("\n", " / ")))) end
    for _, e in ipairs((MythicMirrorDB and MythicMirrorDB.errors) or {}) do
        if type(e) == "table" then realPrint(("CERR %s [%s] %s"):format(fx.id, tostring(e.tag), (tostring(e.msg):gsub("\n", " / ")))) end
    end
    if MythicMirrorDB then MythicMirrorDB.errors = {} end
    -- each log is its own fresh history: saved pulls, the mitigation log
    -- and the session grow per pull and made a batch quadratic
    if HindsightCharDB then HindsightCharDB.pulls, HindsightCharDB.mitLog, HindsightCharDB.lastPull = {}, {}, nil end
    if MythicMirrorCharDB then MythicMirrorCharDB.sessionLog, MythicMirrorCharDB.encounters = {}, {} end
    for i = #S.frames, NFRAMES + 1, -1 do S.frames[i] = nil end
    for i = #S.widgets, NWIDGETS + 1, -1 do S.widgets[i] = nil end
end
realPrint("END " .. #FX)
