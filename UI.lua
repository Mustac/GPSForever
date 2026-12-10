-- GPS Forever: the main window (/gps), its settings window and the launcher icon.
-- Layout (design canvas "GPS Forever – new window design"): header; "Lead me to" dropdown (your quests and friends
-- in your group); next-goal card (goal, progress bar, distance, arrival, progress); route steps; "Travel by" chips;
-- Settings / Stop navigation. Dark panel, thin bronze edge, the line colour for anything active.
local _, ns = ...
local Core, Arrow, Geo, Follow, Pos = ns.Core, ns.Arrow, ns.Geo, ns.Follow, ns.Pos

local UI = { toggles = {}, rowsShown = 0 }
ns.UI = UI

local DIR = "Interface\\AddOns\\GPSForever\\"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"
local W, PAD = 460, 16
local IW = W - 2 * PAD -- inner width
local MAXROWS = 8

-- colours
local BRONZE = { 0.54, 0.44, 0.26 }
local GOLD = { 0.90, 0.77, 0.48 }
local PANEL = { 0.059, 0.071, 0.086, 0.97 }
local CARD = { 0.082, 0.102, 0.129, 1 }
local CARD_EDGE = { 0.17, 0.19, 0.23 }
local FIELD = { 0.09, 0.106, 0.129, 1 }
local DARK = { 0.13, 0.157, 0.192 }
local MUTED = { 0.62, 0.66, 0.71 }
local LABEL = { 0.56, 0.60, 0.66 }
local TEXT = { 0.91, 0.93, 0.95 }
local RED = { 1.0, 0.60, 0.60 }

-- glyphs: Glyphs.tga, 4x4 cells (tools/render_glyphs.py)
local G = { walk = 0, flight = 1, boat = 2, zeppelin = 3, tram = 4, lift = 5, portal = 6, hearth = 7, teleport = 8,
  gear = 9, close = 10, minus = 11, chevron = 12, check = 13, stop = 14, disc = 15 }
local MODE_GLYPH = { walk = G.walk, flight = G.flight, boat = G.boat, zeppelin = G.zeppelin, tram = G.tram,
  lift = G.lift, portal = G.portal, hearth = G.hearth, teleport = G.teleport }
local MODE_WORD = {
  walk = "Walk", flight = "Fly", boat = "Boat", zeppelin = "Zeppelin", tram = "Tram", lift = "Lift",
  portal = "Portal", hearth = "Hearth", teleport = "Teleport",
}
local AVOIDS = {
  { key = "flight", label = "Flights", glyph = G.flight }, { key = "boat", label = "Boats", glyph = G.boat },
  { key = "tram", label = "Tram", glyph = G.tram }, { key = "hearth", label = "Hearth", glyph = G.hearth },
  { key = "teleport", label = "Teleports", glyph = G.teleport },
}

local win, menu, launcher
local rows, menuRows = {}, {}

---------------------------------------------------------------------------
-- small pieces
---------------------------------------------------------------------------
local function accent() return Core.Style().color end

-- our windows close on Esc from a hook after the game's own pass, never from UISpecialFrames: an addon's names on that
-- list make the rest of the game's closing run as the addon's (tainted), and the world map then would not close with
-- Esc or M (9 Dec; OpenMap's Core.lua documents the same). Hiding our own plain frames there is harmless.
local escFrames = {}
local function closeOnEsc(name)
  if #escFrames == 0 and type(CloseSpecialWindows) == "function" then
    hooksecurefunc("CloseSpecialWindows", function()
      for _, n in ipairs(escFrames) do
        local f = _G[n]
        if f and f.IsShown and f:IsShown() then f:Hide() end
      end
    end)
  end
  escFrames[#escFrames + 1] = name
end

local function Glyph(parent, i, size, layer)
  local t = parent:CreateTexture(nil, layer or "ARTWORK")
  t:SetTexture(DIR .. "Glyphs")
  local c, r = i % 4, math.floor(i / 4)
  t:SetTexCoord(c / 4, (c + 1) / 4, r / 4, (r + 1) / 4)
  t:SetSize(size, size)
  return t
end

local function SetGlyph(t, i)
  local c, r = i % 4, math.floor(i / 4)
  t:SetTexCoord(c / 4, (c + 1) / 4, r / 4, (r + 1) / 4)
end

-- a rounded box: the game's tooltip border, tinted
local function Box(fr, bg, edge, size)
  if not fr.SetBackdrop then return end
  fr:SetBackdrop({ bgFile = WHITE, edgeFile = EDGE, edgeSize = size or 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  fr:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 1)
  fr:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4] or 1)
end

-- the panel look of the family (Catch & Profit / AoE Spots): dark, thin bronze edge
local function Bevel(fr, edge, bg)
  if not fr.SetBackdrop then return end
  fr:SetBackdrop({ bgFile = WHITE, edgeFile = EDGE, edgeSize = edge or 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  local b = bg or PANEL
  fr:SetBackdropColor(b[1], b[2], b[3], b[4])
  fr:SetBackdropBorderColor(BRONZE[1] * 1.5, BRONZE[2] * 1.5, BRONZE[3] * 1.5, 1)
end

local function Text(parent, font, color, justify)
  local f = parent:CreateFontString(nil, "OVERLAY", font)
  if color then f:SetTextColor(color[1], color[2], color[3]) end
  f:SetJustifyH(justify or "LEFT")
  f:SetWordWrap(false)
  return f
end

local function Label(parent, text)
  local f = Text(parent, "GameFontNormalSmall", LABEL)
  f:SetText(text:upper())
  return f
end

local function Tip(b, title, ...)
  local lines = { ... }
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(type(title) == "function" and title() or title, 1, 1, 1)
    for _, l in ipairs(lines) do
      GameTooltip:AddLine(type(l) == "function" and l() or l, 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- a flat dark button with text (and an optional glyph in front)
local function Button(parent, text, w, h, glyph, colors)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w or 120, h or 30)
  colors = colors or {}
  Box(b, colors.bg or FIELD, colors.edge or CARD_EDGE, 10)
  local fs = Text(b, "GameFontHighlightSmall", colors.text or TEXT, "CENTER")
  b:SetFontString(fs)
  b.fs = fs
  fs:ClearAllPoints()
  if glyph then
    b.glyph = Glyph(b, glyph, 14)
    local tc = colors.text or TEXT
    b.glyph:SetVertexColor(tc[1], tc[2], tc[3])
    fs:SetPoint("CENTER", 9, 0)
    b.glyph:SetPoint("RIGHT", fs, "LEFT", -7, 0)
  else
    fs:SetPoint("CENTER")
  end
  b:SetText(text or "")
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetTexture(WHITE)
  hl:SetPoint("TOPLEFT", 3, -3)
  hl:SetPoint("BOTTOMRIGHT", -3, 3)
  hl:SetVertexColor(1, 1, 1, 0.05)
  return b
end

local function IconButton(parent, glyph)
  local b = Button(parent, "", 28, 28)
  b.icon = Glyph(b, glyph, 12)
  b.icon:SetPoint("CENTER")
  b.icon:SetVertexColor(MUTED[1], MUTED[2], MUTED[3])
  return b
end

local function Disc(parent, size, layer)
  local t = Glyph(parent, G.disc, size, layer or "BORDER")
  return t
end

---------------------------------------------------------------------------
-- what the window shows
---------------------------------------------------------------------------
local function secondsLeft()
  local route, state = Core.route, Core.state
  if not route or not state then return nil end
  local left = 0
  for i = state.leg, #route.legs do left = left + (route.legs[i].secs or 0) end
  return left
end

local function zoneName(map)
  if not map or not C_Map or not C_Map.GetMapInfo then return nil end
  local ok, info = pcall(C_Map.GetMapInfo, map)
  return ok and info and info.name or nil
end

local function goalInfo()
  local d = Core.dest
  if not d then return nil end
  local QN = ns.QuestNav
  local qd = GPSForeverDB.quest
  local info = { title = d.label or d.name or "Your pin", quest = "", tag = "Your pin" }
  if d.source == "quest" then
    info.tag = qd.mode == "friend" and ((qd.friend or "Friend") .. "'s goal") or "Next goal"
    local cur = QN and QN.Current and QN.Current()
    if cur and QN.Lines then
      for _, q in ipairs(QN.Lines()) do
        if q.questId == cur.questId then info.quest = q.title or "" end
      end
    end
    local have, need = (d.label or ""):match("%((%d+)/(%d+)%)%s*$")
    if have then
      info.count = have .. " / " .. need
      info.title = d.label:gsub("%s*%(%d+/%d+%)%s*$", "")
    end
  end
  return info
end

---------------------------------------------------------------------------
-- route rows
---------------------------------------------------------------------------
local function Row(i)
  local r = rows[i]
  if r then return r end
  r = CreateFrame("Button", nil, win)
  r:SetSize(IW, 42)
  r:RegisterForClicks("RightButtonUp")
  r.bg = r:CreateTexture(nil, "BACKGROUND")
  r.bg:SetTexture(WHITE)
  r.bg:SetAllPoints()
  r.disc = Disc(r, 30)
  r.disc:SetPoint("LEFT", 8, 0)
  r.icon = Glyph(r, G.walk, 16)
  r.icon:SetPoint("CENTER", r.disc, "CENTER")
  r.title = Text(r, "GameFontHighlight", TEXT)
  r.title:SetPoint("TOPLEFT", 48, -6)
  r.title:SetWidth(IW - 120)
  r.detail = Text(r, "GameFontHighlightSmall", MUTED)
  r.detail:SetPoint("TOPLEFT", r.title, "BOTTOMLEFT", 0, -2)
  r.detail:SetWidth(IW - 120)
  r.time = Text(r, "GameFontNormal", { 0.78, 0.81, 0.84 }, "RIGHT")
  r.time:SetPoint("RIGHT", -10, 0)
  r:SetScript("OnClick", function(self)
    if self.leg and self.leg.mode == "walk" then SlashCmdList.GPSFOREVER("forget") end
  end)
  r:SetScript("OnEnter", function(self)
    if not self.leg then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(self.leg.text, 1, 1, 1)
    if self.leg.mode == "walk" then
      GameTooltip:AddLine("|cff9d9d9dRight-click:|r forget learned roads where you stand", 1, 1, 1)
    end
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rows[i] = r
  return r
end

---------------------------------------------------------------------------
-- the "Lead me to" dropdown
---------------------------------------------------------------------------
local function MenuRow(i)
  local r = menuRows[i]
  if r then return r end
  r = CreateFrame("Button", nil, menu)
  r:SetWidth(IW - 16)
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetTexture(WHITE)
  hl:SetAllPoints()
  hl:SetVertexColor(1, 1, 1, 0.05)
  r.sel = r:CreateTexture(nil, "BACKGROUND")
  r.sel:SetTexture(WHITE)
  r.sel:SetAllPoints()
  r.disc = Disc(r, 28)
  r.disc:SetPoint("LEFT", 8, 0)
  r.badge = Text(r, "GameFontNormal", TEXT, "CENTER")
  r.badge:SetPoint("CENTER", r.disc, "CENTER", 0, 0)
  r.title = Text(r, "GameFontHighlight", TEXT)
  r.title:SetPoint("TOPLEFT", 46, -6)
  r.dot = Disc(r, 8, "ARTWORK")
  r.desc = Text(r, "GameFontHighlightSmall", MUTED)
  r.desc:SetWidth(IW - 100)
  r.check = Glyph(r, G.check, 14)
  r.check:SetPoint("RIGHT", -10, 0)
  r.section = Text(r, "GameFontNormalSmall", LABEL)
  r.section:SetPoint("BOTTOMLEFT", 8, 4)
  r.hint = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.hint:SetPoint("TOPLEFT", 8, -4)
  r.hint:SetWidth(IW - 32)
  r.hint:SetJustifyH("LEFT")
  r.hint:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
  r:SetScript("OnClick", function(self)
    if self.item and self.item.func then
      menu:Hide()
      self.item.func()
      UI.Refresh()
    end
  end)
  menuRows[i] = r
  return r
end

local function fillMenu()
  local items = ns.QuestNav and ns.QuestNav.MenuItems and ns.QuestNav.MenuItems() or {}
  local c = accent()
  local y, first = 8, true
  UI.menuItems = items
  for i, it in ipairs(items) do
    local r = MenuRow(i)
    r.item = it
    r:ClearAllPoints()
    local kind = it.kind
    r.disc:SetShown(kind == "mode" or kind == "friend")
    r.badge:SetShown(kind == "mode" or kind == "friend")
    r.title:SetShown(kind == "mode" or kind == "friend")
    r.desc:SetShown(kind == "mode" or kind == "friend")
    r.dot:SetShown(kind == "friend")
    r.check:SetShown(it.checked and true or false)
    r.check:SetVertexColor(c[1], c[2], c[3])
    r.section:SetShown(kind == "section")
    r.hint:SetShown(kind == "hint")
    r.sel:SetVertexColor(c[1], c[2], c[3], it.checked and 0.12 or 0)
    r:EnableMouse(kind == "mode" or kind == "friend")
    local h
    if kind == "section" then
      h = first and 22 or 32
      first = false
      r.section:SetText((it.label or ""):upper())
    elseif kind == "hint" then
      r.hint:SetText(it.label or "")
      h = math.max(22, (r.hint:GetStringHeight() or 12) + 12)
    else
      h = kind == "friend" and 46 or 42
      r.title:SetText(kind == "friend" and it.name or it.label)
      r.desc:SetText(it.desc or "")
      r.badge:SetText(it.badge or "")
      r.desc:ClearAllPoints()
      if kind == "friend" then
        local dc = it.dot or MUTED
        r.dot:SetVertexColor(dc[1], dc[2], dc[3])
        r.dot:ClearAllPoints()
        r.dot:SetPoint("TOPLEFT", r.title, "BOTTOMLEFT", 0, -6)
        r.desc:SetPoint("LEFT", r.dot, "RIGHT", 5, 0)
        r.disc:SetVertexColor(dc[1] * 0.8 + 0.15, dc[2] * 0.8 + 0.15, dc[3] * 0.8 + 0.15)
        r.badge:SetTextColor(0.06, 0.07, 0.09)
        local t = it.grey and LABEL or TEXT
        r.title:SetTextColor(t[1], t[2], t[3])
      else
        r.desc:SetPoint("TOPLEFT", r.title, "BOTTOMLEFT", 0, -2)
        r.disc:SetVertexColor(DARK[1], DARK[2], DARK[3])
        r.badge:SetTextColor(0.81, 0.89, 1.0)
        r.title:SetTextColor(TEXT[1], TEXT[2], TEXT[3])
      end
    end
    r:SetHeight(h)
    r:SetPoint("TOPLEFT", menu, "TOPLEFT", 8, -y)
    r:Show()
    y = y + h
  end
  for i = #items + 1, #menuRows do menuRows[i]:Hide() end
  menu:SetHeight(y + 8)
end

function UI.OpenMenu()
  if not win then return end
  fillMenu()
  menu:Show()
  UI.Refresh()
end

-- choose a dropdown entry by its label ("Closest", "Friend: Anna")
function UI.Choose(label)
  for _, it in ipairs(UI.menuItems or {}) do
    if it.label == label and it.func then
      if menu then menu:Hide() end
      it.func()
      UI.Refresh()
      return true
    end
  end
  return false
end

---------------------------------------------------------------------------
-- refresh
---------------------------------------------------------------------------
local function paintChips()
  local c = accent()
  local x, y = 0, 0
  for _, a in ipairs(AVOIDS) do
    local b = UI.toggles[a.key]
    if b then
      local on = not GPSForeverDB.avoid[a.key]
      if on then
        Box(b, { c[1], c[2], c[3], 0.16 }, { c[1], c[2], c[3], 0.9 }, 10)
        b.fs:SetTextColor(0.81, 0.89, 1.0)
        b.glyph:SetVertexColor(0.81, 0.89, 1.0)
      else
        Box(b, { 0, 0, 0, 0 }, { 0.23, 0.25, 0.30 }, 10)
        b.fs:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
        b.glyph:SetVertexColor(0.35, 0.38, 0.43)
      end
      local w = math.max(60, math.floor((b.fs:GetStringWidth() or 40) + 44))
      if x + w > IW then x, y = 0, y + 36 end
      b:SetWidth(w)
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", win.chips, "TOPLEFT", x, -y)
      x = x + w + 8
    end
  end
  win.chips:SetHeight(y + 30)
end

function UI.Refresh()
  if not win or not win:IsShown() then return end
  local c = accent()
  local route, state, d = Core.route, Core.state, Core.dest
  local qd = GPSForeverDB.quest
  local QN = ns.QuestNav

  -- header line
  local left = secondsLeft()
  local where = d and (zoneName(d.map) or d.name) or nil
  if qd.mode == "friend" and d and d.source == "quest" then where = "With " .. tostring(qd.friend) end
  win.sub:SetText(left and (where and (where .. " · ") or "") .. Arrow.FormatTime(left) .. " to go"
    or (d and (UnitOnTaxi("player") and "Flying · the route starts where you land" or "No route with your travel settings")
      or "No destination"))

  -- dropdown
  local friend = qd.mode == "friend"
  win.dd.badge:SetText(friend and tostring(qd.friend or "?"):sub(1, 1) or ({ off = "-", closest = "C", tracked = "T",
    quest = "Q", objective = "Q" })[qd.mode] or "?")
  if friend then win.dd.disc:SetVertexColor(0.23, 0.66, 0.42) else win.dd.disc:SetVertexColor(c[1], c[2], c[3]) end
  if friend then
    win.dd.title:SetText("Following " .. tostring(qd.friend or "nobody"))
    local live = ns.Sync and ns.Sync.HasGPS(qd.friend)
    win.dd.desc:SetText(live and ("GPS live · going where " .. qd.friend .. " goes") or "Their quests, nearest first")
  else
    win.dd.title:SetText(qd.mode == "off" and "Your pin" or ("Quests · " .. (QN and QN.MODE_NAME[qd.mode] or qd.mode)))
    win.dd.desc:SetText(qd.mode == "off" and "Middle-click the world map to set one" or
      ({ closest = "The nearest goal of any quest", tracked = "The quests you track",
        quest = "The quest you chose", objective = "The goal you chose" })[qd.mode] or "")
  end
  local open = menu and menu:IsShown()
  local e = open and c or CARD_EDGE
  win.dd:SetBackdropBorderColor(e[1], e[2], e[3], 1)
  UI.questButton = win.dd

  -- goal card
  local g = goalInfo()
  local card = win.card
  if g then
    card.tag:SetText(g.tag:upper())
    card.quest:SetText(g.quest or "")
    card.title:SetText(g.title)
    card.bar:Show(); card.barBg:Show()
    local frac = (left and route and route.total > 0) and (1 - left / route.total) or 0
    card.bar:SetWidth(math.max(1, (IW - 24) * math.max(0, math.min(1, frac))))
    card.bar:SetVertexColor(c[1], c[2], c[3])
    local pos = Pos.Player()
    local dist = pos and pos.inst == d.inst and Geo.Dist(pos.x, pos.y, d.x, d.y)
    card.m1:SetText(dist and ("%d yd"):format(dist) or "–")
    card.m2:SetText(left and Arrow.FormatTime(left) or "–")
    if g.count then
      card.m3:SetText(g.count); card.l3:SetText("Progress")
    else
      local n = route and #route.legs or 0
      card.m3:SetText(n > 0 and (("%d of %d"):format(state and state.leg or 1, n)) or "–"); card.l3:SetText("Step")
    end
    for _, f in ipairs(card.metrics) do f:Show() end
    card.empty:Hide()
    card:SetHeight(116)
  else
    card.tag:SetText("NO DESTINATION")
    card.quest:SetText("")
    card.title:SetText("Middle-click the world map to set a pin")
    card.bar:Hide(); card.barBg:Hide()
    for _, f in ipairs(card.metrics) do f:Hide() end
    card.empty:Show()
    card:SetHeight(86)
  end
  card.tagBox:SetWidth((card.tag:GetStringWidth() or 60) + 16)
  card.tagBox:SetBackdropColor(c[1], c[2], c[3], 0.16)
  card.tagBox:SetBackdropBorderColor(c[1], c[2], c[3], 0.5)

  -- route
  local y = 82 + 48 + 14 + card:GetHeight() + 16
  local mini = GPSForeverDB.ui.mini
  local n = 0
  if not mini and route then
    win.routeLabel:ClearAllPoints()
    win.routeLabel:SetPoint("TOPLEFT", PAD, -y)
    win.routeSum:ClearAllPoints()
    win.routeSum:SetPoint("TOPRIGHT", -PAD, -y)
    win.routeSum:SetText(("%d step%s · %s"):format(#route.legs, #route.legs == 1 and "" or "s", Arrow.FormatTime(route.total)))
    win.routeLabel:Show(); win.routeSum:Show()
    y = y + 18
    for i, leg in ipairs(route.legs) do
      if n >= MAXROWS then break end
      n = n + 1
      local r = Row(n)
      r.leg = leg
      local current = state and i == state.leg
      local done = state and i < state.leg
      r:ClearAllPoints()
      r:SetPoint("TOPLEFT", PAD, -y)
      y = y + 46
      r.title:SetText(leg.text)
      local to = leg.to and leg.to.name
      r.detail:SetText((MODE_WORD[leg.mode] or leg.mode) .. (to and (" · " .. to) or ""))
      r.time:SetText(Arrow.FormatTime(leg.secs))
      SetGlyph(r.icon, MODE_GLYPH[leg.mode] or G.walk)
      r.bg:SetVertexColor(c[1], c[2], c[3], current and 0.13 or 0)
      if current then
        r.disc:SetVertexColor(c[1], c[2], c[3])
        r.icon:SetVertexColor(1, 1, 1)
      else
        r.disc:SetVertexColor(DARK[1], DARK[2], DARK[3])
        if leg.mode == "flight" then r.icon:SetVertexColor(0.94, 0.78, 0.37) else r.icon:SetVertexColor(0.5, 0.71, 1.0) end
      end
      r:SetAlpha(done and 0.5 or 1)
      r:Show()
    end
    y = y + 6
  else
    win.routeLabel:Hide(); win.routeSum:Hide()
  end
  for i = n + 1, #rows do rows[i]:Hide(); rows[i].leg = nil end
  UI.rowsShown = n

  -- travel by + footer
  win.travelLabel:SetShown(not mini)
  win.chips:SetShown(not mini)
  win.settings:SetShown(not mini)
  win.stop:SetShown(not mini)
  if not mini then
    win.travelLabel:ClearAllPoints()
    win.travelLabel:SetPoint("TOPLEFT", PAD, -y)
    y = y + 18
    paintChips()
    win.chips:ClearAllPoints()
    win.chips:SetPoint("TOPLEFT", PAD, -y)
    y = y + win.chips:GetHeight() + 14
    win.settings:ClearAllPoints()
    win.settings:SetPoint("TOPLEFT", PAD, -y)
    win.stop:ClearAllPoints()
    win.stop:SetPoint("TOPRIGHT", -PAD, -y)
    y = y + 36
  end
  win:SetHeight(y + PAD)
  SetGlyph(win.min.icon, mini and G.chevron or G.minus)
end

---------------------------------------------------------------------------
-- build
---------------------------------------------------------------------------
local function build()
  win = CreateFrame("Frame", "GPSForeverWindow", UIParent, "BackdropTemplate")
  win:SetSize(W, 400)
  win:SetFrameStrata("HIGH")
  win:SetClampedToScreen(true)
  win:SetMovable(true)
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    GPSForeverDB.ui.point = { p, rp, x, y }
  end)
  win:SetScript("OnHide", function() if menu then menu:Hide() end end)
  Bevel(win, 14)
  closeOnEsc("GPSForeverWindow")
  local p = GPSForeverDB.ui.point
  if p then win:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else win:SetPoint("CENTER", 260, 60) end

  -- header
  local icon = win:CreateTexture(nil, "ARTWORK")
  icon:SetTexture(DIR .. "Icon")
  icon:SetSize(38, 38)
  icon:SetPoint("TOPLEFT", PAD, -PAD)
  local title = Text(win, "GameFontNormalLarge", GOLD)
  title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, -2)
  title:SetText("GPS Forever")
  win.sub = Text(win, "GameFontHighlightSmall", MUTED)
  win.sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
  win.sub:SetWidth(IW - 130)
  local close = IconButton(win, G.close)
  close:SetPoint("TOPRIGHT", -PAD, -PAD - 4)
  close:SetScript("OnClick", function() win:Hide() end)
  Tip(close, "Close", "The route keeps going; open again with the icon or /gps")
  local min = IconButton(win, G.minus)
  min:SetPoint("RIGHT", close, "LEFT", -6, 0)
  min:SetScript("OnClick", function()
    GPSForeverDB.ui.mini = not GPSForeverDB.ui.mini
    UI.Refresh()
  end)
  Tip(min, function() return GPSForeverDB.ui.mini and "Show everything" or "Small" end,
    "Small: only where you are going")
  win.min = min

  -- "Lead me to"
  local lead = Label(win, "Lead me to")
  lead:SetPoint("TOPLEFT", PAD, -66)
  local dd = CreateFrame("Button", nil, win, "BackdropTemplate")
  dd:SetSize(IW, 48)
  dd:SetPoint("TOPLEFT", PAD, -82)
  Box(dd, FIELD, CARD_EDGE, 12)
  dd.disc = Disc(dd, 30)
  dd.disc:SetPoint("LEFT", 12, 0)
  dd.badge = Text(dd, "GameFontNormal", { 1, 1, 1 }, "CENTER")
  dd.badge:SetPoint("CENTER", dd.disc, "CENTER")
  dd.title = Text(dd, "GameFontHighlight", TEXT)
  dd.title:SetPoint("TOPLEFT", 54, -9)
  dd.title:SetWidth(IW - 100)
  dd.desc = Text(dd, "GameFontHighlightSmall", MUTED)
  dd.desc:SetPoint("TOPLEFT", dd.title, "BOTTOMLEFT", 0, -3)
  dd.desc:SetWidth(IW - 100)
  local chev = Glyph(dd, G.chevron, 14)
  chev:SetPoint("RIGHT", -14, 0)
  chev:SetVertexColor(MUTED[1], MUTED[2], MUTED[3])
  local hl = dd:CreateTexture(nil, "HIGHLIGHT")
  hl:SetTexture(WHITE)
  hl:SetPoint("TOPLEFT", 3, -3)
  hl:SetPoint("BOTTOMRIGHT", -3, 3)
  hl:SetVertexColor(1, 1, 1, 0.04)
  dd:SetScript("OnClick", function()
    if menu:IsShown() then menu:Hide(); UI.Refresh() else UI.OpenMenu() end
  end)
  win.dd = dd
  UI.dropdown = dd

  menu = CreateFrame("Frame", "GPSForeverLeadMenu", win, "BackdropTemplate")
  menu:SetFrameStrata("DIALOG")
  menu:SetWidth(IW)
  menu:SetPoint("TOPLEFT", dd, "BOTTOMLEFT", 0, -6)
  Box(menu, { 0.086, 0.10, 0.125, 0.98 }, { 0.23, 0.25, 0.30 }, 12)
  menu:EnableMouse(true)
  menu:Hide()
  UI.menu = menu

  -- the goal card
  local card = CreateFrame("Frame", nil, win, "BackdropTemplate")
  card:SetSize(IW, 116)
  card:SetPoint("TOPLEFT", PAD, -144)
  Box(card, CARD, CARD_EDGE, 12)
  card.tagBox = CreateFrame("Frame", nil, card, "BackdropTemplate")
  card.tagBox:SetPoint("TOPLEFT", 12, -12)
  card.tagBox:SetHeight(20)
  Box(card.tagBox, { 0.18, 0.55, 1, 0.16 }, { 0.18, 0.55, 1, 0.5 }, 8)
  card.tag = Text(card.tagBox, "GameFontNormalSmall", { 0.5, 0.71, 1.0 }, "CENTER")
  card.tag:SetPoint("CENTER")
  card.quest = Text(card, "GameFontHighlightSmall", MUTED, "RIGHT")
  card.quest:SetPoint("TOPRIGHT", -14, -16)
  card.quest:SetWidth(IW / 2)
  card.title = Text(card, "GameFontNormalLarge", TEXT)
  card.title:SetPoint("TOPLEFT", 12, -40)
  card.title:SetWidth(IW - 24)
  card.barBg = card:CreateTexture(nil, "ARTWORK")
  card.barBg:SetTexture(WHITE)
  card.barBg:SetVertexColor(DARK[1], DARK[2], DARK[3])
  card.barBg:SetPoint("TOPLEFT", 12, -66)
  card.barBg:SetSize(IW - 24, 6)
  card.bar = card:CreateTexture(nil, "OVERLAY")
  card.bar:SetTexture(WHITE)
  card.bar:SetPoint("TOPLEFT", card.barBg, "TOPLEFT")
  card.bar:SetHeight(6)
  card.metrics = {}
  local colW = (IW - 24) / 3
  local function metric(i, label)
    local v = Text(card, "GameFontHighlightLarge", TEXT)
    v:SetPoint("TOPLEFT", 12 + (i - 1) * colW, -80)
    local l = Text(card, "GameFontHighlightSmall", MUTED)
    l:SetPoint("TOPLEFT", v, "BOTTOMLEFT", 0, -2)
    l:SetText(label)
    card.metrics[#card.metrics + 1] = v
    card.metrics[#card.metrics + 1] = l
    return v, l
  end
  card.m1 = metric(1, "Distance")
  card.m2 = metric(2, "Arrival")
  card.m3, card.l3 = metric(3, "Progress")
  card.empty = Text(card, "GameFontHighlightSmall", MUTED)
  card.empty:SetPoint("TOPLEFT", 12, -64)
  card.empty:SetText("…or choose quests or a friend above")
  win.card = card

  -- route
  win.routeLabel = Label(win, "Route")
  win.routeSum = Text(win, "GameFontHighlightSmall", MUTED, "RIGHT")

  -- travel by
  win.travelLabel = Label(win, "Travel by")
  win.chips = CreateFrame("Frame", nil, win)
  win.chips:SetSize(IW, 30)
  for _, a in ipairs(AVOIDS) do
    local b = Button(win.chips, a.label, 90, 30, a.glyph)
    b:SetScript("OnClick", function()
      Core.ToggleAvoid(a.key)
      UI.Refresh()
    end)
    Tip(b, a.label, function()
      return GPSForeverDB.avoid[a.key] and "Avoided: click to allow" or "Allowed: click to avoid"
    end)
    UI.toggles[a.key] = b
  end

  -- footer
  win.settings = Button(win, "Settings", (IW - 10) / 2, 36, G.gear)
  win.settings:SetScript("OnClick", function() UI.ToggleOptions() end)
  win.stop = Button(win, "Stop navigation", (IW - 10) / 2, 36, G.stop,
    { bg = { 0.114, 0.078, 0.086, 1 }, edge = { 0.48, 0.20, 0.20 }, text = RED })
  win.stop:SetScript("OnClick", function() Core.Stop(); UI.Refresh() end)
  Tip(win.stop, "Stop navigation", "Removes your pin and turns quest navigation off")
  win:Hide()
end

---------------------------------------------------------------------------
-- settings: the line, quest helpers, your pin
---------------------------------------------------------------------------
local STYLE_NAME = { solid = "Solid", dashed = "Dashed", dotted = "Dotted" }
local PRESETS = {
  { "Blue", 0.18, 0.55, 1.0 }, { "Green", 0.30, 0.85, 0.35 }, { "Yellow", 1.0, 0.85, 0.15 },
  { "Red", 1.0, 0.25, 0.25 }, { "Purple", 0.70, 0.40, 1.0 }, { "White", 1.0, 1.0, 1.0 },
}
local MAP_WIDTHS = { 3, 6, 9 }
local MINI_WIDTHS = { 1, 2, 3 }
local WIDTH_NAME = { [3] = "Thin", [6] = "Normal", [9] = "Thick", [1] = "Thin", [2] = "Normal" }
local OW = 340 -- settings width

local function nextIn(list, v)
  for i, x in ipairs(list) do if x == v then return list[i % #list + 1] end end
  return list[1]
end

local opt
local capturing -- the map key row waits for a key
local function onOff(b) return b and "|cff7fd3a0On|r" or "|cff8b95a3Off|r" end
local function paintOptions()
  if not opt then return end
  local o = Core.Style()
  opt.mapStyle:SetText("Map line:  " .. STYLE_NAME[o.style])
  opt.mapWidth:SetText("Map width:  " .. (WIDTH_NAME[o.width] or o.width))
  opt.miniStyle:SetText("Minimap line:  " .. STYLE_NAME[o.miniStyle])
  opt.miniWidth:SetText("Minimap width:  " .. (WIDTH_NAME[o.miniWidth] or o.miniWidth))
  opt.swatch.tex:SetVertexColor(o.color[1], o.color[2], o.color[3], 1)
  opt.arrowStraight:SetText("Line and arrow:  " .. (GPSForeverDB.arrow.straight == false and "|cff8b95a3Along the road|r"
    or "|cff7fd3a0Straight to the goal|r"))
  opt.terrain:SetText("Go round cliffs (test):  " .. onOff(GPSForeverDB.terrain))
  opt.marks:SetText("Arrows over quest targets:  " .. onOff(GPSForeverDB.quest.marks))
  opt.goals:SetText("Quest goals window:  " .. onOff(GPSForeverDB.quest.window ~= false))
  local p = GPSForeverDB.pin
  local function mins(m) return (m or 0) > 0 and Core.MinutesText(m) or "Never" end
  opt.pinArrive:SetText("Remove my pin when I arrive:  " .. onOff(p.arrive ~= false))
  opt.pinOffline:SetText("Remove it after logged off:  " .. mins(p.offline))
  opt.pinIdle:SetText("Remove it after not moving:  " .. mins(p.idle))
  local k = GPSForeverDB.mapKey
  opt.mapKey:SetText(capturing and "Map key:  |cffffd100press a key...|r  (Esc: cancel)"
    or ("Map key:  " .. (k and ("|cffffffff" .. k .. "|r") or "|cff8b95a3none (click to set)|r")))
end

local function pickColor()
  local c = Core.Style().color
  local old = { c[1], c[2], c[3] }
  local function apply()
    local r, g, b = ColorPickerFrame:GetColorRGB()
    Core.SetStyle("color", { r, g, b })
    paintOptions()
  end
  if ColorPickerFrame and ColorPickerFrame.SetupColorPickerAndShow then
    ColorPickerFrame:SetupColorPickerAndShow({
      r = c[1], g = c[2], b = c[3], hasOpacity = false,
      swatchFunc = apply,
      cancelFunc = function() Core.SetStyle("color", old); paintOptions() end,
    })
  end
end

local function buildOptions()
  opt = CreateFrame("Frame", "GPSForeverOptions", UIParent, "BackdropTemplate")
  UI.options = opt
  opt:SetWidth(OW)
  opt:SetFrameStrata("DIALOG")
  opt:SetClampedToScreen(true)
  opt:SetMovable(true)
  opt:EnableMouse(true)
  opt:RegisterForDrag("LeftButton")
  opt:SetScript("OnDragStart", opt.StartMoving)
  opt:SetScript("OnDragStop", opt.StopMovingOrSizing)
  Bevel(opt, 14)
  closeOnEsc("GPSForeverOptions")
  if win and win:IsShown() then opt:SetPoint("TOPLEFT", win, "TOPRIGHT", 6, 0) else opt:SetPoint("CENTER") end
  local title = Text(opt, "GameFontNormalLarge", GOLD)
  title:SetPoint("TOPLEFT", PAD, -PAD - 2)
  title:SetText("Settings")
  local close = IconButton(opt, G.close)
  close:SetPoint("TOPRIGHT", -PAD, -PAD + 2)
  close:SetScript("OnClick", function() opt:Hide() end)

  local y = 52
  local function section(text)
    local l = Label(opt, text)
    l:SetPoint("TOPLEFT", PAD, -y)
    y = y + 18
  end
  local function row(onClick)
    local b = Button(opt, "", OW - 2 * PAD, 30)
    b.fs:ClearAllPoints()
    b.fs:SetPoint("LEFT", 12, 0)
    b.fs:SetJustifyH("LEFT")
    b:SetPoint("TOPLEFT", PAD, -y)
    b:SetScript("OnClick", function() onClick(); paintOptions() end)
    y = y + 34
    return b
  end
  local function cycler(key, list)
    return row(function() Core.SetStyle(key, nextIn(list, Core.Style()[key])) end)
  end

  section("The line")
  opt.mapStyle = cycler("style", Core.LINE_STYLES)
  opt.mapWidth = cycler("width", MAP_WIDTHS)
  opt.miniStyle = cycler("miniStyle", Core.LINE_STYLES)
  opt.miniWidth = cycler("miniWidth", MINI_WIDTHS)

  -- colour: the current one (click for any colour) and presets
  local sw = CreateFrame("Button", nil, opt, "BackdropTemplate")
  sw:SetSize(44, 26)
  sw:SetPoint("TOPLEFT", PAD, -y)
  Box(sw, { 0, 0, 0, 1 }, CARD_EDGE, 10)
  sw.tex = sw:CreateTexture(nil, "ARTWORK")
  sw.tex:SetTexture(WHITE)
  sw.tex:SetPoint("TOPLEFT", 4, -4)
  sw.tex:SetPoint("BOTTOMRIGHT", -4, 4)
  sw:SetScript("OnClick", pickColor)
  Tip(sw, "Line colour", "Click to pick any colour")
  opt.swatch = sw
  for i, pc in ipairs(PRESETS) do
    local b = CreateFrame("Button", nil, opt, "BackdropTemplate")
    b:SetSize(36, 26)
    b:SetPoint("TOPLEFT", PAD + 52 + (i - 1) * 41, -y)
    Box(b, { pc[2], pc[3], pc[4], 1 }, CARD_EDGE, 10)
    b:SetScript("OnClick", function() Core.SetStyle("color", { pc[2], pc[3], pc[4] }); paintOptions() end)
    Tip(b, pc[1])
  end
  y = y + 40

  section("The arrow")
  opt.arrowStraight = row(function()
    GPSForeverDB.arrow.straight = GPSForeverDB.arrow.straight == false
    Core.ApplyArrow()
    Core.Reroute("force")
  end)
  opt.terrain = row(function()
    GPSForeverDB.terrain = not GPSForeverDB.terrain
    Core.ApplyTerrain()
    Core.Reroute("force")
  end)
  y = y + 6

  section("Quest helpers")
  opt.marks = row(function()
    GPSForeverDB.quest.marks = not GPSForeverDB.quest.marks
    Core.Notify("style")
  end)
  opt.goals = row(function()
    GPSForeverDB.quest.window = not GPSForeverDB.quest.window
    Core.Notify("questmode")
  end)
  y = y + 6

  section("Your pin")
  local OFFLINE = { 0, 10, 30, 60, 120, 1440 }
  local IDLE = { 0, 15, 30, 60, 120 }
  local function nextOf(list, cur)
    for i, v in ipairs(list) do if v == cur then return list[i % #list + 1] end end
    return list[2]
  end
  opt.pinArrive = row(function() GPSForeverDB.pin.arrive = not GPSForeverDB.pin.arrive end)
  opt.pinOffline = row(function() GPSForeverDB.pin.offline = nextOf(OFFLINE, GPSForeverDB.pin.offline or 0) end)
  opt.pinIdle = row(function() GPSForeverDB.pin.idle = nextOf(IDLE, GPSForeverDB.pin.idle or 0) end)

  -- the map key (10 Dec): click, then press a key. The row takes the keyboard ONLY while it waits for that key
  -- (a key script makes a frame take the keyboard: 9 Dec it swallowed Esc, M and W/A/S/D on the map)
  local MODIFIER = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true,
    LMETA = true, RMETA = true, UNKNOWN = true }
  local kb = row(function() end)
  opt.mapKey = kb
  local function stop()
    capturing = false
    kb:SetScript("OnKeyDown", nil)
    kb:EnableKeyboard(false)
    if kb.SetPropagateKeyboardInput then pcall(kb.SetPropagateKeyboardInput, kb, true) end
    paintOptions()
  end
  local function onKey(_, key)
    if not capturing then stop() return end
    if MODIFIER[key] then return end
    if key ~= "ESCAPE" then Core.SetMapKey((IsAltKeyDown() and "ALT-" or "") .. (IsControlKeyDown() and "CTRL-" or "")
      .. (IsShiftKeyDown() and "SHIFT-" or "") .. key) end
    stop()
  end
  kb:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  kb:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
      Core.SetMapKey(nil)
      stop()
      return
    end
    if capturing then stop() return end
    capturing = true
    kb:SetScript("OnKeyDown", onKey)
    kb:EnableKeyboard(true)
    if kb.SetPropagateKeyboardInput then pcall(kb.SetPropagateKeyboardInput, kb, false) end
    paintOptions()
  end)
  kb:HookScript("OnHide", function() if capturing then stop() end end)
  Tip(kb, "Map key", "Click, then press a key. With the mouse over the world map, that key puts your pin there "
    .. "(or removes it when on your pin). Anywhere else the key does its normal job.", "Right-click: no map key")

  local hint = Text(opt, "GameFontHighlightSmall", LABEL)
  hint:SetPoint("TOPLEFT", PAD, -y - 4)
  hint:SetText("Flights are drawn dashed and lighter, boats dotted.")
  opt:SetHeight(y + 30)
  opt:Hide()
end

function UI.ToggleOptions(show)
  if not opt then buildOptions() end
  if show == nil then show = not opt:IsShown() end
  opt:SetShown(show)
  paintOptions()
end

function UI.Window() return win end

function UI.Toggle()
  if not win then build() end
  win:SetShown(not win:IsShown())
  UI.Refresh()
end

---------------------------------------------------------------------------
-- launcher icon (same family look and size as SkillUp & Profit Forever's icon)
---------------------------------------------------------------------------
local function matchSize()
  local csu = _G.CheapSkillUpLauncherButton
  local want = (csu and csu.GetScale and csu:GetScale()) or 1
  if math.abs((launcher:GetScale() or 1) - want) > 0.001 then launcher:SetScale(want) end
end

local function buildLauncher()
  local b = CreateFrame("Button", "GPSForeverButton", UIParent)
  launcher = b
  b:SetSize(44, 44)
  b:SetFrameStrata("MEDIUM")
  b:SetClampedToScreen(true)
  b:SetMovable(true)
  b:RegisterForDrag("LeftButton")
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b.glow = b:CreateTexture(nil, "BACKGROUND")
  b.glow:SetPoint("CENTER")
  b.glow:SetSize(84, 84)
  b.glow:SetTexture(DIR .. "Glow")
  b.glow:SetBlendMode("ADD")
  b.glow:SetVertexColor(1, 0.80, 0.30)
  b.glow:SetAlpha(0)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints()
  b.icon:SetTexture(DIR .. "Icon")
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(); hl:SetTexture(DIR .. "Icon"); hl:SetBlendMode("ADD"); hl:SetAlpha(0.25)
  b.border = b:CreateTexture(nil, "OVERLAY")
  b.border:SetAllPoints()
  b.border:SetTexture(DIR .. "Border")
  b:SetScript("OnClick", function(self, button)
    if self._dragging then return end
    if button == "RightButton" then
      Core.Stop()
    else
      UI.Toggle()
    end
  end)
  b:SetScript("OnDragStart", function(self) self._dragging = true; self:StartMoving() end)
  b:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint(1)
    GPSForeverDB.ui.launcher = { p, rp, x, y }
    C_Timer.After(0.05, function() self._dragging = false end)
  end)
  b:SetScript("OnEnter", function(self)
    self.glow:SetAlpha(1)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("GPS Forever", 1, 0.82, 0)
    local route = Core.route
    GameTooltip:AddLine(route and ("Route: " .. Arrow.FormatTime(route.total)) or "No pin set", 0.8, 0.8, 0.8)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("|cff4cd137Left-Click:|r open GPS Forever", 1, 1, 1)
    GameTooltip:AddLine("|cffffd100Right-Click:|r stop navigation", 1, 1, 1)
    GameTooltip:AddLine("|cff9d9d9dMiddle-click the world map:|r set a pin", 1, 1, 1)
    GameTooltip:AddLine("|cff9d9d9dMiddle-click your pin:|r remove it", 1, 1, 1)
    GameTooltip:AddLine("|cff9d9d9dDrag:|r move icon", 1, 1, 1)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function(self) self.glow:SetAlpha(0); GameTooltip_Hide() end)
  local t = 0
  b:SetScript("OnUpdate", function(_, e)
    t = t + e
    if t < 1 then return end
    t = 0
    matchSize()
  end)
  b:ClearAllPoints()
  local p = GPSForeverDB.ui.launcher
  if type(p) == "table" and p[1] then b:SetPoint(p[1], UIParent, p[2] or p[1], p[3] or 0, p[4] or 0)
  else b:SetPoint("RIGHT", UIParent, "RIGHT", -220, 0) end
  matchSize()
end

function UI.Init()
  buildLauncher()
end

Core.Register(function(event)
  if event ~= nil then UI.Refresh() end
end)
Core.OnLogin(UI.Init)
