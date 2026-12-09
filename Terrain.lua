-- GPS Forever: where you can walk. Data/Terrain.lua holds a grid read from the game's own ground (heights and water,
-- tools/terrain): 16.67 yd cells, each open, water, too steep (cliffs, mountains) or deep water. Pure Lua, no game calls.
--   Terrain.Class(inst, x, y)            the cell's class (0 where there is no data)
--   Terrain.Extra(inst, x1, y1, x2, y2)  yards a straight walk costs beyond its length (cheap estimate for the search)
--   Terrain.Path(inst, x1, y1, x2, y2)   a walk round what is in the way: points, yards, weighted yards
-- World coordinates are HereBeDragons': x grows west, y grows north.
local _, ns = ...
local floor, sqrt, max, min, abs = math.floor, math.sqrt, math.max, math.min, math.abs

local T = {}
ns.Terrain = T

T.OPEN, T.WATER, T.STEEP, T.DEEP = 0, 1, 2, 3
-- what a yard in each class costs, in yards of open ground: swimming is slower; steep ground and deep water are
-- for the search "nearly never" (a path still goes over them when nothing else gets there)
T.COST = { [0] = 1, [1] = 1.5, [2] = 60, [3] = 80 }
-- the quick estimate used while searching (Extra) is milder: a line over a cliff is often a few yards from a way
-- round it. The route's own walks are then measured for real (Path) and searched again if they cost more.
T.GUESS = { [0] = 1, [1] = 1.5, [2] = 4, [3] = 6 }
T.MAX_NODES = 8000
T.MAX_YARDS = 2500 -- a walk longer than this is not measured (Path): it keeps the search's guess
-- the path search leans toward the goal (weighted A*): a little less than the shortest way round, many times faster
T.LEAN = 1.4

local decoded, cache, cached = {}, {}, 0
function T.Reset() decoded, cache, cached = {}, {}, 0 end

local function data() return ns.TerrainData end

-- T.enabled = false switches terrain off (Core sets it from GPSForeverDB.terrain, /gps terrain on|off)
function T.Has(inst)
  if T.enabled == false then return false end
  local d = data()
  return d ~= nil and d[inst] ~= nil
end

-- a tile's string into a 1024-cell table, or a single number for a tile all one class
local function decode(s)
  if #s == 1 then return tonumber(s) end
  local t, n = {}, 0
  for run in s:gmatch("[^,]+") do
    local c = tonumber(run:sub(1, 1))
    local count = #run > 1 and tonumber(run:sub(2)) or 1
    for _ = 1, count do
      n = n + 1
      t[n] = c
    end
  end
  return t
end

-- the class of global cell (row, col): rows from the north edge, cols from the west edge of the 64x64 tile map
local function cell(inst, r, c)
  local d = data()
  local di = d and d[inst]
  if not di then return 0 end
  local cells = d.cells or 32
  local tr, tc = floor(r / cells), floor(c / cells)
  if tr < 0 or tc < 0 or tr > 63 or tc > 63 then return 0 end
  local key = tr * 64 + tc
  local di2 = decoded[inst]
  if not di2 then di2 = {}; decoded[inst] = di2 end
  local t = di2[key]
  if t == nil then
    local s = di[key]
    t = s and decode(s) or 0
    di2[key] = t
  end
  if type(t) == "number" then return t end
  return t[(r - tr * cells) * cells + (c - tc * cells) + 1] or 0
end

local function size()
  local d = data()
  local tile = d and d.tile or 1600 / 3
  local cells = d and d.cells or 32
  return tile / cells, cells
end

local function toCell(x, y)
  local cs, cells = size()
  local per = cs * cells
  return floor((32 - y / per) * cells), floor((32 - x / per) * cells)
end
local function center(r, c)
  local cs, cells = size()
  local per = cs * cells
  return (32 - (c + 0.5) / cells) * per, (32 - (r + 0.5) / cells) * per
end

function T.Class(inst, x, y)
  if not T.Has(inst) then return 0 end
  local r, c = toCell(x, y)
  return cell(inst, r, c)
end

-- yards beyond the straight length, sampled every half cell. The ends' own cells are not counted (you are standing
-- there, so it is ground you can be on) unless countA / countB: a bend in the middle of a way is not a place you stand.
-- With a limit it stops once past it (returns extra, true): the search only needs to know the line is no good.
function T.Extra(inst, x1, y1, x2, y2, costs, countA, countB, limit)
  local d = data()
  local di = d and d[inst]
  if not di then return 0 end
  local guess = not costs
  costs = costs or T.GUESS
  local cells, per = d.cells or 32, d.tile or 1600 / 3
  local cs = per / cells
  local dx, dy = x2 - x1, y2 - y1
  local len = sqrt(dx * dx + dy * dy)
  -- the search's guess samples once a cell, a measured way twice
  local n = floor(len / (guess and cs or cs * 0.5))
  if n < 2 then return 0 end
  -- every tile under the line all open: nothing in the way
  do
    local tr1, tc1 = floor((32 - y1 / per)), floor((32 - x1 / per))
    local tr2, tc2 = floor((32 - y2 / per)), floor((32 - x2 / per))
    local open = true
    for tr = min(tr1, tr2), max(tr1, tr2) do
      for tc = min(tc1, tc2), max(tc1, tc2) do
        if di[tr * 64 + tc] ~= nil then open = false break end
      end
      if not open then break end
    end
    if open then return 0 end
  end
  local step = len / n
  -- cell coordinates as floats: rows from the north, cols from the west
  local fr, fc = (32 - y1 / per) * cells, (32 - x1 / per) * cells
  local dr, dc = -dy / per * cells / n, -dx / per * cells / n
  local r1, c1 = floor(fr), floor(fc)
  local r2, c2 = floor(fr + dr * n), floor(fc + dc * n)
  local dec = decoded[inst]
  if not dec then dec = {}; decoded[inst] = dec end
  local extra, lastR, lastC, lastM = 0, nil, nil, 1
  local tkey, tdata = nil, nil
  for k = 1, n - 1 do
    local r, c = floor(fr + dr * k), floor(fc + dc * k)
    local m
    if r == lastR and c == lastC then
      m = lastM
    else
      local tr, tc = floor(r / cells), floor(c / cells)
      local key = tr * 64 + tc
      if key ~= tkey then
        tkey = key
        tdata = dec[key]
        if tdata == nil then
          local str = (tr >= 0 and tc >= 0 and tr < 64 and tc < 64) and di[key]
          tdata = str and decode(str) or 0
          dec[key] = tdata
        end
      end
      local cls
      if type(tdata) == "number" then cls = tdata
      else cls = tdata[(r - tr * cells) * cells + (c - tc * cells) + 1] or 0 end
      m = costs[cls] or 1
      if (not countA and r == r1 and c == c1) or (not countB and r == r2 and c == c2) then m = 1 end
      lastR, lastC, lastM = r, c, m
    end
    if m > 1 then
      extra = extra + (m - 1) * step
      if limit and extra > limit then return extra, true end
    end
  end
  return extra
end

-- binary heap keyed by f
local function push(h, k, v)
  local n = #h + 1
  h[n] = { k, v }
  while n > 1 do
    local p = floor(n / 2)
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
  return top[2]
end

local DIRS = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 }, { -1, -1 }, { -1, 1 }, { 1, -1 }, { 1, 1 } }
local SQ2 = sqrt(2)

-- A* over the cells in a box round the two ends. Returns points (the ends exact, bends at cell centres, pulled
-- straight wherever a straight piece costs no more than the cells it replaces), yards walked, weighted yards.
-- nil when there is no data or the box runs out of room.
-- ways already measured, by their ends to the yard: a reroute while you walk measures the same later steps again
local function pathKey(inst, x1, y1, x2, y2)
  return inst .. ":" .. floor(x1) .. ":" .. floor(y1) .. ":" .. floor(x2) .. ":" .. floor(y2)
end
local find
function T.Path(inst, x1, y1, x2, y2)
  if not T.Has(inst) then return nil end
  local key = pathKey(inst, x1, y1, x2, y2)
  local hit = cache[key]
  if hit then return hit[1], hit[2], hit[3] end
  local pts, yards, weighted = find(inst, x1, y1, x2, y2)
  if cached >= 300 then cache, cached = {}, 0 end
  cache[key] = { pts, yards, weighted }
  cached = cached + 1
  return pts, yards, weighted
end

function find(inst, x1, y1, x2, y2)
  local cs, cells = size()
  local r1, c1 = toCell(x1, y1)
  local r2, c2 = toCell(x2, y2)
  local span = max(abs(r2 - r1), abs(c2 - c1))
  local margin = max(30, span)  -- room to go round: a cliff wall can run far to the side
  local rlo, rhi = min(r1, r2) - margin, max(r1, r2) + margin
  local clo, chi = min(c1, c2) - margin, max(c1, c2) + margin
  local W = chi - clo + 1
  local COST = T.COST
  local function id(r, c) return (r - rlo) * W + (c - clo) end
  local function h(r, c)
    local dr, dc = abs(r - r2), abs(c - c2)
    return (max(dr, dc) + (SQ2 - 1) * min(dr, dc)) * cs * T.LEAN
  end
  local g, from, closed = {}, {}, {}
  local s, goal = id(r1, c1), id(r2, c2)
  g[s] = 0
  local heap = { { h(r1, c1), s } }
  local count = 0
  while #heap > 0 do
    local cur = pop(heap)
    if not closed[cur] then
      closed[cur] = true
      if cur == goal then break end
      count = count + 1
      if count > T.MAX_NODES then return nil end
      local r, c = rlo + floor(cur / W), clo + cur % W
      for _, d in ipairs(DIRS) do
        local nr, nc = r + d[1], c + d[2]
        local diag = d[1] ~= 0 and d[2] ~= 0
        -- no slipping diagonally between two cliff cells that touch at a corner
        local squeeze = diag and (COST[cell(inst, r + d[1], c)] or 1) >= COST[2]
          and (COST[cell(inst, r, c + d[2])] or 1) >= COST[2]
        if not squeeze and nr >= rlo and nr <= rhi and nc >= clo and nc <= chi then
          local nid = id(nr, nc)
          if not closed[nid] then
            local cls = (nid == goal) and 0 or cell(inst, nr, nc)
            local step = diag and cs * SQ2 or cs
            local ng = g[cur] + step * (COST[cls] or 1)
            if not g[nid] or ng < g[nid] then
              g[nid], from[nid] = ng, cur
              push(heap, ng + h(nr, nc), nid)
            end
          end
        end
      end
    end
  end
  if not closed[goal] then return nil end

  -- the cells back from the goal, as points; their weighted yards so far (to pull the line straight fairly)
  local chain = {}
  local cur = goal
  while cur do
    table.insert(chain, 1, cur)
    cur = from[cur]
  end
  local pts, acc = {}, {}
  for k, v in ipairs(chain) do
    local x, y
    if k == 1 then x, y = x1, y1
    elseif k == #chain then x, y = x2, y2
    else x, y = center(rlo + floor(v / W), clo + v % W) end
    pts[k] = { x = x, y = y }
    acc[k] = g[v]
  end
  -- pull straight: from each kept point, go as far as a straight line costs no more than the cells' own way
  local out, a = { pts[1] }, 1
  while a < #pts do
    local b = a + 1
    for k = #pts, a + 2, -1 do
      local p, q = pts[a], pts[k]
      local len = sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2)
      if len + T.Extra(inst, p.x, p.y, q.x, q.y, COST, a > 1, k < #pts) <= (acc[k] - acc[a]) + cs * 0.5 then
        b = k
        break
      end
    end
    out[#out + 1] = pts[b]
    a = b
  end
  local yards, weighted = 0, 0
  for k = 2, #out do
    local p, q = out[k - 1], out[k]
    local len = sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2)
    yards = yards + len
    weighted = weighted + len + T.Extra(inst, p.x, p.y, q.x, q.y, COST, k > 2, k < #out)
  end
  return out, yards, weighted
end
