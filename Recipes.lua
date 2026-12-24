-- GoldForge: Recipes
-- Records every recipe (learned and unlearned) whenever a profession window
-- opens, plus trainer costs when a trainer shows any.
--
-- Forever facts this relies on (probed 2026-12-21, build 1.60.1):
--   * C_TradeSkillUI.GetAllRecipeIDs returns learned AND unlearned recipes.
--   * GetRecipeSchematic gives reagents as reagentSlotSchematics[i].reagents[1].itemID.
--   * GetRecipeSourceText returns nothing, so learn source/cost come from
--     trainers (when readable) or the Overlay table.
--
-- Stored per recipe (short keys keep SavedVariables small):
--   n name, l learned, d relativeDifficulty (0 orange .. 3 gray), t maxTrivialLevel,
--   c categoryID, o output itemID, qmin/qmax output count, r = { {itemID, count}, ... }

local ADDON, ns = ...
local R = {}
ns.Recipes = R

local lastScan = {} -- [skillLineID] = { at = GetTime(), skill = n }
local announced = {}

local function readRecipe(id)
  local info = C_TradeSkillUI.GetRecipeInfo(id)
  if not info or info.isDummyRecipe or info.isSalvageRecipe or info.isRecraft then return nil end
  local rec = {
    n = info.name,
    l = info.learned and true or false,
    d = info.relativeDifficulty,
    t = info.maxTrivialLevel,
    c = info.categoryID,
  }
  local sch = C_TradeSkillUI.GetRecipeSchematic(id, false)
  if sch then
    rec.o = sch.outputItemID
    rec.qmin, rec.qmax = sch.quantityMin, sch.quantityMax
    rec.r = {}
    for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
      local r = slot.reagents and slot.reagents[1]
      if slot.required and r and r.itemID then
        rec.r[#rec.r + 1] = { r.itemID, slot.quantityRequired or 1 }
      end
    end
  end
  return rec
end

-- returns true when scanned, false when the list wasn't ready yet, nil when not applicable
function R.Scan()
  local T = C_TradeSkillUI
  if not (T and T.GetAllRecipeIDs and T.GetBaseProfessionInfo) then return nil end
  if (T.IsTradeSkillLinked and T.IsTradeSkillLinked())
    or (T.IsTradeSkillGuild and T.IsTradeSkillGuild())
    or (T.IsNPCCrafting and T.IsNPCCrafting()) then
    return nil -- someone else's recipes
  end
  if T.IsTradeSkillReady and not T.IsTradeSkillReady() then return false end

  local base = T.GetBaseProfessionInfo()
  if not (base and base.professionID and base.professionID > 0) then return false end
  local key = base.professionID

  local now = GetTime()
  local prev = lastScan[key]
  if prev and now - prev.at < 20 and prev.skill == base.skillLevel then return true end

  local ids = T.GetAllRecipeIDs()
  if not ids or #ids == 0 then return false end

  local list, known, learnable = {}, 0, 0
  for _, id in ipairs(ids) do
    local ok, rec = pcall(readRecipe, id)
    if ok and rec then
      list[id] = rec
      if rec.l then known = known + 1 else learnable = learnable + 1 end
    end
  end

  local char = ns.Char()
  if not char then return false end
  char.recipes[key] = {
    name = base.professionName,
    skill = base.skillLevel,
    max = base.maxSkillLevel,
    at = time(),
    list = list,
  }
  lastScan[key] = { at = now, skill = base.skillLevel }

  if not announced[key] then
    announced[key] = true
    ns.Print(("Scanned %s: %d known, %d learnable."):format(base.professionName or "?", known, learnable))
  end
  ns.UI.Refresh()
  return true
end

local function scanSoon()
  ns.Debounce("scan", 1, function()
    if R.Scan() == false then
      ns.Debounce("scan-retry", 2, R.Scan)
    end
  end)
end

ns.On("TRADE_SKILL_SHOW", scanSoon)
ns.On("TRADE_SKILL_LIST_UPDATE", scanSoon)
ns.On("TRADE_SKILL_DATA_SOURCE_CHANGED", scanSoon)
ns.On("NEW_RECIPE_LEARNED", scanSoon)

------------------------------------------------------------------------
-- trainers: record whatever the trainer window lists (may be nothing on
-- Forever; the probe read 0 services). Keyed by the crafted item's ID.
------------------------------------------------------------------------

local function readTrainer()
  if not (IsTradeskillTrainer and IsTradeskillTrainer()) then return end
  local n = GetNumTrainerServices and GetNumTrainerServices() or 0
  ns.Debug("trainer lists " .. tostring(n) .. " services")
  if n == 0 then return end
  local npc = ns.Safe(UnitName, "npc")
  local zone = GetZoneText()
  local saved = 0
  for i = 1, n do
    local name, kind = GetTrainerServiceInfo(i)
    if kind ~= "header" then
      local link = GetTrainerServiceItemLink(i)
      local itemID = link and tonumber(link:match("item:(%d+)"))
      if itemID then
        local _, rank = GetTrainerServiceSkillReq(i)
        GoldForgeDB.trainerCosts[itemID] = {
          cost = GetTrainerServiceCost(i), skill = rank, npc = npc, zone = zone, at = time(),
        }
        saved = saved + 1
      end
    end
  end
  if saved > 0 then
    ns.Print(("Recorded %d recipe costs from %s."):format(saved, npc or "trainer"))
    ns.UI.Refresh()
  end
end

ns.On("TRAINER_SHOW", function() ns.Debounce("trainer", 1, readTrainer) end)
ns.On("TRAINER_UPDATE", function() ns.Debounce("trainer", 1, readTrainer) end)
