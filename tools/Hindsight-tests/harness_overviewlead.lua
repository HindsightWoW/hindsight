-- harness_overviewlead.lua
--
-- REWRITTEN 1.10.3 (ruling 009, B5; Builder B). The 1.10.2 file checked
-- the strip's "N to review" against the tabs' WHAT TO CHANGE rows; the
-- ruling retires "N to review", "nothing to review" and "in line", and the
-- WHAT TO LOOK AT FIRST card. Its intents stand and are checked here on
-- the new screen:
--   * WHAT MAY LEAD: the lead is one tab's lead sentence, byte for byte,
--     from the area of the first finding NS.CanLead allows, in
--     NS.Priorities' order; a low-confidence "B after A" never chooses it;
--   * WHAT THE OVERVIEW COUNTS EQUALS THE TAB: each area line is that
--     tab's own source (NS.Areas), and Execution's counts equal A's
--     NS.ExecutionSummary, the one source of the tab's group headers;
--   * the owner's pull: as saved (died 6:53 of 7:15) the counts equal the
--     tab's; re-cut to a death at 1:45 of 8:41 (pull 100's shape) the line
--     reads "Not compared on this pull", "You were alive for 1:45, ...";
--   * the retired words are gone: "to review", "in line", "Cast X more",
--     "PATTERN RESOLVED", "no longer", "fighting".
--
-- UPDATED task 10c (owner, Dec 20): ONE COACH. Deep dive's Overview opens
-- with the coach's own fix card (content.deepCoach), the very title Focus
-- shows, not NS.OverviewLead's sentence; it is recorded for /hind debug
-- as NS.leads.OVERVIEW ("coach" and its rung). "The three areas" became
-- "BY AREA": a row a tab, each its tab's own line (NS.Areas) and sample.
-- The retired words are checked on everything but the coach's card, whose
-- words are NS.Coach's, the same in both views.
--
-- UPDATED (Deep dive cleanup, Dec 26): Deep dive's Coach Summary is now
-- the brief's two sections: "Are you getting further each pull?" and
-- "Every pull, newest first". The FOR NEXT PULL card, BY AREA, DEATHS:
-- WHAT CHANGED, TONIGHT's Prog row and the pull timeline left it. The
-- checks on what they drew are retired here, each with its reason; the
-- checks on the sources (NS.Areas, NS.ExecutionSummary, NS.SurvivalLead,
-- the coach's first item in Focus) stay, and the page is checked for what
-- replaced them: the session line under the bars, and Every pull's rows.

local P = dofile("b_prelude.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain
if NS.Frame then NS.Frame:Show() end
local quiet = function() end

local function overviewLead()
    for _, w in ipairs(S.widgets) do
        if w.hsTag == "leadcard" and w.__shown and w.area == "OVERVIEW" then return w end
    end
end
local function leadCards()
    local n = 0
    for _, w in ipairs(S.widgets) do if w.hsTag == "leadcard" and w.__shown then n = n + 1 end end
    return n
end
local function firstLeadable(pri)
    for _, f in ipairs(pri or {}) do
        if NS.TAB_LEAD and NS.TAB_LEAD[f.area] and (not NS.CanLead or NS.CanLead(f)) then
            local L = NS.TAB_LEAD[f.area]()
            if L and L.text then return f, L end
        end
    end
end
-- Focus's fix card title, then Deep dive's card and the tab's text
local function focusTitle()
    HindsightCharDB.view = "focus"
    P.draw("OVERVIEW")
    local c = NS.UI.coachParts and NS.UI.coachParts.card
    HindsightCharDB.view = "deep"
    if not (c and c.__shown) then return nil end
    return plain(c.title.__text or ""), c.label.__text       -- the title, and the label as drawn
end
local function deepCard()
    local c = NS.UI.content.deepCoach
    return (c and c.__shown) and c or nil
end
-- the screen's text without the coach card's own strings
local function withoutCard(card)
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and (w.__text or "") ~= "" then
            local p, mine = w.__parent, false
            while p do if p == card then mine = true break end p = p.__parent end
            if not mine then t[#t + 1] = plain(w.__text) end
        end
    end
    return "\n" .. table.concat(t, "\n") .. "\n"
end
local OPEN = { SURVIVAL = "Open Stay Alive", EXECUTION = "Open Casting", BUILD = "Open Talents" }
local RETIRED = { "to review", "in line", "IN LINE", "PATTERN RESOLVED", "no longer", "% fighting",
                  "take each one", "WHAT TO LOOK AT FIRST", "see why", "STATE UNKNOWN" }

print("Deep dive opens with the coach's card, Focus's title, on every demo role")
for _, role in ipairs({ "healer", "tank", "dps" }) do
    print = quiet; NS.DemoToggle(role); print = P.realPrint
    local ft, flabel = focusTitle()
    local txt = P.draw("OVERVIEW")
    local card = deepCard()
    local head = (NS.Coach() or {})[1]
    local dd = NS.UI.ddDrawn or { sections = {} }
    check(role .. ": no coach card and no lead card on Deep dive", card == nil and leadCards() == 0
        and overviewLead() == nil, leadCards())
    check(role .. ": Focus's card title is the coach's, word for word", head and ft and ft == plain(head.title),
        tostring(ft))
    check(role .. ": the first thing on the page is section 1's question", dd.tab == "OVERVIEW" and dd.sections[1]
        and dd.sections[1].question == NS.UI.DD_Q.further and dd.sections[2]
        and dd.sections[2].question == NS.UI.DD_Q.pulls)
    if false then check("", (function()
        if not card then return false end
        local bottom = card.__y - card.__h
        for _, r in ipairs(NS.UI.content.areaRows or {}) do if r.__shown and r.__y > bottom then return false end end
        for _, w in ipairs(S.widgets) do
            if w.hsTag and w.__shown and w.__parent == NS.UI.content and w.__y and w.__y > card.__y then return false end
        end
        return true end)()) end
    -- UPDATED task 10c: the coach's label, in the coach's accent, as Focus's:
    -- amber (T.gold) is the fix, green fixed or on track, grey otherwise
    -- (LOOK.md). Gold no longer means only "outside top players' range".
    -- UPDATED task 12b (owner, Dec 22): Focus's label reads "YOUR #1 FIX FOR
    -- NEXT PULL"; Deep dive's is the same after "YOUR #1 FIX ", same colour
    local acc = head and NS.UI.CoachAccent(head)
    local dl, fl = card and plain(card.label.__text) or "", flabel and plain(flabel) or ""
    check(role .. ": Focus's label is the coach's, in the coach's accent", acc and flabel
        and P.hasCode(flabel, acc) and fl ~= "", tostring(flabel))
    -- BY AREA: a row a tab, each its tab's own line and sample, in order
    local areas = NS.Areas() or {}
    local NAME = { BUILD = "Talents", EXECUTION = "Casting", SURVIVAL = "Deaths" }
    local shown, want, order = 0, 0, {}
    for _, k in ipairs({ "build", "execution", "survival" }) do if areas[k] then want = want + 1 end end
    for _, r in ipairs(NS.UI.content.areaRows or {}) do
        local a = r.__shown and r.hindsightArea
        local src = a and areas[a.tab:lower()]
        if src then
            order[#order + 1] = a.tab
            local line, sub = plain(r.line.__text or ""), plain(r.sub.__text or "")
            local wantSub = NAME[a.tab] .. ((src.sub and src.sub ~= "") and ("  \194\183  " .. src.sub) or "")
            if a.line == src.line and line == tostring(src.line or "") and sub == wantSub then shown = shown + 1 end
        end
    end
    -- RETIRED: BY AREA left the page; NS.Areas still answers every tab
    check(role .. ": no BY AREA on Deep dive, NS.Areas still has the three tabs", want == 3 and #order == 0
        and not txt:find("\nBY AREA\n", 1, true), shown .. ": " .. table.concat(order, " "))
    local ex = (NS.ExecutionSummary and NS.ExecutionSummary()) or {}
    local el = areas.execution and areas.execution.line or ""
    if ex.state == "compared" and ((ex.below or 0) + (ex.above or 0)) > 0 then
        check(role .. ": Execution's line is the summary's counts",
            el == string.format("%d below top players' range, %d above", ex.below, ex.above), el)
    elseif ex.state == "compared" then
        check(role .. ": Execution's line says all compared are inside", el:find("^All %d+ compared abilities inside top players' range$") ~= nil, el)
    else
        check(role .. ": Execution's line says not compared", el == "Not compared on this pull"
            or ex.state == "noPull", el)
    end
    local rest = withoutCard(card)
    local hits = {}
    for _, w in ipairs(RETIRED) do if rest:find(w, 1, true) then hits[#hits + 1] = w end end
    if rest:find("Cast .- more") then hits[#hits + 1] = "Cast X more" end
    check(role .. ": no retired word", #hits == 0, table.concat(hits, ", "))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("a low-confidence 'B after A' never chooses the lead")
do
    print = quiet; NS.DemoToggle("healer"); print = P.realPrint
    local realP = NS.Priorities
    local follow = { area = "EXECUTION", kind = "correlated", conf = "low", id = "EXECUTION:follow:x",
        title = "Echo after Naturalize", detail = "x", weight = 200 }
    local rest = realP() or {}
    NS.Priorities = function()
        local l = { follow }
        for _, x in ipairs(rest) do l[#l + 1] = x end
        return l
    end
    local ft = focusTitle()
    local txt = P.draw("OVERVIEW")
    local card = deepCard()
    NS.Priorities = realP
    local head = (NS.Coach() or {})[1]
    check("the lead skips it: Focus's card is the coach's, and Deep dive names it nowhere", card == nil and ft
        and head and ft == plain(head.title) and not txt:find("Naturalize", 1, true), tostring(ft))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("the deaths panel says only less or more often; the session says of what")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local realW, realSP = MM.WhatChanged, MM.SessionPace
    MM.WhatChanged = function()
        return { window = 5, rows = {
            { name = "Malevolent Resonance", was = 2, now = 0, state = "resolved" },
            { name = "Eternal Nightfall", was = 1, now = 0, state = "improved" },
            { name = "Noxious Ground", was = 0, now = 1, state = "worse" } } }
    end
    MM.SessionPace = function() return { pulls = 15, avgDown = 136, combatPct = 70 } end
    local txt = P.draw("OVERVIEW")
    MM.WhatChanged, MM.SessionPace = realW, realSP
    -- [A 1.10.4] 14.13: the counts are facts and stay; the words go. A
    -- cause that stopped reads "2 » 0", one that rose "0 » 1", and no row
    -- says "less often" or "more often" (B5 does not stand as worded)
    -- REWRITTEN (owner, Dec 22): the counts in words, "0 before, 1 now"
    -- RETIRED (Deep dive cleanup): DEATHS: WHAT CHANGED left the page; its
    -- counts are drawn nowhere, and no frequency word is either
    check("DEATHS: WHAT CHANGED is not drawn", not txt:find("before, 0 now", 1, true)
        and not txt:find("WHAT CHANGED", 1, true) and not txt:find("less often", 1, true)
        and not txt:find("more often", 1, true))
    check("never resolved, never no longer", not txt:find("RESOLVED", 1, true) and not txt:find("no longer", 1, true))
    -- UPDATED: the session is one line under the bars, the brief's words
    check("'15 pulls · 70% in combat · 2:16 between pulls'",
        txt:find("15 pulls  \194\183  70% in combat  \194\183  2:16 between pulls", 1, true) ~= nil
        and not txt:find("tonight's session", 1, true))
    check("no bare 'fighting'", not txt:find("fighting", 1, true))
    -- [F7 1.10.3, in-game 398cbf7f] the panel was stretched to the right
    -- column's bottom, far taller than its caption and three rows.
    local capY
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text):find("pulls before, then your last", 1, true) then   -- 14.13 caption
            capY = w.__parent and w.__parent.__y
        end
    end
    local ph
    for _, pn in ipairs((NS.UI.content and NS.UI.content.panels) or {}) do
        if capY and pn.bg.__shown and pn.bg.__y == capY + 8 and pn.bg.__h then
            ph = math.max(ph or 0, pn.bg.__h)   -- every panel drawn there, the tallest
        end
    end
    -- UPDATED task 10c: rows step 28 px and the panel pads 14 (Deep dive took
    -- the look)
    check("F7: no DEATHS: WHAT CHANGED panel (retired with it)", ph == nil and capY == nil, ph)
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("D3: the Survival area counts the selected pull's difficulty (judge section 13)")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local sel = NS.SelectedEncounter()
    local id = tostring(sel and sel.id)
    local function pull(ts, ok, deaths)
        return { ts = ts, date = "2026-11-16 21:00", duration = 300, dur = 300,
                 success = ok, deaths = deaths or {}, groupDeaths = {} }
    end
    local H = { name = sel.name, pulls = { pull(100, true), pull(200, true), pull(300, true) } }
    local M = { name = sel.name, pulls = {} }
    for i = 1, 5 do
        M.pulls[i] = pull(1000 + i * 100, false,
            { { t = 60 + i, causeID = 77, spellName = "Venom Rupture", cause = "Venom Rupture (Zul'jan)" } })
    end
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
    local txt = P.draw("OVERVIEW")
    local sa = (NS.Areas().survival or {}).line
    -- UPDATED (Deep dive cleanup): the area line is NS.Areas', no longer
    -- drawn on Deep dive; TONIGHT's Prog row is retired. The page counts
    -- the 5 Mythic pulls in Every pull, newest first
    check("the area line: '5 deaths in 5 Mythic pulls on this boss'",
        sa == "5 deaths in 5 Mythic pulls on this boss", sa)
    local ev = (NS.UI.ddDrawn or {}).pulls or {}
    check("Every pull lists the 5 Mythic pulls, newest first", #ev == 5 and ev[1].pull == 5 and ev[5].pull == 1,
        #ev)
    local L = NS.SurvivalLead()
    -- UPDATED (screenshot fix 4, Dec 26): the lead is the counted deaths and
    -- says "before the pull was lost"; still 5 Mythic pulls
    check("Survival's lead, as the Overview may borrow it, says 5 Mythic pulls", L and L.text
        == "Venom Rupture has killed you 5 times before the pull was lost, in 5 Mythic pulls on this boss.", L and L.text)
    MM.Hist, NS.SelectedPull = realH, realSP
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("F5: the timeline's three keys are the colours of their own lanes (398cbf7f)")
do
    -- [F5 1.10.3, in-game 2026-11-17] YOUR CASTS, BOSS ABILITIES and DEATHS
    -- were the same violet square, so the keys no longer told the lanes
    -- apart. Each key's swatch is its lane's mark colour; gold stays for
    -- "outside the range".
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    P.draw("OVERVIEW")
    -- UPDATED task 10c: the keys are named in sentence case
    local LANE = { ["Your casts"] = T.you, ["Boss abilities"] = T.text2, ["Deaths"] = T.danger }
    local seen, okAll, cols = 0, true, {}
    for _, cb in ipairs((NS.UI and NS.UI.content and NS.UI.content.tlBoxes) or {}) do
        local lbl = cb.__shown and plain(cb.txt.__text)
        if lbl and LANE[lbl] then
            seen = seen + 1
            local c = cb.mark.__rgba
            if not (c and P.same(c, LANE[lbl])) then okAll = false end
            if c and P.same(c, T.gold) then okAll = false end
            cols[#cols + 1] = lbl .. "=" .. (c and string.format("%.2f,%.2f,%.2f", c[1], c[2], c[3]) or "?")
        end
    end
    -- RETIRED (Deep dive cleanup): the pull timeline left Coach Summary;
    -- none of its keys is drawn
    check("no timeline keys on Deep dive's Coach Summary", seen == 0, table.concat(cols, " "))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("F6: a past session is not 'tonight'")
do
    -- [F6 1.10.3, in-game 2026-11-17] TONIGHT showed 11-16's 21 pulls on
    -- 11-17. A session that isn't today names its date; today's is TONIGHT.
    -- Through the real SessionPace, on a session log of yesterday's pulls.
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local realH = MM.Hist
    local base = realH()
    local function withLog(t0)
        local log = {}
        for i = 1, 3 do
            local ts = t0 + (i - 1) * 600
            log[i] = { ts = ts, endTs = ts + 300, dur = 300, name = "x", success = false, myDeaths = 1 }
        end
        MM.Hist = function()
            local h = {}
            for k, v in pairs(base) do h[k] = v end
            h.sessionLog = log
            return h
        end
    end
    -- UPDATED Dec 25 (owner): a past session in the last week is named
    -- by its day, "SESSION · THURSDAY"; over a week ago, its date
    local y0 = os.time() - 86400 - 7200
    withLog(y0)
    -- UPDATED (Deep dive cleanup): the TONIGHT / SESSION panel left the
    -- page; the session is one line under the bars, "3 pulls · ...", and it
    -- never calls a past session tonight
    local txt = P.draw("OVERVIEW")
    check("yesterday's session: no TONIGHT, no 'tonight'", not txt:find("TONIGHT", 1, true)
        and not txt:lower():find("tonight", 1, true), txt:match("\n(%d+ pulls?  [^\n]*)\n"))
    check("and its line counts its 3 pulls", txt:find("\n3 pulls  \194\183  ", 1, true) ~= nil,
        txt:match("\n(%d+ pulls?  [^\n]*)\n"))
    local w0 = os.time() - 9 * 86400
    withLog(w0)
    txt = P.draw("OVERVIEW")
    check("over a week ago: no 'tonight' either", not txt:lower():find("tonight", 1, true))
    withLog(os.time() - 1500)
    txt = P.draw("OVERVIEW")
    check("today's session: its line, 3 pulls", txt:find("\n3 pulls  \194\183  ", 1, true) ~= nil)
    MM.Hist = realH
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ---- the owner's Coiled Altar pull ------------------------------------
-- sv.lua in the work folder, or the owner's uploaded SavedVariables.
local SV
-- [1.10.3, planner fix] The owner's file exists only where it was staged
-- (the build workspace), never in the tools zip. On another machine this
-- section says it did not run, instead of failing: set HINDSIGHT_SV to a
-- character Hindsight.lua that still holds the 6:53 Coiled Altar pull to
-- run it there. It ran on the release build (council3, 2026-11-17).
for _, p in ipairs({ os.getenv("HINDSIGHT_SV") or "", "sv.lua",
                     "/mnt/user-data/uploads/Psychostep--SavedVariables/Hindsight.lua" }) do
    local fh = p ~= "" and io.open(p); if fh then fh:close(); SV = p; break end
end
print("the owner's pull, as saved and re-cut")
if not SV then
    print("  skip  the owner's SavedVariables are not on this machine: this section did not run (set HINDSIGHT_SV)")
end
if SV then
    S.M.set("UnitClass", function() return "Evoker", "EVOKER", 13 end)
    S.M.set("GetSpecialization", function() return 2 end)
    S.M.set("GetSpecializationInfo", function() return 1468, "Preservation" end)
    S.M.set("UnitLevel", function() return 0 end)
    local env = setmetatable({}, { __index = _G })
    if type(rawget(_G, "setfenv")) == "function" then setfenv(assert(loadfile(SV)), env)()
    else
        local fh = io.open(SV); local src = fh:read("*a"); fh:close()
        assert(load(src, "=sv", "t", env))()
    end
    HindsightCharDB = env.HindsightCharDB; MythicMirrorCharDB = env.MythicMirrorCharDB
    HindsightCharDB.view = "deep"   -- Deep dive: see the top
    print = quiet
    S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
    print = P.realPrint
    HindsightDB.encounter = "3429"
    local p = NS.SelectedPull and NS.SelectedPull()
    check("fixture: the Coiled Altar pull is selected", p ~= nil and (NS.SelectedEncounter() or {}).name == "The Coiled Altar")
    if p then
        if NS.InvalidateDiff then NS.InvalidateDiff("test") end
        local txt = P.draw("OVERVIEW")
        local ex = NS.ExecutionSummary()
        local ea = (NS.Areas().execution or {})
        check("as saved: the Execution line carries the summary's counts",
            ex.state == "compared" and ea.line == string.format("%d below top players' range, %d above", ex.below, ex.above)
            , ea.line)
        -- UPDATED (Deep dive cleanup): the Casting page's counts are its
        -- answer (below) and the above fold
        P.draw("EXECUTION")
        local ddE = NS.UI.ddDrawn or {}
        local fa
        for _, f in ipairs(ddE.folds or {}) do if f.key == "dd.exec.above" then fa = f end end
        check("as saved: they are the counts the Execution tab draws",
            #(ddE.below or {}) == ex.below and ((fa and fa.count) or 0) == ex.above, ea.line)
        check("as saved: the basis says until you died", (ea.sub or ""):find("^Counted until you died at 6:53") ~= nil, ea.sub)
        -- re-cut to pull 100's shape: died at 1:45 of an 8:41 wipe
        p.duration = 521; p.diedAt = 105; p.activeDuration = 105; p.countsAtDeath = nil
        if NS.InvalidateDiff then NS.InvalidateDiff("test") end
        txt = P.draw("OVERVIEW")
        ea = (NS.Areas().execution or {})
        check("re-cut: 'Not compared on this pull'", ea.line == "Not compared on this pull", ea.line)
        check("re-cut: the reason, alive for 1:45", (ea.sub or ""):find("You were alive for 1:45", 1, true) ~= nil, ea.sub)
        check("re-cut: no 'nothing to review' beside it", not txt:find("to review", 1, true))
        -- UPDATED (Deep dive cleanup): no lead card on Deep dive at all
        check("re-cut: no lead card", overviewLead() == nil)
    end
end

-- 14.9 (judge 2026-11-20), Survival's half (B): a pull with no death of
-- yours is "no deaths" in Pull by pull, never "clean". Overview's Prog
-- half ("{k} with no deaths", the tooltip) is A's, in UI_Overview.lua.
print("14.9: a deathless wipe reads 'no deaths' in Pull by pull")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local sel = NS.SelectedEncounter()
    local id = tostring(sel and sel.id)
    local function pull(ts, ok, deaths)
        return { ts = ts, date = "2026-11-16 21:00", duration = 300, dur = 300,
                 success = ok, deaths = deaths or {}, groupDeaths = {} }
    end
    local M = { name = sel.name, difficultyName = "Mythic", pulls = {
        pull(1100, false, { { t = 61, causeID = 77, spellName = "Venom Rupture", cause = "Venom Rupture (Zul'jan)" } }),
        pull(1200, false),   -- a wipe with no death of yours
    } }
    local hist = { encounters = { [id .. "-16"] = M }, runs = {}, sessionLog = {} }
    local realH, realSP, realFO = MM.Hist, NS.SelectedPull, T.FoldOpen
    local lp = realSP and realSP()
    MM.Hist = function() return hist end
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID = 16
        return c
    end
    -- UPDATED (Deep dive cleanup): Pull by pull moved to Coach Summary as
    -- "Every pull, newest first"; its YOU DIED cell reads "no deaths"
    T.FoldOpen = function() return true end
    local txt = P.draw("OVERVIEW")
    local sv = P.draw("SURVIVAL")
    T.FoldOpen = realFO
    MM.Hist, NS.SelectedPull = realH, realSP
    check("Every pull is drawn", txt:find(NS.UI.DD_Q.pulls, 1, true) ~= nil)
    local ev = (NS.UI.ddDrawn or {}).pulls
    check("the deathless wipe's YOU DIED cell reads 'no deaths'", txt:find("\nno deaths\n", 1, true) ~= nil)
    check("no 'clean' on Coach Summary or Stay Alive", not txt:find("clean", 1, true) and not sv:find("clean", 1, true),
        txt:match("\n([^\n]*clean[^\n]*)\n"))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- [A 1.10.4] 14.9, Overview's half (A, UI_Overview.lua): Prog reads
-- "{n} {D} pulls · longest {t} · {k} with no deaths", never "clean", and
-- the Prog bar's tooltip says "no deaths" in plain text, not green (the
-- last green in the addon). 14.13: DEATHS: WHAT CHANGED shows the counts
-- and no frequency words, its caption in the order of the numbers; the
-- Session row reads "{n} pulls", and "On average {m:ss} between pulls" is
-- its own muted row. Mutations that must fail: "clean" back in Prog; the
-- word column back in WHAT CHANGED.
print("14.9 + 14.13: Overview says 'no deaths' and the counts, no frequency words")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    local MM = NS.MM
    local sel = NS.SelectedEncounter()
    local id = tostring(sel and sel.id)
    local function pull(ts, ok, deaths)
        return { ts = ts, date = "2026-11-16 21:00", duration = 300, dur = 300,
                 success = ok, deaths = deaths or {}, groupDeaths = {} }
    end
    local d = { { t = 61, causeID = 77, spellName = "Venom Rupture", cause = "Venom Rupture (Zul'jan)" } }
    local M = { name = sel.name, difficultyName = "Mythic", pulls = {
        pull(1100, false, d), pull(1200, false, d),
        pull(1300, false),   -- a wipe with no death of yours
    } }
    local hist = { encounters = { [id .. "-16"] = M }, runs = {}, sessionLog = {} }
    local realH, realSP, realW, realPace = MM.Hist, NS.SelectedPull, MM.WhatChanged, MM.SessionPace
    local lp = realSP and realSP()
    MM.Hist = function() return hist end
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID = 16
        return c
    end
    MM.WhatChanged = function()
        return { window = 5, rows = {
            { name = "Malevolent Resonance", was = 2, now = 0, state = "resolved" },
            { name = "Noxious Ground", was = 1, now = 2, state = "worse" },
            { name = "Eternal Nightfall", was = 1, now = 1, state = "same" } } }
    end
    MM.SessionPace = function() return { pulls = 21, avgDown = 132, combatPct = 70 } end
    local txt = P.draw("OVERVIEW")
    -- the Prog bar's tooltip on the deathless pull
    local lines = {}
    local tip = _G.GameTooltip
    local realAdd = rawget(tip, "AddLine")
    rawset(tip, "AddLine", function(self, text, r, g, b) lines[#lines + 1] = { text = text, r = r, g = g, b = b } end)
    for _, h in ipairs((NS.UI.content and NS.UI.content.pullHots) or {}) do
        if h.__shown and h.p and #(h.p.deaths or {}) == 0 and h.scripts and h.scripts.OnEnter then
            pcall(h.scripts.OnEnter, h)
            break
        end
    end
    rawset(tip, "AddLine", realAdd)
    MM.Hist, NS.SelectedPull, MM.WhatChanged, MM.SessionPace = realH, realSP, realW, realPace
    -- UPDATED (Deep dive cleanup): TONIGHT's Prog row and its bar tooltips,
    -- and DEATHS: WHAT CHANGED, left the page. Still checked: the deathless
    -- pull reads "no deaths" in plain text, never "clean"; no frequency
    -- words; and the session is the brief's one line, its numbers the same
    check("14.9: the deathless pull reads 'no deaths' in Every pull", txt:find("\nno deaths\n", 1, true) ~= nil)
    check("14.9: no 'clean' on Overview", not txt:find("clean", 1, true), txt:match("\n([^\n]*clean[^\n]*)\n"))
    local nd
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text) == "no deaths" then nd = w end
    end
    check("14.9: in plain text, not green", nd and not P.hasCode(nd.__text, NS.T.green), nd and nd.__text)
    check("14.13: no WHAT CHANGED rows, and no 'often' or 'the same'", not txt:find("1 before, 2 now", 1, true)
        and not txt:find("often", 1, true) and not txt:find("the same", 1, true))
    check("14.13: the session line reads '21 pulls · 70% in combat · 2:12 between pulls'",
        txt:find("\n21 pulls  \194\183  70% in combat  \194\183  2:12 between pulls\n", 1, true) ~= nil,
        txt:match("\n(%d+ pulls?  [^\n]*)\n"))
    check("14.13: no 'break'", not txt:find("break", 1, true))
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

P.done("harness_overviewlead")
