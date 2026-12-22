-- GoldForge: Prices
-- Everything price-related goes through here, so Auctionator can be swapped
-- or supplemented later without touching the engine.
--
-- Sources, in order of trust:
--   Auctionator.API.v1         public API: price, age, vendor price
--   Auctionator.Database       internal: per-day history incl. quantity listed
--                              (not a public API; every call is guarded)

local ADDON, ns = ...
local P = {}
ns.Prices = P

local function api()
  return Auctionator and Auctionator.API and Auctionator.API.v1
end

function P.HasAuctionator()
  return api() ~= nil
end

local function call(fnName, itemID)
  local a = api()
  if not a or type(a[fnName]) ~= "function" then return nil end
  local ok, v = pcall(a[fnName], ADDON, itemID)
  if ok and type(v) == "number" then return v end
  return nil
end

-- lowest buyout from the last scan, in copper
function P.AH(itemID)
  local v = call("GetAuctionPriceByItemID", itemID)
  if v and v > 0 then return v end
  return nil
end

-- days since that price was seen
function P.Age(itemID)
  return call("GetAuctionAgeByItemID", itemID)
end

-- what a merchant charges (Auctionator caches this when you visit vendors)
function P.VendorBuy(itemID)
  local v = call("GetVendorPriceByItemID", itemID)
  if v and v > 0 then return v end
  return nil
end

-- what a merchant pays you
function P.VendorSell(itemID)
  if not (C_Item and C_Item.GetItemInfo) then return nil end
  local sell = select(11, C_Item.GetItemInfo(itemID))
  if sell and sell > 0 then return sell end
  return nil
end

-- cheapest way to obtain a reagent: returns copper, "vendor"|"ah" ; or nil
function P.ReagentCost(itemID)
  local vendor, ah = P.VendorBuy(itemID), P.AH(itemID)
  if vendor and (not ah or vendor <= ah) then return vendor, "vendor" end
  if ah then return ah, "ah" end
  return nil
end

-- What you can count on SELLING something for: the lower of today's lowest
-- listing and its 14-day average, so one inflated listing can't fake a profit.
-- Returns copper, usedAverage (bool) ; or nil when the AH has no price.
-- (Buying uses today's price: P.AH / P.ReagentCost.)
function P.SellPrice(itemID)
  local ah = P.AH(itemID)
  if not ah then return nil end
  local s = P.Supply(itemID)
  if s and s.avgPrice and s.avgPrice < ah then return s.avgPrice, true end
  return ah, false
end

-- Supply trend from Auctionator's per-day history.
-- Returns { listed = n (latest day), avg = n (other days within 14), pct = change %,
--           pricePct = latest min price vs the 14-day average, % } or nil
local supplyCache, supplyCacheAt = {}, 0
function P.Supply(itemID)
  local now = GetTime and GetTime() or 0
  if now - supplyCacheAt > 30 then supplyCache, supplyCacheAt = {}, now end
  local cached = supplyCache[itemID]
  if cached ~= nil then return cached or nil end

  local result = false
  local D = Auctionator and Auctionator.Database
  if D and type(D.GetPriceHistory) == "function" then
    local ok, hist = pcall(D.GetPriceHistory, D, tostring(itemID))
    if ok and type(hist) == "table" and #hist > 0 then
      local latest
      for _, h in ipairs(hist) do
        if type(h) == "table" and h.rawDay and h.available and (not latest or h.rawDay > latest.rawDay) then
          latest = h
        end
      end
      if latest then
        local sum, n, psum, pn = 0, 0, 0, 0
        for _, h in ipairs(hist) do
          if h ~= latest and h.rawDay and latest.rawDay - h.rawDay <= 14 then
            if h.available then sum, n = sum + h.available, n + 1 end
            if h.minSeen and h.minSeen > 0 then psum, pn = psum + h.minSeen, pn + 1 end
          end
        end
        result = { listed = latest.available }
        if n > 0 and sum > 0 then
          result.avg = sum / n
          result.pct = (latest.available - result.avg) / result.avg * 100
        end
        if pn > 0 and psum > 0 then
          result.avgPrice = psum / pn
          if latest.minSeen then result.pricePct = (latest.minSeen - result.avgPrice) / result.avgPrice * 100 end
        end
      end
    end
  end
  supplyCache[itemID] = result
  return result or nil
end

function P.ClearCache()
  supplyCache, supplyCacheAt = {}, 0
end

------------------------------------------------------------------------
-- Auctionator shopping list for a row's materials
------------------------------------------------------------------------

function P.MakeShoppingList(listName, parts)
  local a = api()
  if not (a and a.CreateShoppingList and a.ConvertToSearchString) then
    ns.Print("Auctionator isn't loaded, so no shopping list.")
    return
  end
  local terms, skipped = {}, 0
  for _, p in ipairs(parts) do
    local name = C_Item.GetItemNameByID(p.id)
    if p.src == "vendor" or p.src == "own" then
      skipped = skipped + 1
    elseif name then
      local ok, s = pcall(a.ConvertToSearchString, ADDON, { searchString = name, isExact = true, quantity = p.n })
      if ok and s then terms[#terms + 1] = s end
    end
  end
  if #terms == 0 then
    ns.Print("Nothing to buy at the auction house for this one.")
    return
  end
  local ok, err = pcall(a.CreateShoppingList, ADDON, listName, terms)
  if ok then
    ns.Print("Auctionator shopping list \"" .. listName .. "\" created (" .. #terms .. " items"
      .. (skipped > 0 and (", " .. skipped .. " from vendor/own skipped") or "") .. ").")
  else
    ns.Print("Auctionator refused the shopping list: " .. tostring(err))
  end
end

-- Search the AH for items right now if the auction house is open (Auctionator's
-- MultiSearchExact); otherwise fall back to a shopping list for later.
function P.SearchNow(listName, itemIDs)
  local a = api()
  local names = {}
  for _, id in ipairs(itemIDs) do
    local n = C_Item.GetItemNameByID(id)
    if n then names[#names + 1] = n end
  end
  if #names == 0 then
    ns.Print("Item names still loading; try again in a moment.")
    return
  end
  local ahOpen = AuctionHouseFrame and AuctionHouseFrame:IsShown()
  if a and ahOpen and a.MultiSearchExact then
    local ok, err = pcall(a.MultiSearchExact, ADDON, names)
    if ok then
      ns.Print("Searching the AH for " .. table.concat(names, ", ") .. ".")
      return
    end
    ns.Print("Auctionator couldn't search: " .. tostring(err))
  end
  local parts = {}
  for _, id in ipairs(itemIDs) do parts[#parts + 1] = { id = id, n = 1, src = "ah" } end
  P.MakeShoppingList(listName, parts)
  if not ahOpen then ns.Print("Open the auction house and run it from Auctionator's Shopping tab, or shift-click again there.") end
end

-- Refresh the window when Auctionator finishes a scan.
ns.On("PLAYER_LOGIN", function()
  local a = api()
  if a and a.RegisterForDBUpdate then
    pcall(a.RegisterForDBUpdate, ADDON, function()
      P.ClearCache()
      ns.Debounce("ahupdate", 1, function() ns.UI.Refresh() end)
    end)
  end
end)
