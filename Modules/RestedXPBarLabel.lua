local _, S = ...
local M = S:NewModule("RestedXPBarLabel")

-- Appends a "Rested +XX%" label to the experience bar's own existing mouseover text (the plain
-- "XP: 1234/5678" Blizzard already shows via ExpBarMixin/StatusTrackingBarMixin) at the bar's
-- right edge, instead of making players hover the tiny exhaustion tick separately to see it (its
-- own GameTooltip, ExhaustionTickMixin:ExhaustionToolTipText, is the only other place Blizzard
-- shows this number).
--
-- An entirely new FontString, never touching Blizzard's own OverlayFrame.Text - hooksecurefunc on
-- the bar's own UpdateCurrentText (keeps the number fresh on every XP change) and
-- UpdateTextVisibility (keeps show/hide in sync with Blizzard's own text - covers both the
-- mouseover-only default and the "always show XP bar text" CVar) is all that's needed; nothing
-- here can taint Blizzard's bar.
--
-- The experience bar isn't a single well-known global on this client - StatusTrackingBarManager
-- holds a pool of interchangeable bar containers instead. Found the same way Polestar's own
-- QoL\XPMark.lua already does it (StatusTrackingBarInfo.BarsEnum.Experience +
-- manager.barContainers[i].bars[exp]) - confirmed by reading its source, per this addon's own
-- CLAUDE.md on checking a known-working addon before guessing at an unfamiliar API shape.

local function DB()
    return S.db.actionbars
end

local function FindXPBar()
    local info = StatusTrackingBarInfo
    local expEnum = type(info) == "table" and type(info.BarsEnum) == "table" and info.BarsEnum.Experience
    local manager = StatusTrackingBarManager
    local containers = expEnum and type(manager) == "table" and manager.barContainers
    if type(containers) ~= "table" then
        return nil
    end
    for i = 1, #containers do
        local bars = containers[i].bars
        local bar = type(bars) == "table" and bars[expEnum]
        if type(bar) == "table" and bar.StatusBar then
            return bar
        end
    end
    return nil
end

local function RestedPercent()
    local xpMax = UnitXPMax and UnitXPMax("player")
    local rested = GetXPExhaustion and GetXPExhaustion()
    if type(xpMax) ~= "number" or xpMax <= 0 or type(rested) ~= "number" or rested <= 0 then
        return nil
    end
    return math.floor(rested / xpMax * 100 + 0.5)
end

local function SyncVisibility(bar)
    local label = bar.smuveRestedLabel
    if not label then
        return
    end
    label:SetShown(DB().showRestedXPPercent and label.smuveHasRested and bar.OverlayFrame.Text:IsShown())
end

local function RefreshText(bar)
    local label = bar.smuveRestedLabel
    if not label then
        return
    end
    local percent = RestedPercent()
    label.smuveHasRested = percent ~= nil
    if percent then
        label:SetText("Rested +" .. percent .. "%")
    end
    SyncVisibility(bar)
end

local function CreateLabel(bar)
    local label = bar.OverlayFrame:CreateFontString(nil, "ARTWORK", "TextStatusBarText")
    label:SetPoint("RIGHT", bar.OverlayFrame, "RIGHT", -16, 0)
    label:Hide()
    bar.smuveRestedLabel = label
end

local hooked = false

local function TryHook()
    if hooked then
        return
    end
    local bar = FindXPBar()
    if not bar then
        return
    end
    hooked = true
    CreateLabel(bar)
    hooksecurefunc(bar, "UpdateCurrentText", RefreshText)
    hooksecurefunc(bar, "UpdateTextVisibility", SyncVisibility)
    RefreshText(bar)
end

function M:Init()
    TryHook()
    if not hooked then
        S:On("PLAYER_ENTERING_WORLD", function()
            TryHook()
        end)
    end
end

function M:Refresh()
    if hooked then
        local bar = FindXPBar()
        if bar then
            RefreshText(bar)
        end
    end
end
