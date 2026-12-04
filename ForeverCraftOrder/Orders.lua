-- ForeverCraftOrder - Orders: own orders, other players' orders, and the protocol.
--
-- The customer's client is the only authority on its orders: an accept goes to the owner
-- by addon whisper, the owner answers yes (K) or no (N), first come first served.
-- Other players' orders reach us by chat line (seen live) or by sync (relayed by a peer,
-- unverified until the owner confirms an accept).
--
--   A:id                 crafter -> owner   I take this order
--   K:id                 owner -> crafter   it is yours
--   N:id:reason          owner -> crafter   no (taken, unknown, ...)
--   R:id                 crafter -> owner   I give it back
--   X:id                 owner -> crafter   cancelled
--   F:id                 owner -> crafter   done, thanks
--   Q:id                 viewer -> owner    still open?
--   P:id                 owner -> viewer    yes (else N, or K for the order's own crafter)
--   S                    anyone -> peer     send me the orders you know (and your recipes, see Crafters)
--   O:id:owner:item:qty:mats:tip:postedAt   peer -> asker, one known order
--                        (item is an item ID, or "e" .. spell ID for an enchant)
--
-- Every message ends with ":v<version>" (added and removed by Comm).
--
-- The owner cannot tell everyone that an order was taken or cancelled (no broadcast on the
-- live realms), so a viewer asks (Q) while the board is on screen; an owner who went
-- offline shows up the same way (the server's "not found" answer).
local ADDON, ns = ...

local Orders = {}
ns.Orders = Orders

local ACCEPT_WAIT = 15        -- seconds before an unanswered accept is given up
local SYNC_PEERS = 5          -- peers asked at login
local SYNC_SHARE = 15         -- orders sent back to one sync request
local SYNC_REPLY_GAP = 120    -- seconds between two answers to the same peer
local SYNC_WINDOW = 30        -- seconds during which an offline peer is replaced by the next one
local GOSSIP_PEERS = 4        -- other addon users named in a sync answer
local PEER_KEEP = 7 * 86400
local ACCEPTED_KEEP = 2 * 86400
local VERIFY_EVERY = 60       -- seconds between two passes over the board
local VERIFY_AGAIN = 120      -- an order checked less than this ago is not asked again
local VERIFY_MAX = 10         -- questions per pass

local pendingAccept = {}      -- [key] = token of the running timer
local lastSyncReply = {}
local syncRun                 -- the running sync: { asked = { [name] = "waiting"|"offline" }, live, ends }
local lastCraftableNotice = 0
local lastVerify

local REASONS = { taken = true, unknown = true, draft = true, done = true, cancelled = true }
local function reasonText(r) return ns.T(REASONS[r] and ("R_" .. r) or "R_other") end

local function key(owner, id) return owner .. "#" .. id end
Orders.key = key

local function own() return ns.char.orders end
local function seen() return ns.db.seen end

function Orders.expireSeconds() return (ns.db.settings.expireMinutes or 60) * 60 end

function Orders.isExpired(o)
  return o.postedAt ~= nil and ns.now() - o.postedAt > Orders.expireSeconds()
end

function Orders.addPeer(name)
  if name and name ~= ns.me() then ns.db.peers[name] = ns.now() end
end

-- ---------------------------------------------------------------------------
-- Own orders

local ID_CHARS = "abcdefghijkmnpqrstuvwxyz23456789"
local function newId()
  for _ = 1, 50 do
    local s = ""
    for _ = 1, 4 do
      local n = math.random(1, #ID_CHARS)
      s = s .. ID_CHARS:sub(n, n)
    end
    if not own()[s] then return s end
  end
end

function Orders.ownList()
  local list = {}
  for _, o in pairs(own()) do list[#list + 1] = o end
  table.sort(list, function(a, b) return (a.createdAt or 0) > (b.createdAt or 0) end)
  return list
end

function Orders.activeOwnCount()
  local n = 0
  for _ in pairs(own()) do n = n + 1 end
  return n
end

-- Returns the new order, or nil and the reason. An enchant: itemID nil, spellID given.
-- provided: with mats 2, which reagents the buyer gives (mask, see ns.reagents).
function Orders.create(itemID, link, qty, mats, tip, spellID, provided)
  qty, mats, tip = tonumber(qty) or 1, tonumber(mats) or 0, math.floor(tonumber(tip) or 0)
  if spellID then itemID = nil end
  if not (itemID or spellID) or not link then return nil, ns.T("ERR_ITEM") end
  if qty < 1 or qty > ns.MAX_QTY then return nil, ns.T("ERR_QTY") end
  if mats < 0 or mats > 2 then return nil, ns.T("ERR_MATS") end
  if tip < 0 or tip > ns.MAX_TIP then return nil, ns.T("ERR_TIP") end
  if Orders.activeOwnCount() >= ns.MAX_OWN then return nil, ns.T("ERR_MAX", ns.MAX_OWN) end
  -- every reagent ticked is "all", none is "none"
  local list = ns.reagents(itemID, spellID)
  if mats == 2 and list and provided then
    if provided <= 0 then mats = 0 elseif provided >= 2 ^ #list - 1 then mats = 1 end
  end
  local o = {
    id = newId(), owner = ns.me(), itemID = itemID, spellID = spellID, link = link,
    qty = qty, mats = mats, tip = tip, status = "draft", createdAt = ns.now(),
    provided = ns.checkProvided(mats, provided, itemID, spellID),
  }
  own()[o.id] = o
  ns.Chat.publish(o)
  ns.refresh()
  return o
end

function Orders.republish(id)
  local o = own()[id]
  if o and (o.status == "draft" or o.status == "open") then ns.Chat.publish(o) end
end

-- Our own line came back from the server: it went out.
function Orders.onOwnEcho(p)
  local o = own()[p.id]
  if not o or (o.status ~= "draft" and o.status ~= "open") then return end
  local first = o.status == "draft"
  o.status, o.postedAt = "open", ns.now()
  o.owner = ns.me() -- the name others see in chat, the one they will whisper
  if first then ns.say(ns.T("PUBLISHED", o.link or "?")) end
  if first and ns.Test and ns.Test.active then ns.Test.takeLater(o.id) end
  ns.refresh()
end

function Orders.cancel(id)
  local o = own()[id]
  if not o then return end
  if o.status == "taken" and o.taker then ns.Comm.send(o.taker, "X:" .. id) end
  own()[id] = nil
  ns.refresh()
end

function Orders.complete(id)
  local o = own()[id]
  if not o then return end
  if o.taker then ns.Comm.send(o.taker, "F:" .. id) end
  own()[id] = nil
  ns.say(ns.T("DONE", o.link or "?"))
  ns.refresh()
end

-- ---------------------------------------------------------------------------
-- Other players' orders

-- p: { id, itemID or spellID, link, qty, mats, tip, provided }; via "chat" (seen live) or "sync" (relayed).
function Orders.onSeen(owner, p, via, postedAt)
  local k = key(owner, p.id)
  local s = seen()[k]
  postedAt = postedAt or ns.now()
  if s and via == "sync" and (s.postedAt or 0) >= postedAt then return end
  if not s then
    s = { owner = owner, id = p.id }
    seen()[k] = s
  end
  s.itemID, s.spellID, s.qty, s.mats, s.tip = p.itemID, p.spellID, p.qty, p.mats, p.tip
  s.provided = ns.checkProvided(p.mats, p.provided, p.itemID, p.spellID)
  s.link = p.link or s.link
  s.postedAt, s.via = postedAt, via
  if via == "chat" then
    Orders.addPeer(owner)
    -- the owner posted it again: it is open again, whatever we heard before
    if s.state == "refused" or s.state == "offline" then s.state = nil end
    if ns.Recipes.canCraft(p.itemID, p.spellID) and GetTime() - lastCraftableNotice > 30 then
      lastCraftableNotice = GetTime()
      ns.notify(ns.T("NEW_CRAFTABLE", s.link or "?", ns.shortName(owner)))
    end
  end
  ns.refresh()
end

-- Open orders of others, newest first. filter(order) may drop some.
function Orders.board(filter)
  local list = {}
  for _, s in pairs(seen()) do
    if (s.state == nil or s.state == "pending") and not Orders.isExpired(s)
       and (not filter or filter(s)) then
      list[#list + 1] = s
    end
  end
  table.sort(list, function(a, b) return (a.postedAt or 0) > (b.postedAt or 0) end)
  return list
end

-- Orders this character accepted and the owner confirmed.
function Orders.jobs()
  local list = {}
  for _, s in pairs(seen()) do
    if s.state == "accepted" and s.acceptedBy == ns.me() then list[#list + 1] = s end
  end
  table.sort(list, function(a, b) return (a.acceptedAt or 0) > (b.acceptedAt or 0) end)
  return list
end

function Orders.accept(k)
  local s = seen()[k]
  if not s or s.state then return end
  s.state = "pending"
  local token = {}
  pendingAccept[k] = token
  ns.Comm.send(s.owner, "A:" .. s.id)
  C_Timer.After(ACCEPT_WAIT, function()
    if pendingAccept[k] ~= token then return end
    pendingAccept[k] = nil
    if s.state == "pending" then
      s.state = nil
      ns.say(ns.T("NO_ANSWER", ns.shortName(s.owner)))
      ns.refresh()
    end
  end)
  ns.refresh()
end

function Orders.release(k)
  local s = seen()[k]
  if not s then return end
  if s.state == "accepted" then ns.Comm.send(s.owner, "R:" .. s.id) end
  seen()[k] = nil
  ns.refresh()
end

-- ---------------------------------------------------------------------------
-- Owner side of the protocol

ns.Comm.register("A", function(sender, f)
  local id = f[2] or ""
  local o = own()[id]
  if not o then ns.Comm.send(sender, "N:" .. id .. ":unknown"); return end
  if o.status == "taken" and o.taker == sender then ns.Comm.send(sender, "K:" .. id); return end
  if o.status ~= "open" then ns.Comm.send(sender, "N:" .. id .. ":" .. o.status); return end
  o.status, o.taker, o.takenAt = "taken", sender, ns.now()
  ns.Comm.send(sender, "K:" .. id)
  ns.notify(ns.T("ACCEPTED_BY", ns.shortName(sender), o.link or "?"), true)
  ns.refresh()
end)

ns.Comm.register("R", function(sender, f)
  local o = own()[f[2] or ""]
  if not o or o.status ~= "taken" or o.taker ~= sender then return end
  o.status, o.taker, o.takenAt = "open", nil, nil
  ns.notify(ns.T("RELEASED", ns.shortName(sender), o.link or "?"))
  ns.refresh()
end)

-- ---------------------------------------------------------------------------
-- Crafter side: the answers only count from the order's owner (the key holds the sender).

ns.Comm.register("K", function(sender, f)
  local k = key(sender, f[2] or "")
  local s = seen()[k]
  if not s then return end
  pendingAccept[k] = nil
  s.checkedAt = ns.now()
  if s.state == "accepted" then return end -- answer to a status check: still ours
  s.state, s.acceptedBy, s.acceptedAt = "accepted", ns.me(), ns.now()
  ns.notify(ns.T("CONFIRMED", ns.shortName(sender), s.link or "?"), true)
  ns.refresh()
end)

ns.Comm.register("N", function(sender, f)
  local k = key(sender, f[2] or "")
  local s = seen()[k]
  if not s then return end
  pendingAccept[k] = nil
  local why = reasonText(f[3])
  if s.state == "accepted" then
    -- a job of ours the owner no longer gives us (cancelled while we were away)
    seen()[k] = nil
    ns.notify(ns.T("NOT_YOURS", s.link or "?", ns.shortName(sender), why))
  else
    if s.state == "pending" then
      ns.say(ns.T("UNAVAILABLE", ns.shortName(sender), why))
    end
    s.state = "refused"  -- a status check answered no: silently off the board
  end
  ns.refresh()
end)

ns.Comm.register("P", function(sender, f)
  local s = seen()[key(sender, f[2] or "")]
  if s then s.checkedAt = ns.now() end
end)

ns.Comm.register("Q", function(sender, f)
  local id = f[2] or ""
  local o = own()[id]
  if o and o.status == "open" then ns.Comm.send(sender, "P:" .. id)
  elseif o and o.status == "taken" and o.taker == sender then ns.Comm.send(sender, "K:" .. id)
  else ns.Comm.send(sender, "N:" .. id .. ":" .. (o and o.status or "unknown")) end
end)

-- While the board is on screen: ask the owners whether their orders still stand, and the
-- owners of our jobs whether they are still ours. At most VERIFY_MAX questions a minute.
function Orders.verifyBoard()
  if lastVerify and GetTime() - lastVerify < VERIFY_EVERY then return end
  lastVerify = GetTime()
  local now, n = ns.now(), 0
  local function ask(s)
    if n >= VERIFY_MAX or (s.checkedAt and now - s.checkedAt < VERIFY_AGAIN) then return end
    n = n + 1
    s.checkedAt = now
    ns.Comm.send(s.owner, "Q:" .. s.id)
  end
  for _, s in ipairs(Orders.jobs()) do ask(s) end
  for _, s in ipairs(Orders.board()) do
    if s.state == nil then ask(s) end
  end
end

local function closedByOwner(sender, f, textKey)
  local k = key(sender, f[2] or "")
  local s = seen()[k]
  if not s then return end
  seen()[k] = nil
  if s.state == "accepted" then ns.notify(ns.T(textKey, ns.shortName(sender), s.link or "?")) end
  ns.refresh()
end

ns.Comm.register("X", function(sender, f) closedByOwner(sender, f, "CANCELLED_BY") end)
ns.Comm.register("F", function(sender, f) closedByOwner(sender, f, "COMPLETED_BY") end)

-- An owner we whispered is offline: their open orders leave the board until they post again.
ns.Comm.onOffline(function(name)
  for k, s in pairs(seen()) do
    if s.owner == name then
      if s.state == "pending" then
        pendingAccept[k] = nil
        ns.say(ns.T("OFFLINE", ns.shortName(name)))
      end
      if s.state == nil or s.state == "pending" then s.state = "offline" end
    end
  end
  ns.refresh()
end)

-- ---------------------------------------------------------------------------
-- Sync: a player who logs in asks a few peers for the orders they know.
-- A peer found offline is replaced by the next one, and every answer also names a few
-- other addon users (P), so a newcomer who knows a single peer soon knows several.

function Orders.shareable(asker)
  local list = {}
  for _, o in pairs(own()) do
    if o.status == "open" and not Orders.isExpired(o) then list[#list + 1] = o end
  end
  for _, s in ipairs(Orders.board()) do
    if s.owner ~= asker and s.state == nil then list[#list + 1] = s end
  end
  local out = {}
  for i = 1, math.min(#list, SYNC_SHARE) do out[i] = list[i] end
  return out
end

ns.Comm.register("S", function(sender)
  if lastSyncReply[sender] and GetTime() - lastSyncReply[sender] < SYNC_REPLY_GAP then return end
  lastSyncReply[sender] = GetTime()
  for _, o in ipairs(Orders.shareable(sender)) do
    local what = o.spellID and ("e" .. o.spellID) or tostring(o.itemID)
    ns.Comm.send(sender, ("O:%s:%s:%s:%d:%d:%d:%d:%d"):format(
      o.id, o.owner, what, o.qty, o.mats, o.tip, o.postedAt, o.provided or 0))
  end
  local gossip = Orders.gossip(sender)
  if gossip then ns.Comm.send(sender, gossip) end
  if ns.Crafters then ns.Crafters.sendTo(sender) end
end)

-- "P:<name>:<seen at>:..." the addon users we saw most recently, the asker left out.
function Orders.gossip(asker)
  local now, list = ns.now(), {}
  for name, t in pairs(ns.db.peers) do
    if name ~= asker and name ~= ns.me() and now - t <= PEER_KEEP then list[#list + 1] = { name = name, t = t } end
  end
  if #list == 0 then return nil end
  table.sort(list, function(a, b) return a.t > b.t end)
  local msg = "P"
  for i = 1, math.min(#list, GOSSIP_PEERS) do
    local part = (":%s:%d"):format(list[i].name, list[i].t)
    if #msg + #part > 200 then break end
    msg = msg .. part
  end
  return msg ~= "P" and msg or nil
end

local function validName(n)
  return type(n) == "string" and #n >= 2 and #n <= 48 and not n:find("[%c|<>]")
end

-- Only from a peer our sync asked, once: nobody else can fill our list.
ns.Comm.register("P", function(sender, f)
  if not (syncRun and syncRun.asked[sender]) or syncRun.gossip[sender] then return end
  syncRun.gossip[sender] = true
  local now = ns.now()
  for i = 2, math.min(#f - 1, 1 + 2 * GOSSIP_PEERS), 2 do
    local name, t = ns.normName(f[i]), tonumber(f[i + 1])
    if validName(name) and t and name ~= ns.me() and name ~= sender then
      t = math.min(t, now)
      if now - t <= PEER_KEEP and (ns.db.peers[name] or 0) < t then ns.db.peers[name] = t end
    end
  end
  Orders.askMore()
end)

-- Asks the most recent peers not asked yet, until SYNC_PEERS of them may be answering.
function Orders.askMore()
  local run = syncRun
  if not run or GetTime() > run.ends then return 0 end
  local list = {}
  for name, t in pairs(ns.db.peers) do
    if name ~= ns.me() and not run.asked[name] then list[#list + 1] = { name = name, t = t } end
  end
  table.sort(list, function(a, b) return a.t > b.t end)
  local n = 0
  for i = 1, #list do
    if run.live >= SYNC_PEERS then break end
    run.asked[list[i].name] = "waiting"
    run.live, n = run.live + 1, n + 1
    ns.Comm.send(list[i].name, "S")
  end
  return n
end

ns.Comm.onOffline(function(name)
  local run = syncRun
  if run and run.asked[name] == "waiting" then
    run.asked[name] = "offline"
    run.live = run.live - 1
    Orders.askMore()
  end
end)

ns.Comm.register("O", function(sender, f)
  local id, owner = f[2], ns.normName(f[3])
  local spellID = tonumber((f[4] or ""):match("^e(%d+)$"))
  local itemID = not spellID and tonumber(f[4]) or nil
  local qty, mats, tip, postedAt = tonumber(f[5]), tonumber(f[6]), tonumber(f[7]), tonumber(f[8])
  if not (id and id:match("^%w+$") and #id <= 8 and owner and (itemID or spellID) and qty and mats and tip and postedAt) then return end
  if owner == ns.me() or qty < 1 or qty > ns.MAX_QTY or mats < 0 or mats > 2 or tip < 0 or tip > ns.MAX_TIP then return end
  postedAt = math.min(postedAt, ns.now())
  if ns.now() - postedAt > Orders.expireSeconds() then return end
  local link = spellID and ns.spellLink(spellID) or ns.itemLink(itemID)
  Orders.onSeen(owner, { id = id, itemID = itemID, spellID = spellID, link = link, qty = qty, mats = mats, tip = tip,
    provided = tonumber(f[9]) }, "sync", postedAt)
end)

function Orders.requestSync(manual)
  syncRun = { asked = {}, gossip = {}, live = 0, ends = GetTime() + SYNC_WINDOW }
  local n = Orders.askMore()
  if manual then
    ns.say(n > 0 and ns.T("SYNC_ASKED", n) or ns.T("SYNC_NONE"))
  end
end

-- ---------------------------------------------------------------------------
-- Housekeeping

function Orders.cleanup()
  local now = ns.now()
  for k, s in pairs(seen()) do
    if s.owner == ns.me() then
      seen()[k] = nil -- our own order, seen before we knew our name
    elseif s.state == "accepted" then
      if now - (s.acceptedAt or 0) > ACCEPTED_KEEP then seen()[k] = nil end
    elseif Orders.isExpired(s) then
      seen()[k] = nil
    end
  end
  for name, t in pairs(ns.db.peers) do
    if now - t > PEER_KEEP then ns.db.peers[name] = nil end
  end
end

ns.onReady(function()
  for _, s in pairs(seen()) do
    if s.state == "pending" then s.state = nil end   -- a /reload ended the wait
  end
  Orders.cleanup()
  C_Timer.After(20, function() Orders.requestSync(false) end)
  C_Timer.NewTicker(60, function()
    Orders.cleanup()
    ns.refresh()
  end)
end)

-- ---------------------------------------------------------------------------
-- Test mode (/fco test): try the whole order flow alone, with one account.
-- A dummy player posts two orders and answers like a real client: it confirms the first
-- accept and refuses the second (already taken); it also takes your own open orders.
-- Nothing reaches the network for the dummy: Comm.send hands its messages to Test.intercept
-- and its answers come back through Comm.dispatch, so the real protocol code runs.
-- A real addon whisper to yourself checks the network side with your Forever name.

local Test = { NAME = "Testeur Fictif", active = false, refuse = {} }
ns.Test = Test

local TEST_ITEMS = { 7966, 2841, 3576 } -- Solid Grinding Stone, Bronze Bar, Tin Bar

local function testItems()
  local list = {}
  for _, set in pairs(ns.char.craftable) do
    for itemID in pairs(set) do
      if #list < 2 and type(itemID) == "number" then list[#list + 1] = itemID end -- not "e123" (enchant)
    end
  end
  for _, itemID in ipairs(TEST_ITEMS) do
    if #list < 2 then list[#list + 1] = itemID end
  end
  return list
end

-- Messages to the dummy: answered here, never sent.
function Test.intercept(target, msg)
  if target ~= Test.NAME then return false end
  local f = ns.Comm.split(msg)
  local cmd, id = f[1], f[2] or ""
  local reply
  if cmd == "A" then
    reply = Test.refuse[id] and ("N:" .. id .. ":taken") or ("K:" .. id)
  elseif cmd == "Q" then
    local s = seen()[key(Test.NAME, id)]
    reply = (s and s.state == "accepted") and ("K:" .. id) or ("P:" .. id)
  end
  ns.debug("test >", msg, reply and ("-> " .. reply) or "")
  if reply then C_Timer.After(1, function() ns.Comm.dispatch(Test.NAME, reply) end) end
  return true
end

-- The dummy crafter accepts one of our open orders a few seconds from now.
function Test.takeLater(id)
  C_Timer.After(4, function()
    local o = own()[id]
    if Test.active and o and o.status == "open" then ns.Comm.dispatch(Test.NAME, "A:" .. id) end
  end)
end

function Test.ping()
  Test.nonce = tostring(math.random(100000, 999999))
  local nonce = Test.nonce
  local ok = C_ChatInfo and C_ChatInfo.SendAddonMessage
    and pcall(C_ChatInfo.SendAddonMessage, ns.PREFIX, "T:" .. nonce, "WHISPER", ns.me())
  if not ok then ns.debug("ping: envoi impossible") end
  C_Timer.After(5, function()
    if Test.nonce == nonce then
      Test.nonce = nil
      ns.say(ns.T("TEST_PING_NONE", ns.me()))
    end
  end)
end

function Test.onPing(sender, text)
  if Test.nonce and text == "T:" .. Test.nonce then
    Test.nonce = nil
    ns.say(ns.T("TEST_PING_OK", sender, ns.me()))
  end
end

function Test.start()
  Test.stop(true)
  Test.active = true
  Test.refuse = { test2 = true }
  local now = ns.now()
  for i, itemID in ipairs(testItems()) do
    Orders.onSeen(Test.NAME, {
      id = "test" .. i, itemID = itemID, link = ns.itemLink(itemID),
      qty = i == 1 and 5 or 1, mats = i == 1 and 1 or 0, tip = i == 1 and 10 or 2,
    }, "test", now)
  end
  for _, o in pairs(own()) do
    if o.status == "open" then Test.takeLater(o.id) end
  end
  ns.say(ns.T("TEST_STARTED", Test.NAME))
  Test.ping()
  if ns.UI then ns.UI.show("board") end
end

function Test.stop(quiet)
  Test.active = false
  for k, s in pairs(seen()) do
    if s.owner == Test.NAME then seen()[k] = nil end
  end
  ns.db.peers[Test.NAME] = nil
  for _, o in pairs(own()) do
    if o.taker == Test.NAME then o.status, o.taker, o.takenAt = "open", nil, nil end
  end
  if not quiet then ns.say(ns.T("TEST_STOPPED")) end
  ns.refresh()
end
