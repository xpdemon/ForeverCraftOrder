-- ForeverCraftOrder - Crafters: who can make what, shared between the addon's users.
--
-- When a player asks us for a sync (S), our addon also sends the recipes this character
-- knows, in the slow lane of the queue (an accept never waits behind them):
--   W:1:keys   first part of the list (replaces what the asker had for us)
--   W:0:keys   next parts
-- keys: comma-separated, base 36; an item ID, or "e" + an enchant's spell ID.
-- Our own other characters count too (from the saved data).
local ADDON, ns = ...

local Crafters = {}
ns.Crafters = Crafters

local KEEP = 14 * 86400   -- a crafter not heard of for this long is forgotten
local CHUNK = 180         -- characters of keys per message

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function b36(n)
  if n == 0 then return "0" end
  local s = ""
  while n > 0 do
    local d = n % 36
    s = DIGITS:sub(d + 1, d + 1) .. s
    n = math.floor(n / 36)
  end
  return s
end

-- saved key (12345 or "e678") <-> wire key ("9ix" or "eiu")
function Crafters.encode(k)
  if type(k) == "string" then
    local n = tonumber(k:match("^e(%d+)$"))
    return n and ("e" .. b36(n)) or nil
  end
  return type(k) == "number" and b36(k) or nil
end

function Crafters.decode(s)
  if s:sub(1, 1) == "e" then
    local n = tonumber(s:sub(2), 36)
    return n and ("e" .. n) or nil
  end
  return tonumber(s, 36)
end

local function crafters()
  ns.db.crafters = ns.db.crafters or {}
  return ns.db.crafters
end

-- Every recipe this character knows, as wire keys.
local function myKeys()
  local list, seen = {}, {}
  for _, set in pairs(ns.char and ns.char.craftable or {}) do
    for k in pairs(set) do
      local w = Crafters.encode(k)
      if w and not seen[w] then
        seen[w] = true
        list[#list + 1] = w
      end
    end
  end
  table.sort(list)
  return list
end

function Crafters.sendTo(target)
  if ns.role() == "buyer" then return end -- a buyer is not listed as a crafter
  local keys = myKeys()
  if #keys == 0 then return end
  local part, len, first = {}, 0, true
  local function flush()
    ns.Comm.send(target, "W:" .. (first and "1" or "0") .. ":" .. table.concat(part, ","), nil, true)
    first, part, len = false, {}, 0
  end
  for _, k in ipairs(keys) do
    if len + #k + 1 > CHUNK then flush() end
    part[#part + 1] = k
    len = len + #k + 1
  end
  if #part > 0 then flush() end
end

ns.Comm.register("W", function(sender, f)
  local all = crafters()
  local c = all[sender]
  if f[2] == "1" or not c then
    c = { keys = {} }
    all[sender] = c
  end
  c.at = ns.now()
  for s in (f[3] or ""):gmatch("[^,]+") do
    local k = Crafters.decode(s)
    if k then c.keys[k] = true end
  end
  if ns.Browse then ns.Browse.refreshSoon() end
  if ns.Artisans then ns.Artisans.gotRecipes(sender) end
  ns.refresh() -- the offers this list backs
end)

-- "L": a player asks for our recipe list alone (to check an offer of ours).
local lastListReply = {}
ns.Comm.register("L", function(sender)
  if lastListReply[sender] and GetTime() - lastListReply[sender] < 120 then return end
  lastListReply[sender] = GetTime()
  Crafters.sendTo(sender)
end)

-- Whether this player is known to make it: true, false, or nil (no list from them yet).
function Crafters.knows(name, itemID, spellID)
  local c = ns.db and crafters()[name]
  if not c or ns.now() - (c.at or 0) > KEEP then return nil end
  local k = ns.Recipes.key(itemID, spellID)
  return k ~= nil and c.keys[k] == true
end

-- How many recipes this player is known to make (0: no list from them, or too old).
function Crafters.count(name)
  local c = ns.db and crafters()[name]
  if not c or ns.now() - (c.at or 0) > KEEP then return 0 end
  local n = 0
  for _ in pairs(c.keys) do n = n + 1 end
  return n
end

-- Names of the players known to make it: others first (newest first), then our own
-- other characters. canCraft says it for the current one.
function Crafters.who(itemID, spellID)
  local k = ns.Recipes.key(itemID, spellID)
  local out = {}
  if k == nil or not ns.db then return out end
  local now, list = ns.now(), {}
  for name, c in pairs(crafters()) do
    if c.keys[k] and now - (c.at or 0) <= KEEP and name ~= ns.me() then
      list[#list + 1] = { name = name, at = c.at or 0 }
    end
  end
  table.sort(list, function(a, b) return a.at > b.at end)
  for _, e in ipairs(list) do out[#out + 1] = e.name end
  for name, ch in pairs(ns.db.chars or {}) do
    if name ~= ns.me() then
      for _, set in pairs(ch.craftable or {}) do
        if set[k] then out[#out + 1] = name; break end
      end
    end
  end
  return out
end

function Crafters.cleanup()
  local now = ns.now()
  for name, c in pairs(crafters()) do
    if now - (c.at or 0) > KEEP then crafters()[name] = nil end
  end
end

ns.onReady(function()
  Crafters.cleanup()
  C_Timer.NewTicker(3600, Crafters.cleanup)
end)
