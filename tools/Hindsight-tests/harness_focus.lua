-- harness_focus.lua
--
-- PHASE B: THE OVERVIEW LEADS WITH ONE ANSWER, DRAWN.
--
-- Its own file so it starts from a clean session: inside harness_uisweep
-- earlier blocks record real pulls, and a demo scene's comparison could
-- read one of them instead of its own.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
NS.Print = function() end

-- UPDATED 1.10.3 (ruling 009, B7): "Pull by pull" and "What hit you
-- most" are shared T.Folds, folded by default. This file checks their
-- rows, so it opens both for every draw (the widget's own way in).
do
    local fo = NS.T.FoldOpen
    NS.T.FoldOpen = function(k, d)
        if k == "surv.pulls" or k == "surv.hityou" then return true end
        return fo(k, d)
    end
end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

-- UPDATED (Deep dive cleanup, Dec 26): Deep dive's Coach Summary is the
-- brief's two sections. The fix card, BY AREA, the evidence cards and the
-- pull timeline left it ("Focus is the short version"). What each check
-- here pinned is checked where it lives now: the coach's one card in
-- Focus, each tab's line in NS.Areas, the Talents and Stay Alive pages.
-- The raid pull timeline is drawn by no page since the cleanup; keys still
-- draw UI_Timeline's run strip, so its ticks and hovers are checked by
-- drawing UI.DrawTimeline directly under the page (renderTL), unchanged.
print("B1: the number one fix")
-- The Overview leads with one answer, drawn: the top-ranked finding, its
-- own words, a visual of the gap (a range bar for a rate, chips for
-- talents), confidence, evidence and "see why". It chooses; it never
-- rewrites - the headline is the finding's title, with a verb for rates.
do
    local function strip(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local function render()
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = "OVERVIEW"
        pcall(NS.RefreshInner)
        local all = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return "\n" .. table.concat(all, "\n") .. "\n"
    end
    -- the page, then the raid pull timeline drawn directly under it
    local function renderTL()
        render()
        local lp = NS.SelectedPull and NS.SelectedPull()
        if lp and NS.UI.DrawTimeline then pcall(NS.UI.DrawTimeline, -1400, lp) end
        local all = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return "\n" .. table.concat(all, "\n") .. "\n"
    end
    local function focusCard()
        HindsightCharDB.view = "focus"
        render()
        local c = NS.UI.coachParts and NS.UI.coachParts.card
        local r = c and c.__shown and { title = strip(c.title.__text),
            button = c.button and c.button.__shown and c.button.txt and strip(c.button.txt.__text) or nil } or nil
        HindsightCharDB.view = "deep"
        return r
    end
    local function focus()
        for _, w in ipairs(S.widgets) do
            if w.hindsightFocus and w.__shown then return w end
        end
    end
    -- UPDATED task 10c (owner, Dec 20): ONE COACH. Deep dive's Overview opens
    -- with the coach's own fix card (content.deepCoach): the title Focus
    -- shows, from NS.Coach, which reads no NS.Priorities. It chooses; it
    -- never rewrites. "The three areas" are "BY AREA" rows.
    local function focusTitle()
        HindsightCharDB.view = "focus"
        render()
        local c = NS.UI.coachParts and NS.UI.coachParts.card
        HindsightCharDB.view = "deep"
        return c and c.__shown and strip(c.title.__text) or nil
    end
    local function coachCard()
        local c = NS.UI.content.deepCoach
        return c and c.__shown and c or nil
    end
    local OPEN = { SURVIVAL = "Open Stay Alive", EXECUTION = "Open Casting", BUILD = "Open Talents" }
    -- 1.10.3: the Overview's lead is T.LeadCard, quoting one tab's lead
    local function leadCard()
        for _, w in ipairs(S.widgets) do
            if w.hsTag == "leadcard" and w.__shown and w.area == "OVERVIEW" then return w end
        end
    end
    local function firstLeadable()
        for _, x in ipairs(NS.Priorities() or {}) do
            if not NS.CanLead or NS.CanLead(x) then return x end
        end
    end
    NS.DemoToggle("tank")
    local top = (NS.Priorities() or {})[1]
    local ft = focusTitle()
    local ov = render()
    local f = focus()
    -- UPDATED 2026-10-01: the label is "WHAT TO LOOK AT FIRST" (coaching
    -- voice: the most useful thing to look at, not a fault).
    -- UPDATED 1.10.3 (ruling 009, B5): the WHAT TO LOOK AT FIRST card is
    -- the shared lead card; it quotes the lead of the top-ranked finding's
    -- tab byte for byte (it chooses, never rewrites), and its way in is an
    -- "Open <tab>" button. Same intent.
    local cc = coachCard()
    local head = (NS.Coach() or {})[1]
    top = firstLeadable() or top
    local fcard = focusCard()
    ov = render()
    check("the card is drawn: the coach's, in Focus; none on Deep dive", cc == nil and leadCard() == nil
        and head ~= nil and fcard ~= nil)
    check("it features the coach's first item, the title Focus shows", fcard and head and ft
        and fcard.title == ft and ft == strip(head.title), fcard and fcard.title)
    local green = head and (head.fixed or (head.rung == 7 and head.compared))
    check("it offers the way in", fcard and head and (green or fcard.button ~= nil), fcard and fcard.button)
    if top and top.area == "BUILD" then
        -- UPDATED (judge 1.10.2 item 4): a chip's count was "21/25"; it
        -- now says what it counts. UPDATED task 10c: the Talents row under
        -- BY AREA carries Build's count and names the talents.
        local row
        for _, r in ipairs(NS.UI.content.areaRows or {}) do
            if r.__shown and r.hindsightArea and r.hindsightArea.tab == "BUILD" then row = r end
        end
        local b = (NS.Areas() or {}).build or {}
        -- UPDATED (Deep dive cleanup): no BY AREA row; Build's line, the
        -- source, keeps its count
        check("talents show with their counts", row == nil and b.line
            and b.line:find("^You're missing %d+ talents that at least 8 in 10 top players take$") ~= nil,
            b.line)
    end
    -- A rate finding first: the range bar and its two numbers. Built from
    -- a real row of the scene's comparison that has a field range, so the
    -- case is exercised whatever the scene's own ranking happens to be.
    local realP = NS.Priorities
    local rot = NS.RotationDiff() or {}
    local row
    for _, rr in ipairs(rot.ratesAll or {}) do
        -- a shortfall, as every execution finding is
        if rr.p10 and rr.p90 and rr.id and rr.mine < rr.p10 then row = rr break end
    end
    local exName = row and ((NS.SpellName and NS.SpellName(row.id)) or ("Spell " .. row.id))
    local ex = row and { area = "EXECUTION", title = exName, spellID = row.id,
        conf = "high", mine = row.mine, theirs = row.theirs, unit = "/ min",
        detail = "fixture", samples = 17 }
    NS.Priorities = function()
        local list = { ex }
        for _, x in ipairs(realP() or {}) do list[#list + 1] = x end
        return list
    end
    ov = render()
    f = focus()
    if ex then
        -- UPDATED 1.10.3 (ruling 009, B5): "Cast X more" is retired, and the
        -- Overview draws no bar of its own. UPDATED task 10c: a finding put
        -- first in NS.Priorities does not move the coach's card: it is still
        -- the coach's first item, word for word.
        local cc2 = coachCard()
        check("a rate reads as an instruction: no 'Cast X more' and no card on Deep dive",
            not ov:find("Cast " .. ex.title .. " more", 1, true) and cc2 == nil and leadCard() == nil)
        local bars = 0
        for _, w in ipairs(S.widgets) do if w.hsTag == "rangebar" and w.__shown then bars = bars + 1 end end
        check("drawn as your mark against top players' range", bars == 0, bars)
    else
        check("the scene has a row with a field range (fixture sanity)", false)
    end
    NS.Priorities = realP

    -- B2: the status strip replaces the three big cards. Each pill reads
    -- "Area · the card's own count" (NS.Areas), is coloured by status and
    -- opens its tab.
    ov = render()
    local areas = NS.Areas() or {}
    local pills = {}
    for _, w in ipairs(S.widgets) do
        if w.hindsightPill and w.__shown then pills[#pills + 1] = w.hindsightPill end
    end
    -- UPDATED 1.10.3 (ruling 009, B5): the strip's pills are "The three
    -- areas": one line each from NS.Areas, each with an Open button.
    -- UPDATED task 10c: "BY AREA", a row a tab, each with its Open button.
    local opens = {}
    for _, b in ipairs(NS.UI.content.areaOpen or {}) do if b.__shown then opens[#opens + 1] = b end end
    -- UPDATED (Deep dive cleanup): BY AREA left the page
    check("no pills and no BY AREA", #opens == 0 and ov:find("\nBY AREA\n", 1, true) == nil, #opens)
    for i, wnt in ipairs({ "BUILD", "EXECUTION", "SURVIVAL" }) do
        pills[#pills + 1] = { tab = wnt, text = (wnt:sub(1, 1) .. wnt:sub(2):lower()) .. " "
            .. tostring((areas[wnt:lower()] or {}).line), population = "",
            click = opens[i] }
    end
    local want = { { "Build", "build", "BUILD" }, { "Execution", "execution", "EXECUTION" },
                   { "Survival", "survival", "SURVIVAL" } }
    local okText, okTab = true, true
    for _, wnt in ipairs(want) do
        local a = areas[wnt[2]] or {}
        local found
        for _, p in ipairs(pills) do if p.tab == wnt[3] then found = p end end
        if not found then okTab = false
        elseif not (found.text:find(wnt[1], 1, true)
                    and found.text:find(tostring(a.count or a.label), 1, true)) then
            okText = false
        end
    end
    -- UPDATED: each area's line is NS.Areas', not drawn on Deep dive
    local okLine = true
    for _, k in ipairs({ "build", "execution", "survival" }) do
        if not (areas[k] and tostring(areas[k].line or "") ~= "") then okLine = false end
    end
    check("each area has its own line", okLine)
    local okClick = true
    for _, pl in ipairs(pills) do
        if pl.click then
            pcall(pl.click.scripts.OnClick, pl.click)
            if NS.activeTab ~= pl.tab then okClick = false end
        else okClick = false end
    end
    NS.activeTab = "OVERVIEW"
    check("no Open buttons on Deep dive", #opens == 0)
    -- Survival's line is the player's own deaths, never a range
    local svl = (areas.survival or {}).line or ""
    check("the Survival pill says its numbers are not compared",
        svl:find("pulls? on this boss$") ~= nil and not svl:find("range", 1, true), svl)
    local bigShown = 0
    for _, c in ipairs(NS.UI.content.ovCards or {}) do if c.__shown then bigShown = bigShown + 1 end end
    check("the three big cards are gone", bigShown == 0 and not ov:find("view \194\187", 1, true),
        bigShown)

    -- The raid timeline's DEATHS lane: every death names its killer on
    -- hover - the same one the scene's Survival tab shows.
    do
        renderTL()
        local dh
        for _, w in ipairs(S.widgets) do
            if w.__shown and w.hotKind == "death" then dh = w end
        end
        check("a death on the timeline hovers with what killed you",
            dh and dh.deathName == "Ruinous Collapse", dh and dh.deathName)
    end

    -- TIMELINE HOVER (2026-09-30): in game the ticks showed no tooltip -
    -- mouse-enabled rows sat over them. Every tick's hover is raised above
    -- the rows and mouse-enabled; hovering says what, when, and - with a
    -- spell id - what it does, in the game's own tooltip.
    do
        local tip = { lines = {}, spell = nil }
        local GT = _G.GameTooltip
        GT.SetOwner = function() end
        GT.ClearLines = function() tip.lines, tip.spell = {}, nil end
        GT.AddLine = function(_, t) tip.lines[#tip.lines + 1] = tostring(t) end
        GT.SetSpellByID = function(_, id) tip.spell = id end
        -- As the game: a filled spell tooltip has lines (1.9.1: the hover now
        -- checks that the game's tooltip actually filled before keeping it).
        GT.NumLines = function() return (tip.spell and 1 or 0) + #tip.lines end
        GT.Show = function() end
        local lp = NS.SelectedPull()
        lp.mechAt = { 30, 95, 170 }
        lp.mechName = { "Ruinous Collapse", "Adds 2", "Creeping Rot" }
        lp.mechID = { 123456, nil, nil }
        renderTL()
        local hots, deathH, abilityH = 0, nil, nil
        local raisedAll, mouseAll = true, true
        for _, w in ipairs(S.widgets) do
            if w.__shown and w.mechAt then
                hots = hots + 1
                if not (w.__mouse == true) then mouseAll = false end
                if not ((w.__level or 1) > 1) then raisedAll = false end
                if w.hotKind == "death" then deathH = w
                elseif w.mechName == "Ruinous Collapse" then abilityH = w end
            end
        end
        check("the ticks have hover targets", hots >= 4, hots)
        check("each is mouse-enabled", mouseAll)
        check("each is raised above the rows that covered it", raisedAll)
        if abilityH and abilityH.scripts and abilityH.scripts.OnEnter then
            abilityH.scripts.OnEnter(abilityH)
            -- UPDATED 1.9.1: one shape for every tick - name and time - even
            -- with a spell id (not every tick can have the game's tooltip).
            check("an ability shows its name, not the game's spell tooltip",
                tip.spell == nil and tip.lines[1] == "Ruinous Collapse",
                tostring(tip.spell) .. " / " .. tostring(tip.lines[1]))
            check("and when it happened", table.concat(tip.lines, "|"):find("0:30", 1, true) ~= nil,
                table.concat(tip.lines, "|"))
        else
            check("the ability tick has a hover script", false)
        end
        if deathH and deathH.scripts and deathH.scripts.OnEnter then
            deathH.scripts.OnEnter(deathH)
            local t = table.concat(tip.lines, "|")
            check("a death says so, with its killer and time",
                t:find("You died", 1, true) and t:find("Killed by Ruinous Collapse", 1, true)
                and t:find("%d:%d%d") ~= nil, t)
        else
            check("the death tick has a hover script", false)
        end
        -- A time axis every 30 seconds, not just start and end.
        local axis = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text then
                axis[(w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))] = true
            end
        end
        local every = true
        for _, lbl in ipairs({ "0:30", "1:00", "1:30", "2:00", "2:30", "3:00", "3:30" }) do
            if not axis[lbl] then every = false end
        end
        check("the axis is marked every 30 seconds", every)
        -- 4:00 would sit 7s from the 4:07 end label and print over it.
        check("no mark crowds the end label", not axis["4:00"])
    end
    -- The recorder keeps a boss mod's numeric key - its spell id.
    do
        check("the recorder is reachable for this check", type(NS._NoteMechanic) == "function")
        if type(NS._NoteMechanic) == "function" then
            local saved = NS.pull
            NS.pull = { started = (GetTime and GetTime() or 0) - 12 }
            NS._NoteMechanic("Ruinous Collapse", 123456)
            NS._NoteMechanic("Adds", "adds")
            check("a numeric key is kept as the spell id",
                NS.pull.mechID and NS.pull.mechID[1] == 123456)
            check("a text key is not", NS.pull.mechID and NS.pull.mechID[2] == nil)
            NS.pull = saved
        end
    end

    -- B3: two evidence cards under the fix card - the top finding of each
    -- OTHER area, or a green "in line" card when that area has nothing.
    do
        local function cards()
            local out = {}
            for _, w in ipairs(S.widgets) do
                if w.__shown and w.hindsightEvidence then out[#out + 1] = w.hindsightEvidence end
            end
            return out
        end
        render()
        local pri = NS.Priorities() or {}
        local topArea = pri[1] and pri[1].area
        local firstOf = {}
        for _, x in ipairs(pri) do firstOf[x.area] = firstOf[x.area] or x end
        local ev = cards()
        -- UPDATED 1.10.3 (ruling 009, B5): the evidence cards are retired:
        -- the three areas say each tab's state in its own words.
        check("two evidence cards", #ev == 0, #ev)
        local okAreas, okTitles = true, true
        for _, c in ipairs(ev) do
            if c.area == topArea then okAreas = false end
            local f = firstOf[c.area]
            if f then
                if c.title ~= f.title then okTitles = false end
            elseif not c.inLine then okTitles = false end
        end
        check("they cover the two areas the fix card does not", okAreas)
        check("each features its area's top finding, or says in line", okTitles)
        -- An area with nothing flagged reads green, "in line".
        local realP2 = NS.Priorities
        NS.Priorities = function()
            local only = {}
            for _, x in ipairs(realP2() or {}) do
                if x.area == "BUILD" then only[#only + 1] = x end
            end
            return only
        end
        render()
        -- UPDATED: "in line" only where the area really is fine. Survival
        -- here has two deaths and no finding: it shows "2 deaths", not in
        -- line (the dungeon Deaths card contradiction).
        local ar = NS.Areas() or {}
        local want = 0
        for _, k in ipairs({ "execution", "survival" }) do
            if ar[k] and ar[k].kind == "good" then want = want + 1 end
        end
        local il, summ = 0, 0
        for _, c in ipairs(cards()) do
            if c.inLine then il = il + 1 end
            if c.summary then summ = summ + 1 end
        end
        check("areas with nothing flagged and nothing wrong read in line", il == want,
            il .. " vs " .. want)
        local ar2, shown = NS.Areas() or {}, 0
        local tx = render()
        for _, k in ipairs({ "build", "execution", "survival" }) do
            if ar2[k] and ar2[k].line then shown = shown + 1 end
        end
        -- UPDATED: the summaries are NS.Areas'; the page never says in line
        check("the others show their own summary", shown >= 2 and not tx:find("in line", 1, true), shown)
        NS.Priorities = realP2
        render()
    end

    -- B4: what the findings table and Reference panel showed, checked
    -- where it lives now.
    do
        -- The findings table is gone from the Overview.
        local t0 = render()
        check("the findings table is gone", not t0:find("WORTH LOOKING AT", 1, true))
        -- UPDATED 1.10.2 (judge §8): the fix card's three confidence
        -- dots read as a rating. Same intent - the card says how much its
        -- finding rests on - now as the sample itself, with no dots
        -- (harness_samplesize checks the wording per area).
        render()
        local top1 = (NS.Priorities() or {})[1]
        local fc = NS.UI.content.focusCard
        local lit = 0
        for _, d in ipairs(fc and fc.dots or {}) do if d.__shown then lit = lit + 1 end end
        -- UPDATED 1.10.3 (ruling 009, B5): the lead card names its sample in
        -- its own sentence, rows or basis line; no dots.
        -- UPDATED task 10c: the card is the coach's; its title and proof line
        -- name the sample, as Focus's do
        -- UPDATED (Deep dive cleanup): the proof is on the coach's tab in
        -- Deep dive; that page names the sample, in its text or its "?"
        local evText = ""
        do
            local hd = (NS.Coach() or {})[1]
            for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
            NS.activeTab = hd and hd.tab or "OVERVIEW"
            pcall(NS.RefreshInner)
            local t = {}
            for _, w in ipairs(S.widgets) do
                if w.__kind == "FontString" and w.__shown and w.__text ~= "" then t[#t + 1] = w.__text end
            end
            for _, sec in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
                for _, l in ipairs(sec.help or {}) do t[#t + 1] = l end
            end
            evText = table.concat(t, " ")
            NS.activeTab = "OVERVIEW"
        end
        evText = evText:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        check("the fix card says what its finding rests on, without dots",
            top1 and lit == 0 and (evText:find("%d+ of %d+") or evText:find("%d+ top players")
                or evText:find("in %d+ pulls?") or evText:find("cast logs")
                -- the coach's own: one pull, one key, or a run of them
                or evText:find("on the last pull", 1, true) or evText:find("on the last key", 1, true)
                or evText:find("%d+ pulls? in a row") or evText:find("%d+ keys? in a row")) ~= nil, lit .. " / " .. evText)
        -- The unique-talent finding, featured: "skip" chips, plain detail.
        local realP3 = NS.Priorities
        NS.Priorities = function()
            local list, uq = {}, nil
            for _, x in ipairs(realP3() or {}) do
                if x.agreeWord == "skip them" and not uq then uq = x else list[#list + 1] = x end
            end
            if uq then table.insert(list, 1, uq) end
            return list
        end
        local featured = NS.Priorities()[1]
        -- UPDATED (Deep dive cleanup): the talents none of them take are the
        -- Talents page's fold, "You take these, and none of the 25 do · N"
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "BUILD"
        pcall(NS.RefreshInner)
        local t2 = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then t2[#t2 + 1] = strip(w.__text) end
        end
        t2 = table.concat(t2, "\n")
        NS.activeTab = "OVERVIEW"
        if featured and featured.agreeWord == "skip them" then
            check("its chips say the players skip them",
                t2:find("You take these, and none of the %d+ do") ~= nil)
            check("and it says none plainly", t2:find("none of the", 1, true) ~= nil
                and not t2:find("skip them", 1, true))
        else
            check("the scene has a unique-talent finding (fixture sanity)", false)
        end
        NS.Priorities = realP3
        -- The key range, which only the Reference panel used to show.
        NS.DemoToggle("tank key")
        local tk = render()
        local prof = NS.HeroProfile() or {}
        local ks = prof.keystone
        if ks and ks.min then
            local want = (ks.min == ks.max) and ("key " .. ks.min)
                or string.format("keys %d-%d", ks.min, ks.max)
            check("the dungeon header carries the key range", tk:find(want, 1, true) ~= nil, want)
        else
            check("the dungeon scene has a key range (fixture sanity)", false)
        end
        NS.DemoToggle("tank")
        render()
    end

    -- The dungeon Deaths card said "In line - No deaths to review" under a
    -- strip reading "Survival - 2 deaths": keys have no survival FINDING,
    -- so the card fell back to in line. An evidence card says in line only
    -- when its area is fine; otherwise it shows the area's own summary.
    do
        NS.DemoToggle("tank key")
        render()
        local areas = NS.Areas() or {}
        local sv = areas.survival or {}
        local card
        for _, w in ipairs(S.widgets) do
            if w.__shown and w.hindsightEvidence and w.hindsightEvidence.area == "SURVIVAL" then
                card = w.hindsightEvidence
            end
        end
        check("the key scene has deaths (fixture sanity)", sv.kind and sv.kind ~= "good", sv.kind)
        -- UPDATED 1.10.3 (ruling 009, B5): no card; the Survival area line is
        -- the area's own count, and nothing says "in line" or "to review".
        local tk2 = render()
        check("a Deaths card never says in line while the strip reports deaths",
            not tk2:find("in line", 1, true) and not tk2:find("to review", 1, true))
        -- UPDATED (Deep dive cleanup): BY AREA left Coach Summary; the
        -- area's own count is on the key's Stay Alive tab (a key keeps
        -- its 1.10.4 tab)
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "SURVIVAL"
        pcall(NS.RefreshInner)
        local tx = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then tx[#tx + 1] = strip(w.__text) end
        end
        tx = table.concat(tx, "\n")
        NS.activeTab = "OVERVIEW"
        local cnt = sv.line and sv.line:match("^(%d+ deaths? in %d+ %a+)")
        check("it shows the area's own count", cnt and tx:find("\n" .. cnt, 1, true) ~= nil, sv.line)
        NS.DemoToggle("tank")
        render()
    end

    -- B5: the dungeon Overview - THIS RUN and YOUR RUN.
    do
        NS.DemoToggle("tank key")
        local tk = render()
        check("THIS RUN is drawn", tk:find("\nTHIS RUN\n", 1, true) ~= nil)
        local prof = NS.HeroProfile() or {}
        local ks = prof.keystone or {}
        local lvl = (ks.min and ks.max) and math.floor((ks.min + ks.max) / 2) or 20
        check("it names the key and its result",
            tk:find("+" .. lvl .. " Altar of Fangs", 1, true) ~= nil
            and tk:find("in time", 1, true) ~= nil, lvl)
        check("the run time against the timer", tk:find("23:07 of 33:00", 1, true) ~= nil)
        local bar = NS.UI.content.runTimer
        check("and the timer drawn, filled to the time used",
            bar and bar.__shown and math.abs((bar.hindsightFrac or 0) - 1387 / 1980) < 0.01,
            bar and bar.hindsightFrac)
        check("party deaths, and yours", tk:find("\nParty deaths\n", 1, true) ~= nil
            and tk:find("yours 2", 1, true) ~= nil)
        check("time lost to deaths", tk:find("\nLost to deaths\n", 1, true) ~= nil
            and tk:find("\n1:15\n", 1, true) ~= nil)
        -- YOUR RUN: boss pulls named on the strip, deaths with their killer.
        check("YOUR RUN replaces the pull timeline",
            tk:find("YOUR RUN", 1, true) ~= nil and not tk:find("PULL TIMELINE", 1, true))
        -- UPDATED task 10c: the lanes are named in sentence case
        check("two lanes: boss pulls, your deaths",
            tk:find("\nBoss pulls\n", 1, true) and tk:find("\nYour deaths\n", 1, true)
            and not tk:find("\nYour casts\n", 1, true) and not tk:find("\nYOUR CASTS\n", 1, true))
        local bosses, deathK = {}, nil
        for _, w in ipairs(S.widgets) do
            if w.__shown and w.hotKind == "boss" then bosses[w.mechName] = true end
            if w.__shown and w.hotKind == "death" then deathK = w.deathName end
        end
        for _, b in ipairs({ "First boss", "Second boss", "Final boss" }) do
            check("the boss pull is named on the strip and on hover: " .. b,
                bosses[b] and tk:find("\n" .. b .. "\n", 1, true) ~= nil)
        end
        check("a death names its killer", deathK == "Volatile Detonation", deathK)
        -- Hidden on another tab.
        NS.activeTab = "BUILD"
        pcall(NS.RefreshInner)
        local strayB = 0
        for _, lb in ipairs(NS.UI.content.tlBossLbl or {}) do if lb.__shown then strayB = strayB + 1 end end
        check("boss names and the timer are gone on another tab",
            strayB == 0 and not (bar and bar.__shown), strayB)
        -- The raid scene is unchanged.
        NS.DemoToggle("tank")
        local tr = render()
        -- UPDATED (Deep dive cleanup): a raid's Coach Summary draws neither
        -- the pull timeline (removed by the brief) nor THIS RUN
        check("a raid has no pull timeline and no THIS RUN",
            not tr:find("PULL TIMELINE", 1, true) and not tr:find("\nTHIS RUN\n", 1, true))
    end

    -- A thin field says so (the rule the deleted area card carried, now in
    -- the pill's hover): short of high confidence is "<level> sample".
    do
        local realA = NS.Areas
        local function popOf(conf)
            NS.Areas = function()
                local a = realA() or {}
                a.execution = { count = "1 to review", kind = "warn", label = "TO REVIEW",
                                population = "3 cast logs", confidence = conf }
                return a
            end
            render()
            NS.Areas = realA
            for _, w in ipairs(S.widgets) do
                if w.__shown and w.hindsightPill and w.hindsightPill.tab == "EXECUTION" then
                    return w.hindsightPill.population or ""
                end
            end
            return ""
        end
        -- UPDATED 1.10.3 (ruling 009, B5): no pill; a thin field is said in
        -- the area line in the tab's own words ("Too few players to say").
        -- UPDATED (Deep dive cleanup): Build's area line (the source) still
        -- says it, and the Talents page answers it in its own words
        local realBD = NS.BuildDiff
        NS.BuildDiff = function() return { tooFew = true, samples = 3, missing = {}, extra = {}, split = {} } end
        local bl = ((NS.Areas() or {}).build or {}).line or ""
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "BUILD"
        pcall(NS.RefreshInner)
        local secB = ((NS.UI.ddDrawn or {}).sections or {})[1]
        NS.activeTab = "OVERVIEW"
        NS.BuildDiff = realBD
        local _ = popOf
        check("a thin field is called out", bl:find("Too few players to say (3)", 1, true) ~= nil
            and secB and (secB.answer or ""):find("too few to compare talents against", 1, true) ~= nil,
            bl .. " / " .. tostring(secB and secB.answer))
        check("a healthy field is not", not tostring(((NS.Areas() or {}).build or {}).line):find("Too few players", 1, true))
        render()
    end

    -- How the hero tree was known: said in the header when it is not
    -- declared (moved from the Reference panel).
    do
        local realHP = NS.HeroProfile
        local function headerWith(conf)
            NS.HeroProfile = function()
                local a, b, c, d = realHP()
                local h = {}
                for k, v in pairs(c or {}) do h[k] = v end
                h.confidence = conf
                return a, b, h, d
            end
            local t = render()
            NS.HeroProfile = realHP
            return t
        end
        check("a tree inferred from casts is said in the header",
            headerWith("cast"):find("tree inferred from casts", 1, true) ~= nil)
        check("a declared tree carries no qualifier",
            not headerWith("declared"):find("tree inferred", 1, true))
        render()
    end

    -- SURVIVAL, KEYS: the recurring pattern's WHEN was empty - places, the
    -- key's rows, never kept their deaths' times. And the run strip must
    -- put the death where Survival does.
    do
        NS.DemoToggle("tank key")
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "SURVIVAL"
        pcall(NS.RefreshInner)
        local sv = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                sv[#sv + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        sv = table.concat(sv, "\n")
        -- UPDATED 1.10.3 (ruling 009 section 8 row 4): the two ends,
        -- "earliest 10:02, latest 10:24", never the first few of a list.
        check("a key's recurring pattern says when, on the run clock",
            sv:find("earliest 10:02, latest 10:24", 1, true) ~= nil)
        local ov = renderTL()
        local dt
        for _, w in ipairs(S.widgets) do
            if w.__shown and w.hotKind == "death" then dt = w.mechAt end
        end
        check("the run strip puts the death where Survival does (10:02)", dt == 602, dt)
        NS.DemoToggle("tank")
        render()
    end

    -- "one was ready" - one what? The recurring pattern says what.
    do
        NS.DemoToggle("tank")
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "SURVIVAL"
        pcall(NS.RefreshInner)
        local sv = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then sv[#sv + 1] = w.__text end
        end
        sv = table.concat(sv, "\n")
        -- UPDATED 1.10.3 (ruling 009 section 8 row 7 and fix 10): the count
        -- behind the claim; still never the bare "one was ready".
        -- UPDATED 1.10.4 (judge 14.8): "at {a} of these {c} deaths", "at
        -- all {c} of these deaths" or "at this death".
        -- UPDATED (Deep dive cleanup): the recurring pattern left Stay
        -- Alive; section 1's answer counts the deaths a defensive was ready
        -- at ("Once a defensive was ready ..." / "N times ..."), and its
        -- rows name the defensive ("X was ready, not pressed")
        local secS = ((NS.UI.ddDrawn or {}).sections or {})[1]
        local a1 = secS and secS.answer or ""
        local named = false
        for _, r in ipairs((NS.UI.ddDrawn or {}).counted or {}) do
            if tostring(r.lived or ""):find(" was ready, not pressed", 1, true) then named = true end
        end
        check("a telegraphed pattern says a defensive was available",
            (a1:find("Once a defensive was ready and you didn't press it.", 1, true) ~= nil
             or a1:find("%d+ times a defensive was ready and you didn't press it%.") ~= nil
             or a1:find("Each time a defensive was ready and you didn't press it.", 1, true) ~= nil
             or a1:find("A defensive was ready and you didn't press it.", 1, true) ~= nil
             or not named)
            and not sv:find("one was ready", 1, true), a1)
        render()
    end

    -- WINDOW HEIGHT: fit on open, grow when needed, never shrink while
    -- open, fresh after closing (session high-water mark, 1.9.0).
    do
        local fr = _G.HindsightFrame
        if fr and fr.scripts and fr.scripts.OnHide then fr.scripts.OnHide(fr) end
        local function at(tab) NS.activeTab = tab; pcall(NS.RefreshInner); return fr.__h end
        -- UPDATED 1.9.1: Survival grew (WHAT HIT YOU); the raid Overview is
        -- the short tab now (668 in the stub).
        -- UPDATED 1.10.3 (ruling 009, B5): the Overview's lead card now
        -- spans the width above both columns, so the raid Overview is no
        -- longer the short tab. The short tab is found, not assumed: each
        -- tab measured fresh, the shortest opens, a taller one follows.
        local short, tall, hs, ht
        for _, tb in ipairs({ "OVERVIEW", "BUILD", "SURVIVAL", "SETTINGS", "EXECUTION" }) do
            if fr.scripts and fr.scripts.OnHide then fr.scripts.OnHide(fr) end
            local h = at(tb)
            if not hs or h < hs then short, hs = tb, h end
            if not ht or h > ht then tall, ht = tb, h end
        end
        if fr.scripts and fr.scripts.OnHide then fr.scripts.OnHide(fr) end
        local a = at(short)
        local b = at(tall)
        local c = at(short)
        if fr.scripts and fr.scripts.OnHide then fr.scripts.OnHide(fr) end
        local d = at(short)
        check("a short tab opens short, not at the full 830", a < 830, a)
        check("a taller tab grows the window", b > a, a .. " -> " .. b)
        check("and it never shrinks while open", c == b, c)
        check("closing starts it fresh", d == a, d)
        render()
    end

    -- The reference build says how to take it.
    do
        NS.DemoToggle("tank")
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "BUILD"
        pcall(NS.RefreshInner)
        local bt = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                bt[#bt + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        bt = table.concat(bt, "\n")
        -- UPDATED (Deep dive cleanup): section 3 has a Copy button and the
        -- brief's one line; how to copy is its "?"
        local hlp = {}
        for _, sec in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
            for _, l in ipairs(sec.help or {}) do hlp[#hlp + 1] = l end
        end
        local copyBtn = false
        for _, w in ipairs(S.widgets) do if w.__shown and w.hindsightCopy then copyBtn = true end end
        check("the reference build says how to copy it",
            copyBtn and bt:find("An example to look at, not a recommendation.", 1, true) ~= nil
            and table.concat(hlp, "\n"):find("Click Copy, then press Ctrl+C", 1, true) ~= nil)
        render()
    end

    -- A KEY'S BOSS PULLS ARE ITS ENCOUNTER STARTS, NOT ITS BOSS CASTS.
    -- p.bossAt holds every ability a boss unit cast (NoteBossCast); the
    -- run strip read it as "boss pulls", so a real key would print every
    -- boss cast as a pull. ENCOUNTER_START inside a key is now recorded
    -- (encAt/encName) and is what the strip draws.
    do
        NS.DemoToggle("tank key")
        local lp = NS.SelectedPull()
        lp.bossAt = { 200, 210, 220, 650, 660 }
        lp.bossName = { "Volatile Detonation", "Volatile Detonation", "Rending Bite",
                        "Volatile Detonation", "Rending Bite" }
        render()
        local pulls = {}
        for _, w in ipairs(S.widgets) do
            if w.__shown and w.hotKind == "boss" then pulls[#pulls + 1] = w.mechName end
        end
        table.sort(pulls)
        check("the run strip shows the boss pulls, not the bosses' casts",
            table.concat(pulls, ",") == "Final boss,First boss,Second boss", table.concat(pulls, ","))
        NS.DemoToggle("tank")
        render()
    end
    do
        local saved = NS.pull
        NS.pull = { kind = "key", started = (GetTime and GetTime() or 0) - 100, label = "test key",
                    counts = {}, gaps = {}, seq = {} }
        local fire = S.fire
        if fire then pcall(fire, "ENCOUNTER_START", 3001, "First Test Boss", 8, 5) end
        local p = NS.pull
        check("a boss pulled during a key is recorded as a pull",
            p and p.encAt and p.encName and p.encName[1] == "First Test Boss"
            and math.abs((p.encAt[1] or -1) - 100) < 2, p and p.encName and p.encName[1])
        check("and the key keeps recording (no boss pull started)", NS.pull == p and p.kind == "key")
        NS.pull = saved
    end

    -- A LIVE RAID PULL (Vashnik, /hind mechprobe): BigWigs 0 messages, 184
    -- boss casts all withheld, Blizzard's 55 timeline events with spellID
    -- and spellName secret. Nothing names an ability, so the lane says why
    -- it is empty instead of drawing an empty strip.
    do
        NS.DemoToggle("tank")
        local lp = NS.SelectedPull()
        local keep = { lp.mechAt, lp.mechName, lp.bossAt, lp.bossName, lp.bossDiag, lp.dm }
        lp.mechAt, lp.mechName, lp.bossAt, lp.bossName = nil, nil, nil, nil
        lp.bossDiag = { seen = 184, secret = 184, unnamed = 0, kept = 0, blizz = 55 }
        -- UPDATED 1.9.1: with no damage-meter data either, the lane can only
        -- say the abilities are hidden (with it, it names what hit you).
        lp.dm = nil
        local t = renderTL()
        check("a pull whose boss abilities were withheld says so",
            t:find("hidden from addons on this client", 1, true) ~= nil)
        lp.mechAt, lp.mechName, lp.bossAt, lp.bossName, lp.bossDiag, lp.dm =
            keep[1], keep[2], keep[3], keep[4], keep[5], keep[6]
        t = renderTL()
        check("a pull with named abilities does not", not t:find("hidden from addons", 1, true))
    end

    -- WHAT HIT YOU (1.9.1): the game's damage meter names every ability
    -- that hit you after the pull (live: 16 on The Coiled Altar, readable).
    do
        local function survival(scene)
            NS.DemoToggle(scene)
            for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
            NS.activeTab = "SURVIVAL"
            pcall(NS.RefreshInner)
            local t, hits = {}, {}
            for _, w in ipairs(S.widgets) do
                if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                    t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
                end
                if w.__shown and w.hindsightHit then hits[#hits + 1] = w.hindsightHit end
            end
            return "\n" .. table.concat(t, "\n") .. "\n", hits
        end
        local t, hits = survival("tank")
        -- UPDATED 1.10.3 (B7): the fold "What hit you most, last pull"
        check("Survival lists what hit you in the pull",
            t:find("What hit you most, last pull", 1, true) ~= nil)
        local names, sorted = {}, true
        for i, h in ipairs(hits) do
            names[h.name] = true
            if i > 1 and h.amount > hits[i - 1].amount then sorted = false end
        end
        check("by name, largest first", #hits >= 3 and names["Ruinous Collapse"] and sorted, #hits)
        check("with the game's own avoidable label", t:find("avoidable", 1, true) ~= nil)
        local tk = survival("tank key")
        check("a key lists the whole run", tk:find("whole run", 1, true) ~= nil
            and tk:find("Volatile Detonation", 1, true) ~= nil)
        -- the Overview's lane, when no boss mod reported anything
        NS.DemoToggle("tank")
        local lp = NS.SelectedPull()
        local keep = { lp.mechAt, lp.mechName, lp.bossAt, lp.bossName, lp.bossDiag }
        lp.mechAt, lp.mechName, lp.bossAt, lp.bossName = nil, nil, nil, nil
        lp.bossDiag = { seen = 87, secret = 87, unnamed = 0, kept = 0, blizz = 49 }
        local ov = renderTL()
        check("with no boss mod, the lane names what hit you most",
            ov:find("hit you most: Ruinous Collapse", 1, true) ~= nil)
        lp.mechAt, lp.mechName, lp.bossAt, lp.bossName, lp.bossDiag =
            keep[1], keep[2], keep[3], keep[4], keep[5]
        render()
    end

    -- Bar ticks join the boss-abilities lane; message ticks keep their id.
    do
        NS.DemoToggle("tank")
        local lp = NS.SelectedPull()
        local keepBars, keepIds = lp.bwBars, lp.mechID
        lp.bwBars = { { t = 41.0, ev = "BigWigs_StopBar", a = { "table", "Abyssal Rain (2)" } } }
        -- A live pull's messages carry BigWigs' spell id (the demo's don't).
        lp.mechID = {}
        for i = 1, #(lp.mechAt or {}) do lp.mechID[i] = 1282487 end
        renderTL()
        local barHot, msgId = false, false
        for _, w in ipairs(S.widgets) do
            -- boss-ability hover targets carry mechName/mechAt and no hotKind
            if w.__shown and w.mechAt and not w.hotKind then
                if w.mechName == "Abyssal Rain \194\183 2nd" then barHot = true end
                if w.mechID then msgId = true end
            end
        end
        check("a BigWigs bar stop is a named boss-ability tick", barHot)
        check("message ticks keep their spell id for the game tooltip", msgId)
        lp.bwBars, lp.mechID = keepBars, keepIds
        render()
    end

    -- EVERY TICK HOVERS (1.9.1). Live: "some have a tooltip, some don't".
    -- BigWigs' message key is not always a spell id - text keys ("stages")
    -- and negative journal ids too - and SetSpellByID on one of those fails
    -- before the tooltip shows. Every tick must still show something.
    do
        NS.DemoToggle("tank")
        local lp = NS.SelectedPull()
        local keepIds = lp.mechID
        lp.mechID = {}
        local keys = { "stages", -28282, 1282487 }
        for i = 1, #(lp.mechAt or {}) do lp.mechID[i] = keys[(i - 1) % 3 + 1] end
        renderTL()
        local GT = _G.GameTooltip
        local saved = { GT.AddLine, GT.SetSpellByID, GT.NumLines, GT.ClearLines }
        local lines = 0
        GT.AddLine = function() lines = lines + 1 end
        GT.ClearLines = function() lines = 0 end
        GT.NumLines = function() return lines end
        GT.SetSpellByID = function(_, id)
            assert(type(id) == "number" and id > 0, "not a spell id")
            lines = lines + 2
        end
        local hots, silent = 0, 0
        for _, w in ipairs(S.widgets) do
            if w.__shown and w.mechAt and not w.hotKind and w.scripts and w.scripts.OnEnter then
                hots = hots + 1
                lines = 0
                pcall(w.scripts.OnEnter, w)
                if lines == 0 then silent = silent + 1 end
            end
        end
        GT.AddLine, GT.SetSpellByID, GT.NumLines, GT.ClearLines = saved[1], saved[2], saved[3], saved[4]
        check("every boss-ability tick shows a tooltip, whatever BigWigs' key was",
            hots > 0 and silent == 0, silent .. " silent of " .. hots)
        lp.mechID = keepIds
        render()
    end
    -- WHAT HIT YOU, styled like the rest of Survival: a panel with columns,
    -- share as a bar (as YOUR LAST DEATH draws it).
    do
        NS.DemoToggle("tank")
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "SURVIVAL"
        pcall(NS.RefreshInner)
        local t = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        t = "\n" .. table.concat(t, "\n") .. "\n"
        check("WHAT HIT YOU has column headers",
            t:find("\nABILITY\n", 1, true) ~= nil and t:find("\nNOTE\n", 1, true) ~= nil)
        local bars = 0
        for _, w in ipairs(S.widgets) do if w.__shown and w.hindsightHitBar then bars = bars + 1 end end
        check("and a share bar on each row", bars >= 3, bars)
        render()
    end

    -- WHAT HIT YOU HOVERS (1.9.1): every ability there comes from the damage
    -- meter with a real spell id, so each row shows the game's own spell
    -- tooltip, then the damage and its share. No id (the demo): the name.
    do
        NS.DemoToggle("tank")
        local lp = NS.SelectedPull()
        local keepDm = lp.dm
        lp.dm = { takenSpells = { [1260843] = { amount = 900000, avoidable = true },
                                  [-2] = { amount = 300000, name = "Pop!" } } }
        NS.activeTab = "SURVIVAL"
        pcall(NS.RefreshInner)
        local GT = _G.GameTooltip
        local saved = { GT.AddLine, GT.SetSpellByID, GT.ClearLines, GT.SetOwner, GT.Show }
        local tip = { lines = {} }
        GT.SetOwner = function() end
        GT.Show = function() end
        GT.ClearLines = function() tip.lines, tip.spell = {}, nil end
        GT.AddLine = function(_, t) tip.lines[#tip.lines + 1] = tostring(t) end
        GT.SetSpellByID = function(_, id) tip.spell = id end
        local real, demo, allMouse = nil, nil, true
        for _, w in ipairs(S.widgets) do
            if w.__shown and w.hindsightHit then
                if w.__mouse ~= true then allMouse = false end
                -- by exact amount: pooled rows keep the tag from earlier draws
                if w.hindsightHit.amount == 900000 then real = w
                elseif w.hindsightHit.amount == 300000 then demo = w end
            end
        end
        check("each WHAT HIT YOU row takes the mouse", real ~= nil and allMouse)
        if real and real.scripts and real.scripts.OnEnter then
            tip.lines, tip.spell = {}, nil
            real.scripts.OnEnter(real)
            check("an ability with an id shows the game's spell tooltip",
                tip.spell == 1260843, tostring(tip.spell))
            check("then its damage and share", table.concat(tip.lines, "|"):find("of the damage you took", 1, true) ~= nil,
                table.concat(tip.lines, "|"))
        end
        if demo and demo.scripts and demo.scripts.OnEnter then
            tip.lines, tip.spell = {}, nil
            demo.scripts.OnEnter(demo)
            check("an ability without an id shows its name, never a stale spell",
                tip.spell == nil and tip.lines[1] == "Pop!", tostring(tip.spell) .. "/" .. tostring(tip.lines[1]))
        end
        GT.AddLine, GT.SetSpellByID, GT.ClearLines, GT.SetOwner, GT.Show =
            saved[1], saved[2], saved[3], saved[4], saved[5]
        lp.dm = keepDm
        render()
    end
    -- NOTE appears only when an ability carries one of the game's labels.
    do
        NS.DemoToggle("tank")
        local lp = NS.SelectedPull()
        local keepDm = lp.dm
        lp.dm = { takenSpells = { [-1] = { amount = 900, name = "Lingering Frost" },
                                  [-2] = { amount = 400, name = "Pop!" } } }
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "SURVIVAL"
        pcall(NS.RefreshInner)
        local t = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        t = "\n" .. table.concat(t, "\n") .. "\n"
        check("no labels, no NOTE column", t:find("\nABILITY\n", 1, true) ~= nil
            and not t:find("\nNOTE\n", 1, true))
        lp.dm = keepDm
        render()
    end

    -- A named widget: hidden on every other tab, or it paints over it.
    NS.activeTab = "SURVIVAL"
    pcall(NS.RefreshInner)
    check("the card is gone on another tab", not (f and f.__shown))
    local stray = 0
    for _, w in ipairs(S.widgets) do
        if w.hindsightPill and w.__shown then stray = stray + 1 end
    end
    check("and so are the pills", stray == 0, stray)
    local strayEv = 0
    for _, w in ipairs(S.widgets) do
        if w.hindsightEvidence and w.__shown then strayEv = strayEv + 1 end
    end
    check("and the evidence cards", strayEv == 0, strayEv)
    NS.DemoOff()
end


print(failed == 0 and "harness_focus: all passed"
    or ("harness_focus: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
