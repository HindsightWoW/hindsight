-- split_specdata.lua - the Lua half of split_specdata.py (release 1, task 9c)
--
-- The build writes one full data file (SpecData.lua, and SpecData_Heroic.lua
-- for Heroic), which the tools and checks keep reading. It is not shipped.
-- This splits it into what ships: SpecData_Shared.lua (everything every
-- class needs: the meta, each encounter's header, the build facts) and one
-- SpecData_<CLASS>.lua per class, which returns at its top unless
-- UnitClass("player") gives that class's token, so it works in every
-- language.
--
--   lua split_specdata.lua split   <full> <heroic or -> <out dir>
--   lua split_specdata.lua verify  <full> <heroic or -> <out dir>
--   lua split_specdata.lua measure <full> <heroic or -> <out dir>
--
-- split    writes the files
-- verify   proves the split files add up exactly to the full files (every
--          value, compared as Lua values), and that each class loads only
--          its own profiles; prints VERIFY OK or VERIFY FAIL lines
-- measure  memory and load time outside the game: the full file against
--          the shared file and one class, for every class

local MODE, FULL, HEROIC, OUT = arg[1], arg[2], arg[3], arg[4]
if HEROIC == "-" then HEROIC = nil end

local CLASSES = {
    ["Death Knight"] = "DEATHKNIGHT", ["Demon Hunter"] = "DEMONHUNTER", Druid = "DRUID",
    Evoker = "EVOKER", Hunter = "HUNTER", Mage = "MAGE", Monk = "MONK", Paladin = "PALADIN",
    Priest = "PRIEST", Rogue = "ROGUE", Shaman = "SHAMAN", Warlock = "WARLOCK", Warrior = "WARRIOR",
}
local TOKENS = {}
for _, t in pairs(CLASSES) do TOKENS[#TOKENS + 1] = t end
table.sort(TOKENS)

-- "Death Knight:Blood" -> "DEATHKNIGHT"; nil for anything that is not a spec key
local function TokenOf(key)
    if type(key) ~= "string" then return nil end
    local cls = key:match("^([^:]+):")
    return cls and CLASSES[cls] or nil
end

-- ---- loading -------------------------------------------------------------
local function LoadInto(NS, path, token)
    local f, err = loadfile(path)
    if not f then error("cannot read " .. path .. ": " .. tostring(err)) end
    local was = rawget(_G, "UnitClass")
    UnitClass = function() return "Class", token or "NOCLASS", 0 end
    local ok, e = pcall(f, "Hindsight", NS)
    UnitClass = was
    if not ok then error(path .. ": " .. tostring(e)) end
    return NS
end

local function LoadFull()
    local NS = {}
    LoadInto(NS, FULL)
    if HEROIC then LoadInto(NS, HEROIC) end
    return NS
end

-- ---- writing Lua values exactly -------------------------------------------
local function Num(v)
    if v ~= v then return "0/0" end
    if v == math.huge then return "math.huge" end
    if v == -math.huge then return "-math.huge" end
    if v == math.floor(v) and math.abs(v) < 2 ^ 53 then return string.format("%.0f", v) end
    for p = 14, 17 do
        local s = string.format("%." .. p .. "g", v)
        if tonumber(s) == v then return s end
    end
    return string.format("%.17g", v)
end

local function KeyOrder(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta < tb end
    if ta == "number" or ta == "string" then return a < b end
    return tostring(a) < tostring(b)
end

local Ser
local function SerTable(t, out)
    local n = #t
    local keys = {}
    for k in pairs(t) do
        if not (type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)) then keys[#keys + 1] = k end
    end
    table.sort(keys, KeyOrder)
    out[#out + 1] = "{"
    local first = true
    for i = 1, n do
        if not first then out[#out + 1] = "," end
        first = false
        Ser(t[i], out)
    end
    for _, k in ipairs(keys) do
        if not first then out[#out + 1] = "," end
        first = false
        out[#out + 1] = "["
        Ser(k, out)
        out[#out + 1] = "]="
        Ser(t[k], out)
    end
    out[#out + 1] = "}"
end
function Ser(v, out)
    local tv = type(v)
    if tv == "table" then SerTable(v, out)
    elseif tv == "string" then out[#out + 1] = string.format("%q", v)
    elseif tv == "number" then out[#out + 1] = Num(v)
    elseif tv == "boolean" then out[#out + 1] = tostring(v)
    else error("cannot write a " .. tv) end
end
local function S(v) local out = {}; Ser(v, out); return table.concat(out) end

-- ---- the parts of each file ------------------------------------------------
local function Copy(v)
    if type(v) ~= "table" then return v end
    local o = {}
    for k, x in pairs(v) do o[k] = Copy(x) end
    return o
end

-- The build facts, by NS.DataHealth's own rules (Core.lua), over the FULL
-- data: Settings' "Covers" line, /hind debug and the selftest read these,
-- since in game only one class is loaded.
local function Facts(ref)
    local byEnc = (ref and ref.__byEncounter) or {}
    local f = { encounters = 0, profiles = 0, specs = 0, segmented = 0, buckets = 0,
                withDist = 0, withLinks = 0, ctxSpecs = 0, perEncounter = {}, profilesAll = 0 }
    local seen = {}
    for eid, enc in pairs(byEnc) do
        if type(enc) == "table" then
            f.encounters = f.encounters + 1
            -- NS.IsProfileKey's rule: how many profile keys each encounter
            -- holds, so a class with few or no profiles still lists every
            -- boss the full file lists
            local n = 0
            for key in pairs(enc) do
                if type(key) ~= "string" or key:sub(1, 2) ~= "__" then n = n + 1 end
            end
            f.perEncounter[eid] = n
            f.profilesAll = f.profilesAll + n   -- NS.ProfileCount's total
            for key, prof in pairs(enc) do
                if type(prof) == "table" and tostring(key):find(":", 1, true) and (prof.samples or prof.appearances) then
                    f.profiles = f.profiles + 1
                    local sp = tostring(key):match("^([^:]+:[^:]+)")
                    if sp and not seen[sp] then seen[sp] = true; f.specs = f.specs + 1 end
                    if type(prof.heroes) == "table" and #prof.heroes > 0 then
                        f.segmented = f.segmented + 1
                        f.buckets = f.buckets + #prof.heroes
                    end
                    if type(prof.cpmDist) == "table" then f.withDist = f.withDist + 1 end
                    if type(prof.castLinks) == "table" then f.withLinks = f.withLinks + 1 end
                end
            end
        end
    end
    for _ in pairs((ref and ref.__contextual) or {}) do f.ctxSpecs = f.ctxSpecs + 1 end
    return f
end

-- one difficulty's data: { meta, ref } -> shared part, per-class parts
local function Split(meta, ref)
    local shared = { meta = Copy(meta) or {}, ref = Copy(ref) or {} }
    local parts = {}   -- token -> { enc = { [eid] = { [spec] = prof } }, ctx = {}, rel = {} }
    local function part(tok)
        parts[tok] = parts[tok] or { enc = {}, ctx = {}, rel = {} }
        return parts[tok]
    end
    for eid, enc in pairs(shared.ref.__byEncounter or {}) do
        if type(enc) == "table" then
            for key, prof in pairs(enc) do
                local tok = TokenOf(key)
                if tok then
                    local p = part(tok)
                    p.enc[eid] = p.enc[eid] or {}
                    p.enc[eid][key] = prof
                    enc[key] = nil
                end
            end
        end
    end
    for key, v in pairs(shared.ref.__contextual or {}) do
        local tok = TokenOf(key)
        if tok then part(tok).ctx[key] = v; shared.ref.__contextual[key] = nil end
    end
    for key, v in pairs(shared.meta.spellRelations or {}) do
        local tok = TokenOf(key)
        if tok then part(tok).rel[key] = v; shared.meta.spellRelations[key] = nil end
    end
    shared.meta.facts = Facts(ref)
    return shared, parts
end

local function Sorted(t)
    local k = {}
    for x in pairs(t) do k[#k + 1] = x end
    table.sort(k, KeyOrder)
    return k
end

-- the lines that put one difficulty's class part into tables named by `by`,
-- `ctx`, `rel` (already locals in the file)
local function PartLines(p, out, indent)
    for _, eid in ipairs(Sorted(p.enc)) do
        out[#out + 1] = indent .. "if not by[" .. S(eid) .. "] then by[" .. S(eid) .. "] = {} end"
        for _, key in ipairs(Sorted(p.enc[eid])) do
            out[#out + 1] = indent .. "by[" .. S(eid) .. "][" .. S(key) .. "] = " .. S(p.enc[eid][key])
        end
    end
    for _, key in ipairs(Sorted(p.ctx)) do
        out[#out + 1] = indent .. "ctx[" .. S(key) .. "] = " .. S(p.ctx[key])
    end
    for _, key in ipairs(Sorted(p.rel)) do
        out[#out + 1] = indent .. "rel[" .. S(key) .. "] = " .. S(p.rel[key])
    end
end

local HEAD = "-- AUTO-GENERATED by split_specdata.py from %s - do not edit by hand.\n"
    .. "-- Release 1, task 9c: one file per class; the full file is not shipped.\n"

local function Write(path, text)
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end

local function DoSplit()
    local NS = LoadFull()
    local src = FULL:match("[^/\\]+$") .. (HEROIC and (" and " .. HEROIC:match("[^/\\]+$")) or "")
    local mShared, mParts = Split(NS.ReferenceMeta, NS.Reference)
    local hShared, hParts
    local H = NS.ReferenceByDifficulty and NS.ReferenceByDifficulty.heroic
    if H then hShared, hParts = Split(H.meta, H.ref) end

    -- the shared file: every top-level table the full file set, without the
    -- class parts
    local out = { string.format(HEAD, src), "local ADDON_NAME, NS = ..." }
    out[#out + 1] = "-- Everything every class needs: the meta (with the build facts), each"
    out[#out + 1] = "-- encounter's header, and what no class owns."
    for _, k in ipairs(Sorted(NS)) do
        if k == "ReferenceMeta" then out[#out + 1] = "NS.ReferenceMeta = " .. S(mShared.meta)
        elseif k == "Reference" then out[#out + 1] = "NS.Reference = " .. S(mShared.ref)
        elseif k ~= "ReferenceByDifficulty" then out[#out + 1] = "NS." .. k .. " = " .. S(NS[k]) end
    end
    if hShared then
        out[#out + 1] = "NS.ReferenceByDifficulty = NS.ReferenceByDifficulty or {}"
        out[#out + 1] = "NS.ReferenceByDifficulty[\"heroic\"] = { meta = " .. S(hShared.meta)
            .. ", ref = " .. S(hShared.ref) .. " }"
    end
    Write(OUT .. "/SpecData_Shared.lua", table.concat(out, "\n") .. "\n")

    local sizes = {}
    for _, tok in ipairs(TOKENS) do
        local o = { string.format(HEAD, src), "local ADDON_NAME, NS = ...",
            "-- Only this class's players. Any other class stops here: the token",
            "-- is the same in every language.",
            "local _, token = UnitClass(\"player\")",
            "if token ~= " .. S(tok) .. " then return end",
            "-- no shared file (a broken install): nothing to add to",
            "if not (NS.Reference and NS.Reference.__byEncounter and NS.ReferenceMeta) then return end" }
        local mp = mParts[tok]
        if mp then
            o[#o + 1] = "do"
            o[#o + 1] = "    local by = NS.Reference.__byEncounter"
            o[#o + 1] = "    local ctx, rel = NS.Reference.__contextual, NS.ReferenceMeta.spellRelations"
            PartLines(mp, o, "    ")
            o[#o + 1] = "end"
        end
        local hp = hParts and hParts[tok]
        if hp then
            o[#o + 1] = "local H = NS.ReferenceByDifficulty and NS.ReferenceByDifficulty[\"heroic\"]"
            o[#o + 1] = "if H and type(H.ref) == \"table\" and type(H.ref.__byEncounter) == \"table\" and type(H.meta) == \"table\" then"
            o[#o + 1] = "    local by = H.ref.__byEncounter"
            o[#o + 1] = "    local ctx, rel = H.ref.__contextual, H.meta.spellRelations"
            PartLines(hp, o, "    ")
            o[#o + 1] = "end"
        end
        local text = table.concat(o, "\n") .. "\n"
        Write(OUT .. "/SpecData_" .. tok .. ".lua", text)
        sizes[#sizes + 1] = tok .. "=" .. #text
    end
    print("SPLIT OK " .. table.concat(sizes, " "))
end

-- ---- proving it ------------------------------------------------------------
local function Diff(a, b, path)
    if type(a) ~= type(b) then return path .. ": " .. type(a) .. " vs " .. type(b) end
    if type(a) ~= "table" then
        if a ~= b and not (a ~= a and b ~= b) then return path .. ": " .. tostring(a) .. " vs " .. tostring(b) end
        return nil
    end
    for k, v in pairs(a) do
        local d = Diff(v, b[k], path .. "[" .. tostring(k) .. "]")
        if d then return d end
    end
    for k in pairs(b) do
        if a[k] == nil then return path .. "[" .. tostring(k) .. "]: only in the split files" end
    end
    return nil
end

local function LoadSplit(token, every)
    local NS = {}
    LoadInto(NS, OUT .. "/SpecData_Shared.lua", token)
    for _, tok in ipairs(TOKENS) do LoadInto(NS, OUT .. "/SpecData_" .. tok .. ".lua", every and tok or token) end
    return NS
end

local function DropFacts(NS)
    if NS.ReferenceMeta then NS.ReferenceMeta.facts = nil end
    local H = NS.ReferenceByDifficulty and NS.ReferenceByDifficulty.heroic
    if H and H.meta then H.meta.facts = nil end
    return NS
end

local function SpecKeys(NS)
    local out = {}
    local sets = { NS.Reference and NS.Reference.__byEncounter }
    local H = NS.ReferenceByDifficulty and NS.ReferenceByDifficulty.heroic
    if H then sets[#sets + 1] = H.ref.__byEncounter end
    for _, by in ipairs(sets) do
        for _, enc in pairs(by or {}) do
            for key in pairs(enc) do if TokenOf(key) then out[#out + 1] = key end end
        end
    end
    return out
end

local function DoVerify()
    local bad = 0
    local A = LoadFull()
    local Bfull = LoadSplit(nil, true)
    local facts = Bfull.ReferenceMeta and Bfull.ReferenceMeta.facts
    local want = Facts(A.Reference)
    local d = Diff(want, facts or {}, "facts")
    if d then print("VERIFY FAIL the build facts do not match the full file: " .. d); bad = bad + 1 end
    local AH = A.ReferenceByDifficulty and A.ReferenceByDifficulty.heroic
    local BH = Bfull.ReferenceByDifficulty and Bfull.ReferenceByDifficulty.heroic
    if AH then
        d = Diff(Facts(AH.ref), (BH and BH.meta and BH.meta.facts) or {}, "heroic facts")
        if d then print("VERIFY FAIL Heroic's build facts do not match its full file: " .. d); bad = bad + 1 end
    end
    local B = DropFacts(Bfull)
    d = Diff(A, B, "NS")
    if d then
        print("VERIFY FAIL the split files do not add up to the full file: " .. d)
        bad = bad + 1
    else
        print("VERIFY OK the split files add up exactly to the full file"
            .. (HEROIC and " (Mythic and Heroic)" or " (Mythic)"))
    end
    -- each class loads only its own players
    for _, tok in ipairs(TOKENS) do
        local NS = LoadSplit(tok)
        local n, other = 0, nil
        for _, key in ipairs(SpecKeys(NS)) do
            if TokenOf(key) == tok then n = n + 1 else other = key end
        end
        if other then
            print("VERIFY FAIL " .. tok .. " loads another class's profile: " .. other); bad = bad + 1
        else
            print(string.format("VERIFY OK %s loads %d profiles, all its own", tok, n))
        end
    end
    local NS = LoadSplit("NOCLASS")
    if #SpecKeys(NS) > 0 then
        print("VERIFY FAIL a class with no file loads profiles"); bad = bad + 1
    else
        print("VERIFY OK a class with no file loads the shared file and no profiles")
    end
    print(bad == 0 and "VERIFY PASSED" or ("VERIFY FAILED " .. bad))
    os.exit(bad == 0 and 0 or 1)
end

-- ---- measuring --------------------------------------------------------------
local function Mem() collectgarbage("collect"); collectgarbage("collect"); return collectgarbage("count") end
local function Timed(fn, runs)
    local best, kb = math.huge, 0
    for _ = 1, runs do
        local before = Mem()
        local t0 = os.clock()
        local keep = fn()
        local dt = os.clock() - t0
        kb = Mem() - before
        if dt < best then best = dt end
        keep = nil
    end
    return kb, best
end

local function DoMeasure()
    local runs = tonumber(os.getenv("SPLIT_RUNS") or "") or 3
    local kb, t = Timed(LoadFull, runs)
    print(string.format("MEASURE full %.0f %.3f", kb, t))
    for _, tok in ipairs(TOKENS) do
        local k2, t2 = Timed(function() return LoadSplit(tok) end, runs)
        print(string.format("MEASURE %s %.0f %.3f", tok, k2, t2))
    end
    local k3, t3 = Timed(function() return LoadSplit("NOCLASS") end, runs)
    print(string.format("MEASURE NOCLASS %.0f %.3f", k3, t3))
end

if MODE == "split" then DoSplit()
elseif MODE == "verify" then DoVerify()
elseif MODE == "measure" then DoMeasure()
else error("mode: split, verify or measure") end
