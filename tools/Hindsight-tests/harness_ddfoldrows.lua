-- harness_ddfoldrows.lua
--
-- AN OPEN FOLD HOLDS ITS ROWS (owner, Dec 27 evening): "Open folds: their
-- rows draw inside the fold's own card, which grows to hold them, not
-- loose below it." On every Deep dive page, for a healer, a damage dealer
-- and a tank, every fold open:
--   * each open fold with rows has a card taller than its head (T.FOLD_H)
--   * every line, row and control on the page, under its first card's
--     top (the demo's banner is above it), sits inside a card: a
--     section's panel or a fold's card, never in the space between two
--   * the fold's Show/Hide stays on its head
--   * closed again, each fold is its head alone, and its own fill is back
-- And a fold's open state is remembered (T.FoldOpen), so the tree fold
-- opens where it was left.

local P = dofile("b_prelude.lua")
local S, NS, T, check = P.S, P.NS, P.T, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local content = UI.content
local TABS = { OVERVIEW = "Coach Summary", EXECUTION = "Casting", BUILD = "Talents", SURVIVAL = "Stay Alive" }
local ORDER = { "OVERVIEW", "EXECUTION", "BUILD", "SURVIVAL" }
local KEYS = { "dd.build.split", "dd.build.tree", "dd.exec.alsoBelow", "dd.exec.above", "dd.exec.inside",
    "dd.exec.own", "dd.exec.ownNone", "dd.exec.notcompared", "dd.exec.mitigation", "dd.exec.sequences",
    "dd.exec.opener", "dd.exec.burst", "dd.exec.volume", "dd.exec.selfheal", "dd.stay.lost", "surv.hityou" }
local function setFolds(open) for _, k in ipairs(KEYS) do T.SetFold(k, open) end end

-- the page's cards, as harness_ddspacing finds them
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
                    list[#list + 1] = { top = w.__y, bot = w.__y - w.__h }
                end
            end
        end
    end
    table.sort(list, function(a, b) return a.top > b.top end)
    local out = {}
    for _, c in ipairs(list) do
        local inside = false
        for _, o in ipairs(out) do if c.top <= o.top and c.bot >= o.bot then inside = true end end
        if not inside then out[#out + 1] = c end
    end
    return out
end
-- a line, row or control placed on the page by its top-left corner
local function placed(w)
    if not (w.__shown and w.__parent == content and type(w.__y) == "number") then return false end
    local a = rawget(w, "__anch")
    if not (a and a.TOPLEFT) then return false end
    if rawget(w, "hsTag") == "fold" then return false end
    if w.__kind == "Texture" then return false end
    if w.__kind == "FontString" and plain(w.__text) == "" then return false end
    return true
end
function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

HindsightCharDB.view = "deep"
local grown, foldsSeen = 0, 0
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. scene); print = P.realPrint
    print(scene .. ", every fold open")
    setFolds(true)
    for _, tab in ipairs(ORDER) do
        print = quiet; P.draw(tab); print = P.realPrint
        local cs = cards()
        for _, f in ipairs((UI.ddDrawn or {}).folds or {}) do
            local fr = f.fold
            if fr and f.open then
                foldsSeen = foldsSeen + 1
                if fr.__h > T.FOLD_H then grown = grown + 1 end
                local b = fr.button
                check(("%s: %s's Show/Hide on its head"):format(TABS[tab], f.key),
                    b and b.__y and b.__y > -T.FOLD_H and b.__y <= 0 and rawget(b, "__anch") and b.__anch.TOPRIGHT,
                    b and b.__y)
                check(("%s: %s's own fill is hidden, its card is the panel behind it"):format(TABS[tab], f.key),
                    fr.__h == T.FOLD_H or (fr.round and fr.round.shown == false), fr.__h)
            end
        end
        local loose = {}
        local top = UI.ddDrawn and UI.ddDrawn.top
        for _, w in ipairs(S.widgets) do
            if placed(w) and cs[1] and w.__y <= cs[1].top then
                local y = w.__y
                local ok = top and top.y == y
                for _, c in ipairs(cs) do if y <= c.top and y > c.bot then ok = true end end
                if not ok then
                    loose[#loose + 1] = (w.__kind == "FontString" and plain(w.__text):sub(1, 40) or w.__kind) .. " at " .. y
                end
            end
        end
        check(("%s: every line and row inside a card (%d cards)"):format(TABS[tab], #cs), #loose == 0,
            #loose .. ": " .. table.concat(loose, "; ", 1, math.min(4, #loose)))
    end
    setFolds(false)
    for _, tab in ipairs(ORDER) do
        print = quiet; P.draw(tab); print = P.realPrint
        for _, f in ipairs((UI.ddDrawn or {}).folds or {}) do
            if f.fold then
                check(("%s: %s closed: its head alone, its own fill back"):format(TABS[tab], f.key),
                    f.fold.__h == T.FOLD_H and f.fold.round and f.fold.round.shown ~= false, f.fold.__h)
            end
        end
    end
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo off"); print = P.realPrint
end
check(("open folds with rows grow to hold them (%d of %d grew)"):format(grown, foldsSeen), grown >= 10 and grown == foldsSeen,
    grown .. " of " .. foldsSeen)

print("the tree fold remembers")
print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo healer"); print = P.realPrint
T.SetFold("dd.build.tree", nil)
print = quiet; P.draw("BUILD"); print = P.realPrint
check("closed by default", UI.ddDrawn.treeOpen == false)
T.SetFold("dd.build.tree", true)
print = quiet; P.draw("OVERVIEW"); P.draw("BUILD"); print = P.realPrint
check("opened, it stays open on the next draw", UI.ddDrawn.treeOpen == true)
local tf
for _, f in ipairs(UI.ddDrawn.folds) do if f.key == "dd.build.tree" then tf = f end end
-- the demo's tree isn't the game's, so the fold says so in a line
check("  and its card holds what it shows", tf and tf.fold and tf.fold.__h > T.FOLD_H, tf and tf.fold and tf.fold.__h)
T.SetFold("dd.build.tree", false)
print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo off"); print = P.realPrint
HindsightCharDB.view = "focus"
P.done("harness_ddfoldrows")
