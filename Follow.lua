-- GPS Forever: following a route (leg progress, off-route, arrow frame). Pure Lua.
local _, ns = ...
local Geo = ns.Geo
local floor, TAU = math.floor, 2 * math.pi

local Follow = {}
ns.Follow = Follow

Follow.DONE = 15        -- yards, walk leg reached
Follow.JUMP_DONE = 60   -- yards, after a boat/flight/hearth/teleport
Follow.OFFROUTE = 150
Follow.REROUTE_GAP = 5  -- seconds
Follow.RIDE_OFF = 400   -- yards from a boat's way (and from its dock) that means you are not on it
local RIDES = { flight = true, boat = true, zeppelin = true }
function Follow.OnTaxi() return UnitOnTaxi and UnitOnTaxi("player") or false end

local function near(pos, p, r)
  return pos.inst == p.inst and Geo.Dist(pos.x, pos.y, p.x, p.y) <= r
end

-- a lift's top and bottom are the same spot on the map: there the zone tells them apart
local function zoneOK(pos, p)
  if not p.zones or not pos.zones or not next(p.zones) then return true end
  for z in pairs(pos.zones) do
    if p.zones[z] then return true end
  end
  return false
end

-- returns state, event (nil | "legdone" | "arrived" | "offroute")
function Follow.Step(state, route, pos, now)
  if not pos or not route then return state, nil end
  local leg = route.legs[state.leg]
  if not leg then return state, nil end

  local r = leg.mode == "walk" and Follow.DONE or Follow.JUMP_DONE
  local sameSpot = leg.mode ~= "walk" and leg.from and leg.from.inst == leg.to.inst
    and Geo.Dist(leg.from.x, leg.from.y, leg.to.x, leg.to.y) < 30
  if near(pos, leg.to, r) and (not sameSpot or zoneOK(pos, leg.to)) then
    state.leg = state.leg + 1
    state.s, state.best = nil, nil
    if state.leg > #route.legs then return state, "arrived" end
    return state, "legdone"
  end

  if now - (state.lastReroute or 0) >= Follow.REROUTE_GAP then
    local off
    if leg.mode == "walk" then
      if pos.inst ~= leg.to.inst then
        off = true
      elseif Follow.STRAIGHT then
        -- no road to stay on: only going well away from where the walk ends counts
        local d = Geo.Dist(pos.x, pos.y, leg.to.x, leg.to.y)
        if not state.best or d < state.best then state.best = d end
        off = d > state.best + 2 * Follow.OFFROUTE
      else
        off = Geo.PolyDist(pos.x, pos.y, leg.points) > Follow.OFFROUTE
      end
    elseif RIDES[leg.mode] and leg.from then
      -- 12 Dec: a flight or boat is next but you are neither at its start nor on it (you went off another way, or
      -- landed somewhere else). Before this it never rerouted, and the line kept leading you back to that start.
      if pos.inst ~= leg.from.inst then
        off = pos.inst ~= leg.to.inst
      elseif Geo.Dist(pos.x, pos.y, leg.from.x, leg.from.y) > Follow.OFFROUTE then
        if leg.mode == "flight" then
          off = not Follow.OnTaxi()
        else
          off = Geo.PolyDist(pos.x, pos.y, leg.points) > Follow.RIDE_OFF
        end
      end
    end
    if off then
      state.lastReroute = now
      return state, "offroute"
    end
  end
  return state, nil
end

Follow.REACHED = 20    -- yards: a point along the route this close counts as passed
Follow.LOOKAHEAD = 30  -- yards: the arrow aims this far ahead along the route
Follow.BACK = 30       -- yards: how far behind your progress a road may still be matched

-- distance along the leg's points up to each point (cached on the leg)
local function cumulative(leg)
  if leg.cum then return leg.cum end
  local c, pts = { 0 }, leg.points
  for i = 2, #pts do c[i] = c[i - 1] + Geo.Dist(pts[i - 1].x, pts[i - 1].y, pts[i].x, pts[i].y) end
  leg.cum = c
  return c
end

-- the spot `s` yards along the leg
local function pointAt(leg, s)
  local pts, c = leg.points, cumulative(leg)
  for i = 2, #pts do
    if s <= c[i] then
      local len = c[i] - c[i - 1]
      local t = len > 0 and (s - c[i - 1]) / len or 1
      return pts[i - 1].x + (pts[i].x - pts[i - 1].x) * t, pts[i - 1].y + (pts[i].y - pts[i - 1].y) * t
    end
  end
  return leg.to.x, leg.to.y
end

-- the nearest spot on the road from where you are, not behind your progress: s, x, y
local function project(leg, state, pos)
  local pts, c = leg.points, cumulative(leg)
  local done = state and state.s or 0
  local best, bestS, bx, by = math.huge, done, nil, nil
  for i = 1, #pts - 1 do
    if c[i + 1] >= done - Follow.BACK then
      local a, b = pts[i], pts[i + 1]
      local vx, vy = b.x - a.x, b.y - a.y
      local len2 = vx * vx + vy * vy
      local t = len2 > 0 and ((pos.x - a.x) * vx + (pos.y - a.y) * vy) / len2 or 0
      if t < 0 then t = 0 elseif t > 1 then t = 1 end
      local px, py = a.x + vx * t, a.y + vy * t
      local d = Geo.Dist(pos.x, pos.y, px, py)
      if d < best then best, bestS, bx, by = d, c[i] + t * (c[i + 1] - c[i]), px, py end
    end
  end
  if not bx then bx, by = pointAt(leg, bestS) end
  return bestS, bx, by
end

-- how far along the leg you are (state.s, only grows): the nearest part of the route ahead of your
-- progress, and any point within REACHED yards counts as passed
function Follow.Progress(leg, state, pos)
  local pts, c = leg.points, cumulative(leg)
  local done = state.s or 0
  local s = project(leg, state, pos)
  for j = 2, #pts do
    if c[j] > s and c[j] <= s + 3 * Follow.REACHED
        and Geo.Dist(pos.x, pos.y, pts[j].x, pts[j].y) <= Follow.REACHED then
      s = c[j]
    end
  end
  if s > done then state.s = s end
  return state.s or s
end

-- Follow.STRAIGHT (asked 9 Dec "make arrow not follow road, just a point on the map and a straight arrow"): on a walk
-- the arrow points straight at where the walk ends (your goal, or the dock / flight master on the way) and the yards
-- shown are the straight distance. The line on the map still shows the way.

-- The line too (10 Dec "still strange lines", 12 Dec "the line is twitching a lot when I am moving"): on the walk you
-- are on, the line is drawn straight from where you are to where it ends, fresh each time. (The first try restarted
-- the walk from you every 2 yards off it, and every restart threw away and placed again all the minimap points.)
local function straightNow(route, state, pos)
  if not Follow.STRAIGHT or not route or not pos then return nil end
  local leg = route.legs[state and state.leg or 1]
  if leg and leg.mode == "walk" and leg.to and pos.inst == leg.to.inst then return leg end
end

-- yards left on a walk leg from where you are
function Follow.Left(leg, state, pos)
  if Follow.STRAIGHT then return Geo.Dist(pos.x, pos.y, leg.to.x, leg.to.y) end
  local s = Follow.Progress(leg, state, pos)
  local c = cumulative(leg)
  local x, y = pointAt(leg, s)
  return (c[#c] - s) + Geo.Dist(pos.x, pos.y, x, y)
end

-- where the arrow should point now
function Follow.Target(route, state, pos)
  local leg = route and route.legs[state.leg]
  if not leg then return nil end
  if leg.mode == "walk" then
    local s = Follow.Progress(leg, state, pos)
    if Follow.STRAIGHT then return leg.to.x, leg.to.y end
    return pointAt(leg, s + Follow.LOOKAHEAD)
  end
  -- boat/flight/...: first get to where it starts
  if pos.inst == leg.from.inst and Geo.Dist(pos.x, pos.y, leg.from.x, leg.from.y) > Follow.DONE then
    return leg.from.x, leg.from.y
  end
  return leg.to.x, leg.to.y
end

-- what is left to travel, for drawing: { {mode, pts = {{x,y,inst},...}, leg, fixedFrom, sig} }
-- The first part starts at the character, goes straight onto the road (the nearest spot, so the line slides along
-- smoothly as you move) and then follows the route's own points. pts[fixedFrom] on are route points that only change
-- when you pass one; `sig` names them, so a drawing can redraw just the piece from you onto the road.
function Follow.Remaining(route, state, pos)
  local out = {}
  if not route then return out end
  local first = state and state.leg or 1
  local sl = straightNow(route, state, pos)
  for li = first, #route.legs do
    local leg = route.legs[li]
    if li == first and sl then
      out[#out + 1] = { mode = "walk", pts = { { x = pos.x, y = pos.y, inst = pos.inst }, leg.to }, leg = leg,
        fixedFrom = 2, sig = li .. ":straight" }
    elseif li == first and pos and pos.inst == leg.from.inst then
      if leg.mode == "walk" then
        local s, px, py = project(leg, state, pos)
        local c = cumulative(leg)
        local pts = { { x = pos.x, y = pos.y, inst = pos.inst }, { x = px, y = py, inst = pos.inst } }
        local firstJ
        for j = 2, #leg.points do
          if c[j] > s then
            firstJ = firstJ or j
            pts[#pts + 1] = leg.points[j]
          end
        end
        if #pts == 2 then pts[3] = leg.to; firstJ = #leg.points end
        out[#out + 1] = { mode = "walk", pts = pts, leg = leg, fixedFrom = 3, sig = li .. ":" .. tostring(firstJ) }
      else
        if Geo.Dist(pos.x, pos.y, leg.from.x, leg.from.y) > Follow.DONE then
          out[#out + 1] = { mode = "walk", pts = { { x = pos.x, y = pos.y, inst = pos.inst }, leg.from },
            fixedFrom = 2, sig = "dock" .. li }
        end
        out[#out + 1] = { mode = leg.mode, pts = leg.points, leg = leg }
      end
    else
      out[#out + 1] = { mode = leg.mode, pts = leg.points, leg = leg }
    end
  end
  return out
end

-- where the line from you meets the route: the nearest spot on the road (walking), or where a boat/flight starts
-- Straight: where the walk ends, and `true` as 5th value: show it on the minimap edge while it is out of range
function Follow.Head(route, state, pos)
  local sl = straightNow(route, state, pos)
  if sl then return sl.to.x, sl.to.y, sl.to.inst, nil, true end
  local leg = route and pos and route.legs[state and state.leg or 1]
  if not leg or pos.inst ~= leg.from.inst then return nil end
  if leg.mode == "walk" then
    local s, x, y = project(leg, state, pos)
    return x, y, pos.inst, s
  end
  return leg.from.x, leg.from.y, leg.from.inst
end

-- fixed spots every `spacing` yards along the walking parts still ahead (for the minimap line): they sit at the
-- same place along the road whatever your position, so placing them again never makes the line jump.
-- { {x, y, inst, key} }, key names the spot (leg and step) so it can be told apart
function Follow.Anchors(route, state, pos, spacing, limit)
  local out = {}
  if not route then return out end
  limit = limit or 600
  local first = state and state.leg or 1
  local sl = straightNow(route, state, pos) -- straight: the walk you are on is drawn from the head alone
  for li = first, #route.legs do
    local leg = route.legs[li]
    if leg.mode == "walk" and #leg.points >= 2 and leg ~= sl then
      local c = cumulative(leg)
      local total = c[#c]
      local from = 0
      if li == first and pos and pos.inst == leg.from.inst then from = (project(leg, state, pos)) end
      local k = math.floor(from / spacing) + 1
      while k * spacing < total and #out < limit do
        local x, y = pointAt(leg, k * spacing)
        out[#out + 1] = { x = x, y = y, inst = leg.from.inst, key = li .. ":" .. k }
        k = k + 1
      end
      if #out >= limit then return out end
      out[#out + 1] = { x = leg.to.x, y = leg.to.y, inst = leg.to.inst, key = li .. ":end", legEnd = true }
    end
  end
  return out
end

-- sprite frame for a relative angle: 0 = ahead, frames turn counter-clockwise (left)
function Follow.Frame(rel, frames)
  return floor(rel / TAU * frames + 0.5) % frames
end
