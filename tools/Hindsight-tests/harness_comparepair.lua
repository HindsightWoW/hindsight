-- harness_comparepair.lua
--
-- How "your value against the reference's" is written.
--
-- It is the most repeated idea in the addon and it was hand-composed at
-- every site, so it came out differently at each one. Findings read
-- yours (T.mine) then a » then theirs in T.voidblue. Follow-ups read
-- theirs in T.reference then "vs" then yours in T.muted. Two orders,
-- two separators, and two different colours for the reference on the
-- same screen - T.voidblue is #4CC9F0, a bright cyan, and T.reference
-- is #8398B3, a muted grey-blue. Nothing told the reader they meant the
-- same thing.
--
-- Cyan was never the reference colour. It is also the spec title, the
-- menu headings, slash-command text, the frost school and info
-- notices, which is why the review's line about it lands: every colour
-- should answer a question, and this one answers none.
--
-- The grammar fixed here is yours first, reference as context, because
-- that is the order every finding sentence already reads in.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-24s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local T = M.mustLoad({ "Theme.lua" }).T
assert(type(T.ComparePair) == "function", "ComparePair is missing")

-- T.hex wraps a colour round text, so the rendered string carries the
-- colour as a hex prefix. Finding a colour in the output means asking
-- whether its hex appears at all.
local function has(s, colour)
    return string.find(s, T.hex(colour, ""):sub(1, 10), 1, true) ~= nil
end
local function pos(s, needle)
    return string.find(s, needle, 1, true) or 0
end

local out = T.ComparePair(4.2, 5.8, { unit = "/ min" })

print("both values survive")
check("yours appears", pos(out, "4.2") > 0, true)
check("the reference appears", pos(out, "5.8") > 0, true)
check("the unit appears once", select(2, out:gsub("/ min", "")), 1)

print("yours comes first")
-- The row is about the player; the reference is the context. Reading
-- the reference first made the follow-up rows argue the other way
-- round from every finding sentence in the addon.
check("yours before theirs", pos(out, "4.2") < pos(out, "5.8"), true)

print("one separator, the allow-listed one")
-- The game font renders Latin-1 only, so the separator has to be a
-- glyph harness_glyphs permits. » is \194\187; "vs" was the other
-- spelling in use and is not a separator, it is a word.
check("uses \194\187", pos(out, "\194\187") > 0, true)
check("does not say 'vs'", pos(out, "vs") > 0, false)
check("exactly one separator", select(2, out:gsub("\194\187", "")), 1)

print("the reference is the reference colour")
check("reference side uses T.reference", has(out, T.reference), true)
check("cyan never stands in for it", has(out, T.voidblue), false)
check("yours uses T.mine", has(out, T.mine), true)

print("unscored dims the reference, it does not drop it")
-- The comparison still happened; we just are not claiming it means
-- anything on this row.
local un = T.ComparePair("62%", "41%", { unscored = true })
check("both values still present",
      pos(un, "62%") > 0 and pos(un, "41%") > 0, true)
check("dimmed to text2", has(un, T.text2), true)
check("still never cyan", has(un, T.voidblue), false)

print("strings and numbers both work")
-- Call sites format differently - "%.1f" for rates, "62%" already
-- formatted for percentages - so the component takes either.
check("numbers get the default format",
      pos(T.ComparePair(4, 5), "4.0") > 0, true)
check("strings pass through",
      pos(T.ComparePair("13 of 15", "15 of 15"), "13 of 15") > 0, true)
check("a custom format is honoured",
      pos(T.ComparePair(4, 5, { fmt = "%.0f" }), "4") > 0, true)

print("no unit means no trailing space")
check("no unit renders nothing extra",
      pos(T.ComparePair(1.0, 2.0), "nil"), 0)

print("dim is the divergence emphasis, not a colour slot")
-- A cast rate inside the 10% band recedes, exactly as T.Divergence
-- decided. The reference side does not move: it is the same reference
-- either way.
local d = T.ComparePair(4.3, 4.0, { dim = true })
check("your side recedes", has(d, T.muted), true)
check("the reference is unchanged", has(d, T.reference), true)
check("undimmed uses T.mine", has(T.ComparePair(4.3, 4.0), T.mine), true)

print(failed == 0 and "harness_comparepair: all passed"
    or ("harness_comparepair: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
