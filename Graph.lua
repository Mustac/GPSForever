-- GPS Forever: the travel graph. Pure Lua, no game calls.
-- Nodes: start, dest, zone exits, roads, flight masters, transport docks,
-- hearth and teleport arrival points. Edges are made on demand (Graph.Edges)
-- so a route search only pays for the nodes it actually visits.
local _, ns = ...
local Dist = ns.Geo.Dist

local Graph = {}
ns.Graph = Graph

Graph.ROAD_FACTOR = 0.9      -- search cost of road yards (prefer roads a little)
-- search cost of straight off-road yards. Roads win only when at most ~40% longer than cutting across
-- (8 Dec: with 1.8 / 0.75 a 504 yd walk over open grass in Arathi was sent round a 757 yd road)
Graph.OFFROAD_FACTOR = 1.25
Graph.OFFROAD_EXIT = 300     -- seconds added to the search cost of a crossing with no road
Graph.SHORT_TRIP = 250       -- yards: a goal this near in the same zone is walked to in a straight line (no road detour)
Graph.FLIGHT_DETOUR = 1.25
Graph.WAIT = { boat = 120, zeppelin = 120, tram = 60, portal = 5 }
Graph.CAST = 35 -- hearth/teleport: cast + loading screen
Graph.AVOID = { boat = "boat", zeppelin = "boat", tram = "tram", flight = "flight",
  hearth = "hearth", teleport = "teleport" }
local SUFFIX = { boat = " dock", zeppelin = " zeppelin tower", tram = " tram", portal = " portal", lift = " lift" }

function Graph.FlightKey(a, b)
  if a > b then a, b = b, a end
  return a .. "-" .. b
end

local function avoided(world, mode)
  local k = Graph.AVOID[mode]
  return k and world.avoid and world.avoid[k]
end

local function bucket(t, inst, zone)
  local bi = t[inst]
  if not bi then bi = {}; t[inst] = bi end
  local bz = bi[zone]
  if not bz then bz = {}; bi[zone] = bz end
  return bz
end

function Graph.Build(world)
  local g = { nodes = {}, special = {}, edges = {}, world = world,
    nonRoad = {}, roads = {}, speed = world.speed or 7 }
  local nodes = g.nodes

  local function add(n, isRoad)
    nodes[#nodes + 1] = n
    local i = #nodes
    g.special[i] = {}
    if isRoad then
      local b = bucket(g.roads, n.inst, n.zone)
      b[#b + 1] = i
    else
      for z in pairs(n.zones or {}) do
        local b = bucket(g.nonRoad, n.inst, z)
        b[#b + 1] = i
      end
    end
    return i
  end
  local function special(from, to, secs, mode, info, cost)
    local s = g.special[from]
    s[#s + 1] = { to = to, secs = secs, cost = cost or secs, mode = mode, info = info }
  end

  local st, de = world.start, world.dest
  add({ kind = "start", x = st.x, y = st.y, inst = st.inst, zones = st.zones, name = "you" })
  add({ kind = "dest", x = de.x, y = de.y, inst = de.inst, zones = de.zones, name = de.name or "your pin", label = de.label })

  local speed = world.speed or 7
  for _, e in ipairs(world.exits or {}) do
    if e.a then
      -- two ends, one in each zone, and the real walk between them
      local a = add({ kind = "exit", x = e.a.x, y = e.a.y, inst = e.a.inst, zones = e.a.zones, name = e.name or "the zone border" })
      local b = add({ kind = "exit", x = e.b.x, y = e.b.y, inst = e.b.inst, zones = e.b.zones, name = e.name or "the zone border" })
      local secs = (e.yards or Dist(e.a.x, e.a.y, e.b.x, e.b.y)) / speed
      local cost = secs + (e.offroad and Graph.OFFROAD_EXIT or 0)
      special(a, b, secs, "walk", nil, cost)
      if not e.oneway then special(b, a, secs, "walk", nil, cost) end
    else
      add({ kind = "exit", id = e.id, x = e.x, y = e.y, inst = e.inst, zones = e.zones, name = e.name })
    end
  end

  -- flights
  if not avoided(world, "flight") then
    local byId = {}
    for _, f in ipairs(world.flights or {}) do
      byId[f.id] = add({ kind = "flight", id = f.id, x = f.x, y = f.y, inst = f.inst, zones = f.zones, name = f.name })
    end
    local bad = world.badFlights or {}
    local fs = world.flightSpeed or 30
    for _, l in ipairs(world.flightLinks or {}) do
      local a, b = byId[l.a], byId[l.b]
      if a and b and not bad[Graph.FlightKey(l.a, l.b)] then
        local na, nb = nodes[a], nodes[b]
        local secs = l.secs or Graph.FLIGHT_DETOUR * Dist(na.x, na.y, nb.x, nb.y) / fs
        special(a, b, secs, "flight")
        special(b, a, secs, "flight")
      end
    end
  end

  -- boats, zeppelins, tram, portals
  for _, t in ipairs(world.transports or {}) do
    if not avoided(world, t.kind) then
      local suf = SUFFIX[t.kind] or ""
      local label = t.label and t.label ~= "" and t.label
      local a = add({ kind = "dock", x = t.a.x, y = t.a.y, inst = t.a.inst, zones = t.a.zones, name = label or t.a.name .. suf })
      local b = add({ kind = "dock", x = t.b.x, y = t.b.y, inst = t.b.inst, zones = t.b.zones, name = label or t.b.name .. suf })
      local secs = (t.secs or 60) + (t.wait or Graph.WAIT[t.kind] or 0)
      special(a, b, secs, t.kind, { place = t.b.name })
      if not t.oneway then special(b, a, secs, t.kind, { place = t.a.name }) end
    end
  end

  -- hearthstone and teleports: only from where you stand
  local h = world.hearth
  if h and h.ready and not avoided(world, "hearth") then
    local i = add({ kind = "hearth", x = h.x, y = h.y, inst = h.inst, zones = h.zones, name = h.name })
    special(1, i, Graph.CAST, "hearth", { place = h.name })
  end
  if not avoided(world, "teleport") then
    for _, tp in ipairs(world.teleports or {}) do
      if tp.ready then
        local i = add({ kind = "tele", x = tp.x, y = tp.y, inst = tp.inst, zones = tp.zones, name = tp.city or tp.name })
        special(1, i, Graph.CAST, "teleport", { spell = tp.name, spellID = tp.spellID })
      end
    end
  end

  -- roads
  local roadIndex = {}
  for _, r in ipairs(world.roads or {}) do
    roadIndex[r.id] = add({ kind = "road", id = r.id, x = r.x, y = r.y, inst = r.inst, zone = r.zone,
      zones = { [r.zone] = true }, links = r.links, name = "road" }, true)
  end
  g.roadIndex = roadIndex
  return g
end

-- edges out of node i: { {to, secs, mode, info}, ... }
function Graph.Edges(g, i)
  local cached = g.edges[i]
  if cached then return cached end
  local nodes, n, speed = g.nodes, g.nodes[i], g.speed
  local out, seen = {}, { [i] = true }
  for _, s in ipairs(g.special[i]) do out[#out + 1] = s end

  local function walk(j, factor)
    if seen[j] then return end
    seen[j] = true
    local m = nodes[j]
    if m.kind == "start" then return end
    local secs = Dist(n.x, n.y, m.x, m.y) / speed
    -- off the road links the ground may be in the way: Route checks it (Terrain) only for edges it would use
    out[#out + 1] = { to = j, secs = secs, cost = factor * secs, mode = "walk", factor = factor,
      ground = factor ~= Graph.ROAD_FACTOR or nil }
  end

  -- a short trip: straight to the goal. The painted road points are only about 30 yd exact, so a detour to one
  -- next to you sent the line off the real road for nothing.
  if n.kind == "start" then
    local d = nodes[2]
    if d and d.inst == n.inst and Dist(n.x, n.y, d.x, d.y) <= Graph.SHORT_TRIP then
      local shared = false
      for z in pairs(n.zones or {}) do if d.zones and d.zones[z] then shared = true break end end
      if shared then
        walk(2, 1)
        g.edges[i] = out
        return out
      end
    end
  end

  local nr, rd = g.nonRoad[n.inst], g.roads[n.inst]
  if n.kind == "road" then
    for _, id in ipairs(n.links or {}) do
      local j = g.roadIndex[id]
      if j then walk(j, Graph.ROAD_FACTOR) end
    end
    for _, j in ipairs(nr and nr[n.zone] or {}) do walk(j, Graph.OFFROAD_FACTOR) end
  elseif n.kind ~= "dest" then
    for z in pairs(n.zones or {}) do
      for _, j in ipairs(nr and nr[z] or {}) do walk(j, Graph.OFFROAD_FACTOR) end
      for _, j in ipairs(rd and rd[z] or {}) do walk(j, Graph.OFFROAD_FACTOR) end
    end
  end
  g.edges[i] = out
  return out
end
