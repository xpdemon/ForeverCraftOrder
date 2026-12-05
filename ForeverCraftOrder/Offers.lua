-- ForeverCraftOrder - Offers: a crafter offers to make one recipe, for a price.
--
-- An offer is posted like an order: a chat line the player sends with Enter (Chat.lua),
-- with its own tag <FCO+...>. Only a recipe this character knows can be offered, and the
-- time before it can be made again (transmutes...) goes with it, so buyers see when.
-- Other players' offers are kept like orders and relayed by the sync (answer to "S:3"):
--   V:<owner>:<offer>,<offer>:<owner>:...
--   offer = <id>.<what>.<price>.<mats>.<age>.<wait>[.<provided>], numbers in base 36
-- A buyer checks the recipe against the crafter's recipe list (Crafters.lua) when it has
-- one: an offer the list does not back is hidden, and the crafter is asked for a fresh
-- list once (L), in case the recipe was learned since.
-- The same offer may be posted again only every 10 minutes: no spam in Trade.
local ADDON, ns = ...

local Offers = {}
ns.Offers = Offers

ns.MAX_OFFERS = 5
local REPOST_GAP = 600       -- seconds between two posts of the same offer
local RECHECK_GAP = 600      -- seconds between two fresh-list requests to the same crafter
local SHARE_MAX = 100        -- offers sent back to one sync request

local askedList = {}         -- [crafter] = GetTime() of our last list request

local function own()
  ns.char.offers = ns.char.offers or {}
  return ns.char.offers
end

local function seen()
  ns.db.offers = ns.db.offers or {}
  return ns.db.offers
end

local function key(owner, id) return owner .. "#" .. id end
Offers.key = key

function Offers.isExpired(o)
  return o.postedAt ~= nil and ns.now() - o.postedAt > ns.Orders.expireSeconds()
end

-- ---------------------------------------------------------------------------
-- Texts

-- Who brings the reagents, said to a buyer: included, to bring, or some of them.
function Offers.matsText(m, o)
  if m == 2 and o and o.provided then
    local list = ns.reagents(o.itemID, o.spellID)
    if list then
      local n = 0
      for i = 1, #list do if ns.givesReagent(o, i) then n = n + 1 end end
      return ns.T("OFFER_MATS_PART", n, #list)
    end
  end
  return ns.T("OFFER_MATS_" .. tostring(m))
end

-- "12 min", "14 h", "3 j"
function Offers.waitText(s)
  s = math.max(0, s or 0)
  if s < 3600 then return ns.T("WAIT_MIN", math.max(1, math.ceil(s / 60))) end
  if s < 2 * 86400 then return ns.T("WAIT_H", math.ceil(s / 3600)) end
  return ns.T("WAIT_D", math.floor(s / 86400 + 0.5))
end

function Offers.priceText(p)
  return (p or 0) > 0 and ns.goldText(p) or ns.T("OFFER_FREE")
end

-- Seconds before the crafter can make it: ours from our cooldowns, others' from the offer.
function Offers.waitLeft(o)
  if o.owner == ns.me() then return ns.Recipes.cooldownLeft(o.itemID, o.spellID) end
  return math.max(0, (o.readyAt or 0) - ns.now())
end

-- ---------------------------------------------------------------------------
-- Own offers

function Offers.ownList()
  local list = {}
  for _, o in pairs(own()) do list[#list + 1] = o end
  table.sort(list, function(a, b) return (a.createdAt or 0) > (b.createdAt or 0) end)
  return list
end

function Offers.count()
  local n = 0
  for _ in pairs(own()) do n = n + 1 end
  return n
end

-- Seconds before this offer may be posted again (0: now).
function Offers.repostIn(o)
  if o.status ~= "open" or not o.postedAt then return 0 end
  return math.max(0, REPOST_GAP - (ns.now() - o.postedAt))
end

-- Puts the offer's line in the chat box; false if it is too soon.
function Offers.publish(o)
  local wait = Offers.repostIn(o)
  if wait > 0 then
    ns.say(ns.T("OFFER_TOO_SOON", Offers.waitText(wait)))
    return false
  end
  o.wait = ns.Recipes.cooldownLeft(o.itemID, o.spellID)
  return ns.Chat.publish(o)
end

-- Returns the offer, or nil and the reason. An enchant: itemID nil, spellID given.
-- provided: with mats 2, which reagents the buyer brings (mask, see ns.reagents).
-- The same recipe offered again changes the offer already there.
function Offers.create(itemID, link, price, mats, spellID, provided)
  price, mats = math.floor(tonumber(price) or 0), tonumber(mats) or 0
  if spellID then itemID = nil end
  if not (itemID or spellID) or not link then return nil, ns.T("ERR_ITEM") end
  local can = ns.Recipes.canCraft(itemID, spellID)
  if can == nil then return nil, ns.T("ERR_NOPROF") end
  if not can then return nil, ns.T("ERR_UNKNOWN_RECIPE") end
  if mats < 0 or mats > 2 then return nil, ns.T("ERR_MATS") end
  if price < 0 or price > ns.MAX_TIP then return nil, ns.T("ERR_PRICE") end
  local list = ns.reagents(itemID, spellID)
  if mats == 2 and list and provided then
    if provided <= 0 then mats = 0 elseif provided >= 2 ^ #list - 1 then mats = 1 end
  end
  local o
  for _, x in pairs(own()) do
    if x.itemID == itemID and x.spellID == spellID then o = x end
  end
  if o then
    local wait = Offers.repostIn(o)
    if wait > 0 then return nil, ns.T("ERR_OFFER_SOON", Offers.waitText(wait)) end
  else
    if Offers.count() >= ns.MAX_OFFERS then return nil, ns.T("ERR_MAX_OFFERS", ns.MAX_OFFERS) end
    o = { kind = "offer", id = ns.Orders.newId(), itemID = itemID, spellID = spellID, status = "draft",
          createdAt = ns.now() }
    own()[o.id] = o
  end
  o.owner, o.link, o.price, o.mats = ns.me(), link, price, mats
  o.provided = ns.checkProvided(mats, provided, itemID, spellID)
  Offers.publish(o)
  ns.refresh()
  return o
end

function Offers.republish(id)
  local o = own()[id]
  if o then Offers.publish(o) end
end

function Offers.remove(id)
  own()[id] = nil
  ns.refresh()
end

-- Our own line came back from the server: it went out.
function Offers.onOwnEcho(p)
  local o = own()[p.id]
  if not o then return end
  local first = o.status == "draft"
  o.status, o.postedAt, o.owner = "open", ns.now(), ns.me()
  if first then ns.say(ns.T("OFFER_PUBLISHED", o.link or "?")) end
  ns.refresh()
end

-- ---------------------------------------------------------------------------
-- Other players' offers

-- The crafter's recipe list says no: ask for a fresh one (learned since?), now and then.
local function recheck(s)
  if not (ns.Crafters and ns.Crafters.knows(s.owner, s.itemID, s.spellID) == false) then return end
  local t = askedList[s.owner]
  if t and GetTime() - t < RECHECK_GAP then return end
  askedList[s.owner] = GetTime()
  ns.Comm.send(s.owner, "L")
end

-- p: { id, itemID or spellID, link, price, mats, provided, wait (seconds, from postedAt)
-- or readyAt }; via "chat" (seen live) or "sync" (relayed).
function Offers.onSeen(owner, p, via, postedAt, quiet)
  local k = key(owner, p.id)
  local s = seen()[k]
  postedAt = postedAt or ns.now()
  if s and via == "sync" and (s.postedAt or 0) >= postedAt then return end
  if not s then
    s = { owner = owner, id = p.id }
    seen()[k] = s
  end
  s.itemID, s.spellID, s.price, s.mats = p.itemID, p.spellID, p.price, p.mats
  s.provided = ns.checkProvided(p.mats, p.provided, p.itemID, p.spellID)
  s.link = p.link or s.link
  s.postedAt, s.via = postedAt, via
  s.readyAt = p.readyAt or (postedAt + (p.wait or 0))
  if via == "chat" then
    ns.Orders.addPeer(owner)
    recheck(s)
  end
  if not quiet then ns.refresh() end
end

-- Whether the crafter is known to have the recipe: true, false, or nil (no list from them).
function Offers.verified(s)
  return ns.Crafters and ns.Crafters.knows(s.owner, s.itemID, s.spellID)
end

-- Other players' offers, newest first; not the ones their recipe list does not back.
-- filter(offer) may drop some.
function Offers.board(filter)
  local list = {}
  for _, s in pairs(seen()) do
    if not Offers.isExpired(s) and Offers.verified(s) ~= false and (not filter or filter(s)) then
      list[#list + 1] = s
    end
  end
  table.sort(list, function(a, b) return (a.postedAt or 0) > (b.postedAt or 0) end)
  return list
end

function Offers.cleanup()
  for k, s in pairs(seen()) do
    if Offers.isExpired(s) or s.owner == ns.me() then seen()[k] = nil end
  end
end

-- ---------------------------------------------------------------------------
-- Sync

local b36 = function(n) return ns.Orders.b36(n) end

function Offers.pack(o, now)
  local what = o.spellID and ("-" .. b36(o.spellID)) or b36(o.itemID)
  local s = ("%s.%s.%s.%d.%s.%s"):format(o.id, what, b36(o.price or 0), o.mats or 0,
    b36(math.max(0, now - (o.postedAt or now))), b36(Offers.waitLeft(o)))
  if (o.provided or 0) > 0 then s = s .. "." .. b36(o.provided) end
  return s
end

-- Returns p (as onSeen takes it, without link) and postedAt, or nil.
function Offers.unpack(s, now)
  local id, what, price, mats, age, wait, prov = s:match("^(%w+)%.(%-?%w+)%.(%w+)%.(%d)%.(%w+)%.(%w+)%.?(%w*)$")
  if not id or #id > 8 then return nil end
  local spellID = what:sub(1, 1) == "-" and tonumber(what:sub(2), 36) or nil
  local itemID = not spellID and tonumber(what, 36) or nil
  price, mats, age, wait = tonumber(price, 36), tonumber(mats), tonumber(age, 36), tonumber(wait, 36)
  if not ((itemID or spellID) and price and mats and age and wait) then return nil end
  return { id = id, itemID = itemID, spellID = spellID, price = price, mats = mats, readyAt = now + wait,
           provided = prov ~= "" and tonumber(prov, 36) or nil }, now - age
end

function Offers.sendTo(target)
  local list = {}
  for _, o in pairs(own()) do
    if o.status == "open" and not Offers.isExpired(o) then list[#list + 1] = o end
  end
  for _, s in ipairs(Offers.board()) do
    if s.owner ~= target and #list < SHARE_MAX then list[#list + 1] = s end
  end
  for _, msg in ipairs(ns.Orders.batches(list, ns.now(), "V", Offers.pack)) do
    ns.Comm.send(target, msg, nil, true)
  end
end

ns.Comm.register("V", function(sender, f)
  local now, any = ns.now(), false
  ns.Orders.eachBatched(f, function(owner, part)
    local p, postedAt = Offers.unpack(part, now)
    if not (p and ns.Orders.validName(owner) and owner ~= ns.me()) then return end
    if (p.itemID or p.spellID) < 1 or p.price > ns.MAX_TIP or p.mats > 2 or p.readyAt - now > 30 * 86400 then return end
    postedAt = math.min(postedAt, now)
    if now - postedAt > ns.Orders.expireSeconds() then return end
    p.link = p.spellID and ns.spellLink(p.spellID) or ns.itemLink(p.itemID)
    Offers.onSeen(owner, p, "sync", postedAt, true)
    any = true
  end)
  if any then ns.refresh() end
end)

ns.onReady(function()
  Offers.cleanup()
  C_Timer.NewTicker(60, Offers.cleanup)
end)
