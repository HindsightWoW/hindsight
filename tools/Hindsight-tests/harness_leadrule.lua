-- harness_leadrule.lua
--
-- ONE LEAD RULE (owner's Sunday raid review, item 4). Coach Summary's Stay
-- Alive card led with "Blightscale Viper" and Stay Alive Focus with
-- "Caustic Waves · TOP CAUSE · 1 of your 4 counted deaths": four causes,
-- one death each. Now both lead with the same cause (NS.CoachLeadCause):
--   * of the causes not yet fixed, the most deaths
--   * on a tie the one the game marks telegraphed, its reason "The game
--     marks it as telegraphed: it can be dodged. It killed you at 0:44 on
--     pull 1.", on Focus and at the start of the card's line
--   * a fixed cause never leads (owner, Dec 28); then the newest, "It
--     killed you at 4:34 on pull 4."
--   * never "1 of your N" as the reason when they tie; a lead on its count
--     keeps "2 of your 5 counted deaths"
-- Made-up pulls in the shape the game saves them, as harness_summary.

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

local KEY = "3492-16"
local function pull(dur, deaths, tg)
    local ds, gd = {}, {}
    for _, d in ipairs(deaths) do
        ds[#ds + 1] = { t = d[1], cause = d[2], spellName = d[2], blizzAvoidable = tg and true or nil }
        gd[#gd + 1] = { name = "Tester", t = d[1] + 0.3 }
    end
    gd[#gd + 1] = { name = "Raider1", t = dur - 1 }
    return { duration = dur, success = false, deaths = ds, groupDeaths = gd, groupSize = 20 }
end
local function useHistory(pulls, done)
    HindsightCharDB.coachFollow = {}
    for i, p in ipairs(pulls) do
        p.ts = 1000 + i
        p.date = string.format("2026-12-01 20:%02d", i % 60)
    end
    MythicMirrorCharDB.encounters[KEY] = { name = "Ula'tek", pulls = pulls }
    if done then
        local st = NS.CoachFollowState(KEY)
        for _, nm in ipairs(done) do st.done[nm] = 1001 end
    end
    for _, e in ipairs(NS.Encounters()) do
        if tostring(e.id) == "3492" then print = quiet; NS.SetEncounter(e.id); print = P.realPrint end
    end
end
-- the #1 fix is a casting one, so no death item: the top cause is the lead
local realCoach = NS.Coach
NS.Coach = function(c)
    if type(c) == "table" and c.deaths then return {} end
    return { { id = "a", rung = 3, title = "Use Alpha Strike more", proof = "You used it 1 time; top players 4 or more",
        check = "Uses of Alpha Strike", basis = "Top players on Mythic", tab = "EXECUTION", spellID = 1, name = "Alpha Strike" } }
end
local function screens()
    local sv = NS.CoachSurvival()
    HindsightCharDB.view = "focus"
    print = quiet; P.draw("OVERVIEW"); print = P.realPrint
    local card = UI.nextPull and UI.nextPull.cards and UI.nextPull.cards[1]
    return sv.top, card
end
local function line1(card) return card and card.lines and card.lines[1] and NS.CoachRichText(card.lines[1]) or "" end

local SUNDAY = function() return {
    pull(200, { { 44, "Caustic Waves" } }, true),
    pull(200, { { 111, "Blightscale Viper" } }),
    pull(260, { { 218, "Blight Vein" } }),
    pull(300, { { 274, "Dread Roar" } }),
} end

print("four causes, one death each; Caustic Waves telegraphed")
useHistory(SUNDAY())
local top, card = screens()
check("Stay Alive Focus: \"Watch for Caustic Waves\"", top and top.title == "Watch for Caustic Waves", top and top.title)
check("  its reason: telegraphed, then when it killed you",
    top and top.proof == "The game marks it as telegraphed: it can be dodged. It killed you at 0:44 on pull 1.", top and top.proof)
check("  never \"1 of your 4\"", top and not tostring(top.proof):find("of your", 1, true), top and top.proof)
check("Coach Summary's card leads with the same cause", card and card.cause == "Caustic Waves", card and card.title)
check("  and says why first", line1(card):find("^The game marks it as telegraphed: it can be dodged%. ") ~= nil, line1(card))

print("Caustic Waves fixed: it never leads; the newest of the rest")
useHistory(SUNDAY(), { "Caustic Waves" })
top, card = screens()
check("Stay Alive Focus: \"Watch for Dread Roar\"", top and top.title == "Watch for Dread Roar", top and top.title)
check("  \"It killed you at 4:34 on pull 4.\"", top and top.proof == "It killed you at 4:34 on pull 4.", top and top.proof)
check("Coach Summary's card: the same", card and card.cause == "Dread Roar", card and card.title)
check("  no telegraph sentence for it", not line1(card):find("telegraphed", 1, true), line1(card))

print("a cause with more deaths leads on its count")
local more = SUNDAY()
more[#more + 1] = pull(200, { { 120, "Blight Vein" } })
useHistory(more)
top, card = screens()
check("Stay Alive Focus: \"Watch for Blight Vein\", \"2 of your 5 counted deaths\"", top and top.title == "Watch for Blight Vein"
    and top.proof == "2 of your 5 counted deaths", top and (top.title .. " / " .. tostring(top.proof)))
check("Coach Summary's card: the same", card and card.cause == "Blight Vein", card and card.title)

print("the rule itself")
local rows = { { name = "A", n = 1, members = { {} } }, { name = "B", n = 1, members = { { blizzAvoidable = 1 } } } }
local lead = NS.CoachLeadCause(rows, {})
check("a tie: the telegraphed one, marked tied", lead and lead.name == "B" and lead.tie and lead.tg, lead and lead.name)
lead = NS.CoachLeadCause(rows, { B = 1 })
check("the telegraphed one fixed: the other, no tie left", lead and lead.name == "A" and not lead.tie, lead and lead.name)
check("all fixed: none", NS.CoachLeadCause(rows, { A = 1, B = 1 }) == nil)

NS.Coach = realCoach
MythicMirrorCharDB.encounters[KEY] = nil; HindsightCharDB.coachFollow = {}
P.done("harness_leadrule")
