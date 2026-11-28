-- x0_ranges.lua <SpecData.lua>
-- Prints top players' casting-gap range per boss and spec, for x0_gaps.py:
--   RANGE<TAB>encounterID<TAB>spec<TAB>p10<TAB>p50<TAB>p90<TAB>n
-- Read-only.
local path = arg and arg[1]
if not path then print("usage: lua x0_ranges.lua SpecData.lua"); os.exit(2) end
local chunk, err = loadfile(path)
if not chunk then print("ERR " .. tostring(err)); os.exit(2) end
local NS = {}
local ok, e2 = pcall(chunk, "Hindsight", NS)
if not ok then print("ERR " .. tostring(e2)); os.exit(2) end
local by = NS.Reference and NS.Reference.__byEncounter or {}
local keys = {}
for eid in pairs(by) do keys[#keys + 1] = eid end
table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
for _, eid in ipairs(keys) do
    local e = by[eid]
    local specs = {}
    for k, v in pairs(e) do
        if type(v) == "table" and type(k) == "string" and k:sub(1, 2) ~= "__" then specs[#specs + 1] = k end
    end
    table.sort(specs)
    for _, k in ipairs(specs) do
        local g = e[k].gapDist
        if type(g) == "table" and g[1] and g[3] then
            print(string.format("RANGE\t%s\t%s\t%.2f\t%.2f\t%.2f\t%d", tostring(eid), k,
                g[1], g[2] or 0, g[3], tonumber(g[4]) or 0))
        end
    end
end
