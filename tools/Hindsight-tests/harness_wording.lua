-- harness_wording.lua
--
-- WORDS THE HOUSE RULES BAR, GONE FROM WHAT A PLAYER SEES (v2 1.11, AE13).
--
-- Coaching voice: say what top players do and where the player differs,
-- never "wrong", "bad" or "fix", and no priority list (ruling 005). The
-- exact strings v2 1.11 names, plus the ones its triage found
-- player-facing, are searched for in
--   * every tab as drawn, on the demo's healer, tank, DPS and key scenes;
--   * the findings' own words (title, detail, action), with a Build
--     "talents few take" finding and a cast-rate finding forced, because
--     an action line is carried by the finding and not always drawn.
-- band()'s "High/Low/Close/Partial alignment" labels never reach the
-- screen (harness_execution keeps them off), so a drawn-text search
-- cannot catch them: a source check pins their removal from Rotation.lua.
--
-- Triaged as NOT player-facing (kept): the status kind tokens "bad" and
-- "worse" (colour keys, never drawn), the pctKind token "field", and the
-- self test's "Fix the FAIL lines above first" (a release instruction to
-- the developer in /hind selftest).

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
NS.Print = function() end
local emit = print
local failed = 0
local function check(name, cond, got)
    if cond then emit("  ok    " .. name)
    else
        failed = failed + 1
        emit(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

local BANNED = {
    "Work it into your priority",       -- v2 1.11: no priority list (005)
    "Not wrong",                        -- v2 1.11: "wrong", negated
    "chooses wrong",                    -- triaged player-facing (chat)
    "should fix",                       -- triaged player-facing (Build)
    "not scored",                       -- triaged player-facing (banner)
}
local function plain(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function hits(text)
    local out = {}
    for _, b in ipairs(BANNED) do
        if text:find(b, 1, true) then out[#out + 1] = b end
    end
    return out
end
local function drawAll()
    local all = {}
    for _, tab in ipairs({ "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }) do
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" then w.__text = "" end
        end
        NS.activeTab = tab
        pcall(NS.RefreshInner)
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                all[#all + 1] = plain(w.__text)
            end
        end
    end
    return table.concat(all, "\n")
end
local function findingWords()
    local t = {}
    for _, f in ipairs(NS.Priorities() or {}) do
        t[#t + 1] = tostring(f.title or "") .. " | " .. tostring(f.detail or "")
            .. " | " .. tostring(f.action or "")
    end
    return table.concat(t, "\n")
end

print("drawn tabs, every demo scene")
for _, scene in ipairs({ "healer", "tank", "dps", "key" }) do
    NS.DemoToggle(scene)
    local h = hits(drawAll() .. "\n" .. findingWords())
    check(scene .. ": no barred wording drawn or in a finding", #h == 0, table.concat(h, "; "))
    NS.DemoToggle("off")
end

print("the findings that carried them, forced")
do
    local realB, realR = NS.BuildDiff, NS.RotationDiff
    NS.BuildDiff = function()
        local extra = {}
        for i, c in ipairs({ 0, 0, 1 }) do
            extra[i] = { name = "Talent " .. i, count = c, icon = 1, spellID = 1000 + i }
        end
        return { samples = 27, extra = extra, missing = {} }
    end
    NS.RotationDiff = function()
        return { samples = 20, castSamples = 20, scores = {},
            rates = { { id = 100, name = "Blackout Kick", mine = 6.3, theirs = 11.4,
                delta = -5.1, p10 = 9.3, p90 = 12.7, band = "below", kind = "deviation" } },
            ratesAll = {} }
    end
    local words = findingWords()
    check("a rate finding and a few-take finding are present (fixture)",
        words:find("Blackout Kick", 1, true) and words:find("talents", 1, true), words)
    local h = hits(words)
    check("neither carries barred wording", #h == 0, table.concat(h, "; "))
    check("the rate finding says what top players do",
        words:find("Top players use it more often", 1, true) ~= nil, words)
    check("the few-take finding says most top players skip them",
        words:find("Most top players skip these", 1, true) ~= nil, words)
    NS.BuildDiff, NS.RotationDiff = realB, realR
end

print("source: player strings the drawn search cannot reach")
do
    local function src(f)
        local fh = io.open("Hindsight/" .. f)
        local s = fh and fh:read("*a") or ""
        if fh then fh:close() end
        -- string literals outside comment lines
        local out = {}
        for line in s:gmatch("[^\n]+") do
            if not line:match("^%s*%-%-") then out[#out + 1] = line end
        end
        return table.concat(out, "\n")
    end
    local core, build, ui = src("Core.lua"), src("UI_Build.lua"), src("UI.lua")
    check("UI.lua: no 'not scored' banner", not ui:find("not scored", 1, true))
    check("Core.lua: no 'chooses wrong' chat line", not core:find("chooses wrong", 1, true))
    check("UI_Build.lua: no 'should fix' / 'Not wrong'",
        not build:find("should fix", 1, true) and not build:find("Not wrong", 1, true))
    -- v2 1.11 / judge round 2: band() and its labels are gone. Builder A
    -- removes them from Rotation.lua; this fails until that lands.
    local rot = src("Rotation.lua")
    local labels = {}
    for _, l in ipairs({ "High alignment", "Low alignment", "Close alignment", "Partial alignment" }) do
        if rot:find(l, 1, true) then labels[#labels + 1] = l end
    end
    check("Rotation.lua: no band() alignment labels", #labels == 0, table.concat(labels, ", "))
    check("Rotation.lua: no band() function",
        not rot:find("function band%(") and not rot:find("band%(v%)"))
end

emit(failed == 0 and "harness_wording: all passed"
    or ("harness_wording: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
