local addonName, S = ...

-- Options window in the client's own style: a portrait frame with a category list on the left
-- and the settings of the selected category on the right. Open with /smuve (or /sui), from the
-- addon compartment, or from Options > AddOns > SmuveUI.

local WIDTH, HEIGHT = 780, 600
local LIST_WIDTH = 180
local ROW_GAP = 8

local frame
local pages = {}
local categoryButtons = {}
local refreshers = {}   -- functions that re-read the DB into the widgets

-- Widgets -----------------------------------------------------------------------------------------

local function AddTooltip(region, title, text)
    if not text then
        return
    end
    region:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title, 1, 1, 1)
        GameTooltip:AddLine(text, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    region:HookScript("OnLeave", GameTooltip_Hide)
end

-- A page lays its rows out top to bottom. x/width restrict a layout to one column of a
-- multi-column page (Columns below); left out, rows span the page's full content width.
local function NewLayout(page, x, width)
    return { page = page, y = -64, x = x or 20, width = width }
end

local function NextRow(layout, height)
    local row = CreateFrame("Frame", nil, layout.page)
    row:SetPoint("TOPLEFT", layout.page, "TOPLEFT", layout.x, layout.y)
    if layout.width then
        row:SetWidth(layout.width)
    else
        row:SetPoint("RIGHT", layout.page, "RIGHT", -20, 0)
    end
    row:SetHeight(height)
    layout.y = layout.y - height - ROW_GAP
    return row
end

-- Splits the page, from the current row down, into "count" independent side-by-side layouts
-- (each with its own y cursor), for content that doesn't need the full page width. Call
-- JoinColumns once they're built so layout.y reflects whichever column ran longest - the page's
-- own height is set from layout.y once the category's build function returns.
local COLUMN_GAP = 30
local function Columns(layout, count)
    local contentWidth = layout.page:GetWidth() - layout.x - 20
    local columnWidth = (contentWidth - COLUMN_GAP * (count - 1)) / count
    local columns = {}
    for i = 1, count do
        local column = NewLayout(layout.page, layout.x + (i - 1) * (columnWidth + COLUMN_GAP), columnWidth)
        column.y = layout.y
        columns[i] = column
    end
    return columns
end

local function JoinColumns(layout, columns)
    for _, column in ipairs(columns) do
        layout.y = math.min(layout.y, column.y)
    end
end

local function Header(layout, text)
    layout.y = layout.y - 6
    local row = NextRow(layout, 22)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    label:SetPoint("LEFT")
    label:SetText(text)
    return row
end

local function Note(layout, text)
    local row = NextRow(layout, 28)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    label:SetPoint("TOPLEFT", 4, 0)
    label:SetPoint("RIGHT")
    label:SetJustifyH("LEFT")
    label:SetText(text)
    return row, label
end

-- A checkbox in a row; x is its distance from the row's left edge.
local function AddCheckbox(row, x, text, tooltip, get, set)
    local check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    check:SetSize(26, 26)
    check:SetPoint("LEFT", row, "LEFT", x, 0)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", check, "RIGHT", 4, 1)
    label:SetText(text)
    -- Blizzard's template brings its own (empty) label; ours is used instead.
    if check.Text then
        check.Text:SetText("")
    end
    check:SetScript("OnClick", function(self)
        PlaySound(self:GetChecked() and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
        set(self:GetChecked() and true or false)
    end)
    AddTooltip(check, text, tooltip)
    local function refresh()
        check:SetChecked(get() and true or false)
    end
    refresh()
    table.insert(refreshers, refresh)
    return check, label
end

local function Checkbox(layout, text, tooltip, get, set)
    local row = NextRow(layout, 26)
    row.check, row.label = AddCheckbox(row, 0, text, tooltip, get, set)
    return row
end

-- A second checkbox in the right-hand column of an existing checkbox row.
local SECOND_COLUMN = 290
local function CheckboxRight(row, text, tooltip, get, set)
    row.rightCheck, row.rightLabel = AddCheckbox(row, SECOND_COLUMN, text, tooltip, get, set)
    return row
end

-- Slider with the value to its right; the value can be clicked and typed in.
local function Slider(layout, text, tooltip, min, max, step, get, set, suffix)
    local row = NextRow(layout, 30)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", 4, 0)
    label:SetWidth(200)
    label:SetJustifyH("LEFT")
    label:SetText(text)

    local slider = CreateFrame("Frame", nil, row, "MinimalSliderWithSteppersTemplate")
    slider:SetPoint("LEFT", label, "RIGHT", 10, 0)
    slider:SetSize(250, 20)

    local input = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
    input:SetSize(46, 20)
    input:SetPoint("LEFT", slider, "RIGHT", 14, 0)
    input:SetAutoFocus(false)
    input:SetJustifyH("CENTER")
    input:SetMaxLetters(5)

    local suffixLabel = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    suffixLabel:SetPoint("LEFT", input, "RIGHT", 4, 0)
    suffixLabel:SetText(suffix or "")

    -- Decimal places of the step (0.05 -> 2), for clean values and display.
    local decimals = step < 1 and math.max(0, math.ceil(-math.log10(step) - 1e-9)) or 0

    local function Snap(value)
        value = math.floor((value - min) / step + 0.5) * step + min
        value = tonumber(string.format("%." .. decimals .. "f", value))
        return math.max(min, math.min(max, value))
    end

    local updating = false
    local function Show(value)
        input:SetText(decimals > 0 and string.format("%." .. decimals .. "f", value) or tostring(value))
        input:SetCursorPosition(0)
    end

    slider:Init(get(), min, max, (max - min) / step, {})
    slider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
        value = Snap(value)
        Show(value)
        if not updating and value ~= get() then
            set(value)
        end
    end, row)

    local function Commit()
        local value = tonumber(input:GetText())
        if value then
            value = Snap(value)
            slider:SetValue(value)
            if value ~= get() then
                set(value)
            end
        end
        Show(get())
        input:ClearFocus()
    end
    input:SetScript("OnEnterPressed", Commit)
    input:SetScript("OnEditFocusLost", Commit)
    input:SetScript("OnEscapePressed", function(self)
        Show(get())
        self:ClearFocus()
    end)

    AddTooltip(slider, text, tooltip)
    local function refresh()
        updating = true
        slider:SetValue(get())
        updating = false
        Show(get())
    end
    refresh()
    table.insert(refreshers, refresh)
    return row
end

-- options: list of { value, text }
local function Dropdown(layout, text, tooltip, getOptions, get, set)
    local row = NextRow(layout, 30)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", 4, 0)
    -- The default 200+250 is sized for a full-width row; inside a narrower column (Columns()) it
    -- ran past the column's own right edge instead of the panel's. Scaled down to fit
    -- layout.width when the row has one.
    local labelWidth, dropdownWidth = 200, 250
    if layout.width then
        local available = layout.width - 4 - 10
        labelWidth = math.min(labelWidth, math.floor(available * 0.4))
        dropdownWidth = math.max(100, available - labelWidth)
    end
    label:SetWidth(labelWidth)
    label:SetJustifyH("LEFT")
    label:SetText(text)

    local dropdown = CreateFrame("DropdownButton", nil, row, "WowStyle1DropdownTemplate")
    dropdown:SetPoint("LEFT", label, "RIGHT", 10, 0)
    dropdown:SetWidth(dropdownWidth)
    dropdown:SetupMenu(function(_, root)
        root:SetScrollMode(400)
        for _, option in ipairs(getOptions()) do
            root:CreateRadio(option.text, function() return get() == option.value end, function()
                set(option.value)
            end, option.value)
        end
    end)
    AddTooltip(dropdown, text, tooltip)
    table.insert(refreshers, function()
        dropdown:GenerateMenu()
    end)
    return row
end

local function Button(layout, text, tooltip, onClick)
    local row = NextRow(layout, 26)
    local button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    button:SetText(text)
    local width = math.max(160, button:GetFontString():GetStringWidth() + 30)
    if layout.width then
        width = math.min(width, layout.width - 4)
    end
    button:SetSize(width, 24)
    button:SetPoint("LEFT", 2, 0)
    button:SetScript("OnClick", onClick)
    AddTooltip(button, text, tooltip)
    return row, button
end

-- A second button in the right-hand column of an existing button row.
local function ButtonRight(row, text, tooltip, onClick)
    local button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    button:SetText(text)
    button:SetSize(math.max(160, button:GetFontString():GetStringWidth() + 30), 24)
    button:SetPoint("LEFT", SECOND_COLUMN, 0)
    button:SetScript("OnClick", onClick)
    AddTooltip(button, text, tooltip)
    return button
end

-- The widgets above have no disabled state of their own, so the whole row is dimmed and a frame
-- laid over it swallows the mouse instead. reason is that frame's tooltip.
local function SetRowEnabled(row, enabled, reason)
    row:SetAlpha(enabled and 1 or 0.4)
    if not enabled and not row.blocker then
        row.blocker = CreateFrame("Frame", nil, row)
        row.blocker:SetAllPoints(row)
        row.blocker:SetFrameLevel(row:GetFrameLevel() + 20)
        row.blocker:EnableMouse(true)
        AddTooltip(row.blocker, "Not available", reason)
    end
    if row.blocker then
        row.blocker:SetShown(not enabled)
    end
end

-- A button that captures the next key or mouse button pressed and stores it as a WoW binding
-- string (e.g. "F", "SHIFT-F", "BUTTON4"); right-click clears it. Left/right mouse clicks can't
-- be captured (the first is how you start/stop listening; both are reserved game-wide anyway).
local function KeyBind(layout, text, tooltip, get, set)
    local row = NextRow(layout, 26)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", 4, 0)
    label:SetWidth(200)
    label:SetJustifyH("LEFT")
    label:SetText(text)

    local button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    button:SetSize(150, 22)
    button:SetPoint("LEFT", label, "RIGHT", 10, 0)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    AddTooltip(button, text, tooltip)

    local listening = false

    local function Refresh()
        local key = get()
        if listening then
            button:SetText("Press a key...")
        elseif key then
            local ok, bindingText = pcall(GetBindingText, key)
            button:SetText(ok and bindingText ~= "" and bindingText or key)
        else
            button:SetText("Not bound")
        end
    end

    local function StopListening()
        listening = false
        button:EnableKeyboard(false)
        button:SetScript("OnKeyDown", nil)
        button:SetScript("OnMouseWheel", nil)
        Refresh()
    end

    local function Capture(key)
        set(key)
        StopListening()
    end

    local MODIFIER_KEYS = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true }

    local function WithModifiers(key)
        local parts = {}
        if IsAltKeyDown() then table.insert(parts, "ALT") end
        if IsControlKeyDown() then table.insert(parts, "CTRL") end
        if IsShiftKeyDown() then table.insert(parts, "SHIFT") end
        table.insert(parts, key)
        return table.concat(parts, "-")
    end

    local function StartListening()
        listening = true
        Refresh()
        button:EnableKeyboard(true)
        button:SetScript("OnKeyDown", function(_, key)
            if key == "ESCAPE" then
                StopListening()
            elseif not MODIFIER_KEYS[key] then
                Capture(WithModifiers(key))
            end
        end)
        button:SetScript("OnMouseWheel", function(_, delta)
            Capture(WithModifiers(delta > 0 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN"))
        end)
    end

    button:SetScript("OnClick", function(_, mouseButton)
        if listening then
            return
        elseif mouseButton == "RightButton" then
            Capture(nil)
        else
            StartListening()
        end
    end)

    Refresh()
    table.insert(refreshers, Refresh)
    return row, button
end

-- Setting accessors -------------------------------------------------------------------------------

-- module: a module name, a list of them, or nil to refresh nothing.
local function Setting(section, key, module)
    return function()
        return S.db[section][key]
    end, function(value)
        S.db[section][key] = value
        if type(module) == "table" then
            for _, name in ipairs(module) do
                S:Refresh(name)
            end
        elseif module then
            S:Refresh(module)
        end
    end
end

-- Pages -------------------------------------------------------------------------------------------

local CATEGORIES = {}

StaticPopupDialogs["SMUVEUI_FONT_RELOAD"] = {
    text = "SmuveUI: reload the interface now to apply the font change?",
    button1 = RELOADUI or "Reload",
    button2 = LATER or "Later",
    OnAccept = function()
        ReloadUI()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["SMUVEUI_AURA_RELOAD"] = {
    text = "SmuveUI: reload the interface now to apply the aura style change?",
    button1 = RELOADUI or "Reload",
    button2 = LATER or "Later",
    OnAccept = function()
        ReloadUI()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

CATEGORIES[1] = { key = "appearance", title = "Appearance", build = function(layout)
    Header(layout, "Dark Mode")
    local getColorMode, setColorMode = Setting("appearance", "colorMode", { "DarkMode", "Minimap" })
    Dropdown(layout, "Color mode",
        "How the default UI's borders, frames, windows, minimap and menus are tinted. Textures stay the client's own either way. Dark mode and Class color mode are mutually exclusive.",
        function()
            return {
                { value = "off", text = "Off" },
                { value = "dark", text = "Dark mode" },
                { value = "class", text = "Class color mode" },
            }
        end, getColorMode, setColorMode)
    local getDarkness, setDarkness = Setting("appearance", "darkness", "DarkMode")
    Slider(layout, "Darkness (Dark mode)", "How dark the tinted textures get in Dark mode. 90% leaves them at a tenth of their brightness.",
        50, 100, 1, getDarkness, setDarkness, "%")
    local getClassIntensity, setClassIntensity = Setting("appearance", "classColorIntensity", "DarkMode")
    Slider(layout, "Intensity (Class color mode)",
        "How much of your class color blends into the same dark tint Darkness controls above. 0% looks identical to Dark mode; 100% is your full, true class color.",
        50, 100, 1, getClassIntensity, setClassIntensity, "%")

    Header(layout, "Fonts")
    local getFont, setFont = Setting("appearance", "font", "Fonts")
    Dropdown(layout, "Global font", "The font used across the whole interface.", function()
        local options = { { value = "DEFAULT", text = "Default (client font)" } }
        for _, font in ipairs(S.modules.Fonts:GetFontList()) do
            table.insert(options, { value = font.path, text = font.name })
        end
        return options
    end, getFont, function(value)
        setFont(value)
        StaticPopup_Show("SMUVEUI_FONT_RELOAD")
    end)

    local getBarTexture, setBarTexture = Setting("appearance", "barTexture", "BarTextures")
    Dropdown(layout, "Bar Texture",
        "The statusbar texture used for health and resource bars on the player, target, party, raid and nameplate frames.",
        function()
            local options = { { value = "DEFAULT", text = "Default (client texture)" } }
            for _, texture in ipairs(S.modules.BarTextures:GetTextureList()) do
                table.insert(options, { value = texture.name, text = texture.name })
            end
            return options
        end, getBarTexture, setBarTexture)
end }

CATEGORIES[2] = { key = "qol", title = "QoL", build = function(layout)
    Note(layout, "Quality-of-life odds and ends, grouped by topic in the categories below.")
end }

CATEGORIES[3] = { key = "qol_loot_vendors", title = "Loot & Vendors", indent = true, build = function(layout)
    local columns = Columns(layout, 2)
    local left, right = columns[1], columns[2]

    Header(left, "Loot")
    Checkbox(left, "Faster loot",
        "With auto loot on, takes every item the moment the loot window opens.",
        Setting("qol", "fastLoot"))
    Checkbox(left, "Loot roll tracker",
        "Need/Greed/Pass show how many players chose them; hover a button to see who.",
        Setting("qol", "lootRolls", "LootRoll"))
    Checkbox(left, "Keep roll window open until everyone's chosen",
        "After you rolled, the window stays up until everyone has chosen instead of closing right away. Needs the tracker above.",
        Setting("qol", "lootRollLinger", "LootRoll"))
    Checkbox(left, "Unlock loot roll window",
        "Edit Mode doesn't offer this window, so it's moved by dragging it directly while this is checked. Always off after a reload.",
        Setting("qol", "lootRollUnlocked", "LootRoll"))
    if S.IsAddOnLoaded("BetterGroupLoot") then
        Note(left, "BetterGroupLoot is loaded and replaces the roll frames, so the tracker is inactive.")
    end
    Checkbox(left, "Auto open clams",
        "Opens any clam sitting in your bags on its own, the moment it shows up - no other container (lockboxes, wrapped gifts, ...) is ever touched. Never acts while you're in combat.",
        Setting("qol", "autoOpenClams"))

    Header(right, "Vendors")
    Checkbox(right, "Auto sell junk",
        "Sells every poor-quality (gray) item in your bags the moment a vendor window opens, instead of needing the vendor's own sell-junk button.",
        Setting("qol", "autoSellJunk"))
    Checkbox(right, "Auto repair all gear",
        "Repairs all your equipped gear the moment a vendor that offers repairs opens, using guild bank funds first if you're authorized to withdraw enough to cover it.",
        Setting("qol", "autoRepair"))

    JoinColumns(layout, columns)
end }

CATEGORIES[4] = { key = "qol_quests", title = "Quests", indent = true, build = function(layout)
    Header(layout, "Quests")
    Checkbox(layout, "Hide objective tracker with a quest guide",
        "Completely hides the default objective tracker while RestedXP, Journey or Polestar is loaded. Without one of them the tracker stays.",
        Setting("qol", "hideObjectiveTracker", "ObjectiveTracker"))
    local guide = S.modules.ObjectiveTracker:GetDetected()
    Note(layout, guide and ("Detected quest guide: |cffffffff" .. guide .. "|r")
        or "No quest guide detected, so the tracker stays visible.")
    Checkbox(layout, "Always show quest loot sparkle",
        "The glowing outline on quest items normally only shows with the right graphics option or interact key held. This keeps it on all the time.",
        Setting("qol", "questSparkle", "QuestSparkle"))
    Checkbox(layout, "Group objective tracker quests by zone",
        "Adds a zone header row above each group of tracked quests in the default objective tracker, instead of one flat list.",
        Setting("qol", "groupQuestsByZone", "ObjectiveTrackerZones"))
    if not S.modules.ObjectiveTrackerZones:IsSupported() then
        Note(layout, "This client doesn't offer the tracker internals this needs, so it's inactive.")
    end
end }

CATEGORIES[5] = { key = "qol_fishing", title = "Fishing", indent = true, build = function(layout)
    Header(layout, "Fishing")
    Checkbox(layout, "Easy fishing",
        "While a fishing rod is in your main hand: one key casts and reels in your line without clicking the bobber, and the bite splash plays louder. Both turn off the moment the rod comes off.",
        Setting("qol", "easyFishing", "EasyFishing"))
    KeyBind(layout, "Fishing key",
        "The key that casts your line, then reels in the catch once it's ready. Right-click this button to unbind it.",
        function() return S.db.qol.easyFishingKey end,
        function(value) S.db.qol.easyFishingKey = value; S:Refresh("EasyFishing") end)
    Note(layout, "Safe to reuse a key you already have bound elsewhere (e.g. F) - this only overrides it while a fishing rod is equipped, so your other binding keeps working everywhere else.")
    local getBoost, setBoost = Setting("qol", "easyFishingBoost", "EasyFishing")
    Slider(layout, "Splash volume boost",
        "How many times louder Sound Effects play while a bobber is active. Applies to the next cast.",
        1, 5, 0.5, getBoost, setBoost, "x")
end }

CATEGORIES[6] = { key = "qol_combat", title = "Combat", indent = true, build = function(layout)
    Header(layout, "Combat")
    Checkbox(layout, "Combat indicator",
        "Flashes +COMBAT in red when you enter combat, -COMBAT in green when you leave, centered on screen.",
        Setting("qol", "combatIndicator", "CombatIndicator"))

    Header(layout, "Damage Meter")
    Checkbox(layout, "Match window size",
        "A second or third damage meter window (opened from the damage meter's own UI) starts at the same size as the first, instead of the client's default.",
        Setting("qol", "matchDamageMeterSize", "DamageMeter"))
end }

CATEGORIES[7] = { key = "qol_character", title = "Character", indent = true, build = function(layout)
    Header(layout, "Character")
    Checkbox(layout, "Item rarity borders and enchants",
        "Character frame items get a border in their rarity color and a short note of their enchant, or \"Missing\".",
        Setting("qol", "characterInfo", "Character"))
    Checkbox(layout, "Item level on equipped items",
        "Shows each equipped item's level in its bottom corner, in its rarity color.",
        Setting("qol", "itemLevel", "Character"))
    Checkbox(layout, "Skip typing \"DELETE\" for valuable items",
        "Deleting a rare quality item or better normally requires typing \"DELETE\" into the confirmation popup before you can confirm. With this on, a plain click on Confirm is enough.",
        Setting("qol", "skipDeleteConfirmText", "ItemDelete"))
end }

CATEGORIES[8] = { key = "qol_chat_social", title = "Chat & Social", indent = true, build = function(layout)
    local columns = Columns(layout, 2)
    local left, right = columns[1], columns[2]

    Header(left, "Chat")
    local chatAvailable = S.modules.Chat:IsAvailable()
    local syncRow = Checkbox(left, "Share chat tabs across characters",
        "Chat tabs, their channels, message types, colors and font size are stored for your whole account and set up on every character you log in with.",
        Setting("qol", "chatSync"))
    local urlRow = Checkbox(left, "Copyable links in chat",
        "Web addresses in chat become clickable; clicking one opens a box to copy it from.",
        Setting("qol", "chatUrls"))
    local historyRow = Checkbox(left, "Chat history",
        "The last 200 lines of each chat window (not the combat log) are kept across reloads and relogs, and shown again under a divider.",
        Setting("qol", "chatHistory", "Chat"))
    local outlineRow = Checkbox(left, "Outline",
        "Outlines the text in every chat window.",
        Setting("qol", "chatOutline", "Chat"))
    Checkbox(left, "Arrow keys in chat",
        "Lets the arrow keys move the text cursor and cycle through previously sent lines while typing in chat, without needing to hold Alt.",
        Setting("qol", "chatArrowKeys", "Chat"))
    Checkbox(left, "Sound on whisper",
        "Plays a sound whenever you receive a whisper.",
        Setting("qol", "whisperSound", "WhisperSound"))
    Dropdown(left, "Whisper sound",
        "Which sound plays.",
        function() return S.modules.WhisperSound.SOUNDS end,
        function() return S.db.qol.whisperSoundKit end,
        function(value) S.db.qol.whisperSoundKit = value end)
    local _, saveButton = Button(left, "Share this chat now",
        "Stores the current chat tabs as the shared layout right away, instead of at logout.",
        function()
            S.modules.Chat:SaveNow()
            S.Print("Chat layout saved for all characters.")
        end)
    if not chatAvailable then
        syncRow.check:Disable()
        urlRow.check:Disable()
        historyRow.check:Disable()
        outlineRow.check:Disable()
        saveButton:Disable()
        Note(left, "Chattynator is loaded and already shares its tabs and links URLs, so these are inactive.")
    end

    Header(right, "Social")
    Checkbox(right, "Color friend rows by faction",
        "Tints each Battle.net friend's row in the friends list blue for Alliance, red for Horde, based on the faction of their currently played character. Friends with no character data (offline, or playing something else) are left as-is.",
        Setting("qol", "friendFactionColors", "FriendsList"))
    Checkbox(right, "Show friends' game mode",
        "Adds the game mode a Battle.net friend is playing on, such as [PvP] or [Normal], after their zone in the friends list. Only shown for friends currently in WoW Forever.",
        Setting("qol", "friendGameMode", "FriendsList"))

    JoinColumns(layout, columns)
end }

CATEGORIES[9] = { key = "qol_tooltip", title = "Tooltip", indent = true, build = function(layout)
    Header(layout, "Tooltip")
    Note(layout, "Hides pieces of a unit's tooltip. For the tooltip's look (dark mode, class colored names), see the separate Tooltip page.")
    Checkbox(layout, "Guild name",
        "The guild (and rank) line on a player's tooltip.",
        Setting("qol", "tooltipGuild"))
    Checkbox(layout, "Level and race",
        "The level and race line.",
        Setting("qol", "tooltipLevelLine"))
    Checkbox(layout, "Class / creature type",
        "A player's class, or an NPC's creature type (Beast, Humanoid, ...).",
        Setting("qol", "tooltipClass"))
    Checkbox(layout, "Faction",
        "The \"Alliance\"/\"Horde\" line on a player's tooltip.",
        Setting("qol", "tooltipFaction"))
    Checkbox(layout, "Threat percentage",
        "The threat percentage line shown on an enemy you're in combat with.",
        Setting("qol", "tooltipThreat"))
    Checkbox(layout, "Recent allies",
        "The \"Recent Allies\" line shown on a player you've recently been grouped with.",
        Setting("qol", "tooltipRecentAllies"))
    Checkbox(layout, "NPC classification",
        "The \"(Elite)\"/\"(Rare)\"/\"(Rare Elite)\"/\"(Boss)\" tag after an NPC's level.",
        Setting("qol", "tooltipClassification"))
end }

CATEGORIES[10] = { key = "actionbars", title = "Action Bars", build = function(layout)
    Header(layout, "Action Bars")
    Checkbox(layout, "Range indicator",
        "Colors the whole button icon: red when out of range, blue when you lack the mana, gray when unusable.",
        Setting("actionbars", "rangeIndicator", "ActionBars"))

    Header(layout, "Experience & Reputation Bar")
    Slider(layout, "Scale", "Scale of the experience and reputation bars above the action bars (1 = normal size).",
        0.5, 2, 0.05, Setting("actionbars", "xpScale", "StatusBars"))
    Checkbox(layout, "Rested XP in bar text",
        "Adds \"Rested +XX%\" to the experience bar's own mouseover text, at its right edge.",
        Setting("actionbars", "showRestedXPPercent", "RestedXPBarLabel"))

    Header(layout, "Visibility")
    Note(layout, "Hidden bars are invisible and click-through, but their key bindings still work. All bars show while you drag a spell or are in Edit Mode.")
    local module = S.modules.BarVisibility
    for _, bar in ipairs(module.BARS) do
        Dropdown(layout, bar.label, "Show " .. bar.label:lower() .. " always, only when the mouse is over it, or never.",
            function()
                return module.MODES
            end,
            function()
                return S.db.actionbars.visibility[bar.key] or "show"
            end,
            function(value)
                S.db.actionbars.visibility[bar.key] = value ~= "show" and value or nil
                S:Refresh("BarVisibility")
            end)
    end
end }

-- Aura settings for the target or focus frame (each has its own).
local function AuraSettings(layout, unit, label)
    local function UA(key)
        return function()
            return S.db.unitAuras[unit][key]
        end, function(value)
            S.db.unitAuras[unit][key] = value
            S:Refresh("UnitAuras")
        end
    end
    Header(layout, "Auras")
    if not S.modules.UnitAuras:IsSupported() then
        Note(layout, "This client doesn't offer the aura containers these auras need, so they are inactive.")
    end
    local enableRow = Checkbox(layout, "Enable", "Replaces the auras of the " .. label .. " frame with adjustable ones. Turning it off needs a /reload.", UA("enabled"))
    if unit == "target" then
        CheckboxRight(enableRow, "Test mode", "Shows sample icons below the target frame, to check sizes and offsets. Works even while disabled. Always off after a reload.", UA("testMode"))
    end
    Checkbox(layout, "Show duration", "Shows the remaining time at the bottom of each aura icon, like on your own auras.", UA("showDuration"))
    Checkbox(layout, "Glow on purgeable buffs", "Buffs you can remove (Purge, Dispel Magic, Tranquilizing Shot, ...) on an enemy " .. label .. " get a glowing border.", UA("purgeGlow"))
    Slider(layout, "Aura duration size", "Text size of the remaining time and the stack count (top right).", 6, 20, 1, UA("durationSize"))

    Header(layout, "Buffs (below the frame)")
    Slider(layout, "Icon size", "Size of the buff icons.", 10, 40, 1, UA("buffSize"))
    Slider(layout, "Icons per row", "After this many buffs a new row starts below.", 1, 16, 1, UA("buffPerRow"))
    Slider(layout, "Rows", "How many buff rows there can be.", 1, 6, 1, UA("buffRows"))

    Header(layout, "Debuffs (below the buffs)")
    Checkbox(layout, "Color borders by type",
        "Debuff icons get a border colored by dispel type (Magic, Curse, Disease, Poison). Off shows the plain black border every icon otherwise has. Shared between the target and focus frames.",
        Setting("appearance", "debuffTypeColorsUnitFrames", "UnitAuras"))
    Slider(layout, "Icon size", "Size of the debuff icons.", 10, 40, 1, UA("debuffSize"))
    Slider(layout, "Icons per row", "After this many debuffs a new row starts below.", 1, 16, 1, UA("debuffPerRow"))
    Slider(layout, "Rows", "How many debuff rows there can be.", 1, 6, 1, UA("debuffRows"))
end

CATEGORIES[11] = { key = "unitframes", title = "Unit Frames", build = function(layout)
    Header(layout, "Unit Frames")
    Checkbox(layout, "Class colored health bars",
        "Player, target, focus, target of target and nameplate health bars use the class color of players. NPCs keep their usual colors.",
        Setting("appearance", "classColors", { "UnitFrames", "Nameplates" }))
    Checkbox(layout, "Reaction colored health bars",
        "Health bars of units that aren't shown in a class color are red (hostile), yellow (neutral) or green (friendly). Class colors come first.",
        Setting("appearance", "reactionColors", { "UnitFrames", "Nameplates" }))
    Checkbox(layout, "Class colored names",
        "Player names on the player, target, focus and target of target frames are shown in their class color.",
        Setting("appearance", "classColorNames", "UnitFrames"))
    Checkbox(layout, "Hide name glow",
        "The reaction colored band behind the name on the target and focus frames is hidden.",
        Setting("appearance", "hideNameGlow", "UnitFrames"))
    Checkbox(layout, "Hide resource bar flash",
        "The white flash on your own mana or resource bar whenever you spend or gain some is hidden. The preview of what a spell will cost stays.",
        Setting("appearance", "hideResourceFlash", "UnitFrames"))

    Header(layout, "Big Debuffs (Experimental, WIP)")
    if not S.modules.BigDebuffs:IsSupported() then
        Note(layout, "This client doesn't offer the aura containers this needs, so it's inactive.")
    end
    Note(layout, "Experimental and still a work in progress: some important buffs (movement immunities, etc.) are a short, hand-picked list rather than a complete one, and may be missing ones you'd expect.")
    Note(layout, "Shows the unit's current crowd control debuff, or - with none - an important buff (a big defensive, an externally applied one, or another important buff) as one big icon filling its portrait.")
    local enableRow = Checkbox(layout, "Player frame", "Shows the big icon over the player frame's portrait.",
        function() return S.db.bigDebuffs.player.enabled end,
        function(value)
            S.db.bigDebuffs.player.enabled = value
            S:Refresh("BigDebuffs")
        end)
    CheckboxRight(enableRow, "Target frame", "Shows the big icon over the target frame's portrait.",
        function() return S.db.bigDebuffs.target.enabled end,
        function(value)
            S.db.bigDebuffs.target.enabled = value
            S:Refresh("BigDebuffs")
        end)
    local durationRow = Checkbox(layout, "Show duration", "Shows the remaining time centered over the icon, in the same format as your own auras.",
        Setting("bigDebuffs", "showDuration", "BigDebuffs"))
    CheckboxRight(durationRow, "Test mode", "Shows a sample icon over both portraits, to check sizing. Always off after a reload.",
        Setting("bigDebuffs", "testMode", "BigDebuffs"))
    Slider(layout, "Duration size", "Text size of the remaining time.", 6, 30, 1, Setting("bigDebuffs", "durationSize", "BigDebuffs"))
end }

CATEGORIES[12] = { key = "player", title = "Player", indent = true, build = function(layout)
    Header(layout, "Auras")
    if not S.modules.Auras:IsSupported() then
        Note(layout, "This client doesn't offer the aura containers the Smuve style needs, so only the Dark style is available.")
    end
    Checkbox(layout, "Enable", "Styles your buffs and debuffs in the style chosen below. Needs a /reload to take full effect.",
        Setting("appearance", "auraEnabled", "Auras"))

    -- Follows the saved style right away, even though the auras themselves only switch on reload.
    local smuveRows = {}
    local function UpdateAuraRows()
        for _, row in ipairs(smuveRows) do
            SetRowEnabled(row, S.db.appearance.auraMode == "smuve", "Only applies to the Smuve style.")
        end
    end
    local function GetAuraMode()
        return S.db.appearance.auraMode == "smuve" and "smuve" or "dark"
    end
    Dropdown(layout, "Style",
        "Smuve replaces your buffs and debuffs with SmuveUI's own adjustable bars. Dark keeps the default buffs and debuffs exactly as they are - position, timers and stacks included - and only adds a dark border with a thin inner shadow to each icon shows the remaining time in white and outlines the texts. Changing this needs a reload.",
        function()
            return {
                { value = "dark", text = "Dark" },
                { value = "smuve", text = "Smuve" },
            }
        end, GetAuraMode, function(value)
            if value == GetAuraMode() then
                return
            end
            S.db.appearance.auraMode = value
            UpdateAuraRows()
            StaticPopup_Show("SMUVEUI_AURA_RELOAD")
        end)

    table.insert(smuveRows, Slider(layout, "Aura duration size", "Text size of the remaining time and the stack count (top right) on your buffs and debuffs.",
        6, 20, 1, Setting("appearance", "auraDurationSize", "Auras")))
    table.insert(smuveRows, Checkbox(layout, "Unlock aura bars",
        "Edit Mode doesn't offer this (both are drawn independently of the client's own BuffFrame/DebuffFrame), so each is moved by dragging it directly while this is checked. Always off after a reload.",
        Setting("appearance", "auraBarsUnlocked", "Auras")))
    local resetRow = Button(layout, "Reset buffs position", "Moves the buffs bar back to its default position.",
        function() S.modules.Auras:ResetPosition("buffs") end)
    ButtonRight(resetRow, "Reset debuffs position", "Moves the debuffs bar back to its default position.",
        function() S.modules.Auras:ResetPosition("debuffs") end)
    table.insert(smuveRows, resetRow)
    table.insert(smuveRows, Slider(layout, "Buffs scale", "Size of your buff icons.", 0.5, 2, 0.05, Setting("appearance", "auraBuffsScale", "Auras")))
    table.insert(smuveRows, Slider(layout, "Debuffs scale", "Size of your debuff icons.", 0.5, 2, 0.05, Setting("appearance", "auraDebuffsScale", "Auras")))
    table.insert(smuveRows, Slider(layout, "Buffs per row", "How many buff icons before a new row starts.", 1, 20, 1, Setting("appearance", "auraBuffsPerRow", "Auras")))
    table.insert(smuveRows, Slider(layout, "Debuffs per row", "How many debuff icons before a new row starts.", 1, 20, 1, Setting("appearance", "auraDebuffsPerRow", "Auras")))
    UpdateAuraRows()
    table.insert(refreshers, UpdateAuraRows)
end }

CATEGORIES[13] = { key = "target", title = "Target", indent = true, build = function(layout)
    AuraSettings(layout, "target", "target")
end }

CATEGORIES[14] = { key = "focus", title = "Focus", indent = true, build = function(layout)
    AuraSettings(layout, "focus", "focus")
end }

CATEGORIES[15] = { key = "tooltip", title = "Tooltip", build = function(layout)
    Header(layout, "Tooltip")
    Checkbox(layout, "Dark tooltips",
        "Tooltips get a near black background and a darkened border.",
        Setting("tooltip", "dark", "Tooltip"))
    Checkbox(layout, "Class colored names",
        "Player names in unit tooltips are shown in their class color.",
        Setting("tooltip", "classColorNames"))
    Checkbox(layout, "Class colored class",
        "The class in a player's level line (e.g. \"Shaman\") is shown in its class color.",
        Setting("tooltip", "classColorClass"))
end }

CATEGORIES[16] = { key = "nameplates", title = "Nameplates", build = function(layout)
    local function NP(key)
        return Setting("nameplates", key, "Nameplates")
    end
    Header(layout, "Friendly Nameplates")
    Checkbox(layout, "Name only mode", "Hides the health bar, cast bar and buffs/debuffs on friendly nameplates, leaving just the name.", NP("friendlyNameOnly"))
    Checkbox(layout, "Class colored", "Friendly nameplate names are shown in their class color (players only).", NP("friendlyClassColor"))
    Checkbox(layout, "Hide pets/totems", "Hides nameplates for friendly players' pets and totems (e.g. a hunter's pet).", NP("hideFriendlyPets"))

    Header(layout, "Enemy Nameplates")
    if not S.modules.Nameplates:IsSupported() then
        Note(layout, "This client doesn't offer the aura containers these nameplates need, so they are inactive.")
    end
    local enableRow = Checkbox(layout, "Advanced aura separation", "Crowd control right of the bar, important buffs left of it, your debuffs and the remaining buffs in rows above it.", NP("enabled"))
    CheckboxRight(enableRow, "Test mode", "Shows sample icons on every visible nameplate, to check sizes and offsets. Always off after a reload.", NP("testMode"))
    Checkbox(layout, "Only my debuffs", "The debuff row shows only debuffs you applied. Crowd control is always shown.", NP("onlyMyDebuffs"))
    Checkbox(layout, "Show buffs", "The \"remaining buffs\" row above the debuffs. Important buffs and crowd control are unaffected.", NP("showBuffs"))
    Checkbox(layout, "Glow on purgeable buffs", "Buffs you can remove (Purge, Dispel Magic, Tranquilizing Shot, ...) on enemy nameplates get a glowing border.", NP("purgeGlow"))
    Checkbox(layout, "Aggro tint (Experimental)", "A hostile mob's health bar turns light blue to mean \"you're fine\": as Tank, while you securely hold its aggro; as Healer or Damage, while your threat is genuinely low. Warns a bit early too - switches back before the mob actually turns, once your threat on it crosses the danger line. For Healer/Damage, this only shows while someone else (a group, or your own pet) could be holding the mob instead of you - solo with neither, you're always the only possible target, so there's nothing to signal. Helps with aggro management. Works even with reaction colors off, and never overrides a tapped/dead/offline mob's grey bar. Inside a dungeon or raid, WoW itself hides the threat info this needs for stretches of a fight - when that happens, the nameplate just holds its last known color until the info is available again, rather than guessing. Marked experimental: threat data on this client can behave in surprising ways, so treat the tint as a helpful hint rather than a guarantee.", NP("aggroTint"))
    Checkbox(layout, "Align centered", "The debuff and buff rows above the bar grow from the center to both sides, instead of from the left.", NP("centerAuras"))
    Slider(layout, "Aura spacing", "Space between all aura icons.", 0, 12, 1, NP("spacing"))

    Header(layout, "Size (all nameplates)")
    Slider(layout, "Nameplate scale", "Size of every nameplate, its aura icons included.", 0.5, 2, 0.05, NP("scale"))
    Slider(layout, "Nameplate width", "Width of every nameplate and its health bar. Can't change in combat.", 60, 300, 1,
        function() return S.modules.Nameplates:GetWidth() end,
        function(value)
            S.db.nameplates.width = value
            S.modules.Nameplates:ApplyWidth()
        end)
    Slider(layout, "Health bar height", "Height of the health bar on every nameplate.", 4, 40, 1,
        function() return S.modules.Nameplates:GetBarHeight() end,
        function(value)
            S.db.nameplates.barHeight = value
            S:Refresh("Nameplates")
        end)

    Header(layout, "Cast Bar (enemy nameplates)")
    Slider(layout, "Height", "How tall the cast bar is.", 8, 30, 1,
        function() return S.modules.Nameplates:GetCastBarHeight() end,
        function(value)
            S.db.nameplates.castBarHeight = value
            S:Refresh("Nameplates")
        end)
    Slider(layout, "Text size", "Size of the cast bar's spell name and timer text, relative to its normal size.", 1, 2.5, 0.05,
        function() return S.modules.Nameplates:GetCastBarFontScale() end,
        function(value)
            S.db.nameplates.castBarFontScale = value
            S:Refresh("Nameplates")
        end)

    Header(layout, "Name & Level")
    Slider(layout, "Name X offset", "Moves the name on enemy nameplates left (negative) or right.", -60, 60, 1, NP("nameX"))
    Slider(layout, "Name Y offset", "Moves the name on enemy nameplates down (negative) or up.", -10, 30, 1, NP("nameY"))
    Slider(layout, "Name size", "Text size of the name on every nameplate.", 6, 24, 1,
        function() return S.modules.Nameplates:GetTextSize("nameSize") end,
        function(value)
            S.db.nameplates.nameSize = value
            S:Refresh("Nameplates")
        end)
    Slider(layout, "Level size", "Text size of the level number on every nameplate.", 6, 24, 1,
        function() return S.modules.Nameplates:GetTextSize("levelSize") end,
        function(value)
            S.db.nameplates.levelSize = value
            S:Refresh("Nameplates")
        end)

    Header(layout, "Debuffs (above the bar)")
    Checkbox(layout, "Color borders by type",
        "Debuff icons get a border colored by dispel type (Magic, Curse, Disease, Poison). Off shows the plain black border every icon otherwise has.",
        Setting("appearance", "debuffTypeColorsNameplates", "Nameplates"))
    Slider(layout, "Icon size", "Size of the debuff icons.", 12, 40, 1, NP("debuffSize"))
    Slider(layout, "Icons per row", "After this many debuffs a new row starts above.", 1, 12, 1, NP("debuffPerRow"))
    Slider(layout, "Rows", "How many debuff rows there can be.", 1, 4, 1, NP("debuffRows"))
    Slider(layout, "X offset", "Moves the debuff row left (negative) or right.", -60, 60, 1, NP("debuffX"))
    Slider(layout, "Y offset", "Height of the debuff row above the health bar; keep it above the name.", -20, 60, 1, NP("debuffY"))

    Header(layout, "Remaining buffs (above the debuffs)")
    Slider(layout, "Icon size", "Size of the buff icons.", 12, 40, 1, NP("buffSize"))
    Slider(layout, "Icons per row", "After this many buffs a new row starts above.", 1, 12, 1, NP("buffPerRow"))
    Slider(layout, "Rows", "How many buff rows there can be.", 1, 4, 1, NP("buffRows"))

    Header(layout, "Important buffs (left of the bar)")
    Slider(layout, "Scale", "Size of the important buff icons (big and external defensives, important auras), relative to the debuff icons.", 0.5, 3, 0.05, NP("importantScale"))
    Slider(layout, "Maximum", "How many important buffs are shown.", 1, 6, 1, NP("importantMax"))
    Slider(layout, "X offset", "Moves them left (negative) or right.", -60, 60, 1, NP("importantX"))
    Slider(layout, "Y offset", "Moves them down (negative) or up.", -40, 40, 1, NP("importantY"))

    Header(layout, "Crowd control (right of the bar)")
    Slider(layout, "Scale", "Size of the crowd control icons, relative to the debuff icons.", 0.5, 3, 0.05, NP("ccScale"))
    Slider(layout, "Maximum", "How many crowd control effects are shown.", 1, 6, 1, NP("ccMax"))
    Slider(layout, "X offset", "Moves them left (negative) or right.", -60, 60, 1, NP("ccX"))
    Slider(layout, "Y offset", "Moves them down (negative) or up.", -40, 40, 1, NP("ccY"))
end }

CATEGORIES[17] = { key = "raidFrames", title = "Raid & Party Frames", build = function(layout)
    local function RF(key)
        return Setting("raidFrames", key, "RaidFrames")
    end
    Header(layout, "Buffs, Debuffs & Defensive Cooldowns")
    if not S.modules.RaidFrames:IsSupported() then
        Note(layout, "This client doesn't offer the aura containers this needs, so it's inactive.")
    end
    Checkbox(layout, "Enable", "Shows buffs, debuffs, defensive cooldowns and crowd control on every party/raid member frame. These are one switch, not several.", RF("enabled"))
    Note(layout, "Requires \"Use Raid-Style Party Frames\" option. The default (non-raid-style) party frames use a different frame type that none of this can attach to.")
    Checkbox(layout, "Color debuff borders by type",
        "Debuff icons get a border colored by dispel type (Magic, Curse, Disease, Poison). Off shows the plain black border every icon otherwise has.",
        Setting("appearance", "debuffTypeColorsRaid", "RaidFrames"))
    local getBuffSize, setBuffSize = RF("buffSizePercent")
    Slider(layout, "Buff icon size", "Size of buff icons, as a percent of the member frame's height.", 10, 80, 1, getBuffSize, setBuffSize, "%")
    local getDebuffSize, setDebuffSize = RF("debuffSizePercent")
    Slider(layout, "Debuff icon size", "Size of ordinary debuff icons, as a percent of the member frame's height.", 10, 80, 1, getDebuffSize, setDebuffSize, "%")
    local getBossScale, setBossScale = RF("bossDebuffScale")
    Slider(layout, "Boss/role debuff scale", "How much larger a boss- or role-relevant debuff renders than an ordinary one.", 1, 2, 0.05, getBossScale, setBossScale, "x")
    Dropdown(layout, "Debuffs on", "Which bottom corner debuffs render on. Buffs take the other corner.",
        function() return { { value = "LEFT", text = "Left" }, { value = "RIGHT", text = "Right" } } end,
        RF("debuffSide"))
    Checkbox(layout, "Show important buffs as a defensive fallback", "Also shows the generic \"important\" buff filter in the defensive-cooldown spot.", RF("defensiveShowImportant"))

    Header(layout, "Defensive Cooldown Position")
    local getDefensiveSize, setDefensiveSize = RF("defensiveSizePercent")
    Slider(layout, "Icon size", "Size of defensive-cooldown icons, as a percent of the member frame's height.", 10, 100, 1, getDefensiveSize, setDefensiveSize, "%")
    Dropdown(layout, "Position", "Where the defensive-cooldown display anchors on the frame.",
        function() return { { value = "CENTER", text = "Center" }, { value = "LEFT", text = "Left" }, { value = "RIGHT", text = "Right" } } end,
        RF("defensivePosition"))
    Slider(layout, "X offset", "Moves the defensive-cooldown display left (negative) or right.", -60, 60, 1, RF("defensiveOffsetX"))
    Slider(layout, "Y offset", "Moves the defensive-cooldown display down (negative) or up.", -60, 60, 1, RF("defensiveOffsetY"))

    Header(layout, "Crowd Control (right of the frame)")
    Checkbox(layout, "Enable", "Shows a stun, polymorph or other crowd control debuff on the member as its own icon right of the frame, separate from the ordinary debuff row, so it's never missed.", RF("ccEnabled"))
    Note(layout, "Icon size always matches the member frame's own height, square - not a percent setting like the categories above.")
    Note(layout, "Only shows in a group of 5 or fewer members (a full party, or a raid group shrunk to party size) - a larger raid already has its own CC/interrupt callouts.")
    Slider(layout, "Maximum", "How many crowd control effects are shown at once.", 1, 4, 1, RF("ccMax"))
    Slider(layout, "X offset", "Moves the crowd control display left (negative) or right of the frame's edge.", -60, 60, 1, RF("ccOffsetX"))
    Slider(layout, "Y offset", "Moves the crowd control display down (negative) or up.", -60, 60, 1, RF("ccOffsetY"))

    Header(layout, "Frame Styling")
    Dropdown(layout, "Health value color", "How the health number on each member frame is colored.",
        function() return { { value = "DEFAULT", text = "Default" }, { value = "CLASS", text = "Class color" }, { value = "CUSTOM", text = "Custom color" } } end,
        RF("healthTextMode"))
    do
        -- One-off color swatch (only meaningful in Custom mode) - not worth a reusable widget
        -- for the single color setting this add-on currently has.
        local row = NextRow(layout, 26)
        local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        label:SetPoint("LEFT", 4, 0)
        label:SetText("Custom health value color")
        local swatch = CreateFrame("Button", nil, row)
        swatch:SetSize(18, 18)
        swatch:SetPoint("LEFT", label, "RIGHT", 10, 0)
        local texture = swatch:CreateTexture(nil, "OVERLAY")
        texture:SetAllPoints()
        swatch:SetScript("OnClick", function()
            local c = S.db.raidFrames.healthTextCustomColor
            local function Apply()
                local r, g, b = ColorPickerFrame:GetColorRGB()
                S.db.raidFrames.healthTextCustomColor = { r = r, g = g, b = b }
                S:Refresh("RaidFrames")
                texture:SetColorTexture(r, g, b)
            end
            ColorPickerFrame:SetupColorPickerAndShow({
                r = c.r, g = c.g, b = c.b,
                swatchFunc = Apply,
                cancelFunc = function()
                    texture:SetColorTexture(c.r, c.g, c.b)
                end,
            })
        end)
        AddTooltip(swatch, "Custom health value color", "Used only while \"Health value color\" above is set to Custom.")
        table.insert(refreshers, function()
            local c = S.db.raidFrames.healthTextCustomColor
            texture:SetColorTexture(c.r, c.g, c.b)
        end)
    end
    Checkbox(layout, "Class colored names", "Member names are shown in their class color.", RF("nameClassColor"))
    Checkbox(layout, "Outlined names", "Outlines the name text, the same as chat's own Outline option.", RF("nameOutline"))
    local nameRow = Checkbox(layout, "Centered names (party only)", "Centers the name on party frames instead of its default position.", RF("nameCentered"))
    CheckboxRight(nameRow, "Hide names", "Hides the name entirely.", RF("nameHidden"))
    Checkbox(layout, "Hide role icon", "Hides the default role icon on member frames.", RF("roleIconHidden"))
    Checkbox(layout, "Mouseover highlight", "Shows a highlight on a member frame while the pointer is over it.", RF("mouseoverHighlight"))

    Header(layout, "Behavior")
    Checkbox(layout, "Always show party frame", "Keeps the party frame shown even while not in a group.", RF("soloVisible"))
    Checkbox(layout, "Forward mouse buttons 4/5", "Forwards mouse buttons 4 and 5 clicked on a member frame to whatever action is currently bound to them (mouseover macros, multibars).", RF("mouseButtonForwarding"))
end }

CATEGORIES[18] = { key = "minimap", title = "Map & Minimap", build = function(layout, page)
    Header(layout, "Minimap")
    Checkbox(layout, "Hide addon buttons",
        "Addon buttons around the minimap and the client's addon compartment are hidden; right-click the map to open them all in one box.",
        Setting("minimap", "hideButtons", "Minimap"))
    Note(layout, "Right-click the minimap to open the box with the hidden buttons. It closes on the next right-click or shortly after the mouse leaves.")
    Checkbox(layout, "Square minimap",
        "The map's own terrain becomes square, its round ring replaced by a thin inset border. Buttons stay as they are.",
        Setting("minimap", "squareMap", "Minimap"))
    Note(layout, "The checkboxes below only apply while Square minimap is on - they show or hide each piece of its own overlay (zone name, clock, tracking, calendar, mail, coordinates).")
    do
        local columns = Columns(layout, 2)
        local left, right = columns[1], columns[2]
        Checkbox(left, "Zone name", "The current zone's name, overlaid on the map's top edge.",
            Setting("minimap", "showZoneText", "Minimap"))
        Checkbox(left, "Tracking button", "The magnifying glass button that opens the tracking menu.",
            Setting("minimap", "showTracking", "Minimap"))
        Checkbox(left, "Calendar button", "The button that opens the calendar.",
            Setting("minimap", "showCalendar", "Minimap"))
        Checkbox(right, "Clock", "The current time, in the map's bottom-right corner.",
            Setting("minimap", "showClock", "Minimap"))
        Checkbox(right, "Coordinates", "Your current position, below the map.",
            Setting("minimap", "showCoords", "Minimap"))
        Checkbox(right, "Mail icon", "The new-mail indicator, in the map's bottom-left corner.",
            Setting("minimap", "showMail", "Minimap"))
        JoinColumns(layout, columns)
    end
    Header(layout, "Buttons in the box (unchecked ones stay on the minimap)")
    page.listStart = layout.y
    page.buttonRows = {}
end }

-- Every module can be switched off completely (the same as /smuve disable <Module>).
local MODULE_NAMES = {
    DarkMode = { "Dark mode", "Dark or class-color tint of the default UI's frames, windows, minimap and menus." },
    Fonts = { "Global font", "The font chosen under Appearance." },
    BarTextures = { "Bar Texture", "The global statusbar texture for health and resource bars." },
    Tooltip = { "Tooltip", "Dark tooltips and class colored names." },
    Auras = { "Player auras", "Your buffs and debuffs, as SmuveUI's own bars or as the default ones with a dark border." },
    UnitFrames = { "Unit frames", "Class and reaction colored health bars, class colored names, your own name and the target's mana values." },
    StatusBars = { "Experience bar", "The experience and reputation bars' scale." },
    BarVisibility = { "Bar visibility", "Action bars, menu bar and bag bar shown always, on mouseover or hidden." },
    LossOfControl = { "Loss of control", "The loss of control alert in the middle of the screen with a black icon border." },
    Chat = { "Chat", "Chat tabs shared across characters and copyable links." },
    Character = { "Character frame", "Item rarity borders and enchant notes." },
    LootRoll = { "Loot rolls", "Who chose Need, Greed or Pass, and rolls staying until everyone chose." },
    ActionBars = { "Range indicator", "Action button icons colored by range, mana and usability." },
    Minimap = { "Minimap buttons", "Addon buttons hidden, shown in a box on right-click." },
    FastLoot = { "Faster loot", "Loots every item at once." },
    AutoVendor = { "Auto vendor", "Auto sell junk and auto repair, both on opening a vendor." },
    DamageMeter = { "Damage meter", "A new damage meter window matches the first one's size." },
    ObjectiveTracker = { "Objective tracker", "Hides the objective tracker while a quest guide is loaded." },
    ObjectiveTrackerZones = { "Objective tracker zones", "Groups the default objective tracker's quests under zone header rows." },
    Nameplates = { "Nameplates", "Enemy nameplate auras, name, size and test mode." },
    UnitAuras = { "Target & focus auras", "The target and focus frames' own buff and debuff rows." },
    BigDebuffs = { "Big debuffs", "A big crowd control / important buff icon over the player and target portraits." },
    RaidFrames = { "Raid & party frames", "Buffs, debuffs and defensive cooldowns on party/raid member frames, plus their styling and behavior options." },
}

StaticPopupDialogs["SMUVEUI_MODULE_RELOAD"] = {
    text = "SmuveUI: reload the interface now to apply the module change?",
    button1 = RELOADUI or "Reload",
    button2 = LATER or "Later",
    OnAccept = function()
        ReloadUI()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

CATEGORIES[19] = { key = "modules", title = "Modules", build = function(layout)
    Header(layout, "Modules")
    Note(layout, "A module that is switched off doesn't run at all. Changes take effect after a reload.")
    for _, module in ipairs(S.moduleOrder) do
        local names = MODULE_NAMES[module.name] or { module.name }
        Checkbox(layout, names[1], names[2], function()
            return not S:IsModuleDisabled(module.name)
        end, function(value)
            S.db.disabledModules = S.db.disabledModules or {}
            S.db.disabledModules[module.name] = (not value) or nil
            StaticPopup_Show("SMUVEUI_MODULE_RELOAD")
        end)
    end
    Button(layout, "Reload UI", "Reloads the interface so module changes take effect.", ReloadUI)
end }

-- The per-button list is rebuilt whenever the minimap module finds new buttons. Two columns,
-- alphabetical, left column getting the extra one when the count is odd (ceil(n/2) left, the
-- rest right) - matches every other two-column section on this page (Columns/NewLayout), unlike
-- the hand-rolled layout table this used to build, which never set x/width and left every row
-- stacked on the same spot as a result.
function S:OptionsRefreshMinimapList()
    local page = pages.minimap and pages.minimap.content
    if not page or not page.listStart then
        return
    end
    for _, row in ipairs(page.buttonRows) do
        row:Hide()
    end
    page.buttonRows = {}
    local list = S.modules.Minimap:GetButtons()
    local layout = { page = page, y = page.listStart, x = 20 }
    if #list == 0 then
        local row = Note(layout, "No addon buttons found on the minimap.")
        table.insert(page.buttonRows, row)
        page:SetHeight(-layout.y + 10)
        return
    end
    table.sort(list, function(a, b) return a.label < b.label end)
    local columns = Columns(layout, 2)
    local leftCount = math.ceil(#list / 2)
    for i, entry in ipairs(list) do
        local column = columns[i <= leftCount and 1 or 2]
        local row = Checkbox(column, entry.label, "Unchecked buttons always stay visible.", function()
            return not S.db.minimap.alwaysShown[entry.name]
        end, function(value)
            S.db.minimap.alwaysShown[entry.name] = (not value) or nil
            S:Refresh("Minimap")
        end)
        table.insert(page.buttonRows, row)
    end
    JoinColumns(layout, columns)
    page:SetHeight(-layout.y + 10)
end

-- Window ------------------------------------------------------------------------------------------

local function SelectCategory(key)
    for _, category in ipairs(CATEGORIES) do
        local selected = category.key == key
        pages[category.key]:SetShown(selected)
        local button = categoryButtons[category.key]
        button.selected:SetShown(selected)
        -- Sub-pages are white, so they stand apart from the categories.
        button.label:SetFontObject((selected or category.indent) and "GameFontHighlight" or "GameFontNormal")
    end
    frame.selected = key
end

local function CreateCategoryButton(parent, category, index)
    -- Sub-pages (Player, Target, Focus under Unit Frames) sit indented below their category.
    local indent = category.indent and 14 or 0
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(LIST_WIDTH - 16 - indent, 24)
    button:SetPoint("TOPLEFT", parent, "TOPLEFT", 8 + indent, -8 - (index - 1) * 26)

    local selected = button:CreateTexture(nil, "BACKGROUND")
    selected:SetAtlas("Options_List_Active", false)
    selected:SetAllPoints()
    selected:Hide()
    button.selected = selected

    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAtlas("Options_List_Hover", false)
    highlight:SetAllPoints()

    local label = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", 10, 0)
    label:SetText(category.title)
    button.label = label

    button:SetScript("OnClick", function()
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION)
        SelectCategory(category.key)
    end)
    return button
end

local function CreateOptionsFrame()
    frame = CreateFrame("Frame", "SmuveUIOptionsFrame", UIParent, "PortraitFrameTemplate")
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:Hide()
    table.insert(UISpecialFrames, frame:GetName())

    -- PortraitFrameTemplate's own CloseButton goes through UIPanelCloseButton_OnClick ->
    -- HideUIPanel(), which blocks EVERY addon's show/hide of ANY UI panel while in combat
    -- (UIParentPanelManager.lua's CheckProtectedFunctionsAllowed - "We no longer allow addons to
    -- show or hide UI panels in combat"), regardless of whether this specific panel is actually
    -- protected - same bug confirmed live on Modules\ReleaseNotes.lua's popup, which shares this
    -- exact template/close button. This frame never uses the "area"/FramePositionManager side of
    -- HideUIPanel anyway (positioned with a plain SetPoint("CENTER")), so a direct :Hide() is
    -- simpler and never combat-gated. The Escape key itself was never affected: UISpecialFrames'
    -- own CloseSpecialWindows already calls frame:Hide() directly, via securecall from Blizzard's
    -- own protected code.
    if frame.CloseButton then
        frame.CloseButton:SetScript("OnClick", function() frame:Hide() end)
    end

    local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local titleText = "SmuveUI |cffa0a0a0(" .. (getMetadata(addonName, "Version") or "?") .. ")|r"
    if frame.SetTitle then
        frame:SetTitle(titleText)
    elseif frame.TitleText then
        frame.TitleText:SetText(titleText)
    end
    if frame.SetPortraitToAsset then
        frame:SetPortraitToAsset("Interface\\Icons\\INV_Misc_Gear_01")
    elseif frame.PortraitContainer and frame.PortraitContainer.portrait then
        frame.PortraitContainer.portrait:SetTexture("Interface\\Icons\\INV_Misc_Gear_01")
    end

    local list = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
    list:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -64)
    list:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 10, 40)
    list:SetWidth(LIST_WIDTH)

    local content = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
    content:SetPoint("TOPLEFT", list, "TOPRIGHT", 6, 0)
    content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -10, 40)

    -- Persistent footer, below both list and content - visible no matter which category is
    -- selected, since it's a separate frame from either (spec 012's own "not under any category").
    local footer = CreateFrame("Frame", nil, frame)
    footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 14, 12)
    footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 12)
    footer:SetHeight(24)
    AddCheckbox(footer, 0, "Show release notes after an update",
        "Pops up a window with what's new, the first time you log in after SmuveUI updates.",
        S.modules.ReleaseNotes.IsEnabled, S.modules.ReleaseNotes.SetEnabled)

    for index, category in ipairs(CATEGORIES) do
        categoryButtons[category.key] = CreateCategoryButton(list, category, index)

        -- Every page scrolls, so long pages never run out of the window.
        local holder = CreateFrame("Frame", nil, content)
        holder:SetAllPoints()
        holder:Hide()
        local scroll = CreateFrame("ScrollFrame", nil, holder, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 0, -4)
        scroll:SetPoint("BOTTOMRIGHT", -28, 6)
        local page = CreateFrame("Frame", nil, scroll)
        page:SetSize(WIDTH - LIST_WIDTH - 70, 1)
        scroll:SetScrollChild(page)
        scroll:SetScript("OnSizeChanged", function(_, width)
            page:SetWidth(width)
        end)
        holder.content = page

        local title = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightHuge")
        title:SetPoint("TOPLEFT", 20, -18)
        title:SetText(category.title)

        local divider = page:CreateTexture(nil, "ARTWORK")
        divider:SetAtlas("Options_HorizontalDivider", true)
        divider:SetPoint("TOPLEFT", title, "BOTTOMLEFT", -4, -8)
        divider:SetPoint("RIGHT", page, "RIGHT", -16, 0)

        pages[category.key] = holder
        local layout = NewLayout(page)
        S.SafeCall(category.build, layout, page)
        page:SetHeight(-layout.y + 10)
    end

    frame:HookScript("OnShow", function()
        PlaySound(SOUNDKIT.IG_CHARACTER_INFO_OPEN)
        for _, refresh in ipairs(refreshers) do
            S.SafeCall(refresh)
        end
    end)
    frame:HookScript("OnHide", function()
        PlaySound(SOUNDKIT.IG_CHARACTER_INFO_CLOSE)
    end)

    S:OptionsRefreshMinimapList()
    SelectCategory(CATEGORIES[1].key)

    if S.modules.DarkMode.SkinPanels then
        S.modules.DarkMode:SkinPanels()
    end
end

local openAfterCombat = false

function S:ToggleOptions()
    -- Closing an already-open panel is always fine in combat - only OPENING (creating it fresh, or
    -- showing it again) needs to wait. The "not frame" version of this check used to let that
    -- combat guard apply only the very first time ever: once frame existed from an earlier open,
    -- every later combat toggle skipped it entirely and showed the panel immediately - confirmed
    -- live as a real bug (deferred-open fix above started working, then opening it again later
    -- while still in combat opened it right away instead of deferring again).
    if frame and frame:IsShown() then
        frame:Hide()
        return
    end
    if InCombatLockdown() then
        S.Print("Options open after combat.")
        openAfterCombat = true
        return
    end
    if not frame then
        CreateOptionsFrame()
    end
    frame:Show()
end

S:On("PLAYER_REGEN_ENABLED", function()
    if not openAfterCombat then
        return
    end
    openAfterCombat = false
    if not frame then
        CreateOptionsFrame()
    end
    frame:Show()
end)

-- Entry in the client's Options > AddOns list ------------------------------------------------------

S:On("PLAYER_LOGIN", function()
    if not (Settings and Settings.RegisterCanvasLayoutCategory) then
        return
    end
    local panel = CreateFrame("Frame")
    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightHuge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("SmuveUI")

    local open = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    open:SetSize(200, 26)
    open:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -16)
    open:SetText("Open SmuveUI Options")
    open:SetScript("OnClick", function()
        if SettingsPanel and SettingsPanel:IsShown() then
            HideUIPanel(SettingsPanel)
        end
        if not frame or not frame:IsShown() then
            S:ToggleOptions()
        end
    end)

    local hint = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    hint:SetPoint("TOPLEFT", open, "BOTTOMLEFT", 0, -12)
    hint:SetText("You can also type /smuve or /sui.")

    local category = Settings.RegisterCanvasLayoutCategory(panel, "SmuveUI")
    Settings.RegisterAddOnCategory(category)
end)
