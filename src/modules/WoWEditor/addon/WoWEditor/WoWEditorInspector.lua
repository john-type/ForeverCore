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

function editor.CreateCreatureInspector(parent, request, onInteraction, notice)
    local rows = {}
    for index, stat in ipairs(stats) do
        local row = CreateFrame("Frame", nil, parent)
        local y = -8 - (index - 1) * 39
        row:SetPoint("TOPLEFT", 12, y)
        row:SetPoint("TOPRIGHT", -12, y)
        row:SetHeight(36)

        local label = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        label:SetPoint("LEFT", 5, 0)
        label:SetTextColor(0.25, 0.13, 0.055)
        label:SetText(stat)

        local value = row:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        value:SetPoint("RIGHT", -5, 0)
        value:SetTextColor(0.20, 0.095, 0.035)

        local reset = AddButton(row, "WoWEditorStatReset" .. stat, "Reset", 61)
        reset:SetPoint("RIGHT", -5, 0)
        local input = CreateFrame("EditBox", "WoWEditorStat" .. stat, row, "InputBoxTemplate")
        input:SetPoint("RIGHT", -81, 0)
        input:SetSize(192, 24)
        for _, texture in ipairs({ input.Left, input.Middle, input.Right }) do
            texture:SetHeight(24)
            texture:SetAlpha(0.28)
        end
        input:SetFontObject(GameFontNormalLarge)
        input:SetTextColor(0.20, 0.095, 0.035)
        input:SetTextInsets(2, 4, 0, 0)
        input:SetAutoFocus(false)
        input:SetJustifyH("RIGHT")
        input:SetMaxLetters(24)

        local custom = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        custom:SetPoint("RIGHT", input, "LEFT", -9, 0)
        custom:SetTextColor(0.53, 0.32, 0.12)
        custom:SetText("Custom")

        rows[stat] = { value = value, input = input, reset = reset, custom = custom }
        if index < #stats then
            local rule = row:CreateTexture(nil, "BORDER")
            rule:SetPoint("BOTTOMLEFT")
            rule:SetPoint("BOTTOMRIGHT")
            rule:SetHeight(1)
            rule:SetColorTexture(0.42, 0.26, 0.12, 0.23)
        end
    end

    local resetAll = AddButton(parent, "WoWEditorStatsReset", "Reset to Default", 130)
    resetAll:SetPoint("TOPRIGHT", -12, 27)
    local entry, state
    local savedDraft = {}
    local statMode, canEdit, unavailable = false, false, false
    local inspector = {}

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
        resetAll:SetShown(showEditing)
        resetAll:SetEnabled(canEdit and not not changed)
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
        if not canEdit then return end
        DiscardInput()
        state.draft, state.failed = {}, nil
        Draw()
        onInteraction()
    end)

    function inspector:FinishEditing()
        for _, stat in ipairs(stats) do
            Commit(stat)
            rows[stat].input:ClearFocus()
        end
    end

    function inspector:RememberSavedStats()
        savedDraft = statMode and state and state.confirmed or {}
    end

    function inspector:DiscardDraft()
        if not state then return end
        local hadChanges = self:HasUnsavedChanges()
        DiscardInput()
        if hadChanges or state.failed then
            state = NewState(statMode and savedDraft or nil)
        end
        Draw()
    end

    function inspector:HasUnsavedChanges()
        return statMode and state and (not SameDraft(state.draft, savedDraft) or HasUncommittedInput())
    end

    function inspector:CanSave()
        if not statMode or not state then return true end
        return not state.waiting and not state.blocked and not HasUncommittedInput() and SameDraft(state.draft, state.confirmed)
    end

    function inspector:SaveArguments()
        if statMode and state and next(state.confirmed) then
            return StatArguments(state.confirmed)
        end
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
            state = entry and NewState()
            canEdit = false
            Draw()
        end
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

    function inspector:Update(supported, statsSupported, active, ready, editable)
        if not statsSupported then unavailable = false end
        local newMode = not not (statsSupported and not unavailable)
        if statMode ~= newMode and state then
            DiscardInput()
            savedDraft = {}
            state = NewState()
        end
        local newEditable = not not (newMode and state and editable)
        if statMode ~= newMode or canEdit ~= newEditable then
            statMode, canEdit = newMode, newEditable
            Draw()
        end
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
