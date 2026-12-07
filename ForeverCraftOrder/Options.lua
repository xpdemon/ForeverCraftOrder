-- ForeverCraftOrder - Options: language, role, where orders are posted, the addon channel.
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

-- The channel's state changes a moment after a join or a leave.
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
  w.trade:SetChecked(s.publishTo ~= "addon")
  w.addon.label:SetText(T("O_ADDON"))
  w.addon:SetChecked(s.publishTo == "addon")

  w.chLabel:SetText(T("O_CHANNEL"))
  fillBox(w.chName, ns.Channel.name())
  w.rename:SetText(T("O_RENAME"))
  local id = ns.Channel.id()
  w.chStatus:SetText(id and T("O_CH_IN", id) or T("O_CH_OUT"))
  w.join:SetText(T(id and "O_LEAVE" or "O_JOIN"))
  w.auto.label:SetText(T("O_AUTOJOIN"))
  w.auto:SetChecked(s.autoJoin)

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
  w.trade = check(panel, 24, -178, function() s.publishTo = "trade" end)
  w.addon = check(panel, 24, -202, function()
    s.publishTo = "addon"
    ns.Channel.join()
    refreshSoon()
  end)

  -- the addon channel
  w.chLabel = label(panel, "GameFontNormal")
  w.chLabel:SetPoint("TOPLEFT", 16, -238)
  w.chName = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  w.chName:SetSize(190, 20)
  w.chName:SetPoint("TOPLEFT", 30, -258)
  w.chName:SetAutoFocus(false)
  w.chName:SetMaxLetters(30)
  w.chName:SetScript("OnEscapePressed", function(self) self:ClearFocus(); Options.refresh() end)
  w.chName:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    ns.Channel.rename(self:GetText())
    Options.refresh()
    refreshSoon()
  end)
  w.rename = button(panel, 90, function()
    w.chName:ClearFocus()
    ns.Channel.rename(w.chName:GetText())
    refreshSoon()
  end)
  w.rename:SetPoint("LEFT", w.chName, "RIGHT", 8, 0)
  w.join = button(panel, 100, function()
    if ns.Channel.id() then
      ns.Channel.leave()
    else
      s.autoJoin = true
      ns.Channel.join()
    end
    refreshSoon()
  end)
  w.join:SetPoint("LEFT", w.rename, "RIGHT", 6, 0)
  w.chStatus = label(panel, "GameFontHighlightSmall")
  w.chStatus:SetPoint("LEFT", w.join, "RIGHT", 10, 0)
  w.auto = check(panel, 24, -286, function(self) s.autoJoin = self:GetChecked() and true or false end)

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
