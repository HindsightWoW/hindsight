-- harness_uisweep.lua
--
-- EVERY TAB IS DRAWN, EVERY COMMAND IS RUN, IN EVERY STATE.
--
-- Until this, no harness had ever executed the UI: wowstub's frames
-- return themselves from every method, so UI.lua could not even load
-- ("attempt to compare table with number" on the first measured
-- string). Drawing code was checked only by compiling and by eye. The
-- 1.8.4 save bug showed what that costs: code that compiles, passes
-- every source check, and throws on the first real run.
--
-- sweepstub.lua supplies widgets whose getters return numbers and
-- whose setters remember; sweep_talents.lua supplies a real Shadow
-- tree so the talent reader runs for real rather than being bypassed.
--
-- A sweep that silently reaches nothing would also report no errors,
-- so each tab must draw a minimum amount of text. Zero errors counts
-- only when the code was actually reached.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS, fire, adv, M = S.NS, S.fire, S.adv, S.M
-- Shadowy Apparition: a derived cast the client does not report as
-- castable. Answered as the client does, or the reference totals
-- include it and every number downstream is wrong.
M.set("IsPlayerSpell", function(id) return id ~= 341263 end)
M.set("IsSpellKnown", function(id) return id ~= 341263 end)

local failed = 0
local function pillData(tab)
    -- B2: the card's detail and population moved into its pill's hover.
    for _, w in ipairs(S.widgets) do
        if w.hindsightPill and w.__shown and w.hindsightPill.tab == tab then
            return w.hindsightPill
        end
    end
    return {}
end
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

local errs, seen = {}, {}
local ctx = "boot"
local function note(where, err)
    err = tostring(err):gsub("\n.*", "")
    if not seen[err] then
        seen[err] = true
        errs[#errs + 1] = where .. ": " .. err
    end
end
local realPrint = print
local function quiet(...)
    local s = table.concat({ ... }, " ")
    if s:find("|r error:", 1, true) then note(ctx .. " (printed)", s) end
end
local function harvest()
    for _, e in ipairs((MythicMirrorDB and MythicMirrorDB.errors) or {}) do
        if type(e) == "table" then note(ctx .. " [" .. tostring(e.tag) .. "]", e.msg) end
    end
    if MythicMirrorDB then MythicMirrorDB.errors = {} end
end

-- UPDATED (Deep dive cleanup, Dec 26): the raid pull timeline left Coach
-- Summary (the brief removes it). Its code still draws a key's run strip,
-- so these checks draw UI.DrawTimeline directly under the page, unchanged.
local function drawTimeline()
    local lp = NS.SelectedPull and NS.SelectedPull()
    if lp and NS.UI.DrawTimeline then pcall(NS.UI.DrawTimeline, -1400, lp) end
end
local TABS = { "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }
local drawn, secs = {}, {}
local function drawAll()
    local ok, e = pcall(NS.Toggle)
    if not ok then note(ctx .. " Toggle", e) end
    drawn[ctx], secs[ctx] = {}, {}
    for _, tab in ipairs(TABS) do
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = tab
        local ok2, e2 = pcall(NS.RefreshInner)
        if not ok2 then note(ctx .. " draw " .. tab, e2) end
        local n = 0
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__text ~= "" and w.__shown then n = n + 1 end
        end
        drawn[ctx][tab] = n
        local dd = NS.UI.ddDrawn
        secs[ctx][tab] = (dd and dd.tab == tab and dd.sections) and #dd.sections or 0
    end
    harvest()
end
local HIND = { "", "help", "selftest", "rotation", "casts", "deaths",
    "debug", "def", "draw", "encode", "equiv", "format", "how", "icons",
    "mapids", "method", "nodes", "recap", "refresh", "replaces",
    "talents", "unfold", "ver", "verify", "canon 8092", "chat", "dm",
    "autolog", "scale 1", "minimap", "minimap" }
local MMC = { "", "errors", "list", "runs", "session", "report",
    "verdicts", "table", "archives", "season", "def", "popup", "popup",
    "popup", "popup" }
local function commands()
    for _, c in ipairs(HIND) do
        local ok, e = pcall(SlashCmdList.HINDSIGHT, c)
        if not ok then note(ctx .. " /hind " .. c, e) end
    end
    for _, c in ipairs(MMC) do
        local ok, e = pcall(SlashCmdList.MYTHICMIRROR, c)
        if not ok then note(ctx .. " /mmdebug " .. c, e) end
    end
    harvest()
end
local SHADOW = { 8092, 15407, 589, 34914, 8092, 1227280, 15407, 391403,
                 8092, 589, 263165, 15407 }
local function casts()
    for _, id in ipairs(SHADOW) do
        fire("UNIT_SPELLCAST_START", "player", "g", id); adv(1.5)
        fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id); adv(0.2)
    end
end

print = quiet
for _, e in ipairs(S.loadErr) do note("load", e) end
fire("ADDON_LOADED", "Hindsight"); fire("PLAYER_LOGIN")
fire("PLAYER_ENTERING_WORLD", true, false); harvest()

ctx = "fresh"; drawAll(); commands()

ctx = "key"; HindsightDB.encounter = "12859"; SWEEP_MAP = 584
fire("CHALLENGE_MODE_START", 584); casts()
fire("ENCOUNTER_START", 3055, "Lightwarden Ruia", 8, 5); casts()
fire("PLAYER_DEAD"); adv(5)
fire("ENCOUNTER_END", 3055, "Lightwarden Ruia", 8, 5, 1); casts(); adv(600)
fire("CHALLENGE_MODE_COMPLETED"); SWEEP_MAP = nil; harvest()
drawAll(); commands()

ctx = "raid"; SWEEP_ZONE = "The Venomous Abyss"; HindsightDB.encounter = "3420"
fire("ENCOUNTER_START", 3420, "Sszorak", 14, 20); casts(); adv(200)
fire("ENCOUNTER_END", 3420, "Sszorak", 14, 20, 0); harvest()
drawAll(); commands()

ctx = "demo"; pcall(SlashCmdList.HINDSIGHT, "demo key"); drawAll()
pcall(SlashCmdList.HINDSIGHT, "demo off"); harvest()
ctx = "after demo"; drawAll()
print = realPrint

print("nothing throws, in any state")
check("the whole addon loaded, UI included", #S.loadErr == 0, S.loadErr[1])
check("no error drawing or running commands", #errs == 0,
    #errs .. " - " .. tostring(errs[1]))
for i = 2, math.min(#errs, 6) do print("        " .. errs[i]) end

print("and the sweep actually reached the code")
-- Floors well under what each tab draws today, so layout changes pass;
-- a tab that stops drawing at all does not.
-- UPDATED task 10c: Settings is one screen (a row a setting, the foot),
-- about 30 strings; its floor follows, and the screen's own parts are
-- counted below
-- UPDATED Dec 23 (owner): Deep dive Stay Alive's three tiles (six
-- strings) are one sentence; its floor follows, as Settings' did
-- UPDATED (Deep dive cleanup, Dec 26): Coach Summary is two sections and
-- Casting lost its evidence cards, plan table, sequences and opener, so
-- their floors follow (25 and 50 were); in their place, every Deep dive
-- page must draw all its sections, each with its question (below)
local FLOOR = { OVERVIEW = 15, BUILD = 15, EXECUTION = 30, SURVIVAL = 10,
                SETTINGS = 25 }
for _, state in ipairs({ "key", "raid", "demo" }) do
    for _, tab in ipairs(TABS) do
        local n = drawn[state] and drawn[state][tab] or 0
        check(("%s: %s drew its content"):format(state, tab),
            n >= FLOOR[tab], n)
    end
end
local WANT = { raid = { OVERVIEW = 2, BUILD = 3, EXECUTION = 3, SURVIVAL = 3 },
    ["after demo"] = { OVERVIEW = 2, BUILD = 3, EXECUTION = 3, SURVIVAL = 3 },
    key = { BUILD = 3, EXECUTION = 3 }, demo = { BUILD = 3, EXECUTION = 3 } }
for _, state in ipairs({ "raid", "after demo", "key", "demo" }) do
    for _, tab in ipairs(TABS) do
        local want = WANT[state][tab]
        if want then
            local n = secs[state] and secs[state][tab] or 0
            check(("%s: %s drew its %d Deep dive sections"):format(state, tab, want), n >= want, n)
        end
    end
end
local FSp = NS.UI.settingsParts
-- UPDATED task 14: a sixth setting, asked for by the task ("Compare Heroic
-- and Normal pulls with Mythic top players", On or Off): six and 15 (were 5 and 13)
check("Settings drew its six settings, their 15 choices and its foot", (function()
    if not (FSp and FSp.rows) then return false end
    local rows, opts = 0, 0
    for _, r in ipairs(FSp.rows) do
        if (r.title.__text or "") ~= "" then rows = rows + 1 end
        for _, b in ipairs(r.opts) do if (b.txt.__text or "") ~= "" then opts = opts + 1 end end
    end
    return rows == 6 and opts == 15 and (FSp.foot.__text or "") ~= "" and (FSp.foot2.__text or "") ~= ""
end)())
local lp = HindsightCharDB.lastPull
check("the key was really recorded", lp ~= nil)

print("below max level the tab says why, and tells no advice")
-- A level-30 Monk saw an empty evidence section and was still told
-- "below nine in ten of them" against max-level parses. On the key
-- the sweep just recorded, at level 30 of 90:
do
    local function text(tab)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = tab
        if NS.InvalidateDiff then NS.InvalidateDiff("level") end
        local ok = pcall(NS.RefreshInner)
        local all = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return table.concat(all, "\n"), ok
    end
    M.set("GetMaxLevelForLatestExpansion", function() return 90 end)
    M.set("UnitLevel", function() return 30 end)
    local ex, ok = text("EXECUTION")
    check("Execution draws at level 30", ok)
    check("and says why nothing is compared",
        ex:find("You are level 30", 1, true) ~= nil, ex:sub(1, 160))
    check("and tells no advice", ex:find("below nine in ten", 1, true) == nil)
    local ov = text("OVERVIEW")
    -- RETIRED (Deep dive cleanup): "the Overview card names the level".
    -- Deep dive's Coach Summary has no card; the level is named on Casting
    -- (checked above). Coach Summary must still tell no advice.
    check("Coach Summary tells no advice either", ov:find("below nine in ten", 1, true) == nil)
    M.set("UnitLevel", function() return nil end)   -- back to the sweep's own
    ex = text("EXECUTION")
    check("at max level the note is gone", ex:find("You are level", 1, true) == nil)
end

print("the last death shown belongs to what the tab is about")
-- "11 DEATHS IN PULLS" sat above a death outside any pull, taken from
-- anywhere, whenever the encounter's latest pull was clean.
do
    local function survivalText()
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = "SURVIVAL"
        local ok, e = pcall(NS.RefreshInner)
        local all = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return table.concat(all, "\n"), ok, e
    end
    -- A death in town, outside any encounter.
    M.set("GetSubZoneText", function() return "" end)
    M.set("GetZoneText", function() return "Dornogal" end)
    SWEEP_ZONE = "Dornogal"
    fire("PLAYER_ENTERING_WORLD", false, false); fire("PLAYER_DEAD"); adv(10)
    SWEEP_ZONE = "The Venomous Abyss"
    M.set("GetZoneText", function() return "The Venomous Abyss" end)
    fire("PLAYER_ENTERING_WORLD", false, false)

    -- Sszorak has pulls, and the latest (the raid state) was clean.
    HindsightDB.encounter = "3420"
    local t, ok, e = survivalText()
    check("Survival draws", ok, e)
    -- UPDATED (Deep dive cleanup): the clean pull is the newest row of
    -- Coach Summary's "Every pull, newest first", reading "no deaths";
    -- Stay Alive says no death counted on this boss
    local cs
    do
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "OVERVIEW"
        pcall(NS.RefreshInner)
        local all = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        cs = "\n" .. table.concat(all, "\n") .. "\n"
        NS.activeTab = "SURVIVAL"
    end
    check("a clean last pull is said to be clean",
        cs:find("\nno deaths\n", 1, true) ~= nil
        and t:find("No death that counted on this boss.", 1, true) ~= nil)
    check("and no death from elsewhere takes its place",
        t:find("OUTSIDE", 1, true) == nil)

    -- The Twin Fangs: never pulled. The death in town is the only one,
    -- shown in its own section, labelled with where it happened.
    HindsightDB.encounter = "3421"
    t, ok, e = survivalText()
    check("with no pulls, a death outside one is shown", ok and
        t:find("DEATHS OUTSIDE A RECORDED PULL", 1, true) ~= nil, e)
    check("named with its zone",
        t:find("OUTSIDE A RECORDED PULL  ·  DORNOGAL", 1, true) ~= nil)
    -- "?" is the recorder's "the client would not say": not printed.
    local ld = MythicMirrorCharDB.looseDeaths
    ld["?"], ld["Dornogal"] = ld["Dornogal"], nil
    t = survivalText()
    check("an unknown zone is not printed as \"?\"",
        t:find("·  ?", 1, true) == nil
        and t:find("DEATHS OUTSIDE A RECORDED PULL", 1, true) ~= nil)
end

print("evidence reads the way the finding points, on every screen")
-- "HIGH · 0 of 43 take any" on Overview; the Build tab then appended its
-- own "take it", which after the fix would have read "43 of 43 take it"
-- for talents 43 of 43 skip. Both screens, in the Brewmaster raid demo:
do
    local function text(tab)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = tab
        local ok = pcall(NS.RefreshInner)
        local all = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return table.concat(all, "\n"), ok
    end
    NS.DemoToggle("tank")
    local b, okb = text("BUILD")
    local o = text("OVERVIEW")
    check("Build draws in the scene", okb)
    -- UPDATED 1.10.3 (ruling 009, B6): those talents are the fold "You
    -- take these, and none of the N do"; same direction (they skip them).
    -- UPDATED (Deep dive cleanup): the fold reads the brief's words, "You
    -- take these, and none of the 25 do · N"
    check("Build says they skip them", b:find("skip them", 1, true) ~= nil
        or b:find("You take these, and none of the %d+ do") ~= nil)
    check("Build never says 'take it' of what they skip",
        not b:find("no reference player takes", 1, true)
        or not b:find("%d+ of %d+ take it\n[^\n]*no reference player", 1))
    -- UPDATED (B4): the Overview shows each area's top finding, not every
    -- finding; "skip them" there is checked on the fix card (harness_focus).
    -- A4: the card counts the rows listed under it and quotes the first.
    do
        local nB, first = 0, nil
        for _, f in ipairs(NS.Priorities() or {}) do
            if f.area == "BUILD" then
                nB = nB + 1
                first = first or f.title
            end
        end
        -- UPDATED 1.10.3 (ruling 009, B5): "N to review" is retired. Build's
        -- area line is what the tab says (NS.Areas), and the Build lead is
        -- the tab's lead, quoted.
        local ab = (NS.Areas() or {}).build or {}
        -- UPDATED (Deep dive cleanup): no BY AREA; the Talents page's
        -- answer counts the same rows as Build's area line, and lists them
        local nLine = ab.line and tonumber(ab.line:match("missing (%d+) talent"))
        local sec1 = ((NS.UI.ddDrawn or {}).sections or {})[1]
        text("BUILD")
        sec1 = ((NS.UI.ddDrawn or {}).sections or {})[1]
        local nAns = sec1 and tonumber((sec1.answer or ""):match("^(%d+) that"))
        check("the Build card says how many rows are listed below it",
            nB > 0 and nLine and nLine == nAns and not o:find("to review", 1, true),
            tostring(ab.line) .. " / " .. tostring(sec1 and sec1.answer))
        local bl = NS.BuildLead()
        first = bl and bl.rows and bl.rows[1] and bl.rows[1].name or first
        local _, times = b:gsub(first and first:gsub("%p", "%%%0") or "^$", "")
        check("and the first of them is on the page", times >= 1, times)
    end
    check("and never the old evidence cell 'N of M take any'",
        o:find("%d+ of %d+ take any\n") == nil and o:find("%d+ of %d+ take any$") == nil)
    -- (UPDATED B4: "says none plainly" is checked on the fix card, in
    -- harness_focus, where the unique-talent finding is shown.)
    -- A5: confidence reads as three dots and a lower-case word, drawn
    -- as textures (a dot glyph may not exist in the game font).
    do
        local levels = { high = 3, medium = 2, moderate = 2, low = 1,
                         mixed = 1, sparse = 1 }
        -- Compared with the rows actually listed: the table shows the
        -- top N ("WORTH LOOKING AT · N"), not every finding.
        local shownN = tonumber(o:match("WORTH LOOKING AT[^%d]*(%d+)")) or 0
        local want = {}
        for i, f in ipairs(NS.Priorities() or {}) do
            if i <= shownN then want[#want + 1] = f end
        end
        local seen = {}
        for _, w in ipairs(S.widgets) do
            if w.hindsightConf and w.__shown then seen[#seen + 1] = w.hindsightConf end
        end
        -- UPDATED (B4): no findings table on the Overview; the confidence
        -- dots are on the fix card, checked in harness_focus. Whatever
        -- rows remain must still carry the right dots.
        local _ = #seen
        local okAll = true
        for i, f in ipairs(want) do
            local c = seen[i]
            local n = levels[f.conf]
            if n and not (c and c.filled == n and c.word == f.conf:lower()) then
                okAll = false
            end
        end
        check("filled dots match each finding's confidence, word in lower case", okAll)
        check("no shouted HIGH/MEDIUM/LOW left in the findings table",
            not o:find("\nHIGH\n", 1) and not o:find("\nMEDIUM\n", 1))
        -- Rows are pooled: a row that carried dots on Overview is reused
        -- by the next screen, and its dots must not come with it.
        text("SURVIVAL")
        local stale = 0
        for _, w in ipairs(S.widgets) do
            if w.hindsightConf and w.__shown and w.__parent and w.__parent.__shown then
                stale = stale + 1
            end
        end
        check("no confidence dots follow a reused row to another screen", stale == 0, stale)
    end
    NS.DemoOff()
end

print("the Overview timeline: every boss ability in a raid, none in a key")
-- Your notes (2026-09-29): in a key the Overview timeline spans several
-- bosses and trash and answers nothing - remove it. On a raid boss, show
-- every ability under one BOSS ABILITIES heading, a tick per cast, and
-- numbered repeats ("Adds 1", "Adds 2") as one Adds lane.
do
    local base = NS.MechBaseName
    for _, nm in ipairs({ "Adds 1", "Adds (2)", "Adds #3", "Adds [4]" }) do
        check(("'%s' is one Adds lane"):format(nm), base(nm) == "Adds", base(nm))
    end
    check("a name without a counter is untouched",
        base("Ruinous Collapse") == "Ruinous Collapse", base("Ruinous Collapse"))

    local function text(tab)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = tab
        pcall(NS.RefreshInner)
        local all = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return "\n" .. table.concat(all, "\n") .. "\n"
    end

    NS.DemoToggle("tank key")
    check("a key's Overview has no pull timeline",
        not text("OVERVIEW"):find("PULL TIMELINE", 1, true))
    NS.DemoOff()

    NS.DemoToggle("tank")
    -- The pull the Overview is showing, not necessarily lastPull.
    local lp = (NS.SelectedPull and NS.SelectedPull()) or HindsightCharDB.lastPull
    local names = { "Caustic Globule", "Creeping Rot", "Ruinous Collapse", "Venom Spray",
                    "Tail Lash", "Coil", "Shed Skin", "Adds 1", "Adds 2", "Adds (3)",
                    "Adds #4", "Stage 2" }
    lp.mechAt, lp.mechName = {}, {}
    for i, nm in ipairs(names) do
        lp.mechAt[i] = 10 + i * 15
        lp.mechName[i] = nm
    end
    if NS.InvalidateDiff then NS.InvalidateDiff("mech") end
    local ov = text("OVERVIEW")
    -- the timeline's own text only: the page's rows name causes too
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    drawTimeline()
    do
        local all = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        ov = "\n" .. table.concat(all, "\n") .. "\n"
    end
    -- UPDATED 2026-09-30 (your note): three lanes - casts, boss
    -- abilities, deaths - and every tick names itself on hover. Lanes per
    -- ability spread the strip thin; a tooltip says more than a label.
    local hot, deathHot = {}, nil
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.mechName and w.hotKind ~= "death" then
            hot[w.mechName] = (hot[w.mechName] or 0) + 1
        end
        if w.__shown and w.hotKind == "death" then deathHot = w end
    end
    -- UPDATED task 10c: Deep dive took the look; the lanes are named in
    -- sentence case, as Focus's labels
    check("three lanes: your casts, boss abilities, deaths",
        ov:find("\nYour casts\n", 1, true) and ov:find("\nBoss abilities\n", 1, true)
        and ov:find("\nDeaths\n", 1, true))
    for _, nm in ipairs({ "Caustic Globule", "Creeping Rot", "Ruinous Collapse",
                          "Venom Spray", "Tail Lash", "Coil", "Shed Skin" }) do
        check("hovering names every ability: " .. nm, hot[nm] ~= nil)
        check("and none takes a lane of its own: " .. nm,
            not ov:find("\n" .. nm .. "\n", 1, true))
    end
    check("numbered adds hover as Adds, one tick each", hot["Adds"] == 4, hot["Adds"])
    check("no numbered name survives", not hot["Adds 1"] and not hot["Adds (3)"]
        and not hot["Adds #4"])
    -- (the death hover is checked in harness_focus, from a clean session:
    -- here the selected pull can be one an earlier block recorded)
    local _ = deathHot
    NS.DemoOff()
end

print("the header names who you are compared with")
-- "25 reference players · mythic · 17 logs with cast data" sat above a
-- Build tab saying "43 of 43". The header now leads with the population,
-- named: "vs 25 Shado-Pan players · 17 with cast logs". Checked against
-- the profile's own numbers, never fixed ones, so data refreshes pass.
do
    local function header()
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = "OVERVIEW"
        pcall(NS.RefreshInner)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text
               -- 1.10.3 (B10): the header line is the mock-up's, "Compared
               -- with 25 top Shado-Pan players on Mythic · 17 with cast
               -- logs · data from Oct 24". Same intent: the population,
               -- named, first.
               and w.__text:find("data from ", 1, true) and w.__text:find("Compared with ", 1, true) then
                return (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return ""
    end
    NS.DemoToggle("tank")
    local _, _, hero = NS.HeroProfile()
    local cp = NS.CastProfile() or {}
    local h = header()
    check("the header leads with 'Compared with N top <tree> players'",
        hero and hero.name and h:find(string.format("Compared with %d top %s players",
            hero.samples, hero.name), 1, true) ~= nil, h)
    check("and names the cast logs behind it",
        h:find(string.format("%d with cast logs", cp.castSamples or -1), 1, true) ~= nil, h)
    check("no 'reference players' jargon left in it",
        h:find("reference players", 1, true) == nil, h)
    -- Talents compare against the whole field; casts against the tree.
    -- When those differ, the Build card says whose talents.
    local bd = NS.BuildDiff and NS.BuildDiff() or {}
    if hero and hero.samples and bd.samples and bd.samples > hero.samples then
        local ov = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                ov[#ov + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        ov = table.concat(ov, "\n")
        -- UPDATED (B2): the Build card became a pill; its population is
        -- the pill's hover line. Same intent: the Overview says whose talents.
        -- UPDATED 1.10.3 (ruling 009, B5): no pill: the Overview's own talent
        -- counts name the whole field's N ("21 of 43", "none of the 43").
        -- UPDATED (Deep dive cleanup): no Overview counts; the Talents page's
        -- own counts name the whole field's N
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "BUILD"
        pcall(NS.RefreshInner)
        local bt = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                bt[#bt + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        bt = table.concat(bt, "\n") .. "\n"
        NS.activeTab = "OVERVIEW"
        pcall(NS.RefreshInner)
        check("the Build card says talents are across all N players",
            bt:find("of " .. bd.samples .. " ", 1, true) ~= nil or bt:find("of the " .. bd.samples .. " ", 1, true) ~= nil)
    else
        check("scene has a wider talent base than its tree (fixture sanity)", false,
            tostring(hero and hero.samples) .. " vs " .. tostring(bd.samples))
    end
    -- A6: the Reference panel states both bases, like the header and the
    -- Build card - it read "Reference players 43" under "vs 25 Shado-Pan".
    do
        local ov = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                ov[#ov + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        ov = "\n" .. table.concat(ov, "\n") .. "\n"
        local profAll = (NS.HeroProfile() or {}).samples
        -- UPDATED (B4): the Reference panel is gone. Its facts live in the
        -- header ("vs 25 Shado-Pan players", checked above) and the Build
        -- pill's hover ("talents across all N players", checked below).
        check("the Reference panel is gone", not ov:find("\nCompared with\n", 1, true)
            and not ov:find("\nTalents across\n", 1, true))
        local _ = profAll
        check("no bare 'Reference players' row", not ov:find("\nReference players\n", 1, true))
    end
    NS.DemoOff()
    NS.DemoToggle("tank key")
    local _, _, hk = NS.HeroProfile()
    local hkText = header()
    -- A6: the key Survival card said "2 deaths" above "2 deaths across 1
    -- run" and counted the run as "your 1 pull". Same shape as raids now.
    do
        local ov = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                ov[#ov + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        ov = table.concat(ov, "\n")
        check("the key card does not repeat its headline",
            not ov:find("deaths across", 1, true))
        -- UPDATED (B2): detail and population are the Survival pill's
        -- hover lines. Same intents: what repeated, over runs, counted in runs.
        -- UPDATED 1.10.3 (ruling 009, B5): the Survival area line and the
        -- line under it, from NS.Areas.
        -- UPDATED (Deep dive cleanup): no area lines on Coach Summary; the
        -- source (NS.Areas) says it, and the key's Stay Alive tab says it
        -- over runs, counted in runs
        local sva = (NS.Areas() or {}).survival or {}
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "SURVIVAL"
        pcall(NS.RefreshInner)
        local st = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                st[#st + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        st = table.concat(st, "\n")
        NS.activeTab = "OVERVIEW"
        local onTab = st:find("deaths in 1 run.", 1, true) ~= nil
            and st:find("killed you twice or more", 1, true) ~= nil
        local sp = { detail = onTab and sva.sub or "",
                     population = (onTab and tostring(sva.line):find(" in 1 run in this dungeon", 1, true)) and "your 1 run" or "" }
        check("it names what repeated, over runs",
            (sp.detail or ""):find("recurring cause over 1 run", 1, true) ~= nil
            or (sp.detail or ""):find("no cause repeated over 1 run", 1, true) ~= nil,
            sp.detail)
        check("and counts runs, not pulls", (sp.population or ""):find("your 1 run", 1, true) ~= nil,
            sp.population)
    end
    if hk and hk.mode == "unsegmented" then
        check("a mixed field says both hero trees",
            hkText:find("players, both hero trees", 1, true) ~= nil, hkText)
    else
        check("a matched dungeon field names its tree",
            hk and hk.name and hkText:find(hk.name .. " players", 1, true) ~= nil, hkText)
    end
    NS.DemoOff()
end

print("the hero tree the top players run is on screen before a pull")
-- 25 Archon, 3 Voidweaver, unsplit. Played as Voidweaver, the tree
-- choice must lead Overview and name itself on Execution - with no pull
-- needed for either.
--
-- A FIXTURE, NOT A SEASON (2026-09-28). This read The Coiled Altar from
-- the shipped data; the first rerun made that field all Archon, and the
-- check failed while the screen described the new data correctly. The
-- scenario is now a test encounter with exactly this population, on a
-- real Shadow profile copied from whichever encounter has one.
do
    local function DeepCopy(v)
        if type(v) ~= "table" then return v end
        local o = {}
        for k, x in pairs(v) do o[k] = DeepCopy(x) end
        return o
    end
    local ids = {}
    for id, enc in pairs(NS.Reference.__byEncounter) do
        if type(enc) == "table" and type(enc["Priest:Shadow"]) == "table"
           and enc["Priest:Shadow"].cpm then
            ids[#ids + 1] = tostring(id)
        end
    end
    table.sort(ids)
    assert(ids[1], "no Priest:Shadow profile anywhere in this season's data")
    local copy = DeepCopy(NS.Reference.__byEncounter[ids[1]]["Priest:Shadow"])
    copy.heroes = nil
    copy.heroPopulation = { ["19"] = 25, ["18"] = 3 }
    NS.Reference.__byEncounter["99001"] = { __name = "Fixture 99001",
        __zone = "Test", __kind = "raid", ["Priest:Shadow"] = copy }
end
do
    local function tabText(tab)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = tab
        local ok, e = pcall(NS.RefreshInner)
        local all = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return table.concat(all, "\n"), ok, e
    end
    local realCT = C_ClassTalents
    M.set("C_ClassTalents", { GetActiveHeroTalentSpec = function() return 18 end,
                              GetActiveConfigID = function() return 1 end })
    NS._activeSubFor, NS._activeSubCached = nil, nil
    HindsightDB.encounter = "99001"
    HindsightCharDB.lastPull, HindsightCharDB.pulls = nil, {}
    local ov, ok, e = tabText("OVERVIEW")
    check("Overview draws", ok, e)
    -- The finding's title is a line of its own. The banner begins with
    -- the same words and continues "(25 of 28)", and a plain search
    -- was satisfied by the banner alone - a mutation that removed the
    -- finding left this check green.
    -- UPDATED 1.10.3 (ruling 009, B5/B6): the Overview quotes Build's
    -- lead, which for a hero tree is template B3, the finding's own
    -- sentence unchanged; it is a line of its own (the lead sentence).
    -- UPDATED task 10c: Deep dive's Overview opens with the coach's card,
    -- and Build's finding is its "By area" row: the same sentence, the
    -- row's own line (NS.Areas, without the full stop)
    -- UPDATED (Deep dive cleanup): BY AREA and Build's lead card left Deep
    -- dive. The finding's own sentence, unchanged, is in the Talents
    -- page's "?" (section 1); the area line still carries it (NS.Areas).
    local titled = false
    local hh = NS.HeroTreeHead and NS.HeroTreeHead()
    local area = (NS.Areas() or {}).build
    tabText("BUILD")
    local help = {}
    for _, l in ipairs((((NS.UI.ddDrawn or {}).sections or {})[1] or {}).help or {}) do help[#help + 1] = l end
    help = table.concat(help, "\n")
    if hh and area and area.line == hh:gsub("%.$", "") and help:find(hh, 1, true) then titled = true end
    check("Overview shows the tree the top players run, as a finding", titled, area and area.line)
    check("with the honest bound", help:find("At most 11%", 1, true) ~= nil)
    local ex = tabText("EXECUTION")
    check("Execution names whose figures it shows",
        ex:find("Top players here run Archon (25 of 28). You play Voidweaver", 1, true) ~= nil)
    M.set("C_ClassTalents", realCT)
    NS._activeSubFor, NS._activeSubCached = nil, nil
end

print("the timeline shows the boss's abilities, not only boss-mod messages")
do
    local NAMES = { [910001] = "Tidal Crash", [910002] = "Summon Tidecallers",
        [910003] = "Riptide", [910004] = "Undertow", [910005] = "Maelstrom",
        [910006] = "Brine Spray", [910007] = "Crushing Depths", [910008] = "Wave Break" }
    local realSpell = C_Spell
    M.set("C_Spell", { GetSpellName = function(id) return NAMES[id] end,
        GetSpellTexture = function() return 136243 end,
        GetSpellInfo = function(id) return { name = NAMES[id] or ("Spell " .. id), iconID = 136243 } end })
    SWEEP_ZONE = "The Tidebound Grotto"; HindsightDB.encounter = "3379"
    fire("ENCOUNTER_START", 3379, "Nymrissa Wavecaller", 14, 20)
    for round = 1, 3 do
        for id = 910001, 910008 do
            -- The first ability is cast more often, so it sorts first.
            local times = (id == 910001) and 3 or 1
            for _ = 1, times do
                fire("UNIT_SPELLCAST_SUCCEEDED", "boss1", "g", id); adv(4)
            end
        end
    end
    casts()
    fire("ENCOUNTER_END", 3379, "Nymrissa Wavecaller", 14, 20, 0)
    -- A boss-mod message recorded alongside, as BigWigs would.
    local lp = HindsightCharDB.lastPull
    lp.mechAt, lp.mechName = { 30 }, { "Adds (1)" }
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = "OVERVIEW"
    local ok, e = pcall(NS.RefreshInner)
    check("Overview draws with boss casts", ok, e)
    drawTimeline()
    local text = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            text[#text + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
    end
    local all = table.concat(text, "\n")
    -- UPDATED 2026-09-30: one BOSS ABILITIES lane; every tick names its
    -- ability on hover, so abilities are checked by their hover names.
    local hot = {}
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.mechName and w.hotKind ~= "death" then hot[w.mechName] = true end
    end
    check("the most frequent boss ability can be named", hot["Tidal Crash"] ~= nil)
    check("other boss abilities can be named", hot["Summon Tidecallers"] ~= nil)
    -- Nine abilities (eight boss casts and one boss-mod message).
    -- UPDATED 2026-09-29: no row limit any more - every ability has its
    -- own lane, so "none lost" means nine lanes and no "N others" fold.
    -- "Adds (1)" is the Adds lane.
    -- (Widgets are listed in creation order, not screen order - pooled
    -- rows are reused - so lanes are checked by name, not by position.)
    check("and nothing is folded into 'others'", all:match("(%d+) others") == nil)
    check("the boss-mod adds message hovers as Adds", hot["Adds"] ~= nil)
    M.set("C_Spell", realSpell)
end

print(failed == 0 and "harness_uisweep: all passed"
    or ("harness_uisweep: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
