-- ForeverCraftOrder - Artisans: the addon's users, their professions and skill levels.
--
-- Each character keeps its own levels (ns.char.skills, [skill line] = { rank, max }), read
-- from the game's skill list at login and from the profession window when it opens.
-- They travel with the sync, by skill line ID (the same in every language):
--   M:<skills>       our own levels: to each peer our sync asks, and to whoever asks us.
--                    Empty: not listed (a buyer, or no profession read yet).
--   MR:<name>:<age>:<skills>:<name>:...   the levels of other users we know, to whoever
--                    asks us; read only from a peer our own sync asked.
--   skills = <id>.<rank>.<max>,...  in decimal; age in seconds, base 36.
-- A newer piece of news about a player replaces an older one; a relayed one never replaces
-- what the player told us later.
-- Their recipes come with the sync too (W, Crafters.lua). A player known only through
-- another one is asked for them on a click ("L", the recipe list alone).
-- Online or not: OQ asks, OA answers. A whisper to someone offline brings the server's
-- "no player named..." instead (Comm.onOffline); a whisper that left and brought nothing
-- back reached an online player (even one without the addon). Anyone whose addon message
-- reaches us is online.
local ADDON, ns = ...

local Artisans = {}
ns.Artisans = Artisans

local KEEP = 14 * 86400      -- a player not heard of for this long is forgotten
local RELAY_AGE = 7 * 86400  -- news older than this is not passed on
local RELAY_MAX = 40         -- players passed on to one asker
local MSG_MAX = 230          -- characters of a relay message (the version is added after)
local PING_GAP = 120         -- seconds before the same player is asked again
local PING_MAX = 12          -- players asked at once
local PING_WAIT = 4          -- seconds after the whisper left: no "no player named", online
local PING_TRIES = 8         -- checks while the whisper waits in the queue
local ASK_WAIT = 10          -- seconds for a recipe list asked for to start coming

-- Professions by skill line ID; the icon is the game's own.
local SKILLS = {
  [164] = { en = "Blacksmithing", fr = "Forge", icon = "Interface\\Icons\\Trade_BlackSmithing" },
  [197] = { en = "Tailoring", fr = "Couture", icon = "Interface\\Icons\\Trade_Tailoring" },
  [165] = { en = "Leatherworking", fr = "Travail du cuir", icon = "Interface\\Icons\\Trade_LeatherWorking" },
  [202] = { en = "Engineering", fr = "Ingénierie", icon = "Interface\\Icons\\Trade_Engineering" },
  [171] = { en = "Alchemy", fr = "Alchimie", icon = "Interface\\Icons\\Trade_Alchemy" },
  [333] = { en = "Enchanting", fr = "Enchantement", icon = "Interface\\Icons\\Trade_Engraving" },
  [185] = { en = "Cooking", fr = "Cuisine", icon = "Interface\\Icons\\INV_Misc_Food_15" },
  [129] = { en = "First Aid", fr = "Secourisme", icon = "Interface\\Icons\\Spell_Holy_SealOfSacrifice" },
  [186] = { en = "Mining", fr = "Minage", icon = "Interface\\Icons\\Trade_Mining", also = { "Smelting", "Fondre" } },
  [182] = { en = "Herbalism", fr = "Herboristerie", icon = "Interface\\Icons\\Spell_Nature_NatureTouchGrow" },
  [393] = { en = "Skinning", fr = "Dépeçage", icon = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01" },
  [356] = { en = "Fishing", fr = "Pêche", icon = "Interface\\Icons\\Trade_Fishing" },
}
Artisans.SKILLS = SKILLS

local function all()
  ns.db.artisans = ns.db.artisans or {}
  return ns.db.artisans
end

function Artisans.skillName(id)
  local s = SKILLS[id]
  if not s then return "?" end
  return ns.lang() == "FR" and s.fr or s.en
end

function Artisans.skillIcon(id)
  local s = SKILLS[id]
  return s and s.icon or 134400
end

-- ---------------------------------------------------------------------------
-- Our own levels

local function num(v)
  if ns.isSecret(v) then return nil end
  v = tonumber(v)
  return v and math.floor(v) or nil
end

local function validLevel(rank, max)
  return rank ~= nil and max ~= nil and rank >= 1 and max >= rank and max <= 1000
end

-- A profession's name as the game writes it (either language), to its ID.
local byName
local function idOf(name)
  name = ns.str(name)
  if not name then return nil end
  if not byName then
    byName = {}
    for id, s in pairs(SKILLS) do
      byName[s.en:lower()], byName[s.fr:lower()] = id, id
      for _, a in ipairs(s.also or {}) do byName[a:lower()] = id end
    end
  end
  return byName[name:lower()]
end
Artisans.idOf = idOf

-- The game's profession list (modern API): authoritative when it answers.
local function fromProfessions()
  if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then return nil end
  local ok, a, b, c, d, e, f = pcall(GetProfessions)
  if not ok then return nil end
  local out, any = {}, false
  for _, idx in pairs({ a, b, c, d, e, f }) do
    local ok2, name, _, rank, max, _, _, line = pcall(GetProfessionInfo, idx)
    if ok2 then
      line = num(line)
      local id = (line and SKILLS[line]) and line or idOf(name)
      rank, max = num(rank), num(max)
      if id and validLevel(rank, max) then out[id], any = { rank, max }, true end
    end
  end
  return any and out or nil
end

-- The character's skill list (classic API).
local function fromSkillLines()
  if type(GetNumSkillLines) ~= "function" or type(GetSkillLineInfo) ~= "function" then return nil end
  local ok, n = pcall(GetNumSkillLines)
  n = ok and num(n) or 0
  local out, any = {}, false
  for i = 1, math.min(n, 120) do
    local ok2, name, header, _, rank, _, _, max = pcall(GetSkillLineInfo, i)
    if ok2 and not header then
      local id = idOf(name)
      rank, max = num(rank), num(max)
      if id and validLevel(rank, max) then out[id], any = { rank, max }, true end
    end
  end
  return any and out or nil
end

function Artisans.readSkills()
  if not ns.char then return end
  local found = fromProfessions() or fromSkillLines()
  if found then ns.char.skills = found end
end

-- The open profession window: its name and level (our own window, not a linked one).
function Artisans.readWindow()
  if not ns.char or type(GetTradeSkillLine) ~= "function" then return end
  if IsTradeSkillLinked and IsTradeSkillLinked() then return end
  local ok, name, rank, max = pcall(GetTradeSkillLine)
  if not ok then return end
  local id = idOf(name)
  rank, max = num(rank), num(max)
  if id and validLevel(rank, max) then
    ns.char.skills = ns.char.skills or {}
    ns.char.skills[id] = { rank, max }
  end
end

-- ---------------------------------------------------------------------------
-- Wire format

local function encode(skills)
  local ids = {}
  for id in pairs(skills or {}) do if SKILLS[id] then ids[#ids + 1] = id end end
  table.sort(ids)
  local parts = {}
  for _, id in ipairs(ids) do parts[#parts + 1] = id .. "." .. skills[id][1] .. "." .. skills[id][2] end
  return table.concat(parts, ",")
end
Artisans.encode = encode

-- skills, or nil if anything in it is wrong ("" is valid: no profession)
local function decode(s)
  if type(s) ~= "string" then return nil end
  local out, n = {}, 0
  for part in s:gmatch("[^,]+") do
    local id, rank, max = part:match("^(%d+)%.(%d+)%.(%d+)$")
    id, rank, max = tonumber(id), tonumber(rank), tonumber(max)
    if not (id and SKILLS[id] and validLevel(rank, max)) then return nil end
    n = n + 1
    if n > 16 then return nil end
    out[id] = { rank, max }
  end
  return out
end
Artisans.decode = decode

-- What we tell others: our levels, or nothing for a buyer.
function Artisans.myProfile()
  if ns.role() == "buyer" or not ns.char then return "" end
  return encode(ns.char.skills)
end

function Artisans.sendProfile(target)
  if not ns.char then return end
  ns.Comm.send(target, "M:" .. Artisans.myProfile())
end

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function b36(n)
  n = math.max(0, math.floor(n))
  if n == 0 then return "0" end
  local s = ""
  while n > 0 do
    local d = n % 36
    s = DIGITS:sub(d + 1, d + 1) .. s
    n = (n - d) / 36
  end
  return s
end

-- The players we know, as relay messages for this asker.
function Artisans.relays(asker, now)
  now = now or ns.now()
  local list = {}
  for name, a in pairs(all()) do
    if name ~= asker and name ~= ns.me() and next(a.skills or {}) and now - (a.at or 0) <= RELAY_AGE then
      list[#list + 1] = { name = name, a = a }
    end
  end
  table.sort(list, function(x, y) return (x.a.at or 0) > (y.a.at or 0) end)
  local out, msg = {}, "MR"
  for i = 1, math.min(#list, RELAY_MAX) do
    local e = list[i]
    local add = ":" .. e.name .. ":" .. b36(now - (e.a.at or now)) .. ":" .. encode(e.a.skills)
    if #msg + #add > MSG_MAX and msg ~= "MR" then
      out[#out + 1] = msg
      msg = "MR"
    end
    if #msg + #add <= MSG_MAX then msg = msg .. add end
  end
  if msg ~= "MR" then out[#out + 1] = msg end
  return out
end

-- Answer to a sync request: our levels first, then the others' (slow lane).
function Artisans.sendTo(asker)
  Artisans.sendProfile(asker)
  for _, msg in ipairs(Artisans.relays(asker)) do ns.Comm.send(asker, msg, nil, true) end
end

ns.Comm.register("M", function(sender, f)
  local skills = decode(f[2] or "")
  if not skills then return end
  all()[sender] = { at = ns.now(), skills = skills }
  ns.refresh()
end)

ns.Comm.register("MR", function(sender, f)
  if not ns.Orders.askedBySync(sender) then return end
  local now, any = ns.now(), false
  for i = 2, #f - 2, 3 do
    local name, age, skills = ns.normName(f[i]), tonumber(f[i + 1] or "", 36), decode(f[i + 2])
    if ns.Orders.validName(name) and name ~= ns.me() and name ~= sender and age and skills and next(skills) then
      local at = now - math.max(0, age)
      local cur = all()[name]
      if now - at <= KEEP and (not cur or (cur.at or 0) < at) then
        all()[name] = { at = at, skills = skills, relay = true }
        any = true
      end
    end
  end
  if any then ns.refresh() end
end)

-- ---------------------------------------------------------------------------
-- Online or not

local online = {}   -- [name] = { state = "online"|"offline"|"asking"|nil, at = GetTime() }
local asks = {}     -- recipe lists asked for: [name] = { state = "asking"|"none"|"offline", skill, at }

local refreshAt
local function refreshSoon()
  if refreshAt then return end
  refreshAt = true
  C_Timer.After(0.5, function() refreshAt = nil; ns.refresh() end)
end

local function setState(name, state)
  local o = online[name]
  local was = o and o.state
  online[name] = { state = state, at = (o and o.at) or GetTime() }
  if state == "online" or state == "offline" then online[name].at = GetTime() end
  if state == "online" and asks[name] and asks[name].state == "offline" then asks[name] = nil end -- back: ask again
  if was ~= state and ns.db and all()[name] then refreshSoon() end
end

-- "online", "offline", "asking", or nil (not known)
function Artisans.onlineState(name)
  local o = online[name]
  return o and o.state or nil
end

-- An addon message from this player reached us.
function Artisans.heard(name) setState(name, "online") end

ns.Comm.onOffline(function(name)
  local a = asks[name]
  if a and a.state == "asking" then a.state = "offline" end
  if online[name] or (ns.db and all()[name]) then setState(name, "offline") end
end)

-- Our ping left (or not yet): once it has had the time to bring "no player named", online.
local function settle(name, askedAt, tries)
  local o = online[name]
  if not (o and o.state == "asking") then return end
  local sent = ns.Comm.lastWhisper(name)
  if sent and sent >= askedAt then
    local wait = PING_WAIT - (GetTime() - sent)
    if wait <= 0 then setState(name, "online"); return end
    C_Timer.After(wait, function() settle(name, askedAt, tries) end)
  elseif tries > 0 then
    C_Timer.After(1, function() settle(name, askedAt, tries - 1) end)
  else
    setState(name, nil)
  end
end

-- Asks these players (the first ones, not asked lately) whether they are online.
function Artisans.ping(names)
  local now, n = GetTime(), 0
  for _, name in ipairs(names) do
    if n >= PING_MAX then break end
    local o = online[name]
    if name ~= ns.me() and (not o or (o.state ~= "asking" and now - o.at > PING_GAP)) then
      n = n + 1
      online[name] = { state = "asking", at = now }
      ns.Comm.send(name, "OQ", nil, true)
      C_Timer.After(1, function() settle(name, now, PING_TRIES) end)
    end
  end
end

local lastPong = {}
ns.Comm.register("OQ", function(sender)
  if lastPong[sender] and GetTime() - lastPong[sender] < 10 then return end
  lastPong[sender] = GetTime()
  ns.Comm.send(sender, "OA")
end)
ns.Comm.register("OA", function() end) -- heard: online (see Comm.dispatch)

-- ---------------------------------------------------------------------------
-- The list

-- Every other player listed: { name, at, relay, skills }.
function Artisans.list()
  local out, now, me = {}, ns.now(), ns.me()
  if not ns.db then return out end
  for name, a in pairs(all()) do
    if name ~= me and next(a.skills or {}) and now - (a.at or 0) <= KEEP then
      out[#out + 1] = { name = name, at = a.at, relay = a.relay, skills = a.skills }
    end
  end
  return out
end

local function trim(s) return ((s or ""):lower():match("^%s*(.-)%s*$")) end

-- The profession a search names (the start of its name, in the addon's language first).
function Artisans.skillOf(text)
  text = trim(text)
  if #text < 2 then return nil end
  local first = ns.lang() == "FR" and "fr" or "en"
  for _, key in ipairs({ first, first == "fr" and "en" or "fr" }) do
    local best
    for id, s in pairs(SKILLS) do
      if s[key]:lower():sub(1, #text) == text and (not best or id < best) then best = id end
    end
    if best then return best end
  end
  return nil
end

-- The players matching a search (a player's name or a profession), sorted: by that
-- profession's level when the search names one, online ones first, then by name.
-- Returns the list and the profession searched (or nil).
function Artisans.search(text, onlyOnline)
  local q = trim(text)
  local skill = Artisans.skillOf(q)
  local out = {}
  for _, e in ipairs(Artisans.list()) do
    local ok = q == "" or (skill ~= nil and e.skills[skill] ~= nil) or e.name:lower():find(q, 1, true) ~= nil
    if ok and onlyOnline and Artisans.onlineState(e.name) ~= "online" then ok = false end
    if ok then out[#out + 1] = e end
  end
  local function rank(e) local s = skill and e.skills[skill]; return s and s[1] or 0 end
  table.sort(out, function(a, b)
    if skill and rank(a) ~= rank(b) then return rank(a) > rank(b) end
    local oa, ob = Artisans.onlineState(a.name) == "online", Artisans.onlineState(b.name) == "online"
    if oa ~= ob then return oa end
    return a.name < b.name
  end)
  return out, skill
end

-- The professions, highest level first (the one searched before the others).
function Artisans.sorted(skills, focus)
  local ids = {}
  for id in pairs(skills or {}) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b)
    if (a == focus) ~= (b == focus) then return a == focus end
    if skills[a][1] ~= skills[b][1] then return skills[a][1] > skills[b][1] end
    return a < b
  end)
  return ids
end

-- "Forge 285/300 · Minage 300/300"
function Artisans.skillsText(skills, focus)
  local parts = {}
  for _, id in ipairs(Artisans.sorted(skills, focus)) do
    local s = skills[id]
    parts[#parts + 1] = Artisans.skillName(id) .. " " .. s[1] .. "/" .. s[2]
  end
  return table.concat(parts, " · ")
end

-- ---------------------------------------------------------------------------
-- Their recipes

local GATHERING = { [182] = true, [393] = true, [356] = true } -- nothing to make

-- Whether one of these professions makes something (the others only gather).
function Artisans.crafts(skills)
  for id in pairs(skills or {}) do
    if not GATHERING[id] then return true end
  end
  return false
end

-- The first profession that makes something, in this order.
function Artisans.firstCraft(ids)
  for _, id in ipairs(ids) do
    if not GATHERING[id] then return id end
  end
  return nil
end

-- Where this player's recipe list stands: "known", "asking", "offline", "none" (asked, no
-- answer), or nil (never asked, nothing known).
function Artisans.recipeState(name)
  if ns.Crafters.count(name) > 0 then return "known" end
  local a = asks[name]
  if a then return a.state end
  if Artisans.onlineState(name) == "offline" then return "offline" end
  return nil
end

-- Asks this player for their recipe list; the catalog opens on it when it comes.
function Artisans.askRecipes(name, skill)
  local a = { state = "asking", skill = skill, at = GetTime() }
  asks[name] = a
  ns.Comm.send(name, "L")
  C_Timer.After(ASK_WAIT, function()
    if asks[name] == a and a.state == "asking" then
      a.state = "none"
      refreshSoon()
    end
  end)
  refreshSoon()
end

-- The catalog on this player's recipes; asks for them first when they are not known yet.
function Artisans.showRecipes(name, skill)
  if ns.Crafters.count(name) > 0 then
    ns.Browse.showCrafter(name, skill)
  else
    Artisans.askRecipes(name, skill)
  end
end

-- A recipe list came (Crafters.lua): if we were waiting for it, show it.
function Artisans.gotRecipes(name)
  local a = asks[name]
  asks[name] = nil
  if a and a.state == "asking" and ns.UI and ns.UI.isShown() and ns.UI.currentTab() == "artisans" then
    ns.Browse.showCrafter(name, a.skill)
  end
end

function Artisans.cleanup()
  local now = ns.now()
  for name, a in pairs(all()) do
    if now - (a.at or 0) > KEEP then all()[name] = nil end
  end
end

-- ---------------------------------------------------------------------------
-- Reading our levels: at login (the list may come a moment later), when it changes, and
-- when a profession window opens.

local pending = false
local function readSoon()
  if pending then return end
  pending = true
  C_Timer.After(1, function()
    pending = false
    Artisans.readSkills()
    ns.refresh()
  end)
end

ns.on("SKILL_LINES_CHANGED", readSoon)
ns.on("TRADE_SKILL_SHOW", function() Artisans.readWindow() end)
ns.on("TRADE_SKILL_UPDATE", function() Artisans.readWindow() end)

ns.onReady(function()
  Artisans.readSkills()
  C_Timer.After(5, readSoon)
  Artisans.cleanup()
  C_Timer.NewTicker(3600, Artisans.cleanup)
end)
