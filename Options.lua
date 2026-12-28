-- GoldForge: Options
-- A settings page in the game's options (Esc > Options > AddOns > GoldForge, or /goldforge options).
-- Every setting here is the same GoldForgeDB.settings value the slash commands change;
-- the window's checkboxes re-read them on every refresh, so both stay in step.

local ADDON, ns = ...
local O = {}
ns.Options = O

local controls = {}
local panel

local function refreshWindow()
  if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end

local function header(parent, text, x, y)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  fs:SetText(text)
  return fs
end

-- Checkbox bound to get/set functions.
local function check(parent, label, x, y, get, set, tip)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(24, 24)
  cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  fs:SetText(label)
  cb:SetScript("OnClick", function(self)
    set(self:GetChecked() and true or false)
    refreshWindow()
  end)
  if tip then
    cb:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(label, 1, 1, 1)
      GameTooltip:AddLine(tip, nil, nil, nil, true)
      GameTooltip:Show()
    end)
    cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  cb.Sync = function() cb:SetChecked(get() and true or false) end
  controls[#controls + 1] = cb
  return cb
end

-- Number box: label on the left, value typed in, applied on Enter or when focus leaves.
-- Out-of-range input is rejected and the box goes back to the current value.
local function number(parent, label, x, y, get, set, minV, maxV, tip)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 5)
  fs:SetText(label)
  local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  eb:SetSize(56, 20)
  eb:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 190, y)
  eb:SetAutoFocus(false)
  local function apply(self)
    local n = tonumber(self:GetText())
    if n and n >= minV and n <= maxV then
      set(n)
      refreshWindow()
    else
      ns.Print(("%s: enter a number from %g to %g."):format(label, minV, maxV))
    end
    self.Sync()
  end
  eb:SetScript("OnEnterPressed", function(self) apply(self) self:ClearFocus() end)
  eb:SetScript("OnEscapePressed", function(self) self.Sync() self:ClearFocus() end)
  eb:SetScript("OnEditFocusLost", function(self)
    if tonumber(self:GetText()) ~= get() then apply(self) end
  end)
  if tip then
    eb:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(label, 1, 1, 1)
      GameTooltip:AddLine(tip, nil, nil, nil, true)
      GameTooltip:Show()
    end)
    eb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  eb.Sync = function() eb:SetText(("%g"):format(get())) eb:SetCursorPosition(0) end
  controls[#controls + 1] = eb
  return eb
end

local function button(parent, label, x, y, w, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 22)
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetText(label)
  b:SetScript("OnClick", onClick)
  return b
end

-- plain setting helpers
local function S(key) return function() return ns.Setting(key) end end
local function W(key) return function(v) ns.SetSetting(key, v) end end
local function pctGet(key) return function() return math.floor(ns.Setting(key) * 1000 + 0.5) / 10 end end
local function pctSet(key) return function(v) ns.SetSetting(key, v / 100) end end

local function build()
  panel = CreateFrame("Frame", "GoldForgeOptionsPanel")
  panel.name = "GoldForge"
  panel:Hide()

  local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText("GoldForge v" .. ns.version)
  local sub = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
  sub:SetText("by " .. ns.author .. ". Changes apply straight away; hover a setting for details.")

  local L, R = 16, 330 -- column x
  local y

  -- Left column ------------------------------------------------------
  y = -62
  header(panel, "Window", L, y)
  check(panel, "Show the how-to line on each tab", L, y - 18, S("tipsShow"), W("tipsShow"))
  check(panel, "Show the minimap button", L, y - 42,
    function() return not ns.Setting("minimapHide") end,
    function(v) ns.SetSetting("minimapHide", not v) if ns.UI.UpdateMinimapButton then ns.UI.UpdateMinimapButton() end end)
  check(panel, "Plain window style (needs /reload)", L, y - 66,
    function() return ns.Setting("frameStyle") == "plain" end,
    function(v) ns.SetSetting("frameStyle", v and "plain" or "native") ns.Print("Window style changes after /reload.") end,
    "Off: the standard game window with tabs along the bottom. On: a simpler flat window.")
  number(panel, "Background opacity, plain style (%)", L, y - 92, pctGet("opacity"),
    function(v) ns.SetSetting("opacity", v / 100) if ns.UI.ApplyOpacity then ns.UI.ApplyOpacity() end end, 20, 100)

  y = -190
  header(panel, "Prices", L, y)
  number(panel, "Auction house cut (%)", L, y - 20, pctGet("ahCut"), pctSet("ahCut"), 0, 50,
    "Taken off every sale price. The game's AH keeps 5%.")
  check(panel, "My gathered materials cost nothing", L, y - 46, S("herbsFree"), W("herbsFree"),
    "Herbs, fish and ore count as free in crafting costs if you have that gathering profession.")
  check(panel, "Show rows without prices", L, y - 70, S("showUnpriced"), W("showUnpriced"))
  check(panel, "Learn tab: only what I can learn now", L, y - 94, S("learnableOnly"), W("learnableOnly"))

  y = -318
  header(panel, "Flips", L, y)
  number(panel, "Minimum margin (%)", L, y - 20, pctGet("flipMinMargin"), pctSet("flipMinMargin"), 0, 1000,
    "Profit as a share of the vendor price.")
  number(panel, "Minimum profit per item (copper)", L, y - 46, S("flipMinProfit"), W("flipMinProfit"), 0, 10000000)
  check(panel, "Include Darkmoon Faire vendors", L, y - 72, S("darkmoon"), W("darkmoon"),
    "Darkmoon Faire vendors are only there while the Faire is in town. Also affects Learn-tab map pins.")

  -- Right column -----------------------------------------------------
  y = -62
  header(panel, "Farming rates (until you have your own)", R, y)
  number(panel, "Kills per hour", R, y - 20, S("killsPerHour"), W("killsPerHour"), 1, 1000,
    "Replaced by your measured rate after 10 minutes of looting a mob.")
  number(panel, "Fishing casts per hour", R, y - 46, S("castsPerHour"), W("castsPerHour"), 1, 2000)
  number(panel, "Gathering nodes per hour", R, y - 72, S("nodesPerHour"), W("nodesPerHour"), 1, 500)
  number(panel, "Herbs per node", R, y - 98, S("herbsPerNode"), W("herbsPerNode"), 0.1, 10)
  number(panel, "Elite kill speed (%)", R, y - 124, pctGet("eliteSpeed"), pctSet("eliteSpeed"), 5, 100,
    "Elites take longer to kill: their gold per hour uses this share of your kill rate. 33% = a third as many kills.")

  y = -216
  header(panel, "Mobs tab", R, y)
  number(panel, "Levels below yours", R, y - 20, S("mobLevelBelow"), W("mobLevelBelow"), 0, 60)
  number(panel, "Levels above yours", R, y - 46, S("mobLevelAbove"), W("mobLevelAbove"), 0, 60)
  check(panel, "Hide mobs not seen in Forever", R, y - 72, S("hideUnverified"), W("hideUnverified"),
    "Some mobs come from Classic data only and may not exist in Forever.")
  button(panel, "Show hidden mobs", R, y - 100, 150, function()
    local n = 0
    for _ in pairs(GoldForgeDB.hiddenMobs) do n = n + 1 end
    GoldForgeDB.hiddenMobs = {}
    ns.Print(n .. " hidden mob(s) shown again.")
    refreshWindow()
  end)
  local tipBtn = button(panel, "", R + 158, y - 100, 140, function(self)
    ns.SetSetting("mobTooltip", not ns.Setting("mobTooltip"))
    self.Sync()
    refreshWindow()
  end)
  tipBtn.Sync = function()
    tipBtn:SetText(ns.Setting("mobTooltip") and "Mob tooltips: On" or "Mob tooltips: Off")
  end
  tipBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Mob tooltips", 1, 1, 1)
    GameTooltip:AddLine("Hostile mobs show their value per kill and best drop when you mouse over them. Hold Shift for every drop. Click to turn on or off.", nil, nil, nil, true)
    GameTooltip:Show()
  end)
  tipBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  controls[#controls + 1] = tipBtn
  local panelBtn = button(panel, "", R + 158, y - 126, 140, function(self)
    ns.SetSetting("targetPanel", not ns.Setting("targetPanel"))
    self.Sync()
    ns.Farm.UpdateTargetPanel()
    refreshWindow()
  end)
  panelBtn.Sync = function()
    panelBtn:SetText(ns.Setting("targetPanel") and "Target panel: On" or "Target panel: Off")
  end
  panelBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Target panel", 1, 1, 1)
    GameTooltip:AddLine("A small box with your target's value per kill and drops, kept on screen through the fight. Click to turn on or off.", nil, nil, nil, true)
    GameTooltip:Show()
  end)
  panelBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  controls[#controls + 1] = panelBtn

  y = -376
  header(panel, "Farming session box", R, y)
  check(panel, "Show the session box while looting", R, y - 18, S("sessionShow"), function(v)
    ns.SetSetting("sessionShow", v)
    if GoldForgeFrame and GoldForgeFrame.syncSessionReset then GoldForgeFrame.syncSessionReset() end
    if ns.Session and ns.Session.Update then ns.Session.Update() end
  end)
  button(panel, "Reset session", R, y - 46, 150, function()
    ns.Session.Reset()
    ns.Session.Update()
    ns.Print("Farming session reset. The next loot starts a new one.")
  end)

  local function closeSettings()
    if SettingsPanel and SettingsPanel.Close then pcall(SettingsPanel.Close, SettingsPanel)
    elseif HideUIPanel and SettingsPanel then HideUIPanel(SettingsPanel) end
  end
  button(panel, "Open GoldForge", L, -440, 150, function()
    closeSettings()
    if not (GoldForgeFrame and GoldForgeFrame:IsShown()) then ns.UI.Toggle() end
  end)
  button(panel, "Open the guide", L + 160, -440, 150, function()
    closeSettings()
    if not (GoldForgeFrame and GoldForgeFrame:IsShown()) then ns.UI.Toggle() end
    ns.UI.ShowHelp(true)
  end)

  -- About
  header(panel, "About", L, -480)
  local about = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  about:SetPoint("TOPLEFT", panel, "TOPLEFT", L, -500)
  about:SetWidth(600)
  about:SetJustifyH("LEFT")
  about:SetText("GoldForge v" .. ns.version .. " by " .. ns.author .. ". Licensed under the GNU GPL v3.0.\n"
    .. "Recipe, trainer, vendor, mob, fishing and gathering data from ForeverDB.net (https://foreverdb.net), GPL v3.0. "
    .. "Prices from Auctionator.\n"
    .. "Found a problem? Turn on Lua errors with /console scriptErrors 1, then send a screenshot, your level "
    .. "and professions, and the output of /goldforge status.")

  panel:SetScript("OnShow", function()
    for _, c in ipairs(controls) do c.Sync() end
  end)

  if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    local cat = Settings.RegisterCanvasLayoutCategory(panel, "GoldForge")
    Settings.RegisterAddOnCategory(cat)
    O.category = cat
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(panel)
  end
end

function O.Open()
  if not panel then build() end
  if InCombatLockdown and InCombatLockdown() then
    ns.Print("Options can't open during combat.")
    return
  end
  if Settings and Settings.OpenToCategory and O.category then
    local id = O.category.GetID and O.category:GetID() or O.category.ID
    pcall(Settings.OpenToCategory, id)
  elseif InterfaceOptionsFrame_OpenToCategory then
    InterfaceOptionsFrame_OpenToCategory(panel)
    InterfaceOptionsFrame_OpenToCategory(panel) -- first call sometimes only opens the frame
  else
    ns.Print("This client has no options window; use /goldforge help.")
  end
end

ns.On("PLAYER_LOGIN", function()
  if not panel then build() end
end)
