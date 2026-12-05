local _, editor = ...

local axes = {
    { name = "Lateral", label = "Lateral (Left / Right)", reach = 5, limit = 30, factor = 10 },
    { name = "Forward", label = "Forward / Back", reach = 5, limit = 30, factor = 10 },
    { name = "Elevation", label = "Elevation (Raise / Lower)", reach = 3, limit = 10, factor = 10 },
    { name = "Rotation", label = "Rotation", reach = 360, limit = 360, factor = 1 },
}

local function ToTicks(value, factor)
    local magnitude = math.floor(math.abs(value) * factor + 0.5)
    return value < 0 and -magnitude or magnitude
end

local function ReadNumber(text)
    if text:match("^%s*[+-]?%d+%.?%d*%s*$") or text:match("^%s*[+-]?%.%d+%s*$") then
        return tonumber(text)
    end
end

local function ShowValue(row)
    if row.dirty then return end
    local format = row.axis.factor == 1 and "%d" or "%.1f"
    local text = row.ticks and format:format(row.ticks / row.axis.factor) or ""
    if row.input:GetText() ~= text then
        row.input:SetText(text)
    end
end

local function SyncSlider(row)
    local axis = row.axis
    local value = (row.ticks or 0) / axis.factor
    local reach = math.max(row.reach or axis.reach, math.ceil(math.abs(value)))
    row.painting = true
    if row.reach ~= reach then
        row.slider:SetMinMaxValues(axis.factor == 1 and 0 or -reach, reach)
        row.reach = reach
    end
    row.slider:SetValue(value)
    row.painting = false
end

local function AddLabel(parent, x, y, text)
    local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("TOPLEFT", x, y)
    label:SetTextColor(0.18, 0.09, 0.04)
    label:SetText(text)
end

function editor.CreatePlacementControls(parent, onChange, onInteraction, onReset, onInvalid)
    local rows = {}
    local controls = {}
    local reset
    local enabled = false

    local function Commit(row)
        if not row.dirty then return end

        local value = ReadNumber(row.input:GetText())
        local minimum = row.axis.factor == 1 and 0 or -row.axis.limit
        row.dirty = false
        if not value or value < minimum or value > row.axis.limit then
            ShowValue(row)
            onInvalid(("Enter a number from %d to %d for %s."):format(minimum, row.axis.limit, row.axis.label))
        else
            local ticks = ToTicks(value, row.axis.factor)
            local changed = ticks ~= row.ticks
            row.ticks = ticks
            SyncSlider(row)
            ShowValue(row)
            if changed then
                onChange(row.index, ticks)
            end
        end
        onInteraction()
    end

    local function EndDrag(row)
        if not row.dragging then return end
        row.dragging = false
        row.slider:SetScript("OnUpdate", nil)
        onInteraction()
    end

    for index, axis in ipairs(axes) do
        local y = -337 - (index - 1) * 23
        local name = "WoWEditorPlacement" .. axis.name
        AddLabel(parent, 17, y - 3, axis.label)
        AddLabel(parent, 430, y - 3, axis.factor == 1 and "°" or "yd")

        local slider = CreateFrame("Slider", name, parent, "UISliderTemplate")
        slider:SetPoint("TOPLEFT", 166, y)
        slider:SetSize(201, 15)
        slider:SetOrientation("HORIZONTAL")
        slider:SetValueStep(1 / axis.factor)
        slider:SetObeyStepOnDrag(true)
        if slider.SetHitRectInsets then
            slider:SetHitRectInsets(0, 0, -2, -2)
        end
        if slider.Thumb then
            slider.Thumb:SetSize(24, 24)
        end

        local input = CreateFrame("EditBox", name .. "Value", parent, "InputBoxTemplate")
        input:SetPoint("TOPLEFT", 380, y + 2)
        input:SetSize(44, 19)
        input:SetAutoFocus(false)
        input:SetJustifyH("RIGHT")
        input:SetMaxLetters(16)

        local row = { axis = axis, index = index, slider = slider, input = input }
        rows[index] = row
        slider:SetScript("OnValueChanged", function(_, value)
            if not enabled or row.painting then return end
            local ticks = ToTicks(value, axis.factor)
            if ticks ~= row.ticks then
                row.ticks = ticks
                ShowValue(row)
                onChange(index, ticks)
            end
        end)
        slider:SetScript("OnMouseDown", function(_, button)
            if not enabled or button ~= "LeftButton" or row.dragging then return end
            row.dragging = true
            slider:SetScript("OnUpdate", function()
                if not IsMouseButtonDown("LeftButton") then
                    EndDrag(row)
                end
            end)
            onInteraction()
        end)
        slider:SetScript("OnMouseUp", function(_, button)
            if button == "LeftButton" then
                EndDrag(row)
            end
        end)
        slider:SetScript("OnHide", function() EndDrag(row) end)

        input:HookScript("OnTextChanged", function(_, fromUser)
            if enabled and fromUser and not row.dirty then
                row.dirty = true
                onInteraction()
            end
        end)
        input:SetScript("OnEnterPressed", function()
            Commit(row)
            input:ClearFocus()
        end)
        input:HookScript("OnEditFocusLost", function() Commit(row) end)
        input:SetScript("OnEscapePressed", function()
            local wasDirty = row.dirty
            row.dirty = false
            ShowValue(row)
            input:ClearFocus()
            if wasDirty then onInteraction() end
        end)
    end

    reset = CreateFrame("Button", "WoWEditorPlacementReset", parent, "UIPanelButtonTemplate")
    reset:SetPoint("TOPLEFT", 17, -434)
    reset:SetSize(125, 22)
    reset:SetText("Reset Position")
    reset:SetScript("OnClick", function()
        if not enabled then return end
        for _, row in ipairs(rows) do
            row.dirty = false
            ShowValue(row)
            row.input:ClearFocus()
        end
        onReset()
        onInteraction()
    end)

    function controls:Update(values, available)
        enabled = not not (values and available)
        for index, row in ipairs(rows) do
            if not enabled then
                row.dirty = false
                row.dragging = false
                row.slider:SetScript("OnUpdate", nil)
                row.input:ClearFocus()
            end
            row.slider:SetEnabled(enabled)
            row.input:SetEnabled(enabled)
            if not row.dragging then
                if row.ticks and not values then row.reach = nil end
                row.ticks = values and values[index]
                SyncSlider(row)
                ShowValue(row)
            end
        end
        reset:SetEnabled(enabled)
    end

    function controls:IsEditing()
        for _, row in ipairs(rows) do
            if row.dragging or row.dirty then return true end
        end
        return false
    end

    controls:Update(nil, false)
    return controls
end
