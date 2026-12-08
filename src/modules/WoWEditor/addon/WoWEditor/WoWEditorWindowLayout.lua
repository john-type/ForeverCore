local _, editor = ...

local margin, dockGap, snapDistance = 16, 10, 24
local defaultWidth, defaultHeight = 280, 360
local minWidth, minHeight = 220, 238
local maxWidth, maxHeight = 560, 640

local function IsFinite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function Clamp(value, lower, upper)
    return math.max(lower, math.min(upper, value))
end

local function SizePreference(value, default, minimum, maximum)
    return IsFinite(value) and Clamp(value, minimum, maximum) or default
end

-- Save top-left coordinates in UIParent units so they also work after a scale change.
local function ScreenPosition(frame)
    local left, top = frame:GetLeft(), frame:GetTop()
    if not IsFinite(left) or not IsFinite(top) then return end
    local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    return left * scale - (UIParent:GetLeft() or 0), (UIParent:GetTop() or UIParent:GetHeight()) - top * scale
end

local function Place(frame, x, y)
    local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x / scale, -y / scale)
end

local function Fit(width, height, availableWidth, availableHeight)
    return math.min(1, availableWidth / width, availableHeight / height)
end

function editor.CreateWindowLayout(main, model, title, resizeGrip)
    if type(WoWEditorLayout) ~= "table" then WoWEditorLayout = {} end
    if type(WoWEditorLayout.main) ~= "table" then WoWEditorLayout.main = {} end
    if type(WoWEditorLayout.model) ~= "table" then WoWEditorLayout.model = {} end
    local mainState, modelState = WoWEditorLayout.main, WoWEditorLayout.model
    local mainWidth, mainHeight = main:GetWidth(), main:GetHeight()
    local movingMain, modelInteraction
    local previewSuppressed = false

    model:SetResizable(true)
    model:SetResizeBounds(minWidth, minHeight, maxWidth, maxHeight)
    main:SetUserPlaced(false)
    model:SetUserPlaced(false)

    local function IsDocked()
        return modelState.docked ~= false
    end

    local function Reflow()
        if movingMain or modelInteraction then return end
        local screenWidth, screenHeight = UIParent:GetWidth(), UIParent:GetHeight()
        local availableWidth, availableHeight = screenWidth - 2 * margin, screenHeight - 2 * margin
        if availableWidth <= 0 or availableHeight <= 0 then return end

        local modelWidth = SizePreference(modelState.width, defaultWidth, minWidth, maxWidth)
        local modelHeight = SizePreference(modelState.height, defaultHeight, minHeight, maxHeight)
        local docked = IsDocked()
        local joined = docked and modelState.hidden ~= true
        local groupWidth = joined and (mainWidth + dockGap + modelWidth) or mainWidth
        local groupHeight = joined and math.max(mainHeight, modelHeight) or mainHeight
        local mainScale = Fit(groupWidth, groupHeight, availableWidth, availableHeight)
        local modelScale = docked and mainScale or Fit(modelWidth, modelHeight, availableWidth, availableHeight)

        main:SetScale(mainScale)
        model:SetScale(modelScale)
        model:SetSize(modelWidth, modelHeight)

        local width, height = groupWidth * mainScale, groupHeight * mainScale
        local mainX = IsFinite(mainState.x) and mainState.x or (screenWidth - width) / 2
        local mainY = IsFinite(mainState.y) and mainState.y or (screenHeight - height) / 2
        mainX = Clamp(mainX, margin, screenWidth - margin - width)
        mainY = Clamp(mainY, margin, screenHeight - margin - height)
        Place(main, mainX, mainY)

        if docked then
            model:ClearAllPoints()
            model:SetPoint("TOPLEFT", main, "TOPRIGHT", dockGap, 0)
        else
            local modelX = IsFinite(modelState.x) and modelState.x or mainX + mainWidth * mainScale + dockGap
            local modelY = IsFinite(modelState.y) and modelState.y or mainY
            Place(model, Clamp(modelX, margin, screenWidth - margin - modelWidth * modelScale),
                Clamp(modelY, margin, screenHeight - margin - modelHeight * modelScale))
        end
    end

    local layout = {}
    function layout:Refresh()
        if main:IsShown() then
            Reflow()
        end
        model:SetShown(main:IsShown() and not previewSuppressed and modelState.hidden ~= true)
    end

    function layout:SetPreviewSuppressed(suppressed)
        previewSuppressed = suppressed
        self:Refresh()
    end

    function layout:TogglePreview()
        if not IsFinite(mainState.x) or not IsFinite(mainState.y) then
            mainState.x, mainState.y = ScreenPosition(main)
        end
        modelState.hidden = modelState.hidden ~= true
        self:Refresh()
    end

    local function StopMainMove()
        if not movingMain then return end
        movingMain = nil
        main:StopMovingOrSizing()
        local x, y = ScreenPosition(main)
        if x then mainState.x, mainState.y = x, y end
        main:SetUserPlaced(false)
        layout:Refresh()
    end

    main:SetScript("OnDragStart", function()
        movingMain = true
        main:StartMoving()
    end)
    main:SetScript("OnDragStop", StopMainMove)
    main:HookScript("OnHide", StopMainMove)

    local function StopModelInteraction()
        local interaction = modelInteraction
        if not interaction then return end
        modelInteraction = nil
        resizeGrip:SetScript("OnUpdate", nil)
        model:StopMovingOrSizing()
        local x, y = ScreenPosition(model)
        if x then
            modelState.x, modelState.y = x, y
            if interaction == "move" then
                local mainX, mainY = ScreenPosition(main)
                local scale = main:GetEffectiveScale() / UIParent:GetEffectiveScale()
                modelState.docked = mainX ~= nil
                    and math.abs(x - mainX - (mainWidth + dockGap) * scale) <= snapDistance
                    and math.abs(y - mainY) <= snapDistance
            end
        end
        if interaction == "resize" then
            modelState.width, modelState.height = model:GetWidth(), model:GetHeight()
        end
        model:SetUserPlaced(false)
        layout:Refresh()
    end

    title:SetScript("OnDragStart", function()
        if modelInteraction then return end
        local x, y = ScreenPosition(model)
        if x then Place(model, x, y) end
        modelInteraction = "move"
        model:StartMoving()
    end)
    title:SetScript("OnDragStop", StopModelInteraction)
    resizeGrip:SetScript("OnMouseDown", function(_, button)
        if button ~= "LeftButton" or modelInteraction then return end
        modelInteraction = "resize"
        model:StartSizing("BOTTOMRIGHT")
        resizeGrip:SetScript("OnUpdate", function()
            if not IsMouseButtonDown("LeftButton") then StopModelInteraction() end
        end)
    end)
    resizeGrip:SetScript("OnMouseUp", function(_, button)
        if button == "LeftButton" and modelInteraction == "resize" then StopModelInteraction() end
    end)
    model:HookScript("OnHide", StopModelInteraction)

    return layout
end
