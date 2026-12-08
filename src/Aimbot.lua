--[[
    ZEN HUB - Aimbot.lua
    Trách nhiệm: Aimbot chuyên dụng cho PvP Blox Fruits (Silent Aim + Face On Cast + Dự đoán chuyển động + FOV/Target Lock).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local StatsService = game:GetService("Stats")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Aimbot = {}

local CONFIG_PATH = "ZenHub/aimbot_cfg.json"

local AIM_PART = "HumanoidRootPart"

local DEFAULT_CFG = {
    ConfigVersion = 2,
    Enabled = true,
    AimMode = "Khóa liên tục", -- "Khóa liên tục" | "Khi dùng chiêu / Click"
    TargetPriority = "Gần nhất (360°)", -- "Gần nhất (360°)" | "Gần tâm chuột nhất"
    AimRange = 600,
    FOVRadius = 260,
    ShowFOV = false,
    SilentAim = true,
    FaceTargetOnCast = true,
    PredictMovement = false,
    PredictStrength = 1.0,
    IgnoreTeammates = true,
    TargetMode = "Chỉ người chơi",
    ShowTracer = true,
    ShowPredictDot = true,
    HitboxEnabled = false,
    HitboxSize = 20,
    HitboxTransparency = 0.75,
}

local SKILL_KEYS = {
    [Enum.KeyCode.Z] = true,
    [Enum.KeyCode.X] = true,
    [Enum.KeyCode.C] = true,
    [Enum.KeyCode.V] = true,
    [Enum.KeyCode.F] = true,
    [Enum.KeyCode.R] = true,
}

local cachedPingSec = 0.06
local lastPingReadAt = 0

local function getLivePingSec()
    local now = os.clock()
    if (now - lastPingReadAt) < 0.50 then
        return cachedPingSec
    end
    lastPingReadAt = now
    local ok, pingMs = pcall(function()
        return StatsService.Network.ServerStatsItem["Data Ping"]:GetValue()
    end)
    if ok and type(pingMs) == "number" and pingMs > 0 then
        cachedPingSec = math.clamp(pingMs / 1000, 0.02, 0.16)
    else
        cachedPingSec = 0.06
    end
    return cachedPingSec
end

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

local function buildAimCFrame(aimPos, originPos)
    if originPos then
        local dir = aimPos - originPos
        if dir.Magnitude > 0.05 then
            return CFrame.lookAt(aimPos, aimPos + dir.Unit)
        end
    end
    return CFrame.new(aimPos)
end

local function getEquippedTool(char)
    if not char then
        return nil
    end
    for _, child in ipairs(char:GetChildren()) do
        if child:IsA("Tool") then
            return child
        end
    end
    return nil
end

local function setHitboxProps(root, size, transp)
    root.CanCollide = false
    root.Size = size
    root.Transparency = transp
end

function Aimbot.Build(tab, ctx)
    local Core = ctx.Core
    local Components = ctx.Components
    local localPlr = Players.LocalPlayer

    -- true nếu người chơi đang trong SafeZone / ForceField / tắt PvP / Neutral / < Lv20 (không được khóa)
    local function isPvpBlocked(plr, char, root)
        if not plr or not char then
            return false
        end
        return Core.IsPvpBlocked(localPlr, plr, char, root, { checkLocalUi = true })
    end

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
    cfg.PredictMovement = false
    cfg.AimRange = math.clamp(tonumber(cfg.AimRange) or DEFAULT_CFG.AimRange, 30, 2500)
    cfg.HitboxSize = math.clamp(tonumber(cfg.HitboxSize) or DEFAULT_CFG.HitboxSize, 6, 60)
    cfg.HitboxTransparency = math.clamp(tonumber(cfg.HitboxTransparency) or DEFAULT_CFG.HitboxTransparency, 0.0, 1.0)
    if cfg.AimMode == "Always Lock" then
        cfg.AimMode = "Khóa liên tục"
    elseif cfg.AimMode == "On Skill / Click" then
        cfg.AimMode = "Khi dùng chiêu / Click"
    end
    if cfg.TargetPriority == "Closest To Crosshair" then
        cfg.TargetPriority = "Gần tâm chuột nhất"
    elseif cfg.TargetPriority == "Nearest Distance" or cfg.TargetPriority == "Khoảng cách gần nhất" then
        cfg.TargetPriority = "Gần nhất (360°)"
    elseif cfg.TargetPriority == "Lowest HP" then
        cfg.TargetPriority = "Yếu máu nhất"
    end
    if cfg.TargetMode == "Players Only" then
        cfg.TargetMode = "Chỉ người chơi"
    elseif cfg.TargetMode == "Players + Enemies (NPC)" then
        cfg.TargetMode = "Người chơi + Quái (NPC)"
    end

    local genv = type(getgenv) == "function" and getgenv() or {}
    local isMobileClient = Core.IsMobileClient()

    local cachedCharForTool = nil
    local cachedEquippedTool = nil
    local toolAddedConn, toolRemovedConn = nil, nil
    local toolActivatedConn = nil
    local onMobileToolActivated = nil

    local function disconnectToolActivated()
        if toolActivatedConn then
            pcall(function()
                toolActivatedConn:Disconnect()
            end)
            toolActivatedConn = nil
        end
    end

    local function bindToolActivated(tool)
        disconnectToolActivated()
        if not isMobileClient or not tool or not tool:IsA("Tool") then
            return
        end
        toolActivatedConn = Core.Connect(tool.Activated, function()
            if type(onMobileToolActivated) == "function" then
                onMobileToolActivated()
            end
        end)
    end

    local function bindCharToolCache(char)
        if toolAddedConn then pcall(function() toolAddedConn:Disconnect() end) toolAddedConn = nil end
        if toolRemovedConn then pcall(function() toolRemovedConn:Disconnect() end) toolRemovedConn = nil end
        disconnectToolActivated()
        cachedCharForTool = char
        cachedEquippedTool = getEquippedTool(char)
        bindToolActivated(cachedEquippedTool)
        if char then
            toolAddedConn = Core.Connect(char.ChildAdded, function(c)
                if c:IsA("Tool") then
                    cachedEquippedTool = c
                    bindToolActivated(c)
                end
            end)
            toolRemovedConn = Core.Connect(char.ChildRemoved, function(c)
                if c == cachedEquippedTool then
                    cachedEquippedTool = getEquippedTool(char)
                    bindToolActivated(cachedEquippedTool)
                end
            end)
        end
    end
    bindCharToolCache(localPlr.Character)
    Core.Connect(localPlr.CharacterAdded, function(newChar)
        bindCharToolCache(newChar)
    end)
    local function getCachedEquippedTool(char)
        if not char then
            return nil
        end
        if char ~= cachedCharForTool then
            bindCharToolCache(char)
        end
        return cachedEquippedTool
    end

    local silentMouse = Core.GetSilentMouse()

    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local okMouseMod, bfMouseTable = pcall(function()
        local mod = ReplicatedStorage:FindFirstChild("Mouse")
        if mod and mod:IsA("ModuleScript") then
            return require(mod)
        end
        return nil
    end)
    if not okMouseMod or type(bfMouseTable) ~= "table" then
        bfMouseTable = nil
    end

    local lastHookAttemptAt = 0
    local function ensureAimbotHooks(force)
        local now = os.clock()
        if not force and (now - lastHookAttemptAt) < 1.5 then
            return
        end
        lastHookAttemptAt = now
        pcall(Core.EnsureSilentAimHooks)
    end
    local function getCrosshairScreenPos(cam)
        if isMobileClient and cam then
            local vp = cam.ViewportSize
            return Vector2.new(vp.X * 0.5, vp.Y * 0.5)
        end
        return UserInputService:GetMouseLocation()
    end

    local motion = {
        Part = nil :: BasePart?,
        PrevVel = Vector3.zero,
        SmoothVel = Vector3.zero,
        Accel = Vector3.zero,
        LastTime = 0,
    }

    local function getPredictedAimPos(targetPart, _localRoot, _isGun)
        return targetPart.Position
    end

    local function applyAimbotSilentTarget(aimPart, char, lRoot, aimPos)
        if not cfg.SilentAim or genv.__ZEN_COMBO_RUNNING then
            return
        end
        if (not genv.__ZEN_MOUSE_HOOK_INSTALLED and not genv.__ZEN_BF_MOUSE_PROXY_TRIED)
            or (not genv.__ZEN_AIMASSIST_HOOKED and not genv.__ZEN_AIMASSIST_TRIED) then
            ensureAimbotHooks(false)
        end
        local cam = Workspace.CurrentCamera
        local originPos = (lRoot and lRoot.Position) or (cam and cam.CFrame.Position) or nil
        genv.__ZEN_AIMBOT_ACTIVE = true
        silentMouse.Owner = "Aimbot"
        silentMouse.Active = true
        silentMouse.TargetPos = aimPos
        silentMouse.TargetPart = aimPart
        silentMouse.OriginPos = originPos
        local aimCf = buildAimCFrame(aimPos, originPos)
        if bfMouseTable and genv.__ZEN_BF_MOUSE_PROXY ~= true then
            bfMouseTable.Hit = aimCf
            bfMouseTable.Target = aimPart
        end
        local eqTool = getCachedEquippedTool(char)
        local mPosVal = eqTool and eqTool:FindFirstChild("MousePos")
        if mPosVal and mPosVal:IsA("Vector3Value") then
            mPosVal.Value = aimPos
        end
        local mCfVal = eqTool and eqTool:FindFirstChild("Mouse")
        if mCfVal and mCfVal:IsA("CFrameValue") then
            mCfVal.Value = aimCf
        end
    end

    local lockedTarget = nil
    local lockedDist = nil
    local lastCastAt = 0
    local uiDirty = true

    local statusCard = Components.Paragraph(tab, Core, "TRẠNG THÁI AIMBOT", "")

    local function saveCfg()
        cfg.ConfigVersion = DEFAULT_CFG.ConfigVersion
        Core.SafeWriteJson(CONFIG_PATH, cfg)
    end

    local function refreshUI()
        local tgtText = "Không có"
        if lockedTarget and lockedTarget.Root and lockedTarget.Root.Parent then
            local hp = lockedTarget.Humanoid and math.floor(lockedTarget.Humanoid.Health) or 0
            local spd = math.floor(lockedTarget.Root.AssemblyLinearVelocity.Magnitude)
            tgtText = string.format("%s (%.1f studs | Máu %d | Tốc độ %d)", tostring(lockedTarget.Name), lockedDist or 0, hp, spd)
        end
        Components.UpdateParagraph(statusCard, Core, string.format("AIMBOT: %s  |  %s", cfg.Enabled and "BẬT (F8)" or "TẮT (F8)", cfg.AimMode), string.format(
            "Mục tiêu đang khóa: %s\nƯu tiên: %s  |  Tầm ngắm: %d  |  FOV: %d",
            tgtText,
            cfg.TargetPriority,
            cfg.AimRange,
            cfg.FOVRadius
        ))
    end

    -- Drawing overlays + Roblox ScreenGui Frame fallback (for Mobile or executors without Drawing)
    local fovCircle, tracerLine, predictDot = nil, nil, nil
    local hasDrawing = (not isMobileClient)
        and (type(Drawing) == "table" or type(Drawing) == "userdata")
        and type(Drawing.new) == "function"
    if hasDrawing then
        local okFov, c = pcall(Drawing.new, "Circle")
        if okFov and c and pcall(function() c.Visible = false end) then
            c.Color = Color3.fromRGB(0, 229, 255)
            c.Thickness = 1.5
            c.NumSides = 48
            c.Filled = false
            c.Transparency = 0.75
            c.Visible = false
            fovCircle = c
        end
        local okTr, l = pcall(Drawing.new, "Line")
        if okTr and l and pcall(function() l.Visible = false end) then
            l.Color = Color3.fromRGB(46, 229, 157)
            l.Thickness = 1.6
            l.Transparency = 0.85
            l.Visible = false
            tracerLine = l
        end
        local okDot, d = pcall(Drawing.new, "Circle")
        if okDot and d and pcall(function() d.Visible = false end) then
            d.Color = Color3.fromRGB(255, 80, 120)
            d.Radius = 5
            d.Thickness = 2
            d.Filled = true
            d.Transparency = 0.9
            d.Visible = false
            predictDot = d
        end
    end

    local overlayGui = nil
    local fallbackFov, fallbackTracer, fallbackDot = nil, nil, nil

    local function ensureOverlayGui()
        if overlayGui and overlayGui.Parent then
            return overlayGui
        end
        local guiParent = Core.GetSafeGuiParent()
        if not guiParent then
            return nil
        end
        local okGui, gui = pcall(function()
            local sg = Instance.new("ScreenGui")
            sg.Name = Core.RandomTagName()
            sg.ResetOnSpawn = false
            sg.IgnoreGuiInset = true
            sg.DisplayOrder = 999
            sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
            sg.Parent = guiParent
            Core.TrackInstance(sg)
            return sg
        end)
        if okGui and gui then
            overlayGui = gui
            return gui
        end
        return nil
    end

    if not fovCircle or not tracerLine or not predictDot then
        local gui = ensureOverlayGui()
        if gui then
            if not fovCircle then
                local f = Instance.new("Frame")
                f.Name = Core.RandomTagName()
                f.AnchorPoint = Vector2.new(0.5, 0.5)
                f.BackgroundTransparency = 1
                f.BorderSizePixel = 0
                f.Visible = false
                f.ZIndex = 1
                f.Parent = gui
                local corner = Instance.new("UICorner")
                corner.CornerRadius = UDim.new(1, 0)
                corner.Parent = f
                local stroke = Instance.new("UIStroke")
                stroke.Color = Color3.fromRGB(0, 229, 255)
                stroke.Thickness = 1.5
                stroke.Transparency = 0.25
                stroke.Parent = f
                fallbackFov = f
            end
            if not tracerLine then
                local tr = Instance.new("Frame")
                tr.Name = Core.RandomTagName()
                tr.AnchorPoint = Vector2.new(0.5, 0.5)
                tr.BackgroundColor3 = Color3.fromRGB(46, 229, 157)
                tr.BackgroundTransparency = 0.15
                tr.BorderSizePixel = 0
                tr.Visible = false
                tr.ZIndex = 2
                tr.Parent = gui
                fallbackTracer = tr
            end
            if not predictDot then
                local dot = Instance.new("Frame")
                dot.Name = Core.RandomTagName()
                dot.AnchorPoint = Vector2.new(0.5, 0.5)
                dot.Size = UDim2.fromOffset(10, 10)
                dot.BackgroundColor3 = Color3.fromRGB(255, 80, 120)
                dot.BackgroundTransparency = 0.1
                dot.BorderSizePixel = 0
                dot.Visible = false
                dot.ZIndex = 3
                dot.Parent = gui
                local corner = Instance.new("UICorner")
                corner.CornerRadius = UDim.new(1, 0)
                corner.Parent = dot
                local stroke = Instance.new("UIStroke")
                stroke.Color = Color3.new(1, 1, 1)
                stroke.Thickness = 1.2
                stroke.Transparency = 0.25
                stroke.Parent = dot
                fallbackDot = dot
            end
        end
    end

    local pinHighlight = nil
    local pinHighlightModel = nil

    local function clearPinHighlight()
        -- Pool: chỉ ẩn (giữ instance trong safeGuiParent), tránh Destroy + Instance.new khi đổi mục tiêu
        if pinHighlight and (pinHighlight.Adornee ~= nil or pinHighlight.Enabled) then
            pcall(function()
                pinHighlight.Adornee = nil
                pinHighlight.Enabled = false
            end)
        end
        pinHighlightModel = nil
    end

    local function createPinHighlight()
        local safeParent = Core.GetSafeGuiParent()
        if not safeParent then
            return nil
        end
        local okHl, hl = pcall(function()
            local h = Instance.new("Highlight")
            h.Name = Core.RandomTagName()
            h.FillColor = Color3.fromRGB(46, 229, 157)
            h.OutlineColor = Color3.fromRGB(0, 229, 255)
            h.FillTransparency = 0.72
            h.OutlineTransparency = 0.10
            h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
            h.Enabled = false
            h.Parent = safeParent
            Core.TrackInstance(h)
            return h
        end)
        if okHl and hl then
            return hl
        end
        return nil
    end

    local function updatePinHighlight(targetModel)
        if not cfg.Enabled or not cfg.ShowTracer or not targetModel or not targetModel.Parent then
            clearPinHighlight()
            return
        end
        if pinHighlight and pinHighlight.Parent and pinHighlight.Enabled and pinHighlightModel == targetModel then
            return
        end
        if not pinHighlight or not pinHighlight.Parent then
            pinHighlight = createPinHighlight()
            if not pinHighlight then
                return
            end
        end
        local okAttach = pcall(function()
            pinHighlight.Adornee = targetModel
            pinHighlight.Enabled = true
        end)
        if not okAttach then
            pcall(function() pinHighlight:Destroy() end)
            pinHighlight = createPinHighlight()
            if pinHighlight then
                okAttach = pcall(function()
                    pinHighlight.Adornee = targetModel
                    pinHighlight.Enabled = true
                end)
            end
        end
        pinHighlightModel = okAttach and targetModel or nil
    end

    local function hideDrawings()
        if fovCircle then pcall(function() fovCircle.Visible = false end) end
        if tracerLine then pcall(function() tracerLine.Visible = false end) end
        if predictDot then pcall(function() predictDot.Visible = false end) end
        if fallbackFov then fallbackFov.Visible = false end
        if fallbackTracer then fallbackTracer.Visible = false end
        if fallbackDot then fallbackDot.Visible = false end
        clearPinHighlight()
    end

    local function computeScore(hum, aimPart, dist, cam, mouseLoc)
        if dist > cfg.AimRange then
            return nil
        end
        local score = dist
        if cfg.TargetPriority == "Yếu máu nhất" or cfg.TargetPriority == "Lowest HP" then
            score = hum.Health + dist * 0.05
        elseif (cfg.TargetPriority == "Gần tâm chuột nhất" or cfg.TargetPriority == "Closest To Crosshair") and cam then
            local vp, onScreen = cam:WorldToViewportPoint(aimPart.Position)
            if not onScreen or vp.Z <= 0 then
                return nil
            end
            local screenDist = (Vector2.new(vp.X, vp.Y) - mouseLoc).Magnitude
            if screenDist > cfg.FOVRadius then
                return nil
            end
            score = screenDist + dist * 0.08
        end
        return score
    end

    local function findBestTarget()
        local localAlive, _, localRoot = isValidCharacter(localPlr.Character)
        if not localAlive or not localRoot then
            return nil, nil
        end

        local cam = Workspace.CurrentCamera
        local mouseLoc = getCrosshairScreenPos(cam)
        local bestScore = math.huge
        local bestData, bestDist = nil, nil

        local function considerModel(model, name, teamName, plr)
            local ok, hum, root = isValidCharacter(model)
            if not ok or not root then
                return
            end
            if plr and isPvpBlocked(plr, model, root) then
                return
            end
            local aimPart = model:FindFirstChild(AIM_PART) or root
            if not aimPart or not aimPart:IsA("BasePart") then
                aimPart = root
            end
            local dist = (localRoot.Position - root.Position).Magnitude
            local score = computeScore(hum, aimPart, dist, cam, mouseLoc)
            if not score then
                return
            end
            if score < bestScore then
                bestScore = score
                bestDist = dist
                bestData = {
                    Model = model,
                    Player = plr,
                    Name = name,
                    Humanoid = hum,
                    Root = root,
                    AimPart = aimPart,
                    Team = teamName,
                }
            end
        end

        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= localPlr then
                if not (cfg.IgnoreTeammates and isTeammate(localPlr, plr)) then
                    considerModel(plr.Character, plr.Name, plr.Team and plr.Team.Name or "Neutral", plr)
                end
            end
        end

        if cfg.TargetMode == "Người chơi + Quái (NPC)" or cfg.TargetMode == "Players + Enemies (NPC)" then
            local enemiesFolder = Workspace:FindFirstChild("Enemies")
            if enemiesFolder then
                for _, npc in ipairs(enemiesFolder:GetChildren()) do
                    if npc:IsA("Model") then
                        considerModel(npc, npc.Name, "EnemyNPC", nil)
                    end
                end
            end
        end

        return bestData, bestDist, bestScore
    end

    local lastLockPvpAt = 0
    local lastLockPvpTarget = nil
    local cachedLockPvpBlocked = false

    -- Giữ lock hiện tại nếu còn hợp lệ (còn sống, trong AimRange*1.15, không SafeZone/PvP off)
    local function isLockValid()
        local lt = lockedTarget
        if not lt or not lt.Model or not lt.Model.Parent then
            return false
        end
        if not lt.AimPart or not lt.AimPart.Parent or not lt.Root or not lt.Root.Parent then
            return false
        end
        local hum = lt.Humanoid
        if not hum or hum.Health <= 0 then
            return false
        end
        local lAlive, _, lRoot = isValidCharacter(localPlr.Character)
        if not lAlive or not lRoot then
            return false
        end
        local d = (lRoot.Position - lt.Root.Position).Magnitude
        if d > cfg.AimRange * 1.15 then
            return false
        end
        if lt.Player then
            local now = os.clock()
            if lastLockPvpTarget ~= lt.Model or (now - lastLockPvpAt) >= 0.20 then
                lastLockPvpTarget = lt.Model
                lastLockPvpAt = now
                cachedLockPvpBlocked = isPvpBlocked(lt.Player, lt.Model, lt.Root)
            end
            if cachedLockPvpBlocked then
                return false
            end
        end
        lockedDist = d
        return true
    end

    genv.__ZEN_AIMBOT_GET_LOCK = function()
        if Core.State.Disposed or not cfg.Enabled then
            return nil, nil
        end
        if lockedTarget and not isLockValid() then
            lockedTarget = nil
            lockedDist = nil
            return nil, nil
        end
        return lockedTarget, lockedDist
    end

    -- UI Controls
    local enableToggle = Components.Toggle(tab, Core, "Bật Aimbot (F8)", "Bật/tắt Aimbot khóa mục tiêu khi đánh tay hoặc PvP", cfg.Enabled, function(v)
        cfg.Enabled = v
        if v and cfg.SilentAim then
            ensureAimbotHooks(true)
        end
        if not v then
            genv.__ZEN_AIMBOT_ACTIVE = false
            if silentMouse.Owner == "Aimbot" then
                silentMouse.Active = false
                silentMouse.TargetPos = nil
                silentMouse.TargetPart = nil
                silentMouse.OriginPos = nil
                silentMouse.Owner = nil
            end
            lockedTarget = nil
            lockedDist = nil
            hideDrawings()
        end
        saveCfg()
        uiDirty = true
    end)

    Components.Dropdown(tab, Core, "Chế độ ngắm", "Khóa liên tục hoặc chỉ khóa ngay lúc bạn bấm chiêu / click", {
        "Khóa liên tục",
        "Khi dùng chiêu / Click",
    }, cfg.AimMode, function(selected)
        cfg.AimMode = selected
        saveCfg()
        uiDirty = true
    end)

    Components.Dropdown(tab, Core, "Ưu tiên mục tiêu", "Gần nhất (360°): tự khóa mục tiêu gần nhất trong tầm | Gần tâm chuột: trong vòng FOV | Yếu máu nhất: bắt người ít máu nhất trong tầm", {
        "Gần nhất (360°)",
        "Gần tâm chuột nhất",
        "Yếu máu nhất",
    }, cfg.TargetPriority, function(selected)
        cfg.TargetPriority = selected
        saveCfg()
        uiDirty = true
    end)

    Components.Slider(tab, Core, "Tầm ngắm tối đa (studs)", "Khoảng cách tối đa để Aimbot khóa mục tiêu", 30, 2500, cfg.AimRange, 25, function(v)
        cfg.AimRange = v
        saveCfg()
        uiDirty = true
    end)

    Components.Toggle(tab, Core, "Hiện vòng tròn FOV", "Hiện vòng tròn FOV quanh con trỏ chuột", cfg.ShowFOV, function(v)
        cfg.ShowFOV = v
        saveCfg()
    end)

    Components.Slider(tab, Core, "Bán kính FOV (px)", "Bán kính vòng tròn tìm mục tiêu quanh con trỏ chuột", 40, 600, cfg.FOVRadius, 10, function(v)
        cfg.FOVRadius = v
        saveCfg()
        uiDirty = true
    end)

    Components.Toggle(tab, Core, "Silent Aim (Khóa tọa độ)", "Bẻ tọa độ chiêu thẳng vào địch mà không giật camera", cfg.SilentAim, function(v)
        cfg.SilentAim = v
        saveCfg()
    end)

    Components.Toggle(tab, Core, "Quay mặt về mục tiêu khi đánh", "Tự quay nhân vật về phía địch ngay khi bấm chiêu/M1", cfg.FaceTargetOnCast, function(v)
        cfg.FaceTargetOnCast = v
        saveCfg()
    end)

    Components.Dropdown(tab, Core, "Đối tượng mục tiêu", "Chỉ người chơi đối địch hoặc cả Enemy NPC", {
        "Chỉ người chơi",
        "Người chơi + Quái (NPC)",
    }, cfg.TargetMode, function(selected)
        cfg.TargetMode = selected
        saveCfg()
    end)

    Components.Toggle(tab, Core, "Bỏ qua đồng đội / Đồng minh", "Không khóa mục tiêu đồng đội", cfg.IgnoreTeammates, function(v)
        cfg.IgnoreTeammates = v
        saveCfg()
    end)

    Components.Toggle(tab, Core, "Hiện đường kẻ & ghim mục tiêu", "Hiện đường kẻ, chấm tâm mục tiêu và highlight ghim mục tiêu đang khóa", cfg.ShowTracer, function(v)
        cfg.ShowTracer = v
        cfg.ShowPredictDot = v
        if not v then
            if tracerLine then pcall(function() tracerLine.Visible = false end) end
            if predictDot then pcall(function() predictDot.Visible = false end) end
            if fallbackTracer then fallbackTracer.Visible = false end
            if fallbackDot then fallbackDot.Visible = false end
            clearPinHighlight()
        end
        saveCfg()
    end)

    local modifiedHitboxes = {}

    local function restoreHitbox(root)
        local orig = modifiedHitboxes[root]
        if not orig then
            return
        end
        modifiedHitboxes[root] = nil
        if root and root.Parent then
            pcall(function()
                root.Size = orig.Size
                root.Transparency = orig.Transparency
                root.CanCollide = orig.CanCollide
            end)
        end
    end

    local function restoreAllHitboxes()
        while true do
            local root = next(modifiedHitboxes)
            if not root then
                break
            end
            restoreHitbox(root)
        end
    end

    local function updateHitboxes()
        if not cfg.HitboxEnabled then
            if next(modifiedHitboxes) ~= nil then
                restoreAllHitboxes()
            end
            return
        end

        local localAlive, _, localRoot = isValidCharacter(localPlr.Character)
        local activeRoots = {}
        local maxHitbox = Core.IsSafeMode() and 18 or 60
        local sz = math.clamp(tonumber(cfg.HitboxSize) or DEFAULT_CFG.HitboxSize, 6, maxHitbox)
        local targetSize = Vector3.new(sz, sz, sz)
        local targetTransp = math.clamp(tonumber(cfg.HitboxTransparency) or DEFAULT_CFG.HitboxTransparency, 0.0, 1.0)

        local function applyHitbox(model, plr)
            if not model or model == localPlr.Character then
                return
            end
            local ok, _, root = isValidCharacter(model)
            if not ok or not root then
                return
            end
            if plr and isPvpBlocked(plr, model, root) then
                return
            end
            if localAlive and localRoot and (localRoot.Position - root.Position).Magnitude > cfg.AimRange then
                return
            end
            activeRoots[root] = true
            if not modifiedHitboxes[root] then
                modifiedHitboxes[root] = {
                    Size = root.Size,
                    Transparency = root.Transparency,
                    CanCollide = root.CanCollide,
                }
            end
            if root.CanCollide ~= false or root.Size ~= targetSize or math.abs(root.Transparency - targetTransp) > 0.005 then
                pcall(setHitboxProps, root, targetSize, targetTransp)
            end
        end

        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= localPlr then
                if not (cfg.IgnoreTeammates and isTeammate(localPlr, plr)) then
                    applyHitbox(plr.Character, plr)
                end
            end
        end

        if cfg.TargetMode == "Người chơi + Quái (NPC)" or cfg.TargetMode == "Players + Enemies (NPC)" then
            local enemiesFolder = Workspace:FindFirstChild("Enemies")
            if enemiesFolder then
                for _, npc in ipairs(enemiesFolder:GetChildren()) do
                    if npc:IsA("Model") then
                        applyHitbox(npc, nil)
                    end
                end
            end
        end

        local toRestore = {}
        for root in pairs(modifiedHitboxes) do
            if not activeRoots[root] or not root.Parent then
                table.insert(toRestore, root)
            end
        end
        for _, root in ipairs(toRestore) do
            restoreHitbox(root)
        end
    end

    Components.Section(tab, Core, "Mở Rộng Hitbox (Hitbox Expander)")

    Components.Toggle(tab, Core, "Bật Hitbox Mục Tiêu", "Mở rộng vùng va chạm (HumanoidRootPart) của địch để đánh trúng dễ hơn", cfg.HitboxEnabled, function(v)
        cfg.HitboxEnabled = v
        if not v then
            restoreAllHitboxes()
        else
            updateHitboxes()
        end
        saveCfg()
    end)

    Components.Slider(tab, Core, "Kích Thước Hitbox", "Kích thước vùng va chạm của mục tiêu (studs)", 6, 60, cfg.HitboxSize, 2, function(v)
        cfg.HitboxSize = v
        saveCfg()
    end)

    Components.Slider(tab, Core, "Độ Mờ Hitbox", "Độ trong suốt của Hitbox mở rộng (0 = đặc, 1 = vô hình)", 0.0, 1.0, cfg.HitboxTransparency, 0.05, function(v)
        cfg.HitboxTransparency = v
        saveCfg()
    end)

    local function triggerCastDetection()
        if Core.State.Disposed or not cfg.Enabled or UserInputService:GetFocusedTextBox() then
            return
        end
        lastCastAt = os.clock()
        if cfg.SilentAim and lockedTarget and lockedTarget.AimPart and lockedTarget.AimPart.Parent then
            local char = localPlr.Character
            local lRoot = char and char:FindFirstChild("HumanoidRootPart")
            local eqTool = getCachedEquippedTool(char)
            local isGun = eqTool and eqTool.ToolTip == "Gun"
            local aimPos = getPredictedAimPos(lockedTarget.AimPart, lRoot, isGun)
            applyAimbotSilentTarget(lockedTarget.AimPart, char, lRoot, aimPos)
        end
    end
    onMobileToolActivated = triggerCastDetection

    -- PC-only Hotkey (F8) listener — gated so PC keyboard input never runs on Mobile
    if not isMobileClient then
        Core.Connect(UserInputService.InputBegan, function(input, _gameProcessed)
            if Core.State.Disposed or UserInputService:GetFocusedTextBox() then
                return
            end
            if input.KeyCode == Enum.KeyCode.F8 then
                cfg.Enabled = not cfg.Enabled
                if enableToggle and type(enableToggle.Set) == "function" then
                    pcall(function() enableToggle:Set(cfg.Enabled) end)
                end
                if cfg.Enabled and cfg.SilentAim then
                    ensureAimbotHooks(true)
                elseif not cfg.Enabled then
                    genv.__ZEN_AIMBOT_ACTIVE = false
                    if silentMouse.Owner == "Aimbot" then
                        silentMouse.Active = false
                        silentMouse.TargetPos = nil
                        silentMouse.TargetPart = nil
                        silentMouse.OriginPos = nil
                        silentMouse.Owner = nil
                    end
                    hideDrawings()
                end
                saveCfg()
                uiDirty = true
            end
        end)
    end

    -- Platform-separated Cast Detection (Mobile: Tool.Activated + non-gameProcessed Touch; PC: SKILL_KEYS / MouseButton1)
    if isMobileClient then
        local function handleMobileCastInput(input, gameProcessed)
            if input.UserInputType == Enum.UserInputType.Touch and not gameProcessed then
                triggerCastDetection()
            end
        end
        Core.Connect(UserInputService.InputBegan, handleMobileCastInput)
        Core.Connect(UserInputService.InputEnded, handleMobileCastInput)
    else
        local function handlePcCastInput(input, _gameProcessed)
            if SKILL_KEYS[input.KeyCode] or input.UserInputType == Enum.UserInputType.MouseButton1 then
                triggerCastDetection()
            end
        end
        Core.Connect(UserInputService.InputBegan, handlePcCastInput)
        Core.Connect(UserInputService.InputEnded, handlePcCastInput)
    end

    local lastSearchAt = 0
    local lastUiAt = 0
    local lastHitboxAt = 0
    local wasEnabled = cfg.Enabled

    Core.Connect(RunService.RenderStepped, function()
        if Core.State.Disposed then
            return
        end

        if not cfg.Enabled then
            if wasEnabled or genv.__ZEN_AIMBOT_ACTIVE then
                wasEnabled = false
                genv.__ZEN_AIMBOT_ACTIVE = false
                hideDrawings()
                if not genv.__ZEN_COMBO_RUNNING then
                    Core.RestoreAutoRotate()
                end
            end
            return
        end
        wasEnabled = true

        local now = os.clock()
        if (now - lastHitboxAt) >= 0.30 then
            lastHitboxAt = now
            updateHitboxes()
        end

        local cam = Workspace.CurrentCamera
        local showFovNow = cfg.ShowFOV and (cfg.TargetPriority == "Gần tâm chuột nhất" or cfg.TargetPriority == "Closest To Crosshair")
        if fovCircle then
            if showFovNow then
                local mLoc = getCrosshairScreenPos(cam)
                fovCircle.Position = mLoc
                fovCircle.Radius = cfg.FOVRadius
                if not fovCircle.Visible then fovCircle.Visible = true end
            elseif fovCircle.Visible then
                fovCircle.Visible = false
            end
        elseif fallbackFov then
            if showFovNow then
                local mLoc = getCrosshairScreenPos(cam)
                local dia = cfg.FOVRadius * 2
                fallbackFov.Position = UDim2.fromOffset(mLoc.X, mLoc.Y)
                fallbackFov.Size = UDim2.fromOffset(dia, dia)
                if not fallbackFov.Visible then fallbackFov.Visible = true end
            elseif fallbackFov.Visible then
                fallbackFov.Visible = false
            end
        end

        local lockValid = isLockValid()
        if lockedTarget and not lockValid then
            lockedTarget = nil
            lockedDist = nil
            uiDirty = true
        end
        local isCastingNow = ((now - lastCastAt) <= 1.5) or (genv.__ZEN_COMBO_RUNNING == true)
        if not lockValid or not isCastingNow then
            local interval = 0.18
            if (now - lastSearchAt) >= interval then
                lastSearchAt = now
                local cand, candDist, candScore = findBestTarget()
                if not lockValid then
                    lockedTarget, lockedDist = cand, candDist
                    uiDirty = true
                elseif cand and cand.Model ~= lockedTarget.Model then
                    -- Đang rảnh: chỉ đổi khi mục tiêu mới tốt hơn >35%
                    local curScore = computeScore(
                        lockedTarget.Humanoid, lockedTarget.AimPart, lockedDist or math.huge,
                        Workspace.CurrentCamera, getCrosshairScreenPos(Workspace.CurrentCamera)
                    )
                    if not curScore or (candScore and candScore < curScore * 0.65) then
                        lockedTarget, lockedDist = cand, candDist
                        uiDirty = true
                    end
                end
            end
        end

        local validTgt = lockedTarget
            and lockedTarget.AimPart
            and lockedTarget.AimPart.Parent
            and lockedTarget.Humanoid
            and lockedTarget.Humanoid.Health > 0

        if not validTgt then
            genv.__ZEN_AIMBOT_ACTIVE = false
            if silentMouse.Owner == "Aimbot" then
                silentMouse.Active = false
                silentMouse.TargetPos = nil
                silentMouse.TargetPart = nil
                silentMouse.OriginPos = nil
                silentMouse.Owner = nil
            end
            if (tracerLine and tracerLine.Visible) or (predictDot and predictDot.Visible)
                or (fallbackTracer and fallbackTracer.Visible) or (fallbackDot and fallbackDot.Visible)
                or (pinHighlight and pinHighlight.Adornee ~= nil) then
                if tracerLine then tracerLine.Visible = false end
                if predictDot then predictDot.Visible = false end
                if fallbackTracer then fallbackTracer.Visible = false end
                if fallbackDot then fallbackDot.Visible = false end
                clearPinHighlight()
            end
            if uiDirty and (now - lastUiAt) >= 0.20 then
                uiDirty = false
                lastUiAt = now
                refreshUI()
            end
            return
        end

        updatePinHighlight(lockedTarget.Model)

        local char = localPlr.Character
        local lRoot = char and char:FindFirstChild("HumanoidRootPart")
        local eqTool = getCachedEquippedTool(char)
        local isGun = eqTool and eqTool.ToolTip == "Gun"
        local aimPos = getPredictedAimPos(lockedTarget.AimPart, lRoot, isGun)

        local shouldLockNow = (cfg.AimMode == "Khóa liên tục" or cfg.AimMode == "Always Lock") or ((now - lastCastAt) <= 0.55)

        if shouldLockNow and cfg.SilentAim and not genv.__ZEN_COMBO_RUNNING then
            applyAimbotSilentTarget(lockedTarget.AimPart, char, lRoot, aimPos)
        elseif not genv.__ZEN_COMBO_RUNNING then
            genv.__ZEN_AIMBOT_ACTIVE = false
            if silentMouse.Owner == "Aimbot" then
                silentMouse.Active = false
                silentMouse.TargetPos = nil
                silentMouse.TargetPart = nil
                silentMouse.OriginPos = nil
                silentMouse.Owner = nil
            end
        end

        if shouldLockNow and cfg.FaceTargetOnCast and (now - lastCastAt) <= 0.25 and lRoot and lRoot:IsA("BasePart") and not genv.__ZEN_COMBO_RUNNING then
            Core.FaceTargetSafe(char, lRoot, aimPos, 0.45)
        elseif not genv.__ZEN_COMBO_RUNNING then
            Core.RestoreAutoRotate()
        end

        if cam then
            if cfg.ShowTracer then
                local vp, onScreen = cam:WorldToViewportPoint(lockedTarget.AimPart.Position)
                if onScreen and vp.Z > 0 then
                    local vpSize = cam.ViewportSize
                    local fromVec = Vector2.new(vpSize.X * 0.5, vpSize.Y * 0.88)
                    local toVec = Vector2.new(vp.X, vp.Y)
                    if tracerLine then
                        tracerLine.From = fromVec
                        tracerLine.To = toVec
                        tracerLine.Visible = true
                    elseif fallbackTracer then
                        local delta = toVec - fromVec
                        local len = delta.Magnitude
                        if len >= 1 then
                            local mid = (fromVec + toVec) * 0.5
                            fallbackTracer.Position = UDim2.fromOffset(mid.X, mid.Y)
                            fallbackTracer.Size = UDim2.fromOffset(len, 2)
                            fallbackTracer.Rotation = math.deg(math.atan2(delta.Y, delta.X))
                            fallbackTracer.Visible = true
                        else
                            fallbackTracer.Visible = false
                        end
                    end
                else
                    if tracerLine then tracerLine.Visible = false end
                    if fallbackTracer then fallbackTracer.Visible = false end
                end
            else
                if tracerLine then tracerLine.Visible = false end
                if fallbackTracer then fallbackTracer.Visible = false end
            end

            if cfg.ShowPredictDot then
                local pVp, pOn = cam:WorldToViewportPoint(aimPos)
                if pOn and pVp.Z > 0 then
                    if predictDot then
                        predictDot.Position = Vector2.new(pVp.X, pVp.Y)
                        predictDot.Visible = true
                    elseif fallbackDot then
                        fallbackDot.Position = UDim2.fromOffset(pVp.X, pVp.Y)
                        fallbackDot.Visible = true
                    end
                else
                    if predictDot then predictDot.Visible = false end
                    if fallbackDot then fallbackDot.Visible = false end
                end
            else
                if predictDot then predictDot.Visible = false end
                if fallbackDot then fallbackDot.Visible = false end
            end
        end

        if uiDirty and (now - lastUiAt) >= 0.20 then
            uiDirty = false
            lastUiAt = now
            refreshUI()
        end
    end)

    pcall(function()
        RunService:UnbindFromRenderStep("ZEN_AimbotSilentPost")
    end)
    RunService:BindToRenderStep("ZEN_AimbotSilentPost", Enum.RenderPriority.Last.Value + 6, function()
        if Core.State.Disposed or genv.__ZEN_BF_MOUSE_PROXY == true or not cfg.Enabled or not cfg.SilentAim or genv.__ZEN_COMBO_RUNNING then
            return
        end
        if silentMouse.Owner ~= "Aimbot" or not silentMouse.Active or not silentMouse.TargetPos or not bfMouseTable then
            return
        end
        bfMouseTable.Hit = buildAimCFrame(silentMouse.TargetPos, silentMouse.OriginPos)
        if silentMouse.TargetPart and silentMouse.TargetPart.Parent then
            bfMouseTable.Target = silentMouse.TargetPart
        end
    end)

    Core.OnCleanup(function()
        pcall(function()
            RunService:UnbindFromRenderStep("ZEN_AimbotSilentPost")
        end)
        disconnectToolActivated()
        onMobileToolActivated = nil
        genv.__ZEN_AIMBOT_ACTIVE = nil
        genv.__ZEN_AIMBOT_GET_LOCK = nil
        if silentMouse.Owner == "Aimbot" then
            silentMouse.Active = false
            silentMouse.TargetPos = nil
            silentMouse.TargetPart = nil
            silentMouse.OriginPos = nil
            silentMouse.Owner = nil
        end
        if fovCircle then pcall(function() fovCircle:Remove() end) fovCircle = nil end
        if tracerLine then pcall(function() tracerLine:Remove() end) tracerLine = nil end
        if predictDot then pcall(function() predictDot:Remove() end) predictDot = nil end
        if overlayGui then pcall(function() overlayGui:Destroy() end) overlayGui = nil end
        fallbackFov, fallbackTracer, fallbackDot = nil, nil, nil
        restoreAllHitboxes()
        clearPinHighlight()
        Core.RestoreAutoRotate()
    end)

    refreshUI()
    Core.SetModuleStatus("Aimbot", true, "Đã tải v2 (360° Auto-Lock + Trace Ghim)")
end

return Aimbot
