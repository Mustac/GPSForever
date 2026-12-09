return function(ns)
  load_addon(ns, { "Geo.lua", "Graph.lua", "Route.lua" })
  local R = ns.Route

  local function Z(...)
    local s = {}
    for _, z in ipairs({ ... }) do s[z] = true end
    return s
  end

  local function world(t)
    t.speed = t.speed or 7
    t.flightSpeed = t.flightSpeed or 30
    t.exits = t.exits or {}
    t.roads = t.roads or {}
    t.flights = t.flights or {}
    t.flightLinks = t.flightLinks or {}
    t.badFlights = t.badFlights or {}
    t.transports = t.transports or {}
    t.teleports = t.teleports or {}
    t.avoid = t.avoid or {}
    return t
  end

  local function hasPoint(leg, x, y)
    for _, p in ipairs(leg.points) do
      if math.abs(p.x - x) < 1e-6 and math.abs(p.y - y) < 1e-6 then return true end
    end
    return false
  end

  local function modes(route)
    local m = {}
    for i, l in ipairs(route.legs) do m[i] = l.mode end
    return table.concat(m, ",")
  end

  it("walk_same_zone: one walk leg, secs = dist/speed", function()
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 30, y = 40, inst = 0, zones = Z(1) },
      speed = 10,
    }))
    assert_eq(#r.legs, 1); assert_eq(r.legs[1].mode, "walk")
    assert_near(r.legs[1].secs, 5); assert_near(r.total, 5)
    assert_eq(r.legs[1].text, "Go to your pin")
  end)

  it("mountain: changing zone only through the exit", function()
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 50, y = 0, inst = 0, zones = Z(2) },
      exits = { { id = "e1", name = "Pass", x = 0, y = 100, inst = 0, zones = Z(1, 2), kind = "pass" } },
    }))
    assert_eq(#r.legs, 1)
    assert_true(hasPoint(r.legs[1], 0, 100), "route must pass the exit")
  end)

  it("no_route: unreachable zone gives nil, noroute", function()
    local r, why = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 50, y = 0, inst = 0, zones = Z(3) },
    }))
    assert_eq(r, nil); assert_eq(why, "noroute")
  end)

  it("prefers_road: a slightly longer road is used", function()
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 1000, y = 0, inst = 0, zones = Z(1) },
      roads = {
        { id = 1, x = 0, y = 10, inst = 0, zone = 1, links = { 2 } },
        { id = 2, x = 500, y = 200, inst = 0, zone = 1, links = { 1, 3 } },
        { id = 3, x = 1000, y = 10, inst = 0, zone = 1, links = { 2 } },
      },
    }))
    assert_true(hasPoint(r.legs[1], 500, 200), "road point used")
  end)

  it("short trips go straight: under 250 yd in the same zone no detour to a road", function()
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 0, y = -100, inst = 0, zones = Z(1) },
      roads = {
        { id = 1, x = -30, y = -10, inst = 0, zone = 1, links = { 2 } },
        { id = 2, x = -20, y = -60, inst = 0, zone = 1, links = { 1, 3 } },
        { id = 3, x = -5, y = -95, inst = 0, zone = 1, links = { 2 } },
      },
    }))
    assert_eq(#r.legs, 1)
    assert_eq(#r.legs[1].points, 2, "a straight line to the goal")
    assert_eq(r.legs[1].points[2].y, -100)
  end)

  it("road lines are smoothed: points that bend the line under 12 yd go, real bends stay", function()
    local roads = {}
    for i = 0, 20 do -- a straight road along y = 300 whose points wobble 6 yd either way, with one real bend
      local y = 300 + ((i % 2 == 0) and 6 or -6)
      if i == 10 then y = 360 end
      roads[#roads + 1] = { id = i + 1, x = i * 100, y = y, inst = 0, zone = 1,
        links = { i > 0 and i or nil, i < 20 and i + 2 or nil } }
    end
    local r = R.Find(world({
      start = { x = 0, y = 280, inst = 0, zones = Z(1) },   -- start and end next to the road, so it is used
      dest = { x = 2000, y = 280, inst = 0, zones = Z(1) },
      roads = roads, speed = 10,
    }))
    local pts = r.legs[1].points
    assert_true(#pts < 12, "the wobble is gone: " .. #pts .. " points")
    assert_true(hasPoint(r.legs[1], 1000, 360), "the real bend stays")
  end)

  local function flightWorld(extra)
    local w = world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 10010, y = 0, inst = 0, zones = Z(2) },
      exits = { { id = "e1", name = "Border", x = 5000, y = 0, inst = 0, zones = Z(1, 2), kind = "road" } },
      flights = {
        { id = 1, name = "Crossroads", x = 10, y = 0, inst = 0, zones = Z(1) },
        { id = 2, name = "Ratchet", x = 10000, y = 0, inst = 0, zones = Z(2) },
      },
      flightLinks = { { a = 1, b = 2 } },
    })
    for k, v in pairs(extra or {}) do w[k] = v end
    return w
  end

  it("flight_used: walk, fly, walk", function()
    local r = R.Find(flightWorld())
    assert_eq(modes(r), "walk,flight,walk")
    assert_eq(r.legs[2].text, "Fly to Ratchet")
    assert_eq(r.legs[1].text, "Go to Crossroads")
  end)

  it("flight avoided: no flight leg", function()
    local r = R.Find(flightWorld({ avoid = { flight = true } }))
    assert_eq(modes(r), "walk")
  end)

  it("undiscovered_not_used: no flight nodes means no flight leg", function()
    local r = R.Find(flightWorld({ flights = {} }))
    assert_eq(modes(r), "walk")
  end)

  it("bad_flight_excluded", function()
    local r = R.Find(flightWorld({ badFlights = { ["1-2"] = true } }))
    assert_eq(modes(r), "walk")
  end)

  it("measured flight time is used", function()
    local w = flightWorld({ flightLinks = { { a = 1, b = 2, secs = 100 } } })
    local r = R.Find(w)
    assert_near(r.legs[2].secs, 100)
  end)

  local function boatWorld(avoid)
    return world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 20, y = 0, inst = 1, zones = Z(5) },
      transports = { { id = "t1", kind = "boat", name = "Booty Bay - Ratchet", secs = 60,
        a = { x = 10, y = 0, inst = 0, zones = Z(1), name = "Booty Bay" },
        b = { x = 0, y = 0, inst = 1, zones = Z(5), name = "Ratchet" } } },
      avoid = avoid,
    })
  end

  it("boat used across continents, with exact text", function()
    local r = R.Find(boatWorld())
    assert_eq(modes(r), "walk,boat,walk")
    assert_eq(r.legs[2].text, "Take the boat to Ratchet")
    assert_eq(r.legs[1].text, "Go to Booty Bay dock")
    assert_near(r.legs[2].secs, 180)
  end)

  it("boat_avoid: no route", function()
    local r, why = R.Find(boatWorld({ boat = true }))
    assert_eq(r, nil); assert_eq(why, "noroute")
  end)

  it("hearth_ready_only", function()
    local w = world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 5000, y = 0, inst = 0, zones = Z(1) },
      hearth = { x = 4990, y = 0, inst = 0, zones = Z(1), name = "Booty Bay", ready = false },
    })
    assert_eq(modes(R.Find(w)), "walk")
    w.hearth.ready = true
    local r = R.Find(w)
    assert_eq(r.legs[1].mode, "hearth")
    assert_eq(r.legs[1].text, "Use your Hearthstone (Booty Bay)")
  end)

  it("teleport used when ready", function()
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 5000, y = 0, inst = 0, zones = Z(1) },
      teleports = { { spellID = 3567, name = "Teleport: Orgrimmar", city = "Orgrimmar",
        x = 4990, y = 0, inst = 0, zones = Z(1), ready = true } },
    }))
    assert_eq(r.legs[1].mode, "teleport")
    assert_eq(r.legs[1].text, "Cast Teleport: Orgrimmar")
  end)

  it("zoneset_city: city and zone, never the continent", function()
    local parents = { [1454] = 1411, [1411] = 1414, [1414] = 947 }
    local types = { [1414] = "continent", [947] = "world" }
    local s = R.ZoneSet(1454, function(id) return parents[id] end, function(id) return types[id] == "continent" or types[id] == "world" end)
    assert_true(s[1454] and s[1411], "city and zone")
    assert_eq(s[1414], nil)
  end)

  it("perf_3000: 3000 road points route in < 0.2 s", function()
    local roads = {}
    for i = 1, 3000 do
      local links = {}
      if i > 1 then links[#links + 1] = i - 1 end
      if i < 3000 then links[#links + 1] = i + 1 end
      roads[i] = { id = i, x = (i % 60) * 30, y = math.floor(i / 60) * 30, inst = 0, zone = 1, links = links }
    end
    local t0 = os.clock()
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 1800, y = 1500, inst = 0, zones = Z(1) },
      roads = roads,
    }))
    local dt = os.clock() - t0
    assert_true(r ~= nil, "route found")
    assert_true(dt < 0.2, "took " .. dt .. " s")
  end)

  local function exitLink(za, zb, ax, ay, bx, by, opts)
    local e = { a = { x = ax, y = ay, inst = 0, zones = Z(za) }, b = { x = bx, y = by, inst = 0, zones = Z(zb) },
      yards = math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) }
    for k, v in pairs(opts or {}) do e[k] = v end
    return e
  end

  it("two-point exit carries you between zones", function()
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 0, y = 200, inst = 0, zones = Z(2) },
      exits = { exitLink(1, 2, 0, 90, 0, 110) },
    }))
    assert_eq(#r.legs, 1); assert_true(hasPoint(r.legs[1], 0, 110), "via the far end")
  end)

  it("one-way exit is not used backwards", function()
    local r = R.Find(world({
      start = { x = 0, y = 200, inst = 0, zones = Z(2) },
      dest = { x = 0, y = 0, inst = 0, zones = Z(1) },
      exits = { exitLink(1, 2, 0, 90, 0, 110, { oneway = true }) },
    }))
    assert_eq(r, nil)
  end)

  it("offroad exit loses to a road exit unless it saves over 5 min", function()
    local w = world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 0, y = 200, inst = 0, zones = Z(2) },
      exits = { exitLink(1, 2, 0, 95, 0, 105, { offroad = true }), exitLink(1, 2, 400, 95, 400, 105) },
    })
    local r = R.Find(w)
    assert_true(hasPoint(r.legs[1], 400, 105), "road exit used")
  end)

  it("long off-road walks lose to roads; time shown is real", function()
    local roads = {}
    for i = 0, 20 do
      roads[#roads + 1] = { id = i + 1, x = i * 100, y = 300, inst = 0, zone = 1,
        links = { i > 0 and i or nil, i < 20 and i + 2 or nil } }
    end
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 2000, y = 0, inst = 0, zones = Z(1) },
      roads = roads, speed = 10,
    }))
    local onRoad = false
    for _, p in ipairs(r.legs[1].points) do if p.y == 300 then onRoad = true end end
    assert_true(onRoad, "road used")
    local len, pts = 0, r.legs[1].points
    for i = 2, #pts do len = len + math.sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].y - pts[i - 1].y) ^ 2) end
    assert_near(r.total, len / 10, 0.01, "real time, no penalty")
  end)

  it("transport wait comes from data; lift text", function()
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 1, zones = Z(1413) },
      dest = { x = 0, y = 20, inst = 1, zones = Z(1441) },
      transports = { { kind = "lift", label = "Great Lift", secs = 20, wait = 15,
        a = { x = 0, y = 5, inst = 1, zones = Z(1413), name = "The Barrens" },
        b = { x = 0, y = 5, inst = 1, zones = Z(1441), name = "Thousand Needles" } } },
    }))
    assert_eq(modes(r), "walk,lift,walk")
    assert_near(r.legs[2].secs, 35)
    assert_eq(r.legs[2].text, "Take the lift to Thousand Needles")
    assert_eq(r.legs[1].text, "Go to Great Lift")
  end)

  it("a road wins when it is a bit longer; a road 50% longer loses to walking straight across", function()
    local function via(top)
      return R.Find(world({
        start = { x = 0, y = 0, inst = 0, zones = Z(1) },
        dest = { x = 1000, y = 0, inst = 0, zones = Z(1) },
        roads = {
          { id = 1, x = 0, y = 10, inst = 0, zone = 1, links = { 2 } },
          { id = 2, x = 500, y = top, inst = 0, zone = 1, links = { 1, 3 } },
          { id = 3, x = 1000, y = 10, inst = 0, zone = 1, links = { 2 } },
        },
      }))
    end
    assert_true(hasPoint(via(250).legs[1], 500, 250), "road about 12% longer: follows the road")
    -- 8 Dec, Arathi: a 504 yd walk across open grass was sent round a 757 yd road
    assert_true(not hasPoint(via(560).legs[1], 500, 560), "road about 50% longer: straight across")
  end)

  it("a destination label replaces 'Go to your pin'", function()
    local r = R.Find(world({
      start = { x = 0, y = 0, inst = 0, zones = Z(1) },
      dest = { x = 30, y = 40, inst = 0, zones = Z(1), label = "Kill Mottled Boar (3/8)" },
    }))
    assert_eq(r.legs[1].text, "Kill Mottled Boar (3/8)")
  end)

  it("straight: every walk is one straight line from where it starts to where it ends (roads ignored for drawing)", function()
    local roads = {
      { id = 1, x = 0, y = 20, inst = 0, zone = 1, links = { 2 } },
      { id = 2, x = 500, y = 80, inst = 0, zone = 1, links = { 1, 3 } },
      { id = 3, x = 1000, y = 20, inst = 0, zone = 1, links = { 2 } },
    }
    local Z = { [1] = true }
    local function w(straight)
      return { speed = 7, flightSpeed = 30, exits = {}, roads = roads, flights = {}, flightLinks = {}, badFlights = {},
        transports = {}, teleports = {}, avoid = {}, straight = straight,
        start = { x = 0, y = 0, inst = 0, zones = Z }, dest = { x = 1000, y = 0, inst = 0, zones = Z } }
    end
    local bent = ns.Route.Find(w(false))
    local direct = ns.Route.Find(w(true))
    assert_true(#bent.legs[1].points > 2, "the road route bends")
    assert_eq(#direct.legs[1].points, 2, "straight: two points")
    assert_eq(direct.legs[1].points[1].x, 0); assert_eq(direct.legs[1].points[2].x, 1000)
  end)
end
