-- GPS Forever: the route on the minimap, from your character on.
-- Invisible anchor points every few yards are placed by HereBeDragons-Pins (it handles zoom and rotation and
-- hides points off the minimap); a thin line is drawn between neighbouring points that are on the minimap.
local _, ns = ...
local Core, Pos, Geo, Follow = ns.Core, ns.Pos, ns.Geo, ns.Follow
local Pins = LibStub("HereBeDragons-Pins-2.0")

local D = { count = 0, lineCount = 0, places = 0 }
ns.MiniDots = D

local SPACING = 7      -- yards between points
local MAX = 220        -- points on the minimap at once
local RANGE = 500      -- yards from you
local REPLACE = 100    -- place again after you moved this far (points further ahead come into range)
local HEAD_MOVE = 0.3  -- yards: move the piece from you onto the road
local REF = "GPSForeverDots"

-- the points are fixed spots along the road (Follow.Anchors): each keeps its own marker frame until you pass it,
-- so placing them again never moves anything; only the piece from you onto the road follows you
local free, lines = {}, {}
local order = {}       -- the points on the minimap, in route order: { {key, f, x, y, inst, legEnd} }
local byKey = {}       -- [key] = entry
local headF            -- marker where the line from you meets the road
local lastX, lastY, headX, headY
local layer -- a frame over the minimap holding the lines

local function newMarker()
  local f = table.remove(free)
  if f then f:Show() return f end
  f = CreateFrame("Frame", nil, Minimap)
  f:SetSize(6, 6)
  local t = f:CreateTexture(nil, "OVERLAY")
  t:SetAllPoints()
  t:SetTexture("Interface\\AddOns\\GPSForever\\Dot")
  f.tex = t
  return f
end

local function line(i)
  if not layer then
    layer = CreateFrame("Frame", "GPSForeverMinimapLine", Minimap)
    layer:SetAllPoints(Minimap)
    layer:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 5)
  end
  local l = lines[i]
  if not l then
    l = layer:CreateLine(nil, "OVERLAY")
    lines[i] = l
  end
  return l
end

local function hideLines()
  for _, l in ipairs(lines) do l:Hide() end
  D.lineCount = 0
end

local function clear()
  Pins:RemoveAllMinimapIcons(REF)
  for _, e in ipairs(order) do e.f:Hide(); free[#free + 1] = e.f end
  order, byKey = {}, {}
  if headF then headF:Hide() end
  hideLines()
  D.count = 0
  D.head, D.nearest = nil, nil
  lastX, headX = nil, nil
end

-- draw the line: from you (the middle of the minimap) onto the road, then from point to point
function D.DrawLines()
  hideLines()
  local o = Core.Style()
  local c = o.color
  local dotted = o.miniStyle == "dotted"
  for _, e in ipairs(order) do
    e.f.tex:SetVertexColor(c[1], c[2], c[3], 1)
    e.f.tex:SetShown(dotted)
    e.f:SetSize(dotted and 5 or 2, dotted and 5 or 2)
  end
  local straight = D.head and D.head.straight
  if dotted and not straight then return end
  local n = 0
  local function piece(a, aPoint, b)
    n = n + 1
    local l = line(n)
    l:SetThickness(o.miniWidth or 2)
    l:SetColorTexture(c[1], c[2], c[3], 0.95)
    l:SetStartPoint(aPoint, a, 0, 0)
    l:SetEndPoint("CENTER", b, 0, 0)
    l:Show()
  end
  local headShown = headF and headF:IsShown()
  if headShown then
    piece(Minimap, "CENTER", headF)
    if not straight and order[1] and order[1].f:IsShown() then piece(headF, "CENTER", order[1].f) end
  end
  if dotted then D.lineCount = n return end
  for i = 2, #order do
    local a, b = order[i - 1], order[i]
    -- dashed: two pieces drawn, one left out (counted along the road, so the gaps stay put too)
    local gap = o.miniStyle == "dashed" and (b.step % 3 == 0)
    if not a.legEnd and a.f:IsShown() and b.f:IsShown() and not gap then piece(a.f, "CENTER", b.f) end
  end
  D.lineCount = n
end

-- the piece from you onto the road
local function placeHead(pos)
  local x, y, inst, _, straight = Follow.Head(Core.route, Core.state, pos)
  if not x then
    if headF then headF:Hide() end
    D.head = nil
    return
  end
  if not headF then
    headF = CreateFrame("Frame", nil, Minimap)
    headF:SetSize(2, 2)
  end
  -- straight: the head is where the walk ends, kept on the minimap edge while further away than the minimap shows;
  -- placed again only when that spot changes, so nothing moves but the line's end on the edge
  local h = D.head
  if not (h and h.x == x and h.y == y and h.inst == inst and h.straight == straight and headF:IsShown()) then
    Pins:AddMinimapIconWorld(REF, headF, inst, x, y, straight and true or false)
  end
  headF:Show()
  headX, headY = pos.x, pos.y
  D.head = { x = x, y = y, inst = inst, straight = straight }
  D.nearest = D.head
end

-- place the points ahead: keep the ones still ahead as they are, drop the passed ones, add new ones
function D.Place(force)
  local pos = Pos.Player()
  if not pos or not Core.route then return end
  local anchors = Follow.Anchors(Core.route, Core.state, pos, SPACING, MAX * 3)
  local want = {}
  local n = 0
  for _, a in ipairs(anchors) do
    if n >= MAX then break end
    if a.inst == pos.inst and Geo.Dist(pos.x, pos.y, a.x, a.y) <= RANGE then
      n = n + 1
      want[n] = a
    end
  end
  local firstKey = want[1] and want[1].key
  local moved = lastX and Geo.Dist(pos.x, pos.y, lastX, lastY) or math.huge
  local same = not force and (order[1] and order[1].key) == firstKey and moved < REPLACE and #order == n
  if not same then
    lastX, lastY = pos.x, pos.y
    D.places = D.places + 1
    local keep = {}
    for _, a in ipairs(want) do keep[a.key] = true end
    for _, e in ipairs(order) do
      if not keep[e.key] then
        Pins:RemoveMinimapIcon(REF, e.f)
        e.f:Hide()
        free[#free + 1] = e.f
        byKey[e.key] = nil
      end
    end
    order = {}
    for i, a in ipairs(want) do
      local e = byKey[a.key]
      if not e then
        e = { key = a.key, f = newMarker(), x = a.x, y = a.y, inst = a.inst, legEnd = a.legEnd }
        Pins:AddMinimapIconWorld(REF, e.f, a.inst, a.x, a.y, false)
        byKey[a.key] = e
      end
      e.step = tonumber(tostring(a.key):match(":(%d+)$")) or i
      order[i] = e
    end
    D.count = #order
  end
  placeHead(pos)
  D.DrawLines()
end

-- for tests and /gps debug
function D.Keys()
  local out = {}
  for i, e in ipairs(order) do out[i] = e.key end
  return out
end
function D.AnchorPos(i) local e = order[i] return e and e.x, e and e.y end

function D.SetRoute(route)
  clear()
  if route then D.Place(true) end
end

-- your own GPS Forever pin on the minimap (at the edge while it is further away than the minimap shows)
local PIN_REF = "GPSForeverPin"
function D.ShowMine()
  local m = Core.MyPin and Core.MyPin()
  if not m then
    if D.minePin then Pins:RemoveMinimapIcon(PIN_REF, D.minePin); D.minePin:Hide() end
    return
  end
  if not D.minePin then
    local f = CreateFrame("Frame", nil, Minimap)
    f:SetSize(18, 18)
    f:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 6)
    local t = f:CreateTexture(nil, "OVERLAY")
    t:SetTexture("Interface\\AddOns\\GPSForever\\Pin")
    t:SetAllPoints()
    D.minePin = f
  end
  Pins:AddMinimapIconWorld(PIN_REF, D.minePin, m.inst, m.x, m.y, true)
  D.minePin:Show()
end

Core.Register(function(event, route)
  if event == "route" then
    D.SetRoute(route)
  elseif event == "progress" then
    D.Place(true)
  elseif event == "cleared" or event == "noroute" then
    D.SetRoute(nil)
  elseif event == "style" and Core.route then
    D.DrawLines()
  end
  if event == "pin" or event == "cleared" or event == "route" then pcall(D.ShowMine) end
end)
Core.OnLogin(function() pcall(D.ShowMine) end)

local ticker = CreateFrame("Frame")
local acc, redraw = 0, 0
ticker:SetScript("OnUpdate", function(_, e)
  acc, redraw = acc + e, redraw + e
  if acc >= 0.05 and Core.route then
    acc = 0
    local pos = Pos.Player()
    if pos and (not headX or Geo.Dist(pos.x, pos.y, headX, headY) >= HEAD_MOVE) then
      D.Place(false) -- cheap when nothing was passed: only the piece from you moves
      redraw = 0
    end
  end
  -- points go on and off the minimap edge as it turns and zooms: refresh which pieces are drawn
  if redraw >= 0.1 and D.count > 0 then
    redraw = 0
    D.DrawLines()
  end
end)
