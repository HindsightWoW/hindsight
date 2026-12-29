-- Hindsight - build, rotation and death analysis for World of Warcraft
-- Copyright (C) 2026 Psychostep
--
-- This program is free software: you can redistribute it and/or modify it
-- under the terms of the GNU General Public License as published by the
-- Free Software Foundation, either version 3 of the License, or (at your
-- option) any later version. This program is distributed WITHOUT ANY
-- WARRANTY; without even the implied warranty of MERCHANTABILITY or
-- FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License
-- for more details: <https://www.gnu.org/licenses/>.

-- ============================================================
-- Demo mode
-- ============================================================
-- At the start of a season there is nothing to look at: no pulls on the
-- new bosses, and last tier's history does not carry over. Every tab
-- shows an empty state, which makes the addon impossible to evaluate,
-- impossible to screenshot, and impossible to explain to a new user.
--
-- /hind demo synthesises one plausible pull and two deaths built from
-- the reference profile that is actually loaded, so the numbers are
-- internally consistent rather than random. It is held in memory only,
-- the real data is set aside and restored on exit, and the window shows
-- a banner the whole time so nobody can mistake it for their own pull.

local ADDON_NAME, NS = ...

local Call = NS.Call

local saved = nil          -- the player's real data, parked during demo
local variant = nil        -- { content = "raid"|"key", role = "DAMAGER"|"HEALER" }

-- A forced role lets a DPS preview the healer view (and vice versa),
-- which is the only way to screenshot both for a project page without
-- levelling a second character.
local function DemoRole()
    if NS.DemoScene then return NS.DemoScene.role end
    if variant and variant.role then return variant.role end
    return (NS.PlayerRole and NS.PlayerRole()) or "DAMAGER"
end
local function IsKey() return variant and variant.content == "key" end

-- When the raid demo dies on a pull of `dur` seconds (task 10). Deaths in
-- a wipe's last 10 seconds don't count (NS.MATTERED_WIPE_TAIL), so the
-- healer's and tank's raid examples, which have no casting fix to lead
-- with, die well before the end and lead with a real death fix. The
-- damage example keeps its death at the end and leads with its casting.
local function RaidDeathAt(dur)
    if DemoRole() == "DAMAGER" then return dur - 2 end
    return math.floor(dur * 0.75)
end

local function Print(msg)
    if NS.Print then NS.Print(msg) else print("Hindsight: " .. tostring(msg)) end
end

-- Build a pull that AGREES with the loaded reference in most places and
-- diverges in a few, because a demo where everything matches shows none
-- of the product and a demo where nothing matches looks broken.
-- Named so the mechanics track reads as a fight rather than as
-- anonymous marks. Invented names, like every other string in this
-- file; they match the death causes SynthDeaths uses.
local DEMO_MECHANICS = { "Creeping Rot", "Ruinous Collapse", "Caustic Globule" }
-- A key's timeline and death recap use the key's own death cause, never
-- a raid boss's mechanics at a dungeon. No further names are invented:
-- a demo that ends up on the project page must not publish abilities a
-- real dungeon does not have.
local DEMO_KEY_MECHANICS = { "Volatile Detonation" }

-- The demo's cast log: every ability's casts at their own times. An
-- ability cast well under its reference rate (below 70%) is held early and
-- then dropped - its casts sit in the first 55% of the pull - so its "when
-- did it slip" has a clear, believable answer. Everything else is spread
-- evenly, each at its own phase. Returns { at = {...}, id = {...} } sorted
-- by time, the shape the recorder writes (Rotation.lua NoteCast).
local function DemoCastLog(counts, prof, duration)
    local refRate = {}
    for idStr, rate in pairs((prof and prof.cpm) or {}) do
        local id = tonumber(idStr)
        if id then
            local key = (NS.Canon and NS.Canon(id)) or id
            refRate[key] = (refRate[key] or 0) + (tonumber(rate) or 0)
        end
    end
    local mins = duration / 60
    local ev = {}
    local ids = {}
    for key in pairs(counts) do ids[#ids + 1] = key end
    table.sort(ids, function(a, b) return tostring(a) < tostring(b) end)
    for k, key in ipairs(ids) do
        local n = counts[key] or 0
        if type(key) == "number" and n > 0 then
            local expected = (refRate[key] or 0) * mins
            local span = (expected > 0 and n < 0.7 * expected) and duration * 0.55 or duration
            local step = span / n
            local phase = step * ((k % 7) / 7)
            for i = 1, n do
                ev[#ev + 1] = { math.floor(((i - 1) * step + phase + 1) * 10) / 10, key }
            end
        end
    end
    table.sort(ev, function(a, b)
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[2] < b[2]
    end)
    local at, id = {}, {}
    for i, e in ipairs(ev) do at[i], id[i] = e[1], e[2] end
    return { at = at, id = id }
end

local function SynthPull()
    -- The CAST profile: the bucket view the comparison uses. HeroProfile's
    -- first return is the whole field, so on a split fight the pull mixed
    -- both trees' abilities and opened the other tree's way.
    local prof = (NS.CastProfile and (NS.CastProfile()))
        or (NS.HeroProfile and (NS.HeroProfile()))
        or (NS.MyProfile and NS.MyProfile())
    local seq, counts = {}, {}

    if prof and prof.opener then
        for i = 1, math.min(15, #prof.opener) do
            local id = tonumber(prof.opener[i])
            if id then
                -- diverge at two positions: one swap, one off-by-one
                if i == 7 and prof.opener[i + 1] then
                    seq[i] = tonumber(prof.opener[i + 1])
                elseif i == 11 and prof.opener[1] then
                    seq[i] = tonumber(prof.opener[1])
                else
                    seq[i] = id
                end
            end
        end
    end

    -- A key is one continuous recording from timer start to timer stop,
    -- so its duration and cast count dwarf a boss pull's. Using a boss
    -- length for the key demo would understate the thing that makes M+
    -- comparisons different.
    local duration = IsKey() and 1387 or 247
    local mins = duration / 60
    local events = 0
    if prof and prof.cpm then
        -- The demo must not cast spells the character cannot. Writing a
        -- count for EVERY reference id defeated the live path's foreign
        -- quarantine (which needs zero recorded casts to fire), so a
        -- reference artifact - an encounter-granted action, or an id
        -- that resolves to another class's spell name - rendered as a
        -- rotational row. On a real pull that id is quarantined; the
        -- demo exists to preview real pulls, so it plays by the same
        -- rule. Same test the live filter uses: the client's word only.
        local function castable(id)
            -- The SCENE's spellbook. Asking the client made every ability
            -- the logged-in character lacks read 0.0 - 12 of 17 in the
            -- Brewmaster scene on a Mistweaver.
            if NS.DemoScene then return NS.DemoScene.castable[id] == true end
            local ok, known = pcall(IsPlayerSpell, id)
            if ok and known then return true end
            local ok2, known2 = pcall(IsSpellKnown, id)
            if ok2 and known2 then return true end
            -- override spells (Void Blast while Entropic Rift is up)
            -- answer no to both of the above for the very player whose
            -- hero tree grants them
            local ok3, known3 = pcall(IsSpellKnownOrOverridesKnown, id)
            return (ok3 and known3) and true or false
        end
        -- pairs() order is arbitrary, and the under/over skew below
        -- keyed on it - so WHICH abilities the demo flagged changed per
        -- session, and a fringe 2/min ability could take the headline
        -- row. Sort by reference rate so the skewed rows are core
        -- abilities, every time, in every screenshot.
        local list = {}
        for idStr, rate in pairs(prof.cpm) do
            local id = tonumber(idStr)
            if id and rate and rate > 0 and castable(id) then
                list[#list + 1] = { id = id, rate = rate }
            end
        end
        table.sort(list, function(a, b)
            if a.rate ~= b.rate then return a.rate > b.rate end
            return a.id < b.id
        end)
        for idx, e in ipairs(list) do
            -- ~15% more of everything: the multi-target case that the
            -- cast-mix comparison is specifically built to forgive
            -- Canon FIRST. RotationDiff looks up p.counts[Canon(id)],
            -- so writing the raw id left every canonicalised ability
            -- reading 0.0 against a real reference rate - which is
            -- exactly the "Smite 0.0 vs their 12.1" nonsense the demo
            -- was supposed to avoid producing.
            local key = NS.Canon and NS.Canon(e.id) or e.id
            -- 15% more of everything scores a flat 100, because the
            -- cast MIX is unchanged - true, and a useless demo. Skew
            -- two abilities so the panel shows a real comparison.
            local skew = 1.15
            if idx == 2 then skew = 0.55 elseif idx == 3 then skew = 1.9 end
            local n = math.max(1, math.floor(e.rate * mins * skew + 0.5))
            counts[key] = (counts[key] or 0) + n
            events = events + n
        end
    end
    if events == 0 then
        -- no cast data in the reference: still give the tab something
        counts[1] = 40 counts[2] = 22 counts[3] = 18
        events = 80
        seq = { 1, 2, 3, 1, 1, 2, 1, 3, 1, 1, 2, 1, 1, 3, 1 }
    end

    -- Casting RHYTHM is generated from the duration, not from the
    -- reference-derived cast count. Tying them together broke on sparse
    -- profiles: a dungeon reference of ~10 casts/min produced a 3.8s gap
    -- between every cast, so every gap crossed the 2s dead-time
    -- threshold and the timeline rendered as one solid bar. A pause
    -- roughly every 90 seconds, everything else on a believable GCD, and
    -- the whole thing summing exactly to the pull length.
    local gaps, dead = {}, {}
    do
        local longLen = 2.8
        local longs = math.max(2, math.floor(duration / 90 + 0.5))
        local n = math.max(longs + 1,
            math.floor((duration - longs * longLen) / 1.05) + longs)
        local pos = {}
        local placed = 0
        for i = 1, longs do
            local at = math.floor(i * n / (longs + 1) + 0.5)
            if at >= 1 and at <= n and not pos[at] then
                pos[at] = true
                placed = placed + 1
            end
        end
        placed = math.max(1, placed)
        local shortLen = (duration - placed * longLen) / math.max(1, n - placed)
        local at = 0
        for i = 1, n do
            local g = pos[i] and longLen or shortLen
            gaps[i] = g
            at = at + g
            if g > 2.0 then dead[#dead + 1] = { at = at, len = g } end
        end
    end

    -- Healer demo needs healing to exist, or the OVERHEAL card has
    -- nothing to compute and the tab falls back to an empty state.
    local heal
    if DemoRole() == "HEALER" then
        local prof2 = NS.HeroProfile and (NS.HeroProfile())
            or (NS.MyProfile and NS.MyProfile())
        local ref = prof2 and prof2.overheal and prof2.overheal.pct or 0.30
        local total = IsKey() and 41000000 or 7400000
        -- land a little above the reference, so the card shows a real
        -- comparison rather than a perfect match
        local over = math.floor(total * (ref + 0.06))
        -- Waste is assigned to abilities the REFERENCE's overheal table
        -- names, falling back to cpm ids only when the data has no
        -- overheal breakdown. Drawing from cpm in pairs() order handed
        -- the "Most wasted" slot to whatever iterated second - Shadow
        -- Word: Pain, a damage spell, in one screenshot - and changed
        -- per session. Sorted, so the demo is deterministic.
        local pool = {}
        local src = prof2 and prof2.overheal and prof2.overheal.byId
        if src and next(src) then
            for idStr in pairs(src) do pool[#pool + 1] = tonumber(idStr) end
        else
            for idStr in pairs((prof2 and prof2.cpm) or {}) do
                pool[#pool + 1] = tonumber(idStr)
            end
        end
        table.sort(pool)
        local byId = {}
        for i2 = 1, math.min(4, #pool) do
            local id = NS.Canon and NS.Canon(pool[i2]) or pool[i2]
            if id then
                -- one spell carries most of the waste, which is the
                -- actionable half of an overheal number
                byId[id] = { math.floor(total * 0.2),
                             math.floor(over * (i2 == 2 and 0.5 or 0.16)) }
            end
        end
        heal = { total = total - over, over = over, byId = byId }
    end

    local tankRef = (DemoRole() == "TANK")
        and (((NS.HeroProfile and NS.HeroProfile()) or {}).tank) or nil
    local castLog = DemoCastLog(counts, prof, duration)
    -- [B 1.10.3] B11: what-after-what from the demo's own cast order,
    -- counted the way the recorder counts it (one step per pair of
    -- consecutive casts), so the sequence rows have data to compare.
    local trans = {}
    for i = 2, #castLog.id do
        local a, b = castLog.id[i - 1], castLog.id[i]
        trans[a] = trans[a] or {}
        trans[a][b] = (trans[a][b] or 0) + 1
    end
    -- [B 1.10.3] B11: a boss pull carries its difficulty, the reference's
    -- own, as a recorded pull does; without it no row may lead (ruling 1.4
    -- condition 2) and every scene's lead was a count.
    local DIFF = { lfr = 17, normal = 14, heroic = 15, mythic = 16 }
    local diffID = (not IsKey()) and DIFF[tostring(prof and prof.difficulty or ""):lower()] or nil
    return {
        -- Always the SELECTED encounter. Hardcoding a dungeon name meant
        -- the pull claimed one fight while being compared against
        -- another - which raised "reference is from another fight",
        -- emptied the survival tab (no encounter matched by name), and
        -- compared raid cast rates against dungeon ones.
        label = (NS.SelectedEncounter and (NS.SelectedEncounter() or {}).name)
            or (IsKey() and "Mythic+ Key" or "Demo Boss"),
        kind = IsKey() and "key" or "boss",
        started = GetTime() - duration,
        duration = duration,
        activeDuration = duration,
        events = events,
        counts = counts,
        seq = seq,
        gaps = gaps,
        -- A key walks between packs: three out-of-combat stretches before
        -- the boss pulls, each a long gap in casting, so the casting strip
        -- shows travel apart from gaps in a fight.
        dead = IsKey() and (function()
            local d = {}
            for _, sp in ipairs(dead) do d[#d + 1] = sp end
            for _, w in ipairs({ { 160, 24 }, { 605, 30 }, { 1150, 22 } }) do
                d[#d + 1] = { at = w[1], len = w[2] }
            end
            table.sort(d, function(a, b) return a.at < b.at end)
            return d
        end)() or dead,
        ooc = IsKey() and { { 160, 184 }, { 605, 635 }, { 1150, 1172 } } or nil,
        -- THE DEMO HAS TO BE ABLE TO SHOW THE TIMELINE.
        --
        -- Cast offsets and boss-mod mechanics are recorded live, so a
        -- synthetic pull had neither and the PULL TIMELINE panel drew
        -- its "nothing recorded, this fills in from your next pull
        -- onward" empty state. That sentence is correct for a real old
        -- pull and simply wrong in demo mode, where there is no next
        -- pull coming - so the one panel a new user cannot evaluate
        -- was the newest feature in the addon.
        --
        -- Derived from the same clock everything else here uses: casts
        -- spread across the pull at the modelled rate, mechanics on a
        -- slow cadence, and the death where SynthDeaths puts it.
        -- WHICH SPELL, WHEN (Phase C, 2026-09-30): castAt with a parallel
        -- castID, as the live recorder writes them, so the Execution tab can
        -- say when a flagged ability slipped. Evenly spread before, and with
        -- no ids - "which spell" was unanswerable.
        castAt = castLog.at,
        castID = castLog.id,
        trans = trans,
        difficultyID = diffID,
        -- Flat arrays with a parallel name list, exactly as the live
        -- recorder writes them (mechAt / mechName in Rotation.lua). A
        -- list of {at=,name=} tables here drew nothing and threw on the
        -- first arithmetic - the demo's job is to have the shape of
        -- real data, not a convenient one.
        mechAt = (function()
            local m = {}
            for at = 18, duration - 5, 26 do m[#m + 1] = at end
            return m
        end)(),
        mechName = (function()
            local n, i = {}, 0
            for _ = 18, duration - 5, 26 do
                i = i + 1
                local list = IsKey() and DEMO_KEY_MECHANICS or DEMO_MECHANICS
                n[i] = list[((i - 1) % #list) + 1]
            end
            return n
        end)(),
        diedAt = dead and (IsKey() and (duration - 2) or RaidDeathAt(duration)) or nil,
        -- A key's boss pulls, as the recorder marks them (p.encAt/encName,
        -- ENCOUNTER_START inside a key). The demo names no real boss.
        encAt = IsKey() and { 190, 640, 1180 } or nil,
        encName = IsKey() and { "First boss", "Second boss", "Final boss" } or nil,
        -- A death RECORD, as a real pull carries (p.deaths, read by the
        -- comparison and the timeline): the timeline's death tick names
        -- its killer on hover - the same one this scene's Survival shows.
        deaths = dead and { {
            -- A key's death at 10:02, where this scene's Survival puts it
            -- (SynthDeaths, the current run); a raid's at the end of the
            -- pull. The run strip had it at 23:05 - thirteen minutes late.
            t = IsKey() and 602 or RaidDeathAt(duration),
            spellName = IsKey() and "Volatile Detonation" or "Ruinous Collapse",
            cause = IsKey() and "Volatile Detonation" or "Ruinous Collapse",
        } } or nil,
        specKey = NS.CurrentSpecKey and NS.CurrentSpecKey() or "demo",
        buildKey = NS.CurrentBuildKey and NS.CurrentBuildKey() or nil,
        heroName = NS.CurrentHeroTree and select(2, NS.CurrentHeroTree()) or nil,
        stamp = (GetTime and GetTime()) or 0,
        role = DemoRole(),
        heal = heal,
        demo = true,
        -- A TANK'S PULL (Phase C): uptime per mitigation button and the
        -- damage meter's totals, shaped as the recorder writes them
        -- (Mitigation.lua, ReadDamageMeter), built from the reference's own
        -- baselines. The story: Shuffle dropped (86% of the field's uptime
        -- ratio), a little less healed back, a little more taken.
        mitigation = tankRef and (function()
            local m = {}
            for bid, ref in pairs(tankRef.mitigation or {}) do
                local rp = tonumber(ref and ref.pct) or 0.9
                m[tostring(bid)] = math.floor(rp * 0.87 * 1000) / 1000
            end
            return next(m) and m or nil
        end)() or nil,
        mitigationSeconds = tankRef and duration or nil,
        -- The damage meter as the recorder saves it: a tank's totals, and
        -- for everyone the damage taken per ability (1.9.1, Survival's WHAT
        -- HIT YOU). The demo's abilities have no real spell ids, so each
        -- entry carries its name; the game's avoidable/deadly flags as the
        -- meter gives them.
        dm = (function()
            local d = {}
            if tankRef and tankRef.dtps then
                local tps = tankRef.dtps * 1.09
                local taken = tps * duration
                local sh = tonumber(tankRef.selfHealing and tankRef.selfHealing.pct) or 0.45
                d.taken, d.takenPerSec, d.healing = taken, tps, taken * sh * 0.85
            end
            d.takenSpells = IsKey() and {
                [-1] = { amount = 2600000, name = "Volatile Detonation", avoidable = true, deadly = true },
                [-2] = { amount = 1900000, name = "Melee" },
                [-3] = { amount = 700000, name = "Rending Bite" },
            } or {
                [-1] = { amount = 1310000, name = "Ruinous Collapse", avoidable = true, deadly = true },
                [-2] = { amount = 820000, name = "Creeping Rot" },
                [-3] = { amount = 610000, name = "Caustic Globule", avoidable = true },
                [-4] = { amount = 450000, name = "Melee" },
            }
            return d
        end)(),
    }
end

-- Two deaths on the same ability, so the SURVIVAL tab has a recurring
-- pattern to cluster rather than a single unexplained event.
local function SynthDeaths(encName)
    local now = time()
    -- Borrow a real spell id from the loaded profile so the chart draws
    -- actual icons instead of the letter fallback. The name stays
    -- fictional; only the artwork is borrowed.
    -- The CAST profile: the bucket view the comparison uses. HeroProfile's
    -- first return is the whole field, so on a split fight the pull mixed
    -- both trees' abilities and opened the other tree's way.
    local prof = (NS.CastProfile and (NS.CastProfile()))
        or (NS.HeroProfile and (NS.HeroProfile()))
        or (NS.MyProfile and NS.MyProfile())
    local sid = prof and prof.opener and tonumber(prof.opener[1]) or 1221781
    local sid2 = prof and prof.opener and tonumber(prof.opener[3]) or sid

    -- real defensives for the class actually being played
    local MM = NS.MM
    local defNames, defTools = {}, {}
    -- [B 1.10.3] B11: the SCENE's class (every scene is a Monk), not the
    -- logged-in character's: a Priest saw Dispersion on a Brewmaster.
    local preset = (MM and MM.ClassPresetList
        and MM.ClassPresetList(NS.DemoScene and "MONK" or nil)) or {}
    for i = 1, math.min(2, #preset) do
        local nm = NS.SpellName and NS.SpellName(preset[i])
        if nm then
            defNames[#defNames + 1] = nm
            defTools[#defTools + 1] = { name = nm, kind = "spell",
                                        sid = preset[i],
                                        icon = NS.SpellTexture
                                            and NS.SpellTexture(preset[i]) or nil,
                                        ready = (i == 1), derived = (i == 1),
                                        remain = (i ~= 1) and 42 or nil }
        end
    end
    if #defTools == 0 then
        -- Name lookup failed (spell cache cold). Still carry the id, or
        -- the row renders a question mark with no tooltip - which is the
        -- exact failure this fallback is supposed to avoid.
        if preset[1] then
            local label = "Defensive"
            defTools[1] = { name = label, kind = "spell", sid = preset[1],
                            icon = NS.SpellTexture and NS.SpellTexture(preset[1])
                                or nil,
                            ready = true, derived = true }
            defNames[1] = label
        else
            local iid = (MythicMirrorCharDB and MythicMirrorCharDB.defItems
                and MythicMirrorCharDB.defItems[1]) or 5512
            defTools[1] = { name = "Healthstone", kind = "item", iid = iid,
                            ready = true }
            defNames[1] = "Healthstone"
        end
    end
    local function death(t, amt, over)
        return {
            t = t,
            cause = IsKey() and ("Volatile Detonation (" .. encName .. ")")
                or ("Ruinous Collapse (" .. encName .. ")"),
            spellName = IsKey() and "Volatile Detonation" or "Ruinous Collapse",
            causeID = sid,
            amount = amt,
            overkill = over,
            blizzAvoidable = true,
            availChecked = true,
            -- Pull the defensives from THIS character's class presets.
            -- Hardcoding Warlock cooldowns showed "Unending Resolve" to a
            -- Shadow Priest, which any raider spots instantly - and demo
            -- mode is exactly what ends up on the project page.
            avail = defNames[1] and { defNames[1] } or {},
            tools = defTools,
            -- max health, saved with a real death (Dec 29): the hits'
            -- bars are each one's health as a share of it
            maxHp = math.floor(amt * 1.2),
            recap = IsKey() and {
                { name = "Melee", amt = math.floor(amt * 0.04),
                  ts = 100.0, hp = math.floor(amt * 1.09 - (over or 0)), school = 1, src = encName },
                { name = "Melee", amt = math.floor(amt * 0.05),
                  ts = 101.2, hp = math.floor(amt * 1.05 - (over or 0)), school = 1, src = encName },
                { name = "Volatile Detonation", sid = sid, amt = amt, ts = 102.4, hp = amt - (over or 0),
                  over = over, av = true, school = 1, src = encName },
            } or {
                { name = "Creeping Rot", sid = sid2, amt = math.floor(amt * 0.04),
                  ts = 100.0, hp = math.floor(amt * 1.09 - (over or 0)), school = 32, src = encName },
                { name = "Creeping Rot", sid = sid2, amt = math.floor(amt * 0.05),
                  ts = 101.2, hp = math.floor(amt * 1.05 - (over or 0)), school = 32, src = encName },
                { name = "Ruinous Collapse", sid = sid, amt = amt, ts = 102.4, hp = amt - (over or 0),
                  over = over, av = true, school = 1, src = encName },
            },
            demo = true,
        }
    end
    -- A DEMO PULL MUST HAVE THE SHAPE OF A REAL ONE.
    --
    -- MM_Core writes `duration` and a `date` of "%Y-%m-%d %H:%M"; these
    -- carried `dur` and a bare date, so every panel that reads a pull
    -- had to know about two spellings and none of them knew about both.
    -- Recent Pulls read `duration` and printed 0:00 for all three;
    -- Pull By Pull read `duration` and printed the dot placeholder; the
    -- prog strip read `dur or duration` and was the only one right. The
    -- fix belongs in the writer - one shape, and the readers stop
    -- needing to agree about anything.
    --
    -- `dur` is kept alongside it: the strip reads it first and pulls
    -- recorded by older builds still carry it.
    local function pull(ago, secs, ok, deaths)
        return {
            date = date("%Y-%m-%d %H:%M", now - ago),
            ts = now - ago,
            duration = secs,
            dur = secs,
            success = ok,
            deaths = deaths,
        }
    end
    if IsKey() then
        -- keys are timed runs, and most of them are completed
        return {
            pull(7200, 1502, true, { death(624, 980000, 90000) }),
            pull(4000, 1441, true, {}),
            pull(1500, 1387, true, { death(602, 1310000, 410000) }),
        }
    end
    return {
        pull(900, 214, false, { death(DemoRole() == "DAMAGER" and 214 or RaidDeathAt(214), 1180000, 240000) }),
        pull(600, 231, false, {}),
        pull(300, 247, false, { death(DemoRole() == "DAMAGER" and 247 or RaidDeathAt(247), 1310000, 410000) }),
    }
end

function NS.DemoActive() return saved ~= nil end

-- The synthetic pull is generated from the reference profile of whatever
-- encounter was selected at the time. Change the dropdown and that pull
-- is suddenly being compared against a different profile - a raid boss's
-- cast rates against a dungeon's, which reads as a 12x discrepancy the
-- user has no way to explain. Rebuild instead.
-- One run record for both paths that build it (DemoOn, DemoRebuild),
-- shaped like a run the recorder writes (MM_Core EndRun): a result of
-- timed/depleted/abandoned, the run time against the dungeon's timer,
-- party deaths and time lost. It was level 12 against a reference of keys
-- 19-21, and 26:00 against a 23:07 pull.
local function DemoRun(encName, deaths)
    local kp = (NS.HeroProfile and NS.HeroProfile()) or {}
    local ks = kp.keystone
    local lvl = (ks and ks.min and ks.max) and math.floor((ks.min + ks.max) / 2) or 20
    local pullDur = (HindsightCharDB.lastPull or {}).duration or 1387
    return {
        name = encName,
        timeLimit = 1980,
        runs = { { deaths = deaths, level = lvl, status = "timed", timed = true,
                   timeSec = pullDur, duration = pullDur,
                   partyDeaths = 5, timeLost = 75, at = time() } },
    }
end

function NS.DemoRebuild()
    if not saved then return end
    local demoSel = NS.SelectedEncounter and NS.SelectedEncounter() or {}
    local encName = demoSel.name
        or (IsKey() and "Mythic+ Key" or "Demo Boss")
    -- The encounter key must be shaped like the keys the SURVIVAL tab
    -- actually scans. SelectedDeathKey resolves raid history by the
    -- "<encounterID>-<difficulty>" prefix, so a bare "demo-0" was
    -- invisible to it and /hind demo showed NOTHING RECORDED YET on the
    -- one tab demo exists to sell. "<encounterID>-demo" matches the
    -- prefix, wins the newest-pull tiebreak because the synthetic pulls
    -- are stamped with the current clock, and vanishes with the rest of
    -- the parked table on exit. The dungeon side keeps "demo-0": runs
    -- are matched by lastRunKey plus stored name, which already works.
    local encKey = tostring(demoSel.id or "demo") .. "-demo"
    HindsightCharDB.lastPull = SynthPull()
    local demoEnc = {}
    for k, v in pairs(saved.encounters) do demoEnc[k] = v end
    demoEnc[encKey] = { name = encName, pulls = SynthDeaths(encName) }
    MythicMirrorCharDB.encounters = demoEnc

    -- Dungeon deaths live in hist.runs, boss deaths in hist.encounters,
    -- and demo only ever wrote the second - so "/hind demo key" showed
    -- an empty SURVIVAL tab while "/hind demo" showed a full one. The
    -- third time this asymmetry has produced a bug, and the first where
    -- it made the addon look broken to anyone evaluating it, since demo
    -- is what a new user runs before recording anything.
    local demoRuns = {}
    for k, v in pairs(saved.runs or {}) do demoRuns[k] = v end
    if IsKey() then
        local pulls = SynthDeaths(encName)
        local deaths = {}
        for _, p in ipairs(pulls) do
            for _, dth in ipairs(p.deaths or {}) do
                deaths[#deaths + 1] = dth
            end
        end
        demoRuns["demo-0"] = DemoRun(encName, deaths)
    end
    MythicMirrorCharDB.runs = demoRuns
    -- BOTH summary keys, not just the run one. lastRunKey was set here
    -- and lastKey was left alone, so the raid demo drew its headline
    -- tiles from the player's REAL encounter history while the pull
    -- list below came from the demo - one screen, two sources, reading
    -- as a flat contradiction ("0 YOUR DEATHS" above a list of two).
    if NS.MM then
        NS.MM.lastKey = encKey
        NS.MM.lastRunKey = IsKey() and "demo-0" or nil
    end
    if NS.InvalidateDiff then NS.InvalidateDiff("demo rebuild") end
end

-- The variant and the selected encounter have to agree. A key demo on a
-- raid boss produced a 23-minute "keystone" on Chimaerus; a raid demo on
-- a dungeon produced a 4-minute boss pull with 19 casts, because dungeon
-- reference rates are per-run and far lower. Pick an encounter of the
-- right kind, and put the player's own choice back on exit.
local function PickEncounter(wantKind)
    local sel = NS.SelectedEncounter and NS.SelectedEncounter()
    if sel and (sel.kind or "raid") == wantKind then return nil end
    local best
    for _, e in ipairs((NS.Encounters and NS.Encounters()) or {}) do
        if (e.kind or "raid") == wantKind then
            -- prefer the one with the most reference profiles behind it
            if not best or (e.count or 0) > (best.count or 0) then best = e end
        end
    end
    return best
end

-- ============================================================
-- SCENES: one class in all three roles, frozen (DemoData.lua)
-- ============================================================
--
-- /hind demo tank | dps | healer [key] shows Brewmaster, Windwalker or
-- Mistweaver Monk on Sszorak (or Altar of Fangs with "key"), from a
-- reference FROZEN in DemoData.lua. Every number is the same on any
-- character and before and after a data rerun, so two screenshots of
-- one scene differ only where the UI changed.
--
-- While a scene is on, NS.DemoScene answers the questions the client
-- normally answers - spec, role, hero tree, talents, which spells are
-- pressable - and every resolver checks it first. Outside demo it is
-- nil and nothing changes. Everything a scene installs is recorded and
-- put back exactly on exit.

local SCENE_FOR_ROLE = { TANK = "tank", HEALER = "healer", DAMAGER = "dps" }
local sceneSaved = nil

local function DeepCopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = DeepCopy(x) end
    return out
end

local function EntryOf(nodeKey)
    -- Reference node histograms key "124805" or "124805:2" (entry:rank).
    local e = tostring(nodeKey):match("^(%d+)")
    return e and tonumber(e)
end

-- The scene's loadout: the reference's own top build for this hero tree,
-- with the two most-taken class/spec talents removed and two rarely
-- taken ones added, so the Build tab has real "missed" and "unique"
-- choices to show. Deterministic: ties break on entry id.
local function BuildLoadout(scene, prof, bucket, talents)
    local build = (bucket and bucket.topBuild) or prof.topBuild or {}
    local samples = (bucket and bucket.samples) or prof.samples or 1
    local counts = {}
    for k, n in pairs((bucket and bucket.nodes) or prof.nodes or {}) do
        local e = EntryOf(k)
        if e then counts[e] = math.max(counts[e] or 0, tonumber(n) or 0) end
    end
    local chosen, order, usedNode = {}, {}, {}
    for _, b in ipairs(build) do
        local t = b.e and talents[b.e]
        if t and (t.sub == 0 or t.sub == scene.heroTree) then
            chosen[b.e] = b.r or 1
            order[#order + 1] = b.e
            usedNode[t.node] = true
        end
    end
    -- NEVER DROP A TALENT THE PULL CASTS (2026-09-29). The two most-taken
    -- talents on Brewmaster are Breath of Fire and Purifying Brew, so the
    -- Build tab said "you missed Breath of Fire" above a pull casting it
    -- 12.4 a minute. Only talents whose spell the scene's reference does
    -- not cast - passives and upgrades - are dropped.
    local castIds = {}
    for id in pairs((bucket and bucket.cpm) or {}) do castIds[tonumber(id)] = true end
    for id in pairs(prof.cpm or {}) do castIds[tonumber(id)] = true end
    -- BY NAME TOO (2026-09-30): the Gift of the Ox talent is 124502 and
    -- its orbs are cast as 124503 and 124506, so an id check dropped the
    -- talent and the pull then cast it - "missed Gift of the Ox" above
    -- "Cast Gift of the Ox more". A talent sharing a name with anything the
    -- reference casts is a button, and is never dropped.
    local castNames = {}
    for id in pairs(castIds) do
        local nm = NS.SpellName and NS.SpellName(id)
        if nm then castNames[nm] = true end
    end
    local common, rare = {}, {}
    for _, e in ipairs(order) do
        if talents[e].sub == 0 and (counts[e] or 0) >= 0.8 * samples
           and not castIds[talents[e].spell]
           and not castNames[talents[e].name] then
            common[#common + 1] = e
        end
    end
    for e, n in pairs(counts) do
        local t = talents[e]
        if t and t.sub == 0 and not chosen[e] and not usedNode[t.node]
           and n > 0 and n <= 0.2 * samples
           and (t.spec == 0 or t.spec == scene.specID) then
            rare[#rare + 1] = e
        end
    end
    table.sort(common, function(a, b)
        if counts[a] ~= counts[b] then return counts[a] > counts[b] end
        return a < b end)
    table.sort(rare, function(a, b)
        if counts[a] ~= counts[b] then return counts[a] < counts[b] end
        return a < b end)
    for i = 1, math.min(2, #common) do chosen[common[i]] = nil end
    for i = 1, math.min(2, #rare) do
        chosen[rare[i]] = 1
        usedNode[talents[rare[i]].node] = true
    end
    local out = { nodes = {}, entries = {}, spells = {}, nodeList = {},
                  entryList = {}, spellList = {}, granted = 0 }
    local ids = {}
    for e in pairs(chosen) do ids[#ids + 1] = e end
    table.sort(ids)
    for _, e in ipairs(ids) do
        local t, r = talents[e], chosen[e]
        out.nodes[t.node] = r
        out.nodeList[#out.nodeList + 1] = t.node
        out.entries[e] = r
        out.entryList[#out.entryList + 1] = e
        if t.spell and t.spell > 0 then
            out.spells[t.spell] = r
            out.spellList[#out.spellList + 1] = t.spell
        end
    end
    return out
end

local function RealSpecID()
    -- The CLIENT's spec, deliberately not ResolveSpecKey: that answers
    -- with the scene while one is on.
    local idx = Call(GetSpecialization)
    return idx and (Call(GetSpecializationInfo, idx))
end

local function InstallScene(sceneName, content)
    local D = NS.DemoData
    local scene = D and D.scenes and D.scenes[sceneName]
    local enc = D and D.encounters and D.encounters[content == "key" and "key" or "raid"]
    if not (scene and enc) then return false end
    NS.Reference = NS.Reference or {}
    NS.Reference.__byEncounter = NS.Reference.__byEncounter or {}
    NS.Reference.__contextual = NS.Reference.__contextual or {}
    NS.ReferenceMeta = NS.ReferenceMeta or {}
    NS.ReferenceMeta.spellRelations = NS.ReferenceMeta.spellRelations or {}
    local byEnc = NS.Reference.__byEncounter
    local key = scene.specKey
    sceneSaved = {
        encExisted = byEnc[enc.id] ~= nil,
        encID = enc.id, key = key,
        profile = byEnc[enc.id] and byEnc[enc.id][key],
        contextual = NS.Reference.__contextual[key],
        relations = NS.ReferenceMeta.spellRelations[key],
        heroOverride = NS.HeroTreeOverride,
        heroOverrideName = NS.HeroTreeOverrideName,
    }
    if not byEnc[enc.id] then byEnc[enc.id] = DeepCopy(enc.header) end
    byEnc[enc.id][key] = DeepCopy(enc.profiles[key])
    NS.Reference.__contextual[key] = DeepCopy(D.contextual[key])
    NS.ReferenceMeta.spellRelations[key] = DeepCopy(D.relations[key])
    HindsightDB.encounter = enc.id

    local names = {}
    for e, t in pairs(D.talents) do
        names[e] = { name = t.name, spellID = t.spell, nodeID = t.node,
                     icon = (NS.SpellTexture and t.spell > 0)
                            and NS.SpellTexture(t.spell) or nil }
    end
    -- select(2, ...): "UnitClass and UnitClass(...)" would keep only the
    -- first return value (harness_truncation), so classFile was nil and
    -- every character read as not-a-Monk.
    local classFile = select(2, Call(UnitClass, "player"))
    -- THE TREE MOST OF THIS FIELD PLAYS. In Altar of Fangs 25 of 26
    -- Brewmasters play Master of Harmony; pinning Shado-Pan there made
    -- every majority hero talent read "missed" (17 of them). The pinned
    -- tree only breaks a tie.
    local heroTree = scene.heroTree
    local best = -1
    for sub, n in pairs(enc.profiles[key].heroPopulation or {}) do
        sub, n = tonumber(sub), tonumber(n) or 0
        if sub and (n > best or (n == best and sub == scene.heroTree)) then
            heroTree, best = sub, n
        end
    end
    local heroName = (D.heroNames and D.heroNames[heroTree]) or scene.heroName
    NS.DemoScene = {
        name = sceneName, content = content == "key" and "key" or "raid",
        specKey = key, specID = scene.specID, role = scene.role,
        heroTree = heroTree, heroName = heroName,
        specName = key:match(":(.+)$") .. " Monk",
        encounterName = enc.header.__name,
        names = names, castable = {},
        heroEntries = {}, allHeroEntries = {},
        noTree = not (classFile == "MONK" and RealSpecID() == scene.specID),
        frozen = D.frozen,
    }
    for e, t in pairs(D.talents) do
        if t.sub and t.sub ~= 0 then
            NS.DemoScene.allHeroEntries[e] = true
            if t.sub == heroTree then NS.DemoScene.heroEntries[e] = true end
        end
    end
    NS.HeroTreeOverride, NS.HeroTreeOverrideName = heroTree, heroName
    NS._names, NS._treeMap, NS._role, NS._activeSubFor = nil, nil, nil, nil
    if NS.CanonReset then NS.CanonReset() end

    local prof, _, _, bucket = NS.HeroProfile()
    prof = prof or byEnc[enc.id][key]
    for id in pairs(prof.cpm or {}) do NS.DemoScene.castable[tonumber(id)] = true end
    for id in pairs((bucket and bucket.cpm) or {}) do
        NS.DemoScene.castable[tonumber(id)] = true
    end
    NS.DemoScene.myTalents = BuildLoadout(
        { heroTree = heroTree, specID = scene.specID }, prof, bucket, D.talents)
    for sid in pairs(NS.DemoScene.myTalents.spells) do NS.DemoScene.castable[sid] = true end
    if NS.RegisterShippedRelations then pcall(NS.RegisterShippedRelations) end
    return true
end

local function RemoveScene()
    if not sceneSaved then NS.DemoScene = nil return end
    local byEnc = NS.Reference.__byEncounter
    local s = sceneSaved
    if not s.encExisted then
        byEnc[s.encID] = nil
    elseif byEnc[s.encID] then
        byEnc[s.encID][s.key] = s.profile
    end
    NS.Reference.__contextual[s.key] = s.contextual
    NS.ReferenceMeta.spellRelations[s.key] = s.relations
    NS.HeroTreeOverride, NS.HeroTreeOverrideName = s.heroOverride, s.heroOverrideName
    NS.DemoScene = nil
    sceneSaved = nil
    NS._names, NS._treeMap, NS._role, NS._activeSubFor = nil, nil, nil, nil
    if NS.CanonReset then NS.CanonReset() end
    if NS.RegisterShippedRelations then pcall(NS.RegisterShippedRelations) end
end

function NS.DemoLabel()
    local sc = NS.DemoScene
    if not sc then return nil end
    return string.format("DEMO - %s, %s, on %s", sc.specName, sc.heroName,
        sc.encounterName or "?")
end

function NS.DemoOn(content, role)

    if saved then Print("Demo mode is already on. /hind demo off to exit.") return end
    variant = {
        content = (content == "key") and "key" or "raid",
        role = role,
    }

    HindsightCharDB = HindsightCharDB or {}
    HindsightDB = HindsightDB or {}
    MythicMirrorCharDB = MythicMirrorCharDB or {}
    MythicMirrorCharDB.encounters = MythicMirrorCharDB.encounters or {}

    -- park the real data; nothing here is written to disk as demo
    -- Park EVERYTHING the tabs read, not just the pull and the
    -- encounters. The session log and the streak counter live elsewhere,
    -- so demo showed "7 pulls tonight" and a best clean streak of 5
    -- against three synthetic pulls - real numbers leaking into fake
    -- ones, which is the one thing a demo must never do.
    saved = {
        encounter = HindsightDB.encounter,
        lastPull = HindsightCharDB.lastPull,
        encounters = MythicMirrorCharDB.encounters,
        -- Park runs too. Demo now WRITES this table for key mode, and
        -- anything demo writes it must be able to give back - without
        -- this line, running /hind demo key would replace a character's
        -- real dungeon death history with three synthetic deaths and
        -- never restore it. Losing a user's data to a preview is worse
        -- than any empty panel.
        runs = MythicMirrorCharDB.runs,
        sessionLog = MythicMirrorCharDB.sessionLog,
        streak = MythicMirrorCharDB.streak,
    }

    -- switch to an encounter of the right kind BEFORE synthesising, so
    -- the pull is generated from the profile it will be compared against
    -- The scene for the asked role (or the player's own role when none
    -- was asked): frozen Monk data, the same on every character.
    local wantRole = role or (NS.PlayerRole and NS.PlayerRole()) or "DAMAGER"
    if not InstallScene(SCENE_FOR_ROLE[wantRole] or "dps", variant.content) then
        -- No DemoData shipped: the old behaviour, from the loaded reference.
        local pick = PickEncounter(IsKey() and "dungeon" or "raid")
        if pick then
            HindsightDB.encounter = pick.id
            if NS._treeMap ~= nil then NS._treeMap = nil end
        end
    end
    local demoSel = NS.SelectedEncounter and NS.SelectedEncounter() or {}
    local encName = demoSel.name
        or (IsKey() and "Mythic+ Key" or "Demo Boss")

    HindsightCharDB.lastPull = SynthPull()

    -- "<encounterID>-demo", not "demo-0": the raid lookup scans keys by
    -- encounter-id prefix (see the comment in DemoRebuild, which shares
    -- this shape). A bare "demo-0" was unreachable and the raid demo's
    -- SURVIVAL tab drew its empty state.
    local encKey = tostring(demoSel.id or "demo") .. "-demo"
    local demoEnc = {}
    for k, v in pairs(saved.encounters) do demoEnc[k] = v end
    local demoPulls = SynthDeaths(encName)
    demoEnc[encKey] = { name = encName, pulls = demoPulls }
    MythicMirrorCharDB.encounters = demoEnc

    -- Dungeon deaths live in hist.runs, boss deaths in hist.encounters.
    -- Demo wrote only the second, so "/hind demo key" showed an empty
    -- SURVIVAL tab - the mode a new user is most likely to try, on the
    -- tab most likely to sell them the addon. Third time this
    -- asymmetry has caused a bug.
    local demoRuns = {}
    for k, v in pairs(saved.runs or {}) do demoRuns[k] = v end
    if IsKey() then
        local deaths = {}
        for _, p in ipairs(demoPulls) do
            for _, dth in ipairs(p.deaths or {}) do
                deaths[#deaths + 1] = dth
            end
        end
        demoRuns["demo-0"] = DemoRun(encName, deaths)
        if NS.MM then NS.MM.lastRunKey = "demo-0" end
    end
    MythicMirrorCharDB.runs = demoRuns
    -- The encounter summary key too, for the same reason: without it the
    -- raid demo's headline tiles came from the player's real history.
    if NS.MM then
        saved.lastKey = NS.MM.lastKey
        saved.lastRunKey = saved.lastRunKey or NS.MM.lastRunKey
        NS.MM.lastKey = encKey
    end

    -- a session that matches the three pulls being shown
    local nowT = time()
    MythicMirrorCharDB.sessionLog = {
        { ts = nowT - 900, endTs = nowT - 686, dur = 214 },
        { ts = nowT - 600, endTs = nowT - 369, dur = 231 },
        { ts = nowT - 300, endTs = nowT - 53,  dur = 247 },
    }
    MythicMirrorCharDB.streak = { current = 0, record = 1 }

    NS.demo = true
    NS.demoRole = DemoRole()
    if NS.InvalidateDiff then NS.InvalidateDiff("demo on") end
    if NS.Refresh then NS.Refresh() end
    Print((NS.DemoLabel and NS.DemoLabel() or "Demo mode ON")
        .. (IsKey() and " (whole key, trash included)" or "")
        .. ". Frozen sample data - the same on every character. Nothing is saved.")
    Print("/hind demo tank | dps | healer, add key for a dungeon.")
    Print("/hind demo off to return to your own data.")
end

function NS.DemoOff()
    if not saved then Print("Demo mode is not on.") return end
    HindsightDB.encounter = saved.encounter
    NS._treeMap = nil
    HindsightCharDB.lastPull = saved.lastPull
    MythicMirrorCharDB.encounters = saved.encounters
    MythicMirrorCharDB.runs = saved.runs
    MythicMirrorCharDB.sessionLog = saved.sessionLog
    MythicMirrorCharDB.streak = saved.streak
    -- Demo repoints both summary keys, so both must be handed back.
    -- Anything demo writes it has to give back: a preview that leaves
    -- the panel pointing at deleted demo data is worse than no preview.
    if NS.MM then
        NS.MM.lastKey = saved.lastKey
        NS.MM.lastRunKey = saved.lastRunKey
    end
    RemoveScene()
    saved = nil
    variant = nil
    NS.demo, NS.demoRole = nil, nil
    if NS.InvalidateDiff then NS.InvalidateDiff("demo off") end
    if NS.Refresh then NS.Refresh() end
    Print("Demo mode OFF - back to your own data.")
end

-- /hind demo [raid|key|dungeon|m+] [dps|healer]
-- Both optional: content defaults to raid, role to whatever you play.
function NS.DemoToggle(arg)
    arg = tostring(arg or ""):lower()
    if arg:find("off") then return NS.DemoOff() end

    local content = (arg:find("key") or arg:find("dungeon") or arg:find("m%+"))
        and "key" or "raid"
    local role
    if arg:find("heal") then role = "HEALER"
    elseif arg:find("tank") then role = "TANK"
    elseif arg:find("dps") or arg:find("damage") then role = "DAMAGER" end

    -- Re-running with different arguments should switch variant rather
    -- than silently toggling off, which is what you want when you are
    -- cycling through all four for screenshots.
    local switching = saved and (arg:find("key") or arg:find("raid")
        or arg:find("heal") or arg:find("dps") or arg:find("tank")
        or arg:find("dungeon"))
    if switching then NS.DemoOff() end
    if saved then return NS.DemoOff() end
    return NS.DemoOn(content, role)
end

-- Demo data must never survive a session. If the player reloads or logs
-- out mid-demo, the parked real data would otherwise be lost and the
-- synthetic pull would look like theirs.
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGOUT")
f:SetScript("OnEvent", function()
    if saved then NS.DemoOff() end
end)
