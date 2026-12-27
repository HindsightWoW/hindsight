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
