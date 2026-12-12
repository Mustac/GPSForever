return function(ns)
  load_addon(ns, { "Geo.lua", "Follow.lua" })
  local F, PI = ns.Follow, math.pi

  local function P(x, y, inst) return { x = x, y = y, inst = inst or 0 } end
  local function walkRoute()
    return { total = 100, legs = {
      { mode = "walk", from = P(0, 0), to = P(1000, 0), points = { P(0, 0), P(500, 0), P(1000, 0) } },
      { mode = "boat", from = P(1000, 0), to = P(0, 0, 1), points = { P(1000, 0), P(0, 0, 1) } },
      { mode = "walk", from = P(0, 0, 1), to = P(100, 0, 1), points = { P(0, 0, 1), P(100, 0, 1) } },
    } }
  end

  it("walk leg done at 14 yd, not at 16", function()
    local r = walkRoute()
    local s = { leg = 1, lastReroute = 0 }
    local _, ev = F.Step(s, r, P(984, 0), 10)
    assert_eq(ev, nil); assert_eq(s.leg, 1)
    _, ev = F.Step(s, r, P(986, 0), 10)
    assert_eq(ev, "legdone"); assert_eq(s.leg, 2)
  end)

  it("boat leg done at 50 yd after the jump", function()
    local s = { leg = 2, lastReroute = 0 }
    local _, ev = F.Step(s, walkRoute(), P(50, 0, 1), 10)
    assert_eq(ev, "legdone"); assert_eq(s.leg, 3)
  end)

  it("last leg done gives arrived", function()
    local s = { leg = 3, lastReroute = 0 }
    local _, ev = F.Step(s, walkRoute(), P(95, 0, 1), 10)
    assert_eq(ev, "arrived")
  end)

  it("offroute at 151 yd, not again within 5 s", function()
    local r = walkRoute()
    local s = { leg = 1, lastReroute = 0 }
    local _, ev = F.Step(s, r, P(300, 149), 10)
    assert_eq(ev, nil)
    _, ev = F.Step(s, r, P(300, 151), 10)
    assert_eq(ev, "offroute")
    _, ev = F.Step(s, r, P(300, 160), 13)
    assert_eq(ev, nil)
    _, ev = F.Step(s, r, P(300, 160), 15.1)
    assert_eq(ev, "offroute")
  end)

  -- 12 Dec "lines": routed at Booty Bay (walk there 0 s, then fly), he went elsewhere without the flight; with the
  -- flight as the next step nothing ever rerouted, so a line ran from him back to Booty Bay plus the whole flight
  it("flight next: away from the flight master and not flying -> offroute; waiting there or in the air -> no", function()
    local function flyRoute()
      return { total = 100, legs = {
        { mode = "walk", from = P(0, 0), to = P(0, 0), points = { P(0, 0), P(0, 0) } },
        { mode = "flight", from = P(0, 0), to = P(5000, 5000), points = { P(0, 0), P(2500, 0), P(5000, 5000) } },
        { mode = "walk", from = P(5000, 5000), to = P(5100, 5000), points = { P(5000, 5000), P(5100, 5000) } } } }
    end
    local taxi = false
    local old = F.OnTaxi
    F.OnTaxi = function() return taxi end
    local r = flyRoute()
    local s = { leg = 2, lastReroute = 0 }
    local _, ev = F.Step(s, r, P(40, 30), 10)
    assert_eq(ev, nil, "waiting at the flight master")
    taxi = true
    _, ev = F.Step(s, r, P(2000, 0), 20)
    assert_eq(ev, nil, "in the air")
    taxi = false
    _, ev = F.Step(s, r, P(2000, 2400), 30)
    assert_eq(ev, "offroute", "landed somewhere else / walked off without flying")
    _, ev = F.Step(s, r, P(2000, 2400), 32)
    assert_eq(ev, nil, "not again within 5 s")
    s = { leg = 2, lastReroute = 0 }
    _, ev = F.Step(s, flyRoute(), P(-200, 0, 1), 40)
    assert_eq(ev, "offroute", "other continent")
    F.OnTaxi = old
  end)

  it("boat next: riding along its way -> no; far from the dock and from its way -> offroute", function()
    local r = { total = 100, legs = {
      { mode = "boat", from = P(0, 0), to = P(3000, 0), points = { P(0, 0), P(3000, 0) } } } }
    local s = { leg = 1, lastReroute = 0 }
    local _, ev = F.Step(s, r, P(1500, 120), 10)
    assert_eq(ev, nil, "on the boat")
    _, ev = F.Step(s, r, P(1500, 900), 20)
    assert_eq(ev, "offroute")
  end)

  it("no position: no event, state unchanged", function()
    local s = { leg = 1, lastReroute = 0 }
    local s2, ev = F.Step(s, walkRoute(), nil, 10)
    assert_eq(ev, nil); assert_eq(s2.leg, 1)
  end)

  it("Target is 30 yd ahead along the walk leg, never past its end", function()
    local x, y = F.Target(walkRoute(), { leg = 1 }, P(100, 10))
    assert_near(x, 130, 0.01); assert_near(y, 0, 0.01)
    x = F.Target(walkRoute(), { leg = 1 }, P(990, 10))
    assert_near(x, 1000, 0.01)
  end)

  it("Frame: ahead 0, left 16, right 48", function()
    assert_eq(F.Frame(0, 64), 0)
    assert_eq(F.Frame(PI / 2, 64), 16)
    assert_eq(F.Frame(-PI / 2, 64), 48)
    assert_eq(F.Frame(PI, 64), 32)
  end)

  it("lift leg: same spot top and bottom, done only once in the far zone", function()
    local route = { total = 30, legs = {
      { mode = "walk", from = P(0, 0), to = P(0, 50), points = { P(0, 0), P(0, 50) } },
      { mode = "lift", from = P(0, 50), to = { x = 0, y = 50, inst = 0, zones = { [1441] = true } },
        points = { P(0, 50), P(0, 50) } },
      { mode = "walk", from = P(0, 50), to = P(0, 400), points = { P(0, 50), P(0, 400) } },
    } }
    local s = { leg = 2, lastReroute = 0 }
    local top = { x = 0, y = 50, inst = 0, zones = { [1413] = true } }
    local _, ev = F.Step(s, route, top, 10)
    assert_eq(ev, nil); assert_eq(s.leg, 2)
    local bottom = { x = 0, y = 50, inst = 0, zones = { [1441] = true } }
    _, ev = F.Step(s, route, bottom, 11)
    assert_eq(ev, "legdone"); assert_eq(s.leg, 3)
  end)

  it("Remaining: starts at the character and skips what is behind", function()
    local r = walkRoute()
    local path = F.Remaining(r, { leg = 1 }, P(700, 10))
    assert_eq(path[1].mode, "walk")
    assert_eq(path[1].pts[1].x, 700); assert_eq(path[1].pts[1].y, 10)
    assert_eq(path[1].pts[2].x, 700); assert_eq(path[1].pts[2].y, 0) -- straight onto the road
    assert_eq(path[1].pts[3].x, 1000) -- the 500 corner is behind you
    assert_eq(#path, 3)
    assert_eq(path[2].mode, "boat")
  end)

  it("Remaining: before a boat, walks you to the dock first", function()
    local path = F.Remaining(walkRoute(), { leg = 2 }, P(900, 0))
    assert_eq(path[1].mode, "walk")
    assert_eq(path[1].pts[1].x, 900); assert_eq(path[1].pts[2].x, 1000)
    assert_eq(path[2].mode, "boat")
  end)

  it("Remaining: no position gives the whole route from the current leg", function()
    local path = F.Remaining(walkRoute(), { leg = 2 }, nil)
    assert_eq(#path, 2); assert_eq(path[1].mode, "boat")
  end)

  local function legOf(pts)
    local ps = {}
    for i, q in ipairs(pts) do ps[i] = P(q[1], q[2]) end
    return { total = 100, legs = { { mode = "walk", from = ps[1], to = ps[#ps], points = ps } } }
  end

  it("Target looks ahead along the road and never points back after a corner", function()
    local r = legOf({ { 0, 0 }, { 100, 0 }, { 100, 100 } })
    local st = { leg = 1 }
    -- just past the corner on the first road's line: the corner point itself is behind you
    local x, y = F.Target(r, st, P(98, -4))
    assert_true(y > 20, ("target ahead round the corner, got %s,%s"):format(x, y))
  end)

  it("Target keeps going forward on a hairpin road", function()
    local r = legOf({ { 0, 0 }, { 100, 0 }, { 100, 10 }, { 0, 10 } })
    local st = { leg = 1, s = 150 } -- already on the way back
    local x = F.Target(r, st, P(50, 4)) -- nearer the first road than the second
    assert_true(x < 30, "still heading back along the second road, got x=" .. x)
  end)

  it("progress along the road only grows", function()
    local r = legOf({ { 0, 0 }, { 100, 0 }, { 100, 100 } })
    local st = { leg = 1 }
    F.Target(r, st, P(60, 2))
    local s1 = st.s
    F.Target(r, st, P(40, 2)) -- stepped back a little
    assert_true(st.s >= s1 - 30, "no big jump back")
    assert_true(s1 > 50, "progress recorded")
  end)

  it("Remaining starts at you and goes on from your progress", function()
    local r = legOf({ { 0, 0 }, { 100, 0 }, { 100, 10 }, { 0, 10 } })
    local path = F.Remaining(r, { leg = 1, s = 150 }, P(50, 4))
    local p2 = path[1].pts[2]
    assert_true(p2.y == 10 and p2.x <= 50, ("next point is on the way back, got %s,%s"):format(p2.x, p2.y))
  end)

  it("a point within 20 yd counts as reached: the arrow moves on to the next one", function()
    local r = legOf({ { 0, 0 }, { 100, 0 }, { 100, 100 } })
    local st = { leg = 1 }
    local x, y = F.Target(r, st, P(90, 15)) -- 18 yd from the corner
    assert_true(st.s >= 100, "corner reached")
    assert_true(y > 20, ("pointing past the corner, got %s,%s"):format(x, y))
  end)

  it("Left counts the yards still to walk", function()
    local r = legOf({ { 0, 0 }, { 100, 0 }, { 100, 100 } })
    assert_near(F.Left(r.legs[1], { leg = 1 }, P(50, 0)), 150, 0.01)
  end)

  it("Remaining for drawing: onto the road where you are, keeps a corner you are near (no shortcut jump)", function()
    local r = legOf({ { 0, 0 }, { 100, 0 }, { 100, 100 } })
    local st = { leg = 1 }
    F.Target(r, st, P(90, 5)) -- the arrow counts the corner as reached
    local pts = F.Remaining(r, st, P(90, 5))[1].pts
    assert_eq(pts[2].x, 90); assert_eq(pts[2].y, 0)
    assert_eq(pts[3].x, 100); assert_eq(pts[3].y, 0)
    assert_eq(pts[4].y, 100)
  end)

  it("Remaining: what lies after the next route point only changes when you pass a point", function()
    local r = legOf({ { 0, 0 }, { 100, 0 }, { 100, 100 } })
    local st = { leg = 1 }
    local a = F.Remaining(r, st, P(30, 2))[1]
    local b = F.Remaining(r, st, P(37, 1))[1]
    assert_eq(a.fixedFrom, 3, "pts[3] on are route points")
    assert_eq(a.sig, b.sig, "same route points ahead")
    local c = F.Remaining(r, st, P(100, 30))[1]
    assert_true(c.sig ~= a.sig, "corner passed")
  end)

  it("Anchors: fixed spots along the road (do not move with you), from where you are on", function()
    local r = legOf({ { 0, 0 }, { 100, 0 }, { 100, 100 } })
    local st = { leg = 1 }
    local a = F.Anchors(r, st, P(31, 2), 7)
    local b = F.Anchors(r, st, P(33, 1), 7)
    assert_eq(a[1].x, 35); assert_eq(a[1].y, 0)
    assert_eq(a[1].key, b[1].key); assert_eq(a[1].x, b[1].x)
    assert_eq(a[2].x, 42)
    local last = a[#a]
    assert_eq(last.x, 100); assert_eq(last.y, 100)
    local c = F.Anchors(r, st, P(37, 1), 7)
    assert_eq(c[1].x, 42, "35 passed")
  end)

  it("straight arrow: on a walk it points at the walk's end (the goal), not along the road", function()
    local r = { total = 100, legs = {
      { mode = "walk", from = P(0, 0), to = P(1000, 0), points = { P(0, 0), P(0, 500), P(1000, 500), P(1000, 0) } } } }
    local s = { leg = 1, lastReroute = 0 }
    F.STRAIGHT = false
    local x, y = F.Target(r, s, P(0, 10))
    assert_near(x, 0, 0.01); assert_true(y > 10, "along the road (north first)")
    F.STRAIGHT = true
    x, y = F.Target(r, s, P(0, 10))
    assert_near(x, 1000, 0.01); assert_near(y, 0, 0.01)
    assert_near(F.Left(r.legs[1], s, P(0, 10)), math.sqrt(1000 * 1000 + 100), 0.01, "yards left: straight to it")
    F.STRAIGHT = nil
  end)

  -- 10 Dec "still strange lines" (a corner at the nearest spot), 12 Dec "the line is twitching a lot when I am moving"
  -- (restarting the line every 2 yards placed all minimap points again): the line is drawn fresh from you each time
  it("straight line: from you straight to where the walk ends, nothing on the route changes as you move", function()
    local r = { total = 100, legs = {
      { mode = "walk", from = P(0, 0), to = P(1000, 0), points = { P(0, 0), P(1000, 0) } },
      { mode = "flight", from = P(1000, 0), to = P(9000, 0), points = { P(1000, 0), P(9000, 0) } },
      { mode = "walk", from = P(9000, 0), to = P(9300, 0), points = { P(9000, 0), P(9300, 0) } } } }
    local s = { leg = 1, lastReroute = 0 }
    F.STRAIGHT = true
    for _, me in ipairs({ P(300, 100), P(320, 140), P(500, -60) }) do
      local parts = F.Remaining(r, s, me)
      assert_eq(#parts[1].pts, 2, "one straight piece")
      assert_near(parts[1].pts[1].x, me.x, 0.01); assert_near(parts[1].pts[1].y, me.y, 0.01)
      assert_eq(parts[1].pts[2], r.legs[1].to)
      assert_eq(parts[1].fixedFrom, 2)
      assert_eq(parts[1].sig, "1:straight", "same name as you move: the map line is not redrawn")
      local hx, hy, hinst, _, float = F.Head(r, s, me)
      assert_eq(hx, 1000); assert_eq(hy, 0); assert_eq(hinst, 0)
      assert_eq(float, true, "on the minimap edge while out of range")
      for _, a in ipairs(F.Anchors(r, s, me, 40)) do
        assert_true(a.key:sub(1, 2) ~= "1:", "no points along the walk you are on: " .. a.key)
      end
      local _, ev = F.Step(s, r, me, 100)
      assert_eq(ev, nil, "no reroute for stepping aside")
    end
    assert_eq(#r.legs[1].points, 2); assert_eq(r.legs[1].points[1].x, 0, "the route itself is left alone")
    F.STRAIGHT = nil
  end)

  it("straight line: going well away from the goal reroutes", function()
    local r = { total = 100, legs = {
      { mode = "walk", from = P(0, 0), to = P(1000, 0), points = { P(0, 0), P(1000, 0) } } } }
    local s = { leg = 1, lastReroute = 0 }
    F.STRAIGHT = true
    local _, ev = F.Step(s, r, P(500, 0), 10)
    assert_eq(ev, nil)
    _, ev = F.Step(s, r, P(-200, 0), 20)  -- 1200 yd from the goal, 500 yd further than you were
    assert_eq(ev, "offroute")
    F.STRAIGHT = nil
  end)
end
