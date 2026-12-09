-- GPS Forever: the route drawn on the world map.
-- Walking: solid blue. Flights: dashed light blue. Boats, zeppelins, lifts, tram: dotted white-blue.
local _, ns = ...
local Core, Pos, Follow, Geo = ns.Core, ns.Pos, ns.Follow, ns.Geo
local HBD = LibStub("HereBeDragons-2.0")

local M = { count = 0, fullDraws = 0 }
ns.MapLine = M

local WATER = { 0.85, 0.93, 1.0, 0.95 }
local PATTERN = { solid = nil, dashed = { 10, 7 }, dotted = { 2, 4 } } -- on/off, in line widths / 3
local TRANSPORT = { boat = true, zeppelin = true, tram = true, lift = true, portal = true }

-- how each kind of step is drawn: walking follows the options; flights a lighter dashed line; water dotted
local function styleFor(mode)
  local o = Core.Style()
  local c = o.color
  if mode == "walk" then
    local p = PATTERN[o.style]
    return { color = { c[1], c[2], c[3], 0.95 }, on = p and p[1], off = p and p[2] }
  elseif mode == "flight" then
    return { color = { c[1] + (1 - c[1]) * 0.5, c[2] + (1 - c[2]) * 0.5, c[3] + (1 - c[3]) * 0.5, 0.95 }, on = 12, off = 8 }
  elseif TRANSPORT[mode] then
    return { color = WATER, on = 4, off = 6 }
  end
end
local ICON = {
  flight = { 1, 0.85, 0.2 }, boat = { 1, 1, 1 }, zeppelin = { 1, 1, 1 }, tram = { 1, 1, 1 },
  lift = { 1, 1, 1 }, portal = { 0.8, 0.5, 1 }, hearth = { 0.8, 0.5, 1 }, teleport = { 0.8, 0.5, 1 },
}
local PATH = "Interface\\AddOns\\GPSForever\\"

local overlay, lines, icons, pin = nil, {}, {}, nil
local headLines = {}                            -- the piece from you onto the road (redrawn as you move)
local ctx                                       -- what the last full drawing used (map, size, line width)
local discs = {}                                -- the hunting area: a soft glow around each spawn point
local PATROL = { color = { 1, 0.55, 0.1, 0.95 }, on = 8, off = 5 }
local AREA_YARDS = 30                            -- glow radius around a spawn point
local route
local watcher, lastMap, lastScale, lastW -- the map watcher (below) redraws when these change
local lastX, lastY                          -- ... or when you have moved

local instCache = {}
local function mapInstance(mapID)
  local v = instCache[mapID]
  if v == nil then
    local _, _, inst = HBD:GetWorldCoordinatesFromZone(0.5, 0.5, mapID)
    v = inst or false
    instCache[mapID] = v
  end
  return v
end

local function canvas() return WorldMapFrame and WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child end

local function ensure()
  if overlay then return true end
  local c = canvas()
  if not c then return false end
  overlay = CreateFrame("Frame", "GPSForeverMapLine", c)
  overlay:SetAllPoints(c)
  -- above the map art and its overlays (AoE Spots' pins sit at +2000)
  overlay:SetFrameLevel((c:GetFrameLevel() or 1) + 2100)
  return true
end

local function getLine(i)
  local l = lines[i]
  if not l then
    l = overlay:CreateLine(nil, "OVERLAY")
    lines[i] = l
  end
  return l
end

local function getIcon(i)
  local t = icons[i]
  if not t then
    t = overlay:CreateTexture(nil, "OVERLAY", nil, 7)
    t:SetTexture(PATH .. "Dot")
    icons[i] = t
  end
  return t
end

local function getDisc(i)
  local t = discs[i]
  if not t then
    t = overlay:CreateTexture(nil, "ARTWORK")
    t:SetTexture(PATH .. "Area")
    discs[i] = t
  end
  return t
end

local function hideHead()
  for _, l in ipairs(headLines) do l:Hide() end
end

local function hideAll()
  hideHead()
  ctx = nil
  for _, t in ipairs(discs) do t:Hide() end
  M.areaCount, M.patrolCount = 0, 0
  for _, l in ipairs(lines) do l:Hide() end
  for _, t in ipairs(icons) do t:Hide() end
  if pin then pin:Hide() end
  M.count = 0
end

local function inBox(x, y) return x and x > -0.05 and x < 1.05 and y > -0.05 and y < 1.05 end

local function draw()
  hideAll()
  local QN = ns.QuestNav
  local hunt = QN and QN.Area and QN.Area()
  local hasHunt = hunt and (#hunt.spots > 0 or #hunt.patrols > 0)
  if not route and not hasHunt then M.why = "no route"; return end
  if not ensure() then M.why = "world map not loaded"; return end
  local mapID = WorldMapFrame:GetMapID()
  M.mapID = mapID
  local inst = mapID and mapInstance(mapID)
  if inst == nil or inst == false then M.why = "no position data for map " .. tostring(mapID); return end
  local w, h = overlay:GetWidth(), overlay:GetHeight()
  if not w or w <= 0 then M.why = "map canvas has no size yet"; return end
  M.why = nil
  local cs = WorldMapFrame.ScrollContainer.GetCanvasScale and WorldMapFrame.ScrollContainer:GetCanvasScale() or 1
  if not cs or cs <= 0 then cs = 1 end
  local thick = (Core.Style().width or 6) / cs -- canvas units: the same pixels on screen at any zoom
  local n, ni = 0, 0

  local function seg(ax, ay, bx, by, color)
    n = n + 1
    local l = getLine(n)
    l:SetThickness(thick)
    l:SetColorTexture(color[1], color[2], color[3], color[4])
    l:SetStartPoint("TOPLEFT", overlay, ax * w, -ay * h)
    l:SetEndPoint("TOPLEFT", overlay, bx * w, -by * h)
    l:Show()
  end

  local function icon(x, y, rgb)
    if not inBox(x, y) then return end
    ni = ni + 1
    local t = getIcon(ni)
    local s = thick * 3.5
    t:SetSize(s, s)
    t:SetVertexColor(rgb[1], rgb[2], rgb[3], 1)
    t:ClearAllPoints()
    t:SetPoint("CENTER", overlay, "TOPLEFT", x * w, -y * h)
    t:Show()
  end

  M.fullDraws = M.fullDraws + 1
  local function dashed(ax, ay, bx, by, style)
    if style.on then
      local dx, dy = (bx - ax) * w, (by - ay) * h
      local len = math.sqrt(dx * dx + dy * dy)
      if len <= 0 then return end
      local step = (style.on + style.off) * thick / 3
      local t0 = 0
      while t0 < len and n < 2000 do
        local t1 = math.min(len, t0 + style.on * thick / 3)
        seg(ax + (bx - ax) * t0 / len, ay + (by - ay) * t0 / len,
          ax + (bx - ax) * t1 / len, ay + (by - ay) * t1 / len, style.color)
        t0 = t0 + step
      end
    else
      seg(ax, ay, bx, by, style.color)
    end
  end

  -- the hunting area of the quest goal you are led to (under the route)
  if hasHunt then
    local c = Core.Style().color
    local nd = 0
    for _, s in ipairs(hunt.spots) do
      if s.inst == inst and nd < 300 then
        local x, y = Pos.ToMap(s.x, s.y, mapID)
        local x2 = Pos.ToMap(s.x + AREA_YARDS, s.y, mapID)
        if x and x2 and inBox(x, y) then
          nd = nd + 1
          local t = getDisc(nd)
          local r = math.max(math.abs(x2 - x) * w, thick * 2)
          t:SetSize(r * 2, r * 2)
          t:SetVertexColor(c[1], c[2], c[3], 0.55)
          t:ClearAllPoints()
          t:SetPoint("CENTER", overlay, "TOPLEFT", x * w, -y * h)
          t:Show()
        end
      end
    end
    M.areaCount = nd
    local before = n
    local saved = thick
    thick = thick * 0.6
    for _, path in ipairs(hunt.patrols) do
      for i = 2, #path do
        local a, b = path[i - 1], path[i]
        if a.inst == inst and b.inst == inst then
          local ax, ay = Pos.ToMap(a.x, a.y, mapID)
          local bx, by = Pos.ToMap(b.x, b.y, mapID)
          if ax and bx and (inBox(ax, ay) or inBox(bx, by)) then dashed(ax, ay, bx, by, PATROL) end
        end
      end
    end
    thick = saved
    M.patrolCount = n - before
  end
  if not route then M.count = n; return end

  -- from your character to the pin: only what is still ahead. The piece from you onto the road is drawn by
  -- drawHead (it moves with you); everything from the first route point on is drawn here.
  local pos = Pos.Player()
  local path = Follow.Remaining(route, Core.state, pos)
  M.lastPath = path
  ctx = { mapID = mapID, inst = inst, w = w, h = h, thick = thick, sig = path[1] and path[1].sig }
  if pos then lastX, lastY = pos.x, pos.y end
  for pi, part in ipairs(path) do
    local style = styleFor(part.mode)
    local pts = part.pts
    if style then
      local from = (pi == 1 and part.fixedFrom) and (part.fixedFrom + 1) or 2
      for i = from, #pts do
        local a, b = pts[i - 1], pts[i]
        if a.inst == inst and b.inst == inst then
          local ax, ay = Pos.ToMap(a.x, a.y, mapID)
          local bx, by = Pos.ToMap(b.x, b.y, mapID)
          if ax and bx and (inBox(ax, ay) or inBox(bx, by)) then dashed(ax, ay, bx, by, style) end
        end
      end
    end
    local leg = part.leg
    if leg and ICON[leg.mode] then
      -- where the step starts; for a hearth or teleport, where it lands
      local p = (leg.mode == "hearth" or leg.mode == "teleport") and leg.to or leg.from
      if p.inst == inst then
        local x, y = Pos.ToMap(p.x, p.y, mapID)
        icon(x, y, ICON[leg.mode])
      end
    end
  end
  -- the destination (your own pin draws itself: drawMine)
  local d = Core.dest
  if d and d.inst == inst and d.source ~= "pin" then
    local x, y = Pos.ToMap(d.x, d.y, mapID)
    if inBox(x, y) then
      if not pin then
        pin = overlay:CreateTexture(nil, "OVERLAY", nil, 7)
        pin:SetTexture(PATH .. "Arrived")
      end
      local s = thick * 7
      pin:SetSize(s, s)
      pin:ClearAllPoints()
      pin:SetPoint("BOTTOM", overlay, "TOPLEFT", x * w, -y * h - s * 0.07) -- the drawn point sits 7% above the image bottom
      pin:Show()
    end
  end
  M.count, M.staticCount = n, n
  M.drawHead()
end

-- the piece from you onto the road and on to the first route point: a few lines, redrawn as you move
function M.drawHead()
  hideHead()
  if not ctx or not route then return end
  local pos = Pos.Player()
  if not pos or pos.inst ~= ctx.inst then return end
  local path = Follow.Remaining(route, Core.state, pos)
  M.lastPath = path
  local part = path[1]
  if not part or not part.fixedFrom then return end
  if part.sig ~= ctx.sig then return M.Redraw() end -- passed a route point: draw it all again
  local style = styleFor(part.mode)
  if not style then return end
  local w, h, thick, mapID = ctx.w, ctx.h, ctx.thick, ctx.mapID
  local n = 0
  local function seg(ax, ay, bx, by)
    n = n + 1
    local l = headLines[n]
    if not l then
      l = overlay:CreateLine(nil, "OVERLAY")
      headLines[n] = l
    end
    l:SetThickness(thick)
    l:SetColorTexture(style.color[1], style.color[2], style.color[3], style.color[4])
    l:SetStartPoint("TOPLEFT", overlay, ax * w, -ay * h)
    l:SetEndPoint("TOPLEFT", overlay, bx * w, -by * h)
    l:Show()
  end
  for i = 2, math.min(part.fixedFrom, #part.pts) do
    local a, b = part.pts[i - 1], part.pts[i]
    local ax, ay = Pos.ToMap(a.x, a.y, mapID)
    local bx, by = Pos.ToMap(b.x, b.y, mapID)
    if ax and bx and (inBox(ax, ay) or inBox(bx, by)) then
      local dx, dy = (bx - ax) * w, (by - ay) * h
      local len = math.sqrt(dx * dx + dy * dy)
      if len > 0 then
        if style.on then
          local step = (style.on + style.off) * thick / 3
          local t0 = 0
          while t0 < len and n < 200 do
            local t1 = math.min(len, t0 + style.on * thick / 3)
            seg(ax + (bx - ax) * t0 / len, ay + (by - ay) * t0 / len, ax + (bx - ax) * t1 / len, ay + (by - ay) * t1 / len)
            t0 = t0 + step
          end
        else
          seg(ax, ay, bx, by)
        end
      end
    end
  end
  M.headX, M.headY = pos.x, pos.y
  lastX, lastY = pos.x, pos.y
  M.count = (M.staticCount or 0) + n
end

-- never let a drawing error pass silently: WoW hides Lua errors by default
-- your own GPS Forever pin (Pin.tga, the tip is the bottom centre), the same size on screen at any zoom
local function drawMine()
  local m = Core.MyPin and Core.MyPin()
  if not m or not WorldMapFrame or not ensure() then
    if M.minePin then M.minePin:Hide() end
    return
  end
  local mapID = WorldMapFrame:GetMapID()
  local x, y
  if mapID and mapInstance(mapID) == m.inst then x, y = Pos.ToMap(m.x, m.y, mapID) end
  if not M.minePin then
    M.minePin = overlay:CreateTexture(nil, "OVERLAY", nil, 7)
    M.minePin:SetTexture(PATH .. "Pin")
  end
  local w, h = overlay:GetWidth(), overlay:GetHeight()
  if not (x and inBox(x, y) and w and w > 0) then M.minePin:Hide() return end
  local cs = WorldMapFrame.ScrollContainer.GetCanvasScale and WorldMapFrame.ScrollContainer:GetCanvasScale() or 1
  if not cs or cs <= 0 then cs = 1 end
  local s = 34 / cs
  M.minePin:SetSize(s, s)
  M.minePin:ClearAllPoints()
  M.minePin:SetPoint("BOTTOM", overlay, "TOPLEFT", x * w, -y * h - s * 0.05)
  M.minePin:Show()
end

function M.Redraw()
  pcall(drawMine)
  local ok, err = pcall(draw)
  if not ok then
    M.why = "error: " .. tostring(err)
    if not M.errorShown then
      M.errorShown = true
      Core.Print("|cffff5555map line error:|r " .. tostring(err))
    end
  end
end

-- what /gps debug shows about the world map line
function M.Status()
  local c = canvas()
  return ("map %s, overlay %s (level %s over map %s, size %s x %s, shown %s), pieces %d%s"):format(
    tostring(M.mapID or (WorldMapFrame and WorldMapFrame:GetMapID())),
    overlay and "made" or "not made", overlay and tostring(overlay:GetFrameLevel()) or "-",
    c and tostring(c:GetFrameLevel()) or "-",
    overlay and math.floor(overlay:GetWidth() or 0) or 0, overlay and math.floor(overlay:GetHeight() or 0) or 0,
    overlay and tostring(overlay:IsVisible()) or "-", M.count or 0, M.why and (" – " .. M.why) or "")
end

function M.SetRoute(r)
  route = r
  lastMap = nil -- redraw on the next look at the map
  M.Redraw()
end

Core.Register(function(event, r)
  if event == "route" then
    M.SetRoute(r)
  elseif event == "progress" then
    M.Redraw()
  elseif event == "cleared" or event == "noroute" then
    M.SetRoute(nil)
  elseif event == "style" or event == "hold" or event == "questmode" or event == "pin" then
    M.Redraw()
  elseif event == "questlist" then
    -- only when the hunting area changed (quest updates come often)
    local a = ns.QuestNav and ns.QuestNav.Area and ns.QuestNav.Area()
    if a ~= M.lastArea then M.lastArea = a; M.Redraw() end
  end
end)

-- middle-click: set your pin, or remove it when clicking on it
local function cursor01(sc)
  if sc.GetNormalizedCursorPosition then return sc:GetNormalizedCursorPosition() end
  local c = canvas()
  if not c then return end
  local x, y = GetCursorPosition()
  local s = c:GetEffectiveScale()
  local w, h = c:GetWidth(), c:GetHeight()
  if not s or s == 0 or not w or w == 0 or not h or h == 0 then return end
  return (x / s - c:GetLeft()) / w, (c:GetTop() - y / s) / h
end

local function pxWide()
  local c = canvas()
  local sc = WorldMapFrame.ScrollContainer
  local cs = sc.GetCanvasScale and sc:GetCanvasScale() or 1
  return c and c:GetWidth() * cs or 0
end

local function middleClick()
  local sc = WorldMapFrame.ScrollContainer
  local x, y = cursor01(sc)
  return Core.MapMiddleClick(WorldMapFrame:GetMapID(), x, y, pxWide())
end

-- the game's own pin button catches clicks on itself: a middle click there removes the pin
function M.pinHandler(pin, action, button)
  if button ~= "MiddleButton" then return false end
  -- the game reports down, up and click: act once (on release), swallow the rest
  local acts = MapCanvasMixin and MapCanvasMixin.MouseAction
  local up = acts and acts.Up or 1
  if action ~= up then return true end
  if pin and pin.pinTemplate == "WaypointLocationPinTemplate" then
    Core.RemovePin()
  else
    middleClick()
  end
  return true
end

-- the pin key (asked 8 Dec): a key of your choice that, while the world map is open, puts your pin at the mouse
-- (or removes it when the mouse is on it). Set with the small button on the map; it is an override binding that
-- only exists while the map is open, so the key keeps its own job the rest of the time.
local pinBtn, keyBtn, capturing
local MODIFIER = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true,
  LMETA = true, RMETA = true, UNKNOWN = true }

local function keyLabel()
  if not keyBtn then return end
  local k = GPSForeverDB.pinKey
  keyBtn.fs:SetText(capturing and "|cffffd100Press a key...|r  (Esc: cancel)"
    or (k and ("Pin key: |cffffffff" .. k .. "|r") or "Pin key: |cff9d9d9dclick to set|r"))
  keyBtn:SetWidth(math.max(90, (keyBtn.fs:GetStringWidth() or 80) + 16))
end

local function applyKey()
  if not pinBtn or InCombatLockdown() then M.keyPending = true return end
  M.keyPending = nil
  ClearOverrideBindings(pinBtn)
  local k = GPSForeverDB.pinKey
  if k and WorldMapFrame:IsShown() then SetOverrideBindingClick(pinBtn, true, k, "GPSForeverPinKey") end
end
M.ApplyKey = applyKey

-- The button takes the keyboard ONLY while it waits for your key. A key script makes a frame take the keyboard, and
-- this button sits on the world map: with the script set all the time it swallowed every key while the map was open
-- (Esc, M, W/A/S/D — 9 Dec, "navigation is interfering with openmap ... I cant click esc ... cant move ... cant click
-- m"). So the script is set when you click the button and taken away again as soon as a key comes.
local onKey
local function stopCapture()
  capturing = false
  if keyBtn then
    keyBtn:SetScript("OnKeyDown", nil)
    keyBtn:EnableKeyboard(false)
    if keyBtn.SetPropagateKeyboardInput then pcall(keyBtn.SetPropagateKeyboardInput, keyBtn, true) end
  end
  keyLabel()
end
local function startCapture()
  capturing = true
  keyBtn:SetScript("OnKeyDown", onKey)
  keyBtn:EnableKeyboard(true)
  if keyBtn.SetPropagateKeyboardInput then pcall(keyBtn.SetPropagateKeyboardInput, keyBtn, false) end
  keyLabel()
end

-- where the pin key button sits: your dragged spot, or the top-left corner right of the round icon column that
-- map addons put at the map's left edge (8 Dec: the text ran over those icons)
function M.PlaceKeyButton()
  if not keyBtn then return end
  local pos = GPSForeverDB.pinKeyPos
  keyBtn:ClearAllPoints()
  keyBtn:SetPoint("TOPLEFT", WorldMapFrame.ScrollContainer, "TOPLEFT", pos and pos[1] or 64, pos and pos[2] or -8)
end

local function buildKey()
  pinBtn = CreateFrame("Button", "GPSForeverPinKey", UIParent)
  pinBtn:Hide()
  pinBtn:SetScript("OnClick", function()
    if WorldMapFrame:IsShown() and WorldMapFrame.ScrollContainer:IsMouseOver() then middleClick() end
  end)

  local sc = WorldMapFrame.ScrollContainer
  keyBtn = CreateFrame("Button", nil, sc, "BackdropTemplate")
  M.keyButton = keyBtn
  keyBtn:SetSize(110, 20)
  M.PlaceKeyButton()
  -- drag it anywhere on the map (map addons put their own buttons in different places); the spot is remembered
  keyBtn:SetMovable(true)
  keyBtn:RegisterForDrag("LeftButton")
  keyBtn:SetScript("OnDragStart", function(self) self.dragging = true; self:StartMoving() end)
  keyBtn:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self.dragging = false
    local x, y = (self:GetLeft() or 0) - (sc:GetLeft() or 0), (self:GetTop() or 0) - (sc:GetTop() or 0)
    GPSForeverDB.pinKeyPos = { math.floor(x + 0.5), math.floor(y + 0.5) }
    M.PlaceKeyButton()
  end)
  keyBtn:SetFrameLevel((sc:GetFrameLevel() or 0) + 2200)
  if keyBtn.SetBackdrop then
    keyBtn:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    keyBtn:SetBackdropColor(0.06, 0.07, 0.09, 0.85)
    keyBtn:SetBackdropBorderColor(0.82, 0.68, 0.45, 0.9)
  end
  keyBtn.fs = keyBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  keyBtn.fs:SetPoint("CENTER")
  keyBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  keyBtn:SetScript("OnClick", function(self, button)
    if button == "RightButton" then
      GPSForeverDB.pinKey = nil
      stopCapture()
      applyKey()
      return
    end
    if InCombatLockdown() then Core.Print("set the pin key after combat") return end
    if capturing then stopCapture() else startCapture() end
  end)
  onKey = function(_, key)
    if not capturing then stopCapture() return end
    if MODIFIER[key] then return end
    if key ~= "ESCAPE" then
      local mod = (IsAltKeyDown() and "ALT-" or "") .. (IsControlKeyDown() and "CTRL-" or "") .. (IsShiftKeyDown() and "SHIFT-" or "")
      GPSForeverDB.pinKey = mod .. key
    end
    stopCapture()
    applyKey()
  end
  keyBtn:EnableKeyboard(false)
  keyBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
    GameTooltip:AddLine("GPS Forever: pin key", 1, 1, 1)
    GameTooltip:AddLine("Click, then press a key. While the map is open, that key puts your pin where the mouse is, or removes it when the mouse is on your pin.", 0.8, 0.8, 0.8, true)
    GameTooltip:AddLine("With the map closed the key does its normal job.", 0.8, 0.8, 0.8, true)
    GameTooltip:AddLine("Right-click: no pin key", 0.18, 0.55, 1.0)
    GameTooltip:AddLine("Drag: move this button", 0.18, 0.55, 1.0)
    GameTooltip:Show()
  end)
  keyBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  keyLabel()

  WorldMapFrame:HookScript("OnShow", applyKey)
  WorldMapFrame:HookScript("OnHide", function()
    if capturing then stopCapture() end
    if InCombatLockdown() then M.keyPending = true else ClearOverrideBindings(pinBtn) end
  end)
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_REGEN_ENABLED")
  ev:SetScript("OnEvent", function() if M.keyPending then applyKey() end end)
end

local clickHooked
local function hookClicks()
  if clickHooked or not WorldMapFrame or not WorldMapFrame.ScrollContainer then return end
  clickHooked = true
  -- No Esc handling for the world map from here (9 Dec): putting it on UISpecialFrames, and later hiding it with
  -- HideUIPanel from a hook on the game's Esc pass, both tainted the map's own closing, so neither Esc nor M closed it.
  -- The map is the game's own UI panel; how it closes is left entirely to the game.
  WorldMapFrame.ScrollContainer:HookScript("OnMouseUp", function(_, button)
    if button == "MiddleButton" then middleClick() end
  end)
  if WorldMapFrame.AddGlobalPinMouseActionHandler then
    pcall(WorldMapFrame.AddGlobalPinMouseActionHandler, WorldMapFrame, M.pinHandler, 100)
  end
  buildKey()
end

-- a small frame that only runs while the map is open: redraw when the map, zoom or size changes
local function hook()
  if watcher or not WorldMapFrame then return end
  hookClicks()
  watcher = CreateFrame("Frame", nil, WorldMapFrame)
  local t = 0
  watcher:SetScript("OnUpdate", function(_, e)
    t = t + e
    if t < 0.05 then return end
    t = 0
    local m = WorldMapFrame:GetMapID()
    local sc = WorldMapFrame.ScrollContainer.GetCanvasScale and WorldMapFrame.ScrollContainer:GetCanvasScale() or 1
    local c = canvas()
    local w = c and c:GetWidth() or 0
    if m ~= lastMap or sc ~= lastScale or w ~= lastW then
      lastMap, lastScale, lastW = m, sc, w
      M.Redraw()
    elseif route then
      -- moving: only the piece from you onto the road follows you (smooth, no jumps)
      local pos = Pos.Player()
      if pos and (not lastX or Geo.Dist(pos.x, pos.y, lastX, lastY) >= 0.3) then
        local ok, err = pcall(M.drawHead)
        if not ok then M.why = "error: " .. tostring(err) end
      end
    end
  end)
  watcher:SetScript("OnShow", function() lastMap = nil end)
end

Core.OnLogin(function()
  if WorldMapFrame then
    hook()
  else
    local f = CreateFrame("Frame")
    f:RegisterEvent("ADDON_LOADED")
    f:SetScript("OnEvent", function(self, _, name)
      if name == "Blizzard_WorldMap" then hook(); self:UnregisterAllEvents() end
    end)
  end
end)
