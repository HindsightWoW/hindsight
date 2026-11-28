-- MythicMirror Verdicts.lua
-- The verdict engine's data file. Entries here make a death render as
-- [AVOIDABLE] with a plain-English tip.
--
-- TWO WAYS TO MATCH, because spell IDs are hard to obtain and change
-- between patches, while ability names are visible in game and stable
-- within a tier:
--   NS.AvoidableSpells[spellID]  — exact, survives renames
--   NS.AvoidableNames["Name"]    — readable, survives ID churn
-- A death matches if either hits. Names are matched case-insensitively
-- against the ability name alone (no source suffix).
--
-- HOW TO GROW THIS FAST: play, and shift-click the icon on any death
-- card to flag that ability. Then /mmdebug verdicts prints your whole list
-- as a paste-ready block you can drop in here and share with your
-- guild. A single raid night produces most of a tier.

local ADDON_NAME, ROOT = ...
-- MythicMirror runs inside Hindsight under its own namespace, so both
-- halves keep their own function names and neither can shadow the other.
ROOT.MM = ROOT.MM or {}
local NS = ROOT.MM
NS.ROOT = ROOT
-- Exact spell IDs (preferred when you have them)
-- SEEDING THIS IS THE HIGHEST-VALUE HOUR YOU CAN SPEND ON THE ADDON.
--
-- It ships empty on purpose: a wrong spell id here asserts "you could
-- have avoided this" about a death the player could not have avoided,
-- which is the one mistake that loses a coaching tool its credibility
-- permanently. Guessing ids for content nobody has cleared yet would be
-- exactly that mistake.
--
-- The fast way to fill it: play, and shift-click a death's icon on the
-- SURVIVAL card whenever the thing that killed you was genuinely
-- dodgeable. That writes a user flag immediately, and /mmdebug verdicts
-- exports what you have flagged as lines you can paste in here (sorted,
-- so merging several people's exports produces a readable diff).
--
-- Until then the addon does NOT pretend: it reports what was ready, or
-- TELEGRAPHED - TOOLS READY where the game flagged the damage and a
-- defensive was ready, and it says plainly that a telegraph is not the
-- same as dodgeable.
NS.AvoidableSpells = {
    -- [426308] = { tip = "Frontal cone — sidestep, never stand in front" },
}

-- Ability names (seed these straight from what kills you)
NS.AvoidableNames = {
    -- ["rotting pustules"] = { tip = "Pool damage — step out, it ticks until you move" },
}

-- ============================================================
-- Lookup: shipped data + your personal flags
-- ============================================================

local function NameKey(name)
    if type(name) ~= "string" then return nil end
    -- strip a trailing " (Source)" and normalise
    return (name:gsub("%s*%(.-%)%s*$", "")):lower()
end
NS.NameKey = NameKey

-- A player saying "no, that one is unavoidable" outranks everything:
-- shipped data, their own earlier flag, and Blizzard's telegraph flag.
-- Raid-wide AoE nobody can dodge is the case this exists for.
function NS.IsUserUnavoidable(sid, name)
    local st = MythicMirrorDB and MythicMirrorDB.settings
    if not st then return false end
    if sid and st.userUnavoidable and st.userUnavoidable[sid] then return true end
    local key = NameKey(name)
    if key and st.userUnavoidableNames and st.userUnavoidableNames[key] then
        return true
    end
    return false
end

function NS.MarkUnavoidable(sid, name)
    local st = MythicMirrorDB.settings
    st.userUnavoidable = st.userUnavoidable or {}
    st.userUnavoidableNames = st.userUnavoidableNames or {}
    -- clear any avoidable flag for the same ability, or the two lists
    -- would disagree about the same spell
    if sid then
        st.userUnavoidable[sid] = true
        if st.userAvoidable then st.userAvoidable[sid] = nil end
    end
    local key = NameKey(name)
    if key then
        st.userUnavoidableNames[key] = true
        if st.userAvoidableNames then st.userAvoidableNames[key] = nil end
    end
    NS.Print(string.format("Marked unavoidable: %s. It won't be called out again.",
        name or ("spell " .. tostring(sid))))
end

function NS.GetAvoidableEntry(sid, name)
    if NS.IsUserUnavoidable(sid, name) then return nil end
    local user = MythicMirrorDB and MythicMirrorDB.settings
        and MythicMirrorDB.settings.userAvoidable
    if sid then
        if user and user[sid] then return user[sid] end
        if NS.AvoidableSpells[sid] then return NS.AvoidableSpells[sid] end
    end
    local key = NameKey(name)
    if key then
        local un = MythicMirrorDB and MythicMirrorDB.settings
            and MythicMirrorDB.settings.userAvoidableNames
        if un and un[key] then return un[key] end
        if NS.AvoidableNames[key] then return NS.AvoidableNames[key] end
    end
    return nil
end

-- ============================================================
-- Flagging
-- ============================================================

local function Store(sid, name, tip)
    local s = MythicMirrorDB.settings
    s.userAvoidable = s.userAvoidable or {}
    s.userAvoidableNames = s.userAvoidableNames or {}
    local entry = { tip = (tip and tip ~= "") and tip or nil, name = name, user = true }
    if sid then s.userAvoidable[sid] = entry end
    local key = NameKey(name)
    if key then s.userAvoidableNames[key] = entry end
end

function NS.FlagLastDeath(tip)
    if NS.lastPopupKind == "demo" then
        NS.Print("That's the demo card — nothing to flag.")
        return
    end
    local d = NS.lastDeathRecord
    if not d or not (d.causeID or d.spellName) then
        NS.Print("No recent death with a readable ability to flag.")
        return
    end
    local name = d.spellName or d.cause
    Store(d.causeID, name, tip)
    NS.Print(string.format("Flagged as avoidable: %s%s",
        name or ("spell " .. tostring(d.causeID)),
        (tip and tip ~= "") and (" — \"" .. tip .. "\"") or ""))
end

-- Shift-click path from card icons
function NS.FlagSpell(sid, name)
    if NS.lastPopupKind == "demo" then
        NS.Print("That's the demo card — nothing to flag.")
        return
    end
    if not sid and not name then return end
    if NS.GetAvoidableEntry(sid, name) then
        NS.Print("Already flagged as avoidable.")
        return
    end
    local nm = name or NS.SafeCall(C_Spell and C_Spell.GetSpellName, sid)
    Store(sid, nm, nil)
    NS.Print(string.format(
        "Flagged as avoidable: %s. Add a tip with /mmdebug flag <tip> after dying to it.",
        nm or ("spell " .. tostring(sid))))
end

function NS.Verdict(death)
    if not death then return nil end
    local nm = death.spellName or death.cause
    if NS.IsUserUnavoidable(death.causeID, nm) then
        return "UNAVOIDABLE", nil
    end
    local entry = NS.GetAvoidableEntry(death.causeID, nm)
    if entry then return "AVOIDABLE", entry.tip end
    -- No TOOLS UNUSED verdict.
    --
    -- A defensive being off cooldown when you died is EVIDENCE, not a
    -- failure: the addon cannot see whether that tool fit the damage,
    -- whether you were stunned, or whether it was being saved for the
    -- next mechanic. The Survival tab states the fact and hands the
    -- judgement to the player ("whether it fit this damage is your
    -- call"). This returned a verdict asserting the opposite, and any
    -- future caller of NS.Verdict would have silently reinstated it.
    return nil
end

-- ============================================================
-- /mmdebug verdicts — turn what you've flagged into shareable data
-- ============================================================

function NS.ExportVerdicts()
    local s = MythicMirrorDB.settings
    -- Emit individual assignments rather than table literals, so pasting
    -- a teammate's export MERGES with what's already in Verdicts.lua
    -- instead of silently replacing it.
    local out = {
        "-- MythicMirror verdicts — paste at the bottom of Verdicts.lua.",
        "-- These are assignments, so combining several people's exports is safe.",
    }
    -- Sorted, not pairs(). The stated workflow is guilds merging each
    -- other's exports, and pairs() order changes between sessions - so
    -- re-exporting an unchanged list produced a completely different
    -- file, and every share was an unreadable diff.
    local nID, nName = 0, 0
    local ids = {}
    for sid in pairs(s.userAvoidable or {}) do ids[#ids + 1] = sid end
    table.sort(ids)
    for _, sid in ipairs(ids) do
        local e = s.userAvoidable[sid]
        nID = nID + 1
        out[#out + 1] = string.format("NS.AvoidableSpells[%d] = { tip = %s }%s",
            sid, e.tip and string.format("%q", e.tip) or "nil",
            e.name and ("  -- " .. e.name) or "")
    end
    local names = {}
    for key in pairs(s.userAvoidableNames or {}) do names[#names + 1] = key end
    table.sort(names)
    for _, key in ipairs(names) do
        local e = s.userAvoidableNames[key]
        nName = nName + 1
        out[#out + 1] = string.format("NS.AvoidableNames[%q] = { tip = %s }",
            key, e.tip and string.format("%q", e.tip) or "nil")
    end

    if nID + nName == 0 then
        NS.Print("Nothing flagged yet — shift-click a death icon on the card first.")
        return
    end
    if NS.ShowExport then NS.ShowExport(table.concat(out, "\n")) end
    NS.Print(string.format("%d flagged by id, %d by name.", nID, nName))
end
