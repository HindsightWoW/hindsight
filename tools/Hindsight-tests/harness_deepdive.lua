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
    missing = "Which talents are you missing?",
    tree = "Your tree against theirs",
    build = "Want to try a top player's build?",
    killed = "What killed you before the pull was lost?",
    lastDeath = "Your last death that counted: could you have lived?",
    defend = "When do top players defend on this boss?",
}
local PAGES = {
    OVERVIEW = { "further", "pulls" },
    BUILD = { "missing", "tree", "build" },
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

print = realPrint
print(failed == 0 and "harness_deepdive: all passed"
    or ("harness_deepdive: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
