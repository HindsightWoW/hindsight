-- harness_ddspacing.lua
--
-- ONE SPACE BETWEEN DEEP DIVE CARDS (owner, Dec 27 evening): "One spacing
-- value between all cards and folds (16 px); nothing touches (Coach
-- Summary sections 1 and 2, the Talents fold and section 2, Stay Alive's
-- top line and section 1)". On every Deep dive page, for a healer, a
-- damage dealer and a tank, with every fold closed and then every fold
-- open (an open fold's card holds its rows): the page's cards (each
-- section's panel, each fold) top to bottom,
-- each 16 px under the one above; Stay Alive's top line 16 px above the
-- first card.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local content = UI.content
local GAP = 16
local TABS = { OVERVIEW = "Coach Summary", EXECUTION = "Casting", BUILD = "Talents", SURVIVAL = "Stay Alive" }
local ORDER = { "OVERVIEW", "EXECUTION", "BUILD", "SURVIVAL" }

-- the page's cards: a section panel's fill (a texture on the content, as
-- wide as the page) and each fold; a panel's fill and edge share one box
local function cards()
    local list, seen = {}, {}
    local wide = (UI.CONTENT_W or 1174) - 40
    for _, w in ipairs(S.widgets) do
        if w.__shown and w.__parent == content and type(w.__y) == "number" then
            local fold = rawget(w, "hsTag") == "fold"
            local panel = w.__kind == "Texture" and (w.__w or 0) >= wide and (w.__h or 0) >= 30
            if fold or panel then
                local k = w.__y .. ":" .. w.__h
                if not seen[k] then
                    seen[k] = true
                    list[#list + 1] = { top = w.__y, bot = w.__y - w.__h, fold = fold }
                end
            end
        end
    end
    table.sort(list, function(a, b) return a.top > b.top end)
    -- a card inside another (a fold's rows panel) isn't the page's
    local out = {}
    for _, c in ipairs(list) do
        local inside = false
        for _, o in ipairs(out) do if c.top <= o.top and c.bot >= o.bot then inside = true end end
        if not inside then out[#out + 1] = c end
    end
    return out
end

local function setFolds(open)
    for _, k in ipairs({ "dd.build.split", "dd.build.tree", "dd.exec.alsoBelow", "dd.exec.above", "dd.exec.inside",
            "dd.exec.own", "dd.exec.ownNone", "dd.exec.notcompared", "dd.exec.mitigation", "dd.exec.sequences",
            "dd.exec.opener", "dd.exec.burst", "dd.exec.volume", "dd.exec.selfheal", "dd.stay.lost", "surv.hityou" }) do
        T.SetFold(k, open)
    end
end

HindsightCharDB.view = "deep"
for _, state in ipairs({ "closed", "open" }) do
    setFolds(state == "open")
    for _, scene in ipairs({ "healer", "dps", "tank" }) do
        print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. scene); print = P.realPrint
        print(scene .. ", every fold " .. state)
        for _, tab in ipairs(ORDER) do
            print = quiet; P.draw(tab); print = P.realPrint
            local cs = cards()
            local bad, nFolds = {}, 0
            for i, c in ipairs(cs) do
                if c.fold then nFolds = nFolds + 1 end
                if i > 1 then
                    local gap = cs[i - 1].bot - c.top
                    if gap ~= GAP then bad[#bad + 1] = string.format("%d px between card %d and %d", gap, i - 1, i) end
                end
            end
            check(("%s: %d cards (%d folds), each %d px under the one above"):format(TABS[tab], #cs, nFolds, GAP),
                #cs >= 2 and #bad == 0, table.concat(bad, "; "))
            local top = UI.ddDrawn and UI.ddDrawn.top
            if top and cs[1] then
                check(("  %s: the top line %d px above the first card"):format(TABS[tab], GAP),
                    top.bottom - cs[1].top == GAP, top.bottom and (top.bottom - cs[1].top))
            end
        end
        print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo off"); print = P.realPrint
    end
end
setFolds(false)
HindsightCharDB.view = "focus"
P.done("harness_ddspacing")
