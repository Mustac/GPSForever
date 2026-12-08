return function(ns)
  load_addon(ns, { "Geo.lua" })
  local G, PI = ns.Geo, math.pi

  it("Dist 3-4-5", function() assert_eq(G.Dist(0, 0, 3, 4), 5) end)

  it("Bearing north/west/east/south (HBD convention)", function()
    assert_near(G.Bearing(0, 0, 0, 10), 0, 1e-9, "north")
    assert_near(G.Bearing(0, 0, 10, 0), PI / 2, 1e-9, "west")
    assert_near(G.Bearing(0, 0, -10, 0), 3 * PI / 2, 1e-9, "east")
    assert_near(G.Bearing(0, 0, 0, -10), PI, 1e-9, "south")
  end)

  it("SegDist beside and past the end", function()
    assert_eq(G.SegDist(5, 5, 0, 0, 10, 0), 5)
    assert_eq(G.SegDist(15, 0, 0, 0, 10, 0), 5)
  end)

  it("PolyDist returns distance and segment", function()
    local d, i = G.PolyDist(5, 1, { { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 10, y = 10 } })
    assert_eq(d, 1); assert_eq(i, 1)
  end)

  it("RelAngle wraps into (-pi, pi]", function()
    assert_near(G.RelAngle(0.1, 6.2), 0.1 - 6.2 + 2 * PI, 1e-9)
    assert_near(G.RelAngle(PI, 0), PI, 1e-9)
  end)
end
