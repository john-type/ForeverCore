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
}
local statForLabel = {
    ["Spawn level"] = "Level",
    Health = "Health",
    ["Max mana"] = "Mana",
    Armor = "Armor",
}
local maxOffset = 64
local respawnUnits = { { "Seconds", 1 }, { "Minutes", 60 }, { "Hours", 3600 }, { "Days", 86400 } }
local maxRespawnSeconds = 429496729
local unknownRespawn = { unit = 1 }
local respawnStatusText = { VARIES = "Varies by spawn", DEFAULT = "New spawn default", UNAVAILABLE = "Unavailable" }
local respawnSourceText = {
    UNIFORM = "Reset uses the shared delay from this creature's existing spawns.",
    VARIES = "Existing spawns use different delays. Reset uses the realm's new-spawn default.",
    DEFAULT = "No existing spawns were found. Reset uses the realm's new-spawn default.",
    UNAVAILABLE = "The starting delay could not be read. Leaving it blank uses the server's new-spawn default.",
}

local function ExactRespawn(seconds)
    if seconds == 0 then return { amount = 0, unit = 1 } end
    for unit = #respawnUnits, 1, -1 do
        local multiplier = respawnUnits[unit][2]
        if seconds % multiplier == 0 then return { amount = seconds / multiplier, unit = unit } end
    end
end

local function RespawnSeconds(draft)
    return draft.amount and draft.amount * respawnUnits[draft.unit][2]
end

local function SameRespawn(first, second)
    return first.amount == second.amount and first.unit == second.unit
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

local function ReadStats(text, entry)
    if type(text) ~= "string" or #text > 200 then return end
    local fields = {}
    for field in (text .. "|"):gmatch("([^|]*)|") do
        fields[#fields + 1] = field
    end
    if #fields ~= 9 or fields[1] ~= tostring(entry) then return end

    local values = {}
    for index, stat in ipairs(stats) do
        local low, high = fields[index * 2], fields[index * 2 + 1]
        if low == "-" and high == "-" then
            values[stat] = stat == "Mana" and "None" or "—"
        elseif low:match("^%d+$") and high:match("^%d+$") and tonumber(low) <= tonumber(high)
            and tonumber(high) <= 4294967295 then
            values[stat] = low == high and low or (low .. " – " .. high)
        else
            return
        end
    end
    return values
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

local function LayoutRow(row, index, compact)
    local y = compact and (-5 - (index - 1) * 32) or (-8 - (index - 1) * 39)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 12, y)
    row:SetPoint("TOPRIGHT", -12, y)
    row:SetHeight(compact and 30 or 36)
end

local function AddLabeledRow(parent, name, index, compact)
    local row = CreateFrame("Frame", nil, parent)
    LayoutRow(row, index, compact)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", 5, 0)
    label:SetTextColor(0.25, 0.13, 0.055)
    label:SetText(name)
    return row, label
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

local function AddRespawnTooltip(control, text)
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

function editor.CreateCreatureInspector(parent, request, onInteraction, notice)
    local rows = {}
    for index, stat in ipairs(stats) do
        local row = AddLabeledRow(parent, stat, index, false)

        local value = row:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        value:SetPoint("RIGHT", -5, 0)
        value:SetTextColor(0.20, 0.095, 0.035)

        local reset = AddButton(row, "WoWEditorStatReset" .. stat, "Reset", 61)
        reset:SetPoint("RIGHT", -5, 0)
        local input = AddNumberInput(row, "WoWEditorStat" .. stat, 192, -81, 24)

        local custom = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        custom:SetPoint("RIGHT", input, "LEFT", -9, 0)
        custom:SetTextColor(0.53, 0.32, 0.12)
        custom:SetText("Custom")

        local rule = row:CreateTexture(nil, "BORDER")
        rule:SetPoint("BOTTOMLEFT")
        rule:SetPoint("BOTTOMRIGHT")
        rule:SetHeight(1)
        rule:SetColorTexture(0.42, 0.26, 0.12, 0.23)
        rule:SetShown(index < #stats)
        rows[stat] = { frame = row, value = value, input = input, reset = reset, custom = custom, rule = rule }
    end

    local respawnRow, respawnLabel = AddLabeledRow(parent, "Respawn Time", #stats + 1, true)
    respawnRow:EnableMouse(true)
    local respawnStatus = respawnRow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    respawnStatus:SetPoint("BOTTOMLEFT", 5, 1)
    respawnStatus:SetTextColor(0.37, 0.22, 0.10)
    local respawnInput = AddNumberInput(respawnRow, "WoWEditorRespawnAmount", 82, -192, 12)
    local respawnUnitButton = CreateFrame("DropdownButton", "WoWEditorRespawnUnit", respawnRow, "WowStyle1DropdownTemplate")
    respawnUnitButton:SetPoint("RIGHT", -81, 0)
    respawnUnitButton:SetSize(96, 24)
    local resetRespawn = AddButton(respawnRow, "WoWEditorRespawnReset", "Reset", 61)
    resetRespawn:SetPoint("RIGHT", -5, 0)
    respawnRow:Hide()

    local resetAll = AddButton(parent, "WoWEditorStatsReset", "Reset to Default", 130)
    resetAll:SetPoint("TOPRIGHT", -12, 27)
    local entry, state
    local savedDraft = {}
    local statMode, canEdit, unavailable = false, false, false
    local showRespawn, canEditRespawn, canReadRespawn = false, false, false
    local respawn
    local inspector = {}

    local function RespawnTooltipText()
        local source = respawn and respawnSourceText[respawn.source]
        local explanation = "Configured delay for a newly placed creature. Realm settings and a remaining corpse can change when it returns."
        local seconds = respawn and RespawnSeconds(respawn.draft)
        if seconds and (seconds == 0 or seconds > maxRespawnSeconds) then
            explanation = explanation .. " Enter a supported delay before saving."
        elseif respawn and respawn.saved and not respawn.dirty and seconds == RespawnSeconds(respawn.saved) then
            explanation = "The value matches the last saved spawn. " .. explanation
        end
        return source and (source .. "\n\n" .. explanation) or explanation
    end

    AddRespawnTooltip(respawnRow, RespawnTooltipText)
    AddRespawnTooltip(respawnInput, RespawnTooltipText)
    AddRespawnTooltip(respawnUnitButton, RespawnTooltipText)

    local function HasUncommittedInput()
        for _, stat in ipairs(stats) do
            if rows[stat].dirty then return true end
        end
        return false
    end

    local function Draw()
        local showEditing = statMode and state ~= nil
        local changed = state and next(state.draft) ~= nil
        for _, stat in ipairs(stats) do
            local row = rows[stat]
            local draft = state and state.draft[stat]
            local value = state and state.values[stat]
            if state and state.confirmed[stat] and not draft then
                value = state.baseline[stat]
            end
            row.value:SetText(value or "—")
            row.value:SetShown(not showEditing)
            row.input:SetShown(showEditing)
            row.input:SetEnabled(canEdit and (stat ~= "Mana" or value ~= "None"))
            row.reset:SetShown(showEditing)
            row.reset:SetEnabled(canEdit and (draft ~= nil or row.dirty == true))
            row.custom:SetShown(showEditing and draft ~= nil)
            local text = draft and tostring(draft) or value or "—"
            if not row.dirty and row.input:GetText() ~= text then
                row.input:SetText(text)
            end
            changed = changed or row.dirty
        end
        respawnRow:SetShown(showRespawn)
        respawnInput:SetEnabled(canEditRespawn)
        respawnUnitButton:SetEnabled(canEditRespawn)
        local draft = respawn and respawn.draft or unknownRespawn
        local respawnChanged = respawn and (respawn.dirty or not SameRespawn(draft, respawn.baseline or unknownRespawn))
        resetRespawn:SetEnabled(canEditRespawn and not not respawnChanged)
        local status = respawn and (respawn.source == nil and "Reading respawn…" or respawnStatusText[respawn.source])
        respawnLabel:SetPoint("LEFT", 5, status and 5 or 0)
        respawnStatus:SetText(status or "")
        local respawnText = draft.amount and tostring(draft.amount) or "—"
        if not (respawn and respawn.dirty) and respawnInput:GetText() ~= respawnText then respawnInput:SetText(respawnText) end
        resetAll:SetShown(showEditing or showRespawn)
        resetAll:SetEnabled((canEdit and not not changed) or (canEditRespawn and not not respawnChanged))
    end

    local function NewState(draft)
        return { offset = 0, values = {}, baseline = {}, draft = draft or {}, confirmed = {} }
    end

    local function DiscardInput()
        for _, stat in ipairs(stats) do
            local row = rows[stat]
            row.dirty = false
            row.input:ClearFocus()
        end
    end

    local function ChangeStat(stat, value)
        local draft = {}
        for name, current in pairs(state.draft) do draft[name] = current end
        draft[stat] = value
        state.draft, state.failed = draft, nil
        Draw()
        onInteraction()
    end

    local function Commit(stat)
        local row = rows[stat]
        if not row.dirty then return end
        row.dirty = false
        if not canEdit then return end

        local text = row.input:GetText():match("^%s*(.-)%s*$")
        local number = text:match("^%d+$") and tonumber(text)
        local maximum = stat == "Level" and 255 or 16777216
        if text == "" then
            ChangeStat(stat, nil)
        elseif number and number >= statMinimum[stat] and number <= maximum then
            ChangeStat(stat, number)
        else
            Draw()
            notice(("Enter a whole number from %d to %d for %s."):format(statMinimum[stat], maximum, stat:lower()))
            onInteraction()
        end
    end

    local function ValidRespawn(amount, unit)
        return amount and amount >= 1 and amount * respawnUnits[unit][2] <= maxRespawnSeconds
    end

    local function InvalidRespawn(unit)
        notice(("Enter a whole number from 1 to %d for respawn %s.")
            :format(math.floor(maxRespawnSeconds / respawnUnits[unit][2]), respawnUnits[unit][1]:lower()))
    end

    local function SetRespawn(draft)
        local unitChanged = respawn.draft.unit ~= draft.unit
        respawn.draft, respawn.dirty = draft, false
        if unitChanged then respawnUnitButton:GenerateMenu() end
    end

    local function RestoreUntouchedRespawn()
        if not respawn.touched and not respawn.dirty then
            SetRespawn(respawn.baseline or unknownRespawn)
        end
    end

    local function CommitRespawn()
        if not respawn or not respawn.dirty then return end
        respawn.dirty = false
        if not canEditRespawn then return end

        local text = respawnInput:GetText():match("^%s*(.-)%s*$")
        local amount = text:match("^%d+$") and tonumber(text)
        local unit = respawn.draft.unit
        if ValidRespawn(amount, unit) then
            respawn.draft, respawn.touched = { amount = amount, unit = unit }, true
        else
            InvalidRespawn(unit)
            RestoreUntouchedRespawn()
        end
        Draw()
        onInteraction()
    end

    local function PickRespawnUnit(unit)
        if not canEditRespawn then return end
        CommitRespawn()
        local amount = respawn.draft.amount
        if amount == nil or ValidRespawn(amount, unit) then
            respawn.draft, respawn.touched = { amount = amount, unit = unit }, true
            respawnInput:ClearFocus()
        else
            InvalidRespawn(unit)
        end
        Draw()
        onInteraction()
    end

    local function IsRespawnUnitSelected(unit)
        return (respawn and respawn.draft or unknownRespawn).unit == unit
    end

    respawnUnitButton:SetupMenu(function(_, description)
        for index, unit in ipairs(respawnUnits) do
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
    resetRespawn:SetScript("OnClick", function()
        if not canEditRespawn then return end
        respawn.touched = false
        SetRespawn(respawn.baseline or unknownRespawn)
        respawnInput:ClearFocus()
        Draw()
        onInteraction()
    end)

    for _, stat in ipairs(stats) do
        local row = rows[stat]
        row.input:HookScript("OnTextChanged", function(_, fromUser)
            if canEdit and fromUser and not row.dirty then
                row.dirty = true
                Draw()
                onInteraction()
            end
        end)
        row.input:HookScript("OnEditFocusGained", function(input) input:HighlightText() end)
        row.input:HookScript("OnEditFocusLost", function() Commit(stat) end)
        row.input:SetScript("OnEnterPressed", function(input)
            Commit(stat)
            input:ClearFocus()
        end)
        row.input:SetScript("OnEscapePressed", function(input)
            row.dirty = false
            Draw()
            input:ClearFocus()
            onInteraction()
        end)
        row.reset:SetScript("OnClick", function()
            if not canEdit then return end
            row.dirty = false
            row.input:ClearFocus()
            ChangeStat(stat, nil)
        end)
    end

    resetAll:SetScript("OnClick", function()
        if not canEdit and not canEditRespawn then return end
        if canEdit and (next(state.draft) or HasUncommittedInput()) then
            DiscardInput()
            state.draft, state.failed = {}, nil
        end
        if canEditRespawn then
            respawn.touched = false
            SetRespawn(respawn.baseline or unknownRespawn)
            respawnInput:ClearFocus()
        end
        Draw()
        onInteraction()
    end)

    function inspector:FinishEditing()
        for _, stat in ipairs(stats) do
            Commit(stat)
            rows[stat].input:ClearFocus()
        end
        CommitRespawn()
        respawnInput:ClearFocus()
    end

    function inspector:RememberSavedStats()
        savedDraft = statMode and state and state.confirmed or {}
    end

    function inspector:RespawnDraftRevision()
        return showRespawn and respawn and { selection = respawn, draft = respawn.draft } or nil
    end

    function inspector:ConfirmSavedRespawn(savedEntry, seconds, revision)
        if entry ~= savedEntry or not respawn or type(seconds) ~= "number" or seconds < 0
            or seconds > 4294967295 or seconds % 1 ~= 0 or (revision and revision.selection ~= respawn) then return end
        local submitted = revision and revision.draft or respawn.draft
        respawn.saved = RespawnSeconds(submitted) == seconds and submitted or ExactRespawn(seconds)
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
            SetRespawn(respawn.saved or respawn.baseline or unknownRespawn)
            respawnInput:ClearFocus()
        end
        Draw()
    end

    function inspector:HasUnsavedChanges()
        return state and ((statMode and (not SameDraft(state.draft, savedDraft) or HasUncommittedInput()))
            or (showRespawn and respawn and (respawn.dirty
                or not SameRespawn(respawn.draft, respawn.saved or respawn.baseline or unknownRespawn))))
    end

    function inspector:CanSave()
        if showRespawn and respawn then
            local seconds = RespawnSeconds(respawn.draft)
            if respawn.dirty or (seconds == nil and canReadRespawn and not respawn.source)
                or (seconds and (seconds == 0 or seconds > maxRespawnSeconds)) then
                return false
            end
        end
        if not statMode or not state then return true end
        return not state.waiting and not state.blocked and not HasUncommittedInput() and SameDraft(state.draft, state.confirmed)
    end

    function inspector:SaveArguments()
        if statMode and state and next(state.confirmed) then
            return StatArguments(state.confirmed)
        end
    end

    function inspector:SaveRespawnSeconds()
        if showRespawn and respawn then return RespawnSeconds(respawn.draft) end
    end

    function inspector:ContextChanged()
        if not entry then return end
        state = NewState(state.draft)
        Draw()
    end

    function inspector:ShowTemplate(newEntry)
        if entry ~= newEntry then
            DiscardInput()
            entry = newEntry
            savedDraft = {}
            if respawn then respawn.dirty = false end
            respawnInput:ClearFocus()
            respawn = entry and { draft = unknownRespawn, source = not canReadRespawn and "UNAVAILABLE" or nil }
            respawnUnitButton:GenerateMenu()
            state = entry and NewState()
            canEdit, canEditRespawn = false, false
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
                current.source, current.baseline = source, ExactRespawn(seconds)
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

    local function UpdateStats(active, ready)
        if not ready or not state or state.waiting then return end
        if state.failed and (not state.blocked or next(state.draft) or HasUncommittedInput()) then return end
        local changed = state.blocked or not SameDraft(state.draft, state.confirmed)
        if not changed and (state.loaded or not active) then return end

        local current, template, draft = state, entry, state.draft
        local args = { entry, unpack(StatArguments(draft)) }
        current.waiting = true
        if not request("NPC_STATS", args, function(result, payload)
            if current ~= state then return end
            current.waiting = false
            if result == "LOCAL" and payload == "CANCELED" then return end

            local values = result == "OK" and ReadStats(payload, template)
            if values then
                current.values, current.confirmed, current.loaded = values, draft, true
                current.blocked = nil
                if not next(draft) then current.baseline = values end
            elseif payload == "STATS_UNAVAILABLE" then
                if next(current.draft) or HasUncommittedInput() then
                    current.failed, current.blocked = true, true
                    notice("Creature stat editing is unavailable. Your edits are still here. Reset or cancel to discard them.")
                else
                    unavailable = true
                    state = NewState()
                    notice(statErrors.STATS_UNAVAILABLE)
                end
            elseif SameDraft(draft, current.draft) then
                -- Preserve a later edit if it was made while the rejected draft was in flight.
                current.draft = current.confirmed
                current.failed = current.loaded or SameDraft(draft, current.draft)
                notice(statErrors[payload] or "Could not confirm creature stats. Try editing the value again.")
            end
            Draw()
        end) then
            current.waiting = false
        end
    end

    function inspector:Update(supported, statsSupported, active, ready, editable, respawnSupported, respawnReadsSupported)
        if not statsSupported then unavailable = false end
        local newMode = not not (statsSupported and not unavailable)
        if statMode ~= newMode and state then
            DiscardInput()
            savedDraft = {}
            state = NewState()
        end
        local newEditable = not not (newMode and state and editable)
        local newShowRespawn = not not respawnSupported
        local newEditRespawn = not not (newShowRespawn and state and editable)
        local newReadRespawn = not not (newShowRespawn and respawnReadsSupported)
        local readChanged = canReadRespawn ~= newReadRespawn
        if readChanged and respawn then
            if newReadRespawn and respawn.source == "UNAVAILABLE" then
                respawn.source = nil
            elseif not newReadRespawn and not respawn.source then
                respawn.source = "UNAVAILABLE"
            end
        end
        local respawnVisibilityChanged = showRespawn ~= newShowRespawn
        if respawnVisibilityChanged then
            for index, stat in ipairs(stats) do LayoutRow(rows[stat].frame, index, newShowRespawn) end
            rows.Armor.rule:SetShown(newShowRespawn)
        end
        if statMode ~= newMode or canEdit ~= newEditable or respawnVisibilityChanged or canEditRespawn ~= newEditRespawn or readChanged then
            statMode, canEdit = newMode, newEditable
            showRespawn, canEditRespawn = newShowRespawn, newEditRespawn
            canReadRespawn = newReadRespawn
            Draw()
        end
        if UpdateRespawn(ready) then return end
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
