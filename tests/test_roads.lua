return function(ns)
  load_addon(ns, { "Geo.lua", "Roads.lua" })
  local Rd = ns.Roads

  local function count(store)
    local n = 0
    for _ in pairs(store.points) do n = n + 1 end
    return n
  end
  local function linked(store, a, b) return store.points[a].links[b] and store.points[b].links[a] end

  it("spacing: moves under 15 yd are ignored", function()
    local s = Rd.New({})
    Rd.Add(s, 0, 0, 0, 1); Rd.Add(s, 5, 0, 0, 1); Rd.Add(s, 10, 0, 0, 1)
    assert_eq(count(s), 1)
  end)

  it("merge: riding the same road twice barely grows it", function()
    local s = Rd.New({})
    for x = 0, 300, 15 do Rd.Add(s, x, 0, 0, 1) end
    local first = count(s)
    for x = 0, 300, 15 do Rd.Add(s, x, 3, 0, 1) end
    assert_true(count(s) <= first * 1.1, "grew from " .. first .. " to " .. count(s))
  end)

  it("link chain", function()
    local s = Rd.New({})
    local a = Rd.Add(s, 0, 0, 0, 1)
    local b = Rd.Add(s, 20, 0, 0, 1)
    local c = Rd.Add(s, 40, 0, 0, 1)
    assert_true(linked(s, a, b) and linked(s, b, c), "a-b-c linked")
    assert_true(not s.points[a].links[c], "a-c not linked")
  end)

  it("Break stops the link", function()
    local s = Rd.New({})
    local a = Rd.Add(s, 0, 0, 0, 1)
    Rd.Break(s)
    local b = Rd.Add(s, 20, 0, 0, 1)
    assert_true(not s.points[a].links[b], "no link after Break")
  end)

  it("a jump over 60 yd is not linked", function()
    local s = Rd.New({})
    local a = Rd.Add(s, 0, 0, 0, 1)
    local b = Rd.Add(s, 70, 0, 0, 1)
    assert_true(b ~= nil and not s.points[a].links[b], "no link over a jump")
  end)

  it("ForgetNear removes points and links to them", function()
    local s = Rd.New({})
    local a = Rd.Add(s, 0, 0, 0, 1)
    local b = Rd.Add(s, 20, 0, 0, 1)
    local c = Rd.Add(s, 40, 0, 0, 1)
    Rd.ForgetNear(s, 20, 0, 0, 5)
    assert_eq(s.points[b], nil)
    assert_true(not s.points[a].links[b] and not s.points[c].links[b], "links to b gone")
  end)

  it("Prune keeps the cap, dropping loose points oldest first", function()
    local s = Rd.New({})
    local ids = {}
    for i = 1, 10 do Rd.Break(s); ids[i] = Rd.Add(s, i * 100, 0, 0, 1) end
    Rd.Prune(s, 5)
    assert_eq(count(s), 5)
    assert_eq(s.points[ids[1]], nil); assert_true(s.points[ids[10]] ~= nil, "newest kept")
  end)

  it("ForWorld gives world.roads shape for one instance", function()
    local s = Rd.New({})
    Rd.Add(s, 0, 0, 0, 1); Rd.Add(s, 20, 0, 0, 1); Rd.Break(s); Rd.Add(s, 0, 0, 1, 9)
    local list = Rd.ForWorld(s, 0)
    assert_eq(#list, 2)
    assert_eq(list[1].inst, 0); assert_eq(#list[1].links, 1)
  end)

  it("merge lookup survives a reload (grid rebuilt from saved points)", function()
    local saved = {}
    local s = Rd.New(saved)
    Rd.Add(s, 0, 0, 0, 1)
    local s2 = Rd.New(saved)
    Rd.Break(s2)
    Rd.Add(s2, 3, 0, 0, 1)
    assert_eq(count(s2), 1)
  end)
end
