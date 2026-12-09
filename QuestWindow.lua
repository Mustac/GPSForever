-- GPS Forever: the quest goals window. What your quests still need — kill, loot, click, buy, hand in — with the
-- quest you are led to on top and the goal you are on highlighted. Click a line and the GPS leads you there.
-- Shown while quest navigation is on (Options switch "Quest goals window").
local _, ns = ...
local Core, QN = ns.Core, ns.QuestNav

local QW = {}
ns.QuestWindow = QW

local W, ROWH, MAXROWS = 290, 18, 32
local WHITE = "Interface\\Buttons\\WHITE8X8"
local BRONZE = { 0.82, 0.68, 0.45 }
local ICON = {
  kill = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8",
  loot = "Interface\\Icons\\INV_Misc_Bag_10",
  click = "Interface\\Cursor\\Interact",
  buy = "Interface\\Icons\\INV_Misc_Coin_02",
  turnin = "Interface\\GossipFrame\\ActiveQuestIcon",
  use = "Interface\\Icons\\INV_Misc_QuestionMark",
  event = "Interface\\GossipFrame\\AvailableQuestIcon",
}

local frame, rows, shown = nil, {}, {}
local useButtons = {}  -- [row index] = secure item button at the right end of a "Use X" line
local pending          -- a refresh asked for during combat: done when combat ends

local function inCombat() return InCombatLockdown and InCombatLockdown() end

local function Bevel(fr, edge, bg)
  if not fr.SetBackdrop then return end
  fr:SetBackdrop({ bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = edge or 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  local b = bg or { 0.05, 0.05, 0.06, 0.85 }
  fr:SetBackdropColor(b[1], b[2], b[3], b[4])
  fr:SetBackdropBorderColor(BRONZE[1], BRONZE[2], BRONZE[3], 1)
end

local function itemIcon(id)
  if not id then return nil end
  local ok, icon = pcall(function()
    if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
    if GetItemIcon then return GetItemIcon(id) end
  end)
  return ok and icon or nil
end

local function click(row)
  local d = row.data
  if not d then return end
  if d.isRegion then
    QN.TrackRegion(d.plain, not d.checked) -- the zone row: same as its tick
  elseif d.kind == "use" then
    return -- the item is used with the button by the GPS arrow (or from your bags)
  elseif GPSForeverDB and GPSForeverDB.quest.mode == "closest" then
    return -- Closest picks the nearest goal by itself: no picking by hand (9 Dec)
  elseif not d.isTitle then
    if not d.done then QN.Go(d.questId, d.goal) end
  elseif d.first ~= nil then
    QN.Go(d.questId, d.first) -- a quest title: its first unfinished goal
  end
end

-- drag the window by its header or any line too (asked 8 Dec "how do I move quest window": only the thin border
-- dragged it). A drag never counts as a click. Not in combat: the item buttons on it can't move along then.
local function dragStart() if frame and not inCombat() then frame:StartMoving(); frame.moving = true end end
local function dragStop()
  if not frame or not frame.moving then return end
  frame.moving = false
  frame:StopMovingOrSizing()
  local p, _, rp, x, y = frame:GetPoint()
  GPSForeverDB.ui.goals = { p, rp, x, y }
end
local function draggable(b)
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnDragStart", dragStart)
  b:SetScript("OnDragStop", dragStop)
end

local function Row(i)
  local r = rows[i]
  if r then return r end
  r = CreateFrame("Button", nil, frame)
  draggable(r)
  r:SetSize(W - 20, ROWH)
  r:SetPoint("TOPLEFT", 10, -30 - (i - 1) * ROWH)
  r.hl = r:CreateTexture(nil, "BACKGROUND")
  r.hl:SetTexture(WHITE)
  r.hl:SetAllPoints()
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(14, 14)
  r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.text:SetJustifyH("LEFT")
  r.text:SetPoint("RIGHT", -4, 0)
  r:SetScript("OnClick", click)
  r:SetScript("OnEnter", function(self)
    local d = self.data
    if not d or d.done then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(d.plain or "", 1, 1, 1)
    if d.isRegion then
      GameTooltip:AddLine(d.checked and "Click: untrack every quest in this zone" or "Click: track every quest in this zone", 0.18, 0.55, 1.0)
    elseif d.kind == "use" then
      GameTooltip:AddLine("Use it with the item button next to the GPS arrow, or from your bags", 0.18, 0.55, 1.0)
    else
      if GPSForeverDB and GPSForeverDB.quest.mode == "closest" then
        GameTooltip:AddLine("Closest leads to the nearest goal by itself", 0.55, 0.6, 0.65)
      else
        GameTooltip:AddLine("Click: lead me there", 0.18, 0.55, 1.0)
      end
    end
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rows[i] = r
  return r
end

local function build()
  frame = CreateFrame("Frame", "GPSForeverGoals", UIParent, "BackdropTemplate")
  QW.frame = frame
  frame:SetSize(W, 60)
  frame:SetFrameStrata("MEDIUM")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  draggable(frame)
  Bevel(frame, 14)
  local p = GPSForeverDB.ui.goals
  if type(p) == "table" and p[1] then frame:SetPoint(p[1], UIParent, p[2] or p[1], p[3] or 0, p[4] or 0)
  else frame:SetPoint("LEFT", UIParent, "LEFT", 20, 40) end
  -- the header: the mode (click for the next one; right-click in friend mode: the next group member)
  local head = CreateFrame("Button", nil, frame)
  head:SetPoint("TOPLEFT", 8, -6)
  head:SetSize(W - 44, 20)
  head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  draggable(head)
  local title = head:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("LEFT", 4, 0)
  title:SetJustifyH("LEFT")
  frame.title = title
  head:SetScript("OnClick", function(_, button) QW.ClickHeader(button) end)
  head:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Quest navigation", 1, 1, 1)
    GameTooltip:AddLine("Click: choose the mode, or a friend in your group to follow", 0.18, 0.55, 1.0)
    GameTooltip:AddLine("Drag: move the window", 0.18, 0.55, 1.0)
    GameTooltip:AddLine("Tracked: tick quests (or a whole zone) to track them", 0.8, 0.8, 0.8)
    GameTooltip:AddLine("Friend: their quests (Questie) and, if they run GPS Forever, the goal they are on now", 0.8, 0.8, 0.8)
    GameTooltip:Show()
  end)
  head:SetScript("OnLeave", function() GameTooltip:Hide() end)
  frame.head = head
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 0, 0)
  close:SetSize(24, 24)
  close:SetScript("OnClick", function()
    GPSForeverDB.quest.window = false
    Core.Notify("questmode")
  end)
  frame:Hide()
end

-- the quest item at the right end of a "Use X" line: a secure button (clicking it uses the item). Changed only out
-- of combat: QW.Refresh holds the whole window still during combat.
local function UseButton(i)
  local b = useButtons[i]
  if b then return b end
  b = CreateFrame("Button", nil, frame, "SecureActionButtonTemplate")
  b:SetSize(ROWH + 2, ROWH + 2)
  b:RegisterForClicks("AnyUp", "AnyDown")
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints()
  b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
  b.cd:SetAllPoints()
  b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
  b.count:SetPoint("BOTTOMRIGHT", 1, -1)
  b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.itemId and GameTooltip.SetItemByID then GameTooltip:SetItemByID(self.itemId) end
    GameTooltip:AddLine("Click to use it for your quest", 0.18, 0.55, 1.0)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  useButtons[i] = b
  return b
end

local function setUse(i, row, data)
  local b = UseButton(i)
  b:ClearAllPoints()
  b:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  if b.itemId ~= data.itemId then
    b:SetAttribute("type", "item")
    b:SetAttribute("item", "item:" .. data.itemId)
    b.itemId = data.itemId
  end
  b.icon:SetTexture(itemIcon(data.itemId) or ICON.use)
  local okC, n = pcall(function() return C_Item.GetItemCount(data.itemId, false, true) end)
  b.count:SetText(okC and n and n > 1 and n or "")
  pcall(function()
    local start, dur, enable = C_Container.GetItemCooldown(data.itemId)
    if start and dur and dur > 0 and enable ~= 0 then b.cd:SetCooldown(start, dur) else b.cd:Clear() end
  end)
  b:Show()
end

-- tracked mode: a tick in front of each zone (all its quests) and each quest title (track / untrack)
local boxes = {}
local function CheckBox(i)
  local b = boxes[i]
  if b then return b end
  b = CreateFrame("CheckButton", nil, rows[i], "UICheckButtonTemplate")
  b:SetSize(ROWH + 2, ROWH + 2)
  b:SetPoint("LEFT", rows[i], "LEFT", -2, 0)
  b:SetScript("OnClick", function(self)
    if self.gpsZone then QN.TrackRegion(self.gpsZone, not self.gpsOn)
    elseif self.questId then QN.ToggleTrack(self.questId) end
  end)
  boxes[i] = b
  return b
end

local function setRow(i, data)
  local r = Row(i)
  r.data = data
  r.icon:ClearAllPoints()
  r.text:ClearAllPoints()
  r.text:SetPoint("RIGHT", -4, 0)
  if boxes[i] then boxes[i]:Hide() end
  local c = Core.Style().color
  if data.isRegion then
    -- a zone of the quest log: its tick tracks or untracks all its quests
    r.icon:Hide()
    local b = CheckBox(i)
    b.gpsZone, b.questId, b.gpsOn = data.plain, false, data.checked and true or false
    b:ClearAllPoints()
    b:SetPoint("LEFT", r, "LEFT", -2, 0)
    b:SetChecked(data.checked and true or false)
    b:Show()
    r.text:SetFontObject(GameFontNormal)
    r.text:SetJustifyH("LEFT")
    r.text:ClearAllPoints()
    r.text:SetPoint("LEFT", b, "RIGHT", 2, 0)
    r.text:SetPoint("RIGHT", -4, 0)
    r.text:SetText(data.plain)
    r.text:SetTextColor(0.9, 0.9, 0.9)
    r.hl:SetVertexColor(1, 1, 1, 0.06)
  elseif data.isTitle then
    -- a quest title
    r.icon:Hide()
    r.text:SetFontObject(GameFontNormal)
    r.text:SetJustifyH("LEFT")
    r.text:SetPoint("LEFT", 2, 0)
    if data.tick then
      local b = CheckBox(i)
      b.questId, b.gpsZone = data.questId, false
      b:ClearAllPoints()
      b:SetPoint("LEFT", r, "LEFT", 10, 0)
      b:SetChecked(data.checked and true or false)
      b:Show()
      r.text:ClearAllPoints()
      r.text:SetPoint("LEFT", b, "RIGHT", 2, 0)
      r.text:SetPoint("RIGHT", -4, 0)
    end
    r.text:SetText(data.plain)
    if data.current then r.text:SetTextColor(c[1], c[2], c[3])
    elseif data.tick and not data.checked then r.text:SetTextColor(0.6, 0.6, 0.6)
    else r.text:SetTextColor(1, 0.82, 0) end
    r.hl:SetVertexColor(0, 0, 0, 0)
  elseif data.kind == "use" and data.itemId then
    -- the quest item: the clickable item at the right end, the text right-aligned next to it
    r.icon:Hide()
    r.text:SetFontObject(GameFontHighlightSmall)
    r.text:ClearAllPoints()
    r.text:SetPoint("LEFT", 12, 0)
    r.text:SetPoint("RIGHT", -(ROWH + 8), 0)
    r.text:SetJustifyH("RIGHT")
    r.text:SetText(data.plain)
    r.text:SetTextColor(1, 0.82, 0)
    r.hl:SetVertexColor(0, 0, 0, 0)
    setUse(i, r, data)
  else
    r.icon:SetPoint("LEFT", 12, 0)
    r.icon:SetTexture(itemIcon(data.itemId) or ICON[data.kind] or ICON.event)
    r.icon:Show()
    r.text:SetFontObject(GameFontHighlightSmall)
    r.text:SetJustifyH("LEFT")
    r.text:SetPoint("LEFT", r.icon, "RIGHT", 5, 0)
    r.text:SetText(data.plain)
    if data.done then
      r.text:SetTextColor(0.35, 0.85, 0.35)
      r.icon:SetDesaturated(true)
    else
      r.icon:SetDesaturated(false)
      if data.current then r.text:SetTextColor(1, 1, 1) else r.text:SetTextColor(0.78, 0.78, 0.78) end
    end
    if data.current then r.hl:SetVertexColor(c[1], c[2], c[3], 0.28) else r.hl:SetVertexColor(0, 0, 0, 0) end
  end
  r:Show()
end

function QW.Refresh()
  if not GPSForeverDB then return end
  if inCombat() then pending = true return end -- the item buttons can't change in combat: hold still
  pending = false
  if not frame then build() end
  local on = GPSForeverDB.quest.mode ~= "off" and GPSForeverDB.quest.window ~= false
  local list = on and QN.Lines() or {}
  local mode = GPSForeverDB.quest.mode
  frame.title:SetText("|cff2d8cffGPS|r  " .. QW.Header() .. "  |cff888888>|r")
  if #list == 0 and on and (mode == "friend" or mode == "tracked") then
    -- keep the window up so the mode can be switched; say why it is empty
    for _, r in ipairs(rows) do r:Hide() end
    for _, b in pairs(useButtons) do b:Hide() end
    shown = { { plain = mode == "friend" and "No quests shared by your group (they need Questie)"
      or "No quests to show", isTitle = true } }
    setRow(1, shown[1])
    frame:SetHeight(40 + ROWH)
    frame:Show()
    return
  end
  if #list == 0 then
    frame:Hide()
    for _, r in ipairs(rows) do r:Hide() end
    for _, b in pairs(useButtons) do b:Hide() end
    shown = {}
    return
  end
  shown = {}
  local tracked = mode == "tracked"
  -- tracked mode: a zone row before its quests, ticked when every quest in it is tracked
  local allOn = {}
  if tracked then
    for _, q in ipairs(list) do
      if allOn[q.region] == nil then allOn[q.region] = true end
      if not q.checked then allOn[q.region] = false end
    end
  end
  local lastRegion
  for _, q in ipairs(list) do
    local extra = (tracked and q.region ~= lastRegion) and 1 or 0
    if #shown + extra + 1 + #q.lines > MAXROWS and #shown > 0 then break end
    if extra == 1 then
      lastRegion = q.region
      shown[#shown + 1] = { plain = q.region or "", isRegion = true, checked = allOn[q.region] }
    end
    local first
    for _, l in ipairs(q.lines) do if not l.done and first == nil then first = l.goal end end
    shown[#shown + 1] = { questId = q.questId, plain = q.title or "", current = q.current, first = first, isTitle = true,
      tick = tracked, checked = q.checked }
    for _, l in ipairs(q.lines) do
      shown[#shown + 1] = { questId = q.questId, goal = l.goal, kind = l.kind, plain = l.text, done = l.done,
        current = l.current, itemId = l.itemId }
    end
  end
  for i, b in pairs(useButtons) do
    local d = shown[i]
    if not (d and d.kind == "use" and d.itemId) then b:Hide() end
  end
  for i, data in ipairs(shown) do setRow(i, data) end
  for i = #shown + 1, #rows do rows[i]:Hide(); rows[i].data = nil end
  frame:SetHeight(40 + #shown * ROWH)
  frame:Show()
end

-- for tests and /gps debug
function QW.Texts()
  local out = {}
  for i, d in ipairs(shown) do out[i] = d.plain end
  return out
end
function QW.IsCurrentRow(i) return shown[i] and shown[i].current and not shown[i].isTitle end
function QW.ClickRow(i) if rows[i] then click(rows[i]) end end
function QW.UseButton(i) return useButtons[i] end
function QW.CheckBox(i) return boxes[i] end
function QW.Row(i) return Row(i) end
function QW.Header()
  local d = GPSForeverDB and GPSForeverDB.quest
  if not d then return "" end
  if d.mode == "friend" then return "Following " .. tostring(d.friend or "nobody") end
  return "Quests: " .. (QN.MODE_NAME[d.mode] or d.mode)
end
function QW.ClickHeader(button)
  if inCombat() then return end
  if QW.menu and QW.menu:IsShown() then QW.menu:Hide() return end
  QW.OpenMenu()
end

---------------------------------------------------------------- the mode dropdown
-- Off, Closest, Tracked, This quest (when one was chosen from the tracker), then each group member to follow:
-- "Friend: Name", marked "GPS" when their GPS Forever shares the goal they are on, greyed when nothing is shared.
local menuItems, menuButtons = {}, {}

local function items()
  local out = {}
  for _, it in ipairs(QN.MenuItems()) do
    if it.kind == "mode" or it.kind == "friend" then
      local tag = ""
      if it.kind == "friend" then
        tag = it.desc:find("^GPS live") and "  |cff2d8cffGPS|r" or (it.grey and "  |cff888888(no quests shared)|r" or "")
      end
      out[#out + 1] = { label = it.label .. tag, func = it.func, checked = it.checked, grey = it.grey }
    end
  end
  return out
end

local function buildMenu()
  local m = CreateFrame("Frame", "GPSForeverGoalsMenu", frame, "BackdropTemplate")
  m:SetFrameStrata("DIALOG")
  m:SetClampedToScreen(true)
  Bevel(m, 12, { 0.03, 0.03, 0.04, 0.96 })
  m:EnableMouse(true)
  m:Hide()
  QW.menu = m
  return m
end

function QW.OpenMenu()
  if not frame then build() end
  local m = QW.menu or buildMenu()
  menuItems = items()
  local h = 8
  for i, it in ipairs(menuItems) do
    local b = menuButtons[i]
    if not b then
      b = CreateFrame("Button", nil, m)
      b:SetSize(W - 40, ROWH)
      b.hl = b:CreateTexture(nil, "HIGHLIGHT")
      b.hl:SetAllPoints()
      b.hl:SetColorTexture(0.18, 0.55, 1.0, 0.25)
      b.check = b:CreateTexture(nil, "ARTWORK")
      b.check:SetSize(14, 14)
      b.check:SetPoint("LEFT", 4, 0)
      b.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
      b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      b.text:SetPoint("LEFT", 22, 0)
      b.text:SetJustifyH("LEFT")
      b:SetScript("OnClick", function(self) QW.Choose(self.index) end)
      menuButtons[i] = b
    end
    b.index = i
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", m, "TOPLEFT", 8, -h)
    b.text:SetText(it.label)
    if it.grey then b.text:SetTextColor(0.55, 0.55, 0.55) else b.text:SetTextColor(1, 1, 1) end
    b.check:SetShown(it.checked and true or false)
    b:Show()
    h = h + ROWH
  end
  for i = #menuItems + 1, #menuButtons do menuButtons[i]:Hide() end
  m:SetSize(W - 24, h + 8)
  m:ClearAllPoints()
  m:SetPoint("TOPLEFT", frame.head, "BOTTOMLEFT", 0, -2)
  m:Show()
end

-- choose a dropdown entry: by its place in the list, or by the start of its label ("Pick", "Friend: Anna")
function QW.Choose(which)
  local it
  if type(which) == "number" then it = menuItems[which]
  else
    for _, x in ipairs(menuItems) do
      local plain = x.label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
      if plain == which or plain:sub(1, #which + 2) == which .. "  " then it = x break end
    end
  end
  if QW.menu then QW.menu:Hide() end
  if it then it.func() end
end

function QW.MenuLabels()
  local out = {}
  for i, it in ipairs(menuItems) do out[i] = (it.label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  return out
end

-- after combat: the refresh that waited
local regen = CreateFrame("Frame")
regen:RegisterEvent("PLAYER_REGEN_ENABLED")
regen:RegisterEvent("BAG_UPDATE_DELAYED")
regen:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_REGEN_ENABLED" and pending then QW.Refresh()
  elseif event == "BAG_UPDATE_DELAYED" and frame and frame:IsShown() then QW.Refresh() end
end)

local REFRESH = { questlist = true, questmode = true, hold = true, style = true }
Core.Register(function(event)
  if REFRESH[event] then QW.Refresh() end
end)
Core.OnLogin(function() C_Timer.After(3.5, QW.Refresh) end)
