-- harness_patchday.lua
--
-- RULING 004, 12.1.5 PATCH DAY.
--
-- T1: talents whose meaning changed in 12.1.5 (TalentChanges.lua,
-- generated from the two patches' trait files) are left out of the Build
-- comparison on BOTH sides while the reference predates the patch, and one
-- muted line names them. Fails closed: applies unless the reference says
-- its logs are from the new patch.
--
-- K1: a raid boss the reference does not have keeps its own
-- identity as a stub: no "Switched to" another boss, no other boss's
-- profile, a Build line that does not blame the spec, and Survival still
-- reachable.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
local M = S.M
local printed = {}
NS.Print = function(m) printed[#printed + 1] = tostring(m) end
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

-- UPDATED the Deep dive cleanup (owner, Dec 26): no paragraphs on a Deep
-- dive page; each section's explanation is its "?" help, read with the page
local function render(tab)
    -- the diff cache is cleared on real data changes; this test changes
    -- the profile in place, so it clears it too
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    NS.activeTab = tab
    local ok, err = pcall(NS.RefreshInner)
    if not ok then print("  draw error: " .. tostring(err)) end
    local all = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
    end
    for _, s in ipairs(((NS.UI or {}).ddDrawn or {}).sections or {}) do
        for _, h in ipairs(s.help or {}) do all[#all + 1] = (tostring(h):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    end
    return table.concat(all, "\n")
end

print("T1: the generated table")
check("TalentChanges.lua loaded", type(NS.TalentChanges) == "table"
    and NS.TalentChanges.patch == "12.1.5")
local E = NS.TalentChanges and NS.TalentChanges.entries or {}
check("the four entries whose talent changed",
    E[80141] and E[103733] and E[103745] and E[128609] and true or false)
local n = 0
for _ in pairs(E) do n = n + 1 end
check("and only those (no position-only entries, e.g. Eradicate 132287)", n == 4 and not E[132287], n)

print("T1: both sides, everywhere")
do
    local realHero, realMine, realNames = NS.HeroProfile, NS.MyTalents, NS.EntryNames
    local prof = { samples = 25, nodes = { ["128609"] = 25, ["1001"] = 25, ["1002"] = 24 } }
    NS.HeroProfile = function() return prof, "Hunter:Marksmanship", { mode = "hero", name = "Sentinel" } end
    NS.MyTalents = function() return { entries = { [128609] = true, [1002] = true, [1003] = true } } end
    NS.EntryNames = function()
        return { [128609] = { name = "Blood Fletching", icon = 1, spellID = 1319011 },
                 [1001] = { name = "Alpha", icon = 1, spellID = 1 },
                 [1002] = { name = "Beta", icon = 1, spellID = 2 },
                 [1003] = { name = "Gamma", icon = 1, spellID = 3 } }
    end
    local meta0 = NS.ReferenceMeta
    NS.ReferenceMeta = { generated = "2026-09-28" }
    -- The selected encounter's own __logsPatch decides, so pin one with no
    -- label. Reading whichever boss the installed reference sorts first
    -- passed on the 12.1 build and failed on the 12.1.5 rebuild, where
    -- every raid boss carries __logsPatch = "12.1.5".
    local sel0 = NS.SelectedEncounter
    NS.Reference.__byEncounter["9998"] = { __name = "Before the patch" }
    local function pinBefore()
        NS.SelectedEncounter = function() return { id = "9998", name = "Before the patch" } end
    end
    pinBefore()
    local function names(list)
        local o = {}
        for _, x in ipairs(list or {}) do o[#o + 1] = x.name end
        table.sort(o)
        return table.concat(o, ",")
    end
    local function has(d, nm)
        for _, k in ipairs({ "missing", "split", "extra" }) do
            for _, x in ipairs(d[k] or {}) do if x.name == nm then return k end end
        end
        if d.rate and d.rate[nm] then return "rate" end
        return nil
    end
    local d = NS.BuildDiff() or {}
    check("Alpha still compared (taken by all, not by you)", has(d, "Alpha") == "missing", names(d.missing))
    check("Gamma still yours alone", has(d, "Gamma") == "extra", names(d.extra))
    check("Blood Fletching in no list and no tree %", has(d, "Blood Fletching") == nil, has(d, "Blood Fletching"))
    check("named for the line", d.changedLeftOut and d.changedLeftOut[1] == "Blood Fletching")
    -- the reference side alone: you do not take it, they all do
    NS.MyTalents = function() return { entries = { [1002] = true } } end
    d = NS.BuildDiff() or {}
    check("not 'missing' when only the reference takes it", has(d, "Blood Fletching") == nil, has(d, "Blood Fletching"))
    -- your side alone: you take it, the reference does not
    prof.nodes["128609"] = nil
    NS.MyTalents = function() return { entries = { [128609] = true, [1002] = true } } end
    d = NS.BuildDiff() or {}
    check("not 'yours alone' when only you take it", has(d, "Blood Fletching") == nil, has(d, "Blood Fletching"))
    prof.nodes["128609"] = 25
    -- the logs are from 12.1.5: the table retires itself
    NS.ReferenceMeta = { generated = "2026-09-28", logsPatch = "12.1.5" }
    NS.MyTalents = function() return { entries = { [1002] = true } } end
    d = NS.BuildDiff() or {}
    check("logs from 12.1.5: compared again", has(d, "Blood Fletching") == "missing", has(d, "Blood Fletching"))
    check("and nothing said about it", d.changedLeftOut == nil)
    -- per encounter: the selected encounter's own __logsPatch decides
    NS.ReferenceMeta = { generated = "2026-09-28" }
    NS.Reference.__byEncounter["9999"] = { __name = "Test", __logsPatch = "12.1.5" }
    NS.SelectedEncounter = function() return { id = "9999", name = "Test" } end
    d = NS.BuildDiff() or {}
    check("an encounter whose logs are 12.1.5: compared again", has(d, "Blood Fletching") == "missing", has(d, "Blood Fletching"))
    NS.Reference.__byEncounter["9999"].__logsPatch = nil
    d = NS.BuildDiff() or {}
    check("the same encounter with no label: left out", has(d, "Blood Fletching") == nil)
    NS.Reference.__byEncounter["9999"] = nil
    pinBefore()
    -- missing logsPatch is "before": fails closed
    NS.ReferenceMeta = { generated = "2026-09-28" }
    d = NS.BuildDiff() or {}
    check("no logsPatch: left out (fails closed)", has(d, "Blood Fletching") == nil)
    -- a spec whose tree holds no listed entry: no line
    NS.EntryNames = function()
        return { [1001] = { name = "Alpha" }, [1002] = { name = "Beta" }, [1003] = { name = "Gamma" } }
    end
    d = NS.BuildDiff() or {}
    check("no listed entry in this tree: no line", d.changedLeftOut == nil)
    -- the drawn line, with the date from the reference's own stamp
    NS.EntryNames = function()
        return { [103733] = { name = "Holy Celerity" }, [103745] = { name = "Ultimate Serenity" },
                 [1002] = { name = "Beta" } }
    end
    NS.ReferenceMeta = { generated = "2026-10-01" }
    prof.nodes["103733"], prof.nodes["103745"] = 25, 25
    local txt = render("BUILD")
    check("the line names them and dates the reference",
        txt:find("Left out of this comparison: Holy Celerity, Ultimate Serenity. They changed in 12.1.5, after this reference was built (1 Oct).", 1, true) ~= nil,
        txt:match("Left out[^\n]*") or txt:sub(1, 160))
    -- the line shows even when nothing else differs (the tree map is
    -- hidden then, and the line once lived inside it)
    local nodes0 = prof.nodes
    prof.nodes = { ["1002"] = 25, ["103733"] = 25, ["103745"] = 25 }
    NS.MyTalents = function() return { entries = { [1002] = true } } end
    NS.ReferenceMeta = { generated = "2026-10-01" }
    local t3 = render("BUILD")
    check("with no other difference the line still shows",
        t3:find("Left out of this comparison: Holy Celerity, Ultimate Serenity.", 1, true) ~= nil, t3:sub(1, 200))
    prof.nodes = nodes0
    -- R1: one player is not a consensus
    prof.samples = 1
    NS.ReferenceMeta = { generated = "2026-09-28", logsPatch = "12.1.5" }
    NS.MyTalents = function() return { entries = { [1002] = true } } end
    d = NS.BuildDiff() or {}
    check("a 1-player reference is too few to compare", d.tooFew == true and #(d.missing or {}) == 0
        and #(d.extra or {}) == 0, #(d.missing or {}))
    local bf = 0
    for _, f in ipairs(NS.Priorities() or {}) do if f.area == "BUILD" then bf = bf + 1 end end
    check("and yields no Build finding", bf == 0, bf)
    -- REWRITTEN (cleanup 2, owner, Dec 27): NS.Areas' Build line went with
    -- BY AREA; it was Build's B6 lead without its full stop, read here.
    local ar = NS.BuildLead() or {}
    check("Build's lead says too few, not in line", ar.template == "B6" and ar.text == "Too few players to say (1).", ar.text)
    local t2 = render("BUILD")
    check("the Build tab says so", t2:find("Only 1 player in this reference", 1, true) ~= nil, t2:sub(1, 200))
    prof.samples = 5
    d = NS.BuildDiff() or {}
    check("five players are compared", not d.tooFew and #(d.missing or {}) > 0, #(d.missing or {}))
    NS.HeroProfile, NS.MyTalents, NS.EntryNames, NS.ReferenceMeta = realHero, realMine, realNames, meta0
    NS.SelectedEncounter = sel0
    NS.Reference.__byEncounter["9998"] = nil
end

print("K1: a raid boss the reference does not have")
do
    -- Kith'ix was this boss on patch day; the 12.1.5 rebuild added it, so
    -- the harness pulled a boss the installed reference now HAS and failed
    -- against the owner's data. A made-up id no reference can contain
    -- keeps the test about the behaviour, not about which build is installed.
    local NEW_ID, NEW_NAME = 3999, "Test Unreferenced Boss"
    check("the test boss is not in the reference",
        (NS.Reference.__byEncounter or {})[tostring(NEW_ID)] == nil)
    SWEEP_ZONE = "The Venomous Abyss"
    M.set("GetInstanceInfo", function() return SWEEP_ZONE, "raid", 16 end)
    S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
    HindsightDB.encounter = "3420"
    printed = {}
    S.fire("ENCOUNTER_START", NEW_ID, NEW_NAME, 16, 20)
    local said = table.concat(printed, "\n")
    check("no 'Switched to' another boss", not said:find("Switched to", 1, true), said)
    check("the selection is the boss's own", HindsightDB.encounter == tostring(NEW_ID), HindsightDB.encounter)
    local sel = NS.SelectedEncounter() or {}
    check("a stub, not the first boss in the list", sel.stub == true and sel.name == NEW_NAME, sel.name)
    check("no other boss's profile", NS.MyProfile() == nil)
    local txt = render("BUILD")
    check("Build says the boss is not in the reference yet",
        txt:find("This boss isn't in the reference yet", 1, true) ~= nil, txt:sub(1, 200))
    check("and does not blame the spec", not txt:find("too few", 1, true))
    -- a death on it reaches Survival, with its last 10 s
    M.set("C_DeathRecap", { GetRecapEvents = function()
        return { { spellId = 1, spellName = "Void Lash", amount = 90000, timestamp = 1, event = "SPELL_DAMAGE" } } end })
    S.adv(5); S.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", 589)
    S.adv(5); S.fire("PLAYER_DEAD")
    S.adv(20); S.fire("ENCOUNTER_END", NEW_ID, NEW_NAME, 16, 20, 0)
    local sv = render("SURVIVAL")
    -- UPDATED the Deep dive cleanup: YOUR LAST DEATH is section 2's question
    check("Survival shows the death on it", sv:find("Your last death that counted: could you have lived?", 1, true) ~= nil
        and (((NS.UI.ddDrawn or {}).sections or {})[2] or {}).answer ~= "No death that counted on this boss.", sv:sub(1, 200))
    -- UPDATED 1.10.4 (judge 14.12a): the line is in words
    check("with its last 10 s", sv:find("What you cast in your last 10 seconds, oldest first:", 1, true) ~= nil)
    local ov = render("OVERVIEW")
    check("Overview never says the talents or casts are in line with a reference that does not exist",
        not ov:find("Your talents match the reference players", 1, true)
        and not ov:find("Your casts are within the reference range", 1, true), ov:match("In line[^\n]*"))
    -- UPDATED 1.10.3 (ruling 009, B5): the cards are gone; the Build area
    -- line says the boss isn't in the reference yet.
    -- RETIRED the Deep dive cleanup (owner, Dec 26): Coach Summary's Deep
    -- dive has no area cards (By area left the page); Talents says it
    -- (checked above) and Casting says it (below)
    local ex = render("EXECUTION")
    check("Execution says the boss is not in the reference, not that nothing was recorded",
        ex:find("NOT IN THE REFERENCE YET", 1, true) ~= nil and not ex:find("NOTHING RECORDED YET", 1, true),
        ex:sub(1, 200))
    -- a boss the reference HAS still switches, by id
    printed = {}
    S.fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    check("a referenced boss still selects itself", HindsightDB.encounter == "3420", HindsightDB.encounter)
    S.fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
end

print(failed == 0 and "harness_patchday: PASS" or ("harness_patchday: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
