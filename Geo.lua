-- GPS Forever: pure geometry on HereBeDragons world coordinates
-- (yards; x grows to the west, y grows to the north).
local _, ns = ...
local sqrt, atan2, PI = math.sqrt, math.atan2, math.pi
local TAU = 2 * PI

local Geo = {}
ns.Geo = Geo

function Geo.Dist(x1, y1, x2, y2)
  local dx, dy = x2 - x1, y2 - y1
  return sqrt(dx * dx + dy * dy)
end

-- 0 = north, growing to the west, range [0, 2pi): same as GetPlayerFacing()
-- and HereBeDragons:GetWorldVector.
function Geo.Bearing(ox, oy, dx, dy)
  local a = atan2(-(dx - ox), dy - oy)
  if a > 0 then return TAU - a end
  return -a
end

function Geo.SegDist(px, py, ax, ay, bx, by)
  local vx, vy = bx - ax, by - ay
  local len2 = vx * vx + vy * vy
  local t = 0
  if len2 > 0 then
    t = ((px - ax) * vx + (py - ay) * vy) / len2
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
  end
  return Geo.Dist(px, py, ax + vx * t, ay + vy * t)
end

-- distance to a polyline {{x=,y=},...}; returns distance, segment index
function Geo.PolyDist(px, py, pts)
  local n = #pts
  if n == 0 then return math.huge, 0 end
  if n == 1 then return Geo.Dist(px, py, pts[1].x, pts[1].y), 1 end
  local best, bi = math.huge, 1
  for i = 1, n - 1 do
    local a, b = pts[i], pts[i + 1]
    local d = Geo.SegDist(px, py, a.x, a.y, b.x, b.y)
    if d < best then best, bi = d, i end
  end
  return best, bi
end

-- angle of a bearing relative to the facing: 0 = ahead, positive = to the left, (-pi, pi]
function Geo.RelAngle(bearing, facing)
  local r = (bearing - facing) % TAU
  if r > PI then r = r - TAU end
  return r
end
