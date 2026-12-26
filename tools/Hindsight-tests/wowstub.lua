-- Minimal WoW environment so addon files can LOAD offline.
--
-- Unknown globals resolve to a permissive callable/indexable stub: the
-- goal is to get a file loaded so its pure logic can be exercised, not
-- to emulate WoW. Anything a test actually depends on is set
-- concretely by the harness, never left to the stub - a test that
-- passes because a stub returned a convenient nil is worse than no
-- test.
local M = {}

local function newStub()
    local s
    s = setmetatable({}, {
        __call = function() return nil end,
        __index = function() return newStub() end,
        __newindex = function() end,
    })
    return s
end

-- A frame needs to accept every method call and return itself, because
-- addon files chain setup calls at load time.
local function newFrame()
    local fr = {}
    setmetatable(fr, {
        __index = function() return function() return fr end end,
        __newindex = function(t, k, v) rawset(t, k, v) end,
    })
    return fr
end

local real = {}
setmetatable(_G, {
    __index = function(t, k)
        if real[k] ~= nil then return real[k] end
        local s = newStub()
        rawset(t, k, s)
        return s
    end,
})

function M.set(k, v) real[k] = v; rawset(_G, k, v) end

M.set("CreateFrame", function() return newFrame() end)
M.set("GetTime", function() return 1000 end)
M.set("time", os.time)
M.set("date", os.date)
M.set("UnitClass", function() return "Priest", "PRIEST" end)
M.set("UnitGUID", function() return "Player-1-00000001" end)
M.set("UnitName", function() return "Tester" end)
M.set("GetSpecialization", function() return 1 end)
M.set("GetSpecializationInfo", function() return 256, "Discipline" end)
M.set("IsPlayerSpell", function() return true end)
M.set("IsSpellKnown", function() return true end)
M.set("IsSpellKnownOrOverridesKnown", function() return false end)
M.set("GetLocale", function() return "enUS" end)
-- The game's own melee label, a string in every client (translated). The
-- permissive table this stub answers unknown globals with would make the
-- recorder's MELEE_LABEL a table (release 1: melee named by attacker).
M.set("MELEE", "Melee")
M.set("print", print)
M.set("format", string.format)
M.set("wipe", function(t) for k in pairs(t) do t[k] = nil end return t end)
M.set("hooksecurefunc", function() end)
M.set("securecall", function(f, ...) if type(f)=="function" then return f(...) end end)
M.set("issecurevariable", function() return false end)
M.set("InCombatLockdown", function() return false end)
M.set("GetAddOnMetadata", function() return "0.9.8" end)
M.set("geterrorhandler", function() return function() end end)

-- Saved-variable tables the files write to at load time.
M.set("HindsightDB", {})
M.set("HindsightCharDB", {})
M.set("MythicMirrorDB", { settings = { defensives = {}, defItems = { 5512 } } })
M.set("MythicMirrorCharDB", { encounters = {}, runs = {},
                              defensives = {}, defItems = { 5512 } })

-- THE LISTS FIRST (task 16). The hand-kept lists live in GameLists.lua,
-- which the game loads first (Hindsight.toc). A harness that loads addon
-- files by hand, without the toc, gets it first too: running any other
-- addon file into a namespace that has no NS.GameLists loads the lists
-- into that namespace before it. A harness that reads the toc loads it
-- itself, so nothing is loaded twice.
local realLoadfile = loadfile
rawset(_G, "loadfile", function(path, ...)
    local f, err = realLoadfile(path, ...)
    if not f or type(path) ~= "string" or not path:match("^Hindsight/[^/]+%.lua$")
        or path:match("/GameLists%.lua$") then
        return f, err
    end
    return function(name, NS, ...)
        if type(NS) == "table" and NS.GameLists == nil then
            -- a tree from before task 16 (the released 1.10.4, which
            -- specsim's records are made with) has no GameLists.lua: its
            -- files keep their own lists
            local g = realLoadfile("Hindsight/GameLists.lua")
            if g then g(name, NS) end
        end
        return f(name, NS, ...)
    end
end)

function M.load(file, NS)
    NS = NS or {}
    local f = assert(loadfile("Hindsight/" .. file))
    -- a per-class data file (task 9c) loads only for its own class: load
    -- each as its own class, so a test reading the toc sees all the data,
    -- as it did from the one full file. Set M.ONE_CLASS to load as the
    -- game does, for the stubbed player's class only.
    local tok = not M.ONE_CLASS and file:match("^SpecData_(%u+)%.lua$")
    local was = rawget(_G, "UnitClass")
    if tok then rawset(_G, "UnitClass", function() return "Class", tok, 0 end) end
    local ok, err = pcall(f, "Hindsight", NS)
    rawset(_G, "UnitClass", was)
    if not ok then error(err, 0) end
    return NS
end

-- Load a file and return NS, failing loudly with the real error.
function M.mustLoad(files, NS)
    NS = NS or {}
    for _, file in ipairs(files) do
        local ok, err = pcall(M.load, file, NS)
        if not ok then
            error(("could not load %s: %s"):format(file, tostring(err)), 2)
        end
    end
    return NS
end

return M
