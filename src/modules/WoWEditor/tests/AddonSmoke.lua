UIParent = {}
UISpecialFrames = {}
SlashCmdList = {}

local frames, strings, pendingTimers, sentMessages = {}, {}, {}, {}
local firstName, fullName = "Aster", "Aster Rowan"
local realm, normalizedRealm = "Test Realm", "TestRealm"
local registerResult, sendResult = 0, 0
local secret = {}
local cannedResponse
local lastTimerDelay
local unpack = table.unpack or unpack

local function MatchStartsWith(value, expected)
    assert(value:sub(1, #expected) == expected, ("Expected '%s', got '%s'"):format(expected, value))
end

function GetTime() return 420.5 end
function GetRealmName() return realm end
function GetNormalizedRealmName() return normalizedRealm end
function GetUnitName(unit, showServer)
    assert(unit == "player" and showServer)
    return fullName
end
function UnitName(unit)
    assert(unit == "player")
    return firstName, "Rowan"
end
function issecretvalue(value) return value == secret end

C_AddOns = {
    GetAddOnMetadata = function(addonName, field)
        assert(addonName == "WoWEditor" and field == "Version")
        return "0.1.0"
    end
}
Enum = {
    SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3, AddOnMessageLockdown = 11, TargetOffline = 12 },
    RegisterAddonMessagePrefixResult = { Success = 0, DuplicatePrefix = 1, InvalidPrefix = 2 },
}
C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix)
        assert(prefix == "WoWEditor")
        return registerResult
    end,
    SendAddonMessage = function(prefix, message, distribution, target)
        assert(prefix == "WoWEditor" and distribution == "WHISPER")
        assert(target == "Aster")
        local id, payload = message:match("^Q|1|([0-9a-f]+)|(.+)$")
        assert(payload == "HELLO" or payload == "NPC_COMBAT_DEFAULTS|448|-|1750"
            or payload == "NPC_STATS_RANGE|589|14~16|300~500|-~900|20~-|0123456789abcdef01234567|10"
            or payload == "ITEM_DETAIL|399600" or payload == "ITEM_DONORS|2|10|0|0|2312"
            or payload == "ITEM_ICONS|0|0|Forest%2C Leather"
            or payload == "ITEM_APPEARANCES|2|10|0|0|Forest%2C Leather"
            or payload == "ITEM_GRANT|399600|0123456789abcdef"
            or payload == "ITEM_PUBLISH|0123456789abcdef|2312|2|2|10|13|10|2|25|123|2|0|3|0|0")
        assert(#id == 8)
        sentMessages[#sentMessages + 1] = { id = id, text = message, target = target }
        if cannedResponse then
            cannedResponse(id)
        end
        return sendResult
    end,
}
C_Timer = {
    After = function(seconds, callback)
        assert(seconds == 5 or seconds == 0.16 or seconds == 0.5)
        lastTimerDelay = seconds
        pendingTimers[#pendingTimers + 1] = callback
    end,
}

local function Noop() end
local function AddWidgetMethods(widget)
    for _, method in ipairs({ "SetSize", "SetPoint", "SetFrameStrata", "SetClampedToScreen",
        "EnableMouse", "SetMovable", "RegisterForDrag", "StartMoving", "StopMovingOrSizing",
        "SetColorTexture", "SetAllPoints", "SetHeight", "SetJustifyH", "SetJustifyV" }) do
        widget[method] = Noop
    end
    function widget:SetText(value) self.text = value end
    return widget
end
function CreateFrame(kind, name, parent, template)
    local frame = AddWidgetMethods({ kind = kind, name = name, parent = parent, template = template, shown = true, enabled = true, scripts = {}, events = {} })
    function frame:GetName() return self.name end
    function frame:Hide() self.shown = false end
    function frame:SetShown(shown) self.shown = shown end
    function frame:IsShown() return self.shown end
    function frame:Enable() self.enabled = true end
    function frame:Disable() self.enabled = false end
    function frame:SetScript(event, fn) self.scripts[event] = fn end
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:CreateTexture() return AddWidgetMethods({}) end
    function frame:CreateFontString()
        local label = AddWidgetMethods({})
        strings[#strings + 1] = label
        return label
    end
    frames[#frames + 1] = frame
    return frame
end

local editor = {}
assert(loadfile(assert(arg[1])))("WoWEditor", editor)
local panel, _, button, events = unpack(frames)
local _, version, _, _, moduleStatus, authorization, _, log = unpack(strings)

local function AssertStatus(module, auth)
    assert(moduleStatus.text == module, ("Expected module '%s', got '%s'"):format(module, moduleStatus.text))
    assert(authorization.text == auth, ("Expected auth '%s', got '%s'"):format(auth, authorization.text))
end

local function Reply(payload, sender, distribution, prefix)
    assert(events.events.CHAT_MSG_ADDON)
    events.scripts.OnEvent(events, "CHAT_MSG_ADDON", prefix or "WoWEditor", payload, distribution or "WHISPER", sender or "Aster Rowan")
end

local function FormatReply(id, outcome, detail)
    local payload = ("R|1|%s|%s|0.1.0|%s"):format(id, outcome, detail)
    return payload
end

local function ShellQuote(value)
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function Click()
    button.scripts.OnClick(button)
    return sentMessages[#sentMessages] and sentMessages[#sentMessages].id
end

local function LatestTimer()
    return assert(pendingTimers[#pendingTimers])
end

assert(version.text == "Addon 0.1.0")
assert(SLASH_WOWEDITOR1 == "/woweditor" and SLASH_WOWEDITOR2 == "/we" and UISpecialFrames[1] == panel.name)
assert(not panel:IsShown())
SlashCmdList.WOWEDITOR()
assert(panel:IsShown() and #sentMessages == 0)
SlashCmdList.WOWEDITOR()
assert(not panel:IsShown())
AssertStatus("Not tested", "Unknown")
assert(events.events.PLAYER_LOGIN)
events.scripts.OnEvent(events, "PLAYER_LOGIN")

local id = Click()
AssertStatus("Waiting for reply", "Unknown")
assert(not button.enabled)
local before = #sentMessages
Click()
assert(#sentMessages == before)
local currentReply = FormatReply(id, "OK", "HELLO")
Reply(sentMessages[#sentMessages].text)
Reply(nil)
Reply(123)
Reply(currentReply .. ("a"):rep(256))
Reply(currentReply, "Someone Else")
Reply(currentReply, "Aster-AnotherRealm")
Reply(currentReply, "Aster Rowan", "PARTY")
Reply(currentReply, "Aster Rowan", "WHISPER", "Unrelated")
Reply(currentReply, secret)
Reply(FormatReply("deadbeef", "OK", "HELLO"))
Reply(FormatReply(id, "OK", "PING"))
Reply(FormatReply(id, "ERR", "UNEXPECTED"))
Reply(currentReply:gsub("|1|", "|2|", 1))
AssertStatus("Waiting for reply", "Unknown")
Reply(currentReply, "Aster Rowan Test Realm")
AssertStatus("Available (0.1.0)", "Authorized")
assert(button.enabled)
assert(log.text:find("HELLO acknowledged (protocol 1).", 1, true))
LatestTimer()()
AssertStatus("Available (0.1.0)", "Authorized")

id = Click()
local expired = LatestTimer()
expired()
AssertStatus("Unconfirmed", "Unknown")
Reply(FormatReply(id, "OK", "HELLO"))
AssertStatus("Unconfirmed", "Unknown")

local responses = {
    { "FORBIDDEN", "Available (0.1.0)", "Forbidden" },
    { "DISABLED", "Disabled (0.1.0)", "Unknown" },
    { "BAD_REQUEST", "Responded (0.1.0)", "Unknown" },
    { "VERSION_MISMATCH", "Responded (0.1.0)", "Unknown" },
    { "UNKNOWN_OPERATION", "Responded (0.1.0)", "Unknown" },
}
for _, response in ipairs(responses) do
    id = Click()
    Reply(FormatReply(id, "ERR", response[1]), "Aster")
    AssertStatus(response[2], response[3])
    assert(button.enabled)
end

local protocolBridge = assert(arg[2], "Pass the compiled protocol bridge as the second argument.")
local capture = protocolBridge .. ".reply"
for _, scenario in ipairs({
    { "enabled", "gm", "Available (0.2.10)", "Authorized" },
    { "enabled", "player", "Available (0.2.10)", "Forbidden" },
    { "disabled", "gm", "Disabled (0.2.10)", "Unknown" },
}) do
    Click()
    local command = table.concat({
        ShellQuote(protocolBridge), ShellQuote(scenario[1]), ShellQuote(scenario[2]),
        ShellQuote(sentMessages[#sentMessages].text), ">", ShellQuote(capture),
    }, " ")
    local result = os.execute(command)
    assert(result == 0 or result == true, "Protocol bridge failed.")
    local output = assert(io.open(capture, "r"))
    local serverReply = assert(output:read("*l"))
    output:close()
    os.remove(capture)
    Reply(serverReply, "Aster Rowan-TestRealm")
    AssertStatus(scenario[3], scenario[4])
end
print("Passed: C++ protocol replies through the mocked Lua client")

sendResult = Enum.SendAddonMessageResult.AddonMessageThrottle
Click()
AssertStatus("Send failed", "Unknown")
assert(button.enabled)
local logEnd = log.text:match("[^\n]+$")
MatchStartsWith(logEnd, "The client is throttling")
local _, linesBefore = log.text:gsub("\n", "\n")
assert(linesBefore == 6)

sendResult = Enum.SendAddonMessageResult.Success
registerResult = Enum.RegisterAddonMessagePrefixResult.InvalidPrefix
events.scripts.OnEvent(events, "PLAYER_LOGIN")
local sendCount = #sentMessages
Click()
AssertStatus("Client unavailable", "Unknown")
assert(#sentMessages == sendCount)
registerResult = Enum.RegisterAddonMessagePrefixResult.DuplicatePrefix
fullName = "Aster "
cannedResponse = function(syncID) Reply(FormatReply(syncID, "OK", "HELLO"), "Aster-Test Realm") end
Click()
AssertStatus("Available (0.1.0)", "Authorized")
assert(sentMessages[#sentMessages].target == "Aster")
cannedResponse = nil

firstName = nil
local sendCount = #sentMessages
Click()
AssertStatus("Client unavailable", "Unknown")
assert(#sentMessages == sendCount)
assert(button.enabled)

print("Passed: UI, both slash commands, manual self-whisper, response filtering, server errors, timeout, prefix/send failures, and bounded log")

firstName = "Aster"
local combatReplies = {}
local function ReadCombatDefaults()
    assert(editor.Request("NPC_COMBAT_DEFAULTS", { "448", "-", "1750" }, function(result, detail)
        combatReplies[#combatReplies + 1] = { result, detail }
    end))
    return sentMessages[#sentMessages]
end

local combat = ReadCombatDefaults()
local firstTimeout = LatestTimer()
Reply(FormatReply(combat.id, "ERR", "RATE_LIMITED"), "Aster")
assert(lastTimerDelay == 0.16)
firstTimeout()
assert(#combatReplies == 0)
sendCount = #sentMessages
LatestTimer()()
assert(#sentMessages == sendCount + 1 and sentMessages[#sentMessages].text == combat.text)
Reply(FormatReply(combat.id, "OK", "448|100|400|2000|1"), "Aster")
assert(#combatReplies == 1 and combatReplies[1][1] == "OK" and combatReplies[1][2] == "448|100|400|2000|1")

combat = ReadCombatDefaults()
Reply(FormatReply(combat.id, "ERR", "RATE_LIMITED"), "Aster")
local cancelledRetry = LatestTimer()
sendCount = #sentMessages
editor.AbandonBackgroundRequest()
cancelledRetry()
Reply(FormatReply(combat.id, "OK", "448|100|400|2000|1"), "Aster")
assert(#sentMessages == sendCount and #combatReplies == 2 and combatReplies[2][1] == "LOCAL" and combatReplies[2][2] == "CANCELED")
print("Passed: melee defaults rate-limited retry and background cancellation")

local previewToken = "0123456789abcdef01234567"
local rangeReply
SlashCmdList.WESTATTRACE("on")
assert(editor.Request("NPC_STATS_RANGE", { "589", "14~16", "300~500", "-~900", "20~-", previewToken, "10" }, function(result, detail)
    assert(result == "OK")
    rangeReply = detail
end))
local range = sentMessages[#sentMessages]
assert(range.text:find("|" .. previewToken .. "|10", 1, true))
Reply(FormatReply(range.id, "ERR", "RATE_LIMITED"), "Aster")
assert(lastTimerDelay == 0.16)
LatestTimer()()
assert(sentMessages[#sentMessages].text == range.text)
Reply(FormatReply(range.id, "OK", "589|14|16|300|500|710|900|20|340"), "Aster")
assert(rangeReply == "589|14|16|300|500|710|900|20|340")
SlashCmdList.WESTATTRACE("off")
local rangeTrace = table.concat(WoWEditorStatTrace, "\n")
assert(rangeTrace:find("|NPC_STATS_RANGE|589|14~16|300~500|-~900|20~-|REDACTED|10", 1, true))
assert(rangeTrace:find("NPC_STATS_RANGE retry", 1, true) and rangeTrace:find(rangeReply, 1, true))
assert(not rangeTrace:find(previewToken, 1, true))
print("Passed: stat range retry and preview token redaction")

local function SendItem(operation, arguments)
    local reply
    assert(editor.Request(operation, arguments, function(result, detail)
        reply = { result, detail }
    end))
    return sentMessages[#sentMessages], function() return reply end
end

local detailRequest, detailReply = SendItem("ITEM_DETAIL", { "399600" })
Reply(FormatReply(detailRequest.id, "ERR", "RATE_LIMITED"), "Aster")
assert(lastTimerDelay == 0.16 and not detailReply())
LatestTimer()()
assert(sentMessages[#sentMessages].text == detailRequest.text)
Reply(FormatReply(detailRequest.id, "OK", "399600|Gloves"), "Aster")
assert(detailReply()[1] == "OK" and detailReply()[2] == "399600|Gloves")

local donors, donorsReply = SendItem("ITEM_DONORS", { "2", "10", "0", "0", "2312" })
Reply(FormatReply(donors.id, "ERR", "RATE_LIMITED"), "Aster")
assert(lastTimerDelay == 0.16 and not donorsReply())
LatestTimer()()
assert(sentMessages[#sentMessages].text == donors.text)
local donorPage = "0|7|2312,132939,Fine Leather Gloves|3058,132955,Forest%2C Leather Gloves"
Reply(FormatReply(donors.id, "OK", donorPage), "Aster")
assert(donorsReply()[1] == "OK" and donorsReply()[2] == donorPage)

local icons, iconsReply = SendItem("ITEM_ICONS", { "0", "0", "Forest%2C Leather" })
Reply(FormatReply(icons.id, "ERR", "RATE_LIMITED"), "Aster")
assert(lastTimerDelay == 0.16 and not iconsReply())
LatestTimer()()
assert(sentMessages[#sentMessages].text == icons.text)
local iconPage = "0|1|7|132955,3058,Forest%2C Leather Gloves"
Reply(FormatReply(icons.id, "OK", iconPage), "Aster")
assert(iconsReply()[1] == "OK" and iconsReply()[2] == iconPage)

local appearances, appearancesReply = SendItem("ITEM_APPEARANCES", { "2", "10", "0", "0", "Forest%2C Leather" })
Reply(FormatReply(appearances.id, "ERR", "RATE_LIMITED"), "Aster")
assert(lastTimerDelay == 0.16 and not appearancesReply())
LatestTimer()()
assert(sentMessages[#sentMessages].text == appearances.text)
local appearancePage = "1|2|7|3058,132955,Forest%2C Leather Gloves"
Reply(FormatReply(appearances.id, "OK", appearancePage), "Aster")
assert(appearancesReply()[1] == "OK" and appearancesReply()[2] == appearancePage)

local publish, publishReply = SendItem("ITEM_PUBLISH",
    { "0123456789abcdef", "2312", "2", "2", "10", "13", "10", "2", "25", "123", "2", "0", "3", "0", "0" })
Reply(FormatReply(publish.id, "ERR", "RATE_LIMITED"), "Aster")
assert(lastTimerDelay == 0.16 and not publishReply())
LatestTimer()()
assert(sentMessages[#sentMessages].text == publish.text)
Reply(FormatReply(publish.id, "ERR", "PENDING"), "Aster")
assert(lastTimerDelay == 0.5 and not publishReply())
LatestTimer()()
assert(sentMessages[#sentMessages].text == publish.text)
Reply(FormatReply(publish.id, "OK", "399600"), "Aster")
assert(publishReply()[1] == "OK" and publishReply()[2] == "399600")

local grant, grantReply = SendItem("ITEM_GRANT", { "399600", "0123456789abcdef" })
sendCount = #sentMessages
LatestTimer()()
Reply(FormatReply(grant.id, "OK", "399600"), "Aster")
assert(#sentMessages == sendCount and grantReply()[1] == "LOCAL" and grantReply()[2] == "TIMEOUT")
print("Passed: Item Maker donor, icon, and appearance reads, publication replay, and ambiguous grant timeout")
