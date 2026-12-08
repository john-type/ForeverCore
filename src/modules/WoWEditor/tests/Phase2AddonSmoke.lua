local addonDir, mode = ...
assert(addonDir, "Pass the WoWEditor addon directory.")
local addonFiles = {}
local addonVersion
local statTraceSaved
local toc = assert(io.open(addonDir .. "/WoWEditor.toc", "r"))
for line in toc:lines() do
    addonVersion = addonVersion or line:match("^## Version:%s*(%S+)")
    if line:match("^## SavedVariables:") and line:find("WoWEditorStatTrace", 1, true) then statTraceSaved = true end
    local name = line:match("^%s*([^#]+%.lua)%s*$")
    if name then
        addonFiles[#addonFiles + 1] = name
    end
end
toc:close()
assert(#addonFiles > 1, "Test the complete Phase 2 addon from its TOC.")
assert(addonVersion, "The installed addon should identify its version.")
assert(statTraceSaved, "The addon TOC must save the stat trace across reloads.")

local frames, regions, timers, messages
local clock, mouseX, mouseY
local leftMouseDown
local modelSupported
local targetGUID

local function Noop() end

local function AnchorOffset(point, width, height)
    local x = point:find("LEFT", 1, true) and 0 or (point:find("RIGHT", 1, true) and width or width / 2)
    local y = point:find("BOTTOM", 1, true) and 0 or (point:find("TOP", 1, true) and height or height / 2)
    return x, y
end

local function ScreenRect(widget)
    local scale = widget:GetEffectiveScale()
    local width, height = widget:GetWidth() * scale, widget:GetHeight() * scale
    local point, target, relative, x, y = widget:GetPoint()
    if not point then return 0, 0, width, height end
    if type(target) == "number" then
        x, y, target, relative = target, relative, nil, nil
    end
    target = target or widget.owner
    local left, bottom, targetWidth, targetHeight = ScreenRect(target)
    local targetX, targetY = AnchorOffset(relative or point, targetWidth, targetHeight)
    local localX, localY = AnchorOffset(point, width, height)
    return left + targetX - localX + (x or 0) * scale,
        bottom + targetY - localY + (y or 0) * scale, width, height
end

local function NewRegion(kind, name, owner)
    local widget = {
        kind = kind, name = name, owner = owner,
        shown = true, enabled = true, scripts = {}, events = {},
        text = "",
    }
    -- Record window geometry and interaction without rendering the client.
    for _, method in ipairs({
        "SetFrameStrata", "SetClampedToScreen", "SetMovable",
        "RegisterForDrag", "SetUserPlaced",
        "SetJustifyH", "SetJustifyV", "SetVerticalScroll",
        "SetAutoFocus", "SetMaxLetters",
        "SetSpacing", "SetNonSpaceWrap", "SetObeyStepOnDrag", "SetStepsPerPage",
        "SetTextInsets", "HighlightText", "SetNormalTexture", "SetPushedTexture", "SetTexCoord", "GenerateMenu",
    }) do
        widget[method] = Noop
    end
    function widget:SetPoint(...)
        self.points = self.points or {}
        self.points[#self.points + 1] = { ... }
    end
    function widget:ClearAllPoints() self.points = nil end
    function widget:GetPoint(index) return unpack(self.points and self.points[index or 1] or {}) end
    function widget:SetAllPoints(target) self.allPointsTarget = target end
    function widget:SetSize(width, height)
        local changed = self.width ~= width or self.height ~= height
        self.width, self.height = width, height
        if changed and self.scripts.OnSizeChanged then
            self.scripts.OnSizeChanged(self, width, height)
        end
    end
    function widget:SetWidth(width) self:SetSize(width, self.height) end
    function widget:SetHeight(height) self:SetSize(self.width, height) end
    function widget:GetWidth() return self.width or 0 end
    function widget:GetHeight() return self.height or 0 end
    function widget:SetResizable(enabled) self.resizable = enabled end
    function widget:SetResizeBounds(...) self.resizeBounds = { ... } end
    function widget:StartMoving() self.moving = true end
    function widget:StartSizing(edge) self.sizing = edge end
    function widget:StopMovingOrSizing() self.moving, self.sizing = nil, nil end
    function widget:SetID(id) self.id = id end
    function widget:GetID() return self.id end
    function widget:GetName() return self.name end
    function widget:SetTitle(title) self.title = title end
    function widget:GetTitleText() return self.TitleContainer.TitleText end
    function widget:SetTitleOffsets(left, right)
        self.TitleContainer:ClearAllPoints()
        self.TitleContainer:SetPoint("TOPLEFT", self, "TOPLEFT", left, -1)
        self.TitleContainer:SetPoint("TOPRIGHT", self, "TOPRIGHT", right, -1)
    end
    function widget:SetWordWrap(enabled) self.wordWrap = enabled end
    function widget:SetMaxLines(lines) self.maxLines = lines end
    function widget:SetFontObject(font) self.fontObject = font end
    function widget:SetTextColor(...) self.textColor = { ... } end
    function widget:SetFontString(fontString) self.fontString = fontString end
    function widget:SetAlpha(alpha) self.alpha = alpha end
    function widget:SetHighlightTexture(texture, blendMode)
        if type(texture) == "string" then
            local layer = self:CreateTexture()
            layer:SetTexture(texture)
            texture = layer
        end
        self.highlightTexture, self.highlightBlendMode = texture, blendMode
    end
    function widget:GetHighlightTexture() return self.highlightTexture end
    function widget:SetText(text)
        self.text = text
        if self.fontString then self.fontString:SetText(text) end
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
    function widget:GetScale() return self.scale or 1 end
    function widget:GetEffectiveScale()
        return self:GetScale() * (self.owner and self.owner:GetEffectiveScale() or 1)
    end
    function widget:GetLeft()
        local left = ScreenRect(self)
        return left / self:GetEffectiveScale()
    end
    function widget:GetTop()
        local _, bottom, _, height = ScreenRect(self)
        return (bottom + height) / self:GetEffectiveScale()
    end
    function widget:GetRight() return self:GetLeft() + self:GetWidth() end
    function widget:EnableMouseWheel(enabled) self.mouseWheelEnabled = enabled end
    function widget:SetOrientation(orientation) self.orientation = orientation end
    function widget:SetValueStep(step) self.valueStep = step end
    function widget:GetValue() return self.value or 0 end
    function widget:SetValue(value)
        value = math.max(self.minimum or value, math.min(self.maximum or value, value))
        if value ~= self:GetValue() then
            self.value = value
            if self.scripts.OnValueChanged then self.scripts.OnValueChanged(self, value) end
        end
    end
    function widget:SetMinMaxValues(minimum, maximum)
        self.minimum, self.maximum = minimum, maximum
        self:SetValue(self:GetValue())
    end
    function widget:GetMinMaxValues() return self.minimum, self.maximum end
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
    function widget:HasFocus() return self.focused end
    function widget:SetFocus()
        if not self.focused then
            self.focused = true
            if self.scripts.OnEditFocusGained then self.scripts.OnEditFocusGained(self) end
        end
    end
    function widget:ClearFocus()
        if self.focused then
            self.focused = false
            if self.scripts.OnEditFocusLost then self.scripts.OnEditFocusLost(self) end
        end
    end
    function widget:SetAtlas(atlas, useAtlasSize) self.atlas, self.useAtlasSize = atlas, useAtlasSize end
    function widget:SetDesaturated(desaturated) self.desaturated = desaturated end
    function widget:SetVertexColor(...) self.vertexColor = { ... } end
    function widget:SetBlendMode(blendMode) self.blendMode = blendMode end
    function widget:SetTexture(texture) self.texture, self.portraitDisplay = texture, nil end
    function widget:SetColorTexture(...) self.colorTexture = { ... } end
    function widget:AddMaskTexture(mask) self.mask = mask end
    function widget:SetScript(event, handler) self.scripts[event] = handler end
    function widget:EnableMouse(enabled) self.mouseEnabled = enabled end
    function widget:HookScript(event, handler)
        local original = self.scripts[event]
        self.scripts[event] = function(...)
            if original then original(...) end
            handler(...)
        end
    end
    function widget:SetupMenu(initializer) self.menuInitializer = initializer end
    function widget:RegisterEvent(event) self.events[event] = true end
    function widget:SetScrollChild(child) self.scrollChild = child end
    function widget:CreateTexture(regionName, drawLayer, _, sublevel)
        local texture = NewRegion("Texture", regionName, self)
        texture.drawLayer, texture.sublevel = drawLayer, sublevel
        if regionName then _G[regionName] = texture end
        return texture
    end
    function widget:CreateMaskTexture(regionName)
        return NewRegion("MaskTexture", regionName, self)
    end
    function widget:CreateFontString(regionName, _, template)
        local fontString = NewRegion("FontString", regionName, self)
        fontString.fontTemplate = template
        return fontString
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

local function MockTooltip(tooltip)
    function tooltip:SetOwner(owner, anchor)
        self.anchorOwner, self.anchor, self.lines, self.link = owner, anchor, {}, nil
    end
    function tooltip:IsOwned(owner) return self.anchorOwner == owner end
    function tooltip:AddLine(line) self.lines[#self.lines + 1] = line end
    function tooltip:AddDoubleLine(left, right) self:AddLine(left .. "\t" .. right) end
    function tooltip:SetHyperlink(link) self.link = link end
    function tooltip:Hide()
        self.anchorOwner = nil
        self:SetShown(false)
    end
    return tooltip
end

local function ResetClient()
    frames, regions, timers, messages = {}, {}, {}, {}
    clock, mouseX, mouseY = 420.5, 0, 0
    leftMouseDown = false
    targetGUID = nil
    WoWEditorWorkspace = nil
    WoWEditorModelPreview = nil
    WoWEditorTemplateScroll, WoWEditorTemplateScrollBar = nil, nil
    UIParent = NewRegion("Frame", "UIParent")
    UIParent:SetSize(800, 620)
    GameTooltip = MockTooltip(NewRegion("GameTooltip", "GameTooltip", UIParent))
    GameTooltip:Hide()
    GameFontNormalLarge = {}
    UISpecialFrames, SlashCmdList = {}, {}

    SOUNDKIT = { IG_SPELLBOOK_OPEN = 829, IG_SPELLBOOK_CLOSE = 830, IG_CHARACTER_INFO_TAB = 841 }
    PlaySound = Noop
    ButtonFrameTemplate_HidePortrait = Noop
    function PanelTemplates_SetNumTabs(frame, count) frame.numTabs = count end
    function PanelTemplates_SetTab(frame, index) frame.selectedTab = index end
    function GetTime() return clock end
    function GetBuildInfo() return "1.60.1", "71037", "", 16001 end
    function GetCursorPosition() return mouseX, mouseY end
    function IsMouseButtonDown(button) return button == "LeftButton" and leftMouseDown end
    function GetRealmName() return "Test Realm" end
    function GetNormalizedRealmName() return "TestRealm" end
    function UnitExists(unit) return unit == "player" or (unit == "target" and targetGUID ~= nil) end
    function UnitGUID(unit)
        if unit == "target" then return targetGUID end
    end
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
        if kind == "GameTooltip" then
            MockTooltip(frame)
        elseif template == "ButtonFrameTemplate" then
            frame.CloseButton = NewRegion("Button", nil, frame)
            frame.TitleContainer = NewRegion("Frame", nil, frame)
            frame.TitleContainer.TitleText = NewRegion("FontString", nil, frame.TitleContainer)
        elseif template == "InputBoxTemplate" then
            frame.Left, frame.Middle, frame.Right = frame:CreateTexture(), frame:CreateTexture(), frame:CreateTexture()
        elseif template == "SearchBoxTemplate" then
            frame.clearButton = NewRegion("Button", nil, frame)
            frame.clearButton:Hide()
            frame.clearButton:SetScript("OnClick", function() frame:SetText("") end)
            frame:SetScript("OnTextChanged", function()
                frame.clearButton:SetShown(frame:GetText() ~= "")
            end)
        elseif template == "UIPanelScrollBarTemplate" then
            frame.ScrollUpButton = NewRegion("Button", nil, frame)
            frame.ScrollDownButton = NewRegion("Button", nil, frame)
            frame.ScrollUpButton:SetScript("OnClick", function() frame:SetValue(frame:GetValue() - 1) end)
            frame.ScrollDownButton:SetScript("OnClick", function() frame:SetValue(frame:GetValue() + 1) end)
        elseif template == "UISliderTemplate" then
            frame.Thumb = NewRegion("Texture", nil, frame)
        elseif template == "WowStyle1DropdownTemplate" then
            frame.Background = frame:CreateTexture()
            frame.Arrow = frame:CreateTexture()
            frame.Text = frame:CreateFontString()
            frame.SetSelectionText = Noop
        end
        frames[#frames + 1] = frame
        if name then _G[name] = frame end
        return frame
    end

    C_AddOns = {
        GetAddOnMetadata = function(addonName, field)
            assert(addonName == "WoWEditor" and field == "Version")
            return addonVersion
        end,
    }
    C_Texture = { GetAtlasExists = function() return modelSupported end }
    SetPortraitTextureFromCreatureDisplayID = modelSupported and function(texture, display)
        texture.portraitDisplay = display
    end or nil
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

local function TargetCreature(guid)
    targetGUID = guid
    Event("PLAYER_TARGET_CHANGED")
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

local function LoadAddon(hasModel, layout, configure)
    modelSupported = hasModel
    WoWEditorLayout = layout
    ResetClient()
    local editor = {}
    for _, file in ipairs(addonFiles) do
        assert(loadfile(addonDir .. "/" .. file))("WoWEditor", editor)
    end
    if configure then configure(editor) end
    Event("PLAYER_LOGIN")
    SlashCmdList.WOWEDITOR()
end

local function Reply(request, status, value, version)
    Event("CHAT_MSG_ADDON", "WoWEditor", ("R|1|%s|%s|%s|%s"):format(request.id, status, version or "0.2.0", value),
        "WHISPER", "Aster Rowan-TestRealm")
end

local function LastRequest(command)
    local request = messages[#messages]
    if (not request or request.command ~= command) and (command:match("^NPC_CATALOG[_A-Z]*|") or command:match("^NPC_SEARCH|")) then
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

local function IsWithin(widget, parent)
    while widget do
        if widget == parent then return true end
        widget = widget.owner
    end
    return false
end

local function CompanionModel(display)
    return FindWidget("PlayerModel", function(frame)
        return frame.display == display and IsWithin(frame, WoWEditorModelPreview)
    end)
end

local function Button(label)
    return assert(FindWidget("Button", function(frame) return frame.text == label end), "Could not find the " .. label .. " button.")
end

local function Click(frame)
    assert(frame:IsVisible() and frame:IsEnabled(), "Cannot click hidden or disabled " .. frame.text)
    assert(frame.scripts.OnClick, "Missing OnClick for " .. frame.text)(frame, "LeftButton")
end

local function Fire(frame, event, ...)
    assert(frame.scripts[event], "Missing " .. event .. " for " .. frame:GetName())(frame, ...)
end

local function NamedWidget(kind, name)
    return assert(FindWidget(kind, function(frame) return frame:GetName() == name end), "Could not find " .. name)
end

local function EnterExact(field, value)
    assert(field:IsEnabled())
    field:SetFocus()
    field:TypeText(value)
    Fire(field, "OnEnterPressed")
end

local function ExpectNewRequest(after, command, wait)
    if #messages == after then Advance(wait or 0.26) end
    assert(#messages == after + 1, "Expected one newly sent " .. command)
    return LastRequest(command)
end

local function HasText(fragment)
    for _, region in ipairs(regions) do
        if region:IsVisible() and type(region.text) == "string" and region.text:find(fragment, 1, true) then
            return true
        end
    end
    return false
end

local function HasStat(label, value)
    for _, name in ipairs(regions) do
        if name.kind == "FontString" and name:IsVisible() and name.text == label then
            for _, field in ipairs(regions) do
                if field ~= name and field.kind == "FontString" and field.owner == name.owner
                    and field:IsVisible() and field.text == value then
                    return true
                end
            end
        end
    end
    return false
end

local function IsPencil(region)
    return region.kind == "Frame"
        or (region.kind == "FontString" and region.text == "✎")
end

local function CheckPencil(field, title, shown)
    local pencil
    for _, region in ipairs(regions) do
        if region.owner == field.owner and IsPencil(region) then
            assert(not pencil, "Found more than one edit marker for " .. title)
            pencil = region
        end
    end
    assert(pencil and pencil:IsVisible() == shown, "Incorrect edit marker visibility for " .. title)
    local point, label, relativePoint, gap, y = pencil:GetPoint(1)
    assert(point == "LEFT" and label.owner == field.owner and label:GetText() == title
        and relativePoint == "RIGHT" and gap == 6 and y == 0,
        "The edit marker must follow the property label directly.")
    assert(pencil:GetWidth() == 14 and pencil:GetHeight() == 14)
    local color
    if modelSupported then
        assert(pencil.kind == "Frame" and not pencil.mouseEnabled)
        local layers = {}
        for _, region in ipairs(regions) do
            if region.owner == pencil then
                local sublevel = region.sublevel
                assert(region.kind == "Texture" and region.drawLayer == "OVERLAY"
                    and (sublevel == 0 or sublevel == 1) and not layers[sublevel],
                    "The pencil must draw the base and highlight on separate ordered sublevels.")
                assert(region.atlas == "Pencil-Icon" and region.useAtlasSize == false and region.desaturated
                    and region.allPointsTarget == pencil and region:IsVisible() == shown,
                    "Both pencil layers must share one atlas, alignment and visibility.")
                assert(not region.mask and not region.colorTexture, "The native pencil must use the atlas's own transparency.")
                layers[sublevel] = region
            end
        end
        local base, highlight = layers[0], layers[1]
        assert(base and base.blendMode == "BLEND" and highlight and highlight.blendMode == "ADD")
        color = base.vertexColor
        local shine = highlight.vertexColor
        assert(shine and shine[1] == 1 and shine[2] == 0.78 and shine[3] == 0.34 and shine[4] == 0.36)
    else
        assert(pencil.kind == "FontString" and pencil.fontTemplate == "GameFontNormal")
        color = pencil.textColor
    end
    assert(color and color[1] == 181 / 255 and color[2] == 138 / 255 and color[3] == 64 / 255 and color[4] == 1)
end

local function IsPageButton(frame)
    return frame.text == "Previous" or frame.text == "Next"
end

local function HasAtlas(atlas)
    for _, region in ipairs(regions) do
        if region.atlas == atlas and region:IsVisible() then return true end
    end
    return false
end

local function FindRow(fragment)
    for _, region in ipairs(regions) do
        if region.kind == "FontString" and region:IsVisible() and region.owner.kind == "Button"
            and type(region.text) == "string" and region.text:find(fragment, 1, true) then
            return region.owner
        end
    end
end

local function Row(fragment)
    return assert(FindRow(fragment), "No result row contains " .. fragment)
end

local legacyCapabilities = "NPC_SEARCH,NPC_DETAIL,NPC_DISPLAYS,PREVIEW_START,PREVIEW_ADJUST,PREVIEW_CANCEL,SPAWN_SAVE,DELETE_STAGE,DELETE_CONFIRM"
local capabilities = "NPC_CATALOG," .. legacyCapabilities
local scrollingCapabilities = "NPC_CATALOG_SCROLL," .. capabilities
local sliderCapabilities = "PREVIEW_SET," .. scrollingCapabilities
local inspectorCapabilities = "NPC_INSPECT,SPAWN_INSPECT," .. sliderCapabilities
local editableStatCapabilities = "NPC_STATS," .. inspectorCapabilities
local respawnCapabilities = "RSP," .. editableStatCapabilities

local function CatalogName(offset)
    return ("Harbor creature %05d"):format(offset + 1)
end

local function CatalogSlice(offset, total, revision)
    local stop = math.min(offset + 3, total)
    local fields = { stop < total and stop or 0, total, revision }
    for row = offset, stop - 1 do
        fields[#fields + 1] = ("%d,%s"):format(1000 + row, CatalogName(row))
    end
    return table.concat(fields, "|")
end

local function CatalogRequest(request, expectedQuery)
    local offset, revision, query = request.command:match("^NPC_CATALOG_SCROLL|(%d+)|(%d+)|(.*)$")
    assert(offset and query == expectedQuery, "Unexpected catalog request " .. request.command)
    return tonumber(offset), tonumber(revision)
end

local function PumpCatalog(after, total, revision, query)
    local offsets = {}
    while true do
        if #messages == after then Advance(0.26) end
        if #messages == after then break end
        assert(#messages == after + 1, "Only one catalog request may be in flight.")
        local request = messages[after + 1]
        local offset, requestedRevision = CatalogRequest(request, query or "")
        assert(requestedRevision == revision or (offset == 0 and requestedRevision == 0),
            "Non-initial requests must use the catalog's server revision.")
        offsets[#offsets + 1] = offset
        assert(#offsets <= 12, "Catalog continued fetching beyond the viewport and its prefetch window.")
        after = after + 1
        Reply(request, "OK", CatalogSlice(offset, total, revision))
    end
    return offsets
end

local function WheelCatalog(delta)
    assert(WoWEditorTemplateScroll:IsVisible() and WoWEditorTemplateScroll.mouseWheelEnabled)
    WoWEditorTemplateScroll.scripts.OnMouseWheel(WoWEditorTemplateScroll, delta)
end

if mode == "item-fixture" then
    return {
        ResetClient = function()
            modelSupported = true
            ResetClient()
        end,
        AddonFiles = addonFiles,
        Advance = Advance,
        Button = Button,
        Click = Click,
        EnterExact = EnterExact,
        FindWidget = FindWidget,
        Fire = Fire,
        HasText = HasText,
        NamedWidget = NamedWidget,
    }
end

LoadAddon(true)
Reply(LastRequest("HELLO"), "ERR", "FORBIDDEN")
assert(#messages == 1 and HasText("Forbidden"), "A regular account must stay on diagnostics.")
assert(HasText("Addon " .. addonVersion), "Connection diagnostics must reflect the installed addon's TOC version.")
assert(not HasText("Delete Spawn"))
assert(not FindWidget("Button", function(frame) return frame:GetName() == "WoWEditorInspectorGeneral" end))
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
Advance(0.31)
local firstPage = LastRequest("NPC_CATALOG|0|")
assert(firstPage.id ~= failedFirstPage.id, "Reopen must recover an unsuccessful initial search.")
Reply(firstPage, "OK", "1|2|101,Raven%2C wild%7Cclaw%25")
assert(WoWEditorWorkspace:IsVisible() and HasText("Raven, wild||claw%"))
assert(HasText("2 creatures"))
assert(WoWEditorWorkspace.template == "ButtonFrameTemplate" and HasAtlas("spellbook-Page-Left-C60"))
assert(WoWEditorWorkspace.selectedTab == 1 and WoWEditorWorkspace.numTabs == 1)
assert(WoWEditorWorkspaceTab1.template == "PanelTabButtonTemplate" and WoWEditorWorkspaceTab1:GetText() == "Creatures")
assert(WoWEditorWorkspace:GetScale() < 1 and WoWEditorWorkspace:GetLeft() > 0
    and WoWEditorModelPreview:GetRight() * WoWEditorModelPreview:GetEffectiveScale() <= UIParent:GetWidth(),
    "The docked pair must fit on a narrow screen.")
assert(not FindWidget("Button", IsPageButton))

local beforeNext = #messages
SlashCmdList.WOWEDITOR()
Advance(0.5)
assert(#messages == beforeNext and not WoWEditorWorkspace:IsVisible(), "Catalog prefetch must stay deferred while closed.")
SlashCmdList.WOWEDITOR()
local secondPage = LastRequest("NPC_CATALOG|1|")
Reply(firstPage, "OK", "0|1|999,Stale result")
assert(not HasText("Stale result") and HasText("2 creatures"), "A delayed result must not alter rows or count.")
Reply(secondPage, "OK", "0|2|202,Second page beast")
assert(HasText("Second page beast") and HasText("Raven, wild||claw%"))
local requestsBeforeReopen = #messages
SlashCmdList.WOWEDITOR()
SlashCmdList.WOWEDITOR()
assert(#messages == requestsBeforeReopen and HasText("Second page beast") and HasText("2 creatures"))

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
Reply(cleared, "OK", "0|2|101,Raven%2C wild%7Cclaw%25|202,Second page beast")
assert(HasText("2 creatures") and HasText("Second page beast"))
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
Advance(0.31)
local restoredClear = LastRequest("NPC_CATALOG|0|")
assert(restoredClear.id ~= throttledClear.id, "Reopen must retry a throttled blank search.")
Reply(restoredClear, "OK", "0|2|101,Raven%2C wild%7Cclaw%25|202,Second page beast")

input:SetText("Raven")
Click(Button("Search"))
local filtered = LastRequest("NPC_CATALOG|0|Raven")
input:SetText("")
Reply(filtered, "OK", "0|1|101,Raven")
Reply(LastRequest("NPC_CATALOG|0|"), "OK", "0|2|101,Raven%2C wild%7Cclaw%25|202,Second page beast")
assert(HasText("2 creatures"), "Clearing during a filtered request must restore the full catalog.")

input:SetText("Broken")
Click(Button("Search"))
Reply(LastRequest("NPC_CATALOG|0|Broken"), "OK", "2|3|101,Bad cursor row")
assert(HasText("Invalid catalog reply") and not HasText("Bad cursor row"))

LoadAddon(true)
Reply(LastRequest("HELLO"), "OK", "HELLO")
Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", sliderCapabilities)
Reply(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|2|37|101,Raven%2C wild%7Cclaw%25|202,Second page beast")
input = assert(FindWidget("EditBox", function(frame) return frame.template == "SearchBoxTemplate" end))
input:SetText("101")
input.scripts.OnEnterPressed(input)
Reply(LastRequest("NPC_CATALOG_SCROLL|0|0|101"), "OK", "0|1|37|101,Raven%2C wild%7Cclaw%25")
assert(HasText("1 match"))

Click(Row("Raven"))
Reply(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven%2C wild%7Cclaw%25|Wind%7CHollow|1|0|14|2")
Reply(LastRequest("NPC_DISPLAYS|101|0"), "OK", "1|77")
assert(HasText("Wind||Hollow") and HasText("Template default"))
assert(not HasText("Entry 101") and Row("Raven").id:GetText() == "101",
    "Display the entry ID in the catalog row only.")
local portrait = NamedWidget("Button", "WoWEditorCreaturePortrait")
local portraitImage = assert(WoWEditorCreaturePortraitImage)
assert(portrait:GetWidth() == 64 and portrait:GetHeight() == 64 and IsWithin(portraitImage, portrait)
    and portraitImage:IsVisible() and portraitImage.portraitDisplay == 77 and portraitImage.mask
    and portraitImage.mask.texture == "Interface\\CharacterFrame\\TempPortraitAlphaMask",
    "The framed header portrait should use the default eligible creature display.")
Click(Button(">"))
assert(HasText("ID 77"))
Click(Button(">"))
Reply(LastRequest("NPC_DISPLAYS|101|1"), "OK", "0|88")
assert(HasText("ID 88") and not Button(">"):IsEnabled())
assert(portraitImage:IsVisible() and portraitImage.portraitDisplay == 88, "Paging to another appearance should update the portrait.")

local model = assert(CompanionModel(88))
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
assert(HasText("Model preview unavailable"))
assert(portraitImage:IsVisible() and portraitImage.portraitDisplay == 77,
    "A companion model timeout must leave the current still portrait available.")
Click(Button(">"))
Click(Button("Position"))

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
Click(Button("Cancel"))
Reply(LastRequest("PREVIEW_CANCEL|preview_1"), "OK", "CANCELED")
assert(HasText("Preview canceled.") and not Button("Save"):IsEnabled())

Click(Button("Preview NPC"))
Reply(LastRequest("PREVIEW_START|101|88"), "OK", "preview_2|1|101|88|103.25|200.01|12.75|45.0")
Click(Button("Save"))
Reply(LastRequest("SPAWN_SAVE|preview_2|1"), "ERR", "DATABASE_ERROR")
local saveRecoverySlider = NamedWidget("Slider", "WoWEditorPlacementLateral")
assert(HasText("No spawn was saved.") and saveRecoverySlider:IsEnabled() and Button("Cancel"):IsEnabled())
local beforeSaveRecovery = #messages
saveRecoverySlider:SetValue(5)
Reply(ExpectNewRequest(beforeSaveRecovery, "PREVIEW_SET|preview_2|1|50|0|0|0"), "OK", "preview_2|2|101|88|103.25|195.01|12.75|45.0")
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
assert(not saveRecoverySlider:IsEnabled() and Button("Save"):IsEnabled())
Click(Button("Save"))
local repeatedSave = LastRequest(lostSave.command)
assert(repeatedSave.id ~= lostSave.id and repeatedSave.command == lostSave.command)
Reply(repeatedSave, "ERR", "SAVED_WITHOUT_LIVE_SPAWN|" .. spawnID)
assert(HasText(spawnID) and HasText("could not be loaded") and not Button("Save"):IsEnabled(),
    "A durable save with failed live registration must report its ID and release the preview.")

Click(Button("Preview NPC"))
Reply(LastRequest("PREVIEW_START|101|88"), "OK", "recovered|4|101|88|105.25|201.01|13.75|75.0")
local beforeRecovered = #messages
Advance(0.5)
assert(#messages == beforeRecovered and HasText("Preview recovered") and not Button("Save"):IsEnabled(),
    "Recovering an older preview must wait for an explicit reposition before saving.")
assert(not saveRecoverySlider:IsEnabled() and NamedWidget("EditBox", "WoWEditorPlacementLateralValue"):GetText() == "",
    "Unknown offsets must stay unavailable until a recovered preview is reset.")
Click(Button("Reset Position"))
Reply(ExpectNewRequest(beforeRecovered, "PREVIEW_SET|recovered|4|0|0|0|0"), "OK", "recovered|5|101|88|103.25|200.01|12.75|45.0")
assert(Button("Save"):IsEnabled())
Click(Button("Cancel"))
Reply(LastRequest("PREVIEW_CANCEL|recovered"), "OK", "CANCELED")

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
Reply(LastRequest("NPC_CATALOG_SCROLL|0|0|101"), "ERR", "DISABLED")
assert(not WoWEditorWorkspace:IsVisible() and HasText("Disabled"), "Disabling the module should return to diagnostics.")

do
    LoadAddon(true)
    Reply(LastRequest("HELLO"), "OK", "HELLO")
    Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", sliderCapabilities)
    local loading = LastRequest("NPC_CATALOG_SCROLL|0|0|")
    local beforeConnection = #messages
    Click(Button("Connection"))
    assert(WoWEditorFrame:IsVisible() and not WoWEditorWorkspace:IsVisible(), "Diagnostics must open during a catalog fetch.")
    Click(Button("Test Connection"))
    local hello = ExpectNewRequest(beforeConnection, "HELLO")
    Reply(loading, "OK", "0|1|37|599,Abandoned catalog result")
    Reply(hello, "OK", "HELLO")
    local diagnosticsCount = #messages
    Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", sliderCapabilities)
    local newCatalog = ExpectNewRequest(diagnosticsCount, "NPC_CATALOG_SCROLL|0|0|")
    Reply(newCatalog, "OK", "0|1|37|101,Raven")
    assert(newCatalog.id ~= loading.id and not FindRow("Abandoned catalog result"))

    Click(Row("Raven"))
    Reply(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven|Hollow|1|0|14|1")
    Reply(LastRequest("NPC_DISPLAYS|101|0"), "OK", "0|77")
    local defaultModel = assert(CompanionModel(77),
        "The first eligible appearance must load while Template default is selected.")
    defaultModel.modelFile = 501
    defaultModel.scripts.OnModelLoaded(defaultModel)
    assert(defaultModel:IsVisible() and HasText("Template default") and not Button("<"):IsEnabled(),
        "Showing a representative model must keep the unpinned template appearance selected.")
    Click(Button("Position"))
    Click(Button("Preview NPC"))
    Reply(LastRequest("PREVIEW_START|101|0"), "OK", "slider_preview|1|101|77|103.25|200.01|12.75|45.0")

    local lateral = NamedWidget("Slider", "WoWEditorPlacementLateral")
    local forward = NamedWidget("Slider", "WoWEditorPlacementForward")
    local elevation = NamedWidget("Slider", "WoWEditorPlacementElevation")
    local rotation = NamedWidget("Slider", "WoWEditorPlacementRotation")
    local lateralValue = NamedWidget("EditBox", "WoWEditorPlacementLateralValue")
    local forwardValue = NamedWidget("EditBox", "WoWEditorPlacementForwardValue")
    local elevationValue = NamedWidget("EditBox", "WoWEditorPlacementElevationValue")
    local rotationValue = NamedWidget("EditBox", "WoWEditorPlacementRotationValue")
    local initialRanges = {
        { lateral, -50, 50, 0.1 }, { forward, -50, 50, 0.1 }, { elevation, 0, 3, 0.1 }, { rotation, 0, 360, 1 },
    }
    for _, axis in ipairs(initialRanges) do
        local slider, lower, upper, step = unpack(axis)
        local minimum, maximum = slider:GetMinMaxValues()
        assert(slider.template == "UISliderTemplate" and slider.orientation == "HORIZONTAL" and slider:IsEnabled())
        assert(minimum == lower and maximum == upper and slider.valueStep == step)
        assert(slider:GetWidth() > 209 and slider:GetHeight() > 15 and slider.Thumb:GetWidth() > 24,
            "Position should use wider, taller native sliders with larger handles.")
        assert(slider:GetValue() == 0, "A new preview's sliders must start at zero relative to its placement origin.")
    end
    for _, field in ipairs({ lateralValue, forwardValue, elevationValue, rotationValue }) do
        assert(field.fontObject == GameFontNormalLarge and field:GetWidth() > 47 and field:GetHeight() > 19,
            "Exact position inputs should use the large native font and roomier fields.")
        assert(field.Middle:GetHeight() == field:GetHeight() and field.Middle.alpha < 0.35,
            "The native input background should let the parchment show through behind the brown text.")
    end
    local labels = {}
    for _, region in ipairs(regions) do
        if region.kind == "FontString" and region:IsVisible() and IsWithin(region, WoWEditorPositionPanel) then
            labels[region:GetText()] = true
        end
    end
    assert(labels["Left / Right"] and labels["Forward / Back"] and labels.Elevation and labels.Rotation,
        "The Position tab should show the four concise axis labels.")
    assert(not FindWidget("Button", function(frame) return frame:GetName() == "WoWEditorPlacementRange" end),
        "Position should show fixed horizontal sliders without a range selector.")

    local function CheckHorizontalBounds()
        for _, slider in ipairs({ lateral, forward }) do
            local minimum, maximum = slider:GetMinMaxValues()
            assert(minimum == -50 and maximum == 50, "Both horizontal sliders must keep their 50-yard endpoints.")
        end
    end

    local beforeDrag = #messages
    leftMouseDown = true
    Fire(lateral, "OnMouseDown", "LeftButton")
    lateral:SetValue(1.4)
    assert(not Button("Save"):IsEnabled(), "Save must block as soon as the slider departs from its acknowledged position.")
    local interim = ExpectNewRequest(beforeDrag, "PREVIEW_SET|slider_preview|1|14|0|0|0")
    lateral:SetValue(2.0)
    lateral:SetValue(2.3)
    leftMouseDown = false
    Fire(lateral, "OnMouseUp", "LeftButton")
    forwardValue:SetFocus()
    forwardValue:TypeText("-12.5")
    forwardValue:ClearFocus()
    EnterExact(elevationValue, "2.4")
    EnterExact(rotationValue, "270")
    local beforePending = #messages
    CheckHorizontalBounds()
    assert(forward:GetValue() == -12.5 and lateral:GetValue() == 2.3,
        "The visible sliders must retain the latest edits while the previous move is pending.")
    local elevationMinimum, elevationMaximum = elevation:GetMinMaxValues()
    local rotationMinimum, rotationMaximum = rotation:GetMinMaxValues()
    assert(elevationMinimum == 0 and elevationMaximum == 3 and rotationMinimum == 0 and rotationMaximum == 360)
    Advance(0.25)
    assert(#messages == beforePending, "Edits must collect behind the outstanding update.")
    Reply(interim, "ERR", "PENDING")
    Advance(0.2)
    assert(#messages == beforePending + 1 and LastRequest(interim.command).payload == interim.payload,
        "A pending placement update must retain the request ID and the original offsets.")
    assert(not Button("Save"):IsEnabled())
    local beforeThrottled = #messages
    Reply(interim, "ERR", "RATE_LIMITED")
    Advance(0.14)
    assert(#messages == beforeThrottled, "A throttled placement update must wait before retrying.")
    Advance(0.03)
    assert(#messages == beforeThrottled + 1 and LastRequest(interim.command).payload == interim.payload,
        "A throttle retry must also keep the original request ID and offsets.")

    local beforeLatest = #messages
    Reply(interim, "OK", "slider_preview|2|101|77|104.24|199.02|13.50|45.0")
    assert(elevation:GetValue() == 2.4, "A change in world height must keep newer terrain-relative elevation input.")
    local latest = ExpectNewRequest(beforeLatest, "PREVIEW_SET|slider_preview|2|23|-125|24|270")
    assert(not Button("Save"):IsEnabled(), "An intermediate acknowledgment must not enable Save for newer slider intent.")
    Reply(latest, "OK", "slider_preview|3|101|77|96.04|189.55|17.15|315.0")
    assert(HasText("17.15") and HasText("315.0°") and Button("Save"):IsEnabled())
    assert(forward:GetValue() == -12.5, "The slider must preserve the acknowledged offset.")

    local beforeInvalid = #messages
    EnterExact(elevationValue, "10.1")
    EnterExact(elevationValue, "-0.1")
    lateralValue:SetFocus()
    lateralValue:TypeText("-26")
    assert(not Button("Save"):IsEnabled(), "Save must wait while an exact value is being edited.")
    Fire(lateralValue, "OnEscapePressed")
    Advance(0.25)
    assert(#messages == beforeInvalid and tonumber(elevationValue:GetText()) == 2.4 and tonumber(lateralValue:GetText()) == 2.3,
        "Invalid or escaped field edits must keep the acknowledged value without sending a request.")

    leftMouseDown = true
    Fire(forward, "OnMouseDown", "LeftButton")
    forward:SetValue(-12.9)
    local rejected = ExpectNewRequest(beforeInvalid, "PREVIEW_SET|slider_preview|3|23|-129|24|270")
    Reply(rejected, "ERR", "NO_SAFE_POSITION")
    assert(HasText("No suitable position") and not Button("Save"):IsEnabled())
    assert(lateral:GetValue() == 2.3 and forward:GetValue() == -12.5 and elevation:GetValue() == 2.4 and rotation:GetValue() == 270,
        "A rejected position must restore the confirmed offsets even while the mouse still holds the slider.")
    assert(tonumber(forwardValue:GetText()) == -12.5)
    assert(forward.scripts.OnUpdate, "A definitive rejection must leave the active drag usable.")
    leftMouseDown = false
    Fire(forward, "OnMouseUp", "LeftButton")
    assert(Button("Save"):IsEnabled(), "Releasing a rejected drag must allow saving its confirmed position.")
    Advance(0.25)
    assert(#messages == beforeInvalid + 1, "A definitively rejected position must not repeat automatically.")

    local beforeUnsafeDrag = #messages
    leftMouseDown = true
    Fire(forward, "OnMouseDown", "LeftButton")
    forward:SetValue(-13)
    local unsafeDrag = ExpectNewRequest(beforeUnsafeDrag, "PREVIEW_SET|slider_preview|3|23|-130|24|270")
    forward:SetValue(-3)
    forward:SetValue(1.6)
    local beforeOpposite = #messages
    Reply(unsafeDrag, "ERR", "NO_SAFE_POSITION")
    local opposite = ExpectNewRequest(beforeOpposite, "PREVIEW_SET|slider_preview|3|23|16|24|270")
    assert(not Button("Save"):IsEnabled(), "An unsafe target must not unblock Save while its opposite move is pending.")
    Reply(opposite, "OK", "slider_preview|4|101|77|106.01|199.52|12.65|315.0")
    assert(not Button("Save"):IsEnabled(), "Save must wait for the final drag release even after acknowledgment.")
    leftMouseDown = false
    Fire(forward, "OnMouseUp", "LeftButton")
    assert(HasText("12.65") and forward:GetValue() == 1.6 and elevation:GetValue() == 2.4 and Button("Save"):IsEnabled(),
        "Reversing away from an unsafe target must preserve clearance above the lower ground at the accepted destination.")

    local beforeBadRequest = #messages
    EnterExact(lateralValue, "2.5")
    local malformed = ExpectNewRequest(beforeBadRequest, "PREVIEW_SET|slider_preview|4|25|16|24|270")
    Reply(malformed, "ERR", "BAD_REQUEST")
    assert(lateral:GetValue() == 2.3 and Button("Save"):IsEnabled())
    Advance(0.26)
    assert(#messages == beforeBadRequest + 1, "BAD_REQUEST must discard the rejected offsets without retrying them.")

    local beforeTimeout = #messages
    EnterExact(lateralValue, "-2.1")
    local timedOut = ExpectNewRequest(beforeTimeout, "PREVIEW_SET|slider_preview|4|-21|16|24|270")
    leftMouseDown = true
    Fire(lateral, "OnMouseDown", "LeftButton")
    lateral:SetValue(-2.3)
    leftMouseDown = false
    Fire(lateral, "OnUpdate", 0.01)
    assert(not lateral.scripts.OnUpdate, "Releasing off the slider must finish the drag even without OnMouseUp.")
    local beforeRetry = #messages
    Advance(5.7)
    local retried = ExpectNewRequest(beforeRetry, timedOut.command)
    assert(retried.id ~= timedOut.id and not Button("Save"):IsEnabled(),
        "After timeout, replay the same relative update before sending newer input or enabling Save.")
    Reply(timedOut, "OK", "slider_preview|5|101|77|80.0|90.0|10.0|315.0")
    assert(not HasText("80.00"), "A late reply from the first attempt must not override its retry.")
    local beforeAfterRetry = #messages
    Reply(retried, "OK", "slider_preview|5|101|77|102.90|202.63|13.65|315.0")
    local afterRetry = ExpectNewRequest(beforeAfterRetry, "PREVIEW_SET|slider_preview|5|-23|16|24|270")
    Reply(afterRetry, "OK", "slider_preview|6|101|77|102.76|202.77|13.75|315.0")
    assert(HasText("13.75") and elevation:GetValue() == 2.4 and Button("Save"):IsEnabled())

    local beforeReset = #messages
    Click(Button("Reset Position"))
    local reset = ExpectNewRequest(beforeReset, "PREVIEW_SET|slider_preview|6|0|0|0|0")
    Reply(reset, "OK", "slider_preview|7|101|77|103.25|200.01|12.75|45.0")
    for _, axis in ipairs(initialRanges) do assert(axis[1]:GetValue() == 0) end
    CheckHorizontalBounds()
    assert(Button("Save"):IsEnabled() and HasText("103.25"))

    local beforeNoMotion = #messages
    EnterExact(rotationValue, "360")
    local noMotion = ExpectNewRequest(beforeNoMotion, "PREVIEW_SET|slider_preview|7|0|0|0|360")
    Reply(noMotion, "OK", "slider_preview|8|101|77|103.25|200.01|12.75|45.0")
    assert(Button("Save"):IsEnabled() and HasText("103.25") and HasText("45.0°"),
        "A full turn can leave the world position and facing unchanged and still acknowledge the latest revision.")
    Click(Button("Save"))
    Reply(LastRequest("SPAWN_SAVE|slider_preview|8"), "OK", "18446744073709551613")
    assert(HasText("Saved spawn 18446744073709551613") and not Button("Save"):IsEnabled())

    do
        Click(Button("Preview NPC"))
        Reply(LastRequest("PREVIEW_START|101|0"), "OK", "exact_preview|1|101|77|103.25|200.01|12.75|45.0")
        CheckHorizontalBounds()
        local beforeExact = #messages
        EnterExact(lateralValue, "100.1")
        EnterExact(forwardValue, "-100.1")
        Advance(0.26)
        assert(#messages == beforeExact and lateral:GetValue() == 0 and forward:GetValue() == 0,
            "Out-of-bounds exact positions must not create movement requests.")

        EnterExact(lateralValue, "100")
        local maxLateral = ExpectNewRequest(beforeExact, "PREVIEW_SET|exact_preview|1|1000|0|0|0")
        EnterExact(forwardValue, "-100")
        local beforeMaxForward = #messages
        Reply(maxLateral, "OK", "exact_preview|2|101|77|173.96|129.30|12.75|45.0")
        local maxForward = ExpectNewRequest(beforeMaxForward, "PREVIEW_SET|exact_preview|2|1000|-1000|0|0")
        assert(not Button("Save"):IsEnabled())
        Reply(maxForward, "OK", "exact_preview|3|101|77|103.25|58.59|12.75|45.0")
        CheckHorizontalBounds()
        assert(lateral:GetValue() == 50 and forward:GetValue() == -50
            and lateralValue:GetText() == "100.0" and forwardValue:GetText() == "-100.0" and Button("Save"):IsEnabled(),
            "The thumbs should stop at the slider endpoints while the fields keep the full acknowledged offsets.")

        local beforeReturn = #messages
        lateral:SetValue(49.9)
        local returnToRange = ExpectNewRequest(beforeReturn, "PREVIEW_SET|exact_preview|3|499|-1000|0|0")
        Reply(returnToRange, "OK", "exact_preview|4|101|77|67.82|94.02|12.75|45.0")
        assert(lateralValue:GetText() == "49.9" and forwardValue:GetText() == "-100.0" and Button("Save"):IsEnabled(),
            "Dragging one axis back into view must preserve the other axis's exact offset.")
        Click(Button("Cancel"))
        Reply(LastRequest("PREVIEW_CANCEL|exact_preview"), "OK", "CANCELED")
    end

    do
        Click(Button("Preview NPC"))
        Reply(LastRequest("PREVIEW_START|101|0"), "OK", "precision_preview|1|101|77|103.25|200.01|12.75|45.0")
        local mode = NamedWidget("Button", "WoWEditorPlacementMode")
        local beforeMode = #messages
        assert(mode:GetText() == "Precision Buttons" and lateral:IsVisible()
            and mode.template == "UIPanelButtonTemplate" and mode.template == Button("Reset Position").template,
            "The precision switch should share the native button style of Reset Position.")
        Click(mode)
        assert(#messages == beforeMode and mode:GetText() == "Sliders" and not lateral:IsVisible())
        local right = NamedWidget("Button", "WoWEditorNudgeRight")
        local lower = NamedWidget("Button", "WoWEditorNudgeLower")
        assert(not lower:IsEnabled(), "Lower must be disabled at zero terrain-relative elevation.")
        Click(right)
        local nudgeRight = ExpectNewRequest(beforeMode, "PREVIEW_SET|precision_preview|1|1|0|0|0")
        Reply(nudgeRight, "OK", "precision_preview|2|101|77|103.32|199.94|13.05|45.0")

        Click(NamedWidget("Button", "WoWEditorPlacementMoveStep"))
        local beforeLeft = #messages
        Click(NamedWidget("Button", "WoWEditorNudgeLeft"))
        local nudgeLeft = ExpectNewRequest(beforeLeft, "PREVIEW_SET|precision_preview|2|-4|0|0|0")
        Click(NamedWidget("Button", "WoWEditorNudgeForward"))
        Click(NamedWidget("Button", "WoWEditorNudgeRaise"))
        local turnStep = NamedWidget("Button", "WoWEditorPlacementTurnStep")
        Click(turnStep)
        Click(turnStep)
        Click(NamedWidget("Button", "WoWEditorNudgeClockwise"))
        local beforePrecisionAck = #messages
        Click(mode)
        assert(#messages == beforePrecisionAck and lateral:IsVisible() and not Button("Save"):IsEnabled())
        CheckHorizontalBounds()
        assert(lateral:GetValue() == -0.4 and forward:GetValue() == 0.5 and elevation:GetValue() == 0.5 and rotation:GetValue() == 345,
            "Sliders must show the latest precision inputs even while another update is in flight.")
        Reply(nudgeLeft, "OK", "precision_preview|3|101|77|102.97|200.29|12.65|45.0")
        local combinedNudges = ExpectNewRequest(beforePrecisionAck, "PREVIEW_SET|precision_preview|3|-4|5|5|345")
        Reply(combinedNudges, "OK", "precision_preview|4|101|77|103.32|200.65|13.60|30.0")
        assert(Button("Save"):IsEnabled() and HasText("13.60") and HasText("30.0°"))

        Click(mode)
        local beforeLower = #messages
        Click(lower)
        local nudgeLower = ExpectNewRequest(beforeLower, "PREVIEW_SET|precision_preview|4|-4|5|0|345")
        assert(not lower:IsEnabled())
        Click(NamedWidget("Button", "WoWEditorNudgeBack"))
        Click(NamedWidget("Button", "WoWEditorNudgeCounterclockwise"))
        local beforeReverse = #messages
        Reply(nudgeLower, "OK", "precision_preview|5|101|77|103.32|200.65|13.10|30.0")
        local reversedNudges = ExpectNewRequest(beforeReverse, "PREVIEW_SET|precision_preview|5|-4|0|0|0")
        Reply(reversedNudges, "OK", "precision_preview|6|101|77|102.97|200.29|12.65|45.0")
        Click(mode)
        assert(forward:GetValue() == 0 and elevation:GetValue() == 0 and rotation:GetValue() == 0 and Button("Save"):IsEnabled())
        Click(Button("Cancel"))
        Reply(LastRequest("PREVIEW_CANCEL|precision_preview"), "OK", "CANCELED")
    end

    Click(Button("Preview NPC"))
    Reply(LastRequest("PREVIEW_START|101|0"), "OK", "uncertain_slider|1|101|77|103.25|200.01|12.75|45.0")
    local beforeUncertain = #messages
    EnterExact(elevationValue, "0.1")
    local uncertain = ExpectNewRequest(beforeUncertain, "PREVIEW_SET|uncertain_slider|1|0|0|1|0")
    local beforeRecovery = #messages
    Advance(11.5)
    assert(#messages == beforeRecovery + 1 and LastRequest(uncertain.command).id ~= uncertain.id,
        "An unanswered update must stop automatic attempts after its first recovery request.")
    assert(not Button("Save"):IsEnabled() and Button("Cancel"):IsEnabled())
    local beforeManualRecovery = #messages
    Click(Button("Reset Position"))
    local manualRecovery = ExpectNewRequest(beforeManualRecovery, uncertain.command)
    assert(manualRecovery.id ~= uncertain.id and not Button("Save"):IsEnabled())
    local beforeManualReset = #messages
    Reply(manualRecovery, "OK", "uncertain_slider|2|101|77|103.25|200.01|12.85|45.0")
    local manualReset = ExpectNewRequest(beforeManualReset, "PREVIEW_SET|uncertain_slider|2|0|0|0|0")
    Reply(manualReset, "OK", "uncertain_slider|3|101|77|103.25|200.01|12.75|45.0")
    assert(Button("Save"):IsEnabled(), "Reset must recover the original in-flight snapshot before applying its own offsets.")
    Click(Button("Cancel"))
    Reply(LastRequest("PREVIEW_CANCEL|uncertain_slider"), "OK", "CANCELED")
    assert(HasText("Preview canceled.") and not Button("Save"):IsEnabled())

end

do
    LoadAddon(true)
    Reply(LastRequest("HELLO"), "OK", "HELLO")
    local beforeCatalog = #messages
    Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", scrollingCapabilities)
    local catalogTotal, revision, rowCount = 231877, 37, 9
    local initialOffsets = PumpCatalog(beforeCatalog, catalogTotal, revision)
    assert(#initialOffsets * 3 >= rowCount and initialOffsets[1] == 0, "Small wire chunks must still fill the compact catalog.")
    for index, offset in ipairs(initialOffsets) do
        assert(offset == (index - 1) * 3, "Catalog prefetch skipped or reread part of the initial window.")
    end
    assert(initialOffsets[#initialOffsets] + 3 <= 34, "Initial prefetch must stay bounded even for a huge catalog.")
    assert(HasText("231877 creatures") and not HasText("Page 1"))
    assert(not FindWidget("Button", IsPageButton))

    local scrollbar = assert(WoWEditorTemplateScrollBar)
    assert(scrollbar.template == "UIPanelScrollBarTemplate" and scrollbar.orientation == "VERTICAL" and scrollbar:GetValue() == 0)
    local minimum, maximum = scrollbar:GetMinMaxValues()
    assert(minimum == 0 and maximum == catalogTotal - rowCount, "The scrollbar must represent the complete catalog.")
    local firstRows = {}
    for offset = 0, rowCount - 1 do firstRows[Row(CatalogName(offset))] = true end
    assert(not FindRow(CatalogName(rowCount)), "Offscreen rows must stay outside the visible row pool.")

    local beforeWheel = #messages
    WheelCatalog(-1)
    assert(scrollbar:GetValue() == 3 and not FindRow(CatalogName(0)))
    assert(Row(CatalogName(3)) and Row(CatalogName(3 + rowCount - 1)))
    PumpCatalog(beforeWheel, catalogTotal, revision)
    beforeWheel = #messages
    WheelCatalog(1)
    Advance(0.51)
    assert(scrollbar:GetValue() == 0 and Row(CatalogName(0)))
    assert(#messages == beforeWheel, "Scrolling back within the cache must not request the same rows again.")
    assert(not scrollbar.ScrollUpButton:IsEnabled())
    Click(scrollbar.ScrollDownButton)
    assert(scrollbar:GetValue() == 1 and Row(CatalogName(1)))
    Click(scrollbar.ScrollUpButton)
    assert(scrollbar:GetValue() == 0 and not scrollbar.ScrollUpButton:IsEnabled())

    local jump = 15000
    local beforeJump = #messages
    local frameCount = #frames
    scrollbar:SetValue(jump)
    local jumpOffsets = PumpCatalog(beforeJump, catalogTotal, revision)
    assert(jumpOffsets[1] == jump and Row(CatalogName(jump + rowCount - 1)), "Thumb jumps must address the chosen absolute offset.")
    for offset = jump, jump + rowCount - 1 do assert(firstRows[Row(CatalogName(offset))], "The list allocated a new row after jumping.") end
    assert(#frames == frameCount and not FindRow(CatalogName(0)))

    local beforeBackground = #messages
    WheelCatalog(-1)
    Advance(0.26)
    assert(#messages == beforeBackground + 1, "Scrolling must refill the bounded lookahead.")
    local background = messages[#messages]
    local backgroundOffset = CatalogRequest(background, "")
    local visibleOffset = jump + 3
    Click(Row(CatalogName(visibleOffset)))
    assert(#messages == beforeBackground + 1, "Selecting a cached row should queue a foreground read while prefetch is in flight.")
    Reply(background, "OK", CatalogSlice(backgroundOffset, catalogTotal, revision))
    local selectedEntry = 1000 + visibleOffset
    Reply(LastRequest("NPC_DETAIL|" .. selectedEntry), "OK",
        ("%d|%s|Hollow|1|0|14|1"):format(selectedEntry, CatalogName(visibleOffset)))
    Reply(LastRequest("NPC_DISPLAYS|" .. selectedEntry .. "|0"), "OK", "0|77")
    assert(WoWEditorModelPreview.title == CatalogName(visibleOffset), "Foreground details must complete ahead of subsequent prefetch.")
    PumpCatalog(#messages, catalogTotal, revision)

    local beforeEnd = #messages
    scrollbar:SetValue(maximum)
    local endOffsets = PumpCatalog(beforeEnd, catalogTotal, revision)
    assert(endOffsets[1] == catalogTotal - rowCount and Row(CatalogName(catalogTotal - 1)))
    beforeEnd = #messages
    WheelCatalog(-1)
    Advance(0.51)
    assert(#messages == beforeEnd and not scrollbar.ScrollDownButton:IsEnabled(), "The final row must clamp further scrolling.")

    input = assert(FindWidget("EditBox", function(frame) return frame.template == "SearchBoxTemplate" end))
    input:SetText("Wind" .. string.char(127))
    local beforeInvalidQuery = #messages
    Click(Button("Search"))
    assert(#messages == beforeInvalidQuery and HasText("cannot contain control characters"))
    input:SetText("Wind")
    Click(Button("Search"))
    assert(WoWEditorModelPreview.title == "Model Preview", "Clearing the selection must restore the companion title.")
    assert(WoWEditorCreaturePortraitImage:IsVisible() and not WoWEditorCreaturePortraitImage.portraitDisplay
        and WoWEditorCreaturePortraitImage.texture == "Interface\\Icons\\INV_Misc_QuestionMark",
        "Clearing the selection must replace the prior creature's portrait with the placeholder.")
    local filteredFirst = LastRequest("NPC_CATALOG_SCROLL|0|0|Wind")
    Reply(filteredFirst, "OK", CatalogSlice(0, catalogTotal, revision))
    PumpCatalog(#messages, catalogTotal, revision, "Wind")
    local changedOffset = 27000
    scrollbar:SetValue(changedOffset)
    Reply(LastRequest(("NPC_CATALOG_SCROLL|%d|%d|Wind"):format(changedOffset, revision)), "ERR", "CATALOG_CHANGED")
    local revised = LastRequest("NPC_CATALOG_SCROLL|0|0|Wind")
    assert(revised.id ~= filteredFirst.id and not FindRow(CatalogName(changedOffset)))
    local replacementTotal, replacementRevision = 13, 38
    Reply(revised, "OK", CatalogSlice(0, replacementTotal, replacementRevision))
    local revisedOffsets = PumpCatalog(#messages, replacementTotal, replacementRevision, "Wind")
    assert(revisedOffsets[1] == 3 and scrollbar:GetValue() == 0 and HasText("13 matches"))
    assert(Row(CatalogName(rowCount - 1)), "A changed revision must refill the first visible window.")

    input:SetText("Cloud,|%")
    Click(Button("Search"))
    local superseded = LastRequest("NPC_CATALOG_SCROLL|0|0|Cloud%2C%7C%25")
    Click(input.clearButton)
    Reply(superseded, "OK", "0|1|38|700,Obsolete matches")
    assert(not FindRow("Obsolete matches"), "Clearing a search must discard the in-flight filtered result.")
    local restored = LastRequest("NPC_CATALOG_SCROLL|0|0|")
    Reply(restored, "OK", "0|1|38|42,Restored creature")
    Reply(superseded, "OK", "0|1|38|700,Delayed obsolete matches")
    assert(Row("Restored creature") and HasText("1 creature") and not FindRow("Delayed obsolete matches"))
    local beforeRapidClear = #messages
    input:TypeText("R")
    Click(input.clearButton)
    input:TypeText("Ra")
    input:TypeText("")
    Advance(0.76)
    assert(#messages == beforeRapidClear, "Clearing repeatedly within the blank catalog must not start new queries.")

    input:SetText("Malformed")
    Click(Button("Search"))
    Reply(LastRequest("NPC_CATALOG_SCROLL|0|0|Malformed"), "OK", "0|2|38|450,Duplicate first|450,Duplicate second")
    assert(HasText("Invalid catalog reply") and not FindRow("Duplicate first") and not FindRow("Duplicate second"))

    input:SetText("Throttled")
    Click(Button("Search"))
    local firstThrottle = LastRequest("NPC_CATALOG_SCROLL|0|0|Throttled")
    Reply(firstThrottle, "ERR", "RATE_LIMITED")
    local beforeRetry = #messages
    Advance(0.28)
    assert(#messages == beforeRetry, "A server throttle must delay the retry.")
    Advance(0.03)
    local retry = LastRequest(firstThrottle.command)
    assert(#messages == beforeRetry + 1 and retry.id ~= firstThrottle.id)
    Reply(retry, "OK", "0|1|38|567,Retried creature")
    assert(Row("Retried creature") and HasText("1 match"))
end

do
    LoadAddon(true)
    Reply(LastRequest("HELLO"), "OK", "HELLO")
    Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", inspectorCapabilities)
    Reply(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|2|37|101,Raven|202,Harbor Wolf")
    local companion = NamedWidget("Frame", "WoWEditorModelPreview")
    assert(companion.title == "Model Preview", "An empty companion needs its default window title.")
    local leftPoint, leftTarget, _, leftInset = companion.TitleContainer:GetPoint(1)
    local rightPoint, rightTarget, _, rightInset = companion.TitleContainer:GetPoint(2)
    assert(leftPoint == "TOPLEFT" and leftTarget == companion and leftInset == 32
        and rightPoint == "TOPRIGHT" and rightTarget == companion and rightInset == -32
        and companion:GetTitleText().maxLines == 1 and companion:GetTitleText().wordWrap == false,
        "The companion title must fit between its side margins on one line.")
    Click(Row("Raven"))
    Reply(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven|Hollow|1|1|14|1")
    Reply(LastRequest("NPC_DISPLAYS|101|0"), "OK", "0|77")
    assert(HasText("Raven |A:PetJournal-FavoritesIcon:13:13:0:0|a") and companion.title == "Raven",
        "The elite star belongs after the inspector name, with the plain name in the companion title.")

    local general = NamedWidget("Button", "WoWEditorInspectorGeneral")
    local position = NamedWidget("Button", "WoWEditorInspectorPosition")
    local generalPanel = NamedWidget("Frame", "WoWEditorGeneralPanel")
    local positionPanel = assert(WoWEditorPositionPanel)
    local toolbar = NamedWidget("Frame", "WoWEditorCreatureActions")
    assert(general.template == "PanelTopTabButtonTemplate" and position.template == "PanelTopTabButtonTemplate")
    assert(generalPanel:IsVisible() and not positionPanel:IsVisible() and not FindWidget("Button", IsPageButton))
    assert(HasText("Hollow") and CompanionModel(77))
    for _, label in ipairs({ "Combat", "Move", "Other", "Spawn Target" }) do
        assert(not FindWidget("Button", function(frame) return frame.text == label end))
    end

    local labels = { "Preview NPC", "Save", "Cancel", "Delete Spawn" }
    local actions, anchors = {}, {}
    local toolbarPoints, toolbarPointCount = toolbar.points, #toolbar.points
    for index, label in ipairs(labels) do
        actions[index] = Button(label)
        anchors[index] = actions[index].points[1]
    end

    local function CheckToolbar(canPreview, canSave, canCancel, canDelete)
        local enabled = { canPreview, canSave, canCancel, canDelete }
        assert(toolbar:IsVisible() and toolbar.points == toolbarPoints and #toolbar.points == toolbarPointCount)
        for index, label in ipairs(labels) do
            local button = Button(label)
            assert(button == actions[index] and button.owner == toolbar and #button.points == 1
                and button.points[1] == anchors[index] and button:IsEnabled() == enabled[index],
                ("The %s action must stay in the toolbar and follow the current world editing state."):format(label))
        end
    end

    CheckToolbar(true, false, false, true)
    local statsHead = LastRequest("NPC_INSPECT|101|COMBAT|0")
    Reply(statsHead, "OK", "3|101|Context,Unbuffed creature baseline|Spawn level,11 – 12|Level source,Classic table")
    local statsValues = LastRequest("NPC_INSPECT|101|COMBAT|3")
    local statsComplete = #messages
    Reply(statsValues, "OK", "8|101|Power type,Mana|Health,666 – 721|Armor,518|Max mana,0|Health rate,1.0x")
    Advance(0.26)
    assert(#messages == statsComplete, "General needs no further requests once its four values are known.")
    assert(HasStat("Level", "11 – 12") and HasStat("Health", "666 – 721") and HasStat("Mana", "0") and HasStat("Armor", "518"))
    local legacyLevel = FindWidget("EditBox", function(frame) return frame:GetName() == "WoWEditorStatLevel" end)
    assert(not legacyLevel or not legacyLevel:IsEnabled(), "Older servers must retain a read-only General view.")
    assert(not HasText("Unbuffed creature baseline") and not HasText("Classic table") and not HasText("Health rate")
        and not FindWidget("Button", IsPageButton), "General must keep diagnostics and pagination out of sight.")

    local beforeTarget = #messages
    TargetCreature("Creature-0-1-0-1-101-0000000010")
    TargetCreature(nil)
    Click(position)
    assert(positionPanel:IsVisible() and not generalPanel:IsVisible() and not HasStat("Health", "666 – 721"))
    CheckToolbar(true, false, false, true)
    Click(general)
    assert(generalPanel:IsVisible() and HasStat("Health", "666 – 721") and #messages == beforeTarget,
        "Target changes and switching back to cached General stats must not send requests.")

    Click(Button("Preview NPC"))
    Reply(LastRequest("PREVIEW_START|101|0"), "OK", "tab_preview|1|101|77|103.25|200.01|12.75|45.0")
    CheckToolbar(false, true, true, false)
    Click(position)
    CheckToolbar(false, true, true, false)
    local lateral = NamedWidget("Slider", "WoWEditorPlacementLateral")
    local lateralValue = NamedWidget("EditBox", "WoWEditorPlacementLateralValue")
    local minimum, maximum = lateral:GetMinMaxValues()
    assert(lateral:GetValue() == 0 and minimum == -50 and maximum == 50)
    local beforeMove = #messages
    EnterExact(lateralValue, "-1.2")
    local moved = ExpectNewRequest(beforeMove, "PREVIEW_SET|tab_preview|1|-12|0|0|0")
    CheckToolbar(false, false, false, false)
    Click(general)
    assert(#messages == beforeMove + 1 and HasStat("Armor", "518"), "Switching tabs must leave a pending move intact.")
    CheckToolbar(false, false, false, false)
    Reply(moved, "OK", "tab_preview|2|101|77|103.25|201.21|12.75|45.0")
    CheckToolbar(false, true, true, false)
    Click(position)
    minimum, maximum = lateral:GetMinMaxValues()
    assert(lateral:GetValue() == -1.2 and lateralValue:GetText() == "-1.2" and minimum == -50 and maximum == 50)
    local beforeDraft = #messages
    lateralValue:SetFocus()
    lateralValue:TypeText("-1.4")
    assert(not Button("Save"):IsEnabled())
    Click(general)
    local draft = ExpectNewRequest(beforeDraft, "PREVIEW_SET|tab_preview|2|-14|0|0|0")
    Reply(draft, "OK", "tab_preview|3|101|77|103.25|201.41|12.75|45.0")
    Click(position)
    assert(lateralValue:GetText() == "-1.4", "Leaving Position must preserve a valid numerical draft.")
    local precision = NamedWidget("Button", "WoWEditorPlacementMode")
    Click(precision)
    Click(general)
    Click(position)
    assert(precision:GetText() == "Sliders" and not lateral:IsVisible(), "Tab changes must retain precision mode.")
    CheckToolbar(false, true, true, false)
    Click(general)
    Click(Button("Save"))
    Reply(LastRequest("SPAWN_SAVE|tab_preview|3"), "OK", "18446744073709551614")
    CheckToolbar(true, false, false, true)

    local beforeZone = #messages
    Event("ZONE_CHANGED")
    assert(not HasStat("Health", "666 – 721"), "A new zone must clear the previous combat baseline.")
    local refreshed = ExpectNewRequest(beforeZone, "NPC_INSPECT|101|COMBAT|0")
    Reply(refreshed, "OK", "0|101|Spawn level,11|Health,687|Armor,518|Max mana,0")
    assert(HasStat("Health", "687"))

    Event("ZONE_CHANGED")
    local abandoned = LastRequest("NPC_INSPECT|101|COMBAT|0")
    Click(companion.CloseButton)
    assert(not companion:IsVisible() and WoWEditorWorkspace:IsVisible(), "Closing the preview must leave the editor open.")
    local headerImage = assert(WoWEditorCreaturePortraitImage)
    assert(headerImage:IsVisible() and headerImage.portraitDisplay == 77, "Hiding the companion must leave the portrait visible.")
    Click(Row("Harbor Wolf"))
    Reply(LastRequest("NPC_DETAIL|202"), "OK", "202|Harbor Wolf|Coast|1|0|14|1")
    Reply(LastRequest("NPC_DISPLAYS|202|0"), "OK", "0|88")
    local secondStats = LastRequest("NPC_INSPECT|202|COMBAT|0")
    Reply(abandoned, "OK", "0|101|Health,999|Armor,999|Max mana,999|Spawn level,99")
    assert(not HasStat("Health", "999") and not HasStat("Health", "687"))
    Reply(secondStats, "OK", "0|202|Spawn level,14|Health,288|Armor,329|Max power (raw),100")
    assert(HasStat("Level", "14") and HasStat("Health", "288") and HasStat("Mana", "None") and HasStat("Armor", "329"),
        "A different power resource is not presented as mana.")
    assert(not companion:IsVisible() and companion.title == "Harbor Wolf",
        "Changing the creature must update the title without reopening the companion.")
    assert(headerImage:IsVisible() and headerImage.portraitDisplay == 88, "The portrait must update even while the companion is hidden.")
    assert(not HasText("PetJournal-FavoritesIcon"), "Selecting a normal creature must clear the elite star.")
    local beforeReopen = #messages
    local headerPortrait = NamedWidget("Button", "WoWEditorCreaturePortrait")
    local highlight = assert(headerPortrait:GetHighlightTexture(), "The portrait should have a native hover highlight.")
    assert(highlight.texture == "Interface\\Common\\Portrait-Ring-WithBG-Highlight"
        and headerPortrait.highlightBlendMode == "ADD" and highlight.alpha > 0 and highlight.alpha < 0.5,
        "The portrait hover highlight should use the subtle native gold ring.")
    assert(not FindWidget("Button", function(frame) return frame.text == "Model Preview" end),
        "The portrait should be the sole Model Preview control in the main window.")
    Fire(headerPortrait, "OnEnter")
    assert(GameTooltip:IsVisible() and GameTooltip:IsOwned(headerPortrait) and GameTooltip:GetText() == "Show Model Preview",
        "Hovering the portrait should describe opening the hidden companion.")
    Click(headerPortrait)
    assert(companion:IsVisible() and CompanionModel(88), "The portrait should open the companion on the current appearance.")
    assert(GameTooltip:IsVisible() and GameTooltip:GetText() == "Hide Model Preview", "The tooltip should update when the companion opens.")
    Click(headerPortrait)
    assert(not companion:IsVisible() and headerImage:IsVisible() and WoWEditorLayout.model.hidden
        and GameTooltip:GetText() == "Show Model Preview" and #messages == beforeReopen,
        "Clicking again should hide the companion, preserve the portrait, and update the tooltip.")
    Fire(headerPortrait, "OnLeave")
    assert(not GameTooltip:IsVisible(), "Leaving the portrait should dismiss its tooltip.")
    Click(headerPortrait)
    assert(CompanionModel(88))
    assert(not CompanionModel(77) and not WoWEditorLayout.model.hidden and #messages == beforeReopen,
        "Reopening must use the current appearance without refetching the previous creature.")
    SlashCmdList.WOWEDITOR()
    assert(not WoWEditorWorkspace:IsVisible() and not companion:IsVisible(), "Closing the main window must also hide the companion.")
    SlashCmdList.WOWEDITOR()
    assert(WoWEditorWorkspace:IsVisible() and companion:IsVisible() and CompanionModel(88),
        "Reopening the editor must restore a visible companion with the current appearance.")

    local beforeForbidden = #messages
    Event("ZONE_CHANGED")
    Reply(ExpectNewRequest(beforeForbidden, "NPC_INSPECT|202|COMBAT|0"), "ERR", "FORBIDDEN")
    Advance(0.26)
    assert(#messages == beforeForbidden + 1 and not HasStat("Health", "288"), "Permission changes must stop General reads and clear values.")
    assert(HasText("Forbidden") or HasText("permission") or HasText("FORBIDDEN"), "Permission denial must be visible.")
end

do
    LoadAddon(true)
    Reply(LastRequest("HELLO"), "OK", "HELLO")
    Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", editableStatCapabilities)
    Reply(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|3|37|101,Raven|202,Harbor Wolf|589,Defias Pillager")

    local ravenDefaults = "101|12|14|210|280|0|15|180|220"
    local ravenSaved = "101|42|42|5000|5000|0|0|320|320"
    local wolfDefaults = "202|17|17|350|350|-|-|270|270"
    local function SelectTemplate(entry, name, display, defaults)
        Click(Row(name))
        Reply(LastRequest("NPC_DETAIL|" .. entry), "OK", entry .. "|" .. name .. "||1|0|14|1")
        local before = #messages
        Reply(LastRequest("NPC_DISPLAYS|" .. entry .. "|0"), "OK", "0|" .. display)
        Reply(ExpectNewRequest(before, "NPC_STATS|" .. entry .. "|-|-|-|-"), "OK", defaults)
    end

    SelectTemplate(101, "Raven", 77, ravenDefaults)
    local general = NamedWidget("Button", "WoWEditorInspectorGeneral")
    local position = NamedWidget("Button", "WoWEditorInspectorPosition")
    local level = NamedWidget("EditBox", "WoWEditorStatLevel")
    local health = NamedWidget("EditBox", "WoWEditorStatHealth")
    local mana = NamedWidget("EditBox", "WoWEditorStatMana")
    local armor = NamedWidget("EditBox", "WoWEditorStatArmor")
    assert(HasText("210 – 280") and HasText("180 – 220"), "General must show inherited stat ranges.")
    assert(not FindWidget("EditBox", function(frame) return frame:GetName() == "WoWEditorRespawnAmount" end),
        "The older stats capability must not expose unsupported Respawn Time edits.")
    local function CheckStatPencils(levelEdited, healthEdited, manaEdited, armorEdited)
        CheckPencil(level, "Level", levelEdited)
        CheckPencil(health, "Health", healthEdited)
        CheckPencil(mana, "Mana", manaEdited)
        CheckPencil(armor, "Armor", armorEdited)
        assert(not HasText("Custom"), "Edit markers must replace redundant Custom labels.")
    end
    CheckStatPencils(false, false, false, false)
    local function CheckRetainedStats()
        assert(level:GetText() == "42" and health:GetText() == "5000" and mana:GetText() == "0" and armor:GetText() == "320",
            "The selected creature must keep its last saved overrides and current inherited armor.")
        CheckStatPencils(true, true, true, false)
    end
    local function CompleteRetainedRefresh(before)
        Advance(0.26)
        if #messages > before then
            Reply(ExpectNewRequest(before, "NPC_STATS|101|42|5000|0|-"), "OK", ravenSaved)
        end
        CheckRetainedStats()
    end

    local beforeLevel = #messages
    level:SetFocus()
    level:TypeText("42")
    Click(position)
    Reply(ExpectNewRequest(beforeLevel, "NPC_STATS|101|42|-|-|-"), "OK", "101|42|42|670|670|95|95|320|320")
    Click(general)
    assert(level:GetText() == "42" and Button("Preview NPC"):IsEnabled())
    Click(Button("Preview NPC"))
    Reply(LastRequest("PREVIEW_START|101|0"), "OK", "stat_preview|1|101|77|103.25|200.01|12.75|45.0")
    assert(level:GetText() == "42" and Button("Save"):IsEnabled(), "A validated draft must carry into the preview.")

    local beforeInvalid = #messages
    health:SetFocus()
    health:TypeText("0")
    assert(not Button("Save"):IsEnabled(), "An uncommitted stat input must lock Save.")
    Fire(health, "OnEnterPressed")
    Advance(0.26)
    assert(#messages == beforeInvalid and health:GetText() ~= "0" and Button("Save"):IsEnabled(),
        "Zero health must be rejected locally without losing the earlier validated draft.")

    Click(position)
    local lateral = NamedWidget("Slider", "WoWEditorPlacementLateral")
    local beforeMove = #messages
    EnterExact(NamedWidget("EditBox", "WoWEditorPlacementLateralValue"), "2.7")
    local move = ExpectNewRequest(beforeMove, "PREVIEW_SET|stat_preview|1|27|0|0|0")
    Click(general)
    health:SetFocus()
    health:TypeText("5000")
    health:ClearFocus()
    EnterExact(mana, "0")
    EnterExact(armor, "515")
    assert(#messages == beforeMove + 1 and not Button("Save"):IsEnabled(), "Stat edits must queue behind the outstanding pose update.")

    local beforeStats = #messages
    Reply(move, "OK", "stat_preview|2|101|77|105.16|198.10|13.25|45.0")
    local draft = ExpectNewRequest(beforeStats, "NPC_STATS|101|42|5000|0|515")
    assert(not Button("Save"):IsEnabled(), "Settling placement must leave Save blocked until the latest stat draft is validated.")
    Reply(draft, "OK", "101|42|42|5000|5000|0|0|515|515")
    assert(Button("Save"):IsEnabled() and mana:GetText() == "0")
    CheckStatPencils(true, true, true, true)

    local beforeArmorReset = #messages
    Click(NamedWidget("Button", "WoWEditorStatResetArmor"))
    local armorReset = ExpectNewRequest(beforeArmorReset, "NPC_STATS|101|42|5000|0|-")
    assert(not Button("Save"):IsEnabled())
    Reply(armorReset, "OK", ravenSaved)
    CheckStatPencils(true, true, true, false)

    local beforeRejected = #messages
    EnterExact(health, "5001")
    local rejected = ExpectNewRequest(beforeRejected, "NPC_STATS|101|42|5001|0|-")
    assert(not Button("Save"):IsEnabled())
    Reply(rejected, "ERR", "INVALID_HEALTH")
    assert(health:GetText() == "5000" and Button("Save"):IsEnabled(),
        "A server-rejected edit must restore the previous validated health before enabling Save.")
    Click(position)
    assert(lateral:GetValue() == 2.7, "Validating and resetting stat values must preserve the last acknowledged pose.")
    Click(general)

    Click(Button("Save"))
    local save = LastRequest("SPAWN_SAVE|stat_preview|2|42|5000|0|-")
    local beforeSaveTimeout = #messages
    assert(not health:IsVisible() or not health:IsEnabled(), "An outstanding Save must freeze the confirmed stat payload.")
    Event("ZONE_CHANGED")
    Advance(5.1)
    Event("ZONE_CHANGED_NEW_AREA")
    Advance(0.26)
    assert(#messages == beforeSaveTimeout and (not health:IsVisible() or not health:IsEnabled()),
        "Context refresh and editing must wait while a Save result is uncertain.")
    Click(Button("Save"))
    local retriedSave = ExpectNewRequest(beforeSaveTimeout, save.command)
    assert(retriedSave.id ~= save.id, "A manual Save retry must reuse the exact token, pose revision and stat fields.")
    Reply(save, "OK", "18446744073709551611")
    local beforeSaved = #messages
    Reply(retriedSave, "OK", "18446744073709551613")
    Reply(ExpectNewRequest(beforeSaved, "NPC_STATS|101|42|5000|0|-"), "OK", ravenSaved)
    assert(HasText("Saved spawn 18446744073709551613") and not Button("Save"):IsEnabled())
    CheckRetainedStats()
    assert(not Button("Cancel"):IsEnabled(), "A retained combination is no longer an unsaved edit.")

    Click(Row("Raven"))
    Reply(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven||1|0|14|1")
    local beforeSameTemplate = #messages
    Reply(LastRequest("NPC_DISPLAYS|101|0"), "OK", "0|77")
    Advance(0.26)
    assert(#messages == beforeSameTemplate, "Reselecting the same template must not read natural defaults again.")
    CheckRetainedStats()

    Click(Button("Preview NPC"))
    Reply(LastRequest("PREVIEW_START|101|0"), "OK", "repeat_stats|1|101|77|101.25|202.01|12.75|45.0")
    CheckRetainedStats()
    Click(position)
    assert(lateral:GetValue() == 0, "A new preview keeps saved stats and starts at its own placement origin.")
    Click(general)
    Click(Button("Save"))
    local repeatSave = LastRequest("SPAWN_SAVE|repeat_stats|1|42|5000|0|-")
    local beforeRepeated = #messages
    Reply(repeatSave, "ERR", "SAVED_WITHOUT_LIVE_SPAWN|18446744073709551610")
    Advance(0.26)
    assert(#messages == beforeRepeated and HasText("Saved spawn 18446744073709551610"),
        "A repeat save must keep the confirmed draft without querying natural template defaults.")
    CheckRetainedStats()

    local beforeDiscarded = #messages
    EnterExact(armor, "331")
    local discarded = ExpectNewRequest(beforeDiscarded, "NPC_STATS|101|42|5000|0|331")
    local beforeRestore = #messages
    Click(Button("Cancel"))
    Reply(discarded, "OK", "101|42|42|5000|5000|0|0|331|331")
    CompleteRetainedRefresh(beforeRestore)
    assert(not Button("Cancel"):IsEnabled(), "Cancel must discard only changes made after the last successful save.")

    Click(Button("Preview NPC"))
    Reply(LastRequest("PREVIEW_START|101|0"), "OK", "cancel_reset|1|101|77|103.25|200.01|12.75|45.0")
    local beforeResetRaven = #messages
    Click(NamedWidget("Button", "WoWEditorStatsReset"))
    Reply(ExpectNewRequest(beforeResetRaven, "NPC_STATS|101|-|-|-|-"), "OK", ravenDefaults)
    assert(health:GetText() == "210 – 280" and armor:GetText() == "180 – 220", "Reset must still use the natural template values.")
    CheckStatPencils(false, false, false, false)
    Click(Button("Save"))
    Reply(LastRequest("SPAWN_SAVE|cancel_reset|1"), "ERR", "DATABASE_ERROR")
    assert(HasText("No spawn was saved."), "A failed save must leave the previous successful stat combination intact.")
    Click(Button("Cancel"))
    local resetCancel = LastRequest("PREVIEW_CANCEL|cancel_reset")
    local beforeCancelReset = #messages
    Reply(resetCancel, "OK", "CANCELED")
    CompleteRetainedRefresh(beforeCancelReset)

    local beforeArmor = #messages
    EnterExact(armor, "331")
    local abandonedStats = ExpectNewRequest(beforeArmor, "NPC_STATS|101|42|5000|0|331")
    SelectTemplate(202, "Harbor Wolf", 88, wolfDefaults)
    Reply(abandonedStats, "OK", "101|42|42|5000|5000|0|0|331|331")
    assert(health:GetText() == "350" and armor:GetText() == "270", "Selecting another template must start from its own defaults.")
    CheckStatPencils(false, false, false, false)

    local beforeWolf = #messages
    EnterExact(health, "770")
    Reply(ExpectNewRequest(beforeWolf, "NPC_STATS|202|-|770|-|-"), "OK", "202|17|17|770|770|-|-|270|270")
    local beforeReset = #messages
    Click(NamedWidget("Button", "WoWEditorStatsReset"))
    Reply(ExpectNewRequest(beforeReset, "NPC_STATS|202|-|-|-|-"), "OK", wolfDefaults)
    assert(health:GetText() ~= "770", "Reset to Default must discard the custom health value.")

    local beforeUnplaced = #messages
    EnterExact(armor, "333")
    local unplaced = ExpectNewRequest(beforeUnplaced, "NPC_STATS|202|-|-|-|333")
    local beforeDismissed = #messages
    Click(Button("Cancel"))
    local reread = ExpectNewRequest(beforeDismissed, "NPC_STATS|202|-|-|-|-")
    Reply(unplaced, "OK", "202|17|17|350|350|-|-|333|333")
    Reply(reread, "OK", wolfDefaults)
    assert(armor:GetText() ~= "333" and not Button("Cancel"):IsEnabled(),
        "Cancel before placing a preview must dismiss the draft without sending PREVIEW_CANCEL.")

    local beforeCancelDraft = #messages
    EnterExact(armor, "444")
    Reply(ExpectNewRequest(beforeCancelDraft, "NPC_STATS|202|-|-|-|444"), "OK", "202|17|17|350|350|-|-|444|444")
    Click(Button("Preview NPC"))
    Reply(LastRequest("PREVIEW_START|202|0"), "OK", "cancel_stats|1|202|88|103.25|200.01|12.75|45.0")
    Click(Button("Cancel"))
    local cancel = LastRequest("PREVIEW_CANCEL|cancel_stats")
    local beforeCanceled = #messages
    Reply(cancel, "OK", "CANCELED")
    Advance(0.26)
    if #messages > beforeCanceled then
        Reply(LastRequest("NPC_STATS|202|-|-|-|-"), "OK", wolfDefaults)
    end
    assert(armor:GetText() ~= "444", "Cancel must discard active stat overrides.")
    Click(Button("Preview NPC"))
    Reply(LastRequest("PREVIEW_START|202|0"), "OK", "inherited_stats|1|202|88|103.25|200.01|12.75|45.0")
    Click(Button("Save"))
    Reply(LastRequest("SPAWN_SAVE|inherited_stats|1"), "OK", "18446744073709551612")
    SelectTemplate(101, "Raven", 77, ravenDefaults)
    assert(health:GetText() == "210 – 280" and armor:GetText() == "180 – 220", "Returning to a previous template must use defaults after changing selection.")

    SelectTemplate(589, "Defias Pillager", 77, "589|14|15|263|285|710|790|322|340")
    assert(level:GetText() == "14 – 15" and health:GetText() == "263 – 285"
        and mana:GetText() == "710 – 790" and armor:GetText() == "322 – 340",
        "Unfocused inherited fields must display the full Defias Pillager ranges.")

    local traceCommand = assert(SlashCmdList.WESTATTRACE, "The addon must register its opt-in stat trace.")
    assert(SLASH_WESTATTRACE1 == "/westattrace")
    assert(not WoWEditorStatTrace or #WoWEditorStatTrace == 0, "The stat trace must default to off.")
    traceCommand("on")
    local function HasTrace(fragment)
        for _, line in ipairs(WoWEditorStatTrace) do
            if line:find(fragment, 1, true) then return true end
        end
        return false
    end
    assert(HasTrace("trace start addon=" .. addonVersion .. " clientBuild=71037 interface=16001"),
        "Starting a trace must record the installed addon and client build.")

    Click(Button("Preview NPC"))
    Reply(LastRequest("PREVIEW_START|589|0"), "OK", "pillager_stats|1|589|77|103.25|200.01|12.75|45.0")

    local beforePillager = #messages
    health:SetFocus()
    assert(health:GetText() == "263 – 285" and #messages == beforePillager,
        "Focusing a range must keep the display text and send no request.")
    health:ClearFocus()
    assert(health:GetText() == "263 – 285" and #messages == beforePillager,
        "Leaving a focused field without typing must keep inheritance.")
    health:SetFocus()
    health:TypeText("400")
    Fire(health, "OnEnterPressed")
    local pillagerHealth = ExpectNewRequest(beforePillager, "NPC_STATS|589|-|400|-|-")
    mana:SetFocus()
    assert(mana:GetText() == "710 – 790" and #messages == beforePillager + 1,
        "Focusing Mana while Health is checked must keep its range and send no request.")
    mana:TypeText("900")
    Event("CHAT_MSG_ADDON", "WoWEditor", "R|1|f00dd00d|OK|0.2.0|unmatched trace payload", "WHISPER", "Aster Rowan-TestRealm")
    Reply(pillagerHealth, "OK", "589|14|15|400|400|710|790|322|340")
    assert(health:GetText() == "400" and mana:GetText() == "900",
        "A server refresh must retain the accepted Health and leave the typed Mana untouched.")
    assert(HasTrace("inspector focus gained before") and HasTrace("inspector text changed") and HasTrace("inspector commit"),
        "The trace must retain input-event evidence around the edited field.")
    assert(HasTrace("NPC_STATS send id=" .. pillagerHealth.id .. " attempt=1 payload=" .. pillagerHealth.payload)
        and HasTrace("NPC_STATS reply id=" .. pillagerHealth.id)
        and HasTrace("payload=R|1|" .. pillagerHealth.id .. "|OK|0.2.0|589|14|15|400|400|710|790|322|340")
        and HasTrace("NPC_STATS ignore id=" .. pillagerHealth.id .. " reason=id"),
        "The trace must correlate the exact stats request and accepted reply, and identify rejected replies.")
    assert(not HasTrace("PREVIEW_START") and not HasTrace("unmatched trace payload") and not HasTrace("Aster Rowan"),
        "The stat trace must omit unrelated traffic and untrusted reply payloads.")
    traceCommand("off")
    local capturedTraceCount = #WoWEditorStatTrace

    beforePillager = #messages
    mana:ClearFocus()
    Reply(ExpectNewRequest(beforePillager, "NPC_STATS|589|-|400|900|-"), "OK", "589|14|15|400|400|900|900|322|340")
    beforePillager = #messages
    armor:SetFocus()
    armor:ClearFocus()
    assert(armor:GetText() == "322 – 340", "Leaving an untouched edit must restore the inherited range.")
    level:SetFocus()
    level:TypeText("20")
    Fire(level, "OnEscapePressed")
    assert(level:GetText() == "14 – 15" and #messages == beforePillager,
        "Escaping before committing a level must restore the range without sending an override.")

    armor:SetFocus()
    armor:TypeText("450")
    Fire(armor, "OnEnterPressed")
    Reply(ExpectNewRequest(beforePillager, "NPC_STATS|589|-|400|900|450"), "OK", "589|14|15|400|400|900|900|450|450")
    beforePillager = #messages
    level:SetFocus()
    level:TypeText("18")
    Fire(level, "OnEnterPressed")
    Reply(ExpectNewRequest(beforePillager, "NPC_STATS|589|18|400|900|450"), "OK", "589|18|18|400|400|900|900|450|450")
    assert(level:GetText() == "18" and health:GetText() == "400" and mana:GetText() == "900" and armor:GetText() == "450")
    CheckStatPencils(true, true, true, true)

    beforePillager = #messages
    Click(NamedWidget("Button", "WoWEditorStatResetLevel"))
    Reply(ExpectNewRequest(beforePillager, "NPC_STATS|589|-|400|900|450"), "OK", "589|14|15|400|400|900|900|450|450")
    Click(Button("Save"))
    Reply(LastRequest("SPAWN_SAVE|pillager_stats|1|-|400|900|450"), "OK", "906")
    assert(level:GetText() == "14 – 15" and health:GetText() == "400" and mana:GetText() == "900" and armor:GetText() == "450",
        "Saving fixed stats must retain their values and leave a reset Level inherited.")
    CheckStatPencils(false, true, true, true)
    assert(capturedTraceCount > 0 and #WoWEditorStatTrace == capturedTraceCount,
        "Stopping the trace must retain its evidence and ignore later stat edits.")

    traceCommand("on")
    beforePillager = #messages
    health:SetFocus()
    health:TypeText("401")
    Fire(health, "OnEnterPressed")
    Reply(ExpectNewRequest(beforePillager, "NPC_STATS|589|-|401|900|450"), "OK", "malformed stats body")
    assert(health:GetText() == "400" and HasTrace("inspector reply: restoring confirmed draft")
        and HasTrace("inspector redraw next=\"400\"") and not HasTrace("malformed stats body"),
        "The trace must show a rejected reply restoring the visible value without copying the malformed body.")
    traceCommand("off")
    traceCommand("clear")
    assert(#WoWEditorStatTrace == 0, "Clearing the trace must remove its saved evidence.")
end

local function DurationControls(name)
    local amount = NamedWidget("EditBox", "WoWEditor" .. name .. "Amount")
    local units = NamedWidget("DropdownButton", "WoWEditor" .. name .. "Unit")
    assert(units.template == "WowStyle1DropdownTemplate", "Duration units should use the native dropdown.")

    local function UnitOption(name)
        local options, description = {}, {}
        function description:CreateRadio(label, isSelected, onSelected, value)
            local option = { isSelected = isSelected, onSelected = onSelected, value = value }
            options[label] = option
            return option
        end
        units.menuInitializer(units, description)
        return assert(options[name], "Missing duration unit " .. name)
    end

    local function SelectUnit(name)
        assert(units:IsVisible() and units:IsEnabled())
        local option = UnitOption(name)
        option.onSelected(option.value)
    end

    local function CheckDuration(expectedAmount, expectedUnit)
        local option = UnitOption(expectedUnit)
        assert(amount:GetText() == expectedAmount and option.isSelected(option.value),
            "The displayed amount and unit must describe the selected duration.")
    end

    return amount, units, SelectUnit, CheckDuration
end

local function CheckDurationSubtitle(amount, title, expected)
    local subtitle, foundTitle
    for _, region in ipairs(regions) do
        if region.kind == "FontString" and region.owner == amount.owner and region:IsVisible() and region.text ~= ""
            and not IsPencil(region) then
            if region.text == title then
                foundTitle = true
            else
                assert(not subtitle, "Expected at most one subtitle for " .. title)
                subtitle = region.text
            end
        end
    end
    assert(foundTitle, "Missing duration row title " .. title)
    assert(subtitle == expected, "Unexpected subtitle for " .. title .. ": " .. tostring(subtitle))
end

do
    LoadAddon(true)
    Reply(LastRequest("HELLO"), "OK", "HELLO")
    Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", respawnCapabilities)
    Reply(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|1|37|101,Raven")
    Click(Row("Raven"))
    Reply(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven||1|0|14|1")
    Reply(LastRequest("NPC_DISPLAYS|101|0"), "OK", "0|77")
    local defaults = "101|12|14|210|280|0|15|180|220"
    Reply(LastRequest("NPC_STATS|101|-|-|-|-"), "OK", defaults)

    local amount, units, SelectUnit, CheckDuration = DurationControls("Respawn")
    local level = NamedWidget("EditBox", "WoWEditorStatLevel")

    local function Start(token)
        Click(Button("Preview NPC"))
        Reply(LastRequest("PREVIEW_START|101|0"), "OK", token .. "|1|101|77|103.25|200.01|12.75|45.0")
    end

    local function Save(token, suffix, spawnID)
        Click(Button("Save"))
        Reply(LastRequest("SPAWN_SAVE|" .. token .. "|1" .. suffix), "OK", spawnID)
    end

    assert(amount:GetText() == "—" and HasText("Unavailable"), "An older RSP server must not display an invented five-minute baseline.")
    Start("natural_respawn")
    Save("natural_respawn", "", "700")
    assert(amount:GetText() == "—")

    local beforeDuration = #messages
    SelectUnit("Seconds")
    CheckDuration("—", "Seconds")
    EnterExact(amount, "429496729")
    SelectUnit("Days")
    CheckDuration("429496729", "Seconds")
    EnterExact(amount, "300")
    EnterExact(amount, "429496730")
    EnterExact(amount, "2.5")
    Advance(0.26)
    CheckDuration("300", "Seconds")
    assert(#messages == beforeDuration, "Changing respawn time must not re-read or change template stats.")
    Start("equivalent_respawn")
    Save("equivalent_respawn", "|-|-|-|-|300", "701")
    CheckDuration("300", "Seconds")

    local conversions = {
        { "Minutes", "6", "360", "minute_respawn", "702" },
        { "Days", "1", "86400", "day_respawn", "703" },
    }
    for _, conversion in ipairs(conversions) do
        local unit, number, seconds, token, spawnID = unpack(conversion)
        local before = #messages
        SelectUnit(unit)
        EnterExact(amount, number)
        assert(#messages == before, "Respawn edits are a local draft until Save.")
        Start(token)
        Save(token, "|-|-|-|-|" .. seconds, spawnID)
        CheckDuration(number, unit)
    end

    SelectUnit("Hours")
    CheckDuration("1", "Hours")
    local beforeDiscard = #messages
    Click(Button("Cancel"))
    assert(#messages == beforeDiscard and not Button("Cancel"):IsEnabled())
    CheckDuration("1", "Days")

    SelectUnit("Hours")
    EnterExact(amount, "2")
    Start("hour_respawn")
    local beforeInvalid = #messages
    amount:SetFocus()
    amount:TypeText("0")
    assert(not Button("Save"):IsEnabled(), "Save must wait for the respawn edit to finish.")
    Fire(amount, "OnEnterPressed")
    Advance(0.26)
    CheckDuration("2", "Hours")
    assert(#messages == beforeInvalid and Button("Save"):IsEnabled(), "Invalid time must restore the previous draft before Save.")

    Click(Button("Save"))
    local firstSave = LastRequest("SPAWN_SAVE|hour_respawn|1|-|-|-|-|7200")
    local beforeRetry = #messages
    assert(not amount:IsVisible() or not amount:IsEnabled())
    assert(not units:IsVisible() or not units:IsEnabled())
    Advance(5.1)
    assert(#messages == beforeRetry and (not amount:IsVisible() or not amount:IsEnabled()), "A timed-out save must freeze its respawn payload.")
    Click(Button("Save"))
    local retry = ExpectNewRequest(beforeRetry, firstSave.command)
    assert(retry.id ~= firstSave.id)
    Reply(firstSave, "OK", "704")
    Reply(retry, "OK", "705")
    assert(HasText("Saved spawn 705"))
    CheckDuration("2", "Hours")

    local beforeStats = #messages
    EnterExact(level, "42")
    Reply(ExpectNewRequest(beforeStats, "NPC_STATS|101|42|-|-|-"), "OK", "101|42|42|670|670|95|95|320|320")
    Start("stats_respawn")
    Save("stats_respawn", "|42|-|-|-|7200", "706")
    CheckDuration("2", "Hours")
    assert(level:GetText() == "42")

    Start("cancel_respawn")
    SelectUnit("Seconds")
    EnterExact(amount, "20")
    Click(Button("Cancel"))
    Reply(LastRequest("PREVIEW_CANCEL|cancel_respawn"), "OK", "CANCELED")
    CheckDuration("2", "Hours")

    local beforeReset = #messages
    Click(NamedWidget("Button", "WoWEditorRespawnReset"))
    assert(amount:GetText() == "—")
    assert(#messages == beforeReset and level:GetText() == "42", "The respawn reset must preserve other overrides.")
    Start("reset_respawn")
    Save("reset_respawn", "|42|-|-|-", "707")
    assert(amount:GetText() == "—")

    SelectUnit("Seconds")
    EnterExact(amount, "45")
    local beforeResetAll = #messages
    Click(NamedWidget("Button", "WoWEditorStatsReset"))
    Reply(ExpectNewRequest(beforeResetAll, "NPC_STATS|101|-|-|-|-"), "OK", defaults)
    assert(amount:GetText() == "—")
    Start("reset_all_respawn")
    Save("reset_all_respawn", "", "708")
end

do
    local function ReplyNew(request, status, value)
        Reply(request, status, value, "0.2.1")
    end

    LoadAddon(true)
    ReplyNew(LastRequest("HELLO"), "OK", "HELLO")
    ReplyNew(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", "RSP," .. sliderCapabilities)
    ReplyNew(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|4|37|101,Raven|202,Harbor Wolf|303,Coast Crane|404,Marsh Eel")

    local function Select(entry, name)
        Click(Row(name))
        ReplyNew(LastRequest("NPC_DETAIL|" .. entry), "OK", entry .. "|" .. name .. "||1|0|14|1")
        local before = #messages
        ReplyNew(LastRequest("NPC_DISPLAYS|" .. entry .. "|0"), "OK", "0|77")
        return ExpectNewRequest(before, "NPC_RESPAWN|" .. entry)
    end

    local function Start(token, entry)
        entry = entry or 101
        Click(Button("Preview NPC"))
        ReplyNew(LastRequest("PREVIEW_START|" .. entry .. "|0"), "OK", token .. "|1|" .. entry .. "|77|103.25|200.01|12.75|45.0")
    end

    local function ConfirmSpawn(save, spawnID)
        local before = #messages
        ReplyNew(save, "OK", spawnID)
        assert(HasText("Checking Respawn Time"), "A Save receipt alone must not present the locally entered duration as verified.")
        return ExpectNewRequest(before, "SPAWN_RESPAWN|" .. spawnID)
    end

    local uniform = Select(101, "Raven")
    local amount, _, SelectUnit, CheckDuration = DurationControls("Respawn")
    assert(amount:GetText() == "—" and HasText("Reading respawn"), "No default should be displayed while waiting for server data.")
    ReplyNew(uniform, "OK", "101|UNIFORM|125")
    CheckDuration("125", "Seconds")
    assert(not FindWidget("EditBox", function(frame) return frame:GetName() == "WoWEditorCorpseDecayAmount" end),
        "The 0.2.1 Respawn capability must not expose unsupported Corpse Decay edits.")
    CheckDurationSubtitle(amount, "Respawn Time")
    CheckPencil(amount, "Respawn Time", false)
    local beforeTarget = #messages
    TargetCreature("Creature-0-1-0-1-101-0000000010")
    Advance(0.5)
    assert(#messages == beforeTarget, "Targeting a creature must not change the selected respawn context or request more data.")
    CheckDuration("125", "Seconds")

    local obsolete = Select(202, "Harbor Wolf")
    local noSpawns = Select(303, "Coast Crane")
    ReplyNew(obsolete, "OK", "202|UNIFORM|11")
    assert(amount:GetText() == "—", "A stale selection response must not overwrite the new template.")
    ReplyNew(noSpawns, "OK", "303|DEFAULT|900")
    CheckDuration("15", "Minutes")
    CheckDurationSubtitle(amount, "Respawn Time")
    Fire(amount, "OnEnter")
    assert(GameTooltip:IsVisible() and GameTooltip:GetText():find("No existing spawns were found", 1, true),
        "The source of the default respawn time must still be available in the tooltip.")
    Fire(amount, "OnLeave")

    ReplyNew(Select(202, "Harbor Wolf"), "OK", "202|VARIES|900")
    CheckDuration("15", "Minutes")
    CheckDurationSubtitle(amount, "Respawn Time", "Varies by spawn")
    CheckPencil(amount, "Respawn Time", false)
    local beforeReset = #messages
    SelectUnit("Seconds")
    CheckPencil(amount, "Respawn Time", true)
    EnterExact(amount, "900")
    CheckDuration("900", "Seconds")
    CheckPencil(amount, "Respawn Time", false)
    CheckDurationSubtitle(amount, "Respawn Time", "Varies by spawn")
    SelectUnit("Minutes")
    EnterExact(amount, "8")
    CheckPencil(amount, "Respawn Time", true)
    Click(NamedWidget("Button", "WoWEditorRespawnReset"))
    CheckDuration("15", "Minutes")
    CheckPencil(amount, "Respawn Time", false)
    assert(#messages == beforeReset, "Reset must restore the provided creation default without persisting changes.")

    ReplyNew(Select(404, "Marsh Eel"), "ERR", "RESPAWN_UNAVAILABLE")
    assert(amount:GetText() == "—" and HasText("Unavailable"), "Failed reads must leave the starting duration explicitly unavailable.")
    Start("unknown_baseline", 404)
    Click(Button("Save"))
    local defaultRead = ConfirmSpawn(LastRequest("SPAWN_SAVE|unknown_baseline|1"), "799")
    ReplyNew(defaultRead, "OK", "799|404|900")
    CheckDuration("15", "Minutes")
    CheckPencil(amount, "Respawn Time", false)

    local delayed = Select(101, "Raven")
    SelectUnit("Seconds")
    EnterExact(amount, "7")
    ReplyNew(delayed, "OK", "101|UNIFORM|125")
    CheckDuration("7", "Seconds")
    CheckPencil(amount, "Respawn Time", true)
    Click(NamedWidget("Button", "WoWEditorRespawnReset"))
    CheckDuration("125", "Seconds")
    Start("uniform_respawn")
    Click(Button("Save"))
    local inheritedID = "800"
    ReplyNew(ConfirmSpawn(LastRequest("SPAWN_SAVE|uniform_respawn|1|-|-|-|-|125"), inheritedID), "OK", inheritedID .. "|101|125")
    CheckDuration("125", "Seconds")

    amount:SetFocus()
    amount:TypeText("1")
    amount:ClearFocus()
    Start("one_second")
    Click(Button("Save"))
    local oneSave = LastRequest("SPAWN_SAVE|one_second|1|-|-|-|-|1")
    local beforeRetry = #messages
    Advance(5.1)
    assert(#messages == beforeRetry, "Save timeout must not resend a write automatically.")
    Click(Button("Save"))
    local oneRetry = ExpectNewRequest(beforeRetry, oneSave.command)
    assert(oneRetry.id ~= oneSave.id)
    ReplyNew(oneSave, "OK", "801")
    assert(#messages == beforeRetry + 1, "A late write acknowledgment must not trigger a readback for the wrong spawn.")
    local oneID = "18446744073709551614"
    local oneRead = ConfirmSpawn(oneRetry, oneID)
    ReplyNew(oneRead, "OK", oneID .. "|101|1")
    CheckDuration("1", "Seconds")
    CheckPencil(amount, "Respawn Time", true)
    assert(HasText(oneID) and not HasText("Checking Respawn Time"))

    Start("five_seconds")
    CheckDuration("1", "Seconds")
    EnterExact(amount, "5")
    Click(Button("Save"))
    local fiveID = "18446744073709551613"
    local fiveRead = ConfirmSpawn(LastRequest("SPAWN_SAVE|five_seconds|1|-|-|-|-|5"), fiveID)
    ReplyNew(fiveRead, "OK", fiveID .. "|101|5")
    CheckDuration("5", "Seconds")
    assert(HasText(fiveID) and fiveRead.command ~= oneRead.command,
        "Two saves of one template must verify their own, different persistent spawn IDs.")

    local beforeDiscard = #messages
    Click(NamedWidget("Button", "WoWEditorRespawnReset"))
    CheckDuration("125", "Seconds")
    CheckPencil(amount, "Respawn Time", false)
    Click(Button("Cancel"))
    CheckDuration("5", "Seconds")
    CheckPencil(amount, "Respawn Time", true)
    assert(#messages == beforeDiscard, "Reset uses the catalog baseline while Cancel restores the last confirmed spawn duration.")

    Start("wrong_readback")
    EnterExact(amount, "300")
    Click(Button("Save"))
    local wrongRead = ConfirmSpawn(LastRequest("SPAWN_SAVE|wrong_readback|1|-|-|-|-|300"), "802")
    ReplyNew(wrongRead, "OK", oneID .. "|101|1")
    CheckDuration("300", "Seconds")
    assert(HasText("Respawn Time could not be confirmed"), "A different spawn's result must not be accepted as readback.")
    Click(Button("Cancel"))
    CheckDuration("5", "Seconds")
end

do
    local function ReplyCorpse(request, status, value)
        Reply(request, status, value, "0.2.2")
    end

    local function OpenCorpseFixture(respawnStatus, respawnValue, hasModel)
        LoadAddon(hasModel ~= false)
        ReplyCorpse(LastRequest("HELLO"), "OK", "HELLO")
        ReplyCorpse(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", "RSP," .. sliderCapabilities)
        ReplyCorpse(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|1|37|101,Raven")
        Click(Row("Raven"))
        ReplyCorpse(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven||1|0|14|1")
        ReplyCorpse(LastRequest("NPC_DISPLAYS|101|0"), "OK", "0|77")
        ReplyCorpse(LastRequest("NPC_RESPAWN|101"), respawnStatus, respawnValue)
        return LastRequest("NPC_CORPSE|101")
    end

    local function Start(token)
        Click(Button("Preview NPC"))
        ReplyCorpse(LastRequest("PREVIEW_START|101|0"), "OK", token .. "|1|101|77|103.25|200.01|12.75|45.0")
    end

    local function ConfirmSave(save, spawnID, seconds)
        ReplyCorpse(save, "OK", spawnID)
        ReplyCorpse(LastRequest("SPAWN_RESPAWN|" .. spawnID), "OK", spawnID .. "|101|" .. seconds)
        assert(HasText("Saved spawn " .. spawnID))
    end

    local corpseRead = OpenCorpseFixture("OK", "101|UNIFORM|120")
    local respawn, respawnUnits, SelectRespawnUnit, CheckRespawn = DurationControls("Respawn")
    local corpse, corpseUnits, SelectCorpseUnit, CheckCorpse = DurationControls("CorpseDecay")
    assert(not FindWidget("EditBox", function(frame) return frame:GetName() == "WoWEditorAttackSpeed" end),
        "A 0.2.2 server must keep its existing General controls without sending unsupported melee requests.")
    assert(corpse.template == respawn.template and HasText("Corpse Decay Time"))
    for _, dropdown in ipairs({ respawnUnits, corpseUnits }) do
        assert(dropdown:GetHeight() == 24)
        local top, topParent, topAnchor, _, topY = dropdown.Arrow:GetPoint(1)
        local bottom, bottomParent, bottomAnchor, _, bottomY = dropdown.Arrow:GetPoint(2)
        assert(top == "TOPLEFT" and topParent == dropdown and topAnchor == "TOPRIGHT" and topY == -1
            and bottom == "BOTTOMRIGHT" and bottomParent == dropdown and bottomAnchor == "BOTTOMRIGHT" and bottomY == 1,
            "Both arrow corners must stay anchored on the native duration dropdown.")
        local right, arrow, left, gap = dropdown.Text:GetPoint(2)
        assert(right == "RIGHT" and arrow == dropdown.Arrow and left == "LEFT" and gap == -5,
            "Both duration dropdown labels must leave room beside the arrow.")
        local _, leftInset, topInset = dropdown.Background:GetPoint(1)
        local _, rightInset, bottomInset = dropdown.Background:GetPoint(2)
        assert(leftInset == -9 and topInset == 3 and rightInset == 8 and bottomInset == -3)
    end
    assert(HasText("Reading corpse delay") and not corpse:IsEnabled() and not corpseUnits:IsEnabled())
    ReplyCorpse(corpseRead, "OK", "101|60|1")
    CheckRespawn("2", "Minutes")
    CheckCorpse("1", "Minutes")
    CheckDurationSubtitle(corpse, "Corpse Decay Time")
    CheckPencil(corpse, "Corpse Decay Time", false)
    assert(corpse:IsEnabled() and corpseUnits:IsEnabled())

    local beforeDraft = #messages
    SelectRespawnUnit("Seconds")
    SelectCorpseUnit("Seconds")
    EnterExact(respawn, "10")
    EnterExact(corpse, "5")
    assert(#messages == beforeDraft, "Both duration edits must stay local until Save.")
    CheckDurationSubtitle(corpse, "Corpse Decay Time")
    CheckPencil(corpse, "Corpse Decay Time", true)
    Start("fast_corpse")
    Click(Button("Save"))
    ConfirmSave(LastRequest("SPAWN_SAVE|fast_corpse|1|-|-|-|-|10|5"), "800", 10)
    CheckRespawn("10", "Seconds")
    CheckCorpse("5", "Seconds")

    Start("slow_corpse")
    EnterExact(respawn, "5")
    corpse:SetFocus()
    corpse:TypeText("10")
    assert(not Button("Save"):IsEnabled(), "An uncommitted corpse duration must gate Save.")
    corpse:ClearFocus()
    EnterExact(corpse, "0")
    EnterExact(corpse, "16777217")
    CheckCorpse("10", "Seconds")
    Click(Button("Save"))
    local slowSave = LastRequest("SPAWN_SAVE|slow_corpse|1|-|-|-|-|5|10")
    local beforeRetry = #messages
    Advance(5.1)
    assert(#messages == beforeRetry and not corpse:IsEnabled() and not corpseUnits:IsEnabled(),
        "A timed-out Save must still freeze the submitted corpse duration.")
    Click(Button("Save"))
    local slowRetry = ExpectNewRequest(beforeRetry, slowSave.command)
    assert(slowRetry.id ~= slowSave.id)
    ConfirmSave(slowRetry, "801", 5)
    CheckRespawn("5", "Seconds")
    CheckCorpse("10", "Seconds")
    CheckPencil(corpse, "Corpse Decay Time", true)

    Start("cancel_corpse")
    EnterExact(corpse, "11")
    EnterExact(respawn, "6")
    Click(Button("Cancel"))
    ReplyCorpse(LastRequest("PREVIEW_CANCEL|cancel_corpse"), "OK", "CANCELED")
    CheckRespawn("5", "Seconds")
    CheckCorpse("10", "Seconds")
    CheckPencil(corpse, "Corpse Decay Time", true)

    Click(NamedWidget("Button", "WoWEditorCorpseDecayReset"))
    CheckCorpse("1", "Minutes")
    CheckDurationSubtitle(corpse, "Corpse Decay Time")
    CheckPencil(corpse, "Corpse Decay Time", false)
    Start("reset_corpse")
    Click(Button("Save"))
    ConfirmSave(LastRequest("SPAWN_SAVE|reset_corpse|1|-|-|-|-|5"), "802", 5)

    EnterExact(corpse, "1")
    CheckPencil(corpse, "Corpse Decay Time", true)
    Start("explicit_equal")
    Click(Button("Save"))
    local beforeUnsupported = #messages
    ReplyCorpse(LastRequest("SPAWN_SAVE|explicit_equal|1|-|-|-|-|5|60"), "ERR", "CORPSE_UNAVAILABLE")
    assert(#messages == beforeUnsupported and HasText("not accepting Corpse Decay Time overrides") and Button("Cancel"):IsEnabled(),
        "A missing migration must leave the preview available and skip saved-spawn readback.")
    Click(Button("Cancel"))
    ReplyCorpse(LastRequest("PREVIEW_CANCEL|explicit_equal"), "OK", "CANCELED")
    CheckCorpse("1", "Minutes")
    CheckDurationSubtitle(corpse, "Corpse Decay Time")
    CheckPencil(corpse, "Corpse Decay Time", false)

    TargetCreature("Creature-0-1-0-1-101-0000000010")
    Click(Button("Delete Spawn"))
    ReplyCorpse(LastRequest("DELETE_STAGE"), "OK", "delete_slow|801|101|0|103.25|200.01|12.75|Raven")
    Click(Button("Confirm Delete"))
    ReplyCorpse(LastRequest("DELETE_CONFIRM|delete_slow"), "OK", "801")
    assert(HasText("Deleted spawn 801"))

    ReplyCorpse(OpenCorpseFixture("ERR", "RESPAWN_UNAVAILABLE", false), "OK", "101|60|1")
    corpse, _, SelectCorpseUnit, CheckCorpse = DurationControls("CorpseDecay")
    SelectCorpseUnit("Seconds")
    EnterExact(corpse, "5")
    CheckPencil(corpse, "Corpse Decay Time", true)
    CheckDurationSubtitle(corpse, "Corpse Decay Time")
    Start("corpse_only")
    Click(Button("Save"))
    ConfirmSave(LastRequest("SPAWN_SAVE|corpse_only|1|-|-|-|-|-|5"), "804", 300)
    CheckCorpse("5", "Seconds")

    ReplyCorpse(OpenCorpseFixture("OK", "101|UNIFORM|5"), "OK", "101|0|0")
    corpse, corpseUnits, _, CheckCorpse = DurationControls("CorpseDecay")
    CheckCorpse("0", "Seconds")
    CheckDurationSubtitle(corpse, "Corpse Decay Time")
    assert(not corpse:IsEnabled() and not corpseUnits:IsEnabled(),
        "An older schema must show the natural corpse duration without enabling overrides.")
    Start("read_only_corpse")
    Click(Button("Save"))
    ConfirmSave(LastRequest("SPAWN_SAVE|read_only_corpse|1|-|-|-|-|5"), "805", 5)
end

do
    local function ReplyCombat(request, status, value)
        Reply(request, status, value, "0.2.3")
    end

    local function ReplyGeneralReads(before, expected)
        while next(expected) do
            if #messages == before then Advance(0.26) end
            assert(#messages == before + 1, "Expected one outstanding General read.")
            local request = messages[before + 1]
            local value = assert(expected[request.command], "Unexpected General read " .. request.command)
            expected[request.command] = nil
            before = before + 1
            ReplyCombat(request, "OK", value)
        end
        assert(#messages == before, "Unexpected additional General read.")
    end

    local function OpenCombatFixture(editable)
        LoadAddon(true)
        ReplyCombat(LastRequest("HELLO"), "OK", "HELLO")
        ReplyCombat(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", editable and respawnCapabilities or ("RSP," .. sliderCapabilities))
        ReplyCombat(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|1|37|101,Raven")
        Click(Row("Raven"))
        ReplyCombat(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven||1|0|14|1")
        local before = #messages
        ReplyCombat(LastRequest("NPC_DISPLAYS|101|0"), "OK", "0|77")
        local schemaFlag = editable and "1" or "0"
        local reads = {
            ["NPC_RESPAWN|101"] = "101|UNIFORM|125",
            ["NPC_CORPSE|101"] = "101|60|" .. schemaFlag,
            ["NPC_COMBAT_DEFAULTS|101|-|-"] = "101|1250|2800|2500|" .. schemaFlag,
        }
        if editable then reads["NPC_STATS|101|-|-|-|-"] = "101|12|14|210|280|0|15|180|220" end
        ReplyGeneralReads(before, reads)
        return NamedWidget("EditBox", "WoWEditorMeleeDamageMin"), NamedWidget("EditBox", "WoWEditorMeleeDamageMax"),
            NamedWidget("EditBox", "WoWEditorAttackSpeed")
    end

    local function Start(token)
        Click(Button("Preview NPC"))
        ReplyCombat(LastRequest("PREVIEW_START|101|0"), "OK", token .. "|1|101|77|103.25|200.01|12.75|45.0")
    end

    local function Save(token, suffix, spawnID)
        Click(Button("Save"))
        ReplyCombat(LastRequest("SPAWN_SAVE|" .. token .. "|1|" .. suffix), "OK", spawnID)
        ReplyCombat(LastRequest("SPAWN_RESPAWN|" .. spawnID), "OK", spawnID .. "|101|125")
        assert(HasText("Saved spawn " .. spawnID))
    end

    local minimum, maximum, attackSpeed = OpenCombatFixture(true)
    do
        local dash
        for _, region in ipairs(regions) do
            if region.kind == "FontString" and region.owner == minimum.owner and region:GetText() == "–" and region:IsVisible() then
                dash = region
                break
            end
        end
        assert(dash and dash.fontTemplate == "GameFontNormal", "Melee Damage must keep the native en dash between its inputs.")
        local left, leftField, leftEdge, leftX, leftY = dash:GetPoint(1)
        local right, rightField, rightEdge, rightX, rightY = dash:GetPoint(2)
        local minX, minBottom, minWidth, minHeight = ScreenRect(minimum)
        local maxX, maxBottom, maxWidth, maxHeight = ScreenRect(maximum)
        assert(minWidth == maxWidth and minHeight == maxHeight and minBottom == maxBottom
            and math.abs(maxX - (minX + minWidth) - 20 * minimum:GetEffectiveScale()) < 0.001,
            "The melee damage inputs must align and leave their existing 20-pixel gap.")
        assert(left == "LEFT" and leftField == minimum and leftEdge == "RIGHT" and leftX == 0 and leftY == 0
            and right == "RIGHT" and rightField == maximum and rightEdge == "LEFT" and rightX == 0 and rightY == 0,
            "The en dash must span the input gap with balanced horizontal and vertical alignment.")
    end
    local function CheckCombat(expectedMin, expectedMax, expectedSpeed, damageEdited, speedEdited)
        assert(minimum:GetText() == expectedMin and maximum:GetText() == expectedMax and attackSpeed:GetText() == expectedSpeed)
        CheckPencil(minimum, "Melee Damage", damageEdited)
        CheckPencil(attackSpeed, "Attack Speed", speedEdited)
    end

    CheckCombat("12.50", "28", "2.50", false, false)
    Start("weapon_stats")
    local beforeLevel = #messages
    EnterExact(NamedWidget("EditBox", "WoWEditorStatLevel"), "42")
    ReplyGeneralReads(beforeLevel, {
        ["NPC_STATS|101|42|-|-|-"] = "101|42|42|670|670|95|95|320|320",
        ["NPC_COMBAT_DEFAULTS|101|42|-"] = "101|3200|5400|2500|1",
    })
    CheckCombat("32", "54", "2.50", false, false)

    local beforeSpeed = #messages
    EnterExact(attackSpeed, "1.25")
    local obsoleteSpeed = ExpectNewRequest(beforeSpeed, "NPC_COMBAT_DEFAULTS|101|42|1250")
    EnterExact(attackSpeed, "1.237")
    assert(#messages == beforeSpeed + 1, "A later speed edit must wait for the pending defaults read.")
    local beforeExactSpeed = #messages
    ReplyCombat(obsoleteSpeed, "OK", "101|9999|10000|2500|1")
    assert(minimum:GetText() ~= "99.99" and attackSpeed:GetText() == "1.237",
        "An obsolete damage read must not replace values for the newer attack speed.")
    ReplyGeneralReads(beforeExactSpeed, { ["NPC_COMBAT_DEFAULTS|101|42|1237"] = "101|2750|4450|2500|1" })
    CheckCombat("27.50", "44.50", "1.237", false, true)
    local beforeInvalid = #messages
    EnterExact(attackSpeed, "1.2375")
    EnterExact(attackSpeed, "0.099")
    EnterExact(attackSpeed, "60.001")
    EnterExact(minimum, "-1")
    EnterExact(maximum, "100000.01")
    assert(#messages == beforeInvalid and Button("Save"):IsEnabled(), "Invalid inputs must not replace the valid combat settings.")
    CheckCombat("27.50", "44.50", "1.237", false, true)

    EnterExact(minimum, "50")
    CheckCombat("50", "44.50", "1.237", true, true)
    assert(not Button("Save"):IsEnabled(), "Inverted melee damage must block Save while the pair is corrected.")
    EnterExact(maximum, "80.25")
    CheckCombat("50", "80.25", "1.237", true, true)
    assert(#messages == beforeInvalid and Button("Save"):IsEnabled())
    Save("weapon_stats", "42|-|-|-|125|-|5000|8025|1237", "890")
    CheckCombat("50", "80.25", "1.237", true, true)

    Start("cancel_weapon_stats")
    EnterExact(maximum, "81")
    local beforeChangedSpeed = #messages
    EnterExact(attackSpeed, "1.80")
    ReplyGeneralReads(beforeChangedSpeed, { ["NPC_COMBAT_DEFAULTS|101|42|1800"] = "101|3000|5000|2500|1" })
    CheckCombat("50", "81", "1.80", true, true)
    Click(Button("Cancel"))
    local cancel = LastRequest("PREVIEW_CANCEL|cancel_weapon_stats")
    local beforeCancel = #messages
    ReplyCombat(cancel, "OK", "CANCELED")
    Advance(0.26)
    if #messages > beforeCancel then
        ReplyGeneralReads(beforeCancel, { ["NPC_COMBAT_DEFAULTS|101|42|1237"] = "101|2750|4450|2500|1" })
    end
    CheckCombat("50", "80.25", "1.237", true, true)

    Click(NamedWidget("Button", "WoWEditorMeleeDamageReset"))
    CheckCombat("27.50", "44.50", "1.237", false, true)
    local beforeReset = #messages
    Click(NamedWidget("Button", "WoWEditorAttackSpeedReset"))
    ReplyGeneralReads(beforeReset, { ["NPC_COMBAT_DEFAULTS|101|42|-"] = "101|3200|5400|2500|1" })
    CheckCombat("32", "54", "2.50", false, false)
    Start("reset_weapon_stats")
    Save("reset_weapon_stats", "42|-|-|-|125", "891")

    EnterExact(minimum, "40")
    local beforeResetAllSpeed = #messages
    EnterExact(attackSpeed, "1.50")
    ReplyGeneralReads(beforeResetAllSpeed, { ["NPC_COMBAT_DEFAULTS|101|42|1500"] = "101|3000|4500|2500|1" })
    CheckCombat("40", "54", "1.50", true, true)
    local beforeResetAll = #messages
    Click(Button("Reset to Default"))
    ReplyGeneralReads(beforeResetAll, {
        ["NPC_STATS|101|-|-|-|-"] = "101|12|14|210|280|0|15|180|220",
        ["NPC_COMBAT_DEFAULTS|101|-|-"] = "101|1250|2800|2500|1",
    })
    CheckCombat("12.50", "28", "2.50", false, false)

    minimum, maximum, attackSpeed = OpenCombatFixture(false)
    CheckCombat("12.50", "28", "2.50", false, false)
    assert(not minimum:IsEnabled() and not maximum:IsEnabled() and not attackSpeed:IsEnabled(),
        "Missing melee migration must keep natural combat values readable without allowing overrides.")
    Start("read_only_weapon_stats")
    Save("read_only_weapon_stats", "-|-|-|-|125", "892")
end

do
    local function ReplyRange(request, status, value)
        Reply(request, status, value, "0.2.6")
    end

    local function CompleteRangeReads(before, expected)
        while next(expected) do
            if #messages == before then Advance(0.26) end
            assert(#messages == before + 1, "Expected one outstanding range read.")
            local request = messages[before + 1]
            local value = assert(expected[request.command], "Unexpected range read " .. request.command)
            expected[request.command] = nil
            before = before + 1
            ReplyRange(request, "OK", value)
        end
        assert(#messages == before, "Unexpected additional range read.")
    end

    LoadAddon(true)
    ReplyRange(LastRequest("HELLO"), "OK", "HELLO")
    local beforeCapabilities = #messages
    ReplyRange(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", respawnCapabilities)
    CompleteRangeReads(beforeCapabilities, {
        GET_NAME_CAPABILITIES = "SPAWN_NAME",
        GET_STAT_RANGE_CAPABILITIES = "NPC_STATS_RANGE,NPC_COMBAT_RANGE,STAT_RANGES",
        ["NPC_CATALOG_SCROLL|0|0|"] = "0|1|37|589,Defias Pillager",
    })

    Click(Row("Defias Pillager"))
    ReplyRange(LastRequest("NPC_DETAIL|589"), "OK", "589|Defias Pillager||7|0|14|1")
    local beforeSelection = #messages
    ReplyRange(LastRequest("NPC_DISPLAYS|589|0"), "OK", "0|77")
    local inheritedStats = "589|14|15|263|285|710|790|322|340"
    local inheritedCombat = "589|14|15|14|1250|2800|2500|1|1"
    CompleteRangeReads(beforeSelection, {
        ["NPC_STATS_RANGE|589|-|-|-|-"] = inheritedStats,
        ["NPC_COMBAT_RANGE|589|-|-|-"] = inheritedCombat,
        ["NPC_RESPAWN|589"] = "589|UNIFORM|125",
        ["NPC_CORPSE|589"] = "589|60|1",
    })

    local function RangeFields(stat, low, high)
        local minimum = NamedWidget("EditBox", "WoWEditorStat" .. stat .. "Min")
        local maximum = NamedWidget("EditBox", "WoWEditorStat" .. stat .. "Max")
        local beforeFocus = #messages
        minimum:SetFocus()
        assert(minimum:GetText() == low and maximum:GetText() == high and #messages == beforeFocus,
            stat .. " must keep both exact endpoints visible on focus without sending a request.")
        minimum:ClearFocus()
        return minimum, maximum
    end

    local levelMin, levelMax = RangeFields("Level", "14", "15")
    local healthMin, healthMax = RangeFields("Health", "263", "285")
    RangeFields("Mana", "710", "790")
    RangeFields("Armor", "322", "340")
    assert(not FindWidget("EditBox", function(frame) return frame:GetName() == "WoWEditorStatHealth" end),
        "A range-enabled server must replace the single inherited-range EditBox.")

    local combatSample = NamedWidget("DropdownButton", "WoWEditorMeleeSampleLevel")
    local sampleChoices = {}
    combatSample.menuInitializer(combatSample, {
        CreateRadio = function(_, label, selected, choose, value)
            sampleChoices[label] = { selected = selected, choose = choose, value = value }
            return sampleChoices[label]
        end,
    })
    assert(sampleChoices["Level 14"].selected(sampleChoices["Level 14"].value))
    local level15 = assert(sampleChoices["Level 15"], "Melee sampling must expose valid levels within the inherited range.")
    local beforeSample = #messages
    level15.choose(level15.value)
    ReplyRange(ExpectNewRequest(beforeSample, "NPC_COMBAT_RANGE|589|-|-|15"), "OK", "589|14|15|15|1400|3100|2500|1|1")
    local meleeMin = NamedWidget("EditBox", "WoWEditorMeleeDamageMin")
    local meleeMax = NamedWidget("EditBox", "WoWEditorMeleeDamageMax")
    assert(meleeMin:GetText() == "14" and meleeMax:GetText() == "31",
        "Inherited melee hit bounds must come from one sampled level.")

    Click(NamedWidget("Button", "WoWEditorCreatureNameHeading"))
    EnterExact(NamedWidget("EditBox", "WoWEditorCreatureNameEdit"), "Westfall Channeler")
    Click(Button("Preview NPC"))
    local beforeContext = #messages
    ReplyRange(LastRequest("PREVIEW_START|589|0|Westfall Channeler"), "OK", "pillager_ranges|1|589|77|103.25|200.01|12.75|45.0")
    local context = "|pillager_ranges|1"
    CompleteRangeReads(beforeContext, {
        ["NPC_STATS_RANGE|589|-|-|-|-" .. context] = inheritedStats,
        ["NPC_COMBAT_RANGE|589|-|-|15" .. context] = "589|14|15|15|1400|3100|2500|1|1",
    })

    local beforeHealth = #messages
    EnterExact(healthMin, "250")
    ReplyRange(ExpectNewRequest(beforeHealth, "NPC_STATS_RANGE|589|-|250~-|-|-" .. context), "OK", "589|14|15|250|285|710|790|322|340")
    assert(healthMin:GetText() == "250" and healthMax:GetText() == "285" and Button("Save"):IsEnabled(),
        "Overriding only minimum Health must preserve the inherited upper endpoint.")
    CheckPencil(healthMin, "Health", true)
    beforeHealth = #messages
    EnterExact(healthMax, "200")
    ReplyRange(ExpectNewRequest(beforeHealth, "NPC_STATS_RANGE|589|-|250~200|-|-" .. context), "OK", "589|14|15|250|200|710|790|322|340")
    assert(healthMin:GetText() == "250" and healthMax:GetText() == "200" and Button("Save"):IsEnabled(),
        "Health values represent low-level and high-level endpoints and may decrease with level.")
    beforeHealth = #messages
    EnterExact(healthMax, "500")
    local healthDraft = "250~500"
    ReplyRange(ExpectNewRequest(beforeHealth, "NPC_STATS_RANGE|589|-|" .. healthDraft .. "|-|-" .. context), "OK", "589|14|15|250|500|710|790|322|340")

    local beforeLevel = #messages
    EnterExact(levelMin, "16")
    assert(levelMin:GetText() == "16" and levelMax:GetText() == "15" and #messages == beforeLevel
        and not Button("Save"):IsEnabled(),
        "An inverted Level pair must stay editable without sending it or enabling Save.")
    EnterExact(levelMin, "13")
    local firstLevel = ExpectNewRequest(beforeLevel, "NPC_STATS_RANGE|589|13~15|" .. healthDraft .. "|-|-" .. context)
    EnterExact(levelMax, "18")
    assert(#messages == beforeLevel + 1 and not Button("Save"):IsEnabled(),
        "A newer level draft must wait for the pending request.")
    local beforeNewLevel = #messages
    ReplyRange(firstLevel, "OK", "589|13|15|250|500|601|790|306|340")
    assert(levelMin:GetText() == "13" and levelMax:GetText() == "18",
        "An earlier response must leave the newer typed Level endpoints intact.")
    CompleteRangeReads(beforeNewLevel, {
        ["NPC_STATS_RANGE|589|13~18|" .. healthDraft .. "|-|-" .. context] = "589|13|18|250|500|601|940|306|374",
        ["NPC_COMBAT_RANGE|589|13~18|-|-" .. context] = "589|13|18|13|1100|2500|2500|1|1",
    })
    ReplyRange(firstLevel, "OK", "589|13|15|250|500|601|790|306|340")
    assert(levelMax:GetText() == "18" and meleeMin:GetText() == "11" and Button("Save"):IsEnabled(),
        "A stale response must not replace the settled Level range or its combat sample.")

    local beforeReset = #messages
    Click(NamedWidget("Button", "WoWEditorStatResetLevel"))
    CompleteRangeReads(beforeReset, {
        ["NPC_STATS_RANGE|589|-|" .. healthDraft .. "|-|-" .. context] = "589|14|15|250|500|710|790|322|340",
        ["NPC_COMBAT_RANGE|589|-|-|-" .. context] = inheritedCombat,
    })
    assert(levelMin:GetText() == "14" and levelMax:GetText() == "15"
        and healthMin:GetText() == "250" and healthMax:GetText() == "500",
        "Resetting Level must restore both inherited endpoints while retaining the separate Health range.")
    CheckPencil(levelMin, "Level", false)
    CheckPencil(healthMin, "Health", true)

    Click(Button("Save"))
    ReplyRange(LastRequest("SPAWN_SAVE|pillager_ranges|1|-|250~500|-|-|125|-|-|-|-|Westfall Channeler"), "OK", "907")
    local beforeSavedReadback = #messages
    ReplyRange(LastRequest("SPAWN_RESPAWN|907"), "OK", "907|589|125")
    assert(HasText("Saved spawn 907") and healthMin:GetText() == "250" and healthMax:GetText() == "500"
        and WoWEditorModelPreview.title == "Westfall Channeler",
        "A single save must carry and retain both the Health range and custom creature name.")
    CompleteRangeReads(beforeSavedReadback, {
        ["NPC_STATS_RANGE|589|-|250~500|-|-"] = "589|14|15|250|500|710|790|322|340",
        ["NPC_COMBAT_RANGE|589|-|-|-"] = inheritedCombat,
    })

    Click(Button("Preview NPC"))
    local beforeSecondContext = #messages
    ReplyRange(LastRequest("PREVIEW_START|589|0|Westfall Channeler"), "OK", "pillager_inherited|1|589|77|103.25|200.01|12.75|45.0")
    local secondContext = "|pillager_inherited|1"
    CompleteRangeReads(beforeSecondContext, {
        ["NPC_STATS_RANGE|589|-|250~500|-|-" .. secondContext] = "589|14|15|250|500|710|790|322|340",
        ["NPC_COMBAT_RANGE|589|-|-|-" .. secondContext] = inheritedCombat,
    })
    Click(NamedWidget("Button", "WoWEditorStatResetHealth"))
    local pendingReset = LastRequest("NPC_STATS_RANGE|589|-|-|-|-" .. secondContext)
    assert(Button("Save"):IsEnabled(), "An inherited draft can be saved while only its display refresh is pending.")
    Click(Button("Save"))
    local inheritedSave = LastRequest("SPAWN_SAVE|pillager_inherited|1|-|-|-|-|125|-|-|-|-|Westfall Channeler")
    ReplyRange(pendingReset, "OK", inheritedStats)
    ReplyRange(inheritedSave, "OK", "908")
    local beforeInheritedReadback = #messages
    ReplyRange(LastRequest("SPAWN_RESPAWN|908"), "OK", "908|589|125")
    CompleteRangeReads(beforeInheritedReadback, {
        ["NPC_STATS_RANGE|589|-|-|-|-"] = inheritedStats,
        ["NPC_COMBAT_RANGE|589|-|-|-"] = inheritedCombat,
    })
    assert(healthMin:GetText() == "263" and healthMax:GetText() == "285" and not Button("Cancel"):IsEnabled(),
        "Saving an inherited draft must replace the previous saved Health override even if its display refresh was pending.")

    LoadAddon(true)
    ReplyRange(LastRequest("HELLO"), "OK", "HELLO")
    ReplyRange(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", editableStatCapabilities)
    ReplyRange(LastRequest("GET_NAME_CAPABILITIES"), "ERR", "NAME_UNAVAILABLE")
    ReplyRange(LastRequest("GET_STAT_RANGE_CAPABILITIES"), "ERR", "STAT_RANGES_UNAVAILABLE")
    ReplyRange(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|1|37|589,Defias Pillager")
    Click(Row("Defias Pillager"))
    ReplyRange(LastRequest("NPC_DETAIL|589"), "OK", "589|Defias Pillager||7|0|14|1")
    local beforeFallback = #messages
    ReplyRange(LastRequest("NPC_DISPLAYS|589|0"), "OK", "0|77")
    ReplyRange(ExpectNewRequest(beforeFallback, "NPC_STATS|589|-|-|-|-"), "OK", inheritedStats)
    local legacyHealth = NamedWidget("EditBox", "WoWEditorStatHealth")
    assert(legacyHealth:IsEnabled() and legacyHealth:GetText() == "263 – 285"
        and not FindWidget("EditBox", function(frame) return frame:GetName() == "WoWEditorStatHealthMin" end),
        "A server without the range migration must preserve the legacy fixed-value editor.")
end

do
    LoadAddon(true)
    UIParent:SetSize(1600, 900)
    Reply(LastRequest("HELLO"), "OK", "HELLO")
    Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", sliderCapabilities)
    Reply(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|1|37|101,Raven")

    local main = WoWEditorWorkspace
    local preview = NamedWidget("Frame", "WoWEditorModelPreview")
    local point, relative, relativePoint, gap = preview:GetPoint()
    assert(main:GetHeight() < 580 and preview.owner == UIParent and point == "TOPLEFT"
        and relative == main and relativePoint == "TOPRIGHT" and gap > 0,
        "A fresh companion should be separate and dock to the right of the shorter editor.")

    Fire(main, "OnDragStart")
    main:ClearAllPoints()
    main:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", 40, 780)
    Fire(main, "OnDragStop")
    local mainLeft, mainTop = main:GetLeft(), main:GetTop()
    assert(mainLeft == 40 and mainTop == 780 and preview:GetLeft() > main:GetRight(),
        "A docked companion should move with the main window.")

    local grip = NamedWidget("Button", "WoWEditorModelPreviewResize")
    Fire(grip, "OnMouseDown", "LeftButton")
    assert(preview.resizable and preview.resizeBounds and preview.sizing == "BOTTOMRIGHT")
    preview:SetSize(310, 420)
    Fire(grip, "OnMouseUp", "LeftButton")
    assert(not preview.sizing and preview:GetWidth() == 310 and preview:GetHeight() == 420)

    local title = NamedWidget("Frame", "WoWEditorModelPreviewTitle")
    Fire(title, "OnDragStart")
    assert(preview.moving, "Dragging the companion title should move that window.")
    preview:ClearAllPoints()
    preview:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", 1110, 640)
    Fire(title, "OnDragStop")
    local previewLeft, previewTop = preview:GetLeft(), preview:GetTop()
    assert(not preview.moving and previewLeft == 1110 and previewTop == 640
        and main:GetLeft() == mainLeft and main:GetTop() == mainTop,
        "Dragging the companion away must leave the main window in place.")
    Click(preview.CloseButton)
    local layout = assert(WoWEditorLayout)
    assert(layout.main and layout.model.docked == false and layout.model.hidden == true)

    LoadAddon(true, layout)
    UIParent:SetSize(1600, 900)
    Reply(LastRequest("HELLO"), "OK", "HELLO")
    Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", sliderCapabilities)
    Reply(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|1|37|101,Raven")
    assert(WoWEditorWorkspace:GetLeft() == mainLeft and WoWEditorWorkspace:GetTop() == mainTop
        and not WoWEditorModelPreview:IsVisible(), "The editor must restore its position and the companion visibility preference.")
    Click(NamedWidget("Button", "WoWEditorCreaturePortrait"))
    preview = NamedWidget("Frame", "WoWEditorModelPreview")
    assert(preview:GetLeft() == previewLeft and preview:GetTop() == previewTop
        and preview:GetWidth() == 310 and preview:GetHeight() == 420,
        "Reloading must restore the undocked companion's position and size.")

    main = WoWEditorWorkspace
    title = NamedWidget("Frame", "WoWEditorModelPreviewTitle")
    Fire(title, "OnDragStart")
    preview:ClearAllPoints()
    preview:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", main:GetRight() + gap + 5, main:GetTop() - 5)
    Fire(title, "OnDragStop")
    point, relative, relativePoint = preview:GetPoint()
    assert(point == "TOPLEFT" and relative == main and relativePoint == "TOPRIGHT" and WoWEditorLayout.model.docked,
        "Dropping the preview by its original dock must attach it to the editor again.")
end

do
    local moduleVersion
    local function ReplyNaming(request, status, value)
        Reply(request, status, value, moduleVersion)
    end

    local function OpenNamingFixture(available, version)
        moduleVersion = version or "0.2.4"
        LoadAddon(true)
        ReplyNaming(LastRequest("HELLO"), "OK", "HELLO")
        ReplyNaming(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", sliderCapabilities)
        if moduleVersion ~= "0.2.3" then
            ReplyNaming(LastRequest("GET_NAME_CAPABILITIES"), available and "OK" or "ERR", available and "SPAWN_NAME" or "NAME_UNAVAILABLE")
        end
        ReplyNaming(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|2|37|101,Raven|202,Swallow")
    end

    local function Select(name, entry, classification)
        Click(Row(name))
        ReplyNaming(LastRequest("NPC_DETAIL|" .. entry), "OK", entry .. "|" .. name .. "||1|" .. classification .. "|14|1")
        ReplyNaming(LastRequest("NPC_DISPLAYS|" .. entry .. "|0"), "OK", "0|77")
    end

    local function Start(token, entry)
        Click(Button("Preview NPC"))
        ReplyNaming(LastRequest("PREVIEW_START|" .. entry .. "|0"), "OK",
            token .. "|1|" .. entry .. "|77|103.25|200.01|12.75|45.0")
    end

    local function Cancel(token)
        Click(Button("Cancel"))
        ReplyNaming(LastRequest("PREVIEW_CANCEL|" .. token), "OK", "CANCELED")
    end

    local function Editor()
        Click(NamedWidget("Button", "WoWEditorCreatureNameHeading"))
        local input = NamedWidget("EditBox", "WoWEditorCreatureNameEdit")
        assert(input.template == "InputBoxTemplate" and input:HasFocus(),
            "The existing heading must open a focused native edit box.")
        return input
    end

    local function EnterName(value)
        EnterExact(Editor(), value)
    end

    local function CheckName(name, override, elite)
        local heading
        for _, region in ipairs(regions) do
            if region.kind == "FontString" and region.fontTemplate == "GameFontNormalLarge"
                and region:IsVisible() and IsWithin(region, WoWEditorWorkspace) then
                local text = region:GetText()
                if text == name or text:sub(1, #name + 1) == name .. " " then
                    heading = region
                    break
                end
            end
        end
        assert(heading and WoWEditorModelPreview.title == name, "Both headings must show the current name " .. name)
        assert((heading:GetText():find("|A:PetJournal-FavoritesIcon:", 1, true) ~= nil) == elite,
            "The selected template's elite badge must be preserved across name edits.")
        local marker, base, highlight
        for _, region in ipairs(regions) do
            if region.kind == "Texture" and region.atlas == "Pencil-Icon" and region:IsVisible() then
                local _, anchor = region.owner:GetPoint()
                if anchor == heading then
                    assert(not marker or marker == region.owner)
                    marker = region.owner
                    if region.sublevel == 0 then base = region end
                    if region.sublevel == 1 then highlight = region end
                end
            end
        end
        assert((marker ~= nil) == override, "Name pencil visibility should match the presence of a spawn name override.")
        if marker then
            assert(base and highlight and base.blendMode == "BLEND" and highlight.blendMode == "ADD")
            local color = base.vertexColor
            assert(color and color[1] == 181 / 255 and color[2] == 138 / 255 and color[3] == 64 / 255 and color[4] == 1,
                "The name pencil must use the other edit markers' antique gold.")
        end
    end

    OpenNamingFixture(true)
    Select("Raven", 101, 1)
    CheckName("Raven", false, true)
    local custom = "Harbor-Finch's Friend"
    local beforeEdit = #messages
    local input = Editor()
    input:TypeText(custom)
    input:ClearFocus()
    CheckName(custom, true, true)
    assert(#messages == beforeEdit and Row("Raven"), "Editing a spawn name must leave the template catalog and wire idle.")
    Click(Button("Cancel"))
    CheckName("Raven", false, true)
    assert(#messages == beforeEdit, "Canceling a name draft before placement must stay local.")

    EnterName(custom)
    Start("named_spawn", 101)
    input = Editor()
    input:TypeText("Obsolete Draft")
    assert(not Button("Save"):IsEnabled(), "An unfinished name edit must never race the save.")
    Fire(input, "OnEscapePressed")
    CheckName(custom, true, true)
    EnterName("Bad|Name")
    CheckName(custom, true, true)
    assert(Button("Save"):IsEnabled(), "Invalid input must leave the last valid draft usable.")

    Click(Button("Save"))
    local suffix = "|-|-|-|-|-|-|-|-|-|" .. custom
    local save = LastRequest("SPAWN_SAVE|named_spawn|1" .. suffix)
    local heading = FindWidget("Button", function(frame) return frame:GetName() == "WoWEditorCreatureNameHeading" end)
    assert(not heading or not heading:IsEnabled(),
        "A pending Save must freeze the submitted name.")
    ReplyNaming(save, "ERR", "PENDING")
    Advance(0.6)
    assert(LastRequest(save.command).payload == save.payload, "The pending save retry must preserve the name exactly.")
    ReplyNaming(save, "OK", "901")
    assert(HasText("Saved spawn 901"))
    CheckName(custom, true, true)
    assert(not Button("Cancel"):IsEnabled(), "A saved name is a retained preset for the same creature.")

    Select("Raven", 101, 1)
    CheckName(custom, true, true)
    Start("repeat_named_spawn", 101)
    Click(Button("Save"))
    ReplyNaming(LastRequest("SPAWN_SAVE|repeat_named_spawn|1" .. suffix), "OK", "902")
    CheckName(custom, true, true)

    Start("cancel_named_spawn", 101)
    EnterName("Field Watcher")
    CheckName("Field Watcher", true, true)
    Cancel("cancel_named_spawn")
    CheckName(custom, true, true)

    EnterName("")
    CheckName("Raven", false, true)
    Click(Button("Cancel"))
    CheckName(custom, true, true)
    Click(Button("Reset to Default"))
    CheckName("Raven", false, true)
    Start("default_name", 101)
    Click(Button("Save"))
    ReplyNaming(LastRequest("SPAWN_SAVE|default_name|1"), "OK", "903")
    CheckName("Raven", false, true)

    EnterName("Raven")
    CheckName("Raven", false, true)
    EnterName(custom)
    Select("Swallow", 202, 0)
    CheckName("Swallow", false, false)
    Select("Raven", 101, 1)
    CheckName("Raven", false, true)

    for _, version in ipairs({ "0.2.3", "0.2.4" }) do
        OpenNamingFixture(false, version)
        Select("Raven", 101, 0)
        CheckName("Raven", false, false)
        heading = FindWidget("Button", function(frame) return frame:GetName() == "WoWEditorCreatureNameHeading" end)
        assert(not heading or not heading:IsEnabled(), "Unavailable naming must leave a read-only template heading.")
        Start("unavailable_name", 101)
        Click(Button("Save"))
        ReplyNaming(LastRequest("SPAWN_SAVE|unavailable_name|1"), "OK", "904")
    end

    OpenNamingFixture(true, "0.2.5")
    Select("Raven", 101, 1)
    EnterName(custom)
    Click(Button("Preview NPC"))
    local starting = LastRequest("PREVIEW_START|101|0|" .. custom)
    Advance(5.1)
    assert(HasText("Preview unconfirmed"), "A lost start reply must offer recovery rather than start a second preview.")
    EnterName("Harbor Keeper")
    Click(Button("Preview NPC"))
    local recovering = LastRequest(starting.command)
    assert(recovering.id ~= starting.id, "Recover the original start name even after the draft changes.")
    ReplyNaming(recovering, "OK", "named_marker|1|101|77|103.25|200.01|12.75|45.0")
    local rename = LastRequest("PREVIEW_NAME|named_marker|Harbor Keeper")
    ReplyNaming(rename, "ERR", "PENDING")
    Advance(0.6)
    assert(LastRequest(rename.command).payload == rename.payload, "Retry the same temporary rename while its hotfix is pending.")
    ReplyNaming(rename, "OK", "NAME_READY")
    CheckName("Harbor Keeper", true, true)

    Click(Button("Position"))
    local lateral = NamedWidget("Slider", "WoWEditorPlacementLateral")
    lateral:SetValue(2)
    local move = LastRequest("PREVIEW_SET|named_marker|1|20|0|0|0")
    local beforeRename = #messages
    input = Editor()
    input:TypeText("Tidepath Ranger")
    assert(#messages == beforeRename, "Name typing must produce no preview request.")
    Fire(input, "OnEnterPressed")
    assert(#messages == beforeRename, "A committed name change must wait for the pending move.")
    ReplyNaming(move, "OK", "named_marker|2|101|77|103.25|198.01|12.75|45.0")
    rename = LastRequest("PREVIEW_NAME|named_marker|Tidepath Ranger")
    assert(lateral:IsEnabled(), "The name hotfix should allow the placement controls to accept subsequent input.")
    ReplyNaming(rename, "ERR", "NAME_HOTFIX_TIMEOUT")
    assert(HasText("Timed out waiting for the client to request the preview name") and Button("Save"):IsEnabled(),
        "A failed preview rename must leave the draft and persistent Save available.")
    CheckName("Tidepath Ranger", true, true)
    local afterTimeout = #messages
    Advance(0.5)
    assert(#messages == afterTimeout, "A definitive name timeout must not start an automatic retry loop.")

    Click(Button("General"))
    Click(Button("Reset to Default"))
    ReplyNaming(LastRequest("PREVIEW_NAME|named_marker|-"), "OK", "NAME_READY")
    CheckName("Raven", false, true)
    EnterName(custom)
    ReplyNaming(LastRequest("PREVIEW_NAME|named_marker|" .. custom), "OK", "NAME_READY")
    Click(Button("Save"))
    ReplyNaming(LastRequest("SPAWN_SAVE|named_marker|2" .. suffix), "OK", "905")
    CheckName(custom, true, true)
end

do
    local version
    local function ReplyWorkspace(request, status, value)
        Reply(request, status, value, version)
    end
    local function OpenWorkspace(itemStatus, items, configure, serverVersion)
        version = serverVersion or "0.2.10"
        LoadAddon(true, nil, configure)
        ReplyWorkspace(LastRequest("HELLO"), "OK", "HELLO")
        ReplyWorkspace(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", sliderCapabilities)
        ReplyWorkspace(LastRequest("GET_NAME_CAPABILITIES"), "ERR", "NAME_UNAVAILABLE")
        ReplyWorkspace(LastRequest("GET_ITEM_MAKER_CAPABILITIES"), itemStatus, items)
    end

    local itemActive, itemWanted, finishes = false, true, 0
    OpenWorkspace("OK", "ITEM_CATALOG,ITEM_DETAIL,ITEM_PREVIEW,ITEM_PUBLISH", function(editor)
        function editor.CreateItemMaker(parent, request, notice)
            assert(parent:GetName() == "WoWEditorItemsPage" and parent:GetWidth() == 788)
            return {
                SetActive = function(_, active) itemActive = active end,
                FinishEditing = function() finishes = finishes + 1 end,
                Pump = function()
                    if not itemActive or not itemWanted then return end
                    itemWanted = false
                    if not request("ITEM_CATALOG", { "ORIGINAL", 0, 0, "" }, function(result)
                        assert(result == "OK")
                        notice("The items are ready.")
                    end) then
                        itemWanted = true
                    end
                end,
            }
        end
    end)

    local main = WoWEditorWorkspace
    local creatures, items = WoWEditorWorkspaceTab1, WoWEditorWorkspaceTab2
    assert(main.selectedTab == 1 and main.numTabs == 2 and items.template == "PanelTabButtonTemplate")
    local anchor, target = items:GetPoint()
    assert(anchor == "TOPLEFT" and target == creatures, "Items must appear beside the native Creatures tab.")
    local companion = WoWEditorModelPreview
    local initialCatalog = LastRequest("NPC_CATALOG_SCROLL|0|0|")
    local beforeSwitch = #messages
    Click(items)
    assert(main.selectedTab == 2 and itemActive and #messages == beforeSwitch
        and WoWEditorItemsPage:IsVisible() and not WoWEditorCreaturesPage:IsVisible() and not companion:IsVisible(),
        "Items must hide the creature page and model while waiting for its in-flight catalog read.")
    assert(WoWEditorLayout.model.hidden ~= true, "Switching tabs must preserve the shown-model preference.")
    ReplyWorkspace(initialCatalog, "OK", "0|1|37|101,Raven")
    local firstItems = LastRequest("ITEM_CATALOG|ORIGINAL|0|0|")
    Click(creatures)
    assert(main.selectedTab == 1 and not itemActive and companion:IsVisible() and finishes == 1,
        "Returning to Creatures must restore the companion and leave the item request intact.")
    ReplyWorkspace(firstItems, "OK", "-|0|1")
    assert(Row("Raven") and not HasText("The items are ready."), "Finishing an item request must preserve the Creature page and its notices.")

    Click(Row("Raven"))
    ReplyWorkspace(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven||1|0|14|1")
    ReplyWorkspace(LastRequest("NPC_DISPLAYS|101|0"), "OK", "0|77")
    Click(Button("Preview NPC"))
    ReplyWorkspace(LastRequest("PREVIEW_START|101|0"), "OK", "item_switch|1|101|77|103.25|200.01|12.75|45.0")
    Click(Button("Position"))
    local lateral = NamedWidget("Slider", "WoWEditorPlacementLateral")
    lateral:SetValue(2)
    local move = LastRequest("PREVIEW_SET|item_switch|1|20|0|0|0")
    itemWanted = true
    local beforeMoveReply = #messages
    Click(items)
    assert(#messages == beforeMoveReply, "The Items page must wait for an unacknowledged Creature move.")
    ReplyWorkspace(move, "OK", "item_switch|2|101|77|103.25|198.01|12.75|45.0")
    local nextItems = LastRequest("ITEM_CATALOG|ORIGINAL|0|0|")
    Click(creatures)
    assert(not Button("Save"):IsEnabled(), "A foreground action must wait until the shared item transport is free.")
    ReplyWorkspace(nextItems, "OK", "-|0|1")
    assert(lateral:GetValue() == 2 and Button("Save"):IsEnabled(),
        "The acknowledged placement and Position tab must survive the shared request queue.")
    Click(companion.CloseButton)
    Click(items)
    Click(creatures)
    assert(not companion:IsVisible() and WoWEditorLayout.model.hidden,
        "Returning to Creatures must respect an explicitly hidden companion.")
    Click(Button("Cancel"))
    ReplyWorkspace(LastRequest("PREVIEW_CANCEL|item_switch"), "OK", "CANCELED")

    TargetCreature("Creature-0-1-0-1-101-0000000010")
    Click(Button("Delete Spawn"))
    local staged = LastRequest("DELETE_STAGE")
    Click(items)
    assert(main.selectedTab == 1, "A pending deletion must keep its native Creature context until the server replies.")
    ReplyWorkspace(staged, "OK", "item_switch_delete|900|101|0|103.25|200.01|12.75|Raven")
    Click(items)
    local confirmation = WoWEditorDeleteConfirmation
    assert(main.selectedTab == 1 and confirmation:IsVisible(), "The active deletion confirmation must keep its Creature context.")
    Click(assert(FindWidget("Button", function(button) return button.owner == confirmation and button:GetText() == "Cancel" end)))

    OpenWorkspace("OK", "ITEM_CATALOG,ITEM_DETAIL,ITEM_DETAIL_TEXT,ITEM_PREVIEW,ITEM_TEXT,ITEM_PUBLISH,ITEM_PUBLISH_STATUS,ITEM_CANCEL,ITEM_GRANT,ITEM_DONORS,ITEM_ICONS,ITEM_APPEARANCES")
    ReplyWorkspace(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|0|37")
    Click(WoWEditorWorkspaceTab2)
    ReplyWorkspace(LastRequest("ITEM_CATALOG|ORIGINAL|0|0|"), "OK", "-|0|1")
    local newItem = NamedWidget("Button", "WoWEditorItemNew")
    assert(newItem:IsEnabled(), "The installed Item Maker must open through the negotiated Items tab.")
    Click(newItem)
    Advance(0.3)
    ReplyWorkspace(LastRequest("ITEM_DONORS|2|10|0|0|0"), "OK", "0|2|-|2312,132939,Fine Leather Gloves")
    Click(NamedWidget("Button", "WoWEditorItemInspectorAppearance"))
    local browse = NamedWidget("Button", "WoWEditorItemBrowseDonors")
    assert(browse:IsVisible(), "The installed Items workspace must show the picker when ITEM_APPEARANCES is available.")
    Click(browse)
    assert(Button("Connection"):IsEnabled(), "Background appearance reads must leave the Connection button stable.")
    ReplyWorkspace(LastRequest("ITEM_APPEARANCES|2|10|0|0|"), "OK", "0|1|4|2312,132939,Fine Leather Gloves")
    assert(NamedWidget("Button", "WoWEditorItemAppearanceRow1"):IsVisible(),
        "The installed Items workspace must load compatible looks through the continuous appearance catalog.")
    Click(NamedWidget("Button", "WoWEditorItemBrowseIcons"))
    ReplyWorkspace(LastRequest("ITEM_ICONS|0|0|"), "OK", "0|1|3|132939,2312,Fine Leather Gloves")
    assert(NamedWidget("Button", "WoWEditorItemIconTile1"):IsVisible(),
        "The installed Items workspace must load independent inventory icons when ITEM_ICONS is available.")
    Click(WoWEditorWorkspaceTab1)
    assert(not newItem:IsVisible(), "Returning to Creatures must hide the actual Item Maker controls.")

    OpenWorkspace("OK", "ITEM_CATALOG,ITEM_DETAIL,ITEM_DETAIL_TEXT,ITEM_PREVIEW,ITEM_TEXT,ITEM_PUBLISH,ITEM_PUBLISH_STATUS,ITEM_CANCEL,ITEM_GRANT,ITEM_DONORS,ITEM_ICONS",
        nil, "0.2.9")
    ReplyWorkspace(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|0|37")
    Click(WoWEditorWorkspaceTab2)
    ReplyWorkspace(LastRequest("ITEM_CATALOG|ORIGINAL|0|0|"), "OK", "-|0|1")
    Click(NamedWidget("Button", "WoWEditorItemNew"))
    Advance(0.3)
    ReplyWorkspace(LastRequest("ITEM_DONORS|2|10|0|0|0"), "OK", "0|2|-|2312,132939,Fine Leather Gloves")
    Click(NamedWidget("Button", "WoWEditorItemInspectorAppearance"))
    local donor = NamedWidget("EditBox", "WoWEditorItemDonor")
    assert(donor:GetText() == "2312" and donor:IsEnabled() and NamedWidget("Button", "WoWEditorItemUseSelected"):IsEnabled()
        and not WoWEditorItemBrowseDonors:IsVisible(),
        "Module 0.2.9 must retain manual equipment selection while the continuous appearance catalog is unavailable.")
    Click(NamedWidget("Button", "WoWEditorItemBrowseIcons"))
    ReplyWorkspace(LastRequest("ITEM_ICONS|0|0|"), "OK", "0|1|3|132939,2312,Fine Leather Gloves")
    assert(NamedWidget("Button", "WoWEditorItemIconTile1"):IsVisible(),
        "Module 0.2.9 must still open the independent inventory icon catalog.")

    OpenWorkspace("ERR", "FORBIDDEN")
    ReplyWorkspace(LastRequest("NPC_CATALOG_SCROLL|0|0|"), "OK", "0|0|37")
    assert(WoWEditorWorkspace:IsVisible() and WoWEditorWorkspace.numTabs == 1 and not WoWEditorWorkspaceTab2:IsShown(),
        "Missing item permissions must leave the Creature editor available without an Items tab.")
end

LoadAddon(false)
Reply(LastRequest("HELLO"), "OK", "HELLO")
Reply(LastRequest("GET_EDITOR_CAPABILITIES"), "OK", legacyCapabilities)
Reply(LastRequest("NPC_SEARCH|0|"), "OK", "102|101,Raven|102,Swallow")
Reply(LastRequest("NPC_SEARCH|102|"), "OK", "0|203,Heron")
assert(Row("Raven") and Row("Swallow") and Row("Heron"), "Legacy entry-ID cursors must also populate the virtual list.")
Click(Row("Raven"))
Reply(LastRequest("NPC_DETAIL|101"), "OK", "101|Raven|Hollow|1|2|14|1")
local beforeLegacyDisplay = #messages
Reply(LastRequest("NPC_DISPLAYS|101|0"), "OK", "0|77")
Advance(0.26)
assert(#messages == beforeLegacyDisplay, "Older servers must keep basic details without sending unsupported inspector requests.")
assert(WoWEditorWorkspace:IsVisible() and HasText("Model preview unavailable"))
assert(HasText("Raven |cffffcf56★|r") and WoWEditorModelPreview.title == "Raven",
    "Rare elites need the gold star fallback when the atlas is absent.")
assert(NamedWidget("Button", "WoWEditorCreaturePortrait"):IsEnabled() and not WoWEditorCreaturePortraitImage.portraitDisplay
    and WoWEditorCreaturePortraitImage.texture == "Interface\\Icons\\INV_Misc_QuestionMark",
    "A client without the portrait API should keep the portrait control usable.")
assert(Button("Preview NPC"):IsEnabled() and not HasAtlas("spellbook-Page-Left-C60"))
Click(Button("Preview NPC"))
Reply(LastRequest("PREVIEW_START|101|0"), "OK", "legacy_preview|1|101|77|103.25|200.01|12.75|45.0")
assert(Button("Save"):IsEnabled() and Button("Cancel"):IsEnabled(), "An older server must still allow saving or canceling the initial preview.")
Click(Button("Cancel"))
Reply(LastRequest("PREVIEW_CANCEL|legacy_preview"), "OK", "CANCELED")

print("Passed: Phase 2 negotiation, catalog, model and layout, General stats, melee and durations, Position, placement, spawn naming, save and staged deletion in the mocked client")
