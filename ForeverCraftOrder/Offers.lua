-- ForeverCraftOrder - Offers: a crafter offers to make one recipe, for a price.
--
-- An offer is posted like an order: sent to the addon users online (V, from its owner, see
-- Network.lua), and announced in Trade by a chat line the player sends with Enter (Chat.lua,
-- an option), with its own tag <FCO+...>. Only a recipe this character knows can be offered, and the
-- time before it can be made again (transmutes...) goes with it, so buyers see when.
-- Other players' offers are kept like orders and relayed by the sync (answer to "S:3"):
--   V:<owner>:<offer>,<offer>:<owner>:...
--   offer = <id>.<what>.<price>.<mats>.<age>.<wait>[.<provided>], numbers in base 36
-- A buyer checks the recipe against the crafter's recipe list (Crafters.lua) when it has
-- one: an offer the list does not back is hidden, and the crafter is asked for a fresh
-- list once (L), in case the recipe was learned since.
-- The same offer may be posted again only every 10 minutes: no spam in Trade.
--
-- Reserving (addon whispers, buyer B, crafter C):
--   B -> C  RV:<offer id>:<order id>   B made an order of its own, "reserving", taker C
--   C -> B  RK:<order id>              yes: C has the job (Mes travaux), B's order is "taken"
--   C -> B  RN:<order id>:<reason>     no (already reserved, removed...)
-- From there it is an ordinary taken order: done (F), cancelled (X), given up (R), checked
-- (Q). The offer is reserved by one buyer at a time, and free again when that job ends.
-- Buyers looking at the offers ask whether they still stand: QV:<id> -> PV:<id> or NV:<id>:<reason>.
local ADDON, ns = ...

local Offers = {}
ns.Offers = Offers

ns.MAX_OFFERS = 5
local REPOST_GAP = 600       -- seconds between two posts of the same offer
local RECHECK_GAP = 600      -- seconds between two fresh-list requests to the same crafter
local SHARE_MAX = 100        -- offers sent back to one sync request
local RESERVE_WAIT = 15      -- seconds before an unanswered reservation is given up
local VERIFY_EVERY, VERIFY_AGAIN, VERIFY_MAX = 60, 120, 10

local askedList = {}         -- [crafter] = GetTime() of our last list request
local pendingReserve = {}    -- [order id] = token of the running timer
local lastVerify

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

-- Our open offers (not expired, not reserved).
function Offers.openOwn()
  local list = {}
  for _, o in pairs(own()) do
    if o.status == "open" and not Offers.isExpired(o) and not Offers.reservedBy(o) then list[#list + 1] = o end
  end
  return list
end

-- Posts the offer: open, sent to the users online, its line in the chat box for Trade
-- (option); false if it is too soon.
function Offers.publish(o)
  local wait = Offers.repostIn(o)
  if wait > 0 then
    ns.say(ns.T("OFFER_TOO_SOON", Offers.waitText(wait)))
    return false
  end
  o.wait = ns.Recipes.cooldownLeft(o.itemID, o.spellID)
  o.status, o.postedAt, o.owner = "open", ns.now(), ns.me()
  local n = ns.Network.push(ns.Orders.batches({ o }, ns.now(), "V", Offers.pack))
  ns.say(ns.T(n > 0 and "OFFER_PUBLISHED_NET" or "OFFER_PUBLISHED_NOBODY", o.link or "?", n))
  ns.Chat.publish(o)
  ns.refresh()
  return true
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

-- The buyer who reserved this offer of ours, while that job is still on (else nil).
function Offers.reservedBy(o)
  if not o.reservedBy then return nil end
  local job = ns.Orders.seen()[ns.Orders.key(o.reservedBy, o.reservedOrder or "")]
  if job and job.state == "accepted" then return o.reservedBy end
  o.reservedBy, o.reservedOrder, o.reservedAt = nil, nil, nil
  return nil
end

-- A job of ours ended: the offer it came from can be reserved again.
function Offers.jobClosed(owner, id)
  for _, o in pairs(own()) do
    if o.reservedBy == owner and o.reservedOrder == id then
      o.reservedBy, o.reservedOrder, o.reservedAt = nil, nil, nil
    end
  end
end

function Offers.remove(id)
  local o = own()[id]
  own()[id] = nil
  -- the users online may have it in their list
  if o and o.status == "open" then ns.Network.push({ "NV:" .. id .. ":unknown" }) end
  ns.refresh()
end

-- Our own line came back from the server: it went out in Trade.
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
-- or readyAt }; via "chat" (seen live), "push" (sent by its owner) or "sync" (relayed).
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
  if via == "chat" or via == "push" then
    ns.Orders.addPeer(owner)
    if ns.Artisans then ns.Artisans.heard(owner) end -- online, it just posted
    -- posted again: it stands again, whatever we heard before (unless we hold it now)
    if s.state and s.state ~= "pending" and not Offers.holding(owner, p.id) then s.state = nil end
    recheck(s)
  end
  if not quiet then ns.refresh() end
end

-- Whether we hold a reservation of this offer (an order of ours from it, waiting or taken).
function Offers.holding(owner, id)
  for _, o in pairs(ns.Orders.own()) do
    if o.offer == id and o.taker == owner then return true end
  end
  return false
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
    if (s.state == nil or s.state == "pending") and not Offers.isExpired(s) and Offers.verified(s) ~= false
       and (not filter or filter(s)) then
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
  local list = Offers.openOwn()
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
    Offers.onSeen(owner, p, owner == sender and "push" or "sync", postedAt, true)
    any = true
  end)
  if any then ns.refresh() end
end)

-- ---------------------------------------------------------------------------
-- Reserving an offer

local function reasonText(r)
  local known = { taken = true, unknown = true, draft = true }
  return ns.T(known[r] and ("RV_" .. r) or "RV_other")
end

-- Buyer: asks the crafter for this offer (k: key of the offer seen).
function Offers.reserve(k)
  local s = seen()[k]
  if not s or s.state then return end
  if ns.Orders.activeOwnCount() >= ns.MAX_OWN then
    ns.say(ns.T("F_FAILED", ns.T("ERR_MAX", ns.MAX_OWN)))
    return
  end
  local o = { id = ns.Orders.newId(), owner = ns.me(), itemID = s.itemID, spellID = s.spellID, link = s.link,
    qty = 1, mats = s.mats, tip = s.price or 0, provided = s.provided, status = "reserving", taker = s.owner,
    createdAt = ns.now(), offer = s.id }
  ns.Orders.own()[o.id] = o
  s.state = "pending"
  local token = {}
  pendingReserve[o.id] = token
  ns.Comm.send(s.owner, "RV:" .. s.id .. ":" .. o.id)
  C_Timer.After(RESERVE_WAIT, function()
    if pendingReserve[o.id] ~= token then return end
    pendingReserve[o.id] = nil
    if o.status == "reserving" then
      ns.Orders.own()[o.id] = nil
      if s.state == "pending" then s.state = nil end
      ns.say(ns.T("NO_ANSWER", ns.shortName(s.owner)))
      ns.refresh()
    end
  end)
  ns.refresh()
end

-- Crafter: a buyer reserves one of our offers.
ns.Comm.register("RV", function(sender, f)
  local offerId, orderId = f[2] or "", f[3] or ""
  if not (orderId:match("^%w+$") and #orderId <= 8) then return end
  local function no(why) ns.Comm.send(sender, "RN:" .. orderId .. ":" .. why) end
  local o = own()[offerId]
  if not o then return no("unknown") end
  local by = Offers.reservedBy(o)
  if by == sender and o.reservedOrder == orderId then return ns.Comm.send(sender, "RK:" .. orderId) end
  if by then return no("taken") end
  if o.status ~= "open" then return no(o.status) end
  local now = ns.now()
  o.reservedBy, o.reservedOrder, o.reservedAt = sender, orderId, now
  ns.Orders.seen()[ns.Orders.key(sender, orderId)] = {
    owner = sender, id = orderId, itemID = o.itemID, spellID = o.spellID, link = o.link, qty = 1,
    mats = o.mats, tip = o.price, provided = o.provided, postedAt = now, via = "offer", offer = o.id,
    state = "accepted", acceptedBy = ns.me(), acceptedAt = now, checkedAt = now,
  }
  ns.Comm.send(sender, "RK:" .. orderId)
  ns.notify(ns.T("RESERVED_BY", ns.shortName(sender), o.link or "?"), true)
  ns.refresh()
end)

-- Buyer: the crafter says yes. An answer to a reservation we cancelled meanwhile ends it.
ns.Comm.register("RK", function(sender, f)
  local id = f[2] or ""
  local o = ns.Orders.own()[id]
  if not (o and o.offer and o.taker == sender) then
    ns.Comm.send(sender, "X:" .. id)
    return
  end
  pendingReserve[id] = nil
  if o.status ~= "reserving" then return end
  o.status, o.takenAt = "taken", ns.now()
  local s = seen()[key(sender, o.offer)]
  if s then s.state = "mine" end
  ns.notify(ns.T("RESERVE_OK", ns.shortName(sender), o.link or "?"), true)
  ns.refresh()
end)

-- Buyer: the crafter says no.
ns.Comm.register("RN", function(sender, f)
  local id = f[2] or ""
  local o = ns.Orders.own()[id]
  if not (o and o.offer and o.taker == sender and o.status == "reserving") then return end
  pendingReserve[id] = nil
  ns.Orders.own()[id] = nil
  local s = seen()[key(sender, o.offer)]
  if s then s.state = "refused" end
  ns.say(ns.T("OFFER_UNAVAILABLE", ns.shortName(sender), reasonText(f[3])))
  ns.refresh()
end)

-- Does it still stand? (asked by buyers who see it)
ns.Comm.register("QV", function(sender, f)
  local id = f[2] or ""
  local o = own()[id]
  local why
  if not o then why = "unknown"
  elseif Offers.reservedBy(o) then why = "taken"
  elseif o.status ~= "open" then why = o.status end
  ns.Comm.send(sender, why and ("NV:" .. id .. ":" .. why) or ("PV:" .. id))
end)

ns.Comm.register("PV", function(sender, f)
  local s = seen()[key(sender, f[2] or "")]
  if s then s.checkedAt = ns.now() end
end)

ns.Comm.register("NV", function(sender, f)
  local s = seen()[key(sender, f[2] or "")]
  if s and s.state == nil then
    s.state = "refused"
    ns.refresh()
  end
end)

-- While the offers are on screen: ask the crafters whether theirs still stand.
function Offers.verifyBoard()
  if lastVerify and GetTime() - lastVerify < VERIFY_EVERY then return end
  lastVerify = GetTime()
  local now, n = ns.now(), 0
  for _, s in ipairs(Offers.board()) do
    if n >= VERIFY_MAX then break end
    if s.state == nil and not (s.checkedAt and now - s.checkedAt < VERIFY_AGAIN) then
      n = n + 1
      s.checkedAt = now
      ns.Comm.send(s.owner, "QV:" .. s.id)
    end
  end
end

-- A crafter we whispered is offline: their offers leave the list, a reservation waiting
-- for them is given up.
ns.Comm.onOffline(function(name)
  for _, s in pairs(seen()) do
    if s.owner == name and (s.state == nil or s.state == "pending") then s.state = "offline" end
  end
  for id, o in pairs(ns.Orders.own()) do
    if o.offer and o.status == "reserving" and o.taker == name then
      pendingReserve[id] = nil
      ns.Orders.own()[id] = nil
      ns.say(ns.T("OFFLINE_OFFER", ns.shortName(name)))
    end
  end
  ns.refresh()
end)

ns.onReady(function()
  -- a /reload ended the waits
  for id, o in pairs(ns.Orders.own()) do
    if o.status == "reserving" then ns.Orders.own()[id] = nil end
  end
  for _, s in pairs(seen()) do
    if s.state == "pending" then s.state = nil end
  end
  for _, o in pairs(own()) do
    -- up to 0.13 an offer waited for its line in the chat
    if o.status == "draft" then o.status, o.postedAt = "open", o.createdAt end
  end
  Offers.cleanup()
  C_Timer.NewTicker(60, Offers.cleanup)
end)
