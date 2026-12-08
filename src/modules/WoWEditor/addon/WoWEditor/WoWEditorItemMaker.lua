local _, editor = ...

local draftFields = { "name", "flavor", "donor", "quality", "subclass", "slot", "itemLevel",
    "requiredLevel", "binding", "durability", "sellPrice", "icon" }
local attributes = { "Strength", "Agility", "Stamina", "Intellect", "Spirit" }
local armorTypes = { "Cloth", "Leather", "Mail", "Plate" }
local slots = { [1] = "Head", [3] = "Shoulders", [5] = "Chest", [6] = "Waist", [7] = "Legs",
    [8] = "Feet", [9] = "Wrists", [10] = "Hands", [16] = "Back", [20] = "Robe" }
local qualityColors = { [0] = { .62, .62, .62 }, { 1, 1, 1 }, { .12, 1, 0 },
    { 0, .44, .87 }, { .64, .21, .93 } }
local errors = {
    BUSY = "Another item is being published. Click Retry Publish in a moment.",
    DATABASE_ERROR = "The server could not verify publication. Retry with the same draft.",
    FORBIDDEN = "Item Maker requires GM and Add Item permissions.",
    GRANT_FAILED = "The server could not add the item to your inventory.",
    GRANT_LIMIT = "Too many recent inventory requests. Please try again later.",
    INVENTORY_FULL = "Make room in your inventory and try again.",
    INVALID_APPEARANCE = "Choose an appearance donor with the same armor type and equipment slot.",
    INVALID_ARMOR = "No native armor value is available for these settings.",
    INVALID_FLAVOR = "Enter up to 96 bytes of flavor text without control characters or a vertical bar.",
    INVALID_ICON = "Choose an available inventory icon from Browse.",
    INVALID_ITEM_DRAFT = "Check the item fields and try again.",
    INVALID_ITEM_LEVEL = "Choose an item level supported by ForeverCore.",
    INVALID_NAME = "Enter an item name up to 64 bytes without control characters or a vertical bar.",
    ITEM_MAKER_UNAVAILABLE = "Item Maker is unavailable on this realm.",
    ITEM_NOT_READY = "The item is still loading. Try again shortly.",
    NOT_CUSTOM_ITEM = "Only published Custom items can be added here.",
    PUBLICATION_INCOMPLETE = "The item may already be saved. Restart worldserver, then click Retry Publish.",
    RATE_LIMITED = "The server is busy. Please try again in a moment.",
    REQUEST_CONFLICT = "This publication key already belongs to a different draft.",
    UNREPRESENTABLE_STAT = "One of these attributes cannot be represented by native item data at this item level.",
}

local function ErrorText(code, fallback)
    return errors[code] or fallback
end

local function CopyDraft(source)
    local draft = { attributes = {} }
    for _, key in ipairs(draftFields) do draft[key] = source[key] end
    for index = 1, #attributes do draft.attributes[index] = source.attributes[index] or 0 end
    return draft
end

local function Numbers(draft)
    local values = { draft.donor, draft.quality, draft.subclass, draft.slot, draft.itemLevel, draft.requiredLevel,
        draft.binding, draft.durability == nil and "-" or draft.durability, draft.sellPrice,
        unpack(draft.attributes) }
    if draft.icon and draft.icon > 0 then values[#values + 1] = draft.icon end
    return values
end

local function AddKey(key, values)
    local fields = { key }
    for _, value in ipairs(values) do fields[#fields + 1] = value end
    return fields
end

local function Fields(text)
    local result = {}
    for field in ((text or "") .. "|"):gmatch("(.-)|") do result[#result + 1] = field end
    return result
end

local function UInt(value)
    return type(value) == "string" and value:match("^%d+$") and tonumber(value)
end

local function PositiveID(value)
    local id = UInt(value)
    if id and id > 0 and id <= 4294967295 then return id end
end

local function ReadDonorRow(row)
    local id, icon, encoded = row:match("^(%d+),(%d+),([^,]*)$")
    id, icon = PositiveID(id), PositiveID(icon)
    local name = encoded and editor.DecodeItemCatalogName(encoded)
    if id and icon and name then return { id = id, icon = icon, name = name ~= "" and name or tostring(id) } end
end

local function ReadDonorPage(value, offset, revision, candidate)
    local fields = Fields(value)
    local nextOffset, receivedRevision = UInt(fields[1]), PositiveID(fields[2])
    if #fields < 3 or #fields > 15 or not nextOffset or nextOffset > 4294967295 or not receivedRevision
        or (revision ~= 0 and receivedRevision ~= revision) or (nextOffset ~= 0 and nextOffset ~= offset + #fields - 3) then return end
    local matched
    if fields[3] ~= "-" then
        matched = ReadDonorRow(fields[3])
        if not matched or matched.id ~= candidate then return end
    end
    local rows, seen = {}, {}
    for index = 4, #fields do
        local row = ReadDonorRow(fields[index])
        if not row or seen[row.id] then return end
        seen[row.id] = true
        rows[#rows + 1] = row
    end
    if nextOffset ~= 0 and #rows == 0 then return end
    return { nextOffset = nextOffset, revision = receivedRevision, matched = matched, rows = rows }
end

local function Encode(text)
    if text == "" then return "-" end
    return (text:gsub(".", function(byte) return ("%02X"):format(byte:byte()) end))
end

local function Decode(text)
    if text == "-" then return "" end
    if type(text) ~= "string" or #text > 192 or #text % 2 ~= 0 or text:find("[^a-fA-F0-9]") then return end
    return (text:gsub("..", function(byte) return string.char(tonumber(byte, 16)) end))
end

local function Plain(text)
    return (text:gsub("|", "||"))
end

local function NameForDraft(name)
    name = name:gsub("[%c|]", "")
    local finish = math.min(#name, 64)
    while name:byte(finish + 1) and name:byte(finish + 1) >= 128 and name:byte(finish + 1) < 192 do
        finish = finish - 1
    end
    return name:sub(1, finish)
end

local function ReadDetail(row, value)
    local fields = Fields(value)
    if #fields ~= 18 or PositiveID(fields[1]) ~= row.id then return end
    local detail = { id = row.id, name = row.name, library = row.library, attributes = {} }
    local keys = { "donor", "quality", "subclass", "slot", "itemLevel", "requiredLevel", "binding",
        "durability", "sellPrice", "armor", "icon" }
    for index, key in ipairs(keys) do detail[key] = UInt(fields[index + 1]) end
    detail.supported = fields[13] == "1"
    for index = 1, #attributes do detail.attributes[index] = UInt(fields[index + 13]) end
    return detail
end

local function StorageKey()
    local realm = GetRealmName and GetRealmName() or ""
    local player = UnitGUID and UnitGUID("player") or UnitName and UnitName("player") or ""
    return realm .. ":" .. player
end

local tokenSequence = 0
local function Token()
    -- Distinguish reloads as well as successive requests in the current Lua session.
    tokenSequence = tokenSequence + 1
    local now = GetServerTime and GetServerTime() or time and time() or 0
    local high = (now + math.random(0, 16777215) * 256) % 4294967296
    local low = (math.floor(GetTime() * 1000) + tokenSequence
        + math.random(0, 16777215) * 256 + math.random(0, 255)) % 4294967296
    return ("%08x%08x"):format(high, low)
end

local function Button(parent, name, label, width, x, y)
    local button = CreateFrame("Button", "WoWEditorItem" .. name, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 23)
    button:SetPoint("BOTTOMLEFT", x, y)
    button:SetText(label)
    return button
end

function editor.CreateItemMaker(parent, request, notice, donorBrowserAvailable, independentAppearanceAvailable)
    donorBrowserAvailable = not not donorBrowserAvailable
    independentAppearanceAvailable = not not independentAppearanceAvailable
    local left = CreateFrame("Frame", nil, parent)
    left:SetPoint("TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", 0, 35)
    left:SetWidth(303)
    local right = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
    right:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
    right:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    local paper = right:CreateTexture(nil, "BACKGROUND")
    paper:SetAllPoints()
    if C_Texture and C_Texture.GetAtlasExists and C_Texture.GetAtlasExists("QuestBG-Parchment") then
        paper:SetAtlas("QuestBG-Parchment", false)
    else
        paper:SetColorTexture(.78, .65, .45, 1)
    end
    local content = CreateFrame("Frame", nil, right)
    content:SetPoint("TOPLEFT", 0, 0)
    content:SetPoint("BOTTOMRIGHT", 0, 43)
    local footer = right:CreateTexture(nil, "ARTWORK")
    footer:SetHeight(1)
    footer:SetPoint("BOTTOMLEFT", 14, 39)
    footer:SetPoint("BOTTOMRIGHT", -14, 39)
    footer:SetColorTexture(.42, .26, .12, .42)

    local new = Button(parent, "New", "New Item", 133, 5, 6)
    local clone = Button(parent, "Clone", "Use as Template", 153, 145, 6)
    local preview = Button(right, "Preview", "Preview Tooltip", 114, 8, 8)
    local publish = Button(right, "Publish", "Publish", 111, 124, 8)
    local cancel = Button(right, "Cancel", "Cancel", 93, 237, 8)
    local grant = Button(right, "Grant", "Add to Inventory", 133, 332, 8)

    local tooltip = CreateFrame("GameTooltip", "WoWEditorItemDraftTooltip", UIParent, "GameTooltipTemplate")
    tooltip:Hide()
    local maker = {}
    local active, inFlight, pinned, hovering = false, false, false, false
    local draft, selected, detail, detailStep, job, browser, inspector, iconBrowser
    local previewAt, previewRevision, armor, icon, durability = nil, 0
    local donorCheck, donorChoice, donorFirstPage, donorPicker
    local iconBrowserOpen, rejectedIcon = false, nil
    local noDonors = "No compatible appearance is available for this armor type and slot."
    local needIconSupport = "Reconnect to a server with independent inventory icons to publish this draft."
    local statusAt, grantKey
    local awaitingNative = {}
    local unconfirmedGrants = {}
    local details = {}
    local timerPending = false

    WoWEditorItemPublication = type(WoWEditorItemPublication) == "table" and WoWEditorItemPublication or {}
    local storageKey = StorageKey()
    local saved = WoWEditorItemPublication[storageKey]

    local function Schedule(delay)
        if timerPending then return end
        timerPending = true
        C_Timer.After(delay or .15, function()
            timerPending = false
            maker:Pump()
        end)
    end

    local function HideTooltip()
        tooltip:Hide()
        if GameTooltip:IsOwned(preview) then GameTooltip:Hide() end
    end

    local function RequestNative(id)
        if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
    end

    local function NativeInfo(id)
        local itemInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
        if itemInfo then return itemInfo(id) end
    end

    local function NativeReady(id)
        if not awaitingNative[id] then return true end
        local _, link = NativeInfo(id)
        if link then awaitingNative[id] = nil end
        return link ~= nil
    end

    local function RenderTooltip()
        if not active or not (hovering or pinned) then return end
        if draft then
            if GameTooltip:IsOwned(preview) then GameTooltip:Hide() end
            tooltip:SetOwner(preview, "ANCHOR_RIGHT")
            local color = qualityColors[draft.quality] or qualityColors[1]
            tooltip:AddLine(Plain(draft.name:find("%S") and draft.name or "New Armor"), unpack(color))
            tooltip:AddLine("Draft Preview", 1, .82, 0)
            tooltip:AddLine("Item Level " .. draft.itemLevel, 1, .82, 0)
            if draft.binding == 1 then tooltip:AddLine("Binds when picked up", 1, 1, 1) end
            if draft.binding == 2 then tooltip:AddLine("Binds when equipped", 1, 1, 1) end
            tooltip:AddDoubleLine(slots[draft.slot] or "", armorTypes[draft.subclass] or "", 1, 1, 1, 1, 1, 1)
            tooltip:AddLine(armor and (armor .. " Armor") or "Armor calculated by the server", 1, 1, 1)
            for index, name in ipairs(attributes) do
                if draft.attributes[index] > 0 then tooltip:AddLine("+" .. draft.attributes[index] .. " " .. name, 1, 1, 1) end
            end
            local max = draft.durability == nil and durability or draft.durability
            if max and max > 0 then tooltip:AddLine(("Durability %d / %d"):format(max, max), 1, 1, 1) end
            if draft.requiredLevel > 0 then tooltip:AddLine("Requires Level " .. draft.requiredLevel, 1, 1, 1) end
            if draft.flavor ~= "" then tooltip:AddLine('"' .. Plain(draft.flavor) .. '"', 1, .82, 0, true) end
            if draft.sellPrice > 0 then
                local price = GetCoinTextureString and GetCoinTextureString(draft.sellPrice) or (draft.sellPrice .. " copper")
                tooltip:AddLine("Sell Price: " .. price, 1, 1, 1)
            end
            tooltip:Show()
        elseif selected then
            tooltip:Hide()
            local name, link = NativeInfo(selected.id)
            GameTooltip:SetOwner(preview, "ANCHOR_RIGHT")
            if link then GameTooltip:SetHyperlink(link)
            else
                GameTooltip:AddLine(name or Plain(selected.name), 1, 1, 1)
                GameTooltip:AddLine("Waiting for native item data", 1, .82, 0)
            end
            GameTooltip:Show()
        end
    end

    local function CanUseDraftIcon()
        return not draft.icon or draft.icon == 0 or (independentAppearanceAvailable and rejectedIcon ~= draft.icon)
    end

    local function UpdateControls()
        local editing = not not draft
        local published = not editing and selected and selected.library == "CUSTOM" and detail
        new:SetEnabled(not editing and not job)
        clone:SetEnabled(not editing and not job and not not (detail and detail.supported and detail.flavor ~= nil))
        preview:SetEnabled(editing or selected ~= nil)
        publish:SetText(job and (job.stage == "retry" and "Retry Publish" or "Publishing…") or "Publish")
        publish:SetEnabled(editing and ((job and job.stage == "retry")
            or (not job and (not donorBrowserAvailable or donorChoice ~= nil) and CanUseDraftIcon())) or false)
        cancel:SetEnabled(editing and not job)
        grant:SetEnabled(not not published and not grantKey and not job and NativeReady(detail.id))
        inspector:SetLocked(job ~= nil)
    end

    local function ShowItem()
        if detail then
            inspector:ShowItem(detail)
            if independentAppearanceAvailable and detail.donor and detail.donor > 0 then
                inspector:SetDonorStatus(Plain(detail.name))
            end
        else
            inspector:Clear()
        end
    end

    local function Select(item)
        if selected == item then return end
        selected = item
        detail = selected and details[selected.id]
        detailStep = nil
        if selected and not detail then detailStep = "detail" end
        if not draft then
            pinned, hovering = false, false
            HideTooltip()
            ShowItem()
        end
        UpdateControls()
    end

    local function RefreshDraftPreview()
        previewRevision = previewRevision + 1
        armor, icon, durability = nil, draft.icon or (donorChoice and donorChoice.icon), nil
        previewAt = CanUseDraftIcon() and (not donorBrowserAvailable or donorChoice) and GetTime() + .22 or nil
        inspector:SetPreview(armor, icon)
        RenderTooltip()
        UpdateControls()
        Schedule(.22)
    end

    local function SetDraftIcon(id)
        draft.icon, rejectedIcon = id, nil
        inspector:SetDraftIcon(id)
        if iconBrowser then iconBrowser:SetSelection(id) end
    end

    local function ShowIconBrowser(show)
        iconBrowserOpen = show
        inspector:SetIconBrowserOpen(show)
        iconBrowser:SetActive(active and show)
        if show then iconBrowser:SetSelection(draft.icon) end
    end

    local function ShowDonorPage(page, offset, history, message)
        if page then
            donorPicker = { rows = page.rows, revision = page.revision, offset = offset, nextOffset = page.nextOffset,
                history = history, previousOffset = history[#history], selectedId = draft.donor,
                message = #page.rows == 0 and noDonors or nil }
        elseif message then
            donorPicker = { offset = offset, history = history, message = message }
        else
            donorPicker = nil
        end
        inspector:SetDonorBrowser(donorPicker)
    end

    local function QueueDonorCheck(automatic)
        donorChoice, donorFirstPage = nil, nil
        donorCheck = { candidate = draft.donor, automatic = automatic }
        local message = automatic and "Finding a compatible appearance…" or "Checking the donor item…"
        if donorPicker then
            donorPicker = { offset = 0, history = {}, loading = true }
            inspector:SetDonorBrowser(donorPicker)
        end
        inspector:SetDonorStatus(message)
        notice(message)
    end

    local function Change(nextDraft)
        local shapeChanged = not draft or draft.subclass ~= nextDraft.subclass or draft.slot ~= nextDraft.slot
        local donorChanged = not draft or draft.donor ~= nextDraft.donor
        draft = CopyDraft(nextDraft)
        if donorBrowserAvailable and (shapeChanged or donorChanged) then QueueDonorCheck(shapeChanged or draft.donor == 0) end
        RefreshDraftPreview()
    end

    local function UseDonor(row)
        if not inspector:SetDraftDonor(row.id) then return false end
        draft.donor, donorChoice = row.id, row
        -- A new draft borrows its first icon once. Later donor changes affect only equipment.
        if independentAppearanceAvailable and (not draft.icon or draft.icon == 0) then SetDraftIcon(row.icon) end
        inspector:SetDonorStatus(Plain(row.name))
        notice("")
        RefreshDraftPreview()
        return true
    end

    inspector = editor.CreateItemInspector(content, Change, function()
        if not draft or job then return end
        if not selected then
            notice("Select a compatible item in the browser first.")
            return
        end
        local updated = CopyDraft(draft)
        updated.donor = selected.id
        if not donorBrowserAvailable then
            inspector:ShowDraft(updated)
            Change(updated)
        elseif inspector:SetDraftDonor(updated.donor) then
            Change(updated)
            if not donorChoice and not donorCheck then QueueDonorCheck(false); Schedule() end
        end
    end, function(offset)
        if not draft or job or not donorBrowserAvailable then return end
        if iconBrowserOpen then ShowIconBrowser(false) end
        if offset == nil and donorPicker then
            ShowDonorPage()
            return
        end
        if offset == nil and donorFirstPage then
            ShowDonorPage(donorFirstPage, 0, {})
            return
        end
        local current = donorPicker
        local history = current and { unpack(current.history) } or {}
        if offset ~= nil then
            if not current or current.loading then return end
            if offset == current.previousOffset then table.remove(history)
            elseif offset ~= 0 and offset == current.nextOffset then history[#history + 1] = current.offset
            else return end
        end
        donorPicker = { offset = offset or 0, revision = current and current.revision or 0, history = history, loading = true }
        inspector:SetDonorBrowser(donorPicker)
        Schedule()
    end, function(id)
        if not draft or job or not donorPicker or donorPicker.loading then return end
        for _, row in ipairs(donorPicker.rows or {}) do
            if row.id == id and UseDonor(row) then
                ShowDonorPage()
                return
            end
        end
    end, donorBrowserAvailable, function()
        if not draft or job or not independentAppearanceAvailable then return end
        if donorPicker then ShowDonorPage() end
        ShowIconBrowser(not iconBrowserOpen)
        Schedule()
    end, independentAppearanceAvailable)

    local function Send(operation, args, onReply)
        if not active or inFlight then return false end
        inFlight = true
        local accepted = request(operation, args, function(result, value)
            inFlight = false
            onReply(result, value)
        end)
        if not accepted then inFlight = false end
        return accepted
    end

    local function RequestBrowser(operation, args, onReply)
        if (job and job.stage ~= "retry") or (detailStep and not draft)
            or (not job and (donorCheck or (donorPicker and donorPicker.loading)))
            or (previewAt and previewAt <= GetTime()) then return false end
        return Send(operation, args, onReply)
    end
    browser = editor.CreateItemBrowser(left, RequestBrowser, Select)
    iconBrowser = editor.CreateItemIconBrowser(inspector:GetIconBrowserParent(), RequestBrowser, function(choice)
        if not draft or job or not iconBrowserOpen or not independentAppearanceAvailable then return end
        SetDraftIcon(choice.id)
        ShowIconBrowser(false)
        notice("")
        RefreshDraftPreview()
    end)

    local function StartDraft(source)
        pinned, hovering = false, false
        HideTooltip()
        ShowIconBrowser(false)
        rejectedIcon = nil
        notice("")
        inspector:ShowDraft(source)
        Change(source)
    end

    local function EndDraft()
        draft, previewAt = nil, nil
        ShowIconBrowser(false)
        rejectedIcon = nil
        donorCheck, donorChoice, donorFirstPage = nil, nil, nil
        if donorBrowserAvailable then
            ShowDonorPage()
            inspector:SetDonorStatus("")
        end
        previewRevision = previewRevision + 1
        pinned, hovering = false, false
        HideTooltip()
        ShowItem()
        UpdateControls()
    end

    local function Complete(id)
        local name = job.draft.name
        awaitingNative[id] = true
        job, statusAt = nil, nil
        WoWEditorItemPublication[storageKey] = nil
        EndDraft()
        RequestNative(id)
        notice(("Published %s (%d)."):format(Plain(name), id))
        browser:ShowItem(id)
    end

    local function Retry(message)
        job.stage = "retry"
        notice(message)
        UpdateControls()
    end

    local function PublicationReply(stage, result, value)
        local id = result == "OK" and PositiveID(value)
        if id and (stage == "publish" or stage == "status") then
            Complete(id)
            return
        end
        if stage == "status" then
            if value == "PENDING" and result ~= "LOCAL" then
                statusAt = GetTime() + .55
                Schedule(.55)
            elseif value == "NO_PUBLICATION" and not job.replayed then
                job.replayed, job.stage = true, "name"
            else
                Retry(ErrorText(value, "Could not confirm publication. Click Retry Publish to check the same draft."))
            end
        elseif (stage == "name" or stage == "flavor") and result == "OK" and value == job.key then
            job.stage = stage == "name" and "flavor" or "publish"
        elseif (stage == "publish" and value == "PENDING") or result == "LOCAL" or value == "ITEM_TEXT_REQUIRED" then
            job.stage, statusAt = "status", GetTime() + .55
            Schedule(.55)
        elseif value == "DATABASE_ERROR" or value == "PUBLICATION_INCOMPLETE" or value == "BUSY"
            or value == "RATE_LIMITED" or value == "PENDING" then
            Retry(ErrorText(value, "Publication is still pending. Click Retry Publish to check the same draft."))
        else
            -- The server rejected the submitted payload before committing this draft.
            job, statusAt = nil, nil
            WoWEditorItemPublication[storageKey] = nil
            if value == "INVALID_ICON" then rejectedIcon = draft.icon end
            notice(ErrorText(value, "The server rejected this draft. Check the fields and try again."))
            UpdateControls()
        end
    end

    local function PumpPublication()
        local stage = job.stage
        local key = job.key
        if stage == "retry" then return end
        if stage ~= "status" and not independentAppearanceAvailable and (job.draft.icon or 0) > 0 then
            Retry(needIconSupport)
            return true
        end
        local operation, args
        if stage == "status" then
            local wait = (statusAt or 0) - GetTime()
            if wait > 0 then Schedule(wait); return end
            operation, args = "ITEM_PUBLISH_STATUS", { key }
        elseif stage == "publish" then
            operation, args = "ITEM_PUBLISH", AddKey(key, Numbers(job.draft))
        else
            local name = stage == "name"
            operation, args = "ITEM_TEXT", { key, name and "N" or "F", Encode(name and job.draft.name or job.draft.flavor) }
        end
        return Send(operation, args, function(result, value)
            if job and job.key == key then PublicationReply(stage, result, value) end
        end)
    end

    local function PumpDonors()
        local check, picker = donorCheck, donorPicker
        local offset = check and 0 or picker.offset
        local revision = check and 0 or picker.revision
        local candidate = check and check.candidate or 0
        local args = { draft.subclass, draft.slot, offset, revision, candidate }
        return Send("ITEM_DONORS", args, function(result, value)
            -- A newer filter, manual ID, or picker action owns the current UI.
            if check then
                if donorCheck ~= check then return end
                donorCheck = nil
            elseif donorPicker ~= picker then
                return
            end

            local page = result == "OK" and ReadDonorPage(value, offset, revision, candidate)
            if page then
                if offset == 0 then donorFirstPage = page end
                if check then
                    local row = page.matched or (check.automatic and page.rows[1])
                    if not row or not UseDonor(row) then
                        local message = #page.rows == 0 and noDonors or errors.INVALID_APPEARANCE
                        inspector:SetDonorStatus(message)
                        notice(message)
                        UpdateControls()
                    end
                end
                if donorPicker then ShowDonorPage(page, offset, check and {} or picker.history) end
            elseif not check and value == "CATALOG_CHANGED" and revision ~= 0 then
                donorFirstPage = nil
                donorPicker = { offset = 0, revision = 0, history = {}, loading = true }
                inspector:SetDonorBrowser(donorPicker)
            else
                local message = ErrorText(value, "Could not load compatible appearances. Open Browse to retry.")
                if check then inspector:SetDonorStatus(message) end
                if donorPicker then ShowDonorPage(nil, offset, {}, message) end
                notice(message)
            end
        end)
    end

    function maker:Pump()
        if not active or inFlight then return end
        if job and job.stage ~= "retry" then
            if not PumpPublication() then Schedule() end
            return
        end
        if draft and not job and (donorCheck or (donorPicker and donorPicker.loading)) then
            if not PumpDonors() then Schedule() end
            return
        end
        if detailStep and not draft and selected then
            local row, step = selected, detailStep
            if not Send(step == "detail" and "ITEM_DETAIL" or "ITEM_DETAIL_TEXT", { row.id }, function(result, value)
                if selected ~= row then return end
                detailStep = nil
                if result ~= "OK" then
                    notice(ErrorText(value, "Could not read the selected item."))
                elseif step == "detail" then
                    detail = ReadDetail(row, value)
                    if detail then
                        detailStep = "text"
                        ShowItem()
                        RequestNative(row.id)
                    else
                        notice("The server returned an invalid item detail.")
                    end
                else
                    detail.flavor = Decode(value)
                    if detail.flavor ~= nil then
                        -- Keep the last detail for each library; the browser owns the wider row cache.
                        for id, record in pairs(details) do
                            if record.library == detail.library then details[id] = nil end
                        end
                        details[row.id] = detail
                        ShowItem()
                    else
                        notice("The server returned invalid flavor text.")
                    end
                end
                UpdateControls()
            end) then Schedule() end
            return
        end
        if previewAt and draft then
            local delay = previewAt - GetTime()
            if delay > 0 then
                Schedule(delay)
            else
                local revision = previewRevision
                if Send("ITEM_PREVIEW", Numbers(draft), function(result, value)
                    if revision ~= previewRevision or not draft then return end
                    if result == "OK" then
                        local fields = Fields(value)
                        armor, icon, durability = UInt(fields[1]), UInt(fields[2]), UInt(fields[3])
                        if not armor or #fields ~= 3 then notice("The server returned an invalid armor preview.")
                        else notice("") end
                        inspector:SetPreview(armor, icon)
                        RenderTooltip()
                    else
                        if donorBrowserAvailable and value == "INVALID_APPEARANCE" then
                            donorChoice = nil
                            inspector:SetDonorStatus(errors.INVALID_APPEARANCE)
                            inspector:SetPreview(nil, nil)
                            UpdateControls()
                        elseif independentAppearanceAvailable and value == "INVALID_ICON" then
                            rejectedIcon = draft.icon
                            UpdateControls()
                        end
                        notice(ErrorText(value, "Could not calculate the native armor preview."))
                    end
                end) then previewAt = nil
                else Schedule() end
                return
            end
        end
        if iconBrowserOpen then iconBrowser:Pump() end
        if not inFlight then browser:Pump() end
    end

    function maker:FinishEditing()
        return inspector:FinishEditing()
    end

    function maker:SetDonorBrowsingAvailable(value)
        value = not not value
        if donorBrowserAvailable == value then return end
        donorBrowserAvailable = value
        donorCheck, donorChoice, donorFirstPage = nil, nil, nil
        ShowDonorPage()
        inspector:SetDonorBrowsingAvailable(value)
        inspector:SetDonorStatus("")
        if not draft then return end
        if value then QueueDonorCheck(true) else notice("") end
        RefreshDraftPreview()
    end

    function maker:SetIndependentAppearanceAvailable(value)
        value = not not value
        if independentAppearanceAvailable == value then return end
        independentAppearanceAvailable = value
        inspector:SetIndependentAppearanceAvailable(value)
        if not value and iconBrowserOpen then ShowIconBrowser(false) end
        if not draft then
            ShowItem()
            return
        end
        rejectedIcon = nil
        if value and donorChoice and (not draft.icon or draft.icon == 0) then SetDraftIcon(donorChoice.icon) end
        if not CanUseDraftIcon() then notice(needIconSupport) end
        RefreshDraftPreview()
    end

    function maker:SetActive(value)
        if active == value then return end
        active = value
        if not active then
            pinned, hovering = false, false
            HideTooltip()
        end
        browser:SetActive(active)
        iconBrowser:SetActive(active and iconBrowserOpen)
        if active then self:Pump() end
    end

    new:SetScript("OnClick", function()
        StartDraft({ name = "", flavor = "", donor = donorBrowserAvailable and 0 or 2312, quality = 2, subclass = 2, slot = 10, itemLevel = 13,
            requiredLevel = 10, binding = 2, sellPrice = 0, attributes = { 0, 0, 0, 0, 0 } })
    end)
    clone:SetScript("OnClick", function()
        if not detail or not detail.supported or detail.flavor == nil then return end
        local cloneDraft = CopyDraft(detail)
        cloneDraft.name = NameForDraft(cloneDraft.name)
        cloneDraft.flavor = cloneDraft.flavor:gsub("[%c|]", "")
        if not independentAppearanceAvailable then cloneDraft.icon = nil end
        StartDraft(cloneDraft)
    end)
    preview:SetScript("OnEnter", function()
        hovering = true
        if selected and not draft then RequestNative(selected.id) end
        RenderTooltip()
    end)
    preview:SetScript("OnLeave", function()
        hovering = false
        if not pinned then HideTooltip() end
    end)
    preview:SetScript("OnClick", function()
        if not inspector:FinishEditing() then return end
        pinned = not pinned
        if pinned or hovering then RenderTooltip() else HideTooltip() end
        if previewAt then previewAt = GetTime(); maker:Pump() end
    end)
    cancel:SetScript("OnClick", function()
        if job then return end
        EndDraft()
        notice("Draft discarded.")
    end)
    publish:SetScript("OnClick", function()
        if not draft or not inspector:FinishEditing() then return end
        if job then
            if job.stage ~= "retry" then return end
            job.stage, job.replayed, statusAt = "status", false, nil
        else
            if donorBrowserAvailable and not donorChoice then return end
            if not CanUseDraftIcon() then return end
            local snapshot = CopyDraft(draft)
            if not snapshot.name:find("%S") then notice(errors.INVALID_NAME); return end
            job = { key = Token(), draft = snapshot, stage = "name" }
            WoWEditorItemPublication[storageKey] = { key = job.key, draft = snapshot }
        end
        ShowIconBrowser(false)
        notice("Publishing item…")
        UpdateControls()
        maker:Pump()
    end)
    grant:SetScript("OnClick", function()
        if not detail or detail.library ~= "CUSTOM" or grantKey or not NativeReady(detail.id) then return end
        local id = detail.id
        local pending = unconfirmedGrants[id]
        if pending and pending.expires <= GetTime() then pending = nil end
        local key = pending and pending.key or Token()
        grantKey = key
        if not Send("ITEM_GRANT", { id, key }, function(result, value)
            grantKey = nil
            if result == "LOCAL" or (pending and value == "RATE_LIMITED") then
                unconfirmedGrants[id] = pending or { key = key, expires = GetTime() + 29 * 60 }
                notice("Check your bags. Clicking Add to Inventory again will retry the same request.")
            else
                unconfirmedGrants[id] = nil
                if result == "OK" then notice("Item added to inventory.")
                else notice(ErrorText(value, "Could not add this item to inventory.")) end
            end
            UpdateControls()
        end) then
            grantKey = nil
            notice("Wait for the current item request before adding to inventory.")
        end
        UpdateControls()
    end)

    parent:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    parent:HookScript("OnEvent", function(_, _, itemID)
        if selected and selected.id == itemID and not draft then
            RenderTooltip()
            UpdateControls()
        end
    end)

    if type(saved) == "table" and type(saved.key) == "string" and saved.key:match("^%x+$") and #saved.key == 16
        and type(saved.draft) == "table" and type(saved.draft.attributes) == "table" then
        StartDraft(CopyDraft(saved.draft))
        job = { key = saved.key, draft = CopyDraft(saved.draft), stage = "status" }
    end
    UpdateControls()
    return maker
end
