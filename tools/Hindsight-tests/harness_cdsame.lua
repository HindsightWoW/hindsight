-- harness_cdsame.lua
--
-- ONE COOLDOWN COUNT (owner, Dec 27: Coach Summary's cooldowns card said
-- "1 missed", Quick Wins card 2 "2 missed"). Both count the Deep dive
-- timeline's rows by card 2's rule (NS.CoachCooldownRows): every cooldown
-- of 60 s or more, its top-player window or moment (a "box", as Obsidian
-- Scales' on Ula'tek), recharging never a miss. Coach Summary counted task
-- 12's windows only: no moments, every cooldown length, recharging as
-- missed. Checked on the demo's healer, the timeline made up:
--   * a missed window, a missed moment, a late window, one recharging, a
--     late 45 s cooldown, one on time: both chips "2 missed, 1 late"
--   * every one on time or recharging: both "2 of 2 on time", and Coach
--     Summary says it counts a minute or more
--   REWRITTEN (owner, Dec 28): recharging is never a miss, so it is never
--   in "of N" either, anywhere an "N of M on time" appears: was "2 of 3",
--   and Deep dive's "1 of 5" is now "1 of 4"
--   * Monday's last Ula'tek pull: 2 on time, 2 missed, 1 recharging:
--     "2 of 4 on time." on Deep dive, "2 missed" on both chips
--   * every one recharging: no count at all, grey "Recharging" on both
--     chips, and Deep dive says so
--   * one missed moment only: both "1 missed"
--   * Coach Summary still names the first one that isn't the #1 fix
--   * Deep dive's cooldown answer counts the same (owner, Dec 27: all
--     three always agree): "N of M on time", the same misses named, and
--     never a cooldown under a minute

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); NS.DemoToggle("healer"); print = P.realPrint

local function row(id, cat, o)
    o = o or {}
    local r = { id = id, realCd = o.cd or 120, cdFrom = "game", uses = 1, pressTimes = { 40 }, presses = {},
        windows = {}, kind = "burst", cd = o.cd or 120 }
    local w = { a = o.a or 30, b = o.b or 40, judged = true, box = o.box }
    if cat == "miss" then w.verdict, r.status, r.statusTone = "not used", "Not pressed", "gold"
    elseif cat == "late" then w.verdict, w.t, r.status, r.statusTone = "late", (o.b or 40) + 15, "Late", "gold"
    elseif cat == "recharging" then
        w.verdict, w.recharging = "not used", 50
        r.status, r.statusTone = "Pressed at 0:50, recharging at 2:10", "muted"
    else w.verdict, w.t, w.inside, r.status, r.statusTone = "inside", 35, true, "On time", "green" end
    r.pick, r.windows = w, { w }
    return r
end
-- the timeline, and task 12's windows as CooldownTiming gives them: every
-- row's window but the moments (a box isn't one of task 12's windows)
local function setup(rows)
    local ct = { any = true, same = true, stop = 300, rows = {}, ids = {} }
    for _, r in ipairs(rows) do
        ct.ids[r.id] = true
        if not r.pick.box then
            ct.rows[#ct.rows + 1] = { id = r.id, a = r.pick.a, b = r.pick.b, t = r.pick.t, verdict = r.pick.verdict,
                judged = true, recharging = r.pick.recharging }
        end
    end
    NS.CooldownTiming = function() return ct end
    NS.CooldownTimeline = function() return { rows = rows, timing = ct, stop = 300, moments = {} } end
end
local realCT, realTL, realCoach = NS.CooldownTiming, NS.CooldownTimeline, NS.Coach
-- the #1 fix is a death, so neither card leaves a cooldown out for it
NS.Coach = function() return { { id = "SURVIVAL:repeat:Slam", rung = 2, title = "Watch for Slam", tab = "SURVIVAL",
    proof = "4 of your last 10 counted deaths", check = "Deaths to Slam", basis = "Your own deaths", cause = "Slam" } } end
local function chips()
    HindsightCharDB.view = "focus"
    print = quiet; P.draw("OVERVIEW"); print = P.realPrint
    local summary = UI.nextPull and UI.nextPull.cards and UI.nextPull.cards[3]
    print = quiet; P.draw("EXECUTION"); print = P.realPrint
    local card2 = UI.board and UI.board.blocks and UI.board.blocks[2]
    return summary and summary.chip, card2 and card2.chip, summary
end
-- Deep dive's Casting page: its cooldown section's answer
local function deepAnswer()
    HindsightCharDB.view = "deep"
    print = quiet; P.draw("EXECUTION"); print = P.realPrint
    HindsightCharDB.view = "focus"
    for _, sec in ipairs((UI.ddDrawn or {}).sections or {}) do
        if sec.question == UI.DD_Q.cooldowns then return tostring(sec.answer or "") end
    end
    return ""
end

print("missed, a missed moment, late, recharging, a 45 s cooldown late, on time")
setup({ row(101, "miss"), row(102, "miss", { box = true, a = 100, b = 106 }), row(103, "late", { a = 150, b = 160 }),
    row(104, "recharging", { a = 200, b = 210 }), row(105, "late", { cd = 45, a = 220, b = 230 }), row(106, "ok") })
local s, q, card = chips()
check("Quick Wins card 2: \"2 missed, 1 late\"", q == "2 missed, 1 late", q)
check("Coach Summary: the same", s == q, s)
check("  amber", card and card.tone == "amber", card and card.tone)
check("  it names the first one, Spell 101", card and card.title == "Spell 101 missed", card and card.title)
local dd = deepAnswer()
check("Deep dive: \"1 of 4 on time.\" (card 2's rows: 2 missed, 1 late, 1 on time; not the recharging one, not the 45 s one)",
    dd:find("^1 of 4 on time%.") ~= nil, dd)
check("  it names the same two missed and the one late",
    dd:find("You missed Spell 101 at", 1, true) ~= nil and dd:find("Spell 102 at", 1, true) ~= nil
    and dd:find("You pressed Spell 103 at", 1, true) ~= nil, dd)
check("  and never the 45 s cooldown", dd:find("Spell 105", 1, true) == nil, dd)

print("every one on time or recharging")
setup({ row(101, "ok"), row(102, "ok", { box = true }), row(104, "recharging") })
s, q, card = chips()
check("Quick Wins card 2: \"2 of 2 on time\"", q == "2 of 2 on time", q)
check("Coach Summary: the same", s == q, s)
check("  green", card and card.tone == "green", card and card.tone)
dd = deepAnswer()
check("Deep dive: \"2 of 2 on time.\", nothing missed", dd:find("^2 of 2 on time%.") ~= nil
    and dd:find("missed", 1, true) == nil and dd:find("didn't press", 1, true) == nil, dd)
-- card 2's rule counts a minute or more; the line says so, as a shorter
-- cooldown can still be the #1 fix (Moonlight Chakram, set A)
local said = card and card.lines and card.lines[1] and NS.CoachRichText(card.lines[1]) or ""
check("  it says what it counts", said == "Every cooldown of a minute or more on time last pull.", said)

print("one missed moment only (Obsidian Scales on Ula'tek)")
setup({ row(363916, "miss", { box = true, a = 103, b = 109 }), row(106, "ok") })
s, q = chips()
check("Quick Wins card 2: \"1 missed\"", q == "1 missed", q)
check("Coach Summary: the same", s == q, s)
dd = deepAnswer()
check("Deep dive: \"1 of 2 on time.\", and it names Obsidian Scales' moment",
    dd:find("^1 of 2 on time%.") ~= nil and dd:find("You missed Spell 363916 at", 1, true) ~= nil, dd)

print("Monday's last Ula'tek pull: 2 on time, 2 missed, 1 recharging")
setup({ row(374968, "miss", { a = 100, b = 110 }), row(363916, "miss", { box = true, a = 103, b = 109 }),
    row(374227, "recharging", { a = 150, b = 160 }), row(357170, "ok"), row(363534, "ok") })
s, q, card = chips()
check("Quick Wins card 2: \"2 missed\"", q == "2 missed", q)
check("Coach Summary: the same", s == q, s)
dd = deepAnswer()
check("Deep dive: \"2 of 4 on time.\", the recharging one not in the 4", dd:find("^2 of 4 on time%.") ~= nil, dd)
check("  and never named as missed", dd:find("Spell 374227", 1, true) == nil, dd)

print("every one recharging")
-- UPDATED (owner, Dec 28): the wording for this case, "Each was still
-- recharging when top players press it. Saving it for that moment would
-- have it ready." (was "Each cooldown was still recharging at its window.")
setup({ row(104, "recharging"), row(107, "recharging", { a = 200, b = 210 }) })
s, q, card = chips()
check("Quick Wins card 2: grey \"Recharging\", no count", q == "Recharging", q)
check("Coach Summary: the same", s == q and card and card.tone == "grey", s)
local said2 = card and card.lines and card.lines[1] and NS.CoachRichText(card.lines[1]) or ""
check("  it says so", said2 == "Each was still recharging when top players press it. Saving it for that moment would have it ready.", said2)
dd = deepAnswer()
check("Deep dive: no \"of\" count, it says so", dd == "Each was still recharging when top players press it. Saving it for that moment would have it ready." , dd)
check("no \"0 of 0\" anywhere", not (q or ""):find("0 of 0", 1, true) and not (s or ""):find("0 of 0", 1, true)
    and not dd:find("0 of 0", 1, true))

NS.CooldownTiming, NS.CooldownTimeline, NS.Coach = realCT, realTL, realCoach
print = quiet; NS.DemoToggle("off"); print = P.realPrint
P.done("harness_cdsame")
