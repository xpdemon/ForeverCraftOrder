-- ForeverCraftOrder - Comm: hidden addon whispers between two players.
--
-- The live Forever realms refuse addon messages in chat channels
-- (C_ChatInfo.AreOutgoingAddonChatMessagesRestricted), and a refused line can get the
-- account barred from that channel. An addon WHISPER between two players still goes
-- through, so every exchange between clients here is one: accept, confirm, sync, and the
-- search for other addon users (Network.lua).
--
-- Message: "<CMD>:<field>:<field>..." under the prefix ns.PREFIX, at most 250 chars.
-- The client lets one prefix send about 10 messages at once, then about one a second:
-- the queue keeps under that and retries what the client calls throttled.
local ADDON, ns = ...

local Comm = {}
ns.Comm = Comm

local BURST, PER_SEC = 8, 1
local RESERVE = 2            -- left for the answers that wait (accept, confirm): bulk never takes them
local tokens, stamp = BURST, nil
local queue = {}
local slow = {}              -- bulk messages (recipe lists): only when `queue` is empty
local ticker
local handlers = {}
local recent = {}            -- [Name-Realm] = GetTime() of our last whisper to them
local offlineListeners = {}

-- ---------------------------------------------------------------------------
-- Result of SendAddonMessage: "ok", "throttle" (send again later) or a reason to give up.

local RESULT_NAMES
local function classify(res)
  if res == nil or res == true then return "ok" end
  if res == false then return "throttle" end
  if type(res) ~= "number" then return "ok" end
  if not RESULT_NAMES then
    RESULT_NAMES = {}
    local enum = Enum and Enum.SendAddonMessageResult
    if type(enum) == "table" then
      for k, v in pairs(enum) do RESULT_NAMES[v] = tostring(k):lower() end
    end
  end
  local name = RESULT_NAMES[res]
  if not name then
    if res == 0 then return "ok" end
    if res == 3 or res == 8 then return "throttle" end
    return "error " .. res
  end
  if name == "success" then return "ok" end
  if name:find("throttle", 1, true) then return "throttle" end
  return name
end

local function refill()
  local t = GetTime()
  if stamp then tokens = math.min(BURST, tokens + (t - stamp) * PER_SEC) end
  stamp = t
end

function Comm.pump()
  refill()
  while true do
    local q
    if queue[1] then q = tokens >= 1 and queue or nil
    elseif slow[1] then q = tokens >= 1 + RESERVE and slow or nil end
    if not q then break end
    local p = q[1]
    local ok, res = pcall(C_ChatInfo.SendAddonMessage, ns.PREFIX, p.msg, "WHISPER", p.target)
    local kind = ok and classify(res) or ("error " .. tostring(res))
    if kind == "throttle" then
      tokens = 0
      break
    end
    table.remove(q, 1)
    tokens = tokens - 1
    if kind == "ok" then
      recent[p.target] = GetTime()
      ns.debug(">", p.target, p.msg)
    else
      ns.debug("envoi refusé", p.target, p.msg, kind)
      if p.onFail then pcall(p.onFail, kind) end
    end
  end
  if queue[1] or slow[1] then
    if not ticker then ticker = C_Timer.NewTicker(0.5, Comm.pump) end
  elseif ticker then
    ticker:Cancel()
    ticker = nil
  end
end

-- low: the slow lane (sent after every other message waiting).
function Comm.send(target, msg, onFail, low)
  if ns.Test and ns.Test.intercept(target, msg) then return end -- the test mode's dummy player
  if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return end
  -- our version rides at the end of every message: older clients ignore a field too many
  if ns.VERSION ~= "dev" then msg = msg .. ":v" .. ns.VERSION end
  if type(target) ~= "string" or #msg > 250 then
    ns.debug("message invalide", target, msg)
    return
  end
  local q = low and slow or queue
  q[#q + 1] = { target = target, msg = msg, onFail = onFail }
  Comm.pump()
end

-- fn(sender, fields): fields[1] is the command itself.
function Comm.register(cmd, fn) handlers[cmd] = fn end

-- fn(name): a player we just whispered is not online.
function Comm.onOffline(fn) offlineListeners[#offlineListeners + 1] = fn end

-- GetTime() of our last whisper that left for this player, or nil.
function Comm.lastWhisper(name) return name and recent[name] end

function Comm.whisperedRecently(name, window)
  local t = name and recent[name]
  return t ~= nil and GetTime() - t < (window or 10)
end

-- ---------------------------------------------------------------------------

local function registerPrefix()
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, ns.PREFIX)
  elseif RegisterAddonMessagePrefix then
    pcall(RegisterAddonMessagePrefix, ns.PREFIX)
  end
end
registerPrefix()

function Comm.split(text)
  local parts = {}
  for f in (text .. ":"):gmatch("([^:]*):") do parts[#parts + 1] = f end
  return parts
end

-- One message, as if `sender` had whispered it (the test mode uses it too).
function Comm.dispatch(sender, text)
  local parts = Comm.split(text)
  local v = #parts > 1 and parts[#parts]:match("^v(%d+%.%d+%.%d+[%w%-]*)$")
  if v then
    parts[#parts] = nil
    ns.versionSeen(v)
  end
  local fn = handlers[parts[1]]
  if fn then
    if ns.Orders then ns.Orders.addPeer(sender) end -- runs the addon and is online: a peer
    if ns.Artisans then ns.Artisans.heard(sender) end
    if ns.Network then ns.Network.heard(sender, parts[1]) end
    fn(sender, parts)
  end
end

ns.on("CHAT_MSG_ADDON", function(prefix, text, chatType, sender)
  if ns.str(prefix) ~= ns.PREFIX or ns.str(chatType) ~= "WHISPER" then return end
  text, sender = ns.str(text), ns.normName(sender)
  if not text or not sender then return end
  ns.debug("<", sender, text)
  -- the test mode's whisper to ourselves, whatever name the game gives us
  if text:sub(1, 2) == "T:" then
    if ns.Test then ns.Test.onPing(sender, text) end
    return
  end
  if sender == ns.me() then return end
  Comm.dispatch(sender, text)
end)

-- A whisper to someone offline is not refused by SendAddonMessage: the server answers
-- with ERR_CHAT_PLAYER_NOT_FOUND_S instead. We read it, and keep it out of the chat
-- for the names our addon whispered (a sync to an offline peer is no news to the player).
local notFoundPattern
local function notFoundName(msg)
  msg = ns.str(msg)
  if not msg or type(ERR_CHAT_PLAYER_NOT_FOUND_S) ~= "string" then return nil end
  if not notFoundPattern then
    local p = ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
    notFoundPattern = "^" .. p:gsub("%%%%s", "(.+)") .. "$"
  end
  local name = msg:match(notFoundPattern)
  return name and ns.normName(name)
end

ns.on("CHAT_MSG_SYSTEM", function(msg)
  local name = notFoundName(msg)
  if name and Comm.whisperedRecently(name) then
    for i = 1, #offlineListeners do pcall(offlineListeners[i], name) end
  end
end)

do
  local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
  if type(add) == "function" then
    pcall(add, "CHAT_MSG_SYSTEM", function(_, _, msg)
      local name = notFoundName(msg)
      return name ~= nil and Comm.whisperedRecently(name)
    end)
  end
end

Comm._classify = classify -- for the offline tests
