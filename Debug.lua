local _, S = ...

-- /smuve dump: writes what the client actually has (frame structure, texts, chat settings) into
-- its own SmuveUIDebugDB SavedVariables global, so it can be read from disk after a /reload
-- without it being mixed into (or bloating) S.db/SmuveUIDB's real settings and chat history.

local function Safe(value)
    if S.IsSecret(value) then
        return "<secret>"
    end
    return value
end

-- Always-on (not just while dumping) so a popup that was shown and dismissed before the next
-- /smuve dump still shows up - e.g. the item-delete confirmation, which only stays up for a
-- moment. Keeps the last 10.
local recentPopups = {}
hooksecurefunc("StaticPopup_Show", function(which, text_arg1, text_arg2)
    table.insert(recentPopups, 1, string.format("%s | arg1=%s | arg2=%s", tostring(which),
        tostring(Safe(text_arg1)), tostring(Safe(text_arg2))))
    for i = #recentPopups, 11, -1 do
        table.remove(recentPopups, i)
    end
end)

local function NameOf(region)
    if not region then
        return "nil"
    end
    local ok, name = pcall(function()
        return (region.GetDebugName and region:GetDebugName()) or region:GetName() or tostring(region)
    end)
    if not ok then
        return "?"
    end
    -- tostring() on a secret value stays secret (it doesn't sanitize), unlike Safe() elsewhere
    -- in this file, which is why this slipped into a table.concat further up the call chain.
    if S.IsSecret(name) then
        return "<secret>"
    end
    return tostring(name)
end

local function Points(region)
    local points = {}
    -- GetNumPoints() itself can come back secret for some protected frames (TargetFrameSpellBar
    -- does); used directly as a `for` limit that throws outright ("'for' limit must be a
    -- number"), unlike the point/x/y values below which just degrade to "<secret>" via Safe().
    local count = region:GetNumPoints()
    if S.IsSecret(count) then
        return "<secret point count>"
    end
    for i = 1, count do
        -- GetPoint() itself can throw outright ("Can't measure restricted regions") on some
        -- nameplate elements rather than just degrading to secret values - confirmed live on
        -- PlayerLevelDiffFrame/ClassificationFrame's own regions, where that uncaught error
        -- previously took down Describe()'s entire line for them (name, size, color and all,
        -- since Walk only pcalls the whole Describe call, not this loop specifically).
        local ok, point, relativeTo, relativePoint, x, y = pcall(region.GetPoint, region, i)
        if ok then
            table.insert(points, string.format("%s>%s:%s(%.1f,%.1f)", tostring(Safe(point)), NameOf(relativeTo),
                tostring(Safe(relativePoint)), tonumber(Safe(x)) or 0, tonumber(Safe(y)) or 0))
        else
            table.insert(points, "<restricted>")
        end
    end
    return table.concat(points, " ")
end

local function Describe(region, depth)
    local shown = region:IsShown()
    local parts = {
        string.rep(".", depth) .. region:GetObjectType(),
        NameOf(region),
        S.IsSecret(shown) and "<secret>" or (shown and "shown" or "hidden"),
        string.format("%.1fx%.1f", tonumber(Safe(region:GetWidth())) or -1, tonumber(Safe(region:GetHeight())) or -1),
    }
    if region.GetFrameStrata and region.GetFrameLevel then
        table.insert(parts, "strata=" .. tostring(Safe(region:GetFrameStrata())) ..
            " level=" .. tostring(Safe(region:GetFrameLevel())))
    end
    if region:IsObjectType("Texture") then
        -- Safe() on atlas/file/layer too: confirmed live (a dump taken mid-cast) that a texture's
        -- atlas or file can itself come back secret in combat - the player mana bar's
        -- FeedbackFrame textures and ManaCostPredictionBar.FillMask did - and tostring() keeps a
        -- secret value secret, so the unguarded version lost the whole line to a concat error.
        table.insert(parts, "atlas=" .. tostring(Safe(region.GetAtlas and region:GetAtlas())))
        table.insert(parts, "file=" .. tostring(Safe(region:GetTexture())))
        table.insert(parts, "layer=" .. tostring(Safe(region:GetDrawLayer())))
        local r, g, b, a = region:GetVertexColor()
        table.insert(parts, string.format("color=%.2f,%.2f,%.2f,%.2f", tonumber(Safe(r)) or -1,
            tonumber(Safe(g)) or -1, tonumber(Safe(b)) or -1, tonumber(Safe(a)) or -1))
        -- Glow/flash textures animate their own alpha rather than their vertex color; visible
        -- tells a "shown" texture under a hidden parent apart from one really on screen.
        table.insert(parts, "alpha=" .. tostring(Safe(region:GetAlpha())) ..
            " visible=" .. tostring(Safe(region:IsVisible())) ..
            " blend=" .. tostring(Safe(region.GetBlendMode and region:GetBlendMode())))
    elseif region:IsObjectType("FontString") then
        table.insert(parts, "text=" .. tostring(Safe(region:GetText())))
        table.insert(parts, "alpha=" .. tostring(Safe(region:GetAlpha())))
        table.insert(parts, "visible=" .. tostring(region:IsVisible()))
        table.insert(parts, "layer=" .. tostring(region:GetDrawLayer()))
        local r, g, b, a = region:GetTextColor()
        table.insert(parts, string.format("textcolor=%.2f,%.2f,%.2f,%.2f", tonumber(Safe(r)) or -1,
            tonumber(Safe(g)) or -1, tonumber(Safe(b)) or -1, tonumber(Safe(a)) or -1))
        table.insert(parts, "stringwidth=" .. tostring(Safe(region:GetStringWidth())))
        if region.HasSecretValues then
            table.insert(parts, "secretvalues=" .. tostring(region:HasSecretValues()))
        end
        local font, size, flags = region:GetFont()
        font, size, flags = Safe(font), Safe(size), Safe(flags)
        table.insert(parts, "font=" .. tostring(font) .. "@" .. tostring(size) ..
            " flags=" .. tostring(flags == "" and "<none>" or flags))
    end
    table.insert(parts, Points(region))
    return table.concat(parts, " | ")
end

-- Protects against "script ran too long". Confirmed live twice now from two unrelated causes -
-- MinimapCluster's edit-mode selection/highlight nine-slices, and separately Questie's quest-pin
-- icons (each one its own frame plus 2-3 regions: texture, overlayTexture, glowTexture) - so the
-- budget charges for EVERY region described, not just every frame walked: the first version only
-- charged per-frame, which Questie's pin count (regions, not frames, dominating the total work)
-- blew straight through while the counter was nowhere near zero. budget is created fresh at the
-- top-level call (depth 0) and threaded through recursion to cap total work across the whole
-- walk, not just per branch.
local WALK_FRAME_BUDGET = 1200

local function Walk(frame, depth, maxDepth, lines, budget)
    if depth == 0 then
        budget = { remaining = WALK_FRAME_BUDGET }
    end
    if not frame or frame:IsForbidden() then
        return
    end
    if budget.remaining <= 0 then
        if budget.remaining == 0 then
            table.insert(lines, "... truncated: hit the " .. WALK_FRAME_BUDGET .. "-item dump budget")
            budget.remaining = -1
        end
        return
    end
    budget.remaining = budget.remaining - 1
    local ok, line = pcall(Describe, frame, depth)
    table.insert(lines, ok and line or ("error: " .. tostring(line)))
    -- GetRegions()/GetChildren() themselves can throw outright ("Attempt to access forbidden
    -- object...") on some of a protected frame's own native children, even when IsForbidden()
    -- above said the frame itself was fine - confirmed live walking into TargetFrame's real
    -- Blizzard aura buttons, which crashed the whole dump uncaught. Both calls are pcall-wrapped
    -- for exactly that reason.
    local regionsOk, regions = pcall(function() return { frame:GetRegions() } end)
    if regionsOk then
        for _, region in ipairs(regions) do
            if budget.remaining <= 0 then
                break
            end
            budget.remaining = budget.remaining - 1
            local regionOk, regionLine = pcall(Describe, region, depth + 1)
            table.insert(lines, regionOk and regionLine or ("error: " .. tostring(regionLine)))
        end
    else
        table.insert(lines, "error getting regions: " .. tostring(regions))
    end
    if depth < maxDepth then
        local childrenOk, children = pcall(function() return { frame:GetChildren() } end)
        if childrenOk then
            for _, child in ipairs(children) do
                Walk(child, depth + 1, maxDepth, lines, budget)
            end
        else
            table.insert(lines, "error getting children: " .. tostring(children))
        end
    end
end

-- Every font string under a frame whose name mentions "name".
local function NameStrings(frame, lines, depth)
    if not frame or depth > 6 or frame:IsForbidden() then
        return
    end
    -- Same reasoning as Walk() above: GetRegions()/GetChildren() themselves can throw outright
    -- on some of a protected frame's native children even past the IsForbidden() check, so both
    -- are pcall-wrapped (confirmed live: this crashed uncaught here, the one recursive walker
    -- that predates that fix being added to Walk() itself).
    local regionsOk, regions = pcall(function() return { frame:GetRegions() } end)
    if regionsOk then
        for _, region in ipairs(regions) do
            local ok, isFontString = pcall(region.IsObjectType, region, "FontString")
            if ok and isFontString and NameOf(region):lower():find("name") then
                local describeOk, line = pcall(Describe, region, 0)
                table.insert(lines, describeOk and line or ("error: " .. tostring(line)))
            end
        end
    end
    local childrenOk, children = pcall(function() return { frame:GetChildren() } end)
    if childrenOk then
        for _, child in ipairs(children) do
            NameStrings(child, lines, depth + 1)
        end
    end
end

function S:Dump()
    local debug = {
        time = date("%Y-%m-%d %H:%M:%S"),
        -- Plain UnitName("player") only ever returns this client's "first name" - matching
        -- Chat.lua's own CharacterKey() (GetUnitName(player, true)) instead, since this value is
        -- used below to look up this same character's entry in S.db.chatReceived, which is keyed
        -- by CharacterKey(). The mismatch silently broke that lookup for any two-part name.
        character = ((GetUnitName and GetUnitName("player", true)) or UnitName("player") or "?") ..
            "-" .. (GetRealmName() or "?"),
        build = table.concat({ GetBuildInfo() }, " "),
    }

    -- Class color mode: the raw settings plus what the color math actually computes right now, to
    -- tell a settings-not-applying bug apart from a math bug.
    debug.appearance = {}
    do
        local a = S.db and S.db.appearance
        table.insert(debug.appearance, "colorMode=" .. tostring(a and a.colorMode))
        table.insert(debug.appearance, "darkness=" .. tostring(a and a.darkness))
        table.insert(debug.appearance, "classColorIntensity=" .. tostring(a and a.classColorIntensity))
        table.insert(debug.appearance, "DarkModeActive=" .. tostring(S:DarkModeActive()))
        table.insert(debug.appearance, "ClassColorModeActive=" .. tostring(S:ClassColorModeActive()))
        local _, class = UnitClass("player")
        table.insert(debug.appearance, "UnitClass(player)=" .. tostring(class))
        local c = S:GetClassColor()
        table.insert(debug.appearance, string.format("GetClassColor=%.3f,%.3f,%.3f", c.r, c.g, c.b))
        table.insert(debug.appearance, string.format("Shade(0)=%.3f", S:Shade(0)))
        local r, g, b = S:ClassTint(0)
        table.insert(debug.appearance, string.format("ClassTint(0)=%.3f,%.3f,%.3f", r, g, b))
    end

    debug.staticPopups = {}
    for _, line in ipairs(recentPopups) do
        table.insert(debug.staticPopups, line)
    end
    if #debug.staticPopups == 0 then
        table.insert(debug.staticPopups, "none shown yet this session")
    end

    -- Whether Build() itself errors right now for either unit - SafeBuild only ever reports its
    -- FIRST error for the whole session, so a later real error could be going completely silent.
    -- Calls the real Build() fresh, bypassing that suppression.
    debug.bigDebuffsBuild = {}
    if S.modules.BigDebuffs and S.modules.BigDebuffs.DebugBuild then
        for _, unit in ipairs({ "player", "target" }) do
            local ok, err = S.modules.BigDebuffs.DebugBuild(unit)
            table.insert(debug.bigDebuffsBuild, unit .. ": " .. (ok and "ok" or ("ERROR: " .. tostring(err))))
        end
    else
        table.insert(debug.bigDebuffsBuild, "BigDebuffs.DebugBuild not available")
    end

    -- XP bar structure.
    debug.xpBar = {}
    Walk(StatusTrackingBarManager, 0, 6, debug.xpBar)

    -- Unit frame names.
    debug.names = {
        "target: " .. tostring(Safe(GetUnitName("target", true))),
        "player: " .. tostring(Safe(GetUnitName("player", true))),
        "target is player: " .. tostring(Safe(UnitIsUnit("target", "player"))),
    }
    for _, frameName in ipairs({ "PlayerFrame", "TargetFrame", "FocusFrame" }) do
        table.insert(debug.names, "== " .. frameName)
        NameStrings(_G[frameName], debug.names, 0)
    end

    -- Full player and target frames (name bar, name text and everything around them).
    debug.playerFrame = {}
    Walk(PlayerFrame, 0, 6, debug.playerFrame)
    debug.targetFrame = {}
    Walk(TargetFrame, 0, 6, debug.targetFrame)
    debug.focusFrame = {}
    Walk(FocusFrame, 0, 6, debug.focusFrame)
    -- Scrolling combat text over the pet portrait (reported off-center) - deal or take damage as
    -- the pet right before dumping, so its combat feedback text region is actually populated.
    debug.petFrame = {}
    Walk(PetFrame, 0, 6, debug.petFrame)

    -- Target/focus cast bar repositioning (cast a spell with buffs/debuffs showing first, on
    -- both the target and yourself if possible, to tell the two frames' behavior apart).
    debug.spellBar = {}
    local unitAuras = S.modules.UnitAuras
    for _, info in ipairs({ { unit = "target", bar = "TargetFrameSpellBar" }, { unit = "focus", bar = "FocusFrameSpellBar" } }) do
        local bar = _G[info.bar]
        table.insert(debug.spellBar, "== " .. info.bar)
        if bar then
            local ok, line = pcall(Describe, bar, 0)
            table.insert(debug.spellBar, ok and line or ("error: " .. tostring(line)))
            local count = bar:GetNumPoints()
            if S.IsSecret(count) then
                table.insert(debug.spellBar, "  points: <secret point count>")
            else
                for i = 1, count do
                    local point, relativeTo, relativePoint, x, y = bar:GetPoint(i)
                    table.insert(debug.spellBar, string.format("  point %d: %s > %s:%s (%s, %s)", i,
                        tostring(Safe(point)), NameOf(relativeTo), tostring(Safe(relativePoint)),
                        tostring(Safe(x)), tostring(Safe(y))))
                end
            end
        else
            table.insert(debug.spellBar, "no such frame")
        end
        if unitAuras and unitAuras.spellBarDebug then
            local d = unitAuras.spellBarDebug[info.unit]
            if d then
                table.insert(debug.spellBar, string.format(
                    "  smuve: watchdogHits=%s applies=%s last=%s error=%s",
                    tostring(d.watchdogHits), tostring(d.applies), tostring(d.last), tostring(d.error)))
            else
                table.insert(debug.spellBar, "  smuve: no debug entry for this unit (CaptureSpellBarOriginal never ran)")
            end
        end
    end

    -- Character window border, to check its dark tint.
    -- Character window: the whole frame, to find what draws the band under the title.
    debug.characterFrame = {}
    if CharacterFrame then
        Walk(CharacterFrame, 0, 3, debug.characterFrame)
    end

    -- The target's nameplate (target an enemy before dumping), and what the client offers for
    -- nameplates and aura containers.
    debug.nameplate = {}
    local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit("target")
    if plate then
        Walk(plate, 0, 7, debug.nameplate)
    else
        table.insert(debug.nameplate, "no nameplate for the target")
    end
    -- The target's actual state and its health bar's live rendered color - Describe() above has
    -- no branch for a StatusBar's own GetStatusBarColor, so the Walk dump never shows it.
    debug.nameplateUnit = {}
    if UnitExists("target") then
        local t = "target"
        table.insert(debug.nameplateUnit, "classification=" .. tostring(Safe(UnitClassification(t))))
        table.insert(debug.nameplateUnit, "isDead=" .. tostring(Safe(UnitIsDead(t))) ..
            " isGhost=" .. tostring(Safe(UnitIsGhost(t))) ..
            " isConnected=" .. tostring(Safe(UnitIsConnected(t))))
        table.insert(debug.nameplateUnit, "health=" .. tostring(Safe(UnitHealth(t))) ..
            "/" .. tostring(Safe(UnitHealthMax(t))))
        table.insert(debug.nameplateUnit, "reaction=" .. tostring(Safe(UnitReaction(t, "player"))) ..
            " canAttack=" .. tostring(Safe(UnitCanAttack("player", t))))
        if UnitIsTapDenied then
            table.insert(debug.nameplateUnit, "isTapDenied=" .. tostring(Safe(UnitIsTapDenied(t))))
        end
        local healthBar = plate and plate.UnitFrame and plate.UnitFrame.HealthBarsContainer and
            plate.UnitFrame.HealthBarsContainer.healthBar
        if healthBar then
            local ok, r, g, b = pcall(healthBar.GetStatusBarColor, healthBar)
            if ok then
                table.insert(debug.nameplateUnit, "healthBar color=" .. tostring(Safe(r)) .. "," ..
                    tostring(Safe(g)) .. "," .. tostring(Safe(b)))
            else
                table.insert(debug.nameplateUnit, "healthBar color: error " .. tostring(r))
            end
        else
            table.insert(debug.nameplateUnit, "no healthBar found")
        end
        -- The level-difficulty badge next to the health bar (PlayerLevelDiffFrame) - whether our
        -- own darkening ever actually reaches its ring icon, and what color it's showing live.
        local level = plate and plate.UnitFrame and plate.UnitFrame.PlayerLevelDiffFrame
        if level then
            local okAcc, accessible = pcall(function()
                return (not level.IsForbidden or not level:IsForbidden())
                    and (not level.CanBeAccessedInContext or level:CanBeAccessedInContext())
            end)
            table.insert(debug.nameplateUnit, "PlayerLevelDiffFrame accessible=" ..
                tostring(okAcc and accessible) .. " shown=" .. tostring(Safe(level:IsShown())) ..
                " tracked=" .. tostring(S.DarkModeDebugIsTracked and S.DarkModeDebugIsTracked(level.playerLevelDiffIcon)))
            local icon = level.playerLevelDiffIcon
            if icon then
                local okColor, r, g, b = pcall(icon.GetVertexColor, icon)
                if okColor then
                    table.insert(debug.nameplateUnit, "playerLevelDiffIcon color=" .. tostring(Safe(r)) .. "," ..
                        tostring(Safe(g)) .. "," .. tostring(Safe(b)) ..
                        " desaturated=" .. tostring(icon.IsDesaturated and Safe(icon:IsDesaturated())))
                else
                    table.insert(debug.nameplateUnit, "playerLevelDiffIcon color: error " .. tostring(r))
                end
            else
                table.insert(debug.nameplateUnit, "no playerLevelDiffIcon")
            end
        else
            table.insert(debug.nameplateUnit, "no PlayerLevelDiffFrame")
        end
    else
        table.insert(debug.nameplateUnit, "no target")
    end

    -- Aggro tint diagnostics (target the hostile mob in question before dumping) - the raw inputs
    -- AggroTintColor() in Modules\Nameplates.lua computes from, so a "should be blue but isn't"
    -- report can be checked against the actual values instead of guessing which branch is wrong.
    debug.aggroTint = {}
    if UnitExists("target") then
        local t = "target"
        table.insert(debug.aggroTint, "aggroTint setting=" .. tostring(S.db.nameplates.aggroTint))
        table.insert(debug.aggroTint, "role=" .. tostring(Safe(UnitGroupRolesAssigned("player"))))
        table.insert(debug.aggroTint, "reaction=" .. tostring(Safe(UnitReaction(t, "player"))) ..
            " isPlayer=" .. tostring(Safe(UnitIsPlayer(t))))
        table.insert(debug.aggroTint, "inCombat(target)=" .. tostring(Safe(UnitAffectingCombat(t))))
        table.insert(debug.aggroTint, "inGroup=" .. tostring(Safe(IsInGroup())) ..
            " pet exists=" .. tostring(Safe(UnitExists("pet"))))
        -- Both APIs logged side by side - AggroTintColor() only reads the plain one now (see
        -- Modules\Nameplates.lua), but the Detailed one stays here too so a dump can confirm
        -- whether the two actually differ in secrecy, as research.md Addendum 9 assumes.
        local status = UnitThreatSituation("player", t)
        table.insert(debug.aggroTint, "plain status=" .. tostring(Safe(status)))
        local isTanking, dStatus, scaledPercent, rawPercent, threatValue = UnitDetailedThreatSituation("player", t)
        table.insert(debug.aggroTint, "detailed isTanking=" .. tostring(Safe(isTanking)) ..
            " status=" .. tostring(Safe(dStatus)) ..
            " scaledPercent=" .. tostring(Safe(scaledPercent)) ..
            " rawPercent=" .. tostring(Safe(rawPercent)) ..
            " threatValue=" .. tostring(Safe(threatValue)))
    else
        table.insert(debug.aggroTint, "no target")
    end

    -- Every distinct aggro-tint decision per nameplate (Modules\Nameplates.lua's S.aggroTintLog),
    -- with how long each one held - unlike debug.aggroTint above (a snapshot of only whatever's
    -- targeted right now), this is a history, so a "it was wrong a moment ago" report can be read
    -- back after the fact instead of needing to be caught live, and "last - first" shows whether a
    -- state (e.g. secret threat values) was momentary or persisted for the rest of the fight.
    debug.aggroTintLog = {}
    if S.aggroTintLog then
        for _, entry in ipairs(S.aggroTintLog) do
            table.insert(debug.aggroTintLog, string.format(
                "first=%.2f last=%.2f (held %.2fs) unit=%s name=%s decision=%s role=%s | status=%s shared=%s",
                entry.first, entry.last, entry.last - entry.first, entry.unit, entry.name, entry.decision,
                entry.role, entry.status, entry.shared))
        end
    end

    -- Full region/child walk of the level badge and classification icon specifically - to find
    -- whatever draws the bright yellow "this is your target" border around the level badge, which
    -- isn't playerLevelDiffIcon itself (confirmed live that one's already darkened correctly).
    debug.nameplateLevelBadge = {}
    if plate and plate.UnitFrame then
        local level = plate.UnitFrame.PlayerLevelDiffFrame
        if level then
            table.insert(debug.nameplateLevelBadge, "== PlayerLevelDiffFrame")
            Walk(level, 0, 4, debug.nameplateLevelBadge)
        end
        local classification = plate.UnitFrame.ClassificationFrame
        if classification then
            table.insert(debug.nameplateLevelBadge, "== ClassificationFrame")
            Walk(classification, 0, 4, debug.nameplateLevelBadge)
        end
    end
    debug.api = {}
    local function Keys(label, source)
        local keys = {}
        for key, value in pairs(source or {}) do
            if type(key) == "string" then
                table.insert(keys, key .. (type(value) == "function" and "()" or ""))
            end
        end
        table.sort(keys)
        debug.api[label] = table.concat(keys, " ")
    end
    Keys("C_NamePlate", C_NamePlate)
    Keys("C_UnitAuras", C_UnitAuras)
    Keys("AuraUtil", AuraUtil)
    Keys("AuraUtil.AuraFilters", AuraUtil and AuraUtil.AuraFilters)
    debug.api["C_CurveUtil"] = tostring(type(_G.C_CurveUtil)) .. " CreateColorCurve=" ..
        tostring(type(_G.C_CurveUtil and _G.C_CurveUtil.CreateColorCurve))
    debug.api["Enum.LuaCurveType"] = tostring(type(_G.Enum and _G.Enum.LuaCurveType))
    debug.api["Enum.CustomAuraButtonDispelTypeTextureStyle"] = tostring(type(_G.Enum and _G.Enum.CustomAuraButtonDispelTypeTextureStyle))
    debug.api["DEBUFF_TYPE_NONE_COLOR"] = tostring(_G.DEBUFF_TYPE_NONE_COLOR and
        (Safe(_G.DEBUFF_TYPE_NONE_COLOR.r) .. "," .. Safe(_G.DEBUFF_TYPE_NONE_COLOR.g) .. "," .. Safe(_G.DEBUFF_TYPE_NONE_COLOR.b)))
    Keys("CustomAuraContainerAuraProcessingPolicy", CustomAuraContainerAuraProcessingPolicy)
    Keys("Enum.UnitAuraSoundTrigger", Enum and Enum.UnitAuraSoundTrigger)
    Keys("NamePlateDriverFrame", NamePlateDriverFrame)
    local ok, container = pcall(CreateFrame, "AuraContainer", nil, nil, "CustomAuraContainerTemplate")
    if ok and container then
        container:Hide()
        local meta = getmetatable(container)
        Keys("AuraContainer methods", meta and meta.__index)
    end
    -- Nameplate settings (CVars) and their values. C_Console.GetAllCommands() (tried below first)
    -- lists console commands, not CVars, so it never actually turned up anything "nameplate" -
    -- confirmed live, always came back empty. Probes an explicit candidate list by name instead,
    -- to settle which of two conflicting naming schemes found for friendly pet/totem/guardian
    -- visibility (the plain nameplateShowFriendlyPets/Totems/Guardians/Minions vs. the
    -- "Player"-infixed nameplateShowFriendlyPlayerPets/Totems/Guardians/Minions some addons use)
    -- actually exists on this client - GetCVar returns nil for a name the client doesn't know.
    debug.nameplateCVars = {}
    if C_Console and C_Console.GetAllCommands then
        for _, command in ipairs(C_Console.GetAllCommands()) do
            local name = command.command
            if type(name) == "string" and name:lower():find("nameplate") then
                table.insert(debug.nameplateCVars, name .. " = " .. tostring(GetCVar(name)))
            end
        end
    end
    local CVAR_PROBE = {
        "nameplateShowFriendlyPets", "nameplateShowFriendlyTotems", "nameplateShowFriendlyGuardians",
        "nameplateShowFriendlyMinions", "nameplateShowFriendlyPlayerPets", "nameplateShowFriendlyPlayerTotems",
        "nameplateShowFriendlyPlayerGuardians", "nameplateShowFriendlyPlayerMinions",
        "nameplateShowFriendlyPlayers", "nameplateShowFriendlyNPCs", "nameplateShowFriendlyNpcs",
        "nameplateShowOnlyNameForFriendlyPlayerUnits", "nameplateUseClassColorForFriendlyPlayerUnitNames",
    }
    for _, name in ipairs(CVAR_PROBE) do
        local ok, value = pcall(GetCVar, name)
        table.insert(debug.nameplateCVars, name .. " = " .. (ok and tostring(value) or ("ERROR: " .. tostring(value))))
    end
    table.sort(debug.nameplateCVars)

    -- The game menu (Esc) and its buttons (open it once before dumping). Depth bumped from 3 to 6:
    -- the main menu option buttons (Continue/Options/Logout/...) turned out to be nested deeper than
    -- 3 levels - a depth-3 dump only ever reached the corner close (X) button, not any of them.
    debug.gameMenu = {}
    if GameMenuFrame then
        Walk(GameMenuFrame, 0, 6, debug.gameMenu)
    end

    -- The calendar (open it once before dumping).
    debug.calendar = {}
    if CalendarFrame then
        Walk(CalendarFrame, 0, 2, debug.calendar)
    end

    -- Chat windows as the client stores them, and the shared layout's state. The module's own
    -- started/ready/baseline fields (set by M:Init's PLAYER_ENTERING_WORLD handler) tell a sync
    -- that never ran yet (ready=false - still inside the 3s delay, or never fired at all) apart
    -- from one that ran but found nothing to apply (ready=true, received already == shared stamp)
    -- - added to chase a bug where login leaves a character on the wrong settings but an immediate
    -- /reload right after fixes it, which needs to know whether the sync block ran at all at login.
    local chatModule = S.modules and S.modules.Chat
    debug.chat = {
        "shared stamp: " .. tostring(S.db.chatLayout and S.db.chatLayout.stamp),
        "received here: " .. tostring(S.db.chatReceived and S.db.chatReceived[debug.character]),
        "qol.chatSync: " .. tostring(S.db.qol and S.db.qol.chatSync),
        "module: started=" .. tostring(chatModule and chatModule.started) ..
            " ready=" .. tostring(chatModule and chatModule.ready) ..
            " hasBaseline=" .. tostring(chatModule and chatModule.baseline ~= nil),
        "layout.version=" .. tostring(S.db.chatLayout and S.db.chatLayout.version) ..
            " #windows=" .. tostring(S.db.chatLayout and S.db.chatLayout.windows and
                (function() local n = 0 for _ in pairs(S.db.chatLayout.windows) do n = n + 1 end return n end)()),
    }
    for id = 1, 10 do
        local name, fontSize, _, _, _, alpha, shown, locked, docked = GetChatWindowInfo(id)
        if name then
            table.insert(debug.chat, string.format("%d %q size=%s alpha=%.2f shown=%s locked=%s docked=%s msgs=%d",
                id, name, tostring(fontSize), alpha or 0, tostring(shown), tostring(locked), tostring(docked),
                select("#", GetChatWindowMessages(id))))
        end
    end

    -- World map (open it on a quest-tracked zone first) and the gossip window (talk to an NPC
    -- with quests first), to find the actual name of their embedded quest/dialogue panes.
    debug.questPanels = {}
    if WorldMapFrame and WorldMapFrame:IsShown() then
        Walk(WorldMapFrame, 0, 6, debug.questPanels)
    end
    if GossipFrame and GossipFrame:IsShown() then
        table.insert(debug.questPanels, "== GossipFrame")
        Walk(GossipFrame, 0, 5, debug.questPanels)
    end

    -- Damage meter windows (open a second one before dumping, if you can find how to). Depth 7:
    -- the per-player rows other than LocalPlayerEntry are nested inside MinimizeContainer ->
    -- ScrollBox -> (scroll target) -> row -> StatusBar -> its textures, deeper than the 3 used
    -- here before, which cut off before reaching any of their detail.
    debug.damageMeter = {}
    for i = 1, 3 do
        local window = _G["DamageMeterSessionWindow" .. i]
        if window then
            table.insert(debug.damageMeter, "== DamageMeterSessionWindow" .. i ..
                " shown=" .. tostring(Safe(window:IsShown())))
            Walk(window, 0, 7, debug.damageMeter)
        end
    end
    -- Whatever holds/creates the windows, if it's discoverable by a guessed name.
    for _, name in ipairs({ "DamageMeterFrame", "DamageMeterWindowManager", "DamageMeter", "DamageMeterSessionWindowManager" }) do
        local frame = _G[name]
        if frame then
            table.insert(debug.damageMeter, "== " .. name .. " (exists, type=" .. tostring(type(frame)) .. ")")
            if frame.GetObjectType then
                Walk(frame, 0, 3, debug.damageMeter)
            end
        end
    end
    if C_DamageMeter then
        Keys("C_DamageMeter", C_DamageMeter)
    end

    -- Swing timer bars: search UIParent's own children for any name containing "swing" (not
    -- deeply nested, going by how DamageMeter and the XP bar are both direct UIParent children
    -- too), since the exact frame name isn't known yet.
    debug.swingTimer = {}
    for _, child in ipairs({ UIParent:GetChildren() }) do
        local ok, name = pcall(function() return child.GetName and child:GetName() end)
        if ok and type(name) == "string" and name:lower():find("swing") then
            table.insert(debug.swingTimer, "== " .. name)
            Walk(child, 0, 4, debug.swingTimer)
        end
    end
    if #debug.swingTimer == 0 then
        table.insert(debug.swingTimer, "no UIParent child with \"swing\" in its name")
    end

    -- Loot roll frames (start a group loot roll before dumping, and keep it open).
    local lootModule = S.modules.LootRoll
    debug.lootRoll = {
        "BetterGroupLoot loaded = " ..
            tostring(C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("BetterGroupLoot")),
        "active rolls = " .. tostring(GetActiveLootRollIDs and table.concat(GetActiveLootRollIDs() or {}, ",")),
        -- Module-side state: whether Init() actually set up each frame (SetupFrame used to be
        -- able to silently take the whole module down if one frame's setup threw, with nothing
        -- catching it short of S.SafeCall at the very top of Init - this says directly whether
        -- that happened, instead of inferring it from counter fontstrings missing in the walk
        -- below.
        "LootRoll module initialized=" .. tostring(lootModule and lootModule.initialized) ..
            " frames tracked=" .. tostring(lootModule and lootModule.frames and #lootModule.frames),
    }
    if lootModule and lootModule.frames then
        for _, frame in ipairs(lootModule.frames) do
            table.insert(debug.lootRoll, "tracked: " .. NameOf(frame))
            -- The counter fontstring by its known field (button.smuveCount), directly - no
            -- "smuveCount" entry turned up anywhere in the walk below despite the module tracking
            -- this frame successfully, so this checks whether GetCounter ever actually ran for it.
            for _, key in ipairs({ "NeedButton", "RollButton", "GreedButton", "PassButton" }) do
                local button = frame[key]
                if button then
                    local counter = button.smuveCount
                    if counter then
                        local ok, text = pcall(counter.GetText, counter)
                        table.insert(debug.lootRoll, "  " .. key .. ".smuveCount text=" ..
                            tostring(ok and Safe(text)))
                    else
                        table.insert(debug.lootRoll, "  " .. key .. ".smuveCount = nil")
                    end
                end
            end
        end
    end
    for i = 1, NUM_GROUP_LOOT_FRAMES or 4 do
        local frame = _G["GroupLootFrame" .. i]
        if frame then
            table.insert(debug.lootRoll, "== GroupLootFrame" .. i .. " rollID=" .. tostring(frame.rollID))
            Walk(frame, 0, 4, debug.lootRoll)
        end
    end

    -- Target aura test mode's preview holder (our own frame, safe to walk deeply - unlike
    -- TargetFrame's real Blizzard content, which isn't: see the Walk() comment above).
    debug.unitAuras = {}
    local module = S.modules.UnitAuras
    local testMode = S.db.unitAuras.target and S.db.unitAuras.target.testMode
    table.insert(debug.unitAuras, "Target testMode=" .. tostring(testMode))
    local holder = module and module.previews and module.previews.target
    if holder then
        table.insert(debug.unitAuras, "preview holder shown=" .. tostring(Safe(holder:IsShown())))
        Walk(holder, 0, 4, debug.unitAuras)
    else
        table.insert(debug.unitAuras, "no preview holder")
    end

    -- BigDebuffs: strata and level (now that Describe() reports those) for the portrait, the
    -- frame's own border/glow textures, and our own icon containers - to see exactly what's
    -- rendering above/below our icon and why. Named fields only, no GetRegions()/GetChildren()
    -- recursion: that's what crashed the dump twice now walking into unrelated native aura
    -- buttons that happen to share the same ancestor, even with both calls pcall-wrapped.
    debug.bigDebuffs = {}
    local function DescribeNamed(label, region)
        if not region then
            table.insert(debug.bigDebuffs, label .. " = nil")
            return
        end
        local ok, line = pcall(Describe, region, 0)
        table.insert(debug.bigDebuffs, label .. ": " .. (ok and line or ("error: " .. tostring(line))))
    end
    local BIGDEBUFFS_UNITS = {
        player = { frame = "PlayerFrame", container = "PlayerFrameContainer", portrait = "PlayerPortrait" },
        target = { frame = "TargetFrame", container = "TargetFrameContainer", portrait = "Portrait" },
    }
    for unit, info in pairs(BIGDEBUFFS_UNITS) do
        local frame = _G[info.frame]
        local container = frame and frame[info.container]
        table.insert(debug.bigDebuffs, "== " .. info.frame)
        if frame then
            DescribeNamed("frame", frame)
        end
        if container then
            DescribeNamed("container", container)
            DescribeNamed("portrait", container[info.portrait])
            DescribeNamed("FrameTexture", container.FrameTexture)
            DescribeNamed("Flash", container.Flash or container.FrameFlash)
            DescribeNamed("StatusTexture", frame and frame.PlayerFrameContent and
                frame.PlayerFrameContent.PlayerFrameContentMain and frame.PlayerFrameContent.PlayerFrameContentMain.StatusTexture)
        else
            table.insert(debug.bigDebuffs, "no " .. info.container)
        end
        local host = S.modules.BigDebuffs and S.modules.BigDebuffs.hosts and S.modules.BigDebuffs.hosts[unit]
        if host then
            for _, key in ipairs({ "cc", "importantDebuff", "bigDefensive", "externalDefensive", "important" }) do
                DescribeNamed("BigDebuffs." .. key, host[key])
                if key == "importantDebuff" and host[key] then
                    local icon = host[key]
                    local w, h = icon:GetWidth(), icon:GetHeight()
                    table.insert(debug.bigDebuffs, "  importantDebuff icon size=" .. tostring(Safe(w)) .. "x" .. tostring(Safe(h)) ..
                        " shown=" .. tostring(Safe(icon:IsShown())) .. " flatten=" .. tostring(icon.GetFlattensRenderLayers and Safe(icon:GetFlattensRenderLayers())))
                    if icon.art then
                        local okMaskCount, maskCount = pcall(icon.art.GetNumMaskTextures, icon.art)
                        table.insert(debug.bigDebuffs, "  importantDebuff art texture=" .. tostring(Safe(icon.art:GetTexture())) ..
                            " maskCount=" .. tostring(okMaskCount and Safe(maskCount) or ("error:" .. tostring(maskCount))) ..
                            " size=" .. tostring(Safe(icon.art:GetWidth())) .. "x" .. tostring(Safe(icon.art:GetHeight())) ..
                            " layer=" .. tostring(select(1, icon.art:GetDrawLayer())))
                        if okMaskCount and maskCount and maskCount > 0 then
                            local okMask, maskTex = pcall(icon.art.GetMaskTexture, icon.art, 1)
                            if okMask and maskTex then
                                table.insert(debug.bigDebuffs, "  importantDebuff mask atlas=" .. tostring(maskTex.GetAtlas and maskTex:GetAtlas()) ..
                                    " shown=" .. tostring(Safe(maskTex:IsShown())) .. " size=" .. tostring(Safe(maskTex:GetWidth())) .. "x" .. tostring(Safe(maskTex:GetHeight())))
                            end
                        end
                    end
                end
                -- Which aura (if any) actually matched into this specific priority tier - to see
                -- where an aura that isn't showing really lands, instead of guessing at Blizzard's
                -- own (otherwise unreadable) category assignment for it. IsShown() on these
                -- buttons is itself a secret boolean here (confirmed live, crashed the dump
                -- uncaught testing it directly), so instead of filtering on that, every pooled
                -- button is checked and only the ones that resolve to a real aura are reported -
                -- an inactive/empty one naturally has no instance ID to resolve.
                local okChildren, children = pcall(function() return { host[key]:GetChildren() } end)
                if okChildren then
                    local nilId, secretId, resolved = 0, 0, 0
                    for _, button in ipairs(children) do
                        local instanceId = button.auraInstanceID
                        if instanceId == nil and button.GetAuraInstanceID then
                            local okId, id = pcall(button.GetAuraInstanceID, button)
                            if okId then
                                instanceId = id
                            end
                        end
                        if instanceId == nil then
                            nilId = nilId + 1
                        elseif S.IsSecret(instanceId) then
                            secretId = secretId + 1
                        else
                            resolved = resolved + 1
                            local okData, auraData = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID, unit, instanceId)
                            local name = (okData and auraData and tostring(Safe(auraData.name))) or "no aura data"
                            table.insert(debug.bigDebuffs, "  -- " .. key .. " button instanceId=" ..
                                tostring(Safe(instanceId)) .. ": " .. name)
                        end
                    end
                    table.insert(debug.bigDebuffs, "  " .. key .. " children=" .. #children ..
                        " nilId=" .. nilId .. " secretId=" .. secretId .. " resolved=" .. resolved)
                else
                    table.insert(debug.bigDebuffs, "  " .. key .. " GetChildren error: " .. tostring(children))
                end
            end
        else
            table.insert(debug.bigDebuffs, "no BigDebuffs host for " .. unit)
        end
        -- Every current buff on the unit (plain aura data, not secret - confirmed elsewhere in
        -- this addon), to cross-check against which priority tier (if any) picked each one up.
        for _, kind in ipairs({ "HELPFUL", "HARMFUL" }) do
            local index = 1
            while true do
                local ok, auraData = pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, kind)
                if not ok or not auraData then
                    break
                end
                table.insert(debug.bigDebuffs, "  " .. kind .. "[" .. index .. "] " .. tostring(Safe(auraData.name)) ..
                    " spellId=" .. tostring(Safe(auraData.spellId)))
                index = index + 1
            end
        end
    end

    -- This character's saved Edit Mode layout, every system and setting - to compare two
    -- characters' actual saved settings (e.g. text/font scale) side by side instead of guessing
    -- which Edit Mode control is responsible for a visual difference between them. Dumps
    -- everything rather than filtering to a "party" system up front, since this client's exact
    -- Enum names/values for that aren't confirmed - the raw numbers plus the name map below are
    -- enough to identify it by comparing the two characters' dumps against each other.
    debug.editModeLayout = {}
    local okLayouts, layoutInfo = pcall(function() return C_EditMode and C_EditMode.GetLayouts and C_EditMode.GetLayouts() end)
    if okLayouts and layoutInfo then
        table.insert(debug.editModeLayout, "activeLayout=" .. tostring(layoutInfo.activeLayout))
        local layouts = layoutInfo.layouts or {}
        table.insert(debug.editModeLayout, "#layouts=" .. tostring(#layouts))
        -- activeLayout isn't a plain index into layouts (confirmed live: activeLayout=4 with
        -- only 1 entry in layouts) - just dumps every layout's systems instead of trying to
        -- single out "the active one".
        for layoutIndex, layout in ipairs(layouts) do
            table.insert(debug.editModeLayout, "== layouts[" .. layoutIndex .. "] layoutName=" ..
                tostring(layout.layoutName) .. " layoutType=" .. tostring(layout.layoutType) ..
                " interfaceStyle=" .. tostring(layout.interfaceStyle))
            for _, system in ipairs(layout.systems or {}) do
                table.insert(debug.editModeLayout, "  system=" .. tostring(system.system) ..
                    " systemIndex=" .. tostring(system.systemIndex) .. " enabled=" .. tostring(Safe(system.enabled)))
                for _, setting in ipairs(system.settings or {}) do
                    table.insert(debug.editModeLayout, "    setting=" .. tostring(setting.setting) ..
                        " value=" .. tostring(setting.value))
                end
            end
        end
    else
        table.insert(debug.editModeLayout, "no C_EditMode.GetLayouts: " .. tostring(layoutInfo))
    end
    -- Every Enum.EditMode*Setting/*System table's name->number map, to translate the raw numbers
    -- above into what they actually mean.
    debug.editModeEnums = {}
    if Enum then
        for enumName, enumTable in pairs(Enum) do
            if type(enumName) == "string" and enumName:find("^EditMode") and type(enumTable) == "table" then
                local parts = {}
                for name, value in pairs(enumTable) do
                    if type(value) == "number" then
                        table.insert(parts, tostring(value) .. "=" .. tostring(name))
                    end
                end
                table.sort(parts)
                debug.editModeEnums[enumName] = table.concat(parts, " ")
            end
        end
    end

    -- Compact party frame (join/form a party, or enable the Edit Mode preview, before dumping) -
    -- first look at this part of the UI, so the structure is read rather than guessed.
    debug.partyFrame = {}
    if CompactPartyFrame then
        table.insert(debug.partyFrame, "CompactPartyFrame shown=" .. tostring(Safe(CompactPartyFrame:IsShown())))
        Walk(CompactPartyFrame, 0, 5, debug.partyFrame)
    else
        table.insert(debug.partyFrame, "no CompactPartyFrame global")
    end

    -- The cast bar field directly, by its known name (castBar) rather than a text search - if its
    -- own frame NAME is secret (like several other things on this client), it shows as <secret>
    -- in the walk above and a name-based search would never find it. Cast something as a party
    -- member before dumping so it actually exists to look at.
    for i = 1, 5 do
        local member = _G["CompactPartyFrameMember" .. i]
        local castBar = member and member.castBar
        if castBar then
            table.insert(debug.partyFrame, "== CompactPartyFrameMember" .. i .. ".castBar")
            Walk(castBar, 0, 3, debug.partyFrame)
        elseif member then
            table.insert(debug.partyFrame, "CompactPartyFrameMember" .. i .. ".castBar = nil")
        end
    end

    -- Player's own buff/debuff border colors (apply a debuff to yourself first, e.g. a poison or
    -- curse, to see its DebuffBorder/smuveBorder color here). Covers both our own container
    -- (Modules\Auras.lua, the one actually meant to be showing) and whatever's left of the
    -- client's native one (meant to be fully disabled - if it's still reporting real, visible
    -- children here, it isn't).
    debug.playerAuras = {}
    local auras = S.modules.Auras
    table.insert(debug.playerAuras, "mode active=" .. tostring(auras and auras.GetActiveMode and auras:GetActiveMode()) ..
        " saved=" .. tostring(S.db.appearance.auraMode) ..
        " decorated=" .. tostring(auras and auras.CountDecorated and auras:CountDecorated()) ..
        " gradient=" .. tostring(auras and auras.GradientWorks and auras:GradientWorks()))
    local function DumpFrameGeometry(label, frame)
        if not frame then
            return
        end
        local okPos, point, relTo, relPoint, x, y = pcall(frame.GetPoint, frame, 1)
        local okSize, w, h = pcall(frame.GetSize, frame)
        table.insert(debug.playerAuras, string.format(
            "%s shown=%s visible=%s scale=%s point=%s pos=%s,%s size=%s",
            label, tostring(Safe(frame.IsShown and frame:IsShown())),
            tostring(Safe(frame.IsVisible and frame:IsVisible())),
            tostring(Safe(frame.GetScale and frame:GetScale())),
            okPos and tostring(Safe(point)) .. ">" .. NameOf(relTo) or "error",
            okPos and tostring(Safe(x)) or "?", okPos and tostring(Safe(y)) or "?",
            okSize and (tostring(Safe(w)) .. "x" .. tostring(Safe(h))) or "error"))
    end
    for key, frameName in pairs({ buffs = "BuffFrame", debuffs = "DebuffFrame" }) do
        local hostFrame = _G[frameName]
        if hostFrame then
            table.insert(debug.playerAuras, "== " .. frameName)
            DumpFrameGeometry("  hostFrame", hostFrame)
            local native = hostFrame.AuraContainer
            if native then
                DumpFrameGeometry("  native AuraContainer", native)
                table.insert(debug.playerAuras, "  native fields: iconScale=" .. tostring(native.iconScale) ..
                    " iconStride=" .. tostring(native.iconStride) ..
                    " addIconsToRight=" .. tostring(native.addIconsToRight) ..
                    " addIconsToTop=" .. tostring(native.addIconsToTop) ..
                    " isHorizontal=" .. tostring(native.isHorizontal))
                local okChildren, children = pcall(function() return { native:GetChildren() } end)
                local shownCount = 0
                if okChildren then
                    for _, child in ipairs(children) do
                        local ok, shown = pcall(child.IsShown, child)
                        if ok and shown then
                            shownCount = shownCount + 1
                        end
                    end
                    table.insert(debug.playerAuras, "  native children=" .. #children .. " shown=" .. shownCount)
                end
                table.insert(debug.playerAuras, "  auraFrames=" ..
                    (type(hostFrame.auraFrames) == "table" and tostring(#hostFrame.auraFrames) or "nil"))
                -- Each shown native button's own named regions (which border it carries, and
                -- whether that's showing), for telling a weapon enchant apart from a plain buff.
                for index, button in ipairs(type(hostFrame.auraFrames) == "table" and hostFrame.auraFrames or {}) do
                    local okShown, shown = pcall(button.IsShown, button)
                    if okShown and Safe(shown) == true then
                        local parts = {}
                        for key, value in pairs(button) do
                            if type(key) == "string" and type(value) == "table" and value.GetObjectType then
                                local okRegion, regionShown = pcall(value.IsShown, value)
                                table.insert(parts, key .. ":" .. tostring(Safe(value:GetObjectType())) ..
                                    "=" .. (okRegion and tostring(Safe(regionShown)) or "?"))
                            end
                        end
                        table.sort(parts)
                        local info = button.buttonInfo
                        table.insert(debug.playerAuras, "  native #" .. index ..
                            " auraType=" .. tostring(Safe(button.auraType or (type(info) == "table" and info.auraType))) ..
                            " " .. table.concat(parts, " "))
                    end
                end
            end
            for _, widgetName in ipairs({ "ConsolidatedBuffs", "CollapseAndExpandButton" }) do
                local widget = hostFrame[widgetName]
                if widget then
                    DumpFrameGeometry("  " .. widgetName, widget)
                end
            end
            local ours = S.modules.Auras and S.modules.Auras.containers and S.modules.Auras.containers[key]
            if ours then
                DumpFrameGeometry("  ours", ours)
            else
                table.insert(debug.playerAuras, "  ours: none")
            end
            local buttons = {}
            if ours then
                local ok, children = pcall(function() return { ours:GetChildren() } end)
                buttons = ok and children or {}
            end
            for _, button in ipairs(buttons) do
                local okRect, left, right, top, bottom = pcall(function()
                    return button:GetLeft(), button:GetRight(), button:GetTop(), button:GetBottom()
                end)
                table.insert(debug.playerAuras, "-- " .. NameOf(button) ..
                    " rect=" .. (okRect and
                        (tostring(Safe(left)) .. "," .. tostring(Safe(right)) .. "," ..
                         tostring(Safe(top)) .. "," .. tostring(Safe(bottom))) or "error") ..
                    " AddDispelTypeTexture=" .. type(button.AddDispelTypeTexture) ..
                    " SetDurationText=" .. type(button.SetDurationText) ..
                    " smuveDurationFormatter=" .. tostring(button.smuveDurationFormatter) ..
                    " debuffType=" .. tostring(Safe(button.debuffType)))
                local instanceId = button.auraInstanceID
                if instanceId == nil and button.GetAuraInstanceID then
                    local okId, id = pcall(button.GetAuraInstanceID, button)
                    if okId then
                        instanceId = id
                    end
                end
                if instanceId ~= nil and not S.IsSecret(instanceId) then
                    local okData, auraData = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID, "player", instanceId)
                    table.insert(debug.playerAuras, "   aura=" .. ((okData and auraData and tostring(Safe(auraData.name))) or "no aura data") ..
                        " dispelName=" .. tostring(okData and auraData and Safe(auraData.dispelName)))
                end
                local debuffBorder = button.DebuffBorder
                if debuffBorder then
                    local r, g, b, a = debuffBorder:GetVertexColor()
                    local layer, sublevel = debuffBorder:GetDrawLayer()
                    table.insert(debug.playerAuras, string.format(
                        "DebuffBorder shown=%s alpha=%s layer=%s/%s atlas=%s color=%s,%s,%s,%s",
                        tostring(Safe(debuffBorder:IsShown())), tostring(Safe(debuffBorder:GetAlpha())),
                        tostring(layer), tostring(Safe(sublevel)),
                        tostring(debuffBorder.GetAtlas and debuffBorder:GetAtlas()),
                        tostring(Safe(r)), tostring(Safe(g)), tostring(Safe(b)), tostring(Safe(a))))
                end
                if button.smuveBorder then
                    local r, g, b, a = button.smuveBorder:GetVertexColor()
                    local layer, sublevel = button.smuveBorder:GetDrawLayer()
                    table.insert(debug.playerAuras, string.format("smuveBorder shown=%s alpha=%s layer=%s/%s color=%s,%s,%s,%s",
                        tostring(Safe(button.smuveBorder:IsShown())), tostring(Safe(button.smuveBorder:GetAlpha())),
                        tostring(layer), tostring(Safe(sublevel)),
                        tostring(Safe(r)), tostring(Safe(g)), tostring(Safe(b)), tostring(Safe(a))))
                end
                -- Not every child here is a real aura button - private aura anchor placeholders
                -- end up in the same list and have their own ".Duration", but it's a plain Frame
                -- (no GetText/GetFont), which is what crashed this uncaught before.
                local duration = button.Duration or button.duration
                if duration and duration.GetText and duration.GetFont then
                    local text = duration:GetText()
                    local font, size = duration:GetFont()
                    table.insert(debug.playerAuras, string.format(
                        "Duration text=%q font=%s@%s alpha=%s shown=%s hooked=%s",
                        tostring(Safe(text)), tostring(font), tostring(Safe(size)),
                        tostring(Safe(duration:GetAlpha())), tostring(Safe(duration:IsShown())),
                        tostring(duration.smuveHooked)))
                end
                local timer = button.smuveDurationTimer
                if timer then
                    local text = timer:GetText()
                    local font, size = timer:GetFont()
                    table.insert(debug.playerAuras, string.format(
                        "smuveDurationTimer text=%q font=%s@%s alpha=%s shown=%s",
                        tostring(Safe(text)), tostring(font), tostring(Safe(size)),
                        tostring(Safe(timer:GetAlpha())), tostring(Safe(timer:IsShown()))))
                end
            end
        end
    end

    -- Bag item buttons (item level feature in Character.lua).
    debug.bags = {
        "ContainerFrameItemButton_Update global=" .. type(_G.ContainerFrameItemButton_Update),
        "C_Container=" .. type(_G.C_Container) ..
            " GetContainerItemInfo=" .. type(_G.C_Container and _G.C_Container.GetContainerItemInfo) ..
            " legacy GetContainerItemInfo=" .. type(_G.GetContainerItemInfo),
        "ContainerFrameCombinedBags=" .. type(_G.ContainerFrameCombinedBags),
    }
    local function DescribeBagButton(button)
        if not button then
            return
        end
        local ok, line = pcall(function()
            local bagID = button.GetBagID and button:GetBagID()
            local slotID = button.GetID and button:GetID()
            local parent = button:GetParent()
            local parentID = parent and parent.GetID and parent:GetID()
            local info
            if _G.C_Container and _G.C_Container.GetContainerItemInfo and bagID and slotID then
                info = _G.C_Container.GetContainerItemInfo(bagID, slotID)
            end
            local legacyLink
            if _G.GetContainerItemInfo and bagID and slotID then
                local _, _, _, _, _, _, link = _G.GetContainerItemInfo(bagID, slotID)
                legacyLink = link
            end
            local link = info and info.hyperlink
            local equipLoc, level
            if link then
                if _G.C_Item and _G.C_Item.GetItemInfoInstant then
                    local _, _, _, loc = _G.C_Item.GetItemInfoInstant(link)
                    equipLoc = loc
                elseif _G.GetItemInfoInstant then
                    local _, _, _, loc = _G.GetItemInfoInstant(link)
                    equipLoc = loc
                end
                if _G.C_Item and _G.C_Item.GetDetailedItemLevelInfo then
                    level = _G.C_Item.GetDetailedItemLevelInfo(link)
                elseif _G.GetDetailedItemLevelInfo then
                    level = _G.GetDetailedItemLevelInfo(link)
                end
                local baseLevel
                if _G.GetItemInfo then
                    local _, _, _, bl = _G.GetItemInfo(link)
                    baseLevel = bl
                end
                return string.format(
                    "%s bagID=%s slotID=%s equipLoc=%q detailedLevel=%s baseLevel=%s smuveItemLevel.text=%s",
                    NameOf(button), tostring(Safe(bagID)), tostring(Safe(slotID)), tostring(Safe(equipLoc)),
                    tostring(Safe(level)), tostring(Safe(baseLevel)),
                    tostring(button.smuveItemLevel and Safe(button.smuveItemLevel:GetText())))
            end
            return string.format(
                "%s bagID=%s slotID=%s parent=%s parentID=%s newInfo.hyperlink=%s newInfo.quality=%s legacyLink=%s smuveItemLevel.text=%s",
                NameOf(button), tostring(Safe(bagID)), tostring(Safe(slotID)), NameOf(parent), tostring(Safe(parentID)),
                tostring(Safe(info and info.hyperlink)), tostring(Safe(info and info.quality)), tostring(Safe(legacyLink)),
                tostring(button.smuveItemLevel and Safe(button.smuveItemLevel:GetText())))
        end)
        table.insert(debug.bags, ok and line or ("error: " .. tostring(line)))
    end
    for i = 1, 13 do
        local frame = _G["ContainerFrame" .. i]
        if frame then
            local shownOk, shown = pcall(frame.IsShown, frame)
            table.insert(debug.bags, "== ContainerFrame" .. i .. " shown=" .. tostring(shownOk and Safe(shown)) ..
                " id=" .. tostring(Safe(frame:GetID())) .. " Items=" .. type(frame.Items))
            if frame.Items then
                for _, button in pairs(frame.Items) do
                    DescribeBagButton(button)
                end
            end
            for j = 1, 36 do
                local button = frame["Item" .. j]
                if button then
                    DescribeBagButton(button)
                end
            end
        end
    end
    if ContainerFrameCombinedBags then
        table.insert(debug.bags, "== ContainerFrameCombinedBags Items=" .. type(ContainerFrameCombinedBags.Items))
        if ContainerFrameCombinedBags.Items then
            for _, button in pairs(ContainerFrameCombinedBags.Items) do
                DescribeBagButton(button)
            end
        end
    end

    -- Raid/party frame auras: tracked member frames, their bound unit, and the live size of the
    -- raid-buff visibility exclude list (see Modules\RaidFrames.lua).
    debug.raidFrames = {}
    local raidFrames = S.modules.RaidFrames
    if raidFrames then
        raidFrames:RefreshDebugState()
        table.insert(debug.raidFrames, "trackedCount=" .. tostring(raidFrames.debugState.trackedCount))
        table.insert(debug.raidFrames, "raidBuffExcludeCount=" .. tostring(raidFrames.debugState.raidBuffExcludeCount))
        for _, line in ipairs(raidFrames.debugState.frames or {}) do
            table.insert(debug.raidFrames, line)
        end
    else
        table.insert(debug.raidFrames, "module not loaded")
    end

    -- Objective tracker zone grouping: whether the LayoutContents override installed, and the
    -- last layout pass's outcome (see Modules\ObjectiveTrackerZones.lua).
    debug.objectiveTrackerZones = {}
    local otz = S.modules.ObjectiveTrackerZones
    if otz then
        local state = otz.debugState or {}
        table.insert(debug.objectiveTrackerZones, "supported=" .. tostring(otz:IsSupported()))
        table.insert(debug.objectiveTrackerZones, "patched=" .. tostring(state.patched))
        table.insert(debug.objectiveTrackerZones, "groupQuestsByZone=" .. tostring(S.db.qol.groupQuestsByZone))
        table.insert(debug.objectiveTrackerZones, "lastRun=" .. tostring(state.lastRun))
        table.insert(debug.objectiveTrackerZones, "lastError=" .. tostring(state.lastError))
        table.insert(debug.objectiveTrackerZones, "lastGroupCount=" .. tostring(state.lastGroupCount))
        table.insert(debug.objectiveTrackerZones, "lastZones=" .. tostring(state.lastZones))
    else
        table.insert(debug.objectiveTrackerZones, "module not loaded")
    end

    -- Easy fishing: cast/reel key state and the held-CVar session (see Modules\EasyFishing.lua).
    debug.easyFishing = {}
    local easyFishing = S.modules.EasyFishing
    if easyFishing then
        for key, value in pairs(easyFishing.debugState) do
            table.insert(debug.easyFishing, tostring(key) .. "=" .. tostring(value))
        end
    else
        table.insert(debug.easyFishing, "module not loaded")
    end

    -- Bar Texture picker: current setting, what it resolves to, and each tracked bar's live
    -- texture (atlas/file/fileID) vs. what this module captured as its "original" - to tell apart
    -- a resolve-logic bug from a capture-logic bug when a bar renders wrong (see Modules\BarTextures.lua).
    debug.barTextures = {}
    local barTextures = S.modules.BarTextures
    if barTextures and barTextures.DebugLines then
        for _, line in ipairs(barTextures:DebugLines()) do
            table.insert(debug.barTextures, line)
        end
    else
        table.insert(debug.barTextures, "module not loaded")
    end

    -- Friends list: what the client reports about each online Battle.net friend's game mode
    -- (Normal/PvP/Roleplay), for an indicator in the list (see Modules\FriendsList.lua's
    -- DebugLines). The data part needs no window open; the row layout below does - open the
    -- friends list before dumping. Note the row walk records the text shown on up to two rows
    -- (friend names as displayed), unlike the data part, which leaves names and BattleTags out.
    debug.friendsList = {}
    local friendsList = S.modules.FriendsList
    if friendsList and friendsList.DebugLines then
        local ok, result = pcall(friendsList.DebugLines, friendsList)
        if ok then
            for _, line in ipairs(result) do
                table.insert(debug.friendsList, line)
            end
        else
            table.insert(debug.friendsList, "error: " .. tostring(result))
        end
        local rows, seen = friendsList:DebugVisibleRows(2)
        table.insert(debug.friendsList, string.format(
            "== rows: %s | walking %d visible (open the friends list before dumping)", tostring(seen), #rows))
        for index, row in ipairs(rows) do
            table.insert(debug.friendsList, string.format("== visible row %d: buttonType=%s id=%s elementData=%s",
                index, tostring(row.buttonType), tostring(row.id), type(row.elementData)))
            Walk(row, 0, 3, debug.friendsList)
        end
    else
        table.insert(debug.friendsList, "module not loaded")
    end

    -- UnitFrames' own class/reaction-color tracking per bar - whether it's touching a bar that
    -- shouldn't be colored (e.g. a resource bar), and what it remembers as "the client's own
    -- color" for each one it does track (see Modules\UnitFrames.lua).
    debug.unitFramesColor = {}
    local unitFrames = S.modules.UnitFrames
    if unitFrames and unitFrames.DebugLines then
        for _, line in ipairs(unitFrames:DebugLines()) do
            table.insert(debug.unitFramesColor, line)
        end
    else
        table.insert(debug.unitFramesColor, "module not loaded")
    end

    -- Minimap button box (see Modules\Minimap.lua): chasing a report of some icons showing
    -- doubled - real LibDBIcon/minimap buttons vs. synthesized addon-compartment buttons, and
    -- whether the two line up for every addon or not.
    debug.minimapButtons = {}
    local minimapModule = S.modules.Minimap
    if minimapModule and minimapModule.DebugLines then
        for _, line in ipairs(minimapModule:DebugLines()) do
            table.insert(debug.minimapButtons, line)
        end
    else
        table.insert(debug.minimapButtons, "module not loaded")
    end

    -- Enemy nameplate cast bar height-grow feature (see Modules\Nameplates.lua): whether the
    -- client's own anchor-update function was found and hooked, and the target's cast
    -- bar/container live vs. cached native heights - to tell "never hooked" apart from "hooked
    -- but reverted" when the grown height doesn't stick.
    debug.castBarHeight = {}
    local nameplates = S.modules.Nameplates
    if nameplates and nameplates.DebugLines then
        for _, line in ipairs(nameplates:DebugLines()) do
            table.insert(debug.castBarHeight, line)
        end
    else
        table.insert(debug.castBarHeight, "module not loaded")
    end

    -- Friendly NPC name-only mode (see Modules\Nameplates.lua): a friendly NPC's name sits way
    -- off-center while its description stays put - target the NPC before dumping. Unlike an
    -- enemy plate, this frame is never written to by this addon's own cast bar code, so its
    -- GetPoint/GetTop/GetBottom reads should still be live and untainted.
    debug.npcNameOnly = {}
    if nameplates and nameplates.DebugNameOnlyLines then
        for _, line in ipairs(nameplates:DebugNameOnlyLines()) do
            table.insert(debug.npcNameOnly, line)
        end
    else
        table.insert(debug.npcNameOnly, "module not loaded")
    end

    -- Edit Mode's "Buffs on Top" (Modules\UnitAuras.lua): whether GetSettingValueBool exists and
    -- what it returns live, to tell "read the wrong value" apart from "read it right but the
    -- anchor swap didn't apply" when toggling it in Edit Mode has no visible effect.
    debug.buffsOnTop = {}
    local unitAuras = S.modules.UnitAuras
    if unitAuras and unitAuras.DebugLines then
        for _, line in ipairs(unitAuras:DebugLines()) do
            table.insert(debug.buffsOnTop, line)
        end
    else
        table.insert(debug.buffsOnTop, "module not loaded")
    end

    -- Dark mode panel coverage: whether a handful of reported-as-unskinned panels exist yet, were
    -- ever walked by SkinFrame, and what pieces its texture-key/NineSlice checks found on them.
    debug.darkModePanels = {}
    local darkMode = S.modules.DarkMode
    if darkMode and darkMode.DebugLines then
        for _, line in ipairs(darkMode:DebugLines()) do
            table.insert(debug.darkModePanels, line)
        end
    else
        table.insert(debug.darkModePanels, "module not loaded")
    end

    -- Auto-Open Clams (specs\011-auto-open-clams): candidate items for the still-unverified clam
    -- allowlist in Modules\AutoOpenClams.lua. A loose "name contains clam" substring match - only
    -- ever used here, for one-time manual discovery, never by the feature itself (see that
    -- module's own comment on why a substring match isn't safe to actually act on).
    debug.bagClamCandidates = {}
    for bagID = 0, NUM_BAG_SLOTS do
        local slots = C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bagID)
            or (GetContainerNumSlots and GetContainerNumSlots(bagID)) or 0
        for slotID = 1, slots do
            local link, itemID
            if C_Container and C_Container.GetContainerItemInfo then
                local info = C_Container.GetContainerItemInfo(bagID, slotID)
                link, itemID = info and info.hyperlink, info and info.itemID
            elseif GetContainerItemInfo then
                local _, _, _, _, _, _, containerLink, _, _, containerItemID = GetContainerItemInfo(bagID, slotID)
                link, itemID = containerLink, containerItemID
            end
            local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
            local name = link and getItemInfo and getItemInfo(link)
            if type(name) == "string" and name:lower():find("clam") then
                table.insert(debug.bagClamCandidates, string.format("bag=%d slot=%d name=%s itemID=%s",
                    bagID, slotID, name, tostring(itemID)))
            end
        end
    end

    -- What a unit's tooltip actually contains, line by line - researched for a "QoL -> Tooltip"
    -- option category letting each piece of info be turned off individually. GameTooltip:SetUnit
    -- is called directly here rather than relying on the player actually hovering something when
    -- they run the dump: hovering requires the mouse to stay put, but running a slash command
    -- needs it to move to the chat box first, which would hide the tooltip before this ever ran.
    debug.tooltip = {}
    local lineTypeNames = {}
    if Enum and Enum.TooltipDataLineType then
        for key, value in pairs(Enum.TooltipDataLineType) do
            if type(value) == "number" then
                lineTypeNames[value] = key
            end
        end
    end
    local function DumpTooltipFor(unit)
        if not UnitExists(unit) then
            return
        end
        local lines = {}
        GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
        GameTooltip:SetUnit(unit)
        for i = 1, GameTooltip:NumLines() do
            local left = _G["GameTooltipTextLeft" .. i]
            local right = _G["GameTooltipTextRight" .. i]
            table.insert(lines, string.format("line %d: left=%s right=%s", i,
                tostring(left and Safe(left:GetText())), tostring(right and Safe(right:GetText()))))
        end
        if C_TooltipInfo and C_TooltipInfo.GetUnit then
            local ok, info = pcall(C_TooltipInfo.GetUnit, unit)
            if ok and info and info.lines then
                for i, line in ipairs(info.lines) do
                    table.insert(lines, string.format("data %d: type=%s left=%s right=%s", i,
                        tostring(lineTypeNames[line.type] or line.type),
                        tostring(Safe(line.leftText)), tostring(Safe(line.rightText))))
                end
            end
        end
        GameTooltip:Hide()
        debug.tooltip[unit] = lines
    end
    DumpTooltipFor("target")
    DumpTooltipFor("focus")
    DumpTooltipFor("mouseover")
    DumpTooltipFor("player")
    debug.tooltipLineTypes = {}
    if Enum and Enum.TooltipDataLineType then
        for key in pairs(Enum.TooltipDataLineType) do
            table.insert(debug.tooltipLineTypes, key)
        end
        table.sort(debug.tooltipLineTypes)
    end

    -- Modules that are switched off.
    -- The minimap's own frame tree - researched for removing the circular border art and adding a
    -- plain black one affected by dark mode instead. Depth 6 kept re-triggering "script ran too
    -- long" live - confirmed twice now from two unrelated causes (edit-mode selection nine-slices,
    -- then separately Questie's quest-pin icons), even after the item budget above was tightened
    -- both times. The border art this was actually researching lives within the first couple of
    -- levels (MinimapCluster's own direct children); anything deeper is exactly the kind of
    -- unbounded third-party clutter that kept blowing the budget, so depth is cut to 2 rather than
    -- tuning the budget a third time.
    debug.minimap = {}
    Walk(MinimapCluster or Minimap, 0, 2, debug.minimap)

    -- Registered NineSlice border layout names - researched to borrow a stock ornate border for
    -- the square minimap (NineSliceUtil.ApplyLayoutByName can apply one to any plain frame, not
    -- just a frame built from a bordered template).
    debug.nineSliceLayouts = {}
    if NineSliceLayouts then
        for name in pairs(NineSliceLayouts) do
            table.insert(debug.nineSliceLayouts, tostring(name))
        end
        table.sort(debug.nineSliceLayouts)
    end

    -- Actual live font values for the square minimap's own text (coordinates, zone, clock) -
    -- researched because they look inconsistently sized despite the code assuming they all share
    -- one base size plus one shared increase.
    debug.minimapText = {}
    local function DumpTextFont(label, fontString)
        if not fontString then
            debug.minimapText[label] = "nil"
            return
        end
        local file, size, flags = fontString:GetFont()
        debug.minimapText[label] = string.format("file=%s size=%s flags=%s height=%s stringHeight=%s scale=%s",
            tostring(file), tostring(size), tostring(flags), tostring(fontString:GetHeight()),
            tostring(fontString:GetStringHeight()), tostring(fontString:GetEffectiveScale()))
    end
    local coords = MinimapCluster and MinimapCluster.MinimapContainer and MinimapCluster.MinimapContainer.PlayerCoords
    DumpTextFont("coords", coords and coords.CoordText)
    DumpTextFont("zone", MinimapZoneText)
    DumpTextFont("clock", TimeManagerClockTicker)

    debug.disabledModules = S.db.disabledModules

    SmuveUIDebugDB = debug
    S.Print("Diagnostics saved. Type /rl so they are written to disk.")
end
