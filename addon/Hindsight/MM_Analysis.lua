-- MythicMirror Analysis.lua (v0.5)
-- Personal: cause/time/zone clustering as before.
-- Group: per-player death counts, first-death board (who starts the
-- wipe cascade), and per-player recurring time clusters.

local ADDON_NAME, ROOT = ...
-- MythicMirror runs inside Hindsight under its own namespace, so both
-- halves keep their own function names and neither can shadow the other.
ROOT.MM = ROOT.MM or {}
local NS = ROOT.MM
NS.ROOT = ROOT
local RECURRING_THRESHOLD = 3
local TIME_CLUSTER_WINDOW = 25

local function Stats(list)
    local n = #list
    if n == 0 then return 0, 0 end
    local sum = 0
    for _, v in ipairs(list) do sum = sum + v end
    local mean = sum / n
    local varsum = 0
    for _, v in ipairs(list) do varsum = varsum + (v - mean) ^ 2 end
    return mean, math.sqrt(varsum / n)
end

local function ClusterTimes(deaths)
    local times = {}
    for _, d in ipairs(deaths) do table.insert(times, d) end
    table.sort(times, function(a, b) return a.t < b.t end)
    local clusters, current = {}, nil
    for _, d in ipairs(times) do
        -- Anchor on the FIRST member: "within the window of when this
        -- pattern starts". The old running mean drifted as members were
        -- added, so a slow trickle of deaths chained into one cluster -
        -- each within the window of a mean that kept moving.
        if current and (d.t - current.first) <= TIME_CLUSTER_WINDOW then
            current.n = current.n + 1
            current.sum = current.sum + d.t
            table.insert(current.members, d)
        else
            current = { n = 1, sum = d.t, first = d.t, members = { d } }
            table.insert(clusters, current)
        end
    end
    return clusters
end

-- Group deaths by WHAT KILLED YOU, then describe when.
--
-- ClusterTimes groups by clock time and labels the group with its
-- dominant cause, which makes the row's count and the row's cause two
-- different measurements printed side by side. On a real progression
-- night that produced both errors at once: Caustic Globule read "2x"
-- from a time window that held a second death by another ability,
-- while Stone Breaker - which genuinely killed the player twice, at
-- 1:53 and 3:51 - read "1x" twice over, because those times are too
-- far apart to cluster. The pull-by-pull list directly below disproved
-- both numbers.
--
-- Grouping by cause makes the count true by construction: n is the
-- number of deaths to THIS ability. Time then becomes the descriptor -
-- tight groups still say "around 1:33", which preserves the phase
-- reading that time clustering existed to surface, and spread groups
-- say "at 1:53, 3:51", which is the more useful fact for a cause that
-- kills at several points. ClusterTimes stays for the chat reports,
-- which say "mostly X" and are therefore already honest.
-- The all-deaths key (Deep dive): id first, name second, because two
-- abilities can share a name and one ability can be logged under a name
-- we failed to resolve. Melee has no id and one translated label for
-- every attacker: it is keyed by the attacker saved with it (owner, after
-- task 7), so Blightscale Viper and Blightscale Rawling are two causes.
-- Melee with no attacker saved stays one cause, under the label.
function NS.DeathCauseKey(d)
    local melee, who = NS.MeleeAttacker(d)
    if melee and who then return "melee:" .. who end
    return d.causeID and ("id:" .. tostring(d.causeID))
        or ("nm:" .. tostring(d.spellName or d.cause or "?"))
end

local function GroupByCause(deaths, keyOf)
    local byKey, order = {}, {}
    for _, d in ipairs(deaths) do
        local key = (keyOf or NS.DeathCauseKey)(d)
        local g = byKey[key]
        if not g then
            g = { n = 0, members = {}, key = key }
            byKey[key] = g
            order[#order + 1] = g
        end
        g.n = g.n + 1
        g.members[#g.members + 1] = d
    end
    for _, g in ipairs(order) do
        table.sort(g.members, function(a, b) return (a.t or 0) < (b.t or 0) end)
        local lo, hi = g.members[1].t or 0, g.members[#g.members].t or 0
        g.first = lo
        -- One cause, several deaths, all at the same point in the fight
        -- is still a phase problem and still reads best as "around X".
        g.spread = (#g.members > 1) and ((hi - lo) > TIME_CLUSTER_WINDOW)
    end
    table.sort(order, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return (a.first or 0) < (b.first or 0)
    end)
    return order
end

-- ============================================================
-- Deaths that mattered (release 1, task 2; SPEC-2.0)
-- ============================================================
--
-- A death counts only if you were among the first three of the group
-- to die (the first two in a five-player group). A death after the
-- pull was already lost says nothing about what to fix, and ranking
-- every death let the wipe's tail decide the top cause. This is the one
-- place that decides; anything that ranks causes for the coach reads
-- these functions. The all-deaths totals stay as they were, for Deep
-- dive.
--
-- The group watch polls every 0.5 s, so another member's death is
-- stamped up to half a second late: only deaths more than 0.75 s before
-- yours count as "already dead".
NS.MATTERED_POLL_SLACK = 0.75
-- No group data (the watch is broken on this client, or the list is
-- empty): a death in the last 10 s of a wipe is the one that doesn't count.
NS.MATTERED_WIPE_TAIL = 10
-- Keys: trash has no pull to bound a fight, so a member already dead
-- means one who died in the 30 s before you, away from any boss.
NS.MATTERED_KEY_WINDOW = 30

-- 5-player difficulties: dungeons (normal, heroic, mythic, keystone,
-- timewalking, follower) and delves. Anything else is a raid.
local PARTY_DIFFICULTY = { [1] = true, [2] = true, [8] = true, [23] = true,
    [24] = true, [150] = true, [205] = true, [208] = true }

-- others: group deaths without your own entry, each with .t
function NS.DeathMattered(death, others, groupSize)
    local t = tonumber(death and death.t) or 0
    local before = 0
    for _, g in ipairs(others or {}) do
        if (tonumber(g.t) or 0) < t - NS.MATTERED_POLL_SLACK then before = before + 1 end
    end
    return before <= (((tonumber(groupSize) or 20) <= 5) and 1 or 2)
end

local function MyBaseName()
    return NS.PlayerBaseName and NS.PlayerBaseName()
end

local function OthersOf(list, me)
    local out = {}
    for _, g in ipairs(list or {}) do
        if not (me and NS.BaseName and NS.BaseName(g.name) == me) then out[#out + 1] = g end
    end
    return out
end

-- The group size a saved pull was fought in: recorded since release 1;
-- before that, read from the difficulty in its key ("<encounter>-<diff>").
function NS.PullGroupSize(p, key)
    local n = tonumber(p and p.groupSize)
    if n and n > 0 then return n end
    local diff = tonumber(tostring(key or ""):match("%-(%d+)$"))
    if diff and PARTY_DIFFICULTY[diff] then return 5 end
    return 20
end

-- The pull's own deaths that mattered, in the order they happened.
function NS.PullDeathsThatMattered(p, key, me)
    local out, deaths, gd = {}, (p and p.deaths) or {}, (p and p.groupDeaths) or {}
    if NS.groupWatchBroken or #gd == 0 then
        local dur = tonumber(p and p.duration)
        for _, d in ipairs(deaths) do
            local late = p.success == false and dur
                and (tonumber(d.t) or 0) >= dur - NS.MATTERED_WIPE_TAIL
            if not late then out[#out + 1] = d end
        end
        return out
    end
    local others = OthersOf(gd, me or MyBaseName())
    local size = NS.PullGroupSize(p, key)
    for _, d in ipairs(deaths) do
        if NS.DeathMattered(d, others, size) then out[#out + 1] = d end
    end
    return out
end

-- DID THIS DEATH COUNT? (screenshot fix 4, Dec 26) Stay Alive's Deep dive
-- led with what killed you most over every death (19 of 22 came after the
-- pull was lost) while Focus spoke of the deaths that counted. One answer
-- for both views now: the summary's deaths that counted (its countedSet,
-- from NS.PullDeathsThatMattered or NS.RunDeathsThatMattered above), so
-- a death is counted, or "after the pull was lost", the same everywhere.
-- nil when the summary can't say (no summary, or an older one).
function NS.DeathCounted(s, d)
    if type(s) ~= "table" or type(s.countedSet) ~= "table" or type(d) ~= "table" then return nil end
    return s.countedSet[d] == true
end

-- A key's deaths that mattered. Each death is judged inside its own
-- fight, never against the whole run: a boss death against the group
-- deaths of that boss pull (pullAt, recorded since release 1; older
-- records: the same boss within the window), a trash death against the
-- trash deaths just before it. A key has no wipe to cut a tail from, so
-- with no group data every death counts.
function NS.RunDeathsThatMattered(run, me)
    local out, deaths, gd = {}, (run and run.deaths) or {}, (run and run.groupDeaths) or {}
    if NS.groupWatchBroken or #gd == 0 then
        for _, d in ipairs(deaths) do out[#out + 1] = d end
        return out
    end
    local all = OthersOf(gd, me or MyBaseName())
    for _, d in ipairs(deaths) do
        local t = tonumber(d.t) or 0
        local fight = {}
        for _, g in ipairs(all) do
            local same
            if d.pullAt and g.pullAt then
                same = g.pullAt == d.pullAt
            else
                local gt = tonumber(g.t) or 0
                same = g.boss == d.boss and gt >= t - NS.MATTERED_KEY_WINDOW
            end
            if same then fight[#fight + 1] = g end
        end
        if NS.DeathMattered(d, fight, 5) then out[#out + 1] = d end
    end
    return out
end

-- Records written before CauseLabel existed carry "X (X)" duplicated
-- labels in SavedVariables; clean them at read time so old history
-- renders like new.
local function CleanCause(c)
    if type(c) ~= "string" then return c end
    local nm, src = c:match("^(.-) %((.-)%)$")
    if nm and src and nm:lower() == src:lower() then return nm end
    return c
end

-- Causes ranked for deaths that mattered: GroupByCause's order (most
-- deaths first, earliest first on a tie), one plain row per cause.
-- BY NAME, unlike the all-deaths grouping: the coach names one thing to
-- work on, and a player reads Virulence logged under two spell IDs as
-- one thing (Sszorak in the plan's table: 11, not 9 and 2). The id
-- stands in only when no name was resolved.
-- The name a counted cause is ranked under (Coach.lua's follow-up
-- matches a pull's deaths to the fix with it).
--
-- MELEE IS NAMED BY ITS ATTACKER (owner, after release 1 task 7). A swing
-- has no spell ID; the recorder saves it as spellName = the game's own
-- melee label (MM_Core's MELEE_LABEL, from _G.MELEE, so translated) and
-- cause = "<label> (<attacker>)". For the coach the attacker is the cause,
-- so a Blightscale Viper and a Blightscale Rawling are two things to work
-- on. A swing with no attacker saved has no name to coach on: nil.
-- Recognised by the saved label and the missing ID, never by the English
-- word. Deep dive's all-deaths grouping (NS.DeathCauseKey) splits melee
-- by attacker the same way, and keeps melee with no attacker as one row.
function NS.MeleeAttacker(d)
    if not d or d.causeID then return false end
    local label = NS.MELEE_LABEL
    if type(label) ~= "string" or d.spellName ~= label then return false end
    local c = tostring(d.cause or "")
    local head = label .. " ("
    if c:sub(1, #head) == head and c:sub(-1) == ")" then
        local who = c:sub(#head + 1, -2)
        if who ~= "" then return true, who end
    end
    return true, nil
end
function NS.CauseName(d)
    local melee, who = NS.MeleeAttacker(d)
    if melee then return who end
    local nm = d and CleanCause(d.spellName or d.cause)
    if type(nm) == "string" and nm ~= "" then return nm end
    return nil
end
local function CauseNameKey(d)
    local melee = NS.MeleeAttacker(d)
    local nm = NS.CauseName(d)
    if nm then return "nm:" .. nm end
    if melee then return "melee:?" end
    return d.causeID and ("id:" .. tostring(d.causeID)) or "nm:?"
end
local function RankedCauses(list)
    local rows = {}
    for _, g in ipairs(GroupByCause(list, CauseNameKey)) do
        local m = g.members[1] or {}
        -- "?" when there is no name to coach on (a melee hit with no
        -- attacker saved): Coach.lua never puts "?" in a headline
        rows[#rows + 1] = { n = g.n, name = NS.CauseName(m) or "?",
            id = m.causeID, icon = m.icon, first = g.first, members = g.members }
    end
    return rows
end

local function DominantCause(members)
    local counts, best, bestN = {}, nil, 0
    for _, d in ipairs(members) do
        if d.cause then
            counts[d.cause] = (counts[d.cause] or 0) + 1
            if counts[d.cause] > bestN then best, bestN = d.cause, counts[d.cause] end
        end
    end
    return best
end

local function ColorName(name, classFile)
    classFile = classFile or (NS.classCache and NS.classCache[name])
    if classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
       and RAID_CLASS_COLORS[classFile].colorStr then
        return "|c" .. RAID_CLASS_COLORS[classFile].colorStr .. name .. "|r"
    end
    return name
end

-- ============================================================
-- Group analysis (shared by boss + M+ reports)
-- units: pulls or runs; each may carry .groupDeaths
-- wipesOnly: restrict first-death board to failed pulls
-- ============================================================

local function GroupSection(units, numUnits, unitWord, useWipesForFirst)
    -- Aggregate per player
    local players = {}   -- [name] = { class, deaths = {t...}, count }
    local anyData = false
    for _, u in ipairs(units) do
        for _, gd in ipairs(u.groupDeaths or {}) do
            anyData = true
            local p = players[gd.name]
            if not p then
                p = { class = gd.class, deaths = {}, count = 0 }
                players[gd.name] = p
            end
            p.count = p.count + 1
            table.insert(p.deaths, { t = gd.t })
        end
    end
    if not anyData then return end

    -- First-death board
    local firstDeaths = {}   -- [name] = count
    local firstEligible = 0
    for _, u in ipairs(units) do
        local eligible = (not useWipesForFirst) or (u.success == false)
        if eligible and u.groupDeaths and #u.groupDeaths > 0 then
            firstEligible = firstEligible + 1
            local first = u.groupDeaths[1]
            for _, gd in ipairs(u.groupDeaths) do
                if gd.t < first.t then first = gd end
            end
            firstDeaths[first.name] = (firstDeaths[first.name] or 0) + 1
        end
    end

    print(" ")
    print("  -- Group deaths --")

    local sorted = {}
    for name, p in pairs(players) do
        table.insert(sorted, { name = name, p = p })
    end
    table.sort(sorted, function(a, b) return a.p.count > b.p.count end)

    for _, e in ipairs(sorted) do
        local cname = ColorName(e.name, e.p.class)
        local firstN = firstDeaths[e.name]
        print(string.format("  %s: %s (%.1f/%s)%s",
            cname, NS.Plural(e.p.count, "death"), e.p.count / numUnits, unitWord:sub(1, -2),
            firstN and string.format(" — |cffffcc00first down ×%d|r", firstN) or ""))

        -- Per-player recurring time clusters (boss fights only make
        -- sense here, but harmless elsewhere)
        local clusters = ClusterTimes(e.p.deaths)
        for _, c in ipairs(clusters) do
            if c.n >= RECURRING_THRESHOLD then
                local times = {}
                for _, d in ipairs(c.members) do table.insert(times, d.t) end
                local mean, sd = Stats(times)
                print(string.format(
                    "    |cffff4444RECURRING|r: %d deaths around %s (±%ds)",
                    c.n, NS.FormatTime(mean), math.floor(sd)))
            end
        end
    end

    if firstEligible >= 3 then
        local topFirst, topN = nil, 0
        for name, n in pairs(firstDeaths) do
            if n > topN then topFirst, topN = name, n end
        end
        if topFirst and topN / firstEligible >= 0.4 then
            print(string.format(
                "  |cffffcc00NOTE|r: %s died first in %d of %d %s — the cascade often starts there.",
                ColorName(topFirst, players[topFirst] and players[topFirst].class),
                topN, firstEligible, useWipesForFirst and "wipes" or unitWord))
        end
    end
end

-- ============================================================
-- Boss encounter report
-- ============================================================

-- [B 1.10.3] B8: read every saved pull history through MM_Core's rule
-- (an encounter under 2 s with no death is not a pull).
local function CountedEnc(enc)
    return NS.CountedEncounter and NS.CountedEncounter(enc) or enc
end

function NS.Report(key)
    key = key or NS.lastKey
    if not key then
        NS.Print("No encounter data yet. Do a pull (or /mmdebug start at a dummy).")
        return
    end
    local enc = CountedEnc(NS.Hist().encounters[key])   -- [B 1.10.3] B8
    if not enc or #enc.pulls == 0 then
        NS.Print("No pulls recorded for " .. tostring(key))
        return
    end

    local numPulls, kills = #enc.pulls, 0
    local allDeaths = {}
    for _, p in ipairs(enc.pulls) do
        if p.success then kills = kills + 1 end
        for _, d in ipairs(p.deaths) do table.insert(allDeaths, d) end
    end

    NS.Print(string.format("=== %s — %s (%s) ===", enc.name,
        NS.Plural(numPulls, "pull"), NS.Plural(kills, "kill")))

    if #allDeaths == 0 then
        print("  No deaths of yours recorded.")
    else
        print(string.format("  Your deaths: %d total (%.0f%% of pulls)",
            #allDeaths, 100 * #allDeaths / numPulls))
        local clusters = ClusterTimes(allDeaths)
        table.sort(clusters, function(a, b) return a.n > b.n end)
        for _, c in ipairs(clusters) do
            local times = {}
            for _, d in ipairs(c.members) do table.insert(times, d.t) end
            local mean, sd = Stats(times)
            local cause = DominantCause(c.members)
            if c.n >= RECURRING_THRESHOLD then
                print(string.format(
                    "  |cffff4444RECURRING|r: %d deaths around %s (±%ds)%s",
                    c.n, NS.FormatTime(mean), math.floor(sd),
                    cause and (" — mostly " .. cause) or ""))
                print(string.format(
                    "    -> Something at ~%s keeps killing you. Plan a defensive/position for it.",
                    NS.FormatTime(mean)))
            else
                print(string.format("  death at %s%s", NS.FormatTime(mean),
                    cause and (" (" .. cause .. ")") or ""))
            end
        end
    end

    GroupSection(enc.pulls, numPulls, "pulls", true)
end

-- ============================================================
-- M+ dungeon report
-- ============================================================

function NS.RunReport(key)
    key = key or NS.lastRunKey
    if not key then
        NS.Print("No M+ runs recorded yet.")
        return
    end
    local d = NS.Hist().runs[key]
    if not d or #d.runs == 0 then
        NS.Print("No runs recorded for " .. tostring(key))
        return
    end

    local numRuns = #d.runs
    local timed, depleted, abandoned = 0, 0, 0
    local best = nil
    for _, r in ipairs(d.runs) do
        if r.status == "timed" then
            timed = timed + 1
            if not best or r.level > best.level
               or (r.level == best.level and r.timeSec < best.timeSec) then
                best = r
            end
        elseif r.status == "depleted" then depleted = depleted + 1
        else abandoned = abandoned + 1 end
    end

    NS.Print(string.format("=== %s — %s (%d timed / %d depleted / %d abandoned) ===",
        d.name, NS.Plural(numRuns, "run"), timed, depleted, abandoned))
    if best and d.timeLimit then
        print(string.format("  Best: +%d in %s (%s under)",
            best.level, NS.FormatTime(best.timeSec),
            NS.FormatTime(d.timeLimit - best.timeSec)))
    end

    -- Personal deaths by place
    local byPlace, totalDeaths = {}, 0
    for _, run in ipairs(d.runs) do
        for _, death in ipairs(run.deaths) do
            totalDeaths = totalDeaths + 1
            local place = death.boss or (death.zone or "?")
            local c = byPlace[place]
            if not c then
                c = { place = place, isBoss = death.boss ~= nil,
                      count = 0, runs = {}, causes = {} }
                byPlace[place] = c
            end
            c.count = c.count + 1
            if death.cause then
                c.causes[death.cause] = (c.causes[death.cause] or 0) + 1
            end
        end
    end

    if totalDeaths == 0 then
        print("  No deaths of yours recorded.")   -- [B 1.10.4] 14.9: one name, "no deaths"
    else
        print(string.format("  Your deaths: %d total (%.1f/run)",
            totalDeaths, totalDeaths / numRuns))
        local sorted = {}
        for _, c in pairs(byPlace) do table.insert(sorted, c) end
        table.sort(sorted, function(a, b) return a.count > b.count end)
        for _, c in ipairs(sorted) do
            local topCause, topN = nil, 0
            for cause, n in pairs(c.causes) do
                if n > topN then topCause, topN = cause, n end
            end
            local label = c.isBoss and ("boss: " .. c.place) or ("trash @ " .. c.place)
            if c.count >= RECURRING_THRESHOLD then
                print(string.format(
                    "  |cffff4444RECURRING|r: %d deaths at %s%s",
                    c.count, label,
                    topCause and (" — mostly " .. topCause) or ""))
            else
                print(string.format("  %s: %dx%s", label, c.count,
                    topCause and (" (" .. topCause .. ")") or ""))
            end
        end
    end

    GroupSection(d.runs, numRuns, "runs", false)

    if d.timeLimit then
        for _, r in ipairs(d.runs) do
            if r.status == "depleted" and r.timeSec then
                local overtime = r.timeSec - d.timeLimit
                if overtime > 0 and r.partyDeaths and r.timeLost and r.timeLost >= overtime then
                    print(string.format(
                        "  |cffffcc00NOTE|r: +%d (%s) depleted by %s — party deaths cost %s. Losable by deaths alone.",
                        r.level, r.date, NS.FormatTime(overtime), NS.FormatTime(r.timeLost)))
                end
            end
        end
    end
end

-- ============================================================
-- Structured summaries for the popup UI
-- ============================================================

NS.Stats, NS.ClusterTimes, NS.DominantCause = Stats, ClusterTimes, DominantCause
NS.ColorName = ColorName

-- WHICH OF TWO VERDICTS STANDS.
--
-- Extracted so it can be tested. The merge that used it lives inside
-- BuildEncounterSummary, which needs a whole pull history to reach -
-- and this codebase has learned twice that a decision buried in a
-- function with heavy prerequisites is untested however many tests
-- surround it. rung_acceptable and cohort_keep were pulled out for the
-- same reason.
--
-- Avoidable outranks telegraphed outranks unavoidable, and anything
-- outranks nothing. A cause once judged avoidable must not be softened
-- by a later pull where the tools happened to be down.
local VERDICT_RANK = {
    ["AVOIDABLE"] = 3,
    ["TELEGRAPHED - TOOLS READY"] = 2,
    ["UNAVOIDABLE"] = 1,
}

function NS.StrongestVerdict(a, b)
    local ra = VERDICT_RANK[a or ""] or 0
    local rb = VERDICT_RANK[b or ""] or 0
    if rb > ra then return b end
    return a
end


function NS.BuildEncounterSummary(key)
    key = key or NS.lastKey
    -- A TABLE OR A KEY.
    --
    -- SelectedDeathKey now returns one history merged across every
    -- difficulty bucket for the encounter, which by definition is not
    -- stored under any single key - so looking it up would find
    -- nothing and this would return nil, emptying the panels that used
    -- to disagree instead of making them agree.
    local enc
    if type(key) == "table" then
        enc, key = key, key.key or key.name
    else
        enc = key and NS.Hist().encounters[key]
    end
    enc = CountedEnc(enc)   -- [B 1.10.3] B8: no zero-length pulls
    if not enc or #enc.pulls == 0 then return nil end

    local numPulls, kills, allDeaths = #enc.pulls, 0, {}
    -- Scratch annotations live in a side table keyed by the death record,
    -- NOT on the record itself: these are SavedVariables tables, and the
    -- old _night/_pull fields were persisting and accumulating on disk.
    local dMeta = {}
    for _pullIdx, p in ipairs(enc.pulls) do
        if p.success then kills = kills + 1 end
        local night = (p.date or ""):sub(1, 10)
        for _, d in ipairs(p.deaths) do
            dMeta[d] = { night = night, pull = _pullIdx }
            d._night, d._pull = nil, nil  -- scrub what older builds wrote
            table.insert(allDeaths, d)
        end
    end

    local lastPull = enc.pulls[numPulls]
    local bestDur = 0
    for _, p in ipairs(enc.pulls) do
        if p.duration and p.duration > bestDur then bestDur = p.duration end
    end
    local out = {
        name = enc.name, key = key, pulls = numPulls, kills = kills,
        lastDur = lastPull.duration, lastSuccess = lastPull.success,
        totalDeaths = #allDeaths, bestDur = bestDur,
        lastDur2 = lastPull.duration,
        lastPullClean = (#lastPull.deaths == 0),
        clusters = {}, players = {},
    }
    -- The latest pull is always the latest pull. A recap is optional detail,
    -- never a reason to substitute an older pull's death timeline. If the
    -- latest pull has deaths but no readable recap, the UI can say exactly
    -- that instead of silently showing an older death.
    local lastDeaths = {}
    local lastDeathsWithRecap = 0
    for _, d in ipairs(lastPull.deaths or {}) do
        lastDeaths[#lastDeaths + 1] = d
        if d.recap and #d.recap > 0 then
            lastDeathsWithRecap = lastDeathsWithRecap + 1
        end
    end
    out.lastPullDeaths = lastDeaths
    -- The pull's wall-clock start: matches the recorder's pull of the same
    -- attempt (1.10.0, "Your last 10 s").
    out.lastPullTs = lastPull.ts
    out.deathPull = numPulls
    out.deathPullIsLast = true
    out.lastPullRecapAvailable = lastDeathsWithRecap > 0
    out.lastPullRecapCount = lastDeathsWithRecap

    -- Sorted inside GroupByCause: most deaths first, earliest first on
    -- a tie. Sorting again here by n alone would undo the tiebreak.
    local clusters = GroupByCause(allDeaths)
    -- [B 1.10.4] 14.12c: every cause that killed you twice or more,
    -- counted BEFORE the cap of three below. The tile showed the capped
    -- list's count, so it could never read more than 3.
    out.recurringCauses = 0
    for _, g in ipairs(clusters) do
        if (g.n or 0) >= 2 then out.recurringCauses = out.recurringCauses + 1 end
    end

    -- Deaths that mattered (release 1, task 2), beside the totals above,
    -- which stay as they were for Deep dive. countedClusters ranks every
    -- counted death; countedRecent ranks the last 10 of them, oldest
    -- pull first. lostDeaths: deaths after the pull was already lost.
    do
        local counted = {}
        local me = MyBaseName()
        -- a merged history (Core's SelectedDeathKey) is keyed by encounter
        -- alone and carries its difficulty beside the key
        local sizeKey = enc.key or key
        if enc.difficultyID and not tostring(sizeKey):find("%-%d+$") then
            sizeKey = tostring(sizeKey) .. "-" .. tostring(enc.difficultyID)
        end
        -- countedSet: each death that counted, for NS.DeathCounted
        out.countedSet = {}
        for _, p in ipairs(enc.pulls) do
            for _, d in ipairs(NS.PullDeathsThatMattered(p, sizeKey, me)) do
                counted[#counted + 1] = d
                out.countedSet[d] = true
            end
        end
        local recent = {}
        for i = math.max(1, #counted - 9), #counted do recent[#recent + 1] = counted[i] end
        out.countedDeaths = #counted
        out.lostDeaths = #allDeaths - #counted
        out.countedClusters = RankedCauses(counted)
        out.countedRecent = RankedCauses(recent)
        out.countedRecentOf = #recent
    end
    for i = 1, math.min(3, #clusters) do
        local c = clusters[i]
        local times, availN, checkedN = {}, 0, 0
        local idCounts, topID, topIDN = {}, nil, 0
        local maxAmt
        local latestT, availList = -1, nil
        local nameCounts, topName, topNameN = {}, nil, 0
        local topIcon
        local nightSet, nightCount = {}, 0
        for _, d in ipairs(c.members) do
            table.insert(times, d.t)
            local dm = dMeta[d]
            if dm and dm.night ~= "" and not nightSet[dm.night] then
                nightSet[dm.night] = true
                nightCount = nightCount + 1
            end
            if d.availChecked then
                checkedN = checkedN + 1
                -- d.avail carries PERSONAL defensives only (group tools
                -- are recorded separately in d.availGroup), so the
                -- TOOLS READY verdict this feeds rests on tools the
                -- player is expected to spend on themselves. Records
                -- from before the split may still contain group names;
                -- they age out with the season archive.
                -- without the tools that can't be pressed (GameLists' cantPress)
                local av = NS.PressableNames(d.avail)
                if av and #av > 0 then
                    availN = availN + 1
                    if (d.t or 0) > latestT then
                        latestT, availList = d.t or 0, av
                    end
                end
            end
            if d.amount and (not maxAmt or d.amount > maxAmt) then maxAmt = d.amount end
            local sn = d.spellName or d.cause
            if sn then
                nameCounts[sn] = (nameCounts[sn] or 0) + 1
                if nameCounts[sn] > topNameN then topName, topNameN = sn, nameCounts[sn] end
            end
            topIcon = topIcon or d.icon
            if d.causeID then
                idCounts[d.causeID] = (idCounts[d.causeID] or 0) + 1
                if idCounts[d.causeID] > topIDN then
                    topID, topIDN = d.causeID, idCounts[d.causeID]
                end
            end
        end
        local mean, sd = Stats(times)
        local av = NS.GetAvoidableEntry and NS.GetAvoidableEntry(topID, topName)
        -- Blizzard's own recap carries an `avoidable` flag on 12.0
        -- clients. It powers the AVOIDABLE verdict with no curated data:
        -- one game-flagged death in the cluster is a first-party ruling.
        local blizzAv = 0
        for _, d in ipairs(c.members) do
            if d.blizzAvoidable then blizzAv = blizzAv + 1 end
        end
        local userUnavoid = NS.IsUserUnavoidable
            and NS.IsUserUnavoidable(topID, topName)
        -- A curated or user flag is somebody saying "you could have
        -- not been hit by this". Blizzard's recap flag is a much
        -- weaker claim - it fires on raid-wide AoE nobody dodges -
        -- so it earns a note, not a verdict.
        -- Curated data is empty on a fresh install, so without this
        -- the highest-confidence verdict could never fire and every
        -- death defaulted to the same hedge. Blizzard's telegraph
        -- flag alone is too weak to assert avoidability (raid-wide
        -- AoE carries it), but a telegraphed hit that killed you
        -- twice while a defensive sat ready is a specific, checkable
        -- claim - and it is stated as what it is, not as "avoidable".
        local verdict = userUnavoid and "UNAVOIDABLE"
            or (av and "AVOIDABLE")
            or ((blizzAv > 0 and c.n >= 2 and checkedN > 0
                 and availN / checkedN >= 0.5) and "TELEGRAPHED - TOOLS READY")
            or nil
        table.insert(out.clusters, {
            n = c.n, mean = mean, sd = sd,
            -- Fed only when this cause killed at points too far apart
            -- to read as one phase. The UI already had a render branch
            -- for it ("at 1:53, 3:51") that time clustering could never
            -- reach, because a time cluster is spread by definition.
            times = c.spread and times or nil,
            cause = CleanCause(DominantCause(c.members)), causeID = topID,
            availN = availN, checkedN = checkedN, availList = availList,
            nights = nightCount,
            spellName = topName, icon = topIcon,
            verdict = verdict,
            tip = (av and av.tip) or nil,
            -- ONE qualifier per finding. The TOOLS READY verdict
            -- already ends in "whether it fit is your call"; stacking
            -- the telegraph note under it made three hedges in a row,
            -- which reads as the addon apologising for itself. The
            -- note carries the telegraph fact only when no verdict
            -- fired and it is therefore the only thing we can say.
            note = (blizzAv > 0 and not av and not userUnavoid
                    and not verdict)
                and "The game flags this as telegraphed - that doesn't always mean dodgeable."
                or nil,
            amt = maxAmt,
            -- the cause key its deaths were grouped by (NS.DeathCauseKey)
            key = c.key,
        })
    end

    -- Merge clusters that share a cause. Deaths are grouped by TIME
    -- first, which is right for "these three deaths happened together"
    -- but wrong for a section headed "what keeps killing you": one
    -- ability killing you in two different phases came out as two
    -- entries, each reading "1x", so the thing that killed you twice
    -- looked like two unrelated single events.
    do
        local byCause, merged = {}, {}
        for _, c in ipairs(out.clusters) do
            -- melee by its attacker: the bare label would merge them back
            local key = (c.key and c.key:find("^melee:") and c.key)
                or c.causeID or (c.spellName or c.cause or "?")
            local prev = byCause[key]
            if prev then
                prev.n = (prev.n or 0) + (c.n or 0)
                prev.times = prev.times or { prev.mean }
                prev.times[#prev.times + 1] = c.mean
                prev.amt = math.max(prev.amt or 0, c.amt or 0)
                prev.availN = (prev.availN or 0) + (c.availN or 0)
                prev.checkedN = (prev.checkedN or 0) + (c.checkedN or 0)
                prev.nights = math.max(prev.nights or 0, c.nights or 0)
                -- keep the strongest verdict across the merged group
                --
                -- THIS ONLY EVER PROMOTED "AVOIDABLE". Every other
                -- verdict was dropped on merge, so if the first
                -- occurrence of a cause had no verdict and a later one
                -- was TELEGRAPHED - TOOLS READY, the merged row kept
                -- nil - and SURVIVAL rendered a dot in both KIND and
                -- DEFENSIVE. A live screen had three recurring causes
                -- and three pairs of dots, which reads as two columns
                -- that never work rather than as "nothing to say".
                --
                -- Ranked, so the comment is true. Avoidable outranks
                -- telegraphed outranks unavoidable, and anything
                -- outranks nothing: a cause that was once judged
                -- avoidable should not be softened by a later pull
                -- where the tools happened to be down.
                prev.verdict = NS.StrongestVerdict(prev.verdict,
                    c.verdict)
                prev.tip = prev.tip or c.tip
                prev.note = prev.note or c.note
            else
                byCause[key] = c
                merged[#merged + 1] = c
            end
        end
        table.sort(merged, function(a, b) return (a.n or 0) > (b.n or 0) end)
        out.clusters = merged
    end

    -- Longest run of pulls with no death of yours, computed from the
    -- pulls in hand. The running streak counter only starts existing
    -- after a first death, so a clean night showed a dash.
    do
        local best, run = 0, 0
        for _, p in ipairs(enc.pulls) do
            if #(p.deaths or {}) == 0 then
                run = run + 1
                if run > best then best = run end
            else
                run = 0
            end
        end
        out.bestClean = best
    end

    local players, firstDeaths, firstEligible = {}, {}, 0
    for _, u in ipairs(enc.pulls) do
        for _, gd in ipairs(u.groupDeaths or {}) do
            local p = players[gd.name]
            if not p then p = { count = 0 }; players[gd.name] = p end
            p.class = p.class or gd.class  -- first record may predate the cache
            p.count = p.count + 1
        end
        if u.success == false and u.groupDeaths and #u.groupDeaths > 0 then
            firstEligible = firstEligible + 1
            local first = u.groupDeaths[1]
            for _, gd in ipairs(u.groupDeaths) do
                if gd.t < first.t then first = gd end
            end
            firstDeaths[first.name] = (firstDeaths[first.name] or 0) + 1
        end
    end
    local ps = {}
    for name, p in pairs(players) do
        table.insert(ps, { name = name, class = p.class, count = p.count, first = firstDeaths[name] })
    end
    table.sort(ps, function(a, b) return a.count > b.count end)
    for i = 1, math.min(5, #ps) do table.insert(out.players, ps[i]) end
    -- Never truncate silently: absence reads as "played clean"
    if #ps > 5 then
        local n, deaths = 0, 0
        for i = 6, #ps do
            n = n + 1
            deaths = deaths + ps[i].count
        end
        out.others = { n = n, deaths = deaths }
    end

    local topFirst, topN = nil, 0
    for name, n in pairs(firstDeaths) do
        if n > topN then topFirst, topN = name, n end
    end
    if topFirst and firstEligible >= 3 and topN / firstEligible >= 0.4 then
        out.firstNote = { name = topFirst,
            class = players[topFirst] and players[topFirst].class,
            n = topN, of = firstEligible }
    end

    -- Pull-duration trend (progress proxy; boss HP is secret)
    local durs = {}
    for i = math.max(1, numPulls - 4), numPulls do
        table.insert(durs, enc.pulls[i].duration)
    end
    if #durs >= 3 then
        local prevSum = 0
        for i = 1, #durs - 1 do prevSum = prevSum + durs[i] end
        local prevAvg = prevSum / (#durs - 1)
        if durs[#durs] > prevAvg * 1.15 then out.trend = "up"
        elseif durs[#durs] < prevAvg * 0.85 then out.trend = "down" end
    end

    -- The derivative: are you actually getting better? Nothing else in
    -- the ecosystem tells a raider this.
    -- TWO EQUAL WINDOWS (v2 1.9): the last n pulls against the n before,
    -- n up to 20 and at least 5, or no trend at all. 20 against 1 let one
    -- pull stand for a whole "before".
    local WINDOW, MIN_WINDOW = 20, 5
    local n = math.min(WINDOW, math.floor(numPulls / 2))
    if n >= MIN_WINDOW then
        local recentFrom = numPulls - n + 1
        local priorFrom = recentFrom - n
        local recentDeaths, priorDeaths = 0, 0
        for _, d in ipairs(allDeaths) do
            local p = (dMeta[d] and dMeta[d].pull) or 0
            if p >= recentFrom then recentDeaths = recentDeaths + 1
            elseif p >= priorFrom then priorDeaths = priorDeaths + 1 end
        end
        out.delta = {
            window = n, priorWindow = n,
            recent = recentDeaths / n, prior = priorDeaths / n,
            recentDeaths = recentDeaths, priorDeaths = priorDeaths,
            unit = "pull", unitPlural = "pulls",
        }
    end

    -- Retiring a killer is the emotional payoff the verdict system builds
    -- toward, so name it explicitly.
    local lastSeen, totals = {}, {}
    for _, d in ipairs(allDeaths) do
        local nm = d.spellName or d.cause
        if nm then
            totals[nm] = (totals[nm] or 0) + 1
            lastSeen[nm] = math.max(lastSeen[nm] or 0,
                (dMeta[d] and dMeta[d].pull) or 0)
        end
    end
    local retired = {}
    for nm, count in pairs(totals) do
        local since = numPulls - (lastSeen[nm] or 0)
        if count >= 3 and since >= 8 then
            retired[#retired + 1] = { name = nm, pulls = since, count = count }
        end
    end
    table.sort(retired, function(a, b) return a.pulls > b.pulls end)
    out.retired = retired[1]

    out.pace = NS.SessionPace and NS.SessionPace() or nil
    local st = (MythicMirrorCharDB and MythicMirrorCharDB.streak)
        or MythicMirrorDB.streak
    if st then
        out.streak = { current = st.current or 0, record = st.record or 0,
                       newRecord = NS.streakNewRecord }
    end
    return out
end

function NS.BuildRunSummary(key)
    key = key or NS.lastRunKey
    local d = key and NS.Hist().runs[key]
    if not d or #d.runs == 0 then return nil end

    local numRuns = #d.runs
    local last = d.runs[numRuns]
    local totalDeaths = 0
    for _, run in ipairs(d.runs) do totalDeaths = totalDeaths + #run.deaths end
    local out = {
        name = d.name, key = key, runs = numRuns,
        level = last.level, status = last.status,
        timeSec = last.timeSec, timeLimit = d.timeLimit,
        partyDeaths = last.partyDeaths, timeLost = last.timeLost,
        totalDeaths = totalDeaths,
        places = {}, players = {},
    }
    -- Deaths that mattered (release 1, task 2), beside totalDeaths: each
    -- run's deaths judged fight by fight, then ranked as for a boss.
    do
        local counted, me = {}, MyBaseName()
        out.countedSet = {}
        for _, run in ipairs(d.runs) do
            for _, death in ipairs(NS.RunDeathsThatMattered(run, me)) do
                counted[#counted + 1] = death
                out.countedSet[death] = true
            end
        end
        local recent = {}
        for i = math.max(1, #counted - 9), #counted do recent[#recent + 1] = counted[i] end
        out.countedDeaths = #counted
        out.lostDeaths = totalDeaths - #counted
        out.countedClusters = RankedCauses(counted)
        out.countedRecent = RankedCauses(recent)
        out.countedRecentOf = #recent
    end
    -- same "are you improving" arithmetic as the boss card, over runs
    -- Two equal windows, as for boss pulls (v2 1.9): n up to 10, at least 5.
    local WINDOW, MIN_WINDOW = 10, 5
    local n = math.min(WINDOW, math.floor(numRuns / 2))
    if n >= MIN_WINDOW then
        local recentFrom = numRuns - n + 1
        local priorFrom = recentFrom - n
        local rd, pd = 0, 0
        for i, run in ipairs(d.runs) do
            if i >= recentFrom then rd = rd + #run.deaths
            elseif i >= priorFrom then pd = pd + #run.deaths end
        end
        out.delta = { window = n, priorWindow = n, recent = rd / n, prior = pd / n,
                      recentDeaths = rd, priorDeaths = pd,
                      unit = "run", unitPlural = "runs" }
    end

    local lastSeenR, totalsR = {}, {}
    for i, run in ipairs(d.runs) do
        for _, death in ipairs(run.deaths) do
            local nm = death.spellName or death.cause
            if nm then
                totalsR[nm] = (totalsR[nm] or 0) + 1
                lastSeenR[nm] = math.max(lastSeenR[nm] or 0, i)
            end
        end
    end
    local retiredR = {}
    for nm, count in pairs(totalsR) do
        local since = numRuns - (lastSeenR[nm] or 0)
        if count >= 3 and since >= 5 then
            retiredR[#retiredR + 1] = { name = nm, pulls = since, count = count, unit = "runs" }
        end
    end
    table.sort(retiredR, function(a, b) return a.pulls > b.pulls end)
    out.retired = retiredR[1]
    out.streak = (MythicMirrorCharDB and MythicMirrorCharDB.streak) and {
        current = MythicMirrorCharDB.streak.current or 0,
        record = MythicMirrorCharDB.streak.record or 0,
    } or nil

    -- ALL of the last run's deaths, not just the ones with a readable
    -- recap. A death still carries its cause, zone, and which
    -- defensives were up - the recap timeline is one panel, not the
    -- ticket of admission. Filtering on recap meant that when the
    -- client returned no readable recap (secret values, trash deaths),
    -- the tab's headline said "3 deaths" while the list under it
    -- rendered nothing - which reads as broken, because it is.
    local rset = {}
    for _, d in ipairs(last.deaths) do table.insert(rset, d) end
    if #rset > 0 then out.lastRunDeaths = rset end

    -- Recurring places across ALL runs
    local byPlace = {}
    for _, run in ipairs(d.runs) do
        for _, death in ipairs(run.deaths) do
            local place = death.boss or (death.zone or "?")
            local c = byPlace[place]
            if not c then
                c = { place = place, isBoss = death.boss ~= nil, count = 0,
                      causes = {}, ids = {}, availN = 0 }
                byPlace[place] = c
            end
            c.count = c.count + 1
            -- WHEN, on the run clock (2026-09-30): the key's recurring row
            -- is this place, and it kept no times - its WHEN column was
            -- empty where a raid's reads "3:34, 4:07".
            if death.t then
                c.times = c.times or {}
                c.times[#c.times + 1] = death.t
                table.sort(c.times)
            end
            if death.cause then c.causes[death.cause] = (c.causes[death.cause] or 0) + 1 end
            if death.causeID then c.ids[death.causeID] = (c.ids[death.causeID] or 0) + 1 end
            local sn = death.spellName or death.cause
            if sn then
                c.names = c.names or {}
                c.names[sn] = (c.names[sn] or 0) + 1
            end
            c.icon = c.icon or death.icon
            if death.amount and (not c.maxAmt or death.amount > c.maxAmt) then
                c.maxAmt = death.amount
            end
            if death.availChecked then
                c.checkedN = (c.checkedN or 0) + 1
                -- without the tools that can't be pressed (GameLists' cantPress)
                local av = NS.PressableNames(death.avail)
                if av and #av > 0 then
                    c.availN = c.availN + 1
                    if (death.t or 0) > (c.latestT or -1) then
                        c.latestT, c.availList = death.t or 0, av
                    end
                end
            end
        end
    end
    -- Merge places that share a killing blow. Deaths are grouped by
    -- PLACE - boss, or the zone for trash - but the panel above them
    -- is headed WHAT KEEPS KILLING YOU and prints only the cause. So
    -- the same ability killing you at two different pulls rendered as
    -- two identical-looking rows:
    --     Rip and Slice (Agitated Voidscythe)   2x
    --     Release Charge (Agitated Nimbus)      1x
    --     Rip and Slice (Agitated Voidscythe)   1x
    -- which reads as a display fault and undercounts the thing that
    -- actually killed you most. Merging by cause answers the question
    -- the header asks; the busiest place is kept as context.
    local byCause, order = {}, {}
    for _, c in pairs(byPlace) do
        local top, topN = nil, 0
        for cause, n in pairs(c.causes) do
            if n > topN then top, topN = cause, n end
        end
        local ck = tostring(top or c.place)
        local m2 = byCause[ck]
        if not m2 then
            byCause[ck] = c
            order[#order + 1] = ck
        else
            m2.count = m2.count + c.count
            m2.availN = (m2.availN or 0) + (c.availN or 0)
            m2.checkedN = (m2.checkedN or 0) + (c.checkedN or 0)
            for cause, n in pairs(c.causes) do
                m2.causes[cause] = (m2.causes[cause] or 0) + n
            end
            for id, n in pairs(c.ids or {}) do
                m2.ids[id] = (m2.ids[id] or 0) + n
            end
            for sn, n in pairs(c.names or {}) do
                m2.names = m2.names or {}
                m2.names[sn] = (m2.names[sn] or 0) + n
            end
            if c.maxAmt and (not m2.maxAmt or c.maxAmt > m2.maxAmt) then
                m2.maxAmt = c.maxAmt
            end
            -- keep the later window's availability, as the single-place
            -- path does
            if (c.latestT or -1) > (m2.latestT or -1) then
                m2.latestT, m2.availList = c.latestT, c.availList
            end
            m2.icon = m2.icon or c.icon
        end
    end

    local sorted = {}
    for _, ck in ipairs(order) do table.insert(sorted, byCause[ck]) end
    table.sort(sorted, function(a, b) return a.count > b.count end)
    for i = 1, math.min(3, #sorted) do
        local c = sorted[i]
        local topCause, topCN = nil, 0
        for cause, n in pairs(c.causes) do
            if n > topCN then topCause, topCN = cause, n end
        end
        local topID, topIDN = nil, 0
        for id, n in pairs(c.ids) do
            if n > topIDN then topID, topIDN = id, n end
        end
        local topName, topNameN = nil, 0
        for sn, cnt in pairs(c.names or {}) do
            if cnt > topNameN then topName, topNameN = sn, cnt end
        end
        local av = NS.GetAvoidableEntry and NS.GetAvoidableEntry(topID, topName)
        table.insert(out.places, {
            label = (c.isBoss and c.place or ("trash @ " .. c.place)),
            count = c.count, cause = CleanCause(topCause), causeID = topID, spellName = topName,
            icon = c.icon,
            availN = c.availN, availList = c.availList,
            verdict = av and "AVOIDABLE" or nil,
            tip = av and av.tip or nil,
            amt = c.maxAmt,
            times = c.times,   -- WHEN, run clock: the Survival row reads it
        })
    end

    -- This run's group deaths
    local players = {}
    for _, gd in ipairs(last.groupDeaths or {}) do
        local p = players[gd.name]
        if not p then p = { count = 0 }; players[gd.name] = p end
        p.class = p.class or gd.class
        p.count = p.count + 1
    end
    local ps = {}
    for name, p in pairs(players) do
        table.insert(ps, { name = name, class = p.class, count = p.count })
    end
    table.sort(ps, function(a, b) return a.count > b.count end)
    for i = 1, math.min(5, #ps) do table.insert(out.players, ps[i]) end
    if #ps > 5 then
        local n, deaths = 0, 0
        for i = 6, #ps do
            n = n + 1
            deaths = deaths + ps[i].count
        end
        out.others = { n = n, deaths = deaths }
    end

    return out
end

-- ---- WHAT CHANGED ------------------------------------------------
--
-- You against your own recent pulls. No reference, no cohort, no
-- sample-size caveat - both sides are the player's, so this is the one
-- comparison that works at any level, on any spec, and on an encounter
-- the reference barely covers.
--
-- Only DEATHS for now, and that is a data limit rather than a design
-- choice. A stored pull holds date, duration, success, deaths and
-- groupDeaths; cast rates and opener agreement live on lastPull and are
-- overwritten every pull, so "3.6/min -> 4.2/min" has nothing behind it
-- yet. Adding those means recording a per-pull summary, which starts
-- accumulating only from the moment it ships.
--
-- TWO EQUAL WINDOWS. Comparing the last pull against everything before
-- it makes one bad pull look like a collapse and one good pull like a
-- fix. Equal windows either side means a change has to persist across
-- several pulls before it is reported as one.
--
-- Returns nil rather than a thin answer. Two pulls against two pulls is
-- not evidence of a trend, and a panel that says "resolved" on that
-- basis teaches the reader to distrust it.
function NS.WhatChanged(key, window)
    -- A TABLE OR A KEY, same as BuildEncounterSummary. SelectedDeathKey
    -- returns one history merged across every difficulty bucket, which
    -- by definition is stored under no single key - so looking it up
    -- finds nothing and this returns silently empty.
    local enc
    if type(key) == "table" then
        enc = key
    else
        enc = NS.Hist and NS.Hist().encounters and NS.Hist().encounters[key]
    end
    enc = CountedEnc(enc)   -- [B 1.10.3] B8: no zero-length pulls
    if not enc or type(enc.pulls) ~= "table" then return nil end
    local total = #enc.pulls
    -- Needs both windows full. Below eight pulls the honest answer is
    -- that we cannot see a trend yet.
    local n = math.min(tonumber(window) or 5, math.floor(total / 2))
    if n < 4 then return nil end

    local function countCauses(from, to)
        local out, order = {}, {}
        for i = from, to do
            for _, d in ipairs(enc.pulls[i].deaths or {}) do
                -- Same key GroupByCause uses: id first, name second,
                -- because two abilities can share a name and one
                -- ability can arrive with its name unresolved. A
                -- different key here would split or merge causes
                -- differently from the Survival tab and the two panels
                -- would disagree about the same deaths.
                -- (melee by its attacker, as the Survival table: owner,
                -- after task 8)
                local k = NS.DeathCauseKey(d)
                local melee, who = NS.MeleeAttacker(d)
                if not out[k] then
                    out[k] = { n = 0, name = (melee and who and d.cause) or d.spellName or d.cause or "?",
                               id = d.causeID, icon = d.causeIcon }
                    order[#order + 1] = k
                end
                out[k].n = out[k].n + 1
            end
        end
        return out, order
    end

    local thenC = countCauses(total - (2 * n) + 1, total - n)
    local nowC, nowOrder = countCauses(total - n + 1, total)

    local rows = {}
    local seen = {}
    local function add(k, rec)
        if seen[k] then return end
        seen[k] = true
        local a = (thenC[k] and thenC[k].n) or 0
        local b = (nowC[k] and nowC[k].n) or 0
        if a == 0 and b == 0 then return end
        -- STATE, not a sentence. The analysis layer decides what
        -- happened and the UI decides how to say it; a string like
        -- "PATTERN RESOLVED" chosen here would put wording in the place
        -- that should only hold facts.
        local state
        -- "resolved" needs 2 or more before (v2 1.9): one death to none
        -- is fewer, not a pattern that ended.
        if b == 0 and a >= 2 then state = "resolved"
        elseif b < a then state = "improved"
        elseif b > a then state = "worse"
        else state = "unchanged" end
        rows[#rows + 1] = {
            name = rec.name, id = rec.id, icon = rec.icon,
            was = a, now = b, state = state,
        }
    end
    for _, k in ipairs(nowOrder) do add(k, nowC[k]) end
    -- Causes that stopped entirely appear only in the earlier window,
    -- and they are the most useful rows on the panel - a pattern that
    -- ended is exactly what a player wants to be told.
    for k, rec in pairs(thenC) do add(k, rec) end

    table.sort(rows, function(a, b)
        local ra = math.abs(a.was - a.now)
        local rb = math.abs(b.was - b.now)
        if ra ~= rb then return ra > rb end
        return (a.was + a.now) > (b.was + b.now)
    end)
    if #rows == 0 then return nil end
    return { window = n, rows = rows, pulls = total }
end
