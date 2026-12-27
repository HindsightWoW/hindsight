-- harness_mituptime.lua
--
-- Mitigation uptime cannot be measured in combat on 12.x (the game hides
-- your buffs), so the tank comparison scores presses instead.
--
-- REMOVED (cleanup 2): the out-of-combat uptime sampler
-- (NS.StartMitigationUptime / StopMitigationUptime / MitigationUptime) and
-- its checks. Nothing but this harness ever started it. The checks below,
-- that a pull never starts it and the cast-rate fallback stands, stay.

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

print("a pull never measures uptime")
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
