local _, editor = ...

local rowHeight, maxVisibleRows, prefetchRows = 29, 13, 10
local listTop, listBottom = 80, 29
local cacheBehind, cacheAhead = 72, 84
local searchInterval = 0.25

local errors = {
    DISABLED = "WoWEditor is disabled on this realm.",
    FORBIDDEN = "You do not have permission to browse items.",
    ITEM_CATALOG_UNAVAILABLE = "The item catalog is unavailable on this realm.",
    ITEM_MAKER_UNAVAILABLE = "Item Maker is unavailable on this realm.",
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

function editor.DecodeItemCatalogName(text)
    if text:gsub("%%[%da-fA-F][%da-fA-F]", ""):find("%", 1, true) then return end
    local name = text:gsub("%%([%da-fA-F][%da-fA-F])", function(hex)
        return string.char(tonumber(hex, 16))
    end)
    return (name:gsub("[%z\1-\31\127]", " "))
end

local function NewState(query, restoreTop, selectId)
    return { query = query or "", restoreTop = restoreTop, selectId = selectId, revision = 0, top = 0, rows = {}, positions = {} }
end

local function ReadPage(state, library, offset, value)
    if type(value) ~= "string" or #value > 200 then return end
    local fields = {}
    for field in (value .. "|"):gmatch("(.-)|") do fields[#fields + 1] = field end
    local nextOffset, total, revision = UInt(fields[1]), UInt(fields[2]), UInt(fields[3])
    local count = #fields - 3
    local finish = offset + count
    if not nextOffset or not total or not revision or revision == 0 or count < 0 or count > 12
        or (state.revision ~= 0 and state.revision ~= revision) or (state.total and state.total ~= total)
        or (count > 0 and finish > total) or (nextOffset == 0 and finish < total)
        or (nextOffset ~= 0 and (count == 0 or nextOffset ~= finish or finish >= total)) then
        return
    end

    local received, seen = {}, {}
    for index = 1, count do
        local id, encoded = fields[index + 3]:match("^(%d+),([^,]*)$")
        id = UInt(id)
        local name = encoded and editor.DecodeItemCatalogName(encoded)
        local position = offset + index - 1
        local previous = state.rows[position]
        if not id or id == 0 or not name or seen[id] or (previous and previous.id ~= id)
            or (state.positions[id] and state.positions[id] ~= position) then
            return
        end
        received[index] = { id = id, name = name ~= "" and name or tostring(id), library = library }
        seen[id] = true
    end

    state.total, state.revision = total, revision
    return received
end

local function PaperText(parent, font)
    local label = parent:CreateFontString(nil, "OVERLAY", font)
    label:SetTextColor(0.21, 0.11, 0.05)
    label:SetJustifyH("LEFT")
    return label
end

function editor.CreateItemBrowser(parent, request, onSelect, onLibraryChanged)
    local frame = CreateFrame("Frame", "WoWEditorItemBrowser", parent, "InsetFrameTemplate")
    frame:SetAllPoints(parent)
    frame:Hide()

    local parchment = frame:CreateTexture(nil, "BACKGROUND")
    parchment:SetAllPoints()
    if C_Texture and C_Texture.GetAtlasExists and C_Texture.GetAtlasExists("spellbook-Page-Left-C60") then
        parchment:SetAtlas("spellbook-Page-Left-C60", false)
    else
        parchment:SetColorTexture(0.78, 0.65, 0.45, 1)
    end

    local original = CreateFrame("Button", frame:GetName() .. "Tab1", frame, "PanelTabButtonTemplate")
    original:SetPoint("TOPLEFT", 13, -11)
    original:SetText("Original")
    local custom = CreateFrame("Button", frame:GetName() .. "Tab2", frame, "PanelTabButtonTemplate")
    custom:SetPoint("LEFT", original, "RIGHT", 3, 0)
    custom:SetText("Custom")
    PanelTemplates_SetNumTabs(frame, 2)
    PanelTemplates_SetTab(frame, 1)

    local query = CreateFrame("EditBox", "WoWEditorItemSearch", frame, "SearchBoxTemplate")
    query:SetPoint("TOPLEFT", 15, -44)
    query:SetHeight(23)
    query:SetAutoFocus(false)
    query:SetMaxLetters(48)
    if query.Instructions then query.Instructions:SetText("Name or item ID") end

    local search = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    search:SetPoint("TOPRIGHT", -14, -44)
    search:SetSize(68, 23)
    search:SetText("Search")
    query:SetPoint("TOPRIGHT", search, "TOPLEFT", -8, 0)

    local list = CreateFrame("Frame", "WoWEditorItemScroll", frame)
    list:SetPoint("TOPLEFT", 15, -listTop)
    list:SetPoint("BOTTOMRIGHT", -36, listBottom)
    list:EnableMouseWheel(true)

    local scrollbar = CreateFrame("Slider", "WoWEditorItemScrollBar", frame, "UIPanelScrollBarTemplate")
    scrollbar:SetPoint("TOPLEFT", list, "TOPRIGHT", 6, -16)
    scrollbar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 6, 16)
    scrollbar:SetOrientation("VERTICAL")
    scrollbar:SetValueStep(1)
    scrollbar:SetObeyStepOnDrag(true)
    scrollbar.scrollStep = 1
    scrollbar:EnableMouseWheel(true)

    local status = PaperText(frame, "GameFontNormalSmall")
    status:SetPoint("BOTTOMLEFT", 15, 10)
    status:SetPoint("BOTTOMRIGHT", -15, 10)
    status:SetWordWrap(false)

    local browser = {}
    local libraries = { ORIGINAL = NewState(), CUSTOM = NewState() }
    local library = "ORIGINAL"
    local active, settingQuery, settingScroll, timerQueued = false, false, false, false
    local inFlight, nextRequestAt = nil, 0
    local notifiedSelection
    local buttons = {}
    local visibleRows = 9
    local scrollMaximum

    local function UpdateRows()
        local height = frame:GetHeight()
        if height == 0 then height = parent:GetHeight() end
        if height > listTop + listBottom then
            visibleRows = math.max(1, math.min(maxVisibleRows, math.floor((height - listTop - listBottom) / rowHeight)))
        end
        local state = libraries[library]
        local maximum = math.max(0, (state.total or 0) - visibleRows)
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

        local shown = 0
        for index, button in ipairs(buttons) do
            local item = index <= visibleRows and state.rows[state.top + index - 1] or nil
            button.item = item
            if item then
                button.label:SetText((item.name:gsub("|", "||")))
                button.id:SetText(tostring(item.id))
                shown = shown + 1
            end
            button.selected:SetShown(item ~= nil and state.selection ~= nil and state.selection.id == item.id)
            button:SetShown(item ~= nil)
        end

        local visibleEnd = math.min(state.top + visibleRows, state.total or visibleRows)
        if state.error then
            status:SetText(state.error)
        elseif state.total == 0 then
            status:SetText(state.query == "" and "No items in this library." or "No items match.")
        elseif shown < visibleEnd - state.top then
            status:SetText("Loading items...")
        else
            status:SetText(("%d–%d of %d"):format(state.top + 1, visibleEnd, state.total or 0))
        end
    end

    local function NotifySelection()
        if active and onSelect then
            notifiedSelection = libraries[library].selection
            onSelect(notifiedSelection)
        end
    end

    local function ApplyState()
        settingQuery = true
        query:SetText(libraries[library].query)
        settingQuery = false
        UpdateRows()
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
        if not active or not frame:IsVisible() or inFlight then return end
        local currentLibrary = library
        local state = libraries[currentLibrary]
        if state.error then return end

        local offset = 0
        if state.revision ~= 0 then
            local finish = math.min(state.top + visibleRows + prefetchRows, state.total)
            offset = state.top
            while offset < finish and state.rows[offset] do offset = offset + 1 end
            if offset >= finish then return end
        end
        local now = GetTime()
        if now < nextRequestAt then
            Schedule(nextRequestAt - now)
            return
        end

        local ticket = {}
        inFlight = ticket
        nextRequestAt = now + searchInterval
        local accepted = request("ITEM_CATALOG", { currentLibrary, offset, state.revision, EncodeQuery(state.query) }, function(result, value)
            if inFlight == ticket then inFlight = nil end
            if libraries[currentLibrary] == state then
                local visible = active and currentLibrary == library
                if result == "OK" then
                    local received = ReadPage(state, currentLibrary, offset, value)
                    if received then
                        state.top = math.min(state.restoreTop or state.top, math.max(0, state.total - visibleRows))
                        state.restoreTop, state.throttled = nil, nil
                        local low, high = state.top - cacheBehind, state.top + cacheAhead
                        for position, item in pairs(state.rows) do
                            if position < low or position > high then
                                state.rows[position] = nil
                                state.positions[item.id] = nil
                            end
                        end
                        for index, item in ipairs(received) do
                            local position = offset + index - 1
                            if position >= low and position <= high then
                                state.rows[position] = item
                                state.positions[item.id] = position
                            end
                            if state.selectId == item.id then
                                state.selection, state.selectId = item, nil
                                if visible then NotifySelection() end
                            end
                        end
                    else
                        state.error = "Invalid item catalog reply. Search to retry."
                    end
                elseif value == "CATALOG_CHANGED" and state.revision ~= 0 then
                    libraries[currentLibrary] = NewState(state.query, state.top, state.selectId)
                    if visible and state.selection then NotifySelection() end
                elseif value == "RATE_LIMITED" and state.throttled ~= offset then
                    state.throttled = offset
                    nextRequestAt = math.max(nextRequestAt, GetTime() + 0.3)
                elseif value ~= "CANCELED" then
                    state.error = errors[value] or "Unable to load items. Search to retry."
                end
                if visible then UpdateRows() end
            end
            self:Pump()
        end)
        if accepted then
            state.busyRetries = nil
        elseif inFlight == ticket then
            inFlight = nil
            -- The shared transport may be occupied by a higher-priority editor action.
            state.busyRetries = (state.busyRetries or 0) + 1
            if state.busyRetries <= 3 then Schedule(searchInterval) end
        end
    end

    function browser:SetActive(enabled)
        enabled = not not enabled
        if active == enabled then
            if active then self:Pump() end
            return
        end
        active = enabled
        frame:SetShown(active)
        if active then
            libraries[library].busyRetries = nil
            ApplyState()
            if notifiedSelection ~= libraries[library].selection then NotifySelection() end
            self:Pump()
        else
            query:ClearFocus()
        end
    end

    function browser:GetSelection()
        return libraries[library].selection
    end

    function browser:GetLibrary()
        return library
    end

    function browser:SetLibrary(value)
        if not libraries[value] or value == library then return end
        library = value
        libraries[value].busyRetries = nil
        PanelTemplates_SetTab(frame, value == "ORIGINAL" and 1 or 2)
        ApplyState()
        if onLibraryChanged then onLibraryChanged(value) end
        NotifySelection()
        self:Pump()
    end

    function browser:Refresh(value)
        value = value or library
        local state = libraries[value]
        if not state then return end
        libraries[value] = NewState(state.query, state.restoreTop or state.top, state.selectId)
        if value == library then
            if state.selection then NotifySelection() end
            UpdateRows()
            self:Pump()
        end
    end

    function browser:ShowItem(id)
        local itemId = UInt(tostring(id))
        if not itemId or itemId == 0 then return end
        libraries.CUSTOM = NewState(tostring(itemId), 0, itemId)
        if library ~= "CUSTOM" then
            self:SetLibrary("CUSTOM")
        else
            ApplyState()
            NotifySelection()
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
        libraries[library] = NewState(text)
        ApplyState()
        NotifySelection()
        browser:Pump()
    end

    local function Scroll(position)
        if settingScroll then return end
        local state = libraries[library]
        state.top = math.max(0, math.min(math.floor(position + 0.5), (state.total or 0) - visibleRows))
        state.error, state.throttled, state.busyRetries = nil, nil, nil
        UpdateRows()
        browser:Pump()
    end

    original:SetScript("OnClick", function() browser:SetLibrary("ORIGINAL") end)
    custom:SetScript("OnClick", function() browser:SetLibrary("CUSTOM") end)
    search:SetScript("OnClick", RunSearch)
    query:SetScript("OnEnterPressed", RunSearch)
    query:SetScript("OnEscapePressed", query.ClearFocus)
    query:HookScript("OnTextChanged", function()
        if active and not settingQuery and libraries[library].query ~= "" and not query:GetText():find("[^ ]") then RunSearch() end
    end)
    local function Wheel(_, delta) Scroll(libraries[library].top - delta * 3) end
    list:SetScript("OnMouseWheel", Wheel)
    scrollbar:SetScript("OnMouseWheel", Wheel)
    scrollbar:SetScript("OnValueChanged", function(_, value) Scroll(value) end)

    for index = 1, maxVisibleRows do
        local button = CreateFrame("Button", nil, list)
        button:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
        button:SetPoint("TOPRIGHT", 0, -(index - 1) * rowHeight)
        button:SetHeight(rowHeight)
        local highlight = button:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetColorTexture(0.67, 0.47, 0.23, 0.24)
        button.selected = button:CreateTexture(nil, "BACKGROUND")
        button.selected:SetAllPoints()
        button.selected:SetColorTexture(0.49, 0.28, 0.10, 0.34)
        button.selected:Hide()
        button.id = PaperText(button, "GameFontNormalSmall")
        button.id:SetPoint("RIGHT", -6, 0)
        button.id:SetWidth(68)
        button.id:SetJustifyH("RIGHT")
        button.label = PaperText(button, "GameFontNormal")
        button.label:SetPoint("LEFT", 6, 0)
        button.label:SetPoint("RIGHT", button.id, "LEFT", -6, 0)
        button.label:SetWordWrap(false)
        button:EnableMouseWheel(true)
        button:SetScript("OnMouseWheel", Wheel)
        button:SetScript("OnClick", function()
            local state = libraries[library]
            if not button.item then return end
            state.selection, state.selectId = button.item, nil
            UpdateRows()
            NotifySelection()
        end)
        buttons[index] = button
    end

    frame:HookScript("OnSizeChanged", function()
        if active then
            UpdateRows()
            browser:Pump()
        end
    end)
    UpdateRows()
    return browser
end
