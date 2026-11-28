-- harness_dataage.lua
--
-- "data is not stale   -1 days old" in /hind selftest, at 10:18 on the
-- morning a reference was built (owner, 2026-10-17). DataAgeDays dates the
-- build at noon, so the morning of that day came out negative. Two screens
-- had learned to say "today"; the self test had not. The age is now never
-- below 0, and the self test says "built today".

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local printed = {}
NS.Print = function(m) printed[#printed + 1] = tostring(m) end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do print("  load error: " .. e) end

local NOW
local realTime = time
time = function(t) if t then return realTime(t) end return NOW end
local function at(y, m, d, h, mi)
    NOW = os.time({ year = y, month = m, day = d, hour = h, min = mi or 0 })
end

local meta0 = NS.ReferenceMeta
NS.ReferenceMeta = { generated = "2026-10-17", season = "season-mn-2" }

at(2026, 10, 17, 10, 18)
check("the morning it was built: 0, not -1", NS.DataAgeDays() == 0, NS.DataAgeDays())
at(2026, 10, 17, 23, 0)
check("that evening: 0", NS.DataAgeDays() == 0, NS.DataAgeDays())
at(2026, 10, 18, 13, 0)
check("next afternoon: 1", NS.DataAgeDays() == 1, NS.DataAgeDays())
at(2026, 11, 8, 13, 0)
check("three weeks on: 22", NS.DataAgeDays() == 22, NS.DataAgeDays())
at(2026, 10, 14, 9, 0)
check("dated ahead of the client clock: 0", NS.DataAgeDays() == 0, NS.DataAgeDays())

local function selftestLine()
    printed = {}
    local realPrint = print
    print = function(...)
        local t = {}
        for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
        printed[#printed + 1] = table.concat(t, " ")
    end
    pcall(NS.SelfTest)
    print = realPrint
    for _, l in ipairs(printed) do
        if l:find("data is not stale", 1, true) then return l end
    end
end
at(2026, 10, 17, 10, 18)
local l = selftestLine() or ""
check("self test says built today", l:find("built today", 1, true) ~= nil, l)
check("and never a negative age", not l:find("-%d+ day"), l)
at(2026, 10, 18, 13, 0)
l = selftestLine() or ""
check("one day: '1 day old'", l:find("1 day old", 1, true) ~= nil and not l:find("days", 1, true), l)
at(2026, 10, 22, 13, 0)
l = selftestLine() or ""
check("five days: '5 days old'", l:find("5 days old", 1, true) ~= nil, l)

-- 14.7 (judge 2026-11-20): the age counts CALENDAR days. Settings on
-- 11-20 at 11:16 read "1 day old" for data from 11-18 (screenshot 01):
-- whole days from noon of the build date, floored. The clock here is
-- injected - time() and date() both - and its zone is the harness's own,
-- so the clock-change case runs the same on any machine and in any TZ.
print("14.7: calendar days, with an injected clock")
do
    -- days from 1970-01-01 for a civil date (Howard Hinnant's algorithm)
    local function civil(y, m, d)
        if m <= 2 then y = y - 1 end
        local era = math.floor(y / 400)
        local yoe = y - era * 400
        local mp = (m + 9) % 12
        local doy = math.floor((153 * mp + 2) / 5) + d - 1
        local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
        return era * 146097 + doe - 719468
    end
    local function fromDays(z)
        z = z + 719468
        local era = math.floor(z / 146097)
        local doe = z - era * 146097
        local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524)
            - math.floor(doe / 146096)) / 365)
        local y = yoe + era * 400
        local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
        local mp = math.floor((5 * doy + 2) / 153)
        local d = doy - math.floor((153 * mp + 2) / 5) + 1
        local m = mp < 10 and mp + 3 or mp - 9
        if m <= 2 then y = y + 1 end
        return y, m, d
    end
    -- the zone: local = UTC + 0 until 2026-03-09 02:00 local, then + 1 h
    -- (a spring-forward clock change between two noons)
    local CHANGE = civil(2026, 3, 9) * 86400 + 2 * 3600
    local function localToEpoch(t)
        local ls = civil(t.year, t.month, t.day) * 86400
            + (t.hour or 12) * 3600 + (t.min or 0) * 60 + (t.sec or 0)
        return ls >= CHANGE and ls - 3600 or ls
    end
    local function epochToLocal(s)
        local ls = s >= CHANGE - 3600 and s + 3600 or s
        local days = math.floor(ls / 86400)
        local r = ls - days * 86400
        local y, m, d = fromDays(days)
        return { year = y, month = m, day = d, hour = math.floor(r / 3600),
                 min = math.floor((r % 3600) / 60), sec = r % 60, isdst = ls ~= s }
    end
    local NOWF
    local realDate = date
    time = function(t) if t then return localToEpoch(t) end return NOWF end
    date = function(fmt, s)
        if fmt == "*t" then return epochToLocal(s or NOWF) end
        return realDate(fmt, s)
    end
    local function clock(y, m, d, h, mi)
        NOWF = localToEpoch({ year = y, month = m, day = d, hour = h, min = mi })
    end
    NS.ReferenceMeta = { generated = "2026-11-18", season = "season-mn-2" }
    clock(2026, 11, 20, 11, 16)
    check("generated 11-18, clock 11-20 11:16: 2 (screenshot 01 read 1)",
        NS.DataAgeDays() == 2, NS.DataAgeDays())
    clock(2026, 11, 19, 23, 59)
    check("clock 11-19 23:59: 1", NS.DataAgeDays() == 1, NS.DataAgeDays())
    clock(2026, 11, 18, 8, 0)
    check("clock 11-18 08:00: 0 (today)", NS.DataAgeDays() == 0, NS.DataAgeDays())
    NS.ReferenceMeta = { generated = "2026-03-08", season = "season-mn-2" }
    clock(2026, 3, 9, 10, 0)
    check("generated 03-08, clock 03-09 10:00 across a clock change: 1",
        NS.DataAgeDays() == 1, NS.DataAgeDays())
    -- the fixture's clock change is real: those two noons are 23 h apart
    check("(the injected zone does change its clock)",
        time({ year = 2026, month = 3, day = 9, hour = 12 })
        - time({ year = 2026, month = 3, day = 8, hour = 12 }) == 23 * 3600)
    date = realDate
end

NS.ReferenceMeta = meta0
time = realTime
print(failed == 0 and "harness_dataage: PASS" or ("harness_dataage: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
