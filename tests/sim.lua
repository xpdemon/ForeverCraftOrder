-- Offline simulation of ForeverCraftOrder: several game clients, each with its own copy of
-- the addon, a fake network for addon whispers and a fake chat channel.
-- Run from the project root:  lua tests/sim.lua
-- UI.lua is not loaded (it needs real frames); everything else runs as in the game.

local ADDON_DIR = (arg and arg[1]) or "ForeverCraftOrder"
local FILES = { "Core.lua", "Locales.lua", "Comm.lua", "Channel.lua", "Chat.lua", "Orders.lua", "Recipes.lua",
                "Catalog.lua", "Crafters.lua", "Artisans.lua", "Network.lua", "Offers.lua" }
local UI_FILES = { "Theme.lua", "UI.lua", "Browse.lua", "Options.lua", "Setup.lua", "Minimap.lua" }

-- ---------------------------------------------------------------------------
-- world: clock, timers, network

local W = { t = 1000, server = 1800000000, timers = {}, clients = {}, mail = {}, failures = 0, checks = 0,
            kinds = {},   -- [itemID] = the item's subclass, as the client's data gives it at once
            levels = {},  -- [itemID] = the level needed to use it
            subs = {} }   -- [itemID] = its subclass ID (weapon or armor type)

local function addTimer(delay, fn, interval)
  local tm = { at = W.t + delay, fn = fn, interval = interval }
  W.timers[#W.timers + 1] = tm
  return tm
end

local function deliverAll()
  local guard = 0
  while #W.mail > 0 do
    guard = guard + 1
    assert(guard < 10000, "message storm")
    local m = table.remove(W.mail, 1)
    m()
  end
end

local function advance(dt)
  local target = W.t + dt
  while true do
    deliverAll()
    local nextTm
    for _, tm in ipairs(W.timers) do
      if not tm.cancelled and tm.at <= target and (not nextTm or tm.at < nextTm.at) then nextTm = tm end
    end
    if not nextTm then break end
    W.server = W.server + (nextTm.at - W.t)
    W.t = nextTm.at
    if nextTm.interval then nextTm.at = nextTm.at + nextTm.interval else nextTm.cancelled = true end
    nextTm.fn()
  end
  W.server = W.server + (target - W.t)
  W.t = target
  deliverAll()
end

local function fire(c, ev, ...)
  for _, f in ipairs(c.frames) do
    if f.events[ev] and f.scripts.OnEvent then f.scripts.OnEvent(f, ev, ...) end
  end
end

-- ---------------------------------------------------------------------------
-- one game client

local function itemLink(id)
  return "|cnIQ3:|Hitem:" .. id .. "::::::::60:::::::::|h[Objet " .. id .. "]|h|r"
end

local function enchantLink(id)
  return "|cffffd000|Henchant:" .. id .. "|h[Enchantement " .. id .. "]|h|r"
end

local function spellLink(id)
  return "|cff71d5ff|Hspell:" .. id .. ":0|h[Sort " .. id .. "]|h|r"
end

local function newClient(name, opts)
  opts = opts or {}
  -- Forever: no realm, "First Surname" in chat and whispers; UnitName gives the surname 2nd
  local full = opts.forever and (name .. " " .. opts.surname) or (name .. "-Realm")
  local c = { name = name, full = full, frames = {}, log = {}, filters = {}, online = true, opts = opts,
              units = {},  -- [unit] = another client: "target", "mouseover", "party1"...
              addon = opts.addon ~= false, throttleNext = 0, recipes = opts.recipes,
              channels = opts.noTrade and {} or { { id = 2, name = "Commerce - Ville" } },
              channelRefuse = opts.channelRefuse, joins = 0 }
  local env = {}
  setmetatable(env, { __index = _G })
  env._G = env
  env.print = function(...)
    local t = {}
    for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
    c.log[#c.log + 1] = table.concat(t, " ")
    if os.getenv("SIM_VERBOSE") then io.write("  [", name, "] ", c.log[#c.log], "\n") end
  end
  env.geterrorhandler = function() return function(e) error(e, 0) end end
  env.GetTime = function() return W.t end
  env.UnitClass = function() return "Classe", opts.class or "WARRIOR" end
  env.UnitLevel = function() return opts.level or 60 end
  env.GetServerTime = function() return W.server end
  env.time = function() return W.server end
  env.GetBuildInfo = function() return "1.60.1", "1", "Dec 2026", opts.forever and 16001 or 110200 end
  env.UnitName = function(unit)
    if unit and unit ~= "player" then
      local o = c.units[unit]
      if not o then return nil end
      if o.opts.forever and not o.opts.noSurname then return o.name, o.opts.surname end
      return o.name
    end
    if opts.forever and not opts.noSurname then return name, opts.surname end
    return name
  end
  env.UnitExists = function(unit) return unit == "player" or c.units[unit] ~= nil end
  env.UnitIsPlayer = function(unit) return unit == "player" or c.units[unit] ~= nil end
  env.UnitIsUnit = function(a, b) return a == b end
  env.UnitFactionGroup = function(unit)
    local o = (unit == "player") and c or c.units[unit]
    return o and (o.opts.faction or "Alliance") or nil
  end
  -- guild and friends: { { name = "Name-Realm", online = true }, ... }
  env.GetNumGuildMembers = function() return opts.guild and #opts.guild or 0 end
  env.GetGuildRosterInfo = function(i)
    local g = opts.guild[i]
    return g.name, "Membre", 2, 60, "Guerrier", "Zone", "", "", g.online
  end
  env.C_FriendList = {
    GetNumFriends = function() return opts.friends and #opts.friends or 0 end,
    GetFriendInfoByIndex = function(i) local f = opts.friends[i]; return { name = f.name, connected = f.online } end,
  }
  env.GetNumGroupMembers = function() return c.group or 0 end
  env.IsInRaid = function() return false end
  env.UnitGUID = function() return "Player-" .. c.full end
  env.GetNormalizedRealmName = function() return opts.forever and "" or "Realm" end
  env.GetRealmName = function() return opts.forever and "" or "Realm" end
  env.IsInGuild = function() return opts.guild ~= nil end
  env.GetLocale = function() return opts.locale or "frFR" end
  -- the .toc's version: nil = "@project-version@" not replaced (the sources: "dev")
  env.C_AddOns = { GetAddOnMetadata = function(_, k) if k == "Version" then return opts.version end end }
  env.GetSpellLink = function(id) return spellLink(id) end
  env.C_Spell = { GetSpellName = function(id) return "Sort " .. id end }
  -- channels: by number or by name, as the game answers
  env.GetChannelName = function(key)
    for _, ch in ipairs(c.channels) do
      if ch.id == key or (type(key) == "string" and ch.name:lower() == key:lower()) then return ch.id, ch.name end
    end
    return 0
  end
  env.C_ChatInfo_info = function(name) return { zoneChannelID = name == "Commerce - Ville" and 2 or 0 } end
  local function joinChannel(chName)
    c.joins = c.joins + 1
    addTimer(0.5, function()
      if c.channelRefuse then
        fire(c, "CHAT_MSG_CHANNEL_NOTICE", c.channelRefuse, "", "", "5. " .. chName, "", "", 0, 5, chName)
        return
      end
      if env.GetChannelName(chName) ~= 0 then return end
      c.channels[#c.channels + 1] = { id = 5, name = chName }
      fire(c, "CHAT_MSG_CHANNEL_NOTICE", "YOU_JOINED", "", "", "5. " .. chName, "", "", 0, 5, chName)
    end)
  end
  env.JoinPermanentChannel = function(chName) joinChannel(chName) end
  env.LeaveChannelByName = function(chName)
    for i, ch in ipairs(c.channels) do
      if ch.name:lower() == chName:lower() then table.remove(c.channels, i); return end
    end
  end
  -- the game's channel list (Channels window): a header line, then our channels; the line is
  -- not the channel's number, and its members are only there once the line was selected
  local function membersOf(chName)
    local list = {}
    for _, other in pairs(W.clients) do
      if other.online and other.env.GetChannelName(chName) ~= 0 then list[#list + 1] = other end
    end
    table.sort(list, function(a, b) return a.full < b.full end)
    return list
  end
  env.GetNumDisplayChannels = function() return #c.channels + 1 end
  env.GetChannelDisplayInfo = function(i)
    if i == 1 then return "Personnalisé", true, false, nil, #c.channels end
    local ch = c.channels[i - 1]
    if not ch then return nil end
    -- as in the game: the member count is only known once the line was selected
    return ch.name, false, false, ch.id, c.selectedLine == i and #membersOf(ch.name) or nil
  end
  env.SetSelectedDisplayChannel = function(i) c.selectedLine = i; c.selects = (c.selects or 0) + 1 end
  env.C_ChatInfo_roster = function(i, r)
    local ch = c.channels[i - 1]
    if c.selectedLine ~= i or not ch then return nil end
    local m = membersOf(ch.name)[r]
    if m then return m.full, r == 1, false, "Player-" .. m.full end -- the first one owns it
  end
  env.StaticPopup_Hide = function() end
  env.DEFAULT_CHAT_FRAME = {}
  env.ChatFrame_OpenChat = function(text) c.box = text end
  env.ChatFrame_AddMessageEventFilter = function(ev, fn)
    c.filters[ev] = c.filters[ev] or {}
    table.insert(c.filters[ev], fn)
  end
  env.ERR_CHAT_PLAYER_NOT_FOUND_S = "Aucun joueur nommé '%s' n'est connecté."
  env.SOUNDKIT = { READY_CHECK = 1, TELL_MESSAGE = 2 }
  env.PlaySound = function() c.sounds = (c.sounds or 0) + 1 end
  env.Enum = { SendAddonMessageResult = { Success = 0, InvalidPrefix = 1, InvalidMessage = 2,
    AddonMessageThrottle = 3, InvalidChatType = 4, NotInGroup = 5, TargetRequired = 6,
    InvalidChannel = 7, ChannelThrottle = 8, GeneralError = 9 } }
  env.C_Timer = {
    After = function(d, fn) addTimer(d, fn) end,
    NewTicker = function(d, fn)
      local tm = addTimer(d, fn, d)
      return { Cancel = function() tm.cancelled = true end }
    end,
  }
  env.C_Item = {
    GetItemInfo = function(id) return "Objet " .. id, itemLink(id), 1, 1, W.levels[id] or 0 end,
    GetItemIconByID = function() return 1 end,
    DoesItemExistByID = function() return true end,
    GetItemInfoInstant = function(id)
      local kind = W.kinds[id]
      if type(kind) == "table" then return id, "Armure", kind[1], kind[2], 1, 4, W.subs[id] or 0 end -- { subclass, slot }
      if kind then return id, "Arme", kind, "INVTYPE_WEAPON", 1, 2, W.subs[id] or 0 end
    end,
  }
  env.C_ChatInfo = {
    GetChannelInfoFromIdentifier = function(n) return env.C_ChatInfo_info(n) end,
    GetChannelRosterInfo = function(i, r) return env.C_ChatInfo_roster(i, r) end,
    RegisterAddonMessagePrefix = function(p) c.prefix = p end,
    SendAddonMessage = function(prefix, msg, kind, target)
      assert(kind == "WHISPER", "only whispers are allowed, got " .. tostring(kind))
      assert(#msg <= 255, "message too long")
      if c.throttleNext > 0 then c.throttleNext = c.throttleNext - 1; return 3 end
      c.sent = (c.sent or 0) + 1
      local to = W.clients[target]
      if not to then -- as in the game: a name in any case
        for k, v in pairs(W.clients) do if k:lower() == tostring(target):lower() then to = v end end
      end
      W.mail[#W.mail + 1] = function()
        if to and to.online then
          if to.addon and to.prefix == prefix then fire(to, "CHAT_MSG_ADDON", prefix, msg, "WHISPER", c.full) end
        else
          local line = env.ERR_CHAT_PLAYER_NOT_FOUND_S:format(target)
          local hidden = false
          for _, f in ipairs(c.filters.CHAT_MSG_SYSTEM or {}) do
            if f(nil, "CHAT_MSG_SYSTEM", line) then hidden = true end
          end
          c.hiddenSystem = (c.hiddenSystem or 0) + (hidden and 1 or 0)
          fire(c, "CHAT_MSG_SYSTEM", line)
        end
      end
      return 0
    end,
  }
  if c.recipes then
    env.C_TradeSkillUI = {
      GetAllRecipeIDs = function() local t = {} for i = 1, #c.recipes do t[i] = 100 + i end return t end,
      GetRecipeInfo = function(rid) return { learned = true } end,
      GetRecipeSchematic = function(rid) return { outputItemID = c.recipes[rid - 100] } end,
      GetBaseProfessionInfo = function() return { professionName = "Forge" } end,
    }
  end
  -- frames answer every method (unknown ones do nothing), enough to build the UI
  local function permissive()
    local f = { events = {}, scripts = {} }
    function f:RegisterEvent(ev) self.events[ev] = true end
    function f:SetScript(k, fn) self.scripts[k] = fn end
    function f:IsShown() return true end
    function f:GetText() return rawget(self, "text") or "" end
    function f:SetText(t)
      assert(t == nil or type(t) == "string" or type(t) == "number", "SetText: " .. type(t))
      self.text = t
      self.cursor = t and #tostring(t) or 0 -- as in the game: the cursor ends after the text
    end
    function f:SetCursorPosition(p) self.cursor = p end
    function f:GetChecked() return false end
    function f:HasFocus() return false end
    function f:SetShown(v) self.shown = v and true or false end
    function f:SetPoint(_, _, _, x, y) self.x, self.y = x, y end
    function f:CreateTexture() return permissive() end
    -- secure buttons keep their attributes; every frame has a place on screen
    function f:SetAttribute(k, v) self.attrs = rawget(self, "attrs") or {}; self.attrs[k] = v end
    function f:GetScript(k) return self.scripts[k] end
    function f:GetLeft() return 10 end
    function f:GetRight() return 600 end
    function f:GetTop() return 400 end
    function f:GetBottom() return 352 end
    function f:GetEffectiveScale() return 1 end
    function f:GetFrameLevel() return 5 end
    function f:CreateFontString() return permissive() end
    c.frames[#c.frames + 1] = f
    return setmetatable(f, { __index = function() return function() end end })
  end
  -- Forever: the modern API is there but empty; the classic window holds the recipes
  if opts.classicRecipes then
    -- the window's lines: a collapsed category hides its recipes, as in the game
    local function visible()
      local out, hidden = {}, false
      for _, r in ipairs(opts.classicRecipes) do
        if r.kind == "header" then out[#out + 1] = r; hidden = r.collapsed
        elseif not hidden then out[#out + 1] = r end
      end
      return out
    end
    c.expandCalls = 0
    env.C_TradeSkillUI = { GetAllRecipeIDs = function() return {} end, GetRecipeInfo = function() return nil end }
    env.GetNumTradeSkills = function() return #visible() end
    env.GetTradeSkillInfo = function(i)
      local r = visible()[i]
      local expanded
      if r.kind == "header" then expanded = not r.collapsed end
      return r.name, r.kind, 0, expanded
    end
    env.GetTradeSkillItemLink = function(i)
      local r = visible()[i]
      if r.enchant then return enchantLink(r.enchant) end
      return r.item and itemLink(r.item) or nil
    end
    env.GetTradeSkillLine = function() return opts.profession or "Forge", 75, 150 end
    -- seconds before a recipe can be made again (transmutes), nil when ready
    env.GetTradeSkillCooldown = function(i)
      local r = visible()[i]
      return r and r.cd
    end
    -- the reagents of a line (only listed for the tests that need them)
    env.GetTradeSkillReagentItemLink = function(i, j)
      local r = visible()[i]
      return r and r.reagents and r.reagents[j] and itemLink(r.reagents[j]) or nil
    end
    -- the game sends an update event at once: the addon must not read again in a loop
    env.ExpandTradeSkillSubClass = function(i)
      c.expandCalls = c.expandCalls + 1
      if i == 0 then
        for _, r in ipairs(opts.classicRecipes) do r.collapsed = nil end
      else
        visible()[i].collapsed = nil
      end
      fire(c, "TRADE_SKILL_UPDATE")
    end
    env.CollapseTradeSkillSubClass = function(i)
      visible()[i].collapsed = true
      fire(c, "TRADE_SKILL_UPDATE")
    end
    -- the window itself: open or not, the recipe chosen in it, the count to make
    env.TradeSkillFrame = { shown = false, IsShown = function(self) return self.shown end }
    env.TradeSkillFrame_SetSelection = function(i) c.selected = visible()[i] end
    env.TradeSkillFrame_Update = function() end
    env.TradeSkillInputBox = { SetNumber = function(_, n) c.makeCount = n end }
    env.GetSpellInfo = function(id) return ({ [2575] = "Minage", [2656] = "Fondre" })[id] end
  end
  env.CreateFrame = function(_, _, _, template)
    local f = permissive()
    f.template = template
    return f
  end
  env.UIParent, env.UISpecialFrames, env.GameTooltip = permissive(), {}, permissive()
  env.hooksecurefunc = function() end
  -- a round minimap 140 px wide, centred at (500, 400); the cursor is moved by the tests
  env.Minimap = setmetatable({
    GetWidth = function() return 140 end, GetHeight = function() return 140 end,
    GetCenter = function() return 500, 400 end, GetEffectiveScale = function() return 1 end,
  }, { __index = function() return function() end end })
  c.cursor = { 500, 400 }
  env.GetCursorPosition = function() return c.cursor[1], c.cursor[2] end
  env.SlashCmdList = {}
  c.env = env

  local ns = {}
  local files = { unpack(FILES) }
  if opts.ui then for _, f in ipairs(UI_FILES) do files[#files + 1] = f end end
  for _, file in ipairs(files) do
    local chunk = assert(loadfile(ADDON_DIR .. "/" .. file))
    setfenv(chunk, env)
    chunk("ForeverCraftOrder", ns)
  end
  c.ns = ns
  W.clients[c.full] = c
  if opts.db then env.ForeverCraftOrderDB = opts.db end
  fire(c, "ADDON_LOADED", "ForeverCraftOrder")
  fire(c, "PLAYER_LOGIN")
  return c
end

-- The player presses Enter on what the addon put in the chat box: everyone in the channel
-- (the sender too) receives the line.
-- Only the players in that channel (by name) receive the line.
local function pressEnter(c, wantChannel)
  local text = assert(c.box, c.name .. " has nothing in the chat box")
  c.box = nil
  local chan, line = text:match("^/(%d+) (.*)$")
  local _, chName = c.env.GetChannelName(tonumber(chan))
  assert(type(chName) == "string", "line sent to a channel " .. c.name .. " is not in: " .. text)
  assert(not wantChannel or chName == wantChannel, "line went to " .. chName .. ", expected " .. tostring(wantChannel))
  for _, other in pairs(W.clients) do
    if other.online and other.env.GetChannelName(chName) ~= 0 then
      -- text, sender, language, "N. name", sender2, flags, zone ID, number, base name, language ID, line ID, GUID
      fire(other, "CHAT_MSG_CHANNEL", line, c.full, "", tostring(chan) .. ". " .. chName, "", "", 0, tonumber(chan), chName, 0, 1, "Player-" .. c.full)
    end
  end
  deliverAll()
  return chName
end

local function lastLog(c, back) return c.log[#c.log - (back or 1) + 1] or "" end

-- ---------------------------------------------------------------------------
-- checks

local function check(cond, label)
  W.checks = W.checks + 1
  if cond then
    io.write("  ok   ", label, "\n")
  else
    W.failures = W.failures + 1
    io.write("  FAIL ", label, "\n")
  end
end

local function section(s) io.write("\n", s, "\n") end

local function boardOf(c) return c.ns.Orders.board() end
local function onlyOrder(c) return boardOf(c)[1] end

-- ---------------------------------------------------------------------------

section("Ligne de chat : format et lecture")
do
  local c = newClient("Parser")
  local Chat = c.ns.Chat
  local o = { id = "k3p9", itemID = 2000, link = itemLink(2000), qty = 2, mats = 1, tip = 5 }
  local line = Chat.line(o)
  check(#line < 255, "la ligne tient dans un message de chat (" .. #line .. " car.)")
  local p = Chat.parse(line)
  check(p and p.id == "k3p9" and p.itemID == 2000 and p.qty == 2 and p.mats == 1 and p.tip == 5, "relue à l'identique")
  check(p and p.link == itemLink(2000), "le lien d'objet est récupéré (format |cnIQ)")
  local old = "|cff1eff00|Hitem:3000::::::::60:::::::::|h[Vieux]|h|r"
  local p2 = Chat.parse("Cherche artisan : " .. old .. " <FCO:ab12:1:0:0>")
  check(p2 and p2.link == old and p2.itemID == 3000, "lien au format |cff accepté")
  check(Chat.parse("Cherche " .. old .. " <FCO:ab12:0:0:0>") == nil, "quantité 0 refusée")
  check(Chat.parse("Cherche " .. old .. " <FCO:ab12:1:3:0>") == nil, "mode de compos inconnu refusé")
  check(Chat.parse("Cherche artisan <FCO:ab12:1:0:0>") == nil, "ligne sans objet ignorée")
  check(Chat.parse("Bonjour tout le monde") == nil, "ligne ordinaire ignorée")
  check(line:find("^Cherche artisan : ") and line:find(" x2, compos fournies, pourboire 5 po <FCO:k3p9:2:1:5>$"), "message par défaut inchangé")

  -- the player's own wording
  c.ns.db.settings.lineTemplate = "WTB craft {objet} {qte} - {compos} - tip {pourboire} !"
  line = Chat.line(o)
  check(line == "WTB craft " .. itemLink(2000) .. " x2 - compos fournies - tip 5 po ! <FCO:k3p9:2:1:5>", "message personnalisé, code ajouté à la fin")
  p = Chat.parse(line)
  check(p and p.id == "k3p9" and p.itemID == 2000 and p.qty == 2, "message personnalisé relu par l'addon")
  c.ns.db.settings.lineTemplate = "LF {item}{qty}, {mats}, {tip}"
  check(Chat.line(o):find("^LF |c") ~= nil, "noms anglais des champs acceptés")
  local t, err = Chat.cleanTemplate("Cherche un artisan svp")
  check(t == nil and err == "O_TPL_NEED_ITEM", "sans {objet} : refusé")
  c.ns.db.settings.lineTemplate = "Cherche un artisan svp"
  check(Chat.line(o):find("^Cherche artisan : ") ~= nil, "message sans {objet} : le message par défaut est utilisé")
  t = Chat.cleanTemplate("{objet} |cffff0000rouge|r <FCO:zz99:1:0:0> |Hitem:1|h[x]|h")
  check(t and not t:find("|", 1, true) and not t:find("<FCO", 1, true), "codes et faux tag retirés du message")
  c.ns.db.settings.lineTemplate = "{objet} " .. string.rep("a", 140)
  local long = { id = "k3p9", itemID = 2000, link = itemLink(2000) .. string.rep("b", 120), qty = 2, mats = 1, tip = 5 }
  check(#Chat.line(long) <= 255 and Chat.line(long):find("^Cherche artisan") ~= nil, "message trop long : le message par défaut est utilisé")
  c.ns.db.settings.lineTemplate = nil
  c.online = false
end

section("Publication, acceptation, premier arrivé")
local alice = newClient("Alice")
local bob = newClient("Bob", { recipes = { 2000, 2001 } })
local carol = newClient("Carol")
do
  -- Bob opens his profession window once
  fire(bob, "TRADE_SKILL_SHOW")
  advance(1)
  check(bob.ns.Recipes.canCraft(2000) == true and bob.ns.Recipes.canCraft(9999) == false, "Bob : recettes lues")
  check(carol.ns.Recipes.canCraft(2000) == nil, "Carol : métier jamais ouvert = inconnu")

  local o = alice.ns.Orders.create(2000, itemLink(2000), 2, 1, 5)
  check(o and o.status == "open" and o.postedAt, "commande ouverte dès sa création, sans attendre le chat")
  advance(0.1)
  check(alice.box and alice.box:find("^/2 Cherche artisan"), "l'annonce pour Commerce attend dans la barre de chat")
  check(#boardOf(bob) == 0, "Alice ne connaît encore personne : rien n'arrive avant Entrée")
  pressEnter(alice)
  check(o.status == "open" and o.postedAt, "l'écho de la ligne la garde ouverte")
  check(#boardOf(bob) == 1 and #boardOf(carol) == 1, "Bob et Carol voient la commande")
  check(lastLog(bob):find("Nouvelle commande que tu peux réaliser", 1, true), "Bob est prévenu (il sait la faire)")
  check(not lastLog(carol):find("Nouvelle commande", 1, true), "Carol n'est pas prévenue")

  local k = alice.full .. "#" .. o.id
  bob.ns.Orders.accept(k)
  carol.ns.Orders.accept(k)
  advance(0.5)
  check(o.status == "taken" and o.taker == bob.full, "Alice : prise par Bob, le premier")
  check(#bob.ns.Orders.jobs() == 1, "Bob la retrouve dans Mes travaux")
  check(#boardOf(carol) == 0 and lastLog(carol):find("déjà prise", 1, true), "Carol reçoit un refus : déjà prise")
  check(lastLog(alice):find("Bob accepte", 1, true), "Alice est prévenue")

  bob.ns.Orders.release(k)
  advance(0.5)
  check(o.status == "open" and o.taker == nil, "Bob abandonne : la commande est rouverte")
  check(#bob.ns.Orders.jobs() == 0, "Bob n'a plus de travail")

  pressEnter((function() alice.ns.Orders.republish(o.id); advance(0.1); return alice end)())
  check(#boardOf(carol) == 1, "republiée : Carol la revoit malgré son refus précédent")
  bob.ns.Orders.accept(k)
  advance(0.5)
  check(o.status == "taken", "Bob la reprend")
  alice.ns.Orders.complete(o.id)
  advance(0.5)
  check(alice.ns.Orders.activeOwnCount() == 0, "Alice la marque terminée")
  check(#bob.ns.Orders.jobs() == 0 and lastLog(bob):find("terminée", 1, true), "Bob est prévenu, la commande disparaît")
end

section("Travaux : l'artisan marque la commande honorée")
do
  local cli = newClient("Cliente")
  local art = newClient("Artisan", { recipes = { 2000, 2001 } })
  local intrus = newClient("Intrus")
  fire(art, "TRADE_SKILL_SHOW"); advance(1)
  local function post(itemID)
    local o = cli.ns.Orders.create(itemID, itemLink(itemID), 1, 0, 3)
    advance(0.1); pressEnter(cli)
    local k = cli.full .. "#" .. o.id
    art.ns.Orders.accept(k)
    advance(0.5)
    return o, k
  end
  local o, k = post(2000)
  check(o.status == "taken" and #art.ns.Orders.jobs() == 1, "l'artisan a la commande dans ses travaux")
  art.ns.Orders.honor(k)
  advance(0.5)
  check(#art.ns.Orders.jobs() == 0 and lastLog(art):find("honorée", 1, true), "artisan : honorée, le travail disparaît")
  check(cli.ns.Orders.own()[o.id] == nil and lastLog(cli):find("a honoré ta commande", 1, true),
    "client : sa commande est close, il est prévenu")
  -- the owner went offline before the click: nobody told, the job comes back
  local o2, k2 = post(2001)
  cli.online = false
  art.ns.Orders.honor(k2)
  advance(1)
  check(#art.ns.Orders.jobs() == 1 and lastLog(art):find("pas connecté", 1, true), "client hors ligne : le travail revient")
  cli.online = true
  art.ns.Orders.honor(k2)
  advance(11)
  check(#art.ns.Orders.jobs() == 0 and cli.ns.Orders.own()[o2.id] == nil, "de retour en ligne : honorée")
  -- only the crafter who has it may close it
  local o3 = post(2000)
  intrus.ns.Comm.send(cli.full, "H:" .. o3.id)
  advance(0.5)
  check(o3.status == "taken" and o3.taker == art.full, "un autre joueur ne peut pas la clore")
  for _, c in ipairs({ cli, art, intrus }) do c.online = false end
end

section("Travaux : un clic ouvre la recette dans la fenêtre de métier")
do
  local recipes = {
    { name = "Matériaux", kind = "header" },
    { name = "Barre de bronze", kind = "easy", item = 2841 },
    { name = "Armes", kind = "header" },
    { name = "Hache", kind = "optimal", item = 2847 },
  }
  local smith = newClient("Forgeron", { ui = true, classicRecipes = recipes })
  local R = smith.ns.Recipes
  check(R.showRecipe(2847, nil, 1) == nil and lastLog(smith):find("ne connais pas", 1, true),
    "métier jamais lu : rien à lancer, il est dit pourquoi")
  smith.env.TradeSkillFrame.shown = true
  fire(smith, "TRADE_SKILL_SHOW"); advance(1)
  smith.env.TradeSkillFrame.shown = false
  recipes[3].collapsed = true
  check(R.professionOf(2847) == "Forge", "la recette est de la Forge")
  -- window closed: the click casts Forge, the recipe is chosen once the window is there
  check(R.showRecipe(2847, nil, 3) == "Forge", "fenêtre fermée : le clic lance le sort Forge")
  check(smith.selected == nil, "rien de choisi avant la fenêtre")
  smith.env.TradeSkillFrame.shown = true
  fire(smith, "TRADE_SKILL_SHOW"); advance(1)
  check(smith.selected and smith.selected.item == 2847 and smith.makeCount == 3,
    "fenêtre ouverte : la hache est choisie (catégorie repliée dépliée), 3 à faire")
  -- window already open on Forge: nothing cast, chosen at once
  smith.selected = nil
  check(R.showRecipe(2841, nil, 1) == nil and smith.selected and smith.selected.item == 2841,
    "fenêtre déjà ouverte : choisie tout de suite, rien à lancer")
  check(R.showRecipe(9999, nil, 1) == nil and lastLog(smith):find("ne connais pas", 1, true), "recette inconnue : dit")
  -- asked, but the window never came: nothing chosen later by surprise
  smith.env.TradeSkillFrame.shown = false
  smith.selected = nil
  R.showRecipe(2841, nil, 1)
  advance(10)
  smith.env.TradeSkillFrame.shown = true
  fire(smith, "TRADE_SKILL_SHOW"); advance(1)
  check(smith.selected == nil, "fenêtre ouverte bien plus tard : pas de choix surprise")
  -- Mining's window opens with Smelting
  check(R.openSpell("Minage") == "Fondre" and R.openSpell("Forge") == "Forge", "Minage s'ouvre avec Fondre")

  -- in the window: a job, the secure button over it
  local o = alice.ns.Orders.create(2847, itemLink(2847), 2, 0, 0)
  advance(0.1); pressEnter(alice)
  smith.ns.Orders.accept(alice.full .. "#" .. o.id)
  advance(0.5)
  smith.env.TradeSkillFrame.shown = false
  local ok, err = pcall(smith.ns.UI.show, "jobs")
  check(ok, "onglet Mes travaux" .. (ok and "" or (" : " .. tostring(err))))
  local row
  for _, f in ipairs(smith.frames) do
    if f.scripts.OnEnter and f.scripts.OnMouseUp and rawget(f, "job") then row = f end
  end
  check(row ~= nil and row.job.itemID == 2847, "la ligne du travail porte sa commande")
  for _, b in ipairs(row.buttons) do b.GetLeft = function() return 400 end end
  ok, err = pcall(row.scripts.OnEnter, row)
  local opener
  for _, f in ipairs(smith.frames) do if f.template == "SecureActionButtonTemplate" then opener = f end end
  check(ok and opener and opener.row == row, "survol : le bouton sécurisé se pose sur la ligne" .. (ok and "" or (" : " .. tostring(err))))
  opener.scripts.PreClick(opener, "LeftButton", false)
  check(opener.attrs.type == "spell" and opener.attrs.spell == "Forge", "clic : il lance Forge")
  opener.scripts.PostClick(opener, "LeftButton", false)
  check(opener.attrs.type == nil, "après le clic : plus rien à lancer (pas de second lancer)")
  smith.env.TradeSkillFrame.shown = true
  fire(smith, "TRADE_SKILL_SHOW"); advance(1)
  check(smith.selected and smith.selected.item == 2847 and smith.makeCount == 2, "puis la recette est choisie, 2 à faire")
  opener.scripts.PreClick(opener, "LeftButton", false)
  check(opener.attrs.type == nil, "fenêtre déjà ouverte : le clic ne lance rien (elle se refermerait)")
  smith.online = false
end

section("Usurpation : seules les réponses du propriétaire comptent")
do
  local o = alice.ns.Orders.create(2001, itemLink(2001), 1, 0, 0)
  advance(0.1); pressEnter(alice)
  local mallory = newClient("Mallory")
  local k = alice.full .. "#" .. o.id
  carol.ns.Orders.accept(k)
  -- Mallory pretends to be the owner and confirms to Bob / cancels for Carol
  mallory.ns.Comm.send(bob.full, "K:" .. o.id)
  advance(0.5)
  check(#bob.ns.Orders.jobs() == 0, "un faux K d'un tiers n'attribue rien")
  mallory.ns.Comm.send(carol.full, "X:" .. o.id)
  advance(0.5)
  check(#carol.ns.Orders.jobs() == 1, "un faux X d'un tiers n'annule rien")
  alice.ns.Orders.cancel(o.id)
  advance(0.5)
  check(#carol.ns.Orders.jobs() == 0 and lastLog(carol):find("annulé", 1, true), "le vrai X d'Alice annule chez Carol")
  mallory.online = false
end

section("Synchronisation à la connexion")
local dave
do
  local o = alice.ns.Orders.create(2000, itemLink(2000), 3, 2, 10)
  advance(0.1); pressEnter(alice)
  -- Dave was offline during the post; he knows Bob from an earlier session
  dave = newClient("Dave", { db = { peers = { ["Bob-Realm"] = W.server - 3600 } } })
  check(#boardOf(dave) == 0, "Dave arrive : liste vide")
  advance(25)  -- the login sync runs after 20 s
  local s = onlyOrder(dave)
  check(s and s.owner == alice.full and (s.via == "sync" or s.via == "push") and s.qty == 3 and s.tip == 10,
    "Dave reçoit la commande d'Alice (Bob la relaie, et lui présente Alice)")
  check(s and s.link == itemLink(2000), "le lien est reconstruit depuis l'ID")
  dave.ns.Orders.accept(alice.full .. "#" .. o.id)
  advance(0.5)
  check(o.status == "taken" and o.taker == dave.full, "Dave peut l'accepter : Alice confirme")
  check(dave.ns.db.peers[alice.full] ~= nil, "Alice devient un pair de Dave")
  local before = bob.sent or 0
  dave.ns.Orders.requestSync(true)
  advance(1)
  check((bob.sent or 0) == before, "Bob ne répond pas deux fois de suite au même joueur (anti-flood)")
  alice.ns.Orders.cancel(o.id)
  advance(0.5)
end

section("Synchronisation : un joueur resté dans l'ancien canal y trouve les autres")
do
  -- in the channel: a veteran with an order, a player without the addon, a quiet addon user
  local vet = newClient("Veteran", { noTrade = true, db = { chars = { ["Veteran-Realm"] = { orders = {
    vv11 = { id = "vv11", owner = "Veteran-Realm", itemID = 2841, link = itemLink(2841), qty = 2, mats = 0, tip = 4,
      status = "open", createdAt = W.server, postedAt = W.server } } } } } })
  local mute = newClient("Muet", { noTrade = true, addon = false })
  local quiet = newClient("Discret", { noTrade = true })
  local newb = newClient("Nouveau", { noTrade = true })
  -- the game rejoins them by themselves: the addon no longer joins any channel
  for _, c in ipairs({ vet, mute, quiet, newb }) do c.channels[#c.channels + 1] = { id = 5, name = "ForeverCraftOrders" } end
  advance(1)
  check(newb.ns.Channel.id() ~= nil and next(newb.ns.db.peers) == nil, "le nouveau est dans le canal et ne connaît personne")
  local got
  newb.ns.Channel.members(function(names) got = names end)
  advance(3)
  local seenMute, seenSelf = false, false
  for _, n in ipairs(got or {}) do
    if n == mute.full then seenMute = true end
    if n == newb.full then seenSelf = true end
  end
  check(got and #got == 3 and seenMute and not seenSelf, "membres du canal : les 3 autres, pas soi-même")
  check((newb.selects or 0) == 1, "la ligne du canal est sélectionnée pour que le jeu remplisse ses membres")

  newb.ns.Orders.requestSync(true)
  advance(15)
  local s = newb.ns.db.seen[vet.full .. "#vv11"]
  check(s and (s.via == "sync" or s.via == "push") and s.qty == 2 and s.tip == 4, "synchro : la commande du vétéran arrive via le canal")
  check(newb.ns.db.peers[vet.full] and newb.ns.db.peers[quiet.full], "le vétéran et l'utilisateur discret deviennent des contacts")
  check(not newb.ns.db.peers[mute.full], "le joueur sans l'addon n'en devient pas un")
  check(vet.ns.db.peers[newb.full] ~= nil, "le vétéran connaît maintenant le nouveau")
  check(table.concat(newb.log, " "):find("dont 3 trouvé(s) dans l'ancien canal", 1, true) ~= nil, "message : joueurs trouvés dans l'ancien canal")

  -- the channel holds only players without the addon: their silence frees the places
  local alone = newClient("Seul", { noTrade = true })
  local mutes = {}
  for i = 1, 10 do
    mutes[i] = newClient("Sourd" .. i, { noTrade = true, addon = false })
    mutes[i].channels[#mutes[i].channels + 1] = { id = 5, name = "ForeverCraftOrdersX" }
  end
  alone.ns.db.settings.channelName = "ForeverCraftOrdersX"
  alone.channels[#alone.channels + 1] = { id = 5, name = "ForeverCraftOrdersX" }
  advance(60) -- the login sync is over
  local before = alone.sent or 0
  alone.ns.Orders.requestSync(true)
  advance(40)
  check((alone.sent or 0) - before == 10, "10 membres sans l'addon : tous demandés, les silencieux laissent la place (" .. ((alone.sent or 0) - before) .. ")")
  check(next(alone.ns.db.peers) == nil, "aucun d'eux ne devient un contact")
  for _, c in ipairs(mutes) do c.online = false end
  for _, c in ipairs({ vet, mute, quiet, newb, alone }) do c.online = false end
end

section("Synchronisation : joueurs absents et nouveaux contacts")
do
  local o = alice.ns.Orders.create(2000, itemLink(2000), 2, 0, 5)
  advance(0.1); pressEnter(alice)
  -- the five peers Eve saw last are offline now; Bob, seen before them, is online
  local peers = { [bob.full] = W.server - 7200 }
  local gone = {}
  for i = 1, 5 do
    gone[i] = newClient("Absent" .. i, { noTrade = true })
    gone[i].online = false
    peers[gone[i].full] = W.server - 60 * i
  end
  local eve = newClient("Eve", { db = { peers = peers } })
  advance(25)
  local s = onlyOrder(eve)
  check(s and s.owner == alice.full and (s.via == "sync" or s.via == "push"), "5 contacts hors ligne : Eve passe au suivant et reçoit la commande via Bob")
  check((eve.hiddenSystem or 0) >= 5,"les « joueur introuvable » de la synchro restent cachés")

  -- Finn knows only Gus, who has seen no order but knows Bob: Gus names him, Finn asks Bob
  local gus = newClient("Gus", { noTrade = true, db = { peers = { [bob.full] = W.server - 300 } } })
  local finn = newClient("Finn", { db = { peers = { [gus.full] = W.server - 100 } } })
  advance(25)
  s = onlyOrder(finn)
  check(s and s.owner == alice.full, "Finn ne connaît que Gus : Gus lui présente Bob, qui relaie la commande")
  check(finn.ns.db.peers[bob.full] ~= nil, "Bob entre dans les contacts de Finn")
  check(finn.ns.db.peers[gus.full] ~= nil and not finn.ns.db.peers[finn.full], "Finn ne s'ajoute pas lui-même")

  -- a list nobody asked for is ignored, and so is a name seen too long ago
  finn.ns.Comm.dispatch("Inconnu-Realm", "U:Faux-Realm:" .. W.server)
  check(not finn.ns.db.peers["Faux-Realm"], "une liste de contacts non demandée est ignorée")
  local g = gus.ns.Orders.gossip("Personne-Realm")
  local names = 0
  for _ in (g or ""):gmatch(":[^:]+:%d+") do names = names + 1 end
  check(g and g:sub(1, 2) == "U:" and #g <= 200 and names >= 1 and names <= 4 and not g:find("Personne", 1, true),
    "la liste envoyée tient dans un message (4 noms au plus, sans le demandeur)")
  gus.ns.db.peers["Vieux-Realm"] = W.server - 8 * 86400
  g = gus.ns.Orders.gossip("Personne-Realm")
  check(g and not g:find("Vieux", 1, true), "un contact trop ancien n'est pas transmis")

  -- the "still open" answer (P) keeps working next to the contact lists (U)
  local k = alice.full .. "#" .. o.id
  finn.ns.db.seen[k].checkedAt = nil
  finn.ns.Comm.dispatch(alice.full, "P:" .. o.id)
  check(finn.ns.db.seen[k].checkedAt ~= nil, "la réponse « toujours ouverte » (P) est toujours lue")

  for _, c in ipairs({ eve, gus, finn }) do c.online = false end
  alice.ns.Orders.cancel(o.id)
  advance(0.5)
end

section("Synchronisation complète, format compact")
do
  local O = bob.ns.Orders
  -- packing: an item, an enchant, provided reagents, survive the trip
  local now = W.server
  local p, at = O.unpack(O.pack({ id = "ab12", itemID = 12345, qty = 200, mats = 2, tip = 100000, postedAt = now - 3599, provided = 5 }, now), now)
  check(p and p.id == "ab12" and p.itemID == 12345 and p.qty == 200 and p.mats == 2 and p.tip == 100000
    and p.provided == 5 and at == now - 3599, "compact : un objet fait l'aller-retour sans perte")
  p = O.unpack(O.pack({ id = "x9", spellID = 7418, qty = 1, mats = 0, tip = 0, postedAt = now }, now), now)
  check(p and p.spellID == 7418 and p.itemID == nil and p.provided == nil, "compact : un enchantement aussi")
  check(#O.pack({ id = "ab12cd34", itemID = 217287, qty = 200, mats = 2, tip = 100000, postedAt = now - 14400, provided = 255 }, now) <= 30,
    "compact : une commande tient en 30 caractères au plus")

  -- Bob knows 40 orders from 8 players; Hugo, who knows only Bob, gets them all
  for i = 1, 40 do
    local owner = ("Client%02d Nom"):format(i % 8)
    O.onSeen(owner, { id = "c" .. i, itemID = 2000 + i, qty = 1 + i % 5, mats = i % 3, tip = i, provided = (i % 3 == 2) and 1 or nil },
      "sync", W.server - i * 30)
  end
  local list = O.shareable("Personne-Realm", 300)
  local batches = O.batches(list, W.server)
  local longest = 0
  for _, m in ipairs(batches) do longest = math.max(longest, #m) end
  check(#list >= 40 and #batches <= 6 and longest <= 230, ("40 commandes et plus en %d messages de %d caractères au plus"):format(#batches, longest))

  local before = bob.sent or 0
  local hugo = newClient("Hugo", { noTrade = true, db = { peers = { [bob.full] = W.server - 10 } } })
  advance(25)
  local got = 0
  for _, s in pairs(hugo.ns.db.seen) do if s.owner:find("^Client") and s.via == "sync" then got = got + 1 end end
  check(got == 40, ("Hugo reçoit les 40 commandes connues de Bob (%d)"):format(got))
  local s = hugo.ns.db.seen[hugo.ns.normName("Client03 Nom") .. "#c11"]
  local want = W.server - 25 - 330 -- in whole seconds on the wire, as GetServerTime gives them
  check(s and s.qty == 2 and s.mats == 2 and s.tip == 11 and math.abs(s.postedAt - want) <= 1 and s.link == itemLink(2011),
    "les champs et l'heure de publication sont retrouvés")
  check((bob.sent or 0) - before <= 8, ("Bob n'envoie que %d messages"):format((bob.sent or 0) - before))

  -- a client up to 0.5 sends a plain "S": it still gets the 15 newest, one per message
  local old = newClient("Ancien", { noTrade = true })
  bob.ns.Comm.dispatch(old.full, "S")
  advance(30)
  got = 0
  for _, s in pairs(old.ns.db.seen) do if s.via == "sync" then got = got + 1 end end
  check(got == 15, "une ancienne version reçoit encore 15 commandes, une par message")

  -- garbage is dropped without error
  local n = 0
  for _ in pairs(hugo.ns.db.seen) do n = n + 1 end
  for _, junk in ipairs({ "B", "B:", "B:Nom:", "B:Nom:zz", "B:Nom:a.b", "B:Nom:a.!.1.1.1", "B:N|om:ab.1.3.1.1",
                          "B:" .. hugo.full .. ":ab.1.3.1.1", "B:Nom Ok:ab.1.zzzz.1.1", "B:Nom Ok:ab.0.3.1.1", "B:Nom Ok:ab.1.3.1.zzzz" }) do
    hugo.ns.Comm.dispatch(bob.full, junk)
  end
  local m = 0
  for _ in pairs(hugo.ns.db.seen) do m = m + 1 end
  check(m == n, "un message compact invalide est ignoré")

  for _, c in ipairs({ bob, hugo, old }) do
    for k, s in pairs(c.ns.db.seen) do if s.owner:find("^Client") then c.ns.db.seen[k] = nil end end
  end
  hugo.online, old.online = false, false
end

section("Propriétaire hors ligne, ou sans l'addon")
do
  local zed = newClient("Zed")
  local o = zed.ns.Orders.create(2000, itemLink(2000), 1, 0, 1)
  advance(0.1); pressEnter(zed)
  zed.online = false
  local k = zed.full .. "#" .. o.id
  carol.ns.Orders.accept(k)
  advance(0.5)
  check(carol.ns.db.seen[k].state == "offline" and #carol.ns.Orders.jobs() == 0, "hors ligne : l'acceptation est annulée tout de suite")
  local still = false
  for _, s in ipairs(boardOf(carol)) do if s.owner == zed.full then still = true end end
  check(not still, "les commandes de Zed quittent la liste de Carol")
  check(lastLog(carol):find("pas connecté", 1, true), "Carol est prévenue")
  check((carol.hiddenSystem or 0) >= 1, "le message système du serveur est masqué")

  local yann = newClient("Yann")
  local o2 = yann.ns.Orders.create(2001, itemLink(2001), 1, 0, 0)
  advance(0.1); pressEnter(yann)
  yann.addon = false  -- addon turned off since
  local k2 = yann.full .. "#" .. o2.id
  carol.ns.Orders.accept(k2)
  advance(5)
  check(carol.ns.db.seen[k2].state == "pending", "sans réponse : en attente")
  advance(11)
  check(carol.ns.db.seen[k2].state == nil and lastLog(carol):find("Pas de réponse", 1, true), "après 15 s : abandon et message")
  yann.online = false
end

section("Limite de débit du client")
do
  local o = alice.ns.Orders.create(2000, itemLink(2000), 1, 0, 0)
  advance(0.1); pressEnter(alice)
  carol.throttleNext = 2
  carol.ns.Orders.accept(alice.full .. "#" .. o.id)
  advance(0.2)
  check(o.status == "open", "refusé par la limite : rien n'est parti")
  advance(3)
  check(o.status == "taken" and o.taker == carol.full, "renvoyé ensuite automatiquement")
  alice.ns.Orders.cancel(o.id)
  advance(0.5)
end

section("Vérification des commandes affichées")
do
  local stale = #boardOf(bob)
  check(stale > 0, ("Bob voit encore %d commande(s) prise(s), annulée(s) ou de joueurs partis"):format(stale))
  local logs = #bob.log
  bob.ns.Orders.verifyBoard()
  advance(1)
  check(#boardOf(bob) == 0, "après vérification auprès des propriétaires : liste à jour")
  check(#bob.log == logs, "vérification silencieuse (aucun message dans le chat)")

  local o = alice.ns.Orders.create(2000, itemLink(2000), 1, 0, 0)
  advance(0.1); pressEnter(alice)
  advance(61)
  bob.ns.Orders.verifyBoard()
  advance(1)
  check(#boardOf(bob) == 1, "une commande toujours ouverte reste affichée")

  local k = alice.full .. "#" .. o.id
  carol.ns.Orders.accept(k)
  advance(0.5)
  carol.online = false           -- Carol is away when Alice cancels: the X is lost
  alice.ns.Orders.cancel(o.id)
  advance(0.5)
  carol.online = true
  check(#carol.ns.Orders.jobs() == 1, "Carol, absente, croit encore avoir le travail")
  advance(121)
  carol.ns.Orders.verifyBoard()
  advance(1)
  check(#carol.ns.Orders.jobs() == 0 and lastLog(carol):find("plus pour toi", 1, true), "sa vérification lui apprend l'annulation")
end

section("Expiration et nettoyage")
do
  local o = alice.ns.Orders.create(2000, itemLink(2000), 1, 0, 0)
  advance(0.1); pressEnter(alice)
  local k = alice.full .. "#" .. o.id
  local function visible()
    for _, s in ipairs(boardOf(bob)) do if bob.ns.Orders.key(s.owner, s.id) == k then return true end end
    return false
  end
  check(visible(), "visible juste après publication")
  advance(61 * 60)
  check(not visible() and #boardOf(bob) == 0, "cachée après 60 min sans republication")
  check(alice.ns.Orders.isExpired(o), "Alice la voit expirée")
  local n = 0
  for _ in pairs(bob.ns.db.seen) do n = n + 1 end
  check(n == 0, "le nettoyage périodique l'a retirée des données de Bob")
  alice.ns.Orders.republish(o.id); advance(0.1); pressEnter(alice)
  check(visible() and not alice.ns.Orders.isExpired(o), "republiée : de nouveau visible")
end

section("Limite de commandes par personnage")
do
  local c = newClient("Hugo")
  for i = 1, 5 do c.ns.Orders.create(2000 + i, itemLink(2000 + i), 1, 0, 0) end
  local o, err = c.ns.Orders.create(2100, itemLink(2100), 1, 0, 0)
  check(o == nil and err and err:find("maximum", 1, true), "6e commande refusée : " .. tostring(err))
  c.online = false
end

section("Langue anglaise")
do
  local en = newClient("Emma", { locale = "enUS" })
  check(en.ns.lang() == "EN", "client anglais : langue EN par défaut")
  local o = en.ns.Orders.create(2000, itemLink(2000), 2, 1, 5)
  advance(0.1)
  check(en.box and en.box:find("LF crafter: ", 1, true) and en.box:find("mats provided, tip 5g", 1, true), "ligne en anglais : " .. tostring(en.box))
  check(lastLog(en):find("press |cff40ff40Enter|r", 1, true), "message en anglais")
  pressEnter(en)
  local seenByBob = false
  for _, s in ipairs(boardOf(bob)) do if s.owner == en.full and s.id == o.id then seenByBob = true end end
  check(seenByBob, "un client français lit la commande anglaise")
  en.ns.db.settings.language = "FR"
  check(en.ns.T("ACCEPT") == "Accepter", "passage au français dans les options")
  en.ns.Orders.cancel(o.id)
  en.online = false
end

section("Réseau : trouver les utilisateurs de l'addon sans canal")
do
  -- Sam runs the addon, knows nobody, and is out of town
  local sam = newClient("Sam", { noTrade = true })
  local so = sam.ns.Orders.create(2000, itemLink(2000), 2, 0, 3)
  advance(0.1)
  local said = table.concat(sam.log, "\n")
  check(so and so.status == "open" and sam.box == nil, "hors ville : la commande est ouverte quand même, rien dans la barre")
  check(said:find("Aucun utilisateur de l'addon en ligne", 1, true) and said:find("Pas de canal Commerce ici", 1, true),
    "le joueur est prévenu : personne de connu pour l'instant, pas de Commerce")

  -- Ruth targets Tom (no addon), then Sam
  local tom = newClient("Tom", { noTrade = true, addon = false })
  local ruth = newClient("Ruth", { noTrade = true })
  ruth.units.target = tom
  fire(ruth, "PLAYER_TARGET_CHANGED")
  advance(12)
  check(next(ruth.ns.db.peers) == nil and ruth.ns.db.probed["tom-realm"], "Tom ne répond pas (pas d'addon) : pas un contact, mais retenu comme interrogé")
  local before = ruth.sent or 0
  fire(ruth, "PLAYER_TARGET_CHANGED")
  advance(12)
  check((ruth.sent or 0) == before, "Tom n'est pas réinterrogé avant une semaine")
  ruth.units.target = newClient("Zork", { noTrade = true, faction = "Horde" })
  fire(ruth, "PLAYER_TARGET_CHANGED")
  advance(12)
  check((ruth.sent or 0) == before, "un joueur de l'autre faction n'est pas interrogé")
  ruth.units.target.online = false
  ruth.units.target = sam
  fire(ruth, "PLAYER_TARGET_CHANGED")
  advance(15)
  check(ruth.ns.db.peers[sam.full] and sam.ns.db.peers[ruth.full], "Sam répond : chacun devient le contact de l'autre")
  local s = ruth.ns.db.seen[sam.full .. "#" .. so.id]
  check(s and s.qty == 2 and s.tip == 3, "Ruth reçoit la commande de Sam (synchro avec le contact trouvé)")

  -- a new order of Sam goes straight to Ruth: no channel, no Enter
  local so2 = sam.ns.Orders.create(2001, itemLink(2001), 1, 1, 0)
  advance(5)
  local s2 = ruth.ns.db.seen[sam.full .. "#" .. so2.id]
  check(s2 and s2.via == "push", "nouvelle commande de Sam : envoyée directement à Ruth")
  check(table.concat(sam.log, "\n"):find("envoyée à 1 utilisateur(s) de l'addon en ligne", 1, true) ~= nil, "Sam : « envoyée à 1 utilisateur »")
  before = sam.sent or 0
  sam.ns.Orders.republish(so2.id)
  advance(2)
  check((sam.sent or 0) == before and lastLog(sam, 2):find("republiée", 1, true), "republiée aussitôt : pas renvoyée (2 min d'écart)" .. (sam.sent or 0) - before)

  -- Vera knows Sam: she takes the order, it leaves Ruth's list without Ruth asking
  local vera = newClient("Vera", { noTrade = true, db = { peers = { [sam.full] = W.server - 60 } } })
  advance(25)
  vera.ns.Orders.accept(sam.full .. "#" .. so2.id)
  advance(3)
  check(so2.status == "taken" and so2.taker == vera.full, "Vera la prend")
  check(s2.state == "refused" and #boardOf(ruth) == 1, "prise : elle quitte la liste de Ruth")
  sam.ns.Orders.cancel(so.id)
  advance(3)
  check(ruth.ns.db.seen[sam.full .. "#" .. so.id] == nil and #boardOf(ruth) == 0, "annulée : elle disparaît chez Ruth")

  -- a user greeted at login gets our open orders at once
  local ro = ruth.ns.Orders.create(2002, itemLink(2002), 1, 0, 1)
  local will = newClient("Will", { noTrade = true, db = { peers = { [ruth.full] = W.server - 3600 } } })
  advance(1)
  check(will.ns.Network.hello() == 1, "Will salue le contact qu'il connaît")
  advance(5)
  local w1 = will.ns.db.seen[ruth.full .. "#" .. ro.id]
  check(w1 and w1.via == "push" and will.ns.Artisans.onlineState(ruth.full) == "online", "Ruth est en ligne, et lui envoie aussitôt sa commande ouverte")

  -- /fco ajouter, /fco contacts
  local yann = newClient("Yann", { noTrade = true })
  local n0 = #ruth.log
  ruth.env.SlashCmdList.FOREVERCRAFTORDER("ajouter yann-realm")
  advance(3)
  local out = table.concat(ruth.log, "\n", n0 + 1)
  check(ruth.ns.db.peers[yann.full] and out:find("Yann utilise l'addon", 1, true), "/fco ajouter : Yann répond, il est ajouté")
  n0 = #ruth.log
  ruth.env.SlashCmdList.FOREVERCRAFTORDER("ajouter Personne-Realm")
  advance(11)
  out = table.concat(ruth.log, "\n", n0 + 1)
  check(out:find("Pas de réponse de Personne", 1, true) and not ruth.ns.db.peers["Personne-Realm"], "/fco ajouter : pas de réponse, rien d'ajouté")
  n0 = #ruth.log
  ruth.env.SlashCmdList.FOREVERCRAFTORDER("contacts")
  out = table.concat(ruth.log, "\n", n0 + 1)
  check(out:find("connus : %d+, en ligne maintenant : %d+") and out:find("En ligne :", 1, true), "/fco contacts : connus et en ligne")

  -- the guild, the friends: those online are asked
  local uma = newClient("Uma", { noTrade = true })
  local vic = newClient("Vic", { noTrade = true })
  vic.online = false
  local fay = newClient("Fay", { noTrade = true })
  local gil = newClient("Gil", { noTrade = true, guild = { { name = uma.full, online = true }, { name = vic.full, online = false } },
    friends = { { name = fay.full, online = true } } })
  advance(20)
  check(gil.ns.db.peers[uma.full] and gil.ns.db.peers[fay.full], "guilde et amis en ligne : interrogés, ils deviennent des contacts")
  check(not gil.ns.db.probed[vic.full:lower()], "un membre de guilde hors ligne n'est pas interrogé")

  -- someone talking in a channel; the option off: nobody crossed is asked
  local wes = newClient("Wes", { noTrade = true })
  fire(gil, "CHAT_MSG_CHANNEL", "Vends du cuivre", wes.full, "", "1. Général", "", "", 1, 1, "Général")
  advance(10)
  check(gil.ns.db.peers[wes.full], "un joueur qui parle dans un canal est interrogé : contact")
  gil.ns.db.settings.discover = false
  local xav = newClient("Xav", { noTrade = true })
  fire(gil, "CHAT_MSG_SAY", "salut", xav.full)
  gil.units.target = xav
  fire(gil, "PLAYER_TARGET_CHANGED")
  advance(10)
  check(not gil.ns.db.probed[xav.full:lower()], "option désactivée : les joueurs croisés ne sont pas interrogés")
  for _, c in ipairs({ sam, tom, ruth, vera, will, yann, uma, vic, fay, gil, wes, xav }) do c.online = false end
end

section("Ancien canal : plus rejoint, mais encore lu")
do
  local lou = newClient("Lou", { ui = true })
  lou.ns.UI.show("board")
  advance(1)
  check(lou.joins == 0 and lou.ns.Channel.id() == nil, "l'addon ne rejoint plus aucun canal")
  -- a player of 0.13 posts in the old channel, where the game kept Lou
  lou.channels[#lou.channels + 1] = { id = 5, name = "ForeverCraftOrders" }
  local old = newClient("Ancienne", { noTrade = true })
  old.channels[#old.channels + 1] = { id = 5, name = "ForeverCraftOrders" }
  old.box = "/5 Cherche artisan : " .. itemLink(2000) .. " <FCO:old1:1:0:0>"
  pressEnter(old)
  check(lou.ns.db.seen[old.full .. "#old1"] ~= nil, "une ligne d'une ancienne version dans l'ancien canal est lue")
  local ok, err = pcall(lou.ns.Options.refresh)
  check(ok, "options : bouton pour quitter l'ancien canal" .. (ok and "" or (" : " .. tostring(err))))
  lou.ns.Channel.leave()
  check(lou.ns.Channel.id() == nil and lastLog(lou):find("ancien canal", 1, true), "Quitter : hors de l'ancien canal")
  local saved = { publishTo = "addon", autoJoin = true, channelName = "ForeverCraftOrders" }
  local mig = newClient("Migre", { db = { settings = saved } })
  check(mig.ns.db.settings.publishTo == nil and mig.ns.db.settings.autoJoin == nil and mig.ns.db.settings.announceTrade == true,
    "réglages de 0.13 : le canal de publication est oublié, l'annonce dans Commerce reste active")
  lou.online, old.online, mig.online = false, false, false
end

section("Noms Forever : nom de famille, pas de royaume")
do
  local maleb = newClient("Maleb", { forever = true, surname = "Bank" })
  local nora = newClient("Nora", { forever = true, surname = "Vent" })
  check(maleb.ns.me() == "Maleb Bank", "mon nom : « " .. tostring(maleb.ns.me()) .. " » (prénom + nom, sans tiret)")
  local o = maleb.ns.Orders.create(7966, itemLink(7966), 10, 0, 20)
  advance(0.1); pressEnter(maleb)
  check(o.status == "open", "ma propre ligne est reconnue : commande ouverte")
  local n = 0
  for _ in pairs(maleb.ns.db.seen) do n = n + 1 end
  check(n == 0, "elle n'apparaît pas comme la commande d'un autre")
  local s = nil
  for _, x in ipairs(boardOf(nora)) do if x.id == o.id then s = x end end
  check(s and s.owner == "Maleb Bank", "Nora la voit, de « Maleb Bank »")
  nora.ns.Orders.accept("Maleb Bank#" .. o.id)
  advance(0.5)
  check(o.status == "taken" and o.taker == "Nora Vent", "le chuchotement d'addon arrive : prise par Nora Vent")
  check(#nora.ns.Orders.jobs() == 1, "Nora a le travail")

  -- the game gives only the first name: the GUID of our own line tells us who we are
  local oscar = newClient("Oscar", { forever = true, surname = "Pont", noSurname = true })
  check(oscar.ns.me() == "Oscar", "sans nom de famille connu : « Oscar »")
  local o2 = oscar.ns.Orders.create(7966, itemLink(7966), 1, 0, 0)
  advance(0.1); pressEnter(oscar)
  check(o2.status == "open" and oscar.ns.me() == "Oscar Pont", "l'identifiant du perso reconnaît la ligne et corrige le nom")

  -- data saved by 0.2.0 and before
  local paul = newClient("Paul", { forever = true, surname = "Roc", db = {
    settings = { channel = "testFCO" },
    chars = { ["Paul-"] = { orders = { ab12 = { id = "ab12", owner = "Paul-", itemID = 7966, link = itemLink(7966),
      qty = 1, mats = 0, tip = 0, status = "draft", createdAt = W.server } }, craftable = {} } },
    seen = { ["Paul Roc-#ab12"] = { id = "ab12", owner = "Paul Roc-", itemID = 7966, qty = 1, mats = 0, tip = 0,
      state = "offline", postedAt = W.server },
      ["Nora Vent-#zz99"] = { id = "zz99", owner = "Nora Vent-", itemID = 7966, qty = 1, mats = 0, tip = 0,
      state = "offline", postedAt = W.server } },
    peers = { ["Paul Roc-"] = W.server, ["Nora Vent-"] = W.server },
  } })
  local mine = paul.ns.char.orders.ab12
  check(mine and mine.owner == "Paul Roc", "réparation : ma commande retrouvée sous « Paul Roc »")
  check(mine and mine.status == "open" and mine.postedAt == mine.createdAt, "une commande restée en brouillon (versions jusqu'à 0.13) est ouverte")
  check(paul.ns.db.seen["Paul Roc-#ab12"] == nil and paul.ns.db.seen["Paul Roc#ab12"] == nil, "réparation : ma commande n'est plus vue comme celle d'un autre")
  local z = paul.ns.db.seen["Nora Vent#zz99"]
  check(z and z.owner == "Nora Vent" and z.state == nil, "réparation : la commande de Nora, sans tiret, n'est plus « hors ligne »")
  check(paul.ns.db.peers["Nora Vent"] and not paul.ns.db.peers["Paul Roc"] and not paul.ns.db.peers["Nora Vent-"], "réparation : liste des contacts")
  check(paul.ns.db.settings.channel == nil, "réparation : ancien réglage 0.1 supprimé")
  maleb.online, nora.online, oscar.online, paul.online = false, false, false, false
end

section("Mode test : un seul compte")
do
  local solo = newClient("Solo", { forever = true, surname = "Test", ui = true, recipes = { 7966 } })
  fire(solo, "TRADE_SKILL_SHOW"); advance(1)
  local mine = solo.ns.Orders.create(2841, itemLink(2841), 1, 0, 3)
  advance(0.1); pressEnter(solo)
  check(mine.status == "open", "ma commande est ouverte")
  local ok, err = pcall(solo.env.SlashCmdList.FOREVERCRAFTORDER, "test")
  check(ok, "/fco test" .. (ok and "" or (" : " .. tostring(err))))
  local b = boardOf(solo)
  check(#b == 2 and b[1].owner == "Testeur Fictif", "2 commandes fictives dans la liste")
  local first
  for _, s in ipairs(b) do if s.id == "test1" then first = s end end
  check(first and first.itemID == 7966, "la 1re porte sur une recette que je connais")
  solo.ns.Orders.accept("Testeur Fictif#test1")
  solo.ns.Orders.accept("Testeur Fictif#test2")
  advance(1.5)
  check(#solo.ns.Orders.jobs() == 1, "1re acceptée : confirmée par le client fictif, dans Mes travaux")
  check(table.concat(solo.log, " "):find("déjà prise", 1, true) ~= nil, "2e refusée : déjà prise")
  advance(4)
  check(mine.status == "taken" and mine.taker == "Testeur Fictif", "ma commande est prise par l'artisan fictif")
  check(table.concat(solo.log, " "):find("Réseau OK", 1, true) ~= nil, "chuchotement d'addon à soi-même revenu")
  check((solo.sent or 0) == 1, "rien n'est envoyé au joueur fictif sur le réseau (seul le test réseau part)")
  solo.ns.UI.show("board"); advance(61); solo.ns.UI.show("jobs"); advance(2)
  check(#solo.ns.Orders.jobs() == 1, "la vérification de la liste ne retire pas le travail fictif")
  solo.ns.Orders.complete(mine.id)
  advance(1)
  pcall(solo.env.SlashCmdList.FOREVERCRAFTORDER, "test stop")
  local left = 0
  for _, s in pairs(solo.ns.db.seen) do if s.owner == "Testeur Fictif" then left = left + 1 end end
  check(left == 0 and not solo.ns.db.peers["Testeur Fictif"], "/fco test stop retire tout")
  solo.online = false

  -- a test left running at the logout (saved by 0.7.0): the dummy was a known peer
  local back = newClient("Retour", { db = {
    chars = { ["Retour-Realm"] = { orders = { cd34 = { id = "cd34", owner = "Retour-Realm", itemID = 2841, link = itemLink(2841),
      qty = 1, mats = 0, tip = 0, status = "taken", taker = "Testeur Fictif", createdAt = W.server, postedAt = W.server } } } },
    seen = { ["Testeur Fictif#test1"] = { id = "test1", owner = "Testeur Fictif", itemID = 7966, qty = 1, mats = 0, tip = 0,
      postedAt = W.server, via = "test" } },
    peers = { ["Testeur Fictif"] = W.server },
  } })
  check(not back.ns.db.peers["Testeur Fictif"], "test resté ouvert : le joueur fictif n'est plus un contact")
  check(back.ns.db.seen["Testeur Fictif#test1"] == nil, "test resté ouvert : ses commandes disparaissent")
  local cd = back.ns.char.orders.cd34
  check(cd and cd.status == "open" and cd.taker == nil, "test resté ouvert : ma commande qu'il avait prise redevient ouverte")
  back.env.SlashCmdList.FOREVERCRAFTORDER("sync")
  check(table.concat(back.log, " "):find("Aucun autre utilisateur", 1, true) ~= nil, "synchro : aucun autre utilisateur (pas « 1 joueur »)")
  back.online = false
end

section("Métiers : fenêtre classique de Forever")
do
  local recipes = {
    { name = "Matériaux", kind = "header" },
    { name = "Silex à aiguiser solide", kind = "optimal", item = 7966 },
    { name = "Barre de bronze", kind = "easy", item = 2841 },
  }
  local anko = newClient("Anko", { forever = true, surname = "Maleb", classicRecipes = recipes })
  check(anko.ns.Recipes.canCraft(7966) == nil, "avant la fenêtre de métier : inconnu")
  fire(anko, "TRADE_SKILL_SHOW"); advance(1)
  check(anko.ns.Recipes.canCraft(7966) == true and anko.ns.Recipes.canCraft(2841) == true, "API moderne vide : la fenêtre classique est lue")
  check(anko.ns.Recipes.canCraft(9999) == false, "une recette inconnue reste inconnue")
  check(lastLog(anko):find("Forge : 2 recettes", 1, true) ~= nil, "message : " .. lastLog(anko))
  -- the player collapses a category: the next read sees fewer recipes, none is forgotten
  recipes[3] = nil
  fire(anko, "TRADE_SKILL_UPDATE"); advance(1)
  check(anko.ns.Recipes.canCraft(2841) == true, "catégorie repliée : la recette déjà lue reste connue")
  anko.online = false
end

section("Métiers : catégories repliées lues quand même")
do
  local recipes = {
    { name = "Matériaux", kind = "header" },
    { name = "Barre de bronze", kind = "easy", item = 2841 },
    { name = "Armes", kind = "header", collapsed = true },
    { name = "Hache", kind = "optimal", item = 2847 },
    { name = "Armures", kind = "header", collapsed = true },
    { name = "Plastron", kind = "easy", item = 2851 },
  }
  local dax = newClient("Dax", { forever = true, surname = "Fer", classicRecipes = recipes })
  fire(dax, "TRADE_SKILL_SHOW"); advance(1)
  local R = dax.ns.Recipes
  check(R.canCraft(2841) and R.canCraft(2847) and R.canCraft(2851), "recettes des catégories repliées lues")
  check(recipes[3].collapsed and recipes[5].collapsed and not recipes[1].collapsed, "les catégories repliées par le joueur sont refermées")
  check(dax.expandCalls == 1, "dépliées une fois")
  advance(10)
  check(dax.expandCalls == 1, "pas de boucle sur les évènements du jeu")
  fire(dax, "TRADE_SKILL_UPDATE"); advance(1)
  check(dax.expandCalls == 1, "même ouverture de la fenêtre : pas redéplié")
  fire(dax, "TRADE_SKILL_SHOW"); advance(1)
  check(dax.expandCalls == 2, "nouvelle ouverture : relu en entier")
  dax.online = false
end

section("Enchantements")
do
  local recipes = {
    { name = "Bracelets", kind = "header" },
    { name = "Enchantement de bracelets", kind = "optimal", enchant = 7418 },
    { name = "Bâtonnet runique", kind = "easy", item = 6218 },
  }
  local ena = newClient("Ena", { classicRecipes = recipes, profession = "Enchantement" })
  fire(ena, "TRADE_SKILL_SHOW"); advance(1)
  local R = ena.ns.Recipes
  check(R.canCraft(nil, 7418) == true and R.canCraft(6218) == true, "enchantement et objet lus")
  check(R.canCraft(7418) == false and R.canCraft(nil, 6218) == false, "un enchantement n'est pas confondu avec l'objet de même numéro")

  local Chat = ena.ns.Chat
  local p = Chat.parse("Cherche artisan : " .. enchantLink(7418) .. ", sans compos, pourboire 3 po <FCO:en01:1:0:3>")
  check(p and p.spellID == 7418 and p.itemID == nil and p.link == enchantLink(7418), "ligne avec un lien d'enchantement relue")
  local p2 = Chat.parse("Cherche artisan : " .. spellLink(7418) .. " <FCO:en02:1:0:0>")
  check(p2 and p2.spellID == 7418 and p2.link == spellLink(7418), "ligne avec un lien de sort relue")
  check(ena.ns.craftFromText("enchant:7418").spellID == 7418 and ena.ns.craftFromText("6218").itemID == 6218, "formulaire : enchant:ID ou numéro d'objet")

  local cli = newClient("Cli")
  local viewer = newClient("Vue", { ui = true })
  local o = cli.ns.Orders.create(nil, enchantLink(7418), 1, 0, 3, 7418)
  check(o and o.spellID == 7418 and o.itemID == nil, "commande d'enchantement créée")
  advance(0.1)
  check(cli.box and cli.box:find("|Henchant:7418", 1, true) ~= nil, "la ligne porte le lien de l'enchantement")
  pressEnter(cli)
  check(o.status == "open", "publiée")
  local k = cli.full .. "#" .. o.id
  local seen = ena.ns.db.seen[k]
  check(seen and seen.spellID == 7418 and seen.itemID == nil, "l'enchanteur la voit")
  check(lastLog(ena):find("Nouvelle commande que tu peux réaliser", 1, true) ~= nil, "l'enchanteur est prévenu : il connaît l'enchantement")

  -- relayed by sync to a player who was not there
  local late = newClient("Tardif")
  late.ns.db.peers[ena.full] = W.server
  late.ns.Orders.requestSync(false)
  advance(1)
  local relayed = late.ns.db.seen[k]
  check(relayed and relayed.spellID == 7418 and relayed.itemID == nil and relayed.link == spellLink(7418), "synchro : l'enchantement arrive avec son lien")

  local ok, err = pcall(viewer.ns.UI.show, "board")
  check(ok, "liste affichée avec un enchantement" .. (ok and "" or (" : " .. tostring(err))))

  ena.ns.Orders.accept(k)
  advance(0.5)
  check(o.status == "taken" and o.taker == ena.full and #ena.ns.Orders.jobs() == 1, "acceptée par l'enchanteur")
  ok, err = pcall(viewer.ns.UI.show, "mine")
  check(ok, "onglet Mes commandes" .. (ok and "" or (" : " .. tostring(err))))
  for _, c in ipairs({ ena, cli, viewer, late }) do c.online = false end
end

section("Version : prévenir d'une mise à jour")
do
  local newer = newClient("Neuf", { version = "0.4.0" })
  local older = newClient("Ancien", { version = "0.3.1" })
  local dev = newClient("Dev")
  local function lastSent(c)
    local orig = c.env.C_ChatInfo.SendAddonMessage
    c.env.C_ChatInfo.SendAddonMessage = function(pfx, msg, kind, target)
      c.lastMsg = msg
      return orig(pfx, msg, kind, target)
    end
  end
  lastSent(newer); lastSent(dev)
  local V = older.ns
  check(V.versionNewer("0.4.0", "0.4.0-beta2") and V.versionNewer("0.4.0-beta2", "0.4.0-beta1")
    and V.versionNewer("0.4.0-beta1", "0.4.0-alpha3") and V.versionNewer("0.10.0", "0.9.9")
    and not V.versionNewer("0.3.9", "0.4.0") and not V.versionNewer("dev", "0.1.0"), "comparaison des versions")

  -- the newer client's order is accepted by the older one: every answer carries 0.4.0
  local o = newer.ns.Orders.create(2000, itemLink(2000), 1, 0, 0)
  advance(0.1); pressEnter(newer)
  older.ns.Orders.accept(newer.full .. "#" .. o.id)
  advance(0.5)
  check(newer.lastMsg and newer.lastMsg:find(":v0.4.0$") ~= nil, "les messages portent la version (" .. tostring(newer.lastMsg) .. ")")
  check(o.status == "taken" and #older.ns.Orders.jobs() == 1, "les messages restent compris avec la version au bout")
  local function notices(c)
    local n = 0
    for _, l in ipairs(c.log) do if l:find("version plus récente", 1, true) then n = n + 1 end end
    return n
  end
  local told
  for _, l in ipairs(older.log) do if l:find("version plus récente", 1, true) then told = l end end
  check(notices(older) == 1 and told:find("(0.4.0, tu as la 0.3.1)", 1, true) ~= nil, "l'ancienne version est prévenue : " .. tostring(told))
  check(notices(newer) == 0, "la plus récente ne l'est pas")
  newer.ns.Comm.send(older.full, "P:zzzz"); advance(1)
  check(notices(older) == 1, "une seule fois par session")
  check(older.ns.db.newestVersion == "0.4.0", "retenue pour les prochaines connexions")

  dev.ns.Comm.send(newer.full, "P:zzzz"); advance(1)
  check(dev.lastMsg == "P:zzzz", "depuis les sources (dev) : pas de version envoyée")

  local again = newClient("Rappel", { version = "0.3.1", db = { newestVersion = "0.4.0" } })
  advance(11)
  check(notices(again) == 1, "rappel à la connexion suivante")
  local updated = newClient("AJour", { version = "0.4.0", db = { newestVersion = "0.4.0" } })
  advance(11)
  check(notices(updated) == 0 and updated.ns.db.newestVersion == nil, "après la mise à jour : plus de rappel")
  for _, c in ipairs({ newer, older, dev, again, updated }) do c.online = false end
end

section("Catalogue des recettes")
do
  local cat = alice.ns.CATALOG
  local n, forge, enchanting = 0, nil, nil
  for _, p in ipairs(cat) do
    n = n + #p.items + #p.enchants
    if p.skillLine == 164 then forge = p end
    if p.skillLine == 333 then enchanting = p end
  end
  check(#cat == 9 and n > 2000, "9 métiers, " .. n .. " recettes")
  local function has(list, v) for _, x in ipairs(list) do if x == v then return true end end end
  check(forge and has(forge.items, 2862) and forge.frFR == "Forge" and forge.enUS == "Blacksmithing", "Forge : Pierre à aiguiser grossière (2862)")
  check(enchanting and has(enchanting.enchants, 7418), "Enchantement : Enchantement de bracelets - Vie mineure (7418)")

  local buyer = newClient("Acheteur", { ui = true })
  local B = buyer.ns.Browse
  local ok, err = pcall(B.show)
  check(ok, "fenêtre Catalogue" .. (ok and "" or (" : " .. tostring(err))))
  local all = B.results("")
  check(#all == n, "tous les métiers : " .. #all .. " recettes")
  local found = B.results("objet 2862")
  check(#found == 1 and found[1].itemID == 2862, "recherche par nom")
  local spells = B.results("sort 7418")
  check(#spells == 1 and spells[1].spellID == 7418, "recherche d'un enchantement")
  B.pick(found[1])
  advance(1)
  check(buyer.ns.UI.formItemText() == itemLink(2862), "clic : l'objet est dans le formulaire de commande")
  B.pick(spells[1])
  advance(1)
  check(buyer.ns.UI.formItemText() == spellLink(7418), "clic sur un enchantement : son lien est dans le formulaire")
  ok, err = pcall(buyer.env.SlashCmdList.FOREVERCRAFTORDER, "catalogue")
  check(ok, "/fco catalogue" .. (ok and "" or (" : " .. tostring(err))))
  buyer.online = false
end

section("Artisans connus : partagés pendant la synchro")
do
  local recipes = { { name = "Bracelets", kind = "header" }, { name = "Bracelets", kind = "optimal", enchant = 7418 } }
  for i = 1, 300 do recipes[#recipes + 1] = { name = "R" .. i, kind = "easy", item = 3000 + i } end
  local smith = newClient("Forgeron", { classicRecipes = recipes, profession = "Enchantement" })
  fire(smith, "TRADE_SKILL_SHOW"); advance(1)
  local buyer = newClient("Client", { ui = true })
  check(#buyer.ns.Crafters.who(nil, 7418) == 0, "personne n'est connu au départ")
  local C = buyer.ns.Crafters
  check(C.decode(C.encode(279978)) == 279978 and C.decode(C.encode("e7418")) == "e7418", "encodage des recettes (base 36)")

  -- an order of the buyer is accepted by the smith at the same moment the smith answers a sync
  local o = buyer.ns.Orders.create(3001, itemLink(3001), 1, 0, 0)
  advance(0.1); pressEnter(buyer)
  buyer.ns.db.peers[smith.full] = W.server
  buyer.ns.Orders.requestSync(false)
  advance(0.05)
  smith.ns.Orders.accept(buyer.full .. "#" .. o.id)
  advance(3)
  check(o.status == "taken", "l'acceptation passe avant la liste des recettes")
  advance(30)
  local who = C.who(nil, 7418)
  check(#who == 1 and who[1] == smith.full, "le client connaît l'enchanteur")
  check(#C.who(3300) == 1 and #C.who(3301) == 0, "toute sa liste est arrivée (301 recettes)")
  local ok, err = pcall(buyer.ns.Browse.show)
  check(ok, "catalogue avec artisans connus" .. (ok and "" or (" : " .. tostring(err))))

  -- the smith forgets a recipe list part: a new sync replaces the old list
  buyer.ns.db.crafters[smith.full].keys[999999] = true
  advance(200)
  buyer.ns.Orders.requestSync(false)
  advance(40)
  check(buyer.ns.db.crafters[smith.full].keys[999999] == nil, "une nouvelle liste remplace l'ancienne")
  -- forgotten after two weeks
  W.server = W.server + 15 * 86400
  buyer.ns.Crafters.cleanup()
  check(#C.who(nil, 7418) == 0, "oublié après deux semaines sans nouvelles")
  smith.online = false; buyer.online = false
end

section("Composants : le client dit lesquels il fournit")
do
  -- Pierre à aiguiser grossière: 1 pierre brute, 1 pierre (pour le test), un enchantement à 3 composants
  local R = { [2862] = { 2836, 1, 2835, 2 }, e7418 = { 10940, 1, 10938, 2, 2589, 1 } }
  local buyer = newClient("Fournisseur", { ui = true })
  local smith = newClient("Forgeur")
  for _, c in ipairs({ buyer, smith }) do c.ns.REAGENTS = R end
  local list = buyer.ns.reagents(2862)
  check(list and #list == 2 and list[2].id == 2835 and list[2].n == 2, "composants d'une recette lus dans le catalogue")
  check(buyer.ns.reagents(99999) == nil, "recette inconnue : pas de composants")

  -- the form: a reagent clicked sets the mats choice
  local UI = buyer.ns.UI
  UI.show("mine")
  UI.useCraft(itemLink(2862))
  UI.setMats(0)
  UI.toggleReagent(2)
  local m, mask = UI.formMats()
  check(m == 2 and mask == 2, "un composant coché sur deux : compos en partie")
  UI.toggleReagent(1)
  m, mask = UI.formMats()
  check(m == 1 and mask == 3, "tous cochés : compos fournies")
  UI.setMats(0)
  m, mask = UI.formMats()
  check(m == 0 and mask == 0, "sans compos : tout décoché")

  -- the order carries which ones
  local o = buyer.ns.Orders.create(2862, itemLink(2862), 3, 2, 0, nil, 2)
  check(o.mats == 2 and o.provided == 2, "commande : composant 2 fourni")
  advance(0.1)
  check(buyer.box and buyer.box:find("<FCO:" .. o.id .. ":3:2:0:2>", 1, true) ~= nil, "le tag porte les composants fournis")
  check(buyer.box:find("compos fournies : 1 sur 2", 1, true) ~= nil, "la ligne dit combien sont fournis")
  pressEnter(buyer)
  local k = buyer.full .. "#" .. o.id
  local s = smith.ns.db.seen[k]
  check(s and s.provided == 2, "l'artisan sait lesquels sont fournis")
  check(smith.ns.givesReagent(s, 1) == false and smith.ns.givesReagent(s, 2) == true, "composant par composant")
  check(smith.ns.matsText(s.mats, s) == "compos fournies : 1 sur 2", "texte de la liste")

  -- relayed by sync
  local late = newClient("EnRetard")
  late.ns.REAGENTS = R
  late.ns.db.peers[smith.full] = W.server
  late.ns.Orders.requestSync(false)
  advance(1)
  check(late.ns.db.seen[k] and late.ns.db.seen[k].provided == 2, "synchro : les composants fournis suivent")

  -- all or none ticked become "all" / "none"; a bad mask is dropped
  local all = buyer.ns.Orders.create(2862, itemLink(2862), 1, 2, 0, nil, 3)
  check(all.mats == 1 and all.provided == nil, "tout coché : compos fournies")
  local p = smith.ns.Chat.parse("Cherche artisan : " .. itemLink(2862) .. " <FCO:zz01:1:2:0:7>")
  smith.ns.Orders.onSeen("Quelqu'un", p, "chat")
  check(smith.ns.db.seen[smith.ns.Orders.key("Quelqu'un", "zz01")].provided == nil, "masque impossible ignoré")
  check(smith.ns.Chat.parse("Cherche artisan : " .. itemLink(2862) .. " <FCO:zz02:1:2:0>").provided == nil, "ancien tag toujours lu")

  local ok, err = pcall(UI.addReagentLines, s)
  check(ok, "infobulle des composants" .. (ok and "" or (" : " .. tostring(err))))
  ok, err = pcall(UI.show, "mine")
  check(ok, "formulaire avec composants" .. (ok and "" or (" : " .. tostring(err))))
  buyer.online = false; smith.online = false; late.online = false
end

section("Interface : construction et affichage des trois onglets")
do
  local ui = newClient("Iris", { ui = true, recipes = { 2000 } })
  fire(ui, "TRADE_SKILL_SHOW"); advance(1)
  local mine = ui.ns.Orders.create(2002, itemLink(2002), 1, 2, 3)
  advance(0.1); pressEnter(ui)
  local o = alice.ns.Orders.create(2000, itemLink(2000), 4, 1, 7)
  advance(0.1); pressEnter(alice)
  ui.ns.Orders.accept(alice.full .. "#" .. o.id)
  advance(0.5)
  local o2 = alice.ns.Orders.create(2001, itemLink(2001), 1, 0, 0)
  advance(0.1); pressEnter(alice)
  for _, tab in ipairs({ "board", "mine", "jobs" }) do
    local ok, err = pcall(ui.ns.UI.show, tab)
    check(ok, "onglet " .. tab .. (ok and "" or (" : " .. tostring(err))))
  end
  check(#ui.ns.Orders.jobs() == 1 and #ui.ns.Orders.board() >= 1 and mine.status == "open", "données affichées : 1 travail, des commandes, 1 commande perso")
  local ok, err = pcall(ui.env.SlashCmdList.FOREVERCRAFTORDER, "nouvelle")
  check(ok, "/fco nouvelle" .. (ok and "" or (" : " .. tostring(err))))
  ui.ns.db.settings.announceTrade = false
  ok, err = pcall(ui.ns.UI.show, "mine")
  check(ok, "formulaire sans l'annonce dans Commerce" .. (ok and "" or (" : " .. tostring(err))))
  local before = #ui.log
  local o3 = ui.ns.Orders.create(2003, itemLink(2003), 1, 0, 0)
  advance(0.1)
  check(o3 and o3.status == "open" and ui.box == nil, "annonce dans Commerce désactivée : rien dans la barre, la commande part quand même")
  ui.ns.Orders.cancel(o3.id)
  ui.ns.db.settings.announceTrade = true
  ok, err = pcall(ui.env.SlashCmdList.FOREVERCRAFTORDER, "options")
  check(ok, "/fco options (fenêtre d'options)" .. (ok and "" or (" : " .. tostring(err))))
  ui.ns.db.settings.language = "EN"
  for _, tab in ipairs({ "board", "mine", "jobs" }) do
    ok, err = pcall(ui.ns.UI.show, tab)
    check(ok, "onglet " .. tab .. " en anglais" .. (ok and "" or (" : " .. tostring(err))))
  end
  ok, err = pcall(ui.ns.Options.refresh)
  check(ok, "options en anglais" .. (ok and "" or (" : " .. tostring(err))))
  local tplBox
  for _, f in ipairs(ui.frames) do
    if rawget(f, "text") == ui.ns.T("LINE_TPL") and rawget(f, "cursor") ~= nil and f.scripts.OnEnterPressed then tplBox = f end
  end
  check(tplBox ~= nil and tplBox.cursor == 0, "options : le message de publication se lit depuis son début (curseur au début)")
end

section("Thème bleu nuit")
do
  local c = newClient("Peintre", { ui = true })
  local Th = c.ns.Theme
  check(Th.ink("|cff40ff40Ouverte|r") == "|cff40ff40Ouverte|r", "fond sombre : les couleurs du chat restent telles quelles")
  local r, g, b = Th.quality(1)
  check(r > 0.9 and g > 0.9 and b > 0.9, "qualité commune : blanc")
  local r2, g2 = Th.quality(2)
  check(g2 > 0.9 and r2 < 0.3, "qualité peu commune : vert")
  local ok, err = pcall(c.ns.UI.show, "mine")
  check(ok, "formulaire au thème bleu nuit" .. (ok and "" or (" : " .. tostring(err))))
  ok, err = pcall(c.ns.Browse.show)
  check(ok, "catalogue au thème bleu nuit" .. (ok and "" or (" : " .. tostring(err))))
  c.online = false
end

section("Catalogue rangé par catégorie")
do
  local c = newClient("Rangeur", { ui = true })
  local B = c.ns.Browse
  local forge = c.ns.CATALOG[1]
  W.kinds[901], W.kinds[902], W.kinds[903] = "Dagues", "Dagues", "Épées à une main"
  local list = {
    { itemID = 901, name = "Dague A", prof = forge }, { itemID = 902, name = "Dague B", prof = forge },
    { itemID = 903, name = "Épée", prof = forge }, { itemID = 904, name = "Truc", prof = forge },
    { spellID = 905, name = "Enchanter des bottes - Agilité", prof = forge },
  }
  local function labels(lines)
    local t = {}
    for _, l in ipairs(lines) do t[#t + 1] = l.head and ("[" .. l.head.label .. " " .. l.head.count .. (l.head.folded and "+" or "-") .. "]") or l.name end
    return table.concat(t, " | ")
  end
  local got = labels(B.layout(list, false))
  local p = c.ns.lang() == "FR" and forge.frFR or forge.enUS
  local want = ("[%s  ·  Dagues 2-] | Dague A | Dague B | [%s  ·  Enchanter des bottes 1-] | Enchanter des bottes - Agilité"
    .. " | [%s  ·  Épées à une main 1-] | Épée | [%s  ·  Autres 1-] | Truc"):format(p, p, p, p)
  check(got == want, "catégories : dagues, enchantement de bottes, épées, « Autres » en dernier (" .. got .. ")")

  B.setFolded(p .. "Dagues", true)
  got = labels(B.layout(list, false))
  check(got:find("[" .. p .. "  ·  Dagues 2+] | [", 1, true) ~= nil and not got:find("Dague A", 1, true), "une catégorie repliée cache ses recettes")
  got = labels(B.layout(list, true))
  check(got:find("Dague A", 1, true) ~= nil, "une recherche ouvre toutes les catégories")
  B.setFolded(p .. "Dagues", false)

  local many = {}
  W.kinds[906] = "Masses à une main"
  for i = 1, 250 do many[i] = { itemID = 906, name = "Masse " .. i, prof = forge } end
  local lines = B.layout(many, false)
  check(#lines == 1 and lines[1].head.folded and lines[1].head.count == 250, "longue liste : catégories repliées au départ")

  -- armor: one more level, by slot, in the order of the character sheet
  c.env.INVTYPE_CHEST, c.env.INVTYPE_HAND, c.env.INVTYPE_FEET = "Torse", "Mains", "Pieds"
  W.kinds[921], W.kinds[922] = { "Cuir", "INVTYPE_FEET" }, { "Cuir", "INVTYPE_ROBE" }
  W.kinds[923], W.kinds[924] = { "Cuir", "INVTYPE_CHEST" }, { "Cuir", "INVTYPE_HAND" }
  W.kinds[925] = { "Conteneur", "INVTYPE_BAG" }
  local armor = {
    { itemID = 921, name = "Bottes", prof = forge }, { itemID = 922, name = "Robe", prof = forge },
    { itemID = 923, name = "Tunique", prof = forge }, { itemID = 924, name = "Gants", prof = forge },
    { itemID = 925, name = "Sac", prof = forge }, { itemID = 901, name = "Dague A", prof = forge },
  }
  got = labels(B.layout(armor, false))
  want = ("[%s  ·  Conteneur 1-] | Sac | [%s  ·  Cuir 4-] | [Torse 2-] | Robe | Tunique | [Mains 1-] | Gants | [Pieds 1-] | Bottes"
    .. " | [%s  ·  Dagues 1-] | Dague A"):format(p, p, p)
  check(got == want, "armure : sous-catégories par emplacement, robe avec le torse ; pas pour les armes ni un seul emplacement (" .. got .. ")")
  local lines = B.layout(armor, false)
  check(lines[4].head and lines[4].head.level == 2 and lines[3].head.level == 1, "les emplacements sont un 2e niveau")
  local bigArmor = {}
  for i = 1, 40 do bigArmor[i] = { itemID = i % 2 == 0 and 921 or 924, name = "Pièce " .. i, prof = forge } end
  got = labels(B.layout(bigArmor, false))
  check(got == ("[%s  ·  Cuir 40-] | [Mains 20+] | [Pieds 20+]"):format(p), "beaucoup de pièces : emplacements repliés au départ (" .. got .. ")")

  -- in each category, from the lowest level needed to use it
  W.levels[931], W.levels[932], W.levels[933] = 40, 12, 0
  W.kinds[931], W.kinds[932], W.kinds[933], W.kinds[934] = "Haches", "Haches", "Haches", "Haches"
  local axes = B.sort({
    { itemID = 931, name = "A hache 40", prof = forge }, { itemID = 934, name = nil, prof = forge },
    { itemID = 932, name = "Z hache 12", prof = forge }, { itemID = 933, name = "M hache 0", prof = forge },
  })
  got = labels(B.layout(axes, false))
  check(got:find("[" .. p .. "  ·  Haches 4-] | M hache 0 | Z hache 12 | A hache 40", 1, true) == 1,
    "triée par niveau d'utilisation, pas par nom (" .. got .. ")")
  check(axes[4].itemID == 934, "un objet dont les données ne sont pas arrivées reste en dernier")

  local ok, err = pcall(B.show)
  check(ok, "catalogue affiché par catégories" .. (ok and "" or (" : " .. tostring(err))))
  c.online = false
end

section("Catalogue : filtre « Utilisable par moi »")
do
  local function client(name, class, level) return newClient(name, { ui = true, class = class, level = level }) end
  -- 941 dague, 942 hache à deux mains, 943 baguette, 944 plaques (torse), 945 mailles, 946 cape,
  -- 947 cuir niveau 50, 948 potion niveau 20, 949 bouclier
  W.kinds[941], W.subs[941] = "Dagues", 15
  W.kinds[942], W.subs[942] = "Haches à deux mains", 1
  W.kinds[943], W.subs[943] = "Baguettes", 19
  W.kinds[944], W.subs[944] = { "Plaques", "INVTYPE_CHEST" }, 4
  W.kinds[945], W.subs[945] = { "Mailles", "INVTYPE_CHEST" }, 3
  W.kinds[946], W.subs[946] = { "Tissu", "INVTYPE_CLOAK" }, 1
  W.kinds[947], W.subs[947], W.levels[947] = { "Cuir", "INVTYPE_HAND" }, 2, 50
  W.levels[948] = 20
  W.kinds[949], W.subs[949] = { "Boucliers", "INVTYPE_SHIELD" }, 6
  local function usable(c)
    local t = {}
    for _, id in ipairs({ 941, 942, 943, 944, 945, 946, 947, 948, 949 }) do
      if c.ns.Browse.usable(id) then t[#t + 1] = id end
    end
    return table.concat(t, " ")
  end
  local mage = client("Magicien", "MAGE", 60)
  check(usable(mage) == "941 943 946 948", "mage 60 : dague, baguette, cape, potion (" .. usable(mage) .. ")")
  local war = client("Guerrier", "WARRIOR", 60)
  check(usable(war) == "941 942 944 945 946 947 948 949", "guerrier 60 : tout sauf la baguette (" .. usable(war) .. ")")
  local young = client("Jeune", "WARRIOR", 30)
  check(usable(young) == "941 942 945 946 948 949", "guerrier 30 : pas de plaques avant 40, ni le cuir niveau 50 (" .. usable(young) .. ")")
  local hunt = client("Chasseur", "HUNTER", 45)
  check(usable(hunt) == "941 942 945 946 948", "chasseur 45 : mailles depuis 40, pas de bouclier (" .. usable(hunt) .. ")")
  check(mage.ns.Browse.usable(nil, 905) == true, "un enchantement reste affiché")
  -- the chip: kept between sessions, the catalog shows it
  local ok, err = pcall(mage.ns.Browse.show)
  check(ok, "catalogue affiché" .. (ok and "" or (" : " .. tostring(err))))
  local chip
  for _, f in ipairs(mage.frames) do if rawget(f, "label") and f.label.text == mage.ns.T("CAT_USABLE") then chip = f end end
  check(chip ~= nil and mage.ns.db.settings.catalogUsable == false, "bouton « Utilisable par moi », éteint au départ")
  ok, err = pcall(chip.scripts.OnClick, chip)
  check(ok and mage.ns.db.settings.catalogUsable == true, "un clic l'allume (gardé dans les réglages)" .. (ok and "" or (" : " .. tostring(err))))
  for _, c in ipairs({ mage, war, young, hunt }) do c.online = false end
end

section("Bouton de la minimap")
do
  local ui = newClient("Mina", { ui = true })
  local b = ui.ns.Minimap.frame()
  check(b ~= nil and b.shown == true, "bouton affiché par défaut")
  local r = b and math.sqrt(b.x * b.x + b.y * b.y) or 0
  check(r > 70 and r < 80, "posé sur le bord de la minimap (rayon " .. math.floor(r) .. ")")
  local ok, err = pcall(b.scripts.OnClick, b, "LeftButton")
  check(ok, "clic gauche : la fenêtre s'ouvre" .. (ok and "" or (" : " .. tostring(err))))
  ok, err = pcall(b.scripts.OnClick, b, "RightButton")
  check(ok, "clic droit : les options s'ouvrent" .. (ok and "" or (" : " .. tostring(err))))
  ok, err = pcall(b.scripts.OnEnter, b)
  check(ok, "infobulle" .. (ok and "" or (" : " .. tostring(err))))
  -- dragged to the right of the minimap: it slides to angle 0
  b.scripts.OnDragStart(b)
  ui.cursor[1], ui.cursor[2] = 650, 400
  b.scripts.OnUpdate(b)
  b.scripts.OnDragStop(b)
  check(math.abs(ui.ns.db.settings.minimapAngle) < 0.01 and b.x > 70 and math.abs(b.y) < 0.01, "glissé à droite : angle 0 gardé dans les réglages")
  check(b.scripts.OnUpdate == nil, "le glisser s'arrête au relâchement")
  ui.env.SlashCmdList.FOREVERCRAFTORDER("minimap")
  check(ui.ns.db.settings.minimapHide == true and b.shown == false, "/fco minimap le cache")
  ui.env.SlashCmdList.FOREVERCRAFTORDER("minimap")
  check(ui.ns.db.settings.minimapHide == false and b.shown == true, "/fco minimap le remontre")
  ok, err = pcall(ui.ns.Options.refresh)
  check(ok, "case de la minimap dans les options" .. (ok and "" or (" : " .. tostring(err))))
  ui.online = false
end

section("Offres de services : un artisan propose une recette")
do
  local alchi = newClient("Alchi", { ui = true, profession = "Alchimie", classicRecipes = {
    { name = "Transmutations", kind = "header" },
    { name = "Transmutation : Arcanite", kind = "optimal", item = 12360, cd = 7200 },
    { name = "Potion", kind = "easy", item = 118 },
  } })
  fire(alchi, "TRADE_SKILL_SHOW"); advance(1)
  local A = alchi.ns.Offers
  local left = alchi.ns.Recipes.cooldownLeft(12360)
  check(left > 7000 and left <= 7200 and alchi.ns.Recipes.cooldownLeft(118) == 0, "le temps de recharge de la transmutation est lu")

  local buyer = newClient("Acheteur", { ui = true })
  local o, err = A.create(2000, itemLink(2000), 5, 1)
  check(not o and err and err:find("connais pas", 1, true), "une recette inconnue ne peut pas être proposée")
  o = A.create(12360, itemLink(12360), 5, 1)
  advance(0.1)
  local box = alchi.box or ""
  check(o and o.status == "open" and box:find("<FCO+", 1, true) and box:find("5 po", 1, true)
    and box:find("compos à apporter", 1, true) and box:find("dispo dans 2 h", 1, true), "la ligne d'offre : " .. box)
  local ordersBefore = #buyer.ns.Orders.board()
  pressEnter(alchi)
  check(o.status == "open" and table.concat(alchi.log, "\n"):find("Offre publiée", 1, true), "l'offre est en ligne dès sa création")
  local s = buyer.ns.Offers.board()[1]
  check(s and s.owner == alchi.full and s.itemID == 12360 and s.price == 5 and s.mats == 1, "l'acheteur voit l'offre")
  check(s and math.abs(buyer.ns.Offers.waitLeft(s) - 7200) <= 60, "et quand elle sera dispo (dans 2 h)")
  check(#buyer.ns.Orders.board() == ordersBefore, "une offre n'est pas lue comme une commande")
  check(#buyer.ns.Offers.board(function(x) return buyer.ns.Offers.waitLeft(x) <= 0 end) == 0, "filtre « dispo maintenant »")

  -- no spam: the same offer waits 10 minutes before it can be posted again
  A.republish(o.id)
  advance(0.1)
  check(alchi.box == nil and lastLog(alchi):find("Attends", 1, true), "republier tout de suite est refusé")
  local o2, err2 = A.create(12360, itemLink(12360), 7, 1)
  check(not o2 and err2 and err2:find("il y a peu", 1, true), "la reproposer tout de suite aussi")

  -- the buyer has a recipe list of Alchi without the transmute: the offer is hidden, and a
  -- fresh list is asked when the offer comes again; it backs the offer
  buyer.ns.db.crafters = buyer.ns.db.crafters or {}
  buyer.ns.db.crafters[alchi.full] = { at = W.server, keys = { [118] = true } }
  check(#buyer.ns.Offers.board() == 0, "une offre que la liste de recettes ne confirme pas est masquée")
  advance(660)
  A.republish(o.id)
  advance(0.1); pressEnter(alchi)
  advance(10)
  s = buyer.ns.Offers.board()[1]
  check(s and buyer.ns.Offers.verified(s) == true, "liste à jour demandée à l'artisan : recette vérifiée")

  -- windows build with offers in them
  local ok1, e1 = pcall(buyer.ns.UI.show, "offers")
  alchi.ns.UI.setMode("offer")
  local ok2, e2 = pcall(alchi.ns.UI.show, "mine")
  alchi.ns.UI.useCraft(itemLink(12360), "offer")
  check(ok1 and ok2 and alchi.ns.UI.formMode() == "offer", "onglet Offres et formulaire d'offre" .. (ok1 and "" or (" : " .. tostring(e1))) .. (ok2 and "" or (" : " .. tostring(e2))))
  local ok3, e3 = pcall(alchi.ns.Browse.show)
  check(ok3, "catalogue avec le bouton Proposer" .. (ok3 and "" or (" : " .. tostring(e3))))
  -- opened from the offer form: only this character's recipes
  local B = alchi.ns.Browse
  local all = #B.results("")
  B.show("offer")
  local mineList = B.results("")
  local onlyKnown = #mineList > 0
  for _, e in ipairs(mineList) do onlyKnown = onlyKnown and alchi.ns.Recipes.canCraft(e.itemID, e.spellID) == true end
  check(B.onlyMine() and onlyKnown and #mineList < all, ("catalogue « Mes recettes » : %d sur %d"):format(#mineList, all))
  B.show()
  check(B.onlyMine(), "rouvert sans mode : le filtre reste")
  B.show("order")
  check(not B.onlyMine() and #B.results("") == all, "rouvert pour une commande : toutes les recettes")

  -- relayed by the sync to a player who was not there
  local p, at = A.unpack(A.pack({ id = "ab12", itemID = 12360, price = 50, mats = 2, provided = 3, postedAt = W.server - 100,
    readyAt = W.server + 3600, owner = "Autre-Realm" }, W.server), W.server)
  check(p and p.itemID == 12360 and p.price == 50 and p.mats == 2 and p.provided == 3 and math.abs(at - (W.server - 100)) <= 1
    and math.abs(p.readyAt - (W.server + 3600)) <= 1, "compact : une offre fait l'aller-retour")
  local late = newClient("Tardif", { db = { peers = { [buyer.full] = W.server } } })
  advance(25)
  s = late.ns.Offers.board()[1]
  check(s and s.owner == alchi.full and (s.via == "sync" or s.via == "push") and s.price == 5 and math.abs(late.ns.Offers.waitLeft(s) - buyer.ns.Offers.waitLeft(buyer.ns.Offers.board()[1])) <= 2,
    "synchro : l'offre arrive avec son temps de recharge")

  -- gone after an hour without a new post
  advance(3700)
  buyer.ns.Offers.cleanup()
  check(#buyer.ns.Offers.board() == 0, "une offre non republiée disparaît après une heure")
  for _, c in ipairs({ alchi, buyer, late }) do c.online = false end
end

section("Réserver une offre")
do
  local alchi = newClient("Alchimiste", { ui = true, profession = "Alchimie", classicRecipes = {
    { name = "Transmutation : Arcanite", kind = "optimal", item = 12360 } } })
  fire(alchi, "TRADE_SKILL_SHOW"); advance(1)
  local buyer = newClient("Reserveur", { ui = true })
  local buyer2 = newClient("Retardataire", { ui = true })
  local buyer3 = newClient("Curieux", { ui = true })
  local A = alchi.ns.Offers
  local o = A.create(12360, itemLink(12360), 5, 1)
  advance(0.1); pressEnter(alchi)
  local k = A.key(alchi.full, o.id)
  local function orderOf(c)
    for _, x in pairs(c.ns.Orders.own()) do if x.offer == o.id then return x end end
  end

  buyer.ns.Offers.reserve(k)
  check(orderOf(buyer) and orderOf(buyer).status == "reserving", "l'acheteur réserve : sa commande attend la réponse")
  advance(1)
  local mine = orderOf(buyer)
  check(mine and mine.status == "taken" and mine.taker == alchi.full and mine.qty == 1 and mine.tip == 5,
    "l'artisan confirme : la réservation devient une commande prise")
  check(lastLog(buyer):find("confirme ta réservation", 1, true), "l'acheteur est prévenu")
  local job = alchi.ns.Orders.jobs()[1]
  check(job and job.owner == buyer.full and job.offer == o.id and A.reservedBy(o) == buyer.full,
    "l'artisan l'a dans ses travaux, l'offre est réservée")
  check(#buyer.ns.Offers.board() == 0, "l'offre réservée quitte la liste de l'acheteur")

  -- a second buyer is too late
  buyer2.ns.Offers.reserve(k)
  advance(1)
  check(not orderOf(buyer2) and lastLog(buyer2):find("déjà réservée", 1, true) and #buyer2.ns.Offers.board() == 0,
    "un second acheteur : « déjà réservée », l'offre disparaît de sa liste")
  -- a buyer who only looks: the check while the Offers tab is open hides it
  check(#buyer3.ns.Offers.board() == 1, "un troisième la voit encore")
  buyer3.ns.Offers.verifyBoard()
  advance(1)
  check(#buyer3.ns.Offers.board() == 0, "la vérification de l'onglet Offres la retire")

  -- the windows, with these rows in them
  local ok1, e1 = pcall(buyer.ns.UI.show, "mine")
  local ok2, e2 = pcall(alchi.ns.UI.show, "jobs")
  local ok3, e3 = pcall(alchi.ns.UI.show, "mine")
  check(ok1 and ok2 and ok3, "fenêtres avec la réservation" .. (ok1 and "" or (" : " .. tostring(e1)))
    .. (ok2 and "" or (" : " .. tostring(e2))) .. (ok3 and "" or (" : " .. tostring(e3))))

  -- done: the crafter's job goes, the offer can be reserved again
  buyer.ns.Orders.complete(mine.id)
  advance(1)
  local told = false
  for i = math.max(1, #alchi.log - 3), #alchi.log do told = told or alchi.log[i]:find("terminée", 1, true) ~= nil end
  check(#alchi.ns.Orders.jobs() == 0 and A.reservedBy(o) == nil and told,
    "terminée : le travail disparaît, l'offre est libre")

  -- posted again, reserved by the second buyer, given up by the crafter
  advance(660)
  A.republish(o.id); advance(0.1); pressEnter(alchi)
  buyer2.ns.Offers.reserve(k)
  advance(1)
  local o2 = orderOf(buyer2)
  check(o2 and o2.status == "taken", "republiée : le second acheteur la réserve")
  alchi.ns.Orders.release(alchi.ns.Orders.key(buyer2.full, o2.id))
  advance(1)
  check(not orderOf(buyer2) and lastLog(buyer2):find("a annulé ta réservation", 1, true) and A.reservedBy(o) == nil,
    "l'artisan abandonne : la réservation s'arrête (pas de commande à republier)")

  -- the buyer cancels while waiting: the crafter's answer ends the job at once
  buyer.ns.Offers.onSeen(alchi.full, { id = o.id, itemID = 12360, price = 5, mats = 1 }, "chat")
  buyer.ns.Offers.reserve(k)
  buyer.ns.Orders.cancel(orderOf(buyer).id)
  advance(2)
  check(not orderOf(buyer) and #alchi.ns.Orders.jobs() == 0 and A.reservedBy(o) == nil,
    "annulée pendant l'attente : rien ne reste chez l'artisan")

  -- crafter offline, and a crafter whose addon does not answer
  local buyer4 = newClient("Patient", { ui = true })
  buyer4.ns.Offers.onSeen(alchi.full, { id = o.id, itemID = 12360, price = 5, mats = 1 }, "chat")
  alchi.online = false
  buyer4.ns.Offers.reserve(k)
  advance(1)
  check(not orderOf(buyer4) and lastLog(buyer4):find("pas connecté", 1, true), "artisan hors ligne : réservation annulée")
  local mute = newClient("Muet", { addon = false })
  buyer4.ns.Offers.onSeen(mute.full, { id = "zz99", itemID = 12360, price = 5, mats = 1 }, "chat")
  buyer4.ns.Offers.reserve(buyer4.ns.Offers.key(mute.full, "zz99"))
  advance(16)
  local left = 0
  for _, x in pairs(buyer4.ns.Orders.own()) do if x.offer == "zz99" then left = left + 1 end end
  check(left == 0 and lastLog(buyer4):find("Pas de réponse", 1, true), "pas de réponse en 15 s : réservation abandonnée")
  for _, c in ipairs({ buyer, buyer2, buyer3, buyer4, mute }) do c.online = false end
end

section("Artisans : métiers et niveaux partagés pendant la synchro")
do
  local smith = newClient("Forgeur", { ui = true, profession = "Forge", classicRecipes = {
    { name = "Matériaux", kind = "header" }, { name = "Barre", kind = "easy", item = 2841 } } })
  local A = smith.ns.Artisans
  fire(smith, "TRADE_SKILL_SHOW"); advance(1)
  local sk = smith.ns.char.skills
  check(sk and sk[164] and sk[164][1] == 75 and sk[164][2] == 150, "fenêtre de métier : Forge 75/150 lu")
  -- the character's skill list (classic API): professions only, by their name
  local lines = { { "Métiers", true }, { "Forge", false, 80, 150 }, { "Minage", false, 120, 150 },
                  { "Compétences d'armes", true }, { "Épées", false, 200, 300 } }
  smith.env.GetNumSkillLines = function() return #lines end
  smith.env.GetSkillLineInfo = function(i) local l = lines[i]; return l[1], l[2], nil, l[3], 0, 0, l[4] end
  fire(smith, "SKILL_LINES_CHANGED"); advance(2)
  sk = smith.ns.char.skills
  local n = 0
  for _ in pairs(sk) do n = n + 1 end
  check(n == 2 and sk[164][1] == 80 and sk[186][1] == 120, "liste des compétences : Forge 80, Minage 120, pas les armes")
  check(A.encode(sk) == "164.80.150,186.120.150", "format : métier.niveau.max, par identifiant")
  local d = A.decode("164.80.150,186.120.150")
  check(d and d[186][2] == 150 and A.decode("") ~= nil, "relu à l'identique (vide accepté)")
  check(A.decode("999.1.2") == nil and A.decode("164.200.150") == nil and A.decode("164.x.150") == nil, "métier inconnu ou niveau impossible : refusé")

  -- a buyer (with a profession of its own) syncs with the smith
  local buyer = newClient("Acheteuse", { ui = true, recipes = { 2000 } })
  fire(buyer, "TRADE_SKILL_SHOW"); advance(1)
  buyer.ns.char.role = "buyer"
  buyer.ns.char.skills = { [197] = { 50, 75 } }
  buyer.ns.db.peers[smith.full] = W.server
  buyer.ns.Orders.requestSync(false)
  advance(30)
  local list = buyer.ns.Artisans.list()
  check(#list == 1 and list[1].name == smith.full and list[1].skills[164][1] == 80 and not list[1].relay,
    "l'acheteuse voit le forgeron, ses métiers et niveaux")
  local known = smith.ns.db.artisans and smith.ns.db.artisans[buyer.full]
  check(known and next(known.skills) == nil and #A.list() == 0, "l'acheteuse n'apparaît pas chez le forgeron")
  smith.ns.db.peers[buyer.full] = W.server
  advance(200)
  smith.ns.Orders.requestSync(false)
  advance(30)
  check(smith.ns.db.crafters == nil or smith.ns.db.crafters[buyer.full] == nil, "une acheteuse n'envoie pas sa liste de recettes")
  check(#A.list() == 0, "toujours pas listée après sa réponse à une synchro")

  -- a third player knows only the buyer: a player the buyer heard of an hour ago comes relayed
  -- (the smith too, then directly: the buyer names him as a contact)
  buyer.ns.db.artisans["Lointain-Realm"] = { at = W.server - 3600, skills = { [171] = { 250, 300 } } }
  local third = newClient("Tiers", { ui = true })
  third.ns.db.peers[buyer.full] = W.server
  third.ns.Orders.requestSync(false)
  advance(30)
  local T3 = third.ns.Artisans
  local far = third.ns.db.artisans["Lointain-Realm"]
  check(far and far.relay and far.skills[171][1] == 250 and math.abs(W.server - 3600 - far.at) < 60,
    "relayé : le tiers connaît un joueur par l'acheteuse, avec l'âge de la nouvelle")
  local direct = third.ns.db.artisans[smith.full]
  check(direct and not direct.relay and direct.skills[186][1] == 120, "le forgeron, présenté comme contact, l'a dit lui-même")
  check(#T3.list() == 2 and not third.ns.db.artisans[buyer.full].skills[197], "l'acheteuse n'est pas listée chez le tiers")
  third.ns.Comm.dispatch("Inconnu-Realm", "MR:Faux-Realm:0:164.10.20")
  check(third.ns.db.artisans["Faux-Realm"] == nil, "un relais non demandé est ignoré")
  third.ns.Comm.dispatch(buyer.full, "MR:" .. smith.full .. ":zz:164.1.150")
  check(third.ns.db.artisans[smith.full].skills[164][1] == 80, "une nouvelle plus ancienne ne remplace pas la récente")
  local relays = smith.ns.Artisans.relays("Personne-Realm")
  check(#relays == 0, "on ne relaie pas un joueur sans métier listé")

  -- search: a name, or the start of a profession, in either language
  local res, skill = T3.search("forge")
  check(#res == 1 and res[1].name == smith.full and skill == 164, "recherche « forge » : le métier, et le forgeron")
  res, skill = T3.search("min")
  check(#res == 1 and skill == 186, "recherche « min » : Minage")
  res, skill = T3.search("alch")
  check(#res == 1 and res[1].name == "Lointain-Realm" and skill == 171, "recherche « alch » : l'alchimiste relayé")
  res, skill = T3.search("tailor")
  check(#res == 0 and skill == 197, "recherche « tailor » (anglais) : Couture, personne")
  check(#T3.search("forgeu") == 1 and #T3.search("zzz") == 0, "recherche par nom")
  check(T3.skillsText(smith.ns.char.skills) == "Minage 120/150 · Forge 80/150", "texte : le plus haut niveau d'abord")
  check(T3.skillsText(smith.ns.char.skills, 164):find("^Forge") ~= nil, "le métier recherché en premier")

  -- online or not (the smith answered the sync a while ago)
  advance(130)
  T3.ping({ smith.full })
  check(T3.onlineState(smith.full) == "asking", "on demande s'il est en ligne")
  advance(10)
  check(T3.onlineState(smith.full) == "online", "il répond : en ligne")
  smith.online = false
  T3.ping({ smith.full })
  advance(10)
  check(T3.onlineState(smith.full) == "online", "pas redemandé tout de suite")
  advance(130)
  T3.ping({ smith.full })
  advance(10)
  check(T3.onlineState(smith.full) == "offline", "« joueur introuvable » : hors ligne")
  check(#T3.search("", true) == 0 and #T3.search("", false) == 2, "filtre « En ligne seulement »")
  smith.online = true

  -- the tab
  local ok, err = pcall(third.ns.UI.show, "artisans")
  check(ok and third.ns.UI.currentTab() == "artisans", "onglet Artisans" .. (ok and "" or (" : " .. tostring(err))))
  third.ns.db.settings.language = "EN"
  ok, err = pcall(third.ns.UI.refresh)
  check(ok, "onglet Artisans en anglais" .. (ok and "" or (" : " .. tostring(err))))
  third.ns.db.settings.language = nil
  local row
  for _, f in ipairs(third.frames) do
    if rawget(f, "tip") and f.scripts.OnEnter then row = f end
  end
  ok, err = pcall(row and row.scripts.OnEnter or error, row)
  check(ok, "info-bulle d'un artisan" .. (ok and "" or (" : " .. tostring(err))))

  -- the buyer's window: no orders to make, orders only in the form
  ok, err = pcall(buyer.ns.UI.show, "board")
  check(ok and buyer.ns.UI.currentTab() ~= "board" and buyer.ns.UI.currentTab() ~= "jobs",
    "acheteuse : pas d'onglet Commandes ni Mes travaux" .. (ok and "" or (" : " .. tostring(err))))
  buyer.ns.UI.setMode("offer")
  buyer.ns.UI.show("mine")
  check(buyer.ns.UI.formMode() == "order", "acheteuse : le formulaire passe des commandes, pas d'offres")
  ok = pcall(buyer.ns.UI.show, "artisans")
  check(ok and buyer.ns.UI.currentTab() == "artisans", "acheteuse : onglet Artisans")
  local o = alice.ns.Orders.create(2000, itemLink(2000), 1, 0, 0)
  advance(0.1); pressEnter(alice)
  check(not table.concat(buyer.log, " "):find("Nouvelle commande que tu peux", 1, true), "acheteuse : pas prévenue des commandes à faire")
  alice.ns.Orders.cancel(o.id); advance(0.5)
  -- a crafter: offers only, no offers tab
  smith.ns.char.role = "crafter"
  smith.ns.UI.setMode("order")
  ok, err = pcall(smith.ns.UI.show, "offers")
  check(ok and smith.ns.UI.currentTab() ~= "offers", "artisan : pas d'onglet Offres" .. (ok and "" or (" : " .. tostring(err))))
  smith.ns.UI.show("mine")
  check(smith.ns.UI.formMode() == "offer", "artisan : le formulaire propose des offres")
  smith.ns.char.role = nil
  check(smith.ns.role() == "both", "sans choix : les deux")
  for _, c in ipairs({ smith, buyer, third }) do c.online = false end
end

section("Artisans : voir les recettes d'un joueur")
do
  local recipes = { { name = "Pierres", kind = "header" }, { name = "Pierre", kind = "easy", item = 2862 },
                    { name = "Bracelets", kind = "optimal", enchant = 7418 } }
  local ench = newClient("Enchanteur", { classicRecipes = recipes, profession = "Forge" })
  fire(ench, "TRADE_SKILL_SHOW"); advance(1)
  ench.ns.char.skills = { [164] = { 100, 150 }, [333] = { 120, 150 }, [182] = { 150, 150 } }
  -- known only through another player: levels, no recipe list
  local viewer = newClient("Curieux", { ui = true })
  local A, B = viewer.ns.Artisans, viewer.ns.Browse
  viewer.ns.db.artisans[ench.full] = { at = W.server - 60, relay = true, skills = ench.ns.char.skills }
  check(A.recipeState(ench.full) == nil and A.crafts(ench.ns.char.skills), "relayé : pas encore de liste de recettes")
  check(not A.crafts({ [182] = { 100, 150 }, [393] = { 50, 75 } }), "récolte seulement : pas de bouton Recettes")
  check(A.firstCraft(A.sorted({ [182] = { 150, 150 }, [164] = { 10, 75 } })) == 164, "le premier métier qui fabrique")
  local ok, err = pcall(viewer.ns.UI.show, "artisans")
  check(ok, "onglet Artisans" .. (ok and "" or (" : " .. tostring(err))))
  local function button(label)
    for _, f in ipairs(viewer.frames) do
      if rawget(f, "text") == label and f.scripts.OnClick then return f end
    end
  end
  local ask = button(viewer.ns.T("ART_BTN_ASK"))
  check(ask ~= nil, "bouton « Demander » sur sa ligne")
  ok, err = pcall(ask.scripts.OnClick, ask)
  check(ok and A.recipeState(ench.full) == "asking", "un clic lui demande sa liste" .. (ok and "" or (" : " .. tostring(err))))
  viewer.ns.UI.refresh()
  check(button(viewer.ns.T("ART_BTN_ASKING")) ~= nil, "le bouton attend la réponse")
  advance(6)
  check(A.recipeState(ench.full) == "known" and viewer.ns.Crafters.count(ench.full) == 2, "sa liste est arrivée (2 recettes)")
  check(B.crafter() == ench.full, "le catalogue s'ouvre sur ses recettes")
  local sel = viewer.ns.CATALOG[B.selected()]
  check(sel and sel.skillLine == 333, "sur son meilleur métier qui fabrique : Enchantement")
  local list = B.results("")
  check(#list == 1 and list[1].spellID == 7418, "seulement ce qu'il sait faire dans ce métier")
  B.showCrafter(ench.full, 164)
  list = B.results("")
  check(viewer.ns.CATALOG[B.selected()].skillLine == 164 and #list == 1 and list[1].itemID == 2862, "Forge : la Pierre à aiguiser")
  local chip
  for _, f in ipairs(viewer.frames) do
    if rawget(f, "label") and f.label.text == viewer.ns.T("CAT_CRAFTER_CHIP", ench.name) then chip = f end
  end
  ok, err = pcall(chip and chip.scripts.OnClick or error, chip)
  check(ok and B.crafter() == nil and #B.results("") > 100, "un clic sur son nom : tout le catalogue" .. (ok and "" or (" : " .. tostring(err))))
  viewer.ns.UI.refresh()
  check(button(viewer.ns.T("ART_BTN_RECIPES")) ~= nil, "le bouton devient « Recettes »")
  B.showCrafter(ench.full, 164)
  B.show()
  check(B.crafter() == nil, "le bouton Catalogue rouvre tout le catalogue")

  -- offline: the server says so, the button waits for them
  local absent = newClient("Absent", {})
  absent.online = false
  A.askRecipes(absent.full, 164)
  advance(5)
  check(A.recipeState(absent.full) == "offline", "hors ligne : la demande attendra")
  A.heard(absent.full)
  check(A.recipeState(absent.full) == nil, "de retour en ligne : on peut redemander")
  -- online, no answer (a buyer sends no list)
  local mute = newClient("Muet", {})
  mute.ns.char.role = "buyer"
  A.askRecipes(mute.full, 164)
  advance(12)
  check(A.recipeState(mute.full) == "none", "pas de réponse : « Réessayer »")
  for _, c in ipairs({ ench, viewer, mute }) do c.online = false end
end

section("Transmutations : on achète le CD de l'alchimiste")
do
  local recipes = { { name = "Transmutations", kind = "header" },
    { name = "Arcanite", kind = "easy", item = 12360, cd = 36000, reagents = { 12359, 12363 } },
    { name = "Terre en eau", kind = "easy", item = 7080, reagents = { 7076 } },
    { name = "Non-mort en eau", kind = "easy", item = 7080, reagents = { 12808 } } }
  local alch = newClient("Alchimiste", { ui = true, classicRecipes = recipes, profession = "Alchimie" })
  alch.env.TradeSkillFrame.shown = true
  fire(alch, "TRADE_SKILL_SHOW"); advance(1)
  local buyer = newClient("Commanditaire", { ui = true })
  local N = buyer.ns
  check(N.isTransmute(12360) and N.isTransmute(7080) and N.isTransmute(7068), "transmutations : arcanite, essences, feu élémentaire")
  check(not N.isTransmute(3577) and not N.isTransmute(6037), "pas les barres d'or ni de vrai-argent (fondues aussi)")
  check(N.isChoice(7080) and N.isChoice(7076) and not N.isChoice(12360), "essence d'eau : de la terre ou du non-mort")
  local list = N.reagents(7080)
  check(list and #list == 2 and list[1].id == 7076 and list[2].id == 12808, "ses composants : l'un ou l'autre")
  check(N.craftLabel({ itemID = 12360 }, "[Barre]") == "Transmutation : [Barre]" and N.craftLabel({ itemID = 2862 }, "[P]") == "[P]",
    "libellé « Transmutation : » seulement pour elles")
  check(alch.ns.Browse.category({ itemID = 12360 }) == "Transmutation", "catalogue : rangées dans « Transmutation »")

  -- the form: a transmute's mats are the buyer's; an essence, the one brought
  local UI = N.UI
  UI.show("mine")
  UI.setMode("order")
  UI.setMats(0)
  UI.useCraft(itemLink(12360)); UI.refresh()
  local m, mask = UI.formMats()
  check(m == 1, "arcanite : compos fournies par défaut")
  UI.useCraft(itemLink(7080)); UI.refresh()
  m, mask = UI.formMats()
  check(m == 2 and mask == 1, "essence d'eau : la première essence choisie")
  UI.toggleReagent(2)
  m, mask = UI.formMats()
  check(m == 2 and mask == 2, "un clic sur l'autre : celle-ci seulement")
  UI.toggleReagent(2)
  m, mask = UI.formMats()
  check(m == 0 and mask == 0, "re-clic : aucune")
  UI.setMats(1)
  m, mask = UI.formMats()
  check(m == 2 and mask == 1, "« fournies » : une seule essence")

  -- the order: its line, what the alchemist reads
  local o = N.Orders.create(7080, itemLink(7080), 2, 2, 3, nil, 2)
  advance(0.1)
  check(buyer.box and buyer.box:find("transmutation " .. itemLink(7080), 1, true) ~= nil, "la ligne dit « transmutation »")
  check(buyer.box:find("compos fournies (Objet 12808)", 1, true) ~= nil, "et quelle essence est apportée")
  pressEnter(buyer)
  local s = alch.ns.db.seen[buyer.full .. "#" .. o.id]
  check(s and alch.ns.chosenReagent(s) == 12808, "l'alchimiste sait quelle essence arrive")
  local ok, err = pcall(alch.ns.UI.addReagentLines, s)
  check(ok, "infobulle : l'essence apportée" .. (ok and "" or (" : " .. tostring(err))))
  local a = N.Orders.create(12360, itemLink(12360), 1, 1, 10)
  advance(0.1); pressEnter(buyer)
  -- the board: the alchemist's cooldown
  alch.ns.UI.show("board")
  local texts = {}
  for _, f in ipairs(alch.frames) do
    local t = rawget(f, "text")
    if type(t) == "string" then texts[#texts + 1] = t end
  end
  local all = table.concat(texts, "\n")
  check(all:find("Transmutation : " .. itemLink(12360), 1, true) ~= nil, "liste : « Transmutation : [Barre d'arcanite] »")
  check(all:find("CD dans 10 h", 1, true) ~= nil and all:find("CD prêt", 1, true) ~= nil, "CD de l'arcanite dans 10 h, celui de l'eau prêt")
  -- the job: the recipe using the essence brought
  alch.selected = nil
  alch.ns.Recipes.showRecipe(7080, nil, 2, alch.ns.chosenReagent(s))
  check(alch.selected and alch.selected.name == "Non-mort en eau", "clic sur le travail : la recette de l'essence apportée")
  alch.selected = nil
  alch.ns.Recipes.showRecipe(7080, nil, 1)
  check(alch.selected and alch.selected.name == "Terre en eau", "sans précision : la première")
  N.Orders.cancel(o.id); N.Orders.cancel(a.id); advance(0.5)
  buyer.ns.db.settings.language = "EN"
  ok, err = pcall(buyer.ns.UI.refresh)
  check(ok and buyer.ns.Chat.line(a):find("transmute ", 1, true) ~= nil, "en anglais : « transmute »" .. (ok and "" or (" : " .. tostring(err))))
  buyer.ns.db.settings.language = nil
  alch.online = false; buyer.online = false
end

section("Assistant de configuration")
do
  local c = newClient("Novice", { ui = true })
  local S = c.ns.Setup
  check(S.needed() and not c.ns.db.setupDone, "premier lancement : l'assistant est à faire")
  local ok, err = pcall(advance, 6)
  check(ok, "il s'ouvre tout seul à la connexion" .. (ok and "" or (" : " .. tostring(err))))
  for step = 1, 3 do
    ok, err = pcall(S.show, step)
    check(ok, "étape " .. step .. (ok and "" or (" : " .. tostring(err))))
  end
  c.ns.db.settings.language = "EN"
  ok, err = pcall(S.show, 3)
  check(ok, "assistant en anglais" .. (ok and "" or (" : " .. tostring(err))))
  c.ns.db.settings.language = nil
  S.refresh()
  -- the cards: a click chooses at once
  local clicked = 0
  for _, f in ipairs(c.frames) do
    local t = rawget(f, "title")
    if t and type(t) == "table" and rawget(t, "text") == c.ns.T("ROLE_buyer") and f.scripts.OnClick then
      f.scripts.OnClick(f); clicked = clicked + 1
    end
  end
  check(clicked == 1 and c.ns.role() == "buyer", "carte « Acheteur » : le rôle est choisi")
  for _, f in ipairs(c.frames) do
    local t = rawget(f, "title")
    if t and type(t) == "table" and rawget(t, "text") == c.ns.T("SETUP_ADDON") and f.scripts.OnClick then
      f.scripts.OnClick(f)
    end
  end
  advance(2)
  check(c.ns.db.settings.announceTrade == false and c.ns.Channel.id() == nil, "carte « Addon seulement » : plus d'annonce dans Commerce, aucun canal rejoint")
  ok, err = pcall(S.finish)
  check(ok and c.ns.db.setupDone and not S.needed(), "Terminer : l'assistant ne revient plus" .. (ok and "" or (" : " .. tostring(err))))
  -- a character that never chose: closing keeps "both"
  local d = newClient("Presse", { ui = true })
  d.ns.Setup.done()
  check(d.ns.char.role == "both" and not d.ns.Setup.needed(), "fermé sans choisir : les deux")
  ok, err = pcall(d.env.SlashCmdList.FOREVERCRAFTORDER, "assistant")
  check(ok, "/fco assistant" .. (ok and "" or (" : " .. tostring(err))))
  ok, err = pcall(d.ns.Options.refresh)
  check(ok, "options avec le rôle" .. (ok and "" or (" : " .. tostring(err))))
  c.online = false; d.online = false
end

section("Toutes les clés existent dans les deux langues")
do
  local L = alice.ns._LOCALES
  local missing = {}
  for k in pairs(L.FR) do if not L.EN[k] then missing[#missing + 1] = "EN:" .. k end end
  for k in pairs(L.EN) do if not L.FR[k] then missing[#missing + 1] = "FR:" .. k end end
  check(#missing == 0, "aucune clé manquante " .. table.concat(missing, " "))
  -- every T("KEY") used in the code exists
  local used = {}
  for _, file in ipairs({ "Core.lua", "Channel.lua", "Chat.lua", "Orders.lua", "Recipes.lua", "Theme.lua", "UI.lua", "Options.lua", "Minimap.lua", "Browse.lua", "Crafters.lua", "Offers.lua", "Artisans.lua", "Setup.lua", "Network.lua" }) do
    local fh = assert(io.open(ADDON_DIR .. "/" .. file))
    local src = fh:read("*a"); fh:close()
    for key in src:gmatch("T%(\"([%w_]+)\"[,%)]") do used[key] = file end -- not "TAB_" .. t
  end
  local unknown = {}
  for key, file in pairs(used) do if not L.FR[key] then unknown[#unknown + 1] = key .. " (" .. file .. ")" end end
  check(#unknown == 0, "toutes les clés utilisées sont traduites " .. table.concat(unknown, " "))
end

io.write(("\n%d vérifications, %d échec(s)\n"):format(W.checks, W.failures))
os.exit(W.failures == 0 and 0 or 1)
