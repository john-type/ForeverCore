local _, editor = ...

local axes = {
    { name = "Lateral", label = "Left / Right", fixedReach = 50, limit = 100, factor = 10 },
    { name = "Forward", label = "Forward / Back", fixedReach = 50, limit = 100, factor = 10 },
    { name = "Elevation", label = "Elevation", reach = 3, limit = 10, factor = 10, minimum = 0 },
    { name = "Rotation", label = "Rotation", reach = 360, limit = 360, factor = 1, minimum = 0 },
}

local nudges = {
    { "Left", "Left", 1, -1 }, { "Forward", "Forward", 2, 1 },
    { "Right", "Right", 1, 1 }, { "Raise", "Raise", 3, 1 },
    { "Counterclockwise", "Turn CCW", 4, 1 }, { "Back", "Back", 2, -1 },
    { "Clockwise", "Turn CW", 4, -1 }, { "Lower", "Lower", 3, -1 },
}

local moveSteps = { 1, 5, 10, 50 }
local turnSteps = { 1, 5, 15, 45 }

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
    local reach = axis.fixedReach or math.max(row.reach or axis.reach, math.ceil(math.abs(value)))
    local minimum = axis.minimum or -reach
    row.painting = true
    if row.reach ~= reach then
        row.slider:SetMinMaxValues(minimum, reach)
        row.reach = reach
    end
    -- Exact entry and precision buttons can move farther than the horizontal tracks cover.
    row.slider:SetValue(math.max(minimum, math.min(reach, value)))
    row.painting = false
end

local function AddLabel(parent, point, offset, text)
    local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint(point, offset, 0)
    label:SetTextColor(0.25, 0.13, 0.055)
    label:SetText(text)
    return label
end

local function CreateButton(parent, name, x, y, width, text, onClick)
    local button = CreateFrame("Button", name, parent, "UIPanelButtonTemplate")
    button:SetPoint("TOPLEFT", x, y)
    button:SetSize(width, 22)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    return button
end

function editor.CreatePlacementControls(parent, onChange, onInteraction, onReset, onInvalid)
    local rows = {}
    local controls = {}
    local enabled = false
    local canReset = false
    local buttonMode = false
    local moveStep, turnStep = 1, 1
    local nudgeButtons = {}
    local sliderPanel = CreateFrame("Frame", "WoWEditorPlacementSliders", parent)
    sliderPanel:SetAllPoints()
    local nudgePanel = CreateFrame("Frame", "WoWEditorPlacementNudges", parent)
    nudgePanel:SetAllPoints()
    nudgePanel:Hide()

    local function NudgeValue(axisIndex, direction)
        local row = rows[axisIndex]
        if not row.ticks then return end
        if row.axis.factor == 1 then
            return (row.ticks + direction * turnSteps[turnStep]) % 360
        end
        local minimum = row.axis.minimum or -row.axis.limit
        return math.max(minimum * row.axis.factor,
            math.min(row.axis.limit * row.axis.factor, row.ticks + direction * moveSteps[moveStep]))
    end

    local function UpdateNudgeButtons()
        for index, nudge in ipairs(nudges) do
            local axisIndex = nudge[3]
            local value = NudgeValue(axisIndex, nudge[4])
            nudgeButtons[index]:SetEnabled(enabled and buttonMode and value ~= nil and value ~= rows[axisIndex].ticks)
        end
    end

    local function ApplyTicks(row, ticks)
        local changed = ticks ~= row.ticks
        row.ticks, row.latestTicks = ticks, ticks
        SyncSlider(row)
        ShowValue(row)
        if changed then
            onChange(row.index, ticks)
        end
    end

    local function Commit(row)
        if not row.dirty then return end

        local value = ReadNumber(row.input:GetText())
        local minimum = row.axis.minimum or -row.axis.limit
        row.dirty = false
        if not value or value < minimum or value > row.axis.limit then
            ShowValue(row)
            onInvalid(("Enter a number from %d to %d for %s."):format(minimum, row.axis.limit, row.axis.label))
        else
            ApplyTicks(row, ToTicks(value, row.axis.factor))
        end
        onInteraction()
    end

    local function EndDrag(row)
        if not row.dragging then return end
        row.dragging = false
        row.slider:SetScript("OnUpdate", nil)
        row.ticks = row.latestTicks
        SyncSlider(row)
        ShowValue(row)
        onInteraction()
    end

    for index, axis in ipairs(axes) do
        local y = -2 - (index - 1) * 35
        local name = "WoWEditorPlacement" .. axis.name
        local field = CreateFrame("Frame", nil, sliderPanel)
        field:SetPoint("TOPLEFT", 12, y)
        field:SetPoint("TOPRIGHT", -12, y)
        field:SetHeight(34)
        AddLabel(field, "LEFT", 5, axis.label)
        AddLabel(field, "RIGHT", -3, axis.factor == 1 and "°" or "yd")

        if index < #axes then
            local rule = field:CreateTexture(nil, "BORDER")
            rule:SetPoint("BOTTOMLEFT")
            rule:SetPoint("BOTTOMRIGHT")
            rule:SetHeight(1)
            rule:SetColorTexture(0.42, 0.26, 0.12, 0.23)
        end

        local slider = CreateFrame("Slider", name, field, "UISliderTemplate")
        slider:SetPoint("LEFT", 112, 0)
        slider:SetSize(218, 22)
        slider:SetOrientation("HORIZONTAL")
        slider:SetValueStep(1 / axis.factor)
        slider:SetObeyStepOnDrag(true)
        if slider.SetHitRectInsets then
            slider:SetHitRectInsets(0, 0, -4, -4)
        end
        if slider.Thumb then
            slider.Thumb:SetSize(32, 32)
        end

        local input = CreateFrame("EditBox", name .. "Value", field, "InputBoxTemplate")
        input:SetPoint("RIGHT", -23, 0)
        input:SetSize(56, 24)
        -- Let the parchment show through the native input art behind the brown text.
        for _, texture in ipairs({ input.Left, input.Middle, input.Right }) do
            texture:SetHeight(24)
            texture:SetAlpha(0.28)
        end
        input:SetFontObject(GameFontNormalLarge)
        input:SetTextColor(0.20, 0.095, 0.035)
        input:SetTextInsets(2, 4, 0, 0)
        input:SetAutoFocus(false)
        input:SetJustifyH("RIGHT")
        input:SetMaxLetters(16)

        local row = { axis = axis, index = index, slider = slider, input = input }
        rows[index] = row
        slider:SetScript("OnValueChanged", function(_, value)
            if not enabled or buttonMode or row.painting then return end
            local ticks = ToTicks(value, axis.factor)
            if ticks ~= row.ticks then
                row.ticks = ticks
                row.latestTicks = ticks
                ShowValue(row)
                onChange(index, ticks)
            end
        end)
        slider:SetScript("OnMouseDown", function(_, button)
            if not enabled or buttonMode or button ~= "LeftButton" or row.dragging then return end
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
            if enabled and not buttonMode and fromUser and not row.dirty then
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

    for index, nudge in ipairs(nudges) do
        local name, text, axisIndex, direction = unpack(nudge)
        local x, y = 9 + (index - 1) % 4 * 108, index <= 4 and -16 or -51
        nudgeButtons[index] = CreateButton(nudgePanel, "WoWEditorNudge" .. name, x, y, 101, text, function()
            if not enabled or not buttonMode then return end
            local row = rows[axisIndex]
            local value = NudgeValue(axisIndex, direction)
            if value and value ~= row.ticks then
                ApplyTicks(row, value)
                UpdateNudgeButtons()
            end
        end)
    end

    local moveStepButton = CreateButton(nudgePanel, "WoWEditorPlacementMoveStep", 9, -86, 131, "Step 0.1 yd", function(button)
        if not enabled or not buttonMode then return end
        moveStep = moveStep % #moveSteps + 1
        button:SetText(("Step %g yd"):format(moveSteps[moveStep] / 10))
    end)
    local turnStepButton = CreateButton(nudgePanel, "WoWEditorPlacementTurnStep", 149, -86, 131, "Turn 1°", function(button)
        if not enabled or not buttonMode then return end
        turnStep = turnStep % #turnSteps + 1
        button:SetText(("Turn %d°"):format(turnSteps[turnStep]))
    end)

    local function UpdateModeEnabled()
        for _, row in ipairs(rows) do
            row.slider:SetEnabled(enabled and not buttonMode)
            row.input:SetEnabled(enabled and not buttonMode)
        end
        moveStepButton:SetEnabled(enabled and buttonMode)
        turnStepButton:SetEnabled(enabled and buttonMode)
        UpdateNudgeButtons()
    end

    local reset = CreateButton(parent, "WoWEditorPlacementReset", 17, -145, 125, "Reset Position", function()
        if not canReset then return end
        for _, row in ipairs(rows) do
            row.dirty = false
            row.reach = nil
            ShowValue(row)
            row.input:ClearFocus()
        end
        onReset()
        onInteraction()
    end)

    local mode = CreateFrame("Button", "WoWEditorPlacementMode", parent)
    mode:SetPoint("TOPRIGHT", -12, -145)
    mode:SetSize(132, 22)
    mode:SetFontString(AddLabel(mode, "CENTER", 0, ""))
    mode:SetText("Precision Buttons")
    local highlight = mode:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(0.42, 0.26, 0.12, 0.12)
    mode:SetScript("OnClick", function(button)
        if not enabled then return end
        for _, row in ipairs(rows) do
            Commit(row)
            row.input:ClearFocus()
        end
        buttonMode = not buttonMode
        sliderPanel:SetShown(not buttonMode)
        nudgePanel:SetShown(buttonMode)
        button:SetText(buttonMode and "Sliders" or "Precision Buttons")
        UpdateModeEnabled()
        onInteraction()
    end)

    function controls:Update(values, available, resync)
        canReset = not not available
        enabled = not not (values and canReset)
        for index, row in ipairs(rows) do
            if not enabled then
                row.dirty = false
                row.dragging = false
                row.slider:SetScript("OnUpdate", nil)
                row.input:ClearFocus()
            end
            row.latestTicks = values and values[index]
            if not row.dragging or resync then
                if row.ticks and not values then row.reach = nil end
                row.ticks = row.latestTicks
                SyncSlider(row)
                ShowValue(row)
            end
        end
        reset:SetEnabled(canReset)
        mode:SetEnabled(enabled)
        mode:SetAlpha(enabled and 1 or 0.55)
        UpdateModeEnabled()
    end

    function controls:IsEditing()
        for _, row in ipairs(rows) do
            if row.dragging or row.dirty then return true end
        end
        return false
    end

    function controls:FinishEditing()
        for _, row in ipairs(rows) do
            EndDrag(row)
            row.input:ClearFocus()
        end
    end

    controls:Update(nil, false)
    return controls
end
