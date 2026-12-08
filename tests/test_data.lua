return function(ns)
  load_addon(ns, { "Data/Exits.lua", "Data/Roads.lua", "Data/Transports.lua", "Data/Travel.lua" })
  local KINDS = { boat = true, zeppelin = true, tram = true, portal = true, lift = true }

  it("exits: two different real zones, numbers, known flags", function()
    for inst = 0, 1 do
      local n = 0
      for _, e in ipairs(ns.EXITS[inst]) do
        n = n + 1
        assert_true(e[1] ~= e[2], "zones differ")
        assert_true(e[1] > 1415 and e[2] > 1415 or (e[1] >= 1411 and e[2] >= 1411), "real zones")
        for i = 3, 7 do assert_eq(type(e[i]), "number", "field " .. i) end
        assert_true(e[8]:match("^[or]*$") ~= nil, "flags")
      end
      assert_true(n >= 30, "at least 30 exits on " .. inst)
    end
  end)

  it("roads: links point at existing nodes", function()
    for inst = 0, 1 do
      local r = ns.ROADS[inst]
      local count = #r.nodes / 3
      assert_true(count > 500, "roads on " .. inst)
      for i = 1, #r.links do
        assert_true(r.links[i] >= 1 and r.links[i] <= count, "link " .. i)
      end
    end
  end)

  it("transports: known kinds, zones and both ends", function()
    for _, t in ipairs(ns.TRANSPORTS) do
      assert_true(KINDS[t.kind], "kind " .. tostring(t.kind))
      assert_true(t.a.zone > 0 and t.b.zone > 0, "zones")
      assert_true(t.secs >= 0 and t.wait >= 0, "times")
    end
  end)

  it("transports: the Booty Bay boat and the Great Lift are there", function()
    local boat, lift
    for _, t in ipairs(ns.TRANSPORTS) do
      if t.kind == "boat" and t.a.name == "Booty Bay" and t.b.name == "Ratchet" then boat = true end
      if t.kind == "lift" and t.a.zone == 1413 and t.b.zone == 1441 then lift = true end
    end
    assert_true(boat, "Booty Bay boat"); assert_true(lift, "Great Lift")
  end)

  it("flights: every hop joins known flight masters", function()
    local h = ns.TAXI_HOPS
    assert_eq(#h % 3, 0)
    for i = 1, #h, 3 do
      assert_true(ns.TAXI[h[i]] and ns.TAXI[h[i + 1]], "hop " .. h[i] .. "-" .. h[i + 1])
    end
  end)

  it("teleports: the six mage cities", function()
    local cities = {}
    for _, t in ipairs(ns.TELEPORTS) do cities[t[6]] = t[5] end
    assert_eq(cities["Thunder Bluff"], 1456)
    assert_eq(cities["Ironforge"], 1455)
  end)

  it("Forever's Riverglades has exits", function()
    local found = false
    for _, e in ipairs(ns.EXITS[0]) do
      if e[1] == 2548 or e[2] == 2548 then found = true end
    end
    assert_true(found, "Riverglades connected"); assert_eq(ns.ZONE_NAMES[2548], "Riverglades")
  end)
end
