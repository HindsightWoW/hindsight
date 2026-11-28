-- harness_mechrows.lua
--
-- The pull timeline gives each mechanic its own named row.
--
-- Every mechanic was drawn into one amber lane, so eleven identical
-- ticks said a mechanic happened eleven times and never which one. The
-- name was recorded all along and reachable only by hovering each tick
-- in turn, which is not reading a chart.
--
-- The strip's own note argued against labels because eleven names
-- across 1100px would smear. Correct, for labels ON the marks - and
-- the answer is the gutter the strip already has: name it once on the
-- left, put its own times on its own line.
--
-- Death causes are rows too. Boss mods announce only what they are
-- configured to: one encounter produced six "Adds (n)" warnings and
-- nothing else, so the strip showed a single row of adds while SURVIVAL
-- listed Shatter, Frost Orb and Unending Tides with exact times, read
-- from death records the timeline never received.
--
-- The grouping is tested directly. It is pure data work, and the
-- drawing around it needs a client.

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-14s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local MECH_ROWS = 6

-- The counter rule is the REAL one, loaded from Rotation.lua. This file
-- used to carry its own copy, which meant the addon's rule could change
-- (or be wrong, as the trailing-only version was) with this staying
-- green. Two copies of a rule are two rules.
local M = dofile("wowstub.lua")
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
local baseName = NS.MechBaseName
assert(type(baseName) == "function",
    "NS.MechBaseName missing from Rotation.lua")

-- The same grouping UI_Timeline performs, driven on its own.
-- deathNames/deathAts are optional and read FIRST.
local function group(names, ats, cap, deathNames, deathAts)
    cap = cap or MECH_ROWS
    local byName, order, killer = {}, {}, {}
    for i = 1, #(deathAts or {}) do
        local nm = baseName(deathNames[i] or "Death")
        if not byName[nm] then byName[nm] = {}; order[#order + 1] = nm end
        byName[nm][#byName[nm] + 1] = deathAts[i]
        killer[nm] = true
    end
    for i = 1, #ats do
        local nm = baseName(names[i] or "Mechanic")
        if not byName[nm] then byName[nm] = {}; order[#order + 1] = nm end
        byName[nm][#byName[nm] + 1] = ats[i]
    end
    table.sort(order, function(a, b)
        if killer[a] ~= killer[b] then return killer[a] and true or false end
        local ca, cb = #byName[a], #byName[b]
        if ca ~= cb then return ca > cb end
        return a < b
    end)
    local out = {}
    for i = 1, math.min(cap, #order) do
        out[#out + 1] = { label = order[i], times = byName[order[i]],
                          killer = killer[order[i]] or false }
    end
    if #order > cap then
        local rest = {}
        for i = cap + 1, #order do
            for _, t in ipairs(byName[order[i]]) do rest[#rest + 1] = t end
        end
        out[#out + 1] = { label = (#order - cap) .. " others", times = rest }
    end
    return out
end

print("a pull becomes one row per mechanic")
local rows = group({ "Shatter", "Frost Orb", "Shatter", "Unending Tides",
                     "Shatter", "Frost Orb" },
                   { 227, 100, 296, 475, 445, 276 })
check("three names, three rows", #rows, 3)
check("the commonest leads", rows[1].label, "Shatter")
check("with all of its times", #rows[1].times, 3)
check("and the rarest is last", rows[3].label, "Unending Tides")

print("every mark survives the grouping")
-- A row per name is only honest if nothing is lost on the way.
local total = 0
for _, r in ipairs(rows) do total = total + #r.times end
check("six marks in, six marks out", total, 6)

print("ties keep a stable order")
-- Two mechanics at the same count must not swap places between draws:
-- a row that moves when nothing changed reads as a different fight.
local a = group({ "Bravo", "Alpha", "Bravo", "Alpha" }, { 1, 2, 3, 4 })
local b = group({ "Alpha", "Bravo", "Alpha", "Bravo" }, { 2, 1, 4, 3 })
check("same rows either way", a[1].label .. "," .. a[2].label,
    b[1].label .. "," .. b[2].label)

print("a long fight is capped, and says so")
-- Twenty distinct warnings would push every other section off the tab.
local n, t = {}, {}
for i = 1, 9 do n[i] = "M" .. i; t[i] = i * 10 end
local many = group(n, t, 6)
check("six named rows plus one", #many, 7)
check("the tail is named, not dropped", many[7].label, "3 others")
-- Pooled rather than discarded: "and three others" is a fact, silence
-- is not.
check("and still carries its marks", #many[7].times, 3)

print("no mechanics at all yields no rows")
-- The caller keeps the empty lane in that case, so an encounter with
-- no boss-mod data still reads as a track rather than a missing row.
check("nothing in, nothing out", #group({}, {}), 0)

print("boss-mod counters collapse into one row")
-- "Adds (1)" through "Adds (7)" arrived as seven names and drew seven
-- rows of one mark each - the exact opposite of the point.
local adds = group({ "Adds (1)", "Adds (3)", "Adds (4)", "Adds (7)" },
                   { 40, 95, 150, 205 })
check("seven labels, one row", #adds, 1)
check("named without the counter", adds[1].label, "Adds")
check("with every mark", #adds[1].times, 4)

print("a parenthesised source is not a counter")
-- Two bosses casting the same-named ability really are two rows.
local src = group({ "Shatter (Nymrissa)", "Shatter (Ula'tek)" }, { 10, 20 })
check("sources stay apart", #src, 2)

print("what killed you gets its own row, above the warnings")
local both = group({ "Adds (1)", "Adds (2)", "Adds (3)", "Adds (4)" },
                   { 40, 95, 150, 205 },
                   6,
                   { "Shatter", "Frost Orb", "Shatter" },
                   { 227, 100, 296 })
check("three rows", #both, 3)
check("the killer leads", both[1].label, "Shatter")
check("and is marked as one", both[1].killer, true)
check("adds still present", both[3].label, "Adds")
check("and not marked a killer", both[3].killer, false)

print("a killing ability outranks a commoner warning at the cap")
-- The boss mod announces what it was told to; what killed you matters
-- more, so it must not be the row the cap discards.
local n, t = {}, {}
for i = 1, 8 do n[i] = "W" .. i; t[i] = i * 10 end
local capped = group(n, t, 3, { "Shatter" }, { 500 })
check("the killer survives the cap", capped[1].label, "Shatter")
check("and still leads", capped[1].killer, true)

print("a counter mid-label is still a counter")
-- "Add (3) soon" kept its counter under the trailing-only rule, so the
-- pre-warning split one row per firing all over again.
local soon = group({ "Add (3) soon", "Add (4) soon", "Add (5) soon" },
                   { 35, 90, 145 })
check("three firings, one row", #soon, 1)
check("named without the counter", soon[1].label, "Add soon")
check("with every mark", #soon[1].times, 3)

print("a pre-warning is not the thing it warns of")
-- Merged, each occurrence would draw two marks seconds apart and the
-- row's rhythm would double.
local pair = group({ "Add (3) soon", "Adds (3)", "Add (4) soon", "Adds (4)" },
                   { 35, 40, 90, 95 })
check("warning and arrival stay apart", #pair, 2)

print("the counter goes, the source stays, wherever each sits")
check("counter before a source", baseName("Wave (2) (Nymrissa)"),
    "Wave (Nymrissa)")
check("leading counter", baseName("(3) Adds"), "Adds")
check("no doubled space left behind", baseName("Add  (3)  soon"), "Add soon")
check("a bare counter is kept, not blanked", baseName("(3)"), "(3)")
check("a name with no counter is untouched", baseName("Frost Orb"),
    "Frost Orb")

print("the timeline uses the one rule, not a copy of it")
-- Source-checked because the grouping above is still driven here, not
-- in UI_Timeline; a local rule reappearing there would pass everything
-- else in this file.
do
    local fh = assert(io.open("Hindsight/UI_Timeline.lua"))
    local src = fh:read("*a")
    fh:close()
    check("calls NS.MechBaseName",
        src:find("local baseName = NS.MechBaseName", 1, true) ~= nil, true)
    check("carries no counter pattern of its own",
        src:find("%(%d+%)", 1, true) == nil, true)
end

print(failed == 0 and "harness_mechrows: all passed"
    or ("harness_mechrows: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
