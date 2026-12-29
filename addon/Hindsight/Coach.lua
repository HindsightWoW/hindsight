-- Coach.lua (release 1, task 4; docs/coach/SPEC-2.0.md, "The ladder")
--
-- THE ENGINE, WITH NO SCREEN. One entry point, NS.Coach(), returning
-- the headline and up to two more items, highest rung first:
--
--   { id, rung, title, proof, check, basis, tab }
--
--   id     stable, like a finding id
--   rung   1 to 7, the spec's ladder
--   title  starts with a verb, 8 words at most
--   proof  one line, two numbers at most
--   check  what the next pull is measured on
--   basis  what it was compared with
--   tab    where it opens
--
-- It reads existing analysis and recomputes nothing: the deaths that
-- mattered (MM.BuildEncounterSummary / BuildRunSummary), Execution's
-- rows and its lead rule (NS.RotationDiff, NS.RowMayLead), and the
-- talents top players take that you don't (NS.BuildDiff().missing).
-- NS.Priorities stays as it is, for Deep dive. No item ever says "I don't know", "not compared" or "too
-- few": a rung that can't be judged does not apply, and rung 7 is
-- always there.

local _, NS = ...

-- ---- the limits, together; starting values, to be tuned ---------------
local L = {
    RECENT_DEATHS = 10,    -- rungs 1, 2: the last N counted deaths
    REPEAT_DEATHS = 3,     -- ... of which one cause killed you this often
    NO_PRESS_SHARE = 0.5,  -- rung 1: more than this share pressed nothing
    CLUSTER_SECONDS = 25,  -- deaths this close together give the time
    COOLDOWN_SHORT = 2,    -- rung 3: at least this many uses short
    MIN_WINDOW = 180,      -- rungs 3, 4: seconds alive (damage dealers)
    TALENT_SHARE = 0.8,    -- rung 6: 8 in 10 top players or more
    TITLE_WORDS = 8,
    NIGHT_GAP = NS.SESSION_GAP or 3 * 3600,  -- no pull this long: the next is a night's first (Core: one session rule)
    ITEMS = 3,             -- the headline and two more
    DONE_PULLS = 3,        -- task 5: pulls in a row past the moment, no death to it
    ROTATE_PULLS = 5,      -- task 5: pulls a fix gets before the next has a turn
}
NS.COACH_LIMITS = L

local function Words(s)
    local n = 0
    for _ in tostring(s or ""):gmatch("%S+") do n = n + 1 end
    return n
end
NS.CoachWords = Words

-- NS.Clock's rule (Rotation.lua), as Deep dive shows times: the seconds
-- cut, never rounded, so one death reads the same time on every screen
local function Clock(t)
    t = math.max(0, tonumber(t) or 0)
    if NS.Clock then return NS.Clock(t) end
    t = math.floor(t)
    return string.format("%d:%02d", math.floor(t / 60), t % 60)
end

-- "around 1:10" when the deaths to one cause sit at the same moment
local function Around(members)
    local lo, hi, sum, n = nil, nil, 0, 0
    for _, d in ipairs(members or {}) do
        local t = tonumber(d.t)
        if t then
            lo = (not lo or t < lo) and t or lo
            hi = (not hi or t > hi) and t or hi
            sum, n = sum + t, n + 1
        end
    end
    if n >= 2 and (hi - lo) <= L.CLUSTER_SECONDS then return Clock(sum / n) end
    return nil
end

-- At most TITLE_WORDS words: a name too long for it is cut, with "...".
local function Fit(t)
    if Words(t) <= L.TITLE_WORDS then return t end
    local w = {}
    for x in tostring(t):gmatch("%S+") do
        if #w == L.TITLE_WORDS then break end
        w[#w + 1] = x
    end
    return table.concat(w, " ") .. "\226\128\166"
end

-- a title with the time, unless that takes it past the word limit
local function Titled(base, at)
    if at then
        local t = base .. " around " .. at
        if Words(t) <= L.TITLE_WORDS then return t end
    end
    return Fit(base)
end

local function Cause(row)
    local nm = row and row.name
    if type(nm) ~= "string" or nm == "" or nm == "?" then return nil end
    return nm
end

-- ---- the inputs, read once -------------------------------------------
-- THE COACH LOOKS BACK OVER ONE SESSION (death history 2, owner, Dec 27):
-- tonight's pulls, else the last session's (or the last 20 when they carry
-- no time): NS.RecentRec, the rule Stay Alive and its trend read, never the
-- whole saved history. A key's runs are kept as they are.
local function DeathKeyRecent()
    local ok, key, rec, sel = pcall(NS.SelectedDeathKey)
    if not ok then return false end
    if type(rec) == "table" and type(rec.pulls) == "table" and NS.RecentRec then rec = NS.RecentRec(rec) end
    return true, key, rec, sel
end
local function DeathInputs()
    local MM = NS.MM
    if not (MM and NS.SelectedDeathKey) then return nil end
    local okK, key, rec, sel = DeathKeyRecent()
    if not okK or not key then return nil end
    if sel and sel.kind == "dungeon" then
        if not MM.BuildRunSummary then return nil end
        local ok, s = pcall(MM.BuildRunSummary, key)
        if not ok or not s then return nil end
        local runs = MM.Hist and MM.Hist().runs and MM.Hist().runs[key]
        local lastRun = runs and runs.runs and runs.runs[#runs.runs]
        local last = lastRun and MM.RunDeathsThatMattered and MM.RunDeathsThatMattered(lastRun) or {}
        return { summary = s, lastCounted = last, isKey = true }
    end
    if not MM.BuildEncounterSummary then return nil end
    local ok, s = pcall(MM.BuildEncounterSummary, rec or key)
    if not ok or not s then return nil end
    local pulls = (rec and rec.pulls) or (MM.Hist and MM.Hist().encounters[key] or {}).pulls or {}
    local lastPull = pulls[#pulls]
    local sizeKey = (rec and rec.difficultyID) and (tostring(key) .. "-" .. rec.difficultyID) or key
    local last = (lastPull and MM.PullDeathsThatMattered) and MM.PullDeathsThatMattered(lastPull, sizeKey) or {}
    -- follow-up is kept per boss and difficulty: only a known difficulty
    local follow = (rec and rec.difficultyID) and NS.CoachFollowState(sizeKey) or nil
    return { summary = s, lastCounted = last }, follow
end

local function RotInputs()
    if not NS.RotationDiff then return nil end
    local ok, rot = pcall(NS.RotationDiff)
    if not ok or type(rot) ~= "table" then return nil end
    return rot
end

local function Role(rot)
    local r = rot and rot.role
    if r == "HEALER" or r == "TANK" or r == "DAMAGER" then return r end
    return (NS.PlayerRole and NS.PlayerRole()) or "DAMAGER"
end

-- the comparison with top players stands on this pull's difficulty
local function SameDifficulty(rot)
    if not rot then return false end
    if (rot.kind or "boss") == "key" then return true end
    -- the same difficulty, or Mythic's data with the benchmark on (task 14)
    return rot.difficultyID ~= nil and rot.refDifficultyID ~= nil
        and NS.DiffMatches(rot.difficultyID, rot.refDifficultyID)
end

local function TopPlayers(rot)
    if rot and rot.refDifficulty and (rot.kind or "boss") ~= "key" then
        return "Top players on " .. rot.refDifficulty
    end
    return "Top players' keys"
end
local OWN_DEATHS = "Your own deaths"

-- "key" in Mythic+, "pull" on a boss (owner, after task 7): the word the
-- coach uses for one attempt. c.unit is set by NS.Coach.
local function Unit(c) return (c and c.unit) or "pull" end
local function SelectedIsKey()
    if not NS.SelectedDeathKey then return false end
    local ok, _, _, sel = pcall(NS.SelectedDeathKey)
    return ok and type(sel) == "table" and sel.kind == "dungeon" or false
end

-- What this pull is compared with, named for Focus's header (SPEC, "What
-- to compare with"): top players on its difficulty, else your own deaths.
function NS.CoachComparison(rot)
    if rot == nil then rot = RotInputs() end
    if SameDifficulty(rot) then return TopPlayers(rot) end
    return OWN_DEATHS
end
-- task 14: a Heroic or Normal pull compared with Mythic top players, by
-- the setting: the header says so in amber
function NS.CoachBenchmarked(rot)
    if rot == nil then rot = RotInputs() end
    if type(rot) ~= "table" or (rot.kind or "boss") == "key" or not SameDifficulty(rot) then return false end
    return tonumber(rot.difficultyID) ~= tonumber(rot.refDifficultyID)
end

-- ---- the rungs; each returns an item or nil ------------------------------
local R = {}

-- 1, 2: one thing keeps killing you
-- the most frequent NAMED cause: melee hits with no attacker saved rank
-- as "?", one row, and are never "one thing" to watch for
local function Repeat(dx)
    local s = dx and dx.summary
    for _, row in ipairs((s and s.countedRecent) or {}) do
        if (row.n or 0) < L.REPEAT_DEATHS then return nil end
        local name = Cause(row)
        if name then return row, name, s.countedRecentOf or L.RECENT_DEATHS end
    end
    return nil
end

R[1] = function(c)
    local top, name, of = Repeat(c.deaths)
    if not top then return nil end
    -- what the casts prove (SPEC, "Why a button wasn't pressed"): a death
    -- saved before release 1 doesn't say what was pressed, so it can
    -- only ever count toward rung 2
    local none = 0
    for _, d in ipairs(top.members or {}) do
        if d.pressedChecked and type(d.pressed) == "table" and #d.pressed == 0 then none = none + 1 end
    end
    if none <= top.n * L.NO_PRESS_SHARE then return nil end
    return {
        id = "SURVIVAL:defensive:" .. name, rung = 1,
        title = Titled("Use a defensive for " .. name, Around(top.members)),
        proof = string.format("%d of your last %d counted deaths, most with no defensive pressed", top.n, of),
        check = "Deaths to " .. name .. ", and defensive presses",
        basis = OWN_DEATHS, tab = "SURVIVAL", cause = name,
    }
end

R[2] = function(c)
    local top, name, of = Repeat(c.deaths)
    if not top then return nil end
    return {
        id = "SURVIVAL:repeat:" .. name, rung = 2,
        title = Titled("Watch for " .. name, Around(top.members)),
        proof = string.format("%d of your last %d counted deaths", top.n, of),
        check = "Deaths to " .. name,
        basis = OWN_DEATHS, tab = "SURVIVAL", cause = name,
    }
end

-- Execution's below-range rows that may lead (ruling 1.4, NS.RowMayLead):
-- a deviation, the same difficulty, enough logs, 180 s alive, and one
-- more cast would not change the answer. A row that says "you didn't"
-- beside a same-named row is withheld, as Execution's lead withholds it.
local function BelowRows(rot)
    if not (rot and NS.ExecutionState and NS.ExecutionState(rot) == "compared") then return {} end
    if not (NS.ExecutionGroups and NS.RowMayLead) then return {} end
    local g = NS.ExecutionGroups(rot)
    local names = {}
    for _, list in pairs(g) do
        for _, r in ipairs(list) do
            if r.name then names[r.name] = (names[r.name] or 0) + 1 end
        end
    end
    local out = {}
    for _, r in ipairs(g.below or {}) do
        local didnt = (r.perFight and (r.mineUses or 0) == 0) or (not r.perFight and (r.mine or 0) <= 0)
        local twin = (names[r.name or ""] or 0) > 1 and didnt
        if not twin and r.name and NS.RowMayLead(r, rot) then out[#out + 1] = r end
    end
    return out
end

local function AliveEnough(c)
    -- damage dealers: casts count toward the time alive (the counted
    -- window runs to the first death); under three minutes, off
    return (tonumber(c.rot and c.rot.window) or 0) >= L.MIN_WINDOW
end

-- 3: a damage or healing cooldown is underused
-- (one row's item, for rung 3 and for Quick Wins, task 9: nil when the
-- row is not a cooldown short by COOLDOWN_SHORT uses or more)
local function CooldownFix(r, c)
    if not (r.perFight and ((tonumber(r.theirUses) or 0) - (r.mineUses or 0)) >= L.COOLDOWN_SHORT) then
        return nil
    end
    local n = r.mineUses or 0
    return {
        id = "EXECUTION:cooldown:" .. tostring(r.id or r.name), rung = 3,
        title = Fit("Use " .. r.name .. " more"),
        proof = string.format("You used it %d %s; top players %.0f or more", n,
            n == 1 and "time" or "times", tonumber(r.loUses) or 0),
        check = "Uses of " .. r.name,
        basis = TopPlayers(c.rot), tab = "EXECUTION", spellID = r.id, name = r.name,
    }
end

R[3] = function(c)
    if not (SameDifficulty(c.rot) and AliveEnough(c)) then return nil end
    for _, r in ipairs(c.below) do
        local it = CooldownFix(r, c)
        if it then return it end
    end
    return nil
end

-- 3, too (task 12): a cooldown pressed late, or not at all, against the
-- windows where 9 in 10 top players press it. Only on the windows' own
-- difficulty, only "late" or "not used" (never "early"), one line a pull:
-- the earliest window. Any role. It ranks after rung 3's uses, ahead of
-- rung 4 and talents. c.timing: NS.CooldownTiming() for the shown pull.
local function TimingWhen(a, b)
    if a == ((NS.COOLDOWN_TIMING or {}).pre or -1) then return "by " .. Clock(b) end
    return "between " .. Clock(a) .. " and " .. Clock(b)
end
local function TimingFix(c)
    local ct = c.timing
    local r = NS.CooldownTimingMiss and NS.CooldownTimingMiss(ct)
    if not r then return nil end
    local nm = (NS.SpellName and NS.SpellName(r.id)) or ("spell " .. tostring(r.id))
    local title, proof
    if r.verdict == "late" then
        -- "You pressed Stasis at 3:31. Most top players press it between 2:56 and 3:13."
        title = Fit("You pressed " .. nm .. " at " .. Clock(r.t))
        proof = "Most top players press it " .. TimingWhen(r.a, r.b)
    else
        -- "Most top players press Rewind between 1:46 and 1:50. You didn't."
        -- (the 8-word title can't hold the first sentence: it is the proof)
        title = Fit("You didn't press " .. nm)
        proof = "Most top players press it " .. TimingWhen(r.a, r.b)
    end
    return {
        id = "EXECUTION:timing:" .. tostring(r.id), rung = 3, timing = true,
        title = title, proof = proof,
        check = "When you press " .. nm,
        basis = "Top players on " .. tostring(ct.diffName or "Mythic"), tab = "EXECUTION",
        spellID = r.id, name = nm, at = r.a,
        -- the window and the press, for the next-pull "why" (task 12b)
        wa = r.a, wb = r.b, wt = r.t, wv = r.verdict,
    }
end
NS.CoachTimingFix = TimingFix

-- 3, too (spec research, Dec 25): BURST ALIGNMENT for damage dealers. Two
-- cooldowns top players press together (burstpairs.py: prof.burstPairs =
-- { { A, B, limit }, ... }, strongest first, and prof.burstPairsDiff): of
-- A's presses, 6 in 10 or more have B within 5 s, three times chance or
-- more, never within 0.3 s (one press or a macro), and a limit at which 1
-- in 10 top players or fewer would be told wrongly. On the pull shown, the
-- press of A furthest from the nearest B, past that limit, with the limit's
-- time left after it before the pull ended or you died. Raid bosses, the
-- pairs' own difficulty, the data's spec. { a, b, at, apart, limit } or nil.
-- p and prof can be handed in (harness_specresearch).
local PAIR_DIFF = { lfr = 17, normal = 14, heroic = 15, mythic = 16 }
function NS.BurstDrift(p, prof)
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    if type(p) ~= "table" or p.kind == "key" or not NS.CooldownPresses then return nil end
    if prof == nil and NS.MyProfile then
        local key
        prof, key = NS.MyProfile()
        if p.specKey and key and tostring(p.specKey) ~= tostring(key) then return nil end
    end
    if type(prof) ~= "table" or type(prof.burstPairs) ~= "table" then return nil end
    local dk = type(prof.burstPairsDiff) == "string" and PAIR_DIFF[prof.burstPairsDiff:lower()] or nil
    if not dk or not NS.DiffMatches(p.difficultyID, dk) then return nil end
    local stop = tonumber(p.diedAt) or tonumber(p.duration) or 0
    local want = {}
    for _, r in ipairs(prof.burstPairs) do
        local a, b = tonumber(r[1]), tonumber(r[2])
        if a and b then want[a], want[b] = true, true end
    end
    local pr = NS.CooldownPresses(p, want)
    for _, r in ipairs(prof.burstPairs) do
        local a, b, lim = tonumber(r[1]), tonumber(r[2]), tonumber(r[3])
        local tb = {}
        for _, t in ipairs(pr[b] or {}) do if t <= stop then tb[#tb + 1] = t end end
        if a and b and lim and tb[1] then
            local worst
            for _, t in ipairs(pr[a] or {}) do
                if t <= stop - lim then
                    local d
                    for _, u in ipairs(tb) do
                        local x = math.abs(u - t)
                        if not d or x < d then d = x end
                    end
                    if d and (not worst or d > worst.apart) then worst = { a = a, b = b, at = t, apart = d, limit = lim } end
                end
            end
            if worst and worst.apart > lim then worst.diffID = dk; return worst end
        end
    end
    return nil
end

-- POTIONS AND ON-USE TRINKETS WITH YOUR OWN COOLDOWNS (owner, Dec 27). A
-- potion's clock time follows the raid's Bloodlust call, so it is judged
-- against your cooldowns instead. The build (itemburst.py) keeps, per spec
-- and raid boss, prof.itemBurst = { { item, cooldown, limit, "potion" or
-- "trinket" }, ... } where top players press the item within 5 s of that
-- cooldown (6 in 10 of its presses, three times chance) and 1 in 10 of them
-- or fewer would be told wrongly, held out; prof.itemBurstDiff, the logs'
-- difficulty; and prof.prePot where 9 in 10 drink a potion before the pull.
-- On the pull shown, raid bosses, that difficulty, the data's spec, every
-- role:
--   an item you pressed (a trinket only when you wear it: its on-use spell
--   is the id, NS.EquippedOnUseSpells, or you pressed it on the pull), with
--   the cooldown pressed: the press furthest from the nearest press of the
--   cooldown, past the limit, with the limit's time left after it
--     { item, cd, kind, at, apart, later, limit }
--   prePot, a pull that saved its presses before the pull (preAt), and no
--   potion among them: { pre = true }
-- A list in the data's order, the line before the pull last; nil when
-- there is nothing to say. p, prof and worn can be handed in (harness_dec27).
function NS.ItemBurst(p, prof, worn)
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    if type(p) ~= "table" or p.kind == "key" or not NS.CooldownPresses then return nil end
    if prof == nil and NS.MyProfile then
        local key
        prof, key = NS.MyProfile()
        if p.specKey and key and tostring(p.specKey) ~= tostring(key) then return nil end
    end
    if type(prof) ~= "table" or (type(prof.itemBurst) ~= "table" and not prof.prePot) then return nil end
    local dk = type(prof.itemBurstDiff) == "string" and PAIR_DIFF[prof.itemBurstDiff:lower()] or nil
    if not dk or not NS.DiffMatches(p.difficultyID, dk) then return nil end
    if worn == nil then worn = NS.EquippedOnUseSpells and NS.EquippedOnUseSpells() or {} end
    local stop = tonumber(p.diedAt) or tonumber(p.duration) or 0
    local want = {}
    for _, r in ipairs(type(prof.itemBurst) == "table" and prof.itemBurst or {}) do
        local a, b = tonumber(r[1]), tonumber(r[2])
        if a and b then want[a], want[b] = true, true end
    end
    local pr = NS.CooldownPresses(p, want)
    local out = {}
    for _, r in ipairs(type(prof.itemBurst) == "table" and prof.itemBurst or {}) do
        local a, b, lim, kind = tonumber(r[1]), tonumber(r[2]), tonumber(r[3]), tostring(r[4] or "potion")
        local mine = {}
        for _, t in ipairs(a and pr[a] or {}) do if t >= 0 and t <= stop then mine[#mine + 1] = t end end
        local tb = {}
        for _, t in ipairs(b and pr[b] or {}) do if t <= stop then tb[#tb + 1] = t end end
        local wears = kind ~= "trinket" or worn[a] == true or #mine > 0
        if a and b and lim and wears and tb[1] then
            local worst
            for _, t in ipairs(mine) do
                if t <= stop - lim then
                    local d, near
                    for _, u in ipairs(tb) do
                        local x = math.abs(u - t)
                        if not d or x < d then d, near = x, u end
                    end
                    if d and (not worst or d > worst.apart) then
                        worst = { item = a, cd = b, kind = kind, at = t, apart = d, later = t > near, limit = lim }
                    end
                end
            end
            if worst and worst.apart > lim then worst.diffID = dk; out[#out + 1] = worst end
        end
    end
    if prof.prePot and type(p.preAt) == "table" then
        local pots = {}
        for id, v in pairs((NS.GameLists or {}).consumables or {}) do if v == "potion" then pots[tonumber(id)] = true end end
        -- and the build's potions off that list (Potion of Recklessness)
        for _, r in ipairs(type(prof.itemBurst) == "table" and prof.itemBurst or {}) do
            if r[4] == "potion" and tonumber(r[1]) then pots[tonumber(r[1])] = true end
        end
        local drank = false
        for _, id in ipairs(type(p.preID) == "table" and p.preID or {}) do if pots[tonumber(id)] then drank = true end end
        if not drank then out[#out + 1] = { pre = true, diffID = dk } end
    end
    return out[1] and out or nil
end

-- the line for one: "Top players drink Light's Potential with Dragonrage.
-- Yours was 40 s later." / "Top players drink a potion before the pull.
-- You didn't."
function NS.ItemBurstLine(f)
    if type(f) ~= "table" then return nil end
    if f.pre then return "Top players drink a potion before the pull. You didn't." end
    local ni = (NS.SpellName and NS.SpellName(f.item)) or ("spell " .. tostring(f.item))
    local nc = (NS.SpellName and NS.SpellName(f.cd)) or ("spell " .. tostring(f.cd))
    return string.format("Top players %s %s with %s. Yours was %d s %s.", (f.kind == "trinket") and "use" or "drink",
        ni, nc, math.floor(f.apart + 0.5), f.later and "later" or "earlier")
end

-- "Top players press Breath of Sindragosa with Frostwyrm's Fury. Yours
-- were 40 s apart." Damage dealers only; it ranks after the timing fix.
-- c.align: NS.BurstDrift() for the shown pull.
local function AlignFix(c)
    if c.role ~= "DAMAGER" or c.unit == "key" then return nil end
    local r = c.align
    if type(r) ~= "table" then return nil end
    local na = (NS.SpellName and NS.SpellName(r.a)) or ("spell " .. tostring(r.a))
    local nb = (NS.SpellName and NS.SpellName(r.b)) or ("spell " .. tostring(r.b))
    local apart = math.floor(r.apart + 0.5)
    return {
        id = "EXECUTION:align:" .. tostring(r.a) .. ":" .. tostring(r.b), rung = 3, align = true,
        title = Fit("Press " .. na .. " with " .. nb),
        proof = "Top players press " .. na .. " with " .. nb .. ". Yours were " .. apart .. " s apart",
        check = "When you press " .. na .. " and " .. nb,
        basis = "Top players on " .. tostring((NS.DifficultyName and r.diffID and NS.DifficultyName(r.diffID)) or "Mythic"),
        tab = "EXECUTION", spellID = r.a, name = na, at = r.at,
    }
end
NS.CoachAlignFix = AlignFix

-- 4: a core ability is undercast; damage dealers, and healers for a spell
-- top players press whenever it's ready (ReadyCast, task 12b part 3)
-- A SPELL TOP PLAYERS PRESS WHENEVER IT'S READY (task 12b, part 3): their
-- 8 in 10 range is narrow next to their typical (p90 - p10 at most
-- READY_SPREAD of p50), and it isn't "depends on the fight". Healers get a
-- casting fix only for these: for the rest, how often they cast depends
-- on what needs healing.
L.READY_SPREAD = 0.40
local function ReadyCast(r)
    if type(r) ~= "table" or r.perFight then return false end
    if r.kind == "situational" or r.kind == "contextual" or r.kind == "variable" then return false end
    local p10, p50, p90 = tonumber(r.p10), tonumber(r.p50), tonumber(r.p90)
    if not (p10 and p50 and p90) or p50 <= 0 then return false end
    -- fair to compare on this boss (the build's rate check, screenshot fix
    -- 7, Dec 26; every row since follow-up 1): at most 2 in 10 top players
    -- would be told wrongly
    if r.fair then return true end
    return (p90 - p10) <= L.READY_SPREAD * p50
end
NS.CoachReadyCast = ReadyCast

-- the roles a casting fix (rung 4) is for: damage dealers, and healers
-- for a spell top players press whenever it's ready
local function CastRole(role, r)
    return role == "DAMAGER" or (role == "HEALER" and (r == nil or ReadyCast(r)))
end

local function CastFix(r, c)
    if r.perFight then return nil end
    if not CastRole(c.role, r) then return nil end
    -- whole casts over the time compared (owner, after task 7),
    -- counted as the lead rule counts them (NS.RowMayLead): yours
    -- rounded, top players' rounded down
    local T = (tonumber(c.rot and c.rot.window) or 0) / 60
    local n = math.floor((tonumber(r.mine) or 0) * T + 0.5)
    local top = math.floor((tonumber(r.p10) or 0) * T)
    return {
        id = "EXECUTION:cast:" .. tostring(r.id or r.name), rung = 4,
        title = Fit("Cast " .. r.name .. " more"),
        proof = string.format("You cast it %d %s; top players %d or more",
            n, n == 1 and "time" or "times", top),
        check = "Casts of " .. r.name,
        basis = TopPlayers(c.rot), tab = "EXECUTION", spellID = r.id, name = r.name,
    }
end

R[4] = function(c)
    if not CastRole(c.role) then return nil end
    if not (SameDifficulty(c.rot) and AliveEnough(c)) then return nil end
    for _, r in ipairs(c.below) do
        local it = CastFix(r, c)
        if it then return it end
    end
    return nil
end

-- 5: you died early on the last pull (it has a counted death)
R[5] = function(c)
    local d = c.deaths and c.deaths.lastCounted and c.deaths.lastCounted[1]
    if not d then return nil end
    -- a melee death is named by its attacker (MM.CauseName)
    local name = Cause({ name = NS.MM and NS.MM.CauseName and NS.MM.CauseName(d) })
    if not name then
        -- the recap didn't say what killed you (hidden, a trash death, or
        -- a melee hit with no attacker saved): the time is still true,
        -- and "nothing stands out" after a death would not be
        return {
            id = "SURVIVAL:early:" .. Clock(d.t), rung = 5,
            title = "Stay alive past " .. Clock(d.t),
            proof = "You died at " .. Clock(d.t) .. " on the last " .. Unit(c),
            check = "Time alive on the next " .. Unit(c),
            basis = OWN_DEATHS, tab = "SURVIVAL", at = tonumber(d.t),
        }
    end
    return {
        id = "SURVIVAL:early:" .. name, rung = 5,
        title = Fit("Watch for " .. name),
        proof = "It killed you at " .. Clock(d.t) .. " on the last " .. Unit(c),
        check = "Deaths to " .. name,
        basis = OWN_DEATHS, tab = "SURVIVAL", cause = name, at = tonumber(d.t),
    }
end

-- 6: talents most top players take, on your difficulty
-- Counted from NS.BuildDiff().missing, one talent at a time: NS.Priorities
-- groups two or more as one "BUILD:take-group" finding, which the rung
-- used to miss. nil: the talents can't be judged on this pull.
local function TalentGap(c)
    if not (SameDifficulty(c.rot) and NS.BuildDiff) then return nil end
    local ok, diff = pcall(NS.BuildDiff)
    if not ok or type(diff) ~= "table" or diff.tooFew then return nil end
    local of = tonumber(diff.samples) or 0
    if of <= 0 then return nil end
    local n, least, list = 0, nil, {}
    for _, m in ipairs(diff.missing or {}) do
        local k = tonumber(m.count) or 0
        if k / of >= L.TALENT_SHARE then
            n = n + 1
            if not least or k < least then least = k end
            list[#list + 1] = { name = m.name, icon = m.icon, spellID = m.spellID }
        end
    end
    return { n = n, least = least, of = of, list = list }
end

R[6] = function(c)
    local gap = TalentGap(c)
    if not gap or gap.n == 0 then return nil end
    local n, least, of = gap.n, gap.least, gap.of
    return {
        id = "BUILD:talents", rung = 6,
        title = string.format("Check %d %s", n, n == 1 and "talent" or "talents"),
        proof = (least == of) and string.format("All %d top players take %s", of, n == 1 and "it" or "each")
            or string.format("At least %d of %d top players take %s", least, of, n == 1 and "it" or "each"),
        check = "Talents on the next " .. Unit(c),
        basis = TopPlayers(c.rot), tab = "BUILD",
        talents = gap.list,      -- the talents, by name (Coach Summary's why)
    }
end

-- 7: none of these
-- What this pull let the coach check (owner, after task 7): rung 7 says
-- only that. deaths: a saved history to read; casts (damage dealers,
-- rungs 3 and 4) or cooldowns (others, rung 3): compared with top players
-- on this difficulty, alive long enough; talents: compared with top
-- players and none missing (never "talents" while one is missing).
local function Checked(c)
    local k = { deaths = c.deaths ~= nil }
    local rot = c.rot
    if SameDifficulty(rot) and AliveEnough(c) and NS.ExecutionState
        and NS.ExecutionState(rot) == "compared" then
        if c.role == "DAMAGER" then k.casts = true else k.cooldowns = true end
    end
    local gap = TalentGap(c)
    if gap and gap.n == 0 then k.talents = true end
    return k
end

local function List(words)
    if #words <= 1 then return words[1] or "" end
    return table.concat(words, ", ", 1, #words - 1) .. " and " .. words[#words]
end

R[7] = function(c)
    local basis = OWN_DEATHS
    if SameDifficulty(c.rot) then basis = TopPlayers(c.rot) .. ", and " .. OWN_DEATHS:lower() end
    local k = Checked(c)
    local w = {}
    for _, name in ipairs({ "deaths", "casts", "cooldowns", "talents" }) do
        if k[name] then w[#w + 1] = name end
    end
    return {
        id = "OVERVIEW:none", rung = 7,
        title = "Keep going. Nothing stands out.",
        proof = #w > 0 and ("Checked: " .. List(w)) or ("No " .. Unit(c) .. " to check yet"),
        check = "The next " .. Unit(c),
        basis = basis, tab = "OVERVIEW",
        -- Coach Summary's green "ON TRACK" only when casts or cooldowns
        -- were compared; otherwise a grey "LAST PULL"
        checked = k, compared = (k.casts or k.cooldowns) and true or false,
    }
end
NS.COACH_RUNGS = R   -- harness_coach removes one at a time

-- when a saved pull ended, by the wall clock: its savedAt, else its start
-- and length (a key run is saved with no encounter id, so no savedAt)
local function PullEndedAt(p)
    local at = tonumber(p.savedAt)
    if at then return at end
    local a = tonumber(p.startedAt)
    return (a and a > 1e9) and (a + (tonumber(p.duration) or 0)) or nil
end
-- a dungeon's content: a key, or a boss pull on a dungeon difficulty
-- (normal, heroic, keystone, mythic, timewalking); any other boss pull is a raid's
local DUNGEON_DIFF = { [1] = true, [2] = true, [8] = true, [23] = true, [24] = true }
local function IsKeyContent(p)
    return p.kind == "key" or DUNGEON_DIFF[tonumber(p.difficultyID) or -1] == true
end

-- before the first pull of a night, talents come first: that is when
-- they can be changed. Only pulls of the screen's kind of content count
-- (owner, Dec 28: a morning of keys took "Before your first pull today"
-- off a raid boss's talents): raid pulls on a raid boss, keys and dungeon
-- bosses on a dungeon. isKey: the screen is a dungeon's
local function NightsFirst(isKey)
    if type(time) ~= "function" then return false end
    isKey = isKey and true or false
    local at
    local function see(p)
        if type(p) == "table" and IsKeyContent(p) == isKey then
            local t = PullEndedAt(p)
            if t and (not at or t > at) then at = t end
        end
    end
    see(HindsightCharDB and HindsightCharDB.lastPull)
    for _, p in pairs((HindsightCharDB and HindsightCharDB.pulls) or {}) do see(p) end
    if not at then return false end
    return (time() - at) >= L.NIGHT_GAP
end
NS.CoachNightsFirst = NightsFirst   -- harness_dec28

-- The inputs can be handed in (harness_coach); otherwise they are read.
function NS.Coach(inputs)
    local c = inputs or {}
    if not inputs then
        c.deaths, c.follow = DeathInputs()
        c.rot = RotInputs()
        -- the build the shown pull was on (task 11: a casting fix is
        -- followed on the spec and hero tree it was shown on)
        c.spec, c.hero = NS.CoachSplitBuild(NS.SelectedPull and NS.SelectedPull() or nil)
    end
    c.role = c.role or Role(c.rot)
    if not c.unit then
        local key = (c.rot and c.rot.kind == "key") or (c.deaths and c.deaths.isKey)
            or (not inputs and SelectedIsKey())
        c.unit = key and "key" or "pull"
    end
    c.below = c.below or BelowRows(c.rot)
    local found = {}
    if not inputs then
        local okT, ct = pcall(NS.CooldownTiming or function() end)
        c.timing = okT and ct or nil
        -- c.align: NS.BurstDrift() for the shown pull (spec research, Dec 25)
        local okA, al = pcall(NS.BurstDrift)
        c.align = okA and al or nil
    end
    for rung = 1, 6 do
        local fn = R[rung]
        local ok, item = pcall(fn or function() end, c)
        if ok and type(item) == "table" then found[#found + 1] = item end
        -- task 12: the timing fix ranks with rung 3's cooldown fixes
        if rung == 3 and R[3] then
            local okT, t = pcall(TimingFix, c)
            if okT and type(t) == "table" then found[#found + 1] = t end
            -- spec research (Dec 25): burst alignment, after the timing fix
            local okA, a = pcall(AlignFix, c)
            if okA and type(a) == "table" then found[#found + 1] = a end
        end
    end
    if c.follow then found = NS.CoachApplyFollow(found, c.follow, c) end
    -- one cause, one item: rung 2 restates rung 1; rung 5 restates either
    local out, causes = {}, {}
    local talentFirst = (inputs and inputs.nightsFirst) or (not inputs and NightsFirst(c.unit == "key"))
    if talentFirst then
        for i, it in ipairs(found) do
            if it.rung == 6 then
                table.remove(found, i); table.insert(found, 1, it)
                it.nightsFirst = true      -- said so on Coach Summary
                break
            end
        end
    end
    for _, it in ipairs(found) do
        if #out >= L.ITEMS then break end
        if not (it.cause and causes[it.cause]) then
            out[#out + 1] = it
            if it.cause then causes[it.cause] = true end
        end
    end
    if #out == 0 then out[1] = R[7](c) end
    return out
end

-- THE TALENTS BY NAME (owner, Dec 22 and 23): "Talent A, Talent B and
-- Talent C. At least 8 of 10 top players take each." Four by name at
-- most; past that, three and "N more". Coach Summary's why and Deep
-- dive's lead both say it, before the night's first pull.
function NS.CoachTalentWhy(head)
    local names = {}
    for _, t in ipairs(head and head.talents or {}) do if t.name then names[#names + 1] = t.name end end
    if #names == 0 then return nil end
    local shown = (#names > 4) and 3 or #names
    local why = {}
    for i = 1, shown do
        if i > 1 then why[#why + 1] = { (i == shown and shown == #names) and " and " or ", " } end
        why[#why + 1] = { tostring(names[i]), true }
    end
    if shown < #names then why[#why + 1] = { string.format(" and %d more", #names - shown) } end
    why[#why + 1] = { ". " .. tostring(head.proof or "") .. "." }
    return why
end

-- ============================================================
-- FOLLOW-UP ON DEATHS (release 1, task 5)
-- ============================================================
--
-- Saved per boss and difficulty (HindsightCharDB.coachFollow["<enc>-<diff>"]):
-- the current fix, when it was first shown, and the pulls since. Updated
-- once after each pull (NS.CoachAfterPull, from MM_Core's EndPull), never
-- by reading the coach, so drawing a screen changes nothing.
--
--   done      DONE_PULLS pulls in a row that got past the usual moment
--             (the median time of the counted deaths to it) without a
--             counted death to it. A pull that ended, or a life that
--             ended, before that moment counts neither way.
--   rotated   after ROTATE_PULLS pulls not done, the next death fix gets
--             a turn, so the player isn't nagged; the first rests for
--             ROTATE_PULLS pulls. With no other fix to give a turn to it
--             stays: "nothing stands out" would not be true.
--   fixed     said once, for a fix that reached rung 1 or 2: shown until
--             the next pull, then the coach moves on. A rung 5 fix that is
--             done goes away without a message. A done cause can be picked
--             again only after it kills you again.
--
-- Only death fixes (rungs 1, 2 and 5, with a known cause) are followed.

function NS.CoachFollowState(key)
    if not key then return nil end
    HindsightCharDB = HindsightCharDB or {}
    local all = HindsightCharDB.coachFollow or {}
    HindsightCharDB.coachFollow = all
    local st = all[key]
    if type(st) ~= "table" then
        st = { n = 0, done = {}, rested = {} }
        all[key] = st
    end
    st.done, st.rested = st.done or {}, st.rested or {}
    -- Melee is named by its attacker now (MM.CauseName): a follow-up
    -- saved on the plain melee label, by an earlier build, is dropped
    local plain = NS.MM and NS.MM.MELEE_LABEL
    if type(plain) == "string" then
        if st.cur and st.cur.cause == plain then st.cur = nil end
        if st.fixed and st.fixed.cause == plain then st.fixed = nil end
        st.done[plain], st.rested[plain] = nil, nil
    end
    return st
end

local function Median(list)
    local t = {}
    for _, d in ipairs(list or {}) do if tonumber(d.t) then t[#t + 1] = tonumber(d.t) end end
    if #t == 0 then return nil end
    table.sort(t)
    local m = math.floor((#t + 1) / 2)
    return (#t % 2 == 1) and t[m] or (t[m] + t[m + 1]) / 2
end

-- the death fixes this history gives now, best first (rungs 1, 2, 5)
local function DeathFixes(deaths)
    local out = {}
    for _, it in ipairs(NS.Coach({ deaths = deaths, below = {}, role = "DAMAGER" })) do
        if it.cause and (it.rung == 1 or it.rung == 2 or it.rung == 5) then out[#out + 1] = it end
    end
    return out
end

local function MomentOf(summary, cause)
    for _, row in ipairs((summary and summary.countedClusters) or {}) do
        if row.name == cause then return Median(row.members) end
    end
    return nil
end

-- AFTER A PULL (release 1, task 10; SPEC-2.0, "The screens"): one chat
-- line with the fix, in Coach Summary's own words: its label, the title
-- and the proof. isKey: a key, never a pull.
function NS.CoachChatLine(isKey)
    local ok, list = pcall(NS.Coach)
    local head = ok and type(list) == "table" and list[1]
    if type(head) ~= "table" or not head.title or head.title == "" then return nil end
    local unit = isKey and "key" or "pull"
    local onTrack = (head.rung == 7 and head.compared) or head.onTrack
    local label = head.fixed and "Fixed"
        or (onTrack and "On track") or (head.rung == 7 and ("Last " .. unit)) or ("For next " .. unit)
    local function sentence(s)
        s = tostring(s or ""):gsub("%s+$", "")
        if s == "" then return "" end
        return s:find("[%.!?]$") and s or (s .. ".")
    end
    local line = label .. ": " .. sentence(head.title)
    if head.proof and head.proof ~= "" then line = line .. " " .. sentence(head.proof) end
    local T = NS.T
    local colour = NS.UI and NS.UI.CoachAccent and NS.UI.CoachAccent(head)
    return (T and colour) and (T.hex(colour, label .. ":") .. line:sub(#label + 2)) or line, line
end

-- Says the fix in chat once, after a pull or a key, only while chat
-- messages are on (Settings: "Pull results" or "Everything"; "Quiet" says
-- nothing). Called by MM_Core's EndPull and EndRun once the pull is saved.
function NS.CoachChat(isKey)
    local MM = NS.MM
    local lvl = MM and MM.ChatLevel and MM.ChatLevel() or "quiet"
    if lvl == "quiet" then return nil end
    if NS.DemoScene then return nil end
    local line = NS.CoachChatLine(isKey)
    if line and NS.Print then NS.Print(line) end
    return line
end

-- One pull of `key` was just saved: move its follow-up on.
-- history: optional, the encounter record (else MM's saved one for key).
function NS.CoachAfterPull(key, history)
    local MM = NS.MM
    if not (MM and MM.BuildEncounterSummary and MM.PullDeathsThatMattered) then return nil end
    local enc = history or (MM.Hist and MM.Hist().encounters[key])
    enc = (MM.CountedEncounter and MM.CountedEncounter(enc)) or enc
    -- one session, as the coach reads everywhere (death history 2)
    if type(enc) == "table" and type(enc.pulls) == "table" and NS.RecentRec then enc = NS.RecentRec(enc) end
    if type(enc) ~= "table" or type(enc.pulls) ~= "table" or #enc.pulls == 0 then return nil end
    local st = NS.CoachFollowState(key)
    st.n = st.n + 1
    local pull = enc.pulls[#enc.pulls]
    local counted = MM.PullDeathsThatMattered(pull, key)
    local hitBy = {}
    for _, d in ipairs(counted) do
        local nm = MM.CauseName and MM.CauseName(d)
        if nm then hitBy[nm] = true end
    end
    -- how far you got: your first death, else the pull's end
    local alive = tonumber(pull.duration) or 0
    for _, d in ipairs(pull.deaths or {}) do
        if tonumber(d.t) and d.t < alive then alive = d.t end
    end
    st.fixed = nil                                  -- said once, on the pull before
    for cause in pairs(st.done) do                  -- it killed you again: it can return
        if hitBy[cause] then st.done[cause] = nil end
    end
    for cause, at in pairs(st.rested) do
        if st.n - at >= L.ROTATE_PULLS then st.rested[cause] = nil end
    end
    local s = MM.BuildEncounterSummary(enc)
    local cur = st.cur
    if cur then
        cur.since = (cur.since or 0) + 1
        -- the usual moment, over every counted death to it so far
        cur.moment = MomentOf(s, cur.cause) or cur.moment
        -- how this pull went, for Coach Summary's line (task 7): "hit"
        -- (it killed you again, at lastAt), "past" (past the moment
        -- without it) or "short" (ended first: neither way)
        cur.lastAt = nil
        if hitBy[cur.cause] then
            cur.streak, cur.last, cur.hitPull = 0, "hit", st.n
            for _, d in ipairs(counted) do
                if MM.CauseName and MM.CauseName(d) == cur.cause then cur.lastAt = tonumber(d.t); break end
            end
        elseif cur.moment and alive > cur.moment then
            cur.streak, cur.last = (cur.streak or 0) + 1, "past"
        else
            cur.last = "short"                      -- shorter: neither way
        end
        -- the best rung it reached while followed: a one-off death
        -- (rung 5) that became a repeat (rung 2) earns the message
        for _, it in ipairs(DeathFixes({ summary = s, lastCounted = counted })) do
            if it.cause == cur.cause and it.rung < (cur.rung or 7) then cur.rung = it.rung end
        end
        if (cur.streak or 0) >= L.DONE_PULLS then
            -- "fixed" only for a fix on rung 1 or 2 (owner, after task 5):
            -- a rung 5 fix, one early death, goes away without a message
            if (cur.rung or 7) <= 2 then
                st.fixed = { cause = cur.cause, rung = cur.rung, moment = cur.moment, pulls = cur.streak }
            end
            st.done[cur.cause] = st.n
            st.cur = nil
        elseif cur.since >= L.ROTATE_PULLS then
            for _, it in ipairs(DeathFixes({ summary = s, lastCounted = counted })) do
                if it.cause ~= cur.cause and not st.done[it.cause] and not st.rested[it.cause] then
                    st.rested[cur.cause] = st.n
                    st.cur = nil
                    break
                end
            end
        end
    end
    if not st.cur then
        for _, it in ipairs(DeathFixes({ summary = s, lastCounted = counted })) do
            if not st.done[it.cause] and not st.rested[it.cause] then
                st.cur = { cause = it.cause, rung = it.rung, id = it.id,
                    shownAt = (type(time) == "function") and time() or nil, shownPull = st.n,
                    since = 0, streak = 0, moment = MomentOf(s, it.cause) or (counted[1] and counted[1].t),
                    item = { id = it.id, rung = it.rung, title = it.title, proof = it.proof,
                        check = it.check, basis = it.basis, tab = it.tab, cause = it.cause } }
                -- the last pull it killed you on, counted in st.n
                for j = #enc.pulls, 1, -1 do
                    local hit = false
                    for _, d in ipairs(MM.PullDeathsThatMattered(enc.pulls[j], key)) do
                        if MM.CauseName and MM.CauseName(d) == it.cause then hit = true; break end
                    end
                    if hit then st.cur.hitPull = st.n - (#enc.pulls - j); break end
                end
                break
            end
        end
    end
    return st
end

-- ============================================================
-- STAY ALIVE IN FOCUS (release 1, task 8)
-- ============================================================
--
-- WHY A BUTTON WASN'T PRESSED (SPEC-2.0): for one death that counted,
-- what each personal defensive was doing, in the spec's words:
--
--   ready, and you died        "Obsidian Scales was ready"
--   on cooldown                "Obsidian Scales: used at 0:40, back at 2:10"
--                              ("...: on cooldown, back at 2:10" when it
--                              was pressed before the 10 s saved)
--   pressed in the last 2 s    "Obsidian Scales: pressed too late"
--   the game won't say         nothing (Deep dive says "can't tell")
--
-- Read only from deaths saved since release 1 (pressedChecked is saved
-- with them). Before that, "ready" was wrong - a spell with charges read
-- ready even 37 s after it was pressed - and its cooldown reads came from
-- the same code, so an older death says nothing here. Group tools are
-- left out, as in `avail`. When the death saved that nothing was pressed
-- in the 10 s before, that comes first: it is what the casts prove.
L.TOO_LATE = 2      -- seconds: a press this close to the death was too late

-- READY FROM THE PULL'S OWN CASTS (owner, Dec 23): a defensive the game
-- wouldn't read at the death is ready when it wasn't pressed in the pull
-- or in the 40 s before it (the before-pull list), as the timeline's
-- tooltips read presses. The selected pull's casts decide it; for any
-- other saved pull, the defensive presses its castLog summary keeps
-- ("dp", saved since Dec 23). Otherwise it stays "can't tell".
local function PullOfDeath(d)
    local p = NS.SelectedPull and NS.SelectedPull() or nil
    if type(p) ~= "table" or type(p.castAt) ~= "table" or type(d) ~= "table" then return nil end
    local died, t = tonumber(p.diedAt), tonumber(d.t)
    if not (died and t) or math.abs(died - t) > 2 then return nil end
    return p
end
-- the class's personal defensives, for a spec key ("Evoker:Preservation")
local function PersonalDefensives(specKey)
    local cls = type(specKey) == "string" and specKey:match("^([^:]+):")
    cls = cls and cls:upper():gsub("%s", "") or nil
    local MM = NS.MM
    local okP, list = pcall((MM and MM.ClassPresetList) or function() return {} end, cls)
    local want = {}
    for _, id in ipairs(okP and type(list) == "table" and list or {}) do
        if not (MM and MM.IsExternalDefensive and MM.IsExternalDefensive(id)) then want[tonumber(id)] = true end
    end
    return want
end
-- a pull's defensive presses, "sid:t,..." with whole seconds (before the
-- pull negative), sorted by time; "" when none. For its castLog summary.
function NS.CoachDefensivePressCode(p)
    if type(p) ~= "table" or not NS.CooldownPresses then return nil end
    local want = PersonalDefensives(p.specKey)
    if not next(want) then return nil end
    local ok, pr = pcall(NS.CooldownPresses, p, want)
    if not ok or type(pr) ~= "table" then return nil end
    local list = {}
    for sid, ts in pairs(pr) do
        for _, t in ipairs(ts) do list[#list + 1] = { sid = sid, t = math.floor(t) } end
    end
    table.sort(list, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.sid < b.sid end)
    local parts = {}
    for i = 1, math.min(#list, 30) do parts[i] = list[i].sid .. ":" .. list[i].t end
    return table.concat(parts, ",")
end
-- the saved pull a death belongs to (the deaths are the pull's own
-- tables), and its castLog summary's defensive presses: { [sid] = {t...} },
-- or nil when that pull has none saved
local function SummaryPressesOf(d)
    local MM = NS.MM
    if not (MM and NS.SelectedDeathKey and type(d) == "table") then return nil end
    local okK, key, rec, sel = DeathKeyRecent()
    if not okK or not key or (sel and sel.kind == "dungeon") then return nil end
    local list = (rec and rec.pulls) or (MM.Hist and (MM.Hist().encounters[key] or {}).pulls)
    local q
    for _, x in ipairs(type(list) == "table" and list or {}) do
        for _, y in ipairs(type(x.deaths) == "table" and x.deaths or {}) do if y == d then q = x end end
        if q then break end
    end
    local qts = q and tonumber(q.ts)
    if not qts then return nil end
    local diff = (rec and rec.difficultyID) or (q and q.difficultyID)
    local ckey = tostring(key):match("^%d+%-%d+$") and tostring(key) or (diff and (tostring(key) .. "-" .. tostring(diff)))
    local log = ckey and HindsightCharDB and HindsightCharDB.castLog and HindsightCharDB.castLog[ckey]
    for i = #(type(log) == "table" and log or {}), 1, -1 do
        local s = log[i]
        local st = tonumber(s.st)
        if type(s.dp) == "string" and st and math.abs(st - qts) <= 2 then
            local out = {}
            for sid, t in s.dp:gmatch("(%d+):(%-?%d+)") do
                sid, t = tonumber(sid), tonumber(t)
                out[sid] = out[sid] or {}
                table.insert(out[sid], t)
            end
            return out
        end
    end
    return nil
end
-- d.tools, copied, with each unread personal spell decided from the casts
-- where they can decide it (fromCasts = true). Never changes saved data.
-- A tool that can't be pressed (GameLists' cantPress) is left out: deaths
-- saved before the mark may list one.
L.DEF_BEFORE = 90
local function Pressable(sid)
    local MM = NS.MM
    return not (sid and MM and MM.CanPress and not MM.CanPress(sid))
end
function NS.CoachResolveTools(d)
    local out = {}
    local tools = type(d) == "table" and type(d.tools) == "table" and d.tools or {}
    local p = PullOfDeath(d)
    local saved = (not p) and SummaryPressesOf(d) or nil
    local t = tonumber(d and d.t) or 0
    for _, tool in ipairs(tools) do
        if Pressable(tool.sid) then
            local copy = tool
            local unread = tool.unknown or (tool.ready == nil and tool.remain == nil and not tool.active and not tool.missing)
            if (p or saved) and unread and tool.sid and tool.kind ~= "item" and not tool.external then
                local sid = tonumber(tool.sid)
                local ok, times = true, nil
                if p and NS.CooldownPresses then
                    local pr
                    ok, pr = pcall(NS.CooldownPresses, p, { [sid] = true })
                    times = ok and type(pr) == "table" and pr[sid] or {}
                elseif saved then
                    times = saved[sid] or {}
                else
                    ok = false
                end
                -- pressed in the pull, before the death, or in the
                -- L.DEF_BEFORE s before the pull began (screenshot fix 10,
                -- Dec 26); an earlier press is back by the pull
                local pressed = false
                for _, at in ipairs(times or {}) do
                    if at <= t and at >= -L.DEF_BEFORE then pressed = true end
                end
                if ok and not pressed then
                    copy = {}
                    for k, v in pairs(tool) do copy[k] = v end
                    copy.unknown, copy.why, copy.ready, copy.fromCasts = nil, nil, true, true
                end
            end
            out[#out + 1] = copy
        end
    end
    return out
end

function NS.CoachDefensives(d)
    local out = {}
    if type(d) ~= "table" or d.pressedChecked == nil then return out end
    local t = tonumber(d.t) or 0
    local pressed = type(d.pressed) == "table" and d.pressed or {}
    -- each defensive's press nearest the death
    local last = {}
    for _, p in ipairs(pressed) do
        local k = p.sid or p.name
        local ago = tonumber(p.ago)
        if k and ago and (not last[k] or ago < last[k].ago) then last[k] = { ago = ago, name = p.name } end
    end
    local ready, late, used = {}, {}, {}
    local function pressLine(name, ago)
        if ago <= L.TOO_LATE then late[#late + 1] = name .. ": pressed too late"
        else used[#used + 1] = name .. ": used at " .. Clock(t - ago) end
    end
    local seen = {}
    for _, tool in ipairs(NS.CoachResolveTools(d)) do
        local k = tool.sid or tool.name
        if k and not tool.external and not seen[k] and tool.name then
            seen[k] = true
            local p = last[k] or (tool.name and last[tool.name])
            if p then seen[tool.name] = true end
            local remain = tonumber(tool.remain)
            if p and p.ago <= L.TOO_LATE then
                late[#late + 1] = tool.name .. ": pressed too late"
            elseif tool.ready == false and remain then
                used[#used + 1] = p and string.format("%s: used at %s, back at %s", tool.name, Clock(t - p.ago), Clock(t + remain))
                    or string.format("%s: on cooldown, back at %s", tool.name, Clock(t + remain))
            elseif p then
                pressLine(tool.name, p.ago)
            elseif tool.ready == true then
                ready[#ready + 1] = tool.name .. " was ready"
            end
        end
    end
    -- a press of a defensive the snapshot didn't list
    local rest = {}
    for k, p in pairs(last) do
        if not seen[k] and not (p.name and seen[p.name]) and p.name then rest[#rest + 1] = p end
    end
    table.sort(rest, function(a, b) return a.ago > b.ago end)
    for _, p in ipairs(rest) do pressLine(p.name, p.ago) end
    if d.pressedChecked and #pressed == 0 then out[1] = "No defensive pressed in the 10 seconds before" end
    for _, list in ipairs({ ready, late, used }) do
        for _, s in ipairs(list) do out[#out + 1] = s end
    end
    return out
end

-- the newest death that counted on the selected boss or key: the death,
-- how many pulls (keys) ago (1: the last), and its pull (key)
local function LastCountedDeath()
    local MM = NS.MM
    if not (MM and NS.SelectedDeathKey) then return nil end
    local okK, key, rec, sel = DeathKeyRecent()
    if not okK or not key then return nil end
    local isKey = sel and sel.kind == "dungeon"
    local list, sizeKey
    if isKey then
        local runs = rec or (MM.Hist and MM.Hist().runs and MM.Hist().runs[key])
        list = runs and runs.runs
    else
        list = (rec and rec.pulls) or (MM.Hist and (MM.Hist().encounters[key] or {}).pulls)
        sizeKey = (rec and rec.difficultyID) and (tostring(key) .. "-" .. rec.difficultyID) or key
    end
    if type(list) ~= "table" then return nil end
    for i = #list, 1, -1 do
        local ok, c
        if isKey then ok, c = pcall(MM.RunDeathsThatMattered, list[i])
        else ok, c = pcall(MM.PullDeathsThatMattered, list[i], sizeKey) end
        if ok and type(c) == "table" and #c > 0 then
            -- the latest in the fight, whatever order the list was saved in
            local best = c[1]
            for _, d in ipairs(c) do
                if (tonumber(d.t) or 0) >= (tonumber(best.t) or 0) then best = d end
            end
            return best, #list - i + 1, list[i]
        end
    end
    return nil
end

-- deaths after the pull (key) was already lost, on tonight's pulls only
-- (NS.CoachTonight: since the last gap of NIGHT_GAP). The same count as
-- the summary's lostDeaths: every death, less the ones that mattered.
local function LostTonight()
    local MM = NS.MM
    if not (MM and NS.SelectedDeathKey and NS.CoachTonight) then return nil end
    local okK, key, rec, sel = DeathKeyRecent()
    if not okK or not key then return nil end
    local isKey = sel and sel.kind == "dungeon"
    local list, sizeKey
    if isKey then
        local runs = rec or (MM.Hist and MM.Hist().runs and MM.Hist().runs[key])
        list = runs and runs.runs
    else
        list = (rec and rec.pulls) or (MM.Hist and (MM.Hist().encounters[key] or {}).pulls)
        sizeKey = (rec and rec.difficultyID) and (tostring(key) .. "-" .. rec.difficultyID) or key
    end
    if type(list) ~= "table" then return nil end
    local n = 0
    for _, q in ipairs(NS.CoachTonight(list, function(x) return x.ts end)) do
        local all = type(q.deaths) == "table" and #q.deaths or 0
        local ok, c
        if isKey then ok, c = pcall(MM.RunDeathsThatMattered, q)
        else ok, c = pcall(MM.PullDeathsThatMattered, q, sizeKey) end
        n = n + math.max(0, all - ((ok and type(c) == "table") and #c or 0))
    end
    return n
end

-- THE MAIN DEFENSIVE (task 12c part 4c): the first of the player's class
-- list (MM_Core's CLASS_DEFENSIVES order, NS.ClassPresetList) in this
-- death's own snapshot, not a group cooldown; Obsidian Scales for an
-- Evoker. What it was doing, from the snapshot and the presses in the
-- 10 s before: pressed, on cooldown, ready, or that the game didn't say.
-- { name, sid, icon, what, ready, sub } or nil.
function NS.CoachMainDefensive(d)
    if type(d) ~= "table" or type(d.tools) ~= "table" then return nil end
    local order = {}
    -- the class of the saved pull ("Evoker:Preservation" -> EVOKER), else
    -- the character's own
    local p = NS.SelectedPull and NS.SelectedPull() or nil
    local cls = type(p) == "table" and type(p.specKey) == "string" and p.specKey:match("^([^:]+):")
    cls = cls and cls:upper():gsub("%s", "") or nil
    local okP, list = pcall((NS.MM and NS.MM.ClassPresetList) or function() return {} end, cls)
    for i, id in ipairs(okP and list or {}) do if order[id] == nil then order[id] = i end end
    local tool, best
    for _, x in ipairs(NS.CoachResolveTools(d)) do
        local rank = x.sid and order[x.sid]
        if rank and x.name and not x.external and x.kind ~= "item" and (not best or rank < best) then tool, best = x, rank end
    end
    if not tool then return nil end
    local t = tonumber(d.t) or 0
    local out = { name = tool.name, sid = tool.sid, icon = tool.icon }
    local ago
    for _, p in ipairs(type(d.pressed) == "table" and d.pressed or {}) do
        if (p.sid == tool.sid or p.name == tool.name) and tonumber(p.ago) and (not ago or tonumber(p.ago) < ago) then
            ago = tonumber(p.ago)
        end
    end
    local remain = tonumber(tool.remain)
    if ago and ago <= L.TOO_LATE then
        out.what = "Pressed too late, at " .. Clock(t - ago)
    elseif ago then
        out.what = "Pressed at " .. Clock(t - ago)
        if tool.ready == false and remain then out.sub = "Back at " .. Clock(t + remain) end
    elseif tool.ready == false and remain then
        out.what, out.sub = "On cooldown", "Back at " .. Clock(t + remain)
    elseif tool.ready == true then
        out.what, out.ready = "Was ready", true
        -- decided from the casts: say what decided it
        if tool.fromCasts then out.sub = "Not pressed this pull" end
    elseif d.pressedChecked then
        -- screenshot fix 10 (Dec 26): "Not pressed / Ready: not known"
        -- said nothing. Not pressed in the pull or the 90 s before it is
        -- "Was ready" (CoachResolveTools, above); still unknown, no line
        return nil
    else
        out.what = "Not tracked on this death"
    end
    return out
end

-- Everything Stay Alive shows in Focus, worked out here so the screen
-- chooses nothing (as Coach Summary):
--   unit      "pull" or "key"
--   summary   the deaths that mattered (MM.BuildEncounterSummary / BuildRunSummary)
--   top       the top card: the coach's death fix, worded and followed up
--             as on Coach Summary; else the top named counted cause
--   last      { d, ago, cause, hits, defensives }: the newest counted death
--   lost      deaths after the pull (a key: the fight) was already lost
-- A DEATH'S LAST HITS, IN THE ORDER THEY LANDED: the last `max` of them
-- (all with no max; Deep dive keeps every one, Dec 26). Each { name, src,
-- amt, hp, share, icon, sid, ago = "-2.4s", before = seconds before the
-- killing blow }.
-- A HIT'S HEALTH AS A SHARE OF MAX HEALTH, 0 to 1 (Dec 29): its saved
-- health over the max health saved with the death. Focus and Deep dive
-- both draw this one number; each used to scale to the highest health
-- among the hits it showed, so Focus's four and Deep dive's five drew the
-- same hit full on one and half on the other. A death saved without max
-- health (before this) has no share, and no bars.
function NS.HitHealthShare(d, hp)
    local mx = type(d) == "table" and tonumber(d.maxHp)
    hp = tonumber(hp)
    if not (mx and mx > 0 and hp) then return nil end
    return math.max(0, math.min(1, hp / mx))
end
function NS.CoachDeathHits(d, max)
    local hits = {}
    -- THE GAME SAVES THEM NEWEST FIRST: the killing blow is recap[1].
    -- Put in the order they landed, by their own times when both ends
    -- have one, so the last four are the four before the death.
    local saved = type(d) == "table" and type(d.recap) == "table" and d.recap or {}
    local recap, n = {}, #saved
    local a, b = n > 0 and type(saved[1]) == "table" and tonumber(saved[1].ts),
        n > 0 and type(saved[n]) == "table" and tonumber(saved[n].ts)
    local oldestFirst = a and b and a < b
    -- "-2.4s": how long before the killing blow each one landed
    local last = a and b and math.max(a, b)
    local function Before(ts)
        ts = tonumber(ts)
        if not (last and ts) or last - ts > 60 then return nil end
        return last - ts
    end
    local function Ago(ts)
        local x = Before(ts)
        if not x then return nil end
        return string.format("%s%.1fs", x >= 0.05 and "-" or "", x)
    end
    for i = 1, n do recap[i] = oldestFirst and saved[i] or saved[n - i + 1] end
    for i = max and math.max(1, #recap - (max - 1)) or 1, #recap do
        local e = recap[i]
        if type(e) == "table" then
            hits[#hits + 1] = { name = e.name or (e.sid and ("Spell " .. tostring(e.sid))) or "?",
                src = e.src, amt = tonumber(e.amt), hp = tonumber(e.hp), share = NS.HitHealthShare(d, e.hp),
                icon = e.icon, sid = e.sid, ago = Ago(e.ts), before = Before(e.ts) }
        end
    end
    return hits
end

-- melee by its source (owner's Sunday review, item 7, and Dec 28): the
-- game's label ("Melee"); a cause is melee when its deaths are swings
local function MeleeWord() return tostring((NS.MM and NS.MM.MELEE_LABEL) or "Melee") end
local function MeleeCause(s, name)
    local MM = NS.MM
    if not (MM and MM.MeleeAttacker and name) then return false end
    for _, key in ipairs({ "countedClusters", "countedRecent" }) do
        for _, row in ipairs((s and s[key]) or {}) do
            if Cause(row) == name then
                local m1 = row.members and row.members[1]
                return (m1 and MM.MeleeAttacker(m1)) and true or false
            end
        end
    end
    return false
end

function NS.CoachSurvival()
    local out = { unit = SelectedIsKey() and "key" or "pull" }
    local deaths, follow = DeathInputs()
    local s = deaths and deaths.summary
    out.summary = s
    if not s then return out end
    -- deaths after the pull was lost: tonight's pulls (keys) only, as the
    -- bars count them (task 12c part 4); hidden at 0
    out.lost = 0
    local okL, nl = pcall(LostTonight)
    if okL and nl then out.lost = nl end
    out.counted = tonumber(s.countedDeaths) or 0
    out.total = tonumber(s.totalDeaths) or 0
    for _, it in ipairs(NS.Coach({ deaths = deaths, follow = follow, below = {}, role = "DAMAGER", unit = out.unit })) do
        if it.tab == "SURVIVAL" then out.top = it; break end
    end
    -- a personal defensive top players press here and you didn't: a
    -- survival fix, ahead of a cause the coach didn't pick (owner, Dec 23)
    local okU, uses = pcall(function() return NS.CoachDefensiveUses and NS.CoachDefensiveUses() end)
    out.defUses = okU and uses or nil
    -- in the coach's own death fix card, under its proof (owner, Dec 23)
    out.action = NS.CoachDefUsesAction(out.top, out.defUses)
    if not out.top and out.defUses then
        local u = out.defUses
        out.top = { id = "SURVIVAL:defuses:" .. u.sid, rung = 0, tab = "SURVIVAL", title = u.title,
            proofRich = u.line, spellID = u.sid, defUses = true, check = "Presses of " .. u.name, basis = TopPlayers(RotInputs()) }
        out.top.proof = NS.CoachRichText(u.line)
    end
    if not out.top then
        -- one lead rule with Coach Summary's card (NS.CoachLeadCause)
        local lead = NS.CoachLeadCause and NS.CoachLeadCause(s.countedClusters, follow and follow.done)
        if lead then
            local name = lead.name
            out.top = { id = "SURVIVAL:top:" .. name, rung = 0, top = true, cause = name, tab = "SURVIVAL",
                title = Fit("Watch for " .. name),
                proof = string.format("%d of your %d counted deaths", lead.n, out.counted),
                check = "Deaths to " .. name, basis = OWN_DEATHS, lead = lead }
            local why = NS.CoachLeadWhy(lead)
            if why then out.top.proofRich, out.top.proof = why, NS.CoachRichText(why) end
        end
    end
    -- a melee cause's title by its source (owner, Dec 28): "Watch for melee
    -- from Blightscale Viper"; the cause stays the attacker. A copy: the
    -- coach's item is never written to
    if out.top and out.top.cause and MeleeCause(s, out.top.cause) then
        local t, head = tostring(out.top.title or ""), "Watch for " .. out.top.cause
        if t:sub(1, #head) == head then
            local copy = {}
            for k, v in pairs(out.top) do copy[k] = v end
            copy.title = Fit("Watch for " .. MeleeWord():lower() .. " from " .. out.top.cause .. t:sub(#head + 1))
            out.top = copy
        end
    end
    local d, ago = LastCountedDeath()
    if d then
        local hits = NS.CoachDeathHits(d, 4)
        local MM = NS.MM
        out.last = { d = d, ago = ago, t = tonumber(d.t) or 0,
            cause = (MM and MM.CauseName and MM.CauseName(d)) or d.spellName or d.cause,
            hits = hits, defensives = NS.CoachDefensives(d) }
        -- how the screens name it (owner, Dec 28): a swing by its source,
        -- "Melee from Blightscale Viper"; anything else its cause
        local melee, who = false, nil
        if MM and MM.MeleeAttacker then melee, who = MM.MeleeAttacker(d) end
        out.last.shown = (melee and who) and (MeleeWord() .. " from " .. who) or out.last.cause
        -- a top players' moment just before it, judged on its own pull
        -- (owner's Sunday review, item 5)
        local okM, mo = pcall(NS.CoachDeathMoment, d)
        out.last.moment = okM and mo or nil
        -- the main defensive first, and not said twice (task 12c part 4c)
        local main = NS.CoachMainDefensive(d)
        if main then
            out.last.main = main
            local rest = {}
            for _, line in ipairs(out.last.defensives) do
                if line:sub(1, #main.name + 1) ~= main.name .. ":" and line ~= main.name .. " was ready" then
                    rest[#rest + 1] = line
                end
            end
            out.last.defensives = rest
        end
        -- one fact, said once (owner, after task 8): when the card's rung 5
        -- proof is about this same death, the last-death line says it
        local top = out.top
        if top and top.rung == 5 and top.proof then
            local same
            if top.at ~= nil then
                -- fresh: the last pull's death, at its own time
                same = ago == 1 and math.abs(top.at - (tonumber(d.t) or -1)) < 0.001
            else
                -- carried over: "It killed you N pulls ago"
                same = top.cause ~= nil and top.cause == out.last.cause
                    and top.follow and top.follow.ago == ago
            end
            if same then
                local copy = {}
                for k, v in pairs(top) do copy[k] = v end
                copy.proof = nil
                copy.saidBelow = true      -- Stay Alive's card adds no proof back
                out.top = copy
            end
        end
    end
    return out
end
NS.CoachClock = Clock

-- ============================================================
-- FOLLOW-UP ON CASTING (task 11; PLAN-2.0, SPEC-2.0 "The coaching engine")
-- ============================================================
--
-- After each boss pull, a small summary is saved per boss and difficulty
-- (HindsightCharDB.castLog["<enc>-<diff>"], the last CAST_LOG pulls):
--
--   ts     when it was saved            dur    length, seconds
--   out    "k" kill, "w" wipe           alive  the counted window, seconds
--   spec   the spec key                 hero   the hero tree, or nil
--   cmp    true when it could be compared: same difficulty as top
--          players' data, compared, and alive MIN_WINDOW or more
--   why    when it couldn't: "short", "diff", "data" or "none"
--   c      the compared abilities, "id:n:lo:g,..." sorted: whole casts
--          (uses, for a cooldown) over the counted window, top players'
--          floor over the same window, and the group, b below, i inside,
--          a above
--   fx     the casting fixes the coach found on it, best first ("4:id",
--          "3:id"); hd the fix card's, when it was a casting fix
--   tm     talents 8 in 10 top players take that you don't, when judged
--   st     the pull's start (wall clock), as the death's pull records it
--   dp     the personal defensive presses, "sid:t,..." whole seconds,
--          before the pull negative; "" when none (owner, Dec 23)
--
-- The follow-up (HindsightCharDB.coachFollow[key].cast) moves on from the
-- summaries alone, in order, so replaying them gives the same answer:
--
--   followed  only a casting fix that was on the fix card (hd): nothing
--             is ever "fixed" that wasn't shown as the fix first
--   counts    a pull that could be compared, on the spec and hero tree
--             the fix was shown on, with the ability compared: good when
--             it is no longer below top players' range (more casts), bad
--             when it still is. Anything else counts neither way, and the
--             line says why
--   fixed     DONE_PULLS good pulls in a row: said once, then done. A done
--             fix comes back only when a compared pull has it below again
--   rotated   ROTATE_PULLS compared pulls without it being done, and the
--             coach has another casting fix: that one gets a turn, and
--             the first rests for ROTATE_PULLS pulls
--   talents   done as soon as they are taken (rung 6 stops applying), with
--             no message; the same count missing for ROTATE_PULLS more
--             pulls, and they rest until the night's first pull
--   repeated  (owner, Dec 21) `bad`: the pulls in a row the followed fix
--             went wrong, the one it was picked on included; a good pull
--             sets it to 0, a pull that counts neither way leaves it. From
--             2, the proof starts "3 pulls in a row." Every ROTATE_PULLS of
--             them, the next item leads for one pull (`yield`, decided when
--             the pull is judged), then the fix leads again. With no other
--             item it stays in front, and the turn waits (`pending`, from
--             the summary's hd) for a pull with one; a good pull drops it. Death fixes keep their own rules, and
--             resting talents stay resting.
L.CAST_LOG = 30

-- the pulls in a row a followed casting fix went wrong, and whether the
-- next item leads on this one (see "repeated" above)
local function Repeated(cur, verdict)
    if verdict == "bad" then cur.bad = (tonumber(cur.bad) or 1) + 1
    elseif verdict == "good" then cur.bad, cur.gave, cur.pending = 0, nil, nil end
    -- a turn not taken yet (nothing else could lead) is still owed
    cur.yield, cur.pending = cur.pending, nil
    local b = tonumber(cur.bad) or 0
    if b >= L.ROTATE_PULLS and b % L.ROTATE_PULLS == 0 and cur.gave ~= b then
        cur.yield, cur.gave = true, b
    end
end

-- spec and hero tree, from the pull's keys: buildKey is the spec key
-- (itself "Class:Spec") and the hero tree after one more colon
local function SplitBuild(p)
    if type(p) ~= "table" then return nil, nil end
    local spec = p.specKey and tostring(p.specKey) or nil
    local bk = p.buildKey and tostring(p.buildKey) or nil
    local hero
    if spec and bk and bk:sub(1, #spec + 1) == spec .. ":" then hero = bk:sub(#spec + 2) end
    if not spec then spec = bk end
    if hero == "nohero" or hero == "" then hero = nil end
    return spec, hero
end
NS.CoachSplitBuild = SplitBuild

-- whole casts (uses, for a cooldown) and top players' floor, over the
-- counted window: the numbers CastFix and CooldownFix print
local function Counts(r, window)
    if r.perFight then
        return math.floor((tonumber(r.mineUses) or 0) + 0.5), math.floor(tonumber(r.loUses) or 0)
    end
    local T = (tonumber(window) or 0) / 60
    return math.floor((tonumber(r.mine) or 0) * T + 0.5), math.floor((tonumber(r.p10) or 0) * T)
end

local function FixCode(it)
    if type(it) ~= "table" or it.fixed or not (it.rung == 3 or it.rung == 4) then return nil end
    -- burst alignment (Dec 25) has no follow-up yet: never the same code
    -- as the cooldown's own uses
    if it.align then return nil end
    local sid = tonumber(it.spellID)
    -- task 12: a cooldown's timing is its own fix, "3w:<id>", apart from
    -- the same cooldown's uses
    if sid and it.timing then return "3w:" .. tostring(sid) end
    return sid and (tostring(it.rung) .. ":" .. tostring(sid)) or nil
end

-- how a spell's timing went on a summarised pull: "g", "b" or nil
local function TimingOf(s, sid)
    if type(s) ~= "table" or type(s.w) ~= "string" or not sid then return nil end
    for id, g in s.w:gmatch("(%d+):(%a)") do
        if tonumber(id) == sid then return g end
    end
    return nil
end
NS.CoachTimingOf = TimingOf
NS.CoachFixCode = FixCode

local function CastOf(s, sid)
    if type(s) ~= "table" or type(s.c) ~= "string" or not sid then return nil end
    for id, n, lo, g in s.c:gmatch("(%d+):(%d+):(%d+):(%a)") do
        if tonumber(id) == sid then return tonumber(n), tonumber(lo), g end
    end
    return nil
end
NS.CoachCastOf = CastOf

-- the casting fixes the coach finds on this pull, best first: rung 3's
-- cooldowns, then rung 4's casts (damage dealers; healers for ReadyCast spells)
local function CastCodes(rot, role, timing)
    local out = {}
    local c = { rot = rot, role = role, timing = timing }
    -- task 12: a timing fix, whatever the time alive
    local tf = TimingFix(c)
    local tcode = tf and FixCode(tf)
    if not (SameDifficulty(rot) and AliveEnough(c)) then
        if tcode then out[#out + 1] = tcode end
        return out
    end
    local below = BelowRows(rot)
    for _, r in ipairs(below) do
        local code = FixCode(CooldownFix(r, c))
        if code then out[#out + 1] = code end
    end
    if tcode then out[#out + 1] = tcode end
    if CastRole(role) then
        for _, r in ipairs(below) do
            local code = FixCode(CastFix(r, c))
            if code then out[#out + 1] = code end
        end
    end
    return out
end

-- One pull's summary. rot: NS.RotationDiff() for this pull, or nil; p: the
-- pull as Rotation.lua saved it.
function NS.CoachCastSummary(rot, p, now)
    local s = { ts = now or (type(p) == "table" and tonumber(p.savedAt)) or (type(time) == "function" and time()) or 0 }
    if type(p) == "table" then
        s.dur = math.floor((tonumber(p.duration) or 0) + 0.5)
        if p.kill == true then s.out = "k" elseif p.kill == false then s.out = "w" end
        s.spec, s.hero = SplitBuild(p)
        -- the time alive from the pull itself (Rotation.lua's counted
        -- window, the same number rot.window holds), so a pull with no
        -- top-player data keeps it too: task 13's progress works on a new
        -- spec or boss on a patch's first day (task 16)
        local w = NS.CountedWindow and NS.CountedWindow(p)
        if tonumber(w) then s.alive = math.floor(w + 0.5) end
    end
    if type(rot) ~= "table" then s.why = "none"; return s end
    s.alive = math.floor((tonumber(rot.window) or 0) + 0.5)
    local state, tmpl = "noPull", nil
    if NS.ExecutionState then state, tmpl = NS.ExecutionState(rot) end
    if not SameDifficulty(rot) then s.why = "diff"
    elseif tmpl == "E6" or tmpl == "E7" or (tonumber(rot.window) or 0) < L.MIN_WINDOW then s.why = "short"
    elseif state ~= "compared" then s.why = "data" end
    if s.why then return s end
    local g = NS.ExecutionGroups and NS.ExecutionGroups(rot) or {}
    local parts, seen = {}, {}
    for _, kg in ipairs({ { "below", "b" }, { "inside", "i" }, { "above", "a" } }) do
        for _, r in ipairs(g[kg[1]] or {}) do
            local id = tonumber(r.id)
            if id and not seen[id] then
                seen[id] = true
                local n, lo = Counts(r, rot.window)
                parts[#parts + 1] = string.format("%d:%d:%d:%s", id, n, lo, kg[2])
            end
        end
    end
    table.sort(parts)
    s.cmp, s.c = true, table.concat(parts, ",")
    return s
end

-- the saved state, made whole: a follow-up saved before task 11 has none
function NS.CoachCastState(st)
    if type(st) ~= "table" then return nil end
    local cs = st.cast
    if type(cs) ~= "table" then cs = {}; st.cast = cs end
    cs.n = tonumber(cs.n) or 0
    if type(cs.done) ~= "table" then cs.done = {} end
    if type(cs.rested) ~= "table" then cs.rested = {} end
    if cs.cur ~= nil and type(cs.cur) ~= "table" then cs.cur = nil end
    return cs
end

-- 1. how this pull went for the fix being followed, and the talents
function NS.CoachCastJudge(cs, s)
    s = type(s) == "table" and s or { why = "none" }
    cs.n = cs.n + 1
    cs.fixed = nil                                  -- said once, on the pull before
    local ts = tonumber(s.ts)
    if ts and cs.lastTs and ts - cs.lastTs >= L.NIGHT_GAP then cs.talRest = nil end   -- a new night
    if ts then cs.lastTs = ts end
    for code, at in pairs(cs.rested) do
        if cs.n - (tonumber(at) or 0) >= L.ROTATE_PULLS then cs.rested[code] = nil end
    end
    if s.cmp then                                   -- below again: it can come back
        for code in pairs(cs.done) do
            local g
            if not tostring(code):match("^3w:") then
                local _, _, g3 = CastOf(s, tonumber(tostring(code):match(":(%d+)$")))
                g = g3
            end
            if g == "b" then cs.done[code] = nil end
        end
    end
    local cur = cs.cur
    if cur and tostring(cur.code):match("^3w:") then
        -- task 12: timing, judged on its own windows. A pull with no window
        -- closed in time counts neither way.
        local verdict
        if s.why == "none" then verdict = "none"
        elseif s.spec ~= cur.spec then verdict = "spec"
        elseif s.hero ~= cur.hero then verdict = "hero"
        else
            local g = TimingOf(s, cur.sid)
            if g == "g" then verdict = "good" elseif g == "b" then verdict = "bad"
            elseif s.wdiff then verdict = "diff"
            else verdict = "short" end
        end
        cur.last, cur.lastN, cur.lastLo = verdict, nil, nil
        -- what happened on that pull (part 5): a late press, else not pressed
        cur.lastAt, cur.lastLate = nil, nil
        if verdict == "bad" and type(s.wl) == "string" then
            for id, t, l in s.wl:gmatch("(%d+):(%d+):(%d+)") do
                if tonumber(id) == cur.sid then cur.lastAt, cur.lastLate = tonumber(t), tonumber(l) end
            end
        end
        if verdict == "good" then
            cur.streak, cur.since = (cur.streak or 0) + 1, (cur.since or 0) + 1
        elseif verdict == "bad" then
            cur.streak, cur.since = 0, (cur.since or 0) + 1
        end
        Repeated(cur, verdict)
        if (cur.streak or 0) >= L.DONE_PULLS then
            cs.fixed = { code = cur.code, sid = cur.sid, rung = cur.rung, name = cur.name, pulls = cur.streak,
                timing = true }
            cs.done[cur.code] = cs.n
            cs.cur = nil
        end
        cur = nil
    end
    -- a timing fix that is done comes back when it goes wrong again
    for code in pairs(cs.done) do
        local sid = tonumber(tostring(code):match("^3w:(%d+)$"))
        if sid and TimingOf(s, sid) == "b" then cs.done[code] = nil end
    end
    if cur then
        local verdict, n, lo, g
        if not s.cmp then verdict = s.why or "none"
        elseif s.spec ~= cur.spec then verdict = "spec"
        elseif s.hero ~= cur.hero then verdict = "hero"
        else
            n, lo, g = CastOf(s, cur.sid)
            if not g then verdict = "data"
            elseif (cur.dir == "fewer" and g ~= "a") or (cur.dir ~= "fewer" and g ~= "b") then verdict = "good"
            else verdict = "bad" end
        end
        cur.last, cur.lastN, cur.lastLo = verdict, n, lo
        if lo then cur.lo = lo end
        if verdict == "good" then
            cur.streak, cur.since = (cur.streak or 0) + 1, (cur.since or 0) + 1
        elseif verdict == "bad" then
            cur.streak, cur.since = 0, (cur.since or 0) + 1
        end
        Repeated(cur, verdict)
        if (cur.streak or 0) >= L.DONE_PULLS then
            cs.fixed = { code = cur.code, sid = cur.sid, rung = cur.rung, name = cur.name, pulls = cur.streak }
            cs.done[cur.code] = cs.n
            cs.cur = nil
        end
    end
    if s.tm ~= nil then
        local tm = tonumber(s.tm) or 0
        if tm == 0 then cs.tal = nil                -- taken: done, with no message
        elseif cs.talRest then                      -- resting until the night's first pull
        elseif type(cs.tal) ~= "table" or cs.tal.n ~= tm then cs.tal = { n = tm, since = 0 }
        else
            cs.tal.since = (cs.tal.since or 0) + 1
            if cs.tal.since >= L.ROTATE_PULLS then cs.talRest, cs.tal = ts or true, nil end
        end
    end
    return cs
end

-- 2. five compared pulls and not done: the next casting fix gets a turn
function NS.CoachCastRotate(cs, s)
    local cur = cs.cur
    if not (cur and (cur.since or 0) >= L.ROTATE_PULLS) then return cs end
    for code in tostring(type(s) == "table" and s.fx or ""):gmatch("[^,]+") do
        if code ~= cur.code and not cs.done[code] and not cs.rested[code] then
            cs.rested[cur.code] = cs.n
            cs.cur = nil
            break
        end
    end
    return cs
end

-- 3. a casting fix on the fix card, not followed yet: follow it
function NS.CoachCastPick(cs, s)
    -- repeated: its turn was due, but it still led (nothing else could)
    if cs.cur and cs.cur.yield and type(s) == "table" and s.hd == cs.cur.code then cs.cur.pending = true end
    if cs.cur or type(s) ~= "table" then return cs end
    local code = s.hd
    if type(code) ~= "string" or cs.done[code] or cs.rested[code] then return cs end
    -- task 12: a timing fix is picked from its own windows, whatever the
    -- casting comparison said
    local tsid = tonumber(code:match("^3w:(%d+)$"))
    if tsid then
        if TimingOf(s, tsid) ~= "b" then return cs end
        cs.cur = { code = code, rung = 3, sid = tsid, timing = true, spec = s.spec, hero = s.hero,
            since = 0, streak = 0, shownPull = cs.n, bad = 1 }
        return cs
    end
    if not s.cmp then return cs end
    local rung, sid = code:match("^(%d):(%d+)$")
    if not rung then return cs end
    sid = tonumber(sid)
    local _, lo = CastOf(s, sid)
    cs.cur = { code = code, rung = tonumber(rung), sid = sid, dir = "more", spec = s.spec, hero = s.hero,
        since = 0, streak = 0, shownPull = cs.n, lo = lo, bad = 1 }
    return cs
end

-- the summaries alone, in order, from nothing: the follow-up they give
function NS.CoachCastReplay(log)
    local cs = NS.CoachCastState({})
    for _, s in ipairs(log or {}) do
        NS.CoachCastJudge(cs, s)
        NS.CoachCastRotate(cs, s)
        NS.CoachCastPick(cs, s)
    end
    return cs
end

-- The followed fix's item: the coach's own when it found it again on this
-- pull (fresh), else the one saved when it was shown. nil when it can't
-- be shown now: another spec or hero tree, or a role it doesn't apply to.
-- the pulls in a row, the last first, where a cooldown wasn't pressed at
-- all in its window (owner, Dec 28: "Not pressed on your last 3 pulls",
-- as Stay Alive's "You got past it on your last 2 pulls"), from the shown
-- boss's summaries: a late press, a pull on time or one not judged ends it
local function MissedInARow(sid)
    local p = NS.SelectedPull and NS.SelectedPull() or nil
    if type(p) ~= "table" or not p.encounterID or not p.difficultyID or not sid then return 0 end
    local log = HindsightCharDB and HindsightCharDB.castLog
        and HindsightCharDB.castLog[tostring(p.encounterID) .. "-" .. tostring(p.difficultyID)]
    local n = 0
    for i = #(type(log) == "table" and log or {}), 1, -1 do
        local s = log[i]
        if TimingOf(s, sid) ~= "b" then break end
        local late = false
        for id in tostring(s.wl or ""):gmatch("(%d+):%d+:%d+") do
            if tonumber(id) == sid then late = true end
        end
        if late then break end
        n = n + 1
    end
    return n
end
NS.CoachMissedInARow = MissedInARow   -- harness_dec28

local function CastFollowItem(cs, found, c)
    local cur = cs and cs.cur
    if not cur then return nil end
    if c.spec and cur.spec and c.spec ~= cur.spec then return nil end
    if c.spec and c.hero ~= cur.hero then return nil end
    if cur.rung == 4 and c.role ~= "DAMAGER" then
        -- a healer: only for a spell top players press whenever it's ready,
        -- read from this pull's rows (task 12b part 3); tanks never
        if c.role ~= "HEALER" then return nil end
        local row
        for _, r in ipairs(c.below or {}) do if tonumber(r.id) == cur.sid then row = r end end
        if not row and c.rot and NS.ExecutionGroups then
            local okG, g = pcall(NS.ExecutionGroups, c.rot)
            for _, k in ipairs(okG and NS.EXEC_GROUP_ORDER or {}) do
                for _, r in ipairs(g[k] or {}) do if tonumber(r.id) == cur.sid then row = r end end
            end
        end
        if not ReadyCast(row) then return nil end
    end
    local item
    for _, it in ipairs(found) do
        if FixCode(it) == cur.code then item = it; break end
    end
    local fresh = item ~= nil
    local copy = {}
    for k, v in pairs(item or {}) do copy[k] = v end
    item = copy
    if not fresh and cur.timing then
        -- task 12: what it was shown for, as it was said then
        local nm = cur.name or ("spell " .. tostring(cur.sid))
        item.id, item.timing = "EXECUTION:timing:" .. tostring(cur.sid), true
        item.rung, item.spellID, item.name, item.tab = 3, cur.sid, cur.name, "EXECUTION"
        item.title = cur.title or Fit("Press " .. nm .. " when top players do")
        item.proof = cur.proof
        item.check = "When you press " .. nm
        item.basis = cur.basis or TopPlayers(c.rot)
    elseif not fresh then
        local nm = cur.name or ("spell " .. tostring(cur.sid))
        item.id = (cur.rung == 3 and "EXECUTION:cooldown:" or "EXECUTION:cast:") .. tostring(cur.sid)
        item.rung, item.spellID, item.name, item.tab = cur.rung, cur.sid, cur.name, "EXECUTION"
        item.title = cur.title or Fit((cur.rung == 3 and "Use " or "Cast ") .. nm .. " more")
        item.check = (cur.rung == 3 and "Uses of " or "Casts of ") .. nm
        item.basis = TopPlayers(c.rot)
        -- what it was shown for, still true: top players' floor
        item.proof = cur.lo and string.format(cur.rung == 3 and "Top players use it %d or more times"
            or "Top players cast it %d or more times", cur.lo) or nil
    end
    local last = cur.last                           -- nil on the pull it was first shown
    local base = item.proof
    if fresh and last == "bad" then item.proof = nil end   -- the line says it
    -- repeated (owner, Dec 21): from the 2nd pull in a row, the proof counts.
    -- Two numbers at most (Dec 22): a window then says only its end,
    -- "3 pulls in a row. Most top players press it by 1:51"
    local bad = tonumber(cur.bad) or 0
    if bad >= 2 then
        if cur.timing and base then
            local by = nil
            for clock in tostring(base):gmatch("%d+:%d%d") do by = clock end
            if by then base = "Most top players press it by " .. by end
        end
        item.proof = string.format("%d pulls in a row", bad) .. (base and (". " .. base) or "")
        item.repeated = bad
    end
    -- done on the last pull (Dec 22): on track, in green, "Time Spiral on
    -- time", and the follow-up line under it; never "You didn't press"
    if cur.timing and last == "good" then
        local nm = cur.name or item.name or ("spell " .. tostring(cur.sid))
        item.title = Fit(nm .. " on time")
        item.proof, item.onTrack, item.repeated = nil, true, nil
    end
    item.follow = { kind = "cast", since = cur.since or 0, streak = cur.streak or 0, of = L.DONE_PULLS,
        last = last, lastN = cur.lastN, lastLo = cur.lastLo, uses = cur.rung == 3,
        timing = cur.timing and true or nil, lastAt = cur.lastAt, lastLate = cur.lastLate,
        missed = (cur.timing and last == "bad" and not cur.lastAt) and MissedInARow(cur.sid) or nil }
    return item
end

local function CastFixedItem(cs, c)
    local f = cs and cs.fixed
    if not f then return nil end
    local nm = f.name or ("spell " .. tostring(f.sid))
    return {
        id = "EXECUTION:fixed:" .. tostring(f.code), rung = f.rung or 4, fixed = true,
        -- the death fix's words (SPEC-2.0): "Keep it up: <it> is fixed"
        title = Fit("Keep it up: " .. nm .. " is fixed"),
        proof = string.format(f.timing and "%d pulls in a row when top players press it"
            or "%d pulls in a row in top players' range", f.pulls or L.DONE_PULLS),
        check = (f.timing and "When you press " or ((f.rung == 3) and "Uses of " or "Casts of ")) .. nm,
        basis = TopPlayers(c.rot), tab = "EXECUTION", spellID = f.sid,
    }
end

-- One boss pull was just saved, and Rotation.lua compared it: move the
-- casting follow-up on, and save the pull's summary. From MM_Core's
-- EndPull, once, before the chat line.
function NS.CoachAfterCasts(key)
    if not key or (NS.DemoActive and NS.DemoActive()) then return nil end
    local enc, diff = tostring(key):match("^(%d+)%-(%d+)$")
    if not enc then return nil end
    local st = NS.CoachFollowState(key)
    local cs = NS.CoachCastState(st)
    -- the pull Rotation.lua saved for this boss and difficulty, else none
    local p = NS.SelectedPull and NS.SelectedPull() or nil
    local mine = type(p) == "table" and tostring(p.encounterID) == enc and tonumber(p.difficultyID) == tonumber(diff)
    local rot = mine and RotInputs() or nil
    local s = NS.CoachCastSummary(rot, mine and p or nil)
    -- the pull's start and its defensive presses, so readiness at a death
    -- on this pull can be read later (owner, Dec 23): a few bytes
    if mine then
        s.st = tonumber(p.startedAt)
        local okD, dp = pcall(NS.CoachDefensivePressCode, p)
        if okD and type(dp) == "string" then s.dp = dp end
    end
    -- task 12: how each cooldown's timing went, on the windows' difficulty
    local ct = mine and NS.CooldownTiming and NS.CooldownTiming(p) or nil
    if ct and ct.any then
        if not ct.same then s.wdiff = true end
        local parts = {}
        for sid, g in pairs(NS.CooldownTimingByID(ct)) do parts[#parts + 1] = tostring(sid) .. ":" .. g end
        table.sort(parts)
        if #parts > 0 then s.w = table.concat(parts, ",") end
        -- task 12c part 5: a spell's first window gone wrong, when it was a
        -- late press: "sid:press:seconds late", so the follow-up says what
        -- happened on that pull ("pressed at 2:05, 14 s late")
        local first, late = {}, {}
        for _, r in ipairs(ct.same and ct.rows or {}) do
            if r.judged and (r.verdict == "late" or r.verdict == "not used") and not first[r.id] then
                first[r.id] = true
                if r.verdict == "late" and tonumber(r.t) and tonumber(r.b) then
                    late[#late + 1] = string.format("%d:%d:%d", r.id, math.floor(r.t), math.floor(r.t - r.b + 0.5))
                end
            end
        end
        table.sort(late)
        if #late > 0 then s.wl = table.concat(late, ",") end
    end
    if s.cmp or s.w then
        local codes = CastCodes(rot, Role(rot), ct)
        if #codes > 0 then s.fx = table.concat(codes, ",") end
    end
    local gap = rot and TalentGap({ rot = rot }) or nil
    if gap then s.tm = gap.n end
    NS.CoachCastJudge(cs, s)
    NS.CoachCastRotate(cs, s)
    local ok, items = pcall(NS.Coach)
    local head = ok and type(items) == "table" and items[1] or nil
    s.hd = FixCode(head)
    NS.CoachCastPick(cs, s)
    if cs.cur and cs.cur.shownPull == cs.n and head and FixCode(head) == cs.cur.code then
        cs.cur.title, cs.cur.name = head.title, head.name
        if cs.cur.timing then cs.cur.proof, cs.cur.basis = head.proof, head.basis end
    end
    HindsightCharDB.castLog = HindsightCharDB.castLog or {}
    local log = HindsightCharDB.castLog[key]
    if type(log) ~= "table" then log = {} end
    log[#log + 1] = s
    while #log > L.CAST_LOG do table.remove(log, 1) end
    HindsightCharDB.castLog[key] = log
    return cs, s
end

-- the casting follow-up for an item drawn elsewhere (Quick Wins' card)
function NS.CoachCastFollowOf(it, inputs)
    local code = FixCode(it)
    if not code then return nil end
    local _, st = DeathInputs()
    local cs = st and st.cast
    if not (cs and cs.cur and cs.cur.code == code) then return nil end
    local c = inputs or {}
    if not inputs then
        c.rot = RotInputs()
        c.role = Role(c.rot)
        c.spec, c.hero = SplitBuild(NS.SelectedPull and NS.SelectedPull() or nil)
    end
    local item = CastFollowItem(cs, { it }, c)
    return item and item.follow or nil, item
end

-- THE DROP RULE (owner, Dec 28). On load, and when the data the coach
-- compares with changes (the Mythic benchmark setting), every saved casting
-- follow-up is checked against the current data. One the data no longer
-- supports is dropped, so the coach picks the next fix:
--   "no window"      a timing fix whose cooldown has no window now
--   "no range"       a casting fix whose spell has no top-player rate now
--   "below the bar"  a casting fix whose spell the rate check leaves to
--                    the fight now (rateFair false)
-- Death fixes stay: they come from your own deaths, not top players' data.
-- Each drop is logged in HindsightCharDB.coachDropped (the last
-- L.DROP_LOG) and said in chat at the verbose level. Never during the demo.
L.DROP_LOG = 30

-- why the data no longer supports cur, or nil when it does (or can't say)
local function DropWhy(eid, diff, cur)
    local sid = tonumber(cur.sid)
    if not sid or not cur.spec or not NS.FollowProfiles then return nil end
    local prof, win = NS.FollowProfiles(eid, diff, cur.spec)
    if type(prof) ~= "table" then return nil end
    if cur.timing then
        for _, w in ipairs(type(win) == "table" and type(win.cdWindows) == "table" and win.cdWindows or {}) do
            if type(w) == "table" and tonumber(w[1]) == sid then return nil end
        end
        return "no window"
    end
    -- the hero tree's bucket when the data has one for it, else the spec's
    local src = prof
    local hero = tonumber(cur.hero)
    if hero and type(prof.heroes) == "table" then
        for _, b in ipairs(prof.heroes) do
            if type(b) == "table" and tonumber(b.subTree) == hero and type(b.cpm) == "table" then src = b; break end
        end
    end
    local key = tostring(sid)
    if type(src.cpm) ~= "table" or src.cpm[key] == nil then return "no range" end
    local rf = type(src.rateFair) == "table" and src.rateFair or prof.rateFair
    if type(rf) == "table" and rf[key] == false then return "below the bar" end
    return nil
end

function NS.CoachRecheckFollow(why)
    if NS.DemoActive and NS.DemoActive() then return {} end
    if type(HindsightCharDB) ~= "table" or type(HindsightCharDB.coachFollow) ~= "table" then return {} end
    local meta = NS.ReferenceMeta
    local data = type(meta) == "table" and type(meta.sha256) == "string" and meta.sha256:sub(1, 12) or nil
    local now = type(time) == "function" and time() or 0
    local dropped = {}
    for key, st in pairs(HindsightCharDB.coachFollow) do
        local eid, diff = tostring(key):match("^(%d+)%-(%d+)$")
        local cs = type(st) == "table" and type(st.cast) == "table" and st.cast or nil
        local cur = cs and type(cs.cur) == "table" and cs.cur or nil
        local w = eid and cur and DropWhy(eid, diff, cur) or nil
        if w then
            cs.cur = nil
            local e = { at = now, key = key, code = cur.code, name = cur.name, why = w, data = data, on = why }
            dropped[#dropped + 1] = e
            local log = type(HindsightCharDB.coachDropped) == "table" and HindsightCharDB.coachDropped or {}
            log[#log + 1] = e
            while #log > L.DROP_LOG do table.remove(log, 1) end
            HindsightCharDB.coachDropped = log
            if NS.MM and NS.MM.Note then
                NS.MM.Note(string.format("Dropped the fix %s on %s (%s in the current data).",
                    tostring(cur.name or cur.code), key, w), "verbose")
            end
        end
    end
    return dropped
end

-- NS.Coach's items, with the follow-up applied: "fixed" first, once;
-- the current fix kept in front while it is being followed; a fix that
-- was done or is resting left out.
function NS.CoachApplyFollow(found, st, c)
    c = c or {}
    local out = {}
    local cs = type(st.cast) == "table" and st.cast or nil
    if st.fixed and st.fixed.cause then
        local f = st.fixed
        out[#out + 1] = {
            id = "SURVIVAL:fixed:" .. f.cause, rung = f.rung or 2, fixed = true,
            title = Fit("Keep it up: " .. f.cause .. " is fixed"),
            proof = string.format("%d pulls in a row past %s without it", f.pulls or L.DONE_PULLS, Clock(f.moment)),
            check = "Deaths to " .. f.cause,
            basis = OWN_DEATHS, tab = "SURVIVAL", cause = f.cause,
        }
    end
    local cur = st.cur
    if cur and cur.cause then
        local item
        for _, it in ipairs(found) do
            if it.cause == cur.cause then item = it; break end
        end
        local fresh = item ~= nil
        item = item or cur.item
        if item then
            -- a copy: cur.item is saved, and is never written to here
            local copy = {}
            for k, v in pairs(item) do copy[k] = v end
            item = copy
            local last = (cur.since or 0) > 0 and cur.last or nil
            -- pulls since it last killed you: 1 is the last pull
            local ago = cur.hitPull and (st.n - cur.hitPull + 1) or nil
            item.follow = { since = cur.since or 0, streak = cur.streak or 0, of = L.DONE_PULLS,
                shownAt = cur.shownAt, moment = cur.moment,
                -- the last pull: nil on the pull it was first shown
                last = last, lastAt = cur.lastAt, ago = ago }
            if item.rung == 5 then
                -- a rung 5 proof says "on the last pull" only when that is
                -- true (owner, after task 7). The follow line already
                -- says "it killed you again": then no proof. Carried over
                -- from an earlier pull: how many pulls ago, with no time.
                if last == "hit" then
                    item.proof = nil
                elseif not fresh then
                    item.proof = ago and string.format("It killed you %d %s ago", ago,
                        ago == 1 and "pull" or "pulls") or nil
                end
            end
            out[#out + 1] = item
        end
    end
    -- task 11: the casting fix, followed the same way; "fixed" said once
    local castFixed = CastFixedItem(cs, c)
    if castFixed then table.insert(out, (st.fixed and st.fixed.cause) and 2 or 1, castFixed) end
    local castItem = CastFollowItem(cs, found, c)
    if castItem then out[#out + 1] = castItem end
    local yieldAt = (castItem and cs.cur.yield and #out == 1) and 1 or nil
    for _, it in ipairs(found) do
        local skip = it.cause and (st.done[it.cause] or st.rested[it.cause]
            or (cur and it.cause == cur.cause) or (st.fixed and it.cause == st.fixed.cause))
        local code = FixCode(it)
        if code and cs and (cs.done[code] or cs.rested[code] or (cs.cur and cs.cur.code == code)
            or (cs.fixed and cs.fixed.code == code)) then skip = true end
        -- talents left unchanged for five pulls rest until the next night
        -- ... and are back before that night's first pull, while they can be changed
        if it.rung == 6 and cs and cs.talRest and not NightsFirst(type(c) == "table" and c.unit == "key") then skip = true end
        if not skip then out[#out + 1] = it end
    end
    -- repeated, ROTATE_PULLS pulls in a row: the next item leads for one
    -- pull (a fix of another cause; with nothing else it stays in front)
    if yieldAt and out[2] and not (out[2].cause == nil and out[2].rung == 7) then
        out[1], out[2] = out[2], out[1]
        out[2].yielded = true
    end
    return out
end

-- ============================================================
-- QUICK WINS (release 1, task 9)
-- ============================================================
--
-- What Quick Wins says in Focus, chosen here so the screen chooses
-- nothing. One screen for casting and talents:
--
--   casting  at most two fixes, by the coach's own rules: rung 3's
--            cooldowns first, then rung 4's casts (damage dealers, and
--            healers for spells top players press whenever they're ready;
--            tanks get cooldowns only). `good` counts what
--            was really compared and looks fine: the rows inside or above
--            top players' range (for healers and tanks, cooldowns only).
--            Not compared: no fixes and no count, only `wait`, one line
--            saying when it will be. Never "I don't know".
--   talents  each talent 8 in 10 top players take that you don't, with
--            its icon and count, and the talents you take that none of
--            them do: the points to move. On another difficulty the list
--            is "optional", never a fix (SPEC, "What to compare with").
--            The talent string is one top player's build.
--   nothing  nothing to change: no casting fix and no missing talent,
--            with at least one of the two compared.
local QW_FIXES = 2

local function CastingWait(rot, unit)
    if type(rot) ~= "table" then return "Casting is compared after your first " .. unit end
    if not SameDifficulty(rot) then
        -- the difficulties top players' data covers here (task 9b): shown
        -- only when the pull's own has none
        local names = NS.ReferenceDifficulties and NS.ReferenceDifficulties() or { "Mythic" }
        return "Casting is compared on " .. table.concat(names, " and ") .. " pulls"
    end
    local state, tmpl = "compared", nil
    if NS.ExecutionState then state, tmpl = NS.ExecutionState(rot) end
    if state == "noPull" then return "Casting is compared after your first " .. unit end
    if tmpl == "E6" or tmpl == "E7" or (tonumber(rot.window) or 0) < L.MIN_WINDOW then
        return "Casting is compared after 3 minutes alive"
    end
    if tmpl == "E9" then return "Casting is compared when more top players' logs are in" end
    if tmpl == "E8" then
        local b = type(rot.belowMaxLevel) == "table" and rot.belowMaxLevel
        if b and b.cap then return "Casting is compared at level " .. tostring(b.cap) end
        if rot.scores and rot.scores.blended then
            return "Casting is compared when top players' data is split by hero tree"
        end
        return "Casting is compared after the next data update"
    end
    return nil
end

local function QuickCasting(rot, role, unit, timing)
    local out = { fixes = {}, good = 0 }
    -- task 12: the timing fix ranks with the cooldown fixes, and needs no
    -- casting comparison: it stands on its own windows
    local tf = TimingFix({ rot = rot, role = role, unit = unit, timing = timing })
    out.wait = CastingWait(rot, unit)
    if out.wait then
        if tf then out.fixes[1] = tf end
        return out
    end
    out.compared = true
    local c = { rot = rot, role = role, unit = unit }
    local below = BelowRows(rot)
    for _, r in ipairs(below) do
        if #out.fixes >= QW_FIXES then break end
        local it = CooldownFix(r, c)
        if it then out.fixes[#out.fixes + 1] = it end
    end
    if tf and #out.fixes < QW_FIXES then out.fixes[#out.fixes + 1] = tf end
    if CastRole(role) then
        for _, r in ipairs(below) do
            if #out.fixes >= QW_FIXES then break end
            local it = CastFix(r, c)
            if it then out.fixes[#out.fixes + 1] = it end
        end
    end
    local g = NS.ExecutionGroups and NS.ExecutionGroups(rot, true) or {}
    for _, k in ipairs({ "inside", "above" }) do
        for _, r in ipairs(g[k] or {}) do
            if role == "DAMAGER" or r.perFight or (role == "HEALER" and ReadyCast(r)) then out.good = out.good + 1 end
        end
    end
    return out
end

local function QuickTalents(rot)
    local out = { missing = {}, extra = {} }
    if not NS.BuildDiff then
        out.wait = "Talents are compared when there is data for this boss"
        return out
    end
    local ok, diff, why = pcall(NS.BuildDiff)
    if not ok or type(diff) ~= "table" then
        out.wait = why and "Talents are compared once the game shows your talents"
            or "Talents are compared when there is data for this boss"
        return out
    end
    local of = tonumber(diff.samples) or 0
    if diff.tooFew or of <= 0 then
        out.wait = "Talents are compared when more top players' builds are in"
        return out
    end
    out.of = of
    -- on another difficulty the talents are what those players run, not a fix
    out.optional = not SameDifficulty(rot)
    out.optionalOf = type(rot) == "table" and rot.refDifficulty or "Mythic"
    for _, m in ipairs(diff.missing or {}) do
        local k = tonumber(m.count) or 0
        if k / of >= L.TALENT_SHARE then
            out.missing[#out.missing + 1] = { name = m.name, count = k, icon = m.icon,
                spellID = m.spellID, nodeID = m.nodeID }
        end
    end
    -- the talents you take that none of them do: the points to move
    for _, x in ipairs(diff.extra or {}) do
        if (tonumber(x.count) or 0) == 0 and x.name then
            out.extra[#out.extra + 1] = { name = x.name, icon = x.icon, spellID = x.spellID }
        end
    end
    if type(diff.loadout) == "string" and diff.loadout ~= "" and not diff.loadoutStale then
        out.loadout, out.loadoutSource = diff.loadout, diff.loadoutSource
    end
    return out
end

-- inputs: optional { rot = ..., role = ..., unit = ... } (harness_quickwins)
function NS.CoachQuickWins(inputs)
    local c = inputs or {}
    local rot = c.rot
    if not inputs then rot = RotInputs() end
    local role = c.role or Role(rot)
    local unit = c.unit
    if not unit then
        local key = (type(rot) == "table" and rot.kind == "key") or (not inputs and SelectedIsKey())
        unit = key and "key" or "pull"
    end
    local q = { unit = unit, role = role, basis = SameDifficulty(rot) and TopPlayers(rot) or nil }
    local timing = c.timing
    if not inputs and NS.CooldownTiming then
        local okT, ct = pcall(NS.CooldownTiming)
        timing = okT and ct or nil
    end
    q.casting = QuickCasting(rot, role, unit, timing)
    -- task 11: the casting fix being followed carries its follow-up here too
    if not inputs then
        for i, it in ipairs(q.casting.fixes) do
            local ok, f, item = pcall(NS.CoachCastFollowOf, it)
            if ok and f and item then q.casting.fixes[i] = item end
        end
    end
    q.talents = QuickTalents(rot)
    local t = q.talents
    local talentsJudged = not t.wait and not t.optional
    q.nothing = #q.casting.fixes == 0 and (not talentsJudged or #t.missing == 0)
        and (q.casting.compared or talentsJudged) and true or false
    return q
end

-- ============================================================
-- COACH SUMMARY FOR THE NEXT PULL (task 12b; PLAN-2.0)
-- ============================================================
--
-- Everything Coach Summary shows in Focus, worked out here so the screen
-- chooses nothing: the #1 fix with a context line and why, the three
-- cards (Stay alive, Casting, Cooldowns) with their chips and "Why?",
-- the last pull's timeline and tonight's pulls. The words come from
-- NS.Coach(), NS.CoachSurvival(), NS.CoachQuickWins() and task 12's
-- windows; the new wording (context, why, chips, card lines, Why?, the
-- timeline's labels) only says what the saved data says. Never a guessed
-- reason: deaths have no top players' data, so their "Why?" says only
-- what happened and what was ready.
--
-- Text is a list of parts { text, strong }: strong parts are names and
-- the numbers that matter, drawn white (NS.CoachRich).

-- the unit the words count in: "pull" on a boss, "key" in a dungeon
-- (owner, after task 7: a key is a key, never a pull). Set by
-- NS.CoachNextPull before anything below speaks.
local U = "pull"

local function Rich(parts)
    local out = {}
    for _, p in ipairs(parts or {}) do
        if type(p) == "string" then out[#out + 1] = { p }
        elseif type(p) == "table" then out[#out + 1] = p end
    end
    return out
end
-- strong
local function S(x) return { tostring(x), true } end
-- the plain words of a part list
local function RichText(parts)
    local t = {}
    for _, p in ipairs(parts or {}) do t[#t + 1] = p[1] end
    return table.concat(t)
end
NS.CoachRichText = RichText

local function NameOf(id)
    return (NS.SpellName and id and NS.SpellName(id)) or ("spell " .. tostring(id))
end

-- the last session: the summaries (or pulls) since the last gap of
-- NIGHT_GAP (Core's NS.SessionOf, one rule everywhere)
local function Tonight(list, tsOf)
    return NS.SessionOf(list, tsOf)
end
NS.CoachTonight = Tonight
-- what that session is called (owner, Dec 25): "tonight" only while it
-- goes on, else its day, "on Monday" (word) and "Monday" (head)
local function NightName(night, tsOf)
    if type(night) ~= "table" or #night == 0 then return "tonight", "Tonight" end
    local n = NS.SessionName(tsOf(night[1]), tsOf(night[#night]))
    return n.word, n.head
end

-- the selected boss's key ("<enc>-<diff>") and its saved casting summaries
local function CastLogOf(p)
    if type(p) ~= "table" or not p.encounterID or not p.difficultyID then return nil, {} end
    local key = tostring(p.encounterID) .. "-" .. tostring(p.difficultyID)
    local log = HindsightCharDB and HindsightCharDB.castLog and HindsightCharDB.castLog[key]
    return key, type(log) == "table" and log or {}
end

-- the encounter's saved pulls (deaths), and the key they're counted under
local function EncPulls()
    local MM = NS.MM
    if not (MM and NS.SelectedDeathKey) then return nil end
    local ok, key, rec, sel = DeathKeyRecent()
    if not ok or not key or (sel and sel.kind == "dungeon") then return nil end
    local list = (rec and rec.pulls) or (MM.Hist and (MM.Hist().encounters[key] or {}).pulls)
    local sizeKey = (rec and rec.difficultyID) and (tostring(key) .. "-" .. rec.difficultyID) or key
    return type(list) == "table" and list or nil, sizeKey
end

local function KilledBy(p, sizeKey, cause)
    local MM = NS.MM
    local ok, c = pcall(MM.PullDeathsThatMattered, p, sizeKey)
    for _, d in ipairs(ok and c or {}) do
        if MM.CauseName and MM.CauseName(d) == cause then return d end
    end
    return nil
end

-- When a cause last killed you, from the boss's saved pulls: the death's
-- time, and the pull as tonight counts it ("pull 19", as tonight's bars
-- number them), or how long ago when it was before tonight. nil when no
-- saved pull has it.
local function LastKill(cause)
    local list, sizeKey = EncPulls()
    if not (list and cause) then return nil end
    local night = #Tonight(list, function(q) return q.ts end)
    for i = #list, 1, -1 do
        local d = KilledBy(list[i], sizeKey, cause)
        if d and tonumber(d.t) then
            local first = #list - night + 1
            if i >= first then return tonumber(d.t), { " on " .. U .. " ", S(i - first + 1) }, true end
            local ago = #list - i + 1
            return tonumber(d.t), { " ", S(ago), " " .. U .. "s ago" }, false
        end
    end
    return nil
end

-- a window's clocks, from the item (fresh) or from its saved proof
local function WindowOf(it)
    if it.wa ~= nil and it.wb ~= nil then return it.wa, it.wb end
    local clocks = {}
    for m, s in tostring(it.proof or ""):gmatch("(%d+):(%d%d)") do clocks[#clocks + 1] = tonumber(m) * 60 + tonumber(s) end
    if #clocks >= 2 then return clocks[#clocks - 1], clocks[#clocks] end
    if #clocks == 1 then return (NS.COOLDOWN_TIMING or {}).pre or -1, clocks[1] end
    return nil
end

local function WhenParts(a, b)
    if a == ((NS.COOLDOWN_TIMING or {}).pre or -1) then return { " by ", S(Clock(b)) } end
    return { " between ", S(Clock(a)), " and ", S(Clock(b)) }
end

local function Append(dst, src) for _, p in ipairs(src) do dst[#dst + 1] = p end return dst end

-- ONE LEAD RULE (owner's Sunday review, item 4): Coach Summary's Stay
-- Alive card and Stay Alive Focus's top cause lead with the same cause.
-- Of the counted causes not yet fixed (a fixed cause never leads: owner,
-- Dec 28), the most deaths; on a tie the one the game marks telegraphed,
-- then the newest. A tied lead's reason is never "1 of your N": "The game
-- marks it as telegraphed: it can be dodged. It killed you at 0:44 on
-- pull 19."
local function Telegraphed(row)
    for _, d in ipairs(type(row) == "table" and type(row.members) == "table" and row.members or {}) do
        local b = type(d) == "table" and d.blizzAvoidable
        if b == true or (tonumber(b) or 0) > 0 then return true end
    end
    return false
end
NS.CoachCauseTelegraphed = Telegraphed
-- the newest saved pull a cause killed you on (its index; 0: none)
local function NewestPull(cause)
    local list, sizeKey = EncPulls()
    for i = #(list or {}), 1, -1 do
        if KilledBy(list[i], sizeKey, cause) then return i end
    end
    return 0
end
local function LeadOrder(a, b)
    if a.n ~= b.n then return a.n > b.n end
    if a.tg ~= b.tg then return a.tg end
    if a.newest ~= b.newest then return a.newest > b.newest end
    return a.name < b.name
end
NS.CoachLeadOrder = LeadOrder
-- rows: the summary's countedClusters; done: the follow-up's fixed causes.
-- { name, row, n, tg, newest, tie } or nil
function NS.CoachLeadCause(rows, done)
    local cand = {}
    for _, row in ipairs(type(rows) == "table" and rows or {}) do
        local nm = Cause(row)
        if nm and not (type(done) == "table" and done[nm]) then
            cand[#cand + 1] = { name = nm, row = row, n = tonumber(row.n) or 0, tg = Telegraphed(row), newest = NewestPull(nm) }
        end
    end
    if #cand == 0 then return nil end
    table.sort(cand, LeadOrder)
    local lead = cand[1]
    lead.tie = cand[2] ~= nil and cand[2].n == lead.n
    return lead
end
-- a tied lead's reason, as parts; nil when it leads on its count
function NS.CoachLeadWhy(lead)
    if type(lead) ~= "table" or not lead.tie then return nil end
    U = SelectedIsKey() and "key" or "pull"
    local parts = {}
    if lead.tg then parts[#parts + 1] = "The game marks it as telegraphed: it can be dodged." end
    local t, where, tonight = LastKill(lead.name)
    if t and where then
        Append(parts, { (#parts > 0) and " It killed you at " or "It killed you at ", S(Clock(t)) })
        if not tonight then parts[#parts + 1] = "," end
        Append(parts, where)
        parts[#parts + 1] = "."
    end
    if #parts == 0 then parts[1] = "A death that counted on this boss." end
    return Rich(parts)
end

-- another cooldown pressed on time near this window: the press to anchor on
local function Anchor(ct, id, a, b)
    for _, r in ipairs((ct and ct.rows) or {}) do
        if r.id ~= id and r.t and r.t >= 0 and r.inside and r.judged
            and r.t >= (a or 0) - 15 and r.t <= (b or 0) + 15 then
            return r
        end
    end
    return nil
end

-- the timing sentence: what top players do, then what you did
local function TimingWhy(it, ct)
    local a, b = WindowOf(it)
    if not b then return nil end
    local nm = it.name or NameOf(it.spellID)
    local parts = Append({ "9 in 10 top players press ", S(nm) }, WhenParts(a, b))
    parts[#parts + 1] = "."
    if it.onTrack then
        parts[#parts + 1] = " You did, last " .. U .. "."
    elseif it.wv == "late" and it.wt then
        Append(parts, { " You pressed it at ", S(Clock(it.wt)), "." })
    else
        parts[#parts + 1] = " You didn't press it."
    end
    return parts, a, b
end

-- the row a casting fix is about
local function RowOf(rot, sid)
    if not (rot and NS.ExecutionGroups) then return nil end
    local ok, g = pcall(NS.ExecutionGroups, rot)
    if not ok or type(g) ~= "table" then return nil end
    for _, k in ipairs(NS.EXEC_GROUP_ORDER or {}) do
        for _, r in ipairs(g[k] or {}) do if tonumber(r.id) == tonumber(sid) then return r end end
    end
    return nil
end

local function Rate(x) return NS.FmtRate and NS.FmtRate(x) or string.format("%.1f", tonumber(x) or 0) end

-- one row's figures: yours and top players' 8 in 10, in its own units
local function RowFigures(r)
    if r.perFight then
        local lo, hi = math.floor(tonumber(r.loUses) or 0), math.ceil(tonumber(r.hiUses) or 0)
        local n = math.floor((tonumber(r.mineUses) or 0) + 0.5)
        return S(tostring(n)), (lo == hi) and S(tostring(lo)) or S(lo .. " to " .. hi), true, n
    end
    return S(Rate(r.mine)), S(NS.Span(Rate(r.p10), Rate(r.p90))), false
end

-- a core spell: not per fight, not "depends on the fight", not variable
local function CoreRow(r)
    return r.kind ~= "situational" and r.kind ~= "contextual" and r.kind ~= "variable"
end

-- THE CASTING ROWS, IN ONE ORDER FOR EVERY SCREEN (owner, Dec 23: Coach
-- Summary's Casting card and Quick Wins' rates block "lead with the same
-- spell, chosen by one function"). Per-minute rows kept by `keep`: below
-- range first, the coach's own lead order (BelowRows, the rows that may
-- lead) and then any other row below; then inside and above, in the tab's
-- order. `below` counts every row below range.
local function CastRows(rot, keep)
    if type(rot) ~= "table" or not NS.ExecutionGroups then return {}, 0 end
    local okG, g = pcall(NS.ExecutionGroups, rot)
    g = (okG and type(g) == "table") and g or {}
    local rows, below, seen = {}, 0, {}
    local function add(r, k, leads)
        local key = tostring(r.id or r.name)
        if seen[key] or r.perFight or not r.name or not (tonumber(r.p10) and tonumber(r.p90)) or not keep(r) then return end
        seen[key] = true
        rows[#rows + 1] = { id = tonumber(r.id), name = r.name, mine = tonumber(r.mine) or 0,
            lo = tonumber(r.p10), hi = tonumber(r.p90), state = k, leads = leads }
        if k == "below" then below = below + 1 end
    end
    for _, r in ipairs(BelowRows(rot)) do add(r, "below", true) end
    for _, k in ipairs({ "below", "inside", "above" }) do
        for _, r in ipairs(g[k] or {}) do add(r, k) end
    end
    return rows, below
end
NS.CoachCastRows = CastRows
-- what a role's casting check keeps: healers the spells top players press
-- whenever ready; tanks their damage (no mitigation, task 12c); damage
-- dealers every core spell
local function CastKeep(role, p, prof)
    if role == "HEALER" then return ReadyCast end
    if role == "TANK" then
        local nd = NS.CoachTankNotDamage and NS.CoachTankNotDamage(p, prof) or {}
        return function(r) return CoreRow(r) and not nd[tonumber(r.id)] end
    end
    return CoreRow
end
NS.CoachCastKeep = CastKeep

-- a death fix's follow-up as progress (owner, Dec 22): "You got past it
-- on your last 2 pulls", from the coach's own follow-up; nil otherwise
local function DeathFollow(it)
    local f = it and it.cause and not it.fixed and it.follow
    if f and f.last == "past" and (tonumber(f.streak) or 0) >= 1 then
        local n = tonumber(f.streak)
        return n == 1 and ("You got past it on your last " .. U)
            or string.format("You got past it on your last %d %ss", n, U)
    end
    return nil
end

local function FixWhy(it, c)
    if it.timing then return (TimingWhy(it, c.timing)) end
    -- a death: when it last killed you, and on which pull (owner, Dec 22;
    -- saved pulls only; deaths have no top players' data). Without a
    -- saved death to it, the coach's own proof.
    if it.cause and not it.fixed then
        local t, where, tonight = LastKill(it.cause)
        if t then return Append({ "It killed you at ", S(Clock(t)), tonight and "" or "," }, Append(where, { "." })) end
        return it.proof and { { it.proof } } or nil
    end
    -- a casting fix: its proof's own counts (whole casts over the time
    -- compared, owner after task 7), top players' first
    if (it.rung == 3 or it.rung == 4) and it.spellID and not it.fixed then
        local verb, n, unit, top = tostring(it.proof or ""):match("^You (%a+) it (%d+) (times?); top players (%d+) or more$")
        if verb then
            local nm = it.name or NameOf(it.spellID)
            return { "Top players ", verb == "used" and "use " or "cast ", S(nm), " ", S(top), " times or more. You ",
                verb, " it ", S(n), " ", unit, "." }
        end
    end
    return it.proof and { { it.proof } } or nil
end

-- "Or check 4 talents": the next item, in its own words
local OR_VERBS = { Check = true, Watch = true, Use = true, Cast = true, Press = true, Stay = true, Keep = true }
local function OrLink(it)
    if type(it) ~= "table" or not it.title then return nil end
    -- a cooldown's timing: what to do, not what went wrong
    if it.timing and not it.fixed and not it.onTrack and (it.name or it.spellID) then
        return "Or press " .. (it.name or NameOf(it.spellID)) .. " on time"
    end
    local plain = tostring(it.title):gsub("%.$", "")
    local first = plain:match("^(%a+)")
    if first and OR_VERBS[first] then return "Or " .. first:lower() .. plain:sub(#first + 1) end
    return "Or: " .. plain
end

-- the context line over the title: how often tonight, only when it's true,
-- and from two pulls (one would only repeat the sentence under the title)
local function Context(head, p)
    if type(head) ~= "table" or head.fixed or head.onTrack or head.rung == 7 then return nil end
    if head.timing and head.spellID then
        local _, log = CastLogOf(p)
        local n = 0
        local night = Tonight(log, function(s) return s.ts end)
        for _, s in ipairs(night) do
            if TimingOf(s, tonumber(head.spellID)) == "b" then n = n + 1 end
        end
        if n >= 2 then return string.format("Missed on %d pulls %s", n, (NightName(night, function(s) return s.ts end))) end
        return nil
    end
    if (head.rung == 3 or head.rung == 4) and head.spellID then
        local _, log = CastLogOf(p)
        local n = 0
        local night = Tonight(log, function(s) return s.ts end)
        for _, s in ipairs(night) do
            local _, _, g = CastOf(s, tonumber(head.spellID))
            if g == "b" then n = n + 1 end
        end
        if n >= 2 then return string.format("Below their range on %d pulls %s", n, (NightName(night, function(s) return s.ts end))) end
        return nil
    end
    if head.cause then
        local list, sizeKey = EncPulls()
        if not list then return nil end
        local n = 0
        local night = Tonight(list, function(q) return q.ts end)
        for _, q in ipairs(night) do
            if KilledBy(q, sizeKey, head.cause) then n = n + 1 end
        end
        if n >= 2 then return string.format("Killed you on %d %ss %s", n, U, (NightName(night, function(q) return q.ts end))) end
    end
    return nil
end

-- STAY ALIVE: the cause to watch, never the #1 fix's (owner, Dec 22: an
-- area card never repeats it; it shows the area's next cause instead), and
-- a cause that's fixed
local function SurvivalCard(head)
    local card = { key = "survival", label = "STAY ALIVE", tab = "SURVIVAL", link = "Open Stay Alive" }
    local okS, sv = pcall(NS.CoachSurvival)
    sv = okS and sv or {}
    local s = sv.summary
    if not s then
        card.tone, card.chip, card.tip = "grey", "Not compared", "Your deaths are counted after your first " .. U
        card.lines = { Rich({ U == "key" and "No key saved in this dungeon yet." or "No pull saved on this boss yet." }) }
        return card
    end
    local _, st = DeathInputs()
    st = st or { done = {} }
    -- the causes to watch, the coach's top one first
    local top = sv.top
    local causes, seen = {}, {}
    local function addCause(nm, row)
        if nm and not seen[nm] and not (st.done and st.done[nm]) then
            seen[nm] = true
            causes[#causes + 1] = { name = nm, row = row }
        end
    end
    -- on a boss: tonight's pulls only, the same pulls as the bars (owner,
    -- Dec 22): never a cause older than tonight. Each cause with the times
    -- it killed you tonight; the coach's top one first, then the most
    -- deaths, then the newest
    local nightList, nightKey = nil, nil
    if U == "pull" then
        local list, sizeKey = EncPulls()
        if list then nightList, nightKey = Tonight(list, function(q) return q.ts end), sizeKey end
    end
    local nightWord = NightName(nightList, function(q) return q.ts end)
    if nightList then
        local MM, byName, order = NS.MM, {}, {}
        for i, q in ipairs(nightList) do
            local ok, ds = pcall(MM.PullDeathsThatMattered, q, nightKey)
            for _, d in ipairs(ok and ds or {}) do
                local nm = MM.CauseName and MM.CauseName(d)
                if nm then
                    local c = byName[nm]
                    if not c then c = { name = nm, members = {}, n = 0, newest = 0 }; byName[nm] = c; order[#order + 1] = c end
                    if MM.MeleeAttacker and MM.MeleeAttacker(d) then c.melee = true end
                    c.n, c.newest = c.n + 1, i
                    c.members[#c.members + 1] = { t = d.t }
                end
            end
        end
        -- one lead rule with Stay Alive Focus (NS.CoachLeadCause, owner's
        -- Sunday review, item 4): the coach's top one first, then the most
        -- deaths, then the one the game marks telegraphed, then the newest
        local tgOf = {}
        for _, r in ipairs(s.countedClusters or {}) do
            local nm = Cause(r)
            if nm and Telegraphed(r) then tgOf[nm] = true end
        end
        for _, c in ipairs(order) do c.tg = tgOf[c.name] or false end
        table.sort(order, function(a, b)
            local at, bt = top and a.name == top.cause, top and b.name == top.cause
            if at ~= bt then return at end
            return LeadOrder(a, b)
        end)
        for _, c in ipairs(order) do addCause(c.name, { members = c.members, melee = c.melee }) end
    else
        if top and top.cause then
            local row
            for _, r in ipairs(s.countedClusters or {}) do if Cause(r) == top.cause then row = r end end
            addCause(top.cause, row)
        end
        for _, row in ipairs(s.countedClusters or {}) do addCause(Cause(row), row) end
    end
    -- a cause that is fixed: said once, else the newest done
    local fixedName
    if st.fixed and st.fixed.cause then fixedName = st.fixed.cause
    else
        local best
        for nm, at in pairs(st.done or {}) do
            if not best or (tonumber(at) or 0) > best then best, fixedName = tonumber(at) or 0, nm end
        end
    end
    local fixedLine
    if fixedName then
        local list, sizeKey = EncPulls()
        local since = 0
        for i = #(list or {}), 1, -1 do
            if KilledBy(list[i], sizeKey, fixedName) then break end
            since = since + 1
        end
        -- tonight's pulls only: said when it last killed you tonight
        if not nightList or since < #nightList then
            fixedLine = Rich({ S(fixedName), string.format(" is fixed: it hasn't killed you in %s.", NS.Plural(since, U)) })
        end
    end
    if #causes == 0 then
        card.tone, card.chip = "green", "On track"
        card.tip = nightList and ("Deaths that counted " .. nightWord .. ", not yet fixed: none")
            or "Deaths that counted on this boss, not yet fixed: none"
        card.lines = { Rich({ nightList and ("No death that counted " .. nightWord .. ".") or ("No death that counted on the last " .. U .. ".") }) }
        if fixedLine then card.lines[2] = fixedLine end
        card.why = { Rich({ "No death that counted on the last " .. U .. ". Keep going." }) }
        return card
    end
    card.tone, card.chip = "coral", string.format("%d to watch", #causes)
    card.tip = nightList and ("Causes of deaths that counted " .. nightWord .. ", not yet fixed")
        or "Causes of deaths that counted on this boss, not yet fixed"
    -- each cause's moment: when it kills you, the middle of its deaths
    local function MomentOf(c2)
        if not nightList and top and top.cause == c2.name and top.follow and top.follow.moment then return top.follow.moment end
        local t = {}
        for _, d in ipairs((c2.row and c2.row.members) or {}) do if tonumber(d.t) then t[#t + 1] = tonumber(d.t) end end
        table.sort(t)
        return t[math.floor((#t + 1) / 2)]
    end
    for _, c2 in ipairs(causes) do c2.moment = MomentOf(c2) end
    -- the chip's count, shown (owner, Dec 22): every cause by name, in the
    -- order they kill you
    local byTime = {}
    for _, c2 in ipairs(causes) do byTime[#byTime + 1] = c2 end
    table.sort(byTime, function(x, y) return (x.moment or 1e9) < (y.moment or 1e9) end)
    -- the first cause that isn't the #1 fix's
    local pick
    for _, c2 in ipairs(causes) do
        if not (head and head.cause == c2.name) then pick = c2 break end
    end
    if not pick then
        -- only the #1 fix's cause: named, and nothing else
        card.lines = { Rich({ "Only ", S(causes[1].name), nightList and (" " .. nightWord .. ": nothing else to watch.") or ": nothing else to watch." }) }
        card.nothing = true
        return card
    end
    local cause = pick.name
    local moment = pick.moment
    -- MELEE NAMED AS MELEE, WITH ITS SOURCE (owner's Sunday review, item
    -- 7): "Melee from Blightscale Viper"; the cause stays the attacker (the
    -- coach's key, SPEC-2.0's "Watch for Blightscale Viper")
    local melee = pick.row and pick.row.melee
    if melee == nil then
        local m1 = pick.row and pick.row.members and pick.row.members[1]
        melee = (m1 and NS.MM and NS.MM.MeleeAttacker and NS.MM.MeleeAttacker(m1)) and true or false
    end
    local shown = melee and (tostring((NS.MM and NS.MM.MELEE_LABEL) or "Melee") .. " from " .. cause) or cause
    -- the lead's reason when it won a tie as telegraphed (item 4), first
    local leadWhy = (top and top.lead and top.lead.tie and top.lead.tg and top.cause == cause)
        and { "The game marks it as telegraphed: it can be dodged. " } or nil
    card.title = moment and (shown .. " at " .. Clock(moment)) or shown
    card.short = shown                 -- the title in fewer words, never cut
    card.cause = cause
    -- its newest death, on the pull tonight counts it, from the saved pulls
    local _, where = LastKill(cause)
    local killed = where and Rich(Append({ S(shown), " killed you" }, Append(Append({}, where), { "." })))
        or Rich({ S(shown), " is a death that counted on this boss." })
    if #causes > 1 then
        -- the line never starts with the #1 fix (owner, Dec 22): this
        -- card's cause first, then the #1 fix said as the one above, then
        -- any other cause to watch. "Killed you on pull 20. Mother's
        -- Wrath is your #1 fix above."
        local parts = where and Append({ "Killed you" }, Append(where, { "." }))
            or { "A death that counted on this boss." }
        if leadWhy then parts = Append(Append({}, leadWhy), parts) end
        local headIn, rest = false, {}
        for _, c2 in ipairs(byTime) do
            if head and head.cause == c2.name then headIn = true
            elseif c2 ~= pick then rest[#rest + 1] = c2.name end
        end
        if headIn then Append(parts, { " ", S(head.cause), " is your #1 fix above." }) end
        if #rest > 0 then
            parts[#parts + 1] = " Also "
            for i, nm in ipairs(rest) do
                if i > 2 then parts[#parts + 1] = string.format(" and %d more", #rest - 2) break end
                if i > 1 then parts[#parts + 1] = (i == #rest) and " and " or ", " end
                parts[#parts + 1] = S(nm)
            end
            parts[#parts + 1] = "."
        end
        card.lines = { Rich(parts) }
        if fixedLine then card.lines[2] = fixedLine end
    else
        card.lines = { leadWhy and Rich(Append(Append({}, leadWhy), killed)) or killed, fixedLine }
    end
    -- why: about the cause in the title only. What happened, what was
    -- ready at that death, what to try; never a guess (deaths have no
    -- top players' data)
    local why = {}
    local last = sv.last
    local list, sizeKey = EncPulls()
    local n = 0
    local night = list and Tonight(list, function(q) return q.ts end) or {}
    for _, q in ipairs(night) do
        if KilledBy(q, sizeKey, cause) then n = n + 1 end
    end
    if n >= 1 then
        why[#why + 1] = Rich({ S(shown), string.format(" killed you on %s %s", NS.Plural(n, U), (NightName(night, function(q) return q.ts end))),
            moment and (n >= 2 and ", most often at " or ", at ") or ".", moment and S(Clock(moment)) or "",
            moment and "." or "" })
    end
    local ready
    if last and last.cause == cause then
        for _, line in ipairs(last.defensives or {}) do
            local nm = line:match("^(.-) was ready$")
            if nm then ready = ready or nm end
        end
    end
    if ready then
        why[#why + 1] = Rich({ "The last time, ", S(ready), " was ready and you didn't press it." })
        why[#why + 1] = Rich({ "Next " .. U .. ", press ", S(ready), moment and " just before " or "", moment and S(Clock(moment)) or "", "." })
    elseif moment then
        why[#why + 1] = Rich({ "Next " .. U .. ", watch for it at ", S(Clock(moment)), "." })
    end
    card.why = #why > 0 and why or nil
    return card
end

-- a row's proof, as CastFix words it: whole casts over the time compared
local function CastProof(r, rot)
    local T = (tonumber(rot and rot.window) or 0) / 60
    local n = math.floor((tonumber(r.mine) or 0) * T + 0.5)
    local top = math.floor((tonumber(r.lo) or 0) * T)
    return string.format("You cast it %d %s; top players %d or more", n, n == 1 and "time" or "times", top)
end

-- CASTING: the first cast fix, with your figure and top players' 8 in 10
local function CastingCard(q, rot, head)
    local card = { key = "casting", label = "CASTING", tab = "EXECUTION", link = "See your casts" }
    local cq = q and q.casting or {}
    if cq.wait or not cq.compared then
        card.tone, card.chip = "grey", "Not compared"
        card.tip = "Your casts against top players' on this boss and difficulty"
        card.lines = { Rich({ cq.wait or ("Casting is compared after your first " .. U) }) }
        return card
    end
    -- the rows Quick Wins shows, in its order (CastRows, owner Dec 23):
    -- the card and Quick Wins lead with the same spell, and the count is
    -- every row below range
    local role = q and q.role
    local p = NS.SelectedPull and NS.SelectedPull() or nil
    local prof
    if role == "TANK" and NS.MyProfile then
        local okPr, pr = pcall(NS.MyProfile)
        prof = okPr and type(pr) == "table" and pr or nil
    end
    local rows, nBelow = CastRows(rot, CastKeep(role, p, prof))
    local fixes = {}
    for _, r in ipairs(rows) do
        if r.state == "below" then
            fixes[#fixes + 1] = { spellID = r.id, name = r.name, rung = 4, row = r,
                proof = CastProof(r, rot) }
        end
    end
    if #fixes == 0 then
        card.tone, card.chip = "green", "On track"
        card.tip = "Abilities below top players' range on the last " .. U .. ": none"
        card.lines = { Rich({ "Everything is inside their range." }) }
        card.why = { Rich({ "Every ability compared is inside top players' range on the last " .. U .. "." }) }
        return card
    end
    card.tone, card.chip = "amber", string.format("%d to fix", nBelow)
    card.tip = "Abilities below top players' range on the last " .. U
    -- never the #1 fix's spell (owner, Dec 22): the next one, or none
    local rest = {}
    for _, f in ipairs(fixes) do
        if not (head and not head.timing and head.spellID ~= nil and f.spellID == head.spellID) then rest[#rest + 1] = f end
    end
    if #rest == 0 then
        -- the chip's one fix is the #1 fix: named, so the count shows (owner, Dec 22)
        card.lines = { Rich({ "Only ", S(fixes[1].name or NameOf(fixes[1].spellID)), ", your #1 fix. Everything else is inside their range." }) }
        return card
    end
    local it = rest[1]
    -- "More Merithra's Blessing" (owner, Dec 22): short enough for the card
    card.title, card.spellID = it.spellID and ("More " .. NameOf(it.spellID)) or it.title, it.spellID
    card.short = it.spellID and NameOf(it.spellID) or nil
    local r = RowOf(rot, it.spellID)
    if r then
        local mine, theirs, uses = RowFigures(r)
        card.lines = { Rich({ mine, uses and (" uses last " .. U .. ". ") or (" a minute last " .. U .. ". "),
            "8 in 10 top players: ", theirs, "." }) }
    else
        card.lines = { Rich({ it.proof or "" }) }
    end
    -- never "everything else is inside" while another row is below
    -- (owner, Dec 23): the #1 fix's spell counts too
    local others = nBelow - 1
    card.lines[2] = Rich({ others > 0 and string.format("%d more below range.", others)
        or "Everything else is inside their range." })
    local why = FixWhy(it, { rot = rot }) or {}
    card.why = { Rich(why) }
    card.why[2] = Rich({ ReadyCast(r) and ("Next " .. U .. ", press it whenever it's ready.")
        or ("Next " .. U .. ", cast it more often.") })
    return card
end

-- COOLDOWNS: the last pull's cooldowns, counted by Quick Wins card 2's
-- rule (NS.CoachCooldownRows over the Deep dive timeline, tl; owner, Dec
-- 27: "Same count and same rule in both"): every cooldown of 60 s or more,
-- its top-player window or moment, recharging never a miss
local function CooldownCard(ct, head, tl, rot)
    local card = { key = "cooldowns", label = "COOLDOWNS", tab = "EXECUTION", link = "See the timeline" }
    if U == "key" then
        card.tone, card.chip = "grey", "Not compared"
        card.tip = "Cooldowns pressed when 9 in 10 top players press them, on raid bosses"
        card.lines = { Rich({ "Cooldown timing is compared on raid bosses." }) }
        return card
    end
    if type(ct) ~= "table" or not ct.any then
        card.tone, card.chip = "grey", "Not compared"
        card.tip = "Cooldowns pressed when 9 in 10 top players press them"
        card.lines = { Rich({ NS.UI and NS.UI.TIMING_NONE or "On this boss, top players don't press their cooldowns at set times." }) }
        return card
    end
    card.tip = "Cooldowns pressed when 9 in 10 top players press them, last pull"
    if not ct.same then
        card.tone, card.chip = "grey", "Not compared"
        card.lines = { Rich({ "Compared on " .. tostring(ct.diffName or "Mythic") .. " pulls." }) }
        return card
    end
    -- the first row late or missed that isn't the #1 fix's (owner, Dec 22:
    -- an area card never repeats it), in card 2's order
    local rows, n = NS.CoachCooldownRows(tl, rot)
    -- RECHARGING IS NEVER A MISS, SO NEVER IN "OF N" (owner, Dec 28):
    -- "2 of 4 on time", not "2 of 5", when one was only recharging
    local judged = n.miss + n.late + n.ok
    local misses, late, missed = n.miss + n.late, n.late, n.miss
    local good, miss, first = {}, nil, nil
    for _, r in ipairs(rows) do
        if r.cat == "miss" or r.cat == "late" then
            first = first or r
            if not miss and not (head and head.timing and tonumber(head.spellID) == tonumber(r.id)) then miss = r end
        elseif r.cat == "ok" then good[#good + 1] = r end
    end
    if judged == 0 and n.recharging > 0 then
        -- every timed cooldown was recharging: nothing to count
        card.tone, card.chip = "grey", "Recharging"
        card.lines = { Rich({ "Each was still recharging when top players press it. Saving it for that moment would have it ready." }) }
        return card
    end
    if judged == 0 then
        card.tone, card.chip = "grey", "Not compared"
        card.lines = { Rich({ ct.died and "You died before a window closed." or "The pull ended before a window closed." }) }
        return card
    end
    -- the chip's colour is its news (owner, Dec 22): any window missed or
    -- late is amber, "1 missed"; green only when all are on time
    if misses == 0 then
        card.tone, card.chip = "green", string.format("%d of %d on time", n.ok, judged)
    else
        card.tone = "amber"
        card.chip = (late == 0 and string.format("%d missed", missed)) or (missed == 0 and string.format("%d late", late))
            or string.format("%d missed, %d late", missed, late)
    end
    if not miss and misses > 0 then
        -- the chip's one is the #1 fix: named, so the count shows
        card.lines = { Rich({ "Only ", S(NameOf(first.id)), (first.verdict == "late") and " late" or " missed",
            ", your #1 fix. Everything else on time." }) }
        return card
    end
    if not miss then
        -- card 2's rule counts cooldowns of a minute or more: said so, as a
        -- shorter one can still be the #1 fix ("You didn't press ...")
        card.lines = { Rich({ "Every cooldown of a minute or more on time last pull." }) }
        card.why = { Rich({ "You pressed each cooldown when 9 in 10 top players do." }) }
        return card
    end
    local nm = NameOf(miss.id)
    card.title = nm .. (miss.verdict == "late" and " late" or " missed")
    card.short = nm
    card.spellID = miss.id
    if #good > 0 then
        local parts = {}
        local seen, n = {}, 0
        for _, r in ipairs(good) do
            if r.t and r.t >= 0 and not seen[r.id] and n < 2 then
                seen[r.id] = true
                n = n + 1
                if n == 2 then parts[#parts + 1] = " and " end
                Append(parts, { S(NameOf(r.id)), " at ", S(Clock(r.t)) })
            end
        end
        if n > 0 then
            parts[#parts + 1] = " on time."
            card.lines = { Rich(parts) }
        end
    end
    card.lines = card.lines or { Rich({ "Nothing else on time last pull." }) }
    local why = Append({ "9 in 10 top players press ", S(nm) }, WhenParts(miss.a, miss.b))
    why[#why + 1] = "."
    if miss.verdict == "late" and miss.t then Append(why, { " You pressed it at ", S(Clock(miss.t)), "." })
    else why[#why + 1] = " You didn't press it." end
    card.why = { Rich(why) }
    local anc = Anchor(ct, miss.id, miss.a, miss.b)
    if anc then
        card.why[2] = Rich({ "Next pull, press it right after ", S(NameOf(anc.id)), ", at ", S(Clock(anc.t)), "." })
    else
        card.why[2] = Rich({ "Next pull, press it by ", S(Clock(miss.b)), "." })
    end
    return card
end

-- THE LAST PULL: kept windows, cooldown presses, missed windows, the death.
-- ONE COLOUR RULE WITH DEEP DIVE (owner's Sunday review, item 3: the 3:00
-- Time Dilation press was amber here, white on Deep dive): a press's
-- colour is the Deep dive timeline's (dtl, NS.CooldownTimeline): green
-- inside its window, amber late, white otherwise ("inside", "late",
-- "outside"). Without that timeline: green inside, else white.
local DOT_STATE = { green = "inside", amber = "late", white = "outside" }
local function Timeline(p, ct, rot, dtl)
    if type(p) ~= "table" then return nil end
    local stop = tonumber(ct and ct.stop) or tonumber(p.diedAt) or tonumber(p.duration) or 0
    if stop <= 0 then return nil end
    local tl = { stop = stop, died = tonumber(p.diedAt) ~= nil, bands = {}, dots = {}, missed = {} }
    local wins = {}
    for _, r in ipairs((ct and ct.rows) or {}) do
        tl.bands[#tl.bands + 1] = { id = r.id, a = math.max(0, r.a), b = r.b }
        wins[r.id] = wins[r.id] or {}
        table.insert(wins[r.id], r)
        if r.judged and r.verdict == "not used" then
            tl.missed[#tl.missed + 1] = { id = r.id, t = (math.max(0, r.a) + r.b) / 2, name = NameOf(r.id) .. " missed" }
        end
    end
    -- cooldowns: the spells with windows, and the per-fight cooldowns top
    -- players use about the same on every pull ("typical"; not the ones
    -- that depend on the fight, such as a dispel). A release (Stasis's) is
    -- drawn as the press it releases.
    local cds = {}
    for id in pairs((ct and ct.ids) or {}) do cds[id] = true end
    local rel = (NS.COOLDOWN_TIMING or {}).releases or {}
    if rot and NS.ExecutionGroups then
        local okG, g = pcall(NS.ExecutionGroups, rot)
        for _, k in ipairs(okG and NS.EXEC_GROUP_ORDER or {}) do
            for _, r in ipairs(g[k] or {}) do
                local id = tonumber(r.id)
                if r.perFight and id and r.kind == "typical" then cds[rel[id] or id] = true end
            end
        end
    end
    for id, press in pairs(rel) do
        cds[id] = nil
        -- a release's press (Stasis) is always drawn: in "Other cooldowns"
        -- when it has no window (owner, Dec 23)
        cds[press] = true
    end
    local at, ids = p.castAt or {}, p.castID or {}
    for i = 1, math.min(#at, #ids) do
        local id, t = tonumber(ids[i]), tonumber(at[i])
        if id and t and cds[id] and t >= 0 and t <= stop then
            local inside = false
            for _, w in ipairs(wins[id] or {}) do
                if (w.a == ((NS.COOLDOWN_TIMING or {}).pre or -1) and t <= w.b) or (t >= w.a and t <= w.b) then inside = true end
            end
            tl.dots[#tl.dots + 1] = { id = id, t = t, inside = inside, name = NameOf(id) }
        end
    end
    table.sort(tl.dots, function(x, y) return x.t < y.t end)
    -- as rows (owner, Dec 22 screenshots): one a cooldown with a kept
    -- window, in the order its first window opens, each with its windows,
    -- its presses (inside, early or late) and its missed windows; then
    -- "Other cooldowns", the rest of the presses
    local pre = (NS.COOLDOWN_TIMING or {}).pre or -1
    local rowOf, rows = {}, {}
    for _, r in ipairs((ct and ct.rows) or {}) do
        local row = rowOf[r.id]
        if not row then
            row = { id = r.id, name = NameOf(r.id), windows = {}, presses = {}, missed = {}, first = math.max(0, r.a) }
            rowOf[r.id] = row
            rows[#rows + 1] = row
        end
        row.windows[#row.windows + 1] = { a = math.max(0, r.a), b = r.b, pre = r.a == pre }
        if r.judged and r.verdict == "not used" then
            row.missed[#row.missed + 1] = { t = (math.max(0, r.a) + r.b) / 2 }
        end
    end
    table.sort(rows, function(x, y) if x.first ~= y.first then return x.first < y.first end return x.id < y.id end)
    local tone = {}
    for _, r in ipairs(type(dtl) == "table" and dtl.rows or {}) do
        for _, x in ipairs(r.presses or {}) do tone[tostring(r.id) .. ":" .. tostring(x.t)] = x.tone end
    end
    local other = {}
    for _, d in ipairs(tl.dots) do
        local row = rowOf[d.id]
        if row then
            local state = DOT_STATE[tone[tostring(d.id) .. ":" .. tostring(d.t)] or ""]
                or (d.inside and "inside" or "outside")
            row.presses[#row.presses + 1] = { t = d.t, state = state }
        else
            other[#other + 1] = { id = d.id, t = d.t, name = d.name }
        end
    end
    tl.rows, tl.other = rows, other
    return tl
end

-- the last bar is the shown pull: drawn as long as its timeline, to the second
local function SameLast(tn, tl)
    local b = tn and tn.bars[#tn.bars]
    if b and tl and math.abs((b.dur or 0) - tl.stop) < 1 then b.dur = tl.stop end
end

-- YOUR OWN PROGRESS (task 13; PLAN-2.0): time alive over the last five
-- pulls on this boss and difficulty against the five before, from the
-- castLog summaries (alive: your first death, else the pull's end). Only
-- with ten such pulls or more, and only when the averages, in whole
-- seconds, are 15 s or more apart. Worse is said plainly, never blamed
-- (owner, Dec 25). When the five before were all one earlier session and
-- the last five came after it, the line names it: "since Monday" (Core's
-- NS.SessionName, the Dec 25 rule); never "since earlier today".
-- No top-player data: it works on a patch's first day.
L.PROGRESS_N = 5
L.PROGRESS_MIN = 15
function NS.CoachProgress(log)
    local list = {}
    for _, s in ipairs(type(log) == "table" and log or {}) do
        local a = type(s) == "table" and tonumber(s.alive) or nil
        if a and a > 0 then list[#list + 1] = s end
    end
    local N = L.PROGRESS_N
    if #list < 2 * N then return nil end
    local function avg(i0, i1)
        local x = 0
        for i = i0, i1 do x = x + tonumber(list[i].alive) end
        return math.floor(x / (i1 - i0 + 1) + 0.5)
    end
    local now, before = avg(#list - N + 1, #list), avg(#list - 2 * N + 1, #list - N)
    if math.abs(now - before) < L.PROGRESS_MIN then return nil end
    -- the sessions, oldest first: a new one after a gap of SESSION_GAP
    local sess, k, prev = {}, 1, nil
    for i, s in ipairs(list) do
        local ts = tonumber(s.ts)
        if prev and ts and ts - prev >= (NS.SESSION_GAP or (3 * 3600)) then k = k + 1 end
        sess[i] = k
        if ts then prev = ts end
    end
    local since
    local o0, o1 = #list - 2 * N + 1, #list - N
    if sess[o0] == sess[o1] and sess[o1 + 1] > sess[o1] and NS.SessionName then
        local n = NS.SessionName(list[o0].ts, list[o1].ts)
        if not n.now and n.word ~= "earlier today" then since = "since " .. n.head end
    end
    local better = now > before
    local text
    if better then
        text = Rich({ "You're living longer" .. (since and (" " .. since) or "") .. ": ", S(Clock(now)),
            " on average, up from ", S(Clock(before)), "." })
    else
        text = Rich({ "Shorter pulls " .. (since or "lately") .. ": ", S(Clock(now)),
            " on average, down from ", S(Clock(before)), "." })
    end
    return { better = better, now = now, before = before, since = since, text = text }
end

-- TONIGHT: one bar a pull on this boss and difficulty (castLog)
local function TonightBars(p, tl)
    local _, log = CastLogOf(p)
    local list = Tonight(log, function(s) return s.ts end)
    if #list == 0 then return nil end
    -- "Tonight: 21 pulls", or the session's day, "Monday: 21 pulls"
    local _, head = NightName(list, function(s) return s.ts end)
    local bars, bestI, bestS = {}, nil, nil
    -- how long you stayed in each pull: alive (the time compared), else its length
    for i, s in ipairs(list) do
        local d = tonumber(s.alive) or tonumber(s.dur) or 0
        bars[i] = { dur = d, len = tonumber(s.dur), kill = s.out == "k" }
        local score = (s.out == "k") and (1e6 - d) or d
        if #list >= 2 and (not bestS or score > bestS) then bestI, bestS = i, score end
    end
    SameLast({ bars = bars }, tl)
    local out = { bars = bars, best = bestI, last = #bars, n = #bars }
    -- the same pulls' starts and ends, oldest first, for the session line
    -- under Deep dive's chart (owner, Dec 28: under Sunday's 27 pulls it
    -- read today's 4 dungeon pulls). ts is when a pull was saved, its end
    out.paceLog = {}
    for _, s in ipairs(list) do
        -- whole seconds: the session's name and day go through date()
        local e, d = tonumber(s.ts), tonumber(s.dur) or 0
        if e then e = math.floor(e); out.paceLog[#out.paceLog + 1] = { ts = math.floor(e - d), endTs = e, dur = d } end
    end
    if bestI and not bars[bestI].kill then
        -- screenshot fix 9 (Dec 26): "best 4:36" sat beside Deep dive's
        -- "longest 4:38": 4:36 is how long you lived, 4:38 how long the
        -- pull ran. Say which: "Monday: 21 pulls, you lived up to 4:36,
        -- last pull 3:08."
        out.text = Rich({ head .. ": ", S(NS.Plural(#bars, "pull")), ", you lived up to ", { Clock(bars[bestI].dur), "best" },
            ", last pull ", S(Clock(bars[#bars].dur)), "." })
    elseif bestI then
        -- a kill: the fastest kill is the best pull, as before
        out.text = Rich({ head .. ": ", S(NS.Plural(#bars, "pull")), ", best ", { Clock(bars[bestI].dur), "best" },
            ", last ", S(Clock(bars[#bars].dur)) })
    else
        out.text = Rich({ head .. ": ", S(NS.Plural(#bars, "pull")), ", ", S(Clock(bars[#bars].dur)) })
    end
    -- task 13: your own progress, under the bars, from the whole log
    out.progress = NS.CoachProgress(log)
    return out
end
-- the same bars for Coach Summary's Deep dive (the Deep dive cleanup)
NS.CoachTonightBars = TonightBars

-- ARE YOU GETTING FURTHER EACH PULL? (Coach Summary, Deep dive; the Deep
-- dive cleanup, Dec 26): how long you lived, your last DEEP_N pulls'
-- average against the DEEP_N before, from the same bars (TonightBars:
-- alive, else the pull's length). The chip only when the two averages, in
-- whole seconds, are DEEP_MIN s or more apart. nil under DEEP_N pulls.
--   now, before (nil under 2 * DEEP_N pulls), n, shorter, longer
L.DEEP_N = 10
L.DEEP_MIN = 5
function NS.CoachLivedAverages(bars)
    local list = type(bars) == "table" and bars or {}
    local N = L.DEEP_N
    if #list < N then return nil end
    local function avg(i0, i1)
        local x = 0
        for i = i0, i1 do x = x + (tonumber(list[i].dur) or 0) end
        return math.floor(x / (i1 - i0 + 1) + 0.5)
    end
    local out = { n = N, now = avg(#list - N + 1, #list) }
    if #list >= 2 * N then
        out.before = avg(#list - 2 * N + 1, #list - N)
        if out.now <= out.before - L.DEEP_MIN then out.shorter = true end
        if out.now >= out.before + L.DEEP_MIN then out.longer = true end
    end
    return out
end

function NS.CoachNextPull()
    local out = {}
    U = SelectedIsKey() and "key" or "pull"
    local okC, list = pcall(NS.Coach)
    list = (okC and type(list) == "table") and list or {}
    local head = list[1] or { rung = 7, title = "Keep going. Nothing stands out.", tab = "OVERVIEW" }
    out.head, out.next = head, list[2]
    local p = NS.SelectedPull and NS.SelectedPull() or nil
    local rot = RotInputs()
    local okT, ct = pcall(NS.CooldownTiming or function() end)
    ct = okT and ct or nil
    out.context = Context(head, p)
    local why = FixWhy(head, { rot = rot, timing = ct })
    -- talents first because it's before the night's first pull (owner,
    -- Dec 22): said so, and the why names them
    -- "Before your first pull today", or in the evening "Before
    -- tonight's first pull" (owner, Dec 25)
    if head.nightsFirst and head.id == "BUILD:talents" then
        out.context = (NS.IsEvening and NS.IsEvening()) and ("Before tonight's first " .. U)
            or ("Before your first " .. U .. " today")
        out.contextKeep = true            -- the reason talents come first: never cut
        why = NS.CoachTalentWhy(head) or why
    end
    out.why = why and Rich(why) or nil
    -- a cooldown's timing (owner, Dec 28): where it is in the plan for
    -- next pull, when it's there ("It's in your plan note at 1:47."), and
    -- the button opens Casting's cooldown section ("See the timeline")
    if head.timing and head.spellID and not head.fixed and not head.onTrack then
        local okP, plan = pcall(NS.NextPullPlan)
        local at
        for _, line in ipairs(okP and type(plan) == "table" and plan.lines or {}) do
            for _, id in ipairs(line.ids or {}) do
                if not at and tonumber(id) == tonumber(head.spellID) then at = line.t end
            end
        end
        if at and out.why then Append(out.why, Rich({ " It's in your plan note at ", S(Clock(at)), "." })) end
        out.link, out.linkSection = "See the timeline", "cooldowns"
        -- the three dashes' label (owner, Dec 28): what fills them
        if head.follow then
            out.pipsLabel = string.format("%d on-time pulls in a row marks it fixed", L.DONE_PULLS)
        end
    end
    out.orLink = OrLink(list[2])
    out.orTab = list[2] and list[2].tab
    local okQ, q = pcall(NS.CoachQuickWins)
    q = okQ and q or nil
    local isKey = SelectedIsKey()
    out.isKey = isKey
    -- the timeline card 2 counts from (Quick Wins' CoachBoard asks the same)
    local okL, tl = pcall(NS.CooldownTimeline or function() end)
    tl = okL and tl or nil
    out.cards = { SurvivalCard(head), CastingCard(q, rot, head), CooldownCard((not isKey) and ct or nil, head, tl, rot) }
    -- a death fix's follow-up as progress (owner, Dec 22): "You got past it
    -- on your last 2 pulls", in green, from the coach's own follow-up
    out.follow = DeathFollow(head)
    -- a death fix: the top-players defensive line as the thing to do,
    -- under the proof, as Stay Alive's card (owner, Dec 23)
    if head.tab == "SURVIVAL" then
        local okU, uses = pcall(function() return NS.CoachDefensiveUses and NS.CoachDefensiveUses() end)
        out.action = NS.CoachDefUsesAction(head, okU and uses or nil)
    end
    if not isKey then
        out.timeline = Timeline(p, ct, rot, tl)
        out.tonight = TonightBars(p, out.timeline)
    end
    return out
end

-- A death fix's words as Coach Summary says them (task 12c part 4a), for
-- Stay Alive's card: the why ("It killed you at 1:37 on pull 19.") and
-- the follow-up ("You got past it on your last 2 pulls"). nil parts when
-- there's nothing to say; never for a fixed card or a top cause.
function NS.CoachDeathWords(it)
    if type(it) ~= "table" or not it.cause or it.fixed or it.top then return nil end
    U = SelectedIsKey() and "key" or "pull"
    -- the same death as the last one shown below: said once, there
    local okW, why = pcall(FixWhy, it, {})
    if it.saidBelow then why = nil end
    return { why = okW and why and Rich(why) or nil, follow = DeathFollow(it) }
end

-- ============================================================
-- QUICK WINS BY ROLE (task 12c; PLAN-2.0)
-- ============================================================
--
-- What the player pressed and when, judged by role, on the pull shown
-- only: no streaks, no other pull. A line saying what the role is judged
-- on, three numbered blocks, and the talents as one strip. Each block
-- has a verdict chip, one "why" sentence (what top players do, what you
-- did), its evidence, a tab link and "Why?". A block with nothing to say
-- is one green line; a block that can't be judged is grey and says why.
--
--   healer   1 spells top players press whenever ready (task 12b's rule)
--            2 every cooldown of 60 s or more, every role (owner, Dec 27):
--              the timeline's rows and verdicts (CooldownsBlock)
--            3 casting gaps over 3 s, judged only where GapCheck lists
--              the spec (ruling 007)
--   damage   1 core spells per minute  2 cooldowns, as the healer's
--            3 the right target: not compared yet (task 15, test 1)
--   tank     1 mitigation uptime (Mitigation.lua's sampler)  2 cooldowns,
--            as the healer's  3 your damage: core spells per minute
--
-- Text is parts { text, strong } as on Coach Summary (Rich, S).
L.BOARD_ROWS = 5       -- rows in a rates block, below range first
L.GAP_CUT = 3          -- seconds: a casting gap over this counts (block 3)
local BOARD = {
    -- "cooldowns", not "raid cooldowns" (owner, Dec 27 evening): card 2
    -- judges every cooldown of a minute or more, a healer's own included
    HEALER = { who = "Healer", on = "healing spells, cooldowns and casting gaps",
        heads = { "HEALING \194\183 SPELLS TO PRESS WHENEVER READY", "COOLDOWNS \194\183 WHEN YOU PRESSED THEM",
            "CASTING GAPS" } },
    DAMAGER = { who = "Damage dealer", on = "core spells, burst cooldowns and the right target",
        heads = { "DAMAGE \194\183 CORE SPELLS", "COOLDOWNS \194\183 WHEN YOU PRESSED THEM", "THE RIGHT TARGET" } },
    -- the defensives' marks are top players' defensive moments, not big
    -- hits (owner's follow-up to f328f9c): every Focus and Deep dive use
    -- says so, as the tank heading does
    TANK = { who = "Tank", on = "mitigation, defensives when top players press them, and your damage",
        heads = { "MITIGATION \194\183 UPTIME", "COOLDOWNS \194\183 WHEN YOU PRESSED THEM", "YOUR DAMAGE" } },
}
NS.COACH_BOARD = BOARD

local function NotCompared(b, line)
    b.tone, b.chip, b.line = "grey", "Not compared yet", Rich({ line })
    return b
end

-- a rates block's rows: per-minute rows below, inside or above top
-- players' 8 in 10 (the tab's own groups), filtered by `keep`, below first
-- one order with Coach Summary's Casting card (CastRows, owner Dec 23;
-- was its own sort, furthest under first)
local function BoardRates(rot, keep)
    local rows, below = CastRows(rot, keep)
    while #rows > L.BOARD_ROWS do table.remove(rows) end
    return rows, below
end

local function RatesBlock(b, rot, keep, what)
    local wait = CastingWait(rot, U)
    if wait then return NotCompared(b, wait) end
    local rows, below = BoardRates(rot, keep)
    -- b.below: the rows the chip counts, shown or not (Focus adds "+N more"
    -- for the ones it can't show; owner, Dec 27)
    b.rows, b.kind, b.below = rows, "rates", below
    if #rows == 0 then
        b.tone, b.chip = "green", "On track"
        b.line = Rich({ what.none })
        b.rows = nil
        return b
    end
    local T = (tonumber(rot.window) or 0) / 60
    if below > 0 then
        b.tone, b.chip = "amber", string.format("%d below", below)
        local r = rows[1]
        b.why = Rich({ what.lead, " You cast ", S(r.name), " ", S(Rate(r.mine)), " times a minute; 8 in 10 of them ",
            S(NS.Span(Rate(r.lo), Rate(r.hi))), "." })
        b.more = {
            Rich({ "Counted over ", S(Clock(rot.window or 0)), (rot.windowKind == "death") and ", to your death." or ", the whole pull." }),
            Rich({ "Over that time, one more cast of ", S(r.name), " is ", S(Rate(T > 0 and 1 / T or 0)), " a minute." }),
            Rich({ what.try and what.try(r) or "" }),
        }
    else
        b.tone, b.chip = "green", "On track"
        local names = {}
        for i = 1, math.min(3, #rows) do names[#names + 1] = rows[i].name end
        local parts = {}
        for i, nm in ipairs(names) do
            if i > 1 then parts[#parts + 1] = (i == #names) and " and " or ", " end
            parts[#parts + 1] = S(nm)
        end
        parts[#parts + 1] = (#names == 1) and " is inside top players' range." or " are inside top players' range."
        b.why = Rich(parts)
        b.more = { Rich({ "Counted over ", S(Clock(rot.window or 0)), (rot.windowKind == "death") and ", to your death." or ", the whole pull." }) }
    end
    return b
end

-- COOLDOWNS · WHEN YOU PRESSED THEM (owner, Dec 27; was task 12's windows
-- only, by role). Every cooldown of 60 s or more you have, for every role:
-- the Deep dive timeline's rows (NS.CooldownTimeline), kept where the
-- spell's real cooldown (NS.RealCooldown: with charges, the recharge; else
-- the build's measured one) is 60 s or more. Each row has the timeline's
-- verdict for its top-player window or box, or with neither "2 uses · top
-- players 3" (top players' typical uses over a pull this long). In order:
-- not pressed, late, recharging, on time, then the rest, then the uses-only
-- rows. The chip counts the not pressed and late rows. 7 rows, then "+N
-- more" to the timeline. A window's verdict is told only on its own
-- difficulty (ct.same): on another, its row shows uses.
L.CD_MIN = 60          -- seconds: a cooldown card 2 lists
L.CD_ROWS = 7          -- rows card 2 shows, then "+N more"
-- raid: a raid-wide cooldown on a damage dealer or a tank (owner, Dec 27,
-- after 3b19d02): "Top players' raids use it at 1:43", never counted
local CD_ORDER = { miss = 1, late = 2, recharging = 3, ok = 4, raid = 4.5, other = 5, uses = 6 }
local CD_TONE = { gold = "amber", green = "green", muted = "grey", text = "white", text2 = "white" }
NS.COACH_CD = { order = CD_ORDER }

-- top players' typical uses of a spell over a pull this long, from the
-- casting rows (rot.ratesAll keeps a timeline spell's row): nil without one
local function TopUses(rot, id)
    if type(rot) ~= "table" then return nil end
    local mins = (tonumber(rot.window) or 0) / 60
    for _, list in ipairs({ rot.ratesAll or {}, rot.rates or {} }) do
        for _, r in ipairs(list) do
            if tonumber(r.id) == tonumber(id) then
                local n = tonumber(r.theirUses) or ((tonumber(r.theirs) or 0) * mins)
                if n and (r.theirs or r.theirUses) then return math.floor(n + 0.5) end
            end
        end
    end
    return nil
end
local function UsesWord(n) return (n == 1) and "1 use" or (tostring(n) .. " uses") end
local function Times(n) return (n == 1) and "once" or (tostring(n) .. " times") end

-- card 2's rows and their counts: ONE rule for Quick Wins' card 2 and
-- Coach Summary's cooldowns card (owner, Dec 27: one said "1 missed", the
-- other "2 missed"). rows sorted as card 2 shows them; n counts each cat.
local function CooldownRows(tl, rot)
    if type(tl) ~= "table" then
        return {}, { miss = 0, late = 0, recharging = 0, ok = 0, raid = 0, other = 0, uses = 0 }
    end
    local ct = type(tl.timing) == "table" and tl.timing or {}
    local told = ct.same == true       -- a kept window's verdict, only on its own difficulty
    local rows = {}
    for _, r in ipairs(tl.rows or {}) do
        local cd = tonumber(r.realCd)
        -- no cooldown known at all (the game and the build both silent, or
        -- a 0, which is never a 0 s cooldown: owner, Dec 27 evening): a
        -- timeline row is a cooldown by construction, so it stays
        if cd ~= nil and cd <= 0 then cd = nil end
        if cd == nil or cd >= L.CD_MIN then
            local nm = NameOf(r.id)
            local w = r.pick
            if w and not w.box and not told then w = nil end
            local cat
            if not w then cat = "uses"
            elseif r.pickCant then cat = "other"
            elseif w.verdict == "raid" then cat = "raid"
            elseif w.recharging then cat = "recharging"
            elseif w.verdict == "not used" then cat = w.judged and "miss" or "other"
            elseif w.verdict == "late" then cat = "late"
            elseif w.verdict == "not judged" then cat = "other"
            else cat = "ok" end
            local row = { id = r.id, name = nm, cat = cat, presses = r.pressTimes or {}, cd = cd, cdFrom = r.cdFrom }
            if cat == "uses" then
                local top = TopUses(rot, r.id)
                row.text = UsesWord(r.uses or 0) .. (top and (" \194\183 top players " .. top) or "")
                if r.upPct then row.text = row.text .. " \194\183 " .. r.upPct .. "% up" end
                row.tone, row.top, row.mine = "white", top, r.uses or 0
            else
                row.a, row.b, row.t, row.verdict = w.a, w.b, w.t, w.verdict
                row.inside, row.recharging, row.box, row.moment = w.inside, w.recharging, w.box, w.moment
                row.text, row.tone = r.status, CD_TONE[r.statusTone or "text"] or "white"
            end
            rows[#rows + 1] = row
        end
    end
    for i, r in ipairs(rows) do r.order = i end
    table.sort(rows, function(x, y)
        local ox, oy = CD_ORDER[x.cat], CD_ORDER[y.cat]
        if ox ~= oy then return ox < oy end
        return x.order < y.order
    end)
    local n = { miss = 0, late = 0, recharging = 0, ok = 0, raid = 0, other = 0, uses = 0 }
    for _, r in ipairs(rows) do n[r.cat] = n[r.cat] + 1 end
    return rows, n
end
NS.CoachCooldownRows = CooldownRows   -- harness_cdsame

local function CooldownsBlock(b, tl, rot, what)
    if U == "key" then return NotCompared(b, "Cooldown timing is compared on raid bosses only.") end
    if type(tl) ~= "table" then return NotCompared(b, what.none) end
    local ct = type(tl.timing) == "table" and tl.timing or {}
    local told = ct.same == true       -- a kept window's verdict, only on its own difficulty
    if #(tl.rows or {}) == 0 then return NotCompared(b, what.noData) end
    local rows, n = CooldownRows(tl, rot)
    if #rows == 0 then return NotCompared(b, what.none) end
    b.all = #rows
    b.more_n = math.max(0, #rows - L.CD_ROWS)
    b.cdCounts = n
    -- Deep dive's answer ("2 of 3 on time. You missed ...") counts by
    -- this same rule, card 2's rows (owner, Dec 27: Deep dive, card 2 and
    -- Coach Summary always agree): one verdict per cooldown of a minute or
    -- more, recharging never a miss. b.counted: the cooldowns it covers.
    b.wrong, b.counted = {}, {}
    for _, r in ipairs(rows) do
        if r.id then b.counted[tonumber(r.id) or r.id] = true end
        if r.cat == "miss" or r.cat == "late" then
            b.wrong[#b.wrong + 1] = { id = r.id, name = r.name, a = r.a, t = r.t, verdict = r.verdict }
        end
    end
    -- only on the windows' own difficulty: Deep dive's answer reads nil
    -- counts as "not compared here" ("Compared on Mythic pulls.")
    -- recharging is never a miss, so never in "of N" (owner, Dec 28)
    b.counts = told and { judged = n.miss + n.late + n.ok, onTime = n.ok,
        missed = n.miss, late = n.late, recharging = n.recharging } or nil
    while #rows > L.CD_ROWS do table.remove(rows) end
    b.rows, b.kind, b.cooldowns, b.stop = rows, "windows", true, tonumber(tl.stop) or 0
    local first = rows[1]
    local when = first.a and TimingWhen(first.a, first.b) or nil
    local more1 = first.box
        and Rich({ "More than half of them press it within 3 s of that moment. \"Late\" is 10 s or more after it." })
        or Rich({ "9 in 10 of them press it in that window. \"Late\" is 10 s or more after it closes." })
    local listed = Rich({ "Every cooldown you have of a minute or more, as on the timeline. A row with no top-player"
        .. " window shows your uses and theirs." })
    if n.miss + n.late > 0 then
        -- Coach Summary's rule (owner, Dec 22): amber with any row wrong
        b.tone = "amber"
        b.chip = (n.miss > 0 and n.late > 0) and string.format("%d missed, %d late", n.miss, n.late)
            or (n.miss > 0 and string.format("%d missed", n.miss)) or string.format("%d late", n.late)
        local tail = (first.cat == "late") and { " Yours came ", S(tostring(math.floor(first.t - first.b + 0.5)) .. " s"), " late." }
            or { " You didn't press it." }
        b.why = Rich(Append({ what.who, " press ", S(first.name), " ", when, "." }, tail))
        b.more = { more1, Rich({ "Next pull, press ", S(first.name), " ", when, "." }), listed }
    elseif n.recharging + n.ok > 0 then
        -- recharging is never a miss, so never in "of N" (owner, Dec 28);
        -- with every one recharging there is nothing to count
        if n.ok > 0 then b.tone, b.chip = "green", string.format("%d of %d on time", n.ok, n.ok)
        else b.tone, b.chip = "grey", "Recharging" end
        if first.cat == "recharging" then
            b.why = Rich({ what.who, " press ", S(first.name), " ", when, ". Yours was still recharging: you pressed it at ",
                S(Clock(math.max(0, first.recharging))), "." })
        else
            local names = {}
            for _, r in ipairs(rows) do if r.cat == "ok" and #names < 3 then names[#names + 1] = r.name end end
            local parts = {}
            for i, nm in ipairs(names) do
                if i > 1 then parts[#parts + 1] = (i == #names) and " and " or ", " end
                parts[#parts + 1] = S(nm)
            end
            parts[#parts + 1] = " came when " .. what.whoLow .. " press theirs."
            b.why = Rich(parts)
        end
        b.more = { Rich({ "9 in 10 of them press each in its window. \"Late\" is 10 s or more after it closes." }), listed }
    else
        -- nothing judged: grey, the rows are your uses
        b.tone, b.chip = "grey", "Not compared yet"
        if first.cat == "uses" then
            -- "You pressed Stasis 3 times; top players press it 2 times."
            local parts = (first.mine > 0) and { "You pressed ", S(first.name), " ", S(Times(first.mine)) }
                or { "You didn't press ", S(first.name) }
            if first.top then Append(parts, { "; top players press it ", S(Times(first.top)), "." })
            else parts[#parts + 1] = "." end
            b.why = Rich(parts)
        elseif first.cat == "raid" then
            -- "Top players' raids use Rallying Cry at 1:43."
            b.why = Rich({ "Top players' raids use ", S(first.name), " at ", S(Clock(math.max(0, tonumber(first.moment) or first.a or 0))), "." })
        else
            -- Deep dive's answer, word for word (UI_Execution: never "too")
            b.why = Rich({ "The " .. U .. " ended before any window could be judged." })
        end
        b.line = Rich({ (ct.any and not told) and ("Compared on " .. tostring(ct.diffName or "Mythic") .. " pulls.")
            or what.noWindow })
    end
    return b
end
NS.CoachCooldownsBlock = CooldownsBlock   -- harness_dec27

-- the class defensive list (MM_Core), as a set; class from the pull
local function DefensiveSet(p)
    local cls = type(p) == "table" and type(p.specKey) == "string" and p.specKey:match("^([^:]+):")
    cls = cls and cls:upper():gsub("%s", "") or nil
    local ok, list = pcall((NS.MM and NS.MM.ClassPresetList) or function() return {} end, cls)
    local set = {}
    for _, id in ipairs(ok and list or {}) do set[id] = true end
    return set
end

-- a tank's damage block keeps damage spells only: never a mitigation or
-- defensive spell (task 12c round 2): the class's defensive list, the
-- player's own tracked defensives, and every button and aura the
-- mitigation sampler (Mitigation.lua) is given for the spec
-- each tank spec's mitigation that the lists below miss (the sampler
-- tracks one button a spec). buttons: active mitigation and self-heals
-- pressed through the pull (block 1 counts them, round 3); cooldowns:
-- defensive cooldowns (block 2's windows); notPressed: casts the player
-- doesn't press (Gift of the Ox's orbs are picked up). None is damage.
local TANK_MITIGATION = NS.GameLists.tankMitigation   -- its entries: GameLists.lua (task 16)
NS.CoachTankMitigation = TANK_MITIGATION   -- harness_quickwins
-- the mitigation buttons block 1 counts: the spec's own, and the
-- sampler's buttons
local function TankButtons(p, prof)
    local set = {}
    local m = type(p) == "table" and TANK_MITIGATION[p.specKey or ""]
    for _, id in ipairs(m and m.buttons or {}) do set[id] = true end
    local t = type(prof) == "table" and prof.tank
    for bid in pairs(type(t) == "table" and type(t.buttons) == "table" and t.buttons or {}) do
        if tonumber(bid) then set[tonumber(bid)] = true end
    end
    return set
end
local function TankNotDamage(p, prof)
    local set = DefensiveSet(p)
    local m = type(p) == "table" and TANK_MITIGATION[p.specKey or ""]
    for _, k in ipairs({ "buttons", "cooldowns", "notPressed" }) do
        for _, id in ipairs(m and m[k] or {}) do set[id] = true end
    end
    local c = MythicMirrorCharDB
    for _, v in ipairs(type(c) == "table" and c.defensives or {}) do
        if tonumber(v) then set[tonumber(v)] = true end
    end
    local t = type(prof) == "table" and prof.tank
    if type(t) == "table" then
        for bid, auras in pairs(type(t.buttons) == "table" and t.buttons or {}) do
            if tonumber(bid) then set[tonumber(bid)] = true end
            for _, a in ipairs(type(auras) == "table" and auras or {}) do
                if tonumber(a) then set[tonumber(a)] = true end
            end
        end
        for bid in pairs(type(t.mitigation) == "table" and t.mitigation or {}) do
            if tonumber(bid) then set[tonumber(bid)] = true end
        end
    end
    return set
end
NS.CoachTankNotDamage = TankNotDamage   -- harness_quickwins

-- WHEN MOST TOP PLAYERS PRESS A DEFENSIVE (spec research, Dec 25): the
-- moments in this fight where more than half of the top players still in
-- it press that one defensive within 3 s (bighits.py: prof.defMoments,
-- prof.defMomentsDiff). Raid bosses, the moments' own difficulty, the
-- data's spec only. { { t = seconds, pct = percent }, ... } in time order,
-- or nil. p and prof can be handed in (harness_dec25b).
L.DEF_NEAR = 15        -- a moment this close to the death: the card's thing to do
local MOMENT_DIFF = { lfr = 17, normal = 14, heroic = 15, mythic = 16 }
function NS.DefensiveMoments(sid, p, prof)
    sid = tonumber(sid)
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    if not sid or type(p) ~= "table" or p.kind == "key" then return nil end
    if prof == nil and NS.MyProfile then
        local key
        prof, key = NS.MyProfile()
        if p.specKey and key and tostring(p.specKey) ~= tostring(key) then return nil end
        -- the benchmark on (task 14): the pull's own difficulty's moments first
        prof = NS.OwnDiffProfile and NS.OwnDiffProfile(p, "defMoments") or prof
    end
    if type(prof) ~= "table" or type(prof.defMoments) ~= "table" then return nil end
    local dk = type(prof.defMomentsDiff) == "string" and MOMENT_DIFF[prof.defMomentsDiff:lower()] or nil
    if not dk or not NS.DiffMatches(p.difficultyID, dk) then return nil end
    local list = prof.defMoments[tostring(sid)] or prof.defMoments[sid]
    local out = {}
    for _, m in ipairs(type(list) == "table" and list or {}) do
        local t = type(m) == "table" and tonumber(m[1])
        if t then out[#out + 1] = { t = t, pct = tonumber(m[2]) or 0 } end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out[1] and out or nil
end

-- THE PLAYER'S LONGEST PULL ON THIS BOSS (screenshot fix 1, Dec 26):
-- seconds, over the session the coach reads (death history 2, Dec 27:
-- DeathKeyRecent, no longer every saved session), never less than the
-- pull's own length. nil when nothing says how long.
function NS.LongestPullOnBoss(p)
    local best = tonumber(type(p) == "table" and p.duration) or 0
    local ok, _, rec = false, nil, nil
    if NS.SelectedDeathKey then ok, _, rec = DeathKeyRecent() end
    if ok and type(rec) == "table" then
        for _, x in ipairs(type(rec.pulls) == "table" and rec.pulls or {}) do
            local d = type(x) == "table" and tonumber(x.dur or x.duration) or nil
            if d and d > best then best = d end
        end
    end
    return best > 0 and best or nil
end

-- TOP PLAYERS' MOMENTS FOR ONE DEFENSIVE ON THIS BOSS, AS EVERY SCREEN
-- NAMES THEM (screenshot fix 1, Dec 26). Stay Alive's Focus said 1:43 and
-- 3:34, its Deep dive 3:34 and 9:41, the plan 1:43 and 2:10: each picked
-- its own from NS.DefensiveMoments. One list now, for Stay Alive, the
-- plan and the timeline:
--   * only moments inside your longest pull on this boss (opts.reach,
--     else NS.LongestPullOnBoss): one you have never reached isn't yours
--   * under a death (opts.death, seconds): only a moment at the death or
--     up to L.DEF_NEAR s before it, never after (1:43 can't help a 1:37
--     death). None, and nothing is said about timing under that death.
-- { { t = seconds, pct = percent }, ... } in time order, or nil.
function NS.TopDefMoments(sid, p, prof, opts)
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    local ms = NS.DefensiveMoments(sid, p, prof)
    if not ms then return nil end
    opts = opts or {}
    local reach = tonumber(opts.reach) or NS.LongestPullOnBoss(p)
    local at = tonumber(opts.death)
    local out = {}
    for _, m in ipairs(ms) do
        local ok = (not reach) or m.t <= reach
        if ok and opts.death ~= nil then ok = at ~= nil and m.t <= at and m.t >= at - L.DEF_NEAR end
        if ok then out[#out + 1] = m end
    end
    return out[1] and out or nil
end

-- "Top players press Obsidian Scales at 1:43 and 2:11 on this boss. You
-- didn't press it." Two moments at most (a proof holds two numbers), in
-- time order: the first two of the list (NS.TopDefMoments), or under a
-- death the two closest before it (last).
local function MomentLine(name, ms, last)
    local pick = {}
    local list = ms or {}
    if last then
        for i = math.max(1, #list - 1), #list do pick[#pick + 1] = list[i] end
    else
        for i = 1, math.min(2, #list) do pick[#pick + 1] = list[i] end
    end
    if not pick[1] then return nil end
    local parts = { "Top players press ", S(name), " at ", S(Clock(pick[1].t)) }
    if pick[2] then parts[#parts + 1] = " and "; parts[#parts + 1] = S(Clock(pick[2].t)) end
    parts[#parts + 1] = " on this boss. You didn't press it."
    return Rich(parts)
end

-- the death a death fix card is about: the time its proof says ("It
-- killed you at 1:37 on pull 19."), or nil
function NS.CoachDeathAt(head)
    if type(head) ~= "table" or not head.cause or head.fixed or head.top then return nil end
    local ok, t = pcall(LastKill, head.cause)
    return ok and tonumber(t) or nil
end

-- the action a death fix card adds under its proof: the top-players
-- defensive line, when it applies and the card isn't already about it or
-- fixed, and only for a moment at that card's death or up to DEF_NEAR s
-- before it (NS.TopDefMoments, screenshot fix 1). Otherwise the line is
-- its own line, not under the death. Coach Summary and Stay Alive both
-- ask here.
function NS.CoachDefUsesAction(head, uses)
    if type(head) ~= "table" or type(uses) ~= "table" or not uses.line then return nil end
    if head.tab ~= "SURVIVAL" or head.fixed or head.defUses then return nil end
    local at = NS.CoachDeathAt and NS.CoachDeathAt(head)
    if not at or not uses.sid then return nil end
    local ms = NS.TopDefMoments(uses.sid, uses.pull, uses.prof, { death = at, reach = uses.reach })
    if not ms then return nil end
    return MomentLine(uses.name, ms, true)
end

-- A PERSONAL DEFENSIVE TOP PLAYERS PRESS ON THIS BOSS, NOT PRESSED
-- (owner, Dec 23): on the pull shown, you died, top players' 8 in 10 press
-- it at least once a pull, and you pressed it 0 times. The class list's
-- order picks one (the main defensive first). A survival fix: it may lead
-- Stay Alive. { sid, name, lo, hi, moments, line } or nil. Raid bosses only.
-- The line names the moments, not a count (spec research, Dec 25): only a
-- defensive with moments on this boss and difficulty is said, and only
-- moments inside your longest pull here (NS.TopDefMoments).
function NS.CoachDefensiveUses()
    local p = NS.SelectedPull and NS.SelectedPull() or nil
    if type(p) ~= "table" or not tonumber(p.diedAt) or SelectedIsKey() then return nil end
    local rot = RotInputs()
    if type(rot) ~= "table" or CastingWait(rot, "pull") or not NS.ExecutionGroups then return nil end
    local cls = type(p.specKey) == "string" and p.specKey:match("^([^:]+):")
    cls = cls and cls:upper():gsub("%s", "") or nil
    local okP, list = pcall((NS.MM and NS.MM.ClassPresetList) or function() return {} end, cls)
    local rank = {}
    for i, id in ipairs(okP and list or {}) do
        if rank[id] == nil and Pressable(id) and not (NS.MM and NS.MM.IsExternalDefensive and NS.MM.IsExternalDefensive(id)) then rank[id] = i end
    end
    local okG, g = pcall(NS.ExecutionGroups, rot)
    if not okG or type(g) ~= "table" then return nil end
    local best
    for _, k in ipairs(NS.EXEC_GROUP_ORDER or { "below", "inside", "above" }) do
        for _, r in ipairs(g[k] or {}) do
            local id = tonumber(r.id)
            local lo, hi = tonumber(r.loUses), tonumber(r.hiUses)
            if id and rank[id] and r.perFight and lo and hi and math.floor(lo) >= 1
                and math.floor((tonumber(r.mineUses) or 0) + 0.5) == 0
                and (not best or rank[id] < rank[best.sid]) then
                local ms = NS.TopDefMoments(id, p)
                if ms then
                    best = { sid = id, name = r.name or NameOf(id), lo = math.floor(lo), hi = math.ceil(hi), moments = ms,
                        pull = p }
                end
            end
        end
    end
    if not best then return nil end
    best.line = MomentLine(best.name, best.moments)
    if not best.line then return nil end
    best.title = Fit("Press " .. best.name)
    return best
end

-- A TOP-PLAYER MOMENT UNDER A DEATH, JUDGED ON THE DEATH'S OWN PULL
-- (owner's Sunday review, items 5 and 6): the first personal defensive of
-- the class list (the main one first) with a top players' moment at the
-- death or up to L.DEF_NEAR s before it (NS.TopDefMoments), the closest.
-- Whether you pressed it comes from that death's own snapshot (d.pressed,
-- d.tools), never from the last pull. d: a saved death; p: a pull on its
-- boss (the profile and your longest pull), the one shown when nil.
-- { sid, name, t, before, pressed, ready, line } or nil; line only when it
-- wasn't pressed and wasn't on cooldown: "Top players press Obsidian
-- Scales at 1:43, 8 s before. You didn't press it."
function NS.CoachDeathMoment(d, p)
    if type(d) ~= "table" or not tonumber(d.t) then return nil end
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    if type(p) ~= "table" or p.kind == "key" or SelectedIsKey() then return nil end
    local t = tonumber(d.t)
    local cls = type(p.specKey) == "string" and p.specKey:match("^([^:]+):")
    cls = cls and cls:upper():gsub("%s", "") or nil
    local okP, list = pcall((NS.MM and NS.MM.ClassPresetList) or function() return {} end, cls)
    for _, id in ipairs(okP and list or {}) do
        if Pressable(id) and not (NS.MM and NS.MM.IsExternalDefensive and NS.MM.IsExternalDefensive(id)) then
            local ms = NS.TopDefMoments(id, p, nil, { death = t })
            if ms then
                local m = ms[#ms]
                local name = NameOf(id)
                local out = { sid = id, name = name, t = m.t, before = math.floor(t) - math.floor(m.t) }
                for _, x in ipairs(type(d.pressed) == "table" and d.pressed or {}) do
                    if tonumber(x.sid) == id or (x.name and x.name == name) then out.pressed = true end
                end
                local okT, tools = pcall(NS.CoachResolveTools, d)
                for _, x in ipairs(okT and tools or {}) do
                    if tonumber(x.sid) == id or (x.name and x.name == name) then
                        if x.ready == true then out.ready = true elseif x.ready == false then out.ready = false end
                    end
                end
                if not out.pressed and out.ready ~= false then
                    out.line = Rich({ "Top players press ", S(name), " at ", S(Clock(m.t)), ", ",
                        S(out.before .. " s"), " before. You didn't press it." })
                end
                return out
            end
        end
    end
    return nil
end

-- WHEN TOP PLAYERS DEFEND ON THIS BOSS (Stay Alive's Deep dive, Dec 26):
-- the first personal defensive of the class list (the main one first)
-- with moments on this boss, and every moment inside your longest pull
-- here (NS.TopDefMoments). { sid, name, moments, reach } or nil.
function NS.CoachDefendMoments(p)
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    if type(p) ~= "table" or p.kind == "key" then return nil end
    local cls = type(p.specKey) == "string" and p.specKey:match("^([^:]+):")
    cls = cls and cls:upper():gsub("%s", "") or nil
    local okP, list = pcall((NS.MM and NS.MM.ClassPresetList) or function() return {} end, cls)
    for _, id in ipairs(okP and list or {}) do
        if Pressable(id) and not (NS.MM and NS.MM.IsExternalDefensive and NS.MM.IsExternalDefensive(id)) then
            local ms = NS.TopDefMoments(id, p)
            if ms then return { sid = id, name = NameOf(id), moments = ms, reach = NS.LongestPullOnBoss(p) } end
        end
    end
    return nil
end

-- the player's casting gaps over 3 s, to the first death (the client's
-- own counter, as NS.GapSpansToDeath clips it); judged against top
-- players' gaps over 3 s a minute (gap3Dist) only where GapCheck lists
-- the spec and every guard of NS.GapReference holds (ruling 007)
local GAP_WHY = {
    ["not checked for this spec"] = "Gaps are compared once Hindsight's gap count is checked for your spec.",
    ["not a boss pull"] = "Gaps are compared on raid bosses only.",
    ["pull too short"] = "Gaps are compared from 30 s alive.",
    ["pull counted under another gap rule"] = "This pull's gaps were counted the old way.",
    ["no range in the reference"] = "Top players' gaps aren't in the data for this boss yet.",
    ["mixed reference"] = "Top players' gaps aren't in the data for this build yet.",
    difficulty = "Top players' gaps are from another difficulty.",
    outcome = "Top players' gaps are from kills, and this pull was a wipe.",
    few = "Not enough top players' logs to compare gaps.",
    version = "Top players' gaps aren't in this version's data yet.",
    ["pull saved without its difficulty"] = "This pull was saved without its difficulty.",
}
-- the pull's own gaps over 3 s, to the first death, and the three longest
local function OwnGaps(p, stop)
    if not NS.GapSpansToDeath then return nil end
    local ok, list = pcall(NS.GapSpansToDeath, p, stop)
    if not ok or type(list) ~= "table" then return nil end
    local spans = {}
    for _, sp in ipairs(list) do
        if (tonumber(sp.len) or 0) > L.GAP_CUT then spans[#spans + 1] = { at = sp.at, len = sp.len } end
    end
    local longest = {}
    for _, sp in ipairs(spans) do longest[#longest + 1] = sp end
    table.sort(longest, function(x, y) if x.len ~= y.len then return x.len > y.len end return x.at < y.at end)
    while #longest > 3 do table.remove(longest) end
    return { spans = spans, longest = longest, died = tonumber(p.diedAt) ~= nil }
end

local function GapsBlock(b, p, rot, prof)
    if type(p) ~= "table" or (p.kind or "boss") ~= "boss" then return NotCompared(b, GAP_WHY["not a boss pull"]) end
    local stop = NS.CountedWindow and NS.CountedWindow(p) or (tonumber(p.duration) or 0)
    if stop < 30 then return NotCompared(b, GAP_WHY["pull too short"]) end
    local g, why = nil, nil
    if NS.GapReference then
        local ok, g0, w0 = pcall(NS.GapReference, prof, p, rot and rot.blended, nil)
        if ok then g, why = g0, w0 end
    end
    local d3 = type(prof) == "table" and prof.gap3Dist
    local reason = (not g) and (why or "not checked for this spec") or (g and g.withheld)
    if not reason and not (type(d3) == "table" and tonumber(d3[1]) and tonumber(d3[3])) then
        reason = "no range in the reference"
    end
    if reason then
        -- not compared (ruling 007 keeps it so until GapCheck lists the
        -- spec): the player's own gaps, in grey, nothing amber (task 12c
        -- round 2). A pull counted under another rule shows none.
        if reason == "pull counted under another gap rule" or (tonumber(p.gapRule) or 0) ~= NS.GAP_RULE then
            return NotCompared(b, GAP_WHY["pull counted under another gap rule"])
        end
        NotCompared(b, "Your own gaps. " .. (GAP_WHY[reason] or GAP_WHY.version))
        -- not checked for the spec: the grey chip says it, no line (owner's
        -- Sunday review, item 10: was "Your own gaps. Compared once
        -- Hindsight's gap count is checked for your spec.")
        if reason == "not checked for this spec" then b.line = nil end
        local own = OwnGaps(p, stop)
        if own and #own.spans > 0 then
            b.kind, b.gaps, b.stop, b.died, b.longest = "gaps", own.spans, stop, own.died, own.longest
        end
        return b
    end
    local own = OwnGaps(p, stop) or { spans = {}, longest = {}, died = false }
    local spans = own.spans
    local per = #spans / (stop / 60)
    local lo, hi = tonumber(d3[1]), tonumber(d3[3])
    b.kind, b.gaps, b.stop, b.died, b.longest = "gaps", spans, stop, own.died, own.longest
    local range = { " 8 in 10 top players: ", S(NS.Span(Rate(lo), Rate(hi))), " a minute; you ", S(Rate(per)), "." }
    if #spans == 0 then
        b.tone, b.chip = "green", "On track"
        b.line = Rich({ "You never went more than 3 s without casting." })
        b.gaps = nil
        return b
    end
    local said = Append({ "You went more than 3 s without casting ", S(NS.Plural(#spans, "time")), "." }, range)
    if per > hi then
        b.tone, b.chip = "amber", NS.Plural(#spans, "gap")
    else
        b.tone, b.chip = "green", "On track"
    end
    b.why = Rich(said)
    b.more = { Rich({ "A gap is time with nothing cast or channelled, counted to your death." }),
        Rich({ "Next pull, a cast in each gap over 3 s." }) }
    return b
end

local function UptimeBlock(b, p, prof)
    local t = type(prof) == "table" and prof.tank
    if not (t and type(t.mitigation) == "table" and next(t.mitigation)) then
        return NotCompared(b, "Top tanks' uptime isn't in the data for this boss.")
    end
    -- from your presses and each button's active time (NS.TankUptime,
    -- Dec 26): the game hides your buffs in combat, so nothing samples them
    local mine = NS.TankUptime and NS.TankUptime(p, prof)
    if type(mine) ~= "table" then
        -- (owner, Dec 29) six words shorter: a Heroic tank pull with every
        -- block drawn said 124 words of Quick Wins' 120
        return NotCompared(b, "The game hides your buffs in combat; uptime is compared after the next data update.")
    end
    -- top tanks' figure counted the same way (NS.TankUptimeRef, task 12d
    -- follow-up 1): a button without one isn't judged
    local rows, low, unjudged = {}, 0, 0
    for _, bid in ipairs(NS.KeysInOrder(t.mitigation)) do
        local ref = t.mitigation[bid]
        local rp, mp = NS.TankUptimeRef(ref, p), tonumber(mine[tostring(bid)])
        if mp and not rp then unjudged = unjudged + 1 end
        if rp and mp then
            local id = tonumber(bid)
            local r = { id = id, name = NameOf(id), mine = mp, typical = rp, state = (mp < rp) and "below" or "inside",
                uptime = true }
            if mp < rp then low = low + 1 end
            rows[#rows + 1] = r
        end
    end
    if #rows == 0 and unjudged > 0 then
        return NotCompared(b, "Top tanks' uptime, counted from their presses, doesn't match their logs yet,"
            .. " so it isn't judged.")
    end
    if #rows == 0 then return NotCompared(b, "No mitigation of yours was measured on this pull.") end
    table.sort(rows, function(x, y) if (x.state == "below") ~= (y.state == "below") then return x.state == "below" end
        return x.id < y.id end)
    b.rows, b.kind = rows, "uptime"
    local r = rows[1]
    local pct = function(x) return string.format("%d%%", math.floor(x * 100 + 0.5)) end
    if low > 0 then
        b.tone, b.chip = "amber", string.format("%d below typical", low)
        b.why = Rich({ "Top tanks keep ", S(r.name), " up ", S(pct(r.typical)), " of the time, typically. You: ", S(pct(r.mine)), "." })
    else
        b.tone, b.chip = "green", "On track"
        b.why = Rich({ "Your mitigation is up at least as much as top tanks' typical." })
    end
    b.more = { Rich({ "Yours and top tanks', both worked out from presses and how long each one lasts." }) }
    return b
end

-- a tank's block 1 (task 12c round 3): the uptime when it can be worked
-- out (NS.TankUptime), and how often the player pressed each mitigation button against top
-- tanks' 8 in 10. With no uptime the press rows fill the block alone.
-- Deep dive's "Do you stop casting?" asks the same as a healer's block 3,
-- for every role (the Deep dive cleanup, Dec 26)
function NS.CoachGapsBlock(p, rot, prof)
    local ok, b = pcall(GapsBlock, { n = 0 }, p, rot, prof)
    return ok and b or nil
end

local function MitigationBlock(b, p, prof, rot, buttons)
    local up = UptimeBlock({ n = b.n, head = b.head }, p, prof)
    local press, pressBelow = {}, 0
    if not CastingWait(rot, U) then
        press, pressBelow = BoardRates(rot, function(r) return CoreRow(r) and buttons[tonumber(r.id)] == true end)
    end
    if #press == 0 then
        for k, v in pairs(up) do b[k] = v end
        return b
    end
    local upRows = (up.tone ~= "grey") and up.rows or {}
    local upLow = 0
    for _, r in ipairs(upRows) do if r.state == "below" then upLow = upLow + 1 end end
    local rows = {}
    for _, r in ipairs(upRows) do rows[#rows + 1] = r end
    for _, r in ipairs(press) do if #rows < L.BOARD_ROWS then rows[#rows + 1] = r end end
    b.rows, b.kind, b.below = rows, "rates", upLow + pressBelow
    b.link = (#upRows > 0) and "See uptime" or "See every cast"
    local T = (tonumber(rot.window) or 0) / 60
    local counted = Rich({ "Presses counted over ", S(Clock(rot.window or 0)),
        (rot.windowKind == "death") and ", to your death." or ", the whole pull." })
    local upMore = (up.tone == "grey") and up.line or Rich({ "Uptime, yours and top tanks', both worked out from presses and how long each one lasts." })
    if upLow > 0 then
        b.tone = "amber"
        b.chip = (pressBelow > 0) and string.format("%d below", upLow + pressBelow) or string.format("%d below typical", upLow)
        b.why = up.why
        b.more = { upMore, counted }
    elseif pressBelow > 0 then
        local r = press[1]
        b.tone, b.chip = "amber", string.format("%d below", pressBelow)
        b.why = Rich({ "Top tanks press these about as often as they can. You pressed ", S(r.name), " ", S(Rate(r.mine)),
            " times a minute; 8 in 10 of them ", S(NS.Span(Rate(r.lo), Rate(r.hi))), "." })
        b.more = { counted, Rich({ "Over that time, one more press of ", S(r.name), " is ", S(Rate(T > 0 and 1 / T or 0)),
            " a minute." }), upMore }
    else
        b.tone, b.chip = "green", "On track"
        local parts = {}
        for i = 1, math.min(3, #press) do
            if i > 1 then parts[#parts + 1] = (i == math.min(3, #press)) and " and " or ", " end
            parts[#parts + 1] = S(press[i].name)
        end
        parts[#parts + 1] = (#press == 1) and " is pressed as often as top tanks press it."
            or " are pressed as often as top tanks press them."
        b.why = Rich(parts)
        b.more = { counted, upMore }
    end
    return b
end

-- Everything Quick Wins shows in Focus. nil only when it can't run.
function NS.CoachBoard(inputs)
    local c = inputs or {}
    local rot = c.rot
    if not inputs then rot = RotInputs() end
    local role = c.role or Role(rot)
    local p = c.pull
    if not inputs then p = NS.SelectedPull and NS.SelectedPull() or nil end
    local isKey = (type(rot) == "table" and rot.kind == "key") or (type(p) == "table" and p.kind == "key")
    U = isKey and "key" or "pull"
    local ct = c.timing
    if not inputs and NS.CooldownTiming then
        local okT, t0 = pcall(NS.CooldownTiming)
        ct = okT and t0 or nil
    end
    local prof = c.prof
    if not inputs and NS.MyProfile then
        local okP, p0 = pcall(NS.MyProfile)
        prof = okP and p0 or nil
    end
    local B = BOARD[role] or BOARD.DAMAGER
    local out = { role = role, unit = U, blocks = {} }
    -- card 2's rows: the Deep dive timeline's (owner, Dec 27), from the
    -- handed-in pull, data and windows when the caller gives them
    local tl = c.timeline
    if tl == nil and NS.CooldownTimeline then
        local okL, t1
        if inputs then
            if type(p) == "table" then okL, t1 = pcall(NS.CooldownTimeline, p, prof or {}, ct or false) end
        else
            okL, t1 = pcall(NS.CooldownTimeline)
        end
        tl = okL and t1 or nil
    end
    local cdWhat = { who = (role == "TANK") and "Top tanks" or "Top players",
        whoLow = (role == "TANK") and "top tanks" or "top players", none = "No cooldown of a minute or more on this pull.",
        noData = "No cooldown data for this boss yet.",
        noWindow = "On this boss, top players don't press these at set times." }
    local len = type(p) == "table" and (NS.CountedWindow and NS.CountedWindow(p) or tonumber(p.duration)) or nil
    out.top = string.format("%s: judged on %s.", B.who, B.on)
        .. (len and string.format(" Last %s, %s.", U, Clock(len)) or "")
    local function block(n) return { n = n, head = B.heads[n] } end
    if role == "HEALER" then
        out.blocks[1] = RatesBlock(block(1), rot, ReadyCast, { lead = "Top players cast these whenever they're ready.",
            none = "No spell here that top players press whenever it's ready.",
            try = function(r) return "Next pull, press " .. r.name .. " whenever it's ready." end })
        out.blocks[1].link, out.blocks[1].tab = "See every cast", "EXECUTION"
        out.blocks[2] = CooldownsBlock(block(2), tl, rot, cdWhat)
        out.blocks[3] = GapsBlock(block(3), p, rot, prof)
        out.blocks[3].link, out.blocks[3].tab = "See the gaps", "EXECUTION"
    elseif role == "TANK" then
        local notDamage = TankNotDamage(p, prof)
        out.blocks[1] = MitigationBlock(block(1), p, prof, rot, TankButtons(p, prof))
        out.blocks[1].link, out.blocks[1].tab = out.blocks[1].link or "See uptime", "EXECUTION"
        out.blocks[2] = CooldownsBlock(block(2), tl, rot, cdWhat)
        out.blocks[3] = RatesBlock(block(3), rot, function(r) return CoreRow(r) and not notDamage[tonumber(r.id)] end,
            { lead = "Top tanks cast these about as often as you can.",
            none = "No core spell to compare on this pull." })
        out.blocks[3].link, out.blocks[3].tab = "See every cast", "EXECUTION"
    else
        out.blocks[1] = RatesBlock(block(1), rot, CoreRow, { lead = "Top players fit these in every time they come back.",
            none = "No core spell to compare on this pull." })
        out.blocks[1].link, out.blocks[1].tab = "See every cast", "EXECUTION"
        out.blocks[2] = CooldownsBlock(block(2), tl, rot, cdWhat)
        out.blocks[3] = NotCompared(block(3), "Hindsight can't see damage per target yet.")
    end
    out.blocks[2].link, out.blocks[2].tab = "See the timeline", "EXECUTION"
    local okT2, tal = pcall(QuickTalents, rot)
    out.talents = okT2 and tal or { wait = "Talents are compared when there is data for this boss", missing = {}, extra = {} }
    return out
end

-- ============================================================
-- YOUR PLAN FOR NEXT PULL (spec research, Dec 25)
-- ============================================================
--
-- The spec's kept cooldown windows (prof.cdWindows: each window's start)
-- and its defensives' moments (NS.TopDefMoments: inside your longest pull
-- on this boss), one line per window (NS.PlanWindows: a moment inside a
-- kept window of its spell is that window), for this boss, on their own
-- difficulty, as plain lines in time order: "2:10 Zephyr". Presses in the
-- same second share a line; a spell is named once a line. Each press keeps
-- its own time (follow-up 2 to the Dec 26 fixes): presses within 3 s used
-- to join a line at the first one's time, so the plan said Obsidian
-- Scales at 2:10 (Zephyr's) while every other screen said 2:11. A window that starts before the pull isn't a
-- line (there's no time to write). Phase 1 only: when the boss has a phase
-- change (prof.phases: the first after phase 1, top players' median), a
-- line at or after it is left out, and the plan says so. Draft until
-- tested in game. p and prof can be handed in (harness_specresearch).
--   lines   { { t = seconds, ids = { spell id, ... } }, ... }
--   cut     lines were left out after the first phase change
--   phaseAt that change, or nil
--   encID, diffName, boss
local PLAN_DIFF = { lfr = 17, normal = 14, heroic = 15, mythic = 16 }
local function FirstPhaseChange(prof)
    local first
    for k, v in pairs(type(prof.phases) == "table" and prof.phases or {}) do
        local sec = type(v) == "table" and tonumber(v.sec) or nil
        if tostring(k) ~= "1" and sec and sec > 0 and (not first or sec < first) then first = sec end
    end
    return first
end
-- TOP PLAYERS' WINDOWS ON THIS BOSS, AS THE PLAN AND THE TIMELINE SHOW
-- THEM (screenshot fix 2, Dec 26). The plan said Time Dilation at 0:59 and
-- again at 1:25 while the timeline drew one box, 0:59 to 1:28: it took the
-- kept window's start and, apart, the moment top players press it inside
-- that same window. One list for both now:
--   window   a kept window (prof.cdWindows): { id, a, b, t = a }; a = -1
--            before the pull (the plan has no time to write for it)
--   moment   a defensive's moment (NS.TopDefMoments): { id, a = t - 3,
--            b = t + 3, t, moment = true }, unless a kept window of the
--            same spell holds it: that window is the same use
-- Each only on its own difficulty. In time order. Returns the list, the
-- windows' profile (its phases) and the data's difficulty id. p and prof
-- can be handed in (harness_specresearch, harness_dec26).
L.PLAN_HALF = 3       -- a press "at" a moment: within 3 s of it (bighits.py)
function NS.PlanWindows(p, prof)
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    if type(p) ~= "table" or p.kind == "key" then return nil end
    if prof == nil and NS.MyProfile then
        local key
        prof, key = NS.MyProfile()
        if p.specKey and key and tostring(p.specKey) ~= tostring(key) then return nil end
    end
    if type(prof) ~= "table" then return nil end
    local diff = tonumber(p.difficultyID)
    local out = {}
    -- the benchmark on (task 14): the windows and moments of the pull's own
    -- difficulty when that data exists, else Mythic's
    local wp = NS.OwnDiffProfile and NS.OwnDiffProfile(p, "cdWindows") or prof
    local mp = NS.OwnDiffProfile and NS.OwnDiffProfile(p, "defMoments") or prof
    local dataDiff
    local spans = {}
    local wd = type(wp.cdWindowsDiff) == "string" and PLAN_DIFF[wp.cdWindowsDiff:lower()] or nil
    if wd and NS.DiffMatches(diff, wd) then
        dataDiff = wd
        -- the windows task 12 judges, and no other (owner, Dec 27, after
        -- 804b4f4: NS.WindowTimed)
        local worn = NS.WornOnUse and NS.WornOnUse() or nil
        for _, w in ipairs(type(wp.cdWindows) == "table" and wp.cdWindows or {}) do
            local id, a, b = tonumber(w[1]), tonumber(w[2]), tonumber(w[3])
            if id and a and b and (not NS.WindowTimed or NS.WindowTimed(id, p, wp, worn)) then
                -- a raid-wide cooldown on a damage dealer or a tank: its box
                -- stays on the timeline, never a plan line (owner, Dec 27,
                -- after ac448c7: the raid's note holds assignments)
                out[#out + 1] = { id = id, a = a, b = b, t = a,
                    raidWide = NS.RaidWideRow and NS.RaidWideRow(id, p, wp) or nil }
                spans[id] = spans[id] or {}
                spans[id][#spans[id] + 1] = { a, b }
            end
        end
    end
    local md = type(mp.defMomentsDiff) == "string" and PLAN_DIFF[mp.defMomentsDiff:lower()] or nil
    if md and NS.DiffMatches(diff, md) then
        dataDiff = dataDiff or md
        -- the moments every screen names (NS.TopDefMoments, screenshot fix 1)
        for sid in pairs(type(mp.defMoments) == "table" and mp.defMoments or {}) do
            local id = tonumber(sid)
            -- only a button you have (owner, Dec 27, after ac448c7)
            if id and NS.HasButton and not NS.HasButton(id, p) then id = nil end
            for _, m in ipairs(id and NS.TopDefMoments(id, p, mp) or {}) do
                local held = false
                for _, sp in ipairs(spans[id] or {}) do
                    if m.t >= sp[1] and m.t <= sp[2] then held = true end
                end
                if not held then
                    out[#out + 1] = { id = id, a = math.max(0, m.t - L.PLAN_HALF), b = m.t + L.PLAN_HALF, t = m.t,
                        moment = true, pct = m.pct, raidWide = NS.RaidWideRow and NS.RaidWideRow(id, p, mp) or nil }
                end
            end
        end
    end
    table.sort(out, function(x, y) if x.t ~= y.t then return x.t < y.t end return x.id < y.id end)
    return out, wp, dataDiff
end

function NS.NextPullPlan(p, prof, encID)
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    if type(p) ~= "table" or p.kind == "key" then return nil end
    if prof == nil and NS.MyProfile then
        local key
        prof, key = NS.MyProfile()
        if p.specKey and key and tostring(p.specKey) ~= tostring(key) then return nil end
    end
    if type(prof) ~= "table" then return nil end
    local diff = tonumber(p.difficultyID)
    -- one line per window, from the windows the timeline shows (fix 2)
    local list, wp, dataDiff = NS.PlanWindows(p, prof)
    wp = wp or prof
    local items = {}
    for _, w in ipairs(list or {}) do
        -- never a raid-wide cooldown's line for a damage dealer or a tank
        -- (owner, Dec 27, after ac448c7); a healer keeps theirs
        if w.a >= 0 and not w.raidWide then items[#items + 1] = { t = w.t, id = w.id } end
    end
    if not items[1] then return nil end
    table.sort(items, function(x, y) if x.t ~= y.t then return x.t < y.t end return x.id < y.id end)
    -- diffName the pull's (the note's header), dataName the data's: Mythic
    -- with the benchmark on and no data on the pull's own (task 14)
    local out = { lines = {}, cut = false, phaseAt = FirstPhaseChange(wp) or FirstPhaseChange(prof),
        encID = encID or p.encounterID or p.encID, diffName = NS.DifficultyName and NS.DifficultyName(diff) or nil,
        dataName = NS.DifficultyName and NS.DifficultyName(dataDiff or diff) or nil }
    for _, it in ipairs(items) do
        if out.phaseAt and it.t >= out.phaseAt then
            out.cut = true
        else
            local line = out.lines[#out.lines]
            if not line or Clock(it.t) ~= Clock(line.t) then
                line = { t = it.t, ids = {}, seen = {} }
                out.lines[#out.lines + 1] = line
            end
            if not line.seen[it.id] then
                line.seen[it.id] = true
                line.ids[#line.ids + 1] = it.id
            end
        end
    end
    for _, line in ipairs(out.lines) do line.seen = nil end
    if not out.lines[1] then return nil end
    return out
end

-- the plan as lines to read, and as a personal note in each format:
--   MRT   {time:2:10} {spell:363916} {spell:374227}
--   NSRT  EncounterID:<id>;Difficulty:Mythic;Name:<boss>;
--         time:130;ph:1;tag:<player name>;spellid:363916;
function NS.PlanText(plan)
    local out = {}
    for _, line in ipairs(plan and plan.lines or {}) do
        local names = {}
        for _, id in ipairs(line.ids) do
            names[#names + 1] = (NS.SpellName and NS.SpellName(id)) or ("spell " .. tostring(id))
        end
        out[#out + 1] = Clock(line.t) .. " " .. table.concat(names, ", ")
    end
    return out
end
function NS.PlanNote(plan, format, player, boss)
    if not (plan and plan.lines and plan.lines[1]) then return "" end
    local out = {}
    if format == "nsrt" then
        out[1] = string.format("EncounterID:%s;Difficulty:%s;Name:%s;", tostring(plan.encID or "?"),
            tostring(plan.diffName or "Mythic"), tostring(boss or "?"))
        for _, line in ipairs(plan.lines) do
            for _, id in ipairs(line.ids) do
                out[#out + 1] = string.format("time:%d;ph:1;tag:%s;spellid:%d;", math.floor(line.t), tostring(player or "?"), id)
            end
        end
    else
        for _, line in ipairs(plan.lines) do
            local parts = { "{time:" .. Clock(line.t) .. "}" }
            for _, id in ipairs(line.ids) do parts[#parts + 1] = "{spell:" .. tostring(id) .. "}" end
            out[#out + 1] = table.concat(parts, " ")
        end
    end
    return table.concat(out, "\n")
end
