-- GoldForge: UI
-- One movable window: tabs, two toggles, sortable columns, a fixed pool of
-- rows scrolled by mouse wheel or slider. Plain frames only (no libraries).

local ADDON, ns = ...
local UI = {}
ns.UI = UI

local WIDTH, HEIGHT = 780, 560
local ROWS, ROW_H = 17, 20
local MAX_COLS = 8
local MAX_PROF_BUTTONS = 7

local frame, slider, statusText, emptyText
local L -- layout for the current window style (native or plain), set when the window is built
local TAB_LABEL = { best = "Best now", craft = "Crafting", learn = "Learn", raw = "Sell raw?",
                    mobs = "Mobs", fish = "Fishing", herbs = "Gathering", flips = "Flips" }
local rows, headers, tabButtons, profButtons = {}, {}, {}, {}
local state = { tab = "best", prof = nil, sortKey = "profit", sortDesc = true, offset = 0, data = {} }

------------------------------------------------------------------------
-- formatting
------------------------------------------------------------------------

local function money(c)
  if not c then return "|cff808080--|r" end
  local neg = c < 0
  c = math.floor(math.abs(c) + 0.5)
  local s = GetMoneyString and GetMoneyString(c, true) or (c .. "c")
  return neg and ("|cffff4040-|r" .. s) or s
end

-- Money colored by size within its column: small = pale, the best = bright green.
local function moneyScaled(c, max)
  if not c then return "|cff808080--|r" end
  if c < 0 then return "|cffff4040-" .. money(-c):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "|r" end
  local f = (max and max > 0) and math.min(1, c / max) or 0
  local r, g, b = 0.85 - 0.6 * f, 0.85 + 0.15 * f, 0.85 - 0.6 * f
  -- %x needs whole numbers (stricter Lua versions reject fractions)
  return ("|cff%02x%02x%02x"):format(math.floor(r * 255), math.floor(g * 255), math.floor(b * 255)) .. money(c) .. "|r"
end

local function age(d)
  if not d then return "|cff808080--|r" end
  if d == 0 then return "|cff40ff40today|r" end
  if d <= 2 then return "|cffffff00" .. d .. "d|r" end
  return "|cffff8040" .. d .. "d|r"
end

local function supply(row)
  if not row.supplyPct then return row.listed and tostring(row.listed) or "|cff808080--|r" end
  local p = row.supplyPct
  local color = (p > 25 and "ff4040") or (p < -20 and "40ff40") or "ffffff"
  return ("|cff%s%+.0f%%|r"):format(color, p)
end

local DIFF = { [0] = "|cffff8040orange|r", [1] = "|cffffff00yellow|r", [2] = "|cff40c040green|r", [3] = "|cff808080gray|r" }

local SOURCE_COLOR = { trainer = "ffffff", vendor = "ffffff", AH = "66ccff", drop = "a0a0a0", quest = "ffff66", auto = "40ff40" }
local function howToLearn(row)
  if not row.source then return "|cff808080unknown|r" end
  local key = row.source:match("^%S+")
  return "|cff" .. (SOURCE_COLOR[key] or "ffffff") .. row.source .. "|r" .. (row.here and "  |cff40ff40Here|r" or "")
end

-- Learn rows: is a trainer or vendor for the chosen way of learning in your current zone?
local function learnHere(d)
  if not d.source or d.source == "AH" then return false end
  local zone = GetZoneText and GetZoneText() or ""
  local function check(list, vendors)
    for _, v in ipairs(list or {}) do
      local id = vendors and v[1] or v
      local n = ns.OverlayNPC and ns.OverlayNPC[id]
      if n and n[2] == zone and not ns.NpcHidden(id) then return true end
    end
    return false
  end
  if d.source:find("^vendor") then return check(d.vendors, true) end
  return check(d.trainers)
end

local function needSkill(row)
  if not row.minSkill then return "|cff808080?|r" end
  return (row.needSkill and "|cffff4040" or "|cff40ff40") .. row.minSkill .. "|r"
end

local function payback(row)
  if not row.payback then return "|cff808080--|r" end
  return row.payback .. " crafts"
end

local function verdict(row)
  if row.verdict == "craft" then return "|cff40ff40craft|r" end
  if row.verdict == "sell" then return "|cffffff00sell raw|r" end
  return "|cff808080--|r"
end

local PROF_TAG = { ["First Aid"] = "FA", ["Blacksmithing"] = "BS", ["Leatherworking"] = "LW", ["Engineering"] = "Eng" }
local function profTag(prof)
  if not prof then return "" end
  return " |cff808080" .. (PROF_TAG[prof] or prof:sub(1, 4)) .. "|r"
end

local function itemName(row)
  local name = row.name or "?"
  local tag = (state.prof == nil and row.prof) and profTag(row.prof) or ""
  if row.itemID and C_Item and C_Item.GetItemQualityByID and ITEM_QUALITY_COLORS then
    local q = C_Item.GetItemQualityByID(row.itemID)
    local c = q and ITEM_QUALITY_COLORS[q]
    if c and c.hex then return c.hex .. name .. "|r" .. tag end
  end
  return name .. tag
end

------------------------------------------------------------------------
-- column sets per tab: key = sort field, fmt = how to show the row
------------------------------------------------------------------------

local COLUMNS = {
  craft = {
    { key = "name",      label = "Makes",         w = 185, fmt = itemName, left = true },
    { key = "profit",    label = "Profit / craft", w = 95, scale = true, fmt = function(r, mx) return moneyScaled(r.profit, mx) end },
    { key = "cost",      label = "Materials",     w = 80,  fmt = function(r) return money(r.cost) end },
    { key = "value",     label = "Sells for",     w = 80,  fmt = function(r) return money(r.value) end },
    { key = "age",       label = "Price age",     w = 60,  fmt = function(r) return age(r.age) end },
    { key = "supplyPct", label = "Listed vs 14d", w = 85,  fmt = supply },
    { key = "sellSort",  label = "You sell",      w = 70,  fmt = function(r) return UI.SellText(r) end },
    { key = "diff",      label = "Skill-up",      w = 60,  fmt = function(r) return DIFF[r.diff] or "" end },
  },
  learn = {
    { key = "name",      label = "Makes",         w = 210, fmt = itemName, left = true },
    { key = "profit",    label = "Profit / craft", w = 100, scale = true, fmt = function(r, mx) return moneyScaled(r.profit, mx) end },
    { key = "cost",      label = "Materials",     w = 90,  fmt = function(r) return money(r.cost) end },
    { key = "learnCost", label = "Learn cost",    w = 90,  fmt = function(r) return money(r.learnCost) end },
    { key = "payback",   label = "Pays back in",  w = 90,  fmt = payback },
    { key = "minSkill",  label = "Skill",         w = 60,  fmt = needSkill },
    { key = "source",    label = "How to learn",  w = 100, fmt = howToLearn },
  },
  raw = {
    { key = "name",       label = "You have",            w = 190, fmt = itemName, left = true },
    { key = "have",       label = "Count",               w = 55,  fmt = function(r) return tostring(r.have or 0) end },
    { key = "rawEach",    label = "Sell raw (each)",     w = 100, fmt = function(r) return money(r.rawEach) end },
    { key = "craftEach",  label = "Crafted (each)",      w = 100, fmt = function(r) return money(r.craftEach) end },
    { key = "bestRecipe", label = "Best recipe",         w = 150, fmt = function(r) return r.bestRecipe or "" end, left = true },
    { key = "gain",       label = "Extra if crafted",    w = 100, scale = true, fmt = function(r, mx) return moneyScaled(r.gain, mx) end },
    { key = "verdict",    label = "Do",                  w = 55,  fmt = verdict },
  },
}

-- farm tabs ----------------------------------------------------------
local function perHour(r, mx)
  if r.oneSpawn then return "|cff808080one spawn|r" end
  if not r.perHour then return "|cff808080--|r" end
  return moneyScaled(r.perHour, mx) .. (r.depth and " |cffff8040!|r" or "") .. (r.slow and " |cffff9933slow|r" or "")
end

local function mobName(r)
  local rank = r.rank and ns.Farm.RankText(r.rank)
  return ns.Farm.RankName(r.name or "?", r.rank) .. " |cff808080" .. (r.levelText or "") .. "|r" .. (rank and (" " .. rank) or "")
end

local function coinText(r)
  if not r.coin then return "|cff808080?|r" end
  if r.coinEst then return money(r.coin) .. " |cff808080est|r" end
  return money(r.coin)
end

local function dataText(r)
  if r.source and r.source:find("^you") then return "|cff40ff40" .. r.source .. "|r" end
  if not r.verified then return "|cffff8040" .. (r.source or "") .. "|r" end
  return "|cff808080" .. (r.source or "") .. "|r"
end

local function fishSkill(r)
  local need = r.noEscape and (r.noEscape > 0 and r.noEscape or 0) or "?"
  local color = (r.noEscape and r.skill >= r.noEscape) and "40ff40" or "ffff00"
  return ("|cff%s%s|r"):format(color, tostring(need))
end

local function pct(v) return v and ("%d%%"):format(math.floor(v * 100 + 0.5)) or "--" end

COLUMNS.mobs = {
  { key = "name",    label = "Mob",          w = 200, fmt = mobName, left = true },
  { key = "zone",    label = "Zone",         w = 115, left = true,
    fmt = function(r) return (r.zone and r.zone ~= "") and r.zone or "|cff808080location unknown|r" end },
  { key = "perKill", label = "Per kill",     w = 85,  fmt = function(r) return money(r.perKill) end },
  { key = "coin",    label = "Coin",         w = 65,  fmt = coinText },
  { key = "perHour", label = "Gold / hour",  w = 95,  scale = true, fmt = perHour },
  { key = "source",  label = "Data",         w = 60,  fmt = dataText },
  { key = "top",     label = "Best drop",    w = 105, left = true, fmt = function(r)
      if r.matchedDrop then return "|cff66ccff" .. r.matchedDrop .. "|r" end
      return r.top or "" end },
}
COLUMNS.fish = {
  { key = "zone",     label = "Zone",          w = 150, fmt = function(r) return r.zone end, left = true },
  { key = "noEscape", label = "No-miss skill", w = 90,  fmt = fishSkill },
  { key = "catch",    label = "Catch",         w = 60,  fmt = function(r) return pct(r.catch) end },
  { key = "perCast",  label = "Per cast",      w = 85,  fmt = function(r) return money(r.perCast) end },
  { key = "perHour",  label = "Gold / hour",   w = 95,  scale = true, fmt = perHour },
  { key = "catches",  label = "Data",          w = 90,  fmt = function(r)
      return r.dataSrc == "seen" and ("|cff40ff40" .. r.catches .. " catches|r") or "|cff808080Classic|r" end },
  { key = "top",      label = "Best catch",    w = 150, fmt = function(r) return r.top or "" end, left = true },
}
COLUMNS.herbs = {
  { key = "zone",     label = "Zone",          w = 150, left = true, fmt = function(r)
      if state.gatherProf == nil and #ns.Farm.GatherProfessions() > 1 then
        return r.zone .. " |cff808080" .. (r.kind == "Mining" and "Mine" or "Herb") .. "|r"
      end
      return r.zone end },
  { key = "eligible", label = "Nodes",         w = 60,  fmt = function(r) return r.eligible .. "/" .. r.total end },
  { key = "perNode",  label = "Per node",      w = 85,  fmt = function(r) return money(r.perNode) end },
  { key = "perHour",  label = "Gold / hour",   w = 95,  scale = true, fmt = perHour },
  { key = "spawns",   label = "Node spawns",   w = 85,  fmt = function(r) return tostring(r.spawns) end },
  { key = "top",      label = "Best node",     w = 150, fmt = function(r) return r.top or "" end, left = true },
  { key = "side",     label = "Side",          w = 95,  fmt = function(r) return r.side or "" end },
}

COLUMNS.flips = {
  { key = "name",       label = "Buy from vendor", w = 160, fmt = itemName, left = true },
  { key = "buy",        label = "Costs",           w = 62,  fmt = function(r) return money(r.buy) end },
  { key = "sell",       label = "Sells for",       w = 68,  fmt = function(r) return money(r.sell) end },
  { key = "profit",     label = "Profit each",     w = 75,  scale = true, fmt = function(r, mx) return moneyScaled(r.profit, mx) end },
  { key = "margin",     label = "Margin",          w = 50,  fmt = function(r) return ("%d%%"):format(math.floor(r.margin * 100 + 0.5)) end },
  { key = "stockSort",  label = "Stock",           w = 65,  fmt = function(r)
      return "|cffffff00" .. r.limited .. " limited|r" end },
  { key = "nearSort",   label = "Nearby",          w = 85,  fmt = function(r) return ns.NearbyText(r.here, r.dist, r.otherContinent) end },
  { key = "vendorName", label = "Vendor",          w = 165, fmt = function(r) return r.vendorName or "" end, left = true },
}

function UI.SellText(r)
  if r.sellRate then
    local c = r.sellRate >= 0.7 and "40ff40" or (r.sellRate >= 0.4 and "ffff00" or "ff4040")
    return ("|cff%s%d%%|r"):format(c, math.floor(r.sellRate * 100 + 0.5))
  end
  if r.sold or r.expired then return "|cff808080" .. ((r.sold or 0) + (r.expired or 0)) .. " so far|r" end
  return "|cff808080--|r"
end

local SECTION_COLOR = { "66ccff", "ffd100", "40ff40" }
COLUMNS.best = {
  { key = "order", label = "",         w = 92,  left = true, fmt = function(r)
      if r.setup then return r.kind or "" end
      return "|cff" .. (SECTION_COLOR[r.section] or "ffffff") .. (r.rank == 1 and "#1 " or "") .. (r.kind or "") .. "|r" end },
  { key = "name",  label = "What",     w = 190, fmt = function(r) return r.name or "" end, left = true },
  { key = "where", label = "Where",    w = 138, fmt = function(r) return r.where or "" end, left = true },
  { key = "value", label = "Worth",    w = 115, scale = "section", fmt = function(r, mx)
      if r.setup or not r.value then return "" end
      return moneyScaled(r.value, mx and mx[r.section]) .. "|cff808080" .. (r.unit or "") .. "|r" end },
  { key = "basis", label = "Based on", w = 185, fmt = function(r) return "|cff808080" .. (r.basis or "") .. "|r" end, left = true },
}

local FARM_TABS = { mobs = true, fish = true, herbs = true }
local PROF_TABS = { craft = true, learn = true, raw = true }
local DEFAULT_SORT = { best = "order", craft = "profit", learn = "profit", raw = "gain", mobs = "perHour", fish = "perHour", herbs = "perHour", flips = "profit" }

------------------------------------------------------------------------
-- sorting / data
------------------------------------------------------------------------

local function sortData()
  local key, desc = state.sortKey, state.sortDesc
  table.sort(state.data, function(a, b)
    local va, vb = a[key], b[key]
    if va == nil and vb == nil then return (a.name or "") < (b.name or "") end
    if va == nil then return false end -- missing values always last
    if vb == nil then return true end
    if type(va) ~= type(vb) then va, vb = tostring(va), tostring(vb) end
    if va == vb then return (a.name or "") < (b.name or "") end
    if desc then return va > vb end
    return va < vb
  end)
end

local function statusLine()
  local parts = {}
  if not ns.Prices.HasAuctionator() then
    parts[#parts + 1] = "|cffff4040Auctionator not loaded: no prices|r"
  end
  local char = ns.Char()
  local scanned = {}
  if char then
    for _, pr in pairs(char.recipes or {}) do scanned[#scanned + 1] = pr.name .. " " .. (pr.skill or "?") end
  end
  table.sort(scanned)
  if #scanned == 0 then
    parts[#parts + 1] = "|cffffff00Open a profession window to scan your recipes.|r"
  else
    parts[#parts + 1] = "Scanned: " .. table.concat(scanned, ", ")
  end
  if FARM_TABS[state.tab] then
    local rate = { mobs = ("%g kills/hr"):format(ns.Setting("killsPerHour")),
                   fish = ("%g casts/hr"):format(ns.Setting("castsPerHour")),
                   herbs = ("%g nodes/hr x %g"):format(ns.Setting("nodesPerHour"), ns.Setting("herbsPerNode")) }
    if state.tab == "mobs" then
      rate.mobs = rate.mobs .. (", elites %d%%"):format(math.floor(ns.Setting("eliteSpeed") * 100 + 0.5))
    end
    parts = { "Theory: " .. rate[state.tab] .. " (/goldforge rate)", "rare drops (<2%) left out" }
    if state.tab == "mobs" and ns.Setting("mobAllLevels") then parts[#parts + 1] = "all levels" end
    if state.tab == "mobs" and ns.Farm.searchFellBack then
      parts[#parts + 1] = "|cffffff00no matches at your level: showing all levels|r"
    end
    if ns.FarmMeta then parts[#parts + 1] = "Farm data: ForeverDB.net (" .. (ns.FarmMeta.build or "?") .. ")" end
  end
  if state.tab == "flips" then
    parts = { ("Margin >= %g%%, profit >= %dc (/goldforge flips)"):format(ns.Setting("flipMinMargin") * 100, ns.Setting("flipMinProfit")) }
    if ns.VendorMeta then parts[#parts + 1] = "Vendor data: ForeverDB.net (" .. (ns.VendorMeta.build or "?") .. ")" end
  end
  parts[#parts + 1] = ("AH cut %g%%"):format(ns.Setting("ahCut") * 100)
  if state.tab == "best" then
    local build = ns.DataBuild()
    if build then
      if ns.DataIsStale() then
        table.insert(parts, 1, "|cffff9020data from game build " .. build .. " (game is on " .. ns.GameBuild() .. "; check for an update)|r")
      else
        table.insert(parts, 1, "|cff808080data from game build " .. build .. "|r")
      end
    end
  end
  if state.tab == "learn" and ns.OverlayMeta then
    parts[#parts + 1] = "Learn data: ForeverDB.net (" .. (ns.OverlayMeta.build or "?") .. ")"
  end
  if PROF_TABS[state.tab] and state.prof then parts[#parts + 1] = "Showing: " .. state.prof end
  parts[#parts + 1] = #state.data .. " rows"
  return table.concat(parts, "  |  ")
end

------------------------------------------------------------------------
-- rendering
------------------------------------------------------------------------

-- Icon for a row: its own item, else the most valuable drop/catch/herb it stands for.
function UI.RowIcon(d)
  if d.icon then return d.icon end
  local id = d.itemID or d.topID
  if not id or not C_Item then return nil end
  if C_Item.GetItemIconByID then
    local ok, tex = pcall(C_Item.GetItemIconByID, id)
    if ok and tex then return tex end
  end
  if C_Item.GetItemInfoInstant then
    local ok, _, _, _, _, tex = pcall(C_Item.GetItemInfoInstant, id)
    if ok and tex then return tex end
  end
  return nil
end

local function layoutColumns()
  local cols = COLUMNS[state.tab]
  local x = 0
  for i = 1, MAX_COLS do
    local col = cols[i]
    local h = headers[i]
    if col then
      h:ClearAllPoints()
      h:SetPoint("TOPLEFT", frame.listArea, "TOPLEFT", x, 0)
      h:SetWidth(col.w)
      local arrow = ""
      if state.sortKey == col.key and col.label ~= "" then arrow = state.sortDesc and " v" or " ^" end
      h.text:SetText(col.label .. arrow)
      h.text:SetJustifyH(col.left and "LEFT" or "RIGHT")
      h:Show()
      local pad = (i == 1) and 24 or 4 -- first column leaves room for the icon
      for _, row in ipairs(rows) do
        local fs = row.cells[i]
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", row, "LEFT", x + pad, 0)
        fs:SetWidth(col.w - pad - 4)
        fs:SetJustifyH(col.left and "LEFT" or "RIGHT")
        fs:Show()
      end
      x = x + col.w
    else
      h:Hide()
      for _, row in ipairs(rows) do row.cells[i]:Hide() end
    end
  end
end

local function render()
  if not frame then return end
  local cols = COLUMNS[state.tab]
  local n = #state.data
  local maxOffset = math.max(0, n - ROWS)
  if state.offset > maxOffset then state.offset = maxOffset end
  -- column maxima for color scaling (per section on Best now)
  local maxes = {}
  for c, col in ipairs(cols) do
    if col.scale == "section" then
      local m = {}
      for _, d in ipairs(state.data) do
        local v = d[col.key]
        if type(v) == "number" and not d.setup and v > (m[d.section] or 0) then m[d.section] = v end
      end
      maxes[c] = m
    elseif col.scale then
      local m = 0
      for _, d in ipairs(state.data) do
        local v = d[col.key]
        if type(v) == "number" and v > m then m = v end
      end
      maxes[c] = m
    end
  end

  for i, row in ipairs(rows) do
    local d = state.data[state.offset + i]
    row.data = d
    if d then
      local icon = UI.RowIcon(d)
      if icon then row.icon:SetTexture(icon) row.icon:Show() else row.icon:Hide() end
      if d.isHeader then
        for c = 1, MAX_COLS do row.cells[c]:SetText("") end
        row.headerText:SetText("|cffffd100" .. (d.name or "") .. "|r  |cff9d9d9d" .. (d.note or "") .. "|r")
        row.headerText:Show()
        row.headerBG:Show()
      else
        row.headerText:Hide()
        row.headerBG:Hide()
        for c, col in ipairs(cols) do
          local ok, text = pcall(col.fmt, d, maxes[c])
          row.cells[c]:SetText(ok and text or "?")
        end
      end
      if d.rank == 1 then row.topBG:Show() else row.topBG:Hide() end
      if d.here and (state.tab == "flips" or state.tab == "learn") then row.hereBG:Show() else row.hereBG:Hide() end
      row:Show()
    else
      row:Hide()
    end
  end
  slider:SetMinMaxValues(0, maxOffset)
  slider:SetValue(state.offset)
  if maxOffset == 0 then slider:Hide() else slider:Show() end

  if n == 0 then
    local msg = {
      craft = "Nothing to rank yet.\n\nOpen a profession window so GoldForge can read your recipes,\nand do an Auctionator scan at the auction house for prices.",
      learn = "No priced recipes to learn.\n\nOpen a profession window so GoldForge can read your recipes.",
      raw = "None of the materials in your bags are used by a recipe you know,\nor they have no price yet.",
      mobs = (ns.Engine.mobSearch and ns.Engine.mobSearch ~= "")
        and "No mobs match that search in your level range.\n\nTry fewer words, or tick \"All levels\"."
        or "No mobs with priced drops in your level range.\n\nDo a full Auctionator scan, or widen the range with /goldforge rate range 8 2.",
      fish = "Nothing to show: this character has no Fishing,\nor no zone your skill can fish.",
      herbs = "Nothing to show: this character has no Herbalism or Mining,\nor no zone has nodes at your skill.\n\nSkinning isn't ranked yet: ForeverDB has no leather-per-mob data.",
      best = "Nothing to recommend yet.\n\nDo a full Auctionator scan and open your profession windows once.",
      flips = "No limited-stock flips right now.\n\nDo a full Auctionator scan, or lower the bar with /goldforge flips 10 10.",
    }
    emptyText:SetText(msg[state.tab] or "")
    emptyText:Show()
  else
    emptyText:Hide()
  end
  statusText:SetText(statusLine())
end


------------------------------------------------------------------------
-- "how to read this" line at the top of each tab, with a ? for the details
------------------------------------------------------------------------

-- One-line guide per tab (shown under the title) + tooltip bullets.
-- {cut} {kph} {elite} {casts} {nodes} {yield} are replaced with the live settings.
local helpPanel, helpButton -- help page (built on first use, see "Help page" below)

local GUIDE = {
  best = { "Your best options right now, one section per way of earning. Compare within a section, not across.",
    { "Farming is gold per hour, Crafting is gold per day the AH buys from you, Flips are gold per trip.",
      "The units differ on purpose: crafting is limited by what sells, a flip is a one-off trip.",
      "#1 in each section is highlighted. Click any row to open its tab.",
      "Getting started (until done) lists what GoldForge still needs from you." } },
  craft = { "Recipes you know, ranked by profit per craft after the {cut} AH cut. Brighter green = more profit.",
    { "Profit = sale price x items made x (1 - {cut}) - materials.",
      "Sale prices are conservative: the lower of today's AH price and its 14-day average.",
      "Materials are priced at what they cost today (vendor or AH, whichever is cheaper).",
      "Hover a row: each material and where its price comes from, price trend, your own sales.",
      "Click: Auctionator shopping list for the materials.",
      "'You sell' = your sell rate once 3+ have sold or expired.",
      "'Listed vs 14d' = how many are on the AH now vs the last two weeks (supply, not sales).",
      "Tick 'gathered materials cost nothing' to value your own herbs, ore and fish as free." } },
  learn = { "Recipes you don't know yet, with what they'd earn and the cheapest way to learn them.",
    { "Learn cost is the cheapest option: trainer, vendor, or the recipe item on the AH.",
      "'Pays back in' = crafts needed to earn the learn cost back.",
      "Click: map pin to the nearest trainer or vendor (or a mob that drops the recipe).",
      "Green rows (and 'Here'): you can learn it in the zone you're in.",
      "Shift-click: shopping list for the materials.",
      "Tick 'Only what I can learn now' to hide recipes above your skill or drop-only." } },
  raw = { "Materials in your bags: sell them as they are, or craft them into something worth more?",
    { "'Sell raw (each)' = conservative AH price after the {cut} cut (vendor price if no AH price).",
      "'Crafted (each)' = what one unit earns inside your best known recipe.",
      "'Do' says craft when crafting beats selling raw by more than 5%." } },
  mobs = { "Mobs near your level, ranked by gold per hour from their drops and coin. Search finds mobs, zones or drops.",
    { "Per kill = common drops (2%+) at their value + coin. Rare drops are listed but not averaged.",
      "Prices are conservative: the lower of today's AH price and its 14-day average.",
      "Gold/hour assumes {kph} kills/hr until you've farmed a mob for 10 minutes; then your own rate.",
      "Coin marked 'est' is your average near that level until you've looted the mob 3 times.",
      "An orange ! means you'd farm more of an item per hour than the AH has listed.",
      "Elites are marked slow and use {elite}% of that kill rate. Rares and bosses spawn once: 'one spawn', no gold/hour.",
      "Click: map pin. Right-click: hide a mob. 'Here' searches your current zone.",
      "Mousing over a mob in game teaches GoldForge whether it's friendly to you.",
      "Mob tooltips: hostile mobs show their value per kill when you mouse over them (Shift for all drops).",
      "Target panel: the same information for your target, kept on screen through the fight." } },
  fish = { "Zones you can fish, ranked by gold per hour from what's caught there.",
    { "Catches use what ForeverDB players caught in Forever where there's enough data.",
      "Catch % is approximate below the 'no-miss' skill. {casts} casts/hr is the assumed pace." } },
  herbs = { "Zones ranked by the herbs or ore you can gather there, weighted by how often each node spawns.",
    { "Use the Herbalism / Mining buttons when you have both.",
      "{nodes} nodes/hr and {yield} items per node are rough guesses: compare zones, don't bank on the gold.",
      "Mining counts the ore only, not stone or gems, so it reads a little low.",
      "Skinning isn't ranked: ForeverDB has no leather-per-mob data." } },
  flips = { "Limited-stock items NPC vendors sell for less than the AH pays. Real scarcity, your legwork.",
    { "Profit each = conservative AH price after the {cut} cut, minus the vendor price.",
      "Only limited-stock items: reselling what anyone can buy at a vendor isn't listed.",
      "Click: map pin to the nearest vendor. Shift-click: search the AH (window open) or a shopping list.",
      "Green rows: the vendor is in the zone you're in. 'Nearby' is the distance to it; 'This zone only' hides the rest.",
      "Darkmoon Faire vendors are hidden unless you tick 'Include Darkmoon Faire vendors'.",
      "Check the price age in the tooltip: rescan before buying." } },
}

-- replace {cut}, {kph}, ... with the current settings
local function fillGuide(text)
  return (text:gsub("{(%a+)}", function(k)
    if k == "cut" then return ("%g%%"):format(ns.Setting("ahCut") * 100)
    elseif k == "kph" then return ("%g"):format(ns.Setting("killsPerHour"))
    elseif k == "elite" then return ("%d"):format(math.floor(ns.Setting("eliteSpeed") * 100 + 0.5))
    elseif k == "casts" then return ("%g"):format(ns.Setting("castsPerHour"))
    elseif k == "nodes" then return ("%g"):format(ns.Setting("nodesPerHour"))
    elseif k == "yield" then return ("%g"):format(ns.Setting("herbsPerNode"))
    end
  end))
end

local guideFrame

local function createGuide()
  guideFrame = CreateFrame("Frame", nil, frame)
  guideFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", L.xTop - 4, L.yGuide)
  guideFrame:SetPoint("RIGHT", frame, "RIGHT", -30, 0)
  guideFrame:SetHeight(18)
  local help = CreateFrame("Button", nil, guideFrame)
  help:SetSize(16, 16)
  help:SetPoint("LEFT", 0, 0)
  local tex = help:CreateTexture(nil, "ARTWORK")
  tex:SetAllPoints()
  tex:SetTexture("Interface\\Common\\help-i")
  tex:SetTexCoord(0.15, 0.85, 0.15, 0.85)
  help:SetScript("OnEnter", function(self)
    local g = GUIDE[state.tab]
    if not g then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
    GameTooltip:SetText("How to read this tab")
    GameTooltip:AddLine(fillGuide(g[1]), 1, 1, 1, true)
    GameTooltip:AddLine(" ")
    for _, line in ipairs(g[2]) do GameTooltip:AddLine("• " .. fillGuide(line), 0.85, 0.85, 0.85, true) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Click Guide (right of this line) for the full guide. /goldforge tips off hides this line.", 0.5, 0.5, 0.5, true)
    GameTooltip:Show()
  end)
  help:SetScript("OnLeave", GameTooltip_Hide)
  guideFrame.text = guideFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  guideFrame.text:SetPoint("LEFT", help, "RIGHT", 6, 0)
  guideFrame.text:SetPoint("RIGHT", guideFrame, "RIGHT", 0, 0)
  guideFrame.text:SetJustifyH("LEFT")
  guideFrame.text:SetWordWrap(false)
  guideFrame.text:SetTextColor(0.9, 0.85, 0.65)
end

local function updateGuide()
  if not guideFrame then return end
  local g = GUIDE[state.tab]
  if g and ns.Setting("tipsShow") then
    guideFrame.text:SetText(fillGuide(g[1]))
    guideFrame:Show()
  else
    guideFrame:Hide()
  end
end

local function professionIcon(name)
  local char = ns.Char()
  for _, p in pairs(char and char.profs or {}) do
    if p.name == name and p.icon and p.icon ~= 0 then return p.icon end
  end
  return nil
end

-- The filter key for the current tab: crafting tabs share state.prof, Gathering has its own.
local function filterKey() return state.tab == "herbs" and "gatherProf" or "prof" end

local function layoutProfButtons()
  local names = {}
  if state.tab == "herbs" then
    for _, g in ipairs(ns.Farm.GatherProfessions()) do names[#names + 1] = g.name end
  else
    names = ns.Engine.ScannedProfessions()
  end
  local key = filterKey()
  if state[key] then -- forget a filter for a profession this character doesn't have
    local found = false
    for _, n in ipairs(names) do if n == state[key] then found = true end end
    if not found then state[key] = nil end
  end
  local show = (PROF_TABS[state.tab] or state.tab == "herbs") and #names > 1
  local list = { false }
  for _, n in ipairs(names) do list[#list + 1] = n end
  local x = 20
  for i = 1, MAX_PROF_BUTTONS do
    local b, prof = profButtons[i], list[i]
    if show and prof ~= nil then
      b.prof = prof or nil
      local icon = prof and professionIcon(prof)
      b:SetText((icon and ("|T" .. icon .. ":14:14:0:0|t ") or "") .. (prof or "All"))
      local fs = b:GetFontString()
      local w = math.max(56, ((fs and fs:GetStringWidth()) or 40) + 20)
      b:SetWidth(w)
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", frame, "TOPLEFT", L.xTop + x - 20, L.yRow2)
      x = x + w + 4
      if b.prof == state[key] then b:LockHighlight() else b:UnlockHighlight() end
      b:Show()
    else
      b:Hide()
    end
  end
end

function UI.Refresh()
  if not (frame and frame:IsShown()) then return end
  for _, cb in ipairs(UI.checks or {}) do -- settings can change from the options panel or /goldforge
    cb:SetChecked(ns.Setting(cb.settingKey) and true or false)
  end
  if frame.sessionReset then frame.sessionReset:SetEnabled(ns.Setting("sessionShow") and true or false) end
  if frame.tipToggle then frame.tipToggle.Sync() end
  if frame.panelToggle then frame.panelToggle.Sync() end
  if frame.flipsHereBtn then frame.flipsHereBtn.Sync() end
  layoutProfButtons()
  updateGuide()
  local filter = (PROF_TABS[state.tab] and state.prof) or (state.tab == "herbs" and state.gatherProf) or nil
  local ok, data = pcall(ns.Engine.Build, state.tab, filter)
  if not ok then
    ns.Print("couldn't build the list: " .. tostring(data))
    data = {}
  end
  if state.tab == "learn" then
    for _, d in ipairs(data) do d.here = learnHere(d) end
  end
  state.data = data
  sortData()
  layoutColumns()
  render()
end

------------------------------------------------------------------------
-- tooltip / click
------------------------------------------------------------------------

-- "Price: down 18% vs 14 days" from Auctionator's history (supply has its own tooltip line)
function UI.TrendLine(itemID)
  local s = itemID and ns.Prices.Supply(itemID)
  if not s then return nil end
  local function dir(p) return (p >= 0 and "up " or "down ") .. math.floor(math.abs(p) + 0.5) .. "%" end
  local parts = {}
  if s.pricePct then
    local c = s.pricePct < -10 and "|cffff8040" or (s.pricePct > 10 and "|cff40ff40" or "|cffffffff")
    parts[#parts + 1] = "Price: " .. c .. dir(s.pricePct) .. "|r vs 14 days"
  end
  if #parts == 0 then return nil end
  return table.concat(parts, "  |cff808080·|r  ")
end

local function itemLabel(id)
  local name = C_Item.GetItemNameByID(id)
  if not name and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
  return name or ("item " .. id)
end

local function showTooltip(row)
  local d = row.data
  if not d then return end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  if d.itemID then GameTooltip:SetItemByID(d.itemID) else GameTooltip:SetText(d.name or "?") end
  if not FARM_TABS[state.tab] then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("GoldForge", 1, 0.82, 0)
  end

  if FARM_TABS[state.tab] then
    UI.FarmTooltip(d)
    GameTooltip:Show()
    return
  end
  if state.tab == "flips" then
    UI.FlipTooltip(d)
    GameTooltip:Show()
    return
  end
  if state.tab == "best" and (d.isHeader or d.setup) then
    GameTooltip:SetText(d.name or "")
    if d.note then GameTooltip:AddLine(d.note, 0.8, 0.8, 0.8, true) end
    if d.basis and d.basis ~= "" then GameTooltip:AddLine(d.basis, 1, 1, 1, true) end
    GameTooltip:Show()
    return
  end
  if state.tab == "best" then
    GameTooltip:SetText(d.name or "?")
    GameTooltip:AddDoubleLine(d.kind, money(d.value) .. (d.unit or ""), 1, 0.82, 0, 1, 1, 1)
    if d.where and d.where ~= "" then GameTooltip:AddLine(d.where, 1, 1, 1) end
    GameTooltip:AddLine("Based on: " .. (d.basis or "?"), 0.7, 0.7, 0.7)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Farming is gold/hour, crafting is gold/day the market buys from you,", 0.6, 0.6, 0.6)
    GameTooltip:AddLine("flips are gold per trip: compare within a section, not across.", 0.6, 0.6, 0.6)
    GameTooltip:AddLine("Click: open the " .. (TAB_LABEL[d.tab] or d.tab or "") .. " tab.", 0.4, 0.8, 1)
    GameTooltip:Show()
    return
  end

  if state.tab == "raw" then
    GameTooltip:AddDoubleLine("Sell raw (" .. (d.rawSource or "?") .. ", each)", money(d.rawEach), 1, 1, 1)
    GameTooltip:AddDoubleLine("Crafted into " .. (d.bestRecipe or "?") .. " (each)", money(d.craftEach), 1, 1, 1)
    GameTooltip:AddLine("Crafted value = what the recipe sells for, minus your other materials,", 0.6, 0.6, 0.6)
    GameTooltip:AddLine("split across the units of this one it uses.", 0.6, 0.6, 0.6)
  else
    if d.qty and d.qty ~= 1 then GameTooltip:AddLine(("Makes %g per craft"):format(d.qty), 1, 1, 1) end
    for _, p in ipairs(d.parts or {}) do
      local SRC = { own = "you gather it", vendor = "from a vendor", ah = "AH price" }
      local each = p.each and (money(p.each) .. " each, " .. (SRC[p.src] or p.src or "")) or "|cffff4040no price|r"
      GameTooltip:AddDoubleLine(p.n .. " x " .. itemLabel(p.id), each, 1, 1, 1)
    end
    if d.value then
      GameTooltip:AddDoubleLine(("Sells for, after %g%% AH cut%s"):format(ns.Setting("ahCut") * 100,
        d.sellAvg and " |cff9d9d9d(14-day avg: today's price is higher)|r" or ""), money(d.value), 1, 1, 1)
    end
    local trend = UI.TrendLine(d.itemID)
    if trend then GameTooltip:AddLine(trend, 0.9, 0.9, 0.9) end
    if d.listed then
      local line = "Listed now: " .. d.listed
      if d.supplyPct then line = line .. (" (%+.0f%% vs the last 14 days)"):format(d.supplyPct) end
      GameTooltip:AddLine(line, 0.8, 0.8, 0.8)
      GameTooltip:AddLine("Listings measure supply, not sales.", 0.6, 0.6, 0.6)
    end
    if d.why then GameTooltip:AddLine("Not ranked: " .. d.why, 1, 0.4, 0.4) end
    if d.sold or d.expired then
      GameTooltip:AddLine(("Your sales: %d sold, %d expired%s"):format(d.sold or 0, d.expired or 0,
        d.perDay and (", %.1f a day"):format(d.perDay) or ""), 0.8, 0.8, 0.8)
    end
    if state.tab == "learn" then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("How to learn" .. (d.isNew and "  |cff66ccff(new in Forever)|r" or ""), 1, 0.82, 0)
      if d.minSkill then
        GameTooltip:AddLine("Needs " .. d.prof .. " " .. d.minSkill, d.needSkill and 1 or 0.25, d.needSkill and 0.25 or 1, 0.25)
      end
      if d.liveWhere then GameTooltip:AddLine("Trainer (seen live): " .. d.liveWhere, 1, 1, 1) end
      local function list(label, ids, max)
        if not ids then return end
        for i = 1, math.min(#ids, max) do
          GameTooltip:AddLine((i == 1 and label or "    ") .. ns.Engine.NpcText(ids[i]), 0.9, 0.9, 0.9)
        end
        if #ids > max then GameTooltip:AddLine("    ... and " .. (#ids - max) .. " more", 0.6, 0.6, 0.6) end
      end
      if d.trainers then list("Trainer: ", d.trainers, 3) end
      if d.vendors then
        for i = 1, math.min(#d.vendors, 3) do
          local v = d.vendors[i]
          local price = (v[3] and v[3] ~= "") and v[3] or money(v[2])
          GameTooltip:AddDoubleLine((i == 1 and "Vendor: " or "    ") .. ns.Engine.NpcText(v[1]), price, 0.9, 0.9, 0.9)
        end
      end
      if d.recipeItem then
        local ah = ns.Prices.AH(d.recipeItem)
        GameTooltip:AddDoubleLine("Recipe on the AH", ah and money(ah) or "|cff808080not seen|r", 0.9, 0.9, 0.9)
      end
      if d.drops then list("Drops from: ", d.drops, 4) end
      if d.quests then GameTooltip:AddLine("Quest: " .. table.concat(d.quests, ", "), 0.9, 0.9, 0.9) end
      if not d.source then GameTooltip:AddLine("How to learn this isn't known.", 0.6, 0.6, 0.6) end
      if d.fromList then GameTooltip:AddLine("Learn data: ForeverDB.net", 0.5, 0.5, 0.5) end
    end
    if state.tab == "learn" then
      GameTooltip:AddLine(d.source == "AH" and "Click: Auctionator shopping list for the recipe"
        or "Click: map pin to where you learn it", 0.4, 0.8, 1)
      GameTooltip:AddLine("Shift-click: Auctionator shopping list for the materials", 0.4, 0.8, 1)
    else
      GameTooltip:AddLine("Click: Auctionator shopping list for the materials", 0.4, 0.8, 1)
    end
  end
  GameTooltip:Show()
end

function UI.FlipTooltip(d)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("GoldForge flip", 1, 0.82, 0)
  GameTooltip:AddDoubleLine("Vendor price", money(d.buy), 1, 1, 1)
  GameTooltip:AddDoubleLine(("Sale price %s%s, after %g%% cut"):format(money(d.ah),
    d.sellAvg and " |cff9d9d9d(14-day avg)|r" or "", ns.Setting("ahCut") * 100), money(d.sell), 1, 1, 1)
  GameTooltip:AddDoubleLine("Profit each", money(d.profit), 1, 0.82, 0)
  GameTooltip:AddLine(("Limited stock: up to %d at a time; the vendor restocks slowly."):format(d.limited), 1, 1, 0.4)
  local trend = UI.TrendLine(d.itemID)
  if trend then GameTooltip:AddLine(trend, 0.9, 0.9, 0.9) end
  if d.listed then
    local line = "Listed on the AH now: " .. d.listed
    if d.supplyPct then line = line .. (" (%+.0f%% vs 14 days)"):format(d.supplyPct) end
    GameTooltip:AddLine(line, 0.8, 0.8, 0.8)
  end
  if d.age and d.age > 2 then GameTooltip:AddLine("AH price is " .. d.age .. " days old: rescan before buying.", 1, 0.5, 0.25) end
  if d.needsRep then GameTooltip:AddLine("Some vendors need reputation for this.", 1, 0.5, 0.25) end
  GameTooltip:AddLine(" ")
  for i, npc in ipairs(d.vendors or {}) do
    if i > 4 then GameTooltip:AddLine(("    ... and %d more"):format(#d.vendors - 4), 0.6, 0.6, 0.6) break end
    GameTooltip:AddLine((i == 1 and "Sold by: " or "    ") .. ns.Flips.VendorText(npc), 0.9, 0.9, 0.9)
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Click: map pin to the vendor.", 0.4, 0.8, 1)
  GameTooltip:AddLine("Shift-click: search the AH for it (AH open), or a shopping list for later.", 0.4, 0.8, 1)
end

function UI.FarmTooltip(d)
  local function dropLines(parts, label, per)
    GameTooltip:AddDoubleLine(label, "|cff9d9d9dchance  x  price each  =  per " .. per .. "|r", 1, 0.82, 0)
    for i, p in ipairs(parts or {}) do
      if i > 8 then GameTooltip:AddLine("    ...", 0.6, 0.6, 0.6) break end
      local note = p.src == "ah-avg" and " |cff9d9d9d(14-day avg)|r" or ""
      GameTooltip:AddDoubleLine("    " .. ns.Farm.ItemName(p.id),
        ("%.1f%%  x  %s%s  =  %s"):format(p.chance, money(p.each), note, money(p.ev)), 0.9, 0.9, 0.9, 1, 1, 1)
    end
  end
  local function depthLine(dp, per)
    if not dp then return end
    GameTooltip:AddLine((" Market may not absorb this: ~%d %s per hour, only %d listed on the AH."):format(
      math.floor(dp.perHour + 0.5), ns.Farm.ItemName(dp.id), dp.listed), 1, 0.5, 0.25, true)
  end
  local function rareLines(rare)
    if not rare or #rare == 0 then return end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Also drops (rare, not counted):", 0.6, 0.6, 0.6)
    for i, r in ipairs(rare) do
      if i > 5 then break end
      GameTooltip:AddLine(("    %.2f%%  %s"):format(r[2], ns.Farm.ItemName(r[1])), 0.6, 0.6, 0.6)
    end
  end

  if state.tab == "mobs" then
    GameTooltip:AddLine(("Level %s, %s"):format(d.levelText or "?", d.zone or "?") ..
      (d.x and (" (%.0f, %.0f)"):format(d.x, d.y) or ""), 1, 1, 1)
    GameTooltip:AddLine(" ")
    dropLines(d.parts, "Drops", "kill")
    GameTooltip:AddDoubleLine("Items per kill", money(d.itemsPerKill), 1, 1, 1)
    if d.coin then
      GameTooltip:AddDoubleLine("Coin per kill (" .. (d.coinFrom or "?") .. ")", money(d.coin), 1, 1, 1)
    else
      GameTooltip:AddLine("Coin: not known yet. Loot 3 of these, or ~10 mobs near this level.", 0.6, 0.6, 0.6)
    end
    if d.looted and d.looted > 0 then
      GameTooltip:AddLine(("You've looted %d of these."):format(d.looted), 0.4, 1, 0.4)
    end
    GameTooltip:AddDoubleLine("Per kill", money(d.perKill), 1, 0.82, 0)
    if d.oneSpawn then
      GameTooltip:AddLine(ns.Farm.RankText(d.rank) .. ": one spawn with a long respawn, so no gold per hour.", 0.6, 0.6, 0.6, true)
    else
      local how = d.kphMeasured and " (yours)" or d.slow
        and (" (elite: %d%% of theory)"):format(math.floor(ns.Setting("eliteSpeed") * 100 + 0.5)) or " (theory)"
      GameTooltip:AddDoubleLine(("x %d kills/hr%s"):format(math.floor(d.kph + 0.5), how), money(d.perHour), 1, 0.82, 0)
      if d.slow then
        GameTooltip:AddLine("Elites take longer to kill. Change the share with Elite kill speed in Options, or /goldforge rate elite 50.", 0.6, 0.6, 0.6, true)
      end
    end
    depthLine(d.depth)
    if d.source and d.source:find("^you") then
      GameTooltip:AddLine("Per kill is from your own " .. d.source:sub(6) .. " looted kills.", 0.4, 1, 0.4)
    end
    rareLines(d.rare)
    GameTooltip:AddLine(" ")
    if d.matchedDrop then GameTooltip:AddLine("Search matched drop: " .. d.matchedDrop, 0.4, 0.8, 1) end
    if d.hostile then
      GameTooltip:AddLine("Confirmed hostile to you (seen in game).", 0.4, 1, 0.4)
    else
      GameTooltip:AddLine("Hostility not checked yet: mouse over one in game and friendly mobs drop off.", 0.6, 0.6, 0.6)
    end
    if not d.verified then
      GameTooltip:AddLine("Classic data only: never seen in Forever. It may have changed or moved.", 1, 0.5, 0.25)
    end
    GameTooltip:AddLine("Each drop counted as 1 item. Click: map pin.  Right-click: hide this mob.", 0.4, 0.8, 1)
  elseif state.tab == "fish" then
    GameTooltip:AddLine(("Fish from skill %s, no misses at %s (you: %d)"):format(
      tostring(math.max(0, d.zoneSkill or 0)), tostring(d.noEscape or "?"), d.skill or 0), 1, 1, 1)
    GameTooltip:AddLine(" ")
    dropLines(d.parts, "Catches", "catch")
    GameTooltip:AddDoubleLine("Per catch", money(d.perCatch), 1, 1, 1)
    GameTooltip:AddDoubleLine(("Catch rate ~%d%% (approx.)"):format(math.floor(d.catch * 100 + 0.5)), money(d.perCast), 1, 1, 1)
    GameTooltip:AddDoubleLine(("x %d casts/hr (theory)"):format(ns.Setting("castsPerHour")), money(d.perHour), 1, 0.82, 0)
    depthLine(d.depth)
    rareLines(d.rare)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(d.dataSrc == "seen" and ("Based on " .. d.catches .. " catches by ForeverDB players in Forever.")
      or "Based on Classic's fishing table (not yet seen in Forever).", 0.6, 0.6, 0.6)
  elseif state.tab == "herbs" then
    GameTooltip:AddLine(("%s (%s): %d of %d %s types at your %s skill (%d)"):format(
      d.zone, d.side or "?", d.eligible, d.total, d.what or "node", d.prof or "", d.skill or 0), 1, 1, 1)
    GameTooltip:AddLine(" ")
    table.sort(d.parts, function(a, b) return a.spawns > b.spawns end)
    for _, p in ipairs(d.parts) do
      GameTooltip:AddDoubleLine(("%s  (%d spawns, skill %d)"):format(p.name, p.spawns, p.skill or 0), money(p.each), 0.9, 0.9, 0.9)
    end
    GameTooltip:AddDoubleLine(("Per node (x %g %s)"):format(ns.Setting("herbsPerNode"), d.what or "item"), money(d.perNode), 1, 1, 1)
    GameTooltip:AddDoubleLine(("x %d nodes/hr (theory)"):format(ns.Setting("nodesPerHour")), money(d.perHour), 1, 0.82, 0)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("The node mix is weighted by how often each node spawns here.", 0.6, 0.6, 0.6)
    if d.kind == "Mining" then
      GameTooltip:AddLine("Stone and gems from veins aren't counted, so mining reads a little low.", 0.6, 0.6, 0.6)
    end
    GameTooltip:AddLine("Nodes per hour is a guess; compare zones, don't bank on the number.", 0.6, 0.6, 0.6)
  end
end

local function setMapPin(d)
  if not (d.mapId and d.x and d.y) then
    ns.Print(("No spawn location is known for %s yet, so there's nothing to pin."):format(d.name or "that"))
    return
  end
  if not (C_Map and C_Map.SetUserWaypoint and UiMapPoint) then return end
  local ok = pcall(function()
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(d.mapId, d.x / 100, d.y / 100))
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
  end)
  if ok then ns.Print(("Map pin set: %s, %s (%.0f, %.0f)"):format(d.name, d.zone or "?", d.x, d.y)) end
end

-- Learn tab click: pin the best place to learn the recipe.
-- The closest trainer/vendor (ns.Nearest); Darkmoon Faire NPCs only when that setting is on. Cheapest via AH -> shopping list for the recipe item.
-- Drop-only -> pin a farmable mob that drops it. Quest-only -> name the quest.
local function pinLearnPlace(d)
  if d.source == "AH" and d.recipeItem then
    local name = C_Item.GetItemNameByID(d.recipeItem)
    if not name then
      if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(d.recipeItem) end
      ns.Print("Loading the recipe item's name; click again in a moment.")
      return
    end
    ns.Prices.MakeShoppingList("GoldForge - " .. name, { { id = d.recipeItem, n = 1, src = "ah" } })
    return
  end

  local ids = {}
  local function add(list, vendors)
    for _, v in ipairs(list or {}) do ids[#ids + 1] = vendors and v[1] or v end
  end
  if d.source and d.source:find("^vendor") then add(d.vendors, true) add(d.trainers)
  else add(d.trainers) add(d.vendors, true) end

  local cands = {}
  for _, id in ipairs(ids) do
    local n = ns.OverlayNPC and ns.OverlayNPC[id]
    if n and n[3] and n[4] and n[6] and not ns.NpcHidden(id) then
      cands[#cands + 1] = { mapId = n[6], x = n[3], y = n[4], name = n[1], zone = n[2] }
    end
  end
  local pick = ns.Nearest(cands)
  if pick then
    setMapPin(pick)
    return
  end

  for _, id in ipairs(d.drops or {}) do
    local m = ns.FarmMobs and ns.FarmMobs[id]
    if m and m[4] and m[6] and m[7] then
      setMapPin({ mapId = m[4], x = m[6], y = m[7], name = m[1] .. " (drops the recipe)", zone = m[5] })
      return
    end
  end
  if d.quests then
    ns.Print("Learned from a quest: " .. table.concat(d.quests, ", "))
    return
  end
  ns.Print("No location known for learning " .. (d.name or "this") .. ".")
end

local selectTab -- defined below
local layoutChecks -- defined below

local function onRowClick(row, button)
  local d = row.data
  if d and state.tab == "best" then
    if d.isHeader or d.setup or not d.tab then return end
    if d.gatherProf then state.gatherProf = d.gatherProf end
    selectTab(d.tab)
    if d.tab == "mobs" and d.search and GoldForgeMobSearch then GoldForgeMobSearch:SetText(d.search) end
    return
  end
  if d and state.tab == "flips" then
    if IsShiftKeyDown() then
      ns.Prices.SearchNow("GoldForge - flip " .. (d.name or "?"), { d.itemID })
    else
      setMapPin(d)
    end
    return
  end
  if d and state.tab == "mobs" then
    if button == "RightButton" then
      ns.Farm.Hide(d.npcId)
      ns.Print(("Hid %s from the Mobs list. /goldforge unhide brings hidden mobs back."):format(d.name or "?"))
      GameTooltip:Hide()
      UI.Refresh()
    else
      setMapPin(d)
    end
    return
  end
  if not d or state.tab == "raw" or FARM_TABS[state.tab] or not d.parts then return end
  if state.tab == "learn" and not IsShiftKeyDown() then
    pinLearnPlace(d)
    return
  end
  ns.Prices.MakeShoppingList("GoldForge - " .. (d.name or "?"), d.parts)
end

------------------------------------------------------------------------
-- construction
------------------------------------------------------------------------

local function makeCheck(parent, label, settingKey, x)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(24, 24)
  cb:SetPoint("TOPLEFT", parent, "TOPLEFT", L.xTop + x, L.yChecks)
  local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  fs:SetText(label)
  cb.label = fs
  cb:SetChecked(ns.Setting(settingKey) and true or false)
  cb.settingKey = settingKey
  UI.checks = UI.checks or {}
  UI.checks[#UI.checks + 1] = cb
  cb:SetScript("OnClick", function(self)
    ns.SetSetting(settingKey, self:GetChecked() and true or false)
    UI.Refresh()
  end)
  return cb
end

-- Place the checkboxes this tab shows left to right, each after the previous
-- one's label, then the Reset session button. Widths come from the label text,
-- so a longer label never overlaps its neighbour.
function layoutChecks()
  if not frame then return end
  local order = { frame.freeCheck, frame.unpricedCheck, frame.verifiedCheck, frame.learnableCheck,
    frame.darkmoonCheck, frame.sessionCheck }
  local x = 0
  for _, cb in ipairs(order) do
    if cb and cb:IsShown() then
      cb:ClearAllPoints()
      cb:SetPoint("TOPLEFT", frame, "TOPLEFT", L.xTop + x, L.yChecks)
      local w = cb.label and cb.label.GetStringWidth and cb.label:GetStringWidth() or 150
      x = x + 26 + math.ceil(w) + 18
    end
  end
  if frame.sessionReset and frame.sessionReset:IsShown() then
    frame.sessionReset:ClearAllPoints()
    frame.sessionReset:SetPoint("TOPLEFT", frame, "TOPLEFT", L.xTop + x, L.yChecks - 2)
  end
end

function selectTab(tab)
  if helpPanel then helpPanel:Hide() end
  state.tab = tab
  state.sortKey = DEFAULT_SORT[tab]
  state.sortDesc = tab ~= "best"
  state.offset = 0
  if L and L.nativeTabs and PanelTemplates_SetTab then
    PanelTemplates_SetTab(frame, L.tabIndex[tab])
  else
    for key, b in pairs(tabButtons) do
      if key == tab then b:LockHighlight() else b:UnlockHighlight() end
    end
  end
  if frame.learnableCheck then
    if tab == "learn" then frame.learnableCheck:Show() else frame.learnableCheck:Hide() end
  end
  if frame.freeCheck then
    if FARM_TABS[tab] then frame.freeCheck:Hide() else frame.freeCheck:Show() end
  end
  if frame.darkmoonCheck then
    if tab == "flips" then frame.darkmoonCheck:Show() else frame.darkmoonCheck:Hide() end
  end
  if frame.flipsHereBtn then
    if tab == "flips" then frame.flipsHereBtn:Show() else frame.flipsHereBtn:Hide() end
  end
  if frame.verifiedCheck then
    if tab == "mobs" then frame.verifiedCheck:Show() else frame.verifiedCheck:Hide() end
  end
  if frame.sessionCheck then
    if FARM_TABS[tab] then frame.sessionCheck:Show() else frame.sessionCheck:Hide() end
  end
  if frame.sessionReset then
    if FARM_TABS[tab] then frame.sessionReset:Show() frame.syncSessionReset() else frame.sessionReset:Hide() end
  end
  if frame.mobSearch then
    if tab == "mobs" then frame.mobSearch:Show() else frame.mobSearch:Hide() end
  end
  layoutChecks()
  UI.Refresh()
end

local TABS = { { "best", "Best now" }, { "craft", "Crafting" }, { "learn", "Learn" }, { "raw", "Sell raw?" },
               { "mobs", "Mobs" }, { "fish", "Fishing" }, { "herbs", "Gathering" }, { "flips", "Flips" } }

local function tryCreate(kind, name, parent, template)
  local ok, f = pcall(CreateFrame, kind, name, parent, template)
  if ok and f then return f end
  return nil
end

-- Native look: Blizzard's ButtonFrameTemplate (portrait, title bar, inset) with
-- character-sheet style tabs along the bottom. Every piece falls back to the
-- plain look if Forever lacks the template; /goldforge style plain forces plain.
local function createWindow()
  local native = ns.Setting("frameStyle") ~= "plain"
  if native then
    frame = tryCreate("Frame", "GoldForgeFrame", UIParent, "ButtonFrameTemplate")
  end

  if frame then
    L = { native = true, x0 = 20, xTop = 64, yGuide = -30, yChecks = -50, yRow2 = -78, yList = -108, ySlider = -128, bottom = 46 }
    if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, frame) end
    local title = "GoldForge v" .. ns.version
    if frame.SetTitle then pcall(frame.SetTitle, frame, title)
    elseif type(frame.TitleText) == "table" then frame.TitleText:SetText(title)
    elseif type(frame.TitleContainer) == "table" and type(frame.TitleContainer.TitleText) == "table" then
      frame.TitleContainer.TitleText:SetText(title)
    end
    local coin = "Interface\\Icons\\INV_Misc_Coin_01"
    if frame.SetPortraitToAsset then
      pcall(frame.SetPortraitToAsset, frame, coin)
    else
      local pc = type(frame.PortraitContainer) == "table" and frame.PortraitContainer.portrait
      local p = (type(pc) == "table" and pc) or (type(frame.portrait) == "table" and frame.portrait) or nil
      if p then
        if SetPortraitToTexture then pcall(SetPortraitToTexture, p, coin) else p:SetTexture(coin) end
      end
    end
    if type(frame.Inset) == "table" then
      frame.Inset:ClearAllPoints()
      frame.Inset:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, L.yList + 4)
      frame.Inset:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 40)
    end
  else
    frame = CreateFrame("Frame", "GoldForgeFrame", UIParent, "BackdropTemplate")
    L = { native = false, x0 = 20, xTop = 20, yGuide = -64, yChecks = -84, yRow2 = -110, yList = -140, ySlider = -160, bottom = 54 }
    frame:SetBackdrop({
      bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
      edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
      tile = true, tileSize = 32, edgeSize = 32,
      insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    -- solid backing so the world doesn't show through the dialog texture
    frame.solid = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
    frame.solid:SetPoint("TOPLEFT", 10, -10)
    frame.solid:SetPoint("BOTTOMRIGHT", -10, 10)
    UI.ApplyOpacity()
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 20, -16)
    title:SetText("GoldForge |cff808080v" .. ns.version .. "|r")
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)
  end

  frame:SetSize(WIDTH, HEIGHT - (L.native and 34 or 0))
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  tinsert(UISpecialFrames, "GoldForgeFrame")
end

local function createTabs()
  L.tabIndex = {}
  if L.native then
    frame.Tabs = {}
    local template, gap = "PanelTabButtonTemplate", 3
    for i, t in ipairs(TABS) do
      local b = tryCreate("Button", "GoldForgeFrameTab" .. i, frame, template)
      if not b and i == 1 then
        template, gap = "CharacterFrameTabButtonTemplate", -15
        b = tryCreate("Button", "GoldForgeFrameTab" .. i, frame, template)
      end
      if not b then frame.Tabs = nil break end
      b:SetID(i)
      b:SetText(t[2])
      if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, b, 0) end
      if i == 1 then
        b:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 12, 2)
      else
        b:SetPoint("LEFT", frame.Tabs[i - 1], "RIGHT", gap, 0)
      end
      b:SetScript("OnClick", function() selectTab(t[1]) end)
      frame.Tabs[i] = b
      tabButtons[t[1]] = b
      L.tabIndex[t[1]] = i
    end
    if frame.Tabs and PanelTemplates_SetNumTabs and PanelTemplates_SetTab then
      PanelTemplates_SetNumTabs(frame, #TABS)
      L.nativeTabs = true
      return
    end
    -- tab template missing or incomplete: hide any half-made tabs, use plain buttons
    for _, b in pairs(tabButtons) do b:Hide() end
    tabButtons, frame.Tabs = {}, nil
  end
  -- plain buttons: along the top (plain look) or the bottom (native window, no tab template)
  local x = 20
  for i, t in ipairs(TABS) do
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetSize(86, 22)
    if L.native then
      b:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", x - 8, 0)
    else
      b:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -38)
    end
    b:SetText(t[2])
    b:SetScript("OnClick", function() selectTab(t[1]) end)
    tabButtons[t[1]] = b
    L.tabIndex[t[1]] = i
    x = x + 89
  end
end

------------------------------------------------------------------------
-- Help page: the Guide button (right end of the tip line) swaps the list for this.
-- Opens by itself the first time GoldForge is opened on this account.
------------------------------------------------------------------------

local H, T, D = "|cffffd100", "|r", "|cffa0a0a0" -- header gold, reset, dim

local function helpText()
  local cut = ("%g%%"):format(ns.Setting("ahCut") * 100)
  local out = {}
  local function head(t) out[#out + 1] = "\n" .. H .. t .. T end
  local function para(t) out[#out + 1] = fillGuide(t) end
  local function item(t) out[#out + 1] = "  •  " .. fillGuide(t) end

  out[#out + 1] = H .. "GoldForge v" .. ns.version .. T .. "   " .. D .. "by " .. ns.author .. T
  para("GoldForge ranks the ways YOUR character can make gold right now, from your level, professions, "
    .. "recipes and bags, priced with your Auctionator scans. Every number is an estimate: use it to choose "
    .. "between options, then check the AH before you spend.")

  head("Getting started")
  item("Install Auctionator and do a full auction house scan. Re-scan every few days.")
  item("Open each of your profession windows once so GoldForge can read your recipes.")
  item("Open Best now. Its checklist tells you anything still missing.")
  item("Hover any row for the full math. Click a row to pin it on the map or make a shopping list.")

  head("Best now")
  para("The top 5 in each of three sections. Compare inside a section, not across, because the units differ:")
  item("Farming: gold per hour from mobs, fishing and gathering.")
  item("Crafting: gold per day the AH actually buys from you, once you've sold some; until then profit per craft.")
  item("Flips: gold per trip (profit each x the vendor's limited stock).")
  para("Click a row to open the tab it came from.")

  head("Crafting")
  para("Recipes you know, ranked by profit per craft: sale price x items made x (1 - {cut} AH cut) - materials.")
  item("Materials cost what you'd pay today: the vendor or the AH, whichever is cheaper.")
  item("'Listed vs 14d' compares how many are on the AH now with the last two weeks. More listed = more competition.")
  item("'You sell' is your own sell rate, from your auction mail, once 3 or more have sold or expired.")
  item("Click for an Auctionator shopping list of the materials.")

  head("Learn")
  para("Recipes you don't know yet, priced the same way, plus the cheapest way to learn each: trainer, "
    .. "recipe vendor, or the recipe item on the AH. 'Pays back in' is how many crafts earn the cost back.")
  item("Click to pin the nearest trainer or vendor, or a mob that drops the recipe. Shift-click for a materials list.")
  item("Green rows, marked 'Here', can be learned in the zone you're in.")
  item("'Only what I can learn now' hides recipes above your skill and drop-only recipes.")

  head("Sell raw?")
  para("For each material in your bags: what it's worth sold as-is versus used in your best recipe. "
    .. "'Do' says craft when crafting earns more than 5% extra.")

  head("Mobs")
  para("Mobs near your level (your level -" .. ns.Setting("mobLevelBelow") .. " to +" .. ns.Setting("mobLevelAbove")
    .. ") ranked by gold per hour: (drops + coin per kill) x kills per hour.")
  item("Drops under 2% chance are rare: shown in the tooltip, never counted in the average.")
  item("Kills per hour is {kph} until you've farmed a mob for 10 minutes; then it's your own pace.")
  item("Coin marked 'est' is your average near that level until you've looted the mob 3 times.")
  item("Type in the search box to find a mob, zone or drop ('elder gray' finds Elder Gray Bear). 'Here' fills in your zone.")
  item("Click to pin the mob on the map. Right-click to hide one (/goldforge unhide brings them back).")
  item("Friendly mobs are removed once you've moused over them in game.")
  item("Mob names are coloured by rank, with a label after the level: |cffff9933Elite|r, |cffa8c8ffRare|r, |cffc080ffRare Elite|r and |cffff4040Boss|r. Rares, rare elites and bosses come from ForeverDB; elites are learned when you target or mouse over one, so an elite you haven't met yet shows as a normal mob.")
  item("Elites are marked 'slow' and their gold per hour uses {elite}% of your kill rate (Elite kill speed in Options, or /goldforge rate elite 50). Rares, rare elites and bosses spawn once with a long respawn, so they show 'one spawn' instead of gold per hour and sort to the bottom.")
  item("Mouse over a hostile mob anywhere in the world: its tooltip shows what it's worth per kill and its best drop with vendor and AH prices; hold Shift for every drop. The 'Mob tooltips' button on this tab turns that on or off.")
  item("Target a hostile mob and the target panel shows the same information in a small box that stays up through the fight, and after the kill until you change target. Click it for all drops, drag to move it, right-click to put it back. The 'Target panel' button turns it on or off.")
  item("Some mobs have drops seen in Forever but no drop rates yet: the tooltip says 'drop rates not known yet' and lists them with a ?. Loot one 5 times and GoldForge uses your own loot instead.")
  item("Items are valued at the better of what a merchant pays and what the AH pays after the cut.")

  head("Fishing and Gathering")
  para("Zones ranked by gold per hour from what you catch or gather there, at your skill. "
    .. "Fishing assumes {casts} casts an hour; gathering assumes {nodes} nodes an hour and {yield} items per node. "
    .. "These are rough: use them to compare zones, not to plan your income.")

  head("Flips")
  para("Items an NPC vendor sells in limited stock for less than the AH pays. Profit each = AH price after the "
    .. "{cut} cut - vendor price. Click to pin the nearest vendor; shift-click to search the AH. "
    .. "Green rows are flips whose vendor is in the zone you're in; 'Nearby' shows how far each vendor is, and "
    .. "'This zone only' hides the rest. "
    .. "Darkmoon Faire vendors only show if you tick 'Include Darkmoon Faire vendors'.")

  head("Reading the numbers")
  item("Sale prices are conservative: the lower of today's AH price and its 14-day average, so one inflated listing can't fake a profit.")
  item("An orange ! means you'd produce more of an item per hour than the AH usually has listed. Selling it all would push the price down.")
  item("Price age is in the tooltip. Old prices = rescan before you act.")
  item("The session box (tick 'Show farming session box' on a farming tab) shows what you've really looted per hour.")

  head("Settings")
  para("Esc > Options > AddOns > GoldForge, or /goldforge options. /goldforge help lists the slash commands.")

  head("Found a problem?")
  para("Turn on Lua errors with  /console scriptErrors 1. Send a screenshot, your level and professions, "
    .. "and the output of /goldforge status.")

  head("About")
  para("GoldForge v" .. ns.version .. " by " .. ns.author .. ". Licensed under the GNU GPL v3.0.")
  para("Recipe, trainer, vendor, mob, fishing and gathering data from ForeverDB.net (https://foreverdb.net), "
    .. "licensed GPL v3.0. Prices from Auctionator.")
  return table.concat(out, "\n")
end

local function createHelp()
  helpPanel = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  helpPanel:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, L.yGuide + 4)
  helpPanel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, L.native and 6 or 12)
  helpPanel:SetFrameLevel(frame:GetFrameLevel() + 40)
  local bg = helpPanel:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.05, 0.05, 0.06, 0.97)
  helpPanel:EnableMouse(true) -- don't let clicks fall through to the rows

  local back = CreateFrame("Button", nil, helpPanel, "UIPanelButtonTemplate")
  back:SetSize(110, 22)
  back:SetPoint("TOPRIGHT", helpPanel, "TOPRIGHT", -92, -6)
  back:SetText("Back to list")
  back:SetScript("OnClick", function() UI.ShowHelp(false) end)

  local scroll = CreateFrame("ScrollFrame", "GoldForgeHelpScroll", helpPanel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", helpPanel, "TOPLEFT", 14, -32)
  scroll:SetPoint("BOTTOMRIGHT", helpPanel, "BOTTOMRIGHT", -30, 10)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(WIDTH - 80, 100)
  scroll:SetScrollChild(child)
  local fs = child:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fs:SetPoint("TOPLEFT", 0, 0)
  fs:SetWidth(WIDTH - 90)
  fs:SetJustifyH("LEFT")
  fs:SetJustifyV("TOP")
  if fs.SetSpacing then fs:SetSpacing(3) end
  helpPanel.text, helpPanel.child, helpPanel.scroll = fs, child, scroll
  helpPanel:Hide()
end

function UI.ShowHelp(show)
  if not frame then return end
  if show == nil then show = not (helpPanel and helpPanel:IsShown()) end
  if not helpPanel then createHelp() end
  if show then
    helpPanel.text:SetText(helpText())
    helpPanel.child:SetHeight((helpPanel.text:GetStringHeight() or 400) + 20)
    if helpPanel.scroll.SetVerticalScroll then helpPanel.scroll:SetVerticalScroll(0) end
    helpPanel:Show()
  else
    helpPanel:Hide()
  end
end

function UI.HelpShown() return helpPanel ~= nil and helpPanel:IsShown() end
UI.HelpText = function() return helpText() end

local function createHelpButton()
  -- A labelled button at the right end of the tip line, inside the window's own
  -- area (the native window's title bar draws over anything placed in it).
  helpButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  helpButton:SetSize(70, 20)
  helpButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", L.native and -14 or -22, L.yGuide + 1)
  helpButton:SetFrameLevel(frame:GetFrameLevel() + 45) -- stays clickable over the guide page
  helpButton:SetText("Guide")
  helpButton:SetScript("OnClick", function() UI.ShowHelp() end)
  helpButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:SetText("Guide")
    GameTooltip:AddLine("How GoldForge works, tab by tab, and about this addon. Click again to go back.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  helpButton:SetScript("OnLeave", GameTooltip_Hide)
  -- keep the tip text clear of the button
  if guideFrame then
    guideFrame:ClearAllPoints()
    guideFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", L.xTop - 4, L.yGuide)
    guideFrame:SetPoint("RIGHT", helpButton, "LEFT", -8, 0)
    guideFrame:SetHeight(18)
  end
end

local function create()
  createWindow()
  createTabs()
  createGuide()
  createHelpButton()

  frame.freeCheck = makeCheck(frame, "My gathered materials cost nothing", "herbsFree", 0)
  frame.unpricedCheck = makeCheck(frame, "Show rows without prices", "showUnpriced", 250)
  frame.learnableCheck = makeCheck(frame, "Only what I can learn now", "learnableOnly", 450)
  frame.verifiedCheck = makeCheck(frame, "Hide mobs not seen in Forever", "hideUnverified", 0)
  frame.darkmoonCheck = makeCheck(frame, "Include Darkmoon Faire vendors", "darkmoon", 450)

  -- Flips: only vendors in your current zone (setting flipsHereOnly)
  local hereBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  hereBtn:SetSize(150, 20)
  hereBtn:SetPoint("TOPLEFT", frame, "TOPLEFT", L.xTop, L.yRow2)
  hereBtn.Sync = function()
    hereBtn:SetText(ns.Setting("flipsHereOnly") and "This zone only: On" or "This zone only: Off")
  end
  hereBtn:SetScript("OnClick", function(self)
    ns.SetSetting("flipsHereOnly", not ns.Setting("flipsHereOnly"))
    self.Sync()
    UI.Refresh()
  end)
  hereBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("This zone only")
    GameTooltip:AddLine("Show only flips whose vendor is in the zone you're in. Rows you can do here are highlighted green either way.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  hereBtn:SetScript("OnLeave", GameTooltip_Hide)
  hereBtn.Sync()
  hereBtn:Hide()
  frame.flipsHereBtn = hereBtn
  frame.sessionCheck = makeCheck(frame, "Show farming session box", "sessionShow", 400)

  -- Reset session: only usable while the session box is switched on
  local reset = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  reset:SetSize(104, 20)
  reset:SetPoint("TOPLEFT", frame, "TOPLEFT", L.xTop + 590, L.yChecks - 2)
  reset:SetText("Reset session")
  reset:SetMotionScriptsWhileDisabled(true)
  reset:SetScript("OnClick", function()
    ns.Session.Reset()
    ns.Print("Farming session reset. The next loot starts a new one.")
  end)
  reset:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Reset farming session")
    if self:IsEnabled() then
      GameTooltip:AddLine("Ends the current session and zeroes the session box.", 1, 1, 1, true)
      GameTooltip:AddLine("It's kept in your recent sessions.", 0.7, 0.7, 0.7, true)
    else
      GameTooltip:AddLine("Tick \"Show farming session box\" first.", 1, 0.5, 0.25, true)
    end
    GameTooltip:Show()
  end)
  reset:SetScript("OnLeave", GameTooltip_Hide)
  frame.sessionReset = reset

  local function syncReset()
    if ns.Setting("sessionShow") then reset:Enable() else reset:Disable() end
  end
  frame.syncSessionReset = syncReset
  frame.sessionCheck:HookScript("OnClick", function() ns.Session.Update() syncReset() end)

  -- Mobs search: [ search box ] [Here] [x]  [ ] All levels
  local search = CreateFrame("Frame", nil, frame)
  search:SetPoint("TOPLEFT", frame, "TOPLEFT", L.xTop - 6, L.yRow2 + 2)
  search:SetSize(700, 24)
  frame.mobSearch = search

  local box = CreateFrame("EditBox", "GoldForgeMobSearch", search, "InputBoxTemplate")
  box:SetSize(230, 20)
  box:SetPoint("LEFT", 6, 0)
  box:SetAutoFocus(false)
  box:SetMaxLetters(60)
  local hint = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("LEFT", 2, 0)
  hint:SetText("Search mobs, zones or drops")
  box:SetScript("OnTextChanged", function(self)
    local text = self:GetText() or ""
    if text == "" then hint:Show() else hint:Hide() end
    ns.Debounce("mobsearch", 0.25, function()
      ns.Engine.mobSearch = text
      state.offset = 0
      UI.Refresh()
    end)
  end)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

  local here = CreateFrame("Button", nil, search, "UIPanelButtonTemplate")
  here:SetSize(56, 20)
  here:SetPoint("LEFT", box, "RIGHT", 6, 0)
  here:SetText("Here")
  here:SetScript("OnClick", function() box:SetText(GetZoneText() or "") box:ClearFocus() end)
  here:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Search your current zone")
    GameTooltip:Show()
  end)
  here:SetScript("OnLeave", GameTooltip_Hide)

  local clear = CreateFrame("Button", nil, search, "UIPanelButtonTemplate")
  clear:SetSize(24, 20)
  clear:SetPoint("LEFT", here, "RIGHT", 2, 0)
  clear:SetText("x")
  clear:SetScript("OnClick", function() box:SetText("") box:ClearFocus() end)

  local all = CreateFrame("CheckButton", nil, search, "UICheckButtonTemplate")
  all:SetSize(24, 24)
  all:SetPoint("LEFT", clear, "RIGHT", 16, 0)
  local allText = all:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  allText:SetPoint("LEFT", all, "RIGHT", 2, 0)
  allText:SetText("All levels")
  all:SetChecked(ns.Setting("mobAllLevels") and true or false)
  all:SetScript("OnClick", function(self)
    ns.SetSetting("mobAllLevels", self:GetChecked() and true or false)
    UI.Refresh()
  end)

  -- on/off button for the mob tooltip lines (setting mobTooltip)
  local tipToggle = CreateFrame("Button", nil, search, "UIPanelButtonTemplate")
  tipToggle:SetSize(124, 20)
  tipToggle:SetPoint("LEFT", allText, "RIGHT", 18, 0)
  tipToggle.Sync = function()
    tipToggle:SetText(ns.Setting("mobTooltip") and "Mob tooltips: On" or "Mob tooltips: Off")
  end
  tipToggle:SetScript("OnClick", function(self)
    ns.SetSetting("mobTooltip", not ns.Setting("mobTooltip"))
    self.Sync()
  end)
  tipToggle:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Mob tooltips")
    GameTooltip:AddLine("Mouse over a hostile mob to see what it's worth per kill and its best drop. Hold Shift for every drop.", 1, 1, 1, true)
    GameTooltip:AddLine("Click to turn on or off.", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  tipToggle:SetScript("OnLeave", GameTooltip_Hide)
  tipToggle.Sync()
  frame.tipToggle = tipToggle

  -- on/off button for the target panel (setting targetPanel)
  local panelToggle = CreateFrame("Button", nil, search, "UIPanelButtonTemplate")
  panelToggle:SetSize(124, 20)
  panelToggle:SetPoint("LEFT", tipToggle, "RIGHT", 6, 0)
  panelToggle.Sync = function()
    panelToggle:SetText(ns.Setting("targetPanel") and "Target panel: On" or "Target panel: Off")
  end
  panelToggle:SetScript("OnClick", function(self)
    ns.SetSetting("targetPanel", not ns.Setting("targetPanel"))
    self.Sync()
    ns.Farm.UpdateTargetPanel()
  end)
  panelToggle:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Target panel")
    GameTooltip:AddLine("A small box with your target's value per kill and drops. It stays up in combat and after the kill, until you change target.", 1, 1, 1, true)
    GameTooltip:AddLine("Click to turn on or off. /goldforge panel reset moves it back under your target frame.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  panelToggle:SetScript("OnLeave", GameTooltip_Hide)
  panelToggle.Sync()
  frame.panelToggle = panelToggle
  search:Hide()

  -- profession filter row (Craft / Learn / Sell raw)
  for i = 1, MAX_PROF_BUTTONS do
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetSize(70, 20)
    b:SetScript("OnClick", function(self)
      state[filterKey()] = self.prof
      state.offset = 0
      UI.Refresh()
    end)
    b:Hide()
    profButtons[i] = b
  end

  -- list area
  frame.listArea = CreateFrame("Frame", nil, frame)
  frame.listArea:SetPoint("TOPLEFT", L.x0, L.yList)
  frame.listArea:SetPoint("BOTTOMRIGHT", -36, L.bottom)

  -- column header band
  local band = frame.listArea:CreateTexture(nil, "BACKGROUND")
  band:SetPoint("TOPLEFT", 0, 0)
  band:SetPoint("TOPRIGHT", 0, 0)
  band:SetHeight(18)
  band:SetColorTexture(1, 0.82, 0, 0.07)
  local rule = frame.listArea:CreateTexture(nil, "ARTWORK")
  rule:SetPoint("TOPLEFT", 0, -18)
  rule:SetPoint("TOPRIGHT", 0, -18)
  rule:SetHeight(1)
  rule:SetColorTexture(1, 0.82, 0, 0.35)

  for i = 1, MAX_COLS do
    local h = CreateFrame("Button", nil, frame.listArea)
    h:SetHeight(18)
    h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    h.text:SetPoint("LEFT", 4, 0)
    h.text:SetPoint("RIGHT", -4, 0)
    h:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    h:SetScript("OnClick", function()
      local col = COLUMNS[state.tab][i]
      if not col then return end
      if state.sortKey == col.key then
        state.sortDesc = not state.sortDesc
      else
        state.sortKey, state.sortDesc = col.key, (col.key ~= "name" and col.key ~= "minSkill" and col.key ~= "nearSort")
      end
      sortData()
      layoutColumns()
      render()
    end)
    headers[i] = h
  end

  for i = 1, ROWS do
    local row = CreateFrame("Button", nil, frame.listArea)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", frame.listArea, "TOPLEFT", 0, -20 - (i - 1) * ROW_H)
    row:SetPoint("RIGHT", frame.listArea, "RIGHT", 0, 0)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    if i % 2 == 0 then
      local bg = row:CreateTexture(nil, "BACKGROUND")
      bg:SetAllPoints()
      bg:SetColorTexture(1, 1, 1, 0.035)
    end
    row.headerBG = row:CreateTexture(nil, "BACKGROUND")
    row.headerBG:SetAllPoints()
    row.headerBG:SetColorTexture(1, 0.82, 0, 0.10)
    row.headerBG:Hide()
    row.topBG = row:CreateTexture(nil, "BACKGROUND")
    row.topBG:SetAllPoints()
    row.topBG:SetColorTexture(1, 0.82, 0, 0.06)
    row.topBG:Hide()
    row.hereBG = row:CreateTexture(nil, "BACKGROUND") -- Flips / Learn: doable in your current zone
    row.hereBG:SetAllPoints()
    row.hereBG:SetColorTexture(0.25, 1, 0.25, 0.09)
    row.hereBG:Hide()
    row.headerText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.headerText:SetPoint("LEFT", row, "LEFT", 24, 0)
    row.headerText:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row.headerText:SetJustifyH("LEFT")
    row.headerText:SetWordWrap(false)
    row.headerText:Hide()
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.icon:Hide()
    row.cells = {}
    for c = 1, MAX_COLS do
      local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      fs:SetWordWrap(false)
      row.cells[c] = fs
    end
    row:SetScript("OnEnter", showTooltip)
    row:SetScript("OnLeave", GameTooltip_Hide)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", onRowClick)
    rows[i] = row
  end

  emptyText = frame.listArea:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  emptyText:SetPoint("CENTER", 0, 0)
  emptyText:SetJustifyH("CENTER")

  -- scrolling
  slider = CreateFrame("Slider", nil, frame)
  slider:SetOrientation("VERTICAL")
  slider:SetWidth(16)
  slider:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -16, L.ySlider)
  slider:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, L.bottom + 4)
  slider:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
  local track = slider:CreateTexture(nil, "BACKGROUND")
  track:SetAllPoints()
  track:SetColorTexture(0, 0, 0, 0.3)
  slider:SetValueStep(1)
  if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
  slider:SetMinMaxValues(0, 0)
  slider:SetScript("OnValueChanged", function(_, v)
    local off = math.floor(v + 0.5)
    if off ~= state.offset then
      state.offset = off
      render()
    end
  end)
  frame:EnableMouseWheel(true)
  frame:SetScript("OnMouseWheel", function(_, delta)
    slider:SetValue(math.max(0, state.offset - delta * 3))
  end)

  statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  statusText:SetPoint("BOTTOMLEFT", 20, L.native and 6 or 16)
  statusText:SetPoint("BOTTOMRIGHT", -20, L.native and 6 or 16)
  statusText:SetHeight(30)
  statusText:SetJustifyH("LEFT")
  statusText:SetJustifyV("TOP")
  statusText:SetWordWrap(true)
  if statusText.SetMaxLines then statusText:SetMaxLines(2) end

  frame:SetScript("OnShow", function() UI.Refresh() end)
  frame:Hide()
end

function UI.ApplyOpacity()
  if frame and type(frame.solid) == "table" then
    frame.solid:SetColorTexture(0.05, 0.05, 0.07, ns.Setting("opacity"))
  end
end

function UI.Toggle()
  if not frame then
    create()
    selectTab(state.tab)
  end
  if frame:IsShown() then frame:Hide() return end
  frame:Show()
  if not GoldForgeDB.helpSeen then -- first time on this account: show the guide
    GoldForgeDB.helpSeen = true
    UI.ShowHelp(true)
  end
end

-- keep things fresh while the window is open
ns.On("ITEM_DATA_LOAD_RESULT", function()
  if frame and frame:IsShown() then ns.Debounce("itemload", 0.5, UI.Refresh) end
end)
ns.On("BAG_UPDATE_DELAYED", function()
  if frame and frame:IsShown() and state.tab == "raw" then ns.Debounce("bags", 0.5, UI.Refresh) end
end)

------------------------------------------------------------------------
-- minimap button: drag around the edge, click to open
------------------------------------------------------------------------

local mmButton

local function placeMinimapButton()
  local angle = math.rad(ns.Setting("minimapAngle") or 200)
  local radius = (Minimap:GetWidth() / 2) + 10
  mmButton:ClearAllPoints()
  mmButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function createMinimapButton()
  if mmButton or not Minimap then return end
  mmButton = CreateFrame("Button", "GoldForgeMinimapButton", Minimap)
  mmButton:SetSize(31, 31)
  mmButton:SetFrameStrata("MEDIUM")
  mmButton:SetFrameLevel(8)
  mmButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  mmButton:RegisterForDrag("LeftButton")
  mmButton:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local bg = mmButton:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetSize(20, 20)
  bg:SetPoint("TOPLEFT", 7, -5)

  local icon = mmButton:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  icon:SetSize(17, 17)
  icon:SetPoint("TOPLEFT", 7, -6)

  local border = mmButton:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")

  mmButton:SetScript("OnClick", function() UI.Toggle() end)
  mmButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("GoldForge")
    GameTooltip:AddLine("Click: open or close", 1, 1, 1)
    GameTooltip:AddLine("Drag: move this button", 1, 1, 1)
    GameTooltip:AddLine("/goldforge minimap hides it", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  mmButton:SetScript("OnLeave", GameTooltip_Hide)

  mmButton:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local scale = Minimap:GetEffectiveScale()
      local cx, cy = GetCursorPosition()
      cx, cy = cx / scale, cy / scale
      ns.SetSetting("minimapAngle", math.deg(math.atan2(cy - my, cx - mx)))
      placeMinimapButton()
    end)
  end)
  mmButton:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
end

function UI.UpdateMinimapButton()
  createMinimapButton()
  if not mmButton then return end
  if ns.Setting("minimapHide") then
    mmButton:Hide()
  else
    placeMinimapButton()
    mmButton:Show()
  end
end

ns.On("PLAYER_LOGIN", function() UI.UpdateMinimapButton() end)

-- Flips and Learn mark what's in your current zone: refresh when you change zones.
local function zoneChanged()
  if frame and frame:IsShown() and (state.tab == "flips" or state.tab == "learn") then
    ns.Debounce("zoneRefresh", 0.5, function() UI.Refresh() end)
  end
end
ns.On("ZONE_CHANGED_NEW_AREA", zoneChanged)
