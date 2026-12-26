-- harness_states.lua
--
-- What colour a STATE is allowed to be.
--
-- The defensives card printed ON COOLDOWN in T.success, ACTIVE AT DEATH
-- in T.success and READY AT DEATH in T.warning. Green had drifted into
-- meaning "a state we could determine" and amber into "the interesting
-- one", which is not what either colour says to a reader. Green claimed
-- a good outcome for a cooldown that merely happened to be unavailable.
-- Amber put a caution on the reader for a fact the card's own comment
-- insists is not a verdict: we know the cooldown was up, not that
-- pressing it would have mattered against that damage, nor that the
-- player was free to press it, nor that they were not holding it for
-- something worse.
--
-- Emphasis is brightness here, the same rule T.Divergence settled for
-- cast rates. The words say which state it is; the colour only says
-- where to look.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-20s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local T = M.mustLoad({ "Theme.lua" }).T
assert(type(T.StateColour) == "function", "StateColour is missing")

local STATES = { "ready", "active", "cooldown", "unknown", "missing",
                 "anything else" }

print("no state is an outcome")
-- These three carry meaning the data cannot support for a state:
-- success says it went well, warning says be careful, danger says it
-- cost you. A cooldown's availability is none of those.
for _, s in ipairs(STATES) do
    local c = T.StateColour(s)
    check(s .. " is never success", c == T.success, false)
    check(s .. " is never warning", c == T.warning, false)
    check(s .. " is never danger", c == T.danger, false)
end

print("brightness ranks them")
local function rank(c)
    return (c == T.text and "bright") or (c == T.text2 and "mid")
        or (c == T.muted and "recedes") or "other"
end
-- READY is what the card's summary line asks the reader to weigh, so
-- it leads. ACTIVE is context for the damage. Nothing can be reviewed
-- about a cooldown that was down, or a state we could not read.
check("ready leads", rank(T.StateColour("ready")), "bright")
check("active is context", rank(T.StateColour("active")), "mid")
check("on cooldown recedes", rank(T.StateColour("cooldown")), "recedes")
check("unknown recedes", rank(T.StateColour("unknown")), "recedes")
check("missing recedes", rank(T.StateColour("missing")), "recedes")

print("an unrecognised state recedes rather than shouting")
-- A new state added at a call site without touching this function
-- should not arrive on screen bright or coloured.
check("unknown input", rank(T.StateColour("brand new state")), "recedes")
check("nil input", rank(T.StateColour(nil)), "recedes")

-- ---- cyan holds two jobs now, and they are named ----
--
-- T.voidblue was doing nine: the reference's numbers, finding
-- confidence, menu headings, slash commands, clickable steps, an info
-- accent, healer gap marks, the minimap dot and frost damage. The two
-- that were real ideas got tokens. This is the guard against the tenth.
print("the accent has semantic names")
check("T.action exists", type(T.action) == "table", true)
-- SAME COLOUR, LEGIBLE VALUE - checked by hue, not by identity.
--
-- This asserted T.action == T.violet. The rule it guards is real: stop
-- a tenth job being invented for an accent, the way T.voidblue drifted
-- into nine. But byte-identity is a stricter rule than the intent, and
-- it blocked a legibility fix rather than a new colour.
--
-- T.violet measures 3.45:1 on the card surface, below the 4.5:1 small
-- text needs - and it failed before the surfaces were stepped too, at
-- 3.77:1. T.action is the same hue, two degrees off, lifted until it
-- passes. The accent keeps every large-area job where the deeper
-- colour is better.
--
-- So: must still BE the identity colour, and must be readable. A truly
-- new accent would fail the hue check; a too-dark one fails the
-- contrast check in harness_surfaces.
do
    local function hue(c)
        local r, g, b = c[1], c[2], c[3]
        local mx, mn = math.max(r, g, b), math.min(r, g, b)
        local d = mx - mn
        if d == 0 then return 0 end
        local h
        if mx == r then h = ((g - b) / d) % 6
        elseif mx == g then h = (b - r) / d + 2
        else h = (r - g) / d + 4 end
        return h * 60
    end
    local diff = math.abs(hue(T.action) - hue(T.violet))
    if diff > 180 then diff = 360 - diff end
    check("clickable text is the identity hue", diff < 10, true)
end
check("frost keeps the game's own colour",
      type(T.schoolFrost) == "table" and #T.schoolFrost == 3, true)
-- Frost is not ours to restyle - a player reads spell-school colour
-- without being told - so it must not be an alias of an addon accent
-- that a theme change could move underneath it.
check("frost is its own value, not an alias",
      T.schoolFrost ~= T.voidblue and T.schoolFrost ~= T.action, true)

-- ---- the class colour, and its fallback ----
--
-- RAID_CLASS_COLORS does not exist in a harness, and it can be absent
-- or incomplete on a live client too (a new class before an addon
-- update, or a UI replacement that clears it). The header line has to
-- stay legible either way, so the fallback is a real colour rather
-- than nil - SetTextColor(nil) is an error and an unhandled one takes
-- the whole header down.
print("class colour falls back rather than failing")
check("no table present", T.ClassColour("Priest") == T.text2, true)
check("nil class", T.ClassColour(nil) == T.text2, true)
check("empty class", T.ClassColour("") == T.text2, true)

RAID_CLASS_COLORS = {
    PRIEST = { r = 1, g = 1, b = 1 },
    DEATHKNIGHT = { r = 0.77, g = 0.12, b = 0.23 },
}
local pr = T.ClassColour("Priest")
check("a known class resolves", type(pr) == "table" and #pr == 3, true)
-- Two-word classes are the reason this takes the display name and
-- builds the token itself: "Death Knight" is keyed as DEATHKNIGHT.
local dk = T.ClassColour("Death Knight")
check("two-word class resolves", dk[1] > 0.7 and dk[2] < 0.2, true)
check("an unknown class still falls back",
      T.ClassColour("Tinkerer") == T.text2, true)
RAID_CLASS_COLORS = nil

-- ---- finding confidence, same ladder, different vocabulary ----
--
-- Core.FindingColour ranks how sure we are a FINDING deserves
-- attention. It had MEDIUM in amber and CONTEXTUAL in cyan, which broke
-- the ladder twice: amber made our own uncertainty look like a caution
-- about the finding, and cyan is the spec title, menu headings, slash
-- commands, the frost school and info notices, so it ranked nothing.
-- Core.lua is loaded with its own namespace, so its NS.T is a second
-- Theme table: colours must be compared against THAT one, not the copy
-- this file loaded first. Comparing across the two returns "other" for
-- every value and the ladder checks all fail for the wrong reason.
local NS = M.mustLoad({ "Theme.lua", "Core.lua" })
local T2 = NS.T or T
local function rank2(c)
    return (c == T2.text and "bright") or (c == T2.text2 and "mid")
        or (c == T2.muted and "recedes") or "other"
end
if type(NS.FindingColour) == "function" then
    print("confidence ranks by brightness too")
    check("high leads", rank2(NS.FindingColour("high")), "bright")
    check("medium is mid", rank2(NS.FindingColour("medium")), "mid")
    check("contextual recedes", rank2(NS.FindingColour("contextual")), "recedes")
    check("low recedes", rank2(NS.FindingColour("low")), "recedes")
    for _, lv in ipairs({ "high", "medium", "contextual", "low" }) do
        local c = NS.FindingColour(lv)
        check(lv .. " is never amber", c == T2.warning, false)
        check(lv .. " is never cyan", c == T2.voidblue, false)
    end
end

print("the evidence cards measure, they do not grade")
-- The card bar ran good/warn/danger, so a low opener score drew a red
-- bar three lines below a comment explaining that the LABEL is kept
-- neutral precisely so the card does not read as a red/green report
-- card. The bar was undoing what the label was careful about.
--
-- Red and green are the two colours this product has agreed never to
-- put on a comparison: they say right and wrong, and the engine
-- reports differences and declines to rank them.
do
    local raw = io.open("Hindsight/UI_Execution.lua"):read("*a")
    local lines = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        lines[#lines + 1] = cut and line:sub(1, cut - 1) or line
    end
    local code = table.concat(lines, "\n")
    -- RETIRED the Deep dive cleanup (owner, Dec 26): THE EVIDENCE cards left
    -- Deep dive's Casting (each section's answer and proof replace them), so
    -- there is no card bar to colour; the no-grading rule below still holds
    check("the evidence cards left the page",
        code:find('"THE EVIDENCE"', 1, true) == nil and code:find("local col = T.mine", 1, true) == nil, true)
    check("and no longer grades",
        code:find('local col = (s.kind == "good" and T.success)', 1, true),
        nil)
end

print(failed == 0 and "harness_states: all passed"
    or ("harness_states: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
