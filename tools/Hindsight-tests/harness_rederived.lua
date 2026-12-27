-- harness_rederived.lua
--
-- RE-DERIVED PLAYER-EXPERIENCE FIXES (1.10.2). The player-experience
-- findings file was lost; these were found again by drawing Overview,
-- Build, Survival and Settings on the owner's own pulls and the demo
-- scenes, and reading them against the house rules. Each is small:
--   R1  the Overview's rate bar named no unit: "you 0.0 . top players 0.5
--       to 0.7" under a sentence counting USES - every number says what it
--       measures (rule 3): "a minute";
--   R2  a death cause said "Killed you 22 times." with no denominator: "in
--       124 pulls" (PX16's rule, on the finding);
--   R3  "N talents most top players take" read "21 of 25 agree" on the
--       Overview and "21 of 25 take it" on Build: evidence reads the way it
--       points, the same words on both screens;
--   R4  Settings said the reference "Drives Hindsight 1.8.0" while the gate
--       reads 1.9.0 for the same file (castLinks were never counted), and
--       any other value drew amber;
--   R5  "a phase problem" - a fault word; the line says where to look.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
NS.Print = function() end
local emit = print
local failed = 0
local function check(name, cond, got)
    if cond then emit("  ok    " .. name)
    else
        failed = failed + 1
        emit(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
local T = NS.T
local function plain(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function draw(tab)
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" then w.__text = "" end
    end
    NS.activeTab = tab
    pcall(NS.RefreshInner)
    local raw, txt = {}, {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            raw[#raw + 1] = w.__text
            txt[#txt + 1] = plain(w.__text)
        end
    end
    return "\n" .. table.concat(txt, "\n") .. "\n", raw
end
-- UPDATED the Deep dive cleanup (owner, Dec 26): no paragraphs on a Deep
-- dive page; a section's explanations are its "?" help (a tooltip, plain
-- text with no colour of its own). The help of every section, as drawn.
local function helpOf()
    local out = {}
    for _, s in ipairs(((NS.UI or {}).ddDrawn or {}).sections or {}) do
        for _, h in ipairs(s.help or {}) do out[#out + 1] = tostring(h) end
    end
    return out
end

print("R1: the Overview's rate bar names its unit")
do
    NS.DemoToggle("healer")
    local realP = NS.Priorities
    local rot = NS.RotationDiff() or {}
    local row
    for _, rr in ipairs(rot.ratesAll or {}) do
        if rr.p10 and rr.p90 and rr.id and rr.mine < rr.p10 then row = rr break end
    end
    check("fixture: a row below its range", row ~= nil)
    if row then
        local f = { area = "EXECUTION", kind = "observed", conf = "medium", id = "EXECUTION:rate:x",
            title = "Fixture", spellID = row.id, mine = row.mine, theirs = row.theirs,
            unit = "/ min", detail = "fixture", samples = 20, weight = 60 }
        NS.Priorities = function()
            local list = {}
            for _, x in ipairs(realP() or {}) do
                if x.area ~= "EXECUTION" then list[#list + 1] = x end
            end
            list[#list + 1] = f
            return list
        end
        local txt = draw("OVERVIEW")
        local bars = {}
        for line in txt:gmatch("[^\n]+") do
            if line:find("top players %d") then bars[#bars + 1] = line end
        end
        -- UPDATED task 12b part 3 (owner, Dec 22): a healer can now get the
        -- casting fix, whose proof counts whole casts over the time compared
        -- ("You cast it 27 times; top players 38 or more", owner after task
        -- 7). That figure carries its unit too: "times" over the fight.
        local function hasUnit(b) return b:find("a minute", 1, true) or b:find("times; top players %d") end
        local unitless = 0
        for _, b in ipairs(bars) do if not hasUnit(b) then unitless = unitless + 1 end end
        -- UPDATED 1.10.3 (ruling 009, B5): the evidence and fix cards are
        -- retired and the Overview draws no bar of its own; it quotes
        -- Execution's lead, whose E1 sentence says "times a minute". Same
        -- intent: no top-players figure on the Overview without its unit.
        local el = NS.TAB_LEAD and NS.TAB_LEAD.EXECUTION()
        check("every you-against-top-players bar says 'a minute' (evidence card)",
            unitless == 0 and (not el or el.template ~= "E1" or el.text:find("times a minute", 1, true) ~= nil),
            table.concat(bars, " || "))
        -- and on the fix card, where the finding leads
        NS.Priorities = function() return { f } end
        txt = draw("OVERVIEW")
        bars, unitless = {}, 0
        for line in txt:gmatch("[^\n]+") do
            if line:find("top players %d") then bars[#bars + 1] = line end
        end
        for _, b in ipairs(bars) do if not hasUnit(b) then unitless = unitless + 1 end end
        check("and on the fix card", unitless == 0, table.concat(bars, " || "))
        NS.Priorities = realP
    end
    NS.DemoToggle("off")
end

print("R2, R3: a cause names its pulls; a talent group reads 'take'")
do
    NS.DemoToggle("healer")
    local sv, grp
    for _, f in ipairs(NS.Priorities() or {}) do
        if f.area == "SURVIVAL" and not sv then sv = f end
        if f.id == "BUILD:take-group" then grp = f end
    end
    -- UPDATED 1.10.3 (judge section 13, D3): the pulls name the difficulty
    -- they count ("in 3 Mythic pulls."), or say "all difficulties".
    check("a death cause says out of how many pulls",
        sv and (sv.detail:find("^Killed you %d+ times? in %d+ %a[%a ]* pulls?%.$") ~= nil
            or sv.detail:find("^Killed you %d+ times? in %d+ pulls?, all difficulties%.$") ~= nil), sv and sv.detail)
    -- UPDATED 1.10.3 (ruling 009, fix 1): "20 of 25 take each one" printed
    -- the least-taken count as everyone's. The group's one figure is now
    -- a floor in its own words; the intent ("take", never "agree") stands.
    check("a talent group's evidence says they take them, not 'agree'",
        grp and grp.evidence and grp.evidence:find("^at least %d+ of %d+ players take each$") ~= nil
        and not grp.evidence:find("agree", 1, true), grp and tostring(grp.evidence))
    NS.DemoToggle("off")
end

print("R4: Settings says what this reference drives, without a false alarm")
do
    local h = NS.DataHealth and NS.DataHealth()
    check("the shipped reference drives 1.9.0, as the gate reads it",
        h and h.drives == "1.9.0", h and h.drives)
    -- UPDATED 1.10.3 (judge section 13, D4): "Drives" moved off Settings to
    -- /hind debug, unchanged. The fact is printed there, and the tab no
    -- longer draws it (so it cannot draw it in the warning colour).
    local txt, raw = draw("SETTINGS")
    -- UPDATED task 10c: the one Settings screen's foot opens with the
    -- addon's own version ("Hindsight 0.9.8"), so the row is looked for by
    -- what it said: the version the reference drives
    local row
    for _, r in ipairs(raw) do
        local t = plain(r)
        if t:find("Drives", 1, true) or t:find("Hindsight " .. tostring(h and h.drives), 1, true) then row = r end
    end
    check("the row is not on Settings any more", h and h.drives ~= h.version and row == nil, row)
    local lines = {}
    local realPrint, realNP = print, NS.Print
    print = function(...) local x = {} for i = 1, select("#", ...) do x[#x + 1] = tostring((select(i, ...))) end lines[#lines + 1] = table.concat(x, " ") end
    NS.Print = function(m) lines[#lines + 1] = tostring(m) end
    pcall(SlashCmdList.HINDSIGHT, "debug")
    print, NS.Print = realPrint, realNP
    local out = plain(table.concat(lines, "\n"))
    check("/hind debug says what it drives", out:find("Drives: Hindsight 1.9.0", 1, true) ~= nil)
end

print("R6: Build names its talent population when it is not the header's")
-- The header reads "vs 25 Shado-Pan players" (the hero tree's cast
-- population) while Build counted "43 of 43": talents are counted across
-- every top player, both trees. Unsaid, the two numbers contradict.
for _, scene in ipairs({ "tank", "dps" }) do
    NS.DemoToggle(scene)
    local d = NS.BuildDiff()
    local tree = d and d.hero and tonumber(d.hero.samples)
    local txt = draw("BUILD")
    if d and tree and d.samples > tree then
        check(scene .. ": Build says talents are counted across all " .. d.samples,
            table.concat(helpOf(), "\n"):find("across all " .. d.samples .. " top players", 1, true) ~= nil)
    else
        check(scene .. ": fixture has a wider talent population", false,
            d and (tostring(d.samples) .. " vs " .. tostring(tree)))
    end
    check(scene .. ": the demo tree note does not point 'below'",
        not txt:find("Every comparison below is complete", 1, true))
    NS.DemoToggle("off")
end

print("R5: no fault word in the phase line")
do
    local fh = io.open("Hindsight/UI_Survival.lua")
    local s = fh:read("*a"); fh:close()
    check("'phase problem' is gone", not s:find("are a phase\"%s*%.%.%s*\" problem") and not s:find("phase problem", 1, true))
end

print("J2: TONIGHT's Last pull row carries no cast count")
-- "Last pull · 3:39 · 296 casts" counted every SUCCEEDED event the client
-- saw (procs and items included): 296 against 129 presses on the owner's
-- Twin Fangs pull, and compared with nothing (rule 3). The Execution tab
-- carries casts a minute against the reference; the row keeps the length.
-- UPDATED the Deep dive cleanup (owner, Dec 26): TONIGHT left Coach
-- Summary's Deep dive; each pull's length is its row in "Every pull,
-- newest first". The newest row prints the selected pull's length and no
-- cast count.
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    NS.DemoToggle(scene)
    local lp = NS.SelectedPull and NS.SelectedPull()
    local txt = draw("OVERVIEW")
    local newest = ((NS.UI.ddDrawn or {}).pulls or {})[1]
    local after = newest and newest.len
    if newest and txt:find("\nPull " .. newest.pull .. "\n" .. tostring(after) .. "\n", 1, true) == nil then after = nil end
    local want = lp and string.format("%d:%02d", math.floor((lp.duration or 0) / 60),
        math.floor((lp.duration or 0) % 60))
    check(scene .. ": the fixture has a pull with events", lp and (lp.events or 0) > 0)
    check(scene .. ": the Last pull row prints its length only", after ~= nil and after == want, after)
    check(scene .. ": no cast count on it", after and not after:find("cast", 1, true), after)
    NS.DemoToggle("off")
end

print("tree legend: the node percentages say what they are (judge 1.10.2 item 5)")
-- The owner's Build screenshot shows "60%", "76%" on nodes under a legend
-- that explains the rings and not the numbers. The legend names the
-- population the share is taken over - its own n, and the hero tree's
-- own players where hero nodes are counted over them (UI.NodePct).
do
    local realTM, realBD = NS.TreeMap, NS.BuildDiff
    local nodes = {}
    for k = 1, 6 do
        nodes[#nodes + 1] = { id = 6100 + k, x = (k - 1) * 600, y = 0, active = (k <= 2),
            isHero = false, isTalent = true, icon = 134400, name = "N" .. k,
            spellID = 6200 + k, passive = false, edges = {} }
    end
    NS.TreeMap = function() return { byName = {}, trees = { { nodes = nodes, minX = 0,
        maxX = 3000, minY = 0, maxY = 600 } } } end
    -- UPDATED (owner, Dec 27): the tree is a fold, closed by default, its
    -- line a short legend; opened, its full legend (with "Number:") as before
    NS.T.SetFold("dd.build.tree", true)
    local legendOf = function(txt)
        for line in txt:gmatch("[^\n]+") do
            -- UPDATED 10d (owner's screenshots): "Blue ring: ..." in plain words
            if line:find("Blue ring:", 1, true) and line:find("Number:", 1, true) then return line end
        end
    end
    -- one undivided population
    NS.BuildDiff = function()
        local d = realBD() or {}
        local c = {}
        for k2, v in pairs(d) do c[k2] = v end
        c.samples, c.heroShare, c.hero = 25, nil, nil
        return c
    end
    local leg = legendOf(draw("BUILD"))
    check("the tree and its legend are drawn", leg ~= nil)
    check("the legend says what % is, over the population's own n",
        -- UPDATED 1.10.4 (judge 14.11): counts, "x/{N} = how many of the {N} ..."
        -- UPDATED 10d: "Numbers: how many of the {N} top players take it"
        -- UPDATED the Deep dive cleanup: the drawing's words, "Number: how many of 25 take it"
        leg and leg:find("Number: how many of 25 take it", 1, true) ~= nil, leg)
    -- hero nodes counted over the hero tree's own players
    NS.BuildDiff = function()
        local d = realBD() or {}
        local c = {}
        for k2, v in pairs(d) do c[k2] = v end
        c.samples = 43
        c.heroShare = { name = "Shado-Pan", pct = 58, samples = 25 }
        return c
    end
    leg = legendOf(draw("BUILD"))
    check("with a hero split it names both populations",
        leg and leg:find("Number: how many of 43 take it", 1, true) ~= nil   -- UPDATED 1.10.4 (14.11), 10d, the Deep dive cleanup
        and leg:find("hero talents", 1, true) ~= nil and leg:find("25 who play Shado-Pan", 1, true) ~= nil, leg)
    NS.TreeMap, NS.BuildDiff = realTM, realBD
end

print("REFERENCE BUILD provenance as a count, not '97% match' (judge 1.10.2 item 9)")
-- "97% match with the build they logged." in green read as a grade of the
-- player's build; it measures the import string against the top player's
-- log. Said as a count, muted, no percentage, no success colour.
do
    local realBD = NS.BuildDiff
    local d0 = realBD() or {}
    check("fixture: the stub's reference build has a match figure",
        d0.loadout ~= nil and d0.loadoutMatch ~= nil, d0.loadoutMatch)
    local success = T.hex(T.success, ""):match("^|c(%x+)"):lower()
    -- UPDATED the Deep dive cleanup: the line is section 3's "?" help, a
    -- tooltip in plain text: no colour of its own, so never the success colour
    local function provenance()
        for _, r in ipairs(helpOf()) do
            local p = plain(r)
            if p:find("match", 1, true) and (p:find("log", 1, true) or p:find("%%")) then return r, p end
        end
    end
    draw("BUILD")
    local r, p = provenance()
    check("the line is a count of talents in the string",
        p and p:find("^%d+ of %d+ talents in this string match the talents their log recorded%.$") ~= nil, p)
    check("with the Core's own numbers", p and d0.loadoutHave and d0.loadoutTotal
        and p:find(d0.loadoutHave .. " of " .. d0.loadoutTotal, 1, true) == 1, p)
    check("no percentage", p and not p:find("%", 1, true), p)
    check("not in the success colour", r and not r:lower():find(success, 1, true), r)
    check("plain, in the help: no colour code at all", r and not r:find("|c", 1, true), r)
    -- the stale case: the same count, and why
    NS.BuildDiff = function()
        local d = realBD() or {}
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        c.loadoutStale, c.loadoutMatch, c.loadoutHave, c.loadoutTotal = true, 60, 18, 30
        return c
    end
    draw("BUILD")
    r, p = provenance()
    check("stale: the same count, and that they have likely respecced",
        p and p:find("^18 of 30 talents in this string match the talents their log recorded") ~= nil
        and p:find("they have likely respecced since", 1, true) ~= nil, p)
    check("stale: no percentage, no success colour", p and not p:find("%", 1, true)
        and not r:lower():find(success, 1, true), p)
    NS.BuildDiff = realBD
    local fh = io.open("Hindsight/UI_Build.lua")
    local src = fh:read("*a"); fh:close()
    check("no '%% match' left in UI_Build.lua", not src:find("%%%% match"))
end

emit(failed == 0 and "harness_rederived: all passed"
    or ("harness_rederived: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
