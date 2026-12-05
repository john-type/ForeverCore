local addonDir = assert(arg[1], "Pass the WoWEditor addon directory.")
local addonFiles = {}
local toc = assert(io.open(addonDir .. "/WoWEditor.toc", "r"))
for line in toc:lines() do
    local name = line:match("^%s*([^#]+%.lua)%s*$")
    if name then
        addonFiles[#addonFiles + 1] = name
    end
end
toc:close()
assert(#addonFiles > 1, "Test the complete Phase 2 addon from its TOC.")

local frames, regions, timers, messages
local clock, mouseX, mouseY
local leftMouseDown
local modelSupported

local function Noop() end

local function NewRegion(kind, name, owner)
    local widget = {
        kind = kind, name = name, owner = owner,
        shown = true, enabled = true, scripts = {}, events = {},
        text = "",
    }
    -- Geometry and skinning do not need a rendered client for this test.
    for _, method in ipairs({
        "SetPoint", "SetAllPoints", "SetFrameStrata", "SetClampedToScreen", "SetMovable",
        "EnableMouse", "EnableMouseWheel", "RegisterForDrag", "StartMoving", "StopMovingOrSizing",
        "SetColorTexture", "SetJustifyH", "SetJustifyV", "SetHighlightTexture", "SetVerticalScroll",
        "SetTextColor", "SetAutoFocus", "SetMaxLetters", "SetAlpha", "SetSize", "SetWidth", "SetHeight",
        "SetTitle", "SetWordWrap", "SetSpacing",
    }) do
        widget[method] = Noop
    end
    function widget:GetName() return self.name end
    function widget:SetText(text)
        self.text = text
        if self.scripts.OnTextChanged then
            self.scripts.OnTextChanged(self, false)
        end
    end
    function widget:TypeText(text)
        self.text = text
        if self.scripts.OnTextChanged then
            self.scripts.OnTextChanged(self, true)
        end
    end
    function widget:GetText() return self.text end
    function widget:SetScale(value) self.scale = value end
    function widget:Enable() self.enabled = true end
    function widget:Disable() self.enabled = false end
    function widget:SetEnabled(value) self.enabled = not not value end
    function widget:IsEnabled() return self.enabled end
    function widget:IsShown() return self.shown end
    function widget:IsVisible() return self.shown and (not self.owner or self.owner:IsVisible()) end
    function widget:SetShown(shown)
        shown = not not shown
        if self.shown ~= shown then
            self.shown = shown
            local handler = self.scripts[shown and "OnShow" or "OnHide"]
            if handler then handler(self) end
        end
    end
    function widget:Show() self:SetShown(true) end
    function widget:Hide() self:SetShown(false) end
    function widget:ClearFocus() Noop() end
    function widget:SetAtlas(atlas) self.atlas = atlas end
    function widget:SetScript(event, handler) self.scripts[event] = handler end
    function widget:HookScript(event, handler)
        local original = self.scripts[event]
        self.scripts[event] = function(...)
            if original then original(...) end
            handler(...)
        end
    end
    function widget:RegisterEvent(event) self.events[event] = true end
    function widget:SetScrollChild(child) self.scrollChild = child end
    function widget:CreateTexture(regionName)
        return NewRegion("Texture", regionName, self)
    end
    function widget:CreateFontString(regionName)
        return NewRegion("FontString", regionName, self)
    end
    function widget:SetDisplayInfo(id)
        self.display = id
        -- The harness chooses when the client reports an actual model load.
    end
    function widget:GetDisplayInfo() return self.display end
    function widget:GetModelFileID() return self.modelFile or 0 end
    function widget:ClearModel() self.display, self.modelFile = nil, nil end
    function widget:SetRotation(value) self.rotation = value end
    function widget:SetPortraitZoom(value) self.zoom = value end
    regions[#regions + 1] = widget
    return widget
end

local function ResetClient()
    frames, regions, timers, messages = {}, {}, {}, {}
    clock, mouseX, mouseY = 420.5, 0, 0
    leftMouseDown = false
    WoWEditorWorkspace = nil
    UIParent = NewRegion("Frame", "UIParent")
    function UIParent:GetWidth() return 800 end
    function UIParent:GetHeight() return 620 end
    UISpecialFrames, SlashCmdList = {}, {}

    SOUNDKIT = { IG_SPELLBOOK_OPEN = 829, IG_SPELLBOOK_CLOSE = 830, IG_CHARACTER_INFO_TAB = 841 }
    PlaySound = Noop
    ButtonFrameTemplate_HidePortrait = Noop
    function PanelTemplates_SetNumTabs(frame, count) frame.numTabs = count end
    function PanelTemplates_SetTab(frame, index) frame.selectedTab = index end
    function GetTime() return clock end
    function GetCursorPosition() return mouseX, mouseY end
    function IsMouseButtonDown(button) return button == "LeftButton" and leftMouseDown end
    function GetRealmName() return "Test Realm" end
    function GetNormalizedRealmName() return "TestRealm" end
    function UnitName(unit)
        assert(unit == "player")
        return "Aster", "Rowan"
    end
    function GetUnitName(unit)
        assert(unit == "player")
        return "Aster Rowan"
    end
    function issecretvalue() return false end
    function CreateFrame(kind, name, owner, template)
        if kind == "PlayerModel" and not modelSupported then
            error("This mock client lacks PlayerModel.")
        end
        local frame = NewRegion(kind, name, owner)
        frame.template = template
        if template == "ButtonFrameTemplate" then
            frame.CloseButton = NewRegion("Button", nil, frame)
        elseif template == "SearchBoxTemplate" then
            frame.clearButton = NewRegion("Button", nil, frame)
            frame.clearButton:Hide()
            frame.clearButton:SetScript("OnClick", function() frame:SetText("") end)
            frame:SetScript("OnTextChanged", function()
                frame.clearButton:SetShown(frame:GetText() ~= "")
            end)
        end
        frames[#frames + 1] = frame
        if name then _G[name] = frame end
        return frame
    end

    C_AddOns = {
        GetAddOnMetadata = function(addonName, field)
            assert(addonName == "WoWEditor" and field == "Version")
            return "0.2.0"
        end,
    }
    C_Texture = { GetAtlasExists = function() return modelSupported end }
    Enum = {
        SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3, AddOnMessageLockdown = 11, TargetOffline = 12 },
        RegisterAddonMessagePrefixResult = { Success = 0, DuplicatePrefix = 1, InvalidPrefix = 2 },
    }
    C_ChatInfo = {
        RegisterAddonMessagePrefix = function(prefix)
            assert(prefix == "WoWEditor")
            return 0
        end,
        SendAddonMessage = function(prefix, payload, channel, target)
            assert(prefix == "WoWEditor" and channel == "WHISPER" and target == "Aster")
            assert(#payload <= 240, "An outgoing request exceeded the Phase 2 wire budget.")
            local id, command = payload:match("^Q|1|([0-9a-f]+)|(.+)$")
            assert(id and #id == 8, "Malformed outgoing request.")
            messages[#messages + 1] = { id = id, command = command, payload = payload }
            return 0
        end,
    }
    C_Timer = {
        After = function(delay, callback)
            timers[#timers + 1] = { time = clock + delay, callback = callback }
        end,
    }
end

local function Event(event, ...)
    for _, frame in ipairs(frames) do
        if frame.events[event] and frame.scripts.OnEvent then
            frame.scripts.OnEvent(frame, event, ...)
        end
    end
end

local function Advance(duration)
    local untilTime = clock + duration
    while true do
        local nextIndex, nextTime
        for i, timer in ipairs(timers) do
            if timer.time <= untilTime and (not nextTime or timer.time < nextTime) then
                nextIndex, nextTime = i, timer.time
            end
        end
        if not nextIndex then break end
        clock = nextTime
        table.remove(timers, nextIndex).callback()
    end
    clock = untilTime
end

local function LoadAddon(hasModel)
    modelSupported = hasModel
    ResetClient()
    local editor = {}
    for _, file in ipairs(addonFiles) do
        assert(loadfile(addonDir .. "/" .. file))("WoWEditor", editor)
    end
    Event("PLAYER_LOGIN")
    SlashCmdList.WOWEDITOR()
end

local function Reply(request, status, value, version)
    Event("CHAT_MSG_ADDON", "WoWEditor", ("R|1|%s|%s|%s|%s"):format(request.id, status, version or "0.2.0", value),
        "WHISPER", "Aster Rowan-TestRealm")
end

local function LastRequest(command)
    local request = messages[#messages]
    if (not request or request.command ~= command) and (command:match("^NPC_CATALOG|") or command:match("^NPC_SEARCH|")) then
        Advance(0.26)
        request = messages[#messages]
    end
    assert(request, "Expected the addon to send " .. command)
    assert(request.command == command, "Expected " .. command .. ", got " .. request.command)
    return request
end

local function FindWidget(kind, predicate)
    for _, frame in ipairs(frames) do
        if frame.kind == kind and frame:IsVisible() and predicate(frame) then
            return frame
        end
    end
end

local function Button(label)
    return assert(FindWidget("Button", function(frame) return frame.text == label end), "Could not find the " .. label .. " button.")
end

local function Click(frame)
    assert(frame:IsVisible() and frame:IsEnabled(), "Cannot click hidden or disabled " .. frame.text)
    assert(frame.scripts.OnClick, "Missing OnClick for " .. frame.text)(frame, "LeftButton")
end

local function HasText(fragment)
    for _, region in ipairs(regions) do
        if region:IsVisible() and type(region.text) == "string" and region.text:find(fragment, 1, true) then
            return true
        end
    end
    return false
end

local function HasAtlas(atlas)
    for _, region in ipairs(regions) do
        if region.atlas == atlas and region:IsVisible() then return true end
    end
    return false
end

local function Row(fragment)
    for _, region in ipairs(regions) do
        if region.kind == "FontString" and region:IsVisible() and region.owner.kind == "Button"
            and type(region.text) == "string" and region.text:find(fragment, 1, true) then
            return region.owner
        end
    end
    error("No result row contains " .. fragment)
end

local legacyCapabilities = "NPC_SEARCH,NPC_DETAIL,NPC_DISPLAYS,PREVIEW_START,PREVIEW_ADJUST,PREVIEW_CANCEL,SPAWN_SAVE,DELETE_STAGE,DELETE_CONFIRM"
local capabilities = "NPC_CATALOG," .. legacyCapabilities

LoadAddon(true)
Reply(LastRequest("HELLO"), "ERR", "FORBIDDEN")
assert(#messages == 1 and HasText("Forbidden"), "A regular account must stay on diagnostics.")
assert(not HasText("Delete Spawn"))
Click(Button("Test Connection"))
Reply(LastRequest("HELLO"), "ERR", "FORBIDDEN")
assert(#messages == 2 and HasText("Forbidden"), "Manual diagnostics must remain available.")

LoadAddon(true)
Reply(LastRequest("HELLO"), "OK", "HELLO", "0.1.0")
Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "ERR", "UNKNOWN_OPERATION", "0.1.0")
assert(#messages == 2 and HasText("Authorized"), "Phase 1 authorization must survive a missing capability command.")
assert(not HasText("Delete Spawn"))
SlashCmdList.WOWEDITOR()
SlashCmdList.WOWEDITOR()
assert(#messages == 2 and HasText("Authorized"), "Reopening diagnostics must not continually reconnect.")

LoadAddon(true)
Reply(LastRequest("HELLO"), "OK", "HELLO")
SlashCmdList.WOWEDITOR()
Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "ERR", "DISABLED")
assert(#messages == 2 and not WoWEditorFrame:IsVisible(), "A late capability error must not reopen diagnostics.")
SlashCmdList.WOWEDITOR()
assert(#messages == 2 and HasText("Disabled"))

LoadAddon(true)
SlashCmdList.WOWEDITOR()
Reply(LastRequest("HELLO"), "OK", "HELLO")
Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", capabilities)
assert(#messages == 2 and not WoWEditorWorkspace:IsVisible(), "A late connection reply must not reopen a closed editor.")
SlashCmdList.WOWEDITOR()
local failedFirstPage = LastRequest("NPC_CATALOG|0|")
Reply(failedFirstPage, "ERR", "RATE_LIMITED")
SlashCmdList.WOWEDITOR()
SlashCmdList.WOWEDITOR()
Advance(0.26)
local firstPage = LastRequest("NPC_CATALOG|0|")
assert(firstPage.id ~= failedFirstPage.id, "Reopen must recover an unsuccessful initial search.")
Reply(firstPage, "OK", "1|2|101,Raven%2C wild%7Cclaw%25")
assert(WoWEditorWorkspace:IsVisible() and HasText("Raven, wild||claw%"))
assert(HasText("2 creatures") and HasText("Page 1"))
assert(WoWEditorWorkspace.template == "ButtonFrameTemplate" and HasAtlas("spellbook-Page-Left-C60"))
assert(WoWEditorWorkspace.selectedTab == 1 and WoWEditorWorkspace.numTabs == 1)
assert(WoWEditorWorkspaceTab1.template == "PanelTabButtonTemplate" and WoWEditorWorkspaceTab1:GetText() == "Creatures")
assert(WoWEditorWorkspace.scale < 1 and WoWEditorWorkspace.scale > 0.9)
assert(not Button("Previous"):IsEnabled() and Button("Next"):IsEnabled())

local beforeNext = #messages
Click(Button("Next"))
assert(#messages == beforeNext, "A fast page click needs to wait for the search throttle.")
SlashCmdList.WOWEDITOR()
Advance(0.5)
assert(#messages == beforeNext and not WoWEditorWorkspace:IsVisible(), "Queued pages must stay deferred while closed.")
SlashCmdList.WOWEDITOR()
local secondPage = LastRequest("NPC_CATALOG|1|")
Reply(firstPage, "OK", "0|1|999,Stale result")
assert(not HasText("Stale result") and HasText("2 creatures"), "A delayed result must not alter rows or count.")
Reply(secondPage, "OK", "0|2|202,Second page beast")
assert(HasText("Page 2") and HasText("Second page beast") and not Button("Next"):IsEnabled())
local requestsBeforeReopen = #messages
SlashCmdList.WOWEDITOR()
SlashCmdList.WOWEDITOR()
assert(#messages == requestsBeforeReopen and HasText("Page 2") and HasText("2 creatures"))
Click(Button("Previous"))
Reply(LastRequest("NPC_CATALOG|0|"), "OK", "1|2|101,Raven%2C wild%7Cclaw%25")
assert(HasText("Page 1") and not HasText("Second page beast"))

local input = assert(FindWidget("EditBox", function(frame) return frame.template == "SearchBoxTemplate" end))
input:SetText("  Raven,|%  ")
Click(Button("Search"))
Reply(LastRequest("NPC_CATALOG|0|Raven%2C%7C%25"), "OK", "0|1|101,Raven%2C wild%7Cclaw%25")
assert(HasText("1 match") and not HasText("2 creatures"))
local requestsBeforeClear = #messages
Click(input.clearButton)
assert(not input.clearButton:IsShown(), "The native clear button still follows the input text.")
local cleared = LastRequest("NPC_CATALOG|0|")
assert(#messages == requestsBeforeClear + 1)
Reply(cleared, "OK", "1|2|101,Raven%2C wild%7Cclaw%25")
assert(HasText("2 creatures") and HasText("Page 1"))
input:TypeText("R")
input:TypeText("")
input:SetText("")
Advance(0.5)
assert(#messages == requestsBeforeClear + 1, "Typing and re-clearing a blank catalog must not loop.")

input:TypeText("Missing")
Click(Button("Search"))
Reply(LastRequest("NPC_CATALOG|0|Missing"), "OK", "0|0")
assert(HasText("0 matches") and HasText("No templates match"))
input:TypeText("")
local throttledClear = LastRequest("NPC_CATALOG|0|")
Reply(throttledClear, "ERR", "RATE_LIMITED")
SlashCmdList.WOWEDITOR()
SlashCmdList.WOWEDITOR()
Advance(0.26)
local restoredClear = LastRequest("NPC_CATALOG|0|")
assert(restoredClear.id ~= throttledClear.id, "Reopen must retry a throttled blank search.")
Reply(restoredClear, "OK", "1|2|101,Raven%2C wild%7Cclaw%25")

input:SetText("Raven")
Click(Button("Search"))
local filtered = LastRequest("NPC_CATALOG|0|Raven")
input:SetText("")
Reply(filtered, "OK", "0|1|101,Raven")
Reply(LastRequest("NPC_CATALOG|0|"), "OK", "1|2|101,Raven%2C wild%7Cclaw%25")
assert(HasText("2 creatures"), "Clearing during a filtered request must restore the full catalog.")

input:SetText("Broken")
Click(Button("Search"))
Reply(LastRequest("NPC_CATALOG|0|Broken"), "OK", "2|3|101,Bad cursor row")
assert(HasText("invalid response") and not HasText("Bad cursor row") and HasText("2 creatures"))

input:SetText("101")
input.scripts.OnEnterPressed(input)
Reply(LastRequest("NPC_CATALOG|0|101"), "OK", "0|1|101,Raven%2C wild%7Cclaw%25")
assert(HasText("1 match") and not Button("Next"):IsEnabled())

Click(Row("Raven"))
Reply(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven%2C wild%7Cclaw%25|Wind%7CHollow|1|0|14|2")
Reply(LastRequest("NPC_DISPLAYS|101|0"), "OK", "1|77")
assert(HasText("Wind||Hollow") and HasText("Entry  101") and HasText("Template default"))
Click(Button(">"))
assert(HasText("ID 77"))
Click(Button(">"))
Reply(LastRequest("NPC_DISPLAYS|101|1"), "OK", "0|88")
assert(HasText("ID 88") and not Button(">"):IsEnabled())

local model = assert(FindWidget("PlayerModel", function(frame) return frame.display == 88 end))
model.modelFile = 501
model.scripts.OnModelLoaded(model)
local initialRotation = model.rotation
leftMouseDown = true
model.scripts.OnMouseDown(model, "LeftButton")
mouseX = 35
model.scripts.OnUpdate(model, 0.02)
assert(model.rotation ~= initialRotation, "Dragging should rotate the model.")
model.scripts.OnMouseUp(model, "LeftButton")
leftMouseDown = false
assert(not model.scripts.OnUpdate, "Releasing the model must stop rotation updates.")
model.scripts.OnMouseWheel(model, 10)
assert(model.zoom > 0 and model.zoom <= 0.7, "Zoom should be upper-bounded.")
model.scripts.OnMouseWheel(model, -10)
assert(model.zoom == 0, "Zoom should be lower-bounded.")
Click(Button("<"))
Advance(5.1)
assert(HasText("Model preview unavailable") and HasText("Entry  101"))
Click(Button(">"))

Click(Button("Preview NPC"))
local lostStart = LastRequest("PREVIEW_START|101|88")
local startCount = #messages
Advance(5.1)
assert(#messages == startCount and not Button("Search"):IsEnabled())
Click(Button("Preview NPC"))
local retriedStart = LastRequest(lostStart.command)
assert(retriedStart.id ~= lostStart.id)
Reply(lostStart, "OK", "old_preview|1|101|88|1|1|1|0")
Reply(retriedStart, "OK", "preview_1|1|101|88|103.25|200.01|12.75|45.0")
assert(HasText("103.25") and Button("Save"):IsEnabled() and not Button("Delete Spawn"):IsEnabled())
Click(Button("Step  1 yd"))
Click(Button("Raise"))
local move = LastRequest("PREVIEW_ADJUST|preview_1|1|UP|4")
Reply(move, "ERR", "PENDING")
assert(not Button("Save"):IsEnabled(), "Save must remain disabled during a pending move.")
Advance(0.6)
assert(LastRequest(move.command).payload == move.payload, "PENDING must repeat the same correlated request.")
Reply(move, "OK", "preview_1|2|101|88|103.25|200.01|17.75|45.0")
assert(HasText("17.75"))
Click(Button("Turn  15°"))
Click(Button("Turn CW"))
Reply(LastRequest("PREVIEW_ADJUST|preview_1|2|CW|3"), "OK", "preview_1|3|101|88|103.25|200.01|17.75|90.0")
assert(HasText("90.0°"))
Click(Button("Forward"))
local lostMove = LastRequest("PREVIEW_ADJUST|preview_1|3|FWD|4")
local moveCount = #messages
Advance(5.1)
assert(#messages == moveCount and Button("Forward"):IsEnabled())
assert(not Button("Back"):IsEnabled() and not Button("Save"):IsEnabled())
Click(Button("Forward"))
local retriedMove = LastRequest(lostMove.command)
assert(retriedMove.id ~= lostMove.id)
Reply(retriedMove, "OK", "preview_1|4|101|88|103.25|205.01|17.75|90.0")
assert(HasText("205.01"))
Click(Button("Cancel"))
Reply(LastRequest("PREVIEW_CANCEL|preview_1"), "OK", "CANCELED")
assert(HasText("Preview canceled.") and not Button("Save"):IsEnabled())

Click(Button("Preview NPC"))
Reply(LastRequest("PREVIEW_START|101|88"), "OK", "preview_2|1|101|88|103.25|200.01|12.75|45.0")
Click(Button("Save"))
Reply(LastRequest("SPAWN_SAVE|preview_2|1"), "ERR", "DATABASE_ERROR")
assert(HasText("No spawn was saved.") and Button("Right"):IsEnabled() and Button("Cancel"):IsEnabled())
Click(Button("Right"))
Reply(LastRequest("PREVIEW_ADJUST|preview_2|1|RIGHT|4"), "OK", "preview_2|2|101|88|103.25|195.01|12.75|45.0")
Click(Button("Save"))
local save = LastRequest("SPAWN_SAVE|preview_2|2")
assert(not input.clearButton:IsEnabled(), "The native clear button must be disabled throughout Save.")
input:SetText("")
Reply(save, "ERR", "PENDING")
Advance(0.6)
assert(LastRequest(save.command).payload == save.payload)
local spawnID = "18446744073709551614"
local saveRequestCount = #messages
Reply(save, "OK", spawnID)
Advance(0.26)
assert(HasText("Saved spawn " .. spawnID) and #messages == saveRequestCount,
    "Clearing while Save is pending must leave the exact spawn ID visible.")
input:SetText("101")

Click(Button("Preview NPC"))
Reply(LastRequest("PREVIEW_START|101|88"), "OK", "preview_3|1|101|88|103.25|200.01|12.75|45.0")
Click(Button("Save"))
local lostSave = LastRequest("SPAWN_SAVE|preview_3|1")
local lostCount = #messages
Advance(5.1)
assert(#messages == lostCount and HasText("No server reply"), "A silent server must not trigger an automatic write retry.")
assert(not Button("Forward"):IsEnabled() and Button("Save"):IsEnabled())
Click(Button("Save"))
local repeatedSave = LastRequest(lostSave.command)
assert(repeatedSave.id ~= lostSave.id and repeatedSave.command == lostSave.command)
Reply(repeatedSave, "ERR", "SAVED_WITHOUT_LIVE_SPAWN|" .. spawnID)
assert(HasText(spawnID) and HasText("could not be loaded") and not Button("Save"):IsEnabled(),
    "A durable save with failed live registration must report its ID and release the preview.")

local deleteRejections = {
    { "SELECT_PERSISTENT_CREATURE", "Target a permanent creature" },
    { "DELETE_DISTANCE", "Move closer" },
    { "DELETE_MAP", "outdoor map" },
    { "DELETE_COMBAT", "leave combat" },
    { "DELETE_CONDITION", "world condition uses this specific spawn" },
    { "DELETE_PRIVATE", "visible only in a private context" },
    { "DELETE_VEHICLE", "creature is a vehicle" },
    { "DELETE_TRIGGER", "server-managed trigger" },
    { "DELETE_ENCOUNTER", "managed by an encounter" },
    { "DELETE_TRANSPORT", "attached to a transport" },
    { "DELETE_PHASED", "special phase or terrain" },
    { "DELETE_GROUP", "spawn group" },
    { "DELETE_TRACKED", "managed by spawn tracking" },
    { "DELETE_POOL", "respawn pool" },
    { "DELETE_MULTIPLE", "more than one live creature" },
    { "DELETE_FORMATION", "creature formation" },
    { "DELETE_EVENT", "world event" },
    { "DELETE_SPAWN_AI", "SmartAI script uses this specific spawn" },
    { "DELETE_LINKED_RESPAWN", "linked to another object's respawn" },
    { "DELETE_NOT_ALLOWED", "cannot be removed with the editor" },
}
for _, scenario in ipairs(deleteRejections) do
    Click(Button("Delete Spawn"))
    local messagesBeforeReply = #messages
    Reply(LastRequest("DELETE_STAGE"), "ERR", scenario[1])
    assert(HasText(scenario[2]), "Expected a specific explanation for " .. scenario[1])
    assert(#messages == messagesBeforeReply and Button("Delete Spawn"):IsEnabled())
    assert(not FindWidget("Button", function(frame) return frame.text == "Confirm Delete" end))
end

Click(Button("Delete Spawn"))
local stage = LastRequest("DELETE_STAGE")
local messageCount = #messages
Reply(stage, "OK", "delete_1|" .. spawnID .. "|101|0|103.25|200.01|12.75|Raven%7Cclaw")
assert(#messages == messageCount and HasText(spawnID) and HasText("Raven||claw"))
local cancelDelete = assert(FindWidget("Button", function(frame) return frame.text == "Cancel" and frame:IsEnabled() end))
Click(cancelDelete)
assert(#messages == messageCount and HasText("Delete canceled."))

Click(Button("Delete Spawn"))
Reply(LastRequest("DELETE_STAGE"), "OK", "delete_2|" .. spawnID .. "|101|0|103.25|200.01|12.75|Raven%7Cclaw")
Click(Button("Confirm Delete"))
Reply(LastRequest("DELETE_CONFIRM|delete_2"), "OK", spawnID)
assert(HasText("Deleted spawn " .. spawnID))
assert(not FindWidget("Button", function(frame) return frame.text == "Confirm Delete" end))

Click(Button("Delete Spawn"))
Reply(LastRequest("DELETE_STAGE"), "OK", "delete_3|" .. spawnID .. "|101|0|103.25|200.01|12.75|Raven")
Click(Button("Confirm Delete"))
Reply(LastRequest("DELETE_CONFIRM|delete_3"), "ERR", "STALE_DELETE")
assert(HasText("confirmation expired") and not FindWidget("Button", function(frame) return frame.text == "Confirm Delete" end))

Click(Button("Delete Spawn"))
Reply(LastRequest("DELETE_STAGE"), "OK", "delete_protected|" .. spawnID .. "|101|0|103.25|200.01|12.75|Raven")
Click(Button("Confirm Delete"))
Reply(LastRequest("DELETE_CONFIRM|delete_protected"), "ERR", "DELETE_FORMATION")
assert(HasText("creature formation") and Button("Delete Spawn"):IsEnabled())
assert(not FindWidget("Button", function(frame) return frame.text == "Confirm Delete" end))

Click(Button("Delete Spawn"))
Reply(LastRequest("DELETE_STAGE"), "OK", "delete_4|" .. spawnID .. "|101|0|103.25|200.01|12.75|Raven")
Click(Button("Confirm Delete"))
Reply(LastRequest("DELETE_CONFIRM|delete_4"), "ERR", "DELETED_WITH_CLEANUP_ERROR|" .. spawnID)
assert(HasText("Removed spawn " .. spawnID) and HasText("respawn data"))
assert(not FindWidget("Button", function(frame) return frame.text == "Confirm Delete" end))

Click(Button("Search"))
Reply(LastRequest("NPC_CATALOG|0|101"), "ERR", "DISABLED")
assert(not WoWEditorWorkspace:IsVisible() and HasText("Disabled"), "Disabling the module should return to diagnostics.")

LoadAddon(false)
Reply(LastRequest("HELLO"), "OK", "HELLO")
Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", legacyCapabilities)
Reply(LastRequest("NPC_SEARCH|0|"), "OK", "0|101,Raven")
assert(HasText("Page 1") and not HasText("1 creature"), "Legacy catalogs have no total.")
Click(Row("Raven"))
Reply(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven|Hollow|1|0|14|1")
Reply(LastRequest("NPC_DISPLAYS|101|0"), "OK", "0|77")
assert(WoWEditorWorkspace:IsVisible() and HasText("Model preview unavailable") and HasText("Entry  101"))
assert(Button("Preview NPC"):IsEnabled() and not HasAtlas("spellbook-Page-Left-C60"))

print("Passed: Phase 2 negotiation, catalog, model, placement, pending save and staged deletion in the mocked client")
