-- Blueprint Rotation.lua
--
-- Records your casts during an encounter and compares them against what
-- the top parses for your spec actually did: the opener sequence, how
-- often each ability goes out, and how much of the fight you spent not
-- casting.
--
-- What this deliberately does NOT claim: that a difference cost you DPS.
-- Procs are only partly visible to addons, so a divergence may have a
-- reason we cannot see. The card says where you differ, not who is right.

local ADDON_NAME, NS = ...

-- bumped whenever the comparison logic changes, so /bp version can tell
-- you whether the file you think you installed is the one that loaded
-- (no per-file version: see the note in UI.lua - the TOC is the one
-- source of truth for what build this is)

local OPENER_LEN = 24        -- slots recorded per pull
local OPENER_SHOW = 15       -- slots rendered (window and chat use the same cut)
local DEAD_GCD = 2.0

local Call = NS.Call   -- shared helper, defined in Theme.lua

local function Secret(v) return issecretvalue and v ~= nil and issecretvalue(v) end

-- ============================================================
-- Spell identity
-- ============================================================
-- Some abilities replace others while a cooldown is active - Malefic
-- Grasp stands in for Drain Soul during Summon Darkglare - so the raw
-- ids differ for what is the same button. Comparing them directly
-- reports a difference that does not exist. WoW exposes the base spell
-- at runtime, so no curated list is needed for the common case.
NS.SpellEquivalents = NS.SpellEquivalents or {}   -- [same-action ID] = comparison ID

-- Spell identity has two different questions, and treating them as one is
-- how Execution ends up making confident but false claims:
--
--   SAME_ACTION  = two IDs represent the same player decision for
--                  comparison purposes (e.g. Mind Flay / Insanity).
--   REPLACEMENT  = one spell replaces another in the UI/state, but the
--                  two actions remain semantically distinct (e.g. entering
--                  Voidform vs casting Void Volley).
--
-- Only SAME_ACTION relationships are allowed to affect Canon().
-- REPLACEMENT relationships are diagnostics: when one side records one
-- ID and the other side records its replacement, Hindsight excludes that
-- evidence instead of pretending the two actions are interchangeable.
-- This is deliberately conservative until we have client-side evidence
-- for how a replacement is actually reported.
NS.AbilityRelations = NS.AbilityRelations or {}
NS.AbilityRelations.sameAction = NS.AbilityRelations.sameAction or {}
NS.AbilityRelations.replacement = NS.AbilityRelations.replacement or {}
-- PRESSED_VIA: [raw id] = the pressable id whose button cast it.
-- Answers "is this cast a press the player made" and NOTHING else. It
-- never reaches Canon(), so it never decides which row a cast lands in.
-- Every spell id is its own action (2026-09-27): Mind Flay: Insanity is
-- compared as Mind Flay: Insanity, and this table is only how the
-- castability filter knows it was pressed on the Mind Flay button.
NS.AbilityRelations.pressedVia = NS.AbilityRelations.pressedVia or {}

-- Rule 2: an ability the field uses at most this many times in a pull of
-- this length is compared in uses per fight, not per minute. Covers
-- cooldowns and 3-minute trinkets; Divine Toll at ~8 a fight stays a rate.
NS.PER_FIGHT_MAX = 6
-- The smallest spread a per-fight row is judged against: one whole use.
NS.PER_FIGHT_FLOOR = 1

-- RULE 3: SHOWN, NEVER SCORED (2026-09-27). Interrupts, taunts and
-- movement are decided by raid assignments and positioning, which an
-- addon cannot see. Every id here is verified for 12.1: from the 12.1
-- trait data (build 69497) by name, or named by Warcraft Logs in a
-- validate_logs.py report. Ids that could not be verified - Kick,
-- Pummel, most taunts - are NOT guessed; they still pass through the
-- contextual and variable rules, and a validation report can confirm
-- them for this list.
NS.SITUATIONAL = NS.GameLists.situational   -- its entries: GameLists.lua (task 16)

function NS.RegisterAbilityRelation(a, b, kind, label)
    a, b = tonumber(a), tonumber(b)
    if not a or not b then return end
    if kind == "same_action" then
        NS.AbilityRelations.sameAction[a] = b
        NS.SpellEquivalents[a] = b
    elseif kind == "replacement" then
        NS.AbilityRelations.replacement[a] = b
    elseif kind == "pressed_via" then
        NS.AbilityRelations.pressedVia[a] = b
    end
end

function NS.AbilityRelation(a, b)
    a, b = tonumber(a), tonumber(b)
    if not a or not b or a == b then return nil end
    if NS.AbilityRelations.sameAction[a] == b
        or NS.AbilityRelations.sameAction[b] == a then
        return "same_action"
    end
    if NS.AbilityRelations.replacement[a] == b
        or NS.AbilityRelations.replacement[b] == a then
        return "replacement"
    end
    return nil
end

-- Buttons that cast a different id than the one in the spellbook, for
-- the aura-driven cases the client does not answer GetBaseSpell for.
-- PRESSED_VIA, not SAME_ACTION (2026-09-27): each id is still its own
-- row. These only tell the castability filter that the raw id was a
-- press, so it is counted instead of discarded as a proc.
NS.RegisterAbilityRelation(450983, 8092, "pressed_via") -- Void Blast on Mind Blast
NS.RegisterAbilityRelation(391403, 15407, "pressed_via") -- Mind Flay: Insanity on Mind Flay
-- Glacial Spike -> Frostbolt. Icicles (1246832) reads: "Upon generating
-- 5 Icicles, Frostbolt upgrades to Glacial Spike for its next cast." So
-- 199786 is not a talent a player has or lacks - it is one button under
-- two ids depending on stack state, which is why IsPlayerSpell(199786)
-- is false for every Frost Mage including the ten in the reference who
-- cast it 3.5 times a minute.
--
-- Found because the self test failed honestly: "1 unexplained, largest
-- Glacial Spike at 3.5/min". It was unexplained - no Glacial Spike
-- entry exists anywhere in trait_data.inc, so neither the replacement
-- pairs nor the choice nodes could account for it.
NS.RegisterAbilityRelation(199786, 116, "pressed_via") -- Glacial Spike on Frostbolt

-- THIS LIST IS HAND-MAINTAINED AND INCOMPLETE, and saying so is the
-- point. Aura-driven overrides live nowhere in the game data the
-- generator reads: id_replace_spell covers talents replacing baseline
-- abilities, id_override_spell covers a talent's id differing from its
-- cast id, and neither describes "this button becomes that button while
-- a buff is up". Each entry below was found the same way - a spec
-- reported an unexplained ability and someone read the tooltip.
--
-- So the absence of a spec here means nobody has hit it yet, NOT that
-- the spec has none. Treat a new "unexplained" in the self test as a
-- candidate for this list rather than as a defect.

-- Replacement relationships are intentionally NOT folded into Canon().
-- Voidform is the state/activation; Void Volley is the replacement action.
-- If the client and WCL report these under different IDs, that mismatch is
-- surfaced and excluded from scoring rather than silently merging distinct
-- actions.
NS.RegisterAbilityRelation(228260, 1242173, "replacement")

-- SHIPPED TALENT REPLACEMENTS, from the game's own trait data.
--
-- SpecData carries every "this talent stands in for that baseline
-- ability" pair the client data declares, keyed by Class:Spec -
-- Shimmer for Blink, Impending Victory for Victory Rush, Devastator
-- for Devastate. Sixty of them at build 12.1.0.69497.
--
-- REGISTERED AS REPLACEMENT, NEVER AS SAME_ACTION, and the distinction
-- is the whole design. Void Blast reported as Smite is ONE player, one
-- loadout, one press arriving under two ids - a measurement artefact,
-- safe to fold. Shimmer against Blink is TWO players who chose
-- differently. Folding the second would tell someone their rates match
-- when they are not pressing the same button, and leaving it unlinked
-- tells them they "never cast Shimmer" - true, useless, and it reads
-- as an accusation about their hands when it is a talent node.
--
-- The replacement relation gives the third answer: the field casts
-- Shimmer 3.1/min, you have Blink in that slot. IdentityMismatches
-- surfaces exactly that and suppresses both ids from scoring, which is
-- what this data was fetched for.
--
-- Checked before shipping: not one of the five runtime-override pairs
-- the addon actually had to fix appears in this table. It is talent
-- choices, start to finish. The runtime probe stays for the rest.
--
-- The file also carries `override` pairs - where a talent's own spell
-- id is not the id that gets cast. Those are an identity fact and they
-- are the answer to "can this character cast the reference's ability"
-- when IsPlayerSpell says no, which Core.lua records as a live gap
-- against Void Volley. They are NOT registered here: nothing reads
-- castability from a relation table, and registering them as
-- same_action would fold ids on the strength of a use case that does
-- not exist yet. They stay in the data until something needs them.
function NS.RegisterShippedRelations()
    local meta = NS.ReferenceMeta
    local all = meta and meta.spellRelations
    if type(all) ~= "table" then return 0 end
    -- Locale-independent, same resolver MyProfile uses. A localized key
    -- would match nothing and report zero with no error.
    local key = NS.ResolveSpecKey and NS.ResolveSpecKey()
    local mine = key and all[key]
    if type(mine) ~= "table" then return 0 end
    local n, c = 0, 0
    for _, pair in ipairs(mine.replacement or {}) do
        local a, b = tonumber(pair[1]), tonumber(pair[2])
        if a and b and a ~= b then
            NS.RegisterAbilityRelation(a, b, "replacement")
            n = n + 1
        end
    end
    -- CHOICE-NODE ALTERNATIVES. Two abilities on one talent node, pick
    -- one. Frost Mage's Blizzard is two spell ids, both named Blizzard,
    -- and a live reference carried both at 0.8 and 1.9 casts a minute -
    -- so the field's usage was split across two rows, each understating
    -- it, and one read as "you are missing 1.9/min" to whoever picked
    -- the other. Neither id declares a replacement or an override;
    -- nothing the client or the trait data's relation fields say could
    -- have caught it. The node says it.
    --
    -- Registered as REPLACEMENT for the same reason the talent
    -- replacements are: it is a build difference. Folding two options
    -- of a choice node would report matching rates for two different
    -- buttons.
    --
    -- Counted separately because they are a different fact, and a
    -- single total would hide which one is missing when one list is
    -- empty.
    for _, pair in ipairs(mine.choice or {}) do
        local a, b = tonumber(pair[1]), tonumber(pair[2])
        if a and b and a ~= b then
            NS.RegisterAbilityRelation(a, b, "replacement")
            c = c + 1
        end
    end
    NS._shippedRelations, NS._shippedChoices = n, c
    return n, c
end

local canonCache = {}
-- Pinning a spell changes every answer Canon has already given, and the
-- cache would go on serving the old fold until a reload. A setting that
-- appears to do nothing until you log out is a setting people conclude
-- is broken.
function NS.ResetCanon()
    canonCache = {}
    if NS.CanonOwn then NS.CanonOwn = {} end
    if NS.CanonFrom then NS.CanonFrom = {} end
end
-- What folded into what. Canon() maps a spell to its base, which is
-- right for MATCHING and wrong for LABELLING: a Shadow Priest presses
-- Mind Flay (15407), whose base spell is Smite (585), so every one of
-- their casts was displayed as "Smite" - an ability they have never
-- pressed in their life. The comparison was correct and the label was a
-- lie, which is the worst combination for trust.
NS.CanonFrom = NS.CanonFrom or {}
-- base id -> the variant THIS character casts. Authoritative for
-- labelling, because it comes from their own cast log.
NS.CanonOwn = NS.CanonOwn or {}

-- Identity is not a property of a spell id alone. Canon() folds through
-- C_Spell.GetBaseSpell, which reflects THIS character's override chain -
-- and the reference profile's ids were recorded from other players with
-- other talents. So the same reference id can canonicalise differently
-- for two readers, and the player path and reference path only meet at
-- the same semantic identity when both builds happen to agree.
--
-- The three built-in relations below patch the cases we know about. What
-- follows lets a player register the ones we do not, without waiting for
-- a patch, and makes the fold auditable so a wrong answer can be seen
-- rather than guessed at.
function NS.UserRelations()
    HindsightDB = HindsightDB or {}
    HindsightDB.relations = HindsightDB.relations or {}
    return HindsightDB.relations
end

-- Replay saved relations over the built-in table. Called at login and
-- again whenever the player edits one.
function NS.ApplyUserRelations()
    for key, kind in pairs(NS.UserRelations()) do
        local a, b = tostring(key):match("^(%d+):(%d+)$")
        if a and b then
            NS.RegisterAbilityRelation(tonumber(a), tonumber(b), kind)
        end
    end
    if NS.CanonReset then NS.CanonReset() end
end

-- Where a fold came from, so /hind canon can show its working. Canon
-- itself stays hot-path clean; this re-walks the chain on demand.

-- Which ids in this comparison must NOT fold into their base?
--
-- Called with every raw id the comparison is about to consider: the
-- player's own casts and the reference's cast table. An id is SPLIT
-- when its base also appears in that same set, because a population
-- that casts both is a population for which they are two abilities.
--
-- Deliberately recomputed per comparison rather than cached globally.
-- The answer is a property of the data being compared, not of the
-- game: the same pair can be one button on a spec that never opens the
-- window and two on a spec that does.
function NS.ComputeSplits(ids)
    local split = {}
    if type(ids) == "table" then
        -- The chain has to be walked WITHOUT the split rule, or the
        -- first id marked split would stop the walk for the rest.
        local prev = NS.SplitIDs
        NS.SplitIDs = nil
        -- Clear FIRST as well as last. Canon caches its answers, and
        -- those answers were computed under the previous comparison's
        -- split set: an id split for one spec came back split for the
        -- next one from cache, before this walk ever looked at it. The
        -- cache has to be empty on the way in, not just on the way out.
        if NS.ResetCanon then NS.ResetCanon() end
        for id in pairs(ids) do
            local base = NS.Canon(id)
            if base and base ~= id and ids[base] then
                split[id] = true
            end
        end
        NS.SplitIDs = prev
    end
    NS.SplitIDs = split
    if NS.ResetCanon then NS.ResetCanon() end
    return split
end


function NS.CanonChain(id)
    local steps, cur, hops = {}, tonumber(id), 0
    if not cur then return steps end
    while hops < 6 do
        local user = HindsightDB and HindsightDB.equiv and HindsightDB.equiv[cur]
        local built = NS.SpellEquivalents[cur]
        -- No client override chain (2026-09-27): every spell id is its
        -- own action. Only a fold the player asked for can appear here.
        local base, src
        if user then base, src = user, "your /hind equiv"
        elseif built then base, src = built, "your saved relation"
        end
        if not base or base == 0 or base == cur then break end
        steps[#steps + 1] = { from = cur, to = base, source = src }
        cur, hops = base, hops + 1
    end
    return steps, cur
end

-- Register every talent OVERRIDE the client knows about.
--
-- This is the fix for the single worst class of false claim Hindsight
-- makes. A live pull produced:
--
--   450215  Void Blast    you  0.0   ref 21.6   NOT CASTABLE
--   585     Void Blast    you 18.6   ref  2.9   castable
--
--   1253593 Void Shield   you  0.0   ref  6.5   NOT CASTABLE
--   17      Void Shield   you  5.5   ref  3.3   castable
--
-- One button each, split across two ids and compared against itself.
-- The player was told they cast Void Blast 18.6 times a minute against
-- a reference of 2.9 - a six-fold "difference" that is entirely an
-- artefact - while a second row said they never cast it at all.
--
-- Canon() could not fold these because it asks C_Spell.GetBaseSpell,
-- which does not know about talent overrides. C_Traits does: an
-- override talent's definition carries the granted id in `spellID` and
-- the id it replaces in `overriddenSpellID`. That is Blizzard stating
-- the two are the same button, which is exactly the SAME_ACTION
-- relationship - not an inference, not a curated list, and it updates
-- itself when talents change.
--
-- Registered in the direction granted -> replaced, so both sides fold
-- onto the base id that the wider ecosystem (and older reference data)
-- already uses.
-- Which client API actually knows that Void Blast IS Smite?
--
-- The first attempt assumed C_Traits' `overriddenSpellID`, and a live
-- run reported "talent overrides registered: 0". The reason was in the
-- same output: id 585 resolved as "Void Blast" during combat and as
-- "Smite" out of it. This is not a talent override baked into the
-- loadout, it is a DYNAMIC one driven by an aura (Entropic Rift), so
-- the definition carries nothing.
--
-- Rather than guess a second time, ask every API that could hold the
-- relationship and record which one answered. Whatever works gets
-- registered; whatever does not is reported, so one debug line settles
-- it instead of another round of assumptions.
--
-- Deliberately does NOT fall back to matching display names. Two
-- abilities can share a name, identity must never depend on localized
-- text, and folding two real decisions into one row is the same class
-- of false claim this is meant to remove.
NS.overrideProbe = NS.overrideProbe or {}

local function ProbePair(a, b)
    -- returns the api name that linked a and b, or nil
    local probes = {
        { "C_Spell.GetOverrideSpell",
          function(id) return Call(C_Spell and C_Spell.GetOverrideSpell, id) end },
        { "C_Spell.GetBaseSpell",
          function(id) return Call(C_Spell and C_Spell.GetBaseSpell, id) end },
        { "FindBaseSpellByID",
          function(id) return Call(FindBaseSpellByID, id) end },
        { "FindSpellOverrideByID",
          function(id) return Call(FindSpellOverrideByID, id) end },
        { "C_SpellBook.GetOverrideSpell",
          function(id)
              return Call(C_SpellBook and C_SpellBook.GetOverrideSpell, id)
          end },
    }
    for _, p in ipairs(probes) do
        local ok, r1 = pcall(p[2], a)
        local ok2, r2 = pcall(p[2], b)
        if (ok and r1 == b) or (ok2 and r2 == a) then return p[1] end
    end
    return nil
end

function NS.RegisterTalentOverrides()
    local configID = Call(C_ClassTalents and C_ClassTalents.GetActiveConfigID)
    if not configID then return 0 end
    local ci = Call(C_Traits and C_Traits.GetConfigInfo, configID)
    local treeID = type(ci) == "table" and ci.treeIDs and ci.treeIDs[1]
    if not treeID then return 0 end
    local n, probed = 0, 0
    -- Pass 1: the static case. Some overrides ARE baked into the
    -- loadout and this is the cheapest, most certain source.
    local granted = {}
    for _, nodeID in ipairs(Call(C_Traits.GetTreeNodes, treeID) or {}) do
        local info = Call(C_Traits.GetNodeInfo, configID, nodeID)
        for _, entryID in ipairs((type(info) == "table" and info.entryIDs) or {}) do
            local ei = Call(C_Traits.GetEntryInfo, configID, entryID)
            if ei and ei.definitionID then
                local di = Call(C_Traits.GetDefinitionInfo, ei.definitionID)
                local g, r = di and di.spellID, di and di.overriddenSpellID
                if g then granted[#granted + 1] = g end
                if g and r and g ~= r then
                    NS.RegisterAbilityRelation(g, r, "pressed_via",
                        "talent override")
                    n = n + 1
                end
            end
        end
    end
    -- Pass 2: the dynamic case. For every spell this loadout grants,
    -- ask the client whether it stands in for something else right now.
    for _, g in ipairs(granted) do
        local base = Call(C_Spell and C_Spell.GetBaseSpell, g)
            or Call(FindBaseSpellByID, g)
        if base and base ~= 0 and base ~= g then
            NS.RegisterAbilityRelation(g, base, "pressed_via",
                "runtime override")
            n = n + 1
        end
        local over = Call(C_Spell and C_Spell.GetOverrideSpell, g)
        if over and over ~= 0 and over ~= g then
            NS.RegisterAbilityRelation(over, g, "pressed_via",
                "runtime override")
            n = n + 1
        end
        probed = probed + 1
    end
    NS.overrideProbe.granted = #granted
    NS.overrideProbe.probed = probed
    -- Folds computed before these relations existed are stale, and
    -- CanonReset is the project's existing invalidation point for
    -- exactly this - already wired to TRAIT_CONFIG_UPDATED.
    if n > 0 and NS.CanonReset then NS.CanonReset() end
    NS.talentOverridesRegistered = n
    return n
end

-- Ask the client, for a specific pair, which API links them. Used by
-- /hind casts so an unresolved pair reports the answer instead of just
-- the symptom.
function NS.ExplainPair(a, b)
    return ProbePair(tonumber(a), tonumber(b))
end

-- Recover the folds already recorded on the saved pull.
--
-- MEASURED, from a live /hind debug:
--   raw ids last pull: 16 recorded  folded: 17(log 1253593), 585(log 450215)
--
-- The combat log emitted 450215 (Void Blast) and 1253593 (Void Shield).
-- NoteCast folded them to 585 and 17 at record time, because mid-combat
-- the client answers GetBaseSpell for an active override. The reference
-- is canonicalised later, out of combat, where the client no longer
-- answers - so the reference kept 450215 and 21.4/min while the player's
-- identical casts sat under 585. One ability, two rows, and the panel
-- reported a six-fold difference that does not exist.
--
-- ownVariant already stores base -> raw for every fold that happened.
-- Inverting it gives exactly the raw -> base mapping Canon consults, so
-- the reference can be folded the same way the pull was, using data
-- already on disk. No new pull, no inference, no client call that only
-- works during combat.
function NS.SeedEquivFromPull()
    -- RETIRED (2026-09-27). It copied the recorder's automatic folds into
    -- the player's /hind equiv table, which is exactly the merging the
    -- distinct-id rule removes. Kept as a no-op so its three callers
    -- stay valid; it writes nothing.
    do return 0 end
    local lp = HindsightCharDB and HindsightCharDB.lastPull
    local ov = lp and lp.ownVariant
    if type(ov) ~= "table" then return 0 end
    HindsightDB = HindsightDB or {}
    HindsightDB.equiv = HindsightDB.equiv or {}
    local n = 0
    for base, raw in pairs(ov) do
        base, raw = tonumber(base), tonumber(raw)
        if base and raw and base ~= raw and HindsightDB.equiv[raw] == nil then
            HindsightDB.equiv[raw] = base
            n = n + 1
        end
    end
    if n > 0 and NS.CanonReset then NS.CanonReset() end
    NS.equivSeeded = (NS.equivSeeded or 0) + n
    return n
end

function NS.Canon(id)
    if not id then return id end

    -- PINNED SPELLS DO NOT FOLD.
    --
    -- The chain below is right for a morph the player experiences as
    -- one button. It is wrong when two ids are genuinely two abilities
    -- with two decisions behind them, and only the player of that spec
    -- can say which is which: a Shadow Priest reported that Mind Flay
    -- and Mind Flay: Insanity are separate casts, not one button
    -- rendered twice, and folding them hid a real difference in both.
    --
    -- Set with /hind unfold <id>, per character, because the answer is
    -- a spec judgement rather than a fact about the game. Checked
    -- before the cache so pinning takes effect without a reload.
    local pins = HindsightCharDB and HindsightCharDB.unfold
    if pins and pins[id] then return id end

    -- CO-OCCURRENCE DECIDES, NOT THE CLIENT'S CHAIN.
    --
    -- The client says Void Blast's base spell is Smite, and that is
    -- true in the sense that one button casts both. It is NOT true that
    -- they are one ability: Void Blast replaces Smite only while
    -- Entropic Rift is up, so a Voidweaver casts Smite outside the
    -- window and Void Blast inside it, and BOTH land in the same log.
    -- Folding them threw away the single most diagnostic number the
    -- spec has - how many casts landed inside the rift.
    --
    -- The same is true of Mind Flay and Mind Flay: Insanity, and of
    -- every windowed hero-talent override across the classes.
    --
    -- So the test is evidence, not taxonomy: if two ids in a chain BOTH
    -- appear in the same population - the player's own pull, or the
    -- reference's cast table - they are two abilities and the fold is
    -- wrong. If only one of them ever appears, it is a true replacement
    -- (or a rank split, or a channel tick) and folding is right.
    --
    -- NS.SplitIDs is rebuilt per comparison by NS.ComputeSplits below.
    -- ...unless a person said otherwise. /hind equiv is someone
    -- looking at two ids and deciding they are one ability; the split
    -- rule is an inference from what appeared in one comparison. The
    -- decision outranks the inference, and without this the user could
    -- set an equivalence and watch it do nothing.
    local userSaid = HindsightDB and HindsightDB.equiv
        and HindsightDB.equiv[id]
    if not userSaid and NS.SplitIDs and NS.SplitIDs[id] then return id end

    local hit = canonCache[id]
    if hit then return hit end

    -- FOLDING IS STILL ON, AND HERE IS WHY IT SURVIVED A REQUEST TO
    -- REMOVE IT.
    --
    -- The request was right about the case that prompted it: Mind Flay
    -- and Mind Flay: Insanity BOTH appear in one log, so they are two
    -- casts and merging them hid a real difference. But a blanket
    -- "no folding" rule was tried here and broke six pinned assertions
    -- covering talent OVERRIDES, which are a different thing: for a
    -- Voidweaver, pressing Smite casts Void Blast and Smite never
    -- appears in the log at all. One button, one id in practice.
    -- Unfolding those brings back a tab that tells a Voidweaver their
    -- own filler is not in their spellbook.
    --
    -- Distinguishing the two needs evidence the addon does not have at
    -- this point: whether both ids occur in the same log. Until that
    -- exists, `/hind unfold <id>` is the answer, because which case a
    -- pair falls into is a spec judgement.
    --
    -- This used to follow the client's whole morph chain: Mind Flay:
    -- Insanity -> Mind Flay -> Smite, two hops, everything landing in
    -- one bucket. That was built when the addon could not tell one
    -- button from two and the safer error was to merge.
    --
    -- It is the wrong error now. Mind Flay: Insanity and Mind Flay are
    -- two spells a Shadow Priest presses for two different reasons, and
    -- neither is Smite. Merging them hid a real difference in both and
    -- deleted the spec's spender from the cast table. A player reading
    -- their own log sees separate rows; so should this.
    --
    -- What remains folded is the case where two ids render the SAME
    -- NAME: a rank split (Void Apparitions 136990 and 136991), or a
    -- channel tick the combat log files under a second id. Those are
    -- not two spells by any definition a player would recognise, and
    -- splitting them double-counts one cast.
    --
    -- Explicit equivalences still apply at any name, because /hind
    -- equiv and the shipped replacement table are deliberate statements
    -- that two ids ARE one ability.
    local cur, hops = id, 0
    while hops < 6 do
        local user = HindsightDB and HindsightDB.equiv and HindsightDB.equiv[cur]
        local built = NS.SpellEquivalents[cur]
        -- EVERY SPELL ID IS ITS OWN ACTION (2026-09-27). The client's
        -- base-spell chain used to fold here, and it was inconsistent by
        -- construction: answered in combat, not out of it, so a pull and
        -- its reference folded differently. Only the player's own
        -- /hind equiv and saved relations fold now.
        local base = user or built
        if not base or base == 0 or base == cur then break end
        -- The chain source does not matter here: user equivalence,
        -- shipped table or the client's own base spell all walk the
        -- same way. WHETHER the fold applies was decided before this
        -- loop, by the co-occurrence rule at the top of Canon.
        cur, hops = base, hops + 1
    end
    canonCache[id] = cur
    -- Remember the specific spell behind a fold, so a row can be
    -- labelled with the ability that was actually pressed rather than
    -- the base the client files it under.
    --
    -- This used to keep the FIRST id seen, which made the label depend
    -- on iteration order - and the reference profile is walked before
    -- the player's pull. A Voidweaver who casts plain Mind Flay saw the
    -- row titled "Mind Flay: Insanity" purely because the reference
    -- contained that variant and got folded first. The addon was
    -- telling someone they cast an ability they do not have.
    --
    -- NS.CanonOwn is set from the player's own recorded casts and wins;
    -- CanonFrom is only the fallback for ids the player has never cast,
    -- where any specific name is better than the base.
    if cur ~= id and NS.CanonFrom[cur] == nil then
        NS.CanonFrom[cur] = id
    end
    return cur
end
local Canon = NS.Canon

-- Override chains are talent-dependent; a respec can relink them. Same
-- invalidation moment the castable cache already uses.
function NS.CanonReset()
    for k in pairs(canonCache) do canonCache[k] = nil end
    for k in pairs(NS.CanonFrom) do NS.CanonFrom[k] = nil end
    -- NOT CanonOwn. That table records which variant the player
    -- actually pressed, taken from their own cast log - it is an
    -- observation, not a cache of the client's override chains, and a
    -- respec does not make it untrue. Clearing it here erased the seed
    -- restored from the saved pull moments earlier, because
    -- ReferenceCasts triggers this reset and runs after the seed. The
    -- row reverted to the reference's variant and the fix looked like
    -- it had not been applied at all.
    --
    -- A pull from a different build is refused outright by the
    -- compatibility check, so a stale entry cannot be shown anyway.
end

-- ============================================================
-- Recording
-- ============================================================

NS.pull = nil

-- How many encounters keep a stored pull. Twenty-four covers a raid
-- tier plus a dungeon season with room to spare, and is small enough
-- that the saved file stays in the tens of KB.
local PULL_KEEP = 24

-- The pull the reader is looking AT, which is not necessarily the last
-- one they did.
--
-- Falls back to lastPull when the stored table has nothing for this
-- encounter AND lastPull is not about some other fight: an older saved
-- file has no `pulls` table at all, and demo mode writes a synthetic
-- pull with no encounterID. Both should still draw.
function NS.PullFor(encID)
    local db = HindsightCharDB
    if not db then return nil end
    local key = encID and tostring(encID) or nil
    if key then
        local rec = db.pulls and db.pulls[key]
        if rec then return rec end
    end
    local lp = db.lastPull
    if not lp then return nil end

    -- THE FALLBACK MUST NOT CROSS ENCOUNTERS.
    --
    -- `lastPull` is whatever was pulled most recently anywhere. When
    -- the reader selects a boss with no stored pull, handing them that
    -- record labels one fight's casts with another fight's name: a live
    -- report had the PULL TIMELINE headed "Ula'tek" while drawing a
    -- Voidscar Arena run from the night before. Every number under it
    -- was real and every one of them was about a different fight.
    --
    -- Two ways it got through. The old guard allowed any pull with NO
    -- encounterID, which is every pull recorded before that field
    -- existed; and it compared `lp.encounterID` (a number) against
    -- `encID` (a string, from the dropdown's `tostring`), so the
    -- comparison could never be true and the untagged branch was doing
    -- all the work. Both are fixed by normalising to strings and
    -- requiring a real match.
    --
    -- Demo is the one exception: its synthetic pull carries no
    -- encounter id by design and must still draw.
    if NS.DemoActive and NS.DemoActive() then return lp end
    if not key then return lp end
    if lp.encounterID and tostring(lp.encounterID) == key then
        return lp
    end

    -- A pull that NAMES a different fight is refused; a pull that
    -- carries no identity at all is not.
    --
    -- The first draft refused everything without a matching id, and the
    -- release gate caught it immediately: three harnesses build a pull
    -- with neither an id nor a label, which is also what pulls recorded
    -- by older builds look like, and blanking those helps nobody. What
    -- actually caused the Ula'tek-showing-Voidscar report is a pull
    -- that knows perfectly well which fight it belongs to and is being
    -- shown under another one's heading.
    --
    -- So: match on the label when there is no id to match on, and let
    -- a pull with no identifying information through as the only pull
    -- we have.
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    local selName = sel and sel.name
    if lp.label and selName then
        return (tostring(lp.label) == tostring(selName)) and lp or nil
    end
    if lp.encounterID or lp.label then
        -- It identifies itself, and not as this fight.
        return nil
    end
    -- Better an empty panel than one labelled with the wrong fight -
    -- but this pull makes no claim about which fight it is.
    return lp
end

function NS.SelectedPull()
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    return NS.PullFor(sel and sel.id)
end

-- WHY THERE IS NO PULL TO SHOW, IN ONE PLACE.
--
-- Four panels said "nothing yet" in four wordings, and on a dungeon
-- they were wrong in the same way: a dungeon's reference is built from
-- whole Mythic+ keys, so only a key fills its page - but every message
-- said to pull "this boss" or "kill or wipe on a boss". A player who
-- wiped on a boss in a Normal dungeon saw "pull recorded" in chat and
-- then "No pull recorded" on the page, which is the addon contradicting
-- itself about data it did record.
--
-- Returns headline, detail, short:
--   headline  one line, what is missing
--   detail    what would fill it, and why, when there is a why
--   short     for the Overview cards, which have one small line
function NS.NoPullText(sel)
    sel = sel or (NS.SelectedEncounter and NS.SelectedEncounter())
    local name = tostring(sel and sel.name or "this fight")
    if not (sel and sel.kind == "dungeon") then
        return string.format("No pull recorded for %s yet.", name),
            "Your casts, the boss mod's mechanics and your deaths appear"
            .. " here after you pull it.",
            "Fills in after your first pull here."
    end
    local lp = HindsightCharDB and HindsightCharDB.lastPull
    -- Only claim the pull happened HERE when it says so. Pulls before
    -- 1.8.7 carry no zone; for those, say nothing about where.
    if lp and lp.kind ~= "key" and lp.zone
       and tostring(lp.zone) == name then
        return string.format("No key recorded for %s yet.", name),
            string.format("Your last pull here, %s, was a boss fight"
                .. " outside a key. This dungeon's reference is built from"
                .. " full Mythic+ keys, so a boss on its own is not a fair"
                .. " comparison. Run a key here to fill this in.",
                tostring(lp.label or "a boss")),
            "Fills in after a Mythic+ key here."
    end
    return string.format("No key recorded for %s yet.", name),
        "This dungeon is compared as a whole Mythic+ key. Your casts, the"
        .. " boss mod's mechanics and your deaths appear here after you"
        .. " run one.",
        "Fills in after a Mythic+ key here."
end


-- ---- mechanics, from whichever boss mod is installed ----------------
--
-- A timeline of your casts is half a picture: the interesting question
-- is what the FIGHT was doing when the gap happened. The combat log
-- carries every boss spell, but "every boss spell" on a modern
-- encounter is forty ids of which four matter, and deciding which is
-- exactly the work BigWigs and DBM already did.
--
-- So this records their warnings rather than the log: when BigWigs says
-- something out loud, it is a mechanic a player is meant to react to.
-- Names come from the boss mod, which means they are localised and they
-- match what the player already reads mid-pull.
--
-- Only ever a reader. Nothing here changes a boss mod's behaviour, and
-- a missing or renamed callback costs us the mechanics track, not the
-- pull.
-- `key`: BigWigs passes the ability's spell id for most messages. A
-- numeric key is kept (mechID) so the timeline can show the game's own
-- spell tooltip - what it does, not only its name. Text keys ("adds") are
-- not ids and are not kept (2026-09-30).
local function NoteMechanic(text, key)
    local p = NS.pull
    if not p or not p.started then return end
    local label = text or key
    if type(label) ~= "string" or label == "" then return end
    -- Warnings repeat: BigWigs emits a message per target for the same
    -- cast, and a bar restart can re-announce. Same name within a
    -- second is one mechanic.
    local at = math.floor((GetTime() - p.started) * 10) / 10
    p.mechAt, p.mechName = p.mechAt or {}, p.mechName or {}
    local last = #p.mechAt
    if last > 0 and p.mechName[last] == label and (at - p.mechAt[last]) < 1 then
        return
    end
    -- A cap, because this is a saved variable and an unbounded list
    -- written by another addon's callbacks is someone else's bug
    -- becoming our 40 MB SavedVariables file.
    if last >= 300 then return end
    p.mechAt[last + 1] = at
    p.mechName[last + 1] = label
    if type(key) == "number" and key > 0 then
        p.mechID = p.mechID or {}
        -- Only a real spell id: BigWigs keys are also text and negative
        -- journal ids, which the game's spell tooltip cannot show.
        p.mechID[last + 1] = (type(key) == "number" and key > 0) and key or nil
    end
end
NS._NoteMechanic = NoteMechanic   -- for harness_focus

local bossModsHooked = false
-- What each boss-mod message name actually delivered, for /hind mechprobe.
NS.bwProbe = { registered = {}, count = {}, sample = nil }
-- One record of what each boss-ability source delivered during a pull,
-- including what the client withheld. /hind mechprobe prints it.
local function BossDiag(p)
    local d = p.bossDiag
    if not d then
        d = { seen = 0, secret = 0, unnamed = 0, kept = 0, blizz = 0 }
        p.bossDiag = d
    end
    return d
end
-- Hard casts fire START then SUCCEEDED: counted once, at the start,
-- which is when the ability begins. Instants fire only SUCCEEDED.
-- Module-local, so no scratch state lands in SavedVariables.
local bossOpen, bossOpenFor = {}, nil
local function NoteBossCast(p, event, unit, spellID)
    local d = BossDiag(p)
    d.seen = d.seen + 1
    if spellID == nil or Secret(spellID) then
        d.secret = d.secret + 1
        return
    end
    local isStart = event == "UNIT_SPELLCAST_START"
        or event == "UNIT_SPELLCAST_CHANNEL_START"
    if not (isStart or event == "UNIT_SPELLCAST_SUCCEEDED") then return end
    if bossOpenFor ~= p then bossOpen, bossOpenFor = {}, p end
    local at = GetTime() - p.started
    local key = unit .. ":" .. tostring(spellID)
    if isStart then
        bossOpen[key] = at
    elseif bossOpen[key] and (at - bossOpen[key]) < 8 then
        bossOpen[key] = nil     -- the start already counted this cast
        return
    end
    local name = C_Spell and C_Spell.GetSpellName
        and Call(C_Spell.GetSpellName, spellID)
    if not name or Secret(name) or name == "" then
        d.unnamed = d.unnamed + 1
        return
    end
    p.bossAt, p.bossName = p.bossAt or {}, p.bossName or {}
    local last = #p.bossAt
    -- The same spell from several boss units at once is one ability.
    if last > 0 and p.bossName[last] == name and (at - p.bossAt[last]) < 1 then
        return
    end
    p.bossAt[last + 1], p.bossName[last + 1] = at, name
    d.kept = d.kept + 1
end
NS.BossDiag = BossDiag

-- /hind mechprobe, after the pull (1.9.0). Read-only. Run OUT of combat:
-- does anything name the boss abilities once the fight is over?
--   1. the damage meter's damage taken per ability (saved with the pull)
--   2. the timeline events captured live: still secret? does
--      C_EncounterTimeline.GetEventInfo(id) answer, and readably?
-- BAR STOPS AS TICKS (1.9.1). In Midnight BigWigs' bars follow Blizzard's
-- encounter timeline: StartBar almost never fires, StopBar does - as each
-- bar ends, with BigWigs' label and cast counter ("Abyssal Rain (2)"). A
-- bar ends when its ability is due: on a live Nymrissa pull "Tank Hit (1)"
-- stopped at exactly the first timeline event's duration (27s). A stop can
-- also be a cancellation, so these are dropped: the end of the pull (1.5s),
-- three or more stops within a quarter second (a phase change), utility
-- bars, and a bar a BigWigs message already named within 3s.
local BAR_IGNORE = { respawn = true, berserk = true, pull = true, ["break"] = true }
function NS.BarTicks(p)
    local out = {}
    local bars = p and p.bwBars
    if type(bars) ~= "table" then return out end
    local stops = {}
    for _, b in ipairs(bars) do
        local text = b.ev == "BigWigs_StopBar" and b.a and b.a[2]
        if type(text) == "string" and text ~= "secret" and text ~= "nil" and text ~= "" then
            stops[#stops + 1] = { t = tonumber(b.t) or 0, text = text }
        end
    end
    local dur = tonumber(p.duration)
    for _, s in ipairs(stops) do
        local near = 0
        for _, o in ipairs(stops) do
            if math.abs(o.t - s.t) <= 0.25 then near = near + 1 end
        end
        local name, n = s.text:match("^(.-)%s*%((%d+)%)$")
        name = name or s.text
        local keep = near < 3 and not BAR_IGNORE[name:lower()]
            and not (dur and s.t >= dur - 1.5)
        if keep then
            for i, mt in ipairs(p.mechAt or {}) do
                local mn = p.mechName and p.mechName[i]
                if type(mn) == "string" and mn:lower() == name:lower()
                   and math.abs(mt - s.t) <= 3 then
                    keep = false
                    break
                end
            end
        end
        if keep then out[#out + 1] = { t = s.t, name = name, n = tonumber(n) } end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end

function NS.PostPullProbe(P, pull)
    P = P or NS.Print or print
    local inCombat = Call(InCombatLockdown)
    P("  after the pull" .. (inCombat and " - you are IN COMBAT; run this again after combat" or ":"))
    local lp = pull or (HindsightCharDB and HindsightCharDB.lastPull)
    -- BigWigs timer bars (1.9.1): do bars restart at each cast?
    local bars = lp and lp.bwBars
    if type(bars) == "table" and #bars > 0 then
        P(string.format("    BigWigs bars this pull: %d", #bars))
        for i = 1, math.min(6, #bars) do
            local b = bars[i]
            local vals = {}
            for k = 2, #(b.a or {}) do vals[#vals + 1] = b.a[k] end
            P(string.format("      %6.1fs %s(%s)", b.t or 0, (b.ev or ""):gsub("BigWigs_", ""),
                table.concat(vals, ", ")))
        end
        local byKey, order = {}, {}
        for _, b in ipairs(bars) do
            if b.ev ~= "BigWigs_StopBar" and b.a then
                local key = (b.a[3] or "?") .. " " .. (b.a[2] or "?")
                if not byKey[key] then byKey[key] = { len = b.a[4], at = {} }; order[#order + 1] = key end
                local at = byKey[key].at
                at[#at + 1] = string.format("%.1f", b.t or 0)
            end
        end
        table.sort(order, function(x, y) return #byKey[x].at > #byKey[y].at end)
        for i = 1, math.min(3, #order) do
            local k = byKey[order[i]]
            P(string.format("      %s: bars started at %s (bar length %s)", order[i],
                table.concat(k.at, ", "), tostring(k.len)))
        end
        local ticks = NS.BarTicks(lp)
        local tl = {}
        for i = 1, math.min(10, #ticks) do
            tl[#tl + 1] = string.format("%.0fs %s%s", ticks[i].t, ticks[i].name,
                ticks[i].n and (" #" .. ticks[i].n) or "")
        end
        P(string.format("    bar ticks for the timeline: %d; %s", #ticks,
            #tl > 0 and table.concat(tl, ", ") or "none"))
    else
        P("    BigWigs bars this pull: none recorded (pull a boss after /reload)")
    end
    local ts = lp and lp.dm and lp.dm.takenSpells
    if type(ts) == "table" then
        local n, names = 0, {}
        for id, v in pairs(ts) do
            n = n + 1
            local sid = tonumber(type(v) == "table" and (v.id or v.spellID) or id) or tonumber(id)
            if #names < 6 and sid then
                local nm = C_Spell and C_Spell.GetSpellName and Call(C_Spell.GetSpellName, sid)
                names[#names + 1] = (nm and not Secret(nm)) and (nm .. " " .. tostring(sid))
                    or ("secret " .. tostring(sid))
            end
        end
        P(string.format("    damage meter, damage taken by ability: %d abilities; %s", n,
            (#names > 0) and table.concat(names, ", ") or "none"))
    else
        P("    damage meter, damage taken by ability: none saved with the last pull")
    end
    local live = NS.tlLive
    if not (live and live.list and #live.list > 0) then
        P("    timeline events captured live: none this session (pull a boss after /reload)")
        return
    end
    local withId = 0
    for _, e in ipairs(live.list) do if e.id then withId = withId + 1 end end
    P(string.format("    timeline events captured live: %d, %d with a readable id", #live.list, withId))
    local get = C_EncounterTimeline and C_EncounterTimeline.GetEventInfo
    for i = 1, math.min(3, #live.list) do
        local e = live.list[i]
        local r = type(e.raw) == "table" and e.raw or {}
        local sidS = (r.spellID == nil) and "nil" or (Secret(r.spellID) and "secret" or tostring(r.spellID))
        local nmS = (r.spellName == nil) and "nil" or (Secret(r.spellName) and "secret" or ("\"" .. tostring(r.spellName) .. "\""))
        local again = "not asked"
        if get and e.id then
            local ok, info = pcall(get, e.id)
            if not ok then again = "errored"
            elseif type(info) ~= "table" then again = "no answer (" .. tostring(info) .. ")"
            else
                local a = (info.spellID == nil) and "nil" or (Secret(info.spellID) and "secret" or tostring(info.spellID))
                local b = (info.spellName == nil) and "nil" or (Secret(info.spellName) and "secret" or ("\"" .. tostring(info.spellName) .. "\""))
                again = "spellID " .. a .. ", spellName " .. b
            end
        end
        local nameNow = "n/a"
        if r.spellID ~= nil and not Secret(r.spellID) and C_Spell and C_Spell.GetSpellName then
            local nm = Call(C_Spell.GetSpellName, r.spellID)
            nameNow = (nm and not Secret(nm)) and nm or "secret"
        end
        P(string.format("    event %d at %.1fs (%s): captured spellID %s, spellName %s; asked again: %s; name now: %s",
            i, e.t or 0, tostring(e.ev), sidS, nmS, again, nameNow))
    end
end

local function HookBossMods()
    if bossModsHooked then return end
    -- BigWigs first, and DBM only if BigWigs is absent: both installed
    -- would record every mechanic twice under two spellings.
    if BigWigsLoader and BigWigsLoader.RegisterMessage then
        NS._bwSink = NS._bwSink or {}
        local ok = pcall(BigWigsLoader.RegisterMessage, NS._bwSink,
            "BigWigs_Message",
            function(_, _, key, msg) NoteMechanic(msg, key) end)
        bossModsHooked = ok or bossModsHooked
        NS.bwProbe.registered.BigWigs_Message = ok or false
        -- BigWigs delivered NOTHING on a live pull (0 messages, while
        -- 109 boss casts were withheld by the client), so the timeline's
        -- one source was silent and MECHANICS drew empty. Every name
        -- this build might send is counted, and the first payload of
        -- each sampled, so the right one is known rather than guessed.
        for _, nm in ipairs({ "BigWigs_Message", "BigWigs_EmphasizedMessage",
                "BigWigs_MessageOld", "BigWigs_Print", "BigWigs_StartBar",
                "BigWigs_Timer", "BigWigs_Event" }) do
            -- ITS OWN SUBSCRIBER (1.9.0). BigWigs keeps one callback per
            -- subscriber and event; registering this counter under _bwSink
            -- REPLACED the handler above for BigWigs_Message, so every
            -- message was counted and none recorded (live Coiled Altar
            -- pull: 4 counted, 0 kept; harness_bigwigs).
            NS._bwProbeSink = NS._bwProbeSink or {}
            pcall(BigWigsLoader.RegisterMessage, NS._bwProbeSink, nm,
                function(_, ...)
                    local c = NS.bwProbe.count
                    c[nm] = (c[nm] or 0) + 1
                    if not NS.bwProbe.sample then
                        local parts = {}
                        for i = 1, math.min(select("#", ...), 5) do
                            local v = select(i, ...)
                            if Secret(v) then parts[#parts + 1] = "secret"
                            elseif type(v) == "string" then parts[#parts + 1] = "\"" .. v:sub(1, 40) .. "\""
                            elseif type(v) == "table" then parts[#parts + 1] = "table"
                            else parts[#parts + 1] = tostring(v) end
                        end
                        NS.bwProbe.sample = nm .. "(" .. table.concat(parts, ", ") .. ")"
                    end
                end)
        end
        -- TIMER BARS, RECORDED (1.9.1). Its own subscriber: BigWigs keeps
        -- one callback per subscriber and event (harness_bigwigs). Every bar
        -- started or stopped goes on the pull - time, and each value as
        -- plain text; secrets are written "secret", never stored - so
        -- /hind mechprobe can show whether bars restart at each cast before
        -- any bar becomes a tick.
        NS._bwBarSink = NS._bwBarSink or {}
        for _, nm in ipairs({ "BigWigs_StartBar", "BigWigs_Timer", "BigWigs_StopBar" }) do
            pcall(BigWigsLoader.RegisterMessage, NS._bwBarSink, nm, function(_, ...)
                local p = NS.pull
                if not (p and p.started) then return end
                p.bwBars = p.bwBars or {}
                if #p.bwBars >= 300 then return end
                local a = {}
                for i = 1, math.min(select("#", ...), 6) do
                    local v = select(i, ...)
                    if Secret(v) then a[i] = "secret"
                    elseif type(v) == "string" then a[i] = v:sub(1, 40)
                    elseif type(v) == "number" or type(v) == "boolean" then a[i] = tostring(v)
                    elseif v == nil then a[i] = "nil"
                    else a[i] = type(v) end
                end
                p.bwBars[#p.bwBars + 1] = { t = GetTime() - p.started, ev = nm, a = a }
            end)
        end
    elseif DBM and DBM.RegisterCallback then
        local ok = pcall(DBM.RegisterCallback, DBM, "DBM_Announce",
            function(_, msg) NoteMechanic(msg) end)
        bossModsHooked = ok or bossModsHooked
    end
end
NS.HookBossMods = HookBossMods


-- kind: "boss" for an encounter pull, "key" for a whole Mythic+ run.
-- The distinction matters for what the numbers MEAN, not just for the
-- label: a key's cast mix is dominated by trash, which is the point.
local function StartPull(label, kind, encounterID)
    -- Demo mode has parked the real SavedVariables and will restore them
    -- on exit. Anything recorded in between is destroyed by that restore,
    -- so recording during a demo is silent data loss - the player pulls a
    -- boss, forgets demo is on, and the pull disappears at /reload.
    -- Refuse to record, and say so once rather than failing quietly.
    if NS.DemoActive and NS.DemoActive() then
        if not NS._demoRecordWarned then
            NS._demoRecordWarned = true
            NS.Print("Demo mode is ON, so this pull is NOT being recorded."
                .. " Type /hind demo off to record for real.")
        end
        return
    end
    -- Tried on every pull rather than at load: boss mods load on demand
    -- when you zone into an instance, so a hook attempted at login
    -- finds nothing and never tries again.
    HookBossMods()
    NS.pull = {
        -- Recorded under the distinct-id rule: counts are keyed by the
        -- raw spell id. RotationDiff refuses to compare a pull whose
        -- counts were folded, rather than mix the two rules.
        identity = 2,
        label = label, started = GetTime(), kind = kind or "boss",
        -- Wall clock at the start, the same value the survival module
        -- files as its pull's `ts`: how a death shown on Survival is
        -- matched to this pull's casts (1.10.0, "Your last 10 s").
        startedAt = Call(time),
        encounterID = tonumber(encounterID),
        -- The instance it happened in. A boss pull inside a dungeon is
        -- filed under the boss, which the dungeon's page does not show;
        -- without this, that page could only say "nothing recorded"
        -- straight after chat said "pull recorded".
        zone = Call(GetInstanceInfo),
        seq = {}, counts = {}, gaps = {}, lastAt = nil, events = 0,
        busyUntil = 0, castState = nil, castSpell = nil,
        -- Zero from the start, so a pull with no casts reads "0 of 0";
        -- only a pull from before 1.9.3 lacks the field.
        castEvents = 0, castWithheld = 0,
    }
    -- Which spell ids are item uses (potions, Healthstone), read from
    -- the bags at the pull's start: the last potion is gone from the bag
    -- by the time it matters.
    NS.itemSpells = NS.ItemSpells and NS.ItemSpells() or nil
    -- No uptime sampler for a pull: in combat the game lists none of
    -- your own buffs (owner's test, Dec 26), so it could only read 0%.
    -- A tank's uptime comes from the pull's presses (NS.TankUptime).
end

-- Mythic+ is roughly four parts trash to one part boss, and the WCL
-- rankings we compare against are for the WHOLE keystone run - so
-- recording only boss pulls compared a boss-only cast mix against a
-- run-wide reference. A key is therefore one continuous recording from
-- the timer starting to the timer stopping, and boss encounters inside
-- it do NOT interrupt it.
local function DungeonName()
    local mapID = Call(C_ChallengeMode and C_ChallengeMode.GetActiveChallengeMapID)
    if mapID and C_ChallengeMode and C_ChallengeMode.GetMapUIInfo then
        local nm = Call(C_ChallengeMode.GetMapUIInfo, mapID)
        if nm then return nm end
    end
    return Call(GetInstanceInfo) or "Mythic+"
end

-- SPEC KEYS MUST NOT BE BUILT FROM LOCALIZED STRINGS.
--
-- This was `UnitClass("player")` (first return) .. ":" ..
-- `GetSpecializationInfo(idx)` (second return). Both are LOCALIZED. On
-- a deDE client that produces "Priester:Disziplin"; SpecData's keys are
-- English, so nothing matched and the player got no reference at all -
-- silently, with an empty panel and no error to explain it. Every
-- non-English client was in that state.
--
-- The numeric specialization ID is locale-independent and stable, and
-- GetSpecializationInfo already returns it as its FIRST value - the old
-- code fetched it and discarded it.
--
-- Keys here are verbatim from SpecData (spaces included: "Death
-- Knight:Blood", "Hunter:Beast Mastery"). A typo here is a spec that
-- silently gets no reference, so they are checked against the emitted
-- key list, not typed from memory.
local SPEC_KEY_BY_ID = NS.GameLists.specs   -- its entries: GameLists.lua (task 16)
NS.SPEC_KEY_BY_ID = SPEC_KEY_BY_ID

-- The class TOKEN (UnitClass's second return) is also locale-free, so a
-- spec id we do not know yet still resolves its class correctly. Used
-- only for the fallback below and for diagnostics.
local CLASS_BY_TOKEN = NS.GameLists.classes   -- its entries: GameLists.lua (task 16)
NS.CLASS_BY_TOKEN = CLASS_BY_TOKEN

-- Returns key, specID, unknownID
--   key        the English "Class:Spec" SpecData uses, or nil
--   specID     what the client reported, for diagnostics
--   unknownID  true when the id is real but not in the table above,
--              which is how a spec added after this build (Devourer,
--              and anything Blizzard ships next) announces itself
--              instead of silently resolving to nothing.
local function ResolveSpecKey()
    -- DEMO SCENE: while a /hind demo scene is on, the scene answers.
    if NS.DemoScene then return NS.DemoScene.specKey, NS.DemoScene.specID end
    local idx = Call(GetSpecialization)
    local specID = idx and Call(GetSpecializationInfo, idx)
    if specID and SPEC_KEY_BY_ID[specID] then
        return SPEC_KEY_BY_ID[specID], specID, false
    end
    -- Unknown id. The class still resolves locale-free; the spec name
    -- does not, so this only lands on an English client. Better than
    -- nothing, and flagged rather than silent.
    local _, token = Call(UnitClass, "player")
    local cls = token and CLASS_BY_TOKEN[token]
    local specName = idx and select(2, Call(GetSpecializationInfo, idx))
    if cls and specName then
        return cls .. ":" .. specName, specID, true
    end
    return nil, specID, true
end
NS.ResolveSpecKey = ResolveSpecKey

local function CurrentSpecKey()
    -- A test seam, and nothing else. harness_selfconsistency drives the
    -- engine across every profile in the artifact, which is impossible
    -- while the answer is pinned to whatever spec the client reports.
    -- Never set at runtime: no addon code assigns it.
    if NS.SpecKeyOverride then return NS.SpecKeyOverride end
    local key, specID = ResolveSpecKey()
    -- Callers concatenate and print this, so it must be a string.
    return key or ("unknown:" .. tostring(specID or "?"))
end
NS.CurrentSpecKey = CurrentSpecKey

-- Read this pull's totals from the client's own damage meter.
--
-- CLEU IS GONE FOR ADDONS ON 12.x. Details gates its combat log
-- registration behind `buildInfo < 120000` and its framework calls the
-- era "AddonApocalypse"; on a 120100 client it never registers CLEU.
-- That is why RegisterEvent reported success while IsEventRegistered
-- said no, and why a frame receiving 1608 spellcast events saw zero
-- combat log lines. Not a bug in this addon - a platform change.
--
-- Blizzard's replacement gives more than the old parser did, and gives
-- it after combat, which is what an after-action report wants. Field
-- names below are taken from Details' own accessors, not guessed:
--   session -> combatSources[], totalAmount, durationSeconds
--   source  -> name, sourceGUID, totalAmount, amountPerSecond,
--              isLocalPlayer, deathRecapID, sourceCreatureID
--   spell   -> spellID, totalAmount, amountPerSecond, overkillAmount
--
-- Every read is guarded: Details calls issecretvalue() on these fields
-- before using them, so some are protected in some states.
local function ReadDamageMeter(wholeRun)
    if not C_DamageMeter or not Enum or not Enum.DamageMeterType then
        return nil, "C_DamageMeter not present on this client"
    end
    -- SESSION SCOPE HAS TO MATCH THE PULL.
    --
    -- MEASURED: reading Current inside a dungeon returned 3,460 healing
    -- and 74,957 damage - one trash pull, not the run. Hindsight
    -- records a key as ONE pull covering the whole dungeon, so scoring
    -- it against a single segment would compare a 25-minute run to
    -- twenty seconds of it.
    --   Overall = 0, Current = 1, Expired = 2 (confirmed live)
    local ST = Enum.DamageMeterSessionType
    -- TRY MORE THAN ONE SCOPE.
    --
    -- MEASURED: read at ENCOUNTER_END the Current session reported "no
    -- local player", yet running /hind dm by hand seconds later found
    -- the player with full totals. The session the pull belongs to has
    -- rolled or not yet settled at the moment the encounter ends, so a
    -- single scope is a coin flip.
    --
    -- Preference order still reflects intent - a key is one pull across
    -- the whole dungeon, a boss pull is the current segment - but
    -- whichever scope actually contains the player wins over an empty
    -- answer from the preferred one.
    local order = wholeRun
        and { (ST and ST.Overall) or 0, (ST and ST.Current) or 1,
              (ST and ST.Expired) or 2 }
        or { (ST and ST.Current) or 1, (ST and ST.Overall) or 0,
             (ST and ST.Expired) or 2 }
    local sessionType = order[1]
    local out = {}

    local function readTotals(dataType, key)
        if dataType == nil then return end
        local ok, s = pcall(C_DamageMeter.GetCombatSessionFromType,
            sessionType, dataType)
        if not ok or type(s) ~= "table" then return end
        if out.duration == nil and not Secret(s.durationSeconds) then
            out.duration = tonumber(s.durationSeconds)
        end
        for _, src in ipairs(s.combatSources or {}) do
            -- isLocalPlayer is how Details finds the player: no GUID
            -- matching, no name comparison, no locale dependency.
            if src.isLocalPlayer then
                if not Secret(src.totalAmount) then
                    out[key] = tonumber(src.totalAmount) or 0
                end
                if not Secret(src.amountPerSecond) then
                    out[key .. "PerSec"] = tonumber(src.amountPerSecond) or 0
                end
                if out.guid == nil and not Secret(src.sourceGUID) then
                    out.guid = src.sourceGUID
                end
                break
            end
        end
    end

    -- CONFIRMED from a live /hind dm on 12.1:
    --   DamageDone=0 Dps=1 HealingDone=2 Hps=3 Absorbs=4 Interrupts=5
    --   Dispels=6 DamageTaken=7 AvoidableDamageTaken=8 Deaths=9
    --   EnemyDamageTaken=10
    --   SessionType: Overall=0 Current=1 Expired=2
    local E = Enum.DamageMeterType
    readTotals(E.HealingDone, "healing")
    readTotals(E.DamageDone, "damage")
    readTotals(E.Absorbs, "absorbs")
    -- Damage taken, and the part of it Blizzard itself classes as
    -- avoidable. The second is the single most useful number the client
    -- has ever given this addon for Survival: it is the game saying
    -- which damage the player was not supposed to eat, rather than
    -- Hindsight inferring it from a telegraph flag.
    readTotals(E.DamageTaken, "taken")
    readTotals(E.AvoidableDamageTaken, "avoidable")

    -- Per-spell breakdowns. The spell record carries spellID,
    -- totalAmount, amountPerSecond, overkillAmount, isAvoidable and
    -- isDeadly - confirmed live. There is NO overheal field anywhere in
    -- the session, the source or the spell, which settles that question.
    local function readSpells(dataType, key)
        if dataType == nil or not C_DamageMeter.GetCombatSessionSourceFromType
        then return end
        local ok, container = pcall(
            C_DamageMeter.GetCombatSessionSourceFromType,
            sessionType, dataType, out.guid)
        if not ok or type(container) ~= "table"
            or not container.combatSpells then return end
        local t = {}
        for _, sp in ipairs(container.combatSpells) do
            local id = (not Secret(sp.spellID)) and tonumber(sp.spellID)
            local amt = (not Secret(sp.totalAmount))
                and tonumber(sp.totalAmount)
            if id and amt then
                t[id] = {
                    amount = amt,
                    perSec = (not Secret(sp.amountPerSecond))
                        and tonumber(sp.amountPerSecond) or nil,
                    -- Blizzard's own judgement, not ours
                    avoidable = sp.isAvoidable and true or false,
                    deadly = sp.isDeadly and true or false,
                }
            end
        end
        out[key] = t
    end
    readSpells(E.HealingDone, "healSpells")
    readSpells(E.DamageDone, "damageSpells")
    readSpells(E.AvoidableDamageTaken, "avoidableSpells")
    readSpells(E.DamageTaken, "takenSpells")

    if out.healing == nil and out.damage == nil then
        -- Nothing in the preferred scope. Try the others before giving
        -- up: an empty preferred answer is not evidence of no data.
        for i = 2, #order do
            sessionType = order[i]
            readTotals(E.HealingDone, "healing")
            readTotals(E.DamageDone, "damage")
            readTotals(E.Absorbs, "absorbs")
            readTotals(E.DamageTaken, "taken")
            readTotals(E.AvoidableDamageTaken, "avoidable")
            if out.healing or out.damage then
                readSpells(E.HealingDone, "healSpells")
                readSpells(E.DamageDone, "damageSpells")
                readSpells(E.AvoidableDamageTaken, "avoidableSpells")
                readSpells(E.DamageTaken, "takenSpells")
                out.scope = sessionType
                return out
            end
        end
        return nil, "no local player in any session scope"
    end
    out.scope = sessionType
    return out
end
NS.ReadDamageMeter = ReadDamageMeter

local function EndPull()
    -- No sampler figures are saved (Dec 26): NS.TankUptime works a
    -- tank's uptime out from the presses when the pull is read.
    local p = NS.pull
    if not p then return end
    p.duration = GetTime() - p.started
    -- CPM is computed over the time you were ALIVE and able to cast.
    -- On a boss pull that is correct: you die at 1:30 of a 5:00 wipe and
    -- stay dead, so dividing by 5:00 would understate your rate against
    -- a reference drawn from kills where nobody died.
    --
    -- A KEY IS THE OPPOSITE CASE. You get resurrected and keep playing,
    -- so every cast after your first death still lands in p.counts while
    -- diedAt froze the denominator at the moment you fell. A 26-minute
    -- run with a death at 9:30 divided 26 minutes of casts by 9.5, and
    -- every single ability came back roughly 2-3x the reference - which
    -- reads as "you cast more of everything" rather than as a bug. The
    -- reference's runSeconds is the whole run including the deaths those
    -- parties had, so the symmetric denominator is the whole run.
    if p.kind == "key" then
        p.activeDuration = p.duration
    else
        p.activeDuration = p.diedAt or p.duration
    end
    p.role = NS.PlayerRole and NS.PlayerRole() or "DAMAGER"
    p.kind = p.kind or "boss"
    p.specKey = CurrentSpecKey()
    -- the gap rule this pull's gaps were counted under (ruling 007): an
    -- Evoker pull from before 1.10.1 counted every empower hold as a
    -- gap, and x0_gaps.py / GapCheck must be able to tell them apart
    p.gapRule = NS.GAP_RULE
    -- Hero tree is part of the build, so it is part of the pull's
    -- identity. Without it a Voidweaver pull stayed "compatible" after
    -- swapping to Archon: same spec key, completely different rotation,
    -- compared against whichever reference the new tree resolved to.
    p.buildKey = NS.CurrentBuildKey and NS.CurrentBuildKey() or p.specKey

    -- THE BUILD ITSELF, NOT JUST ITS KEY.
    --
    -- buildKey is spec plus subtree, which is enough to pick the right
    -- reference bucket and NOT enough to reconstruct what was talented:
    -- two different loadouts on one hero tree share a key. So a pull
    -- from an earlier build could have its cast rates compared - the
    -- bucket is known - while BUILD had nothing to show, and showing
    -- the CURRENT talents beside an old pull's casts would be two
    -- builds on one screen.
    --
    -- Stored in a pool keyed by the loadout string, which is already
    -- the addon's canonical form for a build, is unique per loadout,
    -- and is importable - so the snapshot doubles as "the build I ran
    -- that key on", which a player has no other way to recover.
    -- Deduplication is then free: the same build recorded twice is one
    -- entry, and six keys on six builds cost six snapshots rather than
    -- fifty-one.
    --
    -- Written at pull END, out of the opening hot path, and only when
    -- absent. A failure here costs the snapshot and nothing else: the
    -- pull is already complete and the cast comparison never needed it.
    -- GUARDED, NOT pcall'd. A bare pcall here would swallow a failure
    -- permanently: the snapshot would never be written, nothing on any
    -- screen would say so, and the feature that cannot be backfilled
    -- would quietly not be recording. NS.Guard records to
    -- MythicMirrorDB.errors, which the self test already reports under
    -- "no internal errors recorded" - so a broken snapshot shows up in
    -- the one place a user is already told to look.
    if NS.PurchasedEntries and NS.EncodeLoadout then
        MythicMirrorDB = MythicMirrorDB or {}
        -- `str` is set inside, not returned: Guard's wrapper returns
        -- whatever the guarded function returns only when it succeeds,
        -- and on failure the distinction between "no build" and "the
        -- snapshot broke" belongs in the error log rather than in a
        -- boolean nobody reads.
        local str
        -- NS.Guarded, NOT NS.Guard. Guard lives on the MythicMirror
        -- namespace (NS.MM); on this one it is nil. 1.8.4 and 1.8.5
        -- called NS.Guard here, which threw inside EndPull BEFORE the
        -- pull was saved - so every pull, key and boss alike, was
        -- recorded in full and then lost at the finish line. Execution
        -- stayed empty for every player while Build and Survival, which
        -- read other sources, looked fine. harness_pullsave drives a
        -- whole pull through the real event handlers so this cannot
        -- recur unseen.
        NS.Guarded(function()
            local entries, granted = NS.PurchasedEntries()
            if not entries or not next(entries) then return nil end
            local encoded = NS.EncodeLoadout(entries, granted)
            if not encoded then return nil end
            MythicMirrorDB.builds = MythicMirrorDB.builds or {}
            if not MythicMirrorDB.builds[encoded] then
                -- The entry map is what a talent comparison consumes;
                -- the string is what a player can paste back in. Both,
                -- because neither substitutes for the other.
                local copy = {}
                for e, r in pairs(entries) do copy[e] = r end
                MythicMirrorDB.builds[encoded] = {
                    entries = copy,
                    specKey = p.specKey,
                    buildKey = p.buildKey,
                    heroName = p.heroName,
                    at = time(),
                }
            end
            str = encoded
        end, "buildSnapshot")()
        if str then p.build = str end
    end
    -- Identifies THIS pull for the diff cache. EndPull already calls
    -- InvalidateDiff, so this is belt and braces - but a cache whose key
    -- names the pull it came from cannot return a previous pull's
    -- analysis, whatever forgets to invalidate.
    p.stamp = (Call(GetTime) or 0)
    p.heroTree = select(2, NS.CurrentBuildKey and NS.CurrentBuildKey())
    NS.pull = nil
    HindsightCharDB = HindsightCharDB or {}
    -- Per character only. The account-wide copy meant /hind rotation on an
    -- alt compared against your MAIN's last pull, and doubled the
    -- SavedVariables footprint of every pull for nothing.
    -- Totals from the client's own meter, read at pull end. This is
    -- the 12.x replacement for the combat log parsing that no longer
    -- works, and it is read here - after combat - because that is when
    -- the session is complete and the values are least likely to be
    -- protected.
    do
        -- A key is recorded as one pull spanning the whole dungeon, so
        -- it needs the Overall session; a boss pull is the current one.
        local dm, why = ReadDamageMeter(p.kind == "key")
        p.dm = dm
        p.dmError = (not dm) and why or nil
        -- Feed the existing overheal path if the meter gave us spells.
        -- p.heal keeps its shape (total = EFFECTIVE, over separate) so
        -- every consumer downstream is unchanged.
        -- OVERHEAL IS NOT AVAILABLE ON 12.x.
        --
        -- Confirmed by probing the live API: the session carries
        -- combatSources/durationSeconds/maxAmount/totalAmount, the
        -- source carries totalAmount/amountPerSecond/name/GUID/class,
        -- and the spell carries spellID/totalAmount/amountPerSecond/
        -- overkillAmount/isAvoidable/isDeadly. There is no overheal
        -- field at any level, and CLEU - the only other route - is no
        -- longer available to addons.
        --
        -- So p.heal records EFFECTIVE healing with over = 0, and the
        -- overheal comparison is withdrawn rather than estimated. The
        -- reference still carries an overheal figure from Warcraft
        -- Logs; showing it against a zero we cannot measure would be
        -- the exact kind of confident wrong number this addon exists
        -- to avoid.
        if dm and dm.healing and dm.healing > 0 then
            p.heal = p.heal or { total = 0, over = 0, byId = {} }
            if p.heal.total == 0 then
                p.heal.total = dm.healing
                p.heal.over = 0
                p.heal.overUnavailable = true
                for id, rec in pairs(dm.healSpells or {}) do
                    local c = Canon(id)
                    local cur = p.heal.byId[c]
                    if not cur then cur = { 0, 0 } p.heal.byId[c] = cur end
                    cur[1] = cur[1] + (rec.amount or 0)
                end
            end
        end
    end
    -- AND TRY AGAIN SHORTLY.
    --
    -- The session is not always settled the instant a pull ends: a live
    -- read at ENCOUNTER_END returned "no local player" while a manual
    -- probe seconds later had the full totals. One retry costs nothing
    -- and turns a blank Healing section into a populated one.
    if not p.dm then
        C_Timer.After(1.5, function()
            local late = ReadDamageMeter(p.kind == "key")
            if late and (late.healing or late.damage) then
                p.dm = late
                p.dmError = nil
                if late.healing and late.healing > 0 then
                    p.heal = p.heal or { total = 0, over = 0, byId = {} }
                    p.heal.total = late.healing
                    p.heal.over = 0
                    p.heal.overUnavailable = true
                    for id, rec in pairs(late.healSpells or {}) do
                        local c = Canon(id)
                        local cur = p.heal.byId[c]
                        if not cur then cur = { 0, 0 } p.heal.byId[c] = cur end
                        cur[1] = cur[1] + (rec.amount or 0)
                    end
                end
                if NS.InvalidateDiff then NS.InvalidateDiff("meter late read") end
                if NS.Refresh then NS.Refresh() end
            end
        end)
    end
    HindsightCharDB.lastPull = p
    -- ONE PULL PER ENCOUNTER, not one pull.
    --
    -- Every panel that describes "your pull" read a single slot that
    -- the next pull anywhere overwrote. Pick Ula'tek in the dropdown
    -- after a Sentinels attempt and the Overview described Sentinels
    -- under Ula'tek's heading - a comparison between two different
    -- fights presented as one.
    --
    -- Keyed by encounter id, which is what the dropdown selects. A key
    -- run stores under its own id the same way, so switching between a
    -- dungeon and a boss no longer swaps the numbers underneath.
    if p.encounterID then
        HindsightCharDB.pulls = HindsightCharDB.pulls or {}
        p.savedAt = time()
        HindsightCharDB.pulls[tostring(p.encounterID)] = p
        -- Bounded. A pull carries its cast list and now its mechanics,
        -- so an unpruned table of every boss a character has ever
        -- pulled is a SavedVariables file that grows for the life of
        -- the account. Keep the most recent PULL_KEEP encounters.
        local store = HindsightCharDB.pulls
        local n, oldestK, oldestT = 0, nil, nil
        for k, v in pairs(store) do
            n = n + 1
            local ts = (type(v) == "table" and v.savedAt) or 0
            if not oldestT or ts < oldestT then oldestK, oldestT = k, ts end
        end
        while n > PULL_KEEP and oldestK do
            store[oldestK] = nil
            n, oldestK, oldestT = 0, nil, nil
            for k, v in pairs(store) do
                n = n + 1
                local ts = (type(v) == "table" and v.savedAt) or 0
                if not oldestT or ts < oldestT then oldestK, oldestT = k, ts end
            end
        end
    end
    -- Fold the reference the same way this pull was folded. The pull
    -- just recorded which raw ids the log emitted and what they were
    -- folded to; applying that now means the very first view of this
    -- pull compares like with like, rather than being correct only
    -- after a reload.
    -- Remember what Hindsight found on this pull (NS.LogFindings), once the
    -- late meter read (1.5s) and the survival module's save have run.
    if NS.LogFindings and C_Timer and C_Timer.After then
        C_Timer.After(2, NS.Guarded(function() NS.LogFindings(p) end, "findinglog"))
    end
    if NS.SeedEquivFromPull then NS.SeedEquivFromPull() end
    -- new evidence: whatever the diff cache holds is now stale
    if NS.InvalidateDiff then NS.InvalidateDiff("pull recorded") end
    if NS.Refresh then NS.Refresh() end
    -- Release 1, task 10: after a pull, chat says one thing, the fix
    -- (NS.CoachChat, at "Pull results"). This line printed at every chat
    -- level, quiet included; it is now for "Everything" only.
    local lvl = NS.MM and NS.MM.ChatLevel and NS.MM.ChatLevel() or "quiet"
    if lvl ~= "verbose" then return end
    NS.Print(string.format("pull recorded: %s over %s. /hind rotation",
        NS.Plural(p.events, "cast"),
        SecondsToClock and SecondsToClock(p.duration) or
        string.format("%.0fs", p.duration)))
end

-- Downtime is time the character could have been casting and wasn't.
-- Measuring between two SUCCEEDED events counts the next spell's own
-- cast or channel in full, so every Shadow Bolt scored as a dead GCD -
-- a 42-cast/min pull was reporting 97 seconds of "dead air" in 229s.
-- Track when casting actually ENDED and measure from there.
--
-- GCD_ASSUMED is a stated assumption, not a measurement: on 12.0
-- C_Spell.GetSpellCooldown(61304) is a secret value in combat, so the
-- real GCD is unreadable exactly when it matters. The caption says so.
local GCD_ASSUMED = 1.0

local function NoteGapBefore(t)
    local p = NS.pull
    if not p then return end
    local gap = t - (p.busyUntil or 0)
    if gap > 0 and gap < 60 then
        p.gaps[#p.gaps + 1] = gap
        -- keep WHEN the silence happened so it can be drawn as a
        -- timeline rather than reduced to a count
        if gap > DEAD_GCD then
            p.dead = p.dead or {}
            p.dead[#p.dead + 1] = { at = p.busyUntil or 0, len = gap }
        end
    end
end

local function Busy(t)
    local p = NS.pull
    if p then p.busyUntil = math.max(p.busyUntil or 0, t) end
end

-- A mount is a learned spell, so IsPlayerSpell says yes and every
-- castability test we have waves it through. Sky Golem showed up in a
-- key's cast list at 0.2/min, counting toward the player's total and
-- their spell mix. Mounting between packs is a real thing players do -
-- it is just not a rotational decision, and it should no more occupy a
-- cast slot than a Fireworks Hat occupies an opener slot. Filtered at
-- record time so it never enters the data at all.
local mountCache = {}
local function IsMountSpell(id)
    if mountCache[id] == nil then
        local m = Call(C_MountJournal and C_MountJournal.GetMountFromSpell, id)
        mountCache[id] = (m and true) or false
    end
    return mountCache[id]
end
NS.IsMountSpell = IsMountSpell

-- Declared here, above NoteCast, because the recorder needs it:
-- a SUCCEEDED event for a spell the client says is not in the
-- spellbook is a channel bolt or a proc, not a player's decision.
local CASTABLE_CACHE, CASTABLE_FOR = {}, nil
-- TALENTS CHANGE WHAT IS CASTABLE (cleanup 4, owner, Dec 27). The cache
-- was cleared only on a spec change (ReferenceCasts), so a spell talented
-- during the session stayed "not in your spellbook", and its row stayed
-- off the Casting page, until a /reload. Core.lua calls this on
-- TRAIT_CONFIG_UPDATED, PLAYER_TALENT_UPDATE and SPELLS_CHANGED. Cleared
-- in place: nothing is allocated, whenever the event comes.
function NS.ResetCastable()
    for k in pairs(CASTABLE_CACHE) do CASTABLE_CACHE[k] = nil end
end

-- IsPlayerSpell / IsSpellKnown / IsSpellKnownOrOverridesKnown ONLY.
--
-- This used to have a third branch: if the spell's name resolves and it
-- is not passive, treat it as castable. That waved through every derived
-- ability in the game - Shadowy Apparition resolves to a name and is not
-- passive - so the filter never fired on the exact case it was written
-- for. A permissive fallback in a filter is the filter not existing.
--
-- IsSpellKnownOrOverridesKnown is NOT that fallback: it is still the
-- client's own authority, and it answers the one case the other two
-- miss - override spells. Void Blast replaces Smite while Entropic
-- Rift is up, so IsPlayerSpell says no for the Voidweaver's own kit,
-- and the tab told a Voidweaver "Not in your spellbook: Void Blast" -
-- quarantining the hero tree's signature button for the exact player
-- whose tree it is.
local function LooksCastable(id)
    -- DEMO SCENE: while a /hind demo scene is on, the scene answers.
    -- Its own spellbook, never cached: the player's class is not the
    -- scene's, and a cached answer would outlive the demo.
    if NS.DemoScene then return NS.DemoScene.castable[id] == true end
    if CASTABLE_CACHE[id] ~= nil then return CASTABLE_CACHE[id] end
    local ok = (Call(IsPlayerSpell, id) and true)
        or (Call(IsSpellKnown, id) and true)
        or (Call(IsSpellKnownOrOverridesKnown, id) and true) or false
    CASTABLE_CACHE[id] = ok
    return ok
end

-- WHICH BUTTON CAST THIS, for castability only.
--
-- An override's raw id is not in the spellbook (450215 Void Blast), so
-- the filter used to test the FOLDED id. Nothing folds now, so it asks
-- instead what the button was: the hand-kept and talent-override links,
-- what an earlier pull learned in combat, or the client right now. The
-- answer decides WHETHER a cast counts - never which row it lands in.
-- A channel bolt maps to nothing (measured live: Penance's bolt reads
-- NOT IN SPELLBOOK and was correctly dropped), so it still does not count.
local function PressedVia(id)
    local v = NS.AbilityRelations.pressedVia[id]
    if v then return v end
    local learned = HindsightDB and HindsightDB.pressedVia
        and HindsightDB.pressedVia[id]
    if learned then return learned end
    local base = Call(C_Spell and C_Spell.GetBaseSpell, id)
        or Call(FindBaseSpellByID, id)
    if base and base ~= 0 and base ~= id then return base end
    return nil
end
local function Pressable(id)
    if LooksCastable(id) then return true end
    local via = PressedVia(id)
    return (via ~= nil and LooksCastable(via)) and true or false
end
NS.Pressable = Pressable
NS.PressedVia = PressedVia

local FILT_PER_ID, FILT_MAX = 12, 100
NS.FILT_LIMITS = { perId = FILT_PER_ID, max = FILT_MAX }

local function NoteCast(spellID)
    local p = NS.pull
    if not p or Secret(spellID) then return end
    local t = GetTime() - p.started

    -- Canon FIRST: dedup compared a raw id against a canonical one, so
    -- for any spell where Canon(id) ~= id (Malefic Grasp standing in for
    -- Drain Soul - the exact case Canon exists for) the dedup never
    -- fired and repeats were double-counted.
    if IsMountSpell(spellID) then return end
    -- Before folding, note which variant this character actually
    -- pressed. This is the only authoritative answer to "what should
    -- this row be called", and it is available for free right here.
    local raw = spellID
    spellID = Canon(spellID)      -- folds only on the player's /hind equiv
    -- LEARN WHICH BUTTON, NEVER FOLD (2026-09-27).
    --
    -- This used to write every in-combat fold into HindsightDB.equiv -
    -- the player's own table - because the client answers
    -- GetBaseSpell(450215) = 585 only while the override is up, and the
    -- reference, folded out of combat, disagreed. Every spell id is now
    -- its own action, so both sides keep 450215 and match directly.
    -- What is still worth capturing while it is observable is WHICH
    -- button cast the id, so the reference side (checked out of combat)
    -- can tell that 450215 is a press and not a proc. Stored for
    -- castability only; Canon never reads it.
    do
        local base = Call(C_Spell and C_Spell.GetBaseSpell, raw)
            or Call(FindBaseSpellByID, raw)
        if base and base ~= 0 and base ~= raw and LooksCastable(base)
           and not LooksCastable(raw) then
            HindsightDB = HindsightDB or {}
            HindsightDB.pressedVia = HindsightDB.pressedVia or {}
            HindsightDB.pressedVia[raw] = base
        end
    end
    -- Record the variant pressed even when it IS the base. This only
    -- fired for morphs, so a player who casts the plain form recorded
    -- nothing and the order-dependent CanonFrom table named the row -
    -- which is how an Archon priest casting Mind Blast saw the row
    -- titled "Void Blast", a Voidweaver ability. The shipped
    -- SpellEquivalents seed guarantees CanonFrom holds the morph, so
    -- the base caster loses every time unless their own cast is
    -- recorded too.
    do
        NS.CanonOwn = NS.CanonOwn or {}
        NS.CanonOwn[spellID] = raw
        -- Also store it ON the pull. NS.CanonOwn is a live table that
        -- empties on /reload, and a player who reloads before opening
        -- the addon would see the row revert to the reference's
        -- variant - which is almost certainly when this was noticed,
        -- since nobody reads the panel mid-pull. Saved with the pull,
        -- the label is as durable as the data it describes.
        local p2 = NS.pull
        if p2 then
            p2.ownVariant = p2.ownVariant or {}
            p2.ownVariant[spellID] = raw
        end
    end

    -- dedup: the client repeats some events within the same instant
    if p.lastID == spellID and p.lastAt and (t - p.lastAt) < 0.15 then return end
    p.events = p.events + 1
    -- NOT EVERY SUCCEEDED EVENT IS A DECISION.
    --
    -- MEASURED, from /hind casts on a live pull:
    --   47666   Penance            you 27.7  NOT IN SPELLBOOK
    --   47750   Penance            you  1.2  NOT IN SPELLBOOK
    --   1263768 Light's Blessing   you  0.8  NOT IN SPELLBOOK
    --   1293316 Empowering Venom   you  0.6  NOT IN SPELLBOOK
    --   421453  Ultimate Penitence you  0.2  in spellbook
    --
    -- UNIT_SPELLCAST_SUCCEEDED fires per bolt for some channels under
    -- the BOLT's id, and for proc effects the player never pressed.
    -- Those ids are not in the spellbook, and Warcraft Logs does not
    -- list them either - which is why Penance read 27.7/min against a
    -- reference of 8.7, a rate no one can press.
    --
    -- Checked AFTER the fold, deliberately: the raw id of an override
    -- (450215 Void Blast) is itself not in the spellbook, and testing
    -- before folding would discard the player's main ability. The
    -- folded id (585) is, so the override survives and the bolt does
    -- not. Filtered counts are kept for /hind casts rather than
    -- silently dropped.
    -- ITEM USES, WITH TIMES (1.10.0). A potion or Healthstone is not in
    -- the spellbook (measured: the 2026-10-12 probe night recorded none
    -- of 6 Healthstones and 11 potions as casts), so it was only counted
    -- below. "Your last 10 s" must show it (ruling 003): it keeps its
    -- time, apart from castAt, so the execution comparison never sees it
    -- whichever way the client classes it.
    if NS.itemSpells and NS.itemSpells[spellID] then
        p.itemAt, p.itemID = p.itemAt or {}, p.itemID or {}
        if #p.itemAt < 100 then
            p.itemAt[#p.itemAt + 1] = math.floor(t * 10) / 10
            p.itemID[#p.itemID + 1] = spellID
        end
        p.filtered = p.filtered or {}
        p.filtered[spellID] = (p.filtered[spellID] or 0) + 1
        return
    end
    if not Pressable(spellID) then
        p.filtered = p.filtered or {}
        p.filtered[spellID] = (p.filtered[spellID] or 0) + 1
        -- SET ASIDE, WITH TIMES (task 12 research). The count alone lost
        -- when they happened: Stasis's release (370564) is reported, set
        -- aside here, and is what says when Stasis was pressed. Kept
        -- apart from castAt, so nothing compared or shown reads it. The
        -- first 12 of an id in a pull, 100 in all.
        if p.filtered[spellID] <= FILT_PER_ID then
            p.filtAt, p.filtID = p.filtAt or {}, p.filtID or {}
            if #p.filtAt < FILT_MAX then
                p.filtAt[#p.filtAt + 1] = math.floor(t * 10) / 10
                p.filtID[#p.filtID + 1] = spellID
            end
        end
        return
    end
    p.counts[spellID] = (p.counts[spellID] or 0) + 1
    if p.lastID then
        local a = p.lastID
        p.trans = p.trans or {}
        p.trans[a] = p.trans[a] or {}
        p.trans[a][spellID] = (p.trans[a][spellID] or 0) + 1
    end
    -- The reference opener from WCL contains off-GCD casts (racials,
    -- trinkets, Vampiric Blood) because the log has no such filter.
    -- Dropping ours produced two sequences built by different rules, and
    -- every missing entry shifted all later positions - which is what
    -- most "(off by one)" markers actually were. Record everything and
    -- flag it; the comparison decides what to align on.
    local offGCD = p.lastAt and (t - p.lastAt) < 0.3
    if #p.seq < OPENER_LEN then
        p.seq[#p.seq + 1] = spellID
        p.seqOff = p.seqOff or {}
        p.seqOff[#p.seq] = offGCD or nil
    end
    -- EVERY cast, with WHEN. p.seq stops at OPENER_LEN because it
    -- exists to compare openers; a timeline needs the whole pull, and
    -- it needs seconds rather than ordinals. Two flat arrays instead of
    -- a table per cast: a six-minute pull at 35 casts a minute is a bit
    -- over two hundred entries, and this is written to a saved
    -- variable that is read back on every login.
    --
    -- Offsets from the pull start, not GetTime(): the value is
    -- meaningful on its own after a reload, and it is what the drawing
    -- code wants anyway.
    p.castAt = p.castAt or {}
    p.castID = p.castID or {}
    local n = #p.castAt + 1
    -- `t` is ALREADY pull-relative - NoteCast opens with
    -- `local t = GetTime() - p.started`. Subtracting p.started a second
    -- time (which the first draft of this did) gives roughly negative
    -- one point two million, and every cast would have plotted off the
    -- left edge of the timeline. Nothing would have errored: the strip
    -- would just have looked empty, and "empty" is indistinguishable
    -- from "no casts recorded yet" on a feature this new.
    p.castAt[n] = math.floor(t * 10) / 10
    p.castID[n] = spellID
    if offGCD then p.offGCD = (p.offGCD or 0) + 1 end
    -- gap recording lives in the cast-lifecycle handlers now
    p.lastAt, p.lastID = t, spellID
end

local f = CreateFrame("Frame")
f:RegisterEvent("ENCOUNTER_START")
f:RegisterEvent("ENCOUNTER_END")
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_SUCCEEDED")
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_START")
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_STOP")
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_CHANNEL_START")
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_CHANNEL_STOP")
-- Empowered casts (Evoker) are held like a channel. Measured on the
-- 2026-10-12 probe night against the combat log: Hindsight's cast time
-- for an empowered spell sits at the empower's START (median +0.00 s,
-- 262 casts), and the hold runs on to its release (-0.66 s median from
-- the cast to release, up to 2+ s). With no empower events registered,
-- the hold read as idle time and inflated CASTING GAPS for every
-- Evoker. Probe.lua showed these two events arrive, readably, once per
-- empowered cast.
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_EMPOWER_START")
pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_EMPOWER_STOP")
pcall(f.RegisterEvent, f, "PLAYER_DEAD")
pcall(f.RegisterEvent, f, "CHALLENGE_MODE_START")
pcall(f.RegisterEvent, f, "CHALLENGE_MODE_COMPLETED")
pcall(f.RegisterEvent, f, "CHALLENGE_MODE_RESET")
-- Out-of-combat stretches in a key (1.9.0): the casting strip tells the
-- walk between packs from a gap in a fight.
pcall(f.RegisterEvent, f, "PLAYER_REGEN_ENABLED")
pcall(f.RegisterEvent, f, "PLAYER_REGEN_DISABLED")
-- Blizzard's boss warnings. Either may not exist on a given client;
-- whether each registered is recorded, so the probe can say so.
NS.blizzWarnRegistered = {
    ENCOUNTER_WARNING = pcall(f.RegisterEvent, f, "ENCOUNTER_WARNING") or false,
    ENCOUNTER_TIMELINE_EVENT_ADDED =
        pcall(f.RegisterEvent, f, "ENCOUNTER_TIMELINE_EVENT_ADDED") or false,
}

-- Overhealing is the healer's dead GCD: the part of the cast that did
-- nothing. It is the one healer number that compares honestly across
-- pulls, because unlike cast rate it barely moves with raid damage
-- taken. It is only readable from the combat log, so this is the one
-- place the addon touches CLEU - and only for healers, only during a
-- pull, and only for the player's own heals.
--
-- ITS OWN FRAME, REGISTERED AT LOAD.
--
-- MEASURED, from a live pull:
--   heal CLEU during last pull: REGISTER DID NOT TAKE
--   frame received: USC_SUCCEEDED x1608, USC_START x1230, ... (no CLEU)
--
-- The shared frame was handed 1608 spellcast events and not one combat
-- log event, and IsEventRegistered said no immediately after
-- RegisterEvent returned. The registration was being attempted from
-- ENCOUNTER_START - that is, as combat begins - so the most likely
-- explanation is that it cannot be done at that moment.
--
-- Registering once at load sidesteps the question entirely: the
-- subscription exists before any pull starts, and the handler decides
-- whether to record. The cost is one early-out per combat log line
-- outside a pull, which is a nil check.
local healFrame = CreateFrame("Frame")
local healerCLEU = false
local function WantHealTracking()
    -- ENABLE UNLESS THE CLIENT SAYS NO.
    --
    -- This was `IsHealer()`, which asks PlayerRole(), which falls back
    -- to "DAMAGER" whenever spec info is not readable yet. At
    -- ENCOUNTER_START that fallback is entirely plausible, and the cost
    -- of getting it wrong is total: CLEU is never registered, not one
    -- heal event is seen, and the panel tells a healer who just healed
    -- a raid boss that no healing was recorded. A live pull did exactly
    -- that.
    --
    -- The asymmetry matters. Tracking a non-healer costs a filtered
    -- branch on an event we may already be registered for; NOT tracking
    -- a healer costs the entire Overheal feature with no way to notice.
    -- So track whenever the answer is HEALER or unknown, and skip only
    -- when the client positively reports another role.
    local role = NS.PlayerRole and NS.PlayerRole()
    return role == nil or role == "HEALER"
end

local function NoteHeal(spellID, amount, overheal)
    local p = NS.pull
    if not p then return end
    amount = tonumber(amount) or 0
    overheal = tonumber(overheal) or 0
    if amount + overheal <= 0 then return end
    -- CLEU's `amount` INCLUDES the overheal: effective healing is
    -- amount - overhealing. Storing raw amount as `total` and then
    -- dividing by total + over counted the wasted portion twice in the
    -- denominator, so every live player's overheal fraction came out
    -- LOW - 400k wasted out of 1m healed is 40%, and this reported
    -- 28.6%. Silently wrong in the flattering direction, which is the
    -- worse direction for an addon that sells honesty - and invisible
    -- in the demo, which builds its heal table in the effective
    -- convention and therefore matched the formula the recorder didn't.
    -- Store effective; the formula everywhere else is already
    -- over / (total + over) and becomes correct.
    amount = math.max(0, amount - overheal)
    p.heal = p.heal or { total = 0, over = 0, byId = {} }
    p.heal.total = p.heal.total + amount
    p.heal.over = p.heal.over + overheal
    local id = Canon(spellID)
    local cur = p.heal.byId[id]
    if not cur then cur = { 0, 0 } p.heal.byId[id] = cur end
    cur[1] = cur[1] + amount
    cur[2] = cur[2] + overheal
end

local function SetHealTracking(on)
    -- The subscription lives on healFrame and is made at load, so this
    -- only records intent. Nothing is registered or unregistered here:
    -- doing that from ENCOUNTER_START is exactly what failed.
    healerCLEU = on and true or false
    NS.healTrackingState = on and "wanted" or "off"
    if NS.pull then NS.pull.healTracking = NS.healTrackingState end
end
-- Raiders pre-cast (Haunt, Shadow Bolt) before the boss is engaged, and
-- StartPull only fires on ENCOUNTER_START - so the real first casts of
-- the opener were being thrown away. Keep a short rolling buffer and
-- splice recent casts onto the front of the sequence.
-- The buffer reaches 40 s back (task 12 research: Stasis is pressed
-- before the pull, earlier than 10 s). The opener still takes only the
-- last 10 s (SplicePrePull's cutoff); the 40 s go to their own list.
local PRE_KEEP, PRE_OPENER = 40, 10
NS.PRE_LIMITS = { keep = PRE_KEEP, opener = PRE_OPENER }
local preRing = {}
local function NotePre(spellID, t)
    -- A secret id never enters the buffer: SplicePrePull writes these
    -- into the pull's counts and opener, which are saved, and a secret
    -- value must never reach SavedVariables. (Found by harness_withheld.)
    if spellID == nil or Secret(spellID) then return end
    preRing[#preRing + 1] = { id = spellID, t = t }
    while #preRing > 0 and (t - preRing[1].t) > PRE_KEEP do table.remove(preRing, 1) end
end

local function SplicePrePull()
    local p = NS.pull
    if not p then return end
    -- The ring buffer keeps 10 seconds and the splice used 5, so a
    -- Mind Blast cast on a countdown - the most common pre-pull there
    -- is - was captured and then discarded. Use the whole buffer: the
    -- ring already bounds how far back this can reach.
    local now = GetTime()
    local cutoff = now - PRE_OPENER
    local seen = 0
    local pre = {}
    -- PRESSES IN THE LAST 40 s BEFORE THE PULL, with negative times, in
    -- their own list (task 12 research). The same filters as below; the
    -- opener, counts and events are left to the 10 s rule.
    for _, e in ipairs(preRing) do
        local id = Canon(e.id)
        if e.t >= now - PRE_KEEP and not IsMountSpell(id)
           and not (NS.itemSpells and NS.itemSpells[id]) and Pressable(id) then
            p.preAt, p.preID = p.preAt or {}, p.preID or {}
            if #p.preAt < FILT_MAX then
                p.preAt[#p.preAt + 1] = math.floor((e.t - (p.started or now)) * 10) / 10
                p.preID[#p.preID + 1] = id
            end
        end
    end
    for _, e in ipairs(preRing) do
        if e.t >= cutoff then
            local id = Canon(e.id)
            seen = seen + 1
            -- THE SAME FILTERS AS NoteCast (J1). A Twin Flame proc from a
            -- pre-pull Emerald Blossom, or a pre-pull potion, was counted
            -- as a press: filed with what the client set aside instead.
            if IsMountSpell(id) then
                seen = seen - 1
            elseif (NS.itemSpells and NS.itemSpells[id]) or not Pressable(id) then
                p.filtered = p.filtered or {}
                p.filtered[id] = (p.filtered[id] or 0) + 1
            else
                pre[#pre + 1] = id
            end
        end
    end
    p.events = p.events + seen
    if #pre == 0 then return end
    local merged = {}
    for _, id in ipairs(pre) do merged[#merged + 1] = id end
    for _, id in ipairs(p.seq) do merged[#merged + 1] = id end
    while #merged > OPENER_LEN do table.remove(merged) end
    p.seq = merged
    p.prePull = #pre
    for _, id in ipairs(pre) do
        p.counts[id] = (p.counts[id] or 0) + 1
    end
end

f:SetScript("OnEvent", NS.Guarded(function(self, event, ...)
    -- WHAT DOES THIS FRAME ACTUALLY RECEIVE?
    --
    -- A live pull reported heal tracking "registered" and then zero
    -- combat log events - two facts that cannot both be true if the
    -- frame is getting CLEU. Rather than reason about which one is
    -- lying, count every event by name while a pull is open. Cheap (a
    -- table increment on events we already handle) and decisive: if
    -- COMBAT_LOG_EVENT_UNFILTERED never appears here, the frame is not
    -- receiving it, whatever RegisterEvent reported.
    if NS.pull then
        NS.pull.eventTally = NS.pull.eventTally or {}
        NS.pull.eventTally[event] = (NS.pull.eventTally[event] or 0) + 1
    end
    if event == "CHALLENGE_MODE_START" then
        -- One recording for the whole key, trash included.
        --
        -- NO pre-pull splice here. A keystone locks the group behind the
        -- wall until the timer starts, so there is nothing to pre-cast
        -- onto - and the ring buffer would happily splice in whatever
        -- was cast behind the wall (a pre-pot, a Healthstone, leftovers
        -- from the previous key) as though it were the opening of the
        -- run. Raids are the opposite case: pre-casting into a pull is
        -- real play, which is why ENCOUNTER_START still splices.
        StartPull(DungeonName(), "key")
        NS.playerGUID = NS.playerGUID or Call(UnitGUID, "player")
        SetHealTracking(WantHealTracking())
        return

    elseif event == "CHALLENGE_MODE_COMPLETED" then
        EndPull()
        SetHealTracking(false)
        return

    elseif event == "CHALLENGE_MODE_RESET" then
        -- key abandoned and restarted: the partial run is not comparable
        -- to a completed one, so discard rather than record a short key
        NS.pull = nil
        SetHealTracking(false)
        return

    elseif event == "ENCOUNTER_START" then
        -- A boss inside a key is part of the key, not a separate pull.
        -- Restarting here would throw away everything recorded on the
        -- trash leading up to it - which is most of the run.
        if NS.pull and NS.pull.kind == "key" then
            -- A KEY'S BOSS PULLS (1.9.0): noted - time and name - for the run
            -- strip. (p.bossAt is something else: every ability a boss unit
            -- cast, which the strip once printed as pulls.)
            local p = NS.pull
            local _, name = ...
            if p.started then
                p.encAt, p.encName = p.encAt or {}, p.encName or {}
                p.encAt[#p.encAt + 1] = GetTime() - p.started
                p.encName[#p.encName + 1] = (type(name) == "string" and name ~= "")
                    and name or "Boss"
            end
            return
        end
        local encID, name, difficulty = ...
        StartPull(tostring(name), "boss", encID)
        -- the difficulty this pull was on, so a comparison can say it
        -- (owner, 2026-10-25: "whatever difficulty you pulled should be
        -- shown")
        if NS.pull and tonumber(difficulty) and not (issecretvalue and issecretvalue(difficulty)) then
            NS.pull.difficultyID = tonumber(difficulty)
        end
        SplicePrePull()
        if NS.ProbePullStart then NS.ProbePullStart(NS.pull, difficulty) end
        NS.playerGUID = NS.playerGUID or Call(UnitGUID, "player")
        SetHealTracking(WantHealTracking())
        return
    elseif event == "ENCOUNTER_END" then
        if NS.pull and NS.pull.kind == "key" then return end
        local ended, success = NS.pull, select(5, ...)
        -- kill or wipe (ruling 6.2): top players' ranges are from kills
        if ended and not Secret(success) then
            if type(success) == "number" then ended.kill = (success == 1)
            elseif type(success) == "boolean" then ended.kill = success end
        end
        EndPull()
        if ended and NS.ProbePullEnd then NS.ProbePullEnd(ended, success) end
        SetHealTracking(false)   -- never leave CLEU running outside a pull
        return
    elseif event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_REGEN_DISABLED" then
        -- TRAVEL, NOT DOWNTIME (1.9.0). In a key every gap over 2s was red,
        -- the walk between packs included. Record each out-of-combat
        -- stretch as { from, to } in run time; an open one ends with the
        -- run (the strip treats a missing end as the run's end).
        local p = NS.pull
        if p and p.kind == "key" and p.started then
            local now = GetTime() - p.started
            p.ooc = p.ooc or {}
            if event == "PLAYER_REGEN_ENABLED" then
                p.ooc[#p.ooc + 1] = { now }
            else
                local last = p.ooc[#p.ooc]
                if last and not last[2] then last[2] = now end
            end
        end
    elseif event == "PLAYER_DEAD" then
        -- CPM denominators must stop when you do: dying at 1:30 of a
        -- 5:00 wipe divided your casts by 5 minutes while the reference
        -- comes from kills where nobody died.
        local p = NS.pull
        if p and not p.diedAt then
            p.diedAt = GetTime() - p.started
            -- rates and the gap row stop at the first death (AE3, ruling
            -- 6.1): keep the counts as they stood, and when the player was
            -- last busy (still casting counts as busy), so casts after a
            -- combat res never enter either.
            local snap = {}
            for id, n in pairs(p.counts or {}) do snap[id] = n end
            p.countsAtDeath = snap
            p.busyAtDeath = p.castState and p.diedAt or (p.busyUntil or 0)
        end
        -- Every death, on the pull clock - the clock the casts are on.
        -- PLAYER_DEAD can fire twice for one death; no real second death
        -- comes within ten seconds of the first.
        if p and p.started then
            local dt = GetTime() - p.started
            p.deathsAt = p.deathsAt or {}
            local last = p.deathsAt[#p.deathsAt]
            if (not last or dt - last >= 10) and #p.deathsAt < 40 then
                p.deathsAt[#p.deathsAt + 1] = dt
            end
        end
        if p and p.started and NS.ProbeDeath then NS.ProbeDeath(p, GetTime() - p.started) end
        return
    elseif event == "ENCOUNTER_WARNING"
        or event == "ENCOUNTER_TIMELINE_EVENT_ADDED" then
        -- Blizzard's own boss warnings (12.0). Counted and sampled, not
        -- drawn: their payload cannot be verified offline, and drawing
        -- a guess about it is how a timeline starts lying. One pull's
        -- sample in /hind mechprobe settles what they carry.
        local p = NS.pull
        if p then
            -- AFTER-THE-PULL TEST (1.9.0): keep each event's time, id and raw
            -- payload IN MEMORY ONLY - secret values must never reach the
            -- SavedVariables - so /hind mechprobe can ask again out of combat.
            local raw = select(1, ...)
            NS.tlLive = (NS.tlLive and NS.tlLive.pull == p) and NS.tlLive
                or { pull = p, list = {} }
            if #NS.tlLive.list < 200 then
                local idv = type(raw) == "table" and raw.id
                NS.tlLive.list[#NS.tlLive.list + 1] = {
                    t = GetTime() - (p.started or GetTime()), ev = event,
                    id = (idv ~= nil and not Secret(idv)) and idv or nil, raw = raw }
            end
            local d = BossDiag(p)
            d.blizz = d.blizz + 1
            -- The payload is one table: dump its fields once, so they
            -- can be read rather than guessed at.
            if not d.blizzDump then
                local t = select(1, ...)
                if type(t) == "table" then
                    local keys = {}
                    for k in pairs(t) do keys[#keys + 1] = tostring(k) end
                    table.sort(keys)
                    local parts = {}
                    for _, k in ipairs(keys) do
                        local v = t[k]
                        local shown
                        if Secret(v) then shown = "secret"
                        elseif type(v) == "string" then shown = "\"" .. v:sub(1, 30) .. "\""
                        elseif type(v) == "number" or type(v) == "boolean" then shown = tostring(v)
                        else shown = type(v) end
                        parts[#parts + 1] = k .. "=" .. shown
                    end
                    d.blizzDump = table.concat(parts, ", ")
                end
            end
            if not d.blizzSample then
                local parts = {}
                for i = 1, math.min(select("#", ...), 6) do
                    local v = select(i, ...)
                    if Secret(v) then parts[#parts + 1] = "secret"
                    elseif type(v) == "string" then parts[#parts + 1] = "\"" .. v:sub(1, 40) .. "\""
                    elseif type(v) == "number" or type(v) == "boolean" then parts[#parts + 1] = tostring(v)
                    else parts[#parts + 1] = type(v) end
                end
                d.blizzSample = event .. "(" .. table.concat(parts, ", ") .. ")"
            end
        end
        return
    end

    local unit, _, spellID = ...
    -- THE BOSS'S OWN CASTS. The timeline's boss rows came only from
    -- boss-mod on-screen messages, so they held what a mod chose to
    -- announce - and what this player had not switched off. Nymrissa
    -- drew one row, "Adds", for a fight with many abilities. The boss
    -- units' spellcast events arrive here anyway; they were discarded
    -- on the line below. Kept now, with counts of what came through
    -- and what the client withheld, so a pull says which source works.
    if type(unit) == "string" and unit:match("^boss%d$") then
        local p = NS.pull
        if p then NoteBossCast(p, event, unit, spellID) end
        return
    end
    if unit ~= "player" then return end
    local p = NS.pull
    local now = p and (GetTime() - p.started) or GetTime()
    -- HOW MANY OF YOUR OWN CASTS DID THE CLIENT WITHHOLD? A secret
    -- spell id is dropped (NoteCast cannot name it), which used to leave
    -- no trace. Counted here, before anything compares the id, so a pull
    -- can say what share of its cast events it could read (ruling 002:
    -- the coverage line, and gate G1's check against the log). Counts
    -- events, not presses: some channels fire SUCCEEDED per tick.
    if p and event == "UNIT_SPELLCAST_SUCCEEDED" then
        p.castEvents = (p.castEvents or 0) + 1
        if Secret(spellID) then
            p.castWithheld = (p.castWithheld or 0) + 1
            -- and when, so a death's last 10 s can say a cast was hidden
            p.withheldAt = p.withheldAt or {}
            if #p.withheldAt < 200 then
                p.withheldAt[#p.withheldAt + 1] = math.floor(now * 10) / 10
            end
        end
    end

    -- Explicit cast state, not a boolean. `p.casting = true` could not
    -- tell a hardcast from a channel, and could not represent the case
    -- that actually matters: an INSTANT cast while a channel is running.
    -- Under the boolean, that instant was mistaken for "the cast we
    -- already opened a window for", so it never occupied a GCD and never
    -- closed a gap. States: nil / "HARDCAST" / "CHANNEL".
    if event == "UNIT_SPELLCAST_START" then
        if p then
            NoteGapBefore(now)
            p.castState = "HARDCAST"
            p.castSpell = spellID
        end
    elseif event == "UNIT_SPELLCAST_CHANNEL_START"
        or event == "UNIT_SPELLCAST_EMPOWER_START" then
        if p then
            NoteGapBefore(now)
            p.castState = "CHANNEL"
            p.castSpell = spellID
            -- a new channel has not been counted yet. Only a SUCCEEDED
            -- outside a channel used to clear this, so two channels in a
            -- row counted the second as already counted.
            p.channelCounted = nil
        end
    elseif event == "UNIT_SPELLCAST_STOP" then
        if p then
            -- A STOP for a different spell can arrive while channelling;
            -- it must not clear the channel state. Belt and braces: ask
            -- the client whether a channel is actually still running,
            -- rather than inferring it from event order alone. Event
            -- order is the thing most likely to differ per spec, and a
            -- wrongly-cleared channel logs its remaining duration as
            -- idle time on the timeline.
            local channelling = Call(UnitChannelInfo, "player")
            if p.castState ~= "CHANNEL" and not channelling then
                Busy(now)
                p.castState, p.castSpell = nil, nil
            end
        end
    elseif event == "UNIT_SPELLCAST_CHANNEL_STOP"
        or event == "UNIT_SPELLCAST_EMPOWER_STOP" then
        if p then
            Busy(now)
            p.castState, p.castSpell = nil, nil
        end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if not p then
            NotePre(spellID, GetTime())
            return
        end
        if p.castState == "HARDCAST" and spellID == p.castSpell then
            -- the hardcast we already opened a window for: the STOP that
            -- follows closes it, so nothing to do but count the cast
            NoteCast(spellID)
        elseif p.castState == "CHANNEL" and spellID == p.castSpell then
            -- channels fire SUCCEEDED at the START of the channel, and
            -- again per tick on some spells. The window stays open until
            -- CHANNEL_STOP; count the cast once.
            if not p.channelCounted then
                p.channelCounted = true
                NoteCast(spellID)
            end
        else
            -- an instant. It occupies a GCD whether or not something
            -- else is being channelled - but if a channel IS running,
            -- the character was never idle, so it must not close a gap.
            -- Check the client too: an instant proc during a channel is
            -- exactly the case where SUCCEEDED arrives with no
            -- CHANNEL_STOP to tell us the channel ended.
            local busyNow = p.castState ~= nil
                or Call(UnitChannelInfo, "player") ~= nil
                or Call(UnitCastingInfo, "player") ~= nil
            if not busyNow then
                NoteGapBefore(now)
                Busy(now + GCD_ASSUMED)
            end
            -- MEASURE THE CHANNEL-BOLT CASE.
            --
            -- A SUCCEEDED arriving mid-channel under an id that is NOT
            -- the channel's own is either a genuine instant cast or a
            -- per-bolt event from the channel itself. Penance produced
            -- 27.7/min here against a reference of 8.7, which is not a
            -- rate a player can press - but the branch above cannot
            -- tell the two apart, because it only matches on the
            -- channel's id.
            --
            -- Recorded rather than acted on: the fix depends on whether
            -- these ids are in the spellbook, and that is a measurement
            -- /hind casts now prints. Changing recording on a theory is
            -- how the last three rounds went wrong.
            if p.castState == "CHANNEL" and spellID ~= p.castSpell then
                p.channelSideCasts = p.channelSideCasts or {}
                p.channelSideCasts[spellID] =
                    (p.channelSideCasts[spellID] or 0) + 1
            end
            NoteCast(spellID)
        end
        if p.castState ~= "CHANNEL" then p.channelCounted = nil end
    end
end, "rotation"))

-- The heal recorder, on its own frame, subscribed at load.
--
-- Registering COMBAT_LOG_EVENT_UNFILTERED from ENCOUNTER_START did not
-- take: IsEventRegistered said no immediately afterwards, and the
-- shared frame received 1608 spellcast events and zero combat log
-- lines. Subscribing before any pull begins removes that timing from
-- the picture; whether we RECORD is decided here instead.
healFrame:SetScript("OnEvent", NS.Guarded(function()
    local p = NS.pull
    -- Outside a pull, or for a character we are not tracking heals
    -- for, this is a nil check and a boolean - cheap enough to run on
    -- every combat log line.
    if not p or not healerCLEU then return end
        -- DID THE HANDLER RUN AT ALL?
        --
        -- "heal events last pull: handler never ran" has two very
        -- different causes and the previous counters could not tell
        -- them apart, because they were only incremented AFTER the
        -- subevent check. If CLEU was never registered, nothing runs.
        -- If it was registered but 12.x returns the subevent as a
        -- protected value, the string comparison below fails for every
        -- event and the handler looks equally dead.
        --
        -- This counter sits before every filter, so a non-zero value
        -- proves registration worked and moves the question to the
        -- payload. Counted on the pull so it survives EndPull, which
        -- unregisters CLEU and would otherwise erase the evidence.
        p.cleuSeen = (p.cleuSeen or 0) + 1
        -- FILTER FIRST, then pay for the full unpack.
        --
        -- NS.CallN allocates a table of every return value and scrubs
        -- eighteen of them. Doing that before the subevent check meant a
        -- 19-element allocation for every combat-log line in the zone -
        -- hundreds a second in a raid, all of it garbage, to keep maybe
        -- one percent. Assigning multiple returns to locals allocates
        -- nothing, so the cheap test comes first.
        -- Guarded: the allocation fix dropped the pcall when it moved the
        -- filter ahead of the unpack. CLEU is the highest-frequency event
        -- in the game, so an unguarded call here is the worst possible
        -- place to lose one - and 12.0 can return secret values.
        local ok, _t, sub, _h, srcGUID = pcall(CombatLogGetCurrentEventInfo)
        if not ok then
            p.cleuCallFailed = (p.cleuCallFailed or 0) + 1
            return
        end
        -- A protected subevent compares unequal to every string, so the
        -- filter below silently discards the entire log. Record it
        -- rather than let it look like "no healing happened".
        if Secret(sub) or type(sub) ~= "string" then
            p.cleuSecretSub = (p.cleuSecretSub or 0) + 1
            return
        end
        if sub == "SPELL_HEAL" or sub == "SPELL_PERIODIC_HEAL" then
            p.cleuHealSeen = (p.cleuHealSeen or 0) + 1
        end
        if sub ~= "SPELL_HEAL" and sub ~= "SPELL_PERIODIC_HEAL" then return end
        -- COUNT WHAT WE DROP, AND WHY.
        --
        -- "No healing recorded this pull" was shown to a Discipline
        -- priest after 377 casts in a raid. Three different faults
        -- produce that identical message - the handler never
        -- registered, every event failed the source check, or 12.x
        -- returned the amounts as secret values - and the panel could
        -- not tell them apart, so neither could anyone reading a bug
        -- report. These counters cost one increment per heal event on
        -- an already-filtered path.
        p.healDiag = p.healDiag or { seen = 0, notMine = 0, secret = 0, kept = 0 }
        local d = p.healDiag
        d.seen = d.seen + 1
        if srcGUID ~= NS.playerGUID or Secret(srcGUID) then
            d.notMine = d.notMine + 1
            return
        end

        -- Only now: Call caps at four return values and CLEU returns
        -- eighteen. Payload: 12 spellID, 15 amount, 16 overhealing.
        local _ts, _sub, _hide, _sg, _sn, _sf, _sr,
              _dg, _dn, _df, _dr, spellID, _spn, _sch, amount, over =
            NS.CallN(CombatLogGetCurrentEventInfo)
        if not spellID then d.secret = d.secret + 1 return end
        if Secret(amount) or Secret(over) or Secret(spellID) then
            d.secret = d.secret + 1
            return
        end
        d.kept = d.kept + 1
        NoteHeal(spellID, amount, over)
end, "healcleu"))
-- NOT REGISTERED. DELIBERATELY.
--
-- Registering COMBAT_LOG_EVENT_UNFILTERED is a PROTECTED action for
-- addons on 12.x. The attempt does not merely fail - it raises
-- ADDON_ACTION_FORBIDDEN, and a live client logged 35 of them from this
-- one line, naming Hindsight in every user's error display. pcall does
-- not suppress that: the taint is raised by the client, not by Lua.
--
-- The evidence is complete: IsEventRegistered returned false
-- immediately after the call, at load, out of combat, on a frame with
-- nothing else on it; and Details gates its own CLEU registration
-- behind `buildInfo < 120000` for exactly this reason.
--
-- Healing and damage now come from C_DamageMeter, which is the
-- sanctioned replacement and gives more than the parser ever did. The
-- handler above is left in place, unsubscribed, so the code path is
-- ready if Blizzard reopens the event - but nothing calls it, and
-- nothing tries to.
NS.healFrameState = "not attempted - CLEU is protected on this client"

-- ============================================================
-- Comparison
-- ============================================================

-- Name a spell the way the player knows it.
--
-- Canon folds to the base spell for matching. Displaying that base is
-- how a Shadow Priest's Mind Flay casts came out labelled "Smite". When
-- a fold happened, prefer the name of the specific spell that folded.
-- S1 (ruling 005): the ability SPELL MIX names - the flagged row furthest
-- outside top players' range, by the same z its finding cleared (uses for
-- a few-times-a-fight ability). Ties keep the earlier row.
-- [A 1.10.3 fix2, D1 follow-up] `window` (seconds): the card names only
-- a row in the below or above group, a whole cast or use past the band
-- (NS.WholeCastSide, the tab's rule). A row just past the band is listed
-- inside and is never named; with none left, the card's fallback stands.
-- (harness_spellmix "S1 + D1")
function NS.SpellMixPick(rates, window)
    local pick, pickZ
    for _, r in ipairs(rates or {}) do
        local z = math.abs((r.perFight and r.zUses) or r.z or 0)
        if r.kind == "deviation" and r.p10 and r.p90
            and NS.WholeCastSide(r, window) ~= "inside"
            and (not pickZ or z > pickZ) then
            pick, pickZ = r, z
        end
    end
    return pick
end

local function SpellName(id)
    if not id or id == 0 then return "(varies)" end
    -- Same precedence as Core.SpellName: the variant this character
    -- casts beats whichever variant happened to be folded first.
    local specific = (NS.CanonOwn and NS.CanonOwn[id])
        or (NS.CanonFrom and NS.CanonFrom[id])
    if specific then
        local nm = Call(C_Spell and C_Spell.GetSpellName, specific)
        if nm then return nm end
    end
    return Call(C_Spell and C_Spell.GetSpellName, id) or ("spell " .. id)
end

local function Median(t)
    if #t == 0 then return nil end
    local c = {}
    for i, v in ipairs(t) do c[i] = v end
    table.sort(c)
    -- true median: for even counts the lower-middle element was printed
    -- to 2 decimals, implying precision the estimator did not have
    local n = #c
    if n % 2 == 1 then return c[(n + 1) / 2] end
    return (c[n / 2] + c[n / 2 + 1]) / 2
end


-- ---- reference casts the player can actually produce ----------------
--
-- Warcraft Logs counts anything that emits SPELL_CAST_SUCCESS as a cast.
-- That includes spawned fragments, procs and triggered effects: a
-- Vengeance DH's reference reads 145 casts/min, 52.8 of them Soul
-- Fragment (204255), an ability nobody presses. The addon counts
-- UNIT_SPELLCAST_SUCCEEDED, which is button presses only.
--
-- Two different definitions of "cast" on the two sides of the same
-- comparison. The reference total is inflated, so the workload ratio is
-- permanently depressed and a player doing everything right is told they
-- are doing a third of the work. It is silently wrong, in the direction
-- of telling good players they are bad, which is the exact failure this
-- addon exists not to have.
--
-- The client is the only machine that knows which spells are castable,
-- so the filter belongs here rather than in the generator - and doing it
-- at runtime fixes every install that already has the data, without
-- waiting for a rebuild.
--
-- Deliberately conservative: an ability is dropped only when the client
-- positively says the player has no castable spell for it AND its rate
-- is above what a GCD-bound human can sustain. A real ability the player
-- simply chooses not to press must still show up as a difference - that
-- is the product.

local HUMAN_MAX_PER_ABILITY = 20   -- casts/min a person can sustain of one thing


-- Is this id a ROTATIONAL ability for this character - something in
-- their spellbook - as opposed to a toy, a trinket, an item, or a
-- dungeon event ability?
--
-- The cast-mix comparison deliberately tolerates uncertainty here: a
-- rate row that is slightly wrong is a small error, and dropping a real
-- ability on suspicion is a bigger one. The OPENER cannot afford that
-- tolerance. Positions are ordinal, so one non-rotational entry does
-- not just add a wrong row - it shifts every position after it, and
-- turns the rest of the comparison into noise. A player firing a
-- Fireworks Hat, or a Murder Row group triggering Order Up!, should
-- not consume opener slot 5.
--
-- IsPlayerSpell is authoritative for the player's own casts. For the
-- reference side we cannot ask the client about someone else's
-- spellbook - but a spell no one of this class can cast is not a
-- rotational reference for this class either, which is the same test.
-- CLASS BUFFS ARE NOT OPENING CASTS.
--
-- A live screen read "Your first cast differs: the field opens with
-- Mind Blast, you opened with Power Word: Fortitude" - and then scored
-- the whole opener against a sequence shifted by one. Fortitude is an
-- hour-long raid buff. Casting it in the ten seconds before a pull is
-- correct play, and it has nothing to do with a rotation.
--
-- Not folded into Rotational, which also governs the cast-rate table:
-- these are castable player spells and the general rule should keep
-- saying so. This is a narrower claim - "not part of an opener" - and
-- it is applied only where openers are built.
--
-- Curated by id because there is no reliable way to ask the client
-- "is this a raid buff": duration is not exposed for every spell, and
-- a duration threshold would also catch real rotational buffs. A short
-- list that is occasionally missing an entry is honest; a heuristic
-- that silently drops a rotational cast is not.
local RAID_BUFFS = NS.GameLists.raidBuffs   -- its entries: GameLists.lua (task 16)

function NS.IsRaidBuff(id)
    return RAID_BUFFS[id] and true or false
end


local function Rotational(id)
    if not id then return false end
    -- "[DNT]" is Blizzard's internal Do-Not-Translate marker. It sits on
    -- scripted encounter spells and placeholders, never on a player
    -- ability - a raid mechanic the boss makes you cast turned up as
    -- "[DNT] Root Ghost 47.5 vs 0.0 extra", which reads as a rotational
    -- fault invented out of a raid script. Encounters can GRANT a
    -- spell, so IsPlayerSpell answers yes for these and castability
    -- alone cannot catch them.
    local nm = NS.SpellName and NS.SpellName(id)
    if nm and nm:find("^%[DNT%]") then return false end
    return Pressable(id)
end
NS.Rotational = Rotational


-- Returns: folded reference rates, count dropped, dropped rate total.
--
-- `mine` is the player's own cast counts for this pull, when available.
-- It gives a second discriminator that needs no spell API at all: if the
-- reference casts something 36 times a minute and the player recorded it
-- ZERO times across a 30-minute run, that is not a habit difference. A
-- player cannot "forget" an ability they press every 1.6 seconds -
-- UNIT_SPELLCAST_SUCCEEDED simply never fires for it, which is the
-- signature of a derived cast.
-- Returns folded reference rates, dropped count, dropped rate, AND the
-- set of excluded ids - because the exclusion has to apply to BOTH
-- SIDES.
--
-- Filtering only the reference was worse than not filtering at all. The
-- player records Shadowy Apparition too (UNIT_SPELLCAST_SUCCEEDED does
-- fire for it), so dropping it from the reference alone turned a
-- symmetric "42.0 vs 36.6" into "42.0 vs 0.0, extra" - the addon
-- inventing an ability the player supposedly spams and nobody good uses.
--
-- The question this filter answers is "is this a decision the player
-- makes", not "does it appear in one dataset". If the answer is no, it
-- leaves both sides.
function NS.IdentityMismatches(prof, mine)
    if type(prof) ~= "table" or type(prof.cpm) ~= "table"
        or type(mine) ~= "table" then
        return {}
    end

    local rows = {}
    local seen = {}
    local function rateFor(rawID)
        return tonumber(prof.cpm[tostring(rawID)])
            or tonumber(prof.cpm[rawID])
            or 0
    end

    -- Replacement mismatches are intentionally conservative. If one side
    -- records the replacement while the other records the replaced spell,
    -- we do not know from these aggregates alone whether the player
    -- recorded an activation or the replacement press. Do not call it a
    -- behavioral difference; name the identity mismatch and suppress both
    -- ids from the affected comparison.
    for a, b in pairs(NS.AbilityRelations.replacement or {}) do
        local aRate, bRate = rateFor(a), rateFor(b)
        -- mine is p.counts, keyed by Canon(id); the relation table holds
        -- raw ids. Read both so a folded id is not reported as "never cast".
        local mineA = tonumber(mine[a]) or tonumber(mine[Canon(a)]) or 0
        local mineB = tonumber(mine[b]) or tonumber(mine[Canon(b)]) or 0

        if bRate > 0 and mineB == 0 and mineA > 0 then
            local key = tostring(b) .. ":" .. tostring(a)
            if not seen[key] then
                seen[key] = true
                rows[#rows + 1] = {
                    referenceID = b,
                    observedID = a,
                    referenceName = Call(C_Spell and C_Spell.GetSpellName, b)
                        or ("spell " .. b),
                    observedName = Call(C_Spell and C_Spell.GetSpellName, a)
                        or ("spell " .. a),
                    relation = "replacement",
                }
            end
        elseif aRate > 0 and mineA == 0 and mineB > 0 then
            local key = tostring(a) .. ":" .. tostring(b)
            if not seen[key] then
                seen[key] = true
                rows[#rows + 1] = {
                    referenceID = a,
                    observedID = b,
                    referenceName = Call(C_Spell and C_Spell.GetSpellName, a)
                        or ("spell " .. a),
                    observedName = Call(C_Spell and C_Spell.GetSpellName, b)
                        or ("spell " .. b),
                    relation = "replacement",
                }
            end
        end
    end
    return rows
end

-- Suspected identity pairs, found rather than hardcoded.
--
-- The registered relations catch the cases someone already diagnosed.
-- This catches the shape itself: the reference casts an ability at some
-- rate that this character cannot cast and never recorded, AND the
-- character casts an ability at a near-identical rate that the reference
-- never touches. One button, two ids, reported as two opposite faults -
-- "you are missing X" next to "you are overcasting Y".
--
-- Deliberately NOT auto-merged. Rate similarity is evidence, not proof,
-- and silently equating two abilities would be a worse error than the
-- one it fixes. This surfaces the candidate and the command to confirm
-- it; the player owns the decision.
local PAIR_TOLERANCE = 0.25   -- relative rate difference
local PAIR_MIN_RATE  = 1.0    -- ignore fringe abilities

function NS.SuspectedIdentityPairs(refOnly, mineOnly)
    local out = {}
    if not refOnly or not mineOnly then return out end
    for _, r in ipairs(refOnly) do
        local best, bestDelta, ties = nil, nil, 0
        for _, m in ipairs(mineOnly) do
            local hi = math.max(r.rate, m.rate)
            if hi >= PAIR_MIN_RATE then
                local rel = math.abs(r.rate - m.rate) / hi
                if rel <= PAIR_TOLERANCE then
                    -- An already-registered relation is not a suspicion.
                    if not NS.AbilityRelation(r.id, m.id) then
                        if not bestDelta or rel < bestDelta then
                            best, bestDelta, ties = m, rel, ties + 1
                        else ties = ties + 1 end
                    end
                end
            end
        end
        -- Only when the match is unambiguous. Two plausible partners
        -- means we cannot say which, and guessing is how the addon
        -- earns a reputation for making things up.
        if best and ties == 1 then
            out[#out + 1] = {
                referenceID = r.id, referenceName = r.name, referenceRate = r.rate,
                observedID = best.id, observedName = best.name, observedRate = best.rate,
                closeness = 1 - bestDelta,
            }
        end
    end
    table.sort(out, function(a, b) return a.closeness > b.closeness end)
    return out
end

function NS.ReferenceCasts(prof, mine, minutes)
    local key = NS.CurrentSpecKey and NS.CurrentSpecKey() or "?"
    if CASTABLE_FOR ~= key then
        CASTABLE_CACHE, CASTABLE_FOR = {}, key
        if NS.CanonReset then NS.CanonReset() end
    end
    local out, dropped, droppedRate, excluded = {}, 0, 0, {}
    local droppedIds = {}   -- 1.10.3: named on the tab, not only counted
    local foreign = {}
    local mins = (minutes and minutes > 0) and minutes or nil
    for idStr, rate in pairs((prof and prof.cpm) or {}) do
        local id = Canon(tonumber(idStr))
        if id and rate and rate > 0 then
            -- the player's own rate for the same ability, when we have it
            local myRate = (mine and mins) and ((mine[id] or 0) / mins) or nil
            local fast = rate > HUMAN_MAX_PER_ABILITY
                or (myRate and myRate > HUMAN_MAX_PER_ABILITY)
            if fast and not Pressable(id) then
                dropped = dropped + 1
                droppedRate = droppedRate + rate
                excluded[id] = true
                droppedIds[#droppedIds + 1] = id
            elseif mine and not Pressable(id) and (mine[id] or 0) == 0 then
                -- Requires BOTH signals: the client denying the spell
                -- AND a recorded pull showing zero casts. Castability
                -- alone is suspicion, not evidence (harness18's rule) -
                -- without pull counts to corroborate, the id stays in
                -- the comparison untouched.
                -- The reference casts it; the player's client says it is
                -- not in their spellbook AND they recorded zero. That is
                -- not "under" - it is the other hero tree, or a talent
                -- they did not take. A blended reference sample contains
                -- both trees, so every tree-exclusive ability shows a
                -- diluted rate no real player produces; scoring the
                -- player red against it asserts a habit difference where
                -- there is only a build difference, which BUILD already
                -- owns. Named separately, removed from the mix and the
                -- workload total on the reference side (the player's
                -- contribution is zero by definition, so this is the
                -- symmetric handling). If IsPlayerSpell is wrong about a
                -- spell the player does know, the ability is still shown
                -- by name - the failure mode is a gentler label, never
                -- silence.
                foreign[id] = rate
            else
                out[id] = (out[id] or 0) + rate
            end
        end
    end
    local identity = NS.IdentityMismatches(prof, mine)
    for _, row in ipairs(identity) do
        -- `out` is keyed by Canon(id), and the relation table stores RAW
        -- ids. Where the client folds one of a replacement pair (exactly
        -- the case a replacement relation describes) the raw key missed
        -- and the row was never actually suppressed. Clear both forms.
        for _, id in ipairs({ row.referenceID, row.observedID }) do
            local c = Canon(id)
            -- EXCLUDED FROM SCORING, NOT FROM SIGHT.
            --
            -- A suspected identity pair must not produce a finding: the
            -- addon cannot tell whether "you cast 0.0 of theirs and 6.1
            -- of yours" is a behaviour difference or two ids for one
            -- button, and guessing either way invents a fault.
            --
            -- But deleting the rows hid a Shadow Priest's SPENDER. Both
            -- Shadow Word: Madness and the reference's Shadow Word:
            -- Death disappeared from the cast table, so the tab omitted
            -- the ability cast most often on the pull and said nothing
            -- about why. Not scoring something and not showing it are
            -- different decisions, and only the first was intended.
            -- (`out` holds reference RATES, numbers: the rate rows take
            -- the flag from `excluded`. Setting out[id].identity here
            -- raised "indexed assignment on a number value" the first
            -- time a reference carried an identity pair the player cast -
            -- The Coiled Altar on the 2026-10-24 build - and took the
            -- whole Execution tab down, since 1.9.x.)
            excluded[id], excluded[c] = true, true
        end
    end

    -- HOW MUCH OF THE REFERENCE DID WE HAVE TO THROW AWAY?
    --
    -- Excluding an ability we cannot identify is right. Scoring what is
    -- left as though it were the whole reference is not. A live pull
    -- excluded Void Blast at 21.4/min - the reference's single largest
    -- ability, roughly a third of its cast volume - and then reported
    -- "SPELL MIX 43%" against the remainder, comparing the player's
    -- Smite against the few Smites the reference cast outside its
    -- Void Blast windows. The exclusion was correct; the score on top
    -- of it was not.
    --
    -- Callers use this to decide whether a comparison is worth
    -- presenting as a number at all.
    -- A CONFIDENT REMOVAL IS NOT A COMPARISON FAILURE.
    --
    -- `excluded` is a union of two categorically different things, and
    -- counting both here was suppressing the entire Execution tab for
    -- any spec with a high-rate spawned proc.
    --
    --   ARTIFACT  - the client positively says no player casts this and
    --               it fires faster than a human can press anything.
    --               Shadowy Apparition at 43.6/min, Soul Fragment at
    --               52.8/min. Removing these is the filter WORKING.
    --   UNRESOLVED - two ids we could not reconcile against each other,
    --               so we genuinely cannot tell what the player did.
    --
    -- Both are skipped from the comparison, which is why `excluded`
    -- stays a union for callers. But only the second is evidence that
    -- the comparison itself is unreliable. On a live Shadow Priest
    -- pull, Shadowy Apparition alone was 43.6 of 93.0 reference
    -- casts/min - so the addon reported "47% of the reference could
    -- not be matched", capped every execution finding, and refused to
    -- score a comparison it had in fact cleaned up correctly.
    local keptRate, lostRate = 0, 0
    for _, rate in pairs(out) do keptRate = keptRate + rate end
    local unresolved = {}
    for _, row in ipairs(identity) do
        for _, id in ipairs({ row.referenceID, row.observedID }) do
            local c = Canon(id)
            if id then unresolved[id] = true end
            if c then unresolved[c] = true end
        end
    end
    for idStr, rate in pairs((prof and prof.cpm) or {}) do
        local id = Canon(tonumber(idStr))
        if id and unresolved[id] then lostRate = lostRate + (rate or 0) end
    end
    local total = keptRate + lostRate
    local gap = (total > 0) and (lostRate / total) or 0

    table.sort(droppedIds)
    return out, dropped, droppedRate, excluded, foreign, identity,
        { kept = keptRate, lost = lostRate, fraction = gap }, droppedIds
end

-- Structured rotation difference. Same source for chat and window.
-- X1: YOUR TIME IN GAPS OVER 2 S A MINUTE, BESIDE TOP PLAYERS'.
--
-- Ruling 007 (F2): shown only where a file the game wrote has been
-- checked against the combat log - GapCheck.lua, generated by
-- x0_gaps.py from the author's own pulls, lists the specs, under the
-- gap rule they were checked on. A spec it does not list shows nothing
-- new (005's S2). Raid boss pulls only: X0 measured nothing else.
-- Neutral: a range and a number, never a colour or a verdict.
-- Returns the row data, or nil and why.
--
-- 1.10.2: the player's figure runs to the first death (ruling 6.1, AE2):
-- gaps clipped at it, over time to it, the death closing an open gap the
-- way the next cast would. Top players' range is shown only when every
-- guard holds (rulings 6.2 and 6.3, AE6): same difficulty, a kill, 10
-- logs or more, a reference on the current gap rule. Otherwise the row
-- keeps the player's figure and `unknown` says, in one line, what is not
-- known. The 2 s and 60 s limits are the counter's own (NoteGapBefore).
local GAP_MIN, GAP_MAX, GAP_MIN_LOGS = 2.0, 60, 10

-- THE COUNTED WINDOW (1.10.3, ruling section 3): the time a boss pull's
-- rates are counted over. To the first death when there was one (ruling
-- 6.1), the pull's length otherwise; a key keeps the whole run.
NS.SHORT_WINDOW = 180
function NS.CountedWindow(p)
    local dur = tonumber(p and p.duration) or 0
    local died = tonumber(p and p.diedAt)
    if p and (p.kind or "boss") ~= "key" and died then return died, "death" end
    return dur, "pull"
end
-- A table's keys in a fixed order (numbers first, then by text), so a
-- float sum or a list built from it is the same on every run: Lua 5.4
-- walks `pairs` in a different order each time, and the CASTING card
-- read "reference 182.7" on one run and "182.8" on the next. (1.10.3,
-- ruling 9.2 L13; harness_execlead)
function NS.KeysInOrder(t)
    local ks = {}
    for k in pairs(t or {}) do ks[#ks + 1] = k end
    table.sort(ks, function(a, b)
        local na, nb = tonumber(a), tonumber(b)
        if na and nb and na ~= nb then return na < nb end
        if (na ~= nil) ~= (nb ~= nil) then return na ~= nil end
        return tostring(a) < tostring(b)
    end)
    return ks
end
-- [A 1.10.4] 14.21(2): THE OPENER CARD'S SENTENCE, word for word. The
-- sequence comes from ONE log, the highest-ranked with casts, so it is
-- one top player's opener, never "top players' opener"; "{k} of {N} top
-- players ..." is said only when that position's agreement is known.
-- `opener` is RotationDiff's out.opener, `samples` the logs counted.
-- The divergence is the first position that is not weak, same or noCast
-- (a position you have no cast for is not where you went your own way).
-- (harness_opener "14.21(2)")
function NS.OpenerLine(opener, samples)
    local first
    for i, o in ipairs(opener or {}) do
        if not o.weak and not o.same and not o.noCast then first = i; break end
    end
    if not first then
        return "Your opener matches one top player's, from the highest-ranked log with casts."
    end
    local o = opener[first]
    local X, Y = tostring(o.theirName or "?"), tostring(o.yourName or "?")
    local N = tonumber(samples)
    local k = tonumber(o.agree)
    if first == 1 then
        local t = string.format("Your first cast differs from one top player's opener: %s there, %s in yours.", X, Y)
        if k and N then t = t .. string.format(" %d of %d top players open with %s.", k, N, X) end
        return t
    end
    local t = string.format("Your opener matches one top player's through cast %d; then %s there, %s in yours.",
        first - 1, X, Y)
    if k and N then t = t .. string.format(" %d of %d top players cast %s at that point.", k, N, X) end
    return t
end
function NS.Clock(sec)
    sec = math.floor(tonumber(sec) or 0)
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end
NS.GAP_REF_VERSION = 2
local RAID_DIFF_ID = { lfr = 17, normal = 14, heroic = 15, mythic = 16 }
-- The figure is the sum of the spans the strip draws (1.10.3 A7): one
-- rule, so the strip cannot run past the number. Same order of addition
-- as before, so the same float.
function NS.GapSecondsToDeath(p, stop)
    local secs = 0
    for _, sp in ipairs(NS.GapSpansToDeath(p, stop)) do secs = secs + sp.len end
    return secs
end
-- THE GAPS THE NUMBER COUNTS, AS SPANS (1.10.3 A7, fix 3): the casting
-- strip draws these, so it ends where the figure ends; the figure
-- (GapSecondsToDeath) is their sum. (harness_gapref)
function NS.GapSpansToDeath(p, stop)
    local died = tonumber(p.diedAt)
    local out, spanning = {}, nil
    for _, d in ipairs(p.dead or {}) do
        local at, len = tonumber(d.at) or 0, tonumber(d.len) or 0
        if at + len <= stop then out[#out + 1] = { at = at, len = len }
        elseif at < stop then spanning = at end
    end
    if died and died <= stop then
        local from = tonumber(p.busyAtDeath) or spanning
        if not from and (tonumber(p.busyUntil) or math.huge) <= died then from = tonumber(p.busyUntil) end
        local last = from and (died - from) or 0
        if last > GAP_MIN and last < GAP_MAX then out[#out + 1] = { at = from, len = last } end
    end
    return out
end
function NS.GapReference(prof, p, blended, hero)
    local gd = type(prof) == "table" and prof.gapDist
    local hasRange = type(gd) == "table" and tonumber(gd[1]) and tonumber(gd[3]) and tonumber(gd[4]) and true
    -- a hero bucket too thin for the generator's range is "too few logs",
    -- never the other tree's range (AE1)
    local thinBucket = not hasRange and type(prof) == "table" and type(hero) == "table"
        and (hero.mode == "hero" or hero.mode == "thin")
    if not hasRange and not thinBucket then return nil, "no range in the reference" end
    if type(p) ~= "table" or (p.kind or "boss") ~= "boss" then return nil, "not a boss pull" end
    if blended then return nil, "mixed reference" end
    local gc = NS.GapCheck
    local spec = type(p.specKey) == "string" and p.specKey or nil
    local row = type(gc) == "table" and type(gc.specs) == "table" and spec and gc.specs[spec]
    if not row or tonumber(gc.rule) ~= NS.GAP_RULE then return nil, "not checked for this spec" end
    if (tonumber(p.gapRule) or 0) ~= NS.GAP_RULE then return nil, "pull counted under another gap rule" end
    local dur = tonumber(p.duration) or 0
    local died = tonumber(p.diedAt)
    local untilDeath = (died and died < dur) and died or nil
    local stop = untilDeath or dur
    if stop / 60 < 0.5 then return nil, "pull too short" end
    local mineDiff = NS.DifficultyName(p.difficultyID)
    if not mineDiff then return nil, "pull saved without its difficulty" end
    local refKey = type(prof.difficulty) == "string" and prof.difficulty:lower() or nil
    local refID = refKey and RAID_DIFF_ID[refKey]
    local refDiff = (refID and NS.DifficultyName(refID))
        or (refKey and refKey ~= "" and (refKey:sub(1, 1):upper() .. refKey:sub(2))) or nil
    local g = { mine = NS.GapSecondsToDeath(p, stop) / (stop / 60), untilDeath = untilDeath,
                n = hasRange and tonumber(gd[4]) or tonumber(prof.castSamples),
                checked = tonumber(row.agree) or tonumber(row.pulls) or 0,
                mineDiff = mineDiff, refDiff = refDiff }
    local meta = NS.ReferenceMeta or {}
    if not refDiff then
        g.withheld, g.unknown = "difficulty", "I don't know which difficulty top players' range is from."
    elseif not NS.DiffMatches(p.difficultyID, refID) then      -- task 14: or Mythic's, benchmarked
        g.withheld, g.unknown = "difficulty", string.format(
            "I don't know how this compares: top players' range is from %s kills, and this pull was %s.",
            refDiff, mineDiff)
    elseif p.kill ~= true then
        g.withheld, g.unknown = "outcome", (p.kill == false)
            and "I don't know how this compares: top players' range is from kills, and this pull was a wipe."
            or "I don't know how this compares: top players' range is from kills, and this pull was saved without kill or wipe."
    elseif not hasRange or (g.n or 0) < GAP_MIN_LOGS then
        g.withheld = "few"
        g.unknown = g.n and string.format("Too few logs to say (%d).", g.n) or "Too few logs to say."
    elseif (tonumber(meta.gapRefVersion) or 1) ~= NS.GAP_REF_VERSION then
        -- equal only (J6): a reference on a newer rule than this addon
        -- counts gaps another way; the gate pins the two versions
        g.withheld, g.unknown = "version", "I don't know top players' range yet."
    else
        g.p10, g.p50, g.p90 = tonumber(gd[1]), tonumber(gd[2]), tonumber(gd[3])
    end
    return g
end

-- A raid difficulty's name: the client's own (localised) when it gives
-- one, else the four raid difficulties by id; nil when unknown.
local DIFF_FALLBACK = { [14] = "Normal", [15] = "Heroic", [16] = "Mythic", [17] = "Raid Finder" }
function NS.DifficultyName(id)
    id = tonumber(id)
    if not id then return nil end
    if GetDifficultyInfo then
        local ok, name = pcall(GetDifficultyInfo, id)
        if ok and type(name) == "string" and name ~= ""
            and not (issecretvalue and issecretvalue(name)) then
            return name
        end
    end
    return DIFF_FALLBACK[id]
end

-- THE CASTS A RATE COUNTS (AE3, J1; 1.10.2).
-- A boss pull's rates divide by time to the first death (activeDuration
-- = diedAt), so they count the casts made by then: the snapshot PLAYER_DEAD
-- takes, or - for a pull saved before it - the counts less the casts timed
-- after the death. A key keeps the whole run on both sides. An id the
-- client set aside as not pressable on this pull (p.filtered) and still
-- denies now was only ever counted through the pre-pull splice (J1), so
-- it is not a press.
function NS.RateCounts(p)
    local src = p.counts or {}
    local died = tonumber(p.diedAt)
    if (p.kind or "boss") ~= "key" and died then
        if type(p.countsAtDeath) == "table" then
            src = p.countsAtDeath
        elseif type(p.castAt) == "table" and type(p.castID) == "table" then
            local c = {}
            for id, n in pairs(src) do c[id] = n end
            for i, t in ipairs(p.castAt) do
                local id = p.castID[i]
                if id and t > died and c[id] then c[id] = (c[id] > 1) and (c[id] - 1) or nil end
            end
            src = c
        end
    end
    local out, filtered = {}, p.filtered or {}
    for id, n in pairs(src) do
        if not ((filtered[id] or 0) > 0 and not Pressable(id)) then out[id] = n end
    end
    return out
end

-- PRESSES THE RATES DIDN'T COUNT (owner, Dec 23). Two lists hold presses
-- NS.RateCounts leaves out: what the client set aside as not pressable
-- (p.filtered, with times in filtAt: Stasis's release 370564 is one), and
-- the before-pull list (preAt, the 40 s before; the last 10 s are already
-- in the counts by the splice). Returns
--   extra    id -> presses to the first death (a key, or no death: the
--            whole pull), from those lists
--   unknown  id -> true where the saved times can't say how many came
--            before the death: an older pull with counts and no times, or
--            more set aside than the 12 times kept. Such a row is never
--            "below" (ExecutionGroupOf: "count not known").
-- Items (potions, Healthstone) are filed apart and never counted.
function NS.SetAsideCounts(p)
    local extra, unknown = {}, {}
    if type(p) ~= "table" then return extra, unknown end
    local died = ((p.kind or "boss") ~= "key") and tonumber(p.diedAt) or nil
    local items = {}
    for _, id in ipairs(type(p.itemID) == "table" and p.itemID or {}) do items[tonumber(id) or -1] = true end
    local fa, fi = p.filtAt, p.filtID
    local timedEra = type(fa) == "table" or type(p.preAt) == "table" or p.filtTimed == true
    local timed, toDeath, kept = {}, {}, 0
    if type(fa) == "table" and type(fi) == "table" then
        for i = 1, math.min(#fa, #fi) do
            local id, t = tonumber(fi[i]), tonumber(fa[i])
            if id and t then
                kept = kept + 1
                timed[id] = (timed[id] or 0) + 1
                if not died or t <= died then toDeath[id] = (toDeath[id] or 0) + 1 end
            end
        end
    end
    local full = kept >= FILT_MAX
    for k, v in pairs(type(p.filtered) == "table" and p.filtered or {}) do
        local id, n = tonumber(k), tonumber(v) or 0
        if id and n > 0 and not items[id] then
            local tn = timed[id] or 0
            if not died then
                extra[id] = n                      -- the whole pull: the count is exact
            elseif tn >= n then
                extra[id] = toDeath[id] or 0
            elseif not timedEra or n > FILT_PER_ID or full then
                -- (times stop once an id's running count, the before-pull
                -- ones included, passes FILT_PER_ID)
                unknown[id] = true                 -- some untimed, and they may be after the death
            else
                -- untimed ones in a pull that keeps times are the 10 s
                -- before the pull (the splice files them with no time)
                extra[id] = (toDeath[id] or 0) + (n - tn)
            end
        end
    end
    local pa, pi = p.preAt, p.preID
    if type(pa) == "table" and type(pi) == "table" then
        for i = 1, math.min(#pa, #pi) do
            local id, t = tonumber(pi[i]), tonumber(pa[i])
            if id and t and t < -PRE_OPENER and not items[id] then extra[id] = (extra[id] or 0) + 1 end
        end
    end
    return extra, unknown
end

-- the Opener tile's small line. Owner, after task 11: "4 of 6, plus 1
-- that was one cast early or late"
function NS.OpenerDetail(hit, nearHit, strong)
    if nearHit > 0 then
        return string.format("%d of %d, plus %d that %s one cast early or late",
            hit, strong, nearHit, nearHit == 1 and "was" or "were")
    end
    return string.format("%d of %d opening casts matched", hit, strong)
end

-- A RANGE AS IT READS (screenshot fix 12, Dec 26): "0.7 to 0.7" said one
-- figure twice; "0.7". lo and hi are the figures as printed.
function NS.Span(lo, hi)
    lo, hi = tostring(lo), tostring(hi)
    if lo == hi then return lo end
    return lo .. " to " .. hi
end

-- the build's rate check for this boss (tools/ratecheck.py, screenshot fix
-- 7, Dec 26): true (compare), false (leave to the fight) or nil (no entry)
local function RateFair(prof, id)
    local rf = type(prof) == "table" and prof.rateFair
    if type(rf) ~= "table" or id == nil then return nil end
    local v = rf[tostring(id)]
    if v == true or v == false then return v end
    return nil
end

-- a spell's kind on the cooldown timeline (the profile's cdRows, kind
-- "burst", "heal", "long", "def", "raid", "ext" or "mit"; tools/cdrows.py),
-- or nil when it has no row there
local function CdRowKind(prof, id)
    local rows = type(prof) == "table" and prof.cdRows
    id = tonumber(id)
    if type(rows) ~= "table" or not id then return nil end
    for _, row in ipairs(rows) do
        if type(row) == "table" and tonumber(row[1]) == id then return row[3] end
    end
    return nil
end
-- a personal defensive's row on the cooldown timeline: screenshot fix 7, Dec 26
local function DefensiveRow(prof, id) return CdRowKind(prof, id) == "def" end

function NS.RotationDiff()
    -- CastProfile, not HeroProfile: cast data is scored against YOUR
    -- hero tree's bucket, never the blend of both. See NS.CastProfile.
    local prof, key, hero, refused = NS.CastProfile()
    if not prof then
        if type(refused) == "string" then return nil, refused end
        local stubLine = NS.NotInReferenceLine and NS.NotInReferenceLine()
        if stubLine then return nil, stubLine end
        return nil, "No reference data for your spec on this encounter."
    end
    if not prof.opener and not prof.cpm then
        return nil, "This encounter's data has no cast logs.@Rebuild with --casts to compare rotation."
    end
    -- The pull for the SELECTED encounter. This read the global last
    -- pull, so every comparison on Execution and every finding on the
    -- Overview described whatever you pulled most recently, under the
    -- heading of whatever you had picked in the dropdown.
    local p = NS.SelectedPull and NS.SelectedPull() or nil
    -- Restore the player's own spell variants from the recorded pull
    -- before anything is labelled. NS.CanonOwn is a live table that
    -- empties on /reload, so without this the row names are right only
    -- until the next reload - and nobody reads the panel mid-pull.
    if p and p.ownVariant then
        NS.CanonOwn = NS.CanonOwn or {}
        for base, raw in pairs(p.ownVariant) do
            NS.CanonOwn[base] = raw
        end
    end
    if not p or p.events == 0 then
        -- Worded by NoPullText: "kill or wipe on a boss" was wrong on
        -- every dungeon page, where only a key fills it.
        local head, detail = NS.NoPullText()
        return nil, head .. "@" .. detail
    end
    -- A PULL RECORDED UNDER FOLDING IS NOT COMPARED CAST-FOR-CAST.
    --
    -- Before 2026-09-27 the recorder folded transformed spells (Void
    -- Blast counted as Smite). The reference is now per spell id, so
    -- such a pull would put folded counts against unfolded rows and
    -- report differences that are the rule change, not the player.
    -- ownVariant records base -> raw for every cast, so a pull that
    -- actually folded something is detectable; one that never did
    -- compares exactly as before.
    if p.identity ~= 2 and type(p.ownVariant) == "table" then
        for base, raw in pairs(p.ownVariant) do
            if tonumber(base) ~= tonumber(raw) then
                return nil, "This pull was recorded before the latest"
                    .. " update.@Transformed spells are now compared as"
                    .. " their own abilities. Do one pull and your casts"
                    .. " will be compared again."
            end
        end
    end
    -- and never compare one build's pull against another's reference.
    -- Spec first, because its message is the clearer one.
    local nowKey = CurrentSpecKey()
    if p.specKey and p.specKey ~= nowKey then
        return nil, "The last recorded pull was on " .. p.specKey
            .. ".@Pull something on this spec to compare."
    end
    -- see the note in Core.lua: the guard truncated nowHero to nil, so
    -- a hero-tree swap never invalidated the cached diff
    local nowBuild, nowHero
    if NS.CurrentBuildKey then nowBuild, nowHero = NS.CurrentBuildKey() end
    -- READ THE PULL AGAINST ITS OWN BUILD, rather than refusing it.
    --
    -- This returned "not comparable to this build. Pull again." A player
    -- doing six keys a night and respeccing for each one had every pull
    -- refused and a screen reading "nothing recorded yet" - the data was
    -- recorded, correct, and unreachable.
    --
    -- The reasoning was right: an Oracle pull must not be scored against
    -- a Voidweaver reference. The conclusion was wrong. It is comparable
    -- to the ORACLE reference, and the pull stores which build it was.
    --
    -- So the overrides are set for the duration of this comparison and
    -- cleared immediately after. Nothing else in the addon sees them,
    -- and `out.otherBuild` tells the caller to label the screen - an
    -- unlabelled comparison against a build you are not wearing is how
    -- two populations end up on one screen.
    local restoreSpec, restoreHero, restoreName
    local otherBuild = nil
    if p.buildKey and nowBuild and p.buildKey ~= nowBuild then
        local bSpec, bSub = tostring(p.buildKey):match("^(.*):(%d+)$")
        if not (bSpec and bSub) then
            -- Unparseable key: the old refusal stands. Guessing which
            -- build a pull came from is exactly the invention this
            -- change exists to avoid.
            local was = p.heroName or "another hero talent tree"
            return nil, "The last recorded pull was on " .. was
                .. ".@Hero talents change the rotation, so that pull is"
                .. " not comparable to this build. Pull again."
        end
        restoreSpec = NS.SpecKeyOverride
        restoreHero, restoreName = NS.HeroTreeOverride, NS.HeroTreeOverrideName
        NS.SpecKeyOverride = bSpec
        NS.HeroTreeOverride = tonumber(bSub)
        NS.HeroTreeOverrideName = p.heroName
        otherBuild = p.heroName or bSpec
        -- Re-resolve against the pull's build, not the live one - and
        -- against that build's own bucket, for the same reason.
        prof, key, hero, refused = NS.CastProfile()
        NS.SpecKeyOverride = restoreSpec
        NS.HeroTreeOverride, NS.HeroTreeOverrideName = restoreHero, restoreName
        if not prof then
            if type(refused) == "string" then return nil, refused end
            local was = p.heroName or "another hero talent tree"
            return nil, "The last recorded pull was on " .. was
                .. ".@There is no reference for that build in this"
                .. " data, so it cannot be compared. Pull again on"
                .. " this build."
        end
    end

    local out = { key = key, duration = p.duration or 0,
                  otherBuild = otherBuild,
                  samples = prof.openerSamples or prof.castSamples or 1 }
    -- the casts every rate below counts: to the first death (AE3)
    local counts = NS.RateCounts(p)
    -- and the presses the set-aside and before-pull lists hold, for an
    -- ability top players' logs count (owner, Dec 23: Stasis's release
    -- read 0 uses with two saved)
    -- (added to the rows compared, below, once the reference is split)
    local setAside, countUnknown = NS.SetAsideCounts(p)

    -- Reference rates come from full kills. A short pull is mostly opener,
    -- which inflates everything, so "over" on a two-minute pull may be the
    -- burst window rather than a habit.
    -- 1.10.3 (A1, ruling section 3): the guard reads the COUNTED WINDOW,
    -- not the pull's length. Rates run to the first death since 1.10.2, so
    -- a death at 1:45 of an 8:41 wipe is a 105 s window; it was let
    -- through as 521 s. (harness_shortwindow)
    out.window, out.windowKind = NS.CountedWindow(p)
    if out.window < NS.SHORT_WINDOW then
        out.shortWindow = true
        out.warnShort = (out.windowKind == "death")
            and string.format("You were alive for %s, and top players' figures come from whole kills.", NS.Clock(out.window))
            or string.format("It lasted %s, and top players' figures come from whole kills.", NS.Clock(out.window))
    end

    -- meta.encounterName stopped existing when the data went
    -- multi-encounter, which silently killed this warning. The selected
    -- encounter is what the comparison runs against, so that is what a
    -- mismatched pull should be checked for. Containment counts as a
    -- match ("Rotmire" vs "Rotmire the Vile").
    --
    -- CONTENT KIND is checked first and wins: raid reference rates are
    -- boss-length single-target medians and dungeon references are
    -- whole-run totals with trash included, so a key scored against
    -- raid data (or a lone boss pull against whole-key data) is
    -- structurally incomparable even when the names happen to overlap.
    -- Raid advice presented against key play is also WRONG advice on
    -- specs whose kit changes with content - ramp spells earn their
    -- rate from raid damage patterns that keys do not have.
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    do
        local refDungeon = sel and sel.kind == "dungeon"
        local pullKey = (p.kind == "key")
        if sel and sel.kind and p.kind and refDungeon ~= pullKey then
            out.warnEncounter = refDungeon
                and string.format(
                    "Reference for %s is whole-key data, trash included;"
                    .. " you pulled a single boss. Rates are not comparable.",
                    tostring(sel.name or "this encounter"))
                or string.format(
                    "Reference for %s is raid data; you pulled a key."
                    .. " Raid cast rates do not apply to key play.",
                    tostring(sel.name or "this encounter"))
        end
    end
    if not out.warnEncounter
        and sel and sel.name and p.label and p.label ~= "" then
        local a, b = tostring(sel.name):lower(), tostring(p.label):lower()
        if a ~= b and not (a:find(b, 1, true) or b:find(a, 1, true)) then
            out.warnEncounter = string.format("Reference is %s; you pulled %s.",
                sel.name, tostring(p.label))
        end
    end

    -- opener, position by position
    -- No opener for a key at all - not the score, and not the list. The
    -- first pack is whatever the group pulled, so a position-by-position
    -- comparison against a boss opener is noise dressed as analysis.
    if prof.opener and p.kind ~= "key" then
        -- Strip non-rotational entries from BOTH sequences before
        -- pairing them up. Doing it here rather than at render time
        -- matters: the positions have to be renumbered on both sides
        -- together, or a toy removed from one side re-introduces the
        -- off-by-one it was causing.
        local refSeq, mySeq, dropped = {}, {}, 0
        local refFrom = {}     -- filtered position -> original index
        -- Raid buffs are dropped from BOTH sides, so the sequences stay
        -- aligned. Dropping only from yours would shift every position
        -- and turn one pre-pull buff into an opener that "differs" the
        -- whole way down.
        local function OpenerCast(c)
            return Rotational(c) and not NS.IsRaidBuff(c)
        end
        for oi, id in ipairs(prof.opener) do
            local c = Canon(id)
            if OpenerCast(c) then
                refSeq[#refSeq + 1] = c
                refFrom[#refSeq] = oi
            else dropped = dropped + 1 end
        end
        for _, id in ipairs(p.seq or {}) do
            local c = Canon(id)
            if OpenerCast(c) then mySeq[#mySeq + 1] = c
            else dropped = dropped + 1 end
        end
        out.openerDropped = dropped > 0 and dropped or nil
        -- Where does the reference stop agreeing with itself? Telling a
        -- player "you differed from one top parser at position 6" is
        -- much weaker than "strong players stop agreeing after position
        -- 2" - the second is a fact about the fight, the first is a
        -- fact about one stranger.
        if prof.openerAgree and (prof.openerSamples or prof.castSamples or 0) >= 5 then
            local n = prof.openerSamples or prof.castSamples
            for i = 1, math.min(OPENER_SHOW, #refSeq) do
                local a = refFrom[i] and prof.openerAgree[refFrom[i]]
                if a and a < n * 0.6 then
                    out.openerVariesAfter = i - 1
                    break
                end
            end
        end
        -- WHERE THE PLAYER ACTUALLY IS AT EACH REFERENCE POSITION.
        --
        -- Greedy, not a full dynamic-programming alignment. The
        -- sequences are short, share most of their content, and differ
        -- by insertions rather than by rearrangement, so walking
        -- forward with a running offset gets the same answer as a DP
        -- table for a fraction of the code - and the code is the part
        -- that has to be read by someone chasing a wrong finding.
        --
        -- Bounded by MAX_SHIFT. Searching arbitrarily far ahead would
        -- match an ability against an unrelated later cast and call it
        -- the same decision, which is worse than reporting a
        -- divergence: it would be confidently wrong rather than
        -- visibly unsure.
        local openerShift = {}
        do
            local MAX_SHIFT = 4
            local k = 0
            for i = 1, math.min(OPENER_SHOW, #refSeq) do
                local want = refSeq[i]
                if want then
                    if mySeq[i + k] == want then
                        openerShift[i] = i + k
                    else
                        for d = 1, MAX_SHIFT do
                            if mySeq[i + k + d] == want then
                                openerShift[i] = i + k + d
                                k = k + d
                                break
                            end
                        end
                        -- Also allow the player to be AHEAD, which is a
                        -- skipped reference cast rather than an
                        -- inserted one.
                        if not openerShift[i] then
                            for d = 1, MAX_SHIFT do
                                if (i + k - d) >= 1
                                    and mySeq[i + k - d] == want then
                                    openerShift[i] = i + k - d
                                    k = k - d
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end

        out.opener = {}
        for i = 1, math.min(OPENER_SHOW, #refSeq) do
            local want = refSeq[i]
            local got = mySeq[i]
            -- openerAgree indexes the UNFILTERED reference sequence, so
            -- it must be read through the position map rather than by
            -- the filtered index. Dropping it entirely when anything
            -- was filtered threw away the agreement data on exactly the
            -- pulls that most needed it.
            local agree = prof.openerAgree and refFrom[i]
                and prof.openerAgree[refFrom[i]] or nil
            -- A SHARE OF THE FIELD, NOT A HEAD COUNT.
            --
            -- This was `agree < 2`: an absolute cutoff, so at twenty
            -- samples it stood down only for the positions exactly ONE
            -- player reached and scored everything from two upward as
            -- though the field had settled it. Two of twenty is 10%.
            --
            -- Measured across the shipped artifact, per-position
            -- agreement has a median of 0.20 - the typical opener slot
            -- has four of twenty players on it - and 84% of slots sit
            -- below half. Openers diverge in ORDER far more than in
            -- content: fillers weave differently, procs land
            -- differently. So a positional comparison is low-agreement
            -- by nature, and an absolute threshold reads that as
            -- consensus.
            --
            -- 15% is chosen as the point where agreement stops being
            -- distinguishable from chance: with a handful of plausible
            -- abilities at a given slot, two or three of twenty is what
            -- landing at random looks like. It stands down 28.6% of
            -- slots where the old rule stood down 16.4%. That is a
            -- deliberate increase - the positions it adds are the ones
            -- three players out of twenty happened to share.
            --
            -- The absolute floor stays underneath it for the handful of
            -- profiles built from 2 to 7 samples, where a share is too
            -- coarse to mean anything on its own.
            -- Integer arithmetic, not a float ratio. 3/20 is exactly
            -- the threshold and `(3/20) < 0.15` is a comparison between
            -- two inexact doubles - whichever way it lands is an
            -- accident of representation, not a decision. Cross-
            -- multiplying keeps the boundary exact and puts it where it
            -- was chosen: fewer than 15% stands down, exactly 15% is
            -- scored.
            local AGREE_PCT = 15
            local weak = agree and out.samples > 1
                and (agree < 2 or (agree * 100) < (out.samples * AGREE_PCT))
            -- One extra cast shifts everything after it, so an ability
            -- that lands a slot early or late is a near miss, not a
            -- different decision.
            -- Same display name at the same position is the same button.
            --
            -- The screen was showing "Power Word: Radiance" on the left
            -- and "Power Word: Radiance" on the right and declining to
            -- call them the same, because the two sides carried
            -- different ids for it. Whatever the client is doing with
            -- those ids, a reader looking at two identical names beside
            -- a "different" verdict concludes the addon is broken - and
            -- on that point they are right. Name equality at a matched
            -- position is much stronger evidence than the rate heuristic
            -- used for the cast-rate rows, so it is trusted here.
            -- Computed BEFORE `near`, so a name match is never also
            -- reported as an off-by-one against a neighbouring slot.
            local sameName = false
            if want and got and want ~= got then
                local wn, gn = SpellName(want), SpellName(got)
                if wn and gn and wn ~= "" and wn == gn then sameName = true end
            end
            local same = (want == got) or sameName
            -- One extra cast shifts everything after it, so an ability
            -- that lands a slot early or late is a near miss, not a
            -- different decision.
            -- OFFSET-AWARE, NOT PLUS-OR-MINUS-ONE.
            --
            -- Looking one slot either side finds the FIRST insertion and
            -- nothing after it: a second extra cast puts the player two
            -- behind, which the old rule could not see, so it reported a
            -- real divergence for a cast the player did make. Fixture C2
            -- recorded that as pending rather than asserting it.
            --
            -- `openerShift` is a running offset computed once per
            -- comparison by the pre-pass below. It grows as insertions
            -- accumulate, so the tenth position is checked against
            -- wherever the player actually is by then.
            local near = false
            if not same then
                local at = openerShift[i]
                if at and mySeq[at] == want then near = true end
            end
            local identityMismatch = (not same) and got
                and NS.AbilityRelation(want, got) == "replacement"
            if identityMismatch then
                -- Do not turn an unresolved replacement relationship into an
                -- opener failure. The reference and player may simply be
                -- reporting the same UI action under different ids; until
                -- the client-side event is understood, this is evidence
                -- quality, not player behavior.
                weak = true
                near = false
            end
            -- NO CAST RECORDED IS NOT A DIFFERENT CAST.
            --
            -- This loop walks the REFERENCE sequence, so it runs past
            -- the end of a shorter recorded opener and asks what the
            -- player did at a position they have no entry for. `got` is
            -- nil, nothing matches, and the row was rendered "differs"
            -- - a live screenshot showed position 13 reading
            -- "Shadow Word: Madness | nothing | differs". The addon was
            -- reporting an absence as a decision.
            --
            -- Worse, it was inconsistent about it: the same nil at
            -- positions 11 and 12 read "not scored", purely because
            -- those reference positions happened to be low-agreement.
            -- One underlying fact, two verdicts, decided by something
            -- that has nothing to do with the player.
            --
            -- We cannot tell "you skipped a GCD" from "the opener
            -- window ended before their 13th cast", so this stays its
            -- own state and never becomes a difference or a divergence
            -- point. That is the same rule the rest of the addon
            -- follows: if it cannot be established, it stays unknown.
            local noCast = (got == nil)
            out.opener[i] = {
                theirName = SpellName(want),
                -- The id, so the row can show the client's own tooltip.
                -- The record carried a name and a texture but not the
                -- thing needed to look the spell up.
                theirID = want,
                theirIcon = NS.SpellTexture and NS.SpellTexture(want) or nil,
                yourName = got and SpellName(got) or nil,
                same = same, near = near, weak = weak,
                noCast = noCast,
                identityMismatch = identityMismatch,
                agree = agree,
            }
        end

        -- ONE INSERTION IS ONE EVENT, NOT SIX.
        --
        -- An extra cast at position 3 shifts every later position by
        -- one. The `near` rule already stops that becoming a cascade of
        -- false divergences - the player is told nothing untrue - but
        -- they are told it six times, once per shifted slot, and six
        -- off-by-ones read as six mistakes rather than one.
        --
        -- A run is only collapsed when every position in it is shifted
        -- the SAME way. Two separate insertions produce two runs and
        -- stay two events, which is correct: they are two decisions.
        -- Nothing is hidden either - the later rows keep `near` false
        -- but gain `shifted`, so the row still says it matched a slot
        -- over, it just stops claiming to be its own finding.
        local i = 1
        while i <= #out.opener do
            local row = out.opener[i]
            if row and row.near then
                -- refSeq is FILTERED-indexed and refFrom maps filtered
                -- to ORIGINAL, so refSeq[refFrom[i]] reads the wrong
                -- ability. The loop above uses refSeq[i]; this must
                -- too. Caught before it ran, unlike the last time two
                -- index spaces were mixed in this file.
                --
                -- Direction, from the run's first row: the player is
                -- either a slot late (they inserted) or a slot early
                -- (they skipped).
                local dir = nil
                if mySeq[i + 1] and mySeq[i + 1] == refSeq[i] then
                    dir = 1          -- inserted: player runs one behind
                elseif mySeq[i - 1] and mySeq[i - 1] == refSeq[i] then
                    dir = -1         -- skipped: player runs one ahead
                end
                local j = i + 1
                while dir and out.opener[j] and out.opener[j].near
                    and mySeq[j + dir]
                    and mySeq[j + dir] == refSeq[j] do
                    out.opener[j].near = false
                    out.opener[j].shifted = dir
                    j = j + 1
                end
                if j > i + 1 then
                    row.shiftRun = j - i
                    row.shiftDir = dir
                end
                i = j
            else
                i = i + 1
            end
        end
    end

    -- cast rates, merged by name and stripped of noise
    if prof.cpm and (p.duration or 0) > 20 then
        local mins = (p.activeDuration or p.duration) / 60
        -- filtered: see NS.ReferenceCasts
        -- BEFORE ANYTHING FOLDS, decide what is allowed to.
        --
        -- Both sides' RAW ids go in: the player's own casts and the
        -- reference's cast table. Any id whose base also appears in
        -- that union is two abilities for this population and will not
        -- fold. This has to run before ReferenceCasts, because that is
        -- where the folding starts.
        do
            local universe = {}
            for id in pairs(counts or {}) do
                universe[tonumber(id) or id] = true
            end
            for id in pairs((prof and prof.cpm) or {}) do
                universe[tonumber(id) or id] = true
            end
            NS.ComputeSplits(universe)
        end
        local theirCPM, dropped, _, excluded, foreign, identity, _, droppedIds =
            NS.ReferenceCasts(prof, counts, mins)
        -- an ability compared here that the client set aside or the
        -- before-pull list holds: those presses count (owner, Dec 23). A
        -- proc split off as "triggered, not pressed" (DE2) stays apart.
        for id, n in pairs(setAside) do
            local c = Canon(id) or id
            if theirCPM and (theirCPM[c] ~= nil or theirCPM[id] ~= nil) and not (foreign and foreign[c]) then
                counts[id] = (counts[id] or 0) + n
            end
        end
        -- NOT A SEPARATE PRESS. The reference ships castLinks, measured
        -- from same-millisecond co-firing across the cohort: an echo is
        -- a second id logged by the same press (Verdant Embrace's heal
        -- id), a triggered id rides along with several presses (a
        -- proc). Neither is a decision, so neither gets a row - and
        -- neither is folded into anything. They are claimed here,
        -- before the availability labels, because "recorded with
        -- another cast" is the accurate reason and "not available to
        -- you, usually the other hero tree" is not.
        local notDec = {}
        do
            -- LET OUT LATER UNDER ANOTHER ID (screenshot fix 3, Dec 26):
            -- Stasis lets out each Dream Breath stored in it as 355941,
            -- the press already logged as 355936 when it went in
            -- (GameLists' storedRelease). The same press twice: no row,
            -- recorded with the spell that let it out.
            local gl = NS.GameLists
            for b, by in pairs((type(gl) == "table" and type(gl.storedRelease) == "table") and gl.storedRelease or {}) do
                b, by = tonumber(b), tonumber(by)
                if b and by then notDec[b] = { kind = "echo", with = by } end
            end
            -- A SECOND ID OF ONE PRESS the build's links miss (GameLists'
            -- sameCast, the Deep dive cleanup, addition B): Verdant
            -- Embrace's heal 361195, logged with every Verdant Embrace
            for b, by in pairs((type(gl) == "table" and type(gl.sameCast) == "table") and gl.sameCast or {}) do
                b, by = tonumber(b), tonumber(by)
                if b and by then notDec[b] = { kind = "echo", with = by } end
            end
            -- A SECOND ID OF ONE BUTTON, LOGGED AFTER ITS PRESS (GameLists'
            -- releases, owner, Dec 27, after 804b4f4: one button, one row):
            -- Unity Within after Celestial Conduit, Alter Time's return,
            -- Frostwyrm's Fury's 1265384. One the client can press would
            -- be a cast-rate row of its own; it is recorded with its press
            -- (one it can't, Stasis's 370564, is set aside as before)
            for b, by in pairs((type(gl) == "table" and type(gl.releases) == "table") and gl.releases or {}) do
                b, by = tonumber(b), tonumber(by)
                if b and by and not notDec[b] and Pressable(b) then notDec[b] = { kind = "echo", with = by } end
            end
            -- A TRINKET'S SECOND ID THAT FIRES BY ITSELF (GameLists'
            -- firesByItself, owner, Dec 26): triggered, not a press. Empty
            -- since Dec 27: Soulcoiler Ritual Vessel's 1291894, listed here
            -- first, is its on-use spell, a press
            for b in pairs((type(gl) == "table" and type(gl.firesByItself) == "table") and gl.firesByItself or {}) do
                b = tonumber(b)
                if b and not notDec[b] then notDec[b] = { kind = "triggered" } end
            end
            local links = prof and prof.castLinks
            if type(links) == "table" then
                -- SAME NAME, OR IT IS NOT ONE PRESS (2026-09-27). 55
                -- holdout logs: every true echo shares its partner's name
                -- (Consuming Fire, Throw Glaive, Lunar Beam, Takedown,
                -- Flame Shock). Cross-name same-millisecond pairs were a
                -- macro'd trinket (Voracious Heart with Berserk, with
                -- Ancestral Call) - a real decision, kept as its own row.
                for b, a in pairs(links.echo or {}) do
                    b, a = tonumber(b), tonumber(a)
                    if b and a and SpellName(b) == SpellName(a) then
                        notDec[b] = { kind = "echo", with = a }
                    end
                end
                for _, b in ipairs(links.triggered or {}) do
                    b = tonumber(b)
                    if b and not notDec[b] then notDec[b] = { kind = "triggered" } end
                end
                -- ONE PRESS, TWO IDS, EITHER ORDER (12.1.5 rebuild). Which id
                -- the log writes first flips between logs, so the build
                -- ships the pair unordered and this client keeps the one it
                -- can press; the other is recorded with it. Both or neither
                -- pressable: no claim. Same name only (rule 4 above).
                for _, pr in ipairs(links.pair or {}) do
                    local a, b = tonumber(pr[1]), tonumber(pr[2])
                    if a and b and SpellName(a) == SpellName(b)
                       and not notDec[a] and not notDec[b] then
                        local pa, pb = Pressable(a), Pressable(b)
                        if pa and not pb then
                            notDec[b] = { kind = "echo", with = a }
                        elseif pb and not pa then
                            notDec[a] = { kind = "echo", with = b }
                        end
                    end
                end
            end
            local nd = {}
            -- [A 1.10.4] 14.16(b): THE CLAIM IS THE ONE PLACE. A claimed id
            -- left in `excluded`, `droppedIds` and the dropped count was
            -- placed twice (Twin Flame, 1265991, on c3c3707b4d9a: "1 in
            -- two, notDecisions+excluded") and named twice on the tab.
            -- (harness_execlead "14.16b")
            local claimedDrop = {}
            for id in pairs(notDec) do
                claimedDrop[id] = true
                local c = Canon(id)
                if c then claimedDrop[c] = true end
            end
            for id in pairs(claimedDrop) do
                if excluded then excluded[id] = nil end
            end
            if droppedIds then
                local keep = {}
                for _, id in ipairs(droppedIds) do
                    if claimedDrop[id] then dropped = math.max(0, (dropped or 0) - 1)
                    else keep[#keep + 1] = id end
                end
                droppedIds = keep
            end
            for id, info in pairs(notDec) do
                local ref = tonumber((prof.cpm or {})[tostring(id)]) or 0
                if theirCPM then theirCPM[id] = nil end
                if foreign then foreign[id] = nil end
                if ref > 0 or (counts[id] or 0) > 0 then
                    nd[#nd + 1] = { id = id, name = SpellName(id),
                        kind = info.kind, with = info.with,
                        withName = info.with and SpellName(info.with) or nil,
                        theirs = ref, mine = (counts[id] or 0) / mins }
                end
            end
            -- [A 1.10.4] 14.16(d): ties by id, not by table order
            table.sort(nd, function(x, y)
                if x.theirs ~= y.theirs then return x.theirs > y.theirs end
                return x.id < y.id
            end)
            if #nd > 0 then out.notDecisions = nd end
        end
        out.refDropped = dropped
        out.refDroppedIds = droppedIds
        out.excluded = excluded
        out.identityMismatches = identity
        -- A NAME CANNOT BE BOTH COMPARED AND NOT IN YOUR SPELLBOOK.
        --
        -- The Execution tab listed "Void Shield 5.9 vs 3.3" in the cast
        -- rates and, four rows lower, "Not in your spellbook, so not
        -- compared: Void Shield". Both lists were right about their own
        -- id: the reference carries two ids that resolve to the same
        -- name (an override and its base), and the client says the
        -- player knows one and not the other. The reader has no way to
        -- see that, so it reads as the addon contradicting itself.
        --
        -- If any id under a given name IS being compared, the player
        -- plainly has the ability, and the un-castable sibling is a
        -- data artefact rather than something to tell them about.
        -- name -> the compared id (lowest, so the choice is stable)
        local comparedNames = {}
        for id in pairs(theirCPM) do
            local nm = SpellName(id)
            if nm and not (comparedNames[nm] and comparedNames[nm] < id) then comparedNames[nm] = id end
        end
        -- An identity id is listed once, in the identity notice: never
        -- also as the other hero tree (J4, judge 3c-2).
        for _, row in ipairs(identity or {}) do
            for _, id in ipairs({ row.referenceID, row.observedID }) do
                if foreign and id then foreign[id] = nil; local c = Canon(id); if c then foreign[c] = nil end end
            end
        end
        local ft = {}
        for id, rate in pairs(foreign or {}) do
            local nm = SpellName(id)
            if nm and comparedNames[nm] then
                -- not drawn, but accounted for: the sibling and the
                -- compared id it shares a name with (judge 3c-3)
                out.sameName = out.sameName or {}
                out.sameName[id] = comparedNames[nm]
            else
                -- proc: the client saw it on this pull and set it aside as
                -- not pressable (p.filtered) - triggered, not missing (DE2)
                local e = { id = id, name = nm, theirs = rate,
                            proc = ((p.filtered or {})[id] or 0) > 0 or nil }
                -- A CONSUMABLE (screenshot fix 13, Dec 26): anyone can use a
                -- potion, so it is never "not available to you". topUse: the
                -- build's check says "Top players use it" is fair here
                -- (prof.useFair, tools/ratecheck.py)
                if NS.GameLists and NS.GameLists.consumables and NS.GameLists.consumables[tonumber(id)] then
                    e.consumable = true
                    e.topUse = (type(prof.useFair) == "table" and prof.useFair[tostring(id)] == true) or nil
                    -- how many top players' logs used it (cpmDist's n, five
                    -- or more), for "N of 20 top players use it" (owner's
                    -- review of cd1916b: never "you don't have it")
                    local d = type(prof.cpmDist) == "table" and prof.cpmDist[tostring(id)] or nil
                    e.users = type(d) == "table" and tonumber(d[7]) or nil
                end
                ft[#ft + 1] = e
            end
        end
        -- [A 1.10.4] 14.16(d): ties by id, not by table order
        table.sort(ft, function(a, b)
            if a.theirs ~= b.theirs then return a.theirs > b.theirs end
            return a.id < b.id
        end)
        if #ft > 0 then out.otherTree = ft end
        local rows, seen = {}, {}
        for id, theirRate in pairs(theirCPM) do
            seen[id] = true
            -- identity: in a pair the addon could not reconcile, so drawn
            -- "not matched" and never compared (J4)
            rows[#rows + 1] = { id = id, mine = (counts[id] or 0) / mins,
                                theirs = theirRate, identity = excluded[id] or nil }
        end
        for id, n in pairs(counts) do
            -- `excluded` is not "the reference lacks it", it is "this is
            -- not a decision either side makes". Listing it here is what
            -- produced "Shadowy Apparition 42.0 vs 0.0 extra" - the addon
            -- inventing a fault out of its own filter.
            -- ...and it must be something you CHOSE to press. An
            -- encounter mechanic the boss makes you cast - "[DNT] Root
            -- Ghost" at 47/min, a rate no button sustains - is not a
            -- rotational decision, and listing it as "extra" against a
            -- reference of 0.0 invents a fault out of a raid script.
            -- The reference side already applies this test; the
            -- player's side did not.
            local rot = Rotational(id) or (n / mins) <= HUMAN_MAX_PER_ABILITY
            if not seen[id] and not notDec[id] and rot and (n / mins) >= 1 then
                -- `excluded` still suppresses the FINDING; the row is
                -- shown and marked, because an ability the player cast
                -- 15 times belongs on the cast table whatever the addon
                -- can or cannot conclude about it.
                --
                -- noRef: the reference has NO ENTRY for this id. That is
                -- not the same fact as a reference rate of zero, and
                -- `theirs = 0` cannot tell them apart. "You 1.4, them
                -- 0.0" says the field never presses this - a real and
                -- actionable claim - where the truth is that we have no
                -- basis for comparison at all. A live report showed
                -- Vampiric Touch that way on a Shadow Priest, inside a
                -- table captioned "all 13 comparable abilities".
                --
                -- This branch only ever runs for ids absent from the
                -- reference rows, so the flag is exact rather than
                -- inferred from the zero.
                --
                -- TWO REASONS THERE IS NO ENTRY, AND THEY ARE NOT THE
                -- SAME MESSAGE.
                --
                -- "No basis for comparison" was the right correction to
                -- printing 0.0, but it is still one answer to two
                -- questions. The reference cpm table drops any ability
                -- whose median is under 0.5/min, which was written to
                -- keep one-off utility casts out of a RATE comparison
                -- and does exactly that. The consequence is that a
                -- three-minute cooldown on a five-minute fight sits at
                -- 0.2 to 0.4/min and is structurally below any
                -- per-minute floor - so the abilities an opener is
                -- largely MADE of are the ones the rate table cannot
                -- keep. Across the shipped reference, 444 of 578
                -- profiles have at least one ability in the opener with
                -- no cpm entry.
                --
                -- The opener settles it without any new data. If the id
                -- is in there, the reference demonstrably pressed it and
                -- the only true statement is that its rate is too low
                -- to compare. If it is in neither, the addon really has
                -- not seen the field cast it.
                --
                -- Told apart here rather than in the UI because this is
                -- a fact about the reference data, and the caption is
                -- then just a caption.
                -- Canon returns nil for an id it has no relation for,
                -- and in Lua nil == nil is true - so comparing the two
                -- canons directly would match ANY unrecognised opener id
                -- against ANY unrecognised id of the player's, which is
                -- most of them on a new patch. The identity comparison
                -- only counts when there is an identity on both sides;
                -- the raw id equality below is what carries the ordinary
                -- case.
                local myCanon = Canon(id)
                local inOpener = false
                for _, oid in ipairs((prof and prof.opener) or {}) do
                    if oid == id then
                        inOpener = true
                        break
                    end
                    local theirCanon = Canon(oid)
                    if myCanon and theirCanon and myCanon == theirCanon then
                        inOpener = true
                        break
                    end
                end
                rows[#rows + 1] = { id = id, mine = n / mins, theirs = 0,
                                    noRef = true,
                                    -- Cast by the reference, just not at
                                    -- a rate this table can speak to.
                                    refRare = inOpener or nil,
                                    identity = excluded[id] or nil }
            end
        end
        -- Merge by IDENTITY, with the name kept for display only.
        --
        -- This used to key on SpellName(id), which quietly made the
        -- localized string the unit of comparison. On an English client
        -- two ids that share a name merged and the arithmetic came out
        -- right; on a client where the same two ids render differently
        -- they did not, and the same pull produced different findings
        -- depending on the player's language. Canon is the identity, so
        -- Canon is what merges. Rows that genuinely are one ability
        -- under two ids are the job of the identity relations above, not
        -- of a string collision that happens to work in one locale.
        local byKey, merged = {}, {}
        for _, r in ipairs(rows) do
            local key = Canon(r.id) or r.id
            local hit = byKey[key]
            if hit then
                -- Only a fold the PLAYER made (/hind equiv) reaches here
                -- now. If both ids carry a reference rate, the row is a
                -- sum over two populations and no single id's
                -- distribution describes it - see multiRef below.
                if (hit.theirs or 0) > 0 and (r.theirs or 0) > 0 then
                    hit.multiRef = true
                end
                hit.mine = hit.mine + r.mine
                hit.theirs = hit.theirs + r.theirs
                -- Carry refRare across the merge, but only while BOTH
                -- sides are unmatched. If `hit` already has a real
                -- reference rate then this identity is being compared,
                -- and "too rarely to compare" would contradict the
                -- number printed in the same row. Without this the flag
                -- depended on which of two ids under one identity was
                -- visited first, which pairs() does not promise.
                if hit.noRef and r.refRare then hit.refRare = true end
            else
                r.name = SpellName(r.id)
                byKey[key] = r
                merged[#merged + 1] = r
            end
        end
        -- No display-name merge (2026-09-27). Two ids that render the
        -- same name are two ids: each keeps its own row and is compared
        -- against the field's rate for that exact id. The pass this
        -- replaced added two reference medians together (Blizzard 0.8 +
        -- 1.9 shown as 2.7, a rate no group of players produced) and
        -- joined declared REPLACEMENT pairs the identity rules keep apart.
        local keep = {}
        -- the timeline's own spells (addition A): in no cast-rate list
        local tlIds = (NS.TimelineIds and NS.TimelineIds(p, prof)) or {}
        for _, r in ipairs(merged) do
            r.delta = r.mine - r.theirs
            -- a count the saved times can't settle is never below (owner, Dec 23)
            if countUnknown[r.id] then r.countUnknown = true end
            -- hybrid floor: 1/min absolute AND 15% relative. A flat
            -- 1.0 called a 2.0/min ability a 50% deviation while
            -- ignoring 10% on a 9.9/min one.
            -- WHERE IN THE FIELD, when the reference says.
            --
            -- The two thresholds below are a proxy for "is this far
            -- enough from the middle to be worth mentioning", built
            -- when the reference carried only a median. A median cannot
            -- say whether 3.8 against 4.2 is unusual: if the field runs
            -- 4.0 to 4.4 it is way out, and if it runs 2.0 to 7.0 it is
            -- ordinary. Both look identical to a percentage.
            --
            -- Where the artifact carries a distribution, use it: a rate
            -- inside the field's own middle 80% is not a finding, and
            -- one outside it is, whatever the absolute gap. That is
            -- also what lets the tab say "below 90% of the reference"
            -- instead of a difference the reader cannot check.
            --
            -- Dormant on artifacts built before distributions existed,
            -- which is every artifact today, so this changes nothing
            -- until the data arrives.
            -- A row the player folded from two reference ids is a sum
            -- over two populations; one id's distribution would print
            -- that id's median as if it were the whole row's (the live
            -- "Merithra's Blessing 4.3 vs 0.9"). No band rather than a
            -- wrong one.
            -- [A 1.10.4] 14.1, row 3 before row 4: the KIND of a row the
            -- fight decides is set whether or not it has a distribution. It
            -- was set only in the branch below, so a contextual id with no
            -- cpmDist (Disintegrate on Preservation) fell to "No range".
            -- The branch below sets the same kinds first, then the rest.
            -- (harness_execlead "14.1 row 3")
            -- A SPELL WITH ITS OWN ROW ON THE COOLDOWN TIMELINE (the Deep
            -- dive cleanup, addition A, Dec 26): the timeline judges it
            -- (prof.cdRows), so it is in no cast-rate list - not below,
            -- inside, above or "depends on the fight" - on any screen
            -- (NS.ExecutionGroupOf's "timeline" group)
            r.timeline = (tlIds[tonumber(r.id)] == true) or nil
            do
                local ctx0 = NS.ContextualFor(prof)
                local cs0 = ctx0 and key and ctx0[key]
                -- screenshot fix 7 (Dec 26): the same rules as below
                local fair0 = RateFair(prof, r.id)
                local why0 = NS.NotTimedReason and NS.NotTimedReason(r.id, key)
                if NS.SITUATIONAL[r.id] or why0 == "movement" then
                    r.kind = "situational"
                elseif why0 == "raid" or why0 == "utility" then
                    -- the raid's calls (owner, Dec 27): not compared
                    r.kind, r.raidDecides = "situational", true
                elseif DefensiveRow(prof, r.id) then
                    r.kind, r.defensive = "contextual", true
                elseif fair0 == false then
                    r.kind = "contextual"
                elseif cs0 and cs0[tostring(r.id)] and fair0 ~= true then
                    r.kind = "contextual"
                end
            end
            local d = (not r.multiRef) and prof and prof.cpmDist
                and prof.cpmDist[tostring(r.id)]
            if d and d[7] and d[7] >= 5 then
                local p10, p90 = d[1], d[5]
                r.p10, r.p50, r.p90, r.n = d[1], d[3], d[5], d[7]

                -- ONE POPULATION PER FINDING.
                --
                -- `theirs` came from prof.cpm and the band from
                -- prof.cpmDist - two tables, with nothing making them
                -- agree. A live screen showed "Void Shield 6.7 to 8.8
                -- per minute" directly above "the reference players run
                -- 2.0 to 3.6, so you are above nine in ten of them". A
                -- median of 8.8 cannot sit outside a 2.0-3.6 band: the
                -- two numbers described different groups, and the row
                -- contradicted itself in two adjacent lines.
                --
                -- Where a distribution exists it wins, because it is
                -- what the band and the robust z are computed from. A
                -- reader checking 6.7 against 2.0-3.6 must not also be
                -- handed a fourth number from somewhere else.
                r.theirs = d[3]
                local mine = r.mine or 0
                if mine < p10 then
                    r.band = "below"
                elseif mine > p90 then
                    r.band = "above"
                else
                    r.band = "within"
                end

                -- OUTSIDE THE BAND IS NOT ENOUGH ON ITS OWN.
                --
                -- p10 to p90 excludes a fifth of the field BY
                -- CONSTRUCTION. Compare sixteen abilities, as a Shadow
                -- Priest does, and an entirely ordinary player collects
                -- three findings from arithmetic alone. A rule that
                -- manufactures findings in proportion to how much data
                -- it has is worse than the crude threshold it replaced.
                --
                -- So the band decides DIRECTION and a robust z decides
                -- whether to say anything. z uses the median and the
                -- median absolute deviation, both of which survive one
                -- freak parse, unlike a mean and a standard deviation.
                --
                -- The floor matters as much as the statistic. A field
                -- that agrees to within 0.05/min gives a MAD near zero
                -- and every z goes to infinity, so a rounding
                -- difference becomes a screaming finding. The floor is
                -- the larger of a fixed 0.1/min and a tenth of the
                -- median: below that the field is quoting the same
                -- number, not agreeing precisely.
                local mad = math.max(d[6] or 0, 0.1, (d[3] or 0) * 0.10)
                r.z = (mine - (d[3] or 0)) / mad
                -- RULE 2: A FEW-TIMES-A-FIGHT ABILITY IS COUNTED, NOT RATED.
                --
                -- A cooldown used twice a fight has a per-minute rate set
                -- mostly by fight length, and a field of whole-number
                -- counts makes bands like "0.9 to 0.9" (55 holdout logs,
                -- 2026-09-27). Compared in USES instead: the field's rate
                -- times THIS pull's length, so a 3-minute wipe is not held
                -- to a 7-minute kill, and a verdict only when the player
                -- is a whole use outside the field's range - a count
                -- cannot be off by 0.3.
                local expU = (d[3] or 0) * mins
                -- WHICH ROWS ARE COOLDOWNS (PX21): top players' uses in
                -- their own kill, not in this pull - a short wipe must not
                -- turn a spammed heal into a cooldown. Compared in uses
                -- this pull either way.
                local perKill = (d[3] or 0) * (((tonumber(prof.runSeconds) or 0) > 0)
                    and (prof.runSeconds / 60) or mins)
                r.perKillUses = perKill
                -- a healing cooldown on the timeline reads in uses, as the
                -- timeline counts it and as the other cooldowns read
                -- (screenshot fix 12, Dec 26: Stasis read per minute at
                -- about 6.7 uses a kill, just past PER_FIGHT_MAX)
                if perKill <= NS.PER_FIGHT_MAX or CdRowKind(prof, r.id) == "heal" then
                    r.perFight = true
                    r.mineUses = math.floor(mine * mins + 0.5)
                    r.theirUses = expU
                    r.loUses, r.hiUses = (d[1] or 0) * mins, (d[5] or 0) * mins
                    -- AND the same robust z every per-minute row clears,
                    -- in uses, with a floor of one use. Without it the
                    -- per-fight rule raised findings on held-out top
                    -- players from 0.28 to 0.42; with it, 0.21 (and the
                    -- advice they are told from 0.16 to 0.09). A gap of
                    -- one or two uses is shown in the table, not told.
                    r.zUses = (r.mineUses - expU)
                        / math.max((d[6] or 0) * mins, NS.PER_FIGHT_FLOOR)
                    if r.mineUses <= r.loUses - 1 then
                        r.band = "below"
                    elseif r.mineUses >= r.hiUses + 1 then
                        r.band = "above"
                    else
                        r.band = "within"
                    end
                end

                -- And the threshold rises with the number of abilities
                -- being tested, because twenty independent chances to
                -- be unusual is not the same as one. Not a formal
                -- correction - the tests are not independent and the
                -- distributions are not normal, so a p-value here would
                -- be false precision - but the direction is right and
                -- the size is honest: about half a z per doubling.
                local k = 0
                for _ in pairs(theirCPM or {}) do k = k + 1 end
                local thr = 2.5 + 0.5 * math.log(math.max(k, 1) / 5) / math.log(2)
                r.zThreshold = thr

                -- WHAT KIND OF THING THIS IS, in one word.
                --
                -- Replaces good/bad, which the reference cannot
                -- support. Every value here is a statement about the
                -- EVIDENCE, not about the player.
                --
                --   variable  the field disagrees with itself
                --   typical   inside the field
                --   deviation outside it, past the threshold
                --
                -- VARIABLE is the one the earlier rules could not
                -- express, and it is the honest answer for a
                -- surprising amount of a rotation. When the reference's
                -- own spread is as wide as its middle - Shadow Word:
                -- Death cast 0.4/min by some and 4/min by others - the
                -- median is not a target anyone is aiming at, and
                -- "you are below it" is a claim about an average that
                -- describes nobody. No finding, either direction.
                -- THE FIGHT DECIDES THIS ONE, NOT THE PLAYER.
                --
                -- Marked by the generator for abilities whose median
                -- rate swings across encounters for this spec: Charge,
                -- Disengage, the mobility and movement-gated cooldowns.
                -- A holdout run reported those as deviations, correctly
                -- by arithmetic and uselessly as advice, because how
                -- often you Charge is set by how much the boss moves.
                --
                -- Checked BEFORE the spread test: a fight-determined
                -- ability can look perfectly agreed-upon on one
                -- encounter, which is exactly when it is most
                -- misleading.
                local ctx = NS.ContextualFor(prof)
                local ctxSpec = ctx and key and ctx[key]
                local spread = (d[5] or 0) - (d[1] or 0)
                local mid = math.max(d[3] or 0, 0.1)
                -- IS THE RATE FAIR TO COMPARE ON THIS BOSS? (screenshot fix
                -- 7, Dec 26) tools/ratecheck.py held each top player's log
                -- out: true where 2 in 10 of them or fewer would be told
                -- wrongly (compared, whatever the spec-wide mark says),
                -- false elsewhere (left to the fight). No entry: as before.
                -- Every row since follow-up 1 (Dec 26), the 8 in 10 the
                -- range shows; a hero bucket's over its own tree's logs.
                local fair = RateFair(prof, r.id)
                if fair == true then r.fair = true end
                local why = NS.NotTimedReason and NS.NotTimedReason(r.id, key)
                if NS.SITUATIONAL[r.id] or why == "movement" then
                    -- Rule 3: assignments and positioning decide these.
                    r.kind = "situational"
                elseif why == "raid" or why == "utility" then
                    -- Bloodlust, Soulstone, Leg Sweep and the like: the raid
                    -- decides when these go out (owner, Dec 27, after
                    -- 804b4f4), so they are shown and not compared
                    r.kind, r.raidDecides = "situational", true
                elseif DefensiveRow(prof, r.id) then
                    -- A PERSONAL DEFENSIVE (screenshot fix 7, Dec 26): the
                    -- timeline's own row (cdRows "def") and Stay Alive say
                    -- when to press it; its count is not a casting finding
                    r.kind, r.defensive = "contextual", true
                elseif fair == false then
                    r.kind = "contextual"
                elseif ctxSpec and ctxSpec[tostring(r.id)] and fair ~= true then
                    r.kind = "contextual"
                elseif spread >= mid then
                    r.kind = "variable"
                elseif r.band ~= "within" and not r.identity and math.abs(
                        (r.perFight and r.zUses) or r.z) >= thr then
                    -- A per-fight row has already cleared a whole-use
                    -- tolerance; the rate z would re-judge it in the
                    -- units rule 2 replaced.
                    r.kind = "deviation"
                    keep[#keep + 1] = r
                else
                    r.kind = "typical"
                end
            -- FEWER THAN FIVE PLAYERS IS NOT A FIELD (2026-09-28). This
            -- fallback scored rows with no distribution - an ability
            -- under MIN_OBSERVATIONS reference players cast - on a raw
            -- 1.0/min gap, and Priorities reported it at HIGH: "Light's
            -- Blessing 0.0 against their 1.6", a racial almost nobody in
            -- the reference has. When the data carries distributions, a
            -- row without one is shown ("no spread recorded") and never
            -- scored; the holdout evaluator never scored those either.
            -- Only data with no distributions at all keeps the fallback.
            elseif not (type(prof and prof.cpmDist) == "table" and next(prof.cpmDist))
               and not NS.SITUATIONAL[r.id] and r.kind ~= "contextual" and not r.identity
               and math.abs(r.delta) >= 1.0
               and math.abs(r.delta) >= (r.theirs or 0) * 0.15 then
                keep[#keep + 1] = r
            end
        end
        -- ties by spell id, so two runs agree (1.10.3, ruling 1.4)
        table.sort(keep, function(a, b)
            local da, db = math.abs(a.delta), math.abs(b.delta)
            if da ~= db then return da > db end
            return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
        end)
        out.rates = keep

        -- AND THE WHOLE COMPARISON, not only what crossed the floor.
        --
        -- `merged` already holds every comparable ability with both
        -- rates on it, and was thrown away here. The threshold above
        -- decides what is worth CALLING OUT; it should not decide what
        -- the player is allowed to SEE. A Shadow Priest who casts
        -- fourteen abilities and is shown three of them cannot tell
        -- whether the other eleven matched, were never compared, or
        -- were dropped as trinkets - three very different facts that
        -- looked identical.
        --
        -- Sorted by the player's own rate, because this list answers
        -- "what did I press, and how does each compare", which is read
        -- top-down from the thing pressed most. `out.rates` stays
        -- sorted by size of difference: different question, different
        -- order.
        local all = {}
        for _, r in ipairs(merged) do all[#all + 1] = r end
        table.sort(all, function(a, b)
            local ma, mb = a.mine or 0, b.mine or 0
            if ma ~= mb then return ma > mb end
            return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
        end)
        out.ratesAll = all

        -- Look for one-button-two-ids before these rows are presented as
        -- behaviour. Reference-only candidates come from BOTH the rows
        -- where the player recorded nothing and the otherTree bucket,
        -- since an id the client denies is exactly the shape a renamed
        -- or replaced ability takes.
        local refOnly, mineOnly = {}, {}
        for _, r in ipairs(keep) do
            if (r.mine or 0) == 0 and (r.theirs or 0) > 0 then
                refOnly[#refOnly + 1] = { id = r.id, name = r.name, rate = r.theirs }
            elseif (r.theirs or 0) == 0 and (r.mine or 0) > 0 then
                mineOnly[#mineOnly + 1] = { id = r.id, name = r.name, rate = r.mine }
            end
        end
        for _, fr in ipairs(ft) do
            refOnly[#refOnly + 1] = { id = fr.id, name = fr.name, rate = fr.theirs }
        end
        local suspects = NS.SuspectedIdentityPairs(refOnly, mineOnly)
        if #suspects > 0 then out.suspectedIdentity = suspects end

        out.ratesClean = (#keep == 0)
        local over, total = 0, 0
        for _, r in ipairs(keep) do
            total = total + 1
            if r.delta > 0 then over = over + 1 end
        end
        -- casting more of everything is a target-count difference, not
        -- overcasting, and saying so avoids a misleading verdict
        if total >= 3 and over == total then
            out.allOver = "You cast more of every ability compared. A pull with more targets than theirs does that, and this can't see target counts."
        end
    end

    -- follow-up habits
    if prof.trans and p.trans then
        -- A transition into or out of an excluded ability is not a
        -- habit. Shadowy Apparition "follows" everything in the log
        -- because it procs constantly, so without this filter the
        -- section was five rows of the same derived cast - on the same
        -- screen as the notice saying it had been excluded.
        local excl = out.excluded or {}
        local rows, seenPair = {}, {}
        -- [A 1.10.4] 14.16(d): TIES BREAK BY ID wherever the shown order or
        -- choice depends on a walk. Under Lua 5.4 `pairs` order changes run
        -- to run, and "after Battle Stance Revenge" was in one run and not
        -- the next: the outer walk is in key order, an equal share keeps
        -- the lower b id, and the rows sort by gap, then aID, then bID.
        -- (harness_execlead "14.16d")
        for _, aStr in ipairs(NS.KeysInOrder(prof.trans)) do
            local theirNexts = prof.trans[aStr]
            local a = Canon(tonumber(aStr))
            -- Non-rotational abilities are not habits either. "after
            -- Order Up! -> Order Up!" is a Murder Row event firing
            -- twice, not something the player chose.
            local mine = a and (not excl[a]) and Rotational(a) and p.trans[a]
            if mine then
                local myTotal = 0
                for _, n in pairs(mine) do myTotal = myTotal + n end
                if myTotal >= 4 then
                    local topB, topPct = nil, 0
                    -- the inner walk may run in any order: an equal
                    -- share keeps the lower b id, so the choice does not
                    -- depend on it
                    for bStr, pct in pairs(theirNexts) do
                        local b = Canon(tonumber(bStr))
                        if b and not excl[b] and Rotational(b)
                            and (pct > topPct or (pct == topPct and topB and b < topB)) then
                            topB, topPct = b, pct
                        end
                    end
                    if topB then
                        local myPct = 100 * (mine[topB] or 0) / myTotal
                        local sig = SpellName(a) .. ">" .. SpellName(topB)
                        if topPct - myPct >= 20 and not seenPair[sig] then
                            seenPair[sig] = true
                            rows[#rows + 1] = { aName = SpellName(a),
                                bName = SpellName(topB),
                                -- The ids, so the row can carry an icon
                                -- and the client's tooltip. Names alone
                                -- made this the one table in the addon
                                -- with no icon at all, which read as a
                                -- rendering fault rather than a
                                -- deliberate difference.
                                aID = a, bID = topB,
                                theirs = math.floor(topPct),
                                mine = math.floor(myPct),
                                -- your casts of A followed by a cast: the
                                -- count your share rests on (item 1.8)
                                myN = myTotal,
                                gap = topPct - myPct }
                        end
                    end
                end
            end
        end
        table.sort(rows, function(x, y)
            if x.gap ~= y.gap then return x.gap > y.gap end
            if x.aID ~= y.aID then return x.aID < y.aID end
            return x.bID < y.bID
        end)
        out.follows = rows
    end

    local dead = 0
    -- p.gaps unguarded crashed RotationDiff on any lastPull saved by a
    -- version that didn't record gaps - the whole EXECUTION tab went
    -- blank after upgrade. Same family as the stale-encounter bug:
    -- state written by old code, read by new code, no migration.
    for _, g in ipairs(p.gaps or {}) do
        if g > DEAD_GCD then dead = dead + 1 end
    end
    out.dead, out.median = dead, Median(p.gaps or {})
    out.role = p.role or (NS.PlayerRole and NS.PlayerRole())
    out.kind = p.kind or "boss"
    -- How many opener positions came from before the pull. Recorded
    -- since forever and never surfaced, so a spliced opener looked
    -- like a plain one and a reader comparing positions had no way to
    -- know two of them happened before the fight started.
    out.prePull = p.prePull
    out.hero = hero
    out.deadSpans = p.dead
    -- the strip stops where the count stops (1.10.3 A7)
    if out.windowKind == "death" then
        out.stripStop = out.window
        out.stripSpans = NS.GapSpansToDeath(p, out.window)
    end
    out.ooc = p.ooc   -- out-of-combat stretches in a key (casting strip)
    -- The timeline's raw material. Passed through rather than
    -- summarised: everything else in `out` is a comparison, and these
    -- are the pull itself, which is the one thing on the screen that
    -- needs no reference to be true.
    out.castAt, out.castID = p.castAt, p.castID
    out.mechAt, out.mechName = p.mechAt, p.mechName
    out.bossAt, out.bossName = p.bossAt, p.bossName
    out.diedAt = p.diedAt
    -- what the lead's basis line and rule 1.4 read (1.10.3)
    out.difficultyID = tonumber(p.difficultyID)
    do
        local refKey = type(prof.difficulty) == "string" and prof.difficulty:lower() or nil
        out.refDifficultyID = refKey and RAID_DIFF_ID[refKey] or nil
        out.refDifficulty = out.refDifficultyID and NS.DifficultyName(out.refDifficultyID) or nil
    end

    -- WHAT KILLED YOU IS A BOSS ABILITY TOO.
    --
    -- The timeline's mechanic rows come from boss-mod announcements,
    -- and a mod only announces what it is configured to. On one
    -- encounter that was six "Adds (n)" warnings and nothing else, so
    -- the strip showed a single row of adds while SURVIVAL, one tab
    -- over, knew Shatter and Frost Orb and Unending Tides with their
    -- exact times - from the death records, which the timeline never
    -- received.
    --
    -- Carried through as its own pair. Deliberately NOT merged into
    -- mechName: a warning that fired and a hit that killed you are
    -- different facts, and the timeline colours them differently.
    if type(p.deaths) == "table" then
        local at, nm = {}, {}
        for _, d in ipairs(p.deaths) do
            local when = tonumber(d.t)
            local what = d.cause or d.spellName
            if when and type(what) == "string" and what ~= "" then
                at[#at + 1] = when
                nm[#nm + 1] = what
            end
        end
        if #at > 0 then out.deathAt, out.deathName = at, nm end
    end
    out.label = p.label

    -- ---- scores -------------------------------------------------------
    -- Each is a comparison, not a verdict on skill: opener is how often
    -- you matched positions the parses agreed on, priority is how close
    -- your cast rates sit to their median, uptime is dead GCDs per
    -- minute. Anything we cannot measure is left out of the average
    -- rather than guessed at.
    -- No verdict labels (AE13, 1.10.2): the banded "... alignment" words
    -- that used to ride on each score are gone. A score's value stays
    -- internal (it ranks findings); the cards print the measurement.

    -- how many logs actually carried cast data; every score's confidence
    -- is bounded by this, not by prof.samples (which counts builds)
    out.castSamples = prof.castSamples or prof.openerSamples
    out.scores = {}
    -- A BLENDED REFERENCE CANNOT PRODUCE A VERDICT.
    --
    -- When the data has no bucket for the player's hero tree, the
    -- reference is a mix of both. A Voidweaver measured against a
    -- half-Oracle mix scored "43%" with a red verdict for playing
    -- their tree correctly: Void Blast at 21.1/min against a blended
    -- median of 2.9 is not an execution error, it is two different
    -- rotations averaged together.
    --
    -- Red is reserved in this addon for things that cost you. Spending
    -- it on an artefact of the reference is the exact failure the whole
    -- design exists to avoid, and the banner above the panel explains
    -- the situation without stopping the number from accusing. The
    -- figures stay - they are real, and a reader may still want them -
    -- but the verdict, the colour and the bar do not.
    out.scores.blended = hero and hero.mode ~= "hero" and hero.mode ~= "thin"
        and true or false

    -- X1 (rulings 005 and 007): top players' time in gaps over 2 s.
    out.gapRef = NS.GapReference(prof, p, out.scores.blended, hero)

    -- HOW MUCH OF THE REFERENCE COULD WE NOT IDENTIFY?
    --
    -- Excluding an ability no client API can match is correct. Scoring
    -- what remains as though it were the whole reference is not. A live
    -- pull dropped Void Blast at 21.4/min - the reference's largest
    -- ability - then reported "SPELL MIX 43%" against the remainder,
    -- comparing the player's Smite to the handful the reference cast
    -- outside its Void Blast windows.
    --
    -- Computed here rather than inside the rates block so it applies
    -- even when no rate rows are produced: a comparison with nothing to
    -- show is exactly when a stale verdict does the most damage.
    do
        local _, _, _, _, _, _, cover = NS.ReferenceCasts(prof, counts,
            (p.activeDuration or p.duration or 0) / 60)
        if cover and cover.fraction and cover.fraction > 0.15 then
            out.scores.identityGap = cover.fraction
            out.scores.identityLost = cover.lost
        end
    end

    if out.opener and (p.kind ~= "key") then
        local strong, hit, nearHit = 0, 0, 0
        for _, o in ipairs(out.opener) do
            if not o.weak and not o.identityMismatch then
                strong = strong + 1
                if o.same then hit = hit + 1
                elseif o.near then nearHit = nearHit + 1 end
            end
        end
        if strong > 0 then
            -- a near miss counts half: right ability, wrong slot
            local v = 100 * (hit + nearHit * 0.5) / strong
            out.scores.opener = { value = v,
                -- evidence pair: what the card shows UNDER the number.
                -- "13 of 15" is checkable; "87" is not.
                mine = string.format("%d of %d", hit + nearHit, strong),
                -- No reference figure here. "3 of 3" is the reference
                -- agreeing with itself, which it does by construction -
                -- so the card read "2 of 3" in large type above
                -- "3 of 3 reference - positions matched" and looked like
                -- it was contradicting itself. A baseline that is always
                -- perfect carries no information; the unit says what the
                -- denominator means instead.
                theirs = nil,
                -- plain words (owner, after task 10c): no "parses", no
                -- "positions". Counted over the opening casts where most
                -- top players cast the same ability
                unit = "opening casts matched what most top players cast",
                samples = out.castSamples,
                detail = NS.OpenerDetail(hit, nearHit, strong) }
        end
    end

    if out.rates then
        -- Rate comparison is target-count dependent: multi-dotting five
        -- adds triples every rate without a single wrong decision, and
        -- the old symmetric ratio scored that as a 40% miss - so the
        -- panel said "you cast more of everything, that's fine" directly
        -- above a score that existed only because you cast more.
        -- What "priority" actually means is the SHARE of your casts each
        -- ability gets, which target count does not move. Total-variation
        -- distance between the two mixes.
        local ref, _, _, excl = NS.ReferenceCasts(prof, counts,
            (p.activeDuration or p.duration or 0) / 60)
        local theirTotal = 0
        for _, id in ipairs(NS.KeysInOrder(ref)) do theirTotal = theirTotal + ref[id] end
        local myTotal, n = 0, 0
        for id in pairs(ref) do
            myTotal = myTotal + (counts[id] or 0)
            n = n + 1
        end
        -- Filler they never press belongs in the mix too, or spamming it
        -- is free. Off-GCD noise (racials, trinkets) sits below the
        -- 1/min floor the rest of this file already uses.
        local mins = math.max(0.1, (p.activeDuration or p.duration or 0) / 60)
        local myOther = 0
        for id, cnt in pairs(counts) do
            -- excluded on BOTH sides: counting it here would put the
            -- player's phantom casts into "filler they never press"
            if not ref[id] and not excl[id] and (cnt / mins) >= 1 then
                myOther = myOther + cnt
            end
        end
        myTotal = myTotal + myOther

        if n > 0 and theirTotal > 0 and myTotal > 0 then
            local tvd = myOther / myTotal
            for _, id in ipairs(NS.KeysInOrder(ref)) do
                tvd = tvd + math.abs((counts[id] or 0) / myTotal - ref[id] / theirTotal)
            end
            local v = math.max(0, 100 * (1 - tvd / 2))    -- tvd runs 0..2
            -- S1 (ruling 005): ONE ABILITY, IN ITS OWN UNITS.
            --
            -- The headline was "N%" overlap of the whole cast mix - a
            -- figure combining every ability, which reads as a grade
            -- whatever the card is called. The overlap stays internal
            -- (value/label: it ranks findings, never shown). The card
            -- names the one ability furthest outside top players' range,
            -- the same rows CAST RATES lists, or says nothing stands out.
            local pick = NS.SpellMixPick(out.rates, out.window)   -- D1
            local card = { value = v,
                samples = out.castSamples }
            -- [A 1.10.3 fix2, F4] (screenshot 066985b7) the card printed
            -- "reference 0.5 to 1.0" under a row and a lead reading "8 in
            -- 10: 0.48 to 1.02". The card now takes the row's own cells
            -- (NS.RowCells: NS.FmtRate per minute, "%.1f" uses) and names
            -- who the range is, so one figure reads the same on the tab.
            -- (harness_spellmix "F4")
            if pick and pick.perFight then
                local you, _, lo, hi = NS.RowCells(pick)
                card.mine = you
                card.unit = (pick.name or SpellName(pick.id)) .. "  \194\183  uses this pull"
                card.theirs = (lo == hi) and lo or (lo .. " to " .. hi)
                card.theirsLabel = "8 in 10 top players"
                card.barMine, card.barTheirs = pick.mineUses or 0, pick.theirUses
                card.ability = pick.id
            elseif pick then
                local you, _, lo, hi = NS.RowCells(pick)
                card.mine = you
                card.unit = (pick.name or SpellName(pick.id)) .. "  \194\183  a minute"
                card.theirs = NS.Span(lo, hi)
                card.theirsLabel = "8 in 10 top players"
                card.barMine, card.barTheirs = pick.mine or 0, pick.p50 or pick.theirs
                card.ability = pick.id
            else
                card.mine = ""
                card.unit = "Nothing meaningfully different"
                card.theirs = nil
            end
            card.detail = string.format("cast mix across %d abilities", n)
            out.scores.priority = card
        end
    end

    if (p.duration or 0) > 20 then
        -- Scoring dead GCDs against zero punished you for mechanics the
        -- top parses also dealt with. Their total cast density is in the
        -- data, so compare like with like.
        -- Their total only counts abilities that cleared the consensus
        -- threshold, so comparing it against ALL of your casts (racials,
        -- trinkets, everything) inflated the score. Count the same set.
        -- Fold rank-split ids FIRST, exactly as the priority block does.
        -- Iterating raw prof.cpm keys added p.counts[Canon(id)] once per
        -- raw key, so two ids canonicalising to one ability counted your
        -- casts twice - on both sides of the ratio, so it roughly
        -- cancelled, which is worse than failing loudly.
        -- `mins` was used on the line BELOW its own declaration, so
        -- this call passed a nil global. ReferenceCasts uses the
        -- minutes to compute the player's own rate for its
        -- derived-cast test, and with nil it skipped that test
        -- entirely - meaning the WORKLOAD total was folded with a
        -- weaker filter than the rates block used two hundred lines
        -- above. Silent, because nil is a legal argument there.
        local mins = math.max(0.1, (p.activeDuration or p.duration) / 60)
        local folded, _, _, excl2 = NS.ReferenceCasts(prof, counts, mins)
        local theirTotal, myComparable = 0, 0
        for _, id in ipairs(NS.KeysInOrder(folded)) do
            local rate = folded[id]
            theirTotal = theirTotal + rate
            myComparable = myComparable + (counts[id] or 0) / mins
        end
        local myTotal = myComparable
        local perMin = dead / mins

        -- Mythic+ compares TOTALS, not rates.
        --
        -- A key requires ~100% of enemy forces every run, so the work is
        -- effectively fixed and your total casts over a run is close to
        -- invariant. The clock is not: a fast group finishes in 20
        -- minutes and a slow one in 30, which moves casts-per-minute by
        -- a third without anybody playing differently. Comparing rates
        -- there measures group pace and calls it execution.
        --
        -- Needs the reference run length, which older data does not
        -- carry - fall back to the rate comparison when it is absent.
        local keyTotals = (p.kind == "key") and prof.runSeconds
            and (prof.runSeconds > 60)
        if keyTotals then
            local theirRun = prof.runSeconds / 60
            local mineCasts = myTotal * mins          -- back to a count
            local theirCasts = theirTotal * theirRun
            if theirCasts > 20 then
                local ratio = mineCasts / theirCasts
                local v = math.max(0, math.min(100, 100 * math.min(1, ratio)))
                out.scores.uptime = { value = v,
                    mine = string.format("%.0f", mineCasts),
                    theirs = string.format("%.0f", theirCasts),
                    unit = "comparable casts over the run",
                    extra = string.format("your run %s, theirs %s",
                        SecondsToClock and SecondsToClock(p.activeDuration
                            or p.duration) or "?",
                        SecondsToClock and SecondsToClock(prof.runSeconds) or "?"),
                    samples = out.castSamples,
                    detail = string.format("%.0f vs %.0f casts over the run",
                        mineCasts, theirCasts) }
            end
        elseif theirTotal > 5 then
            local ratio = myTotal / theirTotal
            -- No weighted blend of density and gaps (AE10, 1.10.2): fixed
            -- weights and a fixed cost per gap are a score with no
            -- reference behind the gap part. Internal only, never drawn.
            local v = math.max(0, math.min(100, 100 * math.min(1, ratio)))
            out.scores.uptime = { value = v,
                mine = string.format("%.1f", myTotal),
                theirs = string.format("%.1f", theirTotal),
                unit = "comparable casts/min",
                -- the minutes it is counted over: Casting's "Cast volume"
                -- fold tests one whole cast with them (follow-up 1)
                mins = mins,
                extra = string.format("%.1f gaps over 2s per min", perMin),
                samples = out.castSamples,
                detail = string.format("%.0f vs %.0f casts/min  ·  %.1f gaps over 2s per min",
                    myTotal, theirTotal, perMin) }
        else
            local v = math.max(0, math.min(100, 100 - perMin * 9))
            out.scores.uptime = { value = v,
                mine = string.format("%.1f", perMin),
                unit = "gaps over 2s per min",
                samples = out.castSamples,
                detail = string.format("%.1f gaps over 2s per minute", perMin) }
        end
    end

    -- ---- healers: overheal instead of downtime -------------------
    -- A healer holding a GCD to react to incoming damage is playing
    -- correctly, so "gaps over 2s" is a false negative for them. What
    -- IS comparable is how much of their healing landed on nobody.
    local isHealer = (p.role == "HEALER")
        or (NS.IsHealer and p.role == nil and NS.IsHealer())
    if isHealer then
        out.scores.uptime = nil     -- never score a healer on silence
        local h = p.heal
        -- WITHDRAWN WHEN OVERHEAL CANNOT BE MEASURED.
        --
        -- On 12.x the client exposes healing done but not overhealing,
        -- and the combat log route addons used to compute it is gone.
        -- With over = 0 the formula below would report 0% overheal
        -- against a reference of 34% and score it as a triumph. A
        -- flattering number we cannot substantiate is worse than no
        -- number, so the card is dropped and the tab says why.
        if h and h.overUnavailable then
            out.scores.overheal = nil
            out.overhealUnavailable = true
            -- Healing done is real and measured, so it is offered in
            -- place of the score rather than leaving the space empty.
            out.healingDone = h.total
            out.healingPerSec = p.dm and p.dm.healingPerSec or nil
        elseif h and (h.total + h.over) > 0 then
            local mine = h.over / (h.total + h.over)
            local ref = prof.overheal and prof.overheal.pct
            local v
            if ref and ref > 0 then
                -- scored against the reference, not against zero: some
                -- overheal is unavoidable and spec-dependent (HoTs and
                -- Atonement overheal by design).
                --
                -- The band was max(0.20, ref) * 2, which at a 34%
                -- reference is 68 POINTS WIDE. A player at 40% - six
                -- points worse than the parses - scored 91 and the card
                -- said it was close, in green. You had to reach 58%
                -- overheal before it stopped saying that. A band that
                -- wide cannot discriminate, and a green card on a
                -- worse-than-reference number is the addon telling the
                -- reader the opposite of what the data says.
                --
                -- Half the reference, floored at 10 points, still
                -- tolerates spec-inherent overheal without swallowing a
                -- real regression:
                -- ref 34%: band 17pts. 34% = 100, 40% = 65, 51% = 0.
                -- ref 10%: band 10pts (the floor). 10% = 100, 20% = 0.
                v = math.max(0, math.min(100,
                    100 * (1 - (mine - ref) / math.max(0.10, ref * 0.5))))
            else
                -- no reference available: a plain scale, clearly labelled
                v = math.max(0, math.min(100, 100 * (1 - (mine - 0.25) / 0.45)))
            end
            -- Internal only (it ranks findings; the tab draws the figure in
            -- the player's own colour, never green/amber/red).
            local label
            local kind = (v >= 70 and "good") or (v >= 55 and "warn") or "bad"
            -- No reference overheal (Season-1 data): a plain scale, and
            -- no word implying a comparison that isn't happening.
            if not ref then
                label = (v >= 70 and "Low waste")
                    or (v >= 40 and "Moderate waste") or "High waste"
            elseif mine <= ref then
                -- DIRECTION HAS TO SURVIVE INTO THE LABEL.
                --
                -- Below the reference is strictly less waste and above it
                -- strictly more; a symmetric word would erase exactly the
                -- half of the meaning that a reader needs.
                label, kind = "At or below reference", "good"
            else
                label = (v >= 85 and "Close to reference")
                    or (v >= 70 and "Slightly above reference")
                    or (v >= 55 and "Above reference")
                    or "Well above reference"
                -- never green while wasting more than the parses do
                if kind == "good" and v < 85 then kind = "warn" end
            end
            out.scores.overheal = { value = v, label = label, kind = kind,
                pct = mine, refPct = ref,
                mine = string.format("%.0f%%", mine * 100),
                theirs = ref and string.format("%.0f%%", ref * 100) or nil,
                unit = "of healing overhealed",
                samples = prof.overheal and prof.overheal.samples,
                -- The headline now carries the percentage, so the
                -- detail must say something else. Both of these
                -- restated it - "36%" above "36% of your healing landed
                -- on full health" - which is the same duplication the
                -- other cards had, and the healer card is the one where
                -- the extra line could carry real meaning instead.
                detail = ref
                    and "healing that landed on full health"
                    or "healing that landed on full health"
                        .. " - no reference overheal in this data" }
            -- where it is being wasted, so the number is actionable
            local worst, worstId = nil, nil
            for id, pair in pairs(h.byId) do
                local d = pair[1] + pair[2]
                if d > (h.total + h.over) * 0.08 then
                    local frac = pair[2] / d
                    if not worst or frac > worst then worst, worstId = frac, id end
                end
            end
            if worstId then
                out.scores.overheal.worst = {
                    id = worstId, pct = worst,
                    refPct = prof.overheal and prof.overheal.byId
                        and tonumber(prof.overheal.byId[tostring(worstId)]),
                }
            end
        end
    end

    -- ---- tanks: mitigation and self-healing ----------------------
    -- A tank's job is not measured by cast density. What the reference
    -- can compare is whether the mitigation was up and whether the
    -- damage that got through was healed back. Cast mix stays as
    -- secondary evidence; the opener is dropped, because a tank's first
    -- seconds are dictated by what the group pulled.
    local isTank = (p.role == "TANK")
    if isTank and prof.tank then
        local t = prof.tank
        out.tankRef = { samples = t.samples, seconds = t.seconds,
                        dtps = t.dtps }
        out.scores.opener = nil

        -- WITHDRAWN WHEN UPTIME CAN'T BE WORKED OUT, on the same
        -- principle as the healer's overheal card. Uptime comes from the
        -- presses and each button's active time (NS.TankUptime, Dec 26);
        -- a build without the active times and a tank who never pressed
        -- anything are different facts, and scoring the first as 0%
        -- against a reference of 71% would be the addon inventing a
        -- failure.
        local mine, upSecs = nil, nil
        local upWhy
        if NS.TankUptime then mine, upSecs = NS.TankUptime(p, prof) end
        if not mine then upWhy = upSecs; upSecs = nil end
        if type(t.mitigation) == "table" and next(t.mitigation) then
            -- Scored on the button FURTHEST behind its reference,
            -- not the mean. A tank keeping one mitigation perfectly
            -- and never pressing the other averages to "fine", and
            -- the button they are not pressing is the finding.
            --
            -- BOTH SIDES COUNTED THE SAME WAY (task 12d follow-up 1):
            -- top tanks' figure is their uptime counted from their own
            -- presses with the same active time and refresh rule
            -- (tools/tankup.py, ref.counted), shipped only on a button
            -- where that count agrees with their logs' real buff bars.
            -- A button without it isn't judged.
            local worstV, rows = nil, {}
            for bid, ref in pairs(mine and t.mitigation or {}) do
                local rp = NS.TankUptimeRef and NS.TankUptimeRef(ref, p)
                local mp = tonumber(mine[tostring(bid)])
                if rp and rp > 0 and mp then
                    local v = math.max(0, math.min(100,
                        100 * math.min(1, mp / rp)))
                    rows[#rows + 1] = { id = tonumber(bid), mine = mp,
                        ref = rp, value = v,
                        samples = ref and (ref.countedSamples or ref.samples) }
                    if not worstV or v < worstV then worstV = v end
                end
            end
            if mine and not worstV then
                upWhy = "top tanks' uptime isn't judged for these buttons"
            end
            if not worstV then
                out.mitigationUnavailable = true
                out.mitigationWhy = upWhy

                -- CAST RATE INSTEAD, because it is measured on both
                -- sides and uptime is not.
                --
                -- On 12.x an aura is secret PER AURA, not per call:
                -- Mark of the Wild reads fine in combat, Ironfur does
                -- not, and the by-id lookup returns nil for a secret
                -- one rather than refusing. So mitigation uptime cannot
                -- be measured in combat at all, while the number of
                -- times the button was pressed is exact - the addon
                -- counts the player's casts and the reference carries
                -- the field's rate for the same id.
                --
                -- Weaker evidence, and it says so: pressing Ironfur as
                -- often as the field does not prove it was spaced well.
                -- It does catch the case that matters most, which is a
                -- tank barely pressing it at all - 3.5/min against a
                -- field's 23.6 is not a spacing problem.
                local mins = math.max(0.1,
                    (p.activeDuration or p.duration or 0) / 60)
                local rrows, worst = {}, nil
                for bid in pairs(t.buttons or t.mitigation or {}) do
                    local id = tonumber(bid)
                    local ref = id and (tonumber(prof.cpm
                        and prof.cpm[tostring(id)]) or 0)
                    if id and ref and ref > 0 then
                        local myRate = (counts[id] or 0) / mins
                        local v = math.max(0, math.min(100,
                            100 * math.min(1, myRate / ref)))
                        rrows[#rrows + 1] = { id = id, mine = myRate,
                                              ref = ref, value = v }
                        if not worst or v < worst then worst = v end
                    end
                end
                if worst then
                    table.sort(rrows,
                        function(a, b) return a.value < b.value end)
                    local w = rrows[1]
                    out.scores.mitigationRate = {
                        value = worst,
                        mine = string.format("%.1f", w.mine),
                        theirs = string.format("%.1f", w.ref),
                        unit = "casts/min on your least-used mitigation",
                        samples = t.samples,
                        buttons = rrows,
                        insteadOfUptime = true,
                        detail = string.format(
                            "%.1f vs %.1f casts/min  -  uptime could not be"
                            .. " measured, so this counts presses instead",
                            w.mine, w.ref),
                    }
                end
            else
                if worstV then
                    table.sort(rows, function(a, b) return a.value < b.value end)
                    local w = rows[1]
                    out.scores.mitigation = {
                        value = worstV,
                        mine = string.format("%.0f%%", w.mine * 100),
                        theirs = string.format("%.0f%%", w.ref * 100),
                        unit = "uptime on your weakest mitigation",
                        samples = w.samples,
                        buttons = rows,
                        extra = string.format("from your presses over %.0fs",
                            upSecs or 0),
                        detail = string.format(
                            "%.0f%% vs %.0f%% uptime  ·  %d button%s compared",
                            w.mine * 100, w.ref * 100, #rows,
                            (#rows == 1) and "" or "s"),
                    }
                end
            end
        end

        -- Self-healing as a fraction of damage taken. Both numbers come
        -- from C_DamageMeter and both are the player's own, so the
        -- denominator matches the numerator - the mismatch that made the
        -- generator's first version of this wrong.
        --
        -- BLIND SPOT, STATED: the client reports healing DONE, not
        -- healing done to yourself. For most tank specs those are nearly
        -- the same, but a Prot Paladin's Word of Glory on someone else
        -- counts here and did not count in the reference, which was
        -- target-filtered. The number is therefore an upper bound.
        local sh = t.selfHealing and tonumber(t.selfHealing.pct)
        local dm = p.dm
        if sh and sh > 0 and dm and (dm.taken or 0) > 0 and dm.healing then
            local mineRatio = dm.healing / dm.taken
            local v = math.max(0, math.min(100,
                100 * math.min(1, mineRatio / sh)))
            out.scores.selfHealing = {
                value = v,
                mine = string.format("%.0f%%", mineRatio * 100),
                theirs = string.format("%.0f%%", sh * 100),
                unit = "self-healing as a share of damage taken",
                samples = t.selfHealing.samples,
                upperBound = true,
                detail = string.format(
                    "%.0f%% vs %.0f%% of damage taken healed back",
                    mineRatio * 100, sh * 100),
            }
        end

        -- Damage taken is CONTEXT, never a score. A tank taking more
        -- than the reference may be holding a bigger pull, standing in
        -- the right place for their group, or tanking a different boss
        -- phase. The number is worth showing and not worth judging.
        if dm and dm.takenPerSec and t.dtps then
            out.tankContext = {
                dtps = dm.takenPerSec, refDtps = t.dtps,
                avoidable = dm.avoidable,
            }
        end
    end

    -- BELOW MAX LEVEL, THE REFERENCE IS NOT A COMPARISON.
    --
    -- Every rate, every uptime and every damage figure in this data
    -- comes from max-level raid and keystone parses. A character ten
    -- levels below that produces true measurements and false
    -- comparisons - 3.5 casts a minute against 23.6 is a fact about
    -- levelling, not about play - and scoring them tells a player they
    -- are failing at something they are not doing yet.
    --
    -- The findings are withdrawn with a reason rather than the panel
    -- left empty, the same way mitigation uptime is when the client
    -- refuses it. What Changed still works: both sides of that are the
    -- player's own pulls, and it is valid at any level.
    -- Guarded on its own line. `local a, b, c = NS.F and NS.F()` looks
    -- like a safe call and is not: the `and` truncates it to ONE
    -- return, so b and c are always nil. harness_truncation exists
    -- because that shipped once already, and it caught this within a
    -- minute of it being written.
    local atMax, myLvl, cap
    if NS.AtMaxLevel then atMax, myLvl, cap = NS.AtMaxLevel() end
    if atMax == false then
        out.scores = {}
        -- AND NO FINDINGS (2026-09-28). Only the scores were cleared:
        -- a level-30 Monk was still told "Blackout Kick below nine in
        -- ten of them" against max-level parses. Every rate stays on
        -- screen (ratesAll) for its shape; none is advice.
        out.rates = {}
        out.belowMaxLevel = { level = myLvl, cap = cap }
        out.notComparable = string.format(
            "level %s against a reference of level %s parses",
            tostring(myLvl or "?"), tostring(cap or "?"))
    end

    -- No composite score. The three components are not commensurable:
    -- opener is positional agreement, priority is distributional
    -- similarity, uptime is a derived density measure, overheal is
    -- distance from a reference rate. Averaging them produces an implied
    -- quantity ("86% as good as the reference") that nothing in the data
    -- supports, and a weighting we would only ever be able to defend as
    -- taste. The three cards stand on their own, and the findings list
    -- is what tells a player where to look first.
    out.overall = nil

    return out
end

function NS.CompareRotation()
    -- Chat is a presentation of the same structured result the window uses.
    -- It must never select a different reference population or reimplement
    -- canonicalization, because that created UI/chat disagreements before.
    local out, err = NS.RotationDiff()
    if not out then
        for line in tostring(err or "Rotation comparison unavailable."):gmatch("[^@]+") do
            NS.Print(line)
        end
        return
    end

    local p = HindsightCharDB and HindsightCharDB.lastPull
    local hero = out.hero and out.hero.name
    local samples = out.castSamples or out.samples or "?"
    NS.Print(string.format("=== execution vs reference (%s) ===", tostring(out.key)))
    if hero then
        print(string.format("  %s · %s cast logs", tostring(hero), tostring(samples)))
    else
        print(string.format("  %s cast logs", tostring(samples)))
    end
    if p then
        print(string.format("  your pull: %s, %s in %.0fs",
            tostring(p.label), NS.Plural(p.events, "cast"), p.duration or 0))
    end

    if out.identityMismatches and #out.identityMismatches > 0 then
        print(string.format(
            "  |cffffc857spell identity: %d replacement %s could not be reconciled and %s excluded from scoring|r",
            #out.identityMismatches,
            #out.identityMismatches == 1 and "pair" or "pairs",
            #out.identityMismatches == 1 and "was" or "were"))
        for _, row in ipairs(out.identityMismatches) do
            print(string.format("    %s (reference) vs %s (your pull)",
                tostring(row.referenceName), tostring(row.observedName)))
        end
    end

    if out.opener and (not p or p.kind ~= "key") then
        print(string.format("  |cffffcc00opener|r · %d positions shown",
            math.min(OPENER_SHOW, #out.opener)))
        for i = 1, math.min(OPENER_SHOW, #out.opener) do
            local o = out.opener[i]
            local colour
            local state
            if o.identityMismatch then
                colour, state = "|cffb3b8c5", "identity mismatch"
            elseif o.same then
                colour, state = "|cff3ddc84", "same"
            elseif o.weak then
                colour, state = "|cff7e8697", "top players split"
            else
                colour, state = "|cffff4d6d", "diverged"
            end
            print(string.format("    %2d. %-22s %s%-16s|r%s",
                i, tostring(o.theirName or "(varies)"), colour, state,
                (o.agree and out.castSamples and out.castSamples > 1)
                    and string.format(" |cff7e8697%d/%d agree|r", o.agree, out.castSamples) or ""))
        end
        if out.openerVariesAfter then
            print(string.format(
                "    |cffb3b8c5top players begin to diverge after position %d|r",
                out.openerVariesAfter))
        end
    end

    if out.rates and #out.rates > 0 then
        print("  |cffffcc00meaningful cast-rate differences|r")
        for i = 1, math.min(6, #out.rates) do
            local r = out.rates[i]
            local colour = (r.delta < -1 and "|cffff4d6d")
                or (r.delta > 1 and "|cff58a6ff") or "|cffb3b8c5"
            print(string.format("    %-24s %s%5.1f|r vs %5.1f  %s%+.1f|r",
                tostring(r.name or SpellName(r.id)), colour, r.mine or 0,
                r.theirs or 0, colour, r.delta or 0))
        end
    else
        print("  |cff3ddc84cast rates: nothing meaningfully different|r")
    end

    if out.follows and #out.follows > 0 then
        print("  |cffffcc00follow-ups with a meaningful gap|r")
        for i = 1, math.min(5, #out.follows) do
            local r = out.follows[i]
            print(string.format(
                "    after %-18s they cast %-18s |cffff4d6d%d%%|r vs your |cffb3b8c5%d%%|r",
                tostring(r.aName), tostring(r.bName), r.theirs or 0, r.mine or 0))
        end
    else
        print("  |cff3ddc84follow-ups: no meaningful habit difference|r")
    end

    print(string.format("  |cffffcc00casting pattern|r · median gap %.2fs · %d gaps over %.1fs",
        out.median or 0, out.dead or 0, DEAD_GCD))
end


-- ============================================================
-- [A 1.10.3] ONE SOURCE FOR EXECUTION'S STATE, GROUPS AND LEAD
-- (ruling 2026-11-15, sections 1.3 to 1.5, 2 and 3).
--
-- The tab's group headers, its lead card and the Overview's Execution
-- line all read NS.ExecutionSummaryOf. In 1.10.2 three rules disagreed:
-- the tab grouped by the 8-in-10 band, the evidence card took the first
-- `deviation`, and the Overview counted NS.RateShort findings, so it
-- read "nothing to review" beside 7 rows below and 4 above.
-- (harness_shortwindow, harness_execlead, harness_execlayout)
-- ============================================================
NS.LEAD_MIN_LOGS = 10

-- A rate as every row and the lead print it.
-- [A 1.10.4] 14.6: ONE FORMAT PER UNIT. Per-minute figures are always two
-- decimals, never trimmed ("0.00", "1.80", "12.80"): "you 0.0" beside
-- "typical 0.71" and "you 9.29" beside "typical 12.8" printed one figure
-- two ways on one row. Per-use rows keep "%d" and "%.1f" (NS.RowCells).
-- (harness_execwording "14.6")
-- UPDATED (owner, Dec 22): one decimal at most on every screen, "2.9",
-- "4.0 to 4.9"; still one format per unit, never trimmed
function NS.FmtRate(v)
    v = tonumber(v) or 0
    -- half up, as a reader rounds: 0.25 reads 0.3
    return string.format("%.1f", math.floor(v * 10 + 0.5 + 1e-9) / 10)
end

-- A row's four printed cells: you, typical, and the two ends of the band.
-- A cooldown row (rule 2) reads in uses over this pull's counted window.
function NS.RowCells(r)
    if r.perFight then
        return tostring(r.mineUses or 0), string.format("%.1f", r.theirUses or 0),
            string.format("%.1f", r.loUses or 0), string.format("%.1f", r.hiUses or 0)
    end
    return NS.FmtRate(r.mine), NS.FmtRate(r.theirs),
        r.p10 and NS.FmtRate(r.p10) or nil, r.p90 and NS.FmtRate(r.p90) or nil
end

local IDK = "Casting isn't compared on this pull"
-- a key is a run, never a pull (owner, after task 10c)
local function OnThis(rot, s)
    if type(rot) == "table" and rot.kind == "key" then return (s:gsub("this pull", "this run")) end
    return s
end
NS.ExecutionOnThis = OnThis

-- THE LOUD CAVEATS THAT WITHDRAW THE COMPARISON, one line each, in the
-- order the tab draws them. The tab draws each above everything, and an
-- E8 card quotes the first, word for word (simulation L2). No lead word
-- may appear in them ("because", "often", "so you": ruling 1.3).
function NS.ExecutionCaveats(rot)
    local out = {}
    if type(rot) ~= "table" then return out end
    local sc = rot.scores or {}
    if rot.warnEncounter then out[#out + 1] = tostring(rot.warnEncounter) end
    if rot.belowMaxLevel then
        local b = type(rot.belowMaxLevel) == "table" and rot.belowMaxLevel or {}
        out[#out + 1] = string.format("You are level %s and top players' logs are from level %s."
            .. " Your casts below are shown for their shape, not compared: the difference would be"
            .. " about levelling, not about play. Comparisons start at level %s.",
            tostring(b.level or "?"), tostring(b.cap or "?"), tostring(b.cap or "?"))
    end
    if sc.identityGap then
        out[#out + 1] = string.format("%.0f%% of the reference's casts are abilities this client cannot"
            .. " match to anything you cast, such as a spell that replaces another while an effect is"
            .. " active. Comparing against what is left would report a difference that is not there.",
            sc.identityGap * 100)
    end
    if sc.blended then
        out[#out + 1] = "A blend of two rotations is not a target anyone plays, so these are"
            .. " measurements rather than comparisons."
    end
    return out
end
function NS.ExecutionCaveat(rot) return NS.ExecutionCaveats(rot)[1] end

-- compared / notCompared / noPull, and for notCompared the template
-- (E6 to E9) and the reason alone. The short window comes first: it is
-- the one reason that holds whatever the reference is.
function NS.ExecutionState(rot)
    if type(rot) ~= "table" then return "noPull" end
    if rot.shortWindow or rot.warnShort then
        local why = type(rot.warnShort) == "string" and rot.warnShort
            or "Top players' figures come from whole kills."
        return "notCompared", (rot.windowKind == "death") and "E6" or "E7", why
    end
    -- E8: the tab draws this line as a loud caveat, and the card quotes
    -- it unchanged (ruling 1.3); one function makes both
    local cav = NS.ExecutionCaveat(rot)
    if cav then return "notCompared", "E8", cav end
    local n = tonumber(rot.castSamples) or 0
    if n < NS.LEAD_MIN_LOGS then
        return "notCompared", "E9", string.format("Too few logs to say (%d).", n)
    end
    return "compared"
end

-- THE GROUPS THE TAB DRAWS. First match wins:
--   notMatched  no entry on the other side under this id
--   fight       situational (interrupts, taunts, movement) or contextual
--               (the generator marks its rate as swinging from boss to
--               boss): the fight decides
--   noRange     fewer than 5 top players cast it: no band to draw
--   variable    top players' own spread is as wide as their typical
--               figure: no side is called
--   below/above at least one whole cast or use past the 8-in-10 band
--               (NS.WholeCastSide)
--   inside      everything else, per minute and per use alike, including
--               a row within one cast or use of it
-- On a pull that is not compared every row is in `own`: the player's
-- figure and count, and no band (ruling section 3, rule 2).
-- [A 1.10.4] 14.1 (BLOCKER): a row's KIND decides its group first, the
-- whole-cast test then decides below, inside or above, and it alone
-- decides "outside". Only `typical` and `deviation` rows reach it.
-- 14.3: the cooldowns group is retired; uses rows inside go to `inside`,
-- after the per-minute rows. (harness_execution "14.1 owner 11-20",
-- harness_folds "14.3")
--   timeline    a spell with its own row on the cooldown timeline
--               (prof.cdRows): judged there, so in no cast-rate list, on a
--               pull compared or not (the Deep dive cleanup, addition A)
local GROUP_ORDER = { "below", "above", "inside", "fight", "variable", "notMatched", "noRange", "countUnknown", "own",
    "timeline" }
NS.EXEC_GROUP_ORDER = GROUP_ORDER

-- [A 1.10.3 fix2, D1] ONE MEANING FOR "OUTSIDE THEIR RANGE" (judge-plan
-- section 13). In 1.10.2/1.10.3 a per-minute row was below or above when
-- its rate was past the band at all (r.band), so Dream Breath 2.77 against
-- 2.58 to 2.75 over 7:12, a fifth of a cast over, was gold under "Above
-- their range", while a cooldown needed a whole use. One rule now, the
-- one the lead (1.4 condition 4) and the cooldowns already use: a row is
-- below or above only when it is at least one whole cast or use past the
-- band over the counted window.
--   per minute, below: (n + 1) / T < lo; above: (n - 1) / T > hi,
--   with n = casts and T = the counted window in minutes;
--   per use: as before (r.band, set from a whole use in RotationDiff).
-- `window` is the counted window in seconds (rot.window). Without one
-- there is no T to test with, and the row's own band is all there is.
-- (harness_execution "D1")
function NS.WholeCastSide(r, window)
    if r.perFight then
        return (r.band == "below" or r.band == "above") and r.band or "inside"
    end
    local T = (tonumber(window) or 0) / 60
    if T <= 0 then
        return (r.band == "below" or r.band == "above") and r.band or "inside"
    end
    local n = math.floor((tonumber(r.mine) or 0) * T + 0.5)
    if r.p10 and (n + 1) / T < r.p10 then return "below" end
    if r.p90 and (n - 1) / T > r.p90 then return "above" end
    return "inside"
end

function NS.ExecutionGroupOf(r, compared, window)
    if r.timeline then return "timeline" end
    if not compared then return "own" end
    if r.countUnknown then return "countUnknown" end
    if r.identity or (r.noRef and not r.refRare) then return "notMatched" end
    if r.kind == "situational" or r.kind == "contextual" then return "fight" end
    if not (r.p10 and r.p90 and r.n) then return "noRange" end
    if r.kind == "variable" then return "variable" end
    local side = NS.WholeCastSide(r, window)
    if side ~= "inside" then return side end
    return "inside"
end
-- One list into the groups, in the list's own order; the inside group
-- holds its per-minute rows first, then its uses rows (14.3). The tab's
-- GroupRateRows and NS.ExecutionGroups both read this.
function NS.ExecutionGroupList(list, compared, window)
    local g = {}
    for _, k in ipairs(GROUP_ORDER) do g[k] = {} end
    local uses = {}
    for _, r in ipairs(list or {}) do
        local key = NS.ExecutionGroupOf(r, compared, window)
        local t = (key == "inside" and r.perFight) and uses or g[key]
        t[#t + 1] = r
    end
    for _, r in ipairs(uses) do g.inside[#g.inside + 1] = r end
    return g
end
function NS.ExecutionGroups(rot, compared)
    if type(rot) ~= "table" then return NS.ExecutionGroupList({}, false) end
    if compared == nil then compared = NS.ExecutionState(rot) == "compared" end
    local list = (rot.ratesAll and #rot.ratesAll > 0) and rot.ratesAll or rot.rates or {}
    return NS.ExecutionGroupList(list, compared, rot.window)
end

-- MAY THIS ROW LEAD? (ruling 1.4). Returns true, or false and which
-- condition failed. `window` in seconds.
--   1  a `deviation`: outside the band, past the threshold, and not
--      situational, fight-determined, variable or unmatched
--   2  the comparison stands (the caller checks state; here: the pull's
--      difficulty is the reference's, on a boss pull)
--   3  the counted window is 180 s or more
--   4  one cast would not change the answer: arithmetic on the pull, not
--      a threshold. Below: (n + 1) / T is still under the band. Above:
--      (n - 1) / T is still over it.
function NS.RowMayLead(r, rot)
    if r.kind ~= "deviation" or r.identity or r.noRef then return false, 1 end
    if not (r.p10 and r.p90) or (r.band ~= "below" and r.band ~= "above") then return false, 1 end
    if (rot.kind or "boss") ~= "key" then
        -- the same difficulty, or Mythic's with the benchmark on (task 14)
        if not (rot.difficultyID and rot.refDifficultyID and NS.DiffMatches(rot.difficultyID, rot.refDifficultyID)) then
            return false, 2
        end
    end
    if (tonumber(rot.castSamples) or 0) < NS.LEAD_MIN_LOGS then return false, 2 end
    local window = tonumber(rot.window) or 0
    if (rot.kind or "boss") ~= "key" and window < NS.SHORT_WINDOW then return false, 3 end
    local T = window / 60
    if T <= 0 then return false, 3 end
    local n = r.perFight and (r.mineUses or 0) or math.floor((r.mine or 0) * T + 0.5)
    if r.band == "below" then
        if not ((n + 1) / T < r.p10) then return false, 4 end
    else
        if not ((n - 1) / T > r.p90) then return false, 4 end
    end
    return true
end

local function BasisLine(rot)
    local n = tonumber(rot.castSamples) or 0
    local head
    if rot.windowKind == "death" then
        head = "Counted until you died at " .. NS.Clock(rot.window)
    elseif (rot.kind or "boss") == "key" then
        head = "Counted over the whole run, " .. NS.Clock(rot.window)
    else
        head = "Counted over the whole pull, " .. NS.Clock(rot.window)
    end
    local tail = string.format("compared with %d top players' cast logs", n)
    if (rot.kind or "boss") ~= "key" and rot.refDifficulty then
        tail = tail .. " on " .. rot.refDifficulty .. " kills"
    end
    return head .. " \194\183 " .. tail
end

-- THE CLOSED SET (ruling 1.3), word for word. Nothing else may be the
-- lead's sentence: no advice, cause, verdict or frequency word.
-- How a row names its ability: two rows that share a name are told apart
-- by id ("Stasis · id 370537"), on the row and in a lead that quotes it.
function NS.RowLabel(r, shared)
    local name = tostring(r.name or "?")
    if shared and r.id then return name .. " \194\183 id " .. tostring(r.id) end
    return name
end
local function LeadSentence(r, rot, shared)
    local you, _, lo, hi = NS.RowCells(r)
    local name = NS.RowLabel(r, shared)
    if r.perFight then
        local n = r.mineUses or 0
        local used = (n == 0) and "you didn't use it"
            or (n == 1) and "you used it once"
            or string.format("you used it %d times", n)
        return "E3", string.format("%s: %s in the %s counted. Over that long, 8 in 10 top players"
            .. " use it %s to %s times.", name, used, NS.Clock(rot.window), lo, hi)
    end
    if (r.mine or 0) > 0 then
        return "E1", string.format("%s: you cast it %s times a minute. 8 in 10 top players cast it"
            .. " %s to %s times.", name, you, lo, hi)
    end
    return "E2", string.format("%s: you didn't cast it. 8 in 10 top players cast it %s to %s"
        .. " times a minute.", name, lo, hi)
end

function NS.ExecutionSummaryOf(rot, why)
    local state, tpl, reason = NS.ExecutionState(rot)
    if state == "noPull" then
        return { state = "noPull", why = why, below = 0, above = 0, inside = 0, compared = 0 }
    end
    local out = { state = state, window = rot.window, windowKind = rot.windowKind,
                  below = 0, above = 0, inside = 0, compared = 0 }
    if state == "notCompared" then
        out.why = reason
        out.lead = { template = tpl, text = (tpl == "E9") and reason or OnThis(rot, IDK),
            basis = (tpl ~= "E9") and reason or nil }
        return out
    end
    local g = NS.ExecutionGroups(rot)
    out.groups = g
    out.below, out.above, out.inside = #g.below, #g.above, #g.inside
    -- 14.1/14.3: one "inside", so b + c + i = compared = E4's {n}
    out.compared = #g.below + #g.above + #g.inside
    out.basis = BasisLine(rot)
    -- below rows before above rows, then the tab's drawn order (the
    -- list's own, which breaks ties by spell id)
    -- Two rows under one name may be one button under two ids (Stasis
    -- 370537 and 370564 on the owner's pulls): "you didn't cast it" beside
    -- a row of the same name that holds the casts would be false, so that
    -- row does not lead; both keep their rows.
    local names = {}
    for _, key in ipairs(GROUP_ORDER) do
        for _, r in ipairs(g[key]) do
            if r.name then names[r.name] = (names[r.name] or 0) + 1 end
        end
    end
    local pick
    for _, key in ipairs({ "below", "above" }) do
        for _, r in ipairs(g[key]) do
            -- E2 ("you didn't cast it") is withheld beside a same-named row:
            -- the casts may be under the other id. A row with casts leads by
            -- 1.4 alone (the ruling has no same-name condition).
            -- [A 1.10.4] 14.15 (12.2b): one rule for "you didn't": a per-use
            -- row at 0 uses (E3 "you didn't use it") is withheld the same way.
            local didnt = (r.perFight and (r.mineUses or 0) == 0)
                or (not r.perFight and (r.mine or 0) <= 0)
            local e2Twin = (names[r.name or ""] or 0) > 1 and didnt
            if not pick and not e2Twin and NS.RowMayLead(r, rot) then pick = r end
        end
    end
    if pick then
        local t, text = LeadSentence(pick, rot, (names[pick.name or ""] or 0) > 1)
        out.lead = { template = t, text = text, basis = out.basis, rowId = pick.id, row = pick }
    elseif out.below + out.above > 0 then
        -- [R1 1.10.3, ruling 12.2(a)] E5 gives no reason; a difficulty that
        -- differs (E10) or wasn't saved (E11) says "I don't know" and why.
        local onBoss = (rot.kind or "boss") ~= "key"
        local refName = rot.refDifficultyID and rot.refDifficulty
        if onBoss and refName and rot.difficultyID and not NS.DiffMatches(rot.difficultyID, rot.refDifficultyID) then
            out.lead = { template = "E10", basis = out.basis, text = string.format(
                "I don't know which of these to single out: this pull was %s, and top players'"
                .. " figures come from %s kills. %d below their range, %d above.",
                NS.DifficultyName(rot.difficultyID), refName, out.below, out.above) }
        elseif onBoss and refName and not rot.difficultyID then
            out.lead = { template = "E11", basis = out.basis, text = string.format(
                "I don't know which of these to single out: this pull's difficulty wasn't saved,"
                .. " and top players' figures come from %s kills. %d below their range, %d above.",
                refName, out.below, out.above) }
        else
            out.lead = { template = "E5", basis = out.basis, text = OnThis(rot, string.format(
                "%d below top players' range, %d above. I'm not singling one out on this pull.",
                out.below, out.above)) }
        end
    elseif out.compared > 0 then
        out.lead = { template = "E4", basis = out.basis, text = OnThis(rot, string.format(
            "Nothing is outside top players' range on this pull. All %d compared abilities"
            .. " are inside it.", out.compared)) }
    else
        -- [A 1.10.4] 14.1 E12: compared, at least 10 cast logs (the state
        -- says so), and no row in below, above or inside: no ability on
        -- this pull can be compared. "Too few logs to say (20)" with 20
        -- logs in hand was false. Not compared, so every row is the
        -- player's own (ruling section 3, rule 2).
        out.state = "notCompared"
        out.why = "None of its abilities has a top players' range."
        out.lead = { template = "E12", text = OnThis(rot, IDK), basis = out.why }
        out.basis = nil
        out.groups = NS.ExecutionGroups(rot, false)
    end
    return out
end


-- ============================================================
-- WHEN YOU PRESS YOUR COOLDOWNS (release 2.0, task 12)
-- ============================================================
--
-- The build saves, per spec and boss, the windows where 9 in 10 top
-- players press a cooldown (tools/cdwindows.py; LATER.md section 2,
-- part 8): prof.cdWindows = { { spell id, start, end }, ... } in whole
-- seconds, start -1 for "before the pull", and prof.cdWindowsDiff, the
-- difficulty those logs came from. Only the windows that were fair to
-- top players are saved, on every role.
--
--   matched   each window takes at most one press of its spell, the
--             nearest free one (0 inside the window): never counted by
--             use number, so one skipped use doesn't make the rest late
--   late      only 10 s after the window closed; early is never blamed.
--             LATE HAS A LIMIT (owner, Sunday review, item 1): a press
--             more than 20 s after the window closed (the 10 s grace, then
--             10 s of late) is never that window's press, so Zephyr's 3:18
--             is not "late" for a window that closed at 2:10
--   not used  only when the window closed, with those 10 s, before you
--             died or the pull ended (`judged`); a window you died or the
--             pull ended inside the grace of, unpressed, is "not judged"
--   inside    the press sits in the window itself (the picture's green);
--             `after` / `before` the whole seconds outside it, for a press
--             inside the grace or an early one (on time to the coach)
--   drawn     a window that closed before that moment; later ones are
--             left out of the picture
--   before    a press before the pull: the before-pull list (preAt), or a
--             release with no press before it (Stasis's release 370564,
--             set aside as not pressable: its time in filtAt, or in an
--             older pull only its count in filtered)
--
-- The same rules as the build's, so a top player is told what the build
-- measured. Nothing here is saved.
local TIMING_GRACE, TIMING_PRE = 10, -1
local TIMING_LATE = 10     -- seconds of late after the grace; past them, not the window's press
-- a press that can be a window's: never more than the grace and the late past its end
local function TimingCanTake(b, t) return t <= b + TIMING_GRACE + TIMING_LATE end
local TIMING_RELEASES = { [370564] = 370537 }   -- a release -> the press it releases
-- and GameLists' releases (owner, Dec 27, after 804b4f4: one button, one
-- row): Alter Time's return, Unity Within, Frostwyrm's Fury's 1265384
for rel, press in pairs((type(NS.GameLists) == "table" and type(NS.GameLists.releases) == "table")
    and NS.GameLists.releases or {}) do
    if tonumber(rel) and tonumber(press) then TIMING_RELEASES[tonumber(rel)] = tonumber(press) end
end
NS.COOLDOWN_TIMING = { grace = TIMING_GRACE, late = TIMING_LATE, pre = TIMING_PRE, releases = TIMING_RELEASES }

-- NEVER A COOLDOWN TO TIME (owner, Dec 27, after 804b4f4 and 3b19d02):
-- never a timeline row, a card 2 row or a window. GameLists' notTimed
-- (forms, damage over time, channels, casts, short movement, the raid's
-- calls), its notTimedFor on the pull's spec (Innervate on a damage or
-- tank druid), its situational list (interrupts, taunts, movement) unless
-- byWindow has it, and its potions (the burst fold judges a potion:
-- NS.ItemBurst). spec: "Druid:Balance", or nil
local function SpecList(g, spec)
    local f = type(g) == "table" and type(g.notTimedFor) == "table" and spec and g.notTimedFor[tostring(spec)]
    return type(f) == "table" and f or nil
end
local function RowNever(id, spec)
    id = tonumber(id)
    local g = NS.GameLists
    if not id or type(g) ~= "table" then return id == nil end
    if type(g.notTimed) == "table" and g.notTimed[id] ~= nil then return true end
    local f = SpecList(g, spec)
    if f and f[id] ~= nil then return true end
    if type(g.situational) == "table" and g.situational[id] ~= nil
        and not (type(g.byWindow) == "table" and g.byWindow[id] ~= nil) then return true end
    return type(g.consumables) == "table" and g.consumables[id] == "potion"
end
-- NO ROW BY DEFAULT: the above, and GameLists' byWindow (raid utility and
-- movement cooldowns: Time Spiral, Stampeding Roar, Leg Sweep...), whose
-- row comes back only with a window top players' 9 in 10 pass on this
-- boss (task 12's, NS.CooldownTiming)
local function NotTimed(id, spec)
    if RowNever(id, spec) then return true end
    local g = NS.GameLists
    return type(g) == "table" and type(g.byWindow) == "table" and g.byWindow[tonumber(id)] ~= nil
end
NS.NotTimed = NotTimed
NS.RowNever = RowNever
-- its reason: "form", "dot", "channel", "cast", "movement", "utility",
-- "raid" (the raid decides), or nil. notTimed's, the spec's, then byWindow's
function NS.NotTimedReason(id, spec)
    local g = NS.GameLists
    id = tonumber(id) or 0
    if type(g) ~= "table" then return nil end
    local f = SpecList(g, spec)
    return (type(g.notTimed) == "table" and g.notTimed[id]) or (f and f[id])
        or (type(g.byWindow) == "table" and g.byWindow[id]) or nil
end

-- A RAID-WIDE COOLDOWN ON A DAMAGE DEALER OR A TANK (owner, Dec 27, after
-- 3b19d02): GameLists' raidWide, or a row the build ships as "raid". Its
-- window's box stays, but reads "Top players' raids use it at 1:43" and is
-- never counted: the raid calls it. A healer's is judged as any other
local function RaidWideRow(id, p, prof)
    id = tonumber(id)
    if not id or type(p) ~= "table" or (p.role ~= "DAMAGER" and p.role ~= "TANK") then return false end
    local g = NS.GameLists
    if type(g) == "table" and type(g.raidWide) == "table" and g.raidWide[id] then return true end
    return CdRowKind(prof, id) == "raid"
end
NS.RaidWideRow = RaidWideRow
-- A WINDOW'S TRINKET OR RACIAL (prof.cdWindowsItems, owner, Dec 27): told
-- only to a player who wears it (the trinket's on-use spell,
-- NS.EquippedOnUseSpells) or pressed it on this pull; otherwise no row, no
-- verdict, no count. worn: NS.WornOnUse()'s set, worked out once by the
-- caller (else here)
function NS.WornOnUse()
    if not NS.EquippedOnUseSpells then return {} end
    local ok, w = pcall(NS.EquippedOnUseSpells)
    return ok and type(w) == "table" and w or {}
end
-- pressed on this pull: a cast, a press before it, one set aside (a
-- trinket's on-use spell is not in the spellbook: filtID) or an item's
local function PressedOn(id, p)
    if type(p) ~= "table" then return false end
    for _, k in ipairs({ "castID", "preID", "filtID", "itemID" }) do
        for _, x in ipairs(type(p[k]) == "table" and p[k] or {}) do if tonumber(x) == id then return true end end
    end
    return false
end
local function ItemListed(id, prof)
    local list = type(prof) == "table" and type(prof.cdWindowsItems) == "table" and prof.cdWindowsItems or nil
    for _, x in ipairs(list or {}) do if tonumber(x) == id then return true end end
    return false
end
function NS.ItemTimed(id, p, prof, worn)
    id = tonumber(id)
    if not id or not ItemListed(id, prof) then return true end
    if worn == nil then worn = NS.WornOnUse() end
    if type(worn) == "table" and worn[id] then return true end
    return PressedOn(id, p)
end
-- A BUTTON YOU HAVE (owner, Dec 27, after ac448c7: rows, plan lines and
-- verdicts only for buttons the player has; Rescue untalented shows
-- nothing): the spellbook has it, talents and overrides counted
-- (NS.Pressable), or you pressed it on this pull
-- A demo scene's made-up player has every button its windows and moments
-- name (its spellbook is only its cast table's spells)
function NS.HasButton(id, p)
    id = tonumber(id)
    if not id then return false end
    if NS.DemoScene then return true end
    return (NS.Pressable or Pressable)(id) or PressedOn(id, p)
end

-- spell id -> sorted press times on this pull, for the spells in `want`
-- A WINDOW THE COACH TELLS (owner, Dec 27, after 804b4f4): never one
-- nobody times (NotTimed), a release (drawn on its press), an id that is
-- never a press of its own (GameLists' sameCast, storedRelease,
-- firesByItself), or a trinket or racial you neither wear nor pressed.
-- Task 12's windows and the plan before the next pull both ask this.
function NS.WindowTimed(id, p, prof, worn)
    id = tonumber(id)
    -- (a byWindow spell's window is told: it is what brings its row back)
    if not id or RowNever(id, type(p) == "table" and p.specKey or nil) or TIMING_RELEASES[id] then return false end
    local g = NS.GameLists
    if type(g) == "table" then
        for _, k in ipairs({ "sameCast", "storedRelease", "firesByItself" }) do
            if type(g[k]) == "table" and g[k][id] ~= nil then return false end
        end
    end
    -- a trinket or racial: worn or pressed; anything else: a button you have
    if ItemListed(id, prof) then return NS.ItemTimed(id, p, prof, worn) end
    return NS.HasButton(id, p)
end

function NS.CooldownPresses(p, want)
    local pr = {}
    local function add(sid, t)
        sid, t = tonumber(sid), tonumber(t)
        if sid and t and want[sid] then
            pr[sid] = pr[sid] or {}
            pr[sid][#pr[sid] + 1] = t
        end
    end
    local at, id = p.castAt or {}, p.castID or {}
    for i = 1, math.min(#at, #id) do add(id[i], at[i]) end
    local pa, pi = p.preAt or {}, p.preID or {}
    for i = 1, math.min(#pa, #pi) do add(pi[i], pa[i]) end
    -- the presses set aside with their times (not in the spellbook): a
    -- trinket's on-use spell is one, so its window's verdict and its
    -- pairing see the press the timeline draws (owner, Dec 27, after
    -- 804b4f4). Never a release: that says when its press came
    local fa0, fi0 = p.filtAt, p.filtID
    if type(fa0) == "table" and type(fi0) == "table" then
        for i = 1, math.min(#fa0, #fi0) do
            if not TIMING_RELEASES[tonumber(fi0[i]) or 0] then add(fi0[i], fa0[i]) end
        end
    end
    for rel, press in pairs(TIMING_RELEASES) do
        if want[press] then
            local mine = pr[press] or {}
            local before = false
            for _, t in ipairs(mine) do if t < 0 then before = true end end
            local extra = false
            local fa, fi = p.filtAt, p.filtID
            if type(fa) == "table" and type(fi) == "table" and #fa > 0 then
                -- the release's own times: walk presses and releases in order
                local ev = {}
                for _, t in ipairs(mine) do ev[#ev + 1] = { t = t, press = true } end
                for i = 1, math.min(#fa, #fi) do
                    if tonumber(fi[i]) == rel and tonumber(fa[i]) then ev[#ev + 1] = { t = tonumber(fa[i]) } end
                end
                table.sort(ev, function(a, b)
                    if a.t ~= b.t then return a.t < b.t end
                    return (a.press and 1 or 0) > (b.press and 1 or 0)
                end)
                local open = 0
                for _, e in ipairs(ev) do
                    if e.press then open = open + 1
                    elseif open > 0 then open = open - 1
                    else extra = true end
                end
            else
                -- an older pull: more releases than presses
                local n = tonumber(type(p.filtered) == "table" and p.filtered[rel]) or 0
                extra = n > #mine
            end
            if extra and not before then
                pr[press] = mine
                mine[#mine + 1] = TIMING_PRE
            end
        end
    end
    for _, ts in pairs(pr) do table.sort(ts) end
    return pr
end

local function TimingInside(a, b, t)
    if a == TIMING_PRE then return t <= b end
    return t >= a and t <= b
end

local function TimingDistance(a, b, t)
    if TimingInside(a, b, t) then return 0 end
    if t > b then return t - b end
    return a - t
end

-- windows: { { id, start, end }, ... }; p: the pull. Returns the rows in
-- time order: { id, a, b, t (the matched press, or nil), verdict, judged,
-- drawn, inside, after, before }, and the moment the pull stopped counting.
-- verdict: "on time", "early", "late", "not used", or "not judged" (no
-- press, and you died or the pull ended inside the grace).
function NS.CooldownTimingRows(windows, p)
    local stop = tonumber(p.diedAt) or tonumber(p.duration) or 0
    local want, list = {}, {}
    for i, w in ipairs(windows or {}) do
        local id, a, b = tonumber(w[1]), tonumber(w[2]), tonumber(w[3])
        if id and a and b then
            want[id] = true
            list[#list + 1] = { id = id, a = a, b = b, n = i }
        end
    end
    local pr = NS.CooldownPresses(p, want)
    -- nearest first, one press to one window, per spell
    local pairs_ = {}
    for _, w in ipairs(list) do
        for j, t in ipairs(pr[w.id] or {}) do
            if t <= stop and TimingCanTake(w.b, t) then
                pairs_[#pairs_ + 1] = { d = TimingDistance(w.a, w.b, t), w = w, j = j, t = t }
            end
        end
    end
    table.sort(pairs_, function(x, y)
        if x.d ~= y.d then return x.d < y.d end
        if x.w.a ~= y.w.a then return x.w.a < y.w.a end
        if x.j ~= y.j then return x.j < y.j end
        return x.w.n < y.w.n
    end)
    local used = {}
    for _, m in ipairs(pairs_) do
        local key = m.w.id .. ":" .. m.j
        if m.w.t == nil and not used[key] then
            m.w.t = m.t
            used[key] = true
        end
    end
    for _, w in ipairs(list) do
        w.drawn = w.b <= stop
        w.judged = stop >= w.b + TIMING_GRACE
        if w.t == nil then
            w.verdict = w.judged and "not used" or "not judged"
        elseif w.t > w.b + TIMING_GRACE then
            w.verdict = "late"
        elseif w.t < w.a and w.a ~= TIMING_PRE then
            w.verdict = "early"
        else
            w.verdict = "on time"
        end
        if w.t ~= nil then
            w.inside = TimingInside(w.a, w.b, w.t)
            if w.t > w.b then w.after = math.max(1, math.floor(w.t - w.b + 0.5)) end
            if w.verdict == "early" then w.before = math.max(1, math.floor(w.a - w.t + 0.5)) end
        end
    end
    table.sort(list, function(x, y)
        if x.a ~= y.a then return x.a < y.a end
        if x.b ~= y.b then return x.b < y.b end
        return x.n < y.n
    end)
    return list, stop
end

local TIMING_DIFF = { lfr = 17, normal = 14, heroic = 15, mythic = 16 }

-- The selected pull against its windows. nil when there is no pull, or
-- the pull is on another spec than the data's. Otherwise:
--   rows      as NS.CooldownTimingRows, the drawn ones only (none: {})
--   stop      when you died or the pull ended
--   diffID    the windows' difficulty (16 Mythic), diffName its name
--   same      the pull is on that difficulty: the coach may speak
--   any       the boss has kept windows for this spec at all
--   ids       spell id -> true, for every kept window (drawn or not)
-- p and prof can be handed in (harness_cdtiming).
function NS.CooldownTiming(p, prof)
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    -- raid bosses only: a key has no windows
    if type(p) ~= "table" or p.kind == "key" then return nil end
    if prof == nil and NS.MyProfile then
        local key
        prof, key = NS.MyProfile()
        if p.specKey and key and tostring(p.specKey) ~= tostring(key) then return nil end
        -- the benchmark on (task 14): the pull's own difficulty's windows
        -- when that data exists, else Mythic's
        prof = NS.OwnDiffProfile and NS.OwnDiffProfile(p, "cdWindows") or prof
    end
    local out = { rows = {}, stop = tonumber(p.diedAt) or tonumber(p.duration) or 0, any = false,
        died = tonumber(p.diedAt) ~= nil }
    local wins = type(prof) == "table" and prof.cdWindows or nil
    local dk = type(prof) == "table" and type(prof.cdWindowsDiff) == "string" and prof.cdWindowsDiff:lower() or nil
    out.diffID = dk and TIMING_DIFF[dk] or nil
    out.diffName = out.diffID and NS.DifficultyName and NS.DifficultyName(out.diffID) or nil
    out.same = out.diffID ~= nil and NS.DiffMatches(p.difficultyID, out.diffID)
    -- the windows nobody times, and a trinket or racial you neither wear
    -- nor pressed, aren't judged (owner, Dec 27, after 804b4f4)
    -- (NS.WindowTimed)
    if type(wins) == "table" then
        local kept, worn = {}, NS.WornOnUse()
        for _, w in ipairs(wins) do
            local id = type(w) == "table" and tonumber(w[1]) or nil
            if id and NS.WindowTimed(id, p, prof, worn) then kept[#kept + 1] = w end
        end
        wins = kept
    end
    if type(wins) ~= "table" or #wins == 0 then return out end
    out.any = true
    out.ids = {}
    for _, w in ipairs(wins) do
        local id = tonumber(w[1])
        if id then out.ids[id] = true end
    end
    local rows, stop = NS.CooldownTimingRows(wins, p)
    out.stop = stop
    for _, r in ipairs(rows) do
        -- a raid-wide cooldown on a damage dealer or a tank: the box, never
        -- a verdict or a count (owner, Dec 27, after 3b19d02)
        if RaidWideRow(r.id, p, prof) then
            r.raidWide, r.verdict, r.judged, r.recharging = true, "raid", false, nil
        end
        if r.drawn then out.rows[#out.rows + 1] = r end
    end
    return out
end

-- the earliest window, judged, that was late or not used: the coach's
-- one line on this pull (only on the windows' own difficulty)
function NS.CooldownTimingMiss(ct)
    if type(ct) ~= "table" or not ct.same then return nil end
    for _, r in ipairs(ct.rows or {}) do
        -- never one that can't be pressed (GameLists' cantPress)
        if r.judged and (r.verdict == "late" or r.verdict == "not used")
           and not (NS.CanPress and not NS.CanPress(r.id)) then return r end
    end
    return nil
end

-- how each spell went on this pull, for the follow-up: sid -> "g" (every
-- judged window on time or early) or "b" (one late or not used)
function NS.CooldownTimingByID(ct)
    local out = {}
    if type(ct) ~= "table" or not ct.same then return out end
    for _, r in ipairs(ct.rows or {}) do
        if r.judged then
            local bad = r.verdict == "late" or r.verdict == "not used"
            if bad then out[r.id] = "b" elseif out[r.id] == nil then out[r.id] = "g" end
        end
    end
    return out
end

-- ============================================================
-- THE COOLDOWN TIMELINE (PLAN-2.0 task 12d)
-- ============================================================
--
-- Deep dive's picture of the pull, one row per button: the build's
-- prof.cdRows (tools/cdrows.py: the spec file's cooldowns, defensives and
-- mitigation buttons, { spell id, measured cooldown s, kind[, active s] }),
-- with task 12's kept windows on their rows and the defensives' big-hit
-- moments (NS.DefensiveMoments) in a lane on top. Nothing here is saved.
--
--   a press    `a1` the end of its solid bar (active s, when the build has
--              it), `r1` the end of its striped recharge (the measured
--              cooldown); both stop at the next press of that spell and
--              at the death or the end. No active time: a mark, then the
--              stripes. tone: green when matched to a kept window and
--              inside it, amber when late, white otherwise
--   status     task 12's words for the first window or box that went
--              wrong, else the first; with neither, the uses on this pull.
--              A tank's mitigation button with an active time and no box:
--              its uptime. A tank's defensive or mitigation row with boxes:
--              the box's verdict, then its uptime ("On time, 1:25 \194\183
--              62% up", owner's follow-up to f328f9c)
--   boxes      a defensive's own moments on its row, each its 3 s either
--              side: the plan's line for it (NS.PlanWindows), judged as a
--              window is: press, verdict, judged, inside, and recharging
--              (the earlier press it was still recharging from)
--   moments    every defensive's moments, those within 3 s as one; a
--              tank's carries `up`: true when a solid bar covers it,
--              false when every guard row has its active time and none
--              does, else nil (no check and no "!": follow-up 2)
--
-- p and prof can be handed in (harness_cdtimeline).
local TL_NEAR = 3
local TL_ORDER = { burst = 1, heal = 2, long = 3, def = 4, raid = 5, ext = 6, mit = 7 }
-- a tank's: mitigation first, as look/screens/cooldowns-tank.png
local TL_TANK_ORDER = { mit = 1, def = 2, raid = 3, ext = 4, long = 5, burst = 6, heal = 7 }
local TL_GUARDS = { def = true, mit = true, raid = true }   -- what "anything up" counts, for a tank
NS.COOLDOWN_TIMELINE = { near = TL_NEAR, order = TL_ORDER, tankOrder = TL_TANK_ORDER }

local function TimelineWords(r, stop, died)
    if r.verdict == "raid" then
        -- a raid-wide cooldown on a damage dealer or a tank (owner, Dec 27,
        -- after 3b19d02): when top players' raids use it, never a verdict
        local at = tonumber(r.at) or tonumber(r.a) or 0
        return "Top players' raids use it at " .. NS.Clock(math.max(0, at)), "muted"
    elseif r.verdict == "not judged" then
        local n = math.floor(stop - r.b)
        local who = died and "You died " or "The pull ended "
        return (n > 0) and (who .. n .. " s after it closed") or (who .. "as it closed"), "muted"
    elseif r.verdict == "not used" then
        return "Not pressed", "gold"
    elseif r.verdict == "late" then
        return "Late, " .. NS.Clock(r.t), "gold"
    elseif r.t < 0 then
        return "Before the pull", "text"
    elseif r.verdict == "early" then
        return (r.before or 1) .. " s before", "text"
    elseif not r.inside then
        return (r.after or 1) .. " s after", "text"
    end
    return "On time, " .. NS.Clock(r.t), "green"
end
NS.CooldownTimelineWords = TimelineWords

-- one verdict covering each of a row's windows and boxes (owner's Sunday
-- review, item 2), or nil with fewer than two to tell, or when they all
-- went the same way: "1 of 3: not
-- pressed at 1:43 or 2:11, on time 3:28". Not pressed, late, on time,
-- then recharging, each in time order. Recharging is never in "of N" (owner,
-- Dec 28); with one judged, no count: "On time 1:44, recharging at 2:11".
-- A window you died or the pull ended inside the grace of, or one that
-- can't be pressed, is left out; a raid-wide row has none.
local function ListOr(ts, word)
    if #ts == 1 then return ts[1] end
    return table.concat(ts, ", ", 1, #ts - 1) .. " " .. word .. " " .. ts[#ts]
end
local function MultiWords(r)
    if r.raidWide then return nil end
    local miss, late, rech, ok = {}, {}, {}, {}
    local function add(list, t) list[#list + 1] = { t = tonumber(t) or 0 } end
    for _, w in ipairs(r.windows or {}) do
        local cant = w.verdict == "not used" and NS.CanPress and not NS.CanPress(r.id)
        if not cant then
            if w.verdict == "not used" and w.judged then add(miss, math.max(0, w.a))
            elseif w.verdict == "late" then add(late, w.t)
            elseif (w.verdict == "on time" or w.verdict == "early") and w.t then add(ok, w.t) end
        end
    end
    for _, w in ipairs(r.boxes or {}) do
        if w.recharging then add(rech, w.t)
        elseif w.verdict == "not used" and w.judged then add(miss, w.t)
        elseif w.verdict == "late" then add(late, w.press)
        elseif (w.verdict == "on time" or w.verdict == "early") and w.press then add(ok, w.press) end
    end
    local n = #miss + #late + #ok
    if n == 0 or n + #rech < 2 then return nil end
    -- only when they went different ways: every window missed is still
    -- "Not pressed", every one on time its first window's words
    local kinds = ((#miss > 0) and 1 or 0) + ((#late > 0) and 1 or 0) + ((#ok > 0) and 1 or 0) + ((#rech > 0) and 1 or 0)
    if kinds < 2 then return nil end
    local function clocks(list)
        table.sort(list, function(x, y) return x.t < y.t end)
        local ts = {}
        for _, e in ipairs(list) do ts[#ts + 1] = NS.Clock(math.max(0, e.t)) end
        return ts
    end
    local parts = {}
    if #miss > 0 then parts[#parts + 1] = "not pressed at " .. ListOr(clocks(miss), "or") end
    if #late > 0 then parts[#parts + 1] = "late " .. ListOr(clocks(late), "and") end
    if #ok > 0 then parts[#parts + 1] = "on time " .. ListOr(clocks(ok), "and") end
    if #rech > 0 then parts[#parts + 1] = "recharging at " .. ListOr(clocks(rech), "and") end
    local s = table.concat(parts, ", ")
    if n >= 2 then s = #ok .. " of " .. n .. ": " .. s
    else s = s:sub(1, 1):upper() .. s:sub(2) end
    return s, (#miss + #late + #rech > 0) and "gold" or "green"
end
NS.CooldownMultiWords = MultiWords

-- every press of the spells in want: NS.CooldownPresses plus the presses
-- the client set aside as not pressable (filtAt), as the casts table
-- counts them (NS.SetAsideCounts, owner, Dec 23). Dream Breath's 355941
-- was one; it is Stasis letting out a Dream Breath already pressed
-- (GameLists' storedRelease, screenshot fix 3) and is never a row now.
-- A release is already drawn as its press. Each list in order.
-- A button's other ids (GameLists' sameButton, task 12d follow-up 3:
-- Shield Charge's 385954): a press of either counts on the button's row.
local function SameButtons()
    local g = NS.GameLists
    return (type(g) == "table" and type(g.sameButton) == "table") and g.sameButton or {}
end
local function ButtonOf(id)
    return id and (tonumber(SameButtons()[id]) or id)
end
-- a stored press let out later (GameLists' storedRelease, screenshot fix
-- 3): Stasis's Dream Breath, 355941. Never a row, never a press
local function StoredRelease(id)
    local g = NS.GameLists
    -- and a second id of one press (GameLists' sameCast, addition B)
    if id ~= nil and type(g) == "table" and type(g.sameCast) == "table" and g.sameCast[id] ~= nil then return true end
    -- and a trinket's id that fires by itself (GameLists' firesByItself)
    if id ~= nil and type(g) == "table" and type(g.firesByItself) == "table" and g.firesByItself[id] ~= nil then return true end
    return id ~= nil and type(g) == "table" and type(g.storedRelease) == "table" and g.storedRelease[id] ~= nil
end

local function TimelinePresses(p, want)
    local ask = {}
    for id in pairs(want) do ask[id] = true end
    for other, b in pairs(SameButtons()) do
        if want[tonumber(b)] and not want[other] then ask[other] = true end
    end
    -- (the presses set aside with their times are NS.CooldownPresses' too)
    local pr = NS.CooldownPresses(p, ask)
    -- the other ids' presses on their button
    for other, b in pairs(SameButtons()) do
        b = tonumber(b)
        if pr[other] and not want[other] and want[b] then
            pr[b] = pr[b] or {}
            for _, t in ipairs(pr[other]) do pr[b][#pr[b] + 1] = t end
            pr[other] = nil
        end
    end
    for _, ts in pairs(pr) do table.sort(ts) end
    return pr
end

-- seconds a buff was up, from presses in order: each press is up for act
-- s, and a press while it is still up refreshes it (one bar, not two, as
-- tools/buffbars.py reads a Refresh), so a bar ends act s after the last
-- press in it. From 0 (a press before the pull counts from the pull) to
-- stop (the death or the end).
local function BarUp(ts, act, stop)
    local up = 0
    for k, t in ipairs(ts) do
        if t > stop then break end
        local nxt = math.min(ts[k + 1] or stop, stop)
        local from = math.max(t, 0)
        up = up + math.max(0, math.min(t + act, nxt) - from)
    end
    return up
end

-- A TANK'S MITIGATION UPTIME, FROM THE BARS (owner's test, Dec 26).
-- The game lists none of your own buffs in combat, so Mitigation.lua's
-- sampler can't measure a pull. Your presses are exact, and the build
-- carries each button's active time (cdRows, from top players' buff
-- bars), so the time up is the bars: BarUp over the pull, to the death
-- or the end. Returns { [button id] = fraction }, seconds, for every
-- mitigation button (prof.tank.mitigation and .buttons) with an active
-- time; nil and the reason when none has one. A pull's own figures from
-- the sampler are never read: in combat they were a 0% that looked real.
-- The demo's made-up pull keeps its figures.
function NS.TankUptime(p, prof)
    if type(p) ~= "table" then return nil, "no pull" end
    if p.demo and type(p.mitigation) == "table" then
        return p.mitigation, tonumber(p.mitigationSeconds) or tonumber(p.duration) or 0
    end
    local t = type(prof) == "table" and prof.tank
    if type(t) ~= "table" then return nil, "no tank data for this spec" end
    local stop = tonumber(p.diedAt) or tonumber(p.duration) or 0
    if stop <= 0 then return nil, "the pull has no length" end
    local act = {}
    for _, e in ipairs(type(prof.cdRows) == "table" and prof.cdRows or {}) do
        if type(e) == "table" then
            local id = tonumber(e[1])
            local a = tonumber(e[4])
            if id and a and a > 0 then act[id] = a end
        end
    end
    local want, any = {}, false
    for _, src in ipairs({ t.mitigation, t.buttons }) do
        for bid in pairs(type(src) == "table" and src or {}) do
            local id = tonumber(bid)
            if id and act[id] and not TIMING_RELEASES[id] then want[id], any = true, true end
        end
    end
    if not any then return nil, "no active time for your mitigation in this build" end
    local pr = TimelinePresses(p, want)
    local out = {}
    for id in pairs(want) do out[tostring(id)] = BarUp(pr[id] or {}, act[id], stop) / stop end
    return out, stop
end

-- Top tanks' figure for one button (prof.tank.mitigation[button]), counted
-- the same way as yours (task 12d follow-up 1): their presses with the
-- same active time and refresh rule (tools/tankup.py, ref.counted). The
-- build ships it only where that count agrees with their logs' real buff
-- bars within 5 points, so nil means the button isn't judged. The demo's
-- made-up pull was made from the logs' figure (ref.pct), so it keeps it.
function NS.TankUptimeRef(ref, p)
    if type(ref) ~= "table" then return nil end
    if type(p) == "table" and p.demo then return tonumber(ref.counted) or tonumber(ref.pct) end
    return tonumber(ref.counted)
end

-- THE SPELLS WITH THEIR OWN ROW ON THE COOLDOWN TIMELINE (the Deep dive
-- cleanup, addition A, Dec 26): the rows NS.CooldownTimeline starts from,
-- the build's (prof.cdRows) and each drawn kept window's spell, by button
-- (GameLists' sameButton: either id), never a stored release. The cast-rate
-- lists leave these out (NS.ExecutionGroupOf's "timeline"). id -> true.
function NS.TimelineIds(p, prof)
    local out, worn = {}, nil
    local spec = type(p) == "table" and p.specKey or nil
    -- fromWindow: a kept window's spell (a byWindow spell's row comes back)
    local function add(id, fromWindow)
        id = tonumber(id)
        if not id or StoredRelease(id) then return end
        local b = ButtonOf(id)
        -- not a cooldown to time, or a trinket you neither wear nor
        -- pressed: back to the cast rates (owner, Dec 27)
        local never = fromWindow and RowNever or NotTimed
        if never(id, spec) or never(b, spec) then return end
        worn = worn or NS.WornOnUse()
        if not NS.ItemTimed(b, p, prof, worn) then return end
        out[id], out[b] = true, true
        for other, to in pairs(SameButtons()) do
            if tonumber(to) == b then out[tonumber(other)] = true end
        end
    end
    for _, e in ipairs(type(prof) == "table" and type(prof.cdRows) == "table" and prof.cdRows or {}) do
        if type(e) == "table" then add(e[1]) end
    end
    if type(p) == "table" and p.kind ~= "key" and NS.CooldownTiming then
        local ok, ct = pcall(NS.CooldownTiming, p)
        for _, w in ipairs(ok and type(ct) == "table" and ct.rows or {}) do add(w.id, true) end
    end
    -- a release is drawn as the press it releases (Stasis's 370564)
    for rel, press in pairs(TIMING_RELEASES) do
        if out[press] then out[rel] = true end
    end
    return out
end

-- A SPELL'S REAL COOLDOWN (owner, Dec 27: Quick Wins' card 2 lists every
-- cooldown of 60 s or more). What the game says out of combat: with
-- charges, the time one charge takes (C_Spell.GetSpellCharges'
-- cooldownDuration); else the spell's base cooldown
-- (C_Spell.GetSpellBaseCooldown). Seconds, and the charges when it has
-- them. nil when the game doesn't say (in combat its answers are secret;
-- a spell with charges whose recharge it doesn't give) or says 0: then
-- the build's measured one is all there is (cdRows, the 10th percentile
-- of top players' gaps). A 0 is never a 0 s cooldown (owner, Dec 27
-- evening: the game said 0 for Time Dilation and Rewind, both cooldowns
-- of a minute or more, and they dropped off card 2); the third value
-- then says which call said 0, for /hind cds.
-- Which call answered is the third value (for /hind cds). Owner, Dec 27:
-- the game gave "no answer" for 6 of 7 cooldowns, only the one with
-- charges: the base cooldown was asked of C_Spell alone, and the call the
-- client has may be the global GetSpellBaseCooldown, so both are asked.
-- UNDER 2 s IS UNKNOWN TOO (owner, Dec 27 night, /hind cds in game: Time
-- Dilation "1s", Rewind "0s"; the item-1 fix caught only an exact 0). An
-- answer under NS.GAME_CD_MIN, 0 or global-cooldown level, from any call,
-- is no cooldown at all: nil, and the build's value is used. Then the
-- third value is the call that said it and the fourth what it said, in
-- seconds, for /hind cds' "game said 1s: unknown, build's used".
NS.GAME_CD_MIN = 2
local function GameCdKnown(s) return s ~= nil and s >= NS.GAME_CD_MIN end
NS.GameCdKnown = GameCdKnown
function NS.RealCooldown(id)
    id = tonumber(id)
    local MM = NS.MM
    if not (id and MM and MM.SafeCall) then return nil end
    local max, dur
    if MM.ReadSpellCharges then
        local _c, m, _s, d = MM.ReadSpellCharges(id)
        max, dur = m, d
    end
    local charged = max ~= nil and max > 1
    if charged and GameCdKnown(tonumber(dur)) then return dur, max, "GetSpellCharges" end
    -- the first answer under 2 s, and which call gave it
    local saidHow, saidS
    if charged and tonumber(dur) then saidHow, saidS = "GetSpellCharges", tonumber(dur) end
    local how = "C_Spell.GetSpellBaseCooldown"
    local ms = tonumber((MM.SafeCall(C_Spell and C_Spell.GetSpellBaseCooldown, id)))
    if ms and not GameCdKnown(ms / 1000) then
        saidHow, saidS = saidHow or how, saidS or ms / 1000
    end
    if not (ms and GameCdKnown(ms / 1000)) then
        how = "GetSpellBaseCooldown"
        ms = tonumber((MM.SafeCall(GetSpellBaseCooldown, id)))
        if ms and not GameCdKnown(ms / 1000) then
            saidHow, saidS = saidHow or how, saidS or ms / 1000
        end
    end
    if ms and GameCdKnown(ms / 1000) then return ms / 1000, charged and max or nil, how end
    -- no answer, or under 2 s: unknown, never a cooldown that short
    return nil, nil, saidHow, saidS
end

-- ct: task 12's windows for the pull, when the caller has them
-- (NS.CoachBoard's inputs); else worked out here
function NS.CooldownTimeline(p, prof, ct)
    local given = prof
    if p == nil and NS.SelectedPull then p = NS.SelectedPull() end
    if type(p) ~= "table" or p.kind == "key" then return nil end
    if prof == nil and NS.MyProfile then
        local key
        prof, key = NS.MyProfile()
        if p.specKey and key and tostring(p.specKey) ~= tostring(key) then return nil end
    end
    if ct == nil then ct = NS.CooldownTiming and NS.CooldownTiming(p, given) or nil end
    local stop = (type(ct) == "table" and tonumber(ct.stop)) or tonumber(p.diedAt) or tonumber(p.duration) or 0
    local died = tonumber(p.diedAt) ~= nil
    local out = { rows = {}, moments = {}, stop = stop, died = died, kill = (not died) and p.kill == true,
        tank = (p.role == "TANK"), timing = ct, anyActive = false }
    -- the rows: the build's, then any kept window's spell it lacks
    local rows, byId, worn = {}, {}, nil
    local spec = p.specKey
    -- fromWindow: a kept window's spell (a byWindow spell's row comes back)
    local function add(id, cd, kind, act, n, fromWindow)
        id = ButtonOf(id)      -- a button's other id draws on its row
        if not id or byId[id] or TIMING_RELEASES[id] or StoredRelease(id) then return end
        if NS.CanPress and not NS.CanPress(id) then return end
        -- never a cooldown to time, and a trinket only when you wear it or
        -- pressed it (owner, Dec 27, after 804b4f4); a raid utility or
        -- movement cooldown only with a window (after 3b19d02)
        if (fromWindow and RowNever or NotTimed)(id, spec) then return end
        worn = worn or NS.WornOnUse()
        if not NS.ItemTimed(id, p, prof, worn) then return end
        local r = { id = id, cd = (cd and cd > 0) and cd or nil, kind = kind, act = (act and act > 0) and act or nil,
            n = n, presses = {}, windows = {} }
        r.raidWide = RaidWideRow(id, p, prof) or nil
        byId[id] = r
        rows[#rows + 1] = r
    end
    local list = type(prof) == "table" and type(prof.cdRows) == "table" and prof.cdRows or {}
    for i, e in ipairs(list) do
        if type(e) == "table" then add(tonumber(e[1]), tonumber(e[2]), e[3], tonumber(e[4]), i) end
    end
    -- a drawn window's spell (one that closed before the line); a spell
    -- whose windows all close after it has nothing to show
    for _, w in ipairs(type(ct) == "table" and ct.rows or {}) do add(tonumber(w.id), nil, nil, nil, 1000 + w.id, true) end
    if #rows == 0 then return out end
    local want = {}
    for id in pairs(byId) do want[id] = true end
    local pr = TimelinePresses(p, want)
    -- the presses task 12 matched to a window: their tone
    local tone = {}
    for _, w in ipairs(type(ct) == "table" and ct.rows or {}) do
        local r = byId[ButtonOf(w.id)]
        if r then
            r.windows[#r.windows + 1] = w
            if w.t ~= nil then
                tone[r.id .. ":" .. tostring(w.t)] = (w.verdict == "late") and "amber"
                    or ((w.inside and w.verdict ~= "raid") and "green" or "white")
            end
        end
    end
    for _, r in ipairs(rows) do
        local ts = {}
        for _, t in ipairs(pr[r.id] or {}) do if t <= stop then ts[#ts + 1] = t end end
        for k, t in ipairs(ts) do
            local nxt = math.min(ts[k + 1] or stop, stop)
            local x = { t = t, tone = tone[r.id .. ":" .. tostring(t)] or "white" }
            local from = math.max(t, 0)
            if r.act then x.a1 = math.max(from, math.min(t + r.act, nxt)) end
            if r.cd then x.r1 = math.max(x.a1 or from, math.min(t + r.cd, nxt)) end
            r.presses[#r.presses + 1] = x
        end
        r.uses = #ts
        r.pressTimes = ts
        -- the cooldown card 2 goes by: the game's, else the build's measured
        -- one (a game answer under 2 s is unknown: RealCooldown gives nil
        -- for it; the build's r.cd is nil when 0)
        local real, charges = NS.RealCooldown(r.id)
        if GameCdKnown(real) then r.realCd, r.charges, r.cdFrom = real, charges, "game"
        elseif r.cd then r.realCd, r.cdFrom = r.cd, "build" end
        local known = r.uses > 0 or #r.windows > 0
        if not known and NS.RefSpellKnown then known = NS.RefSpellKnown(r.id) end
        r.show = known and true or false
        if r.act then out.anyActive = true end
        -- a tank's defensive or mitigation button with an active time: its
        -- uptime, from the same bars NS.TankUptime counts. A row with boxes
        -- shows it after the box's verdict (owner's follow-up to f328f9c:
        -- "On time, 1:25 \194\183 62% up"; tanks need the uptime)
        if out.tank and (r.kind == "mit" or r.kind == "def") and r.act and stop > 0 then
            r.upPct = math.floor(100 * BarUp(ts, r.act, stop) / stop + 0.5)
        end
        -- the status column
        if #r.windows > 0 then
            local pick = r.windows[1]
            for _, w in ipairs(r.windows) do
                if w.judged and (w.verdict == "late" or w.verdict == "not used") then pick = w; break end
            end
            r.pick = pick
            if pick.verdict == "not used" and NS.CanPress and not NS.CanPress(r.id) then
                r.status, r.statusTone, r.pickCant = "Not judged", "muted", true
            else
                r.status, r.statusTone = TimelineWords(pick, stop, died)
            end
        elseif out.tank and r.kind == "mit" and r.upPct then
            -- the same bars NS.TankUptime counts
            r.status, r.statusTone = r.upPct .. "% up", "text2"
        elseif r.uses == 0 then
            r.status, r.statusTone = "Ready all pull", "muted"
        else
            r.status, r.statusTone = (r.uses == 1) and "1 use" or (r.uses .. " uses"), "text2"
        end
    end
    -- the order: rows with a kept window first, by their first window,
    -- then the rest in the spec file's kind order
    local shown = {}
    for _, r in ipairs(rows) do if r.show then shown[#shown + 1] = r end end
    table.sort(shown, function(a, b)
        local wa, wb = a.windows[1], b.windows[1]
        if (wa ~= nil) ~= (wb ~= nil) then return wa ~= nil end
        if wa and wb and wa.a ~= wb.a then return wa.a < wb.a end
        local order = out.tank and TL_TANK_ORDER or TL_ORDER
        local ka, kb = order[a.kind] or 99, order[b.kind] or 99
        if ka ~= kb then return ka < kb end
        return a.n < b.n
    end)
    out.rows = shown
    -- the top lane: every defensive's moments for this spec and boss
    local mprof = given
    if mprof == nil then
        mprof = (NS.OwnDiffProfile and NS.OwnDiffProfile(p, "defMoments")) or prof
    end
    -- the moments every screen names (NS.TopDefMoments, screenshot fix 1:
    -- inside your longest pull on this boss), to the line
    local all = {}
    if type(mprof) == "table" and type(mprof.defMoments) == "table" and NS.TopDefMoments then
        for sid in pairs(mprof.defMoments) do
            local id = tonumber(sid)
            for _, m in ipairs(id and NS.TopDefMoments(id, p, mprof) or {}) do
                if m.t <= stop then all[#all + 1] = { t = m.t, pct = m.pct, id = id } end
            end
        end
    end
    -- a defensive's own row shows each of its plan lines as a box: the
    -- same list the plan reads (NS.PlanWindows, screenshot fix 2), so a
    -- moment inside its spell's kept window is that window, not a second
    -- box (Time Dilation's 1:25 inside 0:59 to 1:28)
    for _, w in ipairs(NS.PlanWindows and NS.PlanWindows(p, given) or {}) do
        local r = w.moment and w.t <= stop and byId[ButtonOf(w.id)] or nil
        if r and r.show then
            r.boxes = r.boxes or {}
            r.boxes[#r.boxes + 1] = { a = w.a, b = w.b, t = w.t }
        end
    end
    -- EVERY ROW WITH A TOP-PLAYER BOX GETS A VERDICT (owner's review of
    -- cd1916b). A box is judged as a kept window is (NS.CooldownTimingRows'
    -- rules): the nearest press of the row no window took, late only 10 s
    -- after it closes, "not used" only once it closed with those 10 s
    -- before the line. A box with no press of its own whose spell was still
    -- recharging from an earlier press when it came says so ("Pressed at
    -- 0:51, recharging at 2:10"), as does an early press still recharging
    -- at it; neither is drawn as missed. The row's status is then the first
    -- of its windows and boxes that went wrong, else the first.
    for _, r in ipairs(shown) do
        if r.boxes and #r.boxes > 0 then
            local taken = {}
            for _, w in ipairs(r.windows) do if w.t ~= nil then taken[w.t] = true end end
            local ts = {}
            for _, x in ipairs(r.presses) do ts[#ts + 1] = x.t end
            local cand = {}
            for i, w in ipairs(r.boxes) do
                w.n, w.press = i, nil
                for j, t in ipairs(ts) do
                    -- late has a limit (owner, Sunday review, item 1)
                    if not taken[t] and TimingCanTake(w.b, t) then
                        cand[#cand + 1] = { d = TimingDistance(w.a, w.b, t), w = w, j = j, t = t }
                    end
                end
            end
            table.sort(cand, function(x, y)
                if x.d ~= y.d then return x.d < y.d end
                if x.w.a ~= y.w.a then return x.w.a < y.w.a end
                if x.j ~= y.j then return x.j < y.j end
                return x.w.n < y.w.n
            end)
            local used = {}
            for _, m in ipairs(cand) do
                if m.w.press == nil and not used[m.j] then m.w.press = m.t; used[m.j] = true end
            end
            for _, w in ipairs(r.boxes) do
                local t = w.press
                w.judged = stop >= w.b + TIMING_GRACE
                if t == nil then w.verdict = w.judged and "not used" or "not judged"
                elseif t > w.b + TIMING_GRACE then w.verdict = "late"
                elseif t < w.a and w.a ~= TIMING_PRE then w.verdict = "early"
                else w.verdict = "on time" end
                -- a raid-wide cooldown on a damage dealer or a tank: the box,
                -- never a verdict or a count (owner, Dec 27, after 3b19d02)
                if r.raidWide then w.verdict, w.judged = "raid", false end
                w.inside, w.after, w.before = nil, nil, nil
                if t ~= nil then
                    w.inside = TimingInside(w.a, w.b, t)
                    if t > w.b then w.after = math.max(1, math.floor(t - w.b + 0.5)) end
                    if w.verdict == "early" then w.before = math.max(1, math.floor(w.a - t + 0.5)) end
                end
                -- the last press before the box, still recharging when it came.
                -- RECHARGING WINS (owner, Sunday review, item 1): a later
                -- press inside the limit never makes it "late" ("Pressed at
                -- 0:50, recharging at 2:10", never in the chip)
                -- An early press within the grace before the box (10 s, as the
                -- grace after it) is the box's own, on time (owner's Sunday
                -- review, item 2: Scales' 3:28 is "on time" for its 3:34 box),
                -- never "recharging" from itself
                w.recharging = nil
                local farEarly = w.verdict == "early" and t ~= nil and t < w.a - TIMING_GRACE
                if (w.verdict == "not used" or farEarly or w.verdict == "late") and r.cd then
                    local last
                    for _, p0 in ipairs(ts) do if p0 < w.a then last = p0 end end
                    if last and last + r.cd > w.a then w.recharging = last end
                end
                if t ~= nil then
                    for _, x in ipairs(r.presses) do
                        if x.t == t and x.tone == "white" then
                            x.tone = (w.verdict == "late" and not w.recharging) and "amber"
                                or ((w.inside and w.verdict ~= "raid") and "green" or "white")
                        end
                    end
                end
            end
            -- the status: the first that went wrong, else the first
            local all2 = {}
            for _, w in ipairs(r.windows) do all2[#all2 + 1] = { w = w, a = w.a } end
            for _, w in ipairs(r.boxes) do all2[#all2 + 1] = { w = w, a = w.a, box = true } end
            table.sort(all2, function(x, y) if x.a ~= y.a then return x.a < y.a end return (x.box and 1 or 0) < (y.box and 1 or 0) end)
            local pick
            for _, e in ipairs(all2) do
                local w = e.w
                if w.recharging or (w.judged and (w.verdict == "late" or w.verdict == "not used")) then pick = e; break end
            end
            pick = pick or all2[1]
            local w = pick.w
            -- the window or box the status is about (Quick Wins' card 2 reads it)
            r.pick = pick.box and { a = w.a, b = w.b, t = w.press, verdict = w.verdict, judged = w.judged,
                inside = w.inside, before = w.before, after = w.after, recharging = w.recharging, box = true,
                moment = w.t } or w
            r.pickCant = (not pick.box) and w.verdict == "not used" and NS.CanPress and not NS.CanPress(r.id) or nil
            if pick.box and w.recharging then
                r.status, r.statusTone = "Pressed at " .. NS.Clock(w.recharging) .. ", recharging at " .. NS.Clock(w.t), "gold"
            elseif pick.box then
                r.status, r.statusTone = TimelineWords({ verdict = w.verdict, t = w.press, a = w.a, b = w.b,
                    inside = w.inside, before = w.before, after = w.after, at = w.t }, stop, died)
            elseif w.verdict == "not used" and NS.CanPress and not NS.CanPress(r.id) then
                r.status, r.statusTone = "Not judged", "muted"
            else
                r.status, r.statusTone = TimelineWords(w, stop, died)
            end
            -- and a tank's uptime after it, in the verdict's colour
            if r.upPct then r.status = r.status .. " \194\183 " .. r.upPct .. "% up" end
        end
    end
    -- A ROW WITH SEVERAL WINDOWS GETS A VERDICT COVERING EACH (owner's
    -- Sunday review, item 2: Obsidian Scales read "Not pressed" with a
    -- 3:28 press by its 3:34 box): "1 of 3: not pressed at 1:43 or 2:11,
    -- on time 3:28". The row's count (r.pick: card 2's chip) is unchanged.
    for _, r in ipairs(shown) do
        local words, tone = MultiWords(r)
        if words then
            r.multi = words
            r.status, r.statusTone = words, tone
            if r.upPct then r.status = r.status .. " \194\183 " .. r.upPct .. "% up" end
        end
    end
    table.sort(all, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.id < b.id end)
    local cur
    for _, m in ipairs(all) do
        if cur and m.t - cur.from <= TL_NEAR then
            cur.who[#cur.who + 1] = { id = m.id, pct = m.pct }
            if m.pct > cur.pct then cur.t, cur.pct = m.t, m.pct end
        else
            cur = { t = m.t, pct = m.pct, from = m.t, who = { { id = m.id, pct = m.pct } } }
            out.moments[#out.moments + 1] = cur
        end
    end
    for _, m in ipairs(out.moments) do
        table.sort(m.who, function(a, b) if a.pct ~= b.pct then return a.pct > b.pct end return a.id < b.id end)
        m.from = nil
        -- A TANK'S CHECK OR "!" ONLY FROM ACTIVE TIMES (task 12d follow-up
        -- 2). "Pressed something within 3 s" gave almost every hit a
        -- check for a tank who presses Shield Block every few seconds: a
        -- meaningless check, worse than none. So a check only where a
        -- solid bar (a row with its active time) covers the moment, and
        -- "!" only when every defensive and mitigation row has one and
        -- none covers it. Otherwise up stays nil: the mark and its
        -- tooltip, with no check and no "!".
        if out.tank then
            local covered, allTimed = false, true
            for _, r in ipairs(rows) do
                if TL_GUARDS[r.kind] then
                    if not r.act then allTimed = false end
                    for _, x in ipairs(r.presses) do
                        if r.act and x.t <= m.t and m.t <= (x.a1 or x.t) then covered = true end
                    end
                end
            end
            if covered then m.up = true elseif allTimed then m.up = false end
        end
    end
    return out
end
