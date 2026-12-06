local _, S = ...
local M = S:NewModule("RaidFrames")

-- Reliable buffs/debuffs/defensive-cooldown display, plus independent styling and behavior
-- tweaks, on the default CompactPartyFrame/CompactRaidFrame member frames. A first attempt at
-- the aura part of this (Modules\PartyFrames.lua, removed) broke because trusting AddAuraGroup's
-- own candidateFilters alone to decide what shows isn't reliable for party/raid units on this
-- client (duplicated icons, missing borders) - Blizzard's real visibility rule for raid-frame
-- buffs touches protected caches addon code can't call at all. The fix here, confirmed working
-- in the reference addon for this same client: replicate that rule ourselves from live aura data
-- and exclude by spell ID, so a buff is only ever assigned to one display category.

local function DB()
    return S.db.raidFrames
end

local AF = AuraUtil and AuraUtil.AuraFilters

-- ============================================================================
-- Capability check
-- ============================================================================

local function Supported()
    return CreateFrame and AuraUtil and AuraUtil.AuraFilters and AuraUtil.AuraFilters.CrowdControl and
        AuraUtil.CreateFilterString and
        AnchorUtil and AnchorUtil.FlowDirection and EditModeManagerFrame and
        EditModeManagerFrame.GetRaidFrameWidth and EditModeManagerFrame.GetRaidFrameHeight and
        S.modules.Nameplates and S.modules.Nameplates.InitAuraButton ~= nil
end

function M:IsSupported()
    return Supported()
end

-- ============================================================================
-- Member-frame registry
-- ============================================================================
-- CompactPartyFrameMember1-5 are static; CompactRaidFrame1-40 are created/destroyed as the raid's
-- size changes, so they can't be enumerated once at login - CompactUnitFrame_SetUnit fires for
-- any of them the moment it's assigned a unit (new frame or a roster change alike), so hooking it
-- is both the discovery mechanism and the roster-change refresh in one place.

local trackedFrames = {}  -- frame -> true
local frameState = {}     -- frame -> { unit, buffContainer, debuffContainer, defensiveContainer, ... }
local InstallMouseoverHighlight -- forward-declared: defined with the rest of the styling code below, called from M:RefreshFrame above it

local function IsMemberFrameName(name)
    return name ~= nil and (name:find("^CompactPartyFrameMember") ~= nil or name:find("^CompactRaidFrame") ~= nil)
end

local function IsPartyFrame(frame)
    local name = frame:GetName()
    return name ~= nil and name:find("^CompactPartyFrameMember") ~= nil
end

local function TrackFrame(frame)
    trackedFrames[frame] = true
end

M.trackedFrames = trackedFrames -- read by Debug.lua

-- ============================================================================
-- Curated spell lists
-- ============================================================================
-- Starting point ported from the reference addon's own shipped, confirmed-working lists for this
-- client - expected to need occasional updates as new abilities are introduced (see spec
-- Assumptions); not exposed in the options window.

local IMPORTANT_BUFFS = {
    [10060] = true,   -- Power Infusion
    [1044] = true,    -- Blessing of Freedom
    [210256] = true,  -- Blessing of Sanctuary
    [106898] = true,  -- Stampeding Roar (No Form)
    [77764] = true,   -- Stampeding Roar (Cat)
    [77761] = true,   -- Stampeding Roar (Bear)
    [116841] = true,  -- Tiger's Lust
    [53563] = true,   -- Beacon of Light
    [156910] = true,  -- Beacon of Faith
    [200025] = true,  -- Beacon of Virtue
    [1244893] = true, -- Beacon of the Survivor
    [974] = true,     -- Earth Shield
    [383648] = true,  -- Earth Shield
    [57934] = true,   -- Tricks of the Trade
    [1224098] = true, -- Tricks of the Trade
    [59628] = true,   -- Tricks of the Trade
}

local DEFENSIVE_COOLDOWNS = {
    [498] = true,     -- Divine Protection
    [403876] = true,  -- Divine Protection
    [33206] = true,   -- Pain Suppression
    [228050] = true,  -- Guardian of the Forgotten Queen
    [31821] = true,   -- Aura Mastery
    [363534] = true,  -- Rewind
    [370960] = true,  -- Emerald Communion
    [378441] = true,  -- Time Stop
    [325174] = true,  -- Spirit Link Totem
    [409293] = true,  -- Burrow
    [353319] = true,  -- Revival
    [108416] = true,  -- Dark Pact
    [200183] = true,  -- Apotheosis
    [215769] = true,  -- Spirit of the Redeemer
    [421453] = true,  -- Ultimate Penitence
    [374227] = true,  -- Zephyr
    [15286] = true,   -- Vampiric Embrace
    [102558] = true,  -- Incarnation (Guardian)
    [125174] = true,  -- Touch of Karma
    [386208] = true,  -- Defensive Stance
    [97463] = true,   -- Rallying Cry
    [5277] = true,    -- Evasion
    [187827] = true,  -- Metamorphosis
    [145629] = true,  -- Anti-Magic Zone
    [410358] = true,  -- Spellwarden (AMS)
    [49039] = true,   -- Lichborne
    [81256] = true,   -- Dancing Rune Weapon
    [216331] = true,  -- Avenging Crusader
    [389539] = true,  -- Sentinel
    [1261872] = true, -- Heart of the Wild (Bear)
    [5487] = true,    -- Bear Form
    [1966] = true,    -- Feint
    [586] = true,     -- Fade
    [23920] = true,   -- Spell Reflect
}

local EXCLUDED_NOISE_AURAS = {
    [57723] = true,   -- Exhaustion (Heroism)
    [57724] = true,   -- Sated (Bloodlust)
    [80354] = true,   -- Temporal Displacement (Time Warp)
    [95809] = true,   -- Insanity (Hunter pet Ancient Hysteria)
    [264689] = true,  -- Fatigued (Drums of Fury / Primal Rage)
    [390435] = true,  -- Exhaustion (Evoker Fury of the Aspects)
    [308312] = true,  -- Time Trial Practice
    [1254550] = true, -- Arcane Empowerment
    [26013] = true,   -- Deserter
    [71041] = true,   -- Deserter
    [405692] = true,  -- Deserter
}

-- Excluded from the native "big defensive" group too, so a spell curated into DEFENSIVE_COOLDOWNS
-- or IMPORTANT_BUFFS never also slips through via the native BIG_DEFENSIVE filter.
local CURATED_EXCLUDE = {}
for id in pairs(IMPORTANT_BUFFS) do
    CURATED_EXCLUDE[id] = true
end
for id in pairs(DEFENSIVE_COOLDOWNS) do
    CURATED_EXCLUDE[id] = true
end

-- ============================================================================
-- Raid-buff visibility classifier
-- ============================================================================
-- Blizzard's own rule for whether a buff belongs on a raid frame (AuraUtil.ShouldDisplayBuff)
-- reads caches tainted code can't access. Reimplemented here from each unit's own live aura data
-- and kept in a shared, spell-ID-keyed exclude table consulted by every tracked frame's "Buffs"
-- group - exclusion by ID, not overlapping candidateFilters, is what keeps a buff from ever
-- rendering in more than one category.

local raidBuffHidden = { [true] = {}, [false] = {} } -- combat state -> spellId -> true (hidden)
local raidBuffExclude = {}                            -- spellId -> true, fed into the "Buffs" group

local function RebuildRaidBuffExclude()
    wipe(raidBuffExclude)
    for id in pairs(CURATED_EXCLUDE) do
        raidBuffExclude[id] = true
    end
    for id in pairs(raidBuffHidden[UnitAffectingCombat("player") and true or false]) do
        raidBuffExclude[id] = true
    end
end
RebuildRaidBuffExclude()

local function ShouldDisplayRaidBuff(sourceUnit, spellId, canApplyAura)
    local visibilityType = UnitAffectingCombat("player") and Enum.SpellAuraVisibilityType.RaidInCombat or
        Enum.SpellAuraVisibilityType.RaidOutOfCombat
    local hasCustom, alwaysShowMine, showForMySpec = C_Spell.GetVisibilityInfo(spellId, visibilityType)
    local isMine = sourceUnit == "player" or sourceUnit == "pet" or sourceUnit == "vehicle"

    if hasCustom then
        return showForMySpec or (alwaysShowMine and isMine)
    elseif isMine and canApplyAura then
        return not C_Spell.IsSelfBuff(spellId)
    end
    return false
end

-- Returns true when the hidden-spell set actually changed (so callers only re-apply the exclude
-- table to live aura groups when it's worth it).
local function ClassifyRaidBuff(aura)
    if S.IsSecret(aura) then
        return false
    end
    local spellId = aura.spellId
    local sourceUnit = aura.sourceUnit
    if not spellId or S.IsSecret(spellId) or S.IsSecret(sourceUnit) or S.IsSecret(aura.canApplyAura) then
        return false
    end

    local hidden = raidBuffHidden[UnitAffectingCombat("player") and true or false]
    local shown = ShouldDisplayRaidBuff(sourceUnit, spellId, aura.canApplyAura) and true or false
    if shown == (hidden[spellId] == nil) then
        return false
    end
    hidden[spellId] = (not shown) or nil
    return true
end

local function ScanRaidBuffs(unit)
    local ok, auras = pcall(C_UnitAuras.GetUnitAuras, unit, "HELPFUL|PLAYER")
    if not ok or S.IsSecret(auras) or type(auras) ~= "table" then
        return false
    end
    local changed = false
    for _, aura in ipairs(auras) do
        changed = ClassifyRaidBuff(aura) or changed
    end
    return changed
end

local function UpdateRaidBuffExclusions()
    RebuildRaidBuffExclude()
    for frame in pairs(trackedFrames) do
        local state = frameState[frame]
        if state and state.buffContainer and not frame:IsForbidden() then
            state.buffsFilters.excludeSpellIDs = raidBuffExclude
            state.buffContainer:SetAuraGroupCandidateFilters("Buffs", state.buffsFilters)
        end
    end
end

-- ============================================================================
-- Aura icon look (shared with nameplates / target & focus auras)
-- ============================================================================

-- groupTag: which aura group this button belongs to (B/BI = Buffs/BuffsImportant, DB/DN =
-- DebuffsBig/DebuffsNormal, D1-D3 = the three defensive groups).
--
-- Diagnostic for a live report of the same aura showing twice on a member frame, the two icons
-- overlapping: /smuve dump can't tell which group an icon came from (shown state, position and
-- aura are all secret on these buttons), so `/smuve raidlabels` + /reload stamps each button with
-- its group's tag instead. A screenshot of the duplicate then shows whether the two icons are two
-- GROUPS both matching one aura, or one group drawing it twice. Buttons are styled once, when
-- the client creates them, hence the reload.
local function InitAuraButton(auraFrame, size, helpful, groupTag)
    S.modules.Nameplates.InitAuraButton(auraFrame, size, helpful, {
        typeBorders = S.db.appearance.debuffTypeColorsRaid,
        purgeGlow = false,
        showDuration = true,
        durationSize = math.max(6, math.floor(size * 0.4)),
        mouse = true,
    })
    if groupTag and DB().debugGroupLabels then
        local label = auraFrame:CreateFontString(nil, "OVERLAY", nil, 7)
        label:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
        label:SetPoint("TOPLEFT", auraFrame, "TOPLEFT", 0, 0)
        label:SetTextColor(0, 1, 0)
        label:SetText(groupTag)
    end
end

-- ============================================================================
-- Frame size (percentage-of-height sizing, so Edit Mode resizing is followed live)
-- ============================================================================
-- GetWidth()/GetHeight() on these frames come back protected on this client; the Edit Mode
-- manager's own accessors are the supported path to the same number.

local DEFAULT_FRAME_HEIGHT = 36

local function FrameHeight(frame)
    local systemIndex = IsPartyFrame(frame) and Enum.EditModeUnitFrameSystemIndices.Party or
        Enum.EditModeUnitFrameSystemIndices.Raid
    local ok, height = pcall(EditModeManagerFrame.GetRaidFrameHeight, EditModeManagerFrame, systemIndex,
        DEFAULT_FRAME_HEIGHT)
    if ok and type(height) == "number" and not S.IsSecret(height) and height > 0 then
        return height
    end
    return DEFAULT_FRAME_HEIGHT
end

local function CategorySizes(frame)
    local db = DB()
    local height = FrameHeight(frame)
    local buffSize = math.floor(height * (db.buffSizePercent or 33) / 100 + 0.5)
    local debuffSize = math.floor(height * (db.debuffSizePercent or 33) / 100 + 0.5)
    local bossDebuffSize = math.floor(debuffSize * (db.bossDebuffScale or 1.3) + 0.5)
    local defensiveSize = math.floor(height * (db.defensiveSizePercent or 55) / 100 + 0.5)
    -- Always matches the member frame's own height, square, rather than a tunable percent - this
    -- is meant to read as a single unmissable "locked down" indicator, not a scalable icon.
    local ccSize = math.floor(height + 0.5)
    return math.max(buffSize, 1), math.max(debuffSize, 1), math.max(bossDebuffSize, 1), math.max(defensiveSize, 1),
        math.max(ccSize, 1)
end

-- ============================================================================
-- Aura containers
-- ============================================================================

local RAID_MAX_BUFFS = 6
local RAID_MAX_DEBUFFS = 5
local RAID_MAX_BIG_DEBUFFS = 2
local RAID_MAX_DEFENSIVE = 3
local RAID_MAX_CC = 2
local ICON_GAP = 1

-- Crowd control gets excluded from the ordinary debuff groups below, so it only ever renders in
-- its own container, right of the frame.
local NOT_CC = "!" .. (AF and AF.CrowdControl or "CROWD_CONTROL")

local function RaidFilter(...)
    return AuraUtil.CreateFilterString(...)
end

local function EnsureAuraContainers(frame)
    local state = frameState[frame]
    if state then
        return state
    end

    state = {}
    frameState[frame] = state

    local buffSize, debuffSize, bossDebuffSize, defensiveSize, ccSize = CategorySizes(frame)
    state.buffBaseSize, state.debuffBaseSize, state.bossDebuffBaseSize, state.defensiveBaseSize, state.ccBaseSize =
        buffSize, debuffSize, bossDebuffSize, defensiveSize, ccSize

    -- 1x1 anchor frames in the frame's two bottom corners, so the "which side" setting can swap
    -- what anchors to which corner without recomputing anchor math every time.
    local buffAnchor = CreateFrame("Frame", nil, frame)
    buffAnchor:SetSize(1, 1)
    state.buffAnchor = buffAnchor
    local debuffAnchor = CreateFrame("Frame", nil, frame)
    debuffAnchor:SetSize(1, 1)
    state.debuffAnchor = debuffAnchor

    -- Buffs (player-sourced only - this is about tracking what YOU'RE providing a member, not
    -- showing every buff from every source, matching the reference addon's own scope).
    local buffContainer = CreateFrame("AuraContainer", nil, frame, "CustomAuraContainerTemplate")
    state.buffsFilters = { excludeSpellIDs = raidBuffExclude, isFriendly = true }
    buffContainer:AddAuraGroup("Buffs", RaidFilter("HELPFUL", "PLAYER", "!BIG_DEFENSIVE", "!EXTERNAL_DEFENSIVE"), {
        maxFrameCount = RAID_MAX_BUFFS,
        candidateFilters = state.buffsFilters,
        initializeFrame = function(auraFrame)
            InitAuraButton(auraFrame, buffSize, true, "B")
        end,
        layout = { elementSpacing = ICON_GAP, lineSpacing = ICON_GAP },
    })
    buffContainer:AddAuraGroup("BuffsImportant", RaidFilter("HELPFUL", "PLAYER"), {
        maxFrameCount = RAID_MAX_BUFFS,
        candidateFilters = { includeSpellIDs = IMPORTANT_BUFFS, isFriendly = true },
        initializeFrame = function(auraFrame)
            InitAuraButton(auraFrame, buffSize, true, "BI")
        end,
        layout = { elementSpacing = ICON_GAP, lineSpacing = ICON_GAP },
    })
    buffContainer:SetEnabled(false)
    state.buffContainer = buffContainer

    -- Debuffs (every source - a debuff matters regardless of who applied it). Crowd control is
    -- excluded here so it only ever renders in its own container, right of the frame.
    local debuffContainer = CreateFrame("AuraContainer", nil, frame, "CustomAuraContainerTemplate")
    debuffContainer:SetFrameLevel(buffContainer:GetFrameLevel() + 10)
    debuffContainer:AddAuraGroup("DebuffsBig", RaidFilter("HARMFUL", NOT_CC), {
        maxFrameCount = RAID_MAX_BIG_DEBUFFS,
        candidateFilters = { isBossOrRoleAura = true, excludeSpellIDs = EXCLUDED_NOISE_AURAS, isFriendly = true },
        initializeFrame = function(auraFrame)
            InitAuraButton(auraFrame, bossDebuffSize, false, "DB")
        end,
        layout = { elementSpacing = ICON_GAP, lineSpacing = ICON_GAP },
    })
    debuffContainer:AddAuraGroup("DebuffsNormal", RaidFilter("HARMFUL", NOT_CC), {
        maxFrameCount = RAID_MAX_DEBUFFS,
        candidateFilters = { isBossOrRoleAura = false, excludeSpellIDs = EXCLUDED_NOISE_AURAS, isFriendly = true },
        initializeFrame = function(auraFrame)
            InitAuraButton(auraFrame, debuffSize, false, "DN")
        end,
        layout = { elementSpacing = ICON_GAP, lineSpacing = ICON_GAP },
    })
    debuffContainer:SetEnabled(false)
    state.debuffContainer = debuffContainer

    -- Crowd control - every source, always right of the member frame (not an anchorable corner
    -- like buffs/debuffs) so it reads as a distinct "this member is locked down" signal rather
    -- than blending into the ordinary debuff row.
    local ccContainer = CreateFrame("AuraContainer", nil, frame, "CustomAuraContainerTemplate")
    ccContainer:SetFrameLevel(debuffContainer:GetFrameLevel() + 10)
    ccContainer:AddAuraGroup("CrowdControl", RaidFilter("HARMFUL", AF.CrowdControl), {
        maxFrameCount = RAID_MAX_CC,
        candidateFilters = { isFriendly = true },
        initializeFrame = function(auraFrame)
            InitAuraButton(auraFrame, ccSize, false, "CC")
        end,
        layout = { elementSpacing = ICON_GAP, lineSpacing = ICON_GAP },
    })
    ccContainer:SetEnabled(false)
    state.ccContainer = ccContainer

    -- Defensive cooldowns - native big-defensive filter, plus the curated list it misses, plus an
    -- optional fallback to the generic "important" filter.
    local defensiveContainer = CreateFrame("AuraContainer", nil, frame, "CustomAuraContainerTemplate")
    defensiveContainer:SetFrameLevel(debuffContainer:GetFrameLevel() + 10)
    defensiveContainer:AddAuraGroup("BigDefensives", RaidFilter("HELPFUL", "BIG_DEFENSIVE"), {
        maxFrameCount = RAID_MAX_DEFENSIVE,
        candidateFilters = { excludeSpellIDs = CURATED_EXCLUDE, isFriendly = true },
        initializeFrame = function(auraFrame)
            InitAuraButton(auraFrame, defensiveSize, true, "D1")
        end,
        layout = { elementSpacing = ICON_GAP, lineSpacing = ICON_GAP },
    })
    defensiveContainer:AddAuraGroup("AdditionalDefensives", RaidFilter("HELPFUL"), {
        maxFrameCount = RAID_MAX_DEFENSIVE,
        candidateFilters = { includeSpellIDs = DEFENSIVE_COOLDOWNS, isFriendly = true },
        initializeFrame = function(auraFrame)
            InitAuraButton(auraFrame, defensiveSize, true, "D2")
        end,
        layout = { elementSpacing = ICON_GAP, lineSpacing = ICON_GAP },
    })
    defensiveContainer:AddAuraGroup("DefensivesImportant",
        RaidFilter("HELPFUL", "IMPORTANT", "!BIG_DEFENSIVE", "!EXTERNAL_DEFENSIVE"), {
            maxFrameCount = DB().defensiveShowImportant and RAID_MAX_DEFENSIVE or 0,
            candidateFilters = { excludeSpellIDs = CURATED_EXCLUDE, isFriendly = true },
            initializeFrame = function(auraFrame)
                InitAuraButton(auraFrame, defensiveSize, true, "D3")
            end,
            layout = { elementSpacing = ICON_GAP, lineSpacing = ICON_GAP },
        })
    defensiveContainer:SetEnabled(false)
    state.defensiveContainer = defensiveContainer

    TrackFrame(frame)
    return state
end

-- Buff/debuff side + defensive position/offset ------------------------------------------------

local function ApplySides(frame, state)
    local db = DB()
    local debuffsRight = db.debuffSide == "RIGHT"
    local debuffAnchor = debuffsRight and state.buffAnchor or state.debuffAnchor
    local buffAnchor = debuffsRight and state.debuffAnchor or state.buffAnchor
    local debuffPoint = debuffsRight and "BOTTOMRIGHT" or "BOTTOMLEFT"
    local buffPoint = debuffsRight and "BOTTOMLEFT" or "BOTTOMRIGHT"
    local debuffGrowth = debuffsRight and AnchorUtil.FlowDirection.Left or AnchorUtil.FlowDirection.Right
    local buffGrowth = debuffsRight and AnchorUtil.FlowDirection.Right or AnchorUtil.FlowDirection.Left

    state.debuffContainer:ClearAllPoints()
    state.debuffContainer:SetPoint(debuffPoint, debuffAnchor, debuffPoint, 0, 0)
    state.debuffContainer:SetFlowLayoutAnchorPoint(debuffPoint)
    state.debuffContainer:SetFlowLayoutGrowthDirection(debuffGrowth, AnchorUtil.FlowDirection.Up)

    state.buffContainer:ClearAllPoints()
    state.buffContainer:SetPoint(buffPoint, buffAnchor, buffPoint, 0, 0)
    state.buffContainer:SetFlowLayoutAnchorPoint(buffPoint)
    state.buffContainer:SetFlowLayoutGrowthDirection(buffGrowth, AnchorUtil.FlowDirection.Up)

    local point = (db.defensivePosition == "LEFT" or db.defensivePosition == "RIGHT") and db.defensivePosition or
        "CENTER"
    state.defensiveContainer:ClearAllPoints()
    if point == "RIGHT" then
        state.defensiveContainer:SetFlowLayoutAnchorPoint("RIGHT")
        state.defensiveContainer:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Left, AnchorUtil.FlowDirection.Down)
        state.defensiveContainer:SetPoint("RIGHT", frame, "RIGHT", db.defensiveOffsetX or 0, db.defensiveOffsetY or 0)
    elseif point == "LEFT" then
        state.defensiveContainer:SetFlowLayoutAnchorPoint("LEFT")
        state.defensiveContainer:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Right, AnchorUtil.FlowDirection.Down)
        state.defensiveContainer:SetPoint("LEFT", frame, "LEFT", db.defensiveOffsetX or 0, db.defensiveOffsetY or 0)
    else
        state.defensiveContainer:SetFlowLayoutAnchorPoint("LEFT")
        state.defensiveContainer:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Right, AnchorUtil.FlowDirection.Down)
        state.defensiveContainer:SetPoint("CENTER", frame, "CENTER", db.defensiveOffsetX or 0, db.defensiveOffsetY or 0)
    end

    -- Crowd control: always right of the frame itself (not a corner/side the other categories
    -- can be moved to), growing further right as more than one lands at once.
    state.ccContainer:ClearAllPoints()
    state.ccContainer:SetFlowLayoutAnchorPoint("LEFT")
    state.ccContainer:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Right, AnchorUtil.FlowDirection.Up)
    state.ccContainer:SetPoint("LEFT", frame, "RIGHT", db.ccOffsetX or 4, db.ccOffsetY or 0)
end

local function ApplyAnchors(frame, state)
    local powerBar = frame.powerBar
    local hasPower = powerBar and powerBar:IsShown()
    local refFrame = hasPower and powerBar or frame
    local rightRef = hasPower and "TOPRIGHT" or "BOTTOMRIGHT"
    local leftRef = hasPower and "TOPLEFT" or "BOTTOMLEFT"
    local yOffset = hasPower and 1 or 2

    state.buffAnchor:ClearAllPoints()
    state.buffAnchor:SetPoint("BOTTOMRIGHT", refFrame, rightRef, -2, yOffset)
    state.debuffAnchor:ClearAllPoints()
    state.debuffAnchor:SetPoint("BOTTOMLEFT", refFrame, leftRef, 2, yOffset)
end

-- Live rescale (never rebuilds the icons - just scales the whole container against the size it
-- was created at).
local function ApplySizing(frame, state)
    local buffSize, debuffSize, bossDebuffSize, defensiveSize, ccSize = CategorySizes(frame)
    local buffMax = math.max(buffSize, 1)
    state.buffContainer:SetFlowLayoutMaximumLineSize(3 * (buffMax + ICON_GAP))
    if state.buffBaseSize > 0 then
        state.buffContainer:SetScale(buffMax / state.buffBaseSize)
    end

    local debuffLine = RAID_MAX_BIG_DEBUFFS * (bossDebuffSize + ICON_GAP) + RAID_MAX_DEBUFFS * (debuffSize + ICON_GAP)
    state.debuffContainer:SetFlowLayoutMaximumLineSize(debuffLine)
    if state.debuffBaseSize > 0 then
        state.debuffContainer:SetScale(debuffSize / state.debuffBaseSize)
    end

    state.defensiveContainer:SetFlowLayoutMaximumLineSize(RAID_MAX_DEFENSIVE * (defensiveSize + ICON_GAP))
    if state.defensiveBaseSize > 0 then
        state.defensiveContainer:SetScale(defensiveSize / state.defensiveBaseSize)
    end

    local ccMax = math.max(DB().ccMax or RAID_MAX_CC, 1)
    state.ccContainer:SetFlowLayoutMaximumLineSize(ccMax * (ccSize + ICON_GAP))
    if state.ccBaseSize > 0 then
        state.ccContainer:SetScale(ccSize / state.ccBaseSize)
    end
end

-- Unreachable / not-assistable handling ----------------------------------------------------------

local function HideContainers(state, ...)
    for _, container in ipairs({ ... }) do
        if container.mUIUnit ~= nil then
            container:SetEnabled(false)
            container.mUIUnit = nil
            container:Hide()
        end
    end
end

local function ShowContainer(container, unit)
    if container.mUIUnit ~= unit then
        container:SetUnit(unit)
        container:SetEnabled(true)
        container.mUIUnit = unit
        container:Show()
    end
    container:UpdateAllAuras()
end

-- Edit Mode swaps C_UnitAuras onto its own mock data provider for every frame's whole session
-- (EditModeManagerFrame:EnterEditMode calls C_UnitAuras.SwitchAuraDataProvider; :ExitEditMode
-- calls C_UnitAuras.ResetAuraDataProvider - confirmed by reading EditModeManager.lua directly),
-- so our AddAuraGroup containers see that same mock data too, same as the client's own native
-- buff/debuff display would. Splitting it into three independent HARMFUL-filtered groups
-- (DebuffsBig, DebuffsNormal, CrowdControl) where the client's native display only has one is
-- what turned that into a visibly duplicated/tripled debuff preview - confirmed live: the
-- preview grid disappeared entirely with this module's "Enable" switched off and only our own
-- containers' dump fields were non-nil, so it isn't the client's own preview. Simplest fix:
-- don't render against mock data at all, same as the client already not real-time previewing
-- buffs/debuffs natively here (its own optionTable keeps displayBuffs/displayDebuffs off).
local function InEditMode()
    local ok, active = pcall(EditModeManagerFrame.IsEditModeActive, EditModeManagerFrame)
    return ok and active or false
end

-- Crowd control is only genuinely actionable to track at a glance in a small group - a 20-40 man
-- raid already has its own dedicated CC/interrupt callouts, and a 5-icon-wide row per member would
-- just be noise there. GetNumGroupMembers() includes the player, so this still allows a full 5-man
-- party; 0 (solo, e.g. previewing in Edit Mode) is left unrestricted rather than hidden.
local MAX_CC_GROUP_SIZE = 5

local function GroupTooLargeForCC()
    local n = GetNumGroupMembers()
    return n > 0 and n > MAX_CC_GROUP_SIZE
end

local function RefreshAuras(frame)
    local state = frameState[frame]
    if not state then
        return
    end

    if InEditMode() then
        HideContainers(state, state.buffContainer, state.debuffContainer, state.defensiveContainer, state.ccContainer)
        return
    end

    local unit = frame.displayedUnit or frame.unit
    if not unit or unit:match("target") then
        HideContainers(state, state.buffContainer, state.debuffContainer, state.defensiveContainer, state.ccContainer)
        return
    end

    local unreachable = (UnitPhaseReason and UnitPhaseReason(unit) ~= nil) or
        (UnitIsVisible and not UnitIsVisible(unit))
    if unreachable then
        HideContainers(state, state.buffContainer, state.debuffContainer, state.defensiveContainer, state.ccContainer)
        return
    end

    if ScanRaidBuffs(unit) then
        UpdateRaidBuffExclusions()
    end

    ApplySides(frame, state)
    ApplyAnchors(frame, state)

    local notAssistable = UnitCanAssist and not UnitCanAssist("player", unit)
    if notAssistable then
        HideContainers(state, state.defensiveContainer)
    else
        ShowContainer(state.defensiveContainer, unit)
    end

    ShowContainer(state.buffContainer, unit)
    ShowContainer(state.debuffContainer, unit)
    if DB().ccEnabled and not GroupTooLargeForCC() then
        ShowContainer(state.ccContainer, unit)
    else
        HideContainers(state, state.ccContainer)
    end
end

local function TeardownFrame(frame)
    local state = frameState[frame]
    if not state then
        return
    end
    HideContainers(state, state.buffContainer, state.debuffContainer, state.defensiveContainer, state.ccContainer)
end

function M:RefreshFrame(frame)
    if not frame or frame:IsForbidden() then
        return
    end
    InstallMouseoverHighlight(frame)
    if not DB().enabled then
        TeardownFrame(frame)
        return
    end
    local state = EnsureAuraContainers(frame)
    local db = DB()
    state.defensiveContainer:SetAuraGroupMaxFrameCount("DefensivesImportant",
        db.defensiveShowImportant and RAID_MAX_DEFENSIVE or 0)
    state.ccContainer:SetAuraGroupMaxFrameCount("CrowdControl", db.ccMax or RAID_MAX_CC)
    ApplySizing(frame, state)
    RefreshAuras(frame)
end

-- ============================================================================
-- Frame registry hook (discovery + roster-change rebinding)
-- ============================================================================

local setUnitHooked = false

local function OnSetUnit(frame)
    if S.IsSecret(frame) or frame:IsForbidden() then
        return
    end
    local name = frame.GetName and frame:GetName()
    if not IsMemberFrameName(name) then
        return
    end
    TrackFrame(frame)
    M:RefreshFrame(frame)
end

local function InstallSetUnitHook()
    if setUnitHooked or type(CompactUnitFrame_SetUnit) ~= "function" then
        return
    end
    setUnitHooked = true
    hooksecurefunc("CompactUnitFrame_SetUnit", OnSetUnit)
end

-- Not every state change that matters fires a convenient event (phase, range, combat-dependent
-- raid-buff visibility) - a low-frequency ticker covers the rest, same as the reference addon.
local refreshTicker

local function TickAllFrames()
    for frame in pairs(trackedFrames) do
        if not frame:IsForbidden() then
            M:RefreshFrame(frame)
        end
    end
end

-- ============================================================================
-- Frame styling (health text, names, role icon, mouseover highlight)
-- ============================================================================

-- Same proven order as Modules\UnitFrames.lua's own ClassColor. UnitClassBase, not UnitClass, and
-- no issecretvalue gate on its result before using it - confirmed via BetterBlizzFrames' own
-- forever-build class-color helper that C_ClassColor.GetClassColor tolerates a secret class token
-- and still hands back a usable color table; a plain Lua "not class"/"IsSecret(class)" branch on
-- it is what caused a target-of-target coloring bug in UnitFrames.lua, fixed the same way here.
local function ClassColorFor(unit)
    local exists = UnitExists(unit)
    if S.IsSecret(exists) or not exists then
        return nil
    end
    local isPlayer = UnitIsPlayer(unit)
    if S.IsSecret(isPlayer) or not isPlayer then
        return nil
    end
    local class = UnitClassBase(unit)
    if class == nil then
        return nil
    end
    return (C_ClassColor and C_ClassColor.GetClassColor(class)) or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class])
end

local function ApplyHealthText(frame)
    local unit = frame.displayedUnit or frame.unit
    local statusText = frame.statusText
    if not unit or not statusText then
        return
    end
    local db = DB()
    if db.healthTextMode == "CLASS" then
        local color = ClassColorFor(unit)
        if color then
            statusText:SetTextColor(color.r, color.g, color.b)
        end
    elseif db.healthTextMode == "CUSTOM" and db.healthTextCustomColor then
        local c = db.healthTextCustomColor
        statusText:SetTextColor(c.r, c.g, c.b)
    end
end

local function ApplyName(frame)
    local unit = frame.displayedUnit or frame.unit
    local name = frame.name
    if not unit or not name then
        return
    end
    local db = DB()
    if db.nameHidden then
        name:SetAlpha(0)
        return
    end
    name:SetAlpha(1)

    if db.nameClassColor then
        local color = ClassColorFor(unit)
        if color then
            name:SetTextColor(color.r, color.g, color.b)
        end
    end

    -- Same pattern as Chat.lua's own Outline option: re-read the current font/size rather than
    -- assume one, and only toggle the OUTLINE flag, so a later client font-size change (this
    -- fires from CompactUnitFrame_UpdateName, which runs far more often than just on a size
    -- change) is never fought or lost.
    local file, size, flags = name:GetFont()
    if file and size then
        local wantsOutline = db.nameOutline
        local hasOutline = flags and flags:find("OUTLINE", 1, true) ~= nil
        if wantsOutline ~= hasOutline then
            name:SetFont(file, size, wantsOutline and "OUTLINE" or "")
        end
    end

    if db.nameCentered and IsPartyFrame(frame) then
        name:ClearAllPoints()
        name:SetPoint("CENTER", frame, "CENTER", 0, 0)
    end
end

local function ApplyRoleIcon(frame)
    local icon = frame.roleIcon
    if not icon then
        return
    end
    icon:SetAlpha(DB().roleIconHidden and 0 or 1)
end

function M:ApplyStyling(frame)
    if not frame or frame:IsForbidden() then
        return
    end
    pcall(ApplyHealthText, frame)
    pcall(ApplyName, frame)
    pcall(ApplyRoleIcon, frame)
end

local stylingHooked = false

local function InstallStylingHooks()
    if stylingHooked then
        return
    end
    stylingHooked = true
    if type(CompactUnitFrame_UpdateStatusText) == "function" then
        hooksecurefunc("CompactUnitFrame_UpdateStatusText", function(frame)
            M:ApplyStyling(frame)
        end)
    end
    if type(CompactUnitFrame_UpdateName) == "function" then
        hooksecurefunc("CompactUnitFrame_UpdateName", function(frame)
            M:ApplyStyling(frame)
        end)
    end
    if type(CompactUnitFrame_UpdateRoleIcon) == "function" then
        hooksecurefunc("CompactUnitFrame_UpdateRoleIcon", function(frame)
            M:ApplyStyling(frame)
        end)
    end
end

-- Mouseover highlight ------------------------------------------------------------------------------

local MOUSEOVER_ALPHA = 0.3
local mouseoverHooked = {} -- frame -> true

function InstallMouseoverHighlight(frame)
    if mouseoverHooked[frame] then
        return
    end
    mouseoverHooked[frame] = true

    local highlight = frame:CreateTexture(nil, "OVERLAY")
    highlight:SetAllPoints(frame)
    highlight:SetColorTexture(1, 1, 1, MOUSEOVER_ALPHA)
    highlight:Hide()
    frame.smuveMouseoverHighlight = highlight

    frame:HookScript("OnEnter", function(self)
        if DB().mouseoverHighlight then
            self.smuveMouseoverHighlight:Show()
        end
    end)
    frame:HookScript("OnLeave", function(self)
        self.smuveMouseoverHighlight:Hide()
    end)
end

-- ============================================================================
-- Frame behavior: always-show-while-solo, mouse button 4/5 forwarding
-- ============================================================================

local soloVisibilityHooked = false
local soloVisibilityPending = false

local function ApplySoloVisibility()
    if InCombatLockdown() then
        soloVisibilityPending = true
        return
    end
    soloVisibilityPending = false
    if not CompactPartyFrame then
        return
    end
    if DB().soloVisible and not IsInGroup() then
        CompactPartyFrame:Show()
    elseif not IsInGroup() and not DB().soloVisible then
        if CompactPartyFrame.UpdateVisibility then
            CompactPartyFrame:UpdateVisibility()
        end
    end
    if CompactPartyFrame.UpdatePaddingAndLayout then
        pcall(CompactPartyFrame.UpdatePaddingAndLayout, CompactPartyFrame)
    end
end

local function InstallSoloVisibilityHook()
    if soloVisibilityHooked or not CompactPartyFrame or not CompactPartyFrame.UpdateVisibility then
        return
    end
    soloVisibilityHooked = true
    hooksecurefunc(CompactPartyFrame, "UpdateVisibility", function()
        if DB().soloVisible and not IsInGroup() and not InCombatLockdown() then
            CompactPartyFrame:Show()
        end
    end)
end

-- Reacts to Edit Mode opening/closing immediately rather than waiting on the 1-second ticker, so
-- the preview-data-driven duplicate debuff grid (see RefreshAuras' InEditMode check) doesn't
-- linger on screen for up to a second after Edit Mode opens.
local editModeHooked = false

local function InstallEditModeHook()
    if editModeHooked or not EventRegistry then
        return
    end
    editModeHooked = true
    EventRegistry:RegisterCallback("EditMode.Enter", TickAllFrames, M)
    EventRegistry:RegisterCallback("EditMode.Exit", TickAllFrames, M)
end

-- Blizzard's secure compact frames absorb BUTTON4/5 clicks instead of forwarding them, so a
-- mouseover macro/multibar bound to those buttons never fires while hovering one. Fixed by
-- resolving the current keybind to a concrete click target and mirroring it onto the frame's own
-- secure click attributes - only the base (no-modifier) binding is handled; a full
-- modifier-combination matrix was judged not worth the added complexity for this feature.
--
-- GetBindingAction returns a binding COMMAND name (e.g. "ACTIONBUTTON3"), which is not the same
-- string as the button frame's own global name - only the common bar families are mapped here.
local BINDING_FRAME_PREFIXES = {
    ACTIONBUTTON = "ActionButton",
    MULTIACTIONBAR1BUTTON = "MultiBarBottomLeftButton",
    MULTIACTIONBAR2BUTTON = "MultiBarBottomRightButton",
    MULTIACTIONBAR3BUTTON = "MultiBarRightButton",
    MULTIACTIONBAR4BUTTON = "MultiBarLeftButton",
}

local function ResolveButtonTarget(binding)
    local action = GetBindingAction(binding)
    if not action or action == "" then
        return nil
    end
    if action:match("^CLICK ") then
        return action:match("^CLICK ([^:]+)")
    end
    for prefix, frameBase in pairs(BINDING_FRAME_PREFIXES) do
        local index = action:match("^" .. prefix .. "(%d+)$")
        if index then
            local frameName = frameBase .. index
            if _G[frameName] then
                return frameName
            end
        end
    end
    return nil
end

local mouseButtonForwardingApplied = {} -- frame -> true

local function ApplyMouseButtonForwarding(frame)
    if InCombatLockdown() then
        return false
    end
    local wantForwarding = DB().mouseButtonForwarding
    if not wantForwarding then
        if mouseButtonForwardingApplied[frame] then
            frame:SetAttribute("type4", nil)
            frame:SetAttribute("clickbutton4", nil)
            frame:SetAttribute("type5", nil)
            frame:SetAttribute("clickbutton5", nil)
            mouseButtonForwardingApplied[frame] = nil
        end
        return true
    end

    local target4, target5 = ResolveButtonTarget("BUTTON4"), ResolveButtonTarget("BUTTON5")
    frame:SetAttribute("type4", target4 and "click" or nil)
    frame:SetAttribute("clickbutton4", target4)
    frame:SetAttribute("type5", target5 and "click" or nil)
    frame:SetAttribute("clickbutton5", target5)
    -- RegisterForClicks replaces the frame's whole click set, so the compact frame's own
    -- left-click-to-target/right-click-menu registration is named explicitly here rather than
    -- risking a blanket "AnyUp"/"AnyDown" interfering with behavior this feature isn't meant to
    -- touch at all.
    if frame.RegisterForClicks and not mouseButtonForwardingApplied[frame] then
        frame:RegisterForClicks("LeftButtonUp", "RightButtonUp", "Button4Down", "Button5Down")
    end
    mouseButtonForwardingApplied[frame] = true
    return true
end

local mouseButtonForwardingPending = false

local function ApplyMouseButtonForwardingToAll()
    local allOk = true
    for frame in pairs(trackedFrames) do
        if not frame:IsForbidden() and not ApplyMouseButtonForwarding(frame) then
            allOk = false
        end
    end
    mouseButtonForwardingPending = not allOk
end

-- ============================================================================
-- The client's own party/raid frame auras
-- ============================================================================
-- The client draws its own buff/debuff icons on these frames (11px, in the same two bottom
-- corners) unless told not to, and nothing here ever told it - so on a character where they
-- were on, every aura showed twice: our icon plus the client's small one in the same corner.
-- Confirmed live: a screenshot with /smuve raidlabels on showed each "duplicate" as one tagged
-- icon of ours plus a smaller untagged one, /smuve dump read the frame's own displayBuffs=true /
-- displayDebuffs=true / buffAuraSize=11, and a second character on the same account, where the
-- client's icons were already off, showed no duplicates at all.
--
-- Switched off the way both reference addons for this client do it (muleyoUI's
-- Theme:DisableDefaultRaidAuras, mini-auras' PartyAuras): through the client's own CVars, never
-- by touching the protected frames. raidFramesCenterBigDefensive is the client's own centered
-- big-defensive icon, which our defensive container replaces.
local NATIVE_AURA_CVARS = { "raidFramesDisplayBuffs", "raidFramesDisplayDebuffs", "raidFramesCenterBigDefensive" }
local nativeAuraCVarsPending = false

-- Only ever writes on a real change: writing a value the client already holds still makes it
-- rebuild the raid frames (per mini-auras' own note on these same CVars). Deferred out of combat
-- for the same reason - a rebuild of protected frames mid-fight is asking for trouble.
--
-- nativeAurasTaken remembers that WE switched them off, so turning this module's auras off hands
-- the client's own icons back - but someone who had already switched those off themselves,
-- before ever enabling this, keeps them off.
local function ApplyNativeAuraCVars()
    if not (GetCVar and SetCVar) then
        return
    end
    if InCombatLockdown() then
        nativeAuraCVarsPending = true
        return
    end
    nativeAuraCVarsPending = false
    local db = DB()
    local wanted
    if db.enabled then
        wanted = "0"
    elseif db.nativeAurasTaken then
        wanted = "1"
    else
        return
    end
    for _, cvar in ipairs(NATIVE_AURA_CVARS) do
        local ok, current = pcall(GetCVar, cvar)
        if ok and current ~= nil and current ~= wanted then
            pcall(SetCVar, cvar, wanted)
        end
    end
    db.nativeAurasTaken = db.enabled and true or nil
end

-- ============================================================================
-- Debug readback (consumed by Debug.lua's /smuve dump)
-- ============================================================================

M.debugState = {}

local function RefreshDebugState()
    local lines = {}
    local count = 0
    local cvars = {}
    for _, cvar in ipairs(NATIVE_AURA_CVARS) do
        local ok, value = pcall(GetCVar, cvar)
        table.insert(cvars, cvar .. "=" .. tostring(ok and value))
    end
    table.insert(lines, "client aura cvars: " .. table.concat(cvars, " | ") ..
        " | enabled=" .. tostring(DB().enabled) .. " | nativeAurasTaken=" .. tostring(DB().nativeAurasTaken))
    for frame in pairs(trackedFrames) do
        count = count + 1
        local state = frameState[frame]
        local unit = frame.unit or (state and state.buffContainer and state.buffContainer.mUIUnit)
        table.insert(lines, (frame.GetName and frame:GetName() or "?") .. " unit=" .. tostring(unit))
        -- Our OWN containers' state, read back directly - a live report of an Edit Mode preview
        -- showing a 3x3 grid of debuff-looking icons suggested every HARMFUL-filtered group
        -- (DebuffsBig max 2 + DebuffsNormal max 5 + CrowdControl max 2 = 9) might be getting
        -- filled with Edit Mode's own preview data at once; this checks what each one actually
        -- holds instead of guessing from the client's native fields below (which this same
        -- report already shows empty for BigDefensiveBuff/DispelOverlay).
        if state then
            for _, entry in ipairs({
                { "buffContainer", state.buffContainer },
                { "debuffContainer", state.debuffContainer },
                { "ccContainer", state.ccContainer },
                { "defensiveContainer", state.defensiveContainer },
            }) do
                local label, container = entry[1], entry[2]
                if container then
                    local okShown, shown = pcall(container.IsShown, container)
                    local okChildren, children = pcall(function() return { container:GetChildren() } end)
                    -- Secret counted apart from false: collapsing the two would read as "nothing
                    -- showing" when the real answer might just be unreadable here.
                    local visibleChildren, secretChildren = 0, 0
                    if okChildren then
                        for _, child in ipairs(children) do
                            local okV, isVisible = pcall(child.IsVisible, child)
                            if okV and S.IsSecret(isVisible) then
                                secretChildren = secretChildren + 1
                            elseif okV and isVisible then
                                visibleChildren = visibleChildren + 1
                            end
                        end
                    end
                    table.insert(lines, string.format(
                        "  %s: mUIUnit=%s shown=%s childCount=%s visibleChildren=%d secretChildren=%d",
                        label, tostring(container.mUIUnit),
                        tostring(okShown and not S.IsSecret(shown) and shown or (okShown and "<secret>" or "error")),
                        tostring(okChildren and #children or "error"), visibleChildren, secretChildren))
                end
            end
        end
        -- The client's OWN aura icons on this frame. A live screenshot with /smuve raidlabels on
        -- showed each "duplicate" as one tagged icon of ours plus a smaller untagged one in the
        -- same corner, and /smuve dump's frame walk lists no such child - but it silently skips
        -- forbidden children. So read the client's own bookkeeping instead: the buffFrames/
        -- debuffFrames-style arrays a compact unit frame keeps in plain Lua fields, plus every
        -- field whose name mentions an aura at all (in case this client names them differently).
        local okFields, fieldsError = pcall(function()
            local visible = frame:IsShown()
            if S.IsSecret(visible) or not visible then
                return
            end
            local fields = {}
            for key, value in pairs(frame) do
                if type(key) == "string" then
                    local lower = key:lower()
                    if lower:find("buff") or lower:find("aura") or lower:find("dispel") then
                        local desc = type(value)
                        if type(value) == "table" then
                            local shown, total = 0, 0
                            for _, item in ipairs(value) do
                                total = total + 1
                                local ok, isShown = pcall(function() return item:IsShown() end)
                                if ok and not S.IsSecret(isShown) and isShown then
                                    shown = shown + 1
                                elseif ok and S.IsSecret(isShown) then
                                    shown = -1
                                end
                            end
                            desc = string.format("table[%d] shown=%s", total, shown == -1 and "<secret>" or tostring(shown))
                        elseif type(value) ~= "function" and not S.IsSecret(value) then
                            desc = tostring(value)
                        end
                        table.insert(fields, key .. "=" .. desc)
                    end
                end
            end
            table.sort(fields)
            table.insert(lines, "  client aura fields: " .. (#fields > 0 and table.concat(fields, " | ") or "none"))
            local okChildren, children = pcall(function() return { frame:GetChildren() } end)
            if okChildren then
                local forbidden = 0
                for _, child in ipairs(children) do
                    local okF, isForbidden = pcall(child.IsForbidden, child)
                    if okF and isForbidden then
                        forbidden = forbidden + 1
                    end
                end
                table.insert(lines, string.format("  children=%d forbidden=%d", #children, forbidden))
            end
            local options = frame.optionTable
            if type(options) == "table" then
                local parts = {}
                for key, value in pairs(options) do
                    if type(key) == "string" and (key:lower():find("buff") or key:lower():find("aura") or key:lower():find("dispel")) then
                        table.insert(parts, key .. "=" .. tostring(value))
                    end
                end
                table.sort(parts)
                table.insert(lines, "  optionTable: " .. (#parts > 0 and table.concat(parts, " | ") or "no aura keys"))
            end
        end)
        if not okFields then
            table.insert(lines, "  client aura fields: error " .. tostring(fieldsError))
        end
    end
    M.debugState.trackedCount = count
    M.debugState.frames = lines
    local excludeCount = 0
    for _ in pairs(raidBuffExclude) do
        excludeCount = excludeCount + 1
    end
    M.debugState.raidBuffExcludeCount = excludeCount
end
M.RefreshDebugState = RefreshDebugState

-- ============================================================================
-- Module lifecycle
-- ============================================================================

local function OnUnitAura(_, unit)
    if S.IsSecret(unit) or not (unit == "player" or unit:find("^party") or unit:find("^raid")) then
        return
    end
    if ScanRaidBuffs(unit) then
        UpdateRaidBuffExclusions()
    end
end

local function OnCombatStateChanged()
    for frame in pairs(trackedFrames) do
        local unit = not frame:IsForbidden() and (frame.displayedUnit or frame.unit)
        if unit then
            ScanRaidBuffs(unit)
        end
    end
    UpdateRaidBuffExclusions()
    if nativeAuraCVarsPending then
        ApplyNativeAuraCVars()
    end
    if soloVisibilityPending then
        ApplySoloVisibility()
    end
    if mouseButtonForwardingPending then
        ApplyMouseButtonForwardingToAll()
    end
end

function M:Init()
    InstallSetUnitHook()
    InstallStylingHooks()
    InstallSoloVisibilityHook()
    InstallEditModeHook()

    S:On("UNIT_AURA", OnUnitAura)
    S:On("PLAYER_REGEN_DISABLED", OnCombatStateChanged)
    S:On("PLAYER_REGEN_ENABLED", OnCombatStateChanged)

    refreshTicker = refreshTicker or C_Timer.NewTicker(1, TickAllFrames)
    ApplyNativeAuraCVars()

    for frame in pairs(trackedFrames) do
        M:RefreshFrame(frame)
        M:ApplyStyling(frame)
    end
    ApplySoloVisibility()
    ApplyMouseButtonForwardingToAll()
end

function M:Refresh()
    ApplyNativeAuraCVars()
    for frame in pairs(trackedFrames) do
        M:RefreshFrame(frame)
        M:ApplyStyling(frame)
    end
    ApplySoloVisibility()
    ApplyMouseButtonForwardingToAll()
    RefreshDebugState()
end
