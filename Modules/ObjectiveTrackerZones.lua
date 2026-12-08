local _, S = ...
local M = S:NewModule("ObjectiveTrackerZones")

-- Groups the default objective tracker's quests under zone header rows, instead of one flat list.
-- Blizzard's own tracker has no such option for regular quests (confirmed by reading
-- Blizzard_QuestObjectiveTracker.lua directly - only the World Quest module sorts "in area" vs
-- not, with a single flat header, no per-zone sub-headers anywhere). Every per-quest render still
-- goes through Blizzard's own UpdateSingle/DoQuestObjectives and uses Blizzard's own quest blocks
-- unmodified; this module only moves things around AFTER Blizzard's own layout pass has already
-- positioned them, and draws its own zone-header rows entirely outside Blizzard's block system
-- (see "Zone header rows" below for why).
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
-- hooksecurefunc avoids that: Blizzard's own LayoutContents runs first, untouched and untainted,
-- and only after it returns does our hook run.
--
-- hooksecurefunc alone wasn't the full fix either: the hook still calls SetPoint directly on
-- Blizzard's own quest-block frames (see ReflowGrouped below), and LayoutContents can run
-- synchronously inside Edit Mode's own InvokeOnAnyEditModeSystemAnchorChanged dispatch - a
-- secureexecuterange + pcall loop over every registered Edit Mode system, confirmed by reading
-- EditModeManager.lua directly. Taint from that SetPoint call bled into whichever sibling
-- system's anchor-changed callback secureexecuterange ran next in the same loop, reproduced live
-- as the exact same GetAuraDataByIndex() warning as the direct-override bug above, even with the
-- hooksecurefunc fix for THAT issue already in place. Fixed by deferring the actual reflow one
-- frame via C_Timer.After(0, ...), so it always runs after that dispatch has fully returned
-- instead of inside it.
--
-- NOT a second GetBlock/LayoutBlock replay either (the first rewrite that fixed the taint warning
-- did this, and broke live with a DIFFERENT bug - a genuine in-game Lua error, not just a silent
-- taint report): QuestObjectiveTracker:BeginLayout() calls self:UpdateCachedOrderList() - BEFORE
-- it clears self.firstBlock - which walks self.firstBlock -> block.nextBlock to build Blizzard's
-- own cross-cycle block cache/index. Replaying quests through GetBlock/LayoutBlock a second time
-- per cycle, in zone-grouped order, re-links every block's .nextBlock pointer to match OUR order
-- and threads foreign zone-header blocks into that same chain - so the NEXT cycle's
-- UpdateCachedOrderList walks a chain that no longer matches what Blizzard's own flat pass
-- produced, desyncing its cache indexing across cycles. Confirmed live: this surfaced as an
-- "Action[SetPoint] failed because[Cannot anchor to a region dependent on it]" error from
-- Blizzard's own AnchorBlock/GetBlock, on a LATER cycle, with no SmuveUI frames anywhere in the
-- stack - two pooled block frames ended up with stale, contradictory anchor relationships left
-- over from a previous cycle's different ordering.
--
-- The fix: never call GetBlock/LayoutBlock/UpdateSingle a second time for quest content, and
-- never touch self.firstBlock/self.lastBlock/self.usedBlocks at all. Instead, read the chain
-- Blizzard's own flat pass already built this cycle (self.firstBlock -> block.nextBlock, each
-- block's own .id is the questID it was fetched with) WITHOUT resetting it, group those SAME
-- block objects by zone, and simply override each block's own "TOP" anchor point to restack them
-- in grouped order - SetPoint with a point name Blizzard's AnchorBlock already used (it sets
-- TOP+LEFT+RIGHT) replaces only that one point, leaving the LEFT/RIGHT/width setup AnchorBlock
-- already worked out per block type untouched. Blizzard's own nextBlock chain and block cache are
-- never written to, so the next cycle's BeginLayout/UpdateCachedOrderList sees exactly what its
-- own flat pass produced, same as if this addon didn't exist.
--
-- Zone header rows are therefore NOT Blizzard blocks at all (no more GetBlock/LayoutBlock calls
-- for them either, for the same reason) - they're plain addon-owned Frames, pooled and positioned
-- by this module alone, parented to QuestObjectiveTracker.ContentsFrame alongside the real quest
-- blocks but never registered with Blizzard's usedBlocks/firstBlock/cache system.
--
-- Known limitation: self.firstBlock still points at whichever block Blizzard's OWN flat pass
-- treated as first, not at this module's own first VISUAL element (which might now be one of our
-- header frames sitting above it) - deliberately left alone rather than assigned a foreign frame
-- type Blizzard's own block-specific code might not expect. Only known consequence: some other
-- Blizzard code that re-anchors self.firstBlock directly (slide/collapse animations) could
-- momentarily snap that one block back toward the top of the flat chain instead of its grouped
-- position, until the next layout pass restacks it. Not expected to be common; watch Debug.lua's
-- objectiveTrackerZones dump (lastRun/lastError) if ever reported.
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

-- Walks the chain Blizzard's own flat LayoutContents already built this cycle, WITHOUT resetting
-- or replaying it (see module header comment for why that matters). Each block's own .id is the
-- questID it was fetched with (QuestObjectiveTracker:GetBlock(questID, ...)).
local function CollectFlatBlocks(self)
    local blocks = {}
    local block = self.firstBlock
    while block do
        table.insert(blocks, block)
        block = block.nextBlock
    end
    return blocks
end

-- Preserves Blizzard's own quest order (already priority-sorted - super-tracked/current-zone
-- quests first) and just clusters same-zone quests together, in the order each zone's first
-- (highest-priority) quest was encountered. Same technique as EllesmereUI's quest tracker uses
-- for its own zone grouping.
local function GroupByZone(blocks)
    local order, groups = {}, {}
    for _, block in ipairs(blocks) do
        local zone = ZoneForQuest(block.id)
        if not groups[zone] then
            groups[zone] = {}
            table.insert(order, zone)
        end
        table.insert(groups[zone], block)
    end
    return order, groups
end

-- ============================================================================
-- Zone header rows - plain addon-owned frames, deliberately never registered with
-- QuestObjectiveTracker's own block pool/cache (see module header comment for why).
-- ============================================================================

local HEADER_FONT = "ObjectiveTrackerHeaderFont" -- Blizzard's 14pt header font, distinct from the
                                                  -- 12pt font quest titles use underneath it.
local HEADER_COLOR = NORMAL_FONT_COLOR
local HEADER_EXTRA_HEIGHT = 4 -- a little breathing room below each header before its quests start

local headerPool = {}

local function AcquireHeaderFrame(parent, index)
    local frame = headerPool[index]
    if not frame then
        frame = CreateFrame("Frame", nil, parent)
        frame.HeaderText = frame:CreateFontString(nil, "ARTWORK")
        frame.HeaderText:SetFontObject(HEADER_FONT)
        frame.HeaderText:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
        frame.HeaderText:SetJustifyH("LEFT")
        headerPool[index] = frame
    end
    frame.HeaderText:SetTextColor(HEADER_COLOR.r, HEADER_COLOR.g, HEADER_COLOR.b)
    return frame
end

local function ReleaseHeadersFrom(index)
    for i = index, #headerPool do
        headerPool[i]:Hide()
    end
end

-- ============================================================================
-- Post-layout reflow (hooksecurefunc, not an override, and not a second GetBlock/LayoutBlock
-- pass - see module header comment)
-- ============================================================================

local function ReflowGrouped(self)
    local _, instanceType = IsInInstance()
    if instanceType == "arena" then
        ReleaseHeadersFrom(1)
        return
    end

    -- Reflects whatever Blizzard's own flat pass, which already ran once this cycle just before
    -- this hook fired, determined.
    if self:HasSkippedBlocks() then
        return
    end

    local blocks = CollectFlatBlocks(self)
    if #blocks == 0 then
        ReleaseHeadersFrom(1)
        return
    end

    local order, groups = GroupByZone(blocks)
    M.debugState.lastGroupCount = #order
    M.debugState.lastZones = table.concat(order, " | ")

    local blockGap = self.fromBlockOffsetY or -10
    local headerGap = self.fromHeaderOffsetY or -10
    local offsetX = self.blockOffsetX or 0
    local rightSpacing = self.rightEdgeFrameSpacing or 0

    local previousFrame, previousPoint, gap = self.ContentsFrame, "TOP", 0
    local totalHeight = self.headerHeight or 0
    local headerIndex = 0

    for _, zoneName in ipairs(order) do
        headerIndex = headerIndex + 1
        local header = AcquireHeaderFrame(self.ContentsFrame, headerIndex)
        header.HeaderText:SetText(zoneName)
        header:ClearAllPoints()
        header:SetHeight(header.HeaderText:GetStringHeight() + HEADER_EXTRA_HEIGHT)
        header:SetPoint("LEFT", self.ContentsFrame, "LEFT", offsetX, 0)
        header:SetPoint("RIGHT", self.ContentsFrame, "RIGHT", -rightSpacing, 0)
        header:SetPoint("TOP", previousFrame, previousPoint, 0, gap)
        header:Show()
        totalHeight = totalHeight + header:GetHeight() - gap
        previousFrame, previousPoint, gap = header, "BOTTOM", headerGap

        for _, block in ipairs(groups[zoneName]) do
            -- Only the TOP point is overridden - LEFT/RIGHT/width stay exactly as Blizzard's own
            -- AnchorBlock already set them for this block's specific type.
            block:SetPoint("TOP", previousFrame, previousPoint, 0, gap)
            totalHeight = totalHeight + (block.height or 0) - gap
            previousFrame, previousPoint, gap = block, "BOTTOM", blockGap
        end
    end

    ReleaseHeadersFrom(headerIndex + 1)
    self.contentsHeight = totalHeight
end

local hooked = false
local reportedError = false
local pendingReflow = false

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
            ReleaseHeadersFrom(1)
            return
        end
        if pendingReflow then
            -- Already scheduled for this frame - coalesce, since LayoutContents can run several
            -- times before the deferred call below fires (see module header comment for why it's
            -- deferred at all).
            return
        end
        pendingReflow = true
        C_Timer.After(0, function()
            pendingReflow = false
            -- Reported once (not every layout pass, which can run several times a second) so a
            -- real break surfaces instead of silently repeating forever.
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
