-- Only flight paths you really have: what a flight map shows beats the map API's flag.
return function(ns)
  local stub = loadstring(py_read("tests/wowstub.lua"), "@tests/wowstub.lua")()
  load_addon(ns, { "Geo.lua", "Graph.lua", "Route.lua", "Roads.lua", "Follow.lua",
    "Data/Exits.lua", "Data/Roads.lua", "Data/Transports.lua", "Data/Travel.lua",
    "Pos.lua", "Flights.lua", "Core.lua" })
  stub.fire("ADDON_LOADED", "GPSForever")
  stub.fire("PLAYER_LOGIN")
  local F = ns.Flights

  local function ids(list)
    local s = {}
    for _, n in ipairs(list) do s[n.id] = true end
    return s
  end
  -- the map API claims Stormwind (2), Sentinel Hill (4) and Booty Bay (19) are discovered
  local function api(...)
    local t = {}
    for _, id in ipairs({ ... }) do t[#t + 1] = { nodeID = id, isUndiscovered = false } end
    stub.taxiNodes = t
  end
  -- what the open flight map shows: id -> state (0 current, 1 reachable, 2 unreachable)
  local function flightMap(states)
    local t, slot = {}, 0
    for id, st in pairs(states) do
      slot = slot + 1
      t[#t + 1] = { nodeID = id, slotIndex = slot, state = st }
    end
    stub.allTaxi = t
    stub.pos = { x = 478.6, y = -8832.8, inst = 0 }
    stub.fire("TAXIMAP_OPENED", 1)
  end

  it("before any flight master visit the map API is used", function()
    api(2, 4, 19)
    local d = ids(F.Discovered(0))
    assert_true(d[2] and d[4] and d[19], "API nodes used")
  end)

  it("a flight map that disagrees wins, and the API is no longer trusted", function()
    api(2, 4, 19)
    flightMap({ [2] = 0, [4] = 1 }) -- Booty Bay not known
    local d = ids(F.Discovered(0))
    assert_true(d[2] and d[4], "known ones kept")
    assert_eq(d[19], nil, "Booty Bay not offered")
    assert_eq(GPSForeverDB.flights.api, "bad")
  end)

  it("an unreachable node on the flight map is not used", function()
    flightMap({ [2] = 0, [4] = 2 })
    local d = ids(F.Discovered(0))
    assert_eq(d[4], nil)
  end)

  it("with the API untrusted, a node only the API claims is not used", function()
    api(2, 6)
    GPSForeverDB.flights.seen[6] = nil
    local d = ids(F.Discovered(0))
    assert_eq(d[6], nil, "Ironforge only from the API: not trusted")
  end)

  it("a flight map that agrees with the API makes it trusted", function()
    GPSForeverDB.flights = { known = {}, seen = {}, links = {}, times = {}, bad = {} }
    api(2, 4)
    flightMap({ [2] = 0, [4] = 1 })
    assert_eq(GPSForeverDB.flights.api, "ok")
  end)

  it("no flight leg to a flight master you lack", function()
    GPSForeverDB.flights = { known = {}, seen = {}, links = {}, times = {}, bad = {} }
    api(2, 19)
    flightMap({ [2] = 0 }) -- only Stormwind known
    stub.pos = { x = 478.6, y = -8832.8, inst = 0 }
    stub.map = 1453
    ns.Core.SetDest(464.1, -14473.0, 0, { [1434] = true }, "Booty Bay")
    for _, leg in ipairs(ns.Core.route.legs) do
      assert_true(leg.mode ~= "flight", "no flight: " .. leg.text)
    end
  end)

  it("/gps flights lists the known flight masters", function()
    stub.printed = {}
    SlashCmdList.GPSFOREVER("flights")
    local all = table.concat(stub.printed, "\n")
    assert_true(all:find("Stormwind") ~= nil, all)
  end)
end
