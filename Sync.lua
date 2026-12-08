-- GPS Forever: party sync. Your GPS tells your group which quest goal it leads you to; a friend's GPS Forever does
-- the same, so following a friend (quest mode "friend") goes to the goal they are on right now.
-- Addon messages on the group channel, prefix "GPSForever", fields separated by tabs:
--   T <questId> <goal> <x> <y> <inst> <map> <text>   the goal your GPS leads you to (world yards, HereBeDragons)
--   T                                                 no quest goal now
--   H                                                 hello: everyone answers with their T
local _, ns = ...
local Core = ns.Core

local S = {}
ns.Sync = S

local PREFIX = "GPSForever"
local HEARTBEAT = 15 -- seconds: the goal is sent again this often (and at once when it changes)
local STALE = 50     -- seconds: a friend's goal older than this no longer counts

S.peers = {} -- [name] = { seen = time, target = {questId, goal, x, y, inst, map, text} or nil }
local lastSent, lastSentAt = nil, -1e9

local function channel()
  if IsInRaid and IsInRaid() then return "RAID" end
  if IsInGroup and IsInGroup() then return "PARTY" end
  return nil
end

local function send(msg)
  local ch = channel()
  if not ch or not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return false end
  pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, ch)
  return true
end

local function encode(t)
  if not t or not t.questId then return "T" end
  local function n(v) return v and string.format("%.1f", v) or "" end
  return table.concat({ "T", tostring(t.questId), tostring(t.goal or ""), n(t.x), n(t.y), tostring(t.inst or ""),
    tostring(t.map or ""), ((t.text or ""):gsub("\t", " ")):sub(1, 150) }, "\t") -- a message holds 255 bytes
end

local function decode(msg)
  local f = {}
  for part in (msg .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = part end
  if f[1] ~= "T" then return nil end
  if not f[2] or f[2] == "" then return false end -- no goal
  local goal = tonumber(f[3]) or (f[3] ~= "" and f[3] or nil)
  return { questId = tonumber(f[2]), goal = goal, x = tonumber(f[4]), y = tonumber(f[5]), inst = tonumber(f[6]),
    map = tonumber(f[7]), text = f[8] }
end

-- tell the group what your GPS leads you to (only when it changed, or as a heartbeat)
function S.Broadcast(t, force)
  local msg = encode(t)
  local now = GetTime()
  if not force and msg == lastSent and now - lastSentAt < HEARTBEAT then return end
  if send(msg) then lastSent, lastSentAt = msg, now end
end

-- a friend's current goal, while fresh
function S.Target(name)
  local p = name and S.peers[name]
  if not p or GetTime() - p.seen > STALE then return nil end
  return p.target
end

function S.HasGPS(name)
  local p = name and S.peers[name]
  return p ~= nil and GetTime() - p.seen <= STALE * 4
end

-- the other players in your group
function S.Members()
  local out = {}
  local n = GetNumGroupMembers and GetNumGroupMembers() or 0
  if n == 0 then return out end
  local raid = IsInRaid and IsInRaid()
  for i = 1, (raid and n or n - 1) do
    local unit = raid and ("raid" .. i) or ("party" .. i)
    local ok, name = pcall(UnitName, unit)
    if ok and type(name) == "string" and name ~= "" and not (issecretvalue and issecretvalue(name)) then
      local me = UnitName and UnitName("player")
      if name ~= me then out[#out + 1] = name end
    end
  end
  table.sort(out)
  return out
end

local f = CreateFrame("Frame")
f:RegisterEvent("CHAT_MSG_ADDON")
f:RegisterEvent("GROUP_ROSTER_UPDATE")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end

f:SetScript("OnEvent", function(_, event, prefix, msg, _, sender)
  if event == "CHAT_MSG_ADDON" then
    if prefix ~= PREFIX or type(msg) ~= "string" or type(sender) ~= "string" then return end
    local name = Ambiguate and Ambiguate(sender, "short") or sender:gsub("%-.*$", "")
    local me = UnitName and UnitName("player")
    if name == me then return end
    if msg == "H" then
      lastSent = nil -- answer with our goal
      if ns.QuestNav and ns.QuestNav.Current then S.Broadcast(ns.QuestNav.Current(), true) end
      return
    end
    local t = decode(msg)
    if t == nil then return end
    local p = S.peers[name] or {}
    local before = p.target and encode(p.target) or "T"
    p.seen, p.target = GetTime(), t or nil
    S.peers[name] = p
    if encode(p.target) ~= before then Core.Notify("friendgoal", name) end
  else
    -- joined a group / logged in: say hello so friends' GPS answer with their goal
    if channel() then
      send("H")
      lastSent = nil
    end
  end
end)

-- heartbeat
local acc = 0
f:SetScript("OnUpdate", function(_, e)
  acc = acc + e
  if acc < 5 then return end
  acc = 0
  if channel() and ns.QuestNav and ns.QuestNav.Current then S.Broadcast(ns.QuestNav.Current()) end
end)
