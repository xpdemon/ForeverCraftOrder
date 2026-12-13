-- ForeverCraftOrder - Options: language, role, Trade announces, the addon users' network.
-- The panel is registered in the game's options (Esc > Options > AddOns); on a client
-- without that API it opens as a window of its own.
local ADDON, ns = ...

local Options = {}
ns.Options = Options

local T = function(...) return ns.T(...) end
local EXPIRES = { 30, 60, 120, 240 }
local panel, standalone, category
local w = {}

local function label(parent, font)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
  fs:SetJustifyH("LEFT")
  return fs
end

local function check(parent, x, y, onClick)
  local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  c:SetSize(24, 24)
  c:SetPoint("TOPLEFT", x, y)
  c.label = label(parent, "GameFontHighlightSmall")
  c.label:SetPoint("LEFT", c, "RIGHT", 4, 0)
  c.label:SetWidth(540)
  c:SetScript("OnClick", function(self)
    onClick(self)
    Options.refresh()
    ns.refresh()
  end)
  return c
end

local function button(parent, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetScript("OnClick", function(self)
    onClick(self)
    Options.refresh()
    ns.refresh()
  end)
  return b
end

-- Puts a text in an edit box and shows its start: the game leaves the cursor at the end,
-- so a long text would show only its last letters and look empty.
local function fillBox(box, text)
  if box:HasFocus() then return end
  box:SetText(text)
  box:SetCursorPosition(0)
end

-- A player added, or the old channel left: the answer comes a moment later.
local function refreshSoon()
  C_Timer.After(1, Options.refresh)
  C_Timer.After(3, Options.refresh)
end

function Options.refresh()
  if not (panel and panel:IsShown() and ns.db) then return end
  local s = ns.db.settings
  w.title:SetText("Forever Craft Order " .. ns.VERSION)

  w.langLabel:SetText(T("O_LANG"))
  for code, c in pairs(w.lang) do
    c.label:SetText(ns.LANGUAGE_NAMES[code])
    c:SetChecked(ns.lang() == code)
  end

  w.roleLabel:SetText(T("O_ROLE"))
  for role, c in pairs(w.role) do
    c.label:SetText(T("ROLE_" .. role))
    c:SetChecked(ns.role() == role)
  end
  w.setup:SetText(T("O_SETUP"))

  w.pubLabel:SetText(T("O_PUBLISH"))
  w.trade.label:SetText(T("O_TRADE"))
  w.trade:SetChecked(s.announceTrade)

  w.netLabel:SetText(T("O_NETWORK"))
  w.discover.label:SetText(T("O_DISCOVER"))
  w.discover:SetChecked(s.discover)
  local known, online = ns.Network.counts()
  w.netStatus:SetText(T("O_NET_STATUS", known, online))
  w.addLabel:SetText(T("O_ADD"))
  w.add:SetText(T("O_ADD_BTN"))
  local old = ns.Channel.id()
  w.leave:SetText(T("O_LEAVE_OLD", ns.Channel.name()))
  w.leave:SetShown(old ~= nil)

  w.hide.label:SetText(T("O_HIDE"))
  w.hide:SetChecked(s.hideChatLines)
  w.sound.label:SetText(T("O_SOUND"))
  w.sound:SetChecked(s.sound)
  w.minimap.label:SetText(T("O_MINIMAP"))
  w.minimap:SetChecked(not s.minimapHide)

  w.tplLabel:SetText(T("O_TPL"))
  fillBox(w.tpl, s.lineTemplate or T("LINE_TPL"))
  w.tplSave:SetText(T("O_TPL_SAVE"))
  w.tplDefault:SetText(T("O_TPL_DEFAULT"))
  w.tplHelp:SetText(T("O_TPL_HELP"))
  Options.preview()
  w.expire:SetText(T("O_EXPIRE", s.expireMinutes))
  w.note:SetText(T("O_NOTE"))
end

-- The line as it would be posted, for an example order.
local SAMPLE = { id = "ab12", itemID = 2840, qty = 4, mats = 1, tip = 5 }
function Options.preview(text)
  if not w.tplPreview then return end
  local tpl, err = ns.Chat.cleanTemplate(text or w.tpl:GetText())
  if err then
    w.tplPreview:SetText("|cffff8040" .. T(err) .. "|r")
    return
  end
  local o = {}
  for k, v in pairs(SAMPLE) do o[k] = v end
  o.link = ns.itemLink(o.itemID) or "[Barre de cuivre]"
  local line = ns.Chat.fill(tpl or T("LINE_TPL"), o) .. " " .. ns.Chat.tag(o)
  w.tplPreview:SetText(T("O_TPL_PREVIEW", line))
end

-- Keeps the typed message (or says why it cannot be used).
local function saveTemplate()
  local text = w.tpl:GetText()
  local tpl, err = ns.Chat.cleanTemplate(text)
  if err then ns.say(T(err)); return end
  -- the default wording typed back (or nothing): no custom message
  if tpl == nil or tpl == T("LINE_TPL") then tpl = nil end
  ns.db.settings.lineTemplate = tpl
  w.tpl:ClearFocus()
  ns.say(T("O_TPL_SAVED"))
end

local function build(parent)
  panel = CreateFrame("Frame", "ForeverCraftOrderOptions", parent)
  panel.name = "Forever Craft Order"
  panel:SetScript("OnShow", Options.refresh)
  local s = ns.db.settings

  w.title = label(panel, "GameFontNormalLarge")
  w.title:SetPoint("TOPLEFT", 16, -16)

  -- language
  w.langLabel = label(panel, "GameFontNormal")
  w.langLabel:SetPoint("TOPLEFT", 16, -52)
  w.lang = {}
  for i, code in ipairs(ns.LANGUAGES) do
    w.lang[code] = check(panel, 24 + (i - 1) * 150, -70, function() s.language = code end)
    w.lang[code].label:SetWidth(110)
  end

  -- what this character comes for
  w.roleLabel = label(panel, "GameFontNormal")
  w.roleLabel:SetPoint("TOPLEFT", 16, -106)
  w.role = {}
  for i, role in ipairs({ "crafter", "buyer", "both" }) do
    w.role[role] = check(panel, 24 + (i - 1) * 190, -124, function()
      if ns.char then ns.char.role = role end
    end)
    w.role[role].label:SetWidth(150)
  end

  -- the setup assistant, again
  w.setup = button(panel, 200, function()
    if SettingsPanel and SettingsPanel:IsShown() then pcall(HideUIPanel, SettingsPanel) end
    if standalone then standalone:Hide() end
    if ns.Setup then ns.Setup.show(1) end
  end)
  w.setup:SetPoint("TOPRIGHT", -16, -14)

  -- where orders are posted
  w.pubLabel = label(panel, "GameFontNormal")
  w.pubLabel:SetPoint("TOPLEFT", 16, -160)
  w.trade = check(panel, 24, -178, function(self) s.announceTrade = self:GetChecked() and true or false end)

  -- the addon users: how they are found, adding one by name
  w.netLabel = label(panel, "GameFontNormal")
  w.netLabel:SetPoint("TOPLEFT", 16, -212)
  w.discover = check(panel, 24, -230, function(self) s.discover = self:GetChecked() and true or false end)
  w.addLabel = label(panel, "GameFontHighlightSmall")
  w.addLabel:SetPoint("TOPLEFT", 30, -264)
  w.name = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  w.name:SetSize(170, 20)
  w.name:SetPoint("LEFT", w.addLabel, "RIGHT", 10, 0)
  w.name:SetAutoFocus(false)
  w.name:SetMaxLetters(48)
  local function add()
    local typed = w.name:GetText()
    w.name:ClearFocus()
    if typed ~= "" then
      ns.Network.add(typed)
      w.name:SetText("")
      C_Timer.After(11, Options.refresh)
    end
  end
  w.name:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  w.name:SetScript("OnEnterPressed", add)
  w.add = button(panel, 90, add)
  w.add:SetPoint("LEFT", w.name, "RIGHT", 8, 0)
  w.netStatus = label(panel, "GameFontHighlightSmall")
  w.netStatus:SetPoint("TOPLEFT", 30, -290)
  w.leave = button(panel, 240, function()
    ns.Channel.leave()
    refreshSoon()
  end)
  w.leave:SetPoint("LEFT", w.netStatus, "RIGHT", 12, 0)

  -- display
  w.hide = check(panel, 24, -324, function(self) s.hideChatLines = self:GetChecked() and true or false end)
  w.sound = check(panel, 24, -350, function(self) s.sound = self:GetChecked() and true or false end)
  w.minimap = check(panel, 24, -376, function(self)
    s.minimapHide = not self:GetChecked()
    ns.Minimap.refresh()
  end)
  w.expire = button(panel, 460, function()
    local idx = 1
    for i, v in ipairs(EXPIRES) do if v == s.expireMinutes then idx = i end end
    s.expireMinutes = EXPIRES[idx % #EXPIRES + 1]
  end)
  w.expire:SetPoint("TOPLEFT", 26, -410)

  -- the posted message
  w.tplLabel = label(panel, "GameFontNormal")
  w.tplLabel:SetPoint("TOPLEFT", 16, -448)
  w.tpl = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  w.tpl:SetSize(370, 20)
  w.tpl:SetPoint("TOPLEFT", 30, -468)
  w.tpl:SetAutoFocus(false)
  w.tpl:SetMaxLetters(ns.Chat.MAX_TEMPLATE)
  w.tpl:SetScript("OnTextChanged", function(self) Options.preview(self:GetText()) end)
  w.tpl:SetScript("OnEnterPressed", function() saveTemplate(); Options.refresh() end)
  w.tpl:SetScript("OnEscapePressed", function(self) self:ClearFocus(); Options.refresh() end)
  w.tplSave = button(panel, 90, saveTemplate)
  w.tplSave:SetPoint("LEFT", w.tpl, "RIGHT", 8, 0)
  w.tplDefault = button(panel, 90, function()
    s.lineTemplate = nil
    w.tpl:ClearFocus()
  end)
  w.tplDefault:SetPoint("LEFT", w.tplSave, "RIGHT", 6, 0)
  w.tplPreview = label(panel, "GameFontHighlightSmall")
  w.tplPreview:SetPoint("TOPLEFT", 26, -494)
  w.tplPreview:SetWidth(560)
  w.tplPreview:SetWordWrap(true)
  w.tplHelp = label(panel, "GameFontDisableSmall")
  w.tplHelp:SetPoint("TOPLEFT", 26, -526)
  w.tplHelp:SetWidth(560)
  w.tplHelp:SetWordWrap(true)

  w.note = label(panel, "GameFontDisableSmall")
  w.note:SetPoint("TOPLEFT", 16, -568)
  w.note:SetWidth(560)
  w.note:SetWordWrap(true)
end

ns.onReady(function()
  if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    build(nil)
    local ok, cat = pcall(Settings.RegisterCanvasLayoutCategory, panel, panel.name)
    if ok and cat then
      category = cat
      pcall(Settings.RegisterAddOnCategory, cat)
      return
    end
  end
  -- no game options panel: a window of our own
  standalone = CreateFrame("Frame", "ForeverCraftOrderOptionsWindow", UIParent, "BasicFrameTemplateWithInset")
  standalone:SetSize(620, 660)
  standalone:SetPoint("CENTER")
  standalone:SetFrameStrata("DIALOG")
  standalone:SetMovable(true)
  standalone:EnableMouse(true)
  standalone:RegisterForDrag("LeftButton")
  standalone:SetScript("OnDragStart", standalone.StartMoving)
  standalone:SetScript("OnDragStop", standalone.StopMovingOrSizing)
  standalone:Hide()
  table.insert(UISpecialFrames, "ForeverCraftOrderOptionsWindow")
  build(standalone)
  panel:SetPoint("TOPLEFT", 0, -20)
  panel:SetPoint("BOTTOMRIGHT")
end)

function Options.open()
  if category and Settings and Settings.OpenToCategory then
    local ok = pcall(Settings.OpenToCategory, category:GetID())
    if ok then return end
  end
  if standalone then
    standalone:Show()
    Options.refresh()
  end
end
