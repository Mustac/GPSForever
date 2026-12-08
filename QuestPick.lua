-- GPS Forever: which quest goal to go to, and what the arrow says. Pure Lua, no game calls.
-- quests: { {id, title, tracked, complete, objectives = {{index, kind, name, item, hostile, have, need, done,
--            spots = {{x, y, inst, map, npc?, obj?}}}}, turnIn = {name, spots}} }
local _, ns = ...
local Dist = ns.Geo.Dist

local Q = {}
ns.QuestPick = Q

Q.VISIT_RADIUS = 25      -- yards: a spot you came this close to counts as visited
Q.OTHER_CONTINENT = 1e7  -- a spot on another continent comes after every spot on yours

local function progress(o)
  if o.need and o.need > 0 then return (" (%d/%d)"):format(o.have or 0, o.need) end
  return ""
end

function Q.Text(o)
  if o.kind == "kill" then
    return "Kill " .. o.name .. progress(o)
  elseif o.kind == "loot" then
    if o.vendor then return ("Buy %s from %s%s"):format(o.item or "it", o.name, progress(o)) end
    if o.hostile == false then return ("Click %s for %s%s"):format(o.name, o.item or "it", progress(o)) end
    return ("Loot %s from %s%s"):format(o.item or "it", o.name, progress(o))
  elseif o.kind == "click" then
    return "Click " .. o.name .. progress(o)
  end
  return (o.text or o.name or "Quest goal") .. progress(o)
end

local function visited(s, opts)
  for _, v in ipairs(opts.visited or {}) do
    if (v.untilT or 0) > (opts.now or 0) and v.inst == s.inst and Dist(v.x, v.y, s.x, s.y) <= Q.VISIT_RADIUS then
      return true
    end
  end
  return false
end

local function cost(me, s)
  if s.inst ~= me.inst then return Q.OTHER_CONTINENT + Dist(0, 0, s.x, s.y) end
  return Dist(me.x, me.y, s.x, s.y)
end

local function wanted(quest, opts)
  if opts.mode == "quest" or opts.mode == "objective" then return quest.id == opts.quest end
  if opts.mode == "tracked" then return quest.tracked and true or false end
  return true -- closest (and friend: the list is already the friend's quests)
end

-- every monster / object a list of spots is about: {npc = {[id] = true}, obj = {[id] = true}}
local function thingsOf(spots, into)
  into = into or { npc = {}, obj = {} }
  for _, s in ipairs(spots or {}) do
    if s.npc then into.npc[s.npc] = true end
    if s.obj then into.obj[s.obj] = true end
  end
  return into
end

-- the goals a quest still needs: { {spots, text, npcs, goal, stay, things} }
-- goal = the objective index, or "turnin"; stay = a one-place goal (object, vendor, quest giver, event):
-- once there you stay, while monster goals lead on from spawn to spawn
local function goals(quest, opts)
  local out = {}
  if quest.complete then
    if quest.turnIn and quest.turnIn.spots then
      out[1] = { spots = quest.turnIn.spots, text = ("Turn in %s to %s"):format(quest.title, quest.turnIn.name),
        npcs = {}, turnIn = true, goal = "turnin", stay = true, things = thingsOf(quest.turnIn.spots) }
    end
    return out
  end
  for _, o in ipairs(quest.objectives or {}) do
    if not o.done and (opts.mode ~= "objective" or o.index == opts.objective) then
      local npcs = {}
      if o.kind == "kill" or (o.kind == "loot" and o.hostile ~= false and not o.vendor) then
        for _, s in ipairs(o.spots or {}) do
          if s.npc then npcs[s.npc] = true end
        end
      end
      out[#out + 1] = { spots = o.spots or {}, text = Q.Text(o), npcs = npcs, objective = o.index, goal = o.index,
        stay = next(npcs) == nil, things = thingsOf(o.spots), useItem = quest.useItems and quest.useItems[1] }
    end
  end
  return out
end

-- the nearest spot of any wanted goal: {x, y, inst, map, text, questId, objective, npcs} or nil
function Q.Pick(quests, me, opts)
  local best, bestCost
  local function consider(quest, g, skipVisited)
    for _, s in ipairs(g.spots) do
      if not (skipVisited and visited(s, opts)) then
        local c = cost(me, s)
        if not bestCost or c < bestCost then
          bestCost = c
          best = { x = s.x, y = s.y, inst = s.inst, map = s.map, text = g.text, questId = quest.id,
            objective = g.objective, npcs = g.npcs, turnIn = g.turnIn, name = s.name, goal = g.goal, stay = g.stay,
            things = g.things, useItem = g.useItem }
        end
      end
    end
  end
  -- a locked goal (the one you are on) is kept until it is done
  local lock = opts.lock
  local function allowed(quest, g)
    if not lock then return true end
    return quest.id == lock.quest and g.goal == lock.goal
  end
  for _, useLock in ipairs(lock and { true, false } or { false }) do
    for pass = 1, 2 do -- first skip spots you just visited; if that leaves nothing, take them too
      for _, quest in ipairs(quests) do
        if (useLock and quest.id == lock.quest) or (not useLock and wanted(quest, opts)) then
          for _, g in ipairs(goals(quest, opts)) do
            if not useLock or allowed(quest, g) then consider(quest, g, pass == 1) end
          end
        end
      end
      if best then return best end
    end
  end
  return nil
end

-- everything the quests in your log still need (monsters, vendors, objects) and the quest givers of finished
-- quests: what gets a mark over its nameplate
function Q.Wanted(quests)
  local w = { npc = {}, obj = {}, name = {} }
  for _, quest in ipairs(quests) do
    for _, g in ipairs(goals(quest, { mode = "closest" })) do thingsOf(g.spots, w) end
    -- straight from the quest too: a monster with no spot on our maps still counts
    if quest.complete then
      local t = quest.turnIn
      if t then
        for _, id in ipairs(t.npcIds or {}) do w.npc[id] = true end
        for _, id in ipairs(t.objIds or {}) do w.obj[id] = true end
        if t.name then w.name[t.name] = true end
      end
    else
      for _, o in ipairs(quest.objectives or {}) do
        if not o.done then
          if o.npcId then w.npc[o.npcId] = true end
          if o.objId then w.obj[o.objId] = true end
          if o.name and (o.npcId or o.objId or o.kind == "kill") then w.name[o.name] = true end
        end
      end
    end
  end
  return w
end

-- the kind of a goal, for its icon in the goals window
local function kindOf(o)
  if o.kind == "loot" then
    if o.vendor then return "buy" end
    if o.hostile == false then return "click" end
    return "loot"
  end
  return o.kind or "event"
end

-- the goals window: { {questId, title, current, complete, lines = { {goal, text, kind, done, current} }} }
-- the quest you are led to comes first, the others (as the mode allows) nearest first
Q.OTHER_REGION = "Other quests"

function Q.List(quests, me, opts, current)
  local out = {}
  local all = opts.mode == "tracked" -- tracked mode lists every quest under its zone, with a tick to track it
  for _, quest in ipairs(quests) do
    local isCurrent = current and current.questId == quest.id
    local want = isCurrent or wanted(quest, opts)
    local region = quest.region or Q.OTHER_REGION
    if all and not want then
      -- not tracked: the title only (tick it to track it)
      out[#out + 1] = { questId = quest.id, title = quest.title, checked = false, lines = {}, near = math.huge,
        complete = quest.complete, region = region }
    elseif want then
      local entry = { questId = quest.id, title = quest.title, current = isCurrent, complete = quest.complete,
        lines = {}, near = math.huge, region = region }
      if all then entry.checked = true end
      if quest.complete then
        if quest.turnIn then
          entry.lines[1] = { goal = "turnin", kind = "turnin", text = "Turn in to " .. quest.turnIn.name,
            current = isCurrent }
          for _, s in ipairs(quest.turnIn.spots or {}) do entry.near = math.min(entry.near, cost(me, s)) end
        end
      else
        local seen = {}
        for _, o in ipairs(quest.objectives or {}) do
          if not seen[o.index] then
            seen[o.index] = true
            entry.lines[#entry.lines + 1] = { goal = o.index, kind = kindOf(o), text = Q.Text(o), done = o.done and true,
              current = isCurrent and current.goal == o.index, itemId = o.itemId }
          end
          if not o.done then
            for _, s in ipairs(o.spots or {}) do entry.near = math.min(entry.near, cost(me, s)) end
          end
        end
        -- an item from your bags the quest wants used
        for _, it in ipairs(quest.useItems or {}) do
          entry.lines[#entry.lines + 1] = { kind = "use", text = "Use " .. (it.name or "the quest item"), itemId = it.id }
        end
      end
      if #entry.lines > 0 or all then out[#out + 1] = entry end
    end
  end
  local function key(e) return e.checked and true or false end
  if all then
    -- zones: the one you are being led in first, then zones with tracked quests (nearest first), then the rest by name
    local zone = {}
    for _, e in ipairs(out) do
      local z = zone[e.region]
      if not z then z = { near = math.huge }; zone[e.region] = z end
      if e.current then z.current = true end
      if e.checked then z.tracked = true; z.near = math.min(z.near, e.near) end
    end
    table.sort(out, function(a, b)
      if a.region ~= b.region then
        local za, zb = zone[a.region], zone[b.region]
        if (za.current or false) ~= (zb.current or false) then return za.current and true or false end
        if (za.tracked or false) ~= (zb.tracked or false) then return za.tracked and true or false end
        if za.near ~= zb.near then return za.near < zb.near end
        return a.region < b.region
      end
      if (a.current or false) ~= (b.current or false) then return a.current and true or false end
      if key(a) ~= key(b) then return key(a) end
      if a.near ~= b.near then return a.near < b.near end
      return (a.questId or 0) < (b.questId or 0)
    end)
    return out
  end
  table.sort(out, function(a, b)
    if a.current ~= b.current then return a.current and true or false end
    if a.near ~= b.near then return a.near < b.near end
    return (a.questId or 0) < (b.questId or 0)
  end)
  return out
end
