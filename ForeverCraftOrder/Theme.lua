-- ForeverCraftOrder - Theme: the look of the addon's windows.
-- Night blue and sober, in the tones of the Polestar addon: deep navy surfaces, a darker
-- header and side column, pale text, thin blue-grey lines, square flat controls, gold kept
-- for the rare highlight. Nothing from the game's ornate frames.
local ADDON, ns = ...

local Theme = {}
ns.Theme = Theme

local C = {
  bg      = { 0.090, 0.118, 0.196 },  -- window
  side    = { 0.067, 0.086, 0.149 },  -- header band, side column
  surface = { 0.118, 0.153, 0.247 },  -- rows, cards
  alt     = { 0.102, 0.133, 0.216 },  -- every other row
  input   = { 0.055, 0.071, 0.122 },  -- text boxes
  select  = { 0.184, 0.247, 0.400 },  -- chosen chip, primary button, chosen line
  line    = { 0.216, 0.267, 0.384 },  -- separators, borders
  lineHi  = { 0.533, 0.620, 0.808 },  -- border of what is chosen or focused
  text    = { 0.925, 0.937, 0.965 },
  muted   = { 0.600, 0.643, 0.749 },
  off     = { 0.420, 0.463, 0.565 },  -- hints in empty boxes
  accent  = { 0.957, 0.769, 0.267 },  -- gold, sparingly
  hover   = { 1, 1, 1 },              -- used at low alpha
}
Theme.C = C

-- ---------------------------------------------------------------------------
-- fonts: the game's, recoloured, with a soft shadow

local function font(name, base, color)
  if type(CreateFont) ~= "function" then return base end
  local f = _G[name] or CreateFont(name)
  if _G[base] then f:SetFontObject(_G[base]) end
  f:SetTextColor(color[1], color[2], color[3])
  f:SetShadowColor(0, 0, 0, 0.6)
  f:SetShadowOffset(1, -1)
  return name
end

Theme.F = {
  title  = font("FCO_FontTitle", "GameFontHighlightLarge", C.text),
  text   = font("FCO_FontText", "GameFontHighlight", C.text),
  small  = font("FCO_FontSmall", "GameFontHighlightSmall", C.text),
  muted  = font("FCO_FontMuted", "GameFontHighlightSmall", C.muted),
  mutedBig = font("FCO_FontMutedBig", "GameFontHighlight", C.muted),
  off    = font("FCO_FontOff", "GameFontHighlightSmall", C.off),
  gold   = font("FCO_FontGold", "GameFontNormal", C.accent),
}

-- An item quality's colour (the game's own: made for dark backgrounds like this one).
local QUALITY = { [0] = { 0.62, 0.62, 0.62 }, { 1, 1, 1 }, { 0.12, 1, 0 }, { 0, 0.44, 0.87 },
  { 0.64, 0.21, 0.93 }, { 1, 0.5, 0 }, { 0.9, 0.8, 0.5 }, { 0, 0.8, 1 } }
function Theme.quality(q)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if c and c.r then return c.r, c.g, c.b end
  c = QUALITY[q or 1] or QUALITY[1]
  return c[1], c[2], c[3]
end

-- Text with chat colour codes: they read well on this dark window as they are.
function Theme.ink(text) return text end

-- ---------------------------------------------------------------------------
-- building blocks

function Theme.fill(f, color, alpha, layer)
  local t = f:CreateTexture(nil, layer or "BACKGROUND")
  t:SetAllPoints()
  t:SetColorTexture(color[1], color[2], color[3], alpha or 1)
  return t
end

-- A 1-pixel frame around f; returns its four edges (to recolour them).
function Theme.border(f, color, alpha)
  local edges = {}
  for i = 1, 4 do
    local t = f:CreateTexture(nil, "BORDER")
    t:SetColorTexture(color[1], color[2], color[3], alpha or 1)
    edges[i] = t
  end
  edges[1]:SetPoint("TOPLEFT"); edges[1]:SetPoint("TOPRIGHT"); edges[1]:SetHeight(1)
  edges[2]:SetPoint("BOTTOMLEFT"); edges[2]:SetPoint("BOTTOMRIGHT"); edges[2]:SetHeight(1)
  edges[3]:SetPoint("TOPLEFT"); edges[3]:SetPoint("BOTTOMLEFT"); edges[3]:SetWidth(1)
  edges[4]:SetPoint("TOPRIGHT"); edges[4]:SetPoint("BOTTOMRIGHT"); edges[4]:SetWidth(1)
  return edges
end

local function paint(edges, color)
  for _, t in ipairs(edges) do t:SetColorTexture(color[1], color[2], color[3], 1) end
end

local function showEdges(edges, shown)
  for _, t in ipairs(edges) do t:SetShown(shown) end
end

-- A horizontal line (set its points).
function Theme.line(parent, color)
  local t = parent:CreateTexture(nil, "ARTWORK")
  color = color or C.line
  t:SetColorTexture(color[1], color[2], color[3], 1)
  t:SetHeight(1)
  return t
end

function Theme.text(parent, fontName, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY")
  fs:SetFontObject(fontName or Theme.F.text)
  fs:SetJustifyH(justify or "LEFT")
  fs:SetWordWrap(false)
  return fs
end

local HEADER_H = 40

-- A window: navy, a darker header band with the addon's icon and title, a plain × to close.
function Theme.window(name, w, h, strata)
  local f = CreateFrame("Frame", name, UIParent)
  f:SetSize(w, h)
  f:SetFrameStrata(strata or "HIGH")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  Theme.fill(f, C.bg, 0.97)
  local head = f:CreateTexture(nil, "BACKGROUND", nil, 1)
  head:SetPoint("TOPLEFT"); head:SetPoint("TOPRIGHT")
  head:SetHeight(HEADER_H)
  head:SetColorTexture(C.side[1], C.side[2], C.side[3], 1)
  local headLine = Theme.line(f)
  headLine:SetPoint("TOPLEFT", 0, -HEADER_H); headLine:SetPoint("TOPRIGHT", 0, -HEADER_H)
  Theme.border(f, C.line)

  local icon = f:CreateTexture(nil, "ARTWORK")
  icon:SetSize(22, 22)
  icon:SetPoint("TOPLEFT", 14, -9)
  icon:SetTexture("Interface\Icons\Trade_BlackSmithing")
  f.title = Theme.text(f, Theme.F.title)
  f.title:SetPoint("LEFT", icon, "RIGHT", 10, 0)

  local close = CreateFrame("Button", nil, f)
  close:SetSize(28, 28)
  close:SetPoint("TOPRIGHT", -6, -6)
  local x = Theme.text(close, Theme.F.mutedBig, "CENTER")
  x:SetPoint("CENTER", 0, 1)
  x:SetText("×")
  Theme.fill(close, C.hover, 0.08, "HIGHLIGHT")
  close:SetScript("OnClick", function() f:Hide() end)
  f.close = close

  f:Hide()
  if name then table.insert(UISpecialFrames, name) end
  return f
end
Theme.HEADER_H = HEADER_H

-- Square flat buttons. kind: "primary" (filled blue) or "secondary" (outlined).
function Theme.button(parent, w, text, kind)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, 24)
  local primary = kind == "primary"
  b.bg = Theme.fill(b, primary and C.select or C.input, primary and 1 or 0.6)
  b.edges = Theme.border(b, primary and C.lineHi or C.line)
  Theme.fill(b, C.hover, 0.08, "HIGHLIGHT")
  local fs = Theme.text(b, Theme.F.small, "CENTER")
  fs:SetPoint("CENTER", 0, 0)
  b:SetFontString(fs)
  b:SetScript("OnDisable", function(self) self:SetAlpha(0.4) end)
  b:SetScript("OnEnable", function(self) self:SetAlpha(1) end)
  b:SetText(text or "")
  return b
end

-- Chips: a choice among a few (or an on/off switch). On: filled, light edge; off: outlined.
function Theme.chip(parent, onClick)
  local c = CreateFrame("Button", nil, parent)
  c:SetHeight(22)
  c.bg = Theme.fill(c, C.input, 0.6)
  c.edges = Theme.border(c, C.line)
  Theme.fill(c, C.hover, 0.06, "HIGHLIGHT")
  c.label = Theme.text(c, Theme.F.small, "CENTER")
  c.label:SetPoint("CENTER", 0, 0)
  c:SetScript("OnClick", onClick)
  return c
end

function Theme.setChip(c, text, on)
  c.label:SetText(text)
  c.label:SetFontObject(on and Theme.F.small or Theme.F.muted)
  local bg = on and C.select or C.input
  c.bg:SetColorTexture(bg[1], bg[2], bg[3], on and 1 or 0.6)
  paint(c.edges, on and C.lineHi or C.line)
  c:SetWidth(math.floor((c.label:GetStringWidth() or 60) + 22))
  c.on = on
end

-- Tabs: the open one is a framed box, the others plain muted text.
function Theme.tab(parent, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(28)
  b.bg = Theme.fill(b, C.surface, 1)
  b.edges = Theme.border(b, C.lineHi)
  b.label = Theme.text(b, Theme.F.text, "CENTER")
  b.label:SetPoint("CENTER", 0, 0)
  Theme.fill(b, C.hover, 0.05, "HIGHLIGHT")
  b:SetScript("OnClick", onClick)
  return b
end

function Theme.setTab(b, text, count, open)
  b.label:SetText(text .. (count and ("  |cff8a93ad" .. count .. "|r") or ""))
  b.label:SetFontObject(open and Theme.F.text or Theme.F.mutedBig)
  b.bg:SetShown(open)
  showEdges(b.edges, open)
  b:SetWidth(math.floor((b.label:GetStringWidth() or 100) + 28))
end

-- A text box: darker than the window, thin edge, lighter while typing; hint while empty.
function Theme.input(parent, w, numeric)
  local e = CreateFrame("EditBox", nil, parent)
  e:SetSize(w, 24)
  e:SetAutoFocus(false)
  e:EnableMouse(true)
  e:SetFontObject(Theme.F.text)
  e:SetTextInsets(7, 7, 0, 0)
  if numeric then e:SetNumeric(true) end
  Theme.fill(e, C.input, 1)
  local edges = Theme.border(e, C.line)
  e.hint = Theme.text(e, Theme.F.off)
  e.hint:SetPoint("LEFT", 8, 0)
  local function showHint(self) self.hint:SetShown(self:GetText() == "" and not self:HasFocus()) end
  e:SetScript("OnEditFocusGained", function(self) paint(edges, C.lineHi); showHint(self) end)
  e:SetScript("OnEditFocusLost", function(self) paint(edges, C.line); showHint(self) end)
  e:HookScript("OnTextChanged", showHint)
  e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return e
end

-- A list that scrolls with the wheel, and a slim bar on the right when it overflows.
function Theme.scroll(parent)
  local s = CreateFrame("ScrollFrame", nil, parent)
  local content = CreateFrame("Frame", nil, s)
  content:SetSize(10, 10)
  s:SetScrollChild(content)
  local bar = CreateFrame("Slider", nil, parent)
  bar:SetWidth(6)
  bar:SetPoint("TOPLEFT", s, "TOPRIGHT", 4, 0)
  bar:SetPoint("BOTTOMLEFT", s, "BOTTOMRIGHT", 4, 0)
  bar:SetOrientation("VERTICAL")
  bar:EnableMouse(true)
  Theme.fill(bar, C.input, 1)
  bar:SetThumbTexture("Interface\\Buttons\\WHITE8x8")
  local thumb = bar:GetThumbTexture()
  if thumb then
    thumb:SetVertexColor(C.line[1] + 0.15, C.line[2] + 0.15, C.line[3] + 0.15, 1)
    thumb:SetSize(6, 40)
  end
  bar:SetMinMaxValues(0, 0)
  bar:SetValueStep(1)
  bar:SetScript("OnValueChanged", function(_, v) s:SetVerticalScroll(v) end)
  s:EnableMouseWheel(true)
  s:SetScript("OnMouseWheel", function(_, delta)
    local _, max = bar:GetMinMaxValues()
    bar:SetValue(math.max(0, math.min(max, (bar:GetValue() or 0) - delta * 60)))
  end)
  s.bar, s.content = bar, content
  return s, content
end

-- After the content changed height: the bar's range, hidden when everything fits.
function Theme.updateScroll(s)
  local max = math.max(0, (s.content:GetHeight() or 0) - (s:GetHeight() or 0))
  s.bar:SetMinMaxValues(0, max)
  if (s.bar:GetValue() or 0) > max then s.bar:SetValue(max) end
  s.bar:SetShown(max > 0)
end

function Theme.scrollTop(s)
  s.bar:SetValue(0)
  s:SetVerticalScroll(0)
end
