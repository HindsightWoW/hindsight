-- b_prelude.lua - shared by Builder B's 1.10.3 harnesses.
-- The widget stub, the addon loaded and logged in, a check(), and a
-- FontString that MEASURES its wrapped text (the stock stub answers 12
-- for any text, so a two-line sentence could never be seen; T5 moves
-- this into sweepstub.lua, and this override then agrees with it).
dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local P = { S = S, NS = NS, T = NS.T, failed = 0, realPrint = print }
function P.check(name, cond, got)
    if cond then P.realPrint("  ok    " .. name)
    else
        P.failed = P.failed + 1
        P.realPrint(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
function P.plain(t)
    return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
for _, e in ipairs(S.loadErr) do print("  load error: " .. e) end
print = function() end
NS.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
print = P.realPrint

-- measured text: about 0.55 em a glyph, 1.3 em a line
local function measure(fs)
    local txt = P.plain(fs.__text)
    if txt == "" then return 0 end
    local size = rawget(fs, "__size") or 12
    local w = (fs.__w and fs.__w > 0) and fs.__w or 1e9
    local per = math.max(1, math.floor(w / (size * 0.55)))
    local lines = 0
    for seg in (txt .. "\n"):gmatch("(.-)\n") do
        lines = lines + math.max(1, math.ceil(#seg / per))
    end
    return lines * size * 1.3
end
local realLabel = NS.T.Label
NS.T.Label = function(...)
    local fs = realLabel(...)
    rawset(fs, "GetStringHeight", measure)
    rawset(fs, "SetTextColor", function(self, r, g, b, a) rawset(self, "__tc", { r, g, b, a }) end)
    return fs
end
for _, w in ipairs(S.widgets) do
    if w.__kind == "FontString" then
        rawset(w, "GetStringHeight", measure)
        rawset(w, "SetTextColor", function(self, r, g, b, a) rawset(self, "__tc", { r, g, b, a }) end)
    end
end
function P.same(a, b)
    return type(a) == "table" and type(b) == "table"
        and type(a[1]) == "number" and type(b[1]) == "number"
        and math.abs(a[1] - b[1]) < 0.002 and math.abs(a[2] - b[2]) < 0.002
        and math.abs(a[3] - b[3]) < 0.002
end
-- the colour codes inside a string, as {r,g,b} 0..1
function P.codes(s)
    local out = {}
    for r, g, b in tostring(s or ""):gmatch("|cff(%x%x)(%x%x)(%x%x)") do
        out[#out + 1] = { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255 }
    end
    return out
end
function P.hasCode(s, c)
    for _, k in ipairs(P.codes(s)) do
        if math.abs(k[1] - c[1]) < 0.006 and math.abs(k[2] - c[2]) < 0.006
           and math.abs(k[3] - c[3]) < 0.006 then return true end
    end
    return false
end
-- every shown FontString's text, plain
function P.screen()
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then t[#t + 1] = P.plain(w.__text) end
    end
    return table.concat(t, "\n")
end
function P.draw(tab)
    for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
    if NS.InvalidateDiff then NS.InvalidateDiff("test") end
    NS.activeTab = tab
    local ok, err = pcall(NS.RefreshInner)
    if not ok then P.realPrint("  draw error: " .. tostring(err)) end
    return P.screen(), ok
end
function P.deep(v)
    if type(v) ~= "table" then return v end
    local o = {}
    for k, x in pairs(v) do o[k] = P.deep(x) end
    return o
end
-- a saved variable that is genuinely nil (the stub answers any unknown
-- global with a permissive table)
local G = getmetatable(_G)
local missing = {}
local oldIndex = G.__index
G.__index = function(t, k) if missing[k] then return nil end return oldIndex(t, k) end
function P.asNil(name)
    local was = rawget(_G, name)
    S.M.set(name, nil); rawset(_G, name, nil); missing[name] = true
    return was
end
function P.restore(name, v) missing[name] = nil; S.M.set(name, v) end
function P.done(name)
    P.realPrint(P.failed == 0 and (name .. ": PASS") or (name .. ": " .. P.failed .. " FAIL"))
    if P.failed > 0 then os.exit(1) end
end
return P
