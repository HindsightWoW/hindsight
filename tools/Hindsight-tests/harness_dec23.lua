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
--      and the before-pull list show no press; "Ready: not known" only
--      when they can't decide it
--   3. top players press a personal defensive on this boss and you didn't:
--      said in Stay Alive's Focus and Deep dive
--   4. the timeline draws Stasis presses in "Other cooldowns", whatever
--      kind of row top players' Stasis is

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
    check("pressed earlier in the pull: still \"Ready: not known\"", m and m.sub == "Ready: not known", m and m.sub)

    NS.SelectedPull = function() return pull({ 10 }, { 361469 }, { -20 }, { SCALES }) end
    m = NS.CoachMainDefensive(death())
    check("pressed in the 40 s before the pull: \"Ready: not known\"", m and m.sub == "Ready: not known", m and m.sub)

    NS.SelectedPull = function() return pull({ 10, 150 }, { 361469, SCALES }) end
    m = NS.CoachMainDefensive(death())
    check("a press after the death doesn't count: \"Was ready\"", m and m.what == "Was ready", m and m.what)

    NS.SelectedPull = function() return pull({ 10 }, { 361469 }) end
    m = NS.CoachMainDefensive(death(60))
    check("a death on another pull (casts not saved): \"Ready: not known\"", m and m.sub == "Ready: not known", m and m.sub)

    NS.SelectedPull = function() local p = pull({}, {}); p.castAt = nil; return p end
    m = NS.CoachMainDefensive(death())
    check("no casts saved: \"Ready: not known\"", m and m.sub == "Ready: not known", m and m.sub)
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
    local LINE = "Top players press " .. NAME .. " 1 to 2 times on this boss. You didn't press it."
    local u = NS.CoachDefensiveUses()
    check("the defensive, 1 to 2 times", u and u.sid == SID and u.lo == 1 and u.hi == 2)
    check("the line, word for word", u and NS.CoachRichText(u.line) == LINE, u and NS.CoachRichText(u.line))
    row.loUses, row.hiUses = 1, 1
    u = NS.CoachDefensiveUses()
    check("1 to 1 reads \"once\"", u and NS.CoachRichText(u.line)
        == "Top players press " .. NAME .. " once on this boss. You didn't press it.", u and NS.CoachRichText(u.line))
    row.loUses, row.hiUses = 1.23, 1.95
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
    check("Deep dive's Stay Alive says it", deep:find(LINE, 1, true) ~= nil)
    HindsightCharDB.view = "focus"

    stubPull(nil)
    check("a pull you didn't die on: not said", NS.CoachDefensiveUses() == nil)
    NS.SelectedPull, NS.ExecutionGroups = realSP, realEG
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

P.done("harness_dec23")
