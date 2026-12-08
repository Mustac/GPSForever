-- Choosing where quest navigation goes, and what the arrow says. Pure Lua.
return function(ns)
  load_addon(ns, { "Geo.lua", "QuestPick.lua" })
  local Q = ns.QuestPick

  local function spot(x, y, extra)
    local s = { x = x, y = y, inst = 0, map = 1429 }
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
  end
  local boars = {
    id = 1, title = "Boar Hunt", tracked = true,
    objectives = {
      { index = 1, kind = "kill", name = "Mottled Boar", have = 3, need = 8, done = false,
        spots = { spot(100, 0, { npc = 113 }), spot(500, 0, { npc = 113 }) } },
      { index = 2, kind = "loot", item = "Boar Ribs", name = "Mottled Boar", have = 8, need = 8, done = true,
        spots = { spot(10, 0, { npc = 113 }) } },
    },
    turnIn = { name = "Farmer Furlbrow", spots = { spot(2000, 0) } },
  }
  local wolves = {
    id = 2, title = "Wolves", tracked = false,
    objectives = {
      { index = 1, kind = "loot", item = "Wolf Fang", name = "Prowler", hostile = true, have = 0, need = 5, done = false,
        spots = { spot(50, 0, { npc = 118 }) } },
    },
    turnIn = { name = "Marshal", spots = { spot(0, 3000) } },
  }
  local crate = {
    id = 3, title = "Supplies", tracked = true,
    objectives = {
      { index = 1, kind = "loot", item = "Crate of Supplies", name = "Supply Crate", hostile = false,
        have = 0, need = 1, done = false, spots = { spot(300, 0, { obj = 77 }) } },
    },
  }
  local done = { id = 4, title = "Report Back", complete = true, tracked = true, objectives = {},
    turnIn = { name = "Captain", spots = { spot(0, 40, { npc = 240 }) } } }
  local me = { x = 0, y = 0, inst = 0 }

  it("this quest: nearest unfinished goal, with clear text", function()
    local t = Q.Pick({ boars }, me, { mode = "quest", quest = 1 })
    assert_eq(t.x, 100); assert_eq(t.text, "Kill Mottled Boar (3/8)")
    assert_true(t.npcs[113], "boars get marked")
  end)

  it("finished goals are skipped", function()
    local t = Q.Pick({ boars }, me, { mode = "quest", quest = 1 })
    assert_true(t.x ~= 10, "the ribs are done")
  end)

  it("loot from a monster / click an object", function()
    local t = Q.Pick({ wolves }, me, { mode = "quest", quest = 2 })
    assert_eq(t.text, "Loot Wolf Fang from Prowler (0/5)")
    t = Q.Pick({ crate }, me, { mode = "quest", quest = 3 })
    assert_eq(t.text, "Click Supply Crate for Crate of Supplies (0/1)")
    assert_eq(next(t.npcs), nil, "an object marks no monster")
  end)

  it("a finished quest leads to its quest giver", function()
    local t = Q.Pick({ done }, me, { mode = "quest", quest = 4 })
    assert_eq(t.text, "Turn in Report Back to Captain"); assert_eq(t.y, 40)
  end)

  it("closest: nearest goal over all quests", function()
    local t = Q.Pick({ boars, wolves, crate, done }, me, { mode = "closest" })
    assert_eq(t.questId, 4) -- the Captain is 40 yd away
  end)

  it("tracked: only tracked quests", function()
    local t = Q.Pick({ wolves, crate }, me, { mode = "tracked" })
    assert_eq(t.questId, 3)
  end)

  it("one goal only", function()
    local t = Q.Pick({ boars }, me, { mode = "objective", quest = 1, objective = 1 })
    assert_eq(t.text, "Kill Mottled Boar (3/8)")
  end)

  it("visited spots are skipped so it leads on to the next spawn", function()
    local visited = { { x = 100, y = 0, inst = 0, untilT = 999 } }
    local t = Q.Pick({ boars }, me, { mode = "quest", quest = 1, visited = visited, now = 10 })
    assert_eq(t.x, 500)
    t = Q.Pick({ boars }, me, { mode = "quest", quest = 1, visited = visited, now = 1000 })
    assert_eq(t.x, 100, "old visits expire")
  end)

  it("spots on the other continent come last", function()
    local far = { id = 5, title = "Far", tracked = true, objectives = { { index = 1, kind = "kill", name = "Kobold",
      have = 0, need = 1, spots = { { x = 1, y = 1, inst = 1, map = 1411 } } } } }
    local t = Q.Pick({ far, crate }, me, { mode = "closest" })
    assert_eq(t.questId, 3)
  end)

  it("nothing to do gives nil", function()
    assert_eq(Q.Pick({}, me, { mode = "closest" }), nil)
    assert_eq(Q.Pick({ boars }, me, { mode = "quest", quest = 99 }), nil)
  end)

  it("a locked goal is kept even when another quest's goal is nearer", function()
    local t = Q.Pick({ boars, wolves, crate }, me, { mode = "closest", lock = { quest = 3, goal = 1 } })
    assert_eq(t.questId, 3)
    assert_eq(t.goal, 1)
  end)

  it("a lock on a finished goal lets go", function()
    local t = Q.Pick({ boars, wolves }, me, { mode = "closest", lock = { quest = 1, goal = 2 } })
    assert_true(not (t.questId == 1 and t.goal == 2), "the finished ribs goal is not kept")
  end)

  it("a locked monster goal moves on to its next spawn, not to another quest", function()
    local visited = { { x = 100, y = 0, inst = 0, untilT = 999 } }
    local t = Q.Pick({ boars, wolves }, me, { mode = "closest", lock = { quest = 1, goal = 1 }, visited = visited, now = 1 })
    assert_eq(t.questId, 1); assert_eq(t.x, 500)
  end)

  it("a finished quest's hand-in is a goal of its own (goal 'turnin')", function()
    local t = Q.Pick({ done }, me, { mode = "closest" })
    assert_eq(t.goal, "turnin")
    assert_true(t.stay, "you stay at the quest giver")
  end)

  it("vendor items say Buy; objects and vendors are one-place goals", function()
    local thread = { id = 6, title = "Thread", tracked = true, objectives = { { index = 1, kind = "loot",
      item = "Fine Thread", name = "Tailor", vendor = true, have = 0, need = 1, done = false,
      spots = { spot(30, 0, { npc = 500 }) } } } }
    local t = Q.Pick({ thread }, me, { mode = "closest" })
    assert_eq(t.text, "Buy Fine Thread from Tailor (0/1)")
    assert_true(t.stay, "stay at the vendor")
    assert_eq(next(t.npcs), nil, "a vendor is not marked as a monster to kill")
    t = Q.Pick({ crate }, me, { mode = "closest" })
    assert_true(t.stay, "stay at the crate")
    t = Q.Pick({ boars }, me, { mode = "closest" })
    assert_true(not t.stay, "monsters: lead on to the next spawn")
  end)

  it("the picked goal names every monster, vendor and object it is about (for the marks)", function()
    local t = Q.Pick({ crate }, me, { mode = "closest" })
    assert_true(t.things.obj[77], "the crate object")
    t = Q.Pick({ boars }, me, { mode = "closest" })
    assert_true(t.things.npc[113], "the boars")
    t = Q.Pick({ done }, me, { mode = "closest" })
    assert_true(t.things.npc[240], "the quest giver")
  end)

  it("Wanted: everything your quests still need, and quest givers of finished quests", function()
    local w = Q.Wanted({ boars, wolves, crate, done })
    assert_true(w.npc[113], "boars to kill")
    assert_true(w.npc[118], "prowlers that drop fangs")
    assert_true(w.obj[77], "crate to loot")
    assert_true(w.npc[240], "captain to hand in to")
    local finished = { id = 9, title = "Old", objectives = { { index = 1, kind = "kill", name = "Rat", done = true,
      spots = { spot(1, 1, { npc = 555 }) } } } }
    assert_true(not Q.Wanted({ finished }).npc[555], "a finished goal's monsters are not marked")
  end)

  it("List: the quest you are led to first with all its goals (done ones too), then the rest nearest first", function()
    local current = { questId = 1, goal = 1 }
    local list = Q.List({ crate, wolves, boars, done }, me, { mode = "closest" }, current)
    assert_eq(list[1].questId, 1, "the quest you are led to on top")
    assert_true(list[1].current, "marked as current")
    assert_eq(#list[1].lines, 2, "both boar goals")
    assert_eq(list[1].lines[1].text, "Kill Mottled Boar (3/8)")
    assert_eq(list[1].lines[1].kind, "kill")
    assert_true(list[1].lines[1].current, "the goal you are on")
    assert_true(list[1].lines[2].done, "ribs done, still listed")
    -- the rest by distance: captain (40), wolves (50), crate (300)
    assert_eq(list[2].questId, 4); assert_eq(list[3].questId, 2); assert_eq(list[4].questId, 3)
    assert_eq(list[2].lines[1].kind, "turnin")
    assert_eq(list[2].lines[1].text, "Turn in to Captain")
    assert_eq(list[2].lines[1].goal, "turnin")
    assert_eq(list[3].lines[1].kind, "loot")
    assert_eq(list[4].lines[1].kind, "click", "an object to loot is a click")
  end)

  it("List: follows the mode (tracked only / this quest only) and kinds for vendors", function()
    local list = Q.List({ crate, wolves, boars }, me, { mode = "tracked" })
    for _, q in ipairs(list) do
      if q.questId == 2 then assert_true(q.checked == false and #q.lines == 0, "untracked wolves: title only, not ticked") end
    end
    list = Q.List({ crate, wolves, boars }, me, { mode = "quest", quest = 3 })
    assert_eq(#list, 1); assert_eq(list[1].questId, 3)
    local thread = { id = 6, title = "Thread", objectives = { { index = 1, kind = "loot", item = "Fine Thread",
      name = "Tailor", vendor = true, have = 0, need = 1, spots = { spot(30, 0, { npc = 500 }) } } } }
    assert_eq(Q.List({ thread }, me, { mode = "closest" })[1].lines[1].kind, "buy")
  end)

  it("Wanted: monsters and objects named by the quest count even without a map spot", function()
    local q = { id = 10, title = "Far", objectives = {
      { index = 1, kind = "kill", name = "Kobold", npcId = 6, done = false, spots = {} },
      { index = 2, kind = "click", name = "Candle", objId = 99, done = false, spots = {} } } }
    local w = Q.Wanted({ q })
    assert_true(w.npc[6], "kobold by id"); assert_true(w.obj[99], "candle by id")
    assert_true(w.name["Kobold"], "and by name")
  end)

  it("a quest with an item to use: a 'Use X' line in the list and the item on the picked goal", function()
    local torch = { id = 11, title = "Burn It", useItems = { { id = 900, name = "Torch" } }, objectives = {
      { index = 1, kind = "event", text = "Burn the hay", name = "Burn the hay", have = 0, need = 1, done = false,
        spots = { spot(40, 0) } } } }
    local list = Q.List({ torch }, me, { mode = "closest" })
    local use
    for _, l in ipairs(list[1].lines) do if l.kind == "use" then use = l end end
    assert_true(use ~= nil, "a use line")
    assert_eq(use.text, "Use Torch"); assert_eq(use.itemId, 900)
    local t = Q.Pick({ torch }, me, { mode = "closest" })
    assert_eq(t.useItem and t.useItem.id, 900)
    -- nothing to use once the quest is done
    torch.complete = true
    torch.turnIn = { name = "Farmer", spots = { spot(0, 5) } }
    list = Q.List({ torch }, me, { mode = "closest" })
    for _, l in ipairs(list[1].lines) do assert_true(l.kind ~= "use", "no use line on a finished quest") end
  end)

  it("tracked mode: every quest under its zone; tracked ones lead and show their goals, untracked ones a title", function()
    local b = { id = 1, title = "Boar Hunt", tracked = true, region = "Elwynn Forest", objectives = boars.objectives, turnIn = boars.turnIn }
    local w = { id = 2, title = "Wolves", tracked = false, region = "Elwynn Forest", objectives = wolves.objectives, turnIn = wolves.turnIn }
    local c = { id = 3, title = "Supplies", tracked = false, region = "Westfall", objectives = crate.objectives }
    local opts = { mode = "tracked" }
    local t = Q.Pick({ b, w, c }, me, opts)
    assert_eq(t.questId, 1, "only the tracked quest leads")
    local list = Q.List({ c, w, b }, me, opts)
    assert_eq(#list, 3, "every quest is listed")
    assert_eq(list[1].region, "Elwynn Forest", "the zone with tracked quests first")
    assert_eq(list[1].questId, 1); assert_true(list[1].checked, "tracked: ticked")
    assert_true(#list[1].lines > 0, "with its goals")
    assert_eq(list[2].questId, 2); assert_true(list[2].checked == false and #list[2].lines == 0, "untracked: title only")
    assert_eq(list[3].region, "Westfall")
    assert_true(Q.Pick({ w }, me, opts) == nil, "nothing tracked: nothing to lead to")
    -- a quest without a zone goes under "Other quests"
    list = Q.List({ { id = 9, title = "Odd", tracked = false, objectives = {} } }, me, opts)
    assert_eq(list[1].region, "Other quests")
  end)
end
