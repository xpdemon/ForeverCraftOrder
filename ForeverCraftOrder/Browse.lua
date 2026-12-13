-- ForeverCraftOrder - Browse: the catalog window. Every recipe of the game by profession,
-- with a search; a click puts the item (or enchant) in the order form. Nothing is needed
-- beforehand: the game makes the link from the ID. Known crafters (Crafters.lua) show
-- next to each recipe.
--
-- The recipes are grouped by category, as in the profession window: the item's subclass
-- (Daggers, One-Handed Swords, Potions...), the start of an enchant's name (Enchant Boots).
--
--  +------------------+--------------------------------------------------------+
--  | All professions  | [search.........]                         35 recipes   |
--  | Blacksmithing 506|  Recipe                                   Crafters     |
--  | Tailoring     471|  [-] Mail                                          12  |
--  | ...              |  [i] Copper Bracers                       2 crafters   |
--  |                  |      Blacksmithing · Mail                 You can make |
--  |                  |  [+] Daggers                                        8  |
--  +------------------+--------------------------------------------------------+
local ADDON, ns = ...

local Browse = {}
ns.Browse = Browse

local T = function(...) return ns.T(...) end
local W, H = 740, 560
local SEARCH_W = 220
local LEFT_W = 180          -- profession list
local ROW_H, MAX_ROWS = 42, 200
local HEAD_H = 28           -- a category's line
local RIGHT_W = 130         -- crafters column
local OFFER_W = 76          -- the Offer button, on the recipes this character knows
local Th = ns.Theme
local frame, search, scroll, content, emptyText, countText, loadText, title, headName, headWho, mineChip, usableChip
local crafterChip
local profButtons, rows, heads = {}, {}, {}
local folded = {}           -- [category key] = true (folded) / false (open), as clicked; else see FIT
local FIT = MAX_ROWS        -- a list this long or shorter opens with every category unfolded
local SUB_FIT = 30          -- a category with more recipes than this opens with its slots folded
local selected = 0          -- index in ns.CATALOG, 0 = every profession
local onlyMine = false      -- only the recipes this character knows
local crafter = nil         -- only the recipes this player is known to make (the Artisans tab)
local pickMode = "order"    -- a click on a row: order it, or offer it ("offer": opened from the offer form)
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

-- the item's subclass ("Plate", "Cloth"...), slot ("INVTYPE_CHEST") and class (2: weapon),
-- from the client's own data, at once
local function itemKind(id)
  if type(GetItemInfoInstantF) ~= "function" then return "" end
  local ok, _, _, subType, slot, _, classID = pcall(GetItemInfoInstantF, id)
  if not ok then return "" end
  return ns.str(subType) or "", ns.str(slot), tonumber(classID)
end

-- the item's quality color, as in bags and tooltips (darker, for the light window)
local function qualityColor(id)
  local q
  if GetQualityF then
    local ok, v = pcall(GetQualityF, id)
    if ok then q = v end
  end
  return ns.Theme.quality(q)
end

-- names and levels already read (a search runs on every key typed: thousands of lookups otherwise)
local itemNames, spellNames, itemLevels = {}, {}, {}

-- the level needed to use what the recipe makes (0: none, or an enchant), nil while loading
local function useLevel(e)
  if not e.itemID then return 0 end
  local lv = itemLevels[e.itemID]
  if lv == nil then
    lv = ns.itemMinLevel(e.itemID)
    itemLevels[e.itemID] = lv
  end
  return lv
end

-- ---------------------------------------------------------------------------
-- "Usable by me": what this character can wear or wield (its class, as in Classic: mail and
-- plate from level 40 for the classes that get them later), and use at its level. Enchants,
-- potions and the rest: by their level only.

local W_AXE1, W_AXE2, W_BOW, W_GUN, W_MACE1, W_MACE2, W_POLE, W_SWORD1, W_SWORD2 = 0, 1, 2, 3, 4, 5, 6, 7, 8
local W_STAFF, W_FIST, W_DAGGER, W_THROWN, W_XBOW, W_WAND = 10, 13, 15, 16, 18, 19
local A_CLOTH, A_LEATHER, A_MAIL, A_PLATE, A_SHIELD, A_LIBRAM, A_IDOL, A_TOTEM = 1, 2, 3, 4, 6, 7, 8, 9

local function set(...)
  local t = {}
  for _, v in ipairs({ ... }) do t[v] = true end
  return t
end

-- weapons: subclasses; armor: subclass = true, or the level it comes at
local CLASS_GEAR = {
  WARRIOR = { weapons = set(W_AXE1, W_AXE2, W_BOW, W_GUN, W_MACE1, W_MACE2, W_POLE, W_SWORD1, W_SWORD2, W_STAFF,
                            W_FIST, W_DAGGER, W_THROWN, W_XBOW),
              armor = { [A_CLOTH] = true, [A_LEATHER] = true, [A_MAIL] = true, [A_PLATE] = 40, [A_SHIELD] = true } },
  PALADIN = { weapons = set(W_AXE1, W_AXE2, W_MACE1, W_MACE2, W_POLE, W_SWORD1, W_SWORD2),
              armor = { [A_CLOTH] = true, [A_LEATHER] = true, [A_MAIL] = true, [A_PLATE] = 40, [A_SHIELD] = true,
                        [A_LIBRAM] = true } },
  HUNTER  = { weapons = set(W_AXE1, W_AXE2, W_BOW, W_GUN, W_POLE, W_SWORD1, W_SWORD2, W_STAFF, W_FIST, W_DAGGER,
                            W_THROWN, W_XBOW),
              armor = { [A_CLOTH] = true, [A_LEATHER] = true, [A_MAIL] = 40 } },
  ROGUE   = { weapons = set(W_BOW, W_GUN, W_MACE1, W_SWORD1, W_FIST, W_DAGGER, W_THROWN, W_XBOW),
              armor = { [A_CLOTH] = true, [A_LEATHER] = true } },
  PRIEST  = { weapons = set(W_MACE1, W_STAFF, W_DAGGER, W_WAND), armor = { [A_CLOTH] = true } },
  SHAMAN  = { weapons = set(W_AXE1, W_AXE2, W_MACE1, W_MACE2, W_STAFF, W_FIST, W_DAGGER),
              armor = { [A_CLOTH] = true, [A_LEATHER] = true, [A_MAIL] = 40, [A_SHIELD] = true, [A_TOTEM] = true } },
  MAGE    = { weapons = set(W_SWORD1, W_STAFF, W_DAGGER, W_WAND), armor = { [A_CLOTH] = true } },
  WARLOCK = { weapons = set(W_SWORD1, W_STAFF, W_DAGGER, W_WAND), armor = { [A_CLOTH] = true } },
  DRUID   = { weapons = set(W_MACE1, W_MACE2, W_STAFF, W_FIST, W_DAGGER),
              armor = { [A_CLOTH] = true, [A_LEATHER] = true, [A_IDOL] = true } },
}
Browse.CLASS_GEAR = CLASS_GEAR

local function me()
  local class = UnitClass and select(2, UnitClass("player"))
  local level = UnitLevel and tonumber(UnitLevel("player")) or 0
  return ns.str(class), level
end

-- Whether this character can use what the recipe makes. A level still loading: kept.
function Browse.usable(itemID, spellID)
  if spellID or not itemID then return true end
  local class, level = me()
  local need = itemLevels[itemID]
  if need == nil then
    need = ns.itemMinLevel(itemID)
    itemLevels[itemID] = need
  end
  if need and level > 0 and need > level then return false end
  local gear = class and CLASS_GEAR[class]
  if not gear or type(GetItemInfoInstantF) ~= "function" then return true end
  local ok, _, _, _, slot, _, classID, sub = pcall(GetItemInfoInstantF, itemID)
  if not ok then return true end
  classID, sub = tonumber(classID), tonumber(sub)
  if classID == 2 then
    -- fishing poles and the odd ones: anyone
    if sub == 14 or sub == 20 then return true end
    return gear.weapons[sub] == true
  elseif classID == 4 then
    if ns.str(slot) == "INVTYPE_CLOAK" then return true end
    if sub == 0 or sub == 5 then return true end -- rings, necks, trinkets, held in off-hand, cosmetic
    local from = gear.armor[sub]
    if from == true then return true end
    return type(from) == "number" and level >= from
  end
  return true
end

-- With "my recipes" on, only what this character knows; with "usable by me", what it can use;
-- opened on a player's recipes, only what they make.
local function shown(itemID, spellID)
  if crafter and ns.Crafters.knows(crafter, itemID, spellID) ~= true then return false end
  if onlyMine and ns.Recipes.canCraft(itemID, spellID) ~= true then return false end
  if ns.db and ns.db.settings.catalogUsable and not Browse.usable(itemID, spellID) then return false end
  return true
end

-- entries: { itemID or spellID, name (nil while loading), prof }
local function entries()
  local out = {}
  for i, p in ipairs(ns.CATALOG or {}) do
    if selected == 0 or selected == i then
      for _, id in ipairs(p.items) do
        if shown(id) then
          itemNames[id] = itemNames[id] or ns.itemName(id)
          out[#out + 1] = { itemID = id, name = itemNames[id], prof = p }
        end
      end
      for _, id in ipairs(p.enchants) do
        if shown(nil, id) then
          spellNames[id] = spellNames[id] or spellName(id)
          out[#out + 1] = { spellID = id, name = spellNames[id], prof = p }
        end
      end
    end
  end
  return out
end

-- The category of a recipe: the item's subclass, or the start of an enchant's name
-- ("Enchant Boots - Minor Agility": "Enchant Boots"). The second value: "other" ones go last.
function Browse.category(e)
  if ns.isTransmute(e.itemID, e.spellID) then return T("CAT_TRANSMUTE"), false end
  if e.spellID then
    local head = e.name and e.name:match("^(.-)%s+%-%s+.")
    if head and head ~= "" then return head, false end
    return T("CAT_ENCHANT"), false
  end
  local kind = itemKind(e.itemID)
  if kind ~= "" then return kind, false end
  return T("CAT_OTHER"), true
end

-- Slots in the order of the character sheet; the others after them, by name.
local SLOT_ORDER = {
  INVTYPE_HEAD = 1, INVTYPE_NECK = 2, INVTYPE_SHOULDER = 3, INVTYPE_CLOAK = 4, INVTYPE_CHEST = 5,
  INVTYPE_BODY = 6, INVTYPE_TABARD = 7, INVTYPE_WRIST = 8, INVTYPE_HAND = 9, INVTYPE_WAIST = 10,
  INVTYPE_LEGS = 11, INVTYPE_FEET = 12, INVTYPE_FINGER = 13, INVTYPE_TRINKET = 14,
  INVTYPE_SHIELD = 15, INVTYPE_HOLDABLE = 16,
}

-- Where an item is worn: its name in the game's language ("Chest"), its rank and its key,
-- or nil (not worn). Weapons have none here: their category already says it.
function Browse.slot(e)
  if not e.itemID then return nil end
  local _, slot, classID = itemKind(e.itemID)
  if not slot or slot == "" or slot == "INVTYPE_NON_EQUIP_IGNORE" or slot == "INVTYPE_NON_EQUIP" or classID == 2 then return nil end
  if slot == "INVTYPE_ROBE" then slot = "INVTYPE_CHEST" end
  return ns.str(_G[slot]) or slot, SLOT_ORDER[slot] or 50, slot
end

-- A category's recipes by slot, when they are worn in at least two slots (armor), or nil.
local function bySlot(g)
  local subs, order = {}, {}
  for _, e in ipairs(g.items) do
    local name, rank, slot = Browse.slot(e)
    local k = slot or "~"
    local sg = subs[k]
    if not sg then
      sg = { key = g.key .. "" .. k, label = name or T("CAT_OTHER"), rank = name and rank or 99, items = {} }
      subs[k] = sg
      order[#order + 1] = sg
    end
    sg.items[#sg.items + 1] = e
  end
  if #order < 2 then return nil end
  table.sort(order, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.label < b.label
  end)
  return order
end

-- Folds or opens a category (a click on its line).
function Browse.setFolded(key, v)
  folded[key] = v and true or false
end

-- The lines of the list: each category's line, then (unless folded) its slots' lines for
-- armor, then the recipes. With every profession listed, the profession goes with the
-- category. Searching opens them all.
-- A line: { head = { key, label, count, folded, level = 1 or 2 } } or a recipe entry.
function Browse.layout(list, searching)
  local groups, order = {}, {}
  for _, e in ipairs(list) do
    local cat, other = Browse.category(e)
    local prof = selected == 0 and profName(e.prof) or ""
    local key = prof .. "\001" .. cat
    local g = groups[key]
    if not g then
      g = { key = key, cat = cat, prof = prof, other = other, items = {},
            label = prof ~= "" and (prof .. "  ·  " .. cat) or cat }
      groups[key] = g
      order[#order + 1] = g
    end
    g.items[#g.items + 1] = e
  end
  table.sort(order, function(a, b)
    if a.prof ~= b.prof then return a.prof < b.prof end
    if a.other ~= b.other then return b.other end
    return a.cat < b.cat
  end)
  local out = {}
  local function isFolded(key, byDefault)
    if searching then return false end
    if folded[key] == nil then return byDefault end
    return folded[key]
  end
  local function add(key, label, items, level, byDefault)
    local closed = isFolded(key, byDefault)
    out[#out + 1] = { head = { key = key, label = label, count = #items, folded = closed, level = level } }
    return not closed
  end
  for _, g in ipairs(order) do
    if add(g.key, g.label, g.items, 1, #list > FIT) then
      local subs = bySlot(g)
      if subs then
        for _, sg in ipairs(subs) do
          if add(sg.key, sg.label, sg.items, 2, #g.items > SUB_FIT) then
            for _, e in ipairs(sg.items) do out[#out + 1] = e end
          end
        end
      else
        for _, e in ipairs(g.items) do out[#out + 1] = e end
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
  Browse.sort(list)
  return list, loading
end

-- Named ones first, by the level needed to use them (as each category then reads: from the
-- lowest), then by name; loading ones last.
function Browse.sort(list)
  for _, e in ipairs(list) do e.level = e.name and useLevel(e) or nil end
  table.sort(list, function(a, b)
    if (a.name ~= nil) ~= (b.name ~= nil) then return a.name ~= nil end
    local la, lb = a.level or 0, b.level or 0
    if la ~= lb then return la < lb end
    if a.name and b.name and a.name ~= b.name then return a.name < b.name end
    return (a.itemID or a.spellID) < (b.itemID or b.spellID)
  end)
  return list
end

-- A recipe picked: its link goes into the form, to order it ("order", a click on the row)
-- or to offer it ("offer", the row's Offer button).
function Browse.pick(e, mode)
  mode = mode or "order"
  if e.spellID then
    local link = ns.spellLink(e.spellID)
    if link and ns.UI then ns.UI.useCraft(link, mode) end
    if frame then frame:Hide() end
    return
  end
  ns.loadItem(e.itemID, function()
    local link = ns.itemLink(e.itemID)
    if link and ns.UI then ns.UI.useCraft(link, mode) end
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
  GameTooltip:AddLine(T(pickMode == "offer" and "CAT_PICK_OFFER_TT" or "CAT_PICK_TT"), 0.8, 0.8, 0.8)
  GameTooltip:Show()
end

local function getRow(i)
  if rows[i] then return rows[i] end
  local r = CreateFrame("Button", nil, content)
  r:SetHeight(ROW_H)
  Th.fill(r, i % 2 == 0 and Th.C.alt or Th.C.surface, 1)
  Th.fill(r, Th.C.hover, 0.06, "HIGHLIGHT")
  local sep = Th.line(r)
  sep:SetPoint("BOTTOMLEFT"); sep:SetPoint("BOTTOMRIGHT")

  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(30, 30)
  r.icon:SetPoint("LEFT", 8, 0)

  -- right column: known crafters, and whether this character can make it
  r.who = Th.text(r, Th.F.small, "RIGHT")
  r.who:SetPoint("TOPRIGHT", r, "TOPRIGHT", -12, -7)
  r.who:SetWidth(RIGHT_W)
  r.mine = Th.text(r, Th.F.small, "RIGHT")
  r.mine:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", -12, 7)
  r.mine:SetWidth(RIGHT_W)

  -- a recipe this character knows can be offered
  r.offer = Th.button(r, OFFER_W, nil, "secondary")
  r.offer:SetPoint("RIGHT", r, "RIGHT", -(RIGHT_W + 20), 0)
  r.offer:SetScript("OnClick", function(self) if self:GetParent().entry then Browse.pick(self:GetParent().entry, "offer") end end)
  r.offer:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(T("CAT_OFFER"))
    GameTooltip:AddLine(T("CAT_OFFER_TT"), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  r.offer:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- name on top, profession and kind below, both stopping before the button
  r.name = Th.text(r, Th.F.text)
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 10, 0)
  r.name:SetPoint("RIGHT", r, "RIGHT", -(RIGHT_W + OFFER_W + 28), 0)
  r.kind = Th.text(r, Th.F.muted)
  r.kind:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 10, 1)
  r.kind:SetPoint("RIGHT", r, "RIGHT", -(RIGHT_W + OFFER_W + 28), 0)

  r:SetScript("OnClick", function(self) if self.entry then Browse.pick(self.entry, pickMode) end end)
  r:SetScript("OnEnter", showTooltip)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rows[i] = r
  return r
end

-- a category's line: click to fold or open it
local function getHead(i)
  if heads[i] then return heads[i] end
  local h = CreateFrame("Button", nil, content)
  h:SetHeight(HEAD_H)
  h.bg = Th.fill(h, Th.C.side, 1)
  h.bgSub = Th.fill(h, Th.C.alt, 1)
  Th.fill(h, Th.C.hover, 0.06, "HIGHLIGHT")
  local sep = Th.line(h)
  sep:SetPoint("BOTTOMLEFT"); sep:SetPoint("BOTTOMRIGHT")
  h.sign = h:CreateTexture(nil, "ARTWORK")
  h.sign:SetSize(14, 14)
  h.sign:SetPoint("LEFT", 10, 0)
  h.label = Th.text(h, Th.F.text)
  h.label:SetPoint("LEFT", h.sign, "RIGHT", 8, 0)
  h.count = Th.text(h, Th.F.muted, "RIGHT")
  h.count:SetPoint("RIGHT", -12, 0)
  h:SetScript("OnClick", function(self)
    if not self.head or self.searching then return end
    Browse.setFolded(self.head.key, not self.head.folded)
    Browse.refresh()
  end)
  heads[i] = h
  return h
end

local function place(f, y)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
  f:SetPoint("RIGHT", content, "RIGHT", 0, 0)
  f:Show()
end

local function setHead(h, head, searching)
  h.head, h.searching = head, searching
  h.sign:SetTexture(head.folded and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
  local sub = head.level == 2
  h.sign:SetPoint("LEFT", sub and 30 or 10, 0)
  h.bg:SetShown(not sub)
  h.bgSub:SetShown(sub)
  h.label:SetFontObject(sub and Th.F.small or Th.F.text)
  h.label:SetText(head.label)
  h.count:SetText(head.count)
end

local function setRow(r, e)
  r.entry = e
  r.icon:SetTexture(ns.craftIcon(e))
  if e.name then
    r.name:SetText(e.name)
    if e.itemID then r.name:SetTextColor(qualityColor(e.itemID))
    else r.name:SetTextColor(Th.C.text[1], Th.C.text[2], Th.C.text[3]) end
  else
    r.name:SetText(T("ITEM_LOADING", tostring(e.itemID or e.spellID)))
    r.name:SetTextColor(Th.C.muted[1], Th.C.muted[2], Th.C.muted[3])
  end
  local kind = e.spellID and T("CAT_ENCHANT") or itemKind(e.itemID)
  if ns.isTransmute(e.itemID, e.spellID) then kind = T("CAT_TRANSMUTE") end
  local where = profName(e.prof)
  local line = kind ~= "" and (where .. "  ·  " .. kind) or where
  if (e.level or 0) > 1 then line = line .. "  ·  " .. T("CAT_LEVEL", e.level) end
  r.kind:SetText(line)

  local n = ns.Crafters and #ns.Crafters.who(e.itemID, e.spellID) or 0
  if n > 0 then
    r.who:SetText(Th.ink("|cff40ff40" .. (n == 1 and T("CAT_CRAFTER_1") or T("CAT_CRAFTERS", n)) .. "|r"))
  else
    r.who:SetText(Th.ink("|cff888888" .. T("CAT_NO_CRAFTER") .. "|r"))
  end
  local can = ns.Recipes.canCraft(e.itemID, e.spellID)
  r.mine:SetText(can and Th.ink("|cffffd100" .. T("CAN_CRAFT") .. "|r") or "")
  r.offer:SetText(T("CAT_OFFER"))
  r.offer:SetShown(can == true)
  r:Show()
end

-- ---------------------------------------------------------------------------
-- profession list

local function profCount(i)
  local p = ns.CATALOG[i]
  if not onlyMine and not crafter and not ns.db.settings.catalogUsable then return #p.items + #p.enchants end
  local n = 0
  for _, id in ipairs(p.items) do if shown(id) then n = n + 1 end end
  for _, id in ipairs(p.enchants) do if shown(nil, id) then n = n + 1 end end
  return n
end

local function makeProfButton(i)
  local b = CreateFrame("Button", nil, frame)
  b:SetSize(LEFT_W - 16, 26)
  b:SetPoint("TOPLEFT", 12, -56 - i * 28 - (i > 0 and 8 or 0))
  b.sel = Th.fill(b, Th.C.select, 0.7)
  b.bar = b:CreateTexture(nil, "ARTWORK")
  b.bar:SetPoint("TOPLEFT"); b.bar:SetPoint("BOTTOMLEFT")
  b.bar:SetWidth(2)
  b.bar:SetColorTexture(Th.C.lineHi[1], Th.C.lineHi[2], Th.C.lineHi[3], 1)
  Th.fill(b, Th.C.hover, 0.05, "HIGHLIGHT")
  b.label = Th.text(b, Th.F.text)
  b.label:SetPoint("LEFT", 12, 0)
  b.count = Th.text(b, Th.F.muted, "RIGHT")
  b.count:SetPoint("RIGHT", -8, 0)
  b:SetScript("OnClick", function()
    selected = i
    Th.scrollTop(scroll)
    Browse.refresh()
  end)
  return b
end

-- ---------------------------------------------------------------------------

function Browse.refresh()
  if not (frame and frame:IsShown()) then return end
  if crafter then title:SetText(T("CAT_TITLE_CRAFTER", ns.shortName(crafter)))
  else title:SetText(T(pickMode == "offer" and "CAT_TITLE_OFFER" or "CAT_TITLE")) end
  local total, counts = 0, {}
  for i in ipairs(ns.CATALOG) do
    counts[i] = profCount(i)
    total = total + counts[i]
  end
  for i, b in pairs(profButtons) do
    b.label:SetText(i == 0 and T("CAT_ALL") or profName(ns.CATALOG[i]))
    b.label:SetFontObject(i == selected and Th.F.text or Th.F.muted)
    b.count:SetText(i == 0 and total or counts[i])
    b.sel:SetShown(i == selected)
    b.bar:SetShown(i == selected)
  end
  search.hint:SetText(T("CAT_SEARCH_HINT"))
  Th.setChip(mineChip, T("CAT_MINE"), onlyMine)
  mineChip:SetShown(not crafter)
  if crafter then Th.setChip(crafterChip, T("CAT_CRAFTER_CHIP", ns.shortName(crafter)), true) end
  crafterChip:SetShown(crafter ~= nil)
  usableChip:ClearAllPoints()
  usableChip:SetPoint("LEFT", crafter and crafterChip or mineChip, "RIGHT", 6, 0)
  Th.setChip(usableChip, T("CAT_USABLE"), ns.db.settings.catalogUsable and true or false)
  headName:SetText(T("CAT_HEAD_RECIPE"))
  headWho:SetText(T("CAT_HEAD_WHO"))

  local text = search:GetText() or ""
  local list, loading = Browse.results(text)
  local searching = text:match("%S") ~= nil
  local y, nr, nh, cut = 0, 0, 0, false
  for _, line in ipairs(Browse.layout(list, searching)) do
    if line.head then
      nh = nh + 1
      local h = getHead(nh)
      place(h, y)
      setHead(h, line.head, searching)
      y = y + HEAD_H
    else
      if nr >= MAX_ROWS then cut = true; break end
      nr = nr + 1
      local r = getRow(nr)
      place(r, y)
      setRow(r, line)
      y = y + ROW_H
    end
  end
  for i = nr + 1, #rows do rows[i]:Hide() end
  for i = nh + 1, #heads do heads[i]:Hide() end
  content:SetHeight(math.max(10, y))
  Th.updateScroll(scroll)
  local empty = "CAT_EMPTY"
  if crafter then empty = "CAT_EMPTY_CRAFTER"
  elseif onlyMine then empty = ns.Recipes.canCraft(nil, nil) == nil and "CAT_EMPTY_NOPROF" or "CAT_EMPTY_MINE"
  elseif ns.db.settings.catalogUsable then empty = "CAT_EMPTY_USABLE" end
  emptyText:SetText(#list == 0 and T(empty, crafter and ns.shortName(crafter) or nil) or "")
  countText:SetText(cut and T("CAT_MORE", #list) or T("CAT_COUNT", #list))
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

local function build()
  frame = Th.window("ForeverCraftOrderCatalog", W, H, "DIALOG")
  frame:SetPoint("CENTER", 40, -20)
  frame:SetScript("OnShow", Browse.refresh)
  title = frame.title

  -- left: professions, on a darker column
  local side = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
  side:SetPoint("TOPLEFT", 1, -(Th.HEADER_H + 1))
  side:SetPoint("BOTTOMLEFT", 1, 1)
  side:SetWidth(LEFT_W + 5)
  side:SetColorTexture(Th.C.side[1], Th.C.side[2], Th.C.side[3], 1)
  for i = 0, #(ns.CATALOG or {}) do profButtons[i] = makeProfButton(i) end
  local sep = frame:CreateTexture(nil, "ARTWORK")
  sep:SetColorTexture(Th.C.line[1], Th.C.line[2], Th.C.line[3], 1)
  sep:SetPoint("TOPLEFT", LEFT_W + 6, -(Th.HEADER_H + 1))
  sep:SetPoint("BOTTOMLEFT", LEFT_W + 6, 1)
  sep:SetWidth(1)

  search = Th.input(frame, SEARCH_W)
  search:SetPoint("TOPLEFT", LEFT_W + 22, -52)
  search:HookScript("OnTextChanged", function() Th.scrollTop(scroll); Browse.refresh() end)
  search:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
  mineChip = Th.chip(frame, function()
    onlyMine = not onlyMine
    Th.scrollTop(scroll)
    Browse.refresh()
  end)
  mineChip:SetPoint("LEFT", search, "RIGHT", 10, 0)
  -- opened on a player's recipes: their name, a click shows every recipe again
  crafterChip = Th.chip(frame, function()
    crafter = nil
    Th.scrollTop(scroll)
    Browse.refresh()
  end)
  crafterChip:SetPoint("LEFT", search, "RIGHT", 10, 0)
  crafterChip:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText(T("CAT_CRAFTER_CHIP", ns.shortName(crafter or "")))
    GameTooltip:AddLine(T("CAT_CRAFTER_TT"), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  crafterChip:SetScript("OnLeave", function() GameTooltip:Hide() end)
  usableChip = Th.chip(frame, function()
    ns.db.settings.catalogUsable = not ns.db.settings.catalogUsable
    Th.scrollTop(scroll)
    Browse.refresh()
  end)
  usableChip:SetPoint("LEFT", mineChip, "RIGHT", 6, 0)
  usableChip:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText(T("CAT_USABLE"))
    GameTooltip:AddLine(T("CAT_USABLE_TT"), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  usableChip:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- column titles
  headName = Th.text(frame, Th.F.muted)
  headName:SetPoint("TOPLEFT", LEFT_W + 22, -92)
  countText = Th.text(frame, Th.F.muted)
  countText:SetPoint("LEFT", headName, "RIGHT", 14, 0)
  headWho = Th.text(frame, Th.F.muted, "RIGHT")
  headWho:SetPoint("TOPRIGHT", -38, -92)
  local hl = Th.line(frame)
  hl:SetPoint("TOPLEFT", LEFT_W + 18, -106)
  hl:SetPoint("TOPRIGHT", -24, -106)

  scroll, content = Th.scroll(frame)
  scroll:SetPoint("TOPLEFT", LEFT_W + 18, -108)
  scroll:SetPoint("BOTTOMRIGHT", -26, 36)
  content:SetSize(W - LEFT_W - 44, 10)

  loadText = Th.text(frame, Th.F.muted)
  loadText:SetPoint("BOTTOMLEFT", LEFT_W + 22, 14)
  loadText:SetPoint("BOTTOMRIGHT", -24, 14)

  emptyText = Th.text(frame, Th.F.muted, "CENTER")
  emptyText:SetPoint("CENTER", scroll, "CENTER", 0, 0)
end

-- mode: what a click on a row does, "order" or "offer" (from the offer form: then only
-- this character's recipes are listed at first). nil: order, the filter as it was.
local function setMode(mode)
  pickMode = mode == "offer" and "offer" or "order"
  if mode then onlyMine = mode == "offer" end
  crafter = nil
end

function Browse.toggle(mode)
  if not frame then build() end
  setMode(mode)
  frame:SetShown(not frame:IsShown())
end

function Browse.show(mode)
  if not frame then build() end
  setMode(mode)
  frame:Show()
  Browse.refresh()
end

-- The recipes this player is known to make, by profession (Artisans tab): the profession
-- given if they have recipes in it, else the one where they have the most.
function Browse.showCrafter(name, skillLine)
  if not frame then build() end
  setMode("order")
  onlyMine, crafter = false, name
  local best, bestN = 0, 0
  for i, p in ipairs(ns.CATALOG or {}) do
    local n = profCount(i)
    if n > 0 and p.skillLine == skillLine then best, bestN = i, math.huge end
    if n > bestN then best, bestN = i, n end
  end
  selected = best
  search:SetText("")
  Th.scrollTop(scroll)
  frame:Show()
  Browse.refresh()
end

-- Whether only this character's recipes are listed (for the tests).
function Browse.onlyMine() return onlyMine end
function Browse.crafter() return crafter end
function Browse.selected() return selected end
