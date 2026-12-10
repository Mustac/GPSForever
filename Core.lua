-- GPS Forever: settings, the destination, building the world, rerouting, following, road recording.
local ADDON, ns = ...
local Pos, Route, Follow, Roads, Flights, Graph = ns.Pos, ns.Route, ns.Follow, ns.Roads, ns.Flights, ns.Graph
local Geo = ns.Geo

local Core = {}
ns.Core = Core

local DEFAULTS = {
  avoid = {}, roads = {}, record = true, hearth = nil, speed = nil, terrain = false,
  flights = { known = {}, seen = {}, links = {}, times = {}, bad = {} },
  arrow = { straight = true }, ui = {},
  line = { style = "solid", color = { 0.18, 0.55, 1.0 }, width = 6, miniStyle = "solid", miniWidth = 2 },
  quest = { mode = "off", marks = true, window = true },
  -- your own pin: removed when you arrive; after being logged off longer than `offline` minutes; after `idle`
  -- minutes without moving (0 = never)
  pin = { arrive = true, offline = 30, idle = 60 },
}
local HEARTHSTONE, RUNE = 6948, 17031
local MAGE_PORTS = { [3561] = true, [3562] = true, [3563] = true, [3565] = true, [3566] = true, [3567] = true }
local ROUTE_GAP = 1      -- seconds between route searches
local TICK = 0.2         -- following
local RECORD_TICK = 0.5  -- road recording
local LINK_LEARNED = 25  -- yards: a learned road point this close to a baked one is joined to it

local listeners = {}
function Core.Register(fn) listeners[#listeners + 1] = fn end
local function notify(event, ...)
  for _, fn in ipairs(listeners) do
    local ok, err = pcall(fn, event, ...)
    if not ok then geterrorhandler()(err) end
  end
end
Core.Notify = notify

function Core.Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff2d8cffGPS Forever|r: " .. msg)
end

local function copyDefaults(dst, src)
  for k, v in pairs(src) do
    if dst[k] == nil then
      if type(v) == "table" then dst[k] = {}; copyDefaults(dst[k], v) else dst[k] = v end
    elseif type(v) == "table" and type(dst[k]) == "table" then
      copyDefaults(dst[k], v)
    end
  end
end

---------------------------------------------------------------- line look (options)
Core.LINE_STYLES = { "solid", "dashed", "dotted" }

function Core.Style() return GPSForeverDB.line end

function Core.SetStyle(key, value)
  GPSForeverDB.line[key] = value
  notify("style")
end

---------------------------------------------------------------- static data (built once)
local static
local bakedGrid -- [inst] = { ["gx:gy"] = {road index, ...} } for joining learned roads

local function factionOK(f)
  if not f or f == "" then return true end
  return f == UnitFactionGroup("player")
end

local function buildStatic()
  static = { exits = {}, roads = {}, transports = {}, teleports = {}, roadIndex = {} }
  bakedGrid = {}
  for inst = 0, 1 do
    for i, e in ipairs(ns.EXITS[inst] or {}) do
      static.exits[#static.exits + 1] = {
        a = { x = e[3], y = e[4], inst = inst, zones = Pos.Set(e[1]) },
        b = { x = e[5], y = e[6], inst = inst, zones = Pos.Set(e[2]) },
        yards = e[7], oneway = e[8]:find("o", 1, true) ~= nil, offroad = e[8]:find("r", 1, true) ~= nil,
        name = (ns.ZONE_NAMES[e[2]] or "the next zone") .. " border",
      }
    end
    local r = ns.ROADS[inst]
    if r then
      local base = #static.roads
      local grid = {}
      bakedGrid[inst] = grid
      local count = #r.nodes / 3
      for i = 1, count do
        local x, y, z = r.nodes[i * 3 - 2], r.nodes[i * 3 - 1], r.nodes[i * 3]
        static.roads[base + i] = { id = "b" .. inst .. ":" .. i, x = x, y = y, inst = inst, zone = z, links = {} }
        static.roadIndex[static.roads[base + i]] = base + i
        local key = math.floor(x / LINK_LEARNED) .. ":" .. math.floor(y / LINK_LEARNED)
        grid[key] = grid[key] or {}
        table.insert(grid[key], base + i)
      end
      for i = 1, #r.links, 2 do
        local a, b = static.roads[base + r.links[i]], static.roads[base + r.links[i + 1]]
        a.links[#a.links + 1] = b.id
        b.links[#b.links + 1] = a.id
      end
    end
  end
  for _, t in ipairs(ns.TRANSPORTS) do
    local ok = t.kind == "lift" or factionOK(t.faction)
    if t.kind == "tram" then ok = UnitFactionGroup("player") == "Alliance" end
    if ok then
      static.transports[#static.transports + 1] = {
        kind = t.kind, label = t.label, secs = t.secs, wait = t.wait,
        a = { x = t.a.x, y = t.a.y, inst = t.a.inst, zones = Pos.Set(t.a.zone), name = t.a.name },
        b = { x = t.b.x, y = t.b.y, inst = t.b.inst, zones = Pos.Set(t.b.zone), name = t.b.name },
        oneway = true,
      }
    end
  end
  for _, t in ipairs(ns.TELEPORTS) do
    static.teleports[#static.teleports + 1] = { spellID = t[1], inst = t[2], x = t[3], y = t[4],
      zones = Pos.Set(t[5]), city = t[6] }
  end
end

-- learned roads, joined to baked roads they touch
local function learnedRoads()
  local out = {}
  for inst = 0, 1 do
    local grid = bakedGrid[inst] or {}
    for _, p in ipairs(Roads.ForWorld(Core.roads, inst)) do
      local gx, gy = math.floor(p.x / LINK_LEARNED), math.floor(p.y / LINK_LEARNED)
      for dx = -1, 1 do
        for dy = -1, 1 do
          for _, bi in ipairs(grid[(gx + dx) .. ":" .. (gy + dy)] or {}) do
            local b = static.roads[bi]
            local ddx, ddy = b.x - p.x, b.y - p.y
            if ddx * ddx + ddy * ddy <= LINK_LEARNED * LINK_LEARNED then
              p.links[#p.links + 1] = b.id
              p.joins = p.joins or {}
              p.joins[#p.joins + 1] = b
            end
          end
        end
      end
      out[#out + 1] = p
    end
  end
  return out
end

---------------------------------------------------------------- the world for a route search
-- Forever keeps these in C_ namespaces; fall back to the old globals where they exist
local function spellName(id)
  if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
  return GetSpellInfo and GetSpellInfo(id)
end

local function itemCount(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  return f and f(id) or 0
end

local function spellKnown(id)
  local f = (C_SpellBook and C_SpellBook.IsSpellKnown) or IsSpellKnown
  return f and f(id) or false
end

-- cooldown values can be hidden ("secret") in fights: then it counts as not ready
local function hearthReady()
  if itemCount(HEARTHSTONE) == 0 then return false end
  local ok, ready = pcall(function()
    local f = (C_Container and C_Container.GetItemCooldown) or (C_Item and C_Item.GetItemCooldown)
    if not f then return true end
    local start, dur = f(HEARTHSTONE)
    return not start or start == 0 or (start + dur - GetTime()) <= 0
  end)
  return ok and ready
end

local function teleportReady(id)
  if not spellKnown(id) then return false end
  if MAGE_PORTS[id] and itemCount(RUNE) == 0 then return false end
  local ok, ready = pcall(function()
    if C_Spell and C_Spell.GetSpellCooldown then
      local cd = C_Spell.GetSpellCooldown(id)
      return not cd or not cd.isActive or cd.isOnGCD -- isActive and isOnGCD are never secret
    end
    local start, dur = GetSpellCooldown(id)
    return not start or start == 0 or (start + (dur or 0) - GetTime()) <= 1.5
  end)
  return ok and ready
end

function Core.Speed()
  return GPSForeverDB.speed or 7
end

function Core.BuildWorld(from)
  local pos = from or Pos.Player()
  if not pos or not Core.dest then return nil end
  if not static then buildStatic() end
  local avoid = GPSForeverDB.avoid
  if Core.dest.source == "corpse" then
    -- a ghost can't use a flight master, the hearthstone or teleports
    avoid = { flight = true, hearth = true, teleport = true }
    for k, v in pairs(GPSForeverDB.avoid or {}) do avoid[k] = avoid[k] or v end
  end
  local world = {
    start = pos, dest = Core.dest, speed = Core.Speed(), flightSpeed = 30,
    exits = static.exits, transports = static.transports, avoid = avoid,
    badFlights = Flights.Bad(), flightLinks = Flights.Links(), flights = {}, teleports = {},
    straight = ns.Follow and ns.Follow.STRAIGHT or false,
  }
  -- roads: baked plus learned; learned links into baked roads both ways for this search
  local roads = {}
  for i, r in ipairs(static.roads) do roads[i] = r end
  local extra = {}
  for _, p in ipairs(learnedRoads()) do
    p.id = "l" .. p.id
    roads[#roads + 1] = p
    for _, b in ipairs(p.joins or {}) do
      extra[b] = extra[b] or {}
      table.insert(extra[b], p.id)
    end
    p.joins = nil
  end
  for b, ids in pairs(extra) do
    local copy = { id = b.id, x = b.x, y = b.y, inst = b.inst, zone = b.zone, links = {} }
    for _, l in ipairs(b.links) do copy.links[#copy.links + 1] = l end
    for _, l in ipairs(ids) do copy.links[#copy.links + 1] = l end
    roads[static.roadIndex[b]] = copy
  end
  -- learned point ids must match the links (Roads gives numeric ids)
  for _, r in ipairs(roads) do
    if type(r.id) == "string" and r.id:sub(1, 1) == "l" then
      for i, l in ipairs(r.links) do
        if type(l) == "number" then r.links[i] = "l" .. l end
      end
    end
  end
  world.roads = roads
  for inst = 0, 1 do
    for _, f in ipairs(Flights.Discovered(inst)) do world.flights[#world.flights + 1] = f end
  end
  local h = GPSForeverDB.hearth
  if h and h.name == GetBindLocation() then
    world.hearth = { x = h.x, y = h.y, inst = h.inst, zones = Pos.Set(h.zone), name = h.name, ready = hearthReady() }
  end
  for _, t in ipairs(static.teleports) do
    if teleportReady(t.spellID) then
      world.teleports[#world.teleports + 1] = { spellID = t.spellID, name = spellName(t.spellID) or t.city,
        city = t.city, x = t.x, y = t.y, inst = t.inst, zones = t.zones, ready = true }
    end
  end
  return world
end

---------------------------------------------------------------- destination and routing
local lastSearch = 0

function Core.Reroute(reason)
  if not Core.dest then return end
  local now = GetTime()
  if reason ~= "force" and reason ~= "dest" and now - lastSearch < ROUTE_GAP then
    Core.pending = true
    return
  end
  lastSearch, Core.pending = now, false
  -- on a flight: plan from where you land, with the flight as the first step (8 Dec: a pin set in the air was
  -- planned from mid-air: "go back to Stormwind and fly"). Not knowing where you land: no route until you do.
  local land
  if UnitOnTaxi("player") then
    land = Flights.Landing(Pos.Player())
    if not land then
      Core.route, Core.state = nil, nil
      notify("noroute", nil, "flying")
      return
    end
  end
  local world = Core.BuildWorld(land and { x = land.x, y = land.y, inst = land.inst, zones = land.zones })
  if not world then
    Core.pending = true -- no position (loading, instance): try again on the next tick
    return
  end
  local route, why = Route.Find(world)
  if route and land then
    local here = Pos.Player()
    local to = { x = land.x, y = land.y, inst = land.inst, name = land.name, kind = "flight", id = land.id }
    table.insert(route.legs, 1, { mode = "flight", secs = land.left, from = here, to = to,
      points = { { x = here.x, y = here.y, inst = here.inst }, to }, text = "Fly to " .. land.name, flying = true })
    route.total = route.total + land.left
  end
  Core.route = route
  Core.state = { leg = 1, lastReroute = now }
  notify(route and "route" or "noroute", route, why)
end

-- extra (optional): { label = arrow text for the last step, source = "quest" for quest navigation }
function Core.SetDest(x, y, inst, zones, name, mapID, mx, my, extra)
  -- add the zone the point stands in: the game can file a pin near a border under the next zone's map
  -- (8 Dec: a pin in Elwynn counted as Westfall and the route went into Westfall and back)
  local set = {}
  for z in pairs(zones or {}) do set[z] = true end
  local under = Pos.ZoneUnder(x, y, inst)
  if under then set[under] = true end
  zones = set
  Core.dest = { x = x, y = y, inst = inst, zones = zones, name = name or "your pin", map = mapID, mx = mx, my = my,
    label = extra and extra.label, source = extra and extra.source }
  if Core.PinActive then Core.PinActive() end
  Core.Reroute("dest")
end

function Core.ClearDest(silentPin)
  local d = Core.dest
  if d and d.source == "corpse" then Core.corpseOff, Core.beforeDeath = true, nil end
  Core.dest, Core.route, Core.state = nil, nil, nil
  -- the pins go too (yours and the game's), unless asked to keep them; quest navigation never removes them
  if not silentPin and not (d and (d.source == "quest" or d.source == "corpse")) then
    if GPSForeverDB and GPSForeverDB.mine then GPSForeverDB.mine = nil; notify("pin") end
    if C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() then
      Core.ignoreClear = true
      C_Map.ClearUserWaypoint()
    end
  end
  notify("cleared")
end

local function onWaypoint()
  if Core.ignoreClear then Core.ignoreClear = false end
  if Core.dest and Core.dest.source == "corpse" then return end -- dead: the pin is read again once you are alive
  if not C_Map.HasUserWaypoint() then
    -- the game's map pin is gone: only a route to it stops (your own GPS Forever pin is a separate thing)
    if Core.dest and Core.dest.source == "game" then Core.ClearDest(true) end
    return
  end
  local p = C_Map.GetUserWaypoint()
  if not p or not p.uiMapID or not p.position then return end
  local x, y, inst = Pos.FromMap(p.uiMapID, p.position.x, p.position.y)
  if not x then return end
  local d = Core.dest
  if d and d.source == "game" and d.inst == inst and math.abs(d.x - x) < 1 and math.abs(d.y - y) < 1 then return end
  -- one pin at a time: a Ctrl-click (the game's pin) replaces yours
  if GPSForeverDB and GPSForeverDB.mine then GPSForeverDB.mine = nil; notify("pin") end
  Core.SetDest(x, y, inst, Pos.ZonesAt(p.uiMapID, p.position.x, p.position.y), nil, p.uiMapID, p.position.x, p.position.y,
    { source = "game" })
end

-- your own pin (asked 8 Dec "we do not have custom pin, we use that map's pin"): GPS Forever's pin, drawn by
-- MapLine and MiniDots, saved in GPSForeverDB.mine = {x, y, inst, zones = {list}, map, mx, my}. Middle-click,
-- middle-click and /gps x y put it; a Ctrl-click (the game's own map pin) replaces it, and the other way round.
function Core.MyPin() return GPSForeverDB and GPSForeverDB.mine end

function Core.FollowMine()
  local m = Core.MyPin()
  if not m then return end
  local zs = {}
  for _, z in ipairs(m.zones or {}) do zs[z] = true end
  Core.SetDest(m.x, m.y, m.inst, zs, "your pin", m.map, m.mx, m.my, { source = "pin" })
end

function Core.PinAt(mapID, x01, y01)
  local x, y, inst = Pos.FromMap(mapID, x01, y01)
  if not x then return end
  local zl = {}
  for z in pairs(Pos.ZonesAt(mapID, x01, y01)) do zl[#zl + 1] = z end
  GPSForeverDB.mine = { x = x, y = y, inst = inst, zones = zl, map = mapID, mx = x01, my = y01 }
  if C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() then
    Core.ignoreClear = true
    C_Map.ClearUserWaypoint()
  end
  notify("pin")
  if Core.dest and Core.dest.source == "corpse" then
    Core.beforeDeath = { source = "pin" } -- dead: it leads there once you are alive
    return
  end
  Core.FollowMine()
end

-- middle-click on the world map: on (or right next to) the pin removes it, anywhere else puts the pin there.
-- pxWide = how many screen pixels the whole map is wide right now (for "next to the pin")
Core.PIN_HIT = 14
function Core.RemovePin()
  if GPSForeverDB.mine then GPSForeverDB.mine = nil; notify("pin") end
  if C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() then
    Core.ignoreClear = true
    C_Map.ClearUserWaypoint()
  end
  local b = Core.beforeDeath
  if b and (b.source == "pin" or b.source == "game") then Core.beforeDeath = nil end
  if Core.dest and (Core.dest.source == "pin" or Core.dest.source == "game") then Core.ClearDest(true) end
end

local function pinWorld()
  local m = Core.MyPin()
  if m then return m.x, m.y, m.inst end
  if C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() then
    local p = C_Map.GetUserWaypoint()
    if p and p.uiMapID and p.position then
      local x, y, inst = Pos.FromMap(p.uiMapID, p.position.x, p.position.y)
      if x then return x, y, inst end
    end
  end
  local d = Core.dest
  if d and d.source ~= "quest" then return d.x, d.y, d.inst end
end

function Core.MapMiddleClick(mapID, x01, y01, pxWide)
  if not mapID or not x01 or not y01 or x01 < 0 or x01 > 1 or y01 < 0 or y01 > 1 then return end
  local px, py, pinst = pinWorld()
  if px and pxWide and pxWide > 0 then
    local cx, cy, cinst = Pos.FromMap(mapID, x01, y01)
    local ax, ay = Pos.FromMap(mapID, 0, 0)
    local bx, by = Pos.FromMap(mapID, 1, 0)
    if cx and ax and bx and cinst == pinst then
      local wide = Geo.Dist(ax, ay, bx, by)
      if wide > 0 and Geo.Dist(cx, cy, px, py) / wide * pxWide <= Core.PIN_HIT then
        Core.RemovePin()
        return "removed"
      end
    end
  end
  Core.PinAt(mapID, x01, y01)
  return "set"
end

---------------------------------------------------------------- your own pin: when it goes by itself
local IDLE_MOVE = 3 -- yards: moving this far counts as being active
local lastActive, lastX, lastY, seenT = 0, nil, nil, 0

local function ownPin() return Core.dest ~= nil and Core.dest.source ~= "quest" and Core.dest.source ~= "corpse" end
function Core.PinActive()
  lastActive, lastX, lastY, seenT = GetTime(), nil, nil, -1e9
end

local function minutesText(m)
  if m >= 1440 then return ("%d day%s"):format(m / 1440, m >= 2880 and "s" or "") end
  if m >= 60 then return ("%g h"):format(m / 60) end
  return ("%d min"):format(m)
end
Core.MinutesText = minutesText

local function watchPin()
  if not GPSForeverDB or not ownPin() then return end
  local now = GetTime()
  local pos = Pos.Player()
  if pos and (not lastX or Geo.Dist(pos.x, pos.y, lastX, lastY) >= IDLE_MOVE) then
    lastX, lastY, lastActive = pos.x, pos.y, now
  end
  local idle = GPSForeverDB.pin.idle or 0
  if idle > 0 and now - lastActive >= idle * 60 then
    Core.ClearDest()
    Core.Print(("your pin was removed: you didn't move for %s (/gps options)"):format(minutesText(idle)))
    return
  end
  -- remember when the pin was last up, for "removed after being logged off"
  if now - seenT >= 30 and time then
    seenT = now
    GPSForeverDB.pin.seen = time()
  end
end

-- logging in: a pin left from a session that ended longer ago than the setting goes
local function checkOffline()
  local p = GPSForeverDB.pin
  local off = p.offline or 0
  if off <= 0 or not p.seen or not time then return end
  local gone = time() - p.seen
  local mine = GPSForeverDB.mine ~= nil
  if gone > off * 60 and (mine or (C_Map.HasUserWaypoint and C_Map.HasUserWaypoint())) then
    if mine then GPSForeverDB.mine = nil; notify("pin") end
    if C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() then
      Core.ignoreClear = true
      C_Map.ClearUserWaypoint()
    end
    if Core.dest and Core.dest.source ~= "quest" then Core.ClearDest(true) end
    Core.Print(("your old pin was removed: you were logged off %s (/gps options)"):format(minutesText(math.floor(gone / 60))))
  end
  p.seen = nil
end

---------------------------------------------------------------- dead: lead the ghost to the corpse
-- (asked 8 Dec "when dead addon should point to your corpse"). What you were led to before is kept aside and comes
-- back once you are alive: your own pin is read again from the map, quest navigation picks its goal again.
local function watchDeath()
  local d = Core.dest
  if d and d.source == "corpse" then
    if UnitIsDeadOrGhost("player") then return end
    local back = Core.beforeDeath
    Core.beforeDeath, Core.dest, Core.route, Core.state = nil, nil, nil, nil
    notify("cleared")
    if back and back.source == "pin" then
      Core.FollowMine() -- (if you removed it while dead: nothing)
    elseif back and back.source ~= "quest" then
      if C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() then onWaypoint()
      else Core.dest = back; Core.Reroute("force") end
    elseif ns.QuestNav and ns.QuestNav.Update then
      ns.QuestNav.Update(true)
    end
    return
  end
  if not UnitIsGhost("player") then Core.corpseOff = nil return end
  if Core.corpseOff then return end -- you stopped navigation while dead
  local c = Pos.Corpse()
  if not c then return end
  Core.beforeDeath = d
  Core.SetDest(c.x, c.y, c.inst, Pos.ZonesOf(c.map), "your corpse", c.map, c.mx, c.my,
    { label = "Go to your corpse", source = "corpse" })
end

---------------------------------------------------------------- following
local wasOnTaxi = false
local function follow()
  if Core.pending and Core.dest then Core.Reroute() end
  local route = Core.route
  local onTaxi = UnitOnTaxi("player")
  local pos = Pos.Player()
  local leg = route and Core.state and route.legs[Core.state.leg]
  if Flights.Tick(onTaxi, pos, leg) then
    Core.Reroute("force") -- landed: plan again from here
    return
  end
  wasOnTaxi = onTaxi
  if not route or onTaxi then return end
  local prevLeg = leg
  local _, ev = Follow.Step(Core.state, route, pos, GetTime())
  if ev == "arrived" and Core.dest and Core.dest.source == "corpse" then
    notify("arrived") -- at your corpse: it stays the goal until you are alive again
    Core.route, Core.state = nil, nil
  elseif ev == "arrived" then
    local own = Core.dest and Core.dest.source ~= "quest"
    notify("arrived")
    -- your own pin goes unless "remove when I arrive" is off (then the game's pin stays on the map)
    Core.ClearDest(own and GPSForeverDB.pin.arrive == false)
  elseif ev == "offroute" then
    Core.Reroute("force")
  elseif ev == "legdone" then
    if prevLeg and prevLeg.mode ~= "walk" then
      Core.Reroute("force") -- after a boat, lift, hearth or teleport: plan again from where we are
    else
      notify("progress", route, Core.state)
    end
  end
end

---------------------------------------------------------------- road recording and speed
local function record()
  local store = Core.roads
  if not store then return end
  local pos = Pos.Player()
  local speed = GetUnitSpeed("player") or 0
  if not GPSForeverDB.record or not pos or UnitOnTaxi("player") or IsIndoors() or InCombatLockdown()
      or speed <= 0 or (IsSwimming and IsSwimming()) or not pos.zone then
    Roads.Break(store)
    return
  end
  Roads.Add(store, pos.x, pos.y, pos.inst, pos.zone)
  -- route times use the fastest ground speed seen (mounted or not), capped at a fast mount
  if speed > (GPSForeverDB.speed or 0) and speed <= 16 then GPSForeverDB.speed = speed end
end

---------------------------------------------------------------- hearthstone
local hearthCast
local function saveHearth()
  local pos = Pos.Player()
  if pos then
    GPSForeverDB.hearth = { x = pos.x, y = pos.y, inst = pos.inst, zone = pos.zone, name = GetBindLocation() }
  end
end

---------------------------------------------------------------- slash commands
-- stop everything: your pin and quest navigation
function Core.Stop()
  if ns.QuestNav and GPSForeverDB.quest.mode ~= "off" then ns.QuestNav.Set("off") end
  Core.ClearDest()
end

local AVOIDS = { flight = "flight", flights = "flight", boat = "boat", boats = "boat", tram = "tram",
  hearth = "hearth", hearthstone = "hearth", teleport = "teleport", teleports = "teleport" }

function Core.ToggleAvoid(key)
  GPSForeverDB.avoid[key] = not GPSForeverDB.avoid[key] or nil
  Core.Reroute("force")
  return GPSForeverDB.avoid[key]
end

-- routes round cliffs and mountains (Terrain): off by default until he has seen it work in game (9 Dec: "not showing
-- correct way"); /gps terrain on|off
function Core.ApplyArrow()
  if ns.Follow then ns.Follow.STRAIGHT = not (GPSForeverDB and GPSForeverDB.arrow.straight == false) end
end

function Core.ApplyTerrain()
  if ns.Terrain then
    ns.Terrain.enabled = GPSForeverDB and GPSForeverDB.terrain == true
    ns.Terrain.Reset()
  end
end

local function slash(msg)
  msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  local a, b = msg:match("^([%d%.]+)[%s,]+([%d%.]+)$")
  if a then
    local map = C_Map.GetBestMapForUnit("player")
    if map then Core.PinAt(map, tonumber(a) / 100, tonumber(b) / 100) end
    return
  end
  local cmd, rest = msg:match("^(%S*)%s*(.*)$")
  if cmd == "" then
    if ns.UI and ns.UI.Toggle then ns.UI.Toggle() end
  elseif cmd == "clear" or cmd == "stop" then
    Core.Stop()
    Core.Print("navigation stopped")
  elseif cmd == "quest" or cmd == "quests" then
    local QN = ns.QuestNav
    local modes = { off = "off", closest = "closest", nearest = "closest", tracked = "tracked", pick = "tracked",
      picked = "tracked", friend = "friend", follow = "friend" }
    if QN and modes[rest] then
      QN.Set(modes[rest], GPSForeverDB.quest.quest)
    elseif QN and rest == "marks" then
      GPSForeverDB.quest.marks = not GPSForeverDB.quest.marks
      Core.Notify("style")
      Core.Print("quest monster marks: " .. (GPSForeverDB.quest.marks and "on" or "off"))
    end
    if QN then Core.Print(QN.Status() .. "  (/gps quest closest|tracked|friend|off|marks)") end
  elseif cmd == "pin" then
    -- /gps pin arrive on|off | /gps pin offline <minutes> | /gps pin idle <minutes> (0 = never)
    local what, val = rest:match("^(%S+)%s*(%S*)")
    local p = GPSForeverDB.pin
    if what == "arrive" then p.arrive = val ~= "off"
    elseif what == "offline" and tonumber(val) then p.offline = tonumber(val)
    elseif what == "idle" and tonumber(val) then p.idle = tonumber(val) end
    local function mins(m) return (m or 0) > 0 and Core.MinutesText(m) or "never" end
    Core.Print(("your pin is removed: when you arrive %s, after logged off %s, after not moving %s"):format(
      p.arrive ~= false and "yes" or "no", mins(p.offline), mins(p.idle)))
  elseif cmd == "road" or cmd == "roads" then
    if rest == "off" then GPSForeverDB.record = false elseif rest == "on" then GPSForeverDB.record = true end
    Core.Print("learning roads: " .. (GPSForeverDB.record and "on" or "off"))
  elseif cmd == "forget" then
    local pos = Pos.Player()
    if pos then
      local n = Roads.ForgetNear(Core.roads, pos.x, pos.y, pos.inst, 40)
      Core.Print(("forgot %d road points near you"):format(n))
      Core.Reroute("force")
    end
  elseif cmd == "options" or cmd == "config" then
    if ns.UI and ns.UI.ToggleOptions then ns.UI.ToggleOptions(true) end
  elseif cmd == "debug" then
    local pos = Pos.Player()
    local wp = C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() and C_Map.GetUserWaypoint()
    Core.Print(("you: %s"):format(pos and ("%.0f, %.0f on %d, map %s"):format(pos.x, pos.y, pos.inst, tostring(pos.map)) or "no position"))
    local mine = GPSForeverDB.mine
    Core.Print(("your pin: %s"):format(mine and ("map %s at %.1f, %.1f"):format(tostring(mine.map), (mine.mx or 0) * 100, (mine.my or 0) * 100)
      or "none (middle-click the world map)"))
    Core.Print(("game pin: %s"):format(wp and ("map %d at %.1f, %.1f"):format(wp.uiMapID, wp.position.x * 100, wp.position.y * 100) or "none"))
    local zl = {}
    for z in pairs(Core.dest and Core.dest.zones or {}) do zl[#zl + 1] = (ns.ZONE_NAMES and ns.ZONE_NAMES[z] or "?") .. " " .. z end
    Core.Print(("destination: %s"):format(Core.dest and ("%.0f, %.0f on %d (map %s; zones: %s)"):format(Core.dest.x, Core.dest.y,
      Core.dest.inst, tostring(Core.dest.map), table.concat(zl, ", ")) or "none"))
    local r = Core.route
    Core.Print(("route: %s"):format(r and ("%d steps, %d s, step %d"):format(#r.legs, r.total, Core.state and Core.state.leg or 0) or "none"))
    if r then for i, l in ipairs(r.legs) do Core.Print(("  %d. %s"):format(i, l.text)) end end
    Core.Print("world map line: " .. (ns.MapLine and ns.MapLine.Status() or "not loaded"))
    Core.Print(("minimap line pieces: %d"):format(ns.MiniDots and ns.MiniDots.lineCount or -1))
    if ns.QuestNav and ns.QuestNav.MarkStatus then
      for _, line in ipairs(ns.QuestNav.MarkStatus()) do Core.Print(line) end
    end
  elseif cmd == "flights" then
    for inst = 0, 1 do
      local names = {}
      for _, f in ipairs(Flights.Discovered(inst)) do names[#names + 1] = f.name end
      Core.Print(("%s: %s"):format(inst == 0 and "Eastern Kingdoms" or "Kalimdor",
        #names > 0 and table.concat(names, ", ") or "none known yet"))
    end
    local api = GPSForeverDB.flights.api
    Core.Print(api == "ok" and "checked at a flight master: the map agrees"
      or api == "bad" and "only flight masters seen on an open flight map are used"
      or "open any flight map once so GPS Forever can check your flight paths")
  elseif cmd == "arrow" and (rest == "straight" or rest == "road") then
    GPSForeverDB.arrow.straight = rest == "straight"
    Core.ApplyArrow()
    Core.Print(GPSForeverDB.arrow.straight and "straight line and arrow to the goal" or "line and arrow along the road")
    Core.Reroute("force")
  elseif cmd == "terrain" and (rest == "on" or rest == "off") then
    GPSForeverDB.terrain = rest == "on"
    Core.ApplyTerrain()
    Core.Print(GPSForeverDB.terrain and "terrain on: walks go round cliffs and mountains"
      or "terrain off: walks are straight lines between roads, as before")
    Core.Reroute("force")
  elseif cmd == "mapkey" and rest ~= "" then
    Core.SetMapKey(rest ~= "off" and rest:upper() or nil)
  elseif cmd == "avoid" and AVOIDS[rest] then
    local on = Core.ToggleAvoid(AVOIDS[rest])
    Core.Print(("%s: %s"):format(AVOIDS[rest], on and "avoided" or "allowed"))
  else
    Core.Print("/gps – window | /gps 45 60 – pin in this zone | /gps clear | /gps avoid flight|boat|tram|hearth|teleport"
      .. " | /gps quest closest|tracked|off | /gps options | /gps flights | /gps road on|off | /gps arrow straight|road | /gps terrain on|off | /gps mapkey F|off | /gps forget | /gps debug")
  end
end

-- the map key (10 Dec): with the mouse over the world map it puts your pin there; elsewhere it does its own job
local MOVE = { MOVEFORWARD = 1, MOVEBACKWARD = 1, STRAFELEFT = 1, STRAFERIGHT = 1, TURNLEFT = 1, TURNRIGHT = 1,
  JUMP = 1, TOGGLEWORLDMAP = 1, TOGGLEGAMEMENU = 1 }
function Core.SetMapKey(key)
  GPSForeverDB.mapKey = key
  if key then
    local action = GetBindingAction and GetBindingAction(key) or ""
    Core.Print(("map key: %s – with the mouse over the world map it puts your pin there"):format(key)
      .. (MOVE[action] and (" (note: %s is also %s; over the map it pins instead)"):format(key, action:lower()) or ""))
  else
    Core.Print("no map key (pins: middle-click the map)")
  end
  if ns.MapLine and ns.MapLine.UpdateKey then ns.MapLine.UpdateKey() end
end

---------------------------------------------------------------- events
local f = CreateFrame("Frame", "GPSForeverCore")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("USER_WAYPOINT_UPDATED")
f:RegisterEvent("HEARTHSTONE_BOUND")
f:RegisterEvent("TAXIMAP_OPENED")
f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
f:RegisterEvent("PLAYER_LOGOUT")
f:SetScript("OnEvent", function(_, event, a1, a2, a3)
  if event == "ADDON_LOADED" and a1 == ADDON then
    GPSForeverDB = GPSForeverDB or {}
    copyDefaults(GPSForeverDB, DEFAULTS)
    Core.roads = Roads.New(GPSForeverDB.roads)
    GPSForeverDB.pinKey, GPSForeverDB.pinKeyPos = nil, nil -- the pin key is gone (9 Dec): forget the old setting
    Core.ApplyTerrain()
    Core.ApplyArrow()
  elseif event == "PLAYER_LOGIN" then
    if not GPSForeverDB then
      GPSForeverDB = {}
      copyDefaults(GPSForeverDB, DEFAULTS)
      Core.roads = Roads.New(GPSForeverDB.roads)
    end
    SLASH_GPSFOREVER1 = "/gps"
    SlashCmdList.GPSFOREVER = slash
    for _, fn in ipairs(Core.onLogin or {}) do fn() end
  elseif event == "PLAYER_ENTERING_WORLD" then
    if a1 and not a2 then checkOffline() end -- a real login (not a /reload or a loading screen)
    if Core.roads then Roads.Break(Core.roads) end
    if hearthCast then
      hearthCast = nil
      C_Timer.After(2, saveHearth)
    end
    if not Core.dest and GPSForeverDB.mine then Core.FollowMine() end
    if C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() and not Core.dest then onWaypoint() end
    if Core.dest then Core.pending = true end
  elseif event == "USER_WAYPOINT_UPDATED" then
    onWaypoint()
  elseif event == "HEARTHSTONE_BOUND" then
    saveHearth()
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    if a1 == "player" and a3 == 8690 then hearthCast = true end
  elseif event == "TAXIMAP_OPENED" then
    if Flights.OnTaxiMap(Core.route, Core.state) then Core.Reroute("force") end
  elseif event == "PLAYER_LOGOUT" then
    if Core.roads then Roads.Prune(Core.roads) end
    if GPSForeverDB then
      local up = ownPin() or GPSForeverDB.mine or (C_Map.HasUserWaypoint and C_Map.HasUserWaypoint())
      GPSForeverDB.pin.seen = up and time and time() or nil
    end
  end
end)

local followT, recordT = 0, 0
f:SetScript("OnUpdate", function(_, elapsed)
  followT, recordT = followT + elapsed, recordT + elapsed
  if followT >= TICK then
    followT = 0
    watchPin()
    watchDeath()
    follow()
  end
  if recordT >= RECORD_TICK then
    recordT = 0
    record()
  end
end)

function Core.OnLogin(fn)
  Core.onLogin = Core.onLogin or {}
  Core.onLogin[#Core.onLogin + 1] = fn
end
