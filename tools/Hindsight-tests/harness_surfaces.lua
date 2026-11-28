-- harness_surfaces.lua
--
-- The three surfaces step, and every text colour stays legible on them.
--
-- The ladder ran L* 2.8 / 6.7 / 10.3 - steps of 4.0 and 3.5 - so panels
-- read as outlined regions rather than raised surfaces and every screen
-- looked like one flat sheet with hairlines drawn on it.
--
-- Contrast RATIO is the wrong tool for this and reported 1.08:1 for
-- both steps, which would have meant invisible. At these luminances the
-- +0.05 in that formula swamps the difference. L* is what tracks
-- perception in the dark, and it is what this harness checks.

local M = dofile("wowstub.lua")
local NS = M.mustLoad({ "Theme.lua" })
local T = NS.T or (NS.UI and NS.UI.T)

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-44s got %-10s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local function lin(v)
    if v <= 0.03928 then return v / 12.92 end
    return ((v + 0.055) / 1.055) ^ 2.4
end
local function Y(c) return 0.2126*lin(c[1]) + 0.7152*lin(c[2]) + 0.0722*lin(c[3]) end
local function Lstar(c)
    local t = Y(c)
    local f = (t > 0.008856) and t ^ (1/3) or (7.787 * t + 16/116)
    return 116 * f - 16
end
local function ratio(a, b)
    local la, lb = Y(a), Y(b)
    local hi, lo = math.max(la, lb), math.min(la, lb)
    return (hi + 0.05) / (lo + 0.05)
end
local function round1(x) return math.floor(x * 10 + 0.5) / 10 end

print("each surface is a visible step above the one below it")
-- Three L* is roughly where a large flat area stops being separable on
-- a dark screen. Four is the floor here so a panel edge does not depend
-- on its border being drawn.
local steps = {
    { "base to panel", Lstar(T.panel) - Lstar(T.bg) },
    { "panel to card", Lstar(T.card) - Lstar(T.panel) },
    { "card to border", Lstar(T.border) - Lstar(T.card) },
}
for _, s in ipairs(steps) do
    check(s[1] .. " steps far enough", round1(s[2]) >= 4.0, true)
end

print("and the ladder only ever goes up")
-- A surface darker than the one it sits on inverts the depth cue and
-- reads as a hole rather than a card.
check("base < panel < card < border",
    Lstar(T.bg) < Lstar(T.panel)
    and Lstar(T.panel) < Lstar(T.card)
    and Lstar(T.card) < Lstar(T.border), true)

print("every text colour clears AA on the raised surface")
-- The card is the brightest surface, so it is the hardest case for
-- text. Anything passing here passes on panel and base too.
local onCard = {
    { "text", T.text }, { "text2", T.text2 }, { "muted", T.muted },
    { "reference", T.reference }, { "mine", T.mine },
    { "success", T.success }, { "warning", T.warning },
    { "danger", T.danger },
}
for _, e in ipairs(onCard) do
    check(e[1] .. " reaches 4.5:1", ratio(e[2], T.card) >= 4.5, true)
end

print("clickable text is held to the same bar as body text")
-- T.action was T.violet at 3.45:1 - below what small text needs, and
-- it failed before the surfaces were stepped too (3.77:1). The accent
-- keeps every large-area job; this token is only for text a finger is
-- meant to land on.
check("action reaches 4.5:1", ratio(T.action, T.card) >= 4.5, true)
check("and is not the raw accent",
    (T.action[1] ~= T.violet[1]) or (T.action[3] ~= T.violet[3]), true)

print("the two data tokens stay apart on every surface")
-- Hue does the work at a glance; this is the value half, which is what
-- survives a bad monitor.
check("reference and mine differ in lightness",
    math.abs(Lstar(T.reference) - Lstar(T.mine)) > 20, true)

print(failed == 0 and "harness_surfaces: all passed"
    or ("harness_surfaces: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
