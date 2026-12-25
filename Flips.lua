-- GoldForge: Flips
-- Things NPC vendors sell for less than they go for on the auction house.
--
--   profit each = sale price x (1 - AH cut) - vendor price
--   sale price = the lower of today's AH price and its 14-day average
--   shown when profit >= 20c and margin >= 15% (/goldforge flips to change)
--   vendors: your faction (or neutral) only; the closest one is picked (ns.Nearest).
--   Darkmoon Faire vendors are skipped unless "Include Darkmoon Faire vendors" is on.
--   row.here = the vendor is in your current zone (highlighted); row.dist = yards to
--   it (same continent only); "This zone only" keeps just the here rows.
--
-- Only LIMITED-stock items are listed (recipes, rare reagents): the vendor holds
-- a few and restocks slowly, so the AH price reflects real scarcity. Unlimited
-- items are deliberately left out: reselling something anyone can buy at the
-- vendor only profits from buyers who don't know where it's sold.

local ADDON, ns = ...
local FL = {}
ns.Flips = FL

local function side()
  return (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
end

local function vendorOK(npcId, mySide)
  local n = ns.VendorNPC and ns.VendorNPC[npcId]
  return n and (n[6] == "B" or n[6] == mySide) and not ns.NpcHidden(npcId)
end

function FL.VendorText(npcId)
  local n = ns.VendorNPC and ns.VendorNPC[npcId]
  if not n then return "NPC " .. tostring(npcId) end
  return ("%s, %s (%.0f, %.0f)"):format(n[1], n[2], n[3] or 0, n[4] or 0)
end

function FL.Build()
  local rows = {}
  if not ns.VendorItems then return rows end
  local P = ns.Prices
  local cut = ns.Setting("ahCut")
  local minMargin = ns.Setting("flipMinMargin")
  local minProfit = ns.Setting("flipMinProfit")
  local mySide = side()
  local nearCache = {} -- vendor list -> nearest pick, once per build
  local hereZone = GetZoneText and GetZoneText() or ""
  local hereOnly = ns.Setting("flipsHereOnly")

  for id, it in pairs(ns.VendorItems) do
    local ah, usedAvg = nil, false
    if (it[3] or 0) > 0 then ah, usedAvg = P.SellPrice(id) end -- limited stock only; conservative price
    if ah then
      local buy = it[2]
      local sell = ah * (1 - cut)
      local profit = sell - buy
      if profit >= minProfit and profit / buy >= minMargin then
        local list, cands = {}, {}
        for _, npc in ipairs(it[5]) do
          if vendorOK(npc, mySide) then
            list[#list + 1] = npc
            local n = ns.VendorNPC[npc]
            cands[#cands + 1] = { id = npc, mapId = n[5], x = n[3], y = n[4], zone = n[2] }
          end
        end
        if #list > 0 then
          local key = table.concat(list, ",")
          local pick = nearCache[key]
          if not pick then
            pick = ns.Nearest(cands).id
            nearCache[key] = pick
          end
          local n = ns.VendorNPC[pick]
          local here = n[2] ~= "" and n[2] == hereZone
          if hereOnly and not here then n = nil end
        if n then
          local row = {
            itemID = id, name = C_Item.GetItemNameByID(id) or it[1], buy = buy, sell = sell, ah = ah,
            profit = profit, margin = profit / buy, limited = it[3], needsRep = it[4], sellAvg = usedAvg,
            vendorId = pick, vendors = list, vendorName = n[1] .. ", " .. n[2],
            mapId = n[5], x = n[3], y = n[4], zone = n[2], age = P.Age(id),
          }
          row.stockSort = row.limited > 0 and row.limited or 999
          row.here = here
          row.dist, row.otherContinent = ns.Distance(n[5], n[3], n[4])
          -- sort: here first (by distance), then same continent by distance, then the rest
          row.nearSort = (here and 0 or 1e6) + (row.dist or (row.otherContinent and 1e8 or 1e9))
          local s = P.Supply(id)
          if s then row.listed, row.supplyPct = s.listed, s.pct end
          rows[#rows + 1] = row
        end
        end
      end
    end
  end
  return rows
end
