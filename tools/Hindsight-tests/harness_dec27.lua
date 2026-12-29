-- harness_dec27.lua
--
-- THE OWNER'S THREE CHANGES OF DEC 27.
--
--   1. Casting Deep dive: a mark held at the bar's edge draws its arrow
--      only; no figure ("7.9/min, below") and no other text sits over a
--      bar, on a below, above or inside row
--   2. Focus card 2, every role: "COOLDOWNS · WHEN YOU PRESSED THEM", the
--      timeline's rows with a real cooldown of 60 s or more (the game's,
--      with charges the recharge; else the build's), each with its verdict
--      or "N uses · top players N"; in order not pressed, late,
--      recharging, on time, then uses; the chip counts not pressed and
--      late; 7 rows, then "+N more" to the timeline; Deep dive's chip is
--      Focus's
--   3. potions and on-use trinkets with the player's own cooldowns
--      (NS.ItemBurst, NS.ItemBurstLine): later and earlier, a trinket only
--      when worn or pressed, a potion before the pull, the burst fold for
--      a healer and a tank

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
NS.Refresh = function() end
local function demo(d) print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. d); print = P.realPrint end

local STASIS, REWIND, TD, SCALES, ZEPHYR, TIP = 370537, 363534, 357170, 363916, 374227, 370553
local POT, TRK, DRAGON = 1236616, 1297761, 375087
local MYTHIC = 16
local NAMES = { [STASIS] = "Stasis", [REWIND] = "Rewind", [TD] = "Time Dilation", [SCALES] = "Obsidian Scales",
    [ZEPHYR] = "Zephyr", [TIP] = "Tip the Scales", [POT] = "Light's Potential", [TRK] = "Voracious Heart of Ula'tek",
    [DRAGON] = "Dragonrage" }
local realName = NS.SpellName
NS.SpellName = function(id) return NAMES[tonumber(id)] or realName(id) end

local function pull(o)
    o = o or {}
    local p = { castAt = {}, castID = {}, duration = o.duration or 300, diedAt = o.diedAt, kill = true,
        difficultyID = o.diff or MYTHIC, specKey = o.spec or "Evoker:Preservation", role = o.role or "HEALER",
        preAt = o.preAt, preID = o.preID, kind = o.kind or "boss" }
    for _, c in ipairs(o.casts or {}) do
        p.castAt[#p.castAt + 1] = c[2]; p.castID[#p.castID + 1] = c[1]
    end
    return p
end
local function rich(x) return NS.CoachRichText and NS.CoachRichText(x or {}) or "" end

-- ======================================================================
print("1. Casting Deep dive: no text over a bar, on any row")
do
    demo("dps")
    HindsightCharDB.view = "deep"
    local rd = NS.RotationDiff
    NS.RotationDiff = function(...)
        local d, w = rd(...)
        if type(d) ~= "table" then return d, w end
        local c = P.deep(d)
        local rows = c.rates or {}
        -- one far below (held at the start), one far above (held at the
        -- end), one inside, one per-use far below
        if rows[1] then rows[1].mine, rows[1].p10, rows[1].p90, rows[1].p50 = 0.4, 7, 9, 8 end
        if rows[2] then rows[2].mine, rows[2].p10, rows[2].p90, rows[2].p50 = 40, 7, 9, 8 end
        if rows[3] then rows[3].mine, rows[3].p10, rows[3].p90, rows[3].p50 = 8, 7, 9, 8 end
        return c, w
    end
    if NS.T.SetFold then
        for _, k in ipairs({ "dd.exec.above", "dd.exec.inside", "dd.exec.notcompared" }) do NS.T.SetFold(k, true) end
    end
    P.draw("EXECUTION")
    NS.RotationDiff = rd
    local bars, held, overBar, fifth = 0, 0, {}, {}
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.hindsightBar then
            local b = w.hindsightBar
            bars = bars + 1
            if b.layout and (b.layout.youF or 0) < 0 or (b.layout and (b.layout.youF or 0) > 1) then held = held + 1 end
            if b.lowNum and (b.lowNum.__shown or (b.lowNum.__text or "") ~= "") then
                overBar[#overBar + 1] = P.plain(b.lowNum.__text)
            end
            local c5 = w.cells and w.cells[5]
            if c5 and c5.__shown and P.plain(c5.__text) ~= "" then fifth[#fifth + 1] = P.plain(c5.__text) end
        end
        -- any text drawn inside a range bar's own frame
        if w.__kind == "FontString" and w.__shown and (w.__text or "") ~= "" then
            local par = w.__parent
            if par and par.hsTag == "rangebar" then overBar[#overBar + 1] = P.plain(w.__text) end
        end
    end
    check("rows with a bar are drawn (below, above and inside)", bars >= 3, bars)
    check("a mark is held at an edge on some of them", held >= 1, held)
    check("no figure or other text is drawn on a bar", #overBar == 0, table.concat(overBar, " | "))
    check("the bar's column holds no text on any row", #fifth == 0, table.concat(fifth, " | "))
    check("the old figure helper is gone", T.RangeFigureOf == nil)
    if NS.T.SetFold then
        for _, k in ipairs({ "dd.exec.above", "dd.exec.inside", "dd.exec.notcompared" }) do NS.T.SetFold(k, false) end
    end
    demo("off")
end

-- ======================================================================
print("2. card 2's rows: the real cooldown, 60 s or more")
-- what the game answers: base cooldowns in ms, charges as the game's table
local CS = rawget(_G, "C_Spell")
local realBase, realCharges = CS and CS.GetSpellBaseCooldown, CS and CS.GetSpellCharges
local BASE = { [STASIS] = 90000, [TIP] = 120000, [TD] = 0, [ZEPHYR] = 30000, [SCALES] = 0 }
local CHARGE = { [SCALES] = { currentCharges = 2, maxCharges = 2, cooldownStartTime = 0, cooldownDuration = 90 } }
local function gameOn()
    CS.GetSpellBaseCooldown = function(id) return BASE[id] end
    CS.GetSpellCharges = function(id) return CHARGE[id] end
end
local function gameOff() CS.GetSpellBaseCooldown, CS.GetSpellCharges = realBase, realCharges end
-- Preservation's rows as the November build ships them (measured cooldowns)
local ROWS = { { STASIS, 91, "heal" }, { TIP, 118, "heal" }, { SCALES, 27, "def" }, { REWIND, 180, "raid" },
    { ZEPHYR, 132, "raid" }, { TD, 64, "ext" } }
do
    gameOn()
    check("NS.RealCooldown: the base cooldown", NS.RealCooldown(STASIS) == 90)
    local d, m = NS.RealCooldown(SCALES)
    check("NS.RealCooldown: with charges, the recharge", d == 90 and m == 2, tostring(d) .. " " .. tostring(m))
    -- REWRITTEN (owner, Dec 27 evening): a 0 from the game is unknown,
    -- never a 0 s cooldown (Time Dilation and Rewind said 0 in game and
    -- dropped off card 2). Was: 0, "the game says no cooldown".
    do
        local d0, m0, how0 = NS.RealCooldown(TD)
        -- REWRITTEN (owner, Dec 27 night): an answer under 2 s is unknown;
        -- the call that said it is the third value, what it said the fourth
        -- (was the one string "C_Spell.GetSpellBaseCooldown said 0")
        local said0 = select(4, NS.RealCooldown(TD))
        check("NS.RealCooldown: the game says 0: unknown (nil), which call said it, and what",
            d0 == nil and m0 == nil and how0 == "C_Spell.GetSpellBaseCooldown" and said0 == 0,
            tostring(d0) .. " " .. tostring(how0) .. " " .. tostring(said0))
    end
    check("NS.RealCooldown: no answer: nil", NS.RealCooldown(REWIND) == nil)
    -- (owner, Dec 27, /hind cds) the client may have only the global call
    do
        local cBase, gBase = CS.GetSpellBaseCooldown, rawget(_G, "GetSpellBaseCooldown")
        CS.GetSpellBaseCooldown = nil
        rawset(_G, "GetSpellBaseCooldown", function(id) return BASE[id] end)
        local d, m, how = NS.RealCooldown(STASIS)
        check("with only the global GetSpellBaseCooldown: still the base cooldown, and says which call",
            d == 90 and m == nil and how == "GetSpellBaseCooldown", tostring(d) .. " " .. tostring(how))
        -- REWRITTEN (owner, Dec 27 evening): 0 is unknown through it too
        check("  and a 0 through it is unknown too", NS.RealCooldown(TD) == nil)
        -- C_Spell's call says 0, the global one knows: the global's answer
        CS.GetSpellBaseCooldown = function(id) return (id == TD) and 0 or BASE[id] end
        rawset(_G, "GetSpellBaseCooldown", function(id) return (id == TD) and 60000 or BASE[id] end)
        local d1, _, how1 = NS.RealCooldown(TD)
        check("  C_Spell says 0, the global call 60 s: 60 s, from the global call",
            d1 == 60 and how1 == "GetSpellBaseCooldown", tostring(d1) .. " " .. tostring(how1))
        CS.GetSpellBaseCooldown = nil
        rawset(_G, "GetSpellBaseCooldown", function(id) return BASE[id] end)
        local d2, m2, how2 = NS.RealCooldown(SCALES)
        check("  a spell with charges: the recharge, from the charges", d2 == 90 and m2 == 2 and how2 == "GetSpellCharges",
            tostring(d2) .. " " .. tostring(how2))
        CS.GetSpellBaseCooldown = cBase
        rawset(_G, "GetSpellBaseCooldown", gBase)
        local _, _, how3 = NS.RealCooldown(STASIS)
        check("  C_Spell's call first when it answers", how3 == "C_Spell.GetSpellBaseCooldown", how3)
    end
    demo("healer")
    local rot = P.deep(NS.RotationDiff())
    rot.window = 300
    rot.ratesAll = { { id = STASIS, theirUses = 2.4, perFight = true }, { id = TIP, theirs = 0.5 } }
    local p = pull({ casts = { { STASIS, 30 }, { STASIS, 140 }, { STASIS, 250 }, { TIP, 60 } } })
    local bd = NS.CoachBoard({ rot = rot, role = "HEALER", pull = p, prof = { cdRows = ROWS } })
    local b = bd.blocks[2]
    local ids = {}
    for _, r in ipairs(b.rows or {}) do ids[#ids + 1] = NAMES[r.id] or tostring(r.id) end
    local list = table.concat(ids, ", ")
    -- REWRITTEN (owner, Dec 27 evening): Time Dilation's 0 from the game is
    -- unknown, so the build's 64 s keeps it (was: left out, "the game says
    -- no cooldown")
    check("kept: Stasis 90, Tip the Scales 120, Obsidian Scales (recharge 90), Rewind (the build's 180),"
        .. " Time Dilation (the game says 0: the build's 64)",
        list == "Stasis, Tip the Scales, Obsidian Scales, Rewind, Time Dilation", list)
    check("left out: Zephyr (30 s in game)", not list:find("Zephyr", 1, true), list)
    local byId = {}
    for _, r in ipairs(b.rows or {}) do byId[r.id] = r end
    check("the game's cooldown is used where it answers", byId[STASIS] and byId[STASIS].cdFrom == "game"
        and byId[STASIS].cd == 90, byId[STASIS] and byId[STASIS].cd)
    check("the build's where the game is silent", byId[REWIND] and byId[REWIND].cdFrom == "build"
        and byId[REWIND].cd == 180)
    check("the build's where the game says 0", byId[TD] and byId[TD].cdFrom == "build" and byId[TD].cd == 64,
        byId[TD] and (tostring(byId[TD].cdFrom) .. " " .. tostring(byId[TD].cd)))
    check("a row with no window: \"3 uses \194\183 top players 2\"", byId[STASIS]
        and byId[STASIS].text == "3 uses \194\183 top players 2", byId[STASIS] and byId[STASIS].text)
    check("per-minute rows give top players' uses over the pull", byId[TIP]
        and byId[TIP].text == "1 use \194\183 top players 3", byId[TIP] and byId[TIP].text)
    check("no top-player figure: the uses only", byId[REWIND] and byId[REWIND].text == "0 uses", byId[REWIND] and byId[REWIND].text)
    check("no window at all: grey, \"Not compared yet\"", b.tone == "grey" and b.chip == "Not compared yet", b.chip)
    check("its sentence is the first row's uses",
        rich(b.why) == "You pressed Stasis 3 times; top players press it 2 times.", rich(b.why))
    check("the title, for a healer", b.head == "COOLDOWNS \194\183 WHEN YOU PRESSED THEM", b.head)
    for _, role in ipairs({ "DAMAGER", "TANK" }) do
        local o = NS.CoachBoard({ rot = rot, role = role, pull = pull({ role = role }), prof = { cdRows = ROWS } })
        check("the title, for " .. role, o.blocks[2].head == "COOLDOWNS \194\183 WHEN YOU PRESSED THEM", o.blocks[2].head)
    end
    gameOff()
    -- offline (no game answer): the build's measured cooldowns decide
    CS.GetSpellBaseCooldown = function() return nil end
    CS.GetSpellCharges = function() return nil end
    b = NS.CoachBoard({ rot = rot, role = "HEALER", pull = p, prof = { cdRows = ROWS } }).blocks[2]
    ids = {}
    for _, r in ipairs(b.rows or {}) do ids[#ids + 1] = NAMES[r.id] or tostring(r.id) end
    check("the game silent: the build's 60 s or more (Obsidian Scales' measured 27 s drops out)",
        table.concat(ids, ", ") == "Stasis, Tip the Scales, Rewind, Zephyr, Time Dilation", table.concat(ids, ", "))
    gameOff()
    local kb = NS.CoachBoard({ rot = rot, role = "HEALER", pull = pull({ kind = "key" }), prof = { cdRows = ROWS } }).blocks[2]
    check("in a key: grey, compared on raid bosses only", kb.tone == "grey"
        and rich(kb.line):find("raid bosses", 1, true) ~= nil, rich(kb.line))
    demo("off")
end

-- ======================================================================
print("3. card 2: the order, the chip, the sentence")
-- a timeline as NS.CooldownTimeline gives it
local function row(id, cat, o)
    o = o or {}
    local r = { id = id, realCd = o.cd or 120, cdFrom = "game", uses = o.uses or 1, pressTimes = o.presses or { 40 },
        presses = {}, windows = {}, kind = "burst", cd = o.cd or 120 }
    if cat == "uses" then return r end
    local w = { a = o.a or 30, b = o.b or 40, t = o.t, judged = true }
    if cat == "miss" then w.verdict, r.status, r.statusTone = "not used", "Not pressed", "gold"
    elseif cat == "late" then w.verdict, w.t, r.status, r.statusTone = "late", (o.b or 40) + 15, "Late", "gold"
    elseif cat == "recharging" then
        w.verdict, w.recharging = "not used", 50
        r.status, r.statusTone = "Pressed at 0:50, recharging at 2:10", "muted"
    else w.verdict, w.t, w.inside, r.status, r.statusTone = "inside", 35, true, "On time", "green" end
    r.pick, r.windows = w, { w }
    return r
end
local function timeline(rows, same)
    local ct = { any = true, same = same ~= false, stop = 300, rows = {} }
    for _, r in ipairs(rows) do if r.pick then ct.rows[#ct.rows + 1] = { id = r.id, a = r.pick.a, b = r.pick.b,
        t = r.pick.t, verdict = r.pick.verdict, judged = true } end end
    return { rows = rows, timing = ct, stop = 300, moments = {} }
end
do
    demo("dps")
    local rot = P.deep(NS.RotationDiff())
    local function board(tl, role)
        return NS.CoachBoard({ rot = rot, role = role or "DAMAGER", pull = pull({ role = role or "DAMAGER" }),
            timeline = tl }).blocks[2]
    end
    local b = board(timeline({ row(101, "uses"), row(102, "ok"), row(103, "recharging"), row(104, "late"),
        row(105, "miss") }))
    local cats = {}
    for _, r in ipairs(b.rows) do cats[#cats + 1] = r.cat end
    check("not pressed, late, recharging, on time, then uses", table.concat(cats, ",") == "miss,late,recharging,ok,uses",
        table.concat(cats, ","))
    check("the chip counts not pressed and late only: \"1 missed, 1 late\"", b.tone == "amber"
        and b.chip == "1 missed, 1 late", b.chip)
    check("the sentence is about the first row", rich(b.why):find("You didn't press it.", 1, true) ~= nil, rich(b.why))
    b = board(timeline({ row(101, "ok"), row(102, "recharging") }))
    -- REWRITTEN (owner, Dec 28): recharging is never a miss, so never in
    -- "of N" either (was "1 of 2 on time")
    check("recharging is never a miss, nor in the count: green \"1 of 1 on time\"", b.tone == "green"
        and b.chip == "1 of 1 on time", b.chip)
    check("recharging first, its sentence says so", rich(b.why):find("Yours was still recharging: you pressed it at 0:50.",
        1, true) ~= nil, rich(b.why))
    check("its status is the timeline's", b.rows[1].text == "Pressed at 0:50, recharging at 2:10", b.rows[1].text)
    b = board(timeline({ row(101, "late") }))
    check("one late: \"1 late\", how late", b.chip == "1 late" and rich(b.why):find("15 s late", 1, true) ~= nil, rich(b.why))
    b = board(timeline({ row(101, "miss"), row(102, "late") }, false))
    check("windows from another difficulty: their rows show uses, grey", b.tone == "grey" and b.rows[1].cat == "uses"
        and b.rows[2].cat == "uses", b.chip)
    check("  and the line says where it's compared", rich(b.line):find("Compared on", 1, true) ~= nil, rich(b.line))
    -- Deep dive answers from the counts: none here, so it says the line,
    -- never "The pull ended before any window could be judged" (specsim L2, Dec 27)
    check("  no window counts for Deep dive's answer", b.counts == nil)
    local big = {}
    for i = 1, 9 do big[#big + 1] = row(200 + i, (i <= 2) and "miss" or "ok") end
    b = board(timeline(big))
    check("9 rows: 7 shown, 2 more", #b.rows == 7 and b.all == 9 and b.more_n == 2, #b.rows .. " " .. tostring(b.more_n))
    check("the chip counts every row, shown or not", b.chip == "2 missed", b.chip)
    b = board(timeline({ row(101, "ok", { cd = 45 }), row(102, "miss") }))
    check("a cooldown under 60 s is not a row", #b.rows == 1 and b.rows[1].id == 102, #b.rows)
    -- REWRITTEN (owner, Dec 27 evening): a 0 is unknown, never a 0 s
    -- cooldown, so the row stays and is judged (was: not a row, grey)
    b = board(timeline({ row(101, "ok", { cd = 0 }) }))
    check("a 0 cooldown is unknown: the row stays, on time", #b.rows == 1 and b.rows[1].cat == "ok"
        and b.chip == "1 of 1 on time", b.chip)
    local r0 = row(101, "uses"); r0.realCd = nil
    b = board(timeline({ r0 }))
    check("no cooldown known at all: a timeline row stays", #b.rows == 1, #b.rows)

    -- Focus draws it: 7 rows, "+2 more" to the timeline, and Deep dive's
    -- chip is the same. On the healer demo: the demo's banner (39 px)
    -- leaves a damage dealer's or a tank's card 2 one row short of 7 next
    -- to block 1's three rows; without it (a real pull) 7 fit
    demo("healer")
    local realTL = NS.CooldownTimeline
    NS.CooldownTimeline = function() return timeline(big) end
    HindsightCharDB.view = "focus"
    P.draw("EXECUTION")
    local bad, words = C.check(NS, UI.content.quickWins)
    local blk = UI.quickParts.blocks[2]
    local link = blk and blk.moreLink
    check("Focus: \"+2 more\" under the rows", link and link.__shown and link.hindsightMore == 2
        and P.plain(link.txt and link.txt.__text) == "+2 more", link and P.plain(link.txt and link.txt.__text))
    check("Focus: it opens the timeline (Execution)", link and link.tab == "EXECUTION", link and link.tab)
    check("Focus: 7 rows drawn, nothing overlaps", #bad == 0, bad[1])
    check("Focus: fits the view, no scrolling", NS.lastDraw and NS.lastDraw.height <= 830 - 88,
        NS.lastDraw and NS.lastDraw.height)
    check("Focus: 120 words or under", words <= 120, words)
    local focusChip = NS.CoachBoard().blocks[2].chip
    HindsightCharDB.view = "deep"
    P.draw("EXECUTION")
    local ddChip
    for _, s in ipairs((UI.ddDrawn or {}).sections or {}) do
        if s.question == UI.DD_Q.cooldowns then ddChip = s.chip end
    end
    check("Deep dive's cooldowns chip is Focus's", ddChip == focusChip and focusChip == "2 missed",
        tostring(ddChip) .. " / " .. tostring(focusChip))
    if link then
        local opened
        local sv, st = NS.SetViewMode, NS.SetTab
        NS.SetViewMode = function(v) opened = v end
        NS.SetTab = function(t) opened = (opened or "") .. ":" .. tostring(t) end
        local click = link:GetScript("OnClick")
        if click then click(link) end
        NS.SetViewMode, NS.SetTab = sv, st
        check("Focus: clicking it opens Deep dive's Execution", opened == "deep:EXECUTION", opened)
    end
    NS.CooldownTimeline = realTL
    HindsightCharDB.view = "focus"
    demo("off")
end

-- ======================================================================
print("4. potions and trinkets with your own cooldowns")
do
    local prof = { itemBurst = { { POT, DRAGON, 5, "potion" }, { TRK, DRAGON, 10, "trinket" } }, itemBurstDiff = "mythic" }
    local function ib(casts, worn, o)
        o = o or {}
        local p = pull({ casts = casts, spec = "Evoker:Devastation", role = "DAMAGER", preAt = o.preAt, preID = o.preID,
            diff = o.diff })
        return NS.ItemBurst(p, o.prof or prof, worn or {})
    end
    local r = ib({ { DRAGON, 20 }, { DRAGON, 140 }, { POT, 60 } })
    check("the potion 40 s after Dragonrage: told, later", r and r[1].item == POT and r[1].later == true
        and math.floor(r[1].apart + 0.5) == 40, r and r[1] and r[1].apart)
    check("the line: \"Top players drink Light's Potential with Dragonrage. Yours was 40 s later.\"",
        r and NS.ItemBurstLine(r[1]) == "Top players drink Light's Potential with Dragonrage. Yours was 40 s later.",
        r and NS.ItemBurstLine(r[1]))
    r = ib({ { DRAGON, 100 }, { POT, 60 } })
    check("40 s before it: earlier", r and r[1].later == false
        and NS.ItemBurstLine(r[1]):find("40 s earlier", 1, true) ~= nil, r and NS.ItemBurstLine(r[1]))
    check("within its limit: nothing", ib({ { DRAGON, 20 }, { POT, 23 } }) == nil)
    check("no potion drunk: nothing said about it", ib({ { DRAGON, 20 } }) == nil)
    check("the cooldown never pressed: nothing", ib({ { POT, 60 } }) == nil)
    check("a potion inside its limit of the end isn't judged", ib({ { DRAGON, 20 }, { POT, 297 } }) == nil)
    r = ib({ { DRAGON, 20 }, { TRK, 80 } })
    check("a trinket pressed 60 s from Dragonrage: told", r and r[1].item == TRK and r[1].kind == "trinket")
    check("its line says use", r and NS.ItemBurstLine(r[1]) ==
        "Top players use Voracious Heart of Ula'tek with Dragonrage. Yours was 60 s later.", r and NS.ItemBurstLine(r[1]))
    check("a trinket you don't wear and didn't press: nothing", ib({ { DRAGON, 20 } }, {}) == nil)
    r = ib({ { DRAGON, 20 } }, { [TRK] = true })
    check("worn but never pressed: nothing to judge", r == nil)
    check("another difficulty: nothing", ib({ { DRAGON, 20 }, { POT, 60 } }, nil, { diff = 15 }) == nil)
    local pp = { prePot = true, itemBurstDiff = "mythic" }
    r = ib({ { DRAGON, 20 } }, nil, { prof = pp, preAt = { -10 }, preID = { 1 } })
    check("before the pull: no potion in the seconds before it: told", r and r[1].pre == true)
    check("its line", r and NS.ItemBurstLine(r[1]) == "Top players drink a potion before the pull. You didn't.")
    check("a potion before the pull: nothing", ib({}, nil, { prof = pp, preAt = { -2 }, preID = { POT } }) == nil)
    local rk = { prePot = true, itemBurstDiff = "mythic", itemBurst = { { 1236994, DRAGON, 5, "potion" } } }
    check("the build's own potion (Potion of Recklessness) counts as one before the pull",
        ib({}, nil, { prof = rk, preAt = { -2 }, preID = { 1236994 } }) == nil)
    check("no record of the seconds before the pull: nothing", ib({}, nil, { prof = pp }) == nil)
    check("a key: nothing", NS.ItemBurst(pull({ kind = "key", casts = { { DRAGON, 20 }, { POT, 60 } } }), prof, {}) == nil)
end

print("5. the burst fold, every role")
do
    local function folds(scene, items)
        demo(scene)
        HindsightCharDB.view = "deep"
        local ib, bd = NS.ItemBurst, NS.BurstDrift
        NS.ItemBurst = function() return items end
        NS.BurstDrift = function() return nil end
        if NS.T.SetFold then NS.T.SetFold("dd.exec.burst", true) end
        local text = P.draw("EXECUTION")
        NS.ItemBurst, NS.BurstDrift = ib, bd
        local by = {}
        for _, f in ipairs((UI.ddDrawn or {}).folds or {}) do by[f.key] = f end
        if NS.T.SetFold then NS.T.SetFold("dd.exec.burst", false) end
        demo("off")
        return by["dd.exec.burst"], text
    end
    local item = { item = POT, cd = DRAGON, kind = "potion", at = 60, apart = 40, later = true, limit = 5, diffID = 16 }
    for _, scene in ipairs({ "healer", "tank", "dps" }) do
        local f, text = folds(scene, { item })
        check(scene .. ": a potion apart from its cooldown: the fold, its line the summary", f
            and f.summary == "Top players drink Light's Potential with Dragonrage. Yours was 40 s later.", f and f.summary)
        check(scene .. ": inside, how close top players drink it", text:find(
            "9 in 10 top players or more drink it within 5 s of a Dragonrage.", 1, true) ~= nil)
    end
    local f, text = folds("healer", { { pre = true, diffID = 16 } })
    check("before the pull: the fold, its line", f and f.summary == "Top players drink a potion before the pull. You didn't.",
        f and f.summary)
    check("  and the seconds it looked at", text:find("No potion in the 40 s before the pull.", 1, true) ~= nil)
    f = folds("healer", nil)
    check("nothing to say: no fold", f == nil)
end

P.done("harness_dec27")
