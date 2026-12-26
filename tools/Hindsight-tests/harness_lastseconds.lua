-- harness_lastseconds.lua
--
-- 1.10.0, RULING 003: "YOUR LAST 10 S" ON SURVIVAL.
--
-- What you cast in the 10 seconds before a death, from the same pull, on
-- the recorder's own clock: potions and Healthstone included, defensives
-- and items highlighted, a muted line when the game hid a cast, "I don't
-- know" when there is no data, and never on a key. The "During:" line
-- (the boss ability at the death) was measured and withdrawn; it must
-- never render.

dofile("sweepstub.lua")
-- Release 1, task 8: this harness pins the 1.10.4 Stay Alive tab, which
-- Deep dive draws unchanged; Stay Alive in Focus is harness_stayalive's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
local M = S.M
NS.Print = function() end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do print("  load error: " .. e) end

local function ids(r)
    local out = {}
    for _, e in ipairs(r and r.items or {}) do out[#out + 1] = e.kind .. ":" .. tostring(e.id) end
    return table.concat(out, ",")
end

print("L1: the window, on the recorder's own clock")
do
    -- Casts every second from 1 to 60; the recorder saw the death at 40.0;
    -- the survival module's clock says 41.5 for the same death.
    local pull = { kind = "boss", startedAt = 1000, castAt = {}, castID = {},
        itemAt = { 38.0, 45.0 }, itemID = { 6262, 6262 },
        withheldAt = { 35.0, 41.0 }, deathsAt = { 40.0 } }
    for t = 1, 60 do pull.castAt[#pull.castAt + 1] = t; pull.castID[#pull.castID + 1] = 100 + t end
    local r = NS.LastSeconds(pull, { t = 41.5 }, 1001)
    check("found", r ~= nil)
    local want = {}
    for t = 30, 40 do
        want[#want + 1] = "cast:" .. (100 + t)
        if t == 38 then want[#want + 1] = "item:6262" end
    end
    -- the item at 38.0 sorts after the cast at 38.0 or before it; compare as sets
    local function set(s) local o = {} for x in s:gmatch("[^,]+") do o[x] = (o[x] or 0) + 1 end return o end
    local got, exp = set(ids(r)), set(table.concat(want, ","))
    local same = true
    for k, v in pairs(exp) do if got[k] ~= v then same = false end end
    for k, v in pairs(got) do if exp[k] ~= v then same = false end end
    check("10 s ending at the recorder's death: casts 30-40 and the Healthstone", same, ids(r))
    check("nothing after the death: no cast at 41, only one Healthstone (not the one at 45)",
        not got["cast:141"] and got["item:6262"] == 1, ids(r))
    check("oldest first", r and r.items[1].id == 130, r and r.items[1] and r.items[1].id)
    check("one hidden cast in the window (35), not the one after (41)", r and r.hidden == 1, r and r.hidden)
    check("a key never", NS.LastSeconds({ kind = "key", startedAt = 1000, castAt = {}, castID = {},
        deathsAt = { 40 } }, { t = 40 }, 1000) == nil)
    check("another pull's casts never", NS.LastSeconds(pull, { t = 41.5 }, 1200) == nil)
    check("a death the recorder did not see: nothing", NS.LastSeconds(pull, { t = 55 }, 1000) == nil)
    check("a pull from before 1.10.0 (no start time): nothing",
        NS.LastSeconds({ kind = "boss", castAt = {}, castID = {}, deathsAt = { 40 } }, { t = 40 }, 1000) == nil)
end

print("L2: the words")
do
    MythicMirrorCharDB = MythicMirrorCharDB or {}
    MythicMirrorCharDB.defensives = { 363916 }
    local r = { items = { { t = 1, id = 361469, kind = "cast" }, { t = 2, id = 361469, kind = "cast" },
        { t = 3, id = 363916, kind = "def" }, { t = 4, id = 6262, kind = "item" } }, hidden = 0 }
    local txt = NS.LastSecondsText(r):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    -- UPDATED 1.10.4 (judge 14.12a): the line says what it is, in words;
    -- a run of 2 is "twice", 3 or more "{n} times"; no "x2", no " s:".
    check("repeats folded, in order", txt == "What you cast in your last 10 seconds, oldest first:"
        .. " Spell 361469 twice \194\183 Spell 363916 \194\183 Spell 6262", txt)
    check("defensives and items highlighted",
        NS.LastSecondsText(r):find("|c", 1, true) ~= nil
        and not NS.LastSecondsText({ items = { r.items[1] }, hidden = 0 }):find("|c", 1, true))
    check("nothing cast", NS.LastSecondsText({ items = {}, hidden = 0 }) == "You cast nothing in your last 10 seconds.",
        NS.LastSecondsText({ items = {}, hidden = 0 }))   -- UPDATED 1.10.4 (14.12a)
    -- 14.12a: "Echo twice", a run of three "{n} times"
    local realSN = NS.SpellName
    NS.SpellName = function(id) if id == 364343 then return "Echo" end return realSN and realSN(id) end
    local e = { items = { { t = 1, id = 364343, kind = "cast" }, { t = 2, id = 364343, kind = "cast" },
        { t = 3, id = 361469, kind = "cast" }, { t = 4, id = 361469, kind = "cast" },
        { t = 5, id = 361469, kind = "cast" }, { t = 6, id = 364343, kind = "cast" } }, hidden = 0 }
    local et = NS.LastSecondsText(e):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    NS.SpellName = realSN
    check("14.12a: 'Echo twice', then '{name} 3 times', then 'Echo'", et == "What you cast in your last 10 seconds,"
        .. " oldest first: Echo twice \194\183 Spell 361469 3 times \194\183 Echo", et)
    check("14.12a: no 'x2' and no ' s:'", not et:find("x2", 1, true) and not et:find(" s:", 1, true), et)
end

print("L3: a real pull, recorded and drawn")
do
    -- The bags hold a Healthstone (item 5512, spell 6262).
    M.set("C_Item", { GetItemSpell = function(id) if id == 5512 then return "Healthstone", 6262 end end,
        GetItemInfoInstant = function(id) return id, "Consumable", "", "", 0, 0, 0 end,
        GetItemInfo = function() return nil end })
    M.set("C_Container", { GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end,
        GetContainerItemID = function(bag, slot) if bag == 0 and slot == 1 then return 5512 end end })
    local SECRET = 999001
    M.set("issecretvalue", function(v) return v == SECRET end)
    M.set("IsPlayerSpell", function(id) return id ~= 6262 end)
    M.set("C_DeathRecap", { GetRecapEvents = function()
        return { { spellId = 1306120, spellName = "Venomous Surge", amount = 90000,
                   timestamp = 1791594040.25, event = "SPELL_DAMAGE" } } end })
    HindsightDB = HindsightDB or {}
    HindsightDB.encounter = "3420"
    S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
    MythicMirrorCharDB.defensives = { 363916 }
    S.fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    local function cast(id) S.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id) end
    S.adv(20); cast(361469)          -- 20 s: outside the window
    S.adv(12); cast(361469)          -- 32 s
    S.adv(2); cast(SECRET)           -- 34 s: hidden
    S.adv(2); cast(363916)           -- 36 s: a defensive
    S.adv(2); cast(6262)             -- 38 s: Healthstone
    S.adv(2); S.fire("PLAYER_DEAD")  -- 40 s
    S.adv(0.3); S.fire("PLAYER_DEAD")
    S.adv(30)
    S.fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
    local p = NS.PullFor(3420) or {}
    check("the Healthstone kept its time", p.itemAt and p.itemAt[1] and math.abs(p.itemAt[1] - 38) < 0.2,
        p.itemAt and p.itemAt[1])
    check("and stayed out of the execution counts", not (p.counts or {})[6262])
    check("one death recorded on the pull clock (double fire is one)", p.deathsAt and #p.deathsAt == 1,
        p.deathsAt and #p.deathsAt)
    check("the hidden cast's time", p.withheldAt and #p.withheldAt == 1)
    -- Draw Survival.
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "SURVIVAL"
    local ok, err = pcall(NS.RefreshInner)
    if not ok then print("  draw error: " .. tostring(err)) end
    local all = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
    end
    local txt = table.concat(all, "\n")
    local line = txt:match("What you cast in your last 10 seconds[^\n]*") or ""   -- UPDATED 1.10.4 (14.12a)
    check("the row is drawn", line ~= "", txt:sub(1, 200))
    check("with what was cast in the 10 s, oldest first",
        line == "What you cast in your last 10 seconds, oldest first: Spell 361469 \194\183 Spell 363916 \194\183 Spell 6262", line)
    check("the hidden cast is said", txt:find("The game hid 1 cast in these 10 seconds.", 1, true) ~= nil)   -- UPDATED 1.10.4 (14.12a)
    check("14.12a: no ' s:' and no ' 10 s.' on the tab", not txt:find("10 s:", 1, true) and not txt:find("10 s.", 1, true))
    -- 14.12a: the row's height follows its wrapped lines (FitRow)
    local realLS = NS.LastSeconds
    NS.LastSeconds = function()
        local items = {}
        for i = 1, 14 do items[i] = { t = i * 0.5, id = 400000 + i, kind = "cast" } end
        return { items = items, hidden = 0, at = 40 }
    end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    pcall(NS.RefreshInner)
    NS.LastSeconds = realLS
    local fs
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text:find("What you cast in your last 10 seconds", 1, true) then fs = w end
    end
    local lines = fs and fs:GetNumLines() or 0
    -- UPDATED the Deep dive cleanup (owner, Dec 26): the line is under
    -- "Your last death that counted: could you have lived?", a Deep dive
    -- line, not a table row; the page steps past its wrapped height
    local rowH = (((NS.UI or {}).ddDrawn or {}).last10 or {}).h or 0
    check("14.12a: a long line wraps (fixture)", lines >= 2, lines)
    check("14.12a: and its row is tall enough to hold it", fs and rowH >= fs:GetStringHeight(), rowH .. " for " .. lines .. " lines")
    check("no During: line, ever", not txt:find("During", 1, true))
end

print(failed == 0 and "harness_lastseconds: PASS" or ("harness_lastseconds: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
