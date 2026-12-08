-- GPS Forever: the 3D arrow (a pre-rendered sprite sheet, like TomTom's) with the step text under it.
local _, ns = ...
local Core, Follow, Geo, Pos = ns.Core, ns.Follow, ns.Geo, ns.Pos

local A = {}
ns.Arrow = A

local FRAMES, COLS = 64, 8
local SIZE = 72
local PATH = "Interface\\AddOns\\GPSForever\\"
local TRANSPORT = { boat = "boat", zeppelin = "zeppelin", tram = "tram", lift = "lift", portal = "portal" }

local function fmtTime(s)
  s = math.max(0, math.floor(s + 0.5))
  if s >= 3600 then return ("%d h %d min"):format(math.floor(s / 3600), math.floor(s % 3600 / 60)) end
  if s >= 90 then return ("%d min"):format(math.floor(s / 60 + 0.5)) end
  return ("%d s"):format(s)
end
A.FormatTime = fmtTime

local function fmtYards(y)
  return ("%d yd"):format(math.floor(y + 0.5))
end

local frame, tex, arrived, hunt, text, sub
local bobUntil
local holdText -- quest navigation waits at a goal: show what to do there
local holdSub, holdKind -- the line under it, and "area" for a monster's hunting area (target sign)

local function setFrame(i)
  A.frameIndex = i
  local col, row = i % COLS, math.floor(i / COLS)
  tex:SetTexCoord(col / COLS, (col + 1) / COLS, row / COLS, (row + 1) / COLS)
end

local function build()
  frame = CreateFrame("Button", "GPSForeverArrow", UIParent)
  frame:SetSize(SIZE, SIZE)
  frame:SetFrameStrata("MEDIUM")
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:RegisterForClicks("RightButtonUp")
  frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    GPSForeverDB.arrow.point = { p, rp, x, y }
    if A.UpdateUse then A.UpdateUse() end -- the quest item button moves along (out of combat)
  end)
  frame:SetScript("OnClick", function() if ns.UI and ns.UI.Toggle then ns.UI.Toggle() end end)
  frame:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("GPS Forever")
    GameTooltip:AddLine("Drag to move. Right-click for the step list.", 1, 1, 1)
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", function() GameTooltip:Hide() end)

  tex = frame:CreateTexture(nil, "ARTWORK")
  tex:SetTexture(PATH .. "ArrowSheet")
  tex:SetAllPoints()
  arrived = frame:CreateTexture(nil, "ARTWORK")
  arrived:SetTexture(PATH .. "Arrived")
  arrived:SetSize(SIZE * 0.8, SIZE * 0.8)
  arrived:SetPoint("CENTER")
  arrived:Hide()
  -- the target sign: you are in a monster's hunting area (tinted with the line colour, breathing slowly)
  hunt = frame:CreateTexture(nil, "ARTWORK")
  hunt:SetTexture(PATH .. "Hunt")
  hunt:SetSize(SIZE * 0.85, SIZE * 0.85)
  hunt:SetPoint("CENTER")
  hunt:Hide()

  text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  text:SetPoint("TOP", frame, "BOTTOM", 0, 2)
  text:SetWidth(260)
  sub = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  sub:SetPoint("TOP", text, "BOTTOM", 0, -2)
  sub:SetTextColor(0.75, 0.75, 0.75)
  A.text, A.sub = text, sub

  local saved = GPSForeverDB.arrow.point
  if saved then
    frame:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4])
  else
    frame:SetPoint("TOP", UIParent, "TOP", 0, -140)
  end
  frame:SetScale(GPSForeverDB.arrow.scale or 1)
  frame:Hide()
end

local function update()
  if bobUntil then
    local left = bobUntil - GetTime()
    if left <= 0 then
      bobUntil = nil
      arrived:Hide()
      frame:Hide()
    else
      arrived:ClearAllPoints()
      arrived:SetPoint("CENTER", 0, math.abs(math.sin(left * 4)) * 8)
    end
    return
  end
  local route, state = Core.route, Core.state
  local leg = route and state and route.legs[state.leg]
  if not leg then
    if holdText then
      frame:Show()
      tex:Hide()
      if holdKind == "area" then
        arrived:Hide()
        local c = Core.Style().color
        hunt:SetVertexColor(c[1], c[2], c[3], 1)
        local k = 0.92 + 0.08 * math.sin(GetTime() * 3) -- a slow breath, no jumps
        hunt:SetSize(SIZE * 0.85 * k, SIZE * 0.85 * k)
        hunt:Show()
      else
        hunt:Hide()
        arrived:ClearAllPoints()
        arrived:SetPoint("CENTER")
        arrived:Show()
      end
      text:SetText(holdText)
      local item = ns.QuestNav and ns.QuestNav.UseItem and ns.QuestNav.UseItem()
      if item and item.name then
        sub:SetText((holdSub and (holdSub .. " — ") or "") .. "use " .. item.name .. " here")
      else
        sub:SetText(holdSub or "You're there")
      end
      return
    end
    frame:Hide()
    return
  end
  arrived:Hide()
  hunt:Hide()
  frame:Show()
  local pos = Pos.Player()
  local legsLeft = 0
  for i = state.leg, #route.legs do legsLeft = legsLeft + route.legs[i].secs end

  if UnitOnTaxi("player") then
    tex:Hide()
    text:SetText(leg.mode == "flight" and ("Flying to " .. leg.to.name) or "Flying")
    sub:SetText(fmtTime(legsLeft) .. " to go")
    return
  end
  if not pos then
    tex:Hide()
    text:SetText(leg.text)
    sub:SetText("")
    return
  end

  local kind = TRANSPORT[leg.mode]
  local nearStart = leg.from and pos.inst == leg.from.inst
    and Geo.Dist(pos.x, pos.y, leg.from.x, leg.from.y) <= 30
  if kind and nearStart then
    tex:Hide()
    local place = leg.text:match(" to (.+)$") or leg.to.name
    text:SetText(("Wait for the %s to %s"):format(kind, place))
    sub:SetText(fmtTime(legsLeft) .. " to go")
    return
  end
  if leg.mode == "flight" and nearStart then
    tex:Hide()
    text:SetText(("Talk to the flight master: fly to %s"):format(leg.to.name))
    sub:SetText(fmtTime(legsLeft) .. " to go")
    return
  end
  if leg.mode == "hearth" or leg.mode == "teleport" then
    tex:Hide()
    text:SetText(leg.text)
    sub:SetText(fmtTime(legsLeft) .. " to go")
    return
  end

  local tx, ty = Follow.Target(route, state, pos)
  local facing = GetPlayerFacing()
  if not tx or not facing then
    tex:Hide()
  else
    tex:Show()
    local rel = Geo.RelAngle(Geo.Bearing(pos.x, pos.y, tx, ty), facing)
    setFrame(Follow.Frame(rel, FRAMES))
  end
  local yards
  if leg.mode == "walk" and pos.inst == leg.to.inst then
    yards = Follow.Left(leg, state, pos)
  elseif kind or leg.mode == "flight" then
    yards = Geo.Dist(pos.x, pos.y, leg.from.x, leg.from.y)
  end
  local walkText = leg.text
  if kind or leg.mode == "flight" then
    walkText = ("Go to %s, then: %s"):format(leg.from.name or "the start", leg.text)
  end
  text:SetText(walkText)
  sub:SetText((yards and (fmtYards(yards) .. " · ") or "") .. fmtTime(legsLeft) .. " to go")
end

local elapsedT = 0
function A.Init()
  if frame then return end
  build()
  frame:SetScript("OnUpdate", function(_, e)
    elapsedT = elapsedT + e
    if elapsedT < 0.05 then return end
    elapsedT = 0
    update()
  end)
  -- OnUpdate only runs while shown: a small watcher shows the arrow when a route appears
  Core.Register(function(event, route, why, kind)
    if event == "hold" then
      holdText = route -- the text comes as the first argument
      holdSub, holdKind = why, kind
      bobUntil = nil
      if holdText then frame:Show() end
      update()
      return
    end
    if event == "route" or event == "progress" then
      holdText = nil
      bobUntil = nil
      arrived:Hide()
      frame:Show()
      update()
    elseif event == "noroute" and why == "flying" then
      frame:Show()
      tex:Hide()
      text:SetText("Flying")
      sub:SetText("the route starts where you land")
    elseif event == "noroute" then
      frame:Show()
      tex:Hide()
      text:SetText("|cffff5555No route with your avoid settings|r")
      sub:SetText("")
    elseif event == "arrived" and holdText then
      update() -- quest navigation is waiting here: keep showing what to do
    elseif event == "arrived" then
      tex:Hide()
      arrived:Show()
      text:SetText("You have arrived")
      sub:SetText("")
      bobUntil = GetTime() + 3
      frame:Show()
    elseif event == "cleared" and not bobUntil and not holdText then
      frame:Hide()
    end
  end)
  -- after the arrow has shown or hidden itself: the quest item button follows it
  Core.Register(function(event)
    if event == "hold" or event == "route" or event == "questlist" or event == "cleared" or event == "arrived"
        or event == "progress" or event == "noroute" then
      A.UpdateUse()
    end
  end)
end

function A.huntShown() return hunt ~= nil and hunt:IsShown() end

---------------------------------------------------------------- the quest item button
-- A quest that wants an item from your bags used gets a button next to the arrow (icon, cooldown, charges); a click
-- uses the item. It is a secure button: the game lets addons change it only out of combat, so changes wait for the
-- end of combat (a button already shown keeps working). It is not attached to the arrow, or the arrow itself would
-- become locked in combat; it is placed beside it whenever it is updated.
local use, usePending
local USE_SIZE = 38

local function buildUse()
  use = CreateFrame("Button", "GPSForeverUseButton", UIParent, "SecureActionButtonTemplate")
  use:SetSize(USE_SIZE, USE_SIZE)
  use:SetFrameStrata("MEDIUM")
  use:RegisterForClicks("AnyUp", "AnyDown")
  use.icon = use:CreateTexture(nil, "ARTWORK")
  use.icon:SetAllPoints()
  use.cd = CreateFrame("Cooldown", nil, use, "CooldownFrameTemplate")
  use.cd:SetAllPoints()
  use.count = use:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
  use.count:SetPoint("BOTTOMRIGHT", -2, 2)
  use:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
  use:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.itemId and GameTooltip.SetItemByID then GameTooltip:SetItemByID(self.itemId) end
    GameTooltip:AddLine("GPS Forever: click to use it for your quest", 0.18, 0.55, 1.0)
    GameTooltip:Show()
  end)
  use:SetScript("OnLeave", function() GameTooltip:Hide() end)
  use:Hide()
  A.useButton = use
end

local function placeUse()
  use:ClearAllPoints()
  local ok = pcall(function()
    local r, _, cy = frame:GetRight(), frame:GetCenter()
    local k = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    use:SetPoint("LEFT", UIParent, "BOTTOMLEFT", r * k + 6, cy * k)
  end)
  if not ok then use:SetPoint("TOP", UIParent, "TOP", 70, -150) end
end

local function refreshUseLook(item)
  use.icon:SetTexture((C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(item.id)) or 134400)
  local okC, n = pcall(function() return C_Item.GetItemCount(item.id, false, true) end)
  use.count:SetText(okC and n and n > 1 and n or "")
  pcall(function()
    local start, dur, enable = C_Container.GetItemCooldown(item.id)
    if start and dur and dur > 0 and enable ~= 0 then use.cd:SetCooldown(start, dur) else use.cd:Clear() end
  end)
end

function A.UpdateUse()
  if not use then buildUse() end
  local QN = ns.QuestNav
  local item = QN and QN.UseItem and QN.UseItem()
  if item and use:IsShown() and use.itemId == item.id then refreshUseLook(item) end
  if InCombatLockdown and InCombatLockdown() then usePending = true return end
  usePending = false
  if item and frame and frame:IsShown() then
    if use.itemId ~= item.id then
      use:SetAttribute("type", "item")
      use:SetAttribute("item", "item:" .. item.id)
      use.itemId = item.id
    end
    refreshUseLook(item)
    placeUse()
    use:Show()
  else
    use:Hide()
  end
end

local useEvents = CreateFrame("Frame")
useEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
useEvents:RegisterEvent("BAG_UPDATE_DELAYED")
useEvents:RegisterEvent("BAG_UPDATE_COOLDOWN")
useEvents:SetScript("OnEvent", function() if frame then A.UpdateUse() end end)

function A.SetScale(s)
  GPSForeverDB.arrow.scale = s
  if frame then frame:SetScale(s) end
end

Core.OnLogin(A.Init)
