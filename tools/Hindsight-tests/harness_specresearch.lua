-- harness_specresearch.lua
--
-- From the spec research (docs/coach/specs/), Dec 25:
--   1. Stay Alive's defensive line names the moments, not a count: the
--      times where more than half of the top players still in the fight
--      press that defensive (bighits.py: prof.defMoments). Only on the
--      moments' own difficulty, a raid boss, the data's spec. Under a death
--      fix only when a moment is within 15 s of that death (harness_dec23
--      section 7 checks the card itself)
--   2. burst alignment for damage dealers: two cooldowns top players press
--      together (burstpairs.py: prof.burstPairs); the coach says so when
--      the pull's presses drifted past the pair's limit
--   3. your plan for next pull: the kept windows and the defensives'
--      moments as lines, phase 1 only, and the note in MRT's and NSRT's
--      formats; 4. drawn in Deep dive with a box to copy

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint

-- ============================================================
print("1. a defensive's moments")
do
    local prof = { defMomentsDiff = "mythic",
        defMoments = { ["363916"] = { { 213, 60 }, { 102, 55 }, { 130, 70 } } } }
    local pull = { kind = "boss", difficultyID = 16, specKey = "Evoker:Preservation" }
    local ms = NS.DefensiveMoments(363916, pull, prof)
    check("three moments, in time order", ms and #ms == 3 and ms[1].t == 102 and ms[2].t == 130 and ms[3].t == 213)
    check("each with its share of top players", ms and ms[2].pct == 70)
    check("another defensive: none", NS.DefensiveMoments(374348, pull, prof) == nil)
    check("a Heroic pull against Mythic moments: none",
        NS.DefensiveMoments(363916, { kind = "boss", difficultyID = 15 }, prof) == nil)
    check("a key: none", NS.DefensiveMoments(363916, { kind = "key", difficultyID = 16 }, prof) == nil)
    check("no difficulty in the data: none",
        NS.DefensiveMoments(363916, pull, { defMoments = prof.defMoments }) == nil)
    -- the data's own spec only, as the cooldown windows
    local realMP = NS.MyProfile
    NS.MyProfile = function() return prof, "Evoker:Devastation" end
    check("a pull on another spec than the data's: none", NS.DefensiveMoments(363916, pull) == nil)
    NS.MyProfile = function() return prof, "Evoker:Preservation" end
    check("the data's spec: its moments", NS.DefensiveMoments(363916, pull) ~= nil)
    NS.MyProfile = realMP

    -- the card's thing to do: only a moment at its death or up to 15 s
    -- before it, never after (screenshot fix 1, Dec 26: "1:43 can't help a
    -- 1:37 death"). Rewritten from "within 15 s either side, then the most
    -- pressed": the old checks named 1:42 under a 1:37 death, and 2:10
    -- under a 3:20 one. The wording is the same.
    local uses = { line = { { "x" } }, name = "Obsidian Scales", sid = 363916, pull = pull, prof = prof, reach = 600,
        moments = ms }
    local head = { tab = "SURVIVAL", cause = "Mother's Wrath" }
    local realDA = NS.CoachDeathAt
    local function action(t)
        NS.CoachDeathAt = function() return t end
        local a = NS.CoachDefUsesAction(head, uses)
        NS.CoachDeathAt = realDA
        return a and NS.CoachRichText(a)
    end
    check("death at 1:37: 1:42 is after it, so nothing under the death", action(97) == nil, action(97))
    check("death at 1:45: 1:42 is 3 s before it",
        action(105) == "Top players press Obsidian Scales at 1:42 on this boss. You didn't press it.", action(105))
    check("death at 3:40: only 3:33, 7 s before (2:10 is 90 s before)",
        action(220) == "Top players press Obsidian Scales at 3:33 on this boss. You didn't press it.", action(220))
    check("16 s after the moment: not under the death", action(146) == nil, action(146))
    check("15 s exactly: under it", action(145) ~= nil)
    check("at the death itself: under it", action(130) ~= nil)
    uses.reach = 200
    check("a moment past your longest pull is never named", action(220) == nil, action(220))
    uses.reach = 600
    check("no death time on the card: not under it", action(nil) == nil)
    head.fixed = true
    check("a fixed card: not under it", action(97) == nil)
end

-- ============================================================
print("2. burst alignment for damage dealers")
do
    local BOS, FF = 1249658, 279302
    local prof = { burstPairsDiff = "mythic", burstPairs = { { BOS, FF, 5 } } }
    local function pull(at, id, extra)
        local p = { kind = "boss", difficultyID = 16, duration = 300, castAt = at, castID = id }
        for k, v in pairs(extra or {}) do p[k] = v end
        return p
    end
    check("pressed together: no drift",
        NS.BurstDrift(pull({ 20, 22, 140, 141 }, { BOS, FF, BOS, FF }), prof) == nil)
    local r = NS.BurstDrift(pull({ 20, 22, 140, 180 }, { BOS, FF, BOS, FF }), prof)
    check("the second Breath 40 s from the nearest Fury: drifted 40 s",
        r and r.a == BOS and r.b == FF and r.at == 140 and r.apart == 40, r and r.apart)
    check("5 s apart: within the limit", NS.BurstDrift(pull({ 20, 25 }, { BOS, FF }), prof) == nil)
    check("6 s apart: past it", NS.BurstDrift(pull({ 20, 26 }, { BOS, FF }), prof) ~= nil)
    check("a Breath in the last 5 s before you died isn't judged",
        NS.BurstDrift(pull({ 20, 22, 140 }, { BOS, FF, BOS }, { diedAt = 143 }), prof) == nil)
    check("a Fury after you died doesn't count",
        NS.BurstDrift(pull({ 20, 100 }, { BOS, FF }, { diedAt = 60 }), prof) == nil)
    check("Fury never pressed: not judged", NS.BurstDrift(pull({ 20 }, { BOS }), prof) == nil)
    check("a Heroic pull against Mythic pairs: not judged",
        NS.BurstDrift(pull({ 20, 60 }, { BOS, FF }, { difficultyID = 15 }), prof) == nil)
    check("a key: not judged", NS.BurstDrift(pull({ 20, 60 }, { BOS, FF }, { kind = "key" }), prof) == nil)
    check("no pairs for the spec: nothing", NS.BurstDrift(pull({ 20, 60 }, { BOS, FF }), {}) == nil)

    -- the coach's line, damage dealers only
    local realSN = NS.SpellName
    NS.SpellName = function(id)
        if id == BOS then return "Breath of Sindragosa" elseif id == FF then return "Frostwyrm's Fury" end
        return realSN and realSN(id)
    end
    local it = NS.CoachAlignFix({ role = "DAMAGER", unit = "pull", align = r })
    check("the title: what to do", it and it.title == "Press Breath of Sindragosa with Frostwyrm's Fury", it and it.title)
    check("the proof, word for word", it and it.proof
        == "Top players press Breath of Sindragosa with Frostwyrm's Fury. Yours were 40 s apart", it and it.proof)
    check("one number in the proof", it and select(2, it.proof:gsub("%d+", "")) == 1)
    check("a cooldown fix: rung 3, on Deep dive's casting tab", it and it.rung == 3 and it.tab == "EXECUTION")
    check("no follow-up code, never the cooldown's own uses", it and NS.CoachFixCode(it) == nil)
    check("a healer: not said", NS.CoachAlignFix({ role = "HEALER", unit = "pull", align = r }) == nil)
    check("a tank: not said", NS.CoachAlignFix({ role = "TANK", unit = "pull", align = r }) == nil)
    check("nothing drifted: not said", NS.CoachAlignFix({ role = "DAMAGER", unit = "pull" }) == nil)
    NS.SpellName = realSN
end

-- ============================================================
print("3. your plan for next pull")
do
    local SCALES, ZEPHYR, DIL, STASIS = 363916, 374227, 357170, 370537
    local prof = {
        cdWindowsDiff = "mythic", cdWindows = { { STASIS, -1, 4 }, { DIL, 84, 100 }, { STASIS, 140, 160 } },
        defMomentsDiff = "mythic", defMoments = { [tostring(SCALES)] = { { 130, 70 }, { 213, 100 } },
            [tostring(ZEPHYR)] = { { 131, 65 } } },
        phases = { ["1"] = { sec = 0, samples = 20 }, ["2"] = { sec = 200, samples = 20 } },
    }
    local pull = { kind = "boss", difficultyID = 16, encounterID = 3445 }
    local plan = NS.NextPullPlan(pull, prof)
    local realSN = NS.SpellName
    local NAMES = { [SCALES] = "Obsidian Scales", [ZEPHYR] = "Zephyr", [DIL] = "Time Dilation", [STASIS] = "Stasis" }
    NS.SpellName = function(id) return NAMES[id] or (realSN and realSN(id)) end
    local text = plan and NS.PlanText(plan) or {}
    -- follow-up 2 to the Dec 26 fixes (owner): each press at its own time,
    -- as every other screen says it; presses within 3 s used to join a line
    -- at the first one's time ("2:10 Obsidian Scales, Zephyr", Zephyr's 2:11)
    check("windows and moments, in time order, each at its own time",
        table.concat(text, " | ") == "1:24 Time Dilation | 2:10 Obsidian Scales | 2:11 Zephyr | 2:20 Stasis",
        table.concat(text, " | "))
    check("a window that starts before the pull: no line", not table.concat(text, " "):find("0:00"))
    check("3:33 is after the phase change at 3:20: left out, and said", plan and plan.cut == true and plan.phaseAt == 200)
    check("MRT: one line a time, its spells",
        NS.PlanNote(plan, "mrt") == "{time:1:24} {spell:357170}\n{time:2:10} {spell:363916}\n{time:2:11} {spell:374227}\n{time:2:20} {spell:370537}",
        NS.PlanNote(plan, "mrt"))
    check("NSRT: the header, then one line a spell, in seconds, phase 1, your name",
        NS.PlanNote(plan, "nsrt", "Kaelis", "Ula'tek") == "EncounterID:3445;Difficulty:Mythic;Name:Ula'tek;\n"
            .. "time:84;ph:1;tag:Kaelis;spellid:357170;\ntime:130;ph:1;tag:Kaelis;spellid:363916;\n"
            .. "time:131;ph:1;tag:Kaelis;spellid:374227;\ntime:140;ph:1;tag:Kaelis;spellid:370537;",
        NS.PlanNote(plan, "nsrt", "Kaelis", "Ula'tek"))
    prof.phases = nil
    plan = NS.NextPullPlan(pull, prof)
    check("no phase change: every line, none cut (5: 2:11 is its own line)", plan and #plan.lines == 5 and not plan.cut, plan and #plan.lines)
    -- two presses in the same second still share a line
    prof.defMoments[tostring(ZEPHYR)] = { { 130, 65 } }
    plan = NS.NextPullPlan(pull, prof)
    check("the same second: one line, both spells", plan and NS.PlanText(plan)[2] == "2:10 Obsidian Scales, Zephyr",
        plan and NS.PlanText(plan)[2])
    check("a Heroic pull against Mythic data: no plan",
        NS.NextPullPlan({ kind = "boss", difficultyID = 15 }, prof) == nil)
    check("a key: no plan", NS.NextPullPlan({ kind = "key", difficultyID = 16 }, prof) == nil)
    check("nothing kept for this boss: no plan", NS.NextPullPlan(pull, {}) == nil)
    NS.SpellName = realSN
end

print("4. the plan in Deep dive, with a box to copy")
do
    local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end
    demo("dps")
    local realNP, realSN = NS.NextPullPlan, NS.SpellName
    NS.SpellName = function(id) if id == 363916 then return "Obsidian Scales" end return realSN and realSN(id) end
    NS.NextPullPlan = function() return { lines = { { t = 130, ids = { 363916 } } }, cut = true, phaseAt = 200,
        encID = 3445, diffName = "Mythic" } end
    HindsightCharDB.view = "deep"
    NS.UI.planFormat = "mrt"
    local text = P.draw("EXECUTION")
    local d = NS.UI.planDrawn
    check("drawn under its title", text:find(NS.UI.PLAN_TITLE, 1, true) ~= nil)
    check("the line", d and d.lines[1] == "2:10 Obsidian Scales", d and d.lines[1])
    -- REWRITTEN again (owner, Dec 27, after 5891a0f): the plan is one row
    -- of time chips under the timeline (look/screens/deepdive/
    -- DDCasting.html), with no Draft pill and no line of its own: both are
    -- in section 1's "?" help ("draft until it's tested" below)
    -- UPDATED the Deep dive cleanup (owner, Dec 26): no paragraphs on the
    -- page; the phase note is in section 1's "?" help
    local h1 = table.concat((((NS.UI.ddDrawn or {}).sections or {})[1] or {}).help or {}, "\n")
    check("marked a draft: in the help, no pill on the row", h1:find("draft until it's tested in game", 1, true) ~= nil
        and text:find("\nDraft\n", 1, true) == nil and d.draft == nil, d and d.draft)
    check("its line, in the help, not on the page", d and d.intro == "From top players' timing on this boss on Mythic."
        .. " Paste it into your MRT or NSRT personal note." and h1:find(d.intro, 1, true) ~= nil
        and text:find(d.intro, 1, true) == nil, d and d.intro)
    check("the phase note", d and d.cut and h1:find(NS.UI.PLAN_CUT, 1, true) ~= nil
        and not text:find(NS.UI.PLAN_CUT, 1, true))
    check("a draft until tested, in the help", h1:find("draft until it's tested in game", 1, true) ~= nil)
    check("the box holds MRT's note", d and d.note == "{time:2:10} {spell:363916}", d and d.note)
    NS.UI.planFormat = "nsrt"
    P.draw("EXECUTION")
    d = NS.UI.planDrawn
    check("NSRT chosen: the box holds NSRT's note",
        d and d.note:find("^EncounterID:3445;Difficulty:Mythic;Name:") ~= nil
        and d.note:find("\ntime:130;ph:1;tag:", 1) ~= nil, d and d.note)
    NS.NextPullPlan = function() return nil end
    text = P.draw("EXECUTION")
    check("no plan: no section", NS.UI.planDrawn == nil and not text:find(NS.UI.PLAN_TITLE, 1, true))
    NS.NextPullPlan, NS.SpellName = realNP, realSN
    NS.UI.planFormat = "mrt"
    HindsightCharDB.view = "focus"
    demo("off")
end

P.done("harness_specresearch")
