-- harness_stayalive.lua
--
-- Stay Alive in Focus (release 1, task 8; SPEC-2.0, "The screens" and
-- "Why a button wasn't pressed"). Top to bottom: the top counted cause,
-- worded as on Coach Summary; one line for the deaths after the pull was
-- lost; the last death that counted - when, what killed you, its last four
-- hits and who dealt them; what each defensive was doing.
--
--   - everything comes from NS.CoachSurvival(); the screen chooses nothing
--   - no hits saved: the time and cause only, no empty table
--   - defensives in the spec's words: "X was ready", "X: used at 0:40,
--     back at 2:10", "X: pressed too late"; nothing when the game won't
--     say; a death saved before release 1 never says "ready"
--   - no counted deaths: a calm card, no empty boxes
--   - 90 words at most, 12 px or larger, no overlapping text
--   - hits are kept for the newest death that counted, not only the
--     newest pull's deaths (MM.TrimRecaps)
--   - Deep dive's Stay Alive is unchanged

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local MM = NS.MM
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local SHOW = os.getenv("HS_SHOW_SCREENS")   -- print each screen (the report)

local function draw(name)
    HindsightCharDB.view = "focus"
    P.draw("SURVIVAL")
    local bad, words, lines = C.check(NS, UI.content.stayAlive)
    if SHOW then
        P.realPrint("  == " .. name .. ": " .. words .. " words")
        for _, l in ipairs(lines) do P.realPrint("     " .. l) end
    end
    return bad, words, lines
end
local function sound(name)
    local bad, words, lines = draw(name)
    check(name .. ": nothing overlaps, runs out of its box or is under 12 px", #bad == 0, bad[1])
    check(name .. ": under 90 words", words < 90, words)
    return lines, words
end
local function has(lines, s)
    for _, l in ipairs(lines) do if l:find(s, 1, true) then return true end end
    return false
end
local function any(lines, s)
    for _, l in ipairs(lines) do if l:lower():find(s, 1, true) then return true end end
    return false
end

-- ---- saved history for Ula'tek on Mythic, the way the game keeps it --------
local KEY = "3492-16"
-- one death of yours at t, before anyone else (counted) or after three
-- others (lost)
local function pull(dur, death, lost)
    local gd = {}
    if death then
        local others = lost and { 10, 11, 12 } or { death.t + 20, death.t + 21, death.t + 22 }
        for j, t in ipairs(others) do gd[#gd + 1] = { name = "Raider" .. j, t = t } end
        gd[#gd + 1] = { name = "Tester", t = death.t + 0.3 }
        table.sort(gd, function(a, b) return a.t < b.t end)
    end
    return { duration = dur, success = false, deaths = { death }, groupDeaths = gd, groupSize = 20 }
end
local function useHistory(pulls)
    HindsightCharDB.coachFollow = {}
    for i, p in ipairs(pulls) do
        p.ts = 1000 + i
        p.date = string.format("2026-12-01 20:%02d", i % 60)
    end
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
    for _, e in ipairs(NS.Encounters()) do
        if tostring(e.id) == "3492" then
            print = quiet; NS.SetEncounter(e.id); print = P.realPrint
        end
    end
end
local function clearHistory() MythicMirrorCharDB.encounters[KEY] = nil; HindsightCharDB.coachFollow = {} end

-- a death saved by release 1: the hits, what was pressed, each defensive
local function richDeath(t)
    return {
        t = t, cause = "Caustic Waves (Ula'tek)", spellName = "Caustic Waves", causeID = 1292403,
        recap = {
            { name = "Fester Burst", src = "Ula'tek", amt = 98000 },
            { name = "Rattler Slam", src = "Gore Rattle", amt = 120000 },
            { name = MM.MELEE_LABEL, src = "Blightscale Viper", amt = 64000 },
            { name = MM.MELEE_LABEL, src = "Blightscale Viper", amt = 71000 },
            { name = "Fester Burst", src = "Ula'tek", amt = 105000 },
            { name = "Caustic Waves", src = "Ula'tek", amt = 412000 },
        },
        pressedChecked = true,
        pressed = { { sid = 3, name = "Time Spiral", ago = 8 }, { sid = 2, name = "Renewing Blaze", ago = 1.2 } },
        tools = {
            { name = "Obsidian Scales", sid = 1, kind = "spell", ready = true },
            { name = "Renewing Blaze", sid = 2, kind = "spell", ready = false, remain = 88 },
            { name = "Time Spiral", sid = 3, kind = "spell", ready = false, remain = 40 },
            { name = "Rescue", sid = 4, kind = "spell", unknown = true, why = "it may have recharged" },
            { name = "Blessing of Sacrifice", sid = 5, kind = "spell", ready = true, external = true },
        },
    }
end

-- ============================================================
print("1. every role's demo, and the first run")
local firstLines = sound("first run")
check("first run: a calm card, nothing else", has(firstLines, "No deaths on this boss")
    and #firstLines == 2, #firstLines)
for _, sc in ipairs({ "dps", "healer", "tank", "dps key", "healer key", "tank key" }) do
    print = quiet; NS.DemoToggle(sc); print = P.realPrint
    local lines = sound("demo " .. sc)
    local st = NS.CoachSurvival()
    if st.top then check("demo " .. sc .. ": the card is the coach's", has(lines, st.top.title)) end
    if sc:find("key") then
        check("demo " .. sc .. ": a key says key, never pull", not any(lines, "pull"))
        -- the card and the last death agree: the newest counted death
        -- the card's death and the last one are the same: said once
        -- (owner, after task 8), on the last-death line
        check("demo " .. sc .. ": the last death is the card's, 10:24, said once",
            has(lines, "at 10:24, on the last key") and not has(lines, "It killed you at"))
    end
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

-- ============================================================
print("2. a death with hits saved")
do
    clearHistory()
    useHistory({ pull(200, { t = 30, cause = "Fester Burst", spellName = "Fester Burst", causeID = 1310763 }),
                 pull(180, richDeath(72.4)) })
    local lines = sound("a death with hits saved")
    check("the card: the coach's rung 5, as on Coach Summary",
        has(lines, "FOR NEXT PULL") and has(lines, "Watch for Caustic Waves"))
    check("the same death as the last one: its proof left out, said once below",
        not has(lines, "It killed you at") and has(lines, "at 1:12, on the last pull"))
    check("Coach Summary still says it", (NS.Coach()[1] or {}).proof == "It killed you at 1:12 on the last pull")
    check("when and what: at 1:12, on the last pull", has(lines, "Caustic Waves  \194\183  at 1:12, on the last pull"))
    -- the last four hits, oldest first, each with who dealt it
    check("four hits, not six", has(lines, "Blightscale Viper  \194\183  64K") and not has(lines, "Rattler Slam"))
    check("the killing blow last, with its source", lines[#lines - 4] and lines[#lines - 4]:find("^Caustic Waves  \194\183  Ula'tek  \194\183  412K"),
        lines[#lines - 4])
    local st = NS.CoachSurvival()
    check("the hits are the last four saved", #st.last.hits == 4 and st.last.hits[4].amt == 412000)
    -- the spec's table, in its order: ready, too late, then cooldowns
    local d = st.last.defensives
    check("ready, and you died", d[1] == "Obsidian Scales was ready", d[1])
    check("pressed in the last two seconds", d[2] == "Renewing Blaze: pressed too late", d[2])
    check("on cooldown, pressed 8 s before: used at, back at", d[3] == "Time Spiral: used at 1:04, back at 1:52", d[3])
    check("the game won't say: nothing", not any(lines, "rescue") and not any(lines, "can't tell"))
    check("a group tool: left out", not any(lines, "sacrifice"))
    check("on screen under DEFENSIVES", has(lines, "DEFENSIVES") and has(lines, "Obsidian Scales was ready")
        and has(lines, "Time Spiral: used at 1:04, back at 1:52"))
    check("the card does not open its own tab", UI.stayParts.card.tab == nil)
    -- what the card says is what the coach handed it
    local realCoach = NS.Coach
    NS.Coach = function() return { { id = "x", rung = 2, title = "Watch for Handed In", proof = "3 of your last 10 counted deaths",
        check = "Deaths to Handed In", basis = "Your own deaths", tab = "SURVIVAL", cause = "Handed In" } } end
    local _, _, handedLines = draw("handed in")
    check("the card shows the coach's item and works out nothing", has(handedLines, "Watch for Handed In"))
    NS.Coach = realCoach
end

-- ============================================================
print("3. no hits saved: the time and cause, and no empty table")
do
    local d = richDeath(72.4)
    d.recap = nil
    clearHistory()
    useHistory({ pull(180, d) })
    local lines = sound("no hits saved")
    check("when and what", has(lines, "Caustic Waves  \194\183  at 1:12, on the last pull"))
    local hitRows = 0
    for _, e in ipairs(UI.coachLayout) do if e.key:find("^last%.hit") then hitRows = hitRows + 1 end end
    check("no hit rows at all", hitRows == 0, hitRows)
    check("the panel holds the one line", (function()
        for _, e in ipairs(UI.coachLayout) do if e.key == "last" then return e.h < 60 end end
        return false
    end)())
end

-- ============================================================
print("4. no counted deaths: calm, with no empty boxes")
do
    clearHistory()
    useHistory({ pull(200, { t = 90, cause = "Caustic Waves", spellName = "Caustic Waves" }, true),
                 pull(180, { t = 95, cause = "Fester Burst", spellName = "Fester Burst" }, true) })
    local lines = sound("no counted deaths")
    check("says so", has(lines, "No deaths that counted"))
    check("one line for the deaths after the pull was lost", has(lines, "2 deaths came after the pull was lost"))
    check("no last death, no defensives, no empty box",
        not has(lines, "LAST DEATH THAT COUNTED") and not has(lines, "DEFENSIVES") and #lines == 3, #lines)
    check("grey, not the fix's amber", P.plain(UI.stayParts.card.label.__text) == "DEATHS"
        and P.hasCode(UI.stayParts.card.label.__text, T.muted))
    clearHistory()
    useHistory({ pull(200), pull(210) })
    lines = sound("no deaths")
    check("no deaths at all: says so", has(lines, "No deaths on this boss") and #lines == 2, #lines)
end

-- ============================================================
print("5. a death saved before release 1 never says ready")
do
    local d = richDeath(72.4)
    d.pressedChecked, d.pressed = nil, nil
    clearHistory()
    useHistory({ pull(180, d) })
    local lines = sound("a death saved before release 1")
    check("no 'ready' anywhere", not any(lines, "ready"))
    check("and no defensives section: its cooldown reads came from the same wrong code",
        not has(lines, "DEFENSIVES"))
    check("its hits still show", has(lines, "Caustic Waves  \194\183  Ula'tek  \194\183  412K"))
end

-- ============================================================
print("6. the defensives table, one case at a time")
do
    local D = NS.CoachDefensives
    local function one(tools, pressed, checked)
        return D({ t = 100, pressedChecked = checked == nil and true or checked, pressed = pressed or {}, tools = tools })
    end
    local r = one({}, {})
    check("nothing pressed, and that was saved: what the casts prove",
        r[1] == "No defensive pressed in the 10 seconds before" and #r == 1, r[1])
    r = one({ { name = "Obsidian Scales", sid = 1, ready = true } }, {})
    check("then: ready", r[2] == "Obsidian Scales was ready", r[2])
    r = one({ { name = "Obsidian Scales", sid = 1, ready = false, remain = 30 } }, {})
    check("on cooldown, pressed before the 10 s saved", r[2] == "Obsidian Scales: on cooldown, back at 2:10", r[2])
    r = one({ { name = "Obsidian Scales", sid = 1, ready = false, remain = 90 } }, { { sid = 1, name = "Obsidian Scales", ago = 6 } })
    check("on cooldown, pressed 6 s before", r[1] == "Obsidian Scales: used at 1:34, back at 3:10", r[1])
    r = one({ { name = "Obsidian Scales", sid = 1, ready = false, remain = 90 } }, { { sid = 1, name = "Obsidian Scales", ago = 2 } })
    check("pressed 2 s before: too late", r[1] == "Obsidian Scales: pressed too late", r[1])
    r = one({ { name = "Obsidian Scales", sid = 1, ready = false, remain = 90 } }, { { sid = 1, name = "Obsidian Scales", ago = 2.1 } })
    check("2.1 s before: used, not too late", r[1] == "Obsidian Scales: used at 1:37, back at 3:10", r[1])
    r = one({ { name = "Obsidian Scales", sid = 1, unknown = true } }, { { sid = 9, name = "X", ago = 9 } })
    check("can't tell: nothing", #r == 1 and r[1] == "X: used at 1:31", r[1])
    r = one({ { name = "Obsidian Scales", sid = 1, active = true } }, { { sid = 1, name = "Obsidian Scales", ago = 4 } })
    check("pressed, still up: used at", r[1] == "Obsidian Scales: used at 1:36", r[1])
    r = one({ { name = "Obsidian Scales", sid = 1, ready = true } }, nil, false)
    check("no cast log: ready, no line about presses", r[1] == "Obsidian Scales was ready" and #r == 1, r[1])
    r = D({ t = 100, tools = { { name = "Obsidian Scales", sid = 1, ready = true } } })
    check("saved before release 1: nothing", #r == 0, r[1])
    r = one({ { name = "Pain Suppression", sid = 1, ready = true, external = true } }, {})
    check("a group tool: nothing but the presses line", #r == 1, r[2])
end

-- ============================================================
print("7. hits are kept for the newest death that counted")
do
    local TR = MM.TrimRecaps
    check("MM.TrimRecaps exists", type(TR) == "function")
    local function withRecap(t) return { t = t, spellName = "Caustic Waves", recap = { { name = "Caustic Waves" } } } end
    local a = pull(200, withRecap(60))              -- counted
    local b = pull(190, withRecap(70), true)        -- lost: after three others
    local list = { a, b }
    TR(list, false, KEY)
    check("the newest pull keeps its hits", b.deaths[1].recap ~= nil)
    check("the newest counted death keeps its hits, on an older pull", a.deaths[1].recap ~= nil)
    local c = pull(180, withRecap(80))             -- a newer counted death
    list[3] = c
    TR(list, false, KEY)
    check("a newer counted death: the older one's hits go", a.deaths[1].recap == nil)
    check("and the lost pull's, no longer the newest", b.deaths[1].recap == nil)
    check("the newest keeps its own", c.deaths[1].recap ~= nil)
    list[4] = pull(170)
    TR(list, false, KEY)
    check("a clean pull erases nothing", c.deaths[1].recap ~= nil)
    -- keys: each death judged in its own fight; no group data, all count
    local r1 = { deaths = { withRecap(100) }, groupDeaths = {} }
    local r2 = { deaths = { withRecap(200), withRecap(150) }, groupDeaths = {} }
    TR({ r1, r2 }, true)
    check("keys: the newest key keeps every death's hits", r2.deaths[1].recap and r2.deaths[2].recap)
    check("keys: an older key's go", r1.deaths[1].recap == nil)
end

-- ============================================================
print("8. the top card when the coach has no death fix")
do
    -- one counted death two pulls back: no repeat, and the last pull's
    -- death came after it was lost, so no rung 5
    clearHistory()
    useHistory({ pull(200, { t = 40, cause = "Fester Burst", spellName = "Fester Burst", causeID = 1310763 }),
                 pull(190, { t = 95, cause = "Caustic Waves", spellName = "Caustic Waves" }, true) })
    local lines = sound("the top counted cause")
    check("TOP CAUSE, worded as the coach words it", has(lines, "TOP CAUSE") and has(lines, "Watch for Fester Burst")
        and has(lines, "1 of your 1 counted deaths"))
    -- amber is the coach's fix only (SPEC, colours): this is not one
    check("TOP CAUSE is grey, not amber", P.hasCode(UI.stayParts.card.label.__text, T.muted)
        and not P.hasCode(UI.stayParts.card.label.__text, T.gold))
    check("the last death that counted, 2 pulls ago", has(lines, "Fester Burst  \194\183  at 0:40, 2 pulls ago"))
    check("and the lost line", has(lines, "1 death came after the pull was lost"))
end

-- ============================================================
print("9. long names stay inside the limits")
do
    local d = richDeath(72.4)
    local long = "The Exceedingly Long And Winding Name Of A Boss Ability That Never Ends"
    d.cause, d.spellName, d.causeID = long, long, 77
    for _, h in ipairs(d.recap) do h.name, h.src = long, "A Source With A Very Long Name Indeed" end
    for _, tl in ipairs(d.tools) do tl.name = "A Defensive With An Unusually Long Name" .. tl.sid end
    clearHistory()
    useHistory({ pull(180, d) })
    sound("long names")
end

-- ============================================================
print("10. the Ula'tek fixture")
do
    local F = dofile("fixture_counted_deaths.lua")
    local B = F[KEY]
    local pulls = dofile("fixture_pulls.lua")(B, MM)
    clearHistory()
    useHistory(pulls)
    local lines = sound("Ula'tek, saved history")
    local st = NS.CoachSurvival()
    check("the card is the coach's death fix", st.top and has(lines, st.top.title), st.top and st.top.title)
    check("88 of 101 deaths came after the pull was lost", has(lines, "88 deaths came after the pull was lost"))
    check("a repeat (rung 2) is not the last death: its proof stays", has(lines, "4 of your last 10 counted deaths"))
    check("the last counted death is named", st.last and st.last.cause and has(lines, "LAST DEATH THAT COUNTED"))
    -- the fixture's deaths keep no hits and say nothing of what was pressed
    check("no hits saved: no rows", not has(lines, "\194\183  Ula'tek  \194\183"))
    check("saved before release 1: no defensives", not has(lines, "DEFENSIVES"))
    -- pull by pull, as MM_Core's EndPull moves the follow-up on: the card
    -- is Coach Summary's death fix with its follow-up line
    clearHistory()
    useHistory({})
    local enc = { key = KEY, name = "Ula'tek", pulls = {} }
    for i, p in ipairs(pulls) do
        p.ts, p.date = 1000 + i, string.format("2026-12-01 20:%02d", i % 60)
        enc.pulls[#enc.pulls + 1] = p
        NS.CoachAfterPull(KEY, enc)
    end
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
    lines = sound("Ula'tek, pull by pull")
    st = NS.CoachSurvival()
    local summaryHead
    for _, it in ipairs(NS.Coach()) do if it.tab == "SURVIVAL" then summaryHead = it; break end end
    check("the card is Coach Summary's death fix", summaryHead and st.top and st.top.title == summaryHead.title,
        st.top and st.top.title)
    -- "It killed you 2 pulls ago" is the Viper death the last line names
    check("carried over, the same death: the proof once, below", summaryHead.proof == "It killed you 2 pulls ago"
        and st.top.proof == nil and not has(lines, "It killed you 2 pulls ago")
        and has(lines, "Blightscale Viper  \194\183  at 2:16, 2 pulls ago"))
    clearHistory()
end

-- ============================================================
print("11. Focus only: Deep dive and the other tabs never show it")
do
    clearHistory()
    useHistory({ pull(180, richDeath(72.4)) })
    HindsightCharDB.view = "focus"
    P.draw("SURVIVAL")
    check("drawn in Focus", UI.content.stayAlive.__shown)
    P.draw("OVERVIEW")
    check("gone on another tab", not UI.content.stayAlive.__shown)
    HindsightCharDB.view = "deep"
    P.draw("SURVIVAL")
    check("gone in Deep dive", not UI.content.stayAlive.__shown)
    check("Deep dive draws the 1.10.4 tab", P.screen():find("Caustic Waves", 1, true) ~= nil)
    HindsightCharDB.view = nil
    clearHistory()
end

P.done("harness_stayalive")
