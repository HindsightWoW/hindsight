-- harness_heroic.lua
--
-- Two raid difficulties (release 1, task 9b; SPEC-2.0, "What to compare
-- with"). A pull is compared with top players on its own difficulty.
-- Heroic comes from its own file, kept apart from Mythic's, as
-- NS.ReferenceByDifficulty.heroic = { meta, ref = { __byEncounter } }.
-- Small made-up Heroic data, built here from the demo's Mythic profile:
--
--   - no Heroic data: the addon behaves as it does now, screen for screen
--   - a Heroic pull with Heroic data for the spec: compared with top
--     players on Heroic; casting and talents judged, rungs 3, 4 and 6 on
--   - a Heroic pull, Heroic data but not for this spec: Mythic's profile,
--     as now, and rungs 3, 4 and 6 stay off
--   - Normal and Raid Finder stay on deaths only; Mythic+ is unchanged
--   - "Casting is compared on Mythic pulls" and "Optional: what Mythic
--     players run" show only when the pull's own difficulty has no data
--   - a Mythic pull never uses Heroic data

local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end
local function has(lines, s)
    for _, l in ipairs(lines) do if l:find(s, 1, true) then return true end end
    return false
end
-- what a reader sees on the three Focus screens and Deep dive's Execution
local function screens()
    local out = {}
    HindsightCharDB.view = "focus"
    for _, tab in ipairs({ "OVERVIEW", "EXECUTION", "SURVIVAL" }) do out[#out + 1] = P.draw(tab) end
    HindsightCharDB.view = "deep"
    out[#out + 1] = P.draw("EXECUTION")
    out[#out + 1] = P.draw("BUILD")
    HindsightCharDB.view = "focus"
    return table.concat(out, "\n----\n")
end
local function quick()
    HindsightCharDB.view = "focus"
    P.draw("EXECUTION")
    local bad, words, lines = C.check(NS, UI.content.quickWins)
    return lines, bad, words
end

-- the selected pull, on another difficulty. In game a difficulty comes
-- with a new pull, whose stamp clears the cached comparison; this stand-in
-- changes it in place, so it clears the cache itself
local realPull = NS.SelectedPull
local function onDifficulty(id)
    NS.InvalidateDiff("test")
    NS.SelectedPull = function()
        local p = realPull()
        if type(p) ~= "table" then return p end
        local c = {}
        for k, v in pairs(p) do c[k] = v end
        c.difficultyID = id
        return c
    end
end
local function mythicPull() NS.InvalidateDiff("test"); NS.SelectedPull = realPull end

-- made-up Heroic data: the demo's Mythic profile, relabelled Heroic
local function heroicData(forSpec)
    local sel = NS.SelectedEncounter()
    local prof, key = NS.MyProfile()
    local h = P.deep(prof)
    h.difficulty = "heroic"
    local set = { __name = sel.name, __kind = "raid" }
    set[forSpec or key] = h
    NS.ReferenceByDifficulty = { heroic = {
        meta = { difficulty = "heroic", generated = "2026-12-19" },
        ref = { __byEncounter = { [sel.id] = set }, __contextual = NS.Reference.__contextual },
    } }
    return h, prof
end
local function noHeroic() NS.InvalidateDiff("test"); NS.ReferenceByDifficulty = nil end

print("1. no Heroic data: as it is now")
demo("dps")
noHeroic()
screens()   -- the session's first draw fits the window once: compare after it
local baseMythic = screens()
onDifficulty(15)
local baseHeroic = screens()
local lines = quick()
check("Heroic pull, no data: casting is compared on Mythic pulls", has(lines, "Casting is compared on Mythic pulls"))
-- UPDATED task 12c (owner's brief, Dec 22): Quick Wins is three blocks and a
-- talents strip now; the strip's chip says "Optional" or "N to check"
check("... and talents are optional", has(lines, "Optional"))
check("... compared with your own deaths", NS.CoachComparison() == "Your own deaths")
check("... the coach gives no casting or talent item", (function()
    for _, it in ipairs(NS.Coach()) do if it.rung == 3 or it.rung == 4 or it.rung == 6 then return false end end
    return true
end)())
-- Heroic data for another boss only: nothing changes
local sel = NS.SelectedEncounter()
NS.ReferenceByDifficulty = { heroic = { meta = {}, ref = { __byEncounter = { ["99999"] = { ["Monk:Windwalker"] = {} } } } } }
check("Heroic data for another boss: every screen is unchanged", screens() == baseHeroic)
mythicPull()
check("... and on a Mythic pull too", screens() == baseMythic)

print("2. a Heroic pull with Heroic data for your spec")
heroicData()
onDifficulty(15)
local h = NS.ReferenceByDifficulty.heroic.ref.__byEncounter[sel.id]["Monk:Windwalker"]
check("the Heroic profile is used", (NS.MyProfile()) == h)
local rot = NS.RotationDiff()
check("compared with top players on Heroic", rot.refDifficultyID == 15 and rot.refDifficulty == "Heroic"
    and NS.CoachComparison(rot) == "Top players on Heroic", tostring(rot.refDifficulty))
check("casting is compared", NS.ExecutionState(rot) == "compared")
lines = quick()
-- UPDATED task 12c (owner's brief, Dec 22): Quick Wins is three blocks and a
-- talents strip now; the strip's chip says "Optional" or "N to check"
check("Quick Wins: casting compared, no grey line", not has(lines, "Casting is compared on")
    and (has(lines, " below") or has(lines, "On track")))
check("Quick Wins: talents judged, never optional", has(lines, "to check") and not has(lines, "Optional"))
local q = NS.CoachQuickWins()
check("Quick Wins counts the fix and the talents", #q.casting.fixes >= 1 and #q.talents.missing >= 1 and not q.talents.optional)
local rungs = {}
for _, it in ipairs(NS.Coach()) do rungs[it.rung] = true end
check("the coach's casting and talent rungs are on", rungs[4] or rungs[3] or rungs[6], "no rung 3, 4 or 6")
for _, it in ipairs(NS.Coach()) do
    if it.rung == 3 or it.rung == 4 or it.rung == 6 then
        check("its basis names Heroic: " .. tostring(it.basis), it.basis == "Top players on Heroic")
    end
end
local _, bad, words = quick()
-- UPDATED task 12c: Quick Wins' word limit is Coach Summary's, 120 (was under 90)
check("Quick Wins is sound on Heroic data", #bad == 0 and words <= 120, bad[1] or words)

print("3. Heroic data, but not for your spec")
heroicData("Mage:Fire")
onDifficulty(15)
local mp = NS.MyProfile()
check("Mythic's profile is used, as now", mp and mp.difficulty == "mythic")
rot = NS.RotationDiff()
check("rungs 3, 4 and 6 stay off", (function()
    for _, it in ipairs(NS.Coach()) do if it.rung == 3 or it.rung == 4 or it.rung == 6 then return false end end
    return true
end)())
lines = quick()
check("the grey line names Mythic only: your spec has no Heroic players",
    has(lines, "Casting is compared on Mythic pulls") and has(lines, "Optional"))

print("4. Normal and Raid Finder stay on deaths only")
heroicData()
for _, d in ipairs({ { 14, "Normal" }, { 17, "Raid Finder" } }) do
    onDifficulty(d[1])
    local p = NS.MyProfile()
    check(d[2] .. ": Mythic's profile, never Heroic's", p and p.difficulty == "mythic")
    check(d[2] .. ": compared with your own deaths", NS.CoachComparison() == "Your own deaths")
    lines = quick()
    check(d[2] .. ": \"Casting is compared on Mythic and Heroic pulls\"",
        has(lines, "Casting is compared on Mythic and Heroic pulls"))
end

print("5. a Mythic pull never uses Heroic data")
heroicData()
mythicPull()
check("Mythic's profile", (NS.MyProfile()).difficulty == "mythic")
noHeroic()
local without = screens()
heroicData()
check("every screen as without Heroic data", screens() == without)

print("6. Mythic+ is unchanged")
demo("dps key")
noHeroic()
local keyBase = screens()
-- Heroic data under the key's own id: a key never reads it
local ks = NS.SelectedEncounter()
NS.ReferenceByDifficulty = { heroic = { meta = {}, ref = { __byEncounter = { [ks.id] = { ["Monk:Windwalker"] = { difficulty = "heroic" } } } } } }
onDifficulty(15)
check("a key never takes a Heroic set", NS.DifficultySet() == nil)
check("every screen unchanged", screens() == keyBase)
mythicPull()

print("7. switching difficulty never serves the other's talents")
demo("dps")
local hp = heroicData()
hp.samples = 7     -- too few: the Heroic comparison says so; Mythic's does not
onDifficulty(15)
local d1 = NS.BuildDiff()
mythicPull()
local d2 = NS.BuildDiff()
check("Heroic, then Mythic: each its own", d1 and d1.tooFew ~= true and d1.samples == 7 and d2 and d2.samples == 50,
    tostring(d1 and d1.samples) .. " / " .. tostring(d2 and d2.samples))

print("8. a Heroic pull names the Heroic data's date and patch (task 9c)")
-- header, its tooltip and Settings: the build the pull is compared with
local function told()
    HindsightCharDB.view = "focus"
    P.draw("EXECUTION")
    local tip = NS.UI.header and NS.UI.header.tip and NS.UI.header.tip.tip or {}
    local h8 = NS.DataHealth()
    -- UPDATED task 10c (owner, Dec 20): one Settings screen in both views;
    -- the data's date, age and patch are on its foot
    local function foot()
        local FS = NS.UI.settingsParts
        return FS and FS.box and FS.box.__shown and P.plain(FS.foot.__text or "") or ""
    end
    local okF = pcall(P.draw, "SETTINGS")
    local fsettings = okF and foot() or ""
    HindsightCharDB.view = "deep"
    local okS = pcall(P.draw, "SETTINGS")
    local settings = okS and foot() or ""
    HindsightCharDB.view = "focus"
    return { built = NS.RefBuiltDate(), patch = NS.DataPatch(), generated = h8.generated, game = h8.patch,
             tip = table.concat(tip, " | "), settings = settings, fsettings = fsettings, age = NS.DataAgeDays() }
end
demo("dps")
noHeroic()
mythicPull()
local mythicTold = told()
heroicData()
local H8 = NS.ReferenceByDifficulty.heroic
H8.meta.generated, H8.meta.traitBuild = "2026-12-19", "12.1.7.62000"
H8.ref.__byEncounter[NS.SelectedEncounter().id].__logsPatch = "12.1.7"
check("the stand-in is a different build from Mythic's", mythicTold.generated ~= "2026-12-19"
    and mythicTold.patch ~= "12.1.7", mythicTold.generated .. " " .. tostring(mythicTold.patch))
onDifficulty(15)
local ht = told()
local heroicDay = NS.DataDateShort("2026-12-19")
check("header: data from the Heroic build's date", ht.built == "19 Dec", ht.built)
check("header: the Heroic boss's patch", ht.patch == "12.1.7", ht.patch)
check("tooltip: \"Data from " .. heroicDay .. "\" and \"patch 12.1.7\"",
    ht.tip:find("Data from " .. heroicDay, 1, true) and ht.tip:find("patch 12.1.7", 1, true), ht.tip)
local function ageText(a) return a == 0 and "today" or (a == 1 and "1 day old") or (tostring(a) .. " days old") end
check("Settings: one screen, the same facts in Focus and Deep dive", ht.settings ~= "" and ht.settings == ht.fsettings,
    ht.settings .. " / " .. ht.fsettings)
check("Settings: the Heroic build's date and its age", ht.generated == "2026-12-19"
    and ht.settings:find("Top players' data from " .. heroicDay .. " (" .. ageText(ht.age) .. ")", 1, true) ~= nil
    and not ht.settings:find("Top players' data from " .. NS.DataDateShort(mythicTold.generated), 1, true), ht.settings)
check("Settings: the Heroic build's patch", ht.game == "12.1.7.62000"
    and ht.settings:find("Patch 12.1.7", 1, true) ~= nil and not ht.settings:find("Patch 12.1.5", 1, true), ht.settings)
check("a Mythic pull's Settings: Mythic's date, age and patch", mythicTold.settings:find("Top players' data from "
    .. NS.DataDateShort(mythicTold.generated) .. " (" .. ageText(mythicTold.age) .. ")", 1, true) ~= nil
    and mythicTold.settings:find("Patch " .. tostring(mythicTold.game):match("^(%d+%.%d+%.%d+)"), 1, true) ~= nil,
    mythicTold.settings)
check("its age is the Heroic build's", ht.age ~= mythicTold.age or mythicTold.generated == "2026-12-19", ht.age)
mythicPull()
local back = told()
check("a Mythic pull: Mythic's date and patch again", back.built == mythicTold.built and back.patch == mythicTold.patch
    and back.generated == mythicTold.generated and back.tip == mythicTold.tip and back.settings == mythicTold.settings, back.generated)
-- Heroic data, but none for your spec: compared with Mythic, dated Mythic
local other = P.deep(H8)
heroicData("Mage:Fire")
NS.ReferenceByDifficulty.heroic.meta = other.meta
onDifficulty(15)
local ot = told()
check("a Heroic pull your spec has no Heroic players for: Mythic's date and patch",
    ot.built == mythicTold.built and ot.patch == mythicTold.patch and ot.generated == mythicTold.generated, ot.generated)

print("9. the renamed-talents check reads the Heroic data's patch")
-- the rule is off when the logs are from the patch the renames came in
demo("dps")
noHeroic()
mythicPull()
local mhdr = NS.Reference.__byEncounter[NS.SelectedEncounter().id]
local mWas = mhdr.__logsPatch
mhdr.__logsPatch = "12.0.7"        -- Mythic's logs: before the renames
local tcPatch = NS.TalentChanges.patch
check("Mythic pull, Mythic logs before the renames: the check applies", NS.ChangedTalents() ~= nil)
heroicData()
NS.ReferenceByDifficulty.heroic.ref.__byEncounter[NS.SelectedEncounter().id].__logsPatch = tcPatch
onDifficulty(15)
check("Heroic pull, Heroic logs from " .. tcPatch .. ": the check is off", NS.ChangedTalents() == nil)
mythicPull()
check("back on Mythic: Mythic's patch again", NS.ChangedTalents() ~= nil)
heroicData("Mage:Fire")
NS.ReferenceByDifficulty.heroic.ref.__byEncounter[NS.SelectedEncounter().id].__logsPatch = tcPatch
onDifficulty(15)
check("Heroic pull, no Heroic players for your spec: Mythic's patch", NS.ChangedTalents() ~= nil)
mhdr.__logsPatch = mWas

noHeroic()
mythicPull()
demo("off")
P.done("harness_heroic")
