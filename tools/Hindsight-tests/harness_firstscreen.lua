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

-- ---- what 1.10.0 drew, by tab, renamed (from the measured 1.10.0
-- layout, docs: council/layout-1.10.0.txt) ----------------------------
-- [A 1.10.3] CAST RATES became "WHERE YOU DIFFER FROM TOP PLAYERS" on a
-- compared pull and "YOUR CASTS ON THIS PULL" on one that is not (A4, A5)
local RENAMED = { ["CASTING"] = "CASTING GAPS", ["CASTS PER MINUTE"] = "WHERE YOU DIFFER|YOUR CASTS ON THIS PULL",
                  ["FIELD SPLITS"] = "WHERE TOP PLAYERS SPLIT" }
-- UPDATED 1.10.3 (ruling 009, B6 and B7; Builder B): Build is option A.
-- The missed talents are the lead card's rows, YOUR UNIQUE CHOICES is
-- the T.Fold "You take these, ...", and headers take the mock-up's
-- approved words (section 8). Survival's cause list counts deaths under
-- a new header; WHAT HIT YOU and PULL BY PULL are T.Folds. The lead card
-- and folds count as sections here (draw() below).
-- UPDATED task 10c: the lead card's label is THE SHORT VERSION
RENAMED["REFERENCE CHOICES YOU MISSED"] = NS.T.LEAD_LABEL
RENAMED["YOUR UNIQUE CHOICES"] = "You take these"
RENAMED["FIELD SPLITS"] = "TOP PLAYERS SPLIT ON THESE"
RENAMED["REFERENCE BUILD"] = "ONE TOP PLAYER'S BUILD"
RENAMED["RECURRING DEATH PATTERNS"] = "WHAT KILLED YOU MOST OFTEN ON THIS BOSS"
RENAMED["WHAT HIT YOU"] = "What hit you most"
RENAMED["PULL BY PULL"] = "Pull by pull"
-- [A 1.10.4] 14.21(1): WHEN IT SLIPPED is "WHEN YOU CAST IT", drawn only
-- for the lead's row (E1 to E3): on a pull whose lead names no row it is
-- not drawn, by ruling, and is not "removed"
RENAMED["WHEN IT SLIPPED"] = "WHEN YOU CAST IT"
local BASE = {
    dps = { EXECUTION = { "WHEN IT SLIPPED", "THE EVIDENCE", "OPENER", "CASTS PER MINUTE", "CASTING" },
            SURVIVAL = { "THIS ENCOUNTER", "RECURRING DEATH PATTERNS", "YOUR LAST DEATH",
                         "YOUR DEFENSIVES AT DEATH", "WHAT HIT YOU", "PULL BY PULL" },
            BUILD = { "TALENT TREE", "REFERENCE CHOICES YOU MISSED", "YOUR UNIQUE CHOICES",
                      "FIELD SPLITS", "REFERENCE BUILD" },
            OVERVIEW = { "RECENT PULLS", "TONIGHT", "PULL TIMELINE" } },
    healer = { EXECUTION = { "WHEN IT SLIPPED", "THE EVIDENCE", "CASTS PER MINUTE", "OVERHEAL",
                             "CASTING PATTERN" } },
    tank = { EXECUTION = { "WHEN IT SLIPPED", "THE EVIDENCE", "OPENER", "CASTS PER MINUTE", "CASTING" } },
    ["dps key"] = { EXECUTION = { "WHEN IT SLIPPED", "THE EVIDENCE", "CASTS PER MINUTE", "CASTING" },
                    OVERVIEW = { "THIS RUN", "TONIGHT", "YOUR RUN" } },
}

-- UPDATED 1.10.2 (PX10): the findings header reads "WHERE YOU DIFFER
-- FROM TOP PLAYERS" (coaching voice), not "WHAT TO CHANGE"; same place.
-- [A 1.10.3] RULING 2026-11-15, A4 and 9.2 (the chair's option A)
-- REPLACE 006's L1 ORDER on Execution: the lead card, then "where you
-- differ" (below and above, open), then the five folds, then the gap
-- panel (CASTING GAPS; healers OVERHEAL/HEALING, CASTING PATTERN), then
-- the 1.10.2 evidence: WHEN IT SLIPPED, THE EVIDENCE, OPENER. The first
-- screen must hold the lead card whole and, on a compared pull, the
-- below and above headers with their first rows (9.2). The casting gaps
-- leave the first screen: option A puts them after the folds.
local ORDER = { "WHERE YOU DIFFER", "YOUR CASTS ON THIS PULL", "CASTING GAPS", "OVERHEAL",
                "HEALING", "CASTING PATTERN", "WHEN YOU CAST IT", "THE EVIDENCE", "OPENER" }
local function rank(text)
    for i, p in ipairs(ORDER) do if text:sub(1, #p) == p then return i end end
    if text:sub(1, 16) == "WORTH LOOKING AT" then return 1 end
end

for _, scene in ipairs({ "dps", "healer", "tank", "dps key" }) do
    for _, case in ipairs({ "best", "worst" }) do
        local tag = scene .. ", " .. case .. ": "
        pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
        if case == "worst" then worst(true) end
        local hs, txt = draw("EXECUTION")

        -- the order
        local seq, okOrder, last = {}, true, 0
        for _, h in ipairs(hs) do
            local r = rank(h.text)
            if r then
                seq[#seq + 1] = h.text
                if r < last then okOrder = false end
                last = r
            end
        end
        check(tag .. "Execution in ruling 006's order", okOrder, table.concat(seq, " > "))

        -- [A 1.10.3] the first screen (ruling 9.2): the lead card whole,
        -- and on a compared pull the below and above headers with their
        -- first rows, above VIEW px. Measured from UI.execDrawn.
        local D = NS.UI.execDrawn or { rows = {}, groups = {}, folds = {} }
        local function bottom(yTop, h) return -yTop + h end
        check(tag .. "the lead card is drawn, whole, above " .. VIEW .. " px",
            D.lead and bottom(D.lead.y, D.lead.h) <= VIEW, D.lead and bottom(D.lead.y, D.lead.h))
        local compared = D.groups.below ~= nil
        if compared then
            for _, key in ipairs({ "below", "above" }) do
                local gh, first = D.groups[key], nil
                for _, r in ipairs(D.rows) do if r.group == key and not first then first = r end end
                local endY = first and bottom(first.y, 24) or bottom(gh.y, 24)
                check(tag .. key .. ": header and first row end above " .. VIEW .. " px", endY <= VIEW, endY)
            end
        end
        local healer = scene == "healer"
        local gi, g = find(hs, healer and "OVERHEAL" or "CASTING GAPS")
        if not g and healer then gi, g = find(hs, "HEALING") end
        check(tag .. "the casting/overheal section is drawn", g ~= nil)
        local wi = find(hs, "WHERE YOU DIFFER") or find(hs, "YOUR CASTS ON THIS PULL")
        local oi = find(hs, "OPENER")
        check(tag .. "the gap panel follows the rate groups, and OPENER follows it",
            g and wi and wi < gi and (not oi or gi < oi), (wi or "-") .. "/" .. (gi or "-") .. "/" .. (oi or "-"))
        check(tag .. "no 1.10.0 header names left",
            not find(hs, "CASTS PER MINUTE") and not txt:find("RATES, FOR SHAPE", 1, true))

        -- loud caveats are drawn text on the tab
        if case == "worst" then
            -- [A 1.10.3] the findings list is retired (A4): the lead card
            -- is what the worst case leads with, whole on screen (above)
            check(tag .. "the worst case draws three findings: now its lead card",
                D.lead ~= nil and txt:find(NS.T.LEAD_LABEL, 1, true) ~= nil)
            if g then realPrint(("        (%s: %s at %d px)"):format(tag, g.text, g.y)) end
            check(tag .. "the wrong-encounter warning is on the tab",
                txt:find("Reference is another fight", 1, true) ~= nil)
            check(tag .. "the hero banner is on the tab",
                txt:find("hero tree", 1, true) ~= nil or txt:find("spec as a whole", 1, true) ~= nil)
        end

        -- nothing removed
        local base = BASE[scene] and BASE[scene].EXECUTION
        if base and case == "best" then
            local missing = {}
            local lt = D.lead and D.lead.template
            local namesRow = (lt == "E1" or lt == "E2" or lt == "E3")
            for _, b in ipairs(base) do
                local want = RENAMED[b] or b
                if b == "WHEN IT SLIPPED" and not namesRow then want = nil end
                local any = (want == nil)
                for alt in (want or ""):gmatch("[^|]+") do if find(hs, alt) then any = true end end
                if not any then missing[#missing + 1] = want end
            end
            check(tag .. "every 1.10.0 Execution section is still drawn",
                #missing == 0, table.concat(missing, ", "))
        end

        if case == "best" and scene ~= "dps key" then
            -- the other tabs' first screens (006: unchanged and pinned)
            local sh = draw("SURVIVAL")
            local _, wh = find(sh, RENAMED["WHAT HIT YOU"])
            check(tag .. "Survival: everything down to the WHAT HIT YOU header on screen",
                wh and wh.y + 26 <= VIEW, wh and wh.y)
            local bh, btxt = draw("BUILD")
            local _, tt = find(bh, "TALENT TREE")
            local _, rc = find(bh, RENAMED["REFERENCE CHOICES YOU MISSED"])
            -- UPDATED 1.10.2 (PX9): the owner's 2026-10-25 screenshot
            -- (1420x830, Preservation) showed REFERENCE CHOICES YOU MISSED
            -- below the fold, under the real tree. It now sits ABOVE the
            -- tree, unfolded. Its header ending above the fold here is the
            -- stub's prediction only: a stub cannot decide a real-client
            -- fit (ruling 007); the owner's screenshot of Build decides.
            -- UPDATED 1.10.3 (B6): the lead card holds the missed talents;
            -- the whole card ends on the first screen (ruling 9.2).
            check(tag .. "Build: the lead card above TALENT TREE, unfolded",
                tt and rc and rc.y < tt.y and rc.tag == "leadcard",
                (rc and rc.y or "-") .. "/" .. (tt and tt.y or "-"))
            check(tag .. "Build: the lead card ends above " .. VIEW .. " px (stub prediction)",
                rc and rc.y + (rc.h or 1e9) <= VIEW, rc and (rc.y + (rc.h or 0)))
            draw("OVERVIEW")
            -- UPDATED 1.10.3 (ruling 009, B5; Builder B): the focus card is
            -- the shared lead card; its way in is the "Open <tab>" button.
            -- UPDATED task 10c (owner, Dec 20): the focus card is the coach's
            -- own (content.deepCoach); its way in is its button, "Open
            -- Stay Alive", "Open Casting" or "Open Talents", unless the
            -- fix is done (green, no button). Whole on the first screen.
            local cc = NS.UI.content.deepCoach
            local head = (NS.Coach() or {})[1]
            local green = head and (head.fixed or (head.rung == 7 and head.compared))
            local way = cc and cc.__shown and (green or (cc.button.__shown
                and plain(cc.link.__text):find("^Open ") ~= nil))
            local ends = cc and cc.__y and (-cc.__y + (cc.__h or 1e9))
            check(tag .. "Overview: the focus card's way in is on screen",
                way and ends and ends <= VIEW, ends)
            if scene == "dps" then
                for _, tabName in ipairs({ "SURVIVAL", "BUILD", "OVERVIEW" }) do
                    local hs2 = draw(tabName)
                    local miss = {}
                    for _, b in ipairs(BASE.dps[tabName] or {}) do
                        local want = RENAMED[b] or b
                        if not find(hs2, want) then miss[#miss + 1] = want end
                    end
                    check(tag .. tabName .. ": every 1.10.0 section still drawn",
                        #miss == 0, table.concat(miss, ", "))
                end
            end
        end
        if case == "worst" then worst(false) end
        pcall(SlashCmdList.HINDSIGHT, "demo off")
    end
end

-- [A 1.10.3] THE WORST COMPARED CASE (ruling 9.2): every loud caveat that
-- leaves the pull compared (recorded on another build; a hero banner
-- over a mixed reference is not compared, E8, and is the case above),
-- the all-over note, and the longest lead (E5). The lead card stays whole,
-- and below and above keep their headers and first rows on screen. If
-- this fails: stop and report; nothing is shrunk (006).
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
    draw("EXECUTION")
    NS.RotationDiff, NS.HeroProfile = rd, hp
    local D = NS.UI.execDrawn or { rows = {}, groups = {} }
    local tag = scene .. ", worst compared: "
    check(tag .. "still compared", D.groups.below ~= nil and D.lead and D.lead.template ~= "E8")
    check(tag .. "the lead card whole above " .. VIEW .. " px", D.lead and -D.lead.y + D.lead.h <= VIEW,
        D.lead and (-D.lead.y + D.lead.h))
    for _, key in ipairs({ "below", "above" }) do
        local gh, first = D.groups[key], nil
        for _, r in ipairs(D.rows) do if r.group == key and not first then first = r end end
        local endY = gh and (first and (-first.y + 24) or (-gh.y + 24))
        check(tag .. key .. ": header and first row end above " .. VIEW .. " px", endY and endY <= VIEW, endY)
        realPrint(("        (%s%s ends at %s px)"):format(tag, key, tostring(endY)))
    end
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

-- SEQUENCE PATTERNS and a recorded-on-another-build pull: the demo has
-- neither, so both are injected. SEQUENCE PATTERNS stays below CAST
-- RATES on purpose (005's N1); otherBuild is a loud caveat, drawn text.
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
    local hs, txt = draw("EXECUTION")
    NS.RotationDiff = rd
    -- [A 1.10.3] SEQUENCE PATTERNS is the fold "What you cast after what"
    -- (A4), still below the rate rows (005's N1)
    local D = NS.UI.execDrawn or { folds = {}, groups = {} }
    local sf
    for _, f in ipairs(D.folds) do if f.key == "exec.sequences" then sf = f end end
    local ry = (D.groups.above or D.groups.own or {}).y
    check("SEQUENCE PATTERNS is still drawn", sf ~= nil and txt:find("What you cast after what", 1, true) ~= nil)
    check("and sits below CAST RATES", sf and ry and sf.y < ry, (sf and sf.y or "-") .. "/" .. (ry or "-"))
    check("a pull recorded on another build says so as text on the tab",
        txt:find("Recorded on Other Build", 1, true) ~= nil)
end
pcall(SlashCmdList.HINDSIGHT, "demo off")

-- [A 1.10.4] 14.2 (judge-plan 14.2): THE SPELL MIX CARD IS RETIRED, AND
-- THE EVIDENCE FITS. A second card naming an ability could only repeat the
-- lead or contradict it ("Nothing meaningfully different" beside rows
-- outside, 106 fixtures). THE EVIDENCE draws only with a card; one card
-- spans the content width with no caption; a margin above its header; the
-- healer gap caption reworded. Mutation that must fail: put
-- `{ key = "priority" }` back in the card list.
do
    local function cards()
        local out = {}
        for _, c in ipairs(NS.UI.content.cards or {}) do
            if c.__shown then out[#out + 1] = c end
        end
        return out
    end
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
    -- the healer: overheal unavailable, the gap row withheld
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
    check("14.2 healer: no card, so no THE EVIDENCE header", #cards() == 0 and not find(hs, "THE EVIDENCE"),
        #cards())
    -- the healer demo died, so the strip runs to the death
    local CAP = "Pull start to your death \194\183 marks show when you were not casting. For a healer that can be"
        .. " correct; the strip shows the shape of the fight and is not compared."
    check("14.2 healer: the gap strip's caption, reworded", txt:find(CAP, 1, true) ~= nil,
        txt:match("\n(Pull start[^\n]*)"))
    check("14.2 healer: no 'often' and no dash in it", not txt:find("for a healer that is often correct", 1, true))
    pcall(SlashCmdList.HINDSIGHT, "demo off")
    -- the DPS demo scene: two cards, the caption once, a margin above
    hs, txt = withDiff("dps")
    local cs = cards()
    local _, nCap = txt:gsub("comparisons with top players' range%. Each measures a different thing", "")
    check("14.2 dps: two cards", #cs == 2, #cs)
    check("14.2 dps: no SPELL MIX card", not txt:find("SPELL MIX", 1, true))
    check("14.2 dps: the caption once", nCap == 1, nCap)
    local D = NS.UI.execDrawn or {}
    check("14.2 dps: at least T.margin between the gap caption's bottom and THE EVIDENCE header",
        D.gapEnd and D.evidenceY and (D.gapEnd - D.evidenceY) >= NS.T.margin,
        D.gapEnd and D.evidenceY and (D.gapEnd - D.evidenceY))
    pcall(SlashCmdList.HINDSIGHT, "demo off")
    -- one card: the full content width, no caption
    hs, txt = withDiff("dps", function(c)
        local sc = {}
        for k, v in pairs(c.scores or {}) do sc[k] = v end
        sc.opener = nil
        c.scores = sc
    end)
    cs = cards()
    check("14.2 one card: drawn", #cs == 1, #cs)
    check("14.2 one card: spans the full content width", cs[1] and math.abs((cs[1].__w or 0) - NS.UI.CONTENT_W) < 1,
        cs[1] and cs[1].__w)
    check("14.2 one card: no caption", not txt:find("One comparison", 1, true)
        and not txt:find("comparisons with top players' range", 1, true))
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end

print = realPrint
print(failed == 0 and "harness_firstscreen: PASS" or ("harness_firstscreen: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
