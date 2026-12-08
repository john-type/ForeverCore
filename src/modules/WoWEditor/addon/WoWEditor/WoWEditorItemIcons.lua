local _, editor = ...

local columns, visibleRows = 8, 4
local columnWidth, rowHeight = 49, 39
local cacheBehind, cacheAhead = columns * 4, columns * 10
local visibleIcons, prefetchIcons = columns * visibleRows, columns
local searchInterval = 0.25
local maxPageRows, maxPayload = 12, 200
local placeholder = "Interface\\Icons\\INV_Misc_QuestionMark"

local errors = {
    DISABLED = "WoWEditor is disabled on this realm.",
    FORBIDDEN = "You do not have permission to browse item icons.",
    ITEM_MAKER_UNAVAILABLE = "Item Maker is unavailable on this realm.",
    ITEM_CATALOG_UNAVAILABLE = "The icon catalog is unavailable on this realm.",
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

local function ReadPage(state, offset, value)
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
        local id, source, encoded = fields[index + 3]:match("^(%d+),(%d+),([^,]*)$")
        id, source = UInt(id), UInt(source)
        local name = encoded and editor.DecodeItemCatalogName(encoded)
        local position = offset + index - 1
        local previous = state.rows[position]
        if not id or id == 0 or not source or source == 0 or not name or seen[id]
            or (previous and previous.id ~= id)
            or (state.positions[id] and state.positions[id] ~= position) then
            return
        end
        seen[id] = true
        received[index] = { id = id, sourceItemId = source, name = name }
    end
    state.total, state.revision = total, revision
    return received
end

local function ShowIconTooltip(button)
    local item = button.item
    if not item then return end
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:AddLine(item.name == "" and "Item Icon" or (item.name:gsub("|", "||")), 1, 0.82, 0, true)
    GameTooltip:AddLine("Icon ID " .. item.id, 1, 1, 1)
    GameTooltip:Show()
end

local function HideIconTooltip(button)
    if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
end

local function MaxTop(state)
    return math.max(0, math.ceil((state.total or 0) / columns) - visibleRows)
end

local function CacheBounds(state)
    local offset = state.top * columns
    return offset - cacheBehind, offset + cacheAhead - 1
end

local function TrimCache(state)
    local first, last = CacheBounds(state)
    for position, item in pairs(state.rows) do
        if position < first or position > last then
            state.rows[position], state.positions[item.id] = nil, nil
        end
    end
end

function editor.CreateItemIconBrowser(parent, request, onSelect)
    local frame = CreateFrame("Frame", "WoWEditorItemIconBrowser", parent, "InsetFrameTemplate")
    frame:SetAllPoints(parent)
    frame:Hide()

    local paper = frame:CreateTexture(nil, "BACKGROUND")
    paper:SetAllPoints(frame)
    if C_Texture and C_Texture.GetAtlasExists and C_Texture.GetAtlasExists("QuestBG-Parchment") then
        paper:SetAtlas("QuestBG-Parchment", false)
    else
        paper:SetColorTexture(0.78, 0.66, 0.49, 1)
    end

    local query = CreateFrame("EditBox", "WoWEditorItemIconSearch", frame, "SearchBoxTemplate")
    query:SetPoint("TOPLEFT", 12, -9)
    query:SetHeight(23)
    query:SetAutoFocus(false)
    query:SetMaxLetters(48)
    if query.Instructions then query.Instructions:SetText("Item name or icon ID") end

    local search = CreateFrame("Button", "WoWEditorItemIconSearchButton", frame, "UIPanelButtonTemplate")
    search:SetPoint("TOPRIGHT", -12, -9)
    search:SetSize(70, 23)
    search:SetText("Search")
    query:SetPoint("TOPRIGHT", search, "TOPLEFT", -8, 0)

    local grid = CreateFrame("Frame", "WoWEditorItemIconGrid", frame)
    grid:SetPoint("TOPLEFT", 12, -40)
    grid:SetSize(columns * columnWidth, visibleRows * rowHeight)
    grid:EnableMouseWheel(true)

    local scrollbar = CreateFrame("Slider", "WoWEditorItemIconScrollBar", frame, "UIPanelScrollBarTemplate")
    scrollbar:SetPoint("TOPLEFT", grid, "TOPRIGHT", 5, -16)
    scrollbar:SetPoint("BOTTOMLEFT", grid, "BOTTOMRIGHT", 5, 16)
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
    local nextRequestAt = 0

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
                tile.icon:SetTexture(item.id)
                tile.selection:SetShown(item.id == selected)
                loaded = loaded + 1
            end
            if GameTooltip:IsOwned(tile) then
                if active and item then ShowIconTooltip(tile) else HideIconTooltip(tile) end
            end
        end

        local finish = math.min(offset + visibleIcons, state.total or visibleIcons)
        if state.error then
            status:SetText(state.error)
        elseif state.total == 0 then
            status:SetText(state.query == "" and "No item icons are available." or "No icons match.")
        elseif loaded < finish - offset then
            status:SetText("Loading icons…")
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
        local current = state
        local offset = 0
        if current.revision ~= 0 then
            offset = current.top * columns
            local finish = math.min(offset + visibleIcons + prefetchIcons, current.total)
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
        local accepted = request("ITEM_ICONS", { offset, current.revision, EncodeQuery(current.query) }, function(result, value)
            if inFlight ~= ticket then return end
            inFlight = nil
            if current == state then
                if result == "OK" then
                    local received = ReadPage(current, offset, value)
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
                        current.error = "Invalid icon catalog reply. Search to retry."
                    end
                elseif value == "CATALOG_CHANGED" and current.revision ~= 0 then
                    state = NewState(current.query, current.top)
                elseif value == "RATE_LIMITED" and current.throttled ~= offset then
                    current.throttled = offset
                    nextRequestAt = math.max(nextRequestAt, GetTime() + 0.3)
                elseif value ~= "CANCELED" then
                    current.error = errors[value] or "Unable to load icons. Scroll or search to retry."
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
            for _, tile in ipairs(tiles) do HideIconTooltip(tile) end
        end
    end

    function browser:SetSelection(fileDataID)
        if selected == fileDataID then return end
        selected = fileDataID
        Draw()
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
    grid:SetScript("OnMouseWheel", Wheel)
    scrollbar:SetScript("OnMouseWheel", Wheel)
    scrollbar:SetScript("OnValueChanged", function(_, value) Scroll(value) end)

    for index = 1, visibleIcons do
        local tile = CreateFrame("Button", "WoWEditorItemIconTile" .. index, grid)
        local column, row = (index - 1) % columns, math.floor((index - 1) / columns)
        tile:SetPoint("TOPLEFT", column * columnWidth + 4, -row * rowHeight - 1)
        tile:SetSize(39, 37)
        tile.selection = tile:CreateTexture(nil, "BACKGROUND")
        tile.selection:SetAllPoints(tile)
        tile.selection:SetColorTexture(0.61, 0.35, 0.11, 0.83)
        tile.selection:Hide()
        tile.icon = tile:CreateTexture(nil, "ARTWORK")
        tile.icon:SetSize(32, 32)
        tile.icon:SetPoint("CENTER")
        tile.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        tile.icon:SetTexture(placeholder)
        local edge = tile:CreateTexture(nil, "OVERLAY")
        edge:SetPoint("CENTER")
        edge:SetSize(37, 37)
        edge:SetTexture("Interface\\Buttons\\UI-Quickslot2")
        local highlight = tile:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints(tile)
        highlight:SetColorTexture(0.91, 0.69, 0.3, 0.28)
        tile:EnableMouseWheel(true)
        tile:SetScript("OnMouseWheel", Wheel)
        tile:SetScript("OnEnter", ShowIconTooltip)
        tile:SetScript("OnLeave", HideIconTooltip)
        tile:HookScript("OnHide", HideIconTooltip)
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
