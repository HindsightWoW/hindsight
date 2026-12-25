-- harness_areacard.lua
--
-- The three Overview area cards state a POPULATION and a CONFIDENCE,
-- and never a bar.
--
-- The bar they replace was a composite score in disguise. Four areas
-- used four denominators - 8, 8, runs*3, 5 - with three different
-- doubling rules, all drawn as the same object on the same row, which
-- invites a comparison across areas that none of the scales support.
-- The changelog's first deliberate limitation says there is no number
-- out of 100 because separate measurements do not share a scale. A
-- meter is that number, drawn instead of printed.
--
-- It also had no stated direction. Every formula was `1 - x`, so a
-- fuller bar meant better in all four areas including deaths, and that
-- was not legible from the bar itself.
--
-- Pinned in the SOURCE rather than through a render, because the
-- failure mode is a meter coming back - a reinstated field, a copied
-- block, a merge - and that is visible as text long before it is
-- visible as a texture. Two of these strings existed and were wrong
-- for weeks without any harness noticing, which is the argument for
-- asserting on them at all.

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-52s got %-8s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local function read(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local src = f:read("*a")
    f:close()
    return src
end

-- COMMENTS ARE NOT CODE. Counting raw text means this file's own
-- explanations register as matches: a check for "not compared" found
-- three, two of them in comments describing why the string exists.
-- Five separate assertions have now failed this way against correct
-- code, across three harnesses. Stripping is cheaper than remembering.
local function code(src)
    local out = {}
    for line in (src .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        out[#out + 1] = cut and line:sub(1, cut - 1) or line
    end
    return table.concat(out, "\n")
end

local core = code(read("Hindsight/Core.lua"))
local ov = code(read("Hindsight/UI_Overview.lua"))

print("the source is readable")
check("Core.lua found", core ~= nil and #core > 0, true)
check("UI_Overview.lua found", ov ~= nil and #ov > 0, true)
if not core or not ov then
    print("harness_areacard: 2 FAILED")
    os.exit(1)
end

-- A count, not a search: `find` proves one occurrence exists and says
-- nothing about the other three. The meter shipped in four places.
local function count(src, pat)
    local n, i = 0, 1
    while true do
        local a, b = src:find(pat, i, true)
        if not a then return n end
        n, i = n + 1, b + 1
    end
end

print("no area card computes a meter")
check("Core emits no meter field", count(core, "meter = "), 0)
-- The formula's SHAPE, not a fragment of it. A first attempt counted
-- ") / 8" and matched both an unrelated "/ 86400" and this file's own
-- comment quoting the old expression - a check that fails for reasons
-- having nothing to do with what it is guarding.
check("no meter formula remains", count(core, "math.max(0, 1 -"), 0)
check("UI reads no meter", count(ov, "a.meter"), 0)
check("UI creates no meter texture", count(ov, "c.meterBg"), 0)

-- UPDATED 1.10.3 (ruling 009, B5): the strip and its pills are retired
-- ("N to review" is gone); NS.Areas gives each tab one line from the
-- tab's own source. The intents are kept and checked where they live now:
--   * each area says whose figures it counts (players, your pulls/runs);
--   * survival claims no reference population;
--   * no confidence word or meter decorates a count on the Overview;
--   * a thin field says so in the tab's own words;
--   * an area that was not compared says so.
print("every area card states its population")
check("four population lines",
    count(core, 'population = NS.Plural(N, "player")')
    + count(core, 'population = "your " .. NS.Plural(n, "pull")')
    + count(core, 'population = "your " .. NS.Plural(runs, "run")'), 3)
check("build names reference players",
    core:find("reference player", 1, true) ~= nil, true)
check("execution names cast logs",
    core:find("cast log", 1, true) ~= nil, true)
check("cards call NS.Confidence",
    count(ov, "NS.Confidence(") + count(ov, "a.confidence"), 0)

print("survival claims no reference population")
-- UPDATED 1.10.3 (judge section 13, D3): the line names the difficulty it
-- counts, "{d} deaths in {n} {D} pulls on this boss" or "..., all
-- difficulties", so the format carries the suffix.
-- UPDATED Dec 25 (owner): "on this boss" comes from NS.ScopedPulls(n,
-- rec, true), before a past session's day ("22 deaths in 21 Mythic pulls
-- on this boss on Monday"), so the format holds the scoped pulls only.
check("survival says whose pulls",
    count(core, '"%s in %s%s"') >= 1 and count(core, 'NS.ScopedPulls(n, rec, true)') >= 1, true)

print("the line fits the card")
local longest = ("%d reference players"):format(999)
    .. " \194\183 " .. "not compared"
check("longest line within budget", #longest <= 40, true)
check("pop line uses the tight separator",
    count(core, '" \\194\\183 %d you take that none of the %d do"'), 1)
-- (1.10.3: Execution's line under it is A's whole basis line, which
-- names what was counted and the cast logs it is compared with)
check("the suffix carries the tight separator",
    count(core, 'sub = ex.basis or (ex.lead and ex.lead.basis) or ""'), 1)
check("confidence word is bare",
    count(ov, '.. " confidence"'), 0)

print("the word only appears when it says something")
check("a healthy field prints the count alone",
    count(ov, '" sample"'), 0)
check("a thin field is called out",
    count(core, 'L.template, L.text = "B6", string.format("Too few players to say (%d).", N)'), 1)
check("survival still says not compared",
    count(core, '"Not compared on this pull"') >= 1, true)
check("the UI can say not compared",
    core:find("Not compared on this pull", 1, true) ~= nil, true)

print("the right column leaves room for its own panel border")
-- SectionPanel insets 14px either side of a column. For the right
-- column that put the border past the content, where the window frame
-- hid it and the panel read as three-sided. Clamping the panel made
-- the border appear, and then it landed exactly on the text: "55%
-- fighting" and the TIME column of RECENT PULLS touched the line.
--
-- The column reserves the inset now, so the panel and the rows agree
-- about where the edge is. `ov` is already comment-stripped above.
check("the inset is reserved by name",
    ov:find("PANEL_INSET", 1, true) ~= nil, true)
check("and subtracted from the right column",
    ov:find("GUTTER - PANEL_INSET", 1, true) ~= nil, true)

print("the reference panel reconciles its own numbers")
-- One live screen carried three populations and no way to connect
-- them: the header said "5 reference players", the REFERENCE panel
-- said "Hero tree: Oracle only" and "Reference players 30", and BUILD
-- two tabs over said "5 of 30 run it". "Oracle only" was simply false -
-- the reference is not Oracle-only, the BUCKET is.
check("the panel no longer claims a tree-only reference",
    ov:find('" only"', 1, true), nil)
-- UPDATED 1.10.3 (ruling 009, B5): this passed on the retired cards'
-- talent chips ("%d of %d players take it"); the split itself is the
-- hero-tree sentence (NS.HeroTreeHead), which the Overview quotes as
-- Build's lead (B3). Checked where it is written.
check("and carries the split instead",
    core:find('"%d%% of top players here run %s (%d of %d); the rest run %s."', 1, true) ~= nil, true)

print("the card band and the findings column share one width")
-- The cards summarise what the column below them lists, so they are
-- the same width by definition. They were computed from two separately
-- written constants - 0.66 for the band, 0.64 for the column - and the
-- moment one was tuned they drifted: the band ran 23px wider, leaving
-- 11px between the SURVIVAL card and the RECENT PULLS border where
-- every other gap on the screen is 34. It read as a collision.
--
-- Same defect as two definitions of one setting: they agreed until one
-- was edited.
check("the split is a single named constant",
    ov:find("NS.COL_SPLIT = 0.64", 1, true) ~= nil, true)
check("the card band reads it",
    ov:find("T.gap %* 6%) %* NS.COL_SPLIT") ~= nil, true)
check("and so does the column",
    ov:find("GUTTER%) %* NS.COL_SPLIT") ~= nil, true)
check("no stray ratio remains",
    ov:find("0.66", 1, true), nil)

print("full-width tables stop short of their own panel border")
-- SectionPanel insets 14px either side, so a full-width panel's right
-- border lands at CONTENT_W - which is where the last column ended.
-- Every right-aligned value in the addon sat ON the border: "25 of 25"
-- on BUILD, "off by one" on the opener, TIME on RECENT PULLS, every
-- chevron. Taken in Cells rather than at forty call sites, because
-- that is the one funnel every header and every row passes through.
do
    local raw = io.open("Hindsight/UI.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")
    check("the inset is named once",
        code:find("TABLE_INSET = 14", 1, true) ~= nil, true)
    -- Only the full-width case. A column-scoped table's border already
    -- sits outside its width, and subtracting twice opens a gap
    -- instead of closing one.
    -- UPDATED task 10c: and a column flush with the right edge, whose
    -- panel is clamped to the content (harness_gridalign runs the rule
    -- on each kind of column)
    check("and applies only to full-width and right-flush tables",
        code:find("if col == nil then return TABLE_INSET end", 1, true) ~= nil
        and code:find("(ColX(col) + ColW(col) > CONTENT_W - TABLE_INSET) and TABLE_INSET or 0", 1, true) ~= nil, true)
end

print("the two data tokens differ by hue, not just by value")
-- They were a grey-blue and white - the same white as body text - so
-- every chart came out greyscale and the eye had nothing to sort by
-- but position. A warm token for "you" was measured and rejected: sand
-- sits seven degrees from warning amber at the same brightness.
do
    local raw = io.open("Hindsight/Theme.lua"):read("*a")
    -- 1.10.3 (ruling 009): the palette changed by the chair's choice, so
    -- the literal 0.431 is gone. The intent is unchanged and is now
    -- measured: top players' colour has real chroma (it is the blue).
    local Tt = dofile("wowstub.lua").mustLoad({ "Theme.lua" }).T
    local rf = Tt.reference
    check("the field carries real chroma",
        math.max(rf[1], rf[2], rf[3]) - math.min(rf[1], rf[2], rf[3]) > 0.3
            and rf[3] > rf[1], true)
    check("and you are not aliased to body text",
        raw:find("T.mine      = { 0.957", 1, true), nil)
end

print("the progression strip states what it encodes")
-- The strip carries four encodings silently: bar height is pull length
-- against your best, green is a kill, violet a wipe, and the hairline
-- across the top is the best itself. A reader saw a row of coloured
-- bars and had to guess - the same failure as an axis-less timeline
-- one panel over.
--
-- UPDATED 2026-09-28 (harness_colours): outcome words now come from
-- T.Outcome, and a wipe is neutral grey rather than violet. The intent
-- is unchanged - the legend names both colours - checked through the
-- one helper every screen uses.
-- UPDATED task 10c (Deep dive took the look): the key reads "Taller: a
-- longer pull. Red dots: your deaths", and "Green: a kill" when one is
-- shown. A wipe is the quiet grey bar (T.look.barOff), as in Focus's
-- Recent pulls: the colour that means nothing is the one left unnamed.
check("height is explained", ov:find('"Taller: a longer pull. Red dots: your deaths"', 1, true) ~= nil,
    true)
check("and the two colours are named",
    ov:find('kills > 0 and T.hex(T.green, "Green: a kill")', 1, true) ~= nil
    and ov:find("t:SetColorTexture(T.green[1], T.green[2], T.green[3], 1)", 1, true) ~= nil, true)
check("wipe too", ov:find("t:SetColorTexture(T.look.barOff[1], T.look.barOff[2], T.look.barOff[3], 1)", 1, true) ~= nil
    and not ov:find("T.wipe[1], T.wipe[2]", 1, true), true)

print("one long pull does not flatten the progression strip")
-- Every bar was drawn against the LONGEST pull. A history containing a
-- 43:00 entry - a pull left running, not an attempt - put every real
-- 6:35 attempt at 15% height, so the strip was one spike and a row of
-- stubs and said nothing about progression at all.
check("the scale is a percentile, not the maximum",
    ov:find("math.ceil(#sorted * 0.9)", 1, true) ~= nil, true)
-- The outlier still draws, at full height, where it is obviously an
-- outlier rather than the ruler everything else is measured by.
check("and bars above it top out",
    ov:find("math.min(STRIP_H, (dur / scaleDur) * STRIP_H)", 1, true) ~= nil,
    true)
-- "best 43:00" called the longest pull the best one. On a progression
-- boss the longest attempt usually IS the furthest you got, but that
-- is not true of a pull nobody was fighting in, and the screen cannot
-- tell those apart. "longest" is the fact.
check("the stat is named for what it measures",
    ov:find("longest %s", 1, true) ~= nil, true)
check("and no longer interprets it",
    ov:find("best %s", 1, true), nil)

print(failed == 0 and "harness_areacard: all passed"
    or ("harness_areacard: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
