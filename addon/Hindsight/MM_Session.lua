-- MythicMirror Session.lua
-- Prog pace analytics: pulls/hour, downtime between pulls, fatigue
-- trend. Pure timestamp math on the chronological pull log — no
-- combat data involved.

local ADDON_NAME, ROOT = ...
-- MythicMirror runs inside Hindsight under its own namespace, so both
-- halves keep their own function names and neither can shadow the other.
ROOT.MM = ROOT.MM or {}
local NS = ROOT.MM
NS.ROOT = ROOT
-- a new session after 3 hours or more between pulls: one raid night, the
-- same rule as Core's NS.SESSION_GAP (owner, Dec 25)
local SESSION_GAP = 3 * 3600

-- Walk backward from the end of the log to the first pull of the
-- latest session. One definition of "session", used everywhere.
local function SessionStart(log)
    local first = #log
    while first > 1 and (log[first].ts - log[first - 1].endTs) < SESSION_GAP do
        first = first - 1
    end
    return first
end

-- Structured pace numbers for the popup (latest session)
-- [1.10.4] "Nov 24" for a clock time that is not today, nil for today
-- (the Overview's "Last pull on this boss" row). Here, beside the other
-- session dating, so the UI files keep no clock of their own.
function NS.DayLabelIfNotToday(ts)
    if not ts or ts < 1e9 then return nil end
    if date("%Y-%m-%d", ts) == date("%Y-%m-%d") then return nil end
    return (date("%b", ts) or "") .. " " .. ((date("%d", ts) or ""):gsub("^0", ""))
end

-- list: one session's pulls, oldest first ({ ts = start, endTs, dur }),
-- when the caller draws a session of its own (Coach Summary's Deep dive:
-- the chart's, owner, Dec 28); nil: the session log's latest session
function NS.SessionPace(list)
    local log = list
    if log == nil then
        log = NS.Hist().sessionLog
        if NS.CountedPulls then log = NS.CountedPulls(log) end   -- [B 1.10.3] B8
    end
    if not log or #log < 2 then return nil end
    local first = (list ~= nil) and 1 or SessionStart(log)
    if #log - first < 1 then return nil end

    local combatTime, downSum, downN = 0, 0, 0
    for i = first, #log do
        combatTime = combatTime + (log[i].dur or 0)
        if i > first then
            downSum = downSum + (log[i].ts - log[i - 1].endTs)
            downN = downN + 1
        end
    end
    local wall = log[#log].endTs - log[first].ts
    return {
        pulls = #log - first + 1,
        avgDown = downN > 0 and (downSum / downN) or nil,
        combatPct = wall > 0 and (100 * combatTime / wall) or nil,
        -- [B 1.10.3 fix2] F6: when the session was, so the Overview can
        -- tell tonight's from an earlier one: today = its last pull ended
        -- today; dateLabel = the day it started, "NOV 16"
        startTs = log[first].ts,
        endTs = log[#log].endTs,
        today = date("%Y-%m-%d", log[#log].endTs or log[#log].ts) == date("%Y-%m-%d"),
        -- what it's called: tonight while it goes on, else its day
        -- ("Monday", "Dec 14"); Core's rule (owner, Dec 25)
        name = ROOT.SessionName and ROOT.SessionName(log[first].ts, log[#log].endTs or log[#log].ts) or nil,
        dateLabel = (date("%b", log[first].ts) or ""):upper() .. " "
            .. ((date("%d", log[first].ts) or ""):gsub("^0", "")),
    }
end

function NS.SessionReport()
    local log = NS.Hist().sessionLog
    if NS.CountedPulls then log = NS.CountedPulls(log) end   -- [B 1.10.3] B8
    if not log or #log == 0 then
        NS.Print("No pulls in the session log yet.")
        return
    end

    local first = SessionStart(log)

    local pulls, kills, combatTime = 0, 0, 0
    local downtimes = {}
    local longestBreak, longestAfter = 0, nil
    for i = first, #log do
        local p = log[i]
        pulls = pulls + 1
        if p.success then kills = kills + 1 end
        combatTime = combatTime + (p.dur or 0)
        if i > first then
            local gap = p.ts - log[i - 1].endTs
            table.insert(downtimes, gap)
            if gap > longestBreak then
                longestBreak = gap
                longestAfter = log[i - 1].name
            end
        end
    end

    local sessionStart = log[first].ts
    local sessionEnd = log[#log].endTs
    local wallHours = (sessionEnd - sessionStart) / 3600

    NS.Print(string.format("=== Session (%s) ===", date("%Y-%m-%d %H:%M", sessionStart)))
    print(string.format("  %s (%s) over %s", NS.Plural(pulls, "pull"),
        NS.Plural(kills, "kill"), NS.FormatTime(sessionEnd - sessionStart)))
    if wallHours > 0.05 then
        print(string.format("  Pace: %.1f pulls/hour", pulls / wallHours))
    end
    print(string.format("  Time in combat: %s (%.0f%% of session)",
        NS.FormatTime(combatTime),
        (sessionEnd - sessionStart) > 0 and 100 * combatTime / (sessionEnd - sessionStart) or 0))

    if #downtimes > 0 then
        local sum = 0
        for _, g in ipairs(downtimes) do sum = sum + g end
        print(string.format("  Avg downtime between pulls: %s",
            NS.FormatTime(sum / #downtimes)))

        -- Fatigue trend: first half vs second half of the night
        if #downtimes >= 6 then
            local mid = math.floor(#downtimes / 2)
            local s1, s2 = 0, 0
            for i = 1, mid do s1 = s1 + downtimes[i] end
            for i = mid + 1, #downtimes do s2 = s2 + downtimes[i] end
            local a1, a2 = s1 / mid, s2 / (#downtimes - mid)
            if a2 > a1 * 1.25 then
                print(string.format(
                    "  |cffffcc00NOTE|r: downtime rose from %s to %s between the first and second half — pace is slipping.",
                    NS.FormatTime(a1), NS.FormatTime(a2)))
                local lost = (a2 - a1) * (#downtimes - mid)
                print(string.format(
                    "    -> That slowdown cost roughly %s of pull time tonight.",
                    NS.FormatTime(lost)))
            end
        end

        if longestBreak >= 300 then
            print(string.format("  Longest break: %s (after %s)",
                NS.FormatTime(longestBreak), longestAfter or "?"))
        end
    end

    -- Fatigue correlation (#6): death rate by session hour. Only pulls
    -- with a myDeaths stamp participate; denominators always shown so
    -- the number survives an argument.
    local buckets = {}
    for i = first, #log do
        local e = log[i]
        if e.myDeaths ~= nil then
            local h = math.floor((e.ts - sessionStart) / 3600)
            local b = buckets[h] or { pulls = 0, deaths = 0 }
            buckets[h] = b
            b.pulls = b.pulls + 1
            b.deaths = b.deaths + e.myDeaths
        end
    end
    local h0 = buckets[0]
    local lateH, late
    for h, b in pairs(buckets) do
        if h >= 1 and b.pulls >= 4 and (not lateH or h > lateH) then
            lateH, late = h, b
        end
    end
    if h0 and h0.pulls >= 4 and late then
        if h0.deaths > 0 then
            local ratio = (late.deaths / late.pulls) / (h0.deaths / h0.pulls)
            if ratio >= 1.3 then
                print(string.format(
                    "  |cffffcc00Fatigue:|r death rate in hour %d+ is %.1fx your first hour (%d vs %d deaths, %d vs %d pulls)",
                    lateH + 1, ratio, late.deaths, h0.deaths, late.pulls, h0.pulls))
            end
        elseif late.deaths >= 3 then
            print(string.format(
                "  |cffffcc00Fatigue:|r clean first hour, then %d deaths across %d pulls in hour %d+",
                late.deaths, late.pulls, lateH + 1))
        end
    end
end
