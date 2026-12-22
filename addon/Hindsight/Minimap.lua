-- Hindsight Minimap.lua
-- A slash command is a poor front door: people forget it exists. A
-- minimap button and a keybinding make the addon discoverable without
-- adding anything to the screen during play.

local ADDON_NAME, NS = ...
local T = NS.T

-- Parented to UIParent, not Minimap. A child of the minimap can end up
-- behind its art or clipped by it, which is exactly what happened: the
-- button reported shown while being invisible. It is also drawn entirely
-- from flat colour rather than a Blizzard border texture, since those
-- paths change between expansions.
local btn = CreateFrame("Button", "HindsightMinimapButton", UIParent)
btn:SetSize(26, 26)
btn:SetFrameStrata("HIGH")
btn:SetFrameLevel(200)
btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
btn:RegisterForDrag("LeftButton")
btn:SetMovable(true)

local ring = btn:CreateTexture(nil, "BACKGROUND")
ring:SetColorTexture(T.violet[1], T.violet[2], T.violet[3], 0.9)
ring:SetAllPoints()

local bg = btn:CreateTexture(nil, "BORDER")
bg:SetColorTexture(T.bg[1], T.bg[2], T.bg[3], 1)
bg:SetPoint("TOPLEFT", 2, -2)
bg:SetPoint("BOTTOMRIGHT", -2, 2)

-- three ascending bars, echoing the scorecard inside
local marks = {}
for i = 1, 3 do
    local m = btn:CreateTexture(nil, "ARTWORK")
    m:SetColorTexture(T.violet[1], T.violet[2], T.violet[3], 1)
    m:SetSize(3, 3 + i * 3)
    m:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 5 + (i - 1) * 5, 6)
    marks[i] = m
end

-- THE LOGO (task 10), over the flat mark above: if the file doesn't load,
-- the bars still show and the button still works
local logo = T.Art(btn, "logo", "OVERLAY")
logo:SetPoint("TOPLEFT", 2, -2)
logo:SetPoint("BOTTOMRIGHT", -2, 2)
btn.logo = logo

-- ONE ICON (owner, Dec 21). The logo has a transparent background, so the
-- old ring and bars showed through under it: two icons on one button.
-- When the logo loads, the old mark is hidden; when it doesn't, the old
-- mark stays and the logo draws nothing. Asked again at login and once
-- after it, because the client can answer false the first time a new
-- file is asked for (the first login after an upgrade), and a "no" then
-- would leave both drawn for the session.
local oldMark = { ring, bg }
for _, m in ipairs(marks) do oldMark[#oldMark + 1] = m end
function NS.MinimapSettleArt()
    local ok = T.SetArt(logo, "logo")
    for _, t in ipairs(oldMark) do
        if ok then t:Hide() else t:Show() end
    end
    btn.oldMarkShown = not ok
    return ok
end
NS.MinimapSettleArt()

local function Reposition(angle)
    HindsightDB = HindsightDB or {}
    HindsightDB.minimapAngle = angle or HindsightDB.minimapAngle or 200
    local a = math.rad(HindsightDB.minimapAngle)
    btn:ClearAllPoints()
    local anchor = Minimap or MinimapCluster
    if anchor then
        -- radius derived from the live minimap size (the ecosystem
        -- convention is 80 at the default 140px map), so resized or
        -- rescaled minimaps keep the button on the rim
        local h = (anchor.GetHeight and anchor:GetHeight()) or 140
        local r = math.max(50, 80 * h / 140) + 10
        btn:SetPoint("CENTER", anchor, "CENTER",
            math.cos(a) * r, math.sin(a) * r)
    else
        -- no minimap to hang off: park it somewhere visible
        btn:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, -220)
    end
    btn:Show()
end

-- math.atan2 is a Lua 5.1-ism Blizzard has been retiring; math.atan(y, x)
-- is the modern form but plain 5.1 ignores the second argument, so fall
-- back to an explicit two-argument implementation when atan2 is gone.
local Atan2 = math.atan2 or function(y, x)
    if x > 0 then return math.atan(y / x) end
    if x < 0 then
        if y >= 0 then return math.atan(y / x) + math.pi end
        return math.atan(y / x) - math.pi
    end
    return y > 0 and math.pi / 2 or -math.pi / 2
end

local function DragUpdate(s)
    -- Reposition guards with (Minimap or MinimapCluster); this did not,
    -- so on UIs that replace the minimap the drag handler threw.
    local anchor = Minimap or MinimapCluster
    if not anchor then return end
    local mx, my = anchor:GetCenter()
    local px, py = GetCursorPosition()
    if not (mx and px) then return end
    local scale = anchor:GetEffectiveScale() or 1
    Reposition(math.deg(Atan2(py / scale - my, px / scale - mx)))
end

-- The OnUpdate only exists while a drag is live; the old version ran
-- every frame forever just to check a flag and bail.
btn:SetScript("OnDragStart", function(s)
    s:SetScript("OnUpdate", DragUpdate)
end)
btn:SetScript("OnDragStop", function(s)
    s:SetScript("OnUpdate", nil)
end)

btn:SetScript("OnEnter", function(s)
    for _, m in ipairs(marks) do
        m:SetColorTexture(T.violet[1], T.violet[2], T.violet[3], 1)
    end
    GameTooltip:SetOwner(s, "ANCHOR_LEFT")
    GameTooltip:AddLine("Hindsight")
    GameTooltip:AddLine("Left-click: open", 0.7, 0.72, 0.77)
    GameTooltip:AddLine("Right-click: Coach Summary", 0.7, 0.72, 0.77)
    GameTooltip:AddLine("Drag to move", 0.5, 0.52, 0.58)
    GameTooltip:Show()
end)
btn:SetScript("OnLeave", function()
    for _, m in ipairs(marks) do
        m:SetColorTexture(T.violet[1], T.violet[2], T.violet[3], 1)
    end
    GameTooltip:Hide()
end)

btn:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
        if NS.SetTabPublic then NS.SetTabPublic("OVERVIEW") end
        if NS.Frame and not NS.Frame:IsShown() and NS.Toggle then NS.Toggle() end
        if NS.Refresh then NS.Refresh() end
    elseif NS.Toggle then
        NS.Toggle()
    end
end)

-- ---- broker / addon-bar support -------------------------------------
--
-- A floating button on the minimap rim is one of two things people
-- want. The other is for it to live in Titan, ElvUI's datatext, Bazooka,
-- ChocolateBar or any of the dozen addon bars - all of which consume
-- LibDataBroker objects, and none of which can see a hand-drawn frame.
--
-- Registering a broker object is eleven lines and needs no library
-- shipped with us: LibStub and LDB are already loaded on any client
-- that has a bar to dock into, and where they are absent this does
-- nothing at all. The floating button stays for everyone else.
--
-- LibDBIcon is deliberately NOT used even when present. It would want
-- to own the button's position and its saved variables, and the button
-- here already has both - adopting it would migrate every existing
-- user's placement for no gain they would notice.
local function RegisterBroker()
    local LibStub = _G.LibStub
    if not LibStub then return end
    local ok, ldb = pcall(LibStub, "LibDataBroker-1.1", true)
    if not ok or not ldb then return end
    -- "data source", NOT "launcher".
    --
    -- A launcher is an icon and a click; the contract says nothing
    -- about text, so a display has nothing to render and Hindsight
    -- showed up on the minimap and nowhere else. EllesmereUI's broker
    -- block reads `text` (or value+suffix) and draws whatever it finds,
    -- which is how an addon gets into a data bar rather than only onto
    -- the map. OnClick works for both types, so nothing is lost.
    local obj = ldb:NewDataObject("Hindsight", {
        type = "data source",
        -- the addon's own icon (owner, Dec 21: one icon, the new one)
        icon = T.MEDIA .. "addon-icon-64",
        label = "Hindsight",
        text = "Hindsight",
        OnClick = function(_, button)
            if button == "RightButton" then
                if NS.SetTabPublic then NS.SetTabPublic("OVERVIEW") end
                if NS.Frame and not NS.Frame:IsShown() and NS.Toggle then
                    NS.Toggle()
                end
                if NS.Refresh then NS.Refresh() end
            elseif NS.Toggle then
                NS.Toggle()
            end
        end,
        OnTooltipShow = function(tip)
            if not tip then return end
            tip:AddLine("Hindsight")
            tip:AddLine("Left-click: open", 0.7, 0.72, 0.77)
            tip:AddLine("Right-click: Coach Summary", 0.7, 0.72, 0.77)
        end,
    })
    NS.broker = obj

    -- WHAT IT SAYS WHEN IT IS IN A BAR.
    --
    -- A block reading "Hindsight" forever is a bookmark. The point of
    -- sitting in a data bar is being glanceable, so it carries the one
    -- number the addon exists to produce - and says "Clean" when there
    -- is nothing, because an empty bar block reads as broken.
    --
    -- Counted through NS.Priorities(), the same call the Overview's
    -- WORTH LOOKING AT list uses, so the bar and the screen cannot
    -- disagree about how many findings there are.
    function NS.UpdateBroker()
        local o = NS.broker
        if not o then return end
        local ok, pri = pcall(function()
            return NS.Priorities and NS.Priorities() or {}
        end)
        if not ok or type(pri) ~= "table" then
            -- Unknown stays unknown: the name alone, not a zero. "Clean"
            -- when the count could not be taken would be a claim.
            o.text = "Hindsight"
            return
        end
        local n = #pri
        o.text = (n > 0)
            and string.format("Hindsight  %d finding%s", n,
                n == 1 and "" or "s")
            or "Hindsight  Clean"
    end
    pcall(NS.UpdateBroker)

    -- REFRESHED WHEN THE WINDOW IS SHUT, which is the only time a bar
    -- block matters. NS.Refresh returns early unless the frame is
    -- shown, so hanging the update off that alone would leave the
    -- count frozen at whatever it was when the window last closed -
    -- the block would look authoritative and be stale, which is worse
    -- than blank.
    --
    -- The same events the recorder uses to end a pull, so the bar
    -- updates exactly when there is something new to count.
    local bev = CreateFrame("Frame")
    bev:RegisterEvent("ENCOUNTER_END")
    bev:RegisterEvent("CHALLENGE_MODE_COMPLETED")
    bev:RegisterEvent("PLAYER_ENTERING_WORLD")
    bev:SetScript("OnEvent", function()
        -- Deferred: the pull is written to history by the handler for
        -- this same event, and running first would count the night
        -- before.
        C_Timer.After(2, function() pcall(NS.UpdateBroker) end)
    end)
    -- Docked into a bar, the floating button is a duplicate. Hide it by
    -- default when a broker display is actually present - but only if
    -- the player has not said otherwise, because "I want both" is a
    -- legitimate preference and this must not overrule it.
    if obj and HindsightDB and HindsightDB.hideMinimap == nil
       and (_G.TitanPanelSettings or _G.Bazooka or _G.ChocolateBar
            -- EllesmereUI was missing from this list, so a player who
            -- docked Hindsight into its data bar kept a duplicate
            -- button on the minimap.
            or _G.EllesmereUI or _G.EllesmereUIDB
            or (_G.ElvUI and _G.ElvUI[1] and _G.ElvUI[1].DataTexts)) then
        HindsightDB.hideMinimap = true
    end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
    RegisterBroker()
    NS.MinimapSettleArt()
    Reposition()
    if HindsightDB and HindsightDB.hideMinimap then btn:Hide() end
    -- some UIs move the minimap after login; settle afterwards
    C_Timer.After(2, function()
        NS.MinimapSettleArt()
        if not (HindsightDB and HindsightDB.hideMinimap) then Reposition() end
    end)
end)

function NS.MinimapDebug()
    local p = { btn:GetPoint() }
    NS.Print(string.format("shown=%s angle=%s offset=%s,%s",
        tostring(btn:IsShown()),
        tostring(HindsightDB and HindsightDB.minimapAngle),
        tostring(p[4]), tostring(p[5])))
    NS.Print(string.format("screen pos: left=%s bottom=%s  size=%sx%s",
        tostring(btn:GetLeft() and math.floor(btn:GetLeft())),
        tostring(btn:GetBottom() and math.floor(btn:GetBottom())),
        tostring(math.floor(btn:GetWidth())), tostring(math.floor(btn:GetHeight()))))
    NS.Print(string.format("alpha=%s strata=%s  Minimap=%s",
        tostring(btn:GetAlpha()), tostring(btn:GetFrameStrata()),
        tostring(Minimap ~= nil)))
    -- one icon (Dec 21): the logo loaded, the old mark hidden, and no
    -- second button some other addon made from the broker
    NS.Print(string.format("logo loaded=%s  old mark shown=%s  other Hindsight button=%s",
        tostring(logo.__loaded), tostring(btn.oldMarkShown),
        tostring(_G.LibDBIcon10_Hindsight ~= nil)))
end

function NS.MinimapPark()
    HindsightDB.hideMinimap = false
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", UIParent, "CENTER", 0, 200)
    btn:Show()
    NS.Print("button parked at screen centre - if you still cannot see it,"
        .. " it is not being drawn at all")
end

function NS.MinimapReset()
    HindsightDB.hideMinimap = false
    HindsightDB.minimapAngle = 200
    Reposition()
    NS.Print("minimap button reset to the default position")
end

-- If the player hides their minimap, a floating button left behind is
-- clutter they cannot explain. Follow it.
local visF = CreateFrame("Frame")
visF:RegisterEvent("PLAYER_ENTERING_WORLD")
visF:SetScript("OnEvent", function()
    local anchor = Minimap or MinimapCluster
    if not anchor or not anchor.HookScript then return end
    pcall(anchor.HookScript, anchor, "OnHide", function()
        if btn then btn:Hide() end
    end)
    pcall(anchor.HookScript, anchor, "OnShow", function()
        if btn and not (HindsightDB and HindsightDB.hideMinimap) then
            btn:Show()
        end
    end)
end)

-- Explicit setter. A checkbox knows the state it wants; making it call a
-- toggle works only as long as the box and the saved flag never drift
-- apart, which is the kind of assumption that survives right up until
-- something else writes the flag.
function NS.SetMinimapShown(show)
    HindsightDB = HindsightDB or {}
    HindsightDB.hideMinimap = (not show) or nil
    if btn then
        if show then btn:Show() else btn:Hide() end
    end
    return show
end

function NS.ToggleMinimapButton()
    HindsightDB.hideMinimap = not HindsightDB.hideMinimap
    if HindsightDB.hideMinimap then btn:Hide() else btn:Show() end
    return not HindsightDB.hideMinimap
end

-- keybinding, set in the standard Key Bindings panel

-- the binding needs a global entry point
-- The retail addon compartment: two lines of free discoverability for
-- users who never look at the minimap ring, and it complements rather
-- than replaces the button.
function HindsightCompartmentClick()
    if HindsightToggle then HindsightToggle() end
end

function HindsightToggle()
    if NS.Toggle then NS.Toggle() end
end
