-- harness_execwording.lua
--
-- 1.10.3 A8 AND A9 (ruling 2026-11-15, sections 5, 8 and 10): THE
-- EXECUTION TAB'S CARRIED ITEMS AND WORDING, DRAWN.
--
-- A8, carried from 7.5:
--   * a NOT MATCHED group: its own named group inside "Not compared, and
--     why"; its header never says "too few" (1.10.2 drew an identity row
--     under "NO RANGE · TOO FEW PLAYERS");
--   * Twin Flame named once: a name in the proc note is absent from the
--     other-tree note (1.10.2 named it in both, under two ids);
--   * the sequence 10-log floor: 9 logs gives "Too few logs to say (9)"
--     and no rows (1.10.2 drew the rows).
-- A9, wording:
--   * "Not compared, and why": its count equals the items it names;
--   * "Healing done" names its window ("over the whole pull, m:ss");
--   * the cooldown fold's line is section 8 row 9's, word for word;
--   * no `action` string is drawn on the tab, the lead included.
-- These cases live here, not in harness_wording.lua, so they do not
-- collide with Builder B's B7 cases there.
-- Mutations that must fail: the group title "No range · too few"; the
-- name de-duplication removed; the 10-log floor removed; the fold count
-- off by one; the healing window dropped; the cooldown line changed.

dofile("sweepstub.lua")
-- Release 1, task 9: this harness pins the 1.10.4 Execution or Build tab,
-- which Deep dive draws unchanged; Quick Wins in Focus is harness_quickwins'.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
local realPrint = print
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
print = function() end
NS.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
NS.Refresh = function() end

local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
-- UPDATED (Deep dive cleanup, Dec 26): Deep dive's folds are the dd.exec.* keys
local KEYS = { "exec.inside", "exec.cooldowns", "exec.fight", "exec.sequences", "exec.notcompared",
    "dd.exec.above", "dd.exec.inside", "dd.exec.notcompared", "dd.exec.own", "dd.exec.ownNone",
    -- follow-up 1: the brought-back folds
    "dd.exec.sequences", "dd.exec.opener", "dd.exec.burst", "dd.exec.volume", "dd.exec.selfheal", "dd.exec.mitigation" }
local function openAll(v) if not NS.T.SetFold then return end for _, k in ipairs(KEYS) do NS.T.SetFold(k, v) end end
-- draw Execution on a demo scene, with the diff patched; returns the
-- drawn text (one line per FontString) and the tab's per-draw record
local function drawWith(scene, patch)
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        if patch then patch(c) end
        return c, w
    end
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if NS.InvalidateDiff then NS.InvalidateDiff("execwording") end
    NS.activeTab = "EXECUTION"
    local ok, err = pcall(NS.RefreshInner)
    if not ok then realPrint("  draw error: " .. tostring(err)) end
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then t[#t + 1] = plain(w.__text) end
    end
    NS.RotationDiff = rd
    local D = NS.UI.execDrawn or { rows = {}, folds = {}, groups = {} }
    pcall(SlashCmdList.HINDSIGHT, "demo off")
    return "\n" .. table.concat(t, "\n") .. "\n", D
end
local function fold(D, key)
    for _, f in ipairs(D.folds or {}) do if f.key == key then return f end end
    -- Deep dive's folds are recorded on the page (UI.ddDrawn), under dd.*
    for _, f in ipairs((NS.UI.ddDrawn or {}).folds or {}) do
        if f.key == "dd." .. key then return f end
    end
end
-- every "?" line on the page: the explanations that left the page
local function helpText()
    local t = {}
    for _, s in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
        for _, l in ipairs(s.help or {}) do t[#t + 1] = plain(l) end
    end
    return "\n" .. table.concat(t, "\n") .. "\n"
end

realPrint("A8: a NOT MATCHED group, never 'too few'")
openAll(true)
do
    local t, D = drawWith("healer", function(c)
        local rows = {}
        for _, r in ipairs(c.ratesAll or {}) do rows[#rows + 1] = r end
        rows[#rows + 1] = { id = 9001, name = "Earthquake", mine = 0.2, theirs = 1.3, p10 = 0.8, p50 = 1.3,
                            p90 = 1.9, n = 20, band = "below", identity = true, kind = "typical" }
        c.ratesAll = rows
    end)
    -- UPDATED (Deep dive cleanup): no group heads in "Not compared, and
    -- why"; each row carries its reason tag, here "not matched"
    local head = t:match("\nEarthquake\nyou [^\n]*\n(not matched)\n")
    check("the identity row's reason is 'not matched'", head ~= nil, head)
    local where
    for _, r in ipairs(D.rows) do if r.id == 9001 then where = r.group end end
    check("drawn in that group, inside 'Not compared, and why'", where == "notMatched", where)
    check("no header on the tab says 'too few' about it", not t:lower():find("too few players", 1, true)
        and not t:find("TOO FEW", 1, true))
    -- REWRITTEN (owner, Dec 22): one decimal at most, "0.2"
    check("the row says 'not matched'", t:find("\nEarthquake\nyou 0.2\nnot matched\n", 1, true) ~= nil)
end

realPrint("A8: Twin Flame named once")
do
    local t, D = drawWith("healer", function(c)
        c.otherTree = { { id = 431443, name = "Twin Flame", proc = true },
                        { id = 431444, name = "Twin Flame" },
                        { id = 7001, name = "Other Tree Spell" } }
        c.notDecisions = {}
    end)
    -- UPDATED (Deep dive cleanup): the fold's notes, word for word, are its
    -- section's "?"; the page draws each spell once, as a row
    local h = helpText()
    local procNote = h:match("\n(Triggered by your other casts rather than pressed: [^\n]*)")
    local otherNote = h:match("\n(Cast by top players and not available to you: [^\n]*)")
    check("the proc note names it", procNote and procNote:find("Twin Flame", 1, true) ~= nil, procNote)
    check("the other-tree note does not name it again", otherNote and not otherNote:find("Twin Flame", 1, true)
        and otherNote:find("Other Tree Spell", 1, true) ~= nil, otherNote)
    -- REWRITTEN (owner's review of cd1916b): a spell that fires by itself
    -- is no row of "Not compared, and why" (the player can't press it); its
    -- note in the "?" is where it is named, once (was: once on the tab)
    local _, n = t:gsub("Twin Flame", "")
    local _, nh = h:gsub("Twin Flame", "")
    check("'Twin Flame' is no row on the tab, and named once in the \"?\"", n == 0 and nh == 1, n .. " + " .. nh)
    -- A9: the fold's count equals the items it names (section 8 row 10)
    local f = fold(D, "exec.notcompared")
    -- UPDATED (Deep dive cleanup): one row a spell, each with its reason
    -- tag; the count is the rows drawn
    local named = 0
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.hindsightNotCompared then named = named + 1 end
    end
    check("A9: 'Not compared, and why' counts what it names", f and f.count == named,
        f and (tostring(f.count) .. " vs " .. named))
    check("A9: and its line adds up to the count", (function()
        local line = t:match("\nNot compared, and why \194\183 %d+\n([^\n]*)") or ""
        local sum = 0
        for k in line:gmatch("(%d+) ") do sum = sum + tonumber(k) end
        return f and sum == f.count, line
    end)())
end

-- REWRITTEN (follow-up 1 to the Deep dive cleanup, Dec 26): "What you
-- cast after what" is back as a fold after the last section, drawn only
-- with a finding. The 10-log floor stays: under it the pull's casting
-- isn't compared (E9), so there is no finding and no fold (before the
-- cleanup the fold said "Too few logs to say (9)"); at 10 the fold and
-- its rows draw, its summary the biggest gap.
realPrint("A8: the sequence 10-log floor")
do
    local follows = { { aName = "Alpha", bName = "Beta", aID = 1, bID = 2, theirs = 80, mine = 20, myN = 5 },
                      { aName = "Beta", bName = "Gamma", aID = 2, bID = 3, theirs = 60, mine = 30, myN = 4 } }
    local t, D = drawWith("healer", function(c) c.castSamples = 9; c.follows = follows end)
    check("9 logs: no sequence fold", fold(D, "exec.sequences") == nil)
    check("and no sequence rows", (D.seq or -1) == 0 and not t:find("after Alpha", 1, true), D.seq)
    t, D = drawWith("healer", function(c) c.castSamples = 10; c.follows = follows end)
    local f = fold(D, "exec.sequences")
    check("10 logs: the fold, counting its rows", f ~= nil and f.count == 2, f and f.count)
    check("its summary is the biggest gap", f and f.summary == "After Alpha, top players cast Beta next 80% of the time. You: 20%.",
        f and f.summary)
    check("10 logs: the rows draw", (D.seq or 0) == 2, D.seq)
end

-- UPDATED (Deep dive cleanup): the line is the brief's, word for word:
-- "Healing done 107.9M, 559K a second. Who you healed and overheal can't be
-- read on this patch." It claims no window, so "over the whole pull" is
-- gone; the meter's own window, when it isn't the pull, is still said.
realPrint("A9: Healing done names its window")
do
    local t = drawWith("healer", function(c) c.overhealUnavailable = true; c.healingDone = 191750000
        c.healingPerSec = 367000; c.duration = 521 end)
    check("'Healing done 191.8M, 367K a second.' and the patch line", t:find(
        "\nHealing done 191.8M, 367K a second. Who you healed and overheal can't be read on this patch.\n", 1, true) ~= nil,
        t:match("\n(Healing done[^\n]*)"))
    -- [F1 1.10.3, in-game 2026-11-17] the per-second figure is the game
    -- meter's, over the meter's own window (total / per second). On the
    -- owner's 7:23 wipe it was 94.75M at 342K a second: 4:37, not 7:23,
    -- so "over the whole pull, 7:23" was false. Claim the pull only when
    -- the two agree; otherwise say what the meter counted.
    t = drawWith("healer", function(c) c.overhealUnavailable = true; c.healingDone = 94750000
        c.healingPerSec = 342000; c.duration = 443 end)
    check("a meter window shorter than the pull: no 'over the whole pull'",
        not t:find("over the whole pull", 1, true), t:match("\n(94[^\n]*)"))
    check("it says what the meter counted, word for word",
        t:find("The game's meter counted 4:37 of this 7:23 pull.", 1, true) ~= nil, t:match("\n(94[^\n]*)"))
    t = drawWith("healer", function(c) c.overhealUnavailable = true; c.healingDone = 94750000
        c.healingPerSec = nil; c.duration = 443 end)
    check("no per-second figure: no window is claimed", not t:find("over the whole pull", 1, true)
        and not t:find("a second", 1, true) and t:find("\nHealing done 94.8M.", 1, true) ~= nil,
        t:match("\n(Healing done[^\n]*)"))
end

-- [A 1.10.4] 14.3 retires the cooldown fold (its rows are inside), so its
-- line is gone with it; the right-hand note under the counts says the unit
realPrint("A9: the cooldown fold's line (section 8 row 9), retired by 14.3")
do
    local t = drawWith("healer")
    check("no cooldown fold line", not t:find("Uses this pull, against top players over the same length of time", 1, true))
    -- UPDATED (Deep dive cleanup): the unit note is in the section's "?"
    check("the unit note stays", helpText():find("\nCasts a minute; a cooldown reads in uses this pull.\n", 1, true) ~= nil)
    check("not 'against a typical kill'", not t:find("typical kill", 1, true))
end

realPrint("A9: no action string on the tab, the lead included")
for _, scene in ipairs({ "dps", "healer", "tank", "dps key" }) do
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    local actions = {}
    for _, f in ipairs((NS.Priorities and NS.Priorities()) or {}) do
        if f.action and f.action ~= "" then actions[#actions + 1] = plain(f.action) end
    end
    pcall(SlashCmdList.HINDSIGHT, "demo off")
    local t, D = drawWith(scene)
    local hit
    for _, a in ipairs(actions) do if t:find(a, 1, true) then hit = a end end
    for _, a in ipairs({ "Copy the reference build", "Worth checking what they buy you",
                         "a place for it in your casting may help" }) do
        if t:find(a, 1, true) then hit = a end
    end
    check(scene .. ": no action string drawn", hit == nil, hit)
    -- UPDATED (Deep dive cleanup): the lead card left the page; a lead is
    -- drawn only as the answer on a pull that isn't compared, and then it
    -- is still one sentence from the closed set
    check(scene .. ": no lead drawn, or one sentence from the closed set", D.lead == nil or (D.lead.template
        and D.lead.template:match("^E%d$") ~= nil), D.lead and D.lead.template)
end
openAll(nil)

-- E8 (ruling 1.3): "I don't know how your casting compares on this pull."
-- followed by THAT CAVEAT'S EXISTING LINE, UNCHANGED: the same line is
-- drawn on the tab as a loud caveat. One case per reason. (A paraphrase
-- such as "You are level 70 and top players' logs are from level 80."
-- is not the tab's line; simulation L2, 81 fixtures.)
-- UPDATED task 10c (owner): the card's title is "Casting isn't compared on
-- this pull" and the caveat is its basis, as E6 and E7. The caveat is still
-- the tab's own line, word for word: drawn on the card as its basis, and
-- above everything as the loud caveat.
realPrint("E8: the card quotes the tab's own caveat line")
local IDK = "Casting isn't compared on this pull"
for _, case in ipairs({
    { "another fight", function(c) c.warnEncounter = "Reference is another fight; you pulled this one." end },
    { "below max level", function(c) c.belowMaxLevel = { level = 70, cap = 80 } end },
    { "identity gap", function(c) c.scores = { identityGap = 0.16 } end },
    { "mixed reference", function(c) c.scores = { blended = true } end },
}) do
    -- UPDATED (Deep dive cleanup): no card. The lead's sentence is section
    -- 2's answer and its caveat, the tab's own line, is drawn word for word
    -- on the line under it, once
    local t, D = drawWith("healer", case[2])
    local lead = D.lead and D.lead.text or ""
    local cav = D.lead and D.lead.basis
    local sec
    for _, s in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
        if s.question == NS.UI.DD_Q.casting then sec = s end
    end
    local drawnBasis = sec and sec.lines and sec.lines[1]
    local n = 0
    if cav and cav ~= "" then
        local at = 1
        while true do
            local i, j = t:find("\n" .. cav .. "\n", at, true)
            if not i then break end
            n, at = n + 1, j
        end
    end
    check(case[1] .. ": E8", D.lead and D.lead.template == "E8", D.lead and D.lead.template)
    check(case[1] .. ": the title is '" .. IDK .. "'", lead == IDK, lead)
    check(case[1] .. ": the answer is that sentence", sec and sec.answer == IDK .. ".", sec and sec.answer)
    check(case[1] .. ": its caveat is the line under the answer, word for word", cav and cav ~= "" and drawnBasis == cav, drawnBasis)
    check(case[1] .. ": and drawn on the tab, word for word", n >= 1, n .. ": " .. tostring(cav))
end

-- NOTHING REMOVED (ruling 1.2, L6): every ability the tab accounts for
-- is named on it. The identity notice counted ("2 spell identities could
-- not be reconciled") and named none, so Raze and Red Moon were placed
-- but never drawn (simulation L6, 72 fixtures; 1.10.2 named none either).
realPrint("L6: the identity notice names what it counts")
do
    local t = drawWith("healer", function(c)
        c.identityMismatches = { { referenceID = 400254, observedID = 33917 },
                                 { referenceID = 1252871, observedID = 1252871 } }
    end)
    local line = t:match("\n(%d+ spell identit[^\n]*)") or ""
    local missing = {}
    for _, id in ipairs({ 400254, 33917, 1252871 }) do
        local nm = NS.SpellName and NS.SpellName(id) or ("Spell " .. id)
        if not line:find(nm, 1, true) then missing[#missing + 1] = nm end
    end
    check("the notice is drawn", line ~= "", line)
    check("and names each ability it counts", #missing == 0, table.concat(missing, ", ") .. " | " .. line)
    -- [A 1.10.4] 14.22: the identity caveats stay on screen (14.14, ruling
    -- 1.2) and name what they count (L6); their widgets, and only theirs
    -- among the notices, carry hindsightIdentity, L14(d)'s one other
    -- exemption. Mutation that must fail: tag a different notice instead.
    local function taggedLine(prefix)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and plain(w.__text):sub(1, #prefix) == prefix
                and (w.hindsightIdentity or (w.__parent and w.__parent.hindsightIdentity)) then return true end
        end
        return false
    end
    check("14.22: the 'could not be reconciled' caveat (plural) carries hindsightIdentity",
        taggedLine("2 spell identities could not be reconciled"))
end
do
    -- drawn again, inspected while on screen (drawWith turns the demo off)
    pcall(SlashCmdList.HINDSIGHT, "demo healer")
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        c.identityMismatches = { { referenceID = 400254, observedID = 33917 } }
        c.suspectedIdentity = { { referenceName = "Ref Spell", referenceRate = 2.0, observedName = "Mine Spell",
                                  observedRate = 2.1, referenceID = 4001, observedID = 4002 } }
        c.otherBuild = "Other Build"
        return c, w
    end
    if NS.InvalidateDiff then NS.InvalidateDiff("14.22") end
    NS.activeTab = "EXECUTION"
    pcall(NS.RefreshInner)
    NS.RotationDiff = rd
    local one, poss, others = false, false, {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            local txt = plain(w.__text)
            local tagged = w.hindsightIdentity or (w.__parent and w.__parent.hindsightIdentity)
            if txt:find("^1 spell identity could not be reconciled") then one = tagged and true or false
            elseif txt:find("^Possible identity difference") then poss = tagged and true or false
            elseif tagged then others[#others + 1] = txt:sub(1, 40) end
        end
    end
    check("14.22: the 'could not be reconciled' caveat (singular) carries hindsightIdentity", one)
    check("14.22: the 'Possible identity difference' caveat carries hindsightIdentity", poss)
    check("14.22: no other widget on the tab carries it", #others == 0, table.concat(others, " | "))
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

-- the same for abilities excluded as not pressed (Twin Flame on fixture
-- 1714-p03-1468-1): the notice counted them and named none
realPrint("L6: the excluded-abilities notice names what it counts")
do
    -- [A 1.10.4] 14.14: the notice is an item of "Not compared, and why"
    -- (open here), and a name another note in the fold already gives is
    -- not given again: the ability is named on the tab exactly once
    openAll(true)
    -- UPDATED (Deep dive cleanup): the notice is the fold's note, in its
    -- section's "?", word for word; the ability is a row of the fold
    local t = drawWith("healer", function(c) c.refDropped = 1; c.refDroppedIds = { 1265991 }; c.otherTree = nil end)
    local line = helpText():match("\n(1 ability in [^\n]*)") or ""
    local nm = NS.SpellName and NS.SpellName(1265991) or "Spell 1265991"
    check("the notice is in the fold's \"?\"", line ~= "", line)
    check("and names the ability", line:find(nm, 1, true) ~= nil, line)
    -- REWRITTEN (owner's review of cd1916b): it fires by itself, so the
    -- fold leaves it out and doesn't count it (was: a row tagged "fires by
    -- itself")
    local left = false
    for _, it in ipairs((NS.UI.ddDrawn or {}).ncLeftOut or {}) do if it.name == nm then left = true end end
    check("and the fold leaves it out, uncounted: you can't press it", left and not t:find("\nfires by itself\n", 1, true)
        and not t:find("\n" .. nm .. "\n", 1, true))
    t = drawWith("healer", function(c) c.refDropped = 1; c.refDroppedIds = { 1265991 }
        c.otherTree = { { id = 1265991, name = nm, proc = true } } end)
    local esc = nm:gsub("%p", "%%%0")
    local _, n = t:gsub(esc, "")
    local _, nh = helpText():gsub(esc, "")
    check("named once when another note gives it too (14.14): in the \"?\", never as a row", n == 0 and nh == 1, n .. " + " .. nh)
end

-- [A 1.10.4] 14.6 (judge-plan 14.6): ONE FORMAT PER UNIT. "you 0.0" beside
-- "typical 0.71", "you 9.29" beside "typical 12.8": NS.FmtRate trimmed a
-- trailing zero and dropped to one decimal from 10 up. Per-minute figures
-- are now always "%.2f"; per-use rows read "you {n} use(s)" and "typical
-- {m} uses" ("%.1f"). Mutation that must fail: restore the trim.
realPrint("14.6: decimals, one format per unit")
openAll(true)
do
    local t = drawWith("healer", function(c)
        c.rates = {}
        c.ratesAll = {
            { id = 358733, name = "Glide", mine = 0, theirs = 0.71, p50 = 0.71, p10 = 0.3, p90 = 1.2, n = 20,
              band = "below", kind = "situational" },
            { id = 364343, name = "Echo", mine = 12.0, theirs = 12.8, p50 = 12.8, p10 = 11.4, p90 = 14.4, n = 20,
              band = "within", kind = "typical" },
            { id = 374968, name = "Time Spiral", mine = 1 / 7.2, theirs = 1.4 / 7.2, p10 = 1 / 7.2, p90 = 2 / 7.2,
              n = 20, perFight = true, mineUses = 1, theirUses = 1.4, loUses = 1, hiUses = 2, band = "within",
              kind = "typical" },
        }
        c.ratesClean = true; c.castSamples = 20; c.window = 432; c.windowKind = "pull"; c.kind = "boss"
        c.difficultyID, c.refDifficultyID, c.refDifficulty = 16, 16, "Mythic"
        c.shortWindow, c.warnShort, c.warnEncounter, c.belowMaxLevel = nil, nil, nil, nil
        c.scores = {}
    end)
    -- REWRITTEN (owner, Dec 22): one decimal at most on every screen; still
    -- one format per unit, never trimmed ("0.0", "12.0")
    check("14.6: Glide, 0 casts, reads 'you 0.0'", t:find("\nGlide\nyou 0.0\n", 1, true) ~= nil,
        t:match("\nGlide\n([^\n]*)"))
    check("14.6: Echo reads 'typical 12.8'", t:find("\ntypical 12.8\n", 1, true) ~= nil, t:match("\nEcho\n[^\n]*\n([^\n]*)"))
    check("14.6: and '8 in 10: 11.4 to 14.4'", t:find("\n8 in 10: 11.4 to 14.4\n", 1, true) ~= nil)
    check("14.6: Echo's own figure reads 'you 12.0'", t:find("\nEcho\nyou 12.0\n", 1, true) ~= nil)
    check("14.6: Time Spiral reads 'typical 1.4 uses'", t:find("\ntypical 1.4 uses\n", 1, true) ~= nil,
        t:match("\nTime Spiral\n[^\n]*\n([^\n]*)"))
    check("14.6: and 'you 1 use'", t:find("\nTime Spiral\nyou 1 use\n", 1, true) ~= nil)
    check("14.6: NS.FmtRate is one decimal always, half up", NS.FmtRate(0) == "0.0" and NS.FmtRate(1.8) == "1.8"
        and NS.FmtRate(12.8) == "12.8" and NS.FmtRate(0.7) == "0.7" and NS.FmtRate(0.25) == "0.3"
        and NS.FmtRate(2.94) == "2.9",
        NS.FmtRate(0) .. " " .. NS.FmtRate(1.8) .. " " .. NS.FmtRate(12.8) .. " " .. NS.FmtRate(0.7))
end

print = realPrint
print(failed == 0 and "harness_execwording: PASS" or ("harness_execwording: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
