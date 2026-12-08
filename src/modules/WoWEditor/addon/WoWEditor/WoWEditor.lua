local addonName, editor = ...
local prefix = "WoWEditor"
local protocolVersion = "1"
local timeoutSeconds = 5
local maxLogLines = 7
local pendingRetries = 8
local maxStatTraceLines = 256
local maxStatTraceLineLength = 512
local itemReads = {
    ITEM_APPEARANCES = true,
    ITEM_CATALOG = true,
    ITEM_DETAIL = true,
    ITEM_DETAIL_TEXT = true,
    ITEM_DONORS = true,
    ITEM_ICONS = true,
    ITEM_PREVIEW = true,
    ITEM_PUBLISH_STATUS = true,
}
local itemMutations = {
    ITEM_TEXT = true,
    ITEM_PUBLISH = true,
    ITEM_CANCEL = true,
    ITEM_GRANT = true,
}

local function IsItemCatalogRead(operation)
    return operation == "ITEM_CATALOG" or operation == "ITEM_ICONS" or operation == "ITEM_APPEARANCES"
end

local activeRequest
local automaticConnectionStarted = false
local prefixRegistered = false
local requestNumber = math.floor(GetTime() * 1000) % 4294967296
local logLines = {}
local traceStats

local responseErrors = {
    DISABLED = "The server module is disabled.",
    FORBIDDEN = "This account lacks world editor permission.",
    BAD_REQUEST = "The server rejected the connection request.",
    VERSION_MISMATCH = "The server rejected this protocol version.",
    UNKNOWN_OPERATION = "The server does not recognize HELLO.",
}

local sendErrors = {
    [Enum.SendAddonMessageResult.AddonMessageThrottle] = "The client is throttling addon messages. Try again shortly.",
    [Enum.SendAddonMessageResult.AddOnMessageLockdown] = "The client is restricting outgoing addon messages.",
    [Enum.SendAddonMessageResult.TargetOffline] = "The client could not find your character for the self-whisper.",
}

local frame = CreateFrame("Frame", "WoWEditorFrame", UIParent)
frame:SetSize(448, 302)
frame:SetPoint("CENTER")
frame:SetFrameStrata("DIALOG")
frame:SetClampedToScreen(true)
frame:EnableMouse(true)
frame:SetMovable(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
frame:Hide()
table.insert(UISpecialFrames, frame:GetName())

local background = frame:CreateTexture(nil, "BACKGROUND")
background:SetAllPoints()
background:SetColorTexture(0.06, 0.08, 0.11, 0.98)

local divider = frame:CreateTexture(nil, "ARTWORK")
divider:SetPoint("TOPLEFT", 18, -60)
divider:SetPoint("TOPRIGHT", -18, -60)
divider:SetHeight(1)
divider:SetColorTexture(0.27, 0.36, 0.43, 1)

local function CreateLabel(template, x, y, text)
    local label = frame:CreateFontString(nil, "OVERLAY", template)
    label:SetPoint("TOPLEFT", x, y)
    label:SetText(text)
    return label
end

CreateLabel("GameFontNormalLarge", 18, -15, "WoW Editor")
local addonVersion = C_AddOns.GetAddOnMetadata(addonName, "Version") or "unknown"
CreateLabel("GameFontHighlightSmall", 18, -38, "Addon " .. addonVersion)

local closeButton = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
closeButton:SetPoint("TOPRIGHT", -4, -4)

CreateLabel("GameFontNormal", 18, -76, "Server module")
CreateLabel("GameFontNormal", 18, -98, "Authorization")
local moduleStatus = CreateLabel("GameFontHighlight", 122, -76, "Not tested")
local authorizationStatus = CreateLabel("GameFontHighlight", 122, -98, "Unknown")

local testButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
testButton:SetSize(146, 24)
testButton:SetPoint("TOPLEFT", 18, -127)
testButton:SetText("Test Connection")

CreateLabel("GameFontNormal", 18, -171, "Connection log")
local logText = CreateLabel("GameFontHighlightSmall", 18, -190, "")
logText:SetPoint("BOTTOMRIGHT", -18, 14)
logText:SetJustifyH("LEFT")
logText:SetJustifyV("TOP")

local function SetStatus(module, authorization)
    moduleStatus:SetText(module)
    authorizationStatus:SetText(authorization)
end

local function Log(message)
    if #logLines == maxLogLines then
        table.remove(logLines, 1)
    end
    logLines[#logLines + 1] = message
    logText:SetText(table.concat(logLines, "\n"))
end

local function AppendStatTrace(format, ...)
    local lines = WoWEditorStatTrace
    if #lines >= maxStatTraceLines then
        table.remove(lines, 1)
    end
    lines[#lines + 1] = ("%.3f %s"):format(GetTime(), format:format(...)):sub(1, maxStatTraceLineLength)
end

local function IsBasicStatsRead(operation)
    return operation == "NPC_STATS" or operation == "NPC_STATS_RANGE"
end

local function TraceStatsRequest(request, format, ...)
    if traceStats and IsBasicStatsRead(request.operation) then
        traceStats(request.operation .. " " .. format, request.id, ...)
    end
end

local function RegisterPrefix()
    local result = C_ChatInfo.RegisterAddonMessagePrefix(prefix)
    local results = Enum.RegisterAddonMessagePrefixResult
    prefixRegistered = result == results.Success or result == results.DuplicatePrefix
    return result
end

local function GetSelfWhisperNames()
    local firstName = UnitName("player")
    if not firstName or firstName == "" then
        return
    end

    -- In Forever, GetUnitName combines the player's first and last names.
    local fullName = GetUnitName("player", true)
    fullName = fullName and fullName:match("^%s*(.-)%s*$")
    if not fullName or fullName == "" then
        fullName = firstName
    end

    local names = { [firstName] = true, [fullName] = true }
    for _, realm in ipairs({ GetRealmName() or "", GetNormalizedRealmName() or "" }) do
        if realm ~= "" then
            names[firstName .. "-" .. realm] = true
            names[fullName .. "-" .. realm] = true
            names[firstName .. " " .. realm] = true
            names[fullName .. " " .. realm] = true
        end
    end

    -- ForeverCore resolves the first name as the local character name.
    return firstName, names
end

local function FinishTest(module, authorization, message)
    testButton:Enable()
    SetStatus(module, authorization)
    Log(message)
end

local function FinishRequest(request, result, detail, version, message)
    if traceStats and IsBasicStatsRead(request.operation) then
        if result == "OK" then
            TraceStatsRequest(request, "finish id=%s result=OK")
        else
            local status = type(detail) == "string" and detail:match("^[A-Z_]+$") and detail or "REDACTED"
            TraceStatsRequest(request, "finish id=%s result=%s detail=%s", result, status)
        end
    end
    activeRequest = nil
    request.onReply(result, detail, version, message)
end

local function SendActiveRequest(request)
    request.attempt = request.attempt + 1
    local attempt = request.attempt
    if traceStats and IsBasicStatsRead(request.operation) then
        local payload = request.payload
        if request.operation == "NPC_STATS_RANGE" then
            payload = payload:gsub("^(Q|[^|]+|[^|]+|NPC_STATS_RANGE|[^|]*|[^|]*|[^|]*|[^|]*|[^|]*|)[^|]*", "%1REDACTED")
        end
        TraceStatsRequest(request, "send id=%s attempt=%d payload=%s", request.retries + 1, payload)
    end
    local result = C_ChatInfo.SendAddonMessage(prefix, request.payload, "WHISPER", request.target)
    if activeRequest ~= request or request.attempt ~= attempt then
        return
    end
    if result ~= Enum.SendAddonMessageResult.Success then
        TraceStatsRequest(request, "send rejected id=%s code=%s", tostring(result))
        local message = sendErrors[result] or "Addon message could not be sent (code " .. tostring(result) .. ")."
        FinishRequest(request, "LOCAL", "SEND_FAILED", nil, message)
        return
    end

    C_Timer.After(timeoutSeconds, function()
        if activeRequest == request and request.attempt == attempt then
            FinishRequest(request, "LOCAL", "TIMEOUT", nil, "No server reply within " .. timeoutSeconds .. " seconds.")
        end
    end)
end

local function StartRequest(operation, arguments, onReply, onSend)
    local trace = IsBasicStatsRead(operation) and traceStats
    if activeRequest then
        if trace then trace("%s rejected reason=busy", operation) end
        return false
    end
    if not prefixRegistered then
        local result = RegisterPrefix()
        if not prefixRegistered then
            if trace then trace("%s rejected reason=prefix_registration code=%s", operation, tostring(result)) end
            onReply("LOCAL", "CLIENT_UNAVAILABLE", nil, "Addon prefix registration failed (code " .. tostring(result) .. ").")
            return true
        end
    end

    local target, senderNames = GetSelfWhisperNames()
    if not target then
        if trace then trace("%s rejected reason=self_whisper_unavailable", operation) end
        onReply("LOCAL", "CLIENT_UNAVAILABLE", nil, "Character name unavailable. Try again after entering the world.")
        return true
    end

    requestNumber = (requestNumber + 1) % 4294967296
    local id = ("%08x"):format(requestNumber)
    local payload = table.concat({ "Q", protocolVersion, id, operation }, "|")
    if arguments then
        payload = payload .. "|" .. table.concat(arguments, "|")
    end
    if #payload > 240 then
        if trace then trace("%s rejected id=%s reason=size bytes=%d", operation, id, #payload) end
        onReply("LOCAL", "BAD_MESSAGE", nil, "The request is too long.")
        return true
    end

    local request = {
        id = id,
        operation = operation,
        target = target,
        senderNames = senderNames,
        payload = payload,
        attempt = 0,
        retries = 0,
        onReply = onReply,
    }
    activeRequest = request
    if onSend then
        onSend(id)
    end
    SendActiveRequest(request)
    return true
end

local function TestConnection()
    if activeRequest then
        return
    end
    StartRequest("HELLO", nil, function(result, detail, moduleVersion, message)
        if result == "LOCAL" then
            local moduleStatusText = detail == "TIMEOUT" and "Unconfirmed"
                or detail == "CLIENT_UNAVAILABLE" and "Client unavailable" or "Send failed"
            FinishTest(moduleStatusText, "Unknown", message)
        elseif result == "OK" then
            FinishTest("Available (" .. moduleVersion .. ")", "Authorized", "HELLO acknowledged (protocol " .. protocolVersion .. ").")
            if editor and editor.CheckCapabilities then
                editor.CheckCapabilities()
            end
        elseif detail == "FORBIDDEN" then
            FinishTest("Available (" .. moduleVersion .. ")", "Forbidden", responseErrors[detail])
        elseif detail == "DISABLED" then
            FinishTest("Disabled (" .. moduleVersion .. ")", "Unknown", responseErrors[detail])
        else
            FinishTest("Responded (" .. moduleVersion .. ")", "Unknown", responseErrors[detail])
        end
    end, function(id)
        if editor and editor.ResetCapabilities then
            editor.ResetCapabilities()
        end
        testButton:Disable()
        SetStatus("Waiting for reply", "Unknown")
        Log("Checking connection (" .. id .. ").")
    end)
end

local function HandleReply(messagePrefix, payload, distribution, sender)
    local request = activeRequest
    if not request then
        return
    end
    if issecretvalue and (issecretvalue(messagePrefix) or issecretvalue(payload)
        or issecretvalue(distribution) or issecretvalue(sender)) then
        return
    end
    if messagePrefix ~= prefix then
        return
    end
    if distribution ~= "WHISPER" or type(sender) ~= "string" then
        TraceStatsRequest(request, "ignore id=%s reason=envelope")
        return
    end
    if not request.senderNames[sender:match("^%s*(.-)%s*$")] then
        TraceStatsRequest(request, "ignore id=%s reason=sender")
        return
    end
    if type(payload) ~= "string" then
        TraceStatsRequest(request, "ignore id=%s reason=shape")
        return
    end
    if #payload > 255 then
        TraceStatsRequest(request, "ignore id=%s reason=size bytes=%d", #payload)
        return
    end

    local version, id, result, moduleVersion, detail = payload:match("^R|(%d+)|([0-9a-f]+)|([A-Z]+)|(%d+%.%d+%.%d+)|(.*)$")
    if not version then
        TraceStatsRequest(request, "ignore id=%s reason=%s bytes=%d", payload == request.payload and "echo" or "shape", #payload)
        return
    end
    if id ~= request.id then
        TraceStatsRequest(request, "ignore id=%s reason=id")
        return
    end
    if version ~= protocolVersion then
        TraceStatsRequest(request, "ignore id=%s reason=version actual=%s expected=%s", version, protocolVersion)
        return
    end
    if traceStats and IsBasicStatsRead(request.operation) then
        -- A matching stats response can contain only numbers, separators, or a fixed error code.
        if (result == "OK" and detail:match("^[%d|%-]+$")) or (result == "ERR" and detail:match("^[A-Z_]+$")) then
            TraceStatsRequest(request, "reply id=%s bytes=%d payload=%s", #payload, payload)
        else
            TraceStatsRequest(request, "reply id=%s bytes=%d payload=REDACTED", #payload)
        end
    end
    local rapidUpdate = request.operation == "PREVIEW_SET" or IsBasicStatsRead(request.operation)
        or request.operation == "NPC_RESPAWN" or request.operation == "SPAWN_RESPAWN" or request.operation == "NPC_COMBAT_DEFAULTS"
        or request.operation == "NPC_COMBAT_RANGE" or itemReads[request.operation]
    -- An explicit rate limit means the server did not execute the request. Local mutation timeouts still surface to the caller.
    local rateLimited = detail == "RATE_LIMITED" and (rapidUpdate or itemMutations[request.operation])
    local retryable = result == "ERR" and (detail == "PENDING" or rateLimited)
    if request.retryScheduled and retryable then
        TraceStatsRequest(request, "ignore id=%s reason=retry_already_scheduled")
        return
    end
    if request.operation == "HELLO" then
        if (result == "OK" and detail == "HELLO") or (result == "ERR" and responseErrors[detail]) then
            FinishRequest(request, result, detail, moduleVersion)
        end
    elseif retryable and request.retries < pendingRetries then
        request.retries = request.retries + 1
        request.attempt = request.attempt + 1
        request.retryScheduled = true
        local delay = rateLimited and 0.16 or (rapidUpdate and 0.12 or 0.5)
        TraceStatsRequest(request, "retry id=%s reason=%s delay=%.2f", detail, delay)
        C_Timer.After(delay, function()
            if activeRequest == request then
                request.retryScheduled = nil
                SendActiveRequest(request)
            end
        end)
    elseif result == "OK" or result == "ERR" then
        local errorCode, spawnID = detail:match("^([A-Z_]+)|(%d+)$")
        if result == "OK" or detail:match("^[A-Z_]+$") or (spawnID and (
            errorCode == "SAVED_WITHOUT_LIVE_SPAWN" or errorCode == "DELETED_WITH_CLEANUP_ERROR"
            or errorCode == "SAVE_UNCONFIRMED" or errorCode == "DELETE_UNCONFIRMED")) then
            FinishRequest(request, result, detail, moduleVersion)
        else
            TraceStatsRequest(request, "ignore id=%s reason=error_shape bytes=%d", #payload)
        end
    else
        TraceStatsRequest(request, "ignore id=%s reason=result_shape")
    end
end

SLASH_WESTATTRACE1 = "/westattrace"
SlashCmdList.WESTATTRACE = function(text)
    local command = (text or ""):match("^%s*(.-)%s*$"):lower()
    if command == "on" then
        WoWEditorStatTrace = {}
        traceStats = AppendStatTrace
        local build, interface
        if GetBuildInfo then
            local _, clientBuild, _, clientInterface = GetBuildInfo()
            build, interface = clientBuild, clientInterface
        end
        traceStats("trace start addon=%s clientBuild=%s interface=%s", addonVersion, tostring(build or "unknown"), tostring(interface or "unknown"))
        print("WoW Editor stat trace started.")
    elseif command == "off" then
        traceStats = nil
        print("WoW Editor stat trace stopped. Run /reload to save it.")
    elseif command == "clear" then
        WoWEditorStatTrace = {}
        print("WoW Editor stat trace cleared.")
    else
        print("Usage: /westattrace on, off, or clear.")
    end
    if editor then editor.TraceStats = traceStats end
end

testButton:SetScript("OnClick", TestConnection)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("CHAT_MSG_ADDON")
events:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        RegisterPrefix()
    else
        HandleReply(...)
    end
end)

SLASH_WOWEDITOR1 = "/woweditor"
SLASH_WOWEDITOR2 = "/we"
SlashCmdList.WOWEDITOR = function()
    if editor and editor.ToggleWorkspace and editor.ToggleWorkspace() then
        return
    end
    frame:SetShown(not frame:IsShown())
    if frame:IsShown() and editor and editor.ToggleWorkspace and not automaticConnectionStarted then
        automaticConnectionStarted = true
        TestConnection()
    end
end

if editor then
    editor.Request = StartRequest
    editor.IsItemCatalogRead = IsItemCatalogRead
    editor.AbandonBackgroundRequest = function()
        local request = activeRequest
        if request and (request.operation == "NPC_SEARCH" or request.operation == "NPC_CATALOG"
            or request.operation == "NPC_CATALOG_SCROLL" or request.operation == "NPC_INSPECT"
            or IsBasicStatsRead(request.operation) or request.operation == "NPC_RESPAWN" or request.operation == "NPC_CORPSE"
            or request.operation == "NPC_COMBAT_DEFAULTS" or request.operation == "NPC_COMBAT_RANGE"
            or IsItemCatalogRead(request.operation)) then
            FinishRequest(request, "LOCAL", "CANCELED")
        end
    end
    editor.Log = Log
    editor.ShowConnection = function(shown) frame:SetShown(shown) end
    editor.IsConnectionShown = function() return frame:IsShown() end
    editor.ShowDisabled = function(moduleVersion, show)
        FinishTest("Disabled (" .. moduleVersion .. ")", "Unknown", responseErrors.DISABLED)
        frame:SetShown(show ~= false)
    end
    editor.ShowForbidden = function(moduleVersion, show)
        FinishTest("Available (" .. moduleVersion .. ")", "Forbidden", responseErrors.FORBIDDEN)
        frame:SetShown(show ~= false)
    end
end
