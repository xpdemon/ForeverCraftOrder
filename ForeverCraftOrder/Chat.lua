-- ForeverCraftOrder - Chat: an order is published as an ordinary chat line.
--
-- The live realms do not let an addon post a chat line itself, so the addon puts the line
-- into the chat box and the player's own Enter sends it. The line reads normally for
-- everyone and ends in a short tag the addon parses (the same in every language):
--   Cherche artisan : [Item] x2, compos fournies, pourboire 5 po <FCO:k3p9:2:1:5>
--   LF crafter: [Item] x2, mats provided, tip 5g <FCO:k3p9:2:1:5>
-- tag = <FCO:id:quantity:mats:tip>  (mats 0 none, 1 all, 2 part; tip in whole gold)
--       <FCO:id:quantity:2:tip:mask> when the buyer says which reagents they give (ns.reagents)
-- The link in the line says what is ordered: an item, or an enchant (enchant/spell link).
-- A crafter's offer (Offers.lua) has its own tag, which versions up to 0.6 do not read:
--   Je fabrique [Item] : 5 po, compos à apporter <FCO+k3p9:5:1:0>
-- offer tag = <FCO+id:price:mats:minutes before it can be made again[:mask]>
-- Lines are read in every channel the player has joined, and in the guild.
local ADDON, ns = ...

local Chat = {}
ns.Chat = Chat

local TAG_PATTERN = "<FCO:(%w+):(%d+):(%d):(%d+):?(%d*)>"
local OFFER_PATTERN = "<FCO%+(%w+):(%d+):(%d):(%d+):?(%d*)>"
local MAX_WAIT_MIN = 30 * 1440   -- minutes before it can be made again, at most
local TRADE_ZONE_CHANNEL = 2
local TRADE_NAMES = { "commerce", "trade", "handel", "comercio", "commercio" }

function Chat.tag(o)
  if o.mats == 2 and o.provided then
    return ("<FCO:%s:%d:%d:%d:%d>"):format(o.id, o.qty, o.mats, o.tip, o.provided)
  end
  return ("<FCO:%s:%d:%d:%d>"):format(o.id, o.qty, o.mats, o.tip)
end

-- The line's wording can be the player's own (options): a template with {fields}, French or
-- English names. Only {objet}/{item} is required (the link the addon reads); the tag is
-- always added at the end, and the player's text may not hold escape codes or a tag.
local FIELDS = { objet = "item", item = "item", qte = "qty", qty = "qty",
  compos = "mats", mats = "mats", pourboire = "tip", tip = "tip" }
local MAX_LINE = 255
Chat.MAX_TEMPLATE = 150

-- A template typed by the player, cleaned: the text to keep (nil = the default wording),
-- or nil and the reason it cannot be used.
function Chat.cleanTemplate(t)
  t = ns.str(t)
  if not t then return nil end
  t = t:gsub("|", ""):gsub("<[Ff][Cc][Oo][^>]*>?", ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
  if t == "" then return nil end
  if #t > Chat.MAX_TEMPLATE then t = t:sub(1, Chat.MAX_TEMPLATE) end
  for name in t:gmatch("{(%a+)}") do
    if FIELDS[name:lower()] == "item" then return t end
  end
  return nil, "O_TPL_NEED_ITEM"
end

function Chat.fill(template, o)
  local values = {
    item = ns.craftLink(o) or "?",
    qty = o.qty > 1 and (" x" .. o.qty) or "",
    mats = ns.matsText(o.mats, o),
    tip = o.tip > 0 and ns.T("GOLD", o.tip) or ns.T("NONE"),
  }
  local line = template:gsub("{(%a+)}", function(name)
    local f = FIELDS[name:lower()]
    return f and values[f] or nil
  end)
  return (line:gsub("  +", " "))
end

function Chat.line(o)
  local custom = Chat.cleanTemplate(ns.db.settings.lineTemplate)
  local line = custom and (Chat.fill(custom, o) .. " " .. Chat.tag(o))
  if not line or #line > MAX_LINE then
    line = Chat.fill(ns.T("LINE_TPL"), o) .. " " .. Chat.tag(o)
  end
  return line
end

-- ---------------------------------------------------------------------------
-- Offers

-- o.wait: seconds before it can be made again, when posted
function Chat.offerTag(o)
  local wait = math.min(MAX_WAIT_MIN, math.ceil((o.wait or 0) / 60))
  if o.mats == 2 and o.provided then
    return ("<FCO+%s:%d:%d:%d:%d>"):format(o.id, o.price, o.mats, wait, o.provided)
  end
  return ("<FCO+%s:%d:%d:%d>"):format(o.id, o.price, o.mats, wait)
end

function Chat.offerLine(o)
  local values = {
    item = ns.craftLink(o) or "?",
    price = o.price > 0 and ns.T("GOLD", o.price) or ns.T("OFFER_FREE"),
    mats = ns.Offers.matsText(o.mats, o),
    when = (o.wait or 0) > 0 and ns.T("OFFER_WHEN", ns.Offers.waitText(o.wait)) or "",
  }
  local names = { objet = "item", item = "item", prix = "price", price = "price",
    compos = "mats", mats = "mats", dispo = "when", when = "when" }
  local line = ns.T("OFFER_TPL"):gsub("{(%a+)}", function(name)
    local f = names[name:lower()]
    return f and values[f] or nil
  end)
  return (line:gsub("  +", " ")) .. " " .. Chat.offerTag(o)
end

-- The offer a chat line carries, or nil.
function Chat.parseOffer(text)
  text = ns.str(text)
  if not text or not text:find("<FCO+", 1, true) then return nil end
  local id, price, m, wait, mask = text:match(OFFER_PATTERN)
  if not id then return nil end
  local itemID = tonumber(text:match("|Hitem:(%d+)"))
  local spellID = not itemID and tonumber(text:match("|Henchant:(%d+)") or text:match("|Hspell:(%d+)")) or nil
  if not (itemID or spellID) then return nil end
  price, m, wait = tonumber(price), tonumber(m), tonumber(wait)
  if #id > 8 or price > ns.MAX_TIP or m > 2 or wait > MAX_WAIT_MIN then return nil end
  return { id = id, itemID = itemID, spellID = spellID, link = ns.linkInText(text), price = price, mats = m,
    wait = wait * 60, provided = tonumber(mask) }
end

-- The order a chat line carries, or nil.
function Chat.parse(text)
  text = ns.str(text)
  if not text or not text:find("<FCO:", 1, true) then return nil end
  local id, q, m, t, mask = text:match(TAG_PATTERN)
  if not id then return nil end
  local itemID = tonumber(text:match("|Hitem:(%d+)"))
  local spellID = not itemID and tonumber(text:match("|Henchant:(%d+)") or text:match("|Hspell:(%d+)")) or nil
  if not (itemID or spellID) then return nil end
  q, m, t = tonumber(q), tonumber(m), tonumber(t)
  if #id > 8 or q < 1 or q > ns.MAX_QTY or m > 2 or t > ns.MAX_TIP then return nil end
  return { id = id, itemID = itemID, spellID = spellID, link = ns.linkInText(text), qty = q, mats = m, tip = t,
    provided = tonumber(mask) }
end

-- ---------------------------------------------------------------------------
-- Where the line goes

-- The Trade channel's number and name, or nil (it only exists in cities).
function Chat.tradeChannel()
  local info = C_ChatInfo and C_ChatInfo.GetChannelInfoFromIdentifier
  for i = 1, 20 do
    local id, name = GetChannelName(i)
    name = ns.str(name)
    if not ns.isSecret(id) and type(id) == "number" and id > 0 and name then
      if type(info) == "function" then
        local ok, c = pcall(info, name)
        if ok and type(c) == "table" and not ns.isSecret(c.zoneChannelID) and c.zoneChannelID == TRADE_ZONE_CHANNEL then
          return id, name
        end
      end
      local low = name:lower()
      for _, t in ipairs(TRADE_NAMES) do
        if low:find(t, 1, true) then return id, name end
      end
    end
  end
end

-- Label of the chosen place, for the form and the options.
function Chat.targetLabel()
  if ns.db.settings.publishTo == "addon" then return ns.T("TARGET_ADDON", ns.Channel.name()) end
  return ns.T("TARGET_TRADE")
end

-- "trade" or "addon"; from a click, so the addon channel may be joined here.
function Chat.setTarget(where)
  ns.db.settings.publishTo = where == "addon" and "addon" or "trade"
  if where == "addon" then
    ns.Channel.join()
    C_Timer.After(1, ns.refresh) -- the channel number shows once the server let us in
  end
  ns.refresh()
end

local function openBox(id, label, o)
  local offer = o.kind == "offer"
  local text = "/" .. id .. " " .. (offer and Chat.offerLine(o) or Chat.line(o))
  local open = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
  if type(open) ~= "function" then
    ns.say(ns.T("COPY_LINE", text))
    return
  end
  -- a frame later: when called from a slash command the box empties itself right after
  C_Timer.After(0, function() pcall(open, text, DEFAULT_CHAT_FRAME) end)
  ns.say(ns.T(offer and "IN_BOX_OFFER" or "IN_BOX", label))
end

-- Puts the order's (or offer's) line in the chat box. It goes "open" when its echo comes back.
function Chat.publish(o)
  if ns.db.settings.publishTo == "addon" then
    local name = ns.Channel.name()
    ns.Channel.join()
    ns.Channel.whenJoined(function(id)
      if id then openBox(id, id .. ". " .. name, o) else ns.say(ns.T("NO_ADDON_CHANNEL", name)) end
    end, 5)
    return true
  end
  local id, name = Chat.tradeChannel()
  if not id then
    ns.say(ns.T("NO_TRADE"))
    return false
  end
  openBox(id, id .. ". " .. name, o)
  return true
end

-- ---------------------------------------------------------------------------
-- Reading the lines

-- arguments of the chat events: text, sender, ... and the sender's GUID 12th
local function onLine(text, sender, guid)
  local offer = Chat.parseOffer(text)
  if offer then
    sender = ns.normName(sender)
    if not sender then return end
    ns.debug("offre", sender, offer.id)
    if ns.isMe(sender, guid) then ns.Offers.onOwnEcho(offer) else ns.Offers.onSeen(sender, offer, "chat") end
    return
  end
  local o = Chat.parse(text)
  if not o then return end
  sender = ns.normName(sender)
  if not sender then return end
  ns.debug("ligne", sender, o.id, ns.str(guid) or "?")
  if ns.isMe(sender, guid) then
    ns.Orders.onOwnEcho(o)
  else
    ns.Orders.onSeen(sender, o, "chat")
  end
end

ns.on("CHAT_MSG_CHANNEL", function(text, sender, ...) onLine(text, sender, (select(10, ...))) end)
ns.on("CHAT_MSG_GUILD", function(text, sender, ...) onLine(text, sender, (select(10, ...))) end)

-- Option: other players' order lines stay out of the chat windows (they are in the list).
do
  local function filter(_, _, text, sender)
    if not (ns.db and ns.db.settings.hideChatLines) then return false end
    local s = ns.str(text)
    if not s or not (s:find("<FCO:", 1, true) or s:find("<FCO+", 1, true)) then return false end
    return ns.normName(sender) ~= ns.me()
  end
  local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
  if type(add) == "function" then
    pcall(add, "CHAT_MSG_CHANNEL", filter)
    pcall(add, "CHAT_MSG_GUILD", filter)
  end
end
