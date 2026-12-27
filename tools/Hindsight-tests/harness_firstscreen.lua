-- harness_firstscreen.lua
--
-- RULING 006, L1 and L3: WHAT A PLAYER SEES WITHOUT SCROLLING.
--
-- The window opens at 1420 x 830; the scroll area under the header is
-- 830 - 72 - 16 = 742 px. On 1.10.0 Execution's CASTING section sat at
-- 1036 px, under a ~560 px rate table, so the casting gaps (and ruling
-- 005's X1 line) were about 1.4 screens down. This pins, for the four
-- frozen demo scenes, best case and worst case (three Execution
-- findings, the hero banner and the wrong-encounter warning):
--   * Execution's order: findings, WHEN IT SLIPPED, THE EVIDENCE,
--     CASTING GAPS (healers: OVERHEAL/HEALING, CASTING PATTERN), then
--     OPENER, CAST RATES, SEQUENCE PATTERNS;
--   * the CASTING GAPS header and its two rows end above 742 px;
--   * loud caveats are drawn text on the tab, not tooltips;
--   * the other tabs' first screens hold what 006 pinned;
--   * nothing was removed: every 1.10.0 section is still drawn, under
--     its 1.10.1 name.

dofile("sweepstub.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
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

local VIEW = 742
local HDR = {}
local realSH = NS.T.SectionHeader
NS.T.SectionHeader = function(parent, text, ...)
    local h = realSH(parent, text, ...)
    HDR[#HDR + 1] = h
    return h
end
local function plain(t)
    return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function draw(tab)
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    NS.activeTab = tab
    local ok, err = pcall(NS.RefreshInner)
    if not ok then realPrint("  draw error: " .. tostring(err)) end
    local hs = {}
    -- 1.10.3 (B): the shared lead card and folds are sections too
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.__y and (w.hsTag == "leadcard" or w.hsTag == "fold") then
            local lbl = w.hsTag == "leadcard" and plain(w.label and w.label.__text)
                or plain(w.title and w.title.__text)
            if lbl ~= "" then hs[#hs + 1] = { text = lbl, y = -w.__y, h = w.__h, tag = w.hsTag } end
        end
    end
    for _, h in ipairs(HDR) do
        if h.__shown and h.__y and h.text and h.text.__text ~= "" then
            hs[#hs + 1] = { text = plain(h.text.__text), y = -h.__y }
        end
    end
    table.sort(hs, function(a, b) return a.y < b.y end)
    local texts = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            texts[#texts + 1] = plain(w.__text)
        end
    end
    return hs, table.concat(texts, "\n")
end
local function find(hs, prefix)
    for i, h in ipairs(hs) do
        if h.text:sub(1, #prefix) == prefix then return i, h end
    end
end

-- ---- worst case -----------------------------------------------------
local saved = {}
local function worst(on)
    if on then
        saved.hp, saved.rd, saved.pr = NS.HeroProfile, NS.RotationDiff, NS.Priorities
        NS.HeroProfile = function(...)
            local p, k, h = saved.hp(...)
            return p, k, { mode = "unsegmented", name = h and h.name }
        end
        NS.RotationDiff = function(...)
            local d, why = saved.rd(...)
            if type(d) ~= "table" then return d, why end
            local c = {}
            for k, v in pairs(d) do c[k] = v end
            c.warnEncounter = "Reference is another fight; you pulled this one."
            return c, why
        end
        NS.Priorities = function(...)
            local all = saved.pr(...) or {}
            local out, base = {}, nil
            for _, f in ipairs(all) do
                if f.area == "EXECUTION" then base = base or f end
                out[#out + 1] = f
            end
            -- The demo scene may raise no Execution finding at all: on
            -- the 2026-10-17 reference the dps scene's pull sits inside
            -- every range, so there was nothing to copy and the "worst
            -- case" drew none (CASTING GAPS at 288 px). The worst case
            -- must not depend on the data, so build one from a cast the
            -- pull made, shaped like a rate finding (Core.lua).
            if not base then
                local d = saved.rd()
                local r = type(d) == "table" and d.rates and d.rates[1]
                base = { area = "EXECUTION", conf = "medium", kind = "observed",
                         title = (r and r.name) or "Worst case", id = "EXECUTION:worst",
                         spellID = r and r.id, mine = 1, theirs = 2, unit = "/ min",
                         detail = "Worst-case fixture.", action = "Worst-case fixture.",
                         samples = 20, weight = 60 }
                out[#out + 1] = base
            end
            if base then
                local n = 0
                for _, f in ipairs(out) do if f.area == "EXECUTION" then n = n + 1 end end
                for i = n + 1, 3 do
                    local c = {}
                    for k, v in pairs(base) do c[k] = v end
                    c.id, c.title = (base.id or "x") .. ":w" .. i, (base.title or "") .. " " .. i
                    c.conf = "medium"
                    out[#out + 1] = c
                end
            end
            return out
        end
    else
        NS.HeroProfile, NS.RotationDiff, NS.Priorities = saved.hp, saved.rd, saved.pr
    end
end

-- ---- REWRITTEN (Deep dive cleanup, Dec 26) ----------------------------
-- The brief: "Deep dive is the proof behind Focus ... Each section answers
-- one question, and its title is that question ... The main answer fits on
-- the first screen without scrolling." The 1.10.0 section list, ruling
-- 006's Execution order, the lead card, THE EVIDENCE cards, WHEN YOU CAST
-- IT, OPENER and What you cast after what are retired with the page they
-- pinned (the brief's list of what left each page). What stays pinned, on
-- the same scenes, best and worst case:
--   * each page draws the brief's sections, in order, titled by question
--     (a tank's Casting page adds "Is your mitigation up?" as section 2);
--   * the first section's answer ends above 742 px, and nothing is drawn
--     above the first section except Stay Alive's top line;
--   * loud caveats are drawn text on the tab, not tooltips;
--   * no evidence card is drawn.
local Q = NS.UI.DD_Q
local PAGES = {
    EXECUTION = { Q.cooldowns, Q.casting, Q.gaps },
    TANK = { Q.cooldowns, Q.mitigation, Q.casting, Q.gaps },
    OVERVIEW = { Q.further, Q.pulls },
    BUILD = { Q.right, Q.build },     -- the tree is a fold, not a section     -- UPDATED (owner, Dec 27): "Is your build right?"
    SURVIVAL = { Q.killed, Q.lastDeath, Q.defend },
}
local function page(tab, role)
    local d = NS.UI.ddDrawn or { sections = {} }
    local got = {}
    for _, s in ipairs(d.sections or {}) do got[#got + 1] = s.question end
    local want = (tab == "EXECUTION" and role == "TANK") and PAGES.TANK or PAGES[tab]
    return table.concat(got, " | ") == table.concat(want, " | "), table.concat(got, " | "), d
end
local function firstAnswerEnd(d)
    local s = d.sections and d.sections[1]
    return s and s.answerY and (-s.answerY + 20)
end
local function cardsShown()
    local n = 0
    for _, c in ipairs(NS.UI.content.cards or {}) do if c.__shown then n = n + 1 end end
    return n
end

for _, scene in ipairs({ "dps", "healer", "tank", "dps key" }) do
    for _, case in ipairs({ "best", "worst" }) do
        local tag = scene .. ", " .. case .. ": "
        pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
        if case == "worst" then worst(true) end
        local hs, txt = draw("EXECUTION")
        local d0 = NS.UI.ddDrawn or {}
        local okP, got, d = page("EXECUTION", d0.role)
        check(tag .. "Casting: the brief's sections, in order", okP, got)
        local e = firstAnswerEnd(d)
        check(tag .. "Casting: section 1's answer ends above " .. VIEW .. " px", e and e <= VIEW, e)
        local s2 = d.sections and d.sections[2]
        realPrint(("        (%ssection 2 '%s' at %s px)"):format(tag, tostring(s2 and s2.question),
            tostring(s2 and -s2.y)))
        check(tag .. "no lead card, no evidence card", cardsShown() == 0
            and not txt:find("THE SHORT VERSION", 1, true) and not find(hs, "THE EVIDENCE"), cardsShown())
        check(tag .. "no 1.10.0 header names left",
            not find(hs, "CASTS PER MINUTE") and not txt:find("RATES, FOR SHAPE", 1, true))
        if case == "worst" then
            check(tag .. "the wrong-encounter warning is on the tab",
                txt:find("Reference is another fight", 1, true) ~= nil)
            check(tag .. "the hero banner is on the tab",
                txt:find("hero tree", 1, true) ~= nil or txt:find("spec as a whole", 1, true) ~= nil)
        end
        if case == "best" and scene ~= "dps key" then
            for _, tabName in ipairs({ "SURVIVAL", "BUILD", "OVERVIEW" }) do
                draw(tabName)
                local ok2, got2, d2 = page(tabName)
                check(tag .. tabName .. ": the brief's sections, in order", ok2, got2)
                local e2 = firstAnswerEnd(d2)
                check(tag .. tabName .. ": section 1's answer ends above " .. VIEW .. " px", e2 and e2 <= VIEW, e2)
                if tabName == "SURVIVAL" then
                    check(tag .. "SURVIVAL: the top line sits above section 1", d2.top and d2.sections[1]
                        and d2.top.y > d2.sections[1].y, d2.top and d2.top.text)
                end
            end
        end
        if case == "worst" then worst(false) end
        pcall(SlashCmdList.HINDSIGHT, "demo off")
    end
end

-- [A 1.10.3] THE WORST COMPARED CASE (ruling 9.2): every loud caveat that
-- leaves the pull compared, and the all-over note. UPDATED (Deep dive
-- cleanup): the pull stays compared, its below rows are drawn, and section
-- 2's answer is drawn; where it falls is printed, not pinned (the cooldown
-- timeline above it is as tall as the spec's rows).
for _, scene in ipairs({ "healer", "tank" }) do
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    local rd, hp = NS.RotationDiff, NS.HeroProfile
    NS.RotationDiff = function(...)
        local d, why = rd(...)
        if type(d) ~= "table" then return d, why end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        c.otherBuild = "Other Build, a much longer build name than anyone uses"
        c.allOver = "You cast more of every ability compared. A pull with more targets than theirs does that, and this can't see target counts."
        return c, why
    end
    local _, txt = draw("EXECUTION")
    NS.RotationDiff, NS.HeroProfile = rd, hp
    local D = NS.UI.ddDrawn or {}
    local tag = scene .. ", worst compared: "
    local sec
    for _, s in ipairs(D.sections or {}) do if s.question == Q.casting then sec = s end end
    check(tag .. "still compared", D.below ~= nil and sec and sec.answer ~= nil, sec and sec.answer)
    check(tag .. "the other-build caveat is drawn text", txt:find("Recorded on Other Build", 1, true) ~= nil)
    realPrint(("        (%scasting answer at %s px)"):format(tag, tostring(sec and sec.answerY and -sec.answerY)))
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

-- REWRITTEN (follow-up 1 to the Deep dive cleanup, Dec 26): SEQUENCE
-- PATTERNS ("What you cast after what") is back, a fold after the last
-- section, drawn when it has a finding (a follow-up 60 points under top
-- players' here). Checked: it is drawn, below the cast rates (005's N1),
-- and a pull recorded on another build still says so as text on the tab.
pcall(SlashCmdList.HINDSIGHT, "demo dps")
do
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local d, why = rd(...)
        if type(d) ~= "table" then return d, why end
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        c.follows = { { aName = "Alpha", bName = "Beta", aID = 1, bID = 2, theirs = 80, mine = 20, gap = 60 } }
        c.otherBuild = "Other Build"
        return c, why
    end
    local _, txt = draw("EXECUTION")
    NS.RotationDiff = rd
    local sf, cy
    for _, f in ipairs((NS.UI.ddDrawn or {}).folds or {}) do if f.key == "dd.exec.sequences" then sf = f end end
    for _, s in ipairs((NS.UI.ddDrawn or {}).sections or {}) do
        if s.question == NS.UI.DD_Q.casting then cy = s.y end
    end
    check("SEQUENCE PATTERNS is drawn again", sf ~= nil and txt:find("What you cast after what", 1, true) ~= nil)
    check("and sits below CAST RATES", sf and cy and sf.y < cy, (sf and sf.y or "-") .. "/" .. (cy or "-"))
    check("a pull recorded on another build says so as text on the tab",
        txt:find("Recorded on Other Build", 1, true) ~= nil)
end
pcall(SlashCmdList.HINDSIGHT, "demo off")

-- [A 1.10.4] 14.2: THE SPELL MIX CARD IS RETIRED. UPDATED (Deep dive
-- cleanup): THE EVIDENCE cards are retired too, so no card, no caption
-- about adding cards together, and no strip caption: the strip is "Do you
-- stop casting?", explained in its "?".
do
    local function withDiff(scene, patch)
        pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
        local rd = NS.RotationDiff
        NS.RotationDiff = function(...)
            local d, why = rd(...)
            if type(d) ~= "table" then return d, why end
            local c = {}
            for k, v in pairs(d) do c[k] = v end
            if patch then patch(c) end
            return c, why
        end
        local hs, txt = draw("EXECUTION")
        NS.RotationDiff = rd
        return hs, txt
    end
    local hs, txt = withDiff("healer", function(c)
        c.overhealUnavailable = true
        if c.scores then
            local sc = {}
            for k, v in pairs(c.scores) do sc[k] = v end
            sc.overheal = nil
            c.scores = sc
        end
        c.gapRef = c.gapRef and { mine = c.gapRef.mine or 1, withheld = true, unknown = c.gapRef.unknown } or nil
    end)
    check("14.2 healer: no widget reads 'SPELL MIX'", not txt:find("SPELL MIX", 1, true))
    check("14.2 healer: no 'Nothing meaningfully different'", not txt:find("Nothing meaningfully different", 1, true))
    check("14.2 healer: no 'One comparison'", not txt:find("One comparison", 1, true))
    check("14.2 healer: no card, so no THE EVIDENCE header", cardsShown() == 0 and not find(hs, "THE EVIDENCE"),
        cardsShown())
    check("14.2 healer: no 'often' and no dash in the strip's words", not txt:find("for a healer that is often correct", 1, true))
    pcall(SlashCmdList.HINDSIGHT, "demo off")
    hs, txt = withDiff("dps")
    check("14.2 dps: no card", cardsShown() == 0, cardsShown())
    check("14.2 dps: no SPELL MIX card", not txt:find("SPELL MIX", 1, true))
    check("14.2 dps: no caption about adding cards", not txt:find("comparisons with top players' range", 1, true))
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

print = realPrint
print(failed == 0 and "harness_firstscreen: PASS" or ("harness_firstscreen: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
