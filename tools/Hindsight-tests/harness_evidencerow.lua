-- harness_evidencerow.lua
--
-- The row shape six places in UI.lua built by hand: icon on the left, a
-- title, a measurement right-aligned. Findings, build differences,
-- field splits and death patterns are all this row, and each site
-- reassembled it from IconTile, Dot, ClearAllPoints and a SetPoint at
-- x=28 that had to match the other five or the list came out ragged.
--
-- Tested against a fake row that records what was called. The component
-- is pure arrangement, so its contract is exactly which calls it makes
-- and with what - and that is checkable without a real frame.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-14s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

-- Theme.lua binds the token table to NS.T, not to the namespace
-- itself, so the design tokens and the addon's own functions cannot
-- collide.
local T = M.mustLoad({ "Theme.lua" }).T
assert(type(T.EvidenceRow) == "function", "EvidenceRow is missing")

local function fakeRow()
    local log = {}
    local function tex()
        return {
            SetTexture = function(_, v) log.texture = v end,
            SetColorTexture = function(_, r, g, b, a)
                log.colour = { r, g, b, a }
            end,
            ClearAllPoints = function() end,
            SetPoint = function(_, p, x) log.dotX = x end,
            SetSize = function(_, w) log.dotSize = w end,
            Show = function() log.dotShown = true end,
            Hide = function() log.dotHidden = true end,
        }
    end
    local row = {
        tile = { icon = tex(), frame = tex(),
                 Show = function() log.tileShown = true end,
                 Hide = function() log.tileHidden = true end },
        left = {
            ClearAllPoints = function() end,
            SetPoint = function(_, p, x) log.textX = x end,
            SetWidth = function(_, w) log.width = w end,
            SetText = function(_, t) log.title = t end,
        },
        right = { SetText = function(_, t) log.evidence = t end },
        -- T.Dot creates its texture on the row, so the fake has to be
        -- able to make one. Without this the dot path errors and only
        -- the icon path is ever tested - which is the path that was
        -- already correct.
        CreateTexture = function() log.created = true return tex() end,
        -- Script stubs, so the tooltip wiring is exercised rather than
        -- erroring. A row that cannot take a script would make every
        -- assertion below pass by never running the code.
        scripts = {},
        SetScript = function(s, k, fn) s.scripts[k] = fn end,
        GetScript = function(s, k) return s.scripts[k] end,
    }
    return row, log
end

print("an icon row shows the tile")
local row, log = fakeRow()
T.EvidenceRow(row, { icon = 12345, accent = { 1, 0, 0 },
                     title = "Ironfur", evidence = "8 of 9" })
check("tile shown", log.tileShown, true)
check("icon set", log.texture, 12345)
check("title", log.title, "Ironfur")
check("evidence", log.evidence, "8 of 9")

print("a row without an icon draws a dot in its place")
-- Not at x=2 with its text at 16, which is what one site used to do -
-- a list mixing the two came out ragged and the dot read as a
-- rendering fault rather than a deliberate marker.
row, log = fakeRow()
T.EvidenceRow(row, { accent = { 0, 1, 0 }, title = "No icon" })
check("tile hidden", log.tileHidden, true)
check("dot shown", log.dotShown, true)
check("dot centred where an icon would be", log.dotX, 13)  -- 1.10.4: icons 6px in

print("the text origin is the same either way")
-- This is the whole reason the component exists. Six sites each
-- setting 28 by hand is six chances for one of them to be 16.
row, log = fakeRow()
T.EvidenceRow(row, { icon = 1, title = "with icon" })
local withIcon = log.textX
row, log = fakeRow()
T.EvidenceRow(row, { title = "without icon" })
check("icon row", withIcon, 34)
check("dot row matches it", log.textX, 34)

print("width is applied only when asked for")
-- A title with no width keeps whatever the pooled row had, which is
-- what the findings list relies on.
row, log = fakeRow()
T.EvidenceRow(row, { icon = 1, title = "t", titleW = 400 })
check("width set", log.width, 400)
row, log = fakeRow()
T.EvidenceRow(row, { icon = 1, title = "t" })
check("width untouched", log.width, nil)

print("missing text clears rather than erroring")
row, log = fakeRow()
T.EvidenceRow(row, { icon = 1 })
check("title", log.title, "")
check("evidence", log.evidence, "")

print("a row carrying a spell id offers the game's tooltip")
-- EvidenceRow has stored row.spellID since it was written, under a
-- comment saying it is carried so the row can offer a tooltip, and
-- nothing read it. BUILD looked fine only because BUILD wires its own
-- OnEnter afterwards; EXECUTION showed icons with no name. This is the
-- same bug 1.1.2 fixed one layer down.
local tips = {}
_G.GameTooltip = {
    SetOwner = function() tips.owned = true end,
    SetSpellByID = function(_, id) tips.id = id end,
    Show = function() tips.shown = true end,
    Hide = function() tips.hidden = true end,
}

row, log = fakeRow()
T.EvidenceRow(row, { icon = 1, spellID = 589, spellLabel = "Shadow Word: Pain" })
check("the row keeps the id", row.spellID, 589)
check("an OnEnter was wired", type(row:GetScript("OnEnter")), "function")
row:GetScript("OnEnter")(row)
check("hovering asks for that spell", tips.id, 589)
check("and shows the tooltip", tips.shown, true)
row:GetScript("OnLeave")(row)
check("leaving hides it", tips.hidden, true)

print("a row with no spell id is left alone")
-- Wiring every row unconditionally would put an empty tooltip on rows
-- that are not about a spell, and would silently replace a caller's
-- own OnEnter.
local plain = fakeRow()
T.EvidenceRow(plain, { icon = 1 })
check("no script on a spell-less row", plain:GetScript("OnEnter"), nil)

print("an existing OnEnter survives")
-- Chained, not replaced. BUILD sets its own OnEnter for the row
-- highlight; if this clobbered it, the highlight would vanish and
-- nothing would say so.
local chained, chainLog = fakeRow()
chainLog.ran = false
chained:SetScript("OnEnter", function() chainLog.ran = true end)
T.EvidenceRow(chained, { icon = 1, spellID = 17 })
chained:GetScript("OnEnter")(chained)
check("the caller's handler still runs", chainLog.ran, true)
check("and the tooltip runs too", tips.id, 17)

print(failed == 0 and "harness_evidencerow: all passed"
    or ("harness_evidencerow: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
