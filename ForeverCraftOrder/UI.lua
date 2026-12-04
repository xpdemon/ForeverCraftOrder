-- ForeverCraftOrder - UI: one window, three tabs.
--   board  other players' open orders (accept, whisper)
--   mine   the order form and this character's orders
--   jobs   orders this character accepted
-- Every text is set in UI.refresh, so a language change shows at once.
local ADDON, ns = ...

local UI = {}
ns.UI = UI

local T = function(...) return ns.T(...) end
local W, H, ROW_H = 640, 500, 44
local frame, scroll, content, emptyText, statusText, title, optionsButton
local TABS = { "board", "mine", "jobs" }
local LIST_TOP = { board = -96, mine = -204, jobs = -66 }
local MAX_REAGENTS = 8
local tabButtons, rows, form = {}, {}, {}
local current = "board"
local matsMode = 0
local provided = 0          -- reagents the buyer gives, bit i-1 for reagent i (see ns.reagents)
local formKey               -- the recipe in the form, to start its reagents afresh when it changes
local requested = {}

-- ---------------------------------------------------------------------------
-- helpers

local function whisper(name)
  local f = (ChatFrameUtil and ChatFrameUtil.SendTell) or ChatFrame_SendTell
  if type(f) == "function" then pcall(f, name, DEFAULT_CHAT_FRAME) end
end

local function invite(name)
  local f = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
  if type(f) == "function" then pcall(f, name) end
end

local function itemText(id, link, spellID)
  if spellID then return link or ns.spellLink(spellID) or ("|cff888888" .. T("ENCHANT_ID", spellID) .. "|r") end
  link = link or ns.itemLink(id)
  if link then return link end
  if id and not requested[id] then
    requested[id] = true
    ns.loadItem(id, ns.refresh)
  end
  return "|cff888888" .. T("ITEM_LOADING", tostring(id)) .. "|r"
end

local function detailText(o)
  return T("DETAIL", o.qty or 1, ns.matsText(o.mats, o), ns.goldText(o.tip))
end

local function reagentName(id)
  local name = ns.itemName(id)
  if name then return name end
  if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
  return T("ITEM_LOADING", tostring(id))
end

-- Tooltip lines: each reagent of the order, its count, and who brings it.
function UI.addReagentLines(o)
  local list = ns.reagents(o.itemID, o.spellID)
  if not list then return end
  local qty = o.qty or 1
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(qty > 1 and T("R_TITLE_QTY", qty) or T("R_TITLE"), 1, 0.82, 0)
  for i, r in ipairs(list) do
    local gives = o.mats and ns.givesReagent(o, i)
    local right, cr, cg, cb = "", 1, 1, 1
    if gives == true then right, cr, cg, cb = T("R_GIVEN"), 0.4, 1, 0.4
    elseif gives == false then right, cr, cg, cb = T("R_CRAFTER"), 1, 0.6, 0.25 end
    GameTooltip:AddDoubleLine(r.n * qty .. " x " .. reagentName(r.id), right, 1, 1, 1, cr, cg, cb)
  end
end

-- Every click in the window is a hardware event: the one moment the addon channel may be joined.
local function clicked(fn)
  return function(...)
    ns.Channel.maybeAutoJoin()
    return fn(...)
  end
end

-- A 1-pixel frame around f.
local function addBorder(f, r, g, b, a)
  local function edge()
    local t = f:CreateTexture(nil, "BORDER")
    t:SetColorTexture(r, g, b, a)
    return t
  end
  local top, bottom, left, right = edge(), edge(), edge(), edge()
  top:SetPoint("TOPLEFT"); top:SetPoint("TOPRIGHT"); top:SetHeight(1)
  bottom:SetPoint("BOTTOMLEFT"); bottom:SetPoint("BOTTOMRIGHT"); bottom:SetHeight(1)
  left:SetPoint("TOPLEFT"); left:SetPoint("BOTTOMLEFT"); left:SetWidth(1)
  right:SetPoint("TOPRIGHT"); right:SetPoint("BOTTOMRIGHT"); right:SetWidth(1)
end

-- Flat buttons: dark with a thin gold edge, or gold for the main action.
local STYLES = {
  normal  = { bg = { 0.10, 0.10, 0.10, 0.92 }, edge = { 0.55, 0.45, 0.20, 0.9 }, font = "GameFontNormal" },
  primary = { bg = { 0.42, 0.28, 0.02, 0.95 }, edge = { 1, 0.82, 0, 0.9 }, font = "GameFontHighlight" },
}

local function makeButton(parent, w, text, style)
  local s = STYLES[style or "normal"]
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, 22)
  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(s.bg[1], s.bg[2], s.bg[3], s.bg[4])
  addBorder(b, s.edge[1], s.edge[2], s.edge[3], s.edge[4])
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.12)
  local fs = b:CreateFontString(nil, "OVERLAY", s.font)
  fs:SetPoint("CENTER", 0, 0)
  b:SetFontString(fs)
  b:SetNormalFontObject(s.font)
  b:SetHighlightFontObject("GameFontHighlight")
  b:SetDisabledFontObject("GameFontDisable")
  b:SetScript("OnDisable", function(self) self:SetAlpha(0.55) end)
  b:SetScript("OnEnable", function(self) self:SetAlpha(1) end)
  b:SetText(text or "")
  return b
end

-- A dark panel with a thin edge, behind a group of controls.
local function makeCard(parent)
  local c = CreateFrame("Frame", nil, parent)
  local bg = c:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0, 0, 0, 0.35)
  addBorder(c, 1, 1, 1, 0.10)
  return c
end

-- Tabs: text with a gold line under the open one.
local function makeTab(parent, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(26)
  b.sel = b:CreateTexture(nil, "BACKGROUND")
  b.sel:SetAllPoints()
  b.sel:SetColorTexture(1, 0.82, 0, 0.10)
  b.line = b:CreateTexture(nil, "ARTWORK")
  b.line:SetPoint("BOTTOMLEFT"); b.line:SetPoint("BOTTOMRIGHT")
  b.line:SetHeight(2)
  b.line:SetColorTexture(1, 0.82, 0, 1)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.06)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  b.label:SetPoint("CENTER", 0, 1)
  b:SetScript("OnClick", clicked(onClick))
  return b
end

local function setTab(b, text, count, open)
  b.label:SetText(text .. "  " .. (count > 0 and "|cffffffff" or "|cff777777") .. count .. "|r")
  b.label:SetTextColor(open and 1 or 0.65, open and 0.82 or 0.65, open and 0 or 0.65)
  b.sel:SetShown(open)
  b.line:SetShown(open)
  b:SetWidth((b.label:GetStringWidth() or 100) + 28)
end

local function makeLabel(parent, text, font)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontNormalSmall")
  fs:SetText(text or "")
  return fs
end

local function makeBox(parent, w, numeric)
  local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  e:SetSize(w, 20)
  e:SetAutoFocus(false)
  if numeric then e:SetNumeric(true) end
  e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return e
end

-- A radio button with its label; the label is clickable too (see fitRadio).
local function makeRadio(parent, onClick)
  local r = CreateFrame("CheckButton", nil, parent, "UIRadioButtonTemplate")
  r:SetSize(16, 16)
  r.label = makeLabel(parent, "", "GameFontHighlightSmall")
  r.label:SetPoint("LEFT", r, "RIGHT", 4, 0)
  r:SetScript("OnClick", clicked(onClick))
  return r
end

local function fitRadio(r, text, checked)
  r.label:SetText(text)
  r:SetChecked(checked)
  r:SetHitRectInsets(0, -((r.label:GetStringWidth() or 0) + 6), 0, 0)
end

local function makeCheck(parent, onClick)
  local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  c:SetSize(24, 24)
  c.label = makeLabel(parent, "", "GameFontHighlightSmall")
  c.label:SetPoint("LEFT", c, "RIGHT", 2, 0)
  c:SetScript("OnClick", clicked(onClick))
  return c
end

-- ---------------------------------------------------------------------------
-- rows

local function getRow(i)
  if rows[i] then return rows[i] end
  local r = CreateFrame("Frame", nil, content)
  r:SetHeight(ROW_H)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
  r:SetPoint("RIGHT", content, "RIGHT", 0, 0)
  local bg = r:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.05 or 0.02)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(34, 34)
  r.icon:SetPoint("LEFT", 4, 0)
  r.name = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, 1)
  r.detail = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.detail:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
  r.meta = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.meta:SetPoint("TOPLEFT", r.detail, "BOTTOMLEFT", 0, -2)
  for _, fs in ipairs({ r.name, r.detail, r.meta }) do
    fs:SetWidth(280)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
  end
  r.buttons = {}
  for b = 1, 3 do
    local btn = makeButton(r, 82, nil, b == 1 and "primary" or nil)
    if b == 1 then btn:SetPoint("RIGHT", r, "RIGHT", -4, 0)
    else btn:SetPoint("RIGHT", r.buttons[b - 1], "LEFT", -2, 0) end
    r.buttons[b] = btn
  end
  r:EnableMouse(true)
  r:SetScript("OnEnter", function(self)
    if not (self.itemID or self.spellID) then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.spellID then GameTooltip:SetSpellByID(self.spellID) else GameTooltip:SetItemByID(self.itemID) end
    if self.order then UI.addReagentLines(self.order) end
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rows[i] = r
  return r
end

-- d = { itemID or spellID, name, detail, meta, actions = { {label, fn, disabled}, ... } } (actions right to left)
local function setRow(r, d)
  r.itemID, r.spellID, r.order = d.itemID, d.spellID, d.order
  r.icon:SetTexture(ns.craftIcon(d))
  r.name:SetText(d.name)
  r.detail:SetText(d.detail)
  r.meta:SetText(d.meta)
  for b = 1, 3 do
    local btn, a = r.buttons[b], d.actions[b]
    if a then
      btn:SetText(a.label)
      btn:SetScript("OnClick", clicked(a.fn))
      btn:SetEnabled(not a.disabled)
      btn:Show()
    else
      btn:Hide()
    end
  end
  r:Show()
end

-- ---------------------------------------------------------------------------
-- the three lists

local function boardData()
  local only = ns.db.settings.onlyCraftable
  local filter = only and function(s) return ns.Recipes.canCraft(s.itemID, s.spellID) == true end or nil
  local out = {}
  for _, s in ipairs(ns.Orders.board(filter)) do
    local k = ns.Orders.key(s.owner, s.id)
    local can = ns.Recipes.canCraft(s.itemID, s.spellID)
    local craft = can == true and ("   |cff40ff40" .. T("CAN_CRAFT") .. "|r")
      or (can == false and ("   |cff888888" .. T("CANT_CRAFT") .. "|r") or "")
    out[#out + 1] = {
      itemID = s.itemID, spellID = s.spellID, order = s,
      name = itemText(s.itemID, s.link, s.spellID),
      detail = detailText(s) .. craft,
      meta = ns.shortName(s.owner) .. " · " .. ns.ageText(s.postedAt) .. (s.via == "sync" and (" · " .. T("RELAYED")) or "")
        .. (s.via == "test" and (" · |cffff80ff" .. T("TEST_TAG") .. "|r") or ""),
      actions = {
        { label = s.state == "pending" and T("WAITING") or T("ACCEPT"), disabled = s.state == "pending",
          fn = function() ns.Orders.accept(k) end },
        { label = T("WHISPER"), fn = function() whisper(s.owner) end },
      },
    }
  end
  local empty = "EMPTY_BOARD"
  if only then empty = #ns.Recipes.professions() == 0 and "EMPTY_BOARD_NOPROF" or "EMPTY_BOARD_ONLY" end
  return out, T(empty)
end

local function mineData()
  local out = {}
  for _, o in ipairs(ns.Orders.ownList()) do
    local id = o.id
    local meta, actions
    if o.status == "draft" then
      meta = T("ST_DRAFT")
      actions = {
        { label = T("PUBLISH"), fn = function() ns.Orders.republish(id) end },
        { label = T("CANCEL"), fn = function() ns.Orders.cancel(id) end },
      }
    elseif o.status == "taken" then
      meta = T("ST_TAKEN", ns.shortName(o.taker), ns.ageText(o.takenAt))
      actions = {
        { label = T("DONE_BTN"), fn = function() ns.Orders.complete(id) end },
        { label = T("WHISPER"), fn = function() whisper(o.taker) end },
        { label = T("CANCEL"), fn = function() ns.Orders.cancel(id) end },
      }
    else
      meta = T("ST_OPEN", ns.ageText(o.postedAt)) .. (ns.Orders.isExpired(o) and T("ST_EXPIRED") or "")
      actions = {
        { label = T("REPUBLISH"), fn = function() ns.Orders.republish(id) end },
        { label = T("CANCEL"), fn = function() ns.Orders.cancel(id) end },
      }
    end
    out[#out + 1] = { itemID = o.itemID, spellID = o.spellID, order = o, name = itemText(o.itemID, o.link, o.spellID),
      detail = detailText(o), meta = meta, actions = actions }
  end
  return out, T("EMPTY_MINE")
end

local function jobsData()
  local out = {}
  for _, s in ipairs(ns.Orders.jobs()) do
    local k = ns.Orders.key(s.owner, s.id)
    out[#out + 1] = {
      itemID = s.itemID, spellID = s.spellID, order = s,
      name = itemText(s.itemID, s.link, s.spellID),
      detail = detailText(s),
      meta = T("JOB_META", ns.shortName(s.owner), ns.ageText(s.acceptedAt)),
      actions = {
        { label = T("WHISPER"), fn = function() whisper(s.owner) end },
        { label = T("INVITE"), fn = function() invite(s.owner) end },
        { label = T("GIVE_UP"), fn = function() ns.Orders.release(k) end },
      },
    }
  end
  return out, T("EMPTY_JOBS")
end

local DATA = { board = boardData, mine = mineData, jobs = jobsData }

-- ---------------------------------------------------------------------------
-- order form (mine)

-- The reagents of the recipe in the form (nil if none chosen or unknown), and the recipe.
local function formReagents()
  local craft = ns.craftFromText(form.item:GetText())
  return craft and ns.reagents(craft.itemID, craft.spellID), craft
end

local function allMask(list) return 2 ^ #list - 1 end

local function refreshReagents()
  local list, craft = formReagents()
  local key = craft and (craft.spellID and ("e" .. craft.spellID) or craft.itemID)
  if key ~= formKey then
    -- another recipe: its reagents follow the choice made above
    formKey = key
    provided = (list and matsMode == 1) and allMask(list) or 0
  end
  local qty = tonumber(form.qty:GetText()) or 1
  form.rLabel:SetText(T("F_REAGENTS"))
  for i = 1, MAX_REAGENTS do
    local b, r = form.reagents[i], list and list[i]
    if r then
      local given = math.floor(provided / 2 ^ (i - 1)) % 2 == 1
      b.reagent = r
      b.given = given
      b.icon:SetTexture(ns.itemIcon(r.id) or 134400)
      b.icon:SetDesaturated(not given)
      b.icon:SetAlpha(given and 1 or 0.45)
      b.check:SetShown(given)
      b.count:SetText(r.n * qty)
      b:Show()
    else
      b.reagent = nil
      b:Hide()
    end
  end
  if not craft then form.rHint:SetText("|cff888888" .. T("F_REAGENTS_NONE") .. "|r")
  elseif not list then
    local many = ns.REAGENTS and ns.REAGENTS[craft.spellID and ("e" .. craft.spellID) or craft.itemID] == false
    form.rHint:SetText("|cff888888" .. T(many and "F_REAGENTS_MANY" or "F_REAGENTS_UNKNOWN") .. "|r")
  else form.rHint:SetText("|cff888888" .. T("F_REAGENTS_HINT") .. "|r") end
  form.rHint:ClearAllPoints()
  if list then form.rHint:SetPoint("LEFT", form.reagents[math.min(#list, MAX_REAGENTS)], "RIGHT", 10, 0)
  else form.rHint:SetPoint("LEFT", form.rLabel, "LEFT", 100, 0) end
end

local function refreshForm()
  refreshReagents()
  form.l1:SetText(T("F_ITEM"))
  form.l2:SetText(T("F_QTY"))
  form.l3:SetText(T("F_TIP"))
  form.matsLabel:SetText(T("F_MATS_LABEL"))
  for m = 0, 2 do fitRadio(form.mats[m], ns.matsText(m), matsMode == m) end
  form.targetLabel:SetText(T("F_TARGET_LABEL"))
  local toAddon = ns.db.settings.publishTo == "addon"
  local tradeText = T("F_TARGET_TRADE") .. (ns.Chat.tradeChannel() and "" or ("|cff888888" .. T("F_TRADE_OFF") .. "|r"))
  local chID = ns.Channel.id()
  local addonText = T("F_TARGET_ADDON", ns.Channel.name())
    .. (chID and (" |cff888888(" .. chID .. ")|r") or ("|cff888888" .. T("F_ADDON_OFF") .. "|r"))
  fitRadio(form.toTrade, tradeText, not toAddon)
  fitRadio(form.toAddon, addonText, toAddon)
  form.publish:SetText(T("PUBLISH"))
  form.catalog:SetText(T("CAT_BUTTON"))
  local craft = ns.craftFromText(form.item:GetText())
  form.preview:SetTexture(craft and ns.craftIcon(craft) or nil)
end

local function done()
  form.item:SetText("")
  form.qty:SetText("1")
end

local function publish()
  local text = form.item:GetText()
  local craft = ns.craftFromText(text)
  if not craft then ns.say(T("F_NEED_ITEM")); return end
  local qty = tonumber(form.qty:GetText()) or 1
  local tip = tonumber(form.tip:GetText()) or 0
  if ns.db.settings.publishTo == "addon" then ns.Channel.join() end -- now, while we have the click
  if craft.spellID then
    -- the game's own link: the one shift-clicked into the box, else GetSpellLink's
    local link = ns.linkInText(text)
    if not (link and ns.craftFromText(link).spellID == craft.spellID) then link = ns.spellLink(craft.spellID) end
    if not link then ns.say(T("F_NOT_FOUND", craft.spellID)); return end
    local o, err = ns.Orders.create(nil, link, qty, matsMode, tip, craft.spellID, provided)
    if not o then ns.say(T("F_FAILED", err)); return end
    done()
    return
  end
  local id = craft.itemID
  ns.loadItem(id, function()
    local link = ns.itemLink(id)
    if not link then ns.say(T("F_NOT_FOUND", id)); return end
    local o, err = ns.Orders.create(id, link, qty, matsMode, tip, nil, provided)
    if not o then ns.say(T("F_FAILED", err)); return end
    done()
  end)
end

local function itemFromCursor(self)
  if not GetCursorInfo then return end
  local kind, id, link = GetCursorInfo()
  if kind == "item" then
    self:SetText(link or tostring(id))
    ClearCursor()
  end
end

local function buildForm()
  local p = CreateFrame("Frame", nil, frame)
  p:SetPoint("TOPLEFT", 22, -72)
  p:SetPoint("TOPRIGHT", -22, -72)
  p:SetHeight(122)
  form.panel = p
  form.card = makeCard(frame)
  form.card:SetPoint("TOPLEFT", p, "TOPLEFT", -10, 8)
  form.card:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 10, -2)
  p:SetFrameLevel((form.card:GetFrameLevel() or 1) + 2) -- the controls above the card

  form.l1 = makeLabel(p)
  form.l1:SetPoint("TOPLEFT", 0, -4)
  form.item = makeBox(p, 200)
  form.item:SetPoint("LEFT", form.l1, "RIGHT", 12, 0)
  form.item:SetScript("OnTextChanged", refreshForm)
  form.item:SetScript("OnReceiveDrag", itemFromCursor)
  form.item:SetScript("OnMouseUp", itemFromCursor)
  form.item:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText(T("F_ITEM_TT_TITLE"))
    GameTooltip:AddLine(T("F_ITEM_TT"), 1, 1, 1)
    GameTooltip:Show()
  end)
  form.item:SetScript("OnLeave", function() GameTooltip:Hide() end)
  form.preview = p:CreateTexture(nil, "ARTWORK")
  form.preview:SetSize(20, 20)
  form.preview:SetPoint("LEFT", form.item, "RIGHT", 4, 0)

  form.l2 = makeLabel(p)
  form.l2:SetPoint("LEFT", form.preview, "RIGHT", 14, 0)
  form.qty = makeBox(p, 36, true)
  form.qty:SetPoint("LEFT", form.l2, "RIGHT", 8, 0)
  form.qty:SetText("1")
  form.qty:SetScript("OnTextChanged", function() refreshReagents() end)

  form.l3 = makeLabel(p)
  form.l3:SetPoint("LEFT", form.qty, "RIGHT", 14, 0)
  form.tip = makeBox(p, 56, true)
  form.tip:SetPoint("LEFT", form.l3, "RIGHT", 8, 0)
  form.tip:SetText("0")

  -- mats: three visible choices
  form.matsLabel = makeLabel(p)
  form.matsLabel:SetPoint("LEFT", p, "TOPLEFT", 0, -36)
  form.mats = {}
  for m = 0, 2 do
    local r = makeRadio(p, function() UI.setMats(m) end)
    if m == 0 then r:SetPoint("LEFT", p, "TOPLEFT", 100, -36)
    else r:SetPoint("LEFT", form.mats[m - 1].label, "RIGHT", 18, 0) end
    form.mats[m] = r
  end

  -- where the line goes: two visible choices
  form.targetLabel = makeLabel(p)
  form.targetLabel:SetPoint("LEFT", p, "TOPLEFT", 0, -62)
  form.toTrade = makeRadio(p, function() ns.Chat.setTarget("trade") end)
  form.toTrade:SetPoint("LEFT", p, "TOPLEFT", 100, -62)
  form.toAddon = makeRadio(p, function() ns.Chat.setTarget("addon") end)
  form.toAddon:SetPoint("LEFT", form.toTrade.label, "RIGHT", 18, 0)

  -- reagents of the recipe: a click says who brings each one
  form.rLabel = makeLabel(p)
  form.rLabel:SetPoint("LEFT", p, "TOPLEFT", 0, -98)
  form.reagents = {}
  for i = 1, MAX_REAGENTS do
    local b = CreateFrame("Button", nil, p)
    b:SetSize(28, 28)
    if i == 1 then b:SetPoint("LEFT", p, "TOPLEFT", 100, -98)
    else b:SetPoint("LEFT", form.reagents[i - 1], "RIGHT", 4, 0) end
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.check = b:CreateTexture(nil, "OVERLAY")
    b.check:SetSize(14, 14)
    b.check:SetPoint("TOPRIGHT", 4, 4)
    b.check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.count:SetPoint("BOTTOMRIGHT", -1, 1)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.2)
    b:SetScript("OnClick", clicked(function() UI.toggleReagent(i) end))
    b:SetScript("OnEnter", function(self)
      if not self.reagent then return end
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:SetItemByID(self.reagent.id)
      GameTooltip:AddLine(" ")
      if self.given then GameTooltip:AddLine(T("R_YOU_GIVE"), 0.4, 1, 0.4)
      else GameTooltip:AddLine(T("R_CRAFTER_GIVES"), 1, 0.6, 0.25) end
      GameTooltip:AddLine(T("R_CLICK"), 0.8, 0.8, 0.8)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:Hide()
    form.reagents[i] = b
  end
  form.rHint = makeLabel(p, "", "GameFontHighlightSmall")

  form.publish = makeButton(p, 120, nil, "primary")
  form.publish:SetPoint("RIGHT", p, "TOPRIGHT", 0, -36)
  form.publish:SetScript("OnClick", clicked(publish))

  form.catalog = makeButton(p, 120)
  form.catalog:SetPoint("RIGHT", p, "TOPRIGHT", 0, -62)
  form.catalog:SetScript("OnClick", clicked(function() ns.Browse.toggle() end))
  form.catalog:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(T("CAT_BUTTON"))
    GameTooltip:AddLine(T("CAT_BUTTON_TT"), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  form.catalog:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- shift-click on an item or an enchant while our box has the focus puts its link there
  local function onInsert(text)
    if form.item:HasFocus() and type(text) == "string"
       and (text:find("|Hitem:", 1, true) or text:find("|Henchant:", 1, true) or text:find("|Hspell:", 1, true)) then
      form.item:SetText(text)
    end
  end
  if ChatFrameUtil and type(ChatFrameUtil.InsertLink) == "function" then hooksecurefunc(ChatFrameUtil, "InsertLink", onInsert) end
  if type(ChatEdit_InsertLink) == "function" then hooksecurefunc("ChatEdit_InsertLink", onInsert) end
end

-- ---------------------------------------------------------------------------
-- window

local function build()
  frame = CreateFrame("Frame", "ForeverCraftOrderFrame", UIParent, "BasicFrameTemplateWithInset")
  frame:SetSize(W, H)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetScript("OnShow", function() UI.refresh() end)
  frame:Hide()
  table.insert(UISpecialFrames, "ForeverCraftOrderFrame")

  title = makeLabel(frame, "", "GameFontHighlight")
  title:SetPoint("TOP", 0, -5)

  local prev
  for _, t in ipairs(TABS) do
    local b = makeTab(frame, function() current = t; UI.refresh() end)
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 2, 0) else b:SetPoint("TOPLEFT", 14, -28) end
    tabButtons[t] = b
    prev = b
  end
  local sep = frame:CreateTexture(nil, "ARTWORK")
  sep:SetColorTexture(1, 1, 1, 0.12)
  sep:SetPoint("TOPLEFT", 12, -54)
  sep:SetPoint("TOPRIGHT", -12, -54)
  sep:SetHeight(1)
  optionsButton = makeButton(frame, 90)
  optionsButton:SetPoint("TOPRIGHT", -14, -29)
  optionsButton:SetScript("OnClick", clicked(function() ns.Options.open() end))

  -- board options
  form.board = CreateFrame("Frame", nil, frame)
  form.board:SetPoint("TOPLEFT", 12, -62)
  form.board:SetPoint("TOPRIGHT", -12, -62)
  form.board:SetHeight(28)
  form.only = makeCheck(form.board, function(self)
    ns.db.settings.onlyCraftable = self:GetChecked() and true or false
    UI.refresh()
  end)
  form.only:SetPoint("TOPLEFT", 0, 0)
  form.sync = makeButton(form.board, 120)
  form.sync:SetPoint("TOPRIGHT", 0, -1)
  form.sync:SetScript("OnClick", clicked(function() ns.Orders.requestSync(true) end))

  buildForm()

  scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("BOTTOMRIGHT", -32, 34)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(W - 50, 10)
  scroll:SetScrollChild(content)

  emptyText = makeLabel(frame, "", "GameFontDisable")
  emptyText:SetPoint("CENTER", scroll, "CENTER", 0, 0)
  emptyText:SetWidth(W - 80)

  statusText = makeLabel(frame, "", "GameFontDisableSmall")
  statusText:SetPoint("BOTTOMLEFT", 16, 14)
  statusText:SetPoint("BOTTOMRIGHT", -16, 14)
  statusText:SetJustifyH("LEFT")
end

function UI.refresh()
  if not (frame and frame:IsShown() and ns.char) then return end
  if current ~= "mine" then ns.Orders.verifyBoard() end -- answers come back through ns.refresh

  title:SetText(T("TITLE"))
  optionsButton:SetText(T("OPTIONS"))
  form.only.label:SetText(T("ONLY_CRAFTABLE"))
  form.sync:SetText(T("SYNC"))

  local counts = { board = #ns.Orders.board(), mine = #ns.Orders.ownList(), jobs = #ns.Orders.jobs() }
  for t, b in pairs(tabButtons) do setTab(b, T("TAB_" .. t), counts[t], t == current) end

  form.board:SetShown(current == "board")
  form.panel:SetShown(current == "mine")
  form.card:SetShown(current == "mine")
  form.only:SetChecked(ns.db.settings.onlyCraftable)
  if current == "mine" then refreshForm() end

  scroll:ClearAllPoints()
  scroll:SetPoint("TOPLEFT", 12, LIST_TOP[current])
  scroll:SetPoint("BOTTOMRIGHT", -32, 34)

  local data, empty = DATA[current]()
  for i, d in ipairs(data) do setRow(getRow(i), d) end
  for i = #data + 1, #rows do rows[i]:Hide() end
  content:SetHeight(math.max(10, #data * ROW_H))
  emptyText:SetText(#data == 0 and empty or "")

  local status
  if current == "mine" then
    status = T("STATUS_MINE", counts.mine, ns.MAX_OWN, ns.db.settings.expireMinutes)
  else
    local profs = ns.Recipes.professions()
    status = #profs > 0 and T("STATUS_PROFS", table.concat(profs, ", ")) or T("STATUS_NOPROF")
  end
  statusText:SetText(status)
end

-- Both come from a slash command or a click: the addon channel may be joined here.
function UI.toggle()
  ns.Channel.maybeAutoJoin()
  if not frame then build() end
  frame:SetShown(not frame:IsShown())
end

-- A recipe picked in the catalog: its link goes into the order form.
function UI.useCraft(link)
  UI.show("mine")
  form.item:SetText(link)
  form.qty:SetFocus()
end

function UI.formItemText() return form.item and form.item:GetText() or "" end

-- Mats choice in the form: none, all, or some (then the reagents say which).
function UI.setMats(m)
  matsMode = m
  local list = formReagents()
  if list then
    if m == 0 then provided = 0 elseif m == 1 then provided = allMask(list) end
  end
  refreshForm()
end

-- A reagent clicked: the buyer gives it, or not; the mats choice follows.
function UI.toggleReagent(i)
  local list = formReagents()
  if not (list and list[i]) then return end
  local bit = 2 ^ (i - 1)
  if math.floor(provided / bit) % 2 == 1 then provided = provided - bit else provided = provided + bit end
  matsMode = provided == 0 and 0 or (provided == allMask(list) and 1 or 2)
  refreshForm()
end

function UI.formMats() return matsMode, provided end

-- Opens the window on a tab ("board", "mine" or "jobs").
function UI.show(tab)
  ns.Channel.maybeAutoJoin()
  if not frame then build() end
  if tab and DATA[tab] then current = tab end
  frame:Show()
  UI.refresh()
end
