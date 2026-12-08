local _, editor = ...

local placeholder = "Interface\\Icons\\INV_Misc_QuestionMark"

function editor.CreateItemArtwork(parent, name, size)
    local icon = parent:CreateTexture(name, "ARTWORK")
    icon:SetSize(size, size)

    -- The native bag quality frame follows the bounds of the item image.
    local border = parent:CreateTexture(name and (name .. "Border") or nil, "OVERLAY")
    border:SetAllPoints(icon)
    border:SetTexture("Interface\\Common\\WhiteIconFrame")
    border:SetVertexColor(0.90, 0.80, 0.65)

    local artwork = { icon = icon, border = border }
    local currentFile
    function artwork:SetTexture(fileDataID)
        local file = type(fileDataID) == "number" and fileDataID > 0 and fileDataID or placeholder
        if file ~= currentFile then
            icon:SetTexture(file)
            currentFile = file
        end
    end
    artwork:SetTexture()
    return artwork
end
