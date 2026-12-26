-- harness_dec26alive.lua
--
-- The owner's in-game screenshots, Dec 26 (Ula'tek Mythic), Stay Alive's
-- Deep dive, on made-up pulls:
--   4. one answer to "did this death count?" (NS.MM.DeathCounted): the
--      lead speaks of the deaths before the pull was lost, as Focus does;
--      Pull by pull and Your last death grey a death after the pull was
--      lost and say so
--   5. Pull by pull names the cause of the death whose time it shows;
--      "both at 2:17", not "earliest 2:17, latest 2:17"; "ready at both
--      of these deaths", not "at all 2 of these deaths"

local P = dofile("b_prelude.lua")
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local NS, T, check = P.NS, P.T, P.check
local quiet = function() end
if NS.Frame then NS.Frame:Show() end
local realFO = T.FoldOpen
T.FoldOpen = function() return true end

print = quiet; NS.DemoToggle("tank"); print = P.realPrint
local MM = NS.MM
local sel = NS.SelectedEncounter()
local id = tostring(sel and sel.id)
local function death(t, name, o)
    local d = { t = t, causeID = ({ ["Caustic Waves"] = 11, ["Spectral Coils"] = 12, ["Venom Burst"] = 13 })[name],
        spellName = name, cause = name .. " (Boss)" }
    for k, v in pairs(o or {}) do d[k] = v end
    return d
end
local ready = { blizzAvoidable = true, availChecked = true, avail = { "Obsidian Scales" } }
local function pull(i, dur, deaths)
    return { ts = 1000 + i * 100, date = "2026-12-21 21:00", duration = dur, dur = dur,
        success = false, deaths = deaths, groupDeaths = {} }
end
-- No group deaths saved, so a death counts unless it came in a wipe's
-- last 10 s (NS.MATTERED_WIPE_TAIL).
local M = { name = sel.name, pulls = {
    -- pull 1: Caustic Waves at 0:44 counts; Spectral Coils at 4:55, 5 s
    -- before the wipe, doesn't
    pull(1, 300, { death(44, "Caustic Waves"), death(295, "Spectral Coils") }),
    pull(2, 200, { death(195, "Spectral Coils") }),
    pull(3, 200, { death(196, "Spectral Coils") }),
    -- two Venom Burst deaths whose clocks read 2:17, each with a defensive ready
    pull(4, 300, { death(137.2, "Venom Burst", ready) }),
    pull(5, 300, { death(137.9, "Venom Burst", ready) }),
    -- the newest pull: its death came after the pull was lost
    pull(6, 250, { death(246, "Spectral Coils") }),
} }
local hist = { encounters = { [id .. "-16"] = M }, runs = {}, sessionLog = {} }
local realH, realSP = MM.Hist, NS.SelectedPull
local lp = realSP and realSP()
MM.Hist = function() return hist end
NS.SelectedPull = function()
    local c = {}
    for k, v in pairs(lp or {}) do c[k] = v end
    c.difficultyID = 16
    return c
end

-- ============================================================
print("4. one answer to \"did this death count?\"")
do
    local s = MM.BuildEncounterSummary(M)
    local P1 = M.pulls[1]
    check("a death 5 s before the wipe didn't count", MM.DeathCounted(s, P1.deaths[2]) == false)
    check("a death at 0:44 counted", MM.DeathCounted(s, P1.deaths[1]) == true)
    check("no summary: can't say", MM.DeathCounted(nil, P1.deaths[1]) == nil
        and MM.DeathCounted({}, P1.deaths[1]) == nil)
    local n = 0
    for _ in pairs(s.countedSet or {}) do n = n + 1 end
    check("the summary counts 3 of the 7 deaths", n == 3 and s.countedDeaths == 3, n .. " " .. tostring(s.countedDeaths))
    -- Spectral Coils killed you most (4), all after the pull was lost; the
    -- lead is Venom Burst, the cause that killed you twice before it was
    local L = NS.SurvivalLead()
    check("the lead is the counted cause", L and L.text
        == "Venom Burst has killed you 2 times before the pull was lost, in 6 Mythic pulls on this boss.", L and L.text)
    check("not the most common cause over every death", L and not L.text:find("Spectral", 1, true))
    -- UPDATED the Deep dive cleanup (owner, Dec 26): Stay Alive's Deep dive
    -- shows counted deaths only, the others folded under "Deaths after the
    -- pull was lost"; Pull by pull moved to Coach Summary's "Every pull,
    -- newest first", where a lost pull's death is grey and tagged "after the
    -- pull was lost", and a counted one is coral with a "Counted" chip.
    -- Same rule: one answer to "did this death count?", said on both pages.
    P.draw("SURVIVAL")
    local dd = NS.UI.ddDrawn or {}
    local s2 = (dd.sections or {})[2] or {}
    check("Your last death that counted: pull 5's Venom Burst, not pull 6's",
        s2.answer and s2.answer:find("^Venom Burst on pull 5, at 2:17%.") ~= nil, s2.answer)
    local lostFold
    for _, f in ipairs(dd.folds or {}) do if f.key == "dd.stay.lost" then lostFold = f end end
    check("the 4 deaths after the pull was lost are folded, Spectral Coils named",
        lostFold and lostFold.count == 4 and (lostFold.summary or ""):find("Spectral Coils 4", 1, true) ~= nil,
        lostFold and (lostFold.count .. ": " .. tostring(lostFold.summary)))
    P.draw("OVERVIEW")
    local rows = {}
    for _, r in ipairs((NS.UI.ddDrawn or {}).pulls or {}) do rows[r.pull] = r end
    local function row(i, len, died, cause, tag)
        local r = rows[i]
        return r ~= nil and r.len == len and r.died == died and r.cause == cause and r.tag == tag
    end
    check("pull 6's cause is marked", row(6, "4:10", "4:06", "Spectral Coils", "after the pull was lost"))
    check("pull 2's cause is marked", row(2, "3:20", "3:15", "Spectral Coils", "after the pull was lost"))
    check("pull 4's death counted", row(4, "5:00", "2:17", "Venom Burst", "Counted"))
    -- grey, not red, on the screen's own widgets
    local greyed, red
    for _, w in ipairs(P.S.widgets) do
        if w.__kind == "FontString" and w.__shown then
            local plain = P.plain(w.__text)
            if plain == "4:06" then greyed = P.hasCode(w.__text, T.muted) end
            if plain == "2:17" and red == nil then red = P.hasCode(w.__text, T.danger) end
        end
    end
    check("a death after the pull was lost is grey", greyed == true)
    check("a counted death stays red", red == true)
end

-- ============================================================
print("5. Pull by pull: the cause of the death whose time is shown")
do
    -- UPDATED the Deep dive cleanup: Pull by pull is Coach Summary's Every
    -- pull; the cause list is section 1's rows, one a counted death
    P.draw("OVERVIEW")
    local r1
    for _, r in ipairs((NS.UI.ddDrawn or {}).pulls or {}) do if r.pull == 1 then r1 = r end end
    check("pull 1: first at 0:44, Caustic Waves", r1 and r1.died == "0:44" and r1.cause == "Caustic Waves",
        r1 and (tostring(r1.died) .. " " .. tostring(r1.cause)))
    check("not the 4:55 death's cause", r1 and r1.cause ~= "Spectral Coils")
    local txt = P.draw("SURVIVAL")
    local dd = NS.UI.ddDrawn or {}
    local at = {}
    for _, r in ipairs(dd.counted or {}) do
        if r.cause == "Venom Burst" then at[#at + 1] = NS.Clock(r.t) end
    end
    -- the two Venom Burst deaths, each row at its own 2:17
    check("\"both at 2:17\": two rows, each at 2:17", #at == 2 and at[1] == "2:17" and at[2] == "2:17", table.concat(at, ","))
    check("never \"earliest 2:17, latest 2:17\"", not txt:find("earliest 2:17, latest 2:17", 1, true))
    local s1 = (dd.sections or {})[1] or {}
    check("the answer: 3 deaths, Venom Burst 2 of them, a defensive ready at those 2",
        s1.answer == "3 deaths; Venom Burst killed you 2 times. 2 times a defensive was ready and you didn't press it.", s1.answer)
    check("never \"at all 2 of these deaths\"", not txt:find("at all 2 of these deaths", 1, true))
end

MM.Hist, NS.SelectedPull = realH, realSP
T.FoldOpen = realFO
print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.done("harness_dec26alive")
