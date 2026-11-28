-- Overheal scoring: direction and discrimination.
--
-- Two defects this pins, both of which shipped:
--
--  1. The band was max(0.20, ref) * 2 - SIXTY-EIGHT POINTS WIDE at a
--     34% reference. A player at 40%, six points WORSE than the sampled
--     parses, scored 91 and the card read "High alignment" in green.
--     You had to reach 58% before it stopped saying that. A band that
--     wide cannot discriminate, and green on a worse-than-reference
--     number tells the reader the opposite of what the data says.
--
--  2. band() is symmetric - it is built for metrics where matching the
--     reference is the goal and either side is equally fine. Overheal
--     is not one of those: below is strictly better, above is strictly
--     worse, and "alignment" erases exactly the half of the meaning
--     that matters.
--
-- The scoring runs through the real RotationDiff path rather than a
-- copy of the formula, so a change to the formula is caught here rather
-- than agreeing with a duplicate that drifted.

local M = dofile("wowstub.lua")
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

local fails = 0
local function check(name, cond, got)
    if cond then
        print("  ok    " .. name)
    else
        print(("  FAIL  %s%s"):format(name,
            got and ("  (got " .. tostring(got) .. ")") or ""))
        fails = fails + 1
    end
end

-- Drive the scorer with a healer pull and a reference overheal rate.
-- total is EFFECTIVE healing and over is separate, which is the
-- convention the recorder stores and the generator emits.
-- RotationDiff takes no arguments: it reads the reference through
-- NS.HeroProfile and the pull from HindsightCharDB.lastPull. Inject at
-- those two seams so the real scoring path runs end to end.
--
-- total is EFFECTIVE healing with over separate, which is the
-- convention the recorder stores and the generator emits.
local function score(minePct, refPct)
    local total = 1000000
    local over = math.floor(total * minePct / (1 - minePct))
    local prof = {
        spec = "Discipline",
        -- a cast profile must exist or RotationDiff bails before scoring
        cpm = { ["585"] = 6.0 },
        opener = { 585 },
        overheal = refPct and { pct = refPct, samples = 9, byId = {} } or nil,
    }
    NS.HeroProfile = function()
        return prof, "Priest:Discipline", { mode = "hero", name = "Voidweaver",
                                            samples = 9 }
    end
    NS.MyProfile = function() return prof, "Priest:Discipline" end
    HindsightCharDB.lastPull = {
        role = "HEALER", spec = "Discipline",
        specKey = "Priest:Discipline",
        counts = { [585] = 30 }, seq = { 585 }, events = 30,
        start = 0, stop = 300, duration = 300,
        heal = { total = total, over = over, byId = {} },
    }
    local out, err = NS.RotationDiff()
    assert(out and out.scores,
        "RotationDiff produced no scores: " .. tostring(err))
    return out.scores.overheal
end

-- ---- the shipped defect, pinned ----------------------------------
local s = score(0.40, 0.34)
if not s then
    print("  FAIL  no overheal score produced for a healer pull")
    os.exit(1)
end
check("40% vs 34% is NOT labelled green", s.kind ~= "good", s.kind)
check("40% vs 34% names its direction",
    tostring(s.label):find("[Aa]bove") ~= nil, s.label)
check("40% vs 34% no longer scores in the high band",
    s.value < 85, string.format("%.1f", s.value or -1))

-- ---- direction ----------------------------------------------------
local below = score(0.28, 0.34)
check("below reference is good", below.kind == "good", below.kind)
check("below reference says so",
    below.label == "At or below reference", below.label)
check("below reference scores full marks", below.value >= 99, below.value)

local equal = score(0.34, 0.34)
check("matching the reference is good", equal.kind == "good", equal.kind)

-- Monotonic: worse overheal must never score better.
local prev = 101
local mono = true
for _, p in ipairs({ 0.34, 0.38, 0.42, 0.46, 0.50, 0.55 }) do
    local v = score(p, 0.34).value
    if v > prev then mono = false end
    prev = v
end
check("score falls monotonically as overheal rises", mono)

-- ---- discrimination ----------------------------------------------
-- The old band could not tell 34% from 57%. This asserts the band has
-- actually narrowed, not just been relabelled.
check("a 17-point regression is not 'close'", score(0.51, 0.34).value <= 5,
    score(0.51, 0.34).value)
check("a large regression is scored bad",
    score(0.55, 0.34).kind == "bad", score(0.55, 0.34).kind)

-- Low-reference specs get a floored band, so a small absolute rise is
-- not treated as catastrophic noise.
local lowRef = score(0.12, 0.10)
check("floored band tolerates small absolute rise at low reference",
    lowRef.value > 50, lowRef.value)

-- ---- no reference -------------------------------------------------
local none = score(0.40, nil)
check("with no reference, waste wording is used, not alignment",
    tostring(none.label):find("waste") ~= nil, none.label)
check("with no reference, no refPct is claimed", none.refPct == nil)

if fails > 0 then
    print(("harness_overheal: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_overheal: all passed")
