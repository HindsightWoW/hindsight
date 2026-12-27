-- harness_deepdive.lua
--
-- THE DEEP DIVE CLEANUP (owner's brief, Dec 26), BY BEHAVIOUR.
--
-- For a made-up healer, DPS and tank (the demo scenes: sample data, none
-- of it a real player's), every Deep dive page:
--   * draws the brief's sections, in order, each titled with its question
--     word for word (the questions are written out here, not read from
--     UI.DD_Q, so a changed question fails);
--   * puts one answer line under each title;
--   * draws no "Short version" box (Focus is the short version);
--   * keeps each fold open or closed as the player left it, across a
--     /reload: the state is written out as SavedVariables text, read back,
--     and the addon's load events fired again;
--   * and (addition A) shows no spell that has its own cooldown-timeline
--     row in any cast-rate list: not below, not inside, not above, not in
--     "Not compared, and why". Checked twice: on the scene's own rows, and
--     by marking a drawn row as a timeline spell and seeing it leave.

dofile("sweepstub.lua")
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
local realPrint = print
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
print = function() end
NS.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
NS.Refresh = function() end      -- clicks call Refresh; the test redraws itself

local function plain(t)
    return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function draw(tab, keep)
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if not keep and NS.InvalidateDiff then NS.InvalidateDiff("test") end
    NS.activeTab = tab
    local ok, err = pcall(NS.RefreshInner)
    if not ok then realPrint("  draw error: " .. tostring(err)) end
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then t[#t + 1] = plain(w.__text) end
    end
    return "\n" .. table.concat(t, "\n") .. "\n", ok
end

-- The brief's questions, word for word.
local Q = {
    further = "Are you getting further each pull?",
    pulls = "Every pull, newest first",
    cooldowns = "Are you pressing your cooldowns at the right time?",
    mitigation = "Is your mitigation up?",
    casting = "Are you casting enough of each spell?",
    gaps = "Do you stop casting?",
    -- UPDATED (owner, Dec 27; DDTalents2.html): Talents' section 1
    right = "Is your build right?",
    tree = "Your tree against theirs",
    build = "Want to try a top player's build?",
    killed = "What killed you before the pull was lost?",
    lastDeath = "Your last death that counted: could you have lived?",
    defend = "When do top players defend on this boss?",
}
local PAGES = {
    OVERVIEW = { "further", "pulls" },
    BUILD = { "right", "build" },     -- UPDATED (owner, Dec 27): the tree is a fold, not a section
    SURVIVAL = { "killed", "lastDeath", "defend" },
}
local EXEC = {
    healer = { "cooldowns", "casting", "gaps" },
    dps = { "cooldowns", "casting", "gaps" },
    tank = { "cooldowns", "mitigation", "casting", "gaps" },
}
local TABS = { "OVERVIEW", "EXECUTION", "BUILD", "SURVIVAL" }

-- SavedVariables as the game writes them: text, read back on load.
local function ser(v, ind)
    ind = ind or ""
    local tv = type(v)
    if tv == "string" then return string.format("%q", v)
    elseif tv == "number" or tv == "boolean" then return tostring(v)
    elseif tv ~= "table" then return "nil" end
    local keys = {}
    for k in pairs(v) do
        if type(k) == "string" or type(k) == "number" then keys[#keys + 1] = k end
    end
    table.sort(keys, function(a, b)
        if type(a) == type(b) then return a < b end
        return type(a) == "number"
    end)
    local out = { "{\n" }
    for _, k in ipairs(keys) do
        local x = v[k]
        if type(x) ~= "function" and type(x) ~= "userdata" then
            local kk = type(k) == "number" and ("[" .. k .. "]") or ("[" .. string.format("%q", k) .. "]")
            out[#out + 1] = ind .. "  " .. kk .. " = " .. ser(x, ind .. "  ") .. ",\n"
        end
    end
    out[#out + 1] = ind .. "}"
    return table.concat(out)
end
local function reload(scene)
    local text = "return " .. ser(HindsightCharDB)
    local fn = assert((loadstring or load)(text))
    local back = fn()
    S.M.set("HindsightCharDB", back); rawset(_G, "HindsightCharDB", back)
    S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
    NS.Refresh = function() end
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
end
local function clickFold(f)
    local b = f.fold and f.fold.button
    local fn = b and b.scripts and b.scripts.OnClick
    if fn then return pcall(fn, b) end
    return false
end

local timelineSeen = 0
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    realPrint(("A MADE-UP %s"):format(scene:upper()))
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    HindsightCharDB.folds = nil
    local flipped = {}
    for _, tab in ipairs(TABS) do
        local t, ok = draw(tab)
        local want = PAGES[tab] or EXEC[scene]
        local dd = NS.UI.ddDrawn or {}
        local got, okOrder, okAnswer, okDown = {}, dd.tab == tab and #(dd.sections or {}) == #want, true, true
        local lastY
        for i, sec in ipairs(dd.sections or {}) do
            got[#got + 1] = sec.question
            if sec.question ~= Q[want[i]] or sec.n ~= i then okOrder = false end
            if tostring(sec.answer or "") == "" then okAnswer = false end
            if lastY and not (sec.y < lastY) then okDown = false end
            lastY = sec.y
        end
        check(("%s: %s draws its sections in order, each titled with its question"):format(scene, tab),
            ok and okOrder, table.concat(got, " | "))
        check(("%s: %s: an answer under every title, top to bottom"):format(scene, tab), okAnswer and okDown)
        check(("%s: %s: no Short version box"):format(scene, tab),
            not t:find("Short version", 1, true) and not t:find("\nFOR NEXT PULL\n", 1, true)
            and not t:find("\nBY AREA\n", 1, true))
        if tab == "EXECUTION" then
            -- the demo pulls carry no meter figures: the game's meter, planted
            local lp = NS.SelectedPull and NS.SelectedPull()
            local was = lp and lp.dm
            if lp then
                lp.dm = { healing = 107900000, healingPerSec = 559000, damage = 52400000, damagePerSec = 271000 }
            end
            local t2 = draw("EXECUTION")
            if lp then lp.dm = was end
            local sec = ((NS.UI.ddDrawn or {}).sections or {})[#want]
            local line = scene == "healer" and "\nHealing done 107.9M, 559K a second." or "\nDamage done 52.4M, 271K a second."
            check(("%s: the gap section's one line is the %s line"):format(scene,
                scene == "healer" and "healing" or "damage"), lp and sec and sec.question == Q.gaps
                and t2:find(line, 1, true) ~= nil and t2:find(scene == "healer" and "\nDamage done " or "\nHealing done ", 1, true) == nil,
                (t2:match("\n([^\n]* done [^\n]*)") or "no line"))
            draw(tab)
            dd = NS.UI.ddDrawn or {}
        end
        -- (the EXECUTION redraw above leaves dd as drawn again, folds and all)
        -- open the folds that are closed and close the open ones, by their buttons
        for _, f in ipairs(dd.folds or {}) do
            if f.fold and f.fold.button then
                local was = f.open and true or false
                if clickFold(f) then flipped[f.key] = not was end
            end
        end
    end
    local nFlip = 0
    for _ in pairs(flipped) do nFlip = nFlip + 1 end
    check(("%s: there are folds to flip (fixture sanity)"):format(scene), nFlip >= 3, nFlip)
    local saved = true
    for k, v in pairs(flipped) do
        if not (type(HindsightCharDB.folds) == "table" and HindsightCharDB.folds[k] == v) then saved = false end
        if type(HindsightCharDB.lastPull) == "table" and HindsightCharDB.lastPull.folds then saved = false end
    end
    check(("%s: each click is saved as a setting (HindsightCharDB.folds), not on the pull"):format(scene), saved)

    reload(scene)
    local kept, bad = true, {}
    for _, tab in ipairs(TABS) do
        draw(tab)
        for _, f in ipairs((NS.UI.ddDrawn or {}).folds or {}) do
            if flipped[f.key] ~= nil and (f.open and true or false) ~= flipped[f.key] then
                kept = false; bad[#bad + 1] = f.key
            end
        end
    end
    check(("%s: every fold is as the player left it after a /reload"):format(scene), kept, table.concat(bad, ","))

    -- addition A: every cast-rate fold open, then no timeline spell is listed
    for _, k in ipairs({ "dd.exec.above", "dd.exec.inside", "dd.exec.notcompared" }) do NS.T.SetFold(k, true) end
    draw("EXECUTION")
    local D = NS.UI.execDrawn or { rows = {} }
    local rot = NS.RotationDiff() or {}
    local listed = {}
    for _, r in ipairs(D.rows or {}) do listed[r.id] = true end
    for _, r in ipairs((NS.UI.ddDrawn or {}).below or {}) do listed[type(r) == "table" and r.id or r] = true end
    local onTl, shown = 0, {}
    for _, r in ipairs(rot.ratesAll or {}) do
        if NS.ExecutionGroupOf(r, true) == "timeline" then
            onTl = onTl + 1
            if listed[r.id] then shown[#shown + 1] = tostring(r.id) end
        end
    end
    check(("%s: no timeline spell in a cast-rate list (%d on the timeline)"):format(scene, onTl),
        #shown == 0, table.concat(shown, ","))
    -- and a spell on the page, given its own row on the cooldown timeline
    -- (the build's prof.cdRows, as the reference writes it), leaves every
    -- list, through the real path (NS.TimelineIds, r.timeline, the group)
    local victim
    for _, r in ipairs(rot.ratesAll or {}) do
        if listed[r.id] and not r.timeline then victim = r; break end
    end
    local prof = NS.MyProfile and NS.MyProfile()
    if victim and type(prof) == "table" then
        local vid = victim.id
        local was = prof.cdRows
        local rows = {}
        for _, e in ipairs(type(was) == "table" and was or {}) do rows[#rows + 1] = e end
        rows[#rows + 1] = { vid }
        prof.cdRows = rows
        draw("EXECUTION")
        local still = false
        for _, r in ipairs((NS.UI.execDrawn or { rows = {} }).rows or {}) do if r.id == vid then still = true end end
        for _, r in ipairs((NS.UI.ddDrawn or {}).below or {}) do
            if (type(r) == "table" and r.id or r) == vid then still = true end
        end
        local marked = false
        for _, r in ipairs((NS.RotationDiff() or {}).ratesAll or {}) do
            if r.id == vid and NS.ExecutionGroupOf(r, true) == "timeline" then marked = true end
        end
        prof.cdRows = was
        timelineSeen = timelineSeen + (marked and 1 or 0)
        check(("%s: a spell given a timeline row leaves every cast-rate list"):format(scene),
            marked and not still, tostring(vid) .. (marked and " still listed" or " not marked"))
    else
        check(("%s: a drawn rate row and a profile to plant on (fixture sanity)"):format(scene), false)
    end
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end
check("the planted timeline rows were really judged on the timeline (not empty)", timelineSeen == 3, timelineSeen)

-- ================================================================
-- FOLLOW-UP 1 TO THE CLEANUP (owner, Dec 26): the removed Casting blocks
-- that carried a finding are back as folds, each drawn only when it has a
-- finding for the pull, the finding its one-line summary. Each is planted
-- with a finding (it appears, after the last section, with that summary)
-- and without one (it is gone), on the made-up healer, DPS and tank.
-- ================================================================
local function copy(t) local c = {}; for k, v in pairs(t or {}) do c[k] = v end; return c end
-- Execution drawn on a patched diff (and, when given, a patched
-- NS.BurstDrift: a pair table, or false for none); returns its folds by key
local function drawExec(patch, burst)
    local rd, bd = NS.RotationDiff, NS.BurstDrift
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = copy(d)
        c.scores = copy(d.scores)
        if patch then patch(c) end
        return c, w
    end
    if burst ~= nil then NS.BurstDrift = function() return burst or nil end end
    draw("EXECUTION")
    NS.RotationDiff, NS.BurstDrift = rd, bd
    local by = {}
    for _, f in ipairs((NS.UI.ddDrawn or {}).folds or {}) do by[f.key] = f end
    return by, NS.UI.ddDrawn or { sections = {} }
end
local function secY(dd, q)
    for _, s in ipairs(dd.sections or {}) do if s.question == Q[q] then return s.y end end
end
local FOLLOWS = { { aName = "Alpha", bName = "Beta", aID = 1, bID = 2, theirs = 80, mine = 20, myN = 5 } }
local DIVERGES = { { theirName = "Alpha", yourName = "Beta", theirID = 1, agree = 7 } }
local MATCHES = { { theirName = "Alpha", yourName = "Alpha", theirID = 1, agree = 7, same = true } }
local PAIR = { a = 1, b = 2, at = 30, apart = 40, limit = 12, diffID = 16 }
local MIT_ID = 132403
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    realPrint("the brought-back folds, " .. scene)
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    HindsightCharDB.folds = nil
    local last = EXEC[scene][#EXEC[scene]]
    -- what you cast after what: a follow-up 60 points under top players'
    local f, dd = drawExec(function(c) c.castSamples = math.max(10, tonumber(c.castSamples) or 0); c.follows = FOLLOWS end)
    local sf = f["dd.exec.sequences"]
    check(scene .. ": a follow-up gap: \"What you cast after what\", its summary the finding",
        sf and sf.summary == "After Alpha, top players cast Beta next 80% of the time. You: 20%.", sf and sf.summary)
    check(scene .. ": and it sits after the last section", sf and secY(dd, last) and sf.y < secY(dd, last))
    f = drawExec(function(c) c.follows = {} end)
    check(scene .. ": no follow-up gap: no sequence fold", f["dd.exec.sequences"] == nil)
    -- the opener: where it first differs; never a healer's
    f = drawExec(function(c) c.opener = DIVERGES; c.samples = 20 end)
    local of = f["dd.exec.opener"]
    if scene == "healer" then
        check(scene .. ": a healer has no opener fold, even with a difference", of == nil)
    else
        check(scene .. ": an opener that differs: the fold, NS.OpenerLine's words",
            of and of.summary == NS.OpenerLine(DIVERGES, 20) and of.summary:find("^Your first cast differs") ~= nil,
            of and of.summary)
    end
    f = drawExec(function(c) c.opener = MATCHES; c.samples = 20 end)
    check(scene .. ": an opener that matches: no opener fold", f["dd.exec.opener"] == nil)
    -- burst cooldowns together: damage dealers only
    f = drawExec(nil, PAIR)
    local bf = f["dd.exec.burst"]
    if scene == "dps" then
        check(scene .. ": a burst pair pressed apart: the fold, Focus's proof",
            bf and bf.summary:find("Yours were 40 s apart.", 1, true) ~= nil, bf and bf.summary)
    else
        check(scene .. ": not a damage dealer: no burst fold", bf == nil)
    end
    f = drawExec(nil, false)
    check(scene .. ": no burst pair apart: no burst fold", f["dd.exec.burst"] == nil)
    -- cast volume: a whole cast under the reference
    f = drawExec(function(c)
        c.scores.uptime = { value = 66, mine = "20.0", theirs = "30.0", mins = 5, unit = "comparable casts/min", samples = 20 }
    end)
    local vf = f["dd.exec.volume"]
    if scene == "healer" then
        check(scene .. ": a healer has no cast volume fold", vf == nil)
    else
        check(scene .. ": cast volume under top players': the fold",
            vf and vf.summary == "You cast 20.0 comparable spells a minute; top players' typical rates add up to 30.0.",
            vf and vf.summary)
    end
    f = drawExec(function(c)
        c.scores.uptime = { value = 100, mine = "30.0", theirs = "30.0", mins = 5, unit = "comparable casts/min", samples = 20 }
    end)
    check(scene .. ": cast volume level with theirs: no fold", f["dd.exec.volume"] == nil)
    -- a tank's self-healing and mitigation card
    f = drawExec(function(c)
        c.scores.selfHealing = { value = 50, mine = "10%", theirs = "20%", samples = 12 }
        c.scores.mitigation = { value = 66, mine = "40%", theirs = "60%", samples = 12,
            extra = "from your presses over 250s", buttons = { { id = MIT_ID, mine = 0.4, ref = 0.6, value = 66 } } }
    end)
    local hf, mf = f["dd.exec.selfheal"], f["dd.exec.mitigation"]
    if scene == "tank" then
        check(scene .. ": self-healing under top tanks': the fold",
            hf and hf.summary == "You healed back 10% of the damage you took; top tanks 20%.", hf and hf.summary)
        check(scene .. ": the mitigation card's rest: folded under section 2", mf and secY(dd, "mitigation")
            and mf.y < secY(dd, "mitigation") and mf.y > secY(dd, "casting")
            and mf.summary:find("up 40% of the time; top tanks typically 60%.", 1, true) ~= nil, mf and mf.summary)
    else
        check(scene .. ": not a tank: no self-healing or mitigation fold", hf == nil and mf == nil)
    end
    f = drawExec(function(c)
        c.scores.selfHealing = { value = 100, mine = "20%", theirs = "20%", samples = 12 }
        c.scores.mitigation = { value = 100, mine = "60%", theirs = "60%", samples = 12,
            buttons = { { id = MIT_ID, mine = 0.6, ref = 0.6, value = 100 } } }
    end)
    check(scene .. ": level with top tanks: no self-healing or mitigation fold",
        f["dd.exec.selfheal"] == nil and f["dd.exec.mitigation"] == nil)
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

-- ================================================================
-- FOLLOW-UP 2: FOCUS AND DEEP DIVE NEVER DISAGREE. On a pull Focus doesn't
-- compare (a Heroic pull, top players' data Mythic, the benchmark off),
-- Casting's chip in Deep dive is Focus's casting chip, "Not compared yet";
-- its answer is Focus's line; no row is below, above or inside.
-- ================================================================
local function heroic(c) c.difficultyID = 15; c.refDifficultyID = 16; c.refDifficulty = "Mythic" end
local function onPatched(patch, fn)
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = copy(d)
        patch(c)
        return c, w
    end
    local ok, err = pcall(fn)
    NS.RotationDiff = rd
    if not ok then realPrint("  error: " .. tostring(err)) end
end
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    realPrint("a pull Focus doesn't compare, " .. scene)
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    local n = (scene == "tank") and 3 or 1
    for _, case in ipairs({ { "Heroic, the benchmark off", heroic },
                            { "9 top players' logs", function(c) c.castSamples = 9 end } }) do
        onPatched(case[2], function()
            HindsightCharDB.view = "focus"
            draw("EXECUTION")
            local qb = NS.UI.quickParts and NS.UI.quickParts.blocks and NS.UI.quickParts.blocks[n]
            local focusChip = qb and qb.chip and qb.chip.txt and plain(qb.chip.txt.__text) or nil
            local b = NS.UI.board and NS.UI.board.blocks and NS.UI.board.blocks[n]
            local focusLine = b and b.line and NS.CoachRichText and plain(NS.CoachRichText(b.line)) or nil
            HindsightCharDB.view = "deep"
            draw("EXECUTION")
            local sec
            for _, s in ipairs((NS.UI.ddDrawn or {}).sections or {}) do if s.question == Q.casting then sec = s end end
            local judged = 0
            for _, r in ipairs((NS.UI.execDrawn or {}).rows or {}) do
                if r.group == "below" or r.group == "above" or r.group == "inside" then judged = judged + 1 end
            end
            check(("%s, %s: Focus says \"Not compared yet\""):format(scene, case[1]), focusChip == "Not compared yet", focusChip)
            check(("%s, %s: Deep dive's Casting chip is Focus's"):format(scene, case[1]),
                sec and sec.chip == focusChip, sec and sec.chip)
            check(("%s, %s: no row below, above or inside"):format(scene, case[1]),
                judged == 0 and #((NS.UI.ddDrawn or {}).below or {}) == 0, judged)
            if case[2] == heroic then
                check(("%s, %s: the answer is Focus's line"):format(scene, case[1]),
                    sec and focusLine and plain(sec.answer) == focusLine .. (focusLine:find("[%.!?]$") and "" or "."),
                    sec and sec.answer)
            end
        end)
    end
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end
HindsightCharDB.view = "deep"

-- ================================================================
-- THE OWNER'S IN-GAME REVIEW OF cd1916b (Ula'tek, Preservation)
-- ================================================================
-- 1. Every chip has visible text. Deep dive's chips drew as empty pills:
-- T.Tag never anchored its own text, and a font string with no anchor is
-- never drawn (Focus's callers anchor theirs). For every shown chip on
-- every Deep dive page (the section chips, Every pull's "Counted", the
-- plan's times): its text is shown, not empty, anchored, and the pill is
-- wider than its padding. The stub records anchors (sweepstub __anch).
local function chipsOnPage()
    local out = {}
    for _, w in ipairs(S.widgets) do
        if rawget(w, "hindsightTag") and w.__shown and w.__parent == NS.UI.content then out[#out + 1] = w end
    end
    return out
end
local chipSeen, chipWords = 0, {}
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    realPrint("every chip has visible text, " .. scene)
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    for _, tab in ipairs(TABS) do
        draw(tab)
        local bad = {}
        local chips = chipsOnPage()
        for _, w in ipairs(chips) do
            local tx = w.txt
            local text = tx and plain(tx.__text) or ""
            local ok = tx and tx.__shown and text ~= "" and rawget(tx, "__anch") ~= nil
                and (w.__w or 0) > 2 * NS.T.TAG_PAD
            if ok then chipSeen = chipSeen + 1; chipWords[text] = true
            else bad[#bad + 1] = (text ~= "" and text or "(empty)") .. (tx and rawget(tx, "__anch") and "" or " unanchored") end
        end
        -- each section's chip is one of them, with its words
        local missing = {}
        for _, s in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
            if s.chip and s.chip ~= "" then
                local found = false
                for _, w in ipairs(chips) do if w.txt and plain(w.txt.__text) == s.chip then found = true end end
                if not found then missing[#missing + 1] = s.chip end
            end
        end
        check(("%s: %s: every chip shows its text (%d)"):format(scene, tab, #chips), #bad == 0 and #missing == 0,
            table.concat(bad, ", ") .. (#missing > 0 and (" / not drawn: " .. table.concat(missing, ", ")) or ""))
    end
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end
check("chips were drawn and read (fixture sanity)", chipSeen >= 10, chipSeen)
check("Every pull's \"Counted\" tag is among them", chipWords["Counted"] == true)

-- 10. "Not compared, and why" lists only what the player can press, and
-- counts what it lists; a consumable never reads "you don't have it"
local NC_PLANT = function(c)
    c.notDecisions = { { id = 90001, name = "Echo Spell", kind = "echo", withName = "Main Spell" },
                       { id = 90002, name = "Proc Spell" } }
    c.otherTree = { { id = 90003, name = "Fires Alone", proc = true },
                    { id = 90004, name = "Other Tree Spell" },
                    { id = 90005, name = "Some Potion", consumable = true },
                    { id = 90006, name = "Counted Potion", consumable = true, users = 4 } }
    c.refDroppedIds = { 90007 }
end
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    realPrint("not compared, and why, " .. scene)
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    NS.T.SetFold("dd.exec.notcompared", true)
    local f, dd = drawExec(NC_PLANT)
    local items = dd.notCompared or {}
    local tags, byName = {}, {}
    for _, it in ipairs(items) do tags[it.tag] = (tags[it.tag] or 0) + 1; byName[it.name] = it.tag end
    local rows = 0
    for _, w in ipairs(S.widgets) do if w.__shown and rawget(w, "hindsightNotCompared") then rows = rows + 1 end end
    check(scene .. ": no row reads \"fires by itself\" or \"logged with another cast\"",
        not tags["fires by itself"] and not tags["logged with another cast"], table.concat((function()
            local t = {}; for k in pairs(tags) do t[#t + 1] = k end; return t end)(), ", "))
    local left = {}
    for _, it in ipairs(dd.ncLeftOut or {}) do left[it.name] = true end
    check(scene .. ": the echo, the procs and the dropped ability are left out",
        left["Echo Spell"] and left["Proc Spell"] and left["Fires Alone"] and #(dd.ncLeftOut or {}) >= 4)
    local nf = f["dd.exec.notcompared"]
    local sum = 0
    for n in tostring(nf and nf.summary or ""):gmatch("(%d+) [^,]+") do sum = sum + tonumber(n) end
    check(scene .. ": the fold counts what it shows: its count, its rows and its summary agree",
        nf and nf.count == #items and rows == #items and sum == #items,
        (nf and nf.count or "-") .. " / " .. rows .. " / " .. sum .. " / " .. #items)
    check(scene .. ": a consumable never reads \"you don't have it\"",
        byName["Some Potion"] == "top players vary too much"
        and tostring(byName["Counted Potion"]):match("^4 of %d+ top players use it$") ~= nil
        and byName["Other Tree Spell"] == "you don't have it",
        tostring(byName["Some Potion"]) .. " / " .. tostring(byName["Counted Potion"]))
    -- the reason column fits its longest reason, so none wraps
    local narrow = {}
    for _, w in ipairs(S.widgets) do
        local tag = w.__shown and rawget(w, "hindsightNotCompared")
        if tag and (tonumber(rawget(w, "hindsightReasonW")) or 0) < NS.T.SafeWidth(tag, NS.T.type.body) then
            narrow[#narrow + 1] = tag
        end
    end
    check(scene .. ": every reason fits its column", #narrow == 0, table.concat(narrow, ", "))
    HindsightCharDB.folds = nil
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

-- 11. Deep dive's "below" count always equals Focus's. A below row Focus
-- doesn't judge for the role (here a cooldown counted in uses) is in the
-- fold "Also below, not counted for your role · N", never in the count
local EXTRA = { id = 99001, name = "Planted Cooldown", mine = 0.2, theirs = 0.6, p10 = 0.5, p50 = 0.6, p90 = 0.8,
    n = 20, band = "below", perFight = true, mineUses = 0, theirUses = 1.2, loUses = 1, hiUses = 2, kind = "typical" }
local function compared(extra)
    return function(c)
        c.castSamples = math.max(20, tonumber(c.castSamples) or 0)
        c.shortWindow, c.warnShort, c.warnEncounter, c.belowMaxLevel = nil, nil, nil, nil
        c.identityMismatches, c.suspectedIdentity = nil, nil
        if extra then
            local all = {}
            for _, r in ipairs(c.ratesAll or {}) do all[#all + 1] = r end
            all[#all + 1] = copy(EXTRA)
            c.ratesAll = all
        end
    end
end
local countsSeen = 0
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    realPrint("Focus's below count is Deep dive's, " .. scene)
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    local n = (scene == "tank") and 3 or 1
    for _, extra in ipairs({ false, true }) do
        local what = extra and "with a cooldown below" or "as the scene is"
        onPatched(compared(extra), function()
            HindsightCharDB.view = "focus"
            draw("EXECUTION")
            local qb = NS.UI.quickParts and NS.UI.quickParts.blocks and NS.UI.quickParts.blocks[n]
            local focusChip = qb and qb.chip and qb.chip.txt and plain(qb.chip.txt.__text) or nil
            HindsightCharDB.view = "deep"
            NS.T.SetFold("dd.exec.alsoBelow", false)
            draw("EXECUTION")
            local dd = NS.UI.ddDrawn or {}
            local sec
            for _, s in ipairs(dd.sections or {}) do if s.question == Q.casting then sec = s end end
            check(("%s, %s: Deep dive's Casting chip is Focus's (%s)"):format(scene, what, tostring(focusChip)),
                sec and focusChip and sec.chip == focusChip, sec and sec.chip)
            if focusChip and focusChip ~= "Not compared yet" then countsSeen = countsSeen + 1 end
            local rot = NS.RotationDiff() or {}
            local g = NS.ExecutionGroups(rot)
            local also = dd.alsoBelow or {}
            check(("%s, %s: the counted rows and the fold make up every row below"):format(scene, what),
                #(dd.below or {}) + #also == #(g.below or {}), #(dd.below or {}) .. " + " .. #also .. " vs " .. #(g.below or {}))
            local inAlso, inBelow = false, false
            for _, id in ipairs(also) do if id == EXTRA.id then inAlso = true end end
            for _, id in ipairs(dd.below or {}) do if id == EXTRA.id then inBelow = true end end
            local fold
            for _, fo in ipairs(dd.folds or {}) do if fo.key == "dd.exec.alsoBelow" then fold = fo end end
            if extra then
                check(("%s, %s: it is in \"Also below, not counted for your role\", not counted"):format(scene, what),
                    inAlso and not inBelow and fold and fold.title == "Also below, not counted for your role"
                    and fold.count == #also, fold and fold.count)
            else
                check(("%s, %s: the fold only when there is such a row"):format(scene, what),
                    (#also == 0) == (fold == nil))
            end
        end)
    end
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end
check("Focus compared the pulls checked (fixture sanity)", countsSeen >= 3, countsSeen)
HindsightCharDB.view = "deep"
HindsightCharDB.folds = nil

print = realPrint
print(failed == 0 and "harness_deepdive: all passed"
    or ("harness_deepdive: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
