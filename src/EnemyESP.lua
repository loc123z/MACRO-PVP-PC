--[[
    ZEN HUB - EnemyESP.lua
    Trách nhiệm: Định vị người chơi đối địch (ESP / Map Locator) hiển thị Tên, Khoảng cách, Bounty và trạng thái Ken (Haki Quan Sát).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local EnemyESP = {}

local CONFIG_PATH = "ZenHub/enemy_esp_cfg.json"

local MAX_HIGHLIGHTS = 6

local DEFAULT_CFG = {
    ConfigVersion = 1,
    Enabled = false,
    WholeMap = false,
    MaxDistance = 800,
    IgnoreTeammates = true,
    ShowHighlight = false,
    ShowTracer = false,
}

local function isValidCharacter(model)
    if not model or not model.Parent then
        return false, nil, nil
    end
    local hum = model:FindFirstChildOfClass("Humanoid")
    local root = model:FindFirstChild("HumanoidRootPart")
    if not hum or not root or not root:IsA("BasePart") then
        return false, nil, nil
    end
    if hum.Health <= 0 then
        return false, nil, nil
    end
    return true, hum, root
end

local function isTeammate(localPlr, targetPlr)
    if not localPlr or not targetPlr then
        return false
    end
    local okAlly, isAlly = pcall(function()
        return localPlr:HasTag("Ally" .. targetPlr.Name) and targetPlr:HasTag("Ally" .. localPlr.Name)
    end)
    if okAlly and isAlly then
        return true
    end
    local t1 = localPlr.Team and localPlr.Team.Name or nil
    local t2 = targetPlr.Team and targetPlr.Team.Name or nil
    if t1 == "Pirates" or t1 == "Marines" or t2 == "Pirates" or t2 == "Marines" then
        return (t1 == "Marines" and t2 == "Marines")
    end
    if localPlr.Neutral or targetPlr.Neutral then
        return false
    end
    if localPlr.Team ~= nil and targetPlr.Team ~= nil and localPlr.Team == targetPlr.Team then
        return true
    end
    if localPlr.TeamColor ~= nil and targetPlr.TeamColor ~= nil and localPlr.TeamColor == targetPlr.TeamColor then
        return true
    end
    return false
end

local function formatBounty(val)
    local num = tonumber(val)
    if not num then
        return "?"
    end
    if num >= 1000000 then
        return string.format("%.1fM", num / 1000000)
    elseif num >= 1000 then
        return string.format("%.0fK", num / 1000)
    end
    return tostring(math.floor(num))
end

local function readPlayerBounty(plr)
    local ls = plr:FindFirstChild("leaderstats")
    if ls then
        local stat = ls:FindFirstChild("Bounty/Honor")
            or ls:FindFirstChild("Bounty")
            or ls:FindFirstChild("Honor")
        if stat and stat:IsA("ValueBase") then
            return formatBounty(stat.Value)
        end
    end
    local attr = plr:GetAttribute("Bounty") or plr:GetAttribute("Honor")
    if attr ~= nil then
        return formatBounty(attr)
    end
    return "?"
end

local function readPlayerLevel(plr)
    local data = plr:FindFirstChild("Data")
    if data then
        local lvl = data:FindFirstChild("Level")
        if lvl and lvl:IsA("ValueBase") and tonumber(lvl.Value) then
            return tostring(math.floor(tonumber(lvl.Value)))
        end
    end
    local ls = plr:FindFirstChild("leaderstats")
    if ls then
        local lvl = ls:FindFirstChild("Level")
        if lvl and lvl:IsA("ValueBase") and tonumber(lvl.Value) then
            return tostring(math.floor(tonumber(lvl.Value)))
        end
    end
    local attr = plr:GetAttribute("Level")
    if tonumber(attr) then
        return tostring(math.floor(tonumber(attr)))
    end
    return "?"
end

local function readKenStatus(plr, char)
    local kenOn = (plr:GetAttribute("KenActive") == true)
        or (char and char:GetAttribute("KenActive") == true)
        or (plr:GetAttribute("ObservationActive") == true)
        or (char and char:GetAttribute("ObservationActive") == true)
        or (char and char:FindFirstChild("Ken") ~= nil)

    local dodges = plr:GetAttribute("KenDodgesLeft")
        or (char and char:GetAttribute("KenDodgesLeft"))
        or plr:GetAttribute("DodgesLeft")
        or (char and char:GetAttribute("DodgesLeft"))

    local maxDodges = tonumber(
        plr:GetAttribute("KenMaxDodges")
        or (char and char:GetAttribute("KenMaxDodges"))
    ) or 9

    local kenText = kenOn and "KEN ON" or "KEN OFF"
    if dodges ~= nil and tonumber(dodges) ~= nil then
        return kenOn, string.format("%s • %d/%d", kenText, math.max(0, math.floor(tonumber(dodges))), maxDodges)
    end
    return kenOn, string.format("%s • ?/%d", kenText, maxDodges)
end

function EnemyESP.Build(tab, ctx)
    local Core = ctx.Core
    local Components = ctx.Components
    local localPlr = Players.LocalPlayer

    local cfg = {}
    for k, v in pairs(DEFAULT_CFG) do
        cfg[k] = v
    end
    local okLoad, saved = Core.SafeReadJson(CONFIG_PATH, nil)
    if okLoad and type(saved) == "table" and tonumber(saved.ConfigVersion) == DEFAULT_CFG.ConfigVersion then
        for k, v in pairs(saved) do
            if cfg[k] ~= nil and type(v) == type(cfg[k]) then
                cfg[k] = v
            end
        end
    end

    local function saveCfg()
        cfg.ConfigVersion = DEFAULT_CFG.ConfigVersion
        Core.SafeWriteJson(CONFIG_PATH, cfg)
    end

    local isMobileClient = Core.IsMobileClient()
    local hasDrawing = (not isMobileClient) and ((type(Drawing) == "table" or type(Drawing) == "userdata") and type(Drawing.new) == "function")
    local tracerGuiOverlay = nil
    local highlightPool = {}
    local tracked = {} -- [Player] = { Character, Root, Billboard, NameLabel, InfoLabel, Tracer }
    local activeCount = 0
    local uiDirty = true

    local function getOverlayParent()
        return Core.GetSafeGuiParent()
    end

    local function ensureTracerGui()
        if tracerGuiOverlay and tracerGuiOverlay.Parent then
            return tracerGuiOverlay
        end
        local parent = getOverlayParent()
        if not parent then
            return nil
        end
        local gui = Instance.new("ScreenGui")
        gui.Name = Core.RandomTagName()
        gui.IgnoreGuiInset = true
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 9
        gui.Parent = parent
        Core.TrackInstance(gui)
        tracerGuiOverlay = gui
        return gui
    end

    local function destroyTracer(tracer)
        if not tracer then
            return
        end
        if tracer.Kind == "Drawing" and tracer.Obj then
            pcall(function() tracer.Obj:Remove() end)
        elseif tracer.Kind == "Gui" and tracer.Obj then
            pcall(function() tracer.Obj:Destroy() end)
        end
    end

    local statusCard = Components.Paragraph(tab, Core, "TRẠNG THÁI ĐỊNH VỊ ĐỊCH (ESP)", "")

    local function refreshUI()
        local modeText = cfg.WholeMap and "Toàn Map" or string.format("%d studs", cfg.MaxDistance)
        Components.UpdateParagraph(
            statusCard,
            Core,
            string.format("TRẠNG THÁI ESP: %s (F4)", cfg.Enabled and "BẬT" or "TẮT"),
            string.format(
                "Đang theo dõi: %d đối thủ\nPhạm vi: %s  |  Highlight: %s  |  Tracer: %s",
                activeCount,
                modeText,
                cfg.ShowHighlight and "BẬT" or "TẮT",
                cfg.ShowTracer and "BẬT" or "TẮT"
            )
        )
    end

    local function destroyEntry(plr)
        local entry = tracked[plr]
        if not entry then
            return
        end
        tracked[plr] = nil
        if entry.Billboard then
            pcall(function() entry.Billboard:Destroy() end)
        end
        if entry.Tracer then
            destroyTracer(entry.Tracer)
        end
    end

    local function disableAllPooledHighlights()
        for i = 1, #highlightPool do
            local hl = highlightPool[i]
            if hl and hl.Parent then
                if hl.Enabled then hl.Enabled = false end
                if hl.Adornee ~= nil then hl.Adornee = nil end
            end
        end
    end

    local function clearAll()
        local list = {}
        for plr in pairs(tracked) do
            table.insert(list, plr)
        end
        for _, plr in ipairs(list) do
            destroyEntry(plr)
        end
        disableAllPooledHighlights()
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
        bb.Size = UDim2.fromOffset(170, 40)
        bb.StudsOffset = Vector3.new(0, 3.2, 0)
        bb.Adornee = adornee
        bb.Parent = safeParent
        Core.TrackInstance(bb)

        local container = Instance.new("Frame")
        container.Name = "Container"
        container.Size = UDim2.fromScale(1, 1)
        container.BackgroundTransparency = 1
        container.BorderSizePixel = 0
        container.Parent = bb

        local nameLbl = Instance.new("TextLabel")
        nameLbl.Name = "NameLabel"
        nameLbl.Size = UDim2.new(1, 0, 0, 14)
        nameLbl.Position = UDim2.fromOffset(0, 0)
        nameLbl.BackgroundTransparency = 1
        nameLbl.Font = Enum.Font.GothamBold
        nameLbl.TextScaled = false
        nameLbl.TextSize = 11
        nameLbl.TextColor3 = Color3.fromRGB(245, 243, 255)
        nameLbl.TextStrokeTransparency = 0.15
        nameLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
        nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
        nameLbl.Text = ""
        nameLbl.Parent = container

        local bountyLbl = Instance.new("TextLabel")
        bountyLbl.Name = "BountyLabel"
        bountyLbl.Size = UDim2.new(1, 0, 0, 12)
        bountyLbl.Position = UDim2.fromOffset(0, 14)
        bountyLbl.BackgroundTransparency = 1
        bountyLbl.Font = Enum.Font.GothamSemibold
        bountyLbl.TextScaled = false
        bountyLbl.TextSize = 10
        bountyLbl.TextColor3 = Color3.fromRGB(250, 204, 21)
        bountyLbl.TextStrokeTransparency = 0.15
        bountyLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
        bountyLbl.TextTruncate = Enum.TextTruncate.AtEnd
        bountyLbl.Text = ""
        bountyLbl.Parent = container

        local kenLbl = Instance.new("TextLabel")
        kenLbl.Name = "KenLabel"
        kenLbl.Size = UDim2.new(1, 0, 0, 12)
        kenLbl.Position = UDim2.fromOffset(0, 26)
        kenLbl.BackgroundTransparency = 1
        kenLbl.Font = Enum.Font.GothamSemibold
        kenLbl.TextScaled = false
        kenLbl.TextSize = 10
        kenLbl.TextColor3 = Color3.fromRGB(0, 229, 255)
        kenLbl.TextStrokeTransparency = 0.15
        kenLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
        kenLbl.TextTruncate = Enum.TextTruncate.AtEnd
        kenLbl.Text = ""
        kenLbl.Parent = container

        return bb, nameLbl, bountyLbl, kenLbl
    end

    local function createHighlight(char)
        local safeParent = Core.GetSafeGuiParent()
        if not safeParent then
            return nil
        end
        local okHl, hl = pcall(function()
            local h = Instance.new("Highlight")
            h.Name = Core.RandomTagName()
            h.Adornee = char
            h.FillColor = Color3.fromRGB(168, 85, 247)
            h.OutlineColor = Color3.fromRGB(0, 229, 255)
            h.FillTransparency = 0.72
            h.OutlineTransparency = 0.15
            h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
            h.Parent = safeParent
            return h
        end)
        if okHl and hl then
            Core.TrackInstance(hl)
            return hl
        end
        return nil
    end

    local function createTracer()
        if hasDrawing then
            local ok, line = pcall(Drawing.new, "Line")
            if ok and line then
                line.Color = Color3.fromRGB(0, 229, 255)
                line.Thickness = 1.4
                line.Transparency = 0.8
                line.Visible = false
                return { Kind = "Drawing", Obj = line }
            end
        end
        local gui = ensureTracerGui()
        if gui then
            local lineFrame = Instance.new("Frame")
            lineFrame.Name = Core.RandomTagName()
            lineFrame.AnchorPoint = Vector2.new(0.5, 0.5)
            lineFrame.Position = UDim2.fromOffset(0, 0)
            lineFrame.Size = UDim2.fromOffset(1, 2)
            lineFrame.BorderSizePixel = 0
            lineFrame.BackgroundColor3 = Color3.fromRGB(0, 229, 255)
            lineFrame.BackgroundTransparency = 0.2
            lineFrame.Visible = false
            lineFrame.Parent = gui
            return { Kind = "Gui", Obj = lineFrame }
        end
        return nil
    end

    -- UI Controls
    local enableToggle = Components.Toggle(tab, Core, "Bật Định Vị Địch (ESP)", "Bật/tắt định vị người chơi đối địch trên bản đồ (phím tắt F4)", cfg.Enabled, function(v)
        cfg.Enabled = v
        if not v then
            clearAll()
        end
        saveCfg()
        uiDirty = true
    end)

    Components.Toggle(tab, Core, "Định Vị Toàn Map", "Hiển thị tất cả đối thủ trên toàn bản đồ, bỏ qua giới hạn khoảng cách", cfg.WholeMap, function(v)
        cfg.WholeMap = v
        saveCfg()
        uiDirty = true
    end)

    Components.Slider(tab, Core, "Khoảng Cách Định Vị (studs)", "Khoảng cách tối đa hiển thị ESP khi tắt Định Vị Toàn Map", 100, 5000, cfg.MaxDistance, 50, function(v)
        cfg.MaxDistance = v
        saveCfg()
        uiDirty = true
    end)

    Components.Toggle(tab, Core, "Bỏ Qua Đồng Đội", "Không hiển thị ESP đối với đồng đội / đồng minh", cfg.IgnoreTeammates, function(v)
        cfg.IgnoreTeammates = v
        saveCfg()
    end)

    Components.Toggle(tab, Core, "Hiện Khung Highlight", "Tô sáng viền và thân nhân vật đối thủ xuyên tường", cfg.ShowHighlight, function(v)
        cfg.ShowHighlight = v
        if not v then
            for _, entry in pairs(tracked) do
                if entry.Highlight then
                    pcall(function() entry.Highlight:Destroy() end)
                    entry.Highlight = nil
                end
            end
        end
        saveCfg()
        uiDirty = true
    end)

    Components.Toggle(tab, Core, "Hiện Đường Kẻ (Tracer)", "Vẽ đường kẻ từ màn hình tới vị trí đối thủ", cfg.ShowTracer, function(v)
        cfg.ShowTracer = v
        if not v then
            for _, entry in pairs(tracked) do
                if entry.Tracer then
                    destroyTracer(entry.Tracer)
                    entry.Tracer = nil
                end
            end
        end
        saveCfg()
        uiDirty = true
    end)

    -- Hotkey F4
    Core.Connect(UserInputService.InputBegan, function(input)
        if Core.State.Disposed or UserInputService:GetFocusedTextBox() then
            return
        end
        if input.KeyCode == Enum.KeyCode.F4 then
            cfg.Enabled = not cfg.Enabled
            if enableToggle and type(enableToggle.Set) == "function" then
                pcall(function() enableToggle:Set(cfg.Enabled) end)
            end
            if not cfg.Enabled then
                clearAll()
            end
            saveCfg()
            uiDirty = true
        end
    end)

    Core.Connect(Players.PlayerRemoving, function(plr)
        destroyEntry(plr)
    end)

    local lastScanAt = 0
    local lastUiAt = 0

    Core.Connect(RunService.Heartbeat, function()
        if Core.State.Disposed then
            return
        end

        local now = os.clock()
        if not cfg.Enabled then
            if next(tracked) ~= nil then
                clearAll()
            end
            if uiDirty and (now - lastUiAt) >= 0.25 then
                uiDirty = false
                lastUiAt = now
                refreshUI()
            end
            return
        end

        if (now - lastScanAt) >= 0.15 then
            lastScanAt = now

            local _, _, localRoot = isValidCharacter(localPlr.Character)
            local validPlayers = {}
            local count = 0

            for _, plr in ipairs(Players:GetPlayers()) do
                if plr ~= localPlr then
                    local skipTeam = cfg.IgnoreTeammates and isTeammate(localPlr, plr)
                    if not skipTeam then
                        local char = plr.Character
                        local alive, _, root = isValidCharacter(char)
                        if alive and root then
                            local dist = localRoot and (localRoot.Position - root.Position).Magnitude or 0
                            local inRange = cfg.WholeMap or (not localRoot) or (dist <= cfg.MaxDistance)
                            if inRange then
                                validPlayers[plr] = true
                                count += 1

                                local entry = tracked[plr]
                                if entry and entry.Character ~= char then
                                    destroyEntry(plr)
                                    entry = nil
                                end

                                if not entry then
                                    local adornee = char:FindFirstChild("Head") or root
                                    if not adornee or not adornee:IsA("BasePart") then
                                        adornee = root
                                    end
                                    local bb, nameLbl, bountyLbl, kenLbl = createBillboard(adornee)
                                    entry = {
                                        Character = char,
                                        Root = root,
                                        Billboard = bb,
                                        NameLabel = nameLbl,
                                        BountyLabel = bountyLbl,
                                        KenLabel = kenLbl,
                                        Highlight = nil,
                                        Dist = dist,
                                        Tracer = cfg.ShowTracer and createTracer() or nil,
                                    }
                                    tracked[plr] = entry
                                end

                                entry.Dist = dist

                                if cfg.ShowTracer and not entry.Tracer then
                                    entry.Tracer = createTracer()
                                elseif not cfg.ShowTracer and entry.Tracer then
                                    destroyTracer(entry.Tracer)
                                    entry.Tracer = nil
                                end

                                local levelStr = readPlayerLevel(plr)
                                local bountyText = readPlayerBounty(plr)
                                local kenOn, kenText = readKenStatus(plr, char)

                                local nameTxt = string.format("%s - %dm - Lv %s", plr.Name, math.floor(dist), levelStr)
                                if entry.LastName ~= nameTxt then
                                    entry.LastName = nameTxt
                                    entry.NameLabel.Text = nameTxt
                                end
                                if entry.LastBounty ~= bountyText then
                                    entry.LastBounty = bountyText
                                    entry.BountyLabel.Text = bountyText
                                end
                                if entry.LastKen ~= kenText then
                                    entry.LastKen = kenText
                                    entry.KenLabel.Text = kenText
                                end
                                local kenFlag = kenOn and true or false
                                if entry.LastKenOn ~= kenFlag then
                                    entry.LastKenOn = kenFlag
                                    entry.KenLabel.TextColor3 = kenFlag
                                        and Color3.fromRGB(250, 204, 21)
                                        or Color3.fromRGB(0, 229, 255)
                                end
                            end
                        end
                    end
                end
            end

            -- Giới hạn Highlight cho 6 người gần nhất (dùng pool 6 Highlight, không Instance.new/Destroy liên tục)
            if cfg.ShowHighlight then
                local ranked = {}
                for plr in pairs(tracked) do
                    if validPlayers[plr] then
                        ranked[#ranked + 1] = plr
                    end
                end
                table.sort(ranked, function(a, b)
                    return (tracked[a].Dist or math.huge) < (tracked[b].Dist or math.huge)
                end)
                local usedSlots = math.min(#ranked, MAX_HIGHLIGHTS)
                for i = 1, usedSlots do
                    local entry = tracked[ranked[i]]
                    local hl = highlightPool[i]
                    if not hl or not hl.Parent then
                        hl = createHighlight(entry.Character)
                        highlightPool[i] = hl
                    end
                    if hl then
                        if hl.Adornee ~= entry.Character then
                            hl.Adornee = entry.Character
                        end
                        if not hl.Enabled then
                            hl.Enabled = true
                        end
                    end
                end
                for i = usedSlots + 1, #highlightPool do
                    local hl = highlightPool[i]
                    if hl and hl.Parent then
                        if hl.Enabled then hl.Enabled = false end
                        if hl.Adornee ~= nil then hl.Adornee = nil end
                    end
                end
            else
                disableAllPooledHighlights()
            end

            local toRemove = {}
            for plr in pairs(tracked) do
                if not validPlayers[plr] then
                    table.insert(toRemove, plr)
                end
            end
            for _, plr in ipairs(toRemove) do
                destroyEntry(plr)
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

    Core.Connect(RunService.RenderStepped, function()
        if Core.State.Disposed or not cfg.Enabled or not cfg.ShowTracer then
            return
        end
        local cam = Workspace.CurrentCamera
        if not cam then
            return
        end
        local vpSize = cam.ViewportSize
        local fromPos = Vector2.new(vpSize.X * 0.5, vpSize.Y * 0.92)

        for _, entry in pairs(tracked) do
            local tracer = entry.Tracer
            local root = entry.Root
            if tracer and tracer.Obj and root and root.Parent then
                local vp, onScreen = cam:WorldToViewportPoint(root.Position)
                if onScreen and vp.Z > 0 then
                    local toPos = Vector2.new(vp.X, vp.Y)
                    if tracer.Kind == "Drawing" then
                        tracer.Obj.From = fromPos
                        tracer.Obj.To = toPos
                        tracer.Obj.Visible = true
                    elseif tracer.Kind == "Gui" then
                        local delta = toPos - fromPos
                        local mid = (fromPos + toPos) * 0.5
                        tracer.Obj.Position = UDim2.fromOffset(mid.X, mid.Y)
                        tracer.Obj.Size = UDim2.fromOffset(math.max(1, delta.Magnitude), 2)
                        tracer.Obj.Rotation = math.deg(math.atan2(delta.Y, delta.X))
                        tracer.Obj.Visible = true
                    end
                else
                    if tracer.Kind == "Drawing" then
                        tracer.Obj.Visible = false
                    elseif tracer.Kind == "Gui" then
                        tracer.Obj.Visible = false
                    end
                end
            elseif tracer and tracer.Obj then
                if tracer.Kind == "Drawing" then
                    tracer.Obj.Visible = false
                elseif tracer.Kind == "Gui" then
                    tracer.Obj.Visible = false
                end
            end
        end
    end)

    Core.OnCleanup(function()
        clearAll()
        for i = 1, #highlightPool do
            local hl = highlightPool[i]
            if hl then
                pcall(function() hl:Destroy() end)
            end
        end
        table.clear(highlightPool)
        if tracerGuiOverlay then
            pcall(function() tracerGuiOverlay:Destroy() end)
            tracerGuiOverlay = nil
        end
    end)

    refreshUI()
    Core.SetModuleStatus("EnemyESP", true, "Đã tải v1 (ESP + Bounty + Ken)")
end

return EnemyESP
