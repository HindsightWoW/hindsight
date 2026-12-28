-- harness_ddhead.lua
--
-- A DEEP DIVE SECTION'S HEAD (owner, Dec 27 evening): "Section number
-- circle vertically centred on the title. The chip and "?" sit a fixed
-- 12 px after the title, measured from the drawn title width." On every
-- Deep dive page, for a healer, a damage dealer and a tank:
--   * the title's line, the chip and the "?" are each centred on the
--     number circle's centre (within half a pixel: whole-pixel points)
--   * the chip starts 12 px after the title as drawn (its measured width),
--     and the "?" 12 px after the chip, or after the title with no chip
--   * the title box is as wide as its drawn text, so it is never cut

local P = dofile("b_prelude.lua")
local NS, check = P.NS, P.check
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local TABS = { OVERVIEW = "Coach Summary", EXECUTION = "Casting", BUILD = "Talents", SURVIVAL = "Stay Alive" }
local ORDER = { "OVERVIEW", "EXECUTION", "BUILD", "SURVIVAL" }
local GAP = 12

local function centre(top, h) return top - h / 2 end
HindsightCharDB.view = "deep"
local heads, withChip, withHelp = 0, 0, 0
for _, scene in ipairs({ "healer", "dps", "tank" }) do
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. scene); print = P.realPrint
    print(scene)
    for _, tab in ipairs(ORDER) do
        print = quiet; P.draw(tab); print = P.realPrint
        for _, sec in ipairs((UI.ddDrawn or {}).sections or {}) do
            heads = heads + 1
            local d, q = sec.disc, sec.title
            local name = ("%s, section %d"):format(TABS[tab], sec.n)
            local dc = d and centre(d.__y, d.__h)
            local qc = q and centre(q.__y, q:GetStringHeight())
            check(name .. ": the title is centred on its number", dc and qc and math.abs(dc - qc) <= 0.5,
                dc and qc and ("circle " .. dc .. ", title " .. qc))
            local drawn = q and q:GetStringWidth()
            check(name .. ": the title box holds the drawn title", q and drawn and q.__w >= drawn and sec.titleW >= drawn,
                q and (tostring(q.__w) .. " for " .. tostring(drawn)))
            local after = sec.titleX + sec.titleW
            if sec.chipFrame then
                withChip = withChip + 1
                local c = sec.chipFrame
                check(name .. ": the chip is centred on it too", math.abs(centre(c.__y, c.__h) - dc) <= 0.5,
                    centre(c.__y, c.__h) .. " vs " .. dc)
                check(name .. ": the chip starts 12 px after the drawn title", sec.chipX - after == GAP, sec.chipX - after)
                after = sec.chipX + sec.chipW
            end
            if sec.helpFrame then
                withHelp = withHelp + 1
                local h = sec.helpFrame
                check(name .. ": the \"?\" is centred on it too", math.abs(centre(h.__y, h.__h) - dc) <= 0.5,
                    centre(h.__y, h.__h) .. " vs " .. dc)
                check(name .. ": the \"?\" starts 12 px after " .. (sec.chipFrame and "the chip" or "the title"),
                    sec.helpX - after == GAP, sec.helpX - after)
            end
        end
    end
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo off"); print = P.realPrint
end
HindsightCharDB.view = "focus"
check(("checked %d heads, %d with a chip, %d with a \"?\""):format(heads, withChip, withHelp),
    heads >= 20 and withChip >= 6 and withHelp >= 20)
P.done("harness_ddhead")
