-- Loads the addon against a fake game API and drives it through events.
local FILES = { "Geo.lua", "Terrain.lua", "Graph.lua", "Route.lua", "Roads.lua", "Follow.lua", "QuestPick.lua",
  "Data/Exits.lua", "Data/Roads.lua", "Data/Transports.lua", "Data/Travel.lua",
  "Pos.lua", "Flights.lua", "Core.lua", "Arrow.lua", "MapLine.lua", "MiniDots.lua", "QuestNav.lua", "Sync.lua", "UI.lua", "QuestWindow.lua" }

return function(ns)
  local chunk = loadstring(py_read("tests/wowstub.lua"), "@tests/wowstub.lua")
  local stub = chunk()
  -- a fake Questie: one boar quest in Elwynn (zone % -> world yards is -pct*1000 in the fake HBD)
  local questUpdate
  local boarQuest = {
    Id = 7, name = "Boar Hunt",
    Objectives = {
      { Type = "monster", Description = "Mottled Boar", Collected = 0, Needed = 8, Completed = false,
        spawnList = { [113] = { Id = 113, Name = "Mottled Boar", Hostile = true, TooltipKey = "m_113",
          Spawns = { [12] = { { 60, 60 }, { 90, 90 } } } } } },
    },
    SpecialObjectives = {},
    Finisher = { NPC = { 240 } },
    IsComplete = function() return 0 end,
  }
  local menuBuilt
  local modules = {
    QuestieDB = { GetQuest = function(id) return (id == 7 and boarQuest) or (id == 8 and stub.crateQuest) or nil end,
      GetNPC = function(_, id)
        if id == 113 then -- the boar walks a patrol
          return { name = "Mottled Boar", spawns = { [12] = { { 60, 60 }, { 90, 90 } } },
            waypoints = { [12] = { { { 60, 60 }, { 70, 60 }, { 70, 70 } } } } }
        end
        return { name = "Marshal", friendly = true, spawns = { [12] = { { 10, 10 } } } }
      end,
      GetObject = function(_, id)
        if id == 77 then return { name = "Supply Crate", spawns = { [12] = { { 45, 45 } } } } end
      end,
      GetItem = function() return nil end },
    ZoneDB = { GetUiMapIdByAreaId = function(_, area) return area == 12 and 1429 or nil end,
      GetDungeonLocation = function() return nil end },
    QuestieComms = { remoteQuestLogs = {} },
    QuestLogCache = { questLog_DO_NOT_MODIFY = { [7] = { title = "Boar Hunt" } } },
    QuestieQuest = { IsQuestTracked = function(_, id) return stub.tracked[id] ~= false end },
    TrackerMenu = { GetMenuForQuest = function(self, quest)
      local sub = { { text = "Mottled Boar: 0/8", menuList = {} } }
      menuBuilt = { { text = quest.name, isTitle = true }, { text = "Objectives", hasArrow = true, menuList = sub } }
      return menuBuilt
    end },
  }
  QuestieLoader = { ImportModule = function(_, name) return modules[name] end }
  Questie = { API = { isReady = true, RegisterForQuestUpdates = function(fn) questUpdate = fn end } }
  stub.questie = { quest = boarQuest, modules = modules, update = function(...) if questUpdate then questUpdate(...) end end }

  -- strict: the addon may only create its saved variables and slash command globals
  local ALLOWED = { GPSForeverDB = true, SLASH_GPSFOREVER1 = true }
  setmetatable(_G, { __newindex = function(t, k, v)
    if not ALLOWED[k] then error("accidental global: " .. tostring(k), 2) end
    rawset(t, k, v)
  end })

  it("loads and logs in without errors", function()
    load_addon(ns, FILES)
    stub.fire("ADDON_LOADED", "GPSForever")
    stub.fire("PLAYER_LOGIN")
    stub.fire("PLAYER_ENTERING_WORLD")
    assert_true(GPSForeverDB ~= nil, "saved variables made")
    assert_true(ns.Core ~= nil, "Core")
  end)

  -- Elwynn Forest (1429): the fake HBD maps zone % to world yards as -pct * 1000
  local function pin(map, x, y)
    stub.waypoint = UiMapPoint.CreateFromCoordinates(map, x, y)
    stub.fire("USER_WAYPOINT_UPDATED")
  end

  it("a Ctrl-click pin sets the destination and makes a route", function()
    local routes = 0
    ns.Core.Register(function(event) if event == "route" then routes = routes + 1 end end)
    stub.pos = { x = -400, y = -400, inst = 0 }
    pin(1429, 0.5, 0.5)
    assert_true(ns.Core.dest ~= nil, "dest set")
    assert_near(ns.Core.dest.x, -500, 0.01)
    assert_true(ns.Core.route ~= nil, "route made")
    assert_true(routes >= 1, "listeners told")
  end)

  it("removing the pin stops navigation", function()
    stub.waypoint = nil
    stub.fire("USER_WAYPOINT_UPDATED")
    assert_eq(ns.Core.dest, nil); assert_eq(ns.Core.route, nil)
  end)

  it("no position: the ticker runs without errors", function()
    pin(1429, 0.5, 0.5)
    stub.noPosition = true
    stub.tick(1); stub.tick(1)
    stub.noPosition = false
    assert_true(true)
  end)

  it("arriving clears the pin", function()
    pin(1429, 0.5, 0.5)
    stub.pos = { x = -500, y = -505, inst = 0 }
    stub.tick(0.5)
    assert_eq(ns.Core.dest, nil)
    assert_eq(stub.waypoint, nil)
  end)

  it("road recording adds points while moving", function()
    local before = 0
    for _ in pairs(GPSForeverDB.roads.points) do before = before + 1 end
    for i = 1, 10 do
      stub.pos = { x = -100 - i * 20, y = -100, inst = 0 }
      stub.tick(0.6)
    end
    local after = 0
    for _ in pairs(GPSForeverDB.roads.points) do after = after + 1 end
    assert_true(after >= before + 8, "recorded " .. (after - before))
  end)

  it("a bad flight is passed to the next route search", function()
    ns.Flights.MarkBad(2, 4)
    pin(1429, 0.9, 0.9)
    local w = ns.Core.BuildWorld()
    assert_true(w.badFlights["2-4"], "bad flight in world")
  end)

  it("hearthstone bind is remembered", function()
    stub.pos = { x = -300, y = -300, inst = 0 }
    stub.bind = "Goldshire"
    stub.fire("HEARTHSTONE_BOUND")
    assert_eq(GPSForeverDB.hearth.name, "Goldshire")
    stub.items[6948] = 1
    pin(1429, 0.8, 0.8)
    local w = ns.Core.BuildWorld()
    assert_true(w.hearth and w.hearth.ready, "hearth ready")
  end)

  it("slash commands work", function()
    SlashCmdList.GPSFOREVER("50 60")
    assert_true(GPSForeverDB.mine ~= nil, "/gps x y sets your pin")
    assert_eq(ns.Core.dest.source, "pin")
    SlashCmdList.GPSFOREVER("avoid boat")
    assert_true(GPSForeverDB.avoid.boat, "avoid boat on")
    SlashCmdList.GPSFOREVER("clear")
    assert_eq(GPSForeverDB.mine, nil)
    assert_eq(ns.Core.dest, nil)
  end)

  it("real data: Stormwind to Booty Bay in under 0.3 s, using a flight or the roads", function()
    local sw, bb = ns.TAXI[2], ns.TAXI[19]
    stub.pos = { x = sw[2], y = sw[3], inst = 0 }
    stub.map = 1453
    local t0 = os.clock()
    ns.Core.SetDest(bb[2], bb[3], 0, { [1434] = true }, "Booty Bay")
    local dt = os.clock() - t0
    local r = ns.Core.route
    assert_true(r ~= nil, "route found")
    local m = {}
    for i, l in ipairs(r.legs) do m[i] = l.mode .. ":" .. l.text end
    io.write("  route: " .. table.concat(m, " | ") .. (" (%.0f s, search %.3f s)\n"):format(r.total, dt))
    assert_true(dt < 0.3, "took " .. dt)
  end)

  it("on a flight: a pin set in the air is planned from where you land; the flight is step 1", function()
    local sw, rp = ns.TAXI[2], ns.TAXI[16]
    stub.pos = { x = sw[2], y = sw[3], inst = 0 }
    stub.allTaxi = { { nodeID = 2, slotIndex = 1, state = Enum.FlightPathState.Current },
      { nodeID = 16, slotIndex = 2, state = Enum.FlightPathState.Reachable } }
    TakeTaxiNode(2)                                   -- at the Stormwind flight master: fly to Refuge Pointe
    stub.onTaxi = true
    stub.tick(0.3)
    stub.pos = { x = (sw[2] + rp[2]) / 2, y = (sw[3] + rp[3]) / 2, inst = 0 } -- half way, over the mountains
    ns.Core.SetDest(rp[2] + 60, rp[3] + 60, 0, { [1417] = true }, "pin")
    local r = ns.Core.route
    assert_true(r ~= nil, "route found")
    local m = {}
    for i, l in ipairs(r.legs) do m[i] = l.mode .. ":" .. l.text end
    local joined = table.concat(m, " | ")
    assert_eq(r.legs[1].mode, "flight", joined)
    assert_true(r.legs[1].text:find("Refuge Pointe", 1, true) ~= nil, "flying to where you land: " .. joined)
    assert_eq(r.legs[2].mode, "walk", "then walk from the landing: " .. joined)
    assert_eq(#r.legs, 2, joined)
    -- landed: planned again from the ground
    stub.onTaxi = false
    stub.pos = { x = rp[2], y = rp[3], inst = 0 }
    stub.map = 1417
    stub.tick(0.3)
    assert_eq(ns.Core.route.legs[1].mode, "walk")
    stub.map = 1453
    -- in the air without knowing where to: no route from the sky, the arrow just says you're flying
    stub.onTaxi = true
    stub.tick(0.3)
    GPSForeverDB.flights.flying = nil
    ns.Core.SetDest(sw[2], sw[3], 0, { [1453] = true }, "pin")
    assert_eq(ns.Core.route, nil, "nothing planned from mid-air")
    stub.onTaxi = false
    stub.allTaxi = nil
    stub.tick(0.3)
    ns.Core.ClearDest()
  end)

  it("real data: Stormwind to Orgrimmar crosses the sea by boat", function()
    local og = ns.TAXI[23]
    GPSForeverDB.avoid.boat = nil
    ns.Core.SetDest(og[2], og[3], 1, { [1454] = true }, "Orgrimmar")
    local r = ns.Core.route
    assert_true(r ~= nil, "route found")
    local m = {}
    for i, l in ipairs(r.legs) do m[i] = l.mode .. ":" .. l.text end
    io.write("  route: " .. table.concat(m, " | ") .. (" (%.0f s)\n"):format(r.total))
    local boat
    for _, l in ipairs(r.legs) do if l.mode == "boat" then boat = l end end
    assert_true(boat ~= nil, "a boat step")
  end)

  it("arrow: points ahead at a pin straight north, no errors without a position", function()
    GPSForeverDB.avoid = {}
    stub.pos = { x = 0, y = 0, inst = 0 }
    stub.map = 1429
    stub.facing = 0
    ns.Core.SetDest(0, 600, 0, { [1429] = true }, "north")
    stub.noPosition = true
    stub.tick(0.1)
    stub.noPosition = false
    stub.tick(0.1)
    assert_eq(ns.Arrow.frameIndex, 0)
    stub.facing = math.pi / 2 -- facing west: the pin is to the right
    stub.tick(0.1)
    assert_eq(ns.Arrow.frameIndex, 48)
    assert_true((ns.Arrow.text:GetText() or ""):find("your pin") ~= nil, "leg text shown")
  end)

  it("route line on the world map and dots on the minimap", function()
    ns.Follow.STRAIGHT = false -- road mode: points along the road (straight mode: see "straight line twitching")
    stub.pos = { x = -400, y = -400, inst = 0 }
    stub.map = 1429
    stub.worldMapID = 1429
    ns.MapLine.SetRoute(nil)
    ns.Core.SetDest(-900, -900, 0, { [1429] = true }, "pin")
    ns.MapLine.count = 0
    stub.tick(0.2) -- the map watcher redraws while the map is open
    assert_true(ns.MapLine.count > 0, "lines drawn: " .. tostring(ns.MapLine.count))
    stub.tick(0.6)
    assert_true(ns.MiniDots.count > 0, "dots placed: " .. tostring(ns.MiniDots.count))
    -- walk a bit: both lines start at the character
    stub.pos = { x = -450, y = -450, inst = 0 }
    stub.tick(0.6)
    local p1 = ns.MapLine.lastPath[1].pts[1]
    assert_near(p1.x, -450, 0.01, "map line starts at you"); assert_near(p1.y, -450, 0.01)
    assert_true(ns.MiniDots.nearest and math.abs(ns.MiniDots.nearest.x + 450) < 1, "first minimap dot at you")
    ns.Core.ClearDest()
    assert_eq(ns.MapLine.count, 0); assert_eq(ns.MiniDots.count, 0)
    ns.Core.ApplyArrow() -- back to the saved setting
  end)

  it("step list window: avoid Boats toggle reroutes; rows show the steps", function()
    GPSForeverDB.avoid = {}
    stub.pos = { x = -400, y = -400, inst = 0 }
    ns.Core.SetDest(-900, -900, 0, { [1429] = true }, "pin")
    ns.UI.Toggle()
    assert_true(ns.UI.rowsShown >= 1, "rows shown")
    local searches = 0
    ns.Core.Register(function(ev) if ev == "route" or ev == "noroute" then searches = searches + 1 end end)
    local b = ns.UI.toggles.boat
    b:GetScript("OnClick")(b, "LeftButton")
    assert_true(GPSForeverDB.avoid.boat, "boats avoided")
    assert_true(searches >= 1, "rerouted")
  end)

  it("mage teleport is offered when known and a rune is in the bags", function()
    stub.known[3561] = true
    stub.items[17031] = 1
    local w = ns.Core.BuildWorld() or (function() ns.Core.SetDest(-900, -900, 0, { [1429] = true }) return ns.Core.BuildWorld() end)()
    local found
    for _, t in ipairs(w.teleports) do if t.spellID == 3561 then found = t end end
    assert_true(found and found.ready, "Teleport: Stormwind ready")
    assert_eq(found.name, "Spell 3561")
  end)

  it("smooth lines: moving a little only moves the piece from you onto the road", function()
    ns.Follow.STRAIGHT = false
    stub.pos = { x = -400, y = -400, inst = 0 }
    stub.worldMapID = 1429
    ns.Core.SetDest(-900, -900, 0, { [1429] = true }, "pin")
    stub.tick(0.3)
    local places, draws = ns.MiniDots.places, ns.MapLine.fullDraws
    local firstKey = ns.MiniDots.Keys()[8] -- a point some 50 yd ahead
    local fx, fy = ns.MiniDots.AnchorPos(8)
    -- a few steps along the way
    stub.pos = { x = -402, y = -402, inst = 0 }
    stub.tick(0.11)
    assert_eq(ns.MiniDots.places, places, "minimap points not placed again")
    assert_eq(ns.MapLine.fullDraws, draws, "map line not redrawn")
    assert_near(ns.MiniDots.head.x, -402, 0.5, "the minimap piece from you follows you")
    assert_near(ns.MapLine.headX, -402, 0.5, "the map piece from you follows you")
    -- walk on past a few points: placed again, but the points still ahead stay exactly where they were
    stub.pos = { x = -420, y = -420, inst = 0 }
    stub.tick(0.11)
    assert_true(ns.MiniDots.places > places, "passed points dropped")
    local found
    for i, key in ipairs(ns.MiniDots.Keys()) do
      if key == firstKey then
        found = true
        local x, y = ns.MiniDots.AnchorPos(i)
        assert_near(x, fx, 0.001); assert_near(y, fy, 0.001)
      end
    end
    assert_true(found, "the point ahead is still there")
    ns.Core.ClearDest()
    ns.Core.ApplyArrow() -- back to the saved setting
  end)

  it("straight line twitching (12 Dec): walking around places nothing again; one minimap piece to the goal", function()
    ns.Follow.STRAIGHT = true
    stub.pos = { x = -400, y = -400, inst = 0 }
    stub.worldMapID = 1429
    ns.Core.SetDest(-900, -900, 0, { [1429] = true }, "pin")
    stub.tick(0.3)
    local places, draws = ns.MiniDots.places, ns.MapLine.fullDraws
    assert_true(ns.MiniDots.head and ns.MiniDots.head.straight, "head at the goal, on the edge")
    assert_true(ns.MiniDots.lineCount >= 1)
    -- zig-zag well off the start-goal line
    for i, p in ipairs({ { -410, -395 }, { -420, -420 }, { -440, -400 }, { -460, -450 }, { -470, -430 } }) do
      stub.pos = { x = p[1], y = p[2], inst = 0 }
      stub.tick(0.11)
      assert_eq(ns.MiniDots.places, places, "minimap points not placed again (step " .. i .. ")")
      assert_eq(ns.MapLine.fullDraws, draws, "map line not redrawn in full (step " .. i .. ")")
      assert_near(ns.MapLine.headX, p[1], 0.5, "the map line starts at you")
    end
    ns.Core.ClearDest()
  end)

  it("line options: style, colour and width change the map line and the minimap line", function()
    ns.Follow.STRAIGHT = false
    stub.pos = { x = -400, y = -400, inst = 0 }
    ns.Core.SetStyle("width", 1) -- thin: on the small test map dashes come out shorter than the pieces
    ns.Core.SetDest(-900, -900, 0, { [1429] = true }, "pin")
    stub.tick(0.3)
    assert_true(ns.MiniDots.lineCount > 0, "minimap line drawn")
    local solidMap, solidMini = ns.MapLine.count, ns.MiniDots.lineCount
    ns.Core.SetStyle("style", "dashed")
    assert_true(ns.MapLine.count > solidMap, "dashes on the map: " .. solidMap .. " -> " .. ns.MapLine.count .. " " .. tostring(ns.MapLine.why))
    ns.Core.SetStyle("miniStyle", "dashed")
    assert_true(ns.MiniDots.lineCount < solidMini, "gaps on the minimap: " .. solidMini .. " -> " .. ns.MiniDots.lineCount .. " pts " .. ns.MiniDots.count)
    ns.Core.SetStyle("miniStyle", "dotted")
    assert_eq(ns.MiniDots.lineCount, 0)
    ns.Core.SetStyle("color", { 1, 0, 0 })
    assert_eq(GPSForeverDB.line.color[1], 1)
    SlashCmdList.GPSFOREVER("options")
    assert_true(ns.UI.options and ns.UI.options:IsShown(), "options window")
    ns.Core.SetStyle("style", "solid"); ns.Core.SetStyle("miniStyle", "solid")
    ns.Core.ApplyArrow() -- back to the saved setting
  end)

  it("/gps debug prints what the addon sees", function()
    stub.printed = {}
    SlashCmdList.GPSFOREVER("debug")
    local all = table.concat(stub.printed, "\n")
    assert_true(all:find("pin") ~= nil and all:find("route") ~= nil, all)
    assert_true(all:find("world map line: map") ~= nil, all)
  end)

  it("a map drawing error is shown in chat, not hidden", function()
    stub.printed = {}
    local real = ns.Pos.ToMap
    ns.Pos.ToMap = function() error("boom") end
    ns.Core.SetDest(-900, -900, 0, { [1429] = true }, "pin")
    ns.MapLine.Redraw()
    ns.Pos.ToMap = real
    assert_true(table.concat(stub.printed, "\n"):find("map line error") ~= nil, "error printed")
    assert_true((ns.MapLine.why or ""):find("boom") ~= nil, "reason kept for /gps debug")
  end)

  it("quests: the tracker's right-click menu gets GPS Forever; it leads to the nearest boar", function()
    ns.Core.ClearDest()
    stub.fire("ADDON_LOADED", "Questie")
    stub.pos = { x = -500, y = -500, inst = 0 }
    stub.map = 1429
    local menu = stub.questie.modules.TrackerMenu:GetMenuForQuest(stub.questie.quest)
    local entry
    for _, e in ipairs(menu) do if e.text and e.text:find("GPS Forever") then entry = e end end
    assert_true(entry ~= nil, "menu entry added")
    entry.func()
    assert_eq(GPSForeverDB.quest.mode, "quest")
    local d = ns.Core.dest
    assert_true(d and d.source == "quest", "quest destination set")
    assert_near(d.x, -600, 0.01) -- the nearer boar spawn (60,60)
    assert_eq(d.label, "Kill Mottled Boar (0/8)")
    assert_eq(ns.Core.route.legs[#ns.Core.route.legs].text, "Kill Mottled Boar (0/8)")
  end)

  it("quests: a goal's own menu gets 'go here' too", function()
    local menu = stub.questie.modules.TrackerMenu:GetMenuForQuest(stub.questie.quest)
    local goals
    for _, e in ipairs(menu) do if e.text == "Objectives" then goals = e.menuList end end
    local found
    for _, e in ipairs(goals[1].menuList) do if e.text:find("GPS Forever") then found = e end end
    assert_true(found ~= nil, "objective entry")
    found.func()
    assert_eq(GPSForeverDB.quest.mode, "objective")
  end)

  it("quests: monsters that count get a mark over their nameplate", function()
    stub.guids.nameplate1 = "Creature-0-1-2-3-113-0000AAAA"
    stub.guids.nameplate2 = "Creature-0-1-2-3-999-0000BBBB"
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
    assert_true(ns.QuestNav.IsMarked("nameplate1"), "boar marked")
    assert_true(not ns.QuestNav.IsMarked("nameplate2"), "other mob not marked")
    stub.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
    assert_true(not ns.QuestNav.IsMarked("nameplate1"), "mark gone with the nameplate")
  end)

  it("quests: reaching a spawn point puts you in its hunting area; leaving it leads on to the next one", function()
    ns.QuestNav.Set("quest", 7)
    stub.pos = { x = -600, y = -605, inst = 0 }
    stub.tick(0.3)
    assert_true(ns.QuestNav.Holding(), "in the hunting area")
    stub.pos = { x = -600, y = -760, inst = 0 }
    ns.QuestNav.Update(false)
    local d = ns.Core.dest
    assert_true(d and math.abs(d.x + 900) < 0.01, "on to the second spawn, got " .. tostring(d and d.x))
  end)

  it("quests: progress updates the arrow text", function()
    stub.questie.quest.Objectives[1].Collected = 3
    stub.questie.update(7, 1, 2)
    assert_eq(ns.Core.dest.label, "Kill Mottled Boar (3/8)")
  end)

  it("quests: a finished quest leads to the quest giver", function()
    stub.questie.quest.IsComplete = function() return 1 end
    stub.questie.update(7, 1, 2)
    assert_eq(ns.Core.dest.label, "Turn in Boar Hunt to Marshal")
    stub.questie.quest.IsComplete = function() return 0 end
  end)

  it("quests: your own pin wins; modes switch by slash command", function()
    pin(1429, 0.2, 0.2)
    assert_eq(ns.Core.dest.source, "game")
    ns.QuestNav.Update(true)
    assert_eq(ns.Core.dest.source, "game", "quest navigation waits while your pin is set")
    SlashCmdList.GPSFOREVER("clear")
    SlashCmdList.GPSFOREVER("quest closest")
    assert_eq(GPSForeverDB.quest.mode, "closest")
    assert_eq(ns.Core.dest.source, "quest")
    SlashCmdList.GPSFOREVER("quest off")
    assert_eq(GPSForeverDB.quest.mode, "off")
    assert_eq(ns.Core.dest, nil)
  end)

  it("window: the Lead me to dropdown picks the mode; Settings has the monster marks switch", function()
    SlashCmdList.GPSFOREVER("quest off")
    ns.UI.Toggle(); ns.UI.Toggle()
    local dd = ns.UI.dropdown
    dd:GetScript("OnClick")(dd, "LeftButton")
    assert_true(ns.UI.menu:IsShown(), "dropdown open")
    assert_true(ns.UI.Choose("Closest"), "Closest in the list")
    assert_eq(GPSForeverDB.quest.mode, "closest")
    assert_true(not ns.UI.menu:IsShown(), "closes after choosing")
    assert_true((dd.title:GetText() or ""):find("Closest") ~= nil, dd.title:GetText())
    ns.UI.OpenMenu()
    ns.UI.Choose("Tracked")
    assert_eq(GPSForeverDB.quest.mode, "tracked")
    ns.UI.ToggleOptions(true)
    local m = ns.UI.options.marks
    m:GetScript("OnClick")(m)
    assert_eq(GPSForeverDB.quest.marks, false)
    m:GetScript("OnClick")(m)
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("quests: arriving at a one-place goal holds there; it never jumps to another quest", function()
    stub.crateQuest = {
      Id = 8, name = "Supplies",
      Objectives = { { Type = "item", Description = "Crate of Supplies", Collected = 0, Needed = 1, Completed = false,
        spawnList = { [77] = { Id = 77, Name = "Supply Crate", TooltipKey = "o_77", Spawns = { [12] = { { 45, 45 } } } } } } },
      SpecialObjectives = {}, IsComplete = function() return 0 end,
    }
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    log[8] = { title = "Supplies" }
    stub.pos = { x = -440, y = -440, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    assert_eq(ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)")
    stub.pos = { x = -450, y = -452, inst = 0 } -- at the crate
    stub.tick(0.3)
    assert_eq(ns.Core.dest, nil, "no new destination while you are at the crate")
    assert_true(ns.QuestNav.Holding(), "holding at the crate")
    assert_true((ns.Arrow.text:GetText() or ""):find("Supply Crate") ~= nil, "arrow says what to do: " .. tostring(ns.Arrow.text:GetText()))
    ns.QuestNav.Update(false)
    assert_eq(ns.Core.dest, nil, "still waiting, not off to the boars")
    -- walk away: it leads back to the crate
    stub.pos = { x = -400, y = -400, inst = 0 }
    ns.QuestNav.Update(false)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)")
    -- loot it: the goal is done, on to the next quest
    stub.crateQuest.Objectives[1].Collected = 1
    stub.crateQuest.Objectives[1].Completed = true
    stub.questie.update(8, 1, 2)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)")
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("quests: in a monster's hunting area the arrow gives way to a target sign; it stays until you leave the area", function()
    stub.crateQuest.Objectives[1].Collected = 0
    stub.crateQuest.Objectives[1].Completed = false
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    stub.pos = { x = -530, y = -530, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest") -- boars at (60,60) are nearest
    assert_eq(ns.Core.dest.label, "Kill Mottled Boar (3/8)")
    log[8] = { title = "Supplies" } -- a crate quest appears nearer than the next boar spawn
    stub.pos = { x = -600, y = -604, inst = 0 }
    stub.tick(0.3) -- reached the first boar spawn
    stub.tick(2.1)
    assert_eq(ns.Core.dest, nil, "no new destination inside the hunting area")
    assert_true(ns.QuestNav.Holding(), "in the hunting area")
    assert_eq(ns.Arrow.text:GetText(), "Kill Mottled Boar (3/8)")
    assert_eq(ns.Arrow.sub:GetText(), "In the hunting area")
    assert_true(ns.Arrow.huntShown(), "the target sign instead of the arrow")
    -- walking around inside the area changes nothing
    stub.pos = { x = -640, y = -660, inst = 0 }
    ns.QuestNav.Update(false)
    assert_eq(ns.Core.dest, nil, "still in the area")
    -- out of the area (100 yd from every boar spawn): on to the next area, not back to this one
    stub.pos = { x = -600, y = -760, inst = 0 }
    ns.QuestNav.Update(false)
    assert_true(not ns.QuestNav.Holding(), "left the area")
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)")
    assert_near(ns.Core.dest.x, -900, 0.01)
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("marks: a clear down arrow over everything quests still need, also with navigation off", function()
    SlashCmdList.GPSFOREVER("quest off")
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    stub.crateQuest.Objectives[1].Collected = 0
    stub.crateQuest.Objectives[1].Completed = false
    log[8] = { title = "Supplies" }
    stub.questie.update(8, 1, 2)
    stub.tick(2.1)
    stub.guids.nameplate5 = "GameObject-0-1-2-3-77-0000CCCC" -- the crate's interact bar
    stub.guids.nameplate6 = "Creature-0-1-2-3-113-0000DDDD"  -- a boar
    stub.guids.nameplate7 = "GameObject-0-1-2-3-12345-0000EEEE" -- some other object
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate5")
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate6")
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate7")
    assert_true(ns.QuestNav.IsMarked("nameplate5"), "quest object marked")
    assert_true(ns.QuestNav.IsMarked("nameplate6"), "quest monster marked with navigation off")
    assert_true(not ns.QuestNav.IsMarked("nameplate7"), "other objects not marked")
    assert_eq(ns.QuestNav.MarkTexture("nameplate5"), "Interface\\AddOns\\GPSForever\\Mark")
    -- navigation on, led to the crate: its mark is the big one, the boar's the small one
    stub.pos = { x = -440, y = -440, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    assert_eq(ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)")
    assert_true(ns.QuestNav.MarkBig("nameplate5"), "the goal you are led to: big arrow")
    assert_true(not ns.QuestNav.MarkBig("nameplate6"), "other quests: small arrow")
    -- the switch in Options turns them all off
    GPSForeverDB.quest.marks = false
    ns.Core.Notify("style")
    assert_true(not ns.QuestNav.IsMarked("nameplate5") and not ns.QuestNav.IsMarked("nameplate6"), "marks off")
    GPSForeverDB.quest.marks = true
    for _, u in ipairs({ "nameplate5", "nameplate6", "nameplate7" }) do
      stub.fire("NAME_PLATE_UNIT_REMOVED", u); stub.guids[u] = nil; stub.plates[u] = nil
    end
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("goals window: shows what to kill / loot, no picking by hand in Closest, hides with navigation off", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    log[8] = { title = "Supplies" }
    stub.pos = { x = -590, y = -590, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    local W = ns.QuestWindow
    assert_true(W.frame and W.frame:IsShown(), "window shown while quest navigation is on")
    local texts = W.Texts()
    assert_eq(texts[1], "Boar Hunt", "the quest you are led to first")
    assert_eq(texts[2], "Kill Mottled Boar (3/8)")
    assert_true(W.IsCurrentRow(2), "the goal you are on is highlighted")
    local crateRow
    for i, t in ipairs(texts) do if t:find("Supply Crate") then crateRow = i end end
    assert_true(crateRow ~= nil, "other quests listed too: " .. table.concat(texts, " | "))
    local before = ns.Core.dest and ns.Core.dest.label
    W.ClickRow(crateRow)
    assert_eq(ns.Core.dest and ns.Core.dest.label, before, "Closest picks by itself: a click does nothing")
    assert_eq(W.Texts()[1], "Boar Hunt", "still the boars on top")
    assert_eq(GPSForeverDB.quest.mode, "closest", "the mode stays")
    -- the Options switch hides it
    ns.UI.ToggleOptions(true)
    ns.UI.options.goals:Click()
    assert_eq(GPSForeverDB.quest.window, false)
    assert_true(not W.frame:IsShown(), "hidden by the switch")
    ns.UI.options.goals:Click()
    assert_true(W.frame:IsShown(), "back")
    ns.UI.ToggleOptions(false)
    SlashCmdList.GPSFOREVER("quest off")
    assert_true(not W.frame:IsShown(), "hidden with navigation off")
    log[8] = nil
  end)

  it("hunting area: the map shows where the monster can be and the path it patrols", function()
    stub.pos = { x = -530, y = -530, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    assert_eq(ns.Core.dest.label, "Kill Mottled Boar (3/8)")
    local area = ns.QuestNav.Area()
    assert_eq(#area.spots, 2, "both boar spawn points")
    assert_eq(#area.patrols, 1, "one patrol path")
    assert_eq(#area.patrols[1], 3, "three points on it")
    ns.MapLine.Redraw()
    assert_eq(ns.MapLine.areaCount, 2, "a glow around each spawn point")
    assert_true(ns.MapLine.patrolCount > 0, "the patrol path is drawn")
    -- in the hunting area the glow stays on the map
    stub.pos = { x = -600, y = -604, inst = 0 }
    ns.QuestNav.Update(false)
    assert_true(ns.QuestNav.Holding(), "in the area")
    assert_eq(#ns.QuestNav.Area().spots, 2, "the area is still shown")
    -- not for a one-place goal, and gone with navigation off
    SlashCmdList.GPSFOREVER("quest off")
    ns.MapLine.Redraw()
    assert_eq(#ns.QuestNav.Area().spots, 0)
    assert_eq(ns.MapLine.areaCount, 0)
  end)

  it("marks: a hidden nameplate id falls back to the name; /gps debug says what the marks see", function()
    SlashCmdList.GPSFOREVER("quest closest")
    stub.guids.nameplate9 = nil
    stub.names = stub.names or {}
    stub.names.nameplate9 = "Mottled Boar"
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate9")
    assert_true(ns.QuestNav.IsMarked("nameplate9"), "marked by name")
    local said = {}
    local old = ns.Core.Print
    ns.Core.Print = function(m) said[#said + 1] = m end
    SlashCmdList.GPSFOREVER("debug")
    ns.Core.Print = old
    local found
    for _, m in ipairs(said) do if m:find("Marks:") then found = m end end
    assert_true(found ~= nil, "debug has a marks line")
    assert_true(found:find("wanted") ~= nil, found)
    stub.fire("NAME_PLATE_UNIT_REMOVED", "nameplate9")
    stub.names.nameplate9 = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("marks: the game's own quest flag marks a mob whose id and name are hidden (secret)", function()
    SlashCmdList.GPSFOREVER("quest closest")
    local hiddenGuid, hiddenName = "Creature-0-1-2-3-4242-SECRET", "Secret Name"
    stub.secrets[hiddenGuid], stub.secrets[hiddenName] = true, true
    stub.guids.nameplate11 = hiddenGuid
    stub.names = stub.names or {}
    stub.names.nameplate11 = hiddenName
    stub.related.nameplate11 = true
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate11")
    assert_true(ns.QuestNav.IsMarked("nameplate11"), "marked by the game's quest flag")
    stub.related.nameplate11 = nil
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate11")
    assert_true(not ns.QuestNav.IsMarked("nameplate11"), "not a quest mob: no mark, and no error")
    stub.fire("NAME_PLATE_UNIT_REMOVED", "nameplate11")
    stub.guids.nameplate11, stub.names.nameplate11 = nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("marks: a quest object you face gets its plate switched on and the arrow above the game's interact icon", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    stub.crateQuest.Objectives[1].Collected = 0
    stub.crateQuest.Objectives[1].Completed = false
    log[8] = { title = "Supplies" }
    SlashCmdList.GPSFOREVER("quest closest")
    stub.cvars.SoftTargetNameplateInteract = "0"
    stub.exists.softinteract, stub.objects.softinteract = true, true
    stub.guids.softinteract = "GameObject-0-1-2-3-77-0000FFFF"
    stub.tick(0.15)
    assert_eq(stub.cvars.SoftTargetNameplateInteract, "1", "object plate switched on for the quest object")
    -- the game now gives the object a plate, with its interact icon on it
    local plate = C_NamePlate.GetNamePlateForUnit("softinteract")
    local icon = stub.newObject("Frame")
    plate.UnitFrame = { SoftTargetFrame = icon }
    stub.tick(0.15)
    assert_true(ns.QuestNav.IsMarked("softinteract"), "arrow over the crate")
    local pt = ns.QuestNav.MarkFrame("softinteract"):GetPointArgs()
    assert_eq(pt[2], icon, "sits on the game's interact icon")
    -- looked away: arrow gone, setting back as it was
    stub.exists.softinteract, stub.objects.softinteract, stub.guids.softinteract = nil, nil, nil
    stub.tick(0.15)
    assert_true(not ns.QuestNav.IsMarked("softinteract"), "gone")
    assert_eq(stub.cvars.SoftTargetNameplateInteract, "0", "setting put back")
    -- with Sparkles running, its own switching is left alone
    stub.loaded.Sparkles_Forever = true
    stub.exists.softinteract, stub.objects.softinteract = true, true
    stub.guids.softinteract = "GameObject-0-1-2-3-77-0000FFFF"
    stub.tick(0.15)
    assert_eq(stub.cvars.SoftTargetNameplateInteract, "0", "Sparkles decides")
    stub.loaded.Sparkles_Forever = nil
    stub.exists.softinteract, stub.objects.softinteract, stub.guids.softinteract = nil, nil, nil
    stub.plates.softinteract = nil
    stub.tick(0.15)
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("marks: the crate's plate is found among the nameplates when the game won't hand it out directly", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    log[8] = { title = "Supplies" }
    SlashCmdList.GPSFOREVER("quest closest")
    stub.noPlate = { softinteract = true }
    local plate = C_NamePlate.GetNamePlateForUnit("nameplate12")
    stub.objects.nameplate12 = true
    stub.same = { nameplate12 = "softinteract" }
    stub.exists.softinteract, stub.objects.softinteract = true, true
    stub.guids.softinteract = "GameObject-0-1-2-3-77-0000FFFF"
    stub.tick(0.15)
    assert_true(ns.QuestNav.PlateMarked(plate), "arrow on the crate's plate")
    assert_true(#(GPSForeverDB.markLog or {}) > 0, "what the marks decided is kept for /reload")
    stub.exists.softinteract, stub.objects.softinteract, stub.guids.softinteract = nil, nil, nil
    stub.tick(0.15)
    stub.noPlate, stub.same = nil, nil
    stub.objects.nameplate12, stub.plates.nameplate12 = nil, nil
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("marks: at a crate goal, the crate in front of you is marked even when the game hides who it is", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    stub.crateQuest.Objectives[1].Collected = 0
    stub.crateQuest.Objectives[1].Completed = false
    log[8] = { title = "Supplies" }
    stub.pos = { x = -440, y = -440, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    assert_eq(ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)")
    stub.pos = { x = -450, y = -452, inst = 0 } -- at the crate
    stub.tick(0.3)
    assert_true(ns.QuestNav.Holding(), "holding at the crate")
    local hidden = "GameObject-HIDDEN"
    stub.secrets[hidden] = true
    stub.exists.softinteract, stub.objects.softinteract = true, true
    stub.guids.softinteract = hidden
    stub.tick(0.15)
    assert_true(ns.QuestNav.IsMarked("softinteract"), "the crate you came for")
    stub.exists.softinteract, stub.objects.softinteract, stub.guids.softinteract = nil, nil, nil
    stub.tick(0.15)
    stub.plates.softinteract = nil
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("marks stay on through the regular refresh when plates have no namePlateUnitToken (Forever)", function()
    SlashCmdList.GPSFOREVER("quest closest")
    stub.noTokenField = true
    stub.guids.nameplate20 = "Creature-0-1-2-3-113-0000ABCD" -- a boar
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate20")
    assert_true(ns.QuestNav.IsMarked("nameplate20"), "marked when the plate comes")
    local frame = ns.QuestNav.MarkFrame("nameplate20")
    ns.QuestNav.Update(true) -- the regular refresh (quest updates, every 2 s)
    stub.tick(2.1)
    assert_true(ns.QuestNav.IsMarked("nameplate20"), "still marked after the refresh")
    assert_eq(ns.QuestNav.MarkFrame("nameplate20"), frame, "the same arrow, not taken down and put up again")
    stub.fire("NAME_PLATE_UNIT_REMOVED", "nameplate20")
    assert_true(not ns.QuestNav.IsMarked("nameplate20"), "gone with its plate")
    stub.guids.nameplate20, stub.plates.nameplate20, stub.noTokenField = nil, nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("the arrow bobs on a smooth wave: never jumps between two frames (the game's bounce animation twitched)", function()
    SlashCmdList.GPSFOREVER("quest closest")
    stub.guids.nameplate21 = "Creature-0-1-2-3-113-0000BEEF"
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate21")
    local m = ns.QuestNav.MarkFrame("nameplate21")
    assert_true(m ~= nil, "marked")
    local last, low, high, maxStep = nil, math.huge, -math.huge, 0
    for _ = 1, 200 do
      stub.tick(1 / 60)
      local pt = m.tex:GetPointArgs()
      local y = pt and pt[5] or 0
      if last then maxStep = math.max(maxStep, math.abs(y - last)) end
      last = y
      low, high = math.min(low, y), math.max(high, y)
    end
    assert_true(high - low >= 8, "it does bob: " .. low .. ".." .. high)
    assert_true(maxStep <= 1.5, "no jump from one frame to the next, biggest step " .. maxStep)
    stub.fire("NAME_PLATE_UNIT_REMOVED", "nameplate21")
    stub.guids.nameplate21, stub.plates.nameplate21 = nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("marks: a plate frame the game hands to the crate again gets the arrow, even if an old arrow claimed it", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    log[8] = { title = "Supplies" }
    SlashCmdList.GPSFOREVER("quest closest")
    stub.guids.nameplate30 = "Creature-0-1-2-3-113-0000AAAA" -- a boar on frame P
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate30")
    assert_true(ns.QuestNav.IsMarked("nameplate30"))
    -- the game moves frame P to the crate under another name, without telling us the boar's plate went away
    local P = C_NamePlate.GetNamePlateForUnit("nameplate30")
    stub.plates.nameplate31 = P
    stub.noPlate = { nameplate30 = true }
    stub.guids.nameplate30 = nil
    stub.guids.nameplate31 = "GameObject-0-1-2-3-77-0000CCCC"
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate31")
    assert_true(ns.QuestNav.IsMarked("nameplate31"), "the crate has the arrow")
    assert_true(not ns.QuestNav.IsMarked("nameplate30"), "the old arrow is gone")
    assert_true(ns.QuestNav.MarkFrame("nameplate31"):IsShown(), "and it is shown")
    stub.fire("NAME_PLATE_UNIT_REMOVED", "nameplate31")
    stub.noPlate, stub.guids.nameplate31, stub.plates.nameplate30, stub.plates.nameplate31 = nil, nil, nil, nil
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("marks: a plate that was not a quest target yet (quests still loading) gets its arrow within half a second", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    SlashCmdList.GPSFOREVER("quest off")
    log[8] = nil
    stub.questie.update(7, 1, 2) -- the wanted list now has no crate
    stub.guids.nameplate32 = "GameObject-0-1-2-3-77-0000DDDD" -- the crate, before its quest is known
    stub.fire("NAME_PLATE_UNIT_ADDED", "nameplate32")
    assert_true(not ns.QuestNav.IsMarked("nameplate32"), "not a quest target yet")
    log[8] = { title = "Supplies" } -- the quest log is read
    stub.questie.update(8, 1, 2)
    stub.tick(0.6)
    assert_true(ns.QuestNav.IsMarked("nameplate32"), "picked up by the regular look")
    stub.fire("NAME_PLATE_UNIT_REMOVED", "nameplate32")
    stub.guids.nameplate32, stub.plates.nameplate32 = nil, nil
    log[8] = nil
  end)

  it("quests with an item to use: a button by the arrow uses it; not changed in combat; the goals window says Use X", function()
    stub.itemSpells = { [900] = "Burn" }
    stub.itemNames = { [900] = "Torch" }
    stub.items[900] = 1
    stub.questie.quest.sourceItemId = 900 -- the boar quest hands you a torch to use
    stub.pos = { x = -530, y = -530, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    local b = ns.Arrow.useButton
    assert_true(b and b:IsShown(), "item button by the arrow")
    assert_eq(b:GetAttribute("type"), "item")
    assert_eq(b:GetAttribute("item"), "item:900")
    local found
    for _, t in ipairs(ns.QuestWindow.Texts()) do if t == "Use Torch" then found = true end end
    assert_true(found, "goals window: Use Torch")
    -- in combat the button is left alone (the game forbids changing it); changes wait for the end of combat
    stub.combat = true
    stub.items[900] = 0 -- used up
    stub.questie.update(7, 1, 2)
    stub.tick(0.3)
    assert_true(b:IsShown(), "unchanged during combat")
    stub.combat = false
    stub.fire("PLAYER_REGEN_ENABLED")
    assert_true(not b:IsShown(), "gone after combat: no torch left")
    stub.questie.quest.sourceItemId = nil
    stub.itemSpells, stub.itemNames, stub.items[900] = nil, nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("goals window: the quest item sits at the right end of its line and is clickable; the window holds still in combat", function()
    stub.itemSpells = { [900] = "Burn" }
    stub.itemNames = { [900] = "Torch" }
    stub.items[900] = 2
    stub.questie.quest.sourceItemId = 900
    stub.pos = { x = -530, y = -530, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    local W = ns.QuestWindow
    local row
    for i, t in ipairs(W.Texts()) do if t == "Use Torch" then row = i end end
    assert_true(row ~= nil, "the use line")
    local b = W.UseButton(row)
    assert_true(b and b:IsShown(), "a clickable item on that line")
    assert_eq(b:GetAttribute("type"), "item")
    assert_eq(b:GetAttribute("item"), "item:900")
    local pt = b:GetPointArgs()
    assert_eq(pt[1], "RIGHT", "at the right end"); assert_eq(pt[3], "RIGHT")
    -- in combat the window keeps its layout (no changes to the secure buttons)
    stub.combat = true
    local before = table.concat(W.Texts(), "|")
    stub.questie.quest.Objectives[1].Collected = 4
    stub.questie.update(7, 1, 2)
    assert_eq(table.concat(W.Texts(), "|"), before, "unchanged during combat")
    stub.combat = false
    stub.fire("PLAYER_REGEN_ENABLED")
    local after = table.concat(W.Texts(), "|")
    assert_true(after:find("4/8") ~= nil, "updated after combat: " .. after)
    stub.questie.quest.Objectives[1].Collected = 3
    stub.questie.quest.sourceItemId = nil
    stub.itemSpells, stub.itemNames, stub.items[900] = nil, nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("tracked mode: quests under their zone with ticks; a tick tracks, the zone tick tracks the whole zone", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    stub.crateQuest.Objectives[1].Collected = 0
    stub.crateQuest.Objectives[1].Completed = false
    log[8] = { title = "Supplies" }
    stub.questLog = { { isHeader = true, title = "Elwynn Forest" }, { questID = 7 }, { isHeader = true, title = "Westfall" }, { questID = 8 } }
    stub.tracked[7], stub.tracked[8] = false, false
    stub.pos = { x = -530, y = -530, inst = 0 }
    SlashCmdList.GPSFOREVER("quest tracked")
    assert_eq(GPSForeverDB.quest.mode, "tracked")
    assert_eq(ns.Core.dest, nil, "nothing tracked yet")
    local W = ns.QuestWindow
    local texts = table.concat(W.Texts(), " | ")
    local function find(t) for i, x in ipairs(W.Texts()) do if x == t then return i end end end
    local elwynn, westfall, supplies = find("Elwynn Forest"), find("Westfall"), find("Supplies")
    assert_true(elwynn and westfall and supplies, "zones and quests listed: " .. texts)
    assert_true(westfall < supplies, "the quest under its zone: " .. texts)
    -- tick one quest: the game's own tracking (Questie follows it)
    local box = W.CheckBox(supplies)
    assert_true(box and box:IsShown() and not box:GetChecked(), "an empty tick on the quest")
    box:Click()
    assert_eq(stub.tracked[8], true, "tracked")
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)", "leads to the tracked quest")
    -- the zone tick: all of Westfall off again
    westfall = find("Westfall")
    local zbox = W.CheckBox(westfall)
    assert_true(zbox and zbox:IsShown() and zbox.gpsOn, "Westfall's tick: all its quests tracked")
    zbox:Click()
    assert_eq(stub.tracked[8], false, "the zone tick untracked its quest")
    -- and Elwynn on
    zbox = W.CheckBox(find("Elwynn Forest"))
    zbox:Click()
    assert_eq(stub.tracked[7], true, "the zone tick tracked its quest")
    -- Pick is gone from the dropdown; an old saved "pick" becomes Tracked
    W.OpenMenu()
    for _, l in ipairs(W.MenuLabels()) do assert_true(not l:find("Pick", 1, true), "no Pick: " .. l) end
    W.menu:Hide()
    log[8] = nil
    stub.questLog, stub.tracked[7], stub.tracked[8] = nil, nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("friend mode: follow a group member's quests (shared by their Questie), not ours", function()
    local comms = stub.questie.modules.QuestieComms
    SlashCmdList.GPSFOREVER("quest friend")
    assert_eq(ns.Core.dest, nil, "nobody shares quests: nothing to follow")
    comms.remoteQuestLogs[8] = { Anna = { { index = 1, id = 77, type = "o", fulfilled = 0, required = 1, finished = false } } }
    stub.pos = { x = -400, y = -400, inst = 0 }
    SlashCmdList.GPSFOREVER("quest friend")
    assert_eq(GPSForeverDB.quest.friend, "Anna")
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate (0/1)", "Anna's crate, although the crate quest is not ours")
    local W = ns.QuestWindow
    assert_true(W.Header():find("Anna") ~= nil, "the window says whom you follow: " .. W.Header())
    assert_eq(W.Texts()[1], "Supplies")
    -- Anna finishes it: on to her quest giver? (no finisher known here) -> nothing left
    comms.remoteQuestLogs[8] = nil
    stub.questie.update(8, 1, 2)
    assert_eq(ns.Core.dest, nil, "Anna has nothing left")
    SlashCmdList.GPSFOREVER("quest off")
    GPSForeverDB.quest.friend = nil
  end)

  it("clicking the goals window header opens and closes the mode dropdown", function()
    SlashCmdList.GPSFOREVER("quest closest")
    local W = ns.QuestWindow
    W.ClickHeader()
    assert_true(W.menu and W.menu:IsShown(), "dropdown open")
    W.ClickHeader()
    assert_true(not W.menu:IsShown(), "closed again")
    assert_eq(GPSForeverDB.quest.mode, "closest", "the mode stays until you pick one")
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("sync: your GPS tells the party which quest goal it leads you to", function()
    stub.group = 1
    stub.names = stub.names or {}
    stub.names.party1 = "Anna"
    stub.sent = {}
    stub.pos = { x = -530, y = -530, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    local said
    for _, m in ipairs(stub.sent) do if m.msg:sub(1, 2) == "T\t" then said = m end end
    assert_true(said ~= nil, "a goal message was sent")
    assert_eq(said.prefix, "GPSForever"); assert_eq(said.channel, "PARTY")
    assert_true(said.msg:find("\t7\t1\t") ~= nil, "quest 7, goal 1: " .. said.msg)
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("sync: following a friend whose GPS runs, you go to the goal they are on right now", function()
    local comms = stub.questie.modules.QuestieComms
    comms.remoteQuestLogs[7] = { Anna = { { index = 1, id = 113, type = "m", fulfilled = 2, required = 8, finished = false } } }
    comms.remoteQuestLogs[8] = { Anna = { { index = 1, id = 77, type = "o", fulfilled = 0, required = 1, finished = false } } }
    stub.pos = { x = -530, y = -530, inst = 0 } -- the boars are nearest
    ns.QuestNav.SetFriend("Anna")
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (2/8)", "her nearest goal while her GPS is quiet")
    -- Anna's GPS leads her to the crate: we follow
    stub.fire("CHAT_MSG_ADDON", "GPSForever", "T\t8\t1\t-450\t-450\t0\t1429\tClick Supply Crate (0/1)", "PARTY", "Anna-Realm")
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate (0/1)", "the goal Anna is on")
    -- her goal is not in her shared quest log (Questie can't place it): straight to the point her GPS shows
    stub.fire("CHAT_MSG_ADDON", "GPSForever", "T\t999\t2\t-700\t-300\t0\t1429\tTalk to the Hermit", "PARTY", "Anna-Realm")
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Talk to the Hermit")
    assert_near(ns.Core.dest.x, -700, 0.01)
    -- her GPS stops: back to her nearest goal
    stub.fire("CHAT_MSG_ADDON", "GPSForever", "T", "PARTY", "Anna-Realm")
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (2/8)")
    comms.remoteQuestLogs[7], comms.remoteQuestLogs[8] = nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("sync: following a friend whose GPS runs, you go to the exact spot their arrow points at", function()
    local comms = stub.questie.modules.QuestieComms
    comms.remoteQuestLogs[7] = { Anna = { { index = 1, id = 113, type = "m", fulfilled = 2, required = 8, finished = false } } }
    stub.pos = { x = -300, y = -300, inst = 0 }
    ns.QuestNav.SetFriend("Anna")
    -- her GPS leads her to a boar spot that is not the one nearest to you
    stub.fire("CHAT_MSG_ADDON", "GPSForever", "T\t7\t1\t-650\t-640\t0\t1429\tKill Mottled Boar (2/8)", "PARTY", "Anna-Realm")
    assert_true(ns.Core.dest ~= nil, "led somewhere")
    assert_near(ns.Core.dest.x, -650, 0.01); assert_near(ns.Core.dest.y, -640, 0.01)
    assert_true(ns.Core.dest.label:find("Mottled Boar", 1, true) ~= nil, ns.Core.dest.label)
    -- she moves on to another spot: so do you
    stub.fire("CHAT_MSG_ADDON", "GPSForever", "T\t7\t1\t-880\t-910\t0\t1429\tKill Mottled Boar (2/8)", "PARTY", "Anna-Realm")
    assert_near(ns.Core.dest.x, -880, 0.01); assert_near(ns.Core.dest.y, -910, 0.01)
    stub.fire("CHAT_MSG_ADDON", "GPSForever", "T", "PARTY", "Anna-Realm")
    comms.remoteQuestLogs[7] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("the goals window header is a dropdown: modes and each party member to follow", function()
    stub.fire("CHAT_MSG_ADDON", "GPSForever", "T", "PARTY", "Anna-Realm") -- Anna runs GPS Forever
    SlashCmdList.GPSFOREVER("quest closest")
    local W = ns.QuestWindow
    W.OpenMenu()
    local labels = W.MenuLabels()
    local joined = table.concat(labels, " | ")
    for _, want in ipairs({ "Off", "Closest", "Tracked", "Friend: Anna" }) do
      local found
      for _, l in ipairs(labels) do if l:find(want, 1, true) then found = true end end
      assert_true(found, want .. " in the dropdown: " .. joined)
    end
    W.Choose("Tracked")
    assert_eq(GPSForeverDB.quest.mode, "tracked")
    W.OpenMenu()
    W.Choose("Friend: Anna")
    assert_eq(GPSForeverDB.quest.mode, "friend"); assert_eq(GPSForeverDB.quest.friend, "Anna")
    SlashCmdList.GPSFOREVER("quest off")
    stub.group = 0
  end)

  it("pins: 'remove when I arrive' can be switched off", function()
    SlashCmdList.GPSFOREVER("quest off")
    GPSForeverDB.pin.arrive = false
    stub.pos = { x = -480, y = -480, inst = 0 }
    pin(1429, 0.5, 0.5)
    stub.pos = { x = -500, y = -501, inst = 0 }
    stub.tick(0.3)
    assert_true(stub.waypoint ~= nil, "the pin stays")
    GPSForeverDB.pin.arrive = true
    ns.Core.ClearDest()
  end)

  it("pins: removed on login after being logged off longer than the setting; a /reload keeps it", function()
    GPSForeverDB.pin.offline = 30
    stub.pos = { x = -400, y = -400, inst = 0 }
    pin(1429, 0.5, 0.5)
    stub.tick(31) -- the pin's last-seen time is kept while it is up
    stub.fire("PLAYER_LOGOUT")
    stub.wall = stub.wall + 5 -- a /reload: back at once
    stub.fire("PLAYER_ENTERING_WORLD", false, true)
    assert_true(stub.waypoint ~= nil, "kept after a reload")
    stub.fire("PLAYER_LOGOUT")
    stub.wall = stub.wall + 45 * 60 -- logged off 45 min
    stub.fire("PLAYER_ENTERING_WORLD", true, false)
    assert_eq(stub.waypoint, nil, "removed: off longer than 30 min")
    assert_eq(ns.Core.dest, nil)
  end)

  it("pins: removed after the set time without moving; moving keeps it", function()
    GPSForeverDB.pin.idle = 60
    stub.pos = { x = -400, y = -400, inst = 0 }
    pin(1429, 0.5, 0.5)
    stub.tick(50 * 60)
    stub.pos = { x = -420, y = -420, inst = 0 } -- moved: the clock starts again
    stub.tick(0.3)
    stub.tick(50 * 60)
    assert_true(stub.waypoint ~= nil, "still there: you moved 50 min ago")
    stub.tick(11 * 60)
    stub.tick(0.3)
    assert_eq(stub.waypoint, nil, "removed after 1 h without moving")
    -- never: stays
    GPSForeverDB.pin.idle = 0
    pin(1429, 0.5, 0.5)
    stub.tick(5 * 3600)
    assert_true(stub.waypoint ~= nil, "Never keeps it")
    GPSForeverDB.pin.idle = 60
    ns.Core.ClearDest()
  end)

  it("pins: the three settings are in the Options window", function()
    ns.UI.ToggleOptions(true)
    local o = ns.UI.options
    assert_true(o.pinArrive and o.pinOffline and o.pinIdle, "three setting buttons")
    o.pinOffline:Click()
    assert_eq(GPSForeverDB.pin.offline, 60, "30 min -> 1 h")
    assert_true(o.pinOffline:GetText():find("1 h") ~= nil, o.pinOffline:GetText())
    o.pinArrive:Click()
    assert_eq(GPSForeverDB.pin.arrive, false)
    o.pinArrive:Click()
    GPSForeverDB.pin.offline = 30
    ns.UI.ToggleOptions(false)
  end)

  it("new window: the goal card, route steps and empty state", function()
    SlashCmdList.GPSFOREVER("quest off")
    ns.Core.ClearDest()
    if not ns.UI.Window() or not ns.UI.Window():IsShown() then ns.UI.Toggle() end
    local win = ns.UI.Window()
    assert_eq(win.card.title:GetText(), "Middle-click the world map to set a pin", "empty state")
    stub.pos = { x = -400, y = -400, inst = 0 }
    ns.Core.SetDest(-900, -900, 0, { [1429] = true }, "pin")
    ns.UI.Refresh()
    assert_eq(win.card.tag:GetText(), "YOUR PIN")
    assert_true(ns.UI.rowsShown >= 1, "route steps")
    assert_true((win.card.m1:GetText() or ""):find("yd") ~= nil, "distance: " .. tostring(win.card.m1:GetText()))
    -- small: only where you are going
    win.min:GetScript("OnClick")(win.min)
    assert_eq(ns.UI.rowsShown, 0, "no steps when small")
    win.min:GetScript("OnClick")(win.min)
    assert_true(ns.UI.rowsShown >= 1)
    -- quest goal: the count goes into Progress
    ns.Core.ClearDest()
    stub.pos = { x = -530, y = -530, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    ns.UI.Refresh()
    assert_eq(win.card.title:GetText(), "Kill Mottled Boar")
    assert_eq(win.card.m3:GetText(), "3 / 8")
    assert_eq(win.card.tag:GetText(), "NEXT GOAL")
    SlashCmdList.GPSFOREVER("quest off")
    ns.Core.ClearDest()
    it("middle-click the map: sets a pin; middle-click on the pin removes it", function()
    ns.Core.ClearDest()
    stub.pos = { x = -100, y = -100, inst = 0 }
    stub.worldMapID = 1429
    local sc = WorldMapFrame.ScrollContainer
    sc.GetNormalizedCursorPosition = function() return stub.cursor[1], stub.cursor[2] end
    local up = sc:GetScript("OnMouseUp")
    assert_true(up ~= nil, "map listens for mouse clicks")
    -- a left click does nothing
    stub.cursor = { 0.5, 0.5 }
    up(sc, "LeftButton")
    assert_eq(stub.waypoint, nil)
    -- middle click: GPS Forever's own pin (not the game's map pin) and our destination
    up(sc, "MiddleButton")
    assert_true(GPSForeverDB.mine ~= nil, "your pin set")
    assert_eq(stub.waypoint, nil, "not the game's map pin")
    assert_true(ns.Core.dest ~= nil, "destination set")
    assert_near(ns.Core.dest.x, -500, 0.01)
    -- middle click somewhere else moves the pin
    stub.cursor = { 0.2, 0.3 }
    up(sc, "MiddleButton")
    assert_near(ns.Core.dest.x, -200, 0.01)
    -- middle click on the pin (canvas 100 px wide: 0.05 away = 5 px) removes it
    stub.cursor = { 0.24, 0.32 }
    up(sc, "MiddleButton")
    assert_eq(GPSForeverDB.mine, nil)
    assert_eq(ns.Core.dest, nil)
  end)

  it("middle-click on the game's pin button itself removes it", function()
    local handler = ns.MapLine.pinHandler
    assert_true(handler ~= nil, "pin mouse handler")
    ns.Core.PinAt(1429, 0.5, 0.5)
    assert_true(ns.Core.dest ~= nil)
    local pin = { pinTemplate = "WaypointLocationPinTemplate" }
    assert_eq(handler(pin, 1, "LeftButton"), false)
    assert_true(handler(pin, 1, "MiddleButton"), "middle click used")
    assert_eq(stub.waypoint, nil)
    assert_eq(ns.Core.dest, nil)
  end)

  it("the hints say middle-click", function()
    local win = ns.UI.Window()
    ns.UI.Refresh()
    assert_true(win.card.title:GetText():find("Middle%-click") ~= nil, win.card.title:GetText())
  end)

  it("a pin the game files under the next zone still counts for the zone it stands in", function()
    ns.Core.ClearDest()
    stub.under = 1429                      -- the zone under the point on the continent map
    ns.Core.PinAt(1436, 0.45, 0.95)        -- the game keeps it on Westfall's map (border overlap)
    local d = ns.Core.dest
    assert_true(d ~= nil, "destination set")
    assert_true(d.zones[1429], "Elwynn: the zone it stands in")
    assert_true(d.zones[1436], "Westfall: the map it was put on")
    stub.under = nil
    ns.Core.ClearDest()
  end)

  it("the open map leaves every key alone: no pin key, no button on the map (9 Dec: W didn't walk)", function()
    GPSForeverDB.pinKey = "W"                       -- an old saved pin key does nothing
    WorldMapFrame:Show()
    local _on = WorldMapFrame:GetScript("OnShow"); if _on then _on(WorldMapFrame) end
    local any = false
    for _ in pairs(stub.overrides or {}) do any = true end
    assert_true(not any, "no key taken over while the map is open")
    assert_eq(ns.MapLine.keyButton, nil, "no pin key button on the map")
    local _off = WorldMapFrame:GetScript("OnHide"); if _off then _off(WorldMapFrame) end
    WorldMapFrame:Hide()
  end)

  -- 10 Dec "can we set key manualy, then hover over map and click that key": the key is taken ONLY while the mouse
  -- is over the map, so with the map open (mouse elsewhere) and the map closed it keeps its own job
  it("map key: set in Settings; it pins only while the mouse is over the map, never in combat", function()
    ns.Core.ClearDest()
    local M, sc = ns.MapLine, WorldMapFrame.ScrollContainer
    stub.pos = { x = -100, y = -100, inst = 0 }
    stub.worldMapID = 1429
    sc.GetNormalizedCursorPosition = function() return 0.4, 0.6 end
    ns.UI.ToggleOptions(true)
    local b = ns.UI.options.mapKey
    assert_true(b ~= nil, "a map key row in Settings")
    assert_true(not b:IsKeyboardEnabled(), "not waiting: the row does not take the keyboard")
    assert_eq(b:GetScript("OnKeyDown"), nil)
    b:Click("LeftButton")
    assert_true(b:IsKeyboardEnabled(), "waiting for a key")
    b:GetScript("OnKeyDown")(b, "LSHIFT")            -- a modifier alone doesn't count
    b:GetScript("OnKeyDown")(b, "F")
    assert_eq(GPSForeverDB.mapKey, "F")
    assert_true(not b:IsKeyboardEnabled(), "keyboard given back")
    assert_eq(b:GetScript("OnKeyDown"), nil, "key script gone")
    assert_true(b:GetText():find("F", 1, true) ~= nil, b:GetText())
    -- Esc while waiting: cancel, the key stays
    b:Click("LeftButton"); b:GetScript("OnKeyDown")(b, "ESCAPE")
    assert_eq(GPSForeverDB.mapKey, "F"); assert_true(not b:IsKeyboardEnabled())
    ns.UI.ToggleOptions(false)

    WorldMapFrame:Show()
    sc.IsMouseOver = function() return false end
    M.UpdateKey()
    assert_eq(stub.overrides.F, nil, "map open, mouse not on it: F keeps its job")
    sc.IsMouseOver = function() return true end
    M.UpdateKey()
    assert_eq(stub.overrides.F, "GPSForeverMapKey", "mouse over the map: F pins")
    _G.GPSForeverMapKey:Click()
    assert_true(ns.Core.dest ~= nil, "pin at the mouse")
    assert_near(ns.Core.dest.x, -400, 0.01)
    _G.GPSForeverMapKey:Click()                       -- on the pin again: removed
    assert_eq(ns.Core.dest, nil)
    sc.IsMouseOver = function() return false end
    M.UpdateKey()
    assert_eq(stub.overrides.F, nil, "mouse off the map: F is yours again")
    -- combat: never taken; going into combat with the mouse on the map lets it go first
    sc.IsMouseOver = function() return true end
    M.UpdateKey(); assert_eq(stub.overrides.F, "GPSForeverMapKey")
    M.OnCombat()
    assert_eq(stub.overrides.F, nil, "let go as combat starts")
    stub.combat = true
    M.UpdateKey(); assert_eq(stub.overrides.F, nil, "not taken in combat")
    stub.combat = nil
    M.UpdateKey(); assert_eq(stub.overrides.F, "GPSForeverMapKey")
    -- the map closes: let go
    WorldMapFrame:Hide()
    M.UpdateKey()
    assert_eq(stub.overrides.F, nil, "map closed: F is yours")
    -- right-click the row: no map key
    ns.UI.ToggleOptions(true)
    b:Click("RightButton")
    assert_eq(GPSForeverDB.mapKey, nil)
    ns.UI.ToggleOptions(false)
    WorldMapFrame:Show(); M.UpdateKey()
    local any = false
    for _ in pairs(stub.overrides) do any = true end
    assert_true(not any, "no key, nothing taken")
    WorldMapFrame:Hide(); M.UpdateKey()
    sc.IsMouseOver = nil
  end)

  it("map key: /gps mapkey F sets it, /gps mapkey off removes it", function()
    SlashCmdList.GPSFOREVER("mapkey f")
    assert_eq(GPSForeverDB.mapKey, "F")
    SlashCmdList.GPSFOREVER("mapkey off")
    assert_eq(GPSForeverDB.mapKey, nil)
  end)

  it("dead: a ghost is led to the corpse (no flights or hearth); alive again, your pin comes back", function()
    ns.Core.ClearDest()
    stub.map = 1429
    stub.pos = { x = -100, y = -100, inst = 0 }
    ns.Core.PinAt(1429, 0.8, 0.8)                       -- your pin
    local pin = ns.Core.dest
    assert_true(pin ~= nil and pin.source ~= "corpse")
    -- die, release: a ghost at the graveyard
    stub.dead = true
    stub.tick(0.3)
    assert_eq(ns.Core.dest, pin, "still alive in spirit: nothing changes before you release")
    stub.dead, stub.ghost = false, true
    stub.corpse = { map = 1429, x = 0.3, y = 0.3 }
    stub.pos = { x = -600, y = -600, inst = 0 }
    stub.tick(0.3)
    local d = ns.Core.dest
    assert_true(d and d.source == "corpse", "leads to the corpse")
    assert_near(d.x, -300, 0.01)
    assert_eq(d.label, "Go to your corpse")
    for _, l in ipairs(ns.Core.route.legs) do
      assert_true(l.mode == "walk" or l.mode == "boat" or l.mode == "zeppelin", "a ghost walks: " .. l.mode)
    end
    assert_true(GPSForeverDB.mine ~= nil, "your pin stays on the map")
    -- at the corpse: it stays the goal until you are alive
    stub.pos = { x = -300, y = -301, inst = 0 }
    stub.tick(0.3)
    assert_eq(ns.Core.dest and ns.Core.dest.source, "corpse", "kept while you are still a ghost")
    -- resurrected: back to your pin
    stub.ghost = false
    stub.corpse = nil
    stub.tick(0.3)
    d = ns.Core.dest
    assert_true(d ~= nil and d.source ~= "corpse", "your pin is back")
    assert_near(d.x, pin.x, 0.01)
    assert_true(ns.Core.route ~= nil, "and a route to it")
    ns.Core.ClearDest()
  end)

  it("dead with no pin: led to the corpse, then nothing", function()
    ns.Core.ClearDest()
    stub.ghost = true
    stub.corpse = { map = 1429, x = 0.3, y = 0.3 }
    stub.pos = { x = -600, y = -600, inst = 0 }
    stub.tick(0.3)
    assert_eq(ns.Core.dest and ns.Core.dest.source, "corpse")
    stub.ghost, stub.corpse = false, nil
    stub.tick(0.3)
    assert_eq(ns.Core.dest, nil, "nothing to go back to")
  end)

  it("own pin: drawn on the world map and the minimap; the game's map pin is a separate thing", function()
    ns.Core.ClearDest()
    stub.map = 1429
    stub.pos = { x = -100, y = -100, inst = 0 }
    WorldMapFrame:Show()
    ns.Core.PinAt(1429, 0.6, 0.4)
    local m = GPSForeverDB.mine
    assert_true(m ~= nil and ns.Core.dest.source == "pin", "your pin leads")
    assert_true(ns.MapLine.minePin and ns.MapLine.minePin:IsShown(), "drawn on the world map")
    assert_true(ns.MapLine.minePin:GetTexture():find("Pin", 1, true) ~= nil, "with GPS Forever's own picture")
    assert_true(ns.MiniDots.minePin and ns.MiniDots.minePin.__world, "on the minimap")
    assert_near(ns.MiniDots.minePin.__world.x, -600, 0.01)
    -- the game's map pin cleared somewhere else: your pin stays
    stub.waypoint = nil
    stub.fire("USER_WAYPOINT_UPDATED")
    assert_eq(ns.Core.dest and ns.Core.dest.source, "pin", "your pin is not the game's pin")
    -- /reload: it comes back
    ns.Core.dest = nil
    stub.fire("PLAYER_ENTERING_WORLD", false, true)
    assert_eq(ns.Core.dest and ns.Core.dest.source, "pin", "back after a reload")
    -- a Ctrl-click (the game's pin) replaces it: one pin at a time
    pin(1429, 0.3, 0.3)
    assert_eq(GPSForeverDB.mine, nil, "your pin gave way")
    assert_eq(ns.Core.dest.source, "game")
    assert_true(not ns.MapLine.minePin:IsShown(), "and is gone from the map")
    -- and setting yours takes the game's pin away
    ns.Core.PinAt(1429, 0.6, 0.4)
    assert_eq(stub.waypoint, nil, "the game's pin gave way")
    assert_eq(ns.Core.dest.source, "pin")
    ns.Core.ClearDest()
    assert_eq(GPSForeverDB.mine, nil)
    WorldMapFrame:Hide()
  end)

  it("own pin: removed after being logged off longer than the setting, and when you arrive", function()
    GPSForeverDB.pin.offline = 30
    stub.pos = { x = -400, y = -400, inst = 0 }
    ns.Core.PinAt(1429, 0.5, 0.5)
    stub.tick(31)
    stub.fire("PLAYER_LOGOUT")
    stub.wall = stub.wall + 45 * 60
    ns.Core.dest = nil
    stub.fire("PLAYER_ENTERING_WORLD", true, false)
    assert_eq(GPSForeverDB.mine, nil, "removed: off longer than 30 min")
    assert_eq(ns.Core.dest, nil)
    ns.Core.PinAt(1429, 0.5, 0.5)
    stub.pos = { x = -500, y = -502, inst = 0 }
    stub.tick(0.3)
    assert_eq(GPSForeverDB.mine, nil, "arrived: gone")
  end)

  it("the map's closing is left to the game; the pin key button keeps clear of the map's own icons and can be dragged", function()
    -- GPS Forever never touches how the map closes (both tries tainted it: Esc and M stopped closing the map)
    for _, n in ipairs(UISpecialFrames) do assert_true(n ~= "WorldMapFrame", "WorldMapFrame must not be in UISpecialFrames") end
    WorldMapFrame:Show(); stub.hidPanel = nil
    CloseSpecialWindows()
    assert_eq(stub.hidPanel, nil, "no HideUIPanel from addon code on Esc")
    WorldMapFrame:Hide()
    -- nor are our own windows on that list: they close from a hook after the game's pass
    for _, n in ipairs(UISpecialFrames) do assert_true(not n:find("^GPSForever"), n .. " must not be in UISpecialFrames") end
    SlashCmdList.GPSFOREVER("options")
    assert_true(GPSForeverOptions and GPSForeverOptions:IsShown(), "options open")
    CloseSpecialWindows()
    assert_true(not GPSForeverOptions:IsShown(), "Esc closes our own window")
  end)

  it("quests: taking a new quest (or handing one in) picks the closest goal again", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    ns.Core.ClearDest()
    stub.questie.quest.IsComplete = function() return 0 end
    stub.crateQuest = {
      Id = 8, name = "Supplies",
      Objectives = { { Type = "item", Description = "Crate of Supplies", Collected = 0, Needed = 1, Completed = false,
        spawnList = { [77] = { Id = 77, Name = "Supply Crate", TooltipKey = "o_77", Spawns = { [12] = { { 45, 45 } } } } } } },
      SpecialObjectives = {}, IsComplete = function() return 0 end,
    }
    log[8] = nil
    stub.pos = { x = -480, y = -480, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)", "led to the boars")
    -- you take Supplies: the game says so first, Questie knows the quest a moment later
    stub.fire("QUEST_ACCEPTED", 8)
    stub.tick(0.3)
    log[8] = { title = "Supplies" }
    stub.questie.update(8, 1, 0)
    stub.tick(0.6)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)",
      "the new quest's goal is closer: led there")
    -- handing a quest in: picked again from scratch
    stub.pos = { x = -560, y = -560, inst = 0 }  -- the boars are nearer now: Closest holds no goal, so they take over
    ns.QuestNav.Update(false)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)", "nearer goal")
    stub.fire("QUEST_TURNED_IN", 99, 0, 0)
    stub.tick(0.6)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)", "after a hand-in: the closest goal")
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("closest: as you move, a goal of another quest that is 30 yd nearer takes over (nothing locked)", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    ns.Core.ClearDest()
    stub.questie.quest.IsComplete = function() return 0 end
    stub.pos = { x = -480, y = -480, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    log[8] = { title = "Supplies" }
    stub.questie.update(8, 1, 0)
    ns.QuestNav.FreshPick(); ns.QuestNav.Update(true)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)", "on the crate")
    -- crate 123 yd away, nearest boar 89 yd: 34 yd nearer -> the next look (you moved 80 yd) switches
    stub.pos = { x = -537, y = -537, inst = 0 }
    stub.tick(2.5)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)", "switched without waiting")
    -- back toward the crate, but only a little nearer than the boars: no flip-flop
    stub.pos = { x = -527, y = -527, inst = 0 }
    stub.tick(2.5)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)", "kept: not 30 yd nearer")
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("every 30 s the closest goal wins, even if only a little nearer", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    ns.Core.ClearDest()
    stub.questie.quest.IsComplete = function() return 0 end
    stub.pos = { x = -480, y = -480, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    log[8] = { title = "Supplies" }
    stub.questie.update(8, 1, 0)
    ns.QuestNav.FreshPick(); ns.QuestNav.Update(true)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)", "on the crate")
    -- crate 113 yd, nearest boar 99 yd: on the move that is not enough to switch
    stub.pos = { x = -530, y = -530, inst = 0 }
    stub.tick(2.5)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)", "kept on the move")
    stub.tick(31)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)", "the 30 s check: the closest goal")
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("tracked: a goal you clicked in the goals window stays, also past the 30 s check", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    ns.Core.ClearDest()
    stub.questie.quest.IsComplete = function() return 0 end
    stub.pos = { x = -560, y = -560, inst = 0 }
    log[8] = { title = "Supplies" }
    stub.tracked = stub.tracked or {}
    stub.tracked[7], stub.tracked[8] = true, true
    SlashCmdList.GPSFOREVER("quest tracked")
    stub.questie.update(8, 1, 0)
    ns.QuestNav.Go(8, 1)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)", "clicked")
    stub.tick(2.5); stub.tick(31)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate for Crate of Supplies (0/1)", "kept")
    log[8] = nil
    stub.tracked[7], stub.tracked[8] = nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("the 30 s check: standing still, a closer goal still takes over", function()
    local log = stub.questie.modules.QuestLogCache.questLog_DO_NOT_MODIFY
    ns.Core.ClearDest()
    stub.questie.quest.IsComplete = function() return 0 end
    stub.pos = { x = -537, y = -537, inst = 0 }
    SlashCmdList.GPSFOREVER("quest closest")
    ns.QuestNav.Update(true)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)")
    -- the crate quest arrives without a quest event; the crate is 155 yd, boars 89: stays
    log[8] = { title = "Supplies" }
    stub.tick(31)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (3/8)", "boars nearer: kept")
    log[8] = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("friend mode: when the friend finishes a goal, you are led on without having to move", function()
    local comms = stub.questie.modules.QuestieComms
    stub.fire("CHAT_MSG_ADDON", "GPSForever", "T", "PARTY", "Anna-Realm") -- her GPS leads nowhere
    comms.remoteQuestLogs[7] = { Anna = { { index = 1, id = 113, type = "m", fulfilled = 2, required = 8, finished = false } } }
    comms.remoteQuestLogs[8] = { Anna = { { index = 1, id = 77, type = "o", fulfilled = 0, required = 1, finished = false } } }
    stub.pos = { x = -400, y = -400, inst = 0 }
    ns.QuestNav.SetFriend("Anna")
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Click Supply Crate (0/1)", "her crate first")
    -- Anna clicks the crate: her Questie shares it, no quest event of ours
    comms.remoteQuestLogs[8] = { Anna = { { index = 1, id = 77, type = "o", fulfilled = 1, required = 1, finished = true } } }
    stub.tick(2.5)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (2/8)", "on to her boars")
    -- her boar count goes up: the arrow text follows
    comms.remoteQuestLogs[7] = { Anna = { { index = 1, id = 113, type = "m", fulfilled = 5, required = 8, finished = false } } }
    stub.tick(2.5)
    assert_eq(ns.Core.dest and ns.Core.dest.label, "Kill Mottled Boar (5/8)", "her progress")
    comms.remoteQuestLogs[7], comms.remoteQuestLogs[8] = nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("you are never in the list of people to follow", function()
    local comms = stub.questie.modules.QuestieComms
    stub.names = stub.names or {}
    stub.names.player = "Zyxon"
    comms.remoteQuestLogs[8] = { Zyxon = { { index = 1, id = 77, type = "o", fulfilled = 0, required = 1, finished = false } },
      Anna = { { index = 1, id = 77, type = "o", fulfilled = 0, required = 1, finished = false } } }
    local friends = ns.QuestNav.Friends()
    assert_eq(#friends, 1); assert_eq(friends[1], "Anna")
    for _, item in ipairs(ns.QuestNav.MenuItems()) do
      assert_true(not (item.label or ""):find("Zyxon"), "not yourself: " .. tostring(item.label))
    end
    ns.QuestNav.SetFriend("Zyxon")
    assert_true(GPSForeverDB.quest.friend ~= "Zyxon", "can't follow yourself")
    comms.remoteQuestLogs[8] = nil
    stub.names.player = nil
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("with the map open and navigation on, no GPS Forever frame takes the keyboard", function()
    SlashCmdList.GPSFOREVER("quest closest")
    ns.UI.ToggleOptions(true)
    WorldMapFrame:Show()
    local _on = WorldMapFrame:GetScript("OnShow"); if _on then _on(WorldMapFrame) end
    local takers = {}
    for _, f in ipairs(stub.frames) do
      if f.IsKeyboardEnabled and f:IsKeyboardEnabled() and not f:GetPropagateKeyboardInput() then takers[#takers + 1] = tostring(rawget(f, "__name")) end
    end
    assert_eq(#takers, 0, "frames swallowing keys: " .. table.concat(takers, ", "))
    ns.UI.ToggleOptions(false)
    local _off = WorldMapFrame:GetScript("OnHide"); if _off then _off(WorldMapFrame) end
    WorldMapFrame:Hide()
    SlashCmdList.GPSFOREVER("quest off")
  end)

  it("/gps arrow straight|road: straight at the goal by default", function()
    assert_eq(GPSForeverDB.arrow.straight, true)
    assert_eq(ns.Follow.STRAIGHT, true)
    ns.Core.SetDest(-400, -400, 0, { [1429] = true }, "here")
    assert_eq(ns.Core.BuildWorld().straight, true, "the route's walks are straight lines too")
    SlashCmdList.GPSFOREVER("arrow road")
    assert_eq(GPSForeverDB.arrow.straight, false); assert_eq(ns.Follow.STRAIGHT, false)
    assert_eq(ns.Core.BuildWorld().straight, false)
    ns.Core.ClearDest()
    SlashCmdList.GPSFOREVER("arrow straight")
    assert_eq(GPSForeverDB.arrow.straight, true); assert_eq(ns.Follow.STRAIGHT, true)
  end)

  it("/gps terrain on|off: off by default, saved, and the routes follow it", function()
    assert_eq(GPSForeverDB.terrain, false, "off by default")
    assert_eq(ns.Terrain.enabled, false)
    SlashCmdList.GPSFOREVER("terrain on")
    assert_eq(GPSForeverDB.terrain, true)
    assert_eq(ns.Terrain.enabled, true)
    SlashCmdList.GPSFOREVER("terrain off")
    assert_eq(GPSForeverDB.terrain, false)
    assert_eq(ns.Terrain.enabled, false)
  end)

  it("goals window: dragging its header or a line moves the window (a click still does its job); not in combat", function()
    SlashCmdList.GPSFOREVER("quest closest")
    local W = ns.QuestWindow
    local f = W.frame
    local moved = 0
    f.StartMoving = function() moved = moved + 1 end
    f.StopMovingOrSizing = function() end
    f.GetPoint = function() return "TOPLEFT", UIParent, "TOPLEFT", 120, -80 end
    local head = f.head
    assert_true(head:GetScript("OnDragStart") ~= nil, "the header drags")
    head:GetScript("OnDragStart")(head)
    head:GetScript("OnDragStop")(head)
    assert_eq(moved, 1)
    assert_eq(GPSForeverDB.ui.goals[3], 120, "the spot is saved")
    local row = W.Row(1)
    assert_true(row:GetScript("OnDragStart") ~= nil, "a line drags too")
    stub.combat = true
    row:GetScript("OnDragStart")(row)
    assert_eq(moved, 1, "not in combat")
    stub.combat = false
    row:GetScript("OnDragStart")(row)
    row:GetScript("OnDragStop")(row)
    assert_eq(moved, 2)
    f.StartMoving, f.StopMovingOrSizing, f.GetPoint = nil, nil, nil
    SlashCmdList.GPSFOREVER("quest off")
  end)
end)
end
