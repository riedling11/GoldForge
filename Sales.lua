-- GoldForge: Sales
-- Sell-through tracking: what you post, what sells, what expires.
--
--   Posts   : hooked from C_AuctionHouse.PostItem / PostCommodity as you list.
--   Sold    : "Auction successful" mail invoices (count + money), so sales made
--             while you were offline count too.
--   Expired : "Auction expired" mail (the returned item and count).
--   Mail is counted once: each auction mail gets a key from its subject, amount
--   and (approximate) send time, remembered for 35 days.
--
-- Stored account-wide (the AH is shared): GoldForgeDB.sales[itemID] =
--   { posted, sold, expired, copper, first, last }   first/last = post times
-- Sell rate     = sold / (sold + expired), shown once 3+ units have resolved.
-- Sold per day  = sold / days since the first post (at least 1 day).

local ADDON, ns = ...
local SL = {}
ns.Sales = SL

local MIN_RESOLVED = 3
local MAIL_DAYS = 30           -- auction mail lasts 30 days
local SEEN_KEEP = 35 * 86400

local function db()
  GoldForgeDB.sales = GoldForgeDB.sales or {}
  GoldForgeDB.salesNames = GoldForgeDB.salesNames or {}  -- lower-case name -> itemID
  GoldForgeDB.salesSeenMail = GoldForgeDB.salesSeenMail or {}
  return GoldForgeDB.sales
end

local function rec(itemID)
  local s = db()
  s[itemID] = s[itemID] or { posted = 0, sold = 0, expired = 0, copper = 0 }
  return s[itemID]
end

------------------------------------------------------------------------
-- posting
------------------------------------------------------------------------

local function recordPost(itemLocation, quantity)
  local ok, itemID = pcall(C_Item.GetItemID, itemLocation)
  if not ok or not itemID then return end
  local r = rec(itemID)
  local now = time()
  r.posted = r.posted + (quantity or 1)
  r.first = r.first or now
  r.last = now
  local name = C_Item.GetItemNameByID(itemID)
  if name then GoldForgeDB.salesNames[name:lower()] = itemID end
  ns.Debug(("posted %dx item %d"):format(quantity or 1, itemID))
end

local hooked = false
ns.On("PLAYER_LOGIN", function()
  db()
  if hooked then return end -- hook once: a second hook would count every post twice
  hooked = true
  if C_AuctionHouse and hooksecurefunc then
    if C_AuctionHouse.PostItem then
      hooksecurefunc(C_AuctionHouse, "PostItem", function(item, _, quantity) recordPost(item, quantity) end)
    end
    if C_AuctionHouse.PostCommodity then
      hooksecurefunc(C_AuctionHouse, "PostCommodity", function(item, _, quantity) recordPost(item, quantity) end)
    end
  end
end)

------------------------------------------------------------------------
-- mail
------------------------------------------------------------------------

local function toPattern(fmt)
  if not fmt then return nil end
  local p = fmt:gsub("([%(%)%.%[%]%*%+%-%?%^%$])", "%%%1")
  p = p:gsub("%%s", "(.+)")
  return "^" .. p .. "$"
end

local PAT_SOLD = toPattern(AUCTION_SOLD_MAIL_SUBJECT or "Auction successful: %s")
local PAT_EXPIRED = toPattern(AUCTION_EXPIRED_MAIL_SUBJECT or "Auction expired: %s")

local function idFromName(name)
  if not name then return nil end
  local id = GoldForgeDB.salesNames[name:lower()]
  if id then return id end
  if C_Item.GetItemInfoInstant then
    local ok, iid = pcall(C_Item.GetItemInfoInstant, name)
    if ok and iid then return iid end
  end
  return nil
end

local function pruneSeen()
  local cutoff = time() - SEEN_KEEP
  for k, t in pairs(GoldForgeDB.salesSeenMail) do
    if t < cutoff then GoldForgeDB.salesSeenMail[k] = nil end
  end
end

function SL.ScanInbox()
  if not GetInboxNumItems then return end
  db()
  local now = time()
  local seen = GoldForgeDB.salesSeenMail
  local counted = 0
  for i = 1, (GetInboxNumItems() or 0) do
    local _, _, _, subject, money, _, daysLeft = GetInboxHeaderInfo(i)
    if subject and daysLeft then
      local sentAt = math.floor((now - (MAIL_DAYS - daysLeft) * 86400) / 600) -- 10-minute buckets
      local soldName = PAT_SOLD and subject:match(PAT_SOLD)
      local expiredName = not soldName and PAT_EXPIRED and subject:match(PAT_EXPIRED)
      if soldName or expiredName then
        local base = subject .. "|" .. tostring(money or 0) .. "|"
        local key = base .. sentAt
        -- the computed send time can drift across a bucket edge between scans: check neighbours
        if not (seen[key] or seen[base .. (sentAt - 1)] or seen[base .. (sentAt + 1)]) then
          if soldName then
            local _, itemName, _, _, _, _, _, _, _, count = GetInboxInvoiceInfo(i)
            local id = idFromName(itemName or soldName)
            if id then
              local r = rec(id)
              r.sold = r.sold + (count or 1)
              r.copper = r.copper + (money or 0)
              seen[key] = now
              counted = counted + 1
            end
          else
            local _, itemID, _, count = GetInboxItem(i, 1)
            local id = itemID or idFromName(expiredName)
            if id then
              local r = rec(id)
              r.expired = r.expired + (count or 1)
              seen[key] = now
              counted = counted + 1
            end
          end
        end
      end
    end
  end
  if counted > 0 then
    ns.Debug("counted " .. counted .. " auction mails")
    pruneSeen()
    ns.UI.Refresh()
  end
end

ns.On("MAIL_INBOX_UPDATE", function() ns.Debounce("mailscan", 0.5, SL.ScanInbox) end)

------------------------------------------------------------------------
-- queries
------------------------------------------------------------------------

-- returns { rate (0-1), sold, expired, posted, perDay, avgPrice } or nil if no data
function SL.Get(itemID)
  local r = GoldForgeDB and GoldForgeDB.sales and GoldForgeDB.sales[itemID]
  if not r then return nil end
  local resolved = r.sold + r.expired
  local out = { sold = r.sold, expired = r.expired, posted = r.posted }
  if resolved >= MIN_RESOLVED then out.rate = r.sold / resolved end
  if r.first and r.sold > 0 then
    local days = math.max(1, (time() - r.first) / 86400)
    out.perDay = r.sold / days
  end
  if r.sold > 0 then out.avgPrice = r.copper / r.sold end
  return out
end
