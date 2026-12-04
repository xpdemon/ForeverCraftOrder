-- ForeverCraftOrder - Theme: the look of the addon's windows.
-- Light and sober (in the spirit of Polestar): off-white surfaces, near-black text, thin grey
-- lines, square flat controls, one warm accent. Nothing from the game's ornate frames.
local ADDON, ns = ...

local Theme = {}
ns.Theme = Theme

local C = {
  bg      = { 0.965, 0.965, 0.955 },  -- window
  surface = { 1, 1, 1 },              -- rows, inputs
  alt     = { 0.935, 0.935, 0.925 },  -- every other row
  line    = { 0.80, 0.80, 0.78 },     -- separators, borders
  text    = { 0.11, 0.11, 0.11 },
  muted   = { 0.47, 0.47, 0.46 },
  accent  = { 0.85, 0.58, 0.12 },     -- warm gold, used sparingly
  dark    = { 0.11, 0.11, 0.11 },     -- primary buttons, selected chips
}
Theme.C = C

-- ---------------------------------------------------------------------------
-- fonts: the game's, recoloured, without the drop shadow (made for dark backgrounds)

local function font(name, base, color, size)
  if type(CreateFont) ~= "function" then return base end
  local f = _G[name] or CreateFont(name)
  if _G[base] then f:SetFontObject(_G[base]) end
  if size then
    local path, _, flags = f:GetFont()
    if path then f:SetFont(path, size, flags) end
  end
  f:SetTextColor(color[1], color[2], color[3])
  f:SetShadowOffset(0, 0)
  return name
end

Theme.F = {
  title  = font("FCO_FontTitle", "GameFontHighlightLarge", C.text),
  text   = font("FCO_FontText", "GameFontHighlight", C.text),
  small  = font("FCO_FontSmall", "GameFontHighlightSmall", C.text),
  muted  = font("FCO_FontMuted", "GameFontHighlightSmall", C.muted),
  light  = font("FCO_FontLight", "GameFontHighlight", { 1, 1, 1 }),
  lightSmall = font("FCO_FontLightSmall", "GameFontHighlightSmall", { 1, 1, 1 }),
  off    = font("FCO_FontOff", "GameFontHighlightSmall", { 0.7, 0.7, 0.68 }),
}

-- Colour codes made for the dark chat read badly on a light window: darker equivalents.
local DARKER = {
  ffffffff = "ff1c1c1c", ff40ff40 = "ff1f8a3a", ffffff00 = "ffa66f00", ff7fd4ff = "ff1f6fb8",
  ffff8040 = "ffc0501a", ff888888 = "ff787876", ff666666 = "ff8a8a88", ffff80ff = "ffa03ca0",
  ffffd100 = "ffa66f00", ff1eff00 = "ff1f8a1a", ff9d9d9d = "ff7a7a7a", ffa335ee = "ff8a2bd0",
  ffff8000 = "ffc86400", ff0070dd = "ff0062c4",
}
local QUALITY = { [0] = "ff7a7a7a", "ff1c1c1c", "ff1f8a1a", "ff0062c4", "ff8a2bd0", "ffc86400", "ffb08a3a", "ff2a8fbf" }

-- An item quality's colour, readable on the light window.
function Theme.quality(q)
  local hex = QUALITY[q or 1] or QUALITY[1]
  return tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255, tonumber(hex:sub(7, 8), 16) / 255
end

function Theme.ink(text)
  if type(text) ~= "string" then return text end
  text = text:gsub("|c(%x%x%x%x%x%x%x%x)", function(hex) return "|c" .. (DARKER[hex:lower()] or hex) end)
  text = text:gsub("|cnIQ(%d):", function(q) return "|c" .. (QUALITY[tonumber(q)] or "ff1c1c1c") end)
  text = text:gsub("|cn[^:|]*:", "|cff1c1c1c")
  return text
end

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

-- A horizontal (or vertical, with w) line.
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

-- A window: light surface, thin edge, title on the left, a plain × to close.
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
  Theme.fill(f, C.bg, 0.98)
  Theme.border(f, C.line)
  f.title = Theme.text(f, Theme.F.title)
  f.title:SetPoint("TOPLEFT", 18, -15)

  local close = CreateFrame("Button", nil, f)
  close:SetSize(28, 28)
  close:SetPoint("TOPRIGHT", -8, -8)
  local x = Theme.text(close, Theme.F.title, "CENTER")
  x:SetPoint("CENTER", 0, 1)
  x:SetText("×")
  Theme.fill(close, C.dark, 0.08, "HIGHLIGHT")
  close:SetScript("OnClick", function() f:Hide() end)
  f.close = close

  f:Hide()
  if name then table.insert(UISpecialFrames, name) end
  return f
end

-- Square flat buttons. kind: "primary" (dark, white text) or "secondary" (outlined).
function Theme.button(parent, w, text, kind)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, 24)
  local primary = kind == "primary"
  b.bg = Theme.fill(b, primary and C.dark or C.surface, 1)
  b.edges = Theme.border(b, primary and C.dark or C.text)
  Theme.fill(b, primary and { 1, 1, 1 } or C.dark, primary and 0.14 or 0.06, "HIGHLIGHT")
  local fs = Theme.text(b, primary and Theme.F.lightSmall or Theme.F.small, "CENTER")
  fs:SetPoint("CENTER", 0, 0)
  b:SetFontString(fs)
  b:SetScript("OnDisable", function(self) self:SetAlpha(0.4) end)
  b:SetScript("OnEnable", function(self) self:SetAlpha(1) end)
  b:SetText(text or "")
  return b
end

-- Chips: a choice among a few (or an on/off switch). On: dark; off: outlined.
function Theme.chip(parent, onClick)
  local c = CreateFrame("Button", nil, parent)
  c:SetHeight(22)
  c.bg = Theme.fill(c, C.surface, 1)
  c.edges = Theme.border(c, C.line)
  Theme.fill(c, C.dark, 0.06, "HIGHLIGHT")
  c.label = Theme.text(c, Theme.F.small, "CENTER")
  c.label:SetPoint("CENTER", 0, 0)
  c:SetScript("OnClick", onClick)
  return c
end

function Theme.setChip(c, text, on)
  c.label:SetText(text)
  c.label:SetFontObject(on and Theme.F.lightSmall or Theme.F.small)
  c.bg:SetColorTexture(on and C.dark[1] or 1, on and C.dark[2] or 1, on and C.dark[3] or 1, 1)
  paint(c.edges, on and C.dark or C.line)
  c:SetWidth(math.floor((c.label:GetStringWidth() or 60) + 22))
  c.on = on
end

-- Tabs: text, dark when open, with a gold line under it.
function Theme.tab(parent, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(30)
  b.label = Theme.text(b, Theme.F.text, "CENTER")
  b.label:SetPoint("CENTER", 0, 1)
  b.line = b:CreateTexture(nil, "ARTWORK")
  b.line:SetPoint("BOTTOMLEFT"); b.line:SetPoint("BOTTOMRIGHT")
  b.line:SetHeight(2)
  b.line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
  Theme.fill(b, C.dark, 0.04, "HIGHLIGHT")
  b:SetScript("OnClick", onClick)
  return b
end

function Theme.setTab(b, text, count, open)
  b.label:SetText(text .. (count and ("  |cff8a8a88" .. count .. "|r") or ""))
  b.label:SetFontObject(open and Theme.F.text or Theme.F.muted)
  b.line:SetShown(open)
  b:SetWidth(math.floor((b.label:GetStringWidth() or 100) + 26))
end

-- A text box: white, thin edge, darker while typing; hint shown while empty.
function Theme.input(parent, w, numeric)
  local e = CreateFrame("EditBox", nil, parent)
  e:SetSize(w, 24)
  e:SetAutoFocus(false)
  e:EnableMouse(true)
  e:SetFontObject(Theme.F.text)
  e:SetTextInsets(7, 7, 0, 0)
  if numeric then e:SetNumeric(true) end
  Theme.fill(e, C.surface, 1)
  local edges = Theme.border(e, C.line)
  e.hint = Theme.text(e, Theme.F.off)
  e.hint:SetPoint("LEFT", 8, 0)
  local function showHint(self) self.hint:SetShown(self:GetText() == "" and not self:HasFocus()) end
  e:SetScript("OnEditFocusGained", function(self) paint(edges, C.text); showHint(self) end)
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
  Theme.fill(bar, C.line, 0.5)
  bar:SetThumbTexture("Interface\\Buttons\\WHITE8x8")
  local thumb = bar:GetThumbTexture()
  if thumb then
    thumb:SetVertexColor(C.muted[1], C.muted[2], C.muted[3], 1)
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
