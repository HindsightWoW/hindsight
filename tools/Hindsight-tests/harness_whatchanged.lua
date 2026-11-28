-- harness_whatchanged.lua
--
-- You against your own recent pulls.
--
-- No reference, no cohort, no sample-size caveat: both sides are the
-- player's own pulls, so this is the one comparison that works at any
-- level, on any spec, and on an encounter the reference barely covers.
-- For a lot of readers it will be the most trustworthy panel on screen.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

M.set("C_ClassTalents", {
    GetActiveConfigID = function() return 77 end,
    GetActiveHeroTalentSpec = function() return 19 end,
})
-- MythicMirror lives under its own namespace inside Hindsight:
-- MM_Analysis.lua binds NS to ROOT.MM so the survival half and the
-- rotation half keep their own function names and neither shadows the
-- other. Reaching for ROOT.WhatChanged finds nothing.
local ROOT = M.mustLoad({ "Theme.lua", "Core.lua", "MM_Core.lua",
                          "MM_Analysis.lua" })
local NS = ROOT.MM
assert(type(NS.WhatChanged) == "function", "WhatChanged is missing")

-- A pull list we control: `crash` deaths early, none late; `void`
-- deaths late, none early.
local function pulls(spec)
    local out = {}
    for _, causes in ipairs(spec) do
        local deaths = {}
        for _, c in ipairs(causes) do
            deaths[#deaths + 1] = { causeID = c, spellName = "c" .. c, t = 1 }
        end
        out[#out + 1] = { date = "2026-09-03 12:00", duration = 300,
                          success = false, deaths = deaths, groupDeaths = {} }
    end
    return out
end

local function setPulls(list)
    NS.Hist().encounters = { ["k"] = { name = "Boss", pulls = list } }
end

local function rowFor(res, id)
    for _, r in ipairs((res or {}).rows or {}) do
        if r.id == id then return r end
    end
end

print("a trend needs both windows full")
-- Two pulls against two is not evidence. A panel that says "resolved"
-- on that basis teaches the reader to distrust it.
setPulls(pulls({ {1}, {1}, {}, {} }))
check("four pulls is not enough", NS.WhatChanged("k"), nil)

print("a cause that stopped is reported")
-- 8 pulls: first four have the crash, last four do not.
setPulls(pulls({ {1}, {1}, {1}, {1}, {}, {}, {}, {} }))
local res = NS.WhatChanged("k")
local r = rowFor(res, 1)
check("window size", res.window, 4)
check("was", r.was, 4)
check("now", r.now, 0)
check("state", r.state, "resolved")

print("a new cause is reported too")
setPulls(pulls({ {}, {}, {}, {}, {2}, {2}, {2}, {} }))
r = rowFor(NS.WhatChanged("k"), 2)
check("appeared", r.was, 0)
check("three times", r.now, 3)
check("state", r.state, "worse")

print("fewer is improved, equal is unchanged")
setPulls(pulls({ {3}, {3}, {3}, {3}, {3}, {}, {}, {} }))
check("improved", rowFor(NS.WhatChanged("k"), 3).state, "improved")
setPulls(pulls({ {4}, {4}, {}, {}, {4}, {4}, {}, {} }))
check("unchanged", rowFor(NS.WhatChanged("k"), 4).state, "unchanged")

print("the biggest movement comes first")
-- A player reads the top row. It should be the one that moved most,
-- not whichever cause happened to be seen first.
setPulls(pulls({ {5}, {5}, {5}, {5}, {6}, {}, {}, {} }))
local res2 = NS.WhatChanged("k")
check("largest change first", res2.rows[1].id, 5)

print("windows are equal on both sides")
-- Comparing the last pull against everything before it makes one bad
-- pull look like a collapse. With 20 pulls and a window of 5, only
-- pulls 11-15 and 16-20 are read.
local many = {}
for i = 1, 20 do many[i] = pulls({ {} })[1] end
many[1].deaths = { { causeID = 9, spellName = "old", t = 1 } }
setPulls(many)
check("an ancient death is out of range", NS.WhatChanged("k", 5), nil)

print("no deaths at all is nothing to report")
setPulls(pulls({ {}, {}, {}, {}, {}, {}, {}, {} }))
check("silent rather than empty", NS.WhatChanged("k"), nil)

print(failed == 0 and "harness_whatchanged: all passed"
    or ("harness_whatchanged: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
