local _, editor = ...

local movementSteps = { "0.1", "0.5", "1", "5" }
local rotationSteps = { "5", "15", "45" }
local creatureTypes = {
    "Beast", "Dragonkin", "Demon", "Elemental", "Giant", "Undead", "Humanoid", "Critter",
    "Mechanical", "Unspecified", "Totem", "Non-combat Pet", "Gas Cloud", "Wild Pet", "Aberration",
}
local classifications = { [0] = "Normal", "Elite", "Rare Elite", "Obsolete", "Rare", "Trivial", "Minor" }
local movementStep, rotationStep = 3, 2
local maxSearchRows = 12
local rowHeight = 31
local workspaceWidth, workspaceHeight = 812, 580
local searchInterval = 0.25
local capabilities
local view
local busy = false
local reloadCatalog = true
local nextSearchAt = 0
local queuedSearch
local clearQueued = false
local RestoreFullCatalog
local query = ""
local rows, cursors = {}, { 0 }
local page, nextCursor = 1, 0
local selected, detail, preview, deleteStage
local previewStartUnconfirmed = false
local displays, nextDisplay, displayIndex = {}, 0, 0

local errors = {
    BAD_REQUEST = "The server rejected the request.",
    BUSY = "The server is still finishing an editor operation. Try again shortly.",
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
    INVALID_CONTEXT = "This operation is unavailable at your current location or in your current state.",
    INVALID_DISPLAY = "That display is unavailable for this template.",
    INVALID_TEMPLATE = "That NPC template is unavailable for placement.",
    NO_SAFE_POSITION = "No suitable position was found. Try from another spot.",
    NOT_FOUND = "This NPC template is no longer available.",
    PENDING = "The server is still working. Wait before retrying the same action.",
    PHASE_UNSUPPORTED = "Saving requires the default outdoor phase and terrain here.",
    PREVIEW_ACTIVE = "The server already has a preview for you.",
    PREVIEW_FAILED = "The server could not create or update the preview.",
    PREVIEW_LOST = "The preview is no longer present.",
    RATE_LIMITED = "The server is receiving requests too quickly. Try again shortly.",
    RESPONSE_TOO_LARGE = "The server response exceeded the addon message limit.",
    SELECT_PERSISTENT_CREATURE = "Target a permanent creature in the world first.",
    STALE_DELETE = "The delete confirmation expired or the spawn changed. Target it again.",
    STALE_PREVIEW = "The preview expired or is no longer available.",
    STALE_REVISION = "The preview changed on the server. Cancel it and place the NPC again.",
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

local function DecodeText(text)
    if text:gsub("%%[%da-fA-F][%da-fA-F]", ""):find("%", 1, true) then
        return
    end
    local decoded = text:gsub("%%([%da-fA-F][%da-fA-F])", function(hex)
        return string.char(tonumber(hex, 16))
    end)
    return (decoded:gsub("[%z\1-\31\127]", " "):gsub("|", "||"))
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
    if Supported("NPC_CATALOG") then return "NPC_CATALOG" end
    if Supported("NPC_SEARCH") then return "NPC_SEARCH" end
end

local function IsSearchOperation(operation)
    return operation == "NPC_SEARCH" or operation == "NPC_CATALOG"
end

local function CanClearQuery()
    return not preview and not previewStartUnconfirmed and not deleteStage and (not busy or IsSearchOperation(busy))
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

local function UpdateControls()
    local waiting = busy or queuedSearch
    local canPlace = not waiting and not preview and not deleteStage
    local canBrowse = canPlace and not previewStartUnconfirmed
    local canAdjust = not waiting and preview and not preview.stale and not preview.saveUnconfirmed
        and not preview.cancelUnconfirmed and not deleteStage
    view.search:SetEnabled(canBrowse)
    view.query:SetEnabled(canBrowse)
    if view.query.clearButton then
        view.query.clearButton:SetEnabled(CanClearQuery())
    end
    view.previous:SetEnabled(canBrowse and page > 1)
    view.next:SetEnabled(canBrowse and nextCursor ~= 0)
    view.connection:SetEnabled(not waiting and not deleteStage)
    for _, button in ipairs(view.rows) do
        button:SetEnabled(canBrowse)
    end
    view.displayPrev:SetEnabled(canBrowse and detail and displayIndex > 0 or false)
    view.displayNext:SetEnabled(canBrowse and detail and displayIndex < detail.displayCount
        and (displayIndex < #displays or nextDisplay ~= 0) or false)
    view.place:SetEnabled(canPlace and detail and Supported("PREVIEW_START") or false)
    view.save:SetEnabled(not busy and preview and not preview.stale and not preview.adjustment
        and not preview.cancelUnconfirmed and Supported("SPAWN_SAVE") or false)
    view.cancel:SetEnabled(not busy and preview and Supported("PREVIEW_CANCEL") or false)
    view.delete:SetEnabled(canBrowse and Supported("DELETE_STAGE") and Supported("DELETE_CONFIRM") or false)
    view.confirmDelete:SetEnabled(not busy and deleteStage ~= nil)
    view.closeDelete:SetEnabled(not busy)
    view.moveStep:SetEnabled(canAdjust and not preview.adjustment and Supported("PREVIEW_ADJUST") or false)
    view.turnStep:SetEnabled(canAdjust and not preview.adjustment and Supported("PREVIEW_ADJUST") or false)
    for _, button in ipairs(view.arrows) do
        button:SetEnabled(canAdjust and (not preview.adjustment or preview.adjustment == button.direction)
            and Supported("PREVIEW_ADJUST") or false)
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
    if code == "SAVED_WITHOUT_LIVE_SPAWN" and spawnID then
        preview = nil
        Notice("Saved spawn " .. spawnID .. ". It could not be loaded in the world.")
    elseif code == "SAVE_UNCONFIRMED" and spawnID then
        preview = nil
        Notice("Save unconfirmed for spawn " .. spawnID .. ". Check the server before placing it again.")
    elseif code == "DELETED_WITH_CLEANUP_ERROR" and spawnID then
        ClearDelete()
        Notice("Removed spawn " .. spawnID .. ". Check its linked records and respawn data on the server.")
    elseif code == "DELETE_UNCONFIRMED" and spawnID then
        ClearDelete()
        Notice("Delete unconfirmed for spawn " .. spawnID .. ". Check the server before trying again.")
    elseif code == "DISABLED" or (code == "FORBIDDEN"
        and (IsSearchOperation(operation) or operation == "NPC_DETAIL" or operation == "NPC_DISPLAYS")) then
        capabilities = nil
        reloadCatalog = true
        preview, previewStartUnconfirmed = nil, false
        ClearDelete()
        view.frame:Hide()
        if code == "DISABLED" then
            editor.ShowDisabled(moduleVersion)
        else
            editor.ShowForbidden(moduleVersion)
        end
    else
        local unconfirmed = code == "TIMEOUT" or code == "PENDING"
        if operation == "PREVIEW_START" then
            previewStartUnconfirmed = unconfirmed or (previewStartUnconfirmed and (code == "BUSY" or code == "RATE_LIMITED"))
            if previewStartUnconfirmed then
                Notice("Preview unconfirmed. Click Preview NPC again to recover the same request.")
                return
            end
        elseif operation == "PREVIEW_ADJUST" and preview then
            if unconfirmed then
                Notice("Adjustment unconfirmed. Use the same direction again to recover it.")
                return
            end
            if code ~= "BUSY" and code ~= "RATE_LIMITED" then
                preview.adjustment = nil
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
        Notice(localMessage or errors[code] or ("The request failed (" .. code .. ")."))
    end
end

local function Request(operation, args, progress, onSuccess)
    if busy or not Supported(operation) then
        return
    end
    busy = operation
    Notice(progress)
    UpdateControls()
    if not editor.Request(operation, args, function(result, value, moduleVersion, message)
        busy = false
        if result == "OK" then
            if not onSuccess(value) then
                if operation == "PREVIEW_START" or operation == "PREVIEW_ADJUST" or operation == "SPAWN_SAVE"
                    or operation == "DELETE_CONFIRM" then
                    HandleError(operation, "TIMEOUT", "The reply was invalid. Check the server before starting a new operation.")
                else
                    Notice("The server returned an invalid response.")
                end
            end
        else
            HandleError(operation, value, message, moduleVersion)
        end
        UpdateControls()
        if IsSearchOperation(operation) then
            RestoreFullCatalog()
        end
    end) then
        busy = false
        Notice("Another editor request is still running.")
        UpdateControls()
    end
end

local function UpdateDisplay()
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
    view.showModel(displays[math.max(1, displayIndex)], "No model preview")
end

local function ClearSelection()
    selected, detail = nil, nil
    displays, nextDisplay, displayIndex = {}, 0, 0
    view.name:SetText("Select an NPC")
    view.subtitle:SetText("")
    view.metadata:SetText("")
    for _, button in ipairs(view.rows) do
        button.selected:Hide()
    end
    UpdateDisplay()
end

local function UpdateRows()
    for index, button in ipairs(view.rows) do
        local row = rows[index]
        button.selected:SetShown(row ~= nil and row.entry == selected)
        if row then
            button.name:SetText(row.name)
            button.id:SetText(tostring(row.entry))
        end
        button:SetShown(row ~= nil)
    end
    view.scrollContent:SetHeight(math.max(1, #rows * rowHeight))
    view.scroll:SetVerticalScroll(0)
    view.paging:SetText("Page " .. page)
end

local Search

local function ResumeSearch()
    local request = queuedSearch
    queuedSearch = nil
    if clearQueued then
        clearQueued = false
        Search("", 1, 0)
    else
        Search(request.query, request.page, request.cursor)
    end
end

Search = function(searchQuery, targetPage, cursor)
    local operation = CatalogOperation()
    if not operation or busy or queuedSearch then
        return
    end

    local now = GetTime()
    if now < nextSearchAt then
        local request = { query = searchQuery, page = targetPage, cursor = cursor }
        queuedSearch = request
        Notice("Searching templates...")
        UpdateControls()
        C_Timer.After(nextSearchAt - now, function()
            if queuedSearch == request and view.frame:IsShown() then
                ResumeSearch()
            end
        end)
        return
    end

    nextSearchAt = now + searchInterval
    if searchQuery == "" and targetPage == 1 then
        -- Retry on reopen if the full catalog could not be loaded.
        reloadCatalog = true
    end
    local hasCount = operation == "NPC_CATALOG"
    local firstRow = hasCount and 3 or 2
    Request(operation, { cursor, EncodeQuery(searchQuery) }, "Searching templates...", function(value)
        local fields = Fields(value, "|")
        local nextPage = UInt(fields[1])
        local total = hasCount and UInt(fields[2])
        local rowCount = #fields - firstRow + 1
        if not nextPage or rowCount < 0 or rowCount > maxSearchRows or (nextPage ~= 0 and nextPage <= cursor) then
            return
        end
        if hasCount and (not total or (rowCount > 0 and cursor + rowCount > total)
            or (nextPage ~= 0 and (nextPage ~= cursor + rowCount or nextPage >= total))) then
            return
        end
        local results = {}
        for index = firstRow, #fields do
            local entry, encodedName = fields[index]:match("^(%d+),(.*)$")
            entry = UInt(entry)
            local name = encodedName and DecodeText(encodedName)
            if not entry or entry == 0 or not name then
                return
            end
            results[#results + 1] = { entry = entry, name = name ~= "" and name or "Unnamed creature" }
        end
        if targetPage == 1 then
            cursors = { 0 }
        end
        page, nextCursor, rows, query = targetPage, nextPage, results, searchQuery
        if nextCursor ~= 0 then
            cursors[page + 1] = nextCursor
        end
        reloadCatalog = false
        if total then
            local label = searchQuery == "" and (total == 1 and "creature" or "creatures")
                or (total == 1 and "match" or "matches")
            view.total:SetText(("%d %s"):format(total, label))
        else
            view.total:SetText("")
        end
        ClearSelection()
        UpdateRows()
        Notice(#rows == 0 and "No templates match this search." or "Select a template to inspect its appearance.")
        return true
    end)
end

RestoreFullCatalog = function()
    if not clearQueued or busy or queuedSearch or not CatalogOperation() or not view.frame:IsShown() or not CanClearQuery() then
        return
    end

    clearQueued = false
    if query ~= "" or reloadCatalog then
        Search("", 1, 0)
    end
end

local function OnQueryTextChanged(editBox)
    if not CanClearQuery() then
        return
    end
    if editBox:GetText():find("[^ ]") then
        clearQueued = false
    elseif query ~= "" or busy or queuedSearch then
        clearQueued = true
        RestoreFullCatalog()
    end
end

local function RunSearch()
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
    clearQueued = false
    Search(text, 1, 0)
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
    local row = rows[index]
    if busy or not row then
        return
    end
    Request("NPC_DETAIL", { row.entry }, "Reading template details...", function(value)
        local fields = Fields(value, "|")
        if #fields ~= 7 or UInt(fields[1]) ~= row.entry then
            return
        end
        local name, subtitle = DecodeText(fields[2]), DecodeText(fields[3])
        local creatureType, classification, faction, displayCount = UInt(fields[4]), UInt(fields[5]), UInt(fields[6]), UInt(fields[7])
        if not name or not subtitle or not creatureType or not classification or not faction or not displayCount then
            return
        end
        ClearSelection()
        selected, detail = row.entry, { displayCount = displayCount }
        view.rows[index].selected:Show()
        view.name:SetText(name ~= "" and name or row.name)
        view.subtitle:SetText(subtitle)
        view.metadata:SetText(("Entry  %d\nType  %s\nClassification  %s\nFaction  %d\nDisplays  %d")
            :format(selected, creatureTypes[creatureType] or tostring(creatureType),
                classifications[classification] or tostring(classification), faction, displayCount))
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

local function ApplyPreview(value, expectedEntry, expectedToken, previousRevision)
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
    preview = { token = token, revision = revision, entry = entry }
    previewStartUnconfirmed = false
    Notice(("Preview  %0.2f, %0.2f, %0.2f   Facing  %0.1f°"):format(x, y, z, degrees))
    return true
end

local function StartPreview()
    if not detail or preview then
        return
    end
    local entry = selected
    Request("PREVIEW_START", { entry, displays[displayIndex] or 0 }, "Placing a preview in front of you...", function(value)
        return ApplyPreview(value, entry)
    end)
end

local function Adjust(direction)
    local current = preview
    if not current or current.stale or current.saveUnconfirmed or current.cancelUnconfirmed
        or (current.adjustment and current.adjustment ~= direction) then
        return
    end
    local step = (direction == "CW" or direction == "CCW") and rotationStep or movementStep
    current.adjustment = direction
    Request("PREVIEW_ADJUST", { current.token, current.revision, direction, step }, "Adjusting the preview...", function(value)
        return ApplyPreview(value, current.entry, current.token, current.revision)
    end)
end

local function CancelPreview()
    if not preview then
        return
    end
    Request("PREVIEW_CANCEL", { preview.token }, "Removing the preview...", function(value)
        if value ~= "CANCELED" then
            return
        end
        preview = nil
        Notice("Preview canceled.")
        return true
    end)
end

local function SaveSpawn()
    if not preview or preview.stale or preview.adjustment or preview.cancelUnconfirmed then
        return
    end
    Request("SPAWN_SAVE", { preview.token, preview.revision }, "Saving the spawn...", function(value)
        local spawnID = SpawnID(value)
        if not spawnID then
            return
        end
        preview = nil
        Notice("Saved spawn " .. spawnID .. ".")
        PlayKit(SOUNDKIT.IG_MAINMENU_OPTION)
        return true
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

local function CreateWorkspace()
    local frame = CreateFrame("Frame", "WoWEditorWorkspace", UIParent, "ButtonFrameTemplate")
    frame:SetSize(workspaceWidth, workspaceHeight)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetTitle("WoW Editor")
    ButtonFrameTemplate_HidePortrait(frame)
    frame:Hide()
    table.insert(UISpecialFrames, frame:GetName())

    local creaturesTab = CreateFrame("Button", frame:GetName() .. "Tab1", frame, "PanelTabButtonTemplate")
    creaturesTab:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 18, 9)
    creaturesTab:SetText("Creatures")
    PanelTemplates_SetNumTabs(frame, 1)
    PanelTemplates_SetTab(frame, 1)

    local left = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
    left:SetPoint("TOPLEFT", 12, -53)
    left:SetSize(303, 465)
    Texture(left, "BACKGROUND", "spellbook-Page-Left-C60", 0.78, 0.65, 0.45, 1)
    local right = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
    right:SetPoint("TOPLEFT", 323, -53)
    right:SetSize(477, 465)
    Texture(right, "BACKGROUND", "QuestBG-Parchment", 0.79, 0.66, 0.47, 1)

    view = { frame = frame, arrows = {}, rows = {} }
    view.connection = Button(frame, 684, -27, 108, "Connection", function()
        frame:Hide()
        editor.ShowConnection(true)
    end)
    view.notice = AddLabel(frame, "GameFontHighlight", 19, -534, "")
    view.notice:SetPoint("TOPRIGHT", -19, -534)
    view.notice:SetWordWrap(true)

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

    local scroll = CreateFrame("ScrollFrame", "WoWEditorTemplateScroll", left, "UIPanelScrollFrameTemplate")
    scroll:SetSize(248, 332)
    scroll:SetPoint("TOPLEFT", 16, -79)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(248, 1)
    scroll:SetScrollChild(content)
    view.scroll, view.scrollContent = scroll, content

    for index = 1, maxSearchRows do
        local button = CreateFrame("Button", nil, content)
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
        button:SetScript("OnClick", function() SelectRow(index) end)
        button:Hide()
        view.rows[index] = button
    end
    view.previous = Button(left, 17, -426, 83, "Previous", function()
        Search(query, page - 1, cursors[page - 1])
    end)
    view.paging = AddLabel(left, "GameFontNormal", 109, -430, "Page 1", true)
    view.paging:SetWidth(84)
    view.paging:SetJustifyH("CENTER")
    view.next = Button(left, 203, -426, 83, "Next", function()
        Search(query, page + 1, nextCursor)
    end)

    AddLabel(right, "GameFontNormalLarge", 17, -13, "Template Details", true)
    view.name = AddLabel(right, "GameFontNormalLarge", 17, -48, "", true)
    view.name:SetWidth(194)
    view.subtitle = AddLabel(right, "GameFontNormalSmall", 17, -92, "", true)
    view.subtitle:SetWidth(194)
    view.metadata = AddLabel(right, "GameFontHighlight", 17, -130, "", true)
    view.metadata:SetSpacing(5)

    local viewport = CreateFrame("Frame", nil, right, "InsetFrameTemplate")
    viewport:SetSize(236, 179)
    viewport:SetPoint("TOPLEFT", 224, -48)
    Texture(viewport, "BACKGROUND", nil, 0.13, 0.091, 0.059, 1)
    view.showModel = AddModel(viewport)
    view.displayPrev = Button(right, 224, -232, 32, "<", function() PickDisplay(displayIndex - 1) end)
    view.displayNext = Button(right, 428, -232, 32, ">", function() PickDisplay(displayIndex + 1) end)
    view.displayLabel = AddLabel(right, "GameFontHighlightSmall", 260, -236, "", true)
    view.displayLabel:SetWidth(164)
    view.displayLabel:SetJustifyH("CENTER")
    local divider = right:CreateTexture(nil, "BORDER")
    divider:SetPoint("TOPLEFT", 15, -269)
    divider:SetPoint("TOPRIGHT", -15, -269)
    divider:SetHeight(1)
    divider:SetColorTexture(0.39, 0.24, 0.12, 0.65)

    AddLabel(right, "GameFontNormal", 17, -279, "World Preview", true)
    view.place = Button(right, 17, -302, 120, "Preview NPC", StartPreview)
    view.save = Button(right, 145, -302, 83, "Save", SaveSpawn)
    view.cancel = Button(right, 236, -302, 83, "Cancel", CancelPreview)
    view.delete = Button(right, 332, -302, 128, "Delete Spawn", StageDelete)

    AddLabel(right, "GameFontNormalSmall", 17, -342, "Movement is relative to your starting facing.", true)
    view.moveStep = Button(right, 17, -363, 129, "Step  1 yd", function()
        movementStep = movementStep % #movementSteps + 1
        view.moveStep:SetText("Step  " .. movementSteps[movementStep] .. " yd")
    end)
    view.turnStep = Button(right, 17, -397, 129, "Turn  15°", function()
        rotationStep = rotationStep % #rotationSteps + 1
        view.turnStep:SetText("Turn  " .. rotationSteps[rotationStep] .. "°")
    end)

    local directions = {
        { "Left", "LEFT" }, { "Forward", "FWD" }, { "Right", "RIGHT" }, { "Raise", "UP" },
        { "Turn CCW", "CCW" }, { "Back", "BACK" }, { "Turn CW", "CW" }, { "Lower", "DOWN" },
    }
    for index, direction in ipairs(directions) do
        local x = 153 + (index - 1) % 4 * 77
        local y = index <= 4 and -363 or -397
        view.arrows[index] = Button(right, x, y, 75, direction[1], function() Adjust(direction[2]) end)
        view.arrows[index].direction = direction[2]
    end
    AddLabel(right, "GameFontNormalSmall", 17, -435, "The model above is separate from the preview in the world.", true)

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
        local fit = math.min(1, (UIParent:GetWidth() - 32) / workspaceWidth, (UIParent:GetHeight() - 54) / workspaceHeight)
        if fit > 0 then
            frame:SetScale(fit)
        end
        PlayKit(SOUNDKIT.IG_SPELLBOOK_OPEN)
    end)
    frame:SetScript("OnHide", function() PlayKit(SOUNDKIT.IG_SPELLBOOK_CLOSE) end)
    ClearSelection()
    UpdateControls()
end

local function ShowCatalog()
    view.frame:Show()
    if queuedSearch then
        ResumeSearch()
    elseif clearQueued then
        RestoreFullCatalog()
    elseif reloadCatalog then
        Search(view.query:GetText():find("[^ ]") and query or "", 1, 0)
    else
        UpdateControls()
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
        if not ((discovered.NPC_CATALOG or discovered.NPC_SEARCH) and discovered.NPC_DETAIL and discovered.NPC_DISPLAYS) then
            editor.Log("The server has no NPC catalogue.")
            return
        end
        capabilities = discovered
        if not view then
            CreateWorkspace()
        end
        if editor.IsConnectionShown() then
            editor.ShowConnection(false)
            ShowCatalog()
        end
    end)
end

function editor.ToggleWorkspace()
    if not capabilities or editor.IsConnectionShown() then
        return false
    end
    if view.frame:IsShown() then
        view.frame:Hide()
    else
        ShowCatalog()
    end
    return true
end

function editor.ResetCapabilities()
    capabilities = nil
end
