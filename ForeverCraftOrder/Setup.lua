-- ForeverCraftOrder - Setup: a short assistant for the first settings. It opens by itself the
-- first time a character logs in with the addon, and again from the options or /fco assistant.
--   1. the language, and what this character comes for: crafter, buyer or both (ns.role)
--   2. where its lines are posted (Trade or the addon's channel), and joining that channel
--   3. what to do next, for that role
-- Every choice applies at once; closing the window keeps them.
local ADDON, ns = ...

local Setup = {}
ns.Setup = Setup

local T = function(...) return ns.T(...) end
local Th = ns.Theme
local W, H = 600, 470
local STEPS = 3
local ROLES = { "crafter", "buyer", "both" }
local frame
local step = 1
local pages, w = {}, {}

-- A big choice: a title and a few lines saying what it means. Chosen: filled, gold title.
local function card(parent, width, height, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(width, height)
  b.bg = Th.fill(b, Th.C.input, 0.6)
  b.edges = Th.border(b, Th.C.line)
  Th.fill(b, Th.C.hover, 0.05, "HIGHLIGHT")
  b.title = Th.text(b, Th.F.text)
  b.title:SetPoint("TOPLEFT", 12, -12)
  b.title:SetPoint("TOPRIGHT", -12, -12)
  b.desc = Th.text(b, Th.F.muted)
  b.desc:SetPoint("TOPLEFT", 12, -34)
  b.desc:SetPoint("BOTTOMRIGHT", -12, 10)
  b.desc:SetWordWrap(true)
  if b.desc.SetJustifyV then b.desc:SetJustifyV("TOP") end
  b:SetScript("OnClick", onClick)
  return b
end

local function setCard(b, title, desc, on)
  b.title:SetText(title)
  b.desc:SetText(desc)
  b.title:SetFontObject(on and Th.F.gold or Th.F.text)
  local bg = on and Th.C.select or Th.C.input
  b.bg:SetColorTexture(bg[1], bg[2], bg[3], on and 1 or 0.6)
  local e = on and Th.C.lineHi or Th.C.line
  for _, t in ipairs(b.edges) do t:SetColorTexture(e[1], e[2], e[3], 1) end
end

local function paragraph(parent, y, font)
  local fs = Th.text(parent, font or Th.F.mutedBig)
  fs:SetPoint("TOPLEFT", 24, y)
  fs:SetWidth(W - 48)
  fs:SetWordWrap(true)
  if fs.SetJustifyV then fs:SetJustifyV("TOP") end
  return fs
end

local function heading(parent, y)
  local fs = Th.text(parent, Th.F.gold)
  fs:SetPoint("TOPLEFT", 24, y)
  return fs
end

-- The channel's state changes a moment after a join.
local function refreshSoon()
  C_Timer.After(1, function() Setup.refresh() end)
  C_Timer.After(3, function() Setup.refresh() end)
end

local function setRole(role)
  if not ns.char then return end
  ns.char.role = role
  Setup.refresh()
  ns.refresh()
end

local function setTarget(where)
  local s = ns.db.settings
  s.publishTo = where
  if where == "addon" then
    s.autoJoin = true
    ns.Channel.join()
    refreshSoon()
  end
  Setup.refresh()
  ns.refresh()
end

-- The name typed (if changed), then joining it.
local function joinChannel()
  w.chName:ClearFocus()
  local typed = w.chName:GetText()
  if typed ~= "" and typed:lower() ~= ns.Channel.name():lower() then
    ns.Channel.rename(typed)
  else
    ns.Channel.join()
  end
  ns.db.settings.autoJoin = true
  refreshSoon()
  Setup.refresh()
end

-- ---------------------------------------------------------------------------

local function buildPage1(p)
  w.h1 = heading(p, -58)
  w.intro = paragraph(p, -82)
  w.langLabel = Th.text(p, Th.F.muted)
  w.langLabel:SetPoint("TOPLEFT", 24, -132)
  w.lang = {}
  local prev
  for _, code in ipairs(ns.LANGUAGES) do
    local c = Th.chip(p, function()
      ns.db.settings.language = code
      Setup.refresh()
      ns.refresh()
    end)
    if prev then c:SetPoint("LEFT", prev, "RIGHT", 6, 0) else c:SetPoint("TOPLEFT", 24, -150) end
    w.lang[code], prev = c, c
  end
  w.roleLabel = Th.text(p, Th.F.muted)
  w.roleLabel:SetPoint("TOPLEFT", 24, -194)
  w.roles = {}
  local cw = math.floor((W - 48 - 2 * 10) / 3)
  for i, role in ipairs(ROLES) do
    local c = card(p, cw, 170, function() setRole(role) end)
    c:SetPoint("TOPLEFT", 24 + (i - 1) * (cw + 10), -214)
    w.roles[role] = c
  end
end

local function buildPage2(p)
  w.h2 = heading(p, -58)
  w.where = paragraph(p, -82)
  w.targets = {}
  local cw = math.floor((W - 48 - 10) / 2)
  for i, where in ipairs({ "trade", "addon" }) do
    local c = card(p, cw, 110, function() setTarget(where) end)
    c:SetPoint("TOPLEFT", 24 + (i - 1) * (cw + 10), -128)
    w.targets[where] = c
  end
  w.chLabel = Th.text(p, Th.F.muted)
  w.chLabel:SetPoint("TOPLEFT", 24, -264)
  w.chName = Th.input(p, 190)
  w.chName:SetPoint("TOPLEFT", 24, -282)
  w.chName:SetMaxLetters(30)
  w.chName:SetScript("OnEnterPressed", joinChannel)
  w.join = Th.button(p, 110, nil, "secondary")
  w.join:SetPoint("LEFT", w.chName, "RIGHT", 8, 0)
  w.join:SetScript("OnClick", joinChannel)
  w.chStatus = Th.text(p, Th.F.small)
  w.chStatus:SetPoint("LEFT", w.join, "RIGHT", 12, 0)
  w.auto = Th.chip(p, function()
    ns.db.settings.autoJoin = not ns.db.settings.autoJoin
    Setup.refresh()
  end)
  w.auto:SetPoint("TOPLEFT", 24, -318)
  w.tip = paragraph(p, -356, Th.F.muted)
end

local function buildPage3(p)
  w.h3 = heading(p, -58)
  w.next = paragraph(p, -86)
  w.commands = paragraph(p, -330, Th.F.muted)
end

local function build()
  frame = Th.window("ForeverCraftOrderSetup", W, H, "FULLSCREEN_DIALOG")
  frame:SetPoint("CENTER")
  -- closed in any way (the ×, Escape, Finish): the choices made are kept
  frame:HookScript("OnHide", function() Setup.done() end)

  for i, fill in ipairs({ buildPage1, buildPage2, buildPage3 }) do
    local p = CreateFrame("Frame", nil, frame)
    p:SetAllPoints()
    fill(p)
    pages[i] = p
  end

  local foot = Th.line(frame)
  foot:SetPoint("BOTTOMLEFT", 12, 50)
  foot:SetPoint("BOTTOMRIGHT", -12, 50)
  w.stepText = Th.text(frame, Th.F.muted)
  w.stepText:SetPoint("BOTTOMLEFT", 24, 20)
  w.nextBtn = Th.button(frame, 130, nil, "primary")
  w.nextBtn:SetHeight(28)
  w.nextBtn:SetPoint("BOTTOMRIGHT", -16, 12)
  w.nextBtn:SetScript("OnClick", function()
    if step < STEPS then Setup.show(step + 1) else Setup.finish() end
  end)
  w.backBtn = Th.button(frame, 110, nil, "secondary")
  w.backBtn:SetHeight(28)
  w.backBtn:SetPoint("RIGHT", w.nextBtn, "LEFT", -8, 0)
  w.backBtn:SetScript("OnClick", function() Setup.show(step - 1) end)
end

-- The next steps, for this role.
local function nextText(role)
  local lines = {}
  local function add(key) lines[#lines + 1] = "• " .. T(key) end
  if role ~= "buyer" then add("SETUP_NEXT_PROF") end
  if role ~= "buyer" then add("SETUP_NEXT_BOARD") end
  if role ~= "crafter" then add("SETUP_NEXT_ORDER") end
  if role ~= "crafter" then add("SETUP_NEXT_OFFERS") end
  if role ~= "buyer" then add("SETUP_NEXT_OFFER") end
  add("SETUP_NEXT_ARTISANS")
  if role == "buyer" then add("SETUP_NEXT_HIDDEN") end
  return table.concat(lines, "\n")
end

function Setup.refresh()
  if not (frame and frame:IsShown() and ns.db) then return end
  local s = ns.db.settings
  local role = ns.role()
  frame.title:SetText(T("SETUP_TITLE"))
  for i, p in ipairs(pages) do p:SetShown(i == step) end

  -- 1. language, role
  w.h1:SetText(T("SETUP_WELCOME"))
  w.intro:SetText(T("SETUP_INTRO"))
  w.langLabel:SetText(T("O_LANG"))
  for code, c in pairs(w.lang) do Th.setChip(c, ns.LANGUAGE_NAMES[code], ns.lang() == code) end
  w.roleLabel:SetText(T("SETUP_ROLE"))
  local chosen = ns.char and ns.char.role
  for _, r in ipairs(ROLES) do
    setCard(w.roles[r], T("ROLE_" .. r), T("ROLE_" .. r .. "_DESC"), chosen == r)
  end

  -- 2. where to post, the channel
  w.h2:SetText(T("SETUP_WHERE"))
  w.where:SetText(T("SETUP_WHERE_INTRO"))
  local toAddon = s.publishTo == "addon"
  setCard(w.targets.trade, T("SETUP_TRADE"), T("SETUP_TRADE_DESC"), not toAddon)
  setCard(w.targets.addon, T("SETUP_ADDON", ns.Channel.name()), T("SETUP_ADDON_DESC"), toAddon)
  w.chLabel:SetText(T("O_CHANNEL"))
  if not w.chName:HasFocus() then w.chName:SetText(ns.Channel.name()) end
  local id = ns.Channel.id()
  w.join:SetText(T("O_JOIN"))
  w.join:SetEnabled(id == nil)
  w.chStatus:SetText(id and T("O_CH_IN", id) or T("O_CH_OUT"))
  Th.setChip(w.auto, T("SETUP_AUTOJOIN"), s.autoJoin and true or false)
  w.tip:SetText(T("SETUP_CHANNEL_TIP"))

  -- 3. what next
  w.h3:SetText(T("SETUP_READY"))
  w.next:SetText(nextText(role))
  w.commands:SetText(T("SETUP_COMMANDS"))

  w.stepText:SetText(T("SETUP_STEP", step, STEPS))
  w.nextBtn:SetText(T(step < STEPS and "SETUP_NEXT" or "SETUP_FINISH"))
  w.backBtn:SetText(T("SETUP_BACK"))
  w.backBtn:SetShown(step > 1)
end

-- Opens the assistant on a step (1 by default).
function Setup.show(n)
  if not ns.db then return end
  if not frame then build() end
  step = math.max(1, math.min(STEPS, tonumber(n) or 1))
  frame:Show()
  Setup.refresh()
end

-- The assistant was gone through (or closed): not opened again by itself.
function Setup.done()
  if not ns.db then return end
  ns.db.setupDone = true
  if ns.char and not ns.char.role then ns.char.role = "both" end
  ns.refresh()
end

-- Finish: the choices are kept and the orders window opens.
function Setup.finish()
  Setup.done()
  if frame then frame:Hide() end
  if ns.UI then ns.UI.show() end
end

-- Not set up yet on this account, or this character has no role yet.
function Setup.needed()
  return ns.db ~= nil and ns.char ~= nil and (not ns.db.setupDone or ns.char.role == nil)
end

-- At login, once the screen has settled; never in combat (tried again a little later).
ns.onReady(function()
  local tries = 0
  local function try()
    if not Setup.needed() or (frame and frame:IsShown()) then return end
    if (InCombatLockdown and InCombatLockdown()) and tries < 30 then
      tries = tries + 1
      C_Timer.After(10, try)
      return
    end
    Setup.show(1)
  end
  C_Timer.After(5, try)
end)
