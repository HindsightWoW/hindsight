-- harness_render.lua
--
-- Draw every tab after every other tab and require the render to be
-- IDENTICAL to that tab's baseline. "A tab's pixels must not depend on
-- which tab was drawn before it" is the whole contract of a widget
-- pool, and it is the one contract no harness checked: both bugs that
-- reached users after the 2026-09-04 gate went green - Survival's
-- cells drawn over Execution, an icon tile parked in a cell gutter
-- spelling "Masterm[icon]nd" - were pooled rows carrying state across
-- a checkout. Every guard so far tests functions; this one renders.
--
-- The model is not WoW. It is a bookkeeper: every frame, texture and
-- fontstring records what was set on it - text, anchors, size, colour,
-- scripts, shown - and unknown methods fall through to a no-op, the
-- same permissive posture as wowstub. What makes the comparison sound
-- is that the DRAW is deterministic: time is frozen, demo data is
-- synthesised from the shipped reference with no randomness, and the
-- string-width estimates below are functions of their inputs. Two
-- draws of the same tab over the same data must therefore write the
-- same state to the same widgets, and any widget that differs was
-- written by the PREVIOUS tab and never reclaimed.
--
-- What this cannot see: real font metrics, texture files, secure
-- frames, taint - anything that needs a client. It catches state, not
-- appearance. A row that leaks is caught; a row that is ugly is not.

local M = dofile("wowstub.lua")

-- Frozen clock. Demo synthesises "tonight" from time() and the recent
-- pulls table prints ages from it; a second boundary mid-harness would
-- flip "4m ago" to "5m ago" between two renders and report a leak that
-- is actually a wall clock.
local NOW = 1757000000
M.set("time", function() return NOW end)
M.set("date", function(fmt, t) return os.date(fmt or "%c", t or NOW) end)
M.set("GetTime", function() return 1000 end)
M.set("GetServerTime", function() return NOW end)

-- Harness output goes to the real stdout; the capture below takes the
-- global print for the ADDON's chat, and a harness that logs into its
-- own evidence jar reports nothing at all - which is how the first run
-- of this file printed a green nothing.
local emit = print
local failed = 0
local function fail(msg)
    failed = failed + 1
    emit("  FAIL " .. msg)
end
local function ok(msg) emit("  ok   " .. msg) end

-- Sections report independently. Every "if failed == 0 then ok(...)"
-- was reading the GLOBAL count, so one early failure silenced every
-- later section's verdict - during this session a planted leak made
-- the pairwise test fail, and the stale-widget check that also caught
-- it printed nothing at all, which reads as "did not run".
local function section()
    local mark = failed
    return function() return failed == mark end
end

-- ============================================================
-- The recording frame model
-- ============================================================

local R = { widgets = {}, byEvent = {}, nextId = 0, drawIdx = 0 }

-- Rough but deterministic text metrics. The absolute numbers do not
-- matter; only that the same text at the same size always measures the
-- same, so the y cursors that draws derive from them are reproducible.
local function plainText(t)
    local s = tostring(t or "")
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    s = s:gsub("|T.-|t", "#")
    return s
end
local function estWidth(text, size)
    return #plainText(text) * (size or 12) * 0.55
end

local Methods = {}
local function touch(w) w.__gen.touch = R.drawIdx end
local permissive -- forward: wowstub-style black hole for unknown calls

local function newWidget(kind, parent, name)
    R.nextId = R.nextId + 1
    local w = {
        __id = R.nextId, __kind = kind, __parent = parent,
        __shown = true, __points = {}, __pts = {}, __w = 0, __h = 0,
        __scripts = {}, __fontSize = 12, __alpha = 1, __scroll = 0,
        __gen = {}, __born = R.drawIdx,
        __name = name,
    }
    -- Strict, unlike wowstub: an unknown member is nil. The addon
    -- stores plain data ON its frames - content.divs, r.cells,
    -- f.scrollFade - and a metatable that answers every read with a
    -- callable turns "not yet created" into "a function", which broke
    -- Reset before the first draw. A missing METHOD now errors at the
    -- call site instead, which is exactly where a model gap should
    -- surface.
    setmetatable(w, { __index = Methods })
    R.widgets[#R.widgets + 1] = w
    if name then M.set(name, w) end
    return w
end

do
    local s
    s = setmetatable({}, {
        __call = function() return nil end,
        __index = function() return s end,
        __newindex = function() end,
    })
    permissive = s
end

-- ---- geometry -------------------------------------------------------
local function relSig(rel)
    if type(rel) == "table" and rawget(rel, "__id") then
        return "w" .. rel.__id
    end
    return tostring(rel)
end
function Methods.SetPoint(w, point, a, b, c, d)
    local e
    if type(a) == "number" then
        e = { point, "parent", point, a, b or 0 }
    elseif type(a) == "table" or type(a) == "string" then
        e = { point, relSig(a), type(b) == "string" and b or point,
              type(b) == "number" and b or (c or 0),
              type(b) == "number" and (c or 0) or (d or 0) }
    else
        e = { point, "parent", point, 0, 0 }
    end
    w.__points[#w.__points + 1] = table.concat({
        e[1], e[2], e[3],
        string.format("%.2f", e[4]), string.format("%.2f", e[5]) }, ",")
    -- STRUCTURED, ALONGSIDE THE STRING - NOT INSTEAD OF IT.
    --
    -- __points is a state signature: every idempotence baseline in this
    -- file compares it, so its format cannot change without
    -- invalidating all of them. Geometry needs the same information as
    -- numbers and a reference to the actual widget, so it gets its own
    -- list. Two representations of one fact is normally the defect this
    -- codebase warns about; here the string is deliberately lossy
    -- (relSig collapses a widget to an id) and the resolver needs what
    -- it dropped.
    w.__pts = w.__pts or {}
    w.__pts[#w.__pts + 1] = {
        point = e[1],
        rel = (type(a) == "table" and rawget(a, "__id")) and a or nil,
        relPoint = e[3], x = e[4], y = e[5],
    }
    w.__gen.points = R.drawIdx; touch(w)
end
function Methods.ClearAllPoints(w)
    w.__points = {}; w.__pts = {}; w.__gen.points = R.drawIdx
end
function Methods.SetAllPoints(w, target)
    w.__points = { "ALL:" .. relSig(target or w.__parent) }
    w.__pts = { { point = "ALL",
                  rel = (type(target) == "table" and rawget(target, "__id"))
                      and target or nil,
                  relPoint = "ALL", x = 0, y = 0 } }
end
function Methods.SetSize(w, x, y) w.__w, w.__h = x or 0, y or 0 end
function Methods.SetWidth(w, x) w.__w = x or 0 end
function Methods.SetHeight(w, y) w.__h = y or 0 end
function Methods.GetWidth(w) return w.__w end
function Methods.GetHeight(w) return w.__h end
function Methods.GetTop(w) return 0 end
function Methods.GetBottom(w) return 0 end
function Methods.GetLeft(w) return 0 end
function Methods.GetRight(w) return 0 end
function Methods.GetCenter(w) return 0, 0 end
function Methods.GetScale(w) return 1 end
function Methods.GetEffectiveScale(w) return 1 end
function Methods.SetScale(w) end

-- ---- visibility -----------------------------------------------------
function Methods.Show(w) w.__shown = true; touch(w) end
function Methods.Hide(w) w.__shown = false; touch(w) end
function Methods.SetShown(w, on) w.__shown = not not on; touch(w) end
function Methods.IsShown(w) return w.__shown end
function Methods.IsVisible(w)
    local p = w
    while p do
        if not p.__shown then return false end
        p = p.__parent
    end
    return true
end

-- ---- text -----------------------------------------------------------
function Methods.SetText(w, t)
    w.__text = t; w.__gen.text = R.drawIdx; touch(w)
end
function Methods.GetText(w) return w.__text end
function Methods.SetTextColor(w, r, g, b, a)
    w.__textColour = string.format("%.2f,%.2f,%.2f,%.2f",
        r or 1, g or 1, b or 1, a or 1)
end
function Methods.SetJustifyH(w, j) w.__justifyH = j end
function Methods.SetJustifyV(w, j) w.__justifyV = j end
function Methods.SetWordWrap(w, on) w.__wrap = not not on end
function Methods.SetNonSpaceWrap(w) end
function Methods.SetSpacing(w) end
function Methods.SetMaxLines(w) end
function Methods.SetIndentedWordWrap(w) end
function Methods.SetShadowColor(w) end
function Methods.SetShadowOffset(w) end
function Methods.SetFont(w, path, size, flags)
    w.__font, w.__fontSize, w.__fontFlags = path, size or 12, flags
    return true
end
function Methods.GetFont(w)
    return w.__font, w.__fontSize, w.__fontFlags
end
function Methods.SetFontObject(w) end
function Methods.GetStringWidth(w)
    return estWidth(w.__text, w.__fontSize)
end
function Methods.GetStringHeight(w)
    local wide = estWidth(w.__text, w.__fontSize)
    local room = (w.__w and w.__w > 0) and w.__w or math.huge
    local lines = math.max(1, math.ceil(wide / math.max(room, 40)))
    return lines * ((w.__fontSize or 12) + 4)
end
function Methods.GetNumLines(w) return 1 end

-- ---- texture --------------------------------------------------------
function Methods.SetTexture(w, t) w.__texture = tostring(t); touch(w) end
function Methods.SetColorTexture(w, r, g, b, a)
    w.__texture = string.format("colour:%.2f,%.2f,%.2f,%.2f",
        r or 0, g or 0, b or 0, a or 1)
    touch(w)
end
function Methods.SetVertexColor(w, r, g, b, a)
    w.__vertex = string.format("%.2f,%.2f,%.2f,%.2f",
        r or 1, g or 1, b or 1, a or 1)
end
function Methods.SetTexCoord(w) end
function Methods.SetDesaturated(w, on) w.__desat = not not on end
function Methods.SetBlendMode(w) end
function Methods.SetRotation(w) end
function Methods.SetGradient(w) end
function Methods.SetAtlas(w, a) w.__texture = "atlas:" .. tostring(a) end
function Methods.SetAlpha(w, a) w.__alpha = a or 1 end
function Methods.GetAlpha(w) return w.__alpha end
function Methods.SetSnapToPixelGrid(w) end
function Methods.SetTexelSnappingBias(w) end

-- ---- behaviour ------------------------------------------------------
function Methods.SetScript(w, k, fn)
    w.__scripts[k] = fn
    w.__gen["script:" .. k] = fn and R.drawIdx or nil
end
function Methods.GetScript(w, k) return w.__scripts[k] end
function Methods.HookScript(w, k, fn) w.__scripts[k] = fn end
function Methods.RegisterEvent(w, ev)
    R.byEvent[ev] = R.byEvent[ev] or {}
    R.byEvent[ev][w] = true
end
Methods.RegisterUnitEvent = Methods.RegisterEvent
function Methods.UnregisterEvent(w, ev)
    if R.byEvent[ev] then R.byEvent[ev][w] = nil end
end
function Methods.UnregisterAllEvents(w)
    for _, set in pairs(R.byEvent) do set[w] = nil end
end
function Methods.EnableMouse(w) end
function Methods.EnableMouseWheel(w) end
function Methods.RegisterForDrag(w) end
function Methods.RegisterForClicks(w) end
function Methods.SetMovable(w) end
function Methods.SetResizable(w) end
function Methods.SetClampedToScreen(w) end
function Methods.SetUserPlaced(w) end
function Methods.StartMoving(w) end
function Methods.StopMovingOrSizing(w) end
function Methods.SetFrameStrata(w) end
function Methods.SetFrameLevel(w) end
function Methods.GetFrameLevel(w) return 1 end
function Methods.SetToplevel(w) end
function Methods.SetClipsChildren(w) end
function Methods.SetHitRectInsets(w) end
function Methods.SetPropagateMouseClicks(w) end
function Methods.SetPropagateMouseMotion(w) end
function Methods.SetID(w, id) w.__wid = id end
function Methods.GetID(w) return w.__wid or 0 end
function Methods.GetName(w) return w.__name end
function Methods.GetObjectType(w) return w.__kind end
function Methods.GetParent(w) return w.__parent end
function Methods.SetParent(w, p) w.__parent = p end
function Methods.SetChecked(w, on) w.__checked = not not on end
function Methods.GetChecked(w) return w.__checked end
function Methods.SetValue(w, v) w.__value = v end
function Methods.GetValue(w) return w.__value or 0 end
function Methods.SetMinMaxValues(w) end
function Methods.SetObeyStepOnDrag(w) end
function Methods.SetValueStep(w) end
function Methods.SetAutoFocus(w) end
function Methods.SetFocus(w) end
function Methods.ClearFocus(w) end
function Methods.HighlightText(w) end
function Methods.SetCursorPosition(w) end
function Methods.SetMultiLine(w) end
-- A real EditBox method (the reference-build import box). The Monk demo
-- reaches that box, which the earlier demo never did on this stub.
function Methods.SetMaxLetters(w) end
function Methods.SetHighlightTexture(w) end
function Methods.SetNormalTexture(w) end
function Methods.SetPushedTexture(w) end
function Methods.SetDisabledTexture(w) end
function Methods.Click(w)
    if w.__scripts.OnClick then w.__scripts.OnClick(w, "LeftButton") end
end
function Methods.Disable(w) end
function Methods.Enable(w) end

-- ---- children -------------------------------------------------------
function Methods.CreateTexture(w, name, layer)
    return newWidget("Texture", w, name)
end
function Methods.CreateFontString(w, name, layer, template)
    return newWidget("FontString", w, name)
end
function Methods.CreateAnimationGroup(w)
    -- Never rendered, never compared.
    return newWidget("AnimationGroup", nil)
end
function Methods.CreateAnimation(w) return permissive end
function Methods.Play(w) end
function Methods.Stop(w) end
function Methods.SetLooping(w) end
function Methods.CreateLine(w) return newWidget("Line", w) end
function Methods.CreateMaskTexture(w) return newWidget("Mask", w) end

-- ---- scrolling ------------------------------------------------------
function Methods.SetScrollChild(w, c)
    w.__scrollChild = c
    -- The back-reference the geometry resolver needs. A scroll child is
    -- the one widget in the tree positioned by nothing: it has no
    -- anchors, because the scroll frame places it. Without this the
    -- chain dies at `content` and 79 of OVERVIEW's 98 strings resolve
    -- to nothing - which is how the first run of the collision check
    -- reported a confident zero on every tab.
    if type(c) == "table" and rawget(c, "__id") then c.__scrollParent = w end
end
function Methods.GetScrollChild(w) return w.__scrollChild end
function Methods.SetVerticalScroll(w, v) w.__scroll = v or 0 end
function Methods.GetVerticalScroll(w) return w.__scroll end
function Methods.SetHorizontalScroll(w) end

M.set("CreateFrame", function(kind, name, parent, template)
    return newWidget(kind or "Frame", parent, name)
end)

-- Frames the addon expects to find in the world.
local UIParent = newWidget("Frame", nil, "UIParent")
UIParent.__w, UIParent.__h = 2560, 1440
M.set("UIParent", UIParent)
M.set("GameTooltip", newWidget("GameTooltip", nil, "GameTooltip"))
M.set("UISpecialFrames", {})
M.set("tinsert", table.insert)
M.set("tremove", table.remove)
M.set("GetScreenWidth", function() return 2560 end)
M.set("GetScreenHeight", function() return 1440 end)
M.set("GetPhysicalScreenSize", function() return 2560, 1440 end)
M.set("InCombatLockdown", function() return false end)
M.set("GetAddOnMetadata", function() return "0.9.20" end)
M.set("C_AddOns", { GetAddOnMetadata = function() return "0.9.20" end })
M.set("UnitLevel", function() return 80 end)
M.set("GetMaxLevelForLatestExpansion", function() return 80 end)
M.set("UnitAffectingCombat", function() return false end)
M.set("IsInInstance", function() return false end)
M.set("GetInstanceInfo", function()
    return "Nowhere", "none", 0, "", 0, 0, false, 0, 0
end)

local function FireEvent(ev, ...)
    local set = R.byEvent[ev]
    if not set then return end
    -- Deterministic order: registration order is creation order.
    local frames = {}
    for w in pairs(set) do frames[#frames + 1] = w end
    table.sort(frames, function(a, b) return a.__id < b.__id end)
    for _, w in ipairs(frames) do
        local h = w.__scripts.OnEvent
        if h then h(w, ev, ...) end
    end
end

-- ============================================================
-- Load the addon exactly as the client would
-- ============================================================

-- Capture chat output. NS.Refresh catches a draw error, prints it and
-- renders a message instead of crashing - correct in the client, and
-- exactly the failure this harness must not swallow.
local chat = {}
M.set("print", function(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring((select(i, ...)))
    end
    chat[#chat + 1] = table.concat(parts, " ")
end)

-- The load list is the SHIPPED .toc, not a copy of it. A hardcoded
-- list here would go quietly stale the day UI.lua is split into files
-- - the harness would keep loading the monolith that no longer exists,
-- or worse, keep passing against half the addon. Reading the .toc
-- means the thing verified is the thing installed, which is the whole
-- posture of the release gate this harness runs under.
local TOC = {}
do
    local fh = assert(io.open("Hindsight/Hindsight.toc", "r"),
        "Hindsight.toc not found")
    for line in fh:lines() do
        line = line:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" and not line:find("^#") then
            -- WoW .toc paths may use backslashes; loadfile here needs
            -- forward slashes.
            TOC[#TOC + 1] = line:gsub("\\", "/")
        end
    end
    fh:close()
    assert(#TOC > 5, "suspiciously short .toc - parsed " .. #TOC .. " files")
end
local NS = M.mustLoad(TOC)

FireEvent("ADDON_LOADED", "Hindsight")
FireEvent("PLAYER_LOGIN")
FireEvent("PLAYER_ENTERING_WORLD", true, false)

assert(NS.Frame, "UI.lua did not export NS.Frame")
NS.Frame:Show()

-- UPDATED 1.10.3 (ruling 009, B7): "Pull by pull" and "What hit you
-- most" are shared T.Folds, folded by default. This file checks their
-- rows, so it opens both for every draw (the widget's own way in).
do
    local fo = NS.T.FoldOpen
    NS.T.FoldOpen = function(k, d)
        if k == "surv.pulls" or k == "surv.hityou" then return true end
        return fo(k, d)
    end
end

-- Demo data: a full synthetic pull built from the shipped reference,
-- the same thing /hind demo shows a new user. Deterministic by
-- construction - SynthPull derives everything from the profile and the
-- frozen clock.
-- The opener strip is collapsed by default and remembers its state in
-- the saved variables. Open it: its reference column is one of the
-- three sites that move a pooled row's icon tile, which is exactly the
-- leak class this harness exists to catch - collapsed, that path never
-- runs and a planted regression of the 2026-09-04 tile bug goes
-- undetected (verified by mutation).
HindsightCharDB.openerOpen = true
-- Release 1, task 6: every draw below is Deep dive, which must stay
-- 1.10.4's screens (harness_view checks Focus against it).
HindsightCharDB.view = "deep"

assert(type(NS.DemoOn) == "function", "Demo.lua did not export DemoOn")
NS.DemoOn("raid")
assert(NS.DemoActive and NS.DemoActive(), "demo mode did not engage")

-- ============================================================
-- Draw, snapshot, compare
-- ============================================================

local function drainErrors(context)
    for _, line in ipairs(chat) do
        if line:lower():find("error") then
            fail(context .. " printed: " .. line:sub(1, 160))
        end
    end
    chat = {}
end

local TABS = { "OVERVIEW", "BUILD", "EXECUTION", "SURVIVAL", "SETTINGS" }

local function draw(tab)
    R.drawIdx = R.drawIdx + 1
    NS.SetTabPublic(tab)
end

-- WHEN state was written matters as much as WHAT was written. Two
-- different predecessors can park the same handler shape - or the same
-- text - on the same pooled row, and a value comparison calls that
-- equal. The draw index cannot lie: a write is either "load" (before
-- any draw - permanent chrome), "current" (this tab wrote it, which is
-- the contract), or stale - stamped with whichever draw actually wrote
-- it, and two sequences that arrive via different predecessors stamp
-- different indices. The escaped-mutation that forced this: OnMouseUp
-- left uncleared was invisible to a presence check because every demo
-- tab contaminated the same rows.
local function genToken(w, key)
    local g = w.__gen[key]
    if not g or g == 0 then return "load" end
    if g == R.drawIdx then return "current" end
    return "stale:" .. g
end

-- Serialise everything a reader could see or click. Widgets that are
-- not visible collapse to one token: hidden state is allowed to be
-- stale, that is what a pool IS. The moment it shows, it must be
-- current.
local function stateOf(w)
    if not Methods.IsVisible(w) then return "hidden" end
    local scripts = {}
    for k in pairs(w.__scripts) do
        scripts[#scripts + 1] = k .. "@" .. genToken(w, "script:" .. k)
    end
    table.sort(scripts)
    return table.concat({
        w.__kind,
        tostring(w.__text) .. "@" .. genToken(w, "text"),
        "pts@" .. genToken(w, "points"),
        table.concat(w.__points, ";"),
        string.format("%.2f x %.2f", w.__w or 0, w.__h or 0),
        tostring(w.__texture), tostring(w.__vertex),
        tostring(w.__textColour), tostring(w.__justifyH),
        string.format("%.2f", w.__alpha or 1),
        tostring(w.__checked), tostring(w.__desat),
        table.concat(scripts, ","),
    }, "|")
end

-- Only what lives inside the addon window counts.
--
-- Settings.lua also builds a Blizzard interface-options panel, and its
-- widgets have no reason to be hidden in a model with no options
-- window to close them. They read "visible" on every tab, identically,
-- so they never differ and never fail - but they pad every snapshot
-- with rows that have nothing to do with the tab being drawn, and a
-- future always-visible frame that DOES vary would be indistinguishable
-- from them. The contract is about the content area, so the snapshot
-- is too.
local function inWindow(w)
    local p, hops = w, 0
    while p and hops < 64 do
        if p == NS.Frame then return true end
        p, hops = p.__parent, hops + 1
    end
    return false
end

local function snapshot()
    local snap = {}
    for _, w in ipairs(R.widgets) do
        if inWindow(w) then snap[w.__id] = stateOf(w) end
    end
    return snap
end

local function describe(w)
    local bits = { "#" .. w.__id, w.__kind }
    if w.__text and w.__text ~= "" then
        bits[#bits + 1] = '"' .. plainText(w.__text):sub(1, 60) .. '"'
    end
    local p = w.__parent
    if p and p.__text then
        bits[#bits + 1] = 'in "' .. plainText(p.__text):sub(1, 40) .. '"'
    end
    return table.concat(bits, " ")
end

-- Warm the pools: every tab twice, so lazy widgets exist and pool
-- sizes are at their high-water mark before any baseline is taken.
-- Without this, the first render of a tab CREATES widgets and the
-- second merely reuses them, and the comparison would report creation
-- as a difference.
for _ = 1, 2 do
    for _, tab in ipairs(TABS) do draw(tab) end
end
drainErrors("warm-up")

emit("every tab draws without error")
local cleanDraws = section()
for _, tab in ipairs(TABS) do
    draw(tab)
    drainErrors(tab)
end
if cleanDraws() then ok("all " .. #TABS .. " tabs drew clean") end

emit("a tab's render is independent of the tab drawn before it")
local widgetCount = #R.widgets
for _, X in ipairs(TABS) do
    -- Baseline: X arrived at from a fixed neutral predecessor.
    draw("OVERVIEW")
    draw(X)
    local base = snapshot()
    local leaks = 0
    for _, Y in ipairs(TABS) do
        draw(Y)
        draw(X)
        local now = snapshot()
        local shownDiff = {}
        for _, w in ipairs(R.widgets) do
            local a, b = base[w.__id], now[w.__id]
            if (a or b) and a ~= b and (a ~= "hidden" or b ~= "hidden") then
                shownDiff[#shownDiff + 1] = w
            end
        end
        if #shownDiff > 0 then
            leaks = leaks + #shownDiff
            fail(string.format("%s after %s: %d widget(s) differ from %s's baseline",
                X, Y, #shownDiff, X))
            for i = 1, math.min(3, #shownDiff) do
                local w = shownDiff[i]
                emit("         " .. describe(w))
                emit("           was: " .. tostring(base[w.__id]):sub(1, 140))
                emit("           now: " .. tostring(now[w.__id]):sub(1, 140))
            end
        end
    end
    if leaks == 0 then
        ok(X .. " renders identically after all " .. #TABS .. " predecessors")
    end
end
if #R.widgets > widgetCount then
    -- New widgets after warm-up means the warm-up did not reach the
    -- pool high-water mark and the comparison above ran on a moving
    -- population. Not a leak, but the harness must know its ground is
    -- stable, so say so rather than silently comparing less.
    emit(string.format("  note %d widgets created after warm-up (%d -> %d)",
        #R.widgets - widgetCount, widgetCount, #R.widgets))
end
drainErrors("pairwise pass")

emit("drawing a tab twice in a row changes nothing")
for _, tab in ipairs(TABS) do
    draw(tab)
    local first = snapshot()
    draw(tab)
    local second = snapshot()
    local diff = 0
    for id, s in pairs(first) do
        if second[id] ~= s then diff = diff + 1 end
    end
    if diff > 0 then
        fail(tab .. ": " .. diff .. " widget(s) changed on an identical redraw")
    else
        ok(tab .. " is idempotent")
    end
end
drainErrors("idempotence pass")

emit("nothing from the previous draw is left on screen")
-- The cross-tab comparison cannot see a leak that is CONSISTENT. A
-- widget the timeline shows and nobody ever hides sits at the same
-- place in every snapshot, so every tab matches its own baseline and
-- the pairwise test passes while cast ticks are ruled straight across
-- the talent tree. That is exactly what shipped in 0.9.22.
--
-- This is the stronger invariant: everything visible in the content
-- area was written by the draw you are looking at. Reset() hides the
-- pooled rows, the dividers and the panels precisely so that this
-- holds; anything drawing itself onto `content` outside those pools
-- has to be hidden there too, and this says so out loud.
--
-- Scoped to `content`, not the window: the rail, the wordmark, the
-- header and the demo tag are permanent chrome, written once at load
-- and legitimately untouched by any draw.
do
    local staleCheck = section()
    local content = NS.UI and NS.UI.content
    if not content then
        fail("NS.UI.content is not published - cannot check for stale widgets")
    else
        -- THE RULE: a widget parented DIRECTLY to `content` must be
        -- written by the draw that shows it, or be hidden.
        --
        -- Direct children of content are exactly what a draw creates
        -- and owns - pooled rows, dividers, panel fills, and the
        -- timeline's own checkboxes and ticks. Everything deeper is a
        -- decoration whose visibility is inherited from one of those,
        -- so a row's backdrop needs no rewrite to stay current.
        --
        -- Creation time is deliberately NOT part of this. The obvious
        -- exemption - "widgets built before the first draw are
        -- chrome" - is wrong here, because DemoOn triggers a full
        -- Refresh of its own, so the entire first render is born
        -- before the harness has counted a single draw. That version
        -- of this check exempted the very widgets it was written to
        -- catch and reported a clean run against a planted leak.

        for _, tab in ipairs(TABS) do
            draw(tab)
            local stale = {}
            for _, w in ipairs(R.widgets) do
                -- Widgets built at LOAD time (born before any draw)
                -- are the content area's own furniture - the scroll
                -- fades, the backdrop - and are legitimately shown
                -- once and left alone. The rule is about widgets a
                -- DRAW created: whoever draws it owns hiding it.
                if w.__parent == content and Methods.IsVisible(w)
                    and (w.__gen.touch or 0) < R.drawIdx then
                    stale[#stale + 1] = w
                end
            end
            if #stale > 0 then
                fail(string.format(
                    "%s: %d widget(s) visible but not written by this draw",
                    tab, #stale))
                for i = 1, math.min(3, #stale) do
                    local w = stale[i]
                    emit(string.format("         %s  parent=%s  tex=%s  born=%d touched=%d",
                        describe(w),
                        tostring(w.__parent and (w.__parent.__kind .. "#" .. w.__parent.__id)),
                        tostring(w.__texture), w.__born, w.__gen.touch or 0))
                end
            end
        end
        if staleCheck() then ok("no tab leaves a widget behind") end
    end
end

emit("every setting reads back what it writes")
-- Both halves of a setting row can be individually correct while
-- disagreeing with each other. The chat row shipped reading
-- `NS.ChatLevel()`, which MM_Core defines under `local NS = ROOT.MM` -
-- a different namespace from the one the UI files use. From a UI file
-- that name is nil, so the getter fell through to its own `or "quiet"`
-- default forever: the setting wrote correctly, the addon's verbosity
-- really changed, and the row showed Quiet on every draw. That is
-- indistinguishable from a control that does not work, and it is what
-- a user reported.
--
-- Only the ROUND TRIP is wrong, so the round trip is what is tested.
do
    local rowsCheck = section()
    local rows = NS.UI and NS.UI.__settingRows
    if not rows then
        fail("UI_Settings did not publish its rows")
    else
        for _, opt in ipairs(rows) do
            if not (opt.options and opt.set and opt.get) then
                fail((opt.title or "?") .. ": missing options, set or get")
            else
                for _, label in ipairs(opt.options) do
                    opt.set(label)
                    local back = opt.get()
                    if back ~= label then
                        fail(string.format("%s: set %q, getter says %q",
                            tostring(opt.title), tostring(label),
                            tostring(back)))
                    end
                end
            end
        end
        chat = {}
        if rowsCheck() then
            ok("all " .. #rows .. " settings round-trip")
        end
    end
end

emit("no escape sequences leaked into a displayed string")
-- A python patch wrote "\\194\\183" meaning a UTF-8 middle dot, and
-- PYTHON ate the escape: the file ended up with a control byte
-- followed by the literal text 94. Two screens shipped reading
-- "2026-09-14  <box>94<box>83  1 days old" and "ORACLE  <box>94<box>83
-- BOTH HERO TREES". The handoff warns about exactly this trap from the
-- other direction.
--
-- Cheap to check and impossible to eyeball across twelve files: a
-- control byte followed by digits is never intentional in this addon.
do
    local esc = section()
    for _, f in ipairs({ "UI.lua", "UI_Build.lua", "UI_Overview.lua",
                         "UI_Execution.lua", "UI_Settings.lua",
                         "UI_Survival.lua", "UI_Timeline.lua",
                         "Core.lua", "Theme.lua" }) do
        local raw = io.open("Hindsight/" .. f):read("*a")
        for a, b in raw:gmatch("()([%z\1-\8])") do
            local nxt = raw:sub(a + 1, a + 2)
            if nxt:match("^%d%d$") then
                fail(f .. " has a control byte followed by digits at "
                    .. a .. " - an eaten escape sequence")
            end
        end
    end
    if esc() then
        ok("no eaten escapes in any displayed string")
    end
end

emit("one vocabulary, not two")
-- A reviewer found the same two things named two ways across the UI:
-- the cast table headed YOURS and REFERENCE with a legend beneath it
-- reading "yours" and "theirs"; "field median" in a tooltip whose
-- other line said "you"; "the field" where every neighbouring line
-- said "reference players". None of it is wrong, and all of it makes
-- a reader work out that two words mean one thing.
--
-- "Dead time" was the worst of them: analyst language that reads, in
-- an addon which also reports deaths, like a claim about being dead.
do
    local vocab = section()
    local banned = {
        ["dead time"] = "say 'gap between casts'",
        ["field median"] = "say 'reference median'",
        ["line = theirs"] = "say 'line = reference'",
    }
    for _, f in ipairs({ "UI_Execution.lua", "UI_Build.lua",
                         "UI_Overview.lua", "UI.lua", "Core.lua" }) do
        local raw = io.open("Hindsight/" .. f):read("*a")
        local code = {}
        for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
            local cut = line:find("%-%-")
            code[#code + 1] = cut and line:sub(1, cut - 1) or line
        end
        code = table.concat(code, "\n"):lower()
        for term, fix in pairs(banned) do
            if code:find(term, 1, true) then
                fail(f .. " still says '" .. term .. "' - " .. fix)
            end
        end
    end
    if vocab() then
        ok("no analyst vocabulary in player-facing text")
    end
end

emit("the addon never promises a target dummy records")
-- A user reported "no data even after many pulls". The addon's own
-- first-run checklist said: "Pull something - a boss, a key, even a
-- target dummy." A dummy records NOTHING. Recording starts on
-- ENCOUNTER_START or CHALLENGE_MODE_START, which the game fires for a
-- boss encounter and for a key and for nothing else.
--
-- They were following the instructions. Asserted on the source of
-- every screen that tells a new player what to do, so the promise
-- cannot come back in a third place.
do
    local dummy = section()
    for _, f in ipairs({ "UI_Overview.lua", "UI_Execution.lua" }) do
        local raw = io.open("Hindsight/" .. f):read("*a")
        local code = {}
        for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
            local cut = line:find("%-%-")
            code[#code + 1] = cut and line:sub(1, cut - 1) or line
        end
        code = table.concat(code, "\n")
        -- The claim, not the words: "even a target dummy" as an
        -- invitation. The corrected text names dummies to say they do
        -- NOT record, so a bare mention is not the failure.
        if code:find("even a target dummy", 1, true) then
            fail(f .. " still invites a target dummy pull")
        end
        -- REWRITTEN (cleanup 2, owner, Dec 27): UI_Overview's "not
        -- recorded" line was in GETTING STARTED, which no path drew after
        -- cleanup 1 and which went in cleanup 2. The invitation check above
        -- still runs on both files; the Casting page still says it.
        if f == "UI_Execution.lua" and not code:find("not recorded", 1, true) then
            fail(f .. " does not say what is not recorded")
        end
    end
    if dummy() then
        ok("no screen promises a dummy will record")
    end
end

emit("every stored setting state is reachable from the screen")
-- The popup store has had four modes since it was written - all,
-- smart, wipes, off - and "smart" is the DEFAULT. The screen offered
-- three and let smart fall through to "Wipes only", which is false:
-- smart also shows the card on a kill and on a new deathless streak.
--
-- Worse than a wrong label. With no Smart button the first click on
-- that row moved every new user off the default permanently, with no
-- way back.
do
    local sv = section()
    for _, opt in ipairs((NS.UI and NS.UI.__settingRows) or {}) do
        if opt.title == "Pull summary popup" then
            local seen = {}
            for _, o in ipairs(opt.options or {}) do seen[o] = true end
            if not seen["Smart"] then
                fail("the popup default 'Smart' is not offered")
            end
            -- Round trip: every option must set a state the getter
            -- reports back as that same option, or a click silently
            -- lands somewhere else.
            for _, o in ipairs(opt.options or {}) do
                opt.set(o)
                if opt.get() ~= o then
                    fail("popup '" .. o .. "' reads back as '"
                        .. tostring(opt.get()) .. "'")
                end
            end
        end
    end
    if sv() then
        ok("popup states round trip, including the default")
    end
end

emit("settings are grouped, and say what the log setting is not")
-- Five unrelated switches sat in one undifferentiated table under a
-- single SETTING / CURRENT header, in the order they happened to be
-- written. A player looking for "stop it talking in chat" had to read
-- all five to find out which one that was.
--
-- And the combat-log row named a file without saying what it was for.
-- A player reported "my combat log is on and working, but Hindsight
-- tells me nothing recorded" - entirely reasonable, since the setting
-- lives in Hindsight's panel and names a file, so the file looks like
-- the input. Hindsight never reads it.
do
    local sg = section()
    local rows = (NS.UI and NS.UI.__settingRows) or {}
    -- UPDATED task 10c: the one Settings screen has no group headings; it
    -- groups by order. What Hindsight says (chat, popup) comes first, then
    -- where the window lives (ready check, minimap), then recording, so no
    -- setting sits among the wrong ones.
    NS.activeTab = "SETTINGS"
    pcall(NS.RefreshInner)
    local FSp = NS.UI and NS.UI.settingsParts
    local drawn = {}
    for _, r in ipairs((FSp and FSp.rows) or {}) do
        if r.title.__shown and (r.title.__text or "") ~= "" then
            drawn[#drawn + 1] = (r.title.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
    end
    -- UPDATED task 14: a fourth group, what you are compared with (its one
    -- setting, asked for by the task), last
    local GROUP = { ["Chat messages"] = 1, ["Pull summary popup"] = 1, ["Open on a ready check"] = 2,
                    ["Minimap button"] = 2, ["Automatic combat logging"] = 3,
                    ["Compare Heroic and Normal pulls with Mythic top players"] = 4 }
    local last, groups = 0, 0
    for _, t in ipairs(drawn) do
        local g = GROUP[t]
        if not g then fail("a setting no group holds: " .. t)
        elseif g < last then fail(t .. " sits among the wrong settings")
        elseif g > last then groups = groups + 1; last = g end
    end
    if #drawn ~= #rows or groups ~= 4 then
        fail("settings are not grouped (" .. groups .. " groups, " .. #drawn .. " of " .. #rows .. " drawn)")
    end
    for _, opt in ipairs(rows) do
        if opt.title == "Automatic combat logging" then
            local d = tostring(opt.detail or "")
            if not d:find("does not read", 1, true) then
                fail("the combat log row still implies it is the input")
            end
            if not d:find("Warcraft Logs", 1, true) then
                fail("and does not say what the file is actually for")
            end
        end
    end
    if sg() then
        ok("grouped, and the log setting says what it is not")
    end
end

emit("both settings surfaces read one definition")
-- The Blizzard panel used to hand-build three controls, two of which
-- ALSO lived in UI.__settingRows and were maintained separately. Two
-- definitions of one setting are two settings: the wording had already
-- drifted apart, and nothing stopped the behaviour drifting next. A
-- third setting - open on a ready check - existed ONLY on that panel,
-- so a player who never opened Interface > AddOns could not reach it.
--
-- Comments stripped: this file's own note names the settings it is
-- checking are absent, and four assertions elsewhere have already
-- failed against correct code by matching prose.
do
    local dup = section()
    local raw = io.open("Hindsight/Settings.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")

    if not code:find("__settingRows", 1, true) then
        fail("the Blizzard panel does not read the shared definitions")
    end
    for _, opt in ipairs((NS.UI and NS.UI.__settingRows) or {}) do
        -- A hand-built control carrying a row's exact title is the
        -- duplication coming back.
        if code:find('AddCheck("' .. opt.title, 1, true) then
            fail(opt.title .. " is defined twice")
        end
    end
    if dup() then
        ok("no setting is defined on only one surface")
    end
end

emit("demo mode says so on screen")
-- Demo replaces the pull, the deaths, the session and the history with
-- invented data. Demo.lua has claimed since it was written that a
-- banner says so the whole time; no banner existed, and the tab that
-- shows synthetic deaths names the player's real boss at the top. The
-- marker is the only thing standing between a preview and a false
-- account of someone's night, so it is asserted rather than trusted.
do
    local function visibleTextMatching(pat)
        for _, w in ipairs(R.widgets) do
            if w.__kind == "FontString" and Methods.IsVisible(w)
                and plainText(w.__text or ""):upper():find(pat, 1, true) then
                return true
            end
        end
        return false
    end

    local demoCheck = section()
    for _, tab in ipairs(TABS) do
        draw(tab)
        if not visibleTextMatching("DEMO DATA") then
            fail(tab .. ": demo mode is on and nothing on screen says so")
        end
    end
    if demoCheck() then ok("every tab marks demo data") end

    -- And it must go away again, or the marker means nothing.
    NS.DemoOff()
    local leaked = false
    for _, tab in ipairs(TABS) do
        draw(tab)
        if visibleTextMatching("DEMO DATA") then leaked = true end
    end
    if leaked then
        fail("the demo marker survived /hind demo off")
    else
        ok("the marker clears when demo is off")
    end
    NS.DemoOn("raid")
    chat = {}
end

-- ---- geometry: where things actually land -----------------------------
--
-- WHY THIS EXISTS. This harness's own header says it "catches state,
-- not appearance", and GetTop/GetLeft return 0 by design. That made one
-- whole bug class invisible: two things drawn in the same place. The
-- pool leaks it already catches are things drawn on the WRONG tab; a
-- collision is two things on the RIGHT tab at the same coordinates, and
-- no amount of state comparison sees it because both writes are
-- correct on their own.
--
-- Live screenshots had at least two: a finding sub-line printed across
-- "YOUR UNIQUE CHOICES" on BUILD, and three strings sharing two cells
-- in the death table. Both were found by a person looking at a picture,
-- which does not scale and does not run in CI.
--
-- WHAT THIS IS NOT. It is not WoW's layout engine. Font metrics are
-- estimated, so every number here carries error, and the assertion
-- below is tuned to demand a LOT of overlap before it speaks. It will
-- miss near-misses. It is built to catch the case where two strings are
-- substantially on top of each other, because that is the case that
-- reaches a screenshot.
--
-- Methods.GetTop and friends are deliberately left returning 0. The
-- addon reads them (UI.lua divides by scale with them), so making them
-- real would change what the addon computes under the harness and
-- invalidate the baselines above. The resolver is a separate reader of
-- the same anchors.

local X_PAD = 0     -- FontStrings anchor to their text box exactly
local resolving = {}

-- A widget's own size, falling back to an estimate for text that was
-- never given an explicit width.
local function ownSize(w)
    local width, height = w.__w or 0, w.__h or 0
    if w.__kind == "FontString" then
        if width <= 0 then
            width = estWidth(w.__text or "", w.__fontSize)
        end
        if height <= 0 then height = (w.__fontSize or 12) + 4 end
    end
    return width, height
end

-- Absolute rect as { l, r, t, b } in WoW's convention: y increases
-- upward, so t >= b. nil when the widget is not positioned at all,
-- which is most textures and any pooled widget between draws.
local rectOf
local function anchorXY(rel, relPoint)
    local r = rectOf(rel)
    if not r then return nil end
    local cx = (r.l + r.r) / 2
    local cy = (r.t + r.b) / 2
    local map = {
        TOPLEFT     = { r.l, r.t }, TOP    = { cx,  r.t },
        TOPRIGHT    = { r.r, r.t }, LEFT   = { r.l, cy  },
        CENTER      = { cx,  cy  }, RIGHT  = { r.r, cy  },
        BOTTOMLEFT  = { r.l, r.b }, BOTTOM = { cx,  r.b },
        BOTTOMRIGHT = { r.r, r.b },
    }
    local m = map[relPoint or "TOPLEFT"]
    if not m then return nil end
    return m[1], m[2]
end

function rectOf(w)
    if type(w) ~= "table" or not rawget(w, "__id") then return nil end
    if w.__rect ~= nil then
        if w.__rect == false then return nil end
        return w.__rect
    end
    -- A cycle in the anchor graph is a bug in the addon, but it must
    -- not hang the harness.
    if resolving[w.__id] then return nil end
    resolving[w.__id] = true

    local out = nil
    local pts = w.__pts or {}
    if #pts == 0 then
        if w.__scrollParent then
            -- Anchorless by design. Its top-left is the scroll frame's,
            -- moved down by however far the view is scrolled.
            local pr = rectOf(w.__scrollParent)
            if pr then
                local ww, hh = ownSize(w)
                local top = pr.t + (w.__scrollParent.__scroll or 0)
                out = { l = pr.l, r = pr.l + math.max(ww, pr.r - pr.l),
                        t = top, b = top - math.max(hh, pr.t - pr.b) }
            end
        elseif w.__parent == nil then
            -- The root frame is the only other thing allowed to float:
            -- give it an origin so the tree below it can resolve.
            local ww, hh = ownSize(w)
            out = { l = 0, r = ww, t = 0, b = -hh }
        end
    elseif pts[1].point == "ALL" then
        out = rectOf(pts[1].rel or w.__parent)
        if out then out = { l = out.l, r = out.r, t = out.t, b = out.b } end
    else
        local ww, hh = ownSize(w)
        local L, R, T, B
        for _, pt in ipairs(pts) do
            local ax, ay = anchorXY(pt.rel or w.__parent, pt.relPoint)
            if ax then
                local px, py = ax + (pt.x or 0), ay + (pt.y or 0)
                local p = pt.point or "TOPLEFT"
                if p:find("LEFT") then L = L or px end
                if p:find("RIGHT") then R = R or px end
                if p:find("TOP") then T = T or py end
                if p:find("BOTTOM") then B = B or py end
                if p == "CENTER" then
                    L = L or (px - ww / 2); R = R or (px + ww / 2)
                    T = T or (py + hh / 2); B = B or (py - hh / 2)
                end
                if p == "TOP" or p == "BOTTOM" then
                    L = L or (px - ww / 2); R = R or (px + ww / 2)
                end
                if p == "LEFT" or p == "RIGHT" then
                    T = T or (py + hh / 2); B = B or (py - hh / 2)
                end
            end
        end
        if L or R or T or B then
            -- Fill in whichever edge the anchors did not pin, from the
            -- widget's own size. Two opposing anchors (LEFT and RIGHT)
            -- win over SetWidth, which is what WoW does.
            if not L and R then L = R - ww elseif L and not R then R = L + ww end
            if not T and B then T = B + hh elseif T and not B then B = T - hh end
            if L and R and T and B then
                out = { l = L + X_PAD, r = R - X_PAD, t = T, b = B }
            end
        end
    end
    resolving[w.__id] = nil
    w.__rect = out or false
    return out
end

-- Rects are cached per draw; a new draw moves everything.
local function clearRects()
    for _, w in ipairs(R.widgets) do w.__rect = nil end
end

-- THE BOX IS NOT THE GLYPHS, and for a collision only the glyphs
-- matter.
--
-- The first run of this check reported "Session" overprinting
-- "3 pulls · 1:17 break · 82% fighting" on OVERVIEW at 63% overlap.
-- That row is the one UI_Overview already fixed by shortening the text,
-- and the fix held: the word "Session" is about fifty pixels wide. What
-- overlapped was its BOX - r.left is given SetWidth(ColW - 100), so a
-- five-letter label claims 234px of a 334px column. Measuring boxes
-- would have had this check crying wolf about every left/right row in
-- the addon, which is most of them.
--
-- So narrow to the estimated text extent and place it inside the box
-- by its justification. And when the text is wider than its box it
-- WRAPS rather than overflowing, which grows it downward instead - the
-- case that put three strings into two cells in the death table.
local function glyphRect(w)
    local r = rectOf(w)
    if not r or w.__kind ~= "FontString" then return r end
    local bw = r.r - r.l
    local tw = estWidth(w.__text or "", w.__fontSize)
    if bw <= 0 then return r end
    -- WRAPPING IS ONLY A QUESTION WHEN A WIDTH WAS SET.
    --
    -- The first version compared the estimated text width against the
    -- box width - but for a FontString with no SetWidth the box width
    -- IS that same estimate, arrived at through one float addition and
    -- one subtraction. So `tw > bw` was comparing a number to itself
    -- plus rounding error, and on the wrong side of it a single line
    -- reported as two: "OVERVIEW" grew 16px downward into "What to
    -- focus on", and the check then flagged the sidebar - identically,
    -- on all five tabs - as four collisions in permanent chrome that
    -- has looked correct in every screenshot ever taken of it.
    --
    -- If no width was set the text cannot wrap, by construction. Only
    -- an explicit __w gives the comparison two independent sides.
    local lines = 1
    if (w.__w or 0) > 0 and tw > bw then
        lines = math.ceil(tw / bw)
        tw = bw
    end
    local lh = (w.__fontSize or 12) + 4
    local h = lines * lh
    local l, rr = r.l, r.l + tw
    local j = w.__justifyH or "CENTER"
    if j == "RIGHT" then
        l, rr = r.r - tw, r.r
    elseif j == "CENTER" then
        local cx = (r.l + r.r) / 2
        l, rr = cx - tw / 2, cx + tw / 2
    end
    -- Wrapped text grows DOWN from the top of its box. A single line
    -- keeps the box's own vertical extent, which the row already sized.
    local t = r.t
    local b = (lines > 1) and (t - h) or r.b
    return { l = l, r = rr, t = t, b = b }
end

local function overlap(a, b)
    local dx = math.min(a.r, b.r) - math.max(a.l, b.l)
    local dy = math.min(a.t, b.t) - math.max(a.b, b.b)
    if dx <= 0 or dy <= 0 then return 0, 0, 0 end
    local areaA = (a.r - a.l) * (a.t - a.b)
    local areaB = (b.r - b.l) * (b.t - b.b)
    local small = math.min(areaA, areaB)
    if small <= 0 then return 0, 0, 0 end
    return (dx * dy) / small, dx, dy
end

-- Is `a` an ancestor of `b`? A label inside its own row overlaps it by
-- construction and is not a collision.
local function related(a, b)
    local p = b
    while p do if p == a then return true end p = p.__parent end
    p = a
    while p do if p == b then return true end p = p.__parent end
    return false
end

emit("the tiles and the pull table count the same pulls")
-- THE SIXTH CONSUMER.
--
-- harness_pullmerge already proves the difficulty merge is correct, and
-- its own note lists the five callers that were doing encounters[key]
-- against a key that no longer names a bucket. All five went blank, so
-- all five got found.
--
-- PULL BY PULL was a sixth, and it failed differently: instead of
-- looking the key up it walked pairs(hist.encounters) and broke on the
-- first name CONTAINING the selection. That never goes blank. It
-- returns an arbitrary difficulty bucket, so the table quietly listed
-- one bucket's pulls under the merged record's counts - 17 PULLS and
-- 11 DEATHS above a table of six pulls and three deaths - and numbered
-- its rows by index into the bucket, so "Pull 6" was not the sixth
-- pull of the night.
--
-- pullmerge cannot catch that: it deliberately loads only Core and
-- MM_Analysis, because pulling in the UI needs this file's scaffolding.
-- So the assertion belongs here, where a tab can actually be drawn.
--
-- The property, stated once: the highest "Pull N" the table draws must
-- equal the number of pulls the merge returned. Anything reading a
-- single bucket fails it, whichever bucket pairs happens to hand over.
do
    local savedHist = NS.MM and NS.MM.Hist
    local savedSel = NS.SelectedEncounter
    local savedDemo = true

    -- Demo replaces history wholesale, so it has to be off for this.
    NS.DemoOff()

    -- Two buckets for one boss, interleaved in time so a merge that
    -- concatenates without sorting is also caught, plus a third
    -- encounter whose id starts with the same digits and whose NAME
    -- contains the selection - the two ways the old lookup went wrong.
    local history = {
        encounters = {
            ["3497-14"] = { name = "The Lost Explorers", pulls = {
                { ts = 100, date = "2026-09-14 20:01", duration = 80,
                  success = false, deaths = {}, groupDeaths = {} },
                { ts = 300, date = "2026-09-14 20:09", duration = 95,
                  success = false, deaths = {}, groupDeaths = {} },
            } },
            ["3497-16"] = { name = "The Lost Explorers", pulls = {
                { ts = 200, date = "2026-09-14 20:05", duration = 60,
                  success = false, deaths = {}, groupDeaths = {} },
                { ts = 400, date = "2026-09-14 20:14", duration = 210,
                  success = true,  deaths = {}, groupDeaths = {} },
            } },
            ["34970-16"] = { name = "The Lost Explorers Reprise", pulls = {
                { ts = 500, date = "2026-09-14 20:20", duration = 30,
                  success = true, deaths = {}, groupDeaths = {} },
            } },
        },
        runs = {},
    }
    NS.MM = NS.MM or {}
    NS.MM.Hist = function() return history end
    NS.SelectedEncounter = function()
        return { id = 3497, name = "The Lost Explorers", kind = "raid" }
    end

    local mergeCheck = section()
    -- UPDATED 1.10.3 (judge section 13, D3): Survival counts only the
    -- selected pull's difficulty. The selected pull is pinned to Mythic
    -- (16), so the merge holds 3497-16's two pulls (ts 200 and 400, still
    -- sorted), never 3497-14's, nor the 34970 name-alike. Was 4 (every
    -- difficulty merged).
    local savedSP = NS.SelectedPull
    NS.SelectedPull = function() return { difficultyID = 16, encounterID = 3497 } end
    local _, merged = NS.SelectedDeathKey()
    local expected = merged and #merged.pulls or 0
    if expected ~= 2 or merged.pulls[1].ts ~= 200 or merged.pulls[2].ts ~= 400 then
        fail("the merge itself is wrong here, so the render assertion "
            .. "below would be measuring the wrong thing (got "
            .. tostring(expected) .. " pulls, want 2)")
    else
        -- UPDATED the Deep dive cleanup (owner, Dec 26): PULL BY PULL moved to
        -- Coach Summary's "Every pull, newest first"; Stay Alive's top line
        -- counts the pulls. Same check: both read the same two pulls.
        draw("SURVIVAL")
        local tileN
        for _, w in ipairs(R.widgets) do
            if w.__kind == "FontString" and Methods.IsVisible(w) then
                tileN = tileN or tonumber(plainText(w.__text or ""):match("^%d+ deaths? in (%d+) [^.]*pulls?"))
            end
        end
        if tileN ~= expected then
            fail("Stay Alive's top line counted " .. tostring(tileN) .. " pulls, want " .. expected)
        end
        draw("OVERVIEW")
        local highest, rows = 0, 0
        for _, w in ipairs(R.widgets) do
            if w.__kind == "FontString" and Methods.IsVisible(w) then
                local n = plainText(w.__text or ""):match("^Pull (%d+)$")
                if n then
                    rows = rows + 1
                    if tonumber(n) > highest then highest = tonumber(n) end
                end
            end
        end
        if rows == 0 then
            fail("PULL BY PULL drew no rows for a boss with two Mythic "
                .. "recorded pulls")
        elseif highest ~= expected then
            fail(string.format(
                "the tiles counted %d pulls and the table's highest row "
                .. "is Pull %d - one of them is reading a single "
                .. "difficulty bucket", expected, highest))
        else
            ok(string.format("Stay Alive and Every pull both count %d pulls",
                expected))
        end
    end
    if mergeCheck() then ok("no cross-match on a name that contains the "
        .. "selection") end

    -- Put the world back. Everything after this expects demo data, and
    -- a harness that leaves state behind is the class of bug this file
    -- exists to catch.
    if savedHist then NS.MM.Hist = savedHist end
    NS.SelectedEncounter = savedSel
    NS.SelectedPull = savedSP
    if savedDemo then NS.DemoOn("raid") end
    chat = {}
end

emit("no screen counts to a position that does not exist")
-- Ordinals are 1-based everywhere a player can see them, and an
-- off-by-one in one reads as a rendering fault rather than as an
-- off-by-one. The opener headline computed firstDiff - 1 with no floor,
-- so a divergence on the very first cast printed "Your opener matches
-- through position 0" above a table that was working correctly.
--
-- WHAT THIS DOES AND DOES NOT PROVE. It is a guard, not a proof of that
-- fix: the demo pull diverges at position 6, so the firstDiff == 1
-- branch is never entered here and a regression in it would pass. What
-- the guard does own is the general property - no tab may render a
-- zeroth anything - which is cheap, applies to every ordinal added
-- later, and would have caught this one the moment any fixture
-- diverged on the first cast.
do
    local zeroCheck = section()
    local ORDINALS = { "position 0", "Pull 0", "pull 0", "row 0", "slot 0" }
    for _, tab in ipairs(TABS) do
        draw(tab)
        for _, w in ipairs(R.widgets) do
            if w.__kind == "FontString" and Methods.IsVisible(w) then
                local t = plainText(w.__text or "")
                for _, bad in ipairs(ORDINALS) do
                    if t:find(bad, 1, true) then
                        fail(tab .. ': counts from zero - "' .. t .. '"')
                    end
                end
            end
        end
    end
    if zeroCheck() then ok("no tab renders a zeroth position") end
end

emit("the band track means the same thing on every row")
-- SetField maps the field's p10..p90 onto the middle two fifths of the
-- track, so a marker's distance from the band reads identically whatever
-- the row's absolute numbers are. That is the whole reason it replaces a
-- shared-maximum bar, and it is all mapping arithmetic - an inverted
-- term or a missing clamp puts "you" on the wrong side of the field and
-- draws a confidently backwards picture.
--
-- It lives here rather than in harness_refrare because wowstub answers
-- unknown members with a permissive table whose __newindex discards
-- writes, so a texture cannot be instrumented there. This file models
-- widgets strictly and records every anchor.
do
    local fieldCheck = section()
    local T = NS.T
    local bar = T.Bar(R.root or UIParent, 200, 8)
    bar.SetSize(bar, 200, 8)
    local function markerX(mine, p10, p50, p90)
        bar:SetField(mine, p10, p50, p90)
        local pts = bar.you.__pts
        return pts and pts[#pts] and pts[#pts].x or nil
    end
    -- A tight field: 4.0 to 4.4. The band occupies 60..140 of 200.
    local lo  = markerX(1.0, 4.0, 4.2, 4.4)
    local mid = markerX(4.2, 4.0, 4.2, 4.4)
    local hi  = markerX(9.0, 4.0, 4.2, 4.4)
    if not (lo and mid and hi) then
        fail("SetField recorded no anchor for the marker")
    else
        if not (lo < 60) then
            fail(string.format("below the field drew inside or right of "
                .. "the band (x=%.1f, band starts at 60)", lo))
        end
        if not (mid > 60 and mid < 140) then
            fail(string.format("the field's own median drew outside its "
                .. "own band (x=%.1f)", mid))
        end
        if not (hi > 140) then
            fail(string.format("above the field drew inside or left of "
                .. "the band (x=%.1f, band ends at 140)", hi))
        end
        if not (lo < mid and mid < hi) then
            fail("the mapping is not monotonic")
        end
    end
    -- A field quoting one number gives a zero-width band. Without the
    -- floor the mapping divides by zero, and a rounding difference
    -- flings the marker to an end - the same argument the MAD floor
    -- makes in Rotation.
    local flat = markerX(5.0, 5.0, 5.0, 5.0)
    if not flat or flat ~= flat then
        fail("a zero-width band produced NaN")
    elseif flat < 0 or flat > 200 then
        fail(string.format("a zero-width band put the marker off the "
            .. "track (x=%s)", tostring(flat)))
    end
    -- Far outside must clamp rather than run past the end of the track.
    local far = markerX(500, 4.0, 4.2, 4.4)
    if far and far > 200 then
        fail(string.format("a large outlier ran off the track (x=%.1f)", far))
    end
    bar:Hide()
    if fieldCheck() then
        ok("below, within and above map to distinct parts of the track")
    end
end

emit("nothing on screen was written by an earlier draw")
-- BUILD WAS EFFECTIVELY UNTESTED, AND THAT IS WHERE THE BUG WAS.
--
-- Under demo BUILD renders 23 strings against EXECUTION's 175: the
-- talent tree needs client data and a diff section needs a real talent
-- difference, so the richest tab in the addon was also the one this
-- harness saw least of. Every check above passed it for the wrong
-- reason - there was almost nothing on it.
--
-- The defect that hid there: DiffSection takes a pooled row purely as a
-- click target for a collapsible header, sets EnableMouse and
-- OnMouseUp, and sets no text at all - then anchors it over the header.
-- TakeRow did not clear r.left's text on checkout, so that invisible
-- row rendered whatever the previous occupant of its pool slot left
-- behind, printed across the section heading.
--
-- THE ASSERTION IS THE GENERAL PROPERTY, not the specific string:
-- anything visible and non-empty must have been written by the draw
-- you are looking at. genToken already separates "load" (permanent
-- chrome, written once before any draw) from "current" and "stale:N",
-- so this is a read of bookkeeping that was always here.
--
-- Stronger than the idempotence checks above, and it catches what they
-- cannot. Those compare two draws and need the difference to SHOW; this
-- one needs only a single draw and no comparison, so it fires even when
-- every predecessor happens to leave the same debris. The original was
-- intermittent for exactly that reason - whether anything appeared
-- depended on which pool slot the click target drew and whether that
-- slot's last user wrote r.left or went through Cells, which clears it.
do
    local staleCheck = section()
    -- The fixture that makes BUILD draw its collapsible sections. One
    -- entry each side and the fold closed, which is the state a real
    -- character sits in: the fold is remembered and defaults shut.
    local realDiff = NS.BuildDiff
    local realFolds = HindsightCharDB and HindsightCharDB.buildFolds
    NS.BuildDiff = function()
        local function node(label, share)
            return { name = label, label = label, id = 12345,
                     pct = share, share = share, agree = 20, total = 27,
                     samples = 27, nodeID = 1, entryID = 1,
                     spellID = 12345 }
        end
        return { missing = { node("Reference Choice A", 0.81) },
                 extra   = { node("Psychic Voice", 0.30) },
                 splits = {}, both = {}, neither = {} }
    end
    HindsightCharDB = HindsightCharDB or {}
    HindsightCharDB.buildFolds = { unique = true }

    -- Every ordered pair, because the leak is per pool slot: a tab only
    -- shows debris when the slot it reaches was last written by a
    -- predecessor that wrote that field. One ordering proves nothing.
    for _, first in ipairs(TABS) do
        for _, second in ipairs(TABS) do
            if first ~= second then
                draw(first)
                draw(second)
                for _, w in ipairs(R.widgets) do
                    if w.__kind == "FontString" and Methods.IsVisible(w)
                        and plainText(w.__text or "") ~= "" then
                        local g = genToken(w, "text")
                        if g:find("stale", 1, true) then
                            fail(string.format(
                                '%s after %s: "%s" was written by an '
                                .. 'earlier draw (%s)',
                                second, first,
                                plainText(w.__text), g))
                        end
                    end
                end
            end
        end
    end

    NS.BuildDiff = realDiff
    HindsightCharDB.buildFolds = realFolds
    chat = {}
    if staleCheck() then
        ok("every visible string was written by the draw that shows it")
    end
end

emit("nothing is drawn on top of anything else")
-- THE CLASS THIS HARNESS COULD NOT SEE.
--
-- Everything above compares STATE, and a collision is not a state
-- defect: both writes are correct on their own, they just land in the
-- same place. So the two overlaps that reached users were both found by
-- a person looking at a screenshot, which does not run in CI.
--
-- CALIBRATION, because a geometry model built on estimated font metrics
-- will cry wolf if you let it. Three false-positive classes were found
-- and closed while writing this, and each one is a threshold here:
--
--   the box is not the glyphs   r.left gets SetWidth(ColW - 100), so
--                               the word "Session" claims 234px of a
--                               334px column. Measuring boxes flagged
--                               every left/right row in the addon.
--   wrapping needs two sides    comparing estimated text width against
--                               a box derived from that same estimate
--                               is comparing a float to itself plus
--                               rounding error; it reported the
--                               sidebar's five label pairs as
--                               collisions on all five tabs.
--   parents are not rivals      a label inside its own row overlaps it
--                               by construction.
--
-- What survived all three was real: the killing-blow row appended the
-- ready-defensive list to a 205px cell in a 20px row, wrapped to three
-- lines, and printed over the two hits below it.
--
-- WHAT THIS DOES NOT CATCH. Font metrics are estimates, so the
-- thresholds below are deliberately coarse - substantial overlap only.
-- A near-miss, a one-pixel touch, or text that is merely too tight will
-- pass. It also only compares FontStrings: two textures overlapping is
-- usually a deliberate stack, and a texture over text is rarer than
-- text over text. Narrow on purpose, because a check that fires on
-- anything gets switched off.
do
    local geoCheck = section()
    -- Substantial: nearly half the smaller string's area, and enough of
    -- both axes that estimation error cannot account for it.
    local MIN_FRAC, MIN_DX, MIN_DY = 0.45, 8, 6
    for _, tab in ipairs(TABS) do
        draw(tab)
        clearRects()
        local vis = {}
        for _, w in ipairs(R.widgets) do
            if w.__kind == "FontString" and Methods.IsVisible(w)
                and plainText(w.__text or "") ~= "" then
                local r = glyphRect(w)
                if r then vis[#vis + 1] = { w = w, r = r } end
            end
        end
        for i = 1, #vis do
            for j = i + 1, #vis do
                if not related(vis[i].w, vis[j].w) then
                    local frac, dx, dy = overlap(vis[i].r, vis[j].r)
                    if frac > MIN_FRAC and dx > MIN_DX and dy > MIN_DY then
                        fail(string.format(
                            '%s: "%s" overlaps "%s" by %.0f%% (%.0fx%.0fpx)',
                            tab,
                            plainText(vis[i].w.__text),
                            plainText(vis[j].w.__text),
                            frac * 100, dx, dy))
                    end
                end
            end
        end
    end
    if geoCheck() then
        ok("no two strings overlap on any tab")
    end
end

emit("the addon's own self-test runs to completion")
-- Informational, not pass/fail: SelfTest probes the CLIENT - the
-- talent tree, gear, a hero config - and three of its checks cannot
-- pass under a stub by design. What this harness owns is that SelfTest
-- RUNS on every file as shipped; what its checks conclude about an
-- environment that is not WoW is not evidence about the addon.
if type(NS.SelfTest) == "function" then
    local okST, err = pcall(NS.SelfTest)
    if not okST then
        fail("SelfTest raised: " .. tostring(err):sub(1, 140))
    else
        local tally
        for _, line in ipairs(chat) do
            local t = line:match("(%d+ checks.*)$")
            if t then tally = plainText(t) end
        end
        ok("SelfTest completed" .. (tally and (" (" .. tally .. " - client-only checks expected to fail offline)") or ""))
    end
    chat = {}
else
    emit("  note NS.SelfTest not present, skipped")
end

emit(failed == 0 and "harness_render: all passed"
    or ("harness_render: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
