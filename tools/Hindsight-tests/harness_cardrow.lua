-- harness_cardrow.lua
--
-- CARDS IN ONE ROW ARE ONE HEIGHT (owner, Dec 27 evening: "Cards in one
-- row are the same height (card 3 matches card 2)"). Quick Wins, for
-- every role, a raid pull and a key: cards 2 and 3 side by side, the same
-- height, the taller one's own (neither cut: each at least what its
-- content needs, by the same measure the card is sized with), level at the
-- top, and nothing on either runs out of its box.

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local C = dofile("summary_check.lua")
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
HindsightCharDB.view = "focus"

local n = 0
for _, scene in ipairs({ "healer", "dps", "tank", "healer key", "dps key", "tank key" }) do
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. scene); P.draw("EXECUTION"); print = P.realPrint
    local e = {}
    for _, x in ipairs(UI.coachLayout or {}) do if x.box and x.key then e[x.key] = x end end
    local b2, b3 = e.block2, e.block3
    if b2 and b3 then
        n = n + 1
        check(scene .. ": cards 2 and 3 one height", b2.h == b3.h, b2.h .. " / " .. b3.h)
        check(scene .. ":   level at the top", b2.y == b3.y, b2.y .. " / " .. b3.y)
        -- each card's content ends inside it: its lowest item above its bottom
        for _, k in ipairs({ "block2", "block3" }) do
            local box, low = e[k], nil
            for _, x in ipairs(UI.coachLayout) do
                if not x.box and x.key and x.key:find("^" .. k .. "%.") then
                    local bot = (x.y or 0) + (x.h or 0)
                    low = math.max(low or 0, bot)
                end
            end
            check(("%s:   %s's content inside it"):format(scene, k), low == nil or low <= box.y + box.h,
                tostring(low) .. " > " .. (box.y + box.h))
        end
        local bad = C.check(NS, UI.content.quickWins)
        check(scene .. ":   nothing overlaps or runs out of its box", #bad == 0, bad[1])
    end
end
check("checked cards 2 and 3 on every role's raid pull and key", n == 6, n)
print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo off"); print = P.realPrint
P.done("harness_cardrow")
