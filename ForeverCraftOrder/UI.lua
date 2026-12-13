-- ForeverCraftOrder - UI: one window, five tabs.
--   board    other players' open orders (accept, whisper)
--   offers   other crafters' offers (whisper)
--   mine     the form (an order, or an offer of ours) and this character's orders and offers
--   jobs     orders this character accepted (a click opens the recipe; Delivered closes it)
--   artisans the addon's users, their professions and levels (whisper, invite)
-- The character's role hides what it does not use (ns.role): a buyer has no board nor jobs
-- (unless jobs are left) and posts only orders; a crafter has no offers tab and posts only offers.
-- Every text is set in UI.refresh, so a language change shows at once. Look: Theme.lua.
local ADDON, ns = ...

local UI = {}
ns.UI = UI

local T = function(...) return ns.T(...) end
local W, H, ROW_H = 660, 580, 48
local frame, scroll, content, emptyText, statusText, title, optionsButton
local TABS = { "board", "offers", "mine", "jobs", "artisans" }
local LIST_TOP = { board = -126, offers = -126, mine = -302, jobs = -92, artisans = -126 }
local ROWS = { -12, -44, -76, -108, -140 }   -- the form's lines (centres)
local MAX_REAGENTS = 8
local MAX_BUTTONS = 4
local tabButtons, rows, form = {}, {}, {}
local current = "board"
local formMode = "order"    -- the form posts an order, or an offer of ours
local matsMode = 0
local provided = 0          -- reagents the buyer gives, bit i-1 for reagent i (see ns.reagents)
local formKey               -- the recipe in the form, to start its reagents afresh when it changes
local requested = {}
local Th = ns.Theme
local ink = function(s) return ns.Theme.ink(s) end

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

-- the order's item, as "Transmutation : [item]" for a transmute
local function craftText(o)
  return ns.craftLabel(o, itemText(o.itemID, o.link, o.spellID))
end

-- an order from an offer has a price, not a tip
local function detailText(o)
  return T(o.offer and "DETAIL_OFFER" or "DETAIL", o.qty or 1, ns.matsText(o.mats, o), ns.goldText(o.tip))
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
  -- alternatives (a transmute's essence): the one brought, or "one of them"
  local choice = ns.isChoice(o.itemID, o.spellID)
  local chosen = choice and ns.chosenReagent(o)
  GameTooltip:AddLine(" ")
  if choice and not chosen then GameTooltip:AddLine(T("R_TITLE_ONE"), 1, 0.82, 0)
  else GameTooltip:AddLine(qty > 1 and T("R_TITLE_QTY", qty) or T("R_TITLE"), 1, 0.82, 0) end
  for i, r in ipairs(list) do
    if chosen and r.id ~= chosen then
      -- not this one
    else
    local gives = o.mats and ns.givesReagent(o, i)
    local right, cr, cg, cb = "", 1, 1, 1
    if gives == true then right, cr, cg, cb = T("R_GIVEN"), 0.4, 1, 0.4
    elseif gives == false then right, cr, cg, cb = T("R_CRAFTER"), 1, 0.6, 0.25 end
    GameTooltip:AddDoubleLine(r.n * qty .. " x " .. reagentName(r.id), right, 1, 1, 1, cr, cg, cb)
    end
  end
end

-- A click in the window (kept as a wrapper: a hardware event, should an action need one).
local function clicked(fn)
  return function(...) return fn(...) end
end


-- ---------------------------------------------------------------------------
-- A click on a job opens the profession window on its recipe. Opening that window means
-- casting the profession's spell, which only a secure button may do, on a click. One such
-- button sits outside our window (a secure child would lock the window in combat) and is
-- laid over the job under the mouse; in combat it stays away and the click only explains.

local opener
local function inCombat() return InCombatLockdown and InCombatLockdown() and true or false end

local function hideOpener()
  if opener and opener:IsShown() and not inCombat() then opener:Hide() end
end

-- The game acts on the press or on the release of the button, per its own setting.
local function acts(down)
  local onDown = GetCVarBool and GetCVarBool("ActionButtonUseKeyDown") and true or false
  return (down and true or false) == onDown
end

local function getOpener()
  if opener or inCombat() then return opener end
  local ok, b = pcall(CreateFrame, "Button", "ForeverCraftOrderOpener", UIParent, "SecureActionButtonTemplate")
  if not ok or not b then return nil end
  opener = b
  b:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
  Th.fill(b, Th.C.hover, 0.06, "HIGHLIGHT")
  b:SetScript("PreClick", function(self, _, down)
    if not acts(down) then return end
    local job = self.job
    if inCombat() then
      if job then ns.Recipes.cannotOpen(job.itemID, job.spellID) end
      return
    end
    local spell = job and ns.Recipes.showRecipe(job.itemID, job.spellID, job.qty, ns.chosenReagent(job))
    self:SetAttribute("type", spell and "spell" or nil)
    self:SetAttribute("spell", spell)
  end)
  -- cast once: the other half of the click (press or release) finds nothing to cast
  b:SetScript("PostClick", function(self)
    if inCombat() then return end
    self:SetAttribute("type", nil)
    self:SetAttribute("spell", nil)
  end)
  b:SetScript("OnEnter", function(self)
    local r = self.row
    if r and r:GetScript("OnEnter") then r:GetScript("OnEnter")(r) end
  end)
  b:SetScript("OnLeave", function()
    GameTooltip:Hide()
    hideOpener()
  end)
  b:EnableMouseWheel(true)
  b:SetScript("OnMouseWheel", function(_, delta)
    hideOpener()
    local wheel = scroll and scroll:GetScript("OnMouseWheel")
    if wheel then wheel(scroll, delta) end
  end)
  ns.on("PLAYER_REGEN_DISABLED", function() if b:IsShown() then b:Hide() end end) -- still allowed then
  b:Hide()
  return b
end

-- Over the job's icon and texts (its buttons stay free), within the visible list.
local function placeOpener(r)
  if inCombat() or not r.job then return end
  local o = getOpener()
  local left, top, bottom = r:GetLeft(), r:GetTop(), r:GetBottom()
  local right = r:GetRight()
  for b = #r.buttons, 1, -1 do
    local btn = r.buttons[b]
    if btn:IsShown() and btn:GetLeft() then right = btn:GetLeft() - 4; break end
  end
  local sTop, sBottom = scroll:GetTop(), scroll:GetBottom()
  if not (o and left and right and top and bottom and sTop and sBottom) then return end
  top, bottom = math.min(top, sTop), math.max(bottom, sBottom)
  if top <= bottom or right <= left then hideOpener(); return end
  local k = r:GetEffectiveScale() / UIParent:GetEffectiveScale()
  o:ClearAllPoints()
  o:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left * k, top * k)
  o:SetSize((right - left) * k, (top - bottom) * k)
  o:SetFrameStrata(frame:GetFrameStrata())
  o:SetFrameLevel(r:GetFrameLevel() + 10)
  o.row, o.job = r, r.job
  o:Show()
end

-- a form label, without its colon (labels sit above their field)
local function label(key) return (T(key):gsub("%s*:%s*$", "")) end

-- ---------------------------------------------------------------------------
-- rows

local function getRow(i)
  if rows[i] then return rows[i] end
  local r = CreateFrame("Frame", nil, content)
  r:SetHeight(ROW_H)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
  r:SetPoint("RIGHT", content, "RIGHT", 0, 0)
  Th.fill(r, i % 2 == 0 and Th.C.alt or Th.C.surface, 1)
  local sep = Th.line(r)
  sep:SetPoint("BOTTOMLEFT"); sep:SetPoint("BOTTOMRIGHT")
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(32, 32)
  r.icon:SetPoint("LEFT", 8, 0)
  r.name = Th.text(r, Th.F.text)
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 10, 2)
  r.detail = Th.text(r, Th.F.small)
  r.detail:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -3)
  r.meta = Th.text(r, Th.F.muted)
  r.meta:SetPoint("TOPLEFT", r.detail, "BOTTOMLEFT", 0, -2)
  for _, fs in ipairs({ r.name, r.detail, r.meta }) do fs:SetWidth(300) end
  r.buttons = {}
  for b = 1, MAX_BUTTONS do
    local btn = Th.button(r, 84, nil, b == 1 and "primary" or "secondary")
    if b == 1 then btn:SetPoint("RIGHT", r, "RIGHT", -10, 0)
    else btn:SetPoint("RIGHT", r.buttons[b - 1], "LEFT", -6, 0) end
    r.buttons[b] = btn
  end
  r:EnableMouse(true)
  r:SetScript("OnEnter", function(self)
    if self.tip then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      self.tip()
      GameTooltip:Show()
      return
    end
    if not (self.itemID or self.spellID) then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.spellID then GameTooltip:SetSpellByID(self.spellID) else GameTooltip:SetItemByID(self.itemID) end
    if self.order then UI.addReagentLines(self.order) end
    if self.job then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(T("CRAFT_CLICK"), 0.4, 0.8, 1)
    end
    GameTooltip:Show()
    if self.job and not (opener and opener:IsShown() and opener.row == self) then placeOpener(self) end
  end)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- a job clicked without the secure button over it (in combat): explain
  r:SetScript("OnMouseUp", function(self, button)
    local job = self.job
    if button ~= "LeftButton" or not job then return end
    if inCombat() then ns.Recipes.cannotOpen(job.itemID, job.spellID); return end
    local spell = ns.Recipes.showRecipe(job.itemID, job.spellID, job.qty)
    if spell then ns.say(T("CRAFT_OPEN_FIRST", spell)) end
  end)
  rows[i] = r
  return r
end

-- d = { itemID or spellID, name, detail, meta, actions = { {label, fn, disabled}, ... } (right to left),
--       job = the order to make, when a click opens its recipe;
--       icon and tip (a function filling the tooltip): for a row that is not a craft;
--       wide: the texts take all the room the buttons leave }
local function setRow(r, d)
  r.itemID, r.spellID, r.order, r.job, r.tip = d.itemID, d.spellID, d.order, d.job, d.tip or false
  -- four buttons: narrower, and the texts make room
  local bw = #d.actions >= 4 and 74 or 84
  local n = #d.actions
  local room = W - 44 - 60 - n * bw - (n - 1) * 6 - 16
  local textW = d.wide and room or math.min(300, room)
  for _, fs in ipairs({ r.name, r.detail, r.meta }) do fs:SetWidth(textW) end
  r.icon:SetTexture(d.icon or ns.craftIcon(d))
  r.name:SetText(ink(d.name))
  r.detail:SetText(ink(d.detail))
  r.meta:SetText(ink(d.meta))
  for b = 1, MAX_BUTTONS do
    local btn, a = r.buttons[b], d.actions[b]
    btn:SetWidth(bw)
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

-- An alchemist's transmute cooldown: "CD prêt" in green, or "CD dans 14 h" in orange.
local function cdText(o)
  if not (ns.isTransmute(o.itemID, o.spellID) and ns.Recipes.canCraft(o.itemID, o.spellID) == true) then return "" end
  local wait = ns.Recipes.cooldownLeft(o.itemID, o.spellID)
  if wait <= 0 then return "   |cff40ff40" .. T("CD_READY") .. "|r" end
  return "   |cffff9933" .. T("CD_IN", ns.Offers.waitText(wait)) .. "|r"
end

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
      name = craftText(s),
      detail = detailText(s) .. craft .. cdText(s),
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

-- "dispo maintenant" in green, or "dispo dans 14 h" in orange
local function readyText(wait)
  if wait <= 0 then return "|cff40ff40" .. T("READY_NOW") .. "|r" end
  return "|cffff9933" .. T("READY_IN", ns.Offers.waitText(wait)) .. "|r"
end

local function offerDetail(o)
  return ns.Offers.priceText(o.price) .. " · " .. ns.Offers.matsText(o.mats, o) .. " · " .. readyText(ns.Offers.waitLeft(o))
end

local function offersData()
  local only = ns.db.settings.onlyReady
  local filter = only and function(s) return ns.Offers.waitLeft(s) <= 0 end or nil
  local out = {}
  for _, s in ipairs(ns.Offers.board(filter)) do
    local checked = ns.Offers.verified(s) and ("  |cff40ff40" .. T("VERIFIED") .. "|r") or ""
    out[#out + 1] = {
      itemID = s.itemID, spellID = s.spellID, order = s,
      name = craftText(s),
      detail = offerDetail(s),
      meta = ns.shortName(s.owner) .. " · " .. ns.ageText(s.postedAt) .. (s.via == "sync" and (" · " .. T("RELAYED")) or "") .. checked,
      actions = {
        { label = s.state == "pending" and T("WAITING") or T("RESERVE"), disabled = s.state == "pending",
          fn = function() ns.Offers.reserve(ns.Offers.key(s.owner, s.id)) end },
        { label = T("WHISPER"), fn = function() whisper(s.owner) end },
      },
    }
  end
  return out, T(only and "EMPTY_OFFERS_READY" or "EMPTY_OFFERS")
end

local function ownOffersData(out)
  for _, o in ipairs(ns.Offers.ownList()) do
    local id = o.id
    local meta, first
    local by = ns.Offers.reservedBy(o)
    if by then
      meta = T("ST_OFFER_RESERVED", ns.shortName(by), ns.ageText(o.reservedAt))
      first = { label = T("WHISPER"), fn = function() whisper(by) end }
    elseif o.status == "draft" then
      meta = T("ST_OFFER_DRAFT")
      first = { label = T("PUBLISH"), fn = function() ns.Offers.republish(id) end }
    else
      meta = T("ST_OFFER_OPEN", ns.ageText(o.postedAt)) .. (ns.Offers.isExpired(o) and T("ST_EXPIRED") or "")
      local wait = ns.Offers.repostIn(o)
      first = { label = wait > 0 and T("REPOST_IN", ns.Offers.waitText(wait)) or T("REPUBLISH"), disabled = wait > 0,
                fn = function() ns.Offers.republish(id) end }
    end
    out[#out + 1] = { itemID = o.itemID, spellID = o.spellID, order = o, name = craftText(o),
      detail = offerDetail(o), meta = meta,
      actions = { first, { label = T("REMOVE"), fn = function() ns.Offers.remove(id) end } } }
  end
end

local function mineData()
  local out = {}
  ownOffersData(out)
  for _, o in ipairs(ns.Orders.ownList()) do
    local id = o.id
    local meta, actions
    if o.status == "draft" then
      meta = T("ST_DRAFT")
      actions = {
        { label = T("PUBLISH"), fn = function() ns.Orders.republish(id) end },
        { label = T("CANCEL"), fn = function() ns.Orders.cancel(id) end },
      }
    elseif o.status == "reserving" then
      meta = T("ST_RESERVING", ns.shortName(o.taker))
      actions = {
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
    out[#out + 1] = { itemID = o.itemID, spellID = o.spellID, order = o, name = craftText(o),
      detail = detailText(o), meta = meta, actions = actions }
  end
  return out, T("EMPTY_MINE")
end

local function jobsData()
  local out = {}
  for _, s in ipairs(ns.Orders.jobs()) do
    local k = ns.Orders.key(s.owner, s.id)
    out[#out + 1] = {
      itemID = s.itemID, spellID = s.spellID, order = s, job = s,
      name = craftText(s),
      detail = detailText(s) .. cdText(s),
      meta = T(s.offer and "JOB_META_OFFER" or "JOB_META", ns.shortName(s.owner), ns.ageText(s.acceptedAt)),
      actions = {
        { label = T("HONOR_BTN"), fn = function() ns.Orders.honor(k) end },
        { label = T("WHISPER"), fn = function() whisper(s.owner) end },
        { label = T("INVITE"), fn = function() invite(s.owner) end },
        { label = T("GIVE_UP"), fn = function() ns.Orders.release(k) end },
      },
    }
  end
  return out, T("EMPTY_JOBS")
end

local ONLINE_TEXT = { online = "|cff40ff40%s|r", offline = "|cff888888%s|r", asking = "|cff8a93ad%s|r" }
local ONLINE_KEY = { online = "ART_ONLINE", offline = "ART_OFFLINE", asking = "ART_ASKING" }

local function onlineText(state)
  return state and ONLINE_TEXT[state]:format(T(ONLINE_KEY[state])) or ""
end

-- Where a player's recipe list stands: the tooltip's line, the button's label.
local RECIPE_TIP = { asking = "ART_RECIPES_ASKING", offline = "ART_RECIPES_OFFLINE", none = "ART_RECIPES_NONE",
                     missing = "ART_RECIPES_MISSING" }
local RECIPE_BTN = { known = "ART_BTN_RECIPES", asking = "ART_BTN_ASKING", offline = "ART_BTN_RECIPES",
                     none = "ART_BTN_RETRY", missing = "ART_BTN_ASK" }

-- The Recipes button: opens the catalog on their recipes, or asks for them first.
local function recipesAction(name, skill)
  local rs = ns.Artisans.recipeState(name) or "missing"
  return { label = T(RECIPE_BTN[rs]), disabled = rs == "asking" or rs == "offline",
           fn = function() ns.Artisans.showRecipes(name, skill) end }
end

-- Tooltip of a player: each profession and its level, what we know of them and since when.
local function artisanTip(e, focus)
  return function()
    local A = ns.Artisans
    GameTooltip:SetText(ns.shortName(e.name))
    for _, id in ipairs(A.sorted(e.skills, focus)) do
      local s = e.skills[id]
      GameTooltip:AddDoubleLine(A.skillName(id), s[1] .. " / " .. s[2], 1, 1, 1, 1, 0.82, 0)
    end
    GameTooltip:AddLine(" ")
    if A.crafts(e.skills) then
      local rs = A.recipeState(e.name)
      if rs == "known" then GameTooltip:AddLine(T("ART_RECIPES", ns.Crafters.count(e.name)), 0.8, 0.8, 0.8)
      else GameTooltip:AddLine(T(RECIPE_TIP[rs or "missing"]), 0.8, 0.8, 0.8, true) end
    end
    GameTooltip:AddLine(T(e.relay and "ART_NEWS_RELAY" or "ART_NEWS", ns.ageText(e.at)), 0.6, 0.64, 0.75, true)
    local state = A.onlineState(e.name)
    if state then GameTooltip:AddLine(onlineText(state)) end
  end
end

local function artisansData()
  local A = ns.Artisans
  local query = form.search and form.search:GetText() or ""
  local list, focus = A.search(query, ns.db.settings.onlyOnline)
  local out, names = {}, {}
  for _, e in ipairs(list) do
    local name = e.name
    local state = A.onlineState(name)
    local top = A.sorted(e.skills, focus)[1]
    local meta = T(e.relay and "ART_NEWS_RELAY" or "ART_NEWS", ns.ageText(e.at))
    if state then meta = onlineText(state) .. " · " .. meta end
    out[#out + 1] = {
      icon = A.skillIcon(top), tip = artisanTip(e, focus), wide = true,
      name = ns.shortName(name), detail = A.skillsText(e.skills, focus), meta = meta,
      actions = {
        { label = T("WHISPER"), fn = function() whisper(name) end },
        { label = T("INVITE"), fn = function() invite(name) end },
      },
    }
    if A.crafts(e.skills) then
      local actions = out[#out].actions
      actions[#actions + 1] = recipesAction(name, A.firstCraft(A.sorted(e.skills, focus)))
    end
    names[#names + 1] = name
  end
  A.ping(names) -- the first ones not asked lately: are they online?
  local empty = "EMPTY_ARTISANS"
  if #A.list() > 0 then empty = query:find("%S") and "EMPTY_ARTISANS_MATCH" or "EMPTY_ARTISANS_ONLINE" end
  return out, T(empty)
end

local DATA = { board = boardData, offers = offersData, mine = mineData, jobs = jobsData, artisans = artisansData }

-- Whether the tab is shown for this character's role (a tab with work left stays).
local function tabShown(t)
  local role = ns.role()
  if t == "board" then return role ~= "buyer" end
  if t == "jobs" then return role ~= "buyer" or #ns.Orders.jobs() > 0 end
  if t == "offers" then return role ~= "crafter" end
  return true
end

-- The form's modes for this role: orders, offers, or both.
local function modeAllowed(mode)
  local role = ns.role()
  if mode == "offer" then return role ~= "buyer" end
  return role ~= "crafter"
end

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
  local offer = formMode == "offer"
  local choice = craft and ns.isChoice(craft.itemID, craft.spellID) and not offer
  if key ~= formKey then
    -- another recipe: its reagents follow the choice made above; a transmute is a
    -- cooldown bought, the buyer brings the reagents (for a choice, the first one)
    formKey = key
    if craft and ns.isTransmute(craft.itemID, craft.spellID) then matsMode = 1 end
    provided = (list and matsMode == 1) and allMask(list) or 0
    if choice and list and matsMode == 1 then matsMode, provided = 2, 1 end
  end
  local qty = offer and 1 or (tonumber(form.qty:GetText()) or 1)
  form.rLabel:SetText(label("F_REAGENTS"))
  for i = 1, MAX_REAGENTS do
    local b, r = form.reagents[i], list and list[i]
    if r then
      local given = math.floor(provided / 2 ^ (i - 1)) % 2 == 1
      b.reagent = r
      b.given = given
      b.icon:SetTexture(ns.itemIcon(r.id) or 134400)
      b.icon:SetDesaturated(not given)
      b.icon:SetAlpha(given and 1 or 0.4)
      b.check:SetShown(given)
      b.count:SetText(r.n * qty)
      b:Show()
    else
      b.reagent = nil
      b:Hide()
    end
  end
  local hint = offer and "F_REAGENTS_HINT_OFFER" or "F_REAGENTS_HINT"
  if craft and ns.isChoice(craft.itemID, craft.spellID) then hint = offer and "F_HINT_CHOICE_OFFER" or "F_HINT_CHOICE"
  elseif craft and not offer and ns.isTransmute(craft.itemID, craft.spellID) then hint = "F_HINT_TRANSMUTE" end
  if not craft then hint = "F_REAGENTS_NONE"
  elseif not list then
    local many = ns.REAGENTS and ns.REAGENTS[craft.spellID and ("e" .. craft.spellID) or craft.itemID] == false
    hint = many and "F_REAGENTS_MANY" or "F_REAGENTS_UNKNOWN"
  end
  form.rHint:SetText(T(hint))
  form.rHint:ClearAllPoints()
  if list then form.rHint:SetPoint("LEFT", form.reagents[math.min(#list, MAX_REAGENTS)], "RIGHT", 12, 0)
  else form.rHint:SetPoint("LEFT", form.reagents[1], "LEFT", 0, 0) end
end

-- chips side by side, each as wide as its text
local function chain(chips)
  for i = 2, #chips do
    chips[i]:ClearAllPoints()
    chips[i]:SetPoint("LEFT", chips[i - 1], "RIGHT", 6, 0)
  end
end

-- Offer form: when the recipe can be made, or why it cannot be offered.
local function offerInfo(craft)
  if not craft then return "" end
  local can = ns.Recipes.canCraft(craft.itemID, craft.spellID)
  if can == nil then return "|cffff9933" .. T("F_OFFER_NOPROF") .. "|r" end
  if not can then return "|cffff6060" .. T("F_OFFER_UNKNOWN") .. "|r" end
  local wait = ns.Recipes.cooldownLeft(craft.itemID, craft.spellID)
  return wait > 0 and ("|cffff9933" .. T("F_OFFER_WAIT", ns.Offers.waitText(wait)) .. "|r")
    or ("|cff40ff40" .. T("READY_NOW") .. "|r")
end

local function refreshForm()
  if not modeAllowed(formMode) then formMode = formMode == "offer" and "order" or "offer" end
  refreshReagents()
  local offer = formMode == "offer"
  Th.setChip(form.modeOrder, T("MODE_ORDER"), not offer)
  Th.setChip(form.modeOffer, T("MODE_OFFER"), offer)
  form.modeOrder:SetShown(modeAllowed("order"))
  form.modeOffer:SetShown(modeAllowed("offer"))
  if modeAllowed("order") then
    chain({ form.modeOrder, form.modeOffer })
  else
    form.modeOffer:ClearAllPoints()
    form.modeOffer:SetPoint("LEFT", 0, 0)
  end
  form.l1:SetText(label("F_ITEM"))
  form.l2:SetText(label(offer and "F_PRICE" or "F_QTY"))
  form.l3:SetText(label("F_TIP"))
  for _, w in ipairs({ form.qty, form.l3, form.tip }) do w:SetShown(not offer) end
  form.price:SetShown(offer)
  form.offerInfo:SetShown(offer)
  form.item.hint:SetText(T("F_ITEM_HINT"))
  form.matsLabel:SetText(label("F_MATS_LABEL"))
  -- alternatives (a transmute's essence): none, or the one brought
  local fc = ns.craftFromText(form.item:GetText())
  local choice = fc and ns.isChoice(fc.itemID, fc.spellID)
  for m = 0, 2 do
    local on = matsMode == m or (choice and m == 1 and matsMode == 2)
    Th.setChip(form.mats[m], offer and ns.Offers.matsText(m) or ns.matsText(m), on)
  end
  form.mats[2]:SetShown(not choice)
  chain({ form.mats[0], form.mats[1], form.mats[2] })
  form.targetLabel:SetText(label("F_TARGET_LABEL"))
  local tradeText = T("F_TARGET_TRADE") .. (ns.Chat.tradeChannel() and "" or T("F_TRADE_OFF"))
  Th.setChip(form.toTrade, tradeText, ns.db.settings.announceTrade and true or false)
  local _, online = ns.Network.counts()
  form.netInfo:SetText(T("F_NET_ONLINE", online))
  form.publish:SetText(T("PUBLISH"))
  form.catalog:SetText(T("CAT_BUTTON"))
  local craft = ns.craftFromText(form.item:GetText())
  form.preview:SetTexture(craft and ns.craftIcon(craft) or nil)
  form.offerInfo:SetText(offer and offerInfo(craft) or "")
end

local function done()
  form.item:SetText("")
  form.qty:SetText("1")
end

-- An order, or an offer of ours, from the form; link: the game's own.
local function create(itemID, link, spellID)
  local o, err
  if formMode == "offer" then
    o, err = ns.Offers.create(itemID, link, tonumber(form.price:GetText()) or 0, matsMode, spellID, provided)
    if not o then ns.say(T("F_OFFER_FAILED", err)); return end
  else
    o, err = ns.Orders.create(itemID, link, tonumber(form.qty:GetText()) or 1, matsMode,
      tonumber(form.tip:GetText()) or 0, spellID, provided)
    if not o then ns.say(T("F_FAILED", err)); return end
  end
  done()
end

local function publish()
  local text = form.item:GetText()
  local craft = ns.craftFromText(text)
  if not craft then ns.say(T("F_NEED_ITEM")); return end
  if craft.spellID then
    -- the game's own link: the one shift-clicked into the box, else GetSpellLink's
    local link = ns.linkInText(text)
    if not (link and ns.craftFromText(link).spellID == craft.spellID) then link = ns.spellLink(craft.spellID) end
    if not link then ns.say(T("F_NOT_FOUND", craft.spellID)); return end
    create(nil, link, craft.spellID)
    return
  end
  local id = craft.itemID
  ns.loadItem(id, function()
    local link = ns.itemLink(id)
    if not link then ns.say(T("F_NOT_FOUND", id)); return end
    create(id, link, nil)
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
  -- what the form posts: an order, or an offer of ours
  local bar = CreateFrame("Frame", nil, frame)
  bar:SetPoint("TOPLEFT", 18, -92)
  bar:SetPoint("TOPRIGHT", -18, -92)
  bar:SetHeight(24)
  form.modeBar = bar
  form.modeOrder = Th.chip(bar, clicked(function() UI.setMode("order") end))
  form.modeOrder:SetPoint("LEFT", 0, 0)
  form.modeOffer = Th.chip(bar, clicked(function() UI.setMode("offer") end))

  -- one line per question: the question on the left, the answer from COL on
  local p = CreateFrame("Frame", nil, frame)
  p:SetPoint("TOPLEFT", 18, -128)
  p:SetPoint("TOPRIGHT", -18, -128)
  p:SetHeight(156)
  form.panel = p
  local COL = 110
  local function rowLabel(y)
    local l = Th.text(p, Th.F.muted)
    l:SetPoint("LEFT", p, "TOPLEFT", 0, y)
    return l
  end

  -- what: the box, its icon, the catalog next to it
  form.l1 = rowLabel(ROWS[1])
  form.item = Th.input(p, 280)
  form.item:SetPoint("LEFT", p, "TOPLEFT", COL, ROWS[1])
  form.item:HookScript("OnTextChanged", refreshForm)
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
  form.preview:SetSize(24, 24)
  form.preview:SetPoint("LEFT", form.item, "RIGHT", 6, 0)
  form.catalog = Th.button(p, 110, nil, "secondary")
  form.catalog:SetPoint("LEFT", form.item, "RIGHT", 38, 0)
  form.catalog:SetScript("OnClick", clicked(function() ns.Browse.toggle(formMode) end))
  form.catalog:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(T("CAT_BUTTON"))
    GameTooltip:AddLine(T("CAT_BUTTON_TT"), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  form.catalog:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- how many, and the tip
  form.l2 = rowLabel(ROWS[2])
  form.qty = Th.input(p, 50, true)
  form.qty:SetPoint("LEFT", p, "TOPLEFT", COL, ROWS[2])
  form.qty:SetText("1")
  form.qty:HookScript("OnTextChanged", function() refreshReagents() end)
  form.l3 = Th.text(p, Th.F.muted)
  form.l3:SetPoint("LEFT", form.qty, "RIGHT", 24, 0)
  form.tip = Th.input(p, 80, true)
  form.tip:SetPoint("LEFT", form.l3, "RIGHT", 10, 0)
  form.tip:SetText("0")
  -- an offer: its price, and whether the recipe can be offered and made now
  form.price = Th.input(p, 80, true)
  form.price:SetPoint("LEFT", p, "TOPLEFT", COL, ROWS[2])
  form.price:SetText("0")
  form.offerInfo = Th.text(p, Th.F.small)
  form.offerInfo:SetPoint("LEFT", form.price, "RIGHT", 16, 0)

  -- mats: three chips
  form.matsLabel = rowLabel(ROWS[3])
  form.mats = {}
  for m = 0, 2 do
    form.mats[m] = Th.chip(p, clicked(function() UI.setMats(m) end))
  end
  form.mats[0]:SetPoint("LEFT", p, "TOPLEFT", COL, ROWS[3])

  -- reagents of the recipe: a click says who brings each one
  form.rLabel = rowLabel(ROWS[4])
  form.reagents = {}
  for i = 1, MAX_REAGENTS do
    local b = CreateFrame("Button", nil, p)
    b:SetSize(28, 28)
    if i == 1 then b:SetPoint("LEFT", p, "TOPLEFT", COL, ROWS[4])
    else b:SetPoint("LEFT", form.reagents[i - 1], "RIGHT", 5, 0) end
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.check = b:CreateTexture(nil, "OVERLAY")
    b.check:SetSize(14, 14)
    b.check:SetPoint("TOPRIGHT", 4, 4)
    b.check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.count:SetPoint("BOTTOMRIGHT", -1, 1)
    Th.fill(b, { 1, 1, 1 }, 0.2, "HIGHLIGHT")
    b:SetScript("OnClick", clicked(function() UI.toggleReagent(i) end))
    b:SetScript("OnEnter", function(self)
      if not self.reagent then return end
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:SetItemByID(self.reagent.id)
      GameTooltip:AddLine(" ")
      local offer = formMode == "offer"
      if self.given then GameTooltip:AddLine(T(offer and "R_BUYER_BRINGS" or "R_YOU_GIVE"), 0.4, 1, 0.4)
      else GameTooltip:AddLine(T(offer and "R_YOU_BRING" or "R_CRAFTER_GIVES"), 1, 0.6, 0.25) end
      GameTooltip:AddLine(T("R_CLICK"), 0.8, 0.8, 0.8)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:Hide()
    form.reagents[i] = b
  end
  form.rHint = Th.text(p, Th.F.muted)

  -- who gets it: the addon users online, and Trade too (an option)
  form.targetLabel = rowLabel(ROWS[5])
  form.toTrade = Th.chip(p, clicked(function()
    ns.db.settings.announceTrade = not ns.db.settings.announceTrade
    ns.refresh()
  end))
  form.toTrade:SetPoint("LEFT", p, "TOPLEFT", COL, ROWS[5])
  form.netInfo = Th.text(p, Th.F.muted)
  form.netInfo:SetPoint("LEFT", form.toTrade, "RIGHT", 10, 0)

  -- the last step: post it
  form.publish = Th.button(p, 120, nil, "primary")
  form.publish:SetHeight(28)
  form.publish:SetPoint("RIGHT", p, "TOPRIGHT", 0, ROWS[5])
  form.publish:SetScript("OnClick", clicked(publish))

  form.line = Th.line(frame)
  form.line:SetPoint("TOPLEFT", 16, -294)
  form.line:SetPoint("TOPRIGHT", -16, -294)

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
  frame = Th.window("ForeverCraftOrderFrame", W, H, "HIGH")
  frame:SetPoint("CENTER")
  frame:SetScript("OnShow", function() UI.refresh() end)
  frame:HookScript("OnHide", hideOpener)
  title = frame.title

  optionsButton = Th.button(frame, 84, nil, "secondary")
  optionsButton:SetPoint("TOPRIGHT", -40, -8)
  optionsButton:SetScript("OnClick", clicked(function() ns.Options.open() end))

  local prev
  for _, t in ipairs(TABS) do
    local b = Th.tab(frame, clicked(function() current = t; UI.refresh() end))
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 14, -50) end
    tabButtons[t] = b
    prev = b
  end
  local sep = Th.line(frame)
  sep:SetPoint("TOPLEFT", 12, -78)
  sep:SetPoint("TOPRIGHT", -12, -78)

  -- board: filter and sync
  form.board = CreateFrame("Frame", nil, frame)
  form.board:SetPoint("TOPLEFT", 18, -92)
  form.board:SetPoint("TOPRIGHT", -18, -92)
  form.board:SetHeight(24)
  form.only = Th.chip(form.board, clicked(function()
    local s = ns.db.settings
    if current == "offers" then s.onlyReady = not s.onlyReady else s.onlyCraftable = not s.onlyCraftable end
    UI.refresh()
  end))
  form.only:SetPoint("LEFT", 0, 0)
  form.sync = Th.button(form.board, 120, nil, "secondary")
  form.sync:SetPoint("RIGHT", 0, 0)
  form.sync:SetScript("OnClick", clicked(function() ns.Orders.requestSync(true) end))

  -- artisans: a search (a name or a profession), online only, sync
  form.artBar = CreateFrame("Frame", nil, frame)
  form.artBar:SetPoint("TOPLEFT", 18, -92)
  form.artBar:SetPoint("TOPRIGHT", -18, -92)
  form.artBar:SetHeight(24)
  form.search = Th.input(form.artBar, 220)
  form.search:SetPoint("LEFT", 0, 0)
  form.search:HookScript("OnTextChanged", function() UI.refresh() end)
  form.online = Th.chip(form.artBar, clicked(function()
    ns.db.settings.onlyOnline = not ns.db.settings.onlyOnline
    UI.refresh()
  end))
  form.online:SetPoint("LEFT", form.search, "RIGHT", 10, 0)
  form.artSync = Th.button(form.artBar, 120, nil, "secondary")
  form.artSync:SetPoint("RIGHT", 0, 0)
  form.artSync:SetScript("OnClick", clicked(function() ns.Orders.requestSync(true) end))

  buildForm()

  scroll, content = Th.scroll(frame)
  scroll:HookScript("OnVerticalScroll", hideOpener)
  content:SetSize(W - 44, 10)

  emptyText = Th.text(frame, Th.F.muted, "CENTER")
  emptyText:SetPoint("CENTER", scroll, "CENTER", 0, 0)
  emptyText:SetWidth(W - 80)
  emptyText:SetWordWrap(true)

  local foot = Th.line(frame)
  foot:SetPoint("BOTTOMLEFT", 12, 32)
  foot:SetPoint("BOTTOMRIGHT", -12, 32)
  statusText = Th.text(frame, Th.F.muted)
  statusText:SetPoint("BOTTOMLEFT", 18, 12)
  statusText:SetPoint("BOTTOMRIGHT", -18, 12)
end

function UI.refresh()
  if not (frame and frame:IsShown() and ns.char) then return end
  if current ~= "mine" and current ~= "artisans" then ns.Orders.verifyBoard() end -- answers come back through ns.refresh
  if current == "offers" then ns.Offers.verifyBoard() end

  title:SetText(T("TITLE"))
  optionsButton:SetText(T("OPTIONS"))
  local s = ns.db.settings
  if current == "offers" then Th.setChip(form.only, T("ONLY_READY"), s.onlyReady and true or false)
  else Th.setChip(form.only, T("ONLY_CRAFTABLE"), s.onlyCraftable and true or false) end
  form.sync:SetText(T("SYNC"))
  form.artSync:SetText(T("SYNC"))
  form.search.hint:SetText(T("ART_SEARCH_HINT"))
  Th.setChip(form.online, T("ART_ONLY_ONLINE"), s.onlyOnline and true or false)

  -- the tabs this role uses, side by side; the open one may have gone
  if not tabShown(current) then
    for _, t in ipairs(TABS) do if tabShown(t) then current = t; break end end
  end
  local counts = { board = #ns.Orders.board(), offers = #ns.Offers.board(),
    mine = #ns.Orders.ownList() + ns.Offers.count(), jobs = #ns.Orders.jobs(), artisans = #ns.Artisans.list() }
  local prev
  for _, t in ipairs(TABS) do
    local b = tabButtons[t]
    local shown = tabShown(t)
    b:SetShown(shown)
    if shown then
      Th.setTab(b, T("TAB_" .. t), counts[t], t == current)
      b:ClearAllPoints()
      if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 14, -50) end
      prev = b
    end
  end

  form.artBar:SetShown(current == "artisans")
  form.board:SetShown(current == "board" or current == "offers")
  form.modeBar:SetShown(current == "mine")
  form.panel:SetShown(current == "mine")
  form.line:SetShown(current == "mine")
  if current == "mine" then refreshForm() end

  scroll:ClearAllPoints()
  scroll:SetPoint("TOPLEFT", 16, LIST_TOP[current])
  scroll:SetPoint("BOTTOMRIGHT", -28, 40)

  local data, empty = DATA[current]()
  for i, d in ipairs(data) do setRow(getRow(i), d) end
  for i = #data + 1, #rows do rows[i].job = nil; rows[i]:Hide() end
  -- the secure button follows the job now under it, or goes
  if opener and opener:IsShown() and not inCombat() then
    if opener.row and opener.row.job and opener.row:IsShown() then placeOpener(opener.row) else hideOpener() end
  end
  content:SetHeight(math.max(10, #data * ROW_H))
  Th.updateScroll(scroll)
  emptyText:SetText(#data == 0 and empty or "")

  local status
  if current == "mine" and formMode == "offer" then
    status = T("STATUS_OFFERS", ns.Offers.count(), ns.MAX_OFFERS, ns.db.settings.expireMinutes)
  elseif current == "mine" then
    status = T("STATUS_MINE", #ns.Orders.ownList(), ns.MAX_OWN, ns.db.settings.expireMinutes)
  elseif current == "artisans" then
    local mine = ns.Artisans.myProfile()
    if ns.role() == "buyer" then status = T("ART_STATUS_BUYER")
    elseif mine ~= "" then status = T("ART_STATUS_MINE", ns.Artisans.skillsText(ns.Artisans.decode(mine)))
    else status = T("ART_STATUS_NONE") end
  else
    local profs = ns.Recipes.professions()
    status = #profs > 0 and T("STATUS_PROFS", table.concat(profs, ", ")) or T("STATUS_NOPROF")
  end
  statusText:SetText(ink(status))
end

function UI.toggle()
  if not frame then build() end
  frame:SetShown(not frame:IsShown())
end

-- A recipe picked in the catalog: its link goes into the form. mode: "offer" for an offer
-- of ours, "order" for an order; nil keeps the form as it is.
function UI.useCraft(link, mode)
  if mode then formMode = mode end
  UI.show("mine")
  form.item:SetText(link)
  if formMode == "offer" then form.price:SetFocus() else form.qty:SetFocus() end
end

-- The form posts an order ("order") or an offer of ours ("offer").
function UI.setMode(mode)
  formMode = mode == "offer" and "offer" or "order"
  UI.refresh()
end

function UI.formMode() return formMode end

function UI.currentTab() return current end
function UI.isShown() return frame ~= nil and frame:IsShown() end

function UI.formItemText() return form.item and form.item:GetText() or "" end

-- Mats choice in the form: none, all, or some (then the reagents say which).
function UI.setMats(m)
  matsMode = m
  local list, craft = formReagents()
  if list then
    if m == 0 then provided = 0 elseif m == 1 then provided = allMask(list) end
    -- alternatives: the one brought (the first, unless one is chosen already)
    if m == 1 and formMode ~= "offer" and ns.isChoice(craft.itemID, craft.spellID) then
      matsMode = 2
      local one
      for i = 1, #list do if one == nil and UI.formProvides(i) then one = 2 ^ (i - 1) end end
      provided = one or 1
    end
  end
  refreshForm()
end

function UI.formProvides(i) return math.floor(provided / 2 ^ (i - 1)) % 2 == 1 end

-- A reagent clicked: the buyer gives it, or not; the mats choice follows.
function UI.toggleReagent(i)
  local list, craft = formReagents()
  if not (list and list[i]) then return end
  local bit = 2 ^ (i - 1)
  local was = math.floor(provided / bit) % 2 == 1
  if ns.isChoice(craft.itemID, craft.spellID) then
    -- alternatives: the buyer brings one of them (an offer: any of them, or none)
    if formMode == "offer" then provided = was and 0 or allMask(list)
    else provided = was and 0 or bit end
  elseif was then provided = provided - bit else provided = provided + bit end
  matsMode = provided == 0 and 0 or (provided == allMask(list) and 1 or 2)
  refreshForm()
end

function UI.formMats() return matsMode, provided end

-- Opens the window on a tab ("board", "offers", "mine", "jobs" or "artisans").
function UI.show(tab)
  if not frame then build() end
  if tab and DATA[tab] then current = tab end
  frame:Show()
  UI.refresh()
end
