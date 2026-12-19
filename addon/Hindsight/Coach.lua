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
-- talent findings (NS.Priorities). NS.Priorities stays as it is, for
-- Deep dive. No item ever says "I don't know", "not compared" or "too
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
    NIGHT_GAP = 6 * 3600,  -- no pull this long: the next is a night's first
    ITEMS = 3,             -- the headline and two more
}
NS.COACH_LIMITS = L

local function Words(s)
    local n = 0
    for _ in tostring(s or ""):gmatch("%S+") do n = n + 1 end
    return n
end
NS.CoachWords = Words

local function Clock(t)
    t = math.max(0, math.floor((tonumber(t) or 0) + 0.5))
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
local function DeathInputs()
    local MM = NS.MM
    if not (MM and NS.SelectedDeathKey) then return nil end
    local okK, key, rec, sel = pcall(NS.SelectedDeathKey)
    if not okK or not key then return nil end
    if sel and sel.kind == "dungeon" then
        if not MM.BuildRunSummary then return nil end
        local ok, s = pcall(MM.BuildRunSummary, key)
        if not ok or not s then return nil end
        local runs = MM.Hist and MM.Hist().runs and MM.Hist().runs[key]
        local lastRun = runs and runs.runs and runs.runs[#runs.runs]
        local last = lastRun and MM.RunDeathsThatMattered and MM.RunDeathsThatMattered(lastRun) or {}
        return { summary = s, lastCounted = last }
    end
    if not MM.BuildEncounterSummary then return nil end
    local ok, s = pcall(MM.BuildEncounterSummary, rec or key)
    if not ok or not s then return nil end
    local pulls = (rec and rec.pulls) or (MM.Hist and MM.Hist().encounters[key] or {}).pulls or {}
    local lastPull = pulls[#pulls]
    local sizeKey = (rec and rec.difficultyID) and (tostring(key) .. "-" .. rec.difficultyID) or key
    local last = (lastPull and MM.PullDeathsThatMattered) and MM.PullDeathsThatMattered(lastPull, sizeKey) or {}
    return { summary = s, lastCounted = last }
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
    return rot.difficultyID ~= nil and rot.refDifficultyID ~= nil
        and rot.difficultyID == rot.refDifficultyID
end

local function TopPlayers(rot)
    if rot and rot.refDifficulty and (rot.kind or "boss") ~= "key" then
        return "Top players on " .. rot.refDifficulty
    end
    return "Top players' keys"
end
local OWN_DEATHS = "Your own deaths"

-- ---- the rungs; each returns an item or nil ------------------------------
local R = {}

-- 1, 2: one thing keeps killing you
local function Repeat(dx)
    local s = dx and dx.summary
    local top = s and s.countedRecent and s.countedRecent[1]
    if not (top and (top.n or 0) >= L.REPEAT_DEATHS) then return nil end
    local name = Cause(top)
    if not name then return nil end
    return top, name, s.countedRecentOf or L.RECENT_DEATHS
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
R[3] = function(c)
    if not (SameDifficulty(c.rot) and AliveEnough(c)) then return nil end
    for _, r in ipairs(c.below) do
        if r.perFight and ((tonumber(r.theirUses) or 0) - (r.mineUses or 0)) >= L.COOLDOWN_SHORT then
            local n = r.mineUses or 0
            return {
                id = "EXECUTION:cooldown:" .. tostring(r.id or r.name), rung = 3,
                title = Fit("Use " .. r.name .. " more"),
                proof = string.format("You used it %d %s; top players %.0f or more", n,
                    n == 1 and "time" or "times", tonumber(r.loUses) or 0),
                check = "Uses of " .. r.name,
                basis = TopPlayers(c.rot), tab = "EXECUTION", spellID = r.id,
            }
        end
    end
    return nil
end

-- 4: a core ability is undercast; damage dealers only
R[4] = function(c)
    if c.role ~= "DAMAGER" then return nil end
    if not (SameDifficulty(c.rot) and AliveEnough(c)) then return nil end
    for _, r in ipairs(c.below) do
        if not r.perFight then
            return {
                id = "EXECUTION:cast:" .. tostring(r.id or r.name), rung = 4,
                title = Fit("Cast " .. r.name .. " more"),
                proof = string.format("%.1f a minute; top players %.1f or more",
                    tonumber(r.mine) or 0, tonumber(r.p10) or 0),
                check = "Casts of " .. r.name .. " a minute",
                basis = TopPlayers(c.rot), tab = "EXECUTION", spellID = r.id,
            }
        end
    end
    return nil
end

-- 5: you died early on the last pull (it has a counted death)
R[5] = function(c)
    local d = c.deaths and c.deaths.lastCounted and c.deaths.lastCounted[1]
    if not d then return nil end
    local name = Cause({ name = d.spellName or d.cause })
    if not name then
        -- the recap didn't say what killed you (hidden, or a trash
        -- death): the time is still true, and "nothing stands out"
        -- after a death would not be
        return {
            id = "SURVIVAL:early:" .. Clock(d.t), rung = 5,
            title = "Stay alive past " .. Clock(d.t),
            proof = "You died at " .. Clock(d.t) .. " on the last pull",
            check = "Time alive on the next pull",
            basis = OWN_DEATHS, tab = "SURVIVAL",
        }
    end
    return {
        id = "SURVIVAL:early:" .. name, rung = 5,
        title = Fit("Watch for " .. name),
        proof = "It killed you at " .. Clock(d.t) .. " on the last pull",
        check = "Deaths to " .. name,
        basis = OWN_DEATHS, tab = "SURVIVAL", cause = name,
    }
end

-- 6: talents most top players take, on your difficulty
R[6] = function(c)
    if not SameDifficulty(c.rot) then return nil end
    local okD, diff = pcall(NS.BuildDiff or function() end)
    if okD and type(diff) == "table" and diff.tooFew then return nil end
    local ok, list = pcall(NS.Priorities or function() return {} end)
    if not ok or type(list) ~= "table" then return nil end
    local n, least, of = 0, nil, nil
    for _, f in ipairs(list) do
        local k, m = tonumber(f.agree) or 0, tonumber(f.samples) or 0
        if type(f.id) == "string" and f.id:find("^BUILD:take:") and m > 0 and k / m >= L.TALENT_SHARE then
            n = n + 1
            if not least or k < least then least, of = k, m end
        end
    end
    if n == 0 then return nil end
    return {
        id = "BUILD:talents", rung = 6,
        title = string.format("Check %d %s", n, n == 1 and "talent" or "talents"),
        proof = (least == of) and string.format("All %d top players take %s", of, n == 1 and "it" or "each")
            or string.format("At least %d of %d top players take %s", least, of, n == 1 and "it" or "each"),
        check = "Talents on the next pull",
        basis = TopPlayers(c.rot), tab = "BUILD",
    }
end

-- 7: none of these
R[7] = function(c)
    local basis = OWN_DEATHS
    if SameDifficulty(c.rot) then basis = TopPlayers(c.rot) .. ", and " .. OWN_DEATHS:lower() end
    return {
        id = "OVERVIEW:none", rung = 7,
        title = "Keep going. Nothing stands out.",
        proof = "No death, cast or talent pattern to work on",
        check = "The next pull",
        basis = basis, tab = "OVERVIEW",
    }
end
NS.COACH_RUNGS = R   -- harness_coach removes one at a time

-- before the first pull of a night, talents come first: that is when
-- they can be changed
local function NightsFirst()
    local lp = HindsightCharDB and HindsightCharDB.lastPull
    local at = lp and tonumber(lp.savedAt)
    if not at or type(time) ~= "function" then return false end
    return (time() - at) >= L.NIGHT_GAP
end

-- The inputs can be handed in (harness_coach); otherwise they are read.
function NS.Coach(inputs)
    local c = inputs or {}
    if not inputs then
        c.deaths = DeathInputs()
        c.rot = RotInputs()
    end
    c.role = c.role or Role(c.rot)
    c.below = c.below or BelowRows(c.rot)
    local found = {}
    for rung = 1, 6 do
        local fn = R[rung]
        local ok, item = pcall(fn or function() end, c)
        if ok and type(item) == "table" then found[#found + 1] = item end
    end
    -- one cause, one item: rung 2 restates rung 1; rung 5 restates either
    local out, causes = {}, {}
    local talentFirst = (inputs and inputs.nightsFirst) or (not inputs and NightsFirst())
    if talentFirst then
        for i, it in ipairs(found) do
            if it.rung == 6 then table.remove(found, i); table.insert(found, 1, it); break end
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
