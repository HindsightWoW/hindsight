-- harness_dec23.lua
--
-- The owner's in-game screenshots, Dec 23: what's on screen is true and
-- the same everywhere.
--
--   1. Coach Summary's Casting card and Quick Wins block 1 lead with the
--      same spell (one function, NS.CoachCastRows), and the card never
--      says "Everything else is inside their range" while another spell
--      is below: "N more below range"
--   2. a defensive the game didn't read is ready when the pull's own casts
--      and the before-pull list show no press; when they can't decide it,
--      no line (screenshot fix 10, Dec 26: was "Ready: not known")
--   3. top players press a personal defensive on this boss and you didn't:
--      said in Stay Alive's Focus and Deep dive
--   4. the timeline draws Stasis presses in "Other cooldowns", whatever
--      kind of row top players' Stasis is
--   5. (review of the Dec 23 previews) presses the set-aside and
--      before-pull lists hold are counted; a count the saved times can't
--      settle is "Count not known", never below
--   6. each pull's castLog summary keeps its defensive presses, so
--      readiness at death works for any saved pull
--   7. Stay Alive's #1 card holds the top-players defensive line as the
--      thing to do, under the proof; Coach Summary's #1 card the same
--   8. Deep dive Casting: a cell that wraps makes its row taller

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end

-- ============================================================
print("1. the Casting card and Quick Wins block 1 lead with the same spell")
for _, role in ipairs({ "dps", "healer", "tank" }) do
    demo(role)
    HindsightCharDB.view = "focus"
    print = quiet; P.draw("OVERVIEW"); print = P.realPrint
    local np = NS.CoachNextPull()
    local card = np.cards[2]
    local bd = NS.CoachBoard()
    -- a tank's block 1 is buff uptime and mitigation presses; its casts
    -- are "Your damage", the rows the card reads
    local b1 = bd.blocks[1]
    if role == "tank" then
        for _, b in ipairs(bd.blocks) do if b.head == "YOUR DAMAGE" then b1 = b end end
    end
    local below = {}
    for _, r in ipairs(b1.rows or {}) do
        if r.state == "below" then below[#below + 1] = r end
    end
    local headSid = np.head and not np.head.timing and np.head.spellID
    local lead
    for _, r in ipairs(below) do
        if tonumber(r.id) ~= headSid then lead = tonumber(r.id); break end
    end
    if card.spellID then
        check(role .. ": the card's spell is the casting block's first below row (the #1 fix's spell aside)",
            card.spellID == lead, tostring(card.spellID) .. " vs " .. tostring(lead))
        local n = tonumber((card.chip or ""):match("^(%d+) to fix$"))
        local bn = tonumber((b1.chip or ""):match("^(%d+) below"))
        check(role .. ": the card and the casting block count the same rows below", n and bn and n == bn,
            tostring(card.chip) .. " / " .. tostring(b1.chip))
        local l2 = NS.CoachRichText(card.lines[2] or {})
        if n and n > 1 then
            check(role .. ": line 2 counts the others", l2 == string.format("%d more below range.", n - 1), l2)
        else
            check(role .. ": line 2 says everything else is inside", l2 == "Everything else is inside their range.", l2)
        end
    else
        print("  (" .. role .. ": the card names no spell: " .. tostring(card.chip) .. ")")
    end
    -- never "inside" while a row is below, on any card line
    local all = {}
    for _, l in ipairs(card.lines or {}) do all[#all + 1] = NS.CoachRichText(l) end
    local txt = table.concat(all, " ")
    local n = tonumber((card.chip or ""):match("^(%d+) to fix$")) or 0
    check(role .. ": never \"Everything else is inside\" with another row below",
        not (n > 1 and txt:find("Everything else is inside", 1, true)), txt)
end
demo("off")

-- ============================================================
print("2. ready from the pull's own casts and the before-pull list")
do
    local SCALES = 363916
    local realSP = NS.SelectedPull
    local function pull(castAt, castID, preAt, preID)
        return { specKey = "Evoker:Preservation", diedAt = 100, castAt = castAt, castID = castID,
            preAt = preAt or {}, preID = preID or {} }
    end
    local function death(t)
        return { t = t or 100, pressedChecked = true, pressed = {},
            tools = { { sid = SCALES, name = "Obsidian Scales", unknown = true } } }
    end
    NS.SelectedPull = function() return pull({ 10, 50 }, { 361469, 355913 }) end
    local m = NS.CoachMainDefensive(death())
    check("not pressed in the pull or before it: \"Was ready\"", m and m.what == "Was ready" and m.ready, m and m.what)
    check("and says what decided it", m and m.sub == "Not pressed this pull", m and m.sub)
    local lines = NS.CoachDefensives(death())
    local said = false
    for _, l in ipairs(lines) do if l == "Obsidian Scales was ready" then said = true end end
    check("the defensives list says it was ready", said, table.concat(lines, " | "))
    local rt = NS.CoachResolveTools(death())
    check("the copy is marked fromCasts; the saved tool is untouched", rt[1].fromCasts and rt[1].ready == true
        and death().tools[1].unknown == true)

    NS.SelectedPull = function() return pull({ 10, 40 }, { 361469, SCALES }) end
    m = NS.CoachMainDefensive(death())
    -- UPDATED (screenshot fix 10, Dec 26): still unknown, the line is dropped
    -- ("Ready: not known" said nothing)
    check("pressed earlier in the pull: still not known, no line", m == nil, m and m.sub)

    NS.SelectedPull = function() return pull({ 10 }, { 361469 }, { -20 }, { SCALES }) end
    m = NS.CoachMainDefensive(death())
    -- UPDATED (screenshot fix 10, Dec 26): still unknown, the line is dropped
    -- ("Ready: not known" said nothing)
    check("pressed in the 40 s before the pull: not known, no line", m == nil, m and m.sub)
    -- screenshot fix 10 (Dec 26): a press more than 90 s before the pull is back by it
    NS.SelectedPull = function() return pull({ 10 }, { 361469 }, { -100 }, { SCALES }) end
    m = NS.CoachMainDefensive(death())
    check("pressed 100 s before the pull, not since: \"Was ready\"", m and m.what == "Was ready", m and m.what)
    NS.SelectedPull = function() return pull({ 10 }, { 361469 }, { -90 }, { SCALES }) end
    m = NS.CoachMainDefensive(death())
    check("pressed 90 s before the pull: not known, no line", m == nil, m and m.what)

    NS.SelectedPull = function() return pull({ 10, 150 }, { 361469, SCALES }) end
    m = NS.CoachMainDefensive(death())
    check("a press after the death doesn't count: \"Was ready\"", m and m.what == "Was ready", m and m.what)

    NS.SelectedPull = function() return pull({ 10 }, { 361469 }) end
    m = NS.CoachMainDefensive(death(60))
    -- UPDATED (screenshot fix 10, Dec 26): still unknown, the line is dropped
    -- ("Ready: not known" said nothing)
    check("a death on another pull (casts not saved): no line", m == nil, m and m.sub)

    NS.SelectedPull = function() local p = pull({}, {}); p.castAt = nil; return p end
    m = NS.CoachMainDefensive(death())
    -- UPDATED (screenshot fix 10, Dec 26): still unknown, the line is dropped
    -- ("Ready: not known" said nothing)
    check("no casts saved: no line", m == nil, m and m.sub)
    NS.SelectedPull = realSP
end

-- ============================================================
print("3. top players press a defensive you didn't")
do
    demo("healer")
    local realSP, realEG = NS.SelectedPull, NS.ExecutionGroups
    local lp = realSP and realSP()
    -- the demo's own class, and its first personal defensive
    local cls = tostring(lp and lp.specKey or ""):match("^([^:]+):")
    cls = cls and cls:upper():gsub("%s", "") or nil
    local SID
    for _, id in ipairs(NS.MM.ClassPresetList(cls) or {}) do
        if not (NS.MM.IsExternalDefensive and NS.MM.IsExternalDefensive(id)) then SID = id; break end
    end
    check("fixture: the demo's class has a personal defensive", SID ~= nil, cls)
    local NAME = "Fortifying Brew"
    local function stubPull(died)
        NS.SelectedPull = function()
            local c = {}
            for k, v in pairs(lp or {}) do c[k] = v end
            c.diedAt, c.kind = died, "boss"
            return c
        end
    end
    stubPull(188.7)
    local row = { id = SID, name = NAME, perFight = true, loUses = 1.23, hiUses = 1.95, mineUses = 0 }
    NS.ExecutionGroups = function() return { below = { row }, inside = {}, above = {} } end
    -- Dec 25 (spec research): the line names the moments, not a count
    -- ("1 to 2 times" is gone). The demo's frozen data has no moments, so
    -- they are handed in. Screenshot fix 1 (Dec 26): every screen names
    -- the same ones (NS.TopDefMoments), the first two inside your longest
    -- pull, in time order; this check named the two most pressed (2:10 and
    -- 3:33) and is rewritten for that. The reach is set, so the demo's own
    -- pull lengths don't decide it.
    local realDM, realLP = NS.DefensiveMoments, NS.LongestPullOnBoss
    NS.LongestPullOnBoss = function() return 600 end
    local MOMENTS = { { t = 102, pct = 55 }, { t = 130, pct = 70 }, { t = 213, pct = 60 } }
    NS.DefensiveMoments = function(id) if id == SID then return MOMENTS end end
    local LINE = "Top players press " .. NAME .. " at 1:42 and 2:10 on this boss. You didn't press it."
    local u = NS.CoachDefensiveUses()
    check("the defensive, with its moments", u and u.sid == SID and #u.moments == 3 and u.moments[1].t == 102)
    check("the line, word for word", u and NS.CoachRichText(u.line) == LINE, u and NS.CoachRichText(u.line))
    NS.DefensiveMoments = function(id) if id == SID then return { { t = 213, pct = 60 } } end end
    u = NS.CoachDefensiveUses()
    check("one moment: \"at 3:33\"", u and NS.CoachRichText(u.line)
        == "Top players press " .. NAME .. " at 3:33 on this boss. You didn't press it.", u and NS.CoachRichText(u.line))
    NS.DefensiveMoments = function() return nil end
    check("no moments on this boss: not said", NS.CoachDefensiveUses() == nil)
    NS.DefensiveMoments = function(id) if id == SID then return MOMENTS end end
    row.mineUses = 1
    check("pressed once: not said", NS.CoachDefensiveUses() == nil)
    row.mineUses, row.loUses = 0, 0.4
    check("fewer than 1 a pull for top players: not said", NS.CoachDefensiveUses() == nil)
    row.loUses = 1.23
    row.perFight = nil
    check("not a per-use row: not said", NS.CoachDefensiveUses() == nil)
    row.perFight = true
    NS.ExecutionGroups = function() return { below = { { id = 1, name = "Not a defensive", perFight = true,
        loUses = 3, hiUses = 5, mineUses = 0 } }, inside = {}, above = {} } end
    check("not a defensive: not said", NS.CoachDefensiveUses() == nil)
    NS.ExecutionGroups = function() return { below = { row }, inside = {}, above = {} } end

    HindsightCharDB.view = "focus"
    local focus = P.draw("SURVIVAL")
    check("Stay Alive's Focus says it", focus:find(LINE, 1, true) ~= nil)
    HindsightCharDB.view = "deep"
    local deep = P.draw("SURVIVAL")
    -- REWRITTEN (owner's review of cd1916b): Deep dive names every moment
    -- its strip shows ("at 1:43, 2:11 and 3:34"), not only Focus's first
    -- two, in Focus's own words
    local DEEP = "Top players press " .. NAME .. " at 1:42, 2:10 and 3:33 on this boss. You didn't press it."
    check("Deep dive's Stay Alive says it, every moment named", deep:find(DEEP, 1, true) ~= nil,
        deep:match("\n(Top players press [^\n]*)"))
    HindsightCharDB.view = "focus"

    stubPull(nil)
    check("a pull you didn't die on: not said", NS.CoachDefensiveUses() == nil)
    stubPull(188.7)
    NS.LongestPullOnBoss = function() return 200 end
    u = NS.CoachDefensiveUses()
    check("your longest pull is 3:20: 3:33 is never named", u and NS.CoachRichText(u.line)
        == "Top players press " .. NAME .. " at 1:42 and 2:10 on this boss. You didn't press it.", u and NS.CoachRichText(u.line))
    NS.LongestPullOnBoss = function() return 120 end
    u = NS.CoachDefensiveUses()
    check("your longest pull is 2:00: only 1:42", u and NS.CoachRichText(u.line)
        == "Top players press " .. NAME .. " at 1:42 on this boss. You didn't press it.", u and NS.CoachRichText(u.line))
    NS.LongestPullOnBoss = function() return 90 end
    check("every moment past your longest pull: not said", NS.CoachDefensiveUses() == nil)
    NS.SelectedPull, NS.ExecutionGroups, NS.DefensiveMoments, NS.LongestPullOnBoss = realSP, realEG, realDM, realLP
    demo("off")
end

print("4. Stasis presses are on the timeline")
do
    demo("healer")
    local realSP, realEG = NS.SelectedPull, NS.ExecutionGroups
    local lp = realSP and realSP()
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.castAt, c.castID = { 30, 95 }, { 370537, 370537 }
        c.filtAt, c.filtID = { 50 }, { 370564 }
        return c
    end
    NS.ExecutionGroups = function() return { below = {}, inside = {}, above = {} } end
    local np = NS.CoachNextPull()
    local n = 0
    for _, d in ipairs(np.timeline and np.timeline.other or {}) do if d.id == 370537 then n = n + 1 end end
    check("both Stasis presses are in \"Other cooldowns\", with no row for it", n == 2, n)
    local rel = false
    for _, d in ipairs(np.timeline and np.timeline.other or {}) do if d.id == 370564 then rel = true end end
    check("its release is not drawn as a press", not rel)
    NS.SelectedPull, NS.ExecutionGroups = realSP, realEG
    demo("off")
end

print("5. presses from the set-aside and before-pull lists")
do
    local REL, PROC, CAP = 370564, 1291894, 363922
    local function pull(o)
        local p = { kind = "boss", diedAt = 100, filtered = {}, filtAt = {}, filtID = {}, preAt = {}, preID = {} }
        for k, v in pairs(o or {}) do p[k] = v end
        return p
    end
    local e, u = NS.SetAsideCounts(pull({ filtered = { [REL] = 2 }, filtAt = { 36.4, 120.5 }, filtID = { REL, REL } }))
    check("Stasis's release: the times to the death count (1 of 2 before 1:40)", e[REL] == 1 and not u[REL], e[REL])
    local nd = pull({ filtered = { [REL] = 2 }, filtAt = { 36.4, 120.5 }, filtID = { REL, REL } })
    nd.diedAt = nil
    e = NS.SetAsideCounts(nd)
    check("no death: the whole pull, 2", e[REL] == 2, e[REL])
    e, u = NS.SetAsideCounts(pull({ filtered = { [PROC] = 3 }, filtAt = { 20 }, filtID = { PROC } }))
    check("untimed ones in a pull that keeps times are the 10 s before it: counted", e[PROC] == 3 and not u[PROC], e[PROC])
    local fa, fi = {}, {}
    for i = 1, 12 do fa[i], fi[i] = i * 5, CAP end
    e, u = NS.SetAsideCounts(pull({ filtered = { [CAP] = 77 }, filtAt = fa, filtID = fi }))
    check("more set aside than the 12 times kept: not known", u[CAP] and e[CAP] == nil)
    e, u = NS.SetAsideCounts({ kind = "boss", diedAt = 100, filtered = { [REL] = 2 } })
    check("an older pull, counts and no times, with a death: not known", u[REL] and e[REL] == nil)
    e = NS.SetAsideCounts(pull({ preAt = { -30, -5 }, preID = { 370537, 370537 } }))
    check("a press 30 s before the pull counts; the last 10 s are already counted", e[370537] == 1, e[370537])
    e = NS.SetAsideCounts(pull({ filtered = { [6262] = 1 }, filtAt = { 50 }, filtID = { 6262 }, itemID = { 6262 } }))
    check("an item (Healthstone) is never counted", e[6262] == nil)
    -- a count not known is its own group, never below
    local g = NS.ExecutionGroupList({ { id = CAP, name = "X", mine = 0, theirs = 2, p10 = 1, p90 = 3, n = 20,
        band = "below", kind = "deviation", countUnknown = true } }, true, 240)
    check("a row whose count isn't known is under \"Count not known\", not below",
        #g.countUnknown == 1 and #g.below == 0)
end

print("6. defensive presses saved with each pull's summary")
do
    demo("healer")
    local realSP, realH = NS.SelectedPull, NS.MM.Hist
    local lp = realSP and realSP()
    local cls = tostring(lp and lp.specKey or ""):match("^([^:]+):")
    cls = cls and cls:upper():gsub("%s", "") or nil
    local SID
    for _, id in ipairs(NS.MM.ClassPresetList(cls) or {}) do
        if not (NS.MM.IsExternalDefensive and NS.MM.IsExternalDefensive(id)) then SID = id; break end
    end
    local code = NS.CoachDefensivePressCode({ specKey = lp.specKey, castAt = { 12.4, 40, 95.9 }, castID = { 1, SID, SID },
        preAt = { -20.2 }, preID = { SID } })
    check("the code: \"sid:t\" by time, whole seconds, before the pull negative",
        code == string.format("%d:-21,%d:40,%d:95", SID, SID, SID), code)
    check("none pressed: \"\"", NS.CoachDefensivePressCode({ specKey = lp.specKey, castAt = { 5 }, castID = { 1 } }) == "")
    -- a death on a saved pull that isn't the selected one
    local sel = NS.SelectedEncounter()
    local id = tostring(sel and sel.id)
    local d = { t = 100, pressedChecked = true, pressed = {},
        tools = { { sid = SID, name = "Fortifying Brew", unknown = true } } }
    local q = { ts = 5000, duration = 200, success = false, groupDeaths = {}, deaths = { d } }
    local M = { name = sel.name, pulls = { q } }
    MM = NS.MM
    MM.Hist = function() return { encounters = { [id .. "-16"] = M }, runs = {}, sessionLog = {} } end
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID, c.diedAt = 16, 250       -- another pull: its death isn't this one
        return c
    end
    HindsightCharDB.castLog = HindsightCharDB.castLog or {}
    local key = id .. "-16"
    local was = HindsightCharDB.castLog[key]
    HindsightCharDB.castLog[key] = { { ts = 5200, st = 5000, dp = SID .. ":-21" } }
    local m = NS.CoachMainDefensive(d)
    -- UPDATED (screenshot fix 10, Dec 26): still unknown, the line is dropped
    -- ("Ready: not known" said nothing)
    check("pressed in the 40 s before the pull: no line", m == nil, m and m.sub)
    HindsightCharDB.castLog[key] = { { ts = 5200, st = 5000, dp = "" } }
    m = NS.CoachMainDefensive(d)
    check("none pressed on that pull: \"Was ready\", from its summary", m and m.what == "Was ready"
        and m.sub == "Not pressed this pull", m and m.what)
    HindsightCharDB.castLog[key] = { { ts = 5200, st = 5000, dp = SID .. ":150" } }
    m = NS.CoachMainDefensive(d)
    check("pressed after the death only: \"Was ready\"", m and m.what == "Was ready", m and m.what)
    HindsightCharDB.castLog[key] = { { ts = 5200, st = 4000, dp = "" } }
    m = NS.CoachMainDefensive(d)
    -- UPDATED (screenshot fix 10, Dec 26): still unknown, the line is dropped
    -- ("Ready: not known" said nothing)
    check("a summary of another pull: no line", m == nil, m and m.sub)
    HindsightCharDB.castLog[key] = { { ts = 5200, st = 5000 } }
    m = NS.CoachMainDefensive(d)
    -- UPDATED (screenshot fix 10, Dec 26): still unknown, the line is dropped
    -- ("Ready: not known" said nothing)
    check("a summary saved before Dec 23 (no presses): no line", m == nil, m and m.sub)
    HindsightCharDB.castLog[key] = was
    NS.SelectedPull, MM.Hist = realSP, realH
    demo("off")
end

print("7. Stay Alive's #1 card holds the top-players defensive line")
do
    demo("healer")
    local realSP, realEG = NS.SelectedPull, NS.ExecutionGroups
    local lp = realSP and realSP()
    local cls = tostring(lp and lp.specKey or ""):match("^([^:]+):")
    cls = cls and cls:upper():gsub("%s", "") or nil
    local SID
    for _, id in ipairs(NS.MM.ClassPresetList(cls) or {}) do
        if not (NS.MM.IsExternalDefensive and NS.MM.IsExternalDefensive(id)) then SID = id; break end
    end
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.diedAt, c.kind = 188.7, "boss"
        return c
    end
    local row = { id = SID, name = "Fortifying Brew", perFight = true, loUses = 1.23, hiUses = 1.95, mineUses = 0 }
    NS.ExecutionGroups = function() return { below = { row }, inside = {}, above = {} } end
    -- Dec 25: the moments name the times. Screenshot fix 1 (Dec 26): under
    -- the card's death (1:37) only a moment at it or up to 15 s before it,
    -- never after. This fixture had 1:40, after the death, named first, and
    -- is rewritten with 1:35 (2 s before it): the card's order and word
    -- limit are what this section checks.
    local realDM, realDA, realLP = NS.DefensiveMoments, NS.CoachDeathAt, NS.LongestPullOnBoss
    NS.LongestPullOnBoss = function() return 600 end
    local MOMENTS = { { t = 95, pct = 55 }, { t = 130, pct = 70 }, { t = 213, pct = 60 } }
    NS.DefensiveMoments = function(id) if id == SID then return MOMENTS end end
    NS.CoachDeathAt = function(h) if realDA and h and h.cause and not h.fixed and not h.top then return 97 end end
    local LINE = "Top players press Fortifying Brew at 1:35 on this boss. You didn't press it."
    -- the card's lines, top to bottom, by key
    local function lines(pre)
        local at = {}
        for _, e in ipairs(UI.coachLayout or {}) do
            local t = e.fs and e.fs.__shown and P.plain(e.fs.__text or "") or ""
            if t ~= "" then
                local k = tostring(e.key)
                if k:sub(1, #pre) == pre then at[k:sub(#pre + 1)] = { t = t, y = e.y } end
                if t == LINE and k:sub(1, 4) ~= "card" then at.apart = true end
            end
        end
        return at
    end
    local function order(at, what)
        local ok = at.title and at.proof and at.action and at.title.y < at.proof.y and at.proof.y < at.action.y
            and (not at.follow or at.action.y < at.follow.y)
        check(what .. ": title, proof, the thing to do, then the follow-up", ok,
            string.format("%s / %s / %s / %s", tostring(at.title and at.title.t), tostring(at.proof and at.proof.t),
                tostring(at.action and at.action.t), tostring(at.follow and at.follow.t)))
    end
    -- the owner's card: a proof and a follow-up (the demo's last death is
    -- said below the card, so its own card has no proof)
    local realDW = NS.CoachDeathWords
    local FOLLOW = "You got past it on your last 2 pulls"
    local function words(follow)
        NS.CoachDeathWords = function(h)
            if not (realDW and realDW(h)) then return nil end
            return { why = { { "It killed you at 1:37 on pull 19." } }, follow = follow }
        end
    end
    words(FOLLOW)
    HindsightCharDB.view = "focus"
    P.draw("SURVIVAL")
    local st = NS.CoachSurvival()
    local at = lines("card.")
    check("the card's title is the coach's", st.top and not st.top.defUses)
    check("the proof stays", at.proof and at.proof.t == "It killed you at 1:37 on pull 19.", at.proof and at.proof.t)
    check("the follow-up stays", at.follow and at.follow.t == FOLLOW, at.follow and at.follow.t)
    check("the line is in the card as the thing to do", at.action and at.action.t == LINE, at.action and at.action.t)
    order(at, "Stay Alive")
    check("and not again below the card", not at.apart)
    check("inside the word limit", (UI.coachWords or 0) < 90, UI.coachWords)
    -- over the limit, the follow-up goes first: a follow-up long enough to
    -- push the card over
    words(string.rep("word ", 80))
    print = quiet; P.draw("SURVIVAL"); print = P.realPrint
    NS.CoachDeathWords = realDW
    at = lines("card.")
    check("over the limit: the follow-up goes, the proof and the thing to do stay",
        not at.follow and at.proof and at.action and at.action.t == LINE and (UI.coachWords or 0) < 90, UI.coachWords)
    -- Coach Summary's #1 card, when it shows this fix
    P.draw("OVERVIEW")
    local np = NS.CoachNextPull()
    if np and np.head and np.head.tab == "SURVIVAL" then
        at = lines("card.")
        check("Coach Summary: the line is the thing to do", np.action and NS.CoachRichText(np.action) == LINE
            and at.action and at.action.t == LINE, at.action and at.action.t)
        order(at, "Coach Summary")
        check("Coach Summary: inside the word limit", (UI.coachWords or 0) <= 120, UI.coachWords)
        local realNP = NS.CoachNextPull
        NS.CoachNextPull = function(...)
            local o = realNP(...)
            if type(o) == "table" then o.follow = string.rep("word ", 100) end
            return o
        end
        print = quiet; P.draw("OVERVIEW"); print = P.realPrint
        NS.CoachNextPull = realNP
        at = lines("card.")
        check("Coach Summary over the limit: the follow-up goes, the proof and the thing to do stay",
            not at.follow and at.proof and at.action and at.action.t == LINE and (UI.coachWords or 0) <= 120, UI.coachWords)
    else
        check("Coach Summary shows the death fix (fixture)", false, np and np.head and np.head.tab)
    end
    -- no moment at the death or 15 s before it: not under the death; its
    -- own line below the card, the first two moments (screenshot fix 1;
    -- was the two most pressed, 2:10 and 3:33)
    NS.CoachDeathAt = function(h) if realDA and h and h.cause and not h.fixed and not h.top then return 60 end end
    local OWN = "Top players press Fortifying Brew at 1:35 and 2:10 on this boss. You didn't press it."
    HindsightCharDB.view = "focus"
    print = quiet; P.draw("SURVIVAL"); print = P.realPrint
    at = lines("card.")
    local apart = false
    for _, e in ipairs(UI.coachLayout or {}) do
        local t = e.fs and e.fs.__shown and P.plain(e.fs.__text or "") or ""
        if t == OWN and tostring(e.key):sub(1, 4) ~= "card" then apart = true end
    end
    check("death far from every moment: no thing to do in the card", not at.action, at.action and at.action.t)
    check("and the line is its own line below the card", apart)
    check("Coach Summary: no thing to do under the death either",
        NS.CoachNextPull().action == nil)
    NS.SelectedPull, NS.ExecutionGroups = realSP, realEG
    NS.DefensiveMoments, NS.CoachDeathAt, NS.LongestPullOnBoss = realDM, realDA, realLP
    demo("off")
end

print("8. Deep dive Casting: a cell that wraps makes its row taller")
do
    demo("healer")
    HindsightCharDB.view = "deep"
    -- every fold open, and one row's name long enough to wrap
    local realFO, realLabel = T.FoldOpen, NS.RowLabel
    T.FoldOpen = function() return true end
    local first
    NS.RowLabel = function(r, shared)
        first = first or r.id
        if r.id == first then return "A very long ability name that cannot fit in its column on one line" end
        return realLabel(r, shared)
    end
    print = quiet; P.draw("EXECUTION"); print = P.realPrint
    T.FoldOpen, NS.RowLabel = realFO, realLabel
    local rows = {}
    for _, w in ipairs(S.widgets) do
        local hr = rawget(w, "hindsightRate")
        if hr and w.__shown and w.__y then rows[#rows + 1] = w end
    end
    table.sort(rows, function(a, b) return a.__y > b.__y end)
    local overlap, wrapped, grown = 0, 0, true
    for i, r in ipairs(rows) do
        local lines = 1
        for _, c in ipairs(r.cells or {}) do
            if (c.__text or "") ~= "" then lines = math.max(lines, c:GetNumLines()) end
        end
        if lines > 1 then
            wrapped = wrapped + 1
            if (r.__h or 24) < 24 + (lines - 1) * 16 then grown = false end
        end
        local nxt = rows[i + 1]
        if nxt and nxt.__y > r.__y - (r.__h or 24) + 0.5 then overlap = overlap + 1 end
    end
    check("rate rows drawn (fixture)", #rows > 5, #rows)
    check("the long name wraps (fixture)", wrapped >= 1, wrapped)
    check("a row with a wrapped cell is as tall as its lines", grown, wrapped)
    check("no rate row runs into the next", overlap == 0, overlap)
    HindsightCharDB.view = "focus"
    demo("off")
end

P.done("harness_dec23")
