-- harness_onecoach.lua
--
-- ONE COACH (task 10c; owner, Dec 20, 2026). Focus and Deep dive open with
-- the same answer: Deep dive's Coach Summary leads with the coach's own
-- fix card (content.deepCoach), not a sentence of its own. So on every
-- demo and on the saved-history fixture (Ula'tek, saved alone and pull by
-- pull), the two views' first cards carry the same label, title and proof,
-- and that title is NS.Coach()'s first item's. Deep dive records it for
-- /hind debug (NS.leads.OVERVIEW), and its card and BY AREA rows are gone
-- after a switch of tab or of view.
--
-- UPDATED (Deep dive cleanup, Dec 26): "Deep dive is the proof behind
-- Focus, not a log viewer ... No "Short version" box on any Deep dive page.
-- Focus is the short version." Deep dive's Coach Summary now opens with
-- "Are you getting further each pull?" and draws no fix card and no BY
-- AREA rows (the brief removes the FOR NEXT PULL box and By area). One
-- coach still holds: Focus opens with the coach's card, its title the
-- coach's first item's, and Deep dive draws no second answer to disagree
-- with it. The label, colour and proof comparisons between the two cards,
-- and BY AREA's row heights, are retired with Deep dive's card.

local P = dofile("b_prelude.lua")
local NS, check, plain = P.NS, P.check, P.plain
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local function shownIn(w, root)
    while w do
        if w.__shown == false then return false end
        if w == root then return true end
        w = w.__parent
    end
    return false
end

-- the first card of each view, as drawn
local function cards()
    HindsightCharDB.view = "focus"
    P.draw("OVERVIEW")
    local fc = UI.coachParts and UI.coachParts.card
    -- the button's words and the tooltip's last line (owner's screenshots:
    -- Deep dive's button "Open Talents", its tooltip "Click to open Quick Wins")
    local function btn(c)
        local bt = c.button and shownIn(c.button, UI.content) and plain(c.button.txt.__text) or nil
        return bt, c.tip and c.tip[#c.tip] or nil
    end
    local f = fc and shownIn(fc, UI.content) and { label = fc.label.__text, title = plain(fc.title.__text),
        proof = fc.proof.__shown and plain(fc.proof.__text) or "" }
    if f then f.button, f.tip = btn(fc) end
    local deepHidden = not (UI.content.deepCoach and shownIn(UI.content.deepCoach, UI.content))
    HindsightCharDB.view = "deep"
    P.draw("OVERVIEW")
    local dc = UI.content.deepCoach
    local d = dc and shownIn(dc, UI.content) and { label = dc.label.__text, title = plain(dc.title.__text),
        proof = dc.proof.__shown and plain(dc.proof.__text) or "" }
    if d then d.button, d.tip = btn(dc) end
    return f, d, deepHidden
end

-- UPDATED task 12b (owner, Dec 22): one card in both views, by the rule
-- in same() below - the label after "YOUR #1 FIX ", the colour, the
-- title, and every figure of Deep dive's proof in Focus's why
-- UPDATED Dec 22 fixes (owner, item 4): a death fix's why gives its time
-- and its pull, "It killed you at 1:38 on pull 19." (or "..., N pulls
-- ago." before tonight), from the saved pulls, where Deep dive keeps the
-- proof. Its figures differ from the proof's by design; the rest of the
-- card (label, colour, title) must still match.
local function DeathWhy(t)
    t = tostring(t or "")
    return t:find("^It killed you at %d+:%d%d on pull %d+%.$") ~= nil
        or t:find("^It killed you at %d+:%d%d, %d+ pulls? ago%.$") ~= nil
end
local function colourOf(t) return tostring(t or ""):match("^|c%x%x%x%x%x%x%x%x") end
-- UPDATED (Deep dive cleanup): one card, Focus's, the coach's; Deep dive
-- draws none
local function sameCard(f, d)
    local head = (NS.Coach() or {})[1]
    if d ~= nil then return false end
    if not head then return f == nil end
    return f ~= nil and f.title == plain(head.title)
end
local function sameCardOld(f, d)
    if not (f and d and f.title == d.title) then return false end
    local fl, dl = plain(f.label), plain(d.label)
    if not ((fl == dl or fl == "YOUR #1 FIX " .. dl) and colourOf(f.label) == colourOf(d.label)) then return false end
    if (d.proof == "") ~= (f.proof == "") then return false end
    if DeathWhy(f.proof) then return true end
    for fig in d.proof:gmatch("%d+[:%.]?%d*") do
        if not f.proof:find(fig, 1, true) then return false end
    end
    return true
end

local function same(name)
    local f, d, deepHidden = cards()
    local head = (NS.Coach() or {})[1]
    local dd = UI.ddDrawn or { sections = {} }
    check(name .. ": the coach has an item (fixture sanity)", head ~= nil)
    check(name .. ": Focus opens with a fix card, Deep dive with its first question", f and not d
        and dd.tab == "OVERVIEW" and dd.sections[1] and dd.sections[1].question == UI.DD_Q.further,
        (f and "focus card" or "-") .. " / " .. (d and d.title or "no deep card"))
    check(name .. ": Focus's title is the coach's", f and head and f.title == plain(head.title),
        (f and f.title or "-"))
    if false then
    -- UPDATED task 12b (owner, Dec 22): Focus's card reads "YOUR #1 FIX FOR
    -- NEXT PULL" where Deep dive's reads "FOR NEXT PULL", and under the
    -- title it says why in a sentence of its own (what top players do, what
    -- you did) where Deep dive keeps the proof. Still one coach: the same
    -- label after "YOUR #1 FIX ", in the same colour, and every figure of
    -- the proof in Focus's sentence.
    local function colour(t) return tostring(t or ""):match("^|c%x%x%x%x%x%x%x%x") end
    local fl, dl = f and plain(f.label) or "", d and plain(d.label) or ""
    check(name .. ": the same label, in the same colour", f and d and dl ~= ""
        and (fl == dl or fl == "YOUR #1 FIX " .. dl) and colour(f.label) == colour(d.label),
        (f and f.label or "-") .. " / " .. (d and d.label or "-"))
    local missing
    local death = f and DeathWhy(f.proof)
    for fig in ((d and d.proof) or ""):gmatch("%d+[:%.]?%d*") do
        if not death and not (f and f.proof:find(fig, 1, true)) then missing = missing or fig end
    end
    check(name .. ": Focus's why carries the proof's figures", f and d and (d.proof == "") == (f.proof == "")
        and missing == nil, (f and f.proof or "-") .. " / " .. (d and d.proof or "-"))
    end
    for _, v in ipairs({ { "Focus", f } }) do
        local c = v[2]
        if c and c.button then
            check(name .. ": " .. v[1] .. "'s tooltip says the button's words", c.tip
                == "Click to " .. c.button:gsub("^Open ", "open "), tostring(c.button) .. " / " .. tostring(c.tip))
        end
    end
    check(name .. ": Focus draws no Deep dive card", deepHidden)
    -- nothing of Deep dive's Overview is left after a tab or a view switch
    local function left()
        local n = 0
        if UI.content.deepCoach and shownIn(UI.content.deepCoach, UI.content) then n = n + 1 end
        for _, r in ipairs(UI.content.areaRows or {}) do if shownIn(r, UI.content) then n = n + 1 end end
        for _, b in ipairs(UI.content.areaOpen or {}) do if shownIn(b, UI.content) then n = n + 1 end end
        return n
    end
    HindsightCharDB.view = "deep"
    P.draw("OVERVIEW")
    local before = left()
    P.draw("SURVIVAL")
    local afterTab = left()
    P.draw("OVERVIEW")
    HindsightCharDB.view = "focus"
    P.draw("OVERVIEW")
    local afterView = left()
    check(name .. ": Deep dive draws no card or BY AREA row, before or after a switch", before == 0 and afterTab == 0
        and afterView == 0, before .. " / " .. afterTab .. " / " .. afterView)
end

print("1. every role's example")
for _, d in ipairs({ "dps", "healer", "tank", "dps key", "healer key", "tank key" }) do
    print = quiet; NS.DemoToggle(d); print = P.realPrint
    check(d .. ": the example is on (fixture sanity)", NS.DemoScene ~= nil)
    same(d)
end
print = quiet; NS.DemoToggle("off"); print = P.realPrint

print("2. the first run: no coach card in either view")
do
    HindsightCharDB.lastPull, HindsightCharDB.pulls = nil, nil
    MythicMirrorCharDB.encounters, MythicMirrorCharDB.runs = {}, {}
    check("a first run (fixture sanity)", NS.IsFirstRun())
    local f, d = cards()
    check("neither view draws a coach card", not f and not d)
end

print("3. the saved-history fixture")
do
    local KEY = "3492-16"
    local F = dofile("fixture_counted_deaths.lua")
    local pulls = dofile("fixture_pulls.lua")(F[KEY], NS.MM)
    check("the fixture has its pulls (fixture sanity)", #pulls >= 30, #pulls)
    HindsightCharDB.coachFollow = {}
    for i, p in ipairs(pulls) do
        p.ts = 1000 + i
        p.date = string.format("2026-12-01 20:%02d", i % 60)
    end
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
    for _, e in ipairs(NS.Encounters()) do
        if tostring(e.id) == "3492" then print = quiet; NS.SetEncounter(e.id); print = P.realPrint end
    end
    check("Ula'tek is selected (fixture sanity)", tostring((NS.SelectedEncounter() or {}).id) == "3492")
    same("Ula'tek, saved history")
    -- pull by pull, so the coach's follow-up moves on as in game; checked
    -- after every fifth pull and the last
    HindsightCharDB.coachFollow = {}
    local enc = { key = KEY, name = "Ula'tek", pulls = {} }
    local stops = 0
    for i, p in ipairs(pulls) do
        enc.pulls[#enc.pulls + 1] = p
        MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = enc.pulls }
        NS.CoachAfterPull(KEY, enc)
        if i % 5 == 0 or i == #pulls then
            local f, d = cards()
            if sameCard(f, d) then stops = stops + 1
            else check("Ula'tek after pull " .. i .. ": the same card in both views", false,
                (f and (f.title .. " | " .. f.proof) or "-") .. " / " .. (d and (d.title .. " | " .. d.proof) or "-")) end
        end
    end
    local want = math.floor(#pulls / 5) + ((#pulls % 5 == 0) and 0 or 1)
    check("Ula'tek, pull by pull: the same card in both views after every fifth pull", stops == want, stops .. " of " .. want)
    check("the coach followed the pulls (fixture sanity)", next(HindsightCharDB.coachFollow or {}) ~= nil)
    same("Ula'tek, pull by pull")
    MythicMirrorCharDB.encounters[KEY] = nil
end

-- RETIRED (Deep dive cleanup, Dec 26): BY AREA left Deep dive's Coach
-- Summary. Checked: no BY AREA row is drawn, even with long lines.
print("4. no BY AREA row on Deep dive")
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    HindsightCharDB.view = "deep"
    P.draw("OVERVIEW")
    local n = 0
    for _, r in ipairs(UI.content.areaRows or {}) do if shownIn(r, UI.content) then n = n + 1 end end
    check("dps: no BY AREA row", n == 0, n)
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end
if false then
    -- every row as drawn: its sub sits under its line, and the row holds both
    local function rowsFit(name)
        HindsightCharDB.view = "deep"
        P.draw("OVERVIEW")
        local n, bad = 0, nil
        for _, r in ipairs(UI.content.areaRows or {}) do
            if shownIn(r, UI.content) then
                n = n + 1
                local lh = math.max(20, math.ceil(r.line:GetStringHeight()))
                local sh = math.max(16, math.ceil(r.sub:GetStringHeight()))
                local subBelow = r.sub.__y and -r.sub.__y >= 16 + lh
                if not (subBelow and r.__h >= 16 + lh + 5 + sh + 16) then
                    bad = bad or (n .. ": h " .. tostring(r.__h) .. ", line " .. lh .. ", sub at " .. tostring(r.sub.__y))
                end
            end
        end
        check(name .. ": every BY AREA row holds its line and sample", n >= 3 and bad == nil, bad or n)
        return n
    end
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    rowsFit("dps")
    -- a line far wider than the row: it wraps, and the row grows to hold it
    local real = NS.Areas
    check("NS.Areas is there to wrap (fixture sanity)", type(real) == "function")
    NS.Areas = function(...)
        local t = real(...)
        for _, a in pairs(t or {}) do
            if type(a) == "table" and a.line then
                a.line = a.line .. " " .. string.rep("and one more word for the row ", 6)
            end
        end
        return t
    end
    rowsFit("long lines")
    local grew = false
    for _, r in ipairs(UI.content.areaRows or {}) do
        if shownIn(r, UI.content) and r.line:GetNumLines() >= 2 and r.__h > 78 then grew = true end
    end
    check("long lines: the line wraps and the row is taller than 78 px", grew)
    NS.Areas = real
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

P.done("harness_onecoach")
