-- GPS Forever: quest navigation, using Questie's database (where quest monsters spawn, who drops quest items,
-- where quest objects are, who takes the quest back).
-- Modes: "quest" (one quest), "objective" (one goal of one quest), "closest" (all quests), "tracked"
-- (the quests in your tracker), "off". The nearest unfinished goal is picked; a reached spawn point is skipped
-- for a while so the arrow leads on to the next one; a finished quest leads to its quest giver.
-- Your own map pin always wins: quest navigation waits while one is set.
local _, ns = ...
local Core, Pos, Pick = ns.Core, ns.Pos, ns.QuestPick

local QN = {}
ns.QuestNav = QN

QN.MODES = { "off", "closest", "tracked", "friend", "quest" }
QN.MODE_NAME = { off = "Off", closest = "Closest", tracked = "Tracked", friend = "Friend",
  quest = "This quest", objective = "This goal" }

local VISIT_SECS = 180   -- a reached spawn point is skipped this long
local TICK = 2           -- seconds between re-picks
local SWITCH = 30        -- yards: a new goal must be this much nearer to take over
local navLog            -- (below)
local MARK_BIG, MARK_SMALL = 34, 22 -- the goal you are led to / everything else your quests need
local MARK_TEX = "Interface\\AddOns\\GPSForever\\Mark"

local target            -- what we are leading to now (a QuestPick result)
local lock              -- {quest, goal}: the goal we stay on until it is done
local holding           -- a one-place goal we have reached: wait there (no route) until it is done
local HOLD_LEAVE = 40   -- yards: walk this far from a held spot and the arrow leads back
local AREA_ENTER = 40   -- yards from any spawn point of the monster you hunt: you are in its hunting area
local AREA_LEAVE = 100  -- yards from every spawn point of it: you have left the area
local visited = {}      -- { {x, y, inst, untilT} }
local focus = { npc = {}, obj = {} }  -- what the goal you are led to is about (big marks)
local wanted = { npc = {}, obj = {}, name = {} } -- everything your quests still need (small marks)
local lastSaid = {}     -- [unit] = the last decision written to the log (only changes are written)
local activePlates = {} -- nameplate units we were told about (NAME_PLATE_UNIT_ADDED / REMOVED)
local markErr, plateLog = nil, {} -- for /gps debug: the last error, and what the last nameplates were
local marks = {}        -- [unit] = marker frame

local function db()
  local d = GPSForeverDB.quest
  if d.mode == "pick" then d.mode = "tracked" end -- Pick was folded into Tracked (8 Dec): tick quests to track them
  d.picked = nil
  return d
end

---------------------------------------------------------------- Questie
local Q -- Questie modules once Questie is ready

local function questie()
  if Q then return Q end
  if not (QuestieLoader and Questie and Questie.API and Questie.API.isReady) then return nil end
  local ok, mods = pcall(function()
    return {
      DB = QuestieLoader:ImportModule("QuestieDB"),
      Zone = QuestieLoader:ImportModule("ZoneDB"),
      Log = QuestieLoader:ImportModule("QuestLogCache"),
      Quest = QuestieLoader:ImportModule("QuestieQuest"),
      Comms = QuestieLoader:ImportModule("QuestieComms"), -- group members' quest logs (their Questie shares them)
    }
  end)
  if ok and mods.DB and mods.Zone and mods.Log then Q = mods end
  return Q
end

-- Questie spawns {[areaId] = {{x%, y%}, ...}} -> our spots {x, y, inst, map, npc, obj, name}, cached per spawn table
local spotCache = setmetatable({}, { __mode = "k" })
local function spotsOf(spawns, info)
  if not spawns then return {} end
  local cached = spotCache[spawns]
  if cached then return cached end
  local out = {}
  local function add(area, x, y)
    local map = Q.Zone:GetUiMapIdByAreaId(area)
    if not map then return end
    local wx, wy, inst = Pos.FromMap(map, x / 100, y / 100)
    if wx then
      out[#out + 1] = { x = wx, y = wy, inst = inst, map = map, npc = info.npc, obj = info.obj, name = info.name }
    end
  end
  for area, list in pairs(spawns) do
    for _, c in ipairs(list) do
      if c[1] == -1 or c[2] == -1 then
        -- inside a dungeon: go to its entrance
        for _, loc in ipairs(Q.Zone:GetDungeonLocation(area) or {}) do add(loc[1], loc[2], loc[3]) end
      else
        add(area, c[1], c[2])
      end
    end
  end
  spotCache[spawns] = out
  return out
end

local KIND = { monster = "kill", killcredit = "kill", item = "loot", object = "click", event = "event" }

-- one Questie quest -> the QuestPick shape
-- items from your bags the quest wants used ("Use the Torch on the hay"), as Questie's tracker finds them: the game's
-- own quest item, Questie's starting item and the items the quest hands you, and item goals that can be used. Only
-- items you have and that have a use effect. { {id, name} }
local function itemName(id)
  local ok, n = pcall(function()
    if C_Item and C_Item.GetItemNameByID then return C_Item.GetItemNameByID(id) end
    return GetItemInfo and (GetItemInfo(id))
  end)
  return ok and n or nil
end

local function usableItems(quest)
  local out, seen = {}, {}
  local function add(id, native)
    if type(id) ~= "number" or id <= 0 or seen[id] then return end
    local ok, yes = pcall(function()
      local have = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id) or (GetItemCount and GetItemCount(id)) or 0
      if (have or 0) <= 0 then return false end
      if native then return true end
      local spell = C_Item and C_Item.GetItemSpell and C_Item.GetItemSpell(id) or (GetItemSpell and GetItemSpell(id))
      return spell ~= nil
    end)
    if ok and yes then
      seen[id] = true
      out[#out + 1] = { id = id, name = itemName(id) }
    end
  end
  pcall(function()
    if not GetQuestLogSpecialItemInfo then return end
    local index = (C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(quest.Id))
      or (GetQuestLogIndexByID and GetQuestLogIndexByID(quest.Id))
    if index and index > 0 then
      local link = GetQuestLogSpecialItemInfo(index)
      add(link and tonumber(link:match("item:(%d+)")), true)
    end
  end)
  add(quest.sourceItemId)
  for _, id in pairs(quest.requiredSourceItems or {}) do add(id) end
  for _, o in ipairs(quest.Objectives or {}) do
    if o.Type == "item" then add(o.Id) end
  end
  return out
end

-- who takes a quest back: {name, spots, npcIds, objIds} or nil
local function turnInOf(quest)
  local f = quest.Finisher
  if f then
    local spots, name = {}, nil
    local npcIds, objIds = {}, {}
    for _, id in pairs(f.NPC or {}) do npcIds[#npcIds + 1] = id end
    for _, id in pairs(f.GameObject or {}) do objIds[#objIds + 1] = id end
    for _, id in pairs(f.NPC or {}) do
      local npc = Q.DB:GetNPC(id)
      if npc and npc.spawns then
        name = name or npc.name
        for _, s in ipairs(spotsOf(npc.spawns, { name = npc.name, npc = id })) do spots[#spots + 1] = s end
      end
    end
    for _, id in pairs(f.GameObject or {}) do
      local obj = Q.DB.GetObject and Q.DB:GetObject(id)
      if obj and obj.spawns then
        name = name or obj.name
        for _, s in ipairs(spotsOf(obj.spawns, { name = obj.name, obj = id })) do spots[#spots + 1] = s end
      end
    end
    if name then return { name = name, spots = spots, npcIds = npcIds, objIds = objIds } end
  end
  return nil
end

local function convert(quest)
  local ok, complete = pcall(function() return quest:IsComplete() end)
  local out = { id = quest.Id, title = quest.name or ("Quest " .. tostring(quest.Id)),
    complete = ok and complete == 1, objectives = {} }
  if Q.Quest and Q.Quest.IsQuestTracked then
    local okT, tracked = pcall(Q.Quest.IsQuestTracked, Q.Quest, quest.Id)
    out.tracked = okT and tracked
  end
  local function addObjective(index, o)
    local kind = KIND[o.Type] or "event"
    local done = o.Completed or (o.Needed and o.Collected and o.Needed > 0 and o.Collected >= o.Needed) or false
    for _, src in pairs(o.spawnList or {}) do
      local isObject = type(src.TooltipKey) == "string" and src.TooltipKey:sub(1, 2) == "o_"
      local npc = (not isObject) and src.Id or nil
      -- an item from an NPC that is not fought is bought from a vendor
      local vendor = kind == "loot" and not isObject and src.Hostile ~= true
      out.objectives[#out.objectives + 1] = {
        index = index, kind = kind, name = src.Name or o.Description, item = o.Description,
        text = o.Description, hostile = (not isObject) and not vendor, vendor = vendor,
        have = o.Collected, need = o.Needed, done = done, itemId = (o.Type == "item") and o.Id or nil,
        npcId = npc, objId = isObject and src.Id or nil,
        spots = spotsOf(src.Spawns, { npc = npc, obj = isObject and src.Id or nil, name = src.Name }),
      }
    end
  end
  for i, o in pairs(quest.Objectives or {}) do addObjective(o.Index or i, o) end
  for i, o in pairs(quest.SpecialObjectives or {}) do addObjective(o.Index or (100 + i), o) end
  out.turnIn = turnInOf(quest)
  if not out.complete then out.useItems = usableItems(quest) end
  return out
end

-- a group member's quests, as their Questie shares them (QuestieComms.remoteQuestLogs[questId][name] = objectives
-- {index, id, type m/o/i/e, fulfilled, required, finished}), turned into our quest records with spots from the
-- database: monsters and objects where they spawn, items where they drop or are sold.
local KIND_OF = { m = "kill", o = "click", i = "loot", e = "event" }
local function remoteQuest(questId, objectives)
  local quest = Q.DB.GetQuest(questId)
  local out = { id = questId, title = (quest and quest.name) or ("Quest " .. tostring(questId)), objectives = {},
    friend = true, tracked = true }
  local allDone = true
  for _, o in ipairs(objectives or {}) do
    local done = o.finished or (o.required and o.fulfilled and o.required > 0 and o.fulfilled >= o.required) or false
    allDone = allDone and done
    local kind = KIND_OF[o.type] or "event"
    local base = { index = o.index, kind = kind, have = o.fulfilled, need = o.required, done = done }
    local function add(extra)
      local ob = {}
      for k, v in pairs(base) do ob[k] = v end
      for k, v in pairs(extra) do ob[k] = v end
      out.objectives[#out.objectives + 1] = ob
    end
    if o.type == "m" and o.id then
      local npc = Q.DB:GetNPC(o.id)
      add({ name = npc and npc.name or "?", npcId = o.id, hostile = true,
        spots = npc and npc.spawns and spotsOf(npc.spawns, { name = npc.name, npc = o.id }) or {} })
    elseif o.type == "o" and o.id then
      local obj = Q.DB.GetObject and Q.DB:GetObject(o.id)
      add({ name = obj and obj.name or "?", objId = o.id, hostile = false,
        spots = obj and obj.spawns and spotsOf(obj.spawns, { name = obj.name, obj = o.id }) or {} })
    elseif o.type == "i" and o.id then
      local item = Q.DB.GetItem and Q.DB:GetItem(o.id)
      local itemName = item and item.name or itemName(o.id) or "the item"
      for _, src in ipairs(item and item.Sources or {}) do
        if src.Type == "object" then
          local obj = Q.DB:GetObject(src.Id)
          if obj then
            add({ name = obj.name, item = itemName, objId = src.Id, hostile = false,
              spots = obj.spawns and spotsOf(obj.spawns, { name = obj.name, obj = src.Id }) or {} })
          end
        else
          local npc = Q.DB:GetNPC(src.Id)
          if npc then
            add({ name = npc.name, item = itemName, npcId = src.Id, vendor = src.Vendor and true or nil,
              hostile = not src.Vendor, spots = npc.spawns and spotsOf(npc.spawns, { name = npc.name, npc = src.Id }) or {} })
          end
        end
      end
    else
      add({ name = "Quest goal", text = "Quest goal", spots = {} })
    end
  end
  out.complete = allDone and #(objectives or {}) > 0
  if out.complete and quest then out.turnIn = turnInOf(quest) end
  return out
end

-- you, by name without realm: never someone to follow (9 Dec: "you should not be able to track yourself")
local function isMe(n)
  local me = UnitName and UnitName("player")
  return me ~= nil and n ~= nil and (n == me or n:gsub("%-.*$", "") == me)
end
QN.IsMe = isMe

-- the group members whose Questie shares their quests with us, sorted
function QN.Friends()
  local names, seen = {}, {}
  local logs = Q and Q.Comms and Q.Comms.remoteQuestLogs
  for _, players in pairs(logs or {}) do
    for name in pairs(players) do
      if not seen[name] and not isMe(name) then seen[name] = true; names[#names + 1] = name end
    end
  end
  table.sort(names)
  return names
end

local function friendList(name)
  local list = {}
  local logs = Q.Comms and Q.Comms.remoteQuestLogs
  if not name or not logs then return list end
  for questId, players in pairs(logs) do
    if players[name] then
      local ok, q = pcall(remoteQuest, questId, players[name])
      if ok then list[#list + 1] = q end
    end
  end
  return list
end

-- the zone each quest sits under in the game's quest log (its headers)
local function regions()
  local out = {}
  local ok = pcall(function()
    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
      local header
      for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info then
          if info.isHeader then header = info.title
          elseif info.questID then out[info.questID] = header end
        end
      end
    elseif GetNumQuestLogEntries and GetQuestLogTitle then
      local header
      for i = 1, GetNumQuestLogEntries() do
        local title, _, _, isHeader, _, _, _, questID = GetQuestLogTitle(i)
        if isHeader then header = title elseif questID then out[questID] = header end
      end
    end
  end)
  return ok and out or {}
end

local function questList()
  if GPSForeverDB and GPSForeverDB.quest.mode == "friend" then return friendList(GPSForeverDB.quest.friend) end
  local list = {}
  local zoneOf = regions()
  for id in pairs(Q.Log.questLog_DO_NOT_MODIFY or {}) do
    local quest = Q.DB.GetQuest(id)
    if quest then
      local ok, q = pcall(convert, quest)
      if ok then
        q.region = zoneOf[id]
        list[#list + 1] = q
      end
    end
  end
  return list
end

---------------------------------------------------------------- marks over quest monsters and objects
-- a bouncing arrow pointing down over the nameplate of anything your quests still need. Objects get a nameplate
-- (the interact bar) when the game shows one, so they can be marked too.
-- this client hides some values from addons (secret values): never read those
local function secret(v) return issecretvalue ~= nil and issecretvalue(v) end

local function thingOf(unit)
  local ok, kind, id = pcall(function()
    local guid = UnitGUID(unit)
    if not guid or secret(guid) or type(guid) ~= "string" then return nil end
    local k, _, _, _, _, n = strsplit("-", guid)
    if k == "Creature" or k == "Vehicle" then return "npc", tonumber(n) end
    if k == "GameObject" then return "obj", tonumber(n) end
    return nil
  end)
  if ok then return kind, id end
  return nil
end

local function markFrame()
  local f = CreateFrame("Frame", nil, UIParent)
  f:SetSize(MARK_SMALL, MARK_SMALL)
  local t = f:CreateTexture(nil, "OVERLAY")
  t:SetPoint("BOTTOM", f, "BOTTOM", 0, 0)
  t:SetSize(MARK_SMALL, MARK_SMALL)
  t:SetTexture(MARK_TEX)
  f.tex = t
  return f
end

local pool = {}
local remember -- set below (the log kept for /reload)
local function unmark(unit, why)
  local f = marks[unit]
  if f then
    f:Hide()
    f.plate = nil
    pool[#pool + 1] = f
    marks[unit] = nil
    if why and remember then remember("arrow off " .. unit .. ": " .. why) end
  end
end

local function nameOf(unit)
  local ok, n = pcall(function()
    local name = UnitName(unit)
    if secret(name) or type(name) ~= "string" or name == "" then return nil end
    return name
  end)
  return ok and n or nil
end

-- the game's own answer to "is this part of one of your quests?" (works when the id and name are hidden)
local function related(unit)
  local ok, yes = pcall(function()
    if not (C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest) then return false end
    local r = C_QuestLog.UnitIsRelatedToActiveQuest(unit)
    if secret(r) then return false end
    return r == true
  end)
  return ok and yes
end

-- put a mark on a nameplate: above the game's interact icon when the plate has one (objects), else above the plate
local function anchorMark(f, plate, size)
  f:SetParent(plate)
  f:SetSize(size, size)
  if f.tex then f.tex:SetSize(size, size) end
  if f.SetIgnoreParentAlpha then f:SetIgnoreParentAlpha(true) end -- plates fade with distance; the arrow stays clear
  f:ClearAllPoints()
  local content = plate.UnitFrame
  local icon = type(content) == "table" and content.SoftTargetFrame or nil
  local iconShown = icon and icon.IsShown and select(2, pcall(icon.IsShown, icon))
  if icon and iconShown == true then
    f:SetPoint("BOTTOM", icon, "TOP", 0, 4)
  else
    f:SetPoint("BOTTOM", plate, "TOP", 0, 2)
  end
  local ok, level = pcall(plate.GetFrameLevel, plate)
  if ok and type(level) == "number" and not secret(level) then f:SetFrameLevel(level + 10) end
end

-- kept for /reload: what the marks decided, so it can be read from the saved settings afterwards
function remember(text)
  if not GPSForeverDB then return end
  local log = GPSForeverDB.markLog
  if type(log) ~= "table" then log = {}; GPSForeverDB.markLog = log end
  if log[#log] and log[#log]:sub(10) == text then return end -- same as the last line
  log[#log + 1] = date("%H:%M:%S ") .. text
  while #log > 40 do table.remove(log, 1) end
end

-- the tooltip's own "quest objective" line (the game marks those lines; Sparkles uses this too)
local function tooltipSaysQuest(unit)
  local ok, yes = pcall(function()
    if not (C_TooltipInfo and C_TooltipInfo.GetUnit) then return false end
    local want = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.QuestObjective
    if not want then return false end
    local data = C_TooltipInfo.GetUnit(unit)
    if not data or secret(data) or type(data.lines) ~= "table" then return false end
    for _, line in ipairs(data.lines) do
      if type(line) == "table" and not secret(line.type) and line.type == want then return true end
    end
    return false
  end)
  return ok and yes
end

local function isObject(unit)
  local ok, yes = pcall(function() local v = UnitIsGameObject(unit) return not secret(v) and v == true end)
  return ok and yes
end

-- the object goal you are at (or being led to and near): the crate in front of you is that one
local function goalObjectHere(unit)
  local cur = target or holding
  if not cur or not cur.stay or cur.goal == "turnin" then return false end
  if not (cur.things and next(cur.things.obj or {})) then return false end
  local pos = Pos.Player()
  if not pos or pos.inst ~= cur.inst or ns.Geo.Dist(pos.x, pos.y, cur.x, cur.y) > HOLD_LEAVE then return false end
  if not isObject(unit) then return false end
  local name = nameOf(unit)
  if name and cur.name and name:lower() ~= tostring(cur.name):lower() then return false end
  return true
end

-- is this a quest target? want, big (the goal you are led to), how (for /gps debug)
local function decide(unit)
  local kind, id = thingOf(unit)
  local big, want
  if kind and id then
    big = focus[kind][id] and true or false
    want = big or wanted[kind][id]
  end
  local how = kind and (kind .. " " .. tostring(id)) or "id hidden"
  if not want then
    local name = nameOf(unit)
    if name then
      local hit = wanted.name[name] or (focus.name and focus.name[name])
      if not hit then
        local low = name:lower()
        for n in pairs(wanted.name) do if n:lower() == low then hit = true break end end
      end
      if hit then
        want = true
        big = big or (focus.name and focus.name[name]) and true or false
        how = how .. ", name " .. name
      else
        how = how .. ", name " .. name .. " (no quest needs it)"
      end
    else
      how = how .. ", name hidden"
    end
  end
  if not want and related(unit) then
    want, big = true, false
    how = how .. ", the game says it is a quest target"
  end
  if not want and tooltipSaysQuest(unit) then
    want, big = true, false
    how = how .. ", its tooltip has a quest line"
  end
  if not want and goalObjectHere(unit) then
    want, big = true, true
    how = how .. ", the object of the goal you are at"
  end
  return want, big, how
end

local function placeMark(unit, plate, big)
  -- one arrow per plate frame, and the newest owner wins: the game reuses plate frames for whatever is near
  -- (the crate, then a raider, then the crate again), so an arrow still claiming the frame is an old one
  for u, m in pairs(marks) do
    if m.plate == plate and u ~= unit then unmark(u, "its plate frame went to " .. unit) end
  end
  local f = table.remove(pool) or markFrame()
  local size = big and MARK_BIG or MARK_SMALL
  anchorMark(f, plate, size)
  f.plate = plate
  local c = Core.Style().color
  if big then f.tex:SetVertexColor(c[1], c[2], c[3], 1) else f.tex:SetVertexColor(c[1], c[2], c[3], 0.8) end
  f.big = big
  f:Show()
  marks[unit] = f
  remember("arrow on " .. unit)
end

local function markUnitRaw(unit)
  if not (GPSForeverDB and db().marks) then unmark(unit) return end
  local want, big, how = decide(unit)
  if want and marks[unit] then
    -- already on: keep the same arrow (no flicker); only its size may change
    local plate = C_NamePlate.GetNamePlateForUnit(unit)
    if plate and marks[unit].plate == plate then
      if marks[unit].big ~= big then
        marks[unit].big = big
        anchorMark(marks[unit], plate, big and MARK_BIG or MARK_SMALL)
        local c = Core.Style().color
        marks[unit].tex:SetVertexColor(c[1], c[2], c[3], big and 1 or 0.8)
      end
      return
    end
  end
  unmark(unit, want and "moved to its new plate frame" or "not a quest target any more")
  local said = how .. (want and " -> marked" or " -> not a quest target")
  if lastSaid[unit] ~= said then
    lastSaid[unit] = said
    plateLog[#plateLog + 1] = said
    if #plateLog > 8 then table.remove(plateLog, 1) end
    remember("plate " .. unit .. ": " .. said)
  end
  if not want then return end
  local plate = C_NamePlate.GetNamePlateForUnit(unit)
  if not plate then remember("plate " .. unit .. ": the game gave no plate frame") return end
  placeMark(unit, plate, big)
end

local function markUnit(unit)
  local ok, err = pcall(markUnitRaw, unit)
  if not ok then markErr = tostring(err) end
end

-- a plate's unit: namePlateUnitToken, or plate:GetUnit() on clients without that field (as Sparkles reads it)
local function plateToken(plate)
  if type(plate) ~= "table" then return nil end
  local token = plate.namePlateUnitToken
  if type(token) ~= "string" and plate.GetUnit then
    local ok, t = pcall(plate.GetUnit, plate)
    token = ok and t or nil
  end
  if type(token) == "string" and not secret(token) then return token end
  return nil
end

-- look at every nameplate again (quest progress, the goal you are led to, options): arrows still wanted stay as
-- they are, the others go, new ones come. Never takes everything down: that made arrows vanish for good on
-- plates whose unit could not be read back.
local function refreshMarks()
  local units = {}
  for u in pairs(activePlates) do units[u] = true end
  local ok, list = pcall(function() return C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() or {} end)
  if ok and type(list) == "table" then
    for _, plate in ipairs(list) do
      local u = plateToken(plate)
      if u then units[u] = true; activePlates[u] = true end
    end
  end
  for u in pairs(marks) do
    if u ~= "softinteract" and not units[u] then unmark(u, "its plate is no longer on screen") end
  end
  for u in pairs(units) do markUnit(u) end
end

-- what your quests need, read again after quest updates (also with navigation off)
local function rebuildWanted(quests)
  if not questie() then return end
  local ok, w = pcall(Pick.Wanted, quests or questList())
  if ok then wanted = w end
  refreshMarks()
end

-- the bob: every arrow moves up and down on one smooth wave, driven here each frame. (The game's own BOUNCE
-- animation drew one frame at double height at every turn: the arrow twitched once per bounce.)
local BOB_HEIGHT, BOB_PERIOD = 10, 0.9
local bobber = CreateFrame("Frame")
local bobT = 0
bobber:SetScript("OnUpdate", function(_, e)
  if not next(marks) then return end
  bobT = (bobT + e) % BOB_PERIOD
  local off = BOB_HEIGHT * (0.5 - 0.5 * math.cos(bobT / BOB_PERIOD * 2 * math.pi))
  for _, m in pairs(marks) do
    m.tex:SetPoint("BOTTOM", m, "BOTTOM", 0, off)
  end
end)

function QN.IsMarked(unit) return marks[unit] ~= nil end

-- /gps debug: what the marks see
function QN.MarkStatus()
  local nNpc, nObj, nName = 0, 0, 0
  for _ in pairs(wanted.npc) do nNpc = nNpc + 1 end
  for _ in pairs(wanted.obj) do nObj = nObj + 1 end
  for _ in pairs(wanted.name or {}) do nName = nName + 1 end
  local shown = 0
  for _ in pairs(marks) do shown = shown + 1 end
  local plates = C_NamePlate.GetNamePlates and #C_NamePlate.GetNamePlates() or -1
  local out = { ("Marks: %s, Questie %s; wanted %d monsters, %d objects, %d names; nameplates %d, marked %d"):format(
    (GPSForeverDB and db().marks) and "on" or "off", questie() and "ready" or "NOT ready", nNpc, nObj, nName,
    plates, shown) }
  if QN.SoftStatus then out[#out + 1] = "  " .. QN.SoftStatus() end
  for _, l in ipairs(plateLog) do out[#out + 1] = "  plate: " .. l end
  if markErr then out[#out + 1] = "  last error: " .. markErr end
  return out
end
function QN.MarkFrame(unit) return marks[unit] end
function QN.PlateMarked(plate)
  for _, m in pairs(marks) do if m.plate == plate then return true end end
  return false
end
function QN.MarkBig(unit) return marks[unit] ~= nil and marks[unit].big end
function QN.MarkTexture(unit) return marks[unit] and marks[unit].tex:GetTexture() end
function QN.Holding() return holding ~= nil end

-- the item the quest you are led to (or waiting at) wants used, while you still have it: {id, name} or nil
local currentUse
function QN.UseItem()
  if not currentUse or not GPSForeverDB or db().mode == "off" then return nil end
  local ok, have = pcall(function()
    return C_Item and C_Item.GetItemCount and C_Item.GetItemCount(currentUse.id) or (GetItemCount and GetItemCount(currentUse.id))
  end)
  if not ok or (have or 0) <= 0 then return nil end
  return currentUse
end

---------------------------------------------------------------- quest objects you face (soft interact)
-- On this client an object has a nameplate only while it is your soft-interact target (in front of you, in range)
-- and only while SoftTargetNameplateInteract is on (the game's interact icon sits on that plate). Like Sparkles
-- Forever: switch it on while a quest object is targeted, back off afterwards; never in combat; and leave it to
-- Sparkles when Sparkles is running.
local SOFT = "softinteract"
local gate = { open = false, original = nil }
local softInfo = "none"

local function sparklesRunning()
  local ok, yes = pcall(function()
    if C_AddOns and C_AddOns.IsAddOnLoaded then return C_AddOns.IsAddOnLoaded("Sparkles_Forever") end
    return IsAddOnLoaded and IsAddOnLoaded("Sparkles_Forever")
  end)
  return ok and yes and true or false
end

local function getCV(name)
  if C_CVar and C_CVar.GetCVar then return C_CVar.GetCVar(name) end
  return GetCVar and GetCVar(name)
end
local function setCV(name, value)
  if C_CVar and C_CVar.SetCVar then return C_CVar.SetCVar(name, tostring(value)) end
  if SetCVar then return SetCVar(name, value) end
end

local function setGate(open)
  if gate.open == open or sparklesRunning() then return end
  if InCombatLockdown and InCombatLockdown() then return end
  pcall(function()
    if open then
      gate.original = getCV("SoftTargetNameplateInteract")
      if gate.original ~= "1" then setCV("SoftTargetNameplateInteract", 1) end
    elseif gate.original and gate.original ~= "1" then
      setCV("SoftTargetNameplateInteract", gate.original)
    end
  end)
  gate.open = open
end

-- the soft-interact object's plate: handed out directly, or found among the nameplates (as Sparkles does)
local function softPlate()
  local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, SOFT)
  if ok and plate then return plate, "direct" end
  local okL, list = pcall(C_NamePlate.GetNamePlates)
  if not okL or type(list) ~= "table" then return nil end
  local fallback
  for _, p in ipairs(list) do
    local token = plateToken(p) or (type(p.UnitFrame) == "table" and p.UnitFrame.unit)
    if token and not secret(token) then
      local okU, same = pcall(function() local v = UnitIsUnit(token, SOFT) return not secret(v) and v == true end)
      if okU and same then return p, "search" end
      if isObject(token) then fallback = fallback or p end
    end
  end
  if fallback then return fallback, "search (the object plate)" end
  return nil
end

local function setSoftInfo(text)
  if softInfo ~= text then softInfo = text; remember("front: " .. text) end
end

local function pollSoft()
  local ok, exists, isObj = pcall(function()
    local e, o = UnitExists(SOFT), UnitIsGameObject(SOFT)
    return not secret(e) and e == true, not secret(o) and o == true
  end)
  if not ok or not exists or not isObj or not (GPSForeverDB and db().marks) then
    if marks[SOFT] then unmark(SOFT) end
    setGate(false)
    setSoftInfo("no object in front of you")
    return
  end
  local okD, want, big, how = pcall(decide, SOFT)
  if not okD then markErr = tostring(want); want = false end
  if not want then
    if marks[SOFT] then unmark(SOFT) end
    setGate(false)
    setSoftInfo("object in front of you, not a quest object (" .. tostring(how) .. ")")
    return
  end
  setGate(true)
  local plate, route = softPlate()
  if not plate then
    setSoftInfo("quest object in front of you (" .. how .. "), the game has not given it a plate yet")
    return
  end
  local onPlate
  for u, m in pairs(marks) do if m.plate == plate and u ~= SOFT then onPlate = true end end
  if not onPlate then
    if not marks[SOFT] or marks[SOFT].plate ~= plate then
      unmark(SOFT)
      pcall(placeMark, SOFT, plate, big)
    else
      -- the game's icon can show up a moment after the plate: keep the arrow on it
      local m = marks[SOFT]
      pcall(anchorMark, m, plate, m.big and MARK_BIG or MARK_SMALL)
    end
  end
  local m = marks[SOFT]
  local seen = m and select(2, pcall(m.IsVisible, m))
  setSoftInfo(("quest object in front of you (%s), plate %s, %s"):format(how, route,
    onPlate and "arrow on it (from its nameplate)" or m and ("arrow on it, visible: " .. tostring(seen)) or "NO arrow"))
end

function QN.SoftStatus()
  return ("Object in front of you: %s; object plates %s (setting %s%s)"):format(softInfo,
    gate.open and "switched on by GPS" or "not switched by GPS", tostring(select(2, pcall(getCV, "SoftTargetNameplateInteract"))),
    sparklesRunning() and ", Sparkles decides" or "")
end

---------------------------------------------------------------- leading the way
-- the hunting area of a goal: every spawn point (objects too), and the patrol paths of its monsters
local area
local function worldOf(areaId, x, y)
  local map = Q.Zone:GetUiMapIdByAreaId(areaId)
  if not map then return nil end
  local wx, wy, inst = Pos.FromMap(map, x / 100, y / 100)
  if wx then return { x = wx, y = wy, inst = inst, map = map } end
end

local function buildArea(t)
  local out = { spots = {}, patrols = {} }
  if not t or t.goal == "turnin" then return out end
  for _, q in ipairs(questList()) do
    if q.id == t.questId then
      for _, o in ipairs(q.objectives) do
        if o.index == t.goal then
          for _, s in ipairs(o.spots or {}) do out.spots[#out.spots + 1] = s end
        end
      end
    end
  end
  for id in pairs(t.npcs or {}) do
    local ok, npc = pcall(Q.DB.GetNPC, Q.DB, id)
    if ok and npc and type(npc.waypoints) == "table" then
      for areaId, paths in pairs(npc.waypoints) do
        for _, path in ipairs(paths) do
          local pts = {}
          for _, c in ipairs(path) do
            local p = c[1] and c[1] >= 0 and worldOf(areaId, c[1], c[2])
            if p then pts[#pts + 1] = p end
          end
          if #pts >= 2 then out.patrols[#out.patrols + 1] = pts end
        end
      end
    end
  end
  return out
end

local EMPTY_AREA = { spots = {}, patrols = {} }
function QN.Area()
  if (target or holding) and area and db().mode ~= "off" then return area end
  return EMPTY_AREA
end

local function setTarget(t, noDest)
  target = t
  if t then
    local ok, a = pcall(buildArea, t)
    area = ok and a or nil
  else
    area = nil
  end
  focus = t and t.things or { npc = {}, obj = {} }
  if t then
    focus.name = {}
    for _, q in ipairs(questList()) do
      if q.id == t.questId then
        for _, o in ipairs(q.objectives) do
          if o.index == t.goal and o.name then focus.name[o.name] = true end
        end
        if t.goal == "turnin" and q.turnIn then focus.name[q.turnIn.name] = true end
      end
    end
  end
  refreshMarks()
  if not t then lock = nil return end
  if not lock or lock.quest ~= t.questId or lock.goal ~= t.goal then
    local pos = Pos.Player()
    local yd = pos and t.inst == pos.inst and ns.Geo.Dist(pos.x, pos.y, t.x, t.y)
    navLog(("lead to: %s (%s, %s)"):format(t.text or "?", yd and ("%.0f yd"):format(yd) or "other continent",
      db().mode == "friend" and ("following " .. tostring(db().friend)) or db().mode))
  end
  lock = { quest = t.questId, goal = t.goal }
  holding = nil
  if noDest then return end
  Core.SetDest(t.x, t.y, t.inst, Pos.ZonesOf(t.map), t.name or t.text, t.map, nil, nil,
    { label = t.text, source = "quest" })
end

-- is any of these spots (same continent) within r yards of you?
local function nearAny(pos, spots, r)
  for _, s in ipairs(spots or {}) do
    if s.inst == pos.inst and ns.Geo.Dist(pos.x, pos.y, s.x, s.y) <= r then return true end
  end
  return false
end

local AREA_SUB = "In the hunting area"

-- in the hunting area of a monster goal: no route, the arrow gives way to a target sign with the task. Kept until
-- the goal is done or you go AREA_LEAVE yards from every spawn point of that monster.
local function enterArea(t, pos)
  setTarget(t, true)
  holding = { kind = "area", questId = t.questId, goal = t.goal, x = pos.x, y = pos.y, inst = pos.inst,
    text = t.text, things = t.things, name = t.name, spots = area and area.spots or {}, lastX = pos.x, lastY = pos.y }
  target = nil
  if Core.dest and Core.dest.source == "quest" then Core.ClearDest() end
  Core.Notify("hold", t.text, AREA_SUB, "area")
end

local function manualPin()
  return Core.dest and Core.dest.source ~= "quest"
end

local lastPickX, lastPickY
local saidNothing
local lastFriendKey -- the friend's GPS goal we follow ("quest:goal")
local update
function QN.Update(force)
  update(force)
  -- which quest item to offer: the one of the quest you are led to or waiting at
  local cur = target or holding
  currentUse = nil
  if cur and GPSForeverDB and db().mode ~= "off" then
    for _, q in ipairs(questList()) do
      if q.id == cur.questId and q.useItems then currentUse = q.useItems[1] end
    end
  end
  if ns.Sync then ns.Sync.Broadcast(QN.Current()) end
  Core.Notify("questlist")
end

-- the goal your GPS leads you to now (for the party sync): {questId, goal, x, y, inst, map, text} or nil
function QN.Current()
  if not GPSForeverDB or db().mode == "off" then return nil end
  local cur = target or holding
  if not cur or not cur.questId then return nil end
  return { questId = cur.questId, goal = cur.goal, x = cur.x, y = cur.y, inst = cur.inst, map = cur.map, text = cur.text }
end

-- what the quest navigation decided and why, kept in the saved variables (40 lines) so it can be read after a /reload
navLog = function(text)
  if not GPSForeverDB then return end
  local log = GPSForeverDB.navLog or {}
  GPSForeverDB.navLog = log
  log[#log + 1] = date("%H:%M:%S ") .. text
  while #log > 40 do table.remove(log, 1) end
end

-- the friend's shared quest progress as one string: when it changes (they killed, looted, finished), pick again at
-- once instead of waiting for you to move (9 Dec: following a friend did not update)
local function friendSig(name)
  local logs = Q and Q.Comms and Q.Comms.remoteQuestLogs
  if not name or not logs then return "" end
  local parts = {}
  for questId, players in pairs(logs) do
    local objs = players[name]
    if objs then
      local p = { tostring(questId) }
      for _, o in ipairs(objs) do
        p[#p + 1] = tostring(o.index) .. "=" .. tostring(o.fulfilled) .. (o.finished and "f" or "")
      end
      parts[#parts + 1] = table.concat(p, ",")
    end
  end
  table.sort(parts)
  return table.concat(parts, ";")
end
local lastFriendSig

-- a fresh pick (asked 8 Dec: "when I take new quest, finish it, turn it, it should recalculate closest one"): the
-- goal lock and "keep the current goal" are dropped once, so the closest goal is chosen again
local function freshPick()
  lock, target, QN.chosen = nil, nil, nil
  if holding then holding = nil; Core.Notify("hold", nil) end
  if Core.dest and Core.dest.source == "quest" then Core.dest = nil end
end
QN.FreshPick = freshPick

-- every RECHECK seconds (asked 9 Dec: "every 30 sec check which goal is closest"): the closest goal of all wins, if it is
-- RECHECK_GAP yards nearer than the one you are on (only so two goals as far apart don't swap every time). Also while you
-- are at a goal or in a hunting area. Not a goal you clicked, and not while following a friend whose GPS says which goal
-- they are on. (On the move the looks every 2 s keep the wider SWITCH margin, so the arrow doesn't flip as you walk.)
QN.RECHECK = 30
QN.RECHECK_GAP = 5
function QN.Recheck()
  if not GPSForeverDB then return false end
  local d = db()
  local cur = target or holding
  if d.mode == "off" or not cur or not questie() or manualPin() then return false end
  if d.mode == "friend" and ns.Sync and ns.Sync.Target(d.friend) then return false end
  local c = QN.chosen
  if c and lock and c.quest == lock.quest and c.goal == lock.goal then return false end
  local pos = Pos.Player()
  if not pos then return false end
  local t = Pick.Pick(questList(), pos,
    { mode = d.mode, quest = d.quest, objective = d.objective, visited = visited, now = GetTime() })
  if not t or (t.questId == cur.questId and t.goal == cur.goal) then return false end
  local Dist = ns.Geo.Dist
  local function far(p) return p.inst == pos.inst and Dist(pos.x, pos.y, p.x, p.y) or math.huge end
  local now, curYd = far(t), far(cur)
  if holding and holding.kind == "area" then
    for _, sp in ipairs(holding.spots or {}) do curYd = math.min(curYd, far(sp)) end
  end
  if now < curYd - QN.RECHECK_GAP then
    navLog(("30 s check: %s %.0f yd is nearer than %s %.0f yd: switch"):format(t.text or "?", now, cur.text or "?", curYd))
    freshPick()
    QN.Update(true)
    return true
  end
  navLog(("30 s check: keep %s %.0f yd (nearest other %s %.0f yd)"):format(cur.text or "?", curYd, t.text or "?", now))
  return false
end
local newQuest            -- {id, untilT}: a quest you just took that Questie doesn't know yet
local completeSeen = {}   -- quests already complete at the last look (a quest turning complete re-picks)

function update(force)
  local d = db()
  if d.mode == "off" or not questie() then return end
  if manualPin() then return end -- your own pin wins
  local pos = Pos.Player()
  if not pos then return end
  local now = GetTime()
  local quests = questList()
  if d.mode ~= "friend" then
    local fresh = false
    if newQuest then
      for _, q in ipairs(quests) do if q.id == newQuest.id then fresh = true end end
      if fresh or now > newQuest.untilT then newQuest = nil end
    end
    local seen = {}
    for _, q in ipairs(quests) do
      if q.complete then
        seen[q.id] = true
        if completeSeen.__ready and not completeSeen[q.id] then fresh = true end
      end
    end
    seen.__ready = true
    completeSeen = seen
    if fresh then freshPick(); force = true end
  end
  -- Closest and Tracked hold no goal (9 Dec: "quest arrow should check and change if there is some quest that is
  -- closer"): every look picks the nearest goal again; the current one stays only while it is within SWITCH yards of the
  -- best (below), and while you are at it or in its hunting area (holding). A goal you clicked in Tracked stays.
  local pickLock = lock
  if d.mode == "closest" or d.mode == "tracked" then
    local c = QN.chosen
    pickLock = (c and lock and c.quest == lock.quest and c.goal == lock.goal) and lock or nil
  end
  local opts = { mode = d.mode, quest = d.quest, objective = d.objective, visited = visited, now = now, lock = pickLock }
  rebuildWanted(quests)
  -- following a friend whose GPS runs: the goal they are on right now
  local direct, exact
  if d.mode == "friend" and ns.Sync then
    local ft = ns.Sync.Target(d.friend)
    local key = ft and (tostring(ft.questId) .. ":" .. tostring(ft.goal)) or nil
    if key ~= lastFriendKey then
      -- their goal changed: drop ours and take theirs
      lastFriendKey = key
      target, lock, visited = nil, nil, {}
      if holding then holding = nil Core.Notify("hold", nil) end
      if Core.dest and Core.dest.source == "quest" then Core.dest = nil end
    end
    if ft then
      local known
      for _, q in ipairs(quests) do
        if q.id == ft.questId then
          if ft.goal == "turnin" then known = q.complete and q.turnIn ~= nil
          else
            for _, o in ipairs(q.objectives) do if o.index == ft.goal and not o.done then known = true end end
          end
        end
      end
      if known then
        lock = { quest = ft.questId, goal = ft.goal }
        opts.lock = lock
        -- the exact spot their arrow points at (9 Dec: "show me exact location where person following is showing
        -- to"), not our own pick of that goal's spawn points
        if ft.x and ft.y and ft.inst then exact = { x = ft.x, y = ft.y, inst = ft.inst, map = ft.map } end
      elseif ft.x and ft.y and ft.inst then
        -- Questie can't place it: straight to the point their GPS shows
        direct = { x = ft.x, y = ft.y, inst = ft.inst, map = ft.map, text = ft.text or "Your friend's goal",
          name = ft.text, questId = ft.questId, goal = ft.goal, stay = true, things = { npc = {}, obj = {} },
          npcs = {} }
      end
    end
  end
  local t = direct or Pick.Pick(quests, pos, opts)
  if exact and t and not direct and t.questId == lock.quest and t.goal == lock.goal then
    t.x, t.y, t.inst = exact.x, exact.y, exact.inst
    if exact.map then t.map = exact.map end
  end
  -- waiting at a one-place goal, or in a monster's hunting area: stay while it is still the goal and you are there
  if holding then
    if t and t.questId == holding.questId and t.goal == holding.goal then
      local still
      if holding.kind == "area" then
        still = nearAny(pos, holding.spots, AREA_LEAVE)
      else
        still = ns.Geo.Dist(pos.x, pos.y, holding.x, holding.y) <= HOLD_LEAVE and pos.inst == holding.inst
      end
      if still then
        if holding.kind == "area" then holding.lastX, holding.lastY = pos.x, pos.y end
        if t.text ~= holding.text then
          holding.text = t.text
          if holding.kind == "area" then Core.Notify("hold", t.text, AREA_SUB, "area") else Core.Notify("hold", t.text) end
        end
        return
      end
    end
    if holding.kind == "area" then
      -- left the area: its spawn points are skipped for a while, so the arrow leads to the next area
      local now2 = GetTime()
      for _, sp in ipairs(holding.spots or {}) do
        if sp.inst == holding.inst and (ns.Geo.Dist(sp.x, sp.y, holding.lastX, holding.lastY) <= AREA_LEAVE
            or ns.Geo.Dist(sp.x, sp.y, holding.x, holding.y) <= AREA_LEAVE) then
          visited[#visited + 1] = { x = sp.x, y = sp.y, inst = sp.inst, untilT = now2 + VISIT_SECS }
        end
      end
    end
    holding = nil
    target = nil
    Core.Notify("hold", nil)
    t = Pick.Pick(quests, pos, opts)
  end
  if not t then
    if target or not saidNothing then
      saidNothing = true
      Core.Print(d.mode == "quest" and "nothing left to do for that quest" or "no quest goals to lead you to")
    end
    target = nil
    focus = { npc = {}, obj = {} }
    refreshMarks()
    if Core.dest and Core.dest.source == "quest" then Core.ClearDest() end
    return
  end
  saidNothing = false
  lastPickX, lastPickY = pos.x, pos.y
  -- a monster goal whose spawn points are around you: you are in its hunting area
  if not t.stay and t.inst == pos.inst and ns.Geo.Dist(pos.x, pos.y, t.x, t.y) <= AREA_ENTER then
    enterArea(t, pos)
    return
  end
  -- keep the current goal unless the new one is clearly nearer (no flip-flopping between two spots)
  if target and not force and Core.dest and Core.dest.source == "quest" then
    local same = t.questId == target.questId and t.x == target.x and t.y == target.y
    if same then
      if t.text ~= target.text then setTarget(t) end -- progress changed: new arrow text
      return
    end
    local function dist(p)
      if p.inst ~= pos.inst then return math.huge end
      return ns.Geo.Dist(pos.x, pos.y, p.x, p.y)
    end
    local stillWanted = false
    local again = Pick.Pick(quests, { x = target.x, y = target.y, inst = target.inst },
      { mode = d.mode, quest = d.quest, objective = d.objective, visited = visited, now = now, lock = opts.lock })
    if again and again.x == target.x and again.y == target.y then stillWanted = true end
    if stillWanted and dist(t) > dist(target) - SWITCH then
      if again.text ~= target.text then setTarget(again) end
      return
    end
  end
  setTarget(t)
end

function QN.Set(mode, questId, objective)
  local d = db()
  if mode == "friend" and questie() then
    local friends = QN.Friends()
    local ok = false
    for _, n in ipairs(friends) do if n == d.friend then ok = true end end
    if ns.Sync and d.friend then
      if ns.Sync.HasGPS(d.friend) then ok = true end
      for _, n in ipairs(ns.Sync.Members()) do if n == d.friend then ok = true end end
    end
    if not ok then d.friend = friends[1] end
    if not d.friend then
      Core.Print("no one in your group shares their quests (they need Questie, and to be in your group)")
    end
  end
  lastFriendKey = nil
  d.mode, d.quest, d.objective = mode, questId, objective
  visited, target, lock = {}, nil, nil
  if holding then holding = nil Core.Notify("hold", nil) end
  saidNothing = false
  if mode == "off" then
    focus = { npc = {}, obj = {} }
    rebuildWanted()
    if Core.dest and Core.dest.source == "quest" then Core.ClearDest() end
  else
    if Core.dest and Core.dest.source == "quest" then Core.dest = nil end
    if not questie() then Core.Print("quest navigation needs Questie") end
    QN.Update(true)
  end
  Core.Notify("questmode")
end

-- go to this goal now (a click in the goals window); the mode stays, the goal is kept until done
function QN.Go(questId, goal)
  if db().mode == "off" then db().mode = "closest" end
  lock = { quest = questId, goal = goal }
  QN.chosen = { quest = questId, goal = goal }
  target = nil
  if holding then holding = nil Core.Notify("hold", nil) end
  if Core.dest and Core.dest.source == "quest" then Core.dest = nil end
  QN.Update(true)
end

-- what the goals window lists (QuestPick.List)
function QN.Lines()
  local d = db()
  if d.mode == "off" or not questie() then return {} end
  local pos = Pos.Player() or { x = 0, y = 0, inst = -1 }
  local ok, list = pcall(Pick.List, questList(), pos,
    { mode = d.mode, quest = d.quest, objective = d.objective },
    target or holding)
  return ok and list or {}
end

function QN.CycleMode(noOff)
  local d = db()
  local list = noOff and { "closest", "tracked" } or { "off", "closest", "tracked" }
  if questie() and #QN.Friends() > 0 then list[#list + 1] = "friend" end
  if d.quest then list[#list + 1] = "quest" end
  local nxt = list[1]
  for i, m in ipairs(list) do if m == d.mode then nxt = list[i % #list + 1] end end
  QN.Set(nxt, d.quest, d.objective)
end

-- the "Lead me to" dropdown (main window and goals window): sections, modes and each group member to follow.
-- { {kind = "section"|"mode"|"friend"|"hint", label, desc, badge, dot, grey, checked, func, name} }
local MODE_DESC = {
  off = "No quest navigation", closest = "The nearest goal of any quest", tracked = "The quests you track (tick them in the goals window)",
  quest = "The quest you chose in the tracker",
}
function QN.MenuItems()
  local d = db()
  local out = {}
  local function mode(id, badge)
    out[#out + 1] = { kind = "mode", id = id, label = QN.MODE_NAME[id], desc = MODE_DESC[id], badge = badge,
      checked = d.mode == id or (id == "quest" and d.mode == "objective"),
      func = function() QN.Set(id, d.quest, d.objective) end }
  end
  out[#out + 1] = { kind = "section", label = "Your quests" }
  mode("off", "-"); mode("closest", "C"); mode("tracked", "T")
  if d.quest then mode("quest", "Q") end
  -- friends: group members, plus anyone whose quests or GPS goal we have
  local names, seen = {}, {}
  local function name(n) if n and not seen[n] and not isMe(n) then seen[n] = true; names[#names + 1] = n end end
  local Sync = ns.Sync
  if Sync then for _, n in ipairs(Sync.Members()) do name(n) end end
  local shared = {}
  if questie() then for _, n in ipairs(QN.Friends()) do shared[n] = true; name(n) end end
  if Sync then for n in pairs(Sync.peers) do if Sync.HasGPS(n) then name(n) end end end
  table.sort(names)
  out[#out + 1] = { kind = "section", label = "Follow a friend in your group" }
  if #names == 0 then
    out[#out + 1] = { kind = "hint", label = "Nobody in your group yet" }
  end
  for _, n in ipairs(names) do
    local gps = Sync and Sync.HasGPS(n)
    local goal = gps and Sync.Target(n)
    local count = 0
    if shared[n] and Q.Comms then
      for _, players in pairs(Q.Comms.remoteQuestLogs or {}) do if players[n] then count = count + 1 end end
    end
    local status, dot
    if gps then
      status, dot = "GPS live" .. (goal and goal.text and (" · " .. goal.text) or ""), { 0.24, 0.86, 0.52 }
    elseif shared[n] then
      status, dot = ("Quests shared · %d quest%s"):format(count, count == 1 and "" or "s"), { 0.94, 0.71, 0.30 }
    else
      status, dot = "Nothing shared (needs Questie)", { 0.35, 0.38, 0.43 }
    end
    out[#out + 1] = { kind = "friend", name = n, label = "Friend: " .. n, desc = status, dot = dot,
      grey = not gps and not shared[n], badge = n:sub(1, 1),
      checked = d.mode == "friend" and d.friend == n, func = function() QN.SetFriend(n) end }
  end
  out[#out + 1] = { kind = "hint",
    label = "Friends share their quests through Questie. GPS live: their GPS Forever shares the goal they are on now." }
  return out
end

-- track / untrack with the game's own quest watch: Questie's tracker follows it (Forever hooks C_QuestLog)
function QN.IsTracked(questId)
  local q = questie()
  if q and q.Quest and q.Quest.IsQuestTracked then
    local ok, t = pcall(q.Quest.IsQuestTracked, q.Quest, questId)
    if ok then return t and true or false end
  end
  return C_QuestLog and C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(questId) ~= nil or false
end

local function setTracked(questId, on)
  if not C_QuestLog then return end
  if on then
    if C_QuestLog.AddQuestWatch then pcall(C_QuestLog.AddQuestWatch, questId) end
  elseif C_QuestLog.RemoveQuestWatch then
    pcall(C_QuestLog.RemoveQuestWatch, questId)
  end
end

local function retarget()
  lock, target = nil, nil
  if holding then holding = nil Core.Notify("hold", nil) end
  if Core.dest and Core.dest.source == "quest" then Core.dest = nil end
  QN.Update(true)
end

function QN.ToggleTrack(questId)
  setTracked(questId, not QN.IsTracked(questId))
  retarget()
end

-- every quest under this zone of the quest log on (or off)
function QN.TrackRegion(region, on)
  local zoneOf, q = regions(), questie()
  for id in pairs(q and q.Log and q.Log.questLog_DO_NOT_MODIFY or {}) do
    if (zoneOf[id] or Pick.OTHER_REGION) == region and QN.IsTracked(id) ~= on then setTracked(id, on) end
  end
  retarget()
end

-- follow this group member
function QN.SetFriend(name)
  if isMe(name) then return end
  db().friend = name
  QN.Set("friend")
end

-- the next group member to follow
function QN.CycleFriend()
  local d, friends = db(), QN.Friends()
  if #friends == 0 then return end
  local nxt = friends[1]
  for i, n in ipairs(friends) do if n == d.friend then nxt = friends[i % #friends + 1] end end
  d.friend = nxt
  QN.Set("friend")
end

function QN.Status()
  local d = db()
  local s = "Quests: " .. (QN.MODE_NAME[d.mode] or d.mode)
  if d.mode == "friend" then s = "Following " .. tostring(d.friend or "nobody") end
  if (d.mode == "quest" or d.mode == "objective") and d.quest and questie() then
    local q = Q.DB.GetQuest(d.quest)
    if q and q.name then s = s .. " – " .. q.name end
  end
  return s
end

Core.Register(function(event, name)
  if event == "friendgoal" and GPSForeverDB and db().mode == "friend" and db().friend == name then
    QN.Update(true)
    return
  end
  if event == "arrived" and Core.dest and Core.dest.source == "quest" and target then
    if target.stay then
      -- an object, a vendor or the quest giver: wait here until the goal is done
      holding = { questId = target.questId, goal = target.goal, x = target.x, y = target.y, inst = target.inst,
        text = target.text, stay = true, things = target.things, name = target.name }
      Core.Notify("hold", target.text)
      target = nil
    else
      -- a monster spawn point: you are in its hunting area
      local pos = Pos.Player() or { x = target.x, y = target.y, inst = target.inst }
      enterArea(target, pos)
    end
  elseif event == "cleared" then
    -- after arriving (or when your own pin is removed) pick the next goal
    C_Timer.After(0.1, function() if db().mode ~= "off" then QN.Update(true) end end)
  elseif event == "style" then
    local c = Core.Style().color
    for _, m in pairs(marks) do m.tex:SetVertexColor(c[1], c[2], c[3], m.big and 1 or 0.8) end
    refreshMarks()
  end
end)

---------------------------------------------------------------- Questie's tracker menu
local hooked
local function hookTrackerMenu()
  if hooked or not QuestieLoader then return end
  local ok, TM = pcall(QuestieLoader.ImportModule, QuestieLoader, "TrackerMenu")
  if not ok or not TM or not TM.GetMenuForQuest then return end
  hooked = true
  local original = TM.GetMenuForQuest
  TM.GetMenuForQuest = function(self, quest, ...)
    local menu = original(self, quest, ...)
    pcall(function()
      local id = quest and quest.Id
      if not id or type(menu) ~= "table" then return end
      table.insert(menu, 2, { text = "|cff2d8cffGPS Forever|r: lead me there", notCheckable = true,
        func = function() QN.Set("quest", id) end })
      -- each goal's own sub-menu: "go here"
      for _, entry in ipairs(menu) do
        if type(entry.menuList) == "table" then
          for _, sub in ipairs(entry.menuList) do
            if type(sub) == "table" and type(sub.menuList) == "table" then
              for index, o in pairs(quest.Objectives or {}) do
                local text = type(sub.text) == "string" and sub.text or ""
                if o.Description and text:find(o.Description, 1, true) then
                  table.insert(sub.menuList, 1, { text = "|cff2d8cffGPS Forever|r: lead me there", notCheckable = true,
                    func = function() QN.Set("objective", id, o.Index or index) end })
                  break
                end
              end
            end
          end
        end
      end
    end)
    return menu
  end
end

---------------------------------------------------------------- events
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
f:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
f:RegisterEvent("QUEST_LOG_UPDATE")
f:RegisterEvent("PLAYER_SOFT_INTERACT_CHANGED")
f:RegisterEvent("PLAYER_LOGOUT")
f:RegisterEvent("QUEST_ACCEPTED")
f:RegisterEvent("QUEST_TURNED_IN")
f:SetScript("OnEvent", function(_, event, a1, a2)
  if event == "ADDON_LOADED" and a1 == "Questie" then
    hookTrackerMenu()
  elseif event == "NAME_PLATE_UNIT_ADDED" then
    if a1 then activePlates[a1] = true end
    markUnit(a1)
  elseif event == "NAME_PLATE_UNIT_REMOVED" then
    if a1 then activePlates[a1] = nil; lastSaid[a1] = nil end
    unmark(a1, "its plate went away")
  elseif event == "PLAYER_SOFT_INTERACT_CHANGED" then
    pollSoft()
  elseif event == "PLAYER_LOGOUT" then
    setGate(false) -- leave the game's setting as we found it
  elseif event == "QUEST_LOG_UPDATE" then
    if GPSForeverDB then QN.pending = true end
  elseif event == "QUEST_ACCEPTED" then
    -- (classic sends logIndex, questId; the modern client only questId). Picked again once Questie has it.
    local id = tonumber(a2) or tonumber(a1)
    if id then newQuest = { id = id, untilT = GetTime() + 15 } end
    if GPSForeverDB then QN.pending = true; QN.soon = true end
  elseif event == "QUEST_TURNED_IN" then
    if GPSForeverDB and db().mode ~= "off" and db().mode ~= "friend" then freshPick() end
    if GPSForeverDB then QN.pending = true; QN.soon = true end -- look again in half a second, not up to 2 s
  end
end)

local acc, softAcc, sweepAcc, recheckAcc = 0, 0, 0, 0
f:SetScript("OnUpdate", function(_, e)
  recheckAcc = recheckAcc + e
  if recheckAcc >= QN.RECHECK then
    recheckAcc = 0
    QN.Recheck()
  end
  softAcc = softAcc + e
  if softAcc >= 0.12 then
    softAcc = 0
    pollSoft()
  end
  sweepAcc = sweepAcc + e
  if sweepAcc >= 0.5 then
    -- look at the plates on screen again: a missed event or an early "not yet" (quests still loading) fixes itself
    sweepAcc = 0
    if GPSForeverDB and db().marks and questie() then refreshMarks() end
  end
  if QN.soon then QN.soon = nil; acc = math.max(acc, TICK - 0.5) end
  acc = acc + e
  if acc < TICK then return end
  acc = 0
  if not GPSForeverDB then return end
  if db().mode == "off" then
    if QN.pending then QN.pending = false rebuildWanted() end -- marks still follow your quests
    return
  end
  local pos = Pos.Player()
  local moved = pos and lastPickX and ns.Geo.Dist(pos.x, pos.y, lastPickX, lastPickY) > 60
  if db().mode == "friend" then
    local sig = friendSig(db().friend)
    if sig ~= lastFriendSig then
      if lastFriendSig then navLog("friend's quest progress changed: pick again") end
      lastFriendSig = sig
      QN.pending = true
    end
  end
  if QN.pending or moved or not target then
    QN.pending = false
    QN.Update(false)
  end
end)

Core.OnLogin(function()
  hookTrackerMenu()
  if Questie and Questie.API and Questie.API.RegisterForQuestUpdates then
    pcall(Questie.API.RegisterForQuestUpdates, function()
      if db().mode == "off" then rebuildWanted() else QN.Update(false) end
    end)
  end
  C_Timer.After(3, function() rebuildWanted() end)
  if db().mode ~= "off" then C_Timer.After(3, function() QN.Update(true) end) end
end)
