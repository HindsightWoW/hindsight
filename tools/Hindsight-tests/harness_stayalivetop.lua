-- harness_stayalivetop.lua
--
-- STAY ALIVE, DEEP DIVE (owner, Dec 27 evening):
--   * the top line stays one line: "hasn't killed you" is its own line
--     under it, in green, and the top line no longer says it
--   * "Your defensives" uses Focus's wording, "Was ready", each state with
--     a capital, and each row has its spell's icon (a shield when the
--     death saved none) left of its name
--   * the last hits show 5, the 5 nearest the death with the killing blow
--     last, then "Show 5 more"; each click shows 5 earlier ones, and the
--     button goes when every hit shows

local P = dofile("b_prelude.lua")
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain
local UI = NS.UI
local quiet = function() end
print = quiet; NS.Frame:Show(); print = P.realPrint
local content = UI.content

local function shownText(pat)
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text):find(pat, 1, true) then return w end
    end
end

HindsightCharDB.view = "deep"
print = quiet; NS.DemoToggle("tank"); print = P.realPrint
local MM = NS.MM
local realB, realDH = MM.BuildEncounterSummary, NS.CoachDeathHits
MM.BuildEncounterSummary = function(...)
    local s = realB(...)
    if type(s) == "table" then
        s.retired = { name = "Unworthy", pulls = 60 }
        local ds = s.lastPullDeaths
        local newest = ds and ds[#ds]
        if newest then
            newest.tools = {
                { name = "Obsidian Scales", sid = 363916, icon = 1394891, ready = true, external = false },
                { name = "Renewing Blaze", ready = true, external = false },
                { name = "Zephyr", remain = 46, external = true },
            }
        end
    end
    return s
end
local HITS = {}
for i = 1, 12 do
    HITS[i] = { name = "Hit " .. i, amt = 1000 * i, hp = 100000 - 5000 * i, before = 13 - i, ago = string.format("-%.1fs", 13 - i) }
end
NS.CoachDeathHits = function() return HITS end
UI.ddHitsFor, UI.ddHitsN = nil, nil

print("the top line, and its green line")
P.draw("SURVIVAL")
local dd = UI.ddDrawn or {}
local top = dd.top or {}
check("the top line no longer says 'hasn't killed you'", top.text and not top.text:find("hasn't killed", 1, true), top.text)
check("the top line is one line", top.fs and top.fs:GetNumLines() == 1, top.fs and top.fs:GetNumLines())
local g = shownText("Unworthy hasn't killed you in 60")
check("'hasn't killed you' is its own line", g and plain(g.__text) == "Unworthy hasn't killed you in 60 Mythic pulls."
    and top.good == plain(g.__text), g and plain(g.__text))
check("in green", g and g.__text:sub(1, 10) == T.hex(T.green, ""):sub(1, 10), g and g.__text)
check("under the top line", g and top.y and g.__y < top.y - 16 and top.bottom and top.bottom < g.__y, g and g.__y)

print("your defensives: Focus's wording, with its icon")
local rows = {}
for _, r in ipairs(dd.defs or {}) do rows[r.name] = r end
check("a ready defensive reads 'Was ready'", rows["Obsidian Scales"] and rows["Obsidian Scales"].what == "Was ready",
    rows["Obsidian Scales"] and rows["Obsidian Scales"].what)
check("and no row says 'ready' alone", (function()
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and plain(w.__text) == "ready" then return false end
    end
    return true end)())
check("on cooldown reads 'On cooldown'", rows["Zephyr"] and rows["Zephyr"].what == "On cooldown",
    rows["Zephyr"] and rows["Zephyr"].what)
local icons = {}
for _, w in ipairs(S.widgets) do
    if w.__shown and rawget(w, "hindsightDefIcon") then icons[w.hindsightDefIcon] = w end
end
local each = #(dd.defs or {}) > 0
for _, r in ipairs(dd.defs or {}) do
    local ic = icons[tostring(r.name)]
    if not ic or math.abs(ic.__y - r.y) > 10 then each = false end
end
check("each row has an icon beside its name", each, #(dd.defs or {}))
check("its own spell's icon when the death saved one", icons["Obsidian Scales"]
    and icons["Obsidian Scales"]:GetTexture() == 1394891, icons["Obsidian Scales"] and icons["Obsidian Scales"]:GetTexture())
check("a shield when it saved none", rows["Renewing Blaze"] and rows["Renewing Blaze"].shield == true)

print("the last hits: 5, then 'Show 5 more'")
local function names()
    local t = {}
    for _, h in ipairs((UI.ddDrawn or {}).hits or {}) do t[#t + 1] = h.name end
    return table.concat(t, ",")
end
check("5 shown, the nearest the death, the killing blow last", names() == "Hit 8,Hit 9,Hit 10,Hit 11,Hit 12", names())
check("the head counts what shows", shownText("THE LAST 5 HITS") ~= nil)
check("then 'Show 5 more'", dd.hitsMore == "Show 5 more" and shownText("Show 5 more") ~= nil, dd.hitsMore)
local function click(label)
    local fs = shownText(label)
    local b = fs and fs.__parent
    local fn = b and (b.scripts and b.scripts.OnClick or (b.GetScript and b:GetScript("OnClick")))
    if fn then print = quiet; fn(b); print = P.realPrint end
    P.draw("SURVIVAL")
    return fn ~= nil
end
check("a click shows 5 more", click("Show 5 more") and names() == "Hit 3,Hit 4,Hit 5,Hit 6,Hit 7,Hit 8,Hit 9,Hit 10,Hit 11,Hit 12",
    names())
check("then 'Show 2 more'", (UI.ddDrawn or {}).hitsMore == "Show 2 more", (UI.ddDrawn or {}).hitsMore)
click("Show 2 more")
check("every hit shows, and the button goes", #((UI.ddDrawn or {}).hits or {}) == 12
    and (UI.ddDrawn or {}).hitsMore == nil and not shownText(" more"), #((UI.ddDrawn or {}).hits or {}))
-- another death starts at 5 again
HITS = {}
for i = 1, 7 do HITS[i] = { name = "Other " .. i, amt = 500, hp = 90000, before = 8 - i } end
UI.ddHitsFor = nil
P.draw("SURVIVAL")
check("a new death starts at 5", #((UI.ddDrawn or {}).hits or {}) == 5 and (UI.ddDrawn or {}).hitsMore == "Show 2 more",
    (UI.ddDrawn or {}).hitsMore)

MM.BuildEncounterSummary, NS.CoachDeathHits = realB, realDH
UI.ddHitsFor, UI.ddHitsN = nil, nil
print = quiet; NS.DemoToggle("off"); print = P.realPrint
HindsightCharDB.view = "focus"
P.done("harness_stayalivetop")
