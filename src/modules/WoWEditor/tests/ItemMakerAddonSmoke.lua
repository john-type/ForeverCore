local addonDir, fixturesDir = ...
assert(addonDir and fixturesDir, "Pass the WoWEditor addon and test fixture directories.")
local ui = assert(loadfile(fixturesDir .. "/Phase2AddonSmoke.lua"))(addonDir, "item-fixture")

local function NewFixture(savedPublication, donorSupport, independentAppearanceSupport, continuousAppearanceSupport)
    ui.ResetClient()
    WoWEditorItemPublication = savedPublication
    local cachedItems = {}
    C_Item = {
        GetItemInfo = function(itemID)
            local name = cachedItems[itemID]
            if name then
                return name, "|Hitem:" .. itemID .. "|h[" .. name .. "]|h", 2, 13, 10,
                    "Armor", "Leather", 1, "INVTYPE_HANDS", 132939, 123, 4, 2, 2
            end
        end,
        RequestLoadItemDataByID = function() end,
    }
    local editor = {}
    for _, file in ipairs(ui.AddonFiles) do
        if file:match("^WoWEditorItem") then
            assert(loadfile(addonDir .. "/" .. file))("WoWEditor", editor)
        end
    end

    local parent = CreateFrame("Frame", nil, UIParent)
    parent:SetSize(788, 439)
    local requests, notices, inFlight = {}, {}
    local maker = editor.CreateItemMaker(parent, function(operation, arguments, onReply)
        if inFlight then return false end
        local sent = {}
        for index, argument in ipairs(arguments or {}) do sent[index] = tostring(argument) end
        assert(#("Q|1|00000000|" .. operation .. "|" .. table.concat(sent, "|")) <= 240)
        inFlight = { operation = operation, arguments = sent, reply = onReply }
        requests[#requests + 1] = inFlight
        return true
    end, function(message)
        notices[#notices + 1] = message
    end, donorSupport, independentAppearanceSupport, continuousAppearanceSupport)

    local function NextRequest(operation, command)
        maker:Pump()
        for _ = 1, 12 do
            if inFlight then break end
            ui.Advance(0.15)
            maker:Pump()
        end
        assert(inFlight, "Expected " .. (operation or "a request"))
        local actual = inFlight.operation .. "|" .. table.concat(inFlight.arguments, "|")
        if operation then assert(inFlight.operation == operation, "Expected " .. operation .. ", got " .. actual) end
        if command then assert(actual == command, "Expected " .. command .. ", got " .. actual) end
        return inFlight.arguments, inFlight.operation
    end

    local function Reply(result, payload)
        local request = assert(inFlight, "Expected an unanswered request.")
        inFlight = nil
        request.reply(result, payload)
        maker:Pump()
    end

    local function CanClick(name)
        local button = _G[name]
        return button and button:IsVisible() and button:IsEnabled()
    end

    return {
        Maker = maker,
        Requests = requests,
        Notices = notices,
        CachedItems = cachedItems,
        ItemLoaded = function(itemID) parent.scripts.OnEvent(parent, "ITEM_DATA_LOAD_RESULT", itemID, true) end,
        Next = NextRequest,
        Reply = Reply,
        CanClick = CanClick,
    }
end

local function Click(name)
    ui.Click(ui.NamedWidget("Button", name))
end

local function Hex(text)
    return (text:gsub(".", function(char) return ("%02X"):format(char:byte()) end))
end

local function Row(itemID)
    return assert(ui.FindWidget("Button", function(button) return button.item and button.item.id == itemID end),
        "Could not find item " .. itemID)
end

local function Field(name)
    return ui.NamedWidget("EditBox", "WoWEditorItem" .. name)
end

local function ChooseItemOption(name, wanted)
    local dropdown = ui.NamedWidget("DropdownButton", "WoWEditorItem" .. name)
    local choice, value
    dropdown.menuInitializer(dropdown, { CreateRadio = function(_, label, isSelected, onSelect, option)
        if label == wanted then choice, value = onSelect, option end
    end })
    assert(choice, "Missing " .. wanted .. " in " .. name)(value)
end

local function SelectItem(fixture, itemID, detail, flavor)
    ui.Click(Row(itemID))
    fixture.Next("ITEM_DETAIL", "ITEM_DETAIL|" .. itemID)
    fixture.Reply("OK", detail)
    fixture.Next("ITEM_DETAIL_TEXT", "ITEM_DETAIL_TEXT|" .. itemID)
    fixture.Reply("OK", flavor == "" and "-" or Hex(flavor))
end

local function AssertNoGrant(fixture)
    for _, request in ipairs(fixture.Requests) do
        assert(request.operation ~= "ITEM_GRANT", "Only Add to Inventory may send a grant request.")
    end
end

local function StagePublication(fixture, name, flavor, numeric, previousKey)
    local nameFields = fixture.Next("ITEM_TEXT")
    local key = nameFields[1]
    assert(key and #key == 16 and key:match("^%x+$") and nameFields[2] == "N" and nameFields[3] == Hex(name),
        "Publish must stage the validated name under a publication key.")
    assert(not previousKey or key == previousKey, "A replay must keep the original publication key.")
    fixture.Reply("OK", key)
    fixture.Next("ITEM_TEXT", "ITEM_TEXT|" .. key .. "|F|" .. (flavor == "" and "-" or Hex(flavor)))
    fixture.Reply("OK", key)
    fixture.Next("ITEM_PUBLISH", "ITEM_PUBLISH|" .. key .. "|" .. numeric)
    return key
end

local fixture = NewFixture()
fixture.Maker:SetActive(true)
fixture.Next("ITEM_CATALOG", "ITEM_CATALOG|ORIGINAL|0|0|")
fixture.Reply("OK", "0|2|12|2312,Fine Leather Gloves|3058,Forest Leather Gloves")
assert(Row(2312).label:GetText() == "Fine Leather Gloves" and Row(3058).label:GetText() == "Forest Leather Gloves")

ui.EnterExact(Field("Search"), "2312")
fixture.Next("ITEM_CATALOG", "ITEM_CATALOG|ORIGINAL|0|0|2312")
fixture.Reply("OK", "0|1|12|2312,Fine Leather Gloves")
assert(not ui.FindWidget("Button", function(button) return button.item and button.item.id == 3058 end),
    "An entry search must replace the visible Original results.")

local originalDetail = "2312|2312|2|2|10|13|10|2|25|123|41|132939|1|2|0|3|0|0"
SelectItem(fixture, 2312, originalDetail, "Made of fine leather.")
assert(fixture.CanClick("WoWEditorItemClone") and not fixture.CanClick("WoWEditorItemPublish"))
assert(not Field("Search"):HasFocus() and not WoWEditorItemName:IsVisible(),
    "The selected Original item is read-only until deliberately used as a template.")

Click("WoWEditorItemClone")
assert(Field("Name"):IsEnabled() and fixture.CanClick("WoWEditorItemCancel"))
Click("WoWEditorItemInspectorAppearance")
assert(not fixture.CanClick("WoWEditorItemBrowseDonors") and Field("Donor"):GetText() == "2312",
    "Legacy servers must keep their existing appearance donor field without the new picker.")
Click("WoWEditorItemInspectorGeneral")
ui.EnterExact(Field("Name"), "Discarded Draft")
Click("WoWEditorItemCancel")
assert(not WoWEditorItemName:IsVisible() and not fixture.CanClick("WoWEditorItemPublish"),
    "Cancel must return to the read-only Original item.")
for _, request in ipairs(fixture.Requests) do
    assert(request.operation ~= "ITEM_TEXT" and request.operation ~= "ITEM_PUBLISH",
        "Canceling local edits must leave no staged or published item.")
end

Click("WoWEditorItemClone")
local newName, flavorText = "Quillweave Gloves", "A leatherworker's careful stitching."
ui.EnterExact(Field("Name"), newName)
ui.EnterExact(Field("Durability"), "37")

local flavorInput = Field("Flavor")
flavorInput:SetFocus()
flavorInput:TypeText(flavorText)
Click("WoWEditorItemInspectorStats")
Click("WoWEditorItemAddStat")
ui.EnterExact(Field("StatValue2"), "4")
Click("WoWEditorItemInspectorGeneral")
assert(Field("Name"):GetText() == newName and Field("Flavor"):GetText() == flavorText,
    "Moving among the inspector tabs must preserve the draft.")

local numeric = "2312|2|2|10|13|10|2|37|123|2|4|3|0|0"
Click("WoWEditorItemPreview")
fixture.Next("ITEM_PREVIEW", "ITEM_PREVIEW|" .. numeric)
fixture.Reply("OK", "41|132939|37")
assert(fixture.CanClick("WoWEditorItemPublish") and Field("Name"):IsEnabled())
local draftTooltip = WoWEditorItemDraftTooltip
assert(draftTooltip:IsShown() and draftTooltip.lines[1] == newName)
local shownLines = table.concat(draftTooltip.lines, "\n")
assert(shownLines:find("41 Armor", 1, true) and shownLines:find("+4 Agility", 1, true)
    and shownLines:find("Durability 37 / 37", 1, true), "The draft tooltip must reflect the confirmed preview.")
Click("WoWEditorItemInspectorStats")
assert(ui.HasText("41"), "The Stats tab must show the server-calculated armor.")
Click("WoWEditorItemInspectorGeneral")
AssertNoGrant(fixture)

Click("WoWEditorItemPublish")
local requestKey = StagePublication(fixture, newName, flavorText, numeric)
fixture.Reply("ERR", "PENDING")
fixture.Next("ITEM_PUBLISH_STATUS", "ITEM_PUBLISH_STATUS|" .. requestKey)
assert(type(WoWEditorItemPublication) == "table", "The pending publication must survive an addon reload.")
AssertNoGrant(fixture)

-- Simulate reloading while a status read is still pending. The new view checks the existing key.
fixture = NewFixture(WoWEditorItemPublication)
fixture.Maker:SetActive(true)
local _, firstOperation = fixture.Next()
if firstOperation == "ITEM_CATALOG" then
    fixture.Next("ITEM_CATALOG", "ITEM_CATALOG|ORIGINAL|0|0|")
    fixture.Reply("OK", "0|1|21|2312,Fine Leather Gloves")
end
fixture.Next("ITEM_PUBLISH_STATUS", "ITEM_PUBLISH_STATUS|" .. requestKey)
fixture.Reply("ERR", "PENDING")
fixture.Next("ITEM_PUBLISH_STATUS", "ITEM_PUBLISH_STATUS|" .. requestKey)
fixture.Reply("OK", "399600")
assert(not next(WoWEditorItemPublication), "A confirmed item must clear the saved pending publication.")
fixture.Next("ITEM_CATALOG", "ITEM_CATALOG|CUSTOM|0|0|399600")
fixture.Reply("OK", "0|1|33|399600," .. newName)
assert(Row(399600).selected:IsShown(), "The published item must become the active Custom result.")

fixture.Next("ITEM_DETAIL", "ITEM_DETAIL|399600")
fixture.Reply("OK", "399600|399600|2|2|10|13|10|2|37|123|41|132939|1|2|4|3|0|0")
fixture.Next("ITEM_DETAIL_TEXT", "ITEM_DETAIL_TEXT|399600")
fixture.Reply("OK", Hex(flavorText))
assert(not WoWEditorItemName:IsVisible() and not fixture.CanClick("WoWEditorItemPublish")
    and not fixture.CanClick("WoWEditorItemCancel"), "Published items must return to a read-only view.")
assert(not fixture.CanClick("WoWEditorItemGrant"), "A newly published item must wait for native client data.")
fixture.CachedItems[399600] = newName
fixture.ItemLoaded(399600)
assert(fixture.CanClick("WoWEditorItemGrant"))
Click("WoWEditorItemPreview")
assert(GameTooltip:IsShown() and GameTooltip.link == "|Hitem:399600|h[" .. newName .. "]|h",
    "A confirmed publication must preview the native item link.")
for _, request in ipairs(fixture.Requests) do
    assert(request.operation ~= "ITEM_TEXT" and request.operation ~= "ITEM_PUBLISH",
        "Resuming must check the original publication without staging or publishing a second item.")
end
AssertNoGrant(fixture)

Click("WoWEditorItemGrant")
local grantFields = fixture.Next("ITEM_GRANT")
assert(#grantFields == 2 and grantFields[1] == "399600" and #grantFields[2] == 16 and grantFields[2]:match("^%x+$"),
    "The explicit grant must identify the published item and its receipt nonce.")
fixture.Reply("ERR", "INVENTORY_FULL")
assert(fixture.CanClick("WoWEditorItemGrant") and not WoWEditorItemName:IsVisible(),
    "A full inventory must keep the item published and permit a deliberate new grant attempt.")
assert(fixture.Notices[#fixture.Notices] == "Make room in your inventory and try again.")
Click("WoWEditorItemGrant")
local secondGrant = fixture.Next("ITEM_GRANT")
assert(secondGrant[1] == "399600" and secondGrant[2] ~= grantFields[2],
    "A deliberate new attempt after a confirmed failure must use a fresh grant nonce.")
fixture.Reply("OK", "399600")
assert(fixture.Notices[#fixture.Notices] == "Item added to inventory.")

Click("WoWEditorItemGrant")
local ambiguousGrant = fixture.Next("ITEM_GRANT")
fixture.Reply("LOCAL", "TIMEOUT")
local requestsBeforeRetry = #fixture.Requests
ui.Advance(0.7)
assert(#fixture.Requests == requestsBeforeRetry, "An uncertain grant must wait for another explicit click.")
Click("WoWEditorItemGrant")
fixture.Next("ITEM_GRANT", "ITEM_GRANT|399600|" .. ambiguousGrant[2])
fixture.Reply("OK", "399600")

Click("WoWEditorItemBrowserTab1")
if firstOperation ~= "ITEM_CATALOG" then
    fixture.Next("ITEM_CATALOG", "ITEM_CATALOG|ORIGINAL|0|0|")
    fixture.Reply("OK", "0|1|21|2312,Fine Leather Gloves")
end
assert(Row(2312).label:GetText() == "Fine Leather Gloves")
Click("WoWEditorItemBrowserTab2")
assert(Row(399600).selected:IsShown() and fixture.CanClick("WoWEditorItemGrant"),
    "Returning to Custom must restore the published selection and its actions.")

local retry = NewFixture()
retry.Maker:SetActive(true)
retry.Next("ITEM_CATALOG", "ITEM_CATALOG|ORIGINAL|0|0|")
retry.Reply("OK", "0|0|8")
Click("WoWEditorItemNew")
Click("WoWEditorItemPublish")
assert(#retry.Requests == 1, "A blank draft name must fail before staging any publication text.")
local retryName, retryNumeric = "Copperleaf Gloves", "2312|2|2|10|13|10|2|-|0|0|0|0|0|0"
ui.EnterExact(Field("Name"), retryName)
Click("WoWEditorItemPreview")
retry.Next("ITEM_PREVIEW", "ITEM_PREVIEW|" .. retryNumeric)
retry.Reply("OK", "41|132939|25")
Click("WoWEditorItemPublish")
local retryKey = StagePublication(retry, retryName, "", retryNumeric)
retry.Reply("LOCAL", "TIMEOUT")
retry.Next("ITEM_PUBLISH_STATUS", "ITEM_PUBLISH_STATUS|" .. retryKey)
retry.Reply("ERR", "NO_PUBLICATION")
StagePublication(retry, retryName, "", retryNumeric, retryKey)
retry.Reply("LOCAL", "TIMEOUT")
retry.Next("ITEM_PUBLISH_STATUS", "ITEM_PUBLISH_STATUS|" .. retryKey)
retry.Reply("ERR", "NO_PUBLICATION")
assert(retry.CanClick("WoWEditorItemPublish") and WoWEditorItemPublish:GetText() == "Retry Publish",
    "A second unknown result must stop automatic publication replays.")
local requestsBeforeRetry = #retry.Requests
ui.Advance(1)
assert(#retry.Requests == requestsBeforeRetry and not Field("Name"):IsEnabled(),
    "The uncertain publication must retain its locked draft until the GM explicitly retries.")
Click("WoWEditorItemPublish")
retry.Next("ITEM_PUBLISH_STATUS", "ITEM_PUBLISH_STATUS|" .. retryKey)
AssertNoGrant(retry)

do
    ui.ResetClient()
    local editor = {}
    assert(loadfile(addonDir .. "/WoWEditorItemBrowser.lua"))("WoWEditor", editor)
    local parent = CreateFrame("Frame", nil, UIParent)
    parent:SetSize(303, 385)
    local pending, requests = nil, 0
    local browser = editor.CreateItemBrowser(parent, function(operation, arguments, callback)
        assert(operation == "ITEM_CATALOG" and not pending, "Only one catalog page may be in flight.")
        pending = { command = table.concat(arguments, "|"), reply = callback }
        requests = requests + 1
        return true
    end)

    local function ReplyPage(command, result, value)
        if not pending then ui.Advance(0.26) end
        assert(pending and pending.command == command, "Expected " .. command .. ", got " .. (pending and pending.command or "no page"))
        local current = pending
        pending = nil
        current.reply(result, value)
    end

    local function StockPage(offset, count, revision)
        local finish = offset + count
        local fields = { finish < 5000 and finish or 0, 5000, revision }
        for index = offset, finish - 1 do fields[#fields + 1] = (1000 + index) .. ",Item " .. index end
        local value = table.concat(fields, "|")
        assert(#value <= 200)
        return value
    end

    browser:SetActive(true)
    ReplyPage("ORIGINAL|0|0|", "OK", StockPage(0, 9, 17))
    local scrollbar = ui.NamedWidget("Slider", "WoWEditorItemScrollBar")
    assert(scrollbar.maximum == 4991 and Row(1000).label:GetText() == "Item 0")
    scrollbar:SetValue(190)
    ReplyPage("ORIGINAL|190|17|", "OK", StockPage(190, 12, 17))
    ReplyPage("ORIGINAL|202|17|", "OK", StockPage(202, 12, 17))
    local beforeCachedScroll = requests
    ui.Fire(WoWEditorItemScroll, "OnMouseWheel", -1)
    assert(scrollbar:GetValue() == 193 and Row(1193).label:GetText() == "Item 193")
    ui.Advance(0.3)
    assert(requests == beforeCachedScroll, "Scrolling within the loaded neighborhood must reuse its pages.")

    scrollbar:SetValue(4991)
    ReplyPage("ORIGINAL|4991|17|", "OK", StockPage(4991, 9, 17))
    assert(Row(5999).label:GetText() == "Item 4999" and not scrollbar.ScrollDownButton:IsEnabled())
    Click("WoWEditorItemBrowserTab2")
    ReplyPage("CUSTOM|0|0|", "OK", "0|1|22|399590,Oakwood Gloves")
    assert(Row(399590).item.library == "CUSTOM")
    local beforeTabReturn = requests
    Click("WoWEditorItemBrowserTab1")
    ui.Advance(0.3)
    assert(scrollbar:GetValue() == 4991 and Row(5999).item.library == "ORIGINAL" and requests == beforeTabReturn,
        "Each library must retain its own pages and scroll position.")

    scrollbar:SetValue(190)
    ReplyPage("ORIGINAL|190|17|", "ERR", "CATALOG_CHANGED")
    ReplyPage("ORIGINAL|0|0|", "OK", StockPage(0, 9, 18))
    assert(scrollbar:GetValue() == 190, "A fresh generation should restore the desired viewport after negotiation.")
    ui.Advance(0.26)
    ui.EnterExact(Field("Search"), "  Oak|Leaf, %  ")
    ReplyPage("ORIGINAL|190|18|", "OK", StockPage(190, 9, 18))
    assert(not ui.FindWidget("Button", function(button) return button.item and button.item.id == 1190 end),
        "An older page must not appear after the query changes.")
    ReplyPage("ORIGINAL|0|0|Oak%7CLeaf%2C %25", "OK", "0|1|18|3058,Oak%7CLeaf%2C %25 Gloves")
    assert(Row(3058).item.name == "Oak|Leaf, % Gloves" and Row(3058).label:GetText() == "Oak||Leaf, % Gloves")
    local beforeCachedQueries = requests
    Click("WoWEditorItemBrowserTab2")
    assert(Field("Search"):GetText() == "" and Row(399590).item.library == "CUSTOM")
    Click("WoWEditorItemBrowserTab1")
    ui.Advance(0.3)
    assert(Field("Search"):GetText() == "Oak|Leaf, %" and Row(3058).item.library == "ORIGINAL"
        and requests == beforeCachedQueries, "Reopening a library must restore its own search and matching rows.")

    ui.EnterExact(Field("Search"), "Invalid")
    ReplyPage("ORIGINAL|0|0|Invalid", "OK", "0|1|18|3058," .. string.rep("x", 200))
    assert(ui.HasText("Invalid item catalog reply. Search to retry."), "Oversized replies must not populate a page.")
end

do
    local donors = NewFixture(nil, true)
    local function PreviewDonor(id, subclass, slot, preview)
        donors.Next("ITEM_PREVIEW", ("ITEM_PREVIEW|%d|2|%d|%d|13|10|2|-|0|0|0|0|0|0"):format(id, subclass, slot))
        donors.Reply("OK", preview)
    end

    donors.Maker:SetActive(true)
    donors.Next("ITEM_CATALOG", "ITEM_CATALOG|ORIGINAL|0|0|")
    donors.Reply("OK", "0|0|11")
    Click("WoWEditorItemNew")
    ui.EnterExact(Field("Name"), "Thistle Thread Gloves")
    donors.Next("ITEM_DONORS", "ITEM_DONORS|2|10|0|0|0")
    assert(not donors.CanClick("WoWEditorItemPublish"), "Publish must wait for effective donor validation.")
    donors.Reply("OK", "2|17|-|2312,132939,Fine Leather Gloves|3058,132955,Forest Leather Gloves")
    PreviewDonor(2312, 2, 10, "41|132939|25")
    assert(donors.CanClick("WoWEditorItemPublish"), "New Item must adopt the first compatible donor on a capable server.")

    Click("WoWEditorItemInspectorAppearance")
    assert(Field("Donor"):GetText() == "2312" and not donors.CanClick("WoWEditorItemBrowseDonors"),
        "Servers with automatic donor validation can still use the manual selection fallback.")
    ui.EnterExact(Field("Donor"), "3333")
    donors.Next("ITEM_DONORS", "ITEM_DONORS|2|10|0|0|3333")
    donors.Reply("OK", "0|17|3333,132944,Moor%7CClaw Gloves|2312,132939,Fine Leather Gloves")
    PreviewDonor(3333, 2, 10, "41|132944|25")
    assert(Field("Donor"):GetText() == "3333" and ui.HasText("Moor||Claw Gloves"),
        "Fallback selection must keep the validated donor and render escaped names safely.")

    ui.EnterExact(Field("Donor"), "99666")
    donors.Next("ITEM_DONORS", "ITEM_DONORS|2|10|0|0|99666")
    donors.Reply("OK", "0|17|-|2312,132939,Fine Leather Gloves")
    assert(Field("Donor"):GetText() == "99666" and not donors.CanClick("WoWEditorItemPublish")
        and ui.HasText("same armor type and equipment slot"),
        "An incompatible explicit ID must remain visible for correction and cannot be published.")

    ui.EnterExact(Field("Donor"), "3058")
    donors.Next("ITEM_DONORS", "ITEM_DONORS|2|10|0|0|3058")
    donors.Reply("OK", "0|17|3058,132955,Forest Leather Gloves|2312,132939,Fine Leather Gloves")
    PreviewDonor(3058, 2, 10, "41|132955|25")
    assert(Field("Donor"):GetText() == "3058" and donors.CanClick("WoWEditorItemPublish"),
        "A valid explicit donor must be preserved even when it is outside the returned page.")

    Click("WoWEditorItemInspectorGeneral")
    ChooseItemOption("Slot", "Chest")
    donors.Next("ITEM_DONORS", "ITEM_DONORS|2|5|0|0|3058")
    ChooseItemOption("Slot", "Waist")
    donors.Reply("OK", "0|21|-|7111,132907,Chest Donor")
    donors.Next("ITEM_DONORS", "ITEM_DONORS|2|6|0|0|3058")
    donors.Reply("OK", "0|22|-")
    local emptyRequests = #donors.Requests
    ui.Advance(0.8)
    assert(#donors.Requests == emptyRequests and not donors.CanClick("WoWEditorItemPublish"),
        "An empty current filter must block publication and ignore the stale preview for the previous slot.")

    ChooseItemOption("Subclass", "Cloth")
    local clothArgs = donors.Next("ITEM_DONORS")
    assert(table.concat(clothArgs, "|", 1, 4) == "1|6|0|0", "Every donor lookup must use the current armor type and slot.")
    donors.Reply("OK", "0|23|-|2283,132486,Cloth Belt")
    PreviewDonor(2283, 1, 6, "20|132486|20")
    assert(donors.CanClick("WoWEditorItemPublish"), "A compatible donor must restore draft usability.")
    Click("WoWEditorItemPublish")
    StagePublication(donors, "Thistle Thread Gloves", "", "2283|2|1|6|13|10|2|-|0|0|0|0|0|0")
    donors.Reply("ERR", "INVALID_ITEM_DRAFT")

    Click("WoWEditorItemInspectorAppearance")
    donors.Maker:SetDonorBrowsingAvailable(false)
    assert(Field("Donor"):GetText() == "2283" and not donors.CanClick("WoWEditorItemBrowseDonors"),
        "Losing the optional capability must retain the manual donor field and the current draft.")
    donors.Maker:SetDonorBrowsingAvailable(true)
    donors.Next("ITEM_DONORS", "ITEM_DONORS|1|6|0|0|2283")
    donors.Reply("OK", "0|23|2283,132486,Cloth Belt|2250,132490,Another Belt")
    assert(Field("Donor"):GetText() == "2283" and donors.CanClick("WoWEditorItemPublish"),
        "Rediscovery must verify and retain the existing donor when it still fits.")
    donors.Maker:SetIndependentAppearanceAvailable(true)
    assert(Field("Donor"):IsVisible() and donors.CanClick("WoWEditorItemBrowseIcons")
        and not donors.CanClick("WoWEditorItemBrowseDonors"),
        "Servers with independent icons and no appearance catalog must keep manual equipment selection.")
    AssertNoGrant(donors)
end

do
    local modern = NewFixture(nil, true, true, true)
    local function PreviewAppearance(donor, slot, icon, armor, durability)
        local numeric = ("%d|2|2|%d|13|10|2|-|0|0|0|0|0|0|%d"):format(donor, slot, icon)
        modern.Next("ITEM_PREVIEW", "ITEM_PREVIEW|" .. numeric)
        modern.Reply("OK", ("%d|%d|%d"):format(armor, icon, durability))
        return numeric
    end

    modern.Maker:SetActive(true)
    modern.Next("ITEM_CATALOG", "ITEM_CATALOG|ORIGINAL|0|0|")
    modern.Reply("OK", "0|0|90")
    Click("WoWEditorItemNew")
    local itemName = "Riverloom Armor"
    ui.EnterExact(Field("Name"), itemName)
    modern.Next("ITEM_DONORS", "ITEM_DONORS|2|10|0|0|0")
    modern.Reply("OK", "0|91|-|2312,132939,Fine Leather Gloves|3058,132955,Forest Leather Gloves")
    PreviewAppearance(2312, 10, 132939, 41, 25)

    Click("WoWEditorItemInspectorAppearance")
    assert(not WoWEditorItemDonor:IsVisible() and not modern.CanClick("WoWEditorItemUseSelected"),
        "The separated Appearance panel must hide the legacy donor ID and Use Selected controls.")
    assert(ui.HasText("Fine Leather Gloves") and WoWEditorItemInventoryIcon.texture == 132939,
        "The first compatible appearance must seed the icon and show the equipment name.")
    Click("WoWEditorItemBrowseDonors")
    modern.Next("ITEM_APPEARANCES", "ITEM_APPEARANCES|2|10|0|0|")
    modern.Reply("OK", "2|12|61|2312,132939,Fine Leather Gloves|3058,132955,Forest Leather Gloves")
    modern.Next("ITEM_APPEARANCES", "ITEM_APPEARANCES|2|10|2|61|")
    modern.Reply("OK", "4|12|61|3333,132944,Moor%7CClaw Gloves|7014,132931,Plain Gloves")
    modern.Next("ITEM_APPEARANCES", "ITEM_APPEARANCES|2|10|4|61|")
    local appearanceRows = { "0", "12", "61" }
    for index = 5, 12 do
        appearanceRows[#appearanceRows + 1] = ("%d,132931,Spare %02d"):format(7010 + index, index)
    end
    modern.Reply("OK", table.concat(appearanceRows, "|"))

    local firstAppearance = ui.NamedWidget("Button", "WoWEditorItemAppearanceRow1")
    local fourthAppearance = ui.NamedWidget("Button", "WoWEditorItemAppearanceRow4")
    local appearanceScrollbar = ui.NamedWidget("Slider", "WoWEditorItemAppearanceScrollBar")
    local loadedAppearanceRequests = #modern.Requests
    assert(firstAppearance.label:GetText():find("Fine Leather Gloves", 1, true)
        and firstAppearance.icon.texture == 132939 and firstAppearance.selection:IsShown()
        and fourthAppearance:IsVisible() and appearanceScrollbar:IsEnabled(),
        "Several bounded responses must fill one continuous equipment appearance list.")
    assert(firstAppearance.artwork.border.allPointsTarget == firstAppearance.icon
        and WoWEditorItemInventoryIconBorder.allPointsTarget == WoWEditorItemInventoryIcon,
        "The item artwork border must align with each appearance thumbnail and the selected inventory icon.")
    assert(not WoWEditorItemDonorNext or not WoWEditorItemDonorNext:IsVisible(),
        "The continuous appearance browser must hide the legacy pager.")
    firstAppearance.scripts.OnMouseWheel(firstAppearance, -1)
    assert(appearanceScrollbar:GetValue() == 1 and firstAppearance.label:GetText():find("Forest Leather Gloves", 1, true),
        "Scrolling over an appearance must move through the combined list.")
    ui.Click(appearanceScrollbar.ScrollDownButton)
    assert(appearanceScrollbar:GetValue() == 2 and firstAppearance.label:GetText():find("Moor||Claw Gloves", 1, true),
        "The native scroll arrow must advance through the recycled rows and escape labels.")
    appearanceScrollbar:SetValue(0)
    ui.Advance(0.3)
    assert(firstAppearance.label:GetText():find("Fine Leather Gloves", 1, true)
        and #modern.Requests == loadedAppearanceRequests,
        "Moving the native scrollbar back must reuse cached appearances.")

    ui.EnterExact(Field("AppearanceSearch"), "Moor|Claw, %")
    modern.Next("ITEM_APPEARANCES", "ITEM_APPEARANCES|2|10|0|0|Moor%7CClaw%2C %25")
    ui.EnterExact(Field("AppearanceSearch"), "3058")
    modern.Reply("OK", "0|1|62|3333,132944,Moor%7CClaw Gloves")
    assert(not firstAppearance:IsVisible(), "A superseded name search must never populate the entry ID search.")
    modern.Next("ITEM_APPEARANCES", "ITEM_APPEARANCES|2|10|0|0|3058")
    local searchRequestCount = #modern.Requests
    modern.Reply("OK", "0|1|63|3058,132955,Forest Leather Gloves")
    ui.Advance(0.3)
    assert(firstAppearance.label:GetText():find("Forest Leather Gloves", 1, true)
        and firstAppearance.icon.texture == 132955 and firstAppearance.idLabel:GetText() == "3058"
        and not firstAppearance.selection:IsShown() and #modern.Requests == searchRequestCount,
        "An equipment search must leave the previous appearance selected until the result is clicked.")
    ui.Click(firstAppearance)
    assert(firstAppearance.selection:IsShown(), "Choosing an appearance must mark the matching row.")
    PreviewAppearance(3058, 10, 132939, 41, 25)
    Click("WoWEditorItemBrowseDonors")
    assert(ui.HasText("Forest Leather Gloves") and WoWEditorItemInventoryIcon.texture == 132939,
        "Changing equipment appearance must keep the previously seeded icon.")

    Click("WoWEditorItemBrowseIcons")
    modern.Next("ITEM_ICONS", "ITEM_ICONS|0|0|")
    modern.Reply("OK", "2|4|41|132941,7777,Old Icon A|132944,3333,Old Icon B")
    local tile = ui.NamedWidget("Button", "WoWEditorItemIconTile1")
    assert(tile.item.id == 132941 and tile.icon.texture == 132941,
        "The icon picker must render the server's file ID.")
    modern.Next("ITEM_ICONS", "ITEM_ICONS|2|41|")
    ui.EnterExact(Field("IconSearch"), "Moor")
    modern.Reply("OK", "0|4|41|132975,4444,Stale Icon A|132976,4445,Stale Icon B")
    assert(not ui.FindWidget("Button", function(button) return button.item and button.item.id == 132975 end),
        "Switching icon search must discard the previous page even if it completes later.")
    modern.Next("ITEM_ICONS", "ITEM_ICONS|0|0|Moor")
    modern.Reply("OK", "0|1|42|134500,90999,Moor%7CClaw Icon")
    assert(tile.item.name == "Moor|Claw Icon" and tile.item.sourceItemId == 90999 and tile.icon.texture == 134500)
    ui.Click(tile)
    PreviewAppearance(3058, 10, 134500, 41, 25)
    assert(ui.HasText("Forest Leather Gloves") and WoWEditorItemInventoryIcon.texture == 134500,
        "Picking an icon must leave the equipment appearance unchanged, even when the icon comes from a different item.")

    Click("WoWEditorItemBrowseIcons")
    Field("IconSearch"):TypeText("")
    for offset = 0, 32, 8 do
        modern.Next("ITEM_ICONS", ("ITEM_ICONS|%d|%d|"):format(offset, offset == 0 and 0 or 43))
        local fields = { offset == 32 and 0 or offset + 8, 40, 43 }
        for index = offset + 1, offset + 8 do
            fields[#fields + 1] = ("%d,%d,Icon %d"):format(132800 + index, 1000 + index, index)
        end
        modern.Reply("OK", table.concat(fields, "|"))
    end
    local scrollbar = ui.NamedWidget("Slider", "WoWEditorItemIconScrollBar")
    local lastTile = ui.NamedWidget("Button", "WoWEditorItemIconTile32")
    local loadedRequestCount = #modern.Requests
    assert(scrollbar:IsEnabled() and tile.item.id == 132801 and lastTile.item.id == 132832,
        "The icon browser must combine bounded responses to fill a grid of recycled tiles.")
    tile.scripts.OnMouseWheel(tile, -1)
    assert(scrollbar:GetValue() == 1 and tile.item.id == 132809 and lastTile.item.id == 132840,
        "Mouse wheel scrolling over an icon must scroll one row and update the native scrollbar.")
    scrollbar:SetValue(0)
    ui.Advance(0.3)
    assert(tile.item.id == 132801 and lastTile.item.id == 132832 and #modern.Requests == loadedRequestCount,
        "Moving the scrollbar back must restore the cached tiles without fetching them again.")
    Click("WoWEditorItemBrowseIcons")
    assert(not tile:IsVisible(), "Closing the catalog must hide its tiles.")
    Click("WoWEditorItemBrowseIcons")
    assert(tile:IsVisible() and tile.item.id == 132801 and #modern.Requests == loadedRequestCount,
        "Reopening the catalog must restore the cached view.")
    Click("WoWEditorItemBrowseIcons")

    Click("WoWEditorItemBrowseDonors")
    ui.EnterExact(Field("AppearanceSearch"), "Leather")
    modern.Next("ITEM_APPEARANCES", "ITEM_APPEARANCES|2|10|0|0|Leather")
    Click("WoWEditorItemInspectorGeneral")
    ChooseItemOption("Slot", "Chest")
    modern.Reply("OK", "0|1|64|9999,132933,Stale Leather Gloves")
    modern.Next("ITEM_DONORS", "ITEM_DONORS|2|5|0|0|3058")
    modern.Reply("OK", "0|92|-|1111,132970,Woodsman's Vest")
    local numeric = PreviewAppearance(1111, 5, 134500, 53, 35)
    Click("WoWEditorItemInspectorAppearance")
    assert(ui.HasText("Woodsman's Vest") and WoWEditorItemInventoryIcon.texture == 134500,
        "An automatic replacement appearance after changing the slot must retain the chosen icon.")
    if not Field("AppearanceSearch"):IsVisible() then Click("WoWEditorItemBrowseDonors") end
    modern.Next("ITEM_APPEARANCES", "ITEM_APPEARANCES|2|5|0|0|Leather")
    assert(not firstAppearance.item or firstAppearance.item.id ~= 9999,
        "The new equipment slot must ignore a successful reply for the previous slot.")
    modern.Reply("OK", "0|1|65|1111,132970,Woodsman's Vest")
    assert(firstAppearance.item and firstAppearance.item.id == 1111 and ui.HasText("Woodsman's Vest"),
        "The appearance browser must keep the committed search while applying the new equipment slot.")
    Click("WoWEditorItemBrowseDonors")

    Click("WoWEditorItemPublish")
    local key = StagePublication(modern, itemName, "", numeric)
    modern.Reply("LOCAL", "TIMEOUT")
    AssertNoGrant(modern)

    modern = NewFixture(WoWEditorItemPublication, true, true, true)
    modern.Maker:SetActive(true)
    modern.Next("ITEM_PUBLISH_STATUS", "ITEM_PUBLISH_STATUS|" .. key)
    modern.Reply("ERR", "NO_PUBLICATION")
    StagePublication(modern, itemName, "", numeric, key)
    modern.Reply("ERR", "INVALID_ITEM_DRAFT")
    AssertNoGrant(modern)
end

print("Passed: Item Maker browsing, continuous appearance and icon catalogs, draft controls, compatible donors, publication resume, read-only details and explicit inventory grant")
