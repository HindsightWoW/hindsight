-- Probe.lua - /hind prepprobe (debug only, off by default).
--
-- Rulings 001 and 002 put two features behind measurements that only a
-- real raid night can make: death context (C1) and "Before the mechanic"
-- (P0a). Both lean on BigWigs' bar stops and messages being where the
-- boss's abilities really are, on the same clock as your casts and your
-- deaths. Nothing is drawn from this. While it is on, every boss pull
-- leaves a compact, plain-text copy of what the client gave Hindsight in
-- HindsightDB.probeLog; probe_report.py then lays it beside your own
-- Warcraft Logs log of the same night, and the gates are judged there.
--
-- Never a secret value: every scalar is checked before it is copied.

local ADDON, NS = ...

local PROBE_KEEP = 60          -- pulls kept, newest last (about 340 KB at 60)
-- KEPT ONLY WHILE IT IS ON (owner, Dec 27: 338 KB of HindsightDB on a
-- file where it had been left on): /hind prepprobe off drops the log, and
-- a login with the probe off drops any log still saved. Export the saved
-- file for probe_report.py before turning it off.
local PROBE_DELAY = 6          -- seconds after the pull: the death recap
                               -- retries for up to 5 s (MM_Core)

local function Secret(v) return issecretvalue and v ~= nil and issecretvalue(v) end
local function Plain(v)
    if v == nil or Secret(v) then return nil end
    local tv = type(v)
    if tv == "number" or tv == "string" or tv == "boolean" then return v end
    return nil
end
local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
end

function NS.ProbeOn()
    return type(HindsightDB) == "table" and HindsightDB.probe == true
end

-- In memory only, for the pull being recorded: the survival module's own
-- pull (for the same-pull check), the times you died on the pull clock,
-- and empowered-cast events.
local cur
local reloaded = false   -- this session began with a /reload

local function BossMod()
    if BigWigsLoader then return "BigWigs" end
    if DBM then return "DBM" end
    return "none"
end

function NS.ProbePullStart(p, difficulty)
    cur = nil
    if not (NS.ProbeOn() and type(p) == "table" and p.kind == "boss") then return end
    cur = { p = p, wall = Call(time), diff = Plain(difficulty), mod = BossMod(),
            reload = reloaded, deaths = {},
            emp = { start = 0, stop = 0, secret = 0, ids = {} } }
end

function NS.ProbeDeath(p, t)
    if not (cur and cur.p == p) then return end
    t = Plain(t) or 0
    -- PLAYER_DEAD can fire twice for one death (MM_Core debounces it);
    -- no real second death comes within ten seconds of the first.
    local last = cur.deaths[#cur.deaths]
    if last and t - last < 10 then return end
    if #cur.deaths < 40 then cur.deaths[#cur.deaths + 1] = t end
    cur.mm = cur.mm or (NS.MM and NS.MM.pull)
end

local function Copy(list, cap)
    local out = {}
    for i, v in ipairs(type(list) == "table" and list or {}) do
        if cap and i > cap then break end
        out[i] = Plain(v) or 0
    end
    return out
end

-- The killing blow's timestamp in the recap, as the client gave it (its
-- clock is not the pull's; the report measures how they relate).
local function RecapTimes(d)
    local tl = type(d) == "table" and d.recap
    if type(tl) ~= "table" or #tl == 0 then return nil, nil, 0 end
    local kb
    for i = #tl, 1, -1 do
        local e = tl[i]
        if type(e) == "table" and d.causeID and Plain(e.sid) == Plain(d.causeID) then
            kb = Plain(e.ts) break
        end
    end
    local last = type(tl[#tl]) == "table" and Plain(tl[#tl].ts) or nil
    return kb, last, #tl
end

-- One pull's probe record. Pure: reads the pull and the in-memory state.
function NS.ProbeRecord(p, st, success)
    st = st or {}
    local rec = {
        v = 1,
        enc = Plain(p.encounterID), label = Plain(p.label),
        diff = st.diff, wall = Plain(st.wall), mod = st.mod, reload = st.reload or nil,
        dur = Plain(p.duration), kill = (success == 1 or success == true) or nil,
        spec = Plain(p.specKey), role = Plain(p.role),
        castEvents = Plain(p.castEvents), castWithheld = Plain(p.castWithheld),
    }
    -- BigWigs bars: the stops (time, label), how many bars in all, and
    -- when the 300-bar cap was reached, if it was.
    local bars = type(p.bwBars) == "table" and p.bwBars or {}
    local sT, sX, starts = {}, {}, 0
    for _, b in ipairs(bars) do
        if b.ev == "BigWigs_StopBar" then
            local text = b.a and Plain(b.a[2])
            if type(text) == "string" and text ~= "secret" and text ~= "nil" then
                sT[#sT + 1] = Plain(b.t) or 0
                sX[#sX + 1] = text
            end
        else
            starts = starts + 1
        end
    end
    rec.stops = { t = sT, text = sX }
    rec.bars, rec.barStarts = #bars, starts
    if #bars >= 300 then rec.capT = Plain(bars[300].t) end
    -- BigWigs messages: time, text, and the key when it is a spell id.
    local mT, mX, mI = {}, {}, {}
    for i, t in ipairs(type(p.mechAt) == "table" and p.mechAt or {}) do
        mT[i] = Plain(t) or 0
        mX[i] = Plain(p.mechName and p.mechName[i]) or ""
        mI[i] = Plain(p.mechID and p.mechID[i]) or 0
    end
    rec.msgs = { t = mT, text = mX, id = mI }
    rec.casts = { t = Copy(p.castAt, 2000), id = Copy(p.castID, 2000) }
    -- Item uses (1.10.0) and the recorder's own death times, so the report
    -- can check "Your last 10 s" against the log.
    rec.items = { t = Copy(p.itemAt, 100), id = Copy(p.itemID, 100) }
    rec.deathsAt = Copy(p.deathsAt, 40)
    -- Damage taken by ability (the meter, after the pull): ids only.
    local taken = {}
    local ts = p.dm and p.dm.takenSpells
    for k, v in pairs(type(ts) == "table" and ts or {}) do
        local id = tonumber(type(v) == "table" and (Plain(v.id) or Plain(v.spellID)) or nil)
            or tonumber(Plain(k))
        if id and #taken < 60 then taken[#taken + 1] = id end
    end
    table.sort(taken)
    rec.taken = taken
    -- Empowered casts as the client reported them.
    local emp = st.emp or {}
    local ids = {}
    for id, n in pairs(emp.ids or {}) do ids[#ids + 1] = { id, n } end
    table.sort(ids, function(a, b) return a[1] < b[1] end)
    rec.emp = { start = emp.start or 0, stop = emp.stop or 0, secret = emp.secret or 0, ids = ids }
    -- Deaths: on the pull clock (this file), on the survival module's
    -- clock, and the recap's own timestamps.
    local mm = st.mm
    rec.mmSame = (type(mm) == "table" and Plain(mm.startTime) and Plain(p.started)
        and math.abs(mm.startTime - p.started) < 1) or false
    local mmDeaths = (type(mm) == "table" and type(mm.deaths) == "table") and mm.deaths or {}
    rec.deaths = {}
    for i, t in ipairs(st.deaths or {}) do
        -- The survival module's record of the same death: the nearest by
        -- its own clock, within 3 s. None nearer means the two disagree,
        -- which is itself the finding.
        local d, best
        for _, m in ipairs(mmDeaths) do
            local mt = type(m) == "table" and Plain(m.t)
            if mt and math.abs(mt - t) <= 3 and (not best or math.abs(mt - t) < best) then
                d, best = m, math.abs(mt - t)
            end
        end
        local kb, last, n = RecapTimes(d)
        rec.deaths[i] = {
            rt = t, mt = type(d) == "table" and Plain(d.t) or nil,
            cause = type(d) == "table" and Plain(d.spellName or d.cause) or nil,
            id = type(d) == "table" and Plain(d.causeID) or nil,
            kb = kb, last = last, n = n,
        }
    end
    rec.mmDeaths = #mmDeaths
    return rec
end

local function Append(rec)
    HindsightDB = HindsightDB or {}
    local log = HindsightDB.probeLog
    if type(log) ~= "table" then log = {} HindsightDB.probeLog = log end
    log[#log + 1] = rec
    while #log > PROBE_KEEP do table.remove(log, 1) end
end
NS._ProbeAppend = Append

function NS.ProbePullEnd(p, success)
    if not (cur and cur.p == p) then return end
    local st = cur
    st.mm = st.mm or (NS.MM and NS.MM.pull)
    cur = nil
    local function write()
        if not NS.ProbeOn() then return end
        Append(NS.ProbeRecord(p, st, success))
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(PROBE_DELAY, NS.Guarded and NS.Guarded(write, "prepprobe") or write)
    else
        write()
    end
end

-- Empowered casts (Evoker): does the client report them, and readably?
local ef = CreateFrame("Frame")
local EMP = { UNIT_SPELLCAST_EMPOWER_START = "start", UNIT_SPELLCAST_EMPOWER_STOP = "stop" }
for ev in pairs(EMP) do
    if ef.RegisterUnitEvent then pcall(ef.RegisterUnitEvent, ef, ev, "player")
    else pcall(ef.RegisterEvent, ef, ev) end
end
pcall(ef.RegisterEvent, ef, "PLAYER_ENTERING_WORLD")
pcall(ef.RegisterEvent, ef, "PLAYER_LOGIN")
ef:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        if type(HindsightDB) == "table" and not NS.ProbeOn() then HindsightDB.probeLog = nil end
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then
        local _, isReload = ...
        if isReload ~= nil and not Secret(isReload) then reloaded = isReload and true or false end
        return
    end
    if not cur then return end
    local unit, _, spellID = ...
    if unit ~= "player" then return end
    local k = EMP[event]
    if not k then return end
    cur.emp[k] = cur.emp[k] + 1
    if k == "stop" then
        if spellID == nil or Secret(spellID) then
            cur.emp.secret = cur.emp.secret + 1
        else
            cur.emp.ids[spellID] = (cur.emp.ids[spellID] or 0) + 1
        end
    end
end)

-- /hind prepprobe [on | off | clear]
local function Intervals(rec)
    local by, order = {}, {}
    for i, text in ipairs(rec.stops and rec.stops.text or {}) do
        local name = text:match("^(.-)%s*%(%d+%)$") or text
        if not by[name] then by[name] = {} order[#order + 1] = name end
        local l = by[name]
        l[#l + 1] = rec.stops.t[i]
    end
    table.sort(order, function(a, b) return #by[a] > #by[b] end)
    local out = {}
    for i = 1, math.min(4, #order) do
        local l = by[order[i]]
        local lo, hi
        for j = 2, #l do
            local d = l[j] - l[j - 1]
            lo = (not lo or d < lo) and d or lo
            hi = (not hi or d > hi) and d or hi
        end
        out[#out + 1] = lo and string.format("%s %d (every %.0f-%.0fs)", order[i], #l, lo, hi)
            or string.format("%s %d", order[i], #l)
    end
    return out
end

function NS.ProbeSummary(rec)
    local lines = {}
    local function L(s) lines[#lines + 1] = s end
    L(string.format("%s: %.0fs, %s%s%s", tostring(rec.label or rec.enc or "?"), rec.dur or 0,
        rec.mod or "?", rec.kill and ", kill" or ", wipe", rec.reload and ", after a reload" or ""))
    local stops = #(rec.stops and rec.stops.t or {})
    L(string.format("  bars: %d (%d stops)%s; messages: %d", rec.bars or 0, stops,
        rec.capT and string.format(", cap reached at %.0fs", rec.capT) or "",
        #(rec.msgs and rec.msgs.t or {})))
    local iv = Intervals(rec)
    if iv[1] then L("  stops by ability: " .. table.concat(iv, "; ")) end
    L(string.format("  your casts: %d recorded; %s", #(rec.casts and rec.casts.t or {}),
        rec.castEvents and string.format("%d of %d cast events withheld",
            rec.castWithheld or 0, rec.castEvents) or "withheld not counted"))
    local e = rec.emp or {}
    if (e.start or 0) + (e.stop or 0) > 0 then
        L(string.format("  empowered: %d started, %d released (%d withheld)",
            e.start or 0, e.stop or 0, e.secret or 0))
    end
    for i, d in ipairs(rec.deaths or {}) do
        L(string.format("  death %d: %.1fs on the pull clock, %s on the survival clock%s; cause %s",
            i, d.rt or 0, d.mt and string.format("%.1fs", d.mt) or "none",
            (d.mt and d.rt) and string.format(" (%+.1fs)", d.mt - d.rt) or "",
            tostring(d.cause or "not recorded")))
    end
    if (rec.deaths and #rec.deaths or 0) > 0 then
        L("  same pull as Survival: " .. (rec.mmSame and "yes" or "NO"))
    end
    return lines
end

function NS.ProbeCommand(arg, P)
    P = P or NS.Print or print
    arg = tostring(arg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    HindsightDB = HindsightDB or {}
    if arg == "on" then
        HindsightDB.probe = true
        P("prepprobe ON: every boss pull leaves a probe copy (last " .. PROBE_KEEP
            .. "). Log combat for Warcraft Logs the same night, then run probe_report.py."
            .. " /hind prepprobe off when done: that clears the log, so export it first.")
        return
    elseif arg == "off" then
        HindsightDB.probe = nil
        HindsightDB.probeLog = nil
        P("prepprobe off, and its log cleared (it is kept only while on).")
        return
    elseif arg == "clear" then
        HindsightDB.probeLog = nil
        P("prepprobe log cleared.")
        return
    end
    local log = type(HindsightDB.probeLog) == "table" and HindsightDB.probeLog or {}
    P(string.format("prepprobe: %s, %d boss pulls logged (keeps %d). /hind prepprobe on | off | clear",
        NS.ProbeOn() and "ON" or "off", #log, PROBE_KEEP))
    local rec = log[#log]
    if not rec then
        P("  nothing logged yet" .. (NS.ProbeOn() and ": pull a boss." or ": /hind prepprobe on, then pull a boss."))
        return
    end
    P("  last pull:")
    for _, s in ipairs(NS.ProbeSummary(rec)) do P("  " .. s) end
    local bosses, deaths, long, mods = {}, 0, false, {}
    for _, r in ipairs(log) do
        if r.enc then bosses[r.enc] = true end
        deaths = deaths + #(r.deaths or {})
        if (r.dur or 0) >= 300 then long = true end
        if r.mod then mods[r.mod] = true end
    end
    local nb = 0
    for _ in pairs(bosses) do nb = nb + 1 end
    P(string.format("  so far: %d bosses, %d deaths, a 5-minute pull: %s, boss mods: %s",
        nb, deaths, long and "yes" or "not yet",
        (mods.BigWigs and "BigWigs " or "") .. (mods.DBM and "DBM " or "") .. (mods.none and "none" or "")))
end
