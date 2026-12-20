-- harness_foldwidget.lua
--
-- RULING 009 (1.10.3), B4: ONE FOLD.
--
-- T.Fold is the only fold: a title with its count, a line naming what it
-- holds, and a Show or Hide button. Its state persists per character
-- (HindsightCharDB.folds), it works on an empty database, and it leaves
-- nothing painted after a tab switch. (harness_folds keeps the four
-- 1.10.2 folds and gains the tabs' new ones; this file is the component.)

local P = dofile("b_prelude.lua")
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain

print("the component exists")
check("T.Fold", type(T.Fold) == "function")
check("T.FoldOpen", type(T.FoldOpen) == "function")
if type(T.Fold) ~= "function" then P.done("harness_foldwidget") end

local refreshed = 0
NS.Refresh = function() refreshed = refreshed + 1 end
local host = CreateFrame("Frame")
local function take(def)
    T.HideShared(host)
    return T.Fold(host, { x = 0, y = -10, w = 400, key = "exec.inside", title = "Inside their range",
        count = 3, detail = "Fire Breath, Verdant Embrace, Living Flame", default = def })
end
HindsightCharDB.folds = nil
local fold, open, h = take()
print("closed by default, and it names what it hides")
check("tagged as the shared fold", fold and fold.hsTag == "fold")
check("closed by default", open == false and T.FoldOpen("exec.inside") == false)
check("the title carries the count", plain(fold.title.__text) == "Inside their range \194\183 3", fold.title.__text)
check("the line names what it holds", plain(fold.detail.__text) == "Fire Breath, Verdant Embrace, Living Flame")
check("the control is a Button that says Show", fold.button.__kind == "Button"
    and plain(fold.button.txt.__text) == "Show", fold.button.txt.__text)
-- UPDATED task 10c: T.LinkButton is quiet now, as the header's buttons:
-- bright text on a grey rounded button, never amber (the coach's action)
check("the control is bright text on a grey rounded button", P.hasCode(fold.button.txt.__text, T.text)
    and not P.hasCode(fold.button.txt.__text, T.action) and fold.button.round
    and fold.button.round.fillColour == T.look.tileGrey)
check("it returns its height", type(h) == "number" and h > 0 and fold.__h == h, h)
check("it records its key and count", fold.key == "exec.inside" and fold.count == 3 and fold.open == false)

print("a click opens it and it stays open")
fold.button.scripts.OnClick(fold.button)
check("a click stores the choice for this character", HindsightCharDB.folds
    and HindsightCharDB.folds["exec.inside"] == true)
check("and asks for a redraw", refreshed == 1, refreshed)
fold, open = take()
check("open after the redraw, and the control says Hide", open == true
    and plain(fold.button.txt.__text) == "Hide", fold.button.txt.__text)
HindsightDB, HindsightCharDB = P.deep(HindsightDB), P.deep(HindsightCharDB)
fold, open = take()
check("open survives a SavedVariables round-trip", open == true)
fold.button.scripts.OnClick(fold.button)
fold, open = take()
check("a second click closes it", open == false and HindsightCharDB.folds["exec.inside"] == false)

print("a fold that starts open")
HindsightCharDB.folds = nil
fold, open = take(true)
check("open when the caller says so", open == true and plain(fold.button.txt.__text) == "Hide")
fold.button.scripts.OnClick(fold.button)
fold, open = take(true)
check("closing it is remembered against the default", open == false)
HindsightDB, HindsightCharDB = P.deep(HindsightDB), P.deep(HindsightCharDB)
fold, open = take(true)
check("and survives a round-trip", open == false)

print("an empty database")
HindsightCharDB.folds = nil
local cdb = P.asNil("HindsightCharDB")
local ok, f2, o2 = pcall(take)
check("drawing works with no saved variables", ok and o2 == false, f2)
if ok then
    local ok2 = pcall(f2.button.scripts.OnClick, f2.button)
    check("a click works with no saved variables", ok2 and rawget(_G, "HindsightCharDB")
        and HindsightCharDB.folds and HindsightCharDB.folds["exec.inside"] == true)
end
P.restore("HindsightCharDB", cdb); HindsightCharDB.folds = nil

print("no count, and two folds")
T.HideShared(host)
local a = T.Fold(host, { x = 0, y = -10, w = 400, key = "surv.hits", title = "What hit you most, last pull",
    detail = "Dreadful Presence 14.7M" })
local b = T.Fold(host, { x = 0, y = -60, w = 400, key = "surv.pulls", title = "Pull by pull", count = 100,
    detail = "Each pull's length, deaths and what killed you" })
check("a fold without a count shows only its title", plain(a.title.__text) == "What hit you most, last pull")
check("two folds are two widgets with their own keys", a ~= b and a.key == "surv.hits" and b.key == "surv.pulls")
b.button.scripts.OnClick(b.button)
check("one fold's click leaves the other alone", HindsightCharDB.folds["surv.pulls"] == true
    and HindsightCharDB.folds["surv.hits"] == nil)
HindsightCharDB.folds = nil

print("nothing left painted")
T.HideShared(host)
check("hidden by the shared reset", not a.__shown and not b.__shown)
local content = NS.UI and NS.UI.content
local cf = T.Fold(content, { x = 0, y = -10, w = 400, key = "t", title = "T", detail = "d" })
NS.activeTab = "SETTINGS"
pcall(NS.RefreshInner)
check("gone after a tab switch", cf and not cf.__shown)
P.done("harness_foldwidget")
