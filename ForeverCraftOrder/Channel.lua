-- ForeverCraftOrder - Channel: the addon's former chat channel, ForeverCraftOrders.
--
-- Up to 0.13 the addon joined a custom channel of its own. Whoever is first in a custom
-- channel owns it and may mute or ban the others, and no addon can stop that: the addon no
-- longer joins one (the orders travel from addon to addon, Network.lua). A player still in
-- it (the game rejoins a channel by itself at login) keeps reading the lines posted there,
-- and its members are asked by the sync, like any other player (older versions are there).
-- The options offer to leave it.
local ADDON, ns = ...

local Channel = {}
ns.Channel = Channel

function Channel.name()
  return (ns.db and ns.db.settings.channelName) or "ForeverCraftOrders"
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

-- From a click: leaves it for good.
function Channel.leave()
  local name = Channel.name()
  if Channel.id() and type(LeaveChannelByName) == "function" then pcall(LeaveChannelByName, name) end
  ns.say(ns.T("CH_LEFT", name))
  ns.refresh()
end

-- ---------------------------------------------------------------------------
-- Who else is in it: other addon users, for the sync.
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

-- cb(names): the other players in the channel (an empty list if we are not in it, or if
-- the game does not tell).
function Channel.members(cb)
  local get = rosterGetter()
  local line = displayLine()
  if not (get and line and Channel.id()) then
    cb({})
    return
  end
  local first = select(2, pcall(get, line, 1))
  if first ~= nil then cb(readMembers(line, get)); return end
  -- not filled yet: selecting the line asks the server for it
  if type(SetSelectedDisplayChannel) == "function" then pcall(SetSelectedDisplayChannel, line) end
  C_Timer.After(2, function()
    local again = displayLine()
    if again then cb(readMembers(again, get)) else cb({}) end
  end)
end
