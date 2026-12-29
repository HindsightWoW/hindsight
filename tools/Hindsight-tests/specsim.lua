-- specsim.lua <fixture.fix> <fixture dir> [order]
--
-- ROADMAP 1.14, RULING 7.3: ONE SIMULATED FIGHT "AS THAT PLAYER".
--
-- A fixture from make_spec_fixtures.py (a raid member's own pull, from
-- the owner's combat logs, anonymised) is replayed through the REAL
-- addon: a fresh install, the client stubbed as that player's spec, hero
-- tree and talents (trait_data, game data), the pull's difficulty and
-- outcome, and the cast lifecycle mapped to client events exactly as
-- replay_gaps.lua maps them (the mapping block below is the same code;
-- specsim.py pins the two against each other on every fixture). Then all
-- five tabs are drawn and read.
--
-- Not a harness (no "harness_" prefix): it needs a fixture, so the gate
-- runs it through specsim.py, its own section. It prints
--   R <check> <PASS|FAIL|AWAIT|PEND|INFO> <detail>   a check decided here
--   D <kind> ...                                      a fact for specsim.py
--                                                     (the independent recount)
-- A prediction under rule 7: what the real client sends for a spec the
-- owner does not play is not known here. Castability is predicted from
-- the fixture's talents (trait_data) for every spec, and Preservation
-- adds the owner's p.filtered (a file).

local FIX, DIR, ORDER, MODE = arg[1], arg[2], arg[3] or "succ_stop", arg[4] or "full"
-- MODE "parity": t < 0 events are not replayed (replay_gaps.lua skips them),
-- and only the recorded gaps are printed, for specsim.py's mapping pin.
local realPrint = print
local function R(id, st, detail)
    realPrint(("R %s %s %s"):format(id, st, (tostring(detail or ""):gsub("\n", " / "))))
end
local function D(...)
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
    realPrint("D " .. table.concat(t, " "))
end

-- ---- the fixture --------------------------------------------------------
local fx = { talents = {}, ev = {}, deaths = {}, res = {}, names = {}, nocast = {} }
for line in io.lines(FIX) do
    local k, v = line:match("^(%S+)%s?(.*)$")
    if k == "spec" then
        local id, key = v:match("^(%d+) (%S+)$"); fx.specID, fx.key = tonumber(id), key:gsub("_", " ")
    elseif k == "hero" then
        local id, nm = v:match("^(%d+) (%S+)$"); fx.sub = tonumber(id); fx.hero = (nm ~= "-") and nm:gsub("_", " ") or nil
        if fx.sub == 0 then fx.sub = nil end
    elseif k == "enc" then
        local e, d, n = v:match("^(%d+) (%d+) (%d+)$"); fx.enc, fx.diff, fx.size = tonumber(e), tonumber(d), tonumber(n)
    elseif k == "encname" then fx.encName = v
    elseif k == "outcome" then fx.kill = (v == "kill")
    elseif k == "dur" then fx.dur = tonumber(v)
    elseif k == "castsrc" then fx.castsrc = v
    elseif k == "nocast" then for id in v:gmatch("%d+") do fx.nocast[tonumber(id)] = true end
    -- set B (ruling 14.17): castability from the log, the ids it casts and nothing else
    elseif k == "castable" then fx.castable = {}; for id in v:gmatch("%d+") do fx.castable[tonumber(id)] = true end
    elseif k == "talent" then
        local n, e, r = v:match("^(%d+) (%d+) (%d+)$")
        fx.talents[#fx.talents + 1] = { node = tonumber(n), entry = tonumber(e), rank = tonumber(r) }
    elseif k == "death" then fx.deaths[#fx.deaths + 1] = tonumber(v)
    elseif k == "res" then fx.res[#fx.deaths] = tonumber(v:match("^(%S+)"))
    elseif k == "spell" then local id, nm = v:match("^(%d+) (.*)$"); fx.names[tonumber(id)] = nm
    elseif k == "ev" then
        local t, typ, s = v:match("^(%S+) (%S+) (%d+)")
        fx.ev[#fx.ev + 1] = { t = tonumber(t), k = typ, s = tonumber(s) }
    elseif k == "FIXTURE" then fx.id = v
    elseif k == "gapcheck" then fx.gapcheck = true             -- set C only
    elseif k == "gapversion" then fx.gapversion = tonumber(v)  -- set C only
    elseif k == "bucketn" then fx.bucketn = tonumber(v)        -- set C only
    elseif k == "refdiff" then fx.refdiff = v                  -- set C only
    -- 1.10.3, ruling 9.1 L12 (set C only): a band seam, and an encounter
    -- replayed before this pull on the same boss ("histpull <len> <death|->")
    elseif k == "seam" then fx.seams = fx.seams or {}; fx.seams[#fx.seams + 1] = v
    -- 1.10.4 (ruling 14.17, set B's drawn sample): the bucket without this
    -- player, as calib.lua applies it
    elseif k == "loo" then
        local tag, cs, run = v:match("^(%S+) cs (%d+) run (%S+)$")
        fx.loo = fx.loo or {}
        fx.loo[tag] = { cpm = {}, dist = {}, castSamples = tonumber(cs), runSeconds = tonumber(run) }
    elseif k == "loocpm" then
        local tag, id, m = v:match("^(%S+) (%d+) (%S+)$"); fx.loo[tag].cpm[id] = tonumber(m)
    elseif k == "loodist" then
        local tag, id, rest = v:match("^(%S+) (%d+) (.*)$")
        local d = {}
        for x in rest:gmatch("%S+") do d[#d + 1] = tonumber(x) end
        fx.loo[tag].dist[id] = d
    elseif k == "histpull" then
        local len, dth = v:match("^(%S+) (%S+)$")
        fx.histpull = { len = tonumber(len), death = tonumber(dth) }
    end
end
local cls, specName = fx.key:match("^(.+):(.+)$")
fx.diff = fx.diff or 0
local TOKEN = cls:upper():gsub(" ", "")

-- ---- the spec's talent tree (trait_data) --------------------------------
local TREE = { nodes = {}, order = {}, entries = {}, subs = {} }
for line in io.lines(DIR .. "/trees/" .. fx.specID .. ".tree") do
    local k, v = line:match("^(%S+) (.*)$")
    if k == "node" then
        local nid, sub, mx, row, col, ti, ents = v:match("^(%d+) (%d+) (%S+) (%S+) (%S+) (%d+) (%S+)$")
        local n = { id = tonumber(nid), sub = tonumber(sub), row = tonumber(row) or 0,
                    col = tonumber(col) or 0, tree = tonumber(ti), entries = {} }
        for e in ents:gmatch("%d+") do n.entries[#n.entries + 1] = tonumber(e) end
        if n.sub == 0 then n.sub = nil end
        TREE.nodes[n.id] = n; TREE.order[#TREE.order + 1] = n.id
    elseif k == "entry" then
        local e, sp, nm = v:match("^(%d+) (%d+) ?(.*)$")
        TREE.entries[tonumber(e)] = { spellID = tonumber(sp), name = nm }
        if tonumber(sp) and tonumber(sp) > 0 and nm ~= "" then fx.names[tonumber(sp)] = fx.names[tonumber(sp)] or nm end
    elseif k == "subtree" then
        local id, nm = v:match("^(%d+) (.*)$"); TREE.subs[tonumber(id)] = nm
    end
end
table.sort(TREE.order)
local TAKEN = {}
for _, t in ipairs(fx.talents) do TAKEN[t.node] = t end
local f = io.open(DIR .. "/names.txt")
if f then
    for line in f:lines() do
        local id, nm = line:match("^spell (%d+) (.*)$")
        if id then fx.names[tonumber(id)] = fx.names[tonumber(id)] or nm end
    end
    f:close()
end
local ITEMS = {}
f = io.open(DIR .. "/items.txt")
if f then
    for line in f:lines() do local id = line:match("^item (%d+)"); if id then ITEMS[tonumber(id)] = true end end
    f:close()
end

-- ---- the client, as that player -------------------------------------------
dofile("sweepstub.lua")
local S = SWEEP
local NS, M = S.NS, S.M
local CLOCK0 = 1790000000
-- An exact clock: the fixture's own times, never a sum of steps (a summed
-- float clock floors 65.5 to 65.4 in castAt's 0.1 s record).
local CLK = 1000
M.set("GetTime", function() return CLK end)
S.adv = function(sec) CLK = CLK + sec end
M.set("time", function() return CLOCK0 + math.floor(GetTime()) end)
M.set("date", function(fmt, t) return os.date(fmt or "%c", t or (CLOCK0 + math.floor(GetTime()))) end)
M.set("GetServerTime", function() return CLOCK0 + math.floor(GetTime()) end)
local ROLE
for _, enc in pairs(NS.Reference and NS.Reference.__byEncounter or {}) do
    local p = type(enc) == "table" and enc[fx.key]
    if type(p) == "table" and p.role then ROLE = p.role break end
end
local ROLE_TOKEN = ({ tank = "TANK", healer = "HEALER" })[ROLE or ""] or "DAMAGER"
M.set("UnitClass", function() return cls, TOKEN, 1 end)
M.set("GetSpecialization", function() return 1 end)
M.set("GetSpecializationInfo", function() return fx.specID, specName, "", 0, ROLE_TOKEN end)
M.set("GetSpecializationRole", function() return ROLE_TOKEN end)
M.set("UnitGUID", function() return "Player-0-SIMPLAYER" end)
M.set("UnitName", function() return "Simplayer" end)
M.set("UnitLevel", function() return 90 end)
M.set("GetMaxLevelForLatestExpansion", function() return 90 end)
local zone = (NS.Reference.__byEncounter[tostring(fx.enc)] or {}).__zone or "Raid"
-- set B (built in memory from a build cache) carries no encounter name: the reference's
fx.encName = fx.encName or (NS.Reference.__byEncounter[tostring(fx.enc)] or {}).__name or "Boss"
SWEEP_ZONE = zone
M.set("GetInstanceInfo", function() return zone, "raid", fx.diff, "", fx.size end)
local function castable(id)
    if fx.castable then return fx.castable[tonumber(id) or 0] == true end
    return not fx.nocast[tonumber(id) or 0]
end
M.set("IsPlayerSpell", castable)
M.set("IsSpellKnown", castable)
M.set("IsSpellKnownOrOverridesKnown", function() return false end)
local DEAD = false
M.set("UnitIsDeadOrGhost", function() return DEAD end)
M.set("C_ClassTalents", {
    GetActiveConfigID = function() return 1 end,
    GetActiveHeroTalentSpec = function() return fx.sub end,
    GetHeroTalentSpecsForClassSpec = function()
        local out = {}
        for id in pairs(TREE.subs) do out[#out + 1] = id end
        table.sort(out); return out
    end,
})
M.set("C_Traits", {
    GetConfigInfo = function() return { treeIDs = { 1 } } end,
    GetTreeNodes = function() return TREE.order end,
    GetNodeInfo = function(_, nid)
        local n = TREE.nodes[nid]; if not n then return nil end
        local t = TAKEN[nid]
        local x = n.col * 600 + ((n.tree == 2) and 9000 or (n.tree == 3) and 18000 or 0)
        return { ID = nid, entryIDs = n.entries, subTreeID = n.sub, isVisible = true,
                 posX = x, posY = n.row * 600,
                 activeEntry = t and { entryID = t.entry, rank = t.rank } or nil,
                 ranksPurchased = t and t.rank or 0, activeRank = t and t.rank or 0,
                 currentRank = t and t.rank or 0, visibleEdges = {} }
    end,
    GetEntryInfo = function(_, e) return TREE.entries[e] and { definitionID = e } or nil end,
    GetDefinitionInfo = function(d) local e = TREE.entries[d]; return e and { spellID = e.spellID } or nil end,
    GetSubTreeInfo = function(_, sid) return { name = TREE.subs[sid], isActive = (sid == fx.sub) } end,
    GetTreeHash = function() return {} end,
})
local function SN(id) id = tonumber(id); return id and (fx.names[id] or ("Spell " .. id)) end
M.set("C_Spell", { GetSpellName = SN, GetSpellTexture = function() return 136243 end,
    GetSpellInfo = function(id) return { name = SN(id), iconID = 136243, spellID = id } end })
M.set("GetSpellInfo", function(id) return SN(id), nil, 136243 end)
-- the bags: the item-use ids the owner's client recorded (a file)
NS.ItemSpells = function() local s = {}; for id in pairs(ITEMS) do s[id] = 1 end; return s end
-- caches the stub's load may have filled before this player existed
NS._classFile, NS._className, NS._role, NS._activeSubFor = nil, nil, nil, nil

local errs, seenErr = {}, {}
local function note(where, e)
    e = tostring(e):gsub("\n.*", "")
    if not seenErr[e] then seenErr[e] = true; errs[#errs + 1] = where .. ": " .. e end
end
print = function(...)
    local s = table.concat({ ... }, " ")
    if s:find("|r error:", 1, true) or s:find("RAW ERR", 1, true) then note("printed", s) end
end
NS.Print = function() end
local function harvest(where)
    for _, e in ipairs((MythicMirrorDB and MythicMirrorDB.errors) or {}) do
        if type(e) == "table" then note(where .. " [" .. tostring(e.tag) .. "]", e.msg) end
    end
    if MythicMirrorDB then MythicMirrorDB.errors = {} end
end
for _, e in ipairs(S.loadErr) do note("load", e) end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN"); S.fire("PLAYER_ENTERING_WORLD", true, false)
S.fire("PLAYER_ALIVE")
HindsightDB.encounter = tostring(fx.enc)
-- set C seams: a listed spec, a reference gap rule, a bucket's n, a reference difficulty
if fx.gapcheck then
    NS.GapCheck = NS.GapCheck or { specs = {} }
    NS.GapCheck.rule = NS.GAP_RULE; NS.GapCheck.specs = NS.GapCheck.specs or {}
    NS.GapCheck.specs[fx.key] = { agree = 5, pulls = 5 }
end
if fx.gapversion then NS.ReferenceMeta.gapRefVersion = fx.gapversion end
harvest("boot")

-- ---- the pull: replay_gaps.lua's mapping, unchanged ------------------------
local CAST, CHAN = nil, nil
S.M.set("UnitCastingInfo", function(u) if u == "player" and CAST then return "Spell", "", 0, 0, 0, false, "g", false, CAST end end)
S.M.set("UnitChannelInfo", function(u) if u == "player" and CHAN then return "Spell", "", 0, 0, 0, false, false, CHAN, true, 3 end end)
local function go(ev, s) S.fire(ev, "player", "cast-guid", s) end
local function map(e)
    if e.k == "begincast" then
        CAST = e.s; go("UNIT_SPELLCAST_START", e.s)
    elseif e.k == "cast" then
        if CAST == e.s then
            if ORDER == "stop_succ" then
                CAST = nil; go("UNIT_SPELLCAST_STOP", e.s); go("UNIT_SPELLCAST_SUCCEEDED", e.s)
            else
                go("UNIT_SPELLCAST_SUCCEEDED", e.s); CAST = nil; go("UNIT_SPELLCAST_STOP", e.s)
            end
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

local tl = {}
for i, e in ipairs(fx.ev) do
    if MODE ~= "parity" or e.t >= 0 then tl[#tl + 1] = { t = e.t, o = 2, i = i, e = e } end
end
for i, t in ipairs(fx.deaths) do
    tl[#tl + 1] = { t = t, o = 1, i = i, death = true }
    if fx.res[i] then tl[#tl + 1] = { t = fx.res[i], o = 0, i = i, res = true } end
end
table.sort(tl, function(a, b)
    if a.t ~= b.t then return a.t < b.t end
    if a.o ~= b.o then return a.o < b.o end
    return a.i < b.i
end)
-- C13, C14: one earlier encounter on this boss, of its own length, with a
-- death or none, a whole minute before this pull's 10 s pre-pull ring
if fx.histpull then
    CLK = 900
    S.fire("ENCOUNTER_START", fx.enc, fx.encName, fx.diff, fx.size)
    if fx.histpull.death then
        CLK = 900 + fx.histpull.death; DEAD = true; S.fire("PLAYER_DEAD")
    end
    CLK = 900 + fx.histpull.len
    S.fire("ENCOUNTER_END", fx.enc, fx.encName, fx.diff, fx.size, 0)
    if DEAD then DEAD = false; S.fire("PLAYER_ALIVE") end
    harvest("histpull")
end
local now = -11
local started = false
local function startPull()
    CLK = 1011; now = 0
    S.fire("ENCOUNTER_START", fx.enc, fx.encName, fx.diff, fx.size)
    started = true
end
for _, x in ipairs(tl) do
    if x.t >= 0 and not started then startPull() end
    CLK = 1011 + x.t; now = x.t
    if x.death then
        CAST, CHAN = nil, nil          -- predicted: a dead player is casting nothing
        DEAD = true; S.fire("PLAYER_DEAD")
    elseif x.res then
        DEAD = false; S.fire("PLAYER_ALIVE")
    else
        map(x.e)
    end
end
if not started then startPull() end
if fx.dur > now then CLK = 1011 + fx.dur; now = fx.dur end
S.fire("ENCOUNTER_END", fx.enc, fx.encName, fx.diff, fx.size, fx.kill and 1 or 0)
DEAD = false
S.adv(2)
harvest("pull")
-- C7: the reference from another difficulty, LOADED as the addon loads it
-- (owner, Dec 29): forced to Mythic, the pull's own difficulty's file has no
-- profile for this spec on this boss, so NS.MyProfile, NS.ReferenceDifficulties,
-- NS.ContextualFor and NS.ActiveMeta all read Mythic's, as for a spec with no
-- Heroic players. Only relabelling the profile left the Heroic set loaded: the
-- addon then said "compared on Mythic and Heroic pulls" on a Heroic pull, a
-- state the game can't reach.
if fx.refdiff and fx.refdiff:lower() == "mythic" and type(NS.ReferenceByDifficulty) == "table" then
    local key = NS.ResolveSpecKey and (NS.ResolveSpecKey())
    for _, alt in pairs(NS.ReferenceByDifficulty) do
        local by = type(alt) == "table" and type(alt.ref) == "table" and alt.ref.__byEncounter
        for _, eid in ipairs({ tostring(fx.enc), tonumber(fx.enc) }) do
            local set = type(by) == "table" and by[eid]
            if type(set) == "table" and key then
                set[key] = nil
                set[(key:gsub(" ", ""))] = nil
            end
        end
    end
    if NS.InvalidateDiff then NS.InvalidateDiff("specsim C7") end
end
-- set C seam applied after the pull: the bucket's n (AE6's floor)
if fx.bucketn or fx.refdiff then
    local realCP = NS.CastProfile
    NS.CastProfile = function(...)
        local prof, key, hero, refused = realCP(...)
        if type(prof) == "table" then
            local c = {}
            for k, v in pairs(prof) do c[k] = v end
            if fx.bucketn and type(c.gapDist) == "table" then
                c.gapDist = { c.gapDist[1], c.gapDist[2], c.gapDist[3], fx.bucketn }
            end
            if fx.refdiff then c.difficulty = fx.refdiff end
            prof = c
        end
        return prof, key, hero, refused
    end
end

-- set B: the held-out reference (rates only), as calib.lua applies it
if fx.loo then
    local realCPb = NS.CastProfile
    NS.CastProfile = function(...)
        local prof, key, hero, bucket = realCPb(...)
        if type(prof) ~= "table" then return prof, key, hero, bucket end
        local tag = (type(bucket) == "table" and bucket ~= prof and bucket.subTree) and ("bucket" .. tostring(bucket.subTree)) or "spec"
        local loo = fx.loo[tag]
        if not loo then return prof, key, hero, bucket end
        local c = {}
        for k, v in pairs(prof) do c[k] = v end
        c.cpm, c.cpmDist = {}, {}
        for id, m in pairs(loo.cpm) do c.cpm[id] = m end
        for id, d in pairs(loo.dist) do c.cpmDist[id] = d end
        c.castSamples, c.runSeconds = loo.castSamples, loo.runSeconds
        return c, key, hero, bucket
    end
    if NS.InvalidateDiff then NS.InvalidateDiff("specsim set B") end
end

-- C11, C12a, C12b: a band seam on the loaded reference, from the
-- recorder's own count over the counted window (ruling 1.4 condition 4)
--   narrowlead            the control's leading ability: a band narrower
--                         than one cast, centred half a cast above the count
--   refband <id> onecast k  the band's top half a cast under (count + k), its
--                         middle placed so the row is past the threshold
--                         when that is possible (else it reads "typical")
local SEAM = {}
for _, s in ipairs(fx.seams or {}) do
    local id, k = s:match("^refband (%d+) onecast (%d+)$")
    if s == "narrowlead" then SEAM.narrow = true
    elseif id then SEAM.refband, SEAM.onecast = tonumber(id), tonumber(k) end
end
if SEAM.narrow or SEAM.refband then
    local p0 = HindsightCharDB and HindsightCharDB.lastPull
    local win = p0 and NS.CountedWindow and NS.CountedWindow(p0)
    if not win and p0 then win = (p0.diedAt and p0.diedAt < (p0.duration or 0)) and p0.diedAt or p0.duration end
    local T = (tonumber(win) or 0) / 60
    local counts = (p0 and NS.RateCounts) and NS.RateCounts(p0) or {}
    local target
    if SEAM.narrow then
        local sm = NS.ExecutionSummary and NS.ExecutionSummary()
        target = sm and sm.lead and tonumber(sm.lead.rowId)
        D("seam", "narrowlead", tostring(target or "none"))
    else
        target = SEAM.refband
        D("seam", "refband", tostring(target), SEAM.onecast)
    end
    if target and T > 0 then
        local realCP2 = NS.CastProfile
        NS.CastProfile = function(...)
            local prof, key, hero, refused = realCP2(...)
            if type(prof) == "table" then
                local c = {}
                for k, v in pairs(prof) do c[k] = v end
                c.cpm, c.cpmDist = {}, {}
                for k, v in pairs(prof.cpm or {}) do c.cpm[k] = v end
                for k, v in pairs(prof.cpmDist or {}) do c.cpmDist[k] = v end
                local n = (counts[target] or 0)
                local p10, p50, p90
                if SEAM.narrow then
                    p10, p50, p90 = (n + 0.3) / T, (n + 0.5) / T, (n + 0.7) / T
                else
                    local nb = n + (SEAM.onecast or 0)
                    local a = nb / T
                    p90 = (nb - 0.5) / T
                    local k = 0
                    for _ in pairs(c.cpm) do k = k + 1 end
                    local thr = 2.5 + 0.5 * math.log(math.max(k, 1) / 5) / math.log(2) + 0.5
                    p50 = a / (1 + 0.1 * thr)
                    if p50 < 1 then p50 = a - 0.1 * thr end
                    if not (p50 > p90 / 2 and p50 < p90) then p50 = p90 * 0.75 end
                    p10 = math.max(0, p50 - 0.25 * (p90 - p50))
                end
                c.cpm[tostring(target)] = p50
                c.cpm[target] = nil
                local dist = { p10, (p10 + p50) / 2, p50, (p50 + p90) / 2, p90, 0, 20 }
                c.cpmDist[tostring(target)] = dist
                c.cpmDist[target] = nil
                prof = c
            end
            return prof, key, hero, refused
        end
        if NS.InvalidateDiff then NS.InvalidateDiff("specsim seam") end
    end
end

local p = HindsightCharDB and HindsightCharDB.lastPull
if MODE == "parity" then
    local secs, n = 0, 0
    for _, g in ipairs((p and p.dead) or {}) do secs = secs + g.len; n = n + 1 end
    realPrint(string.format("PARITY %d %.2f", n, secs))
    os.exit(0)
end
D("recorded", p and "yes" or "no", p and p.specKey or "-", p and tostring(p.diedAt) or "-", p and tostring(p.duration) or "-")
if not p then
    R("all.recorded", "FAIL", "the pull was not recorded")
    for _, e in ipairs(errs) do R("all.no_lua_error", "FAIL", e) end
    os.exit(0)
end
-- MODE "coach" (release 1, task 4): what NS.Coach() says after this pull,
-- one COACH line per item, for coach_report.py. Nothing is drawn.
if MODE == "coach" then
    local ok, items = pcall(NS.Coach)
    if not ok then
        realPrint("COACHERR " .. tostring(items):gsub("\n", " / "))
        os.exit(0)
    end
    for i, it in ipairs(items or {}) do
        realPrint(table.concat({ "COACH", tostring(i), tostring(it.rung), tostring(it.id),
            tostring(it.title), tostring(it.proof), tostring(it.check), tostring(it.basis),
            tostring(it.tab) }, "\t"))
    end
    -- release 1, task 7: Coach Summary in Focus, drawn and read
    -- (summary_check.lua): its words, its text, and every layout problem
    HindsightCharDB.view = "focus"
    pcall(NS.Toggle)
    NS.activeTab = "OVERVIEW"
    local okD, errD = pcall(NS.RefreshInner)
    if not okD then realPrint("SUMMARYBAD draw error: " .. tostring(errD):gsub("\n", " / ")) end
    local SC = dofile("summary_check.lua")
    local bad, words, lines = SC.check(NS)
    realPrint("SUMMARY\t" .. words)
    for _, l in ipairs(lines) do realPrint("SCREEN\t" .. l) end
    for _, b in ipairs(bad) do realPrint("SUMMARYBAD " .. b) end
    -- release 1, task 8: Stay Alive in Focus, drawn and read the same way
    NS.activeTab = "SURVIVAL"
    okD, errD = pcall(NS.RefreshInner)
    if not okD then realPrint("STAYBAD draw error: " .. tostring(errD):gsub("\n", " / ")) end
    bad, words, lines = SC.check(NS, NS.UI.content and NS.UI.content.stayAlive)
    realPrint("STAYALIVE\t" .. words)
    for _, l in ipairs(lines) do realPrint("STAYSCREEN\t" .. l) end
    for _, b in ipairs(bad) do realPrint("STAYBAD " .. b) end
    -- release 1, task 9: Quick Wins in Focus, the same way
    NS.activeTab = "EXECUTION"
    okD, errD = pcall(NS.RefreshInner)
    if not okD then realPrint("QUICKBAD draw error: " .. tostring(errD):gsub("\n", " / ")) end
    bad, words, lines = SC.check(NS, NS.UI.content and NS.UI.content.quickWins)
    realPrint("QUICKWINS\t" .. words)
    for _, l in ipairs(lines) do realPrint("QUICKSCREEN\t" .. l) end
    for _, b in ipairs(bad) do realPrint("QUICKBAD " .. b) end
    for _, e in ipairs(errs) do realPrint("COACHERR " .. tostring(e):gsub("\n", " / ")) end
    os.exit(0)
end

-- ---- draw every tab, twice: the pool exists on the second draw -------------
local HDR = {}
local realSH = NS.T.SectionHeader
NS.T.SectionHeader = function(parent, text, ...)
    local h = realSH(parent, text, ...)
    HDR[#HDR + 1] = h
    return h
end
local function plain(t)
    return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""))
end
local TABS = { "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }
-- Deep dive (release 1, task 7): the checks below pin the 1.10.4 tabs,
-- which Deep dive draws unchanged; Coach Summary in Focus is read in the
-- coach mode above
HindsightCharDB.view = "deep"
pcall(NS.Toggle)

-- ---- 1.10.3 (ruling 9.1 L1 to L11): what the shared widgets drew ----------
-- B's T.LeadCard, T.RangeBar, T.Fold and T.RangeLegend tag their widget
-- (`hsTag`); a look-alike has no tag. Read after each tab's draw, before
-- the next draw hides the pool. Colours are read from the drawn text's
-- escape codes, SetTextColor, and every texture's colour.
local function visible(w)
    if not w.__shown then return false end
    local par = w.__parent
    while par do if par.__shown == false then return false end par = par.__parent end
    return true
end
local function hex3(c)
    if type(c) ~= "table" or not c[1] then return nil end
    return string.format("%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end
local function tagOf(w)
    local x = w
    while x do
        local t = rawget(x, "hsTag")
        if t then return t, x end
        x = x.__parent
    end
end
local function isControl(w)
    local x = w
    while x do
        if x.__kind == "Button" or x.__kind == "CheckButton" or rawget(x, "underline") then return true end
        x = x.__parent
    end
    return false
end
-- the texts that share a widget's row (its parent and grandparent), for context
-- One index per gather: each parent's children, and the visible strings
-- each frame holds (itself, or its child strings). Built once; a lookup per
-- widget over every widget made a full run ten times slower.
local IDX
local function buildIndex()
    local vis, kids, texts = {}, {}, {}
    for _, o in ipairs(S.widgets) do
        vis[o] = visible(o)
        if o.__parent then
            local k = kids[o.__parent]; if not k then k = {}; kids[o.__parent] = k end
            k[#k + 1] = o
        end
    end
    for _, f in ipairs(S.widgets) do
        if f.__kind == "FontString" and f.__text ~= "" and vis[f] then
            local tt = plain(f.__text)
            for _, holder in ipairs({ f, f.__parent }) do
                if holder then
                    local t = texts[holder]; if not t then t = {}; texts[holder] = t end
                    t[#t + 1] = tt
                end
            end
        end
    end
    IDX = { vis = vis, kids = kids, texts = texts }
end
local function rowText(w)
    local vis, kids, texts = IDX.vis, IDX.kids, IDX.texts
    -- a mark drawn straight on a page (a timeline lane's tick): the row at
    -- its own height on that page, within 12 px, is its context
    if w.__y and w.__parent then
        local t = {}
        for _, o in ipairs(kids[w.__parent] or {}) do
            if o ~= w and o.__y and math.abs(o.__y - w.__y) <= 12 and vis[o] then
                for _, x in ipairs(texts[o] or {}) do t[#t + 1] = x end
            end
        end
        if #t > 0 then return (table.concat(t, " | "):gsub("\n", " / ")) end
    end
    -- else the strings of the nearest ancestor (up to four levels) that holds any
    local par = w.__parent
    for _ = 1, 4 do
        if not par then break end
        local t = {}
        for _, o in ipairs(kids[par] or {}) do
            for _, x in ipairs(texts[o] or {}) do t[#t + 1] = x end
        end
        if #t > 0 then return (table.concat(t, " | "):gsub("\n", " / ")) end
        par = par.__parent
    end
    return ""
end
local function gather(tab)
    buildIndex()
    local g = { leads = {}, bars = {}, folds = {}, legends = 0, colours = {} }
    for _, w in ipairs(S.widgets) do
        local tag = rawget(w, "hsTag")
        if tag and visible(w) then
            if tag == "leadcard" then
                g.leads[#g.leads + 1] = { y = -(w.__y or 0), h = w.__h or 0, template = rawget(w, "template"), area = rawget(w, "area"),
                    label = w.label and w.label.__text or "", sentence = w.sentence and (plain(w.sentence.__text):gsub("\n", " ")) or "",   -- a headline's line break (T.NoWidow, owner Dec 22) is not a word
                    basis = (w.basis and w.basis.__shown) and plain(w.basis.__text) or "" }
            elseif tag == "rangebar" then
                local inCard = select(2, tagOf(w.__parent or {}))
                g.bars[#g.bars + 1] = { you = rawget(w, "you"), lo = rawget(w, "lo"), hi = rawget(w, "hi"),
                    typical = rawget(w, "typical"), outside = rawget(w, "outside"), mark = w.mark and hex3(w.mark.__rgba),
                    lead = inCard and rawget(inCard, "hsTag") == "leadcard" }
            elseif tag == "fold" then
                g.folds[#g.folds + 1] = { key = rawget(w, "key"), count = rawget(w, "count"), open = rawget(w, "open"),
                    y = -(w.__y or 0), title = w.title and plain(w.title.__text) or "", detail = w.detail and plain(w.detail.__text) or "" }
            elseif tag == "rangelegend" then
                g.legends = g.legends + 1
            end
        end
    end
    -- fix2 (ruling 13 D1): each bar's and figure's row group, from the row
    -- the tab drew (row.hindsightRate.group, row.hindsightBar)
    local barGroup = {}
    for _, w in ipairs(S.widgets) do
        local hr, hb = rawget(w, "hindsightRate"), rawget(w, "hindsightBar")
        if type(hr) == "table" and type(hb) == "table" then barGroup[hb] = tostring(hr.group) end
    end
    local function rowGroup(w)
        local x = w
        while x do
            local hr = rawget(x, "hindsightRate")
            if type(hr) == "table" then return tostring(hr.group) end
            x = x.__parent
        end
    end
    -- colours: every visible string's escape codes and SetTextColor, every texture
    for _, w in ipairs(S.widgets) do
        if visible(w) then
            local tag, owner = tagOf(w)
            local ctx = tag or (isControl(w) and "control") or "-"
            -- the Deep dive cleanup: a green the drawings draw carries its
            -- reason (hindsightGreen: health, your longest, on track), as
            -- harness_colours reads it
            do
                local x = w
                while x do
                    local why = rawget(x, "hindsightGreen")
                    if why then ctx = "green:" .. tostring(why):gsub(" ", "_") break end
                    x = x.__parent
                end
            end
            if not tag and ctx == "-" then
                local rg = rowGroup(w)
                if rg then ctx = "row:" .. rg end
            end
            if tag == "rangebar" and owner then
                if w == owner.mark then
                    local inLead = owner.__parent and select(2, tagOf(owner.__parent))
                    local grp = barGroup[owner] or ((inLead and rawget(inLead, "hsTag") == "leadcard") and "lead") or "none"
                    ctx = (owner.outside and "barmark-outside" or "barmark-inside") .. ":" .. grp
                else ctx = "bar" end
            elseif tag == "rangelegend" and owner then
                for _, it in ipairs(owner.items or {}) do if it.sw == w then ctx = "legend-" .. it.kind end end
            elseif tag == "leadcard" and owner and w == owner.label then ctx = "leadlabel"
            end
            if w.__kind == "FontString" and w.__text ~= "" then
                for hx in tostring(w.__text):lower():gmatch("|cff(%x%x%x%x%x%x)") do
                    g.colours[#g.colours + 1] = { hex = hx, kind = "text", ctx = ctx, text = plain(w.__text), w = w }
                end
                local tc = hex3(w.__tc)
                if tc and not tostring(w.__text):find("^|c") then
                    g.colours[#g.colours + 1] = { hex = tc, kind = "text", ctx = ctx, text = plain(w.__text), w = w }
                end
            elseif w.__kind == "Texture" and w.__rgba and (w.__rgba[4] or 1) > 0 then
                -- the row it sits in, read NOW: the page is shared, and
                -- after the next tab's draw it holds that tab's rows
                g.colours[#g.colours + 1] = { hex = hex3(w.__rgba), alpha = w.__rgba[4] or 1,
                    kind = ((w.__rgba[4] or 1) < 1) and "texa" or "tex", ctx = ctx, text = "", w = w,
                    row = ((ctx == "-" or ctx == "control") and (hex3(w.__rgba) == hex3(NS.T.coral) or hex3(w.__rgba) == hex3(NS.T.blue))) and rowText(w) or "" }
            end
        end
    end
    -- 1.10.4 L14 (ruling 14.5): every rate row as a player sees it - its
    -- height on the page, its id, whether it draws a bar, and whether
    -- anything in it (its figure or its bar's marker) is gold. The group a
    -- player reads is decided in specsim.py from the row's height under the
    -- tab's own headers and folds, never from the row's own label.
    g.xrows = {}
    do
        local goldHex = hex3(NS.T.gold)
        local frames, byFrame, barOwner = {}, {}, {}
        for _, w in ipairs(S.widgets) do
            local hr = rawget(w, "hindsightRate")
            -- a pooled row keeps hindsightRate when it is reused for another
            -- kind of row (a sequence row, another tab's): it is a rate row
            -- only when its first cell names that spell
            local cell0 = rawget(w, "cells") and w.cells[1]
            local lab0 = cell0 and plain(cell0.__text) or ""
            if type(hr) == "table" and visible(w) and lab0 ~= "" and lab0:find(SN(hr.id) or "\0", 1, true) == 1 then
                local cell = cell0
                local x = { y = -(w.__y or 0), id = hr.id, group = tostring(hr.group), bar = 0, gold = 0,
                            label = cell and plain(cell.__text) or "" }
                local hb = rawget(w, "hindsightBar")
                -- a pooled row keeps a stale hindsightBar from an earlier
                -- draw: the bar is this row's only when it sits on it
                if type(hb) == "table" and visible(hb) and math.abs((hb.__y or 1e9) - (w.__y or 0)) <= 12 then
                    x.bar = 1; barOwner[hb] = x
                end
                frames[#frames + 1] = w; byFrame[w] = x
            end
        end
        local function rowOf(w)
            local o = w
            while o do
                if byFrame[o] then return byFrame[o] end
                if barOwner[o] then return barOwner[o] end
                o = o.__parent
            end
        end
        for _, c in ipairs(g.colours) do
            if c.hex == goldHex then
                local x = rowOf(c.w)
                if x then x.gold = 1 end
            end
        end
        for _, w in ipairs(frames) do g.xrows[#g.xrows + 1] = byFrame[w] end
        table.sort(g.xrows, function(a, b)
            if a.y ~= b.y then return a.y < b.y end
            return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
        end)
    end
    g.nsleads = {}
    for area, l in pairs(NS.leads or {}) do g.nsleads[#g.nsleads + 1] = { area = area, template = l.template, text = plain(l.text) } end
    table.sort(g.nsleads, function(a, b) return tostring(a.area) < tostring(b.area) end)
    return g
end
local function draw(tab)
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if NS.InvalidateDiff then NS.InvalidateDiff("specsim") end
    NS.activeTab = tab
    local ok, err = pcall(NS.RefreshInner)
    if not ok then note("draw " .. tab, err) end
    harvest("draw " .. tab)
    local hs, strs = {}, {}
    for _, h in ipairs(HDR) do
        if h.__shown and h.__y and h.text and h.text.__text ~= "" then
            hs[#hs + 1] = { text = plain(h.text.__text), y = -h.__y, w = h }
        end
    end
    -- THE DEEP DIVE CLEANUP (owner's brief, Dec 26): a Deep dive page draws
    -- its lines straight on the page (UI.DD, tagged hindsightDD), not in row
    -- frames. Each line is read as a row of its own, at its height; a
    -- section's number, question, chip and "?" are one row, its header.
    local ddv, ddSecRow = {}, {}
    local dd0 = NS.UI and NS.UI.ddDrawn
    if dd0 and dd0.tab == tab then
        for _, sec in ipairs(dd0.sections or {}) do
            local key = { __y = sec.y, __shown = true, ddRow = true }
            ddSecRow[#ddSecRow + 1] = { y = sec.y, key = key }
            hs[#hs + 1] = { text = plain(sec.question), y = -sec.y, w = key }
        end
    end
    local function ddRowOf(w)
        local own = rawget(w, "hindsightDD") and w or (w.__parent and rawget(w.__parent, "hindsightDD") and w.__parent)
        if not own then return nil end
        local yy = own.__y or 0
        for _, s in ipairs(ddSecRow) do
            if math.abs(yy - s.y) <= 3 then return s.key end
        end
        local k = math.floor(yy + 0.5)
        if not ddv[k] then ddv[k] = { __y = k, __shown = true, ddRow = true } end
        return ddv[k]
    end
    table.sort(hs, function(a, b) return a.y < b.y end)
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            local par = w.__parent
            local vis = true
            while par do if par.__shown == false then vis = false break end par = par.__parent end
            if vis then
                local pp = ddRowOf(w) or w.__parent or w
                strs[#strs + 1] = { w = w, text = plain(w.__text), raw = w.__text, par = pp,
                                    py = pp.__y and -pp.__y or nil }
            end
        end
    end
    -- rows, as drawn now (pooled rows move on the next tab's draw)
    local rows, order = {}, {}
    for _, s in ipairs(strs) do
        if not rows[s.par] then
            local isHeader = false
            for _, h in ipairs(hs) do if h.w == s.par then isHeader = true end end
            local cells = {}
            if rawget(s.par, "cells") then
                for _, c in ipairs(s.par.cells) do if c.__shown and c.__text ~= "" then cells[#cells + 1] = plain(c.__text) end end
            end
            local sec = "-"
            for _, h in ipairs(hs) do if s.py and h.y <= s.py then sec = h.text end end
            -- 1.10.4, ruling 14.21: the opener card's widgets carry
            -- hindsightOpener (A); L14(d) exempts exactly those
            -- ruling 14.22: and exactly the two identity notices A tags
            -- hindsightIdentity ("could not be reconciled", "Possible identity difference")
            local op, x = false, s.par
            while x do if rawget(x, "hindsightOpener") or rawget(x, "hindsightIdentity") then op = true break end x = x.__parent end
            -- task 10c (owner, Dec 20, 2026): Deep dive's Overview opens with
            -- the coach's own fix card (content.deepCoach), as Focus does.
            -- Its rows are the section COACH CARD: specsim.py checks them
            -- against the coach's item (overview.coach_card), word for word
            local cc = NS.UI and NS.UI.content and NS.UI.content.deepCoach
            x = s.par
            while cc and x do if x == cc then sec = "COACH CARD" break end x = x.__parent end
            -- a Deep dive line (the cleanup) is kind "dd"; its section's title row "header"
            rows[s.par] = { y = s.py or -1, sec = sec, texts = {}, cells = cells, opener = op,
                            kind = (#cells > 0 and "cells") or (rawget(s.par, "left") and "row") or (isHeader and "header")
                                or (rawget(s.par, "ddRow") and "dd") or "frame" }
            order[#order + 1] = s.par
        end
        local r = rows[s.par]
        r.texts[#r.texts + 1] = s.text
    end
    local rowList = {}
    for _, par in ipairs(order) do rowList[#rowList + 1] = rows[par] end
    local focus
    for _, w in ipairs(S.widgets) do
        if w.hindsightFocus and w.__shown and w.title then focus = plain(w.title.__text) end
    end
    return hs, strs, rowList, focus, gather(tab)
end
local DRAWN = {}
for pass = 1, 2 do
    for _, tab in ipairs(TABS) do
        local hs, strs, rows, focus, g = draw(tab)
        DRAWN[tab] = { hs = hs, strs = strs, rows = rows, focus = focus, g = g }
        -- the Deep dive cleanup: the page's sections, folds and top line
        local dd = NS.UI and NS.UI.ddDrawn
        if dd and dd.tab == tab then
            DRAWN[tab].dd = dd
            if tab == "EXECUTION" then DRAWN[tab].execLead = NS.UI.execDrawn and NS.UI.execDrawn.lead end
        end
        if tab == "OVERVIEW" then
            -- task 10c: the coach card, read before the next tab hides it
            local cc = NS.UI.content and NS.UI.content.deepCoach
            local shown = cc ~= nil
            local x = cc
            while x do if x.__shown == false then shown = false break end x = x.__parent end
            if shown then
                DRAWN.OVERVIEW.coach = { y = -(cc.__y or 0), h = cc.__h or 0,
                    labelhex = tostring(cc.label.__text):lower():match("|cff(%x%x%x%x%x%x)") or "-",
                    label = plain(cc.label.__text), title = plain(cc.title.__text),
                    proof = cc.proof.__shown and plain(cc.proof.__text) or "",
                    button = cc.button and cc.button.__shown or false,
                    link = (cc.button and cc.button.__shown and cc.link) and plain(cc.link.__text) or "" }
            end
            local okC, items = pcall(NS.Coach)
            DRAWN.OVERVIEW.coachHead = okC and type(items) == "table" and items[1] or nil
        end
    end
end
local function alltext(tab)
    local t = {}
    for _, s in ipairs(DRAWN[tab].strs) do t[#t + 1] = s.text end
    return table.concat(t, "\n")
end
for _, tab in ipairs(TABS) do
    D("drawn", tab, #DRAWN[tab].strs)
    for _, s in ipairs(DRAWN[tab].strs) do realPrint("T " .. tab .. " " .. (s.text:gsub("\n", " / "))) end
end

-- ---- 1.10.3 facts (ruling 9.1): G lines, read by specsim.py ----------------
--   G <tab> lead <y> <template> <labelhex> || <sentence> || <basis>
--   G <tab> bar <you> <lo> <typical> <hi> <outside> <markhex> <inlead>
--   G <tab> fold <key> <count> <open> <y> || <title> || <detail>
--   G <tab> legends <n>
--   G <tab> colour <hex> <kind> <ctx> || <text>     (one per distinct triple)
--   G <tab> nslead <area> <template> || <text>
-- `landed` says whether the tab's own file calls B's lead card yet: a check
-- on a tab that has not is reported "awaiting A/B", never passed.
local function oneline(x) return (tostring(x or ""):gsub("\n", " / ")) end
local LANDED_FILE = { OVERVIEW = "UI_Overview.lua", BUILD = "UI_Build.lua", EXECUTION = "UI_Execution.lua",
                      SURVIVAL = "UI_Survival.lua", SETTINGS = "UI_Settings.lua" }
local function srcHas(file, pat)
    local fh = io.open("Hindsight/" .. file)
    if not fh then return false end
    local src = fh:read("*a"); fh:close()
    return src:find(pat, 1, true) ~= nil
end
local function emitG(tab, g, prefix)
    prefix = prefix or "G"
    for _, l in ipairs(g.leads) do
        local lab = tostring(l.label):lower():match("|cff(%x%x%x%x%x%x)") or "-"
        realPrint(("%s %s lead %d %d %s %s || %s || %s"):format(prefix, tab, math.floor(l.y), math.floor(l.h), tostring(l.template or "-"), lab,
            oneline(l.sentence), oneline(l.basis)))
    end
    for _, b in ipairs(g.bars) do
        realPrint(("%s %s bar %s %s %s %s %s %s %s"):format(prefix, tab, tostring(b.you), tostring(b.lo), tostring(b.typical),
            tostring(b.hi), b.outside and 1 or 0, tostring(b.mark or "-"), b.lead and 1 or 0))
    end
    for _, f in ipairs(g.folds) do
        -- a count in words (Talents' tree fold, "· the whole tree"; owner,
        -- Dec 27) is no number: written nil, its words are in the title
        realPrint(("%s %s fold %s %s %s %d || %s || %s"):format(prefix, tab, tostring(f.key), tostring(tonumber(f.count)),
            f.open and 1 or 0, math.floor(f.y), oneline(f.title), oneline(f.detail)))
    end
    realPrint(("%s %s legends %d"):format(prefix, tab, g.legends))
    for _, x in ipairs(g.xrows or {}) do
        realPrint(("%s %s xrow %d %s %s %d %d || %s"):format(prefix, tab, math.floor(x.y), tostring(x.id), x.group,
            x.bar, x.gold, oneline(x.label)))
    end
    do
        local seen = {}
        for _, c in ipairs(g.colours) do
            local k = c.hex .. c.kind .. c.ctx .. c.text
            if not seen[k] then
                seen[k] = true
                local ctxRow = c.row or ""
                realPrint(("%s %s colour %s %s %s || %s || %s"):format(prefix, tab, c.hex, c.kind, c.ctx, oneline(c.text):sub(1, 120), ctxRow:sub(1, 120)))
            end
        end
        if prefix == "G" then
            for _, l in ipairs(g.nsleads) do
                realPrint(("G %s nslead %s %s || %s"):format(tab, tostring(l.area), tostring(l.template), oneline(l.text)))
            end
        end
    end
end
for _, tab in ipairs(TABS) do
    -- CHANGED (the Deep dive cleanup, Dec 26): no tab draws a lead card;
    -- a tab has landed when its file draws Deep dive's sections (UI.DD)
    realPrint(("G %s landed %s"):format(tab, srcHas(LANDED_FILE[tab], "DD.Begin(") and "yes" or "no"))
    emitG(tab, DRAWN[tab].g)
    --   G <tab> ddsec <n> <y> <answerY> || <question> || <answer> || <chip>
    --   G <tab> ddtop || <text>
    local dd = DRAWN[tab].dd
    if dd then
        for _, sec in ipairs(dd.sections or {}) do
            realPrint(("G %s ddsec %d %d %d || %s || %s || %s"):format(tab, sec.n or 0, math.floor(-(sec.y or 0)),
                math.floor(-(sec.answerY or sec.y or 0)), oneline(plain(sec.question)), oneline(plain(sec.answer or "")),
                oneline(plain(sec.chip or ""))))
        end
        if dd.top then realPrint(("G %s ddtop || %s"):format(tab, oneline(plain(dd.top.text)))) end
    end
end
--   G EXECUTION ddlead <template> || <text> || <basis>   (a pull not compared)
do
    local l = DRAWN.EXECUTION.execLead
    if l then
        realPrint(("G EXECUTION ddlead %s || %s || %s"):format(tostring(l.template or "-"), oneline(plain(l.text or "")),
            oneline(plain(l.basis or ""))))
    end
    local okR, rd = pcall(NS.RotationDiff)
    realPrint("G EXECUTION role " .. tostring(okR and type(rd) == "table" and rd.role or "-"))
    -- follow-up 2 (Dec 26): Focus's casting chip, as Focus draws it (its
    -- blocks are NS.CoachBoard's, the screen chooses nothing)
    --   G EXECUTION focuschip || <chip>
    local okB, bd = pcall(NS.CoachBoard)
    if okB and type(bd) == "table" and type(bd.blocks) == "table" then
        local cb = bd.blocks[(bd.role == "TANK") and 3 or 1]
        realPrint("G EXECUTION focuschip || " .. oneline(plain(cb and cb.chip or "")))
        -- Focus's card 2 (owner, Dec 27): every cooldown of a minute or more
        --   G EXECUTION card2 || <head> || <tone> || <chip> || <rows in all> || <shown> || <sentence>
        --   G EXECUTION card2row || <n> || <id> || <name> || <kind> || <cooldown s or -> || <from> || <status>
        local c2 = bd.blocks[2]
        if type(c2) == "table" then
            local sent = (NS.CoachRichText and c2.why and NS.CoachRichText(c2.why)) or ""
            if c2.line and NS.CoachRichText then sent = (sent ~= "" and (sent .. " ") or "") .. NS.CoachRichText(c2.line) end
            realPrint(("G EXECUTION card2 || %s || %s || %s || %s || %d || %s"):format(oneline(plain(c2.head or "")),
                tostring(c2.tone), oneline(plain(c2.chip or "")), tostring(c2.all or 0), #(c2.rows or {}), oneline(plain(sent))))
            for i, r in ipairs(c2.rows or {}) do
                realPrint(("G EXECUTION card2row || %d || %s || %s || %s || %s || %s || %s"):format(i, tostring(r.id),
                    oneline(plain(tostring(r.name))), tostring(r.cat), r.cd and string.format("%.0f", r.cd) or "-",
                    tostring(r.cdFrom or "-"), oneline(plain(r.text or ""))))
            end
        end
    end
    -- the owner's review of cd1916b: what "Not compared, and why" leaves
    -- out because the player can't press it (fires by itself, logged with
    -- another cast)
    --   G EXECUTION ncleft || <name> || <tag>
    local ddX = DRAWN.EXECUTION and DRAWN.EXECUTION.dd
    for _, it in ipairs(ddX and ddX.ncLeftOut or {}) do
        realPrint("G EXECUTION ncleft || " .. oneline(plain(tostring(it.name))) .. " || " .. oneline(plain(tostring(it.tag))))
    end
    -- REMOVED (cleanup 2): "G OVERVIEW arealine" printed NS.Areas, which
    -- went with BY AREA.
end
realPrint("G OVERVIEW execsummary " .. (srcHas("UI_Overview.lua", "ExecutionSummary") and "yes" or "no"))
-- task 10c: the coach card Deep dive's Overview opens with, as drawn
--   G OVERVIEW coachcard <y> <h> <labelhex> <button> || <label> || <title> || <proof> || <link>
--   G OVERVIEW coachhead <rung> <tab> <fixed> <compared> || <title> || <proof>
do
    local c = DRAWN.OVERVIEW.coach
    if c then
        realPrint(("G OVERVIEW coachcard %d %d %s %s || %s || %s || %s || %s"):format(math.floor(c.y), math.floor(c.h),
            c.labelhex, c.button and "1" or "0", oneline(c.label), oneline(c.title), oneline(c.proof), oneline(c.link)))
    end
    local head = DRAWN.OVERVIEW.coachHead
    if head then
        realPrint(("G OVERVIEW coachhead %s %s %s %s || %s || %s"):format(tostring(head.rung), tostring(head.tab),
            head.fixed and "1" or "0", head.compared and "1" or "0", oneline(plain(head.title)), oneline(plain(head.proof or ""))))
    end
end
-- B8 (zero-length pulls): landed when EndPull's file carries B's marker
realPrint("G OVERVIEW probe pullsave " .. (srcHas("MM_Core.lua", "[B 1.10.3]") and "yes" or "no"))
-- the palette, for the colour rules (Theme's own tokens)
do
    local t = {}
    for _, k in ipairs({ "gold", "blue", "coral", "violet", "success", "kill", "voidblue", "warning", "danger", "attention" }) do
        local h = hex3(NS.T[k]); if h then t[#t + 1] = k .. "=" .. h end
    end
    D("palette", table.concat(t, ","))
end
-- the one summary (A's NS.ExecutionSummary), as the addon gives it
do
    local ok, sm = pcall(function() return NS.ExecutionSummary and NS.ExecutionSummary() end)
    if ok and type(sm) == "table" then
        D("execsum", tostring(sm.state), tostring(sm.lead and sm.lead.template or "-"), tostring(sm.lead and sm.lead.rowId or "-"),
          tostring(sm.below), tostring(sm.above), tostring(sm.inside), tostring(sm.compared),
          string.format("%.3f", tonumber(sm.window) or -1), tostring(sm.windowKind))
        realPrint("G EXECUTION sumtext || " .. oneline(sm.lead and sm.lead.text or "") .. " || " .. oneline(sm.lead and sm.lead.basis or sm.basis or ""))
    else
        D("execsum", "none")
    end
end

-- the rows each tab draws with every fold open: a row inside a closed fold
-- is still drawn, one click away (the accounting reads both draws)
OPENROWS = {}
-- ---- L6: every fold opened, every tab drawn again --------------------------
-- The same rows must be there; each fold's count must equal the rows it
-- holds when opened; no caveat or "I don't know" line sits inside a fold.
-- (Fold state lives in HindsightCharDB.folds; restored after.)
do
    local keys, seenK = {}, {}
    for _, tab in ipairs(TABS) do
        for _, f in ipairs(DRAWN[tab].g.folds) do
            if f.key and not seenK[f.key] then seenK[f.key] = true; keys[#keys + 1] = f.key end
        end
    end
    if #keys > 0 and NS.T.SetFold then
        local saved = {}
        local db = HindsightCharDB and HindsightCharDB.folds
        for _, k in ipairs(keys) do saved[k] = db and db[k] end
        for _, k in ipairs(keys) do NS.T.SetFold(k, true) end
        for _, tab in ipairs(TABS) do
            local _, _, rows, _, g = draw(tab)
            OPENROWS[tab] = rows
            emitG(tab, g, "GO")
            for _, r in ipairs(rows) do
                realPrint(("WO %s %s %d %s || %s || %s"):format(tab, r.kind, math.floor(r.y), r.sec,
                    (table.concat(r.texts, " | "):gsub("\n", " / ")), (table.concat(r.cells, " | "):gsub("\n", " / "))))
            end
        end
        for _, k in ipairs(keys) do HindsightCharDB.folds[k] = saved[k] end
        for _, tab in ipairs(TABS) do draw(tab) end
    end
end

-- ---- all tabs -----------------------------------------------------------
if #errs == 0 then R("all.no_lua_error", "PASS", "") else
    for _, e in ipairs(errs) do R("all.no_lua_error", "FAIL", e) end
end
-- Rewritten after release 1, task 6: the rail is four rows (Quick Wins
-- covers EXECUTION and BUILD) with a sub-row for each of those two, so it
-- draws six buttons, not five. What the check protects is unchanged:
-- every one of the five tabs can be reached from the rail.
do
    local n, reach = 0, {}
    for _, w in ipairs(S.widgets) do
        -- task 10c: a lit row is a rounded card now, not an underline; every
        -- rail button still says which tabs it covers
        if rawget(w, "covers") and rawget(w, "txt") then n = n + 1 end
    end
    for k, b in pairs((NS.UI and NS.UI.tabButtons) or {}) do
        local key = tostring(k):match("^%a+:(.+)$")
        if key and rawget(b, "txt") then reach[key] = true end
    end
    local missing = {}
    for _, t in ipairs(TABS) do if not reach[t] then missing[#missing + 1] = t end end
    local rows = #((NS.UI and NS.UI.RAIL) or {})
    local subs = 0
    for _, r in ipairs((NS.UI and NS.UI.RAIL) or {}) do subs = subs + #(r.subs or {}) end
    R("all.five_tabs", (#missing == 0 and n == rows + subs) and "PASS" or "FAIL",
        string.format("%d tab buttons for %d rows and %d sub-rows%s", n, rows, subs,
            #missing > 0 and ("; not reachable: " .. table.concat(missing, ", ")) or ""))
end
do
    local FLOOR = { OVERVIEW = 10, BUILD = 10, EXECUTION = 20, SURVIVAL = 10, SETTINGS = 20 }
    for _, tab in ipairs(TABS) do
        local n = #DRAWN[tab].strs
        R("all.draws." .. tab, n >= FLOOR[tab] and "PASS" or "FAIL", n .. " strings")
    end
end

-- Banned words. House rule 2 ("wrong", "bad", "fix") and the grade words
-- (rule 1) apply to every drawn string. Ruling 002's "may not say" list
-- governs the lines it was written for - P0a's "before the mechanic" rows
-- (under WHEN IT SLIPPED, "before BigWigs'") - and X1's list governs the
-- gap row; each list is applied to its own surface. Applied to every
-- string, 002's "missed" would forbid the header the judge approved
-- (PX9: REFERENCE CHOICES YOU MISSED) and "up" every "pick up".
local HOUSE2 = { "wrong", "bad", "fix", "fixes", "fixed" }
local GRADE = { "score", "scores", "rank", "ranked", "ranking", "percentile", "percentiles", "grade", "graded" }
local R002 = { "in time", "missed", "late", "up", "active", "should" }
local X1 = { "damage", "dps", "healing", "worth", "lost", "wasted", "fix", "should", "dead" }
local function words(s)
    local t = {}
    for w in s:lower():gmatch("[%a']+") do t[w] = true end
    return t
end
local function hasPhrase(s, ph)
    s = " " .. s:lower():gsub("[^%a%d%%/]+", " ") .. " "
    return s:find(" " .. ph .. " ", 1, true) ~= nil
end
local bannedHits = {}
for _, tab in ipairs(TABS) do
    for _, s in ipairs(DRAWN[tab].strs) do
        local w = words(s.text)
        -- the Deep dive cleanup (owner's brief, Dec 26, word for word): Stay
        -- Alive's top line "those are yours to fix" and its chip "3 to fix"
        -- and the drawing's fold summary, "... Not where your fix is."
        if s.text:match("^%d+ to fix$") or s.text:find("before the pull was lost: those are yours to fix.", 1, true)
           or s.text:find("before the pull was lost: that one is yours to fix.", 1, true)
           or s.text:find("%. Not where your fix is%.$") then
            local rest = s.text:gsub("^%d+ to fix$", ""):gsub("those are yours to fix%.", ""):gsub("that one is yours to fix%.", "")
                :gsub("%. Not where your fix is%.$", ".")
            w = words(rest)
        end
        for _, b in ipairs(HOUSE2) do if w[b] then bannedHits[#bannedHits + 1] = tab .. ': "' .. b .. '" in "' .. s.text:sub(1, 90) .. '"' end end
        for _, b in ipairs(GRADE) do if w[b] then bannedHits[#bannedHits + 1] = tab .. ': "' .. b .. '" in "' .. s.text:sub(1, 90) .. '"' end end
        if s.text:find("/100", 1, true) then bannedHits[#bannedHits + 1] = tab .. ': "/100" in "' .. s.text:sub(1, 90) .. '"' end
        -- a percentage "match" reads as a grade of the player's build (judge
        -- 1.10.2 section 3d, item 9): say it as a count
        if s.text:lower():find("%%%s*match") then bannedHits[#bannedHits + 1] = tab .. ': "% match" in "' .. s.text:sub(1, 90) .. '"' end
        -- a lone grade letter as a verdict ("Grade: B", "B+", "S tier")
        if s.text:match("^%s*[SABCDF][%+%-]?%s*$") or s.text:lower():find("tier", 1, true) then
            bannedHits[#bannedHits + 1] = tab .. ': grade letter "' .. s.text:sub(1, 40) .. '"'
        end
        if s.text:find("before BigWigs", 1, true) then
            for _, b in ipairs(R002) do if hasPhrase(s.text, b) then bannedHits[#bannedHits + 1] = tab .. ": ruling 002 '" .. b .. "' in a P0a row" end end
            if s.text:find("%d%%") then bannedHits[#bannedHits + 1] = tab .. ": ruling 002 percentage in a P0a row" end
        end
    end
end
-- X1's list on the gap rows: the rows that print a gap figure (under
-- CASTING GAPS, or CASTING PATTERN for a healer) and the note directly
-- under "Time in gaps over 2s".
local gapRowText = {}
do
    local rows = DRAWN.EXECUTION.rows
    local gy
    for _, r in ipairs(rows) do
        if table.concat(r.texts, " "):find("Time in gaps over 2s", 1, true) then gy = r.y end
    end
    for _, r in ipairs(rows) do
        local t = table.concat(r.texts, " | ")
        local isGap = t:find("Time in gaps over", 1, true) or t:find("Typical gap between casts", 1, true)
            or t:find("Gaps over 2s in", 1, true)
        local isNote = gy and r.y > gy and r.y - gy <= 40 and (t:find("I don't know", 1, true) or t:find("Too few logs", 1, true))
        if isGap or isNote then
            gapRowText[#gapRowText + 1] = t
            for _, b in ipairs(X1) do if hasPhrase(t, b) then bannedHits[#bannedHits + 1] = "EXECUTION: X1 '" .. b .. "' on the gap row: " .. t:sub(1, 80) end end
            if t:find("%d%%") then bannedHits[#bannedHits + 1] = "EXECUTION: X1 percentage on the gap row: " .. t:sub(1, 80) end
        end
    end
end
if #bannedHits == 0 then R("all.banned_words", "PASS", "house rule 2, grade words, ruling 002 (P0a rows), X1 (gap row)")
else for _, h in ipairs(bannedHits) do R("all.banned_words", "FAIL", h) end end

-- Verdict colour: S2 (no reference -> no amber/green on the gap rows) and
-- none on TREND. Colours are read from the drawn text's escape codes.
local function hexOf(c) return c and string.format("%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5)) end
local VERDICT = {}
for _, k in ipairs({ "success", "attention", "warning", "danger" }) do
    local h = hexOf(NS.T[k]); if h then VERDICT[h] = k end
end
local function verdictIn(raw)
    for hex in tostring(raw):lower():gmatch("|cff(%x%x%x%x%x%x)") do if VERDICT[hex] then return VERDICT[hex] end end
    if type(raw) == "table" then return nil end
end
do
    local bad = {}
    local d = NS.RotationDiff and select(1, NS.RotationDiff())
    local hasRef = type(d) == "table" and type(d.gapRef) == "table" and d.gapRef.p50 ~= nil
    if not hasRef then
        for _, s in ipairs(DRAWN.EXECUTION.strs) do
            for _, g in ipairs(gapRowText) do
                if g:find(s.text, 1, true) then
                    local v = verdictIn(s.raw)
                    local tc = s.w.__textColor
                    if v then bad[#bad + 1] = v .. " on gap row: " .. g:sub(1, 60) end
                end
            end
        end
    end
    for _, s in ipairs(DRAWN.SURVIVAL.strs) do
        if s.text:find("TREND", 1, true) or s.text:find("the %d+ before") then
            local v = verdictIn(s.raw)
            if v then bad[#bad + 1] = v .. " on TREND: " .. s.text:sub(1, 60) end
        end
    end
    R("all.no_verdict_colour", #bad == 0 and "PASS" or "FAIL", #bad == 0 and "S2 gap rows and TREND" or bad[1])
end

-- ---- rows, for rule 3 (specsim.py reads them) ------------------------------
-- A row is the frame the strings sit on (a pooled row, a card, a tile).
-- Each is printed with its strings in order, its y and its section, so
-- the rule-3 check reads the row's structure, not the page as one text.
for _, tab in ipairs(TABS) do
    for _, r in ipairs(DRAWN[tab].rows) do
        realPrint(("W %s %s %d %s || %s || %s"):format(tab, r.kind, math.floor(r.y), r.sec,
            (table.concat(r.texts, " | "):gsub("\n", " / ")), (table.concat(r.cells, " | "):gsub("\n", " / "))))
        if r.opener then
            realPrint(("G %s opener %d || %s"):format(tab, math.floor(r.y), (table.concat(r.texts, " | "):gsub("\n", " / "))))
        end
    end
end
-- 1.10.4, rulings 14.21 and 14.22: landed when A's file tags the opener card
-- and the identity notices, and WHEN IT SLIPPED reads the lead (its new
-- header); until then L14(d) is reported awaiting A, never passed
realPrint("G EXECUTION probe l14d " .. ((srcHas("UI_Execution.lua", "hindsightOpener") and srcHas("UI_Execution.lua", "WHEN YOU CAST IT")
    and srcHas("UI_Execution.lua", "hindsightIdentity")) and "yes" or "no"))

-- First screen (harness_firstscreen's rules, its 742 px view), per fixture.
do
    local VIEW = 742
    local function find(hs, prefix)
        for i, h in ipairs(hs) do if h.text:sub(1, #prefix) == prefix then return i, h end end
    end
    -- CHANGED 1.10.3 (ruling 009 section 9.2, A4; WORKING_RULES section 3):
    -- the chair chose option A, so 1.10.2's Execution order (WHEN IT
    -- SLIPPED, THE EVIDENCE, then the gap or healer section above 742 px)
    -- is replaced by the ruling's first screen: the lead card whole, and
    -- the below and above groups' headers with at least their first rows.
    -- The gap panel and "Healing done" come after the five folds (A4).
    -- If they do not fit the ruling says stop and report; nothing shrinks.
    local hs = DRAWN.EXECUTION.hs
    local seq = {}
    for _, h in ipairs(hs) do seq[#seq + 1] = h.text end
    local bad = {}
    -- CHANGED (the Deep dive cleanup, Dec 26): "The main answer fits on the
    -- first screen without scrolling." No lead card on any tab; each Deep
    -- dive page's first section, its title and its answer, ends inside the
    -- view (Stay Alive's top line too), as harness_firstscreen checks
    local leads = DRAWN.EXECUTION.g.leads
    if #leads ~= 0 then bad[#bad + 1] = ("Execution draws %d lead cards"):format(#leads) end
    for _, tab in ipairs({ "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL" }) do
        local dd = DRAWN[tab].dd
        local s1 = dd and dd.sections and dd.sections[1]
        if tab == "BUILD" and #fx.talents == 0 then
            -- (owner, Dec 29) a pull with no saved talents (set B: a cached
            -- top-player log holds none) has no Build page to draw; every
            -- pull with talents is still checked
        elseif not s1 then
            bad[#bad + 1] = tab .. " draws no Deep dive section"
        elseif not s1.answerY or -s1.answerY + 20 > VIEW then
            bad[#bad + 1] = ("%s: the first answer ends at %s px"):format(tab, s1.answerY and tostring(-s1.answerY + 20) or "nowhere")
        end
    end
    local function groupFits(prefix)
        local hy, first
        for _, r in ipairs(DRAWN.EXECUTION.rows) do
            local t = r.texts[1] or ""
            if t:sub(1, #prefix) == prefix then hy = r.y end
        end
        if not hy then return end
        local n = 0
        for _, r in ipairs(DRAWN.EXECUTION.rows) do
            local t = table.concat(r.texts, " | ")
            if t:sub(1, #prefix) == prefix then n = tonumber(t:match("· (%d+)")) or 0 end
        end
        for _, r in ipairs(DRAWN.EXECUTION.rows) do
            if r.y > hy and (not first or r.y < first) and r.kind == "cells" then first = r.y end
        end
        if hy + 24 > VIEW then bad[#bad + 1] = ("%s header ends at %d px"):format(prefix, hy + 24) end
        if n > 0 and (not first or first + 24 > VIEW) then
            bad[#bad + 1] = ("%s: its first row ends at %s px"):format(prefix, first and tostring(first + 24) or "nowhere")
        end
    end
    -- RETIRED (the Deep dive cleanup, Dec 26): the below and above group
    -- headers with their first rows on the first screen. The brief puts the
    -- cooldown timeline first, the below rows under section 2 with no header,
    -- and folds "Above their range"; its rule is the one checked above, the
    -- main answer on the first screen
    local _ = groupFits
    local _, wh = find(DRAWN.SURVIVAL.hs, "WHAT HIT YOU")
    if wh and wh.y + 26 > VIEW then bad[#bad + 1] = "WHAT HIT YOU header at " .. (wh.y + 26) end
    local bh = DRAWN.BUILD.hs
    local _, tt = find(bh, "TALENT TREE")
    local _, rc = find(bh, "REFERENCE CHOICES YOU MISSED")
    if tt and rc and rc.y > tt.y then bad[#bad + 1] = "REFERENCE CHOICES YOU MISSED below TALENT TREE" end
    local ov = alltext("OVERVIEW")
    local seeWhy = ov:find("see why", 1, true) or ov:find("See why", 1, true)
    if DRAWN.OVERVIEW.focus and not seeWhy then bad[#bad + 1] = "Overview focus card has no way in" end
    -- task 10c: the coach card is whole on the first screen, and its way in
    -- is its button, "Open Stay Alive", "Open Casting" or "Open Talents",
    -- unless the fix is done or on track (green: no button)
    local cc, head = DRAWN.OVERVIEW.coach, DRAWN.OVERVIEW.coachHead
    if cc and head then
        local green = head.fixed or (head.rung == 7 and head.compared)
        local want = ({ SURVIVAL = "Open Stay Alive", EXECUTION = "Open Casting", BUILD = "Open Talents" })[head.tab]
        if cc.y + cc.h > VIEW then bad[#bad + 1] = ("the coach card ends at %d px"):format(cc.y + cc.h) end
        -- an item with no tab (rung 7: nothing stands out) has no way in
        if not green and want and not (cc.button and cc.link == want) then
            bad[#bad + 1] = ("the coach card's way in is %q, want %q"):format(cc.button and cc.link or "none", want)
        elseif (green or not want) and cc.button then
            bad[#bad + 1] = "a coach card with nowhere to send you draws a button"
        end
    end
    R("all.first_screen", #bad == 0 and "PASS" or "FAIL", #bad == 0 and ("Execution headers " .. table.concat(seq, " > ")) or table.concat(bad, "; "))
end

-- ---- Overview ------------------------------------------------------------
do
    local pri = NS.Priorities and NS.Priorities() or {}
    local want
    for _, fd in ipairs(pri) do
        local low = fd.kind == "correlated" and (fd.conf == "low" or fd.conf == "sparse")
        if not low then want = fd break end
    end
    local title = DRAWN.OVERVIEW.focus
    local card = title
    -- CHANGED task 10c (owner, Dec 20, 2026): Deep dive's Overview opens
    -- with the coach's fix card, as Focus does: one coach, one answer. So
    -- the lead is NS.Coach()'s first item, its title word for word; with
    -- no item (a first run) no card is drawn. The two older checks below
    -- stand for a build that still draws a lead card instead.
    local cc, head = DRAWN.OVERVIEW.coach, DRAWN.OVERVIEW.coachHead
    if cc or head then
        -- CHANGED (the Deep dive cleanup, Dec 26): "No Short version box on
        -- any Deep dive page. Focus is the short version." Deep dive draws
        -- no coach card; the coach's card is Focus's (the SUMMARY lines,
        -- read in coach mode)
        local ok = cc == nil
        R("overview.lead", ok and "PASS" or "FAIL", ("Deep dive draws no coach card; the coach's first item: %q; the card: %q"):format(
            head and plain(head.title) or "none", cc and cc.title or "none"))
        card, title = cc and cc.title, cc and cc.title
        want = nil
    end
    -- CHANGED 1.10.3 (ruling 009 section 1.3, L11): the Overview's lead is
    -- one tab's lead card, verbatim, chosen by NS.Priorities. Where B's lead
    -- card is drawn, the check is that: the first finding that may lead
    -- names the tab, and the Overview's sentence is that tab's. Without a
    -- lead card (1.10.2), the focus-card check below stands unchanged.
    local ovLead = DRAWN.OVERVIEW.g.leads[1]
    if cc or head then
        -- read above (task 10c)
    elseif ovLead then
        local tabOf = { BUILD = "BUILD", EXECUTION = "EXECUTION", SURVIVAL = "SURVIVAL" }
        local tab = want and tabOf[tostring(want.area or ""):upper()]
        local tl = tab and DRAWN[tab].g.leads[1]
        if not want then
            R("overview.lead", "INFO", "no finding may lead; the card reads: " .. ovLead.sentence:sub(1, 80))
        else
            local ok = tl ~= nil and tl.sentence == ovLead.sentence
            R("overview.lead", ok and "PASS" or "FAIL", ("first of Priorities that may lead: %s (%q); Overview: %q; that tab's lead: %q"):format(
                tostring(want.area), plain(want.title), ovLead.sentence:sub(1, 80), tl and tl.sentence:sub(1, 80) or "none"))
        end
        title = nil
    elseif not want then
        R("overview.lead", (not card) and "PASS" or "FAIL", "no finding may lead: " .. tostring(title))
    else
        local ok = title ~= nil and plain(want.title) ~= "" and title:find(plain(want.title), 1, true) ~= nil
        R("overview.lead", ok and "PASS" or "FAIL", ("first of Priorities that may lead: %q; card: %q"):format(plain(want.title), tostring(title)))
    end
    title = (cc and cc.title) or DRAWN.OVERVIEW.focus
    local leadLow = card and pri[1] and pri[1].kind == "correlated" and (pri[1].conf == "low" or pri[1].conf == "sparse")
        and title and title:find(plain(pri[1].title), 1, true)
    R("overview.lead_not_low_correlated", leadLow and "FAIL" or "PASS", leadLow and title or "")
    -- one pull compared: no recurrence phrase anywhere ("on k of your last n")
    local rec = {}
    for _, tab in ipairs(TABS) do
        for _, s in ipairs(DRAWN[tab].strs) do
            local k, n = s.text:lower():match("on (%d+) of your last (%d+)")
            if k then rec[#rec + 1] = tab .. ": " .. s.text:sub(1, 60) end
        end
    end
    R("overview.recurrence_from_3", #rec == 0 and "PASS" or "FAIL", #rec == 0 and "1 compared pull: no recurrence phrase" or rec[1])
end

-- ---- Build ---------------------------------------------------------------
do
    local over = {}
    local prof = NS.HeroProfile and select(1, NS.HeroProfile())
    local cap = type(prof) == "table" and (tonumber(prof.samples) or tonumber(prof.appearances)) or nil
    local all = alltext("BUILD")
    for k, n, unit in all:gmatch("(%d+) of (%d+)( ?%a*)") do
        k, n = tonumber(k), tonumber(n)
        if k > n then over[#over + 1] = k .. " of " .. n end
        -- "N of M talents in this string" (item 9's provenance count) counts
        -- talents, not reference players: the sample cap does not apply
        if cap and n > cap and n ~= tonumber(prof.appearances or -1) and unit ~= " talents" then
            over[#over + 1] = n .. " above the sample " .. cap end
    end
    R("build.node_count_le_sample", #over == 0 and "PASS" or "FAIL", #over == 0 and ("sample " .. tostring(cap)) or over[1])
    local sub, name = NS.CurrentHeroTree()
    local named = fx.hero and all:find(fx.hero, 1, true) ~= nil
    local others = {}
    for id, nm in pairs(TREE.subs) do
        if id ~= fx.sub and all:find("vs %d+ " .. nm:gsub("%p", "%%%0")) then others[#others + 1] = nm end
    end
    if not fx.sub then
        R("build.hero_tree", "INFO", "fixture has no hero tree")
    else
        R("build.hero_tree", (sub == fx.sub and #others == 0) and "PASS" or "FAIL",
            ("fixture %s; client %s; drawn %s%s"):format(tostring(fx.hero), tostring(name),
                named and "names it" or "does not name it", #others > 0 and ("; names " .. others[1]) or ""))
        if not named then R("build.hero_tree_drawn", "INFO", "the tab does not print the hero tree name") end
    end
    local rc, tt
    for _, h in ipairs(DRAWN.BUILD.hs) do
        if h.text:sub(1, 28) == "REFERENCE CHOICES YOU MISSED" then rc = h end
        if h.text:sub(1, 11) == "TALENT TREE" then tt = h end
    end
    if not rc then
        R("build.missed_first_screen", "INFO", "no missed talents on this fixture: no header to place")
    else
        R("build.missed_first_screen", (rc.y + 26 <= 742) and "PASS" or "FAIL", ("header ends at %d px of 742 (stub prediction)"):format(rc.y + 26))
    end
end

-- ---- Execution: facts for specsim.py's recount, and the accounting --------
do
    local d, why = NS.RotationDiff()
    if type(d) ~= "table" then
        D("exec_none", (tostring(why):gsub("%s", "_")))
        R("execution.compared", "INFO", "no comparison: " .. tostring(why))
    else
        local stop = (p.diedAt and p.diedAt < (p.duration or 0)) and p.diedAt or p.duration
        D("mins", string.format("%.6f", stop / 60), "duration", string.format("%.3f", p.duration), "diedAt", tostring(p.diedAt))
        local counts = NS.RateCounts(p)
        local ids = {}
        for id in pairs(counts) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do D("count", id, counts[id]) end
        local prof, key, hero = NS.CastProfile()
        D("hero", hero and hero.mode or "-", tostring(hero and (hero.sub or hero.subTree) or "-"), tostring(key))
        for _, r in ipairs(d.ratesAll or {}) do
            D("rate", r.id, string.format("%.6f", r.mine or 0), string.format("%.6f", r.theirs or 0),
              r.perFight and "perfight" or "rate", r.noRef and "noref" or "ref", r.band or "-")
        end
        -- theirs equals the bucket's own number (AE1): the profile CastProfile chose
        -- printed in id order: Lua 5.4 walks a table in a different order on
        -- every run, and these lines are this file's own, not the addon's
        -- (1.10.3 T7: the second run must be identical under Lua 5.4)
        local function sortedKeys(t)
            local ks = {}
            for k in pairs(t or {}) do ks[#ks + 1] = k end
            table.sort(ks, function(a, b)
                local x, y = tonumber(a), tonumber(b)
                if x and y and x ~= y then return x < y end
                return tostring(a) < tostring(b)
            end)
            return ks
        end
        for _, idStr in ipairs(sortedKeys(prof and prof.cpm)) do D("refcpm", idStr, string.format("%.6f", prof.cpm[idStr])) end
        for _, idStr in ipairs(sortedKeys(prof and prof.cpmDist)) do
            D("refp50", idStr, string.format("%.6f", tonumber(prof.cpmDist[idStr][3]) or -1))
        end
        -- 1.10.4 (ruling 14.16a, reference_rows.py): the profile's own
        -- facts a placed id's change of place is explained by - how many
        -- top players cast each id, and which ids its castLinks claim
        for _, idStr in ipairs(sortedKeys(prof and prof.cpmDist)) do
            D("refn", idStr, tostring(tonumber(prof.cpmDist[idStr][7]) or -1))
        end
        do
            -- a hero bucket's view may not carry castLinks; the spec's
            -- profile (NS.HeroProfile) does, and RotationDiff reads either
            local raw = NS.HeroProfile and select(1, NS.HeroProfile())
            local links = (type(prof) == "table" and prof.castLinks) or (type(raw) == "table" and raw.castLinks) or {}
            local ids = {}
            local function add(kind, v) v = tonumber(v); if v then ids[#ids + 1] = { kind, v } end end
            for _, kind in ipairs({ "echo", "triggered", "pair" }) do
                local t = links[kind]
                if type(t) == "table" then
                    for k, v in pairs(t) do
                        if type(v) == "table" then for _, x in ipairs(v) do add(kind, x) end
                        else add(kind, v); if type(k) ~= "number" then add(kind, k) end end
                    end
                end
            end
            table.sort(ids, function(a, b) if a[2] ~= b[2] then return a[2] < b[2] end return a[1] < b[1] end)
            for _, x in ipairs(ids) do D("reflink", x[1], x[2]) end
        end
        -- which hero tree the bucket is, by its own top build's entries (trait_data)
        local _, _, _, bucket = NS.CastProfile()
        local votes = {}
        local entSub = {}
        for nid, n in pairs(TREE.nodes) do if n.sub then for _, e in ipairs(n.entries) do entSub[e] = n.sub end end end
        for _, node in ipairs((type(bucket) == "table" and bucket.topBuild) or {}) do
            local e = type(node) == "table" and (node.e or node.entryID)
            if e and entSub[e] then votes[entSub[e]] = (votes[entSub[e]] or 0) + 1 end
        end
        local best, bn = nil, 0
        for sb, n in pairs(votes) do if n > bn or (n == bn and sb < (best or 1e9)) then best, bn = sb, n end end
        -- AE1's contract: a split view's gap range is its bucket's own
        local function gd(t) return (type(t) == "table" and type(t.gapDist) == "table")
            and table.concat({ tostring(t.gapDist[1]), tostring(t.gapDist[2]), tostring(t.gapDist[3]), tostring(t.gapDist[4]) }, "/") or "none" end
        local rawProf = NS.HeroProfile and select(1, NS.HeroProfile())
        D("gapdist", "view", gd(prof), "bucket", type(bucket) == "table" and gd(bucket) or "-", "spec", gd(rawProf))
        D("bucket", type(bucket) == "table" and "split" or "spec", tostring(best or (type(bucket) == "table" and bucket.subTree) or "-"),
          tostring(fx.sub or "-"), tostring(hero and hero.mode), tostring(hero and hero.name))
        -- accounting (ruling 7.3): every reference id with cpm > 0 in exactly one place
        local place = {}
        local function put(id, where)
            id = tonumber(id); if not id then return end
            place[id] = place[id] or {}
            place[id][#place[id] + 1] = where
        end
        -- a row that says the reference has no entry (noRef) places the
        -- player's id, never a reference id that has one
        local noRefRow = {}
        for _, r in ipairs(d.ratesAll or {}) do
            -- the Deep dive cleanup, addition A: a timeline spell's row is
            -- placed on the timeline, in no rate list
            if r.noRef then noRefRow[tonumber(r.id)] = true
            else put(r.id, r.timeline and "timeline" or (r.identity and "identity-row" or "row")) end
        end
        for _, r in ipairs(d.otherTree or {}) do put(r.id, "otherTree") end
        for _, r in ipairs(d.notDecisions or {}) do put(r.id, "notDecisions") end
        -- an identity rate row drawn "not matched" and the identity notice
        -- naming it are one place, the identity (judge J4, item 6)
        local function bothDraws()
            local all = {}
            for _, r in ipairs(DRAWN.EXECUTION.rows) do all[#all + 1] = r end
            for _, r in ipairs(OPENROWS.EXECUTION or {}) do all[#all + 1] = r end
            return all
        end
        local function drawnNotMatched(id)
            for _, r in ipairs(bothDraws()) do
                local t = table.concat(r.texts, " | ")
                -- the Deep dive cleanup: Casting's "Not compared, and why" tags
                -- a not-matched row with its reason
                if t:find(SN(id), 1, true) and (t:find("not matched", 1, true)
                    or t:find("not in top players' logs", 1, true) or t:find("same ability under another id?", 1, true)) then
                    return true
                end
            end
            return false
        end
        local function putIdentity(id)
            id = tonumber(id)
            -- 1.10.3: on a pull that is not compared, every row is the
            -- player's own figure and claims no comparison, as a "not
            -- matched" row does (J4): the row and the notice are one place
            local okS, smS = pcall(function() return NS.ExecutionSummary and NS.ExecutionSummary() end)
            local notCmp = okS and type(smS) == "table" and smS.state == "notCompared"
            -- follow-up 2 (Dec 26): a page Focus doesn't compare isn't compared
            -- either (Casting draws Focus's line, every row your own figure)
            local ddE = DRAWN.EXECUTION and DRAWN.EXECUTION.dd
            if ddE and ddE.focusWait then notCmp = true end
            if place[id] and #place[id] == 1 and place[id][1] == "identity-row" and (drawnNotMatched(id) or notCmp) then return end
            -- a timeline row and the notice naming it are one place too: the
            -- row is on the timeline, not in a rate list (addition A)
            if place[id] and #place[id] == 1 and place[id][1] == "timeline" then return end
            put(id, "identity")
        end
        for _, r in ipairs(d.identityMismatches or {}) do
            putIdentity(r.referenceID); if r.observedID ~= r.referenceID then putIdentity(r.observedID) end
        end
        -- a same-name sibling (out.sameName: sibling -> the compared id it
        -- shares a name with) is placed ONLY when that compared id is a
        -- drawn rate row (judge 3c-3, item 7); otherwise it stays lost
        local ratedRow = {}
        for _, r in ipairs(d.ratesAll or {}) do
            if not r.noRef and not r.identity then ratedRow[tonumber(r.id)] = true end
        end
        local function drawnRate(id)
            if not ratedRow[id] then return false end
            for _, r in ipairs(bothDraws()) do
                if r.texts[1] == SN(id) and #r.texts > 1 then return true end
            end
            return false
        end
        for sib, cid in pairs(d.sameName or {}) do
            sib, cid = tonumber(sib), tonumber(cid)
            if sib and cid and drawnRate(cid) then put(sib, "sameName") end
        end
        local rowIds = {}
        for _, r in ipairs(d.ratesAll or {}) do rowIds[tonumber(r.id)] = true end
        for id in pairs(d.excluded or {}) do
            id = tonumber(id)
            if id and not rowIds[id] and not (place[id] and place[id][1] == "identity") then put(id, "excluded") end
        end
        local lost, dup = {}, {}
        local function canon(id) return (NS.Canon and NS.Canon(id)) or id end
        for idStr, rate in pairs(prof and prof.cpm or {}) do
            local id = tonumber(idStr)
            if rate and rate > 0 then
                local pl = place[id] or place[canon(id)]
                if not pl then
                    local sib = false
                    for _, r in ipairs(d.ratesAll or {}) do if SN(r.id) == SN(id) and tonumber(r.id) ~= id then sib = true end end
                    lost[#lost + 1] = id .. " " .. SN(id) .. (sib and " [same name as a compared row]" or "")
                elseif #pl > 1 then dup[#dup + 1] = id .. " " .. table.concat(pl, "+") end
            end
        end
        local mins = stop / 60
        for id, n in pairs(counts) do
            if n / mins >= 1 then
                local pl = place[id] or (noRefRow[id] and { "noref-row" }) or nil
                if not pl then lost[#lost + 1] = "mine " .. id .. " " .. SN(id) .. string.format(" %.1f/min", n / mins)
                elseif #pl > 1 then dup[#dup + 1] = "mine " .. id .. " " .. table.concat(pl, "+") end
            end
        end
        table.sort(lost); table.sort(dup)
        -- 1.10.3 L6 "nothing removed": every placed id and its name, for the
        -- 1.10.2 baseline (spec_fixtures/rows-1.10.2.txt) and today's run
        do
            local pids = {}
            for id in pairs(place) do pids[#pids + 1] = id end
            table.sort(pids)
            for _, id in ipairs(pids) do D("place", id, table.concat(place[id], "+"), (SN(id):gsub("%s", "_"))) end
        end
        -- 1.10.3 L4: the reference's own facts for each rate row, so
        -- specsim.py recomputes ruling 1.4 from the fixture and the bucket,
        -- not from the addon's row
        do
            -- the list from the profile's own file, as Rotation.lua reads it
            -- (NS.ContextualFor: a Heroic profile's own, else Mythic's)
            local ctx = (NS.ContextualFor and NS.ContextualFor(prof)) or (NS.Reference and NS.Reference.__contextual)
            local ctxSpec = ctx and key and ctx[key]
            local k = 0
            for _ in pairs((prof and prof.cpm) or {}) do k = k + 1 end
            D("lctx", "k", k, "runSeconds", tostring(prof and prof.runSeconds), "castSamples", tostring(prof and prof.castSamples),
              "warnEncounter", d.warnEncounter and "yes" or "no", "belowMax", d.belowMaxLevel and "yes" or "no",
              "identityGap", tostring(d.scores and d.scores.identityGap or "nil"), "blended", (d.scores and d.scores.blended) and "yes" or "no")
            -- screenshot fix 7 (Dec 26): the reference's other facts that
            -- leave a row to the fight. A personal defensive's timeline row
            -- (cdRows "def"), and the build's per-boss rate check: false
            -- leaves it to the fight, true compares it despite the spec-wide
            -- mark
            local cdKind = {}
            for _, row in ipairs((prof and type(prof.cdRows) == "table" and prof.cdRows) or {}) do
                if type(row) == "table" and row[1] then cdKind[tonumber(row[1])] = row[3] end
            end
            -- screenshot fix 12 (Dec 26): a healing cooldown's timeline row
            -- reads in uses; the recount needs each row's timeline kind
            local cdIds = {}
            for id in pairs(cdKind) do cdIds[#cdIds + 1] = id end
            table.sort(cdIds)
            for _, id in ipairs(cdIds) do D("lcd", id, tostring(cdKind[id])) end
            -- the Deep dive cleanup, addition A (owner, Dec 26): a spell with
            -- its own row on the cooldown timeline is judged there and sits in
            -- no cast-rate group. The set is an input, as lcd is: the build's
            -- cdRows and this pull's kept windows, by button (NS.TimelineIds)
            do
                local okTl, tl = pcall(NS.TimelineIds or function() return {} end,
                    NS.SelectedPull and NS.SelectedPull() or nil, prof)
                local tlIds = {}
                for id, on in pairs(okTl and type(tl) == "table" and tl or {}) do
                    if on == true and tonumber(id) then tlIds[#tlIds + 1] = tonumber(id) end
                end
                table.sort(tlIds)
                for _, id in ipairs(tlIds) do D("ltl", id) end
            end
            local rf = prof and type(prof.rateFair) == "table" and prof.rateFair or {}
            local function leftToFight(id)
                local fair = rf[tostring(id)]
                if cdKind[tonumber(id)] == "def" or fair == false then return true end
                return (ctxSpec and ctxSpec[tostring(id)] and fair ~= true) and true or false
            end
            -- situational as Rotation.lua decides it: GameLists' situational,
            -- and (owner, Dec 27, after 804b4f4) a notTimed spell whose reason
            -- is movement, the raid or utility. The probe read only the first,
            -- so the recount counted Demonic Circle (movement) as "below"
            -- where the addon leaves it to the fight (Dec 28)
            local SIT_WHY = { movement = true, raid = true, utility = true }
            local function situational(id)
                if NS.SITUATIONAL and NS.SITUATIONAL[tonumber(id)] then return true end
                local why = NS.NotTimedReason and NS.NotTimedReason(id, key)
                return why and SIT_WHY[why] or false
            end
            for _, r in ipairs(d.ratesAll or {}) do
                local dist = prof and prof.cpmDist and (prof.cpmDist[tostring(r.id)] or prof.cpmDist[tonumber(r.id)])
                local dd = type(dist) == "table" and table.concat({ tostring(dist[1]), tostring(dist[3]), tostring(dist[5]),
                    tostring(dist[6]), tostring(dist[7]) }, ",") or "-"
                D("lrow", r.id, r.identity and "identity" or "-", r.noRef and "noref" or "-",
                  situational(r.id) and "situational" or "-",
                  leftToFight(r.id) and "contextual" or "-", dd, (SN(r.id):gsub("%s", "_")))
            end
        end
        if #(d.ratesAll or {}) == 0 and #(d.otherTree or {}) == 0 and #(d.notDecisions or {}) == 0 then
            -- no comparison drawn at all: nothing was placed, so nothing can be lost
            local why = d.warnShort or d.warnEncounter or (d.scores and d.scores.blended and "mixed reference") or "no rows"
            R("execution.accounting_ref", "INFO", "no comparison drawn (" .. tostring(why):sub(1, 80) .. ")")
        else
        R("execution.accounting_ref", (#lost == 0 and #dup == 0) and "PASS" or "FAIL",
            (#lost == 0 and #dup == 0) and "every reference and player id in exactly one place"
            or (("%d in no place%s; %d in two%s"):format(#lost, lost[1] and (" (" .. table.concat(lost, ", ", 1, math.min(#lost, 4)) .. ")") or "",
                #dup, dup[1] and (" (" .. dup[1] .. ")") or "")))
        end
        -- X1: the player's figure and its guards
        D("gapsecs", string.format("%.4f", NS.GapSecondsToDeath(p, stop)), string.format("%.6f", stop))
        local deadTot = 0
        for _, g in ipairs(p.dead or {}) do deadTot = deadTot + (g.len or 0) end
        D("deadtotal", string.format("%.4f", deadTot), #(p.dead or {}))
        for _, g in ipairs(p.dead or {}) do D("deadspan", string.format("%.3f", g.at or -1), string.format("%.3f", g.len or -1)) end
        local g = d.gapRef
        if type(g) ~= "table" then
            D("gapref", "none", tostring(select(2, NS.GapReference(prof, p, d.scores and d.scores.blended, hero))))
        else
            D("gapref", "row", string.format("%.4f", g.mine or -1), tostring(g.withheld or "range"), tostring(g.n), tostring(g.mineDiff), tostring(g.refDiff),
              g.p50 and "range" or "norange")
        end
        -- guard facts the recount checks against, independently of GapReference
        local gc = NS.GapCheck
        D("guard", "listed", (type(gc) == "table" and type(gc.specs) == "table" and gc.specs[fx.key]) and "yes" or "no",
          "refdiff", tostring(prof and prof.difficulty), "kill", tostring(p.kill), "n", tostring(prof and prof.gapDist and prof.gapDist[4]),
          "version", tostring(NS.ReferenceMeta and NS.ReferenceMeta.gapRefVersion), "pulldiff", tostring(p.difficultyID),
          "hasrange", (prof and type(prof.gapDist) == "table") and "yes" or "no",
          "blended", (d.scores and d.scores.blended) and "yes" or "no")
        local rangeDrawn = false
        for _, s in ipairs(gapRowText) do if s:find("top players", 1, true) and s:find("%d+%.?%d* to %d") then rangeDrawn = true end end
        local fl = {}
        for id, n in pairs(p.filtered or {}) do fl[#fl + 1] = id .. ":" .. n end
        table.sort(fl)
        D("filtered", table.concat(fl, ","))
        D("gaprow", #gapRowText, rangeDrawn and "range" or "norange", (table.concat(gapRowText, " | "):gsub("%s", "_")))
        -- the lead finding, for set C's "halve the most-cast ability"
        local pri = NS.Priorities and NS.Priorities() or {}
        for i, fd in ipairs(pri) do
            if fd.area == "EXECUTION" then D("execfinding", i, tostring(fd.spellID), tostring(fd.kind), (plain(fd.title):gsub("%s", "_"))) end
        end
        for _, r in ipairs(d.rates or {}) do D("ratekeep", r.id, r.band or "-", r.kind or "-") end
        local bands = {}
        for _, r in ipairs(d.ratesAll or {}) do D("band", r.id, tostring(r.band), tostring(r.kind)) end
        -- the drawn Execution rows' order (the first rate group)
        local secs = {}
        for _, h in ipairs(DRAWN.EXECUTION.hs) do secs[#secs + 1] = h.text end
        D("execsections", (table.concat(secs, "|"):gsub("%s", "_")))
    end
end

-- ---- Survival --------------------------------------------------------------
do
    local hist = NS.MM and NS.MM.Hist and NS.MM.Hist()
    local key = tostring(fx.enc) .. "-" .. tostring(fx.diff)
    local enc = hist and hist.encounters and hist.encounters[key]
    local last = enc and enc.pulls and enc.pulls[#enc.pulls]
    for _, dd in ipairs((last and last.deaths) or {}) do D("mmdeath", string.format("%.3f", dd.t or -1)) end
    D("deathsat", table.concat((function() local t = {} for _, x in ipairs(p.deathsAt or {}) do t[#t + 1] = string.format("%.3f", x) end return t end)(), ","))
    local all = alltext("SURVIVAL")
    -- the newest death's "Your last 10 s", as computed and as drawn
    -- CHANGED (the Deep dive cleanup, Dec 26): Stay Alive's section 2 is
    -- "Your last death that counted", and draws its last 10 s when that
    -- death is on the last pull. Checked for that death; when the last pull
    -- has no death that counted, none is drawn
    local shownD = DRAWN.SURVIVAL.dd and DRAWN.SURVIVAL.dd.lastDeath
    local onLast = false
    for _, x in ipairs((last and last.deaths) or {}) do if x == shownD then onLast = true end end
    if last and last.deaths and #last.deaths > 0 and not onLast then
        D("last10", "none", "nocounted")
    elseif last and last.deaths and #last.deaths > 0 then
        local newest = shownD
        local r10 = NS.LastSeconds(p, newest, last.ts)
        if r10 then
            local t = {}
            for _, it in ipairs(r10.items) do t[#t + 1] = it.id .. "@" .. string.format("%.3f", it.t) end
            D("last10", string.format("%.3f", r10.at), table.concat(t, ","))
            local txt = NS.LastSecondsText(r10)
            D("last10drawn", all:find(plain(txt), 1, true) and "yes" or "no")
        else
            D("last10", "none", tostring(select(2, NS.LastSeconds(p, newest, last.ts))))
        end
    end
    -- TREND: a fresh install has one pull; no TREND row below n = 5 a side
    local trend = all:find("the %d+ before") ~= nil
    R("survival.trend_equal_windows", (not trend) and "PASS" or "FAIL",
        trend and "a TREND row on a 1-pull history" or "1 pull: no TREND row (windows checked by harness_trend)")
end

-- ---- Settings ----------------------------------------------------------------
do
    local all = alltext("SETTINGS")
    -- 1.10.3, ruling section 5: the preview toggle is superseded, not
    -- built. 7.3's check for it becomes "no such toggle"; fold states
    -- persisting is checked by the L6 pass (folds opened, redrawn, read).
    local toggle = all:find("Plain-sentence notes", 1, true)
    R("settings.no_preview_toggle", toggle and "FAIL" or "PASS",
        toggle and "\"Plain-sentence notes\" is drawn: superseded by ruling 009 section 5" or "no preview toggle (superseded, ruling section 5)")
end
realPrint("END " .. tostring(fx.id))
