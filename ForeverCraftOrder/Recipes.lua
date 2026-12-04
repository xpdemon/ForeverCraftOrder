-- ForeverCraftOrder - Recipes: what this character can craft.
--
-- Read when the player opens a profession window, kept per profession in the saved data.
-- Both the modern API (C_TradeSkillUI) and the classic one (GetTradeSkillInfo) are tried:
-- whichever this client has answers. Enchants (no item made) are not covered yet.
local ADDON, ns = ...

local Recipes = {}
ns.Recipes = Recipes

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
  local found, n = {}, 0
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
      if out and not found[out] then found[out], n = true, n + 1 end
    end
  end
  return prof, found, n
end

local function classicScan()
  if not (GetNumTradeSkills and GetTradeSkillInfo and GetTradeSkillItemLink) then return nil end
  if IsTradeSkillLinked and IsTradeSkillLinked() then return nil end -- someone else's recipes
  local prof = GetTradeSkillLine and GetTradeSkillLine()
  local found, n = {}, 0
  local okN, count = pcall(GetNumTradeSkills)
  for i = 1, (okN and type(count) == "number") and count or 0 do
    local _, kind = GetTradeSkillInfo(i)
    if kind ~= "header" and kind ~= "subheader" then
      local link = ns.str(GetTradeSkillItemLink(i))
      local id = link and tonumber(link:match("item:(%d+)"))
      if id and not found[id] then found[id], n = true, n + 1 end
    end
  end
  return prof, found, n
end

-- Forever's profession window is the classic one, while the client still has the modern
-- API, which then answers an empty list: the classic API is tried whenever the modern one
-- found nothing. Recipes found are added to what we had (a collapsed category or a
-- filter in the window hides some, and a recipe is never unlearned).
function Recipes.scan()
  if not ns.char then return end
  local prof, found, n = modernScan()
  local how = "moderne"
  if not found or n == 0 then
    prof, found, n = classicScan()
    how = "classique"
  end
  ns.debug("scan", how, tostring(ns.str(prof)), tostring(n))
  if not found or n == 0 then return end -- list not loaded yet: keep what we had
  prof = ns.str(prof) or "?"
  local had = ns.char.craftable[prof]
  local set, total = had or {}, 0
  for itemID in pairs(found) do set[itemID] = true end
  for _ in pairs(set) do total = total + 1 end
  ns.char.craftable[prof] = set
  if not had then ns.say(ns.T("RECIPES_SAVED", prof, total)) end
  ns.refresh()
end

-- true / false, or nil while no profession has been read on this character.
function Recipes.canCraft(itemID)
  local c = ns.char and ns.char.craftable
  if not c or not next(c) then return nil end
  for _, set in pairs(c) do
    if set[itemID] then return true end
  end
  return false
end

function Recipes.professions()
  local list = {}
  for name in pairs(ns.char and ns.char.craftable or {}) do list[#list + 1] = name end
  table.sort(list)
  return list
end

local scheduled = false
local function schedule()
  if scheduled then return end
  scheduled = true
  C_Timer.After(0.5, function()
    scheduled = false
    local ok, err = pcall(Recipes.scan)
    if not ok then ns.debug("scan", err) end
  end)
end

ns.on("TRADE_SKILL_SHOW", schedule)
ns.on("TRADE_SKILL_UPDATE", schedule)       -- classic window (Forever)
ns.on("TRADE_SKILL_LIST_UPDATE", schedule)  -- modern window
ns.on("TRADE_SKILL_DATA_SOURCE_CHANGED", schedule)
