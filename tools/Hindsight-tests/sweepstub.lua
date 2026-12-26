-- sweepstub.lua - a widget layer rich enough to DRAW the addon offline.
-- Used by harness_uisweep. Addon-set FIELDS are lowercase and read nil
-- when unset, as on a real frame; METHODS are capitalised. Getters
-- return numbers so layout arithmetic runs.
local M = dofile("wowstub.lua")
local frames, widgets = {}, {}
-- Text measurement (1.10.3 T5). A PREDICTION: 6 px a character whatever
-- the font, wrapped by words at the FontString's own set width; a string
-- with no width set never wraps. Real glyph widths are the client's.
local CHAR_PX = 6
-- Release 1, task 1: each font template's current font, so a harness can
-- change the game's label font after load the way a UI addon does
-- (SWEEP.fonts). A FontString reads its own font if one was set, else
-- its template's as it is now.
local FRIZ = "Fonts\\FRIZQT__.TTF"
local fonts = setmetatable({}, { __index = function() return FRIZ end })
local function plainText(t)
  return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""))
end
local function textLines(self)
  local width = self.__w or 0
  local n = 0
  for para in (plainText(self.__text) .. "\n"):gmatch("(.-)\n") do
    if width <= 0 or #para * CHAR_PX <= width then
      n = n + 1
    else
      local used, lines = 0, 1
      for word in para:gmatch("%S+") do
        local w = #word * CHAR_PX
        if used == 0 then used = w
        elseif used + CHAR_PX + w <= width then used = used + CHAR_PX + w
        else lines = lines + 1; used = w end
      end
      n = n + lines
    end
  end
  return math.max(1, n)
end
local function widget(kind, parent)
  local w = { __kind = kind, __parent = parent, __pts = {}, __shown = true,
              __w = 0, __h = 0, __text = "", scripts = {}, __children = {} }
  widgets[#widgets + 1] = w
  local mt = {}
  mt.__index = function(t, k)
    if k == "SetScript" then return function(self, n, fn) self.scripts[n] = fn end end
    -- HookScript runs after the script already set, as in game (release 1,
    -- task 6: two OnShow hooks on the main window; the second replaced
    -- the first here)
    if k == "HookScript" then return function(self, n, fn)
      local prev = self.scripts[n]
      self.scripts[n] = prev and function(...) prev(...); fn(...) end or fn end end
    if k == "GetScript" then return function(self, n) return self.scripts[n] end end
    if k == "SetText" then return function(self, s) self.__text = s == nil and "" or tostring(s) end end
    if k == "SetFormattedText" then return function(self, f, ...) self.__text = string.format(f, ...) end end
    if k == "GetText" then return function(self) return self.__text end end
    if k == "GetStringWidth" or k == "GetUnboundedStringWidth" then return function(self)
        -- a label that knows its size is measured at it: 0.55 em a character,
        -- the rule summary_check uses; one that doesn't keeps CHAR_PX
        local size = rawget(self, "__size")
        return #plainText(self.__text) * (size and size * 0.55 or CHAR_PX)
    end end
    -- 1.10.3 T5: measured, not a constant. This returned 12 for any text,
    -- so a lead sentence wrapping to two lines looked one line high and no
    -- harness could see it run into the row under it (harness_stubtext).
    if k == "GetStringHeight" then return function(self) return textLines(self) * (self.__fontSize or 12) end end
    if k == "GetNumLines" then return function(self) return textLines(self) end end
    if k == "SetWidth" then return function(self, v) assert(type(v) == "number", "SetWidth non-number: " .. tostring(v)); self.__w = v end end
    if k == "SetHeight" then return function(self, v) assert(type(v) == "number", "SetHeight non-number: " .. tostring(v)); self.__h = v end end
    if k == "SetSize" then return function(self, a, b) assert(type(a) == "number" and type(b or a) == "number", "SetSize non-number"); self.__w, self.__h = a, b or a end end
    if k == "GetWidth" then return function(self) return self.__w > 0 and self.__w or 800 end end
    if k == "GetHeight" then return function(self) return self.__h > 0 and self.__h or 600 end end
    if k == "GetSize" then return function(self) return self.__w, self.__h end end
    if k == "GetEffectiveScale" or k == "GetScale" then return function() return 1 end end
    -- Recorded, not ignored (2026-09-30): the timeline's tick tooltips
    -- existed in code and never showed in game - rows covered them. A
    -- stub that drops SetFrameLevel/EnableMouse cannot see that. (Scripts
    -- are already kept, in self.scripts, by the first rule above.)
    if k == "SetFrameLevel" then return function(self, v) self.__level = v end end
    if k == "EnableMouse" then return function(self, v) self.__mouse = v and true or false end end
    -- The last number given to SetPoint is the y offset for the anchors
    -- this addon draws with ("TOPLEFT", x, y): harness_firstscreen reads
    -- it to say what sits above the fold. Still returns self.
    if k == "SetPoint" then return function(self, ...)
      local last
      local nums = {}
      for i = 1, select("#", ...) do
        local v = select(i, ...)
        if type(v) == "number" then last = v; nums[#nums + 1] = v end
      end
      self.__y = last
      -- the anchors themselves (owner's review of cd1916b: a chip's text
      -- with none is never drawn, and GetNumPoints below always says 1)
      local pt = select(1, ...)
      if type(pt) == "string" then
        local a = rawget(self, "__anch") or {}
        a[pt] = true; rawset(self, "__anch", a)
      end
      -- 10d: the last point's offsets, x then y (harness_fit's sidebar)
      self.__ox = (#nums >= 2) and nums[#nums - 1] or nil
      return self
    end end
    if k == "SetWordWrap" then return function(self, v) self.__wrap = v and true or false end end
    if k == "ClearAllPoints" then return function(self) self.__y = nil; rawset(self, "__anch", nil); return self end end
    if k == "SetColorTexture" then return function(self, r, g, b, a) self.__rgba = { r, g, b, a }; return self end end
    -- 1.10.3 T3 (L8): recorded, not dropped, so a colour rule can read them
    if k == "SetTextColor" then return function(self, r, g, b, a) self.__tc = { r, g, b, a }; return self end end
    if k == "SetVertexColor" then return function(self, r, g, b, a) self.__vc = { r, g, b, a }; return self end end
    -- OnShow runs when a hidden frame is shown, as in game
    if k == "Show" then return function(self)
      local was = self.__shown; self.__shown = true
      if not was and self.scripts.OnShow then self.scripts.OnShow(self) end end end
    if k == "Hide" then return function(self) self.__shown = false end end
    if k == "IsShown" or k == "IsVisible" then return function(self) return self.__shown end end
    if k == "SetShown" then return function(self, v) self.__shown = v and true or false end end
    if k == "GetParent" then return function(self) return self.__parent end end
    if k == "GetName" then return function() return nil end end
    if k == "GetLeft" or k == "GetRight" or k == "GetTop" or k == "GetBottom" then return function() return 100 end end
    if k == "GetCenter" then return function() return 400, 300 end end
    if k == "GetNumPoints" then return function() return 1 end end
    if k == "GetPoint" then return function() return "TOPLEFT", nil, "TOPLEFT", 0, 0 end end
    if k == "GetFont" then return function(self)
      return self.__fontPath or fonts[self.__template or "GameFontHighlightSmall"], self.__fontSize or 12, self.__fontFlags or "" end end
    if k == "SetFont" then return function(self, path, size, flags)
      -- SWEEP_FONT_FALSE = n: the next n asks for a font under the addon's
      -- Media folder answer false and set nothing, as the client does for a
      -- file it hasn't read yet (true: every ask)
      local nf = rawget(_G, "SWEEP_FONT_FALSE")
      if nf and type(path) == "string" and path:find("\\Hindsight\\Media\\", 1, true) then
        if nf == true then return false end
        if type(nf) == "number" and nf > 0 then SWEEP_FONT_FALSE = nf - 1; return false end
      end
      if type(path) == "string" then self.__fontPath, self.__fontFlags = path, flags end
      if type(size) == "number" then self.__fontSize = size end return true end end
    if k == "SetFontObject" then return function(self, obj)
      if type(obj) == "string" then self.__template, self.__fontPath, self.__fontFlags = obj, nil, nil end end end
    if k == "GetFrameLevel" then return function(self) return self.__level or 1 end end
    if k == "GetNumChildren" then return function() return 0 end end
    if k == "GetChildren" or k == "GetRegions" then return function() return end end
    if k == "GetVerticalScroll" or k == "GetHorizontalScroll" then return function() return 0 end end
    if k == "GetVerticalScrollRange" then return function() return 0 end end
    if k == "GetValue" then return function() return 0 end end
    if k == "GetMinMaxValues" then return function() return 0, 1 end end
    if k == "GetTextColor" or k == "GetVertexColor" then return function() return 1, 1, 1, 1 end end
    if k == "GetObjectType" then return function(self) return self.__kind end end
    if k == "IsMouseOver" or k == "IsDragging" or k == "IsMovable" then return function() return false end end
    if k == "GetCursorPosition" then return function() return 0 end end
    if k == "GetLineHeight" or k == "GetSpacing" then return function() return 0 end end
    if k == "IsTruncated" then return function() return false end end
    if k == "GetNumLetters" then return function(self) return #self.__text end end
    -- the addon's art (task 10): the path is kept, and SWEEP_ART_FAILS
    -- (set any time) makes every file "not load", as a missing or
    -- unreadable image does in game: nothing drawn, no error
    if k == "SetTexture" then return function(self, path)
      if rawget(_G, "SWEEP_ART_FAILS") then self.__tex = nil; return false end
      self.__tex = path; return true end end
    if k == "GetTexture" then return function(self) return self.__tex end end
    -- the look (task 10c): slicing and masks are recorded; SWEEP_NO_SLICE
    -- is a client without slicing (the method is missing, as on an old one)
    if k == "SetTextureSliceMargins" then
      if rawget(_G, "SWEEP_NO_SLICE") then return nil end
      return function(self, l, t, r, b) self.__slice = { l, t, r, b } end end
    if k == "SetTextureSliceMode" then return function(self, m) self.__sliceMode = m end end
    if k == "AddMaskTexture" then return function(self, m) self.__mask = m end end
    if k == "SetAlpha" then return function(self, a) self.__alpha = a end end
    if k == "CreateFontString" then return function(self, _name, layer, template)
      local fs = widget("FontString", self); fs.__template = template; fs.__layer = layer or "ARTWORK"; return fs end end
    -- the draw layer is kept (task 10: the card's light sits under its text)
    if k == "CreateTexture" or k == "CreateMaskTexture" then return function(self, _name, layer, _tmpl, sub)
      local t = widget("Texture", self); t.__layer = layer or "ARTWORK"; t.__sub = sub; return t end end
    if k == "CreateLine" then return function(self) return widget("Line", self) end end
    if k == "CreateAnimationGroup" then return function(self) return widget("AnimationGroup", self) end end
    if k == "CreateAnimation" then return function(self) return widget("Animation", self) end end
    -- Addon-set FIELDS are lowercase (divs, box, cells); widget
    -- METHODS are capitalised. An unset field on a real frame is nil.
    if type(k) == "string" and k:match("^[a-z_]") then return nil end
    if type(k) == "string" and (k:match("^Get") or k:match("^Is") or k:match("^Has") or k:match("^Can")) then
      return function() return nil end
    end
    return function(self) return self end
  end
  return setmetatable(w, mt)
end
M.set("CreateFrame", function(kind, name, parent) local f = widget(kind or "Frame", parent); frames[#frames + 1] = f; if name then rawset(_G, name, f) end; return f end)
M.set("UIParent", widget("Frame"))
M.set("GetScreenWidth", function() return 1920 end)
M.set("GetScreenHeight", function() return 1080 end)
M.set("GetCursorPosition", function() return 0, 0 end)
M.set("GameTooltip", widget("GameTooltip"))
M.set("C_Timer", { After = function(_, fn) end, NewTicker = function() return { Cancel = function() end } end, NewTimer = function() return { Cancel = function() end } end })
-- C_UIFileAsset.IsKnownFile (10d): whether a file ships, as the client
-- answers, whether or not it has been read yet. A file under the addon's
-- Media folder is known when it is there on disk; SWEEP_FONT_UNKNOWN makes
-- every one unknown; SWEEP_OLD_CLIENT takes the function away, as on a
-- client from before it. Without this, wowstub's catch-all would answer
-- every global, and every file would look known.
local function knownFile(path)
  if rawget(_G, "SWEEP_FONT_UNKNOWN") or type(path) ~= "string" then return false end
  local rel = path:match("\\Hindsight\\(Media\\.+)$")
  if not rel then return false end
  local f = io.open("Hindsight/" .. rel:gsub("\\", "/"), "rb")
  if f then f:close(); return true end
  return false
end
M.set("C_UIFileAsset", setmetatable({}, { __index = function(_, k)
  if k == "IsKnownFile" and not rawget(_G, "SWEEP_OLD_CLIENT") then return knownFile end
end }))
local now = 1000
M.set("GetTime", function() return now end)
M.set("C_ChallengeMode", { GetActiveChallengeMapID = function() return SWEEP_MAP end, GetMapUIInfo = function() return SWEEP_ZONE end })
SWEEP_ZONE = "The Blinding Vale"
M.set("GetInstanceInfo", function() return SWEEP_ZONE, "party", 8 end)
M.set("UnitClass", function() return "Priest", "PRIEST", 5 end)
M.set("GetSpecialization", function() return 3 end)
M.set("GetSpecializationInfo", function() return 258, "Shadow" end)
M.set("C_ClassTalents", { GetActiveHeroTalentSpec = function() return 19 end, GetActiveConfigID = function() return 1 end })
dofile("sweep_talents.lua")
local nodeIDs = {}; for nid in pairs(TALENT.nodes) do nodeIDs[#nodeIDs + 1] = nid end; table.sort(nodeIDs)
M.set("C_Traits", {
  GetConfigInfo = function() return { treeIDs = { 1 } } end,
  GetTreeNodes = function() return nodeIDs end,
  GetNodeInfo = function(_, nid) local n = TALENT.nodes[nid]; if not n then return nil end
    return { ID = nid, entryIDs = n.entryIDs, subTreeID = n.subTreeID,
             activeEntry = n.active and { entryID = n.active, rank = n.rank } or nil,
             ranksPurchased = n.rank, activeRank = n.rank, currentRank = n.rank } end,
  GetEntryInfo = function(_, e) return TALENT.entries[e] and { definitionID = e } or nil end,
  GetDefinitionInfo = function(d) local e = TALENT.entries[d]; return e and { spellID = e.spellID } or nil end,
  GetSubTreeInfo = function(_, sid) return { name = (sid == 19) and "Archon" or "Voidweaver", isActive = (sid == 19) } end,
  GetTreeHash = function() return {} end,
})
M.set("C_Spell", { GetSpellName = function(id)
    for _, e in pairs(TALENT.entries) do if e.spellID == id then return e.name end end
    return "Spell " .. tostring(id) end,
  GetSpellTexture = function() return 136243 end,
  GetSpellInfo = function(id) return { name = "Spell " .. tostring(id), iconID = 136243, spellID = id } end })
M.set("SlashCmdList", {})
M.set("strtrim", function(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end)
M.set("strsplit", function(sep, s) local out = {}; for p in (tostring(s) .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out+1] = p end; return unpack(out) end)
M.set("tinsert", table.insert); M.set("tremove", table.remove)
M.set("unpack", unpack)
M.set("debugstack", function() return "" end)
M.set("date", os.date); M.set("time", os.time)
M.set("ExportUtil", { MakeExportDataStream = function()
  local st = { bits = {} }
  function st:AddValue(n, v) self.bits[#self.bits + 1] = { n, v } end
  function st:GetExportString() return "STUBLOADOUT" .. #self.bits end
  return st end })

local NS, loadErr = {}, {}
for line in io.lines("Hindsight/Hindsight.toc") do
  line = line:gsub("\r", "")
  if line:match("%.lua$") then
    local f = assert(loadfile("Hindsight/" .. line))
    -- the per-class data files (task 9c) each load only for their own
    -- class: load every one as its own class, so the tests see all the
    -- data, as they did from the one full file. SWEEP_ONE_CLASS = "MONK"
    -- (set before this file runs) loads as the game does for that class.
    local tok = line:match("^SpecData_(%u+)%.lua$")
    if tok and rawget(_G, "SWEEP_ONE_CLASS") then tok = rawget(_G, "SWEEP_ONE_CLASS") end
    local wasClass = rawget(_G, "UnitClass")
    if tok then rawset(_G, "UnitClass", function() return "Class", tok, 0 end) end
    local ok, err = pcall(f, "Hindsight", NS)
    rawset(_G, "UnitClass", wasClass)
    if not ok then loadErr[#loadErr + 1] = line .. ": " .. tostring(err) end
  end
end
local function fire(ev, ...)
  for _, fr in ipairs(frames) do
    local h = fr.scripts.OnEvent
    if h then local ok, err = pcall(h, fr, ev, ...); if not ok then print("  RAW ERR", ev, err) end end
  end
end
SWEEP = { NS = NS, M = M, fire = fire, frames = frames, widgets = widgets, loadErr = loadErr, fonts = fonts,
          adv = function(s) now = now + s end }
