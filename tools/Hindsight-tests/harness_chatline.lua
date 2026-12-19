-- harness_chatline.lua
--
-- After a pull: one chat line with the fix, only if chat messages are on
-- (release 1, task 10; SPEC-2.0, "The screens"). Real pulls, recorded
-- through the game's events:
--
--   - Quiet (the default): nothing in chat when a pull ends
--   - Pull results: exactly one line, the fix: Coach Summary's label,
--     title and proof ("For next pull: Watch for X. It killed you at ...")
--   - Everything: the fix line, and the old pull-ended line as before
--   - a key says "key"; the example (demo) never chats
--
-- The line waits a second after the pull ends, so it reads the pull just
-- saved; timers run here when the test says.

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local M = S.M
local failed = 0
local realPrint = print
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end

-- the chat frame: everything either namespace prints
local chat = {}
local function plain(t) return (tostring(t):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
print = function(...)
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
    chat[#chat + 1] = plain(table.concat(t, " "))
end
-- timers wait until the test runs them
local timers = {}
M.set("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end,
    NewTicker = function() return { Cancel = function() end } end,
    NewTimer = function() return { Cancel = function() end } end })
local function runTimers()
    local list = timers
    timers = {}
    for _, fn in ipairs(list) do pcall(fn) end
end

HindsightDB = HindsightDB or {}
HindsightDB.encounter = "3420"
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
MythicMirrorDB.settings.popup = "off"
runTimers()

local n = 0
local function aPull()
    n = n + 1
    S.fire("ENCOUNTER_START", 3420, "Sszorak", 16, 20)
    S.adv(40); S.fire("PLAYER_DEAD")
    S.adv(60)
    chat = {}
    S.fire("ENCOUNTER_END", 3420, "Sszorak", 16, 20, 0)
    local atEnd = #chat
    runTimers()
    local lines = chat
    chat = {}
    return lines, atEnd
end
local function fixLines(lines)
    local out = {}
    for _, l in ipairs(lines) do
        if l:find("^Hindsight: For next ") or l:find("^Hindsight: Last ") or l:find("^Hindsight: Fixed")
            or l:find("^Hindsight: On track") then out[#out + 1] = l end
    end
    return out
end

realPrint("1. Quiet: nothing")
HindsightDB.chatLevel = "quiet"
local lines = aPull()
check("no line at all when a pull ends", #lines == 0, lines[1])

realPrint("2. Pull results: one line, the fix")
HindsightDB.chatLevel = "normal"
local atEnd
lines, atEnd = aPull()
check("nothing until the pull is saved (it waits a second)", atEnd == 0, atEnd)
check("exactly one line", #lines == 1, table.concat(lines, " / "))
local head = NS.Coach()[1] or {}
local want = "Hindsight: " .. select(2, NS.CoachChatLine(false))
realPrint("    CHAT: " .. tostring(lines[1]))
check("it is the fix: Coach Summary's label, title and proof", lines[1] == want, lines[1])
check("... the coach's own headline", head.title and lines[1] and lines[1]:find(head.title, 1, true), head.title)
check("... the old pull-ended line is gone at this level", not (lines[1] or ""):find("Pull ended", 1, true))

realPrint("3. Everything: the fix, and the pull-ended line as before")
HindsightDB.chatLevel = "verbose"
lines = aPull()
local saw = false
for _, l in ipairs(lines) do if l:find("Pull ended", 1, true) then saw = true end end
check("the pull-ended line", saw, table.concat(lines, " / "))
check("the fix line, once", #fixLines(lines) == 1, #fixLines(lines))

realPrint("4. the line's words")
local text, plainText = NS.CoachChatLine(true)
check("a key says key", plainText and plainText:find("^For next key: ") or plainText:find("^Last key: ")
    or plainText:find("^Fixed") or plainText:find("^On track"), plainText)
check("whole sentences: each part ends with a full stop", plainText and plainText:find("[%.!?]$")
    and not plainText:find("%.%."), plainText)
check("the label is coloured, the rest plain", text and text:find("^|c%x%x%x%x%x%x%x%x") ~= nil, text)
local realCoach = NS.Coach
NS.Coach = function() return {} end
check("no item: no line", NS.CoachChatLine(false) == nil)
NS.Coach = realCoach

realPrint("5. the example never chats")
HindsightDB.chatLevel = "normal"
NS.DemoToggle("tank")
chat = {}
check("CoachChat in the example: nothing", NS.CoachChat(false) == nil and #chat == 0, chat[1])
NS.DemoToggle("off")
chat = {}

print = realPrint
realPrint(failed == 0 and "harness_chatline: PASS" or ("harness_chatline: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
