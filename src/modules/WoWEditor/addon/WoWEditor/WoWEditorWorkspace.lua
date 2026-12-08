local _, editor = ...

local creatureTypes = {
    "Beast", "Dragonkin", "Demon", "Elemental", "Giant", "Undead", "Humanoid", "Critter",
    "Mechanical", "Unspecified", "Totem", "Non-combat Pet", "Gas Cloud", "Wild Pet", "Aberration",
}
local classifications = { [0] = "Normal", "Elite", "Rare Elite", "Obsolete", "Rare", "Trivial", "Minor" }
local maxSearchRows = 12
local rowHeight = 31
local visibleRows, prefetchRows = 9, 12
local cachedRowsBehind, cachedRowsAhead = 120, 125
local workspaceWidth, workspaceHeight = 812, 490
local searchInterval = 0.25
local placementInterval = 0.15
local capabilities
local view
local busy = false
local itemInFlight = false
local nextSearchAt = 0
local catalog, catalogInFlight, catalogTimer, pendingAction
local generalInFlight, generalContextChanged
local placementTimer, nextPlacementAt = nil, 0
local PumpCatalog, PumpPlacement, PumpPreviewName
local selected, detail, preview, deleteStage
local previewStartUnconfirmed = false
local previewStartName
local displays, nextDisplay, displayIndex = {}, 0, 0

local errors = {
    BAD_REQUEST = "The server rejected the request.",
    BUSY = "The server is still finishing an editor operation. Try again shortly.",
    COMBAT_UNAVAILABLE = "This server is not accepting melee stat overrides.",
    CORPSE_UNAVAILABLE = "This server is not accepting Corpse Decay Time overrides.",
    DATABASE_ERROR = "The database operation did not finish cleanly. Check the server before starting a new operation.",
    DELETE_COMBAT = "Wait for the targeted creature to leave combat and try again.",
    DELETE_CONDITION = "A world condition uses this specific spawn.",
    DELETE_DISTANCE = "Move closer to the targeted creature and try again.",
    DELETE_ENCOUNTER = "This boss is managed by an encounter.",
    DELETE_EVENT = "This spawn belongs to a world event.",
    DELETE_FORMATION = "This spawn is part of a creature formation.",
    DELETE_GROUP = "This spawn belongs to a spawn group.",
    DELETE_LINKED_RESPAWN = "This spawn is linked to another object's respawn.",
    DELETE_MAP = "Choose a spawn on an outdoor map that supports deletion.",
    DELETE_MULTIPLE = "The server sees more than one live creature for this spawn.",
    DELETE_NOT_ALLOWED = "That spawn cannot be removed with the editor.",
    DELETE_PHASED = "This spawn belongs to a special phase or terrain.",
    DELETE_POOL = "This spawn belongs to a respawn pool.",
    DELETE_PRIVATE = "This creature is visible only in a private context.",
    DELETE_SPAWN_AI = "A SmartAI script uses this specific spawn.",
    DELETE_TRACKED = "This spawn is managed by spawn tracking.",
    DELETE_TRANSPORT = "This spawn is attached to a transport.",
    DELETE_TRIGGER = "This creature is a server-managed trigger.",
    DELETE_VEHICLE = "This creature is a vehicle.",
    DISABLED = "The world editor is disabled on this server.",
    FORBIDDEN = "This account no longer has world editor permission.",
    INVALID_ATTACK_SPEED = "Enter an attack speed from 0.10 to 60.00 seconds.",
    INVALID_CONTEXT = "This operation is unavailable at your current location or in your current state.",
    INVALID_CORPSE_DECAY = "Enter a positive corpse decay time within the allowed range.",
    INVALID_DISPLAY = "That display is unavailable for this template.",
    INVALID_MELEE_DAMAGE = "Enter a melee damage range from 0 to 100,000 with the minimum first.",
    INVALID_NAME = "Enter a name with 1 to 48 letters, spaces, apostrophes or hyphens. Include at least one letter and keep both ends free of spaces.",
    INVALID_RESPAWN_TIME = "Enter a positive respawn time within the allowed range.",
    INVALID_TEMPLATE = "That NPC template is unavailable for placement.",
    NAME_HOTFIX_TIMEOUT = "Timed out waiting for the client to request the preview name. The name remains in your draft.",
    NAME_ID_EXHAUSTED = "The realm has no space for another custom creature name.",
    NAME_UNAVAILABLE = "Custom creature names are unavailable on this realm.",
    NO_SAFE_POSITION = "No suitable position was found. Try from another spot.",
    NOT_FOUND = "This NPC template is no longer available.",
    PENDING = "The server is still working. Wait before retrying the same action.",
    PHASE_UNSUPPORTED = "Saving requires the default outdoor phase and terrain here.",
    PREVIEW_ACTIVE = "The server already has a preview for you.",
    PREVIEW_FAILED = "The server could not create or update the preview.",
    PREVIEW_LOST = "The preview is no longer present.",
    RATE_LIMITED = "The server is receiving requests too quickly. Try again shortly.",
    RESPONSE_TOO_LARGE = "The server response exceeded the addon message limit.",
    SAVE_STATS_CHANGED = "The save request has different stats from the original attempt. Check the server before trying again.",
    SAVE_RESPAWN_CHANGED = "The save request has a different respawn time from the original attempt. Check the server before trying again.",
    SAVE_CORPSE_CHANGED = "The save request has a different corpse decay time from the original attempt. Check the server before trying again.",
    SAVE_NAME_CHANGED = "The save request has a different name from the original attempt. Check the server before trying again.",
    SELECT_PERSISTENT_CREATURE = "Target a permanent creature in the world first.",
    STALE_DELETE = "The delete confirmation expired or the spawn changed. Target it again.",
    STALE_PREVIEW = "The preview expired or is no longer available.",
    STALE_REVISION = "The preview changed on the server. Cancel it and place the NPC again.",
    STAT_ENDPOINTS_CONFLICT = "At a single level, both custom values for a stat must match.",
    STAT_RANGES_UNAVAILABLE = "Stat ranges are unavailable on this realm.",
    UNKNOWN_OPERATION = "This server does not support that action.",
    VERSION_MISMATCH = "The server rejected this protocol version.",
}

local function Fields(text, delimiter)
    local values = {}
    local start = 1
    while true do
        local stop = text:find(delimiter, start, true)
        if not stop then
            values[#values + 1] = text:sub(start)
            return values
        end
        values[#values + 1] = text:sub(start, stop - 1)
        start = stop + 1
    end
end

local function UInt(text)
    if text and text:match("^%d+$") then
        local value = tonumber(text)
        if value and value <= 4294967295 then
            return value
        end
    end
end

local function SpawnID(text)
    if text and text:match("^[1-9]%d*$") and (#text < 20 or (#text == 20 and text <= "18446744073709551615")) then
        return text
    end
end

local function Coordinate(text)
    local value = tonumber(text)
    if value and value == value and math.abs(value) < math.huge then
        return value
    end
end

local function DecodeText(text, raw)
    if text:gsub("%%[%da-fA-F][%da-fA-F]", ""):find("%", 1, true) then
        return
    end
    local decoded = text:gsub("%%([%da-fA-F][%da-fA-F])", function(hex)
        return string.char(tonumber(hex, 16))
    end)
    decoded = decoded:gsub("[%z\1-\31\127]", " ")
    return raw and decoded or (decoded:gsub("|", "||"))
end

local function EncodeQuery(text)
    return (text:gsub("[%%|,]", function(character)
        return ("%%%02X"):format(character:byte())
    end))
end

local function Supported(operation)
    return capabilities and capabilities[operation] == true
end

local function CatalogOperation()
    if Supported("NPC_CATALOG_SCROLL") then return "NPC_CATALOG_SCROLL" end
    if Supported("NPC_CATALOG") then return "NPC_CATALOG" end
    if Supported("NPC_SEARCH") then return "NPC_SEARCH" end
end

local function IsSearchOperation(operation)
    return operation == "NPC_SEARCH" or operation == "NPC_CATALOG" or operation == "NPC_CATALOG_SCROLL"
end

local function CanBrowse()
    return not busy and not itemInFlight and not preview and not previewStartUnconfirmed and not deleteStage
end

local function Notice(text)
    view.notice:SetText(text)
end

local function PlayKit(kit)
    if kit then
        PlaySound(kit)
    end
end

local function AddLabel(parent, template, x, y, text, onPaper)
    local label = parent:CreateFontString(nil, "OVERLAY", template)
    label:SetPoint("TOPLEFT", x, y)
    label:SetJustifyH("LEFT")
    label:SetText(text)
    if onPaper then
        label:SetTextColor(0.18, 0.09, 0.04)
    end
    return label
end

local function Button(parent, x, y, width, text, callback)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 23)
    button:SetPoint("TOPLEFT", x, y)
    button:SetText(text)
    button:SetScript("OnClick", callback)
    return button
end

local function Texture(parent, layer, atlas, red, green, blue, alpha)
    local texture = parent:CreateTexture(nil, layer)
    texture:SetAllPoints()
    if atlas and C_Texture.GetAtlasExists(atlas) then
        texture:SetAtlas(atlas, false)
    else
        texture:SetColorTexture(red, green, blue, alpha)
    end
    return texture
end

local function AddModel(parent)
    local message = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    message:SetPoint("CENTER")
    message:SetWidth(174)

    local ok, model = pcall(CreateFrame, "PlayerModel", nil, parent)
    if not ok or type(model.SetDisplayInfo) ~= "function" then
        return function(displayID, idleText)
            message:SetText(displayID and "Model preview unavailable" or (idleText or "No model preview"))
        end
    end

    model:SetPoint("TOPLEFT", 5, -5)
    model:SetPoint("BOTTOMRIGHT", -5, 5)
    model:EnableMouse(true)
    model:EnableMouseWheel(true)
    model:Hide()

    local generation = 0
    local targetDisplay
    local loaded = false
    local cursorX
    local rotation, zoom = 0.61, 0

    local function StopDragging()
        cursorX = nil
        model:SetScript("OnUpdate", nil)
    end

    local function Unavailable(text)
        loaded = false
        model:Hide()
        model:ClearModel()
        message:SetText(text)
        message:Show()
    end

    model:SetScript("OnModelLoaded", function()
        if not targetDisplay or model:GetDisplayInfo() ~= targetDisplay or (model:GetModelFileID() or 0) == 0 then
            return
        end
        loaded = true
        model:SetRotation(rotation, false)
        model:SetPortraitZoom(zoom)
        model:SetAlpha(1)
        message:Hide()
    end)
    model:SetScript("OnMouseDown", function(_, mouseButton)
        if loaded and mouseButton == "LeftButton" then
            cursorX = GetCursorPosition()
            model:SetScript("OnUpdate", function()
                if not IsMouseButtonDown("LeftButton") then
                    StopDragging()
                    return
                end
                local x = GetCursorPosition()
                rotation = (rotation + (x - cursorX) * 0.010) % (2 * math.pi)
                cursorX = x
                model:SetRotation(rotation, false)
            end)
        end
    end)
    model:SetScript("OnMouseUp", StopDragging)
    model:SetScript("OnHide", StopDragging)
    model:SetScript("OnMouseWheel", function(_, distance)
        if loaded then
            zoom = math.max(0, math.min(0.7, zoom + distance * 0.15))
            model:SetPortraitZoom(zoom)
        end
    end)

    return function(displayID, idleText)
        if loaded and displayID == targetDisplay then return end
        generation = generation + 1
        local thisGeneration = generation
        targetDisplay = nil
        Unavailable(idleText or "No model preview")
        if not displayID or displayID == 0 then
            return
        end
        targetDisplay = displayID
        rotation, zoom = 0.61, 0
        message:SetText("Loading model...")
        model:SetAlpha(0)
        model:Show()
        local ok = pcall(model.SetDisplayInfo, model, displayID)
        if not ok then
            targetDisplay = nil
            Unavailable("Model preview unavailable")
            return
        end
        C_Timer.After(5, function()
            if generation == thisGeneration and not loaded then
                targetDisplay = nil
                Unavailable("Model preview unavailable")
            end
        end)
    end
end

local function SameOffsets(left, right)
    return left and right and left[1] == right[1] and left[2] == right[2] and left[3] == right[3] and left[4] == right[4]
end

local function CanAdjustPlacement()
    return (not busy or busy == "PREVIEW_SET" or busy == "PREVIEW_NAME") and not itemInFlight
        and preview and not preview.stale and not preview.saveUnconfirmed and not preview.cancelUnconfirmed
        and not deleteStage and Supported("PREVIEW_SET")
end

local function HasPlacementUpdate()
    return CanAdjustPlacement() and preview.desired and not preview.adjustmentBlocked
        and (preview.adjustment or not SameOffsets(preview.desired, preview.confirmed))
end

local function CanSavePlacement()
    return not busy and not itemInFlight and preview and not preview.stale and not preview.adjustment and not preview.cancelUnconfirmed
        and SameOffsets(preview.desired, preview.confirmed) and not view.placementControls:IsEditing()
        and view.inspector:CanSave() and Supported("SPAWN_SAVE")
end

local function CanCancelDraft()
    return not busy and not itemInFlight and not preview and not previewStartUnconfirmed and not deleteStage and view.inspector:HasUnsavedChanges()
end

local function UpdateControls()
    local canPlace = not busy and not itemInFlight and not preview and not deleteStage
    local canBrowse = CanBrowse()
    local saving = busy == "SPAWN_SAVE" or busy == "SPAWN_RESPAWN" or (preview and preview.saveUnconfirmed)
    view.search:SetEnabled(canBrowse)
    view.query:SetEnabled(canBrowse)
    if view.query.clearButton then
        view.query.clearButton:SetEnabled(canBrowse)
    end
    view.connection:SetEnabled(not busy and not deleteStage and (not itemInFlight or view.itemCatalogRequest))
    for _, button in ipairs(view.rows) do
        button:SetEnabled(canBrowse)
    end
    view.displayPrev:SetEnabled(canBrowse and detail and displayIndex > 0 or false)
    view.displayNext:SetEnabled(canBrowse and detail and displayIndex < detail.displayCount
        and (displayIndex < #displays or nextDisplay ~= 0) or false)
    view.place:SetEnabled(canPlace and detail and Supported("PREVIEW_START") or false)
    view.delete:SetEnabled(canBrowse and Supported("DELETE_STAGE") and Supported("DELETE_CONFIRM") or false)
    view.confirmDelete:SetEnabled(not busy and deleteStage ~= nil)
    view.closeDelete:SetEnabled(not busy)
    view.placementControls:Update(preview and preview.desired, CanAdjustPlacement() or false)
    -- A retry of an uncertain save must carry the exact settings originally submitted.
    if generalContextChanged and not saving then
        generalContextChanged = nil
        view.inspector:ContextChanged()
    end
    local previewContext = preview and not preview.stale and not preview.cancelUnconfirmed
        and { token = preview.token, revision = preview.revision } or nil
    local statRanges = Supported("STAT_RANGES")
    local placementSettled = not statRanges or not preview or (not preview.adjustment and SameOffsets(preview.desired, preview.confirmed)
        and not view.placementControls:IsEditing())
    local creaturesVisible = view.activePage == 1 and view.frame:IsShown()
    view.inspector:Update(Supported("NPC_INSPECT"), Supported("NPC_STATS"), view.activeTab == "GENERAL",
        creaturesVisible and placementSettled and not saving and not busy and not itemInFlight
            and not catalogInFlight and not generalInFlight and not deleteStage,
        not saving and not deleteStage and (not preview or not preview.stale and not preview.cancelUnconfirmed),
        Supported("RSP"), Supported("NPC_RESPAWN"), Supported("NPC_CORPSE"), Supported("NPC_COMBAT_DEFAULTS"), Supported("SPAWN_NAME"),
        statRanges, previewContext)
    view.save:SetEnabled(CanSavePlacement() or false)
    view.cancel:SetEnabled((not busy and not itemInFlight and preview and Supported("PREVIEW_CANCEL")) or CanCancelDraft() or false)
end

local function PumpPage()
    if not view.frame:IsShown() then return end
    if view.activePage == 2 then
        view.itemMaker:Pump()
    else
        PumpCatalog()
    end
end

local function ClearDelete()
    deleteStage = nil
    view.confirmation:Hide()
end

local function HandleError(operation, value, localMessage, moduleVersion)
    local fields = Fields(value, "|")
    local code = fields[1]
    local spawnID = #fields == 2 and SpawnID(fields[2])
    if code == "SAVE_UNCONFIRMED" and spawnID then
        preview = nil
        view.inspector:DiscardDraft()
        Notice("Save unconfirmed for spawn " .. spawnID .. ". Check the server before placing it again.")
    elseif code == "DELETED_WITH_CLEANUP_ERROR" and spawnID then
        ClearDelete()
        Notice("Removed spawn " .. spawnID .. ". Check its linked records and respawn data on the server.")
    elseif code == "DELETE_UNCONFIRMED" and spawnID then
        ClearDelete()
        Notice("Delete unconfirmed for spawn " .. spawnID .. ". Check the server before trying again.")
    elseif code == "DISABLED" or (code == "FORBIDDEN"
        and (IsSearchOperation(operation) or operation == "NPC_DETAIL" or operation == "NPC_DISPLAYS"
            or operation == "NPC_INSPECT" or operation == "NPC_STATS" or operation == "NPC_COMBAT_DEFAULTS"
            or operation == "NPC_STATS_RANGE" or operation == "NPC_COMBAT_RANGE"
            or operation == "NPC_RESPAWN" or operation == "SPAWN_RESPAWN" or operation == "NPC_CORPSE")) then
        local shown = view.frame:IsShown() or editor.IsConnectionShown()
        capabilities, catalog = nil, nil
        preview, previewStartUnconfirmed = nil, false
        ClearDelete()
        view.frame:Hide()
        if code == "DISABLED" then
            editor.ShowDisabled(moduleVersion, shown)
        else
            editor.ShowForbidden(moduleVersion, shown)
        end
    else
        local unconfirmed = code == "TIMEOUT" or code == "PENDING"
        if operation == "PREVIEW_START" then
            previewStartUnconfirmed = unconfirmed or (previewStartUnconfirmed and (code == "BUSY" or code == "RATE_LIMITED"))
            if previewStartUnconfirmed then
                Notice("Preview unconfirmed. Click Preview NPC again to recover the same request.")
                return
            end
        elseif operation == "PREVIEW_SET" and preview and preview.adjustment then
            local change = preview.adjustment
            if unconfirmed or code == "SEND_FAILED" or code == "RATE_LIMITED" or code == "BUSY" then
                if change.retries == 0 then
                    change.retries = 1
                    nextPlacementAt = math.max(nextPlacementAt, GetTime() + 0.2)
                    Notice("Waiting for placement confirmation...")
                else
                    preview.adjustmentBlocked = true
                    Notice("Placement unconfirmed. Adjust a slider or use Reset Position to retry.")
                end
                return
            end
            if code == "NO_SAFE_POSITION" or code == "BAD_REQUEST" then
                -- This move was rejected. Keep newer input if the user moved a slider while it was pending.
                preview.adjustment = nil
                if SameOffsets(preview.desired, change.offsets) then
                    preview.desired = preview.confirmed
                    preview.adjustmentBlocked = not preview.confirmed
                    if preview.confirmed then
                        view.placementControls:Update(preview.confirmed, CanAdjustPlacement() or false, true)
                    end
                end
            elseif code == "INVALID_CONTEXT" or code == "FORBIDDEN" then
                -- The server removes previews when the player's placement context is lost.
                preview = nil
            else
                preview.adjustmentBlocked = true
            end
        elseif operation == "SPAWN_SAVE" and preview and (unconfirmed or code == "DATABASE_ERROR") then
            preview.saveUnconfirmed = unconfirmed
            if unconfirmed then
                Notice("No server reply confirming the save. Click Save again to check the same request.")
            else
                Notice("No spawn was saved. Adjust or cancel the preview before trying again.")
            end
            return
        elseif operation == "PREVIEW_CANCEL" and preview and unconfirmed then
            preview.cancelUnconfirmed = true
            Notice("No server reply confirming the cancellation. Click Cancel again to check.")
            return
        end
        if code == "STALE_PREVIEW" or code == "PREVIEW_LOST" then
            preview = nil
        elseif code == "STALE_REVISION" and preview then
            preview.stale = true
        end
        if code == "STALE_DELETE" or (operation == "DELETE_CONFIRM" and code ~= "PENDING" and not localMessage) then
            ClearDelete()
        end
        Notice(localMessage or errors[code] or editor.GetCreatureStatError(code) or ("The request failed (" .. code .. ")."))
    end
end

local function RequestGeneral(operation, args, onReply)
    generalInFlight = true
    if editor.Request(operation, args, function(result, value, moduleVersion)
        generalInFlight = nil
        if result == "ERR" and (value == "FORBIDDEN" or value == "DISABLED") then
            HandleError(operation, value, nil, moduleVersion)
        end
        onReply(result, value)
        -- The command that abandoned this read will resume the request queue.
        if result ~= "LOCAL" or value ~= "CANCELED" then
            UpdateControls()
            PumpPage()
        end
    end) then
        return true
    end
    generalInFlight = nil
    return false
end

local function Request(operation, args, progress, onSuccess, onFailure)
    if busy or itemInFlight or not Supported(operation) then
        return
    end
    busy = operation
    Notice(progress)
    UpdateControls()
    if generalInFlight then
        editor.AbandonBackgroundRequest()
    end
    local function Send()
        if not Supported(operation) then
            busy = false
            UpdateControls()
            return
        end
        if not editor.Request(operation, args, function(result, value, moduleVersion, message)
            busy = false
            if result == "OK" then
                if not onSuccess(value) then
                    if operation == "PREVIEW_START" or operation == "PREVIEW_SET" or operation == "SPAWN_SAVE"
                        or operation == "DELETE_CONFIRM" then
                        HandleError(operation, "TIMEOUT", "The reply was invalid. Check the server before starting a new operation.")
                    else
                        Notice("The server returned an invalid response.")
                    end
                end
            elseif onFailure then
                onFailure(value, message, moduleVersion)
            else
                HandleError(operation, value, message, moduleVersion)
            end
            if operation == "PREVIEW_SET" then
                nextPlacementAt = math.max(nextPlacementAt, GetTime() + 0.075)
            end
            UpdateControls()
            PumpPlacement()
            PumpPreviewName()
            PumpPage()
        end) then
            busy = false
            if operation == "PREVIEW_SET" then
                HandleError(operation, "BUSY")
                PumpPlacement()
            else
                Notice("Another editor request is still running.")
            end
            UpdateControls()
        end
    end
    if catalogInFlight then
        pendingAction = Send
    else
        Send()
    end
end

local function RequestItem(operation, args, onReply)
    if view.activePage ~= 2 or not view.frame:IsShown() or not Supported(operation)
        or busy or itemInFlight or catalogInFlight or generalInFlight or deleteStage or HasPlacementUpdate() then
        return false
    end

    itemInFlight = true
    view.itemCatalogRequest = editor.IsItemCatalogRead(operation)
    UpdateControls()
    local started = editor.Request(operation, args, function(result, value, moduleVersion, message)
        if result == "ERR" and value == "DISABLED" then
            HandleError(operation, value, message, moduleVersion)
        end
        onReply(result, value, moduleVersion, message)
        itemInFlight = false
        view.itemCatalogRequest = nil
        UpdateControls()
        PumpPlacement()
        PumpPreviewName()
        PumpPage()
    end)
    if not started then
        itemInFlight = false
        view.itemCatalogRequest = nil
        UpdateControls()
    end
    return started
end

local function UpdateDisplay()
    local displayID = detail and displays[math.max(1, displayIndex)]
    view.showPortrait(displayID)
    if not detail then
        view.displayLabel:SetText("")
        view.showModel(nil, "Select an NPC")
        return
    end
    if displayIndex == 0 then
        view.displayLabel:SetText("Template default (may vary)")
    else
        view.displayLabel:SetText(("%d of %d  ·  ID %d  ·  Pinned"):format(displayIndex, detail.displayCount, displays[displayIndex]))
    end
    view.showModel(displayID, "No model preview")
end

local function SetCreatureName(name, classification)
    if name then name = name:gsub("|", "||") end
    local heading = name or "Select an NPC"
    if classification == 1 or classification == 2 then
        local star = C_Texture.GetAtlasExists("PetJournal-FavoritesIcon")
            and "|A:PetJournal-FavoritesIcon:13:13:0:0|a" or "|cffffcf56★|r"
        heading = heading .. " " .. star
    end
    view.name:SetText(heading)
    view.modelPanel:SetTitle(name or "Model Preview")
end

local function ClearSelection(nextEntry)
    selected, detail = nil, nil
    displays, nextDisplay, displayIndex = {}, 0, 0
    SetCreatureName()
    view.subtitle:SetText("")
    view.identity:SetText("")
    view.inspector:ShowTemplate(nextEntry)
    for _, button in ipairs(view.rows) do
        button.selected:Hide()
    end
    UpdateDisplay()
end

local function MaxCatalogTop()
    if not catalog then
        return 0
    end
    return math.max(0, (catalog.total or catalog.knownEnd + 1) - visibleRows)
end

local function UpdateRows()
    local maximum = MaxCatalogTop()
    local top = catalog and math.min(catalog.top, maximum) or 0
    if catalog then
        catalog.top = top
    end
    view.settingScroll = true
    if view.scrollMaximum ~= maximum then
        view.scrollBar:SetMinMaxValues(0, maximum)
        view.scrollMaximum = maximum
    end
    if view.scrollBar:GetValue() ~= top then
        view.scrollBar:SetValue(top)
    end
    view.scrollBar:SetEnabled(maximum > 0)
    if view.scrollBar.ScrollUpButton then
        view.scrollBar.ScrollUpButton:SetEnabled(top > 0)
        view.scrollBar.ScrollDownButton:SetEnabled(top < maximum)
    end
    view.settingScroll = false

    local total = catalog and catalog.total
    local shown = 0
    for index, button in ipairs(view.rows) do
        local position = top + index - 1
        local row = catalog and (not total or position < total) and catalog.rows[position] or nil
        button.selected:SetShown(row ~= nil and row.entry == selected)
        if row then
            button.name:SetText(row.name)
            button.id:SetText(tostring(row.entry))
            shown = shown + 1
        end
        button:SetShown(row ~= nil)
    end

    if total then
        local label = catalog.query == "" and (total == 1 and "creature" or "creatures")
            or (total == 1 and "match" or "matches")
        view.total:SetText(("%d %s"):format(total, label))
    elseif catalog and catalog.knownEnd > 0 then
        view.total:SetText(("%d loaded"):format(catalog.knownEnd))
    else
        view.total:SetText("")
    end

    local visibleEnd = math.min(top + visibleRows, total or top + visibleRows)
    if catalog and catalog.error then
        view.catalogStatus:SetText(catalog.error)
    elseif total == 0 then
        view.catalogStatus:SetText("No templates match.")
    elseif catalog and shown < visibleEnd - top then
        view.catalogStatus:SetText("Loading creatures...")
    elseif shown > 0 then
        view.catalogStatus:SetText(("%d–%d"):format(top + 1, visibleEnd))
    else
        view.catalogStatus:SetText("")
    end
end

local function ResetCatalog(query, keepSelection)
    local operation = CatalogOperation()
    catalog = {
        query = query,
        operation = operation,
        revision = 0,
        top = 0,
        rows = {},
        positions = {},
        knownEnd = 0,
        legacyCursors = operation == "NPC_SEARCH" and { [0] = 0 } or nil,
    }
    if not keepSelection then
        ClearSelection()
    end
    UpdateRows()
end

local function ApplyCatalogBatch(state, offset, cursor, value)
    local fields = Fields(value, "|")
    local legacy = state.legacyCursors ~= nil
    local revisioned = state.operation == "NPC_CATALOG_SCROLL"
    local firstRow = revisioned and 4 or (legacy and 2 or 3)
    local nextCursor = UInt(fields[1])
    local rowCount = #fields - firstRow + 1
    local total = not legacy and UInt(fields[2])
    local revision = revisioned and UInt(fields[3])
    local last = offset + rowCount

    if not nextCursor or rowCount < 0 or rowCount > maxSearchRows
        or (nextCursor ~= 0 and (nextCursor <= cursor or rowCount == 0)) then
        return
    end
    if not legacy and (not total or (state.total and state.total ~= total)
        or (rowCount > 0 and last > total)
        or (nextCursor == 0 and last < total)
        or (nextCursor ~= 0 and (nextCursor ~= last or last >= total))) then
        return
    end
    if revisioned and (not revision or revision == 0 or (state.revision ~= 0 and state.revision ~= revision)) then
        return
    end

    local received, seenEntries = {}, {}
    for index = firstRow, #fields do
        local entry, encodedName = fields[index]:match("^(%d+),(.*)$")
        entry = UInt(entry)
        local name = encodedName and DecodeText(encodedName)
        local position = offset + index - firstRow
        local previous = state.rows[position]
        local known = state.positions[entry]
        if not entry or entry == 0 or not name or seenEntries[entry]
            or (previous and previous.entry ~= entry) or (known and known ~= position) then
            return
        end
        seenEntries[entry] = true
        received[#received + 1] = { entry = entry, name = name ~= "" and name or "Unnamed creature" }
    end
    if legacy and nextCursor ~= 0 and received[#received].entry ~= nextCursor then
        return
    end

    state.total = total or state.total
    state.revision = revision or state.revision
    if legacy then
        state.knownEnd = math.max(state.knownEnd, last)
        if nextCursor == 0 then
            state.total = last
        else
            state.legacyCursors[last] = nextCursor
        end
    end

    -- Keep a bounded neighborhood of the viewport, even after a long session.
    local low, high = state.top - cachedRowsBehind, state.top + cachedRowsAhead
    for position, row in pairs(state.rows) do
        if position < low or position > high then
            state.positions[row.entry] = nil
            state.rows[position] = nil
        end
    end
    for index, row in ipairs(received) do
        local position = offset + index - 1
        if position >= low and position <= high then
            state.rows[position] = row
            state.positions[row.entry] = position
        end
    end
    return true
end

local function FindCatalogRequest(state)
    local target = state.top + visibleRows + prefetchRows
    for position = state.top, math.min(target, state.total or target) - 1 do
        if not state.rows[position] then
            if not state.legacyCursors then
                return position, position
            end

            -- Older servers use the final entry ID as a cursor.
            local offset = 0
            for checkpoint in pairs(state.legacyCursors) do
                if checkpoint <= position and checkpoint > offset then
                    offset = checkpoint
                end
            end
            return offset, state.legacyCursors[offset]
        end
    end
end

PumpCatalog = function()
    local state = catalog
    if not state or not Supported(state.operation) or state.error or catalogInFlight or generalInFlight
        or view.activePage ~= 1 or not view.frame:IsShown() or not CanBrowse() then
        return
    end

    local offset, cursor = FindCatalogRequest(state)
    if not offset then
        return
    end

    local now = GetTime()
    if now < nextSearchAt then
        if not catalogTimer then
            catalogTimer = true
            C_Timer.After(nextSearchAt - now, function()
                catalogTimer = nil
                PumpCatalog()
            end)
        end
        return
    end

    local args = { cursor, EncodeQuery(state.query) }
    if state.operation == "NPC_CATALOG_SCROLL" then
        table.insert(args, 2, state.revision)
    end
    nextSearchAt = now + searchInterval
    catalogInFlight = true
    UpdateControls()
    if not editor.Request(state.operation, args, function(result, value, moduleVersion)
        catalogInFlight = nil
        if catalog == state then
            if result == "OK" then
                if ApplyCatalogBatch(state, offset, cursor, value) then
                    state.throttledOffset = nil
                else
                    state.error = "Invalid catalog reply. Scroll or search to retry."
                end
            elseif value == "DISABLED" or value == "FORBIDDEN" then
                HandleError(state.operation, value, nil, moduleVersion)
            elseif value == "CATALOG_CHANGED" then
                ResetCatalog(state.query, true)
            elseif value == "RATE_LIMITED" and state.throttledOffset ~= offset then
                state.throttledOffset = offset
                nextSearchAt = math.max(nextSearchAt, GetTime() + 0.3)
            elseif value ~= "CANCELED" then
                state.error = "Unable to load creatures. Scroll or search to retry."
            end
            UpdateRows()
        end
        UpdateControls()
        if pendingAction then
            local send = pendingAction
            pendingAction = nil
            send()
        else
            PumpPage()
        end
    end) then
        catalogInFlight = nil
        state.error = "Unable to load creatures. Scroll or search to retry."
        UpdateRows()
        UpdateControls()
    end
end

local function ScrollCatalog(top)
    if not catalog or view.settingScroll then
        return
    end
    catalog.top = math.max(0, math.min(math.floor(top + 0.5), MaxCatalogTop()))
    catalog.error, catalog.throttledOffset = nil, nil
    UpdateRows()
    PumpCatalog()
end

local function ScrollWithWheel(_, delta)
    if catalog then
        ScrollCatalog(catalog.top - delta * 3)
    end
end

local function Search(text)
    ResetCatalog(text)
    if generalInFlight then editor.AbandonBackgroundRequest() end
    Notice("Select a template to inspect its appearance.")
    PumpCatalog()
end

local function OnQueryTextChanged(editBox)
    if catalog and catalog.query ~= "" and CanBrowse() and not editBox:GetText():find("[^ ]") then
        Search("")
    end
end

local function RunSearch()
    if not CatalogOperation() or not CanBrowse() then
        return
    end
    local text = view.query:GetText():match("^ *(.-) *$")
    if #text > 48 then
        Notice("Use up to 48 bytes in a search.")
        return
    end
    if text:find("[%z\1-\31\127]") then
        Notice("Searches cannot contain control characters.")
        return
    end
    view.query:ClearFocus()
    Search(text)
end

local function LoadDisplays(index, chosenIndex)
    Request("NPC_DISPLAYS", { selected, index }, "Loading model choices...", function(value)
        local fields = Fields(value, "|")
        local nextIndex = UInt(fields[1])
        local resultCount = #fields - 1
        if not nextIndex or resultCount == 0 or index + resultCount > detail.displayCount
            or (nextIndex ~= 0 and nextIndex ~= index + resultCount) then
            return
        end
        local received = {}
        for field = 2, #fields do
            local displayID = UInt(fields[field])
            if not displayID or displayID == 0 then
                return
            end
            received[#received + 1] = displayID
        end
        for _, displayID in ipairs(received) do
            displays[#displays + 1] = displayID
        end
        nextDisplay, displayIndex = nextIndex, chosenIndex
        UpdateDisplay()
        Notice("Drag to rotate the model. Scroll to zoom.")
        return true
    end)
end

local function SelectRow(index)
    local row = catalog and catalog.rows[catalog.top + index - 1]
    if not CanBrowse() or not row then
        return
    end
    Request("NPC_DETAIL", { row.entry }, "Reading template details...", function(value)
        local fields = Fields(value, "|")
        if #fields ~= 7 or UInt(fields[1]) ~= row.entry then
            return
        end
        local name, subtitle = DecodeText(fields[2], true), DecodeText(fields[3])
        local creatureType, classification, faction, displayCount = UInt(fields[4]), UInt(fields[5]), UInt(fields[6]), UInt(fields[7])
        if not name or not subtitle or not creatureType or not classification or not faction or not displayCount then
            return
        end
        ClearSelection(row.entry)
        selected, detail = row.entry, { displayCount = displayCount }
        UpdateRows()
        view.inspector:SetTemplateName(name ~= "" and name or row.name:gsub("||", "|"), classification)
        view.subtitle:SetText(subtitle)
        local typeName = creatureTypes[creatureType] or "Creature"
        view.identity:SetText(classification == 0 and typeName or (classifications[classification] or "Creature") .. " " .. typeName)
        UpdateDisplay()
        if displayCount > 0 then
            LoadDisplays(0, 0)
        else
            Notice("This template has no available display IDs.")
        end
        return true
    end)
end

local function PickDisplay(index)
    if not detail or index < 0 or index > detail.displayCount then
        return
    end
    if index <= #displays then
        displayIndex = index
        UpdateDisplay()
        UpdateControls()
    elseif nextDisplay ~= 0 then
        LoadDisplays(nextDisplay, index)
    end
end

local function ReadPreview(value, expectedEntry, expectedToken, previousRevision)
    local fields = Fields(value, "|")
    if #fields ~= 8 then
        return
    end
    local token, revision = fields[1], UInt(fields[2])
    local entry, display = UInt(fields[3]), UInt(fields[4])
    local x, y, z, degrees = Coordinate(fields[5]), Coordinate(fields[6]), Coordinate(fields[7]), Coordinate(fields[8])
    if token == "" or token:find("[^%w_-]") or (expectedToken and token ~= expectedToken)
        or not revision or revision == 0 or (previousRevision and revision ~= previousRevision + 1)
        or entry ~= expectedEntry or not display or not x or not y or not z or not degrees then
        return
    end
    return token, revision, ("Preview  %0.2f, %0.2f, %0.2f   Facing  %0.1f°"):format(x, y, z, degrees)
end

local function StartPreview()
    if not detail or preview then
        return
    end
    local entry = selected
    local args = { entry, displays[displayIndex] or 0 }
    if Supported("PREVIEW_NAME") then
        if not previewStartUnconfirmed then previewStartName = view.inspector:SaveName() end
        if previewStartName then args[3] = EncodeQuery(previewStartName) end
    end
    local startedName = previewStartName or "-"
    Request("PREVIEW_START", args, "Placing a preview in front of you...", function(value)
        local token, revision, position = ReadPreview(value, entry)
        if not token then
            return
        end
        local origin = { 0, 0, 0, 0 }
        local acknowledged = revision == 1 or not Supported("PREVIEW_SET")
        preview = {
            token = token, revision = revision, entry = entry, desired = acknowledged and origin or nil,
            confirmed = acknowledged and origin or nil, adjustmentBlocked = not acknowledged,
            position = position, requestedName = startedName,
        }
        previewStartUnconfirmed, previewStartName = false, nil
        if not Supported("PREVIEW_SET") then
            Notice("Update the worldserver to use placement sliders.")
        elseif not acknowledged then
            Notice("Preview recovered. Use Reset Position to restore the slider offsets.")
        else
            Notice(position)
        end
        return true
    end)
end

PumpPlacement = function()
    local current = preview
    if busy or not HasPlacementUpdate() then
        return
    end

    local now = GetTime()
    if now < nextPlacementAt then
        if not placementTimer then
            placementTimer = true
            C_Timer.After(nextPlacementAt - now, function()
                placementTimer = nil
                PumpPlacement()
            end)
        end
        return
    end

    -- A retry must recover the original revision and offsets before newer input can be sent.
    local change = current.adjustment or { revision = current.revision, offsets = current.desired, retries = 0 }
    current.adjustment = change
    local offsets = change.offsets
    nextPlacementAt = now + placementInterval
    Request("PREVIEW_SET", { current.token, change.revision, offsets[1], offsets[2], offsets[3], offsets[4] },
        "Applying placement...", function(value)
        local token, revision, position = ReadPreview(value, current.entry, current.token, change.revision)
        if not token or current ~= preview then
            return
        end
        -- The acknowledged world height can change with the terrain. Elevation here is ground clearance.
        current.revision, current.confirmed, current.position = revision, offsets, position
        current.adjustment, current.adjustmentBlocked = nil, nil
        Notice(position)
        return true
    end)
end

PumpPreviewName = function()
    local current = preview
    if busy or itemInFlight or not Supported("PREVIEW_NAME") or not current or current.stale or current.saveUnconfirmed or current.cancelUnconfirmed
        or current.adjustment or not SameOffsets(current.desired, current.confirmed) or view.placementControls:IsEditing() then
        return
    end

    local name = view.inspector:SaveName() or "-"
    if name == current.requestedName then return end
    current.requestedName = name
    Request("PREVIEW_NAME", { current.token, EncodeQuery(name) }, "Updating the preview name...", function(value)
        if value ~= "NAME_READY" or current ~= preview then return end
        Notice(current.position)
        return true
    end)
end

local function SetPlacementOffsets(offsets)
    if not CanAdjustPlacement() then
        return
    end
    preview.desired = offsets
    if preview.adjustmentBlocked then
        preview.adjustmentBlocked = nil
        if preview.adjustment then
            preview.adjustment.retries = 0
        end
    end
    UpdateControls()
    PumpPlacement()
    PumpPreviewName()
end

local function SetPlacementValue(index, value)
    if not CanAdjustPlacement() or not preview.desired then
        return
    end
    local offsets = { unpack(preview.desired) }
    offsets[index] = value
    SetPlacementOffsets(offsets)
end

local function UpdateInteraction()
    UpdateControls()
    PumpPlacement()
    PumpPreviewName()
end

local function ResetPlacement()
    SetPlacementOffsets({ 0, 0, 0, 0 })
end

local function CancelPreview()
    if not preview then
        if CanCancelDraft() then
            view.inspector:DiscardDraft()
            if generalInFlight then editor.AbandonBackgroundRequest() end
            Notice("Creature changes discarded.")
            UpdateControls()
        end
        return
    end
    Request("PREVIEW_CANCEL", { preview.token }, "Removing the preview...", function(value)
        if value ~= "CANCELED" then
            return
        end
        preview = nil
        view.inspector:DiscardDraft()
        Notice("Preview canceled.")
        return true
    end)
end

local function SaveSpawn()
    if not CanSavePlacement() then
        return
    end
    local args = { preview.token, preview.revision }
    local entry = selected
    local respawn = view.inspector:SaveRespawnSeconds()
    local corpseDecay = view.inspector:SaveCorpseDecaySeconds()
    local combat = view.inspector:SaveCombatArguments()
    local name = view.inspector:SaveName()
    local draftRevision = view.inspector:RespawnDraftRevision()
    local stats = view.inspector:SaveArguments()
    if name and not combat then combat = { "-", "-", "-" } end
    if (respawn or corpseDecay or combat) and not stats then stats = { "-", "-", "-", "-" } end
    for _, value in ipairs(stats or {}) do
        args[#args + 1] = value
    end
    if respawn or corpseDecay or combat then args[#args + 1] = respawn or "-" end
    if corpseDecay or combat then args[#args + 1] = corpseDecay or "-" end
    for _, value in ipairs(combat or {}) do
        args[#args + 1] = value
    end
    if name then args[#args + 1] = EncodeQuery(name) end

    local function Saved(spawnID, extra)
        preview = nil
        view.inspector:RememberSavedStats()
        local message = "Saved spawn " .. spawnID .. "." .. (extra or "")
        if not Supported("SPAWN_RESPAWN") then
            if respawn then view.inspector:ConfirmSavedRespawn(entry, respawn, draftRevision) end
            Notice(message)
            return
        end

        local unconfirmed = message .. " Respawn Time could not be confirmed."
        Request("SPAWN_RESPAWN", { spawnID }, message .. " Checking Respawn Time...", function(value)
            local fields = Fields(value, "|")
            local seconds = #fields == 3 and UInt(fields[3])
            if not seconds or fields[1] ~= spawnID or UInt(fields[2]) ~= entry then
                Notice(unconfirmed)
                return true
            end
            view.inspector:ConfirmSavedRespawn(entry, seconds, draftRevision)
            Notice(respawn and seconds ~= respawn and (message .. (" Respawn Time now reads %d seconds."):format(seconds)) or message)
            return true
        end, function(value, localMessage, moduleVersion)
            if value == "DISABLED" or value == "FORBIDDEN" then
                HandleError("SPAWN_RESPAWN", value, localMessage, moduleVersion)
            else
                Notice(unconfirmed)
            end
        end)
    end

    Request("SPAWN_SAVE", args, "Saving the spawn...", function(value)
        local spawnID = SpawnID(value)
        if not spawnID then return end
        Saved(spawnID)
        PlayKit(SOUNDKIT.IG_MAINMENU_OPTION)
        return true
    end, function(value, localMessage, moduleVersion)
        local fields = Fields(value, "|")
        local spawnID = #fields == 2 and SpawnID(fields[2])
        if fields[1] == "SAVED_WITHOUT_LIVE_SPAWN" and spawnID then
            Saved(spawnID, " It could not be loaded in the world.")
        else
            HandleError("SPAWN_SAVE", value, localMessage, moduleVersion)
        end
    end)
end

local function StageDelete()
    Request("DELETE_STAGE", nil, "Checking the creature you are targeting...", function(value)
        local fields = Fields(value, "|")
        if #fields ~= 8 or fields[1] == "" or fields[1]:find("[^%w_-]") then
            return
        end
        local spawnID, entry, map = SpawnID(fields[2]), UInt(fields[3]), UInt(fields[4])
        local x, y, z = Coordinate(fields[5]), Coordinate(fields[6]), Coordinate(fields[7])
        local name = DecodeText(fields[8])
        if not spawnID or not entry or not map or not x or not y or not z or not name then
            return
        end
        deleteStage = { token = fields[1], spawnID = spawnID }
        view.deleteSummary:SetText(("%s\nSpawn %s   NPC %d   Map %d\n%.2f, %.2f, %.2f"):format(name, spawnID, entry, map, x, y, z))
        view.confirmation:Show()
        Notice("Review the selected permanent spawn before deleting it.")
        return true
    end)
end

local function ConfirmDelete()
    if not deleteStage then
        return
    end
    Request("DELETE_CONFIRM", { deleteStage.token }, "Deleting the spawn...", function(value)
        local spawnID = SpawnID(value)
        if spawnID ~= deleteStage.spawnID then
            return
        end
        ClearDelete()
        Notice("Deleted spawn " .. spawnID .. ".")
        return true
    end)
end

local function ToggleModelPreview()
    view.layout:TogglePreview()
end

local function CreateModelPreview()
    local panel = CreateFrame("Frame", "WoWEditorModelPreview", UIParent, "ButtonFrameTemplate")
    view.modelPanel = panel
    panel:SetFrameStrata("DIALOG")
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:SetMovable(true)
    ButtonFrameTemplate_HidePortrait(panel)
    panel:SetTitleOffsets(32, -32)
    local titleText = panel:GetTitleText()
    titleText:SetWordWrap(false)
    titleText:SetMaxLines(1)
    panel:Hide()
    panel.CloseButton:SetScript("OnClick", ToggleModelPreview)

    local title = CreateFrame("Frame", "WoWEditorModelPreviewTitle", panel)
    title:SetPoint("TOPLEFT", 7, -3)
    title:SetPoint("TOPRIGHT", -31, -3)
    title:SetHeight(24)
    title:EnableMouse(true)
    title:RegisterForDrag("LeftButton")

    local viewport = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
    viewport:SetPoint("TOPLEFT", 10, -31)
    viewport:SetPoint("BOTTOMRIGHT", -10, 48)
    Texture(viewport, "BACKGROUND", nil, 0.13, 0.091, 0.059, 1)
    local render = AddModel(viewport)
    local wantedDisplay, wantedMessage
    view.showModel = function(displayID, message)
        wantedDisplay, wantedMessage = displayID, message
        if panel:IsVisible() then render(wantedDisplay, wantedMessage) end
    end
    panel:SetScript("OnShow", function() render(wantedDisplay, wantedMessage) end)

    view.displayPrev = Button(panel, 0, 0, 32, "<", function() PickDisplay(displayIndex - 1) end)
    view.displayPrev:ClearAllPoints()
    view.displayPrev:SetPoint("BOTTOMLEFT", 11, 20)
    view.displayNext = Button(panel, 0, 0, 32, ">", function() PickDisplay(displayIndex + 1) end)
    view.displayNext:ClearAllPoints()
    view.displayNext:SetPoint("BOTTOMRIGHT", -11, 20)
    view.displayLabel = AddLabel(panel, "GameFontHighlightSmall", 0, 0, "")
    view.displayLabel:ClearAllPoints()
    view.displayLabel:SetPoint("LEFT", view.displayPrev, "RIGHT", 5, 0)
    view.displayLabel:SetPoint("RIGHT", view.displayNext, "LEFT", -5, 0)
    view.displayLabel:SetJustifyH("CENTER")
    view.displayLabel:SetWordWrap(true)

    local grip = CreateFrame("Button", "WoWEditorModelPreviewResize", panel)
    grip:SetPoint("BOTTOMRIGHT", -1, 1)
    grip:SetSize(17, 17)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    view.layout = editor.CreateWindowLayout(view.frame, panel, title, grip)
end

local function MaskPortrait(button, texture)
    local mask = button:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(texture)
    texture:AddMaskTexture(mask)
end

local function ShowPortraitTooltip()
    GameTooltip:SetText(view.modelPanel:IsShown() and "Hide Model Preview" or "Show Model Preview")
    GameTooltip:Show()
end

local function HidePortraitTooltip(button)
    if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
end

local function CreateCreaturePortrait(parent)
    local button = CreateFrame("Button", "WoWEditorCreaturePortrait", parent)
    button:SetSize(64, 64)
    button:SetPoint("TOPRIGHT", -17, -12)
    button:SetScript("OnClick", function(self)
        ToggleModelPreview()
        if GameTooltip:IsOwned(self) and GameTooltip:IsShown() then ShowPortraitTooltip() end
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        ShowPortraitTooltip()
    end)
    button:SetScript("OnLeave", HidePortraitTooltip)
    button:SetScript("OnHide", HidePortraitTooltip)

    local ring = button:CreateTexture(nil, "BACKGROUND")
    ring:SetAllPoints()
    ring:SetTexture("Interface\\Common\\Portrait-Ring-WithBG")
    -- The ring occupies the center of its native texture.
    ring:SetTexCoord(0.25, 0.75, 0.25, 0.75)
    MaskPortrait(button, ring)

    local portrait = button:CreateTexture("WoWEditorCreaturePortraitImage", "ARTWORK")
    portrait:SetSize(50, 50)
    portrait:SetPoint("CENTER")
    MaskPortrait(button, portrait)

    button:SetHighlightTexture("Interface\\Common\\Portrait-Ring-WithBG-Highlight", "ADD")
    local highlight = button:GetHighlightTexture()
    highlight:SetTexCoord(0.25, 0.75, 0.25, 0.75)
    highlight:SetAlpha(0.16)

    local placeholder = "Interface\\Icons\\INV_Misc_QuestionMark"
    local lastDisplayID
    portrait:SetTexture(placeholder)
    return function(displayID)
        if lastDisplayID == displayID then return end
        lastDisplayID = displayID
        portrait:SetTexture(placeholder)
        if displayID and type(SetPortraitTextureFromCreatureDisplayID) == "function" then
            pcall(SetPortraitTextureFromCreatureDisplayID, portrait, displayID)
        end
    end
end

local function RefreshCreatureCatalog()
    if not catalog or catalog.operation ~= CatalogOperation() then
        Search(catalog and catalog.query or "")
    else
        catalog.error, catalog.throttledOffset = nil, nil
        UpdateRows()
        PumpCatalog()
    end
    UpdateControls()
end

local function SelectWorkspacePage(index)
    if index == view.activePage or (index == 2 and not view.itemTab:IsShown()) then return end
    if deleteStage or busy == "DELETE_STAGE" or busy == "DELETE_CONFIRM" then return end

    view.activePage = index
    if index == 2 then
        view.query:ClearFocus()
        view.placementControls:FinishEditing()
        view.inspector:FinishEditing()
    else
        view.itemMaker:FinishEditing()
        view.itemMaker:SetActive(false)
    end
    view.creaturesPage:SetShown(index == 1)
    view.itemsPage:SetShown(index == 2)
    view.layout:SetPreviewSuppressed(index == 2)
    PanelTemplates_SetTab(view.frame, index)
    PlayKit(SOUNDKIT.IG_CHARACTER_INFO_TAB)
    if view.frame:IsShown() then
        if index == 1 then
            RefreshCreatureCatalog()
        else
            view.itemMaker:SetActive(true)
            UpdateControls()
            PumpPage()
        end
    end
end

local function UpdateItemAvailability()
    local available = Supported("ITEM_CATALOG") and Supported("ITEM_DETAIL")
        and Supported("ITEM_PREVIEW") and Supported("ITEM_PUBLISH")
    local appearanceBrowsing = Supported("ITEM_DONORS") and Supported("ITEM_APPEARANCES")
    if available and not view.itemMaker then
        view.itemMaker = editor.CreateItemMaker(view.itemsPage, RequestItem, function(message)
            view.itemNotice:SetText(message)
        end, Supported("ITEM_DONORS"), Supported("ITEM_DONORS") and Supported("ITEM_ICONS"), appearanceBrowsing)
    elseif available then
        view.itemMaker:SetDonorBrowsingAvailable(Supported("ITEM_DONORS"))
        view.itemMaker:SetIndependentAppearanceAvailable(Supported("ITEM_DONORS") and Supported("ITEM_ICONS"))
        view.itemMaker:SetAppearanceBrowsingAvailable(appearanceBrowsing)
    elseif view.activePage == 2 then
        SelectWorkspacePage(1)
    end
    view.itemTab:SetShown(not not available)
    PanelTemplates_SetNumTabs(view.frame, available and 2 or 1)
    PanelTemplates_SetTab(view.frame, view.activePage)
end

local function CreateWorkspace()
    local combatHeight = Supported("NPC_COMBAT_DEFAULTS") and 54 or 0
    local frame = CreateFrame("Frame", "WoWEditorWorkspace", UIParent, "ButtonFrameTemplate")
    frame:SetSize(workspaceWidth, workspaceHeight + combatHeight)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetTitle("WoW Editor")
    ButtonFrameTemplate_HidePortrait(frame)
    frame:Hide()
    table.insert(UISpecialFrames, frame:GetName())

    local creaturesTab = CreateFrame("Button", frame:GetName() .. "Tab1", frame, "PanelTabButtonTemplate")
    creaturesTab:SetID(1)
    creaturesTab:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 18, 9)
    creaturesTab:SetText("Creatures")
    creaturesTab:SetScript("OnClick", function() SelectWorkspacePage(1) end)
    local itemTab = CreateFrame("Button", frame:GetName() .. "Tab2", frame, "PanelTabButtonTemplate")
    itemTab:SetID(2)
    itemTab:SetPoint("TOPLEFT", creaturesTab, "TOPRIGHT", 3, 0)
    itemTab:SetText("Items")
    itemTab:SetScript("OnClick", function() SelectWorkspacePage(2) end)
    itemTab:Hide()
    frame.Tabs = { creaturesTab, itemTab }
    PanelTemplates_SetNumTabs(frame, 1)
    PanelTemplates_SetTab(frame, 1)

    local creaturesPage = CreateFrame("Frame", "WoWEditorCreaturesPage", frame)
    creaturesPage:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    creaturesPage:SetSize(frame:GetWidth(), frame:GetHeight())
    local itemsPage = CreateFrame("Frame", "WoWEditorItemsPage", frame)
    itemsPage:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -53)
    itemsPage:SetSize(workspaceWidth - 24, 385 + combatHeight)
    itemsPage:Hide()

    local left = CreateFrame("Frame", nil, creaturesPage, "InsetFrameTemplate")
    left:SetPoint("TOPLEFT", 12, -53)
    left:SetSize(303, 385 + combatHeight)
    Texture(left, "BACKGROUND", "spellbook-Page-Left-C60", 0.78, 0.65, 0.45, 1)
    local right = CreateFrame("Frame", nil, creaturesPage, "InsetFrameTemplate")
    right:SetPoint("TOPLEFT", 323, -53)
    right:SetSize(477, 385 + combatHeight)
    Texture(right, "BACKGROUND", "QuestBG-Parchment", 0.79, 0.66, 0.47, 1)

    view = {
        frame = frame, rows = {}, activeTab = "GENERAL", activePage = 1,
        creaturesPage = creaturesPage, itemsPage = itemsPage, itemTab = itemTab,
    }
    CreateModelPreview()
    view.connection = Button(frame, 684, -27, 108, "Connection", function()
        frame:Hide()
        editor.AbandonBackgroundRequest()
        editor.ShowConnection(true)
    end)
    view.notice = AddLabel(creaturesPage, "GameFontHighlight", 19, -449 - combatHeight, "")
    view.notice:SetPoint("TOPRIGHT", -19, -449 - combatHeight)
    view.notice:SetWordWrap(true)
    view.itemNotice = AddLabel(itemsPage, "GameFontHighlight", 7, -396 - combatHeight, "")
    view.itemNotice:SetPoint("TOPRIGHT", -7, -396 - combatHeight)
    view.itemNotice:SetWordWrap(true)

    AddLabel(left, "GameFontNormalLarge", 16, -13, "NPC Templates", true)
    view.total = AddLabel(left, "GameFontNormalSmall", 173, -18, "", true)
    view.total:SetWidth(113)
    view.total:SetJustifyH("RIGHT")
    view.query = CreateFrame("EditBox", nil, left, "SearchBoxTemplate")
    view.query:SetPoint("TOPLEFT", 16, -43)
    view.query:SetSize(184, 23)
    view.query:SetAutoFocus(false)
    view.query:SetMaxLetters(48)
    view.query:SetScript("OnEnterPressed", RunSearch)
    view.query:SetScript("OnEscapePressed", view.query.ClearFocus)
    -- Keep the native clear button and search box decoration in sync with text changes.
    view.query:HookScript("OnTextChanged", OnQueryTextChanged)
    view.search = Button(left, 209, -43, 75, "Search", RunSearch)

    local scroll = CreateFrame("Frame", "WoWEditorTemplateScroll", left)
    scroll:SetSize(248, visibleRows * rowHeight)
    scroll:SetPoint("TOPLEFT", 16, -79)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", ScrollWithWheel)

    local scrollBar = CreateFrame("Slider", "WoWEditorTemplateScrollBar", left, "UIPanelScrollBarTemplate")
    scrollBar:SetScript("OnValueChanged", function(_, value) ScrollCatalog(value) end)
    scrollBar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 6, -16)
    scrollBar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 6, 16)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetValueStep(1)
    scrollBar:SetObeyStepOnDrag(true)
    scrollBar.scrollStep = 1
    scrollBar:EnableMouseWheel(true)
    scrollBar:SetScript("OnMouseWheel", ScrollWithWheel)
    view.scrollBar = scrollBar

    for index = 1, visibleRows do
        local button = CreateFrame("Button", nil, scroll)
        button:SetSize(248, rowHeight)
        button:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
        Texture(button, "HIGHLIGHT", nil, 0.69, 0.49, 0.24, 0.24)
        button.selected = Texture(button, "BACKGROUND", nil, 0.49, 0.28, 0.10, 0.33)
        button.selected:Hide()
        button.name = AddLabel(button, "GameFontNormal", 7, -6, "", true)
        button.name:SetSize(167, 24)
        button.name:SetWordWrap(false)
        button.id = AddLabel(button, "GameFontNormalSmall", 180, -10, "", true)
        button.id:SetWidth(61)
        button.id:SetJustifyH("RIGHT")
        local line = button:CreateTexture(nil, "BORDER")
        line:SetPoint("BOTTOMLEFT", 0, 0)
        line:SetPoint("BOTTOMRIGHT", 0, 0)
        line:SetHeight(1)
        line:SetColorTexture(0.38, 0.21, 0.10, 0.27)
        button:EnableMouseWheel(true)
        button:SetScript("OnMouseWheel", ScrollWithWheel)
        button:SetScript("OnClick", function() SelectRow(index) end)
        button:Hide()
        view.rows[index] = button
    end
    view.catalogStatus = AddLabel(left, "GameFontNormalSmall", 16, -87 - visibleRows * rowHeight, "", true)
    view.catalogStatus:SetWidth(271)
    view.catalogStatus:SetJustifyH("CENTER")

    view.showPortrait = CreateCreaturePortrait(right)
    local headerTextWidth = 367
    view.name = AddLabel(right, "GameFontNormalLarge", 17, -17, "", true)
    view.name:SetWidth(headerTextWidth)
    view.name:SetWordWrap(true)
    view.name:SetNonSpaceWrap(true)
    view.identity = AddLabel(right, "GameFontNormal", 17, -51, "", true)
    view.identity:ClearAllPoints()
    view.identity:SetPoint("TOPLEFT", view.name, "BOTTOMLEFT", 0, -10)
    view.identity:SetWidth(298)
    view.identity:SetWordWrap(true)
    view.subtitle = AddLabel(right, "GameFontNormalSmall", 17, -102, "", true)
    view.subtitle:ClearAllPoints()
    view.subtitle:SetPoint("TOPLEFT", view.identity, "BOTTOMLEFT", 0, -8)
    view.subtitle:SetWidth(headerTextWidth)
    view.subtitle:SetWordWrap(true)
    view.subtitle:SetNonSpaceWrap(true)

    local properties = CreateFrame("Frame", "WoWEditorCreatureProperties", right)
    properties:SetPoint("TOPLEFT", view.subtitle, "BOTTOMLEFT", 0, -13)
    properties:SetSize(443, 200 + combatHeight)
    properties.minTabWidth = 92

    local generalPanel = CreateFrame("Frame", "WoWEditorGeneralPanel", properties)
    local positionPanel = CreateFrame("Frame", "WoWEditorPositionPanel", properties)
    local sections = {
        { key = "GENERAL", label = "General", panel = generalPanel },
        { key = "POSITION", label = "Position", panel = positionPanel },
    }
    local function SelectPropertyTab(index)
        local section = sections[index]
        if view.activeTab == section.key then return end
        if view.activeTab == "POSITION" then
            view.placementControls:FinishEditing()
            view.inspector:FinishNameEditing()
        else
            view.inspector:FinishEditing()
        end
        view.activeTab = section.key
        for _, property in ipairs(sections) do
            property.panel:SetShown(property == section)
        end
        PanelTemplates_SetTab(properties, index)
        PlayKit(SOUNDKIT.IG_CHARACTER_INFO_TAB)
        UpdateControls()
    end

    properties.Tabs = {}
    for index, section in ipairs(sections) do
        section.panel:SetPoint("TOPLEFT", 0, -32)
        section.panel:SetSize(443, 168 + (section.key == "GENERAL" and combatHeight or 0))
        section.panel:SetShown(section.key == view.activeTab)
        local tab = CreateFrame("Button", "WoWEditorInspector" .. section.label, properties, "PanelTopTabButtonTemplate")
        local previous = properties.Tabs[index - 1]
        if previous then
            tab:SetPoint("TOPLEFT", previous, "TOPRIGHT", 10, 0)
        else
            tab:SetPoint("TOPLEFT", 0, 0)
        end
        tab:SetText(section.label)
        tab:SetScript("OnClick", function() SelectPropertyTab(index) end)
        properties.Tabs[index] = tab
    end
    PanelTemplates_SetNumTabs(properties, #sections)
    PanelTemplates_SetTab(properties, 1)

    view.inspector = editor.CreateCreatureInspector(generalPanel, RequestGeneral, UpdateInteraction, Notice, {
        parent = right, label = view.name, width = headerTextWidth, render = SetCreatureName,
    })
    view.placementControls = editor.CreatePlacementControls(positionPanel, SetPlacementValue, UpdateInteraction, ResetPlacement, Notice)

    local toolbar = CreateFrame("Frame", "WoWEditorCreatureActions", right)
    toolbar:SetPoint("BOTTOMLEFT", 17, 13)
    toolbar:SetSize(443, 24)
    local divider = toolbar:CreateTexture(nil, "BORDER")
    divider:SetPoint("BOTTOMLEFT", toolbar, "TOPLEFT", 0, 8)
    divider:SetPoint("BOTTOMRIGHT", toolbar, "TOPRIGHT", 0, 8)
    divider:SetHeight(1)
    divider:SetColorTexture(0.39, 0.24, 0.12, 0.65)
    view.place = Button(toolbar, 0, 0, 107, "Preview NPC", StartPreview)
    view.save = Button(toolbar, 112, 0, 107, "Save", SaveSpawn)
    view.cancel = Button(toolbar, 224, 0, 107, "Cancel", CancelPreview)
    view.delete = Button(toolbar, 336, 0, 107, "Delete Spawn", StageDelete)

    local confirmation = CreateFrame("Frame", "WoWEditorDeleteConfirmation", frame, "ButtonFrameTemplate")
    confirmation:SetFrameStrata("FULLSCREEN_DIALOG")
    confirmation:SetPoint("CENTER")
    confirmation:SetSize(384, 176)
    confirmation:SetTitle("Delete Permanent Spawn")
    ButtonFrameTemplate_HidePortrait(confirmation)
    confirmation:EnableMouse(true)
    confirmation.CloseButton:Hide()
    confirmation:Hide()
    view.confirmation = confirmation
    view.deleteSummary = AddLabel(confirmation, "GameFontHighlight", 18, -47, "")
    view.deleteSummary:SetPoint("TOPRIGHT", -18, -47)
    view.deleteSummary:SetSpacing(4)
    view.confirmDelete = Button(confirmation, 177, -129, 130, "Confirm Delete", ConfirmDelete)
    view.closeDelete = Button(confirmation, 57, -129, 110, "Cancel", function()
        ClearDelete()
        Notice("Delete canceled.")
        UpdateControls()
    end)

    frame:SetScript("OnShow", function()
        view.layout:Refresh()
        if view.activePage == 2 then view.itemMaker:SetActive(true) end
        PlayKit(SOUNDKIT.IG_SPELLBOOK_OPEN)
    end)
    frame:HookScript("OnHide", function()
        if view.activePage == 2 then
            view.itemMaker:FinishEditing()
            view.itemMaker:SetActive(false)
        else
            view.inspector:FinishNameEditing()
        end
        view.layout:Refresh()
        PlayKit(SOUNDKIT.IG_SPELLBOOK_CLOSE)
    end)
    ClearSelection()
    UpdateControls()
end

local function ShowWorkspace()
    view.frame:Show()
    if view.activePage == 1 then
        RefreshCreatureCatalog()
    else
        UpdateControls()
        PumpPage()
    end
end

function editor.CheckCapabilities()
    editor.Request("GET_EDITOR_CAPABILITIES", nil, function(result, value, moduleVersion)
        if result == "ERR" and value == "UNKNOWN_OPERATION" then
            editor.Log("This server supports connection diagnostics.")
            return
        end
        if result == "ERR" and value == "DISABLED" then
            editor.ShowDisabled(moduleVersion, editor.IsConnectionShown())
            return
        end
        if result == "ERR" and value == "FORBIDDEN" then
            editor.ShowForbidden(moduleVersion, editor.IsConnectionShown())
            return
        end
        if result ~= "OK" then
            editor.Log("Could not read editor capabilities.")
            return
        end
        local discovered = {}
        for _, operation in ipairs(Fields(value, ",")) do
            discovered[operation] = true
        end
        local major, minor, patch = moduleVersion:match("^(%d+)%.(%d+)%.(%d+)$")
        major, minor, patch = tonumber(major), tonumber(minor), tonumber(patch)
        if discovered.RSP and major then
            if major > 0 or minor > 2 or (minor == 2 and patch >= 1) then
                discovered.NPC_RESPAWN, discovered.SPAWN_RESPAWN = true, true
                discovered.NPC_CORPSE = major > 0 or minor > 2 or patch >= 2
                discovered.NPC_COMBAT_DEFAULTS = major > 0 or minor > 2 or patch >= 3
            end
        end
        if not ((discovered.NPC_CATALOG_SCROLL or discovered.NPC_CATALOG or discovered.NPC_SEARCH)
            and discovered.NPC_DETAIL and discovered.NPC_DISPLAYS) then
            editor.Log("The server has no NPC catalogue.")
            return
        end
        local function OpenWorkspace()
            capabilities = discovered
            if not view then
                CreateWorkspace()
            end
            UpdateItemAvailability()
            if editor.IsConnectionShown() then
                editor.ShowConnection(false)
                ShowWorkspace()
            end
        end

        local function DiscoverItemMaker()
            if not (major and (major > 0 or minor > 2 or (minor == 2 and patch >= 7))) then
                OpenWorkspace()
                return
            end
            if not editor.Request("GET_ITEM_MAKER_CAPABILITIES", nil, function(itemResult, itemValue, itemVersion)
                if itemResult == "ERR" and itemValue == "DISABLED" then
                    editor.ShowDisabled(itemVersion, editor.IsConnectionShown())
                    return
                end
                if itemResult == "OK" then
                    for _, operation in ipairs(Fields(itemValue, ",")) do
                        if operation:sub(1, 5) == "ITEM_" then discovered[operation] = true end
                    end
                end
                OpenWorkspace()
            end) then
                OpenWorkspace()
            end
        end

        local function DiscoverStatRanges()
            if not (discovered.NPC_STATS and major and (major > 0 or minor > 2 or (minor == 2 and patch >= 6))) then
                DiscoverItemMaker()
                return
            end
            if not editor.Request("GET_STAT_RANGE_CAPABILITIES", nil, function(rangeResult, rangeValue, rangeVersion)
                if rangeResult == "ERR" and rangeValue == "DISABLED" then
                    editor.ShowDisabled(rangeVersion, editor.IsConnectionShown())
                    return
                end
                if rangeResult == "ERR" and rangeValue == "FORBIDDEN" then
                    editor.ShowForbidden(rangeVersion, editor.IsConnectionShown())
                    return
                end
                if rangeResult == "OK" then
                    local rangeCapabilities = {}
                    for _, operation in ipairs(Fields(rangeValue, ",")) do
                        rangeCapabilities[operation] = true
                    end
                    discovered.STAT_RANGES = rangeCapabilities.STAT_RANGES and rangeCapabilities.NPC_STATS_RANGE and rangeCapabilities.NPC_COMBAT_RANGE
                end
                DiscoverItemMaker()
            end) then
                DiscoverItemMaker()
            end
        end

        if major and (major > 0 or minor > 2 or (minor == 2 and patch >= 4))
            and editor.Request("GET_NAME_CAPABILITIES", nil, function(nameResult, nameValue, nameVersion)
                if nameResult == "ERR" and nameValue == "DISABLED" then
                    editor.ShowDisabled(nameVersion, editor.IsConnectionShown())
                    return
                end
                if nameResult == "ERR" and nameValue == "FORBIDDEN" then
                    editor.ShowForbidden(nameVersion, editor.IsConnectionShown())
                    return
                end
                if nameResult == "OK" and nameValue == "SPAWN_NAME" then
                    discovered.SPAWN_NAME = true
                    local nameMajor, nameMinor, namePatch = nameVersion:match("^(%d+)%.(%d+)%.(%d+)$")
                    nameMajor, nameMinor, namePatch = tonumber(nameMajor), tonumber(nameMinor), tonumber(namePatch)
                    discovered.PREVIEW_NAME = nameMajor and (nameMajor > 0 or nameMinor > 2 or (nameMinor == 2 and namePatch >= 5))
                end
                DiscoverStatRanges()
            end) then
            return
        end
        DiscoverStatRanges()
    end)
end

function editor.ToggleWorkspace()
    if not capabilities or editor.IsConnectionShown() then
        return false
    end
    if view.frame:IsShown() then
        view.frame:Hide()
    else
        ShowWorkspace()
    end
    return true
end

function editor.ResetCapabilities()
    capabilities = nil
end

local inspectorEvents = CreateFrame("Frame")
inspectorEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
inspectorEvents:RegisterEvent("ZONE_CHANGED_NEW_AREA")
inspectorEvents:RegisterEvent("ZONE_CHANGED")
inspectorEvents:RegisterEvent("ZONE_CHANGED_INDOORS")
inspectorEvents:RegisterEvent("DISPLAY_SIZE_CHANGED")
inspectorEvents:RegisterEvent("UI_SCALE_CHANGED")
inspectorEvents:SetScript("OnEvent", function(_, event)
    if not view then return end
    if event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" then
        C_Timer.After(0, function() view.layout:Refresh() end)
        return
    end
    generalContextChanged = true
    UpdateControls()
end)
