-- harness_pullsave.lua
--
-- A PULL THAT IS RECORDED MUST BE SAVED.
--
-- 1.8.4 added a build snapshot to EndPull and called it through
-- NS.Guard - which exists only on the MythicMirror namespace. On the
-- one Rotation.lua uses it was nil, so EndPull threw BEFORE the save.
-- Every pull on 1.8.4 and 1.8.5 - keys, raid bosses, dummies - was
-- recorded in full and lost at the finish line. Execution sat empty
-- for every player; Build and Survival read other sources and looked
-- fine, so the addon appeared to half-work.
--
-- 44 harnesses passed, because none of them drove a pull to its end
-- through the real event handlers. This one does: it captures every
-- frame's OnEvent, fires the events the client fires, and asks the
-- same function the screens ask whether the pull is there.
--
-- The gate's undefined-globals check could not see it either: NS.Guard
-- is a FIELD. The last section closes that class of bug directly.

local M = dofile("wowstub.lua")

local failed = 0
local function check(name, cond, got)
    if cond then
        print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

-- Frames that keep their scripts, so events can be delivered.
local frames = {}
M.set("CreateFrame", function()
    local fr = { scripts = {} }
    setmetatable(fr, { __index = function(_, k)
        if k == "SetScript" then
            return function(self, n, fn) self.scripts[n] = fn; return self end
        end
        return function() return fr end
    end })
    frames[#frames + 1] = fr
    return fr
end)
local now = 1000
M.set("GetTime", function() return now end)
M.set("C_Timer", { After = function() end,
                   NewTicker = function() return { Cancel = function() end } end })
local mapID = nil
M.set("C_ChallengeMode", {
    GetActiveChallengeMapID = function() return mapID end,
    GetMapUIInfo = function() return "Voidscar Arena" end,
})
M.set("GetInstanceInfo", function()
    if mapID then return "Voidscar Arena", "party", 8 end
    return "The Venomous Abyss", "raid", 14
end)
M.set("UnitClass", function() return "Rogue", "ROGUE", 4 end)
M.set("GetSpecialization", function() return 1 end)
M.set("GetSpecializationInfo", function() return 259, "Assassination" end)

-- The recording half of the addon, in toc order. The UI files draw and
-- need a real client; nothing in them saves a pull.
local NS = {}
for _, file in ipairs({ "SpecData.lua", "Theme.lua", "MM_Core.lua",
        "MM_Verdicts.lua", "MM_Analysis.lua", "MM_Session.lua",
        "Core.lua", "Encode.lua", "Rotation.lua" }) do
    local f = assert(loadfile("Hindsight/" .. file))
    local ok, err = pcall(f, "Hindsight", NS)
    if not ok then error(("could not load %s: %s"):format(file, tostring(err))) end
end

local function fire(ev, ...)
    for _, fr in ipairs(frames) do
        local h = fr.scripts.OnEvent
        if h then h(fr, ev, ...) end
    end
end
local function caught()
    local list = (MythicMirrorDB and MythicMirrorDB.errors) or {}
    local first = list[1]
    return #list, first and first.msg
end

fire("ADDON_LOADED", "Hindsight")
fire("PLAYER_LOGIN")
fire("PLAYER_ENTERING_WORLD")

print("a raid boss pull is saved and found")
-- The second report: Sszorak, Venomous Abyss, Normal. Build and
-- Survival filled in, Execution never did.
fire("ENCOUNTER_START", 3420, "Sszorak", 14, 20)
check("the recorder started a pull", NS.pull ~= nil)
now = now + 180
fire("ENCOUNTER_END", 3420, "Sszorak", 14, 20, 1)
local db = HindsightCharDB or {}
check("it is the last pull", db.lastPull and db.lastPull.encounterID == 3420,
    db.lastPull and db.lastPull.encounterID)
check("and filed under its boss", db.pulls and db.pulls["3420"] ~= nil)
check("and the boss page finds it", NS.PullFor(3420) ~= nil)
local n, msg = caught()
check("with no error caught on the way", n == 0, msg)

print("a completed key is saved and found")
-- The first report: a finished 15 on Voidscar Arena, no reload, no
-- disconnect, and the dungeon page said nothing was recorded.
mapID = 585
fire("CHALLENGE_MODE_START", 585)
check("the key started one pull", NS.pull and NS.pull.kind == "key",
    NS.pull and NS.pull.kind)
now = now + 60
fire("ENCOUNTER_START", 3001, "First Boss", 8, 5)
now = now + 90
fire("ENCOUNTER_END", 3001, "First Boss", 8, 5, 1)
check("a boss inside it does not end it", NS.pull and NS.pull.kind == "key")
now = now + 600
fire("CHALLENGE_MODE_COMPLETED")
check("the key is the last pull", db.lastPull and db.lastPull.kind == "key",
    db.lastPull and db.lastPull.kind)
local sel = NS.SelectedEncounter and NS.SelectedEncounter()
check("the dungeon is selected", sel and sel.name == "Voidscar Arena",
    sel and sel.name)
check("and the dungeon page finds it", sel and NS.PullFor(sel.id) ~= nil)
n, msg = caught()
check("with no error caught on the way", n == 0, msg)

print("every NS call reaches something on its own namespace")
-- MM_*.lua share ROOT.MM; every other file shares ROOT. A call to a
-- name defined only on the other one is nil at runtime - an error when
-- bare, a feature that silently never runs when nil-checked. Either
-- way it is a bug, and neither is visible to a globals check.
do
    local toc = assert(io.open("Hindsight/Hindsight.toc")):read("*a")
    local files = {}
    for line in toc:gmatch("[^\r\n]+") do
        if line:match("^[%w_]+%.lua$") then files[#files + 1] = line end
    end
    local defs, calls = { ROOT = {}, MM = {} }, {}
    local function strip(s)
        s = s:gsub("%-%-%[%[.-%]%]", "")
        return s:gsub("%-%-[^\n]*", "")
    end
    for _, file in ipairs(files) do
        local src = strip(assert(io.open("Hindsight/" .. file)):read("*a"))
        local ns = file:match("^MM_") and "MM" or "ROOT"
        for name in src:gmatch("function%s+NS%.([%w_]+)") do defs[ns][name] = true end
        for name in src:gmatch("NS%.([%w_]+)%s*=[^=]") do defs[ns][name] = true end
        for name in src:gmatch("ROOT%.([%w_]+)%s*=[^=]") do defs.ROOT[name] = true end
        for name in src:gmatch("function%s+ROOT%.([%w_]+)") do defs.ROOT[name] = true end
        for name in src:gmatch("NS%.MM%.([%w_]+)%s*=[^=]") do defs.MM[name] = true end
        local ln = 0
        for line in (src .. "\n"):gmatch("([^\n]*)\n") do
            ln = ln + 1
            -- "[^%w_.]" before NS so NS.MM.X( and ROOT.NS.X( are not
            -- read as NS.X( - the substring trap, scoped out.
            for name in (" " .. line):gmatch("[^%w_%.]NS%.([%w_]+)%s*%(") do
                calls[#calls + 1] = { file = file, ln = ln, ns = ns, name = name }
            end
        end
    end
    local missing = {}
    for _, c in ipairs(calls) do
        if not defs[c.ns][c.name] then
            missing[#missing + 1] = ("%s:%d NS.%s"):format(c.file, c.ln, c.name)
        end
    end
    -- Hooks that are defined NOWHERE, left from the removed post-fight
    -- popup; every call site nil-checks, so they are dead, not broken.
    --
    -- NOT "optional hooks the other namespace may define". SpellName and
    -- FormatTime were on this list under that description, and both
    -- were wrong-namespace bugs: a nil-checked call to a function that
    -- lives on the other namespace is a feature that never runs. The
    -- SpellName one left IsExternalDefensiveByName always false. A name
    -- defined on the OTHER namespace is never allowed here.
    local ALLOWED = { ShowEncounterPopup = true, ShowRunPopup = true,
                      ShowExport = true }
    local real = {}
    for _, m in ipairs(missing) do
        if not ALLOWED[m:match("NS%.([%w_]+)$")] then real[#real + 1] = m end
    end
    check("scanned the addon's calls", #calls > 500, #calls)
    check("none reaches a name its namespace lacks", #real == 0,
        table.concat(real, ", "))
end

print("a group defensive is recognised by name")
-- Older death records carry only a name. The lookup built its name
-- table through NS.SpellName on the MythicMirror namespace, where that
-- is nil, so the table was always empty and every answer was false.
do
    local MM = NS.MM
    local saved = NS.SpellName
    NS.SpellName = function(id)
        return ({ [33206] = "Pain Suppression", [1022] = "Blessing of Protection" })[id]
    end
    check("Pain Suppression is a group defensive",
        MM.IsExternalDefensiveByName("Pain Suppression") == true)
    check("a personal one is not",
        MM.IsExternalDefensiveByName("Dispersion") == false)
    NS.SpellName = saved
end

print("an error the update fixed does not fail the self test")
-- Every player who ran 1.8.4 or 1.8.5 carries the NS.Guard error in
-- SavedVariables. Counted as live, the self test would fail on the
-- very bug the update removed.
do
    local saved, savedVer = MythicMirrorDB.errors, NS.MM.VERSION
    NS.MM.VERSION = "1.8.6"
    MythicMirrorDB.errors = {
        { key = "a", version = "1.8.5", msg = "old" },
        { key = "b", msg = "older still, before errors carried a version" },
    }
    local cur, older = NS.CurrentErrors()
    check("old errors do not count as current", #cur == 0, #cur)
    check("but are still counted", older == 2, older)
    MythicMirrorDB.errors[3] = { key = "c", version = "1.8.6", msg = "live" }
    cur = NS.CurrentErrors()
    check("an error on this version still fails", #cur == 1, #cur)
    NS.MM.VERSION = "unknown"
    cur = NS.CurrentErrors()
    check("an unreadable version hides nothing", #cur == 3, #cur)
    MythicMirrorDB.errors, NS.MM.VERSION = saved, savedVer
end

print("an empty page says what would fill it")
-- A boss wiped in a Normal dungeon saved under the boss, as it should,
-- and the dungeon's page then said "No pull recorded" right after chat
-- said "pull recorded". A dungeon is compared as a whole key.
do
    mapID = nil
    M.set("GetInstanceInfo", function() return "The Blinding Vale", "party", 1 end)
    HindsightDB.encounter = "12859"
    fire("ENCOUNTER_START", 3055, "Lightwarden Ruia", 1, 5)
    now = now + 95
    fire("ENCOUNTER_END", 3055, "Lightwarden Ruia", 1, 5, 0)
    local lp = HindsightCharDB.lastPull
    check("the boss pull is saved with where it happened",
        lp and lp.zone == "The Blinding Vale", lp and lp.zone)
    local sel = NS.SelectedEncounter()
    check("the dungeon is selected", sel and sel.kind == "dungeon",
        sel and sel.kind)
    local head, detail, short = NS.NoPullText(sel)
    check("it asks for a key, not a pull", head:find("No key recorded", 1, true) ~= nil, head)
    check("and names the boss that was pulled",
        detail:find("Lightwarden Ruia", 1, true) ~= nil, detail)
    check("and why a boss alone does not fill it",
        detail:find("full Mythic+ keys", 1, true) ~= nil, detail)
    check("the card line agrees", short:find("key", 1, true) ~= nil, short)
    local _, rwhy = NS.RotationDiff()
    check("Execution says the same", type(rwhy) == "string"
        and rwhy:find("No key recorded", 1, true) ~= nil, rwhy)
    check("and never tells a dungeon to kill a boss", type(rwhy) == "string"
        and rwhy:find("Kill or wipe", 1, true) == nil, rwhy)

    -- A pull from before 1.8.7 carries no zone: say nothing about where.
    lp.zone = nil
    local _, d2 = NS.NoPullText(sel)
    check("an old pull is not claimed for this dungeon",
        d2:find("Lightwarden", 1, true) == nil, d2)

    -- A boss pulled somewhere else is not "your last pull here".
    lp.zone = "The Venomous Abyss"
    local _, d3 = NS.NoPullText(sel)
    check("nor is a pull from another instance",
        d3:find("Lightwarden", 1, true) == nil, d3)

    -- A raid boss keeps the boss wording.
    local raid
    for _, e in ipairs(NS.Encounters()) do
        if e.kind == "raid" then raid = e; break end
    end
    local h4 = NS.NoPullText(raid)
    check("a raid boss still asks for a pull",
        h4 == ("No pull recorded for " .. raid.name .. " yet."), h4)
end

print("the boss's own casts are recorded")
-- The timeline's boss rows came only from boss-mod messages, so a boss
-- with many abilities drew one row. Boss unit casts arrive through the
-- same handler and were discarded.
do
    local SECRET = {}
    M.set("issecretvalue", function(v) return v == SECRET end)
    M.set("C_Spell", { GetSpellName = function(id)
        return ({ [900001] = "Tidal Crash", [900002] = "Summon Tidecallers",
                  [900003] = "Riptide" })[id]
    end })
    mapID = nil
    M.set("GetInstanceInfo", function() return "The Tidebound Grotto", "raid", 14 end)
    fire("ENCOUNTER_START", 3379, "Nymrissa Wavecaller", 14, 20)
    now = now + 10
    fire("UNIT_SPELLCAST_START", "boss1", "g", 900001)      -- hard cast...
    now = now + 2
    fire("UNIT_SPELLCAST_SUCCEEDED", "boss1", "g", 900001)  -- ...counted once
    now = now + 5
    fire("UNIT_SPELLCAST_SUCCEEDED", "boss1", "g", 900003)  -- an instant
    now = now + 5
    fire("UNIT_SPELLCAST_SUCCEEDED", "boss1", "g", 900002)  -- two units,
    fire("UNIT_SPELLCAST_SUCCEEDED", "boss2", "g", 900002)  -- one ability
    fire("UNIT_SPELLCAST_SUCCEEDED", "boss1", "g", SECRET)  -- withheld
    fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "g", 900003) -- not a boss
    -- Blizzard's own timeline event: one table, whose fields are dumped
    -- so they can be read rather than guessed at. On a live pull this
    -- was the ONLY source that delivered anything (42 events, while
    -- BigWigs sent 0 and every boss cast was withheld). Counted only
    -- during a pull, which is why it is fired here and not after.
    fire("ENCOUNTER_TIMELINE_EVENT_ADDED",
        { spellID = 12345, timeLeft = 8.5, text = "Tidal Crash", eventID = 7 })
    now = now + 60
    fire("ENCOUNTER_END", 3379, "Nymrissa Wavecaller", 14, 20, 0)
    local lp = HindsightCharDB.lastPull
    local names = table.concat(lp and lp.bossName or {}, ",")
    check("each boss ability is recorded once, in order",
        names == "Tidal Crash,Riptide,Summon Tidecallers", names)
    check("at the time the hard cast began",
        lp and lp.bossAt and math.abs(lp.bossAt[1] - 10) < 0.01, lp and lp.bossAt and lp.bossAt[1])
    local d = lp and lp.bossDiag or {}
    check("a withheld spell is counted, not drawn", d.secret == 1, d.secret)
    check("the counts add up", d.seen == 6 and d.kept == 3,
        tostring(d.seen) .. " seen, " .. tostring(d.kept) .. " kept")
    local d2 = HindsightCharDB.lastPull and HindsightCharDB.lastPull.bossDiag
    check("a Blizzard timeline event is counted", d2 and d2.blizz == 1, d2 and d2.blizz)
    check("and its fields recorded", d2 and d2.blizzDump
        and d2.blizzDump:find("spellID=12345", 1, true) ~= nil
        and d2.blizzDump:find('text="Tidal Crash"', 1, true) ~= nil, d2 and d2.blizzDump)
    local ok, err = pcall(SlashCmdList.HINDSIGHT, "mechprobe")
    check("/hind mechprobe runs", ok, err)
    M.set("issecretvalue", function() return false end)
end

print("an encounter that ends within 2 s with no death is not a pull")
-- 1.10.3, ruling 009 fix 2 (B8). The owner's file holds 26 encounters
-- of 1.06 s or less, none with a death, 10 saved as kills. Each was
-- listed "0:00 ... clean", counted as a pull and as a no-death pull, and
-- stepped the streak. Now: not saved, not counted, not a streak step.
-- Pulls already saved stay in the file and are left out at read time.
-- A short pull WITH a death always counts.
do
    local MM = NS.MM
    mapID = nil
    M.set("GetInstanceInfo", function() return "The Venomous Abyss", "raid", 16 end)
    local H = MM.Hist()
    local KEY = "3420-16"
    local function stored() return #(((H.encounters or {})[KEY] or {}).pulls or {}) end
    local function streak()
        local st = MythicMirrorCharDB and MythicMirrorCharDB.streak
        return st and st.current or 0
    end
    local function logged() return #(H.sessionLog or {}) end

    -- one real pull first, so the store exists and the streak is not 0
    fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    now = now + 240
    fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
    local n0, s0, l0 = stored(), streak(), logged()
    check("fixture: a 4:00 pull is stored and steps the streak", n0 >= 1 and s0 >= 1, n0 .. "/" .. s0)

    fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 1)      -- 0.0 s, "kill"
    check("a 0.0 s deathless encounter is not stored", stored() == n0, stored())
    check("and does not step the streak", streak() == s0, streak())
    check("and is not in the session log", logged() == l0, logged())
    check("and the recorder is not left mid-pull", MM.pull == nil)

    fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    now = now + 1.9
    fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
    check("nor is a 1.9 s one", stored() == n0, stored())

    fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    table.insert(MM.pull.deaths, { t = 0.5, cause = "Venom Rupture", spellName = "Venom Rupture" })
    now = now + 1.0
    fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
    check("a 1.0 s pull with a death is kept", stored() == n0 + 1, stored())
    check("and ends the streak", streak() == 0, streak())
    check("and is in the session log", logged() == l0 + 1, logged())

    fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    now = now + 2.0
    fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
    check("a 2.0 s pull is a pull", stored() == n0 + 2, stored())

    -- a history that already holds zero-length pulls (saved by 1.10.2)
    local enc = H.encounters[KEY]
    local before = #enc.pulls
    local t0 = os.time() - 50
    table.insert(enc.pulls, { ts = t0, date = "2026-11-15 22:46", duration = 0.0,
        success = true, deaths = {}, groupDeaths = {} })
    table.insert(enc.pulls, { ts = t0 + 1, date = "2026-11-15 22:46", duration = 1.06,
        success = false, deaths = {}, groupDeaths = {} })
    table.insert(H.sessionLog, { ts = t0, endTs = t0, dur = 0, name = "Sszorak",
        success = true, myDeaths = 0 })
    local all = #enc.pulls
    HindsightDB.encounter = "3420"
    local _, merged = NS.SelectedDeathKey()
    local m = merged and #merged.pulls
    -- independent recount over every difficulty of this boss
    -- UPDATED 1.10.3 (judge section 13, D3): the merge now counts only the
    -- selected pull's difficulty (every difficulty only when that is
    -- unknown), so the recount takes the same difficulty.
    local wantD = merged and merged.difficultyID
    local want = 0
    for k, e in pairs(H.encounters) do
        if tostring(k):find("^3420%-")
           and (not wantD or tonumber(tostring(k):match("%-(%d+)$")) == wantD) then
            for _, p in ipairs(e.pulls) do
                if not ((p.duration or 9) < 2 and #(p.deaths or {}) == 0) then want = want + 1 end
            end
        end
    end
    check("the merged history leaves them out", m == want and want >= before, tostring(m) .. " vs " .. want)
    local zero = 0
    for _, p in ipairs((merged or {}).pulls or {}) do
        if (p.duration or 9) < 2 and #(p.deaths or {}) == 0 then zero = zero + 1 end
    end
    check("no zero-length pull is listed", zero == 0, zero)
    local sum = MM.BuildEncounterSummary(KEY)
    check("the summary by key counts without them", sum and sum.pulls == before,
        sum and sum.pulls)
    local sumM = merged and MM.BuildEncounterSummary(merged)
    check("and the merged summary agrees", sumM and sumM.pulls == want, sumM and sumM.pulls)
    local clean = 0
    for _, p in ipairs(enc.pulls) do
        if #(p.deaths or {}) == 0 and (p.duration or 0) >= 2 then clean = clean + 1 end
    end
    check("its no-death run counts only real pulls", sum and (sum.bestClean or 0) <= clean,
        sum and sum.bestClean)
    local pace = MM.SessionPace and MM.SessionPace()
    local real = 0
    for _, e in ipairs(H.sessionLog) do if not ((e.dur or 9) < 2 and (e.myDeaths or 0) == 0) then real = real + 1 end end
    check("the session's pull count leaves them out", pace == nil or pace.pulls <= real, pace and pace.pulls)
    check("nothing is deleted from the file", #enc.pulls == all, #enc.pulls)
    check("one rule, published", type(MM.IsZeroLengthPull) == "function"
        and MM.IsZeroLengthPull({ duration = 0, deaths = {} }) == true
        and MM.IsZeroLengthPull({ duration = 1, deaths = { {} } }) == false
        and MM.IsZeroLengthPull({ deaths = {} }) == false)
end

print(failed == 0 and "harness_pullsave: all passed"
    or ("harness_pullsave: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
