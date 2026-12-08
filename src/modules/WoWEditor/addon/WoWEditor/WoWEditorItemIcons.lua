local _, editor = ...

local searchInterval = 0.25
local maxPageRows, maxPayload = 12, 200

local errors = {
    DISABLED = "WoWEditor is disabled on this realm.",
    FORBIDDEN = "You do not have permission to browse this catalog.",
    ITEM_MAKER_UNAVAILABLE = "Item Maker is unavailable on this realm.",
    ITEM_CATALOG_UNAVAILABLE = "This catalog is unavailable on this realm.",
}

local function UInt(text)
    if type(text) == "string" and text:match("^%d+$") then
        local value = tonumber(text)
        if value and value <= 4294967295 then return value end
    end
end

local function EncodeQuery(text)
    return (text:gsub("[%%|,]", function(character)
        return ("%%%02X"):format(character:byte())
    end))
end

local function NewState(query, restoreTop)
    return { query = query, top = 0, revision = 0, rows = {}, positions = {}, restoreTop = restoreTop }
end

local function ReadPage(state, offset, value, iconGrid)
    if type(value) ~= "string" or #value > maxPayload then return end
    local fields = {}
    for field in (value .. "|"):gmatch("(.-)|") do fields[#fields + 1] = field end
    local nextOffset, total, revision = UInt(fields[1]), UInt(fields[2]), UInt(fields[3])
    local count = #fields - 3
    local finish = offset + count
    if not nextOffset or not total or not revision or revision == 0 or count < 0 or count > maxPageRows
        or (state.revision ~= 0 and (state.revision ~= revision or state.total ~= total))
        or finish > total or (nextOffset == 0 and finish ~= total)
        or (nextOffset ~= 0 and (count == 0 or nextOffset ~= finish or finish >= total)) then
        return
    end

    local received, seen = {}, {}
    for index = 1, count do
        local id, related, encoded = fields[index + 3]:match("^(%d+),(%d+),([^,]*)$")
        id, related = UInt(id), UInt(related)
        local name = encoded and editor.DecodeItemCatalogName(encoded)
        local position = offset + index - 1
        local previous = state.rows[position]
        if not id or id == 0 or not related or related == 0 or not name or seen[id]
            or (previous and previous.id ~= id)
            or (state.positions[id] and state.positions[id] ~= position) then
            return
        end
        seen[id] = true
        local item = { id = id, name = name }
        if iconGrid then item.sourceItemId = related else item.icon = related end
        received[index] = item
    end
    state.total, state.revision = total, revision
    return received
end

local function ShowTooltip(button, iconGrid)
    local item = button.item
    if not item then return end
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    local name = item.name == "" and (iconGrid and "Item Icon" or "Equipment Appearance") or (item.name:gsub("|", "||"))
    GameTooltip:AddLine(name, 1, 0.82, 0, true)
    GameTooltip:AddLine((iconGrid and "Icon ID " or "Item ID ") .. item.id, 1, 1, 1)
    GameTooltip:Show()
end

local function HideTooltip(button)
    if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
end

local function CreatePicker(parent, request, onSelect, iconGrid)
    local prefix = iconGrid and "WoWEditorItemIcon" or "WoWEditorItemAppearance"
    local operation = iconGrid and "ITEM_ICONS" or "ITEM_APPEARANCES"
    local category = iconGrid and "icons" or "appearances"
    local columns, visibleRows = iconGrid and 8 or 1, iconGrid and 4 or 5
    local rowHeight, layoutWidth = iconGrid and 39 or 31, 392
    local visibleItems, prefetchItems = columns * visibleRows, iconGrid and columns or 5
    local cacheBehind, cacheAhead = iconGrid and columns * 4 or 20, iconGrid and columns * 10 or 30

    local frame = CreateFrame("Frame", prefix .. "Browser", parent, "InsetFrameTemplate")
    frame:SetAllPoints(parent)
    frame:Hide()

    local paper = frame:CreateTexture(nil, "BACKGROUND")
    paper:SetAllPoints(frame)
    if C_Texture and C_Texture.GetAtlasExists and C_Texture.GetAtlasExists("QuestBG-Parchment") then
        paper:SetAtlas("QuestBG-Parchment", false)
    else
        paper:SetColorTexture(0.78, 0.66, 0.49, 1)
    end

    local query = CreateFrame("EditBox", prefix .. "Search", frame, "SearchBoxTemplate")
    query:SetPoint("TOPLEFT", 12, -9)
    query:SetHeight(23)
    query:SetAutoFocus(false)
    query:SetMaxLetters(48)
    if query.Instructions then query.Instructions:SetText(iconGrid and "Item name or icon ID" or "Item name or ID") end

    local search = CreateFrame("Button", prefix .. "SearchButton", frame, "UIPanelButtonTemplate")
    search:SetPoint("TOPRIGHT", -12, -9)
    search:SetSize(70, 23)
    search:SetText("Search")
    query:SetPoint("TOPRIGHT", search, "TOPLEFT", -8, 0)

    local viewport = CreateFrame("Frame", prefix .. (iconGrid and "Grid" or "List"), frame)
    viewport:SetPoint("TOPLEFT", 12, -40)
    viewport:SetSize(layoutWidth, visibleRows * rowHeight)
    viewport:EnableMouseWheel(true)

    local scrollbar = CreateFrame("Slider", prefix .. "ScrollBar", frame, "UIPanelScrollBarTemplate")
    scrollbar:SetPoint("TOPLEFT", viewport, "TOPRIGHT", 5, -16)
    scrollbar:SetPoint("BOTTOMLEFT", viewport, "BOTTOMRIGHT", 5, 16)
    scrollbar:SetOrientation("VERTICAL")
    scrollbar:SetValueStep(1)
    scrollbar:SetObeyStepOnDrag(true)
    scrollbar.scrollStep = 1
    scrollbar:EnableMouseWheel(true)

    local status = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    status:SetPoint("BOTTOMLEFT", 13, 10)
    status:SetPoint("BOTTOMRIGHT", -13, 10)
    status:SetJustifyH("LEFT")
    status:SetTextColor(0.21, 0.11, 0.05)
    status:SetWordWrap(false)

    local browser, tiles = {}, {}
    local state = NewState("")
    local active, settingScroll, settingQuery, timerQueued = false, false, false, false
    local inFlight, selected, scrollMaximum
    local subclass, slot
    local nextRequestAt = 0

    local function MaxTop(current)
        return math.max(0, math.ceil((current.total or 0) / columns) - visibleRows)
    end

    local function CacheBounds(current)
        local offset = current.top * columns
        return offset - cacheBehind, offset + cacheAhead - 1
    end

    local function TrimCache(current)
        local first, last = CacheBounds(current)
        for position, item in pairs(current.rows) do
            if position < first or position > last then
                current.rows[position], current.positions[item.id] = nil, nil
            end
        end
    end

    local function Draw()
        local maximum = MaxTop(state)
        state.top = math.min(state.top, maximum)
        settingScroll = true
        if scrollMaximum ~= maximum then
            scrollbar:SetMinMaxValues(0, maximum)
            scrollMaximum = maximum
        end
        if scrollbar:GetValue() ~= state.top then scrollbar:SetValue(state.top) end
        scrollbar:SetEnabled(maximum > 0)
        if scrollbar.ScrollUpButton and scrollbar.ScrollDownButton then
            scrollbar.ScrollUpButton:SetEnabled(state.top > 0)
            scrollbar.ScrollDownButton:SetEnabled(state.top < maximum)
        end
        settingScroll = false

        local offset, loaded = state.top * columns, 0
        for index, tile in ipairs(tiles) do
            local item = state.rows[offset + index - 1]
            tile.item = item
            tile:SetShown(item ~= nil)
            if item then
                tile.artwork:SetTexture(iconGrid and item.id or item.icon)
                tile.selection:SetShown(item.id == selected)
                if tile.label then
                    tile.label:SetText(item.name == "" and tostring(item.id) or (item.name:gsub("|", "||")))
                    tile.idLabel:SetText(tostring(item.id))
                end
                loaded = loaded + 1
            end
            if GameTooltip:IsOwned(tile) then
                if active and item then ShowTooltip(tile, iconGrid) else HideTooltip(tile) end
            end
        end

        local finish = math.min(offset + visibleItems, state.total or visibleItems)
        if state.error then
            status:SetText(state.error)
        elseif state.total == 0 then
            status:SetText(state.query == "" and ("No " .. category .. " are available.") or ("No " .. category .. " match."))
        elseif loaded < finish - offset then
            status:SetText("Loading " .. category .. "…")
        else
            status:SetText(("%d–%d of %d"):format(offset + 1, finish, state.total))
        end
    end

    local function Schedule(delay)
        if timerQueued then return end
        timerQueued = true
        C_Timer.After(delay, function()
            timerQueued = false
            browser:Pump()
        end)
    end

    function browser:Pump()
        if not active or not frame:IsVisible() or inFlight or state.error then return end
        if not iconGrid and (not subclass or not slot) then return end
        local current = state
        local offset = 0
        if current.revision ~= 0 then
            offset = current.top * columns
            local finish = math.min(offset + visibleItems + prefetchItems, current.total)
            while offset < finish and current.rows[offset] do offset = offset + 1 end
            if offset == finish then return end
        end

        local now = GetTime()
        if now < nextRequestAt then
            Schedule(nextRequestAt - now)
            return
        end
        local ticket = {}
        inFlight, nextRequestAt = ticket, now + searchInterval
        local encoded = EncodeQuery(current.query)
        local args = iconGrid and { offset, current.revision, encoded } or { subclass, slot, offset, current.revision, encoded }
        local accepted = request(operation, args, function(result, value)
            if inFlight ~= ticket then return end
            inFlight = nil
            if current == state then
                if result == "OK" then
                    local received = ReadPage(current, offset, value, iconGrid)
                    if received then
                        current.top = math.min(current.restoreTop or current.top, MaxTop(current))
                        current.restoreTop, current.throttled = nil, nil
                        TrimCache(current)
                        local first, last = CacheBounds(current)
                        for index, item in ipairs(received) do
                            local position = offset + index - 1
                            if position >= first and position <= last then
                                current.rows[position], current.positions[item.id] = item, position
                            end
                        end
                    else
                        current.error = "Invalid catalog reply. Search to retry."
                    end
                elseif value == "CATALOG_CHANGED" and current.revision ~= 0 then
                    state = NewState(current.query, current.top)
                elseif value == "RATE_LIMITED" and current.throttled ~= offset then
                    current.throttled = offset
                    nextRequestAt = math.max(nextRequestAt, GetTime() + 0.3)
                elseif value ~= "CANCELED" then
                    current.error = errors[value] or ("Unable to load " .. category .. ". Scroll or search to retry.")
                end
                Draw()
            end
            self:Pump()
        end)
        if accepted then
            current.busyRetries = nil
        elseif inFlight == ticket then
            inFlight = nil
            current.busyRetries = (current.busyRetries or 0) + 1
            if current.busyRetries <= 3 then Schedule(searchInterval) end
        end
    end

    function browser:SetActive(enabled)
        active = not not enabled
        frame:SetShown(active)
        if active then
            state.busyRetries = nil
            Draw()
            self:Pump()
        else
            query:ClearFocus()
            for _, tile in ipairs(tiles) do HideTooltip(tile) end
        end
    end

    function browser:SetSelection(id)
        if selected == id then return end
        selected = id
        Draw()
    end

    if not iconGrid then
        function browser:SetFilter(newSubclass, newSlot)
            if subclass == newSubclass and slot == newSlot then return end
            subclass, slot = newSubclass, newSlot
            state = NewState(state.query)
            Draw()
            self:Pump()
        end
    end

    local function RunSearch()
        local text = query:GetText():match("^ *(.-) *$")
        if #text > 48 or text:find("[%z\1-\31\127]") then
            status:SetText("Use up to 48 bytes without control characters.")
            return
        end
        query:ClearFocus()
        if text == state.query and state.revision == 0 and not state.error and (inFlight or timerQueued) then return end
        state = NewState(text)
        settingQuery = true
        query:SetText(text)
        settingQuery = false
        Draw()
        browser:Pump()
    end

    local function Scroll(top)
        if settingScroll then return end
        state.top = math.max(0, math.min(math.floor(top + 0.5), MaxTop(state)))
        state.error, state.throttled, state.busyRetries = nil, nil, nil
        TrimCache(state)
        Draw()
        browser:Pump()
    end

    local function Wheel(_, delta)
        Scroll(state.top - delta)
    end

    search:SetScript("OnClick", RunSearch)
    query:SetScript("OnEnterPressed", RunSearch)
    query:SetScript("OnEscapePressed", query.ClearFocus)
    query:HookScript("OnTextChanged", function()
        if active and not settingQuery and state.query ~= "" and not query:GetText():find("[^ ]") then RunSearch() end
    end)
    viewport:SetScript("OnMouseWheel", Wheel)
    scrollbar:SetScript("OnMouseWheel", Wheel)
    scrollbar:SetScript("OnValueChanged", function(_, value) Scroll(value) end)

    for index = 1, visibleItems do
        local tile = CreateFrame("Button", prefix .. (iconGrid and "Tile" or "Row") .. index, viewport)
        local column, row = (index - 1) % columns, math.floor((index - 1) / columns)
        tile:SetPoint("TOPLEFT", iconGrid and (column * 49 + 4) or 0, -row * rowHeight - 1)
        tile:SetSize(iconGrid and 39 or layoutWidth, iconGrid and 37 or rowHeight)
        tile.selection = tile:CreateTexture(nil, "BACKGROUND")
        tile.selection:SetAllPoints(tile)
        tile.selection:SetColorTexture(0.61, 0.35, 0.11, iconGrid and 0.83 or 0.35)
        tile.selection:Hide()
        tile.artwork = editor.CreateItemArtwork(tile, nil, iconGrid and 32 or 24)
        tile.icon = tile.artwork.icon
        if iconGrid then
            tile.icon:SetPoint("CENTER")
        else
            tile.icon:SetPoint("LEFT", 6, 0)
            tile.label = tile:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            tile.label:SetPoint("LEFT", 40, 1)
            tile.label:SetPoint("RIGHT", -80, 1)
            tile.label:SetJustifyH("LEFT")
            tile.label:SetWordWrap(false)
            tile.label:SetTextColor(0.21, 0.11, 0.05)
            tile.idLabel = tile:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            tile.idLabel:SetPoint("RIGHT", -8, 1)
            tile.idLabel:SetTextColor(0.34, 0.20, 0.08)
            local rule = tile:CreateTexture(nil, "BORDER")
            rule:SetPoint("BOTTOMLEFT")
            rule:SetPoint("BOTTOMRIGHT")
            rule:SetHeight(1)
            rule:SetColorTexture(0.45, 0.28, 0.13, 0.25)
        end
        local highlight = tile:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints(tile)
        highlight:SetColorTexture(0.91, 0.69, 0.3, 0.28)
        tile:EnableMouseWheel(true)
        tile:SetScript("OnMouseWheel", Wheel)
        tile:SetScript("OnEnter", function(button) ShowTooltip(button, iconGrid) end)
        tile:SetScript("OnLeave", HideTooltip)
        tile:HookScript("OnHide", HideTooltip)
        tile:SetScript("OnClick", function()
            local item = tile.item
            if not active or not item then return end
            if onSelect(item) ~= false then browser:SetSelection(item.id) end
        end)
        tiles[index] = tile
    end

    Draw()
    return browser
end

function editor.CreateItemIconBrowser(parent, request, onSelect)
    return CreatePicker(parent, request, onSelect, true)
end

function editor.CreateItemAppearanceBrowser(parent, request, onSelect)
    return CreatePicker(parent, request, onSelect, false)
end
