-- GoldForge: Core
-- Saved data, event dispatch, per-character record, slash commands.

local ADDON, ns = ...
ns.version = "1.2"
ns.author = "Riedling"

local DEFAULTS = {
  ahCut = 0.05,          -- auction house cut taken from sales
  herbsFree = false,     -- count herbs/fish you can gather yourself as free
  showUnpriced = false,  -- show rows whose price can't be worked out
  learnableOnly = false, -- Learn tab: only recipes you have the skill for and can buy/train
  opacity = 0.92,        -- window background opacity
  minimapAngle = 200,    -- minimap button position, degrees
  minimapHide = false,
  killsPerHour = 60,     -- theoretical farming rates (your measured rates replace them)
  eliteSpeed = 0.33,     -- elites: share of the normal kill rate (theory only; a measured rate replaces it)
  castsPerHour = 200,
  nodesPerHour = 40,
  herbsPerNode = 1.5,
  mobLevelBelow = 6,     -- Mobs tab shows mobs from (your level - 6) ...
  mobLevelAbove = 1,     -- ... to (your level + 1)
  hideUnverified = true, -- Mobs tab: hide mobs ForeverDB never saw in Forever (Classic-only data)
  mobAllLevels = false,  -- Mobs tab: ignore the level range (handy when searching a zone)
  sessionShow = false,   -- show the live session box while looting (off: questing shouldn't pop it up)
  tipsShow = true,       -- show the "how to read this" line at the top of each tab
  frameStyle = "native", -- "native" (Blizzard window + bottom tabs) or "plain"
  flipMinMargin = 0.15,  -- Flips tab: minimum profit as a share of the vendor price
  flipMinProfit = 20,    -- Flips tab: minimum profit per item, copper
  darkmoon = false,
  flipsHereOnly = false, -- Flips: only vendors in your current zone
  mobTooltip = true,     -- add value per kill + best drop to hostile mob tooltips
  targetPanel = true,    -- small box with the same info for your target, kept through combat
  targetPanelExpanded = false, -- target panel shows the full drop table
  targetPanelPos = nil,  -- { point, relativePoint, x, y } once dragged      -- include Darkmoon Faire vendors (they're only there while the Faire is in town)
  sessionPos = nil,      -- { point, x, y } of the session readout
}

------------------------------------------------------------------------
-- output
------------------------------------------------------------------------

function ns.Print(msg)
  print("|cffffd100GoldForge|r " .. tostring(msg))
end

function ns.Debug(msg)
  if GoldForgeDB and GoldForgeDB.debug then
    print("|cff888888GoldForge debug|r " .. tostring(msg))
  end
end

------------------------------------------------------------------------
-- events: one frame, many handlers, each handler isolated by pcall
------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- Secret values: in dungeons (and some combat situations) the game hands
-- addons "secret" unit values (creature type, GUID, level, ...) that can't be
-- compared or tested. GoldForge treats them as unknown.
-- ---------------------------------------------------------------------------
-- Uses the game's issecretvalue when this client has it; otherwise probes the value
-- directly: a secret errors when compared or converted to text.
local function probe(v)
  if issecretvalue and issecretvalue(v) then return true end
  if v == nil then return false end
  local _ = (v == v)
  local _ = tostring(v)
  return false
end
function ns.IsSecret(v)
  local ok, secret = pcall(probe, v)
  return (not ok) or secret
end

-- First return value of fn(...), or nil if it errors or is secret.
function ns.Safe(fn, ...)
  if not fn then return nil end
  local ok, v = pcall(fn, ...)
  if not ok or ns.IsSecret(v) then return nil end
  return v
end

-- Print each distinct error once per session, so a repeating one can't flood chat.
local shownErrors = {}
local function reportError(where, err)
  local msg = "error in " .. where .. ": " .. tostring(err)
  if shownErrors[msg] then return end
  shownErrors[msg] = true
  ns.Print(msg)
end

local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns.On(event, fn)
  if not handlers[event] then
    handlers[event] = {}
    local ok, err = pcall(eventFrame.RegisterEvent, eventFrame, event)
    if not ok then
      ns.Debug("cannot register " .. event .. ": " .. tostring(err))
      return
    end
  end
  table.insert(handlers[event], fn)
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for _, fn in ipairs(list) do
    local ok, err = pcall(fn, ...)
    if not ok then reportError(event, err) end
  end
end)

-- run fn once, `delay` seconds after the last call with the same key
local pendingTimers = {}
function ns.Debounce(key, delay, fn)
  pendingTimers[key] = (pendingTimers[key] or 0) + 1
  local ticket = pendingTimers[key]
  C_Timer.After(delay, function()
    if pendingTimers[key] ~= ticket then return end
    local ok, err = pcall(fn)
    if not ok then reportError(key, err) end
  end)
end

------------------------------------------------------------------------
-- saved data
------------------------------------------------------------------------
-- GoldForgeDB = {
--   settings = { ahCut, herbsFree, showUnpriced },
--   chars = { [playerGUID] = {
--       name, level, class,
--       profs   = { [skillLineID] = { name, skill, max } },
--       recipes = { [skillLineID] = { name, skill, max, at, list = { [recipeID] = rec } } },
--   } },
--   trainerCosts = { [outputItemID] = { cost, skill, npc, zone, at } },
--   debug = bool,
-- }

function ns.Char()
  if not (GoldForgeDB and ns.charKey) then return nil end
  return GoldForgeDB.chars[ns.charKey]
end

-- ---------------------------------------------------------------------------
-- Locations: which NPC is closest to you.
-- World coordinates come from C_Map.GetWorldPosFromMapPos (yards, per continent).
-- Ranking: same continent by straight-line distance; then (if the game can't give a
-- position, e.g. in an instance) anything in your current zone; then everything else
-- in list order. Another continent always ranks after your own.
-- ---------------------------------------------------------------------------
local worldCache = {}
local function worldPos(mapId, x, y) -- x, y as 0..1
  if not (mapId and x and y and C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return end
  local key = mapId .. ":" .. x .. ":" .. y
  local c = worldCache[key]
  if c == nil then
    local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, mapId, CreateVector2D(x, y))
    if ok and cont and pos and pos.GetXY then
      local wx, wy = pos:GetXY()
      c = { cont, wx, wy }
    else
      c = false
    end
    worldCache[key] = c
  end
  if c then return c[1], c[2], c[3] end
end

function ns.PlayerWorldPos()
  if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then return end
  local map = C_Map.GetBestMapForUnit("player")
  local p = map and C_Map.GetPlayerMapPosition(map, "player")
  if not (p and p.GetXY) then return end
  local x, y = p:GetXY()
  return worldPos(map, x, y)
end

-- cands: array of { mapId = , x = 0..100, y = 0..100, zone = "..." , ... }. Returns the closest one.
function ns.Nearest(cands)
  if not cands or #cands == 0 then return nil end
  local here = GetZoneText and GetZoneText() or ""
  local pc, px, py = ns.PlayerWorldPos()
  local best, bestD
  for i, c in ipairs(cands) do
    local d
    if pc and c.x and c.y then
      local cc, cx, cy = worldPos(c.mapId, c.x / 100, c.y / 100)
      if cc then d = (cc == pc) and ((cx - px) ^ 2 + (cy - py) ^ 2) or (1e15 + i) end
    end
    if not d then d = (c.zone == here) and (1e13 + i) or (1e16 + i) end
    if not bestD or d < bestD then best, bestD = c, d end
  end
  return best
end

-- Straight-line distance in yards from you to a map point (x, y in 0..100).
-- Returns yards; or nil, true when it's on another continent; or nil when unknown
-- (no position for you, e.g. in an instance, or none for the point).
function ns.Distance(mapId, x, y)
  if not (mapId and x and y) then return nil end
  local pc, px, py = ns.PlayerWorldPos()
  if not pc then return nil end
  local cc, cx, cy = worldPos(mapId, x / 100, y / 100)
  if not cc then return nil end
  if cc ~= pc then return nil, true end
  return math.sqrt((cx - px) ^ 2 + (cy - py) ^ 2)
end

-- "Here" / "~420 yd" / "far" for a list cell. here = the point is in your current zone.
function ns.NearbyText(here, yards, otherContinent)
  if here then return "|cff40ff40Here|r" end
  if yards then
    local r = yards < 1000 and math.floor(yards / 10 + 0.5) * 10 or math.floor(yards / 50 + 0.5) * 50
    return ("~%s yd"):format(r >= 1000 and (math.floor(r / 1000) .. "," .. ("%03d"):format(r % 1000)) or r)
  end
  if otherContinent then return "|cff9d9d9dother continent|r" end
  return "|cff9d9d9d?|r"
end

-- ---------------------------------------------------------------------------
-- Stale data: the generated files record the game build ForeverDB reported.
-- After a game patch they may be out of date until GoldForge is updated.
-- ---------------------------------------------------------------------------
function ns.GameBuild()
  if not GetBuildInfo then return nil end
  local version, build = GetBuildInfo()
  if not version then return nil end
  return build and (version .. "." .. build) or version
end

function ns.DataBuild()
  return (ns.FarmMeta and ns.FarmMeta.build) or (ns.OverlayMeta and ns.OverlayMeta.build)
end

-- true when the data was built for a different game build than the one running
function ns.DataIsStale()
  local game, data = ns.GameBuild(), ns.DataBuild()
  return game ~= nil and data ~= nil and game ~= data
end

-- Darkmoon Faire NPCs are skipped unless the "darkmoon" setting is on.
function ns.NpcHidden(npcId)
  return ns.DarkmoonNPC and ns.DarkmoonNPC[npcId] and not ns.Setting("darkmoon") or false
end

function ns.Setting(key)
  local s = GoldForgeDB and GoldForgeDB.settings
  if s and s[key] ~= nil then return s[key] end
  return DEFAULTS[key]
end

function ns.SetSetting(key, value)
  GoldForgeDB.settings[key] = value
end

function ns.UpdateProfessions()
  local char = ns.Char()
  if not char or not GetProfessions then return end
  local profs = {}
  local slots = { GetProfessions() }
  for i = 1, 5 do
    local idx = slots[i]
    if idx then
      local name, icon, skill, max, _, _, skillLine = GetProfessionInfo(idx)
      if skillLine then profs[skillLine] = { name = name, icon = icon, skill = skill, max = max } end
    end
  end
  char.profs = profs
end

ns.On("ADDON_LOADED", function(name)
  if name ~= ADDON then return end
  GoldForgeDB = GoldForgeDB or {}
  GoldForgeDB.settings = GoldForgeDB.settings or {}
  GoldForgeDB.chars = GoldForgeDB.chars or {}
  GoldForgeDB.trainerCosts = GoldForgeDB.trainerCosts or {}
  GoldForgeDB.reaction = GoldForgeDB.reaction or {}    -- [faction][npcId] = "h" hostile | "f" friendly
  GoldForgeDB.hiddenMobs = GoldForgeDB.hiddenMobs or {} -- [npcId] = true, hidden by right-click
  GoldForgeDB.mobClass = GoldForgeDB.mobClass or {}     -- [npcId] = "elite" | "rare" | "rareelite" | "boss", learned in game
end)

ns.On("PLAYER_LOGIN", function()
  -- Forever returns "" for the realm name, so characters are keyed by GUID.
  ns.charKey = UnitGUID("player")
  local chars = GoldForgeDB.chars
  chars[ns.charKey] = chars[ns.charKey] or { profs = {}, recipes = {} }
  local char = chars[ns.charKey]
  char.name = UnitName("player")
  char.level = UnitLevel("player")
  char.class = select(2, UnitClass("player"))
  char.recipes = char.recipes or {}
  ns.UpdateProfessions()
end)

ns.On("PLAYER_LEVEL_UP", function(level)
  local char = ns.Char()
  if char then char.level = level end
end)

ns.On("SKILL_LINES_CHANGED", function()
  ns.Debounce("profs", 0.5, ns.UpdateProfessions)
end)

------------------------------------------------------------------------
-- slash commands
------------------------------------------------------------------------

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function status()
  local char = ns.Char()
  ns.Print("v" .. ns.version .. " | Auctionator: " .. (ns.Prices.HasAuctionator() and "yes" or "NOT LOADED")
    .. " | AH cut " .. (ns.Setting("ahCut") * 100) .. "%")
  if not char then return end
  local any = false
  for id, pr in pairs(char.recipes) do
    any = true
    local known, unknown = 0, 0
    for _, rec in pairs(pr.list) do if rec.l then known = known + 1 else unknown = unknown + 1 end end
    ns.Print(("  %s: %d known, %d learnable (scanned %s)"):format(pr.name, known, unknown,
      date("%b %d %H:%M", pr.at or 0)))
  end
  if not any then ns.Print("  No professions scanned yet: open a profession window once.") end
end

SLASH_GOLDFORGE1 = "/goldforge"
SLASH_GOLDFORGE2 = "/gf"
SlashCmdList.GOLDFORGE = function(msg)
  msg = trim((msg or ""):lower())
  local cmd, rest = msg:match("^(%S*)%s*(.*)$")
  if cmd == "" then
    ns.UI.Toggle()
  elseif cmd == "tooltip" or cmd == "tooltips" then
    if rest == "on" then ns.SetSetting("mobTooltip", true)
    elseif rest == "off" then ns.SetSetting("mobTooltip", false)
    else ns.SetSetting("mobTooltip", not ns.Setting("mobTooltip")) end
    ns.Print("Mob tooltips " .. (ns.Setting("mobTooltip") and "on." or "off."))
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
  elseif cmd == "panel" then
    if rest == "reset" then
      ns.Farm.ResetTargetPanelPosition()
      ns.Print("Target panel moved back under your target frame.")
    else
      if rest == "on" then ns.SetSetting("targetPanel", true)
      elseif rest == "off" then ns.SetSetting("targetPanel", false)
      else ns.SetSetting("targetPanel", not ns.Setting("targetPanel")) end
      ns.Print("Target panel " .. (ns.Setting("targetPanel") and "on." or "off."))
      ns.Farm.UpdateTargetPanel()
    end
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
  elseif cmd == "why" then
    ns.Farm.ExplainTooltip()
  elseif cmd == "guide" then
    if not (GoldForgeFrame and GoldForgeFrame:IsShown()) then ns.UI.Toggle() end
    ns.UI.ShowHelp(true)
  elseif cmd == "options" or cmd == "config" then
    ns.Options.Open()
  elseif cmd == "status" then
    status()
  elseif cmd == "cut" then
    local pct = tonumber(rest)
    if pct and pct >= 0 and pct < 50 then
      ns.SetSetting("ahCut", pct / 100)
      ns.Print("AH cut set to " .. pct .. "%")
      ns.UI.Refresh()
    else
      ns.Print("usage: /goldforge cut 5   (percent the auction house keeps)")
    end
  elseif cmd == "opacity" then
    local pct = tonumber(rest)
    if pct and pct >= 20 and pct <= 100 then
      ns.SetSetting("opacity", pct / 100)
      ns.UI.ApplyOpacity()
      ns.Print("window opacity " .. pct .. "%")
    else
      ns.Print("usage: /goldforge opacity 92   (20-100)")
    end
  elseif cmd == "rate" then
    local what, val, val2 = rest:match("^(%S*)%s*(%S*)%s*(%S*)")
    local keys = { kills = "killsPerHour", casts = "castsPerHour", nodes = "nodesPerHour", yield = "herbsPerNode" }
    local n = tonumber(val)
    if keys[what] and n and n > 0 then
      ns.SetSetting(keys[what], n)
      ns.Print(what .. " set to " .. n)
      ns.UI.Refresh()
    elseif what == "elite" and n and n >= 5 and n <= 100 then
      ns.SetSetting("eliteSpeed", n / 100)
      ns.Print(("elites: %g%% of your normal kill rate"):format(n))
      ns.UI.Refresh()
    elseif what == "range" and tonumber(val) and tonumber(val2) then
      ns.SetSetting("mobLevelBelow", tonumber(val))
      ns.SetSetting("mobLevelAbove", tonumber(val2))
      ns.Print(("Mobs tab: your level -%s to +%s"):format(val, val2))
      ns.UI.Refresh()
    else
      ns.Print(("Rates: kills %g/hr (elites %g%%), casts %g/hr, nodes %g/hr, yield %g herbs/node, mob range -%d/+%d"):format(
        ns.Setting("killsPerHour"), math.floor(ns.Setting("eliteSpeed") * 100 + 0.5), ns.Setting("castsPerHour"),
        ns.Setting("nodesPerHour"), ns.Setting("herbsPerNode"), ns.Setting("mobLevelBelow"), ns.Setting("mobLevelAbove")))
      ns.Print("usage: /goldforge rate kills 80 | elite 33 | casts 200 | nodes 40 | yield 1.5 | range 6 1")
    end
  elseif cmd == "tips" then
    if rest == "off" or rest == "on" then
      ns.SetSetting("tipsShow", rest == "on")
      ns.UI.Refresh()
    end
    ns.Print("tips " .. (ns.Setting("tipsShow") and "on" or "off") .. "   (/goldforge tips on | off)")
  elseif cmd == "style" then
    if rest == "plain" or rest == "native" then
      ns.SetSetting("frameStyle", rest)
      ns.Print("window style set to " .. rest .. ". Type /reload to apply.")
    else
      ns.Print("usage: /goldforge style native | plain   (current: " .. ns.Setting("frameStyle") .. ")")
    end
  elseif cmd == "flips" then
    local m, p = rest:match("^(%S*)%s*(%S*)")
    if tonumber(m) then
      ns.SetSetting("flipMinMargin", tonumber(m) / 100)
      if tonumber(p) then ns.SetSetting("flipMinProfit", tonumber(p)) end
      ns.UI.Refresh()
    end
    ns.Print(("Flips: margin >= %g%%, profit >= %dc each. usage: /goldforge flips <margin%%> [min copper]"):format(
      ns.Setting("flipMinMargin") * 100, ns.Setting("flipMinProfit")))
  elseif cmd == "session" then
    if rest == "off" then
      ns.SetSetting("sessionShow", false)
      if GoldForgeFrame and GoldForgeFrame.syncSessionReset then GoldForgeFrame.syncSessionReset() end
      ns.Print("session readout hidden (still tracking). /goldforge session on shows it.")
    elseif rest == "on" then
      ns.SetSetting("sessionShow", true)
      if GoldForgeFrame and GoldForgeFrame.syncSessionReset then GoldForgeFrame.syncSessionReset() end
      ns.Print("session readout shown while you farm.")
    elseif rest == "reset" then
      ns.Session.Reset()
      ns.Print("Session ended. The next loot starts a new one.")
    else
      ns.Print("usage: /goldforge session on | off | reset")
    end
    ns.Session.Update()
  elseif cmd == "unhide" then
    local n = 0
    for _ in pairs(GoldForgeDB.hiddenMobs) do n = n + 1 end
    GoldForgeDB.hiddenMobs = {}
    ns.Print(n .. " hidden mob(s) shown again.")
    ns.UI.Refresh()
  elseif cmd == "minimap" then
    ns.SetSetting("minimapHide", not ns.Setting("minimapHide"))
    ns.UI.UpdateMinimapButton()
    ns.Print("minimap button " .. (ns.Setting("minimapHide") and "hidden" or "shown"))
  elseif cmd == "reset" then
    local char = ns.Char()
    if char then char.recipes = {} end
    ns.Print("Cleared this character's scanned recipes. Open each profession window to rescan.")
    ns.UI.Refresh()
  elseif cmd == "debug" then
    GoldForgeDB.debug = not GoldForgeDB.debug
    ns.Print("debug " .. (GoldForgeDB.debug and "on" or "off"))
  else
    ns.Print("/goldforge  open or close the window")
    ns.Print("/goldforge guide  how GoldForge works, tab by tab")
    ns.Print("/goldforge tooltip [on|off]  mob value on hostile mob tooltips")
    ns.Print("/goldforge panel [on|off|reset]  the box that follows your target")
    ns.Print("/goldforge why  what the mob tooltip knows about your target")
    ns.Print("/goldforge options  open the settings page (also Esc > Options > AddOns)")
    ns.Print("/goldforge status  what's been scanned")
    ns.Print("/goldforge cut <pct>  set the auction house cut (default 5)")
    ns.Print("/goldforge tips  on | off the how-to line at the top of each tab")
    ns.Print("/goldforge style  native | plain window look (then /reload)")
    ns.Print("/goldforge opacity <pct>  window background opacity, plain style (default 92)")
    ns.Print("/goldforge rate  show or set farming rates (kills, elite, casts, nodes, yield, range)")
    ns.Print("/goldforge session  on | off | reset the live farming readout")
    ns.Print("/goldforge flips  Flips tab thresholds: /goldforge flips 15 20 (margin %, min copper)")
    ns.Print("/goldforge unhide  show mobs you hid with right-click")
    ns.Print("/goldforge minimap  show or hide the minimap button")
    ns.Print("/goldforge reset  forget this character's scanned recipes")
    ns.Print("/goldforge debug  toggle debug messages")
    ns.Print("/gf works as a short form, unless another addon also uses /gf.")
  end
end

-- Once per game build: say in chat when GoldForge's data is from another build.
ns.On("PLAYER_LOGIN", function()
  if not ns.DataIsStale() then return end
  local game = ns.GameBuild()
  if GoldForgeDB.staleWarned == game then return end
  GoldForgeDB.staleWarned = game
  ns.Print(("game data is from build %s, but the game is now on %s. Recipes, drops and vendors may be out of date until GoldForge updates: check CurseForge or GitHub for a newer version.")
    :format(ns.DataBuild(), game))
end)
