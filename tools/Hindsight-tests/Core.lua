-- Blueprint Core.lua (v0.1)
--
-- First job: settle whether Warcraft Logs' talentID values live in the
-- same namespace as anything C_Traits reports in-game. Everything else
-- depends on that, so /hind verify answers it before we build on it.
--
-- Second job: the comparison itself - your talents, enchants and gems
-- against what the sampled reference parses for your spec actually
-- run (top-ranked logs, mythic where available and heroic where not).

local ADDON_NAME, NS = ...
-- The TOC is the one source of truth for the version; the hardcoded
-- string here drifted (0.3.0 vs the TOC's 0.4.0) and produced three
-- different answers depending on who you asked.
NS.VERSION = (C_AddOns and C_AddOns.GetAddOnMetadata
        and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version"))
    or (GetAddOnMetadata and GetAddOnMetadata(ADDON_NAME, "Version"))
    or "?"

local function P(msg) print("|cff7a5af8Hindsight|r: " .. tostring(msg)) end
NS.Print = P

-- SavedVariables shape version for HindsightDB / HindsightCharDB.
-- Bump when a stored field changes meaning, and branch on it at
-- ADDON_LOADED rather than guessing from which keys happen to exist.
NS.DB_SCHEMA = 1

-- Error capture for the Hindsight half. NS.MM.Guard already does exactly
-- this job and writes to the store /hind debug reads, but it was only ever
-- applied to four MM call sites - so a fault anywhere in Core, Rotation,
-- UI or Mitigation produced a red error and nothing actionable. MM_Core
-- loads before this file (see the TOC), so the helper is available here.
-- Falls through to the bare function if MM is somehow absent.
function NS.Guarded(fn, tag)
    local MM = NS.MM
    if MM and MM.Guard then return MM.Guard(fn, tag) end
    return fn
end


local Call = NS.Call   -- shared helper, defined in Theme.lua

local function Secret(v)
    return issecretvalue and v ~= nil and issecretvalue(v)
end

-- Try every route to a texture: NPC and talent spells resolve through
-- different ones depending on the client build.
NS.iconStats = { spell = 0, info = 0, legacy = 0, override = 0, failed = 0 }

function NS.SpellTexture(sid)
    if not sid then return nil end
    if C_Spell and C_Spell.GetSpellTexture then
        local ok, t = pcall(C_Spell.GetSpellTexture, sid)
        if ok and t and not Secret(t) then
            NS.iconStats.spell = NS.iconStats.spell + 1
            return t
        end
    end
    if C_Spell and C_Spell.GetSpellInfo then
        local ok, info = pcall(C_Spell.GetSpellInfo, sid)
        if ok and type(info) == "table" then
            local ok2, icon = pcall(function() return info.iconID or info.icon end)
            if ok2 and icon then
                NS.iconStats.info = NS.iconStats.info + 1
                return icon
            end
        end
    end
    if type(GetSpellTexture) == "function" then
        local ok, t = pcall(GetSpellTexture, sid)
        if ok and t and not Secret(t) then
            NS.iconStats.legacy = NS.iconStats.legacy + 1
            return t
        end
    end
    NS.iconStats.failed = NS.iconStats.failed + 1
    return nil
end

-- Role drives what the EXECUTION tab can honestly measure. A healer
-- holding a GCD to react to incoming damage is playing correctly, so
-- scoring their silence as downtime the way we do for DPS is a false
-- negative machine. Cached per spec change.
-- Spell name with the same guarded lookup used everywhere else.
function NS.SpellName(sid)
    sid = tonumber(sid)
    if not sid then return nil end
    -- When Canon folded a morph into this base (Mind Flay: Insanity ->
    -- Mind Flay -> Smite), name the spell that was actually pressed,
    -- not the base the client filed it under. Same rule as the window.
    -- The player's own variant wins. CanonFrom is order-dependent and
    -- can hold the reference's variant instead of theirs.
    local specific = (NS.CanonOwn and NS.CanonOwn[sid])
        or (NS.CanonFrom and NS.CanonFrom[sid])
    if specific then
        local nm = Call(C_Spell and C_Spell.GetSpellName, specific)
        if nm then return nm end
    end
    return Call(C_Spell and C_Spell.GetSpellName, sid)
        or Call(GetSpellInfo, sid)
        or ("spell " .. sid)   -- an id the client can't name is still an id
end

-- Class never changes for a character, and 12.1.0 can return secret
-- values from UnitClass for units whose identity is hidden. Ask once.
function NS.PlayerClass()
    if NS._classFile then return NS._className, NS._classFile end
    local name, file = Call(UnitClass, "player")
    if file then NS._className, NS._classFile = name, file end
    return name, file
end

function NS.PlayerRole()
    if NS._role then return NS._role end
    local role
    local idx = Call(GetSpecialization)
    if idx then
        -- GetSpecializationRole returns "HEALER" / "TANK" / "DAMAGER"
        role = Call(GetSpecializationRole, idx)
        if not role then
            local _, _, _, _, r = Call(GetSpecializationInfo, idx)
            role = r
        end
    end
    -- Do NOT cache a guess.
    --
    -- Spec info is not always readable the instant this is first called,
    -- and the fallback below is "DAMAGER". Caching that meant one early
    -- call - before the client had the answer - pinned a healer to
    -- DAMAGER for the whole session. Heal tracking is gated on
    -- IsHealer(), so the CLEU heal handler was never registered and the
    -- Execution tab reported "No healing recorded this pull" for a
    -- healer who had just healed an entire key. Return the fallback for
    -- this call and ask again next time.
    if not role then
        return "DAMAGER"
    end
    role = tostring(role):upper()
    if role ~= "HEALER" and role ~= "TANK" then role = "DAMAGER" end
    NS._role = role
    return role
end

function NS.IsHealer() return NS.PlayerRole() == "HEALER" end

-- ============================================================
-- Reading your own talents
-- ============================================================

-- Returns three sets, because we do not yet know which one WCL means:
--   nodes[nodeID]   entries[entryID]   spells[spellID]
function NS.MyTalents()
    local out = { nodes = {}, entries = {}, spells = {},
                  nodeList = {}, entryList = {}, spellList = {}, granted = 0 }

    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    if not configID then return out, "no active talent config" end
    local cfg = Call(C_Traits and C_Traits.GetConfigInfo, configID)
    if type(cfg) ~= "table" then return out, "GetConfigInfo unavailable" end

    local trees = cfg.treeIDs or {}
    local activeSub = NS.ActiveSubTree(configID)
    for _, treeID in ipairs(trees) do
        local nodes = Call(C_Traits.GetTreeNodes, treeID) or {}
        for _, nodeID in ipairs(nodes) do
            local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
            -- Granted talents (free nodes, hero-tree grants) have
            -- ranksPurchased = 0 while still being active, so filtering on
            -- purchases alone reported Soul Leech as missing for someone
            -- who has it.
            -- A hero node from a sub-tree this character did NOT choose is
            -- not part of the build, however the client reports its rank.
            -- Without this filter, inactive hero talents leaked into the
            -- diff and printed as phantom DROPs.
            local wrongHero = type(info) == "table" and info.subTreeID
                and activeSub and info.subTreeID ~= activeSub
            local active = (not wrongHero) and type(info) == "table" and not Secret(info)
                and ((info.ranksPurchased or 0) > 0
                     or (info.activeRank or 0) > 0
                     or (info.currentRank or 0) > 0
                     or (info.activeEntry and (info.activeEntry.rank or 0) > 0))
            if active then
                out.nodes[nodeID] = info.ranksPurchased or info.activeRank or 1
                out.nodeList[#out.nodeList + 1] = nodeID

                local ae = info.activeEntry
                local entryID = ae and ae.entryID
                if entryID then
                    out.entries[entryID] = ae.rank or 1
                if (info.ranksPurchased or 0) == 0 then
                    out.granted = (out.granted or 0) + 1
                end
                    out.entryList[#out.entryList + 1] = entryID
                    local ent = Call(C_Traits.GetEntryInfo, configID, entryID)
                    local defID = type(ent) == "table" and ent.definitionID
                    if defID then
                        local def = Call(C_Traits.GetDefinitionInfo, defID)
                        local sid = type(def) == "table" and def.spellID
                        if sid then
                            out.spells[sid] = ae.rank or 1
                            out.spellList[#out.spellList + 1] = sid
                        end
                    end
                end
            end
        end
    end
    return out
end

-- Entry ids are meaningless to a human. Walk the spec trees once and
-- build entryID -> talent name, so the card can say "Soul Conduit"
-- instead of 136102. Names resolve in the player's own locale, which is
-- why the generated data file never needs to carry them.
function NS.EntryNames()
    if NS._names then return NS._names end
    local names = {}
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local cfg = configID and Call(C_Traits and C_Traits.GetConfigInfo, configID)
    if type(cfg) ~= "table" then return names end

    for _, treeID in ipairs(cfg.treeIDs or {}) do
        for _, nodeID in ipairs(Call(C_Traits.GetTreeNodes, treeID) or {}) do
            local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
            if type(info) == "table" and not Secret(info) then
                for _, entryID in ipairs(info.entryIDs or {}) do
                    local ent = Call(C_Traits.GetEntryInfo, configID, entryID)
                    local defID = type(ent) == "table" and ent.definitionID
                    if defID then
                        local def = Call(C_Traits.GetDefinitionInfo, defID)
                        if type(def) == "table" then
                            local nm = def.overrideName
                            if not nm and def.spellID then
                                nm = Call(C_Spell and C_Spell.GetSpellName, def.spellID)
                            end
                            local icon = def.overrideIcon
                            if not icon and def.spellID and NS.SpellTexture then
                                icon = NS.SpellTexture(def.spellID)
                            end
                            if nm then
                                names[entryID] = { name = nm, spellID = def.spellID,
                                                   icon = icon, nodeID = nodeID }
                            end
                        end
                    end
                end
            end
        end
    end
    NS._names = names
    return names
end

-- Node positions come straight from the game, so we can draw the real
-- tree shape in miniature and light up where your build differs -
-- naming a talent is far less useful than showing where it lives.
-- One definition of "which hero tree is this character actually
-- running", used by both the tree map and the talent read. They used
-- separate copies of this logic - TreeMap filtered inactive hero trees,
-- MyTalents did not - which is how a Hellcaller talent (Wither) showed
-- up in a Soul Harvester's DROP list as a phantom difference.
function NS.ActiveSubTree(configID)
    if NS._activeSubFor == configID then return NS._activeSubCached end
    local sub = Call(C_ClassTalents and C_ClassTalents.GetActiveHeroTalentSpec)
    if not sub and C_ClassTalents and C_ClassTalents.GetHeroTalentSpecsForClassSpec then
        local specIdx = Call(GetSpecialization)
        local specID = specIdx and Call(GetSpecializationInfo, specIdx)
        local subs = specID and Call(C_ClassTalents.GetHeroTalentSpecsForClassSpec,
            configID, specID)
        if type(subs) == "table" then
            for _, sid in ipairs(subs) do
                local si = Call(C_Traits.GetSubTreeInfo, configID, sid)
                if type(si) == "table" and si.isActive then sub = sid break end
            end
        end
    end
    NS._activeSubFor, NS._activeSubCached = configID, sub
    return sub
end

-- The identity a comparison is actually valid against. Spec alone is
-- not enough: an Affliction Warlock playing Soul Harvester and one
-- playing Hellcaller share a spec key and share almost nothing else -
-- different hero nodes, different rotation, different reference. Every
-- place that asked "is this the same spec?" was really asking "is this
-- the same build?", and answering the narrower question.
function NS.CurrentHeroTree()
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    if not configID then return nil end
    local sub = NS.ActiveSubTree(configID)
    if not sub then return nil end
    local si = Call(C_Traits and C_Traits.GetSubTreeInfo, configID, sub)
    -- The client owns the name. Shipping a static id->name table would
    -- go stale every patch and be wrong in every locale; GetSubTreeInfo
    -- is always current and always right for the player reading it.
    return sub, (type(si) == "table" and si.name) or nil
end

function NS.CurrentBuildKey()
    local spec = NS.CurrentSpecKey and NS.CurrentSpecKey() or "?"
    local hero = NS.CurrentHeroTree()
    return spec .. ":" .. tostring(hero or "nohero"), hero
end

-- The set of entryIDs belonging to the player's ACTIVE hero tree. This
-- is the signature the reference buckets are matched on: the generator
-- cannot know what Blizzard calls a subtree, but it can emit the entry
-- ids that define each cluster, and those ids are the same numbers
-- Warcraft Logs reports for a parse's talents.
-- Every entry id that belongs to ANY hero subtree of this class, not
-- just the active one.
--
-- The generator clusters over a parse's WHOLE talent list - class,
-- spec and hero nodes together - so a pair of mutually exclusive CLASS
-- talents can form a "hero" signature that has nothing to do with hero
-- trees. The addon then matched that signature against the player's
-- hero entries only, found zero overlap, and reported "segmented data
-- exists but your tree is not in it" - which reads as a fault in the
-- player's build when it is a fault in the split.
--
-- With this set the addon can ask the question that actually matters:
-- does this signature consist of hero entries at all? If not, the data
-- is not hero-segmented, whatever it claims, and the honest label is
-- "unsegmented" rather than "no match".
function NS.AllHeroEntrySet()
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    if not configID then return nil end
    if NS._allHeroFor == configID then return NS._allHeroCached end
    local ci = Call(C_Traits and C_Traits.GetConfigInfo, configID)
    local treeID = type(ci) == "table" and ci.treeIDs and ci.treeIDs[1]
    if not treeID then return nil end
    local out, any = {}, false
    for _, nodeID in ipairs(Call(C_Traits.GetTreeNodes, treeID) or {}) do
        local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
        -- subTreeID is set on hero nodes and nil on class/spec nodes.
        -- Node ids AND entry ids, for the same reason HeroEntrySet
        -- collects both: the signatures are in whichever space WCL
        -- reported, and this set is the judge of whether a signature is
        -- about hero trees at all - it must not disqualify a real hero
        -- split for speaking the other dialect.
        if type(info) == "table" and info.subTreeID then
            any = true
            out[nodeID] = true
            for _, entryID in ipairs(info.entryIDs or {}) do
                out[entryID] = true
            end
        end
    end
    if not any then return nil end        -- client would not tell us
    NS._allHeroFor, NS._allHeroCached = configID, out
    return out
end

-- Is this reference able to judge hero talents at all?
--
-- Returns the set of hero entry ids to EXCLUDE, or false.
--
-- One function because there are two comparison paths - BuildDiff for
-- the UI and Compare for /hind chat - and fixing the rule in one of
-- them left the other reporting 23 Archon talents as "missing" to a
-- Voidweaver. A rule that has to be written twice gets written once.
--
-- "thin" counts as blind. It means the split found the player's tree
-- but with too few parses to use, so the comparison falls back to the
-- whole mixed field - which is precisely the case where hero talents
-- are meaningless. Only mode "hero" earns the right to judge them.
function NS.HeroBlindSet(hero, prof)
    if not hero then return false end
    if hero.mode == "hero" then return false end
    local allHero = NS.AllHeroEntrySet and NS.AllHeroEntrySet()
    -- nil means the client did not report subTreeID on any node, so we
    -- cannot tell hero entries from class ones. Filtering nothing is
    -- correct; filtering blind is not.
    if not allHero then return false end
    return allHero
end

function NS.HeroEntrySet()
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local sub = configID and NS.ActiveSubTree(configID)
    if not sub then return nil end
    if NS._heroEntryFor == configID .. ":" .. tostring(sub) then
        return NS._heroEntryCached
    end
    local ci = Call(C_Traits and C_Traits.GetConfigInfo, configID)
    local treeID = type(ci) == "table" and ci.treeIDs and ci.treeIDs[1]
    local out = {}
    for _, nodeID in ipairs((treeID and Call(C_Traits.GetTreeNodes, treeID)) or {}) do
        local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
        if type(info) == "table" and info.subTreeID == sub then
            -- BOTH ID SPACES, deliberately.
            --
            -- The generator's signatures come from WCL's talentID
            -- field, and a live nomatch-everywhere debug showed those
            -- ids sitting in the same range as the emitted NODE tables
            -- while this set held only ENTRY ids - so every signature
            -- scored zero against every player, and 191 hero buckets
            -- sat in the data unmatchable. Matching against the union
            -- costs nothing when the spaces differ (a miss stays a
            -- miss) and restores segmentation when they don't. The
            -- 2-hit + clear-margin rule in HeroProfile guards the
            -- theoretical cross-space collision.
            out[nodeID] = true
            for _, entryID in ipairs(info.entryIDs or {}) do
                out[entryID] = true
            end
        end
    end
    NS._heroEntryFor = configID .. ":" .. tostring(sub)
    NS._heroEntryCached = out
    return out
end

function NS.TreeMap()
    if NS._treeMap then return NS._treeMap end
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local cfg = configID and Call(C_Traits and C_Traits.GetConfigInfo, configID)
    if type(cfg) ~= "table" then return nil end

    -- GetTreeNodes returns the whole class tree: class nodes, every spec's
    -- nodes, and ALL THREE hero trees. Drawing them all is why the panel
    -- looked like several trees stacked on top of each other. Keep only
    -- what this character's build actually uses.
    local activeSub = NS.ActiveSubTree(configID)
    NS._activeSub = activeSub

    -- name the columns after what they actually are: Warlock, Soul
    -- Harvester, Affliction - not CLASS / HERO / SPEC
    local className = Call(UnitClass, "player")
    local specIdx2 = Call(GetSpecialization)
    local specName2 = specIdx2 and select(2, Call(GetSpecializationInfo, specIdx2))
    local heroName
    if activeSub then
        local si = Call(C_Traits.GetSubTreeInfo, configID, activeSub)
        if type(si) == "table" then heroName = si.name end
    end
    NS.ColumnNames = {
        className and className:upper() or "CLASS",
        heroName and heroName:upper() or "HERO",
        specName2 and specName2:upper() or "SPEC",
    }

    local trees, byName = {}, {}
    for ti, treeID in ipairs(cfg.treeIDs or {}) do
        local nodes = Call(C_Traits.GetTreeNodes, treeID) or {}
        local t = { id = treeID, nodes = {},
                    minX = math.huge, maxX = -math.huge,
                    minY = math.huge, maxY = -math.huge }
        for _, nodeID in ipairs(nodes) do
            local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
            local relevant = type(info) == "table" and not Secret(info)
                and info.posX and info.posY
                and info.isVisible ~= false
                -- hero nodes belong to a subTree; only the chosen one counts
                and (not info.subTreeID or not activeSub
                     or info.subTreeID == activeSub)
            if relevant then
                local active = ((info.ranksPurchased or 0) > 0)
                    or ((info.activeRank or 0) > 0)
                    or (info.activeEntry and (info.activeEntry.rank or 0) > 0)
                -- hero nodes are the ones carrying a subTreeID; using that
                -- instead of a gap in posX makes the three-way split exact
                local n = { id = nodeID, x = info.posX, y = info.posY,
                            active = active and true or false,
                            isHero = info.subTreeID and true or false }
                for _, entryID in ipairs(info.entryIDs or {}) do
                    local en = NS.EntryNames()[entryID]
                    if en then
                        n.spellID = n.spellID or en.spellID
                        n.icon = n.icon or en.icon
                        n.name = n.name or en.name
                        if n.icon and n.spellID then break end
                    end
                end
                n.isTalent = (n.icon or n.name) and true or false
                -- edges let us draw the real tree shape, not a scatter of dots
                n.edges = {}
                for _, e in ipairs(info.visibleEdges or {}) do
                    if e.targetNode then n.edges[#n.edges + 1] = e.targetNode end
                end
                if n.isTalent then t.nodes[#t.nodes + 1] = n end
                t.minX = math.min(t.minX, info.posX)
                t.maxX = math.max(t.maxX, info.posX)
                t.minY = math.min(t.minY, info.posY)
                t.maxY = math.max(t.maxY, info.posY)
                for _, entryID in ipairs(info.entryIDs or {}) do
                    local en = NS.EntryNames()[entryID]
                    if en and en.name then
                        byName[en.name] = byName[en.name] or {}
                        byName[en.name][#byName[en.name] + 1] = { tree = ti, node = n }
                    end
                end
            end
        end
        t.byID = {}
        for _, n in ipairs(t.nodes) do t.byID[n.id] = n end
        if #t.nodes > 0 then trees[#trees + 1] = t end
    end
    NS._treeMap = { trees = trees, byName = byName }
    return NS._treeMap
end

function NS.TheirNodeSet(prof)
    local out = {}
    if not prof then return out end
    local names = NS.EntryNames()
    local map = NS.TreeMap()
    if not map then return out end
    for _, e in ipairs(NS.RefNodes(prof)) do
        local info = names[e.id]
        if info and info.nodeID then
            out[info.nodeID] = true
        elseif info and info.name then
            for _, hit in ipairs(map.byName[info.name] or {}) do
                out[hit.node.id] = true
            end
        end
    end
    return out
end

-- ============================================================
-- Reading your own gear
-- ============================================================

local SLOTS = {
    { "HeadSlot", "head" }, { "NeckSlot", "neck" }, { "ShoulderSlot", "shoulder" },
    { "BackSlot", "back" }, { "ChestSlot", "chest" }, { "WristSlot", "wrist" },
    { "HandsSlot", "hands" }, { "WaistSlot", "waist" }, { "LegsSlot", "legs" },
    { "FeetSlot", "feet" }, { "Finger0Slot", "finger1" }, { "Finger1Slot", "finger2" },
    { "Trinket0Slot", "trinket1" }, { "Trinket1Slot", "trinket2" },
    { "MainHandSlot", "mainhand" }, { "SecondaryHandSlot", "offhand" },
}

local function ParseLink(link)
    if type(link) ~= "string" then return nil end
    local payload = link:match("|Hitem:([%-%d:]+)")
    if not payload then return nil end
    local parts = {}
    for field in (payload .. ":"):gmatch("(.-):") do
        parts[#parts + 1] = tonumber(field)
    end
    -- itemID, enchantID, gem1..gem4
    return { itemID = parts[1], enchant = parts[2],
             gems = { parts[3], parts[4], parts[5], parts[6] } }
end

-- These ids have been stable for twenty years, and are the last resort
-- if both API spellings are gone.
local SLOT_ID = {
    HeadSlot = 1, NeckSlot = 2, ShoulderSlot = 3, ShirtSlot = 4,
    ChestSlot = 5, WaistSlot = 6, LegsSlot = 7, FeetSlot = 8,
    WristSlot = 9, HandsSlot = 10, Finger0Slot = 11, Finger1Slot = 12,
    Trinket0Slot = 13, Trinket1Slot = 14, BackSlot = 15,
    MainHandSlot = 16, SecondaryHandSlot = 17,
}

-- GetInventorySlotInfo moved into C_PaperDollInfo. Call() turns a missing
-- global into nil rather than an error, so the old spelling did not throw
-- - it silently returned no slot for every item, MyGear() came back
-- empty, and the "BEFORE YOU PULL" band rendered a PASS. A green light
-- welded on is worse than the feature being absent, because it is the one
-- claim a player could have checked themselves.
local function SlotID(slotName)
    return Call(C_PaperDollInfo and C_PaperDollInfo.GetInventorySlotInfo, slotName)
        or Call(GetInventorySlotInfo, slotName)
        or SLOT_ID[slotName]
end

function NS.MyGear()
    local out = {}
    -- Base this on LINKS PARSED, not slots resolved: the constant table
    -- guarantees a slot id, so a slots-resolved check could never be
    -- false and the canary was decorative.
    local readable = false
    for _, pair in ipairs(SLOTS) do
        local slotName, key = pair[1], pair[2]
        local slotID = SlotID(slotName)
        if slotID then
            local link = Call(GetInventoryItemLink, "player", slotID)
            local parsed = link and ParseLink(link)
            if parsed then out[key] = parsed readable = true end
        end
    end
    -- Distinguish "you have no gear" from "we could not read your gear".
    -- Without this the caller cannot tell a genuine pass from a dead API.
    out.__readable = readable
    return out
end

-- ============================================================
-- Which reference profile applies to me
-- ============================================================

-- The data file may hold several encounters, keyed by id. Older files
-- hold one spec table directly, so both shapes are accepted.
-- Total reference profiles across every encounter. Counting keys of
-- NS.Reference gives 1 (it holds only __byEncounter), which made the
-- login line lie and the UI's NO REFERENCE DATA screen unreachable.
function NS.ProfileCount()
    local ref = NS.Reference or {}
    local total = 0
    local function countSet(set)
        for k in pairs(set or {}) do
            if type(k) ~= "string" or k:sub(1, 2) ~= "__" then
                total = total + 1
            end
        end
    end
    if ref.__byEncounter then
        for _, set in pairs(ref.__byEncounter) do countSet(set) end
    else
        countSet(ref)
    end
    return total
end

-- Is this character at the level the reference represents?
--
-- Hindsight compares raid and keystone play at max level. A level 80
-- Guardian against a reference of level 90 parses produced numbers that
-- looked like findings and were not: Ironfur at 3.5/min against 23.6,
-- 5,207 damage taken per second against 134,867. Every one of those is
-- a true measurement and a false comparison, and the addon presented
-- them as findings because nothing told it the two sides were not
-- comparable.
--
-- LATEST expansion, not the player's. GetMaxLevelForPlayerExpansion
-- reports the cap for what the account owns, which is lower for a
-- player who has not bought the current expansion - and that player is
-- still not comparable to a reference built from current-tier parses.
-- The question is "is this character at the reference's level", not
-- "is this character as high as they are allowed to go". Both returned
-- 90 on a live client; they diverge only for the case that matters.
--
-- Returns true when it cannot tell. An addon that silently withholds
-- the whole comparison because an API moved is worse than one that
-- shows it to a handful of levelling players.
function NS.AtMaxLevel()
    local lvl = UnitLevel and UnitLevel("player")
    if type(lvl) ~= "number" or lvl <= 0 then return true end
    local cap = (GetMaxLevelForLatestExpansion and GetMaxLevelForLatestExpansion())
        or (GetMaxLevelForPlayerExpansion and GetMaxLevelForPlayerExpansion())
        or MAX_PLAYER_LEVEL
    if type(cap) ~= "number" or cap <= 0 then return true end
    return lvl >= cap, lvl, cap
end

-- Is this key a spec profile, or bundle metadata?
--
-- An encounter bundle holds "Class:Spec" profiles alongside sidecar
-- fields: __name, __zone, __kind, __mapID, __partition. Two places
-- walked that table and only one of them knew. The counter at
-- Encounters() filtered the prefix and said so in a comment - "so a new
-- field can't silently inflate counts again" - while the spec-name
-- fallback below did not, and indexed every value as though it were a
-- profile.
--
-- That shipped as a crash the moment a sidecar field held a NUMBER.
-- __mapID had been one for dungeons all along; __partition made it true
-- for raids too, and a player whose spec id this build predates opened
-- the window to "attempt to index local 'v' (a number value)".
--
-- One predicate now, used by both walkers, so a third field cannot
-- reintroduce it.
function NS.IsProfileKey(k)
    return type(k) ~= "string" or k:sub(1, 2) ~= "__"
end

function NS.Encounters()
    local ref = NS.Reference or {}
    local list = {}
    if ref.__byEncounter then
        -- Only offer encounters that actually contain profiles. Two of the
        -- ids in the last build were whole-raid aggregates with no
        -- rankings, and one of them sorted first and became the default,
        -- so the window opened on an empty set every time.
        for id, set in pairs(ref.__byEncounter) do
            local n = 0
            for k in pairs(set) do
                -- Sidecar metadata is not a profile. Same predicate the
                -- spec-name fallback uses, because this rule existing
                -- in only one of the two places is what crashed 0.9.17.
                if NS.IsProfileKey(k) then n = n + 1 end
            end
            if n > 0 then
                list[#list + 1] = { id = id, name = (set.__name or id), count = n,
                                    zone = set.__zone or "Encounters",
                                    kind = set.__kind or "raid",
                                    -- Challenge mapID for dungeons. The id above
                                    -- is a Warcraft Logs encounter id, which is a
                                    -- DIFFERENT number space from C_ChallengeMode's
                                    -- mapID that death history is keyed on. Present
                                    -- only once SpecData is regenerated by a
                                    -- generator that emits __mapID; nil before then,
                                    -- which SelectedDeathKey handles.
                                    mapID = set.__mapID }
            end
        end
        -- raids first, then dungeons; grouped by instance within each
        table.sort(list, function(a, b)
            if a.kind ~= b.kind then return a.kind == "raid" end
            if a.zone ~= b.zone then return a.zone < b.zone end
            return a.name < b.name
        end)
    else
        local meta = NS.ReferenceMeta or {}
        list[1] = { id = tostring(meta.encounterID or "0"),
                    name = meta.encounterName or "reference" }
    end
    return list
end

function NS.SelectedEncounter()
    local list = NS.Encounters()
    local want = HindsightDB and HindsightDB.encounter
    for _, e in ipairs(list) do
        if e.id == want then return e end
    end
    -- a saved selection can point at an encounter that is no longer in the
    -- file; fall back rather than showing nothing
    return list[1]
end

-- The picker defaulted to whatever sorted first, so someone in Dreamrift
-- could be reading Rotmire's data without noticing. Match the boss you
-- just pulled, or failing that the instance you are in.
-- bossName is whatever ENCOUNTER_START gave us - LOCALIZED by the client.
-- encounterID is not.
--
-- Matching on names alone meant every non-English client silently read
-- the wrong boss: on a deDE client "Rubinlebensbecken" never matches the
-- English "Ruby Life Pools" in the data, so auto-select never fires and
-- the user keeps whatever was last selected, while Rotation.lua prints a
-- mismatch warning on every pull. Confidently wrong with no signal the
-- user can act on - across EU, CN, KR and TW.
--
-- WCL mirrors Blizzard's DungeonEncounterID for retail raids, so the id
-- comparison is free there. Dungeons need a challenge-map id the
-- generator does not emit yet, so they still fall back to names - which
-- is why the name paths stay.
function NS.AutoSelectEncounter(bossName, encounterID, mapID)
    local list = NS.Encounters()
    if #list < 2 then return end

    local function pick(pred)
        for _, e in ipairs(list) do
            if pred(e) then
                if HindsightDB.encounter ~= e.id then
                    HindsightDB.encounter = e.id
                    NS._treeMap = nil
                    NS.InvalidateDiff("auto-select")
                    if NS.Refresh then NS.Refresh() end
                    NS.Print(string.format("Switched to %s for this fight.", e.name))
                end
                return true
            end
        end
    end

    -- CHALLENGE mapID first for keys: it is the only locale-proof
    -- identifier a dungeon has.
    --
    -- Raids have always matched on encounterID and are correct on any
    -- client. Keys had no id path at all - they fell through to the
    -- zone branch below, which compares GetInstanceInfo()'s LOCALIZED
    -- instance name against SpecData's English __name. On a German,
    -- French, Spanish, Russian or Chinese client that comparison never
    -- matches, so the picker silently kept whatever was selected and
    -- the player read one dungeon's reference while standing in
    -- another, with nothing on screen saying so.
    --
    -- e.mapID is nil until SpecData is regenerated by a generator that
    -- emits __mapID, so this is inert on current data and costs
    -- nothing: the existing paths below still run.
    local mid = tonumber(mapID)
    if mid then
        if pick(function(e) return tonumber(e.mapID) == mid end) then return end
    end

    -- id first: locale-proof, and exact
    local eid = tonumber(encounterID)
    if eid then
        if pick(function(e) return tonumber(e.id) == eid end) then return end
    end

    if bossName and bossName ~= "" then
        local want = bossName:lower()
        if pick(function(e) return (e.name or ""):lower() == want end) then return end
        if pick(function(e)
            local n = (e.name or ""):lower()
            return n:find(want, 1, true) or want:find(n, 1, true)
        end) then return end
    end

    local zone = Call(GetInstanceInfo)
    if zone and zone ~= "" then
        local z = zone:lower()
        -- Dungeon entries carry __zone = "Mythic+ Dungeons" for the whole
    -- pool, with the instance name in __name - so zone matching never
    -- fired in a key and you could read Pit of Saron's reference while
    -- standing in Skyreach.
    pick(function(e)
        return (e.zone or ""):lower() == z
            or (e.kind == "dungeon" and (e.name or ""):lower() == z)
    end)
    end
end

function NS.SetEncounter(id)
    HindsightDB.encounter = id
    NS._treeMap = nil
    NS.InvalidateDiff("encounter change")
    -- demo data is generated from the selected encounter's profile, so
    -- it has to follow the selection or the comparison becomes nonsense
    if NS.DemoRebuild then NS.DemoRebuild() end
    if NS.Refresh then NS.Refresh() end
end

local function ActiveSet()
    local ref = NS.Reference or {}
    if ref.__byEncounter then
        local sel = NS.SelectedEncounter()
        return (sel and ref.__byEncounter[sel.id]) or {}
    end
    return ref
end
NS.ActiveSet = ActiveSet

-- Deterministic death-history lookup by name. Store keys are
-- "encounterID-difficultyID", so Heroic and Mythic entries share one
-- name and pairs() order made which difficulty you saw random per
-- session. Exact name match beats containment; among ties, the entry
-- with the most recent activity wins - the difficulty you are actually
-- progressing - with a stable key sort as the final tiebreak.
function NS.FindDeathKey(tbl, wantName)
    if not tbl or not wantName or wantName == "" then return nil end
    local want = tostring(wantName):lower()
    local bestKey, bestScore, bestTs
    for key, v in pairs(tbl) do
        local n = tostring(v.name or key):lower()
        local score
        if n == want then score = 2
        elseif n:find(want, 1, true) or want:find(n, 1, true) then score = 1 end
        if score then
            local ts = 0
            for _, p in ipairs(v.pulls or v.runs or {}) do
                local t = tonumber(p.ts or p.startedAt)
                if t and t > ts then ts = t end
            end
            if not bestKey
               or score > bestScore
               or (score == bestScore and ts > bestTs)
               or (score == bestScore and ts == bestTs
                   and tostring(key) < tostring(bestKey)) then
                bestKey, bestScore, bestTs = key, score, ts
            end
        end
    end
    return bestKey
end

-- Resolve the history record for the currently selected encounter using
-- stable ids, not display names. Raid history is stored as
-- "encounterID-difficultyID"; dungeon history is stored by challenge mapID.
-- If we are in that difficulty, prefer the exact matching raid key. When
-- browsing historical data out of combat, fall back to the most recently
-- active pull for that encounter rather than fuzzy name matching.
-- Dungeon name -> C_ChallengeMode mapID, built from the client.
--
-- SpecData identifies a dungeon by its Warcraft Logs encounter id, while
-- death history is keyed by the challenge mapID. Those are unrelated
-- number spaces, so there is nothing to join on directly. The client
-- knows every current key and its name, which is the one field both sides
-- share - so ask it, rather than shipping a static table that goes stale
-- every season. Built once, cleared when the key pool could have changed.
local challengeMapByName
function NS.ChallengeMapID(name)
    if not name then return nil end
    if not challengeMapByName then
        challengeMapByName = {}
        local ids = Call(C_ChallengeMode and C_ChallengeMode.GetMapTable)
        if type(ids) == "table" then
            for _, mapID in ipairs(ids) do
                local nm = Call(C_ChallengeMode.GetMapUIInfo, mapID)
                if nm then challengeMapByName[tostring(nm)] = mapID end
            end
        end
    end
    return challengeMapByName[tostring(name)]
end

function NS.ResetChallengeMapCache() challengeMapByName = nil end

-- Current instance difficulty. There is no global GetDifficultyID(); the
-- previous call to it always returned nil through NS.Call (which guards
-- non-functions), so the exact-difficulty match silently never fired.
-- GetInstanceInfo's third return is the canonical source, and MM already
-- has the authoritative value from ENCOUNTER_START while a pull is live.
local function CurrentDifficultyID()
    local MM = NS.MM
    if MM and MM.pull and MM.pull.key then
        local d = tostring(MM.pull.key):match("%-(%d+)$")
        if d then return tonumber(d) end
    end
    local _, _, diffID = Call(GetInstanceInfo)
    if diffID then return diffID end
    return Call(GetDungeonDifficultyID)
end

function NS.SelectedDeathKey()
    local MM = NS.MM
    if not MM or not MM.Hist then return nil, nil, nil end
    local hist = MM.Hist()
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    if not sel then return nil, nil, nil end

    local selectedID = tostring(sel.id or "")
    if selectedID == "" then return nil, nil, sel end

    if sel.kind == "dungeon" then
        local runs = hist.runs or {}
        -- Dungeon history is keyed by C_ChallengeMode mapID. sel.id is a
        -- Warcraft Logs encounter id (12993, 112521, ...), which is a
        -- different number space entirely - comparing them matched nothing
        -- and emptied the SURVIVAL tab for every key. Prefer the mapID the
        -- data now carries; fall back to the name, which is what worked
        -- before ids were introduced.
        -- Priority: the id the data carries (once regenerated), then the
        -- one the client resolves from the dungeon name. The second works
        -- with SpecData built before __mapID existed, which is why the
        -- dungeon tab is fixed without waiting for a data refresh.
        local mapID = sel.mapID and tostring(sel.mapID) or nil
        if not mapID then
            local resolved = NS.ChallengeMapID(sel.name)
            mapID = resolved and tostring(resolved) or nil
        end
        if mapID then
            if runs[mapID] then return mapID, runs[mapID], sel end
            -- A key in progress is not written to history until it ends,
            -- but the live run is still authoritative for this map.
            if MM.run and tostring(MM.run.mapID or "") == mapID then
                return mapID, nil, sel
            end
        end
        -- No __mapID in this SpecData build. Resolve by display name
        -- instead of silently reporting "no deaths recorded".
        local byName = NS.FindDeathKey and NS.FindDeathKey(runs, sel.name) or nil
        if byName and runs[byName] then return byName, runs[byName], sel end
        if MM.run and MM.run.name and MM.run.name == sel.name then
            return tostring(MM.run.mapID or ""), nil, sel
        end
        -- Last resort: the run that just finished. Only when its stored
        -- name matches the selection, so we never show another dungeon.
        if MM.lastRunKey and runs[MM.lastRunKey]
            and runs[MM.lastRunKey].name == sel.name then
            return MM.lastRunKey, runs[MM.lastRunKey], sel
        end
        return nil, nil, sel
    end

    local encounters = hist.encounters or {}
    local currentDifficulty = CurrentDifficultyID()
    local exactKey
    if currentDifficulty then
        exactKey = selectedID .. "-" .. tostring(currentDifficulty)
        if encounters[exactKey] then
            return exactKey, encounters[exactKey], sel
        end
    end

    local bestKey, bestTs = nil, -1
    local prefix = selectedID .. "-"
    for key, enc in pairs(encounters) do
        if tostring(key):sub(1, #prefix) == prefix then
            local ts = 0
            for _, pull in ipairs(enc.pulls or {}) do
                local t = tonumber(pull.ts or pull.startedAt)
                if t and t > ts then ts = t end
            end
            if not bestKey or ts > bestTs
                or (ts == bestTs and tostring(key) < tostring(bestKey)) then
                bestKey, bestTs = key, ts
            end
        end
    end
    if bestKey then
        return bestKey, encounters[bestKey], sel
    end
    return nil, nil, sel
end

function NS.MyProfile()
    local ref = ActiveSet()
    -- Locale-independent. This used to build the key from UnitClass's
    -- localized name and GetSpecializationInfo's localized spec name,
    -- so on any non-English client it looked up "Priester:Disziplin"
    -- against English SpecData keys, matched nothing, and returned no
    -- reference - an empty panel with no error. The fallback loop below
    -- compared the same localized name against v.spec, so it failed for
    -- exactly the same reason and hid the problem.
    -- Rotation.lua defines the resolver and loads AFTER this file, so
    -- it is resolved at call time, not load time. If it is somehow
    -- absent, fall through to the unknown-id path rather than returning
    -- no reference at all.
    local key, specID, unknownID
    if NS.ResolveSpecKey then
        key, specID, unknownID = NS.ResolveSpecKey()
    else
        unknownID = true
    end
    if key and ref[key] then return ref[key], key end
    if key then
        -- tolerate the de-spaced spelling WCL sometimes emits
        local alt = key:gsub(" ", "")
        if ref[alt] then return ref[alt], alt end
    end
    -- Last resort, ENGLISH CLIENTS ONLY and only for a spec id this
    -- build predates: match the localized spec name against the data's
    -- own spec field. Kept because a brand-new spec with no id mapping
    -- should still work for the players most likely to be running it,
    -- but it can never rescue a non-English client - that is what the
    -- id table is for.
    if unknownID then
        local specIdx = Call(GetSpecialization)
        local specName = specIdx
            and select(2, Call(GetSpecializationInfo, specIdx))
        if specName then
            for k, v in pairs(ref) do
                -- type(v) as well as the key test: the key rule says
                -- what this table is meant to hold, the type check
                -- survives it being wrong.
                if NS.IsProfileKey(k) and type(v) == "table"
                    and v.spec == specName then
                    return v, k
                end
            end
        end
    end
    return nil, key or ("unknown:" .. tostring(specID or "?"))
end

-- Minimum parses before a hero-specific reference is worth comparing
-- against. Below it we say so rather than quietly serving the blended
-- profile: a polished comparison against the other hero tree is worse
-- than an honest gap, because the player cannot tell it happened.
NS.HERO_MIN_SAMPLES = 5

-- Resolve the profile to compare against, preferring the player's own
-- hero tree. Returns profile, key, heroInfo where heroInfo describes
-- what happened so the UI can state it plainly:
--   { name=, samples=, mode="hero" }        segmented, usable
--   { name=, samples=, mode="thin" }        segmented, too few parses
--   { mode="unsegmented" }                  data predates segmentation
-- Can the reference's own cast table tell us which hero tree it plays?
--
-- Returns a hero info table when the answer is clearly yes, else nil.
--
-- Talent ids cannot answer this. The generator's signatures turn out to
-- be class talents, so they match nothing in either id space, and most
-- profiles carry no buckets at all. But a reference cannot fake what it
-- CASTS: a Voidweaver reference casts Void Blast at 21/min, an Oracle
-- one never casts it. When the reference is already playing this
-- player's tree, warning them about a blend that is not there costs
-- them the comparison for nothing.
--
-- Deliberately strict. Being wrong means scoring someone against the
-- wrong rotation, which is worse than declining to score at all.
local function CastIdentifiedTree(prof, heroName)
    local mineSpells, otherSpells
    if NS.SpecHeroSpells then
        -- not `a, b, c = X and X()`: `and` keeps one value
        _, mineSpells, otherSpells = NS.SpecHeroSpells()
    end
    -- EVERY REFUSAL HAS TO SAY WHY.
    --
    -- A silent nil here is indistinguishable from the test not running
    -- at all, which cost a whole debugging round: mode said
    -- "unsegmented" with no explanation, and there was no way to tell a
    -- correct refusal (the reference plays the other tree) from a
    -- broken one (the spell set came back empty). NS.lastCastIdent
    -- carries the numbers to /hind debug either way.
    local function reason(txt)
        NS.lastCastIdent = txt
        return nil
    end
    if not mineSpells or not next(mineSpells) then
        return reason("client returned no spells for your hero tree")
    end
    local mineRate, otherRate, mineHits, otherHits = 0, 0, 0, 0
    for idStr, rate in pairs(prof.cpm or {}) do
        local id = tonumber(idStr)
        local r = tonumber(rate) or 0
        if id and mineSpells[id] then
            mineRate = mineRate + r
            mineHits = mineHits + 1
        elseif id and otherSpells and otherSpells[id] then
            otherRate = otherRate + r
            otherHits = otherHits + 1
        end
    end
    local summary = string.format(
        "your tree %.1f/min across %d spells, other tree %.1f/min across %d",
        mineRate, mineHits, otherRate, otherHits)
    if mineRate < 1.0 then
        return reason(summary .. "  - too little of your tree to be sure")
    end
    if otherRate > mineRate * 0.1 then
        return reason(summary .. "  - the other tree is present too")
    end
    NS.lastCastIdent = summary
    return {
        mode = "hero", name = heroName,
        samples = prof.samples,
        castSamples = prof.castSamples,
        why = summary,
    }
end

-- Which hero subtree does this bucket's build actually use?
--
-- The signatures the generator emits are produced by clustering over a
-- parse's WHOLE talent list, so they routinely turn out to be class
-- talents - a live client reported "bucket 1: sig 6 ids, 0 match yours"
-- for both buckets, on the most standard Voidweaver build in the game.
-- Matching against them was never going to work.
--
-- But every bucket also ships topBuild: the actual entry ids of a real
-- loadout from that bucket. The client knows which entries belong to
-- which subtree, so the bucket can simply be asked what it plays. That
-- is a direct answer from data already on disk - no clustering, no
-- rebuild, no inference.
-- entryID -> subTreeID, and nodeID -> subTreeID, for every hero tree.
--
-- Built by walking NODES and reading their entryIDs, which is how
-- Encode.lua resolves the same ids successfully ("75 nodes written, 0
-- unmatched"). The reverse call - GetEntryInfo(configID, entryID) and
-- reading .nodeID - does not carry the node back on this client, so a
-- first attempt at this reported "build plays subTree unknown" for
-- every bucket. Walk the direction the client actually answers.
local heroSubCache, heroSubFor
function NS.HeroEntryToSubTree()
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    if not configID then return nil end
    if heroSubFor == configID then return heroSubCache end
    local ci = Call(C_Traits and C_Traits.GetConfigInfo, configID)
    local treeID = type(ci) == "table" and ci.treeIDs and ci.treeIDs[1]
    if not treeID then return nil end
    local map, any = {}, false
    for _, nodeID in ipairs(Call(C_Traits.GetTreeNodes, treeID) or {}) do
        local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
        local sub = type(info) == "table" and info.subTreeID
        if sub then
            any = true
            map[nodeID] = sub
            for _, entryID in ipairs(info.entryIDs or {}) do
                map[entryID] = sub
            end
        end
    end
    if not any then return nil end
    heroSubFor, heroSubCache = configID, map
    return map
end

-- Which hero tree does this bucket play? Returns the id, a confidence
-- weight, and where the answer came from.
--
-- DECLARED BEATS DERIVED, and there is ONE place that decides.
--
-- There used to be two. This function inferred the tree from the
-- bucket's topBuild nodes, and a second block further down read the
-- generator's declared `subTree` key - each commented as the one tried
-- first. The node inference ran first and returned, so the declared
-- key was unreachable whenever a bucket had nodes, which is the normal
-- case. 0.9.17 shipped that key, the rebuild filled it in for 234 of
-- 337 buckets, and not one of them was ever read: a live client picked
-- the right bucket and reported "bucket's build uses 14 of your hero
-- nodes" - the inference the key was written to replace.
--
-- The declared id comes from the game's own trait data, by way of the
-- generator. The derived one is a majority vote over whatever entry
-- ids happened to land in a top build. When both exist they agree;
-- when they disagree the declared one is right, and either way the
-- inference is not worth running.
--
-- The fallback stays for data built before the key existed, and for
-- buckets whose split came from clustering rather than client data.
-- Those carry no `subTree` at all - which is itself informative, since
-- a field that is unanimously one hero tree gets clustered on class
-- talents instead, and those buckets are not hero buckets.
local function BucketSubTree(bucket)
    if type(bucket) ~= "table" then return nil end
    local declared = tonumber(bucket.subTree)
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local tb = bucket.topBuild
    if not configID or type(tb) ~= "table" then
        -- No client config or no build to read: the declared id still
        -- stands on its own, because it never depended on either.
        if declared then return declared, 1, "declared" end
        return nil
    end
    local map = NS.HeroEntryToSubTree()
    if not map then
        if declared then return declared, 1, "declared" end
        return nil
    end
    local counts = {}
    for _, node in ipairs(tb) do
        local eid = type(node) == "table" and (node.e or node.entryID)
        local sub = eid and map[eid]
        if sub then counts[sub] = (counts[sub] or 0) + 1 end
    end
    local best, bestN, secondN = nil, 0, 0
    for sub, n in pairs(counts) do
        if n > bestN then best, secondN, bestN = sub, bestN, n
        elseif n > secondN then secondN = n end
    end
    -- The node count is only a tie-break between buckets claiming the
    -- same tree, so a declared bucket still reports one even though its
    -- id did not come from the nodes.
    if declared then return declared, math.max(bestN, 1), "declared" end
    -- A real hero tree contributes several nodes to a build. One stray
    -- match, or a tie, is not an identification.
    if best and bestN >= 2 and bestN > secondN then return best, bestN, "nodes" end
    return nil
end
NS.BucketSubTree = BucketSubTree

function NS.HeroProfile()
    local prof, key = NS.MyProfile()
    if not prof then return nil, key, nil end
    local heroes = prof.heroes
    local sub, heroName = NS.CurrentHeroTree()
    if type(heroes) ~= "table" or not next(heroes) then
        -- No buckets: old data, a spec with no hero trees, or - by far
        -- the most common case in practice - a sample the generator
        -- could not split. Before falling back, ask the cast table
        -- whether this profile is already playing the player's tree.
        -- This path covers most profiles, so skipping the check here
        -- was why the fix appeared to do nothing.
        local ident = CastIdentifiedTree(prof, heroName)
        if ident then return prof, key, ident end
        return prof, key, { mode = "unsegmented", name = heroName }
    end
    local mine = NS.HeroEntrySet()
    if not mine then
        local ident = CastIdentifiedTree(prof, heroName)
        if ident then return prof, key, ident end
        return prof, key, { mode = "unsegmented", name = heroName }
    end
    -- Match on entry-id overlap. The generator emits the ids that define
    -- each cluster; the client knows which ids are in the player's tree.
    -- Neither side needs to agree on a name, or even know one.
    -- PRIMARY: ask each bucket which subtree its build uses.
    --
    -- This is a direct read of shipped data against the client's own
    -- tree, so it is tried before the signature match - which clusters
    -- over all talents and lands on class nodes often enough to be
    -- useless. If exactly one bucket plays the player's tree, that is
    -- the bucket, and no further evidence is needed.
    if sub then
        local mine, mineN, others, identified = nil, 0, 0, 0
        -- Which source answered, so `why` can say. This is the line
        -- that revealed the declared key was never being read: it said
        -- "uses 14 of your hero nodes" on data that stated the tree
        -- outright.
        local mineSrc
        for _, bucket in ipairs(heroes) do
            local bsub, n, src = BucketSubTree(bucket)
            if bsub then identified = identified + 1 end
            if bsub == sub then
                if n > mineN then mine, mineN, mineSrc = bucket, n, src end
            elseif bsub then
                others = others + 1
            end
        end
        -- EVERY BUCKET PLAYS YOUR TREE.
        --
        -- A live client reported both buckets as subTree 18 with 14
        -- nodes each: all 15 parses were Voidweaver, and the generator
        -- had split them on a class-talent preference rather than on
        -- hero tree at all - which is exactly what the useless
        -- signatures were telling us.
        --
        -- When that happens the SPEC-WIDE profile is already
        -- hero-specific, and it has every parse. Picking one bucket
        -- would throw away the other's parses for no reason and narrow
        -- the sample the comparison rests on. So use the whole profile
        -- and call it what it is.
        if identified > 0 and others == 0 and mine then
            return prof, key, {
                mode = ((prof.samples or 0) < 5) and "thin" or "hero",
                name = heroName,
                samples = prof.samples,
                castSamples = prof.castSamples,
                why = string.format(
                    "all %d reference builds play %s, so the whole sample"
                    .. " is your tree", identified, tostring(heroName)),
            }
        end
        if mine then
            local thin = (mine.samples or 0) < 5
            return prof, key, {
                mode = thin and "thin" or "hero",
                name = heroName,
                samples = mine.samples,
                castSamples = mine.castSamples,
                bucket = mine,
                why = (mineSrc == "declared")
                    and string.format("bucket declares subTree %d", sub)
                    or string.format(
                        "bucket's build uses %d of your hero nodes", mineN),
            }, mine
        end
        -- Every bucket identified, none of them yours: the data really
        -- does not cover this tree, which is a different statement from
        -- "we could not tell".
        if others > 0 then
            return prof, key, {
                mode = "nomatch", name = heroName, samples = 0,
                why = string.format(
                    "%d bucket(s) identified, none playing your tree", others),
            }
        end
    end

    -- The declared `subTree` key used to be read HERE, in a second
    -- block that duplicated the question the `if sub then` pass above
    -- already answers. Both were commented as the one tried first; the
    -- one above ran first and returned, so this was dead code from the
    -- day it shipped. The declared id now enters through BucketSubTree,
    -- which is the single place that decides what tree a bucket plays.
    --
    -- Deleted rather than reordered. Two implementations of one
    -- comparison is how BuildDiff and Compare ended up reporting 23
    -- talent differences that did not exist, and moving this above the
    -- other one would have left both alive and the next reader still
    -- unable to tell which decides.

    local best, bestHits, secondHits = nil, 0, 0
    for _, bucket in ipairs(heroes) do
        local hits = 0
        for _, eid in ipairs(bucket.sig or {}) do
            if mine[eid] then hits = hits + 1 end
        end
        if hits > bestHits then
            best, secondHits, bestHits = bucket, bestHits, hits
        elseif hits > secondHits then
            secondHits = hits
        end
    end
    -- ONE OVERLAPPING ENTRY IS NOT AN IDENTIFICATION.
    --
    -- `bestHits > 0` accepted a bucket on a single matching id, and
    -- accepted 3-versus-2 as decisively as 6-versus-0. Both are how a
    -- player gets told they are being compared against their own tree
    -- when they are not. Require two matches and a clear margin over
    -- the runner-up; anything weaker falls through to the honest
    -- unsegmented path below rather than guessing.
    if best and (bestHits < 2 or bestHits <= secondHits + 1) then
        -- Too little talent evidence to pick a bucket. The cast table
        -- may still be unambiguous, and it is better evidence than one
        -- overlapping id.
        local ident = CastIdentifiedTree(prof, heroName)
        if ident then return prof, key, ident end
        return prof, key, {
            mode = "unsegmented", name = heroName,
            why = string.format("weak hero match (%d vs %d entries)",
                bestHits, secondHits),
        }
    end
    if not best or bestHits == 0 then
        -- WHOSE FAULT IS THE MISMATCH?
        --
        -- Two very different situations produced the same "nomatch"
        -- before, and the message blamed the player for both:
        --
        --   1. The signature is made of hero entries, and none are
        --      yours. Genuine: the data covers the other tree only.
        --
        --   2. The signature contains NO hero entries at all, because
        --      the generator clusters over a parse's whole talent list
        --      and can land on two mutually exclusive class talents.
        --      That is not a hero split, it is a build split wearing a
        --      hero label - and reporting "your tree is not in it" to a
        --      player running the most standard build in the game is
        --      simply false.
        --
        -- Case 2 is a limitation of the reference data, and the honest
        -- name for it is the one already used when no split exists:
        -- unsegmented. The comparison still runs against the spec-wide
        -- profile, exactly as it does for any unsegmented spec, and the
        -- blend suppression keeps it from being scored.
        local anyHero = NS.AllHeroEntrySet and NS.AllHeroEntrySet()
        if anyHero then
            local heroSigIds = 0
            for _, bucket in ipairs(heroes) do
                for _, eid in ipairs(bucket.sig or {}) do
                    if anyHero[eid] then heroSigIds = heroSigIds + 1 end
                end
            end
            if heroSigIds == 0 then
                -- The split is class talents, not hero trees. Same
                -- question as the no-bucket path above, same answer.
                local ident = CastIdentifiedTree(prof, heroName)
                if ident then return prof, key, ident end
                return prof, key, {
                    mode = "unsegmented", name = heroName,
                    -- kept for /hind debug and the self test: this is
                    -- not the same as data that was never segmented
                    why = "split does not use hero entries",
                }
            end
        end
        -- The data IS segmented and we could not place this character
        -- in it. That is not the same as unsegmented data, and quietly
        -- handing back the spec-wide blend hides the difference: the
        -- blend contains the other tree, which is precisely what
        -- segmentation exists to remove. Causes include stale data, a
        -- changed entry id, or a generator bug - all worth surfacing.
        return prof, key,
            { mode = "nomatch", name = heroName, samples = 0 }
    end
    local n = tonumber(best.castSamples) or tonumber(best.samples) or 0
    local info = { name = heroName or best.label, samples = n,
                   mode = (n >= NS.HERO_MIN_SAMPLES) and "hero" or "thin" }
    if info.mode == "thin" then
        -- Hand back the thin bucket anyway; the caller decides whether to
        -- compare or to report the gap. What must never happen is
        -- silently substituting the spec-wide blend, which contains the
        -- other tree.
        return best, key, info
    end
    return best, key, info
end

-- ============================================================
-- /hind verify  -  does WCL's namespace match ours?
-- ============================================================

-- reference nodes may be { "123", "456" } or { ["123"] = 9 }
function NS.RefNodes(prof)
    local out = {}
    local n = prof and prof.nodes
    if type(n) ~= "table" then return out end
    for k, v in pairs(n) do
        local raw = (type(k) == "number") and v or k
        local count = (type(k) == "number") and nil or v
        local id = tonumber(tostring(raw):match("^(%d+)"))
        if id then out[#out + 1] = { id = id, count = tonumber(count) } end
    end
    table.sort(out, function(a, b)
        return (a.count or 0) > (b.count or 0)
    end)
    return out
end

local function Overlap(prof, mine)
    local hit, total = 0, 0
    for _, e in ipairs(NS.RefNodes(prof)) do
        total = total + 1
        if mine[e.id] then hit = hit + 1 end
    end
    return hit, total
end

function NS.Verify()
    P("=== namespace check ===")
    local prof, key = NS.MyProfile()
    if not prof then
        P("No reference profile for " .. tostring(key)
          .. ". Generate Reference.lua and drop it in the addon folder.")
        return
    end
    P("profile: " .. key .. "  (" .. tostring(prof.samples) .. " top players)")

    local mine, err = NS.MyTalents()
    if err then P("talent read failed: " .. err) return end
    print(string.format("  your talents: %d nodes, %d entries, %d spells",
        #mine.nodeList, #mine.entryList, #mine.spellList))
    if mine.granted and mine.granted > 0 then
        print(string.format("    (%d of those are granted, not purchased)", mine.granted))
    end

    local hN, tot = Overlap(prof, mine.nodes)
    local hE = select(1, Overlap(prof, mine.entries))
    local hS = select(1, Overlap(prof, mine.spells))
    print(string.format("  reference talent ids: %d", tot))
    print(string.format("    match as nodeID:  %d  (%.0f%%)", hN, tot > 0 and 100 * hN / tot or 0))
    print(string.format("    match as entryID: %d  (%.0f%%)", hE, tot > 0 and 100 * hE / tot or 0))
    print(string.format("    match as spellID: %d  (%.0f%%)", hS, tot > 0 and 100 * hS / tot or 0))

    local best = math.max(hN, hE, hS)
    print(" ")
    if best == 0 then
        print("  |cffff4444No overlap in any namespace.|r WCL talent ids are")
        print("  something else again - we need a mapping table.")
    else
        local which = (best == hN and "nodeID") or (best == hE and "entryID") or "spellID"
        print("  |cff44ff44Namespace is " .. which .. "|r - comparison can be built directly.")
        HindsightDB.namespace = which
    end
    print("  (a perfect score is not expected: you and the top parses")
    print("   genuinely take different talents - that IS the product)")
end

-- ============================================================
-- The comparison
-- ============================================================

-- One place that computes the build difference. The chat command and
-- the window both render this, so they can never disagree.
-- Reference data is a snapshot. Across a season boundary it describes
-- content that no longer exists, and nothing on screen would say so.
function NS.DataAgeDays()
    local meta = NS.ReferenceMeta or {}
    local y, m, d = tostring(meta.generated or ""):match("^(%d+)-(%d+)-(%d+)$")
    if not y then return nil end
    local built = time({ year = tonumber(y), month = tonumber(m),
                         day = tonumber(d), hour = 12 })
    if not built then return nil end
    return math.floor((time() - built) / 86400)
end

-- Every finding carries how sure we are of it. A defensive being
-- available does not mean it should have been pressed - the player may
-- have been stunned, saving it, or facing damage it does not mitigate.
-- Stating confidence is what separates a coach from a stats readout.
-- CONTEXTUAL is separate from LOW: low means we are unsure, contextual
-- means we detected a real difference but the fight explains it, so
-- calling it a mistake would be wrong.
NS.CONFIDENCE = { HIGH = "high", MEDIUM = "medium",
                  LOW = "low", CONTEXTUAL = "contextual" }

-- NOT the same thing as T.ConfidenceColour, which colours EVIDENCE
-- strength (high/moderate/mixed from NS.Confidence). This colours a
-- FINDING (high/medium/low/contextual from NS.CONFIDENCE) - how sure we
-- are it is worth your attention. Both vocabularies contain "high",
-- both functions were called ConfidenceColour, and passing one's value
-- to the other silently returned muted. Two names, no collision.
-- Evidence strength is not badness, and this scale was spending the
-- addon's danger colour on it: a HIGH-confidence finding rendered in
-- the same red used for killing blows and deaths, so "we have strong
-- evidence this is worth a look" read as "this is very bad".
--
-- The locked grammar is violet = you, blue = reference, neutral =
-- agreement, amber = caution, red = something that actually cost you.
-- Confidence gets prominence instead of alarm: full-strength text for
-- HIGH (the brightest thing on a dark panel), then descending attention
-- down to muted. Red stays reserved for Survival where it means what it
-- says.
--
-- MEDIUM was amber and CONTEXTUAL was cyan, which broke the ladder in
-- two different ways. Amber is the attention colour, so a finding we
-- are moderately sure about arrived looking like a caution about the
-- finding itself rather than a note about our own certainty. And cyan
-- is not a confidence at all - it is the spec title, the menu
-- headings, slash commands, the frost school and info notices, so it
-- answered no question here.
--
-- Brightness alone now, the same rule T.Divergence uses for rates and
-- T.StateColour for defensives. The words HIGH, MEDIUM and CONTEXTUAL
-- already say which is which; the colour only has to rank them.
local function FindingColour(level)
    local T = NS.T
    if level == "high" then return T.text end
    if level == "medium" then return T.text2 end
    return T.muted            -- contextual, low, anything unrecognised
end
NS.FindingColour = FindingColour
NS.ConfidenceColour = FindingColour   -- compatibility for older callers

-- Collects the strongest finding from each system, ranked by confidence
-- then by size, so the first screen is an answer rather than a dashboard.
function NS.Priorities()
    local out = {}

    local okB, diff = pcall(NS.BuildDiff)
    if okB and diff then
        -- CONSENSUS, NOT UNANIMITY.
        --
        -- This tested m.count >= diff.samples: every single parse had
        -- to take a talent before the finding could be HIGH. That
        -- worked when the reference was 5 parses, where 5/5 is
        -- ordinary. At 15 parses unanimity is rare, so raising the
        -- sample size from 5 to 15 DOWNGRADED findings: "14 of 15
        -- agree" scored MEDIUM where "5 of 5" had scored HIGH, even
        -- though it is strictly stronger evidence on both axes.
        --
        -- Confidence must be monotone - more agreement and more
        -- samples can never lower it. An 80% share of a field of at
        -- least 8 is consensus; the sample cap below still demotes
        -- anything thinner, so the two rules compose instead of
        -- fighting.
        local CONSENSUS = 0.8
        for _, m in ipairs(diff.missing or {}) do
            local n, k = diff.samples or 0, m.count or 0
            if n > 0 and k > 0 and (k / n) >= CONSENSUS then
                out[#out + 1] = {
                    area = "BUILD", conf = "high",
                    title = m.name,
                    detail = (k >= n)
                        and string.format("All %d sampled parses take this.", n)
                        or string.format("%d of %d sampled parses take this.",
                            k, n),
                    action = "Add it, or copy their build below.",
                    icon = m.icon, spellID = m.spellID,
                    agree = m.count, samples = diff.samples,
                    weight = 100,
                }
            end
        end
        -- SPENDING POINTS NOWHERE THE FIELD SPENDS THEM IS A FINDING.
        --
        -- Talents the player takes that the reference does not were
        -- computed, rendered on the BUILD tab, and then dropped on the
        -- floor: no card count, no finding, no Overview presence. On a
        -- live Shadow Priest that hid five class-tree healing talents
        -- that ZERO of fifteen sampled parses take - five points of
        -- divergence, invisible next to a single missed talent.
        --
        -- Grouped into ONE finding rather than five rows, because five
        -- restatements of one pattern is the crowding Overview exists
        -- to prevent. Deliberately not an accusation: the Priest class
        -- tree offers healing to every spec, and a player who keeps
        -- dying may be buying survivability on purpose. The finding
        -- states the cost and hands over the judgement.
        local strong = {}
        for _, x in ipairs(diff.extra or {}) do
            local n, k = diff.samples or 0, x.count or 0
            if n >= 8 and (k / n) <= 0.2 then strong[#strong + 1] = x end
        end
        if #strong >= 2 then
            local names = {}
            for i = 1, math.min(2, #strong) do names[i] = strong[i].name end
            local shown = table.concat(names, ", ")
            if #strong > 2 then
                shown = shown .. string.format(" and %d more", #strong - 2)
            end
            local maxTaken = 0
            for _, x in ipairs(strong) do
                maxTaken = math.max(maxTaken, x.count or 0)
            end
            out[#out + 1] = {
                area = "BUILD", conf = (#strong >= 3) and "high" or "medium",
                type = "BEHAVIOR",
                title = string.format("%d talents the reference does not take",
                    #strong),
                detail = string.format("%s.  At most %d of %d parses take any"
                    .. " one of them.", shown, maxTaken, diff.samples or 0),
                action = "Not wrong - but that is " .. #strong
                    .. " points. Worth checking what you are buying.",
                icon = strong[1].icon, spellID = strong[1].spellID,
                agree = maxTaken, samples = diff.samples,
                weight = 80,
            }
        end
        if diff.missing and #diff.missing > 0 and #out == 0 then
            local m = diff.missing[1]
            out[#out + 1] = {
                area = "BUILD", conf = "medium", title = m.name,
                detail = string.format("%d of %d sampled parses take this.",
                    m.count or 0, diff.samples or 0),
                action = "Worth trying if it fits your kit.",
                icon = m.icon, spellID = m.spellID,
                agree = m.count, samples = diff.samples,
                weight = 60,
            }
        end
    end

    local okR, rot = pcall(NS.RotationDiff)
    if okR and rot then
        -- undercasting is a real signal; casting more is usually targets
        for _, r in ipairs(rot.rates or {}) do
            if r.delta < -1 and r.theirs > 0 then
                local pct = math.floor(100 * (1 - (r.mine / r.theirs)))
                -- a short pull or a different fight explains a rate gap on
                -- its own, so it is context rather than a finding
                -- THREE AXES, NOT ONE.
                --
                -- `conf` used to carry evidence strength, comparability
                -- AND data quality, all collapsed into "contextual" -
                -- and the UI rendered every "contextual" finding as
                -- "fight-dependent". A live screenshot showed Void
                -- Volley labelled fight-dependent directly above an
                -- action line saying 47% of the reference could not be
                -- matched to castable abilities. The label and the
                -- reason contradicted each other because they were
                -- derived from different causes wearing one flag.
                --
                --   conf   - how much evidence is behind this
                --   limit  - why this evidence cannot be coached from
                --
                -- A short pull is not weak evidence about a different
                -- thing; it is strong evidence about a pull that
                -- cannot fairly be compared. Those need saying
                -- differently.
                local conf = "medium"
                local action = "Work it into your priority."
                local limit, limitWhy
                if rot.warnShort then
                    limit = "COMPARABILITY"
                    limitWhy = "your pull was mostly opener, which skews rates"
                    action = nil
                elseif rot.warnEncounter then
                    limit = "COMPARABILITY"
                    limitWhy = "the reference is from a different fight"
                    action = nil
                elseif pct >= 40 then
                    conf = "high"
                end
                out[#out + 1] = {
                    area = "EXECUTION", conf = conf, title = r.name,
                    type = "BEHAVIOR",
                    limit = limit, limitWhy = limitWhy,
                    detail = string.format("%.1f per minute against their %.1f.",
                        r.mine, r.theirs),
                    -- THE PAIR AS VALUES, not only as a sentence.
                    --
                    -- The prose above is still the row's explanation,
                    -- but a finding whose numbers exist only inside a
                    -- formatted string forces the UI to re-parse them
                    -- to show the comparison with any visual weight.
                    -- Carried as fields, the presentation layer can
                    -- render "4.2 » 5.8 / min" without the analysis
                    -- deciding how it looks.
                    mine = r.mine, theirs = r.theirs, unit = "/ min",
                    action = action,
                    samples = rot.samples,
                    weight = 50 + pct,
                }
                break
            end
        end
        if rot.scores and rot.scores.uptime and rot.scores.uptime.value < 60 then
            out[#out + 1] = {
                area = "EXECUTION", conf = "medium", title = "Downtime",
                detail = rot.scores.uptime.detail or "",
                action = "Look at where the gaps cluster on the timeline.",
                weight = 70,
            }
        end
        for _, fu in ipairs(rot.follows or {}) do
            out[#out + 1] = {
                area = "EXECUTION", conf = "low",
                title = fu.bName .. " after " .. fu.aName,
                detail = string.format("They do it %d%% of the time, you %d%%.",
                    fu.theirs, fu.mine),
                mine = fu.mine, theirs = fu.theirs, unit = "%",
                action = "May depend on procs this cannot see.",
                weight = 30,
            }
            break
        end
    end

    -- deaths: the strongest recurring cause
    local MM = NS.MM
    if MM and MM.Hist and MM.BuildEncounterSummary then
        local sel = NS.SelectedEncounter and NS.SelectedEncounter()
        local key = NS.SelectedDeathKey and select(1, NS.SelectedDeathKey()) or nil
        if key then
            do
                local ok, s = pcall(MM.BuildEncounterSummary, key)
                if ok and s and s.clusters and s.clusters[1] then
                    local c = s.clusters[1]
                    local conf = (c.verdict == "AVOIDABLE") and "high"
                        or (c.verdict == "TELEGRAPHED - TOOLS READY") and "medium" or "low"
                    out[#out + 1] = {
                        area = "SURVIVAL", conf = conf,
                        title = tostring(c.cause or "?"),
                        -- c.n is now the total for this cause across the
                        -- whole encounter (clusters merge by cause), so
                        -- this is the honest number rather than the size
                        -- of the largest time cluster.
                        detail = "Killed you " .. NS.Plural(c.n or 0, "time") .. ".",
                        action = (c.verdict == "TELEGRAPHED - TOOLS READY")
                            and "A personal defensive was ready at this death."
                                .. " Whether it fit this damage is your call."
                            or (c.tip or "Look at the damage chart for the window."),
                        icon = c.icon, spellID = c.causeID,
                        note = c.note,
                        samples = s.pulls,
                        weight = 80 + (c.n or 0) * 5,
                    }
                end
            end
        end
    end

    local rank = { high = 4, medium = 3, contextual = 2, low = 1 }
    -- A BLENDED REFERENCE CANNOT SUPPORT AN EXECUTION FINDING.
    --
    -- With no bucket for the player's hero tree, cast rates are the
    -- average of two different rotations. "Void Blast 21.1 against
    -- their 2.9" is then a fact about the DATA, not about the player,
    -- and presenting it as one of the two things worth looking at
    -- sends someone to fix a rotation that is already correct.
    --
    -- Build findings survive: talents are compared node by node against
    -- players who took them, and a talent nobody in either tree takes
    -- is still a real difference. Survival never used the reference at
    -- all. Only execution is distorted by the blend, so only execution
    -- is capped.
    local blended, idGap = false, nil
    do
        local okR, rot = pcall(NS.RotationDiff)
        local sc = okR and rot and rot.scores
        blended = (sc and sc.blended) or false
        idGap = sc and sc.identityGap
    end
    if blended or idGap then
        -- The cap applies to every execution finding for the SAME
        -- reason, so the reason is stated once. A live screenshot
        -- showed this sentence rendered verbatim under two consecutive
        -- findings; repeated, it stops reading as a caveat and starts
        -- reading as filler, and it buries the evidence line that is
        -- the only thing distinguishing the two rows.
        local said = false
        for _, p in ipairs(out) do
            if p.area == "EXECUTION" then
                -- DATA QUALITY, not fight dependence. The reference
                -- cannot be identified against this player's spellbook;
                -- that is a statement about the DATA, and calling it
                -- "fight-dependent" told the reader the encounter
                -- explained a gap the addon simply could not measure.
                p.limit = "DATA_QUALITY"
                p.capped = true
                -- A limited finding never carries an action. An action
                -- is an imperative, and the whole point of the limit is
                -- that we have not earned the right to issue one.
                p.action = nil
                -- The reason is stated ONCE for the group. Every
                -- execution finding is limited for the same cause, and
                -- a live screenshot showed that sentence repeated
                -- verbatim under two consecutive findings, burying the
                -- evidence line that was the only thing telling them
                -- apart.
                if not said then
                    said = true
                    p.limitWhy = idGap
                        and string.format("%.0f%% of the reference could not be"
                            .. " matched to abilities you can cast", idGap * 100)
                        or "the reference for this encounter mixes both hero trees"
                end
            end
        end
    end
    -- WHEN NOTHING IN AN AREA CAN BE COMPARED, SAY THAT ONCE.
    --
    -- With the reference unidentifiable, every execution finding is
    -- limited for the identical reason, and Overview rendered three
    -- rows of "CANNOT COMPARE" - three restatements of one fact,
    -- crowding out the Build and Survival findings that WERE
    -- comparable. Overview's job is deciding what deserves attention,
    -- and the honest answer here is "not this area, and here is why".
    --
    -- The figures are not lost: the Execution tab still shows every
    -- rate, unscored. This is an editorial decision about the front
    -- page, not a deletion of evidence.
    do
        local exec, limited, why = 0, 0, nil
        for _, p in ipairs(out) do
            if p.area == "EXECUTION" then
                exec = exec + 1
                if p.limit == "DATA_QUALITY" then
                    limited = limited + 1
                    why = why or p.limitWhy
                end
            end
        end
        if exec > 1 and limited == exec then
            local kept = {}
            for _, p in ipairs(out) do
                if p.area ~= "EXECUTION" then kept[#kept + 1] = p end
            end
            kept[#kept + 1] = {
                area = "EXECUTION", type = "DATA_QUALITY",
                conf = "low", limit = "DATA_QUALITY",
                title = "Execution not compared on this fight",
                detail = string.format(
                    "%d rate difference%s measured, none of them scorable.",
                    exec, exec == 1 and "" or "s"),
                limitWhy = why
                    or "the reference could not be matched to your spellbook",
                weight = 0,
            }
            out = kept
        end
    end
    -- Cap every finding's confidence by the sample behind it, exactly as
    -- the scorecard does. Without this, one screen showed "Low sample ·
    -- 3 logs" on a card and "HIGH · 3 samples" on a finding computed
    -- from those same three logs.
    for _, p in ipairs(out) do
        local n = tonumber(p.samples) or 0
        if n > 0 and n < 5 and not p.limit then
            p.conf = "low"
            p.capped = true
            -- The ACTION has to be capped with the confidence. The
            -- action string was written when the finding was medium, so
            -- a capped row read 'LOW - we cannot see enough to judge
            -- it' directly above 'Work it into your priority', an
            -- imperative the label had just withdrawn the evidence for.
            -- A LOW finding is a lead; say so.
            -- "sample", not "cast log": survival findings count pulls
            -- and build findings count builds, and this pass sees all
            -- three areas.
            p.action = string.format(
                "Only %s behind this - a lead to check against your own"
                .. " read of the fight, not a verdict.",
                NS.Plural(n, "sample"))
        elseif n > 0 and n < 8 and p.conf == "high" then
            p.conf = "medium"
            p.capped = true
        end
    end

    table.sort(out, function(a, b)
        -- A LIMITED finding sorts below every coachable one regardless
        -- of evidence strength. Strong evidence you cannot fairly
        -- compare is not a stronger recommendation than weak evidence
        -- you can - it is not a recommendation at all, and it was
        -- outranking real findings because "contextual" sat above
        -- "low" on the single confidence scale.
        local al = a.limit and 0 or 1
        local bl = b.limit and 0 or 1
        if al ~= bl then return al > bl end
        if rank[a.conf] ~= rank[b.conf] then return rank[a.conf] > rank[b.conf] end
        return a.weight > b.weight
    end)

    -- Collapse unanimous talent misses into ONE finding. Three rows each
    -- reading "every one of the top 10 takes this / add it, or copy their
    -- build below" is one finding printed three times, and it pushes the
    -- genuinely different things off the list.
    local unanimous, rest = {}, {}
    for _, p in ipairs(out) do
        if p.area == "BUILD" and p.agree and p.samples
           and p.agree >= p.samples and p.samples >= 5 then
            unanimous[#unanimous + 1] = p
        else
            rest[#rest + 1] = p
        end
    end
    if #unanimous >= 3 then
        local names = {}
        for i = 1, math.min(4, #unanimous) do names[i] = unanimous[i].title end
        local more = #unanimous - #names
        table.insert(rest, 1, {
            area = "BUILD", conf = "high",
            agree = unanimous[1].agree, samples = unanimous[1].samples,
            icon = unanimous[1].icon,
            title = string.format("%d talents every sampled parse takes",
                #unanimous),
            detail = table.concat(names, ", ")
                .. (more > 0 and string.format(" and %d more", more) or ""),
            action = "Copy their build below, or add them one at a time.",
            weight = 120,
        })
        out = rest
    end
    return out
end

-- Status, not a score. "100 minus a penalty I chose" cannot answer the
-- question a good player will ask - why am I a 78 - so the overview
-- reports what we can defend: how many differences, and how sure we are.
-- `kind` matters: "ALIGNED" is a sensible word for a build and a
-- meaningless one for deaths. Survival is not measuring agreement with
-- anybody, it is counting things that keep killing you.
--
-- Thresholds are on the TOTAL, not on how confident we are about each
-- one. Two differences is two differences; calling it "MANY" because
-- both happened to be unanimous overstated a small gap.
-- `highIssues` was dropped from the non-survival path when thresholds
-- moved to the total; it is kept only because the survival branch uses
-- it, and named so the next reader does not take it for a bug.
local function Status(highIssues, total, kind)
    if kind == "survival" then
        if total == 0 then return "NO PATTERN", "good" end
        if total == 1 then return "ONE PATTERN", "warn" end
        return "RECURRING", "bad"
    end
    if total == 0 then return "MATCHES", "good" end
    if total <= 2 then return "CLOSE", "good" end
    if total <= 5 then return "SOME DIFFERENCES", "warn" end
    return "MANY DIFFERENCES", "bad"
end
NS.Status = Status

function NS.Areas()
    local out = {}

    local okB, diff = pcall(NS.BuildDiff)
    if okB and diff then
        -- A DIFFERENCE IS A DIFFERENCE IN EITHER DIRECTION.
        --
        -- This counted only diff.missing, so the card read "1
        -- difference" while the BUILD tab below it listed one missed
        -- reference choice AND five talents no sampled parse takes.
        -- Points spent where nobody spends them cost exactly as much
        -- as points not spent where everybody does; leaving them out
        -- of the count made the card disagree with its own tab.
        -- Say that the comparison is partial. Silently showing a
        -- shorter list is its own kind of lying: the reader has no way
        -- to know hero talents were left out.
        -- SHORT ENOUGH FOR THE ROW IT LIVES IN.
        --
        -- "hero talents excluded - reference is not hero-matched" is 52
        -- characters in a card row that fits about 50, so it wrapped -
        -- and the second line rendered through the card's bottom edge,
        -- across the "view" affordance. The half after the dash is
        -- already the banner at the top of every tab, stated in full
        -- with its consequences. What the card has to carry is the part
        -- that is specific to THIS count.
        local heroNote = diff.heroBlind
            and "hero talents excluded from this count"
            or nil
        local unanimous, total, topAgree = 0, 0, 0
        for _, x in ipairs(diff.extra or {}) do
            local _ = x
            total = total + 1
        end
        for _, m in ipairs(diff.missing or {}) do
            total = total + 1
            if m.count and diff.samples and m.count >= diff.samples then
                unanimous = unanimous + 1
            end
            -- Strongest agreement present, which unlike a unanimity
            -- count does not collapse to zero as the sample grows.
            if (m.count or 0) > topAgree then topAgree = m.count end
        end
        local label, kind = Status(unanimous, total)
        out.build = { label = label, kind = kind,
            -- The headline: a count of evidence, not a grade. Reads as
            -- "BUILD / 2 differences" rather than "BUILD / CLOSE".
            count = (total == 0) and "no differences"
                or string.format("%d difference%s", total,
                    total == 1 and "" or "s"),
            -- meter: how aligned the build is. Unanimous picks count
            -- double - missing what all ten take is the real gap.
            meter = math.max(0, 1 - (total + unanimous) / 8),
            -- The headline now states the count, so the detail must
            -- ADD to it rather than repeat it. "1 difference" above
            -- "1 difference, 0 taken by all 21" spends two lines
            -- saying one thing and makes the card look padded.
            -- Counting only UNANIMOUS picks made this read "0 taken by
            -- all 15" beneath "1 difference" - a true statement that
            -- looks like a broken one, and one that degenerates to
            -- zero for exactly the larger samples that are better
            -- evidence. Report the strongest agreement actually
            -- present instead.
            detail = (total == 0) and "matches the reference builds"
                or heroNote
                or ((topAgree > 0 and diff.samples)
                    and string.format("strongest: %d of %d take it",
                        topAgree, diff.samples)
                    or string.format("%d to review", total)),
            samples = diff.samples }
    end

    local okR, rot = pcall(NS.RotationDiff)
    if okR and rot then
        local high, total = 0, 0
        for _, r in ipairs(rot.rates or {}) do
            if r.delta < -1 then
                total = total + 1
                if r.theirs > 0 and r.mine < r.theirs * 0.6 then high = high + 1 end
            end
        end
        total = total + #(rot.follows or {})
        local label, kind = Status(high, total)
        -- A card cannot claim a count the findings beneath it disown.
        --
        -- Short pulls already suppressed the verdict here, but the
        -- identity gap and the blended reference did not reach this
        -- function at all - so a live screenshot showed "EXECUTION / 4
        -- differences / 1 significant" sitting directly above two
        -- findings both saying the comparison could not be made. The
        -- card counted rate rows; the findings knew the rows were
        -- built on a reference we could not identify.
        local sc = rot.scores or {}
        local uncomparable = rot.warnShort or rot.warnEncounter
            or sc.identityGap or sc.blended
        if uncomparable then
            label, kind = "LIMITED", "info"
        end
        out.execution = { label = label, kind = kind,
            count = uncomparable and "not comparable"
                or ((total == 0) and "in line"
                    or string.format("%d difference%s", total,
                        total == 1 and "" or "s")),
            -- was fed by the composite score, which no longer exists.
            -- Count of differences is the same evidence the detail line
            -- states, so the meter and the text now agree.
            meter = (total > 0) and math.max(0, 1 - (total + high) / 8) or 1,
            detail = rot.warnShort and "pull too short to compare fairly"
                or rot.warnEncounter and "reference is from another fight"
                -- "1 significant" under "not comparable" was the same
                -- contradiction one line lower down.
                or (sc.identityGap and string.format(
                        "%.0f%% of the reference is unidentifiable",
                        sc.identityGap * 100))
                or (sc.blended and "reference mixes both hero trees")
                or ((total == 0) and "in line with the reference"
                    or string.format("%d significant", high)),
            samples = rot.samples }
    end

    local MM = NS.MM
    if MM and MM.Hist then
        local sel = NS.SelectedEncounter and NS.SelectedEncounter()
        local hist = MM.Hist()
        -- Dungeon deaths live in hist.runs, boss deaths in
        -- hist.encounters. This looked only in encounters, so after a
        -- key the Overview card read "SURVIVAL - NOT YET - records
        -- deaths as you pull this boss" while the Survival tab three
        -- clicks away showed 11 deaths across 5 runs. Two screens
        -- contradicting each other is worse than either being wrong,
        -- because now the reader cannot trust either.
        -- BOTH stores, not either/or. In a key, boss deaths land in
        -- hist.encounters (ENCOUNTER_START fires for dungeon bosses)
        -- while trash deaths land in hist.runs - so a dungeon can have
        -- data in either or both. Checking only one produced the exact
        -- contradiction this was meant to fix, just from the other
        -- side: a card reading "NOT YET" directly above a finding that
        -- said the same boss killed you twice.
        local isDungeon = sel and sel.kind == "dungeon"
        local selectedKey, selectedHistory = NS.SelectedDeathKey()
        local key = (not isDungeon) and selectedKey or nil
        local runKey = isDungeon and selectedKey or nil
        if runKey and MM.BuildRunSummary then
            local ok, s = pcall(MM.BuildRunSummary, runKey)
            if ok and s and (s.totalDeaths or 0) > 0 then
                local n = s.totalDeaths or 0
                local runs = s.runs or 0
                out.survival = {
                    -- the dungeon path needs the count headline too;
                    -- patching only the boss path would have left the
                    -- two survival routes reading differently on the
                    -- same screen depending on what you last ran
                    count = string.format("%d death%s", n,
                        n == 1 and "" or "s"),
                    label = (n == 0) and "CLEAN" or (n <= runs) and "STEADY"
                        or "DYING",
                    kind = (n == 0) and "good" or (n <= runs) and "warn"
                        or "bad",
                    meter = math.max(0, 1 - n / math.max(1, runs * 3)),
                    detail = string.format("%d death%s across %d run%s",
                        n, n == 1 and "" or "s", runs, runs == 1 and "" or "s"),
                }
            end
        end
        if key then
            do
                local ok, s = pcall(MM.BuildEncounterSummary, key)
                if ok and s then
                    -- A cluster of one is a death, not a pattern. Counting
                    -- singletons made the card say "2 recurring patterns"
                    -- directly above a finding reading "killed you 1 time"
                    -- - both computed from the same clusters.
                    local recurring, avoidable, singles, deaths = 0, 0, 0, 0
                    for _, c in ipairs(s.clusters or {}) do
                        local n = c.n or 0
                        deaths = deaths + n
                        if n >= 2 then
                            recurring = recurring + 1
                            if c.verdict == "AVOIDABLE" then
                                avoidable = avoidable + 1
                            end
                        else
                            singles = singles + 1
                        end
                    end
                    -- BuildEncounterSummary keeps only the top 3 clusters
                    -- (math.min(3, #clusters) in MM_Analysis), so summing
                    -- c.n across them undercounts whenever a fourth cause
                    -- exists: the Survival tab read 6 deaths from
                    -- totalDeaths while this card read 4 from the clusters,
                    -- about the same encounter, on the same screen refresh.
                    -- totalDeaths counts every death and is the honest one.
                    deaths = s.totalDeaths or deaths
                    local label, kind = Status(avoidable, recurring, "survival")
                    out.survival = { label = label, kind = kind,
                        -- `deaths`, not `n`. I reused the dungeon
                        -- path's variable name here; in this scope `n`
                        -- is the per-cause counter from the loop above
                        -- and is nil by the time this runs. Copying a
                        -- line between two branches copies its
                        -- assumptions about scope with it.
                        count = NS.Plural(deaths, "death"),
                        -- meter: patterns weigh double when avoidable
                        meter = math.max(0, 1 - (recurring + avoidable) / 5),
                        detail = (recurring == 0)
                            and ((deaths == 0)
                                and ("no deaths over "
                                    .. NS.Plural(s.pulls or 0, "pull"))
                                or (NS.Plural(deaths, "death")
                                    .. ", no repeating cause yet"))
                            or (NS.Plural(recurring, "recurring cause")
                                .. " over " .. NS.Plural(s.pulls or 0, "pull")),
                        samples = s.pulls }
                end
            end
        end
    end
    return out
end

-- ---- diff cache -------------------------------------------------
-- BuildDiff walks ~100 talent nodes at several protected calls each,
-- and one overview render reaches it four times through Areas() and
-- Priorities(). It used to be memoised on GetTime(), i.e. "same frame",
-- which was cheap but wrong in two ways: it re-computed on every new
-- frame even when nothing had changed, and it lived in UI.lua wrapping
-- a function defined here - invisible to anyone reading Core.
--
-- Keyed on state instead. Nothing these functions read can change
-- without one of the invalidating events firing, so the cache is both
-- longer-lived and more honest about WHY it is valid.
local diffCache = {}
function NS.InvalidateDiff(why)
    diffCache = {}
    NS._diffInvalidatedBy = why    -- surfaced by /hind debug
end

local function Cached(name, fn)
    return function()
        -- Key on the build, not just the name. The cache was a bare memo
        -- cleared only when some event remembered to call
        -- InvalidateDiff; miss one path - a loadout swap, a hero tree
        -- change, anything that does not fire the events we listen for -
        -- and it keeps serving the previous build's answer forever. Now
        -- a stale entry cannot be returned: the identity that produced
        -- it has to match the identity asking for it. Catching the
        -- events is still worth doing, this just means missing one is
        -- no longer a correctness bug.
        local lp = HindsightCharDB and HindsightCharDB.lastPull
        local id = ((NS.CurrentBuildKey and NS.CurrentBuildKey()) or "?")
            .. "#" .. tostring(lp and lp.stamp or "-")
            .. "#" .. tostring(HindsightDB and HindsightDB.encounter or "-")
        local hit = diffCache[name]
        if hit ~= nil and hit[3] == id then return hit[1], hit[2] end
        local a, b = fn()
        diffCache[name] = { a, b, id }
        return a, b
    end
end

function NS.BuildDiff()
    -- Hero-segmented when the data supports it. A talent consensus
    -- drawn from both hero trees recommends nodes half the sample
    -- cannot take, which is the "it says take Dire Beast and we don't
    -- take Dire Beast" report.
    local prof, key, hero = NS.HeroProfile()
    if not prof then return nil end
    local mine = NS.MyTalents()
    local names = NS.EntryNames()

    -- AN UNSEGMENTED REFERENCE CANNOT JUDGE HERO TALENTS.
    --
    -- hero.mode was computed, reported in selftest, and then ignored
    -- here: the build diff ran identically whether the reference
    -- matched the player's hero tree or not. On a live Voidweaver
    -- Shadow Priest against an unsegmented Blinding Vale field - which
    -- is almost entirely Archon - that produced 23 "missing" talents
    -- (Sustained Potency, Power Surge, Energy Conservation: all Archon)
    -- and 23 "unique" ones (Collapsing Void, Devour Matter, Dark
    -- Energy: all Voidweaver). Forty-six confident rows, every one of
    -- them just the two players having picked different hero trees.
    --
    -- Class and spec talents are still comparable and still worth
    -- showing. Only the hero portion is meaningless, so only the hero
    -- portion is dropped. AllHeroEntrySet covers every hero node in
    -- the class - not merely the player's own tree - so both
    -- directions of the phantom diff go, not just the near half.
    local heroBlind = NS.HeroBlindSet(hero, prof)

    local function identity(entryID)
        local info = names[entryID]
        if info and info.name then return "n" .. info.name end
        if info and info.spellID then return "s" .. info.spellID end
        return "e" .. entryID
    end

    -- Keep the icon and spell id alongside the name, keyed the SAME way
    -- the extras list is keyed. The extras loop looked up names[k] where
    -- k is an identity string ("nMindbender") and names is keyed by
    -- entryID, so it was always nil - every extra rendered with the red
    -- "?" fallback texture, four in a row, which reads as a broken
    -- panel rather than a missing field.
    local mineKeys, mineNames = {}, {}
    local mineIcons, mineSpells = {}, {}
    local heroSkipped = 0
    for entryID in pairs(mine.entries) do
        if heroBlind and heroBlind[entryID] then
            heroSkipped = heroSkipped + 1
        else
            local k = identity(entryID)
            local info = names[entryID]
            mineKeys[k] = true
            mineNames[k] = info and info.name
            mineIcons[k] = info and info.icon
            mineSpells[k] = info and info.spellID
        end
    end

    local out = { key = key, samples = prof.samples or 0,
                  hero = hero,
                  -- set when hero talents were excluded because the
                  -- reference is not segmented to the player's tree
                  heroBlind = heroBlind and true or nil,
                  missing = {}, split = {}, extra = {} }

    local all = {}
    local seen = {}
    for _, e in ipairs(NS.RefNodes(prof)) do
        local k = identity(e.id)
        if heroBlind and heroBlind[e.id] then
            heroSkipped = heroSkipped + 1
        elseif not mineKeys[k] then
            local info = names[e.id]
            local nm = (info and info.name) or ("entry " .. e.id)
            if seen[k] then
                local prev = all[seen[k]]
                if (e.count or 0) > (prev.count or 0) then prev.count = e.count end
            else
                local icon = info and info.icon
                if not icon and info and info.spellID and NS.SpellTexture then
                    icon = NS.SpellTexture(info.spellID)
                end
                all[#all + 1] = { name = nm, count = e.count,
                    icon = icon, spellID = info and info.spellID,
                    nodeID = info and info.nodeID }
                seen[k] = #all
            end
        end
    end
    -- 10/10 is a rule. 5/10 is a preference. Presenting them in one list
    -- as "the reference takes these" is what made copying a named build and
    -- then being told the build is wrong look like a bug - the named
    -- parser IS one of the 5 who skip the coin-flip talent.
    local CONSENSUS = 0.8
    for _, m in ipairs(all) do
        if m.count and out.samples > 0
           and (m.count / out.samples) >= CONSENSUS then
            out.missing[#out.missing + 1] = m
        else
            out.split[#out.split + 1] = m
        end
    end
    table.sort(out.missing, function(a, b)
        return (a.count or 0) > (b.count or 0)
    end)
    table.sort(out.split, function(a, b)
        return (a.count or 0) > (b.count or 0)
    end)

    -- Carry the reference COUNT through, not just the name. The list
    -- read as seven bare names, so "Mindbender" and "Shadowfiend" were
    -- indistinguishable from each other and from something literally
    -- nobody takes - when "3 of 24" and "11 of 24" are completely
    -- different findings. RefNodes already returns minority picks with
    -- their counts; the loop was throwing the number away.
    local theirs, theirCount = {}, {}
    for _, e in ipairs(NS.RefNodes(prof)) do
        local id = identity(e.id)
        theirs[id] = true
        theirCount[id] = e.count
    end
    local seenX = {}
    for k in pairs(mineKeys) do
        local nm = mineNames[k]
        local majority = theirCount[k] and (out.samples or 0) > 0
            and theirCount[k] >= out.samples / 2
        if nm and not majority and not seenX[nm] then
            seenX[nm] = true
            out.extra[#out.extra + 1] = {
                name = nm, count = theirCount[k],
                icon = mineIcons[k], spellID = mineSpells[k],
            }
        end
    end
    table.sort(out.extra, function(a, b)
        if (a.count or 0) ~= (b.count or 0) then
            return (a.count or 0) > (b.count or 0)
        end
        return tostring(a.name) < tostring(b.name)
    end)

    -- only the weapon enchant matters; the rest is noise
    local gear = NS.MyGear()
    local want = (prof.enchants or {}).mainhand
    local have = gear.mainhand
    out.weaponTheirs, out.weaponMine = want, have and have.enchant
    if gear.__readable == false then
        -- not "ok": we simply do not know
        out.weapon = "unknown"
    elseif want and have and not have.enchant then
        out.weapon = "missing"
    elseif want and have and have.enchant ~= want then
        out.weapon = "differs"
    else
        out.weapon = "ok"
    end

    if prof.externals and #prof.externals > 0 then
        out.externals = table.concat(prof.externals, ", ")
    end

    -- Full enchant/gem readiness. The data ships enchants for up to nine
    -- slots and gems for every socket, and only the mainhand was ever
    -- checked - so a missing chest enchant went unmentioned while the
    -- headline called the weapon the #1 danger. Now it's one band on the
    -- overview: the single highest-value catch this addon can make,
    -- because it's a fix you can apply before the pull.
    do
        local missingEnch, missingGems = {}, 0
        for slot, want in pairs(prof.enchants or {}) do
            local have = gear[slot]
            -- only flag slots the character actually has filled
            if want and have and not have.enchant then
                missingEnch[#missingEnch + 1] = slot
            end
        end
        table.sort(missingEnch)
        for slot in pairs(prof.gems or {}) do
            local have = gear[slot]
            -- ParseLink returns gems as a 4-slot table of ids (nil where
            -- empty), not a count - treat "no non-nil entry" as unsocketed
            if have then
                local any = false
                for _, gid in pairs(have.gems or {}) do
                    if gid and gid ~= 0 then any = true break end
                end
                if not any then missingGems = missingGems + 1 end
            end
        end
        out.prep = {
            enchMissing = missingEnch,
            enchTotal = 0,
            gemMissing = missingGems,
            weapon = out.weapon,
            -- false when the gear API could not be read at all. The band
            -- must say so rather than render a pass it cannot support.
            readable = (gear.__readable ~= false),
        }
        for _ in pairs(prof.enchants or {}) do
            out.prep.enchTotal = out.prep.enchTotal + 1
        end
    end
    -- Raider.IO strings first: they are known-good. Self-encoded strings
    -- are only used if a verified format has been found.
    -- The log's own build wins: it is what the boss actually died to.
    -- Raider.IO reports the character's CURRENT spec, which after a raid
    -- night is frequently their key build instead.
    if HindsightDB.encoderOK and NS.TopBuildString then
        local str, who = NS.TopBuildString()
        if str then
            out.loadout = str
            -- phrasing has to work for both a real name and an
            -- anonymised label ("a top parse"), so no possessive
            -- Just the provenance. This used to append "- the build
            -- they killed with", which quietly claims the build CAUSED
            -- the kill - the strongest endorsement on the tab, baked
            -- into the data rather than the display, so a check that
            -- scanned UI.lua for the phrase passed while it still
            -- shipped. The sentence around this already says what it
            -- is; the source is only who it came from.
            out.loadoutSource = who or "a logged parse"
            out.loadoutFromLog = true
        end
    end
    if not out.loadout then
        out.loadout, out.loadoutSource = prof.loadout, prof.loadoutSource
    end

    -- The import string comes from Raider.IO, which reports the
    -- character's CURRENT build. After a raid night that is frequently
    -- their key build, not the one they killed with - so compare it
    -- against the talents the log actually recorded and say so when they
    -- disagree, rather than presenting a mismatched string as "the build".
    if out.loadout and not out.loadoutFromLog
       and prof.loadoutNodes and #prof.loadoutNodes > 0 then
        local theirs = NS.TheirNodeSet(prof)
        local have, total = 0, 0
        for _, nid in ipairs(prof.loadoutNodes) do
            total = total + 1
            if theirs[nid] then have = have + 1 end
        end
        local consensusN = 0
        for _ in pairs(theirs) do consensusN = consensusN + 1 end
        if total > 0 and consensusN > 0 then
            local overlap = have / math.min(total, consensusN)
            out.loadoutMatch = math.floor(overlap * 100)
            out.loadoutStale = overlap < 0.75
        end
    end
    -- (A second NS.TopBuildString() attempt used to sit here. It was
    -- unreachable: it required out.loadout to be nil, which means the
    -- identical call above had already returned nil under identical
    -- state, so it would return nil again. It also reintroduced the
    -- "killing build" phrasing that the block above deliberately dropped
    -- for over-claiming causation. Removed.)

    -- The single most useful output is one sentence naming the thing to
    -- fix first. Ranked by how certain we are it is actually wrong.
    local unanimous = {}
    for _, m in ipairs(out.missing) do
        if m.count and out.samples > 0 and m.count >= out.samples then
            unanimous[#unanimous + 1] = m.name
        end
    end
    if out.weapon == "missing" then
        out.headline = "Your weapon has no enchant."
        out.headlineKind = "danger"
    elseif #unanimous > 0 then
        out.headline = string.format("%s %s taken by all %d sampled parses.",
            table.concat(unanimous, ", ", 1, math.min(2, #unanimous)),
            #unanimous == 1 and "is" or "are", out.samples)
        out.headlineKind = "danger"
    elseif #out.missing > 0 then
        local m = out.missing[1]
        out.headline = string.format("%s is taken by %d of %d, not you.",
            m.name, m.count or 0, out.samples)
        out.headlineKind = "warning"
    else
        out.headline = "Your build matches the reference."
        out.headlineKind = "success"
    end
    return out
end

function NS.Compare()
    local prof, key, hero = NS.HeroProfile()
    if not prof then
        P("No reference data for " .. tostring(key) .. ".")
        return
    end
    local mine = NS.MyTalents()
    local names = NS.EntryNames()

    -- Same rule as BuildDiff: an unsegmented reference cannot judge
    -- hero talents. This path is a SECOND implementation of the same
    -- comparison, and fixing only the UI one left /hind chat still
    -- reporting 23 Archon talents as "missing" to a Voidweaver and 23
    -- Voidweaver talents as "unique" - the very output used to verify
    -- the fix. Two code paths for one comparison is how that survives;
    -- until they are merged, every rule has to be applied twice.
    local heroBlind = NS.HeroBlindSet(hero, prof)

    -- A talent can exist under several entry ids (different nodes, ranks,
    -- class vs hero tree), so diffing raw ids reported Soul Leech as
    -- "missing" for someone who has it, and listed the same talent twice.
    -- Resolve both sides to the underlying spell before comparing.
    -- Name first, not spellID: the same talent resolves to different
    -- definitions depending on which node/tree it was taken from, so
    -- spell-based identity still reported Soul Leech as missing for a
    -- player who has it, and listed Shadow of Nathreza twice.
    local function identity(entryID)
        local info = names[entryID]
        if info and info.name then return "n" .. info.name end
        if info and info.spellID then return "s" .. info.spellID end
        return "e" .. entryID
    end

    local mineKeys, mineNames = {}, {}
    local heroSkipped = 0
    for entryID in pairs(mine.entries) do
        if heroBlind and heroBlind[entryID] then
            heroSkipped = heroSkipped + 1
        else
            local k = identity(entryID)
            mineKeys[k] = true
            mineNames[k] = names[entryID] and names[entryID].name
        end
    end

    P(string.format("=== you vs %d sampled parses  %s ===", prof.samples or 0, key))
    if heroBlind then
        print("  |cff888888hero talents excluded: this encounter's reference"
            .. " is not matched to your hero tree|r")
    end

    local total = prof.samples or 0
    local missing, seen = {}, {}
    for _, e in ipairs(NS.RefNodes(prof)) do
        local k = identity(e.id)
        if heroBlind and heroBlind[e.id] then
            heroSkipped = heroSkipped + 1
        elseif not mineKeys[k] then
            local nm = (names[e.id] and names[e.id].name) or ("entry " .. e.id)
            if seen[k] then
                -- same talent under another id: keep the strongest signal
                local prev = missing[seen[k]]
                if (e.count or 0) > (prev.count or 0) then prev.count = e.count end
            else
                missing[#missing + 1] = { name = nm, count = e.count }
                seen[k] = #missing
            end
        end
    end
    if #missing > 0 then
        print(string.format("  |cffffcc00talents %d sampled parses take that you don't: %d|r",
            total, #missing))
        for i = 1, math.min(10, #missing) do
            local m = missing[i]
            if m.count and total > 0 then
                local tag = ""
                if m.count == total then
                    tag = "  |cffff6666unanimous|r"
                elseif m.count / total < 0.6 then
                    tag = "  |cff888888split|r"
                end
                print(string.format("    |cffffffff%s|r  |cff888888(%d of %d)|r%s",
                    m.name, m.count, total, tag))
            else
                print("    |cffffffff" .. m.name .. "|r")
            end
        end
        if #missing > 10 then
            print(string.format("    ... and %d more", #missing - 10))
        end
    else
        print("  |cff44ff44talents: no differences|r")
    end

    -- and the reverse: what you take that none of them do
    local theirs = {}
    for _, e in ipairs(NS.RefNodes(prof)) do theirs[identity(e.id)] = true end
    local extra, seenX = {}, {}
    for k in pairs(mineKeys) do
        if not theirs[k] and mineNames[k] and not seenX[mineNames[k]] then
            seenX[mineNames[k]] = true
            extra[#extra + 1] = mineNames[k]
        end
    end
    if #extra > 0 then
        table.sort(extra)
        print(string.format("  |cff888888you take %d none of them do:|r %s",
            #extra, table.concat(extra, ", ", 1, math.min(6, #extra))))
    end

    -- enchants and gems: the most commonly wrong thing, and the easiest to fix
    local gear = NS.MyGear()
    local gaps = 0
    for slot, want in pairs(prof.enchants or {}) do
        local have = gear[slot]
        if have and not have.enchant then
            gaps = gaps + 1
            print(string.format("  |cffff4444%s has no enchant|r (top parses use %s)",
                slot, tostring(want)))
        elseif have and have.enchant ~= want then
            -- often just a lower rank of the same enchant, so this is
            -- information rather than an error
            print(string.format("  |cff888888%s: different enchant (yours %s, theirs %s)|r",
                slot, tostring(have.enchant), tostring(want)))
        end
    end
    for slot, want in pairs(prof.gems or {}) do
        local have = gear[slot]
        if have and not (have.gems and have.gems[1]) then
            gaps = gaps + 1
            print(string.format("  |cffff4444%s socket is empty|r (top parses use %s)",
                slot, tostring(want)))
        end
    end
    if gaps == 0 then print("  |cff44ff44enchants and gems: nothing missing|r") end

    if prof.externals and #prof.externals > 0 then
        print("  |cff888888context: top parses received " ..
            table.concat(prof.externals, ", ") .. "|r")
    end
end

-- ============================================================

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
-- The average raider will never open this window unprompted, so say one
-- quiet line at the moment it can still be acted on. Chat only, never a
-- popup: interrupting someone mid-buff is how an addon gets uninstalled.
f:RegisterEvent("READY_CHECK")
f:RegisterEvent("ENCOUNTER_START")
f:RegisterEvent("ENCOUNTER_END")
-- pcall-registered: a client that does not know this event must not
-- take the whole handler down with it.
pcall(f.RegisterEvent, f, "CHALLENGE_MODE_START")
pcall(f.RegisterEvent, f, "PLAYER_EQUIPMENT_CHANGED")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
pcall(f.RegisterEvent, f, "PLAYER_SPECIALIZATION_CHANGED")
pcall(f.RegisterEvent, f, "TRAIT_CONFIG_UPDATED")
pcall(f.RegisterEvent, f, "ACTIVE_COMBAT_CONFIG_CHANGED")
f:SetScript("OnEvent", NS.Guarded(function(self, event, name, arg2)
    if event == "ADDON_LOADED" and name == ADDON_NAME then
        HindsightDB = HindsightDB or {}
        -- Schema stamp. Twenty-five versions in there was no way to tell
        -- which shape a stored DB was written under, and C.migrated is a
        -- boolean that only works once. Branch future migrations on this.
        if HindsightDB.schema == nil then
            -- nil means "written before stamping existed", which is
            -- shape-identical to 1; treat it as 1 rather than migrating.
            HindsightDB.schema = NS.DB_SCHEMA
        elseif HindsightDB.schema < NS.DB_SCHEMA then
            -- room for a real migration; nothing to do at schema 1
            HindsightDB.schema = NS.DB_SCHEMA
        end
        -- auto open ships OFF: a 1120x830 window appearing over the
        -- raid frames on ready check is opt-in behaviour (/hind auto)
        if HindsightDB.noAuto == nil then HindsightDB.noAuto = true end
        -- A saved selection can outlive the data that defined it: swap
        -- in a new season's SpecData and the stored id points at
        -- nothing. SelectedEncounter() then silently falls back to
        -- list[1] - a raid boss - so SURVIVAL looked in boss history
        -- for a dungeon run (nothing), and EXECUTION compared a key
        -- pull against a raid reference. Both tabs "broken" by one
        -- stale id, with no signal. Clear it, say so once, and let
        -- auto-select re-pick from the zone you are actually in.
        local saved = HindsightDB.encounter
        if saved then
            local found
            for _, e in ipairs(NS.Encounters() or {}) do
                if e.id == saved then found = true break end
            end
            if not found then
                HindsightDB.encounter = nil
                C_Timer.After(5, function()
                    P("Reference data changed seasons - your saved encounter"
                        .. " isn't in this data. Re-selecting automatically;"
                        .. " /hind picks if it chooses wrong.")
                end)
            end
        end
    elseif event == "TRAIT_CONFIG_UPDATED" or event == "ACTIVE_COMBAT_CONFIG_CHANGED" then
        NS._names, NS._treeMap, NS._activeSubFor, NS._role = nil, nil, nil, nil
        -- Override chains are talent-dependent, so a respec can relink
        -- them. CanonReset's own comment names this as the invalidation
        -- moment, but nothing ever called it here - the only caller was
        -- ReferenceCasts, on a spec-key change. Respec inside the same
        -- spec left every fold computed under the previous tree.
        if NS.CanonReset then NS.CanonReset() end
        -- Re-read Blizzard's override pairs: a respec can add or remove
        -- them, and CanonReset above just cleared the folds that
        -- depended on them.
        if NS.RegisterTalentOverrides then NS.RegisterTalentOverrides() end
        -- The shipped pairs are keyed by Class:Spec, so a spec change
        -- points at a different set. Re-registered here, then user
        -- relations replayed on top so a hand-corrected pair survives
        -- the swap.
        if NS.RegisterShippedRelations then
            pcall(NS.RegisterShippedRelations)
            if NS.ApplyUserRelations then pcall(NS.ApplyUserRelations) end
        end
        NS.InvalidateDiff(event)
        if NS.Refresh then NS.Refresh() end

    elseif event == "PLAYER_ENTERING_WORLD" then
        NS.InstallDiffCache()
        C_Timer.After(3, function()
            if NS.AutoSelectEncounter then NS.AutoSelectEncounter(nil) end
        end)

    elseif event == "ENCOUNTER_START" then
        -- ENCOUNTER_START(encounterID, encounterName, ...): the id is
        -- locale-proof, the name is not
        if NS.AutoSelectEncounter then
            -- `arg1` is not a variable here - it is a nil global. The
            -- handler signature is (self, event, name, arg2), and for
            -- ENCOUNTER_START `name` IS the encounterID. So the
            -- locale-proof id was never passed and matching always
            -- fell back to the boss NAME, which is the exact thing the
            -- id argument was added to avoid.
            NS.AutoSelectEncounter(tostring(arg2), name)
        end
        NS.InvalidateDiff(event)

    elseif event == "CHALLENGE_MODE_START" then
        -- CHALLENGE_MODE_START(mapID). The key equivalent of
        -- ENCOUNTER_START, and the only locale-proof handle a dungeon
        -- has. Without it keys reached the picker solely through
        -- PLAYER_ENTERING_WORLD's zone-NAME match, which cannot fire
        -- on a non-English client.
        --
        -- Passed as the third argument so it is tried before the name
        -- and zone fallbacks. Harmless on data without __mapID: the
        -- mapID branch simply finds nothing and the old paths run.
        if NS.AutoSelectEncounter then
            NS.AutoSelectEncounter(nil, nil, name)
        end
        NS.InvalidateDiff(event)

    elseif event == "ENCOUNTER_END" then
        -- a finished pull is new evidence: the rotation diff is stale
        NS.InvalidateDiff(event)

    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        -- gear feeds the enchant/gem prep check
        NS.InvalidateDiff(event)

    elseif event == "READY_CHECK" or event == "PLAYER_SPECIALIZATION_CHANGED" then
        NS._names, NS._treeMap, NS._activeSubFor, NS._role = nil, nil, nil, nil
        NS.InvalidateDiff(event)
        if HindsightDB and HindsightDB.quiet then return end
        -- if the window just auto-opened on this ready check, a chat
        -- headline saying the same thing is noise
        if NS.Frame and NS.Frame:IsShown() then return end
        local ok, diff = pcall(NS.BuildDiff)
        if ok and diff and diff.headline and diff.headlineKind ~= "success" then
            local colour = diff.headlineKind == "danger" and "|cffff4d6d" or "|cffffc857"
            P(colour .. diff.headline .. "|r  |cff7e8697(/hind)|r")
        end

    elseif event == "PLAYER_LOGIN" then
        -- Talent overrides are the authority on which ids are the same
        -- button (Void Blast/Smite, Void Shield/Power Word: Shield).
        -- Registered once the talent API is live; without this every
        -- override-granted ability compares against itself and reports
        -- a difference that does not exist.
        C_Timer.After(2, function()
            if NS.RegisterTalentOverrides then NS.RegisterTalentOverrides() end
            -- Recover folds the saved pull already recorded. Measured
            -- data, available immediately, and the only route that
            -- works out of combat - the client will not answer for an
            -- override that is not currently active.
            if NS.SeedEquivFromPull then NS.SeedEquivFromPull() end
            if NS.InvalidateDiff then NS.InvalidateDiff("talent overrides") end
        end)
        -- ONE branch for this event. There were briefly two: a stub at
        -- the top of the chain doing the cache install, and this one
        -- doing everything else. Lua takes the first match and stops, so
        -- the second was unreachable - which silently disabled encoder
        -- verification, the missing-data warning and the startup line.
        -- An if/elseif chain keyed on the same value twice is a bug the
        -- language will never complain about; harness16 now checks it.
        NS.InstallDiffCache()

        C_Timer.After(4, function()
            -- Re-verify after any client patch: a failed check used to
            -- disable the encoder permanently, with no path back when a
            -- new build fixed the format.
            local _, build = Call(GetBuildInfo)
            if HindsightDB.encoderBuild ~= build then
                HindsightDB.encoderOK, HindsightDB.encoderBuild = nil, build
            end
            if HindsightDB.encoderOK == nil and NS.VerifyEncoder then
                -- Quietly; a passing check needs no announcement.
                --
                -- Retry once before believing a failure. C_Traits can
                -- still be settling right after a zone or spec change,
                -- and a single transient miss here would persist
                -- encoderOK = false and silently disable build imports
                -- for the rest of the session - a feature turned off by
                -- a race, with no way for the user to know why.
                local function attempt()
                    local prev = NS.Print
                    NS.Print = function() end
                    pcall(NS.VerifyEncoder)
                    NS.Print = prev
                end
                attempt()
                if HindsightDB.encoderOK == false then
                    HindsightDB.encoderOK = nil
                    C_Timer.After(10, function()
                        if HindsightDB.encoderOK == nil then attempt() end
                    end)
                end
            end
        end)
        local n = NS.ProfileCount and NS.ProfileCount() or 0
        if n == 0 then
            P("|cffffc857No reference data found.|r SpecData.lua is missing from the"
                .. " addon folder - build and rotation comparison will be empty.")
        end
        local mmOK = (NS.MM and NS.MM.Hist) and "on" or "|cffff4d6dmissing|r"
        if NS.MM and NS.MM.standaloneDetected then
            mmOK = "|cffffc857handled by standalone MythicMirror|r"
            P("|cffffc857MythicMirror is also enabled.|r Hindsight has stopped its own"
                .. " recording so pulls are not counted twice.")
            P("Disable the MythicMirror addon to record here instead - "
                .. "your history is shared either way.")
        end
        P(string.format("v%s  ·  %d reference profiles  ·  death recording %s",
            NS.VERSION, n, mmOK))
    end
end, "core-hind"))

-- Wrapping at FILE SCOPE here silently failed for RotationDiff: it is
-- defined in Rotation.lua, which the TOC loads AFTER Core, so the
-- wrapper was built around a nil and then thrown away when Rotation.lua
-- defined the real function. BuildDiff (defined above) was cached;
-- RotationDiff was not, and nothing complained.
-- Wrap at PLAYER_LOGIN instead, when every file has loaded.
function NS.InstallDiffCache()
    if NS._diffCacheInstalled then return end
    -- Shipped talent replacements first, saved user relations second.
    -- Order matters and only in this direction: a player who has
    -- corrected a pair by hand must not have it overwritten by the
    -- table every login.
    if NS.RegisterShippedRelations then
        pcall(NS.RegisterShippedRelations)
    end
    -- Saved identity relations have to be replayed over the built-in
    -- table before anything is compared. Same moment as the diff cache:
    -- Rotation.lua has loaded by now, so RegisterAbilityRelation exists.
    if NS.ApplyUserRelations then pcall(NS.ApplyUserRelations) end
    local ok = true
    if type(NS.BuildDiff) == "function" then
        NS.BuildDiff = Cached("build", NS.BuildDiff)
    else ok = false end
    if type(NS.RotationDiff) == "function" then
        NS.RotationDiff = Cached("rotation", NS.RotationDiff)
    else ok = false end
    NS._diffCacheInstalled = ok
    return ok
end

-- Keybinding strings live beside the other entry points; Bindings.xml
-- calls the HindsightToggle global.
BINDING_HEADER_HINDSIGHT = "Hindsight"
BINDING_NAME_HINDSIGHT_TOGGLE = "Toggle Hindsight"

SLASH_HINDSIGHT1 = "/hind"
SLASH_HINDSIGHT2 = "/hindsight"
SlashCmdList["HINDSIGHT"] = function(msg)
    local cmd = (msg or ""):lower():match("^(%S*)")
    if cmd == "selftest" or cmd == "check" then
        -- A release gate that runs INSIDE the client, where the real
        -- APIs and the real data are. Everything a machine can decide
        -- is decided here; the checklist that remains is only the
        -- things a person has to look at.
        NS.SelfTest()
        return
    end

    if cmd == "version" or cmd == "ver" then
        -- ONE version, from the TOC. Per-file version strings in a
        -- package that always ships as a unit can only ever drift: this
        -- printed "UI 3.1.0-merge | Core 0.5.0 | Rotation 1.0.0", where
        -- the first was a leftover dev tag from the MythicMirror merge
        -- and none of the three told anyone anything. What a bug report
        -- actually needs is the addon version, the client build, and how
        -- old the reference data is.
        local rm = NS.ReferenceMeta or {}
        -- GetBuildInfo returns (version, build, date, tocversion). The
        -- interface number comes from THERE, not from GetAddOnMetadata:
        -- that only reads TOC fields it knows about, and asking it for
        -- "Interface" quietly handed back the addon's Version instead -
        -- so the line claimed "interface 0.4.0".
        local ver, build, _, toc = Call(GetBuildInfo)
        P(string.format("Hindsight %s   ·   client %s (%s)   ·   interface %s",
            NS.VERSION, tostring(ver or "?"), tostring(build or "?"),
            tostring(toc or "?")))

        -- Age can come back zero (built today) or negative (a data file
        -- dated ahead of the client clock). "0 days old" reads as broken
        -- and "-3 days old" reads as very broken.
        local age = NS.DataAgeDays and NS.DataAgeDays()
        local ageTxt = ""
        if age and age >= 1 then
            ageTxt = string.format("  (%s old)", NS.Plural(math.floor(age), "day"))
        elseif age then
            ageTxt = "  (today)"
        end
        P(string.format("reference data %s%s   ·   %s",
            tostring(rm.generated or "unknown"), ageTxt,
            -- "season-mn-2" is a generator slug, not something a user
            -- should have to decode
            (rm.season and (tostring(rm.season):gsub("^season%-", "")
                :gsub("%-", " ")) or "season unstamped")))
        print(string.format("  %d profiles across %s",
            (NS.ProfileCount and NS.ProfileCount() or 0),
            NS.Plural(tonumber(rm.encounters) or #(NS.Encounters() or {}),
                "encounter")))

        local sel = NS.SelectedEncounter and NS.SelectedEncounter()
        print("  selected: " .. tostring(sel and sel.name or "none"))

        local mp = NS.MyProfile and (NS.MyProfile())
        if mp and mp.difficulty then
            print(string.format("  this spec's reference: %s parses%s",
                tostring(mp.difficulty),
                mp.difficulty ~= "mythic"
                    and "  (mythic was too thin when this data was built)" or ""))
        end
        if NS.MM then
            print("  death recording: " .. (NS.MM.standaloneDetected
                and "MythicMirror (standalone)" or "built in"))
        end
    elseif cmd == "verify" then NS.Verify()
    elseif cmd == "canon" then
        -- Show the fold, and where each step came from. Identity bugs are
        -- invisible without this: either the comparison is right and the
        -- label wrong, or the reverse, and there was no way to tell which
        -- without reading the source.
        local idStr = (msg or ""):match("canon%s+(%d+)")
        if not idStr then
            P("Usage: /hind canon <spellID>")
            P("shows how a spell id folds to its comparison identity")
        else
            local id = tonumber(idStr)
            local steps, final
    if NS.CanonChain then steps, final = NS.CanonChain(id) end
            final = final or id
            P(string.format("%d (%s)", id,
                tostring(Call(C_Spell and C_Spell.GetSpellName, id) or "?")))
            if not steps or #steps == 0 then
                P("  no fold - this id IS its own comparison identity")
            else
                for _, st in ipairs(steps) do
                    P(string.format("  %d -> %d  via %s", st.from, st.to,
                        st.source or "?"))
                end
                P(string.format("  comparison identity: %d (%s)", final,
                    Call(C_Spell and C_Spell.GetSpellName, final) or "?"))
            end
            local own = NS.CanonOwn and NS.CanonOwn[final]
            if own and own ~= id then
                P(string.format("  you actually cast: %d (%s)", own,
                    Call(C_Spell and C_Spell.GetSpellName, own) or "?"))
            end
            P("  castable by you: "
                .. ((Call(IsPlayerSpell, id) or Call(IsSpellKnown, id))
                    and "yes" or "no"))
            for key, kind in pairs((NS.UserRelations and NS.UserRelations()) or {}) do
                local x, y = tostring(key):match("^(%d+):(%d+)$")
                if x and (tonumber(x) == id or tonumber(y) == id) then
                    P(string.format("  your relation: %s <-> %s (%s)", x, y, kind))
                end
            end
        end

    elseif cmd == "replaces" then
        -- same_action folds into Canon; replacement does not. That
        -- distinction is the point: folding two abilities that are not
        -- actually the same button would hide a real rotational
        -- difference behind a merge.
        local a, b = (msg or ""):match("replaces%s+(%d+)%s+(%d+)")
        if a and b then
            local rel = NS.UserRelations()
            rel[a .. ":" .. b] = "replacement"
            if NS.RegisterAbilityRelation then
                NS.RegisterAbilityRelation(tonumber(a), tonumber(b), "replacement")
            end
            if NS.CanonReset then NS.CanonReset() end
            if NS.InvalidateDiff then NS.InvalidateDiff("relation") end
            if NS.Refresh then NS.Refresh() end
            P(string.format("%s and %s are now treated as one action under two"
                .. " ids - both leave scoring rather than being scored against"
                .. " each other.",
                Call(C_Spell and C_Spell.GetSpellName, tonumber(a)) or a,
                Call(C_Spell and C_Spell.GetSpellName, tonumber(b)) or b))
        else
            P("Usage: /hind replaces <spellID> <spellID>")
            P("for one ability reported under two ids (see /hind canon)")
        end

    elseif cmd == "equiv" then
        local a, b = (msg or ""):match("equiv%s+(%d+)%s+(%d+)")
        if a and b then
            HindsightDB.equiv = HindsightDB.equiv or {}
            HindsightDB.equiv[tonumber(a)] = tonumber(b)
            -- Clearing the fold cache applies this immediately. The
            -- "/reload to apply" note existed only because nothing
            -- invalidated canonCache after the write.
            if NS.CanonReset then NS.CanonReset() end
            if NS.InvalidateDiff then NS.InvalidateDiff("equiv") end
            if NS.Refresh then NS.Refresh() end
            P(string.format("treating %s as %s from now on",
                Call(C_Spell and C_Spell.GetSpellName, tonumber(a)) or a,
                Call(C_Spell and C_Spell.GetSpellName, tonumber(b)) or b))
        else
            P("Usage: /hind equiv <replacementSpellID> <baseSpellID>")
            P("for abilities that stand in for others, e.g. Malefic Grasp -> Drain Soul")
        end
    elseif cmd == "rotation" or cmd == "rot" then
        if NS.CompareRotation then NS.CompareRotation() end
    elseif cmd == "talents" then
        local mine = NS.MyTalents()
        P("your talent ids (first 20 of each):")
        local function dump(label, list)
            local out = {}
            for i = 1, math.min(20, #list) do out[#out + 1] = list[i] end
            print("  " .. label .. ": " .. table.concat(out, ", "))
        end
        dump("nodes", mine.nodeList)
        dump("entries", mine.entryList)
        dump("spells", mine.spellList)
    elseif cmd == "icons" then
        NS.EntryNames()
        local s = NS.iconStats
        P(string.format("icon lookups - spell:%d info:%d legacy:%d failed:%d",
            s.spell, s.info, s.legacy, s.failed))
    elseif cmd == "draw" then
        P("Frame: " .. tostring(NS.Frame ~= nil)
            .. " | Refresh: " .. tostring(NS.Refresh ~= nil)
            .. " | RefreshInner: " .. tostring(NS.RefreshInner ~= nil)
            .. " | Toggle: " .. tostring(NS.Toggle ~= nil))
        if NS.Frame then pcall(function() NS.Frame:Show() end) end
        if NS.RefreshInner then
            local ok, err = pcall(NS.RefreshInner)
            P("RefreshInner -> " .. (ok and "ok" or ("ERROR: " .. tostring(err))))
        elseif NS.Refresh then
            local ok, err = pcall(NS.Refresh)
            P("Refresh -> " .. (ok and "ok" or ("ERROR: " .. tostring(err))))
        else
            P("|cffff4d6dNS.Refresh is nil - UI.lua failed to finish loading|r")
        end
        local d = NS.lastDraw
        if not d then
            P("no draw recorded")
        else
            P(string.format("rows=%s headers=%s trees=%s height=%s shown=%s",
                tostring(d.rows), tostring(d.headers), tostring(d.trees),
                tostring(d.height), tostring(d.shown)))
            P(string.format("content w=%s | scroll %sx%s",
                tostring(d.contentW), tostring(d.scrollW), tostring(d.scrollH)))
        end
    elseif cmd == "debug" then
        local ref = NS.Reference or {}
        P("reference loaded: " .. tostring(ref ~= nil))
        P("has __byEncounter: " .. tostring(ref.__byEncounter ~= nil))
        local encs = NS.Encounters()
        P("encounters: " .. #encs)
        for _, e in ipairs(encs) do print("   " .. e.id .. " = " .. tostring(e.name)) end
        local sel = NS.SelectedEncounter()
        P("selected: " .. tostring(sel and sel.id))
        do
            local prof, key, hero = NS.HeroProfile()
            P("hero mode: " .. tostring(hero and hero.mode)
                .. "  tree: " .. tostring(hero and hero.name)
                .. "  profile samples: " .. tostring(prof and prof.samples))
            local allHero = NS.AllHeroEntrySet and NS.AllHeroEntrySet()
            local n = 0
            if allHero then for _ in pairs(allHero) do n = n + 1 end end
            P("all-hero entry set: " .. (allHero and (n .. " ids")
                or "NIL - client did not report subTreeID on any node"))
            P("hero talents excluded from build diff: "
                .. tostring(NS.HeroBlindSet(hero, prof) and true or false))
        end
        local set = NS.ActiveSet()
        local n = 0
        for k in pairs(set or {}) do n = n + 1 end
        P("profiles in that set: " .. n)
        -- Print the id AND both name routes. When a translated client
        -- reports no reference, this line is the whole diagnosis: the
        -- localized pair will not resemble the resolved key.
        local cls, token = Call(UnitClass, "player")
        local si = Call(GetSpecialization)
        local sn = si and select(2, Call(GetSpecializationInfo, si))
        local sid = si and Call(GetSpecializationInfo, si)
        -- `a, b = cond and f()` keeps ONE value: the `and` adjusts f()
        -- to a single result, so every extra return silently becomes
        -- nil. The REPORT THIS flag below could therefore never fire.
        local rkey, unknown
        if NS.ResolveSpecKey then rkey, _, unknown = NS.ResolveSpecKey() end
        P(string.format("spec id %s (%s)  client names: %s:%s",
            tostring(sid or "?"), tostring(token or "?"),
            tostring(cls), tostring(sn)))
        P(string.format("looking for key: %s%s", tostring(rkey or "?"),
            unknown and "   [id not in table - REPORT THIS]" or ""))
        local prof, key = NS.MyProfile()        P("MyProfile -> " .. tostring(key) .. " = " .. (prof and "FOUND" or "nil"))
        local okD, diff = pcall(NS.BuildDiff)
        P("BuildDiff -> " .. (okD and (diff and "ok" or "returned nil")
            or ("ERROR: " .. tostring(diff))))
        -- Hero segmentation, gate by gate. The header can only say
        -- "blends both trees" or "no reference for your tree"; WHICH
        -- gate failed - no heroes in the data, the client refusing the
        -- trait config, or zero signature overlap - is the difference
        -- between a generator bug, a client API break, and stale sig
        -- ids, and each has a different fix.
        do
            local hp, hkey = NS.MyProfile()
            local heroes = hp and hp.heroes
            P(string.format("hero data: %s",
                (type(heroes) == "table" and next(heroes))
                    and (#heroes .. " buckets in " .. tostring(hkey))
                    or "ABSENT for this profile"))
            local sub, hname
            if NS.CurrentHeroTree then sub, hname = NS.CurrentHeroTree() end
            P(string.format("client hero tree: %s (subTree %s)",
                tostring(hname or "?"), tostring(sub or "nil")))
            local mine = NS.HeroEntrySet and NS.HeroEntrySet()
            if not mine then
                P("hero entry set: NIL - client would not enumerate the "
                    .. "tree (this forces the spec-wide blend)")
            else
                local cnt = 0
                for _ in pairs(mine) do cnt = cnt + 1 end
                P("hero id set: " .. cnt .. " ids (entries + nodes)")
                for i, b in ipairs(heroes or {}) do
                    local hits, sigN = 0, #(b.sig or {})
                    for _, eid in ipairs(b.sig or {}) do
                        if mine[eid] then hits = hits + 1 end
                    end
                    -- Report what the bucket's BUILD says too: the
                    -- signature is clustered over all talents and is
                    -- often class nodes, whereas the build is a real
                    -- loadout the client can classify directly.
                    local bsub, bn, bsrc
                    if NS.BucketSubTree then
                        bsub, bn, bsrc = NS.BucketSubTree(b)
                    end
                    -- Say WHERE the tree came from. "(14 nodes)" on a
                    -- bucket that states its tree outright reads as
                    -- though the inference did the work, which is
                    -- exactly what it looked like when the declared key
                    -- was going unread.
                    P(string.format(
                        "  bucket %d: sig %d ids, %d match yours, "
                        .. "%s builds / %s cast logs, plays subTree %s%s",
                        i, sigN, hits, tostring(b.samples or "?"),
                        tostring(b.castSamples or "?"),
                        tostring(bsub or "unknown"),
                        (bsrc == "declared") and " (declared)"
                            or (bn and (" (inferred from " .. bn .. " nodes)")
                                or "")))
                end
            end
            local _, _, hInfo = NS.HeroProfile()
            P("HeroProfile mode: " .. tostring(hInfo and hInfo.mode)
                .. "  samples: " .. tostring(hInfo and hInfo.samples)
                .. ((hInfo and hInfo.why) and ("\n    why: " .. hInfo.why) or ""))
            -- Always print the cast test's own verdict, including when
            -- it declined - a silent refusal is indistinguishable from
            -- the test never running.
            -- The raw ids the combat log actually emitted last pull.
            -- Measured, not inferred: this is what settles whether an
            -- unmatched reference ability is an identity problem or a
            -- genuine behavioural difference.
            if NS.SeedEquivFromPull then NS.SeedEquivFromPull() end
            do
                local lp = HindsightCharDB and HindsightCharDB.lastPull
                local ov = lp and lp.ownVariant
                local parts, n = {}, 0
                for base, raw in pairs(ov or {}) do
                    n = n + 1
                    if raw ~= base and #parts < 8 then
                        parts[#parts + 1] = string.format("%d(log %d)",
                            base, raw)
                    end
                end
                do
                local lp3 = HindsightCharDB and HindsightCharDB.lastPull
                local fl = lp3 and lp3.filtered
                local bits, tot = {}, 0
                for id, c in pairs(fl or {}) do
                    tot = tot + c
                    if #bits < 6 then
                        bits[#bits + 1] = string.format("%s x%d",
                            tostring(NS.SpellName and NS.SpellName(id) or id), c)
                    end
                end
                if tot > 0 then
                    P(string.format("  not counted (not in spellbook): %d"
                        .. " events   %s", tot, table.concat(bits, ", ")))
                end
            end
            do
                local lp2 = HindsightCharDB and HindsightCharDB.lastPull
                local sc = lp2 and lp2.channelSideCasts
                local bits = {}
                for id, c in pairs(sc or {}) do
                    bits[#bits + 1] = string.format("%d x%d", id, c)
                end
                if bits[1] then
                    P("  arrived mid-channel under another id: "
                        .. table.concat(bits, ", "))
                end
            end
            P(string.format("  raw ids last pull: %d recorded%s", n,
                    parts[1] and ("   folded: " .. table.concat(parts, ", "))
                    or "   none folded - the log emitted base ids"))
            end
            do
                local eq, n = (HindsightDB or {}).equiv or {}, 0
                local shown = {}
                for a, b in pairs(eq) do
                    n = n + 1
                    if #shown < 6 then
                        shown[#shown + 1] = string.format("%d->%d", a, b)
                    end
                end
                P(string.format("  folds learned from your casts: %d%s", n,
                    shown[1] and ("   " .. table.concat(shown, ", ")) or ""))
            end
            P(string.format(
                "  talent overrides registered: %s  (from %s granted spells,"
                .. " %s probed at runtime)",
                tostring(NS.talentOverridesRegistered or "not run"),
                tostring((NS.overrideProbe or {}).granted or "?"),
                tostring((NS.overrideProbe or {}).probed or "?")))
            -- The runtime probe and the shipped table answer different
            -- questions and fail independently, so they are reported
            -- separately. The probe reading 0 while the table reads 5
            -- is not a contradiction: the probe finds aura-driven
            -- overrides the client is willing to talk about right now,
            -- the table carries talent replacements the client never
            -- reports at all.
            do
                local n = NS._shippedRelations
                local key = NS.ResolveSpecKey and NS.ResolveSpecKey()
                local have = NS.ReferenceMeta
                    and type(NS.ReferenceMeta.spellRelations) == "table"
                P(string.format(
                    "  shipped talent replacements: %s  (%s, data %s)",
                    tostring(n or "not run"),
                    tostring(key or "spec unknown"),
                    have and "present" or "ABSENT - rebuild needed"))
                P(string.format(
                    "  shipped choice-node alternatives: %s",
                    tostring(NS._shippedChoices or "not run")))
                -- Tank mitigation: what the sampler measured on the
                -- last pull, and what the reference expects. This is
                -- the only place the two can be compared by eye, and
                -- the sampler's one untested boundary is whether
                -- AuraUp answers for the shipped aura ids on a live
                -- client.
                do
                    local pull = HindsightCharDB and HindsightCharDB.lastPull
                    local prof = NS.MyProfile and NS.MyProfile()
                    local tank = prof and prof.tank
                    if tank or (pull and pull.mitigation) then
                        local mine = pull and pull.mitigation
                        local nbtn = 0
                        for _ in pairs((tank and tank.buttons) or {}) do
                            nbtn = nbtn + 1
                        end
                        local block = "none"
                        if tank then
                            block = string.format(
                                "%d buttons, %s parses, dtps %s",
                                nbtn, tostring(tank.samples or "?"),
                                tostring(tank.dtps or "?"))
                        end
                        P(string.format("  tank block: %s   sampled: %s",
                            block,
                            mine and string.format("%.0fs",
                                pull.mitigationSeconds or 0)
                                or (pull and pull.mitigationBlocked)
                                or "nothing recorded"))
                        -- The probe and aura enumeration that lived
                        -- here are gone. They answered their question:
                        -- an aura is secret PER AURA on 12.x, not per
                        -- call - Mark of the Wild reads in combat and
                        -- Ironfur does not - and the by-id lookup
                        -- returns nil for a secret one instead of
                        -- refusing, which is what made it look like a
                        -- wrong spell id for four rounds. Diagnostics
                        -- that have answered are cost with no benefit,
                        -- and twenty lines of aura listing in every
                        -- tank debug dump is a real cost. What the
                        -- sampler could or could not measure, and why,
                        -- is on the line above.
                        -- Uptime AND cast rate on one line. Uptime is
                        -- what the reference leads with and what the
                        -- client will not give in combat; cast rate is
                        -- what gets scored in its place, and seeing
                        -- both is how you tell a tank who is pressing
                        -- the button from one who is not.
                        local mins = math.max(0.1,
                            ((pull and (pull.activeDuration or pull.duration))
                             or 0) / 60)
                        for bid, ref in pairs((tank and tank.mitigation) or {}) do
                            local mp = mine and mine[tostring(bid)]
                            local id = tonumber(bid)
                            local refRate = id and prof and prof.cpm
                                and tonumber(prof.cpm[tostring(id)])
                            local myRate = (pull and pull.counts and id
                                and (pull.counts[id] or 0) / mins) or nil
                            P(string.format(
                                "      %-9s uptime you %s ref %.0f%%"
                                .. "   casts/min you %s ref %s  (%s parses)",
                                tostring(bid),
                                mp and string.format("%.0f%%", mp * 100)
                                    or "n/a",
                                (tonumber(ref.pct) or 0) * 100,
                                myRate and string.format("%.1f", myRate)
                                    or "?",
                                refRate and string.format("%.1f", refRate)
                                    or "not in cpm",
                                tostring(ref.samples or "?")))
                        end
                    end
                end
            end
            P("  cast identity: " .. tostring(NS.lastCastIdent
                or "not attempted"))
            do
                local hp = NS.MyProfile and NS.MyProfile()
                local n = 0
                for _ in pairs((hp or {}).cpm or {}) do n = n + 1 end
                P("  reference cpm entries: " .. n)
                local _, ms, os_ = nil, nil, nil
                if NS.SpecHeroSpells then _, ms, os_ = NS.SpecHeroSpells() end
                local a, b = 0, 0
                for _ in pairs(ms or {}) do a = a + 1 end
                for _ in pairs(os_ or {}) do b = b + 1 end
                P(string.format("  hero spells known: %d yours, %d other", a, b))
            end
        end
        -- Heal tracking, event by event. An empty overheal panel has
        -- three possible causes and they need telling apart.
        do
            local lp = HindsightCharDB and HindsightCharDB.lastPull
            local d = lp and lp.healDiag
            do
                local lp4 = HindsightCharDB and HindsightCharDB.lastPull
                -- CLEU is protected on 12.x and no longer attempted,
                -- so these counters would always read zero and imply a
                -- failure rather than a deliberate choice.
                P("  healing source: C_DamageMeter"
                    .. " (combat log is protected on this client)")
                -- Death capture, end to end. "I died and nothing
                -- showed" has at least four causes - the arming gate
                -- blocked it, no pull was active and the loose list was
                -- not written, the list was written under a different
                -- zone key, or the panel is not reading it - and the
                -- symptom is identical for all four.
                do
                    local MM = NS.MM or {}
                    P(string.format("  death armed: %s   last record: %s",
                        tostring(MM.deathArmed),
                        tostring(MM.lastDeathRecord
                            and (MM.lastDeathRecord.cause
                                or MM.lastDeathRecord.spellName
                                or "recorded, no cause")
                            or "none")))
                    local ld = MythicMirrorCharDB
                        and MythicMirrorCharDB.looseDeaths
                    if ld then
                        local parts, tot = {}, 0
                        for zone, list in pairs(ld) do
                            tot = tot + #list
                            if #parts < 4 then
                                parts[#parts + 1] = string.format("%s x%d",
                                    tostring(zone), #list)
                            end
                        end
                        P(string.format("  deaths outside a pull: %d   %s",
                            tot, table.concat(parts, ", ")))
                    else
                        P("  deaths outside a pull: table not created")
                    end
                    P("  zone now: " .. tostring(MM.CurrentZone
                        and MM.CurrentZone() or "?"))
                end
                P("  last recap id: "
                    .. tostring((NS.MM or {}).lastRecapID or "none")
                    .. "   at " .. tostring((NS.MM or {}).lastRecapTime or "?")
                    .. "s")
                do
                    local d = (lp4 or {}).dm
                    if d then
                        P(string.format(
                            "  damage meter: healing %s (%s/s), damage %s"
                            .. " (%s/s), %d heal spells, %ss",
                            tostring(math.floor(d.healing or 0)),
                            tostring(math.floor(d.healingPerSec or 0)),
                            tostring(math.floor(d.damage or 0)),
                            tostring(math.floor(d.damagePerSec or 0)),
                            (function() local n = 0
                                for _ in pairs(d.healSpells or {}) do
                                    n = n + 1 end return n end)(),
                            tostring(math.floor(d.duration or 0))))
                    else
                        P("  damage meter: "
                            .. tostring((lp4 or {}).dmError or "not read"))
                    end
                end

                -- What the frame actually received. If CLEU is absent
                -- from this list the frame never got it, whatever
                -- RegisterEvent reported.
                local tal, parts = (lp4 or {}).eventTally, {}
                for ev, c in pairs(tal or {}) do
                    parts[#parts + 1] = string.format("%s x%d",
                        ev:gsub("^UNIT_SPELLCAST_", "USC_")
                          :gsub("^COMBAT_LOG_EVENT_UNFILTERED", "CLEU"), c)
                end
                table.sort(parts)
                P("  frame received: "
                    .. (parts[1] and table.concat(parts, ", ")
                        or "nothing recorded"))
            end
            P("role: " .. tostring(NS.PlayerRole and NS.PlayerRole() or "?")
                .. "   heal tracking: "
                .. ((NS.IsHealer and NS.IsHealer()) and "wanted" or "not wanted"))
            -- The combat-log counters are gone: CLEU is protected on
            -- 12.x and deliberately not registered, so "handler never
            -- ran" was reporting a design decision as a failure.
            if d and (d.seen or 0) > 0 then
                P(string.format(
                    "heal events last pull: %d seen, %d not yours,"
                    .. " %d protected, %d recorded",
                    d.seen or 0, d.notMine or 0, d.secret or 0, d.kept or 0))
            end
            local h = lp and lp.heal
            if h then
                P(string.format("heal totals: effective %s, over %s",
                    tostring(math.floor(h.total or 0)),
                    tostring(math.floor(h.over or 0))))
            end
        end
        local aud = NS.lastEncodeAudit
        if aud then
            P(string.format("encode audit: %d nodes written, %d unmatched, %d folded, %d partial%s",
                aud.matched or 0, #(aud.unmatched or {}), #(aud.folded or {}),
                #(aud.partial or {}),
                aud.subtreeInferred and ", hero tree inferred" or ""))
            for _, eid in ipairs(aud.folded or {}) do
                print("  folded rank-split: " .. (NS.EntryLabel and NS.EntryLabel(eid)
                    or ("entry " .. eid)))
            end
            for _, eid in ipairs(aud.unmatched or {}) do
                print("  unmatched: " .. (NS.EntryLabel and NS.EntryLabel(eid)
                    or ("entry " .. eid)))
            end
            for _, pt in ipairs(aud.partial or {}) do
                print(string.format("  partial: node %d at %d/%d ranks",
                    pt.node, pt.ranks, pt.max))
            end
        else
            P("encode audit: none yet (open the BUILD tab first)")
        end
    elseif cmd == "format" then
        if NS.FindFormat then NS.FindFormat()
        else P("|cffff4d6dEncode.lua is out of date|r") end
    elseif cmd == "nodes" then
        if NS.DumpNodes then
            NS.DumpNodes(2)
        else
            P("|cffff4d6dNS.DumpNodes missing - Encode.lua is out of date|r")
        end
    elseif cmd == "encode" then
        if NS.VerifyEncoder then NS.VerifyEncoder() end
    elseif cmd == "refresh" then
        NS._names, NS._treeMap, NS._activeSubFor, NS._role = nil, nil, nil, nil
        -- `event` is a parameter of the OnEvent closure and is not in
        -- scope here; it resolved to a nil global, so /hind debug's
        -- "invalidated by" line was lying about why the cache cleared.
        NS.InvalidateDiff("manual refresh")
        P("caches cleared")
        if NS.Refresh then NS.Refresh() end
    elseif cmd == "mmpark" then
        if NS.MinimapPark then NS.MinimapPark() end
    elseif cmd == "mmdebug" then
        if NS.MinimapDebug then NS.MinimapDebug() end
    elseif cmd == "recap" then
        local MM = NS.MM
        local h = MM and MM.Hist and MM.Hist()
        local found
        for _, enc in pairs((h and h.encounters) or {}) do
            for _, p in ipairs(enc.pulls or {}) do
                for _, d in ipairs(p.deaths or {}) do
                    if d.recap and #d.recap > 0 then found = d end
                end
            end
        end
        if not found then
            P("No stored death with a recap yet.")
        else
            P("Fields on stored recap events:")
            for i, e in ipairs(found.recap) do
                local keys = {}
                for k, v in pairs(e) do
                    keys[#keys + 1] = tostring(k) .. "=" .. tostring(v)
                end
                table.sort(keys)
                print(string.format("  [%d] %s", i, table.concat(keys, "  ")))
                if i >= 4 then break end
            end
        end
        -- and what the live API offers, which may be richer than we store
        if C_DeathRecap and C_DeathRecap.GetRecapEvents then
            local ok, ev = pcall(C_DeathRecap.GetRecapEvents, 1)
            if ok and type(ev) == "table" and ev[1] then
                P("Live C_DeathRecap event fields:")
                local keys = {}
                for k, v in pairs(ev[1]) do
                    keys[#keys + 1] = tostring(k) .. "=" .. tostring(v)
                end
                table.sort(keys)
                print("  " .. table.concat(keys, "  "))
            else
                P("No live recap available (only after a recent death).")
            end
        end
    elseif cmd == "deaths" then
        local MM = NS.MM
        P("MM namespace: " .. tostring(MM ~= nil))
        if MM then
            local h = MM.Hist and MM.Hist()
            P("Hist(): " .. tostring(h ~= nil))
            if h then
                local e, r = 0, 0
                for k, v in pairs(h.encounters or {}) do
                    e = e + 1
                    print("   boss: " .. tostring(v.name or k)
                        .. "  pulls=" .. tostring(#(v.pulls or {})))
                end
                for k, v in pairs(h.runs or {}) do
                    r = r + 1
                    print("   dungeon: " .. tostring(v.name or k))
                end
                P(string.format("%d bosses, %d dungeons recorded", e, r))
            end
        end
        local sel = NS.SelectedEncounter and NS.SelectedEncounter()
        P("selected: " .. tostring(sel and sel.name) .. " (" ..
            tostring(sel and sel.kind) .. ")")
    elseif cmd == "def" or cmd == "defensives" then
        if NS.ToggleSettings then NS.ToggleSettings() end
    elseif cmd == "minimap" then
        if (msg or ""):lower():find("reset", 1, true) and NS.MinimapReset then
            NS.MinimapReset()
        else
            local shown = NS.ToggleMinimapButton and NS.ToggleMinimapButton()
            P("minimap button: " .. (shown and "shown" or "hidden")
                .. "  (/hind minimap reset restores the default position)")
        end
    elseif cmd == "auto" then
        HindsightDB.noAuto = not HindsightDB.noAuto
        P("auto open/hide: " .. (HindsightDB.noAuto and "off" or "on"))
    elseif cmd == "quiet" then
        HindsightDB.quiet = not HindsightDB.quiet
        P("ready-check reminder: " .. (HindsightDB.quiet and "off" or "on"))
    elseif cmd == "chat" then NS.Compare()
    elseif cmd == "mapids" then
        -- Harvests the season's challenge mapIDs FROM THE CLIENT, so
        -- the generator never has to carry a hand-typed table that
        -- nobody can verify. A wrong mapID does not error - it
        -- silently selects the wrong dungeon's reference, which is
        -- precisely the class of failure this addon exists to avoid.
        --
        -- Run on an ENGLISH client: GetMapUIInfo returns localized
        -- names, and SpecData's __name is English, so a localized dump
        -- pasted into the generator would not match.
        local get = C_ChallengeMode and C_ChallengeMode.GetMapTable
        if not get then P("challenge mode API unavailable on this client") return end
        local ok, maps = pcall(get)
        if not ok or type(maps) ~= "table" or #maps == 0 then
            P("no challenge maps returned - are you on a current-season realm?")
            return
        end
        -- Which of these the shipped data already knows about, so the
        -- output says what is missing rather than just what exists.
        local known = {}
        for _, e in ipairs(NS.Encounters() or {}) do
            if e.kind == "dungeon" then known[(e.name or ""):lower()] = e end
        end
        P(string.format("%d challenge maps this season. Paste into the generator:",
            #maps))
        print("DUNGEON_MAP_IDS = {")
        for _, mid in ipairs(maps) do
            local nm = C_ChallengeMode.GetMapUIInfo
                and select(1, C_ChallengeMode.GetMapUIInfo(mid))
            nm = nm or ("map " .. tostring(mid))
            local e = known[tostring(nm):lower()]
            print(string.format('    "%s": %d,%s', nm, mid,
                e and "" or "   # not in shipped data"))
        end
        print("}")
        P("Names must be ENGLISH to match the reference data.")
    elseif cmd == "deaths" then
        -- What is actually stored, versus what the tab is looking for.
        -- "I died three times and it says nothing recorded" has at least
        -- four causes and no way to tell them apart from the outside.
        local MM = NS.MM
        if not MM or not MM.Hist then P("death recording not loaded") return end
        local h = MM.Hist()
        local sel = NS.SelectedEncounter and NS.SelectedEncounter()
        P(string.format("selected: %s (%s)",
            tostring(sel and sel.name or "none"),
            tostring(sel and sel.kind or "?")))
        local nEnc, nRun = 0, 0
        for _ in pairs(h.encounters or {}) do nEnc = nEnc + 1 end
        for _ in pairs(h.runs or {}) do nRun = nRun + 1 end
        print(string.format("  stored: %d encounters, %d dungeon runs",
            nEnc, nRun))
        for k, v in pairs(h.runs or {}) do
            local deaths = 0
            for _, r in ipairs(v.runs or {}) do deaths = deaths + #(r.deaths or {}) end
            print(string.format("    run  key=%s name=%s runs=%d deaths=%d",
                tostring(k), tostring(v.name), #(v.runs or {}), deaths))
        end
        for k, v in pairs(h.encounters or {}) do
            local deaths = 0
            for _, r in ipairs(v.pulls or {}) do deaths = deaths + #(r.deaths or {}) end
            print(string.format("    enc  key=%s name=%s pulls=%d deaths=%d",
                tostring(k), tostring(v.name), #(v.pulls or {}), deaths))
        end
        if MM.run then
            print(string.format("  LIVE run: %s, %d deaths so far (not saved"
                .. " until the key ends)", tostring(MM.run.name),
                #(MM.run.deaths or {})))
        end
        if MM.pull then
            print(string.format("  LIVE pull: %s, %d deaths so far",
                tostring(MM.pull.name), #(MM.pull.deaths or {})))
        end
        local key = NS.SelectedDeathKey and select(1, NS.SelectedDeathKey())
        print("  lookup for the selected encounter -> "
            .. tostring(key or "NO MATCH"))
    elseif cmd == "dm" then
        -- Probe the client's damage meter and print what it actually
        -- returns. Written because the enum lists HealingDone but no
        -- overheal type, and Details' overheal columns live in their
        -- pre-12.x code - so whether overheal is exposed at all on this
        -- patch is an open question that only the live API can answer.
        -- Guessing it cost a whole morning already.
        if not C_DamageMeter then
            P("C_DamageMeter is not present on this client.")
            return
        end
        P("|cff7a5af8=== damage meter probe ===|r")
        local E = Enum and Enum.DamageMeterType
        if E then
            local names = {}
            for k, v in pairs(E) do names[#names + 1] = k .. "=" .. tostring(v) end
            table.sort(names)
            P("  Enum.DamageMeterType: " .. table.concat(names, ", "))
        else
            P("  Enum.DamageMeterType missing")
        end
        local ST = Enum and Enum.DamageMeterSessionType
        if ST then
            local names = {}
            for k, v in pairs(ST) do names[#names + 1] = k .. "=" .. tostring(v) end
            table.sort(names)
            P("  Enum.DamageMeterSessionType: " .. table.concat(names, ", "))
        end
        local sType = (ST and ST.Current) or 1
        local function dumpSession(label, dataType)
            if dataType == nil then return end
            local ok, sess = pcall(C_DamageMeter.GetCombatSessionFromType,
                sType, dataType)
            if not ok or type(sess) ~= "table" then
                P(string.format("  %s: no session (%s)", label,
                    ok and type(sess) or "call failed"))
                return
            end
            local keys = {}
            for k in pairs(sess) do keys[#keys + 1] = k end
            table.sort(keys)
            P(string.format("  %s session fields: %s", label,
                table.concat(keys, ", ")))
            for _, src in ipairs(sess.combatSources or {}) do
                if src.isLocalPlayer then
                    local sk = {}
                    for k, v in pairs(src) do
                        sk[#sk + 1] = k .. "="
                            .. (Call(issecretvalue, v) and "SECRET"
                                or tostring(v):sub(1, 22))
                    end
                    table.sort(sk)
                    P("    you: " .. table.concat(sk, ", "))
                    -- and the per-spell container, which is where an
                    -- overheal field would have to live if it exists
                    local ok2, cont = pcall(
                        C_DamageMeter.GetCombatSessionSourceFromType,
                        sType, dataType, src.sourceGUID)
                    if ok2 and type(cont) == "table" then
                        local ck = {}
                        for k in pairs(cont) do ck[#ck + 1] = k end
                        table.sort(ck)
                        P("    spell container fields: "
                            .. table.concat(ck, ", "))
                        local first = (cont.combatSpells or {})[1]
                        if first then
                            local fk = {}
                            for k, v in pairs(first) do
                                fk[#fk + 1] = k .. "="
                                    .. (Call(issecretvalue, v) and "SECRET"
                                        or tostring(v):sub(1, 18))
                            end
                            table.sort(fk)
                            P("    first spell: " .. table.concat(fk, ", "))
                            -- combatSpellDetails is the one container
                            -- not yet inspected. No overheal field
                            -- appeared at session, source or spell
                            -- level; if it exists anywhere it is here.
                            local det = first.combatSpellDetails
                            if type(det) == "table" and det[1] then
                                local dk = {}
                                for k, v in pairs(det[1]) do
                                    dk[#dk + 1] = k .. "="
                                        .. (Call(issecretvalue, v) and "SECRET"
                                            or tostring(v):sub(1, 16))
                                end
                                table.sort(dk)
                                P("    spellDetails[1]: "
                                    .. table.concat(dk, ", "))
                            elseif type(det) == "table" then
                                local dk = {}
                                for k in pairs(det) do dk[#dk + 1] = k end
                                table.sort(dk)
                                P("    spellDetails keys: "
                                    .. (dk[1] and table.concat(dk, ", ")
                                        or "empty"))
                            end
                        else
                            P("    no spells in container")
                        end
                    else
                        P("    spell container: unavailable")
                    end
                    return
                end
            end
            P("    (no isLocalPlayer source in this session)")
        end
        dumpSession("HealingDone", E and E.HealingDone)
        dumpSession("DamageDone", E and E.DamageDone)
        -- Deaths, because Survival is built on Blizzard's Death Recap
        -- and Details ABANDONED that API on 12.x - every entry point in
        -- their window_deathrecap.lua begins with
        --   if detailsFramework.IsAddonApocalypseWow() then return end
        -- If the sanctioned meter carries deaths, Survival can be
        -- rebuilt on the same footing as the cast data instead of on an
        -- API the largest addon in the game stopped trusting.
        dumpSession("Deaths", E and E.Deaths)
        dumpSession("AvoidableDamageTaken", E and E.AvoidableDamageTaken)
        dumpSession("DamageTaken", E and E.DamageTaken)

        -- And whether the old route still answers at all. Hindsight
        -- currently records deaths through PLAYER_DEAD plus this, so if
        -- it is gone the Survival tab is showing nothing new.
        -- Probe the API MM_Core ACTUALLY uses, not the global Details
        -- hooks. Testing the wrong one would answer a question nobody
        -- asked.
        P("  -- Blizzard Death Recap --")
        local haveFn = (C_DeathRecap and type(C_DeathRecap.GetRecapEvents)
            == "function") or false
        P("    C_DeathRecap.GetRecapEvents present: " .. tostring(haveFn))
        -- Use the id the METER reports, not 1. A live death returned
        -- deathRecapID=55 while GetRecapEvents(1) gave nil - recap ids
        -- are not an index.
        local rid = NS.MM and NS.MM.LatestRecapID and NS.MM.LatestRecapID()
        P("    recap id from meter: " .. tostring(rid or "none"))
        if haveFn then
            local okR, evs = pcall(C_DeathRecap.GetRecapEvents, rid or 1)
            if okR and type(evs) == "table" then
                P(string.format("    recap %s returned %d events",
                    tostring(rid or 1), #evs))
                local e1 = evs[1]
                if e1 then
                    local ek = {}
                    for k, v in pairs(e1) do
                        ek[#ek + 1] = k .. "="
                            .. (Call(issecretvalue, v) and "SECRET"
                                or tostring(v):sub(1, 18))
                    end
                    table.sort(ek)
                    P("    first event: " .. table.concat(ek, ", "))
                end
            else
                P("    call failed or returned nothing: "
                    .. tostring(okR and type(evs) or evs))
            end
        end
        P("Run this right after a pull, while the session is current.")
        return

    elseif cmd == "casts" then
        -- Raw ids beside resolved names, both sides. When the window says
        -- you cast "Smite" and you know you cast Mind Flay, the question
        -- is which id is being named wrongly - and no amount of staring
        -- at the pretty list answers that.
        local prof = NS.MyProfile and (NS.MyProfile())
        local pull = HindsightCharDB and HindsightCharDB.lastPull
        if not prof then P("no reference profile for this spec/encounter") return end
        P("reference vs your last pull, by spell id:")
        if pull then
            print(string.format(
                "  your rates over %s  ·  reference over %s  (%s)",
                SecondsToClock and SecondsToClock(
                    math.floor(pull.activeDuration or pull.duration or 0)) or "?",
                (prof.runSeconds and SecondsToClock
                    and SecondsToClock(prof.runSeconds)) or "their pull length",
                pull.kind == "key" and "whole run, both sides" or "time alive"))
        end
        local mins = pull and math.max(0.1,
            (pull.activeDuration or pull.duration or 1) / 60) or 1
        -- Fold onto the canonical id and SUM. Two reference ids that
        -- canon to one button (8092 Mind Blast + 450983 Void Blast) were
        -- printed as two half-rate lines against one full player rate,
        -- which reads as the player casting double when they are matched.
        local byId, refCanon = {}, {}
        for idStr, rate in pairs(prof.cpm or {}) do
            local raw = tonumber(idStr)
            local id = NS.Canon and NS.Canon(raw) or raw
            refCanon[id] = true
            local r = byId[id]
            if r then
                r.rate = r.rate + rate
                r.from[#r.from + 1] = raw
            else
                byId[id] = { id = id, rate = rate, from = { raw },
                    mine = pull and ((pull.counts or {})[id] or 0) / mins or 0 }
            end
        end
        local rows = {}
        for _, r in pairs(byId) do rows[#rows + 1] = r end
        table.sort(rows, function(a, b) return a.rate > b.rate end)
        for i = 1, math.min(20, #rows) do
            local r = rows[i]
            local nm = NS.SpellName and NS.SpellName(r.id) or "?"
            local folded = {}
            for _, raw in ipairs(r.from) do
                if raw ~= r.id then folded[#folded + 1] = tostring(raw) end
            end
            local canonNote = folded[1]
                and (" <- canon from " .. table.concat(folded, "+")) or ""
            local castable = (Call(IsPlayerSpell, r.id)
                or Call(IsSpellKnown, r.id)) and "castable" or "NOT CASTABLE"
            -- WHAT DID THE COMBAT LOG ACTUALLY EMIT?
            --
            -- p.counts is keyed by Canon(id), and Canon runs at record
            -- time, so a count alone cannot say whether the client
            -- reported the base id or an override that was then folded.
            -- ownVariant stores the raw id from the event itself. This
            -- is measured, not inferred: if it differs from the row's
            -- id, the client emitted the override and Hindsight folded
            -- it; if it matches, the client emitted the base.
            local ownRaw = pull and pull.ownVariant and pull.ownVariant[r.id]
            local rawNote = ""
            if ownRaw and ownRaw ~= r.id then
                rawNote = string.format("  [log emitted %d, folded here]",
                    ownRaw)
            end
            print(string.format("  %-7d %-26s you %5.1f  ref %5.1f  %s%s%s",
                r.id, tostring(nm), r.mine, r.rate, castable, canonNote,
                rawNote))
        end
        if pull and pull.counts then
            local extra = {}
            for id, n in pairs(pull.counts) do
                if not refCanon[id] then
                    extra[#extra + 1] = { id = id, rate = n / mins }
                end
            end
            table.sort(extra, function(a, b) return a.rate > b.rate end)
            if extra[1] then
                print("  -- you cast, reference does not list --")
                for i = 1, math.min(8, #extra) do
                    local eid = extra[i].id
                    -- Castability is the measurable signal for whether
                    -- an id is a player decision at all. The recorder
                    -- listens to UNIT_SPELLCAST_SUCCEEDED, which fires
                    -- per bolt for some channels under the BOLT's id
                    -- rather than the channel's - those ids are not in
                    -- the spellbook, and Warcraft Logs does not list
                    -- them either. Printing it turns "why is Penance
                    -- 27.7/min" into an answer instead of a theory.
                    local known = (Call(IsPlayerSpell, eid)
                        or Call(IsSpellKnown, eid))
                    local linked
                    if NS.ExplainPair then
                        for _, r in ipairs(rows) do
                            local a = NS.ExplainPair(eid, r.id)
                            if a then
                                linked = string.format("%d via %s", r.id, a)
                                break
                            end
                        end
                    end
                    print(string.format("  %-7d %-26s you %5.1f  %s%s",
                        eid,
                        tostring(NS.SpellName and NS.SpellName(eid) or "?"),
                        extra[i].rate,
                        known and "in spellbook" or "NOT IN SPELLBOOK",
                        linked and ("  -> links to " .. linked) or ""))
                end
            end
            -- WHICH API KNOWS THESE ARE THE SAME BUTTON?
            --
            -- A reference ability the player cannot cast, sitting
            -- beside one they cast heavily, is the signature of a split
            -- identity - Void Blast at 21.4 that you "never cast",
            -- above Smite at 18.6 that you cast constantly. Guessing
            -- which client API holds that link cost a whole round, so
            -- ask all of them and print the answer.
            if NS.ExplainPair then
                local unresolved = {}
                for _, r in ipairs(rows) do
                    local castable = Call(IsPlayerSpell, r.id)
                        or Call(IsSpellKnown, r.id)
                    if not castable and r.rate >= 0.5 then
                        unresolved[#unresolved + 1] = r
                    end
                end
                if unresolved[1] then
                    print("  -- identity probe: reference abilities you"
                        .. " cannot cast --")
                    for _, r in ipairs(unresolved) do
                        local best, bestRate, api
                        for _, e in ipairs(extra) do
                            local a = NS.ExplainPair(r.id, e.id)
                            if a and (not bestRate or e.rate > bestRate) then
                                best, bestRate, api = e.id, e.rate, a
                            end
                        end
                        -- also test against ids the player DID cast that
                        -- the reference lists, which is the Void
                        -- Blast/Smite shape
                        if not best and pull.counts then
                            for id, n in pairs(pull.counts) do
                                local a = NS.ExplainPair(r.id, id)
                                local rt = n / mins
                                if a and (not bestRate or rt > bestRate) then
                                    best, bestRate, api = id, rt, a
                                end
                            end
                        end
                        print(string.format("    %-7d %-24s -> %s",
                            r.id,
                            tostring(NS.SpellName and NS.SpellName(r.id) or "?"),
                            best and string.format(
                                "%d (%s) via %s", best,
                                tostring(NS.SpellName and NS.SpellName(best)
                                    or "?"), api)
                                or "NO API LINKS IT to anything you cast"))
                    end
                end
            end
        end
    elseif cmd == "autolog" then
        -- Was only reachable via /mmdebug autolog: a debug command, under
        -- a different prefix, absent from help. A setting that writes to
        -- disk has to be discoverable from the addon's own commands.
        local mm = NS.MM
        if mm and MythicMirrorDB and MythicMirrorDB.settings then
            local on = not MythicMirrorDB.settings.autolog
            MythicMirrorDB.settings.autolog = on
            P("automatic combat logging: " .. (on and "ON" or "OFF"))
            if on then
                print("  Writes WoWCombatLog.txt while you are in a raid or"
                    .. " dungeon, and stops when you leave.")
            end
        else
            P("death recording is not loaded, so there is nothing to log")
        end
    elseif cmd == "demo" then
        if NS.DemoToggle then NS.DemoToggle(msg) end
    elseif cmd == "how" or cmd == "method" then
        P("How Hindsight compares")
        print("  |cffb3b8c5Reference|r  strong logged parses for your spec on the")
        print("             selected fight, bundled with the addon and")
        print("             regenerated each season. /hind version shows the age.")
        -- Reviewer item 14: state the segmentation explicitly. A player
        -- who does not know the reference is hero-specific cannot judge
        -- whether to trust it.
        local heroName
        if NS.CurrentHeroTree then _, heroName = NS.CurrentHeroTree() end
        if heroName then
            print("  |cffb3b8c5Hero tree|r  sampled from " .. heroName
                .. " parses only, where the data")
            print("             supports it. The two hero trees add different")
            print("             abilities and change how shared ones are used,")
            print("             so mixing them describes a build nobody plays.")
        end
        print("  |cffb3b8c5Comparison|r what you cast and when, against what they cast.")
        print("             Cast MIX, not raw rate - playing on more targets")
        print("             is not a mistake.")
        print("  |cffb3b8c5Confidence|r how many parses agreed, and how many existed.")
        print("             Ten of ten across three logs is three people,")
        print("             and it says so.")
        -- Raised by a user: the reference comes from geared parsers, and
        -- tier can change a rotation outright. Better said than not.
        print("  |cffb3b8c5Gear|r       sampled parses are from well-geared players. If a")
        print("             set bonus changes your rotation and you do not have")
        print("             it yet, the cast mix will differ for that reason.")
        print("  |cffb3b8c5Limits|r     movement, assignments, raid strategy and procs")
        print("             are not visible to an addon. For healers, who you")
        print("             healed and whether they needed it is not visible.")
        print("             A comparison is not a verdict.")
    elseif cmd == "help" or cmd == "?" then
        P("Commands:")
        print("  /hind              - toggle the window")
        print("  /hind def          - pick which defensives to track")
        print("  /hind rotation     - chat comparison of your last pull")
        print("  /hind chat         - chat comparison of your build")
        print("  /hind equiv <a> <b> - treat spell a as spell b in comparisons")
        print("  /hind replaces <a> <b> - one ability reported under two ids")
        print("  /hind canon <id> - show how a spell folds for comparison")
    print("  /hind mapids - dump this season's challenge mapIDs (English client)")
        print("  /hind auto         - toggle auto open on ready check")
        print("  /hind quiet        - toggle the ready-check chat reminder")
        print("  /hind minimap      - show/hide the minimap button")
        print("  |cff7a5af8Interface > AddOns > Hindsight|r - checkboxes for all of these")
        print("  /hind scale <0.5-2> - resize the window")
        print("  /hind version      - versions and data age")
        print("  /hind how          - what Hindsight compares, and what it cannot see")
        print("  /hind casts        - raw spell ids behind the cast comparison")
        print("  /hind deaths       - what death history is actually stored")
        print("  /hind autolog      - automatic combat logging (off by default)")
        print("  /hind demo [key] [healer]  - fill every tab with synthetic data")
        print("      /hind demo          raid boss, your role")
        print("      /hind demo key      Mythic+ run, trash included")
        print("      /hind demo healer   preview the healer view")
        print("      /hind demo off      back to your own data")
        print("  /mmdebug         - death-recording diagnostics")
    elseif cmd == "scale" then
        local v = tonumber((msg or ""):match("scale%s+([%d%.]+)"))
        if v and v >= 0.5 and v <= 2 then
            HindsightDB.scale = v
            if NS.Frame then NS.Frame:SetScale(v) end
            P(string.format("window scale set to %.2f", v))
        else
            P("Usage: /hind scale 0.8   (0.5 to 2; current "
                .. string.format("%.2f", HindsightDB.scale or 1) .. ")")
        end
    elseif cmd == "" then
        if NS.Toggle then NS.Toggle() else NS.Compare() end
    else
        P(string.format("Unknown command '%s'. /hind help lists them.", cmd))
    end
end

-- ============================================================
-- /hind selftest
-- ============================================================
-- A release gate that runs inside the client, against the real APIs
-- and the real shipped data. Every defect this addon shipped in the
-- last week was checkable at runtime and nobody checked it, because
-- checking meant opening four tabs and knowing what "right" looked
-- like on each. This does the part a machine can decide, so a human
-- only has to judge the part that needs judgement.
--
-- It reads only. It changes no state, records no pull, writes no
-- saved variable. Running it during a raid is safe and pointless.

local function ST(ok, label, detail)
    local mark = ok and "|cff3ddc84PASS|r" or "|cffff5c7aFAIL|r"
    if ok == nil then mark = "|cffb3b8c5 --|r" end
    P(string.format("%s  %s%s", mark, label,
        detail and ("   |cffb3b8c5" .. detail .. "|r") or ""))
    return ok
end

-- Every spell id reachable from ANY hero subtree of this spec, not
-- just the active one. Lets the self test separate "the other hero
-- tree" (expected, harmless, already excluded from scoring) from "a
-- spell no build of this spec can produce" (a data defect).
-- Returns all, mine, others
--   all     every hero-tree spell for this class (unchanged behaviour)
--   mine    only the active hero tree's spells
--   others  only the inactive hero trees' spells
--
-- Talent ids turned out to be the wrong instrument for identifying
-- which tree a reference plays: the generator's signatures are class
-- talents, so they match nothing whichever id space you compare in.
-- What a reference cannot fake is what it CASTS. A Voidweaver
-- reference casts Void Blast; an Oracle one does not. Splitting the
-- spell set by tree turns the cpm table - which every profile already
-- carries - into a direct answer.
function NS.SpecHeroSpells()
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    if not configID then return nil end
    local ci = Call(C_Traits and C_Traits.GetConfigInfo, configID)
    local treeID = type(ci) == "table" and ci.treeIDs and ci.treeIDs[1]
    if not treeID then return nil end
    local active = NS.ActiveSubTree and NS.ActiveSubTree()
    local out, mine, others = {}, {}, {}
    for _, nodeID in ipairs(Call(C_Traits.GetTreeNodes, treeID) or {}) do
        local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
        if type(info) == "table" and info.subTreeID then
            local bucket = (active and info.subTreeID == active) and mine
                or (active and others or nil)
            for _, entryID in ipairs(info.entryIDs or {}) do
                local ei = Call(C_Traits.GetEntryInfo, configID, entryID)
                if ei and ei.definitionID then
                    local di = Call(C_Traits.GetDefinitionInfo, ei.definitionID)
                    -- BOTH ids, not one or the other. `spellID or
                    -- overriddenSpellID` kept only the first when both
                    -- existed, which is exactly the case that matters:
                    -- an override talent (Void Shield replacing Power
                    -- Word: Shield) carries the granted id in one field
                    -- and the replaced id in the other, and the logs
                    -- report whichever the caster actually used. Losing
                    -- either one left the ability looking foreign to
                    -- the self test on the very tree that grants it.
                    if di then
                        if di.spellID then
                            out[di.spellID] = true
                            if bucket then bucket[di.spellID] = true end
                        end
                        if di.overriddenSpellID then
                            out[di.overriddenSpellID] = true
                            if bucket then bucket[di.overriddenSpellID] = true end
                        end
                    end
                end
            end
        end
    end
    return out, mine, others
end

function NS.SelfTest()
    local fails, checks = 0, 0
    local function check(ok, label, detail)
        checks = checks + 1
        if ok == false then fails = fails + 1 end
        ST(ok, label, detail)
    end

    P("|cff7a5af8=== Hindsight self test ===|r")

    -- ---- 1. the shipped data loaded at all ----
    local meta = NS.ReferenceMeta or {}
    local encList = NS.Encounters and NS.Encounters() or {}
    check(type(NS.Reference) == "table"
        and type(NS.Reference.__byEncounter) == "table"
        and #encList > 0,
        "reference data loaded",
        string.format("%d encounters", #encList))
    check(meta.season ~= nil and meta.generated ~= nil,
        "data is stamped",
        string.format("%s  %s", tostring(meta.season or "?"),
            tostring(meta.generated or "?")))
    local age = NS.DataAgeDays and NS.DataAgeDays()
    check(age == nil or age < 21, "data is not stale",
        age and (age .. " days old") or "age unknown")

    -- ---- 2. this character resolves ----
    -- The key must come from the numeric spec id, not from localized
    -- class and spec names. A key built from localized strings looks
    -- perfectly healthy here and then matches nothing in SpecData, so
    -- this check states WHICH route produced it.
    local specKey, specID, unknownID
    if NS.ResolveSpecKey then
        specKey, specID, unknownID = NS.ResolveSpecKey()
    else
        specKey = NS.CurrentSpecKey and NS.CurrentSpecKey()
    end
    if unknownID then
        check(false, "spec resolves from its numeric id", string.format(
            "spec id %s is not in this build's table - please report it;"
            .. " falling back to the English spec name, which cannot work"
            .. " on a translated client", tostring(specID or "?")))
    else
        check(specKey ~= nil and specKey ~= "?:?", "spec resolves",
            string.format("%s  (id %s)", tostring(specKey),
                tostring(specID or "?")))
    end

    -- Truncation again: heroName was ALWAYS nil here, which is why the
    -- self test said "unnamed (20)" one line after /hind debug printed
    -- "Oracle (subTree 20)" for the same character in the same session.
    local sub, heroName
    if NS.CurrentHeroTree then sub, heroName = NS.CurrentHeroTree() end
    check(sub ~= nil, "hero tree resolves",
        string.format("%s (%s)", tostring(heroName or "unnamed"), tostring(sub)))

    local buildKey = NS.CurrentBuildKey and NS.CurrentBuildKey()
    check(buildKey ~= nil and buildKey:find(":"), "build key formed", buildKey)

    local entries = NS.HeroEntrySet and NS.HeroEntrySet()
    local nEntries = 0
    for _ in pairs(entries or {}) do nEntries = nEntries + 1 end
    check(nEntries > 0, "hero entry set built",
        nEntries .. " ids in your tree (entries + nodes)")

    -- ---- 3. the encounter selection is real ----
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    local selOK = false
    for _, e in ipairs(encList) do
        if sel and e.id == sel.id then selOK = true break end
    end
    check(selOK, "selected encounter exists in this data",
        sel and (sel.name .. "  (" .. tostring(sel.kind) .. ")") or "none")

    -- ---- 4. the reference resolves to THIS hero tree ----
    local prof, key, hero
    if NS.HeroProfile then prof, key, hero = NS.HeroProfile() end
    check(prof ~= nil, "reference profile found", key)
    local mode = hero and hero.mode or "?"
    if mode == "hero" then
        check(true, "reference is hero-specific",
            string.format("%s, %d parses", tostring(hero.name), hero.samples or 0))
    elseif mode == "thin" then
        check(nil, "reference is hero-specific",
            string.format("thin: only %d %s parses - reported, not blended",
                hero.samples or 0, tostring(hero.name)))
    elseif mode == "nomatch" then
        -- Informational, not a failure. This is a property of the
        -- reference data for this encounter, not something wrong with
        -- the addon or the player's build, and there is nothing they
        -- can do about it. Blocking a release on it - while the panel
        -- correctly declines to score the comparison - trains the
        -- reader to ignore the self test.
        check(nil, "reference is hero-specific",
            "no bucket matches your tree - comparing against the"
            .. " spec-wide blend, and not scoring it")
    else
        check(nil, "reference is hero-specific",
            (hero and hero.why)
                and ("not segmented for you: " .. hero.why)
                or "this encounter's data is not segmented")
    end

    -- ---- 5. nothing foreign in YOUR reference ----
    -- The one failure users notice: another class's rotation appearing
    -- as advice. Cheap to check here because the client knows what
    -- this character can cast.
    -- Three populations, and only the third is a defect:
    --   castable            - normal
    --   other hero tree     - expected, already excluded from scoring
    --   neither             - no build of this spec produces it
    -- The first version of this check counted all three together and
    -- failed on healthy data, which is worse than not checking.
    local heroSpells = NS.SpecHeroSpells()
    -- Ask the PRODUCT which abilities it already discards. A self test
    -- that applies its own rule instead of the comparison's rule is
    -- just a second opinion, and it flagged Shadowy Apparition - a
    -- derived cast the addon has excluded correctly for days.
    -- NOT `local a,b,c,d = f and f(x)`. Lua's `and` truncates a call
    -- to ONE return value, so that form silently bound nil to the
    -- fourth slot and this check flagged every derived cast the addon
    -- already excludes. The self test was lying about the product.
    local lastPull = HindsightCharDB and HindsightCharDB.lastPull
    local lastCounts = (lastPull and lastPull.counts) or {}
    local alreadyExcluded = {}
    if NS.ReferenceCasts then
        local _, _, _, ex = NS.ReferenceCasts(prof)
        alreadyExcluded = ex or {}
    end
    local otherTree, unexplained, biggest = 0, 0, nil
    if prof and prof.cpm then
        for idStr, rate in pairs(prof.cpm) do
            local id = tonumber(idStr)
            local known = id and (Call(IsPlayerSpell, id)
                or Call(IsSpellKnown, id))
            if id then id = (NS.Canon and NS.Canon(id)) or id end
            -- The strongest evidence available: did THIS character
            -- cast it? Void Volley is a Voidweaver ability the client
            -- does not report through IsPlayerSpell and whose cast id
            -- is not the talent's spellID, so both other tests miss
            -- it - while the player's own log shows them casting it
            -- sixty times. An ability you have demonstrably used is
            -- not foreign, whatever the API says.
            local iCast = lastCounts[id] and lastCounts[id] > 0
            if id and not known and not iCast and not alreadyExcluded[id]
                and rate and rate > 3 then
                if heroSpells and heroSpells[id] then
                    otherTree = otherTree + 1
                elseif heroSpells then
                    unexplained = unexplained + 1
                    if not biggest or rate > biggest[2] then
                        biggest = { id, rate }
                    end
                end
            end
        end
    end
    if not heroSpells then
        check(nil, "reference contains only this spec's abilities",
            "cannot read the talent tree to judge")
    elseif unexplained > 0 and mode ~= "hero" and mode ~= "thin" then
        -- AN UNSEGMENTED REFERENCE BLENDS BOTH HERO TREES, so it
        -- legitimately contains abilities the player cannot cast. That
        -- is a known property of the data, not a defect in it, and
        -- failing the release for it tells the user to fix something
        -- that is not broken - while hiding the thing that IS worth
        -- knowing, which is that the comparison is blended.
        --
        -- Reported, never silent: the abilities are still excluded from
        -- the comparison, and the Build tab already says the reference
        -- blends both trees.
        check(nil, "reference contains only this spec's abilities",
            string.format("%d from outside your tree (largest %s at %.1f/min)"
                .. " - expected: this encounter's data is not segmented",
                unexplained + otherTree,
                tostring(biggest and (NS.SpellName and NS.SpellName(biggest[1])
                    or biggest[1])), biggest and biggest[2] or 0))
    else
        -- Said plainly and early, because it explains every other number
    -- on the screen. A levelling character reading "3.5 vs 23.6" needs
    -- to know the two sides are not comparable before they read the
    -- rest, not after.
    do
        local atMax, lvl, cap = NS.AtMaxLevel()
        if atMax == false then
            -- nil, not false: this is not a failure of the addon or of
            -- the player. It is a statement about what the data can be
            -- used for, and the selftest's `--` form says exactly that.
            check(nil, "character is at the reference's level",
                string.format("level %s against level %s raid and keystone"
                    .. " parses - findings are withheld",
                    tostring(lvl), tostring(cap)))
        end
    end

    check(unexplained == 0, "reference contains only this spec's abilities",
            unexplained == 0
                and string.format("clean (%d from the other hero tree)", otherTree)
                or string.format("%d unexplained, largest %s at %.1f/min",
                    unexplained,
                    tostring(biggest and (NS.SpellName and NS.SpellName(biggest[1])
                        or biggest[1])), biggest and biggest[2] or 0))
    end

    -- ---- 6. the import string comes from your own tree ----
    if HindsightDB.encoderOK == false then
        check(nil, "reference build available",
            "encoder disabled on this client")
    else
        local str, why
        if NS.TopBuildString then str, why = NS.TopBuildString() end
        if str and #str > 20 then
            check(true, "reference build available",
                string.format("%d chars", #str))
        else
            check(nil, "reference build available",
                tostring(why or "none for this hero tree yet"))
        end
    end

    -- ---- 7. gear is readable (the welded-green-light bug) ----
    local gear = NS.MyGear and NS.MyGear() or {}
    check(gear.__readable ~= false, "gear is readable",
        gear.__readable == false and "cannot read - prep check will say so"
            or "enchant and gem check active")

    -- ---- 8. death recording ----
    local MM = NS.MM
    check(MM ~= nil and MM.Hist ~= nil, "death recording available",
        (MythicMirrorDB and MythicMirrorDB.settings
            and MythicMirrorDB.settings.autolog) and "autolog ON" or "autolog off")

    -- ---- 9. the last pull is comparable to this build ----
    local lp = HindsightCharDB and HindsightCharDB.lastPull
    if not lp then
        check(nil, "last pull is on this build", "no pull recorded yet")
    else
        -- "comparable" claimed more than this check makes.
        --
        -- It compares buildKey only - same spec, same hero tree. It
        -- says nothing about whether the pull happened on the SELECTED
        -- encounter, so a keystone run read green under a raid boss
        -- selection. The comparison itself handles that correctly and
        -- warns, but a status line that reads "comparable" while the
        -- panel below says the opposite is the same half-truth as "0
        -- taken by all 15". Name what was actually checked, and name
        -- the encounter so a mismatch is visible here too.
        local same = (not lp.buildKey) or (lp.buildKey == buildKey)
        if same then
            local sel = NS.SelectedEncounter and NS.SelectedEncounter()
            local selName = sel and sel.name
            local lbl = tostring(lp.label or "?")
            local note = string.format("%s, %d casts", lbl, lp.events or 0)
            if selName and lbl ~= "?" then
                local a, b = tostring(selName):lower(), lbl:lower()
                if a ~= b and not (a:find(b, 1, true) or b:find(a, 1, true)) then
                    note = note .. string.format(
                        "  - not %s, so rates are reported unscored",
                        tostring(selName))
                end
            end
            check(true, "last pull is on this build", note)
        else
            -- NOT A FAILURE. The pull was recorded on a different spec
            -- or hero tree, and refusing to compare it is the addon
            -- working exactly as designed - the message even said so
            -- while failing the release.
            --
            -- A self test that blocks a release for a correct,
            -- transient user state is a self test people learn to
            -- override, which costs more than the check is worth.
            -- Informational; the next pull on this build clears it.
            check(nil, "last pull is on this build", string.format(
                "recorded on %s, you are now %s - it will be refused,"
                .. " correctly. Pull once on this build to clear.",
                tostring(lp.heroName or lp.buildKey or "?"),
                tostring(buildKey or "?")))
        end
    end

    -- ---- 10. errors caught internally ----
    local errs = (MythicMirrorDB and MythicMirrorDB.errors) or {}
    check(#errs == 0, "no internal errors recorded",
        #errs == 0 and "none" or (#errs .. " - see /mmdebug errors"))

    P(string.format("|cff7a5af8===|r  %d checks, |cff%s%d failed|r",
        checks, fails == 0 and "3ddc84" or "ff5c7a", fails))
    if fails == 0 then
        P("|cff3ddc84Machine checks pass.|r Now judge these by eye:")
        P("  1. BUILD names your hero tree and its parse count")
        P("  2. EXECUTION cast rates are plausible for your spec")
        P("  3. SURVIVAL shows your deaths, timeline readable")
        P("  4. No text overlapping or running off the panel")
    else
        P("|cffff5c7aDo not release.|r Fix the FAIL lines above first.")
    end
end
