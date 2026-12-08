-- GPS Forever: flight paths. Only flight masters you have discovered are used.
local _, ns = ...
local Graph = ns.Graph

local Flights = {}
ns.Flights = Flights

local function db() return GPSForeverDB.flights end

local FACTION = { Neutral = 0, Horde = 1, Alliance = 2 }

local function myFaction()
  return FACTION[UnitFactionGroup("player") or ""] or -1
end

-- flight masters the map API calls discovered on one continent: { [nodeID] = true }
local function apiKnown(inst)
  local out = {}
  local cont = ns.Pos.CONTINENT[inst]
  local nodes = cont and C_TaxiMap.GetTaxiNodesForMap and C_TaxiMap.GetTaxiNodesForMap(cont)
  for _, n in ipairs(nodes or {}) do
    if n.nodeID and not n.isUndiscovered then out[n.nodeID] = true end
  end
  return out
end

local function mineOK(t, mine)
  local f = FACTION[t[6]]
  return not f or f == 0 or f == mine
end

-- Is this flight master yours? What a flight map showed you wins (saved per node); before you have opened
-- a flight map on that continent, the map API's flag is used, unless a flight map once proved it wrong.
function Flights.IsKnown(id, apiSet)
  local d = db()
  local v = d.seen[id]
  if v ~= nil then return v end
  if d.api == "bad" then return false end
  return apiSet[id] == true
end

-- discovered flight masters on one continent: { {id, name, x, y, inst, zones} }
function Flights.Discovered(inst)
  local out = {}
  local mine = myFaction()
  local apiSet = apiKnown(inst)
  for id, t in pairs(ns.TAXI) do
    if t[1] == inst and mineOK(t, mine) and Flights.IsKnown(id, apiSet) then
      out[#out + 1] = { id = id, name = t[5], x = t[2], y = t[3], inst = t[1], zones = ns.Pos.Set(t[4]) }
    end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

-- direct flights: baked hops plus hops learned at flight masters, with measured times when we have them
function Flights.Links()
  local out, seen = {}, {}
  local times = db().times
  local function add(a, b, secs)
    local key = Graph.FlightKey(a, b)
    if seen[key] then return end
    seen[key] = true
    out[#out + 1] = { a = a, b = b, secs = times[key] or (secs and secs > 0 and secs) or nil }
  end
  local h = ns.TAXI_HOPS
  for i = 1, #h, 3 do add(h[i], h[i + 1], h[i + 2]) end
  for key, l in pairs(db().links) do add(l[1], l[2]) end
  return out
end

function Flights.MarkBad(a, b)
  db().bad[Graph.FlightKey(a, b)] = true
end

function Flights.Bad() return db().bad end

-- at a flight master: the open flight map shows every flight master you know on this continent
function Flights.OnTaxiMap(route, state)
  local d = db()
  local shown, slots, inst = {}, {}, nil
  for _, cont in pairs(ns.Pos.CONTINENT) do
    for _, n in ipairs(C_TaxiMap.GetAllTaxiNodes and C_TaxiMap.GetAllTaxiNodes(cont) or {}) do
      if n.nodeID then
        local known = n.state == Enum.FlightPathState.Current or n.state == Enum.FlightPathState.Reachable
        shown[n.nodeID] = known
        if n.slotIndex then slots[n.slotIndex] = n.nodeID end
        local t = ns.TAXI[n.nodeID]
        if t and known then inst = inst or t[1] end
      end
    end
  end
  if not inst then return false end

  -- every flight master of this continent: known only if the flight map says so
  local mine = myFaction()
  local apiSet = apiKnown(inst)
  local agree = true
  for id, t in pairs(ns.TAXI) do
    if t[1] == inst and mineOK(t, mine) then
      local known = shown[id] == true
      d.seen[id] = known
      if (apiSet[id] == true) ~= known then agree = false end
    end
  end
  d.api = agree and "ok" or "bad"

  -- how the hops go from here
  if GetNumRoutes and TaxiGetNodeSlot then
    for slot, id in pairs(slots) do
      if shown[id] then
        for hop = 1, GetNumRoutes(slot) or 0 do
          local a, b = slots[TaxiGetNodeSlot(slot, hop, true)], slots[TaxiGetNodeSlot(slot, hop, false)]
          if a and b then d.links[Graph.FlightKey(a, b)] = { a, b } end
        end
      end
    end
  end

  -- the planned flight leg: a hop to a place you cannot fly to is bad
  local leg = route and state and route.legs[state.leg]
  if leg and leg.mode ~= "flight" then leg = route.legs[state.leg + 1] end
  if leg and leg.mode == "flight" then
    for i = 2, #leg.points do
      local p, q = leg.points[i - 1], leg.points[i]
      if q.id and not shown[q.id] then
        Flights.MarkBad(p.id, q.id)
        return true -- reroute
      end
    end
  end
  -- a flight master that turned out unknown also needs a new route
  return route ~= nil
end

-- flight timing: called with the taxi state every tick
local takeoff
function Flights.Tick(onTaxi, pos, leg)
  if onTaxi and not takeoff then
    takeoff = { t = GetTime(), leg = leg }
  elseif not onTaxi and takeoff then
    local t, l = takeoff, takeoff.leg
    takeoff = nil
    if l and l.mode == "flight" and #l.points == 2 and pos and l.to.id then
      local dx, dy = pos.x - l.to.x, pos.y - l.to.y
      if dx * dx + dy * dy < 150 * 150 then
        db().times[Graph.FlightKey(l.from.id, l.to.id)] = math.floor(GetTime() - t.t + 0.5)
      end
    end
    return true -- landed
  end
  return false
end
