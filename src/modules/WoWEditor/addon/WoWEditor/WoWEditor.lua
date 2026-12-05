local addonName = ...
local prefix = "WoWEditor"
local protocolVersion = "1"
local timeoutSeconds = 5
local maxLogLines = 7

local activeRequest
local prefixRegistered = false
local requestNumber = math.floor(GetTime() * 1000) % 4294967296
local logLines = {}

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
    activeRequest = nil
    testButton:Enable()
    SetStatus(module, authorization)
    Log(message)
end

local function TestConnection()
    if activeRequest then
        return
    end

    if not prefixRegistered then
        local result = RegisterPrefix()
        if not prefixRegistered then
            SetStatus("Client unavailable", "Unknown")
            Log("Addon prefix registration failed (code " .. tostring(result) .. ").")
            return
        end
    end

    local target, senderNames = GetSelfWhisperNames()
    if not target then
        SetStatus("Client unavailable", "Unknown")
        Log("Character name unavailable. Try again after entering the world.")
        return
    end

    requestNumber = (requestNumber + 1) % 4294967296
    local request = { id = ("%08x"):format(requestNumber), senderNames = senderNames }
    activeRequest = request
    testButton:Disable()
    SetStatus("Waiting for reply", "Unknown")
    Log("Checking connection (" .. request.id .. ").")

    local payload = table.concat({ "Q", protocolVersion, request.id, "HELLO" }, "|")
    local result = C_ChatInfo.SendAddonMessage(prefix, payload, "WHISPER", target)
    if activeRequest ~= request then
        return
    end
    if result ~= Enum.SendAddonMessageResult.Success then
        local message = sendErrors[result] or "Addon message could not be sent (code " .. tostring(result) .. ")."
        FinishTest("Send failed", "Unknown", message)
        return
    end

    C_Timer.After(timeoutSeconds, function()
        if activeRequest == request then
            FinishTest("Unconfirmed", "Unknown", "No server reply within " .. timeoutSeconds .. " seconds.")
        end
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
    if messagePrefix ~= prefix or distribution ~= "WHISPER" or type(sender) ~= "string" then
        return
    end
    if not request.senderNames[sender:match("^%s*(.-)%s*$")] then
        return
    end
    if type(payload) ~= "string" or #payload > 255 then
        return
    end

    local version, id, result, moduleVersion, detail = payload:match("^R|(%d+)|([0-9a-f]+)|([A-Z]+)|(%d+%.%d+%.%d+)|([A-Z_]+)$")
    if version ~= protocolVersion or id ~= request.id then
        return
    end

    if result == "OK" and detail == "HELLO" then
        FinishTest("Available (" .. moduleVersion .. ")", "Authorized", "HELLO acknowledged (protocol " .. protocolVersion .. ").")
    elseif result == "ERR" and responseErrors[detail] then
        if detail == "FORBIDDEN" then
            FinishTest("Available (" .. moduleVersion .. ")", "Forbidden", responseErrors[detail])
        elseif detail == "DISABLED" then
            FinishTest("Disabled (" .. moduleVersion .. ")", "Unknown", responseErrors[detail])
        else
            FinishTest("Responded (" .. moduleVersion .. ")", "Unknown", responseErrors[detail])
        end
    end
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
    frame:SetShown(not frame:IsShown())
end
