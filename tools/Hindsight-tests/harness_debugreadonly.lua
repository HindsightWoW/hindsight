-- harness_debugreadonly.lua
--
-- /hind debug ONLY PRINTS (owner, Dec 27). It changes no saved setting:
-- HindsightDB and HindsightCharDB read the same, key for key, before and
-- after it, run twice, from a fresh login and in each demo scene. The auto
-- open/hide switch is its own command, /hind auto (and Settings), and the
-- probe's is /hind prepprobe; neither is touched by /hind debug.

local P = dofile("b_prelude.lua")
local check = P.check
local quiet = function() end

-- a saved table as one string, keys sorted, so two reads compare whole
local function dump(v, seen)
    seen = seen or {}
    local t = type(v)
    if t == "table" then
        if seen[v] then return "<cycle>" end
        seen[v] = true
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b)
            local ta, tb = type(a), type(b)
            if ta ~= tb then return ta < tb end
            if ta == "number" or ta == "string" then return a < b end
            return tostring(a) < tostring(b)
        end)
        local out = {}
        for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. "=" .. dump(v[k], seen) end
        seen[v] = nil
        return "{" .. table.concat(out, ",") .. "}"
    elseif t == "function" or t == "userdata" or t == "thread" then
        return t
    end
    return t .. ":" .. tostring(v)
end
-- the first key that differs, for the failure line
local function firstDiff(a, b, path)
    if type(a) ~= "table" or type(b) ~= "table" then
        return (dump(a) ~= dump(b)) and path or nil
    end
    for k, v in pairs(a) do
        local d = firstDiff(v, b[k], path .. "." .. tostring(k))
        if d then return d end
    end
    for k in pairs(b) do
        if a[k] == nil then return path .. "." .. tostring(k) end
    end
    return nil
end
local function copy(v, seen)
    if type(v) ~= "table" then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local c = {}
    seen[v] = c
    for k, x in pairs(v) do c[k] = copy(x, seen) end
    return c
end

local function debugTwice(label)
    local db0, char0 = copy(HindsightDB), copy(HindsightCharDB)
    local before = dump(HindsightDB) .. "|" .. dump(HindsightCharDB)
    for _ = 1, 2 do
        print = quiet; pcall(SlashCmdList.HINDSIGHT, "debug"); print = P.realPrint
    end
    local after = dump(HindsightDB) .. "|" .. dump(HindsightCharDB)
    check(label .. ": /hind debug, twice, changes no saved setting", before == after,
        firstDiff(db0, HindsightDB, "HindsightDB") or firstDiff(char0, HindsightCharDB, "HindsightCharDB"))
end

print("after a fresh login")
check("auto open/hide starts off (noAuto ships true)", HindsightDB.noAuto == true, tostring(HindsightDB.noAuto))
debugTwice("fresh")
check("  auto open/hide still off", HindsightDB.noAuto == true, tostring(HindsightDB.noAuto))
check("  the probe still off", HindsightDB.probe == nil and HindsightDB.probeLog == nil)

print("with auto open/hide on, through its own command")
print = quiet; pcall(SlashCmdList.HINDSIGHT, "auto"); print = P.realPrint
check("/hind auto turns it on", not HindsightDB.noAuto, tostring(HindsightDB.noAuto))
debugTwice("auto on")
check("  still on", not HindsightDB.noAuto, tostring(HindsightDB.noAuto))
print = quiet; pcall(SlashCmdList.HINDSIGHT, "auto"); print = P.realPrint

for _, scene in ipairs({ "healer", "dps", "tank" }) do
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo " .. scene); print = P.realPrint
    print("demo " .. scene)
    debugTwice(scene)
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo off"); print = P.realPrint
end

P.done("harness_debugreadonly")
