-- harness_prepprobe.lua
--
-- /hind prepprobe (rulings 001 and 002): A PROBE COPY OF EACH BOSS PULL.
--
-- Debug only, off by default. While on, each boss pull leaves a plain-text
-- record in HindsightDB.probeLog for probe_report.py: BigWigs bar stops
-- and messages, your casts, how many casts the client withheld, empowered
-- casts, the damage-meter abilities, and each death on the pull clock, the
-- survival module's clock and the recap's own timestamps. Never a secret
-- value. Driven through the real event handlers, as harness_pullsave is.

local M = dofile("wowstub.lua")
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

local SECRET = {}
local SECRET_ID = 999001
local SECRET_STR = "<secret string>"
M.set("issecretvalue", function(v) return v == SECRET_ID or v == SECRET or v == SECRET_STR end)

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
local timers = {}
M.set("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end,
                   NewTicker = function() return { Cancel = function() end } end })
local function flush()
    local list = timers
    timers = {}
    for _, fn in ipairs(list) do pcall(fn) end
end
local mapID = nil
M.set("C_ChallengeMode", {
    GetActiveChallengeMapID = function() return mapID end,
    GetMapUIInfo = function() return "Voidscar Arena" end,
})
M.set("GetInstanceInfo", function()
    if mapID then return "Voidscar Arena", "party", 8 end
    return "The Venomous Abyss", "raid", 16
end)
M.set("UnitClass", function() return "Paladin", "PALADIN", 2 end)
M.set("GetSpecialization", function() return 2 end)
M.set("GetSpecializationInfo", function() return 66, "Protection" end)
local recap = {}
M.set("C_DeathRecap", { GetRecapEvents = function() return recap end })

-- BigWigs' loader: one callback per (subscriber, event).
local registry = {}
_G.BigWigsLoader = {
    RegisterMessage = function(subscriber, event, fn)
        registry[event] = registry[event] or {}
        registry[event][subscriber] = fn
    end,
}
local function send(event, ...)
    for _, fn in pairs(registry[event] or {}) do fn(event, ...) end
end

M.set("SlashCmdList", {})
local NS = {}
for _, file in ipairs({ "SpecData.lua", "Theme.lua", "MM_Core.lua",
        "MM_Verdicts.lua", "MM_Analysis.lua", "MM_Session.lua",
        "Core.lua", "Encode.lua", "Rotation.lua", "Probe.lua" }) do
    local f = assert(loadfile("Hindsight/" .. file))
    local ok, err = pcall(f, "Hindsight", NS)
    if not ok then error(("could not load %s: %s"):format(file, tostring(err))) end
end
NS.Print = function() end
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
fire("PLAYER_ENTERING_WORLD", false, true)   -- a /reload

local function cast(id)
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id)
    now = now + 1.5
end
-- One boss pull: 9 s in, a Tank Hit bar stops and BigWigs names Pools;
-- you cast, one cast arrives secret, you die to Pools at 40 s.
local function pull(opts)
    opts = opts or {}
    fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    local t0 = now
    for _ = 1, 6 do cast(53600) end                 -- Shield of the Righteous
    cast(SECRET_ID)
    now = t0 + 27.0
    send("BigWigs_StopBar", {}, "Tank Hit (1)")
    send("BigWigs_StopBar", {}, SECRET)              -- a secret label: dropped
    now = t0 + 38.6
    send("BigWigs_Message", {}, 1282487, "Pools", "red", 136070)
    fire("UNIT_SPELLCAST_EMPOWER_START", "player", "g", 357208)
    fire("UNIT_SPELLCAST_EMPOWER_STOP", "player", "g", 357208)
    if opts.die then
        now = t0 + 40.0
        recap = { { spellId = 1282487, spellName = "Pools", amount = 90000,
                    timestamp = 1791594040.25, event = "SPELL_DAMAGE" } }
        fire("PLAYER_DEAD")
        now = now + 0.2
        fire("PLAYER_DEAD")                          -- the client's double fire
    end
    now = t0 + (opts.dur or 120)
    fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, opts.kill and 1 or 0)
    if not opts.noflush then flush() end
end

print("R0: the command, either spelling")
SlashCmdList.HINDSIGHT("preprobe on")
check("/hind preprobe on works too", NS.ProbeOn() == true)
SlashCmdList.HINDSIGHT("prepprobe off")
check("/hind prepprobe off", NS.ProbeOn() == false)

print("R1: off by default")
pull()
check("no probe log while off", HindsightDB.probeLog == nil)

print("R2: on, a boss pull leaves a record")
NS.ProbeCommand("on", function() end)
check("on", NS.ProbeOn() == true)
pull({ die = true })
local log = HindsightDB.probeLog or {}
local rec = log[#log] or {}
check("one record", #log == 1, #log)
check("the encounter and difficulty", rec.enc == 3420 and rec.diff == 16, tostring(rec.enc) .. "/" .. tostring(rec.diff))
check("a wipe", rec.kill == nil)
check("the boss mod and the reload", rec.mod == "BigWigs" and rec.reload == true)
check("the bar stop, with its time", rec.stops and rec.stops.text[1] == "Tank Hit (1)"
    and math.abs((rec.stops.t[1] or 0) - 27) < 0.01, rec.stops and rec.stops.text[1])
check("a secret label is not kept", rec.stops and #rec.stops.text == 1, rec.stops and #rec.stops.text)
check("the bars in all", rec.bars == 2, rec.bars)
check("the message, with its spell id", rec.msgs and rec.msgs.text[1] == "Pools"
    and rec.msgs.id[1] == 1282487, rec.msgs and rec.msgs.text[1])
check("your casts, with times", rec.casts and #rec.casts.t >= 6
    and rec.casts.id[1] == 53600, rec.casts and #rec.casts.t)
check("withheld counted", rec.castEvents == 7 and rec.castWithheld == 1,
    tostring(rec.castWithheld) .. " of " .. tostring(rec.castEvents))
check("empowered events counted", rec.emp and rec.emp.start == 1 and rec.emp.stop == 1
    and rec.emp.ids[1] and rec.emp.ids[1][1] == 357208)
local d = rec.deaths and rec.deaths[1] or {}
check("one death (the double fire is one)", rec.deaths and #rec.deaths == 1,
    rec.deaths and #rec.deaths)
check("on the pull clock", math.abs((d.rt or 0) - 40) < 0.01, d.rt)
check("and on the survival clock", d.mt and math.abs(d.mt - 40) < 0.5, d.mt)
check("its cause and id", d.cause == "Pools" and d.id == 1282487, d.cause)
check("the recap's killing-blow timestamp", d.kb == 1791594040.25, d.kb)
check("the same pull as Survival's", rec.mmSame == true)

print("R3: never a secret value")
local bad = 0
local function walk(v, depth)
    if depth > 8 then return end
    if issecretvalue(v) then bad = bad + 1 end
    if type(v) == "table" then
        for k, x in pairs(v) do
            if issecretvalue(k) then bad = bad + 1 end
            walk(x, depth + 1)
        end
    end
end
walk(HindsightDB.probeLog, 0)
check("no secret anywhere in the log", bad == 0, bad)
-- Upstream filters most secrets before they reach a pull, so feed the
-- record builder a pull carrying them where nothing upstream checks.
do
    local p = { encounterID = 3420, label = SECRET_STR, duration = SECRET_ID,
        specKey = "Paladin:Protection", role = "TANK", started = 5,
        mechAt = { 3, SECRET_ID }, mechName = { SECRET_STR, "Pools" }, mechID = { SECRET_ID },
        castAt = { 1, 2 }, castID = { 53600, SECRET_ID },
        bwBars = { { t = 4, ev = "BigWigs_StopBar", a = { "table", SECRET_STR } } },
        dm = { takenSpells = { [1282487] = { amount = 5 }, [SECRET_ID] = { amount = 1 } } } }
    local st = { wall = 1791594000, diff = 16, mod = "BigWigs", deaths = { 40 },
        mm = { startTime = 5, deaths = { { t = 40.1, spellName = SECRET_STR, causeID = SECRET_ID,
            recap = { { sid = SECRET_ID, ts = SECRET_ID } } } } } }
    bad = 0
    walk(NS.ProbeRecord(p, st, 0), 0)
    check("a pull carrying secrets yields a record without them", bad == 0, bad)
end

print("R4: only boss pulls")
mapID = 585
fire("CHALLENGE_MODE_START", 585)
now = now + 300
fire("CHALLENGE_MODE_COMPLETED")
flush()
mapID = nil
check("a key leaves no record", #HindsightDB.probeLog == 1, #HindsightDB.probeLog)

do
    -- The kind check itself: a key's pull handed straight to the probe.
    local before = #HindsightDB.probeLog
    local kp = { kind = "key", started = now, label = "Voidscar Arena" }
    NS.ProbePullStart(kp, 8)
    NS.ProbePullEnd(kp, 1)
    flush()
    check("a key handed to the probe is refused", #HindsightDB.probeLog == before)
end

print("R5: the summary")
local lines = {}
NS.ProbeCommand("", function(s) lines[#lines + 1] = s end)
local txt = table.concat(lines, "\n")
check("status", txt:find("prepprobe: ON, 1 boss pulls logged", 1, true) ~= nil)
check("the bars", txt:find("bars: 2 (1 stops)", 1, true) ~= nil)
check("withheld", txt:find("1 of 7 cast events withheld", 1, true) ~= nil)
check("the death on both clocks", txt:find("death 1: 40.0s on the pull clock, 40.0s", 1, true) ~= nil)
check("the same-pull answer", txt:find("same pull as Survival: yes", 1, true) ~= nil)
check("coverage so far", txt:find("1 bosses, 1 deaths", 1, true) ~= nil)

print("R6: bounded, and switched off")
for i = 1, 65 do NS._ProbeAppend({ v = 1, n = i }) end
check("keeps the last 60", #HindsightDB.probeLog == 60 and HindsightDB.probeLog[60].n == 65,
    #HindsightDB.probeLog)
-- REWRITTEN (owner, Dec 27: kept only while on): off used to keep the 60
-- and add nothing; it now drops them, and still adds nothing
NS.ProbeCommand("off", function() end)
check("off: the log goes with it", HindsightDB.probeLog == nil)
pull()
check("off: nothing more", HindsightDB.probeLog == nil)
-- Switched off in the seconds between the pull and its record: nothing.
NS.ProbeCommand("on", function() end)
NS._ProbeAppend({ v = 1, n = 1 })
pull({ noflush = true })
NS.ProbeCommand("off", function() end)
flush()
check("off before the record is written: nothing written", HindsightDB.probeLog == nil)
NS.ProbeCommand("on", function() end)
NS._ProbeAppend({ v = 1, n = 1 })
NS.ProbeCommand("clear", function() end)
check("clear empties it", HindsightDB.probeLog == nil)
check("  and leaves it on", NS.ProbeOn() == true)

print("R7: a login with the probe off drops a log left saved")
HindsightDB.probeLog = { { v = 1, n = 1 } }
fire("PLAYER_LOGIN")
check("on: a login keeps it", HindsightDB.probeLog ~= nil and #HindsightDB.probeLog == 1)
HindsightDB.probe = nil
fire("PLAYER_LOGIN")
check("off: a login drops it", HindsightDB.probeLog == nil)
local n, msg = caught()
check("no error caught", n == 0, msg)

print(failed == 0 and "harness_prepprobe: PASS" or ("harness_prepprobe: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
