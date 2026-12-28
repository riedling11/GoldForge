-- GoldForge: Farm
-- Loot logger (your own kills) + rankings for the Mobs, Fishing and Gathering tabs.
--
-- Theoretical rates (editable with /goldforge rate):
--   mobs    60 kills/hour         fishing 200 casts/hour
--   herbs   40 nodes/hour x 1.5 herbs per node
-- Your own measured numbers replace the theory once there's enough of them:
--   a mob with >= 30 looted kills uses your value per kill; with >= 10 minutes
--   of farming time it also uses your kills per hour.
--
-- Rare drops (< 2% chance) are listed in tooltips but left out of every average.
-- Item value: gray items at vendor price, everything else at a CONSERVATIVE AH
-- price after the AH cut: the lower of today's price and the 14-day average, so
-- one overpriced listing can't make a mob look like a gold mine. Vendor price if
-- the AH has none. Each drop is assumed to be 1 item.
-- Market depth: if farming would produce more of an item per hour than are
-- listed on the AH right now, the row is flagged (the market may not absorb it).
-- Mob ranks: rare, rare elite and boss come from ForeverDB (field 13); elites
-- are learned in game (UnitClassification). Elites use eliteSpeed x the theory
-- kill rate; rares, rare elites and bosses are one-spawn: per kill only, no /hour.

local ADDON, ns = ...
local F = {}
ns.Farm = F

local HERBALISM, MINING, FISHING = 182, 186, 356
-- node-based gathering professions: data key, skill line, display name, what you gather
F.GATHER = {
  { slug = "herbalism", skillLine = HERBALISM, name = "Herbalism", kind = "Herbs", what = "herb" },
  { slug = "mining",    skillLine = MINING,    name = "Mining",    kind = "Mining", what = "ore" },
}
local MONEY_SLOT = (Enum and Enum.LootSlotType and Enum.LootSlotType.Money) or LOOT_SLOT_MONEY or 2
local OWN_MIN_KILLS = 30
local OWN_COIN_KILLS = 3   -- looted kills of a mob before its own coin average is used
local NO_COIN_TYPES = { Beast = true, Critter = true } -- Classic: these never drop coin
local OWN_MIN_SECONDS = 600
local OWN_NORATE_KILLS = 5 -- mobs with no known drop rates: your own loot counts from this many kills
local SESSION_GAP = 300   -- seconds between kills that still count as one farming session
local GAP_CAP = 120       -- longest gap credited as farming time

------------------------------------------------------------------------
-- helpers
------------------------------------------------------------------------

local function rareCutoff()
  return (ns.FarmMeta and ns.FarmMeta.rareCutoff) or 2
end

local function myFaction()
  return UnitFactionGroup and UnitFactionGroup("player") or "Alliance"
end

local function sideOK(side)
  return side == nil or side == "contested" or side == "" or side == myFaction()
end

local function farmDB(char)
  char.farm = char.farm or {}
  char.farm.mobs = char.farm.mobs or {}
  -- v2: coinByLevel counts every looted kill (coin or not), so averages include zero-coin mobs
  if char.farm.v ~= 2 then char.farm.coinByLevel = {} char.farm.v = 2 end
  char.farm.coinByLevel = char.farm.coinByLevel or {}
  return char.farm
end

-- Value of one item to you: gray -> vendor; else AH after cut; else vendor.
function F.ItemValue(itemID, cut)
  local q = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
  if q == nil and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
  local vendor = ns.Prices.VendorSell(itemID)
  if q == 0 then return vendor or 0, "vendor" end
  local sell, usedAvg = ns.Prices.SellPrice(itemID)
  local ah = sell and sell * (1 - cut)
  -- the better of what a merchant pays and what the AH pays after the cut
  if ah and (not vendor or ah >= vendor) then return ah, usedAvg and "ah-avg" or "ah" end
  if vendor and vendor > 0 then return vendor, "vendor" end
  return 0, nil
end

local function parseNpc(guid)
  local kind, _, _, _, _, id = strsplit("-", guid)
  if kind == "Creature" then return tonumber(id) end
  return nil
end

local function npcFromGUID(guid)
  if ns.IsSecret(guid) or type(guid) ~= "string" then return nil end
  local ok, npc = pcall(parseNpc, guid) -- belt and braces: a hidden GUID can't break us
  return ok and npc or nil
end

------------------------------------------------------------------------
-- loot logger
------------------------------------------------------------------------
-- Forever fires LOOT_READY twice per window and LOOT_OPENED never, so a repeat
-- within 1.5 s is ignored. Coin is measured as the change in your money
-- between opening and closing the loot window, split across the corpses in it
-- that showed a coin slot.

local lastLootAt = -10
local seenGUIDs, seenCount = {}, 0
local openWindow -- { money, coinMobs = { {npc, level}, ... } }

local function mobLevel(guid, npc)
  if ns.Safe(UnitGUID, "target") == guid then return ns.Safe(UnitLevel, "target") end
  if ns.Safe(UnitGUID, "mouseover") == guid then return ns.Safe(UnitLevel, "mouseover") end
  local m = ns.FarmMobs and ns.FarmMobs[npc]
  return m and (m[3] or m[2]) or nil
end

local function forget()
  -- keep the corpse list from growing forever
  if seenCount > 1000 then seenGUIDs, seenCount = {}, 0 end
end

local function onLootReady()
  local now = GetTime()
  if now - lastLootAt < 1.5 then return end
  lastLootAt = now
  local char = ns.Char()
  if not char then return end
  local farm = farmDB(char)

  local bySource = {}
  for slot = 1, (GetNumLootItems() or 0) do
    local link = GetLootSlotLink(slot)
    local itemID = link and tonumber(link:match("item:(%d+)"))
    local isMoney = GetLootSlotType and GetLootSlotType(slot) == MONEY_SLOT
    local src = { GetLootSourceInfo(slot) } -- guid1, qty1, guid2, qty2, ...
    for i = 1, #src, 2 do
      local guid, qty = src[i], src[i + 1] or 1
      if npcFromGUID(guid) then
        local s = bySource[guid] or { items = {}, coin = false }
        bySource[guid] = s
        if itemID then s.items[itemID] = (s.items[itemID] or 0) + qty end
        if isMoney then s.coin = true end
      end
    end
  end

  local wallClock = time()
  openWindow = { money = GetMoney(), coinMobs = {}, allMobs = {} }
  for guid, s in pairs(bySource) do
    if not seenGUIDs[guid] then
      seenGUIDs[guid] = true
      seenCount = seenCount + 1
      local npc = npcFromGUID(guid)
      local m = farm.mobs[npc] or { n = 0, items = {}, coin = 0, coinN = 0, t = 0 }
      farm.mobs[npc] = m
      m.n = m.n + 1
      for id, q in pairs(s.items) do m.items[id] = (m.items[id] or 0) + q end
      if m.last and wallClock - m.last < SESSION_GAP then
        m.t = m.t + math.min(wallClock - m.last, GAP_CAP)
      end
      m.last = wallClock
      local entry = { npc = npc, level = mobLevel(guid, npc) }
      openWindow.allMobs[#openWindow.allMobs + 1] = entry
      if s.coin then openWindow.coinMobs[#openWindow.coinMobs + 1] = entry end
      ns.Debug(("looted npc %d (%d kills logged)"):format(npc, m.n))
    end
  end
  forget()
end

-- Coin: the rise in your money across the loot window, split between the corpses
-- that showed a coin slot. Every corpse (coin or not) counts toward the level average.
local function onLootClosed()
  local win = openWindow
  openWindow = nil
  if not win or #win.allMobs == 0 then return end
  -- money arrives a moment after the window closes; measure shortly after
  C_Timer.After(0.5, function()
    local char = ns.Char()
    if not char then return end
    local farm = farmDB(char)
    local delta = math.max(0, GetMoney() - win.money)
    local share = (#win.coinMobs > 0) and (delta / #win.coinMobs) or 0
    local hasCoin = {}
    for _, cm in ipairs(win.coinMobs) do
      hasCoin[cm] = true
      local m = farm.mobs[cm.npc]
      if m then m.coin, m.coinN = m.coin + share, m.coinN + 1 end
    end
    for _, e in ipairs(win.allMobs) do
      if e.level then
        local b = farm.coinByLevel[e.level] or { n = 0, c = 0 }
        farm.coinByLevel[e.level] = b
        b.n = b.n + 1
        if hasCoin[e] then b.c = b.c + share end
      end
    end
  end)
end

ns.On("LOOT_READY", onLootReady)
ns.On("LOOT_OPENED", onLootReady)
ns.On("LOOT_CLOSED", onLootClosed)

------------------------------------------------------------------------
-- hostility: learned from the game when you mouse over or target a mob.
-- ForeverDB has no faction data for creatures, so this is the only reliable
-- source. Stored per faction, account-wide: GoldForgeDB.reaction[faction][npcId].
------------------------------------------------------------------------

-- Mob rank as the game reports it, learned the same way (account-wide):
-- GoldForgeDB.mobClass[npcId] = "elite" | "rare" | "rareelite" | "boss".
local CLASS_FROM_GAME = { elite = "elite", rare = "rare", rareelite = "rareelite", worldboss = "boss" }

local function learnClass(npc, unit)
  local c = ns.Safe(UnitClassification, unit) -- nil when the game hides it (dungeons)
  if not c then return end
  local rank = CLASS_FROM_GAME[c]                -- "normal", "trivial", "minus": no rank
  if GoldForgeDB.mobClass[npc] ~= rank then
    GoldForgeDB.mobClass[npc] = rank
    ns.Debug(("%s is %s"):format(ns.Safe(UnitName, unit) or npc, rank or "normal"))
    ns.Debounce("mobclass", 1, function() ns.UI.Refresh() end)
  end
end

local function learnReaction(unit)
  if not ns.Safe(UnitExists, unit) or ns.Safe(UnitIsPlayer, unit) ~= false then return end
  local npc = npcFromGUID(ns.Safe(UnitGUID, unit))
  if not (npc and ns.FarmMobs and ns.FarmMobs[npc]) then return end
  learnClass(npc, unit)
  local attackable = ns.Safe(UnitCanAttack, "player", unit)
  if attackable == nil then return end -- hidden by the game here: learn nothing
  local faction = myFaction()
  GoldForgeDB.reaction[faction] = GoldForgeDB.reaction[faction] or {}
  local known = GoldForgeDB.reaction[faction]
  local now = attackable and "h" or "f"
  if known[npc] ~= now then
    known[npc] = now
    if now == "f" then
      ns.Debug(("%s is friendly to %s: hidden from Mobs"):format(ns.Safe(UnitName, unit) or npc, faction))
      ns.Debounce("reaction", 1, function() ns.UI.Refresh() end)
    end
  end
end

function F.Reaction(npc)
  local r = GoldForgeDB.reaction[myFaction()]
  return r and r[npc]
end

-- Rank for a mob: what you've seen in game wins, except that ForeverDB's boss
-- flag stands (a dungeon boss can show as a plain elite). nil = normal.
function F.MobRank(npc)
  local data = ns.FarmMobs and ns.FarmMobs[npc] and ns.FarmMobs[npc][13]
  if data == "boss" then return "boss" end
  return GoldForgeDB.mobClass[npc] or data
end

-- label and colour for each rank
F.RANKS = {
  elite     = { label = "Elite",      hex = "ff9933" },
  rare      = { label = "Rare",       hex = "a8c8ff" },
  rareelite = { label = "Rare Elite", hex = "c080ff" },
  boss      = { label = "Boss",       hex = "ff4040" },
}
function F.RankText(rank)
  local r = rank and F.RANKS[rank]
  return r and ("|cff%s%s|r"):format(r.hex, r.label) or nil
end
-- a mob's name in its rank colour (unchanged for normal mobs)
function F.RankName(name, rank)
  local r = rank and F.RANKS[rank]
  return r and ("|cff%s%s|r"):format(r.hex, name) or name
end

function F.Hide(npc)
  GoldForgeDB.hiddenMobs[npc] = true
end

ns.On("UPDATE_MOUSEOVER_UNIT", function() learnReaction("mouseover") end)
ns.On("PLAYER_TARGET_CHANGED", function() learnReaction("target") end)
ns.On("NAME_PLATE_UNIT_ADDED", function(unit) learnReaction(unit) end)

------------------------------------------------------------------------
-- coin estimates
------------------------------------------------------------------------

-- Average coin per looted kill for mobs near this level (zero-coin kills included),
-- from your own log. Needs 10+ kills within 2 levels.
function F.CoinByLevel(level)
  local char = ns.Char()
  if not (char and char.farm and level) then return nil end
  local n, c = 0, 0
  for lv = level - 2, level + 2 do
    local b = char.farm.coinByLevel[lv]
    if b then n, c = n + b.n, c + b.c end
  end
  if n >= 10 then return c / n, n end
  return nil
end

------------------------------------------------------------------------
-- rankings
------------------------------------------------------------------------

local function priceDrops(list, cut, pctScale)
  local total, parts, top, topEV = 0, {}, nil, -1
  for _, d in ipairs(list or {}) do
    local each, src = F.ItemValue(d[1], cut)
    local ev = each * d[2] / 100
    total = total + ev
    parts[#parts + 1] = { id = d[1], chance = d[2], each = each, src = src, ev = ev }
    if ev > topEV then top, topEV = d[1], ev end
  end
  return total, parts, top
end

-- Flag the most valuable drop whose hourly output exceeds what's listed on the AH now.
-- perHourFactor: drops of an item per hour = chance% / 100 * perHourFactor
local function depthWarning(parts, perHourFactor)
  local worst
  for _, p in ipairs(parts) do
    local s = p.src and p.src:find("^ah") and ns.Prices.Supply(p.id)
    local perHour = p.chance / 100 * perHourFactor
    if s and s.listed and perHour >= 3 and perHour > s.listed then
      if not worst or p.ev > worst.ev then
        worst = { id = p.id, ev = p.ev, perHour = perHour, listed = s.listed }
      end
    end
  end
  return worst
end

local function itemName(id)
  local n = C_Item.GetItemNameByID(id) or (ns.FarmItemNames and ns.FarmItemNames[id])
  if not n and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
  return n or ("item " .. id)
end
F.ItemName = itemName

------------------------------------------------------------------------
-- search: every word must appear somewhere in the mob's name, zone or drop
-- names. Case, punctuation and grey/gray don't matter; partial words match.
------------------------------------------------------------------------

local function norm(text)
  text = (text or ""):lower():gsub("grey", "gray"):gsub("[%p]", "")
  return text
end

local function queryWords(query)
  local words = {}
  for w in norm(query):gmatch("%S+") do words[#words + 1] = w end
  return words
end

local function dropName(id)
  return (ns.FarmItemNames and ns.FarmItemNames[id]) or C_Item.GetItemNameByID(id)
end

-- returns matched (bool), and the drop name that matched if the match came from a drop
local function matches(words, m)
  if #words == 0 then return true end
  local base = norm(m[1] .. " " .. (m[5] or ""))
  local dropTexts = {}
  for _, list in ipairs({ m[8], m[9] }) do
    for _, d in ipairs(list or {}) do
      local n = dropName(d[1])
      if n then dropTexts[#dropTexts + 1] = { norm(n), n } end
    end
  end
  local matchedDrop
  for _, w in ipairs(words) do
    if not base:find(w, 1, true) then
      local hit
      for _, dt in ipairs(dropTexts) do
        if dt[1]:find(w, 1, true) then hit = dt[2] break end
      end
      if not hit then return false end
      matchedDrop = matchedDrop or hit
    end
  end
  return true, matchedDrop
end

-- query: search text (optional); allLevels: ignore the level range.
-- A search with no matches in your level range falls back to all levels
-- (F.searchFellBack tells the UI to say so).
function F.Mobs(query, allLevels)
  local rows = F.MobsIn(query, allLevels)
  F.searchFellBack = false
  if #rows == 0 and not allLevels and #queryWords(query) > 0 then
    rows = F.MobsIn(query, true)
    F.searchFellBack = #rows > 0
  end
  return rows
end

-- Everything GoldForge knows about one mob: value per kill, coin, kill rate, per hour.
-- Shared by the Mobs tab and the unit tooltip, so both always agree.
local function mobRow(id, m, char, unitLevel)
  local cut = ns.Setting("ahCut")
  local own = (char and char.farm and char.farm.mobs) or {}
  local minL, maxL = m[2], m[3] or m[2]
  local reaction = F.Reaction(id)
  local verified = m[10] ~= false
  local items, parts, top = priceDrops(m[8], cut)
  local row = {
    npcId = id, name = m[1], minL = minL, maxL = maxL, mapId = m[4], zone = m[5], x = m[6], y = m[7],
    parts = parts, rare = m[9], itemsPerKill = items, top = top and itemName(top), topID = top,
    source = verified and "ForeverDB" or "Classic only",
    verified = verified, hostile = reaction == "h",
    seen = m[12] or {},                                   -- drops seen with no known rate
    noRates = #(m[8] or {}) == 0 and #(m[9] or {}) == 0,  -- nothing to average from
  }

  local mine = own[id]
  row.looted = mine and mine.n or 0
  row.ctype = m[11]
  if mine and mine.n >= OWN_COIN_KILLS then
    -- your own average per looted kill, zero-coin kills included
    row.coin = (mine.coin or 0) / mine.n
    row.coinFrom = (mine.coinN or 0) == 0 and ("never dropped coin in your " .. mine.n .. " kills")
      or ("your " .. mine.n .. " kills")
  elseif m[11] and NO_COIN_TYPES[m[11]] then
    row.coin, row.coinFrom = 0, (m[11]:lower() .. "s don't drop coin")
  else
    local lvl = maxL or unitLevel -- no level in the data: use the level the game shows
    local c, n = F.CoinByLevel(lvl)
    if c then row.coin, row.coinFrom, row.coinEst = c, ("estimate: your average near level " .. lvl .. ", " .. n .. " kills"), true end
  end
  row.perKill = items + (row.coin or 0)
  if row.noRates then
    -- no drop rates: don't rank on coin alone; your own loot fills this in (below)
    row.perKill, row.source = 0, "rates unknown"
  end

  local ownNeeded = row.noRates and OWN_NORATE_KILLS or OWN_MIN_KILLS
  if mine and mine.n >= ownNeeded then
    -- measured value per kill, excluding this mob's rare drops
    local rareSet = {}
    for _, r in ipairs(m[9] or {}) do rareSet[r[1]] = true end
    local value = 0
    for itemID, count in pairs(mine.items) do
      if not rareSet[itemID] then value = value + F.ItemValue(itemID, cut) * count end
    end
    row.perKill = value / mine.n + (row.coin or 0)
    row.source = "you: " .. mine.n
    row.measured = true
  end

  row.rank = F.MobRank(id)
  row.oneSpawn = row.rank == "rare" or row.rank == "rareelite" or row.rank == "boss"
  row.kph = ns.Setting("killsPerHour")
  if mine and mine.t and mine.t >= OWN_MIN_SECONDS and mine.n > 1 then
    row.kph = (mine.n - 1) / mine.t * 3600
    row.kphMeasured = true
  elseif row.rank == "elite" then
    row.kph = row.kph * ns.Setting("eliteSpeed") -- theory only: your measured rate already includes it
    row.slow = true
  end
  if row.oneSpawn then
    -- one spawn, long respawn: a value per kill, never a rate per hour
    row.perHour, row.depth = nil, nil
  else
    row.perHour = row.perKill * row.kph
    row.depth = depthWarning(parts, row.kph)
  end
  row.levelText = (minL and maxL and minL ~= maxL) and (minL .. "-" .. maxL) or tostring(maxL or "?")
  return row
end

-- One mob by npcID, or nil if it isn't in the data. unitLevel (optional) is the
-- level the game shows, used for the coin estimate when the data has no level.
function F.MobRow(npcId, unitLevel)
  local m = ns.FarmMobs and ns.FarmMobs[npcId]
  if not m then return nil end
  return mobRow(npcId, m, ns.Char(), unitLevel)
end

function F.MobsIn(query, allLevels)
  local rows = {}
  local words = queryWords(query)
  local char = ns.Char()
  if not (char and ns.FarmMobs) then return rows end
  local level = char.level or UnitLevel("player")
  local lo, hi = level - ns.Setting("mobLevelBelow"), level + ns.Setting("mobLevelAbove")
  local showUnpriced = ns.Setting("showUnpriced")
  local hideUnverified = ns.Setting("hideUnverified")

  for id, m in pairs(ns.FarmMobs) do
    local minL, maxL = m[2], m[3] or m[2]
    local reaction = F.Reaction(id)
    local verified = m[10] ~= false
    local excluded = reaction == "f"                        -- friendly to your faction
      or GoldForgeDB.hiddenMobs[id]                         -- you hid it
      or (hideUnverified and not verified and reaction ~= "h") -- Classic-only, not confirmed by you
    local inRange = allLevels or (maxL and maxL >= lo and (minL or maxL) <= hi)
    if not m[4] and #words == 0 then inRange = false end -- no spawn location: only found by search
    local found, matchedDrop = false, nil
    if not excluded and inRange then found, matchedDrop = matches(words, m) end
    if found then
      local row = mobRow(id, m, char)
      row.matchedDrop = matchedDrop
      -- a search shows matches even when nothing they drop has a price yet
      if row.perKill > 0 or showUnpriced or #words > 0 then rows[#rows + 1] = row end
    end
  end
  return rows
end

function F.Fishing()
  local rows = {}
  local char = ns.Char()
  local p = char and char.profs and char.profs[FISHING]
  if not (p and ns.FarmFish) then return rows end
  local skill, cut, casts = p.skill or 0, ns.Setting("ahCut"), ns.Setting("castsPerHour")
  local rare = rareCutoff()

  for _, z in ipairs(ns.FarmFish) do
    local zoneSkill, noEscape = z[4], z[5]
    if sideOK(z[3]) and zoneSkill and skill >= zoneSkill then
      local common, rares = {}, {}
      for _, d in ipairs(z[6]) do
        if d[2] >= rare then common[#common + 1] = d else rares[#rares + 1] = d end
      end
      local perCatch, parts, top = priceDrops(common, cut)
      -- catch chance: 100% at the no-escape skill, scaling down to the zone's minimum (approximate)
      local catch = 1
      if noEscape and skill < noEscape then
        catch = math.max(0.1, (skill - zoneSkill) / (noEscape - zoneSkill))
      end
      local row = {
        name = z[2], zone = z[2], side = z[3], zoneSkill = zoneSkill, noEscape = noEscape, skill = skill,
        catch = catch, perCatch = perCatch, perCast = perCatch * catch, parts = parts, rare = rares,
        top = top and itemName(top), topID = top, dataSrc = z[7], catches = z[8],
      }
      row.perHour = row.perCast * casts
      row.depth = depthWarning(parts, catch * casts)
      rows[#rows + 1] = row
    end
  end
  return rows
end

-- Gathering professions this character has (from F.GATHER)
function F.GatherProfessions()
  local out, char = {}, ns.Char()
  for _, g in ipairs(F.GATHER) do
    if char and char.profs and char.profs[g.skillLine] then out[#out + 1] = g end
  end
  return out
end

-- Zones ranked for one node-based gathering profession, or all of yours (onlyName = nil)
function F.Gather(onlyName)
  local rows = {}
  for _, g in ipairs(F.GatherProfessions()) do
    if not onlyName or onlyName == g.name then
      for _, r in ipairs(F.GatherFor(g)) do rows[#rows + 1] = r end
    end
  end
  return rows
end

function F.Herbs() return F.Gather("Herbalism") end -- kept for older callers

function F.GatherFor(g)
  local rows = {}
  local char = ns.Char()
  local p = char and char.profs and char.profs[g.skillLine]
  local data = ns.FarmGather and ns.FarmGather[g.slug]
  if not (p and data) then return rows end
  local skill, cut = p.skill or 0, ns.Setting("ahCut")
  local nodesPerHour, yield = ns.Setting("nodesPerHour"), ns.Setting("herbsPerNode")

  for _, z in ipairs(data.zones) do
    if sideOK(z[3]) then
      local weight, value, eligible, total, parts = 0, 0, 0, 0, {}
      local top, topV, topID = nil, -1, nil
      for _, n in ipairs(z[4]) do
        total = total + 1
        local node = data.nodes[n[1]]
        if node and (node[1] or 0) <= skill then
          eligible = eligible + 1
          local each = F.ItemValue(node[2], cut)
          weight = weight + n[2]
          value = value + n[2] * each
          parts[#parts + 1] = { name = n[1], id = node[2], spawns = n[2], each = each, skill = node[1] }
          if n[2] * each > topV then top, topV, topID = n[1], n[2] * each, node[2] end
        end
      end
      if eligible > 0 and weight > 0 then
        local perNode = value / weight * yield
        rows[#rows + 1] = {
          prof = g.name, kind = g.kind, what = g.what, skill = skill,
          name = z[2], zone = z[2], side = z[3], eligible = eligible, total = total,
          spawns = weight, perNode = perNode, perHour = perNode * nodesPerHour, top = top, topID = topID, parts = parts,
        }
      end
    end
  end
  return rows
end

------------------------------------------------------------------------
-- Mob tooltip: what a hostile mob is worth, added to the game tooltip.
-- Two lines by default; hold Shift for every drop and where the coin figure
-- comes from. Silent for friendly units, players, unknown mobs and in combat.
-- Setting: mobTooltip (button on the Mobs tab, options page, /goldforge tooltip).
------------------------------------------------------------------------

local function tipMoney(c)
  c = math.floor((c or 0) + 0.5)
  local g, s2, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  if g > 0 then return ("%dg %02ds"):format(g, s2) end
  if s2 > 0 then return ("%ds %02dc"):format(s2, cp) end
  return cp .. "c"
end

local function pct(c) return c >= 10 and ("%.0f%%"):format(c) or ("%.1f%%"):format(c) end

local GOLD, GRAY, WHITE = { 1, 0.82, 0 }, { 0.62, 0.62, 0.62 }, { 0.9, 0.9, 0.9 }

-- "vendor 1s 25c · AH 2s 10c" for one item; "—" where there's no price,
-- "…" while the game is still loading the item's data.
local function itemPrices(itemID)
  local cached = not (C_Item.IsItemDataCachedByID) or C_Item.IsItemDataCachedByID(itemID)
  if not cached and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
  local vendor = ns.Prices.VendorSell(itemID)
  if vendor and vendor <= 0 then vendor = nil end
  local ah = ns.Prices.SellPrice(itemID)
  local ahNet = ah and ah * (1 - ns.Setting("ahCut"))
  local ahCounts = ahNet and (not vendor or ahNet >= vendor)   -- same rule as F.ItemValue
  return ah and tipMoney(ah) or "—", vendor and tipMoney(vendor) or (cached and "—" or "…"), ahCounts, (vendor ~= nil and not ahCounts)
end

-- "AH 39s 00c · vendor 5c" (one line of text: chat, the Best line)
local function priceText(itemID)
  local ah, v = itemPrices(itemID)
  return ("AH %s · vendor %s"):format(ah, v)
end

-- the right-hand table cell: the price that counts in white, the other dimmed
local function priceCell(itemID)
  local ah, v, ahCounts, vCounts = itemPrices(itemID)
  local W, G = "|cffffffff", "|cff808080"
  return (ahCounts and W or G) .. ah .. "|r" .. G .. "  ·  |r" .. (vCounts and W or G) .. v .. "|r"
end

-- item name in its quality colour
local function qualityName(itemID)
  local q = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  local name = itemName(itemID)
  return c and c.hex and (c.hex .. name .. "|r") or name
end

local MAX_RATED_ROWS, MAX_SEEN_ROWS = 10, 6

-- the unrated drop worth the most
local function bestSeen(seen)
  local best, bestV
  local cut = ns.Setting("ahCut")
  for _, id in ipairs(seen) do
    local v = F.ItemValue(id, cut)
    if not bestV or v > bestV then best, bestV = id, v end
  end
  return best
end

local function isCritter(unit)
  local t = ns.Safe(UnitCreatureType, unit) -- nil when the game hides it (dungeons)
  return t == "Critter" or t == "Non-combat Pet" or t == "Wild Pet"
end

-- The GoldForge lines for one mob, shared by the tooltip and the target panel.
-- full = the whole drop table (Shift on the tooltip, expanded panel).
-- hint = the last line in the short view ("Shift: all drops" / "Click: all drops").
-- Each entry: { l = left text, r = right text or nil, c = left colour, rc = right colour, wrap = bool }
local function mobLines(row, full, hint)
  local out = {}
  local function add(l, c, wrap) out[#out + 1] = { l = l, c = c, wrap = wrap } end
  local function add2(l, r, c, rc) out[#out + 1] = { l = l, r = r, c = c or WHITE, rc = rc or WHITE } end

  -- line 1
  local line
  if row.noRates and not row.measured then
    line = "GoldForge: drop rates not known yet"
    if row.coin and row.coin > 0 then
      line = line .. ("  ·  coin ~%s%s"):format(tipMoney(row.coin), row.coinEst and " est" or "")
    end
  else
    line = "GoldForge: ~" .. tipMoney(row.perKill) .. " per kill"
    if row.measured and row.noRates then line = line .. (" (your %d kills)"):format(row.looted) end
    if row.kphMeasured and row.perHour then line = line .. ("  ·  ~%s/hr at your pace"):format(tipMoney(row.perHour)) end
    if row.coinEst then line = line .. " (coin est)" end
  end
  add(line, GOLD)
  if row.rank then
    local what = row.oneSpawn and "one spawn, no gold per hour"
      or ("slow kills: %d%% of your kill rate"):format(math.floor(ns.Setting("eliteSpeed") * 100 + 0.5))
    if row.rank == "elite" and row.kphMeasured then what = "kill rate measured from your kills" end
    add(F.RankText(row.rank) .. "|cff9e9e9e  ·  " .. what .. "|r", WHITE)
  end

  if not full then
    -- the single most useful drop
    local best
    for _, p in ipairs(row.parts or {}) do
      if not best or p.ev > best.ev then best = p end
    end
    if best then
      add(("Best: %s %s  ·  %s"):format(pct(best.chance), itemName(best.id), priceText(best.id)), WHITE)
    elseif #row.seen > 0 then
      local id = bestSeen(row.seen)
      add(("Seen: %s  ·  %s"):format(itemName(id), priceText(id)), WHITE)
    end
    if hint then add(hint, { 0.5, 0.5, 0.5 }) end
    return out
  end

  local Y = "|cffffd100"
  local sorted = {}
  for _, p in ipairs(row.parts or {}) do sorted[#sorted + 1] = p end
  table.sort(sorted, function(a, b) return a.ev > b.ev end)
  if #sorted > 0 or #row.seen > 0 then add2("Drop", "AH  ·  vendor", GRAY, GRAY) end
  for i, p in ipairs(sorted) do
    if i > MAX_RATED_ROWS then add(("   +%d more"):format(#sorted - MAX_RATED_ROWS), GRAY) break end
    add2(Y .. pct(p.chance) .. "|r   " .. qualityName(p.id), priceCell(p.id))
  end
  if #row.seen > 0 then
    local seen = {}
    for _, id in ipairs(row.seen) do seen[#seen + 1] = id end
    local cut = ns.Setting("ahCut")
    table.sort(seen, function(a, b) return F.ItemValue(a, cut) > F.ItemValue(b, cut) end)
    add("Seen, rate unknown (not counted)", GRAY)
    for i, id in ipairs(seen) do
      if i > MAX_SEEN_ROWS then add(("   +%d more"):format(#seen - MAX_SEEN_ROWS), GRAY) break end
      add2(Y .. "  ?|r     " .. qualityName(id), priceCell(id))
    end
  end
  if row.coin then
    add2("Coin", tipMoney(row.coin) .. " per kill" .. (row.coinEst and " (est)" or ""), GRAY, { 1, 1, 1 })
  else
    add2("Coin", "unknown", GRAY, GRAY)
  end
  if row.rare and #row.rare > 0 then
    local names = {}
    for i, r in ipairs(row.rare) do
      if i > 3 then break end
      names[#names + 1] = ("%s %s"):format(itemName(r[1]), pct(r[2]))
    end
    add("Rare (not counted): " .. table.concat(names, ", "), GRAY, true)
  end
  if row.looted > 0 then add(("You've looted %d."):format(row.looted), GRAY) end
  return out
end

-- The mob row for a unit, or nil plus a reason: "off", "combat", "none", "nodata".
-- allowDead: keep a mob you've just killed (the target panel).
local function unitRow(unit, allowDead)
  -- Anything the game hides (secret values in dungeons) counts as unknown: show nothing.
  if ns.IsSecret(unit) or not (unit and ns.Safe(UnitExists, unit)) then return nil, "none" end
  if ns.Safe(UnitIsPlayer, unit) ~= false or isCritter(unit) then return nil, "none" end
  local dead = ns.Safe(UnitIsDead, unit)
  local attackable = ns.Safe(UnitCanAttack, "player", unit)
  if not attackable and not (allowDead and dead) then return nil, "none" end
  local npc = npcFromGUID(ns.Safe(UnitGUID, unit))
  if not npc then return nil, "none" end
  local lv = ns.Safe(UnitLevel, unit)
  local row = F.MobRow(npc, (lv and lv > 0) and lv or nil)
  if not row then return nil, "nodata" end
  return row, nil, dead
end

function F.AddMobTooltip(tooltip, unit)
  if not ns.Setting("mobTooltip") then return end
  if InCombatLockdown and InCombatLockdown() then return end
  local row, why = unitRow(unit, false)
  if why == "nodata" then
    tooltip:AddLine("GoldForge: no drop data for this mob yet", GRAY[1], GRAY[2], GRAY[3])
    tooltip:Show()
    return
  end
  if not row then return end
  local shift = IsShiftKeyDown and IsShiftKeyDown()
  for _, e in ipairs(mobLines(row, shift, "Shift: all drops")) do
    if e.r then
      tooltip:AddDoubleLine(e.l, e.r, e.c[1], e.c[2], e.c[3], e.rc[1], e.rc[2], e.rc[3])
    else
      tooltip:AddLine(e.l, e.c[1], e.c[2], e.c[3], e.wrap)
    end
  end
  tooltip:Show() -- resize to fit the new lines
end

------------------------------------------------------------------------
-- Target panel: the same information in a small box that follows your
-- target, stays up in combat, and after the kill shows "dead, loot it"
-- until you change or clear your target (then fades after a few seconds).
-- Click: full drop table. Drag: move. Right-click: reset position.
-- Setting: targetPanel (button on the Mobs tab, options page, /goldforge panel).
------------------------------------------------------------------------

local panel
local PANEL_W, PAD, LINE_H = 340, 10, 15

local function panelDefaultPoint()
  panel:ClearAllPoints()
  if TargetFrame then
    panel:SetPoint("TOPLEFT", TargetFrame, "BOTTOMLEFT", 16, -6)
  else
    panel:SetPoint("TOP", UIParent, "TOP", 0, -220)
  end
end

local function panelRestorePoint()
  local pos = ns.Setting("targetPanelPos")
  if type(pos) == "table" and pos[1] then
    panel:ClearAllPoints()
    panel:SetPoint(pos[1], UIParent, pos[2] or pos[1], pos[3] or 0, pos[4] or 0)
  else
    panelDefaultPoint()
  end
end

local function createPanel()
  panel = CreateFrame("Frame", "GoldForgeTargetPanel", UIParent, "BackdropTemplate")
  panel:SetSize(PANEL_W, 60)
  panel:SetFrameStrata("MEDIUM")
  panel:SetClampedToScreen(true)
  panel:SetMovable(true)
  panel:EnableMouse(true)
  panel:RegisterForDrag("LeftButton")
  panel.dragging = false
  local bg = panel:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.04, 0.04, 0.05, 0.86)
  -- thin gold frame
  local function edge(p1, p2, w, h)
    local t = panel:CreateTexture(nil, "BORDER")
    t:SetColorTexture(0.85, 0.65, 0.25, 0.75)
    t:SetPoint(p1) t:SetPoint(p2)
    if w then t:SetWidth(w) else t:SetHeight(h) end
  end
  edge("TOPLEFT", "TOPRIGHT", nil, 1) edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
  edge("TOPLEFT", "BOTTOMLEFT", 1) edge("TOPRIGHT", "BOTTOMRIGHT", 1)

  panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  panel.title:SetPoint("TOPLEFT", PAD, -PAD)
  panel.title:SetPoint("RIGHT", panel, "RIGHT", -PAD, 0)
  panel.title:SetJustifyH("LEFT")
  panel.lines = {}

  panel:SetScript("OnDragStart", function(self) self.dragging = true self:StartMoving() end)
  panel:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    ns.SetSetting("targetPanelPos", { p, rp, x, y })
  end)
  panel:SetScript("OnMouseUp", function(self, button)
    if self.dragging then self.dragging = false return end
    if button == "RightButton" then
      ns.SetSetting("targetPanelPos", nil)
      panelDefaultPoint()
    else
      ns.SetSetting("targetPanelExpanded", not ns.Setting("targetPanelExpanded"))
      F.UpdateTargetPanel()
    end
  end)
  panel:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOPRIGHT")
    GameTooltip:SetText("GoldForge target panel")
    GameTooltip:AddLine("Click: show or hide all drops. Drag: move. Right-click: reset position.", 1, 1, 1, true)
    GameTooltip:AddLine("Turn it off with the Target panel button on the Mobs tab, or /goldforge panel off.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  panel:SetScript("OnLeave", GameTooltip_Hide)
  panelRestorePoint()
  panel:Hide()
end

local function panelLine(i)
  local ln = panel.lines[i]
  if not ln then
    ln = {}
    ln.l = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ln.r = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ln.l:SetJustifyH("LEFT") ln.r:SetJustifyH("RIGHT")
    panel.lines[i] = ln
  end
  return ln
end

local fadeToken = 0
local function panelFadeOut()
  if not (panel and panel:IsShown()) then return end
  fadeToken = fadeToken + 1
  local token = fadeToken
  C_Timer.After(4, function()
    if token ~= fadeToken or not panel then return end
    if UIFrameFadeOut then
      UIFrameFadeOut(panel, 0.6, panel:GetAlpha(), 0)
      C_Timer.After(0.65, function() if token == fadeToken then panel:Hide() panel:SetAlpha(1) end end)
    else
      panel:Hide()
    end
  end)
end

function F.UpdateTargetPanel()
  if not ns.Setting("targetPanel") then
    if panel then panel:Hide() end
    return
  end
  if not panel then createPanel() end
  local row, _, dead = unitRow("target", true)
  if not row then panelFadeOut() return end
  fadeToken = fadeToken + 1 -- cancel a pending fade
  if UIFrameFadeRemoveFrame then UIFrameFadeRemoveFrame(panel) end
  panel:SetAlpha(1)

  local expanded = ns.Setting("targetPanelExpanded")
  local name = ns.Safe(UnitName, "target") or row.name
  panel.title:SetText(F.RankName(name, row.rank) .. (dead and "  |cffff5050dead — loot it|r" or ("  |cff9d9d9dlevel " .. row.levelText .. "|r")))
  local entries = mobLines(row, expanded, expanded and "Click: fewer details" or "Click: all drops")
  if expanded then entries[#entries + 1] = { l = "Click: fewer details", c = { 0.5, 0.5, 0.5 } } end

  local y = -PAD - 18
  local inner = PANEL_W - 2 * PAD
  for i, e in ipairs(entries) do
    local ln = panelLine(i)
    ln.l:ClearAllPoints() ln.r:ClearAllPoints()
    ln.l:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
    ln.l:SetText(e.l) ln.l:SetTextColor(e.c[1], e.c[2], e.c[3])
    if e.r then
      ln.r:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, y)
      ln.r:SetText(e.r) ln.r:SetTextColor(e.rc[1], e.rc[2], e.rc[3])
      ln.r:Show()
      ln.l:SetWidth(inner * 0.6)
      ln.l:SetWordWrap(false)
    else
      ln.r:Hide()
      ln.l:SetWidth(inner)
      ln.l:SetWordWrap(true)
    end
    ln.l:Show()
    local h = math.max(LINE_H, (ln.l:GetStringHeight() or LINE_H) + 2)
    y = y - h
  end
  for i = #entries + 1, #panel.lines do panel.lines[i].l:Hide() panel.lines[i].r:Hide() end
  panel:SetHeight(-y + PAD - 2)
  panel:Show()
end

function F.ResetTargetPanelPosition()
  ns.SetSetting("targetPanelPos", nil)
  if panel then panelDefaultPoint() end
end

ns.On("PLAYER_TARGET_CHANGED", function() F.UpdateTargetPanel() end)
ns.On("UNIT_HEALTH", function(unit)
  if unit == "target" and panel and panel:IsShown() and ns.Safe(UnitIsDead, "target") then F.UpdateTargetPanel() end
end)
ns.On("LOOT_CLOSED", function() if panel and panel:IsShown() then F.UpdateTargetPanel() end end)

-- /goldforge why: explain what the mob tooltip would show for your target (or mouseover), and why.
F.tooltipHooked = nil
function F.ExplainTooltip()
  local unit = ns.Safe(UnitExists, "target") and "target" or (ns.Safe(UnitExists, "mouseover") and "mouseover") or nil
  local say = ns.Print
  say("Mob tooltips: " .. (ns.Setting("mobTooltip") and "on" or "OFF (/goldforge tooltip on)")
    .. ", hook: " .. (F.tooltipHooked or "NOT installed"))
  if not unit then say("Target a mob first.") return end
  local name = ns.Safe(UnitName, unit) or "?"
  local guid = ns.Safe(UnitGUID, unit)
  if not guid then say("The game hides this unit's details from addons here (dungeons do this), so GoldForge can't identify it.") return end
  if ns.Safe(UnitIsPlayer, unit) then say(name .. " is a player.") return end
  if not ns.Safe(UnitCanAttack, "player", unit) then say(name .. " isn't hostile to you, so no tooltip line.") return end
  local npc = npcFromGUID(guid)
  if not npc then say("Couldn't read an NPC id for " .. name .. ".") return end
  local lv = ns.Safe(UnitLevel, unit)
  local row = F.MobRow(npc, (lv and lv > 0) and lv or nil)
  if not row then
    say(("%s (npc %d) isn't in GoldForge's mob data: ForeverDB has no drops recorded for it yet, or it's elite, rare or in a dungeon."):format(name, npc))
    return
  end
  say(("%s (npc %d), level %s: items %s + coin %s = %s per kill."):format(name, npc, row.levelText,
    tipMoney(row.itemsPerKill), row.coin and tipMoney(row.coin) or "unknown", tipMoney(row.perKill)))
  if row.noRates then say("   No drop rates known for this mob" .. (row.measured and ("; using your " .. row.looted .. " kills.") or (": per kill comes from your own loot after " .. OWN_NORATE_KILLS .. " kills (you have " .. row.looted .. ")."))) end
  for _, p in ipairs(row.parts or {}) do
    say(("   %s %s: %s, counts %s"):format(itemName(p.id), pct(p.chance), priceText(p.id),
      p.each > 0 and tipMoney(p.each) or "nothing (no price)"))
  end
  for _, id in ipairs(row.seen or {}) do
    say(("   %s ?: %s (rate unknown, not counted)"):format(itemName(id), priceText(id)))
  end
  if not row.coin then say("   Coin: unknown (no level in the data, or under 10 of your own kills near its level).") end
  if row.perKill <= 0 and not row.noRates then say("Nothing it drops has a price, so per kill shows ~0c.") end
end

local function hookUnitTooltip()
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType
    and Enum.TooltipDataType.Unit then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
      if tooltip ~= GameTooltip then return end
      local _, unit = tooltip:GetUnit()
      pcall(F.AddMobTooltip, tooltip, unit)
    end)
    F.tooltipHooked = "TooltipDataProcessor"
  elseif GameTooltip and GameTooltip.HookScript then
    local ok = pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", function(tooltip)
      local _, unit = tooltip:GetUnit()
      pcall(F.AddMobTooltip, tooltip, unit)
    end)
    F.tooltipHooked = ok and "OnTooltipSetUnit" or nil
  end
end

ns.On("PLAYER_LOGIN", hookUnitTooltip)

-- pressing or releasing Shift redraws the tooltip with or without the full list
ns.On("MODIFIER_STATE_CHANGED", function(key)
  if not (key == "LSHIFT" or key == "RSHIFT") then return end
  if not (GameTooltip and GameTooltip:IsShown() and ns.Setting("mobTooltip")) then return end
  local ok, _, unit = pcall(GameTooltip.GetUnit, GameTooltip)
  if not ok or ns.IsSecret(unit) then return end
  if unit == "mouseover" and ns.Safe(UnitExists, "mouseover") then GameTooltip:SetUnit("mouseover") end
end)
