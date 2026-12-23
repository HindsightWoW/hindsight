-- harness_recent.lua
--
-- Deep dive cleanup (owner's in-game screenshots, Dec 22):
--
--   1. NS.RecentRec: never a total over every saved pull. Tonight's pulls
--      (no gap of 6 hours before the newest), else the last 20; the copy
--      says which, and NS.ScopedPulls says it in words. The saved record
--      is never changed.
--   2. T.NoWidow: a headline never leaves its last word alone on a line.
--   3. T.TipOwner: a tooltip anchored to what's hovered, back there on show.

local P = dofile("b_prelude.lua")
local NS, T, check = P.NS, P.T, P.check

print("1. tonight's pulls, or the last 20")
do
    local function rec(n, gapAt)
        local r = { key = "3492", difficultyName = "Mythic", pulls = {} }
        local ts = 100000
        for i = 1, n do
            if i == gapAt then ts = ts + 7 * 3600 end
            ts = ts + 300
            r.pulls[i] = { ts = ts, deaths = {}, duration = 200 }
        end
        return r
    end
    local r = rec(121, 101)
    local cut = NS.RecentRec(r)
    check("tonight: the pulls since the last 6-hour gap", cut.scope == "tonight" and #cut.pulls == 21
        and cut.pulls[1] == r.pulls[101] and cut.allPulls == 121, #cut.pulls)
    check("the saved record is not changed", #r.pulls == 121 and r.scope == nil)
    check("said in words: '21 Mythic pulls tonight'", NS.ScopedPulls(#cut.pulls, cut) == "21 Mythic pulls tonight",
        NS.ScopedPulls(#cut.pulls, cut))
    check("every pull tonight: the record as it is", NS.RecentRec(rec(12)) .scope == nil)
    -- no times saved: the last 20
    local old = rec(121)
    for _, p in ipairs(old.pulls) do p.ts = nil end
    local last = NS.RecentRec(old)
    check("no times: the last 20", last.scope == "last" and #last.pulls == 20 and last.pulls[20] == old.pulls[121])
    check("said in words: 'your last 20 Mythic pulls'", NS.ScopedPulls(20, last) == "your last 20 Mythic pulls",
        NS.ScopedPulls(20, last))
    local few = rec(15)
    for _, p in ipairs(few.pulls) do p.ts = nil end
    check("20 or fewer, no times: all of them, said as they are", NS.RecentRec(few) == few)
    check("cut once, never again", NS.RecentRec(cut) == cut)
end

print("2. a headline never leaves its last word alone")
do
    local fs = UIParent:CreateFontString()
    fs.GetStringWidth = function(self) return #(P.plain(self.__text or "")) * 10 end
    T.CanUseOwnFont = T.CanUseOwnFont or function() return true end
    -- 10 px a letter: "Mother's Wrath has killed you" is 29 letters
    local text = "Mother's Wrath has killed you again"
    local out = T.NoWidow(fs, text, 300, 16)
    check("its last word moved down with the one before it", out == "Mother's Wrath has killed\nyou again", out)
    check("a headline that fits is left as it is", T.NoWidow(fs, "Watch for Slam", 300, 16) == "Watch for Slam")
    check("two words on the last line: left as it is",
        T.NoWidow(fs, "Mother's Wrath has killed you at 1:37", 300, 16) == "Mother's Wrath has killed you at 1:37")
end

print("3. a tooltip sits beside what's hovered")
do
    local real = rawget(_G, "GameTooltip")
    local tt = { scripts = {} }
    function tt:SetOwner(o, a) self.owner, self.anchor = o, a end
    function tt:GetOwner() return self.owner end
    function tt:ClearAllPoints() self.point = nil end
    function tt:SetPoint(...) self.point = { ... } end
    function tt:HookScript(k, f) self.scripts[k] = f end
    rawset(_G, "GameTooltip", tt)
    local el = {}
    T.TipOwner(el, "ANCHOR_TOP")
    check("owned by the element, no default spot", tt.owner == el and tt.anchor == "ANCHOR_NONE")
    check("anchored to it: its bottom on the element's top", tt.point and tt.point[1] == "BOTTOM"
        and tt.point[2] == el and tt.point[3] == "TOP")
    -- another addon moves it to a corner; on show it comes back
    tt.point = { "BOTTOMRIGHT", "UIParent", "BOTTOMRIGHT", -20, 20 }
    if tt.scripts.OnShow then tt.scripts.OnShow(tt) end
    check("moved away, it comes back on show", tt.point and tt.point[2] == el)
    -- another element's tooltip is left alone
    tt.owner = {}
    tt.point = { "CENTER" }
    if tt.scripts.OnShow then tt.scripts.OnShow(tt) end
    check("someone else's tooltip is left where it is", tt.point[1] == "CENTER")
    rawset(_G, "GameTooltip", real)
end

P.done("harness_recent")
