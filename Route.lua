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

-- the ground between two nodes (Terrain): a guess while searching, only for an edge the search is about to take.
-- limit: the extra seconds past which the edge loses anyway (a better way to its end is known); then it is
-- dropped for this search without finishing the guess, and false is returned.
local function guessGround(g, i, e, limit)
  local Terrain = ns.Terrain
  local a, b = g.nodes[i], g.nodes[e.to]
  if not Terrain or a.inst ~= b.inst or not Terrain.Has(a.inst) then e.ground = nil return true end
  local f = e.factor or 1
  local extra, over = Terrain.Extra(a.inst, a.x, a.y, b.x, b.y, nil, nil, nil,
    limit and limit * g.speed / f or nil)
  if over then return false end
  e.ground = nil
  if extra > 0 then
    e.cost = e.cost + extra / g.speed * f
    e.measure = true
  end
  return true
end

-- the least a yard toward the goal can cost (seconds), over every way of travel in this graph: the search's
-- estimate of what is left (A*) never says more than the real cost, so the found route stays the best one
local function minRate(g)
  local w, Dist = g.world, ns.Geo.Dist
  local rate = math.min(Graph.ROAD_FACTOR, Graph.OFFROAD_FACTOR, 1) / g.speed
  for i, list in pairs(g.special) do
    local a = g.nodes[i]
    for _, s in ipairs(list) do
      local b = g.nodes[s.to]
      if a.inst == b.inst and a.kind ~= "start" then
        local d = Dist(a.x, a.y, b.x, b.y)
        if d > 1 then rate = math.min(rate, (s.cost or s.secs) / d) end
      end
    end
  end
  return rate
end

-- A* over edge candidates. An edge whose ground is not checked yet goes in at its plain cost; only when it
-- comes out on top is the ground guessed (Terrain.Extra) and the edge put back at its real cost. So the ground is
-- read for the few edges the search is about to take, not for every edge it looks at.
local function search(g)
  local Dist = ns.Geo.Dist
  local dest = g.nodes[2]
  local rate = g.rate or minRate(g)
  g.rate = rate
  local function h(j)
    local n = g.nodes[j]
    if n.inst ~= dest.inst then return 0 end
    return Dist(n.x, n.y, dest.x, dest.y) * rate
  end
  local best, prev, prevEdge, done = { [1] = 0 }, {}, {}, {}
  local heap = {}
  push(heap, h(1), { 1, nil, nil, 0 })
  while #heap > 0 do
    local _, c = pop(heap)
    local j, i, e, gj = c[1], c[2], c[3], c[4]
    if not done[j] then
      if e and e.ground then
        local limit = best[j] and best[j] - best[i] - e.cost
        if guessGround(g, i, e, limit) then
          local nd = best[i] + e.cost
          if not best[j] or nd < best[j] then best[j] = nd end
          push(heap, nd + h(j), { j, i, e, nd })
        end
      else
        done[j] = true
        if i then prev[j], prevEdge[j] = i, e end
        best[j] = gj
        if j == 2 then break end
        for _, ed in ipairs(Graph.Edges(g, j)) do
          local k = ed.to
          if not done[k] then
            local nd = gj + (ed.cost or ed.secs)
            -- an unchecked edge may still turn out dearer: keep it as a candidate whatever is known so far
            if ed.ground or not best[k] or nd < best[k] then
              if not ed.ground then best[k] = nd end
              push(heap, nd + h(k), { k, j, ed, nd })
            end
          end
        end
      end
    end
  end
  if not done[2] then return nil end
  local path, edges, i = { 2 }, {}, 2
  while i ~= 1 do
    table.insert(edges, 1, prevEdge[i])
    i = prev[i]
    table.insert(path, 1, i)
  end
  return path, edges, best[2]
end

-- a walk over a cliff on the found route is measured for real (Terrain.Path); when the real way round costs more
-- than the guess, the search runs again with it, so a road round a mountain can still win
Route.MEASURE_ROUNDS = 4
local function measure(g, path, edges)
  local changed = 0
  for k, e in ipairs(edges) do
    local a, b = g.nodes[path[k]], g.nodes[path[k + 1]]
    if e.measure and not e.way and ns.Geo.Dist(a.x, a.y, b.x, b.y) > ns.Terrain.MAX_YARDS then
      e.measure = nil
    elseif e.measure and not e.way then
      local pts, yards, weighted = ns.Terrain.Path(a.inst, a.x, a.y, b.x, b.y)
      e.measure = nil
      if pts then
        e.way = pts
        e.secs = yards / g.speed
        local cost = weighted / g.speed * (e.factor or 1)
        if cost > e.cost then changed = changed + cost - e.cost end
        e.cost = cost
      end
    end
  end
  return changed
end

function Route.Find(world)
  if not world or not world.start or not world.dest then return nil, "noroute" end
  local g = Graph.Build(world)
  local path, edges, cost
  for _ = 1, Route.MEASURE_ROUNDS do
    path, edges, cost = search(g)
    -- search again only when the real ways round cost noticeably more than guessed (each search is the slow part)
    if not path or measure(g, path, edges) <= 2 + 0.03 * cost then break end
  end
  if not path then return nil, "noroute" end

  local legs, total = {}, 0
  local k = 1
  while k <= #edges do
    local mode = edges[k].mode
    local startK = k
    local leg = { mode = mode, secs = 0, points = { point(g.nodes[path[k]]) } }
    local info = edges[k].info
    local merge = (mode == "walk" or mode == "flight")
    repeat
      leg.secs = leg.secs + edges[k].secs
      local way = edges[k].way
      if way then
        local inst = g.nodes[path[k + 1]].inst
        for w = 2, #way - 1 do
          leg.points[#leg.points + 1] = { x = way[w].x, y = way[w].y, inst = inst, kind = "ground", name = "round the hills" }
        end
      end
      leg.points[#leg.points + 1] = point(g.nodes[path[k + 1]])
      k = k + 1
    until not merge or k > #edges or edges[k].mode ~= mode
    local first, last = g.nodes[path[startK]], g.nodes[path[k]]
    leg.from, leg.to = point(first), point(last)
    if mode == "walk" then
      leg.points = smooth(leg.points, Route.SMOOTH)
      -- straight (9 Dec, "it should show straight line now, that's what we agreed"): a walk is drawn and followed as
      -- one straight line from where it starts to where it ends; the roads still choose which way is quickest
      if world.straight and #leg.points > 2 then leg.points = { leg.points[1], leg.points[#leg.points] } end
    end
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
