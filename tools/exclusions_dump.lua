-- exclusions_dump.lua <SpecData.lua>
-- For offline_experiments.py: per encounter and spec, the ids the
-- client leaves out of its next-press rows - the profile's derived casts
-- (procs logged as their own id) and the build's co-fire links (echo,
-- triggered) - one line each. Fight-determined ("contextual") ids are
-- pressable and stay in, as they do in the client's rows:
--   EXCL <encounterID> <Class:Spec> <id> <why>
local path = arg and arg[1]
if not path then print("usage: lua exclusions_dump.lua SpecData.lua"); os.exit(2) end
local NS = {}
local chunk, err = loadfile(path)
if not chunk then print("ERR " .. tostring(err)); os.exit(2) end
chunk("Hindsight", NS)
local ref = NS.Reference or {}
for eid, set in pairs(ref.__byEncounter or {}) do
    for spec, p in pairs(set) do
        if type(spec) == "string" and spec:sub(1, 2) ~= "__" and type(p) == "table" then
            for id in pairs(p.derived or {}) do print("EXCL " .. eid .. " " .. spec:gsub(" ", "_") .. " " .. id .. " derived") end
            local cl = p.castLinks or {}
            for b in pairs(cl.echo or {}) do print("EXCL " .. eid .. " " .. spec:gsub(" ", "_") .. " " .. b .. " echo") end
            for _, t in ipairs(cl.triggered or {}) do print("EXCL " .. eid .. " " .. spec:gsub(" ", "_") .. " " .. t .. " triggered") end
        end
    end
end
