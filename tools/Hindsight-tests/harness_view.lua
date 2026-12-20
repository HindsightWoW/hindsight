-- harness_view.lua
--
-- Window, tabs and the switch (release 1, task 6).
--
--   - four rail rows over the five internal keys; Quick Wins lights for
--     EXECUTION and BUILD, with a sub-row for each
--   - a Focus / Deep dive switch in the header, saved per character
--     (HindsightCharDB.view); Focus is the default
--   - Deep dive draws the 1.10.4 tabs unchanged: the registered draws,
--     whatever was drawn before (harness_render runs in Deep dive too)
--   - Focus draws a tab's own screen once one is registered
--     (UI.focusDraws: Coach Summary since task 7; tasks 8 and 9 add
--     the others), and the Deep dive screen until then
--   - the minimap button opens Coach Summary
--   - every old slash command still runs

local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
local UI = NS.UI
local quiet = function() end
-- the window is open, as when a reader looks: the prelude leaves it
-- hidden, and a hidden window shows no text at all
print = quiet; NS.Frame:Show(); print = P.realPrint

-- what a reader sees: shown strings whose parents are all shown (P.screen
-- reads each string's own flag, so a pooled row under a hidden panel
-- would count)
local function visible(w)
    while w do
        if not w.__shown then return false end
        w = w.__parent
    end
    return true
end
local function screen()
    local t = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__text ~= "" and visible(w) then t[#t + 1] = P.plain(w.__text) end
    end
    return table.concat(t, "\n")
end
local function draw(tab) P.draw(tab); return screen() end

print("1. Focus is the default, and the choice is saved per character")
do
    HindsightCharDB.view = nil
    check("no choice saved: Focus", NS.ViewMode() == "focus")
    check("the switch is in the header, both sides", UI.viewSeg and UI.viewSeg.focus and UI.viewSeg.deep)
    check("labelled", UI.viewSeg.focus.txt.__text == "Focus" and UI.viewSeg.deep.txt.__text == "Deep dive")
    check("its parent is the window, not the rail", UI.viewSeg.deep.__parent == NS.Frame)
    print = quiet; UI.viewSeg.deep.scripts.OnClick(UI.viewSeg.deep); print = P.realPrint
    check("clicking Deep dive saves it", HindsightCharDB.view == "deep" and NS.ViewMode() == "deep")
    local on, off = UI.viewSeg.deep.txt.__tc, UI.viewSeg.focus.txt.__tc
    check("the chosen side reads lit", on and off and on[1] ~= off[1])
    print = quiet; UI.viewSeg.focus.scripts.OnClick(UI.viewSeg.focus); print = P.realPrint
    check("clicking Focus saves it", HindsightCharDB.view == "focus")
    HindsightCharDB.view = "nonsense"
    check("an unknown saved value reads as Focus", NS.ViewMode() == "focus")
end

print("2. the rail")
do
    -- in Deep dive, where the Casting and Talents sub-rows show (task 9:
    -- Focus hides them; harness_quickwins checks that side)
    HindsightCharDB.view = "deep"
    local rows = UI.tabButtons
    -- REWRITTEN in task 10c: a lit row is a rounded card now, not a violet
    -- bar; each row says whether it is lit (UI.PaintRail)
    local function lit(key) return rows[key] and rows[key].lit == true end
    print = quiet
    NS.SetTab("BUILD")
    check("BUILD: Quick Wins is lit", lit("row:EXECUTION"))
    check("BUILD: the Talents sub-row is lit, Casting is not", lit("sub:BUILD") and not lit("sub:EXECUTION"))
    NS.SetTab("EXECUTION")
    check("EXECUTION: Quick Wins and Casting are lit", lit("row:EXECUTION") and lit("sub:EXECUTION") and not lit("sub:BUILD"))
    rows["row:EXECUTION"].scripts.OnClick(rows["row:EXECUTION"])
    check("clicking Quick Wins keeps the one you were on", NS.activeTab == "EXECUTION")
    NS.SetTab("BUILD")
    rows["row:EXECUTION"].scripts.OnClick(rows["row:EXECUTION"])
    check("... BUILD too", NS.activeTab == "BUILD")
    rows["sub:EXECUTION"].scripts.OnClick(rows["sub:EXECUTION"])
    check("the Casting sub-row opens EXECUTION", NS.activeTab == "EXECUTION")
    rows["row:SURVIVAL"].scripts.OnClick(rows["row:SURVIVAL"])
    check("Stay Alive opens SURVIVAL", NS.activeTab == "SURVIVAL" and lit("row:SURVIVAL") and not lit("row:EXECUTION"))
    rows["row:OVERVIEW"].scripts.OnClick(rows["row:OVERVIEW"])
    check("Coach Summary opens OVERVIEW", NS.activeTab == "OVERVIEW" and lit("row:OVERVIEW"))
    print = P.realPrint
end

print("3. Deep dive draws the 1.10.4 tabs, whatever came before")
local KEYS = { "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }
do
    print = quiet; NS.DemoToggle("dps"); print = P.realPrint
    HindsightCharDB.view = "deep"
    local base = {}
    for _, k in ipairs(KEYS) do base[k] = draw(k) end
    local same = 0
    for _, a in ipairs(KEYS) do
        for _, b in ipairs(KEYS) do
            draw(a)
            if draw(b) == base[b] then same = same + 1 end
        end
    end
    local empty = 0
    for _, k in ipairs(KEYS) do if base[k] == "" then empty = empty + 1 end end
    check("every tab draws text (the window is open)", empty == 0, empty)
    check("every tab after every other: identical", same == #KEYS * #KEYS, same .. " of " .. #KEYS * #KEYS)
    -- the draw is the registered 1.10.4 one: a Focus screen registered
    -- for a key never reaches Deep dive (task 7 registered Coach Summary)
    check("Coach Summary has a Focus screen", UI.focusDraws.OVERVIEW ~= nil)
    check("Deep dive ignores it", draw("OVERVIEW") == base.OVERVIEW)

    print("4. Focus")
    HindsightCharDB.view = "focus"
    local real = UI.focusDraws.OVERVIEW
    local drewFocus = false
    UI.focusDraws.OVERVIEW = function(y) drewFocus = true; return y end
    P.draw("OVERVIEW")
    check("Focus draws the tab's own screen once there is one", drewFocus)
    UI.focusDraws.OVERVIEW = real
    check("Coach Summary in Focus is not the Deep dive screen", draw("OVERVIEW") ~= base.OVERVIEW)
    -- since task 10c every coaching tab has its own Focus screen, and
    -- Settings is one screen in both views (owner, Dec 20). The fallback
    -- stays for a tab without one, so it is tested by taking Coach
    -- Summary's away for a moment. Compared
    -- below the header: Focus's header (boss, difficulty, comparison) is
    -- on every tab in Focus by design (fix after task 7), so the window's
    -- whole text can no longer match Deep dive's
    local H = UI.header or {}
    local function body(tab)
        P.draw(tab)
        local t = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__text ~= "" and visible(w)
                and w ~= H.sub and w ~= H.focus then t[#t + 1] = P.plain(w.__text) end
        end
        return table.concat(t, "\n")
    end
    local own, coaching, settingsSame = 0, 0, false
    for _, k in ipairs(KEYS) do
        HindsightCharDB.view = "deep"
        local deep = body(k)
        HindsightCharDB.view = "focus"
        local focus = body(k)
        if k == "SETTINGS" then
            settingsSame = UI.focusDraws[k] ~= nil and UI.draws[k] == UI.focusDraws[k] and focus == deep and focus ~= ""
        else
            coaching = coaching + 1
            if UI.focusDraws[k] and focus ~= deep then own = own + 1 end
        end
    end
    check("every coaching tab has its own Focus screen, not Deep dive's", coaching == #KEYS - 1 and own == coaching,
        own .. " of " .. coaching)
    check("Settings is one screen in both views", settingsSame)
    local realOverview = UI.focusDraws.OVERVIEW
    UI.focusDraws.OVERVIEW = nil
    local fallback, others = 0, 0
    for _, k in ipairs(KEYS) do
        if not UI.focusDraws[k] then
            others = others + 1
            HindsightCharDB.view = "deep"
            local deep = body(k)
            HindsightCharDB.view = "focus"
            if body(k) == deep then fallback = fallback + 1 end
        end
    end
    UI.focusDraws.OVERVIEW = realOverview
    check("in Focus, every tab has Focus's header", (function()
        local n = 0
        for _, k in ipairs(KEYS) do P.draw(k); if H.focus and H.focus.__shown and not H.sub.__shown then n = n + 1 end end
        return n == #KEYS
    end)())
    check("a tab with no Focus screen draws the Deep dive one", others > 0 and fallback == others,
        fallback .. " of " .. others)
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

print("5. the minimap button opens Coach Summary")
do
    local f = io.open("Hindsight/Minimap.lua", "r"); local src = f:read("*a"); f:close()
    check("both clicks that pick a tab pick OVERVIEW", select(2, src:gsub('SetTabPublic%("OVERVIEW"%)', "")) == 2
        and not src:find('SetTabPublic%("EXECUTION"%)'))
    local btn
    for _, w in ipairs(S.widgets) do
        -- the only button that is dragged and clicked
        if w.__kind == "Button" and w.scripts.OnClick and w.scripts.OnDragStart and w.scripts.OnDragStop then
            btn = w
        end
    end
    check("the minimap button is found", btn ~= nil)
    if btn then
        print = quiet
        NS.SetTab("SURVIVAL")
        btn.scripts.OnClick(btn, "RightButton")
        print = P.realPrint
        check("right-click opens Coach Summary", NS.activeTab == "OVERVIEW", NS.activeTab)
    end
end

print("6. every old slash command still runs")
do
    local cmds = { "", "help", "?", "version", "ver", "def", "defensives", "minimap", "auto", "auto",
        "chat", "verify", "canon 100780", "replaces", "unfold", "equiv", "rotation", "rot", "treedump",
        "atlascheck", "treecheck", "talents", "icons", "draw", "debug", "format", "nodes", "encode",
        "refresh", "mmpark", "mmdebug", "recap", "deaths", "dm", "casts", "autolog", "how", "method",
        "scale 1", "prepprobe", "preprobe", "check", "mapids", "mechprobe", "demo", "demo off", "defcheck", "selftest" }
    local bad = {}
    for _, c in ipairs(cmds) do
        print = quiet
        local ok, err = pcall(SlashCmdList.HINDSIGHT, c)
        print = P.realPrint
        if not ok then bad[#bad + 1] = "/hind " .. c .. ": " .. tostring(err) end
    end
    check("all " .. #cmds .. " run without an error", #bad == 0, bad[1])
    print = quiet; pcall(SlashCmdList.HINDSIGHT, "demo off"); print = P.realPrint
end

P.done("harness_view")
