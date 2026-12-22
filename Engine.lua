-- GoldForge: Engine
-- Turns scanned recipes + prices into ranked rows for each tab.
--
-- Craft  : learned recipes.   profit = sell x avg qty x (1 - AH cut) - materials
-- Learn  : unlearned recipes. same profit, plus how/where to learn and payback
-- Raw    : reagents in your bags. raw AH value vs best value when crafted
-- Every row carries .prof (profession name) for the profession filter.

local ADDON, ns = ...
local E = {}
ns.Engine = E

local HERBALISM = 182
local MINING = 186
local FISHING = 356
local HERB_CLASS, HERB_SUBCLASS = 7, 9 -- Tradeskill / Herb

local function isHerb(itemID)
  if not (C_Item and C_Item.GetItemInfoInstant) then return false end
  local _, _, _, _, _, classID, subID = C_Item.GetItemInfoInstant(itemID)
  return classID == HERB_CLASS and subID == HERB_SUBCLASS
end

local function context()
  local char = ns.Char()
  local ctx = {
    char = char,
    cut = ns.Setting("ahCut"),
    herbsFree = ns.Setting("herbsFree"),
    showUnpriced = ns.Setting("showUnpriced"),
    learnableOnly = ns.Setting("learnableOnly"),
    hasHerbalism = char and char.profs and char.profs[HERBALISM] ~= nil,
    hasFishing = char and char.profs and char.profs[FISHING] ~= nil,
    hasMining = char and char.profs and char.profs[MINING] ~= nil,
  }
  return ctx
end

-- what a gathering profession yields, from ForeverDB's /gathering lists
local function gathered(slug, itemID)
  local g = ns.OverlayGathered and ns.OverlayGathered[slug]
  return g and g[itemID] or false
end

-- "free" only covers what YOU can gather: herbs with Herbalism, ore/stone with Mining, fish with Fishing
local function reagentCost(itemID, ctx)
  if ctx.herbsFree then
    if ctx.hasHerbalism and (gathered("herbalism", itemID) or isHerb(itemID)) then return 0, "own" end
    if ctx.hasFishing and gathered("fishing", itemID) then return 0, "own" end
    if ctx.hasMining and gathered("mining", itemID) then return 0, "own" end
  end
  return ns.Prices.ReagentCost(itemID)
end

-- Price one recipe. Always returns a row; row.profit is nil when it can't be priced.
function E.Evaluate(id, rec, ctx)
  local P = ns.Prices
  local qmin = rec.qmin or 1
  local qty = (qmin + (rec.qmax or qmin)) / 2
  local row = {
    recipeID = id, name = rec.n or ("recipe " .. id), itemID = rec.o, qty = qty,
    learned = rec.l, diff = rec.d, parts = {}, cost = 0, missing = 0,
  }

  local oldest = 0
  for _, r in ipairs(rec.r or {}) do
    local each, src = reagentCost(r[1], ctx)
    row.parts[#row.parts + 1] = { id = r[1], n = r[2], each = each, src = src }
    if each then
      row.cost = row.cost + each * r[2]
      if src == "ah" then oldest = math.max(oldest, P.Age(r[1]) or 0) end
    else
      row.missing = row.missing + 1
    end
  end

  if not rec.o then
    row.why = "makes no item"
    return row
  end
  local sell, usedAvg = P.SellPrice(rec.o)
  if not sell then
    row.why = "no AH price for the product"
    return row
  end
  if row.missing > 0 then
    row.why = row.missing .. " material(s) have no price"
    return row
  end

  row.sell, row.sellAvg = sell, usedAvg
  row.value = sell * qty * (1 - ctx.cut)
  row.profit = row.value - row.cost
  row.age = math.max(oldest, P.Age(rec.o) or 0)
  local s = P.Supply(rec.o)
  if s then row.listed, row.supplyPct = s.listed, s.pct end
  local sales = ns.Sales and ns.Sales.Get(rec.o)
  if sales then
    row.sellRate, row.perDay, row.sold, row.expired = sales.rate, sales.perDay, sales.sold, sales.expired
    row.sellSort = sales.rate or -1
  end
  return row
end

-- NPC helpers for overlay data: OverlayNPC[id] = { name, zone, x, y, side }
function E.NpcText(id)
  local n = ns.OverlayNPC and ns.OverlayNPC[id]
  if not n then return "NPC " .. tostring(id) end
  local s = n[1]
  if n[2] and n[2] ~= "" then s = s .. ", " .. n[2] end
  if n[3] and n[4] then s = s .. (" (%.0f, %.0f)"):format(n[3], n[4]) end
  return s
end

local function sideOK(id, side)
  if ns.NpcHidden(id) then return false end
  local n = ns.OverlayNPC and ns.OverlayNPC[id]
  return not n or n[5] == "B" or n[5] == side
end

local function playerSide()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  return f == "Horde" and "H" or "A"
end

-- Work out how to learn a recipe and what it costs.
-- Cheapest known option wins: trainer fee, vendor price (your faction), or the recipe item on the AH.
local function learnInfo(row, rec, skill)
  local ov = ns.Overlay and ns.Overlay[row.recipeID]
  local side = playerSide()
  local options = {}

  if ov then
    row.minSkill, row.ways, row.isNew = ov.minSkill, ov.ways, ov.new
    row.fromList = true

    if ov.cost and ov.trainers then
      local list = {}
      for _, id in ipairs(ov.trainers) do
        if sideOK(id, side) then list[#list + 1] = id end
      end
      if #list > 0 then
        options[#options + 1] = { via = "trainer", cost = ov.cost }
        row.trainers = list
      end
    end

    if ov.vendors then
      local best, list, tokens = nil, {}, nil
      for _, v in ipairs(ov.vendors) do
        if sideOK(v[1], side) then
          list[#list + 1] = v
          if v[3] and v[3] ~= "" then
            tokens = tokens or v[3]
          elseif v[2] and v[2] > 0 and (not best or v[2] < best) then
            best = v[2]
          end
        end
      end
      if #list > 0 then row.vendors = list end
      if best then options[#options + 1] = { via = "vendor", cost = best } end
      if tokens and not best then row.tokenCost = tokens end
    end

    if ov.item then
      row.recipeItem = ov.item
      local ah = ns.Prices.AH(ov.item)
      if ah then options[#options + 1] = { via = "AH", cost = ah } end
    end
    row.drops, row.quests = ov.drops, ov.quests
  end

  -- live trainer reading (if the trainer window ever lists services) beats the list
  local tc = rec.o and GoldForgeDB.trainerCosts[rec.o]
  if tc then
    options[#options + 1] = { via = "trainer", cost = tc.cost, live = true }
    row.minSkill = tc.skill or row.minSkill
    row.liveWhere = (tc.npc or "?") .. (tc.zone and (", " .. tc.zone) or "")
  end

  local pick
  for _, o in ipairs(options) do
    if not pick or (o.cost or 0) < (pick.cost or 0) then pick = o end
  end
  if pick then
    row.learnCost, row.source = pick.cost, pick.via
  elseif row.tokenCost then
    row.source = "vendor (tokens)"
  elseif row.ways then
    row.source = row.ways:match("^[^,]+") -- drop / quest / auto with no gold price
  end

  if row.minSkill then row.needSkill = skill < row.minSkill end
  if row.learnCost and row.learnCost > 0 and row.profit and row.profit > 0 then
    row.payback = math.ceil(row.learnCost / row.profit)
  end
end

local function forEachRecipe(ctx, fn)
  local char = ctx.char
  if not char then return end
  for skillLine, pr in pairs(char.recipes or {}) do
    local live = char.profs and char.profs[skillLine]
    if live or not char.profs or next(char.profs) == nil then -- skip professions you've dropped
      local skill = (live and live.skill) or pr.skill or 0
      for id, rec in pairs(pr.list or {}) do fn(id, rec, pr.name, skill) end
    end
  end
end

function E.Craft()
  local ctx, rows = context(), {}
  forEachRecipe(ctx, function(id, rec, prof)
    if rec.l then
      local row = E.Evaluate(id, rec, ctx)
      row.prof = prof
      if row.profit or ctx.showUnpriced then rows[#rows + 1] = row end
    end
  end)
  return rows
end

function E.Learn()
  local ctx, rows = context(), {}
  forEachRecipe(ctx, function(id, rec, prof, skill)
    if not rec.l then
      local row = E.Evaluate(id, rec, ctx)
      row.prof = prof
      learnInfo(row, rec, skill)
      local keep = row.profit or ctx.showUnpriced
      if keep and ctx.learnableOnly and (row.needSkill or not row.source or row.source == "drop") then keep = false end
      if keep then rows[#rows + 1] = row end
    end
  end)
  return rows
end

local function bagCounts()
  local counts = {}
  if not (C_Container and C_Container.GetContainerNumSlots) then return counts end
  for bag = 0, 5 do -- backpack, 4 bags, reagent bag
    local slots = C_Container.GetContainerNumSlots(bag) or 0
    for slot = 1, slots do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID then
        counts[info.itemID] = (counts[info.itemID] or 0) + (info.stackCount or 1)
      end
    end
  end
  return counts
end

-- For each reagent you hold: sell it raw, or use it in your best known recipe?
-- Crafted value per unit = (recipe value - cost of the OTHER materials) / units of this one.
function E.Raw(onlyProf)
  local ctx, rows = context(), {}
  local counts = bagCounts()
  local best = {} -- [itemID] = { perUnit, recipeName }
  forEachRecipe(ctx, function(id, rec, prof)
    if rec.l and (not onlyProf or prof == onlyProf) then
      local row = E.Evaluate(id, rec, ctx)
      if row.profit then
        for _, p in ipairs(row.parts) do
          if counts[p.id] then
            local others = row.cost - (p.each or 0) * p.n
            local perUnit = (row.value - others) / p.n
            if not best[p.id] or perUnit > best[p.id].perUnit then
              best[p.id] = { perUnit = perUnit, recipe = row.name, prof = prof }
            end
          end
        end
      end
    end
  end)
  for itemID, b in pairs(best) do
    local have = counts[itemID]
    local ah = ns.Prices.SellPrice(itemID)
    local rawEach = ah and ah * (1 - ctx.cut) or ns.Prices.VendorSell(itemID)
    local row = {
      itemID = itemID, name = C_Item.GetItemNameByID(itemID) or ("item " .. itemID),
      have = have, rawEach = rawEach, craftEach = b.perUnit, bestRecipe = b.recipe, prof = b.prof,
      rawSource = ah and "ah" or "vendor",
    }
    if rawEach then
      row.gain = (b.perUnit - rawEach) * have
      row.verdict = (b.perUnit > rawEach * 1.05) and "craft" or "sell"
    end
    if row.gain or ctx.showUnpriced then rows[#rows + 1] = row end
  end
  return rows
end

local function onlyProf(rows, prof)
  if not prof then return rows end
  local out = {}
  for _, r in ipairs(rows) do if r.prof == prof then out[#out + 1] = r end end
  return out
end

-- prof: profession name to restrict Craft/Learn/Sell raw to, or nil for all
function E.Build(tab, prof)
  if tab == "craft" then return onlyProf(E.Craft(), prof) end
  if tab == "learn" then return onlyProf(E.Learn(), prof) end
  if tab == "raw" then return E.Raw(prof) end
  if tab == "mobs" then return ns.Farm.Mobs(E.mobSearch, ns.Setting("mobAllLevels")) end
  if tab == "fish" then return ns.Farm.Fishing() end
  if tab == "herbs" then return ns.Farm.Gather(prof) end
  if tab == "flips" then return ns.Flips.Build() end
  if tab == "best" then return ns.Best.Build() end
  return {}
end

-- Gathering professions have only housing recipes in Forever; their rows still show
-- under "All" on Crafting, but they don't get a filter button.
local GATHERING_LINES = { [182] = true, [186] = true, [393] = true, [356] = true }

-- Names of this character's scanned CRAFTING professions that are still known, sorted.
function E.ScannedProfessions()
  local char, names = ns.Char(), {}
  if not char then return names end
  for skillLine, pr in pairs(char.recipes or {}) do
    local live = char.profs and char.profs[skillLine]
    if pr.name and not GATHERING_LINES[skillLine] and (live or not char.profs or next(char.profs) == nil) then
      names[#names + 1] = pr.name
    end
  end
  table.sort(names)
  return names
end
