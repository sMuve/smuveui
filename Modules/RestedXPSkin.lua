local _, S = ...
local M = S:NewModule("RestedXPSkin")

-- RestedXP (the RXPGuides addon folder, see Modules\ObjectiveTracker.lua for how this addon
-- already detects it) ships its own third-party theming API (its Themes.lua,
-- addon:RegisterTheme()) - used here instead of reaching into its frames with texture hooks, the
-- unsupported approach that caused this addon's own taint headaches on Blizzard's protected UI
-- all session. No new art: this reuses RestedXP's own existing "DarkMode" built-in theme's
-- border/banner textures (Textures\DarkMode\rxp-banner.blp, rxp-borders.blp - nothing created by
-- SmuveUI), overriding only its colors (to match SmuveUI's own near-black dark mode shade) and
-- its font (S:GetFont(), the same font every other SmuveUI-drawn piece of text uses).
--
-- Timing: RXPGuides loads alphabetically before SmuveUI, so its own OnInitialize - and the
-- one-time _G.RXPGuides_Themes import it does there - can run before any of SmuveUI's files even
-- load. That documented global-table mechanism can't be relied on here. RegisterTheme() itself has
-- no such requirement (it only inserts into live tables RestedXP's options UI reads on demand), so
-- this waits for RXPGuides to exist via AceAddon-3.0's own registry instead, at SmuveUI's usual
-- module Init time (PLAYER_LOGIN) - by then RXPGuides, if installed, has always finished loading.
--
-- This only ever registers the theme as an available option - RestedXP never auto-switches a
-- user's active theme out from under them, so picking "SmuveUI" in RestedXP's own theme settings
-- (Settings -> Appearance -> Theme) is a one-time step left to the user.

-- RestedXP's flight-timer bars (LibCandyBar-3.0, Timers.lua) are a wholly separate system from its
-- own theme - a bare "Interface\CHARACTERFRAME\BarFill" texture and LibCandyBar's own shared
-- default font are both hardcoded in Timers.lua/the library itself, neither ever reads from
-- RXP:RegisterTheme(). LibCandyBar does expose plain per-bar SetFont/SetTexture methods though
-- (confirmed via its own source, libs\LibCandyBar-3.0\LibCandyBar-3.0.lua) - addon.StartTimer
-- (Timers.lua) is the one place that creates or reuses a bar, so wrapping that (rather than
-- guessing when a bar already exists) catches every one regardless of when the player actually
-- starts a timer, without touching the shared library's own defaults (which every other addon
-- embedding LibCandyBar-3.0 also relies on).
local function ApplyBarStyle(bar)
    if not bar or not bar.SetFont then
        return
    end
    -- Keeps the bar's own current size/outline flags, only swaps the font file - candyBarLabel is
    -- an internal field, but one the library's own :GetLabel()/:SetLabel() already reach into the
    -- same way, so this isn't reaching any further than the library itself does.
    local label = bar.candyBarLabel
    local _, size, flags = label and label.GetFont and label:GetFont()
    pcall(bar.SetFont, bar, S:GetFont(), size or 10, flags or "OUTLINE")
    local barTextures = S.modules and S.modules.BarTextures
    local texturePath = barTextures and barTextures.GetTexturePath and barTextures:GetTexturePath()
    if texturePath and bar.SetTexture then
        pcall(bar.SetTexture, bar, texturePath)
    end
end

local function HookFlightTimers(RXP)
    if RXP.smuveStartTimerHooked or type(RXP.StartTimer) ~= "function" then
        return
    end
    RXP.smuveStartTimerHooked = true
    local original = RXP.StartTimer
    RXP.StartTimer = function(...)
        local bar = original(...)
        pcall(ApplyBarStyle, bar)
        return bar
    end
    -- Any bar already running this session (e.g. a /reload mid-flight) - StartTimer itself is only
    -- reached again the next time one starts or finishes.
    local container = RXP.RXPFrame and RXP.RXPFrame.BarContainer
    if container and container.bars then
        for _, bar in pairs(container.bars) do
            pcall(ApplyBarStyle, bar)
        end
    end
end

local function BuildTheme()
    return {
        name = "SmuveUI",
        displayName = "SmuveUI",
        -- Shows in RestedXP's own theme dropdown as "<displayName> by <author>" (its own
        -- Themes.lua, GetThemeOptions) - "name" stays "SmuveUI" regardless (that's the lookup key
        -- stored in profile.activeTheme, checked below - renaming it would stop this module
        -- recognizing a character's already-saved choice).
        author = "Smuve",
        -- Same guard RestedXP's own alternate themes use: hidden while Gold Assistant mode (its
        -- own dedicated gold theme) is active, never user-relevant at the same time as this one.
        applicable = function() return not (RXPCData and RXPCData.GA) end,
        background = { 25 / 255, 25 / 255, 25 / 255, 1 },
        bottomFrameBG = { 13 / 255, 13 / 255, 13 / 255, 1 },
        bottomFrameHighlight = { 45 / 255, 45 / 255, 45 / 255, 1 },
        mapPins = { 0.85, 0.85, 0.85, 1 },
        tooltip = "|cFFD9D9D9",
        texturePath = "Interface/AddOns/RXPGuides/Textures/DarkMode/",
        headerTexture = "rxp-banner",
        font = S:GetFont(),
        textColor = { 1, 1, 1 },
    }
end

function M:Init()
    local AceAddon = LibStub and LibStub("AceAddon-3.0", true)
    local RXP = AceAddon and AceAddon:GetAddon("RXPGuides", true)
    if not RXP or type(RXP.RegisterTheme) ~= "function" then
        return
    end
    RXP:RegisterTheme(BuildTheme())

    -- RestedXP's own AceAddon-3.0 initializes it on ITS OWN ADDON_LOADED, which fires as soon as
    -- its files finish loading - well before SmuveUI's files even start (RXPGuides < SmuveUI
    -- alphabetically), and definitely before this module's own Init() (SmuveUI's usual module
    -- timing, PLAYER_LOGIN) runs. So RestedXP's very first "apply my saved theme" pass always runs
    -- before "SmuveUI" even exists in its registry, silently falls back to its own default theme -
    -- confirmed live as the skin resetting on every reload even after being explicitly selected
    -- once. If SmuveUI IS the user's saved choice, this forces the same refresh RestedXP's own
    -- ReloadTheme() does (fonts included, not just LoadActiveTheme()'s color/backdrop pass - fonts
    -- are baked into each text object's SetFont call at creation time, so the font never actually
    -- took on anything RestedXP had already built before our theme existed) now that the theme is
    -- actually there to find - deliberately bypassing ReloadTheme()'s own enableThemeLiveReload
    -- gate, since that guards an expensive LIVE mid-session theme switch, not this one-time,
    -- necessary login-time correction.
    local profile = RXP.settings and RXP.settings.profile
    if profile and profile.activeTheme == "SmuveUI" then
        pcall(RXP.LoadActiveTheme, RXP)
        -- LoadActiveTheme sets addon.font from the theme, but the guide window's header
        -- ("GuideName.text") and footer ("Footer.text") are never refreshed by anything else here
        -- (RenderFrame/v2.UpdateGuideWindow/UpdateTheme below don't touch them) - RestedXP's own
        -- startup already baked in whatever font its default theme had, via a single
        -- addon.UpdateGuideFontSize() call that ran before "SmuveUI" existed in its registry (same
        -- load-order issue as the comment above). Confirmed live: those two stayed on the default
        -- font even after everything else correctly reskinned. Its own font-size setting change
        -- (RXPGuides.lua) re-triggers the exact same function, which is why that path works.
        pcall(RXP.UpdateGuideFontSize)
        pcall(RXP.RenderFrame, RXP, "themeReload")
        if RXP.v2 then
            pcall(RXP.v2.ConvertThemes, RXP.v2)
            pcall(RXP.SetupArrow, RXP)
            if RXP.v2.IsGuideWindowEnabled and RXP.v2:IsGuideWindowEnabled() then
                pcall(RXP.v2.UpdateGuideWindow, RXP.v2)
                local ok, window = pcall(RXP.v2.GetGuideWindow, RXP.v2)
                if ok and window and window.UpdateTheme then
                    pcall(window.UpdateTheme, window, {})
                end
                pcall(RXP.v2.UpdateActiveStepTheme, RXP.v2)
            end
        end
        HookFlightTimers(RXP)
    end
end
