-- harness_identityrows.lua
--
-- A REFERENCE IDENTITY PAIR MUST NOT TAKE EXECUTION DOWN.
--
-- NS.ReferenceCasts kept `out` as reference RATES (numbers) and then set
-- out[id].identity = true for each suspected identity pair. The first
-- time a reference carried a pair the player cast (The Coiled Altar on
-- the 2026-10-24 build), that raised "attempt to perform indexed
-- assignment on field '?' (a number value)" and the whole Execution tab
-- drew only the error - in 1.10.0 too. The rows take the flag from
-- `excluded`; this pins that the pair is excluded and nothing raises.

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local realPrint = print
local failed = 0
local function check(name, cond, got)
    if cond then realPrint("  ok    " .. name)
    else
        failed = failed + 1
        realPrint(("  FAIL  %s%s"):format(name, got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
for _, e in ipairs(S.loadErr) do realPrint("  load error: " .. e) end
print = function() end
NS.Print = function() end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")

local prof = { cpm = { ["101"] = 6.0, ["202"] = 3.0, ["303"] = 2.0 } }
local mine = { [101] = 0, [404] = 12, [303] = 4 }
local realIM = NS.IdentityMismatches
NS.IdentityMismatches = function() return { { referenceID = 101, observedID = 404 } } end
local ok, out, dropped, droppedRate, excluded = pcall(NS.ReferenceCasts, prof, mine, 2.0)
NS.IdentityMismatches = realIM
check("an identity pair in the reference does not raise", ok, out)
check("the pair is excluded from scoring, both ids", ok and type(excluded) == "table"
    and excluded[101] and excluded[404], ok and excluded)
check("the other reference rates are untouched", ok and type(out) == "table" and out[303] ~= nil, ok and out)

print = realPrint
print(failed == 0 and "harness_identityrows: PASS" or ("harness_identityrows: " .. failed .. " FAIL"))
if failed > 0 then os.exit(1) end
