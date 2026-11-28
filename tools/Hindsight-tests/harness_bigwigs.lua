-- harness_bigwigs.lua
--
-- BIGWIGS MESSAGES REACH THE TIMELINE (1.9.0).
--
-- A live raid pull (The Coiled Altar): /hind mechprobe counted 4
-- BigWigs_Message (first: key 1282487, "Pools") while the recorder kept 0.
-- The real handler and a diagnostic counter were both registered for
-- BigWigs_Message under the SAME subscriber table, and BigWigs' callback
-- registry keeps one callback per subscriber and event: the counter
-- replaced the handler. This stub keeps BigWigs' rule.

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

-- BigWigs' loader: one callback per (subscriber, event); a second
-- registration by the same subscriber replaces the first.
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

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
check("the boss mods are hooked", type(NS.HookBossMods) == "function")
NS.HookBossMods()
NS.pull = { kind = "boss", started = (GetTime and GetTime() or 0) - 30, counts = {}, gaps = {}, seq = {} }
send("BigWigs_Message", {}, 1282487, "Pools", "red", 136070)
local p = NS.pull
check("a BigWigs message becomes a boss-ability tick",
    p.mechAt and #p.mechAt == 1 and p.mechName[1] == "Pools", p.mechAt and #p.mechAt or 0)
check("with its spell id, for the game's own tooltip",
    p.mechID and p.mechID[1] == 1282487, p.mechID and p.mechID[1])
check("and the diagnostic still counts it",
    NS.bwProbe and NS.bwProbe.count and NS.bwProbe.count.BigWigs_Message == 1,
    NS.bwProbe and NS.bwProbe.count and NS.bwProbe.count.BigWigs_Message)

-- TIMER BARS, RECORDED FOR THE PROBE (1.9.1). Before bars become ticks,
-- the pull keeps every bar BigWigs starts or stops - time and each value
-- as plain text, secrets never stored - so /hind mechprobe can show
-- whether a bar restarts at each cast.
send("BigWigs_StartBar", {}, 1282487, "Pools", 30, 136070)
send("BigWigs_Timer", {}, 1299296, "Grim Guillotine", 45)
send("BigWigs_StopBar", {}, "Pools")
local bars = p.bwBars or {}
check("each bar is recorded on the pull", #bars == 3, #bars)
local b1 = bars[1] or {}
check("with its time and values as text", b1.ev == "BigWigs_StartBar"
    and b1.a and b1.a[2] == "1282487" and b1.a[3] == "Pools" and b1.a[4] == "30"
    and math.abs((b1.t or -1) - 30) < 2, b1.a and table.concat(b1.a, ","))
check("a stopped bar is recorded too", bars[3] and bars[3].ev == "BigWigs_StopBar")
check("and the message still becomes a tick (subscribers do not collide)",
    p.mechAt and #p.mechAt == 1)
-- The diagnostic counter listens to the SAME bar events under its own
-- subscriber; sharing one would make one silently replace the other.
check("and the diagnostic still counts the bars",
    NS.bwProbe.count.BigWigs_StartBar == 1 and NS.bwProbe.count.BigWigs_Timer == 1,
    tostring(NS.bwProbe.count.BigWigs_StartBar))
_G.issecretvalue = function(v) return v == "SECRET" end
send("BigWigs_StartBar", {}, "SECRET", "Hidden", 20)
local last = p.bwBars[#p.bwBars]
check("a secret value is written as 'secret', never stored",
    last.a[2] == "secret" and last.a[3] == "Hidden", last.a[2])
_G.issecretvalue = nil
local probe = {}
NS.PostPullProbe(function(m) probe[#probe + 1] = m end, p)
local pt = table.concat(probe, "\n")
check("mechprobe lists the bars", pt:find("BigWigs bars", 1, true) ~= nil
    and pt:find("Pools", 1, true) ~= nil, pt:sub(1, 200))

-- BAR STOPS AS TICKS (1.9.1). A live Nymrissa pull: StartBar almost never
-- fires (bars follow Blizzard's timeline), but StopBar does, as each bar
-- ends - "Abyssal Rain (1)" 8.0s, "(2)" 41.0s; "Tank Hit (1)" at exactly
-- the first timeline event's duration (27). Cancellations are dropped: the
-- end of the pull, three or more within a quarter second, utility bars,
-- and a bar a message already named within 3s.
do
    check("BarTicks is reachable", type(NS.BarTicks) == "function")
    local function stop(t, text) return { t = t, ev = "BigWigs_StopBar", a = { "table", text } } end
    local pull = {
        duration = 240,
        mechAt = { 27.4 }, mechName = { "Tank Hit" },
        bwBars = {
            stop(8.0, "Abyssal Rain (1)"), stop(27.0, "Tank Hit (1)"), stop(41.0, "Abyssal Rain (2)"),
            stop(50.0, "Respawn"),
            stop(100.0, "Frost Orb (3)"), stop(100.1, "Chilling Frost (2)"), stop(100.2, "Adds (2)"),
            stop(239.6, "Abyssal Rain (7)"),
            { t = 60, ev = "BigWigs_StartBar", a = { "table", "nil", "Abyssal Rain", "33" } },
        } }
    local ticks = type(NS.BarTicks) == "function" and NS.BarTicks(pull) or {}
    local got = {}
    for _, k in ipairs(ticks) do got[#got + 1] = string.format("%.0f %s %d", k.t, k.name, k.n or 0) end
    check("real bar stops become named ticks, with their cast number",
        table.concat(got, "; ") == "8 Abyssal Rain 1; 41 Abyssal Rain 2", table.concat(got, "; "))
end

print(fails == 0 and "harness_bigwigs: all passed" or ("harness_bigwigs: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
