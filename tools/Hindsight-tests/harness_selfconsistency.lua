-- harness_selfconsistency.lua
--
-- Feed the reference back in as the player, across every profile in the
-- shipped artifact, and require the engine to stay quiet.
--
-- The golden fixtures ask "does the engine reach the right conclusion
-- on eight scenarios we wrote?". This asks the same question 285 times
-- on data we did not write. If a player's cast rates are exactly the
-- reference median, there is nothing to report, and any finding the
-- engine produces is a false positive by construction. No thresholds,
-- no judgement, no opinion about what good play looks like: the answer
-- is known because the input was built from the answer.
--
-- This is also the shadow-mode baseline (roadmap Phase 1). When the V2
-- statistics land, the first question is whether this still holds. An
-- engine that starts flagging its own reference has regressed no matter
-- how sophisticated the maths became.
--
-- What it cannot see: whether the engine reports things it SHOULD. That
-- is fixture H's job in harness_golden. An engine that says nothing
-- passes this file perfectly, which is why neither file is sufficient
-- alone.

local M = dofile("wowstub.lua")

local failed = 0
local function fail(msg)
    failed = failed + 1
    print("  FAIL " .. msg)
end
local function ok(msg) print("  ok   " .. msg) end

local NS = M.mustLoad({ "SpecData.lua", "Theme.lua", "Core.lua", "Rotation.lua" })

local ref = NS.Reference and NS.Reference.__byEncounter
if type(ref) ~= "table" then
    print("  FAIL no reference data loaded")
    os.exit(1)
end

-- Build a cast sequence whose rates reproduce the profile's own cpm
-- over a fixed duration. Integer counts, so the reproduction is exact
-- to the rounding the engine itself applies.
local DUR = 300
local function playerMatching(prof)
    local seq, counts = {}, {}
    for aidStr, rate in pairs(prof.cpm or {}) do
        local aid = tonumber(aidStr)
        local n = math.floor((tonumber(rate) or 0) * DUR / 60 + 0.5)
        if aid and n > 0 then
            counts[aid] = n
            for _ = 1, n do seq[#seq + 1] = aid end
        end
    end
    -- The opener goes first, so the opener comparison sees a match too.
    if prof.opener then
        for i = #prof.opener, 1, -1 do
            table.insert(seq, 1, prof.opener[i])
        end
    end
    return seq, counts
end

local checked, quiet, noisy, skipped = 0, 0, 0, 0
local unexercised = 0
local worst, reasons = {}, {}

for encID, encounter in pairs(ref) do
    if type(encounter) == "table" then
        for key, prof in pairs(encounter) do
            -- __name, __zone and friends are strings, not profiles.
            if type(prof) == "table" and prof.cpm and prof.samples then
                local nCpm = 0
                for _ in pairs(prof.cpm) do nCpm = nCpm + 1 end
                if nCpm < 3 then
                    skipped = skipped + 1
                else
                    checked = checked + 1
                    local class, spec = key:match("^(.+):(.+)$")
                    -- RotationDiff refuses to compare a pull recorded
                    -- on one spec against another spec's reference,
                    -- which is correct and meant this harness silently
                    -- exercised only the ONE spec the stub client
                    -- happens to be. The first run reported "all 720
                    -- profiles silent" having actually run 18.
                    NS.SpecKeyOverride = key
                    NS.HeroProfile = function()
                        return prof, key,
                            { mode = "hero", name = "x", samples = prof.samples }
                    end
                    NS.MyProfile = function() return prof, key end
                    NS.SelectedEncounter = function()
                        return { id = encID, name = tostring(encounter.__name),
                                 kind = encounter.__kind }
                    end
                    local seq, counts = playerMatching(prof)
                    HindsightCharDB.lastPull = {
                        role = "DAMAGER", spec = spec, specKey = key,
                        counts = counts, seq = seq, events = #seq,
                        start = 0, stop = DUR, duration = DUR,
                        kind = encounter.__kind == "dungeon" and "key" or "boss",
                        label = tostring(encounter.__name),
                        encounterID = tonumber(encID),
                    }
                    local okRun, out, why = pcall(NS.RotationDiff)
                    if okRun and out == nil then
                        -- Not silent. NOT RUN. The distinction is the
                        -- whole difference between a check and a
                        -- decoration.
                        unexercised = unexercised + 1
                        if #reasons < 4 then
                            reasons[#reasons + 1] = tostring(why or "?"):sub(1, 70)
                        end
                    elseif not okRun then
                        fail(key .. " on " .. tostring(encounter.__name)
                            .. ": " .. tostring(out):sub(1, 90))
                    elseif out then
                        local n = #(out.rates or {})
                        if n == 0 then
                            quiet = quiet + 1
                        else
                            noisy = noisy + 1
                            if #worst < 6 then
                                local r = out.rates[1]
                                worst[#worst + 1] = string.format(
                                    "%s on %s: %d rate finding(s), worst "
                                    .. "%s mine %.1f theirs %.1f",
                                    key, tostring(encounter.__name), n,
                                    tostring(r.id), r.mine or 0, r.theirs or 0)
                            end
                        end
                    end
                end
            end
        end
    end
end

print("the engine is silent when the player IS the reference")
print(string.format("  profiles checked        %d", checked))
print(string.format("  skipped (under 3 cpm)   %d", skipped))
print(string.format("  silent                  %d", quiet))
print(string.format("  produced findings       %d", noisy))
for _, w in ipairs(worst) do print("      " .. w) end

if quiet + noisy < checked * 0.9 then
    -- A harness that reports success on work it did not do is worse
    -- than no harness. If most profiles never reached the engine, say
    -- so instead of celebrating the few that did.
    fail(string.format("only %d of %d profiles reached the engine",
        quiet + noisy, checked))
elseif noisy > 0 then
    -- A finding here is a false positive by construction. Reported as a
    -- count rather than a hard failure on first introduction, because
    -- the number is the measurement: it is the false-positive rate of
    -- the current engine against its own reference, and it is the
    -- number Phase 2 has to beat.
    print(string.format("  false positive rate     %.1f%%",
        100.0 * noisy / checked))
    fail(string.format("%d of %d profiles report findings against their "
        .. "own reference", noisy, checked))
else
    ok(string.format("all %d profiles silent", checked))
end

print(failed == 0 and "harness_selfconsistency: all passed"
    or ("harness_selfconsistency: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
