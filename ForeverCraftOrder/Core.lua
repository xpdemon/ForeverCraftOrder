-- ForeverCraftOrder - Core: shared helpers, saved data, events, slash commands.
local ADDON, ns = ...

-- The version lives in the .toc only (the release script bumps it there).
do
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  local v = get and get(ADDON, "Version")
  ns.VERSION = (type(v) == "string" and v ~= "" and not v:find("@", 1, true)) and v or "dev"
end
ns.PREFIX = "FCO1"          -- addon-message prefix (max 16 chars)
ns.MAX_OWN = 5              -- active orders a character may have at once
ns.MAX_QTY = 200
ns.MAX_TIP = 100000         -- gold

local DEFAULTS = {
  language = nil,           -- "FR" or "EN"; nil = the game's language
  announceTrade = true,     -- an order or offer is also put in the chat box for Trade (in a city)
  discover = true,          -- look for addon users among the players crossed (Network.lua)
  expireMinutes = 60,       -- an order nobody re-posted is hidden from others after this
  hideChatLines = false,    -- hide other players' order lines from the chat windows
  onlyCraftable = false,    -- board shows only what this character can craft
  onlyReady = false,        -- offers list shows only what can be made now
  catalogUsable = false,    -- catalog shows only what this character can use (class, level)
  onlyOnline = false,       -- artisans list shows only the players found online
  sound = true,
  minimapHide = false,      -- the minimap button is shown
  minimapAngle = 200,       -- its place around the minimap, in degrees
}

-- ---------------------------------------------------------------------------
-- Reagents (from the catalog). An order says which ones the buyer gives: mats 0 none,
-- 1 all, 2 some; with 2, `provided` is a mask, bit i-1 for reagent i in the catalog's order.

-- The reagents of one craft: { {id = item, n = count}, ... }, or nil if unknown.
function ns.reagents(itemID, spellID)
  local flat = ns.REAGENTS and ns.REAGENTS[spellID and ("e" .. spellID) or itemID]
  if not flat then return nil end
  local out = {}
  for i = 1, #flat - 1, 2 do out[#out + 1] = { id = flat[i], n = flat[i + 1] } end
  return out
end

local function bitSet(mask, i) return math.floor(mask / 2 ^ (i - 1)) % 2 == 1 end

-- Transmutes (Catalog.lua): an order of what only a transmute makes buys the alchemist's
-- cooldown. For some (Essence of Water: from Earth or from Undeath) the reagents listed
-- are alternatives: the buyer brings one of them, the mask says which.
function ns.isTransmute(itemID, spellID)
  return not spellID and itemID ~= nil and ns.TRANSMUTES ~= nil and ns.TRANSMUTES[itemID] == true
end

function ns.isChoice(itemID, spellID)
  return not spellID and itemID ~= nil and ns.REAGENT_CHOICE ~= nil and ns.REAGENT_CHOICE[itemID] == true
end

-- The reagent the buyer brings for an order of a choice (its item ID), or nil.
function ns.chosenReagent(o)
  if not (o.mats == 2 and o.provided and ns.isChoice(o.itemID, o.spellID)) then return nil end
  for i, r in ipairs(ns.reagents(o.itemID, o.spellID) or {}) do
    if bitSet(o.provided, i) then return r.id end
  end
  return nil
end

-- Whether the buyer gives reagent i of order o: true, false, or nil (not said).
function ns.givesReagent(o, i)
  if o.mats == 1 then return true end
  if o.mats == 0 then return false end
  if o.provided then return bitSet(o.provided, i) end
  return nil
end

-- A mask read from a message, kept only if it means "some" for this recipe.
function ns.checkProvided(mats, provided, itemID, spellID)
  provided = tonumber(provided)
  local list = ns.reagents(itemID, spellID)
  if mats ~= 2 or not provided or not list or provided % 1 ~= 0 then return nil end
  if provided <= 0 or provided >= 2 ^ #list - 1 then return nil end
  return provided
end

-- "mats provided", or "mats provided: 2 of 3" when the order says which.
function ns.matsText(m, o)
  if m == 2 and o and o.provided then
    local list = ns.reagents(o.itemID, o.spellID)
    if list and ns.isChoice(o.itemID, o.spellID) then
      -- "compos fournies (Essence de terre)"
      local names = {}
      for i, r in ipairs(list) do
        if bitSet(o.provided, i) then names[#names + 1] = ns.itemName(r.id) or "?" end
      end
      if #names > 0 and not table.concat(names, ""):find("?", 1, true) then
        return ns.T("MATS_CHOICE", table.concat(names, ", "))
      end
    end
    if list then
      local n = 0
      for i = 1, #list do if bitSet(o.provided, i) then n = n + 1 end end
      return ns.T("MATS_PART", n, #list)
    end
  end
  return ns.T("MATS_" .. tostring(m))
end

-- ---------------------------------------------------------------------------
-- Values the game may hand us as "secret" (Midnight client) are never compared.

function ns.isSecret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, s = pcall(issecretvalue, v)
  return ok and s == true
end

-- A plain, readable string, or nil.
function ns.str(v)
  if ns.isSecret(v) or type(v) ~= "string" then return nil end
  return v
end

function ns.say(msg)
  print("|cffffb347" .. ns.T("SAY_PREFIX") .. "|r " .. tostring(msg))
end

function ns.debug(...)
  if not (ForeverCraftOrderDB and ForeverCraftOrderDB.debug) then return end
  local t = {}
  for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
  print("|cff888888[FCO]|r " .. table.concat(t, " "))
end

function ns.now()
  return (GetServerTime and GetServerTime()) or time()
end

-- ---------------------------------------------------------------------------
-- Names.
-- WoW Forever has no realms and characters have a surname: a player is "First Surname",
-- exactly as chat senders show it and as whispers take it. UnitName returns the surname
-- where other clients return the realm. Elsewhere names are kept as "Name-Realm".

do
  local toc = GetBuildInfo and select(4, GetBuildInfo())
  ns.FOREVER = type(toc) == "number" and toc >= 16000 and toc < 20000
end

local function surnameSeparator()
  local c = Constants and Constants.CharacterNameSeparatorConsts
  local sep = c and c.CHARACTERNAME_SURNAME_SEPARATOR
  if type(sep) == "string" and sep ~= "" then return sep end
  return " "
end

local realmCache
local function realm()
  if not realmCache or realmCache == "" then
    realmCache = GetNormalizedRealmName and GetNormalizedRealmName() or nil
    if not realmCache or realmCache == "" then
      local r = GetRealmName and GetRealmName() or ""
      realmCache = (r:gsub("[%s%-]", ""))
    end
  end
  return realmCache
end

function ns.normName(n)
  n = ns.str(n)
  if not n or n == "" then return nil end
  if ns.FOREVER then return n end
  if not n:find("-", 1, true) then
    local r = realm()
    if r ~= "" then n = n .. "-" .. r end
  end
  return n
end

function ns.shortName(n)
  if type(n) ~= "string" then return "?" end
  if ns.FOREVER then return n end
  return n:match("^([^%-]+)") or n
end

function ns.me()
  if not ns._me then
    local first, second = UnitName("player")
    if ns.FOREVER and ns.str(second) and second ~= "" then
      ns._me = first .. surnameSeparator() .. second
    else
      ns._me = ns.normName(first)
    end
  end
  return ns._me
end

-- Another player's name, the way whispers take it ("First Surname" on Forever), or nil.
function ns.unitName(unit)
  if type(UnitName) ~= "function" then return nil end
  local ok, first, second = pcall(UnitName, unit)
  first, second = ok and ns.str(first), ok and ns.str(second)
  if not first or first == "" or first == UNKNOWNOBJECT then return nil end
  if second and second ~= "" then
    return first .. (ns.FOREVER and surnameSeparator() or "-") .. second
  end
  return ns.normName(first)
end

-- Is this chat line ours? The sender's GUID says it for sure; the name is the fallback.
-- A GUID match also corrects our own name if the game spells it another way.
function ns.isMe(sender, guid)
  guid = ns.str(guid)
  local mine = UnitGUID and ns.str(UnitGUID("player"))
  if guid and mine then
    if guid ~= mine then return false end
    if sender and sender ~= ns.me() then
      ns.debug("mon nom dans le chat :", sender, "au lieu de", ns.me())
      ns._me = sender
    end
    return true
  end
  return sender ~= nil and sender == ns.me()
end

-- ---------------------------------------------------------------------------
-- Versions. Every addon message carries the sender's version (see Comm); a newer one is
-- reported once per session, and again at the next logins until the addon is updated.

-- "1.2.3", "1.2.3-beta1" -> comparable parts, or nil ("dev", from the sources).
local function versionParts(v)
  if type(v) ~= "string" then return nil end
  local a, b, c, rest = v:match("^(%d+)%.(%d+)%.(%d+)(.*)$")
  if not a then return nil end
  local stage, n = rest:match("^%-(%a+)(%d*)$")
  local rank = (rest == "" and 3) or (stage == "beta" and 2) or 1 -- release > beta > alpha
  return { tonumber(a), tonumber(b), tonumber(c), rank, tonumber(n) or 0 }
end

-- true when version a is newer than version b (both readable).
function ns.versionNewer(a, b)
  local pa, pb = versionParts(a), versionParts(b)
  if not (pa and pb) then return false end
  for i = 1, 5 do
    if pa[i] ~= pb[i] then return pa[i] > pb[i] end
  end
  return false
end

local versionTold = false
function ns.versionSeen(v)
  if not (ns.db and versionParts(v) and versionParts(ns.VERSION)) then return end
  if not ns.versionNewer(v, ns.VERSION) then return end
  if not ns.db.newestVersion or ns.versionNewer(v, ns.db.newestVersion) then ns.db.newestVersion = v end
  if versionTold then return end
  versionTold = true
  ns.say(ns.T("NEW_VERSION", ns.db.newestVersion, ns.VERSION))
end

-- ---------------------------------------------------------------------------
-- Items and money

local GetItemInfoF = (C_Item and C_Item.GetItemInfo) or GetItemInfo

function ns.itemLink(id)
  if not id then return nil end
  local _, link = GetItemInfoF(id)
  return link
end

function ns.itemName(id)
  if not id then return nil end
  return (GetItemInfoF(id))
end

-- The level needed to use the item (0: none), or nil while its data is not in the client cache.
function ns.itemMinLevel(id)
  if not id then return nil end
  local ok, name, _, _, _, req = pcall(GetItemInfoF, id)
  if not ok or not ns.str(name) then return nil end
  return tonumber(req) or 0
end

function ns.itemIcon(id)
  local f = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
  local icon = id and f and f(id)
  return icon or 134400 -- question mark
end

-- Calls cb once the item's data is in the client cache (at once if it already is).
function ns.loadItem(id, cb)
  if ns.itemLink(id) then cb(); return end
  if C_Item and C_Item.DoesItemExistByID and not C_Item.DoesItemExistByID(id) then return end
  if Item and Item.CreateFromItemID then
    local it = Item:CreateFromItemID(id)
    if it and not it:IsItemEmpty() then it:ContinueOnItemLoad(cb); return end
  end
  if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
  C_Timer.After(1, cb)
end

-- Item ID from a link, "item:123" or a bare number typed by the player.
function ns.itemIDFromText(s)
  s = ns.str(s)
  if not s then return nil end
  local id = s:match("|Hitem:(%d+)") or s:match("item:(%d+)") or s:match("^%s*(%d+)%s*$")
  return tonumber(id)
end

-- Enchants: an order may ask for a spell (no item made). The link always comes from the
-- game (a shift-click, or GetSpellLink): the server drops a chat line with a hand-made link.
local GetSpellLinkF = (C_Spell and C_Spell.GetSpellLink) or GetSpellLink
local GetSpellTextureF = (C_Spell and C_Spell.GetSpellTexture) or GetSpellTexture

function ns.spellLink(id)
  if not id or type(GetSpellLinkF) ~= "function" then return nil end
  local ok, link = pcall(GetSpellLinkF, id)
  return ok and ns.str(link) or nil
end

-- What the player wants made, from a link or typed text: { itemID = n } or { spellID = n }.
function ns.craftFromText(s)
  s = ns.str(s)
  if not s then return nil end
  local spell = s:match("|Henchant:(%d+)") or s:match("|Hspell:(%d+)")
    or s:match("^%s*enchant:(%d+)%s*$") or s:match("^%s*spell:(%d+)%s*$")
  if spell then return { spellID = tonumber(spell) } end
  local id = ns.itemIDFromText(s)
  return id and { itemID = id } or nil
end

-- The link the game made for a link in the text (item, enchant or spell), or nil.
function ns.linkInText(s)
  s = ns.str(s)
  return s and (s:match("(|c[^|]*|Hitem:.-|h|r)") or s:match("(|c[^|]*|Henchant:.-|h|r)")
    or s:match("(|c[^|]*|Hspell:.-|h|r)")) or nil
end

-- o: anything with itemID or spellID (an order, a form choice).
function ns.craftLink(o)
  if o.link then return o.link end
  if o.spellID then return ns.spellLink(o.spellID) end
  return ns.itemLink(o.itemID)
end

-- "Transmutation : [Barre d'arcanite]" for a transmute, the text alone otherwise.
function ns.craftLabel(o, text)
  text = text or ns.craftLink(o)
  if text and ns.isTransmute(o.itemID, o.spellID) then return ns.T("TRANSMUTE_LABEL", text) end
  return text
end

function ns.craftIcon(o)
  if o.spellID then
    local ok, icon = pcall(GetSpellTextureF or function() end, o.spellID)
    return (ok and icon) or 136244 -- Trade_Engraving
  end
  return ns.itemIcon(o.itemID)
end

function ns.goldText(g)
  g = tonumber(g) or 0
  if g <= 0 then return ns.T("NONE") end
  local f = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString
  if type(f) == "function" then
    local ok, s = pcall(f, g * 10000)
    if ok and type(s) == "string" then return s end
  end
  return ns.T("GOLD", g)
end

function ns.ageText(t)
  if not t then return "" end
  local d = math.max(0, ns.now() - t)
  if d < 60 then return ns.T("AGO_NOW") end
  if d < 3600 then return ns.T("AGO_MIN", math.floor(d / 60)) end
  return ns.T("AGO_H", math.floor(d / 3600))
end

function ns.notify(msg, loud)
  ns.say(msg)
  if not (ns.db and ns.db.settings.sound) then return end
  local kit = SOUNDKIT and (loud and SOUNDKIT.READY_CHECK or SOUNDKIT.TELL_MESSAGE)
  if kit and PlaySound then pcall(PlaySound, kit, "Master") end
  if loud and RaidNotice_AddMessage and RaidWarningFrame and ChatTypeInfo then
    pcall(RaidNotice_AddMessage, RaidWarningFrame, msg, ChatTypeInfo["RAID_WARNING"])
  end
end

-- What this character comes for (chosen in the setup assistant or the options):
-- "crafter", "buyer" or "both" (the default). A buyer is not listed among the artisans,
-- shares no recipe list and does not see the orders to make.
function ns.role()
  local r = ns.char and ns.char.role
  return (r == "crafter" or r == "buyer") and r or "both"
end

function ns.refresh()
  if ns.UI and ns.UI.refresh then ns.UI.refresh() end
  if ns.Options and ns.Options.refresh then ns.Options.refresh() end
end

-- ---------------------------------------------------------------------------
-- Events: several modules may listen to the same one.

local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns.on(ev, fn)
  if not handlers[ev] then
    handlers[ev] = {}
    if not pcall(eventFrame.RegisterEvent, eventFrame, ev) then ns.debug("évènement absent", ev) end
  end
  table.insert(handlers[ev], fn)
end

eventFrame:SetScript("OnEvent", function(_, ev, ...)
  local list = handlers[ev]
  if not list then return end
  for i = 1, #list do
    local ok, err = pcall(list[i], ...)
    if not ok then
      ns.debug("erreur", ev, err)
      if geterrorhandler then geterrorhandler()(err) end
    end
  end
end)

-- Called once the character's data is ready (PLAYER_LOGIN).
local readyList = {}
function ns.onReady(fn) readyList[#readyList + 1] = fn end

ns.on("ADDON_LOADED", function(name)
  if name ~= ADDON then return end
  ForeverCraftOrderDB = ForeverCraftOrderDB or {}
  local db = ForeverCraftOrderDB
  db.settings = db.settings or {}
  for k, v in pairs(DEFAULTS) do
    if db.settings[k] == nil then db.settings[k] = v end
  end
  -- up to 0.13: the addon's own channel (gone, the orders travel from addon to addon); its
  -- name stays, for the player who is still in it (see Channel.lua)
  db.settings.publishTo, db.settings.autoJoin = nil, nil
  db.chars = db.chars or {}
  db.peers = db.peers or {}   -- [Name-Realm] = last time we heard from them (server time)
  db.seen = db.seen or {}     -- other players' orders, [Owner-Realm#id] = order
  ns.db = db
end)

-- Versions up to 0.2.0 kept Forever names with a trailing "-" (no realm) and without the
-- surname ("Maleb-" for "Maleb Bank"); our own echo then looked like someone else's order.
local function repairNames(me)
  local db = ns.db
  local function fix(n) return type(n) == "string" and (n:gsub("%-$", "")) or n end

  local first = UnitName("player")
  local mineOld = type(first) == "string" and (first .. "-") or nil
  local chars = {}
  for key, c in pairs(db.chars) do
    local nk = (key == mineOld) and me or fix(key)
    if not chars[nk] or key == mineOld then chars[nk] = c end
  end
  db.chars = chars
  for name, c in pairs(chars) do
    for _, o in pairs(c.orders or {}) do
      o.owner = name
      o.taker = fix(o.taker)
    end
  end

  local peers = {}
  for n, t in pairs(db.peers) do
    n = fix(n)
    if n ~= me then peers[n] = t end
  end
  db.peers = peers

  local seen = {}
  for _, s in pairs(db.seen) do
    s.owner = fix(s.owner)
    if s.state == "offline" then s.state = nil end -- whispers went to "Name-": nobody
    if s.owner and s.owner ~= me and s.id then seen[s.owner .. "#" .. s.id] = s end
  end
  db.seen = seen
  db.settings.channel = nil -- setting of 0.1.0
end

ns.on("PLAYER_LOGIN", function()
  local me = ns.me()
  if ns.FOREVER then repairNames(me) end
  local c = ns.db.chars[me] or {}
  c.orders = c.orders or {}       -- own orders, [id] = order
  c.craftable = c.craftable or {} -- [profession] = { [itemID] = true }
  ns.db.chars[me] = c
  ns.char = c
  if ns.db.newestVersion and not ns.versionNewer(ns.db.newestVersion, ns.VERSION) then
    ns.db.newestVersion = nil -- the addon was updated since
  end
  if ns.db.newestVersion then C_Timer.After(10, function() ns.versionSeen(ns.db.newestVersion) end) end
  for i = 1, #readyList do
    local ok, err = pcall(readyList[i])
    if not ok and geterrorhandler then geterrorhandler()(err) end
  end
end)

-- ---------------------------------------------------------------------------
-- Slash commands and the addon compartment

local function help()
  for _, k in ipairs({ "HELP_OPEN", "HELP_NEW", "HELP_OPTIONS", "HELP_SETUP", "HELP_CATALOG", "HELP_SYNC", "HELP_CONTACTS", "HELP_ADD", "HELP_MINIMAP", "HELP_TEST", "HELP_DEBUG" }) do ns.say(ns.T(k)) end
end

SLASH_FOREVERCRAFTORDER1 = "/fco"
SLASH_FOREVERCRAFTORDER2 = "/commandes"
SlashCmdList.FOREVERCRAFTORDER = function(raw)
  raw = (raw or ""):match("^%s*(.-)%s*$")
  local msg = raw:lower()
  local word, rest = raw:match("^(%S+)%s+(.+)$")
  if msg == "" then
    if ns.UI then ns.UI.toggle() end
  elseif msg == "new" or msg == "nouvelle" then
    if ns.UI then ns.UI.show("mine") end
  elseif msg == "options" or msg == "config" then
    if ns.Options then ns.Options.open() end
  elseif msg == "assistant" or msg == "setup" then
    if ns.Setup then ns.Setup.show(1) end
  elseif msg == "catalogue" or msg == "catalog" then
    if ns.Browse then ns.Browse.show() end
  elseif msg == "minimap" then
    ns.Minimap.toggle()
  elseif msg == "test" then
    ns.Test.start()
  elseif msg == "test stop" or msg == "stop" then
    ns.Test.stop()
  elseif msg == "sync" then
    ns.Orders.requestSync(true)
  elseif msg == "contacts" or msg == "reseau" or msg == "réseau" or msg == "network" then
    ns.Network.report()
  elseif word and (word:lower() == "ajouter" or word:lower() == "add") then
    ns.Network.add(rest)
  elseif msg == "ajouter" or msg == "add" then
    ns.say(ns.T("NET_ADD_USAGE"))
  elseif msg == "debug" then
    ForeverCraftOrderDB.debug = not ForeverCraftOrderDB.debug
    ns.say(ns.T(ForeverCraftOrderDB.debug and "DEBUG_ON" or "DEBUG_OFF"))
  else
    help()
  end
end

function ForeverCraftOrder_OnAddonCompartmentClick()
  if ns.UI then ns.UI.toggle() end
end
