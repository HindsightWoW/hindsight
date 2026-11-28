-- harness_typescale.lua
--
-- Every size named at a call site has to exist in the scale.
--
-- UI.lua asked for T.type.small for the hero-tree banner - the text
-- that appears on all four tabs. There is no `small` in the scale, so
-- the call passed nil, and T.Label's `size or T.type.body` fallback
-- quietly caught it. The banner rendered at body size for as long as
-- that line existed, which happened to look fine, so nothing ever
-- pointed at it.
--
-- That is the failure mode this whole file exists for: not a crash, not
-- a visible fault, just a name that means nothing resolving to a
-- default. If `body` is ever re-tuned for rows, every accidental
-- consumer of the fallback moves with it, and no one will connect the
-- two.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-52s got %-14s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local T = M.mustLoad({ "Theme.lua" }).T
assert(type(T.type) == "table", "the type scale is missing")

print("the scale itself")
for _, k in ipairs({ "metric", "metricSm", "title", "body",
                     "label", "micro", "tiny", "card" }) do
    check(k .. " is a number", type(T.type[k]), "number")
end

print("every T.type.<name> in the addon resolves")
-- Read the sources rather than the theme: a scale entry nobody uses is
-- harmless, a use with no entry is the bug.
local seen, missing = {}, {}
for _, file in ipairs({ "UI.lua", "Theme.lua", "Core.lua", "Settings.lua",
                        "Minimap.lua", "Rotation.lua", "Mitigation.lua",
                        "Demo.lua" }) do
    local fh = io.open("Hindsight/" .. file, "r")
    if fh then
        local src = fh:read("*a"); fh:close()
        -- Skip comment lines: this file's own explanation names
        -- T.type.small, and a guard that trips on its own documentation
        -- teaches people to delete the documentation.
        for line in src:gmatch("[^\n]+") do
            if not line:match("^%s*%-%-") then
                for name in line:gmatch("T%.type%.(%w+)") do
                    seen[name] = (seen[name] or 0) + 1
                    if T.type[name] == nil then missing[name] = file end
                end
            end
        end
    end
end
local n = 0
for _ in pairs(seen) do n = n + 1 end
check("found sizes in use", n > 0, true)
for name, file in pairs(missing) do
    check("T.type." .. name .. " exists (used in " .. file .. ")", false, true)
end
check("no size resolves to nil", next(missing) == nil, true)

print(failed == 0 and "harness_typescale: all passed"
    or ("harness_typescale: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
