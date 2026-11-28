-- harness_opener.lua
--
-- What the opener comparison is allowed to call a difference.
--
-- The opener walk iterates the REFERENCE sequence, so it runs past the
-- end of a shorter recorded pull and asks what the player cast at a
-- position they have no entry for. Nothing matched, nothing was near,
-- and the row came out "differs": a live screenshot showed position 13
-- reading "Shadow Word: Madness | nothing | differs". The addon was
-- reporting an absence as a decision - the one thing its own product
-- rules say it must never do.
--
-- It was also inconsistent, which is how it got noticed: the identical
-- nil at positions 11 and 12 read "not scored", purely because those
-- reference positions happened to have low agreement. One fact, two
-- verdicts, chosen by something with nothing to do with the player.
--
-- "You skipped a GCD" and "the recording ended before their 13th cast"
-- are indistinguishable from here, so the position carries its own
-- state and never becomes a difference or the divergence point.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-52s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

-- A reference opener of five casts, all strongly agreed on, against a
-- player pull that recorded only the first three. Positions 4 and 5
-- are the case under test; position 2 is a real divergence and has to
-- keep behaving like one.
local REF = { 100, 101, 102, 103, 104 }
local MINE = { 100, 999, 102 }

local function openerFor(mine)
    local prof = {
        spec = "Discipline",
        cpm = { ["100"] = 6.0 },
        opener = REF,
        -- Every position strongly agreed: `weak` is agreement-driven,
        -- and leaving it on would mask the states being tested here.
        openerAgree = { 9, 9, 9, 9, 9 },
        samples = 9,
        castSamples = 9,
    }
    NS.HeroProfile = function()
        return prof, "Priest:Discipline", { mode = "hero", name = "Voidweaver", samples = 9 }
    end
    NS.MyProfile = function() return prof, "Priest:Discipline" end
    local counts = {}
    for _, id in ipairs(mine) do counts[id] = (counts[id] or 0) + 1 end
    HindsightCharDB.lastPull = {
        role = "DAMAGER", spec = "Discipline", specKey = "Priest:Discipline",
        counts = counts, seq = mine, events = #mine,
        start = 0, stop = 300, duration = 300,
    }
    local out = NS.RotationDiff()
    assert(out and out.opener, "RotationDiff produced no opener")
    return out.opener
end

local op = openerFor(MINE)

print("a position the player has no cast for is marked as such")
check("position 4 noCast", op[4] and op[4].noCast, true)
check("position 5 noCast", op[5] and op[5].noCast, true)

print("and it is not a difference")
-- The UI badges anything that is not weak, same, noCast or near as
-- "differs", so these three flags are what keep it out of that branch.
check("position 4 is not `same`", op[4] and op[4].same, false)
check("position 4 is not `near`", op[4] and op[4].near or false, false)
check("position 5 is not `same`", op[5] and op[5].same, false)

print("a position the player did cast is untouched")
check("position 1 matches", op[1] and op[1].same, true)
check("position 1 is not noCast", op[1] and op[1].noCast or false, false)
check("position 3 matches", op[3] and op[3].same, true)

print("a real divergence is still a real divergence")
check("position 2 differs", op[2] and op[2].same, false)
check("position 2 is not noCast", op[2] and op[2].noCast or false, false)

print("the divergence point is a cast the player actually made")
-- The summary line reads "matches through position N, then diverges at
-- X". If a noCast position could win that search, the addon would name
-- the reference's ability as the thing the player did differently at a
-- position where the player did nothing at all.
local function firstDiff(list)
    for i = 1, #list do
        local o = list[i]
        if not o.weak and not o.same and not o.noCast then return i end
    end
end
check("diverges at 2", firstDiff(op), 2)

-- The case that matters most: a pull that matches everything it
-- recorded and simply stops. There is no divergence to report, and
-- reporting one would tell a player they went their own way when they
-- did not.
local clean = openerFor({ 100, 101, 102 })
check("a short but matching pull has no divergence", firstDiff(clean), nil)
check("its unrecorded position is noCast", clean[4] and clean[4].noCast, true)

-- [A 1.10.4] 14.21(2): THE OPENER CARD'S WORDS. Rotation.lua builds the
-- sequence from ONE log, the highest-ranked with casts (per-position
-- agreement has a median of 2 in 10), so "top players open with X" and
-- "matches top players' opener" overstated (house rule 3). Word for word;
-- the "{k} of {N}" clause only when o.agree is known. Mutation that must
-- fail: restore "Your opener matches top players' opener."
print("14.21(2): the opener line, word for word")
local OL = NS.OpenerLine
check("NS.OpenerLine exists", type(OL), "function")
if type(OL) == "function" then
    check("no difference", OL({ { same = true, theirName = "Smite", yourName = "Smite", agree = 9 } }, 20),
        "Your opener matches one top player's, from the highest-ranked log with casts.")
    check("the first cast differs, with its count",
        OL({ { theirName = "Mind Blast", yourName = "Smite", agree = 3 } }, 20),
        "Your first cast differs from one top player's opener: Mind Blast there, Smite in yours."
        .. " 3 of 20 top players open with Mind Blast.")
    check("the first cast differs, agreement unknown: no count clause",
        OL({ { theirName = "Mind Blast", yourName = "Smite" } }, 20),
        "Your first cast differs from one top player's opener: Mind Blast there, Smite in yours.")
    local later = { { same = true, theirName = "A" }, { same = true, theirName = "B" },
                    { theirName = "Void Bolt", yourName = "Mind Flay", agree = 4 } }
    check("it differs later, with its count", OL(later, 20),
        "Your opener matches one top player's through cast 2; then Void Bolt there, Mind Flay in yours."
        .. " 4 of 20 top players cast Void Bolt at that point.")
    later[3].agree = nil
    check("it differs later, agreement unknown: no count clause", OL(later, 20),
        "Your opener matches one top player's through cast 2; then Void Bolt there, Mind Flay in yours.")
    -- the divergence skips weak and noCast positions, as the tab does
    check("a weak or noCast position is not the divergence", OL({ { same = true }, { weak = true, theirName = "X" },
        { noCast = true, theirName = "Y" } }, 20),
        "Your opener matches one top player's, from the highest-ranked log with casts.")
end

print(failed == 0 and "harness_opener: all passed"
    or ("harness_opener: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
