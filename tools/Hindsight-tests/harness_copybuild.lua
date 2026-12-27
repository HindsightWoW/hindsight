-- harness_copybuild.lua
--
-- TALENTS, "WANT TO TRY A TOP PLAYER'S BUILD?" (owner, Dec 27;
-- look/screens/deepdive/DDTalents2.html): the button is "Copy build",
-- amber like Casting's Copy note, as high as the code box and level with
-- it at its right; the help line ("Paste it into the talent window's
-- Import. An example to look at, not a recommendation.") goes under the
-- box. A click selects the code to copy.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local function demo(d) print = quiet; NS.DemoToggle(d); print = P.realPrint end
local HOW = "Paste it into the talent window's Import. An example to look at, not a recommendation."

for _, role in ipairs({ "healer", "dps", "tank" }) do
    print(role)
    demo(role)
    HindsightCharDB.view = "deep"
    local txt = P.draw("BUILD")
    local dd = UI.ddDrawn or {}
    local c = dd.copy
    check("a code to copy (fixture sanity)", dd.loadout ~= nil and c ~= nil)
    local btn
    for _, w in ipairs(S.widgets) do if w.hindsightCopy and w.__shown then btn = w end end
    check("\"Copy build\", amber, as Copy note", btn and btn.style == "amber" and P.plain(btn.txt.__text) == "Copy build"
        and btn.arrow and not btn.arrow.__shown, btn and P.plain(btn.txt.__text))
    check("  its label its own, anchored", btn and btn.txt.__parent == btn and rawget(btn.txt, "__anch")
        and rawget(btn.txt, "__anch").CENTER)
    check("  as high as the code box", c and c.h == c.boxH and btn and btn.__h == c.boxH, btn and btn.__h)
    check("  level with it", c and c.y == c.boxY and btn and btn.__y == c.boxY, btn and btn.__y)
    check("  at its right, 12 px after it, at the page's edge", c and c.boxX + c.boxW + 12 == c.x
        and c.x + c.w == UI.CONTENT_W - UI.INSET)
    check("the help line under the box", c and c.how == HOW and c.howY <= c.boxY - c.boxH and txt:find(HOW, 1, true) ~= nil)
    local s2 = (dd.sections or {})[2] or {}
    check("the answer no longer says it", s2.answer and not s2.answer:find("Paste it", 1, true)
        and s2.answer:find("^One top .*player's talents%.$") ~= nil, s2.answer)
    -- a click selects the code
    local box = btn and btn.box
    local focused, lit = false, false
    if box and box.eb then
        local f0, h0 = box.eb.SetFocus, box.eb.HighlightText
        box.eb.SetFocus = function() focused = true end
        box.eb.HighlightText = function() lit = true end
        pcall(btn.scripts.OnClick, btn)
        box.eb.SetFocus, box.eb.HighlightText = f0, h0
    end
    check("a click selects the code", focused and lit)
    demo("off")
end
HindsightCharDB.view = "focus"
P.done("harness_copybuild")
