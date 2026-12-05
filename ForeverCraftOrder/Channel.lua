-- ForeverCraftOrder - Channel: the addon's own chat channel.
--
-- Players type their order lines there (Enter), exactly as in Trade: the live realms let a
-- player write in a custom channel, they only refuse lines an addon would send itself.
-- An addon may join a channel only from a click or a typed command (a hardware event), so
-- the join happens on the player's first click in the addon (or the Join button). The game
-- rejoins a permanent channel by itself at every login.
local ADDON, ns = ...

local Channel = {}
ns.Channel = Channel

local REFUSALS = { NOT_ALLOWED_IN_CHANNEL = true, MUTED = true, NOT_MEMBER = true, BANNED = true, WRONG_PASSWORD = true }

Channel.refused = nil   -- why the server refused us this session, if it did
local joinAskedAt

function Channel.name()
  return (ns.db and ns.db.settings.channelName) or "ForeverCraftOrders"
end

function Channel.valid(name)
  return type(name) == "string" and #name >= 3 and #name <= 30 and name:match("^[%a%d]+$") ~= nil
end

-- The channel's number, or nil while we are not in it.
function Channel.id()
  local id = GetChannelName(Channel.name())
  if ns.isSecret(id) or type(id) ~= "number" or id <= 0 then return nil end
  return id
end

local function isOurs(name)
  name = ns.str(name)
  return name ~= nil and name:lower() == Channel.name():lower()
end

-- Must run from a click or a slash command. Returns true when we are already in.
function Channel.join()
  if Channel.id() then return true end
  local join = JoinPermanentChannel or JoinChannelByName
  if type(join) ~= "function" then return false end
  local frameID = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.GetID and DEFAULT_CHAT_FRAME:GetID()) or 1
  Channel.refused = nil
  joinAskedAt = GetTime()
  local ok, err = pcall(join, Channel.name(), nil, frameID)
  ns.debug("join", Channel.name(), ok and "asked" or tostring(err))
  return false
end

-- Called on every click in the addon: joins once, if the option is on and nothing refused us.
function Channel.maybeAutoJoin()
  if not (ns.db and ns.db.settings.autoJoin) or Channel.refused or Channel.id() then return end
  if joinAskedAt and GetTime() - joinAskedAt < 10 then return end
  Channel.join()
end

function Channel.leave()
  local name = Channel.name()
  ns.db.settings.autoJoin = false
  if Channel.id() and type(LeaveChannelByName) == "function" then pcall(LeaveChannelByName, name) end
  ns.say(ns.T("CH_LEFT", name))
  if ns.db.settings.publishTo == "addon" then ns.db.settings.publishTo = "trade" end
  ns.refresh()
end

-- New name from the options (a click: we may join it at once). Returns false if invalid.
function Channel.rename(new)
  new = ns.str(new)
  new = new and new:match("^%s*(.-)%s*$")
  if not Channel.valid(new) then ns.say(ns.T("CH_BADNAME")); return false end
  if new:lower() == Channel.name():lower() then return true end
  if Channel.id() and type(LeaveChannelByName) == "function" then pcall(LeaveChannelByName, Channel.name()) end
  ns.db.settings.channelName = new
  Channel.refused = nil
  joinAskedAt = nil
  Channel.join()
  ns.refresh()
  return true
end

-- cb(id) once we are in the channel, or cb(nil) after `timeout` seconds.
function Channel.whenJoined(cb, timeout)
  local id = Channel.id()
  if id then cb(id); return end
  local left = math.floor((timeout or 5) / 0.25)
  local function poll()
    local now = Channel.id()
    if now or Channel.refused or left <= 0 then cb(now); return end
    left = left - 1
    C_Timer.After(0.25, poll)
  end
  C_Timer.After(0.25, poll)
end

-- ---------------------------------------------------------------------------
-- Who else is in our channel: other addon users, for the sync of a newcomer who knows nobody.
-- The game's channel list (the Channels window) holds each channel's members. Its index is
-- the line in that list, not the channel's number. A line's members, and even its member
-- count, are only filled once it is selected there (after a /reload: nothing).

local MEMBERS_READ = 200

local function rosterGetter()
  local get = (C_ChatInfo and C_ChatInfo.GetChannelRosterInfo) or GetChannelRosterInfo
  return type(get) == "function" and get or nil
end

-- Our channel's line in the game's channel list, or nil.
local function displayLine()
  if type(GetNumDisplayChannels) ~= "function" or type(GetChannelDisplayInfo) ~= "function" then return nil end
  local ok, n = pcall(GetNumDisplayChannels)
  n = ok and tonumber(ns.str(n) or n) or 0
  for i = 1, n do
    local ok2, name, header = pcall(GetChannelDisplayInfo, i)
    if ok2 and not header and isOurs(name) then return i end
  end
  return nil
end

-- Read until the first empty place: the count the game gives may be missing.
local function readMembers(line, get)
  local out, me, mine = {}, ns.me(), UnitGUID and ns.str(UnitGUID("player"))
  local read = 0
  for r = 1, MEMBERS_READ do
    local ok, raw, _, _, guid = pcall(get, line, r)
    if not ok or raw == nil then break end
    read = r
    local name = ns.normName(raw)
    guid = ns.str(guid)
    if name and name ~= me and not (guid and mine and guid == mine) then out[#out + 1] = name end
  end
  ns.debug("canal: ligne", line, read, "membre(s) lus,", #out, "autre(s)")
  return out
end

-- cb(names): the other players in our channel (an empty list if we are not in it, or if
-- the game does not tell).
function Channel.members(cb)
  local get = rosterGetter()
  local line = displayLine()
  if not (get and line and Channel.id()) then
    ns.debug("canal: pas de liste des membres", get and "" or "(fonction absente)", line or "(ligne introuvable)", Channel.id() or "(pas dans le canal)")
    cb({})
    return
  end
  local first = select(2, pcall(get, line, 1))
  if first ~= nil then cb(readMembers(line, get)); return end
  -- not filled yet: selecting the line asks the server for it
  ns.debug("canal: ligne", line, "sélectionnée pour lire ses membres")
  if type(SetSelectedDisplayChannel) == "function" then pcall(SetSelectedDisplayChannel, line) end
  C_Timer.After(2, function()
    local again = displayLine()
    if again then cb(readMembers(again, get)) else cb({}) end
  end)
end

-- ---------------------------------------------------------------------------
-- What the server says about our channel

-- arguments: text (the notice kind), player, language, "N. Name", player2, flags, zone channel ID, index, base name
ns.on("CHAT_MSG_CHANNEL_NOTICE", function(kind, _, _, _, _, _, _, _, baseName)
  kind = ns.str(kind)
  if not kind or not isOurs(baseName) then return end
  if kind == "YOU_JOINED" or kind == "YOU_CHANGED" then
    Channel.refused = nil
    if joinAskedAt and GetTime() - joinAskedAt < 10 then
      joinAskedAt = nil
      ns.say(ns.T("CH_JOINED", Channel.name(), Channel.id() or 0))
    end
    ns.refresh()
  elseif REFUSALS[kind] then
    Channel.refused = kind
    ns.say(ns.T("CH_REFUSED", Channel.name(), kind))
    ns.refresh()
  end
end)

-- Someone set a password on the channel: the game's password box is closed, nothing typed.
ns.on("CHANNEL_PASSWORD_REQUEST", function(name)
  if not isOurs(name) then return end
  Channel.refused = "WRONG_PASSWORD"
  ns.say(ns.T("CH_PASSWORD", Channel.name()))
  if StaticPopup_Hide then
    pcall(StaticPopup_Hide, "CHAT_CHANNEL_PASSWORD", name)
    C_Timer.After(0, function() pcall(StaticPopup_Hide, "CHAT_CHANNEL_PASSWORD", name) end)
  end
  ns.refresh()
end)
