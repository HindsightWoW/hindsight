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

-- Caught errors split into this version's and older ones. MM.Guard
-- stamps each with MM.VERSION, the same string compared here. When the
-- running version cannot be read, nothing can be ruled old, so every
-- error counts as current - failing loud beats hiding a live one.
function NS.CurrentErrors()
    local list = (MythicMirrorDB and MythicMirrorDB.errors) or {}
    local now = NS.MM and NS.MM.VERSION
    local known = now and now ~= "" and now ~= "unknown" and now ~= "?"
    local current, older = {}, 0
    for _, e in ipairs(list) do
        if known and type(e) == "table" and e.version ~= now then
            older = older + 1
        else
            current[#current + 1] = e
        end
    end
    return current, older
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
    -- DEMO SCENE: while a /hind demo scene is on, the scene answers.
    if NS.DemoScene then return NS.DemoScene.role end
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
    -- DEMO SCENE: while a /hind demo scene is on, the scene answers.
    if NS.DemoScene then return NS.DemoScene.myTalents end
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
    -- DEMO SCENE: while a /hind demo scene is on, the scene answers.
    if NS.DemoScene then return NS.DemoScene.names end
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
    -- DEMO SCENE: while a /hind demo scene is on, the scene answers.
    if NS.DemoScene then return NS.DemoScene.heroTree end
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
-- OVERRIDABLE, so a recorded pull can be read against its OWN build.
--
-- A player who runs six keys a night and respecs for each one had every
-- pull refused: the reference is resolved from the LIVE character, so a
-- key recorded on Oracle was compared against whatever they were
-- wearing when they opened the window, and the addon correctly declined
-- rather than mix two rotations. Correct, and useless - the data was
-- there and unreachable, and the screen said "nothing recorded yet".
--
-- The refusal's reasoning is right and its conclusion was wrong. An
-- Oracle pull IS comparable - to the Oracle reference. Only the
-- insistence on the CURRENT build made it incomparable.
--
-- A saved pull stores buildKey ("Priest:Discipline:20"), and
-- BucketSubTree returns a declared subtree id without consulting the
-- client at all, so the bucket can be selected from the pull alone.
-- This is the hook that lets the comparison say which build it means.
function NS.CurrentHeroTree()
    if NS.HeroTreeOverride then
        return NS.HeroTreeOverride, NS.HeroTreeOverrideName
    end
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
    if NS.DemoScene then return NS.DemoScene.allHeroEntries end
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
    if hero.mode == "hero" and not hero.byExclusion then return false end

    -- IDENTIFIED BY CASTS IS NOT IDENTIFIED BY BUILDS.
    --
    -- CastIdentifiedTree can now conclude "the reference plays your
    -- tree" from the total absence of the other tree in the cast-rate
    -- table, and that unblinds hero talents here - which is right when
    -- it is right, and a false-finding machine when it is not.
    --
    -- The two rest on different evidence. Cast rates come from the
    -- CAST LOGS (ten of them); the talent histogram comes from the
    -- SAMPLED BUILDS (fifteen). A tier where all ten logged players ran
    -- Archon can still contain a Voidweaver among the other five, and
    -- their hero talents would then be reported to an Archon player as
    -- talents the reference takes and they do not. The addon would be
    -- inventing a difference out of a tree the player cannot even see.
    --
    -- So a by-exclusion identification is re-checked against the build
    -- evidence directly: if any entry from ANOTHER hero tree appears in
    -- this profile's own histogram, hero talents stay blinded. Build
    -- evidence for a build decision.
    if hero.mode == "hero" and hero.byExclusion then
        local allHero = NS.AllHeroEntrySet and NS.AllHeroEntrySet()
        local mine = NS.HeroEntrySet and NS.HeroEntrySet()
        if not (allHero and mine) then return allHero or false end
        -- Counted rather than short-circuited, so the decision can be
        -- audited. `0 other-tree entries out of 0 checked` and
        -- `0 out of 76` produce the same boolean and mean opposite
        -- things - the first is the id spaces failing to line up, which
        -- this file has been bitten by before, and it would silently
        -- unblind every profile. The numbers go to /hind debug.
        -- THROUGH RefNodes, the accessor BuildDiff itself uses.
        --
        -- The first draft walked `prof.entries` and `prof.nodes` with a
        -- raw pairs() and reported "0 entries checked" against a
        -- profile that plainly had nodes. Two reasons, both of which
        -- RefNodes already handles: a profile has no `entries` field at
        -- all, and `nodes` may be either a map of id -> count or an
        -- ARRAY whose keys are 1..n - so the raw loop was reading list
        -- indices as talent ids.
        --
        -- Reading the reference through the same accessor as the code
        -- being guarded is the only way this check stays true when the
        -- emitted shape changes again.
        local checked, hero_hits, other_hits = 0, 0, 0
        for _, e in ipairs(NS.RefNodes(prof)) do
            checked = checked + 1
            if allHero[e.id] then
                hero_hits = hero_hits + 1
                if not mine[e.id] then other_hits = other_hits + 1 end
            end
        end
        NS.lastHeroBlind = string.format(
            "%d entries checked, %d are hero entries, %d from another tree",
            checked, hero_hits, other_hits)
        if other_hits > 0 then return allHero end
        if hero_hits == 0 then
            -- Not one hero entry recognised in the whole histogram. The
            -- profile cannot be shown to be clean, because nothing was
            -- actually compared; treat that as unproven rather than as
            -- proof of absence.
            NS.lastHeroBlind = NS.lastHeroBlind
                .. "  - no hero entries recognised, so blinded"
            return allHero
        end
        return false
    end
    local allHero = NS.AllHeroEntrySet and NS.AllHeroEntrySet()
    -- nil means the client did not report subTreeID on any node, so we
    -- cannot tell hero entries from class ones. Filtering nothing is
    -- correct; filtering blind is not.
    if not allHero then return false end
    return allHero
end

function NS.HeroEntrySet()
    -- DEMO SCENE: the scene's hero entries, from frozen 12.1 data. The
    -- client's made a split scene read the blend on an Evoker and the
    -- logged-in Monk's own tree on a Monk.
    if NS.DemoScene then return NS.DemoScene.heroEntries end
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

-- Is a talent node's spell passive? The game draws passive talents as
-- circles and active abilities as squares; the Build tree does the same
-- (2026-09-30). The client knows; nothing else does.
-- Does the client have this atlas? A wrong name draws nothing, so a
-- shape that needs one asks first (/hind atlascheck lists the candidates).
function NS.HasAtlas(name)
    local get = C_Texture and C_Texture.GetAtlasInfo
    return (get and type(Call(get, name)) == "table") and true or false
end

function NS.NodeIsPassive(spellID)
    if not spellID or not (C_Spell and C_Spell.IsSpellPassive) then return false end
    return Call(C_Spell.IsSpellPassive, spellID) and true or false
end

function NS.TreeMap()
    -- DEMO SCENE: while a /hind demo scene is on, the scene answers.
    -- The client can draw only the player's OWN current spec's tree;
    -- a Monk scene on anything else gets the Build tab's note instead
    -- of the wrong tree carrying Monk choices.
    if NS.DemoScene and NS.DemoScene.noTree then return nil end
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
                -- THE CHOSEN SIDE OF A CHOICE NODE, NOT THE FIRST ONE.
                --
                -- This walked entryIDs and kept the first entry that
                -- had an icon. On a normal node there is only one, so
                -- it was right by accident. On a CHOICE node there are
                -- two and it took whichever Blizzard happens to list
                -- first, so the tree drew that talent's icon and name
                -- whatever the player had actually picked - a live
                -- report had the Fel-Scarred tree showing Student of
                -- Suffering on a character running Flamebound, and
                -- every Devourer in the reference field running
                -- Flamebound too.
                --
                -- activeEntry is what the client says is actually
                -- selected, so it wins when there is one. The old walk
                -- stays as the fallback for a node with nothing chosen,
                -- where any of its entries is an equally fair label.
                local chosen = info.activeEntry and info.activeEntry.entryID
                if chosen then
                    local en = NS.EntryNames()[chosen]
                    if en then
                        n.spellID, n.icon, n.name = en.spellID, en.icon, en.name
                        n.entryID = chosen
                    end
                end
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
                n.passive = NS.NodeIsPassive(n.spellID)
                -- A choice node offers more than one talent; the game draws
                -- it as an octagon (UI TakeTree).
                local SEL = Enum and Enum.TraitNodeType and Enum.TraitNodeType.Selection
                n.choice = ((info.entryIDs and #info.entryIDs > 1)
                    or (SEL and info.type == SEL)) and true or false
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
-- THE BUILD'S SAVED FACTS (release 1, task 9c). The game loads only your
-- class's data file (SpecData_<CLASS>.lua), so counting what is loaded
-- counts one class. The split step saves the full file's totals in
-- ReferenceMeta.facts, by the same rules as the counts below. They are
-- used only while they describe the loaded reference: every encounter
-- they name is loaded. A test that swaps in its own reference, or an
-- older full file with no facts, is counted as it is.
function NS.BuildFacts()
    local m = NS.ReferenceMeta
    local f = type(m) == "table" and type(m.facts) == "table" and m.facts
    local by = NS.Reference and NS.Reference.__byEncounter
    if not f or type(f.perEncounter) ~= "table" or type(by) ~= "table" then return nil end
    for id in pairs(f.perEncounter) do
        if type(by[id]) ~= "table" then return nil end
    end
    return f
end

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
    -- the full file's total, not your class's (task 9c)
    local f = NS.BuildFacts()
    local full = f and tonumber(f.profilesAll)
    if full and full > total then total = full end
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
    -- DEMO SCENE: none of it is the player's, so their level is not a
    -- reason to withdraw it. A new level-30 Monk saw every card empty.
    if NS.DemoScene then return true end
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

-- RAID INSTANCE NAMES FROM THE GAME'S OWN ENCOUNTER JOURNAL (005, 1.10.1).
--
-- Warcraft Logs files a whole tier under one zone, so the reference's
-- __zone put Nymrissa and Kith'ix under "The Venomous Abyss" until a
-- hand-kept generator table moved them. The journal already knows: on the
-- owner's 12.1.5 client it listed each raid boss under its real instance,
-- keyed by the same encounter id the reference uses (2026-10-17). Its
-- names are also in the client's language, which is what GetInstanceInfo
-- returns, so the zone match works on every locale.
--
-- One rule, not a list: the journal files world bosses under an
-- "instance" named after the tier itself ("Midnight"), so an instance
-- whose name equals its tier's name is not an instance. Built once, out
-- of combat, never while the journal is open (its selection is shared
-- with the player's journal), with the selected tier put back. Not saved.
local ejNames, ejTried
function NS.InstanceNames()
    if ejNames then return ejNames end
    if ejTried then return nil end
    local nTiers = type(EJ_GetNumTiers) == "function" and Call(EJ_GetNumTiers)
    if not nTiers or type(EJ_SelectTier) ~= "function"
        or type(EJ_GetInstanceByIndex) ~= "function"
        or type(EJ_SelectInstance) ~= "function"
        or type(EJ_GetEncounterInfoByIndex) ~= "function" then
        ejTried = true
        return nil
    end
    if Call(InCombatLockdown) then return nil end
    if EncounterJournal and EncounterJournal.IsShown and EncounterJournal:IsShown() then
        return nil
    end
    local prevTier = type(EJ_GetCurrentTier) == "function" and Call(EJ_GetCurrentTier) or nil
    local out = {}
    local ok = pcall(function()
        EJ_SelectTier(nTiers)
        local tierName = type(EJ_GetTierInfo) == "function" and EJ_GetTierInfo(nTiers) or nil
        for i = 1, 40 do
            local jid, iname = EJ_GetInstanceByIndex(i, true)
            if not jid then break end
            if type(iname) == "string" and iname ~= "" and iname ~= tierName then
                EJ_SelectInstance(jid)
                for k = 1, 30 do
                    local bname, _, _, _, _, _, dungeonEncounterID = EJ_GetEncounterInfoByIndex(k, jid)
                    if not bname then break end
                    local d = tonumber(dungeonEncounterID)
                    if d then out[tostring(d)] = iname end
                end
            end
        end
    end)
    if prevTier then pcall(EJ_SelectTier, prevTier) end
    ejTried = true
    if ok and next(out) then ejNames = out end
    return ejNames
end
-- for tests, and for a tier change mid-session
function NS.ResetInstanceNames() ejNames, ejTried = nil, nil end

function NS.Encounters()
    local ref = NS.Reference or {}
    local list = {}
    local ej = NS.InstanceNames and NS.InstanceNames() or nil
    if ref.__byEncounter then
        -- Only offer encounters that actually contain profiles. Two of the
        -- ids in the last build were whole-raid aggregates with no
        -- rankings, and one of them sorted first and became the default,
        -- so the window opened on an empty set every time.
        local facts = NS.BuildFacts()
        for id, set in pairs(ref.__byEncounter) do
            local n = 0
            for k in pairs(set) do
                -- Sidecar metadata is not a profile. Same predicate the
                -- spec-name fallback uses, because this rule existing
                -- in only one of the two places is what crashed 0.9.17.
                if NS.IsProfileKey(k) then n = n + 1 end
            end
            -- every class lists every boss the full file has, even one
            -- whose own file holds none of it (task 9c)
            local full = facts and tonumber(facts.perEncounter[id])
            if full and full > n then n = full end
            if n > 0 then
                local kind = set.__kind or "raid"
                list[#list + 1] = { id = id, name = (set.__name or id), count = n,
                                    -- the journal's instance for raid bosses;
                                    -- the reference's label otherwise
                                    zone = (kind == "raid" and ej and ej[tostring(id)])
                                        or set.__zone or "Encounters",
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
    -- A BOSS THE REFERENCE DOES NOT HAVE YET (ruling 004, Kith'ix on
    -- 12.1.5): the pull selected itself as a stub, so Survival and "Your
    -- last 10 s" work for it, and the reference tabs say it is not in the
    -- reference - never another boss's profile in its place.
    local stub = HindsightDB and HindsightDB.encounterStub
    if want ~= nil and type(stub) == "table" and stub.id == want then
        return { id = stub.id, name = stub.name or ("Encounter " .. tostring(stub.id)),
                 kind = "raid", zone = stub.zone, stub = true }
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
        -- A loose name match only without an id: with one, a near name is
        -- another boss.
        if not eid and pick(function(e)
            local n = (e.name or ""):lower()
            return n:find(want, 1, true) or want:find(n, 1, true)
        end) then return end
    end

    local zone, itype = Call(GetInstanceInfo)
    -- A RAID BOSS THE REFERENCE DOES NOT HAVE (ruling 004). The zone match
    -- below picked the first boss of the same raid and announced it
    -- ("Switched to ..."), so a Kith'ix pull read another boss's reference.
    -- With an encounter id in a raid, the pull keeps its own identity as a
    -- stub instead, silently.
    if eid and itype == "raid" then
        HindsightDB.encounterStub = { id = tostring(eid),
            name = (bossName and bossName ~= "") and bossName or nil, zone = zone }
        if HindsightDB.encounter ~= tostring(eid) then
            HindsightDB.encounter = tostring(eid)
            NS._treeMap = nil
            NS.InvalidateDiff("not in the reference")
            if NS.Refresh then NS.Refresh() end
        end
        return
    end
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

-- ---- top players on the pull's own difficulty (release 1, task 9b) ----
-- A raid pull is compared with top players on its own difficulty. Heroic
-- comes from its own build and its own file, kept apart from Mythic's:
--   NS.ReferenceByDifficulty.heroic = { meta = {...}, ref = { __byEncounter = {...} } }
-- NS.Reference stays Mythic's. Mythic+ is unchanged. Normal and Raid
-- Finder have no data, so they stay on deaths only. A spec with no Heroic
-- profile on this boss gets Mythic's, as before, and the coach keeps rungs
-- 3, 4 and 6 off for it (Coach.lua, SameDifficulty). No Heroic file: the
-- addon behaves exactly as it did.
local DIFF_SET_KEY = { [15] = "heroic" }
NS.DIFF_SET_KEY = DIFF_SET_KEY

-- the selected raid pull's difficulty id, or nil (a key, or no pull)
local function SelectedRaidDifficulty(sel)
    if not sel or sel.kind == "dungeon" then return nil end
    local p = NS.SelectedPull and NS.SelectedPull()
    if type(p) ~= "table" or p.kind == "key" then return nil end
    return tonumber(p.difficultyID)
end

-- The selected encounter's set on the pull's own difficulty, when a file
-- for that difficulty has it: set, meta, key ("heroic"). Else nil.
function NS.DifficultySet(sel)
    sel = sel or (NS.SelectedEncounter and NS.SelectedEncounter())
    local k = DIFF_SET_KEY[SelectedRaidDifficulty(sel) or 0]
    local all = k and NS.ReferenceByDifficulty
    local alt = type(all) == "table" and all[k]
    local by = type(alt) == "table" and type(alt.ref) == "table" and alt.ref.__byEncounter
    local set = type(by) == "table" and by[sel.id]
    if type(set) ~= "table" then return nil end
    return set, (type(alt.meta) == "table" and alt.meta or {}), k
end

-- ---- BENCHMARK AGAINST MYTHIC (task 14; PLAN-2.0) ----
-- A setting, off by default (HindsightDB.benchMythic): "Compare Heroic and
-- Normal pulls with Mythic top players". When on, a Heroic or Normal raid
-- pull is compared with Mythic top players (NS.MyProfile takes Mythic's
-- profile first), and the header says "compared with top players on
-- Mythic" in amber. The cooldown windows and the plan keep the pull's own
-- difficulty when that data exists (owner, Dec 25: NS.OwnDiffProfile).
-- Off, or on with no Mythic data for the spec: as before.
NS.MYTHIC_ID = 16
NS.BENCH_DIFFS = { [14] = true, [15] = true }
function NS.BenchMythicOn()
    return (type(HindsightDB) == "table" and HindsightDB.benchMythic == true) and true or false
end
-- the setting applies to a pull on this difficulty
function NS.BenchMythic(diffID)
    return NS.BenchMythicOn() and NS.BENCH_DIFFS[tonumber(diffID) or 0] == true
end
-- may a pull on diffID be judged against top players' data from dataID:
-- the same difficulty, or Mythic's data with the setting on
function NS.DiffMatches(diffID, dataID)
    diffID, dataID = tonumber(diffID), tonumber(dataID)
    if not (diffID and dataID) then return false end
    if diffID == dataID then return true end
    return dataID == NS.MYTHIC_ID and NS.BenchMythic(diffID)
end

-- Which abilities the fight decides, from the same file as the profile:
-- a Heroic profile's own list (task 9b), else Mythic's, as before.
function NS.ContextualFor(prof)
    local all = NS.ReferenceByDifficulty
    local k = type(prof) == "table" and type(prof.difficulty) == "string" and prof.difficulty:lower()
    local alt = k and k ~= "mythic" and type(all) == "table" and all[k]
    local ctx = type(alt) == "table" and type(alt.ref) == "table" and alt.ref.__contextual
    if type(ctx) == "table" then return ctx end
    return NS.Reference and NS.Reference.__contextual
end

-- The raid difficulties top players' data covers for this encounter, as
-- names in order ("Mythic", "Heroic"): what Quick Wins' grey line says a
-- pull is compared on.
function NS.ReferenceDifficulties(sel)
    sel = sel or (NS.SelectedEncounter and NS.SelectedEncounter())
    local out = { "Mythic" }
    local all = NS.ReferenceByDifficulty
    local alt = type(all) == "table" and all.heroic
    local by = type(alt) == "table" and type(alt.ref) == "table" and alt.ref.__byEncounter
    local set = sel and type(by) == "table" and by[sel.id]
    -- your spec's, not anyone's: a spec without Heroic players is not
    -- compared on Heroic pulls
    local key = NS.ResolveSpecKey and (NS.ResolveSpecKey())
    if type(set) == "table" and key and type(set[key]) == "table" then out[#out + 1] = "Heroic" end
    return out
end

-- The build facts of the data the selected pull is compared with (task
-- 9c): Heroic's meta when your profile comes from the Heroic file, else
-- Mythic's. The header, its tooltip and Settings date and name the patch
-- of the data from this, so a Heroic pull says when its own data was
-- built. Returns meta, and "heroic" when it is Heroic's.
function NS.ActiveMeta()
    -- no Heroic file: Mythic's, with nothing looked up, as before
    if type(NS.ReferenceByDifficulty) ~= "table" then return NS.ReferenceMeta or {}, nil, nil end
    local prof = NS.MyProfile and NS.MyProfile()
    local k = type(prof) == "table" and type(prof.difficulty) == "string" and prof.difficulty:lower()
    if k and k ~= "mythic" and NS.DifficultySet then
        local set, meta, dk = NS.DifficultySet()
        if set and dk == k and type(meta) == "table" then return meta, dk, set end
    end
    return NS.ReferenceMeta or {}, nil, nil
end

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

-- [B 1.10.3 fix2] D3 begin: the words for "which difficulty this counts".
-- {D} is one of the four names the ruling gives; any other id takes the
-- client's own name for it.
local DIFF_WORD = { [16] = "Mythic", [15] = "Heroic", [14] = "Normal", [17] = "Raid Finder" }
local DIFF_ORDER = { [16] = 1, [15] = 2, [14] = 3, [17] = 4 }
function NS.DeathDifficultyName(id)
    id = tonumber(id)
    if not id then return nil end
    -- [1.10.3 fix2, planner] nil when the client has no name for it
    -- (never "difficulty 233"): the caller then counts it as unknown.
    return DIFF_WORD[id] or (NS.DifficultyName and NS.DifficultyName(id)) or nil
end
-- "5 Mythic pulls" (or "5 pulls" when every difficulty is counted).
-- here: with "on this boss", before a session's day ("5 Mythic pulls
-- tonight on this boss", "5 Mythic pulls on this boss on Monday").
function NS.ScopedPulls(n, rec, here)
    n = tonumber(n) or 0
    local D = rec and rec.difficultyName
    local word = (n == 1) and "pull" or "pulls"
    local core = D and string.format("%d %s %s", n, D, word) or string.format("%d %s", n, word)
    -- a record cut to the recent pulls says which (owner, Dec 22): the
    -- session's own name, "tonight" or "on Monday" (owner, Dec 25)
    local boss = here and " on this boss" or ""
    if rec and rec.scope == "tonight" then
        local word = rec.scopeWord or "tonight"
        if word == "tonight" then return core .. " tonight" .. boss end
        return core .. boss .. " " .. word
    end
    if rec and rec.scope == "last" then return "your last " .. core .. boss end
    return core .. boss
end

-- ONE SESSION (owner, Dec 25): a raid night is the pulls with less than
-- 3 hours between them. Only the current session is "tonight": its last
-- pull less than 3 hours ago. An earlier one is named by the day it
-- started: "Monday" in the last week, else its date, "Dec 14"; one that
-- ended earlier the same day, "earlier today".
NS.SESSION_GAP = 3 * 3600
-- the first index of the last session in a list, oldest first; an item
-- with no time belongs to the one after it
function NS.SessionFirst(list, tsOf)
    local first, prev = #(list or {}) + 1, nil
    for i = #(list or {}), 1, -1 do
        local ts = tonumber(tsOf(list[i]))
        if prev and ts and prev - ts >= NS.SESSION_GAP then break end
        first = i
        if ts then prev = ts end
    end
    return first
end
-- the last session of a list, oldest first, as a new list
function NS.SessionOf(list, tsOf)
    local out = {}
    for i = NS.SessionFirst(list, tsOf), #(list or {}) do out[#out + 1] = list[i] end
    return out
end
-- what a session is called: { now, word, head }. word goes in a sentence
-- ("22 deaths in 21 pulls tonight", "... on Monday"), head starts one
-- ("Tonight: 21 pulls", "Monday: 21 pulls"). With no time on record, or
-- no clock, tonight, as before.
function NS.SessionName(firstTs, lastTs)
    firstTs = tonumber(firstTs)
    lastTs = tonumber(lastTs) or firstTs
    local now = (type(time) == "function") and tonumber(time()) or nil
    if not (firstTs and lastTs and now) or lastTs < 1e9 or now - lastTs < NS.SESSION_GAP then
        return { now = true, word = "tonight", head = "Tonight" }
    end
    local day = date("%Y-%m-%d", firstTs)
    local ago
    for k = 0, 6 do
        if date("%Y-%m-%d", now - k * 86400) == day then ago = k; break end
    end
    if ago == 0 then return { word = "earlier today", head = "Earlier today" } end
    local name = ago and date("%A", firstTs)
        or ((date("%b", firstTs) or "") .. " " .. ((date("%d", firstTs) or ""):gsub("^0", "")))
    return { word = "on " .. name, head = name }
end

-- the evening, from 5 pm: a new session's first pull is "tonight's"
-- then, else "today" (owner, Dec 25)
NS.EVENING_HOUR = 17
function NS.IsEvening()
    local now = (type(time) == "function") and tonumber(time()) or nil
    local d = (type(date) == "function") and (now and date("*t", now) or date("*t")) or nil
    return type(d) == "table" and (tonumber(d.hour) or 0) >= NS.EVENING_HOUR
end

-- DEEP DIVE'S TOTALS, RECENT ONLY (owner, Dec 22): never a total over
-- every saved pull in a headline or a tile. A copy of the boss's record
-- holding the last session's pulls (NS.SESSION_GAP), else the last 20,
-- with .scope saying which ("tonight" or "last") and .scopeWord the
-- session's name ("tonight", "on Monday").
-- The coach's own rules read the whole record, not this.
NS.RECENT_PULLS = 20
NS.RECENT_GAP = NS.SESSION_GAP
function NS.RecentRec(rec)
    if type(rec) ~= "table" or type(rec.pulls) ~= "table" or #rec.pulls == 0 or rec.scope then return rec end
    local list = rec.pulls
    local first, prev = #list, nil
    local stamped = tonumber(list[#list].ts or list[#list].startedAt) ~= nil
    local scope = "tonight"
    if stamped then
        for i = #list, 1, -1 do
            local ts = tonumber(list[i].ts or list[i].startedAt)
            if prev and ts and prev - ts >= NS.RECENT_GAP then break end
            first = i
            if ts then prev = ts end
        end
        if first == 1 then return rec end          -- every saved pull is tonight's: said as they are
    else
        first, scope = math.max(1, #list - NS.RECENT_PULLS + 1), "last"
        if first == 1 then return rec end          -- 20 or fewer: all of them, said as they are
    end
    local out = {}
    for k, v in pairs(rec) do out[k] = v end
    out.pulls = {}
    for i = first, #list do out.pulls[#out.pulls + 1] = list[i] end
    out.scope = scope
    if scope == "tonight" then
        local a, b = list[first], list[#list]
        out.scopeWord = NS.SessionName(a.ts or a.startedAt, b.ts or b.startedAt).word
    end
    out.allPulls = #list
    return out
end
-- ", all difficulties" when the selected pull's difficulty is unknown.
function NS.ScopeSuffix(rec)
    if rec and rec.difficultyName then return "" end
    return ", all difficulties"
end
-- "Also 3 pulls on Heroic, not counted here." One clause per difficulty,
-- joined with "; ". nil when no other difficulty holds pulls.
function NS.ScopeAlsoLine(rec)
    local o = rec and rec.others
    if not (o and #o > 0) then return nil end
    local parts = {}
    for _, x in ipairs(o) do
        parts[#parts + 1] = string.format("%d %s on %s", x.pulls, x.pulls == 1 and "pull" or "pulls", tostring(x.name))
    end
    return "Also " .. table.concat(parts, "; ") .. ", not counted here."
end
-- [B 1.10.3 fix2] D3 end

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
    -- DIFFICULTY IS A PROPERTY OF THE REFERENCE, NOT OF YOUR NIGHT.
    --
    -- Pulls are stored keyed "<encounter>-<difficulty>", and this used
    -- to hand back exactly ONE of those buckets: the difficulty you are
    -- standing in, or failing that whichever bucket was touched most
    -- recently. So RECENT PULLS was titled NORMAL underneath a mythic
    -- reference, and SURVIVAL's card counted four pulls while PULL BY
    -- PULL beneath it listed six. Both were right about their own
    -- bucket and neither was right about the night.
    --
    -- The generator fetches the hardest difficulty that has enough
    -- data and steps down only when it does not, so the reference a
    -- player is measured against does not depend on which difficulty
    -- they pulled. Splitting their own attempts by difficulty therefore
    -- divides the one thing that is genuinely theirs, for no comparison
    -- it enables.
    --
    -- Merged at READ time. The keys on disk are untouched, so this
    -- needs no migration and an older build reading the same
    -- SavedVariables still finds what it expects.
    -- [B 1.10.3 fix2] D3 begin. Judge section 13 D3 overrules the merge
    -- above for COUNTING: Survival and the Overview's Survival area count
    -- only the selected pull's difficulty, and name it, so progress is
    -- never mixed with farm. The other difficulties' pull counts ride
    -- along (merged.others) for "Also {m} pulls on {D2}, not counted
    -- here." A selected pull saved before 10-25 has no difficulty: then
    -- every pull counts and merged.allDifficulties says so. With no
    -- stored pull for this boss at all, the newest recorded pull's own
    -- difficulty (its bucket) stands in for the selected one.
    local prefix0 = selectedID .. "-"
    local wantDiff, wantKnown
    do
        local sp = NS.SelectedPull and NS.SelectedPull()
        if sp then
            wantDiff = tonumber(sp.difficultyID)
            wantKnown = wantDiff ~= nil
        else
            local bestTs
            for key, enc in pairs(encounters) do
                local ks = tostring(key)
                local d = ks:sub(1, #prefix0) == prefix0 and tonumber(ks:match("%-(%d+)$"))
                if d then
                    for _, pull in ipairs(MM.CountedPulls and MM.CountedPulls(enc.pulls or {}) or enc.pulls or {}) do
                        local t = tonumber(pull.ts or pull.startedAt) or 0
                        if not bestTs or t > bestTs or (t == bestTs and d > wantDiff) then
                            bestTs, wantDiff = t, d
                        end
                    end
                end
            end
            wantKnown = wantDiff ~= nil
        end
    end
    -- [1.10.3 fix2, planner] A difficulty the client can't name can't be
    -- named on the tab either: if the selected one, or any other holding
    -- pulls, has no name, count every pull and say "all difficulties".
    if wantKnown then
        local anon = not NS.DeathDifficultyName(wantDiff)
        for key, enc in pairs(encounters) do
            local ks = tostring(key)
            local d = ks:sub(1, #prefix0) == prefix0 and tonumber(ks:match("%-(%d+)$"))
            if d and d ~= wantDiff and #(enc.pulls or {}) > 0 and not NS.DeathDifficultyName(d) then anon = true end
        end
        if anon then wantKnown = false end
    end
    local merged, seenDiff, otherN = nil, {}, {}
    for key, enc in pairs(encounters) do
        local ks = tostring(key)
        if ks == selectedID or ks:sub(1, #prefix0) == prefix0 then
            merged = merged or { name = enc.name, key = selectedID,
                                 pulls = {}, difficulties = {} }
            merged.name = merged.name or enc.name
            local d = ks:match("%-(%d+)$")
            if d and not seenDiff[d] then
                seenDiff[d] = true
                merged.difficulties[#merged.difficulties + 1] = tonumber(d)
            end
            local counted = MM.CountedPulls and MM.CountedPulls(enc.pulls or {}) or enc.pulls or {}
            -- /hind demo stores its synthetic pulls under "<id>-demo",
            -- made for the demo pull itself: they are its difficulty.
            local dn = tonumber(d)
            if not dn and ks:sub(-5) == "-demo" and NS.DemoActive and NS.DemoActive() then dn = wantDiff end
            if (not wantKnown) or dn == wantDiff then
                -- [B 1.10.3] B8: a zero-length deathless encounter is not a
                -- pull. It stays in the file and is left out here, where
                -- Survival, the Overview and the summaries read.
                for _, pull in ipairs(counted) do
                    merged.pulls[#merged.pulls + 1] = pull
                end
            elseif dn and #counted > 0 then
                otherN[dn] = (otherN[dn] or 0) + #counted
            end
        end
    end
    if merged then
        merged.difficultyID = wantKnown and wantDiff or nil
        merged.difficultyName = wantKnown and NS.DeathDifficultyName(wantDiff) or nil
        merged.allDifficulties = not wantKnown
        merged.others = {}
        for d, m in pairs(otherN) do
            merged.others[#merged.others + 1] = { id = d, pulls = m, name = NS.DeathDifficultyName(d) }
        end
        table.sort(merged.others, function(a, b)
            local ra, rb = DIFF_ORDER[a.id] or 99, DIFF_ORDER[b.id] or 99
            if ra ~= rb then return ra < rb end
            return a.id < b.id
        end)
    end
    -- [B 1.10.3 fix2] D3 end
    if merged and #merged.pulls > 0 then
        -- Oldest first, because BuildEncounterSummary reads
        -- `pulls[#pulls]` as the most recent one. Concatenating two
        -- buckets leaves them in table-iteration order, which is not
        -- an order at all.
        table.sort(merged.pulls, function(a, b)
            local ta = tonumber(a.ts or a.startedAt) or 0
            local tb = tonumber(b.ts or b.startedAt) or 0
            if ta ~= tb then return ta < tb end
            return tostring(a.date or "") < tostring(b.date or "")
        end)
        return selectedID, merged, sel
    end
    return nil, nil, sel
end

-- Kept so a caller that genuinely wants one difficulty can still ask.
-- Nothing in the UI does today; the diagnostics do.
function NS.SelectedDeathKeyExact()
    local MM = NS.MM
    if not MM or not MM.Hist then return nil, nil, nil end
    local hist = MM.Hist() or {}
    local sel = NS.SelectedEncounter and NS.SelectedEncounter() or nil
    if not sel or sel.kind == "dungeon" then return nil end
    local selectedID = tostring(sel.id or "")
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

local function ProfileIn(ref, key, specID, unknownID)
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
    return nil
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
    -- the pull's own difficulty first (task 9b), when its file has this
    -- spec; with the Mythic benchmark on (task 14), Mythic's first
    local dset = NS.DifficultySet and NS.DifficultySet()
    local bench = NS.BenchMythic(SelectedRaidDifficulty(NS.SelectedEncounter and NS.SelectedEncounter()))
    if dset and not bench then
        local p, k = ProfileIn(dset, key, specID, unknownID)
        if p then return p, k end
    end
    local p, k = ProfileIn(ref, key, specID, unknownID)
    if p then return p, k end
    -- benchmarking, with no Mythic data for this spec: its own difficulty's
    if dset and bench then
        local q, kq = ProfileIn(dset, key, specID, unknownID)
        if q then return q, kq end
    end
    return nil, key or ("unknown:" .. tostring(specID or "?"))
end

-- With the Mythic benchmark on, the pull's own difficulty's profile when
-- it has `field` (cdWindows, defMoments): the cooldown windows and the
-- plan keep that difficulty when its data exists (task 14). Else nil.
function NS.OwnDiffProfile(p, field)
    if type(p) ~= "table" or p.kind == "key" or not NS.BenchMythic(p.difficultyID) then return nil end
    local dset = NS.DifficultySet and NS.DifficultySet()
    if not dset then return nil end
    local key, specID, unknownID
    if NS.ResolveSpecKey then key, specID, unknownID = NS.ResolveSpecKey() else unknownID = true end
    local prof = ProfileIn(dset, key, specID, unknownID)
    local v = type(prof) == "table" and prof[field]
    if type(v) == "table" and next(v) ~= nil then return prof end
    return nil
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
-- Exported so it can be tested directly. The rule below decides
-- whether an entire raid tier scores or reads "not scored", and it was
-- reachable only through HeroProfile with a live client attached -
-- which meant the one branch that matters could not be pinned.
local CastIdentifiedTree
function NS.CastIdentifiedTree(prof, heroName)
    return CastIdentifiedTree(prof, heroName)
end

function CastIdentifiedTree(prof, heroName)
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
    -- IDENTIFIED BY THE ABSENCE OF THE OTHER TREE.
    --
    -- The rate gate below asks your tree to contribute a full cast per
    -- minute before it will believe the reference plays it. That is the
    -- wrong question. Hero talents mostly MODIFY existing spells rather
    -- than adding castable ones, so a hero tree contributes one or two
    -- entries to a cast-rate table and no more - a live client reported
    -- "your tree 0.9/min across 1 spells, other tree 0.0/min across 0",
    -- refused for missing the bar by a tenth.
    --
    -- Meanwhile the strong evidence was being discarded. Not one of the
    -- OTHER tree's seventeen spells appeared anywhere in twenty
    -- cast-rate entries. A field that played the other tree could not
    -- look like that. On raid bosses the field usually converges on one
    -- hero tree, so this is the normal case, not an edge case - and
    -- refusing it is why an entire raid tier read "nothing here is
    -- scored".
    --
    -- Two guards keep this honest. At least one of YOUR spells has to
    -- appear, so a reference showing neither tree stays unidentified
    -- rather than being credited to whoever is asking. And the cpm
    -- table has to be big enough for an absence to mean something -
    -- nothing is missing from a table of three.
    local cpmN = 0
    for _ in pairs(prof.cpm or {}) do cpmN = cpmN + 1 end
    if otherHits == 0 and mineHits > 0 and mineRate > 0 and cpmN >= 8 then
        NS.lastCastIdent = summary
            .. "  - identified: no casts from the other tree at all"
        return {
            mode = "hero", name = heroName,
            -- ABSENCE OF EVIDENCE. "No casts from the other tree at
            -- all" is the weakest of the four routes and the one the
            -- roadmap has flagged as a risk since before it was
            -- written down.
            confidence = "cast",
            samples = prof.samples,
            castSamples = prof.castSamples,
            byExclusion = true,
            why = summary .. " - the other tree is absent entirely",
        }
    end
    if mineRate < 1.0 then
        return reason(summary .. "  - too little of your tree to be sure")
    end
    if otherRate > mineRate * 0.1 then
        return reason(summary .. "  - the other tree is present too")
    end
    NS.lastCastIdent = summary
    return {
        mode = "hero", name = heroName,
        confidence = "cast",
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

-- NO BUCKETS BECAUSE THERE WAS NOTHING TO SPLIT.
--
-- The generator emits hero buckets only when the field is divided. When
-- every sampled build plays one tree it emits none, and says so in
-- heroPopulation: counts taken from each parse's own talent entries
-- against client trait data. That is ground truth, not inference.
--
-- Reading "no buckets" as "could not split" told a Flameshaper that a
-- 25-of-25 Flameshaper reference "mixes Flameshaper with the other tree"
-- and scored nothing. In the 2026-09-14 artifact that was 367 of 680
-- profiles.
--
-- Strict on purpose. Only a population that is ENTIRELY the player's
-- tree qualifies, and only when every sampled build was placed - a parse
-- the trait data could not place is still in the talent histogram and
-- may play either tree. 24 of 25 is still a mix and stays unscored.
-- Returns hero info, or nil to fall through unchanged.
function NS.PopulationIdentifiedTree(prof, sub, heroName)
    local pop = prof and prof.heroPopulation
    if type(pop) ~= "table" or not sub then return nil end
    local total, mine, trees = 0, 0, 0
    for k, n in pairs(pop) do
        n = tonumber(n) or 0
        if n > 0 then
            trees = trees + 1
            total = total + n
            if tostring(k) == tostring(sub) then mine = mine + n end
        end
    end
    if trees ~= 1 or mine ~= total or total <= 0 then return nil end
    local samples = tonumber(prof.samples)
    if samples and total ~= samples then return nil end
    local why = string.format("%d of %d sampled builds play this tree", mine, total)
    if total < (NS.HERO_MIN_SAMPLES or 5) then
        return { mode = "thin", name = heroName, samples = total,
                 confidence = "population", why = why }
    end
    return { mode = "hero", name = heroName, samples = total,
             castSamples = prof.castSamples,
             confidence = "population", why = why }
end

function NS.HeroProfile()
    local prof, key = NS.MyProfile()
    if not prof then return nil, key, nil end
    local heroes = prof.heroes
    local sub, heroName = NS.CurrentHeroTree()
    if type(heroes) ~= "table" or not next(heroes) then
        -- No buckets: old data, a spec with no hero trees, or a field
        -- unanimous on one tree. The population answers the last from
        -- talent data, so it is asked first; the cast table is the
        -- weaker fallback for artifacts that carry no population.
        local popIdent = NS.PopulationIdentifiedTree(prof, sub, heroName)
        if popIdent then return prof, key, popIdent end
        local ident = CastIdentifiedTree(prof, heroName)
        if ident then return prof, key, ident end
        return prof, key, { mode = "unsegmented", name = heroName,
          confidence = "unknown" }
    end
    local mine = NS.HeroEntrySet()
    if not mine then
        local ident = CastIdentifiedTree(prof, heroName)
        if ident then return prof, key, ident end
        return prof, key, { mode = "unsegmented", name = heroName,
          confidence = "unknown" }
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
        -- UNKNOWN IS ITS OWN ANSWER, not an absence.
        --
        -- `identified` counted buckets whose subtree we could name, and
        -- `others` counted buckets that named a DIFFERENT tree. A bucket
        -- that named nothing landed in neither - so a profile with one
        -- Voidweaver bucket and one unidentifiable bucket satisfied
        -- "identified > 0 and others == 0" and was declared entirely
        -- Voidweaver. The unknown bucket's parses were then folded into
        -- a hero-specific comparison on no evidence at all.
        --
        -- The whole-profile shortcut exists for the case where EVERY
        -- bucket is provably your tree. One bucket we cannot read is
        -- exactly the case where that is not established, and this
        -- addon's rule is that it is allowed to say so.
        local unknown = 0
        for _, bucket in ipairs(heroes) do
            local bsub, n, src = BucketSubTree(bucket)
            if bsub then identified = identified + 1 else unknown = unknown + 1 end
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
        -- THE BUCKETS MUST COVER THE SAMPLE to stand for it.
        --
        -- This shortcut was written for split fields: every bucket is
        -- yours, so the whole profile is your tree. A lone bucket from
        -- majority_tree_split (24 Flameshaper, the one Chronowarden
        -- left out) passes every other condition here, and returning
        -- the whole profile would put the outlier straight back in.
        -- When the buckets do not account for every sampled build, the
        -- bucket itself is the reference - handled just below.
        local covered = 0
        for _, bucket in ipairs(heroes) do
            covered = covered + (tonumber(bucket.samples) or 0)
        end
        if identified > 0 and others == 0 and unknown == 0 and mine
           and covered >= (tonumber(prof.samples) or 0) then
            return prof, key, {
                mode = ((prof.samples or 0) < 5) and "thin" or "hero",
                -- Every bucket identified and all of them this tree.
                -- That is build evidence, not a declaration, and not an
                -- argument from absence either.
                confidence = "build",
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
                -- HOW WE KNOW, not just that we know.
                --
                -- Four routes reach a hero-specific comparison and all
                -- four collapsed into mode = "hero", which downstream
                -- reads as permission to score. They are not equally
                -- good: a declared subTree is the generator writing
                -- down what the client reported, while a tree inferred
                -- from cast rates is an argument from absence - and it
                -- is weakest precisely on hero trees that modify
                -- existing spells rather than adding new ones.
                --
                -- Recorded rather than acted on for now. The value is
                -- in the distinction existing at all; what the UI does
                -- with it is a separate decision, and inventing that
                -- decision here would be inventing it twice.
                confidence = (mineSrc == "declared") and "declared"
                    or "build",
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
                confidence = "unknown",
                -- NOT "NO PARSES ON YOUR TREE" WHEN THERE ARE SOME.
                -- A lone majority bucket leaves the minority's parses
                -- out of every bucket, but heroPopulation still counts
                -- them. Carried so the screen can say "1 parse on your
                -- tree - too few to compare" instead of claiming none.
                popMine = (NS.HeroShare and select(1, NS.HeroShare(prof, sub)))
                    or nil,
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
            { mode = "nomatch", name = heroName, samples = 0,
              confidence = "unknown" }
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

-- THE PROFILE THAT CAST DATA IS SCORED AGAINST.
--
-- HeroProfile returns two shapes. When the tree is INFERRED it hands
-- back the bucket itself, with the rule stated above: never silently
-- substitute the spec-wide blend, which contains the other tree. When
-- the client DECLARES the tree - every modern client, so the common
-- case - it returned the blend first and the bucket fourth. BuildDiff
-- reads the fourth value; Execution read the first.
--
-- So an Archon Shadow Priest in The Blinding Vale was scored against
-- both trees at once, and because Void Blast folds into Mind Blast as
-- the same button, the reference Mind Blast rate was 11.11 a minute -
-- the blend's Mind Blast plus Voidweaver's Void Blast - where the
-- Archon field casts 6.04. A player matching the top Archon players
-- was told, at high confidence, that they undercast it by 45%. The
-- self test caught it from the other side: a Voidweaver ability in an
-- Archon player's reference.
--
-- Cast fields come from the bucket and ONLY the bucket. A bucket with
-- no cast logs is refused, not blended: the off-meta tree is exactly
-- the one with the thinnest bucket, and exactly the one a blend
-- misrepresents most. A thin bucket is used at its real size - its
-- castSamples travel into every finding, and the confidence caps
-- already demote a small sample. Being honest about eight logs beats
-- being confident about the wrong fifty.
--
-- Everything that is not cast data (spec, tank buttons, gear, loadout)
-- still reads the base profile, which is why this is an overlay and
-- not the bucket returned bare.
-- DOES THIS CHARACTER HAVE THE ABILITY, IN ANY FORM?
--
-- The self test asked the client about the reference's raw id, before
-- folding it. A proc form of a spell you know - Mind Flay: Insanity,
-- which Surge of Insanity turns Mind Flay into - is not "known" under
-- its own id while the proc is down, so an Archon Shadow Priest was
-- told their reference held a foreign ability that Execution itself
-- already scores as Mind Flay. The product's own identity (NS.Canon)
-- decides here too: known under either id is known.
-- THE ON-USE SPELLS OF THE TRINKETS YOU WEAR (owner, Dec 27): spell id ->
-- true, from the items in slots 13 and 14 (GetItemSpell on each item's
-- link). A trinket's potion-and-cooldown line is said only to a player who
-- wears it. Empty when the game says nothing.
function NS.EquippedOnUseSpells()
    local out = {}
    local fn = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    for _, slot in ipairs({ 13, 14 }) do
        local link = Call(GetInventoryItemLink, "player", slot)
        if link then
            local _, sid = Call(fn, link)
            sid = tonumber(sid)
            if sid then out[sid] = true end
        end
    end
    return out
end

function NS.RefSpellKnown(id)
    id = tonumber(id)
    if not id then return false end
    local function has(x)
        return (Call(IsPlayerSpell, x) or Call(IsSpellKnown, x)) and true or false
    end
    if has(id) then return true end
    -- Pressed on a known button (2026-09-27): Mind Flay: Insanity is not
    -- folded into Mind Flay any more, so "is this a proc form of a spell
    -- I know" is answered by the castability link, not by Canon.
    local via = NS.PressedVia and NS.PressedVia(id)
    if via and has(via) then return true end
    local canon = NS.Canon and NS.Canon(id)
    return (canon and canon ~= id and has(canon)) or false
end

-- HOW MANY OF THE REFERENCE PLAYERS RUN YOUR HERO TREE.
-- One count for every tab: Build's minority note and Execution's
-- refusal read the same numbers, so they cannot disagree. A tree the
-- population does not list counts as zero players, not as unknown -
-- "0 of 425" is the truest thing to say to a player nobody else runs.
-- Returns mine, total, share; nil when there is nothing to count.
NS.HERO_BLEND_MIN_SHARE = 0.8

-- A hero tree's name, from the client. Any tree of the player's class
-- resolves, not only the active one, and in the player's language.
function NS.HeroTreeName(sub)
    if not sub then return nil end
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    if not configID then return nil end
    local si = Call(C_Traits and C_Traits.GetSubTreeInfo, configID, tonumber(sub))
    return (type(si) == "table" and si.name) or nil
end

-- The whole split, for anything that has to SAY it: your count and
-- share, and the tree most of the reference runs. nil when there is
-- no population or no tree of yours to place in it.
function NS.HeroSplit(prof, sub)
    local mine, total, share = NS.HeroShare(prof, sub)
    if not mine then return nil end
    sub = sub or (NS.CurrentHeroTree and NS.CurrentHeroTree())
    -- [1.10.3, planner fix] A TIE IS DECIDED BY A RULE, NOT BY pairs():
    -- the walk order is arbitrary (and seeded per run in Lua 5.4), so a
    -- 25/25 split named "the tree top players run" by chance. On a tie
    -- the player's own tree counts as top (a tie does not support "they
    -- run the other one"); otherwise the lower tree id (harness_herotie).
    local function beats(k, n, bestK, bestN)
        if n ~= bestN then return n > bestN end
        if bestK == nil then return true end
        local kMine, bMine = tostring(k) == tostring(sub), tostring(bestK) == tostring(sub)
        if kMine ~= bMine then return kMine end
        local a, b = tonumber(k), tonumber(bestK)
        if a and b then return a < b end
        return tostring(k) < tostring(bestK)
    end
    local topSub, topN = nil, -1
    for k, n in pairs(prof.heroPopulation) do
        n = tonumber(n) or 0
        if beats(k, n, topSub, topN) then topSub, topN = k, n end
    end
    local _, myName = NS.CurrentHeroTree()
    local out = {
        mine = mine, total = total, share = share,
        mySub = sub, myName = myName or NS.HeroTreeName(sub),
        topSub = topSub, topN = topN,
        topName = NS.HeroTreeName(topSub),
        topIsMine = tostring(topSub) == tostring(sub),
    }
    -- WHAT THE COUNTS CAN HONESTLY SAY. heroPopulation counts the
    -- players SELECTED for the reference, and selection takes up to
    -- HERO_SAMPLE_CAP per tree - so the majority side reads 25 whatever
    -- the real split. Three cases:
    --   the other tree hit the cap, yours did not: yours is at most
    --     mine/total of the top players (an upper bound, "at most");
    --   neither hit the cap: the count is complete (exact);
    --   yours hit the cap too: nothing can be said about popularity.
    -- A future `heroField` (tree counts across the top of the rankings,
    -- which the generator already downloads) replaces all of this with
    -- the real share.
    local field = type(prof.heroField) == "table" and prof.heroField
    if field then
        local fMine, fTotal, fTop, fTopSub = 0, 0, -1, nil
        for k, n in pairs(field) do
            n = tonumber(n) or 0
            fTotal = fTotal + n
            if tostring(k) == tostring(sub) then fMine = fMine + n end
            if beats(k, n, fTopSub, fTop) then fTop, fTopSub = n, k end
        end
        if fTotal > 0 then
            out.pct, out.pctKind = fMine / fTotal, "field"
            out.fieldN = fTotal
            out.topSub, out.topN = fTopSub, fTop
            out.topName = NS.HeroTreeName(fTopSub)
            out.topIsMine = tostring(fTopSub) == tostring(sub)
            return out
        end
    end
    local cap = NS.HeroSampleCap()
    if cap == 0 then
        -- Unstratified selection: the counts ARE the top of the field.
        out.pct, out.pctKind = share, "exact"
    elseif mine >= cap then
        out.pctKind = "unknown"
    elseif topN >= cap and not out.topIsMine then
        out.pct, out.pctKind = share, "atMost"
    else
        out.pct, out.pctKind = share, "exact"
    end
    return out
end
-- How many players per hero tree the generator selected. Read from the
-- data when it says (ReferenceMeta.perTree; 0 = top of the whole field,
-- unstratified). Data that predates the field is inferred as 25: its
-- profiles hold up to 50 players over two trees, which only per-tree
-- selection of 25 produces.
NS.HERO_SAMPLE_CAP_INFERRED = 25
function NS.HeroSampleCap()
    local m = NS.ReferenceMeta
    local v = m and tonumber(m.perTree)
    if v then return v end
    return NS.HERO_SAMPLE_CAP_INFERRED
end

function NS.HeroShare(prof, sub)
    local pop = prof and prof.heroPopulation
    if type(pop) ~= "table" then return nil end
    sub = sub or (NS.CurrentHeroTree and NS.CurrentHeroTree())
    if not sub then return nil end
    local total, mine = 0, 0
    for k, n in pairs(pop) do
        n = tonumber(n) or 0
        total = total + n
        if tostring(k) == tostring(sub) then mine = mine + n end
    end
    if total <= 0 then return nil end
    return mine, total, mine / total
end

-- Every field a hero bucket carries is on one of these two lists
-- (ruling 6.4, harness_castfields). A cast field missing here read the
-- spec-wide blend of both trees: 1.10.1's gap range (AE1), and a tank's
-- mitigation figures.
NS.CAST_FIELDS = {
    cpm = true, cpmDist = true, opener = true, openerAgree = true,
    openerSamples = true, castSamples = true, trans = true,
    overheal = true, runSeconds = true,
    gapDist = true, tank = true, deaths = true, derived = true, phases = true,
    -- a rate fair to compare on this boss, judged over the bucket's own
    -- logs (screenshot fix 7, follow-up 1, Dec 26)
    rateFair = true,
}
-- What BUILD reads from the profile, not the cast view.
NS.BUILD_ONLY_FIELDS = {
    nodes = true, samples = true, sig = true, subTree = true,
    topBuild = true, topBuildSource = true,
}
function NS.CastProfile()
    local prof, key, hero, bucket = NS.HeroProfile()
    if not prof then return nil, key, hero end
    bucket = bucket or (hero and hero.bucket)
    local split = hero and (hero.mode == "hero" or hero.mode == "thin")
    -- AN UNSPLIT REFERENCE CARRIES WHO ITS PLAYERS ARE.
    -- Unsplit data already takes the blended path: figures shown, not
    -- scored (scores.blended). What it did not say is whose figures
    -- they are. heroPopulation does: the split rides along on `hero`
    -- so the banner can name the tree the top players run.
    -- (1.8.9 development first refused Execution here outright, which
    -- removed figures the blended path had already made safe.)
    if hero and hero.mode == "unsegmented" then
        hero.pop = NS.HeroSplit(prof)
    end
    if not (split and bucket and bucket ~= prof) then
        -- No split to honour, or the bucket already IS the profile
        -- (the inferred branch): the whole field is the reference.
        return prof, key, hero
    end
    if type(bucket.cpm) ~= "table" or not next(bucket.cpm) then
        return nil, key, hero, string.format(
            "No %s cast logs for this encounter.@The reference has %s %s"
            .. " players, but none of their logs carry casts. Scoring you"
            .. " against the other hero tree would be scoring a different"
            .. " rotation, so Execution waits for data rather than guess.",
            tostring(hero.name or "hero tree"),
            tostring(bucket.samples or "some"), tostring(hero.name or ""))
    end
    -- A plain shallow copy, not a metatable view: `pairs` works on it,
    -- and it needs no global the gate has not approved. Every cast
    -- field is written from the bucket explicitly, INCLUDING the ones
    -- the bucket lacks - so an absent field reads nil rather than
    -- falling through to the blend's value.
    local view = {}
    for k, v in pairs(prof) do view[k] = v end
    for k in pairs(NS.CAST_FIELDS) do view[k] = bucket[k] end
    return view, key, hero, bucket
end

-- ============================================================
-- /hind verify  -  does WCL's namespace match ours?
-- ============================================================

-- TALENTS THAT CHANGED SINCE THE REFERENCE WAS LOGGED (ruling 004).
-- TalentChanges.lua is generated by talent_changes.py from the two
-- patches' trait files: entries whose talent changed (spell, what it
-- replaces, name, ranks, type). The reference counts picks by entry id and
-- the client names them, so a 12.1 count would sit under a 12.1.5 name.
-- Fails closed: applies unless the reference says its logs ARE from the
-- new patch (ReferenceMeta.logsPatch, emitted by the generator).
function NS.ChangedTalents()
    local tc = NS.TalentChanges
    if type(tc) ~= "table" or type(tc.entries) ~= "table" then return nil end
    -- Per encounter first: the generator writes __logsPatch on each
    -- encounter from its Warcraft Logs partition's own name, and only when
    -- that name is a patch ("12.1.5"; a dungeon season spans both patches
    -- and gets none, so the rule stays on there).
    -- A Heroic pull compared with Heroic players reads the Heroic build's
    -- meta and boss header (NS.ActiveMeta): its logs have their own patch.
    local meta, _, hset = NS.ActiveMeta()
    local lp = meta.logsPatch
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    local by = NS.Reference and NS.Reference.__byEncounter
    local hdr = hset or (sel and by and by[sel.id])
    if type(hdr) == "table" and hdr.__logsPatch ~= nil then lp = hdr.__logsPatch end
    if lp ~= nil and tostring(lp) == tostring(tc.patch) then
        return nil
    end
    return tc.entries
end

-- "2026-09-28" -> "28 Sep": when the reference was built, from its own stamp.
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun",
                 "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
function NS.RefBuiltDate()
    local g = (NS.ActiveMeta()).generated
    local _, m, d = tostring(g or ""):match("^(%d+)%-(%d+)%-(%d+)")
    m, d = tonumber(m), tonumber(d)
    if not (m and d and MONTHS[m]) then return nil end
    return string.format("%d %s", d, MONTHS[m])
end

-- The one sentence for a selected boss the reference does not have
-- (ruling 004): not the spec's fault, and Survival still works.
function NS.NotInReferenceLine()
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    if not (sel and sel.stub) then return nil end
    local built = NS.RefBuiltDate and NS.RefBuiltDate()
    return string.format("This boss isn't in the reference yet%s. Survival still records your pulls.",
        built and (" (built " .. built .. ")") or "")
end

-- reference nodes may be { "123", "456" } or { ["123"] = 9 }
-- Entries in NS.ChangedTalents() are left out: this is the one door every
-- reader of reference talent counts goes through (Build lists, tree %,
-- hero sets).
function NS.RefNodes(prof)
    local out = {}
    local n = prof and prof.nodes
    if type(n) ~= "table" then return out end
    local changed = NS.ChangedTalents()
    for k, v in pairs(n) do
        local raw = (type(k) == "number") and v or k
        local count = (type(k) == "number") and nil or v
        local id = tonumber(tostring(raw):match("^(%d+)"))
        if id and not (changed and changed[id]) then
            out[#out + 1] = { id = id, count = tonumber(count) }
        end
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
-- WHAT THIS REFERENCE IS, IN THE CLIENT.
--
-- 1.8.0 shipped carrying the 1.0 artifact. The checksum verified, the
-- hero contract held, 33 harnesses passed, and every analytical feature
-- added since 1.4.0 was silently dormant: no distributions, no band
-- rule, no fight-determined marks. Finding that needed a Python tool
-- written afterwards. A player could not have known, and neither could
-- the author.
--
-- So the facts go on screen. The important one is not the checksum, it
-- is CAPABILITY: an artifact missing cpmDist is not damaged, it is the
-- state the addon is written to tolerate, and it falls back quietly by
-- design. That is correct in a fight and invisible in a release.
--
-- Counted once and cached. Walking 720 profiles on every draw of a
-- settings tab would be a real cost for a screen nobody opens twice.
-- KEYED TO THE REFERENCE ITSELF, not just "have I run once".
--
-- The first version cached unconditionally and went stale the moment
-- the reference was replaced: it reported the OLD artifact's counts
-- against the new one, which on a screen whose entire job is saying
-- which artifact you have is the worst possible failure. It also made
-- the function untestable - a harness that swaps the reference and
-- asks again got the first answer back, and an assertion that should
-- have failed passed.
--
-- The table identity is the key. A new reference is a new table, so it
-- recomputes; redrawing the tab is not.
local healthCache, healthFor, healthMeta = nil, nil, nil

function NS.DataHealth()
    -- the date, patch and season of the data this pull is compared with:
    -- Heroic's on a Heroic pull with Heroic players (task 9c)
    local meta = NS.ActiveMeta()
    local byEnc = (NS.Reference and NS.Reference.__byEncounter) or {}
    if healthCache and healthFor == byEnc and healthMeta == meta then return healthCache end
    healthFor, healthMeta = byEnc, meta

    local encounters, profiles, segmented, buckets, withDist = 0, 0, 0, 0, 0
    local withLinks = 0
    local specSet, specs = {}, 0   -- [B 1.10.3 fix2] D4: distinct specs, for "Covers"
    for _, enc in pairs(byEnc) do
        if type(enc) == "table" then
            encounters = encounters + 1
            for key, prof in pairs(enc) do
                -- `__name` and friends sit beside the profiles; a
                -- profile is a table with a sample count.
                if type(prof) == "table" and tostring(key):find(":", 1, true)
                    and (prof.samples or prof.appearances) then
                    profiles = profiles + 1
                    local sp = tostring(key):match("^([^:]+:[^:]+)")   -- [B 1.10.3 fix2] D4
                    if sp and not specSet[sp] then specSet[sp] = true; specs = specs + 1 end
                    if type(prof.heroes) == "table" and #prof.heroes > 0 then
                        segmented = segmented + 1
                        buckets = buckets + #prof.heroes
                    end
                    if type(prof.cpmDist) == "table" then
                        withDist = withDist + 1
                    end
                    if type(prof.castLinks) == "table" then
                        withLinks = withLinks + 1
                    end
                end
            end
        end
    end

    local contextual = NS.Reference and NS.Reference.__contextual
    local ctxSpecs = 0
    if type(contextual) == "table" then
        for _ in pairs(contextual) do ctxSpecs = ctxSpecs + 1 end
    end

    -- The totals are the full file's (task 9c): the game loads one class.
    -- Always Mythic's, the data every pull starts from.
    local f = NS.BuildFacts()
    if f then
        encounters, profiles, specs = f.encounters or encounters, f.profiles or profiles, f.specs or specs
        segmented, buckets, withDist = f.segmented or segmented, f.buckets or buckets, f.withDist or withDist
        withLinks, ctxSpecs = f.withLinks or withLinks, f.ctxSpecs or ctxSpecs
    end

    -- The same ladder identify_artifact.py uses, so the screen and the
    -- release tool cannot disagree about the same file.
    local drives = "1.4.x"
    if withDist > 0 then drives = "1.7.1" end
    if withDist > 0 and ctxSpecs > 0 then drives = "1.8.0" end
    -- identify_artifact.py's ladder: castLinks (distinct ids) is 1.9.0.
    if drives == "1.8.0" and withLinks > 0 then drives = "1.9.0" end

    healthCache = {
        season = tostring(meta.season or "?"),
        generated = tostring(meta.generated or "?"),
        ageDays = NS.DataAgeDays and NS.DataAgeDays() or nil,
        patch = tostring(meta.traitBuild or "?"),
        checksum = tostring(meta.sha256 or ""):sub(1, 12),
        encounters = encounters,
        specs = specs,   -- [B 1.10.3 fix2] D4
        profiles = profiles,
        segmented = segmented,
        buckets = buckets,
        withDist = withDist,
        ctxSpecs = ctxSpecs,
        drives = drives,
        version = NS.VERSION or "?",
    }
    return healthCache
end


function NS.DataAgeDays()
    local meta = NS.ActiveMeta()   -- Heroic's on a Heroic pull (task 9c)
    local y, m, d = tostring(meta.generated or ""):match("^(%d+)-(%d+)-(%d+)$")
    if not y then return nil end
    local built = time({ year = tonumber(y), month = tonumber(m),
                         day = tonumber(d), hour = 12 })
    if not built then return nil end
    -- Never below 0. The build is dated at noon, so on the day it was
    -- generated a morning check came out at -1, and every caller had to
    -- remember that; the self test did not, and printed "-1 days old"
    -- on a file made that morning. A file dated ahead of the client
    -- clock is also "today", not negative.
    --
    -- [B 1.10.4] 14.7: CALENDAR days. Flooring the time since noon of the
    -- build date read "1 day old" at 11:16 two dates on (screenshot 01).
    -- Noon of today's local date against noon of the build date, rounded,
    -- is the number of dates between them, and survives a clock change
    -- (23 or 25 hours between two noons still rounds to one day).
    local now = date("*t", time())
    if type(now) ~= "table" or not now.year then return nil end
    local today = time({ year = now.year, month = now.month, day = now.day, hour = 12 })
    if not today then return nil end
    return math.max(0, math.floor((today - built) / 86400 + 0.5))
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
-- ONE FINDING CONTRACT (2.0 P0). Every entry NS.Priorities returns - what
-- every screen reads - goes through here. Required:
--   area    BUILD | EXECUTION | SURVIVAL
--   id      "<AREA>:<what>[:<which>]", stable across pulls: the same
--           finding next pull has the same id (recurring patterns and
--           pull comparison match on it)
--   kind    observed     - a measured fact about you or the reference
--           correlated   - a relationship between two things
--           interpretive - an inference (none today)
--           so "most top players do X" never becomes "X is correct"
--   title, detail, conf, weight
-- Never: score, grade, rating, percentile, rank (UI_PRINCIPLES).
-- A problem is recorded quietly for /hind selftest and the finding is
-- returned as it is: a contract slip must never break the window.
local FINDING_AREAS = { BUILD = true, EXECUTION = true, SURVIVAL = true }
local FINDING_KINDS = { observed = true, correlated = true, interpretive = true }
local FINDING_CONFS = { high = true, medium = true, contextual = true, low = true }
local FINDING_NEVER = { "score", "grade", "rating", "percentile", "rank" }
function NS.FindingProblems(f)
    local p = {}
    if type(f) ~= "table" then return { "not a table" } end
    if not FINDING_AREAS[f.area] then p[#p + 1] = "area " .. tostring(f.area) end
    local prefix = tostring(f.area) .. ":"
    if type(f.id) ~= "string" or f.id:sub(1, #prefix) ~= prefix or #f.id <= #prefix then
        p[#p + 1] = "id " .. tostring(f.id)
    end
    if not FINDING_KINDS[f.kind] then p[#p + 1] = "kind " .. tostring(f.kind) end
    if type(f.title) ~= "string" or f.title == "" then p[#p + 1] = "title" end
    if type(f.detail) ~= "string" then p[#p + 1] = "detail" end
    if not FINDING_CONFS[f.conf] then p[#p + 1] = "conf " .. tostring(f.conf) end
    if type(f.weight) ~= "number" then p[#p + 1] = "weight" end
    for _, k in ipairs(FINDING_NEVER) do
        if f[k] ~= nil then p[#p + 1] = "has " .. k end
    end
    return p
end
function NS.Finding(f)
    local p = NS.FindingProblems(f)
    -- The recorder lives on the MM module's namespace (MM_Core), as
    -- NS.Guarded reaches MM.Guard.
    local rec = NS.MM and NS.MM.RecordError
    if #p > 0 and rec then
        rec("finding", string.format("finding %q: %s",
            tostring(type(f) == "table" and f.title or "?"), table.concat(p, ", ")), true)
    end
    return f
end

-- Was Execution actually compared on this pull? Not for a pull mostly
-- opener, a reference from another fight, a reference that mixes hero
-- trees or cannot be matched to your spellbook, or below max level. One
-- rule for the strip (NS.Areas) and the finding log (recurrence counts).
-- The coverage of your own casts on one pull: cast events seen, and how
-- many the client withheld (secret ids, which are dropped). Plain counts,
-- no share: a pull recorded before 1.9.3 says it has no count.
function NS.WithheldLine(p)
    if type(p) ~= "table" or not p.castEvents then
        return "own casts withheld: not counted on this pull"
    end
    return string.format("own casts withheld: %d of %d cast events",
        p.castWithheld or 0, p.castEvents)
end

-- Spell id -> item id for the items you could use: consumables in your
-- bags plus the tracked defensive items (Healthstone by default). A potion
-- or Healthstone fires UNIT_SPELLCAST_SUCCEEDED under its item's spell,
-- which is not in the spellbook; this is how the recorder tells an item
-- use from a triggered effect. Read once per pull, at its start.
local CONSUMABLE = 0
function NS.ItemSpells()
    local set = {}
    local getSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local function add(itemID, any)
        itemID = tonumber(itemID)
        if not itemID or type(getSpell) ~= "function" then return end
        if not any and type(getInstant) == "function" then
            local ok, _, _, _, _, _, classID = pcall(getInstant, itemID)
            if not ok or classID ~= CONSUMABLE then return end
        end
        local _, sid = Call(getSpell, itemID)
        sid = tonumber(sid)
        if sid and sid > 0 then set[sid] = itemID end
    end
    local mm = MythicMirrorCharDB
    for _, iid in ipairs((mm and mm.defItems) or {}) do add(iid, true) end
    if C_Container and C_Container.GetContainerNumSlots then
        for bag = 0, 5 do
            local n = Call(C_Container.GetContainerNumSlots, bag) or 0
            for slot = 1, n do
                local id = Call(C_Container.GetContainerItemID, bag, slot)
                if id then add(id) end
            end
        end
    end
    return set
end

-- "Your last 10 s" (1.10.0, ruling 003): what you cast before a death.
-- pull: the recorder's pull; death: the survival module's death record
-- (its own clock, t); pullTs: the survival module's pull start (wall).
-- Returns { items = { {t, id, kind}... oldest first }, hidden = n } or
-- nil, reason. Never on a key, never on another pull's data. The window
-- ends at the recorder's own death time (the clock the casts are on).
local LAST_WINDOW = 10
function NS.LastSeconds(pull, death, pullTs)
    if type(pull) ~= "table" or type(death) ~= "table" then return nil, "nodata" end
    if pull.kind ~= "boss" then return nil, "key" end
    if not (pull.castAt and pull.startedAt and pullTs) then return nil, "nodata" end
    if math.abs(pull.startedAt - pullTs) > 3 then return nil, "otherpull" end
    local mt = tonumber(death.t)
    if not mt then return nil, "nodata" end
    -- The recorder's own record of this death: nearest within 2 s.
    local dt, best
    for _, x in ipairs(pull.deathsAt or {}) do
        local d = math.abs(x - mt)
        if d <= 2 and (not best or d < best) then dt, best = x, d end
    end
    if not dt then return nil, "nodata" end
    local from = dt - LAST_WINDOW
    local out = {}
    local defs = {}
    local mm = MythicMirrorCharDB
    for _, sid in ipairs((mm and mm.defensives) or {}) do defs[sid] = true end
    for i, t in ipairs(pull.castAt) do
        if t >= from and t <= dt then
            local id = pull.castID[i]
            out[#out + 1] = { t = t, id = id, kind = defs[id] and "def" or "cast" }
        end
    end
    for i, t in ipairs(pull.itemAt or {}) do
        if t >= from and t <= dt then
            out[#out + 1] = { t = t, id = pull.itemID[i], kind = "item" }
        end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    local hidden = 0
    for _, t in ipairs(pull.withheldAt or {}) do
        if t >= from and t <= dt then hidden = hidden + 1 end
    end
    return { items = out, hidden = hidden, at = dt }
end

-- The row's text: repeats folded ("Living Flame x2"), defensives and
-- items highlighted.
function NS.LastSecondsText(r)
    if not r then return nil end
    -- [B 1.10.4] 14.12a: in words. "Your last 10 s: Echo x2" made the
    -- reader decode a unit and a multiplier.
    if #r.items == 0 then return "You cast nothing in your last 10 seconds." end
    local parts, prev, n = {}, nil, 0
    local function flush()
        if not prev then return end
        local nm = (NS.SpellName and NS.SpellName(prev.id)) or ("Spell " .. tostring(prev.id))
        if n == 2 then nm = nm .. " twice"
        elseif n > 2 then nm = nm .. " " .. n .. " times" end
        -- [B 1.10.3] bright text, not green: no green anywhere (ruling 009)
        if prev.kind ~= "cast" and NS.T then nm = NS.T.hex(NS.T.text, nm) end
        parts[#parts + 1] = nm
    end
    for _, e in ipairs(r.items) do
        if prev and prev.id == e.id then
            n = n + 1
        else
            flush()
            prev, n = e, 1
        end
    end
    flush()
    return "What you cast in your last 10 seconds, oldest first: " .. table.concat(parts, " · ")
end

-- First run: no pull and no encounter history (raid or key). Defensives
-- are NOT part of it: Healthstone is tracked by default (MM InitDB), so a
-- count of defensives and items was never zero and the guide never
-- showed (ruling 001). Never in the demo, which has a pull of its own.
function NS.IsFirstRun()
    if NS.DemoScene then return false end
    local cdb = HindsightCharDB
    if cdb and cdb.lastPull then return false end
    if cdb and type(cdb.pulls) == "table" and next(cdb.pulls) ~= nil then return false end
    local hist = NS.MM and NS.MM.Hist and NS.MM.Hist()
    if hist then
        if type(hist.encounters) == "table" and next(hist.encounters) ~= nil then return false end
        if type(hist.runs) == "table" and next(hist.runs) ~= nil then return false end
    end
    return true
end

function NS.ExecutionCompared(rot)
    if type(rot) ~= "table" then return false end
    -- [A 1.10.3] one rule with the tab and the Overview (Rotation.lua,
    -- NS.ExecutionState): a counted window under 180 s is not compared,
    -- so the pull is logged ex = false (ruling section 3).
    if NS.ExecutionState then return NS.ExecutionState(rot) == "compared" end
    local sc = rot.scores or {}
    if rot.warnShort or rot.warnEncounter or rot.belowMaxLevel
       or sc.identityGap or sc.blended then
        return false
    end
    return true
end

-- [A 1.10.3] THE ONE SOURCE for Execution's group headers, its lead card
-- and the Overview's Execution line (ruling section 2; contract in 10).
-- Returns state ("compared", "notCompared", "noPull"), why, below, above,
-- inside, window (seconds), windowKind ("death" or "pull") and lead
-- { template, text, basis, rowId } or nil. (harness_execlead)
function NS.ExecutionSummary()
    local ok, rot, why = pcall(NS.RotationDiff)
    if not ok then rot, why = nil, nil end
    return NS.ExecutionSummaryOf(rot, why)
end

-- EACH PULL'S FINDINGS, REMEMBERED (2.0 P0 step 2). Logged just after a
-- pull is saved, as finding ids under its encounter, so recurring patterns
-- and pull comparison can see what was found on past pulls:
--   HindsightCharDB.findingLog[<encounterID>] =
--     { titles = { [id] = title }, pulls = { { t = savedAt, ids = {...} } } }
-- Only when that encounter is on screen - those are the findings Hindsight
-- shows for the pull (the window follows the fight it is in). Never in
-- the demo; never a secret value. The last FINDING_LOG_PULLS pulls an
-- encounter, kept exactly as long as the encounter's pull is.
-- Returns the encounter's log, or nil and why not. (harness_findinglog)
local FINDING_LOG_PULLS = 20
-- WHICH GAP RULE A LOGGED PULL WAS COUNTED UNDER (ruling 007, H1).
-- 1.10.0 counted every empower hold as a gap in game (seven of the
-- owner's Preservation pulls replayed against their combat logs: 1.06
-- to 2.31 times the time 1.10.1 counts). Entries logged from 1.10.1 on
-- carry `gr`; an Evoker entry without it may hold a Downtime finding
-- the old rule raised, so it is not counted for findings that read the
-- gap counter. Bump this when the gap rule changes again.
NS.GAP_RULE = 2
local GAP_READING = { ["EXECUTION:downtime"] = true }
local function IsSecret(v) return issecretvalue and v ~= nil and issecretvalue(v) end
function NS.LogFindings(p)
    if NS.DemoScene then return nil, "demo" end
    if not (HindsightCharDB and type(p) == "table" and p.encounterID and p.savedAt) then
        return nil, "no saved pull"
    end
    local key = tostring(p.encounterID)
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    if not sel or tostring(sel.id) ~= key then return nil, "another encounter is on screen" end
    local ok, list = pcall(NS.Priorities)
    if not ok or type(list) ~= "table" then return nil, "findings unavailable" end
    local logAll = HindsightCharDB.findingLog or {}
    HindsightCharDB.findingLog = logAll
    local e = logAll[key] or { titles = {}, pulls = {} }
    logAll[key] = e
    local ids = {}
    for _, f in ipairs(list) do
        local id, title = f.id, f.title
        if type(id) == "string" and not IsSecret(id) then
            ids[#ids + 1] = id
            if type(title) == "string" and not IsSecret(title) then e.titles[id] = title end
        end
    end
    local okR, rot = pcall(NS.RotationDiff)
    local ex = NS.ExecutionCompared(okR and rot or nil)
    -- every ability below its range this pull, not only the one shown
    -- (AE8): what "on k of n" counts. The display is unchanged.
    local short = {}
    for _, r in ipairs((okR and type(rot) == "table" and rot.rates) or {}) do
        if NS.RateShort(r) then short[#short + 1] = "EXECUTION:rate:" .. tostring(r.id or r.name) end
    end
    local last = e.pulls[#e.pulls]
    if last and last.t == p.savedAt then
        last.ids, last.ex, last.gr, last.short = ids, ex, NS.GAP_RULE, short
    else
        e.pulls[#e.pulls + 1] = { t = p.savedAt, ids = ids, ex = ex, gr = NS.GAP_RULE, short = short }
    end
    while #e.pulls > FINDING_LOG_PULLS do table.remove(e.pulls, 1) end
    -- titles only for ids still in the log
    local used = {}
    for _, pl in ipairs(e.pulls) do for _, id in ipairs(pl.ids) do used[id] = true end end
    for id in pairs(e.titles) do if not used[id] then e.titles[id] = nil end end
    -- kept as long as the encounter's pull (HindsightCharDB.pulls is bounded)
    local kept = HindsightCharDB.pulls or {}
    for k in pairs(logAll) do
        if not kept[k] then logAll[k] = nil end
    end
    return e
end

-- HOW OFTEN AN EXECUTION FINDING HAS COME UP (2.0 P1), from the finding log.
-- Execution only: Build findings are your setup, Survival has its own
-- cross-pull death patterns. Counts only pulls Execution was compared on
-- (ex == true; an old entry without it is left out, not guessed), the pull
-- on screen plus up to 19 before it, and only from 3 compared pulls.
-- Returns seen, total - or nil. (harness_recurrence)
local RECUR_MIN, RECUR_MAX = 3, 20
function NS.Recurrence(f)
    if NS.DemoScene or type(f) ~= "table" then return nil end
    if f.area ~= "EXECUTION" or f.limit or type(f.id) ~= "string" then return nil end
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    local pull = NS.SelectedPull and NS.SelectedPull()
    local e = sel and HindsightCharDB and HindsightCharDB.findingLog
        and HindsightCharDB.findingLog[tostring(sel.id)]
    if not (e and pull and pull.savedAt) then return nil end
    -- An Evoker's entries from before the 1.10.1 gap rule are left out
    -- for findings that read the gap counter, from the count and the
    -- total alike: "on k of n" is then over pulls counted one way.
    local spec = type(pull.specKey) == "string" and pull.specKey or ""
    local evoker = spec:match("^Evoker:") ~= nil
    if spec == "" and UnitClass then
        local okC, _, token = pcall(UnitClass, "player")
        evoker = okC and token == "EVOKER"
    end
    local oldRule = evoker and GAP_READING[f.id]
    local prior = {}
    for _, pl in ipairs(e.pulls or {}) do
        if pl.ex == true and (pl.t or 0) < pull.savedAt
            and not (oldRule and (tonumber(pl.gr) or 0) < NS.GAP_RULE) then
            prior[#prior + 1] = pl
        end
    end
    local seen, total = 1, 1          -- the pull on screen shows it
    -- a rate finding counts every pull it was short on (AE8), from the
    -- entry's short list when it has one (logged from 1.10.2)
    local isRate = f.id:find("^EXECUTION:rate:") ~= nil
    for i = #prior, math.max(1, #prior - (RECUR_MAX - 2)), -1 do
        total = total + 1
        local list = (isRate and type(prior[i].short) == "table") and prior[i].short or prior[i].ids or {}
        for _, id in ipairs(list) do
            if id == f.id then seen = seen + 1 break end
        end
    end
    if total < RECUR_MIN then return nil end
    return seen, total
end
function NS.RecurText(f)
    local seen, total = NS.Recurrence(f)
    if not seen then return nil end
    if seen == 1 then return string.format("first time in your last %d pulls", total) end
    return string.format("on %d of your last %d pulls", seen, total)
end

-- For /hind debug: what the finding log holds for the encounter on screen.
function NS.FindingLogLine()
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    local e = sel and HindsightCharDB and HindsightCharDB.findingLog
        and HindsightCharDB.findingLog[tostring(sel.id)]
    if not e or #e.pulls == 0 then
        return "finding log: nothing logged for this encounter yet"
    end
    local last = e.pulls[#e.pulls]
    return string.format("finding log: %d pull%s here; last pull: %s", #e.pulls,
        #e.pulls == 1 and "" or "s",
        #last.ids > 0 and table.concat(last.ids, ", ") or "no findings")
end

-- A rate row short of top players (one rule for the finding and the log):
-- a per-fight row a whole use below their range, a per-minute row 1 a
-- minute under their median.
function NS.RateShort(r)
    if type(r) ~= "table" or not ((tonumber(r.theirs) or 0) > 0) then return false end
    return (r.perFight and r.band == "below") or (not r.perFight and (tonumber(r.delta) or 0) < -1) or false
end

-- [B 1.10.3] The hero-tree sentence (1.10.2's, unchanged), for the
-- finding below and for Build's lead template B3. Returns head, sp or nil.
function NS.HeroTreeHead()
    local okP, prof = pcall(NS.MyProfile)
    local sp = okP and prof and NS.HeroSplit and NS.HeroSplit(prof)
    if sp and sp.total >= 5 and not sp.topIsMine and sp.topName
       and sp.pctKind ~= "unknown" and sp.mine < sp.topN then
        local pct = math.floor((sp.pct or 0) * 100 + 0.5)
        local mineName = tostring(sp.myName or "your hero tree")
        local head
        if sp.mine == 0 then
            head = string.format(
                "None of the top players sampled here run %s; all %d run %s.",
                mineName, sp.topN, sp.topName)
        elseif sp.pctKind == "atMost" then
            head = string.format(
                "At most %d%% of top players here run %s: %d found,"
                .. " while %s filled all %d places.",
                pct, mineName, sp.mine, sp.topName, sp.topN)
        elseif sp.pctKind == "field" then
            head = string.format(
                "%d%% of the top %d players here run %s; most run %s.",
                pct, sp.fieldN, mineName, sp.topName)
        else
            head = string.format(
                "%d%% of top players here run %s (%d of %d); the rest run %s.",
                pct, mineName, sp.mine, sp.total, sp.topName)
        end
        return head, sp
    end
    return nil
end

-- [B 1.10.3] B6: BUILD'S LEAD, from ruling 009's closed templates B1 to
-- B6 (section 1.3), word for word. One source for the Build tab's card,
-- the Overview's lead and /hind debug. Returns
-- { template, text, rows = { { name, icon, spellID, k, n, text } }, n }
-- or nil when there is nothing to compare (no reference, no talents).
NS.BUILD_LEAD_ROWS = 5
function NS.BuildLeadOf(diff, heroHead)
    if type(diff) ~= "table" then return nil end
    local N = tonumber(diff.samples) or 0
    local L = { rows = {}, n = N }
    if diff.tooFew then
        L.template, L.text = "B6", string.format("Too few players to say (%d).", N)
        return L
    end
    local miss = diff.missing or {}
    for i, m in ipairs(miss) do
        L.rows[i] = { name = m.name, icon = m.icon, spellID = m.spellID,
            k = m.count or 0, n = N,
            text = string.format("%d of %d players take it", m.count or 0, N) }
    end
    if #miss >= 2 then
        L.template = "B1"
        -- [B 1.10.4] 14.11: say what "most" means; the split list's
        -- 19 of 25 is "most" too, and is not what this counts.
        L.text = string.format("You're missing %d talents that at least 8 in 10 top players take.", #miss)
    elseif #miss == 1 then
        L.template = "B2"
        L.text = string.format("%s: %d of %d top players take it, and you don't.",
            tostring(miss[1].name), miss[1].count or 0, N)
    elseif heroHead then
        L.template, L.text = "B3", heroHead
    else
        local none, few = 0, 0
        for _, x in ipairs(diff.extra or {}) do
            if (tonumber(x.count) or 0) == 0 then none = none + 1 else few = few + 1 end
        end
        if none > 0 then
            -- "1 talent you take": the template's own words, in the singular
            L.template = "B4"
            L.text = string.format("%d talent%s you take that none of the %d top players take.",
                none, none == 1 and "" or "s", N)
        elseif few > 0 then
            -- [R2 1.10.3, ruling 12.2(c)] B4b: diff.extra holds talents
            -- fewer than half of top players take; B4 counts only those none take
            L.template = "B4b"
            L.text = string.format("%d talent%s you take that fewer than half of the %d top players take.",
                few, few == 1 and "" or "s", N)
        else
            -- [R2 1.10.3, ruling 12.2(c)] B5 states both rules the tab uses
            L.template = "B5"
            L.text = string.format("No talent you don't take that 8 in 10 of the %d top players take,"
                .. " and none you take that fewer than half of them take.", N)
        end
    end
    return L
end
function NS.BuildLead()
    local ok, diff = pcall(NS.BuildDiff)
    if not ok or type(diff) ~= "table" then return nil end
    local okH, head = pcall(NS.HeroTreeHead)
    return NS.BuildLeadOf(diff, okH and head or nil)
end

function NS.Priorities()
    local out = {}

    -- THE HERO TREE THE TOP PLAYERS RUN.
    -- The first coaching point for a player on a tree the top players
    -- avoid is the tree itself, and it can be acted on before a pull.
    -- It needs no pull and no talent diff: only the reference and the
    -- player's tree, so it stands on its own ahead of both.
    -- No finding when the counts cannot say which tree is more common
    -- (both sides at the selection cap), when the player is on the
    -- common tree, or when there are too few players to mean anything.
    do
        -- [B 1.10.3] the sentence is NS.HeroTreeHead's, so Build's lead
        -- (template B3) quotes it word for word.
        local head, sp = NS.HeroTreeHead()
        if head then
            local conf = "medium"
            if sp.total < 10 then conf = "low"
            elseif sp.mine == 0 or (sp.pct or 1) <= 0.2 then conf = "high" end
            out[#out + 1] = {
                area = "BUILD", conf = conf, heroTree = true,
                id = "BUILD:herotree", kind = "observed",
                title = string.format("Top players here run %s", sp.topName),
                detail = head,
                -- Nothing about where to look: on a split encounter
                -- Build compares you with YOUR tree's players, so a
                -- "Build shows what they take" would be false there.
                action = "Worth weighing before your next pull.",
                agree = sp.topN, samples = sp.total, agreeWord = "run it",
                weight = 95,
            }
        end
    end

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
                    id = "BUILD:take:" .. tostring(m.spellID or m.name), kind = "observed",
                    title = m.name, missing = true,
                    -- Its own evidence, drawable: the Overview's fix card
                    -- shows talents as chips, never by parsing text.
                    talents = { { name = m.name, icon = m.icon, count = k, of = n } },
                    detail = (k >= n)
                        and string.format("All %d reference players take this.", n)
                        or string.format("%d of %d reference players take this.",
                            k, n),
                    -- NOT "below". These findings render on the
                    -- Overview as well as on Build, and on Overview
                    -- what is below them is Tonight and What Changed -
                    -- no build anywhere on the screen. A caption that
                    -- points at a place is only true on the tab it was
                    -- written for; this one says what to do and lets
                    -- the reader find the tab.
                    action = "Add it, or copy the reference build.",
                    icon = m.icon, spellID = m.spellID,
                    agree = m.count, samples = diff.samples,
                    agreeWord = "take it",   -- as Build says it, never "agree"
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
            -- CONFIDENCE FROM AGREEMENT (2026-09-28). This was
            -- `#strong >= 3 and "high" or "medium"`: 2 talents read MEDIUM
            -- and 4 read HIGH on identical evidence (0 of 27, 0 of 43).
            -- The players who skip them are the evidence, on the same 80%
            -- consensus rule as "talents every player takes"; strong
            -- extras are at most 20% taken, so this is monotone with it.
            local n = diff.samples or 0
            local skip = math.max(0, n - maxTaken)
            out[#out + 1] = {
                area = "BUILD", id = "BUILD:skip", kind = "observed",
                conf = (n > 0 and skip / n >= 0.8) and "high" or "medium",
                type = "BEHAVIOR",
                title = string.format((maxTaken == 0)
                    and "%d talents no reference player takes"
                    or "%d talents few reference players take", #strong),
                -- Plain when it is none: "At most 0 of 43 parses take any
                -- one of them" was a long way to say nobody does.
                detail = (maxTaken == 0)
                    and string.format("%s.  No reference player takes any of them.",
                        shown)
                    or string.format("%s.  At most %d of %d take any one of them.",
                        shown, maxTaken, diff.samples or 0),
                action = "Most top players skip these " .. #strong
                    .. " points. Worth checking what they buy you.",
                icon = strong[1].icon, spellID = strong[1].spellID,
                -- The players SKIPPING them, so the evidence reads the way
                -- the finding points: "27 of 27 skip them", never "HIGH ·
                -- 0 of 27 take any" (high confidence in zero). `skip` is
                -- a lower bound: at least that many skip every one.
                agree = skip, samples = diff.samples,
                talents = (function()
                    local t = {}
                    for _, x in ipairs(strong) do
                        t[#t + 1] = { name = x.name, icon = x.icon,
                            count = math.max(0, n - (x.count or 0)), of = n,
                            word = "skip" }
                    end
                    return t
                end)(),
                -- "0 of 15 AGREE" said the opposite of the truth.
                --
                -- `agree` on every other finding counts parses backing
                -- the finding, and Overview renders it with the word
                -- "agree". Here it counts parses TAKING the talents -
                -- the evidence runs the other way, so 0 is the
                -- strongest possible result and the row rendered
                -- "HIGH  ·  0 of 15 agree", which reads as a finding
                -- nobody supports. All fifteen support it; that is
                -- what taking none of them means.
                -- Short: this renders in the EVIDENCE column, and
                -- "0 of 15 take any of them" is a sentence, not a cell.
                -- The detail line beneath spells it out in full.
                agreeWord = "skip them",
                weight = 80,
            }
        end
        if diff.missing and #diff.missing > 0 and #out == 0 then
            local m = diff.missing[1]
            out[#out + 1] = {
                area = "BUILD", conf = "medium", title = m.name,
                id = "BUILD:take:" .. tostring(m.spellID or m.name), kind = "observed",
                missing = true,
                detail = string.format("%d of %d reference players take this.",
                    m.count or 0, diff.samples or 0),
                action = "Worth trying if it fits your kit.",
                icon = m.icon, spellID = m.spellID,
                agree = m.count, samples = diff.samples,
                agreeWord = "take it",
                weight = 60,
            }
        end
    end

    local okR, rot = pcall(NS.RotationDiff)
    if okR and rot then
        -- undercasting is a real signal; casting more is usually targets
        -- [A 1.10.3] no Execution finding from a counted window under
        -- 180 s (ruling section 3): the comparison is the one the addon
        -- already calls unfair. (harness_shortwindow)
        for _, r in ipairs((not rot.shortWindow) and rot.rates or {}) do
            -- A per-fight row (rule 2) is a finding once it is a whole use
            -- below the field's range. A per-minute shortfall of 1.0/min
            -- can never happen to a twice-a-fight cooldown, so under the
            -- old test these abilities could never be coached at all.
            if NS.RateShort(r) then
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
                local action = r.perFight
                    and "There is room for at least one more use in a fight this long."
                    or "Top players use it more often; a place for it in your casting may help."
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
                    id = "EXECUTION:rate:" .. tostring(r.id or r.name), kind = "observed",
                    type = "BEHAVIOR",
                    -- The distribution travels WITH the finding, not
                    -- only inside its sentence. A reader who wants to
                    -- know why this is a finding should be able to see
                    -- the population it was judged against, and prose
                    -- the UI would have to re-parse is not that.
                    p10 = r.p10, p50 = r.p50, p90 = r.p90,
                    band = r.band, refN = r.n, spellID = r.id,
                    limit = limit, limitWhy = limitWhy,
                    -- WHERE IN THE FIELD, in the finding's own words.
                    --
                    -- "3.4 per minute against their 4.8" asks the
                    -- reader to guess whether that gap is large. The
                    -- reference now carries the field's spread, so the
                    -- finding can say where the player sits in a
                    -- population instead - which is the claim they can
                    -- check, and the reason the percentiles were
                    -- emitted.
                    --
                    -- This is where the interpretation belongs. The
                    -- cast table's job is the numbers and their shape
                    -- at a glance; a sentence there competed with the
                    -- bar it was drawn over.
                    detail = r.perFight and string.format(
                            "You used it %d %s. In a fight this long the"
                            .. " reference players use it %.1f to %.1f times.",
                            r.mineUses, r.mineUses == 1 and "time" or "times",
                            r.loUses, r.hiUses)
                        or (r.p10 and r.p90 and r.band
                        and r.band ~= "within")
                        and string.format(
                            -- "the reference players run", not "the
                            -- reference field runs". Same reason: the
                            -- sentence already says "nine in ten of
                            -- them", so THEM should have been named.
                            "%.1f per minute. The reference players run"
                            .. " %.1f to %.1f, so you are %s nine in ten"
                            .. " of them.",
                            r.mine, r.p10, r.p90,
                            r.band == "below" and "below" or "above")
                        or string.format(
                            "%.1f per minute against their %.1f.",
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
                    mine = r.perFight and r.mineUses or r.mine,
                    theirs = r.perFight and r.theirUses or r.theirs,
                    unit = r.perFight and "uses" or "/ min",
                    action = action,
                    samples = rot.samples,
                    weight = 50 + pct,
                }
                break
            end
        end
        -- NO DOWNTIME FINDING FROM A SCORE (AE10, 1.10.2). It was raised
        -- when 0.65 x density + 0.35 x (100 - 6 x gaps a minute) fell
        -- under 60: a hidden score (house rule 1). A finding needs top
        -- players' own range: X1's, whose finding sentence waits for its
        -- toggle (ruling 7.2), or a casts-a-minute range the reference
        -- does not carry yet. The CASTING card keeps the measurement.
        -- (harness_downtime)
        for _, fu in ipairs((not rot.shortWindow) and rot.follows or {}) do  -- [A 1.10.3]
            out[#out + 1] = {
                area = "EXECUTION", conf = "low",
                -- a relationship between two casts, not a fact about one
                id = "EXECUTION:follow:" .. tostring(fu.aID or fu.aName) .. ">"
                    .. tostring(fu.bID or fu.bName), kind = "correlated",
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
        -- The merged history, not the key: the merge spans difficulty
        -- buckets and so is stored under no single key.
        local key, hist2 = nil, nil
        if NS.SelectedDeathKey then key, hist2 = NS.SelectedDeathKey() end
        hist2 = NS.RecentRec(hist2)        -- tonight's pulls, or the last 20 (owner, Dec 22)
        if key then
            do
                local ok, s = pcall(MM.BuildEncounterSummary, hist2 or key)
                if ok and s and s.clusters and s.clusters[1] then
                    local c = s.clusters[1]
                    local conf = (c.verdict == "AVOIDABLE") and "high"
                        or (c.verdict == "TELEGRAPHED - TOOLS READY") and "medium" or "low"
                    out[#out + 1] = {
                        area = "SURVIVAL", conf = conf,
                        id = "SURVIVAL:cause:" .. tostring(c.causeID or c.cause or "?"),
                        kind = "observed",
                        title = tostring(c.cause or "?"),
                        -- c.n is now the total for this cause across the
                        -- whole encounter (clusters merge by cause), so
                        -- this is the honest number rather than the size
                        -- of the largest time cluster.
                        -- With its denominator (PX16): out of how many pulls.
                        detail = "Killed you " .. NS.Plural(c.n or 0, "time")
                            -- [B 1.10.3 fix2] D3: names the difficulty it counts
                            .. (s.pulls and (" in " .. NS.ScopedPulls(s.pulls, hist2) .. NS.ScopeSuffix(hist2)) or "") .. ".",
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
                id = "EXECUTION:not-compared", kind = "observed",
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

    -- A PATTERN IS SURER THAN A ONE-OFF (2.0 P1). From the finding log:
    -- an Execution gap on at least 60% of 5+ compared pulls goes medium to
    -- high; the first time in 5+ compared pulls goes high to medium. Never
    -- past a thin-reference cap, never a low or not-comparable finding
    -- (NS.Recurrence also returns nothing in the demo). (harness_rank)
    for _, p in ipairs(out) do
        if not p.capped and not p.limit and (p.conf == "medium" or p.conf == "high") then
            local seen, total = NS.Recurrence(p)
            if seen and total >= 5 then
                if p.conf == "medium" and seen >= 0.6 * total then
                    p.conf = "high"
                elseif p.conf == "high" and seen == 1 then
                    p.conf = "medium"
                end
            end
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
    -- MOSTLY, not only unanimously.
    --
    -- The rule was `agree >= samples`, so a field where four talents
    -- ran 15, 14, 14 and 13 of 15 grouped none of them: four rows, each
    -- reading "N of 15 sampled parses take this", filling the whole
    -- findings list and pushing execution and survival off it. One
    -- talent short of unanimous is the same advice.
    --
    -- A clear majority is the bar, and never fewer than three parses,
    -- so a thin sample cannot manufacture a group. The distinction
    -- between 15 of 15 and 13 of 15 is not lost - it moves to the
    -- detail line as a range, and the BUILD tab lists every one exactly.
    local unanimous, rest = {}, {}
    for _, p in ipairs(out) do
        -- Only MISSING-talent findings. The "talents the reference does
        -- not take" finding also carries `agree` (the most players who
        -- took any of them); it stayed out only because that number is
        -- small by construction. Grouping it here would title a talent
        -- the field avoids as one "the field takes".
        if p.area == "BUILD" and p.missing and p.agree and p.samples
           and p.samples >= 5
           and p.agree >= math.max(3, p.samples * 0.6) then
            unanimous[#unanimous + 1] = p
        else
            rest[#rest + 1] = p
        end
    end
    -- TWO IS ALREADY A REPETITION.
    --
    -- This grouped at three, so exactly two consensus talents stayed
    -- as two rows, one under the other, each reading "All 26 reference
    -- players take this." Both true, and still one finding printed
    -- twice - the thing this block exists to prevent, at the size it
    -- is most often met. The talents the field does NOT take already
    -- group at two (`#strong >= 2` above); one threshold for both
    -- directions, so the two halves of the build diff read alike.
    if #unanimous >= 2 then
        -- THREE NAMES, not four. Four talent names plus "and N more"
        -- plus a range is a sentence that wraps to two lines in a
        -- column 400px wide, and the row above it is already two lines
        -- deep. The Build tab lists all of them exactly.
        local names = {}
        for i = 1, math.min(3, #unanimous) do names[i] = unanimous[i].title end
        local more = #unanimous - #names
        -- The weakest member sets the group's confidence and the range
        -- states the spread, so grouping never rounds a 13 up to a 15.
        local lo, hi, worst = math.huge, 0, "high"
        for _, u in ipairs(unanimous) do
            lo = math.min(lo, u.agree)
            hi = math.max(hi, u.agree)
            if u.conf == "medium" and worst == "high" then worst = "medium" end
            if u.conf == "low" or u.conf == "contextual" then worst = u.conf end
        end
        local tl = {}
        for _, u in ipairs(unanimous) do
            tl[#tl + 1] = { name = u.title, icon = u.icon, count = u.agree,
                            of = u.samples }
        end
        table.insert(rest, 1, {
            area = "BUILD", conf = worst,
            id = "BUILD:take-group", kind = "observed",
            agree = lo, samples = unanimous[1].samples,
            -- [B 1.10.3] fix 1: "20 of 25 take each one" printed the
            -- least-taken count as if every talent had it. Each talent's
            -- row carries its own count; the one group figure is a floor.
            evidence = string.format("at least %d of %d players take each",
                lo, unanimous[1].samples),
            icon = unanimous[1].icon,
            talents = tl,
            title = (lo >= unanimous[1].samples)
                and string.format("%d talents every reference player takes",
                    #unanimous)
                -- [B 1.10.4] 14.11: "most" said what it counts
                or string.format("%d talents 8 in 10 or more of the %d top players take",
                    #unanimous, unanimous[1].samples or 0),
            -- The names, and nothing else. The span - "13 to 15 of 15
            -- take each" - was appended here when the evidence had
            -- nowhere else to go; the EVIDENCE column states it now, so
            -- keeping it made the row assert its own numbers twice and
            -- cost a wrapped line in the one panel that has to stay
            -- scannable. `agreeWord` carries the span's shape into the
            -- column when the range is wide, so nothing is lost.
            detail = table.concat(names, ", ")
                .. (more > 0 and string.format(" and %d more", more) or ""),
            -- No agreeWord: the cell already renders "N of M", so
            -- anything carrying its own "of M" here comes out as
            -- "13 of 15 to 15 of 15 take each". The default "agree" is
            -- both accurate for this finding and short enough to fit
            -- the column, and `agree` is set to `lo` - the conservative
            -- end of the range - so the number never overstates.
            action = "Copy the reference build, or add them one at a time.",
            weight = 120,
        })
        out = rest
    end
    -- Every finding, however it was made, meets the contract (NS.Finding).
    for _, f in ipairs(out) do NS.Finding(f) end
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

-- WHAT MAY LEAD A CARD (v2 1.8). A low-confidence correlation ("B after
-- A", a pooled share) never leads the Overview: it stays on its tab.
function NS.CanLead(f)
    return type(f) == "table"
        and not (f.kind == "correlated" and (f.conf == "low" or f.conf == "sparse"))
end

-- WHAT A TAB LISTS TO REVIEW (PX3): its lead block (WHAT TO CHANGE) and
-- the strip's "N to review" read this one list, so they cannot disagree.
-- Low-confidence findings stay on the tab, outside the list.
NS.REVIEW_MAX = 3
function NS.ReviewFindings(area, pri)
    local out = {}
    for _, f in ipairs(pri or (NS.Priorities and NS.Priorities()) or {}) do
        if f.area == area and f.conf ~= "low" and f.conf ~= "sparse"
           and NS.CanLead(f) and #out < NS.REVIEW_MAX then
            out[#out + 1] = f
        end
    end
    return out
end

-- What an area holds below review level, in a few words for its summary.
local function LowNote(pri, area)
    local patterns, leads = 0, 0
    for _, f in ipairs(pri or {}) do
        if f.area == area and (f.conf == "low" or f.conf == "sparse") then
            if f.kind == "correlated" then patterns = patterns + 1 else leads = leads + 1 end
        end
    end
    local parts = {}
    if patterns > 0 then
        parts[#parts + 1] = NS.Plural(patterns, "sequence pattern") .. " on the tab, low confidence"
    end
    if leads > 0 then
        parts[#parts + 1] = NS.Plural(leads, "low-confidence lead") .. " on the tab"
    end
    if #parts == 0 then return nil end
    return table.concat(parts, "; ")
end

-- [B 1.10.3] B5 (ruling 009, section 2 and section 8 row 12): THE THREE
-- AREAS, each read from its tab's own source, so the Overview never
-- re-counts. "N to review", "nothing to review" and "in line" are
-- retired. Each area: line, sub, tab; the older fields (count, detail,
-- label, kind, population, samples) carry the same words for callers
-- that still read them.
--   build      NS.BuildLeadOf: "{m} talents most top players take that
--              you don't", names and "{e} you take that none of the {N} do"
--   execution  NS.ExecutionSummary (A): "{b} below top players' range,
--              {c} above" / "All {n} compared abilities inside top
--              players' range" / "Not compared on this pull" + the reason
--   survival   "{d} deaths in {n} pulls on this boss", the most frequent
--              cause under it
local function NameList(list, max)
    local nm = {}
    for i = 1, math.min(max, #list) do nm[i] = tostring(list[i].name) end
    local more = #list - #nm
    if more > 0 then return table.concat(nm, ", ") .. string.format(" and %d more", more) end
    if #nm <= 1 then return nm[1] or "" end
    return table.concat(nm, ", ", 1, #nm - 1) .. " and " .. nm[#nm]
end
local function Area(tab, line, sub, extra)
    local a = { tab = tab, line = line, sub = sub,
                count = line, detail = sub, label = "", kind = "info" }
    for k, v in pairs(extra or {}) do a[k] = v end
    return a
end
function NS.Areas()
    local out = {}
    -- Build
    local okB, diff = pcall(NS.BuildDiff)
    if okB and type(diff) == "table" then
        local okH, head = pcall(NS.HeroTreeHead)
        local L = NS.BuildLeadOf(diff, okH and head or nil)
        local N = tonumber(diff.samples) or 0
        local miss = diff.missing or {}
        local none = {}
        for _, x in ipairs(diff.extra or {}) do
            if (tonumber(x.count) or 0) == 0 then none[#none + 1] = x end
        end
        local line, sub
        if L and (L.template == "B1" or L.template == "B2") then
            -- [B 1.10.4] 14.11: the Build lead without its full stop, for
            -- every template; the separate "{n} talents most top players
            -- take that you don't" is retired. The sub line is unchanged.
            line = (L.text:gsub("%.$", ""))
            sub = NameList(miss, 3)
            if #none > 0 then
                sub = sub .. string.format(" \194\183 %d you take that none of the %d do", #none, N)
            end
        elseif L then
            line = (L.text:gsub("%.$", ""))
            if L.template == "B3" and #none > 0 then
                sub = string.format("%d you take that none of the %d do", #none, N)
            end
        end
        if line then
            out.build = Area("BUILD", line, sub, { template = L.template,
                population = NS.Plural(N, "player"), samples = N })
        end
    end
    -- A boss newer than the reference: say so, never "in line"
    local stub = NS.NotInReferenceLine and NS.NotInReferenceLine()
    if not out.build and stub then
        out.build = Area("BUILD", "This boss isn't in the reference yet", nil)
    end
    -- Execution: A's one source
    local okE, ex = pcall(NS.ExecutionSummary)
    if okE and type(ex) == "table" then
        local line, sub
        if ex.state == "compared" then
            local b, c = tonumber(ex.below) or 0, tonumber(ex.above) or 0
            if b + c > 0 then
                line = string.format("%d below top players' range, %d above", b, c)
            else
                line = string.format("All %d compared abilities inside top players' range",
                    tonumber(ex.compared) or tonumber(ex.inside) or 0)
            end
            -- the whole basis line: what was counted, and against whom
            -- (rule 3: a figure names what it is compared with)
            sub = ex.basis or (ex.lead and ex.lead.basis) or ""
        elseif ex.state == "notCompared" then
            line, sub = "Not compared on this pull", ex.why
            -- Rotation messages use "@" as a line break; this is one line
            if type(sub) == "string" then sub = sub:gsub("@", " ") end
        else
            line = (type(ex.why) == "string" and ex.why ~= "") and ex.why or "No pull recorded yet."
            -- "@" breaks a Rotation message (the Execution tab splits on
            -- it): the first part is the line, the rest goes under it
            local first, rest = line:match("^([^@]*)@(.*)$")
            if first then line, sub = first, (rest:gsub("@", " ")) end
        end
        out.execution = Area("EXECUTION", line, sub, { state = ex.state,
            below = ex.below, above = ex.above, inside = ex.inside })
    end
    -- Survival: the same summary the tab draws from
    local MM = NS.MM
    if MM and MM.Hist then
        local sel = NS.SelectedEncounter and NS.SelectedEncounter()
        local isDungeon = sel and sel.kind == "dungeon"
        local key, rec = NS.SelectedDeathKey()
        rec = NS.RecentRec(rec)            -- tonight's pulls, or the last 20 (owner, Dec 22)
        if isDungeon and key and MM.BuildRunSummary then
            local ok, s = pcall(MM.BuildRunSummary, key)
            if ok and s then
                local d, runs = s.totalDeaths or 0, s.runs or 0
                local rec2 = #(s.places or {})
                out.survival = Area("SURVIVAL", string.format("%s in %s in this dungeon",
                    NS.Plural(d, "death"), NS.Plural(runs, "run")),
                    (rec2 > 0) and string.format("%s over %s", NS.Plural(rec2, "recurring cause"),
                        NS.Plural(runs, "run"))
                        or string.format("no cause repeated over %s", NS.Plural(runs, "run")),
                    { population = "your " .. NS.Plural(runs, "run"), samples = runs })
            end
        elseif key and MM.BuildEncounterSummary then
            local ok, s = pcall(MM.BuildEncounterSummary, rec or key)
            if ok and s then
                -- ruling 009 B5: one line, "{d} deaths in {n} pulls on
                -- this boss". The tab names the causes; a second line here
                -- printed "?" for a cause that was not recorded.
                local d, n = s.totalDeaths or 0, s.pulls or 0
                -- [B 1.10.3 fix2] D3: "{d} deaths in {n} {D} pulls on this
                -- boss", or "..., all difficulties" when it is unknown
                out.survival = Area("SURVIVAL", string.format("%s in %s%s",
                    NS.Plural(d, "death"), NS.ScopedPulls(n, rec, true), NS.ScopeSuffix(rec)), nil,
                    { population = "your " .. NS.Plural(n, "pull"), samples = n })
            end
        elseif sel and sel.kind ~= "dungeon" and NS.NoPullText then
            local head = NS.NoPullText(sel)
            if head then out.survival = Area("SURVIVAL", (head:gsub("%.$", "")), nil) end
        end
    end
    return out
end

-- [B 1.10.3] B5: THE OVERVIEW'S LEAD. One tab's lead, verbatim, chosen by
-- NS.Priorities' order and NS.CanLead ("the Overview chooses; it never
-- rewrites"). With no finding to choose by, the first tab that has a
-- lead, Survival, then Build, then Execution. Returns lead, area.
NS.TAB_LEAD = {
    BUILD = function() return NS.BuildLead and NS.BuildLead() end,
    EXECUTION = function()
        local ok, ex = pcall(NS.ExecutionSummary)
        return ok and type(ex) == "table" and ex.lead or nil
    end,
    SURVIVAL = function() return NS.SurvivalLead and NS.SurvivalLead() end,
}
-- [B 1.10.3] B12 (ruling 009, 1.7 item 2): each tab's lead template id,
-- for /hind debug, so a reader's report can be matched to a template.
local LEAD_NAME = { BUILD = "Build", EXECUTION = "Execution", SURVIVAL = "Survival" }
function NS.LeadLines()
    local out = {}
    local okO, L, a = pcall(function() return NS.OverviewLead() end)
    out[#out + 1] = (okO and L and a)
        and string.format("lead: Overview (%s %s)", LEAD_NAME[a] or a, tostring(L.template))
        or "lead: Overview none"
    for _, k in ipairs({ "BUILD", "EXECUTION", "SURVIVAL" }) do
        local ok, T0 = pcall(NS.TAB_LEAD[k])
        out[#out + 1] = string.format("lead: %s %s", LEAD_NAME[k],
            (ok and type(T0) == "table" and T0.template) and tostring(T0.template) or "none")
    end
    return out
end

function NS.OverviewLead()
    local okP, pri = pcall(NS.Priorities)
    local tried = {}
    for _, f in ipairs(okP and pri or {}) do
        local a = f.area
        if a and not tried[a] and NS.TAB_LEAD[a] and (not NS.CanLead or NS.CanLead(f)) then
            tried[a] = true
            local ok, L = pcall(NS.TAB_LEAD[a])
            if ok and type(L) == "table" and type(L.text) == "string" and L.text ~= "" then
                return L, a
            end
        end
    end
    for _, a in ipairs({ "SURVIVAL", "BUILD", "EXECUTION" }) do
        if not tried[a] then
            local ok, L = pcall(NS.TAB_LEAD[a])
            if ok and type(L) == "table" and type(L.text) == "string" and L.text ~= "" then
                return L, a
            end
        end
    end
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
            -- which difficulty's top players (task 9b)
            .. "#" .. tostring(NS.DifficultySet and select(3, NS.DifficultySet()) or "mythic")
            -- and whether Heroic and Normal are compared with Mythic (task 14)
            .. "#" .. tostring(NS.BenchMythicOn and NS.BenchMythicOn())
        local hit = diffCache[name]
        if hit ~= nil and hit[3] == id then return hit[1], hit[2] end
        local a, b = fn()
        diffCache[name] = { a, b, id }
        return a, b
    end
end

-- WHICH TALENTS BUILD COMPARES (PX8). The selected pull's own saved build
-- (every saved pull stores one, Rotation.lua EndPull); the current
-- talents only when no pull is selected, or its build cannot be compared
-- here. Same shape as MyTalents, plus a third return saying which:
--   { pull = p } | { current = true, why = <reason or nil> }
-- Free (granted) talents are never saved as purchases; they are the same
-- on every loadout of one spec and hero tree, so the live tree's are added.
function NS.BuildTalents()
    if NS.DemoScene then
        local m, why = NS.MyTalents()
        return m, why, { current = true, demo = true }
    end
    local p = NS.SelectedPull and NS.SelectedPull()
    local pool = MythicMirrorDB and MythicMirrorDB.builds
    local snap = type(p) == "table" and p.build and pool and pool[p.build]
    if not (snap and type(snap.entries) == "table" and next(snap.entries)) then
        local m, why = NS.MyTalents()
        return m, why, { current = true, why = (type(p) == "table") and "nosave" or "nopull", pull = p }
    end
    local nowKey = NS.CurrentBuildKey and NS.CurrentBuildKey()
    if p.buildKey and nowKey and p.buildKey ~= nowKey then
        local m, why = NS.MyTalents()
        return m, why, { current = true, why = "otherbuild", pull = p }
    end
    local out = { nodes = {}, entries = {}, spells = {},
                  nodeList = {}, entryList = {}, spellList = {}, granted = 0 }
    for e, r in pairs(snap.entries) do
        out.entries[e] = r
        out.entryList[#out.entryList + 1] = e
    end
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local cfg = configID and Call(C_Traits and C_Traits.GetConfigInfo, configID)
    local activeSub = configID and NS.ActiveSubTree(configID)
    for _, treeID in ipairs((type(cfg) == "table" and cfg.treeIDs) or {}) do
        for _, nodeID in ipairs(Call(C_Traits.GetTreeNodes, treeID) or {}) do
            local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
            if type(info) == "table" and not Secret(info)
               and not (info.subTreeID and activeSub and info.subTreeID ~= activeSub) then
                local ae = info.activeEntry
                local free = (info.ranksPurchased or 0) == 0
                    and ((info.activeRank or 0) > 0 or (ae and (ae.rank or 0) > 0))
                if free and ae and ae.entryID and not out.entries[ae.entryID] then
                    out.entries[ae.entryID] = ae.rank or 1
                    out.entryList[#out.entryList + 1] = ae.entryID
                    out.granted = out.granted + 1
                end
            end
        end
    end
    local names = NS.EntryNames() or {}
    for e, r in pairs(out.entries) do
        local en = names[e]
        if en and en.nodeID then
            out.nodes[en.nodeID] = r
            out.nodeList[#out.nodeList + 1] = en.nodeID
        end
        if en and en.spellID then
            out.spells[en.spellID] = r
            out.spellList[#out.spellList + 1] = en.spellID
        end
    end
    return out, nil, { pull = p }
end

function NS.BuildDiff()
    -- Hero-segmented when the data supports it. A talent consensus
    -- drawn from both hero trees recommends nodes half the sample
    -- cannot take, which is the "it says take Dire Beast and we don't
    -- take Dire Beast" report.
    local prof, key, hero, heroBucket = NS.HeroProfile()
    if not prof then return nil end
    local mine, whyMine, talentSource = NS.BuildTalents()
    local names = NS.EntryNames()

    -- AN UNREADABLE LOADOUT IS NOT A LOADOUT FULL OF DIFFERENCES.
    --
    -- MyTalents returns an empty table AND a reason when the talent
    -- API is not answering - no active config, GetConfigInfo
    -- unavailable - and this line discarded the reason and diffed
    -- against the empty table. Every talent the reference takes then
    -- reads as one you are missing: a synthetic run of this produced
    -- "71 talents most of the field takes", HIGH confidence, on a
    -- character whose talents simply had not loaded.
    --
    -- That is the failure the addon's own rules exist to prevent -
    -- absence of evidence rendered as maximum divergence - and it is
    -- reachable in the client, because Refresh runs on login and
    -- through loading screens, which is exactly when C_Traits is
    -- briefly unavailable.
    --
    -- Nil with a reason, so the tab can say which side is missing.
    -- Returning bare nil would land on the "no reference data for this
    -- encounter" message, which blames the wrong half.
    if not next(mine.entries) then
        return nil, whyMine or "your talents could not be read"
    end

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
    -- The player's side of the changed-talent rule: a pick of a changed
    -- entry is neither compared nor called unique (RefNodes drops the
    -- reference side).
    local changed = NS.ChangedTalents()
    for entryID in pairs(mine.entries) do
        if changed and changed[entryID] then
            -- left out, both sides
        elseif heroBlind and heroBlind[entryID] then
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
                  -- HOW MANY OF THE FIELD RUN EACH TREE.
                  --
                  -- Separate from `hero`, which is the bucket chosen to
                  -- compare against, and from `heroBlind`, which says a
                  -- comparison was refused. This says what the field is
                  -- doing - and it exists precisely for the case where
                  -- there IS no bucket for your tree because too few
                  -- people run it. 25 Archon to 2 Voidweaver is not an
                  -- error and it is not nothing: it is the most useful
                  -- fact on the screen for the 2.
                  heroPopulation = prof.heroPopulation,
                  talentSource = talentSource, mineNodes = mine.nodes,
                  missing = {}, split = {}, extra = {} }
    -- TOO FEW TO COMPARE (ruling 004, R1). One parse is one player, not a
    -- consensus: with fewer than HERO_MIN_SAMPLES players every talent
    -- they took would read "1 of 1". The comparison is not made; the tab
    -- and the Overview say why.
    if (tonumber(prof.samples) or 0) < (NS.HERO_MIN_SAMPLES or 5) then
        out.tooFew = true
        return out
    end
    -- Which changed talents are in THIS player's tree, by the client's
    -- names, for the Build tab's one line.
    if changed then
        local left = {}
        for entryID in pairs(changed) do
            local info = names[entryID]
            if info and info.name then left[#left + 1] = info.name end
        end
        table.sort(left)
        if #left > 0 then out.changedLeftOut = left end
    end

    local all = {}
    local seen = {}
    for _, e in ipairs(NS.RefNodes(prof)) do
        local k = identity(e.id)
        if heroBlind and heroBlind[e.id] then
            heroSkipped = heroSkipped + 1
        elseif not mineKeys[k] then
            local info = names[e.id]
            local nm = (info and info.name)
                or (NS.SpellName and NS.SpellName(e.id))
                -- An id the client cannot name yet. "entry 123288" in a
                -- list of talent names reads as a rendering fault; this
                -- says what it actually is. The number stays because it
                -- is the only handle the player has to report it with.
                or ("Unnamed talent \194\183 " .. e.id)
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
    -- [B 1.10.3] B6: a total order, so two runs (and Lua 5.4) agree:
    -- by count, then name, then spell id.
    local function ByCount(a, b)
        if (a.count or 0) ~= (b.count or 0) then return (a.count or 0) > (b.count or 0) end
        if tostring(a.name) ~= tostring(b.name) then return tostring(a.name) < tostring(b.name) end
        return (tonumber(a.spellID) or 0) < (tonumber(b.spellID) or 0)
    end
    table.sort(out.missing, ByCount)
    table.sort(out.split, ByCount)

    -- Carry the reference COUNT through, not just the name. The list
    -- read as seven bare names, so "Mindbender" and "Shadowfiend" were
    -- indistinguishable from each other and from something literally
    -- nobody takes - when "3 of 24" and "11 of 24" are completely
    -- different findings. RefNodes already returns minority picks with
    -- their counts; the loop was throwing the number away.
    local theirs, theirCount = {}, {}
    -- PICK RATE FOR EVERY NODE THE FIELD TOOK, keyed by display name
    -- because that is what the tree map indexes on.
    --
    -- The counts were already here and only two of them ever reached
    -- the screen: the ones attached to a difference. Wowhead, Archon
    -- and Raider.IO all put a percentage on every node, and it answers
    -- the question the ring colours only gesture at - "they take it"
    -- is very different at 15 of 15 than at 8 of 15.
    -- HOW MANY OF THEM PLAY THIS HERO TREE.
    --
    -- The tree panel names the hero column after the player's tree and
    -- said nothing about how popular it is, which is the first thing a
    -- reader wants when their column is the minority one. Both numbers
    -- come from the same place - the bucket sample counts - so the
    -- ratio stays meaningful even where the absolute counts are thin.
    --
    -- Absent, not zero, when the reference has no hero split: on those
    -- encounters there is one undivided field and a share of it would
    -- be an invented 100%.
    -- Two buckets or more. A lone majority bucket is the whole of what
    -- the reference kept, so its "share" is 100% by construction - a
    -- number about the generator, not the field.
    if hero and hero.name and type(prof.heroes) == "table"
       and #prof.heroes >= 2 then
        local tot, mineB = 0, heroBucket or hero.bucket
        for _, b in ipairs(prof.heroes) do tot = tot + (b.samples or 0) end
        if mineB and mineB.samples and tot > 0 then
            out.heroShare = {
                name = hero.name,
                pct = math.floor((mineB.samples / tot) * 100 + 0.5),
                -- the players who can take this tree's nodes: a hero
                -- node's rate is counted among them (UI.NodePct)
                samples = mineB.samples,
                total = tot,   -- [B 1.10.4] 14.11: the tree prints {k}/{N}
            }
        end
    end

    out.rate = {}
    local names0 = NS.EntryNames()
    for _, e in ipairs(NS.RefNodes(prof)) do
        local id = identity(e.id)
        theirs[id] = true
        theirCount[id] = e.count
        local en = names0 and names0[e.id]
        local nm0 = en and en.name
        if nm0 and e.count then
            -- Several entries can share a name (choice nodes, ranked
            -- talents): the node is "taken" as often as its most-taken
            -- entry, not the sum, which would exceed the sample.
            if (out.rate[nm0] or 0) < e.count then out.rate[nm0] = e.count end
        end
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
    table.sort(out.extra, ByCount)   -- [B 1.10.3] B6: + spell id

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
            -- Drawn as a count, never a percentage (judge 1.10.2 item 9).
            out.loadoutHave, out.loadoutTotal = have, total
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
        out.headline = string.format("%s %s taken by all %d reference players.",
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

-- NS.Compare (the chat build comparison) was removed here.
--
-- It printed the build difference into the chat frame, which the
-- BUILD tab now does with the tree, the counts and the evidence
-- attached. Its last two callers were an unreachable `/hind chat`
-- branch shadowed by the chat-verbosity handler above it, and a
-- fallback for NS.Toggle being missing, which cannot happen.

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
        -- EVERY SPELL ID IS ITS OWN ACTION (2026-09-27), ONCE PER INSTALL.
        --
        -- Earlier versions wrote each automatic fold (Void Blast -> Smite,
        -- Mind Flay: Insanity -> Mind Flay) into HindsightDB.equiv, the
        -- same table /hind equiv writes. Canon honours that table first,
        -- so the folds would outlive the code that made them. The two
        -- kinds cannot be told apart on disk, so the table is cleared
        -- once and the player is told, in case a fold was theirs.
        if not HindsightDB.distinctIDs then
            local had = 0
            for _ in pairs(HindsightDB.equiv or {}) do had = had + 1 end
            HindsightDB.equiv = {}
            HindsightDB.equivSeen = nil
            HindsightDB.distinctIDs = true
            if NS.CanonReset then NS.CanonReset() end
            if had > 0 then
                C_Timer.After(6, function()
                    P("Every spell is now compared as its own ability, so"
                        .. " transformed spells (Mind Flay: Insanity, Void"
                        .. " Blast) get their own rows. Saved spell"
                        .. " equivalences were reset - if you had set one"
                        .. " yourself, add it again with /hind equiv.")
                end)
            end
        end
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
                        .. " /hind picks lets you choose another.")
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
        -- NO CHAT HEADLINE HERE ANY MORE.
        --
        -- This used to print a build comparison into chat on every
        -- ready check and every spec change. It predates the window
        -- having a BUILD tab that says the same thing better, with the
        -- evidence attached and without needing to be read in the two
        -- seconds before a pull.
        --
        -- It was also the addon's only unsolicited chat, it printed
        -- past the chat-messages setting, and PLAYER_SPECIALIZATION_
        -- CHANGED fires on group and difficulty changes, so forming a
        -- raid repeated it several times. Three problems that all go
        -- away by not printing it.
        --
        -- The invalidation is the part that mattered: a new spec or a
        -- ready check means the cached comparison is stale.
        NS._names, NS._treeMap, NS._activeSubFor, NS._role = nil, nil, nil, nil
        NS.InvalidateDiff(event)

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
            P("|cffffc857Hindsight's data files are missing. Reinstall the addon.|r")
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

-- /hind perf: read-only numbers for the performance task (Dec 27).
-- Memory as the client counts it, the client's own profiler when it is
-- on, and the size of each saved table as the client will write it.
-- `/hind perf gc` collects garbage first, so the memory is what is kept.
local function PerfSize(v, depth, budget)
    local tv = type(v)
    if tv == "string" then return #v + 2 end
    if tv == "number" or tv == "boolean" then return #tostring(v) end
    if tv ~= "table" then return 3 end
    local n = 2 + depth
    for k, x in pairs(v) do
        n = n + depth + 1 + #tostring(k) + 6 + PerfSize(x, depth + 1) + 2
    end
    return n
end
local function PerfReport(rest)
    if (rest or ""):lower():match("^gc") then collectgarbage("collect") end
    local name = ADDON_NAME or "Hindsight"
    local kb
    if UpdateAddOnMemoryUsage and GetAddOnMemoryUsage then
        pcall(UpdateAddOnMemoryUsage)
        local ok, v = pcall(GetAddOnMemoryUsage, name)
        if ok then kb = v end
    end
    P(string.format("perf: memory %s KB (all addons and the client's Lua: %.0f KB)",
        kb and string.format("%.0f", kb) or "?", collectgarbage("count")))
    local prof = C_AddOnProfiler
    if prof and prof.GetAddOnMetric and Enum and Enum.AddOnProfilerMetric then
        local on = true
        if prof.IsEnabled then
            local ok, v = pcall(prof.IsEnabled)
            on = ok and v ~= false
        end
        print("  profiler " .. (on and "on" or "off"))
        local keys = {}
        for k in pairs(Enum.AddOnProfilerMetric) do keys[#keys + 1] = k end
        table.sort(keys)
        for _, k in ipairs(keys) do
            local ok, v = pcall(prof.GetAddOnMetric, name, Enum.AddOnProfilerMetric[k])
            if ok and type(v) == "number" then
                print(string.format("  %s %.3f", k, v))
            end
        end
    else
        print("  profiler not in this client")
    end
    for _, t in ipairs({ "HindsightDB", "HindsightCharDB", "MythicMirrorDB", "MythicMirrorCharDB" }) do
        local v = _G[t]
        if type(v) == "table" then
            print(string.format("  saved %s %.0f KB", t, PerfSize(v, 1) / 1024))
            local ks = {}
            for k, x in pairs(v) do
                if type(x) == "table" then ks[#ks + 1] = { tostring(k), PerfSize(x, 2) } end
            end
            table.sort(ks, function(a, b) return a[2] > b[2] end)
            for i = 1, math.min(5, #ks) do
                print(string.format("    %s %.0f KB", ks[i][1], ks[i][2] / 1024))
            end
        end
    end
end

SLASH_HINDSIGHT1 = "/hind"
SLASH_HINDSIGHT2 = "/hindsight"
SlashCmdList["HINDSIGHT"] = function(msg)
    local cmd = (msg or ""):lower():match("^(%S*)")
    -- Everything after the command word, for the handful of commands
    -- that take an argument.
    local rest = (msg or ""):match("^%S*%s+(.*)$")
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
        -- THE ARTIFACT'S IDENTITY, IN EVERY BUG REPORT.
        --
        -- Two people looking at different reference files is how a
        -- retracted 39-bucket finding cost an hour, and how the
        -- original hero-count trap cost a rebuild. The generator stamps
        -- a checksum over the artifact's canonical form; printing the
        -- first twelve characters here means any report that includes
        -- /hind version answers "which file?" before it is asked.
        --
        -- Twelve, not sixty-four: it is an identity check between a
        -- handful of builds, not a security boundary, and a full digest
        -- in a chat frame wraps to three lines nobody reads.
        if rm.sha256 then
            P("reference id " .. tostring(rm.sha256):sub(1, 12))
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
    elseif cmd == "chat" then
        -- How loud the addon is in the chat frame. Quiet by default
        -- since 0.9.20; this is the way back to the old behaviour, and
        -- the way to silence it entirely.
        local want = tostring(rest or ""):lower():match("^(%a+)")
        if want == "quiet" or want == "normal" or want == "verbose" then
            HindsightDB = HindsightDB or {}
            HindsightDB.chatLevel = want
            P("chat: " .. want)
        else
            -- Read the field, not NS.ChatLevel: that function is
            -- defined in MM_Core under `local NS = ROOT.MM`, so from
            -- this file the name is nil and the status line reported
            -- "quiet" no matter what was set. Same bug as the settings
            -- row, same fix.
            P("chat is " .. tostring((HindsightDB and HindsightDB.chatLevel)
                    or "quiet")
                .. " - use /hind chat quiet|normal|verbose")
            P("  quiet    errors and command output only")
            P("  normal   plus one line per pull result")
            P("  verbose  everything, as it was before 0.9.20")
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
                .. " ids - both leave the comparison rather than being compared against"
                .. " each other.",
                Call(C_Spell and C_Spell.GetSpellName, tonumber(a)) or a,
                Call(C_Spell and C_Spell.GetSpellName, tonumber(b)) or b))
        else
            P("Usage: /hind replaces <spellID> <spellID>")
            P("for one ability reported under two ids (see /hind canon)")
        end

    elseif cmd == "unfold" then
        -- The opposite of /hind equiv. equiv says "these two ids are one
        -- button"; unfold says "this id is its own ability, stop
        -- folding it into its base".
        local id = tonumber(rest)
        if not id then
            HindsightCharDB.unfold = HindsightCharDB.unfold or {}
            local n = 0
            for pid in pairs(HindsightCharDB.unfold) do
                n = n + 1
                P("  " .. pid .. "  " .. tostring(NS.SpellName
                    and NS.SpellName(pid) or "?"))
            end
            if n == 0 then P("Nothing pinned. /hind unfold <spellID>"
                .. " keeps a spell from folding into its base.") end
            P("Currently folding: /hind canon <id> shows what folds where.")
        else
            HindsightCharDB.unfold = HindsightCharDB.unfold or {}
            if HindsightCharDB.unfold[id] then
                HindsightCharDB.unfold[id] = nil
                P("no longer pinned: " .. id .. " will fold into its base"
                    .. " again")
            else
                HindsightCharDB.unfold[id] = true
                P("pinned: " .. id .. " ("
                    .. tostring(NS.SpellName and NS.SpellName(id) or "?")
                    .. ") will be compared as its own ability")
            end
            if NS.ResetCanon then NS.ResetCanon() end
            if NS.InvalidateDiff then NS.InvalidateDiff("unfold") end
            if NS.Refresh then NS.Refresh() end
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
    elseif cmd == "treedump" then
        NS.TreeDump()
    elseif cmd == "atlascheck" then
        NS.AtlasCheck()
    elseif cmd == "treecheck" then
        NS.TreeCheck(tonumber((msg or ""):match("^%S+%s+(%d+)")))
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
    elseif cmd == "look" then
        -- read-only (task 10c): whether the rounded look can draw on this
        -- client, and how many pieces drew rounded or fell back to flat
        local T = NS.T
        local host = NS.Frame
        local probe = host and host:CreateTexture()
        local slice = probe and probe.SetTextureSliceMargins ~= nil
        local mask = host and host.CreateMaskTexture ~= nil
        local files = {}
        for _, name in ipairs({ "round14Fill", "round10Line", "pill", "bar", "iconMask", "arrowRight" }) do
            local ok, res = false, nil
            if probe then ok, res = pcall(probe.SetTexture, probe, T.MEDIA .. T.ART[name]) end
            files[#files + 1] = T.ART[name] .. "=" .. ((ok and res ~= false) and "yes" or "no")
        end
        if probe then probe:Hide() end
        local s = T.lookStats or {}
        P(string.format("look - slicing:%s masks:%s rounded:%d flat:%d",
            slice and "yes" or "no", mask and "yes" or "no", s.round or 0, s.flat or 0))
        P("files loaded - " .. table.concat(files, " "))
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
        -- [B 1.10.3] B12: each tab's lead template, first
        for _, l in ipairs(NS.LeadLines and NS.LeadLines() or {}) do P(l) end
        -- [B 1.10.3 fix2] D4 begin: the facts moved off Settings' ABOUT THE
        -- DATA, unchanged, for a bug report (judge section 13 D4).
        do
            local h = NS.DataHealth and NS.DataHealth()
            if h then
                local meta = NS.ReferenceMeta or {}
                P("Reference checksum: " .. (h.checksum ~= "" and h.checksum or "not stamped"))
                P("Season: " .. tostring(h.season))
                P("Game build: " .. tostring(meta.traitBuild or h.patch))
                P(string.format("Population: %d profiles across %d encounters", h.profiles, h.encounters))
                P(string.format("Hero segmentation: %d profiles split, %d buckets", h.segmented, h.buckets))
                P("Distributions: " .. ((h.withDist > 0) and string.format("%d of %d profiles", h.withDist, h.profiles)
                    or "none - cast rates cannot be compared to a range"))
                P("Fight-determined marks: " .. ((h.ctxSpecs > 0) and (h.ctxSpecs .. " specs") or "none"))
                P("Drives: Hindsight " .. tostring(h.drives))
            end
        end
        -- [B 1.10.3 fix2] D4 end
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
            -- COMPUTE, THEN PRINT. These two lines were the other way
            -- round, so the basis printed was whatever the LAST call
            -- had left behind - nil on a fresh login, which reported
            -- "not a by-exclusion identification" for an
            -- identification that was about to be made by exclusion on
            -- the next line. A diagnostic that lies is worse than no
            -- diagnostic, because it gets believed.
            NS.lastHeroBlind = nil
            local blinded = NS.HeroBlindSet(hero, prof) and true or false
            P("  hero blind basis: " .. tostring(NS.lastHeroBlind
                or "not a by-exclusion identification"))
            P("hero talents excluded from build diff: " .. tostring(blinded))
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
            P("  " .. NS.WithheldLine(HindsightCharDB and HindsightCharDB.lastPull))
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
                -- Tank mitigation: the last pull's uptime, worked out
                -- from its presses and each button's active time
                -- (NS.TankUptime, Dec 26: the game lists none of your
                -- buffs in combat, so nothing samples them), and what
                -- the reference expects. This is the only place the two
                -- can be compared by eye.
                do
                    local pull = HindsightCharDB and HindsightCharDB.lastPull
                    local prof = NS.MyProfile and NS.MyProfile()
                    local tank = prof and prof.tank
                    if tank then
                        local mine, secs
                        if pull and NS.TankUptime then mine, secs = NS.TankUptime(pull, prof) end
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
                        P(string.format("  tank block: %s   uptime: %s",
                            block,
                            mine and string.format("from presses over %.0fs",
                                secs or 0)
                                or (pull and secs)
                                or "no pull recorded"))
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
                        -- tank debug dump is a real cost. Whether the
                        -- uptime could be worked out, and why not, is
                        -- on the line above.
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
                                "      %-9s uptime you %s ref %.0f%%%s"
                                .. "   casts/min you %s ref %s  (%s parses)",
                                tostring(bid),
                                mp and string.format("%.0f%%", mp * 100)
                                    or "n/a",
                                (tonumber(ref.counted) or tonumber(ref.pct) or 0) * 100,
                                -- counted the same way as yours, or the
                                -- logs' own figure (not judged)
                                ref.counted and " counted" or " logs, not judged",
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
                P("  " .. NS.FindingLogLine())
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
    elseif cmd == "defcheck" then
        -- Release 1, task 3. Read-only: for each tracked defensive, what
        -- the game says now (charges, hidden in combat), what was cached
        -- out of combat, the last press, and the estimate the death
        -- snapshot would use. Compare it with the action bar.
        local MM = NS.MM
        local list = MythicMirrorCharDB and MythicMirrorCharDB.defensives or {}
        if not (MM and MM.EstimateSpell) or #list == 0 then
            P("defcheck: no tracked defensives (/hind def to pick them)")
            return
        end
        local now = GetTime()
        P("defcheck: " .. #list .. " tracked defensive(s)")
        for _, sid in ipairs(list) do
            local nm = (C_Spell and C_Spell.GetSpellName and NS.Call(C_Spell.GetSpellName, sid)) or ("spell " .. sid)
            if MM.IsPassiveSpell and MM.IsPassiveSpell(sid) then
                print(string.format("  %s (%d): passive, no button - left out", nm, sid))
            else
                local cur, max = MM.ReadSpellCharges(sid)
                local info = MM.cdInfo and MM.cdInfo[sid] or {}
                local live = cur and (cur .. "/" .. max) or "hidden"
                local rc = info.recharge and string.format("%.0fs", info.recharge) or "?"
                local last = MM.ROOT and MM.ROOT.LastCastAt and MM.ROOT.LastCastAt(sid)
                local lastTxt = last and string.format("%.0fs ago", now - last) or "none logged"
                local e = MM.EstimateSpell(sid, now)
                local est
                if e.state == "ready" then
                    est = "ready, " .. (e.charges and (e.charges .. " of " .. (e.max or "?")) or ("at least " .. tostring(e.atLeast)))
                elseif e.state == "notReady" then
                    est = string.format("not ready, back in %.0fs or more", e.remain or 0)
                else
                    est = "can't tell (" .. tostring(e.why) .. ")"
                end
                print(string.format("  %s (%d): charges %s, max %s, recharge %s, last press %s, estimate %s",
                    nm, sid, live, tostring(info.max or "?"), rc, lastTxt, est))
            end
        end
    elseif cmd == "cds" then
        -- (owner, Dec 27) Read-only, out of combat: for the pull shown, each
        -- cooldown timeline row: what the game says its cooldown is (with
        -- charges, the recharge), the build's measured one, and whether
        -- Quick Wins' card 2 lists it (60 s or more). Then the trinkets you
        -- wear, their on-use spell ids, and this boss's potion and trinket
        -- lines (NS.ItemBurst's data) with whether each could be said.
        local okT, tl = pcall(NS.CooldownTimeline or function() end)
        if not (okT and type(tl) == "table") then
            P("cds: no cooldown timeline for the pull shown (a boss pull, on your spec's data)")
            return
        end
        local nameOf = function(id)
            return (C_Spell and C_Spell.GetSpellName and NS.Call(C_Spell.GetSpellName, id)) or ("spell " .. tostring(id))
        end
        P("cds: " .. #tl.rows .. " timeline row(s)" .. ((InCombatLockdown and InCombatLockdown()) and " (in combat: the game hides cooldowns)" or ""))
        for _, r in ipairs(tl.rows) do
            local game, charges = nil, nil
            if NS.RealCooldown then game, charges = NS.RealCooldown(r.id) end
            local cd = tonumber(r.realCd)
            print(string.format("  %s (%d): game %s%s, build %s, card 2 %s", nameOf(r.id), r.id,
                game and string.format("%.0fs", game) or "no answer", charges and (" with " .. charges .. " charges") or "",
                r.cd and (r.cd .. "s") or "none", (cd == nil or cd >= 60) and "yes" or "no"))
        end
        local worn = NS.EquippedOnUseSpells and NS.EquippedOnUseSpells() or {}
        for _, slot in ipairs({ 13, 14 }) do
            local link = NS.Call(GetInventoryItemLink, "player", slot)
            local fn = (C_Item and C_Item.GetItemSpell) or GetItemSpell
            local _, sid = NS.Call(fn, link)
            print(string.format("  trinket %d: %s, on-use spell %s", slot - 12, tostring(link or "none"), tostring(sid or "none")))
        end
        local prof = NS.MyProfile and NS.MyProfile()
        local list = type(prof) == "table" and type(prof.itemBurst) == "table" and prof.itemBurst or {}
        print(string.format("  potion and trinket lines for this boss: %d (%s)%s", #list, tostring(prof and prof.itemBurstDiff),
            (prof and prof.prePot) and ", and a potion before the pull" or ""))
        for _, e in ipairs(list) do
            local id = tonumber(e[1])
            print(string.format("    %s %s (%s) with %s (%s), limit %ss%s", tostring(e[4]), nameOf(id), tostring(id),
                nameOf(tonumber(e[2])), tostring(e[2]), tostring(e[3]),
                (e[4] == "trinket") and (worn[id] and ", you wear it" or ", you don't wear it") or ""))
        end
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
    elseif cmd == "prepprobe" or cmd == "preprobe" then
        -- Debug only (rulings 001, 002): a probe copy of each boss pull
        -- for probe_report.py. Probe.lua.
        if NS.ProbeCommand then NS.ProbeCommand(rest, P) end
    elseif cmd == "mechprobe" then
        -- What each boss-ability source delivered on the last pull. The
        -- timeline drew one row ("Adds") for a boss with many abilities
        -- because boss-mod messages were its only source; this says
        -- which of the three sources work on this client, including
        -- what the client withheld, so the next change is chosen from
        -- evidence rather than guessed.
        local lp = HindsightCharDB and HindsightCharDB.lastPull
        if not lp then P("no pull recorded yet - pull a boss, then run this again.") return end
        P(string.format("last pull: %s", tostring(lp.label or "?")))
        local mods = (BigWigsLoader and "BigWigs") or (DBM and "DBM") or "none loaded"
        P(string.format("  boss-mod messages (%s): %d", mods, #(lp.mechAt or {})))
        local d = lp.bossDiag
        if not d then
            P("  boss casts: none seen - no boss unit cast anything this addon was told about")
        else
            P(string.format("  boss casts: %d seen, %d withheld by the client, %d unnamed, %d kept",
                d.seen or 0, d.secret or 0, d.unnamed or 0, d.kept or 0))
        end
        local names, seen = {}, {}
        for _, nm in ipairs(lp.bossName or {}) do
            if not seen[nm] then seen[nm] = true; names[#names + 1] = nm end
        end
        if #names > 0 then
            P("  boss abilities: " .. table.concat(names, ", ", 1, math.min(#names, 12))
                .. (#names > 12 and string.format(" (+%d more)", #names - 12) or ""))
        end
        local reg = NS.blizzWarnRegistered or {}
        P(string.format("  Blizzard warnings: ENCOUNTER_WARNING %s, TIMELINE_EVENT_ADDED %s; %d received",
            reg.ENCOUNTER_WARNING and "registered" or "not available",
            reg.ENCOUNTER_TIMELINE_EVENT_ADDED and "registered" or "not available",
            d and d.blizz or 0))
        if d and d.blizzSample then P("  first warning: " .. d.blizzSample) end
        if d and d.blizzDump then P("  its fields: " .. d.blizzDump) end
        -- Which BigWigs message name, if any, this build sends.
        local bw = NS.bwProbe
        if bw then
            local parts = {}
            for nm, n in pairs(bw.count or {}) do parts[#parts + 1] = nm .. "=" .. n end
            table.sort(parts)
            P("  BigWigs messages seen: " .. (#parts > 0 and table.concat(parts, ", ") or "none"))
            if bw.sample then P("  first BigWigs payload: " .. bw.sample) end
        end
        -- What the client's own encounter-timeline API offers to read.
        for _, api in ipairs({ "C_EncounterTimeline", "C_EncounterWarnings" }) do
            local t = _G[api]
            if type(t) == "table" then
                local fns = {}
                for k, v in pairs(t) do
                    if type(v) == "function" then fns[#fns + 1] = k end
                end
                table.sort(fns)
                P(string.format("  %s: %s", api,
                    #fns > 0 and table.concat(fns, ", ") or "no functions"))
            else
                P(string.format("  %s: not on this client", api))
            end
        end
        if NS.PostPullProbe then NS.PostPullProbe(P) end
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
        print("  |cffb3b8c5Gear|r       reference players are well geared. If a")
        print("             set bonus changes your rotation and you do not have")
        print("             it yet, the cast mix will differ for that reason.")
        print("  |cffb3b8c5Limits|r     movement, assignments, raid strategy and procs")
        print("             are not visible to an addon. For healers, who you")
        print("             healed and whether they needed it is not visible.")
        print("             A comparison is not a verdict.")
    elseif cmd == "perf" then
        PerfReport(rest)
    elseif cmd == "help" or cmd == "?" then
        P("Commands:")
        print("  /hind              - toggle the window")
        print("  /hind def          - pick which defensives to track")
        print("  /hind rotation     - chat comparison of your last pull")
        print("  /hind chat         - how much Hindsight says in chat")
        print("  /hind unfold <id>  - stop a spell folding into its base")
        print("  /hind equiv <a> <b> - treat spell a as spell b in comparisons")
        print("  /hind replaces <a> <b> - one ability reported under two ids")
        print("  /hind canon <id> - show how a spell folds for comparison")
    print("  /hind mapids - dump this season's challenge mapIDs (English client)")
        print("  /hind auto         - toggle auto open on ready check")
        print("  /hind minimap      - show/hide the minimap button")
        print("  |cff7a5af8Interface > AddOns > Hindsight|r - checkboxes for all of these")
        print("  /hind scale <0.5-2> - resize the window")
        print("  /hind version      - versions and data age")
        print("  /hind how          - what Hindsight compares, and what it cannot see")
        print("  /hind casts        - raw spell ids behind the cast comparison")
        print("  /hind deaths       - what death history is actually stored")
        print("  /hind cds          - card 2 cooldowns, trinket on-use ids, potion data")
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
        -- NS.Toggle is defined by UI.lua, which always loads, so the
        -- old NS.Compare() fallback here could never run. It was the
        -- last caller of the chat build comparison.
        if NS.Toggle then NS.Toggle() end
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
    -- DEMO SCENE: no client evidence. The logged-in character's hero
    -- spells made a Windwalker scene read "Conduit - inferred from
    -- casts" on a Conduit Mistweaver and "not split" anywhere else.
    if NS.DemoScene then return nil, {}, {} end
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

-- Reference abilities the client cannot place (used by the self test).
--
-- Mirrors the comparison: ReferenceCasts gets the pull and its minutes,
-- so an id the client cannot cast AND the pull shows zero casts of is
-- excluded - the rule that keeps a proc such as Twin Flame 1265991 off the
-- Execution tab. Asked without the pull, only the "over 20 a minute" rule
-- applied, and a proc at 18.9 read as unexplained (harness_selftest_ref).
-- Returns otherTree, unexplained, biggest {id, rate}.
-- How serious unexplained reference abilities are. The comparison shows
-- them as foreign - not in your spellbook, zero casts - and never scores
-- them. One or two is a proc (Twin Flame 1265991) or a talent not taken;
-- a reference built from the wrong spec brings many. Count, not share: a
-- single proc can be a quarter of a reference's casts (harness_selftest_ref).
function NS.RefCheckVerdict(unexplained)
    unexplained = tonumber(unexplained) or 0
    if unexplained == 0 then return "clean" end
    if unexplained < 3 then return "minor" end
    return "serious"
end

function NS.UnexplainedRefAbilities(castProf, lastPull, heroSpells)
    local lastCounts = (lastPull and lastPull.counts) or {}
    local mins
    if lastPull then
        local d = tonumber(lastPull.activeDuration or lastPull.duration)
        if d and d > 0 then mins = d / 60 end
    end
    local alreadyExcluded = {}
    if NS.ReferenceCasts and castProf then
        local _, _, _, ex = NS.ReferenceCasts(castProf,
            lastPull and lastPull.counts or nil, mins)
        alreadyExcluded = ex or {}
    end
    local otherTree, unexplained, biggest = 0, 0, nil
    if castProf and castProf.cpm then
        for idStr, rate in pairs(castProf.cpm) do
            local id = tonumber(idStr)
            local known = id and NS.RefSpellKnown and NS.RefSpellKnown(id)
            if id then id = (NS.Canon and NS.Canon(id)) or id end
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
    return otherTree, unexplained, biggest
end

-- WHICH UNMATCHED ENTRIES ARE MISSING POINTS (2026-09-30).
--
-- A levelling Monk saw "1 logged talent didn't match your tree" on every
-- reference build: the entry was the hero-tree selection (no spell, first
-- in the hero signature). Below hero-talent level the client lists no
-- hero section (/hind treecheck: "selection nodes in the tree: 0"), so a
-- hero entry cannot match - and the import cannot set a hero tree there
-- anyway. A max-level Evoker read 0 unmatched. So an unmatched entry that
-- belongs to a hero tree is not counted when the client has no hero
-- section; everything else still warns (harness_importwarn).
function NS.ImportWarnEntries(unmatched, heroSet, hasHeroSection)
    local real, skipped = {}, 0
    for _, eid in ipairs(unmatched or {}) do
        if not hasHeroSection and heroSet and heroSet[eid] then
            skipped = skipped + 1
        else
            real[#real + 1] = eid
        end
    end
    return real, skipped
end

-- Does the live client's talent tree have a hero section at all? Asked of
-- the client, not the demo: a demo scene answers "Shado-Pan" for the hero
-- tree, but the import string lands in the player's real talent frame.
function NS.ClientHasHeroSection()
    local SUB = Enum and Enum.TraitNodeType and Enum.TraitNodeType.SubTreeSelection
    local cfg = C_ClassTalents and Call(C_ClassTalents.GetActiveConfigID)
    if not (SUB and cfg and C_Traits) then return true end   -- unknown: keep warning
    local ci = Call(C_Traits.GetConfigInfo, cfg)
    local treeID = ci and ci.treeIDs and ci.treeIDs[1]
    for _, nid in ipairs((treeID and Call(C_Traits.GetTreeNodes, treeID)) or {}) do
        local info = Call(C_Traits.GetNodeInfo, cfg, nid)
        if type(info) == "table" and info.type == SUB then return true end
    end
    return false
end

-- /hind treecheck <entryID>  (2026-09-30)
--
-- Read-only: asks the client how the talent tree is built, to settle why
-- a reference build's entry did not match. The Brewmaster build's one
-- unmatched entry (125027) has no spell, belongs to Shado-Pan (subtree 65)
-- and is in every Shado-Pan build - the hero-tree SELECTION, most likely.
-- Whether the import still selects the hero tree depends on facts only the
-- live client has: whether it lists a selection node, under which entry
-- ids, and what it says about this entry. Prints them; changes nothing.
-- /hind atlascheck  (1.9.0 polish)
--
-- Read-only: which of Blizzard's talent-frame textures exist on this
-- client. Choice nodes are octagons in the game's talent window; to draw
-- them that way the tree needs a mask or frame the client really has, and
-- a wrong name draws nothing. Prints each candidate and its size, or
-- "missing"; changes nothing.
local ATLAS_CANDIDATES = {
    "talents-node-choice-mask", "talents-node-choiceflyout-mask",
    "talents-node-circle-mask", "talents-node-square-mask",
    "talents-node-choice-yellow", "talents-node-choice-green",
    "talents-node-choice-gray", "talents-node-choice-locked",
    "talents-node-choiceflyout-square-yellow", "talents-node-choiceflyout-square-gray",
    "talents-node-circle-yellow", "talents-node-square-yellow",
    "talents-node-pvpflyout-mask",
}
-- /hind treedump  (1.9.0)
--
-- Read-only: how the Build tree measured the player's own talent tree -
-- per section, the nodes, the spacing unit it chose, rows and columns, and
-- the commonest vertical gaps. A live Preservation tree drew its class and
-- spec sections as one row; this shows the spacing that caused it.
function NS.TreeDump()
    local P = NS.Print or print
    local map = NS.TreeMap and NS.TreeMap()
    local split = NS.UI and NS.UI.SplitClusters
    if not (map and map.trees and map.trees[1] and split) then
        P("treedump: no talent tree to measure (open Build on your own spec)")
        return
    end
    -- SAVED FOR FIXTURES (1.9.1): each node's real coordinates and hero
    -- flag, under the spec's key in HindsightDB (account-wide), so real
    -- Blizzard trees - jitter and all - can become harness_tree fixtures.
    local key = NS.ResolveSpecKey and NS.ResolveSpecKey()
    if key and HindsightDB then
        local saved = {}
        for _, node in ipairs(map.trees[1].nodes or {}) do
            saved[#saved + 1] = { x = node.x, y = node.y, hero = node.isHero and true or false }
        end
        HindsightDB.treeDumps = HindsightDB.treeDumps or {}
        HindsightDB.treeDumps[key] = { nodes = saved, when = date and date("%Y-%m-%d") or nil }
        P(string.format("treedump: saved %d nodes for %s", #saved, key))
    end
    local clusters = split(map.trees[1])
    local names = { "class", "hero", "spec" }
    for gi, g in ipairs(clusters) do
        local ys, n = {}, 0
        for _, node in ipairs(map.trees[1].nodes) do
            if (node.group or 1) == gi then
                n = n + 1
                ys[#ys + 1] = node.y
            end
        end
        table.sort(ys)
        local freq, order = {}, {}
        for i = 2, #ys do
            local d = math.floor(ys[i] - ys[i - 1] + 0.5)
            if d > 0 then
                if not freq[d] then order[#order + 1] = d end
                freq[d] = (freq[d] or 0) + 1
            end
        end
        table.sort(order, function(a, b) return freq[a] > freq[b] or (freq[a] == freq[b] and a < b) end)
        local parts = {}
        for i = 1, math.min(6, #order) do
            parts[#parts + 1] = string.format("%dx%d", order[i], freq[order[i]])
        end
        P(string.format("treedump %s: %d nodes, unit x %s y %s, %.1f cols x %.1f rows; y gaps %s",
            names[gi] or tostring(gi), n, tostring(g.ux), tostring(g.uy),
            g.cols or 0, g.rows or 0, table.concat(parts, " ")))
    end
end

function NS.AtlasCheck()
    local P = NS.Print or print
    local get = C_Texture and C_Texture.GetAtlasInfo
    if not get then P("atlascheck: C_Texture.GetAtlasInfo is not available") return end
    P("atlascheck: talent-frame textures on this client")
    for _, name in ipairs(ATLAS_CANDIDATES) do
        local info = Call(get, name)
        if type(info) == "table" then
            P(string.format("  %-40s %sx%s", name, tostring(info.width), tostring(info.height)))
        else
            P(string.format("  %-40s missing", name))
        end
    end
end

function NS.TreeCheck(entryID)
    local P = NS.Print or print
    local cfg = C_ClassTalents and Call(C_ClassTalents.GetActiveConfigID)
    local SUB = Enum and Enum.TraitNodeType and Enum.TraitNodeType.SubTreeSelection
    P(string.format("treecheck: config %s, SubTreeSelection enum %s",
        tostring(cfg), tostring(SUB)))
    if not (cfg and C_Traits) then P("  no active talent config") return end
    local ci = Call(C_Traits.GetConfigInfo, cfg)
    local treeID = ci and ci.treeIDs and ci.treeIDs[1]
    local nodes = (treeID and Call(C_Traits.GetTreeNodes, treeID)) or {}
    P(string.format("  tree %s: %d nodes", tostring(treeID), #nodes))
    local selections, holder = 0, nil
    for _, nid in ipairs(nodes) do
        local info = Call(C_Traits.GetNodeInfo, cfg, nid)
        if type(info) == "table" then
            local isSel = SUB and info.type == SUB
            local has = false
            for _, e in ipairs(info.entryIDs or {}) do
                if e == entryID then has = true end
            end
            if has then holder = nid end
            if isSel then
                selections = selections + 1
                local parts = {}
                for _, e in ipairs(info.entryIDs or {}) do
                    local ei = Call(C_Traits.GetEntryInfo, cfg, e)
                    parts[#parts + 1] = string.format("%d->subtree %s", e,
                        tostring(ei and ei.subTreeID))
                end
                P(string.format("  selection node %d (visible %s): %s", nid,
                    tostring(info.isVisible), table.concat(parts, ", ")))
            end
        end
    end
    P(string.format("  selection nodes in the tree: %d", selections))
    if entryID then
        P(string.format("  entry %d is on node: %s", entryID, tostring(holder or "none in this tree")))
        local ei = Call(C_Traits.GetEntryInfo, cfg, entryID)
        if type(ei) == "table" then
            P(string.format("  entry %d: type %s, subtree %s, definition %s", entryID,
                tostring(ei.type), tostring(ei.subTreeID), tostring(ei.definitionID)))
        else
            P(string.format("  entry %d: the client knows no such entry", entryID))
        end
    end
    local aud = NS.lastEncodeAudit
    if aud then
        P(string.format("  last encode: %d unmatched, hero tree inferred: %s",
            #(aud.unmatched or {}), tostring(aud.subtreeInferred)))
    end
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
        (age == nil and "age unknown") or (age == 0 and "built today")
        or NS.Plural(age, "day") .. " old")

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
    -- NO HERO TALENTS YET IS NOT A FAILURE (2026-09-29). Hero talents
    -- unlock near max level; a levelling character has no tree, and the
    -- self test told every such player "Do not release". Below max level
    -- it is information (nil prints "--"); at max level a missing tree is
    -- still a real FAIL (harness_selftest_hero).
    local atMax, myLvl = true, nil
    if NS.AtMaxLevel then atMax, myLvl = NS.AtMaxLevel() end
    local heroLocked = (sub == nil) and (atMax == false)
    local lockedWhy = string.format("no hero talents yet - level %s", tostring(myLvl or "?"))
    if heroLocked then
        check(nil, "hero tree resolves", lockedWhy)
    else
        check(sub ~= nil, "hero tree resolves",
            string.format("%s (%s)", tostring(heroName or "unnamed"), tostring(sub)))
    end

    local buildKey = NS.CurrentBuildKey and NS.CurrentBuildKey()
    check(buildKey ~= nil and buildKey:find(":"), "build key formed", buildKey)

    local entries = NS.HeroEntrySet and NS.HeroEntrySet()
    local nEntries = 0
    for _ in pairs(entries or {}) do nEntries = nEntries + 1 end
    if heroLocked and nEntries == 0 then
        check(nil, "hero entry set built", lockedWhy)
    else
        check(nEntries > 0, "hero entry set built",
            nEntries .. " ids in your tree (entries + nodes)")
    end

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
        -- HOW the tree was established, on screen. Four routes reach
        -- this line and they are not equally strong: a declared subTree
        -- is the client's own answer, a build match is inference from
        -- talents, and "cast" is an argument from absence - no casts
        -- from the other tree were seen, which is weakest exactly on
        -- hero trees that modify existing spells instead of adding new
        -- ones. Someone reading a surprising finding should be able to
        -- see which one they got.
        local how = ({
            declared = "declared by the client",
            build = "inferred from talents",
            population = "counted from every sampled build's talents",
            cast = "inferred from casts - weakest of the routes",
        })[hero.confidence or ""] or "source not recorded"
        check(true, "reference is hero-specific",
            string.format("%s, %d parses  (%s)", tostring(hero.name),
                hero.samples or 0, how))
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
    -- Same question, same inputs as the comparison (2026-09-29): the
    -- pull goes in, so a proc the client cannot cast and the pull never
    -- cast is excluded here exactly as it is on the Execution tab. Only a
    -- pull on this spec counts as evidence.
    local castProf = (NS.CastProfile and NS.CastProfile()) or prof
    local samePull = lastPull
    if samePull and samePull.specKey and NS.CurrentSpecKey
       and samePull.specKey ~= NS.CurrentSpecKey() then
        samePull = nil
    end
    local otherTree, unexplained, biggest =
        NS.UnexplainedRefAbilities(castProf, samePull, heroSpells)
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

    -- THE RESCUE NEEDS A PULL ON THIS BUILD.
    --
    -- "Did this character cast it" is the strongest evidence here, and
    -- it reads lastPull.counts. When the last pull was recorded on a
    -- DIFFERENT spec or hero tree those counts describe someone else's
    -- rotation, so an ability missing from them proves nothing - and
    -- the check reported a hard FAIL for Void Volley, which the
    -- comparison itself lists in BOTH hero buckets for this spec. The
    -- data was fine; the evidence was unavailable.
    --
    -- The neighbouring check already says the last pull is on another
    -- build. Failing a release on the back of that is telling someone
    -- to fix data that is not broken, which is the same mistake the
    -- first version of this check made by counting all three
    -- categories together.
    --
    -- Unknown stays unknown: `--`, not a pass. Pull once on this build
    -- and the check has what it needs.
    -- The SAME rule the "last pull is on this build" check applies, so
    -- the two cannot disagree about whether the pull counts: no
    -- recorded buildKey is treated as a match, because pulls predating
    -- the field cannot be blamed for lacking it.
    local _bk = NS.CurrentBuildKey and NS.CurrentBuildKey()
    local pullMatches = (lastPull ~= nil)
        and ((not lastPull.buildKey) or lastPull.buildKey == _bk)
    if unexplained > 0 and not pullMatches then
        check(nil, "reference contains only this spec's abilities",
            string.format("%d unproven (largest %s at %.1f/min) - the last"
                .. " pull is on another build, so 'did you cast it' cannot"
                .. " be asked. Pull once on this build to settle it.",
                unexplained,
                tostring(biggest and (NS.SpellName and NS.SpellName(biggest[1])
                    or biggest[1])), biggest and biggest[2] or 0))
    else
    local verdict = NS.RefCheckVerdict(unexplained)
    local bigName = tostring(biggest and (NS.SpellName and NS.SpellName(biggest[1])
        or biggest[1]))
    if verdict == "minor" then
        -- Shown, not scored: a proc or a talent not taken. Reported, not
        -- failed - one proc is not a wrong reference.
        check(nil, "reference contains only this spec's abilities",
            string.format("%d shown, not compared (largest %s at %.1f/min) - a"
                .. " proc or a talent you did not take", unexplained, bigName,
                biggest and biggest[2] or 0))
    else
    check(unexplained == 0, "reference contains only this spec's abilities",
            unexplained == 0
                and string.format("clean (%d from the other hero tree)", otherTree)
                or string.format("%d unexplained, largest %s at %.1f/min",
                    unexplained, bigName, biggest and biggest[2] or 0))
    end
    end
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
    --
    -- THE PULL THE PANELS ARE USING, not the last one anywhere.
    --
    -- Pulls are stored per encounter now, so the tabs read the pull for
    -- the SELECTED fight and show an empty state when there is none.
    -- This check still read the global slot, so it reported "Entombed
    -- Sentinels, 85 casts - not Ula'tek, so rates are reported
    -- unscored" while Ula'tek's panels were describing something else
    -- entirely. A self test that describes a different object than the
    -- screen is worse than no self test: it is confidently wrong.
    --
    -- The "not <encounter>" branch below is kept for the case where a
    -- pull's stored label disagrees with the selected encounter's name,
    -- which still happens on a key run.
    local lp = NS.SelectedPull and NS.SelectedPull()
    if not lp then
        local sel0 = NS.SelectedEncounter and NS.SelectedEncounter()
        local head0 = NS.NoPullText and NS.NoPullText(sel0)
            or "No pull recorded yet."
        check(nil, "last pull is on this build",
            (head0:gsub("^%u", string.lower):gsub("%.$", "")))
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
                        "  - not %s, so rates are reported, not compared",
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
    -- THIS VERSION'S errors fail the check; older ones are reported.
    --
    -- The list persists in SavedVariables and nothing clears it, so
    -- after the 1.8.6 hotfix every player who had played 1.8.4 or 1.8.5
    -- would have seen this check fail on the NS.Guard error the update
    -- had just fixed - "update and it's still broken", from the one
    -- check they are told to run.
    local errs, older = NS.CurrentErrors()
    check(#errs == 0, "no internal errors recorded",
        (#errs == 0 and "none" or (#errs .. " - see /mmdebug errors"))
        .. (older > 0 and string.format(" (%d from older versions, ignored)",
            older) or ""))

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
