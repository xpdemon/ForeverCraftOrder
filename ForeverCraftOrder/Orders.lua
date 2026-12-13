-- ForeverCraftOrder - Orders: own orders, other players' orders, and the protocol.
--
-- The customer's client is the only authority on its orders: an accept goes to the owner
-- by addon whisper, the owner answers yes (K) or no (N), first come first served.
-- Other players' orders reach us from their owner (pushed to the users online, see
-- Network.lua, or a chat line in Trade) or by sync (relayed by a peer, unverified until the
-- owner confirms an accept). An order is open as soon as it is made.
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
-- The owner tells the users online that an order was taken (N:id:taken) or cancelled (X),
-- but a viewer it does not know of hears nothing: a viewer asks (Q) while the board is on
-- screen; an owner who went offline shows up the same way (the server's "not found" answer).
local ADDON, ns = ...

local Orders = {}
ns.Orders = Orders

local ACCEPT_WAIT = 15        -- seconds before an unanswered accept is given up
local SYNC_PEERS = 8          -- peers asked at login
local SYNC_SHARE = 15         -- orders sent back to a sync request of a version up to 0.5
local SYNC_REPLY_GAP = 120    -- seconds between two answers to the same peer
local SYNC_WINDOW = 30        -- seconds during which an offline peer is replaced by the next one
local SYNC_SILENT = 10        -- seconds without a word from an asked player: the next one is asked
local GOSSIP_PEERS = 4        -- other addon users named in a sync answer
local PEER_KEEP = 7 * 86400
local ACCEPTED_KEEP = 2 * 86400
local VERIFY_EVERY = 60       -- seconds between two passes over the board
local VERIFY_AGAIN = 120      -- an order checked less than this ago is not asked again
local VERIFY_MAX = 10         -- questions per pass
local HONOR_WAIT = 10         -- seconds to wait for the owner's answer to "delivered"
local PUSH_GAP = 120          -- seconds before the same order is sent again to the users online

local pendingAccept = {}      -- [key] = token of the running timer
local lastSyncReply = {}
local syncRun                 -- the running sync: { asked = { [name] = "waiting"|"answered"|"offline"|"silent" },
                              --   live, ends, extra = channel members to try after the known peers }
local lastCraftableNotice = 0
local lastVerify
local syncAnswers = 0         -- peers that answered our sync requests this session

local REASONS = { taken = true, unknown = true, draft = true, done = true, cancelled = true }
local function reasonText(r) return ns.T(REASONS[r] and ("R_" .. r) or "R_other") end

local function key(owner, id) return owner .. "#" .. id end
Orders.key = key

local function own() return ns.char.orders end
local function seen() return ns.db.seen end
Orders.own, Orders.seen = own, seen   -- for the reservations of offers (Offers.lua)

-- A job of ours ended (done, cancelled, given up): the offer it came from is free again.
local function jobClosed(owner, id)
  if ns.Offers then ns.Offers.jobClosed(owner, id) end
end

function Orders.expireSeconds() return (ns.db.settings.expireMinutes or 60) * 60 end

function Orders.isExpired(o)
  return o.postedAt ~= nil and ns.now() - o.postedAt > Orders.expireSeconds()
end

-- The test mode's dummy player (see Test below): never a real addon user.
local DUMMY = "Testeur Fictif"

-- Someone running the addon spoke to us (or posted): a peer, and an answer to our sync.
function Orders.addPeer(name)
  if not name or name == ns.me() or name == DUMMY then return end
  ns.db.peers[name] = ns.now()
  if syncRun and syncRun.asked[name] == "waiting" then
    syncRun.asked[name] = "answered"
    syncAnswers = syncAnswers + 1
    -- it runs the addon: it learns our professions too (see Artisans.lua)
    if ns.Artisans then ns.Artisans.sendProfile(name) end
  end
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
    if not own()[s] and not (ns.char.offers and ns.char.offers[s]) then return s end
  end
end
Orders.newId = newId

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
  local now = ns.now()
  local o = {
    id = newId(), owner = ns.me(), itemID = itemID, spellID = spellID, link = link,
    qty = qty, mats = mats, tip = tip, status = "open", createdAt = now, postedAt = now,
    provided = ns.checkProvided(mats, provided, itemID, spellID),
  }
  own()[o.id] = o
  Orders.post(o, true)
  if ns.Test and ns.Test.active then ns.Test.takeLater(o.id) end
  ns.refresh()
  return o
end

-- Our open orders (not expired).
function Orders.openOwn()
  local list = {}
  for _, o in pairs(own()) do
    if o.status == "open" and not Orders.isExpired(o) then list[#list + 1] = o end
  end
  return list
end

-- Sends the order to the users online (not twice within PUSH_GAP, unless forced); returns
-- how many, or nil when it was too soon.
function Orders.push(o, force)
  if not force and o.pushedAt and ns.now() - o.pushedAt < PUSH_GAP then return nil end
  o.pushedAt = ns.now()
  return ns.Network.push(Orders.batches({ o }, ns.now()))
end

-- Out it goes: to the users online, and into the chat box for Trade (option).
function Orders.post(o, first)
  local n = Orders.push(o, first)
  if n then ns.say(ns.T(n > 0 and "PUBLISHED_NET" or "PUBLISHED_NOBODY", o.link or "?", n))
  else ns.say(ns.T("REPUBLISHED", o.link or "?")) end
  ns.Chat.publish(o)
end

-- Posted again: open for another while (Options: expiry), sent again.
function Orders.republish(id)
  local o = own()[id]
  if not o or (o.status ~= "draft" and o.status ~= "open") then return end
  o.status, o.postedAt = "open", ns.now()
  Orders.post(o)
  ns.refresh()
end

-- Our own line came back from the server: it went out in Trade.
function Orders.onOwnEcho(p)
  local o = own()[p.id]
  if not o or (o.status ~= "draft" and o.status ~= "open") then return end
  o.status, o.postedAt = "open", ns.now()
  o.owner = ns.me() -- the name others see in chat, the one they will whisper
  ns.refresh()
end

function Orders.cancel(id)
  local o = own()[id]
  if not o then return end
  if o.status == "taken" and o.taker then ns.Comm.send(o.taker, "X:" .. id) end
  -- the users online may have it on their board
  if o.status == "open" and o.pushedAt then ns.Network.push({ "X:" .. id }) end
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

-- p: { id, itemID or spellID, link, qty, mats, tip, provided }; via "chat" (seen live in
-- the chat), "push" (sent by its owner) or "sync" (relayed).
-- quiet: no refresh (the caller refreshes once after a batch).
function Orders.onSeen(owner, p, via, postedAt, quiet)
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
  if via == "chat" or via == "push" then
    Orders.addPeer(owner)
    if ns.Artisans then ns.Artisans.heard(owner) end -- online, it just posted
    -- the owner posted it again: it is open again, whatever we heard before
    if s.state == "refused" or s.state == "offline" then s.state = nil end
    if ns.role() ~= "buyer" and ns.Recipes.canCraft(p.itemID, p.spellID) and GetTime() - lastCraftableNotice > 30 then
      lastCraftableNotice = GetTime()
      ns.notify(ns.T("NEW_CRAFTABLE", s.link or "?", ns.shortName(owner)))
    end
  end
  if not quiet then ns.refresh() end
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
  jobClosed(s.owner, s.id)
  ns.refresh()
end

-- The crafter delivered (the trade is done): the owner's order ends, and our job.
-- The owner's addon answers F (closed). If the game says the owner is offline first, the
-- job comes back: nobody was told. No answer at all (an addon from before 0.10): closed.
local honoring = {}   -- [key] = the job, until the owner's answer

function Orders.honor(k)
  local s = seen()[k]
  if not s or s.state ~= "accepted" then return end
  ns.Comm.send(s.owner, "H:" .. s.id)
  seen()[k] = nil
  honoring[k] = s
  C_Timer.After(HONOR_WAIT, function()
    if honoring[k] ~= s then return end
    honoring[k] = nil
    jobClosed(s.owner, s.id)
  end)
  ns.say(ns.T("HONORED", s.link or "?", ns.shortName(s.owner)))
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
  -- off the boards of the users online (who would else ask, or try to take it)
  if o.pushedAt then ns.Network.push({ "N:" .. id .. ":taken" }, sender) end
  ns.notify(ns.T("ACCEPTED_BY", ns.shortName(sender), o.link or "?"), true)
  ns.refresh()
end)

-- The crafter says it is done: delivered, the order is over.
ns.Comm.register("H", function(sender, f)
  local o = own()[f[2] or ""]
  if not o or o.status ~= "taken" or o.taker ~= sender then return end
  own()[o.id] = nil
  ns.Comm.send(sender, "F:" .. o.id)
  ns.notify(ns.T("HONORED_BY", ns.shortName(sender), o.link or "?"), true)
  ns.refresh()
end)

ns.Comm.register("R", function(sender, f)
  local o = own()[f[2] or ""]
  if not o or o.status ~= "taken" or o.taker ~= sender then return end
  if o.offer then
    -- a reservation of their offer: nothing to post again, it is over
    own()[o.id] = nil
    ns.notify(ns.T("RESERVE_RELEASED", ns.shortName(sender), o.link or "?"))
  else
    o.status, o.taker, o.takenAt = "open", nil, nil
    Orders.push(o, true)
    ns.notify(ns.T("RELEASED", ns.shortName(sender), o.link or "?"))
  end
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
    jobClosed(sender, s.id)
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
  if not s then
    local h = honoring[k]
    if h and textKey == "COMPLETED_BY" then
      -- the owner's answer to our "delivered"
      honoring[k] = nil
      jobClosed(sender, h.id)
    end
    return
  end
  seen()[k] = nil
  if s.state == "accepted" then
    jobClosed(sender, s.id)
    ns.notify(ns.T(textKey, ns.shortName(sender), s.link or "?"))
  end
  ns.refresh()
end

ns.Comm.register("X", function(sender, f) closedByOwner(sender, f, "CANCELLED_BY") end)
ns.Comm.register("F", function(sender, f) closedByOwner(sender, f, "COMPLETED_BY") end)

-- An owner we whispered is offline: their open orders leave the board until they post again.
ns.Comm.onOffline(function(name)
  for k, s in pairs(honoring) do
    if s.owner == name then
      honoring[k] = nil
      seen()[k] = s
      ns.say(ns.T("HONOR_OFFLINE", ns.shortName(name)))
    end
  end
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
-- "S:2" asks for every order the peer knows, packed about ten to a message (B); a plain "S"
-- (versions up to 0.5) gets the newest ones, one per message (O). A peer found offline is
-- replaced by the next one, and every answer also names a few other addon users (U), so a
-- newcomer who knows a single peer soon knows several. The orders go in the slow lane:
-- the answering player's own messages (accept, confirm) are not held up behind them.

local SYNC_FORMAT = 3         -- "S:2": the asker reads packed orders; "S:3": and offers (V)
local askOne                  -- (below) asks one player
local SYNC_ALL = 300          -- orders sent back to one packed sync request, at most
local BATCH_MAX = 230         -- characters of a packed message (the version is added after)

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

-- base 36, the way tonumber(s, 36) reads it back
local function b36(n)
  n = math.floor(n)
  if n <= 0 then return "0" end
  local s = ""
  while n > 0 do
    local d = n % 36
    s = DIGITS:sub(d + 1, d + 1) .. s
    n = (n - d) / 36
  end
  return s
end
Orders.b36 = b36

function Orders.shareable(asker, max)
  local list = {}
  for _, o in pairs(own()) do
    if o.status == "open" and not Orders.isExpired(o) then list[#list + 1] = o end
  end
  for _, s in ipairs(Orders.board()) do
    if s.owner ~= asker and s.state == nil then list[#list + 1] = s end
  end
  local out = {}
  for i = 1, math.min(#list, max or SYNC_SHARE) do out[i] = list[i] end
  return out
end

-- One order: "<id>.<what>.<qty*3+mats>.<tip>.<age>[.<provided>]", numbers in base 36;
-- what is the itemID, or "-" then the enchant's spellID; age in seconds (no clock to agree on).
function Orders.pack(o, now)
  local what = o.spellID and ("-" .. b36(o.spellID)) or b36(o.itemID)
  local s = ("%s.%s.%s.%s.%s"):format(o.id, what, b36(o.qty * 3 + o.mats), b36(o.tip),
    b36(math.max(0, now - (o.postedAt or now))))
  if (o.provided or 0) > 0 then s = s .. "." .. b36(o.provided) end
  return s
end

-- Returns p (as onSeen takes it, without link) and postedAt, or nil.
function Orders.unpack(s, now)
  local id, what, qm, tip, age, prov = s:match("^(%w+)%.(%-?%w+)%.(%w+)%.(%w+)%.(%w+)%.?(%w*)$")
  if not id then return nil end
  local spellID = what:sub(1, 1) == "-" and tonumber(what:sub(2), 36) or nil
  local itemID = not spellID and tonumber(what, 36) or nil
  qm, tip, age = tonumber(qm, 36), tonumber(tip, 36), tonumber(age, 36)
  if not ((itemID or spellID) and qm and tip and age) then return nil end
  return { id = id, itemID = itemID, spellID = spellID, qty = math.floor(qm / 3), mats = qm % 3, tip = tip,
           provided = prov ~= "" and tonumber(prov, 36) or nil }, now - age
end

-- "B:<owner>:<order>,<order>:<owner>:<order>..." each owner once per message.
-- cmd and pack: another kind of entry (the offers: "V", Offers.pack).
function Orders.batches(list, now, cmd, pack)
  cmd, pack = cmd or "B", pack or Orders.pack
  local owners, byOwner = {}, {}
  for _, o in ipairs(list) do
    if not byOwner[o.owner] then
      byOwner[o.owner] = {}
      owners[#owners + 1] = o.owner
    end
    table.insert(byOwner[o.owner], pack(o, now))
  end
  local out, msg, cur = {}, cmd, nil
  for _, owner in ipairs(owners) do
    for _, p in ipairs(byOwner[owner]) do
      local add = cur == owner and ("," .. p) or (":" .. owner .. ":" .. p)
      if #msg + #add > BATCH_MAX and msg ~= cmd then
        out[#out + 1] = msg
        msg = cmd
        add = ":" .. owner .. ":" .. p
      end
      msg, cur = msg .. add, owner
    end
  end
  if msg ~= cmd then out[#out + 1] = msg end
  return out
end

-- Calls fn(owner, entry) for each entry of a batch message's fields.
function Orders.eachBatched(f, fn)
  for i = 2, #f - 1, 2 do
    local owner = ns.normName(f[i])
    for part in (f[i + 1] or ""):gmatch("[^,]+") do fn(owner, part) end
  end
end

ns.Comm.register("S", function(sender, f)
  if lastSyncReply[sender] and GetTime() - lastSyncReply[sender] < SYNC_REPLY_GAP then return end
  lastSyncReply[sender] = GetTime()
  -- first: the asker may ask them while we send. Sent even empty: the asker then knows we
  -- run the addon (a newcomer who found us in the channel and to whom we have nothing to send)
  ns.Comm.send(sender, Orders.gossip(sender) or "U")
  local format = tonumber(f[2] or "") or 0
  if format >= 2 then
    for _, msg in ipairs(Orders.batches(Orders.shareable(sender, SYNC_ALL), ns.now())) do
      ns.Comm.send(sender, msg, nil, true)
    end
    if format >= 3 and ns.Offers then ns.Offers.sendTo(sender) end
  else
    for _, o in ipairs(Orders.shareable(sender, SYNC_SHARE)) do
      local what = o.spellID and ("e" .. o.spellID) or tostring(o.itemID)
      ns.Comm.send(sender, ("O:%s:%s:%s:%d:%d:%d:%d:%d"):format(
        o.id, o.owner, what, o.qty, o.mats, o.tip, o.postedAt, o.provided or 0), nil, true)
    end
  end
  if ns.Artisans then ns.Artisans.sendTo(sender) end
  if ns.Crafters then ns.Crafters.sendTo(sender) end
end)

-- Whether our running sync asked this player (what it relays about others is read only then).
function Orders.askedBySync(name)
  return syncRun ~= nil and name ~= nil and syncRun.asked[name] ~= nil
end

-- "U:<name>:<seen at>:..." the addon users we saw most recently, the asker left out.
function Orders.gossip(asker)
  local now, list = ns.now(), {}
  for name, t in pairs(ns.db.peers) do
    if name ~= asker and name ~= ns.me() and now - t <= PEER_KEEP then list[#list + 1] = { name = name, t = t } end
  end
  if #list == 0 then return nil end
  table.sort(list, function(a, b) return a.t > b.t end)
  local msg = "U"
  for i = 1, math.min(#list, GOSSIP_PEERS) do
    local part = (":%s:%d"):format(list[i].name, list[i].t)
    if #msg + #part > 200 then break end
    msg = msg .. part
  end
  return msg ~= "U" and msg or nil
end

local function validName(n)
  return type(n) == "string" and #n >= 2 and #n <= 48 and not n:find("[%c|<>,:]")
end
Orders.validName = validName

-- Only from a peer our sync asked, once: nobody else can fill our list.
ns.Comm.register("U", function(sender, f)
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

askOne = function(run, name)
  run.asked[name] = "waiting"
  run.live = run.live + 1
  ns.Comm.send(name, "S:" .. SYNC_FORMAT)
  C_Timer.After(SYNC_SILENT, function()
    if syncRun == run and run.asked[name] == "waiting" then
      run.asked[name] = "silent"
      run.live = run.live - 1
      Orders.askMore()
    end
  end)
end

-- Asks the most recent peers not asked yet, then the old channel's members, until SYNC_PEERS of
-- them may be answering. Someone silent for SYNC_SILENT seconds (no addon, nothing to say)
-- leaves the place to the next one. Returns how many were asked, and how many of the channel.
function Orders.askMore()
  local run = syncRun
  if not run or GetTime() > run.ends then return 0, 0 end
  local list = {}
  for name, t in pairs(ns.db.peers) do
    if name ~= ns.me() and not run.asked[name] then list[#list + 1] = { name = name, t = t } end
  end
  table.sort(list, function(a, b) return a.t > b.t end)
  for _, name in ipairs(run.extra or {}) do
    if not run.asked[name] and not ns.db.peers[name] then list[#list + 1] = { name = name, member = true } end
  end
  local n, fromChannel = 0, 0
  for i = 1, #list do
    if run.live >= SYNC_PEERS then break end
    n = n + 1
    if list[i].member then fromChannel = fromChannel + 1 end
    askOne(run, list[i].name)
  end
  return n, fromChannel
end

-- A user just found (Network.lua): asked for what it knows, whatever the running sync.
function Orders.syncWith(name)
  if not validName(name) or name == ns.me() or name == DUMMY then return end
  local run = syncRun
  if not run or GetTime() > run.ends then
    run = { asked = {}, gossip = {}, live = 0, ends = GetTime() + SYNC_WINDOW }
    syncRun = run
  else
    run.ends = math.max(run.ends, GetTime() + SYNC_WINDOW)
  end
  if run.asked[name] then return end
  askOne(run, name)
end

-- How many peers answered our sync requests this session.
function Orders.syncCount() return syncAnswers end

ns.Comm.onOffline(function(name)
  local run = syncRun
  if run and run.asked[name] == "waiting" then
    run.asked[name] = "offline"
    run.live = run.live - 1
    Orders.askMore()
  end
end)

-- An order relayed by a peer (or sent by its owner: via "push"), checked like a chat line.
-- False if it was refused.
local function relayed(owner, p, postedAt, quiet, via)
  if not (validName(owner) and p.id and p.id:match("^%w+$") and #p.id <= 8 and (p.itemID or p.spellID)
          and p.qty and p.mats and p.tip and postedAt) then return false end
  if owner == ns.me() or p.qty < 1 or p.qty > ns.MAX_QTY or p.mats < 0 or p.mats > 2
     or p.tip < 0 or p.tip > ns.MAX_TIP or (p.itemID or p.spellID) < 1 then return false end
  postedAt = math.min(postedAt, ns.now())
  if ns.now() - postedAt > Orders.expireSeconds() then return false end
  p.link = p.spellID and ns.spellLink(p.spellID) or ns.itemLink(p.itemID)
  Orders.onSeen(owner, p, via or "sync", postedAt, quiet)
  return true
end

-- one order per message (answer to a plain "S")
ns.Comm.register("O", function(sender, f)
  local spellID = tonumber((f[4] or ""):match("^e(%d+)$"))
  relayed(ns.normName(f[3]), { id = f[2], itemID = not spellID and tonumber(f[4]) or nil, spellID = spellID,
    qty = tonumber(f[5]), mats = tonumber(f[6]), tip = tonumber(f[7]), provided = tonumber(f[9]) }, tonumber(f[8]))
end)

-- packed orders (answer to "S:2"); from their owner: a new order, or ours when we met
ns.Comm.register("B", function(sender, f)
  local now, any = ns.now(), false
  Orders.eachBatched(f, function(owner, part)
    local p, postedAt = Orders.unpack(part, now)
    if p and relayed(owner, p, postedAt, true, owner == sender and "push" or nil) then any = true end
  end)
  if any then ns.refresh() end
end)

-- Asks the known peers; if there is room left, the other players in the addon's former
-- channel too, for the player still in it (older versions are there).
function Orders.requestSync(manual)
  local run = { asked = {}, gossip = {}, live = 0, ends = GetTime() + SYNC_WINDOW }
  syncRun = run
  local known = Orders.askMore()
  local function report(fromChannel)
    if not manual then return end
    local n = known + fromChannel
    if n == 0 then ns.say(ns.T("SYNC_NONE"))
    elseif fromChannel > 0 then ns.say(ns.T("SYNC_ASKED_CH", n, fromChannel, ns.Channel.name()))
    else ns.say(ns.T("SYNC_ASKED", n)) end
  end
  if run.live >= SYNC_PEERS then report(0); return end
  ns.Channel.members(function(names)
    if syncRun ~= run then return end
    local fresh = {}
    for _, name in ipairs(names) do
      if validName(name) and name ~= DUMMY and not run.asked[name] then fresh[#fresh + 1] = name end
    end
    for i = #fresh, 2, -1 do -- not always the same first ones
      local j = math.random(1, i)
      fresh[i], fresh[j] = fresh[j], fresh[i]
    end
    run.extra = fresh
    local _, fromChannel = Orders.askMore()
    report(fromChannel)
  end)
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
  ns.db.peers[DUMMY] = nil -- left by versions up to 0.7.0
end

ns.onReady(function()
  for _, s in pairs(seen()) do
    if s.state == "pending" then s.state = nil end   -- a /reload ended the wait
  end
  for _, o in pairs(own()) do
    -- up to 0.13 an order waited for its line in the chat: the line went out, or it never will
    if o.status == "draft" then o.status, o.postedAt = "open", o.createdAt end
  end
  ns.Test.clear() -- a test still running at the /reload or the logout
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

local Test = { NAME = DUMMY, active = false, refuse = {} }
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

-- Takes the dummy away: its orders, its job for us, our orders it had taken.
function Test.clear()
  Test.active = false
  for k, s in pairs(seen()) do
    if s.owner == Test.NAME then seen()[k] = nil end
  end
  ns.db.peers[Test.NAME] = nil
  for _, o in pairs(own()) do
    if o.taker == Test.NAME then o.status, o.taker, o.takenAt = "open", nil, nil end
  end
end

function Test.stop(quiet)
  Test.clear()
  if not quiet then ns.say(ns.T("TEST_STOPPED")) end
  ns.refresh()
end
