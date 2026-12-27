-- Hindsight Mitigation.lua
--
-- The death recap carries no health and no absorb data, so mitigation
-- cannot be reconstructed from it. But an addon can still see its own
-- casts and its own auras - so we record when a tracked defensive went
-- out and how long it lasted, and overlay that window on the death chart.
--
-- The recap timestamps are wall-clock (time()), while cast events give
-- GetTime(), so an offset is captured once and used to convert.

local ADDON_NAME, NS = ...

local MAX_LOG = 60
NS.MIT_LOG_MAX = MAX_LOG   -- MM_Core: a full log may have dropped a cast
NS.MitLog = NS.MitLog or {}

local clockOffset = 0
local function NowEpoch()
    return GetTime() + clockOffset
end

local Call = NS.Call   -- shared helper, defined in Theme.lua

-- Items fire UNIT_SPELLCAST_SUCCEEDED with their use-effect spell ID,
-- not the item ID, so the tracked-item list needs a mapping. Built
-- lazily and invalidated whenever the list length changes - cheap, and
-- correct enough for a picker that changes a few times a night.
local itemSpells, itemSpellsFor = nil, nil
-- Key on the CONTENTS, not the count. Swapping one tracked item for
-- another leaves the length unchanged, so the stale map survived and
-- the new item silently never registered for the rest of the session.
-- Compared item by item against a copy (owner's performance task, Dec
-- 27): the joined string this built was new on every cast.
local function SameItems(items)
    if not itemSpellsFor or #itemSpellsFor ~= #items then return false end
    for i = 1, #items do
        if itemSpellsFor[i] ~= items[i] then return false end
    end
    return true
end
local function ItemUseSpells(items)
    if itemSpells and SameItems(items) then return itemSpells end
    itemSpells, itemSpellsFor = {}, {}
    for i = 1, #items do itemSpellsFor[i] = items[i] end
    for _, iid in ipairs(items) do
        -- GetItemSpell returns (spellName, spellID); nil on cache miss,
        -- in which case the next cast rebuilds and usually hits
        local sn1, sid = Call(C_Item and C_Item.GetItemSpell, iid)
        if not sid then sn1, sid = Call(GetItemSpell, iid) end
        if not sid then itemSpellsFor = nil end  -- cache miss: retry next cast
        if sid then itemSpells[sid] = true end
    end
    return itemSpells
end

-- ONE FUNCTION, NOT ONE PER AURA.
--
-- Both aura scans below read a.spellId behind a pcall, and both used to
-- build a fresh closure to do it. The uptime ticker runs at 0.2s and
-- walks up to 40 slots, so that was up to two hundred closures a
-- second for the length of a fight, all of them garbage, to read one
-- field. Hoisted here it allocates nothing and the semantics are
-- identical: pcall still catches a table that will not answer to
-- spellId, which is the only reason the pcall is there.
local function AuraSpellID(a) return a.spellId end

local NONE = {}   -- read-only: an empty list without a new table per cast
local function TrackedDefensive(sid)
    local c = MythicMirrorCharDB
    if not c then return false end
    for _, v in ipairs(c.defensives or NONE) do
        if v == sid then return true end
    end
    -- Healthstones and potions are the windows a player most wants to
    -- see on the chart; they live in defItems, not defensives
    if ItemUseSpells(c.defItems or NONE)[sid] then return true end
    return false
end

-- Find one of the player's auras BY ENUMERATION.
--
-- C_UnitAuras.GetPlayerAuraBySpellID(192081) returns nil on a live
-- 12.1 client while GetAuraDataByIndex lists that exact aura, by that
-- exact id, on the same character in the same second - confirmed by
-- watching it land three times. The by-id call does not raise and does
-- not report a secret value; it simply does not find it.
--
-- Everything here used to go through the by-id call, which made "the
-- buff is not up" and "this API cannot see it" the same answer. The
-- mitigation sampler ran for 104 seconds of combat and reported 0%
-- uptime against a reference of 94% because of it.
--
-- Enumeration costs a handful of calls instead of one and is what the
-- client actually answers. Returns the aura table, or nil, plus a
-- reason when the client refused outright.
function NS.FindPlayerAura(sid)
    local idx = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if type(idx) ~= "function" then return nil, "no aura API" end
    sid = tonumber(sid)
    if not sid then return nil end
    for i = 1, 40 do
        local ok, a = pcall(idx, "player", i, "HELPFUL")
        if not ok then
            return nil, tostring(a):gsub("\n.*", "")
        end
        if a == nil then break end
        local ok2, got = pcall(AuraSpellID, a)
        if ok2 and got == sid then return a end
    end
    return nil
end

-- how long the buff actually lasts, read from the aura once it is up
local function ResolveDuration(entry, sid)
    local data = NS.FindPlayerAura(sid)
    if type(data) ~= "table" then return end
    local ok, expires = pcall(function() return data.expirationTime end)
    if ok and type(expires) == "number" and expires > 0 then
        entry.stop = expires + clockOffset
        entry.measured = true
    end
end

local function Record(sid)
    local name = Call(C_Spell and C_Spell.GetSpellName, sid) or ("spell " .. sid)
    local entry = {
        sid = sid, name = name,
        icon = (NS.SpellTexture and NS.SpellTexture(sid)) or 134400,
        start = NowEpoch(),
        stop = NowEpoch() + 8,   -- provisional until the aura reports back
    }
    table.insert(NS.MitLog, entry)
    while #NS.MitLog > MAX_LOG do table.remove(NS.MitLog, 1) end

    -- the aura is not always up on the same frame as the cast
    C_Timer.After(0.15, function() ResolveDuration(entry, sid) end)
    C_Timer.After(0.6, function()
        if not entry.measured then ResolveDuration(entry, sid) end
    end)
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
-- The player's casts only (owner's performance task, Dec 27): the handler
-- drops every other unit anyway, and in a raid those are most of them.
if f.RegisterUnitEvent then pcall(f.RegisterUnitEvent, f, "UNIT_SPELLCAST_SUCCEEDED", "player")
else pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_SUCCEEDED") end
f:SetScript("OnEvent", NS.Guarded(function(_, event, unit, _, spellID)
    if event == "PLAYER_LOGIN" then
        clockOffset = time() - GetTime()
        -- Adopt the persisted log (shared reference, so inserts flow
        -- into SavedVariables). Pulls survive a /reload via
        -- ResumeOrFileActive; the mitigation overlay should too.
        HindsightCharDB = HindsightCharDB or {}
        HindsightCharDB.mitLog = HindsightCharDB.mitLog or {}
        -- Guard against re-entry: if anything populated NS.MitLog before
        -- PLAYER_LOGIN, an unguarded append would re-add every entry
        -- each session.
        if NS.MitLog ~= HindsightCharDB.mitLog then
            for _, e in ipairs(NS.MitLog) do
                table.insert(HindsightCharDB.mitLog, e)
            end
            NS.MitLog = HindsightCharDB.mitLog
        end
        while #NS.MitLog > MAX_LOG do table.remove(NS.MitLog, 1) end
        return
    end
    if unit ~= "player" or not spellID then return end
    if TrackedDefensive(spellID) then Record(spellID) end
end, "mitigation"))

-- Windows overlapping a time range, for the death chart to draw.
-- Mitigation stores epoch time (GetTime() + clockOffset); the death
-- snapshot works in raw GetTime(). Export the offset so the conversion
-- is explicit at the call site - a silent units mismatch here would
-- produce plausible-looking garbage.
function NS.ClockOffset() return clockOffset end

-- Last time this defensive was cast, in GetTime() units (nil if never).
function NS.LastCastAt(sid)
    local best
    for _, e in ipairs(NS.MitLog or {}) do
        if e.sid == sid and (not best or e.start > best) then best = e.start end
    end
    return best and (best - clockOffset)
end

-- Is the buff on the player right now? Two reasons a false here still
-- means "couldn't confirm" rather than "definitely not active": the id
-- asked about must be the BUFF id, which for some defensives differs
-- from the cast id, and consumables have no aura at all.
function NS.AuraUp(sid)
    return type(NS.FindPlayerAura(sid)) == "table"
end

function NS.MitigationIn(fromTs, toTs)
    if not (fromTs and toTs) then return {} end
    local out = {}
    for _, e in ipairs(NS.MitLog) do
        if e.stop >= fromTs and e.start <= toTs then
            out[#out + 1] = e
        end
    end
    return out
end

-- ---- MITIGATION UPTIME ------------------------------------------
--
-- The primary tank measure, and until now the addon could not compute
-- it at all: there is no UNIT_AURA registration anywhere in this
-- codebase, and MitLog only records spells the player put in their own
-- defensives list. The reference has carried mitigation uptime since
-- the last rebuild with nothing able to compare against it.
--
-- SAMPLED, NOT EVENT-DRIVEN. An event-driven tracker has to see every
-- application and every removal; miss one removal and the buff reads as
-- up until the next event, which overstates by an unbounded amount and
-- leaves no trace. Sampling is wrong by at most one interval per
-- transition, in a direction that does not accumulate, and the error is
-- a number you can state: at 0.1s and a fight of 300s, a button pressed
-- 30 times is accurate to about 1%.
--
-- KEYED ON THE BUTTON, QUERIED ON THE AURA, and both come from the
-- reference. Shield Block the cast is 2565 and Shield Block the buff is
-- 132404; asking the client about 2565 returns nothing forever. The
-- generator measured the reference against the aura ids and shipped the
-- map, so this reads the same map rather than keeping a second copy
-- that drifts on the first patch that renumbers a buff. NS.AuraUp's own
-- comment names this trap.
--
-- OUT OF COMBAT ONLY (owner's test, Dec 26). In combat UNIT_AURA fired
-- 163 times and GetAuraDataByIndex("player", 1, "HELPFUL") returned
-- nothing every time: no error, just an empty list. Counted, that is a
-- 0% that looks like a real reading. So the sampler will not start in
-- combat, and stops with the reason the moment combat begins. A pull's
-- uptime comes from its presses and each button's active time instead
-- (NS.TankUptime, Rotation.lua); nothing here is read for a pull.
local uptime = nil
local IN_COMBAT = "in combat: the game hides your buffs"

local function InCombat()
    return type(InCombatLockdown) == "function" and InCombatLockdown() and true or false
end

-- buttons: { [buttonId] = { auraId, ... } }, straight from
-- prof.tank.buttons. Nil or empty means this spec has no mitigation
-- worth measuring, and the sampler stays off rather than running for
-- nothing.
function NS.StartMitigationUptime(buttons)
    NS.StopMitigationUptime()
    if InCombat() then
        uptime = nil
        return false, IN_COMBAT
    end
    if type(buttons) ~= "table" or not next(buttons) then return false end
    local list = {}
    for bid, auras in pairs(buttons) do
        local b = tonumber(bid)
        if b then
            local ids = {}
            if type(auras) == "table" then
                for _, a in ipairs(auras) do
                    local n = tonumber(a)
                    if n then ids[#ids + 1] = n end
                end
            end
            -- A button with no aura list still gets asked about itself:
            -- for most specs the cast and the buff ARE one spell, and
            -- dropping it would silently measure fewer buttons than the
            -- reference did.
            if #ids == 0 then ids[1] = b end
            list[#list + 1] = { id = b, auras = ids, up = 0 }
        end
    end
    if #list == 0 then return false end
    uptime = { list = list, samples = 0, started = GetTime(), ticker = nil }
    -- CALLS THE API DIRECTLY, NOT NS.AuraUp.
    --
    -- AuraUp collapses everything to a boolean, so "the buff is not up"
    -- and "the client refused to tell me" come back identical. On 12.x
    -- auras are SECRET IN COMBAT and refused to a tainted caller, which
    -- every addon of this size is:
    --   Auras cannot be accessed when secret while tainted by 'Hindsight'
    -- Out of combat the same call answers normally, so the refusal only
    -- happens exactly when a pull is being sampled.
    --
    -- Through AuraUp that produced 0% uptime against a reference of
    -- 94%, on the measure the tank comparison leads with - a confident
    -- wrong answer, which is the one outcome this addon is built to
    -- avoid.
    --
    -- ONE ENUMERATION PER TICK, not one by-id call per aura. Cheaper
    -- than it looks - a player carries a dozen or so buffs - and it is
    -- the only call that answers. A refusal raises here, so it needs no
    -- separate canary: the read and the permission check are the same
    -- operation, which is why the canary version was wrong. It asked
    -- the loud API for permission and then trusted the quiet API's
    -- answer, and the quiet API was the broken one all along.
    local idx = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if type(idx) ~= "function" then
        uptime = nil
        return false
    end
    uptime.ticker = C_Timer and C_Timer.NewTicker
        and C_Timer.NewTicker(0.2, function()
            local u = uptime
            if not u then return end
            -- combat began: from here the list comes back empty, so stop
            -- with the reason rather than count a buff as down
            if InCombat() then
                u.blocked = IN_COMBAT
                if u.ticker then pcall(u.ticker.Cancel, u.ticker) end
                u.ticker = nil
                return
            end
            local present = {}
            for i = 1, 40 do
                local ok, a = pcall(idx, "player", i, "HELPFUL")
                if not ok then
                    u.blocked = tostring(a):gsub("\n.*", "")
                    if u.ticker then pcall(u.ticker.Cancel, u.ticker) end
                    u.ticker = nil
                    return
                end
                if a == nil then break end
                local ok2, sid = pcall(AuraSpellID, a)
                if ok2 and sid then present[sid] = true end
            end
            local hit = {}
            for i, b in ipairs(u.list) do
                for _, a in ipairs(b.auras) do
                    if present[a] then
                        -- One button, several aura ids, is one buff
                        -- under two client ids - Celestial Brew. Count
                        -- it once or a sample could exceed 100%.
                        hit[i] = true
                        break
                    end
                end
            end
            u.samples = u.samples + 1
            for i, b in ipairs(u.list) do
                if hit[i] then b.up = b.up + 1 end
            end
        end) or nil
    if not uptime.ticker then uptime = nil; return false end
    return true
end

function NS.StopMitigationUptime()
    if uptime and uptime.ticker then pcall(uptime.ticker.Cancel, uptime.ticker) end
    if uptime then uptime.ticker = nil end
end

-- { [buttonId] = pct }, plus how long was actually sampled.
--
-- Returns nil rather than an empty table when nothing was sampled. A
-- tank whose sampler never ran and a tank who never pressed anything
-- are different facts, and reporting 0% for the first is the confident
-- wrong answer this addon exists to avoid.
-- Returns uptime, seconds, or nil plus the reason it could not be
-- measured. The reason travels with the failure so the comparison can
-- say WHY the card is missing instead of leaving a hole, the same way
-- the healer tab explains a withdrawn overheal score.
function NS.MitigationUptime()
    local u = uptime
    if not u then return nil, "sampler never started" end
    if u.blocked == IN_COMBAT then return nil, IN_COMBAT end
    if u.blocked then
        return nil, "the client refuses aura data in combat: "
            .. tostring(u.blocked):gsub("\n.*", "")
    end
    if u.samples < 10 then return nil, "too few samples" end
    local out = {}
    for _, b in ipairs(u.list) do
        out[tostring(b.id)] = b.up / u.samples
    end
    return out, u.samples * 0.2
end
