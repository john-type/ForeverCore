local _, editor = ...

local stats = { "Level", "Health", "Mana", "Armor" }
local statMinimum = { Level = 1, Health = 1, Mana = 0, Armor = 0 }
local statErrors = {
    INVALID_LEVEL = "That level is unavailable for this creature.",
    INVALID_HEALTH = "That health value is outside the allowed range.",
    INVALID_MANA = "That mana value is unavailable for this creature.",
    INVALID_ARMOR = "That armor value is outside the allowed range.",
    MANA_UNAVAILABLE = "This creature does not use mana.",
    NOT_FOUND = "This creature template is no longer available.",
    STATS_UNAVAILABLE = "Creature stat editing is currently unavailable on this server.",
    STAT_RANGES_UNAVAILABLE = "Creature stat ranges are currently unavailable on this server.",
    STAT_ENDPOINTS_CONFLICT = "Those stat endpoints do not fit the selected level range. Edit the values or reset the row.",
}
local statForLabel = {
    ["Spawn level"] = "Level",
    Health = "Health",
    ["Max mana"] = "Mana",
    Armor = "Armor",
}
local maxOffset = 64
local durationUnits = { { "Seconds", 1 }, { "Minutes", 60 }, { "Hours", 3600 }, { "Days", 86400 } }
local maxRespawnSeconds = 429496729
local maxCorpseSeconds = 16777216
local maxMeleeHundredths = 10000000
local minAttackMs, maxAttackMs = 100, 60000
local maxNameBytes = 48
local unknownDuration = { unit = 1 }
local respawnStatusText = { VARIES = "Varies by spawn", UNAVAILABLE = "Unavailable" }
local respawnSourceText = {
    UNIFORM = "Reset uses the shared delay from this creature's existing spawns.",
    VARIES = "Existing spawns use different delays. Reset uses the realm's new-spawn default.",
    DEFAULT = "No existing spawns were found. Reset uses the realm's new-spawn default.",
    UNAVAILABLE = "The starting delay could not be read. Leaving it blank uses the server's new-spawn default.",
}

local function ExactDuration(seconds)
    if seconds == 0 then return { amount = 0, unit = 1 } end
    for unit = #durationUnits, 1, -1 do
        local multiplier = durationUnits[unit][2]
        if seconds % multiplier == 0 then return { amount = seconds / multiplier, unit = unit } end
    end
end

local function DurationSeconds(draft)
    return draft and draft.amount and draft.amount * durationUnits[draft.unit][2]
end

local function SameDuration(first, second)
    return first == second or (first and second and first.amount == second.amount and first.unit == second.unit)
end

local function ReadDurationAmount(input)
    local text = input:GetText():match("^%s*(.-)%s*$")
    return text:match("^%d+$") and tonumber(text)
end

local function ValidDuration(amount, unit, maxSeconds)
    return amount and amount >= 1 and amount * durationUnits[unit][2] <= maxSeconds
end

local function DurationError(label, unit, maxSeconds)
    return ("Enter a whole number from 1 to %d for %s %s.")
        :format(math.floor(maxSeconds / durationUnits[unit][2]), label, durationUnits[unit][1]:lower())
end

local function ReadFixedPoint(input, places)
    local text = input:GetText():match("^%s*(.-)%s*$")
    local whole, fraction = text:match("^(%d+)%.?(%d*)$")
    if not whole then
        whole, fraction = "0", text:match("^%.(%d+)$")
    end
    if not fraction or #fraction > places then return end
    return tonumber(whole) * 10 ^ places + (tonumber(fraction) or 0) * 10 ^ (places - #fraction)
end

local function FormatDamage(hundredths)
    if hundredths == nil then return "—" end
    if hundredths % 100 == 0 then return tostring(hundredths / 100) end
    return ("%.2f"):format(hundredths / 100)
end

local function FormatAttackSpeed(milliseconds)
    if milliseconds == nil then return "—" end
    if milliseconds % 10 == 0 then return ("%.2f"):format(milliseconds / 1000) end
    return ("%.3f"):format(milliseconds / 1000)
end

function editor.GetCreatureStatError(code)
    return statErrors[code]
end

local function ReadPage(text, entry, offset)
    if type(text) ~= "string" or #text > 200 then return end
    local nextText, subject, rows = text:match("^(%d+)|(%d+)(.*)$")
    if not nextText or tonumber(subject) ~= entry or (rows ~= "" and rows:sub(1, 1) ~= "|") then
        return
    end

    local result, received = {}, 0
    for row in rows:gmatch("|([^|]*)") do
        local label, value = row:match("^([^,]+),([^,]*)$")
        if not label then return end
        received = received + 1
        local stat = statForLabel[label]
        if stat and (value:match("^%d+$") or value:match("^%d+ – %d+$")) then
            result[stat] = value
        elseif label == "Max power (raw)" then
            result.Mana = "None"
        end
    end

    local nextOffset = tonumber(nextText)
    local endOffset = offset + received
    if endOffset > maxOffset or (nextOffset ~= 0 and (received == 0 or nextOffset ~= endOffset)) then
        return
    end
    return nextOffset, result
end

local function ReadFields(text, count)
    if type(text) ~= "string" or #text > 200 then return end
    local fields = {}
    for field in (text .. "|"):gmatch("([^|]*)|") do
        fields[#fields + 1] = field
    end
    if #fields == count then return fields end
end

local function ReadStats(text, entry, ranges)
    local fields = ReadFields(text, 9)
    if not fields or fields[1] ~= tostring(entry) then return end

    local values = {}
    for index, stat in ipairs(stats) do
        local low, high = fields[index * 2], fields[index * 2 + 1]
        if low == "-" and high == "-" then
            if ranges and stat == "Level" then return end
            values[stat] = ranges and {} or (stat == "Mana" and "None" or "—")
        elseif low:match("^%d+$") and high:match("^%d+$") and tonumber(low) <= 4294967295
            and tonumber(high) <= 4294967295 and ((ranges and stat ~= "Level") or tonumber(low) <= tonumber(high)) then
            if ranges and stat == "Level" and (tonumber(low) == 0 or tonumber(high) > 255) then return end
            values[stat] = ranges and { low, high } or (low == high and low or (low .. " – " .. high))
        else
            return
        end
    end
    return values
end

local function SplitEndpoints(spec)
    if not spec then return end
    local low, high = spec:match("^([%d-]+)~([%d-]+)$")
    if not low then return spec, spec end
    return low ~= "-" and low or nil, high ~= "-" and high or nil
end

local function EndpointSpec(low, high)
    if low or high then return (low or "-") .. "~" .. (high or "-") end
end

local function ReadMeleeDefaults(text, entry, ranges)
    local fields = ReadFields(text, ranges and 9 or 5)
    if not fields or fields[1] ~= tostring(entry) then return end
    local firstStat = ranges and 5 or 2
    local minText, maxText, speedText, editable = unpack(fields, firstStat, firstStat + 3)
    if not speedText:match("^%d+$") or (editable ~= "0" and editable ~= "1") then return end
    local speed = tonumber(speedText)
    local minDamage, maxDamage = tonumber(minText), tonumber(maxText)
    local unavailable = minText == "-" and maxText == "-"
    if speed > 4294967295 or (not unavailable and (not minText:match("^%d+$") or not maxText:match("^%d+$")
        or minDamage > maxDamage or maxDamage > 4294967295)) then return end
    local result = { speed = speed, editable = editable == "1" }
    if not unavailable then result.damage = { min = minDamage, max = maxDamage } end
    if ranges then
        local low, high, sample, varies = tonumber(fields[2]), tonumber(fields[3]), tonumber(fields[4]), fields[9]
        if not low or not high or not sample or low < 1 or high > 255 or low > sample or sample > high
            or low % 1 ~= 0 or high % 1 ~= 0 or sample % 1 ~= 0 or (varies ~= "0" and varies ~= "1") then return end
        result.minLevel, result.maxLevel, result.sampleLevel = low, high, sample
        result.varies = varies == "1" and low < high
    end
    return result
end

local function SameDraft(first, second)
    if not first or not second then return false end
    for _, stat in ipairs(stats) do
        if first[stat] ~= second[stat] then return false end
    end
    return true
end

local function StatArguments(draft)
    local args = {}
    for index, stat in ipairs(stats) do
        args[index] = draft[stat] or "-"
    end
    return args
end

local function AddButton(parent, name, label, width)
    local button = CreateFrame("Button", name, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 22)
    button:SetText(label)
    return button
end

local function LayoutRow(row, index, count)
    local top, spacing, height = 8, 39, 36
    if count >= 6 then
        top, spacing, height = 4, 27, 26
    elseif count == 5 then
        top, spacing, height = 5, 32, 30
    end
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 12, -top - (index - 1) * spacing)
    row:SetPoint("TOPRIGHT", -12, -top - (index - 1) * spacing)
    row:SetHeight(height)
end

local function AddCustomizationMarker(row, label)
    local marker
    local red, green, blue = 181 / 255, 138 / 255, 64 / 255
    if C_Texture.GetAtlasExists("Pencil-Icon") then
        marker = CreateFrame("Frame", nil, row)
        local pencil = marker:CreateTexture(nil, "OVERLAY", nil, 0)
        pencil:SetAllPoints(marker)
        pencil:SetAtlas("Pencil-Icon", false)
        pencil:SetDesaturated(true)
        pencil:SetBlendMode("BLEND")
        pencil:SetVertexColor(red, green, blue, 1)

        -- Add warmth in proportion to the original shading so dark details receive less lift.
        local highlight = marker:CreateTexture(nil, "OVERLAY", nil, 1)
        highlight:SetAllPoints(marker)
        highlight:SetAtlas("Pencil-Icon", false)
        highlight:SetDesaturated(true)
        highlight:SetBlendMode("ADD")
        highlight:SetVertexColor(1, 0.78, 0.34, 0.36)
    else
        marker = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        marker:SetText("✎")
        marker:SetTextColor(red, green, blue, 1)
    end
    marker:SetSize(14, 14)
    marker:SetPoint("LEFT", label, "RIGHT", 6, 0)
    marker:Hide()
    return marker
end

local function AddLabeledRow(parent, name, index, count)
    local row = CreateFrame("Frame", nil, parent)
    LayoutRow(row, index, count)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", 5, 0)
    label:SetTextColor(0.25, 0.13, 0.055)
    label:SetText(name)
    return row, label, AddCustomizationMarker(row, label)
end

local function AddNumberInput(parent, name, width, rightOffset, maxLetters)
    local input = CreateFrame("EditBox", name, parent, "InputBoxTemplate")
    input:SetPoint("RIGHT", rightOffset, 0)
    input:SetSize(width, 24)
    for _, texture in ipairs({ input.Left, input.Middle, input.Right }) do
        texture:SetHeight(24)
        texture:SetAlpha(0.28)
    end
    input:SetFontObject(GameFontNormalLarge)
    input:SetTextColor(0.20, 0.095, 0.035)
    input:SetTextInsets(2, 4, 0, 0)
    input:SetAutoFocus(false)
    input:SetJustifyH("RIGHT")
    input:SetMaxLetters(maxLetters)
    return input
end

local function AddEndpointInputs(row, name, maxLetters)
    local low = AddNumberInput(row, name .. "Min", 86, -187, maxLetters)
    local high = AddNumberInput(row, name .. "Max", 86, -81, maxLetters)
    local dash = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    dash:SetPoint("LEFT", low, "RIGHT", 0, 0)
    dash:SetPoint("RIGHT", high, "LEFT", 0, 0)
    dash:SetJustifyH("CENTER")
    dash:SetJustifyV("MIDDLE")
    dash:SetTextColor(0.25, 0.13, 0.055)
    dash:SetText("–")
    return low, high, dash
end

local function CreateNameEditor(heading)
    local click = CreateFrame("Button", "WoWEditorCreatureNameHeading", heading.parent)
    click:SetPoint("TOPLEFT", heading.label, "TOPLEFT", 0, 3)
    click:SetPoint("BOTTOMRIGHT", heading.label, "BOTTOMRIGHT", 0, -3)
    local input = CreateFrame("EditBox", "WoWEditorCreatureNameEdit", heading.parent, "InputBoxTemplate")
    input:SetPoint("TOPLEFT", heading.label, "TOPLEFT", 0, 3)
    input:SetSize(heading.width, 24)
    for _, texture in ipairs({ input.Left, input.Middle, input.Right }) do
        texture:SetHeight(24)
        texture:SetAlpha(0.28)
    end
    input:SetFontObject(GameFontNormalLarge)
    input:SetTextColor(0.18, 0.09, 0.04)
    input:SetTextInsets(4, 4, 0, 0)
    input:SetAutoFocus(false)
    input:SetJustifyH("LEFT")
    if input.SetMaxBytes then input:SetMaxBytes(maxNameBytes) end
    if input.SetMultiLine then input:SetMultiLine(false) end
    input:Hide()
    click:Hide()
    return click, input, AddCustomizationMarker(heading.parent, heading.label)
end

local function ValidSpawnName(text)
    return #text <= maxNameBytes and text:find("[A-Za-z]") and not text:find("[^A-Za-z '%-]")
        and text:sub(1, 1) ~= " " and text:sub(-1) ~= " "
end

local function AddDivider(row)
    local rule = row:CreateTexture(nil, "BORDER")
    rule:SetPoint("BOTTOMLEFT")
    rule:SetPoint("BOTTOMRIGHT")
    rule:SetHeight(1)
    rule:SetColorTexture(0.42, 0.26, 0.12, 0.23)
    return rule
end

local function AddCombatRow(parent, title, name, index)
    local row, _, marker = AddLabeledRow(parent, title, index, #stats + 4)
    local reset = AddButton(row, name .. "Reset", "Reset", 61)
    reset:SetPoint("RIGHT", -5, 0)
    row:Hide()
    return { row = row, marker = marker, reset = reset, rule = AddDivider(row) }
end

local function AddDurationRow(parent, title, name, index)
    local row, label, marker = AddLabeledRow(parent, title, index, #stats + 1)
    row:EnableMouse(true)
    local status = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    status:SetPoint("BOTTOMLEFT", 5, 1)
    status:SetTextColor(0.37, 0.22, 0.10)
    local input = AddNumberInput(row, name .. "Amount", 82, -192, 12)
    local unit = CreateFrame("DropdownButton", name .. "Unit", row, "WowStyle1DropdownTemplate")
    unit:SetPoint("RIGHT", -81, 0)
    unit:SetSize(96, 24)
    if unit.Arrow and unit.Text then
        -- The native button swaps atlas sizes on hover and press, so anchor both arrow corners.
        unit.Arrow:ClearAllPoints()
        unit.Arrow:SetPoint("TOPLEFT", unit, "TOPRIGHT", -25, -1)
        unit.Arrow:SetPoint("BOTTOMRIGHT", unit, "BOTTOMRIGHT", -3, 1)
        unit.Text:ClearAllPoints()
        unit.Text:SetPoint("LEFT", unit, "LEFT", 9, 0)
        unit.Text:SetPoint("RIGHT", unit.Arrow, "LEFT", -5, 0)
    end
    local reset = AddButton(row, name .. "Reset", "Reset", 61)
    reset:SetPoint("RIGHT", -5, 0)
    row:Hide()
    return { row = row, label = label, marker = marker, status = status, input = input, unit = unit, reset = reset }
end

local function LayoutDurationRow(field, index, count)
    LayoutRow(field.row, index, count)
    local background = field.unit.Background
    if background then
        -- Keep the native holder centered with room for its decorative edge on compact rows.
        background:ClearAllPoints()
        background:SetPoint("TOPLEFT", -9, count >= 6 and 3 or 8)
        background:SetPoint("BOTTOMRIGHT", 8, count >= 6 and -3 or -9)
    end
end

local function DrawDurationRow(field, visible, editable, draft, dirty, changed, status)
    field.row:SetShown(visible)
    field.input:SetEnabled(editable)
    field.unit:SetEnabled(editable)
    field.reset:SetEnabled(editable and not not changed)
    field.label:SetPoint("LEFT", 5, status and 5 or 0)
    field.status:SetText(status or "")
    local text = draft.amount and tostring(draft.amount) or "—"
    if not dirty and field.input:GetText() ~= text then field.input:SetText(text) end
end

local function AddDurationTooltip(control, text)
    local function HideTooltip(owner)
        if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
    end
    control:HookScript("OnEnter", function(owner)
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
        GameTooltip:SetText(text(), 1, 0.82, 0, 1, true)
        GameTooltip:Show()
    end)
    control:HookScript("OnLeave", HideTooltip)
    control:HookScript("OnHide", HideTooltip)
end

function editor.CreateCreatureInspector(parent, request, onInteraction, notice, heading)
    local rows = {}
    for index, stat in ipairs(stats) do
        local row, _, marker = AddLabeledRow(parent, stat, index, #stats)

        local value = row:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        value:SetPoint("RIGHT", -5, 0)
        value:SetTextColor(0.20, 0.095, 0.035)

        local reset = AddButton(row, "WoWEditorStatReset" .. stat, "Reset", 61)
        reset:SetPoint("RIGHT", -5, 0)
        local name = "WoWEditorStat" .. stat
        local input = AddNumberInput(row, name, 192, -81, 24)
        local low, high, dash = AddEndpointInputs(row, name, 10)

        local rule = AddDivider(row)
        rule:SetShown(index < #stats)
        rows[stat] = { frame = row, value = value, input = input, reset = reset, marker = marker, rule = rule,
            endpoints = { low, high }, dash = dash, endpointDirty = {}, endpointInvalid = {} }
    end

    local meleeField = AddCombatRow(parent, "Melee Damage", "WoWEditorMeleeDamage", #stats + 1)
    meleeField.min, meleeField.max = AddEndpointInputs(meleeField.row, "WoWEditorMeleeDamage", 14)
    local meleeSample = CreateFrame("DropdownButton", "WoWEditorMeleeSampleLevel", meleeField.row, "WowStyle1DropdownTemplate")
    meleeSample:SetPoint("RIGHT", -5, 0)
    meleeSample:SetSize(66, 24)
    if meleeSample.Arrow and meleeSample.Text then
        meleeSample.Arrow:ClearAllPoints()
        meleeSample.Arrow:SetPoint("TOPLEFT", meleeSample, "TOPRIGHT", -23, -1)
        meleeSample.Arrow:SetPoint("BOTTOMRIGHT", meleeSample, "BOTTOMRIGHT", -3, 1)
        meleeSample.Text:ClearAllPoints()
        meleeSample.Text:SetPoint("LEFT", meleeSample, "LEFT", 5, 0)
        meleeSample.Text:SetPoint("RIGHT", meleeSample.Arrow, "LEFT", -3, 0)
    end

    local attackField = AddCombatRow(parent, "Attack Speed", "WoWEditorAttackSpeed", #stats + 2)
    attackField.input = AddNumberInput(attackField.row, "WoWEditorAttackSpeed", 192, -81, 12)

    local respawnField = AddDurationRow(parent, "Respawn Time", "WoWEditorRespawn", #stats + 1)
    local respawnDivider = AddDivider(respawnField.row)
    local corpseField = AddDurationRow(parent, "Corpse Decay Time", "WoWEditorCorpseDecay", #stats + 2)
    local respawnInput, respawnUnitButton = respawnField.input, respawnField.unit

    local resetAll = AddButton(parent, "WoWEditorStatsReset", "Reset to Default", 130)
    resetAll:SetPoint("TOPRIGHT", -12, 27)
    local nameClick, nameInput, nameMarker = CreateNameEditor(heading)
    local entry, state
    local savedDraft = {}
    local statMode, canEdit, unavailable = false, false, false
    local rangeMode, previewContext, previewKey = false, nil, nil
    local showRespawn, canEditRespawn, canReadRespawn = false, false, false
    local showCorpse, canEditCorpse = false, false
    local showCombat, canEditCombat = false, false
    local showName, canEditName = false, false
    local respawn, corpse, combat, name
    local inspector = {}

    local function TraceStatRow(event, stat, row, fromUser, endpoint)
        if editor.TraceStats then
            local input = endpoint and row.endpoints[endpoint] or row.input
            local dirty = endpoint and row.endpointDirty[endpoint] or row.dirty
            local field = endpoint and (stat .. (endpoint == 1 and "Min" or "Max")) or stat
            editor.TraceStats("inspector %s entry=%s field=%s text=%q focus=%s dirty=%s editable=%s fromUser=%s",
                event, tostring(entry), field, input:GetText() or "", tostring(input:HasFocus()),
                tostring(dirty), tostring(canEdit), tostring(fromUser))
        end
    end

    local function DrawName()
        local editing = name and name.editing and canEditName
        local custom = name and showName and name.draft ~= nil
        local title = name and ((custom and name.draft) or name.template)
        local width = heading.width - (custom and 20 or 0)
        heading.label:SetWidth(width)
        heading.render(title, name and name.classification)
        heading.label:SetShown(not editing)
        nameClick:SetShown(not not (showName and name and name.template and not editing))
        nameClick:SetEnabled(canEditName)
        nameInput:SetShown(not not editing)
        nameMarker:SetShown(not not (custom and not editing))
        if custom then
            local textWidth = heading.label.GetUnboundedStringWidth and heading.label:GetUnboundedStringWidth() or width
            nameMarker:ClearAllPoints()
            nameMarker:SetPoint("TOPLEFT", heading.label, "TOPLEFT", math.min(textWidth, width) + 6, -1)
        end
    end

    local function RespawnTooltipText()
        local source = respawn and respawnSourceText[respawn.source]
        local explanation = "Configured delay for a newly placed creature. Realm settings and a remaining corpse can change when it returns."
        local seconds = respawn and DurationSeconds(respawn.draft)
        if seconds and (seconds == 0 or seconds > maxRespawnSeconds) then
            explanation = explanation .. " Enter a supported delay before saving."
        elseif respawn and respawn.saved and not respawn.dirty and seconds == DurationSeconds(respawn.saved) then
            explanation = "The value matches the last saved spawn. " .. explanation
        end
        return source and (source .. "\n\n" .. explanation) or explanation
    end

    local function CorpseTooltipText()
        local text = "Time the corpse can remain after death. A remaining corpse can hold back a respawn that is already due. Looting can shorten this time."
        if corpse and corpse.done and not corpse.editable then
            text = text .. " Custom corpse durations are unavailable here."
        end
        return text
    end

    for _, control in ipairs({ respawnField.row, respawnInput, respawnUnitButton }) do
        AddDurationTooltip(control, RespawnTooltipText)
    end
    for _, control in ipairs({ corpseField.row, corpseField.input, corpseField.unit }) do
        AddDurationTooltip(control, CorpseTooltipText)
    end

    local function CorpseEditable()
        return canEditCorpse and corpse and corpse.editable == true or false
    end

    local function CorpseDraft()
        return corpse and (corpse.override or corpse.baseline) or unknownDuration
    end

    local function CombatEditable()
        return canEditCombat and combat and combat.editable == true or false
    end

    local function CombatReadKey()
        local level = statMode and state and state.confirmed.Level or "-"
        local values = rangeMode and state and state.values.Level
        local sample = values and combat.sampleMin == tonumber(values[1]) and combat.sampleMax == tonumber(values[2])
            and combat.requestedSample or "-"
        return level, combat.speed or "-", sample
    end

    local function MeleeDraft()
        if not combat then return end
        if combat.damage then return combat.damage end
        local level, speed, sample = CombatReadKey()
        if combat.baseline and combat.readLevel == level and combat.readSpeed == speed
            and (not rangeMode or (combat.readSample == sample and combat.readContext == previewKey)) then
            return combat.baseline
        end
    end

    local function DrawCombat()
        meleeField.row:SetShown(showCombat)
        attackField.row:SetShown(showCombat)
        local editable = CombatEditable()
        local damage, speed = MeleeDraft(), combat and (combat.speed or combat.naturalSpeed)
        local dirty = combat and combat.dirty or {}
        meleeField.min:SetEnabled(editable)
        meleeField.max:SetEnabled(editable)
        attackField.input:SetEnabled(editable)

        local minText, maxText = FormatDamage(damage and damage.min), FormatDamage(damage and damage.max)
        if not dirty.min and meleeField.min:GetText() ~= minText then meleeField.min:SetText(minText) end
        if not dirty.max and meleeField.max:GetText() ~= maxText then meleeField.max:SetText(maxText) end
        local speedText = FormatAttackSpeed(speed)
        if not dirty.speed and attackField.input:GetText() ~= speedText then attackField.input:SetText(speedText) end

        local customMelee = combat and combat.damage ~= nil
        local customAttack = combat and combat.speed ~= nil
        local level = combat and CombatReadKey()
        local sampling = showCombat and rangeMode and combat and combat.varies and combat.readLevel == level
            and not (customMelee or dirty.min or dirty.max)
        meleeField.marker:SetShown(showCombat and not not customMelee)
        attackField.marker:SetShown(showCombat and not not customAttack)
        meleeSample:SetShown(not not sampling)
        meleeField.reset:SetShown(not sampling)
        meleeField.reset:SetEnabled(canEditCombat and not not (customMelee or dirty.min or dirty.max))
        attackField.reset:SetEnabled(canEditCombat and not not (customAttack or dirty.speed))
        return canEditCombat and (customMelee or customAttack or next(dirty) ~= nil)
    end

    local function PickMeleeSample(level)
        if not combat or combat.damage then return end
        combat.requestedSample, combat.sampleMin, combat.sampleMax = level, combat.minLevel, combat.maxLevel
        DrawCombat()
        onInteraction()
    end

    local function SelectedMeleeLevel()
        if not combat then return end
        local _, _, requested = CombatReadKey()
        return requested ~= "-" and requested or combat.sampleLevel
    end

    if meleeSample.SetSelectionText then
        meleeSample:SetSelectionText(function()
            local level = SelectedMeleeLevel()
            return level and ("Lv " .. level) or "Level"
        end)
    end
    meleeSample:SetupMenu(function(_, menu)
        if not combat or not combat.minLevel or not combat.maxLevel then return end
        if menu.SetScrollMode then menu:SetScrollMode(180) end
        local function IsSelected(level)
            return SelectedMeleeLevel() == level
        end
        for level = combat.minLevel, combat.maxLevel do
            local label = (meleeSample.SetSelectionText and "Level " or "Lv ") .. level
            menu:CreateRadio(label, IsSelected, PickMeleeSample, level)
        end
    end)

    local function HasUncommittedInput()
        for _, stat in ipairs(stats) do
            local row = rows[stat]
            if row.dirty or next(row.endpointDirty) or next(row.endpointInvalid) then return true end
        end
        return false
    end

    local function EndpointValues(stat)
        local values = state.values[stat]
        local baseline = state.baseline[stat]
        local low, high = SplitEndpoints(state.draft[stat])
        local acceptedLow, acceptedHigh = SplitEndpoints(state.confirmed[stat])
        return low or (acceptedLow and baseline and baseline[1]) or (values and values[1]),
            high or (acceptedHigh and baseline and baseline[2]) or (values and values[2])
    end

    local function DrawEndpointRow(stat, row, visible)
        row.dash:SetShown(visible)
        local values = {}
        if visible then values[1], values[2] = EndpointValues(stat) end
        local editable = visible and canEdit and state.loaded and (values[1] ~= nil or values[2] ~= nil)
        local fallback = stat == "Mana" and state and state.loaded and "None" or "—"
        for index, input in ipairs(row.endpoints) do
            input:SetShown(visible)
            input:SetEnabled(not not editable)
            if visible and not row.endpointDirty[index] and not input:HasFocus() then
                local text = row.endpointInvalid[index] or values[index] or fallback
                if input:GetText() ~= text then input:SetText(text) end
            end
        end
    end

    local function Draw()
        local showEditing = statMode and state ~= nil
        local changed = state and next(state.draft) ~= nil
        for _, stat in ipairs(stats) do
            local row = rows[stat]
            local draft = state and state.draft[stat]
            local value = not rangeMode and state and state.values[stat]
            if not rangeMode and state and state.confirmed[stat] and not draft then
                value = state.baseline[stat]
            end
            row.value:SetText(value or "—")
            row.value:SetShown(not showEditing)
            row.input:SetShown(showEditing and not rangeMode)
            row.input:SetEnabled(not rangeMode and canEdit and (stat ~= "Mana" or value ~= "None"))
            row.reset:SetShown(showEditing)
            local dirty = row.dirty or next(row.endpointDirty) or next(row.endpointInvalid)
            row.reset:SetEnabled(canEdit and not not (draft ~= nil or dirty))
            row.marker:SetShown(showEditing and draft ~= nil)
            if not rangeMode and not row.dirty then
                local text = draft and tostring(draft) or value or "—"
                local previous = row.input:GetText()
                if previous ~= text then
                    if editor.TraceStats then
                        TraceStatRow("redraw", stat, row)
                        editor.TraceStats("inspector redraw next=%q inherited=%q override=%s", text, value or "", tostring(draft))
                    end
                    row.input:SetText(text)
                end
            end
            DrawEndpointRow(stat, row, showEditing and rangeMode)
            changed = changed or dirty
        end
        local draft = respawn and respawn.draft or unknownDuration
        local respawnChanged = respawn and (respawn.dirty or not SameDuration(draft, respawn.baseline or unknownDuration))
        local status = respawn and (respawn.source == nil and "Reading respawn…" or respawnStatusText[respawn.source])
        DrawDurationRow(respawnField, showRespawn, canEditRespawn, draft, respawn and respawn.dirty, respawnChanged, status)
        local seconds = DurationSeconds(draft)
        local inheritedSeconds = respawn and (DurationSeconds(respawn.baseline) or respawn.inheritedSeconds)
        respawnField.marker:SetShown(showRespawn and seconds ~= nil and seconds ~= inheritedSeconds)

        local corpseChanged = corpse and (corpse.dirty or corpse.override ~= nil)
        local corpseStatus
        if corpse then
            if not corpse.done then
                corpseStatus = "Reading corpse delay…"
            elseif not corpse.baseline then
                corpseStatus = "Unavailable"
            end
        end
        DrawDurationRow(corpseField, showCorpse, CorpseEditable(), CorpseDraft(), corpse and corpse.dirty, corpseChanged, corpseStatus)
        corpseField.marker:SetShown(showCorpse and corpse ~= nil and corpse.override ~= nil)

        local combatChanged = DrawCombat()
        DrawName()
        resetAll:SetShown(showEditing or showRespawn or showCorpse or showCombat or showName)
        resetAll:SetEnabled((canEdit and not not changed) or (canEditRespawn and not not respawnChanged)
            or (CorpseEditable() and not not corpseChanged) or not not combatChanged
            or (canEditName and (name.dirty == true or name.draft ~= nil)))
    end

    local function NewState(draft)
        return { offset = 0, values = {}, baseline = {}, draft = draft or {}, confirmed = {} }
    end

    local function DiscardInput()
        for _, stat in ipairs(stats) do
            local row = rows[stat]
            row.dirty = false
            row.input:ClearFocus()
            row.endpointDirty, row.endpointInvalid = {}, {}
            for _, input in ipairs(row.endpoints) do input:ClearFocus() end
        end
    end

    local function ClearNameInput()
        if name then name.editing, name.dirty = false, false end
        nameInput:ClearFocus()
    end

    local function EndNameEditing(commit)
        if not name or not name.editing then return end
        if commit and canEditName and name.dirty then
            local text = nameInput:GetText()
            if text == "" or text == name.template then
                name.draft = nil
            elseif ValidSpawnName(text) then
                name.draft = text
            else
                notice("Enter a name with 1 to 48 letters, spaces, apostrophes or hyphens. Include at least one letter and keep both ends free of spaces.")
            end
        end
        ClearNameInput()
        Draw()
        onInteraction()
    end

    nameClick:SetScript("OnClick", function()
        if not canEditName or not name or not name.template then return end
        name.editing, name.dirty = true, false
        nameInput:SetText(name.draft or name.template)
        DrawName()
        nameInput:SetFocus()
        nameInput:HighlightText()
    end)
    nameInput:HookScript("OnTextChanged", function(_, fromUser)
        if fromUser and canEditName and name and name.editing and not name.dirty then
            name.dirty = true
            Draw()
            onInteraction()
        end
    end)
    nameInput:HookScript("OnEditFocusLost", function() EndNameEditing(true) end)
    nameInput:SetScript("OnEnterPressed", function() EndNameEditing(true) end)
    nameInput:SetScript("OnEscapePressed", function() EndNameEditing(false) end)

    local function ChangeStat(stat, value)
        local draft = {}
        for name, current in pairs(state.draft) do draft[name] = current end
        draft[stat] = value
        state.draft, state.failed, state.retryable = draft, nil, nil
        if editor.TraceStats then
            editor.TraceStats("inspector draft entry=%s field=%s value=%s waiting=%s",
                tostring(entry), stat, tostring(value), tostring(state.waiting))
        end
        Draw()
        onInteraction()
    end

    local function Commit(stat)
        local row = rows[stat]
        TraceStatRow("commit", stat, row)
        if not row.dirty then
            if editor.TraceStats then editor.TraceStats("inspector commit ignored: clean") end
            return
        end
        row.dirty = false
        if not canEdit then
            if editor.TraceStats then editor.TraceStats("inspector commit ignored: disabled") end
            return
        end

        local text = row.input:GetText():match("^%s*(.-)%s*$")
        local number = text:match("^%d+$") and tonumber(text)
        local maximum = stat == "Level" and 255 or 16777216
        local valid = number and number >= statMinimum[stat] and number <= maximum
        if editor.TraceStats then
            editor.TraceStats("inspector validation field=%s trimmed=%q parsed=%s minimum=%d maximum=%d action=%s",
                stat, text, tostring(number), statMinimum[stat], maximum, text == "" and "clear" or (valid and "accept" or "reject"))
        end
        if text == "" then
            ChangeStat(stat, nil)
        elseif valid then
            ChangeStat(stat, number)
        else
            Draw()
            notice(("Enter a whole number from %d to %d for %s."):format(statMinimum[stat], maximum, stat:lower()))
            onInteraction()
        end
    end

    local function ValidLevelRange(spec)
        if spec == nil then return true end
        local low, high = SplitEndpoints(spec)
        return low and high and tonumber(low) <= tonumber(high)
    end

    local function CommitEndpoint(stat, index)
        local row = rows[stat]
        TraceStatRow("commit", stat, row, nil, index)
        if not row.endpointDirty[index] or not rangeMode or not canEdit then return end
        row.endpointDirty[index] = nil
        local text = row.endpoints[index]:GetText():match("^%s*(.-)%s*$")
        local number = text:match("^%d+$") and tonumber(text)
        local maximum = stat == "Level" and 255 or 16777216
        if text ~= "" and (not number or number < statMinimum[stat] or number > maximum) then
            row.endpointInvalid[index] = text
            notice(("Enter a whole number from %d to %d for %s."):format(statMinimum[stat], maximum, stat:lower()))
            Draw()
            onInteraction()
            return
        end
        row.endpointInvalid[index] = nil

        local low, high = SplitEndpoints(state.draft[stat])
        if stat == "Level" then
            if not number then
                ChangeStat(stat, nil)
                return
            end
            low, high = EndpointValues(stat)
        end
        local value = number and tostring(number)
        if index == 1 then low = value else high = value end
        local spec = EndpointSpec(low, high)
        if stat == "Level" and not ValidLevelRange(spec) then
            notice("The minimum level must be no higher than the maximum level.")
        end
        ChangeStat(stat, spec)
    end

    local function SetRespawn(draft)
        local unitChanged = respawn.draft.unit ~= draft.unit
        respawn.draft, respawn.dirty = draft, false
        if unitChanged then respawnUnitButton:GenerateMenu() end
    end

    local function RestoreUntouchedRespawn()
        if not respawn.touched and not respawn.dirty then
            SetRespawn(respawn.baseline or unknownDuration)
        end
    end

    local function CommitRespawn()
        if not respawn or not respawn.dirty then return end
        respawn.dirty = false
        if not canEditRespawn then return end

        local amount = ReadDurationAmount(respawnInput)
        local unit = respawn.draft.unit
        if ValidDuration(amount, unit, maxRespawnSeconds) then
            respawn.draft, respawn.touched = { amount = amount, unit = unit }, true
        else
            notice(DurationError("respawn", unit, maxRespawnSeconds))
            RestoreUntouchedRespawn()
        end
        Draw()
        onInteraction()
    end

    local function PickRespawnUnit(unit)
        if not canEditRespawn then return end
        CommitRespawn()
        local amount = respawn.draft.amount
        if amount == nil or ValidDuration(amount, unit, maxRespawnSeconds) then
            respawn.draft, respawn.touched = { amount = amount, unit = unit }, true
            respawnInput:ClearFocus()
        else
            notice(DurationError("respawn", unit, maxRespawnSeconds))
        end
        Draw()
        onInteraction()
    end

    local function IsRespawnUnitSelected(unit)
        return (respawn and respawn.draft or unknownDuration).unit == unit
    end

    respawnUnitButton:SetupMenu(function(_, description)
        for index, unit in ipairs(durationUnits) do
            description:CreateRadio(unit[1], IsRespawnUnitSelected, PickRespawnUnit, index)
        end
    end)
    respawnInput:HookScript("OnTextChanged", function(_, fromUser)
        if canEditRespawn and fromUser and not respawn.dirty then
            respawn.dirty = true
            Draw()
            onInteraction()
        end
    end)
    respawnInput:HookScript("OnEditFocusGained", function(input) input:HighlightText() end)
    respawnInput:HookScript("OnEditFocusLost", CommitRespawn)
    respawnInput:SetScript("OnEnterPressed", function(input)
        CommitRespawn()
        input:ClearFocus()
    end)
    respawnInput:SetScript("OnEscapePressed", function(input)
        if respawn then
            respawn.dirty = false
            RestoreUntouchedRespawn()
        end
        Draw()
        input:ClearFocus()
        onInteraction()
    end)
    respawnField.reset:SetScript("OnClick", function()
        if not canEditRespawn then return end
        respawn.touched = false
        SetRespawn(respawn.baseline or unknownDuration)
        respawnInput:ClearFocus()
        Draw()
        onInteraction()
    end)

    local function SetCorpseOverride(override)
        local previousUnit = CorpseDraft().unit
        corpse.override, corpse.dirty = override, false
        if previousUnit ~= CorpseDraft().unit then corpseField.unit:GenerateMenu() end
    end

    local function CommitCorpse()
        if not corpse or not corpse.dirty then return end
        corpse.dirty = false
        if not CorpseEditable() then return end

        local amount, unit = ReadDurationAmount(corpseField.input), CorpseDraft().unit
        if ValidDuration(amount, unit, maxCorpseSeconds) then
            corpse.override = { amount = amount, unit = unit }
        else
            notice(DurationError("corpse decay", unit, maxCorpseSeconds))
        end
        Draw()
        onInteraction()
    end

    local function PickCorpseUnit(unit)
        if not CorpseEditable() then return end
        CommitCorpse()
        local current = CorpseDraft()
        if current.unit == unit then return end
        if ValidDuration(current.amount, unit, maxCorpseSeconds) then
            corpse.override = { amount = current.amount, unit = unit }
            corpseField.input:ClearFocus()
        else
            notice(DurationError("corpse decay", unit, maxCorpseSeconds))
        end
        Draw()
        onInteraction()
    end

    corpseField.unit:SetupMenu(function(_, description)
        local function IsSelected(unit) return CorpseDraft().unit == unit end
        for index, unit in ipairs(durationUnits) do
            description:CreateRadio(unit[1], IsSelected, PickCorpseUnit, index)
        end
    end)
    corpseField.input:HookScript("OnTextChanged", function(_, fromUser)
        if CorpseEditable() and fromUser and not corpse.dirty then
            corpse.dirty = true
            Draw()
            onInteraction()
        end
    end)
    corpseField.input:HookScript("OnEditFocusGained", function(input) input:HighlightText() end)
    corpseField.input:HookScript("OnEditFocusLost", CommitCorpse)
    corpseField.input:SetScript("OnEnterPressed", function(input)
        CommitCorpse()
        input:ClearFocus()
    end)
    corpseField.input:SetScript("OnEscapePressed", function(input)
        if corpse then corpse.dirty = false end
        Draw()
        input:ClearFocus()
        onInteraction()
    end)
    corpseField.reset:SetScript("OnClick", function()
        if not CorpseEditable() then return end
        SetCorpseOverride(nil)
        corpseField.input:ClearFocus()
        Draw()
        onInteraction()
    end)

    local combatInputs = { min = meleeField.min, max = meleeField.max, speed = attackField.input }

    local function ValidMeleePair(damage)
        return damage.min and damage.max and damage.min <= damage.max and damage.max <= maxMeleeHundredths
    end

    local function CommitCombat(field)
        if not combat or not combat.dirty[field] or not CombatEditable() then return end
        combat.dirty[field] = nil
        local isSpeed = field == "speed"
        local value = ReadFixedPoint(combatInputs[field], isSpeed and 3 or 2)
        local minimum, maximum = isSpeed and minAttackMs or 0, isSpeed and maxAttackMs or maxMeleeHundredths
        if not value or value < minimum or value > maximum then
            notice(isSpeed and "Enter an attack speed from 0.10 to 60.00 seconds, with up to three decimal places."
                or "Enter melee damage from 0 to 100,000, with up to two decimal places.")
        elseif isSpeed then
            combat.speed = value
        else
            local current = MeleeDraft() or {}
            local damage = { min = current.min, max = current.max }
            damage[field] = value
            combat.damage = damage
            if not damage.min or not damage.max then
                notice("Enter both melee damage values before saving.")
            elseif damage.min > damage.max then
                notice("Minimum melee damage must be no higher than maximum melee damage.")
            elseif not ValidMeleePair(damage) then
                notice("Enter both melee damage values within the supported range before saving.")
            end
        end
        Draw()
        onInteraction()
    end

    local function ResetMelee()
        combat.damage, combat.dirty.min, combat.dirty.max = nil, nil, nil
        meleeField.min:ClearFocus()
        meleeField.max:ClearFocus()
    end

    local function ResetAttack()
        combat.speed, combat.dirty.speed = nil, nil
        attackField.input:ClearFocus()
    end

    for field, input in pairs(combatInputs) do
        input:HookScript("OnTextChanged", function(_, fromUser)
            if fromUser and CombatEditable() and not combat.dirty[field] then
                combat.dirty[field] = true
                Draw()
                onInteraction()
            end
        end)
        input:HookScript("OnEditFocusGained", function(box) box:HighlightText() end)
        input:HookScript("OnEditFocusLost", function() CommitCombat(field) end)
        input:SetScript("OnEnterPressed", function(box)
            CommitCombat(field)
            box:ClearFocus()
        end)
        input:SetScript("OnEscapePressed", function(box)
            if combat then combat.dirty[field] = nil end
            Draw()
            box:ClearFocus()
            onInteraction()
        end)
    end
    meleeField.reset:SetScript("OnClick", function()
        if not canEditCombat or not combat then return end
        ResetMelee()
        Draw()
        onInteraction()
    end)
    attackField.reset:SetScript("OnClick", function()
        if not canEditCombat or not combat then return end
        ResetAttack()
        Draw()
        onInteraction()
    end)

    for _, stat in ipairs(stats) do
        local row = rows[stat]
        for index, input in ipairs(row.endpoints) do
            input:HookScript("OnTextChanged", function(_, fromUser)
                TraceStatRow("text changed", stat, row, fromUser, index)
                if rangeMode and canEdit and fromUser and not row.endpointDirty[index] then
                    row.endpointDirty[index] = true
                    Draw()
                    onInteraction()
                end
            end)
            input:HookScript("OnEditFocusGained", function(box)
                TraceStatRow("focus gained", stat, row, nil, index)
                box:HighlightText()
            end)
            input:HookScript("OnEditFocusLost", function()
                CommitEndpoint(stat, index)
                DrawEndpointRow(stat, row, rangeMode and state ~= nil)
            end)
            input:SetScript("OnEnterPressed", function(box)
                if rangeMode and canEdit and state.retryable then
                    state.failed, state.retryable = nil, nil
                    onInteraction()
                end
                CommitEndpoint(stat, index)
                box:ClearFocus()
            end)
            input:SetScript("OnEscapePressed", function(box)
                row.endpointDirty[index] = nil
                row.endpointInvalid[index] = nil
                box:ClearFocus()
                Draw()
                onInteraction()
            end)
        end
        row.input:HookScript("OnTextChanged", function(_, fromUser)
            TraceStatRow("text changed", stat, row, fromUser)
            if canEdit and fromUser and not row.dirty then
                row.dirty = true
                TraceStatRow("marked dirty", stat, row, fromUser)
                Draw()
                onInteraction()
            end
        end)
        row.input:HookScript("OnEditFocusGained", function(input)
            TraceStatRow("focus gained before", stat, row)
            input:HighlightText()
            TraceStatRow("focus gained after", stat, row)
        end)
        row.input:HookScript("OnEditFocusLost", function()
            TraceStatRow("focus lost", stat, row)
            Commit(stat)
        end)
        row.input:SetScript("OnEnterPressed", function(input)
            TraceStatRow("enter", stat, row)
            Commit(stat)
            input:ClearFocus()
        end)
        row.input:SetScript("OnEscapePressed", function(input)
            TraceStatRow("escape", stat, row)
            row.dirty = false
            Draw()
            input:ClearFocus()
            onInteraction()
        end)
        row.reset:SetScript("OnClick", function()
            if not canEdit then return end
            if rangeMode then
                row.endpointDirty, row.endpointInvalid = {}, {}
                for _, input in ipairs(row.endpoints) do input:ClearFocus() end
            else
                TraceStatRow("reset", stat, row)
                row.dirty = false
                row.input:ClearFocus()
            end
            ChangeStat(stat, nil)
        end)
    end

    resetAll:SetScript("OnClick", function()
        if not canEdit and not canEditRespawn and not CorpseEditable() and not canEditCombat and not canEditName then return end
        if canEdit and (next(state.draft) or HasUncommittedInput()) then
            DiscardInput()
            state.draft, state.failed, state.retryable = {}, nil, nil
        end
        if canEditRespawn then
            respawn.touched = false
            SetRespawn(respawn.baseline or unknownDuration)
            respawnInput:ClearFocus()
        end
        if CorpseEditable() then
            SetCorpseOverride(nil)
            corpseField.input:ClearFocus()
        end
        if canEditCombat and combat then
            ResetMelee()
            ResetAttack()
        end
        if canEditName then
            name.draft = nil
            ClearNameInput()
        end
        Draw()
        onInteraction()
    end)

    function inspector:FinishEditing()
        for _, stat in ipairs(stats) do
            local row = rows[stat]
            if rangeMode then
                for index, input in ipairs(row.endpoints) do
                    CommitEndpoint(stat, index)
                    input:ClearFocus()
                end
            else
                Commit(stat)
                row.input:ClearFocus()
            end
        end
        CommitRespawn()
        respawnInput:ClearFocus()
        CommitCorpse()
        corpseField.input:ClearFocus()
        for field, input in pairs(combatInputs) do
            CommitCombat(field)
            input:ClearFocus()
        end
        EndNameEditing(true)
    end

    function inspector:FinishNameEditing()
        EndNameEditing(true)
    end

    function inspector:SetTemplateName(template, classification)
        if not name then return end
        name.template, name.classification = template, classification
        DrawName()
    end

    function inspector:RememberSavedStats()
        savedDraft = statMode and state and (rangeMode and state.draft or state.confirmed) or {}
        if corpse and showCorpse then corpse.saved = corpse.override end
        if combat and showCombat then
            combat.savedDamage, combat.savedSpeed = combat.damage, combat.speed
        end
        if name and showName then name.saved = name.draft end
    end

    function inspector:RespawnDraftRevision()
        return showRespawn and respawn and { selection = respawn, draft = respawn.draft } or nil
    end

    function inspector:ConfirmSavedRespawn(savedEntry, seconds, revision)
        if entry ~= savedEntry or not respawn or type(seconds) ~= "number" or seconds < 0
            or seconds > 4294967295 or seconds % 1 ~= 0 or (revision and revision.selection ~= respawn) then return end
        local submitted = revision and revision.draft or respawn.draft
        local submittedSeconds = DurationSeconds(submitted)
        -- A save without a duration confirms the native default even when the catalog lookup failed.
        if submittedSeconds == nil then respawn.inheritedSeconds = seconds end
        respawn.saved = submittedSeconds == seconds and submitted or ExactDuration(seconds)
        respawn.touched = true
        if submitted == respawn.draft and not respawn.dirty then SetRespawn(respawn.saved) end
        Draw()
    end

    function inspector:DiscardDraft()
        if not state then return end
        local hadChanges = statMode and (not SameDraft(state.draft, savedDraft) or HasUncommittedInput())
        DiscardInput()
        if hadChanges or state.failed then
            state = NewState(statMode and savedDraft or nil)
        end
        if respawn then
            respawn.touched = respawn.saved ~= nil
            SetRespawn(respawn.saved or respawn.baseline or unknownDuration)
            respawnInput:ClearFocus()
        end
        if corpse then
            SetCorpseOverride(corpse.saved)
            corpseField.input:ClearFocus()
        end
        if combat then
            ResetMelee()
            ResetAttack()
            combat.damage, combat.speed = combat.savedDamage, combat.savedSpeed
        end
        if name then
            name.draft = name.saved
            ClearNameInput()
        end
        Draw()
    end

    function inspector:HasUnsavedChanges()
        local changeCombat = combat and (next(combat.dirty) ~= nil or combat.speed ~= combat.savedSpeed
            or (combat.damage ~= combat.savedDamage and (not combat.damage or not combat.savedDamage
                or combat.damage.min ~= combat.savedDamage.min or combat.damage.max ~= combat.savedDamage.max)))
        return state and ((statMode and (not SameDraft(state.draft, savedDraft) or HasUncommittedInput()))
            or (showRespawn and respawn and (respawn.dirty
                or not SameDuration(respawn.draft, respawn.saved or respawn.baseline or unknownDuration)))
            or (showCorpse and corpse and (corpse.dirty or not SameDuration(corpse.override, corpse.saved)))
            or (showCombat and changeCombat)
            or (showName and name and (name.dirty or name.draft ~= name.saved)))
    end

    function inspector:CanSave()
        if showName and name and name.dirty then return false end
        if showRespawn and respawn then
            local seconds = DurationSeconds(respawn.draft)
            if respawn.dirty or (seconds == nil and canReadRespawn and not respawn.source)
                or (seconds and (seconds == 0 or seconds > maxRespawnSeconds)) then
                return false
            end
        end
        if showCorpse and corpse and corpse.dirty then return false end
        if showCombat and combat and (next(combat.dirty) or (combat.damage and not ValidMeleePair(combat.damage))
            or ((combat.damage or combat.speed) and not combat.editable)) then return false end
        if not statMode or not state then return true end
        if rangeMode then
            if HasUncommittedInput() then return false end
            if not next(state.draft) then return true end
            if not state.loaded or state.failed or state.rangeStale or state.rangeContext ~= previewKey then return false end
        end
        return not state.waiting and not state.blocked and not HasUncommittedInput() and SameDraft(state.draft, state.confirmed)
    end

    function inspector:SaveArguments()
        if rangeMode and state and not next(state.draft) then return end
        if statMode and state and next(state.confirmed) then
            return StatArguments(state.confirmed)
        end
    end

    function inspector:SaveRespawnSeconds()
        if showRespawn and respawn then return DurationSeconds(respawn.draft) end
    end

    function inspector:SaveCorpseDecaySeconds()
        if showCorpse and corpse then return DurationSeconds(corpse.override) end
    end

    function inspector:SaveCombatArguments()
        if not showCombat or not combat or not (combat.damage or combat.speed) then return end
        return { combat.damage and combat.damage.min and tostring(combat.damage.min) or "-",
            combat.damage and combat.damage.max and tostring(combat.damage.max) or "-",
            combat.speed and tostring(combat.speed) or "-" }
    end

    function inspector:SaveName()
        if showName and name then return name.draft end
    end

    function inspector:ContextChanged()
        if not entry then return end
        local previous = state
        state = NewState(state.draft)
        if rangeMode then
            state.values, state.baseline, state.confirmed, state.loaded = previous.values, previous.baseline, previous.confirmed, previous.loaded
            state.rangeStale = true
        end
        if combat then
            combat.baseline, combat.readLevel, combat.readSpeed, combat.waiting, combat.readContext = nil, nil, nil, nil, nil
        end
        Draw()
    end

    function inspector:ShowTemplate(newEntry)
        if entry ~= newEntry then
            DiscardInput()
            ClearNameInput()
            entry = newEntry
            savedDraft = {}
            if respawn then respawn.dirty = false end
            if corpse then corpse.dirty = false end
            if combat then combat.dirty = {} end
            respawnInput:ClearFocus()
            corpseField.input:ClearFocus()
            for _, input in pairs(combatInputs) do input:ClearFocus() end
            respawn = entry and { draft = unknownDuration, source = not canReadRespawn and "UNAVAILABLE" or nil }
            corpse = entry and {}
            combat = entry and { dirty = {} }
            name = entry and {}
            respawnUnitButton:GenerateMenu()
            corpseField.unit:GenerateMenu()
            meleeSample:GenerateMenu()
            state = entry and NewState()
            canEdit, canEditRespawn, canEditCorpse, canEditCombat, canEditName = false, false, false, false, false
            Draw()
        end
    end

    local function UpdateRespawn(ready)
        if not ready or not canReadRespawn or not respawn or respawn.waiting or respawn.source then return false end
        local current, template = respawn, entry
        current.waiting = true
        if request("NPC_RESPAWN", { template }, function(result, payload)
            if current ~= respawn then return end
            current.waiting = false
            if result == "LOCAL" and payload == "CANCELED" then return end

            local subject, source, seconds
            if result == "OK" and type(payload) == "string" and #payload <= 200 then
                subject, source, seconds = payload:match("^(%d+)|([A-Z]+)|(%d+)$")
                seconds = tonumber(seconds)
            end
            if subject == tostring(template) and (source == "UNIFORM" or source == "VARIES" or source == "DEFAULT")
                and seconds and seconds <= 4294967295 then
                current.source, current.baseline = source, ExactDuration(seconds)
                RestoreUntouchedRespawn()
            else
                current.source = "UNAVAILABLE"
            end
            Draw()
        end) then
            return true
        end
        current.waiting = false
        return false
    end

    local function UpdateCorpse(ready)
        if not ready or not showCorpse or not corpse or corpse.waiting or corpse.done then return false end
        local current, template = corpse, entry
        current.waiting = true
        if request("NPC_CORPSE", { template }, function(result, payload)
            if current ~= corpse then return end
            current.waiting = false
            if result == "LOCAL" and payload == "CANCELED" then return end

            current.done = true
            if result == "OK" and type(payload) == "string" and #payload <= 200 then
                local subject, seconds, editable = payload:match("^(%d+)|(%d+)|([01])$")
                seconds = tonumber(seconds)
                if subject == tostring(template) and seconds and seconds <= 4294967295 then
                    current.baseline, current.editable = ExactDuration(seconds), editable == "1"
                    corpseField.unit:GenerateMenu()
                end
            end
            Draw()
        end) then
            return true
        end
        current.waiting = false
        return false
    end

    local function AddPreviewContext(args)
        if previewContext then
            args[#args + 1] = previewContext.token
            args[#args + 1] = previewContext.revision
        end
    end

    local function UpdateCombat(ready)
        if not ready or not showCombat or not combat or combat.waiting then return false end
        if statMode and state.draft.Level ~= state.confirmed.Level then return false end
        if rangeMode and (not state.loaded or state.rangeStale or state.rangeContext ~= previewKey) then return false end
        local level, speed, sample = CombatReadKey()
        local ranges, context = rangeMode, previewKey
        if combat.readLevel == level and combat.readSpeed == speed
            and (not ranges or (combat.readSample == sample and combat.readContext == context)) then return false end

        local current, template, ticket = combat, entry, {}
        local args = { template, level, speed }
        if ranges then
            args[#args + 1] = sample
            AddPreviewContext(args)
        end
        current.waiting = ticket
        if request(ranges and "NPC_COMBAT_RANGE" or "NPC_COMBAT_DEFAULTS", args, function(result, payload)
            if current ~= combat or current.waiting ~= ticket then return end
            current.waiting = nil
            if result == "LOCAL" and payload == "CANCELED" then return end
            local currentLevel, currentSpeed, currentSample = CombatReadKey()
            if currentLevel ~= level or currentSpeed ~= speed or ranges ~= rangeMode
                or (ranges and (currentSample ~= sample or context ~= previewKey)) then return end

            current.readLevel, current.readSpeed = level, speed
            current.readSample, current.readContext = sample, context
            current.baseline, current.naturalSpeed, current.varies = nil, nil, nil
            local defaults = result == "OK" and ReadMeleeDefaults(payload, template, ranges)
            if defaults then
                current.editable, current.naturalSpeed, current.baseline = defaults.editable, defaults.speed, defaults.damage
                if ranges then
                    current.minLevel, current.maxLevel, current.sampleLevel = defaults.minLevel, defaults.maxLevel, defaults.sampleLevel
                    current.varies = defaults.varies
                    if current.sampleMin ~= current.minLevel or current.sampleMax ~= current.maxLevel then
                        current.requestedSample, current.sampleMin, current.sampleMax = nil, nil, nil
                    end
                    meleeSample:GenerateMenu()
                end
            elseif payload == "COMBAT_UNAVAILABLE" then
                current.editable = false
            end
            Draw()
        end) then
            return true
        end
        current.waiting = nil
        return false
    end

    local function UpdateStatRanges(ready)
        if not ready or not state or state.waiting or state.failed or HasUncommittedInput()
            or not ValidLevelRange(state.draft.Level) then return false end
        if state.loaded and not state.rangeStale and state.rangeContext == previewKey
            and SameDraft(state.draft, state.confirmed) then return false end

        local current, template, draft, context = state, entry, state.draft, previewKey
        local args = { entry, unpack(StatArguments(draft)) }
        AddPreviewContext(args)
        current.waiting = true
        if request("NPC_STATS_RANGE", args, function(result, payload)
            if current ~= state then return end
            current.waiting = false
            if (result == "LOCAL" and payload == "CANCELED") or context ~= previewKey then return end

            local values = result == "OK" and ReadStats(payload, template, true)
            if values then
                current.values, current.confirmed, current.loaded, current.rangeContext = values, draft, true, context
                current.rangeStale = nil
                if not next(draft) then current.baseline = values end
            elseif SameDraft(draft, current.draft) then
                current.failed = true
                current.retryable = (result == "LOCAL" and payload == "TIMEOUT") or payload == "RATE_LIMITED" or payload == "PENDING"
                if current.retryable and current.loaded then
                    notice("Could not confirm stat ranges. Press Enter in a stat field to retry.")
                else
                    notice(statErrors[payload] or "Could not read creature stat ranges.")
                end
            end
            Draw()
        end) then
            return true
        end
        current.waiting = false
        return false
    end

    local function UpdateStats(active, ready)
        if not ready or not state or state.waiting then return end
        if state.failed and (not state.blocked or next(state.draft) or HasUncommittedInput()) then return end
        local changed = state.blocked or not SameDraft(state.draft, state.confirmed)
        if not changed and (state.loaded or not active) then return end

        local current, template, draft = state, entry, state.draft
        local args = { entry, unpack(StatArguments(draft)) }
        current.waiting = true
        if not request("NPC_STATS", args, function(result, payload)
            if editor.TraceStats then
                editor.TraceStats("inspector reply entry=%s current=%s result=%s",
                    tostring(template), tostring(current == state), tostring(result))
            end
            if current ~= state then return end
            current.waiting = false
            if result == "LOCAL" and payload == "CANCELED" then return end

            local values = result == "OK" and ReadStats(payload, template)
            if values then
                if editor.TraceStats then editor.TraceStats("inspector reply parsed: confirmed") end
                current.values, current.confirmed, current.loaded = values, draft, true
                current.blocked = nil
                if not next(draft) then current.baseline = values end
            elseif payload == "STATS_UNAVAILABLE" then
                if editor.TraceStats then editor.TraceStats("inspector reply: stats unavailable") end
                if next(current.draft) or HasUncommittedInput() then
                    current.failed, current.blocked = true, true
                    notice("Creature stat editing is unavailable. Your edits are still here. Reset or cancel to discard them.")
                else
                    unavailable = true
                    state = NewState()
                    notice(statErrors.STATS_UNAVAILABLE)
                end
            elseif SameDraft(draft, current.draft) then
                if editor.TraceStats then editor.TraceStats("inspector reply: restoring confirmed draft parsed=%s", tostring(values)) end
                -- Preserve a later edit if it was made while the rejected draft was in flight.
                current.draft = current.confirmed
                current.failed = current.loaded or SameDraft(draft, current.draft)
                notice(statErrors[payload] or "Could not confirm creature stats. Try editing the value again.")
            elseif editor.TraceStats then
                editor.TraceStats("inspector reply: keeping newer draft")
            end
            Draw()
        end) then
            current.waiting = false
            if editor.TraceStats then editor.TraceStats("inspector request not started entry=%s", tostring(template)) end
        end
    end

    function inspector:Update(supported, statsSupported, active, ready, editable, respawnSupported, respawnReadsSupported,
        corpseSupported, combatSupported, nameSupported, rangeSupported, newContext)
        if not statsSupported then unavailable = false end
        local newRangeMode = not not rangeSupported
        local newMode = newRangeMode or not not (statsSupported and not unavailable)
        local modeChanged = statMode ~= newMode or rangeMode ~= newRangeMode
        if modeChanged and state then
            DiscardInput()
            savedDraft = {}
            state = NewState()
            if combat then combat.readLevel, combat.waiting = nil, nil end
        end
        local newKey = newRangeMode and newContext and (tostring(newContext.token) .. "|" .. tostring(newContext.revision)) or nil
        local contextChanged = previewKey ~= newKey
        if contextChanged and state then
            state.failed, state.retryable = nil, nil
        end
        rangeMode, previewContext, previewKey = newRangeMode, newRangeMode and newContext or nil, newKey
        local newEditable = not not (newMode and state and editable)
        local newShowRespawn = not not respawnSupported
        local newEditRespawn = not not (newShowRespawn and state and editable)
        local newReadRespawn = not not (newShowRespawn and respawnReadsSupported)
        local newShowCorpse = not not corpseSupported
        local newEditCorpse = not not (newShowCorpse and state and editable)
        local newShowCombat = newRangeMode or not not combatSupported
        local newEditCombat = not not (newShowCombat and state and editable)
        local newShowName = not not nameSupported
        local newEditName = not not (newShowName and name and name.template and editable)
        local readChanged = canReadRespawn ~= newReadRespawn
        if readChanged and respawn then
            if newReadRespawn and respawn.source == "UNAVAILABLE" then
                respawn.source = nil
            elseif not newReadRespawn and not respawn.source then
                respawn.source = "UNAVAILABLE"
            end
        end
        local visibilityChanged = showRespawn ~= newShowRespawn or showCorpse ~= newShowCorpse or showCombat ~= newShowCombat
        if visibilityChanged then
            local statCount = #stats + (newShowCombat and 2 or 0)
            local count = statCount + (newShowRespawn and 1 or 0) + (newShowCorpse and 1 or 0)
            for index, stat in ipairs(stats) do LayoutRow(rows[stat].frame, index, count) end
            rows.Armor.rule:SetShown(newShowRespawn or newShowCorpse or newShowCombat)
            LayoutRow(meleeField.row, #stats + 1, count)
            LayoutRow(attackField.row, #stats + 2, count)
            attackField.rule:SetShown(newShowRespawn or newShowCorpse)
            respawnDivider:SetShown(newShowRespawn and newShowCorpse)
            LayoutDurationRow(respawnField, statCount + 1, count)
            LayoutDurationRow(corpseField, count, count)
        end
        if modeChanged or contextChanged or canEdit ~= newEditable or visibilityChanged or canEditRespawn ~= newEditRespawn
            or canEditCorpse ~= newEditCorpse or canEditCombat ~= newEditCombat or readChanged
            or showName ~= newShowName or canEditName ~= newEditName then
            if canEditName and not newEditName then ClearNameInput() end
            statMode, canEdit = newMode, newEditable
            showRespawn, canEditRespawn = newShowRespawn, newEditRespawn
            canReadRespawn = newReadRespawn
            showCorpse, canEditCorpse = newShowCorpse, newEditCorpse
            showCombat, canEditCombat = newShowCombat, newEditCombat
            showName, canEditName = newShowName, newEditName
            Draw()
        end
        if UpdateRespawn(ready) or UpdateCorpse(ready) or (rangeMode and UpdateStatRanges(ready)) or UpdateCombat(ready) then return end
        if rangeMode then return end
        if statMode then
            UpdateStats(active, ready)
            return
        end
        if not supported or not active or not ready or not state or state.waiting or state.done then return end

        local current, template = state, entry
        current.waiting = true
        if not request("NPC_INSPECT", { template, "COMBAT", current.offset }, function(result, payload)
            if current ~= state then return end
            current.waiting = false
            if result == "LOCAL" and payload == "CANCELED" then return end

            local nextOffset, received
            if result == "OK" then
                nextOffset, received = ReadPage(payload, template, current.offset)
            end
            if not nextOffset then
                current.done = true
                return
            end
            for stat, value in pairs(received) do
                current.values[stat] = value
            end
            current.offset = nextOffset
            local known = current.values
            current.done = nextOffset == 0 or (known.Level and known.Health and known.Mana and known.Armor)
            Draw()
        end) then
            current.waiting = false
        end
    end

    Draw()
    return inspector
end
