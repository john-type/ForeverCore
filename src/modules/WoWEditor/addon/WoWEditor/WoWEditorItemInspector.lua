local _, editor = ...

local qualities = { { 0, "Poor" }, { 1, "Common" }, { 2, "Uncommon" }, { 3, "Rare" }, { 4, "Epic" } }
local otherQualities = { [5] = "Legendary", [6] = "Artifact", [7] = "Heirloom" }
local subclasses = { { 1, "Cloth" }, { 2, "Leather" }, { 3, "Mail" }, { 4, "Plate" } }
local slots = {
    { 1, "Head" }, { 3, "Shoulders" }, { 5, "Chest" }, { 6, "Waist" }, { 7, "Legs" },
    { 8, "Feet" }, { 9, "Wrists" }, { 10, "Hands" }, { 16, "Back" }, { 20, "Robe" },
}
local bindings = { { 0, "None" }, { 1, "On pickup" }, { 2, "On equip" } }
local attributeNames = { "Strength", "Agility", "Stamina", "Intellect", "Spirit" }
local otherSlots = {
    [0] = "None", [2] = "Neck", [4] = "Shirt", [11] = "Finger", [12] = "Trinket",
    [13] = "One-hand", [14] = "Shield", [15] = "Ranged", [17] = "Two-hand", [18] = "Bag",
    [19] = "Tabard", [21] = "Main hand", [22] = "Off hand", [23] = "Held in off hand",
    [24] = "Ammo", [25] = "Thrown", [26] = "Ranged", [27] = "Quiver", [28] = "Relic",
}
local keys = {
    "name", "flavor", "donor", "icon", "quality", "subclass", "slot", "itemLevel", "requiredLevel",
    "binding", "durability", "sellPrice",
}

local function CloneDraft(original)
    local copy = { attributes = {} }
    for _, key in ipairs(keys) do copy[key] = original[key] end
    for index = 1, #attributeNames do copy.attributes[index] = original.attributes and original.attributes[index] or 0 end
    return copy
end

local function PlainText(value)
    if value == nil then return "—" end
    return (tostring(value):gsub("|", "||"))
end

local function ChoiceLabel(choices, value)
    for _, choice in ipairs(choices) do
        if choice[1] == value then return choice[2] end
    end
end

local function AddText(parent, font, point, x, y, value, name)
    local text = parent:CreateFontString(name, "OVERLAY", font)
    text:SetPoint(point, x, y)
    text:SetTextColor(0.25, 0.13, 0.055)
    text:SetText(value or "")
    return text
end

local function AddButton(parent, name, x, y, width, label)
    local button = CreateFrame("Button", name, parent, "UIPanelButtonTemplate")
    button:SetPoint("TOPLEFT", x, y)
    button:SetSize(width, 22)
    button:SetText(label)
    return button
end

local function AddInput(parent, name, x, y, width, height, maxLetters)
    local input = CreateFrame("EditBox", name, parent, "InputBoxTemplate")
    input:SetPoint("TOPLEFT", x, y)
    input:SetSize(width, height)
    for _, edge in ipairs({ input.Left, input.Middle, input.Right }) do
        edge:SetHeight(height)
        edge:SetAlpha(0.28)
    end
    input:SetFontObject(GameFontNormal)
    input:SetTextColor(0.20, 0.095, 0.035)
    input:SetTextInsets(4, 4, 1, 2)
    input:SetAutoFocus(false)
    input:SetMaxLetters(maxLetters)
    return input
end

local function AddDropdown(parent, name, x, y, width)
    local dropdown = CreateFrame("DropdownButton", name, parent, "WowStyle1DropdownTemplate")
    dropdown:SetPoint("TOPLEFT", x, y)
    dropdown:SetSize(width, 24)
    if dropdown.Arrow and dropdown.Text then
        dropdown.Arrow:ClearAllPoints()
        dropdown.Arrow:SetPoint("TOPLEFT", dropdown, "TOPRIGHT", -24, -1)
        dropdown.Arrow:SetPoint("BOTTOMRIGHT", dropdown, "BOTTOMRIGHT", -3, 1)
        dropdown.Text:ClearAllPoints()
        dropdown.Text:SetPoint("LEFT", dropdown, "LEFT", 6, 0)
        dropdown.Text:SetPoint("RIGHT", dropdown.Arrow, "LEFT", -4, 0)
    end
    if dropdown.Background then
        dropdown.Background:ClearAllPoints()
        dropdown.Background:SetPoint("TOPLEFT", -8, 3)
        dropdown.Background:SetPoint("BOTTOMRIGHT", 7, -3)
    end
    return dropdown
end

local function WholeNumber(label, maximum, blankValue, minimum)
    return function(text)
        text = text:match("^%s*(.-)%s*$")
        if text == "" and not minimum then return true, blankValue end
        local number = text:match("^%d+$") and tonumber(text)
        if number and number >= (minimum or 0) and number <= maximum then return true, number end
        return false, nil, ("Enter a whole number from %d to %d for %s."):format(minimum or 0, maximum, label)
    end
end

local function ItemText(label, maximum, required)
    return function(text)
        if #text <= maximum and not text:find("[%c|]") and (not required or text:find("%S")) then return true, text end
        return false, nil, ("Enter %s using at most %d bytes, without line breaks or a vertical bar."):format(label, maximum)
    end
end

local function CreateDonorBrowser(parent, canBrowse, onBrowse, onChoose, finishEditing, iconBrowserOpen)
    local placeholder = "Interface\\Icons\\INV_Misc_QuestionMark"
    local toggle = AddButton(parent, "WoWEditorItemBrowseDonors", 301, -45, 128, "Browse…")
    local picker = CreateFrame("Frame", "WoWEditorItemDonorPicker", parent, "InsetFrameTemplate")
    picker:SetPoint("TOPLEFT", 3, -80)
    picker:SetPoint("TOPRIGHT", -3, -80)
    picker:SetHeight(226)
    picker:EnableMouseWheel(true)
    local paper = picker:CreateTexture(nil, "BACKGROUND")
    paper:SetAllPoints(picker)
    if C_Texture and C_Texture.GetAtlasExists and C_Texture.GetAtlasExists("QuestBG-Parchment") then
        paper:SetAtlas("QuestBG-Parchment", false)
        paper:SetVertexColor(0.80, 0.69, 0.51, 1)
    else
        paper:SetColorTexture(0.78, 0.66, 0.49, 1)
    end

    local description = AddText(picker, "GameFontNormalSmall", "TOPLEFT", 11, -10)
    description:SetPoint("TOPRIGHT", -12, -10)
    description:SetJustifyH("LEFT")
    description:SetWordWrap(true)
    local list = CreateFrame("Frame", nil, picker)
    list:SetPoint("TOPLEFT", 9, -34)
    list:SetPoint("TOPRIGHT", -31, -34)
    local visibleRows, rowHeight = 6, 26
    list:SetHeight(visibleRows * rowHeight)
    local previous = AddButton(picker, "WoWEditorItemDonorPrevious", 9, -196, 90, "Previous")
    local nextPage = AddButton(picker, "WoWEditorItemDonorNext", 103, -196, 90, "Next")

    local scroll = CreateFrame("Slider", "WoWEditorItemDonorScrollBar", picker, "UIPanelScrollBarTemplate")
    scroll:SetPoint("TOPLEFT", list, "TOPRIGHT", 4, -17)
    scroll:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 4, 17)
    scroll:SetOrientation("VERTICAL")
    scroll:SetValueStep(1)
    local state, top, settingScroll = nil, 0, false
    local rows = {}

    for index = 1, visibleRows do
        local button = CreateFrame("Button", "WoWEditorItemDonorRow" .. index, list)
        button:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
        button:SetPoint("TOPRIGHT", 0, -(index - 1) * rowHeight)
        button:SetHeight(rowHeight)
        local selected = button:CreateTexture(nil, "BACKGROUND")
        selected:SetAllPoints(button)
        selected:SetColorTexture(0.52, 0.30, 0.12, 0.34)
        local hover = button:CreateTexture(nil, "HIGHLIGHT")
        hover:SetAllPoints(button)
        hover:SetColorTexture(0.88, 0.64, 0.26, 0.29)
        local icon = button:CreateTexture(nil, "ARTWORK")
        icon:SetPoint("LEFT", 4, 0)
        icon:SetSize(20, 20)
        icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        local name = AddText(button, "GameFontNormal", "LEFT", 31, 0)
        name:SetPoint("RIGHT", -72, 0)
        name:SetJustifyH("LEFT")
        name:SetWordWrap(false)
        local id = AddText(button, "GameFontNormalSmall", "RIGHT", -5, 0)
        local line = button:CreateTexture(nil, "BORDER")
        line:SetPoint("BOTTOMLEFT")
        line:SetPoint("BOTTOMRIGHT")
        line:SetHeight(1)
        line:SetColorTexture(0.45, 0.28, 0.13, 0.23)
        button.selected, button.icon, button.label, button.idLabel = selected, icon, name, id
        rows[index] = button
        button:SetScript("OnClick", function()
            local item = button.item
            if canBrowse() and state and item and not state.loading and finishEditing() and canBrowse() then
                onChoose(item.id)
            end
        end)
    end

    local function DrawRows()
        local items = state and state.rows or {}
        local maximum = math.max(0, #items - visibleRows)
        top = math.min(top, maximum)
        for index, row in ipairs(rows) do
            local item = items[top + index]
            row.item = item
            row:SetShown(item ~= nil)
            row:SetEnabled(item ~= nil and not state.loading)
            if item then
                row.label:SetText(PlainText(item.name))
                row.idLabel:SetText(tostring(item.id))
                row.icon:SetTexture(item.icon and item.icon ~= 0 and item.icon or placeholder)
                row.selected:SetShown(item.id == state.selectedId)
            end
        end
        settingScroll = true
        scroll:SetMinMaxValues(0, maximum)
        scroll:SetValue(top)
        settingScroll = false
        scroll:SetShown(maximum > 0)
    end

    local function Scroll(_, delta)
        if state and not state.loading then
            top = math.max(0, top - delta * 2)
            DrawRows()
        end
    end
    picker:SetScript("OnMouseWheel", Scroll)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", Scroll)
    for _, row in ipairs(rows) do
        row:EnableMouseWheel(true)
        row:SetScript("OnMouseWheel", Scroll)
    end
    scroll:SetScript("OnValueChanged", function(_, value)
        if settingScroll then return end
        top = math.floor(value + 0.5)
        DrawRows()
    end)
    toggle:SetScript("OnClick", function()
        if canBrowse() and finishEditing() then onBrowse() end
    end)
    previous:SetScript("OnClick", function()
        if canBrowse() and state and not state.loading and state.previousOffset ~= nil then onBrowse(state.previousOffset) end
    end)
    nextPage:SetScript("OnClick", function()
        if canBrowse() and state and not state.loading and state.nextOffset and state.nextOffset > 0 then onBrowse(state.nextOffset) end
    end)

    local browser = {}
    function browser:Draw()
        local available = canBrowse()
        local open = state ~= nil and not iconBrowserOpen()
        toggle:SetShown(available)
        toggle:SetText(open and "Close" or "Browse…")
        picker:SetShown(available and open)
        if not available or not open then return end
        local empty = not state.rows or #state.rows == 0
        description:SetText(state.message or (state.loading and "Loading appearances…")
            or (empty and "No matching appearances.") or "")
        previous:SetEnabled(not state.loading and state.previousOffset ~= nil)
        nextPage:SetEnabled(not state.loading and (state.nextOffset or 0) > 0)
        DrawRows()
    end

    function browser:Set(nextState)
        if not nextState or not state or nextState.offset ~= state.offset or nextState.rows ~= state.rows then top = 0 end
        state = nextState
        self:Draw()
    end
    return browser
end

function editor.CreateItemInspector(parent, onChange, onAppearance, onBrowse, onChooseDonor, donorBrowserAvailable,
    onBrowseIcons, independentAppearance)
    local panels, inputs, dropdowns = {}, {}, {}
    local inspector = {}
    local mode, data, activeTab, locked = nil, nil, 1, false
    local render, renderError
    local statRows = {}
    local iconOpen, previewIcon, displayedArtwork = false, nil, nil
    independentAppearance = not not independentAppearance

    local tabs = CreateFrame("Frame", "WoWEditorItemInspector", parent)
    tabs:SetAllPoints(parent)
    tabs.Tabs = {}
    tabs.minTabWidth = 92
    local function SelectTab(index)
        if index == activeTab then return end
        inspector:FinishEditing()
        activeTab = index
        for panelIndex, panel in ipairs(panels) do panel:SetShown(panelIndex == index) end
        PanelTemplates_SetTab(tabs, index)
        if SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB then PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB) end
    end
    for index, label in ipairs({ "General", "Stats", "Appearance" }) do
        local panel = CreateFrame("Frame", nil, tabs)
        panel:SetPoint("TOPLEFT", 15, -45)
        panel:SetPoint("BOTTOMRIGHT", -15, 30)
        panel:SetShown(index == activeTab)
        panels[index] = panel
        local tab = CreateFrame("Button", "WoWEditorItemInspector" .. label, tabs, "PanelTopTabButtonTemplate")
        if index == 1 then tab:SetPoint("TOPLEFT", 15, -11)
        else tab:SetPoint("TOPLEFT", tabs.Tabs[index - 1], "TOPRIGHT", 8, 0) end
        tab:SetText(label)
        tab:SetScript("OnClick", function() SelectTab(index) end)
        tabs.Tabs[index] = tab
    end
    PanelTemplates_SetNumTabs(tabs, #panels)
    PanelTemplates_SetTab(tabs, activeTab)

    local empty = AddText(parent, "GameFontNormal", "TOPLEFT", 18, -48, "Select an item or create a new draft.")
    local errorText = AddText(parent, "GameFontNormalSmall", "BOTTOMLEFT", 17, 8)
    errorText:SetPoint("BOTTOMRIGHT", -17, 8)
    errorText:SetWordWrap(true)
    errorText:SetJustifyH("LEFT")
    errorText:SetTextColor(0.52, 0.15, 0.08)

    local function Notify()
        render()
        onChange(data)
    end

    local function Editable()
        return mode == "draft" and not locked
    end

    local function PendingValue(field)
        if not field.dirty then return true end
        if not Editable() then return false end
        local valid, value, message = field.parse(field.input:GetText())
        if not valid then
            field.error = message
            renderError()
            return false
        end
        field.dirty, field.error = nil, nil
        if value ~= field.read() then
            field.write(value)
            Notify()
        else
            render()
        end
        return true
    end

    local function AddEditableValue(section, name, x, y, width, height, maxLetters, parse, read, write)
        local input = AddInput(section, name, x, y, width, height, maxLetters)
        local value = AddText(section, "GameFontNormal", "TOPLEFT", x + 4, y - 5)
        value:SetWidth(width - 6)
        value:SetJustifyH("LEFT")
        value:SetWordWrap(true)
        local field = { input = input, value = value, parse = parse, read = read, write = write }
        inputs[#inputs + 1] = field
        input:HookScript("OnTextChanged", function(_, fromUser)
            if fromUser and Editable() then
                field.dirty = true
                field.error = nil
                renderError()
            end
        end)
        input:HookScript("OnEditFocusGained", function(box) box:HighlightText() end)
        input:HookScript("OnEditFocusLost", function() PendingValue(field) end)
        input:SetScript("OnEnterPressed", function(box)
            if PendingValue(field) then box:ClearFocus() end
        end)
        input:SetScript("OnEscapePressed", function(box)
            field.dirty, field.error = nil, nil
            box:ClearFocus()
            render()
        end)
        return field
    end

    local function AddValue(section, title, key, name, x, y, valueX, width, maxLetters, parse)
        AddText(section, "GameFontNormal", "TOPLEFT", x, y - 5, title)
        return AddEditableValue(section, name, valueX, y, width, 24, maxLetters, parse,
            function() return data and data[key] end,
            function(value) data[key] = value end)
    end

    local function AddChoice(section, title, key, name, choices, x, y, valueX, width, display)
        AddText(section, "GameFontNormal", "TOPLEFT", x, y - 5, title)
        local dropdown = AddDropdown(section, name, valueX, y, width)
        local value = AddText(section, "GameFontNormal", "TOPLEFT", valueX + 4, y - 5)
        value:SetWidth(width)
        value:SetJustifyH("LEFT")
        value:SetWordWrap(true)
        dropdown:SetupMenu(function(_, menu)
            local function IsSelected(candidate) return data and data[key] == candidate end
            local function Choose(candidate)
                if not Editable() or not inspector:FinishEditing() or IsSelected(candidate) then return end
                data[key] = candidate
                Notify()
            end
            for _, choice in ipairs(choices) do
                menu:CreateRadio(choice[2], IsSelected, Choose, choice[1])
            end
        end)
        dropdowns[#dropdowns + 1] = { dropdown = dropdown, value = value, key = key, choices = choices, display = display }
    end

    local general = panels[1]
    local name = AddValue(general, "Name", "name", "WoWEditorItemName", 2, -7, 104, 329, 64, ItemText("an item name", 64, true))
    if name.input.SetMaxBytes then name.input:SetMaxBytes(64) end
    AddChoice(general, "Quality", "quality", "WoWEditorItemQuality", qualities, 2, -51, 104, 103, function(value)
        return ChoiceLabel(qualities, value) or otherQualities[value]
    end)
    AddChoice(general, "Binding", "binding", "WoWEditorItemBinding", bindings, 225, -51, 335, 98, function(value)
        if value == 3 then return "On use" end
        if value == 4 then return "Quest item" end
        return ChoiceLabel(bindings, value)
    end)
    AddChoice(general, "Armor Type", "subclass", "WoWEditorItemSubclass", subclasses, 2, -87, 104, 103, function(value)
        local class = data.classID or data.classId
        if data.subclassName then return data.subclassName end
        if data.supported or class == 4 then return ChoiceLabel(subclasses, value) end
    end)
    AddChoice(general, "Slot", "slot", "WoWEditorItemSlot", slots, 225, -87, 335, 98, function(value)
        return ChoiceLabel(slots, value) or otherSlots[value]
    end)
    AddValue(general, "Item Level", "itemLevel", "WoWEditorItemLevel", 2, -123, 104, 103, 5,
        WholeNumber("item level", 65535, nil, 1))
    AddValue(general, "Required Level", "requiredLevel", "WoWEditorItemRequiredLevel", 225, -123, 335, 98, 3,
        WholeNumber("required level", 127, 0))
    AddValue(general, "Durability", "durability", "WoWEditorItemDurability", 2, -159, 104, 103, 5,
        WholeNumber("durability", 65535, nil))
    AddValue(general, "Sell Price (copper)", "sellPrice", "WoWEditorItemSellPrice", 225, -159, 335, 98, 10,
        WholeNumber("sell price", 4294967295, 0))
    AddText(general, "GameFontNormal", "TOPLEFT", 2, -205, "Flavor Text")
    local flavor = AddEditableValue(general, "WoWEditorItemFlavor", 2, -227, 431, 46, 96, ItemText("flavor text", 96),
        function() return data and data.flavor end, function(value) data.flavor = value end)
    if flavor.input.SetMultiLine then flavor.input:SetMultiLine(true) end
    if flavor.input.SetMaxBytes then flavor.input:SetMaxBytes(96) end

    local stats = panels[2]
    AddText(stats, "GameFontNormal", "TOPLEFT", 2, -14, "Armor")
    local armorText = AddText(stats, "GameFontNormalLarge", "TOPLEFT", 104, -13)
    local addStat = AddButton(stats, "WoWEditorItemAddStat", 2, -221, 104, "Add Stat")

    local function SetAttribute(attribute, amount)
        data.attributes[attribute] = amount
        Notify()
    end

    for index = 1, #attributeNames do
        local row = { frame = CreateFrame("Frame", nil, stats) }
        row.frame:SetPoint("TOPLEFT", 0, -43 - (index - 1) * 33)
        row.frame:SetPoint("TOPRIGHT", 0, -43 - (index - 1) * 33)
        row.frame:SetHeight(29)
        row.type = AddDropdown(row.frame, "WoWEditorItemStatType" .. index, 2, -2, 164)
        row.name = AddText(row.frame, "GameFontNormal", "TOPLEFT", 2, -7)
        AddEditableValue(row.frame, "WoWEditorItemStatValue" .. index, 185, -2, 105, 24, 10,
            WholeNumber("stat amount", 2147483647, nil, 1),
            function() return row.attribute and data.attributes[row.attribute] end,
            function(amount) data.attributes[row.attribute] = amount end)
        row.remove = AddButton(row.frame, "WoWEditorItemRemoveStat" .. index, 308, -2, 84, "Remove")
        row.type:SetupMenu(function(_, menu)
            if not data or not data.attributes or not row.attribute then return end
            local function Selected(attribute) return row.attribute == attribute end
            local function Choose(attribute)
                if not Editable() or not inspector:FinishEditing() or Selected(attribute) or data.attributes[attribute] > 0 then return end
                data.attributes[attribute], data.attributes[row.attribute] = data.attributes[row.attribute], 0
                Notify()
            end
            for attribute, label in ipairs(attributeNames) do
                if row.attribute == attribute or data.attributes[attribute] == 0 then
                    menu:CreateRadio(label, Selected, Choose, attribute)
                end
            end
        end)
        row.remove:SetScript("OnClick", function()
            if Editable() and inspector:FinishEditing() then SetAttribute(row.attribute, 0) end
        end)
        statRows[index] = row
    end
    addStat:SetScript("OnClick", function()
        if not Editable() or not inspector:FinishEditing() then return end
        for index = 1, #attributeNames do
            if data.attributes[index] == 0 then
                SetAttribute(index, 1)
                return
            end
        end
    end)

    local appearance = panels[3]
    local artwork = appearance:CreateTexture("WoWEditorItemInventoryIcon", "ARTWORK")
    artwork:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    local edge = appearance:CreateTexture(nil, "OVERLAY")
    edge:SetPoint("CENTER", artwork, "CENTER", 0, 0)
    edge:SetTexture("Interface\\Buttons\\UI-Quickslot2")
    local inventoryTitle = AddText(appearance, "GameFontNormal", "TOPLEFT", 46, -14, "Inventory Icon", "WoWEditorItemInventoryIconLabel")
    local equipmentTitle = AddText(appearance, "GameFontNormal", "TOPLEFT", 8, -43, "Equipment Appearance", "WoWEditorItemEquipmentAppearanceLabel")
    local manual = CreateFrame("Frame", nil, appearance)
    manual:SetAllPoints(appearance)
    local donor = AddValue(manual, "Donor Item ID", "donor", "WoWEditorItemDonor", 79, -17, 184, 101, 10,
        WholeNumber("donor item ID", 4294967295, 0))
    local useSelected = AddButton(manual, "WoWEditorItemUseSelected", 301, -17, 128, "Use Selected")
    useSelected:SetScript("OnClick", function()
        if Editable() and inspector:FinishEditing() then onAppearance() end
    end)
    local donorStatus = AddText(appearance, "GameFontNormalSmall", "TOPLEFT", 79, -46, nil, "WoWEditorItemEquipmentAppearanceName")
    donorStatus:SetJustifyH("LEFT")
    donorStatus:SetWordWrap(true)
    local iconBrowse = AddButton(appearance, "WoWEditorItemBrowseIcons", 301, -8, 128, "Browse…")
    local iconHost = CreateFrame("Frame", "WoWEditorItemIconBrowserParent", appearance, "InsetFrameTemplate")
    iconHost:SetPoint("TOPLEFT", 3, -80)
    iconHost:SetPoint("TOPRIGHT", -3, -80)
    iconHost:SetHeight(226)
    iconBrowse:SetScript("OnClick", function()
        if independentAppearance and Editable() and onBrowseIcons and inspector:FinishEditing() then onBrowseIcons() end
    end)
    local donorBrowser = CreateDonorBrowser(appearance, function()
        return not not donorBrowserAvailable and Editable()
    end, onBrowse, onChooseDonor, function() return inspector:FinishEditing() end, function() return iconOpen end)

    local function DrawIcon()
        local icon = previewIcon
        if independentAppearance and mode == "draft" and data.icon and data.icon ~= 0 then icon = data.icon end
        local file = icon and icon ~= 0 and icon ~= "" and icon or "Interface\\Icons\\INV_Misc_QuestionMark"
        if displayedArtwork ~= file then
            artwork:SetTexture(file)
            displayedArtwork = file
        end
    end

    local function LayoutAppearance()
        artwork:ClearAllPoints()
        donorStatus:ClearAllPoints()
        if independentAppearance then
            artwork:SetPoint("TOPLEFT", 9, -7)
            artwork:SetSize(27, 27)
            edge:SetSize(34, 34)
            donorStatus:SetPoint("TOPLEFT", 8, -59)
            donorStatus:SetWidth(280)
        else
            artwork:SetPoint("TOPLEFT", 6, -15)
            artwork:SetSize(48, 48)
            edge:SetSize(59, 59)
            donorStatus:SetPoint("TOPLEFT", 79, -46)
            donorStatus:SetWidth(213)
        end
    end

    local function DrawAppearance()
        local editing = mode == "draft"
        local canChooseIcon = independentAppearance and Editable() and type(onBrowseIcons) == "function"
        manual:SetShown(not independentAppearance)
        donor.input:SetEnabled(not independentAppearance and Editable())
        useSelected:SetShown(editing and not independentAppearance)
        useSelected:SetEnabled(not independentAppearance and Editable())
        inventoryTitle:SetShown(independentAppearance)
        equipmentTitle:SetShown(independentAppearance)
        donorStatus:SetShown(editing or (independentAppearance and mode == "item"))
        iconBrowse:SetShown(canChooseIcon)
        iconBrowse:SetText(iconOpen and "Close" or "Browse…")
        iconHost:SetShown(canChooseIcon and iconOpen)
        donorBrowser:Draw()
        DrawIcon()
    end
    LayoutAppearance()

    renderError = function()
        for _, field in ipairs(inputs) do
            if field.error then
                errorText:SetText(field.error)
                return
            end
        end
        errorText:SetText("")
    end

    render = function()
        local editing = mode == "draft"
        local allowed = Editable()
        tabs:SetShown(mode ~= nil)
        empty:SetShown(mode == nil)
        local attributes = data and data.attributes or {}
        local shown = 0
        for attribute = 1, #attributeNames do
            if (attributes[attribute] or 0) > 0 then
                shown = shown + 1
                statRows[shown].attribute = attribute
            end
        end
        for index = shown + 1, #statRows do statRows[index].attribute = nil end
        for _, field in ipairs(inputs) do
            local value = field.read()
            field.input:SetShown(editing)
            field.input:SetEnabled(allowed)
            field.value:SetShown(not editing)
            local text = value == nil and "" or tostring(value)
            if not field.dirty and field.input:GetText() ~= text then field.input:SetText(text) end
            field.value:SetText(PlainText(value))
        end
        for _, choice in ipairs(dropdowns) do
            choice.dropdown:SetShown(editing)
            choice.dropdown:SetEnabled(allowed)
            choice.value:SetShown(not editing)
            if data and not editing then
                local value = data[choice.key]
                local text
                if choice.display then text = choice.display(value)
                else text = ChoiceLabel(choice.choices, value) end
                choice.value:SetText(PlainText(text))
            end
            if editing then choice.dropdown:GenerateMenu() end
        end
        for index, row in ipairs(statRows) do
            local visible = index <= shown
            row.frame:SetShown(visible)
            row.type:SetShown(editing)
            row.type:SetEnabled(allowed)
            row.name:SetShown(not editing)
            row.remove:SetShown(editing)
            row.remove:SetEnabled(allowed)
            if visible then
                if editing then row.type:GenerateMenu()
                else row.name:SetText(attributeNames[row.attribute]) end
            end
        end
        addStat:SetShown(editing)
        addStat:SetEnabled(allowed and shown < #attributeNames)
        DrawAppearance()
        renderError()
    end

    function inspector:FinishEditing()
        if mode ~= "draft" then return true end
        local valid = true
        for _, field in ipairs(inputs) do
            if PendingValue(field) then field.input:ClearFocus()
            else valid = false end
        end
        return valid
    end

    function inspector:SetPreview(newArmor, newIcon)
        previewIcon = newIcon
        armorText:SetText(PlainText(newArmor))
        DrawIcon()
    end

    function inspector:SetDonorBrowser(state)
        donorBrowser:Set(state)
    end

    function inspector:SetDonorBrowsingAvailable(value)
        donorBrowserAvailable = value
        donorBrowser:Draw()
    end

    function inspector:SetDonorStatus(message)
        donorStatus:SetText(message or "")
    end

    function inspector:GetIconBrowserParent()
        return iconHost
    end

    function inspector:SetIconBrowserOpen(value)
        iconOpen = independentAppearance and not not value
        DrawAppearance()
    end

    function inspector:SetIndependentAppearanceAvailable(value)
        value = not not value
        if independentAppearance == value then return end
        independentAppearance = value
        iconOpen = false
        if value then
            donor.dirty, donor.error = nil, nil
            donor.input:ClearFocus()
        end
        LayoutAppearance()
        render()
    end

    function inspector:SetDraftDonor(id)
        if mode ~= "draft" or type(id) ~= "number" or id % 1 ~= 0 or id < 0 or id > 4294967295 then return false end
        data.donor = id
        if not donor.dirty and donor.input:GetText() ~= tostring(id) then donor.input:SetText(tostring(id)) end
        return true
    end

    function inspector:SetDraftIcon(id)
        if mode ~= "draft" or type(id) ~= "number" or id % 1 ~= 0 or id < 0 or id > 4294967295 then return false end
        data.icon = id
        DrawIcon()
        return true
    end

    local function Show(modeName, record)
        for _, field in ipairs(inputs) do
            field.dirty, field.error = nil, nil
            field.input:ClearFocus()
        end
        for _, row in ipairs(statRows) do row.attribute = nil end
        mode, data = modeName, record
        iconOpen = false
        inspector:SetDonorBrowser(nil)
        inspector:SetDonorStatus(nil)
        inspector:SetPreview(record and record.armor, record and record.icon)
        render()
    end

    function inspector:ShowDraft(draft)
        Show("draft", CloneDraft(draft))
    end

    function inspector:ShowItem(detail)
        Show("item", detail)
    end

    function inspector:Clear()
        Show(nil, nil)
    end

    function inspector:SetLocked(value)
        if locked == value then return end
        locked = value
        render()
    end

    inspector:Clear()
    return inspector
end
