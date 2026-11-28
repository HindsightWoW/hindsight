-- harness_font.lua
--
-- The typeface layer must never cost a label.
--
-- Every FontString in this addon goes through T.Label, so a font path
-- that does not resolve has to degrade to the game font in silence. The
-- failure mode being guarded against is not ugliness - it is a nil
-- fontstring taking out the whole panel on a client where the media
-- folder was not copied, which is every client until someone ships one.
--
-- SetFont is the trap: it returns FALSE for a missing file rather than
-- raising, so pcall succeeding proves nothing. The only reliable check
-- is to read the font back and compare.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-50s got %-14s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local T = M.mustLoad({ "Theme.lua" }).T
local f = CreateFrame("Frame")

print("the contract is declared, not implied")
check("a font path set exists", type(T.fontFiles), "table")
-- Each weight is a LIST of candidates, because the names depend on how
-- the font was obtained: renamed by hand, extracted from a Google
-- Fonts zip, or left as the variable file.
check("regular is a candidate list", type(T.fontFiles.regular), "table")
check("medium is a candidate list", type(T.fontFiles.medium), "table")
check("semibold is a candidate list", type(T.fontFiles.semibold), "table")
check("the renamed file is tried first",
      T.fontFiles.regular[1]:find("Hindsight-Regular", 1, true) ~= nil, true)
-- The variable font renders at one instance whatever weight is asked
-- for, so it must never outrank a real static file.
check("the variable font is last",
      T.fontFiles.semibold[#T.fontFiles.semibold]
        :find("VariableFont", 1, true) ~= nil, true)
check("the zip's own name is covered",
      T.fontFiles.regular[2]:find("Inter_18pt-Regular", 1, true) ~= nil, true)
check("all candidates live in the addon folder", (function()
    for _, list in pairs(T.fontFiles) do
        for _, f in ipairs(list) do
            if not f:find("AddOns", 1, true) then return false end
        end
    end
    return true
end)(), true)

print("with no file present, everything still draws")
check("a label is returned", T.Label(f, 12, T.text) ~= nil, true)
check("so is a sized one", T.Label(f, 18, T.text, nil, "semibold") ~= nil, true)
check("and one asking for a weight that has no file",
      T.Label(f, 11, T.muted, nil, "medium") ~= nil, true)
check("customFont reports honestly", T.customFont, false)
check("CustomFont() offers nothing", T.CustomFont("regular"), nil)

print("the number font is not overridden")
-- T.Number exists so digits line up in columns. A proportional custom
-- face would undo that, so an explicit font argument always wins.
check("T.Number still builds", T.Number(f, 12, T.text) ~= nil, true)

print(failed == 0 and "harness_font: all passed"
    or ("harness_font: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
