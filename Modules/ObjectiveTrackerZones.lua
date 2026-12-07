local _, S = ...
local M = S:NewModule("ObjectiveTrackerZones")

-- Groups the default objective tracker's quests under zone header rows, instead of one flat list.
-- Blizzard's own tracker has no such option for regular quests (confirmed by reading
-- Blizzard_QuestObjectiveTracker.lua directly - only the World Quest module sorts "in area" vs
-- not, with a single flat header, no per-zone sub-headers anywhere). Every per-quest render still
-- goes through Blizzard's own UpdateSingle/DoQuestObjectives, and the zone header rows reuse
-- Blizzard's own generic ObjectiveTrackerBlockTemplate (just a HeaderText + a button, disabled
-- here) through the module's own GetBlock/LayoutBlock pooling - so the frame, scrolling,
-- collapsing and block pooling are all still Blizzard's, not a custom container of ours.
--
-- NOT a LayoutContents override (an earlier version of this module was exactly that, released in
-- 0.14.0): replacing the live method reference taints it permanently, since every future caller
-- of QuestObjectiveTracker.LayoutContents - including Blizzard's own tracker-wide Update() sweep
-- and Edit Mode's anchor-changed dispatch, neither of which has anything to do with quests -
-- now runs addon code first. Confirmed live via reported Lua taint warnings
-- ("GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'SmuveUI'") firing
-- from ShouldShowMawBuffs and from ExitEditMode/InvokeOnAnyEditModeSystemAnchorChanged - neither
-- of which this module calls directly, but both share a call stack with QuestObjectiveTracker's
-- own update/anchor handling, so they inherited the taint riding along with it.
--
-- hooksecurefunc avoids this: Blizzard's own LayoutContents runs first, untouched and untainted,
-- and only after it returns does our hook run, which is the documented reason hooksecurefunc
-- exists instead of everyone hand-rolling "capture original, replace with a wrapper that calls
-- both" themselves (that pattern has the exact same taint problem as the override this replaced).
-- Every other hooksecurefunc in this addon (Nameplates.lua, RaidFrames.lua, DarkMode.lua, ...)
-- reflows/restyles Blizzard's own frames this same way with no taint reports; this was the one
-- spot using a direct override instead, and the one spot with a taint report.
--
-- The tradeoff: Blizzard's real LayoutContents lays every quest out in FLAT order first (no zone
-- headers), accumulating its own block chain/height bookkeeping for that flat pass. The hook below
-- resets that bookkeeping back to its pre-layout baseline and replays the exact same
-- GetBlock/LayoutBlock/UpdateSingle calls Blizzard's own flat pass already used - keyed by
-- questID, so it reuses the SAME blocks rather than creating new ones - now in zone-grouped order
-- with header rows interleaved. AddAutoQuestObjectives/WatchMoney are deliberately NOT called
-- again here (Blizzard's own pass just called them once already; calling them a second time per
-- layout isn't known to be idempotent and isn't worth the risk).
--
-- Known limitation (untested live as of this rewrite): if the grouped pass - header rows cost a
-- little extra height the flat pass's own fit check never accounted for - runs out of room
-- partway through, UpdateSingle/InsertZoneHeader returns false and this bails out, same as
-- before, but unlike the old override it has no clean "just call Blizzard's original layout
-- instead" fallback once the chain's been reset, since Blizzard's real pass already ran earlier
-- in this same cycle and won't run again until the next MarkDirty. Expected to be rare (same
-- total quest content, just reordered, plus a handful of header rows), and the tracker self-heals
-- on the next layout pass regardless; watch Debug.lua's objectiveTrackerZones dump
-- (lastRun/lastError) if a half-laid-out tracker is ever actually reported.
--
-- Patched on the live QuestObjectiveTracker INSTANCE, not the QuestObjectiveTrackerMixin table -
-- confirmed live (via /smuve dump) that patching the mixin table alone installs cleanly but is
-- never actually called: Blizzard's Mixin() copies each function onto the instance once at
-- creation, so the instance already holds its own copy of the original LayoutContents and never
-- looks the method up from the mixin table again afterward.

local function DB()
    return S.db.qol
end

local function Supported()
    return QuestObjectiveTracker ~= nil and type(QuestObjectiveTracker.LayoutContents) == "function" and
        C_QuestLog and C_QuestLog.GetHeaderIndexForQuest and C_QuestLog.GetInfo and
        ObjectiveTrackerFrame ~= nil
end

function M:IsSupported()
    return Supported()
end

local function ShouldGroup()
    return DB().groupQuestsByZone and Supported()
end

-- ============================================================================
-- Zone lookup
-- ============================================================================

local UNGROUPED_LABEL = "Other"

local function ZoneForQuest(questID)
    local headerIndex = C_QuestLog.GetHeaderIndexForQuest(questID)
    if not headerIndex then
        return UNGROUPED_LABEL
    end
    local info = C_QuestLog.GetInfo(headerIndex)
    return (info and info.title) or UNGROUPED_LABEL
end

-- Preserves Blizzard's own quest order (from BuildQuestWatchInfos, already priority-sorted -
-- super-tracked/current-zone quests first) and just clusters same-zone quests together, in the
-- order each zone's first (so highest-priority) quest was encountered. Same technique as
-- EllesmereUI's quest tracker uses for its own zone grouping.
local function GroupByZone(infos)
    local order, groups = {}, {}
    for _, info in ipairs(infos) do
        local questID = info.quest:GetID()
        local zone = ZoneForQuest(questID)
        if not groups[zone] then
            groups[zone] = {}
            table.insert(order, zone)
        end
        table.insert(groups[zone], info.quest)
    end
    return order, groups
end

-- ============================================================================
-- Zone header row
-- ============================================================================

local HEADER_TEMPLATE = "ObjectiveTrackerBlockTemplate" -- Blizzard's own plain header block: a
                                                          -- HeaderText FontString and a button,
                                                          -- nothing quest-specific
-- The template's HeaderText inherits "ObjectiveTrackerLineFont" (12pt) by default - the same font
-- quest titles already use - which is why an unstyled zone header barely reads as a header at all.
-- Blizzard ships a second, 14pt font ("ObjectiveTrackerHeaderFont") for exactly this purpose; white
-- also keeps it visually distinct from the gold quest-title text underneath it.
local HEADER_FONT = "ObjectiveTrackerHeaderFont"
local HEADER_COLOR = NORMAL_FONT_COLOR
local HEADER_EXTRA_HEIGHT = 4 -- a little breathing room below the header before its quests start

local function InsertZoneHeader(trackerModule, zoneName)
    local block = trackerModule:GetBlock("SmuveZoneHeader:" .. zoneName, HEADER_TEMPLATE)
    block.HeaderText:SetFontObject(HEADER_FONT)
    block:SetHeader(zoneName)
    block.HeaderText:SetTextColor(HEADER_COLOR.r, HEADER_COLOR.g, HEADER_COLOR.b)
    block.height = block.height + HEADER_EXTRA_HEIGHT
    if block.HeaderButton then
        block.HeaderButton:EnableMouse(false) -- a zone name isn't a quest; nothing to click here
    end
    return trackerModule:LayoutBlock(block)
end

-- ============================================================================
-- Post-layout reflow (hooksecurefunc, not an override - see header comment)
-- ============================================================================

local function ReflowGrouped(self)
    local _, instanceType = IsInInstance()
    if instanceType == "arena" then
        return
    end

    -- Reflects whatever Blizzard's own flat pass, which already ran once this cycle just before
    -- this hook fired, determined - not re-checked here, since we don't call
    -- AddAutoQuestObjectives again ourselves.
    if self:HasSkippedBlocks() then
        return
    end

    local infos = self:BuildQuestWatchInfos()
    local order, groups = GroupByZone(infos)
    M.debugState.lastGroupCount = #order
    M.debugState.lastZones = table.concat(order, " | ")

    -- Reset the flat pass's own chain/height bookkeeping back to its pre-layout baseline (the
    -- same values BeginLayout itself would have started from) before replaying in grouped order,
    -- so this second pass replaces rather than stacks onto the first one's numbers.
    self.contentsHeight = self.headerHeight or 0
    self.firstBlock = nil
    self.lastBlock = nil

    for _, zoneName in ipairs(order) do
        if not InsertZoneHeader(self, zoneName) then
            return
        end
        for _, quest in ipairs(groups[zoneName]) do
            if not self:UpdateSingle(quest) then
                return
            end
        end
    end
end

local hooked = false
local reportedError = false

-- Consumed by Debug.lua's /smuve dump - most players don't have Lua error popups enabled, so a
-- pcall'd failure in here would otherwise vanish with no visible sign it ever happened.
M.debugState = { patched = false, lastRun = nil, lastError = nil, lastGroupCount = nil }

local function InstallLayoutHook()
    if hooked or not Supported() then
        return
    end
    hooked = true
    M.debugState.patched = true
    hooksecurefunc(QuestObjectiveTracker, "LayoutContents", function(self)
        if not ShouldGroup() then
            M.debugState.lastRun = "grouping off (ShouldGroup() false)"
            return
        end
        -- Reported once (not every layout pass, which can run several times a second) so a real
        -- break surfaces instead of silently repeating forever.
        local ok, err = pcall(ReflowGrouped, self)
        M.debugState.lastRun = ok and "ok" or ("error: " .. tostring(err))
        if not ok then
            M.debugState.lastError = tostring(err)
            if not reportedError then
                reportedError = true
                geterrorhandler()(tostring(err))
            end
        end
    end)
end

-- ============================================================================
-- Module lifecycle
-- ============================================================================

function M:Init()
    InstallLayoutHook()
    if not hooked then
        -- S:On hands every handler (event, ...) - the addon name isn't filtered on here, same as
        -- Modules\ObjectiveTracker.lua's own ADDON_LOADED handler does it: just re-check and
        -- install the moment it becomes possible, which is cheap enough to do on every fire.
        S:On("ADDON_LOADED", function()
            if not hooked then
                InstallLayoutHook()
                if hooked then
                    M:Refresh()
                end
            end
        end)
    end
end

function M:Refresh()
    if Supported() and QuestObjectiveTracker.MarkDirty then
        QuestObjectiveTracker:MarkDirty()
    end
end
