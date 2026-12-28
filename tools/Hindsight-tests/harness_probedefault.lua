-- harness_probedefault.lua
--
-- THE PROBE IS OFF FOR EVERY PLAYER (owner, Dec 27: probeLog was 338 KB of
-- HindsightDB on a file where it had been left on). The probe (Probe.lua,
-- debug logging for probe_report.py) is on only after its own command,
-- /hind prepprobe on; turning it off clears probeLog. Checked from a fresh
-- SavedVariables, through the real addon:
--   * a fresh HindsightDB has no probe flag and no log, and a boss pull
--     leaves none
--   * no other /hind command turns it on, and no file but Probe.lua's own
--     command ever sets the flag
--   * on: a boss pull leaves its record, at most 60 kept
--   * off: the flag and the whole log go
--   * a login with the probe off drops a log left saved; with it on, the
--     log stays

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local quiet = function() end
local function slash(s) print = quiet; pcall(SlashCmdList.HINDSIGHT, s); print = P.realPrint end
-- C_Timer runs its function at once here, so a pull's probe record is
-- written when the pull ends (Probe.lua waits 6 s for the death recap)
local realTimer = C_Timer
C_Timer = { After = function(_, fn) fn() end, NewTicker = realTimer.NewTicker, NewTimer = realTimer.NewTimer }
local function bossPull()
    local p = { kind = "boss", started = 0, stop = 200, duration = 200, counts = {}, seq = {}, gaps = {} }
    NS.ProbePullStart(p, 16)
    NS.ProbePullEnd(p, true)
end
local function logN() return type(HindsightDB.probeLog) == "table" and #HindsightDB.probeLog or 0 end

print("a fresh SavedVariables")
check("HindsightDB has no probe flag", HindsightDB.probe == nil, tostring(HindsightDB.probe))
check("the probe is off", NS.ProbeOn() == false)
check("and there is no probe log", HindsightDB.probeLog == nil)
bossPull()
check("a boss pull leaves no probe log", HindsightDB.probeLog == nil, logN())

print("no other command turns it on")
for _, c in ipairs({ "debug", "debug", "cds", "perf", "help", "mmdebug", "demo healer", "demo off",
        "prepprobe", "prepprobe clear", "prepprobe off" }) do
    slash(c)
    check("/hind " .. c .. ": still off", NS.ProbeOn() == false and HindsightDB.probe ~= true)
end
bossPull()
check("and a boss pull still leaves no log", HindsightDB.probeLog == nil, logN())
-- the source: the flag is set to true in one place only, the command
do
    local sets = {}
    local toc = assert(io.open("Hindsight/Hindsight.toc", "r"))
    for line in toc:lines() do
        line = line:gsub("\r", "")
        if line:match("%.lua$") and not line:match("^#") then
            local f = io.open("Hindsight/" .. line, "r")
            if f then
                local n = 0
                for l in f:lines() do
                    n = n + 1
                    if l:match("[%.%[\"]probe[\"%]]?%s*=%s*true") then sets[#sets + 1] = line .. ":" .. n end
                end
                f:close()
            end
        end
    end
    toc:close()
    check("only Probe.lua's command sets the probe flag", #sets == 1 and sets[1]:match("^Probe%.lua:") ~= nil,
        table.concat(sets, ", "))
end

print("/hind prepprobe on, then off")
slash("prepprobe on")
check("on", NS.ProbeOn() == true)
bossPull()
check("a boss pull leaves its record", logN() == 1, logN())
for _ = 1, 70 do NS._ProbeAppend({ enc = 1 }) end
check("at most 60 kept", logN() == 60, logN())
slash("prepprobe off")
check("off", NS.ProbeOn() == false and HindsightDB.probe == nil, tostring(HindsightDB.probe))
check("and the log is cleared", HindsightDB.probeLog == nil, logN())

print("at login")
HindsightDB.probeLog = { { enc = 1 }, { enc = 2 } }
print = quiet; P.S.fire("PLAYER_LOGIN"); print = P.realPrint
check("with the probe off, a saved log is dropped", HindsightDB.probeLog == nil, logN())
HindsightDB.probe = true
HindsightDB.probeLog = { { enc = 1 }, { enc = 2 } }
print = quiet; P.S.fire("PLAYER_LOGIN"); print = P.realPrint
check("with it on, the log stays", logN() == 2, logN())
slash("prepprobe off")

C_Timer = realTimer
P.done("harness_probedefault")
