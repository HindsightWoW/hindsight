-- harness_mituptime.lua
--
-- Mitigation uptime, the primary tank measure - and until now something
-- the addon could not compute at all. There is no UNIT_AURA
-- registration anywhere in the codebase, and MitLog only records spells
-- the player put in their own defensives list. The reference has
-- carried mitigation uptime since the last rebuild with nothing able to
-- compare against it.
--
-- Sampled rather than event-driven: miss one aura-removal event and the
-- buff reads as up until the next one, overstating by an unbounded
-- amount with no trace. Sampling is wrong by at most one interval per
-- transition and the error does not accumulate.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

-- A controllable ticker: nothing fires until the test says so.
local ticks = {}
M.set("C_Timer", {
    NewTicker = function(_, fn)
        local t = { fn = fn, cancelled = false }
        t.Cancel = function(self) (self or t).cancelled = true end
        ticks[#ticks + 1] = t
        return t
    end,
})

local UP = {}
local COMBAT = false
M.set("InCombatLockdown", function() return COMBAT end)
-- THE TWO APIS FAIL DIFFERENTLY, and the stub has to reproduce that or
-- it tests a client that does not exist. Live 12.x behaviour, observed:
-- in combat GetAuraDataByIndex RAISES, while GetPlayerAuraBySpellID
-- quietly returns nil. The quiet one is what the sampler reads, so a
-- stub that raised from both would have passed a fix that does not
-- work.
-- ENUMERATION IS WHAT THE CLIENT ANSWERS.
--
-- GetPlayerAuraBySpellID(192081) returns nil on live 12.1 while
-- GetAuraDataByIndex lists that exact aura by that exact id on the same
-- character in the same second. The stub reproduces that, because a
-- stub where the by-id call worked would pass code that cannot measure
-- anything on a real client - and did, for four rounds.
local REFUSE = false
M.set("C_UnitAuras", {
    GetPlayerAuraBySpellID = function() return nil end,   -- never answers
    GetAuraDataByIndex = function(_, i)
        if REFUSE then
            error("GetAuraDataByIndex(): Auras cannot be accessed"
                .. " when secret while tainted by 'Hindsight'")
        end
        local list = {}
        for id in pairs(UP) do
            if UP[id] then list[#list + 1] = id end
        end
        table.sort(list)
        local id = list[i]
        return id and { spellId = id, name = "aura " .. id } or nil
    end,
})

-- Mitigation.lua uses NS.Guarded, which Core.lua defines, so Core has
-- to load first. Its own talent lookups need a config id to exist.
M.set("C_ClassTalents", {
    GetActiveConfigID = function() return 77 end,
    GetActiveHeroTalentSpec = function() return 19 end,
})
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Mitigation.lua" })
assert(type(NS.StartMitigationUptime) == "function")

local function run(n)
    local t = ticks[#ticks]
    for _ = 1, n do t.fn() end
end

print("nothing to watch, nothing started")
-- A spec with no mitigation buttons must not leave a ticker running.
check("no buttons", NS.StartMitigationUptime(nil), false)
check("empty table", NS.StartMitigationUptime({}), false)
check("no reading", NS.MitigationUptime(), nil)

print("uptime is a fraction of the samples taken")
check("started", NS.StartMitigationUptime({ ["2565"] = { 132404 } }), true)
UP[132404] = true;  run(60)
UP[132404] = false; run(40)
local up, secs = NS.MitigationUptime()
check("60 of 100 samples", up["2565"], 0.6)
check("seconds reported", secs, 20.0)

print("the by-id API is not consulted at all")
-- It is stubbed to always return nil, so any result above proves the
-- sampler enumerated instead of asking by id.
check("measured anyway", up["2565"], 0.6)

print("the AURA is queried, the BUTTON is reported")
-- Shield Block the cast is 2565 and the buff is 132404. Asking the
-- client about 2565 returns nothing, forever. The generator measured
-- the reference against the aura and shipped the map so this side does
-- not keep a second copy of it.
check("keyed on the button", up["2565"] ~= nil, true)
check("not on the aura", up["132404"], nil)

print("one button under two aura ids is one buff")
-- Celestial Brew resolves to two client ids. Counting both would let a
-- sample exceed 100%.
NS.StartMitigationUptime({ ["322507"] = { 322507, 425965 } })
UP[322507], UP[425965] = true, true
run(50)
up = NS.MitigationUptime()
check("never over 100%", up["322507"], 1.0)

print("a button with no aura list asks about itself")
-- For most specs the cast and the buff are one spell. Dropping those
-- would measure fewer buttons than the reference did.
UP[192081] = true
NS.StartMitigationUptime({ ["192081"] = {} })
run(20)
up = NS.MitigationUptime()
check("Ironfur measured", up["192081"], 1.0)

print("too few samples is nil, never zero")
-- A sampler that barely ran and a tank who pressed nothing are
-- different facts. Reporting 0% for the first invents a failure.
NS.StartMitigationUptime({ ["2565"] = { 132404 } })
run(5)
check("under the floor", NS.MitigationUptime(), nil)

print("stopping cancels the ticker")
NS.StartMitigationUptime({ ["2565"] = { 132404 } })
local t = ticks[#ticks]
NS.StopMitigationUptime()
check("cancelled", t.cancelled, true)

print("a refused client is reported, never scored as zero")
-- THE ONE THAT MATTERS. On 12.x auras are secret in combat and refused
-- to a tainted caller, which every addon of this size is. Collapsed to
-- a boolean, that produced 0% uptime against a reference of 88% - a
-- confident wrong answer on the measure the tank comparison leads
-- with, and the exact failure this project exists to eliminate.
REFUSE = false
UP[132404] = true
NS.StartMitigationUptime({ ["2565"] = { 132404 } })
run(30)
local u = NS.MitigationUptime()
check("measuring while allowed", u["2565"], 1.0)

REFUSE = true
run(5)
local got, why = NS.MitigationUptime()
check("nothing returned", got, nil)
check("and it says why", (why or ""):find("secret", 1, true) ~= nil, true)

-- The failure this replaces: the quiet API returning nil looks exactly
-- like the buff being down, so without the canary the sampler counts
-- happily and reports a real-looking zero.
check("not a plausible zero", got, nil)

-- Samples taken BEFORE the refusal are discarded with the rest.
-- Reporting 100% from the first three seconds of a five-minute pull
-- would be a different confident wrong answer.
check("partial samples not salvaged", got, nil)

print("a refusal stops the ticker rather than spinning")
REFUSE = true
NS.StartMitigationUptime({ ["2565"] = { 132404 } })
local before = ticks[#ticks]
before.fn()
check("cancelled on refusal", before.cancelled, true)
REFUSE = false

print("out of combat only (owner's test, Dec 26)")
-- In combat UNIT_AURA fired 163 times and GetAuraDataByIndex("player",
-- 1, "HELPFUL") returned nothing every time: no error, an empty list.
-- The stub's refusal above is the loud failure; this is the quiet one,
-- and counted it is a 0% that looks real.
COMBAT = true
local okc, whyc = NS.StartMitigationUptime({ ["2565"] = { 132404 } })
check("won't start in combat", okc, false)
check("and says why", (whyc or ""):find("in combat", 1, true) ~= nil, true)
check("nothing to read", NS.MitigationUptime(), nil)
COMBAT = false
UP[132404] = true
NS.StartMitigationUptime({ ["2565"] = { 132404 } })
local live = ticks[#ticks]
run(30)
COMBAT, UP[132404] = true, false   -- combat begins; the list goes empty
run(30)
local gotc, whyc2 = NS.MitigationUptime()
check("combat began: no reading, never a 0%", gotc, nil)
check("the reason is combat", whyc2, "in combat: the game hides your buffs")
check("the ticker stopped", live.cancelled, true)
COMBAT = false
local rsrc = io.open("Hindsight/Rotation.lua"):read("*a")
check("a pull never starts the sampler", rsrc:find("StartMitigationUptime", 1, true), nil)
check("nor saves its figures", rsrc:find("mitigationBlocked", 1, true), nil)

print("the compare path has a cast-rate fallback")
-- Uptime is unmeasurable in combat on 12.x, so the tank comparison
-- scores presses instead. Cast rate is exact on both sides: the addon
-- counts the player's casts and the reference carries the field's rate
-- for the same id. Weaker evidence - pressing Ironfur as often as the
-- field does not prove it was spaced well - but it catches the case
-- that matters, which is barely pressing it at all.
local src = io.open("Hindsight/Rotation.lua"):read("*a")
check("fallback exists", src:find("mitigationRate", 1, true) ~= nil, true)
check("it is not scored as uptime",
    src:find("insteadOfUptime", 1, true) ~= nil, true)
check("the withdrawn card still says why",
    src:find("mitigationWhy", 1, true) ~= nil, true)

print(failed == 0 and "harness_mituptime: all passed"
    or ("harness_mituptime: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
