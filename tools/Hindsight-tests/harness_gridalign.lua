-- harness_gridalign.lua
--
-- Everything that spans a table spans the SAME width.
--
-- Full-width panels draw their right border at CONTENT_W. Four
-- different things were independently deciding where a table ends:
--
--   Cells        stopped at CONTENT_W        -> text on the border
--   RowDivider   started 4px in, ran to CONTENT_W
--   HeaderStripe ran to CONTENT_W
--   TakeRow      sized the row to CONTENT_W  -> r.right on the border
--
-- So a heading stripe, the rule under it and the rows below it all
-- ended at different pixels, and right-hand labels sat on the panel
-- edge. Sixteen RowDivider calls passing the same inset made the code
-- look uniform while the drawing was not - which is what "the dividers
-- on every panel feel different" was describing.
--
-- Source-checked, because the fault is arithmetic and reproducing the
-- layout here would just be a second copy of it to disagree with.

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-50s got %-6s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local raw = io.open("Hindsight/UI.lua"):read("*a")
local lines = {}
for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
    local cut = line:find("%-%-")
    lines[#lines + 1] = cut and line:sub(1, cut - 1) or line
end
local code = table.concat(lines, "\n")

print("one inset, named once")
check("TABLE_INSET is declared", code:find("TABLE_INSET = 14", 1, true) ~= nil,
    true)

print("and every span reads it")
-- Each of these was its own decision before. If a fifth thing starts
-- spanning a table it has to join them, and this is where that shows.
-- UPDATED task 10c: every span reads one rule, RightInset(col): the full
-- width, and now a column flush with the right edge too (checked below)
check("cells", code:find("local W = ColW(col) - RightInset(col)",
    1, true) ~= nil, true)
check("row frames",
    code:find("r:SetWidth(ColW(col) - RightInset(col))",
    1, true) ~= nil, true)
check("dividers",
    code:find("local right = RightInset(col)", 1, true)
    ~= nil, true)
-- UPDATED task 10c (Deep dive took the look): no heading band at all, so
-- there is no stripe to span the table; the call stays and draws nothing
check("header stripes",
    code:find("local function HeaderStripe() end", 1, true) ~= nil
    and not code:find("content.hstripes[", 1, true), true)

print("column rules are placed against the same width as the cells")
-- ColDividers walked the fracs using the RAW column width while Cells
-- uses it minus TABLE_INSET, so every vertical rule was positioned
-- against a table 14px wider than the one drawn. On the cast table
-- that put the rules at -2, 0 and +2 from their own column edges: the
-- grid looked hand-drawn rather than wrong by a clear amount, which is
-- the worse failure because nothing looks deliberate.
check("fracs are walked on the inset width",
    code:find("local W, x = ColW(col) - RightInset(col), 0",
    1, true) ~= nil, true)
check("and not on the raw width",
    code:find("local W, x = ColW(col), 0", 1, true), nil)

print("horizontal and vertical rules are the same weight")
-- Horizontals drew at 0.55 and verticals at 0.45, so a grid's uprights
-- were visibly fainter than its crossbars and the table read as two
-- overlaid drawings rather than one.
do
    local n = 0
    for _ in code:gmatch("T%.Fill%(content, T%.border, 0%.55") do n = n + 1 end
    -- UPDATED task 10c: the column rules are gone (ColDivider draws
    -- nothing), so one rule kind is left, the row's hairline, at 0.55
    check("both rule kinds use one alpha", n == 1 and code:find("local function ColDivider() end", 1, true) ~= nil
        and not code:find("content.cdivs[", 1, true), true)
    check("no rule is drawn fainter",
        code:find("T.Fill(content, T.border, 0.45", 1, true), nil)
end

print("dividers begin where the text begins")
-- A rule that starts 4px inside the first column is a different line
-- from one that starts with it, and at sixteen per screen the eye
-- reads the difference as sloppiness rather than as intent.
check("no lead-in on the left",
    code:find('d:SetPoint("TOPLEFT", ColX(col), y)', 1, true) ~= nil, true)
check("and the old offset is gone",
    code:find('d:SetPoint("TOPLEFT", ColX(col) + pad, y)', 1, true), nil)

print("column-scoped tables are left alone, unless flush with the right edge")
-- A column's panel border already sits outside its own width, so
-- subtracting there would open a gap rather than close one. UPDATED task
-- 10c: except a column flush with the content's right edge, whose panel
-- SectionPanel clamps to the content: its rows ran onto the border (Stay
-- Alive's defensives table). All four spans go through RightInset, and
-- RightInset is run here, from its own source, on each kind of column.
local n = 0
for _ in code:gmatch("ColW%(col%) %- RightInset%(col%)") do n = n + 1 end
for _ in code:gmatch("local right = RightInset%(col%)") do n = n + 1 end
check("all four spans are guarded", n >= 4, true)
check("and none keeps the old full-width-only guard",
    code:find("(col == nil) and TABLE_INSET or 0", 1, true), nil)
do
    local src = code:match("(local function RightInset%(col%).-\nend)")
    check("RightInset is in UI.lua", src ~= nil, true)
    if src then
        -- UI.lua's own ColX and ColW, and its own sizes
        local cx = code:match("(local function ColX%(col%).-\n)")
        local cw = code:match("(local function ColW%(col%).-\nend)")
        local env = setmetatable({ CONTENT_W = 1174, INSET = 14, TABLE_INSET = 14 }, { __index = _G })
        local chunk = load(cx .. "\n" .. cw .. "\n" .. src .. "\nreturn RightInset", "RightInset", "t", env)
        local RI = chunk and chunk()
        check("RightInset loads", type(RI) == "function", true)
        if RI then
            check("full width: 14 px short", RI(nil), 14)
            check("the left column: its panel leaves room", RI({ x = 0, w = 563 }), 0)
            check("a column flush with the right edge: 14 px short", RI({ x = 611, w = 563 }), 14)
            check("a column that already stops 14 px short: left alone", RI({ x = 760, w = 400 }), 0)
        end
    end
end

print("the timeline ranks what killed you above what was announced")
-- harness_mechrows drives a REIMPLEMENTATION of the grouping, so it
-- cannot see a change to the real file - a mutation removing this sort
-- from UI_Timeline left it passing. Source-checked here instead.
do
    local raw2 = io.open("Hindsight/UI_Timeline.lua"):read("*a")
    local l2 = {}
    for line in (raw2 .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        l2[#l2 + 1] = cut and line:sub(1, cut - 1) or line
    end
    local tl = table.concat(l2, "\n")
    check("deaths are read into the rows",
        tl:find("killer[nm] = true", 1, true) ~= nil, true)
    check("and sort ahead of announcements",
        tl:find("if killer[a] ~= killer[b] then", 1, true) ~= nil, true)
    check("a killing row is coloured as one",
        -- 1.10.3 (ruling 009, section 8): coral still marks the killer;
        -- the other boss abilities are secondary grey, because gold now
        -- means only "outside top players' range" and never draws on the
        -- Overview.
        tl:find("colour = killer[nm] and T.danger or T.text2", 1, true)
        ~= nil, true)
end

print("a wrapped row keeps clear of the rule beneath it")
-- FitRow padded by 4, split two above and two below, so a two-line row
-- left the next divider on the descenders of its own last line. On
-- SETTINGS - every row a title plus a wrapped explanation - that read
-- as text running over the rule, and it got worse the moment any
-- description grew.
check("the padding is ten", code:find("math.ceil(h) + 10", 1, true) ~= nil,
    true)
check("and not the old four", code:find("math.ceil(h) + 4", 1, true), nil)

print(failed == 0 and "harness_gridalign: all passed"
    or ("harness_gridalign: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
