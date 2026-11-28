-- recount_reference.lua <SpecData.lua>
--
-- Ruling 005's offline sitting: re-measure, on the INSTALLED reference,
-- the counts the skeptic took from an older file (2026-09-14):
--   * cast logs per hero-tree bucket (how many under 10, under 5, exactly 1);
--   * opener agreement per position (other logs matching the top log);
--   * how concentrated "after A, top players press B" is (median top
--     share; share of rows at 70% or more);
--   * per spec, how many after-A rows reach 70% with 10+ cast logs - an
--     UPPER BOUND for E1, because these counts are pooled across logs.
-- Read-only. Prints plain text; recount_reference.py runs it.
-- Works on Lua 5.1 to 5.4.

local path = arg and arg[1]
if not path then print("usage: lua recount_reference.lua SpecData.lua"); os.exit(2) end
local NS = {}
local chunk, err = loadfile(path)
if not chunk then print("cannot load: " .. tostring(err)); os.exit(2) end
local ok, e2 = pcall(chunk, "Hindsight", NS)
if not ok then print("cannot run: " .. tostring(e2)); os.exit(2) end
local ref = NS.Reference or {}
local meta = NS.ReferenceMeta or {}
local by = ref.__byEncounter or {}

local function median(t)
    if #t == 0 then return nil end
    local c = {}
    for i, v in ipairs(t) do c[i] = v end
    table.sort(c)
    local m = math.floor(#c / 2)
    if #c % 2 == 1 then return c[m + 1] end
    return (c[m] + c[m + 1]) / 2
end

local buckets = {}          -- { kind, n }
local agreeAt = {}          -- position -> list of share
local topShares = {}        -- list of top pct per after-A row
local strongBySpec = {}     -- spec -> { rows70 = n, buckets = n }
local nEnc, nProf = 0, 0

local function bucket(kind, spec, b, segmented)
    local n = tonumber(b.castSamples) or 0
    buckets[#buckets + 1] = { kind = kind, n = n, seg = segmented }
    local others = math.max((tonumber(b.openerSamples) or n) - 1, 0)
    if others > 0 and type(b.openerAgree) == "table" then
        for i, a in ipairs(b.openerAgree) do
            agreeAt[i] = agreeAt[i] or {}
            local t = agreeAt[i]
            t[#t + 1] = (tonumber(a) or 0) / others
        end
    end
    local s = strongBySpec[spec] or { strong = 0, buckets = 0 }
    strongBySpec[spec] = s
    s.buckets = s.buckets + 1
    local rows70 = 0
    for _, nexts in pairs(b.trans or {}) do
        local top = 0
        for _, pct in pairs(nexts) do
            pct = tonumber(pct) or 0
            if pct > top then top = pct end
        end
        topShares[#topShares + 1] = top
        if top >= 70 then rows70 = rows70 + 1 end
    end
    -- one boss, one hero tree: the unit E1 is judged on
    if rows70 >= 3 and n >= 10 then s.strong = s.strong + 1 end
end

for _, set in pairs(by) do
    nEnc = nEnc + 1
    local kind = set.__kind or "raid"
    for k, p in pairs(set) do
        if type(k) == "string" and k:sub(1, 2) ~= "__" and type(p) == "table" then
            nProf = nProf + 1
            if type(p.heroes) == "table" and next(p.heroes) then
                for _, b in pairs(p.heroes) do bucket(kind, k, b, true) end
            else
                bucket(kind, k, p, false)
            end
        end
    end
end

print(("reference  generated %s  season %s  sha256 %s"):format(
    tostring(meta.generated), tostring(meta.season), tostring(meta.sha256 or ""):sub(1, 12)))
print(("%d encounters, %d spec profiles, %d hero-tree buckets"):format(nEnc, nProf, #buckets))

print("\ncast logs per bucket")
for _, kind in ipairs({ "raid", "dungeon" }) do
    local tot, u10, u5, one = 0, 0, 0, 0
    for _, b in ipairs(buckets) do
        if b.kind == kind then
            tot = tot + 1
            if b.n < 10 then u10 = u10 + 1 end
            if b.n < 5 then u5 = u5 + 1 end
            if b.n == 1 then one = one + 1 end
        end
    end
    print(("  %-8s %4d buckets: %4d under 10, %4d under 5, %4d with exactly 1"):format(kind, tot, u10, u5, one))
end
do  -- the skeptic counted the split buckets only (a spec with two trees in the logs)
    local tot, u10, u5, one = 0, 0, 0, 0
    for _, b in ipairs(buckets) do
        if b.seg then
            tot = tot + 1
            if b.n < 10 then u10 = u10 + 1 end
            if b.n < 5 then u5 = u5 + 1 end
            if b.n == 1 then one = one + 1 end
        end
    end
    print(("  split by tree only: %d buckets: %d under 10, %d under 5, %d with exactly 1"):format(tot, u10, u5, one))
end

print("\nopener agreement (share of the other logs matching the top log)")
for i = 1, math.min(#agreeAt, 20) do
    local m = median(agreeAt[i])
    if m then print(("  position %2d: median %3.0f%%  (%d buckets)"):format(i, 100 * m, #agreeAt[i])) end
end

print("\nafter A, the most common next press")
local m = median(topShares)
local n70 = 0
for _, v in ipairs(topShares) do if v >= 70 then n70 = n70 + 1 end end
print(("  %d rows: median top share %s%%, %d (%.0f%%) at 70%% or more"):format(
    #topShares, m and string.format("%.0f", m) or "-", n70,
    #topShares > 0 and 100 * n70 / #topShares or 0))

print("\nE1 upper bound: (boss, hero tree) buckets with 10+ cast logs and 3+ rows at 70%+")
print("  pooled counts, and one press logging two ids counts as a 100% row, so this")
print("  can only overstate; E1 itself counts per log, pressable casts only")
local specs = {}
for spec, s in pairs(strongBySpec) do specs[#specs + 1] = { spec = spec, n = s.strong, of = s.buckets } end
table.sort(specs, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.spec < b.spec end)
local passing = 0
for _, s in ipairs(specs) do if s.n > 0 then passing = passing + 1 end end
print(("  %d of %d specs have at least one such bucket"):format(passing, #specs))
for _, s in ipairs(specs) do print(("    %-28s %3d of %3d buckets"):format(s.spec, s.n, s.of)) end
print("\n(the skeptic, on the 2026-09-14 file: 218 buckets, 105 under 10, 62 under 5, 22 with 1;")
print(" opener agreement median 6 of ~19 at position 1, 4-5 after; 19,780 rows, median 39%, 12% at 70%+)")
