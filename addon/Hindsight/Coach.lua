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
    NIGHT_GAP = 6 * 3600,  -- no pull this long: the next is a night's first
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
        basis = TopPlayers(c.rot), tab = "EXECUTION", spellID = r.id,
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

-- 4: a core ability is undercast; damage dealers only
local function CastFix(r, c)
    if r.perFight then return nil end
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
        basis = TopPlayers(c.rot), tab = "EXECUTION", spellID = r.id,
    }
end

R[4] = function(c)
    if c.role ~= "DAMAGER" then return nil end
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
    local n, least = 0, nil
    for _, m in ipairs(diff.missing or {}) do
        local k = tonumber(m.count) or 0
        if k / of >= L.TALENT_SHARE then
            n = n + 1
            if not least or k < least then least = k end
        end
    end
    return { n = n, least = least, of = of }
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
        c.deaths, c.follow = DeathInputs()
        c.rot = RotInputs()
    end
    c.role = c.role or Role(c.rot)
    if not c.unit then
        local key = (c.rot and c.rot.kind == "key") or (c.deaths and c.deaths.isKey)
            or (not inputs and SelectedIsKey())
        c.unit = key and "key" or "pull"
    end
    c.below = c.below or BelowRows(c.rot)
    local found = {}
    for rung = 1, 6 do
        local fn = R[rung]
        local ok, item = pcall(fn or function() end, c)
        if ok and type(item) == "table" then found[#found + 1] = item end
    end
    if c.follow then found = NS.CoachApplyFollow(found, c.follow) end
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
    local onTrack = head.rung == 7 and head.compared
    local label = head.fixed and "Fixed"
        or (head.rung == 7 and (onTrack and "On track" or ("Last " .. unit)) or ("For next " .. unit))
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
    for _, tool in ipairs(type(d.tools) == "table" and d.tools or {}) do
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
    local okK, key, rec, sel = pcall(NS.SelectedDeathKey)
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

-- Everything Stay Alive shows in Focus, worked out here so the screen
-- chooses nothing (as Coach Summary):
--   unit      "pull" or "key"
--   summary   the deaths that mattered (MM.BuildEncounterSummary / BuildRunSummary)
--   top       the top card: the coach's death fix, worded and followed up
--             as on Coach Summary; else the top named counted cause
--   last      { d, ago, cause, hits, defensives }: the newest counted death
--   lost      deaths after the pull (a key: the fight) was already lost
function NS.CoachSurvival()
    local out = { unit = SelectedIsKey() and "key" or "pull" }
    local deaths, follow = DeathInputs()
    local s = deaths and deaths.summary
    out.summary = s
    if not s then return out end
    out.lost = tonumber(s.lostDeaths) or 0
    out.counted = tonumber(s.countedDeaths) or 0
    out.total = tonumber(s.totalDeaths) or 0
    for _, it in ipairs(NS.Coach({ deaths = deaths, follow = follow, below = {}, role = "DAMAGER", unit = out.unit })) do
        if it.tab == "SURVIVAL" then out.top = it; break end
    end
    if not out.top then
        for _, row in ipairs(s.countedClusters or {}) do
            local name = Cause(row)
            if name then
                out.top = { id = "SURVIVAL:top:" .. name, rung = 0, top = true, cause = name, tab = "SURVIVAL",
                    title = Fit("Watch for " .. name),
                    proof = string.format("%d of your %d counted deaths", row.n or 0, out.counted),
                    check = "Deaths to " .. name, basis = OWN_DEATHS }
                break
            end
        end
    end
    local d, ago = LastCountedDeath()
    if d then
        local hits = {}
        -- THE GAME SAVES THEM NEWEST FIRST: the killing blow is recap[1].
        -- Put in the order they landed, by their own times when both ends
        -- have one, so the last four are the four before the death.
        local saved = type(d.recap) == "table" and d.recap or {}
        local recap, n = {}, #saved
        local a, b = n > 0 and type(saved[1]) == "table" and tonumber(saved[1].ts),
            n > 0 and type(saved[n]) == "table" and tonumber(saved[n].ts)
        local oldestFirst = a and b and a < b
        -- "-2.4s": how long before the killing blow each one landed
        local last = a and b and math.max(a, b)
        local function Ago(ts)
            ts = tonumber(ts)
            if not (last and ts) or last - ts > 60 then return nil end
            return string.format("%s%.1fs", last - ts >= 0.05 and "-" or "", last - ts)
        end
        for i = 1, n do recap[i] = oldestFirst and saved[i] or saved[n - i + 1] end
        for i = math.max(1, #recap - 3), #recap do
            local e = recap[i]
            if type(e) == "table" then
                hits[#hits + 1] = { name = e.name or (e.sid and ("Spell " .. tostring(e.sid))) or "?",
                    src = e.src, amt = tonumber(e.amt), hp = tonumber(e.hp), icon = e.icon, sid = e.sid,
                    ago = Ago(e.ts) }
            end
        end
        local MM = NS.MM
        out.last = { d = d, ago = ago, t = tonumber(d.t) or 0,
            cause = (MM and MM.CauseName and MM.CauseName(d)) or d.spellName or d.cause,
            hits = hits, defensives = NS.CoachDefensives(d) }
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
                out.top = copy
            end
        end
    end
    return out
end
NS.CoachClock = Clock

-- NS.Coach's items, with the follow-up applied: "fixed" first, once;
-- the current fix kept in front while it is being followed; a fix that
-- was done or is resting left out.
function NS.CoachApplyFollow(found, st)
    local out = {}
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
    for _, it in ipairs(found) do
        local skip = it.cause and (st.done[it.cause] or st.rested[it.cause]
            or (cur and it.cause == cur.cause) or (st.fixed and it.cause == st.fixed.cause))
        if not skip then out[#out + 1] = it end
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
--            cooldowns first, then rung 4's casts (damage dealers only;
--            healers and tanks get cooldowns only). `good` counts what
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

local function QuickCasting(rot, role, unit)
    local out = { fixes = {}, good = 0 }
    out.wait = CastingWait(rot, unit)
    if out.wait then return out end
    out.compared = true
    local c = { rot = rot, role = role, unit = unit }
    local below = BelowRows(rot)
    for _, r in ipairs(below) do
        if #out.fixes >= QW_FIXES then break end
        local it = CooldownFix(r, c)
        if it then out.fixes[#out.fixes + 1] = it end
    end
    if role == "DAMAGER" then
        for _, r in ipairs(below) do
            if #out.fixes >= QW_FIXES then break end
            local it = CastFix(r, c)
            if it then out.fixes[#out.fixes + 1] = it end
        end
    end
    local g = NS.ExecutionGroups and NS.ExecutionGroups(rot, true) or {}
    for _, k in ipairs({ "inside", "above" }) do
        for _, r in ipairs(g[k] or {}) do
            if role == "DAMAGER" or r.perFight then out.good = out.good + 1 end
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
    q.casting = QuickCasting(rot, role, unit)
    q.talents = QuickTalents(rot)
    local t = q.talents
    local talentsJudged = not t.wait and not t.optional
    q.nothing = #q.casting.fixes == 0 and (not talentsJudged or #t.missing == 0)
        and (q.casting.compared or talentsJudged) and true or false
    return q
end
