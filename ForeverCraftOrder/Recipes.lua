-- ForeverCraftOrder - Recipes: what this character can craft.
--
-- Read when the player opens a profession window, kept per profession in the saved data.
-- Both the modern API (C_TradeSkillUI) and the classic one (GetTradeSkillInfo) are tried:
-- whichever this client has answers. A recipe is kept by what it makes: the item's ID, or
-- "e" .. spell ID for an enchant (no item made).
local ADDON, ns = ...

local Recipes = {}
ns.Recipes = Recipes

-- Key of what a recipe makes, in the saved sets: an item ID, or "e123" for an enchant.
function Recipes.key(itemID, spellID)
  if spellID then return "e" .. spellID end
  return itemID
end

local quietUntil = 0   -- our own expand/collapse fires update events: not a reason to read again
local readFully = {}   -- [profession] = true once read with every category open, this window

local function modernScan()
  local T = C_TradeSkillUI
  if not (T and T.GetAllRecipeIDs and T.GetRecipeInfo) then return nil end
  if (T.IsTradeSkillLinked and T.IsTradeSkillLinked()) or (T.IsTradeSkillGuild and T.IsTradeSkillGuild())
     or (T.IsNPCCrafting and T.IsNPCCrafting()) then
    return nil -- someone else's recipes
  end
  local prof
  local base = T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
  if type(base) == "table" then prof = base.professionName end
  local found, n, cds = {}, 0, {}
  for _, rid in ipairs(T.GetAllRecipeIDs() or {}) do
    local info = T.GetRecipeInfo(rid)
    if info and info.learned then
      local out
      local schematic = T.GetRecipeSchematic and T.GetRecipeSchematic(rid, false)
      if type(schematic) == "table" then out = schematic.outputItemID end
      if not out and T.GetRecipeOutputItemData then
        local d = T.GetRecipeOutputItemData(rid)
        out = type(d) == "table" and d.itemID or nil
      end
      local k = out or (info.isEnchantingRecipe and Recipes.key(nil, rid)) or nil
      if k and not found[k] then found[k], n = true, n + 1 end
      if k and T.GetRecipeCooldown then
        local ok, cd = pcall(T.GetRecipeCooldown, rid)
        if ok and type(cd) == "number" and cd > 0 then cds[k] = cd end
      end
    end
  end
  return prof, found, n, cds
end

local function count()
  local ok, n = pcall(GetNumTradeSkills)
  return (ok and type(n) == "number") and n or 0
end

local function isHeader(kind) return kind == "header" or kind == "subheader" end

-- What the recipe on line i of the classic window makes (see Recipes.key), or nil.
local function keyAt(i)
  local link = ns.str(GetTradeSkillItemLink(i))
  local id = link and tonumber(link:match("|Hitem:(%d+)") or link:match("^item:(%d+)"))
  local spell = link and not id and tonumber(link:match("|Henchant:(%d+)") or link:match("|Hspell:(%d+)"))
  return Recipes.key(id, spell)
end

-- A collapsed category hides its recipes from the classic API: once per window opening,
-- every category is opened for the read, then the ones the player had closed are closed
-- again (from the bottom up, so the indexes above do not move).
local function openAll()
  if not (ExpandTradeSkillSubClass and CollapseTradeSkillSubClass) then return nil end
  local closed, any = {}, false
  for i = 1, count() do
    local name, kind, _, expanded = GetTradeSkillInfo(i)
    if isHeader(kind) and expanded == false and ns.str(name) then closed[name], any = true, true end
  end
  if not any then return nil end
  quietUntil = GetTime() + 1
  pcall(ExpandTradeSkillSubClass, 0)
  return closed
end

local function closeAgain(closed)
  if not closed then return end
  quietUntil = GetTime() + 1
  for i = count(), 1, -1 do
    local name, kind, _, expanded = GetTradeSkillInfo(i)
    if isHeader(kind) and expanded ~= false and closed[ns.str(name) or ""] then
      pcall(CollapseTradeSkillSubClass, i)
    end
  end
end

local function classicScan()
  if not (GetNumTradeSkills and GetTradeSkillInfo and GetTradeSkillItemLink) then return nil end
  if IsTradeSkillLinked and IsTradeSkillLinked() then return nil end -- someone else's recipes
  local prof = ns.str(GetTradeSkillLine and GetTradeSkillLine())
  local closed
  if prof and not readFully[prof] then
    readFully[prof] = true
    closed = openAll()
  end
  local found, n, cds = {}, 0, {}
  for i = 1, count() do
    local _, kind = GetTradeSkillInfo(i)
    if not isHeader(kind) then
      local k = keyAt(i)
      if k and not found[k] then found[k], n = true, n + 1 end
      -- seconds before it can be made again (transmutes...), nil when ready
      if k and GetTradeSkillCooldown then
        local ok, cd = pcall(GetTradeSkillCooldown, i)
        if ok and type(cd) == "number" and not ns.isSecret(cd) and cd > 0 then cds[k] = cd end
      end
    end
  end
  closeAgain(closed)
  return prof, found, n, cds
end

-- Forever's profession window is the classic one, while the client still has the modern
-- API, which then answers an empty list: the classic API is tried whenever the modern one
-- found nothing. Recipes found are added to what we had (a collapsed category or a
-- filter in the window hides some, and a recipe is never unlearned).
function Recipes.scan()
  if not ns.char then return end
  local prof, found, n, cds = modernScan()
  local how = "moderne"
  if not found or n == 0 then
    prof, found, n, cds = classicScan()
    how = "classique"
  end
  ns.debug("scan", how, tostring(ns.str(prof)), tostring(n))
  if not found or n == 0 then return end -- list not loaded yet: keep what we had
  prof = ns.str(prof) or "?"
  local had = ns.char.craftable[prof]
  local set, total = had or {}, 0
  for itemID in pairs(found) do set[itemID] = true end
  -- cooldowns, as server times: each recipe read now is either waiting or ready
  ns.char.cooldowns = ns.char.cooldowns or {}
  local now = ns.now()
  for k in pairs(found) do
    local cd = cds and cds[k]
    ns.char.cooldowns[k] = cd and (now + math.floor(cd)) or nil
  end
  for _ in pairs(set) do total = total + 1 end
  ns.char.craftable[prof] = set
  if not had then ns.say(ns.T("RECIPES_SAVED", prof, total)) end
  ns.refresh()
end

-- true / false, or nil while no profession has been read on this character.
-- canCraft(itemID) for an item, canCraft(nil, spellID) for an enchant.
function Recipes.canCraft(itemID, spellID)
  local c = ns.char and ns.char.craftable
  if not c or not next(c) then return nil end
  local k = Recipes.key(itemID, spellID)
  if k == nil then return false end
  for _, set in pairs(c) do
    if set[k] then return true end
  end
  return false
end

-- Seconds before this character can make it again (0: ready, or no cooldown seen).
-- Known from the last read of the profession window.
function Recipes.cooldownLeft(itemID, spellID)
  local cds = ns.char and ns.char.cooldowns
  local at = cds and cds[Recipes.key(itemID, spellID)]
  if not at then return 0 end
  local left = at - ns.now()
  if left <= 0 then
    cds[Recipes.key(itemID, spellID)] = nil
    return 0
  end
  return left
end

function Recipes.professions()
  local list = {}
  for name in pairs(ns.char and ns.char.craftable or {}) do list[#list + 1] = name end
  table.sort(list)
  return list
end

local scheduled = false
local function schedule()
  if scheduled or GetTime() < quietUntil then return end
  scheduled = true
  C_Timer.After(0.5, function()
    scheduled = false
    local ok, err = pcall(Recipes.scan)
    if not ok then ns.debug("scan", err) end
    Recipes.showWanted()
  end)
end

ns.on("TRADE_SKILL_SHOW", function()
  readFully = {} -- a new opening: read every category again (recipes learned since)
  schedule()
end)
ns.on("TRADE_SKILL_UPDATE", schedule)       -- classic window (Forever)
ns.on("TRADE_SKILL_LIST_UPDATE", schedule)  -- modern window
ns.on("TRADE_SKILL_DATA_SOURCE_CHANGED", schedule)

-- ---------------------------------------------------------------------------
-- A job to make: the profession window opened on its recipe.
-- An addon may not cast a spell itself: when the window is closed (or on another
-- profession), the click on the job casts the profession's spell through a secure button
-- (UI.lua) and the recipe is chosen once the window is there.

local SHOW_WAIT = 6     -- seconds the recipe waits for its window
local MINING, SMELTING = 2575, 2656
local wanted            -- { key, qty, at }: the recipe to choose when the window comes

local function spellName(id)
  if C_Spell and C_Spell.GetSpellInfo then
    local ok, info = pcall(C_Spell.GetSpellInfo, id)
    if ok and type(info) == "table" then return ns.str(info.name) end
  end
  if GetSpellInfo then
    local ok, name = pcall(GetSpellInfo, id)
    if ok then return ns.str(name) end
  end
  return nil
end

-- The profession (as its window names it) that makes this, or nil.
function Recipes.professionOf(itemID, spellID)
  local k = Recipes.key(itemID, spellID)
  if k == nil then return nil end
  local list = Recipes.professions()
  for _, prof in ipairs(list) do
    if ns.char.craftable[prof][k] then return prof end
  end
  return nil
end

-- The spell that opens that profession's window: its own name (Forge...), but Mining's
-- window opens with Smelting.
function Recipes.openSpell(prof)
  if prof and prof == spellName(MINING) then return spellName(SMELTING) or prof end
  return prof
end

local function windowOn(prof)
  local f = TradeSkillFrame
  if not (f and f.IsShown and f:IsShown()) then return false end
  local line = GetTradeSkillLine and ns.str(GetTradeSkillLine())
  return line ~= nil and line == prof
end

-- The line of what makes k; with a reagent given (a transmute's essence, made from one or
-- another), the line using it first.
local function indexOf(k, reagent)
  local first
  for i = 1, count() do
    local _, kind = GetTradeSkillInfo(i)
    if not isHeader(kind) and keyAt(i) == k then
      if not reagent or not GetTradeSkillReagentItemLink then return i end
      first = first or i
      local link = ns.str(GetTradeSkillReagentItemLink(i, 1))
      if link and tonumber(link:match("item:(%d+)")) == reagent then return i end
    end
  end
  return first
end

-- Chooses the recipe in the open window, the count to make too. false if not in the list.
function Recipes.select(k, qty, reagent)
  if not (GetNumTradeSkills and GetTradeSkillInfo and GetTradeSkillItemLink) then return false end
  local i = indexOf(k, reagent)
  if not i and count() > 0 and ExpandTradeSkillSubClass then
    -- in a closed category: every category opens
    quietUntil = GetTime() + 1
    pcall(ExpandTradeSkillSubClass, 0)
    i = indexOf(k, reagent)
  end
  if not i then return false end
  -- its line in view, near the top of the list
  local sf = TradeSkillListScrollFrame
  if sf and FauxScrollFrame_SetOffset then
    local shown = tonumber(TRADE_SKILLS_DISPLAYED) or 8
    local offset = math.max(0, math.min(i - 2, count() - shown))
    pcall(FauxScrollFrame_SetOffset, sf, offset)
    local bar = sf.ScrollBar or (sf.GetName and sf:GetName() and _G[sf:GetName() .. "ScrollBar"])
    if bar and bar.SetValue then pcall(bar.SetValue, bar, offset * (tonumber(TRADE_SKILL_HEIGHT) or 16)) end
  end
  if type(TradeSkillFrame_SetSelection) == "function" then pcall(TradeSkillFrame_SetSelection, i)
  elseif SelectTradeSkill then pcall(SelectTradeSkill, i) end
  if type(TradeSkillFrame_Update) == "function" then pcall(TradeSkillFrame_Update) end
  local box = TradeSkillInputBox
  if qty and qty > 1 and box and box.SetNumber then pcall(box.SetNumber, box, qty) end
  return true
end

-- A click on a job. Returns the spell the click must cast to open the window, or nil when
-- there is nothing to cast (the recipe is chosen now, or we cannot make it: said in chat).
-- reagent: the one the buyer brings, when it says which recipe (a transmute's essence).
function Recipes.showRecipe(itemID, spellID, qty, reagent)
  local prof = Recipes.professionOf(itemID, spellID)
  if not prof then
    wanted = nil
    ns.say(ns.T("CRAFT_UNKNOWN"))
    return nil
  end
  local k = Recipes.key(itemID, spellID)
  if windowOn(prof) then
    wanted = nil
    if not Recipes.select(k, qty, reagent) then ns.say(ns.T("CRAFT_HIDDEN", prof)) end
    return nil
  end
  wanted = { key = k, qty = qty, reagent = reagent, prof = prof, at = GetTime() }
  return Recipes.openSpell(prof)
end

-- After each read of the window: the recipe a click asked for, once its window is there.
function Recipes.showWanted()
  local w = wanted
  if not w then return end
  if GetTime() - w.at > SHOW_WAIT then wanted = nil; return end
  if not windowOn(w.prof) or count() == 0 then return end -- not there, or its list not loaded yet
  wanted = nil
  if not Recipes.select(w.key, w.qty, w.reagent) then ns.say(ns.T("CRAFT_HIDDEN", w.prof)) end
end

-- The click came without its spell (in combat): say how to get there.
function Recipes.cannotOpen(itemID, spellID)
  wanted = nil
  ns.say(ns.T("CRAFT_COMBAT", Recipes.professionOf(itemID, spellID) or "?"))
end
