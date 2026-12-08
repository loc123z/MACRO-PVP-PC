--[[
    ZEN HUB - AutoMovement.lua
    Trách nhiệm: Tăng tốc độ chạy (Speed Boost) và Nhảy vô hạn (Infinite Jump).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local AutoMovement = {}

local CONFIG_PATH = "ZenHub/automovement_cfg.json"

local DEFAULT_CFG = {
    ConfigVersion = 2,
    SpeedBoostEnabled = false,
    WalkSpeed = 60,
    InfiniteJumpEnabled = false,
}

function AutoMovement.Build(tab, ctx)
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

    local function restoreWalkSpeed()
        local char = localPlr.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if hum and hum.Parent then
            pcall(function()
                hum.WalkSpeed = 16
            end)
        end
    end

    local statusCard = Components.Paragraph(tab, Core, "TRẠNG THÁI DI CHUYỂN", "")

    local function refreshUI()
        Components.UpdateParagraph(
            statusCard,
            Core,
            string.format(
                "Tăng Tốc: %s  |  Nhảy Vô Hạn: %s",
                cfg.SpeedBoostEnabled and "BẬT" or "TẮT",
                cfg.InfiniteJumpEnabled and "BẬT" or "TẮT"
            ),
            string.format(
                "Tốc Độ Chạy: %d\nNhảy Vô Hạn: %s",
                cfg.WalkSpeed,
                cfg.InfiniteJumpEnabled and "Đang hoạt động" or "Đang tắt"
            )
        )
    end

    Components.Toggle(tab, Core, "Bật Tăng Tốc Độ Chạy", "Tăng tốc độ di chuyển của nhân vật", cfg.SpeedBoostEnabled, function(v)
        cfg.SpeedBoostEnabled = v
        if not v then
            restoreWalkSpeed()
        end
        saveCfg()
        refreshUI()
    end)

    Components.Slider(tab, Core, "Tốc Độ Chạy", "Điều chỉnh tốc độ chạy (mặc định của game là 16)", 16, 250, cfg.WalkSpeed, 2, function(v)
        cfg.WalkSpeed = v
        saveCfg()
        refreshUI()
    end)

    Components.Toggle(tab, Core, "Bật Nhảy Vô Hạn", "Cho phép nhảy liên tục trên không trung không giới hạn", cfg.InfiniteJumpEnabled, function(v)
        cfg.InfiniteJumpEnabled = v
        saveCfg()
        refreshUI()
    end)

    Core.Connect(RunService.Heartbeat, function()
        if Core.State.Disposed or not cfg.SpeedBoostEnabled then
            return
        end

        local char = localPlr.Character
        if not char or not char.Parent then
            return
        end
        local hum = char:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then
            return
        end

        local maxWalk = (Core.IsSafeMode and Core.IsSafeMode()) and 120 or 250
        local targetSpeed = math.clamp(tonumber(cfg.WalkSpeed) or 60, 16, maxWalk)
        if hum.Parent and hum.WalkSpeed ~= targetSpeed then
            hum.WalkSpeed = targetSpeed
        end

        local root = char:FindFirstChild("HumanoidRootPart")
        if root and root.Parent and root:IsA("BasePart") and hum.MoveDirection.Magnitude > 0.05 then
            local curVel = root.AssemblyLinearVelocity
            local horizSpeed = Vector3.new(curVel.X, 0, curVel.Z).Magnitude
            if horizSpeed < (targetSpeed * 0.85) then
                local moveDir = Vector3.new(hum.MoveDirection.X, 0, hum.MoveDirection.Z)
                if moveDir.Magnitude > 0.05 then
                    local unitDir = moveDir.Unit
                    root.AssemblyLinearVelocity = Vector3.new(
                        unitDir.X * targetSpeed,
                        curVel.Y,
                        unitDir.Z * targetSpeed
                    )
                end
            end
        end
    end)

    local lastJumpAt = 0
    Core.Connect(UserInputService.JumpRequest, function()
        if Core.State.Disposed or not cfg.InfiniteJumpEnabled or UserInputService:GetFocusedTextBox() then
            return
        end
        local now = os.clock()
        if (now - lastJumpAt) < 0.18 then
            return
        end
        lastJumpAt = now
        local char = localPlr.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if hum and hum.Parent and hum.Health > 0 then
            pcall(function()
                hum:ChangeState(Enum.HumanoidStateType.Jumping)
            end)
        end
    end)

    Core.OnCleanup(function()
        restoreWalkSpeed()
    end)

    refreshUI()
    Core.SetModuleStatus("AutoMovement", true, "Đã tải v2 (Tốc Độ & Nhảy Vô Hạn)")
end

return AutoMovement
