local addonName, S = ...
_G.SmuveUI = S

S.name = addonName
S.modules = {}
S.moduleOrder = {}

-- Defaults ----------------------------------------------------------------------------------------

S.defaults = {
    appearance = {
        colorMode = "dark",     -- "off" | "dark" | "class": mutually exclusive, see Core.lua's Paint()
        darkness = 90,          -- percent; 90 means textures keep 10% of their brightness (Dark mode)
        classColorIntensity = 90, -- same, for Class color mode
        font = "Interface\\AddOns\\SmuveUI\\Media\\Fonts\\Rajdhani-Bold.ttf", -- "DEFAULT" keeps the client's fonts instead
        barTexture = "DEFAULT", -- health/resource bar texture on player/target/party/raid/nameplates; "DEFAULT" keeps the client's own
        auraEnabled = true,     -- replaces Blizzard's BuffFrame/DebuffFrame with our own; off needs a /reload
        auraMode = "dark",      -- "dark" (the client's own, with a dark border) or "smuve" (our own bars, the older style); switching needs a /reload
        auraDurationSize = 12,
        auraBuffsPos = nil,     -- { point, x, y }; nil keeps the built-in default position
        auraDebuffsPos = nil,   -- { point, x, y }; nil keeps the built-in default position
        auraBarsUnlocked = false, -- always off after a reload; drag either bar while it's on
        auraBuffsScale = 1,
        auraDebuffsScale = 1,
        auraBuffsPerRow = 10,
        auraDebuffsPerRow = 10,
        classColors = true,     -- class colored health bars on player/target/focus/target of target
        reactionColors = true,  -- other units: red / yellow / green by reaction (class color first)
        classColorNames = false, -- player names on the unit frames in class color
        hideNameGlow = true,    -- the reaction colored band behind the target / focus name
        hideResourceFlash = true, -- the white flash on the player's mana/resource bar when the resource is spent or gained
        debuffTypeColorsUnitFrames = false, -- debuff icon borders colored by dispel type: target/focus frame auras
        debuffTypeColorsNameplates = false, -- same, nameplates
        debuffTypeColorsRaid = true,       -- same, party/raid frames
    },
    qol = {
        fastLoot = true,
        chatSync = true,
        chatUrls = true,
        chatHistory = true,
        chatOutline = false,
        chatArrowKeys = true,  -- arrow keys move the text cursor / cycle sent history without holding Alt
        whisperSound = false,             -- plays a sound on an incoming whisper
        whisperSoundKit = "TELL_MESSAGE", -- which one (Modules\WhisperSound.lua's SOUNDS list)
        easyFishing = false,    -- one key casts/reels, and the bite cue plays louder, with a fishing rod in hand
        easyFishingKey = nil,   -- the assigned key (a WoW binding string), unbound until the player sets one
        easyFishingBoost = 5,   -- how many times louder Sound Effects play while a bobber is active
        characterInfo = true,
        itemLevel = true,       -- item level on equipped items, colored by rarity
        lootRolls = true,
        lootRollLinger = true,   -- the roll window stays up after you voted until everyone has
        lootRollUnlocked = false, -- always off after a reload; drag the window while it's on
        autoSellJunk = false,     -- sells poor-quality items the moment a vendor window opens
        autoRepair = false,       -- repairs all equipped gear the moment a vendor window opens
        autoOpenClams = false,    -- opens any known clam item the moment it shows up in bags
        hideObjectiveTracker = false,  -- only acts while RestedXP, Journey or Polestar is loaded
        groupQuestsByZone = false, -- adds zone header rows to the default objective tracker
        questSparkle = false,    -- always shows the client's loot-glow outline on quest items
        matchDamageMeterSize = true,   -- a new damage meter window matches the first one's size
        skipDeleteConfirmText = false, -- a plain click deletes rare+ items, no typing "DELETE"
        combatIndicator = false,  -- +COMBAT/-COMBAT flashed center screen entering/leaving combat
        friendFactionColors = true, -- tints Battle.net friend rows blue/red by their character's faction
        friendGameMode = true,      -- "[PvP]"/"[Normal]" after a Battle.net friend's zone in the friends list
        tooltipGuild = true,     -- the guild (and rank) line on a player's tooltip
        tooltipLevelLine = true, -- the level/race line
        tooltipClass = true,     -- a player's class, or an NPC's creature type, line
        tooltipFaction = true,   -- the "Alliance"/"Horde" line on a player's tooltip
        tooltipThreat = true,    -- the threat percentage line shown on an enemy you're in combat with
        tooltipRecentAllies = true, -- the "Recent Allies" line on a player you've recently grouped with
        tooltipClassification = true, -- the "(Elite)"/"(Rare)"/"(Rare Elite)"/"(Boss)" suffix on the level line
    },
    actionbars = {
        rangeIndicator = true,
        visibility = {},        -- bar key -> "show" | "mouseover" | "hide" (missing = "show")
        xpScale = 1,
        showRestedXPPercent = true, -- adds "Rested +XX%" to the XP bar's own mouseover text
    },
    tooltip = {
        dark = true,
        classColorNames = true,
        classColorClass = true,     -- the class word in the level line
    },
    unitAuras = {               -- target and focus frame auras, each with its own settings
        target = {
            enabled = true,
            testMode = false,  -- always off after a reload
            buffSize = 24,
            buffPerRow = 5,
            buffRows = 3,
            debuffSize = 24,
            debuffPerRow = 5,
            debuffRows = 3,
            showDuration = false,
            durationSize = 10,
            purgeGlow = true,   -- glow on enemy buffs you can purge
        },
        focus = {
            enabled = true,
            buffSize = 24,
            buffPerRow = 5,
            buffRows = 3,
            debuffSize = 24,
            debuffPerRow = 5,
            debuffRows = 3,
            showDuration = false,
            durationSize = 10,
            purgeGlow = true,   -- glow on enemy buffs you can purge
        },
    },
    bigDebuffs = {              -- one big icon over the player/target portrait: crowd control
        testMode = false,       -- first, else an important buff (shield/immunity); always off after a reload
        showDuration = true,
        durationSize = 18,
        player = { enabled = true },
        target = { enabled = true },
    },
    nameplates = {
        enabled = true,
        testMode = false,       -- always off after a reload
        friendlyNameOnly = false, -- hides the health bar and cast bar on friendly nameplates
        friendlyClassColor = false, -- friendly nameplate names in their class color (players only)
        hideFriendlyPets = false, -- hides friendly players' pet/totem nameplates (e.g. a hunter's pet)
        nameX = 0,              -- name above the health bar, offset from its middle
        nameY = 2,
        onlyMyDebuffs = true,
        purgeGlow = true,
        aggroTint = false, -- light blue "you're fine" tint on hostile mobs, by role vs. who they're attacking
        spacing = 3,            -- between all aura icons
        scale = 1,              -- whole nameplate
        width = 200,            -- nameplate width
        barHeight = 15,         -- health bar height
        castBarHeight = 8,      -- absolute cast bar height, enemies only (not a native+offset)
        castBarFontScale = 1.2, -- cast bar's own text size, relative to its native size
        nameSize = 14,
        levelSize = 14,
        centerAuras = false,    -- debuff / buff rows grow from the center
        debuffSize = 24,
        debuffPerRow = 6,
        debuffRows = 2,
        debuffX = 0,
        debuffY = 24,           -- above the bar, leaving room for the name
        showBuffs = true,       -- the "remaining buffs" row above the debuffs
        buffSize = 18,
        buffPerRow = 6,
        buffRows = 1,
        importantScale = 1.5,   -- important buffs and crowd control: debuff icon size times this
        importantMax = 2,
        importantX = 0,
        importantY = 0,
        ccScale = 1.5,
        ccMax = 2,
        ccX = 0,
        ccY = 0,
    },
    raidFrames = {              -- party/raid member frame auras, styling and behavior
        enabled = false,        -- combined switch: buffs, debuffs and defensive cooldowns together
        buffSizePercent = 33,
        debuffSizePercent = 33,
        bossDebuffScale = 1.3,
        debuffSide = "LEFT",    -- "LEFT" | "RIGHT"; buffs take the opposite bottom corner
        defensiveSizePercent = 55,
        defensivePosition = "CENTER", -- "CENTER" | "LEFT" | "RIGHT"
        defensiveOffsetX = 0,
        defensiveOffsetY = 0,
        defensiveShowImportant = false, -- also show the generic "important" filter as a fallback
        ccEnabled = true,       -- crowd control icon(s), right of the member frame, always square
                                 -- and sized to match the frame's own height (see RaidFrames.lua
                                 -- CategorySizes)
        ccOffsetX = 4,
        ccOffsetY = 0,
        ccMax = 2,
        healthTextMode = "DEFAULT",     -- "DEFAULT" | "CLASS" | "CUSTOM"
        healthTextCustomColor = { r = 1, g = 1, b = 1 },
        nameClassColor = false,
        nameCentered = false,   -- party frames only
        nameHidden = false,
        nameOutline = true,     -- outlines the name text, same as chat's own Outline option
        roleIconHidden = false,
        mouseoverHighlight = false,
        soloVisible = false,    -- keeps the party frame shown while not in a group
        mouseButtonForwarding = false, -- forwards mouse buttons 4/5 to their bound action
    },
    minimap = {
        hideButtons = true,
        alwaysShown = {},       -- button name -> true: never hidden
        squareMap = false,      -- just the terrain shape; the round border/buttons stay as they are
        -- Each of square mode's own overlay elements, individually hideable. Only apply while
        -- squareMap is on.
        showTracking = true,
        showCalendar = true,
        showZoneText = true,
        showMail = true,
        showCoords = true,
        showClock = true,
    },
    chatLayout = nil,           -- account-wide chat windows, written by Modules\Chat.lua
    releaseNotes = {
        enabled = true,         -- shows the "what's new" popup once after an update; the popup's
                                 -- own "never show again" checkbox and the Options footer control
                                 -- both read/write this same value (Modules\ReleaseNotes.lua)
        -- lastSeenVersion intentionally left out: a missing key means "fresh install, nothing
        -- seen yet" - same as explicitly nil, since Lua can't store nil as a real table value.
    },
}

-- Settings earlier versions stored that nothing reads any more; removed from the saved variables.
local OBSOLETE = {
    actionbars = { "xpCustomSize", "xpWidth", "xpHeight" },  -- the XP bar is scaled now
    nameplates = { "nameAbove", "buffGap", "debuffMax", "buffMax", "importantSize", "ccSize", "typeBorders" }, -- always on now
    appearance = { "biggerHealthBar", "playerNameX", "playerNameY", "targetNameX", "targetNameY", "darkMode", "debuffTypeColors", "debuffTypeColorsPlayer" }, -- removed
    raidFrames = { "ccSizePercent" }, -- crowd control icon size is automatic now, always matches the frame's height
}

local function RemoveObsolete(db)
    for section, keys in pairs(OBSOLETE) do
        if type(db[section]) == "table" then
            for _, key in ipairs(keys) do
                db[section][key] = nil
            end
        end
    end
end

local function MergeDefaults(target, defaults)
    for key, value in pairs(defaults) do
        if type(value) == "table" then
            if type(target[key]) ~= "table" then
                target[key] = {}
            end
            MergeDefaults(target[key], value)
        elseif target[key] == nil then
            target[key] = value
        end
    end
end

-- Helpers -----------------------------------------------------------------------------------------

function S.IsSecret(value)
    return issecretvalue ~= nil and issecretvalue(value)
end

function S.IsAddOnLoaded(name)
    if C_AddOns and C_AddOns.IsAddOnLoaded then
        return C_AddOns.IsAddOnLoaded(name)
    end
    return IsAddOnLoaded and IsAddOnLoaded(name)
end

-- Resolves "PlayerFrame.PlayerFrameContainer.FrameTexture" without erroring on missing links.
function S.Resolve(path)
    local node = _G
    for key in path:gmatch("[^%.]+") do
        if type(node) ~= "table" then
            return nil
        end
        node = node[key]
    end
    return node
end

function S.Print(...)
    print("|cff9d9d9dSmuve|r|cffffffffUI|r:", ...)
end

-- Runs fn and reports errors without stopping the caller (one broken module must not take the rest down).
function S.SafeCall(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        geterrorhandler()(err)
    end
    return ok
end

-- Events ------------------------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
local handlers = {}

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then
        return
    end
    for i = 1, #list do
        S.SafeCall(list[i], event, ...)
    end
end)

function S:On(event, fn)
    if not handlers[event] then
        handlers[event] = {}
        eventFrame:RegisterEvent(event)
    end
    table.insert(handlers[event], fn)
end

-- Modules -----------------------------------------------------------------------------------------

-- A module has optional Init() (once, at PLAYER_LOGIN) and Refresh() (after settings change).
function S:NewModule(name)
    local module = { name = name }
    self.modules[name] = module
    table.insert(self.moduleOrder, module)
    return module
end

function S:Refresh(name)
    local module = self.modules[name]
    if module and module.Refresh and module.initialized then
        S.SafeCall(module.Refresh, module)
    end
end

-- Dark mode texture tinting -----------------------------------------------------------------------
-- Every texture handed to S:Darken() is remembered with its original color, so dark mode can be
-- turned off again without a reload. Blizzard re-coloring a texture is caught by a hook and the
-- dark tint is put back.

local tracked = {}    -- texture -> brightness offset
local originals = {}  -- texture -> { r, g, b, desaturated, a }
local conditions = {} -- texture -> function deciding whether it is dark (default: dark mode)
local keepColor = {}  -- texture -> true: dim it, but don't flatten its own baked-in color to gray
-- texture -> true: also force full alpha while dark - some panel background art (e.g. the combined
-- bags frame's own Bg) is semi-transparent by design, which a color tint alone can't fix (SetVertexColor
-- multiplies RGB, never alpha) - it still reads as a washed-out gray over whatever is behind it however
-- dark the tint goes. Opt-in per texture since most panel art is already opaque and shouldn't be
-- forced solid (that would be a visible, unwanted change for art meant to stay translucent).
local opaque = {}
local painting = false

-- "off": neither mode. "dark": the original flat gray/black tint. "class": the same tint, but
-- colored with the player's own class color instead of gray - mutually exclusive with "dark",
-- picked via one dropdown (Options.lua), not two independent checkboxes.
function S:DarkModeActive()
    return self.db and self.db.appearance.colorMode ~= "off"
end

function S:ClassColorModeActive()
    return self.db and self.db.appearance.colorMode == "class"
end

function S:Shade(offset)
    local base = 1 - (self.db.appearance.darkness or 90) / 100
    return math.max(0, math.min(1, base + (offset or 0)))
end

-- The player's own class color, nil-safe - WoW Forever has the same 9 classes as retail, so
-- RAID_CLASS_COLORS always has an entry once UnitClass resolves.
function S:GetClassColor()
    local _, class = UnitClass("player")
    local color = class and ((C_ClassColor and C_ClassColor.GetClassColor(class)) or RAID_CLASS_COLORS[class])
    return color or { r = 1, g = 1, b = 1 }
end

-- Class color mode's tint: blends from the SAME dark/gray baseline Dark mode uses (Shade, so
-- switching modes doesn't also change how dark everything looks, just whether it's gray or
-- colored) up toward the player's full, true class color - "intensity" is purely that blend
-- weight, never a brightness multiplier. Multiplying the class color's own RGB by a small
-- darkness-style factor (the first version of this did) crushes it toward black exactly like
-- plain gray does - confirmed live as "class color mode looks the same as dark mode" even on a
-- Mage, since 10% of an already not-fully-saturated blue reads as indistinguishable near-black.
function S:ClassTint(offset)
    local gray = S:Shade(offset)
    local intensity = math.max(0, math.min(1, (self.db.appearance.classColorIntensity or 90) / 100))
    local color = S:GetClassColor()
    return gray + (color.r - gray) * intensity, gray + (color.g - gray) * intensity, gray + (color.b - gray) * intensity
end

local function Paint(texture)
    local offset = tracked[texture]
    if offset == nil then
        return
    end
    -- A texture can turn forbidden well after S:Darken's own IsForbidden() check at tracking time
    -- already passed (confirmed live: a nameplate aura icon border, untainted when first tracked,
    -- went forbidden mid-session from combat taint) - Paint runs again on every S:RepaintAll/
    -- RepaintPolled call, not just the first one, so it needs this check too or it throws the next
    -- time anything triggers a repaint.
    if texture:IsForbidden() then
        return
    end
    painting = true
    local condition = conditions[texture]
    local original = originals[texture]
    if (condition and condition()) or (not condition and S:DarkModeActive()) then
        local classMode = S:ClassColorModeActive()
        local value = S:Shade(offset)
        if keepColor[texture] then
            -- Dim the texture's own (possibly dynamic - e.g. a boss/elite atlas Blizzard tints
            -- gold vs. a plain one) color instead of flattening it to gray: OnRecolored below
            -- keeps `original` refreshed with whatever Blizzard itself last set, so this is always
            -- dimming the real current color, never our own previous dimmed output. Unaffected by
            -- Class color mode - this exception is about preserving a texture's OWN hue, which is
            -- orthogonal to what the non-preserved baseline tint color is.
            texture:SetVertexColor(original.r * value, original.g * value, original.b * value)
        else
            if texture.SetDesaturated then
                texture:SetDesaturated(true)
            end
            if classMode then
                texture:SetVertexColor(S:ClassTint(offset))
            else
                texture:SetVertexColor(value, value, value)
            end
        end
        if opaque[texture] then
            texture:SetAlpha(1)
        end
    else
        if texture.SetDesaturated then
            texture:SetDesaturated(original.desaturated)
        end
        texture:SetVertexColor(original.r, original.g, original.b)
        if opaque[texture] then
            texture:SetAlpha(original.a)
        end
    end
    painting = false
end

local function OnRecolored(texture)
    if painting then
        return
    end
    if keepColor[texture] then
        -- A genuine (not ours) SetVertexColor call: Blizzard just set the color this texture is
        -- actually supposed to have right now, so that's the new baseline to dim from/restore to.
        local r, g, b = texture:GetVertexColor()
        if not (S.IsSecret(r) or S.IsSecret(g) or S.IsSecret(b)) then
            originals[texture].r, originals[texture].g, originals[texture].b = r, g, b
        end
    end
    if opaque[texture] then
        -- Same idea as keepColor's refresh above, for alpha instead of color: a genuine (not ours)
        -- SetAlpha call is Blizzard setting the alpha it actually wants right now, so that's the new
        -- baseline to restore to once dark mode (or this texture's own condition) goes false again.
        local a = texture:GetAlpha()
        if not S.IsSecret(a) then
            originals[texture].a = a
        end
    end
    local condition = conditions[texture]
    if (condition and condition()) or (not condition and S:DarkModeActive()) then
        Paint(texture)
    end
end

-- condition: optional function; the texture is dark while it returns true (default: dark mode on).
-- keepTextureColor: dim the texture's own baked-in color instead of flattening it to gray - for
-- art whose color is the point (the elite portrait wreath, say), where SetDesaturated(true) plus
-- a gray vertex tint would otherwise erase it rather than just darkening it.
-- forceOpaque: also force full alpha while dark - see `opaque` above for when this is needed.
function S:Darken(texture, offset, condition, keepTextureColor, forceOpaque)
    if type(texture) ~= "table" or not texture.SetVertexColor or not texture.IsObjectType then
        return
    end
    if texture:IsForbidden() or not texture:IsObjectType("Texture") then
        return
    end
    if tracked[texture] == nil then
        local r, g, b = texture:GetVertexColor()
        -- Protected colors (e.g. on nameplates) can't be kept; those restore to white.
        if S.IsSecret(r) or S.IsSecret(g) or S.IsSecret(b) then
            r, g, b = 1, 1, 1
        end
        local desaturated = texture.IsDesaturated and texture:IsDesaturated()
        if S.IsSecret(desaturated) then
            desaturated = false
        end
        local a = texture.GetAlpha and texture:GetAlpha()
        if not a or S.IsSecret(a) then
            a = 1
        end
        originals[texture] = {
            r = r or 1, g = g or 1, b = b or 1,
            desaturated = desaturated or false,
            a = a,
        }
        hooksecurefunc(texture, "SetVertexColor", OnRecolored)
        if texture.SetDesaturated then
            hooksecurefunc(texture, "SetDesaturated", OnRecolored)
        end
    end
    tracked[texture] = offset or 0
    conditions[texture] = condition
    keepColor[texture] = keepTextureColor or nil
    if forceOpaque and not opaque[texture] then
        opaque[texture] = true
        hooksecurefunc(texture, "SetAlpha", OnRecolored)
    end
    Paint(texture)
end

-- /smuve dump only: whether S:Darken has ever actually run on this texture.
function S.DarkModeDebugIsTracked(texture)
    return texture ~= nil and tracked[texture] ~= nil
end

-- /smuve dump only: tracked/opaque bookkeeping plus the texture's own live state, to tell "we never
-- touched this" apart from "we set it, but something (ours or the client's) immediately changed it
-- back" when a texture still doesn't look right after S:Darken/forceOpaque.
function S.DarkModeDebugInfo(texture)
    if texture == nil then
        return "nil"
    end
    local okA, a = pcall(texture.GetAlpha, texture)
    local okC, r, g, b = pcall(texture.GetVertexColor, texture)
    local original = originals[texture]
    return string.format(
        "tracked=%s opaque=%s originalAlpha=%s liveAlpha=%s liveColor=%s",
        tostring(tracked[texture]), tostring(opaque[texture] or false),
        original and tostring(original.a) or "nil",
        okA and tostring(a) or ("error:" .. tostring(a)),
        okC and string.format("%.2f,%.2f,%.2f", r, g, b) or ("error:" .. tostring(r)))
end

local polled = {} -- texture -> true: tracked like S:Darken's, but never hooked (see below)

-- Same bookkeeping and initial paint as S:Darken, but never installs the SetVertexColor/
-- SetDesaturated hooksecurefunc. For art Blizzard itself recolors as one step inside a larger
-- secure sequence (MainActionBar's own hierarchy during vehicle-state transitions, which also
-- hides the pet bar and populates the override bar) - confirmed live that hooking ANYTHING in that
-- hierarchy taints the whole transition, which is why Modules\DarkMode.lua used to leave it
-- undarkened entirely. Never installing the hook removes that vector completely: nothing of ours
-- runs as part of Blizzard's own call chain any more. The tradeoff is this texture no longer
-- self-corrects the instant Blizzard recolors it - RepaintPolled below, on its own ticker (not
-- nested in anything Blizzard calls), is what wins that back a few times a second instead, the
-- same "poll instead of hook" pattern already used for nameplates/action bars/party frames
-- elsewhere in this addon.
function S:DarkenPolled(texture, offset, condition, keepTextureColor)
    if type(texture) ~= "table" or not texture.SetVertexColor or not texture.IsObjectType then
        return
    end
    if texture:IsForbidden() or not texture:IsObjectType("Texture") then
        return
    end
    if tracked[texture] == nil then
        local r, g, b = texture:GetVertexColor()
        if S.IsSecret(r) or S.IsSecret(g) or S.IsSecret(b) then
            r, g, b = 1, 1, 1
        end
        local desaturated = texture.IsDesaturated and texture:IsDesaturated()
        if S.IsSecret(desaturated) then
            desaturated = false
        end
        originals[texture] = {
            r = r or 1, g = g or 1, b = b or 1,
            desaturated = desaturated or false,
        }
    end
    tracked[texture] = offset or 0
    conditions[texture] = condition
    keepColor[texture] = keepTextureColor or nil
    polled[texture] = true
    Paint(texture)
end

function S:RepaintPolled()
    for texture in pairs(polled) do
        Paint(texture)
    end
end

-- Darkens every texture region of a frame (not its children).
function S:DarkenRegions(frame, offset, filter)
    if not frame or not frame.GetRegions or frame:IsForbidden() then
        return
    end
    for _, region in ipairs({ frame:GetRegions() }) do
        if region:IsObjectType("Texture") and (not filter or filter(region)) then
            self:Darken(region, offset)
        end
    end
end

-- Decorations that only look wrong when darkened (light streaks) are hidden in dark mode instead.
local faded = {} -- texture -> original alpha

function S:HideWhenDark(texture)
    if type(texture) ~= "table" or not texture.SetAlpha or not texture.IsObjectType or texture:IsForbidden() then
        return
    end
    if faded[texture] == nil then
        faded[texture] = texture:GetAlpha()
    end
    texture:SetAlpha(self:DarkModeActive() and 0 or faded[texture])
end

function S:RepaintAll()
    for texture in pairs(tracked) do
        Paint(texture)
    end
    for texture, alpha in pairs(faded) do
        texture:SetAlpha(self:DarkModeActive() and 0 or alpha)
    end
end

-- Startup -----------------------------------------------------------------------------------------

S:On("ADDON_LOADED", function(_, loaded)
    if loaded ~= addonName then
        return
    end
    SmuveUIDB = SmuveUIDB or {}
    -- The party frames buff display (Modules\PartyFrames.lua) was removed entirely, so its whole
    -- saved section goes too, not just individual keys - RemoveObsolete below only drops keys
    -- within a section that's still in S.defaults, which this no longer is.
    SmuveUIDB.partyFrames = nil
    -- The old "darkMode" boolean becomes the new "colorMode" string (adds a mutually exclusive
    -- class-color mode alongside it) - a one-time coercion read before RemoveObsolete below drops
    -- the old field, so anyone who had dark mode off keeps it off rather than silently gaining the
    -- new default ("dark").
    if SmuveUIDB.appearance and SmuveUIDB.appearance.colorMode == nil and SmuveUIDB.appearance.darkMode ~= nil then
        SmuveUIDB.appearance.colorMode = SmuveUIDB.appearance.darkMode and "dark" or "off"
    end
    -- The enemy nameplate cast bar's height setting switched from "native height + this many
    -- extra pixels" to an absolute target height (confirmed live via /smuve dump as the real fix
    -- for it sometimes never growing at all - the old model needed a read of the bar's own
    -- height, which can come back secret on a restricted nameplate, to succeed before it would
    -- grow anything). ~13 is this client's own observed native height, so a one-time coercion
    -- here keeps an existing increase value landing on roughly the same visible size instead of
    -- silently shrinking everyone's cast bar back down to just the raw increase amount.
    if SmuveUIDB.nameplates and SmuveUIDB.nameplates.castBarHeightIncrease ~= nil and SmuveUIDB.nameplates.castBarHeight == nil then
        SmuveUIDB.nameplates.castBarHeight = SmuveUIDB.nameplates.castBarHeightIncrease + 13
    end
    -- The single "color debuff borders by type" toggle split into one per module (unit frames/
    -- nameplates/raid; the player's own aura bar always keeps it, no toggle) so each can be
    -- turned off independently - a one-time coercion carrying over anyone who had the old
    -- combined toggle off to the new ones, before RemoveObsolete drops the now-unused old key.
    if SmuveUIDB.appearance and SmuveUIDB.appearance.debuffTypeColors == false then
        SmuveUIDB.appearance.debuffTypeColorsUnitFrames = false
        SmuveUIDB.appearance.debuffTypeColorsNameplates = false
        SmuveUIDB.appearance.debuffTypeColorsRaid = false
    end
    RemoveObsolete(SmuveUIDB)
    -- The old default ("DEFAULT", the client's own fonts) becomes the new one (Rajdhani Bold)
    -- for anyone who never explicitly chose a font - a one-time coercion, not a standing rule,
    -- so deliberately picking "DEFAULT" again afterward sticks.
    if SmuveUIDB.appearance and not SmuveUIDB.appearance.fontDefaultMigrated then
        SmuveUIDB.appearance.fontDefaultMigrated = true
        if SmuveUIDB.appearance.font == "DEFAULT" then
            SmuveUIDB.appearance.font = S.defaults.appearance.font
        end
    end
    -- The four original bundled bar textures were renamed from bare "Flat"/"Smooth"/"Satin"/
    -- "Ribbed" to "SmuveUI Flat" etc. (see Modules\BarTextures.lua's BUILTIN_TEXTURES for why).
    -- Anyone who had one selected had ours - the bundled one always won over another addon's
    -- texture of the same name - so carry that choice over. Once only: afterward a bare "Smooth"
    -- can only mean another addon's texture, picked on purpose, and must stick.
    if SmuveUIDB.appearance and not SmuveUIDB.appearance.barTextureRenamed then
        SmuveUIDB.appearance.barTextureRenamed = true
        local old = SmuveUIDB.appearance.barTexture
        if old == "Flat" or old == "Smooth" or old == "Satin" or old == "Ribbed" then
            SmuveUIDB.appearance.barTexture = "SmuveUI " .. old
        end
    end
    MergeDefaults(SmuveUIDB, S.defaults)
    S.db = SmuveUIDB
    -- Diagnostics (/smuve dump) get their own SavedVariables global rather than living in
    -- S.db/SmuveUIDB - that file holds real user settings and chat history (multiple MB on its
    -- own) and a throwaway diagnostic snapshot has no business bloating or risking it. Separate
    -- file also means it's small enough to read whole after a /reload, instead of needing
    -- offset/grep against a multi-MB file. Debug.lua writes SmuveUIDebugDB directly (no S.db-style
    -- alias - nothing else reads this global).
    SmuveUIDebugDB = SmuveUIDebugDB or {}
end)

-- Modules switched off with "/smuve disable <Module>" (for tracking down problems) are not started.
function S:IsModuleDisabled(name)
    return self.db.disabledModules ~= nil and self.db.disabledModules[name] == true
end

S:On("PLAYER_LOGIN", function()
    for _, module in ipairs(S.moduleOrder) do
        -- A disabled module stays uninitialized, so Refresh calls skip it too.
        if not S:IsModuleDisabled(module.name) then
            if module.Init then
                S.SafeCall(module.Init, module)
            end
            module.initialized = true
            if module.Refresh then
                S.SafeCall(module.Refresh, module)
            end
        end
    end
end)

-- Slash command and addon compartment --------------------------------------------------------------

SLASH_SMUVEUI1 = "/smuve"
SLASH_SMUVEUI2 = "/sui"
SLASH_SMUVEUI3 = "/smuveui"
-- /smuve                    options window
-- /smuve dump               diagnostics into the saved variables (see Debug.lua)
-- /smuve cleardump          removes them again
-- /smuve raidlabels         diagnostic: tags party/raid aura icons with their aura group (after a /reload)
-- /smuve modules            list modules and whether they run
-- /smuve disable <Module>   / enable <Module>: switch a module off/on (after a /reload)
-- /smuve chatresync         re-applies the shared chat layout on /reload, even if this
--                           character already received it (see Modules\Chat.lua)
SlashCmdList.SMUVEUI = function(input)
    local command, argument = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    command = command:lower()
    if command == "dump" then
        S:Dump()
    elseif command == "cleardump" then
        SmuveUIDebugDB = {}
        S.Print("Diagnostics removed.")
    elseif command == "raidlabels" then
        -- Diagnostic only (see Modules\RaidFrames.lua's InitAuraButton): tags every party/raid
        -- aura icon with the aura group it belongs to.
        S.db.raidFrames.debugGroupLabels = not S.db.raidFrames.debugGroupLabels or nil
        S.Print("Raid frame aura group labels " ..
            (S.db.raidFrames.debugGroupLabels and "ON" or "OFF") .. ". /reload to apply.")
    elseif command == "chatresync" then
        if S.modules.Chat and S.modules.Chat.ResetReceived then
            S.modules.Chat:ResetReceived()
            S.Print("Cleared. /reload now to re-apply the shared chat layout.")
        else
            S.Print("Chat module not available.")
        end
    elseif command == "modules" then
        for _, module in ipairs(S.moduleOrder) do
            S.Print(module.name .. ": " .. (S:IsModuleDisabled(module.name) and "|cffff4040disabled|r" or "|cff40ff40on|r"))
        end
    elseif command == "disable" or command == "enable" then
        local found
        for _, module in ipairs(S.moduleOrder) do
            if module.name:lower() == argument:lower() then
                found = module.name
            end
        end
        if not found then
            S.Print("Unknown module '" .. argument .. "'. /smuve modules lists them.")
            return
        end
        S.db.disabledModules = S.db.disabledModules or {}
        S.db.disabledModules[found] = command == "disable" or nil
        S.Print(found .. " " .. command .. "d. Type /rl to apply.")
    else
        S:ToggleOptions()
    end
end

-- /rl as a short form of /reload.
SLASH_SMUVEUIRELOAD1 = "/rl"
SlashCmdList.SMUVEUIRELOAD = ReloadUI

function SmuveUI_OnAddonCompartmentClick()
    S:ToggleOptions()
end
