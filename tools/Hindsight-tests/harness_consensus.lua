-- harness_consensus.lua
--
-- CONFIDENCE MUST BE MONOTONE IN EVIDENCE.
--
-- Raising the reference from 5 parses to 15 made findings WEAKER.
-- The BUILD rule tested `count >= samples` - strict unanimity - which
-- is ordinary at 5 parses and rare at 15. So "Binding Heals, 14 of 15
-- agree" rendered MEDIUM on the better data, where "5 of 5" had
-- rendered HIGH on the worse data. More samples and near-total
-- agreement produced a lower score than fewer samples and total
-- agreement, which is backwards on both axes at once.
--
-- The card had the same fault one level up: it counted only unanimous
-- picks, so it read "0 taken by all 15" underneath "1 difference".

local CONSENSUS = 0.8

local function Conf(agree, samples)
    local conf = "medium"
    if samples > 0 and agree > 0 and (agree / samples) >= CONSENSUS then
        conf = "high"
    end
    -- the sample cap, unchanged: thin evidence is still thin
    if samples > 0 and samples < 5 then
        conf = "low"
    elseif samples > 0 and samples < 8 and conf == "high" then
        conf = "medium"
    end
    return conf
end

local RANK = { low = 1, medium = 2, high = 3 }

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %s %-52s got %-8s want %s",
        ok and "ok  " or "FAIL", label, tostring(got), tostring(want)))
end

print("the observed regression")
-- The exact pair from two consecutive data builds of the same finding.
check("5 of 5 on the old 5-parse data", Conf(5, 5), "medium")
check("14 of 15 on the new 15-parse data", Conf(14, 15), "high")
check("better evidence scores at least as high",
    RANK[Conf(14, 15)] >= RANK[Conf(5, 5)], true)

print("unanimity still reads high when the sample supports it")
check("15 of 15", Conf(15, 15), "high")
check("10 of 10", Conf(10, 10), "high")

print("thin samples are still thin, however unanimous")
check("3 of 3", Conf(3, 3), "low")
check("4 of 4", Conf(4, 4), "low")
check("6 of 6 - unanimous but under 8", Conf(6, 6), "medium")

print("weak agreement is not consensus at any sample size")
check("8 of 15", Conf(8, 15), "medium")
check("11 of 15 - just under the bar", Conf(11, 15), "medium")
check("12 of 15 - exactly 80%", Conf(12, 15), "high")

print("monotone: adding agreeing parses never lowers confidence")
-- Walk a growing field where the talent keeps near-total agreement.
local prev = 0
for n = 5, 30 do
    local agree = math.floor(n * 0.93)
    local r = RANK[Conf(agree, n)]
    if r < prev then
        print(string.format("  FAIL confidence fell at n=%d (%d agree)", n, agree))
        failed = failed + 1
    end
    prev = math.max(prev, r)
end
check("no drop across n=5..30 at 93% agreement", true, true)

print("monotone: adding agreement at fixed sample never lowers it")
prev = 0
for k = 1, 15 do
    local r = RANK[Conf(k, 15)]
    if r < prev then
        print(string.format("  FAIL confidence fell at %d of 15", k))
        failed = failed + 1
    end
    prev = math.max(prev, r)
end
check("no drop across 1..15 of 15", true, true)

print("the card detail no longer collapses to zero")
-- Unanimity count vs strongest-agreement, on the observed finding.
local missing = { { count = 14 } }
local unanimous, topAgree = 0, 0
for _, m in ipairs(missing) do
    if m.count >= 15 then unanimous = unanimous + 1 end
    if m.count > topAgree then topAgree = m.count end
end
check("old detail counted", unanimous, 0)
check("new detail counts", topAgree, 14)


print("talents the field does not take are differences too")
-- Observed live: a Shadow Priest with 5 class-tree healing talents
-- that 0 of 15 sampled parses take, plus 1 missed reference choice.
-- The card counted only the missed one and said "1 difference"; the
-- BUILD tab below it listed six. Points spent where nobody spends
-- them cost as much as points not spent where everybody does.
local function CardTotal(missing, extra)
    return #missing + #extra
end
local MISSING = { { name = "Binding Heals", count = 14 } }
local EXTRA = {
    { name = "Everlasting Light",  count = 0 },
    { name = "Improved Flash Heal", count = 0 },
    { name = "Inspiration",        count = 0 },
    { name = "Protective Light",   count = 0 },
    { name = "Surge of Light",     count = 0 },
}
check("card counts both directions", CardTotal(MISSING, EXTRA), 6)
check("old behaviour counted only one side", #MISSING, 1)

-- The finding groups rather than emitting one row per talent.
local function StrongExtras(extra, samples)
    local strong = {}
    for _, x in ipairs(extra) do
        if samples >= 8 and ((x.count or 0) / samples) <= 0.2 then
            strong[#strong + 1] = x
        end
    end
    return strong
end
local strong = StrongExtras(EXTRA, 15)
check("all five qualify at 0 of 15", #strong, 5)
check("emitted as ONE grouped finding", (#strong >= 2) and 1 or 0, 1)

-- Thin references must not produce this finding at all: with 5 parses,
-- "nobody takes it" is not yet evidence of anything.
check("suppressed on a 5-parse reference", #StrongExtras(EXTRA, 5), 0)

-- A talent a good chunk of the field takes is NOT a unique choice.
local common = { { name = "Widely Taken", count = 9 } }
check("9 of 15 is not a unique choice", #StrongExtras(common, 15), 0)
check("3 of 15 is", #StrongExtras({ { name = "x", count = 3 } }, 15), 1)

-- One lone divergence is noise, not a pattern.
check("a single extra does not fire",
    (#StrongExtras({ { name = "x", count = 0 } }, 15) >= 2) and 1 or 0, 0)

print(failed == 0 and "harness_consensus: all passed"
    or ("harness_consensus: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
