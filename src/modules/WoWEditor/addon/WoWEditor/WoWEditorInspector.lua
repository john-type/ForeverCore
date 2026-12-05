local _, editor = ...

local sections = {
    { key = "GENERAL", name = "General", label = "General", x = 0, width = 49 },
    { key = "COMBAT", name = "Combat", label = "Combat", x = 50, width = 49 },
    { key = "MOVEMENT", name = "Move", label = "Move", x = 100, width = 43 },
    { key = "OTHER", name = "Other", label = "Other", x = 144, width = 50 },
    { key = "SPAWN", name = "Spawn", label = "Spawn Target", x = 0, y = -23, width = 92 },
}
local visibleRows, rowHeight = 6, 14
local maxFields, maxOffset = 64, 1024

local function Split(text, delimiter)
    local fields = {}
    local start = 1
    while true do
        local stop = text:find(delimiter, start, true)
        if not stop then
            fields[#fields + 1] = text:sub(start)
            return fields
        end
        fields[#fields + 1] = text:sub(start, stop - 1)
        start = stop + 1
    end
end

local function Unsigned(text)
    if type(text) == "string" and text:match("^%d+$") then
        local number = tonumber(text)
        if number and number <= 4294967295 then
            return number
        end
    end
end

local function SpawnID(text)
    if type(text) == "string" and text:match("^[1-9]%d*$")
        and (#text < 20 or (#text == 20 and text <= "18446744073709551615")) then
        return text
    end
end

local function Plain(text)
    return (tostring(text):gsub("[%z\1-\31\127]", " "):gsub("|", "||"))
end

local function Decode(text)
    if text:gsub("%%[%da-fA-F][%da-fA-F]", ""):find("%", 1, true) then
        return
    end
    return Plain((text:gsub("%%([%da-fA-F][%da-fA-F])", function(hex)
        return string.char(tonumber(hex, 16))
    end)))
end

local function ParsePage(text, offset)
    if type(text) ~= "string" or #text > 255 then
        return
    end
    local fields = Split(text, "|")
    local nextOffset = Unsigned(fields[1])
    local endOffset = offset + #fields - 2
    if #fields < 2 or #fields > maxFields or not nextOffset or endOffset > maxOffset
        or (nextOffset ~= 0 and (nextOffset ~= endOffset or #fields == 2)) then
        return
    end

    local rows = {}
    for index = 3, #fields do
        local label, value = fields[index]:match("^([^,]+),([^,]*)$")
        if not label then
            return
        end
        label, value = Decode(label), Decode(value)
        if not label or not value then
            return
        end
        rows[#rows + 1] = { label, value }
    end
    return nextOffset, fields[2], rows
end

local function CreateLabel(parent, x, y, width, align)
    local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("TOPLEFT", x, y)
    label:SetWidth(width)
    label:SetJustifyH(align or "LEFT")
    label:SetTextColor(0.18, 0.09, 0.04)
    return label
end

local function CreateButton(parent, suffix, text, x, y, width)
    local button = CreateFrame("Button", "WoWEditorInspector" .. suffix, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 19)
    button:SetPoint("TOPLEFT", x, y)
    button:SetText(text)
    return button
end

local function PageState()
    return { rows = {}, top = 1, nextOffset = 0, loaded = false }
end

function editor.CreateCreatureInspector(parent, request)
    local frame = CreateFrame("Frame", "WoWEditorCreatureInspector", parent)
    frame:SetPoint("TOPLEFT", 17, -109)
    frame:SetSize(194, 154)
    frame:EnableMouseWheel(true)

    local tabs = {}
    for _, section in ipairs(sections) do
        tabs[section.key] = CreateButton(frame, section.name, section.label, section.x, section.y or 0, section.width)
    end
    local targetLabel = CreateLabel(frame, 97, -28, 97, "RIGHT")
    targetLabel:SetWordWrap(false)
    local statusLabel = CreateLabel(frame, 1, -47, 192)
    statusLabel:SetWordWrap(true)
    local pageLabel = CreateLabel(frame, 62, -139, 70, "CENTER")
    pageLabel:SetWordWrap(false)
    local previous = CreateButton(frame, "Previous", "Previous", 0, -134, 59)
    local nextButton = CreateButton(frame, "Next", "Next", 135, -134, 59)

    local widgets = {}
    for index = 1, visibleRows do
        local line = CreateFrame("Frame", nil, frame)
        line:SetSize(194, rowHeight)
        line:SetPoint("TOPLEFT", 0, -44 - (index - 1) * rowHeight)
        line:EnableMouse(true)
        line:EnableMouseWheel(true)
        line.label = CreateLabel(line, 2, -1, 91)
        line.value = CreateLabel(line, 95, -1, 97, "RIGHT")
        line.label:SetWordWrap(false)
        line.value:SetWordWrap(false)
        line:SetScript("OnEnter", function(self)
            if self.row and GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(self.row[1], 1, 0.82, 0.45, true)
                GameTooltip:AddLine(self.row[2], 1, 1, 1, true)
                GameTooltip:Show()
            end
        end)
        line:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        widgets[index] = line
    end

    local active = "GENERAL"
    local supported, hasTarget, ready = false, false, false
    local entry, basicRows, templatePages = nil, {}, {}
    local spawn, reading

    local function ActiveState()
        if active == "SPAWN" then
            if not hasTarget then return end
            if not spawn then spawn = PageState() end
            return spawn
        end
        if not entry then return end
        if not templatePages[active] then
            templatePages[active] = PageState()
        end
        return templatePages[active]
    end

    local function Rows(state)
        if active == "GENERAL" and state and not state.loaded then
            return basicRows
        end
        return state and state.rows or {}
    end

    local function Render()
        local state = ActiveState()
        local rows = Rows(state)
        local isReading = reading and reading.state == state and reading.section == active
        local top = state and state.top or 1
        local canChangeTab = supported and (ready or reading ~= nil)

        for _, section in ipairs(sections) do
            local button = tabs[section.key]
            button:SetEnabled((section.key == "SPAWN" and canChangeTab)
                or (section.key ~= "SPAWN" and entry ~= nil
                    and (canChangeTab or section.key == "GENERAL" and not supported)) or false)
            button:SetAlpha(active == section.key and 1 or 0.78)
        end
        if active == "SPAWN" and state and state.subject then
            targetLabel:SetText("Spawn " .. state.subject)
        else
            targetLabel:SetText("")
        end

        local text = ""
        if #rows == 0 then
            if active == "SPAWN" and not hasTarget then
                text = "Target a creature to inspect its spawn."
            elseif active ~= "SPAWN" and not entry then
                text = "Select a creature template."
            elseif isReading then
                text = "Reading details..."
            elseif state and state.failed then
                text = "Details unavailable. Select the tab to retry."
            elseif state and state.loaded then
                text = "No details in this section."
            end
        end
        statusLabel:SetText(text)
        for index, widget in ipairs(widgets) do
            local row = rows[top + index - 1]
            if widget.row ~= row and GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(widget) then
                GameTooltip:Hide()
            end
            widget.row = row
            if row then
                widget.label:SetText(row[1])
                widget.value:SetText(row[2])
            end
            widget:SetShown(row ~= nil)
        end
        local last = math.min(#rows, top + visibleRows - 1)
        local hasMore = state and state.loaded and state.nextOffset > 0
        if isReading then
            pageLabel:SetText("Reading...")
        elseif #rows > 0 then
            pageLabel:SetText(("%d–%d%s"):format(top, last, hasMore and "+" or ""))
        else
            pageLabel:SetText("")
        end
        previous:SetEnabled(top > 1)
        nextButton:SetEnabled((last < #rows or (hasMore and ready and not reading)) or false)
    end

    local function Fetch(state, offset, advance)
        if not ready or not supported or reading or not state then
            return
        end

        local section = active
        local templateEntry = entry
        local expectedSpawn = state.subject
        local requestedTop = state.top
        local context = { section = section, state = state }
        reading = context
        state.failed = nil
        Render()

        local function IsCurrent()
            return active == section and ActiveState() == state
        end

        local function ReadError()
            if reading ~= context then return end
            reading = nil
            if IsCurrent() then
                state.failed = true
            end
            Render()
        end

        local function ReadSuccess(text)
            if reading ~= context then return true end
            if not IsCurrent() then
                reading = nil
                Render()
                return true
            end

            local nextOffset, subject, rows = ParsePage(text, offset)
            local matchingSubject
            if section == "SPAWN" then
                matchingSubject = SpawnID(subject) and (not expectedSpawn or subject == expectedSpawn)
            else
                matchingSubject = Unsigned(subject) == templateEntry
            end
            if not nextOffset or not matchingSubject then
                ReadError()
                return false
            end

            reading = nil
            if offset == 0 then
                state.rows, state.top = {}, 1
            end
            local countBefore = #state.rows
            for _, row in ipairs(rows) do
                state.rows[#state.rows + 1] = row
            end
            state.subject, state.nextOffset, state.loaded = subject, nextOffset, true
            if advance and #rows > 0 and state.top == requestedTop then
                state.top = math.min(countBefore + 1, math.max(1, #state.rows - visibleRows + 1))
            end
            Render()
            return true
        end

        local started
        if section == "SPAWN" then
            started = request("SPAWN_INSPECT", { expectedSpawn or "0", offset }, "Reading spawn details...", ReadSuccess, ReadError)
        else
            started = request("NPC_INSPECT", { templateEntry, section, offset }, "Reading creature details...", ReadSuccess, ReadError)
        end
        if started == false then ReadError() end
    end

    local function FetchFirst()
        local state = ActiveState()
        if state and not state.loaded and not state.failed then
            Fetch(state, 0, false)
        end
    end

    local function Scroll(amount)
        local state = ActiveState()
        if not state then return end
        local rows = Rows(state)
        local bottom = math.max(1, #rows - visibleRows + 1)
        if amount > 0 and state.top == bottom and state.loaded and state.nextOffset > 0 then
            Fetch(state, state.nextOffset, true)
        else
            state.top = math.max(1, math.min(bottom, state.top + amount))
            Render()
        end
    end

    local function OnMouseWheel(_, direction)
        Scroll(direction > 0 and -3 or 3)
    end

    frame:SetScript("OnMouseWheel", OnMouseWheel)
    for _, widget in ipairs(widgets) do widget:SetScript("OnMouseWheel", OnMouseWheel) end
    previous:SetScript("OnClick", function() Scroll(-visibleRows) end)
    nextButton:SetScript("OnClick", function() Scroll(visibleRows) end)

    for _, section in ipairs(sections) do
        local key = section.key
        tabs[key]:SetScript("OnClick", function()
            local refresh = active == "SPAWN" and key == "SPAWN" and ready and not reading
            active = key
            if refresh then spawn = nil end
            local state = ActiveState()
            if state then state.failed = nil end
            Render()
            FetchFirst()
        end)
    end

    local inspector = {}

    function inspector:ShowTemplate(newEntry, rows)
        if entry ~= newEntry then
            templatePages = {}
            entry = newEntry
        end
        basicRows = {}
        for _, row in ipairs(rows or {}) do
            basicRows[#basicRows + 1] = { Plain(row[1]), Plain(row[2]) }
        end
        Render()
    end

    function inspector:Update(newSupported, newHasTarget, newReady)
        if supported and not newSupported then
            active, templatePages, spawn, reading = "GENERAL", {}, nil, nil
        elseif hasTarget ~= newHasTarget then
            spawn = nil
        end
        supported, hasTarget, ready = newSupported, newHasTarget, newReady
        Render()
        FetchFirst()
    end

    function inspector:TargetChanged()
        spawn = nil
        Render()
    end

    function inspector:ContextChanged()
        templatePages.GENERAL, templatePages.COMBAT, templatePages.OTHER = nil, nil, nil
        spawn = nil
        Render()
    end

    Render()
    return inspector
end
