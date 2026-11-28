-- x0_dump.lua <character SavedVariables/Hindsight.lua>
-- Prints the saved pulls x0_gaps.py needs, one record per line:
--   PULL <encounterID> <startedAt> <duration> <kind> <exact|approx> <specKey>
--        <gapRule> <difficultyID|nil> <kill: true|false|nil> <diedAt|nil>
--   DEAD <at> <len>
--   CAST <t> <spellID>
-- Read-only; never prints anything secret (the addon never saves one).
local path = arg and arg[1]
if not path then print("usage: lua x0_dump.lua Hindsight.lua"); os.exit(2) end
local chunk, err = loadfile(path)
if not chunk then print("ERR " .. tostring(err)); os.exit(2) end
local ok, e2 = pcall(chunk)
if not ok then print("ERR " .. tostring(e2)); os.exit(2) end
local db = rawget(_G, "HindsightCharDB")
if type(db) ~= "table" then print("ERR no HindsightCharDB in this file (use the CHARACTER SavedVariables)"); os.exit(3) end
local seen, list = {}, {}
local function add(p)
    -- Pulls saved before startedAt existed (1.9.x) carry savedAt and
    -- duration only; their start is estimated and flagged "approx".
    if type(p) ~= "table" then return end
    local st, approx = p.startedAt, false
    if not st and p.savedAt and p.duration then
        st, approx = math.floor(p.savedAt - p.duration), true
    end
    if st and not seen[st] then
        seen[st] = true
        list[#list + 1] = { p = p, st = st, approx = approx }
    end
end
for _, p in pairs(db.pulls or {}) do add(p) end
add(db.lastPull)
table.sort(list, function(a, b) return a.st < b.st end)
for _, e in ipairs(list) do
    local p = e.p
    local kill = (p.kill == true and "true") or (p.kill == false and "false") or "nil"
    print(string.format("PULL %s %d %.2f %s %s %s %d %s %s %s", tostring(p.encounterID or 0), e.st,
        tonumber(p.duration) or 0, tostring(p.kind or "boss"), e.approx and "approx" or "exact",
        (tostring(p.specKey or "?"):gsub(" ", "_")), tonumber(p.gapRule) or 0,
        tonumber(p.difficultyID) and tostring(math.floor(tonumber(p.difficultyID))) or "nil", kill,
        tonumber(p.diedAt) and string.format("%.3f", tonumber(p.diedAt)) or "nil"))
    for _, d in ipairs(p.dead or {}) do print(string.format("DEAD %.3f %.3f", d.at or 0, d.len or 0)) end
    for i, t in ipairs(p.castAt or {}) do print(string.format("CAST %.1f %s", t, tostring((p.castID or {})[i]))) end
end
