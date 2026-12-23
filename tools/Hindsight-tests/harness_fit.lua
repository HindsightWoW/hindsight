-- harness_fit.lua
--
-- Every Focus screen fits the window without scrolling (task 10c; LOOK.md,
-- "What stays": no scrolling on the longest screen). The window is 830 px
-- high in Focus; the scroll area starts 72 px down and keeps a 16 px
-- margin, so a screen fits when NS.lastDraw.height + 88 <= 830.
--
-- Checked for the first run, for every role's example (raid and key) on
-- every Focus tab, and for the saved-history fixture (Ula'tek, 30-odd
-- Mythic pulls as the game keeps them), saved alone and pull by pull.

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local TABS = { "OVERVIEW", "EXECUTION", "BUILD", "SURVIVAL", "SETTINGS" }
local LIMIT = 830 - 88

-- every Focus tab: the tallest, and the ones over
local function fits(name)
    HindsightCharDB.view = "focus"
    local over, tallest = {}, 0
    for _, tab in ipairs(TABS) do
        local ok, err = pcall(P.draw, tab)
        local h = NS.lastDraw and NS.lastDraw.height or 1e9
        if not ok then over[#over + 1] = tab .. ": " .. tostring(err) end
        if h > LIMIT then over[#over + 1] = ("%s %d px"):format(tab, h) end
        tallest = math.max(tallest, h)
    end
    check(name .. ": every Focus screen fits (tallest " .. tallest .. " px, room " .. LIMIT .. ")", #over == 0,
        table.concat(over, ", "))
end

print("1. the first run")
HindsightCharDB.lastPull, HindsightCharDB.pulls = nil, nil
MythicMirrorCharDB.encounters, MythicMirrorCharDB.runs = {}, {}
check("a first run (fixture sanity)", NS.IsFirstRun())
fits("first run")

print("2. every role's example")
for _, d in ipairs({ "dps", "healer", "tank", "dps key", "healer key", "tank key" }) do
    print = quiet; NS.DemoToggle(d); print = P.realPrint
    check(d .. ": the example is on (fixture sanity)", NS.DemoScene ~= nil)
    fits(d)
end
print = quiet; NS.DemoToggle("off"); print = P.realPrint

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
    fits("Ula'tek, saved history")
    -- pull by pull, so the coach's follow-up moves on as in game
    HindsightCharDB.coachFollow = {}
    local enc = { key = KEY, name = "Ula'tek", pulls = {} }
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = {} }
    for _, p in ipairs(pulls) do
        enc.pulls[#enc.pulls + 1] = p
        NS.CoachAfterPull(KEY, enc)
    end
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
    check("the coach followed the pulls (fixture sanity)", next(HindsightCharDB.coachFollow or {}) ~= nil)
    fits("Ula'tek, pull by pull")
    MythicMirrorCharDB.encounters[KEY] = nil
end

-- the game's label font is wider than Outfit: measured at 0.6 em a glyph,
-- every screen must still be sound, and fit
print("4. a Russian client, or one that can't load Outfit: the label font")
do
    local C = dofile("summary_check.lua")
    local T = P.T
    local realLocale = rawget(_G, "GetLocale")
    rawset(_G, "GetLocale", function() return "ruRU" end)
    T.ApplyLabelFont()
    check("the own font is off (fixture sanity)", T.CanUseOwnFont() == false)
    C.EM = 0.6
    local BOX = { OVERVIEW = "coachSummary", EXECUTION = "quickWins", BUILD = "quickWins", SURVIVAL = "stayAlive",
        SETTINGS = "focusSettings" }
    for _, d in ipairs({ "dps", "healer", "tank", "dps key", "healer key", "tank key" }) do
        print = quiet; NS.DemoToggle(d); print = P.realPrint
        local bad = {}
        for _, tab in ipairs(TABS) do
            HindsightCharDB.view = "focus"
            P.draw(tab)
            local b = C.check(NS, UI.content[BOX[tab]])
            if b[1] then bad[#bad + 1] = tab .. ": " .. b[1] end
            -- (owner, Dec 22) Coach Summary's card titles: never cut, at the wider font too
            if tab == "OVERVIEW" then
                for _, e in ipairs(UI.coachLayout or {}) do
                    if e.key:find("%.title$") and e.key ~= "card.title" and e.fs and C.visible(e.fs)
                        and tostring(e.fs.__text):find("\226\128\166", 1, true) then
                        bad[#bad + 1] = "a card's title cut: " .. C.plain(e.fs.__text)
                    end
                end
            end
        end
        check(d .. ": every Focus screen sound at 0.6 em", #bad == 0, bad[1])
        fits(d .. ", label font")
    end
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
    C.EM = 0.55
    rawset(_G, "GetLocale", realLocale)
    T.ApplyLabelFont()
end

-- 10d (the owner's screenshots): each row's description stays inside its
-- tile, in Outfit and in the wider label font: as wide as the room beside
-- the icon at most, on one line, so a wider font is cut, not spilled
print("5. the sidebar's descriptions stay inside their tiles")
do
    local T = P.T
    local realLocale = rawget(_G, "GetLocale")
    for _, f in ipairs({ { "Outfit", "enUS" }, { "label font", "ruRU" } }) do
        rawset(_G, "GetLocale", function() return f[2] end)
        T.ApplyLabelFont()
        check(f[1] .. ": the font is the one meant (fixture sanity)", T.CanUseOwnFont() == (f[2] == "enUS"))
        local n, inside = 0, 0
        for key, b in pairs(UI.tabButtons) do
            if key:find("^row:") and b.sub then
                n = n + 1
                local x, w = b.sub.__ox, b.sub.__w
                -- the text is the row's own (P.draw blanks strings between draws)
                if x and w and w > 0 and x + w <= b.__w - 4 and b.sub.__wrap == false
                    and (UI.TAB_SUB[b.key] or "") ~= "" then inside = inside + 1 end
            end
        end
        check(f[1] .. ": the rows have descriptions (fixture sanity)", n == 4, n)
        check(f[1] .. ": each inside its tile, on one line", inside == n, inside .. " of " .. n)
    end
    rawset(_G, "GetLocale", realLocale)
    T.ApplyLabelFont()
end

P.done("harness_fit")
