-- MythicMirror Core.lua (v0.5 — Midnight-legal)
-- Own deaths: PLAYER_DEAD + Death Recap (cause, when readable).
-- Group deaths: alive/dead state polling — roster metadata, not combat
-- data, so it works without the combat log. Cause-of-death for others
-- is not knowable in-game; that lives in the external log analyzer.

local ADDON_NAME, ROOT = ...

local function StandaloneLoaded()
    local fn = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if type(fn) ~= "function" then return false end
    local ok, loaded = pcall(fn, "MythicMirror")
    return ok and loaded and true or false
end
-- MythicMirror runs inside Hindsight under its own namespace, so both
-- halves keep their own function names and neither can shadow the other.
ROOT.MM = ROOT.MM or {}
local NS = ROOT.MM
NS.ROOT = ROOT
-- The TOC is the single source of truth for the shipped version.
-- This was a hardcoded "0.10.0" against a 0.9.11 TOC, so any client
-- where the metadata read failed reported a version that has never
-- been released - and /hind version, /mm version and debug output are
-- exactly what a bug report is built from. A fallback that cannot be
-- mistaken for a real version is worth more than a plausible one.
NS.VERSION = "unknown"
pcall(function()
    local v = C_AddOns and C_AddOns.GetAddOnMetadata
        and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")
    if v and v ~= "" then NS.VERSION = v end
end)

function NS.FormatNum(n)
    if not n then return "?" end
    if n >= 1e6 then return string.format("%.1fM", n / 1e6) end
    if n >= 1e3 then return string.format("%.0fK", n / 1e3) end
    return tostring(n)
end

-- ============================================================
-- Secret-safety helpers
-- ============================================================

-- Single source of truth for where history lives.
function NS.Hist()
    MythicMirrorCharDB = MythicMirrorCharDB or {}
    local C = MythicMirrorCharDB
    C.encounters = C.encounters or {}
    C.runs = C.runs or {}
    C.sessionLog = C.sessionLog or {}
    return C
end

function NS.SafeCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d = pcall(fn, ...)
    if not ok then return nil end
    if issecretvalue then
        if a ~= nil and issecretvalue(a) then return nil end
        if b ~= nil and issecretvalue(b) then b = nil end
        if c ~= nil and issecretvalue(c) then c = nil end
        if d ~= nil and issecretvalue(d) then d = nil end
    end
    return a, b, c, d
end

-- chat says "Hindsight:" everywhere, never "MythicMirror:" (owner, Dec 28)
local function Print(msg)
    print("|cff7a5af8Hindsight|r: " .. tostring(msg))
end
NS.Print = Print

-- ---- how much this addon talks -------------------------------------
--
-- It announced every pull start, every pull end, every wipe, every M+
-- start and finish, plus missing flask and food warnings - six to eight
-- lines a pull, in a chat frame the player is also using to raid. On a
-- progression night that is hundreds of lines, and none of them are
-- things the player asked for: the panel already holds all of it.
--
-- Three levels, quiet by default:
--   "quiet"   errors and answers to commands only
--   "normal"  plus the result of a pull, once
--   "verbose" everything, which is what shipped before this
--
-- The rule for choosing: if the player did not type a command and
-- nothing is broken, it belongs in the panel, not the chat frame.
function NS.ChatLevel()
    local db = HindsightDB
    local v = db and db.chatLevel
    if v == "normal" or v == "verbose" or v == "quiet" then return v end
    return "quiet"
end

local CHAT_RANK = { quiet = 1, normal = 2, verbose = 3 }
-- Says something only if the player has asked for that much noise.
-- `need` is the level at which this message becomes worth printing.
local function Note(msg, need)
    local have = CHAT_RANK[NS.ChatLevel()] or 1
    if have >= (CHAT_RANK[need or "normal"] or 2) then Print(msg) end
end
NS.Note = Note


-- "Spell (Source)" unless the source IS the spell name - a shroom named
-- Bursting Shroom casting Bursting Shroom rendered as
-- "Bursting Shroom (Bursting Shroom)" on every card.
local function CauseLabel(nm, src)
    if not nm then return src end
    if src and src ~= "" and src:lower() ~= nm:lower() then
        return nm .. " (" .. src .. ")"
    end
    return nm
end

-- Names may or may not carry a realm suffix depending on the API and
-- the group; compare on the base name, case-insensitively.
function NS.BaseName(n)
    if type(n) ~= "string" then return nil end
    return (n:gsub("%-.*", "")):lower()
end
-- Your own base name: deaths that mattered leave your entry out of the
-- group's death list by it (MM_Analysis).
function NS.PlayerBaseName()
    return NS.BaseName(NS.SafeCall(UnitName, "player"))
end

-- Ignore list: self-damage, talent backlash, anything the player
-- decides is noise. Right-click an icon on the card, or /mmdebug ignore.
function NS.IsIgnored(sid)
    if not sid then return false end
    local s = MythicMirrorDB and MythicMirrorDB.settings
    return (s and s.ignored and s.ignored[sid]) and true or false
end

-- What killed you is the biggest hit you took, not the last event in
-- the window. A raidwide DoT ticking after a laser lands would
-- otherwise be blamed for the kill. Returns the cause plus, when they
-- differ, the ability that kept ticking afterwards.
function NS.PickCause(tl)
    if not tl or #tl == 0 then return nil end

    local eligible = {}
    for i, e in ipairs(tl) do
        if not e.mine and not NS.IsIgnored(e.sid) then
            eligible[#eligible + 1] = { e = e, i = i }
        end
    end
    if #eligible == 0 then
        for i, e in ipairs(tl) do
            if not e.mine then eligible[#eligible + 1] = { e = e, i = i } end
        end
    end
    if #eligible == 0 then
        eligible[1] = { e = tl[#tl], i = #tl }
    end

    -- Contest only the final moment. Across a whole 10s window the
    -- biggest hit is often one you SURVIVED (a tank buster at full HP)
    -- while a small tick finished you seconds later.
    local lastCand = eligible[#eligible]
    local lastTs = tonumber(lastCand.e.ts)
    local window = {}
    if lastTs then
        for _, cand in ipairs(eligible) do
            local t = tonumber(cand.e.ts)
            if t and (lastTs - t) <= 1.0 then window[#window + 1] = cand end
        end
    end
    -- No timestamps? Fall back to the last event (the old behaviour),
    -- never to a whole-window maximum — the degraded path must be safe.
    if #window == 0 then window = { lastCand } end

    local best = window[1]
    for _, cand in ipairs(window) do
        local a, b = tonumber(cand.e.amt) or 0, tonumber(best.e.amt) or 0
        if a > b or (a == b and cand.i > best.i) then best = cand end
    end

    -- anything after the killing blow was still burning, not the killer
    local after
    for _, cand in ipairs(eligible) do
        if cand.i > best.i and cand.e.name and cand.e.name ~= best.e.name then
            after = cand.e.name
        end
    end

    local e = best.e
    return e.name, e.src, e.amt, e.sid, e.icon, after, e.av, e.over
end

-- Third argument is a full REPLACEMENT word, not a suffix. The root
-- namespace copy in Theme.lua appends instead, so the two disagreed;
-- both now guard nil, which this one did not and which made
-- Plural(nil, "sample") a concat error rather than "0 samples".
function NS.Plural(n, word, plural)
    n = tonumber(n) or 0
    return n .. " " .. (n == 1 and word or (plural or word .. "s"))
end

-- Error harness: guild-distributed addons should capture their own
-- failures instead of red-spamming users. /mmdebug errors shows the last 5.
-- Error capture, built for the one job it has: turning a user saying
-- "it broke" into something actionable without a reproduction.
--
-- Two things were missing. pcall gives a message and no stack, so
-- "attempt to index a nil value" arrived with no idea where. And a
-- newest-5 buffer is exactly wrong for the common case: a ticker or
-- event error repeats, fills all five slots with the same line, and
-- evicts the FIRST error - usually the real one. Dedupe by message with
-- a count instead, so five distinct errors beat five copies of one.
-- Records one caught problem in MythicMirrorDB.errors (/hind selftest
-- reads it). The first line is the identity, so the same fault from the
-- same place collapses into one entry with a count. quiet: no chat line -
-- for problems that did not break anything (a malformed finding).
function NS.RecordError(tag, err, quiet)
    MythicMirrorDB = MythicMirrorDB or {}
    local list = MythicMirrorDB.errors or {}
    MythicMirrorDB.errors = list
    local msg = tostring(err)
    local key = tostring(tag) .. "|" .. (msg:match("^[^\n]*") or msg)
    local hit
    for _, e in ipairs(list) do
        if type(e) == "table" and e.key == key then hit = e break end
    end
    if hit then
        hit.n = (hit.n or 1) + 1
        hit.last = date("%m/%d %H:%M:%S")
    else
        table.insert(list, {
            key = key, n = 1, tag = tag,
            first = date("%m/%d %H:%M:%S"),
            last = date("%m/%d %H:%M:%S"),
            version = NS.VERSION or "?",
            msg = msg,
        })
        -- distinct errors, not repeats of one
        while #list > 8 do table.remove(list, 1) end
    end
    if not quiet and not NS.errNotified then
        NS.errNotified = true
        Print("|cffff4444An internal error was caught|r — type /hind debug and report it. The addon keeps running.")
    end
end

-- One error handler for every guard: it closes over nothing.
local function GuardTrace(e)
    -- debugstack(2) skips this handler and the call it caught
    local stack = debugstack and debugstack(2, 6, 0) or nil
    return tostring(e) .. (stack and ("\n" .. stack) or "")
end

function NS.Guard(fn, tag)
    -- xpcall(f, handler, ...) is Lua 5.2+. WoW is 5.1, where the extra
    -- arguments are silently DROPPED - every guarded event handler would
    -- have been called with no arguments at all, which is about as broken
    -- as this addon can get. So the arguments wait in a buffer the call
    -- reads.
    --
    -- NOTHING NEW PER CALL (owner's performance task, Dec 27). This made
    -- a table and two closures on every event, and the cast frames hear
    -- every unit's casts in a raid. The buffers are kept, one per depth,
    -- so a handler that ends up calling its own guard again still gets
    -- its own arguments.
    local depth, bufs, counts = 0, {}, {}
    local function call()
        return fn(unpack(bufs[depth], 1, counts[depth]))
    end
    return function(...)
        depth = depth + 1
        local d = depth
        local buf = bufs[d]
        if not buf then buf = {}; bufs[d] = buf end
        local n = select("#", ...)
        for i = 1, n do buf[i] = (select(i, ...)) end
        counts[d] = n
        local ok, err = xpcall(call, GuardTrace)
        for i = 1, n do buf[i] = nil end
        depth = d - 1
        if not ok then NS.RecordError(tag, err) end
    end
end

function NS.FormatTime(seconds)
    if not seconds then return "?" end
    local neg = seconds < 0
    seconds = math.abs(seconds)
    local m = math.floor(seconds / 60)
    local s = math.floor(seconds % 60)
    return string.format("%s%d:%02d", neg and "-" or "", m, s)
end

local function CurrentZone()
    local ok, sub = pcall(GetSubZoneText)
    if ok and sub and sub ~= "" and (not issecretvalue or not issecretvalue(sub)) then
        return sub
    end
    local ok2, z = pcall(GetZoneText)
    if ok2 and z and (not issecretvalue or not issecretvalue(z)) then
        return z
    end
    return "?"
end
-- Exported: the Survival tab needs it to match loose deaths to the
-- zone the player is standing in.
NS.CurrentZone = CurrentZone

-- ============================================================
-- Persistence
-- ============================================================

-- One-time cleanup: PLAYER_DEAD double-fires created phantom duplicate
-- deaths (<1.5s apart) before the debounce existed; scrub stored history
local function ScrubPhantomDeaths()
    -- The flag must live where the data lives: per character. On the
    -- account DB, only the first character to log in ever got scrubbed.
    local C = NS.Hist()
    if C.scrubbed then return end
    C.scrubbed = true
    local removed = 0
    local function scrub(list)
        for _, unit in ipairs(list or {}) do
            local ds = unit.deaths or {}
            local i = 2
            while i <= #ds do
                if ds[i].t and ds[i - 1].t
                   and math.abs(ds[i].t - ds[i - 1].t) < 1.5 then
                    table.remove(ds, i)
                    removed = removed + 1
                else
                    i = i + 1
                end
            end
        end
    end
    for _, enc in pairs(NS.Hist().encounters or {}) do scrub(enc.pulls) end
    for _, d in pairs(NS.Hist().runs or {}) do scrub(d.runs) end
    if removed > 0 then
        C_Timer.After(3, function()
            -- housekeeping the player did not ask for
            Note("Cleaned " .. NS.Plural(removed, "phantom duplicate death") .. " from history.", "verbose")
        end)
    end
end

local function InitDB()
    MythicMirrorDB = MythicMirrorDB or { version = 5 }
    -- Death history belongs to a character, not an account. Two
    -- characters sharing one pattern is worse than useless for a tool
    -- that says "you keep dying to this with X available" - they have
    -- different kits and different assignments.
    MythicMirrorCharDB = MythicMirrorCharDB or {}
    local C = MythicMirrorCharDB
    C.encounters = C.encounters or {}
    C.runs = C.runs or {}
    C.sessionLog = C.sessionLog or {}

    -- one-time move of any existing account-wide history onto whichever
    -- character logs in first, rather than discarding it
    if not C.migrated then
        C.migrated = true
        local moved = 0
        -- Source is the ACCOUNT-wide DB (standalone MythicMirror stored
        -- everything there). NS.Hist() returns the char DB - reading from
        -- it here would copy C into itself and then delete the real data.
        for k, v in pairs(MythicMirrorDB.encounters or {}) do
            if C.encounters[k] == nil then C.encounters[k] = v moved = moved + 1 end
        end
        for k, v in pairs(MythicMirrorDB.runs or {}) do
            if C.runs[k] == nil then C.runs[k] = v moved = moved + 1 end
        end
        if #(C.sessionLog) == 0 and MythicMirrorDB.sessionLog then
            C.sessionLog = MythicMirrorDB.sessionLog
        end
        if moved > 0 then
            C.migratedNote = moved
        end
        -- Do NOT destroy the source. C.migrated is per-character, so the
        -- first character to log in claimed everything and every later
        -- character found an empty table and marked itself migrated. That
        -- was unrecoverable. Park the account-wide data under a backup key
        -- instead: later characters can still adopt it, and /hind debug can
        -- report that it is there.
        if MythicMirrorDB.encounters or MythicMirrorDB.runs
            or MythicMirrorDB.sessionLog then
            MythicMirrorDB.legacyBackup = MythicMirrorDB.legacyBackup or {
                encounters = MythicMirrorDB.encounters,
                runs = MythicMirrorDB.runs,
                sessionLog = MythicMirrorDB.sessionLog,
                claimedBy = NS.SafeCall(UnitName, "player") or "?",
                at = date("%Y-%m-%d %H:%M"),
            }
        end
        MythicMirrorDB.encounters, MythicMirrorDB.runs = nil, nil
        MythicMirrorDB.sessionLog = nil
    end

    -- A character that logs in after the first one still gets a chance at
    -- the account-wide history, from the backup rather than the original.
    local lb = MythicMirrorDB.legacyBackup
    if lb and not C.adoptedLegacy then
        C.adoptedLegacy = true
        local adopted = 0
        for k, v in pairs(lb.encounters or {}) do
            if C.encounters[k] == nil then C.encounters[k] = v adopted = adopted + 1 end
        end
        for k, v in pairs(lb.runs or {}) do
            if C.runs[k] == nil then C.runs[k] = v adopted = adopted + 1 end
        end
        if adopted > 0 then C.migratedNote = (C.migratedNote or 0) + adopted end
    end


    MythicMirrorDB.settings = MythicMirrorDB.settings or {}
    local s = MythicMirrorDB.settings
    -- OFF by default. Writing a file to disk and flipping a CVar without
    -- asking is the fastest route to a one-star review, even when the
    -- feature is useful and even when we clean up after ourselves.
    -- Opt in with /hind autolog.
    if s.autolog == nil then s.autolog = false end
    s.popup = s.popup or "smart"        -- all | smart | wipes | off
    if s.showGroup == nil then s.showGroup = false end  -- card is personal by default
    s.defensives = s.defensives or {}   -- legacy (account-wide); migrated below
    s.defItems = s.defItems or { 5512 }

    -- Per-character defensive registry (classes differ per character)
    MythicMirrorCharDB = MythicMirrorCharDB or {}
    local c = MythicMirrorCharDB
    if not c.defensives then
        c.defensives = {}
        for _, sid in ipairs(s.defensives) do table.insert(c.defensives, sid) end
    end
    c.defItems = c.defItems or { 5512 }

    -- Streak is personal play: per-character, migrated from account DB
    if not c.streak and MythicMirrorDB.streak then
        c.streak = MythicMirrorDB.streak
        MythicMirrorDB.streak = nil
    end
    if c.streak then c.streak.newRecord = nil end  -- stale badge guard

    ScrubPhantomDeaths()
end

local function GetEncounterStore(key, name)
    local db = NS.Hist().encounters
    if not db[key] then db[key] = { name = name, pulls = {} } end
    return db[key]
end

local function GetDungeonStore(mapID, name, timeLimit)
    local db = NS.Hist().runs
    local key = tostring(mapID)
    if not db[key] then db[key] = { name = name, timeLimit = timeLimit, runs = {} } end
    db[key].name = name or db[key].name
    db[key].timeLimit = timeLimit or db[key].timeLimit
    return db[key]
end

-- ============================================================
-- Death cause via Death Recap (self only)
-- ============================================================

-- What the game itself calls an autoattack in the combat log and the
-- death recap. Used when a killing blow has no spell attached.
local MELEE_LABEL = _G.MELEE or "Melee"
-- MM_Analysis reads it to tell a melee death by the label it was saved
-- with, never by the English word (the label is translated)
NS.MELEE_LABEL = MELEE_LABEL

local function RecapField(evt, ...)
    for i = 1, select("#", ...) do
        local key = select(i, ...)
        local ok, v = pcall(function() return evt[key] end)
        if ok and v ~= nil and (not issecretvalue or not issecretvalue(v)) then
            return v
        end
    end
    return nil
end

-- Ask the damage meter which recap id this death actually has.
--
-- MEASURED, from /hind dm immediately after dying in a dungeon:
--   Deaths session -> you: deathRecapID=55, deathTimeSeconds=598
--   C_DeathRecap.GetRecapEvents(1) -> nil
--
-- Recap ids are not an index starting at 1. Asking for 1 returns
-- nothing, which is why the death cause pipeline came back empty even
-- though the client had the data the whole time. The meter hands over
-- the correct id, so ask it first and only guess afterwards.
local function LatestRecapID()
    if not (C_DamageMeter and Enum and Enum.DamageMeterType
        and Enum.DamageMeterType.Deaths) then return nil end
    local sType = (Enum.DamageMeterSessionType
        and Enum.DamageMeterSessionType.Current) or 1
    for _, st in ipairs({ sType, 0 }) do   -- Current, then Overall
        local ok, s = pcall(C_DamageMeter.GetCombatSessionFromType, st,
            Enum.DamageMeterType.Deaths)
        if ok and type(s) == "table" then
            for _, src in ipairs(s.combatSources or {}) do
                if src.isLocalPlayer then
                    local id = src.deathRecapID
                    local function plain(v)
                        return v ~= nil
                            and not (issecretvalue and issecretvalue(v))
                    end
                    if id and plain(id) and id ~= 0 then
                        return tonumber(id),
                            plain(src.deathTimeSeconds)
                                and tonumber(src.deathTimeSeconds) or nil
                    end
                end
            end
        end
    end
    return nil
end
NS.LatestRecapID = LatestRecapID

-- YOUR MAX HEALTH WHEN YOU DIED (Dec 29): what each hit's saved health
-- is a share of, so the same hit draws the same bar on Focus and Deep
-- dive. The recap's own number first (the game's recap draws its health
-- from it), else the player's max health now; nil when neither can be
-- read, and then no bars.
local function RecapMaxHealth(recapID)
    local function plain(v)
        if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
        v = tonumber(v)
        return (v and v > 0) and v or nil
    end
    if C_DeathRecap and C_DeathRecap.GetRecapMaxHealth then
        local ok, v = pcall(C_DeathRecap.GetRecapMaxHealth, recapID)
        if ok and plain(v) then return plain(v) end
    end
    return plain(NS.SafeCall(UnitHealthMax, "player"))
end
NS.RecapMaxHealth = RecapMaxHealth   -- /hind dm, harness_stayalive

local function TryGetDeathCause()
    if not (C_DeathRecap and C_DeathRecap.GetRecapEvents) then return nil end
    -- The id comes from the meter. Index 1 is not a valid recap id and
    -- returned nil on a live death; the meter reported 55 for the same
    -- death. Fall back to the old guesses only if the meter has nothing.
    local recapID, deathAt = LatestRecapID()
    NS.lastRecapID = recapID
    NS.lastRecapTime = deathAt
    local ok, events
    local usedID = recapID   -- the id that answered, for its max health
    if recapID then
        ok, events = pcall(C_DeathRecap.GetRecapEvents, recapID)
    end
    if not ok or type(events) ~= "table" or not events[1] then
        usedID = 1
        ok, events = pcall(C_DeathRecap.GetRecapEvents, 1)
    end
    if not ok or type(events) ~= "table" or not events[1] then
        usedID = nil
        ok, events = pcall(C_DeathRecap.GetRecapEvents)
    end
    if not ok or type(events) ~= "table" then return nil end
    if issecrettable and issecrettable(events) then return nil end

    local me = NS.BaseName(NS.SafeCall(UnitName, "player"))
    local ok2, cause, source, amount, causeID, timeline, icon, after, av, over = pcall(function()
        local n = #events
        if n == 0 then return nil end
        local tl = {}
        for i = math.max(1, n - 9), n do
            local e = events[i]
            if e then
                local sid = RecapField(e, "spellId", "spellID")
                local nm = RecapField(e, "spellName")
                if not nm and sid and C_Spell and C_Spell.GetSpellName then
                    local okN, s2 = pcall(C_Spell.GetSpellName, sid)
                    if okN and s2 and (not issecretvalue or not issecretvalue(s2)) then
                        nm = s2
                    end
                end
                local cs = RecapField(e, "casterName", "sourceName", "caster")
                -- MELEE HAS NO SPELL NAME.
                --
                -- A live run showed six trash deaths listed as "cause
                -- not recorded" while each carried a damage amount -
                -- 76K, 191K, 216K. The recap was answering; the killing
                -- blow was simply a swing. SWING_DAMAGE events have no
                -- spellName and no spellId, so every melee death looked
                -- unrecorded even though the addon knew what hit the
                -- player and for how much.
                --
                -- "Melee" is what the game calls it and what the player
                -- saw, so name it that, attributed to the attacker.
                local evName = RecapField(e, "event", "eventType")
                if not nm then
                    local isSwing = type(evName) == "string"
                        and evName:find("SWING", 1, true) ~= nil
                    if isSwing or (not sid and RecapField(e, "amount")) then
                        nm = MELEE_LABEL
                    end
                end
                -- Blizzard's own recap renders icons for these, so an
                -- icon field is likely present even when the ID won't resolve
                -- NS.SpellTexture is resolved at call time; the local is
                -- declared further down the file
                local eicon = RecapField(e, "icon", "iconID", "texture",
                    "spellTexture", "iconFileID")
                    or (NS.SpellTexture and NS.SpellTexture(sid))
                local cguid = RecapField(e, "casterGUID", "sourceGUID")
                local isMine = (cguid ~= nil and NS.playerGUID ~= nil and cguid == NS.playerGUID)
                    or (cs ~= nil and me ~= nil and NS.BaseName(cs) == me)
                -- Live 12.0 recap events carry more than the classic set
                -- (observed in the field): avoidable, overkill, school,
                -- currentHP. `avoidable` is Blizzard's own judgement and
                -- feeds the AVOIDABLE verdict with zero curated data.
                local avFlag = RecapField(e, "avoidable")
                table.insert(tl, {
                    sid = sid, name = nm, icon = eicon,
                    amt = RecapField(e, "amount"),
                    av = (avFlag == true) or nil,
                    over = RecapField(e, "overkill"),
                    school = RecapField(e, "school", "spellSchool"),
                    hp = RecapField(e, "hpPercent", "currentPct", "currentHP"),
                    ts = RecapField(e, "timestamp"),
                    src = cs,
                    -- self-inflicted (talent backlash, self-harm auras)
                    -- — never part of the boss's story
                    mine = isMine or nil,
                })
            end
        end
        if #tl == 0 then return nil end
        local nm, csrc, amt, sid, ic, aft, av, over = NS.PickCause(tl)
        return nm, csrc, amt, sid, tl, ic, aft, av, over
    end)
    if ok2 then return cause, source, amount, causeID, timeline, icon, after, av, over, RecapMaxHealth(usedID) end
    return nil
end

-- ============================================================
-- Defensive availability snapshot at death (own cooldowns —
-- readability under Midnight unknown; guarded, probe-testable)
-- ============================================================

-- Fallback labels only, for a cache miss on the very first lookup;
-- C_Item.GetItemInfo is always preferred because it is localised.
local KNOWN_ITEMS = ROOT.GameLists.items   -- its entries: GameLists.lua (task 16)

-- Accept anything a person might reasonably enter: a shift-clicked
-- link, a bare ID, "[Bracketed Name]", or a plain (even partial) name,
-- which we resolve against the spellbook and then your bags.
-- Returns "spell"|"item", id  — or nil plus a reason.
function NS.ResolveSpellOrItem(text)
    text = tostring(text or ""):match("^%s*(.-)%s*$")
    if text == "" then return nil, "empty" end

    local sid = text:match("|Hspell:(%d+)")
    if sid then return "spell", tonumber(sid) end
    local iid = text:match("|Hitem:(%d+)")
    if iid then return "item", tonumber(iid) end

    local num = tonumber(text)
    if num then
        if NS.SafeCall(C_Spell and C_Spell.GetSpellName, num) then return "spell", num end
        return "item", num
    end

    local name = text:gsub("^%[(.*)%]$", "%1")

    -- exact item name (cached items resolve instantly)
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if type(getInstant) == "function" then
        local ok, id = pcall(getInstant, name)
        if ok and type(id) == "number" then return "item", id end
    end

    -- spell by name
    if C_Spell and C_Spell.GetSpellInfo then
        local ok, info = pcall(C_Spell.GetSpellInfo, name)
        if ok and type(info) == "table" and info.spellID then return "spell", info.spellID end
    end
    if type(GetSpellInfo) == "function" then
        local ok, _, _, _, _, _, _, id = pcall(GetSpellInfo, name)
        if ok and type(id) == "number" then return "spell", id end
    end

    -- finally: search your bags, matching partial names, so "health pot"
    -- finds whatever the current expansion actually calls it
    if C_Container and C_Container.GetContainerNumSlots then
        local needle = name:lower()
        for bag = 0, 5 do
            local slots = NS.SafeCall(C_Container.GetContainerNumSlots, bag) or 0
            for slot = 1, slots do
                local info = NS.SafeCall(C_Container.GetContainerItemInfo, bag, slot)
                local id = type(info) == "table" and info.itemID or nil
                if id then
                    local nm = NS.SafeCall(C_Item and C_Item.GetItemInfo, id)
                    if nm and nm:lower():find(needle, 1, true) then
                        return "item", id
                    end
                end
            end
        end
    end

    return nil, "unresolved"
end

function NS.AddUnique(list, id)
    for _, v in ipairs(list) do
        if v == id then return false end
    end
    table.insert(list, id)
    return true
end

-- Major class defensives; only spells the character actually knows are
-- registered, so stale IDs harmlessly no-op.
-- Every id here is gated by IsPlayerSpell, so an id that is wrong for
-- the current patch is skipped silently rather than producing a false
-- entry. That asymmetry is why this list should lean LONG: a short list
-- produces false "nothing was available" reassurance, which is the
-- failure direction that makes a coaching addon useless rather than
-- merely annoying. A spare entry costs nothing; a missing one costs the
-- whole verdict.
--
-- These are long-stable baseline and talent defensives. Racials are
-- appended separately below, since they cross class lines.
-- REVIEW EACH SEASON: talent reworks move ids, and a silently skipped
-- id looks exactly like a defensive the player does not have.
local CLASS_DEFENSIVES = ROOT.GameLists.defensives   -- its entries: GameLists.lua (task 16)

-- Racials with a real defensive effect. Appended to every class list;
-- IsPlayerSpell filters them down to the one the character actually has.
local RACIAL_DEFENSIVES = ROOT.GameLists.racials   -- its entries: GameLists.lua (task 16)

-- GROUP TOOLS, tracked but labelled. Pain Suppression, Barrier, Cocoon,
-- Ironbark and friends are on the defensive list because they can save
-- the caster - a Disc priest absolutely may Pain Suppression themselves.
-- But their cooldown is normally budgeted for the GROUP, so "4 tracked
-- defensives were ready when you died" counts them as personal misses
-- and overstates the claim. They stay in the list, sorted after the
-- personal tools, labelled as what they are, and they do not feed the
-- TOOLS READY death verdict - a verdict should rest on tools the player
-- is expected to spend on themselves.
-- Only unambiguous entries: a wrong label here is worse than a missing
-- one, so anything debatable stays personal.
-- [B 1.10.4] 14.10: each value is the tool's KIND, not `true`. One flag
-- covered raid-wide tools and single-target ones, so Time Dilation, cast
-- on one ally, read "raid cooldown". "raid": covers the group; "ally":
-- an external cast on one player. No entry added.
local EXTERNAL_DEFENSIVES = ROOT.GameLists.externals   -- its entries: GameLists.lua (task 16)
function NS.IsExternalDefensive(sid)
    sid = tonumber(sid)
    return (sid and EXTERNAL_DEFENSIVES[sid]) and true or false
end
-- "raid", "ally" or nil (a personal tool, or an unknown id).
function NS.ExternalKind(sid)
    sid = tonumber(sid)
    return sid and EXTERNAL_DEFENSIVES[sid] or nil
end

-- Old death records may carry tool entries without a spell id (or with
-- one stored as a string). Names were resolved by the same client that
-- resolves them now, so a name match is locale-consistent - built
-- lazily because SpellName needs the spell cache warm.
local extNames
function NS.IsExternalDefensiveByName(nm)
    if not nm then return false end
    if not extNames then
        -- ROOT.SpellName, not NS.SpellName: SpellName lives on the root
        -- namespace and this file is on NS.MM, where it was nil. The
        -- table was always built empty, so this function returned false
        -- for every name, and older death records could never count a
        -- group defensive - the 1.8.6 Survival fix routed to a lookup
        -- that could not answer.
        local root = NS.ROOT
        local nameOf = root and root.SpellName
        local built, any = {}, false
        for sid, kind in pairs(EXTERNAL_DEFENSIVES) do
            local n = nameOf and nameOf(sid)
            if n then built[n] = kind; any = true end
        end
        -- Not cached while empty: spell names can be unavailable early
        -- in a session, and caching that would make it permanent.
        if not any then return false end
        extNames = built
    end
    return extNames[nm] and true or false
end
-- [B 1.10.4] 14.10: the kind by name, for records without an id.
function NS.ExternalKindByName(nm)
    if not nm or not NS.IsExternalDefensiveByName(nm) then return nil end
    return extNames and extNames[nm] or nil
end

-- Season 2 will start with Season 1 data still in the file, which would
-- quietly poison every "you always die to this" pattern. Archiving keeps
-- the history without letting it contaminate the new season.
function NS.ArchiveSeason(label)
    local C = NS.Hist()
    local encN, runN = 0, 0
    for _ in pairs(C.encounters) do encN = encN + 1 end
    for _ in pairs(C.runs) do runN = runN + 1 end
    if encN + runN == 0 then
        Print("Nothing to archive.")
        return
    end
    C.archives = C.archives or {}
    C.archives[#C.archives + 1] = {
        label = label or ("archived " .. date("%Y-%m-%d")),
        date = date("%Y-%m-%d %H:%M"),
        encounters = C.encounters,
        runs = C.runs,
        sessionLog = C.sessionLog,
        deathSummary = C.deathSummary,
    }
    C.encounters, C.runs, C.sessionLog = {}, {}, {}
    C.deathSummary, C.deathSummaryV = {}, NS.DEATH_SUMMARY_V
    MythicMirrorDB.active = nil
    Print(string.format("Archived %d bosses and %d dungeons as '%s'. Starting clean.",
        encN, runN, label or "archive"))
end

function NS.ListArchives()
    local C = NS.Hist()
    if not C.archives or #C.archives == 0 then
        Print("No archives yet. /mmdebug season <name> archives the current data.")
        return
    end
    Print("Archives:")
    for i, a in ipairs(C.archives) do
        local e, r = 0, 0
        for _ in pairs(a.encounters or {}) do e = e + 1 end
        for _ in pairs(a.runs or {}) do r = r + 1 end
        print(string.format("  %d. %s  (%s)  %d bosses, %d dungeons",
            i, a.label, a.date, e, r))
    end
end

-- [B 1.10.3] B11: an optional class, for the demo's scene (a Monk)
function NS.ClassPresetList(forClass)
    local _, classFile = NS.SafeCall(UnitClass, "player")
    if forClass then classFile = forClass end
    local base = (classFile and CLASS_DEFENSIVES[classFile]) or {}
    local out = {}
    for _, id in ipairs(base) do out[#out + 1] = id end
    for _, id in ipairs(RACIAL_DEFENSIVES) do out[#out + 1] = id end
    return out
end

function NS.ApplyClassPresets()
    local c = MythicMirrorCharDB
    if not c then return end
    c.removedByUser = c.removedByUser or {}
    local _, classFile = NS.SafeCall(UnitClass, "player")
    local list = classFile and CLASS_DEFENSIVES[classFile]
    if not list then return end
    local added = 0
    -- Re-run every login: catches new talents (Renewal, Netherwalk...)
    -- and leveled-up spells. IsPlayerSpell gates stale IDs; AddUnique
    -- gates duplicates; removedByUser keeps manual removals removed.
    for _, sid in ipairs(list) do
        if not c.removedByUser[sid] and NS.CanPress(sid) then
            local known = NS.SafeCall(IsPlayerSpell, sid) or NS.SafeCall(IsSpellKnown, sid)
            if known and NS.AddUnique(c.defensives, sid) then
                added = added + 1
            end
        end
    end
    if added > 0 then
        -- one-time setup result, worth saying once
        Note(added .. " class defensives auto-registered — review them with /hind def.", "normal")
    end
end

-- Cooldown APIs return either a table or multiple values depending on
-- client build; handle both or availability silently never records.
local function ReadSpellCD(sid)
    local fn = (C_Spell and C_Spell.GetSpellCooldown) or GetSpellCooldown
    if type(fn) ~= "function" then return nil end
    local ok, a, b = pcall(fn, sid)
    if not ok then return nil end
    local start, dur
    if type(a) == "table" then
        if issecrettable and issecrettable(a) then return nil end
        local ok2, s2, d2 = pcall(function() return a.startTime, a.duration end)
        if not ok2 then return nil end
        start, dur = s2, d2
    else
        start, dur = a, b
    end
    if start == nil then return nil end
    if issecretvalue and (issecretvalue(start) or (dur ~= nil and issecretvalue(dur))) then
        return nil
    end
    return start, dur or 0
end

-- Charges: C_Spell.GetSpellCharges answers a table on current clients
-- (nil for a spell without charges), GetSpellCharges several values on
-- older ones. Secret in combat like the cooldown, so nil there.
local function ReadSpellCharges(sid)
    local cur, max, start, dur
    if C_Spell and type(C_Spell.GetSpellCharges) == "function" then
        local ok, t = pcall(C_Spell.GetSpellCharges, sid)
        if not ok or type(t) ~= "table" then return nil end
        if issecrettable and issecrettable(t) then return nil end
        local ok2, a, b, c, d = pcall(function()
            return t.currentCharges, t.maxCharges, t.cooldownStartTime, t.cooldownDuration
        end)
        if not ok2 then return nil end
        cur, max, start, dur = a, b, c, d
    elseif type(GetSpellCharges) == "function" then
        local ok, a, b, c, d = pcall(GetSpellCharges, sid)
        if not ok then return nil end
        cur, max, start, dur = a, b, c, d
    else
        return nil
    end
    for _, v in ipairs({ cur, max, start, dur }) do
        if v ~= nil and issecretvalue and issecretvalue(v) then return nil end
    end
    if type(cur) ~= "number" or type(max) ~= "number" or max < 1 then return nil end
    return cur, max, tonumber(start) or 0, tonumber(dur) or 0
end
NS.ReadSpellCharges = ReadSpellCharges

local function ReadItemCD(iid)
    local fn = (C_Item and C_Item.GetItemCooldown) or GetItemCooldown
    if type(fn) ~= "function" then return nil end
    local start, dur = NS.SafeCall(fn, iid)
    if start == nil then return nil end
    return start, dur or 0
end

local function ItemCount(iid)
    local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
    if type(fn) ~= "function" then return nil end
    return NS.SafeCall(fn, iid)
end

-- NPC abilities (Timewalking especially) can have spell IDs the client
-- won't resolve a texture for, so try every available route, including
-- an icon the recap event may carry itself.
local function SpellTexture(sid)
    if not sid then return nil end
    if C_Spell and C_Spell.GetSpellTexture then
        local ok, t = pcall(C_Spell.GetSpellTexture, sid)
        if ok and t and not (issecretvalue and issecretvalue(t)) then return t end
    end
    if type(GetSpellTexture) == "function" then
        local ok, t = pcall(GetSpellTexture, sid)
        if ok and t and not (issecretvalue and issecretvalue(t)) then return t end
    end
    if C_Spell and C_Spell.GetSpellInfo then
        local ok, info = pcall(C_Spell.GetSpellInfo, sid)
        if ok and type(info) == "table" and not (issecrettable and issecrettable(info)) then
            local ok2, icon = pcall(function() return info.iconID or info.icon end)
            if ok2 and icon then return icon end
        end
    end
    return nil
end
NS.SpellTexture = SpellTexture

local function IconFor(kind, id)
    local fn = (kind == "item")
        and (C_Item and C_Item.GetItemIconByID)
        or (C_Spell and C_Spell.GetSpellTexture)
    if type(fn) ~= "function" then return nil end
    local ok, tex = pcall(fn, id)
    if ok and tex and (not issecretvalue or not issecretvalue(tex)) then return tex end
    return nil
end

-- Returns: readyNames, apiWorked, tools[] where each tool is
-- { name, kind, ready, remain, missing } — the card breaks these out.
-- GetSpellCooldown is a secret value in combat, which is exactly when a
-- death snapshot runs - so "state hidden in combat" was reported for
-- spells the addon could actually account for. The DURATION is readable
-- between pulls, and Mitigation.lua already logs every tracked cast, so
-- cache one and derive availability from the other.
-- PASSIVES ARE NOT TOOLS (owner, task 3). A tracked spell the game
-- reports as passive has no button to press: Renewing Blaze (374348)
-- lost its button in Midnight and fires from Obsidian Scales. Counting
-- it as "ready" at a death blames the player for a press that does not
-- exist. Left out at read time for every class; the saved list and the
-- class lists are untouched. An unreadable answer keeps the spell.
function NS.IsPassiveSpell(sid)
    if not (C_Spell and type(C_Spell.IsSpellPassive) == "function") then return false end
    return NS.SafeCall(C_Spell.IsSpellPassive, sid) == true
end
-- CAN'T BE PRESSED (owner, Dec 25): procs, passives and buffs the game
-- may not call passive (Cheating Death, Blessing of the Bronze's buff),
-- marked by hand in GameLists.lua's cantPress. Left out wherever a tool
-- could read "was ready" or "you didn't press it"; the lists keep them.
local CANT_PRESS = ROOT.GameLists.cantPress or {}   -- its entries: GameLists.lua
function NS.CanPress(sid)
    sid = tonumber(sid)
    return not (sid and CANT_PRESS[sid])
end
ROOT.CanPress = NS.CanPress
-- a saved list of tool NAMES (a death's avail), without the marked ones:
-- deaths saved before the mark keep their names. A name a pressable
-- entry shares (Stoneform 65116 and 20594) stays. Built lazily, as the
-- spell names need the cache warm; not cached while empty.
local cantNames
function NS.PressableNames(list)
    if type(list) ~= "table" or #list == 0 then return list end
    if not cantNames then
        local nameOf = ROOT.SpellName
        local built, any = {}, false
        for sid in pairs(CANT_PRESS) do
            local n = nameOf and nameOf(sid)
            if n then built[n] = true; any = true end
        end
        if not any then return list end
        local function keep(sid)
            local n = NS.CanPress(sid) and nameOf(sid)
            if n then built[n] = nil end
        end
        for _, ids in pairs(CLASS_DEFENSIVES) do
            for _, sid in ipairs(ids) do keep(sid) end
        end
        for _, sid in ipairs(RACIAL_DEFENSIVES) do keep(sid) end
        cantNames = built
    end
    local out = {}
    for _, nm in ipairs(list) do
        if not cantNames[nm] then out[#out + 1] = nm end
    end
    return out
end
function NS.ActiveDefensives(list)
    local out = {}
    for _, sid in ipairs(list or {}) do
        if not NS.IsPassiveSpell(sid) and NS.CanPress(sid) then out[#out + 1] = sid end
    end
    return out
end

NS.cdBase = NS.cdBase or {}
-- [sid] = { max, recharge, anchorT, anchorP } (release 1, task 3).
-- Read out of combat, where the APIs answer: max charges, the time one
-- charge takes, and how full the spell was at anchorT, in charges
-- (1.5 = one charge and half of the next). The estimate runs forward
-- from that anchor through the casts logged since.
NS.cdInfo = NS.cdInfo or {}
function NS.CacheCooldowns()
    local c = MythicMirrorCharDB
    if not c then return end
    local now = GetTime()
    for _, sid in ipairs(NS.ActiveDefensives(c.defensives)) do
        -- the one API here without a C_* fallback; add it for consistency
        -- an answer under 2 s (0, or global-cooldown level) is unknown, as
        -- NS.RealCooldown reads it (owner, Dec 27 night); C_Spell's call
        -- first, the global one when it gives no cooldown
        local min = (ROOT.GAME_CD_MIN or 2) * 1000
        local ms = tonumber((NS.SafeCall(C_Spell and C_Spell.GetSpellBaseCooldown, sid)))
        if not (ms and ms >= min) then ms = tonumber((NS.SafeCall(GetSpellBaseCooldown, sid))) end
        if ms and ms >= min then NS.cdBase[sid] = ms / 1000 end
        local info = NS.cdInfo[sid] or {}
        local cur, max, cstart, cdur = ReadSpellCharges(sid)
        local anchorP
        if cur then
            info.max = max
            if cdur >= (ROOT.GAME_CD_MIN or 2) then info.recharge = cdur end
            anchorP = cur
            if cur < max and cstart > 0 and cdur > 0 then
                anchorP = cur + math.max(0, math.min(1, (now - cstart) / cdur))
            end
        else
            info.max = info.max or 1
            local start, dur = ReadSpellCD(sid)
            if start ~= nil then
                if start == 0 or dur <= 1.5 then
                    anchorP = 1
                else
                    -- on cooldown: this is the real length, haste and all
                    info.recharge = dur
                    anchorP = math.max(0, math.min(1, (now - start) / dur))
                end
            end
        end
        info.recharge = info.recharge or NS.cdBase[sid]
        if anchorP then info.anchorT, info.anchorP = now, anchorP end
        NS.cdInfo[sid] = info
    end
end

-- Casts of one tracked defensive after t (GetTime units), oldest first,
-- from Mitigation.lua's log. complete = false when the log is full and
-- its oldest entry is after t: a cast may have been trimmed.
function NS.CastsSince(sid, t)
    local ROOT = NS.ROOT
    local log = ROOT and ROOT.MitLog or {}
    local off = (ROOT and ROOT.ClockOffset and ROOT.ClockOffset()) or 0
    local out, oldest = {}, nil
    for _, e in ipairs(log) do
        local et = (tonumber(e.start) or 0) - off
        if not oldest or et < oldest then oldest = et end
        if (sid == nil or e.sid == sid) and et > t then out[#out + 1] = et end
    end
    table.sort(out)
    local cap = (ROOT and ROOT.MIT_LOG_MAX) or 60
    local complete = not (#log >= cap and oldest and oldest > t)
    return out, complete
end

-- HOW MANY CHARGES, NOT A GUESS (release 1, task 3).
--
-- info: { max, recharge, anchorT, anchorP }. casts: times, ascending.
-- since: when the addon started watching, for a spell never read out of
-- combat. Two runs of the same recharge model: lo assumes the least the
-- spell could hold, hi the most (with an anchor they start equal). A
-- press proves a charge was there. "ready" only when even lo has a
-- charge; "notReady" only when even hi is more than 1.5 s from one;
-- anything between is "unknown" - can't tell, never ready by default.
local SLACK = 1.5   -- seconds: the press-time slack (GCD, latency)
function NS.EstimateCharges(info, casts, now, since)
    if type(info) ~= "table" or not tonumber(info.recharge) or info.recharge <= 0 then
        return { state = "unknown", why = "recharge not read yet" }
    end
    local max, rc = tonumber(info.max) or 1, info.recharge
    local t0, lo, hi
    if info.anchorT and info.anchorP then
        t0, lo, hi = info.anchorT, info.anchorP, info.anchorP
    elseif since then
        t0, lo, hi = since, 0, max
    else
        return { state = "unknown", why = "never read out of combat" }
    end
    local tol = SLACK / rc
    local function grow(p, dt) return math.min(max, p + math.max(0, dt) / rc) end
    local t = t0
    for _, c in ipairs(casts or {}) do
        if c > t0 and c <= now then
            lo, hi = grow(lo, c - t), grow(hi, c - t)
            -- a press the model says was impossible: the model is wrong
            -- here (a reset, a cooldown cut), so it claims nothing
            if hi < 1 - tol then
                return { state = "unknown", why = "a press came sooner than the recharge allows", max = max }
            end
            lo = math.max(lo, 1) - 1
            hi = math.max(hi, 1) - 1
            t = c
        end
    end
    lo, hi = grow(lo, now - t), grow(hi, now - t)
    local exact = math.abs(hi - lo) < 1e-6
    local out = { max = max, lo = lo, hi = hi }
    if lo >= 1 - 1e-6 then
        out.state = "ready"
        out.charges = exact and math.floor(lo + 1e-6) or nil
        out.atLeast = math.floor(lo + 1e-6)
    elseif (1 - hi) * rc > SLACK then
        out.state = "notReady"
        out.charges = 0
        out.remain = (1 - hi) * rc       -- the soonest it can be back
    else
        out.state = "unknown"
        out.why = "it may have recharged"
    end
    return out
end

-- The personal defensives you pressed in the `window` seconds before t,
-- oldest first: { sid, name, ago } (ago: seconds before t). Group tools
-- are left out, as in `avail`. nil when there is no cast log to read.
function NS.PressedBefore(t, window)
    local ROOT = NS.ROOT
    if not (ROOT and type(ROOT.MitLog) == "table") then return nil end
    local off = (ROOT.ClockOffset and ROOT.ClockOffset()) or 0
    local out = {}
    for _, e in ipairs(ROOT.MitLog) do
        local et = (tonumber(e.start) or 0) - off
        if et <= t and et >= t - (window or 10)
            and not (NS.IsExternalDefensive and NS.IsExternalDefensive(e.sid)) then
            out[#out + 1] = { sid = e.sid, name = e.name,
                              ago = math.floor((t - et) * 10 + 0.5) / 10 }
        end
    end
    table.sort(out, function(a, b) return a.ago > b.ago end)
    return out
end

-- One tracked spell, estimated now from its cache and the cast log.
function NS.EstimateSpell(sid, now)
    now = now or GetTime()
    local info = NS.cdInfo and NS.cdInfo[sid]
    if not info and NS.cdBase and NS.cdBase[sid] then
        info = { max = 1, recharge = NS.cdBase[sid] }
    end
    local t0 = (info and info.anchorT) or NS.watchSince or now
    local casts, complete = NS.CastsSince(sid, t0)
    if not complete then
        return { state = "unknown", why = "too many presses logged to be sure",
                 max = info and info.max }
    end
    return NS.EstimateCharges(info, casts, now, NS.watchSince)
end

local function SnapshotAvailability()
    local s = MythicMirrorCharDB or MythicMirrorDB.settings
    -- `avail` feeds the death verdict and the "X was up!" line, so it
    -- carries PERSONAL tools only; group tools ready at death go to
    -- `grp` and are reported as what they are. The tool records carry
    -- the flag so the UI can label without re-deriving.
    local avail, grp, checked, tools = {}, {}, false, {}
    local now = GetTime()

    local spells = NS.ActiveDefensives(s.defensives)
    for _, sid in ipairs(spells) do
        local nm = NS.SafeCall(C_Spell and C_Spell.GetSpellName, sid)
            or ("Spell " .. sid)
        local ext = NS.IsExternalDefensive(sid)
        local up = ext and grp or avail
        local cur, maxC, cstart, cdur = ReadSpellCharges(sid)
        local start, dur = ReadSpellCD(sid)
        if cur and maxC > 1 then
            -- a spell with charges is ready while one is left, whatever
            -- its cooldown says about the next one
            checked = true
            local ready = cur >= 1
            local remain = (not ready and cdur > 0) and math.max(0, (cstart + cdur) - now) or nil
            table.insert(tools, { name = nm, kind = "spell", sid = sid,
                                  icon = IconFor("spell", sid),
                                  ready = ready, remain = remain,
                                  charges = cur, maxCharges = maxC,
                                  external = ext })
            if ready then table.insert(up, nm) end
        elseif start ~= nil and not ((NS.cdInfo[sid] and NS.cdInfo[sid].max or 1) > 1) then
            checked = true
            local ready = (start == 0) or (dur <= 1.5)
            local remain = (not ready) and math.max(0, (start + dur) - now) or nil
            table.insert(tools, { name = nm, kind = "spell", sid = sid,
                                  icon = IconFor("spell", sid),
                                  ready = ready, remain = remain,
                                  external = ext })
            if ready then table.insert(up, nm) end
        else
            -- Cooldown unreadable (secret value in combat). Derive it:
            -- the aura tells us if it is UP right now; otherwise the
            -- charges read out of combat, run forward through the casts
            -- logged since (NS.EstimateCharges). Not certain: "can't
            -- tell" (unknown), never ready by default.
            local ROOT = NS.ROOT
            local auraUp = ROOT and ROOT.AuraUp and ROOT.AuraUp(sid)
            if auraUp then
                checked = true
                table.insert(tools, { name = nm, kind = "spell", sid = sid,
                                      icon = IconFor("spell", sid), active = true,
                                      external = ext })
            else
                local est = NS.EstimateSpell(sid, now)
                local rec = { name = nm, kind = "spell", sid = sid,
                              icon = IconFor("spell", sid), derived = true,
                              external = ext, charges = est.charges,
                              maxCharges = est.max }
                if est.state == "ready" then
                    checked = true
                    rec.ready = true
                    table.insert(up, nm)
                elseif est.state == "notReady" then
                    checked = true
                    rec.ready, rec.remain = false, est.remain
                else
                    rec.unknown, rec.why = true, est.why
                end
                table.insert(tools, rec)
            end
        end
    end

    for _, iid in ipairs(s.defItems or {}) do
        local nm = NS.SafeCall(C_Item and C_Item.GetItemInfo, iid)
            or KNOWN_ITEMS[iid]
            or ("Item " .. iid)
        local count = ItemCount(iid)
        if count ~= nil then
            checked = true
            if count == 0 then
                table.insert(tools, { name = nm, kind = "item", iid = iid, icon = IconFor("item", iid),
                                      ready = false, missing = true })
            else
                local start, dur = ReadItemCD(iid)
                local ready = (start == nil) or (start == 0) or (dur <= 1.5)
                local remain = (not ready and start and dur)
                    and math.max(0, (start + dur) - now) or nil
                table.insert(tools, { name = nm, kind = "item", iid = iid, icon = IconFor("item", iid),
                                      ready = ready, remain = remain })
                if ready then table.insert(avail, nm) end
            end
        end
    end

    local registered = #spells + #(s.defItems or {})
    return avail, checked, tools, registered, grp
end
NS.SnapshotAvailability = SnapshotAvailability   -- for harness_charges

-- ============================================================
-- Ignore list management
-- ============================================================

-- Re-pick causes wherever a recap survives. Recap data is kept only for
-- the most recent pull/run that had deaths, so older entries keep the
-- cause they were recorded with — this fixes what is still reviewable.
function NS.RecomputeCauses()
    local function fix(list)
        for _, unit in ipairs(list or {}) do
            for _, d in ipairs(unit.deaths or {}) do
                -- never overwrite a killer the player named themselves
                if d.recap and not d.manualCause then
                    local nm, csrc, amt, sid, ic, aft, av, over = NS.PickCause(d.recap)
                    if nm then
                        d.spellName = nm
                        d.cause = CauseLabel(nm, csrc)
                        d.causeID, d.amount, d.icon = sid, amt, ic or d.icon
                        d.blizzAvoidable, d.overkill = av, over
                        d.tickedAfter = aft
                    end
                end
            end
        end
    end
    for _, enc in pairs(NS.Hist().encounters or {}) do fix(enc.pulls) end
    for _, dg in pairs(NS.Hist().runs or {}) do fix(dg.runs) end
    -- keep the live record in step so /mmdebug flag can't flag a stale cause
    local lr = NS.lastDeathRecord
    if lr and lr.recap and not lr.manualCause then
        local nm, csrc, amt, sid, ic, aft, av, over = NS.PickCause(lr.recap)
        if nm then
            lr.spellName = nm
            lr.cause = CauseLabel(nm, csrc)
            lr.causeID, lr.amount, lr.icon = sid, amt, ic or lr.icon
            lr.blizzAvoidable, lr.overkill = av, over
            lr.tickedAfter = aft
        end
    end
end

function NS.IgnoreSpell(sid)
    if NS.lastPopupKind == "demo" then
        Print("That's the demo card — nothing was changed.")
        return
    end
    if not sid then return end
    local s = MythicMirrorDB.settings
    s.ignored = s.ignored or {}
    local nm = NS.SafeCall(C_Spell and C_Spell.GetSpellName, sid) or ("spell " .. sid)
    s.ignored[sid] = nm
    NS.RecomputeCauses()
    Print(string.format("Ignoring %s — hidden from timelines and never named as a cause. /mmdebug ignore to review.", nm))
end

function NS.UnignoreSpell(sid)
    local s = MythicMirrorDB.settings
    if s.ignored and s.ignored[sid] then
        local nm = s.ignored[sid]
        s.ignored[sid] = nil
        NS.RecomputeCauses()
        Print("No longer ignoring " .. tostring(nm) .. ".")
    end
end

-- ============================================================
-- Group death tracking (roster polling)
-- ============================================================

NS.aliveState = {}       -- [guid] = true/false
NS.groupTicker = nil
NS.groupWatchBroken = false

-- The unit names, made once (owner's performance task, Dec 27): the
-- group poll asks for them twice a second.
local RAID_UNIT, PARTY_UNIT = {}, {}
for i = 1, 40 do RAID_UNIT[i] = "raid" .. i end
for i = 1, 4 do PARTY_UNIT[i] = "party" .. i end
local function IterateUnits(fn)
    local ok, inRaid = pcall(IsInRaid)
    if ok and inRaid then
        local okN, n = pcall(GetNumGroupMembers)
        for i = 1, (okN and n or 0) do fn(RAID_UNIT[i] or ("raid" .. i)) end
    else
        fn("player")
        for i = 1, 4 do
            local u = PARTY_UNIT[i]
            local okE, exists = pcall(UnitExists, u)
            if okE and exists and (not issecretvalue or not issecretvalue(exists)) then
                fn(u)
            end
        end
    end
end

local function RecordGroupDeath(name, classFile)
    local now = GetTime()
    if NS.pull then
        table.insert(NS.pull.groupDeaths, {
            t = now - NS.pull.startTime, name = name, class = classFile,
        })
    end
    if NS.run then
        table.insert(NS.run.groupDeaths, {
            t = now - NS.run.startTime, name = name, class = classFile,
            boss = NS.pull and NS.pull.name or nil,
            -- the boss pull, by its start time: a key's deaths that
            -- mattered are judged inside their own fight (MM_Analysis)
            pullAt = NS.pull and NS.pull.startedAt or nil,
            zone = CurrentZone(),
        })
    end
end

NS.classCache = {}  -- name -> classFile, refreshed while readable

-- One unit of the poll. A named function, not a closure made on every
-- tick (owner's performance task, Dec 27).
local function PollUnit(unit)
    local guid = NS.SafeCall(UnitGUID, unit)
    if not guid then return end

    -- The class cache is refreshed on GROUP_ROSTER_UPDATE; here we
    -- only fill gaps (a unit that joined mid-pull), so the steady-state
    -- poll is one protected call per unit instead of three.
    local name = NS.SafeCall(UnitName, unit)
    if name and NS.classCache[name] == nil then
        local _, cf = NS.SafeCall(UnitClass, unit)
        if cf then NS.classCache[name] = cf end
    end

    local dead = NS.SafeCall(UnitIsDeadOrGhost, unit)
    if dead == nil then
        NS.groupWatchBroken = true  -- API secret on this client; note it
        return
    end
    local connected = NS.SafeCall(UnitIsConnected, unit)
    if connected == false then return end

    if guid == NS.playerGUID and not dead then NS.deathArmed = true end

    local wasAlive = NS.aliveState[guid]
    if wasAlive == nil then
        NS.aliveState[guid] = not dead
    elseif wasAlive and dead then
        NS.aliveState[guid] = false
        -- Debounce: UnitIsDeadOrGhost can flicker alive during the
        -- death/release transition; a real brez re-death takes >3s
        local now = GetTime()
        NS.lastGroupDeath = NS.lastGroupDeath or {}
        if not NS.lastGroupDeath[guid] or (now - NS.lastGroupDeath[guid]) > 3 then
            NS.lastGroupDeath[guid] = now
            name = name or "?"
            RecordGroupDeath(name, NS.classCache[name])
        end
    elseif (not wasAlive) and (not dead) then
        NS.aliveState[guid] = true  -- resurrection
    end
end
local function PollGroup()
    if not (NS.pull or NS.run) then return end
    IterateUnits(PollUnit)
end

function NS.WarmClassCache()
    IterateUnits(function(unit)
        local name = NS.SafeCall(UnitName, unit)
        if name then
            local _, cf = NS.SafeCall(UnitClass, unit)
            if cf then NS.classCache[name] = cf end
        end
    end)
end

local function StartGroupWatch()
    if NS.groupTicker then return end
    NS.aliveState = {}
    PollGroup()  -- primes initial alive states; records no deaths
    NS.groupTicker = C_Timer.NewTicker(0.5, NS.Guard(PollGroup, "poll"))
end

local function StopGroupWatch()
    if NS.pull or NS.run then return end  -- other context still active
    if NS.groupTicker then
        NS.groupTicker:Cancel()
        NS.groupTicker = nil
    end
    NS.aliveState = {}
end

-- ============================================================
-- Boss pull lifecycle
-- ============================================================

local function StartPull(key, name, groupSize)
    -- Demo mode parks the real history and restores it on exit; anything
    -- recorded meanwhile is destroyed by that restore. Refuse to record.
    if ROOT.DemoActive and ROOT.DemoActive() then return end
    -- groupSize (ENCOUNTER_START's): a death in a five-player group
    -- matters on different terms (MM_Analysis, deaths that mattered)
    if issecretvalue and groupSize ~= nil and issecretvalue(groupSize) then groupSize = nil end
    groupSize = tonumber(groupSize)
    if groupSize and groupSize < 1 then groupSize = nil end
    NS.pull = { key = key, name = name, startTime = GetTime(),
                startedAt = time(), groupSize = groupSize,
                deaths = {}, groupDeaths = {} }
    -- Shared references: death inserts flow into SavedVariables state,
    -- so a /reload mid-pull can be recovered.
    MythicMirrorDB.active = MythicMirrorDB.active or {}
    MythicMirrorDB.active.pull = {
        key = key, name = name, startedAt = NS.pull.startedAt,
        groupSize = groupSize,
        deaths = NS.pull.deaths, groupDeaths = NS.pull.groupDeaths,
    }
    NS.deathArmed = true
    StartGroupWatch()
    -- pull start - the panel knows, the chat frame does not need to
    Note("Pull started: " .. name, "verbose")

    -- The dumbest recurring cause of prog deaths is pulling without
    -- consumables. Chat line only — never a popup before a pull.
    local _, _, tools = SnapshotAvailability()
    local missing = {}
    for _, t in ipairs(tools or {}) do
        if t.missing then missing[#missing + 1] = t.name end
    end
    if #missing > 0 then
        MythicMirrorDB.missingTally = MythicMirrorDB.missingTally or {}
        local tally = MythicMirrorDB.missingTally
        local parts = {}
        for _, nm in ipairs(missing) do
            tally[nm] = (tally[nm] or 0) + 1
            parts[#parts + 1] = string.format("%s (%dx tonight)", nm, tally[nm])
        end
        -- missing flask or food is actionable BEFORE the pull
        Note("|cffff9933No " .. table.concat(parts, ", ") .. "|r", "normal")
    end
end

-- [B 1.10.3] B8 (ruling 009, fix 2): an encounter that ends within 2 s
-- with no death is not a pull. EndPull saves nothing for it and leaves
-- the streak alone; every reader of saved pulls leaves such pulls out
-- (they stay in the file). A short pull WITH a death always counts.
-- Works on a saved pull (duration, deaths) and a session-log entry (dur,
-- myDeaths). No recorded length: a pull, as before.
NS.MIN_PULL_SECONDS = 2
function NS.IsZeroLengthPull(p)
    if type(p) ~= "table" then return false end
    local d = tonumber(p.duration or p.dur)
    if not d or d >= NS.MIN_PULL_SECONDS then return false end
    if #(p.deaths or {}) > 0 or #(p.groupDeaths or {}) > 0 then return false end
    if (tonumber(p.myDeaths) or 0) > 0 then return false end
    return true
end
-- The list without them: the same table when none is there.
function NS.CountedPulls(list)
    if type(list) ~= "table" then return list end
    local out
    for i, p in ipairs(list) do
        if NS.IsZeroLengthPull(p) then
            if not out then
                out = {}
                for j = 1, i - 1 do out[j] = list[j] end
            end
        elseif out then
            out[#out + 1] = p
        end
    end
    return out or list
end
-- An encounter record read through that rule (a shallow copy if needed).
function NS.CountedEncounter(enc)
    if type(enc) ~= "table" or type(enc.pulls) ~= "table" then return enc end
    local pl = NS.CountedPulls(enc.pulls)
    if pl == enc.pulls then return enc end
    local c = {}
    for k, v in pairs(enc) do c[k] = v end
    c.pulls = pl
    return c
end

-- A BOSS'S DEATH SUMMARY THAT OUTLASTS ITS PULLS (death history 3,
-- owner, Dec 27). One record per boss and difficulty ("<encounter>-
-- <difficulty>", the pulls' own key), in MythicMirrorCharDB.deathSummary,
-- updated after each saved pull, so pruning old pulls loses no total:
--   pulls, kills        every counted pull saved under the key, and kills
--   bestKill, longest   the fastest kill, the longest pull (seconds)
--   lastTs              the newest pull's start
--   causes[name]        deaths = every death to it, lastPull = the number
--                       (in `pulls`) of the last pull it killed you on
-- A cause is named as the summary's "hasn't killed you" names it:
-- spellName, else cause. Built once from the saved pulls (BuildDeath-
-- Summaries, at login); a pull with no length and no death is no pull.
NS.DEATH_SUMMARY_V = 1
local function SummaryStore()
    local C = NS.Hist()
    C.deathSummary = C.deathSummary or {}
    return C.deathSummary
end
function NS.DeathSummaryOf(key)
    local C = NS.Hist and NS.Hist()
    local all = C and C.deathSummary
    return (type(all) == "table" and key) and all[tostring(key)] or nil
end
local function AddTo(rec, p)
    if type(p) ~= "table" or NS.IsZeroLengthPull(p) then return end
    rec.pulls = rec.pulls + 1
    local dur = tonumber(p.duration or p.dur)
    if p.success then
        rec.kills = rec.kills + 1
        if dur and (not rec.bestKill or dur < rec.bestKill) then rec.bestKill = dur end
    end
    if dur and dur > (rec.longest or 0) then rec.longest = dur end
    local ts = tonumber(p.ts or p.startedAt)
    if ts and ts > (rec.lastTs or 0) then rec.lastTs = ts end
    for _, d in ipairs(type(p.deaths) == "table" and p.deaths or {}) do
        local nm = d.spellName or d.cause
        if nm then
            nm = tostring(nm)
            local c = rec.causes[nm]
            if not c then c = { deaths = 0 }; rec.causes[nm] = c end
            c.deaths = c.deaths + 1
            c.lastPull = rec.pulls
        end
    end
end
local function NewSummary(name)
    return { name = name, pulls = 0, kills = 0, longest = 0, causes = {} }
end
-- one pull just saved under key: add it
function NS.DeathSummaryAdd(key, name, p)
    if not key then return end
    local all = SummaryStore()
    local rec = all[tostring(key)]
    if not rec then rec = NewSummary(name); all[tostring(key)] = rec end
    rec.name = name or rec.name
    AddTo(rec, p)
    return rec
end
-- every boss's record, from its saved pulls, oldest first. Once: at the
-- first login on this version (force: again, as a test or a repair does).
function NS.BuildDeathSummaries(force)
    local C = NS.Hist()
    if not force and C.deathSummaryV == NS.DEATH_SUMMARY_V and type(C.deathSummary) == "table" then return nil end
    local all, n = {}, 0
    for key, enc in pairs(C.encounters or {}) do
        if type(enc) == "table" and type(enc.pulls) == "table" and #enc.pulls > 0 then
            local rec = NewSummary(enc.name)
            for _, p in ipairs(enc.pulls) do AddTo(rec, p) end
            if rec.pulls > 0 then all[tostring(key)] = rec; n = n + 1 end
        end
    end
    C.deathSummary, C.deathSummaryV = all, NS.DEATH_SUMMARY_V
    return n
end

-- THE PRUNE (death history 4, owner, Dec 27), at login, after the
-- summaries above exist, and on the death history only (encounters;
-- keys, the session log and cast logs are not touched):
--   * each boss and difficulty keeps its newest PRUNE_KEEP pulls;
--   * "defensives ready at death" is kept on the newest PRUNE_READY
--     pulls only; older deaths keep everything else (what killed you,
--     when, what you pressed). Without it a death reads "not known",
--     never "none was ready" (availChecked goes with it);
--   * a boss not pulled in PRUNE_IDLE_DAYS loses its pulls; its summary
--     stays (and only when there is one);
--   * a session cut in two keeps its numbers: the first kept pull
--     carries its number in the session (sessionN, NS.PullSessions).
-- What it removed is said once in chat and kept in pruneLog (last 10).
NS.PRUNE_KEEP, NS.PRUNE_READY, NS.PRUNE_IDLE_DAYS = 100, 20, 90
local READY_FIELDS = { "avail", "availChecked", "availGroup", "tools", "toolsRegistered" }
local function PullTime(p)
    local ts = tonumber(type(p) == "table" and (p.ts or p.startedAt))
    if ts then return ts end
    local y, mo, d, h, mi = tostring(type(p) == "table" and p.date or ""):match("^(%d+)%-(%d+)%-(%d+) (%d+):(%d+)")
    if y and type(time) == "function" then
        local ok, t = pcall(time, { year = tonumber(y), month = tonumber(mo), day = tonumber(d),
            hour = tonumber(h), min = tonumber(mi), sec = 0 })
        if ok then return tonumber(t) end
    end
    return nil
end
NS.PullTime = PullTime
function NS.PruneDeathHistory(now)
    local C = NS.Hist()
    now = tonumber(now) or ((type(time) == "function") and tonumber(time())) or nil
    local sums = type(C.deathSummary) == "table" and C.deathSummary or {}
    local out = { at = now, pulls = 0, ready = 0, idle = 0, idlePulls = 0, bosses = {} }
    local drop = {}
    for key, enc in pairs(C.encounters or {}) do
        if type(enc) == "table" and type(enc.pulls) == "table" and #enc.pulls > 0 then
            local list = enc.pulls
            local newest
            for _, p in ipairs(list) do
                local t = PullTime(p)
                if t and (not newest or t > newest) then newest = t end
            end
            if now and newest and now - newest >= NS.PRUNE_IDLE_DAYS * 86400 and sums[tostring(key)] then
                drop[#drop + 1] = key
                out.idle, out.idlePulls = out.idle + 1, out.idlePulls + #list
                out.bosses[#out.bosses + 1] = tostring(enc.name or key)
            else
                local cut = #list - NS.PRUNE_KEEP
                if cut > 0 then
                    local at = ROOT.PullSessions and ROOT.PullSessions(list) or nil
                    local kept = {}
                    for i = cut + 1, #list do kept[#kept + 1] = list[i] end
                    if at and at[cut] and at[cut + 1] and at[cut].s == at[cut + 1].s then
                        kept[1].sessionN = at[cut + 1].n
                    end
                    enc.pulls, list = kept, kept
                    out.pulls = out.pulls + cut
                end
                for i = 1, #list - NS.PRUNE_READY do
                    for _, d in ipairs(type(list[i].deaths) == "table" and list[i].deaths or {}) do
                        local had = false
                        for _, f in ipairs(READY_FIELDS) do
                            if d[f] ~= nil then d[f] = nil; had = true end
                        end
                        if had then out.ready = out.ready + 1 end
                    end
                end
            end
        end
    end
    for _, key in ipairs(drop) do C.encounters[key] = nil end
    if out.pulls + out.ready + out.idle > 0 then
        C.pruneLog = C.pruneLog or {}
        table.insert(C.pruneLog, out)
        while #C.pruneLog > 10 do table.remove(C.pruneLog, 1) end
        local bits = {}
        if out.pulls > 0 then
            bits[#bits + 1] = string.format("%s removed (each boss keeps its newest %d)",
                NS.Plural(out.pulls, "old pull"), NS.PRUNE_KEEP)
        end
        if out.ready > 0 then
            bits[#bits + 1] = string.format("which defensives were ready dropped on %s older than your last %d pulls",
                NS.Plural(out.ready, "death"), NS.PRUNE_READY)
        end
        if out.idle > 0 then
            bits[#bits + 1] = string.format("%s on %s not pulled in %d days removed, their summaries kept",
                NS.Plural(out.idlePulls, "pull"), NS.Plural(out.idle, "boss", "bosses"), NS.PRUNE_IDLE_DAYS)
        end
        Note("Death history tidied: " .. table.concat(bits, "; ") .. ".", "normal")
    end
    NS.lastPrune = out
    return out
end

-- HITS ARE KEPT FOR TWO DEATHS' PULLS ONLY. Recaps (the last hits before
-- a death) are kept for the newest pull or key that had deaths, so
-- SavedVariables doesn't bloat over a tier; a clean pull erases nothing.
-- Release 1, task 8: also for the newest death that COUNTED (MM_Analysis,
-- "Deaths that mattered"), which Stay Alive shows in four hits. It is
-- often on an older pull: the newest pull's deaths can all have come
-- after that pull was lost. Run after the new pull or key is saved.
local function TrimRecaps(list, isRun, sizeKey)
    if type(list) ~= "table" then return end
    local newest
    for i = #list, 1, -1 do
        if #((list[i] and list[i].deaths) or {}) > 0 then newest = i; break end
    end
    if not newest then return end
    local keep
    for i = #list, 1, -1 do
        local ok, c
        if isRun then ok, c = pcall(NS.RunDeathsThatMattered, list[i])
        else ok, c = pcall(NS.PullDeathsThatMattered, list[i], sizeKey) end
        if ok and type(c) == "table" and #c > 0 then
            -- the latest in the fight (Coach.lua's LastCountedDeath picks the same one)
            keep = c[1]
            for _, d in ipairs(c) do
                if (tonumber(d.t) or 0) >= (tonumber(keep.t) or 0) then keep = d end
            end
            break
        end
    end
    for i, prev in ipairs(list) do
        if i ~= newest then
            for _, d in ipairs(prev.deaths or {}) do
                if d ~= keep then d.recap = nil end
            end
        end
    end
end
NS.TrimRecaps = TrimRecaps   -- harness_stayalive

local function EndPull(success)
    local p = NS.pull
    if not p then return end
    NS.pull = nil
    if MythicMirrorDB.active then MythicMirrorDB.active.pull = nil end
    StopGroupWatch()

    local duration = GetTime() - p.startTime
    -- [B 1.10.3] B8: not a pull; nothing saved, no streak step
    if NS.IsZeroLengthPull({ duration = duration, deaths = p.deaths,
                             groupDeaths = p.groupDeaths }) then
        Note(string.format("Encounter ended after %s with no death: not counted as a pull.",
            NS.FormatTime(duration)), "verbose")
        return
    end
    local store = GetEncounterStore(p.key, p.name)
    -- Recaps: TrimRecaps, once the pull is in the list (below).
    table.insert(store.pulls, {
        -- A REAL TIMESTAMP, not just a display string.
        --
        -- SelectedDeathKey merges this boss's difficulty buckets at read
        -- time and sorts the combined list by `ts or startedAt`. Nothing
        -- ever wrote either, so every pull sorted equal and the
        -- comparator fell through to the date string - which is minute
        -- resolution. Two pulls in the same minute, which is a wipe and
        -- an instant reset, then ordered arbitrarily, and the order
        -- decides both the "Pull N" labels and which death the tab
        -- calls your last one.
        --
        -- Additive: records written before this field existed still
        -- sort by date, exactly as they do today.
        ts = p.startedAt,
        date = date("%Y-%m-%d %H:%M"),
        duration = duration,
        success = success and true or false,
        groupSize = p.groupSize,
        deaths = p.deaths,
        groupDeaths = p.groupDeaths,
    })
    -- the boss's lasting summary (death history 3)
    NS.DeathSummaryAdd(p.key, p.name, store.pulls[#store.pulls])
    TrimRecaps(store.pulls, false, p.key)
    -- Bounded. sessionLog is capped and recaps are pruned, but the
    -- per-encounter pull list never was: a guild doing 400 pulls a boss
    -- across eight bosses on three characters carries tens of thousands
    -- of entries, each with a groupDeaths array, through every /reload.
    while #store.pulls > 300 do table.remove(store.pulls, 1) end
    NS.lastKey = p.key
    -- release 1, task 5: the coach's follow-up on deaths, once per pull
    local ROOT = NS.ROOT
    if ROOT and ROOT.CoachAfterPull then pcall(ROOT.CoachAfterPull, p.key) end

    -- Clean-pull streak (feature #2): the most motivating number
    local st = (MythicMirrorCharDB and MythicMirrorCharDB.streak)
        or { current = 0, record = 0 }
    if MythicMirrorCharDB then MythicMirrorCharDB.streak = st end
    st.newRecord = nil  -- runtime-only flag, never persisted
    if #p.deaths == 0 then
        st.current = st.current + 1
        NS.streakNewRecord = st.current > (st.record or 0)
        if NS.streakNewRecord then st.record = st.current end
    else
        st.current = 0
        NS.streakNewRecord = false
    end

    -- Global chronological log for session pace analytics
    -- (myDeaths stamped per-pull: fuels streak history + fatigue stats)
    NS.Hist().sessionLog = NS.Hist().sessionLog or {}
    table.insert(NS.Hist().sessionLog, {
        ts = p.startedAt, endTs = time(),
        dur = duration, name = p.name,
        success = success and true or false,
        myDeaths = #p.deaths,
    })
    while #NS.Hist().sessionLog > 400 do
        table.remove(NS.Hist().sessionLog, 1)
    end

    -- the result of a pull: "Everything" only since task 10, when "Pull
    -- results" became the one line with the fix (SPEC-2.0: after a pull,
    -- one chat line with the fix, if chat messages are on)
    Note(string.format("Pull ended (%s) after %s. Group deaths: %d. %s recorded for %s.",
        success and "KILL" or "wipe", NS.FormatTime(duration),
        #p.groupDeaths, NS.Plural(#store.pulls, "pull"), p.name), "verbose")
    -- the fix, once, after the pull is saved and compared; Coach.lua's
    -- CoachChat says nothing while chat messages are Quiet
    C_Timer.After(1, NS.Guard(function()
        -- task 11: the casting follow-up, once Rotation.lua has saved and
        -- compared the pull, and before the chat line says the fix
        if ROOT and ROOT.CoachAfterCasts then pcall(ROOT.CoachAfterCasts, p.key) end
        if ROOT and ROOT.CoachChat then ROOT.CoachChat(false) end
    end, "coachchat"))

    local mode = MythicMirrorDB.settings.popup
    -- Smart mode must not hide the streak record — that is exactly the
    -- kind of "notable" it exists to surface.
    local showFull = (mode == "all")
        or (mode == "wipes" and not success)
        or (mode == "smart" and (success or #p.deaths > 0 or NS.streakNewRecord))
    if showFull then
        C_Timer.After(1.5, NS.Guard(function()
            if NS.ShowEncounterPopup then NS.ShowEncounterPopup(p.key) end
        end, "popup"))
    elseif mode == "smart" and not success then
        -- restates the line above with a tab pointer
        Note(string.format("Pull %d (wipe, %s) — no personal deaths. The SURVIVAL tab (/hind) has the full card.",
            #store.pulls, NS.FormatTime(duration)), "verbose")
    end
end

-- ============================================================
-- M+ run lifecycle
-- ============================================================

local function StartRun(mapID)
    -- Demo mode parks the real history and restores it on exit; anything
    -- recorded meanwhile is destroyed by that restore. Refuse to record.
    if ROOT.DemoActive and ROOT.DemoActive() then return end
    local name, _, timeLimit = NS.SafeCall(C_ChallengeMode.GetMapUIInfo, mapID)
    local level, affixIDs = NS.SafeCall(C_ChallengeMode.GetActiveKeystoneInfo)
    local affixes
    if type(affixIDs) == "table" and not (issecrettable and issecrettable(affixIDs)) then
        affixes = {}
        for _, id in ipairs(affixIDs) do
            if type(id) == "number" then table.insert(affixes, id) end
        end
    end
    NS.run = {
        mapID = mapID,
        name = name or ("Dungeon " .. tostring(mapID)),
        timeLimit = timeLimit,
        level = level or 0,
        affixes = affixes,
        startTime = GetTime(),
        startedAt = time(),
        deaths = {}, groupDeaths = {},
    }
    MythicMirrorDB.active = MythicMirrorDB.active or {}
    MythicMirrorDB.active.run = {
        mapID = mapID, name = NS.run.name, timeLimit = timeLimit,
        level = NS.run.level, startedAt = NS.run.startedAt,
        deaths = NS.run.deaths, groupDeaths = NS.run.groupDeaths,
    }
    NS.deathArmed = true
    StartGroupWatch()
    -- run start
    Note(string.format("M+ run started: %s +%d", NS.run.name, NS.run.level), "normal")
end

local function EndRun(status, timeMs)
    local r = NS.run
    if not r then return end
    NS.run = nil
    if MythicMirrorDB.active then MythicMirrorDB.active.run = nil end
    StopGroupWatch()

    local partyDeaths, timeLost
    if C_ChallengeMode and C_ChallengeMode.GetDeathCount then
        partyDeaths, timeLost = NS.SafeCall(C_ChallengeMode.GetDeathCount)
    end

    local store = GetDungeonStore(r.mapID, r.name, r.timeLimit)
    -- Recaps: TrimRecaps, once the key is in the list (below).
    table.insert(store.runs, {
        date = date("%Y-%m-%d %H:%M"),
        level = r.level,
        status = status,
        affixes = r.affixes,
        timeSec = timeMs and (timeMs / 1000) or (GetTime() - r.startTime),
        deaths = r.deaths,
        groupDeaths = r.groupDeaths,
        partyDeaths = partyDeaths,
        timeLost = timeLost,
    })
    TrimRecaps(store.runs, true)
    -- Bounded, exactly as store.pulls is. This cap was written for pulls
    -- and never reached the M+ path, so a key-heavy season grew this list
    -- without limit, each entry carrying a groupDeaths array.
    while #store.runs > 300 do table.remove(store.runs, 1) end
    NS.lastRunKey = tostring(r.mapID)

    local extra = ""
    if partyDeaths then
        extra = string.format(" Party deaths: %d%s.", partyDeaths,
            timeLost and (" (" .. NS.FormatTime(timeLost) .. " lost)") or "")
    end
    -- run result
    Note(string.format("Run ended (%s): %s +%d — your deaths: %d.%s /mmdebug run for report",
        status, r.name, r.level, #r.deaths, extra), "verbose")   -- task 10: the fix line instead
    if status ~= "abandoned" then
        C_Timer.After(1, NS.Guard(function()
            if ROOT and ROOT.CoachChat then ROOT.CoachChat(true) end
        end, "coachchat"))
    end

    if status ~= "abandoned" and MythicMirrorDB.settings.popup ~= "off" then
        local rkey = tostring(r.mapID)
        C_Timer.After(2, NS.Guard(function()
            if NS.ShowRunPopup then NS.ShowRunPopup(rkey) end
        end, "popup"))
    end
end

local function OnChallengeCompleted()
    if not NS.run then return end
    local timeMs, onTime
    if C_ChallengeMode.GetChallengeCompletionInfo then
        local ok, info = pcall(C_ChallengeMode.GetChallengeCompletionInfo)
        if ok and type(info) == "table" and (not issecrettable or not issecrettable(info)) then
            local ok2, t, ot = pcall(function() return info.time, info.onTime end)
            if ok2 then timeMs, onTime = t, ot end
        end
    end
    if timeMs == nil and C_ChallengeMode.GetCompletionInfo then
        local _, _, t, ot = NS.SafeCall(C_ChallengeMode.GetCompletionInfo)
        timeMs, onTime = t, ot
    end
    if issecretvalue and timeMs and issecretvalue(timeMs) then timeMs = nil end
    EndRun(onTime and "timed" or "depleted", timeMs)
end

-- ============================================================
-- Own-death recording (with cause + position)
-- ============================================================

local function OnPlayerDead()
    local now = GetTime()
    -- SELF-CORRECT THE ARMING GATE.
    --
    -- deathArmed is cleared on every death and set again by
    -- PLAYER_ALIVE / PLAYER_UNGHOST / the roster poll. If any of those
    -- is missed once - released as a ghost, resurrected in a way that
    -- does not fire them, a reload while dead - the gate stays shut and
    -- EVERY later death is discarded in silence. That failure looks
    -- exactly like "I died and the addon showed nothing".
    --
    -- Checking UnitIsDeadOrGhost here would never help: this runs
    -- because the player just died, so they are dead by definition.
    -- Elapsed time is what actually separates a new death from a
    -- double-fired event, and the gate exists only to stop the latter.
    -- Ten seconds is far longer than any duplicate burst and far
    -- shorter than the time it takes to die twice for real.
    if NS.deathArmed == false and NS.lastDeathAt
        and (now - NS.lastDeathAt) > 10 then
        NS.deathArmed = true
    end
    -- Debounce: guards against double-fired PLAYER_DEAD creating
    -- phantom ±0s duplicate deaths; real brez re-deaths take longer
    -- Two independent guards. (1) A 0.5s floor: no genuine second death
    -- can occur that fast, since it requires a resurrect. (2) The arming
    -- gate: no further death until we have seen the player alive again.
    if NS.lastDeathAt and (now - NS.lastDeathAt) < 0.5 then return end
    if NS.deathArmed == false then return end
    NS.deathArmed = false
    NS.lastDeathAt = now
    local cause, source, amount, causeID, timeline, causeIcon, tickedAfter, blizzAv, overkill, maxHp = TryGetDeathCause()
    local rawName = cause
    cause = cause and CauseLabel(cause, source) or cause
    local py, px = NS.SafeCall(UnitPosition, "player")
    local mapID
    if not px and C_Map and C_Map.GetBestMapForUnit then
        mapID = NS.SafeCall(C_Map.GetBestMapForUnit, "player")
    end
    local avail, availChecked, tools, toolsRegistered, availGroup =
        SnapshotAvailability()
    -- release 1, task 3: what you pressed in the 10 s before, and when
    local pressed = NS.PressedBefore(now, 10)

    local record = {
        cause = cause, spellName = rawName, causeID = causeID, amount = amount,
        icon = causeIcon, tickedAfter = tickedAfter,
        blizzAvoidable = blizzAv, overkill = overkill,
        avail = avail, availChecked = availChecked, tools = tools,
        availGroup = availGroup,
        toolsRegistered = toolsRegistered,
        pressed = pressed, pressedChecked = pressed ~= nil,
        recap = timeline, maxHp = maxHp,
        zone = CurrentZone(), px = px, py = py, mapID = mapID,
    }
    NS.lastDeathRecord = record

    -- Second guard: the same death re-read from an unchanged recap.
    -- Requires a known cause, so two unattributed deaths are never
    -- collapsed, and it applies to runs as well as pulls.
    local function IsRepeat(list, base)
        local prev = list and list[#list]
        if not prev or causeID == nil or prev.causeID == nil then return false end
        if prev.causeID ~= causeID or prev.amount ~= amount then return false end
        return (now - ((base or 0) + (prev.t or 0))) < 30
    end
    if (NS.pull and IsRepeat(NS.pull.deaths, NS.pull.startTime))
       or (NS.run and IsRepeat(NS.run.deaths, NS.run.startTime)) then
        -- a client quirk we handled; nothing for the player to do
        Note("Ignored a duplicate death report from the client.", "verbose")
        return
    end

    local refs = { record }
    if NS.pull then
        local d = {}
        for k, v in pairs(record) do d[k] = v end
        d.t = now - NS.pull.startTime
        table.insert(NS.pull.deaths, d)
        table.insert(refs, d)
    end
    if NS.run then
        local d = {}
        for k, v in pairs(record) do d[k] = v end
        d.t = now - NS.run.startTime
        d.boss = NS.pull and NS.pull.name or nil
        d.pullAt = NS.pull and NS.pull.startedAt or nil
        table.insert(NS.run.deaths, d)
        table.insert(refs, d)
    end
    -- A DEATH WITH NO PULL IS STILL A DEATH.
    --
    -- Both branches above need an active pull or run. Dying on trash in
    -- a dungeon that is not a keystone gives you neither:
    -- ENCOUNTER_START does not fire for trash, and CHALLENGE_MODE_START
    -- does not fire outside a keystone. The record was built, kept in
    -- lastDeathRecord, and attached to nothing - so the Survival tab
    -- showed nothing at all for a death that plainly happened.
    --
    -- Trash deaths are worth reviewing: the cause, the damage that led
    -- into it and which defensives were up are all local facts that
    -- need no reference. They are kept per zone, newest first, and
    -- capped so a long session cannot grow this without bound.
    if not NS.pull and not NS.run then
        MythicMirrorCharDB.looseDeaths = MythicMirrorCharDB.looseDeaths or {}
        -- A blank zone becomes its own bucket and the death vanishes
        -- from the zone the player is standing in - a live run showed
        -- "7 deaths: x1, Voidscar Arena x6", one of them orphaned under
        -- an empty key. Treat blank as unknown so it groups predictably.
        local zone = CurrentZone()
        if zone == nil or zone == "" then zone = "Unknown zone" end
        local list = MythicMirrorCharDB.looseDeaths[zone]
        if not list then list = {} MythicMirrorCharDB.looseDeaths[zone] = list end
        local d = {}
        for k, v in pairs(record) do d[k] = v end
        d.at = time()
        table.insert(list, 1, d)
        while #list > 20 do table.remove(list) end
        table.insert(refs, d)
    end

    -- Recap events often aren't populated the instant PLAYER_DEAD
    -- fires; retry once shortly after and patch the stored records.
    -- RETRY MORE THAN ONCE.
    --
    -- MEASURED: a live death recorded with "no cause" while the meter
    -- reported recap id 61 for it, and a manual probe moments later
    -- returned ten full events for the same id. The recap is simply not
    -- ready 0.7s after PLAYER_DEAD - releasing, the death animation and
    -- the client's own recap build all take longer than that.
    --
    -- Three attempts across five seconds, stopping at the first that
    -- answers. A death whose cause never resolves is still kept; it
    -- just says so rather than inventing one.
    if not cause then
        local tries = { 0.7, 2.0, 5.0 }
        local resolved = false
        for _, delay in ipairs(tries) do
            C_Timer.After(delay, function()
                if resolved then return end
                local c2, s2, a2, cid2, tl2, ic2, aft2, av2, ov2, mh2 =
                    TryGetDeathCause()
                if c2 then
                    resolved = true
                    local raw2 = c2
                    c2 = CauseLabel(c2, s2) or c2
                    for _, d in ipairs(refs) do
                        d.cause, d.spellName, d.causeID, d.amount, d.recap,
                            d.icon = c2, raw2, cid2, a2, tl2, ic2
                        d.blizzAvoidable, d.overkill = av2, ov2
                        d.tickedAfter = aft2
                        d.maxHp = mh2 or d.maxHp
                    end
                    -- A CORRECTION TO A LINE QUIET NEVER PRINTED.
                    --
                    -- The recap resolves up to five seconds after the
                    -- death, so this amends the "Death recorded" line
                    -- above. On quiet there is no line to amend, and the
                    -- card has already been repainted by the Refresh
                    -- below, so the panel is correct either way.
                    Note("Death cause resolved: " .. c2, "verbose")
                    if ROOT.Refresh then ROOT.Refresh() end
                end
            end)
        end
    end
    if NS.pull or NS.run then
        -- Personal tools keep the old phrasing; group cooldowns are
        -- named as group cooldowns, because "Power Word: Barrier was
        -- up!" addressed to the player who died reads as a personal
        -- miss when it is a call the group budgets together.
        local upTxt = ""
        if availChecked and #avail > 0 then
            upTxt = " — " .. table.concat(avail, ", ") .. " was up!"
        elseif availChecked and availGroup and #availGroup > 0 then
            upTxt = " — group cooldowns were up ("
                .. table.concat(availGroup, ", ") .. ")"
        end
        -- A TRASH DEATH IS NOT A PULL RESULT.
        --
        -- This was an unconditional Print, so it ignored chatLevel
        -- entirely and fired on quiet - which is the default. In a key
        -- you die to trash, so an evening of pulls printed a line per
        -- death plus a defensive list plus a zone name into the frame
        -- the player is using to run the group. That is the exact noise
        -- the three levels were added to remove, at the one call site
        -- that never got converted.
        --
        -- Levelled by what the player asked for, not by what happened:
        -- "Pull results" means the result of a pull, so a boss death
        -- belongs there and a death to trash between bosses does not.
        -- Everything still reaches the SURVIVAL tab, which is where the
        -- full card lives and always did.
        Note(string.format("Death recorded%s%s%s",
            cause and (" (" .. cause .. ")") or "",
            upTxt,
            (NS.run and not NS.pull) and (" — trash @ " .. CurrentZone()) or ""),
            (NS.run and not NS.pull) and "verbose" or "normal")
    end
end

-- ============================================================
-- Reload/DC recovery: resume a still-live M+ run, or file
-- interrupted pulls/runs instead of silently losing them
-- ============================================================

local function ResumeOrFileActive()
    local act = MythicMirrorDB.active
    if not act then return end

    if act.pull then
        local a = act.pull
        local inProg = NS.SafeCall(C_InstanceEncounter
            and C_InstanceEncounter.IsEncounterInProgress)
        if inProg then
            NS.pull = {
                key = a.key, name = a.name, startedAt = a.startedAt,
                groupSize = a.groupSize,
                startTime = GetTime() - math.max(0, time() - a.startedAt),
                deaths = a.deaths or {}, groupDeaths = a.groupDeaths or {},
            }
            a.deaths, a.groupDeaths = NS.pull.deaths, NS.pull.groupDeaths
            StartGroupWatch()
            Note("Resumed live pull after reload: " .. a.name, "normal")
        else
            local store = GetEncounterStore(a.key, a.name)
            local ad = a.deaths or {}
            if #ad > 0 then
                local cst = MythicMirrorCharDB and MythicMirrorCharDB.streak
                if cst then cst.current = 0 end
            end
            table.insert(store.pulls, {
                -- Same field as the normal path. A recovered pull that
                -- sorted by date alone landed next to whatever else
                -- happened that minute, which for a disconnect mid-pull
                -- is usually the pull that followed it.
                ts = a.startedAt,
                date = date("%Y-%m-%d %H:%M", a.startedAt),
                duration = math.max(0, time() - a.startedAt),
                success = false,
                groupSize = a.groupSize,
                deaths = ad,
                groupDeaths = a.groupDeaths or {},
            })
            NS.DeathSummaryAdd(a.key, a.name, store.pulls[#store.pulls])
            TrimRecaps(store.pulls, false, a.key)
            while #store.pulls > 300 do table.remove(store.pulls, 1) end
            NS.lastKey = a.key
            act.pull = nil
            Note("Recovered interrupted pull on " .. a.name
                .. " as a wipe.", "normal")
        end
    end

    if act.run then
        local a = act.run
        local live = NS.SafeCall(C_ChallengeMode and C_ChallengeMode.IsChallengeModeActive)
        if live then
            NS.run = {
                mapID = a.mapID, name = a.name, timeLimit = a.timeLimit,
                level = a.level, startedAt = a.startedAt,
                startTime = GetTime() - math.max(0, time() - a.startedAt),
                deaths = a.deaths or {}, groupDeaths = a.groupDeaths or {},
            }
            StartGroupWatch()
            Note("Resumed live M+ run after reload: " .. a.name
                .. " +" .. (a.level or 0), "normal")
        else
            local store = GetDungeonStore(a.mapID, a.name, a.timeLimit)
            table.insert(store.runs, {
                date = date("%Y-%m-%d %H:%M", a.startedAt),
                level = a.level, status = "abandoned",
                timeSec = math.max(0, time() - a.startedAt),
                deaths = a.deaths or {},
                groupDeaths = a.groupDeaths or {},
            })
            while #store.runs > 300 do table.remove(store.runs, 1) end
            NS.lastRunKey = tostring(a.mapID)
            act.run = nil
            Note("Recovered interrupted M+ run on " .. a.name
                .. " as abandoned.", "normal")
        end
    end
end

-- ============================================================
-- Auto combat logging (feeds the external analyzer)
-- ============================================================

local function MaybeAutoLog()
    if not MythicMirrorDB.settings.autolog then return end
    local ok, inInstance, instanceType = pcall(IsInInstance)
    if not ok then return end
    if not (inInstance and (instanceType == "raid" or instanceType == "party")) then
        -- We turned logging on; we turn it off. Left running, the file
        -- grows by gigabytes across an evening of world content. Only
        -- touch it if WE enabled it - a manual /combatlog is respected.
        if NS.weEnabledLogging then
            NS.weEnabledLogging = false
            local ok2, logging = pcall(LoggingCombat)
            if ok2 and logging then
                pcall(LoggingCombat, false)
                Note("Combat logging disabled (left the instance).",
                    "normal")
            end
        end
        return
    end
    if inInstance and (instanceType == "raid" or instanceType == "party") then
        local ok2, logging = pcall(LoggingCombat)
        if ok2 and not logging then
            pcall(LoggingCombat, true)
            NS.weEnabledLogging = true
            local adv = NS.SafeCall(C_CVar and C_CVar.GetCVar, "advancedCombatLogging")
            if adv ~= "1" then
                pcall(C_CVar.SetCVar, "advancedCombatLogging", "1")
                if not MythicMirrorDB.settings.advNoticeShown then
                    MythicMirrorDB.settings.advNoticeShown = true
                    -- ungated: this writes a CVar on their client, once
                    -- ever. A setting changed on someone's machine is
                    -- not noise about a pull, and "quiet" was never
                    -- meant to cover it.
                    Print("Enabled Advanced Combat Logging (one-time setup) so WoWCombatLog.txt has full data.")
                end
            end
            -- Every instance entry, on a setting the player turned on
            -- once and does not need reminding of on each zone-in.
            -- The one-time Advanced Combat Logging notice above stays
            -- unconditional: that changes a CVar on their client, which
            -- they are entitled to be told about whatever this is set to.
            Note("Combat logging on - writing WoWCombatLog.txt so this run"
                .. " can be uploaded or reviewed later. /hind autolog to stop.",
                "normal")
        end
    end
end

-- ============================================================
-- Event frame
-- ============================================================

-- Standalone detection CANNOT run at file scope: addons load
-- alphabetically absent dependency edges, and Hindsight < MythicMirror,
-- so IsAddOnLoaded("MythicMirror") was always false here. The check now
-- runs in PLAYER_LOGIN (all addons are loaded by then), which
-- unregisters the recording events if the standalone is present.
-- ## OptionalDeps: MythicMirror in the TOC also forces it to load first,
-- belt and braces.
NS.standaloneDetected = false
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
pcall(f.RegisterEvent, f, "PLAYER_SPECIALIZATION_CHANGED")
pcall(f.RegisterEvent, f, "TRAIT_CONFIG_UPDATED")
-- Preset events (spec/trait changes) are registered separately from
-- RECORDING_EVENTS: the standalone gate must not unregister them, since
-- they maintain the local defensive registry either way.
local RECORDING_EVENTS = {
    "PLAYER_ENTERING_WORLD", "PLAYER_DEAD",
    "ENCOUNTER_START", "ENCOUNTER_END",
    "CHALLENGE_MODE_START", "CHALLENGE_MODE_COMPLETED",
    "CHALLENGE_MODE_RESET", "GROUP_ROSTER_UPDATE",
    "PLAYER_ALIVE", "PLAYER_UNGHOST",
}
for _, ev in ipairs(RECORDING_EVENTS) do
    f:RegisterEvent(ev)
end
-- cooldown durations are readable out of combat; refresh after each pull
pcall(f.RegisterEvent, f, "PLAYER_REGEN_ENABLED")

-- New 12.0 death events — payloads undocumented to us, so register
-- guardedly and expose a sniffer (/mmdebug sniff) to inspect them live.
NS.sniff = false
local sniffEvents = { "UNIT_DIED", "PLAYER_TARGET_DIED", "PARTY_KILL" }
for _, ev in ipairs(sniffEvents) do
    pcall(f.RegisterEvent, f, ev)
end

local function ApplyStandaloneGate(frame)
    NS.standaloneDetected = StandaloneLoaded()
    if not NS.standaloneDetected then return end
    for _, ev in ipairs(RECORDING_EVENTS) do
        pcall(frame.UnregisterEvent, frame, ev)
    end
    for _, ev in ipairs(sniffEvents) do
        pcall(frame.UnregisterEvent, frame, ev)
    end
end

local function Sniff(event, ...)
    if not NS.sniff then return end
    local parts = { "|cffff9900sniff|r " .. event .. ":" }
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if issecretvalue and issecretvalue(v) then
            table.insert(parts, "[SECRET]")
        else
            table.insert(parts, tostring(v))
        end
    end
    print(table.concat(parts, " "))
end

local function CoreOnEvent(self, event, ...)
    if event == "UNIT_DIED" or event == "PLAYER_TARGET_DIED" or event == "PARTY_KILL" then
        Sniff(event, ...)

    elseif event == "PLAYER_DEAD" then
        OnPlayerDead()

    elseif event == "ENCOUNTER_START" then
        local encounterID, encounterName, difficultyID, groupSize = ...
        StartPull(tostring(encounterID) .. "-" .. tostring(difficultyID), encounterName, groupSize)

    elseif event == "ENCOUNTER_END" then
        local _, _, _, _, success = ...
        EndPull(success == 1)

    elseif event == "CHALLENGE_MODE_START" then
        local mapID = ...
        StartRun(mapID)

    elseif event == "CHALLENGE_MODE_COMPLETED" then
        OnChallengeCompleted()

    elseif event == "CHALLENGE_MODE_RESET" then
        if NS.run then EndRun("abandoned") end

    elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
        if not (NS.SafeCall(UnitIsDeadOrGhost, "player")) then
            NS.deathArmed = true
        end

    elseif event == "GROUP_ROSTER_UPDATE" then
        -- bursts hard during raid formation; once a second is plenty
        local now = GetTime()
        if not NS.lastWarm or (now - NS.lastWarm) > 1 then
            NS.lastWarm = now
            NS.WarmClassCache()
        end

    elseif event == "PLAYER_SPECIALIZATION_CHANGED"
        or event == "TRAIT_CONFIG_UPDATED" then
        -- Talented defensives (Dark Pact, Unending Resolve...) fail
        -- IsPlayerSpell at PLAYER_LOGIN because talent data is not
        -- loaded yet; the login-only preset pass registered nothing and
        -- the first death of the night recorded without them. Re-run
        -- whenever talent knowledge changes - AddUnique and
        -- removedByUser keep it idempotent.
        NS.ApplyClassPresets()

    elseif event == "PLAYER_REGEN_ENABLED" then
        NS.CacheCooldowns()
    elseif event == "PLAYER_ENTERING_WORLD" then
        NS.playerGUID = NS.playerGUID or NS.SafeCall(UnitGUID, "player")
        -- Presets applied at PLAYER_LOGIN silently no-op when the
        -- spellbook isn't populated yet (IsPlayerSpell returns false for
        -- everything) - which left death cards showing only items for
        -- the whole night. Re-apply once the world is actually loaded;
        -- AddUnique and removedByUser make this idempotent.
        C_Timer.After(3, function()
            if NS.ApplyClassPresets then NS.ApplyClassPresets() end
            NS.CacheCooldowns()
        end)
        MaybeAutoLog()
        C_Timer.After(2, function()
            -- belt and braces: talents are certainly loaded by now
            if NS.ApplyClassPresets then NS.ApplyClassPresets() end
        end)
        NS.WarmClassCache()
        if not NS.resumeChecked then
            NS.resumeChecked = true
            ResumeOrFileActive()
        end
        if NS.run and C_ChallengeMode and C_ChallengeMode.IsChallengeModeActive then
            local active = NS.SafeCall(C_ChallengeMode.IsChallengeModeActive)
            if active == false then EndRun("abandoned") end
        end

    elseif event == "ADDON_LOADED" then
        local name = ...
        if name == ADDON_NAME then InitDB() end

    elseif event == "PLAYER_LOGIN" then
        ApplyStandaloneGate(self)
        NS.watchSince = GetTime()
        C_Timer.After(5, function() NS.CacheCooldowns() end)
        local C = NS.Hist()
        if C.migratedNote then
            Print(string.format(
                "Death history is now per character. %d records moved to this one.",
                C.migratedNote))
            C.migratedNote = nil
        end
        NS.playerGUID = NS.SafeCall(UnitGUID, "player")
        -- death history 3: each boss's lasting summary, built once from
        -- the saved pulls
        local okB, nB = pcall(NS.BuildDeathSummaries)
        if okB and nB then Note(string.format("Death summaries built for %d boss %s.", nB,
            nB == 1 and "difficulty" or "difficulties"), "verbose") end
        -- death history 4: then the prune, only once the summaries exist
        if okB and NS.Hist().deathSummaryV == NS.DEATH_SUMMARY_V then pcall(NS.PruneDeathHistory) end
        -- "6x tonight" has to mean tonight
        MythicMirrorDB.missingTally = {}
        NS.ApplyClassPresets()
    end
end
f:SetScript("OnEvent", NS.Guard(CoreOnEvent, "core"))

-- ============================================================
-- Slash commands
-- ============================================================

-- The standalone slash command stays available for the recording layer's
-- own diagnostics, under /mmdebug so it cannot be confused with Hindsight.
SLASH_MYTHICMIRROR1 = "/mmdebug"
SlashCmdList["MYTHICMIRROR"] = function(msg)
    local cmd, rest = msg:match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()

    if cmd == "" then
        -- ToggleConfig never came across in the merge; the defensives
        -- picker on the root namespace is the config window now.
        if ROOT.ToggleSettings then ROOT.ToggleSettings()
        else Print("Config window unavailable - Settings.lua failed to load.") end
    elseif cmd == "start" then
        StartPull("manual-" .. (rest ~= "" and rest or "Test"), rest ~= "" and rest or "Test")
    elseif cmd == "stop" then
        EndPull(rest:lower() == "kill")
    elseif cmd == "report" then
        NS.Report(rest ~= "" and rest or nil)
    elseif cmd == "run" then
        NS.RunReport(rest ~= "" and rest or nil)
    elseif cmd == "runs" then
        Print("Recorded dungeons:")
        for key, d in pairs(NS.Hist().runs) do
            print(string.format("  %s — %s (%s)", key, d.name, NS.Plural(#d.runs, "run")))
        end
    elseif cmd == "list" then
        Print("Recorded encounters:")
        for key, enc in pairs(NS.Hist().encounters) do
            print(string.format("  %s — %s (%s)", key, enc.name,
                NS.Plural(#NS.CountedPulls(enc.pulls), "pull")))   -- [B 1.10.3] B8
        end
    elseif cmd == "session" then
        NS.SessionReport()
    elseif cmd == "def" then
        local sub, arg = rest:match("^(%S*)%s*(.-)$")
        sub = sub:lower()
        local s = MythicMirrorCharDB
        if sub == "add" or sub == "item" then
            local kind, id = NS.ResolveSpellOrItem(arg)
            if not kind then
                Print("Couldn't find that. Shift-click it, paste its name, or type part of the name while it's in your bags.")
            else
                local list = (kind == "item") and s.defItems or s.defensives
                local nm = (kind == "item")
                    and (NS.SafeCall(C_Item and C_Item.GetItemInfo, id) or ("item " .. id))
                    or (NS.SafeCall(C_Spell and C_Spell.GetSpellName, id) or ("spell " .. id))
                if NS.AddUnique(list, id) then
                    Print("Tracking " .. kind .. ": " .. nm)
                else
                    Print("Already tracked.")
                end
            end
        elseif sub == "archives" then
            NS.ListArchives()
        elseif sub == "list" then
            Print("Tracked defensives (this character):")
            for _, sid in ipairs(s.defensives) do
                print("  spell: " .. (NS.SafeCall(C_Spell and C_Spell.GetSpellName, sid) or sid))
            end
            for _, iid in ipairs(s.defItems) do
                print("  item: " .. iid)
            end
        elseif sub == "clear" then
            s.removedByUser = s.removedByUser or {}
            for _, sid in ipairs(s.defensives) do
                s.removedByUser[sid] = true
            end
            s.defensives, s.defItems = {}, { 5512 }
            Print("Defensive tracking reset (Healthstone kept). Presets won't re-add removed spells.")
        else
            Print("/mmdebug def add <spell link> | item <item link> | list | clear")
        end
    elseif cmd == "popup" then
        local s = MythicMirrorDB.settings
        local NEXT = { all = "smart", smart = "wipes", wipes = "off", off = "all" }
        s.popup = NEXT[s.popup] or "all"
        Print("Popup mode: " .. s.popup)
    elseif cmd == "errors" then
        local errs = MythicMirrorDB.errors
        if not errs or #errs == 0 then
            Print("No caught errors. Clean living.")
        else
            Print("Caught errors (paste all of this when reporting):")
            -- Client build and LOCALE in the header. Locale especially:
            -- a whole class of bugs here only affects non-English clients,
            -- and it is the first thing worth knowing about a report.
            local ver, build = NS.SafeCall(GetBuildInfo)
            print(string.format("  Hindsight %s | client %s (%s) | locale %s",
                tostring(NS.ROOT and NS.ROOT.VERSION or NS.VERSION or "?"),
                tostring(ver or "?"), tostring(build or "?"),
                tostring(NS.SafeCall(GetLocale) or "?")))
            for _, e in ipairs(errs) do
                if type(e) == "table" then
                    print(string.format("  [%dx] %s  [%s] %s",
                        e.n or 1, tostring(e.first or "?"), tostring(e.tag or "?"),
                        tostring(e.msg or "?")))
                else
                    print("  " .. tostring(e))   -- pre-0.7.3 entries
                end
            end
        end
    elseif cmd == "verdicts" then
        if NS.ExportVerdicts then NS.ExportVerdicts() end
    elseif cmd == "ignore" then
        local s = MythicMirrorDB.settings
        local sid = tonumber(rest) or tonumber(rest:match("|Hspell:(%d+)") or "")
        if sid then
            NS.IgnoreSpell(sid)
        else
            Print("Ignored abilities (right-click a card icon to add):")
            local any = false
            for id, nm in pairs(s.ignored or {}) do
                any = true
                print(string.format("  %s (%d) — /mmdebug unignore %d", tostring(nm), id, id))
            end
            if not any then print("  (none)") end
        end
    elseif cmd == "unignore" then
        local sid = tonumber(rest) or tonumber(rest:match("|Hspell:(%d+)") or "")
        if sid then NS.UnignoreSpell(sid) else Print("Usage: /mmdebug unignore <spellID>") end
    elseif cmd == "unavoidable" then
        local d = NS.lastDeathRecord
        if d and (d.causeID or d.spellName) then
            NS.MarkUnavoidable(d.causeID, d.spellName or d.cause)
        else
            Print("No recent death to mark.")
        end
    elseif cmd == "flag" then
        if NS.FlagLastDeath then NS.FlagLastDeath(rest) end
    elseif cmd == "sniff" then
        NS.sniff = not NS.sniff
        Print("Death-event sniffer: " .. (NS.sniff and "ON — new death events will print their payloads" or "OFF"))
    elseif cmd == "autolog" then
        MythicMirrorDB.settings.autolog = not MythicMirrorDB.settings.autolog
        Print("Auto combat logging: " .. (MythicMirrorDB.settings.autolog and "ON" or "OFF"))
    elseif cmd == "season" then
        local label = rest and rest:match("^%s*(.-)%s*$")
        if not label or label == "" then
            NS.ListArchives()
            Print("Usage: /mmdebug season <name>   e.g. /mmdebug season Season 1")
        else
            StaticPopupDialogs["MYTHICMIRROR_ARCHIVE"] = {
                text = "Archive all current death history as '" .. label
                    .. "' and start fresh?\n\nNothing is deleted - /mmdebug archives lists them.",
                button1 = ACCEPT, button2 = CANCEL,
                OnAccept = function() NS.ArchiveSeason(label) end,
                timeout = 0, whileDead = true, hideOnEscape = true,
                preferredIndex = 3,
            }
            StaticPopup_Show("MYTHICMIRROR_ARCHIVE")
        end
    elseif cmd == "archives" then
        NS.ListArchives()
    elseif cmd == "clear" then
        NS.Hist().encounters = {}
        NS.Hist().runs = {}
        NS.Hist().sessionLog = {}
        NS.Hist().deathSummary, NS.Hist().deathSummaryV = {}, NS.DEATH_SUMMARY_V
        MythicMirrorDB.missingTally = {}
        MythicMirrorDB.active = nil
        Print("All data cleared.")
    else
        Print("/mmdebug opens the config window. Commands:")
        print("  /mmdebug report [key] / run [key] — chat reports (keys from /mmdebug list and /mmdebug runs)")
        print("  /mmdebug flag <tip>   — mark last death's ability avoidable")
        print("  /mmdebug unavoidable  — mark it UNavoidable (raid-wide AoE etc)")
        print("  /mmdebug ignore       — review ignored abilities (right-click a card icon to ignore)")
        print("  /mmdebug verdicts     — export your flagged abilities as shareable data")
        print("  /mmdebug session      — pace report")
        print("  /mmdebug def          — manage defensives (also in config)")
        print("  /mmdebug popup        — cycle wipe-popup mode")
        print("  /mmdebug season <name> / archives — archive history and start fresh")
        print("  /mmdebug errors       — last caught internal errors, for bug reports")
        print("  /mmdebug sniff        — inspect death-event payloads")
        print("  /mmdebug autolog      — toggle automatic combat logging")
        print("  /mmdebug start [name] / stop [kill] — manual test pull")
        print("  /mmdebug clear        — wipe all recorded history")
    end
end


-- ============================================================
-- Stubs for the standalone UI we are not loading
-- ============================================================
-- The merged addon renders through Hindsight's shell and replaces the
-- ones it implements. Defining them here keeps every call site in the
-- recording layer untouched and working.
local function noop() end
for _, name in ipairs({
    "ShowEncounterPopup", "ShowRunPopup", "RefreshPopup",
    "RenderEncounterSummary", "RenderRunSummary",
    "ShowExport", "ShowImport", "ShowDiagnostics", "Demo",
    "SessionReport", "TogglePicker", "RefreshConfig",
    "ClearDefInputFocus", "ProbeLines",
}) do
    if not NS[name] then NS[name] = noop end
end
