-- perf.lua <fixture.fix> <fixture dir>
--
-- WHAT THE ADDON COSTS, OFFLINE (the owner's performance task, Dec 27).
-- specsim.lua replays one fixture's pull through the real addon; this runs
-- it with timers and allocation counters around it, and prints P lines
-- for tools/perf_report.py. Not a harness (no "harness_" prefix) and not
-- a check: numbers only. Nothing in the addon is changed.
--
--   P file <name> <compile ms> <run ms> <KB kept>   each .toc file, loaded
--                                                    as the game does for
--                                                    the fixture's class
--   P load <ms> <KB>                                 all of them, after login
--   P ev <event> <n> <total ms> <max ms> <KB>        the replay's events, the
--                                                    frames that registered it
--   P handler <event> <file> <n> <total ms> <KB>     one frame's handler
--   P after-call <file:line> <n>                     who called C_Timer.After
--   P tick <interval s> <n> <total ms> <KB>          a ticker's function,
--                                                    run every interval of
--                                                    the pull
--   P after <ms> <KB>                                ENCOUNTER_END
--   P timer <n> <total ms> <max ms> <KB>             the C_Timer.After work
--                                                    queued by the pull, run
--   P draw <tab> <view> <ms> <frames> <regions> <KB> each page drawn, in order
--   P sv <table> <bytes>                             each saved table, as
--                                                    the client writes it
--   P pull <field> <bytes>                           the pull's own record
--
-- The clock is os.clock (1 ms steps on Windows): a single event reads 0;
-- the totals over a pull are what to read. KB is what Lua allocated, with
-- the collector stopped from login to the end, so it counts churn.

local clock = os.clock
local out = {}
local function P(...)
    local t = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        t[#t + 1] = (type(v) == "number") and string.format("%.3f", v) or tostring(v)
    end
    out[#out + 1] = "P " .. table.concat(t, " ")
end

-- the game loads one class's data: the fixture's
for line in io.lines(arg[1]) do
    local key = line:match("^spec %d+ (%S+)$")
    if key then SWEEP_ONE_CLASS = key:match("^(.-):"):gsub("_", ""):upper() end
end

-- every addon file: compile and run, timed, and what it keeps
local realLoadfile = loadfile
local files, loadT0 = {}, nil
-- which events each frame registered, and the file that made it: the
-- stub hands every event to every frame; the game only to those that
-- registered it, so only those are timed
local wrapped = false
local function trackFrames()
    if wrapped then return end
    wrapped = true
    local realCF = CreateFrame
    CreateFrame = function(...)
        local fr = realCF(...)
        local info = debug.getinfo(2, "S")
        local src = info and info.short_src and info.short_src:match("([^/\\]+%.lua)") or "?"
        local evs = {}
        rawset(fr, "__perfSrc", src)
        rawset(fr, "__perfEv", evs)
        rawset(fr, "RegisterEvent", function(_, e) evs[e] = true; return true end)
        rawset(fr, "RegisterUnitEvent", function(_, e) evs[e] = true; return true end)
        rawset(fr, "UnregisterEvent", function(_, e) evs[e] = nil end)
        rawset(fr, "UnregisterAllEvents", function() for k in pairs(evs) do evs[k] = nil end end)
        rawset(fr, "IsEventRegistered", function(_, e) return evs[e] == true end)
        return fr
    end
end
loadfile = function(path, ...)
    if type(path) ~= "string" or not path:match("^Hindsight/[^/]+%.lua$") then return realLoadfile(path, ...) end
    trackFrames()
    local t0 = clock()
    local f, e = realLoadfile(path, ...)
    local tc = clock() - t0
    if not f then return f, e end
    loadT0 = loadT0 or t0
    local name = path:match("([^/]+)$")
    return function(...)
        collectgarbage("collect")
        local m0 = collectgarbage("count")
        local t1 = clock()
        local r = { f(...) }
        local tr = clock() - t1
        f = nil
        collectgarbage("collect")
        files[#files + 1] = { name, tc * 1000, tr * 1000, collectgarbage("count") - m0 }
        return unpack(r)
    end
end

local realDofile = dofile
local hooked = false
dofile = function(fname, ...)
    if fname ~= "sweepstub.lua" or hooked then return realDofile(fname, ...) end
    hooked = true
    collectgarbage("collect")
    local m0 = collectgarbage("count")
    local r = { realDofile(fname, ...) }
    loadfile = realLoadfile
    local S, NS = SWEEP, SWEEP.NS
    -- login, as specsim fires it, counted in the load
    local fire = S.fire
    local loginDone = false
    -- the timers: queued, run after the pull; a ticker's function runs
    -- every interval of the pull
    local queue, tickers = {}, {}
    S.M.set("C_Timer", {
        After = function(_, fn)
            queue[#queue + 1] = fn
            local info = debug.getinfo(2, "Sl")
            local k = info and ((info.short_src or "?"):match("([^/\\]+%.lua)") or "?") .. ":" .. tostring(info.currentline) or "?"
            PERF_AFTER[k] = (PERF_AFTER[k] or 0) + 1
        end,
        NewTicker = function(s, fn)
            local tk = { s = tonumber(s) or 1, fn = fn, n = 0, t = 0, kb = 0, on = true }
            tk.Cancel = function() tk.on = false end
            tickers[#tickers + 1] = tk
            return tk
        end,
        NewTimer = function(_, fn) queue[#queue + 1] = fn; return { Cancel = function() end } end,
    })
    local ev, inPull, lastT = {}, false, nil
    local function runTickers(now)
        if not lastT then lastT = now return end
        for _, tk in ipairs(tickers) do
            if tk.on then
                tk.acc = (tk.acc or 0) + (now - lastT)
                while tk.on and tk.acc >= tk.s do
                    tk.acc = tk.acc - tk.s
                    local g0, t0 = collectgarbage("count"), clock()
                    pcall(tk.fn, tk)
                    tk.t, tk.kb, tk.n = tk.t + clock() - t0, tk.kb + collectgarbage("count") - g0, tk.n + 1
                end
            end
        end
        lastT = now
    end
    S.fire = function(e, ...)
        if not loginDone and e ~= "ADDON_LOADED" and e ~= "PLAYER_LOGIN" and e ~= "PLAYER_ENTERING_WORLD"
            and e ~= "PLAYER_ALIVE" then
            loginDone = true
            local m = collectgarbage("count")
            P("load", (clock() - (loadT0 or 0)) * 1000, m - m0)
            collectgarbage("collect")
            collectgarbage("stop")
        end
        if e == "ENCOUNTER_START" then inPull = true end
        -- the frames that registered it, each timed; an addon frame that
        -- did not register it is skipped, as the game skips it; a frame
        -- the stub made before the addon still sees it, untimed
        local dt, dg = 0, 0
        for _, fr in ipairs(S.frames) do
            local h = fr.scripts and fr.scripts.OnEvent
            if h then
                local reg = rawget(fr, "__perfEv")
                if reg and reg[e] then
                    local g0, t0 = collectgarbage("count"), clock()
                    pcall(h, fr, e, ...)
                    local d, g = (clock() - t0) * 1000, collectgarbage("count") - g0
                    dt, dg = dt + d, dg + g
                    local key = e .. " " .. tostring(rawget(fr, "__perfSrc"))
                    local x = PERF_HANDLER[key] or { n = 0, t = 0, kb = 0 }
                    PERF_HANDLER[key] = x
                    x.n, x.t, x.kb = x.n + 1, x.t + d, x.kb + g
                elseif not reg then
                    pcall(h, fr, e, ...)
                end
            end
        end
        if e == "ENCOUNTER_END" then
            inPull = false
            P("after", dt, dg)
            -- what the pull queued, run now
            local n, tt, mx, kb = 0, 0, 0, 0
            local i = 1
            while i <= #queue and i <= 500 do
                local fn = queue[i]
                local g1, t1 = collectgarbage("count"), clock()
                pcall(fn)
                local d = (clock() - t1) * 1000
                n, tt, mx, kb = n + 1, tt + d, math.max(mx, d), kb + collectgarbage("count") - g1
                i = i + 1
            end
            queue = {}
            P("timer", n, tt, mx, kb)
        else
            local x = ev[e] or { n = 0, t = 0, mx = 0, kb = 0 }
            ev[e] = x
            x.n, x.t, x.mx, x.kb = x.n + 1, x.t + dt, math.max(x.mx, dt), x.kb + dg
        end
        if inPull then
            local now = GetTime and GetTime() or 0
            runTickers(now)
        end
    end
    -- every page drawn: time, frames and regions made, KB
    local realRI = NS.RefreshInner
    NS.RefreshInner = function(...)
        local f0, w0 = #S.frames, #S.widgets
        local g0, t0 = collectgarbage("count"), clock()
        local res = { realRI(...) }
        P("draw", tostring(NS.activeTab), tostring(HindsightCharDB and HindsightCharDB.view),
            (clock() - t0) * 1000, #S.frames - f0, #S.widgets - w0 - (#S.frames - f0), collectgarbage("count") - g0)
        return unpack(res)
    end
    PERF_EV, PERF_TICK = ev, tickers
    return unpack(r)
end

-- the client's SavedVariables format, near enough: ["key"] = value,\n
local function size(v, depth)
    local tv = type(v)
    if tv == "string" then return #string.format("%q", v) end
    if tv == "number" then return #tostring(v) end
    if tv == "boolean" then return tv and 4 or 5 end
    if tv ~= "table" then return 3 end
    local n = 2 + depth
    for k, x in pairs(v) do
        n = n + depth + 1 + ((type(k) == "string") and (#k + 6) or (#tostring(k) + 2)) + 3 + size(x, depth + 1) + 2
    end
    return n
end
PERF_SIZE = size

PERF_HANDLER, PERF_AFTER = {}, {}
local realExit = os.exit
local function finish()
    for _, f in ipairs(files) do P("file", f[1], f[2], f[3], f[4]) end
    local names = {}
    for k in pairs(PERF_EV or {}) do names[#names + 1] = k end
    table.sort(names)
    for _, k in ipairs(names) do
        local x = PERF_EV[k]
        P("ev", k, x.n, x.t, x.mx, x.kb)
    end
    for _, tk in ipairs(PERF_TICK or {}) do P("tick", tk.s, tk.n, tk.t * 1000, tk.kb) end
    local hs = {}
    for k in pairs(PERF_HANDLER) do hs[#hs + 1] = k end
    table.sort(hs)
    for _, k in ipairs(hs) do
        local x = PERF_HANDLER[k]
        P("handler", k, x.n, x.t, x.kb)
    end
    local as = {}
    for k in pairs(PERF_AFTER) do as[#as + 1] = k end
    table.sort(as)
    for _, k in ipairs(as) do P("after-call", k, PERF_AFTER[k]) end
    for _, t in ipairs({ "HindsightDB", "HindsightCharDB", "MythicMirrorDB", "MythicMirrorCharDB" }) do
        local v = rawget(_G, t)
        if type(v) == "table" then P("sv", t, size(v, 1)) end
    end
    local lp = type(HindsightCharDB) == "table" and HindsightCharDB.lastPull
    if type(lp) == "table" then
        local ks = {}
        for k in pairs(lp) do ks[#ks + 1] = k end
        table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
        for _, k in ipairs(ks) do P("pull", tostring(k), size(lp[k], 3)) end
    end
    io.write(table.concat(out, "\n"), "\n")
end
os.exit = function(...) finish(); return realExit(...) end

-- specsim's own lines are not ours
print = function() end
local realWrite = io.write
io.write = function(...) return realWrite(...) end
realDofile("specsim.lua")
finish()
