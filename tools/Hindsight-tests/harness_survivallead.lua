-- harness_survivallead.lua
--
-- RULING 009 (1.10.3), B7: SURVIVAL, OPTION A.
--
-- The ruling names harness_deathgroup, harness_defensives and
-- harness_wording for these checks; deathgroup is a pure mirror of
-- GroupByCause with no stub, and wording is shared with Builder A's
-- items, so B7's checks live here and are listed for T to fold in.
--   * the lead is one of S1 to S4, word for word, with "Cast by {boss}.
--     Earliest at {t}, latest at {t}." under S1;
--   * none of "STATE UNKNOWN", "group tool", "telegraphed" alone,
--     "AVAILABLE", "unused", "usually", "keeps killing", "the hit that
--     killed you", "not used" on the tab (every fold open);
--   * the ready count is "{a} of {c}", and equals the cause's counts;
--   * defensives read "ready", "on cooldown", "can't tell", "raid cooldown";
--   * the cause list counts deaths ("{k} times") under "What killed you
--     most often"; its WHEN is the two ends, never the first three;
--   * the last death's top row is "the last hit before you died";
--   * the damage meter's label sentence only when a row has a label;
--   * the Unworthy line is plain secondary text on both tabs.

local P = dofile("b_prelude.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain
if NS.Frame then NS.Frame:Show() end
-- every fold open, so nothing hides from the word checks
local realFO = T.FoldOpen
T.FoldOpen = function() return true end
local quiet = function() end

print("the templates, word for word")
local L = NS.SurvivalLeadOf
check("NS.SurvivalLeadOf exists", type(L) == "function")
if type(L) == "function" then
    local rec = { pulls = {
        { deaths = { { t = 7.2, causeID = 1, spellName = "Venom Rupture" } } },
        { deaths = { { t = 492.4, causeID = 1, spellName = "Venom Rupture" } } },
        { deaths = { { t = 9, causeID = 1, spellName = "Venom Rupture" } } },
        { deaths = { { t = 600, causeID = 2, spellName = "Other" } } },
    } }
    -- Screenshot fix 4 (Dec 26): the lead is the deaths that counted, as
    -- Focus speaks of them (the summary's countedClusters and
    -- countedDeaths), not what killed you most over every death; the
    -- sentence says "before the pull was lost". Rewritten from the
    -- every-death fixtures and wording; the times, the source and the
    -- clock rule are checked as before, on the counted deaths.
    local function m(t) return { t = t, causeID = 1, spellName = "Venom Rupture", cause = "Venom Rupture (Zul'jan)" } end
    local s1 = { pulls = 100, totalDeaths = 94, countedDeaths = 40, clusters = {
        { n = 50, causeID = 3, spellName = "Melee", cause = "Melee (Add)" } },
        countedClusters = { { n = 32, name = "Venom Rupture", members = { m(7.2), m(492.4), m(9) } } } }
    -- UPDATED 1.10.3 (judge section 13, D3): the record names the selected
    -- pull's difficulty, and the templates say it: "in {n} {D} pulls".
    rec.difficultyName = "Mythic"
    local a = L(s1, rec, { kind = "raid", name = "The Coiled Altar" })
    check("S1", a and a.template == "S1"
        and a.text == "Venom Rupture has killed you 32 times before the pull was lost, in 100 Mythic pulls on this boss.", a and a.text)
    check("S1 is the counted cause, not the most common over every death", a and not a.text:find("Melee", 1, true))
    check("S1's line: the source, then the two ends of its own deaths", a and a.sub
        == "Cast by Zul'jan. Earliest at 0:07, latest at 8:12.", a and a.sub)
    -- [F3 1.10.3, in-game 2026-11-17] the card said "latest at 9:23" where
    -- the cause table under it said "latest 9:22" for the same death: the
    -- card rounded, the table (and every clock on the tabs) cuts the
    -- seconds. One rule: cut, as a game timer does.
    local mem = s1.countedClusters[1].members
    mem[#mem + 1] = m(562.7)
    local a2 = L(s1, rec, { kind = "raid", name = "The Coiled Altar" })
    check("a death at 562.7 s reads 9:22, as the table under the card does", a2 and a2.sub
        == "Cast by Zul'jan. Earliest at 0:07, latest at 9:22.", a2 and a2.sub)
    table.remove(mem)
    local MY = { difficultyName = "Mythic" }   -- UPDATED 1.10.3 (D3), as above
    -- the summary's counts: no cause killed you twice before the pull was lost
    local one = { { n = 1, name = "X", members = { { t = 30, spellName = "X", cause = "X" } } } }
    local b = L({ pulls = 12, totalDeaths = 5, countedDeaths = 3, clusters = { { n = 2, spellName = "Y", cause = "Y" } },
        countedClusters = one }, MY, { kind = "raid" })
    check("S2: the counted deaths, each to a different cause", b and b.template == "S2"
        and b.text == "5 deaths in 12 Mythic pulls on this boss. 3 came before the pull was lost, each to a different cause.", b and b.text)
    local b1 = L({ pulls = 12, totalDeaths = 5, countedDeaths = 1, clusters = {}, countedClusters = one }, MY, { kind = "raid" })
    check("S2: one counted death", b1 and b1.text == "5 deaths in 12 Mythic pulls on this boss. 1 came before the pull was lost.", b1 and b1.text)
    local b0 = L({ pulls = 12, totalDeaths = 5, countedDeaths = 0, clusters = { { n = 3, spellName = "Y", cause = "Y" } },
        countedClusters = {} }, MY, { kind = "raid" })
    check("S2: none counted", b0 and b0.text == "5 deaths in 12 Mythic pulls on this boss, all after the pull was lost.", b0 and b0.text)
    -- UPDATED 1.10.4 (judge 14.15, S2 carried from 12.2d): a summary without
    -- the counts says what it said
    local bOld = L({ pulls = 12, totalDeaths = 5, clusters = { { n = 1, spellName = "X", cause = "X" } } }, MY, { kind = "raid" })
    check("S2 without the counts", bOld and bOld.template == "S2"
        and bOld.text == "5 deaths in 12 Mythic pulls on this boss. No cause has killed you more than once.", bOld and bOld.text)
    local c = L({ pulls = 13, totalDeaths = 0, clusters = {} }, MY, { kind = "raid" })
    check("S3", c and c.template == "S3" and c.text == "No deaths in 13 Mythic pulls on this boss.", c and c.text)
    -- [1.10.3 D3] the difficulty unknown (pulls saved before 10-25): all
    -- pulls counted, and said, word for word.
    local ALL = { allDifficulties = true }
    local a3 = L(s1, { pulls = rec.pulls, allDifficulties = true }, { kind = "raid" })
    check("S1, difficulty unknown", a3 and a3.text
        == "Venom Rupture has killed you 32 times before the pull was lost, in 100 pulls on this boss, all difficulties.", a3 and a3.text)
    local b3 = L({ pulls = 12, totalDeaths = 5, clusters = {} }, ALL, { kind = "raid" })
    check("S2, difficulty unknown", b3 and b3.text   -- UPDATED 1.10.4 (14.15)
        == "5 deaths in 12 pulls on this boss, all difficulties. No cause has killed you more than once.", b3 and b3.text)
    local c3 = L({ pulls = 1, totalDeaths = 0, clusters = {} }, ALL, { kind = "raid" })
    check("S3, difficulty unknown", c3 and c3.text == "No deaths in 1 pull on this boss, all difficulties.", c3 and c3.text)
    local raid
    for _, e in ipairs(NS.Encounters() or {}) do if e.kind == "raid" then raid = e; break end end
    local d = L(nil, nil, raid)
    check("S4 is the existing no-pull line", d and d.template == "S4"
        and d.text == ("No pull recorded for " .. tostring(raid and raid.name) .. " yet."), d and d.text)
    check("a key has no Survival template", L({ runs = 3 }, nil, { kind = "dungeon" }) == nil)
    -- whole words: "cause" is not "use"
    local banned = { "try", "use", "consider", "should", "worth", "because", "usually", "often",
                     "always", "keeps", "avoidable", "no longer" }
    local bad = {}
    for _, x in ipairs({ a, b, c, d }) do
        for _, w in ipairs(banned) do
            if x and (" " .. x.text:lower() .. " "):find("[^%a]" .. w .. "[^%a]") then
                bad[#bad + 1] = x.template .. ":" .. w
            end
        end
    end
    check("no banned word in a Survival lead", #bad == 0, table.concat(bad, ", "))
end

-- ---- the demo scenes, drawn --------------------------------------------
local BANNED = { "No single cause has killed you 3 times", "STATE UNKNOWN", "group tool", "AVAILABLE", "unused", "usually", "keeps killing",
                 "the hit that killed you", "not used", "RECURRING DEATH PATTERNS", "Worth reviewing",
                 "a defensive was available" }
-- UPDATED 1.10.3 (judge section 13, D3): the demo pull is Mythic, so its
-- lead names it: "in {n} Mythic pulls on this boss".
local LEADRX = {
    -- screenshot fix 4: the deaths that counted (S1, S2)
    "^.+ killed you %d+ times? before the pull was lost, in %d+ Mythic pulls? on this boss%.$",
    "^%d+ deaths? in %d+ Mythic pulls? on this boss%. %d+ came before the pull was lost[%.,].*$",
    "^%d+ deaths? in %d+ Mythic pulls? on this boss, all after the pull was lost%.$",
    "^%d+ deaths? in %d+ Mythic pulls? on this boss%. No cause has killed you more than once%.$",   -- UPDATED 1.10.4 (14.15)
    "^No deaths in %d+ Mythic pulls? on this boss%.$",
    "^No pull recorded for .+ yet%.$",
}
print("the raid demo scenes")
for _, scene in ipairs({ "tank", "dps", "healer" }) do
    print = quiet; NS.DemoToggle(scene); print = P.realPrint
    local txt = P.draw("SURVIVAL")
    local cards = 0
    for _, w in ipairs(S.widgets) do
        if w.hsTag == "leadcard" and w.__shown then cards = cards + 1 end
    end
    -- UPDATED the Deep dive cleanup (owner, Dec 26): no "Short version" box
    -- on any Deep dive page (Focus is the short version); the page opens
    -- with its top line, not a section: the deaths, the pulls and their
    -- difficulty, and how many counted. S1 to S4 are still checked above.
    check(scene .. ": no lead card", cards == 0, cards)
    local top = ((NS.UI.ddDrawn or {}).top or {}).text
    check(scene .. ": the top line counts the deaths in the Mythic pulls", top
        and top:find("^%d+ deaths? in %d+ Mythic pulls?[ .]") ~= nil, top)
    check(scene .. ": and says how many came before the pull was lost", top
        and (top:find("came before the pull was lost", 1, true) or top:find("None came before", 1, true)) ~= nil, top)
    local hits = {}
    for _, b in ipairs(BANNED) do if txt:find(b, 1, true) then hits[#hits + 1] = b end end
    for line in txt:gmatch("[^\n]+") do
        local lo = line:lower()
        local i = lo:find("telegraphed", 1, true)
        -- UPDATED the Deep dive cleanup: the brief's own column head,
        -- "Telegraphed", over Yes or No, is not the retired word alone
        if i and not lo:find("marks it as telegraphed", 1, true) and not lo:find("flags this as telegraphed", 1, true)
            and line ~= "TELEGRAPHED" then
            hits[#hits + 1] = "telegraphed alone: " .. line:sub(1, 50)
        end
    end
    check(scene .. ": no retired word on the tab", #hits == 0, table.concat(hits, " | "))
    -- UPDATED the Deep dive cleanup: the cause list is section 1's rows, a
    -- row each counted death; the ready count the answer gives is theirs
    do
        local dd = NS.UI.ddDrawn or {}
        local s1 = (dd.sections or {})[1] or {}
        local n, ready = #(dd.counted or {}), 0
        for _, r in ipairs(dd.counted or {}) do
            if (r.lived or ""):find("was ready, not pressed", 1, true) then ready = ready + 1 end
        end
        local a = s1.answer or ""
        local said = (ready == 0 and not a:find("was ready", 1, true))
            or (ready == n and n > 0 and (a:find("Each time a defensive was ready", 1, true)
                or a:find(" A defensive was ready and you didn't press it.", 1, true)))
            or (ready > 0 and ready < n and (a:find(" Once a defensive was ready", 1, true)
                or a:find(" " .. ready .. " times a defensive was ready", 1, true)))
        check(scene .. ": the ready count is the rows' own", said and true or false, ready .. " of " .. n .. ": " .. a)
    end
    -- the cause list: deaths, counted, under its header
    if txt:find("WHAT KILLED YOU MOST OFTEN ON THIS BOSS", 1, true) then
        check(scene .. ": counts read 'N times', not 'Nx'", txt:find("\n%d+ times\n") ~= nil
            and not txt:find("\n%d+x\n"))
    end
    check(scene .. ": no WHEN cell lists the first three", not txt:find("%d+:%d%d, %d+:%d%d, %d+:%d%d"))
    -- the last death
    if txt:find("YOUR LAST DEATH", 1, true) then
        check(scene .. ": the top row is the last hit", txt:find("\nlast hit\n", 1, true) ~= nil)
        check(scene .. ": and says so", txt:find("last hit = the last hit before you died", 1, true) ~= nil)
    end
    -- defensives: the four plain words
    if txt:find("YOUR DEFENSIVES AT DEATH", 1, true) then
        local any = txt:find("\nready\n", 1, true) or txt:find("\non cooldown\n", 1, true)
            or txt:find("\ncan't tell\n", 1, true)
        check(scene .. ": defensive states in plain words", any ~= nil)
    end
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("a group cooldown is a raid cooldown")
do
    print = quiet; NS.DemoToggle("healer"); print = P.realPrint
    local txt = P.draw("SURVIVAL")
    if txt:find("YOUR DEFENSIVES AT DEATH", 1, true) then
        local MM = NS.MM
        local grp = false
        local s = MM.BuildEncounterSummary((select(2, NS.SelectedDeathKey())))
        for _, d in ipairs((s and s.lastPullDeaths) or {}) do
            for _, t in ipairs(d.tools or {}) do
                if MM.IsExternalDefensive and MM.IsExternalDefensive(t.sid) then grp = true end
            end
        end
        check("a group tool reads 'raid cooldown' (or the scene has none)",
            (not grp) or txt:find("raid cooldown", 1, true) ~= nil)
    end
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("defensive states and the ready count, on a death built for them")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local realB = MM.BuildEncounterSummary
    MM.BuildEncounterSummary = function(...)
        local s = realB(...)
        if type(s) == "table" then
            local ds = s.lastPullDeaths
            local newest = ds and ds[#ds]
            if newest then
                newest.tools = {
                    { name = "Obsidian Scales", ready = true, external = false },
                    { name = "Renewing Blaze", unknown = true, external = false },
                    { name = "Zephyr", remain = 46, external = true },
                    { name = "Time Dilation", ready = true, external = true },
                }
            end
            local c = s.clusters and s.clusters[1]
            if c then
                c.n = math.max(2, c.n or 0)
                c.verdict, c.availN, c.checkedN = "TELEGRAPHED - TOOLS READY", 3, 5
            end
        end
        return s
    end
    local txt = P.draw("SURVIVAL")
    MM.BuildEncounterSummary = realB
    check("ready", txt:find("\nready\n", 1, true) ~= nil)
    -- REWRITTEN (owner, Dec 22): a row that would say "can't tell" is left out
    check("no row says can't tell", txt:find("\ncan't tell\n", 1, true) == nil)
    check("on cooldown, with the time left", txt:find("\non cooldown\n", 1, true) ~= nil
        and txt:find("0:46 left", 1, true) ~= nil)
    check("raid cooldown", txt:find("raid cooldown", 1, true) ~= nil)
    check("none of the old words", not txt:find("STATE UNKNOWN", 1, true) and not txt:find("group tool", 1, true)
        and not txt:find("AVAILABLE", 1, true) and not txt:find("unused", 1, true))
    -- RETIRED the Deep dive cleanup: the cause list's "{a} of {c}" note left
    -- with "What killed you most often"; section 1 counts the ready
    -- defensives from its own rows (checked in the demo loop above)
    check("the summary hands the call back, plainly", txt:find("Whether it fits this damage is your call.", 1, true) ~= nil
        and not txt:find("Worth reviewing", 1, true))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("with no defensive ready, the next section starts below both tables")
-- Pre-existing in 1.10.2 (found by the simulation's L6 fold count): the
-- two tables closed, and y moved past them, only when a defensive was
-- ready, so "Pull by pull" was drawn over the defensives.
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local realB = MM.BuildEncounterSummary
    MM.BuildEncounterSummary = function(...)
        local s = realB(...)
        if type(s) == "table" and s.lastPullDeaths then
            local d = s.lastPullDeaths[#s.lastPullDeaths]
            if d then
                d.tools = {}
                -- UPDATED (owner, Dec 22): "can't tell" rows are left out, so the
                -- six tools are on cooldown (none ready), as the test intends
                for i = 1, 6 do d.tools[i] = { name = "Tool " .. i, external = false } end
                d.recap = nil           -- a short left table, as on a live pull with no recap
                s.lastPullRecapAvailable, s.lastPullRecapCount = false, 0
            end
        end
        return s
    end
    P.draw("SURVIVAL")
    MM.BuildEncounterSummary = realB
    -- UPDATED the Deep dive cleanup (owner, Dec 26): the defensives are the
    -- right column of section 2; the next thing drawn is section 3. Each
    -- row is 44 px tall from its y (both read from the page's record).
    local dd = NS.UI.ddDrawn or {}
    local lowestDef = 0
    for _, r in ipairs(dd.defs or {}) do
        if tostring(r.name):find("^Tool %d$") and (44 - r.y) > lowestDef then lowestDef = 44 - r.y end
    end
    local s3 = (dd.sections or {})[3]
    check("the next section starts below the last defensive row", s3 and lowestDef > 44 and -s3.y >= lowestDef,
        s3 and ((-s3.y) .. " vs " .. lowestDef))
    -- (owner, Dec 22) every tool unreadable: one line says so, no rows
    MM.BuildEncounterSummary = function(...)
        local s = realB(...)
        if type(s) == "table" and s.lastPullDeaths then
            local d = s.lastPullDeaths[#s.lastPullDeaths]
            if d then
                d.tools = {}
                for i = 1, 3 do d.tools[i] = { name = "Tool " .. i, unknown = true, external = false } end
            end
        end
        return s
    end
    local txt2 = P.draw("SURVIVAL")
    MM.BuildEncounterSummary = realB
    check("every defensive unreadable: one line, no rows",
        txt2:find("Hindsight couldn't read your defensives for this death.", 1, true) ~= nil
        and not txt2:find("\nTool 1\n", 1, true))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("the damage meter's label sentence only when a row has a label")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local realSP = NS.SelectedPull
    local lp = realSP and realSP()
    if lp then
        local function with(labels)
            NS.SelectedPull = function()
                local c = {}
                for k, v in pairs(lp) do c[k] = v end
                c.dm = { takenSpells = { [1] = { name = "Alpha", amount = 5000, avoidable = labels },
                                         [2] = { name = "Beta", amount = 3000 } } }
                return c
            end
            local t = P.draw("SURVIVAL")
            NS.SelectedPull = realSP
            return t
        end
        local t0 = with(nil)
        check("no label: the note is one sentence", t0:find("From the game's damage meter.", 1, true) ~= nil
            and not t0:find("game's own labels", 1, true))
        local t1 = with(true)
        check("a label: the second sentence draws", t1:find("are the game's own labels", 1, true) ~= nil)
    else
        check("fixture: the demo has a selected pull", false)
    end
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("What hit you most: the fold's count is the rows it holds")
do
    -- [F2 1.10.3, in-game 2026-11-17] the fold read "· 10" and listed 8:
    -- the table stopped at 8. A fold loses no row (ruling 9.1), so it
    -- lists all of them.
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local realSP = NS.SelectedPull
    local lp = realSP and realSP()
    if lp then
        NS.SelectedPull = function()
            local c = {}
            for k, v in pairs(lp) do c[k] = v end
            local ts = {}
            for i = 1, 10 do ts[i] = { name = "Hit" .. i, amount = 1000 * (11 - i) } end
            c.dm = { takenSpells = ts }
            return c
        end
        local t = P.draw("SURVIVAL")
        NS.SelectedPull = realSP
        local n = 0
        for i = 1, 10 do if t:find("\nHit" .. i .. "\n", 1, true) then n = n + 1 end end
        check("10 abilities: the fold says 10 and lists 10", t:find("What hit you most, last pull", 1, true) ~= nil
            and n == 10, n)
    else
        check("fixture: the demo has a selected pull", false)
    end
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("the 'hasn't killed you' line: plain, one colour on both tabs")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local realB = MM.BuildEncounterSummary
    MM.BuildEncounterSummary = function(...)
        local s = realB(...)
        if type(s) == "table" then s.retired = { name = "Unworthy", pulls = 60 } end
        return s
    end
    local function line(tab)
        P.draw(tab)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and plain(w.__text):find("Unworthy hasn't killed you", 1, true) then
                return w.__text
            end
        end
    end
    local sv, ov = line("SURVIVAL"), line("OVERVIEW")
    MM.BuildEncounterSummary = realB
    -- UPDATED the Deep dive cleanup (owner, Dec 26): on Stay Alive it is the
    -- top line's last sentence, the line's one colour; "Deaths: what
    -- changed" left Coach Summary's Deep dive, so the Overview no longer says it
    local codes = 0
    for _ in (sv or ""):gmatch("|c%x%x%x%x%x%x%x%x") do codes = codes + 1 end
    check("on Survival, plain: one colour for the whole line", sv and codes == 1
        and plain(sv):find(" Unworthy hasn't killed you in 60 Mythic pulls.", 1, true) ~= nil, sv)
    check("the Overview no longer draws it", ov == nil, ov)
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ---- F7/F8: fit at the default scale (in-game 2026-11-17) ---------------
-- a shown FontString's text, measured (b_prelude), against its own row
local function fits(pat)
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text):find(pat, 1, true) then
            local r = w.__parent
            local h = w:GetStringHeight()
            local rh = r and r.__h or 0
            return h <= rh, string.format("text %.0f px in a %d px row: %s", h, rh, plain(w.__text))
        end
    end
    return false, "not drawn: " .. pat
end
print("F7: the cause list's notes stay inside their row (76607fd4)")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local realB = MM.BuildEncounterSummary
    MM.BuildEncounterSummary = function(...)
        local s = realB(...)
        if type(s) == "table" and s.clusters and s.clusters[1] then
            local c = s.clusters[1]
            c.n = math.max(2, c.n or 0)
            c.cause, c.spellName = "Eternal Nightfall (Hex Lord Malacrass)", "Eternal Nightfall"
            c.verdict, c.availN, c.checkedN = "TELEGRAPHED - TOOLS READY", 14, 14
        end
        if type(s) == "table" and s.lastPullDeaths and s.lastPullDeaths[#s.lastPullDeaths] then
            s.lastPullDeaths[#s.lastPullDeaths].tools = {
                { name = "Obsidian Scales", ready = true, external = false },
                { name = "Zephyr", remain = 99, external = true } }
        end
        return s
    end
    P.draw("SURVIVAL")
    MM.BuildEncounterSummary = realB
    -- RETIRED the Deep dive cleanup: the cause list's notes left with "What
    -- killed you most often". UPDATED: Zephyr's detail is its own line in
    -- section 2's defensives column; it must stay one line
    local det
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text):find("1:39 left", 1, true) then det = w end
    end
    check("F7: Zephyr's '1:39 left · raid cooldown' fits its line", det and plain(det.__text) == "1:39 left \194\183 raid cooldown"
        or (det and det:GetNumLines() == 1), det and plain(det.__text))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("F8: a cause with no icon lines up with the icon rows (a51f4cc6)")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local sel = NS.SelectedEncounter()
    local id = tostring(sel and sel.id)
    local function pull(ts, d)
        return { ts = ts, date = "2026-11-16 21:00", duration = 300, success = false, deaths = { d }, groupDeaths = {} }
    end
    local hist = { encounters = { [id .. "-16"] = { name = sel.name, pulls = {
        pull(100, { t = 50, causeID = 77, spellID = 77, spellName = "Venom Rupture" }),
        pull(200, { t = 60, spellName = "Melee" }),
        pull(300, { t = 70, causeID = 78, spellID = 78, spellName = "Volatile Venom" }) } } }, runs = {}, sessionLog = {} }
    local realH, realSP = MM.Hist, NS.SelectedPull
    local lp = realSP and realSP()
    MM.Hist = function() return hist end
    NS.SelectedPull = function() local c = {} for k, v in pairs(lp or {}) do c[k] = v end c.difficultyID = 16 return c end
    P.draw("SURVIVAL")
    -- the stub keeps only y; record every FontString's x, then draw again
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" then
            rawset(w, "SetPoint", function(self, a, rel, b, x, y)
                rawset(self, "__px", type(rel) == "table" and x or rel); self.__y = y or b; return self end)
        end
    end
    P.draw("SURVIVAL")
    -- UPDATED the Deep dive cleanup: the causes are section 1's rows, one
    -- column for what killed you; each name may also show elsewhere (the
    -- last hits), so every x a name is drawn at is kept
    local xs = {}
    for _, w in ipairs(S.widgets) do
        local t = w.__kind == "FontString" and w.__shown and plain(w.__text)
        if t == "Melee" or t == "Venom Rupture" or t == "Volatile Venom" then
            xs[t] = xs[t] or {}
            xs[t][rawget(w, "__px") or -1] = true
        end
    end
    local shared
    for x in pairs(xs["Melee"] or {}) do
        if (xs["Venom Rupture"] or {})[x] and (xs["Volatile Venom"] or {})[x] then shared = x end
    end
    check("Melee's name starts where the icon rows' names start", shared ~= nil, tostring(shared))
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then rawset(w, "SetPoint", nil) end end
    MM.Hist, NS.SelectedPull = realH, realSP
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("D3: the selected pull's difficulty, counted and named (judge section 13)")
do
    -- 3 Heroic kills and 5 Mythic wipes; the selected pull is Mythic.
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local sel = NS.SelectedEncounter()
    local id = tostring(sel and sel.id)
    local function pull(ts, ok, deaths)
        return { ts = ts, date = "2026-11-16 21:00", duration = 300, dur = 300,
                 success = ok, deaths = deaths or {}, groupDeaths = {} }
    end
    local function death(t)
        return { t = t, causeID = 77, spellName = "Venom Rupture", cause = "Venom Rupture (Zul'jan)" }
    end
    local H = { name = sel.name, pulls = { pull(100, true), pull(200, true), pull(300, true) } }
    local M = { name = sel.name, pulls = {} }
    for i = 1, 5 do M.pulls[i] = pull(1000 + i * 100, false, { death(60 + i) }) end
    local hist = { encounters = { [id .. "-15"] = H, [id .. "-16"] = M }, runs = {}, sessionLog = {} }
    local realH, realSP = MM.Hist, NS.SelectedPull
    local lp = realSP and realSP()
    MM.Hist = function() return hist end
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID = 16
        return c
    end
    local L = NS.SurvivalLead()
    -- UPDATED (screenshot fix 4, Dec 26): the lead is the counted deaths and says
    -- "before the pull was lost"; the counts are unchanged
    check("S1 counts the 5 Mythic pulls", L and L.text
        == "Venom Rupture has killed you 5 times before the pull was lost, in 5 Mythic pulls on this boss.", L and L.text)
    local txt = P.draw("SURVIVAL")
    -- UPDATED Dec 23 (owner): the three tiles are one sentence; the same
    -- counts, the pulls and their difficulty named in it
    -- UPDATED the Deep dive cleanup (owner, Dec 26): THIS ENCOUNTER is the
    -- top line; Pull by pull is Coach Summary's Every pull. The same counts.
    local top = ((NS.UI.ddDrawn or {}).top or {}).text or ""
    check("the top line: 5 deaths in 5 Mythic pulls", top:find("^5 deaths in 5 Mythic pulls") ~= nil, top)
    check("no tile left over", not txt:find("\nMythic pulls\n", 1, true))
    P.draw("OVERVIEW")
    local rows = #((NS.UI.ddDrawn or {}).pulls or {})
    P.draw("SURVIVAL")
    check("Every pull lists 5 rows", rows == 5, rows)
    -- REWRITTEN (owner, Dec 22): the line naming other difficulties is gone
    check("no 'Also 3 pulls on Heroic, not counted here.'",
        txt:find("not counted here", 1, true) == nil)
    check("the tab names the same pulls", top:find("in 5 Mythic pulls", 1, true) ~= nil, top)
    -- the difficulty unknown: every pull, said
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID = nil
        return c
    end
    local L2 = NS.SurvivalLead()
    -- UPDATED (screenshot fix 4, Dec 26): the lead is the counted deaths and says
    -- "before the pull was lost"; the counts are unchanged
    check("difficulty unknown: 8 pulls, all difficulties", L2 and L2.text
        == "Venom Rupture has killed you 5 times before the pull was lost, in 8 pulls on this boss, all difficulties.", L2 and L2.text)
    local t2 = P.draw("SURVIVAL")
    check("and no 'Also' line", not t2:find("not counted here", 1, true))
    -- [1.10.3 fix2, planner] a difficulty the client gives no name for
    -- (233 on the owner's Nymrissa pulls, in the simulation): never
    -- "difficulty 233". It can't be named, so it is counted as unknown:
    -- every pull, "all difficulties" (the ruling's own form).
    hist.encounters = { [id .. "-233"] = M, [id .. "-15"] = H }
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID = 233
        return c
    end
    local L3 = NS.SurvivalLead()
    -- UPDATED (screenshot fix 4, Dec 26): the lead is the counted deaths and says
    -- "before the pull was lost"; the counts are unchanged
    check("an unnamed difficulty: all difficulties, no 'difficulty 233'", L3 and L3.text
        == "Venom Rupture has killed you 5 times before the pull was lost, in 8 pulls on this boss, all difficulties.", L3 and L3.text)
    local t3 = P.draw("SURVIVAL")
    check("nothing on the tab says 'difficulty 233'", not t3:find("difficulty 233", 1, true))
    -- an unnamed OTHER difficulty: same, rather than an unnamed "Also" clause
    hist.encounters = { [id .. "-16"] = M, [id .. "-233"] = H }
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID = 16
        return c
    end
    local t4 = P.draw("SURVIVAL")
    check("an unnamed other difficulty: no 'difficulty 233' in the Also line", not t4:find("difficulty 233", 1, true))
    MM.Hist, NS.SelectedPull = realH, realSP
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- 14.12b (judge 2026-11-20): TREND. Screenshot 02 read "Last 20 pulls ·
-- the 20 before ... 20 deaths (1.00 each)": D3's difficulty missing, and
-- a per-pull rate repeating the count when the windows are equal.
print("14.12b: TREND names the difficulty, and drops the rate on equal windows")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local sel = NS.SelectedEncounter()
    local id = tostring(sel and sel.id)
    local M = { name = sel.name, pulls = {} }
    for i = 1, 40 do
        M.pulls[i] = { ts = 1000 + i * 100, date = "2026-11-18 21:00", duration = 300, dur = 300,
            success = false, groupDeaths = {},
            deaths = { { t = 60, causeID = 77, spellName = "Venom Rupture", cause = "Venom Rupture (Zul'jan)" } } }
    end
    local hist = { encounters = { [id .. "-16"] = M }, runs = {}, sessionLog = {} }
    local realH, realSP = MM.Hist, NS.SelectedPull
    local lp = realSP and realSP()
    MM.Hist = function() return hist end
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID = 16
        return c
    end
    local txt = "\n" .. P.draw("SURVIVAL") .. "\n"
    -- UPDATED Dec 23 (owner): one sentence, the difficulty and both
    -- counts in it
    -- UPDATED the Deep dive cleanup (owner, Dec 26): the trend is the top
    -- line's last sentence, in the brief's words ("11 deaths in your last
    -- 10 pulls, 10 in the 10 before."); the difficulty is named once, in
    -- its first sentence
    check("the TREND line reads '20 deaths in your last 20 pulls, 20 in the 20 before.', after the Mythic pulls",
        txt:find("^\n40 deaths in 40 Mythic pulls[^\n]* 20 deaths in your last 20 pulls, 20 in the 20 before%.\n") ~= nil
        or txt:find("\n40 deaths in 40 Mythic pulls[^\n]* 20 deaths in your last 20 pulls, 20 in the 20 before%.\n") ~= nil,
        txt:match("\n([^\n]*the 20 before[^\n]*)\n"))
    check("no 'each' on the tab", not txt:find("each)", 1, true))
    -- unequal windows: the rate, "a pull", two decimals
    local realB = MM.BuildEncounterSummary
    MM.BuildEncounterSummary = function(...)
        local sm = realB(...)
        if type(sm) == "table" and sm.delta then
            sm.delta.priorWindow = 8
            sm.delta.priorDeaths, sm.delta.prior = 2, 0.25
        end
        return sm
    end
    local t2 = "\n" .. P.draw("SURVIVAL") .. "\n"
    MM.BuildEncounterSummary = realB
    -- REWRITTEN (owner, Dec 22): one decimal at most, half up
    -- UPDATED Dec 23 (owner): one sentence; the same rates
    check("unequal windows: '20 deaths in your last 20 pulls (1.0 a pull), 2 in the 8 before (0.3 a pull).'",
        t2:find(" 20 deaths in your last 20 pulls (1.0 a pull), 2 in the 8 before (0.3 a pull).\n", 1, true) ~= nil,
        t2:match("\n([^\n]*a pull[^\n]*)\n"))
    MM.Hist, NS.SelectedPull = realH, realSP
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

T.FoldOpen = realFO
print("melee is split by attacker, in the lead and the table (approved Deep dive change)")
do
    -- Mythic Ula'tek said "43 by Blightscale Viper": every melee death was
    -- one cause, named for its most common attacker. Saved melee is
    -- spellName = the game's label, cause = "<label> (<attacker>)".
    local MM = NS.MM
    local LABEL = MM.MELEE_LABEL
    local function melee(t, who) return { t = t, spellName = LABEL, cause = LABEL .. " (" .. who .. ")" } end
    local list = { melee(60, "Blightscale Viper"), melee(10, "Blightscale Rawling"), melee(70, "Blightscale Viper"),
        melee(300, "Blightscale Rawling"), melee(200, "Blightscale Viper"), melee(400, "Gore Rattle") }
    local enc = { key = "9002-16", name = "Boss", difficultyName = "Mythic", pulls = {} }
    for i, d in ipairs(list) do
        enc.pulls[i] = { duration = 500, success = false, date = ("2026-12-0%d 20:00"):format(i),
            deaths = { d }, groupDeaths = {} }
    end
    local s = MM.BuildEncounterSummary(enc)
    local rows = {}
    for _, c in ipairs(s.clusters) do rows[#rows + 1] = tostring(c.cause) .. " " .. tostring(c.n) end
    check("the table: one row per attacker", table.concat(rows, ", ")
        == ("%s (Blightscale Viper) 3, %s (Blightscale Rawling) 2, %s (Gore Rattle) 1"):format(LABEL, LABEL, LABEL),
        table.concat(rows, ", "))
    check("two causes killed you twice or more", s.recurringCauses == 2, s.recurringCauses)
    local a = L(s, enc, { kind = "raid", name = "Boss" })
    -- UPDATED 10d (owner's screenshots): nobody "casts" melee, and Focus
    -- names the attacker, so the lead does too: "<attacker> melee hits have"
    check("the lead counts the top attacker's deaths only", a and a.text
        -- UPDATED (screenshot fix 4, Dec 26): "before the pull was lost"; the count is unchanged
        == "Blightscale Viper melee hits have killed you 3 times before the pull was lost, in 6 Mythic pulls on this boss.", a and a.text)
    check("and its times are that attacker's: 1:00 to 3:20, not 0:10 to 6:40", a and a.sub
        == "Earliest at 1:00, latest at 3:20.", a and a.sub)
    check("melee has no 'Cast by'", a and a.sub and not a.sub:find("Cast by", 1, true))
    local lo, hi = NS.SurvivalCauseTimes(s.clusters[2], enc)
    check("the second row's times are its own", lo == 10 and hi == 300, tostring(lo) .. "-" .. tostring(hi))
    -- with no attacker saved, melee stays one cause, as before
    local blind = { pulls = {} }
    for i = 1, 3 do
        blind.pulls[i] = { duration = 500, success = false, date = ("2026-12-0%d 20:00"):format(i),
            deaths = { { t = 50 + i, spellName = LABEL, cause = LABEL } }, groupDeaths = {} }
    end
    blind.key, blind.name = "9003-16", "Boss"
    local sb = MM.BuildEncounterSummary(blind)
    check("no attacker saved: one melee cause", #sb.clusters == 1 and sb.clusters[1].n == 3, #sb.clusters)
end

print("What Changed splits melee by attacker too (owner, after task 8)")
do
    local MM = NS.MM
    local LABEL = MM.MELEE_LABEL
    local function melee(who) return { t = 60, spellName = LABEL, cause = LABEL .. " (" .. who .. ")" } end
    local enc = { key = "9004-16", name = "Boss", pulls = {} }
    -- then: 4 Viper; now: 4 Rawling. One melee cause would read "no change".
    for i = 1, 8 do
        enc.pulls[i] = { duration = 300, success = false, date = ("2026-12-%02d 20:00"):format(i),
            deaths = { melee(i <= 4 and "Blightscale Viper" or "Blightscale Rawling") }, groupDeaths = {} }
    end
    local wc = MM.WhatChanged(enc, 4)
    local rows = {}
    for _, r in ipairs((wc and wc.rows) or {}) do rows[tostring(r.name)] = r end
    local v, r = rows[LABEL .. " (Blightscale Viper)"], rows[LABEL .. " (Blightscale Rawling)"]
    check("two rows, one per attacker", v ~= nil and r ~= nil and rows[LABEL] == nil)
    check("Viper 4 then, 0 now; Rawling 0 then, 4 now", v and r and v.was == 4 and v.now == 0
        and r.was == 0 and r.now == 4, v and (tostring(v.was) .. "/" .. tostring(v.now)))
end

print("a hit with no icon: the melee picture, and no dot (10d, the owner's screenshots)")
do
    local MELEE_ICON = "Interface\\Icons\\Ability_MeleeDamage"
    local LABEL = NS.MM.MELEE_LABEL
    local HI = NS.SurvivalHitIcon
    check("the helper is there", type(HI) == "function")
    check("a melee hit with no icon: the melee picture", HI(nil, LABEL) == MELEE_ICON
        and HI(nil, LABEL .. " (Blightscale Viper)") == MELEE_ICON and HI(nil, "Melee") == MELEE_ICON)
    check("an icon of its own is kept", HI(136197, LABEL) == 136197)
    check("a spell with no icon is not called melee", HI(nil, "Venom Rupture") == nil)
    -- drawn: Ula'tek's saved melee deaths, in Deep dive's cause table
    local KEY = "3492-16"
    local F = dofile("fixture_counted_deaths.lua")
    local pulls = dofile("fixture_pulls.lua")(F[KEY], NS.MM)
    local savedEnc = MythicMirrorCharDB.encounters[KEY]
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
    for _, e in ipairs(NS.Encounters()) do
        if tostring(e.id) == "3492" then print = quiet; NS.SetEncounter(e.id); print = P.realPrint end
    end
    check("Ula'tek is selected (fixture sanity)", tostring((NS.SelectedEncounter() or {}).id) == "3492")
    -- UPDATED the Deep dive cleanup (owner, Dec 26): the cause table left
    -- Deep dive; the icons are the last hits' (section 2), read from the
    -- page's record. Ula'tek's last counted death has no melee hit, so its
    -- hits get one, saved with no icon of its own.
    local realDH = NS.CoachDeathHits
    NS.CoachDeathHits = function(...)
        local hits = realDH(...) or {}
        local out = { { name = LABEL .. " (Blightscale Viper)", amt = 40000, hp = 300000, before = 1.5 } }
        for _, h in ipairs(hits) do out[#out + 1] = h end
        return out
    end
    P.draw("SURVIVAL")
    NS.CoachDeathHits = realDH
    local melee, withPic = 0, 0
    for _, h in ipairs((NS.UI.ddDrawn or {}).hits or {}) do
        if tostring(h.name):sub(1, #LABEL) == LABEL then
            melee = melee + 1
            if h.icon == MELEE_ICON then withPic = withPic + 1 end
        end
    end
    check("melee hits are drawn (fixture sanity)", melee >= 1, melee)
    check("each shows the melee picture", withPic == melee, withPic .. " of " .. melee)
    MythicMirrorCharDB.encounters[KEY] = savedEnc
end

P.done("harness_survivallead")
