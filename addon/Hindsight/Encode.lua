-- Hindsight Encode.lua
--
-- Warcraft Logs stores the build but not an import string - their site
-- builds the string in the browser. So we build it here, from the logged
-- talent list plus the tree layout the client already knows.
--
-- The format is Blizzard's, and so is the bit-stream writer (ExportUtil),
-- which is what their own talent UI uses. That leaves one risk: getting
-- the field order wrong. /hind encode settles it by encoding YOUR current
-- build and comparing byte-for-byte with C_Traits.GenerateImportString.
-- If those match, the encoder agrees with Blizzard's serialiser FOR THE
-- CURRENTLY ACTIVE CONFIGURATION. That is strong evidence, not proof:
-- it says nothing about other classes, other hero trees, rank
-- combinations this character does not have, or a future serialisation
-- revision. Which is exactly why the check re-runs after every client
-- build and disables the feature on mismatch.

local ADDON_NAME, NS = ...

local BIT_VERSION, BIT_SPEC, BIT_RANK = 8, 16, 6

local Call = NS.Call   -- shared helper, defined in Theme.lua

-- The client owns this number and increments it when the serialisation
-- algorithm changes. Reading the global (or falling back to a hardcoded
-- 2) means shipping a stale version byte the day Blizzard revises the
-- format - and a stale version byte is exactly the kind of failure that
-- produces a plausible-looking but wrong import string.
local function SerializationVersion()
    local v = Call(C_Traits and C_Traits.GetLoadoutSerializationVersion)
    if type(v) == "number" and v > 0 then return v end
    if type(LOADOUT_SERIALIZATION_VERSION) == "number" then
        return LOADOUT_SERIALIZATION_VERSION
    end
    return 2
end


-- Transcribed from Blizzard's ClassTalentImportExportMixin:WriteLoadoutContent.
--
-- The field I was missing is isNodePurchased, written as its own bit
-- between selection and the partial-rank flag. Granted talents are
-- selected but not purchased, so they write 1,0 and stop - whereas I was
-- writing a partial-rank flag for them, which desynced every later node.
-- Choice nodes also include SubTreeSelection (the hero picker).
--
-- entries[entryID] = ranksPurchased for that node.
function NS.EncodeLoadout(entries, grantedNodes)
    if not (ExportUtil and ExportUtil.MakeExportDataStream) then
        return nil, "ExportUtil unavailable"
    end
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local cfg = configID and Call(C_Traits and C_Traits.GetConfigInfo, configID)
    if type(cfg) ~= "table" then return nil, "no talent config" end

    local specIdx = Call(GetSpecialization)
    local specID = specIdx and Call(GetSpecializationInfo, specIdx)
    local treeID = cfg.treeIDs and cfg.treeIDs[1]
    if not (specID and treeID) then return nil, "no spec or tree" end
    -- Everything below encodes treeIDs[1] only. Today that is the whole
    -- build; if a patch ever splits hero trees into a second treeID this
    -- would silently emit half a loadout, so fail loudly instead.
    if cfg.treeIDs[2] then
        return nil, "config has multiple trees; encoder only handles one"
    end

    local stream = ExportUtil.MakeExportDataStream()
    stream:AddValue(BIT_VERSION, SerializationVersion())
    stream:AddValue(BIT_SPEC, specID)
    local hash = Call(C_Traits.GetTreeHash, treeID)
    if type(hash) == "table" then
        for _, b in ipairs(hash) do stream:AddValue(8, b) end
    else
        for _ = 1, 16 do stream:AddValue(8, 0) end
    end

    local SELECTION = Enum and Enum.TraitNodeType and Enum.TraitNodeType.Selection
    local SUBTREE = Enum and Enum.TraitNodeType and Enum.TraitNodeType.SubTreeSelection

    local nodes = Call(C_Traits.GetTreeNodes, treeID) or {}

    -- The audit is how a "3 points unused" import gets diagnosed in the
    -- field: entries that matched no node, nodes written below max rank,
    -- rank-split entries folded into their node, and whether the
    -- hero-tree choice had to be inferred. /hind debug prints it.
    local audit = { unmatched = {}, partial = {}, folded = {}, matched = 0,
                    subtreeInferred = false }
    local consumed = {}

    -- ---- Phase 1: read every node once; index entries by spell -------
    -- WCL represents a multi-rank talent as one record PER RANK with
    -- sequential entryIDs (observed: Shadow of Nathreza 136981/136982
    -- alongside a matched base at rank 1, on a 4-rank node). Only the
    -- base ID exists in the client tree, so the extra records must be
    -- folded back into their node by spell identity.
    local nodeInfos, heroTaken, spellNode = {}, {}, {}
    local function entrySpell(entryID)
        local ei = Call(C_Traits.GetEntryInfo, configID, entryID)
        local di = ei and ei.definitionID
            and Call(C_Traits.GetDefinitionInfo, ei.definitionID)
        return di and (di.spellID or di.overriddenSpellID), ei
    end
    for _, nodeID in ipairs(nodes) do
        local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
        nodeInfos[nodeID] = info
        if type(info) == "table" then
            for idx, entryID in ipairs(info.entryIDs or {}) do
                if info.subTreeID and entries[entryID] then
                    heroTaken[info.subTreeID] = true
                end
                local sp = entrySpell(entryID)
                if sp and not spellNode[sp] then
                    spellNode[sp] = { node = nodeID, idx = idx }
                end
            end
        end
    end

    -- ---- Phase 2: resolve supplied entries onto nodes ----------------
    local nodeRanks, nodeIdx = {}, {}
    for _, nodeID in ipairs(nodes) do
        local info = nodeInfos[nodeID]
        if type(info) == "table" then
            for idx, entryID in ipairs(info.entryIDs or {}) do
                local r = entries[entryID]
                if r == true then
                    -- rank unknown: a finished top-parse build maxes what
                    -- it takes; assume maxRanks rather than leak a point
                    r = (info.maxRanks or 1)
                end
                if r and r > 0 then
                    nodeRanks[nodeID], nodeIdx[nodeID] = r, idx
                    consumed[entryID] = true
                    break
                end
            end
        end
    end

    -- Phase 2b: fold rank-split leftovers into their node by spell.
    -- Each extra record adds its ranks, capped at the node's maxRanks.
    for entryID, r in pairs(entries) do
        if not consumed[entryID] then
            local sp = entrySpell(entryID)
            local tgt = sp and spellNode[sp]
            if tgt then
                local maxR = (nodeInfos[tgt.node] and nodeInfos[tgt.node].maxRanks) or 1
                local add = (r == true) and 1 or (tonumber(r) or 1)
                nodeRanks[tgt.node] = math.min(maxR, (nodeRanks[tgt.node] or 0) + add)
                nodeIdx[tgt.node] = nodeIdx[tgt.node] or tgt.idx
                consumed[entryID] = true
                table.insert(audit.folded, entryID)
            end
        end
    end

    -- Phase 2c: recover a lost hero-tree choice. A log's talent list
    -- never includes the sub-tree SELECTION node (it costs no point);
    -- if the supplied entries clearly live in one of its sub-trees,
    -- select it. Never fires on the verify path - local entries always
    -- include the choice node.
    for _, nodeID in ipairs(nodes) do
        local info = nodeInfos[nodeID]
        local granted = grantedNodes and grantedNodes[nodeID]
        if type(info) == "table" and SUBTREE and info.type == SUBTREE
           and not nodeRanks[nodeID] and not granted then
            for idx, entryID in ipairs(info.entryIDs or {}) do
                local _, ei = entrySpell(entryID)
                if type(ei) == "table" and ei.subTreeID and heroTaken[ei.subTreeID] then
                    nodeRanks[nodeID], nodeIdx[nodeID] = 1, idx
                    audit.subtreeInferred = true
                    break
                end
            end
        end
    end

    -- ---- Phase 3: write the stream -----------------------------------
    for _, nodeID in ipairs(nodes) do
        local info = nodeInfos[nodeID]
        local ranks = nodeRanks[nodeID] or 0
        local entryIndex = nodeIdx[nodeID]
        local granted = grantedNodes and grantedNodes[nodeID] or false
        local isSubTree = info and SUBTREE and info.type == SUBTREE or false
        local purchased = ranks > 0
        local selected = granted or purchased
        if purchased then audit.matched = audit.matched + 1 end

        stream:AddValue(1, selected and 1 or 0)
        if selected then
            stream:AddValue(1, purchased and 1 or 0)
            if purchased then
                local maxRanks = (info and info.maxRanks) or 1
                local partial = ranks ~= maxRanks
                stream:AddValue(1, partial and 1 or 0)
                if partial then
                    stream:AddValue(BIT_RANK, ranks)
                    table.insert(audit.partial,
                        { node = nodeID, ranks = ranks, max = maxRanks })
                end

                local isChoice = info and ((SELECTION and info.type == SELECTION)
                    or isSubTree) or false
                stream:AddValue(1, isChoice and 1 or 0)
                if isChoice then
                    local ei = entryIndex or 1
                    if ei < 1 or ei > 4 then return nil, "choice index out of range" end
                    stream:AddValue(2, ei - 1)
                end
            end
        end
    end

    -- Entries the caller supplied that matched nothing anywhere. PvP
    -- talents from a log land here harmlessly; a PvE talent landing here
    -- is the import's missing point.
    for entryID in pairs(entries) do
        if not consumed[entryID] then
            table.insert(audit.unmatched, entryID)
        end
    end
    table.sort(audit.unmatched)

    return stream:GetExportString(), nil, audit
end

-- Best-effort readable label for a trait entry, for audit output.
function NS.EntryLabel(entryID)
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local ei = configID and Call(C_Traits.GetEntryInfo, configID, entryID)
    local di = ei and ei.definitionID
        and Call(C_Traits.GetDefinitionInfo, ei.definitionID)
    local sid = di and (di.spellID or di.overriddenSpellID)
    local nm = sid and Call(C_Spell and C_Spell.GetSpellName, sid)
    return nm and string.format("%s (%d)", nm, entryID)
        or ("entry " .. entryID)
end

-- Purchased ranks only. NS.MyTalents() deliberately includes granted
-- talents so the build comparison is accurate, but the export format
-- treats those as unselected, so encoding needs its own view.
function NS.PurchasedEntries()
    local out, granted = {}, {}
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local cfg = configID and Call(C_Traits and C_Traits.GetConfigInfo, configID)
    if type(cfg) ~= "table" then return out end
    for _, treeID in ipairs(cfg.treeIDs or {}) do
        for _, nodeID in ipairs(Call(C_Traits.GetTreeNodes, treeID) or {}) do
            local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
            if type(info) == "table" then
                local purchased = info.ranksPurchased or 0
                local active = info.activeRank or 0
                if purchased > 0 then
                    local ae = info.activeEntry
                    if ae and ae.entryID then out[ae.entryID] = purchased end
                elseif (active - purchased) > 0 then
                    -- granted: selected in the export, but not purchased
                    granted[nodeID] = true
                end
            end
        end
    end
    return out, granted
end

-- Encode what the player currently has, and compare with Blizzard's own
-- output. Any mismatch means our field order is wrong, and we should not
-- be handing anyone a string.
-- Dump every field of the first selected nodes and their entries. Two
-- attempts at maxRanks have both come back nil, so stop guessing field
-- names and print what is actually there.
local function DumpTable(label, t, indent)
    indent = indent or "    "
    if type(t) ~= "table" then
        print(indent .. label .. " = " .. tostring(t))
        return
    end
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    print(indent .. label .. ":")
    for _, k in ipairs(keys) do
        local v = t[k]
        if type(v) == "table" then
            local n = 0
            for _ in pairs(v) do n = n + 1 end
            print(indent .. "  " .. k .. " = <table:" .. n .. ">")
        else
            print(indent .. "  " .. k .. " = " .. tostring(v))
        end
    end
end

function NS.DumpNodes(count)
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local cfg = configID and Call(C_Traits and C_Traits.GetConfigInfo, configID)
    if type(cfg) ~= "table" then
        NS.Print("no talent config")
        return
    end
    local treeID = cfg.treeIDs and cfg.treeIDs[1]
    NS.Print("configID=" .. tostring(configID) .. " treeID=" .. tostring(treeID))

    local shown = 0
    for idx, nodeID in ipairs(Call(C_Traits.GetTreeNodes, treeID) or {}) do
        local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
        if type(info) == "table" and (info.ranksPurchased or 0) > 0 then
            shown = shown + 1
            print(string.format("--- node #%d id=%s ---", idx, tostring(nodeID)))
            DumpTable("nodeInfo", info)

            local ae = info.activeEntry
            if type(ae) == "table" then DumpTable("activeEntry", ae) end

            local eid = ae and ae.entryID
            if eid then
                -- try both call signatures; one of them is wrong
                local withCfg = Call(C_Traits.GetEntryInfo, configID, eid)
                local without = Call(C_Traits.GetEntryInfo, eid)
                DumpTable("GetEntryInfo(configID, entryID)", withCfg)
                DumpTable("GetEntryInfo(entryID)", without)
            end
            if shown >= (count or 2) then break end
        end
    end
    if shown == 0 then NS.Print("no purchased nodes found") end
end

-- The node values are right (ranksPurchased=1, maxRanks=1) but Blizzard's
-- stream disagrees with the format I assumed, so stop reasoning about it:
-- the correct output is known, so try every plausible layout and see which
-- one reproduces it exactly.
local VARIANTS = {}
do
    -- "partial=always" scoring better than "partial=max" means the bit
    -- after selection is set even at full ranks, so either ranks are
    -- written unconditionally or there is a field I am not writing.
    for _, granted in ipairs({ false, true }) do
        for _, order in ipairs({ "partial-choice", "choice-partial" }) do
            for _, partialRule in ipairs({ "max", "totalMax", "never", "always" }) do
                for _, choiceRule in ipairs({ "type", "count" }) do
                    for _, ranksMode in ipairs({ "flagged", "always", "none" }) do
                        for _, extraBit in ipairs({ "none", "zero", "one", "granted" }) do
                            VARIANTS[#VARIANTS + 1] = {
                                granted = granted, order = order,
                                partialRule = partialRule, choiceRule = choiceRule,
                                ranksMode = ranksMode, extraBit = extraBit,
                            }
                        end
                    end
                end
            end
        end
    end
end

local function EncodeVariant(v)
    if not (ExportUtil and ExportUtil.MakeExportDataStream) then return nil end
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local cfg = configID and Call(C_Traits and C_Traits.GetConfigInfo, configID)
    if type(cfg) ~= "table" then return nil end
    local specIdx = Call(GetSpecialization)
    local specID = specIdx and Call(GetSpecializationInfo, specIdx)
    local treeID = cfg.treeIDs and cfg.treeIDs[1]
    if not (specID and treeID) then return nil end

    local stream = ExportUtil.MakeExportDataStream()
    stream:AddValue(BIT_VERSION, SerializationVersion())
    stream:AddValue(BIT_SPEC, specID)
    local hash = Call(C_Traits.GetTreeHash, treeID)
    if type(hash) == "table" then
        for _, b in ipairs(hash) do stream:AddValue(8, b) end
    end

    local SELECTION = Enum and Enum.TraitNodeType and Enum.TraitNodeType.Selection
    for _, nodeID in ipairs(Call(C_Traits.GetTreeNodes, treeID) or {}) do
        local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
        if type(info) == "table" then
            local purchased = info.ranksPurchased or 0
            local activeRank = info.activeRank or 0
            local selected = (purchased > 0)
                or (v.granted and activeRank > 0)
            stream:AddValue(1, selected and 1 or 0)
            if selected then
                local ranks = purchased > 0 and purchased or activeRank
                local maxR = (v.partialRule == "totalMax" and info.totalMaxRanks)
                    or info.maxRanks or 1
                local partial
                if v.partialRule == "never" then partial = false
                elseif v.partialRule == "always" then partial = true
                else partial = (ranks ~= maxR) end

                local isChoice
                if v.choiceRule == "type" then
                    isChoice = SELECTION and info.type == SELECTION
                else
                    isChoice = (info.entryIDs and #info.entryIDs > 1) or false
                end
                local choiceIdx = 1
                if isChoice then
                    for i, eid in ipairs(info.entryIDs or {}) do
                        if info.activeEntry and info.activeEntry.entryID == eid then
                            choiceIdx = i
                            break
                        end
                    end
                end

                if v.extraBit == "zero" then stream:AddValue(1, 0)
                elseif v.extraBit == "one" then stream:AddValue(1, 1)
                elseif v.extraBit == "granted" then
                    stream:AddValue(1, (purchased == 0 and activeRank > 0) and 1 or 0)
                end

                local function writePartial()
                    if v.ranksMode == "none" then
                        stream:AddValue(1, partial and 1 or 0)
                    elseif v.ranksMode == "always" then
                        stream:AddValue(1, partial and 1 or 0)
                        stream:AddValue(BIT_RANK, ranks)
                    else
                        stream:AddValue(1, partial and 1 or 0)
                        if partial then stream:AddValue(BIT_RANK, ranks) end
                    end
                end
                local function writeChoice()
                    stream:AddValue(1, isChoice and 1 or 0)
                    if isChoice then stream:AddValue(2, choiceIdx - 1) end
                end
                if v.order == "partial-choice" then writePartial() writeChoice()
                else writeChoice() writePartial() end
            end
        end
    end
    return stream:GetExportString()
end

function NS.FindFormat()
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    local target = configID and Call(C_Traits.GenerateImportString, configID)
    if not target then
        NS.Print("cannot read Blizzard's string to compare against")
        return
    end
    -- 384 layouts x a full node-tree walk with two pcall-wrapped
    -- C_Traits calls per node is ~80,000 protected calls. Done in one
    -- frame that is a multi-second hang and a plausible disconnect, so
    -- the search yields: a handful of layouts per frame, sub-second
    -- total, and the client keeps rendering.
    NS.Print(string.format("searching %d layouts...", #VARIANTS))
    local i, best, bestLen = 0, nil, -1
    local PER_FRAME = 8
    local function step()
        for _ = 1, PER_FRAME do
            i = i + 1
            local v = VARIANTS[i]
            if not v then
                NS.Print(string.format("no exact match. closest got %d chars:", bestLen))
                if best then
                    print(string.format("   granted=%s order=%s partial=%s choice=%s ranks=%s extra=%s",
                        tostring(best.granted), best.order, best.partialRule,
                        best.choiceRule, best.ranksMode, best.extraBit))
                end
                HindsightDB.encoderOK = false
                return
            end
            local ok, out = pcall(EncodeVariant, v)
            if ok and out then
                if out == target then
                    NS.Print(string.format(
                        "|cff3ddc84MATCH|r granted=%s order=%s partial=%s choice=%s",
                        tostring(v.granted), v.order, v.partialRule, v.choiceRule)
                        .. string.format(" ranks=%s extra=%s", v.ranksMode, v.extraBit))
                    HindsightDB.format = v
                    HindsightDB.encoderOK = true
                    return
                end
                local common = 0
                for c = 1, math.min(#target, #out) do
                    if target:sub(c, c) ~= out:sub(c, c) then break end
                    common = c
                end
                if common > bestLen then best, bestLen = v, common end
            end
        end
        C_Timer.After(0, step)
    end
    step()
end

function NS.VerifyEncoder()
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    if not configID then
        NS.Print("no active talent config")
        return false
    end
    local theirs = Call(C_Traits.GenerateImportString, configID)
    if not theirs then
        NS.Print("C_Traits.GenerateImportString unavailable - cannot verify")
        return false
    end

    local mine, granted = NS.PurchasedEntries()
    local ours, err = NS.EncodeLoadout(mine, granted)
    if not ours then
        NS.Print("encoder failed: " .. tostring(err))
        return false
    end

    if ours == theirs then
        NS.Print("|cff3ddc84encoder verified|r - our string matches Blizzard's exactly")
        HindsightDB.encoderOK = true
        return true
    end
    local common = 0
    for i = 1, math.min(#theirs, #ours) do
        if theirs:sub(i, i) ~= ours:sub(i, i) then break end
        common = i
    end
    NS.Print("|cffb3b8c5encoder: the string this builds does not match what the"
        .. " client generates, so import strings are disabled for now."
        .. " Pre-generated loadout strings (--loadouts) still work.|r")
    -- Through NS.Print, not the global. The login check silences
    -- NS.Print while verifying; these three bypassed it and printed six
    -- lines of unattributed base64 into chat every session on any client
    -- where the encoder genuinely fails.
    NS.Print(string.format("  first %d chars match (~%d bits)", common, common * 6))
    NS.Print("  blizzard:  " .. theirs:sub(1, 60))
    NS.Print("  hindsight: " .. ours:sub(1, 60))
    HindsightDB.encoderOK = false
    return false
end

-- The build a top parse actually killed with, as a pasteable string.
-- The build from the actual kill, encoded locally. Warcraft Logs stores
-- the talents but no import string, so this reproduces what their website
-- generates in the browser - now verified byte for byte against
-- C_Traits.GenerateImportString.
function NS.TopBuildString()
    -- HeroProfile, not MyProfile. The comparison above this string is
    -- hero-segmented; the string itself was not, so a Voidweaver could
    -- be handed an Archon build under a heading saying the reference
    -- was Voidweaver. If the bucket carries no build of its own we
    -- return nothing rather than falling back to the spec-wide one -
    -- an import string from the wrong tree is worse than no button.
    local prof, hero
    if NS.HeroProfile then prof, _, hero = NS.HeroProfile() end
    if not prof then prof = NS.MyProfile() end
    if prof and not prof.topBuild and hero
        and hero.mode ~= "unsegmented" then
        return nil, "no reference build for this hero tree yet"
    end
    if not prof or not prof.topBuild then return nil end
    if HindsightDB.encoderOK == false then return nil end

    local entries = {}
    for _, t in ipairs(prof.topBuild) do
        if t.e then entries[t.e] = t.r or 1 end
    end

    -- Granted nodes are not in the log's talent list, because nobody
    -- spent a point on them - but the export still marks them selected.
    -- Take them from this character's own tree, since a granted node is
    -- granted for everyone of the spec.
    local _, granted = NS.PurchasedEntries()

    local str, err, audit = NS.EncodeLoadout(entries, granted)
    NS.lastEncodeAudit = audit
    if not str then return nil, err end
    return str, prof.topBuildSource, (hero and hero.name)
end
