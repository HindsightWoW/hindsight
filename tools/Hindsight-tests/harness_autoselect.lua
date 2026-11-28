-- harness_autoselect.lua
--
-- Encounter auto-selection precedence.
--
-- Raids have always matched on ENCOUNTER_START's numeric encounterID
-- and are correct on any client language. Keys had no id path at all:
-- they reached the picker only through PLAYER_ENTERING_WORLD's zone
-- branch, which compares the client's LOCALIZED instance name against
-- SpecData's ENGLISH __name. On a German or French client that never
-- matched, so the picker kept whatever was already selected and the
-- player read one dungeon's reference while standing in another - with
-- nothing on screen saying the reference did not belong to the fight.
--
-- CHALLENGE_MODE_START supplies a mapID, the only locale-proof handle
-- a dungeon has. These cases lock the order it is consulted in.

local function Selector(list)
    -- Mirrors NS.AutoSelectEncounter's matching order.
    local sel = { current = nil, switched = 0 }
    function sel.auto(bossName, encounterID, mapID, zone)
        local function pick(pred)
            for _, e in ipairs(list) do
                if pred(e) then
                    if sel.current ~= e.id then
                        sel.current = e.id
                        sel.switched = sel.switched + 1
                    end
                    return true
                end
            end
        end
        local mid = tonumber(mapID)
        if mid then
            if pick(function(e) return tonumber(e.mapID) == mid end) then return end
        end
        local eid = tonumber(encounterID)
        if eid then
            if pick(function(e) return tonumber(e.id) == eid end) then return end
        end
        if bossName and bossName ~= "" then
            local want = bossName:lower()
            if pick(function(e) return (e.name or ""):lower() == want end) then return end
        end
        if zone and zone ~= "" then
            local z = zone:lower()
            pick(function(e)
                return (e.zone or ""):lower() == z
                    or (e.kind == "dungeon" and (e.name or ""):lower() == z)
            end)
        end
    end
    return sel
end

-- Two dungeons and two bosses. Only one dungeon has a harvested mapID,
-- which is the realistic state during a season rollover.
local LIST = {
    { id = "3421", name = "The Twin Fangs", kind = "raid",
      zone = "The Venomous Abyss" },
    { id = "3470", name = "Nek'zali the Soulcoiler", kind = "raid",
      zone = "The Venomous Abyss" },
    { id = "112521", name = "Ruby Life Pools", kind = "dungeon",
      zone = "Mythic+ Dungeons", mapID = 399 },
    { id = "12859", name = "The Blinding Vale", kind = "dungeon",
      zone = "Mythic+ Dungeons" },   -- no mapID harvested yet
}

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %s %-54s got %-10s want %s",
        ok and "ok  " or "FAIL", label, tostring(got), tostring(want)))
end

print("raids still select by encounterID")
local s = Selector(LIST)
s.auto("The Twin Fangs", 3421, nil, nil)
check("boss selected", s.current, "3421")

print("keys select by mapID, on ANY client language")
s = Selector(LIST)
-- German client: GetInstanceInfo would return "Rubinlebensbecken",
-- which matches no English __name. mapID carries it regardless.
s.auto(nil, nil, 399, "Rubinlebensbecken")
check("dungeon selected from mapID alone", s.current, "112521")

print("mapID outranks a conflicting name")
-- A stale or mistranslated zone string must not beat the numeric id.
s = Selector(LIST)
s.auto(nil, nil, 399, "The Blinding Vale")
check("mapID wins over zone text", s.current, "112521")

print("encounterID outranks boss name")
s = Selector(LIST)
s.auto("Nek'zali the Soulcoiler", 3421, nil, nil)
check("id wins over name", s.current, "3421")

print("data without __mapID still works - nothing regresses")
-- The shipped SpecData carries no __mapID yet. An English client must
-- keep selecting exactly as it did before this change.
s = Selector(LIST)
s.auto(nil, nil, nil, "The Blinding Vale")
check("english zone match still selects", s.current, "12859")

print("an unknown mapID falls through rather than mis-selecting")
-- The dangerous case: a mapID we have no entry for must NOT match
-- something else. Silently selecting the wrong dungeon is worse than
-- selecting nothing.
s = Selector(LIST)
s.auto(nil, nil, 12345, nil)
check("no selection made", s.current, nil)
check("no switch announced", s.switched, 0)

print("unknown mapID still allows the name fallback to work")
s = Selector(LIST)
s.auto(nil, nil, 12345, "The Blinding Vale")
check("falls through to zone", s.current, "12859")

print("re-entering the same fight does not re-announce")
s = Selector(LIST)
s.auto(nil, nil, 399, nil)
s.auto(nil, nil, 399, nil)
check("switched exactly once", s.switched, 1)

print(failed == 0 and "harness_autoselect: all passed"
    or ("harness_autoselect: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
