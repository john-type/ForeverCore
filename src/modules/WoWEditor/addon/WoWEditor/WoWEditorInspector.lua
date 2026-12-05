local _, editor = ...

local stats = { "Level", "Health", "Mana", "Armor" }
local statForLabel = {
    ["Spawn level"] = "Level",
    Health = "Health",
    ["Max mana"] = "Mana",
    Armor = "Armor",
}
local maxOffset = 64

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

function editor.CreateCreatureInspector(parent, request)
    local values = {}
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
        values[stat] = value
        if index < #stats then
            local rule = row:CreateTexture(nil, "BORDER")
            rule:SetPoint("BOTTOMLEFT")
            rule:SetPoint("BOTTOMRIGHT")
            rule:SetHeight(1)
            rule:SetColorTexture(0.42, 0.26, 0.12, 0.23)
        end
    end

    local entry, state
    local inspector = {}

    local function Draw()
        for _, stat in ipairs(stats) do
            values[stat]:SetText(state and state.values[stat] or "—")
        end
    end

    function inspector:ContextChanged()
        state = entry and { offset = 0, values = {} }
        Draw()
    end

    function inspector:ShowTemplate(newEntry)
        if entry ~= newEntry then
            entry = newEntry
            self:ContextChanged()
        end
    end

    function inspector:Update(supported, ready)
        if not supported then
            if state and (state.waiting or state.done or state.offset ~= 0) then
                self:ContextChanged()
            end
            return
        end
        if not ready or not state or state.waiting or state.done then return end

        local current, template = state, entry
        current.waiting = true
        if not request(template, current.offset, function(result, payload)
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
