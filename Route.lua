-- GPS Forever: shortest-time route over the travel graph, cut into legs.
local _, ns = ...
local Graph = ns.Graph

local Route = {}
ns.Route = Route

-- binary min-heap of {key, value}
local function push(h, k, v)
  local n = #h + 1
  h[n] = { k, v }
  while n > 1 do
    local p = math.floor(n / 2)
    if h[p][1] <= h[n][1] then break end
    h[p], h[n] = h[n], h[p]
    n = p
  end
end
local function pop(h)
  local top, n = h[1], #h
  h[1] = h[n]; h[n] = nil; n = n - 1
  local i = 1
  while true do
    local l, r, s = 2 * i, 2 * i + 1, i
    if l <= n and h[l][1] < h[s][1] then s = l end
    if r <= n and h[r][1] < h[s][1] then s = r end
    if s == i then break end
    h[i], h[s] = h[s], h[i]
    i = s
  end
  return top[1], top[2]
end

local TEXT = {
  boat = "Take the boat to %s", zeppelin = "Take the zeppelin to %s",
  tram = "Take the tram to %s", portal = "Use the portal to %s", lift = "Take the lift to %s",
}

local function legText(leg, last, info)
  local m = leg.mode
  if m == "walk" then
    if last.kind == "dest" then return last.label or "Go to your pin" end
    return "Go to " .. last.name
  elseif m == "flight" then
    return "Fly to " .. last.name
  elseif TEXT[m] then
    return TEXT[m]:format(info and info.place or last.name)
  elseif m == "hearth" then
    return "Use your Hearthstone (" .. (info and info.place or last.name) .. ")"
  elseif m == "teleport" then
    return "Cast " .. (info and info.spell or last.name)
  end
  return last.name
end

local function point(n)
  return { x = n.x, y = n.y, inst = n.inst, name = n.name, kind = n.kind, id = n.id, zones = n.zones }
end

-- route = {total, legs = {{mode, from, to, secs, points, text}}} or nil, "noroute"
-- smooth a walking line (Douglas-Peucker): drop points that bend it less than SMOOTH yards. The painted road points
-- sit on a ~30 yd grid, so a straight road came out as a zig-zag; real bends are far bigger and stay.
Route.SMOOTH = 12
local function segDist(p, a, b)
  local vx, vy = b.x - a.x, b.y - a.y
  local len2 = vx * vx + vy * vy
  local t = len2 > 0 and ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2 or 0
  if t < 0 then t = 0 elseif t > 1 then t = 1 end
  local dx, dy = p.x - (a.x + vx * t), p.y - (a.y + vy * t)
  return math.sqrt(dx * dx + dy * dy)
end

local function dp(pts, tol)
  if #pts <= 2 then return pts end
  local keep = { [1] = true, [#pts] = true }
  local stack = { { 1, #pts } }
  while #stack > 0 do
    local seg = table.remove(stack)
    local a, b = seg[1], seg[2]
    local worst, wi = 0, nil
    for k = a + 1, b - 1 do
      local d = segDist(pts[k], pts[a], pts[b])
      if d > worst then worst, wi = d, k end
    end
    if wi and worst > tol then
      keep[wi] = true
      stack[#stack + 1] = { a, wi }
      stack[#stack + 1] = { wi, b }
    end
  end
  local out = {}
  for k = 1, #pts do if keep[k] then out[#out + 1] = pts[k] end end
  return out
end
-- only road points may go: crossings, docks and other places on the way always stay, so the line is cut at them
-- and each piece is smoothed on its own
local function smooth(pts, tol)
  local out, from = { pts[1] }, 1
  for k = 2, #pts do
    if k == #pts or pts[k].kind ~= "road" then
      local piece = {}
      for m = from, k do piece[#piece + 1] = pts[m] end
      local sm = dp(piece, tol)
      for m = 2, #sm do out[#out + 1] = sm[m] end
      from = k
    end
  end
  return out
end
Route.Smooth = smooth

function Route.Find(world)
  if not world or not world.start or not world.dest then return nil, "noroute" end
  local g = Graph.Build(world)
  local dist, prev, prevEdge, done = { [1] = 0 }, {}, {}, {}
  local heap = {}
  push(heap, 0, 1)
  while #heap > 0 do
    local d, i = pop(heap)
    if not done[i] then
      done[i] = true
      if i == 2 then break end
      for _, e in ipairs(Graph.Edges(g, i)) do
        local nd = d + (e.cost or e.secs)
        local j = e.to
        if not done[j] and (not dist[j] or nd < dist[j]) then
          dist[j], prev[j], prevEdge[j] = nd, i, e
          push(heap, nd, j)
        end
      end
    end
  end
  if not done[2] then return nil, "noroute" end

  -- path back from dest
  local path, edges, i = { 2 }, {}, 2
  while i ~= 1 do
    table.insert(edges, 1, prevEdge[i])
    i = prev[i]
    table.insert(path, 1, i)
  end

  local legs, total = {}, 0
  local k = 1
  while k <= #edges do
    local mode = edges[k].mode
    local leg = { mode = mode, secs = 0, points = { point(g.nodes[path[k]]) } }
    local info = edges[k].info
    local merge = (mode == "walk" or mode == "flight")
    repeat
      leg.secs = leg.secs + edges[k].secs
      leg.points[#leg.points + 1] = point(g.nodes[path[k + 1]])
      k = k + 1
    until not merge or k > #edges or edges[k].mode ~= mode
    local first, last = g.nodes[path[k - #leg.points + 1]], g.nodes[path[k]]
    leg.from, leg.to = point(first), point(last)
    if mode == "walk" then leg.points = smooth(leg.points, Route.SMOOTH) end
    leg.info = info
    leg.text = legText(leg, last, info)
    legs[#legs + 1] = leg
    total = total + leg.secs
  end
  return { total = total, legs = legs }
end

-- the map and its parents up to the zone level (never the continent or world)
function Route.ZoneSet(mapID, parentOf, isTop)
  local s, id, guard = {}, mapID, 0
  while id and guard < 10 and not isTop(id) do
    s[id] = true
    id = parentOf(id)
    guard = guard + 1
  end
  return s
end
