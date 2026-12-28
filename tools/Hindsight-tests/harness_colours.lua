-- harness_colours.lua
--
-- ONE MEANING PER COLOUR. Rewritten for 1.10.3 (ruling 009, section 8).
--
-- The expectations below CHANGED because the chair changed the rule
-- (WORKING_RULES 3: an expectation changes only when it was wrong, with
-- the reason). 1.10.2 had: kill green, wipe grey, cost red, attention
-- amber, field blue, you white, nav violet. 1.10.3 has no green at all,
-- and gold replaces amber with ONE job:
--
--   gold    outside top players' range: a "you" marker or figure on a
--           compared row. Never a label; never on Overview, Build,
--           Survival or Settings.
--   blue    top players
--   coral   deaths
--   violet  controls and navigation, never data
--   greys   bright (you, figures), secondary, quiet
--
-- The intent is unchanged: a screen never picks a hue on the spot, and
-- an outcome word is written one way (T.Outcome).

local P = dofile("b_prelude.lua")
-- Release 1, task 7: this harness pins the 1.10.4 Overview, which Deep
-- dive draws unchanged; Coach Summary in Focus is harness_summary's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain

local function isGreen(c)
    return type(c) == "table" and type(c[1]) == "number"
        and c[2] > c[1] + 0.12 and c[2] > c[3] + 0.12
end
local function isGold(c) return P.same(c, T.gold) end

print("the tokens")
check("gold, blue, coral and violet exist", T.gold and T.blue and T.coral and T.violet and true)
-- Rewritten for release 1, task 7 (WORKING_RULES 3: the rule changed).
-- SPEC-2.0's colours give green back ONE meaning, fixed or on track, in
-- Focus only: T.green. Deep dive keeps ruling 009's "no green", which the
-- scene scan below still checks on every tab (these harnesses draw Deep
-- dive), and no file but the Focus screen may name T.green.
check("no live token is green but T.green", (function()
    for k, v in pairs(T) do
        if type(v) == "table" and type(v[1]) == "number" and #v == 3 and isGreen(v)
           and k ~= "success" and k ~= "kill" and k ~= "green" then return k end
    end
    return nil end)() == nil)
check("T.green is green", isGreen(T.green))
do
    local named = {}
    -- UPDATED the Deep dive cleanup: UI.lua names T.green once, for Deep
    -- dive's section chip in green, "fixed or on track" (LOOK.md); checked
    -- on its own below
    -- UPDATED (owner, Dec 27 evening): and once more, for Stay Alive's
    -- "hasn't killed you" line under the top line, which the owner asked
    -- for in green (DD.Top's second line); nothing else
    do
        local fh = io.open("Hindsight/UI.lua")
        local src = fh and fh:read("*a") or ""
        if fh then fh:close() end
        local n = select(2, src:gsub("T%.green[^%w]", ""))
        local chip = select(2, src:gsub("    green = function%(%) return T%.green, T%.look%.tileGreen end,", ""))
        local good = select(2, src:gsub("g:SetText%(T%.hex%(T%.green, good%)%)", ""))
        if n ~= 2 or chip ~= 1 or good ~= 1 then
            named[#named + 1] = "UI.lua (" .. n .. " uses, " .. chip .. " for the chip, " .. good .. " for the top's good line)"
        end
    end
    for _, f in ipairs({ "Core.lua",
                         "UI_Timeline.lua", "UI_Settings.lua", "Settings.lua", "Minimap.lua", "Rotation.lua",
                         "MM_Analysis.lua", "MM_Core.lua", "MM_Session.lua", "MM_Verdicts.lua", "Demo.lua",
                         "Mitigation.lua", "Coach.lua" }) do
        local fh = io.open("Hindsight/" .. f)
        local src = fh and fh:read("*a") or ""
        if fh then fh:close() end
        if src:find("T%.green[^%w]") then named[#named + 1] = f end
    end
    -- in a file with a Focus screen, only below that screen's heading
    -- (task 8 added Stay Alive's, whose "FIXED" card is green as Coach
    -- Summary's is; Deep dive above it stays without green; task 9 added
    -- Quick Wins', whose "ON TRACK" card is green when nothing needs changing)
    for f, heading in pairs({ ["UI_Overview.lua"] = "COACH SUMMARY, FOCUS",
                              ["UI_Survival.lua"] = "STAY ALIVE, FOCUS",
                              ["UI_Build.lua"] = "QUICK WINS, FOCUS" }) do
        local fh = io.open("Hindsight/" .. f)
        local src = fh and fh:read("*a") or ""
        if fh then fh:close() end
        local at = src:find(heading, 1, true)
        local above = at and src:sub(1, at) or src
        -- UPDATED task 10c (owner, Dec 20): "green marks a kill here too".
        -- Deep dive's Overview may name T.green for its progression strip's
        -- kill bar and that key's "Green: a kill", and for nothing else.
        if f == "UI_Overview.lua" then
            local n = 0
            for _ in above:gmatch("T%.green[^%w]") do n = n + 1 end
            local kill = select(2, above:gsub("t:SetColorTexture%(T%.green%[1%], T%.green%[2%], T%.green%[3%], 1%)", ""))
                + select(2, above:gsub('T%.hex%(T%.green, "Green: a kill"%)', ""))
            -- four uses: three on the bar's line, one in the key
            -- UPDATED the Deep dive cleanup (owner, Dec 26): "Are you getting
            -- further each pull?" paints your longest pull green, and its key
            -- says so ("Green: your longest", DDSummary): two more uses
            local longest = select(2, above:gsub("%(i == tn%.best%) and T%.green or T%.look%.barEmpty", ""))
                + select(2, above:gsub('T%.hex%(T%.green, "Green: your longest"%)', ""))
            if n ~= 6 or kill ~= 2 or longest ~= 2 then
                named[#named + 1] = f .. " (Deep dive, " .. n .. " uses, " .. kill .. " for a kill, " .. longest .. " for the longest)"
            end
        elseif above:find("T%.green[^%w]") then
            named[#named + 1] = f .. " (Deep dive)"
        end
    end
    -- UPDATED task 12 (owner's brief, Dec 20): Deep dive's cooldown picture
    -- draws your press as a dot, "green on time or early, amber late".
    -- UPDATED task 12 fixes (owner's review, Dec 20): green only inside
    -- the band; an early press, or one after it inside the grace, is white.
    -- REWRITTEN task 12d (owner's brief, Dec 26): the dot is gone; the
    -- cooldown timeline (look/screens/cooldowns-*.png) names T.green in
    -- five places and nowhere else: a press inside its window, "On time"
    -- in the status column, the legend's "active", a kill's end line, and
    -- a tank's big hit with something up. Still green only inside the
    -- window: the press's tone comes from NS.CooldownTimeline (harness_cdtimeline).
    do
        local fh = io.open("Hindsight/UI_Execution.lua")
        local src = fh and fh:read("*a") or ""
        if fh then fh:close() end
        local n = 0
        for _ in src:gmatch("T%.green[^%w]") do n = n + 1 end
        local allowed = {
            'local TL_TONE = { green = T%.green,',
            'local TL_WORD = { green = T%.green,',
            '{ "active", function%(fr, x%) TLRect%(fr, "sw", T%.green,',
            'local lc = died and T%.coral or %(tl%.kill and T%.green or T%.muted%)',
            'local c = m%.up and T%.green or T%.gold',
        }
        local ok = 0
        for _, pat in ipairs(allowed) do ok = ok + select(2, src:gsub(pat, "")) end
        if n ~= 5 or ok ~= 5 then named[#named + 1] = "UI_Execution.lua (" .. n .. " uses, " .. ok .. " of the timeline's five)" end
    end
    check("only the Focus screens name T.green", #named == 0, table.concat(named, ", "))
end
check("the retired green is still green, so the old guards still bite", isGreen(T.success))
check("wipe is quiet text, not coral and not violet",
    T.wipe ~= nil and T.wipe ~= T.danger and T.wipe ~= T.violet and not isGreen(T.wipe))
check("cost is coral", T.cost == T.coral and T.danger == T.coral)
check("attention and warning are gold's one job", T.attention == T.gold and T.warning == T.gold)
check("field is the top players' blue", T.field == T.blue and T.reference == T.blue)
check("you is the brightest", T.you == T.mine)
check("nav is violet", T.nav == T.violet)

print("one helper for outcome words")
check("a kill reads kill, in bright text", T.Outcome(true) == T.hex(T.text, "kill"))
check("a wipe reads wipe, in quiet text", T.Outcome(false) == T.hex(T.muted, "wipe"))

print("no screen names a retired colour, or colours an outcome word itself")
local FILES = { "Core.lua", "UI.lua", "UI_Overview.lua", "UI_Survival.lua", "UI_Execution.lua",
                "UI_Build.lua", "UI_Timeline.lua", "UI_Settings.lua", "Settings.lua", "Minimap.lua",
                "Rotation.lua", "MM_Analysis.lua", "MM_Core.lua", "MM_Session.lua", "MM_Verdicts.lua",
                "Demo.lua", "Mitigation.lua" }
local retired, outcome, classCol = {}, {}, {}
for _, f in ipairs(FILES) do
    local fh = io.open("Hindsight/" .. f)
    local src = fh and fh:read("*a") or ""
    if fh then fh:close() end
    for line in src:gmatch("[^\n]+") do
        local code = line:gsub("%-%-.*$", "")
        if code:find("T%.success") or code:find("T%.kill[^%w]") or code:find("T%.voidblue") then
            retired[#retired + 1] = f
        end
        if code:find('T%.hex%([^)]-"[Ww][Ii][Pp][Ee]"') or code:find('T%.hex%([^)]-"[Kk][Ii][Ll][Ll]"') then
            outcome[#outcome + 1] = f
        end
        if code:find("T%.ClassColour%(") then classCol[#classCol + 1] = f end
    end
end
check("no file draws with T.success, T.kill or T.voidblue", #retired == 0, table.concat(retired, ", "))
check("every kill and wipe word uses T.Outcome", #outcome == 0, table.concat(outcome, ", "))
check("no screen paints a class colour (a Monk's and an Evoker's are green)", #classCol == 0,
    table.concat(classCol, ", "))
do
    local fh = io.open("Hindsight/UI_Overview.lua")
    local src = fh:read("*a"); fh:close()
    check("the progress bars do not paint wipes violet",
        not src:find("T%.violet%[1%]%s*%*%s*0%.85"))
end

print("one survival rule for raids and keys")
do
    local fh = io.open("Hindsight/Core.lua")
    local src = fh:read("*a"); fh:close()
    check("the key card no longer grades deaths per run",
        not src:find('%(n <= runs%) and "warn"'))
end

-- ---- every tab, every demo scene, drawn -------------------------------
local function visible(w)
    local hops = 0
    while w and hops < 40 do
        if w.__shown == false then return false end
        w = w.__parent; hops = hops + 1
    end
    return true
end
local function hook()
    for _, w in ipairs(S.widgets) do
        if not rawget(w, "__hooked") then
            rawset(w, "__hooked", true)
            rawset(w, "SetTextColor", function(self, r, g, b, a) rawset(self, "__tc", { r, g, b, a }) end)
            rawset(w, "SetVertexColor", function(self, r, g, b, a) rawset(self, "__vc", { r, g, b, a }) end)
        end
    end
end
-- what on the drawn screen matches `pred`, as short descriptions
-- UPDATED the Deep dive cleanup (owner, Dec 26): Deep dive may draw green
-- where the drawings do, and nowhere else: your longest pull and its key
-- (DDSummary), health on the last hits, as Focus draws it (DDStay), and a
-- section chip that says fixed or on track (LOOK.md). Each is marked
-- (hindsightGreen); a marked green is counted here by its reason, an
-- unmarked one is still a failure.
local greenOK = {}
local function scan(pred, skipTag, skipFrame)
    local hits = {}
    for _, w in ipairs(S.widgets) do
        if visible(w) then
            local tagged
            local p, hops = w, 0
            while p and hops < 6 do
                if skipTag and p.hsTag and skipTag[p.hsTag] then tagged = true end
                if skipFrame and p == skipFrame then tagged = true end
                local why = rawget(p, "hindsightGreen")
                if why and pred == isGreen and not tagged then
                    tagged = true
                    greenOK[why] = (greenOK[why] or 0) + 1
                end
                p = p.__parent; hops = hops + 1
            end
            if not tagged then
                if w.__kind == "FontString" and w.__text ~= "" then
                    for _, c in ipairs(P.codes(w.__text)) do
                        if pred(c) then hits[#hits + 1] = plain(w.__text):sub(1, 40) end
                    end
                    if pred(rawget(w, "__tc")) then hits[#hits + 1] = "tc:" .. plain(w.__text):sub(1, 40) end
                elseif w.__kind == "Texture" then
                    if w.__rgba and (w.__rgba[4] or 1) > 0 and pred(w.__rgba) then hits[#hits + 1] = "texture" end
                    if pred(rawget(w, "__vc")) then hits[#hits + 1] = "vertex" end
                end
            end
        end
    end
    return hits
end

-- the window is hidden until toggled; a hidden parent hides everything
if NS.Frame then NS.Frame:Show() end
local SCENES = { "tank", "dps", "healer", "tank key", "dps key", "healer key" }
local TABS = { "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }
local NOGOLD = { OVERVIEW = true, BUILD = true, SURVIVAL = true, SETTINGS = true }
-- an old reference, so the header's data-age path runs
local realAge = NS.DataAgeDays
NS.DataAgeDays = function() return 22 end
local greenBad, goldBad, drew, coachCards = {}, {}, 0, 0
local headerOK, headerGot = true, nil
print = function() end
for _, scene in ipairs(SCENES) do
    pcall(SlashCmdList.HINDSIGHT, "demo " .. scene)
    for _, tab in ipairs(TABS) do
        P.draw(tab); hook()
        local _, ok = P.draw(tab)
        if ok then drew = drew + 1 end
        for _, h in ipairs(scan(isGreen)) do greenBad[#greenBad + 1] = scene .. "/" .. tab .. ": " .. h end
        if NOGOLD[tab] then
            -- REWRITTEN in task 10c: the rail is left out of this one. The
            -- look (LOOK.md) lights each tab's tile in its own colour, and
            -- Coach Summary's is amber, on every view. Gold's rule for the
            -- screens themselves is unchanged; the green scan still covers
            -- the rail.
            -- UPDATED task 10c (owner, Dec 20): Deep dive's Overview opens with
            -- the coach's own card, amber when it is a fix, as in Focus
            -- (LOOK.md: amber is the fix). Left out of the scan; its amber
            -- is checked against the coach's accent below.
            local card = NS.UI.content.deepCoach
            card = (tab == "OVERVIEW" and card and card.__shown) and card or nil
            -- UPDATED (owner, Dec 27): Talents' "Copy build" button is amber
            -- like Casting's "Copy note" (brief: "the Copy button becomes
            -- "Copy build", amber like "Copy note""). It is an action, not a
            -- figure, so it is left out of the scan on Build; every other
            -- gold there still fails.
            for _, h in ipairs(scan(isGold, { rail = true, copybuild = (tab == "BUILD") }, card)) do goldBad[#goldBad + 1] = scene .. "/" .. tab .. ": " .. h end
            if card then
                local head = (NS.Coach() or {})[1]
                local amber = head and NS.UI.CoachAccent(head) == T.gold
                local onCard = #scan(isGold, nil, nil) - #scan(isGold, nil, card) > 0
                if onCard ~= (amber and true or false) then
                    goldBad[#goldBad + 1] = scene .. "/OVERVIEW: the coach card's amber is not the coach's accent"
                end
                coachCards = coachCards + 1
            end
        end
    end
    pcall(SlashCmdList.HINDSIGHT, "demo off")
end
print = P.realPrint
print("no green on any tab in any demo scene")
check("every tab of every scene drew", drew == #SCENES * #TABS, drew)
check("no green text, texture or tint", #greenBad == 0, greenBad[1] and (#greenBad .. ": " .. greenBad[1]))
do
    local why = {}
    for k in pairs(greenOK) do why[#why + 1] = k end
    table.sort(why)
    local allowed = { health = true, longest = true, ["on track"] = true }
    local bad
    for _, k in ipairs(why) do if not allowed[k] then bad = k end end
    check("Deep dive's greens are only the drawings' (health, your longest, on track)", bad == nil and #why > 0,
        table.concat(why, ", "))
end
print("gold is never on Overview, Build, Survival or Settings")
check("no gold there in any scene", #goldBad == 0, table.concat(goldBad, "\n"))
-- UPDATED the Deep dive cleanup (owner, Dec 26): Coach Summary's Deep dive
-- on a raid boss drops the FOR NEXT PULL box (Focus is the short version);
-- a key keeps the rest of its 1.10.4 page, but not the card either ("No
-- Short version box on any Deep dive page"), so no scene's Overview is left
-- out of the gold scan; the card's amber is Focus's, checked there
check("the coach's card is drawn on no scene's Deep dive Overview", coachCards == 0, coachCards)

print("the header")
P.draw("OVERVIEW")
local sub, spec
for _, w in ipairs(S.widgets) do
    if w.__kind == "FontString" and visible(w) then
        if plain(w.__text):find("^Compared with ") then sub = w.__text end
        if plain(w.__text):find(" \194\183 ", 1, true) and w.__text:find(T.hex(T.text2, ""):sub(1, 10), 1, true)
           and not plain(w.__text):find("Compared with", 1, true) and not spec then spec = spec or w.__text end
    end
end
check("the header line is drawn", sub ~= nil)
check("a 22-day-old reference is quiet text: no coral, no gold", sub and not P.hasCode(sub, T.coral)
    and not P.hasCode(sub, T.gold) and P.hasCode(sub, T.muted), sub)
check("it reads 'data from <month> <day>'", sub and plain(sub):find("data from %a%a%a %d+") ~= nil, sub and plain(sub))
check("it is not an instruction", sub and not plain(sub):find("update Hindsight", 1, true)
    and not plain(sub):find("days old", 1, true))
NS.DataAgeDays = realAge
check("NS.DataDateShort turns 2026-10-24 into Oct 24", NS.DataDateShort and NS.DataDateShort("2026-10-24") == "Oct 24")

P.done("harness_colours")
