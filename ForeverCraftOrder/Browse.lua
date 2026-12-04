-- ForeverCraftOrder - Browse: the catalog window. Every recipe of the game by profession,
-- with a search; a click puts the item (or enchant) in the order form. Nothing is needed
-- beforehand: the game makes the link from the ID. Known crafters (Crafters.lua) show
-- next to each recipe.
local ADDON, ns = ...

local Browse = {}
ns.Browse = Browse

local T = function(...) return ns.T(...) end
local W, H, ROW_H, MAX_ROWS = 560, 500, 30, 200
local frame, search, scroll, content, emptyText, countText, title
local profButtons, rows = {}, {}
local selected = 0          -- index in ns.CATALOG, 0 = every profession
local requested = {}        -- item IDs whose data was asked from the server
local REQUESTS = 60         -- new item requests per refresh (the next ones come as names arrive)
local refreshPending = false

local GetItemInfoInstantF = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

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

local function showTooltip(self)
  local e = self.entry
  if not e then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if e.spellID then GameTooltip:SetSpellByID(e.spellID) else GameTooltip:SetItemByID(e.itemID) end
  local who = ns.Crafters and ns.Crafters.who(e.itemID, e.spellID) or {}
  if #who > 0 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(T("CAT_CRAFTERS_TT"), 0.4, 1, 0.4)
    for i = 1, math.min(#who, 8) do GameTooltip:AddLine(ns.shortName(who[i]), 1, 1, 1) end
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(T("CAT_PICK_TT"), 0.8, 0.8, 0.8)
  GameTooltip:Show()
end

local function getRow(i)
  if rows[i] then return rows[i] end
  local r = CreateFrame("Button", nil, content)
  r:SetHeight(ROW_H)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
  r:SetPoint("RIGHT", content, "RIGHT", 0, 0)
  r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(24, 24)
  r.icon:SetPoint("LEFT", 4, 0)
  r.name = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
  r.name:SetWidth(220)
  r.name:SetJustifyH("LEFT")
  r.name:SetWordWrap(false)
  r.kind = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.kind:SetPoint("LEFT", r.name, "RIGHT", 6, 0)
  r.kind:SetWidth(110)
  r.kind:SetJustifyH("LEFT")
  r.kind:SetWordWrap(false)
  r.crafters = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.crafters:SetPoint("RIGHT", r, "RIGHT", -6, 0)
  r.crafters:SetJustifyH("RIGHT")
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
  else
    r.name:SetText("|cff888888" .. T("ITEM_LOADING", tostring(e.itemID or e.spellID)) .. "|r")
  end
  local kind = e.spellID and T("CAT_ENCHANT") or itemKind(e.itemID)
  if selected == 0 then kind = profName(e.prof) .. (kind ~= "" and (" · " .. kind) or "") end
  r.kind:SetText(kind)
  local n = ns.Crafters and #ns.Crafters.who(e.itemID, e.spellID) or 0
  r.crafters:SetText(n > 0 and ("|cff40ff40" .. T("CAT_CRAFTERS", n) .. "|r") or "")
  r:Show()
end

function Browse.refresh()
  if not (frame and frame:IsShown()) then return end
  title:SetText(T("CAT_TITLE"))
  for i, b in pairs(profButtons) do
    b:SetText(i == 0 and T("CAT_ALL") or profName(ns.CATALOG[i]))
    if i == selected then b:LockHighlight() else b:UnlockHighlight() end
  end
  search.label:SetText(T("CAT_SEARCH"))
  local list, loading = Browse.results(search:GetText())
  local shown = math.min(#list, MAX_ROWS)
  for i = 1, shown do setRow(getRow(i), list[i]) end
  for i = shown + 1, #rows do rows[i]:Hide() end
  content:SetHeight(math.max(10, shown * ROW_H))
  emptyText:SetText(#list == 0 and T("CAT_EMPTY") or "")
  local status = #list > MAX_ROWS and T("CAT_MORE", #list) or T("CAT_COUNT", #list)
  if loading > 0 then status = status .. "   " .. T("CAT_LOADING", loading) end
  countText:SetText(status)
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

  title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  title:SetPoint("TOP", 0, -5)

  -- professions, on the left
  for i = 0, #(ns.CATALOG or {}) do
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetSize(120, 22)
    b:SetPoint("TOPLEFT", 12, -30 - i * 24)
    b:SetScript("OnClick", function()
      selected = i
      Browse.refresh()
    end)
    profButtons[i] = b
  end

  search = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
  search:SetSize(200, 20)
  search:SetAutoFocus(false)
  search.label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  search.label:SetPoint("TOPLEFT", 146, -34)
  search:SetPoint("LEFT", search.label, "RIGHT", 10, 0)
  search:SetScript("OnTextChanged", Browse.refresh)
  search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  search:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)

  scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 142, -60)
  scroll:SetPoint("BOTTOMRIGHT", -32, 30)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(W - 180, 10)
  scroll:SetScrollChild(content)

  emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  emptyText:SetPoint("CENTER", scroll, "CENTER", 0, 0)

  countText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  countText:SetPoint("BOTTOMLEFT", 146, 12)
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
