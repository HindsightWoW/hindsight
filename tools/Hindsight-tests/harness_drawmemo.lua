-- harness_drawmemo.lua
--
-- PERF (owner, Dec 27): a page draw keeps NS.Encounters()'s list for the
-- rest of the draw (NS.drawMemo), because recounting every boss's profiles
-- at each SelectedEncounter was 70% of a page's time. Checked:
--   * within one draw the list is worked out once;
--   * after the draw nothing is kept: a change to the reference between
--     draws is seen by the next one;
--   * a draw that errors still drops it.

local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
if NS.Frame then NS.Frame:Show() end

print("one draw, one list")
local real = NS.BuildFacts
local calls = 0
NS.BuildFacts = function(...) calls = calls + 1; return real(...) end
P.draw("OVERVIEW")
check("a whole page draw works the list out once", calls == 1, calls)
NS.BuildFacts = real
check("and keeps nothing after it", NS.drawMemo == nil, tostring(NS.drawMemo))

print("a change between draws is seen")
local by = NS.Reference.__byEncounter
local id = "999901"
by[id] = { __name = "Made-up Boss", __kind = "raid", __zone = "Test", ["Evoker:Preservation"] = {} }
local seen = false
local realSel = NS.SelectedEncounter
NS.SelectedEncounter = function()
    for _, e in ipairs(NS.Encounters()) do if e.id == id then seen = true end end
    return realSel()
end
P.draw("OVERVIEW")
NS.SelectedEncounter = realSel
check("the next draw lists a boss added after the last one", seen)
by[id] = nil
local still = false
for _, e in ipairs(NS.Encounters()) do if e.id == id then still = true end end
check("and drops it once removed", not still)

print("an error in a draw drops it too")
local realFocus = NS.UI.focusDraws.OVERVIEW
HindsightCharDB.view = "focus"
NS.UI.focusDraws.OVERVIEW = function() NS.Encounters(); error("boom") end
local ok = pcall(NS.RefreshInner)
NS.UI.focusDraws.OVERVIEW = realFocus
check("the draw's error still reaches the caller", ok == false)
check("and nothing is kept after it", NS.drawMemo == nil, tostring(NS.drawMemo))

P.done("harness_drawmemo")
