local _, S = ...
local M = S:NewModule("Nameplates")

-- Simplified enemy nameplates:
--   * crowd control debuffs to the right of the health bar,
--   * important enemy buffs (big / external defensives, important auras) to its left,
--   * your debuffs in a row above the bar (high enough to keep the name readable),
--   * the remaining buffs in a row above the debuffs,
--   * the name above the health bar instead of inside it,
--   * buffs you can purge get a glowing border.
--
-- Enemy auras are protected values in combat, so no addon code can read them. The client's own
-- aura containers (CreateFrame("AuraContainer")) pick, sort and show the auras from filter strings,
-- and draw icon, timer, stacks and the purge marking in buttons that are styled once, when the
-- client creates them. Everything here goes through those containers.

local AF = AuraUtil and AuraUtil.AuraFilters
local CreateFilterString = AuraUtil and AuraUtil.CreateFilterString
local FlowDirection = AnchorUtil and AnchorUtil.FlowDirection

-- A short, explicit inclusion for buffs Blizzard's own category filter string misses entirely -
-- same list, same reasoning as Modules\BigDebuffs.lua and Modules\PartyFrames.lua (confirmed live
-- that none of these show up as an enemy nameplate's important buff either, e.g. Blessing of
-- Freedom in a duel). Needs its OWN aura group (see "Extra" below), not candidateFilters bolted
-- onto "Important": a group's filterString and its candidateFilters are ANDed together, not
-- alternatives, and "Important"'s filter string requires AF.Important membership, which these
-- spells don't have.
local EXTRA_IMPORTANT_SPELLS = {
    [1044] = true,  -- Blessing of Freedom
    [5599] = true,  -- Blessing of Protection
    [5573] = true,  -- Divine Protection
    [20600] = true, -- Perception
    [20216] = true, -- Divine Favor
    [1277462] = true, -- Contingency Plan
    [14751] = true, -- Inner Focus
    [6346] = true, -- Fear Ward
}

local PURGE_ATLAS = "newplayertutorial-drag-slotblue"
-- Space between icons, and the size of the side icons (crowd control, important buffs): the debuff
-- icon size times their scale.
local function Spacing()
    return S.db.nameplates.spacing
end

-- Width of a line that holds exactly "count" icons.
local function LineSize(count, size)
    return count * size + (count - 1) * S.db.nameplates.spacing
end

local function SideSize(scale)
    return math.floor(S.db.nameplates.debuffSize * (scale or 1) + 0.5)
end
local ROW_GAP = 3      -- between the debuff rows and the buff rows above them
local SIDE_GAP = 4     -- between the health bar (or level badge) and the side icons
local HIDE_TIMER_FROM = 61

-- Offensive dispels of this client: buffs of these types can be removed by you.
local PURGE_SPELLS = {
    { types = { "Magic" }, spells = { 370, 8012 } },                        -- Purge (Shaman)
    { types = { "Magic" }, spells = { 527, 988 } },                         -- Dispel Magic (Priest)
    { types = { "Magic" }, spells = { 30449 } },                            -- Spellsteal (Mage)
    { types = { "Magic" }, spells = { 19505, 19731, 19734, 19736 }, pet = true }, -- Devour Magic (Felhunter)
    { types = { "Magic", "Enrage" }, spells = { 19801 } },                  -- Tranquilizing Shot (Hunter)
    { types = { "Enrage" }, spells = { 2908, 8955, 9901 } },                -- Soothe Animal (Druid)
}

local PlaceRows          -- defined with the layout below; the test mode uses it too
local sets = {}          -- unit token -> { frame, containers, preview }
local hookedNames = setmetatable({}, { __mode = "k" }) -- plate name font strings already hooked
local enemyFrames = setmetatable({}, { __mode = "k" }) -- plate unit frame -> true while styled as enemy
local generation = 0     -- raised when the settings change; older sets are rebuilt
local purgeAssets = {}   -- dispel type -> { asset = atlas }, for the types you can purge
local durationFormatter

local function DB()
    return S.db.nameplates
end

local function Supported()
    return AF and CreateFilterString and FlowDirection and AuraContainerSortMethod ~= nil
end

-- Helpers ------------------------------------------------------------------------------------------

local function Accessible(region)
    if not region then
        return false
    end
    local forbidden = region:IsForbidden()
    if S.IsSecret(forbidden) or forbidden then
        return false
    end
    if region.CanBeAccessedInContext then
        local ok, allowed = pcall(region.CanBeAccessedInContext, region)
        if not ok or S.IsSecret(allowed) or not allowed then
            return false
        end
    end
    return true
end

local function IsEnemy(unit)
    local canAttack = UnitCanAttack("player", unit)
    if S.IsSecret(canAttack) then
        return false
    end
    return canAttack and true or false
end

local function KnowsSpell(spellID, isPet)
    if IsSpellKnownOrOverridesKnown then
        return IsSpellKnownOrOverridesKnown(spellID, isPet)
    end
    return IsSpellKnown and IsSpellKnown(spellID, isPet)
end

function M:RefreshPurgeTypes()
    wipe(purgeAssets)
    for _, entry in ipairs(PURGE_SPELLS) do
        for _, spellID in ipairs(entry.spells) do
            if KnowsSpell(spellID, entry.pet) then
                for _, dispelType in ipairs(entry.types) do
                    purgeAssets[dispelType] = { asset = PURGE_ATLAS }
                end
                break
            end
        end
    end
end

-- A stable, sorted signature of purgeAssets' keys, to detect whether RefreshPurgeTypes actually
-- changed anything (pairs() order isn't guaranteed, so the keys are sorted before joining).
local function PurgeSignature()
    local keys = {}
    for dispelType in pairs(purgeAssets) do
        table.insert(keys, dispelType)
    end
    table.sort(keys)
    return table.concat(keys, ",")
end

local function GetDurationFormatter()
    if durationFormatter or not (C_StringUtil and C_StringUtil.CreateNumericRuleFormatter) then
        return durationFormatter
    end
    durationFormatter = C_StringUtil.CreateNumericRuleFormatter()
    durationFormatter:SetBreakpoints({
        { threshold = 0, format = "%d", step = 1, rounding = Enum.NumericRuleFormatRounding.Up },
        { threshold = HIDE_TIMER_FROM, format = " " }, -- long auras show no timer
    })
    return durationFormatter
end

-- Like the player's own auras: "45s", "8m", "2h" with a white number and the unit in the
-- client's yellow, rounded up as the client does. The client fills the text itself (the time can
-- be a protected value), so the format is set up through its number formatter.
local UNIT_COLOR = "|cffffd100"
local unitFormatter

local function GetUnitDurationFormatter()
    if unitFormatter or not (C_StringUtil and C_StringUtil.CreateNumericRuleFormatter) then
        return unitFormatter
    end
    local up = Enum.NumericRuleFormatRounding.Up
    local formatter = C_StringUtil.CreateNumericRuleFormatter()
    local ok = pcall(formatter.SetBreakpoints, formatter, {
        { threshold = 0, format = "%d" .. UNIT_COLOR .. "s|r", step = 1, rounding = up },
        { threshold = 60, format = "%d" .. UNIT_COLOR .. "m|r", step = 1, rounding = up, components = { { div = 60 } } },
        { threshold = 3600, format = "%d" .. UNIT_COLOR .. "h|r", step = 1, rounding = up, components = { { div = 3600 } } },
        { threshold = 86400, format = "%d" .. UNIT_COLOR .. "d|r", step = 1, rounding = up, components = { { div = 86400 } } },
    })
    unitFormatter = ok and formatter or nil
    return unitFormatter
end

-- Shared with Modules\BigDebuffs.lua, for a duration text in the same "8m" (white number,
-- yellow unit) format as the player's own auras.
M.GetUnitDurationFormatter = GetUnitDurationFormatter

-- Aura buttons -------------------------------------------------------------------------------------

-- Returns the four edge textures. thickness is in screen pixels.
local function AddBlackBorder(host, anchor, thickness)
    thickness = thickness or 1
    local edges = {}
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local edge = host:CreateTexture(nil, "OVERLAY", nil, 4)
        edge:SetColorTexture(1, 1, 1, 1)
        edge:SetVertexColor(0, 0, 0, 1)
        if side == "TOP" or side == "BOTTOM" then
            edge:SetPoint(side .. "LEFT", anchor, side .. "LEFT", 0, 0)
            edge:SetPoint(side .. "RIGHT", anchor, side .. "RIGHT", 0, 0)
            PixelUtil.SetHeight(edge, thickness)
        else
            edge:SetPoint("TOP" .. side, anchor, "TOP" .. side, 0, 0)
            edge:SetPoint("BOTTOM" .. side, anchor, "BOTTOM" .. side, 0, 0)
            PixelUtil.SetWidth(edge, thickness)
        end
        table.insert(edges, edge)
    end
    return edges
end

-- Debuff border colors by dispel type (physical debuffs: "None").
-- Debuffs without a type ("None", physical) get a red border.
local BORDER_SIZE = 2 -- pixels, like the player's own auras

-- Shared with Modules\Auras.lua, for the weapon-imbue cells it draws itself (see there) - the
-- same black border as every other aura icon, on a plain frame rather than a client aura button.
M.AddBlackBorder = AddBlackBorder
M.BORDER_SIZE = BORDER_SIZE

-- Darkened ~15% from the client's own raw debuff-type colors (requested live: the originals read
-- as too bright/neon next to a plain black-bordered buff) while keeping each type distinct. A
-- first pass darkened ~30%, confirmed live as too much.
local DISPEL_TYPES = { "None", "Magic", "Curse", "Disease", "Poison", "Bleed", "Enrage" }
local TYPE_COLORS = {
    None = { 0.68, 0.00, 0.00 },
    Magic = { 0.17, 0.51, 0.85 },
    Curse = { 0.51, 0.00, 0.85 },
    Disease = { 0.51, 0.34, 0.00 },
    Poison = { 0.00, 0.51, 0.00 },
    Bleed = { 0.68, 0.00, 0.00 },
}

local typeColorMap
local function TypeColorMap()
    if not typeColorMap and CreateColor then
        typeColorMap = {}
        for dispelType, color in pairs(TYPE_COLORS) do
            typeColorMap[dispelType] = CreateColor(color[1], color[2], color[3], 1)
        end
    end
    return typeColorMap
end

-- Buff borders are black; on buffs you can purge the glow replaces them. The client decides by
-- the buff's dispel type itself, so this works with protected values too.
local function HideEdgesWhenPurgeable(button, edges)
    if not CreateColor or not Enum.CustomAuraButtonDispelTypeTextureStyle then
        return
    end
    local colors = {}
    for _, dispelType in ipairs(DISPEL_TYPES) do
        colors[dispelType] = CreateColor(0, 0, 0, purgeAssets[dispelType] and 0 or 1)
    end
    for _, edge in ipairs(edges) do
        button:AddDispelTypeTexture(edge, {
            style = Enum.CustomAuraButtonDispelTypeTextureStyle.PreserveAsset,
            showWhenHarmful = false,
            showWhenHelpful = true,
            showWithoutDispelType = true,
            customDispelColorMap = colors,
        })
    end
end

-- The client colors the edges by the debuff's type itself (the type can be a protected value).
local function ColorEdgesByType(button, edges)
    local colors = TypeColorMap()
    if not colors or not Enum.CustomAuraButtonDispelTypeTextureStyle then
        return
    end
    for _, edge in ipairs(edges) do
        button:AddDispelTypeTexture(edge, {
            style = Enum.CustomAuraButtonDispelTypeTextureStyle.PreserveAsset,
            showWhenHarmful = true,
            showWhenHelpful = false,
            showWithoutDispelType = true,
            customDispelColorMap = colors,
        })
    end
end

-- A glowing frame around the icon; it pulses softly.
local function CreatePurgeGlow(host, button, size)
    local glow = host:CreateTexture(nil, "OVERLAY", nil, 7)
    glow:SetAtlas(PURGE_ATLAS)
    glow:SetPoint("TOPLEFT", button, "TOPLEFT", -size * 0.47, size * 0.46)
    glow:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", size * 0.47, -size * 0.46)
    local pulse = glow:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.45)
    fade:SetDuration(0.7)
    pulse:Play()
    return glow
end

-- Called by the client for every button a container creates; the look is fixed from here on.
-- style (optional, for other aura displays): typeBorders, purgeGlow, showDuration, durationSize,
-- mouse (tooltips), playerLook (texts placed and formatted like the player's own auras).
-- Without it the nameplate settings apply.
local function InitButton(button, size, helpful, style)
    style = style or {
        typeBorders = S.db.appearance.debuffTypeColorsNameplates,
        purgeGlow = DB().purgeGlow,
        showDuration = true,
        durationSize = math.max(8, math.floor(size * 0.45)),
    }
    button:SetSize(size, size)
    if button.SetFlattensRenderLayers then
        button:SetFlattensRenderLayers(true)
    end

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints(button)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    button:SetIcon(icon)

    local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cooldown:SetAllPoints(button)
    cooldown:SetReverse(true)
    cooldown:SetDrawBling(false)
    cooldown:SetHideCountdownNumbers(true)
    button:SetDurationCooldown(cooldown)

    local overlay = CreateFrame("Frame", nil, button)
    overlay:SetAllPoints(button)
    overlay:SetFrameLevel(cooldown:GetFrameLevel() + 1)
    -- Every icon has a black border; debuffs take their type's color, purgeable buffs the glow.
    -- Deliberately NOT run through S:Darken, even just for the plain black case: confirmed live
    -- (23x "Attempt to access forbidden object", Core.lua Paint via DarkMode:Refresh off a plain
    -- options slider move) that these buttons belong to the client's own secure AuraContainer/
    -- CustomAuraButtonTemplate hierarchy and can turn forbidden mid-session (combat taint) well
    -- after S:Darken's own IsForbidden() check at tracking time already passed - Paint() never
    -- re-checks it on later repaints, so this blew up the next time ANY setting triggered
    -- S:RepaintAll(). Same class of problem as MainActionBar/PetActionButton elsewhere in
    -- Modules\DarkMode.lua, just surfacing as a hard error instead of silent taint.
    local edges = AddBlackBorder(overlay, button, BORDER_SIZE)
    local purgeGlow = helpful and style.purgeGlow and next(purgeAssets) ~= nil
    if not helpful and style.typeBorders then
        ColorEdgesByType(button, edges)
    elseif purgeGlow then
        HideEdgesWhenPurgeable(button, edges)
    end

    -- playerLook: stacks in the top right and the duration at the bottom, both inside the icon in
    -- the duration font, like the player's own auras.
    local count
    if style.playerLook then
        count = overlay:CreateFontString(nil, "OVERLAY")
        count:SetFont(S:GetFont(), style.durationSize, "OUTLINE")
        count:SetPoint("TOPRIGHT", button, "TOPRIGHT", -1, -1)
    else
        count = overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
        count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 2, -1)
    end
    count:SetTextColor(1, 1, 1)
    button:SetApplicationCount(count)

    if style.showDuration then
        local timer = overlay:CreateFontString(nil, "OVERLAY")
        timer:SetFont(S:GetFont(), style.durationSize, "OUTLINE")
        timer:SetTextColor(1, 1, 1)
        local formatter
        if style.playerLook then
            timer:SetPoint("BOTTOM", button, "BOTTOM", 1, 1)
            formatter = GetUnitDurationFormatter()
        else
            timer:SetPoint("CENTER", button, "CENTER", 0, 0)
            formatter = GetDurationFormatter()
        end
        button:SetDurationText(timer, formatter and { textFormatter = formatter } or {})
    end

    if purgeGlow and Enum.CustomAuraButtonDispelTypeTextureStyle then
        local glow = CreatePurgeGlow(overlay, button, size)
        button:AddDispelTypeTexture(glow, {
            style = Enum.CustomAuraButtonDispelTypeTextureStyle.CustomAsset,
            showWhenHarmful = false,
            showWhenHelpful = true,
            showWithoutDispelType = false,
            customDispelAssetMap = purgeAssets,
        })
    end

    if button.SetCancelAuraButtons then
        button:SetCancelAuraButtons(nil)
    end
    if style.mouse then
        -- Tooltips on hover, like the client's own aura icons.
        if button.SetTooltipAnchorPoint then
            button:SetTooltipAnchorPoint("ANCHOR_BOTTOMRIGHT", 0, 0)
        end
        return
    end
    -- No tooltips: the icons must not catch the clicks meant for the nameplate.
    if button.SetHideTooltipInCombat then
        button:SetHideTooltipInCombat(true)
    end
    button:EnableMouse(false)
end

-- Shared with the target / focus auras (Modules\UnitAuras.lua).
M.InitAuraButton = InitButton

-- Containers ---------------------------------------------------------------------------------------

-- groups: list of { key, filter, max, candidateFilters }
local function CreateContainer(groups, size, helpful, flowPoint, horizontal, vertical, lineSize)
    local container = CreateFrame("AuraContainer", nil, UIParent, "CustomAuraContainerTemplate")
    container:SetEnabled(false)
    container:Hide()
    if container.SetFlattensRenderLayers then
        container:SetFlattensRenderLayers(true)
    end
    container:SetFlowLayoutAnchorPoint(flowPoint)
    container:SetFlowLayoutGrowthDirection(horizontal, vertical)
    if lineSize then
        container:SetFlowLayoutMaximumLineSize(lineSize)
    end
    for index, group in ipairs(groups) do
        container:AddAuraGroup(group.key, group.filter, {
            maxFrameCount = group.max,
            sortMethod = AuraContainerSortMethod.Default,
            sortDirection = AuraContainerSortDirection.Normal,
            candidateFilters = group.candidateFilters,
            initializeFrame = function(button)
                InitButton(button, size, helpful)
            end,
            layout = {
                elementSpacing = Spacing(),
                lineSpacing = Spacing(),
                elementWidth = size,
                elementHeight = size,
                layoutIndex = index,
            },
        })
    end
    return container
end

local function BuildContainers()
    local db = DB()
    local mine = db.onlyMyDebuffs and AF.Player or nil
    local function Filter(...)
        local parts = {}
        for i = 1, select("#", ...) do
            local part = select(i, ...)
            if part then
                table.insert(parts, part)
            end
        end
        return CreateFilterString(unpack(parts))
    end
    local notCC = "!" .. AF.CrowdControl
    local notBig, notExternal, notImportant = "!" .. AF.BigDefensive, "!" .. AF.ExternalDefensive, "!" .. AF.Important

    local containers = {}
    -- Crowd control: right of the bar, in one line growing right.
    local ccSize = SideSize(db.ccScale)
    containers.cc = CreateContainer({
        { key = "CC", filter = Filter(AF.Harmful, AF.IncludeNameplateOnly, AF.CrowdControl), max = db.ccMax },
    }, ccSize, false, "TOPLEFT", FlowDirection.Right, FlowDirection.Down, LineSize(db.ccMax, ccSize))
    -- Important buffs: left of the bar, in one line growing left; big defensives first, then
    -- external defensives, then other important buffs.
    local importantSize = SideSize(db.importantScale)
    containers.important = CreateContainer({
        { key = "DefBig", filter = Filter(AF.Helpful, AF.IncludeNameplateOnly, AF.BigDefensive), max = db.importantMax },
        { key = "DefExt", filter = Filter(AF.Helpful, AF.IncludeNameplateOnly, notBig, AF.ExternalDefensive), max = db.importantMax },
        { key = "Important", filter = Filter(AF.Helpful, AF.IncludeNameplateOnly, notBig, notExternal, AF.Important), max = db.importantMax },
        -- Excludes the same three categories the other groups above already claim - without that,
        -- a spell on this explicit list that Blizzard also tags BigDefensive/ExternalDefensive/
        -- Important (e.g. Blessing of Protection, both here and ExternalDefensive) matched two
        -- groups at once and rendered twice (confirmed live on Modules\PartyFrames.lua's identical
        -- setup).
        { key = "Extra", filter = Filter(AF.Helpful, AF.IncludeNameplateOnly, notBig, notExternal, notImportant), max = db.importantMax,
            candidateFilters = { includeSpellIDs = EXTRA_IMPORTANT_SPELLS } },
    }, importantSize, true, "TOPRIGHT", FlowDirection.Left, FlowDirection.Down, LineSize(db.importantMax, importantSize))
    -- Debuffs: rows above the bar; a new row starts after "per row" icons and goes on top.
    containers.debuffs = CreateContainer({
        { key = "Debuffs", filter = Filter(AF.Harmful, AF.IncludeNameplateOnly, mine, notCC), max = db.debuffPerRow * db.debuffRows },
    }, db.debuffSize, false, "BOTTOMLEFT", FlowDirection.Right, FlowDirection.Up, LineSize(db.debuffPerRow, db.debuffSize))
    -- Remaining buffs: rows above the debuffs.
    containers.buffs = CreateContainer({
        { key = "Buffs", filter = Filter(AF.Helpful, AF.IncludeNameplateOnly, notBig, notExternal, notImportant), max = db.buffPerRow * db.buffRows },
    }, db.buffSize, true, "BOTTOMLEFT", FlowDirection.Right, FlowDirection.Up, LineSize(db.buffPerRow, db.buffSize))
    return containers
end

-- The level badge sits right of the bar; crowd control goes right of it.
local function RightAnchor(frame, unit)
    local level = frame.PlayerLevelDiffFrame
    if level and Accessible(level) and level:IsShown() and (not level.ShouldDisplay or level:ShouldDisplay(unit)) then
        return level
    end
    return frame.HealthBarsContainer
end

-- The debuff row above the bar and the buff row above it, from the left or centered.
PlaceRows = function(debuffs, buffs, bar)
    local db = DB()
    debuffs:ClearAllPoints()
    buffs:ClearAllPoints()
    if db.centerAuras then
        debuffs:SetPoint("BOTTOM", bar, "TOP", db.debuffX, db.debuffY)
        buffs:SetPoint("BOTTOM", debuffs, "TOP", 0, ROW_GAP)
    else
        debuffs:SetPoint("BOTTOMLEFT", bar, "TOPLEFT", db.debuffX, db.debuffY)
        buffs:SetPoint("BOTTOMLEFT", debuffs, "TOPLEFT", 0, ROW_GAP)
    end
end

local function PlaceContainers(set, frame, unit)
    local db = DB()
    local bar = frame.HealthBarsContainer
    local containers = set.containers

    local cc = containers.cc
    cc:ClearAllPoints()
    cc:SetPoint("TOPLEFT", RightAnchor(frame, unit), "RIGHT", SIDE_GAP + db.ccX, SideSize(db.ccScale) / 2 + db.ccY)

    local important = containers.important
    important:ClearAllPoints()
    important:SetPoint("TOPRIGHT", bar, "LEFT", -SIDE_GAP + db.importantX, SideSize(db.importantScale) / 2 + db.importantY)

    -- An empty container is one pixel tall, so the buffs drop down when there are no debuffs.
    -- Centered: a container is as wide as its icons, so anchoring its middle centers the rows.
    PlaceRows(containers.debuffs, containers.buffs, bar)
end

-- Name ---------------------------------------------------------------------------------------------

local placingName = false

-- Enemy-only: PlaceName/HookName are called from M:Bind's enemy-gated section further down ("if
-- not (db.enabled and enemy) then ... return end" runs first), so neither of these has ever once
-- executed for a friendly unit - confirmed live the hard way, across several fix attempts here
-- that all turned out to be editing dead code for the friendly-NPC-name-only bug (see
-- ApplyNPCNameOnlyPosition below for the actual, unconditional fix for that). This pair stays
-- exactly what it always was: the enemy nameX/nameY repositioning feature.
local function PlaceName(frame)
    local name = frame.name
    if not name or not Accessible(name) or placingName then
        return
    end
    placingName = true
    name:ClearAllPoints()
    name:SetPoint("BOTTOM", frame.HealthBarsContainer, "TOP", DB().nameX, DB().nameY)
    placingName = false
end

local function HookName(frame)
    local name = frame.name
    if not name or hookedNames[name] or not Accessible(name) then
        return
    end
    hookedNames[name] = true
    -- The client re-anchors the name when it updates the plate; ours goes back on.
    hooksecurefunc(name, "SetPoint", function()
        if placingName or not enemyFrames[frame] then
            return
        end
        local db = DB()
        if db.enabled then
            pcall(PlaceName, frame)
        end
    end)
end

-- A friendly NPC's name sits way off-center once friendlyNameOnly fades its HealthBarsContainer
-- to invisible (see ApplyNPCNameOnlyAlpha below) - confirmed via BetterBlizzPlates' own
-- ApplyFakeNamePosition source: it explicitly stops anchoring the name to HealthBarsContainer the
-- moment the health bar goes alpha-0 for this same case (its own "barHidden" branch), switching to
-- the plate itself instead, never to the now-hidden bar. frame itself is never hidden, so it's a
-- stable reference regardless of fade state. This has to run unconditionally, not through
-- PlaceName/HookName above (those are enemy-only - see their own comment) - called straight from
-- M:Bind alongside ApplyNPCNameOnlyAlpha/ApplyNPCDescription, both already unconditional. The Y
-- offset is a first estimate (BBP's own equivalent constant is tuned for its own frame geometry,
-- not transferable) - confirm live and adjust if the name sits at the wrong height once centering
-- is fixed.
local NAME_ONLY_TOP_OFFSET = -12
local placingNPCName = false
local npcNamePositionHooked = setmetatable({}, { __mode = "k" })

-- :IsFriend() only recognizes reaction >= 5 (green) - a permanently neutral, unattackable unit
-- (reaction 4, yellow - e.g. a training dummy) never qualifies, even though it behaves just like a
-- friendly NPC and should get the same name-only treatment. Confirmed live via /smuve dump on a
-- Theramore Combat Dummy: reaction=4 canAttack=false, and it kept its full health-bar nameplate.
-- "can't attack it" is the real signal here, not strict friendliness - this still excludes an
-- aggressive neutral mob (canAttack=true), which keeps its full nameplate as a hostile one would.
local function IsNonHostileNPC(frame)
    if frame:IsFriend() then
        return true
    end
    local unit = frame.unit
    if not unit then
        return false
    end
    local canAttack = UnitCanAttack("player", unit)
    if S.IsSecret(canAttack) then
        return false
    end
    return not canAttack
end

local function ApplyNPCNameOnlyPosition(frame)
    local name = frame.name
    if not name or not Accessible(name) or placingNPCName then
        return
    end
    -- placingNPCName is a single flag shared by every plate, not per-frame - wrapping the whole
    -- body in pcall means a throw from :IsFriend()/:IsPlayer() (e.g. a secret value on a
    -- sufficiently restricted plate) can't leave it stuck true forever, which would otherwise
    -- silently disable this for every other nameplate for the rest of the session.
    pcall(function()
        local show = IsNonHostileNPC(frame) and not frame:IsPlayer() and DB().friendlyNameOnly
        if not show then
            return
        end
        placingNPCName = true
        local db = DB()
        name:ClearAllPoints()
        -- Confirmed live: the description (a fresh, auto-sized SmuveUI fontstring) landed
        -- correctly centered while the name didn't, even anchored to the same frame-center point
        -- - meaning the anchor itself was fine and frame.name's own FontString box is wider than
        -- its text and left-justified, so the glyphs render off-center within their own box
        -- regardless of where that box's anchor point sits. Same fix as RepositionCastBarText uses
        -- for castBar.CastTargetNameText, for the identical reason: SetWidth(0) makes the box
        -- auto-size to the text instead of keeping whatever fixed width Blizzard's template gave
        -- it, so a center anchor actually centers it.
        name:SetJustifyH("CENTER")
        name:SetWidth(0)
        name:SetPoint("TOP", frame, "TOP", db.nameX, NAME_ONLY_TOP_OFFSET)
        placingNPCName = false
    end)
    placingNPCName = false
    if not npcNamePositionHooked[name] then
        npcNamePositionHooked[name] = true
        -- The client re-anchors/re-widens the name on its own layout passes; ours goes back on.
        -- Watches SetWidth too, not just SetPoint - a fix that only reasserted the anchor left
        -- SetWidth(0) getting silently reverted with no visible effect, since the client resets
        -- the width through a separate call a SetPoint-only hook never caught.
        hooksecurefunc(name, "SetPoint", function()
            if placingNPCName then
                return
            end
            pcall(ApplyNPCNameOnlyPosition, frame)
        end)
        hooksecurefunc(name, "SetWidth", function()
            if placingNPCName then
                return
            end
            pcall(ApplyNPCNameOnlyPosition, frame)
        end)
    end
end

-- The client's own nameplate auras are hidden while ours are shown.
local function SetDefaultAurasShown(frame, shown)
    local auras = frame.AurasFrame
    if auras and Accessible(auras) then
        auras:SetAlpha(shown and 1 or 0)
    end
end

-- Test mode ----------------------------------------------------------------------------------------
-- Real containers only show real auras, so the test mode draws stand-in icons in the same places.

local SAMPLE_ICONS = {
    debuffs = { 136207, 136139, 132204 },        -- Shadow Word: Pain (Magic), Curse of Agony (Curse), Serpent Sting (Poison)
    buffs = { 135987, 132333 },                  -- Power Word: Fortitude (Magic), Battle Shout (no type)
    important = { 135896, 135964 },              -- Divine Shield (can't be purged), Blessing of Protection (Magic)
    cc = { 136071, 132114 },                     -- Polymorph (Magic), Bash (no type)
}
-- Which sample buffs can be purged (they show the purge glow).
local SAMPLE_PURGEABLE = {
    buffs = { true, false },
    important = { false, true },
}
-- Dispel types of the sample debuffs (for their colored borders).
local SAMPLE_TYPES = {
    debuffs = { "Magic", "Curse", "Poison" },
    cc = { "Magic", "None" },
}

-- typeColorsEnabled: which module's own toggle applies - defaults to the nameplates' one, since
-- this is this module's own preview icon; callers for another module's preview (e.g. the target/
-- focus auras' test mode in Modules\UnitAuras.lua) pass their own setting explicitly instead.
local function PreviewIcon(holder, size, texture, purgeable, dispelType, typeColorsEnabled)
    if typeColorsEnabled == nil then
        typeColorsEnabled = S.db.appearance.debuffTypeColorsNameplates
    end
    local icon = CreateFrame("Frame", nil, holder)
    icon:SetSize(size, size)
    local art = icon:CreateTexture(nil, "ARTWORK")
    art:SetAllPoints()
    art:SetTexture(texture)
    art:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local edges = AddBlackBorder(icon, icon, BORDER_SIZE)
    local color = dispelType and typeColorsEnabled and TYPE_COLORS[dispelType]
    for _, edge in ipairs(edges) do
        if purgeable then
            edge:SetVertexColor(0, 0, 0, 0)
        elseif color then
            edge:SetVertexColor(color[1], color[2], color[3], 1)
        end
    end
    local timer = icon:CreateFontString(nil, "OVERLAY")
    timer:SetFont(S:GetFont(), math.max(8, math.floor(size * 0.45)), "OUTLINE")
    timer:SetPoint("CENTER")
    timer:SetText(math.random(3, 25))
    if purgeable then
        CreatePurgeGlow(icon, icon, size)
    end
    return icon
end

-- Shared with the target / focus auras' own test mode (Modules\UnitAuras.lua).
M.PreviewIcon = PreviewIcon

-- A block of stand-in icons laid out like the matching container: "count" icons, "perRow" per
-- line, new lines above (growUp) or below; lines grow to the left with growLeft. The sample
-- textures, types and purgeable flags repeat.
local function PreviewBlock(holder, sample, types, size, count, perRow, growLeft, growUp, purgeable)
    local spacing = Spacing()
    local lines = math.ceil(count / perRow)
    local block = CreateFrame("Frame", nil, holder)
    block:SetSize(math.max(1, LineSize(math.min(count, perRow), size)), math.max(1, lines * size + (lines - 1) * spacing))
    for index = 1, count do
        local which = (index - 1) % #sample + 1
        local icon = PreviewIcon(block, size, sample[which], purgeable and purgeable[which], types and types[which])
        local x = ((index - 1) % perRow) * (size + spacing)
        local y = math.floor((index - 1) / perRow) * (size + spacing)
        if growUp then
            icon:SetPoint("BOTTOMLEFT", block, "BOTTOMLEFT", x, y)
        elseif growLeft then
            icon:SetPoint("TOPRIGHT", block, "TOPRIGHT", -x, -y)
        else
            icon:SetPoint("TOPLEFT", block, "TOPLEFT", x, -y)
        end
    end
    return block
end

local function ShowPreview(set, frame, unit)
    local db = DB()
    if set.preview and set.preview.generation ~= generation then
        set.preview:Hide()
        set.preview = nil
    end
    if not set.preview then
        local holder = CreateFrame("Frame", nil, frame)
        holder:SetAllPoints(frame)
        holder:SetFrameLevel(frame:GetFrameLevel() + 20)
        holder.generation = generation
        holder.cc = PreviewBlock(holder, SAMPLE_ICONS.cc, SAMPLE_TYPES.cc, SideSize(db.ccScale), db.ccMax, db.ccMax)
        holder.important = PreviewBlock(holder, SAMPLE_ICONS.important, nil, SideSize(db.importantScale),
            db.importantMax, db.importantMax, true, false, db.purgeGlow and SAMPLE_PURGEABLE.important)
        holder.debuffs = PreviewBlock(holder, SAMPLE_ICONS.debuffs, SAMPLE_TYPES.debuffs, db.debuffSize,
            db.debuffPerRow * db.debuffRows, db.debuffPerRow, false, true)
        holder.buffs = PreviewBlock(holder, SAMPLE_ICONS.buffs, nil, db.buffSize,
            db.buffPerRow * db.buffRows, db.buffPerRow, false, true, db.purgeGlow and SAMPLE_PURGEABLE.buffs)
        set.preview = holder
    end
    local holder, bar = set.preview, frame.HealthBarsContainer
    holder.cc:ClearAllPoints()
    holder.cc:SetPoint("TOPLEFT", RightAnchor(frame, unit), "RIGHT", SIDE_GAP + db.ccX, SideSize(db.ccScale) / 2 + db.ccY)
    holder.important:ClearAllPoints()
    holder.important:SetPoint("TOPRIGHT", bar, "LEFT", -SIDE_GAP + db.importantX, SideSize(db.importantScale) / 2 + db.importantY)
    PlaceRows(holder.debuffs, holder.buffs, bar)
    holder:Show()
end

-- Size and border ----------------------------------------------------------------------------------

-- Width: the client's nameplate size, shared by all plates (the health bar spans it). The client
-- sets its own size again when its nameplate options change, so ours goes back on after that.
local applyingWidth = false

function M:GetWidth()
    local width = DB().width
    if width then
        return width
    end
    local current = C_NamePlate.GetNamePlateSize and C_NamePlate.GetNamePlateSize()
    return (current and not S.IsSecret(current)) and math.floor(current + 0.5) or 150
end

function M:ApplyWidth()
    local width = DB().width
    if not width or not (C_NamePlate.SetNamePlateSize and C_NamePlate.GetNamePlateSize) then
        return
    end
    if InCombatLockdown() then
        self.widthPending = true
        return
    end
    self.widthPending = false
    local currentWidth, currentHeight = C_NamePlate.GetNamePlateSize()
    if S.IsSecret(currentWidth) or S.IsSecret(currentHeight) then
        return
    end
    if not currentWidth or math.abs(currentWidth - width) > 0.5 then
        applyingWidth = true
        pcall(C_NamePlate.SetNamePlateSize, width, currentHeight or 45)
        applyingWidth = false
    end
end

-- Height: each plate's health bar; the client sets it again on updates, ours goes back on.
local barHeightHooked = setmetatable({}, { __mode = "k" })
local settingHeight = false

function M:GetBarHeight()
    return DB().barHeight or 15
end

local function ApplyBarHeight(frame)
    local height = DB().barHeight
    local bars = frame.HealthBarsContainer
    if not height or not bars or not Accessible(bars) or settingHeight then
        return
    end
    if not barHeightHooked[bars] then
        barHeightHooked[bars] = true
        hooksecurefunc(bars, "SetHeight", function(self)
            if not settingHeight and DB().barHeight then
                pcall(ApplyBarHeight, frame)
            end
        end)
    end
    settingHeight = true
    bars:SetHeight(height)
    settingHeight = false
end

-- Dark mode: on this client the plate's border is the health bar's background texture (it
-- reaches out around the bar). The target highlight is darkened less, so the target stays
-- visible. The level badge's ring (playerLevelDiffIcon) keeps its own color dimmed rather than
-- flattened to gray - confirmed live that flattening it made both the level number AND the skull
-- icon a way-higher-level target shows in its place unreadable/wrong-colored. Same treatment as
-- the elite portrait ring on the target/focus frame (Modules\DarkMode.lua).
local TARGET_HIGHLIGHT_OFFSET = 0.5
local LEVEL_DIFF_OFFSET = 0.2

local function DarkenBorder(frame)
    local healthBar = frame.HealthBarsContainer and frame.HealthBarsContainer.healthBar
    if healthBar and Accessible(healthBar) then
        S:Darken(healthBar.bgTexture)
        S:Darken(healthBar.selectedBorder, TARGET_HIGHLIGHT_OFFSET)
    end
    local level = frame.PlayerLevelDiffFrame
    if level and Accessible(level) and level.playerLevelDiffIcon then
        S:Darken(level.playerLevelDiffIcon, LEVEL_DIFF_OFFSET, nil, true)
        -- The level badge's own "this is your target" border (selectedBorder, separate from
        -- playerLevelDiffIcon) was never darkened at all - confirmed live via /smuve dump it was
        -- still full white/native brightness while the health bar's own selectedBorder right next
        -- to it was already dimmed, which is exactly the mismatch this fixes: same treatment as
        -- that one, not the hue-preserving one playerLevelDiffIcon gets above.
        if level.selectedBorder then
            S:Darken(level.selectedBorder, TARGET_HIGHLIGHT_OFFSET)
        end
    end
end

-- Health bar color -----------------------------------------------------------------------------
-- Same class-color-first-then-reaction priority as the player/target/focus frames (Modules\
-- UnitFrames.lua, not shared from there since every other module here duplicates this small a
-- bit of class color lookup too, e.g. LootRoll.lua, Tooltip.lua). Blizzard's own nameplate color
-- doesn't always reflect class color (a PvP-flagged enemy player's bar can come back a plain
-- reaction color instead), so it's applied here too and kept on by re-coloring whenever the
-- client changes the bar's color back.

local REACTION_FALLBACK = {
    [1] = { r = 0.8, g = 0.13, b = 0.13 }, [2] = { r = 0.8, g = 0.13, b = 0.13 }, [3] = { r = 0.75, g = 0.27, b = 0 },
    [4] = { r = 0.9, g = 0.7, b = 0 }, [5] = { r = 0, g = 0.6, b = 0.1 }, [6] = { r = 0, g = 0.6, b = 0.1 },
    [7] = { r = 0, g = 0.6, b = 0.1 }, [8] = { r = 0, g = 0.6, b = 0.1 },
}

local function PlateClassColor(unit)
    local exists = UnitExists(unit)
    if S.IsSecret(exists) or not exists then
        return nil
    end
    local isPlayer = UnitIsPlayer(unit)
    if S.IsSecret(isPlayer) or not isPlayer then
        return nil
    end
    -- UnitClassBase, not UnitClass, and no issecretvalue gate on its result before using it -
    -- confirmed via BetterBlizzFrames' own forever-build class-color helper that
    -- C_ClassColor.GetClassColor tolerates a secret class token and still hands back a usable
    -- color table (see Modules\UnitFrames.lua's own ClassColor for the full story - this was the
    -- fix for a target-of-target coloring bug, applied here too since it's the same pattern).
    local class = UnitClassBase(unit)
    if class == nil then
        return nil
    end
    return (C_ClassColor and C_ClassColor.GetClassColor(class)) or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class])
end

local function PlateReactionColor(unit)
    local exists = UnitExists(unit)
    if S.IsSecret(exists) or not exists then
        return nil
    end
    local reaction = UnitReaction(unit, "player")
    if not reaction or S.IsSecret(reaction) then
        return nil
    end
    return (FACTION_BAR_COLORS and FACTION_BAR_COLORS[reaction]) or REACTION_FALLBACK[reaction]
end

-- Distinct from REACTION_FALLBACK's red/orange/yellow/green and from SPECIAL_GRAYS, so it reads
-- as its own "you're fine" signal rather than a shade of an existing reaction color.
local AGGRO_TINT_COLOR = { r = 0.3, g = 0.7, b = 1.0 }

local function PlayerRole()
    local role = UnitGroupRolesAssigned("player")
    if S.IsSecret(role) then
        return nil
    end
    return role
end

-- GetSpecializationRole(GetSpecialization()) is not used here - confirmed via EllesmereUI's own
-- Forever-specific fallback path that WoW Forever doesn't populate meaningful spec-role data, so
-- UnitGroupRolesAssigned is the only reliable source on this client (see specs\015-nameplate-
-- aggro-tint\research.md).
--
-- The second return ("status") is used rather than just the first ("isTanking") because it's the
-- same finer-grained signal the default UI's own threat warning colors are built from: nil/0 (low
-- threat), 1 (over 100% threat but not yet the target - about to pull aggro), 2 (the target, but
-- insecurely - another unit is about to pull it away), 3 (the target, securely). isTanking alone
-- only distinguishes {0,1} from {2,3}, which misses the early-warning cases (status 1 and 2) this
-- feature exists for. A mob with no threat table entry at all (not in combat with anyone)
-- legitimately returns nil for status - that's "no threat", the same as 0, not "unknown".

-- A rolling history of every blue/not-blue CHANGE, read back by /smuve dump's debug.aggroTintLog.
-- A single live snapshot can't catch a case reported after the fact ("it was wrong a moment
-- ago") - by the time the dump runs, the state has already moved on. Logging every evaluation
-- (rather than just changes) was tried first and confirmed live to flood the buffer within about
-- a second of combat - UNIT_THREAT_LIST_UPDATE fires constantly for every unit in every nearby
-- fight, so a fixed-size log of every repaint evicts the one actually-interesting transition long
-- before anyone notices something's wrong and runs the dump. Deduping by UnitGUID was tried next
-- and confirmed live to still log every single call unchanged - UnitGUID is itself secret on a
-- nameplate unit in combat on this client, so the "is this a real change" check silently never
-- activated. The unit token itself (a plain string like "nameplate7", never secret) is used
-- instead; it's reused for a different mob eventually, but not within the same instant a repaint
-- burst fires, which is the only thing this dedup needs to survive.
S.aggroTintLog = S.aggroTintLog or {}
local AGGRO_TINT_LOG_CAP = 60
local aggroTintEntryByUnit = {} -- unit token -> its current (most recent) log entry table

local function LogSafe(value)
    if S.IsSecret(value) then
        return "<secret>"
    end
    return tostring(value)
end

-- decision is "blue", "normal", or the name of whichever early-exit gate fired (e.g.
-- "not-in-combat") - every exit point below logs, not just the final success path, because a
-- bail-out is exactly as likely to be "what actually happened" as a resolved blue/normal verdict,
-- and silently skipping those was confirmed live to make real bail-outs invisible in this log.
-- Entries track a first/last timestamp rather than being one-shot: a decision that repeats on
-- every subsequent evaluation (e.g. a mob stuck on "secret-threat" for the rest of a fight)
-- updates its existing entry's "last" time in place instead of silently vanishing into dedup, so
-- the dump can show whether a state was momentary or persisted - confirmed live as the open
-- question the first version of this log (plain strings, no duration) couldn't answer.
local function LogAggroTint(unit, decision, role, status, shared)
    local now = GetTime()
    local entry = aggroTintEntryByUnit[unit]
    if entry and entry.decision == decision then
        entry.last = now
        return
    end
    entry = {
        unit = unit, decision = decision, role = tostring(role),
        status = LogSafe(status), shared = LogSafe(shared),
        name = LogSafe(UnitName(unit)), first = now, last = now,
    }
    aggroTintEntryByUnit[unit] = entry
    local log = S.aggroTintLog
    table.insert(log, entry)
    while #log > AGGRO_TINT_LOG_CAP do
        table.remove(log, 1)
    end
end

-- A damage dealer's or healer's "you're fine" signal only means something while someone else
-- could be holding the mob instead - a group, or a pet out. Solo with neither, being on a mob's
-- own threat table at all already means the player is the only possible target; there's no
-- "safe while someone else holds it" state left to report. Ported from EllesmereUI's
-- EUI_Nameplates_Colors.lua (ThreatShared()) after confirming via CLAUDE.md's Reference Addons
-- policy that it already solves this exact case - see specs\015-nameplate-aggro-tint\research.md
-- Addendum 9 for the two prior (reverted) attempts this replaces.
local function ThreatShared()
    local inGroup = IsInGroup()
    if S.IsSecret(inGroup) then
        return false
    end
    if inGroup then
        return true
    end
    local petExists = UnitExists("pet")
    if S.IsSecret(petExists) then
        return false
    end
    return petExists and true or false
end

-- The mob's own threat situation goes secret for sustained stretches inside a dungeon/raid (see
-- the comment below) - but "leave the bar alone" while secret isn't actually enough on its own,
-- confirmed live: Blizzard's own health-driven repaint (CompactUnitFrame's native
-- SetStatusBarColor call, which fires on every hit the mob takes - constant during combat) runs
-- BEFORE our hooksecurefunc callback, overwriting the bar with its own default reaction color
-- first. "Leaving it alone" on our end just means we don't fight back against that overwrite, so
-- it was losing that race almost every hit, not occasionally. The actual fix: remember the last
-- resolved blue/not-blue verdict per unit and keep ACTIVELY RE-ASSERTING it while secret, the same
-- way the non-secret path already wins this exact race every time by repainting after every
-- Blizzard-triggered call via the same hook.
local aggroTintLastBlue = {} -- unit token -> last resolved blue boolean, reset when the unit stops being a live hostile-in-combat candidate

local function AggroTintColor(unit)
    if not DB().aggroTint then
        return nil
    end
    local exists = UnitExists(unit)
    if S.IsSecret(exists) or not exists then
        aggroTintLastBlue[unit] = nil
        LogAggroTint(unit, "no-exists")
        return nil
    end
    local isPlayer = UnitIsPlayer(unit)
    if S.IsSecret(isPlayer) or isPlayer then
        aggroTintLastBlue[unit] = nil
        LogAggroTint(unit, "is-player")
        return nil
    end
    local reaction = UnitReaction(unit, "player")
    if not reaction or S.IsSecret(reaction) or reaction > 3 then
        aggroTintLastBlue[unit] = nil
        LogAggroTint(unit, "not-hostile")
        return nil
    end
    -- Only meaningful mid-fight: an idle, unpulled mob has no threat situation at all, which would
    -- otherwise read as status 0 ("safe") and tint it blue despite there being no fight to be safe
    -- in yet. Gating on the mob's own combat state (rather than the player's) still tints it
    -- correctly once the mob is engaged by anyone, even before the player personally has threat.
    local inCombat = UnitAffectingCombat(unit)
    if S.IsSecret(inCombat) or not inCombat then
        aggroTintLastBlue[unit] = nil
        LogAggroTint(unit, "not-in-combat")
        return nil
    end
    -- Confirmed live: inside a dungeon/raid (an "addon-restricted map"), WoW itself keeps
    -- UnitDetailedThreatSituation's values secret for 10-30+ seconds at a stretch, with only a
    -- momentary readable window right as each pull starts - a platform restriction, not a bug.
    -- Switched to the plain, non-Detailed UnitThreatSituation below instead: EllesmereUI's
    -- EUI_Nameplates_Colors.lua reads and compares it with no secrecy guard at all (see research.md
    -- Addendum 9), unlike ThreatPlates, whose own compatibility notes claim this sibling is
    -- secret too - conflicting claims from two working reference addons, so this still guards it
    -- defensively below rather than trusting either one outright.
    local role = PlayerRole()
    local status = UnitThreatSituation("player", unit)
    if S.IsSecret(status) then
        LogAggroTint(unit, "secret-threat", role)
        return aggroTintLastBlue[unit] and AGGRO_TINT_COLOR or nil
    end
    -- Not on this mob's own threat table at all (nil) is an even safer signal than status 0 (on
    -- the table, just low) - confirmed live as the Fade bug: dropping threat low enough to fall
    -- off the table entirely kept showing the normal/red color instead of blue, because this used
    -- to early-return nil (no override) here instead of treating it as "safe" like status 0.
    status = status or 0
    if role == nil then
        LogAggroTint(unit, "no-role", role, status)
        return aggroTintLastBlue[unit] and AGGRO_TINT_COLOR or nil
    end
    local blue, shared
    if role == "TANK" then
        -- Securely tanking (3) is fine; insecurely tanking (2) warns the tank they may be about
        -- to lose the mob, same as not tanking it at all (0/1).
        blue = (status == 3)
    else
        -- A pet attacking the same mob, reported live: sending the pet in first correctly showed
        -- blue, but the tint never switched back once the mob's target flipped onto the player -
        -- two different fixes for that were tried (see research.md Addendum 9), both reasoned
        -- from secrecy workarounds and both wrong in different ways once tested live. This
        -- sidesteps the secrecy question for the pet case entirely, ported from EllesmereUI:
        -- a "you're fine" signal only means something when someone else (a group, or a pet)
        -- could be holding the mob instead of the player. Solo with neither, being on the threat
        -- table at all already means the player is the only possible target - showing "fine"
        -- there would be true but empty.
        --
        -- status == 0 only, not < 2: status 1 means over-100% relative threat but not yet the
        -- mob's actual target - the early warning this feature exists for (see research.md's
        -- original Decision, sourced from Blizzard's documented status semantics). A stray "< 2"
        -- introduced while porting this from EllesmereUI showed blue there instead, confirmed
        -- live holding for 16+ seconds on a Healer about to pull aggro.
        shared = ThreatShared()
        blue = shared and (status == 0)
    end
    aggroTintLastBlue[unit] = blue
    LogAggroTint(unit, blue and "blue" or "normal", role, status, shared)
    return blue and AGGRO_TINT_COLOR or nil
end

local function PlateBarColor(unit)
    local appearance = S.db.appearance
    return AggroTintColor(unit) or (appearance.classColors and PlateClassColor(unit)) or (appearance.reactionColors and PlateReactionColor(unit)) or nil
end

-- Tapped by another player (you can't loot/get credit), dead, or disconnected: the client grays
-- the health bar itself (CompactUnitFrame_UpdateHealthColor: 0.9,0.9,0.9 tapped, 0.5,0.5,0.5
-- dead/offline) before our own color below would otherwise overwrite it. UnitIsTapDenied can't
-- be read here to detect that directly - a secret value in combat, same class of problem as
-- Modules\ActionBars.lua's range check - so instead this reads the color the client just set and
-- leaves it alone when it already matches one of those two grays.
local SPECIAL_GRAYS = { { 0.9, 0.9, 0.9 }, { 0.5, 0.5, 0.5 } }

local function MatchesSpecialGray(r, g, b)
    if S.IsSecret(r) or S.IsSecret(g) or S.IsSecret(b) then
        return false
    end
    for _, gray in ipairs(SPECIAL_GRAYS) do
        if math.abs(r - gray[1]) < 0.01 and math.abs(g - gray[2]) < 0.01 and math.abs(b - gray[3]) < 0.01 then
            return true
        end
    end
    return false
end

local barPainting = false
local barColorHooked = setmetatable({}, { __mode = "k" }) -- health bar -> true
local barUnit = setmetatable({}, { __mode = "k" })         -- health bar -> its current unit token
local barFrame = setmetatable({}, { __mode = "k" })        -- health bar -> its nameplate frame
-- Forward-declared: defined further below, but ApplyBarColor's hook (right below) needs to call
-- it so the name text repaints in lockstep whenever Blizzard touches the health bar first.
local PaintNameColor

local function PaintBarColor(healthBar)
    local unit = barUnit[healthBar]
    if not unit then
        return
    end
    local r, g, b = healthBar:GetStatusBarColor()
    if MatchesSpecialGray(r, g, b) then
        return
    end
    local color = PlateBarColor(unit)
    if not color then
        return
    end
    barPainting = true
    healthBar:SetStatusBarColor(color.r, color.g, color.b)
    barPainting = false
end

local function ApplyBarColor(frame, unit)
    local healthBar = frame.HealthBarsContainer and frame.HealthBarsContainer.healthBar
    if not healthBar or not Accessible(healthBar) then
        return
    end
    -- The health bar object is pooled and reused for a different unit later, so the callback
    -- below looks this up fresh each time rather than closing over the unit from here.
    barUnit[healthBar] = unit
    barFrame[healthBar] = frame
    if not barColorHooked[healthBar] then
        barColorHooked[healthBar] = true
        hooksecurefunc(healthBar, "SetStatusBarColor", function(self)
            if not barPainting then
                pcall(PaintBarColor, self)
                -- Whichever widget Blizzard's own code touches first (this one, or the name
                -- text's SetVertexColor below) repaints BOTH, instead of waiting for whatever
                -- independently-timed trigger eventually touches the other one too - confirmed
                -- live that the two drifting apart (name turning blue before the health bar, by
                -- a visible beat) wasn't fixed by routing both through the same threat-event
                -- repaint alone, since Blizzard's own native calls to each still fire separately.
                local frame2 = barFrame[self]
                local name = frame2 and frame2.name
                if name and Accessible(name) then
                    pcall(PaintNameColor, name)
                end
            end
        end)
    end
    pcall(PaintBarColor, healthBar)
end

-- Name text color --------------------------------------------------------------------------------
-- Confirmed in Blizzard's own source (NamePlateDriverMixin:UpdateNamePlateOptions /
-- IsUnitNameColored): colorNameBySelection, the option that drives Blizzard's own reaction-colored
-- name text, is only ever true for the "Legacy" nameplate style - every other style (the default
-- on this client) leaves non-class-colored names plain white. There's no CVar fix for this one
-- either. Scoped to NPCs here. Same hook-the-setter-and-repaint pattern as the health bar just
-- above, which has had no taint issues all session - unlike the showOnlyName lesson elsewhere in
-- this file, this never writes into any of Blizzard's own internal frame state, just a plain color
-- setter.
--
-- Friendly players get their own branch below instead of being skipped entirely. The CVar
-- (nameplateUseClassColorForFriendlyPlayerUnitNames, set in FRIENDLY_CVARS above) only colors the
-- name once the client's own class-info cache for that unit has actually arrived - for a player
-- you haven't interacted with yet that cache is still empty when the plate is first created, so
-- CompactUnitFrame_UpdateName paints the name plain white, and nothing forces Blizzard to repaint
-- it once the cache fills in later (confirmed live: it stays wrong until something else happens to
-- retrigger UpdateName, e.g. moving closer or hovering). Reference addon BetterBlizzPlates has the
-- same fix on this same client build (forever/BetterBlizzPlates.lua, BBP.ClassColorAndScaleNames):
-- it never trusts the CVar's one-shot coloring either, always setting the color itself from
-- C_ClassColor.GetClassColor and hooking CompactUnitFrame_UpdateName so it's reasserted on every
-- pass. The SetVertexColor hook here already fires on every one of those passes (that's what
-- CompactUnitFrame_UpdateName calls internally) - this just also computes and reapplies the real
-- class color for friendly players instead of leaving them untouched, so a still-stale cache at
-- the moment Blizzard paints it wrong gets corrected the very next time Blizzard repaints at all,
-- not only on the next hover/distance change.
local namePainting = false
local nameColorHooked = setmetatable({}, { __mode = "k" }) -- name fontstring -> true
local nameUnit = setmetatable({}, { __mode = "k" })        -- name fontstring -> its current unit token
local nameFrame = setmetatable({}, { __mode = "k" })       -- name fontstring -> its nameplate frame

function PaintNameColor(name)
    local unit = nameUnit[name]
    if not unit then
        return
    end
    local isPlayer = UnitIsPlayer(unit)
    if S.IsSecret(isPlayer) then
        return
    end
    local r, g, b = name:GetTextColor()
    if MatchesSpecialGray(r, g, b) then
        return
    end
    local color
    if isPlayer then
        local frame = nameFrame[name]
        if not frame or not Accessible(frame) or not frame:IsFriend() or not DB().friendlyClassColor then
            return
        end
        color = PlateClassColor(unit)
    else
        color = PlateBarColor(unit)
    end
    if not color then
        return
    end
    namePainting = true
    name:SetVertexColor(color.r, color.g, color.b)
    namePainting = false
end

local function ApplyNameColor(frame, unit)
    local name = frame.name
    if not name or not Accessible(name) then
        return
    end
    nameUnit[name] = unit
    nameFrame[name] = frame
    if not nameColorHooked[name] then
        nameColorHooked[name] = true
        hooksecurefunc(name, "SetVertexColor", function(self)
            if not namePainting then
                pcall(PaintNameColor, self)
                -- Symmetric with ApplyBarColor's hook above: whichever widget gets touched first
                -- repaints both.
                local frame2 = nameFrame[self]
                local healthBar = frame2 and frame2.HealthBarsContainer and frame2.HealthBarsContainer.healthBar
                if healthBar and Accessible(healthBar) then
                    pcall(PaintBarColor, healthBar)
                end
            end
        end)
    end
    pcall(PaintNameColor, name)
end

-- Cast bar -------------------------------------------------------------------------------------
-- An enemy's cast bar is exactly as tall as the client draws it, in a fairly small font - grown
-- 2px taller and its spell/target text enlarged about 1.2x make both easier to read at a glance
-- mid-fight. CastTargetNameText (who the cast is aimed at) is this client's own field, confirmed
-- via reference addon BetterBlizzPlates (forever/modules/castbar.lua, castBar.CastTargetNameText)
-- - plain Blizzard nameplate cast bars have no such text. Scoped to enemies; friendly plates are
-- left exactly as the client draws them.
--
-- Growing castBar/CastBarsContainer's real height directly via plain SetHeight (no re-anchoring
-- needed first - confirmed via reference addon BetterBlizzPlates' own source, forever/modules/
-- castbar.lua, which does exactly this in production: castBar:SetHeight(...) and
-- frame.CastBarsContainer:SetHeight(...), nothing more). A /smuve dump taken while this ran
-- previously (with an extra same-edge re-anchor step that's no longer here) showed "Lua Taint:
-- SmuveUI" on later GetPoint reads of castBar - but per BetterBlizzPlates doing the identical
-- write with no apparent issue of their own, that's an expected, harmless side effect of any
-- addon touching this protected widget (it only blocks later *measurement* reads, like our own
-- debug dump's GetPoint calls - not rendering), not a sign the write itself is unsafe. Reapplied
-- from both the anchor hook below and the cast bar's own OnEvent hook (HookCastBarIconEvents),
-- since the client can reset it from either path.
--
-- An absolute target height (BetterBlizzPlates' and muleyoUI's own model: SetHeight/IconSize both
-- read straight from a configured absolute value, never the bar's current height), not "native
-- height + an increase" like this used to be - confirmed live via /smuve dump as the real fix,
-- not just a patch: castBar:GetHeight() can come back secret on a sufficiently restricted
-- nameplate, and the old native-height-plus-increase model needed that read to succeed before it
-- would grow anything at all, so a plate where it stayed secret never grew, full stop, no matter
-- how many fallbacks got layered on. Needing no read of the bar's own height at all removes the
-- secret-value exposure entirely instead of working around it.
local castBarWidgetEnemy = setmetatable({}, { __mode = "k" }) -- fontstring -> true while its plate is an enemy's
local castBarEnemyFrame = setmetatable({}, { __mode = "k" })  -- NamePlateUnitFrame -> true while it's an enemy's
local castBarSparkNativeWidth = setmetatable({}, { __mode = "k" }) -- castBar -> its Spark's native width
local castBarFontHooked = setmetatable({}, { __mode = "k" })  -- cast bar fontstring -> true
local castBarFontNative = setmetatable({}, { __mode = "k" })  -- cast bar fontstring -> its native (unscaled) size
local castBarFontApplied = setmetatable({}, { __mode = "k" }) -- cast bar fontstring -> size we last set
local castBarAnchorsHooked = false
local scalingCastBarFont = false

local CAST_BAR_HEALTHBAR_GAP = 2 -- matches BetterBlizzPlates' own spacing constant for this same reservation

function M:GetCastBarHeight()
    return DB().castBarHeight or 8
end

function M:GetCastBarFontScale()
    return DB().castBarFontScale or 1.2
end

-- frame.castBar looked like a convenience alias Blizzard's own mixin sets to the same widget as
-- frame.CastBarsContainer.castBar - confirmed live via /smuve dump that it is NOT reliable: on a
-- plate that has never had an active cast yet, frame.castBar reads nil while the nested path
-- already resolves to the real widget. Every cast bar feature (height, font scale, icon border)
-- silently no-opped on such a plate as a result. The nested path is the one to trust.
local function ResolveCastBar(frame)
    local container = frame.CastBarsContainer
    return container and container.castBar
end

-- Text (the spell name) and CastTargetNameText (who the enemy is casting on) - confirmed live via
-- muleyoUI's own Forever nameplate source (Modules/Forever/Nameplates/Castbar.lua) as the actual
-- working approach, after direct SetPoint hooks on these produced inconsistent/off-center results:
-- muleyoUI never hooks either FontString's own SetPoint. It just re-applies these two plain
-- anchors every time the client's UpdateAnchors runs (same hook point ReapplyCastBarHeight below
-- already uses for the bar's own height) - Text stretched to the bar's full rect (TOPLEFT to
-- BOTTOMRIGHT) with CENTER justify, so it reads centered both ways regardless of the bar's size;
-- CastTargetNameText anchored TOP to the bar's BOTTOM, but only after SetWidth(0) - without that,
-- the FontString keeps whatever fixed width Blizzard gave it, and a center/top anchor on a wide,
-- left-justified box doesn't align with where the text actually renders (confirmed live: this was
-- the actual bug in an earlier attempt, not the anchor point itself).
local function RepositionCastBarText(castBar)
    local text = castBar.Text
    if text and Accessible(text) then
        text:SetJustifyH("CENTER")
        text:ClearAllPoints()
        text:SetPoint("TOPLEFT", castBar, "TOPLEFT", 0, 0)
        text:SetPoint("BOTTOMRIGHT", castBar, "BOTTOMRIGHT", 0, 0)
    end
    local targetText = castBar.CastTargetNameText
    if targetText and Accessible(targetText) then
        targetText:SetJustifyH("CENTER")
        targetText:ClearAllPoints()
        targetText:SetWidth(0)
        targetText:SetPoint("TOP", castBar, "BOTTOM", 0, -2)
    end
end

-- Spark is the thin highlight texture that travels across the bar as a cast progresses - purely
-- decorative, not one of the bar's own protected dimensions, so resizing it never taints anything
-- (confirmed via muleyoUI's SkinSpark, which does exactly this). Only its height changes, to the
-- same absolute configured height as the bar itself; width stays whatever Blizzard's own template
-- set, captured once rather than hardcoded, since that can differ from client to client.
local function SkinCastBarSpark(castBar)
    local spark = castBar.Spark
    if not spark or not Accessible(spark) then
        return
    end
    local width = castBarSparkNativeWidth[castBar]
    if not width then
        local okW, w = pcall(spark.GetWidth, spark)
        if not okW or not w or S.IsSecret(w) or w <= 0 then
            return
        end
        width = w
        castBarSparkNativeWidth[castBar] = width
    end
    spark:SetSize(width, M:GetCastBarHeight())
end

-- Pulled out of ReapplyCastBarHeight so it can also run from the cast bar's own OnEvent hook
-- (HookCastBarIconEvents below) - the client resets Spark/Text back to native whenever a new cast
-- starts (UNIT_SPELLCAST_START etc.), and that reset doesn't always run through
-- NamePlateUnitFrameMixin:UpdateAnchors - the one hook ReapplyCastBarHeight used to rely on
-- exclusively. Without this, the bar would flash back to native size at the start of a cast and
-- only self-correct once some later, unrelated anchor pass happened to fire.
-- BetterBlizzPlates' real technique, re-read in full from its CreateCastbarContainer and
-- SetNameplateBarSizes source: it never repositions Blizzard's own native CastBarsContainer at
-- all - it substitutes a private, addon-owned decoy frame for that specific table reference
-- (frame.CastBarsContainer = CreateFrame("Frame", nil, frame)) and only ever directly repositions
-- two things, both anchored straight to the plate itself rather than to each other: the REAL
-- castBar StatusBar widget, fixed at a small constant offset from the bottom regardless of
-- configured height, and the REAL HealthBarsContainer, lifted by height + that same offset + a
-- small gap. That matches two live regressions this already cost: touching Blizzard's real
-- CastBarsContainer's own anchors is what made the whole nameplate disappear (the first attempt,
-- mirroring muleyoUI); HealthBarsContainer has been safe to touch throughout (the
-- AdjustPointsOffset nudge that followed). That nudge still assumed the cast bar's own position
-- trails the health bar's through some simple, fixed native relationship, though - non-monotonic
-- results across height 8/14/20 (a growing gap at 20, a completely different name/badge overlap
-- at 14 and 8) showed that assumption doesn't hold; Blizzard's own cast bar isn't simply "anchored
-- below the health bar" the way it looks. This takes over both bars' Y position explicitly and
-- absolutely instead, same as BBP, so neither one's position depends on whatever Blizzard's own
-- internal layout logic does between them. X stays at the plate's own left/right edges (0 offset)
-- rather than BBP's own width/icon-reservation math, since this addon's nameplate width is already
-- controlled globally via C_NamePlate.SetNamePlateSize, not a per-bar inset.
local CASTBAR_BOTTOM_OFFSET = 3 -- matches BetterBlizzPlates' own fixed low anchor for the cast bar itself (its "bottomPos", non-classic value)

local function ReserveCastBarRoom(frame, castBar)
    local healthContainer = frame.HealthBarsContainer
    if not castBar or not Accessible(castBar) or not healthContainer or not Accessible(healthContainer) then
        return
    end
    local height = M:GetCastBarHeight()
    castBar:ClearAllPoints()
    castBar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, CASTBAR_BOTTOM_OFFSET)
    castBar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, CASTBAR_BOTTOM_OFFSET)
    local healthY = height + CASTBAR_BOTTOM_OFFSET + CAST_BAR_HEALTHBAR_GAP
    healthContainer:ClearAllPoints()
    healthContainer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, healthY)
    healthContainer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, healthY)
end

local function ReapplyCastBarHeightCore(castBar)
    if not Accessible(castBar) then
        return
    end
    local container = castBar:GetParent()
    if container and Accessible(container) then
        local height = M:GetCastBarHeight()
        container:SetHeight(height)
        castBar:SetHeight(height)
        local frame = container:GetParent()
        if frame then
            pcall(ReserveCastBarRoom, frame, castBar)
        end
    end
    pcall(SkinCastBarSpark, castBar)
    pcall(RepositionCastBarText, castBar)
end

local function ReapplyCastBarHeight(frame)
    if not Accessible(frame) or not castBarEnemyFrame[frame] then
        return
    end
    local castBar = ResolveCastBar(frame)
    if not castBar then
        return
    end
    ReapplyCastBarHeightCore(castBar)
end

local function HookCastBarAnchors()
    if castBarAnchorsHooked or not NamePlateUnitFrameMixin then
        return
    end
    castBarAnchorsHooked = true
    -- One mixin-wide hook covers every plate, enemy or not; ReapplyCastBarHeight itself filters
    -- to enemies. Fires after the client's own anchor pass, so ours is always the last word.
    hooksecurefunc(NamePlateUnitFrameMixin, "UpdateAnchors", function(self)
        pcall(ReapplyCastBarHeight, self)
    end)
end

local function ScaleCastBarFont(fontString)
    if scalingCastBarFont or not Accessible(fontString) or not castBarWidgetEnemy[fontString] then
        return
    end
    local file, size, flags = fontString:GetFont()
    if not file or S.IsSecret(file) or S.IsSecret(size) then
        return
    end
    local applied = castBarFontApplied[fontString]
    local native = castBarFontNative[fontString]
    if not (applied and native and math.abs(size - applied) < 0.01) then
        -- Either never scaled before, or the client just set a genuinely new size (not the one we
        -- last applied) - either way, this is the new native baseline to scale from.
        native = size
        castBarFontNative[fontString] = native
    end
    -- Re-derives the target from the cached native size and the CURRENT setting every time
    -- (instead of just bailing out when the client hasn't touched it since), so a settings change
    -- alone - with no SetFont from the client in between - still takes effect on the next refresh.
    local target = native * M:GetCastBarFontScale()
    if applied and math.abs(target - applied) < 0.01 then
        return -- nothing to change
    end
    scalingCastBarFont = true
    fontString:SetFont(file, target, flags or "")
    scalingCastBarFont = false
    castBarFontApplied[fontString] = target
end

local function HookCastBarFont(fontString)
    if castBarFontHooked[fontString] then
        return
    end
    castBarFontHooked[fontString] = true
    for _, method in ipairs({ "SetFont", "SetFontObject" }) do
        hooksecurefunc(fontString, method, function(self)
            pcall(ScaleCastBarFont, self)
        end)
    end
end

local function ApplyCastBarFontWidget(fontString, enemy)
    if not fontString or not Accessible(fontString) then
        return
    end
    castBarWidgetEnemy[fontString] = enemy or nil
    HookCastBarFont(fontString)
    pcall(ScaleCastBarFont, fontString)
end

-- The cast bar's own Icon can't be repositioned directly - confirmed live via BugSack: hooking its
-- SetPoint to re-anchor it threw a real error inside the client's own layout code
-- (Blizzard_NamePlateCastingBar.lua's ApplyStyleAndAnchoring: "Cannot anchor to a region dependent
-- on it"), since other elements (CastTargetIndicator, Spark, BorderShield) anchor relative to Icon
-- internally and forcibly repositioning it breaks that chain. muleyoUI's own Forever nameplate
-- source (Modules/Forever/Nameplates/Castbar.lua, SkinIcon) shows the actual working pattern, also
-- used by BetterBlizzPlates for the same reason (border, not position, there): never touch Icon's
-- own anchor at all. Create a separate icon frame + texture we fully own, mirror the spell texture
-- onto it via a hook on Icon's own SetTexture, hide Icon itself (alpha 0, not Hide() - its own
-- Show/Hide state is mirrored onto our clone instead, so anything that reads Icon:IsShown()
-- elsewhere, like the border below, keeps working off the clone instead), and anchor the clone
-- anywhere freely since nothing in the client depends on it.
--
-- Re-skinned (texture, size, position, shown state) from the cast bar's own OnEvent script, the
-- same hook point muleyoUI uses - this fires on cast start/stop/update (Blizzard's cast bar
-- template drives itself from UNIT_SPELLCAST_* via OnEvent), not on every UpdateAnchors tick like
-- the height/text fixes above need; a plain hooksecurefunc can't hook a frame's script handler,
-- hence HookScript here specifically.
local castBarIconClone = setmetatable({}, { __mode = "k" }) -- castBar -> { frame, texture }
local castBarIconCloneSourceHooked = setmetatable({}, { __mode = "k" }) -- Icon -> true
local castBarIconEventHooked = setmetatable({}, { __mode = "k" })       -- castBar -> true
local castBarIconBorder = setmetatable({}, { __mode = "k" })  -- castBar -> its 4 edge textures
local castBarIconEnemy = setmetatable({}, { __mode = "k" })   -- castBar -> true while its plate is an enemy's

-- The border is a fixed overlay on castBar, not on the clone, so it doesn't automatically hide
-- when the icon does (no active cast, or hidden on a friendly plate) - synced explicitly here.
-- Tracks the icon texture's own alpha, not clone.frame's shown state - the frame itself stays
-- permanently shown now (see EnsureCastBarIconClone's comment on why), so it's no longer a useful
-- signal for "is there actually an icon to put a border around" on its own.
local function SyncCastBarIconBorder(texture, castBar)
    local edges = castBarIconBorder[castBar]
    if not edges then
        return
    end
    local show = castBarIconEnemy[castBar] and texture:GetAlpha() > 0
    for _, edge in ipairs(edges) do
        edge:SetShown(show and true or false)
    end
end

local SHIELD_ATLAS = "nameplates-InterruptShield" -- confirmed via /smuve dump as this client's own
-- Icon/shield render a bit larger than the cast bar's own height - matches muleyoUI/BBF's own
-- icons looking bigger than a plain 1:1 bar-height crop, and was an explicit user request.
local ICON_SCALE = 1.5
local ICON_DEFAULT_SIZE = 16 * ICON_SCALE -- replaced by the bar's actual height as soon as that's readable

-- clone.frame is never hidden once created - only its children's own alpha toggles. The shield's
-- "shown" state is a secret/protected value on this client (confirmed live: evaluating it in plain
-- Lua and/or/if logic silently throws, aborting the whole calling function inside its own pcall,
-- which is why two earlier attempts at this left the shield permanently stuck). SetAlphaFromBoolean
-- is the actual sanctioned way to consume a value like this - both muleyoUI and BetterBlizzPlates
-- use it for exactly this case (confirmed via their source) - and it's used here with the "shown"
-- argument straight from the hook callback, never read back or branched on in Lua. Had clone.frame
-- itself follow Icon's shown state the same way the texture below does, a parent SetShown(false)
-- would hide the shield with it regardless of the shield's own alpha (confirmed live via screenshot
-- - the earlier version did exactly this, which is why staying permanently shown here matters).
local function EnsureCastBarIconClone(castBar)
    local clone = castBarIconClone[castBar]
    if clone then
        return clone
    end
    local icon = castBar.Icon
    if not icon or not Accessible(icon) then
        return nil
    end
    local cloneFrame = CreateFrame("Frame", nil, castBar)
    cloneFrame:SetFrameLevel(castBar:GetFrameLevel() + 1)
    local texture = cloneFrame:CreateTexture(nil, "ARTWORK")
    texture:SetAllPoints(cloneFrame)
    local shield = cloneFrame:CreateTexture(nil, "OVERLAY")
    shield:SetPoint("CENTER", cloneFrame, "CENTER", 0, 0)
    shield:SetAtlas(SHIELD_ATLAS, false)
    shield:SetAlpha(0) -- default hidden until a real reading says otherwise
    -- A default size up front, not left at 0x0 until the first successful resize in SkinCastBarIcon
    -- - that resize is gated behind castBar:GetHeight() not being secret, and this client's own
    -- combat protection can make that read secret right when a clone is first created.
    cloneFrame:SetSize(ICON_DEFAULT_SIZE, ICON_DEFAULT_SIZE)
    shield:SetSize(ICON_DEFAULT_SIZE, ICON_DEFAULT_SIZE)
    clone = { frame = cloneFrame, texture = texture, shield = shield }
    castBarIconClone[castBar] = clone

    icon:SetAlpha(0)
    if icon.SetIgnoreParentAlpha then
        icon:SetIgnoreParentAlpha(false)
    end
    if not castBarIconCloneSourceHooked[icon] then
        castBarIconCloneSourceHooked[icon] = true
        hooksecurefunc(icon, "SetTexture", function(self, tex)
            if tex then
                pcall(texture.SetTexture, texture, tex)
            end
        end)
        -- SetShown included alongside Show/Hide: confirmed live that Blizzard toggles this kind of
        -- widget via SetShown(bool) directly, which doesn't dispatch through Show/Hide at all, so
        -- hooking only those two left a clone stuck in whatever state it had at creation. Icon's own
        -- shown state (unlike the shield's) hasn't shown any sign of being secret, so it's fine to
        -- read back and branch on directly.
        for _, method in ipairs({ "Show", "Hide", "SetShown" }) do
            hooksecurefunc(icon, method, function(self)
                pcall(function()
                    texture:SetAlpha(self:IsShown() and 1 or 0)
                    SyncCastBarIconBorder(texture, castBar)
                end)
            end)
        end
    end
    local borderShield = castBar.BorderShield
    if borderShield and Accessible(borderShield) then
        borderShield:SetAlpha(0)
        if borderShield.SetIgnoreParentAlpha then
            borderShield:SetIgnoreParentAlpha(false)
        end
        if shield.SetAlphaFromBoolean then
            pcall(shield.SetAlphaFromBoolean, shield, borderShield:IsShown(), 1, 0)
        end
        if not castBarIconCloneSourceHooked[borderShield] then
            castBarIconCloneSourceHooked[borderShield] = true
            hooksecurefunc(borderShield, "SetShown", function(self, shown)
                if shield.SetAlphaFromBoolean then
                    pcall(shield.SetAlphaFromBoolean, shield, shown, 1, 0)
                end
            end)
        end
    end
    return clone
end

-- Icon sits left of the bar, outside it (not overlapping) - confirmed as the right placement via
-- muleyoUI's own SkinIcon (SetPoint("RIGHT", castBar, "LEFT", -gap, 0)) and the user's own request.
local ICON_GAP = 2

local function SkinCastBarIcon(castBar)
    local clone = EnsureCastBarIconClone(castBar)
    if not clone then
        return
    end
    local icon = castBar.Icon
    -- select(1, pcall(...)) is the success boolean, not the function's own return value - confirmed
    -- live as the actual bug behind an empty clone (SetTexture(true) silently did nothing).
    -- select(2, ...) is the real first return value after that boolean.
    local okTexture, currentTexture = pcall(icon.GetTexture, icon)
    if okTexture and currentTexture then
        clone.texture:SetTexture(currentTexture)
    end
    -- Positioning is unconditional - confirmed live as a real past bug: this used to live inside
    -- a block gated behind a successful castBar:GetHeight() read, so on a sufficiently restricted
    -- nameplate the clone was left with a size (from EnsureCastBarIconClone's own default) but no
    -- anchor at all - invisible, not just wrong-sized.
    clone.frame:ClearAllPoints()
    clone.frame:SetPoint("RIGHT", castBar, "LEFT", -ICON_GAP, 0)
    -- Sized off the same absolute configured height ReapplyCastBarHeightCore sets the bar to, not
    -- a read of the bar's own current height - confirmed live via /smuve dump that
    -- castBar:GetHeight() itself can come back a secret value (not just throw) on a sufficiently
    -- restricted nameplate, which left the icon stuck smaller than the bar on exactly those
    -- plates no matter how many read-and-fall-back layers got added. A plain config read has
    -- nothing to be secret.
    local size = M:GetCastBarHeight() * ICON_SCALE
    clone.frame:SetSize(size, size)
    clone.shield:SetSize(size, size)
    clone.texture:SetAlpha(icon:IsShown() and 1 or 0)
    SyncCastBarIconBorder(clone.texture, castBar)

    local borderShield = castBar.BorderShield
    if borderShield and Accessible(borderShield) and clone.shield.SetAlphaFromBoolean then
        pcall(clone.shield.SetAlphaFromBoolean, clone.shield, borderShield:IsShown(), 1, 0)
    end
end

local function HookCastBarIconEvents(castBar)
    if castBarIconEventHooked[castBar] then
        return
    end
    castBarIconEventHooked[castBar] = true
    castBar:HookScript("OnEvent", function()
        pcall(SkinCastBarIcon, castBar)
        -- Catches the client's own native-height reset at the start of a new cast - see
        -- ReapplyCastBarHeightCore's comment for why UpdateAnchors alone isn't a reliable enough
        -- hook point for this on its own.
        if castBarIconEnemy[castBar] then
            pcall(ReapplyCastBarHeightCore, castBar)
        end
    end)
end

local function ApplyCastBarIconBorder(castBar, enemy)
    local clone = EnsureCastBarIconClone(castBar)
    if not clone then
        return
    end
    castBarIconEnemy[castBar] = enemy or nil
    if not castBarIconBorder[castBar] then
        -- Host is the clone frame itself, not castBar - AddBlackBorder's edges are OVERLAY-layer
        -- textures, but drawn on castBar (a lower frame level than the clone, which sits one level
        -- above it) they'd render BEHIND the clone's own icon texture, invisible. Same frame level
        -- as the icon, and the OVERLAY/ARTWORK layer difference correctly puts the border on top.
        castBarIconBorder[castBar] = AddBlackBorder(clone.frame, clone.frame, BORDER_SIZE)
    end
    HookCastBarIconEvents(castBar)
    pcall(SkinCastBarIcon, castBar)
end

local function ApplyCastBarLook(frame, enemy)
    castBarEnemyFrame[frame] = enemy or nil
    HookCastBarAnchors()
    pcall(ReapplyCastBarHeight, frame)
    local castBar = ResolveCastBar(frame)
    if castBar and Accessible(castBar) then
        ApplyCastBarFontWidget(castBar.Text, enemy)
        ApplyCastBarFontWidget(castBar.CastTargetNameText, enemy)
        pcall(ApplyCastBarIconBorder, castBar, enemy)
    end
end

-- Friendly nameplates --------------------------------------------------------------------------
-- Both the "name only" simplification (health bar, cast bar, level badge and native buffs/
-- debuffs all hidden) and the class colored name are native client behavior on this build,
-- confirmed live via /dump GetCVar(...): fighting the client's own frames with hooks (an earlier
-- version of this code did - health bar/cast bar alpha, SetTextColor, all reset by the client's
-- own update passes in ways that kept racing whatever we tried) isn't needed when it already has
-- CVars for exactly this.
local FRIENDLY_CVARS = {
    friendlyNameOnly = "nameplateShowOnlyNameForFriendlyPlayerUnits",
    friendlyClassColor = "nameplateUseClassColorForFriendlyPlayerUnitNames",
}

-- This client doesn't register the plain nameplateShowFriendlyPets/Totems/Guardians/Minions CVars
-- at all - confirmed live via /smuve dump's nameplateCVars probe, GetCVar returns nil for every
-- one of them. The real, working names here are these "Player"-infixed ones (same CVars
-- BetterBlizzPlates's shared nameplate-toggle code uses for this same WoW Forever client) - all
-- four covered since a class's summon can land in any of Pets/Totems/Guardians/Minions depending
-- on type (e.g. a hunter pet is a Pet, a shaman totem is a Totem, a mage Mirror Image or druid
-- treant is a Guardian), so only setting one of them left the others showing regardless of this
-- checkbox - which is exactly the bug reported live (a party member's pet nameplate in a dungeon
-- stayed visible with "Hide pets/totems" checked).
local FRIENDLY_PET_CVARS = {
    "nameplateShowFriendlyPlayerPets", "nameplateShowFriendlyPlayerTotems",
    "nameplateShowFriendlyPlayerGuardians", "nameplateShowFriendlyPlayerMinions",
}

local function ApplyFriendlyCVars()
    local db = DB()
    for key, cvar in pairs(FRIENDLY_CVARS) do
        SetCVar(cvar, db[key] and "1" or "0")
    end
    -- Inverted sense vs. the loop above: these are "1" by default (pets/totems/guardians/minions
    -- DO show), so our own "hide them" checkbox means setting them to "0", not "1".
    for _, cvar in ipairs(FRIENDLY_PET_CVARS) do
        SetCVar(cvar, db.hideFriendlyPets and "0" or "1")
    end
end

-- Friendly NPCs have no CVar equivalent to the one above - confirmed live that calling into the
-- protected NamePlateUnitFrame's own SetShowOnlyName/UpdateAnchors/
-- CompactUnitFrame_UpdatePlayerLevelDiff directly, even once and un-hooked, left that specific
-- frame OBJECT persistently tainted for the rest of the session (the same class of bug as the
-- AuraContainer-parented-on-a-protected-frame lesson elsewhere in this addon) - and since
-- nameplate frames get reused for different units over a session, a frame touched for one NPC
-- kept erroring (secret maxHealth compares, restricted-region GetPoint) long after being
-- reassigned to a completely unrelated player.
--
-- SetAlpha is a different story - confirmed safe elsewhere in this addon even called repeatedly,
-- live, on Blizzard's own protected frames (Modules\BarVisibility.lua), so this fades the same
-- three visual pieces Blizzard's own showOnlyName hides (health bar, cast bar, native buffs/
-- debuffs) to invisible instead of touching any of Blizzard's internal state - the name itself is
-- untouched and stays exactly where it already was. A ticker (in Init below) reasserts this a few
-- times a second: the comment above this block already documents the client's own update passes
-- fighting a plain alpha fade here once before, so a single apply per bind isn't trusted alone.
local NPC_NAME_ONLY_PARTS = { "HealthBarsContainer", "CastBarsContainer", "AurasFrame", "PlayerLevelDiffFrame" }

-- Tracks only the plates we've actually faded, so a plain enemy plate we've never touched stays
-- untouched (AurasFrame on those is owned by SetDefaultAurasShown below - alpha 0, so only our own
-- custom containers show; re-asserting alpha 1 on it every tick fought that and brought Blizzard's
-- native buff/debuff icons back alongside ours, confirmed live). But a plate IS.Friend()-true for
-- just a moment - a neutral unit, or one that's friendly right up until you engage it - used to get
-- faded and then never un-faded: once IsFriend() correctly flipped back to false, the old early
-- return here skipped this plate entirely forever after, confirmed live as nameplates stuck
-- invisible once combat started. This only ever un-fades a plate it itself faded.
local npcNameOnlyFaded = setmetatable({}, { __mode = "k" }) -- frame -> true while we're hiding it

local function ApplyNPCNameOnlyAlpha(frame)
    if not Accessible(frame) then
        return
    end
    local hide = IsNonHostileNPC(frame) and not frame:IsPlayer() and DB().friendlyNameOnly
    if not hide and not npcNameOnlyFaded[frame] then
        return
    end
    npcNameOnlyFaded[frame] = hide or nil
    local alpha = hide and 0 or 1
    for _, part in ipairs(NPC_NAME_ONLY_PARTS) do
        local region = frame[part]
        if region and Accessible(region) and region:GetAlpha() ~= alpha then
            region:SetAlpha(alpha)
        end
    end
end

-- A friendly NPC's "description" (the bracketed subname a tooltip shows under its name, e.g.
-- "<General Goods Vendor>") isn't exposed through any direct unit API - UnitName/UnitClass have no
-- equivalent field for it - but C_TooltipInfo.GetUnit(unit) returns it as an ordinary tooltip line
-- without opening a real tooltip, confirmed via reference addon BetterBlizzPlates
-- (forever/BetterBlizzPlates.lua, ScanNPCTitle/GetNPCTitle): the line right before the
-- "Level NN ..." line is the NPC's subname, already wrapped in "<>" by the client itself. Cached
-- per creature ID (parsed out of the unit's GUID) since a given NPC's subname never changes and
-- GetUnit is comparatively costly to call on every nameplate update.
local npcDescriptionCache = {}
local LEVEL_LINE_PATTERN = TOOLTIP_UNIT_LEVEL and ("^" .. TOOLTIP_UNIT_LEVEL:gsub("%%s", ".+"))

local function ScanNPCDescription(unit)
    local data = C_TooltipInfo and C_TooltipInfo.GetUnit and C_TooltipInfo.GetUnit(unit)
    local lines = data and data.lines
    if not lines then
        return nil
    end
    local description
    for i = 2, #lines do
        local text = lines[i].leftText
        if text and not S.IsSecret(text) then
            if LEVEL_LINE_PATTERN and text:find(LEVEL_LINE_PATTERN) then
                return description
            end
            description = text
        end
    end
    return description
end

local function GetNPCDescription(unit)
    local guid = UnitGUID(unit)
    if not guid or S.IsSecret(guid) then
        return ScanNPCDescription(unit)
    end
    local npcID = select(6, strsplit("-", guid))
    if not npcID then
        return ScanNPCDescription(unit)
    end
    local description = npcDescriptionCache[npcID]
    if description == nil then
        description = ScanNPCDescription(unit) or false
        npcDescriptionCache[npcID] = description
    end
    return description or nil
end

-- Shown only in name-only mode (there's no room for it once the health bar is back), right below
-- the name, in whatever text the tooltip already uses - including its own surrounding "<>".
-- Re-enabled: confirmed live that the name is still off-center even with the description hidden,
-- so the description was never the cause - the bug is in the name's own positioning.
local NPC_DESCRIPTION_DISABLED = false

local function ApplyNPCDescription(frame)
    if NPC_DESCRIPTION_DISABLED then
        if frame.smuveNPCDescription then
            frame.smuveNPCDescription:Hide()
        end
        return
    end
    if not Accessible(frame) or not frame.name or not Accessible(frame.name) then
        return
    end
    local show = IsNonHostileNPC(frame) and not frame:IsPlayer() and DB().friendlyNameOnly
    local description = show and GetNPCDescription(frame.unit)
    if not description or description == "" then
        if frame.smuveNPCDescription then
            frame.smuveNPCDescription:Hide()
        end
        return
    end
    local text = frame.smuveNPCDescription
    if not text then
        -- No font template here (that'd mean the client's default font, un-outlined): matches the
        -- rest of this module's own overlay text (e.g. the aura duration/count text above), which
        -- always goes through SetFont with an outline so it stays readable over a nameplate's
        -- always-busy background, and through S:GetFont() so it follows the user's own font pick.
        text = frame:CreateFontString(nil, "OVERLAY")
        frame.smuveNPCDescription = text
    end
    local nameSize = select(2, frame.name:GetFont())
    local size = (not S.IsSecret(nameSize) and nameSize) and math.max(8, nameSize - 2) or 10
    text:SetFont(S:GetFont(), size, "OUTLINE")
    text:SetTextColor(1, 1, 1)
    text:ClearAllPoints()
    text:SetPoint("TOP", frame.name, "BOTTOM", 0, -2)
    text:SetText(description)
    text:Show()
end

-- Name and level text size (nil: the client's size).
local resizing = false
local fontHooked = setmetatable({}, { __mode = "k" })

local function SetFontSize(fontString, size)
    if not size or not fontString or not Accessible(fontString) then
        return
    end
    local file, current, flags = fontString:GetFont()
    if not file or S.IsSecret(file) or S.IsSecret(current) or current == size then
        return
    end
    resizing = true
    fontString:SetFont(file, size, flags or "")
    resizing = false
end

-- Font strings under a frame (the level badge keeps its number in a sub frame).
local function EachFontString(frame, callback, depth)
    if not frame or depth > 2 or not Accessible(frame) then
        return
    end
    for _, region in ipairs({ frame:GetRegions() }) do
        if region:IsObjectType("FontString") then
            callback(region)
        end
    end
    for _, child in ipairs({ frame:GetChildren() }) do
        EachFontString(child, callback, depth + 1)
    end
end

local function ApplyTextSizes(frame)
    local db = DB()
    local name = frame.name
    if name and db.nameSize then
        if not fontHooked[name] and Accessible(name) then
            fontHooked[name] = true
            -- The client sets the name's font again on updates; our size goes back on.
            for _, method in ipairs({ "SetFont", "SetFontObject" }) do
                hooksecurefunc(name, method, function(self)
                    if not resizing and DB().nameSize then
                        pcall(SetFontSize, self, DB().nameSize)
                    end
                end)
            end
        end
        SetFontSize(name, db.nameSize)
    end
    if db.levelSize then
        EachFontString(frame.PlayerLevelDiffFrame, function(text)
            SetFontSize(text, db.levelSize)
        end, 0)
    end
end

-- The sizes the sliders start from: the first visible plate's, or the usual ones.
function M:GetTextSize(key)
    local db = DB()
    if db[key] then
        return db[key]
    end
    for _, set in pairs(sets) do
        local frame = set.frame
        if frame then
            local text = key == "nameSize" and frame.name
            if key == "levelSize" then
                EachFontString(frame.PlayerLevelDiffFrame, function(region) text = text or region end, 0)
            end
            if text and Accessible(text) then
                local _, size = text:GetFont()
                if size and not S.IsSecret(size) then
                    return math.floor(size + 0.5)
                end
            end
        end
    end
    return 12
end

-- Binding ------------------------------------------------------------------------------------------

local function DisableContainers(set)
    for _, container in pairs(set.containers or {}) do
        container:SetEnabled(false)
        container:Hide()
        container:ClearAllPoints()
        container:SetParent(UIParent)
    end
end

function M:Unbind(unit)
    local set = sets[unit]
    if not set then
        return
    end
    DisableContainers(set)
    if set.preview then
        set.preview:Hide()
    end
    if set.frame then
        enemyFrames[set.frame] = nil
        SetDefaultAurasShown(set.frame, true)
    end
    set.frame = nil
end

function M:Bind(unit)
    local plate = C_NamePlate.GetNamePlateForUnit(unit, issecure and issecure())
    local frame = plate and plate.UnitFrame
    if not frame or not Accessible(frame) or not frame.HealthBarsContainer then
        return
    end
    local db = DB()
    local enemy = IsEnemy(unit)
    local set = sets[unit] or {}
    sets[unit] = set

    -- Settings changed since this set was built: start over with new containers.
    if set.generation ~= generation then
        DisableContainers(set)
        set.containers = nil
        set.generation = generation
    end
    set.frame = frame
    pcall(ApplyBarHeight, frame)
    pcall(DarkenBorder, frame)
    pcall(ApplyBarColor, frame, unit)
    pcall(ApplyNameColor, frame, unit)
    pcall(ApplyTextSizes, frame)
    pcall(ApplyNPCNameOnlyAlpha, frame)
    pcall(ApplyNPCNameOnlyPosition, frame)
    pcall(ApplyNPCDescription, frame)
    pcall(ApplyCastBarLook, frame, enemy)
    -- Whole nameplate scale (every plate; the aura icons on it scale along).
    local scale = db.scale or 1
    if math.abs(frame:GetScale() - scale) > 0.001 then
        frame:SetScale(scale)
    end
    enemyFrames[frame] = (enemy and db.enabled) or nil

    -- The test mode pauses in combat: the samples hide and come back when it ends.
    if db.testMode and not InCombatLockdown() then
        ShowPreview(set, frame, unit)
    elseif set.preview then
        set.preview:Hide()
    end

    if not (db.enabled and enemy) then
        DisableContainers(set)
        SetDefaultAurasShown(frame, true)
        return
    end

    HookName(frame)
    PlaceName(frame)

    if not set.containers then
        set.containers = BuildContainers()
    end
    local level = frame:GetFrameLevel() + 10
    for _, container in pairs(set.containers) do
        container:SetParent(frame)
        container:SetFrameStrata(frame:GetFrameStrata())
        container:SetFrameLevel(level)
    end
    PlaceContainers(set, frame, unit)
    for name, container in pairs(set.containers) do
        container:SetUnit(unit)
        -- The "remaining buffs" row only, individually toggleable - every other container
        -- (crowd control, important buffs, debuffs) stays governed purely by the master
        -- "enabled" switch above, same as before.
        if name == "buffs" and not db.showBuffs then
            container:SetEnabled(false)
            container:Hide()
        else
            container:SetEnabled(true)
            container:Show()
        end
    end
    SetDefaultAurasShown(frame, false)
end

local function SafeBind(unit)
    local ok, err = pcall(M.Bind, M, unit)
    if not ok and not M.reported then
        M.reported = true
        geterrorhandler()(err)
    end
end

function M:BindAll()
    for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
        local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
        if type(unit) == "string" and not S.IsSecret(unit) then
            SafeBind(unit)
        end
    end
end

-- Module -------------------------------------------------------------------------------------------

function M:Init()
    if not Supported() then
        return
    end
    local db = DB()
    db.testMode = false
    -- The first version's default debuff height (16) becomes the new default (24).
    if not db.layoutVersion then
        if db.debuffY == 16 then
            db.debuffY = 24
        end
        db.layoutVersion = 2
    end
    self:RefreshPurgeTypes()
    ApplyFriendlyCVars()

    -- Reasserts the friendly-NPC name-only alpha fade a few times a second, independent of
    -- Bind() - cheap for the handful of plates on screen, and the only way to win against the
    -- client's own update passes occasionally resetting it back to 1 on their own.
    C_Timer.NewTicker(0.2, function()
        if not Supported() then
            return
        end
        for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
            if plate.UnitFrame then
                pcall(ApplyNPCNameOnlyAlpha, plate.UnitFrame)
                pcall(ApplyNPCDescription, plate.UnitFrame)
            end
        end
    end)

    S:On("PLAYER_REGEN_ENABLED", function()
        if M.widthPending then
            M:ApplyWidth()
        end
        if DB().testMode then
            M:BindAll()
        end
    end)
    S:On("PLAYER_REGEN_DISABLED", function()
        for _, set in pairs(sets) do
            if set.preview then
                set.preview:Hide()
            end
        end
    end)
    if C_NamePlate.SetNamePlateSize then
        hooksecurefunc(C_NamePlate, "SetNamePlateSize", function()
            if not applyingWidth and DB().width then
                C_Timer.After(0, function() M:ApplyWidth() end)
            end
        end)
    end
    S:On("NAME_PLATE_UNIT_ADDED", function(_, unit)
        SafeBind(unit)
    end)
    S:On("NAME_PLATE_UNIT_REMOVED", function(_, unit)
        pcall(M.Unbind, M, unit)
    end)
    S:On("UNIT_FACTION", function(_, unit)
        if type(unit) == "string" and not S.IsSecret(unit) and sets[unit] then
            SafeBind(unit)
        end
    end)
    -- Aggro tint depends on threat/role, neither of which reliably makes the client re-call
    -- SetStatusBarColor on its own, unlike a health or reaction change - so these two repaint
    -- every bound plate directly instead of waiting on that hook. The name text is repainted here
    -- too, not just the health bar - its own SetVertexColor hook fires independently (and sooner,
    -- confirmed live: the name turned blue on a pull before the health bar did) from whatever
    -- Blizzard does to trigger it, so without this the two widgets drift out of sync.
    local function RepaintVisiblePlates()
        if not DB().aggroTint then
            return
        end
        for _, set in pairs(sets) do
            local healthBar = set.frame and set.frame.HealthBarsContainer and set.frame.HealthBarsContainer.healthBar
            if healthBar and Accessible(healthBar) then
                pcall(PaintBarColor, healthBar)
            end
            local name = set.frame and set.frame.name
            if name and Accessible(name) then
                pcall(PaintNameColor, name)
            end
        end
    end
    -- UNIT_THREAT_SITUATION_UPDATE alone isn't enough here - confirmed via EllesmereUI's and
    -- BetterBlizzPlates' own threat-tint code, both of which key a mob/plate-side repaint off
    -- UNIT_THREAT_LIST_UPDATE ("this mob's threat order changed"), using SITUATION_UPDATE only for
    -- a specific tracked unit's own tanking-flag flip, never alone as a plate repaint trigger.
    S:On("UNIT_THREAT_LIST_UPDATE", RepaintVisiblePlates)
    S:On("UNIT_THREAT_SITUATION_UPDATE", RepaintVisiblePlates)
    S:On("PLAYER_ROLES_ASSIGNED", RepaintVisiblePlates)
    -- New spells (a purge learned) change which buffs glow: buttons are rebuilt.
    for _, event in ipairs({ "SPELLS_CHANGED", "UNIT_PET" }) do
        S:On(event, function()
            local before = PurgeSignature()
            M:RefreshPurgeTypes()
            local after = PurgeSignature()
            if before ~= after and not InCombatLockdown() then
                M:Rebuild()
            end
        end)
    end
end

-- Settings changed: new containers on every plate (button looks are fixed once created).
-- Slider drags come in many small steps, so this waits until they settle.
function M:Rebuild()
    if self.rebuildPending then
        return
    end
    self.rebuildPending = true
    C_Timer.After(0.3, function()
        M.rebuildPending = false
        generation = generation + 1
        M:BindAll()
    end)
end

function M:Refresh()
    if not Supported() then
        return
    end
    ApplyFriendlyCVars()
    self:ApplyWidth()
    self:Rebuild()
end

function M:IsSupported()
    return Supported()
end

-- Debug (/smuve dump): whether the client's own anchor-update function was actually found and
-- hooked (if not, ReapplyCastBarHeight only ever runs once, at Bind, and the client's next own
-- layout pass silently reverts it), plus the target's own cast bar/container/Spark live heights
-- against the configured absolute height, to tell "never hooked" apart from "hooked but the
-- client reverted it again" when the grown height doesn't stick (see ReapplyCastBarHeight above).
function M:DebugLines()
    local lines = {}
    table.insert(lines, "NamePlateUnitFrameMixin=" .. tostring(NamePlateUnitFrameMixin) ..
        " UpdateAnchors=" .. tostring(NamePlateUnitFrameMixin and NamePlateUnitFrameMixin.UpdateAnchors) ..
        " castBarAnchorsHooked=" .. tostring(castBarAnchorsHooked))
    local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit("target")
    local frame = plate and plate.UnitFrame
    if not frame then
        table.insert(lines, "no nameplate for the target")
        return lines
    end
    table.insert(lines, "enemyFrame(tracked)=" .. tostring(castBarEnemyFrame[frame]))
    local container = frame.CastBarsContainer
    -- frame.castBar looked like a convenience alias Blizzard's own mixin sets, pointing at the
    -- same widget as frame.CastBarsContainer.castBar - confirmed NOT reliable (nil on a plate that
    -- never had an active cast yet); kept here only as a comparison against the nested path, which
    -- is what the real code (ResolveCastBar) now uses.
    local castBar = container and container.castBar
    table.insert(lines, "frame.castBar=" .. tostring(frame.castBar) ..
        " frame.CastBarsContainer.castBar=" .. tostring(castBar) ..
        " same=" .. tostring(frame.castBar == castBar))
    table.insert(lines, "configured height=" .. tostring(M:GetCastBarHeight()))
    if container then
        local okH, h = pcall(container.GetHeight, container)
        table.insert(lines, "CastBarsContainer live height=" .. (okH and tostring(h) or ("error:" .. tostring(h))))
    else
        table.insert(lines, "no CastBarsContainer")
    end
    if castBar then
        local okH, h = pcall(castBar.GetHeight, castBar)
        table.insert(lines, "castBar live height=" .. (okH and tostring(h) or ("error:" .. tostring(h))))
        local spark = castBar.Spark
        local sparkWidth = castBarSparkNativeWidth[castBar]
        local okSparkH, sparkH = spark and pcall(spark.GetHeight, spark)
        table.insert(lines, "castBar.Spark live height=" .. (spark and (okSparkH and tostring(sparkH) or ("error:" .. tostring(sparkH))) or "nil") ..
            " cached native width=" .. tostring(sparkWidth))
        local okCount, numPoints = pcall(castBar.GetNumPoints, castBar)
        table.insert(lines, "castBar numPoints=" .. (okCount and tostring(numPoints) or ("error:" .. tostring(numPoints))))
        for i = 1, 2 do
            local okPoint, point, relativeTo, relativePoint, x, y = pcall(castBar.GetPoint, castBar, i)
            if okPoint then
                table.insert(lines, "castBar point" .. i .. "=" .. tostring(point) .. ">" ..
                    tostring(relativeTo and (relativeTo.GetName and relativeTo:GetName() or relativeTo)) ..
                    ":" .. tostring(relativePoint) .. "(" .. tostring(x) .. "," .. tostring(y) .. ")")
            else
                table.insert(lines, "castBar point" .. i .. "=error:" .. tostring(point))
            end
        end
        -- Where the increased height request came from: the icon/text anchor relative to castBar
        -- itself, so growing the bar (which grows upward off a fixed bottom edge) can shift
        -- whatever's anchored to its CENTER or TOP, instead of staying put at the bottom.
        for _, widgetName in ipairs({ "Icon", "Text", "CastTargetNameText" }) do
            local widget = castBar[widgetName]
            if widget then
                local okCountW, numPointsW = pcall(widget.GetNumPoints, widget)
                table.insert(lines, "castBar." .. widgetName .. " numPoints=" ..
                    (okCountW and tostring(numPointsW) or ("error:" .. tostring(numPointsW))))
                local safeCount = (okCountW and not S.IsSecret(numPointsW) and numPointsW) or 0
                for i = 1, safeCount do
                    local okPoint, point, relativeTo, relativePoint, x, y = pcall(widget.GetPoint, widget, i)
                    if okPoint then
                        table.insert(lines, "castBar." .. widgetName .. " point" .. i .. "=" .. tostring(point) .. ">" ..
                            tostring(relativeTo and (relativeTo.GetName and relativeTo:GetName() or relativeTo)) ..
                            ":" .. tostring(relativePoint) .. "(" .. tostring(x) .. "," .. tostring(y) .. ")")
                    else
                        table.insert(lines, "castBar." .. widgetName .. " point" .. i .. "=error:" .. tostring(point))
                    end
                end
            else
                table.insert(lines, "no castBar." .. widgetName)
            end
        end
    else
        table.insert(lines, "no castBar")
    end
    return lines
end

-- Debug (/smuve dump): a friendly NPC's name sits way off-center in name-only mode (DB
-- friendlyNameOnly) while its description (anchored relative to the name itself, not
-- independently) stays put - target the NPC before dumping. PlaceName anchors the name to
-- frame.HealthBarsContainer's TOP point unconditionally, so if that (invisible, alpha-faded)
-- container isn't where it'd normally be while name-only is active, the name inherits whatever
-- odd position it's actually at. This frame is never written to by this addon's enemy-only cast
-- bar code (confirmed separately via DebugLines' enemyFrame(tracked) line reading nil for it), so
-- unlike an enemy plate, GetPoint/GetTop/GetBottom here should still be live, untainted reads.
function M:DebugNameOnlyLines()
    local lines = {}
    local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit("target")
    local frame = plate and plate.UnitFrame
    if not frame then
        table.insert(lines, "no nameplate for the target")
        return lines
    end
    local okFriend, isFriend = pcall(frame.IsFriend, frame)
    local okPlayer, isPlayer = pcall(frame.IsPlayer, frame)
    table.insert(lines, "friendlyNameOnly=" .. tostring(DB().friendlyNameOnly) ..
        " isFriend=" .. (okFriend and tostring(isFriend) or ("error:" .. tostring(isFriend))) ..
        " isPlayer=" .. (okPlayer and tostring(isPlayer) or ("error:" .. tostring(isPlayer))))
    local function Edges(label, widget)
        if not widget then
            table.insert(lines, label .. "=nil")
            return
        end
        local okTop, top = pcall(widget.GetTop, widget)
        local okBottom, bottom = pcall(widget.GetBottom, widget)
        local okLeft, left = pcall(widget.GetLeft, widget)
        local okRight, right = pcall(widget.GetRight, widget)
        table.insert(lines, label .. " top=" .. (okTop and tostring(top) or ("error:" .. tostring(top))) ..
            " bottom=" .. (okBottom and tostring(bottom) or ("error:" .. tostring(bottom))) ..
            " left=" .. (okLeft and tostring(left) or ("error:" .. tostring(left))) ..
            " right=" .. (okRight and tostring(right) or ("error:" .. tostring(right))))
        local okCount, numPoints = widget.GetNumPoints and pcall(widget.GetNumPoints, widget)
        for i = 1, (okCount and numPoints) or 0 do
            local okPoint, point, relativeTo, relativePoint, x, y = pcall(widget.GetPoint, widget, i)
            if okPoint then
                table.insert(lines, label .. " point" .. i .. "=" .. tostring(point) .. ">" ..
                    tostring(relativeTo and (relativeTo.GetName and relativeTo:GetName() or relativeTo)) ..
                    ":" .. tostring(relativePoint) .. "(" .. tostring(x) .. "," .. tostring(y) .. ")")
            else
                table.insert(lines, label .. " point" .. i .. " error=" .. tostring(point))
            end
        end
    end
    Edges("frame", frame)
    Edges("HealthBarsContainer", frame.HealthBarsContainer)
    Edges("name", frame.name)
    Edges("description", frame.smuveNPCDescription)
    return lines
end
