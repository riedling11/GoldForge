-- GoldForge: Best right now
-- One tab, a getting-started checklist (until it's all done), then three ranked
-- sections, each in its own honest unit:
--   Farming  : gold per hour (mobs, fishing, herbs; theory or your measured rate)
--   Crafting : gold per day the market absorbs (profit x your measured sales/day);
--              recipes without sales data rank by profit per craft, after those with data
--   Flips    : gold per trip (profit each x limited stock)
-- Units differ on purpose: crafting has no real per-hour figure (it's capped by
-- what sells), and a flip is a one-off trip. Clicking a row opens its tab.

local ADDON, ns = ...
local B = {}
ns.Best = B

local TOP = 5

local HEADERS = {
  { name = "Farming", note = "gold per hour: mobs, fishing and herbs", empty = "No farming data for your level yet",
    icon = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01" },
  { name = "Crafting", note = "gold per day the market buys from you (or per craft until you've sold some)",
    empty = "No profitable recipes yet: open your profession windows", icon = "Interface\\Icons\\Trade_Alchemy" },
  { name = "Flips", note = "gold per trip: limited-stock vendor items", empty = "No limited-stock flips right now",
    icon = "Interface\\Icons\\INV_Misc_Bag_10" },
}

local function money(c)
  c = math.floor((c or 0) + 0.5)
  return GetMoneyString and GetMoneyString(c, true) or (c .. "c")
end

function B.Build()
  local rows = {}

  -- farming
  local farm = {}
  local ok, mobs = pcall(ns.Farm.Mobs)
  for _, r in ipairs(ok and mobs or {}) do
    if not r.oneSpawn then -- rares and bosses spawn once: not a farming option
      local basis = (r.source and r.source:find("^you")) and "your kills"
        or ("theory, " .. math.floor(r.kph + 0.5) .. " kills/hr" .. (r.slow and " (elite)" or ""))
      farm[#farm + 1] = { kind = "Mobs", name = r.name .. " (" .. (r.levelText or "?") .. ")", where = r.zone, topID = r.topID,
        value = r.perHour, unit = "/hr", tab = "mobs", search = r.name, basis = basis }
    end
  end
  for _, r in ipairs(ns.Farm.Fishing()) do
    farm[#farm + 1] = { kind = "Fishing", name = "Fish " .. r.zone, where = r.zone, value = r.perHour, unit = "/hr", topID = r.topID,
      tab = "fish", basis = ("%d%% catch, theory %d casts/hr"):format(math.floor(r.catch * 100 + 0.5), ns.Setting("castsPerHour")) }
  end
  for _, r in ipairs(ns.Farm.Gather()) do
    farm[#farm + 1] = { kind = r.kind, name = (r.kind == "Mining" and "Mine in " or "Herbs in ") .. r.zone, where = r.zone,
      value = r.perHour, unit = "/hr", topID = r.topID, tab = "herbs", gatherProf = r.prof,
      basis = "rough: theory nodes/hr" }
  end
  table.sort(farm, function(a, b) return (a.value or 0) > (b.value or 0) end)

  -- crafting
  local craft = {}
  for _, r in ipairs(ns.Engine.Craft()) do
    if r.profit and r.profit > 0 then
      local s = r.itemID and ns.Sales.Get(r.itemID)
      local row = { kind = "Craft", name = r.name, where = r.prof or "", tab = "craft", topID = r.itemID }
      if s and s.perDay and s.perDay > 0 then
        row.value, row.unit, row.hasSales = r.profit * s.perDay, "/day", true
        row.basis = ("%.1f sold/day%s"):format(s.perDay, s.rate and (", " .. math.floor(s.rate * 100 + 0.5) .. "% sell") or "")
      else
        row.value, row.unit = r.profit, " each"
        row.basis = "no sales data yet: profit per craft"
      end
      craft[#craft + 1] = row
    end
  end
  table.sort(craft, function(a, b)
    if a.hasSales ~= b.hasSales then return a.hasSales == true end
    return a.value > b.value
  end)

  -- flips
  local flips = {}
  for _, r in ipairs(ns.Flips.Build()) do
    flips[#flips + 1] = { kind = "Flip", name = r.name, where = r.vendorName, value = r.profit * r.limited, topID = r.itemID,
      unit = " per trip", tab = "flips", basis = ("%s each x %d limited"):format(money(r.profit), r.limited) }
  end
  table.sort(flips, function(a, b) return a.value > b.value end)

  -- getting started: shown until every step is done
  local setup, done = B.Checklist()
  if done < #setup then
    rows[#rows + 1] = { isHeader = true, section = 0, order = 0,
      name = ("Getting started  (%d of %d done)"):format(done, #setup),
      note = "Finish these and every number below gets more reliable.",
      icon = "Interface\\Icons\\INV_Misc_Note_01" }
    for i, item in ipairs(setup) do
      item.order, item.section, item.setup = i, 0, true
      rows[#rows + 1] = item
    end
  end

  for section, list in ipairs({ farm, craft, flips }) do
    local h = HEADERS[section]
    rows[#rows + 1] = { isHeader = true, section = section, order = section * 100,
      name = h.name, note = h.note, icon = h.icon }
    for i = 1, math.min(TOP, #list) do
      list[i].order = section * 100 + i
      list[i].section = section
      list[i].rank = i
      rows[#rows + 1] = list[i]
    end
    if #list == 0 then
      rows[#rows + 1] = { section = section, order = section * 100 + 1, setup = true, kind = "",
        name = "|cff808080" .. h.empty .. "|r", basis = "" }
    end
  end
  return rows
end

------------------------------------------------------------------------
-- getting-started checklist
------------------------------------------------------------------------

local READY = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"
local TODO  = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:14|t"
local GATHERING = { [182] = true, [186] = true, [393] = true, [356] = true } -- herb, mining, skinning, fishing
local COMMON = { 2447, 2589, 2770, 765, 2318 } -- Peacebloom, Linen, Copper Ore, Silverleaf, Light Leather

function B.Checklist()
  local items, done = {}, 0
  local function add(ok, name, how)
    items[#items + 1] = { kind = ok and READY or TODO, name = ok and ("|cff808080" .. name .. "|r") or name,
      basis = ok and "" or how, where = "", setupDone = ok }
    if ok then done = done + 1 end
  end
  local P, char = ns.Prices, ns.Char()

  add(P.HasAuctionator(), "Auctionator installed", "GoldForge's prices come from Auctionator")

  local fresh = false
  for _, id in ipairs(COMMON) do
    local age = P.AH(id) and P.Age(id)
    if age and age <= 3 then fresh = true break end
  end
  add(fresh, "Auction house scanned recently", "Do a full scan in Auctionator (prices older than 3 days)")

  local missing = {}
  if char and char.profs then
    for skillLine, pr in pairs(char.profs) do
      if not GATHERING[skillLine] and not (char.recipes and char.recipes[skillLine]) then
        missing[#missing + 1] = pr.name
      end
    end
  end
  table.sort(missing)
  add(#missing == 0, "Profession windows opened",
    #missing > 0 and ("Open your " .. table.concat(missing, ", ") .. " window once") or "")

  local level = char and char.level
  add(level and ns.Farm.CoinByLevel(level) ~= nil, "Coin data for your level",
    "Loot about 10 mobs near your level")

  local sales = false
  for _, r in pairs(GoldForgeDB.sales or {}) do
    if (r.sold or 0) + (r.expired or 0) > 0 then sales = true break end
  end
  add(sales, "Sales tracked", "Sell something on the AH, then open your mailbox")
  return items, done
end
