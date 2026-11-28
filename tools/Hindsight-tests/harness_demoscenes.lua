-- harness_demoscenes.lua
--
-- THE DEMO IS A FIXED PICTURE: one class in three roles, the same on
-- every character, unmoved by a data rerun, and gone without a trace.
--
-- /hind demo tank | dps | healer [key] shows Brewmaster, Windwalker or
-- Mistweaver Monk on Sszorak / Altar of Fangs from DemoData.lua. It is
-- the "before" screenshot for every UI change, so it must not drift:
--   same numbers on an Evoker and on a Mage
--   same numbers after the live reference changes (a rerun)
--   the player's own data restored exactly on exit
-- and it must show what it is for: the right role, a Build tab with
-- missed and unique talents, and an honest note where the client
-- cannot draw another spec's tree.

local M = dofile("wowstub.lua")
local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        fails = fails + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

local CHAR = { class = "EVOKER", spec = 1468 }
-- A REAL, CLASS-SPECIFIC SPELLBOOK (2026-09-28). The first version let
-- every character "know" every spell, so it could not see the demo's
-- pull builder asking the client: on a live Mistweaver the Brewmaster
-- scene cast 5 of its 17 abilities. Now a Mistweaver knows Mistweaver
-- spells only, and an Evoker knows none of the Monk's.
local BOOK = {}
local function known(id) return CHAR.class == "MONK" and BOOK[id] == true end
M.set("UnitClass", function() return "X", CHAR.class, 0 end)
M.set("GetSpecialization", function() return 1 end)
M.set("GetSpecializationInfo", function() return CHAR.spec, "X", "", 0, "DAMAGER" end)
M.set("GetSpecializationRole", function() return "DAMAGER" end)
M.set("IsPlayerSpell", known)
M.set("IsSpellKnown", known)
M.set("IsSpellKnownOrOverridesKnown", known)
M.set("C_Timer", { After = function() end,
                   NewTicker = function() return { Cancel = function() end } end })

_G.HindsightDB = { encounter = "3492" }
local REAL_PULL = { role = "HEALER", counts = { [1] = 1 }, events = 1 }
_G.HindsightCharDB = { lastPull = REAL_PULL }
_G.MythicMirrorCharDB = {}

local NS = {}
for _, file in ipairs({ "SpecData.lua", "Theme.lua", "MM_Core.lua",
        "MM_Verdicts.lua", "MM_Analysis.lua", "MM_Session.lua", "Core.lua",
        "Encode.lua", "Rotation.lua", "DemoData.lua", "Demo.lua" }) do
    local f = assert(loadfile("Hindsight/" .. file))
    local ok, err = pcall(f, "Hindsight", NS)
    if not ok then error(("could not load %s: %s"):format(file, tostring(err))) end
end
NS.Print = function() end
for id in pairs(NS.DemoData.encounters.raid.profiles["Monk:Mistweaver"].cpm) do
    BOOK[tonumber(id)] = true                  -- what a Mistweaver knows
end
-- And a live client's talent config: a Conduit of the Celestials
-- Mistweaver, answering from the 12.1 entries in DemoData. Without it the
-- hero-spell check passed trivially - no talent API, nothing to leak.
do
    local nodes, byNode = {}, {}
    for e, t in pairs(NS.DemoData.talents) do
        if t.sub == 64 then
            if not byNode[t.node] then nodes[#nodes + 1] = t.node; byNode[t.node] = {} end
            table.insert(byNode[t.node], e)
        end
    end
    local function monk() return CHAR.class == "MONK" end
    M.set("C_ClassTalents", {
        GetActiveConfigID = function() return monk() and 1 or nil end,
        GetActiveHeroTalentSpec = function() return monk() and 64 or nil end,
    })
    M.set("C_Traits", {
        GetConfigInfo = function() return monk() and { treeIDs = { 1 } } or nil end,
        GetTreeNodes = function() return monk() and nodes or {} end,
        GetNodeInfo = function(_, n)
            return byNode[n] and { subTreeID = 64, entryIDs = byNode[n] } or nil
        end,
        GetEntryInfo = function(_, e) return { definitionID = e } end,
        GetDefinitionInfo = function(e)
            local t = NS.DemoData.talents[e]
            return t and { spellID = t.spell } or nil
        end,
        GetSubTreeInfo = function(_, sid) return { name = "tree " .. tostring(sid) } end,
    })
end
local LIVE_BREW = NS.Reference.__byEncounter["3420"]["Monk:Brewmaster"]

-- Everything a screenshot would show, as one comparable string.
local function Snapshot()
    local parts = { NS.DemoLabel() or "no label", tostring(NS.PlayerRole()) }
    local rot = NS.RotationDiff() or {}
    local rows = {}
    for _, r in ipairs(rot.ratesAll or rot.rates or {}) do
        rows[#rows + 1] = string.format("%d:%.2f/%.2f:%s:%s", r.id, r.mine or -1,
            r.theirs or -1, tostring(r.band), tostring(r.kind))
    end
    table.sort(rows)
    parts[#parts + 1] = table.concat(rows, ",")
    local b = NS.BuildDiff() or {}
    local miss, extra = {}, {}
    for _, m in ipairs(b.missing or {}) do miss[#miss + 1] = tostring(m.name) end
    for _, x in ipairs(b.extra or {}) do
        extra[#extra + 1] = tostring(type(x) == "table" and x.name or x)
    end
    table.sort(miss); table.sort(extra)
    parts[#parts + 1] = "missed=" .. table.concat(miss, "|")
    parts[#parts + 1] = "extra=" .. table.concat(extra, "|")
    return table.concat(parts, " ; "), #(rot.ratesAll or rot.rates or {}), #miss, #extra
end

local RAID_WORDS = { "Ruinous Collapse", "Creeping Rot", "Caustic Globule" }
local function Mentions(t, words, seen)
    seen = seen or {}
    if type(t) == "string" then
        for _, w in ipairs(words) do if t:find(w, 1, true) then return w end end
    elseif type(t) == "table" and not seen[t] then
        seen[t] = true
        for k, v in pairs(t) do
            local hit = Mentions(k, words, seen) or Mentions(v, words, seen)
            if hit then return hit end
        end
    end
end

local function Run(scene, content, class, spec)
    CHAR.class, CHAR.spec = class, spec
    NS.DemoToggle(scene .. (content == "key" and " key" or ""))
    local refIds, cast = 0, 0
    -- Coverage of the reference the pull is COMPARED against (the cast
    -- profile - the scene's own tree), not the whole field. Measured
    -- against HeroProfile it read 64% on refreshed data where the field
    -- list holds the other tree's abilities and rule-1 cooldowns: a
    -- correct pull scored against the wrong list.
    local prof = NS.CastProfile()
    for id in pairs(prof and prof.cpm or {}) do
        refIds = refIds + 1
        if ((HindsightCharDB.lastPull or {}).counts or {})[tonumber(id)] then
            cast = cast + 1
        end
    end
    -- Built from the reference it is compared against: on a split fight
    -- the pull came from the whole field and was compared to one tree
    -- (Windwalker, Sszorak: Chi Explosion "not matched", first cast off).
    local cprof = NS.CastProfile()
    local stray, firstOk = 0, true
    for id, n in pairs((HindsightCharDB.lastPull or {}).counts or {}) do
        if n > 0 and not (cprof and cprof.cpm and cprof.cpm[tostring(id)]) then
            stray = stray + 1
        end
    end
    local op = cprof and cprof.opener
    local seq = (HindsightCharDB.lastPull or {}).seq
    if op and op[1] and seq and seq[1] then firstOk = (seq[1] == op[1]) end
    -- No talent the Build tab calls "missed" may be cast in the pull: the
    -- Brewmaster scenes said "you missed Breath of Fire" above a pull
    -- casting it 12.4 times a minute.
    local contradicts = 0
    do
        local bd = NS.BuildDiff and NS.BuildDiff() or {}
        local counts = (HindsightCharDB.lastPull or {}).counts or {}
        for _, m in ipairs(bd.missing or {}) do
            local sid = m.spellID and tonumber(m.spellID)
            if sid and (counts[sid] or 0) > 0 then contradicts = contradicts + 1 end
        end
    end
    local heroSpells = NS.SpecHeroSpells()
    local raidWord = content == "key"
        and Mentions({ HindsightCharDB.lastPull, MythicMirrorCharDB }, RAID_WORDS)
    local snap, nrows, nmiss, nextra = Snapshot()
    local out = { snap = snap, rows = nrows, miss = nmiss, extra = nextra,
                  cover = refIds > 0 and cast / refIds or 0, heroSpells = heroSpells,
                  raidWord = raidWord, stray = stray, firstOk = firstOk,
                  contradicts = contradicts,
                  role = NS.PlayerRole(), noTree = NS.DemoScene and NS.DemoScene.noTree,
                  label = NS.DemoLabel() }
    NS.DemoOff()
    return out
end

local ROLE = { tank = "TANK", dps = "DAMAGER", healer = "HEALER" }
local SPEC = { tank = "Brewmaster", dps = "Windwalker", healer = "Mistweaver" }
for _, content in ipairs({ "raid", "key" }) do
    for _, scene in ipairs({ "tank", "dps", "healer" }) do
        print(("%s %s"):format(scene, content))
        local evoker = Run(scene, content, "EVOKER", 1468)
        local mage = Run(scene, content, "MONK", 270)   -- a live Mistweaver
        check("identical on an Evoker and on a Mistweaver Monk", evoker.snap == mage.snap)
        check("the pull casts most of the scene's abilities, on either",
            evoker.cover >= 0.7 and mage.cover >= 0.7,
            string.format("%.0f%% / %.0f%%", evoker.cover * 100, mage.cover * 100))
        check("no 'missed' talent is cast in the pull", evoker.contradicts == 0,
            evoker.contradicts)
        check("every cast in the pull is in the reference it is compared to",
            evoker.stray == 0, evoker.stray)
        check("the pull opens the way that reference opens", evoker.firstOk)
        check("the client's hero spells are not consulted", evoker.heroSpells == nil
            and mage.heroSpells == nil)
        if content == "key" then
            check("a dungeon scene holds no raid mechanics or deaths",
                not evoker.raidWord and not mage.raidWord, evoker.raidWord or mage.raidWord)
        end
        check("the " .. ROLE[scene] .. " role", evoker.role == ROLE[scene], evoker.role)
        check("labelled with its spec and encounter",
            evoker.label and evoker.label:find(SPEC[scene]) ~= nil
            and evoker.label:find(content == "key" and "Altar of Fangs" or "Sszorak") ~= nil,
            evoker.label)
        check("cast rows to show", evoker.rows >= 8, evoker.rows)
        check("the Build tab has missed and unique talents",
            evoker.miss >= 1 and evoker.extra >= 1,
            evoker.miss .. " missed, " .. evoker.extra .. " unique")
        check("no tree on a non-Monk: the note, not the wrong tree", evoker.noTree == true)
    end
end

print("the tree draws only where the client can draw it")
local SPEC_ID = { tank = 268, dps = 269, healer = 270 }
check("a Monk in the matching spec gets the tree",
    Run("dps", "raid", "MONK", SPEC_ID.dps).noTree == false)
check("a Monk in another spec gets the note",
    Run("dps", "raid", "MONK", SPEC_ID.tank).noTree == true)

print("frozen: a rerun of the live data does not move the demo")
local before = Run("tank", "raid", "EVOKER", 1468).snap
local saved = LIVE_BREW.cpm
LIVE_BREW.cpm = { ["121253"] = 99.0 }             -- the live reference changes
local after = Run("tank", "raid", "EVOKER", 1468).snap
LIVE_BREW.cpm = saved
check("same picture after the live reference changed", before == after)

print("a demo scene is not the player's level")
-- On a new level-30 Monk every evidence card was empty: the level gate
-- withdrew the demo's scores, though none of the demo is the player's.
do
    M.set("UnitLevel", function() return 30 end)
    M.set("GetMaxLevelForLatestExpansion", function() return 90 end)
    CHAR.class, CHAR.spec = "MONK", 270
    NS.DemoToggle("tank")
    NS.InvalidateDiff("level")
    local rot = NS.RotationDiff() or {}
    check("scores are present in a scene on a levelling character",
        rot.scores and rot.scores.priority ~= nil and rot.belowMaxLevel == nil)
    NS.DemoOff()
    check("and the gate applies again once the demo is off",
        NS.AtMaxLevel() == false)
    M.set("UnitLevel", function() return 90 end)
end

print("a missed talent never shares a name with anything the pull casts")
-- Gift of the Ox: talent 124502, orbs cast as 124503 and 124506 (read
-- from the Brewmaster reference). The client names them all "Gift of the
-- Ox"; the stub does not, so these three are named here.
do
    local NAMES = { [124502] = "Gift of the Ox", [124503] = "Gift of the Ox",
                    [124506] = "Gift of the Ox" }
    local realCS = _G.C_Spell
    local cs = {}
    for k, v in pairs(realCS or {}) do cs[k] = v end
    cs.GetSpellName = function(id)
        return NAMES[tonumber(id)] or (realCS and realCS.GetSpellName and realCS.GetSpellName(id))
    end
    M.set("C_Spell", cs)
    CHAR.class, CHAR.spec = "MONK", 268
    for _, sc in ipairs({ "tank", "tank key" }) do
        NS.DemoToggle(sc)
        local cast = {}
        for id, n in pairs((HindsightCharDB.lastPull or {}).counts or {}) do
            if n > 0 then
                local nm = NS.SpellName(id)
                if nm then cast[nm] = true end
            end
        end
        local clash = {}
        for _, m in ipairs((NS.BuildDiff() or {}).missing or {}) do
            if m.name and cast[m.name] then clash[#clash + 1] = m.name end
        end
        check(sc .. ": no missed talent is something the pull casts",
            #clash == 0, table.concat(clash, ", "))
        NS.DemoOff()
    end
    M.set("C_Spell", realCS)
end

print("the player's own data comes back exactly")
CHAR.class, CHAR.spec = "EVOKER", 1468
NS.DemoToggle("healer")
NS.DemoOff()
check("the real last pull is the same object", HindsightCharDB.lastPull == REAL_PULL)
check("the selected encounter is restored", HindsightDB.encounter == "3492",
    HindsightDB.encounter)
check("the live Monk profile is the same object",
    NS.Reference.__byEncounter["3420"]["Monk:Brewmaster"] == LIVE_BREW)
-- ---------------------------------------------------------------------
-- 1.10.3, ruling 009 B11 (Builder B): the demo's sequences, defensives and
-- lead are its own. p.trans from the demo's own cast order (an
-- independent recount of consecutive pairs); the scene's class
-- defensives (every scene is a Monk; the character here is an Evoker);
-- every raid scene's Execution lead is a true one: a row that passes
-- rule 1.4 (A's NS.RowMayLead), or "Too few logs to say" when the scene's
-- reference has under 10 cast logs.
print("B11: the demo's own sequences, defensives and lead")
do
    local MONK = { [115203] = true, [122783] = true, [122278] = true, [116849] = true,
                   [115176] = true, [122470] = true, [243435] = true }
    CHAR.class = "EVOKER"
    local seqRows = 0
    for _, sc in ipairs({ "tank", "dps", "healer" }) do
        NS.DemoToggle(sc)
        local p = NS.SelectedPull and NS.SelectedPull()
        local want = {}
        for i = 2, #((p and p.castID) or {}) do
            local a, b = p.castID[i - 1], p.castID[i]
            want[a] = want[a] or {}; want[a][b] = (want[a][b] or 0) + 1
        end
        local same, any = true, false
        for a, nx in pairs(want) do
            for b, n in pairs(nx) do
                any = true
                if not (p.trans and p.trans[a] and p.trans[a][b] == n) then same = false end
            end
        end
        for a, nx in pairs((p and p.trans) or {}) do
            for b, n in pairs(nx) do if not (want[a] and want[a][b] == n) then same = false end end
        end
        check(sc .. ": p.trans is the demo's own cast order", any and same)
        if NS.InvalidateDiff then NS.InvalidateDiff("test") end
        local rot = NS.RotationDiff()
        seqRows = seqRows + #((rot and rot.follows) or {})
        local bad = {}
        local key = NS.SelectedDeathKey and select(2, NS.SelectedDeathKey())
        local s = key and NS.MM.BuildEncounterSummary(key)
        for _, d in ipairs((s and s.lastPullDeaths) or {}) do
            for _, t in ipairs(d.tools or {}) do
                if t.sid and not MONK[t.sid] then bad[#bad + 1] = tostring(t.name or t.sid) end
            end
        end
        check(sc .. ": no other class's defensive", s ~= nil and #bad == 0, table.concat(bad, ", "))
        local ex = rot and NS.ExecutionSummaryOf and NS.ExecutionSummaryOf(rot)
        local L = ex and ex.lead
        local okLead = false
        if L and (L.template == "E1" or L.template == "E2" or L.template == "E3") then
            for _, r in ipairs(rot.ratesAll or {}) do
                if tostring(r.id) == tostring(L.rowId) or r.id == L.rowId then
                    okLead = NS.RowMayLead(r, rot) == true
                end
            end
        elseif L and L.template == "E9" then
            okLead = (tonumber(rot.castSamples) or 0) < 10
        end
        check(sc .. ": its lead passes rule 1.4 (or says too few logs)", okLead, L and L.template)
        NS.DemoToggle("off")
    end
    check("sequence rows exist in the demo", seqRows > 0, seqRows)
end

check("no scene left behind", NS.DemoScene == nil and NS.HeroTreeOverride == nil)
check("the client answers again", NS.PlayerRole() == "DAMAGER", NS.PlayerRole())

print(fails == 0 and "harness_demoscenes: all passed"
    or ("harness_demoscenes: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
