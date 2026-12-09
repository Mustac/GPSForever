return function(ns)
  load_addon(ns, { "Geo.lua", "Graph.lua", "Route.lua", "Terrain.lua" })
  local T, R = ns.Terrain, ns.Route
  local SIZE = 1600 / 3

  -- one test tile (ty 32, tx 32): x 0 .. -533 (west to east), y 0 .. -533 (north to south). A wall of cliff
  -- down the middle (column 16) from the north edge, open for the last 4 rows (y below -466). The tile north of it
  -- is all cliff, so the only way round is the gap.
  local function tileString(wallRows)
    local parts = {}
    for r = 0, 31 do
      if r < wallRows then
        parts[#parts + 1] = "016,2,015"
      else
        parts[#parts + 1] = "032"
      end
    end
    return table.concat(parts, ",")
  end
  local function setWall(rows)
    ns.TerrainData = { cells = 32, tile = SIZE, [0] = { [32 * 64 + 32] = tileString(rows), [31 * 64 + 32] = "2" } }
    T.Reset()
  end
  setWall(28)

  local Z = { [1] = true }
  local function world(st, de, roads)
    return { speed = 7, flightSpeed = 30, exits = {}, roads = roads or {}, flights = {}, flightLinks = {},
      badFlights = {}, transports = {}, teleports = {}, avoid = {},
      start = { x = st[1], y = st[2], inst = 0, zones = Z }, dest = { x = de[1], y = de[2], inst = 0, zones = Z } }
  end

  it("reads a cell's class: open, cliff, and open where there is no data", function()
    assert_eq(T.Class(0, -100, -100), 0)
    assert_eq(T.Class(0, -275, -100), 2, "the wall")
    assert_eq(T.Class(0, -275, -500), 0, "the gap at the south end")
    assert_eq(T.Class(0, 5000, 5000), 0, "no data: open")
    assert_eq(T.Class(7, -275, -100), 0, "other instance: open")
  end)

  it("a line over the cliff costs extra yards; one beside it costs nothing", function()
    assert_true(T.Extra(0, -120, -150, -430, -150) > 0, "crosses the wall")
    assert_eq(T.Extra(0, -120, -150, -120, -400), 0, "stays west of it")
    assert_eq(T.Extra(0, -120, -500, -430, -500), 0, "through the gap")
  end)

  it("a walk with a cliff in the way goes round it, and takes longer", function()
    local r = R.Find(world({ -120, -150 }, { -430, -150 }))
    assert_true(r, "found")
    local leg = r.legs[1]
    assert_eq(leg.mode, "walk")
    local south = false
    for _, p in ipairs(leg.points) do if p.y < -450 then south = true end end
    assert_true(south, "the line goes through the gap in the south")
    for k = 2, #leg.points do
      local a, b = leg.points[k - 1], leg.points[k]
      assert_true(T.Extra(0, a.x, a.y, b.x, b.y) == 0, "no piece of the line crosses the cliff: piece " .. k)
    end
    assert_true(leg.secs > 310 / 7 * 1.5, "the time is the real walk round: " .. leg.secs)
    assert_eq(leg.points[1].x, -120); assert_eq(leg.points[#leg.points].x, -430)
  end)

  it("no gap at all: still a route (straight over), never no route", function()
    setWall(32)
    local r = R.Find(world({ -120, -150 }, { -430, -150 }))
    assert_true(r and r.legs[1], "found")
    setWall(28)
  end)

  it("a road round the cliff beats climbing over it", function()
    -- road: from west of the wall down through the gap and up the east side
    local roads = {
      { id = 1, x = -150, y = -180, inst = 0, zone = 1, links = { 2 } },
      { id = 2, x = -275, y = -500, inst = 0, zone = 1, links = { 1, 3 } },
      { id = 3, x = -400, y = -180, inst = 0, zone = 1, links = { 2 } },
    }
    local r = R.Find(world({ -120, -150 }, { -430, -150 }, roads))
    local usedRoad = false
    for _, p in ipairs(r.legs[1].points) do if p.kind == "road" then usedRoad = true end end
    assert_true(usedRoad, "goes by the road")
  end)

  it("without terrain data routes are as before", function()
    ns.TerrainData = nil
    T.Reset()
    local r = R.Find(world({ -120, -150 }, { -430, -150 }))
    assert_eq(#r.legs[1].points, 2, "straight")
    setWall(28)
  end)

  it("the real data: both continents, Elwynn's open fields and the mountains north of Goldshire", function()
    ns.TerrainData = nil
    T.Reset()
    local f = assert(loadstring(py_read("Data/Terrain.lua"), "Data/Terrain.lua"))
    f("GPSForever", ns)
    assert_true(T.Has(0) and T.Has(1), "both continents")
    assert_eq(T.Class(0, 62, -9464), 0, "Goldshire")
    local steep = 0
    for k = 0, 10 do if T.Class(0, -300 + k * 40, -8950) == 2 then steep = steep + 1 end end
    assert_true(steep > 0, "the hills between Northshire and Goldshire have cliffs")
    setWall(28)
  end)

  it("switched off (the game's /gps terrain off): no terrain at all, routes as before", function()
    setWall(28)
    T.enabled = false
    assert_true(not T.Has(0))
    local r = R.Find(world({ -120, -150 }, { -430, -150 }))
    assert_eq(#r.legs[1].points, 2, "straight")
    T.enabled = nil
    assert_true(T.Has(0))
  end)
end
