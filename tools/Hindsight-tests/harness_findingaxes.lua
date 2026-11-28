-- harness_findingaxes.lua
--
-- Confidence, comparability and data quality are three axes, not one.
--
-- They used to be collapsed into conf = "contextual", and the UI
-- rendered every contextual finding as "CONTEXTUAL - fight-dependent".
-- A live raid screenshot showed Void Volley carrying that label
-- directly above an action line reading "47% of the reference could
-- not be matched to abilities you can cast" - the label blaming the
-- encounter for a gap that was actually the addon failing to identify
-- half the reference. The label and its own explanation contradicted.
--
--   conf   how much evidence stands behind the observation
--   limit  why that evidence cannot be coached from, if it cannot
--
-- Strong evidence about an unfair comparison is not a strong
-- recommendation. It is not a recommendation.

local RANK = { high = 4, medium = 3, contextual = 2, low = 1 }

local function Label(p)
    if p.limit == "DATA_QUALITY" then return "CANNOT COMPARE" end
    if p.limit == "COMPARABILITY" then return "NOT A FAIR COMPARISON" end
    if p.conf == "contextual" then return "CONTEXTUAL - fight-dependent" end
    return string.upper(p.conf)
end

-- Mirrors the sample cap: a limited finding's action is already gone
-- and must not be rewritten into a lead.
local function CapBySample(p)
    local n = tonumber(p.samples) or 0
    if n > 0 and n < 5 and not p.limit then
        p.conf = "low"
        p.action = "Only " .. n .. " samples behind this - a lead."
    elseif n > 0 and n < 8 and p.conf == "high" then
        p.conf = "medium"
    end
    return p
end

local function Sort(list)
    table.sort(list, function(a, b)
        local al, bl = a.limit and 0 or 1, b.limit and 0 or 1
        if al ~= bl then return al > bl end
        if RANK[a.conf] ~= RANK[b.conf] then
            return RANK[a.conf] > RANK[b.conf]
        end
        return (a.weight or 0) > (b.weight or 0)
    end)
    return list
end

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %s %-50s got %-24s want %s",
        ok and "ok  " or "FAIL", label, tostring(got), tostring(want)))
end

print("the screenshot case: identity gap is not fight dependence")
local voidVolley = {
    area = "EXECUTION", conf = "medium", samples = 5,
    limit = "DATA_QUALITY",
    limitWhy = "47% of the reference could not be matched"
        .. " to abilities you can cast",
}
check("label names the real cause", Label(voidVolley), "CANNOT COMPARE")
check("does not blame the encounter",
    Label(voidVolley) == "CONTEXTUAL - fight-dependent", false)

print("a short pull is a comparability problem, not weak evidence")
local shortPull = {
    area = "EXECUTION", conf = "medium", samples = 15,
    limit = "COMPARABILITY",
    limitWhy = "your pull was mostly opener, which skews rates",
}
check("label", Label(shortPull), "NOT A FAIR COMPARISON")
-- 15 samples is strong evidence. The evidence was never the problem.
check("evidence strength untouched", shortPull.conf, "medium")

print("a genuinely fight-dependent finding keeps its old label")
check("label", Label({ conf = "contextual", samples = 9 }),
    "CONTEXTUAL - fight-dependent")

print("sample capping does not clobber a limited finding")
local limited = CapBySample({
    conf = "medium", samples = 3, limit = "DATA_QUALITY",
    limitWhy = "reference unmatched", action = nil,
})
check("conf not downgraded to low", limited.conf, "medium")
check("no lead action invented", limited.action, nil)

local thin = CapBySample({ conf = "medium", samples = 3 })
check("an unlimited thin finding still caps", thin.conf, "low")

print("limited findings never outrank coachable ones")
local list = Sort({
    { title = "unfair", conf = "high",   limit = "COMPARABILITY", weight = 200 },
    { title = "real",   conf = "low",    weight = 10 },
    { title = "unsure", conf = "medium", weight = 50 },
})
check("first is coachable", list[1].title, "unsure")
check("second is coachable", list[2].title, "real")
check("limited sinks to the bottom", list[3].title, "unfair")

print("confidence no longer spends the danger colour")
local PAL = { text = "TEXT", warning = "AMBER",
              voidblue = "BLUE", muted = "MUTED", danger = "RED" }
local function Colour(level)
    if level == "high" then return PAL.text end
    if level == "medium" then return PAL.warning end
    if level == "contextual" then return PAL.voidblue end
    return PAL.muted
end
check("high", Colour("high"), "TEXT")
check("medium", Colour("medium"), "AMBER")
check("low", Colour("low"), "MUTED")
for _, lv in ipairs({ "high", "medium", "low", "contextual" }) do
    if Colour(lv) == PAL.danger then
        print("  FAIL red used for confidence level " .. lv)
        failed = failed + 1
    end
end
check("red never used for evidence strength", true, true)


print("an entirely uncomparable area collapses to one note")
-- Three findings all limited for the identical reason is one fact
-- stated three times, and it crowds out the areas that WERE
-- comparable. Overview decides what deserves attention.
local function Collapse(out)
    local exec, limited, why = 0, 0, nil
    for _, p in ipairs(out) do
        if p.area == "EXECUTION" then
            exec = exec + 1
            if p.limit == "DATA_QUALITY" then
                limited = limited + 1
                why = why or p.limitWhy
            end
        end
    end
    if exec > 1 and limited == exec then
        local kept = {}
        for _, p in ipairs(out) do
            if p.area ~= "EXECUTION" then kept[#kept + 1] = p end
        end
        kept[#kept + 1] = { area = "EXECUTION", type = "DATA_QUALITY",
            conf = "low", limit = "DATA_QUALITY", limitWhy = why, weight = 0 }
        return kept
    end
    return out
end

local collapsed = Collapse({
    { area = "BUILD", conf = "high" },
    { area = "EXECUTION", conf = "medium", limit = "DATA_QUALITY",
      limitWhy = "47% unmatched" },
    { area = "EXECUTION", conf = "medium", limit = "DATA_QUALITY" },
    { area = "EXECUTION", conf = "low", limit = "DATA_QUALITY" },
    { area = "SURVIVAL", conf = "high" },
})
local execN = 0
for _, p in ipairs(collapsed) do
    if p.area == "EXECUTION" then execN = execN + 1 end
end
check("three limited rows become one", execN, 1)
check("build survives", collapsed[1].area, "BUILD")
check("total findings", #collapsed, 3)
for _, p in ipairs(collapsed) do
    if p.area == "EXECUTION" then
        check("the reason is carried over", p.limitWhy, "47% unmatched")
    end
end

print("a MIXED area does not collapse - real findings must survive")
-- The dangerous inverse: if even one execution finding is coachable,
-- collapsing would delete genuine coaching.
local mixed = Collapse({
    { area = "EXECUTION", conf = "high", weight = 90 },
    { area = "EXECUTION", conf = "medium", limit = "DATA_QUALITY" },
})
check("both kept", #mixed, 2)
check("the coachable one is still there", mixed[1].conf, "high")

print("a single limited finding is left alone")
local one = Collapse({ { area = "EXECUTION", conf = "medium",
                         limit = "DATA_QUALITY", limitWhy = "x" } })
check("not replaced", #one, 1)

print(failed == 0 and "harness_findingaxes: all passed"
    or ("harness_findingaxes: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
