-- A small fake of the WoW API: enough to load GPS Forever and drive its events.
-- Any unknown method on a frame or region is a no-op that returns the object, so UI code can run.
local stub = { frames = {}, now = 1000, pos = { x = 0, y = 0, inst = 0 }, map = 1429, faction = "Alliance",
  waypoint = nil, onTaxi = false, speed = 7, known = {}, items = {}, printed = {} }
STUB = stub

local NUMBERS = { GetWidth = 100, GetHeight = 100, GetScale = 1, GetEffectiveScale = 1, GetLeft = 0, GetTop = 0,
  GetFrameLevel = 1, GetNumPoints = 0, GetAlpha = 1 }

local Object
local function newObject(kind, name)
  local o = { __kind = kind, __scripts = {}, __events = {}, __shown = true, __children = {} }
  return setmetatable(o, Object)
end
Object = {
  __index = function(t, k)
    if NUMBERS[k] then return function() return NUMBERS[k] end end
    if k == "SetScript" then
      return function(self, what, fn)
        self.__scripts[what] = fn
        -- as in the game: a key script makes the frame take the keyboard (while it is shown)
        if fn and (what == "OnKeyDown" or what == "OnKeyUp" or what == "OnChar") then rawset(self, "__keyboard", true) end
      end
    elseif k == "EnableKeyboard" then
      return function(self, on) rawset(self, "__keyboard", not not on) end
    elseif k == "IsKeyboardEnabled" then
      return function(self) return rawget(self, "__keyboard") == true end
    elseif k == "SetPropagateKeyboardInput" then
      return function(self, on) rawset(self, "__propagate", not not on) end
    elseif k == "GetPropagateKeyboardInput" then
      return function(self) return rawget(self, "__propagate") == true end
    elseif k == "GetScript" then
      return function(self, what) return self.__scripts[what] end
    elseif k == "HookScript" then
      return function(self, what, fn)
        local old = self.__scripts[what]
        self.__scripts[what] = function(...) if old then old(...) end fn(...) end
      end
    elseif k == "RegisterEvent" then
      return function(self, ev) self.__events[ev] = true end
    elseif k == "UnregisterEvent" then
      return function(self, ev) self.__events[ev] = nil end
    elseif k == "IsShown" or k == "IsVisible" then
      return function(self) return self.__shown end
    elseif k == "Show" then
      return function(self) self.__shown = true end
    elseif k == "Hide" then
      return function(self) self.__shown = false end
    elseif k == "SetPoint" then
      return function(self, ...) self.__point = { ... } end
    elseif k == "GetPointArgs" then
      return function(self) return rawget(self, "__point") end
    elseif k == "SetAttribute" then
      return function(self, key, value)
        if stub.combat then error("SetAttribute on a secure button in combat") end
        local a = rawget(self, "__attr") or {}
        a[key] = value
        rawset(self, "__attr", a)
      end
    elseif k == "GetAttribute" then
      return function(self, key) local a = rawget(self, "__attr") return a and a[key] end
    elseif k == "Click" then
      return function(self, btn) local fn = self.__scripts.OnClick if fn then fn(self, btn or "LeftButton") end end
    elseif k == "SetTexture" then
      return function(self, tex) self.__texture = tex end
    elseif k == "GetTexture" then
      return function(self) return self.__texture end
    elseif k == "SetShown" then
      return function(self, v) self.__shown = not not v end
    elseif k == "GetText" then
      return function(self) return self.__text end
    elseif k == "SetText" or k == "SetFormattedText" then
      return function(self, a, ...) self.__text = select("#", ...) > 0 and a:format(...) or a end
    elseif k == "GetObjectType" then
      return function(self) return self.__kind end
    elseif k:match("^Create") then
      return function(self, ...)
        local c = newObject(k:sub(7), nil)
        self.__children[#self.__children + 1] = c
        return c
      end
    elseif k:match("^Get") or k:match("^Is") then
      return function() return nil end
    end
    return function(self) return self end
  end,
}
stub.newObject = newObject

function CreateFrame(kind, name, parent)
  local f = newObject(kind or "Frame", name)
  stub.frames[#stub.frames + 1] = f
  if name then rawset(_G, name, f) end
  return f
end

function stub.fire(event, ...)
  for _, f in ipairs(stub.frames) do
    if f.__events[event] and f.__scripts.OnEvent then f.__scripts.OnEvent(f, event, ...) end
  end
end

function stub.tick(elapsed)
  stub.now = stub.now + elapsed
  for _, f in ipairs(stub.frames) do
    if f.__scripts.OnUpdate then f.__scripts.OnUpdate(f, elapsed) end
  end
end

UIParent = newObject("Frame")
Minimap = newObject("Minimap")
WorldMapFrame = newObject("Frame")
WorldMapFrame.ScrollContainer = newObject("ScrollFrame")
WorldMapFrame.ScrollContainer.Child = newObject("Frame")
WorldMapFrame.GetMapID = function() return stub.worldMapID or 1429 end
WorldMapFrame.OnMapChanged = function() end
GameTooltip = newObject("GameTooltip")
DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) stub.printed[#stub.printed + 1] = msg end }
SlashCmdList = {}
UISpecialFrames = {}
function CloseSpecialWindows() stub.closedSpecial = (stub.closedSpecial or 0) + 1 end
function HideUIPanel(f) stub.hidPanel = f if f then f:Hide() end end
tinsert = table.insert
function GameTooltip_Hide() end
function GetCursorPosition() return 0, 0 end
Enum = { UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3, Dungeon = 4, Micro = 5, Orphan = 6 },
  FlightPathFaction = { Neutral = 0, Horde = 1, Alliance = 2 },
  FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 } }

function hooksecurefunc(a, b, c)
  local t, name, fn = a, b, c
  if type(a) == "string" then t, name, fn = _G, a, b end
  local old = t[name]
  t[name] = function(...) local r = { old(...) } fn(...) return unpack(r) end
end

function GetTime() return stub.now end
stub.wall = 1800000000 -- real clock, seconds (time())
function time() return stub.wall end
function geterrorhandler() return function(e) error(e, 2) end end
function UnitFactionGroup() return stub.faction end
function UnitOnTaxi() return stub.onTaxi end
function UnitIsGhost() return stub.ghost == true end
function UnitIsDeadOrGhost() return stub.ghost == true or stub.dead == true end
-- the corpse: stub.corpse = { map = 1429, x = 0.5, y = 0.5 }
C_DeathInfo = { GetCorpseMapPosition = function(map)
  local c = stub.corpse
  if c and c.map == map then return { x = c.x, y = c.y, GetXY = function(v) return v.x, v.y end } end
end }
function TakeTaxiNode(slot) stub.tookSlot = slot end
function GetUnitSpeed() return stub.speed end
function IsIndoors() return false end
function IsMounted() return false end
function IsSwimming() return false end
function date(fmt) return os and os.date and os.date(fmt) or "00:00:00 " end
function InCombatLockdown() return stub.combat == true end
stub.overrides = {}
function SetOverrideBindingClick(owner, prio, key, button) stub.overrides[key] = button end
function ClearOverrideBindings(owner) stub.overrides = {} end
-- secret values: stub.secrets[v] = true makes v count as hidden; reading it as a string then errors, as in the game
stub.secrets = {}
function issecretvalue(v) return stub.secrets[v] == true end
stub.exists, stub.objects, stub.related, stub.tracked = {}, {}, {}, {}
function UnitExists(unit) return stub.exists[unit] == true or stub.guids[unit] ~= nil end
function UnitIsGameObject(unit) return stub.objects[unit] == true end
function UnitIsUnit(a, b) return a == b or (stub.same and stub.same[a] == b) or false end
-- the quest log: stub.questLog = { {isHeader = true, title = "Elwynn Forest"}, {questID = 7}, ... }; tracking in stub.tracked
C_QuestLog = {
  UnitIsRelatedToActiveQuest = function(unit) return stub.related[unit] == true end,
  GetNumQuestLogEntries = function() return #(stub.questLog or {}) end,
  GetInfo = function(i) return (stub.questLog or {})[i] end,
  AddQuestWatch = function(id) stub.tracked[id] = true; stub.watchCalls = (stub.watchCalls or 0) + 1 end,
  RemoveQuestWatch = function(id) stub.tracked[id] = false; stub.watchCalls = (stub.watchCalls or 0) + 1 end,
}
stub.cvars = {}
function GetCVar(name) return stub.cvars[name] end
function SetCVar(name, value) stub.cvars[name] = tostring(value) end
C_CVar = { GetCVar = GetCVar, SetCVar = SetCVar }
stub.loaded = {}
C_AddOns = { IsAddOnLoaded = function(name) return stub.loaded[name] == true end }
function UnitPosition() return stub.pos.y, stub.pos.x, 0, stub.pos.inst end
function GetBindLocation() return stub.bind or "Goldshire" end
-- Forever's API: these live in C_ namespaces (no globals)
C_Item = { GetItemCount = function(id) return stub.items[id] or 0 end,
  GetItemSpell = function(id) return stub.itemSpells and stub.itemSpells[id] end,
  GetItemNameByID = function(id) return stub.itemNames and stub.itemNames[id] end,
  GetItemIconByID = function(id) return 134400 end }
C_SpellBook = { IsSpellKnown = function(id) return stub.known[id] or false end }
C_Spell = { GetSpellCooldown = function() return { startTime = 0, duration = 0, isEnabled = true, isActive = false } end,
  GetSpellName = function(id) return "Spell " .. id end }
function GetPlayerFacing() return stub.facing or 0 end
function NumTaxiNodes() return 0 end
function IsShiftKeyDown() return false end
function IsAltKeyDown() return false end
function IsControlKeyDown() return false end
function PlaySound() end
function print(...) local t = {} for i = 1, select("#", ...) do t[i] = tostring(select(i, ...)) end stub.printed[#stub.printed + 1] = table.concat(t, " ") end
C_Timer = { After = function(_, fn) fn() end, NewTicker = function(_, fn) return { Cancel = function() end } end }
C_Container = { GetItemCooldown = function() return 0, 0, 1 end }

local PARENT = { [1429] = 1415, [1436] = 1415, [1453] = 1415, [1415] = 947, [1414] = 947, [1411] = 1414, [1454] = 1414 }
local TYPE = { [947] = 1, [1414] = 2, [1415] = 2 }
C_Map = {
  GetBestMapForUnit = function() return stub.map end,
  GetMapInfo = function(id)
    return { mapID = id, name = "Map " .. id, mapType = TYPE[id] or 3, parentMapID = PARENT[id] or 0 }
  end,
  HasUserWaypoint = function() return stub.waypoint ~= nil end,
  GetUserWaypoint = function() return stub.waypoint end,
  SetUserWaypoint = function(p) stub.waypoint = p end,
  ClearUserWaypoint = function() stub.waypoint = nil end,
  GetMapInfoAtPosition = function(id) return { mapID = stub.under or 1429, mapType = 3 } end,
}
function strsplit(sep, s)
  local out = {}
  for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%-", "%%-")) do out[#out + 1] = part end
  return unpack(out)
end
stub.guids = {}
function UnitGUID(unit) return stub.guids[unit] end
function UnitName(unit) return stub.names and stub.names[unit] end
-- group and addon messages
stub.group, stub.sent = 0, {}
function IsInGroup() return stub.group > 0 end
function IsInRaid() return false end
function GetNumGroupMembers() return stub.group > 0 and stub.group + 1 or 0 end
function Ambiguate(name) return (name:gsub("%-.*$", "")) end
C_ChatInfo = {
  RegisterAddonMessagePrefix = function() return true end,
  SendAddonMessage = function(prefix, msg, channel) stub.sent[#stub.sent + 1] = { prefix = prefix, msg = msg, channel = channel } end,
}
stub.plates = {}
C_NamePlate = {
  GetNamePlateForUnit = function(unit)
    if stub.noPlate and stub.noPlate[unit] then return nil end
    stub.plates[unit] = stub.plates[unit] or stub.newObject("Frame")
    if stub.noTokenField then
      -- like the Forever client: no namePlateUnitToken field, the plate tells its unit through GetUnit
      local u = unit
      stub.plates[unit].GetUnit = function() return u end
    else
      stub.plates[unit].namePlateUnitToken = unit
    end
    return stub.plates[unit]
  end,
  GetNamePlates = function()
    local t = {}
    for _, p in pairs(stub.plates) do t[#t + 1] = p end
    return t
  end,
}
C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
C_TaxiMap = { GetTaxiNodesForMap = function() return stub.taxiNodes or {} end,
  GetAllTaxiNodes = function() return stub.allTaxi or {} end }
UiMapPoint = { CreateFromCoordinates = function(map, x, y) return { uiMapID = map, position = { x = x, y = y } } end }

-- HereBeDragons stand-in: zone % <-> world yards with a fixed 1000-yard zone
local HBD = {}
function HBD:GetPlayerWorldPosition()
  if stub.noPosition then return nil, nil, nil end
  return stub.pos.x, stub.pos.y, stub.pos.inst
end
function HBD:GetWorldCoordinatesFromZone(x, y, map)
  return -x * 1000, -y * 1000, (map == 1411 or map == 1454) and 1 or 0
end
function HBD:GetZoneCoordinatesFromWorld(x, y, map) return -x / 1000, -y / 1000 end
function HBD:GetZoneSize() return 1000, 1000 end
function HBD:GetPlayerZone() return stub.map, 3 end
local Pins = {}
function Pins:AddMinimapIconWorld(ref, f, inst, x, y) f.__world = { x = x, y = y, inst = inst } end
function Pins:RemoveAllMinimapIcons() end
function Pins:RemoveMinimapIcon() end
function Pins:AddWorldMapIconWorld() end
function Pins:RemoveAllWorldMapIcons() end
LibStub = setmetatable({}, { __call = function(_, name)
  if name == "HereBeDragons-2.0" then return HBD end
  if name == "HereBeDragons-Pins-2.0" then return Pins end
end })

return stub
