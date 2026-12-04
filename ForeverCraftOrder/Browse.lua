-- ForeverCraftOrder - Browse: the catalog window. Every recipe of the game by profession,
-- with a search; a click puts the item (or enchant) in the order form. Nothing is needed
-- beforehand: the game makes the link from the ID. Known crafters (Crafters.lua) show
-- next to each recipe.
--
--  +------------------+--------------------------------------------------------+
--  | All professions  | [search.........]                         35 recipes   |
--  | Blacksmithing 506|  Recipe                                   Crafters     |
--  | Tailoring     471|  [i] Copper Bracers                       2 crafters   |
--  | ...              |      Blacksmithing · Mail                 You can make |
--  +------------------+--------------------------------------------------------+
local ADDON, ns = ...

local Browse = {}
ns.Browse = Browse

local T = function(...) return ns.T(...) end
local W, H = 720, 540
local LEFT_W = 170          -- profession list
local ROW_H, MAX_ROWS = 38, 200
local RIGHT_W = 130         -- crafters column
local frame, search, scroll, content, emptyText, countText, loadText, title, headName, headWho
local profButtons, rows = {}, {}
local selected = 0          -- index in ns.CATALOG, 0 = every profession
local requested = {}        -- item IDs whose data was asked from the server
local REQUESTS = 60         -- new item requests per refresh (the next ones come as names arrive)
local refreshPending = false

local GetItemInfoInstantF = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local GetQualityF = (C_Item and C_Item.GetItemQualityByID) or nil

local function profName(p)
  return ns.lang() == "FR" and p.frFR or p.enUS
end

local function spellName(id)
  if C_Spell and C_Spell.GetSpellName then
    local ok, n = pcall(C_Spell.GetSpellName, id)
    if ok and ns.str(n) then return n end
  end
  if GetSpellInfo then
    local ok, n = pcall(GetSpellInfo, id)
    if ok and ns.str(n) then return n end
  end
  return nil
end

-- the item's subclass ("Plate", "Cloth"...), from the client's own data, at once
local function itemKind(id)
  if type(GetItemInfoInstantF) ~= "function" then return "" end
  local ok, _, _, subType = pcall(GetItemInfoInstantF, id)
  return ok and ns.str(subType) or ""
end

-- the item's quality color, as in bags and tooltips
local function qualityColor(id)
  local q
  if GetQualityF then
    local ok, v = pcall(GetQualityF, id)
    if ok then q = v end
  end
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if c and c.r then return c.r, c.g, c.b end
  return 1, 1, 1
end

-- names already read (a search runs on every key typed: thousands of lookups otherwise)
local itemNames, spellNames = {}, {}

-- entries: { itemID or spellID, name (nil while loading), prof }
local function entries()
  local out = {}
  for i, p in ipairs(ns.CATALOG or {}) do
    if selected == 0 or selected == i then
      for _, id in ipairs(p.items) do
        itemNames[id] = itemNames[id] or ns.itemName(id)
        out[#out + 1] = { itemID = id, name = itemNames[id], prof = p }
      end
      for _, id in ipairs(p.enchants) do
        spellNames[id] = spellNames[id] or spellName(id)
        out[#out + 1] = { spellID = id, name = spellNames[id], prof = p }
      end
    end
  end
  return out
end

-- The list shown: matching the search, named ones first (by name), loading ones last.
function Browse.results(text)
  text = (text or ""):lower()
  local list, loading, budget = {}, 0, REQUESTS
  for _, e in ipairs(entries()) do
    if not e.name then
      loading = loading + 1
      if e.itemID and not requested[e.itemID] and budget > 0 then
        budget = budget - 1
        requested[e.itemID] = true
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, e.itemID) end
      end
      if text == "" then list[#list + 1] = e end
    elseif text == "" or e.name:lower():find(text, 1, true) then
      list[#list + 1] = e
    end
  end
  table.sort(list, function(a, b)
    if (a.name ~= nil) ~= (b.name ~= nil) then return a.name ~= nil end
    if a.name and b.name and a.name ~= b.name then return a.name < b.name end
    return (a.itemID or a.spellID) < (b.itemID or b.spellID)
  end)
  return list, loading
end

-- A recipe picked: its link goes into the order form.
function Browse.pick(e)
  if e.spellID then
    local link = ns.spellLink(e.spellID)
    if link and ns.UI then ns.UI.useCraft(link) end
    if frame then frame:Hide() end
    return
  end
  ns.loadItem(e.itemID, function()
    local link = ns.itemLink(e.itemID)
    if link and ns.UI then ns.UI.useCraft(link) end
  end)
  if frame then frame:Hide() end
end

-- ---------------------------------------------------------------------------
-- rows

local function showTooltip(self)
  local e = self.entry
  if not e then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if e.spellID then GameTooltip:SetSpellByID(e.spellID) else GameTooltip:SetItemByID(e.itemID) end
  local who = ns.Crafters and ns.Crafters.who(e.itemID, e.spellID) or {}
  if #who > 0 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(T("CAT_CRAFTERS_TT"), 0.4, 1, 0.4)
    for i = 1, math.min(#who, 10) do GameTooltip:AddLine(ns.shortName(who[i]), 1, 1, 1) end
    if #who > 10 then GameTooltip:AddLine("...", 1, 1, 1) end
  end
  if ns.UI then ns.UI.addReagentLines({ itemID = e.itemID, spellID = e.spellID, qty = 1 }) end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(T("CAT_PICK_TT"), 0.8, 0.8, 0.8)
  GameTooltip:Show()
end

local function text(parent, font, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", font)
  fs:SetJustifyH(justify or "LEFT")
  fs:SetWordWrap(false)
  return fs
end

local function getRow(i)
  if rows[i] then return rows[i] end
  local r = CreateFrame("Button", nil, content)
  r:SetHeight(ROW_H)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
  r:SetPoint("RIGHT", content, "RIGHT", 0, 0)
  local bg = r:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.06 or 0.02)
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 0.82, 0, 0.15)

  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(30, 30)
  r.icon:SetPoint("LEFT", 4, 0)

  -- right column: known crafters, and whether this character can make it
  r.who = text(r, "GameFontHighlightSmall", "RIGHT")
  r.who:SetPoint("TOPRIGHT", r, "TOPRIGHT", -8, -5)
  r.who:SetWidth(RIGHT_W)
  r.mine = text(r, "GameFontHighlightSmall", "RIGHT")
  r.mine:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", -8, 5)
  r.mine:SetWidth(RIGHT_W)

  -- name on top, profession and kind below, both stopping before the right column
  r.name = text(r, "GameFontNormal")
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, -1)
  r.name:SetPoint("RIGHT", r, "RIGHT", -(RIGHT_W + 16), 0)
  r.kind = text(r, "GameFontDisableSmall")
  r.kind:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 8, 1)
  r.kind:SetPoint("RIGHT", r, "RIGHT", -(RIGHT_W + 16), 0)

  r:SetScript("OnClick", function(self) if self.entry then Browse.pick(self.entry) end end)
  r:SetScript("OnEnter", showTooltip)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rows[i] = r
  return r
end

local function setRow(r, e)
  r.entry = e
  r.icon:SetTexture(ns.craftIcon(e))
  if e.name then
    r.name:SetText(e.name)
    if e.itemID then r.name:SetTextColor(qualityColor(e.itemID)) else r.name:SetTextColor(1, 0.82, 0) end
  else
    r.name:SetText(T("ITEM_LOADING", tostring(e.itemID or e.spellID)))
    r.name:SetTextColor(0.5, 0.5, 0.5)
  end
  local kind = e.spellID and T("CAT_ENCHANT") or itemKind(e.itemID)
  local where = profName(e.prof)
  r.kind:SetText(kind ~= "" and (where .. "  ·  " .. kind) or where)

  local n = ns.Crafters and #ns.Crafters.who(e.itemID, e.spellID) or 0
  if n > 0 then
    r.who:SetText("|cff40ff40" .. (n == 1 and T("CAT_CRAFTER_1") or T("CAT_CRAFTERS", n)) .. "|r")
  else
    r.who:SetText("|cff666666" .. T("CAT_NO_CRAFTER") .. "|r")
  end
  r.mine:SetText(ns.Recipes.canCraft(e.itemID, e.spellID) and ("|cffffd100" .. T("CAN_CRAFT") .. "|r") or "")
  r:Show()
end

-- ---------------------------------------------------------------------------
-- profession list

local function profCount(i)
  local p = ns.CATALOG[i]
  return #p.items + #p.enchants
end

local function makeProfButton(i)
  local b = CreateFrame("Button", nil, frame)
  b:SetSize(LEFT_W - 12, 22)
  b:SetPoint("TOPLEFT", 12, -34 - i * 24 - (i > 0 and 6 or 0))
  b.sel = b:CreateTexture(nil, "BACKGROUND")
  b.sel:SetAllPoints()
  b.sel:SetColorTexture(1, 0.82, 0, 0.22)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.08)
  b.label = text(b, "GameFontHighlight")
  b.label:SetPoint("LEFT", 8, 0)
  b.count = text(b, "GameFontDisableSmall", "RIGHT")
  b.count:SetPoint("RIGHT", -6, 0)
  b:SetScript("OnClick", function()
    selected = i
    if scroll.SetVerticalScroll then scroll:SetVerticalScroll(0) end
    Browse.refresh()
  end)
  return b
end

-- ---------------------------------------------------------------------------

function Browse.refresh()
  if not (frame and frame:IsShown()) then return end
  title:SetText(T("CAT_TITLE"))
  local total = 0
  for i, p in ipairs(ns.CATALOG) do total = total + #p.items + #p.enchants end
  for i, b in pairs(profButtons) do
    b.label:SetText(i == 0 and T("CAT_ALL") or profName(ns.CATALOG[i]))
    b.count:SetText(i == 0 and total or profCount(i))
    b.sel:SetShown(i == selected)
    if i == selected then b.label:SetTextColor(1, 0.82, 0) else b.label:SetTextColor(1, 1, 1) end
  end
  if type(search.Instructions) == "table" then search.Instructions:SetText(T("CAT_SEARCH_HINT")) end
  headName:SetText(T("CAT_HEAD_RECIPE"))
  headWho:SetText(T("CAT_HEAD_WHO"))

  local list, loading = Browse.results(search:GetText())
  local shown = math.min(#list, MAX_ROWS)
  for i = 1, shown do setRow(getRow(i), list[i]) end
  for i = shown + 1, #rows do rows[i]:Hide() end
  content:SetHeight(math.max(10, shown * ROW_H))
  emptyText:SetText(#list == 0 and T("CAT_EMPTY") or "")
  countText:SetText(#list > MAX_ROWS and T("CAT_MORE", #list) or T("CAT_COUNT", #list))
  loadText:SetText(loading > 0 and T("CAT_LOADING", loading) or "")
end

-- item names arrive one by one from the server: one refresh for a burst of them
function Browse.refreshSoon()
  if refreshPending or not (frame and frame:IsShown()) then return end
  refreshPending = true
  C_Timer.After(0.3, function()
    refreshPending = false
    Browse.refresh()
  end)
end
ns.on("GET_ITEM_INFO_RECEIVED", Browse.refreshSoon)

local function makeSearch()
  -- the game's search box (magnifier, grey hint, clear button) when it has one
  local ok, box = pcall(CreateFrame, "EditBox", nil, frame, "SearchBoxTemplate")
  if not ok or not box then
    box = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
  end
  box:SetSize(260, 22)
  box:SetAutoFocus(false)
  box:SetPoint("TOPLEFT", LEFT_W + 20, -34)
  box:HookScript("OnTextChanged", function() Browse.refresh() end)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
  return box
end

local function build()
  frame = CreateFrame("Frame", "ForeverCraftOrderCatalog", UIParent, "BasicFrameTemplateWithInset")
  frame:SetSize(W, H)
  frame:SetPoint("CENTER", 40, -20)
  frame:SetFrameStrata("DIALOG")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetScript("OnShow", Browse.refresh)
  frame:Hide()
  table.insert(UISpecialFrames, "ForeverCraftOrderCatalog")

  title = text(frame, "GameFontHighlight", "CENTER")
  title:SetPoint("TOP", 0, -5)

  -- left: professions, with a separator line
  for i = 0, #(ns.CATALOG or {}) do profButtons[i] = makeProfButton(i) end
  local sep = frame:CreateTexture(nil, "ARTWORK")
  sep:SetColorTexture(1, 1, 1, 0.12)
  sep:SetPoint("TOPLEFT", LEFT_W + 6, -30)
  sep:SetPoint("BOTTOMLEFT", LEFT_W + 6, 10)
  sep:SetWidth(1)

  search = makeSearch()
  countText = text(frame, "GameFontHighlightSmall", "RIGHT")
  countText:SetPoint("TOPRIGHT", -32, -40)

  -- column titles
  headName = text(frame, "GameFontNormalSmall")
  headName:SetPoint("TOPLEFT", LEFT_W + 20, -66)
  headWho = text(frame, "GameFontNormalSmall", "RIGHT")
  headWho:SetPoint("TOPRIGHT", -40, -66)

  scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", LEFT_W + 14, -82)
  scroll:SetPoint("BOTTOMRIGHT", -32, 30)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(W - LEFT_W - 50, 10)
  scroll:SetScrollChild(content)

  loadText = text(frame, "GameFontDisableSmall")
  loadText:SetPoint("BOTTOMLEFT", LEFT_W + 20, 12)
  loadText:SetPoint("BOTTOMRIGHT", -32, 12)

  emptyText = text(frame, "GameFontDisable", "CENTER")
  emptyText:SetPoint("CENTER", scroll, "CENTER", 0, 0)
end

function Browse.toggle()
  if not frame then build() end
  frame:SetShown(not frame:IsShown())
end

function Browse.show()
  if not frame then build() end
  frame:Show()
  Browse.refresh()
end
