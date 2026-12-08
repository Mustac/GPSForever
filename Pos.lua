-- GPS Forever: where things are, in HereBeDragons world coordinates.
local _, ns = ...
local HBD = LibStub("HereBeDragons-2.0")

local Pos = {}
ns.Pos = Pos

local CONTINENT = { [0] = 1415, [1] = 1414 } -- uiMapID of each continent map
Pos.CONTINENT = CONTINENT

local function info(id) return id and C_Map.GetMapInfo(id) end

local function isTop(id)
  local i = info(id)
  return not i or i.mapType == nil or i.mapType <= Enum.UIMapType.Continent
end

local function parentOf(id)
  local i = info(id)
  local p = i and i.parentMapID
  if p and p ~= 0 then return p end
end

local zoneCache = {}
-- the map and its parents up to the zone (never the continent)
function Pos.ZonesOf(mapID)
  if not mapID then return {} end
  local s = zoneCache[mapID]
  if not s then
    s = ns.Route.ZoneSet(mapID, parentOf, isTop)
    zoneCache[mapID] = s
  end
  return s
end

-- the top zone-level map of mapID (what roads and exits are keyed by)
function Pos.ZoneOf(mapID)
  local id, last, guard = mapID, nil, 0
  while id and not isTop(id) and guard < 10 do
    last = id
    id = parentOf(id)
    guard = guard + 1
  end
  return last
end

-- the zone a world point really stands in (the continent map knows; zone maps overlap at their borders)
function Pos.ZoneUnder(x, y, inst)
  local cont = CONTINENT[inst]
  if not cont or not x or not C_Map.GetMapInfoAtPosition then return end
  local cx, cy = HBD:GetZoneCoordinatesFromWorld(x, y, cont, true)
  if not cx then return end
  local under = C_Map.GetMapInfoAtPosition(cont, cx, cy)
  if under and under.mapID and not isTop(under.mapID) then return Pos.ZoneOf(under.mapID) end
end

-- where your corpse lies (while you are a ghost): {x, y, inst, map, mx, my} or nil. Asked on your map, then the continent.
function Pos.Corpse()
  if not C_DeathInfo or not C_DeathInfo.GetCorpseMapPosition then return end
  local tries = { C_Map.GetBestMapForUnit("player") }
  local me = Pos.Player()
  if me and CONTINENT[me.inst] then tries[#tries + 1] = CONTINENT[me.inst] end
  for _, m in ipairs(tries) do
    local ok, v = pcall(C_DeathInfo.GetCorpseMapPosition, m)
    if ok and v then
      local x, y = v.x, v.y
      if (not x) and v.GetXY then x, y = v:GetXY() end
      if x and y and (x ~= 0 or y ~= 0) then
        local wx, wy, inst = Pos.FromMap(m, x, y)
        if wx then return { x = wx, y = wy, inst = inst, map = m, mx = x, my = y } end
      end
    end
  end
end

-- a set of zones for a point on any map; on a continent map, the zone under the point
function Pos.ZonesAt(mapID, x01, y01)
  if isTop(mapID) and C_Map.GetMapInfoAtPosition then
    local under = C_Map.GetMapInfoAtPosition(mapID, x01, y01)
    if under and under.mapID and not isTop(under.mapID) then return Pos.ZonesOf(under.mapID) end
    return {}
  end
  return Pos.ZonesOf(mapID)
end

function Pos.Player()
  local x, y, inst = HBD:GetPlayerWorldPosition()
  if not x or not y or not inst then return nil end
  local map = C_Map.GetBestMapForUnit("player")
  return { x = x, y = y, inst = inst, map = map, zones = Pos.ZonesOf(map), zone = Pos.ZoneOf(map) }
end

function Pos.FromMap(mapID, x01, y01)
  return HBD:GetWorldCoordinatesFromZone(x01, y01, mapID)
end

function Pos.ToMap(x, y, mapID)
  return HBD:GetZoneCoordinatesFromWorld(x, y, mapID, true)
end

-- a zone set from a list or a single zone id
function Pos.Set(...)
  local s = {}
  for i = 1, select("#", ...) do
    local z = select(i, ...)
    if z and z ~= 0 then s[z] = true end
  end
  return s
end
