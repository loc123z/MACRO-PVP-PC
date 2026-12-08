--[[
    ZEN HUB - FruitESP.lua
    Trách nhiệm: Định vị Trái Ác Quỷ (ESP Fruit) mặc định toàn bản đồ, hiển thị tên trái, khoảng cách và thông báo khi có trái.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local FruitESP = {}

local CONFIG_PATH = "ZenHub/fruit_esp_cfg.json"

local DEFAULT_CFG = {
    ConfigVersion = 2,
    Enabled = false,
    NotifyOnSpawn = true,
}

local function getFruitPart(obj)
    if not obj or not obj.Parent then
        return nil
    end
    local handle = obj:FindFirstChild("Handle")
    if handle and handle:IsA("BasePart") then
        return handle
    end
    if obj:IsA("Model") then
        if obj.PrimaryPart and obj.PrimaryPart:IsA("BasePart") then
            return obj.PrimaryPart
        end
        return obj:FindFirstChildWhichIsA("BasePart")
    end
    return obj:FindFirstChildWhichIsA("BasePart")
end

local function isPlayerOwnedObject(obj)
    local cur = obj and obj.Parent
    while cur and cur ~= Workspace do
        if cur:IsA("Backpack") or cur:IsA("Player") then
            return true
        end
        if cur:IsA("Model") and Players:GetPlayerFromCharacter(cur) then
            return true
        end
        cur = cur.Parent
    end
    return false
end

local function isSpawnedFruit(obj)
    if not obj or not obj.Parent then
        return false
    end
    if not (obj:IsA("Tool") or obj:IsA("Model")) then
        return false
    end
    if isPlayerOwnedObject(obj) then
        return false
    end

    local lowerName = string.lower(obj.Name or "")
    local looksLikeFruit = string.find(lowerName, "fruit", 1, true) ~= nil
        or obj:FindFirstChild("Fruit") ~= nil
        or obj:GetAttribute("OriginalName") ~= nil
        or obj:GetAttribute("FruitName") ~= nil

    if not looksLikeFruit then
        return false
    end

    return getFruitPart(obj) ~= nil
end

local function resolveFruitName(obj)
    local attr = obj:GetAttribute("OriginalName") or obj:GetAttribute("FruitName")
    if type(attr) == "string" and #attr > 0 then
        return attr
    end
    local nameVal = obj:FindFirstChild("FruitName") or obj:FindFirstChild("OriginalName")
    if nameVal and nameVal:IsA("StringValue") and #nameVal.Value > 0 then
        return nameVal.Value
    end
    local trimmed = (obj.Name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #trimmed == 0 or string.lower(trimmed) == "fruit" then
        return "Trái Ác Quỷ"
    end
    return trimmed
end

function FruitESP.Build(tabOrProxy, ctx)
    local Core = ctx.Core
    local Components = ctx.Components
    local Library = ctx.WindUI or ctx.Library
    local localPlr = Players.LocalPlayer

    local tab = (type(tabOrProxy) == "table" and tabOrProxy._container) or tabOrProxy

    local cfg = {}
    for k, v in pairs(DEFAULT_CFG) do
        cfg[k] = v
    end
    local okLoad, saved = Core.SafeReadJson(CONFIG_PATH, nil)
    if okLoad and type(saved) == "table" and tonumber(saved.ConfigVersion) == DEFAULT_CFG.ConfigVersion then
        for k, v in pairs(DEFAULT_CFG) do
            if saved[k] ~= nil and type(saved[k]) == type(v) then
                cfg[k] = saved[k]
            end
        end
    end

    local function saveCfg()
        cfg.ConfigVersion = DEFAULT_CFG.ConfigVersion
        Core.SafeWriteJson(CONFIG_PATH, cfg)
    end

    local tracked = {}
    local notifiedFruits = {}
    local activeCount = 0
    local uiDirty = true
    local lastScanAt = 0
    local lastUiAt = 0

    Components.Section(tab, Core, "Định Vị Trái Ác Quỷ (ESP Fruit)")
    local statusCard = Components.Paragraph(tab, Core, "TRẠNG THÁI ESP FRUIT", "")

    local function refreshUI()
        Components.UpdateParagraph(
            statusCard,
            Core,
            string.format("ESP FRUIT: %s", cfg.Enabled and "BẬT" or "TẮT"),
            string.format("Đang phát hiện: %d trái  |  Phạm vi: Toàn Bản Đồ", activeCount)
        )
    end

    local function destroyEntry(fruitObj)
        local entry = tracked[fruitObj]
        if not entry then
            return
        end
        tracked[fruitObj] = nil
        if entry.Billboard then
            pcall(function() entry.Billboard:Destroy() end)
        end
    end

    local function clearAll()
        local list = {}
        for obj in pairs(tracked) do
            table.insert(list, obj)
        end
        for _, obj in ipairs(list) do
            destroyEntry(obj)
        end
        if activeCount ~= 0 then
            activeCount = 0
            uiDirty = true
        end
    end

    local function createBillboard(adornee)
        local safeParent = Core.GetSafeGuiParent()
        local bb = Instance.new("BillboardGui")
        bb.Name = Core.RandomTagName()
        bb.AlwaysOnTop = true
        bb.MaxDistance = math.huge
        bb.Size = UDim2.fromOffset(190, 34)
        bb.StudsOffset = Vector3.new(0, 2.5, 0)
        bb.Adornee = adornee
        bb.Parent = safeParent
        Core.TrackInstance(bb)

        local titleLbl = Instance.new("TextLabel")
        titleLbl.Name = "FruitTitle"
        titleLbl.Size = UDim2.new(1, 0, 0, 16)
        titleLbl.Position = UDim2.fromOffset(0, 0)
        titleLbl.BackgroundTransparency = 1
        titleLbl.Font = Enum.Font.GothamBold
        titleLbl.TextSize = 12
        titleLbl.TextColor3 = Color3.fromRGB(251, 191, 36)
        titleLbl.TextStrokeTransparency = 0.15
        titleLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
        titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
        titleLbl.Text = ""
        titleLbl.Parent = bb

        local distLbl = Instance.new("TextLabel")
        distLbl.Name = "FruitDist"
        distLbl.Size = UDim2.new(1, 0, 0, 14)
        distLbl.Position = UDim2.fromOffset(0, 16)
        distLbl.BackgroundTransparency = 1
        distLbl.Font = Enum.Font.GothamSemibold
        distLbl.TextSize = 10.5
        distLbl.TextColor3 = Color3.fromRGB(196, 181, 253)
        distLbl.TextStrokeTransparency = 0.15
        distLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
        distLbl.Text = ""
        distLbl.Parent = bb

        return bb, titleLbl, distLbl
    end

    Components.Toggle(tab, Core, "Bật ESP Trái Ác Quỷ", "Tự động định vị tất cả trái ác quỷ trên toàn bản đồ", cfg.Enabled, function(v)
        cfg.Enabled = v
        if not v then
            clearAll()
        end
        saveCfg()
        uiDirty = true
    end)

    Components.Toggle(tab, Core, "Thông Báo Khi Có Trái", "Gửi thông báo ngay khi phát hiện trái ác quỷ trên bản đồ", cfg.NotifyOnSpawn, function(v)
        cfg.NotifyOnSpawn = v
        saveCfg()
    end)

    local knownFruits = {}
    local watchedContainers = {}

    local function watchFruitContainer(container)
        if not container or watchedContainers[container] then
            return
        end
        watchedContainers[container] = true
        for _, child in ipairs(container:GetChildren()) do
            if isSpawnedFruit(child) then
                knownFruits[child] = true
            end
        end
        Core.Connect(container.ChildAdded, function(child)
            if isSpawnedFruit(child) then
                knownFruits[child] = true
            end
        end)
        Core.Connect(container.ChildRemoved, function(child)
            knownFruits[child] = nil
        end)
    end

    watchFruitContainer(Workspace)
    local initFruitsFolder = Workspace:FindFirstChild("Fruits")
    if initFruitsFolder then
        watchFruitContainer(initFruitsFolder)
    end
    Core.Connect(Workspace.ChildAdded, function(child)
        if child.Name == "Fruits" then
            watchFruitContainer(child)
        end
    end)

    Core.Connect(RunService.Heartbeat, function()
        if Core.State.Disposed then
            return
        end
        local now = os.clock()
        if not cfg.Enabled then
            if uiDirty and (now - lastUiAt) >= 0.25 then
                uiDirty = false
                lastUiAt = now
                refreshUI()
            end
            return
        end

        if (now - lastScanAt) >= 0.35 then
            lastScanAt = now
            local char = localPlr and localPlr.Character
            local lRoot = char and char:FindFirstChild("HumanoidRootPart")
            local cam = Workspace.CurrentCamera
            local refPos = (lRoot and lRoot:IsA("BasePart") and lRoot.Position)
                or (cam and cam.CFrame.Position)
                or Vector3.zero

            local validFruits = {}
            local staleFruits = {}
            local count = 0

            for fruitObj in pairs(knownFruits) do
                if not fruitObj.Parent or not isSpawnedFruit(fruitObj) then
                    table.insert(staleFruits, fruitObj)
                else
                    local part = getFruitPart(fruitObj)
                    if part then
                        local dist = (refPos - part.Position).Magnitude
                        validFruits[fruitObj] = true
                        count += 1
                        local fName = resolveFruitName(fruitObj)

                        if cfg.NotifyOnSpawn and not notifiedFruits[fruitObj] then
                            notifiedFruits[fruitObj] = true
                            Components.Notify(
                                Library,
                                Core,
                                "ESP Fruit",
                                string.format("Phát hiện %s cách %dm!", fName, math.floor(dist)),
                                4
                            )
                        end

                        local entry = tracked[fruitObj]
                        if not entry or entry.Part ~= part or not entry.Billboard or not entry.Billboard.Parent then
                            destroyEntry(fruitObj)
                            local bb, titleLbl, distLbl = createBillboard(part)
                            entry = {
                                Part = part,
                                Billboard = bb,
                                TitleLabel = titleLbl,
                                DistLabel = distLbl,
                                LastTitle = nil,
                                LastDist = nil,
                            }
                            tracked[fruitObj] = entry
                        end

                        local nextTitle = "[FRUIT] " .. fName
                        if entry.LastTitle ~= nextTitle then
                            entry.LastTitle = nextTitle
                            entry.TitleLabel.Text = nextTitle
                        end
                        local nextDist = string.format("%dm", math.floor(dist))
                        if entry.LastDist ~= nextDist then
                            entry.LastDist = nextDist
                            entry.DistLabel.Text = nextDist
                        end
                    end
                end
            end

            for _, stale in ipairs(staleFruits) do
                knownFruits[stale] = nil
            end

            local toRemove = {}
            for obj in pairs(tracked) do
                if not validFruits[obj] then
                    table.insert(toRemove, obj)
                end
            end
            for _, obj in ipairs(toRemove) do
                destroyEntry(obj)
            end

            for obj in pairs(notifiedFruits) do
                if not obj.Parent then
                    notifiedFruits[obj] = nil
                end
            end

            if count ~= activeCount then
                activeCount = count
                uiDirty = true
            end
        end

        if uiDirty and (now - lastUiAt) >= 0.25 then
            uiDirty = false
            lastUiAt = now
            refreshUI()
        end
    end)

    Core.OnCleanup(function()
        clearAll()
        table.clear(notifiedFruits)
        table.clear(knownFruits)
        table.clear(watchedContainers)
    end)

    refreshUI()
    Core.SetModuleStatus("FruitESP", true, "Đã tải v2 (ESP Fruit Toàn Map)")
end

return FruitESP
