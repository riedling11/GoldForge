-- GoldForge: Session
-- Live farming tracker: what you've actually looted this session and your real
-- gold per hour.
--
--   Items : counted from "You receive loot:" chat messages, so only what really
--           lands in your bags counts (mobs, herbs, ore, fishing all included).
--           Valued at today's prices when shown (gray = vendor, else AH after cut).
--   Coin  : your money change during loot windows only, so vendor sales and AH
--           mail don't count as farming income.
--   Time  : active time between loots; gaps longer than 2 minutes count as 2.
--   A session ends after 10 minutes without loot; the next loot starts a new one.
--   The current session survives /reload; the last 10 finished ones are kept.

local ADDON, ns = ...
local S = {}
ns.Session = S

local IDLE_END = 600      -- seconds without loot that end a session
local GAP_CAP = 120       -- longest gap between loots credited as farming time
local MIN_RATE_SECONDS = 120
local KEEP_HISTORY = 10

local frame, cells -- cells.time / cells.looted / cells.rate value font strings

------------------------------------------------------------------------
-- data
------------------------------------------------------------------------

local function charData()
  local char = ns.Char()
  if not char then return nil end
  char.sessions = char.sessions or {}
  return char
end

local function finish(char)
  local s = char.session
  if s and (s.active or 0) > 0 then
    local summary = { start = s.start, active = s.active, coin = s.coin, value = S.Value(s), zone = s.zone }
    table.insert(char.sessions, 1, summary)
    while #char.sessions > KEEP_HISTORY do table.remove(char.sessions) end
  end
  char.session = nil
end

-- the current session, starting a new one if the last loot was too long ago
local function current(now)
  local char = charData()
  if not char then return nil end
  local s = char.session
  if s and now - (s.last or 0) > IDLE_END then
    finish(char)
    s = nil
  end
  if not s then
    s = { start = now, last = now, active = 0, coin = 0, items = {}, zone = GetZoneText() }
    char.session = s
    ns.Debug("farming session started")
  end
  return s
end

local function touch(s, now)
  if now > (s.last or now) then s.active = s.active + math.min(now - s.last, GAP_CAP) end
  s.last = now
end

function S.Value(s)
  if not s then return 0 end
  local cut, total = ns.Setting("ahCut"), s.coin or 0
  for id, q in pairs(s.items or {}) do
    total = total + ns.Farm.ItemValue(id, cut) * q
  end
  return total
end

function S.Current()
  local char = charData()
  local s = char and char.session
  if s and time() - (s.last or 0) > IDLE_END then return nil end
  return s
end

function S.Reset()
  local char = charData()
  if char then finish(char) end
  S.Update()
end

------------------------------------------------------------------------
-- events
------------------------------------------------------------------------

-- "You receive loot: %s." / "You receive loot: %sx%d." -> Lua patterns
local function toPattern(fmt)
  if not fmt then return nil end
  local p = fmt:gsub("([%(%)%.%[%]%*%+%-%?%^%$])", "%%%1")
  p = p:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
  return "^" .. p .. "$"
end

local PAT_MULTI = toPattern(LOOT_ITEM_SELF_MULTIPLE or "You receive loot: %sx%d.")
local PAT_SINGLE = toPattern(LOOT_ITEM_SELF or "You receive loot: %s.")

function S.ParseLoot(text)
  local link, qty = text:match(PAT_MULTI)
  if not link then link = text:match(PAT_SINGLE) qty = 1 end
  if not link then return nil end
  local id = tonumber(link:match("item:(%d+)"))
  return id, tonumber(qty) or 1
end

ns.On("CHAT_MSG_LOOT", function(text)
  if ns.IsSecret(text) then return end -- the game can hide chat text from addons in instances
  local id, qty = S.ParseLoot(text or "")
  if not id then return end
  local now = time()
  local s = current(now)
  if not s then return end
  touch(s, now)
  s.items[id] = (s.items[id] or 0) + qty
  S.Update()
end)

local windowMoney
ns.On("LOOT_READY", function()
  if not windowMoney then windowMoney = GetMoney() end
end)
ns.On("LOOT_CLOSED", function()
  local before = windowMoney
  windowMoney = nil
  if not before then return end
  C_Timer.After(0.5, function()
    local delta = GetMoney() - before
    if delta <= 0 then return end
    local now = time()
    local s = current(now)
    if not s then return end
    touch(s, now)
    s.coin = s.coin + delta
    S.Update()
  end)
end)

ns.On("PLAYER_LOGIN", function()
  local char = charData()
  if char and char.session and time() - (char.session.last or 0) > IDLE_END then finish(char) end
  C_Timer.After(2, function() S.Update() end)
end)

------------------------------------------------------------------------
-- readout
------------------------------------------------------------------------

local function money(c)
  c = math.floor((c or 0) + 0.5)
  return GetMoneyString and GetMoneyString(c, true) or (c .. "c")
end

-- compact "2g 20s" / "45s 12c" / "8c" for the session box (icons are too wide there)
local function compact(c)
  c = math.floor((c or 0) + 0.5)
  local g, s, cp = math.floor(c / 10000), math.floor(c % 10000 / 100), c % 100
  local G, S, C = "|cffffd700g|r", "|cffc7c7cfs|r", "|cffeda55fc|r"
  if g > 0 then return g .. G .. " " .. s .. S end
  if s > 0 then return s .. S .. " " .. cp .. C end
  return cp .. C
end

local function minutes(sec)
  sec = math.floor(sec or 0)
  if sec < 3600 then return math.floor(sec / 60) .. "m" end
  return ("%dh %02dm"):format(math.floor(sec / 3600), math.floor(sec % 3600 / 60))
end

local function showTooltip(self)
  local s = S.Current()
  GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
  GameTooltip:SetText("GoldForge session")
  if not s then
    GameTooltip:AddLine("No session: loot something to start one.", 0.6, 0.6, 0.6)
  else
    GameTooltip:AddLine(("Started in %s, %s of farming time"):format(s.zone or "?", minutes(s.active)), 1, 1, 1)
    GameTooltip:AddLine(" ")
    local list, cut = {}, ns.Setting("ahCut")
    for id, q in pairs(s.items) do list[#list + 1] = { id = id, q = q, v = ns.Farm.ItemValue(id, cut) * q } end
    table.sort(list, function(a, b) return a.v > b.v end)
    for i, it in ipairs(list) do
      if i > 10 then GameTooltip:AddLine(("    ... %d more items"):format(#list - 10), 0.6, 0.6, 0.6) break end
      GameTooltip:AddDoubleLine(("%dx %s"):format(it.q, ns.Farm.ItemName(it.id)), money(it.v), 0.9, 0.9, 0.9)
    end
    GameTooltip:AddDoubleLine("Coin looted", money(s.coin), 0.9, 0.9, 0.9)
    GameTooltip:AddDoubleLine("Total", money(S.Value(s)), 1, 0.82, 0)
  end
  local char = charData()
  if char and #char.sessions > 0 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Recent sessions", 1, 0.82, 0)
    for i, h in ipairs(char.sessions) do
      if i > 5 then break end
      local rate = (h.active or 0) >= MIN_RATE_SECONDS and (money(h.value / h.active * 3600) .. "/hr") or "--"
      GameTooltip:AddDoubleLine(("%s, %s"):format(h.zone or "?", minutes(h.active)), rate, 0.8, 0.8, 0.8)
    end
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Drag to move. Right-click: end this session.", 0.4, 0.8, 1)
  GameTooltip:AddLine("/goldforge session off hides this.", 0.6, 0.6, 0.6)
  GameTooltip:Show()
end

local function create()
  frame = CreateFrame("Frame", "GoldForgeSessionFrame", UIParent, "BackdropTemplate")
  frame:SetSize(270, 56)
  local pos = ns.Setting("sessionPos")
  if pos then frame:SetPoint(pos[1], UIParent, pos[1], pos[2], pos[3]) else frame:SetPoint("TOP", 0, -120) end
  frame:SetFrameStrata("MEDIUM")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, _, x, y = self:GetPoint()
    ns.SetSetting("sessionPos", { point, x, y })
  end)
  frame:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  frame:SetBackdropColor(0, 0, 0, 0.75)
  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  title:SetPoint("TOPLEFT", 9, -7)
  title:SetText("GoldForge session")

  -- three labeled columns: Time | Looted | Per hour
  cells = {}
  local cols = { { "time", "Time", 10, 60 }, { "looted", "Looted", 76, 90 }, { "rate", "Per hour", 172, 90 } }
  for _, c in ipairs(cols) do
    local label = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    label:SetPoint("TOPLEFT", c[3], -21)
    label:SetText(c[2])
    local value = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    value:SetPoint("TOPLEFT", c[3], -34)
    value:SetWidth(c[4])
    value:SetJustifyH("LEFT")
    value:SetWordWrap(false)
    cells[c[1]] = value
  end
  frame:SetScript("OnEnter", showTooltip)
  frame:SetScript("OnLeave", GameTooltip_Hide)
  frame:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" then
      S.Reset()
      ns.Print("Session ended. The next loot starts a new one.")
    end
  end)
  -- keep the clock moving between loots
  local acc = 0
  frame:SetScript("OnUpdate", function(_, elapsed)
    acc = acc + elapsed
    if acc >= 5 then acc = 0 S.Update() end
  end)
end

function S.Update()
  if not ns.Setting("sessionShow") then
    if frame then frame:Hide() end
    return
  end
  local s = S.Current()
  if not s then
    if frame then frame:Hide() end
    return
  end
  if not frame then create() end
  local value = S.Value(s)
  cells.time:SetText(minutes(s.active))
  cells.looted:SetText(compact(value))
  if s.active >= MIN_RATE_SECONDS then
    cells.rate:SetText(compact(value / s.active * 3600))
  else
    cells.rate:SetText("|cff808080warming up|r")
  end
  frame:Show()
end
