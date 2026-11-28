-- a_execfix.lua - shared fixture for Builder A's 1.10.3 harnesses
-- (harness_shortwindow, harness_execlead). A synthetic reference with
-- top players' ranges, and a pull builder, driven through the real
-- NS.RotationDiff. Not a harness itself.
local F = {}
-- ids: per-minute abilities and two cooldowns
F.FILL, F.SHORT, F.OVER, F.NARROW, F.TWIN_A, F.TWIN_B, F.CD, F.KICK =
    355913, 364343, 373861, 370537, 1256581, 1256582, 357170, 2139
-- rows built to sit one cast from their band while far past the threshold
F.EDGE, F.EDGE_LO, F.CD2 = 366155, 361469, 363534
function F.prof(n)
    local function d(lo, mid, hi, mad) return { lo, (lo + mid) / 2, mid, (mid + hi) / 2, hi, mad or 0.1, n or 20 } end
    local p = { spec = "Preservation", samples = 25, castSamples = n or 20, role = "healer",
        difficulty = "mythic", runSeconds = 600, cpm = {}, cpmDist = {} }
    local function add(id, lo, mid, hi, mad)
        p.cpm[tostring(id)] = mid; p.cpmDist[tostring(id)] = d(lo, mid, hi, mad)
    end
    add(F.FILL, 9.0, 10.0, 11.0, 0.5)     -- the filler: inside
    add(F.SHORT, 4.0, 4.5, 5.0, 0.2)      -- "ten clear casts short" lives here
    add(F.OVER, 2.0, 2.2, 2.4, 0.1)
    add(F.NARROW, 0.59, 0.68, 0.70, 0.03) -- the owner's Stasis band
    add(F.TWIN_A, 3.0, 3.3, 3.6, 0.1)
    add(F.TWIN_B, 3.0, 3.3, 3.6, 0.1)
    add(F.CD, 0.5, 0.6, 0.7, 0.03)        -- 6 uses a 10-minute kill: a cooldown
    add(F.EDGE, 0.60, 0.62, 0.70, 0.01)
    add(F.EDGE_LO, 1.0, 1.5, 1.6, 0.05)
    add(F.CD2, 0.2, 0.6, 0.7, 0.03)       -- a cooldown with a long low side
    add(F.KICK, 0.5, 0.7, 0.9, 0.1)       -- an interrupt: situational
    return p
end
-- everything inside its range over 300 s
function F.inside()
    return { [F.FILL] = 50, [F.SHORT] = 22, [F.OVER] = 11, [F.NARROW] = 3,
             [F.TWIN_A] = 16, [F.TWIN_B] = 16, [F.CD] = 3, [F.KICK] = 3,
             [F.EDGE] = 3, [F.EDGE_LO] = 7, [F.CD2] = 3 }
end
function F.install(M, NS, prof)
    F.M, F.NS, F.p = M, NS, prof
    NS.HeroProfile = function() return F.p, "Evoker:Preservation", { mode = "hero", name = "Flameshaper", samples = 20 } end
    NS.MyProfile = function() return F.p, "Evoker:Preservation" end
    NS.SpecKeyOverride = "Evoker:Preservation"
    F.sel = { id = 1, name = "Fixture", kind = "raid" }
    NS.SelectedEncounter = function() return F.sel end
end
function F.run(counts, o)
    o = o or {}
    local dur = o.duration or 300
    local p = { role = "HEALER", spec = "Preservation", specKey = "Evoker:Preservation", kind = "boss",
        counts = counts, seq = { F.FILL }, events = 100, start = 0, stop = dur, duration = dur,
        identity = 2, difficultyID = 16, kill = (o.diedAt == nil), label = "Fixture" }
    if o.diedAt then p.diedAt = o.diedAt; p.activeDuration = o.diedAt; p.countsAtDeath = counts
    else p.activeDuration = dur end
    for k, v in pairs(o.pull or {}) do p[k] = v end
    HindsightCharDB.lastPull = p
    F.NS.SelectedPull = function() return p end
    F.NS.InvalidateDiff("test")
    local rot, why = F.NS.RotationDiff()
    return rot, why, p
end
return F
