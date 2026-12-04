-- ForeverCraftOrder - Minimap: a button on the minimap's edge.
-- Left click opens the orders, right click the options; dragged, it slides around the
-- minimap. It can be hidden in the options or with /fco minimap.
local ADDON, ns = ...

local Minimap_ = {}
ns.Minimap = Minimap_

local button

-- Which quarters of the minimap are round, for each shape GetMinimapShape may return
-- (quarters: 1 top-right, 2 top-left, 3 bottom-right, 4 bottom-left).
local SHAPES = {
  ["ROUND"] = { true, true, true, true },
  ["SQUARE"] = { false, false, false, false },
  ["CORNER-TOPLEFT"] = { false, false, false, true },
  ["CORNER-TOPRIGHT"] = { false, false, true, false },
  ["CORNER-BOTTOMLEFT"] = { false, true, false, false },
  ["CORNER-BOTTOMRIGHT"] = { true, false, false, false },
  ["SIDE-LEFT"] = { false, true, false, true },
  ["SIDE-RIGHT"] = { true, false, true, false },
  ["SIDE-TOP"] = { false, false, true, true },
  ["SIDE-BOTTOM"] = { true, true, false, false },
  ["TRICORNER-TOPLEFT"] = { false, true, true, true },
  ["TRICORNER-TOPRIGHT"] = { true, false, true, true },
  ["TRICORNER-BOTTOMLEFT"] = { true, true, false, true },
  ["TRICORNER-BOTTOMRIGHT"] = { true, true, true, false },
}

local function place()
  if not button then return end
  local a = math.rad(ns.db.settings.minimapAngle or 200)
  local x, y = math.cos(a), math.sin(a)
  local q = 1
  if x < 0 then q = q + 1 end
  if y > 0 then q = q + 2 end
  local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
  local round = (SHAPES[shape] or SHAPES.ROUND)[q]
  local w = Minimap:GetWidth() / 2 + 5
  local h = Minimap:GetHeight() / 2 + 5
  if round then
    x, y = x * w, y * h
  else
    local dw, dh = math.sqrt(2 * w * w) - 10, math.sqrt(2 * h * h) - 10
    x = math.max(-w, math.min(x * dw, w))
    y = math.max(-h, math.min(y * dh, h))
  end
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function follow()
  local mx, my = Minimap:GetCenter()
  local px, py = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  px, py = px / scale, py / scale
  local atan2 = math.atan2 or atan2
  ns.db.settings.minimapAngle = math.deg(atan2(py - my, px - mx)) % 360
  place()
end

local function tooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddLine("Forever Craft Order")
  local board = ns.char and #ns.Orders.board() or 0
  local jobs = ns.char and #ns.Orders.jobs() or 0
  GameTooltip:AddLine(ns.T("MM_COUNTS", board, jobs), 1, 1, 1)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(ns.T("MM_LEFT"), 0.8, 0.8, 0.8)
  GameTooltip:AddLine(ns.T("MM_RIGHT"), 0.8, 0.8, 0.8)
  GameTooltip:AddLine(ns.T("MM_DRAG"), 0.8, 0.8, 0.8)
  GameTooltip:Show()
end

local function build()
  local b = CreateFrame("Button", "ForeverCraftOrderMinimapButton", Minimap)
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetSize(24, 24)
  bg:SetPoint("CENTER", 0, 1)

  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\Trade_BlackSmithing")
  icon:SetSize(18, 18)
  icon:SetPoint("CENTER", 0, 1)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(50, 50)
  border:SetPoint("TOPLEFT")

  b:SetScript("OnClick", function(_, mouse)
    if mouse == "RightButton" then
      if ns.Options then ns.Options.open() end
    elseif ns.UI then
      ns.UI.toggle()
    end
  end)
  b:SetScript("OnDragStart", function(self)
    GameTooltip:Hide()
    self:SetScript("OnUpdate", follow)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnEnter", tooltip)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  button = b
end

function Minimap_.refresh()
  if not (Minimap and ns.db) then return end
  local show = not ns.db.settings.minimapHide
  if show and not button then build() end
  if not button then return end
  button:SetShown(show)
  place()
end

function Minimap_.frame() return button end

function Minimap_.toggle()
  ns.db.settings.minimapHide = not ns.db.settings.minimapHide
  Minimap_.refresh()
  ns.refresh()
end

ns.onReady(Minimap_.refresh)
