-- ForeverCraftOrder - Network: the addon users find each other and share their orders
-- without any chat channel.
--
-- Everything goes by addon whisper (the only kind the live realms let through, see Comm):
--  * Finding them: a short question ("OQ", the presence check of Artisans.lua, which every
--    version from 0.12 answers with "OA") goes to the players around us: the guild, the
--    friends, the group, and, unless the option is off, the players we target, hover or
--    see talk in the chat. A player without the addon sees nothing and says nothing; one who
--    answers is an addon user (a peer, Orders.addPeer). Each player is asked once a week.
--  * One found this way gets our sync request, until a few peers have answered it this
--    session: a newcomer gets every order, offer and artisan its first peer knows, and the
--    names of other users (gossip, Orders.lua).
--  * Who is online: at login we greet the users we know ("OQ" again); whoever answers, or
--    sends us anything, is online (Artisans.onlineState); a whisper the server answers with
--    "no player named..." makes them offline.
--  * Sharing: a new order or offer goes straight to every user online (B, V: the messages of
--    the sync, which older versions read too), and so do its end (X, N:taken, NV). The first
--    time we hear from a user this session, our own open orders and offers go to them.
local ADDON, ns = ...

local Network = {}
ns.Network = Network

local PROBE_KEEP = 7 * 86400  -- a player asked is not asked again before a week
local TICK = 2                -- seconds between two questions
local STRANGER_GAP = 10       -- seconds between two questions to players we only crossed
local QUEUE_MAX = 60          -- players waiting to be asked
local ANSWER_WAIT = 10        -- seconds for the answer to a question
local HELLO_AT = 30           -- seconds after login: the users we know are greeted
local HELLO_MAX = 60          -- users greeted at login, the most recent first
local PUSH_MAX = 100          -- users an order is sent to
local SYNC_WANT = 3           -- peers that answered our sync: no more sync for those found
local MINE_WAIT = 3           -- seconds after a first word from a user: our orders go to them
local ROSTER_GAP = 30         -- seconds between two reads of the guild or friends list

-- what the question's source says about the player: the lower, the sooner asked
local SOCIAL, CROSSED, CHAT = 1, 2, 3

local queue = {}              -- { name, prio }
local queued = {}             -- [lower name] = true
local probing = {}            -- [lower name] = { manual = true|nil, token }
local contacted = {}          -- [name] = true: first word this session handled
local lastStranger = 0
local lastRoster = {}
local stats = { asked = 0, found = 0 }

local function lower(n) return n and n:lower() end

local function probed()
  ns.db.probed = ns.db.probed or {}
  return ns.db.probed
end

-- Whether this player may be asked now (not us, not a known user, not asked lately).
local function askable(name, manual)
  if not (ns.db and ns.Orders.validName(name)) or name == ns.me() then return false end
  if manual then return true end
  if ns.db.peers[name] then return false end
  local t = probed()[lower(name)]
  return not (t and ns.now() - t < PROBE_KEEP)
end

-- ---------------------------------------------------------------------------
-- Questions

local function ask(name, manual)
  local k = lower(name)
  local token = {}
  probing[k] = { manual = manual, token = token }
  probed()[k] = ns.now()
  stats.asked = stats.asked + 1
  ns.Comm.send(name, "OQ", nil, not manual)
  C_Timer.After(ANSWER_WAIT, function()
    local p = probing[k]
    if not (p and p.token == token) then return end
    probing[k] = nil
    if manual then ns.say(ns.T("NET_ADD_NONE", ns.shortName(name))) end
  end)
end

local ticker
local function pump()
  if not ns.db then return end
  local now = GetTime()
  for i, e in ipairs(queue) do
    if e.prio < CHAT or now - lastStranger >= STRANGER_GAP then
      table.remove(queue, i)
      queued[lower(e.name)] = nil
      if askable(e.name) then
        if e.prio >= CROSSED then lastStranger = now end
        ask(e.name)
      end
      break
    end
  end
  if not queue[1] and ticker then
    ticker:Cancel()
    ticker = nil
  end
end

-- Puts a player in the line of those to ask. prio: SOCIAL, CROSSED or CHAT.
function Network.consider(name, prio)
  name = ns.normName(name)
  if not askable(name) or queued[lower(name)] or probing[lower(name)] then return end
  if prio > SOCIAL and not ns.db.settings.discover then return end
  if #queue >= QUEUE_MAX then
    if prio == CHAT then return end
    -- a player we crossed or know of goes before one heard in the chat
    for i = #queue, 1, -1 do
      if queue[i].prio == CHAT then
        queued[lower(queue[i].name)] = nil
        table.remove(queue, i)
        break
      end
    end
    if #queue >= QUEUE_MAX then return end
  end
  local at = #queue + 1
  for i, e in ipairs(queue) do
    if e.prio > prio then at = i; break end
  end
  table.insert(queue, at, { name = name, prio = prio })
  queued[lower(name)] = true
  if not ticker then ticker = C_Timer.NewTicker(TICK, pump) end
end

-- /fco ajouter: asks this player now, whatever we know of them, and says what came of it.
function Network.add(name)
  name = ns.normName(ns.str(name) and name:match("^%s*(.-)%s*$"))
  if not (name and ns.Orders.validName(name)) then ns.say(ns.T("NET_ADD_USAGE")); return end
  if lower(name) == lower(ns.me()) then ns.say(ns.T("NET_ADD_SELF")); return end
  ask(name, true)
  ns.say(ns.T("NET_ADD_ASKING", ns.shortName(name)))
end

-- ---------------------------------------------------------------------------
-- Who answered, who is online

local function found(name, manual)
  stats.found = stats.found + 1
  if manual then ns.say(ns.T("NET_ADD_OK", ns.shortName(name))) end
  ns.debug("réseau : utilisateur trouvé", name)
  if ns.Orders.syncCount() < SYNC_WANT then ns.Orders.syncWith(name) end
end

-- Any addon message from this player (Comm.dispatch), cmd its command.
function Network.heard(name, cmd)
  local k = lower(name)
  local p = k and probing[k]
  if p then
    probing[k] = nil
    found(name, p.manual)
  end
  if name and not contacted[name] and name ~= ns.me() then
    contacted[name] = true
    -- a sync request is answered with our orders anyway
    if cmd ~= "S" then C_Timer.After(MINE_WAIT, function() Network.sendMine(name) end) end
  end
end

-- The users known to be online now, the most recently seen first.
function Network.online()
  local list = {}
  if not ns.db then return list end
  for name, t in pairs(ns.db.peers) do
    if name ~= ns.me() and ns.Artisans.onlineState(name) == "online" then list[#list + 1] = { name = name, t = t } end
  end
  table.sort(list, function(a, b) return a.t > b.t end)
  local out = {}
  for i = 1, math.min(#list, PUSH_MAX) do out[i] = list[i].name end
  return out
end

-- Sends these messages to every user online (but `except`); returns how many they are.
function Network.push(msgs, except)
  local n = 0
  for _, name in ipairs(Network.online()) do
    if name ~= except then
      n = n + 1
      for _, m in ipairs(msgs) do ns.Comm.send(name, m, nil, true) end
    end
  end
  return n
end

-- Our open orders and offers, to one user.
function Network.sendMine(name)
  if not (ns.char and ns.db) then return end
  local now = ns.now()
  for _, m in ipairs(ns.Orders.batches(ns.Orders.openOwn(), now)) do ns.Comm.send(name, m, nil, true) end
  if ns.Offers then
    for _, m in ipairs(ns.Orders.batches(ns.Offers.openOwn(), now, "V", ns.Offers.pack)) do
      ns.Comm.send(name, m, nil, true)
    end
  end
end

-- ---------------------------------------------------------------------------
-- Where the players to ask come from

-- A unit's name ("First Surname" on Forever), if it is another player of our faction.
local function crossed(unit)
  if not (UnitIsPlayer and UnitExists) then return nil end
  local ok, is = pcall(UnitIsPlayer, unit)
  if not ok or ns.isSecret(is) or not is then return nil end
  if UnitIsUnit then
    local ok2, me = pcall(UnitIsUnit, unit, "player")
    if ok2 and not ns.isSecret(me) and me then return nil end
  end
  if UnitFactionGroup then
    local mine, theirs = ns.str(UnitFactionGroup("player")), ns.str((UnitFactionGroup(unit)))
    if not (mine and theirs and mine == theirs) then return nil end
  end
  return ns.unitName(unit)
end

local function fromGroup()
  if type(GetNumGroupMembers) ~= "function" then return end
  local ok, n = pcall(GetNumGroupMembers)
  n = (ok and not ns.isSecret(n) and tonumber(n)) or 0
  local raid = IsInRaid and IsInRaid()
  for i = 1, math.min(n, 40) do
    local unit = raid and ("raid" .. i) or ("party" .. i)
    local name = crossed(unit)
    if name then Network.consider(name, SOCIAL) end
  end
end

local function soon(kind)
  local t = lastRoster[kind]
  if t and GetTime() - t < ROSTER_GAP then return false end
  lastRoster[kind] = GetTime()
  return true
end

local function fromGuild()
  if not (IsInGuild and IsInGuild()) or type(GetGuildRosterInfo) ~= "function" or not soon("guild") then return end
  local ok, total = pcall(GetNumGuildMembers)
  total = ok and tonumber(total) or 0
  for i = 1, math.min(total, 1000) do
    local ok2, name, _, _, _, _, _, _, _, online = pcall(GetGuildRosterInfo, i)
    if ok2 and online and not ns.isSecret(online) and ns.str(name) then Network.consider(name, SOCIAL) end
  end
end

local function fromFriends()
  local F = C_FriendList
  if not (F and F.GetNumFriends and F.GetFriendInfoByIndex) or not soon("friends") then return end
  local ok, n = pcall(F.GetNumFriends)
  n = ok and tonumber(n) or 0
  for i = 1, math.min(n, 100) do
    local ok2, info = pcall(F.GetFriendInfoByIndex, i)
    if ok2 and type(info) == "table" and info.connected and ns.str(info.name) then
      Network.consider(info.name, SOCIAL)
    end
  end
end

ns.on("GROUP_ROSTER_UPDATE", fromGroup)
ns.on("GUILD_ROSTER_UPDATE", fromGuild)
ns.on("FRIENDLIST_UPDATE", fromFriends)
ns.on("PLAYER_TARGET_CHANGED", function()
  local name = crossed("target")
  if name then Network.consider(name, CROSSED) end
end)
ns.on("UPDATE_MOUSEOVER_UNIT", function()
  local name = crossed("mouseover")
  if name then Network.consider(name, CROSSED) end
end)

-- Players who talk: in the channels (Trade, General...), around us, to us.
local function talker(prio)
  return function(_, sender)
    if not ns.db then return end
    local name = ns.normName(sender)
    if name and name ~= ns.me() then Network.consider(name, prio) end
  end
end
ns.on("CHAT_MSG_CHANNEL", talker(CHAT))
ns.on("CHAT_MSG_SAY", talker(CHAT))
ns.on("CHAT_MSG_YELL", talker(CHAT))
ns.on("CHAT_MSG_WHISPER", talker(CROSSED))

-- ---------------------------------------------------------------------------

-- The users we know, greeted: those online answer, and learn that we are.
function Network.hello()
  local list = {}
  for name, t in pairs(ns.db.peers) do
    if name ~= ns.me() and ns.Artisans.onlineState(name) == nil and not ns.Orders.askedBySync(name) then
      list[#list + 1] = { name = name, t = t }
    end
  end
  table.sort(list, function(a, b) return a.t > b.t end)
  for i = 1, math.min(#list, HELLO_MAX) do ns.Comm.send(list[i].name, "OQ", nil, true) end
  return math.min(#list, HELLO_MAX)
end

-- /fco contacts
function Network.report()
  local known = 0
  for _ in pairs(ns.db.peers) do known = known + 1 end
  local online = Network.online()
  ns.say(ns.T("NET_REPORT", known, #online))
  if #online > 0 then
    local names = {}
    for i = 1, math.min(#online, 15) do names[i] = ns.shortName(online[i]) end
    ns.say(ns.T("NET_ONLINE", table.concat(names, ", ") .. (#online > 15 and ", ..." or "")))
  end
  ns.say(ns.T("NET_SEARCH", stats.asked, stats.found, #queue))
  if not ns.db.settings.discover then ns.say(ns.T("NET_DISCOVER_OFF")) end
  if ns.Channel.id() then ns.say(ns.T("NET_OLD_CHANNEL", ns.Channel.name())) end
end

-- For the options and the assistant: how many users we know, how many are online.
function Network.counts()
  local known = 0
  if ns.db then for _ in pairs(ns.db.peers) do known = known + 1 end end
  return known, #Network.online()
end

ns.onReady(function()
  local now = ns.now()
  for k, t in pairs(probed()) do
    if now - t >= PROBE_KEEP then probed()[k] = nil end
  end
  C_Timer.After(10, function()
    if IsInGuild and IsInGuild() then
      local roster = (C_GuildInfo and C_GuildInfo.GuildRoster) or GuildRoster
      if type(roster) == "function" then pcall(roster) end
      fromGuild()
    end
    fromFriends()
    fromGroup()
  end)
  C_Timer.After(HELLO_AT, Network.hello)
end)

Network._queue = queue -- for the tests
