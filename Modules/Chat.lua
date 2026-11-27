local addonName, S = ...
local M = S:NewModule("Chat")

-- 1. Chat windows (tabs, names, channels, message types, colors, docking, position, font size) are
--    stored account-wide in SmuveUIDB.chatLayout when you log out, and given to whichever character
--    logs in next. The last character you changed the chat on wins.
-- 2. URLs in chat become links; clicking one opens a box to copy it from.
-- Both are skipped while Chattynator is loaded, since it replaces the chat frames and already does both.
--
-- Most of a window's settings (name, color, size, channels, position, docked/shown) are written
-- through the client's stored chat window settings (SetChatWindow*), confirmed via muleyoUI's
-- source (Modules\Forever\Chat\Profile.lua, same client) that these take effect live - no reload
-- needed, despite this addon assuming one was required for a long time (and nagging for it every
-- login, see git log). Message groups are the one exception: AddChatWindowMessages/
-- RemoveChatWindowMessages only ever persist the setting, they don't make the live frame start or
-- stop actually receiving those messages this session (see ApplyWindowSettings below for the
-- confirmed reason) - mUI goes through the chat frame's own AddMessageGroup/RemoveMessageGroup for
-- that, matched here the same way. Creating or closing a window itself has no stored-settings
-- equivalent either, so that part also goes through frame functions (FCF_OpenNewWindow, FCF_Close,
-- FCF_DockUpdate, ...) - confirmed safe this way via the same mUI source.

local function MaxWindows()
    return (Constants and Constants.ChatFrameConstants and Constants.ChatFrameConstants.MaxChatWindows)
        or NUM_CHAT_WINDOWS or 10
end

local function ChattynatorActive()
    return S.IsAddOnLoaded("Chattynator")
end

local COMBAT_LOG_WINDOW = 2

local function DifferentNumber(a, b)
    return math.abs((tonumber(a) or 0) - (tonumber(b) or 0)) > 0.01
end

local function ToSet(list)
    local set = {}
    for _, value in ipairs(list or {}) do
        set[value] = true
    end
    return set
end

-- Every other value of GetChatWindowChannels is a channel name.
local function GetChannels(id)
    local channels, raw = {}, { GetChatWindowChannels(id) }
    for c = 1, #raw, 2 do
        table.insert(channels, raw[c])
    end
    return channels
end

-- Layout capture ----------------------------------------------------------------------------------

-- GetChatWindowInfo(id) returns a name for every one of the 10 window slots, active or not - they
-- all have a persistent name/config from account creation, only some are ever actually opened as a
-- visible tab. FCF_IsChatWindowIndexActive(id) is the client's own check for that (used the same
-- way by mUI's Capture(), Modules/Forever/Chat/Profile.lua, same client). Using GetChatWindowInfo's
-- name as the existence check here - and in CloseExtraWindows/CreateMissingWindows below - meant
-- every slot beyond General/Combat Log looked "already there" even when it had never been opened:
-- confirmed live as the reason a brand new character, or any character receiving a window it never
-- had, stayed stuck on 2 tabs no matter the delay before this ran.
local function CaptureLayout()
    local layout = { version = 2, windows = {}, colors = {} }

    for id = 1, MaxWindows() do
        local name, fontSize, r, g, b, alpha, shown, locked, docked, uninteractable = GetChatWindowInfo(id)
        if name and (not FCF_IsChatWindowIndexActive or FCF_IsChatWindowIndexActive(id)) then
            local window = {
                name = name,
                fontSize = fontSize,
                r = r, g = g, b = b, alpha = alpha,
                shown = shown and true or false,
                locked = locked and true or false,
                docked = tonumber(docked) or false,
                uninteractable = uninteractable and true or false,
                messages = { GetChatWindowMessages(id) },
                channels = GetChannels(id),
            }
            if GetChatWindowSavedPosition then
                local point, x, y = GetChatWindowSavedPosition(id)
                if point then
                    window.position = { point = point, x = x, y = y }
                end
            end
            if GetChatWindowSavedDimensions then
                window.width, window.height = GetChatWindowSavedDimensions(id)
            end
            layout.windows[id] = window
        end
    end

    for chatType, info in pairs(ChatTypeInfo or {}) do
        if type(info) == "table" and info.r then
            layout.colors[chatType] = { info.r, info.g, info.b, info.colorNameByClass and true or false }
        end
    end

    return layout
end

-- Layout apply ------------------------------------------------------------------------------------

-- Closes every window beyond General (id 1) and the Combat Log (id 2), so CreateMissingWindows
-- below can rebuild the optional ones fresh from the shared layout. A surgical version - close only
-- the ones missing from the layout, leave the rest open - was tried first and broke both directions
-- (confirmed live: after it shipped, neither sharing a new window nor closing one reached other
-- characters anymore). The cause: closing a window makes WoW renumber every window above it down by
-- one to fill the gap, so a loop that closes by id while later iterations still read higher ids is
-- working from numbers that shifted out from under it mid-loop. Closing unconditionally from the
-- highest id down avoids that - nothing above an already-closed window is left to shift - and
-- matches mUI's own structure (Modules/Forever/Chat/Profile.lua, same client): "Windows of this
-- character that are not part of the setup" closes all of them first, then ApplyUserWindow recreates
-- every one of the setup's windows fresh. FCF_Close is a frame function, but so is
-- FCF_OpenNewWindow just below, already confirmed safe to call this way.
-- Returns true if it closed at least one window (the confirmation message below needs to know).
local function CloseExtraWindows()
    if not (FCF_Close and FCF_GetChatFrameByID) then
        return false
    end
    local closedAny = false
    for id = MaxWindows(), 3, -1 do
        if FCF_IsChatWindowIndexActive and FCF_IsChatWindowIndexActive(id) then
            local frame = FCF_GetChatFrameByID(id)
            if frame then
                FCF_Close(frame)
                closedAny = true
            end
        end
    end
    return closedAny
end

-- Writes one window's settings into this character's chat settings, at `id`. Returns true when
-- anything changed. Pulled out of ApplyLayout below so CreateMissingWindows can call it too, with
-- the window's REAL id - see that function's own comment for why that id can differ from the one
-- the layout files this window's data under.
local function ApplyWindowSettings(id, window)
    local changed = false
    local function Call(functionName, ...)
        local fn = _G[functionName]
        if fn then
            fn(...)
            changed = true
        end
    end

    local name, fontSize, r, g, b, alpha, shown, locked, docked, uninteractable = GetChatWindowInfo(id)
    if not (window and name) then
        return false
    end
    if window.name and window.name ~= name then
        Call("SetChatWindowName", id, window.name)
    end
    if window.fontSize and window.fontSize > 0 and window.fontSize ~= fontSize then
        Call("SetChatWindowSize", id, window.fontSize)
    end
    if window.r and (DifferentNumber(window.r, r) or DifferentNumber(window.g, g) or DifferentNumber(window.b, b)) then
        Call("SetChatWindowColor", id, window.r, window.g, window.b)
    end
    if window.alpha and DifferentNumber(window.alpha, alpha) then
        Call("SetChatWindowAlpha", id, window.alpha)
    end
    if id ~= 1 and window.shown ~= (shown and true or false) then
        Call("SetChatWindowShown", id, window.shown)
    end
    if window.locked ~= (locked and true or false) then
        Call("SetChatWindowLocked", id, window.locked)
    end
    if window.uninteractable ~= (uninteractable and true or false) then
        Call("SetChatWindowUninteractable", id, window.uninteractable)
    end
    local wantDocked = window.docked or nil
    if id ~= 1 and wantDocked ~= (tonumber(docked) or nil) then
        Call("SetChatWindowDocked", id, wantDocked)
    end
    if window.position and window.position.point and GetChatWindowSavedPosition then
        local point, x, y = GetChatWindowSavedPosition(id)
        if point ~= window.position.point or DifferentNumber(x, window.position.x) or DifferentNumber(y, window.position.y) then
            Call("SetChatWindowSavedPosition", id, window.position.point, window.position.x, window.position.y)
        end
    end
    if window.width and window.height and GetChatWindowSavedDimensions then
        local width, height = GetChatWindowSavedDimensions(id)
        if DifferentNumber(width, window.width) or DifferentNumber(height, window.height) then
            Call("SetChatWindowSavedDimensions", id, window.width, window.height)
        end
    end

    if id ~= COMBAT_LOG_WINDOW then
        -- AddChatWindowMessages/RemoveChatWindowMessages only ever persisted the account-wide
        -- "remembered" setting for this window id - confirmed via Blizzard's own source
        -- (Blizzard_ChatFrameBase/Shared/ChatFrame.lua, ChatFrameMixin:AddMessageGroup): it calls
        -- AddChatWindowMessages itself purely to persist, but the part that actually makes the
        -- live frame receive those messages this session is the self:RegisterEvent() call right
        -- before it, for every chat event in that group (RemoveMessageGroup/RemoveAllMessageGroups
        -- mirror this with self:UnregisterEvent()). Calling the global functions directly, as this
        -- used to, skipped that step entirely - a window only ever looked correctly configured
        -- after the next /reload rebuilt every chat frame from the persisted settings, which is
        -- exactly why a shared tab kept coming back with no messages showing even after the
        -- real-id fix above. mUI's own ApplyWindow (Modules/Forever/Chat/Profile.lua, same client)
        -- goes through the frame's own AddMessageGroup/RemoveMessageGroup for this same reason -
        -- matched here instead of the raw globals. Channels are unaffected: Blizzard's own
        -- ChatFrameMixin:AddChannel does the live join entirely through AddChatWindowChannel
        -- itself, with no equivalent RegisterEvent step to miss.
        local frame = FCF_GetChatFrameByID and FCF_GetChatFrameByID(id)
        local wanted, current = ToSet(window.messages), ToSet({ GetChatWindowMessages(id) })
        if frame then
            for group in pairs(current) do
                if not wanted[group] and frame.RemoveMessageGroup then
                    frame:RemoveMessageGroup(group)
                    changed = true
                end
            end
            for group in pairs(wanted) do
                if not current[group] and frame.AddMessageGroup then
                    frame:AddMessageGroup(group)
                    changed = true
                end
            end
        end

        local wantedChannels, currentChannels = ToSet(window.channels), ToSet(GetChannels(id))
        for channel in pairs(currentChannels) do
            if not wantedChannels[channel] then
                Call("RemoveChatWindowChannel", id, channel)
            end
        end
        for channel in pairs(wantedChannels) do
            if not currentChannels[channel] then
                Call("AddChatWindowChannel", id, channel)
            end
        end
    end

    return changed
end

-- Creates every window the shared layout has beyond the ones this character already has, after
-- CloseExtraWindows above has cleared the optional ones out. FCF_OpenNewWindow is the client's own
-- window-creation function (used by its own chat menu's "New Window"). Confirmed via mUI's source
-- (same file as above) that calling it repeatedly in a plain, synchronous loop works.
--
-- FCF_OpenNewWindow doesn't let you ask for a specific id - it hands back whichever id is
-- currently free, lowest first. That id does NOT have to match the one this window's settings are
-- filed under in the layout: confirmed live as the actual cause of a shared tab coming back
-- completely blank (no message types checked at all) on a random character, at random - the
-- sharing character had a gap in their own open windows (e.g. 1, 2, 4, 5 with 3 closed), so the
-- loop below only had window data to create starting at id 4; the real window that created, FCF
-- actually handed back id 3, since that was the lowest free slot. ApplyLayout's old by-id-only pass
-- then looked for settings filed under id 3 - found nothing, since that data was filed under id 4 -
-- and left the freshly created window completely unconfigured. Fixed by configuring each window
-- right here, by its real id (frame:GetID()), instead of leaving it to a later pass that assumes
-- the loop's id and the real id are the same thing.
-- Returns whether it created at least one window, and the set of real ids it already configured
-- (so the ApplyLayout call afterward knows to leave those alone).
local function CreateMissingWindows(layout)
    if not FCF_OpenNewWindow then
        return false
    end
    local createdAny, handledIds = false, nil
    for id = 1, MaxWindows() do
        local window = layout.windows and layout.windows[id]
        local alreadyActive = FCF_IsChatWindowIndexActive and FCF_IsChatWindowIndexActive(id)
        if window and window.name and window.name ~= "" and not alreadyActive then
            local frame = FCF_OpenNewWindow(window.name, true)
            createdAny = true
            local realId = frame and frame.GetID and frame:GetID()
            if realId then
                ApplyWindowSettings(realId, window)
                handledIds = handledIds or {}
                handledIds[realId] = true
            end
        end
    end
    return createdAny, handledIds
end

-- Writes the stored layout into this character's chat settings, skipping any id CreateMissingWindows
-- already configured directly above. Returns true when anything changed.
local function ApplyLayout(layout, skipIds)
    local changed = false
    for id = 1, MaxWindows() do
        if not (skipIds and skipIds[id]) then
            local window = layout.windows and layout.windows[id]
            if ApplyWindowSettings(id, window) then
                changed = true
            end
        end
    end

    -- Message colors update live (the client handles UPDATE_CHAT_COLOR itself).
    for chatType, color in pairs(layout.colors or {}) do
        local info = ChatTypeInfo and ChatTypeInfo[chatType]
        if info then
            if ChangeChatColor and (DifferentNumber(info.r, color[1]) or DifferentNumber(info.g, color[2]) or DifferentNumber(info.b, color[3])) then
                ChangeChatColor(chatType, color[1], color[2], color[3])
            end
            if SetChatColorNameByClass and (info.colorNameByClass and true or false) ~= color[4] then
                SetChatColorNameByClass(chatType, color[4])
            end
        end
    end

    return changed
end

-- Version tracking -------------------------------------------------------------------------------
-- A layout only becomes the new shared one when its content really changed, and every character
-- remembers which version it already received, so a layout is applied once per character and
-- version.

-- Stable text form of a layout: sorted keys, rounded numbers.
local function Serialize(value)
    if type(value) == "table" then
        local keys = {}
        for key in pairs(value) do
            table.insert(keys, key)
        end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        local parts = {}
        for _, key in ipairs(keys) do
            if key ~= "stamp" then
                table.insert(parts, tostring(key) .. "=" .. Serialize(value[key]))
            end
        end
        return "{" .. table.concat(parts, ",") .. "}"
    elseif type(value) == "number" then
        return string.format("%.2f", value)
    end
    return tostring(value)
end

-- Plain UnitName("player") only ever returns this client's "first name" - confirmed live via
-- /smuve dump's own debug.names section (which already called GetUnitName("player", true) for
-- an unrelated reason): on a character actually named "Smuve Ul", UnitName("player") silently
-- dropped the "Ul", returning just "Smuve". Two differently-named characters sharing that same
-- first name ("Smuve Operator" and "Smuve Ul") then collided on the exact same chatReceived key,
-- each one's login/share silently clobbering the other's "received" tracking - which is why
-- sharing from one looked like it had already been received by the other that had never actually
-- gotten anything. GetUnitName(unit, true) is what returns the full two-part name on this client.
local function CharacterKey()
    local name = (GetUnitName and GetUnitName("player", true)) or UnitName("player") or "?"
    return name .. "-" .. (GetRealmName() or "?")
end

local function MarkReceived(stamp)
    S.db.chatReceived = S.db.chatReceived or {}
    S.db.chatReceived[CharacterKey()] = stamp
end

-- Stores a layout as the shared one when it differs from what is stored. `force` skips that
-- content check - confirmed live: pressing the options panel's Share button while the sharing
-- character's own chat hadn't drifted since their last share did nothing at all (no new stamp),
-- which silently stops every other character from ever retrying, even one that only partially
-- received it. An explicit press should always re-push, regardless of whether anything changed;
-- the check stays for the automatic logout capture, so an untouched session doesn't spam a new
-- stamp (and therefore a pointless re-apply) on every character purely from logging in and back out.
local function Store(layout, force)
    local current = S.db.chatLayout
    if not force and current and current.version == layout.version and Serialize(current) == Serialize(layout) then
        return
    end
    layout.stamp = time() .. "-" .. math.random(1000000)
    S.db.chatLayout = layout
    MarkReceived(layout.stamp)
end

-- URLs --------------------------------------------------------------------------------------------

local URL_PATTERNS = {
    "%f[%S](%a[%w+.-]+://%S+)",           -- scheme://anything
    "%f[%S](www%.[-%w_%%]+%.%a%a+/%S+)",  -- www.domain.tld/path
    "%f[%S](www%.[-%w_%%]+%.%a%a+)",      -- www.domain.tld
}
local LINK_PREFIX = "addon:" .. addonName .. "url:"
local URL_LINK = "|cff4fb8ff|H" .. LINK_PREFIX .. "%1|h[%1]|h|r"

local URL_EVENTS = {
    "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_EMOTE", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER",
    "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING", "CHAT_MSG_INSTANCE_CHAT",
    "CHAT_MSG_INSTANCE_CHAT_LEADER", "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_WHISPER",
    "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_BN_WHISPER", "CHAT_MSG_BN_WHISPER_INFORM", "CHAT_MSG_CHANNEL",
    "CHAT_MSG_SYSTEM", "CHAT_MSG_AFK", "CHAT_MSG_DND", "CHAT_MSG_COMMUNITIES_CHANNEL",
    "CHAT_MSG_BN_INLINE_TOAST_ALERT",
}

local function LinkURLs(message)
    if type(message) ~= "string" or S.IsSecret(message) then
        return nil
    end
    if not (message:find("://", 1, true) or message:find("www.", 1, true)) or message:find(LINK_PREFIX, 1, true) then
        return nil
    end
    -- Leave existing hyperlinks (items, players, ...) alone: only the plain text between them changes.
    local pieces, position, changed = {}, 1, false
    while position <= #message do
        local linkStart, linkEnd = message:find("|H.-|h.-|h", position)
        local plain = message:sub(position, (linkStart or 0) - 1)
        for _, pattern in ipairs(URL_PATTERNS) do
            local replaced, count = plain:gsub(pattern, URL_LINK)
            if count > 0 then
                plain = replaced
                changed = true
                break
            end
        end
        table.insert(pieces, plain)
        if not linkStart then
            break
        end
        table.insert(pieces, message:sub(linkStart, linkEnd))
        position = linkEnd + 1
    end
    if not changed then
        return nil
    end
    return table.concat(pieces)
end

local function URLFilter(_, _, message, ...)
    if not S.db.qol.chatUrls then
        return false
    end
    local linked = LinkURLs(message)
    if linked then
        return false, linked, ...
    end
    -- Returning nothing else keeps the original (untainted) arguments.
    return false
end

StaticPopupDialogs["SMUVEUI_COPY_URL"] = {
    text = "Press |cffffd200Ctrl+C|r to copy the link.",
    button1 = CLOSE or "Close",
    hasEditBox = true,
    editBoxWidth = 340,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
    OnShow = function(self, data)
        local editBox = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
        if editBox then
            editBox.smuveURL = data
            editBox:SetText(data or "")
            editBox:HighlightText()
            editBox:SetFocus()
        end
    end,
    EditBoxOnTextChanged = function(editBox)
        -- Keep the box read-only: any typing snaps back to the link.
        if editBox.smuveURL and editBox:GetText() ~= editBox.smuveURL then
            editBox:SetText(editBox.smuveURL)
            editBox:HighlightText()
        end
    end,
    EditBoxOnEnterPressed = function(editBox)
        editBox:GetParent():Hide()
    end,
    EditBoxOnEscapePressed = function(editBox)
        editBox:GetParent():Hide()
    end,
}

local function OnLinkClicked(_, link)
    if type(link) ~= "string" then
        return
    end
    local url = link:match("^" .. LINK_PREFIX:gsub("%p", "%%%0") .. "(.*)")
    if url then
        StaticPopup_Show("SMUVEUI_COPY_URL", nil, nil, url)
    end
end


-- Chat history --------------------------------------------------------------------------------------
-- The last lines of each chat window (except the combat log, far too busy to keep) are kept in
-- SavedVariables per character and shown again, under a divider, the next time that window opens.
-- Only ever appended to the window with AddMessage, the same as any chat-logging addon; the
-- client's own window configuration (SetChatWindow*) is still the only thing that ever changes a
-- window's setup (see the note at the top of this file).

local HISTORY_LIMIT = 200  -- lines kept per window
local historyHooked = {}   -- chat frame -> true
local historyReplayed = {} -- chat frame -> true, once per session
local historyReplaying = {} -- chat frame -> true while replaying (so the replay isn't re-recorded)

local function HistoryStore()
    S.db.chatHistory = S.db.chatHistory or {}
    local key = CharacterKey()
    S.db.chatHistory[key] = S.db.chatHistory[key] or {}
    return S.db.chatHistory[key]
end

local function RecordLine(id, text, r, g, b)
    if type(text) ~= "string" or S.IsSecret(text) or text == "" then
        return
    end
    -- A Battle.net whisper line's name isn't literal text - confirmed live via /smuve dump: it's
    -- a |HBNplayer:|KsNN|k:...:BN_WHISPER:...|h[|Ksnn|k]|h hyperlink, where |KsNN|k is an opaque
    -- masked token the client resolves to a display name live, from that session's own BattleNet
    -- presence-ID table. Presence IDs are reassigned per login session, not stable across one -
    -- confirmed live as the actual cause of a reported bug: the exact same stored line, replayed
    -- after a relog, showed a completely different friend's name than who it was really with,
    -- because "presence ID 36" no longer meant the same person. Never persisted across a reload
    -- for exactly that reason - same treatment as the combat log window, just by content instead
    -- of by window ID, since a BN whisper can land in any window depending on the user's own
    -- chat tab setup.
    if text:find("|HBNplayer:", 1, true) then
        return
    end
    local store = HistoryStore()
    local lines = store[id]
    if not lines then
        lines = {}
        store[id] = lines
    end
    table.insert(lines, { text, r, g, b })
    while #lines > HISTORY_LIMIT do
        table.remove(lines, 1)
    end
end

local function HookHistory(chatFrame)
    if not chatFrame or historyHooked[chatFrame] or chatFrame:GetID() == COMBAT_LOG_WINDOW then
        return
    end
    historyHooked[chatFrame] = true
    hooksecurefunc(chatFrame, "AddMessage", function(self, text, r, g, b)
        if not historyReplaying[self] and S.db.qol.chatHistory then
            RecordLine(self:GetID(), text, r, g, b)
        end
    end)
end

local function ReplayHistory(chatFrame)
    local id = chatFrame:GetID()
    local store = S.db.chatHistory and S.db.chatHistory[CharacterKey()]
    local lines = store and store[id]
    if not lines or #lines == 0 then
        return
    end
    historyReplaying[chatFrame] = true
    chatFrame:AddMessage("|cff808080---- previous session ----|r")
    for _, line in ipairs(lines) do
        chatFrame:AddMessage(line[1], line[2] or 1, line[3] or 1, line[4] or 1)
    end
    chatFrame:AddMessage("|cff808080---- new messages ----|r")
    historyReplaying[chatFrame] = false
end

local function SetUpHistory()
    if not S.db.qol.chatHistory then
        return
    end
    for id = 1, MaxWindows() do
        local chatFrame = _G["ChatFrame" .. id]
        if chatFrame and id ~= COMBAT_LOG_WINDOW and (not FCF_IsChatWindowIndexActive or FCF_IsChatWindowIndexActive(id)) then
            HookHistory(chatFrame)
            if not historyReplayed[chatFrame] then
                historyReplayed[chatFrame] = true
                ReplayHistory(chatFrame)
            end
        end
    end
end

-- Outline --------------------------------------------------------------------------------------
-- An outline on all chat text, applied the same way the resize slider already changes a window's
-- font (SetFont on the chat frame itself) - each chat window is its own Frame with its own font,
-- not the shared font objects Modules\Fonts.lua touches, so this needs its own pass. Resizing a
-- window (or anything else that calls SetFont on it) resets the flags Blizzard's own way, so the
-- outline is watched and reapplied rather than set once.

local outlineHooked = {}
local applyingOutline = {} -- chat frame -> true while our own SetFont runs

local function ApplyOutline(chatFrame)
    local file, size = chatFrame:GetFont()
    if not file or not size then
        return
    end
    applyingOutline[chatFrame] = true
    chatFrame:SetFont(file, size, S.db.qol.chatOutline and "OUTLINE" or "")
    applyingOutline[chatFrame] = nil
end

local function HookOutline(chatFrame)
    if outlineHooked[chatFrame] then
        return
    end
    outlineHooked[chatFrame] = true
    hooksecurefunc(chatFrame, "SetFont", function(self)
        if not applyingOutline[self] then
            ApplyOutline(self)
        end
    end)
end

local function ApplyOutlineAll()
    for id = 1, MaxWindows() do
        local chatFrame = _G["ChatFrame" .. id]
        if chatFrame then
            HookOutline(chatFrame)
            ApplyOutline(chatFrame)
        end
    end
end

-- Arrow keys ----------------------------------------------------------------------------------------
-- Confirmed live (user report): plain arrow keys did nothing in the chat edit box - no cursor
-- movement, no cycling through previously sent lines - until Alt was held. That's WoW's own
-- EditBox:SetAltArrowKeyMode(true): while enabled, plain arrow keys pass straight through to
-- character movement/the camera instead, and Alt is required to get the usual text-editing
-- behavior back. Not something this addon ever set - true here by default on this client/account
-- for whatever reason. Explicitly toggled both ways (not just applied when on) so the option stays
-- reversible for anyone who actually wants arrow-key movement to keep working while chatting.
local function ApplyArrowKeyMode(editBox)
    if not editBox or not editBox.SetAltArrowKeyMode then
        return
    end
    editBox:SetAltArrowKeyMode(not S.db.qol.chatArrowKeys)
end

local function ApplyArrowKeyModeAll()
    for id = 1, MaxWindows() do
        local chatFrame = _G["ChatFrame" .. id]
        local editBox = chatFrame and (chatFrame.editBox or _G["ChatFrame" .. id .. "EditBox"])
        ApplyArrowKeyMode(editBox)
    end
end

-- Module ------------------------------------------------------------------------------------------

function M:Init()
    if ChattynatorActive() then
        return
    end

    local addFilter = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
    for _, event in ipairs(URL_EVENTS) do
        addFilter(event, URLFilter)
    end
    if EventRegistry then
        EventRegistry:RegisterCallback("SetItemRef", OnLinkClicked, self)
    end

    S.SafeCall(ApplyOutlineAll)
    S.SafeCall(ApplyArrowKeyModeAll)

    -- Bring this character's chat settings in line with the shared layout, once per session.
    S:On("PLAYER_ENTERING_WORLD", function()
        if self.started then
            return
        end
        self.started = true
        -- mUI waits the same 3 seconds here (its own SYNC_DELAY, same file as above) with the
        -- comment "Chat gets set up by the game for a moment after the login" - kept at that same
        -- value on principle, though the login-only "stuck on 2 tabs" bug this was first raised to
        -- fix turned out to be CreateMissingWindows/CloseExtraWindows below using the wrong
        -- existence check instead, not timing.
        C_Timer.After(3, function()
            local layout = S.db.chatLayout
            if layout and not layout.stamp then
                layout.stamp = "initial" -- stored before versions existed
            end
            local received = S.db.chatReceived and S.db.chatReceived[CharacterKey()]
            if S.db.qol.chatSync and layout and layout.version == 2 and layout.stamp and layout.stamp ~= received then
                -- Closing and creation happen first (see CloseExtraWindows/CreateMissingWindows)
                -- and finish synchronously, so every window ApplyLayout is meant to configure
                -- already exists by the time it starts - ApplyLayout itself never opens or closes
                -- anything.
                local okClose, closedAny = pcall(CloseExtraWindows)
                if not okClose then
                    geterrorhandler()(closedAny)
                    closedAny = false
                end
                local okCreate, createdAny, handledIds = pcall(CreateMissingWindows, layout)
                if not okCreate then
                    geterrorhandler()(createdAny)
                    createdAny, handledIds = false, nil
                end
                local ok, changed = pcall(ApplyLayout, layout, handledIds)
                if not ok then
                    geterrorhandler()(changed)
                else
                    MarkReceived(layout.stamp)
                    if changed or createdAny or closedAny then
                        -- Every setting above is already correct at this point, but the dock
                        -- itself doesn't redraw on its own - confirmed live: without this, the
                        -- new/closed windows only showed up after a reload, even though the
                        -- stored settings were already right. mUI's own Apply() ends the same
                        -- way (same file as CreateMissingWindows above).
                        pcall(function()
                            if FCF_SelectDockFrame then
                                FCF_SelectDockFrame(DEFAULT_CHAT_FRAME)
                            end
                            if FCF_DockUpdate then
                                FCF_DockUpdate()
                            end
                        end)
                        S.Print("Shared chat tabs applied.")
                    end
                end
            end
            -- What this character's chat looks like now; only real changes are shared at logout.
            local ok, baseline = pcall(CaptureLayout)
            self.baseline = ok and Serialize(baseline) or nil
            self.ready = true

            -- Shows last session's lines (SetUpHistory also starts recording this session's for
            -- next time); after ApplyLayout so a freshly reconfigured window isn't replayed into
            -- under the wrong configuration.
            S.SafeCall(SetUpHistory)
        end)
    end)

    -- PLAYER_LOGOUT also fires on /reload.
    S:On("PLAYER_LOGOUT", function()
        if not (S.db.qol.chatSync and self.ready) then
            return
        end
        local ok, layout = pcall(CaptureLayout)
        if ok and layout and (not S.db.chatLayout or Serialize(layout) ~= self.baseline) then
            Store(layout)
        end
    end)
end

-- Used by the options panel: makes this character's chat the shared layout right away.
function M:SaveNow()
    if ChattynatorActive() then
        return
    end
    local layout = CaptureLayout()
    Store(layout, true)
    self.baseline = Serialize(layout)
end

function M:IsAvailable()
    return not ChattynatorActive()
end

-- /smuve chatresync: clears this character's own "received" marker for the current shared
-- layout, so the next /reload re-applies it from scratch - without this, a character that's
-- already marked as received (even one whose own apply silently fell short, or one that got
-- marked purely by pressing Share itself, capturing its own incomplete setup) has no way to
-- retry without someone else pushing out a genuinely new layout first.
function M:ResetReceived()
    if S.db.chatReceived then
        S.db.chatReceived[CharacterKey()] = nil
    end
end

-- Turning the history option on after login (it defaults to on) starts it without a reload.
function M:Refresh()
    if ChattynatorActive() then
        return
    end
    S.SafeCall(ApplyOutlineAll)
    S.SafeCall(ApplyArrowKeyModeAll)
    if self.ready then
        S.SafeCall(SetUpHistory)
    end
end
