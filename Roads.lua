-- GPS Forever: roads learned while riding. Pure Lua.
-- store (saved): { nextId, seq, points = { [id] = {x, y, inst, zone, t, links = {[id]=true}} } }
local _, ns = ...
local Dist = ns.Geo.Dist
local floor = math.floor

local Roads = {}
ns.Roads = Roads

Roads.SPACING = 15
Roads.MERGE = 10
Roads.MAX_LINK = 60
Roads.CAP = 5000
local CELL = 20

local grids = setmetatable({}, { __mode = "k" }) -- runtime only, rebuilt on load

local function key(inst, gx, gy) return inst .. ":" .. gx .. ":" .. gy end

local function gridAdd(store, id, p)
  local g = grids[store]
  local k = key(p.inst, floor(p.x / CELL), floor(p.y / CELL))
  local b = g[k]
  if not b then b = {}; g[k] = b end
  b[id] = true
end

local function gridRemove(store, id, p)
  local b = grids[store][key(p.inst, floor(p.x / CELL), floor(p.y / CELL))]
  if b then b[id] = nil end
end

-- ids of points within radius (radius <= CELL looks at the 3x3 cells around)
local function near(store, x, y, inst, radius)
  local g, found = grids[store], {}
  local gx, gy = floor(x / CELL), floor(y / CELL)
  local r = math.ceil(radius / CELL)
  for ix = gx - r, gx + r do
    for iy = gy - r, gy + r do
      local b = g[key(inst, ix, iy)]
      if b then
        for id in pairs(b) do
          local p = store.points[id]
          if p and Dist(x, y, p.x, p.y) <= radius then found[#found + 1] = id end
        end
      end
    end
  end
  return found
end

function Roads.New(store)
  store.nextId = store.nextId or 1
  store.seq = store.seq or 0
  store.points = store.points or {}
  store.last = nil
  grids[store] = {}
  for id, p in pairs(store.points) do gridAdd(store, id, p) end
  return store
end

function Roads.Break(store) store.last = nil end

function Roads.Add(store, x, y, inst, zone)
  local last = store.last and store.points[store.last]
  if last and last.inst == inst and Dist(x, y, last.x, last.y) < Roads.SPACING then return nil end

  local id
  local best, bestD = nil, math.huge
  for _, cand in ipairs(near(store, x, y, inst, Roads.MERGE)) do
    local p = store.points[cand]
    local d = Dist(x, y, p.x, p.y)
    if d < bestD then best, bestD = cand, d end
  end
  store.seq = store.seq + 1
  if best then
    id = best
    store.points[id].t = store.seq
  else
    id = store.nextId
    store.nextId = id + 1
    local p = { x = x, y = y, inst = inst, zone = zone, t = store.seq, links = {} }
    store.points[id] = p
    gridAdd(store, id, p)
  end

  if last and store.last ~= id and last.inst == inst then
    local p = store.points[id]
    if Dist(last.x, last.y, p.x, p.y) <= Roads.MAX_LINK then
      last.links[id] = true
      p.links[store.last] = true
    end
  end
  store.last = id
  return id
end

local function remove(store, id)
  local p = store.points[id]
  if not p then return end
  for other in pairs(p.links) do
    local o = store.points[other]
    if o then o.links[id] = nil end
  end
  gridRemove(store, id, p)
  store.points[id] = nil
  if store.last == id then store.last = nil end
end

function Roads.ForgetNear(store, x, y, inst, radius)
  local ids = {}
  for id, p in pairs(store.points) do
    if p.inst == inst and Dist(x, y, p.x, p.y) <= radius then ids[#ids + 1] = id end
  end
  for _, id in ipairs(ids) do remove(store, id) end
  return #ids
end

local function linkCount(p)
  local n = 0
  for _ in pairs(p.links) do n = n + 1 end
  return n
end

function Roads.Prune(store, maxPerInst)
  maxPerInst = maxPerInst or Roads.CAP
  local byInst = {}
  for id, p in pairs(store.points) do
    local l = byInst[p.inst]
    if not l then l = {}; byInst[p.inst] = l end
    l[#l + 1] = id
  end
  for _, ids in pairs(byInst) do
    local extra = #ids - maxPerInst
    if extra > 0 then
      table.sort(ids, function(a, b)
        local pa, pb = store.points[a], store.points[b]
        local la, lb = linkCount(pa) <= 1, linkCount(pb) <= 1
        if la ~= lb then return la end -- loose points first
        return (pa.t or 0) < (pb.t or 0) -- then oldest
      end)
      for i = 1, extra do remove(store, ids[i]) end
    end
  end
end

-- world.roads shape: { {id, x, y, inst, zone, links = {id, ...}} }
function Roads.ForWorld(store, inst)
  local list = {}
  for id, p in pairs(store.points) do
    if p.inst == inst then
      local links = {}
      for other in pairs(p.links) do links[#links + 1] = other end
      list[#list + 1] = { id = id, x = p.x, y = p.y, inst = p.inst, zone = p.zone, links = links }
    end
  end
  table.sort(list, function(a, b) return a.id < b.id end)
  return list
end
