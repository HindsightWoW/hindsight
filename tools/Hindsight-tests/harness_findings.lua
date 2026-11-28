-- harness_findings.lua
--
-- ONE FINDING CONTRACT (2.0 P0). Every screen reads NS.Priorities(); every
-- entry goes through NS.Finding, which gives it a stable id (the same
-- finding on the next pull has the same id - what recurring patterns and
-- pull comparison match on) and a kind (observed, correlated or
-- interpretive - so "most top players do X" never silently becomes "X is
-- correct"). The checks here are independent of the validator they test.

dofile("sweepstub.lua")
local S = SWEEP
local NS = S.NS
local printed = {}
NS.Print = function(m) printed[#printed + 1] = tostring(m) end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

local AREAS = { BUILD = true, EXECUTION = true, SURVIVAL = true }
local KINDS = { observed = true, correlated = true, interpretive = true }
local CONFS = { high = true, medium = true, contextual = true, low = true }
local NO_SCORES = { "score", "grade", "rating", "percentile", "rank" }
-- Verdict wording the product never uses about the player.
local VERDICT = { "mistake", "you should", "failed to", "%f[%a]bad%f[%A]", "%f[%a]fix%f[%A]" }

local function problems(f)
    local p = {}
    if not AREAS[f.area] then p[#p + 1] = "area " .. tostring(f.area) end
    if type(f.id) ~= "string" or f.id:sub(1, #tostring(f.area) + 1) ~= tostring(f.area) .. ":" then
        p[#p + 1] = "id " .. tostring(f.id)
    end
    if not KINDS[f.kind] then p[#p + 1] = "kind " .. tostring(f.kind) end
    if type(f.title) ~= "string" or f.title == "" then p[#p + 1] = "title" end
    if type(f.detail) ~= "string" then p[#p + 1] = "detail" end
    if not CONFS[f.conf] then p[#p + 1] = "conf " .. tostring(f.conf) end
    if type(f.weight) ~= "number" then p[#p + 1] = "weight" end
    for _, k in ipairs(NO_SCORES) do
        if f[k] ~= nil then p[#p + 1] = "has " .. k end
    end
    for _, field in ipairs({ "title", "detail", "action" }) do
        local t = type(f[field]) == "string" and f[field]:lower() or ""
        for _, w in ipairs(VERDICT) do
            if t:find(w) then p[#p + 1] = field .. " says '" .. w .. "'" end
        end
    end
    return p
end

print("every finding in every demo scene meets the contract")
local seenArea, seenKind, prefixes, total = {}, {}, {}, 0
for _, scene in ipairs({ "tank", "dps", "healer", "tank key", "dps key", "healer key" }) do
    NS.DemoToggle(scene)
    if NS.InvalidateDiff then NS.InvalidateDiff("findings") end
    local list = NS.Priorities() or {}
    local ids, bad = {}, {}
    for _, f in ipairs(list) do
        total = total + 1
        for _, why in ipairs(problems(f)) do bad[#bad + 1] = tostring(f.title) .. ": " .. why end
        if type(f.id) == "string" then
            if ids[f.id] then bad[#bad + 1] = "duplicate id " .. f.id end
            ids[f.id] = true
            prefixes[f.id:match("^(%a+:[%a%-]+)") or f.id] = true
        end
        if f.area then seenArea[f.area] = true end
        if f.kind then seenKind[f.kind] = true end
    end
    check(scene .. ": " .. #list .. " findings, all valid, ids unique", #bad == 0,
        table.concat(bad, "; "))
end
NS.DemoOff()
check("the scenes cover all three areas (fixture sanity)",
    seenArea.BUILD and seenArea.EXECUTION and seenArea.SURVIVAL)
local pl = {}
for k in pairs(prefixes) do pl[#pl + 1] = k end
table.sort(pl)
print("        finding kinds seen: " .. table.concat(pl, ", ") .. "  (" .. total .. " findings)")

print("the same finding keeps its id")
do
    NS.DemoToggle("tank")
    if NS.InvalidateDiff then NS.InvalidateDiff("findings") end
    local a = {}
    for _, f in ipairs(NS.Priorities() or {}) do a[#a + 1] = tostring(f.id) end
    if NS.InvalidateDiff then NS.InvalidateDiff("findings") end
    local b = {}
    for _, f in ipairs(NS.Priorities() or {}) do b[#b + 1] = tostring(f.id) end
    local real = #a > 0
    for _, v in ipairs(a) do if v == "nil" then real = false end end
    check("recomputing gives the same, real ids", real and table.concat(a, ",") == table.concat(b, ","),
        table.concat(a, ","))
    NS.DemoOff()
end

print("the producers the demo never reaches meet it too")
-- Hero tree, a single talent (consensus and not), downtime, a follow-up and
-- "not compared" never fire in the demo: each is triggered here by
-- wrapping one input, so every creation point is checked by behaviour.
do
    local function collect(setup)
        NS.DemoToggle("tank")
        local undo = setup()
        if NS.InvalidateDiff then NS.InvalidateDiff("findings") end
        local ok, list = pcall(NS.Priorities)
        undo()
        NS.DemoOff()
        return ok and list or {}, ok and "" or tostring(list)
    end
    local function wrapRot(edit)
        local real = NS.RotationDiff
        NS.RotationDiff = function(...)
            local r = real(...)
            local c = {}
            for k, v in pairs(r or {}) do c[k] = v end
            c.scores = {}
            for k, v in pairs((r and r.scores) or {}) do c.scores[k] = v end
            edit(c)
            return c
        end
        return function() NS.RotationDiff = real end
    end
    local function wrapBuild(edit)
        local real = NS.BuildDiff
        NS.BuildDiff = function(...)
            local d = real(...)
            local c = {}
            for k, v in pairs(d or {}) do c[k] = v end
            edit(c)
            return c
        end
        return function() NS.BuildDiff = real end
    end
    local cases = {
        { "hero tree", "BUILD:herotree", function()
            local real = NS.HeroSplit
            NS.HeroSplit = function() return { total = 20, topIsMine = false, topName = "Other Tree",
                pctKind = "exact", mine = 5, topN = 15, pct = 0.25, myName = "My Tree", fieldN = 20 } end
            return function() NS.HeroSplit = real end end },
        { "one consensus talent", "BUILD:take:", function()
            return wrapBuild(function(d)
                d.missing = { { name = "Lone Talent", spellID = 4242, count = 20 } }
                d.samples = 20 end) end },
        { "one talent below consensus", "BUILD:take:", function()
            local real = NS.HeroSplit
            NS.HeroSplit = function() return nil end
            local u = wrapBuild(function(d)
                d.missing = { { name = "Half Talent", spellID = 4343, count = 9 } }
                d.extra, d.unique, d.samples = {}, {}, 20 end)
            return function() u(); NS.HeroSplit = real end end },
        -- 1.10.2 (AE10): no Downtime finding from the internal score, so
        -- this producer must now stay silent (harness_downtime).
        { "downtime", "EXECUTION:downtime", function()
            return wrapRot(function(r)
                r.scores.uptime = { value = 40, detail = "Casting 40% of the pull.", samples = 17 } end) end,
          absent = true },
        { "a follow-up", "EXECUTION:follow:", function()
            return wrapRot(function(r)
                r.follows = { { aName = "Alpha", bName = "Beta", aID = 11, bID = 22, theirs = 80, mine = 20 } } end) end },
        { "not compared", "EXECUTION:not-compared", function()
            return wrapRot(function(r)
                r.scores.blended = true
                r.scores.uptime = { value = 40, detail = "x", samples = 17 }
                r.follows = { { aName = "Alpha", bName = "Beta", aID = 11, bID = 22, theirs = 80, mine = 20 } } end) end },
    }
    for _, c in ipairs(cases) do
        local list, err = collect(c[3])
        local hit, bad = nil, {}
        for _, f in ipairs(list) do
            if type(f.id) == "string" and f.id:sub(1, #c[2]) == c[2] then hit = f end
            for _, why in ipairs(problems(f)) do bad[#bad + 1] = tostring(f.title) .. ": " .. why end
        end
        if c.absent then
            check(c[1] .. ": absent, and the rest valid", hit == nil and #bad == 0 and err == "",
                err ~= "" and err or (hit and ("found " .. tostring(hit.id)) or table.concat(bad, "; ")))
        else
            check(c[1] .. ": present and valid", hit ~= nil and #bad == 0,
                err ~= "" and err or (hit and table.concat(bad, "; ") or "no " .. c[2] .. " finding"))
        end
    end
end

print("a malformed finding is recorded quietly, never breaks the window")
do
    check("NS.Finding is reachable", type(NS.Finding) == "function")
    if type(NS.Finding) == "function" then
        MythicMirrorDB = MythicMirrorDB or {}
        MythicMirrorDB.errors = {}
        printed = {}
        -- Watch print itself: the MM module prints through its own Print,
        -- straight to print, not through NS.Print.
        local realPrint = print
        _G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
        if NS.MM then NS.MM.errNotified = nil end
        local ok, f = pcall(NS.Finding, { area = "BUILD", title = "x", weight = 1, conf = "high", detail = "" })
        _G.print = realPrint
        check("it does not throw", ok)
        check("it still returns the finding", ok and type(f) == "table" and f.title == "x")
        local errs = MythicMirrorDB.errors or {}
        local hit
        for _, e in ipairs(errs) do if e.tag == "finding" then hit = e end end
        check("the problem is recorded for /hind selftest", hit ~= nil and hit.msg:find("id", 1, true) ~= nil,
            hit and hit.msg)
        check("without a message in chat", #printed == 0, printed[1])
        local good = { area = "SURVIVAL", id = "SURVIVAL:cause:1", kind = "observed", title = "t",
                       detail = "", conf = "low", weight = 1 }
        MythicMirrorDB.errors = {}
        NS.Finding(good)
        check("a valid finding records nothing", #(MythicMirrorDB.errors or {}) == 0)
        MythicMirrorDB.errors = {}
    end
end

print("the crash guard still records as before (shares the recorder)")
do
    local MM = NS.MM
    MythicMirrorDB.errors = {}
    MM.errNotified = nil
    local said = {}
    local realPrint = print
    _G.print = function(...) said[#said + 1] = table.concat({ ... }, " ") end
    local g = MM.Guard(function() error("boom") end, "testtag")
    g(); g()
    _G.print = realPrint
    local errs = MythicMirrorDB.errors
    check("one entry for a repeated crash, counted twice",
        #errs == 1 and errs[1].n == 2 and errs[1].tag == "testtag", #errs .. "/" .. tostring(errs[1] and errs[1].n))
    check("a real crash is announced in chat, once", #said == 1 and said[1]:find("internal error", 1, true) ~= nil, #said)
    MythicMirrorDB.errors = {}
end

print(failed == 0 and "harness_findings: all passed" or ("harness_findings: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
