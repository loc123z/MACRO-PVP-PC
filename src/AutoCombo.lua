--[[
    ZEN AUTO COMBO - AutoCombo.lua
    Trách nhiệm: Hệ thống Macro Combo (1-Key Toggle) + Target ESP + Pure Silent Aim:
    - KHÔNG BAO GIỜ tự động tung combo. Bấm phím Macro (mặc định F6) lần 1 để chạy combo,
      bấm lần 2 khi đang chạy để hủy ngay lập tức và thả toàn bộ phím.
    - Pure Silent Aim (ReplicatedStorage.Mouse + LocalPlayer:GetMouse() __index + Tool.MousePos),
      KHÔNG xoay Camera.
    - Hỗ trợ Target Selection (Nearest / Closest To Crosshair / Máu thấp nhất, Players Only / Players+NPC),
      Movement Prediction, FaceTargetOnCast, Target ESP, Auto Buso Haki (J) định kỳ,
      full sequence parsing + TOOL_ALIASES + CustomComboBuilder hooks.
]]

local AutoCombo = {}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StatsService = game:GetService("Stats")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")
local Workspace = game:GetService("Workspace")

local CONFIG_PATH = "ZenHub/autocombo.json"
local COMBO_TIMEOUT = 45

local _acRng = Random.new()
local function jitterWait(baseSec, pct, minSec)
    local p = pct or 0.15
    local factor = 1 + _acRng:NextNumber(-p, p)
    return math.max(minSec or 0.01, (tonumber(baseSec) or 0.01) * factor)
end
local function jitterCoord(val, maxDelta)
    local d = maxDelta or 6
    return math.floor(val + _acRng:NextNumber(-d, d))
end

local KEYCODE_MAP = {
    ["1"] = Enum.KeyCode.One,
    ["2"] = Enum.KeyCode.Two,
    ["3"] = Enum.KeyCode.Three,
    ["4"] = Enum.KeyCode.Four,
    ["5"] = Enum.KeyCode.Five,
    ["6"] = Enum.KeyCode.Six,
    ["7"] = Enum.KeyCode.Seven,
    ["8"] = Enum.KeyCode.Eight,
    ["9"] = Enum.KeyCode.Nine,
    Q = Enum.KeyCode.Q,
    E = Enum.KeyCode.E,
    R = Enum.KeyCode.R,
    T = Enum.KeyCode.T,
    F = Enum.KeyCode.F,
    J = Enum.KeyCode.J,
    Z = Enum.KeyCode.Z,
    X = Enum.KeyCode.X,
    C = Enum.KeyCode.C,
    V = Enum.KeyCode.V,
    G = Enum.KeyCode.G,
    SPACE = Enum.KeyCode.Space,
}

local SLOT_KEYS = {
    ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true, ["5"] = true,
    ["6"] = true, ["7"] = true, ["8"] = true, ["9"] = true,
}

local DEFAULT_CFG = {
    ConfigVersion = 34,
    TriggerKey = "F6",
    DetectionRange = 350,
    ComboRange = 200,
    TargetPriority = "Nearest",
    TargetMode = "Players Only",
    SavedCombo = "Không có",
    SequenceText = "",
    StepDelay = 0.04,
    SlotDelay = 0.12,
    FastComboMode = false,
    FaceTargetOnCast = true,
    AutoBusoHaki = true,
    IgnoreTeammates = true,
    RequirePvPCheck = true,
    CancelOnTargetLost = true,
    TargetESP = true,
    SilentAim = true,
    PredictMovement = true,
    PredictStrength = 1.0,
    MochiVPull = false,
}

local isBloxFruits = ReplicatedStorage:FindFirstChild("AllianceUtil") ~= nil

local okGlobal, bfGlobalTable = pcall(function()
    local mod = ReplicatedStorage:FindFirstChild("Global")
    if mod and mod:IsA("ModuleScript") then
        return require(mod)
    end
    return nil
end)
if not okGlobal or type(bfGlobalTable) ~= "table" then
    bfGlobalTable = nil
end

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

local function parseSequence(seqText)
    local steps = {}
    for token in string.gmatch(tostring(seqText or ""), "[^,]+") do
        local clean = string.gsub(token, "^%s*(.-)%s*$", "%1")
        if #clean > 0 then
            if SLOT_KEYS[clean] then
                table.insert(steps, {
                    Kind = "Slot",
                    Key = clean,
                    HoldDuration = 0,
                    Label = "Slot " .. clean,
                })
            else
                local parenKey, parenSec = string.match(clean, "^([A-Za-z])%((%d+%.?%d*)s?%)$")
                if parenKey and parenSec then
                    local k = string.upper(parenKey)
                    local sec = tonumber(parenSec) or 0
                    if KEYCODE_MAP[k] then
                        table.insert(steps, {
                            Kind = "Skill",
                            Key = k,
                            HoldDuration = math.clamp(sec, 0, 10),
                            Label = sec > 0 and string.format("%s (Hold %.1fs)", k, sec) or k,
                        })
                    end
                else
                    local holdKey, holdSecStr = string.match(clean, "^([A-Za-z]):(%d+%.?%d*)s?$")
                    if holdKey and holdSecStr then
                        local k = string.upper(holdKey)
                        local sec = tonumber(holdSecStr) or 0
                        if KEYCODE_MAP[k] then
                            table.insert(steps, {
                                Kind = "Skill",
                                Key = k,
                                HoldDuration = math.clamp(sec, 0, 10),
                                Label = sec > 0 and string.format("%s (Hold %.1fs)", k, sec) or k,
                            })
                        end
                    else
                        local tTypeHold, kHold, secHold = string.match(clean, "^([^:]+):([A-Za-z0-9]+):([%d%.]+)s?$")
                        if not tTypeHold then
                            tTypeHold, kHold, secHold = string.match(clean, "^([^:]+):([A-Za-z0-9]+)%(([%d%.]+)s?%)$")
                        end
                        if tTypeHold and kHold and secHold then
                            local k = string.upper(kHold)
                            local dur = math.clamp(tonumber(secHold) or 0, 0, 8)
                            if KEYCODE_MAP[k] then
                                table.insert(steps, {
                                    Kind = "Skill",
                                    ToolType = tTypeHold,
                                    Key = k,
                                    HoldDuration = dur,
                                    Label = string.format("%s:%s(%.1fs)", tTypeHold, k, dur),
                                })
                            end
                        else
                            local toolType, keyPart = string.match(clean, "^([^:]+):([A-Za-z0-9]+)$")
                            if toolType and keyPart then
                                local k = string.upper(keyPart)
                                if k == "M1" or k == "CLICK" then
                                    table.insert(steps, {
                                        Kind = "Skill",
                                        IsClick = true,
                                        ToolType = toolType,
                                        Key = "M1",
                                        HoldDuration = 0,
                                        Label = toolType .. ":M1",
                                    })
                                elseif KEYCODE_MAP[k] then
                                    table.insert(steps, {
                                        Kind = "Skill",
                                        ToolType = toolType,
                                        Key = k,
                                        HoldDuration = 0,
                                        Label = toolType .. ":" .. k,
                                    })
                                end
                            else
                                local k = string.upper(clean)
                                if k == "M1" or k == "CLICK" then
                                    table.insert(steps, {
                                        Kind = "Skill",
                                        IsClick = true,
                                        Key = "M1",
                                        HoldDuration = 0,
                                        Label = "M1",
                                    })
                                elseif k == "SORU" then
                                    table.insert(steps, {
                                        Kind = "Skill",
                                        NoToolRequired = true,
                                        Key = "R",
                                        HoldDuration = 0,
                                        Label = "SORU",
                                    })
                                elseif k == "V3" or k == "RACE" then
                                    table.insert(steps, {
                                        Kind = "Skill",
                                        NoToolRequired = true,
                                        Key = "T",
                                        HoldDuration = 0,
                                        Label = "V3",
                                    })
                                elseif KEYCODE_MAP[k] then
                                    table.insert(steps, {
                                        Kind = "Skill",
                                        Key = k,
                                        HoldDuration = 0,
                                        Label = k,
                                    })
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return steps
end

local function isValidCharacter(char)
    if typeof(char) ~= "Instance" or not char:IsA("Model") or not char.Parent then
        return false, nil, nil
    end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead then
        return false, nil, nil
    end
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if not hrp or not hrp:IsA("BasePart") then
        return false, nil, nil
    end
    return true, hum, hrp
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

local function getHotbarItemName(localPlr, slotStr)
    local pg = localPlr:FindFirstChildOfClass("PlayerGui")
    local bpGui = pg and pg:FindFirstChild("Backpack")
    local hotbar = bpGui and bpGui:FindFirstChild("Hotbar")
    local container = hotbar and hotbar:FindFirstChild("Container")
    if not container then
        return nil
    end
    for _, slotObj in ipairs(container:GetChildren()) do
        if slotObj:IsA("GuiObject") then
            local h = slotObj:FindFirstChild("Hotkey") or slotObj:FindFirstChild("Number")
            if h and h:IsA("TextLabel") and h.Text == slotStr then
                local itemName = slotObj:GetAttribute("ItemName")
                if type(itemName) == "string" and #itemName > 0 then
                    return itemName
                end
            end
        end
    end
    return nil
end

local MOBILE_SKILL_KEYS = {
    Z = true,
    X = true,
    C = true,
    V = true,
    F = true,
}

local MOBILE_ACTION_MAP = {
    Z = "Skill_Z",
    X = "Skill_X",
    C = "Skill_C",
    V = "Skill_V",
    F = "Skill_F",
    R = "BoundActionSoru",
    T = "BoundActionRaceAbility",
    J = "BoundActionBuso",
}

local function findMobileButtonContainer(localPlr, actionName)
    local pg = localPlr and localPlr:FindFirstChildOfClass("PlayerGui")
    if not pg then
        return nil
    end
    local mobCtx = pg:FindFirstChild("MobileContextButtons")
    local ctxFrame = mobCtx and mobCtx:FindFirstChild("ContextButtonFrame")
    if ctxFrame then
        local c = ctxFrame:FindFirstChild(actionName)
        if c then
            return c
        end
    end
    local mainGui = pg:FindFirstChild("Main")
    if mainGui then
        local bottomHud = mainGui:FindFirstChild("BottomHUDList")
        local uniCtx = bottomHud and bottomHud:FindFirstChild("UniversalContextButtons")
        if uniCtx then
            local c = uniCtx:FindFirstChild(actionName)
            if c then
                return c
            end
        end
    end
    return nil
end

local activeMobileTouchInputs = {}

local function makeFakeTouchInput(stateEnum, kc)
    local listeners = {}
    local changedSignal = {}
    function changedSignal:Connect(fn)
        local conn = {
            Connected = true,
            _fn = fn,
            Disconnect = function(s)
                s.Connected = false
            end,
        }
        table.insert(listeners, conn)
        return conn
    end
    changedSignal.connect = changedSignal.Connect

    return {
        UserInputType = Enum.UserInputType.Touch,
        UserInputState = stateEnum,
        KeyCode = kc or Enum.KeyCode.Unknown,
        Position = Vector3.zero,
        Delta = Vector3.zero,
        Changed = changedSignal,
        GetPropertyChangedSignal = function()
            return changedSignal
        end,
        _fireChanged = function(propName)
            for _, conn in ipairs(listeners) do
                if conn.Connected and type(conn._fn) == "function" then
                    task.spawn(conn._fn, propName)
                end
            end
        end,
    }
end

local function triggerMobileSkillInput(key, isDown, localPlr)
    local actionName = MOBILE_ACTION_MAP[key]
    if not actionName then
        return false
    end
    local genv = type(getgenv) == "function" and getgenv() or nil
    local stateEnum = isDown and Enum.UserInputState.Begin or Enum.UserInputState.End
    local kc = KEYCODE_MAP[key]
    local fakeInput
    if isDown then
        fakeInput = makeFakeTouchInput(stateEnum, kc)
        activeMobileTouchInputs[key] = fakeInput
    else
        fakeInput = activeMobileTouchInputs[key] or makeFakeTouchInput(stateEnum, kc)
        activeMobileTouchInputs[key] = nil
        fakeInput.UserInputState = Enum.UserInputState.End
        if type(fakeInput._fireChanged) == "function" then
            pcall(fakeInput._fireChanged, "UserInputState")
        end
    end

    -- Path 1: Weapon skills (Z/X/C/V/F) directly invoke MovesetClientRunner's casFunc (non-blocking: casFunc yields!)
    if MOBILE_SKILL_KEYS[key] and bfGlobalTable and type(bfGlobalTable.casFunc) == "function" and kc then
        local casFn = bfGlobalTable.casFunc
        task.spawn(function()
            pcall(casFn, "DevilFruit", stateEnum, fakeInput, kc)
        end)
        return true
    end

    -- Path 2: Context actions (R/T/J or fallback) via MobileUIController callback or genuine TouchEvent
    local actions = genv and genv.__ZEN_MOBILE_ACTIONS
    local cb = type(actions) == "table" and actions[actionName] or nil
    if type(cb) == "function" then
        task.spawn(function()
            pcall(cb, actionName, stateEnum, fakeInput)
        end)
        return true
    end

    local container = findMobileButtonContainer(localPlr, actionName)
    if container then
        local btn = container:FindFirstChild("Button") or container
        if btn and btn:IsA("GuiObject") then
            local okTouch = pcall(function()
                local cx = jitterCoord(btn.AbsolutePosition.X + btn.AbsoluteSize.X * 0.5, 5)
                local cy = jitterCoord(btn.AbsolutePosition.Y + btn.AbsoluteSize.Y * 0.5, 5)
                VirtualInputManager:SendTouchEvent(91, isDown and 0 or 2, cx, cy)
            end)
            if okTouch then
                return true
            end
        end
    end

    return false
end

local PcInputAdapter = {}

function PcInputAdapter.pressSkill(key, heldKeys)
    local kc = KEYCODE_MAP[key]
    if not kc then
        return
    end
    if heldKeys then
        heldKeys[key] = true
    end
    VirtualInputManager:SendKeyEvent(true, kc, false, game)
end

function PcInputAdapter.releaseSkill(key, heldKeys)
    if heldKeys then
        heldKeys[key] = nil
    end
    local kc = KEYCODE_MAP[key]
    if not kc then
        return
    end
    VirtualInputManager:SendKeyEvent(false, kc, false, game)
end

function PcInputAdapter.postReleaseGuard(key, heldKeys, localPlr, fallbackTool)
    for _ = 1, 2 do
        local eqTool = getEquippedTool(localPlr.Character) or fallbackTool
        local holdVal = eqTool and eqTool:FindFirstChild("Holding")
        if not (holdVal and holdVal:IsA("BoolValue")) then
            return
        end
        task.wait(0.04)
        if not holdVal.Parent or not holdVal.Value then
            return
        end
        PcInputAdapter.releaseSkill(key, heldKeys)
    end
end

function PcInputAdapter.tapSkill(key, heldKeys, localPlr, fallbackTool)
    PcInputAdapter.releaseSkill(key, heldKeys)
    PcInputAdapter.pressSkill(key, heldKeys)
    task.wait(jitterWait(0.088, 0.15, 0.075))
    PcInputAdapter.releaseSkill(key, heldKeys)
    PcInputAdapter.postReleaseGuard(key, heldKeys, localPlr, fallbackTool)
end

function PcInputAdapter.leftClick(_char)
    local cam = Workspace.CurrentCamera
    local cx = jitterCoord(cam and (cam.ViewportSize.X * 0.5) or 500, 6)
    local cy = jitterCoord(cam and (cam.ViewportSize.Y * 0.5) or 300, 6)
    VirtualInputManager:SendMouseButtonEvent(cx, cy, 0, true, game, 1)
    task.wait(jitterWait(0.024, 0.16, 0.018))
    VirtualInputManager:SendMouseButtonEvent(cx, cy, 0, false, game, 1)
end

function PcInputAdapter.jump(_localPlr, lHumJ, lRootJ, heldKeys)
    local prevY = lRootJ.Position.Y
    PcInputAdapter.pressSkill("SPACE", heldKeys)
    if lHumJ.FloorMaterial ~= Enum.Material.Air then
        lHumJ.Jump = true
    end
    task.wait(0.07)
    PcInputAdapter.releaseSkill("SPACE", heldKeys)

    local curVel = lRootJ.AssemblyLinearVelocity
    local jumped = (curVel.Y > 12)
        or (lRootJ.Position.Y > prevY + 1.0)
        or (lHumJ:GetState() == Enum.HumanoidStateType.Jumping)
    if not jumped then
        pcall(function()
            lHumJ:ChangeState(Enum.HumanoidStateType.Jumping)
        end)
        lHumJ.Jump = true
        task.wait(0.02)
        local afterVel = lRootJ.AssemblyLinearVelocity
        if afterVel.Y < 15 then
            local jp = (lHumJ.JumpPower and lHumJ.JumpPower > 0) and lHumJ.JumpPower or 52
            lRootJ.AssemblyLinearVelocity = Vector3.new(afterVel.X, math.max(afterVel.Y, jp), afterVel.Z)
        end
    end
end

function PcInputAdapter.busoFallback(heldKeys)
    PcInputAdapter.pressSkill("J", heldKeys)
    task.wait(jitterWait(0.032, 0.15, 0.025))
    PcInputAdapter.releaseSkill("J", heldKeys)
end

local MobileInputAdapter = {}

function MobileInputAdapter.pressSkill(key, heldKeys)
    local kc = KEYCODE_MAP[key]
    if not kc then
        return
    end
    if heldKeys then
        heldKeys[key] = true
    end
    if MOBILE_ACTION_MAP[key] and triggerMobileSkillInput(key, true, Players.LocalPlayer) then
        return
    end
    VirtualInputManager:SendKeyEvent(true, kc, false, game)
end

function MobileInputAdapter.releaseSkill(key, heldKeys)
    if heldKeys then
        heldKeys[key] = nil
    end
    local kc = KEYCODE_MAP[key]
    if not kc then
        return
    end
    if MOBILE_ACTION_MAP[key] and triggerMobileSkillInput(key, false, Players.LocalPlayer) then
        return
    end
    VirtualInputManager:SendKeyEvent(false, kc, false, game)
end

function MobileInputAdapter.postReleaseGuard(_key, _heldKeys, _localPlr, _fallbackTool)
    -- No-op on Mobile
end

function MobileInputAdapter.tapSkill(key, heldKeys, _localPlr, _fallbackTool)
    MobileInputAdapter.releaseSkill(key, heldKeys)
    MobileInputAdapter.pressSkill(key, heldKeys)
    task.wait(jitterWait(0.052, 0.14, 0.045))
    MobileInputAdapter.releaseSkill(key, heldKeys)
end

function MobileInputAdapter.leftClick(char)
    if char then
        local eq = getEquippedTool(char)
        if eq then
            pcall(function()
                eq:Activate()
            end)
            return
        end
    end
    PcInputAdapter.leftClick(char)
end

function MobileInputAdapter.jump(localPlr, lHumJ, lRootJ, _heldKeys)
    local pg = localPlr:FindFirstChildOfClass("PlayerGui")
    local touchGui = pg and pg:FindFirstChild("TouchGui")
    local touchCtrl = touchGui and touchGui:FindFirstChild("TouchControlFrame")
    local jumpBtn = touchCtrl and touchCtrl:FindFirstChild("JumpButton")
    if jumpBtn and jumpBtn:IsA("GuiObject") and jumpBtn.Visible then
        pcall(function()
            local cx = math.floor(jumpBtn.AbsolutePosition.X + jumpBtn.AbsoluteSize.X * 0.5)
            local cy = math.floor(jumpBtn.AbsolutePosition.Y + jumpBtn.AbsoluteSize.Y * 0.5)
            VirtualInputManager:SendTouchEvent(92, 0, cx, cy)
            task.wait(0.025)
            VirtualInputManager:SendTouchEvent(92, 2, cx, cy)
        end)
    end
    lHumJ.Jump = true
    task.wait(0.02)
    local afterVel = lRootJ.AssemblyLinearVelocity
    if afterVel.Y < 18 then
        local jp = (lHumJ.JumpPower and lHumJ.JumpPower > 0) and lHumJ.JumpPower or 52
        lRootJ.AssemblyLinearVelocity = Vector3.new(afterVel.X, math.max(afterVel.Y, jp), afterVel.Z)
    end
end

function MobileInputAdapter.busoFallback(_heldKeys)
    -- No-op on Mobile (CommE remote handles Buso)
end

local activeInputAdapter = PcInputAdapter

local function pressKeyDown(key, heldKeys)
    activeInputAdapter.pressSkill(key, heldKeys)
end

local function releaseKeyUp(key, heldKeys)
    local adapter = activeInputAdapter
    if adapter and type(adapter.releaseSkill) == "function" then
        adapter.releaseSkill(key, heldKeys)
    end
end

local function releaseAllHeldKeys(heldKeys)
    if type(heldKeys) == "table" then
        local keysToRelease = {}
        for k, isHeld in pairs(heldKeys) do
            if isHeld then
                keysToRelease[#keysToRelease + 1] = k
            end
        end
        for _, k in ipairs(keysToRelease) do
            pcall(releaseKeyUp, k, heldKeys)
        end
        table.clear(heldKeys)
    end
    if type(activeMobileTouchInputs) == "table" then
        table.clear(activeMobileTouchInputs)
    end
end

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
        cachedPingSec = math.clamp(pingMs / 1000, 0.03, 0.16)
    else
        cachedPingSec = 0.06
    end
    return cachedPingSec
end

local TOOL_FALLBACK_SLOT = {
    melee = "1",
    fruit = "2",
    sword = "3",
    gun = "4",
}

local function getExplicitToolCategory(t)
    if not t then
        return nil
    end
    local wType = string.lower(tostring(t:GetAttribute("WeaponType") or t:GetAttribute("Category") or t:GetAttribute("Type") or t.ToolTip or ""))
    if wType:find("blox fruit", 1, true) or wType == "fruit" or wType:find("devil fruit", 1, true) then
        return "fruit"
    end
    if wType:find("sword", 1, true) then
        return "sword"
    end
    if wType:find("gun", 1, true) then
        return "gun"
    end
    if wType:find("melee", 1, true) or wType:find("fighting", 1, true) or wType:find("combat", 1, true) then
        return "melee"
    end
    return nil
end

local lastSlotKeyAt = {}
local SLOT_CATEGORY = {}
for cat, key in pairs(TOOL_FALLBACK_SLOT) do
    SLOT_CATEGORY[key] = cat
end

local function getEquipTimeout()
    return math.max(0.32, 0.24 + getLivePingSec() * 2)
end

-- Client Skills UI đang hiển thị đúng vũ khí này => đã được chọn (bấm lại phím sẽ toggle cất vào Backpack)
local function isSlotUiSelected(localPlr, itemName)
    if not itemName then
        return false
    end
    local pg = localPlr:FindFirstChildOfClass("PlayerGui")
    local mainGui = pg and pg:FindFirstChild("Main")
    local skillsGui = mainGui and mainGui:FindFirstChild("Skills")
    local f = skillsGui and skillsGui:FindFirstChild(itemName)
    return f ~= nil and f:IsA("GuiObject") and f.Visible
end

local function waitNotBusy(char, maxWaitSec, shouldAbortFn, forceClearBusy)
    if not char then
        return
    end
    local genv = type(getgenv) == "function" and getgenv() or nil
    local isMob = (genv and genv.__ZEN_IS_MOBILE == true)
        or (UserInputService.TouchEnabled and not UserInputService.MouseEnabled)
    local deadline = os.clock() + (maxWaitSec or 1.20)
    local notCharBusySince = nil
    local staleBusyThreshold = isMob and 0.12 or 0.22
    while os.clock() < deadline do
        if shouldAbortFn and shouldAbortFn() then
            return
        end
        local busyVal = char:FindFirstChild("Busy")
        local tool = getEquippedTool(char)
        local holdingVal = tool and tool:FindFirstChild("Holding")
        local isBusy = busyVal and busyVal:IsA("BoolValue") and busyVal.Value
        local isHolding = holdingVal and holdingVal:IsA("BoolValue") and holdingVal.Value
        local isGlobalBusy = bfGlobalTable and bfGlobalTable.busy ~= false and bfGlobalTable.busy ~= nil
        if not isBusy and not isHolding then
            if not isGlobalBusy then
                return
            else
                if notCharBusySince == nil then
                    notCharBusySince = os.clock()
                elseif (os.clock() - notCharBusySince) >= staleBusyThreshold then
                    bfGlobalTable.busy = false
                    return
                end
            end
        else
            notCharBusySince = nil
        end
        RunService.Heartbeat:Wait()
    end
    if forceClearBusy and bfGlobalTable and bfGlobalTable.busy then
        local tool = getEquippedTool(char)
        local holdingVal = tool and tool:FindFirstChild("Holding")
        if not (holdingVal and holdingVal:IsA("BoolValue") and holdingVal.Value) then
            bfGlobalTable.busy = false
        end
    end
end

local function clearStaleBusyIfNotHolding(char)
    if not bfGlobalTable or bfGlobalTable.busy == false or bfGlobalTable.busy == nil then
        return
    end
    local alive = isValidCharacter(char)
    if not alive then
        bfGlobalTable.busy = false
        return
    end
    local busyVal = char:FindFirstChild("Busy")
    local tool = getEquippedTool(char)
    local holdingVal = tool and tool:FindFirstChild("Holding")
    local isBusy = busyVal and busyVal:IsA("BoolValue") and busyVal.Value
    local isHolding = holdingVal and holdingVal:IsA("BoolValue") and holdingVal.Value
    if not isBusy and not isHolding then
        bfGlobalTable.busy = false
    end
end

local function equipSlot(localPlr, char, hum, slotStr, slotDelay, heldKeys)
    if not char or not hum then
        return getEquippedTool(char)
    end
    local itemName = getHotbarItemName(localPlr, slotStr)
    local prevEquipped = getEquippedTool(char)
    if itemName and prevEquipped and prevEquipped.Name == itemName then
        return prevEquipped
    end

    local minEquipSec = math.max(0.11, tonumber(slotDelay) or 0.11)
    local equipStart = os.clock()
    local timeout = getEquipTimeout()

    local function settle(tool)
        local rem = (equipStart + minEquipSec) - os.clock()
        if rem > 0 then
            task.wait(rem)
        end
        return tool
    end

    -- Ưu tiên: hum:EquipTool khi đã tìm thấy Tool trong Backpack (PC + Mobile)
    local bp = localPlr:FindFirstChildOfClass("Backpack")
    local tool = (itemName and bp) and bp:FindFirstChild(itemName) or nil
    if tool and tool:IsA("Tool") then
        local lastTry = 0
        local deadline = equipStart + timeout
        while os.clock() < deadline do
            if tool.Parent == char then
                return settle(tool)
            end
            if (os.clock() - lastTry) >= 0.12 then
                lastTry = os.clock()
                pcall(hum.EquipTool, hum, tool)
            end
            task.wait(0.02)
        end
        if tool.Parent == char then
            return settle(tool)
        end
        -- UI đã hiện vũ khí này => TUYỆT ĐỐI không bấm lại phím (toggle cất tool)
        if isSlotUiSelected(localPlr, itemName) then
            return getEquippedTool(char)
        end
    else
        tool = nil
        if isSlotUiSelected(localPlr, itemName) then
            return getEquippedTool(char)
        end
    end

    -- Fallback: SendKeyEvent chỉ khi không tìm thấy Tool (hoặc EquipTool thất bại và UI chưa chọn slot)
    local lastKeyAt = lastSlotKeyAt[slotStr]
    if lastKeyAt and (os.clock() - lastKeyAt) < 1.0 then
        return getEquippedTool(char)
    end
    lastSlotKeyAt[slotStr] = os.clock()
    pressKeyDown(slotStr, heldKeys)
    task.wait(0.055)
    releaseKeyUp(slotStr, heldKeys)

    local slotCat = SLOT_CATEGORY[slotStr]
    local deadline = os.clock() + timeout
    while os.clock() < deadline do
        local eq = getEquippedTool(char)
        local matched = false
        if eq then
            if itemName then
                matched = (eq.Name == itemName)
            elseif eq ~= prevEquipped then
                local cat = getExplicitToolCategory(eq)
                matched = (cat == slotCat) or (cat == nil and prevEquipped ~= nil)
            end
        end
        if matched then
            return settle(eq)
        end
        task.wait(0.02)
    end

    return getEquippedTool(char)
end

local function findToolByType(localPlr, char, desiredType)
    if not desiredType or not char then
        return getEquippedTool(char), true
    end
    local desiredLower = string.lower(desiredType)
    local current = getEquippedTool(char)
    local bp = localPlr:FindFirstChildOfClass("Backpack")

    -- 1. Đọc trực tiếp tên item tại đúng ô hotbar (1: Melee, 2: Fruit, 3: Sword, 4: Gun)
    local slotStr = TOOL_FALLBACK_SLOT[desiredLower]
    if slotStr then
        local hotbarName = getHotbarItemName(localPlr, slotStr)
        if hotbarName then
            if current and current.Name == hotbarName then
                return current, true
            end
            local hotbarTool = bp and bp:FindFirstChild(hotbarName)
            if hotbarTool and hotbarTool:IsA("Tool") then
                return hotbarTool, false
            end
        end
    end

    -- 2. Chỉ dùng nhãn phân loại chính thức của game (ToolTip / WeaponType), không đoán theo tên vũ khí/trái
    if current and getExplicitToolCategory(current) == desiredLower then
        return current, true
    end
    if bp then
        for _, tool in ipairs(bp:GetChildren()) do
            if tool:IsA("Tool") and getExplicitToolCategory(tool) == desiredLower then
                return tool, false
            end
        end
    end

    return nil, false
end

local function equipToolByType(localPlr, char, hum, desiredType, slotDelay, heldKeys)
    if not desiredType or not char or not hum then
        return getEquippedTool(char)
    end
    local desiredLower = string.lower(desiredType)
    local prevEquipped = getEquippedTool(char)
    local tool, alreadyEquipped = findToolByType(localPlr, char, desiredType)
    if tool and alreadyEquipped then
        return tool
    end

    -- Không ép Busy=false nữa: chờ server thật sự nhận (ping-aware) rồi mới equip
    local function waitServerReady()
        waitNotBusy(char, 0.35 + getLivePingSec() * 2, nil, false)
    end

    local genv = type(getgenv) == "function" and getgenv() or nil
    local isMob = (genv and genv.__ZEN_IS_MOBILE == true)
        or (UserInputService.TouchEnabled and not UserInputService.MouseEnabled)
    local minEquipSec = math.max(isMob and 0.11 or 0.16, tonumber(slotDelay) or (isMob and 0.11 or 0.16))
    local timeout = getEquipTimeout()

    local function tryHumEquip(targetTool, timeoutSec)
        if not targetTool then
            return false
        end
        local equipStart = os.clock()
        local deadline = equipStart + (timeoutSec or 0.40)
        local unequipAt = equipStart + (timeoutSec or 0.40) * 0.6
        local lastTry = 0
        local triedUnequip = false
        while os.clock() < deadline do
            if targetTool.Parent == char then
                local rem = minEquipSec - (os.clock() - equipStart)
                if rem > 0 then
                    task.wait(rem)
                end
                return true
            end
            -- Chỉ UnequipTools khi đang cầm tool KHÁC mà không chịu đổi
            local cur = getEquippedTool(char)
            if cur and cur ~= targetTool and not triedUnequip and os.clock() >= unequipAt then
                triedUnequip = true
                pcall(function()
                    hum:UnequipTools()
                end)
            end
            if (os.clock() - lastTry) >= 0.10 then
                lastTry = os.clock()
                pcall(function()
                    hum:EquipTool(targetTool)
                end)
            end
            RunService.Heartbeat:Wait()
        end
        return targetTool.Parent == char
    end

    -- Ưu tiên 1: hum:EquipTool khi đã tìm thấy Tool (PC + Mobile)
    if tool and not alreadyEquipped then
        waitServerReady()
        if tryHumEquip(tool, timeout) then
            return tool
        end
    end

    -- Fallback: phím slot (1 lần, equipSlot tự chặn bấm lặp / toggle)
    local slotKey = TOOL_FALLBACK_SLOT[desiredLower]
    if slotKey and heldKeys and (not tool or not isSlotUiSelected(localPlr, tool.Name)) then
        if not tool then
            waitServerReady()
        end
        local slotTool = equipSlot(localPlr, char, hum, slotKey, slotDelay, heldKeys)
        if slotTool and slotTool.Parent == char then
            if tool then
                if slotTool == tool then
                    return slotTool
                end
            else
                local cat = getExplicitToolCategory(slotTool)
                if slotTool ~= prevEquipped and (cat == nil or cat == desiredLower) then
                    return slotTool
                end
            end
        end
    end

    local matchedEq, isMatch = findToolByType(localPlr, char, desiredType)
    if isMatch and matchedEq and matchedEq.Parent == char then
        return matchedEq
    end
    if tool and tool.Parent == char then
        return tool
    end
    return nil
end

local function isSkillOnCooldown(localPlr, tool, key)
    if not tool then
        return false
    end
    local playerGui = localPlr:FindFirstChildOfClass("PlayerGui")
    local mainGui = playerGui and playerGui:FindFirstChild("Main")
    local skillsGui = mainGui and mainGui:FindFirstChild("Skills")
    local toolFrame = skillsGui and skillsGui:FindFirstChild(tool.Name)
    local keyFrame = toolFrame and toolFrame:FindFirstChild(key)
    local cdFrame = keyFrame and keyFrame:FindFirstChild("Cooldown")
    if cdFrame and cdFrame:IsA("GuiObject") and cdFrame.Visible then
        return cdFrame.Size.X.Scale > 0.02
    end
    return false
end

local motionTracker = {
    Root = nil :: BasePart?,
    PrevVel = Vector3.zero,
    SmoothVel = Vector3.zero,
    Accel = Vector3.zero,
    LastTime = 0,
}

local function updateMotionTracker(targetRoot)
    local now = os.clock()
    local vel = targetRoot.AssemblyLinearVelocity
    if motionTracker.Root ~= targetRoot or (now - motionTracker.LastTime) > 0.25 then
        motionTracker.Root = targetRoot
        motionTracker.PrevVel = vel
        motionTracker.SmoothVel = vel
        motionTracker.Accel = Vector3.zero
        motionTracker.LastTime = now
        return vel, Vector3.zero
    end

    local dt = now - motionTracker.LastTime
    if dt < 0.012 then
        return motionTracker.SmoothVel, motionTracker.Accel
    end

    local alpha = math.clamp(dt * 16, 0.15, 0.70)
    local smoothVel = motionTracker.SmoothVel:Lerp(vel, alpha)
    local rawAccel = (smoothVel - motionTracker.PrevVel) / dt
    local horizAccel = Vector3.new(rawAccel.X, 0, rawAccel.Z)
    if horizAccel.Magnitude > 90 then
        horizAccel = horizAccel.Unit * 90
    end

    motionTracker.PrevVel = smoothVel
    motionTracker.SmoothVel = smoothVel
    motionTracker.Accel = horizAccel
    motionTracker.LastTime = now
    return smoothVel, horizAccel
end

local function getPredictedPos(targetRoot, predictMovement, localRoot, predictStrength, toolType)
    local pos = targetRoot.Position
    if not predictMovement then
        return pos
    end

    local rawVel = targetRoot.AssemblyLinearVelocity
    local vel, accel = updateMotionTracker(targetRoot)
    local horizSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
    local rawHorizSpeed = Vector3.new(rawVel.X, 0, rawVel.Z).Magnitude
    -- Nếu địch bị hất văng/knockback quá mạnh hoặc đứng yên thì không phóng đại dự đoán
    if horizSpeed <= 1.2 or rawVel.Magnitude >= 220 or math.abs(rawVel.Y) > 75 then
        return pos
    end

    local isGun = (type(toolType) == "string" and string.lower(toolType) == "gun")
    local dist = (localRoot and localRoot.Parent) and (localRoot.Position - pos).Magnitude or 30
    local projSpeed = isGun and 420 or 260
    local travelTime = math.clamp(dist / projSpeed, 0, isGun and 0.11 or 0.18)
    local strength = math.clamp(tonumber(predictStrength) or 1.0, 0.3, 2.0)
    local leadTime = math.clamp((getLivePingSec() + 0.04 + travelTime) * strength, 0.04, isGun and 0.24 or 0.34)

    -- Khi vừa ăn đòn Sword/Fruit (tốc độ tức thời/knockback > 45), giảm mạnh leadTime và bỏ gia tốc
    local useAccel = accel
    if horizSpeed > 45 or rawHorizSpeed > 52 then
        leadTime = leadTime * 0.25
        useAccel = Vector3.zero
    end

    local horizLead = Vector3.new(vel.X, 0, vel.Z) * leadTime + useAccel * (0.22 * leadTime * leadTime)
    local maxLeadStuds = isGun and math.clamp(dist * 0.16, 1.5, 7.5) or math.clamp(dist * 0.22, 2.5, 10.5)
    if horizLead.Magnitude > maxLeadStuds then
        horizLead = horizLead.Unit * maxLeadStuds
    end

    local vertLead = math.clamp(vel.Y * (isGun and 0.025 or 0.04), -1.8, 1.8)
    return Vector3.new(pos.X + horizLead.X, pos.Y + vertLead, pos.Z + horizLead.Z)
end

function AutoCombo.Build(tab, ctx)
    local Core = ctx.Core
    local Components = ctx.Components
    local Library = ctx.WindUI or ctx.Library
    local localPlr = Players.LocalPlayer

    local cfg = {}
    for k, v in pairs(DEFAULT_CFG) do
        cfg[k] = v
    end
    local okLoad, saved = Core.SafeReadJson(CONFIG_PATH, nil)
    if okLoad and type(saved) == "table" then
        if tonumber(saved.ConfigVersion) == DEFAULT_CFG.ConfigVersion then
            for k, v in pairs(saved) do
                if cfg[k] ~= nil and type(v) == type(cfg[k]) then
                    cfg[k] = v
                end
            end
        else
            for _, keepKey in ipairs({
                "TriggerKey", "DetectionRange", "ComboRange",
                "TargetPriority", "TargetMode", "SavedCombo", "SequenceText",
                "StepDelay", "SlotDelay", "FastComboMode", "FaceTargetOnCast",
                "IgnoreTeammates", "RequirePvPCheck", "CancelOnTargetLost",
                "TargetESP", "SilentAim", "PredictMovement", "PredictStrength",
            }) do
                if saved[keepKey] ~= nil and type(saved[keepKey]) == type(cfg[keepKey]) then
                    cfg[keepKey] = saved[keepKey]
                end
            end
        end
    end
    cfg.AutoBusoHaki = true

    local state = "SẴN SÀNG"
    local currentTarget = nil
    local currentDist = nil
    local currentSkill = "-"
    local stepIdx = 0
    local totalSteps = #parseSequence(cfg.SequenceText)
    local lastReason = "Sẵn sàng kích hoạt Macro"
    local comboRunning = false
    local activeComboTargetModel = nil
    local activeComboTargetPlayer = nil
    local activeComboToolType = nil
    local mochiPullOverridePos = nil
    local cancelRequested = false
    local comboRunId = 0
    local activeComboThread = nil
    local uiDirty = true
    local heldKeys = {}

    local genv = type(getgenv) == "function" and getgenv() or {}
    if type(genv.__ZEN_AIM_STATE) == "table" then
        genv.__ZEN_AIM_STATE.Active = false
        genv.__ZEN_AIM_STATE.TargetPos = nil
    end

    genv.__ZEN_COMBO_RUNNING = false
    local silentMouse = Core.GetSilentMouse()

    local function clearOwnedSilentMouse()
        if silentMouse.Owner == "AutoCombo" or not genv.__ZEN_AIMBOT_ACTIVE then
            silentMouse.Active = false
            silentMouse.TargetPos = nil
            silentMouse.TargetPart = nil
            silentMouse.OriginPos = nil
            silentMouse.Owner = nil
        end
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

    -- Pure Silent Aim: shared hooks owned by Core (prevents init-order coupling & mobile startup crash)
    local isMobileClient = Core.IsMobileClient()
    genv.__ZEN_IS_MOBILE = isMobileClient
    local inputAdapter = isMobileClient and MobileInputAdapter or PcInputAdapter
    activeInputAdapter = inputAdapter

    local origLastInputTbl, origLastInputIsMobile, origLastInputGet, origLastInputFire = nil, nil, nil, nil
    local origMobileUiTbl, origCreateCtxBtn, origUnbindCtxBtn = nil, nil, nil

    -- Khóa LastInput về "Touch" trên Mobile để thanh máu / nút chiêu không bị nhảy qua lại PC <-> Mobile
    if isMobileClient then
        pcall(function()
            local mods = ReplicatedStorage:FindFirstChild("Modules")
            local lastInputMod = mods and mods:FindFirstChild("LastInput")
            if lastInputMod and lastInputMod:IsA("ModuleScript") then
                local li = require(lastInputMod)
                if type(li) == "table" and not genv.__ZEN_MOBILE_INPUT_LOCKED then
                    genv.__ZEN_MOBILE_INPUT_LOCKED = true
                    origLastInputTbl = li
                    origLastInputIsMobile = li.IsMobile
                    origLastInputGet = li.Get
                    li.IsMobile = function()
                        return true
                    end
                    li.Get = function()
                        return "Touch", "Touch"
                    end
                    if type(li.Changed) == "table" and type(li.Changed.Fire) == "function" then
                        local origFire = li.Changed.Fire
                        origLastInputFire = origFire
                        li.Changed.Fire = function(self, newMode, oldMode, ...)
                            if newMode ~= "Touch" then
                                return
                            end
                            return origFire(self, newMode, oldMode, ...)
                        end
                    end
                end
            end
        end)

        pcall(function()
            local ctrls = ReplicatedStorage:FindFirstChild("Controllers")
            local uiCtrls = ctrls and ctrls:FindFirstChild("UI")
            local mobileUiMod = uiCtrls and uiCtrls:FindFirstChild("MobileUIController")
            if mobileUiMod and mobileUiMod:IsA("ModuleScript") then
                local mobileUi = require(mobileUiMod)
                genv.__ZEN_MOBILE_ACTIONS = genv.__ZEN_MOBILE_ACTIONS or {}
                if type(mobileUi) == "table"
                    and type(mobileUi.CreateContextButton) == "function"
                    and not genv.__ZEN_MOBILE_UI_HOOKED then
                    genv.__ZEN_MOBILE_UI_HOOKED = true
                    origMobileUiTbl = mobileUi
                    local origCreateCtx = mobileUi.CreateContextButton
                    origCreateCtxBtn = origCreateCtx
                    mobileUi.CreateContextButton = function(a1, a2, a3, ...)
                        local actionName, cb = a1, a2
                        if type(a1) == "table" then
                            actionName, cb = a2, a3
                        end
                        if type(actionName) == "string" and type(cb) == "function" then
                            genv.__ZEN_MOBILE_ACTIONS[actionName] = cb
                        end
                        return origCreateCtx(a1, a2, a3, ...)
                    end
                    if type(mobileUi.UnbindContextButton) == "function" then
                        local origUnbindCtx = mobileUi.UnbindContextButton
                        origUnbindCtxBtn = origUnbindCtx
                        mobileUi.UnbindContextButton = function(a1, a2, ...)
                            local actionName = (type(a1) == "table") and a2 or a1
                            if type(actionName) == "string" and type(genv.__ZEN_MOBILE_ACTIONS) == "table" then
                                genv.__ZEN_MOBILE_ACTIONS[actionName] = nil
                            end
                            return origUnbindCtx(a1, a2, ...)
                        end
                    end
                end
            end
        end)
    end

    pcall(function()
        RunService:UnbindFromRenderStep("ZEN_SilentAimPost")
    end)
    RunService:BindToRenderStep("ZEN_SilentAimPost", Enum.RenderPriority.Last.Value + 5, function()
        if Core.State.Disposed or genv.__ZEN_BF_MOUSE_PROXY == true or not silentMouse.Active or not silentMouse.TargetPos or not bfMouseTable then
            return
        end
        bfMouseTable.Hit = buildAimCFrame(silentMouse.TargetPos, silentMouse.OriginPos)
        if silentMouse.TargetPart and silentMouse.TargetPart.Parent then
            bfMouseTable.Target = silentMouse.TargetPart
        end
    end)

    -- Target ESP
    local espHighlight = nil
    local espBillboard = nil
    local espNameLabel = nil
    local espTargetModel = nil
    local tracerLine = nil
    local predictCircle = nil
    local espGuiOverlay = nil
    local guiTracerFrame = nil
    local guiPredictFrame = nil

    local function getOverlayParent()
        return Core.GetSafeGuiParent()
    end

    local function ensureEspOverlay()
        if espGuiOverlay and espGuiOverlay.Parent then
            return espGuiOverlay
        end
        local parent = getOverlayParent()
        if not parent then
            return nil
        end
        local gui = Instance.new("ScreenGui")
        gui.Name = Core.RandomTagName()
        gui.IgnoreGuiInset = true
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 10
        gui.Parent = parent
        Core.TrackInstance(gui)
        espGuiOverlay = gui
        return gui
    end

    if not isMobileClient and (type(Drawing) == "table" or type(Drawing) == "userdata") and type(Drawing.new) == "function" then
        local okLine, lineObj = pcall(Drawing.new, "Line")
        if okLine and lineObj then
            lineObj.Color = Color3.fromRGB(0, 229, 255)
            lineObj.Thickness = 1.6
            lineObj.Transparency = 0.85
            lineObj.Visible = false
            tracerLine = lineObj
        end
        local okCircle, circleObj = pcall(Drawing.new, "Circle")
        if okCircle and circleObj then
            circleObj.Color = Color3.fromRGB(157, 78, 221)
            circleObj.Radius = 6
            circleObj.Thickness = 2
            circleObj.Filled = false
            circleObj.Transparency = 0.9
            circleObj.Visible = false
            predictCircle = circleObj
        end
    end

    if not tracerLine or not predictCircle then
        local overlay = ensureEspOverlay()
        if overlay then
            if not tracerLine then
                local lineFrame = Instance.new("Frame")
                lineFrame.Name = Core.RandomTagName()
                lineFrame.AnchorPoint = Vector2.new(0.5, 0.5)
                lineFrame.Position = UDim2.fromOffset(0, 0)
                lineFrame.Size = UDim2.fromOffset(1, 2)
                lineFrame.BorderSizePixel = 0
                lineFrame.BackgroundColor3 = Color3.fromRGB(0, 229, 255)
                lineFrame.BackgroundTransparency = 0.15
                lineFrame.Visible = false
                lineFrame.Parent = overlay
                guiTracerFrame = lineFrame
            end
            if not predictCircle then
                local dotFrame = Instance.new("Frame")
                dotFrame.Name = Core.RandomTagName()
                dotFrame.AnchorPoint = Vector2.new(0.5, 0.5)
                dotFrame.Position = UDim2.fromOffset(0, 0)
                dotFrame.Size = UDim2.fromOffset(12, 12)
                dotFrame.BorderSizePixel = 0
                dotFrame.BackgroundTransparency = 1
                dotFrame.Visible = false
                dotFrame.Parent = overlay

                local corner = Instance.new("UICorner")
                corner.CornerRadius = UDim.new(1, 0)
                corner.Parent = dotFrame

                local stroke = Instance.new("UIStroke")
                stroke.Color = Color3.fromRGB(157, 78, 221)
                stroke.Thickness = 2
                stroke.Transparency = 0.1
                stroke.Parent = dotFrame

                guiPredictFrame = dotFrame
            end
        end
    end

    local espLastText, espLastColorKey = nil, nil
    local function clearESP(destroy)
        if destroy then
            if espHighlight then
                pcall(function() espHighlight:Destroy() end)
                espHighlight = nil
            end
            if espBillboard then
                pcall(function() espBillboard:Destroy() end)
                espBillboard = nil
                espNameLabel = nil
            end
        else
            -- Pool: chỉ ẩn trong safeGuiParent, giữ instance để tái sử dụng khi đổi mục tiêu
            if espHighlight and (espHighlight.Adornee ~= nil or espHighlight.Enabled) then
                pcall(function()
                    espHighlight.Adornee = nil
                    espHighlight.Enabled = false
                end)
            end
            if espBillboard and (espBillboard.Adornee ~= nil or espBillboard.Enabled) then
                pcall(function()
                    espBillboard.Adornee = nil
                    espBillboard.Enabled = false
                end)
            end
        end
        espTargetModel = nil
        espLastText, espLastColorKey = nil, nil
        if tracerLine then
            pcall(function() tracerLine.Visible = false end)
        end
        if predictCircle then
            pcall(function() predictCircle.Visible = false end)
        end
        if guiTracerFrame then
            guiTracerFrame.Visible = false
        end
        if guiPredictFrame then
            guiPredictFrame.Visible = false
        end
    end

    local function ensureESPForTarget(targetModel, targetName, dist, hp, maxHp, inComboRange)
        if not cfg.TargetESP or not targetModel or not targetModel.Parent then
            clearESP()
            return
        end
        local root = targetModel:FindFirstChild("HumanoidRootPart")
        if not root or not root:IsA("BasePart") then
            clearESP()
            return
        end

        if espTargetModel ~= targetModel
            or not espHighlight or not espHighlight.Parent or not espHighlight.Enabled
            or not espBillboard or not espBillboard.Parent or not espBillboard.Enabled then
            espTargetModel = targetModel
            espLastText, espLastColorKey = nil, nil
            local safeParent = getOverlayParent()
            local reused = false
            if espHighlight and espHighlight.Parent and espBillboard and espBillboard.Parent and espNameLabel then
                reused = pcall(function()
                    espHighlight.Adornee = targetModel
                    espHighlight.Enabled = true
                    espBillboard.Adornee = root
                    espBillboard.Enabled = true
                end)
                if not reused then
                    pcall(function() espHighlight:Destroy() end)
                    pcall(function() espBillboard:Destroy() end)
                    espHighlight, espBillboard, espNameLabel = nil, nil, nil
                end
            end
            if not reused and safeParent then
                local okHl, hl = pcall(function()
                    local h = Instance.new("Highlight")
                    h.Name = Core.RandomTagName()
                    h.FillColor = Color3.fromRGB(0, 229, 255)
                    h.OutlineColor = Color3.fromRGB(157, 78, 221)
                    h.FillTransparency = 0.65
                    h.OutlineTransparency = 0.1
                    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                    h.Adornee = targetModel
                    h.Enabled = true
                    h.Parent = safeParent
                    Core.TrackInstance(h)
                    return h
                end)
                if okHl and hl then
                    espHighlight = hl
                end

                local bb = Instance.new("BillboardGui")
                bb.Name = Core.RandomTagName()
                bb.Size = UDim2.fromOffset(220, 44)
                bb.StudsOffset = Vector3.new(0, 4.2, 0)
                bb.AlwaysOnTop = true
                bb.MaxDistance = math.huge
                bb.ResetOnSpawn = false
                bb.Adornee = root
                bb.Enabled = true
                bb.Parent = safeParent
                Core.TrackInstance(bb)
                espBillboard = bb

                local lbl = Instance.new("TextLabel")
                lbl.Size = UDim2.fromScale(1, 1)
                lbl.BackgroundTransparency = 1
                lbl.Font = Enum.Font.GothamBold
                lbl.TextScaled = false
                lbl.TextSize = 13
                lbl.TextStrokeTransparency = 0.2
                lbl.TextColor3 = Color3.fromRGB(0, 229, 255)
                lbl.Parent = bb
                espNameLabel = lbl
            end
        end

        local colorKey = inComboRange and true or false
        if colorKey ~= espLastColorKey then
            espLastColorKey = colorKey
            local col = colorKey and Color3.fromRGB(46, 229, 157) or Color3.fromRGB(0, 229, 255)
            if espHighlight then
                espHighlight.FillColor = col
            end
            if espNameLabel then
                espNameLabel.TextColor3 = col
            end
        end
        if espNameLabel then
            local txt = string.format("%s\n[%.1f studs | HP %d/%d]", tostring(targetName), dist or 0, math.floor(hp or 0), math.max(1, math.floor(maxHp or 1)))
            if txt ~= espLastText then
                espLastText = txt
                espNameLabel.Text = txt
            end
        end
    end

    local statusCard = Components.Paragraph(tab, Core, "TRẠNG THÁI COMBO", "")
    local targetCard = Components.Paragraph(tab, Core, "THÔNG TIN MỤC TIÊU", "")
    local sequenceInput = nil
    local savedComboMap = {}
    local savedComboMetaMap = {}
    local lastSyncedSeqText = nil

    local function loadSavedCombosFromBuilder()
        local options = { "Không có" }
        local map = {}
        local metaMap = {}
        local okRead, builderData = Core.SafeReadJson("ZenHub/customcombo_builder_v3.json", nil)
        if okRead and type(builderData) == "table" and type(builderData.Slots) == "table" then
            for idx, slot in ipairs(builderData.Slots) do
                if type(slot) == "table" and type(slot.Blocks) == "table" then
                    local tokens = {}
                    local stepMetas = {}
                    local stepDelays = {}
                    local extra = type(slot.ExtraActions) == "table" and slot.ExtraActions or {}
                    local slotSoruOn = extra.SoruAim == true
                    local slotV3On = extra.RaceV3 == true
                    local slotM1On = extra.BlockM1 == true

                    for bIdx, blk in ipairs(slot.Blocks) do
                        if type(blk) == "table" and blk.Enabled ~= false then
                            local w = tostring(blk.Weapon or "Melee")
                            local s = tostring(blk.Skill or "Z")
                            local tok
                            if w == "SORU" or w == "V3" then
                                tok = w
                            elseif blk.Mode == "HOLD" and s ~= "M1" then
                                tok = string.format("%s:%s:%.1f", w, s, math.max(0.1, tonumber(blk.Hold) or 0.5))
                            else
                                tok = string.format("%s:%s", w, s)
                            end
                            local dVal = tonumber(blk.Delay) or 0.08
                            table.insert(tokens, tok)
                            table.insert(stepDelays, dVal)
                            table.insert(stepMetas, {
                                Type = "SkillBlock",
                                BlockIndex = bIdx,
                                Weapon = w,
                                Skill = s,
                                Mode = blk.Mode,
                                Hold = blk.Hold,
                                Jumps = tonumber(blk.Jumps) or 0,
                                Backup = blk.Backup or "Không Có",
                                Delay = dVal,
                                soruAim = slotSoruOn and ((blk.soruAim == true) or (blk.SoruAim == true)),
                                raceV3 = slotV3On and ((blk.raceV3 == true) or (blk.RaceV3 == true)),
                                m1 = slotM1On and ((blk.m1 == true) or (blk.M1 == true)),
                            })
                        end
                    end

                    if #tokens > 0 then
                        local label = string.format("Slot %d: %s", idx, tostring(slot.Name or ("Combo " .. idx)))
                        table.insert(options, label)
                        map[label] = table.concat(tokens, ", ")
                        metaMap[label] = {
                            ExtraActions = {
                                SoruAim = slotSoruOn,
                                RaceV3 = slotV3On,
                                BlockM1 = slotM1On,
                            },
                            Steps = stepMetas,
                            Delays = stepDelays,
                        }
                    end
                end
            end
        end
        savedComboMap = map
        savedComboMetaMap = metaMap
        return options
    end

    local function getActiveSequenceText()
        if cfg.SavedCombo and cfg.SavedCombo ~= "Không có" and type(savedComboMap[cfg.SavedCombo]) == "string" and #savedComboMap[cfg.SavedCombo] > 0 then
            return savedComboMap[cfg.SavedCombo]
        end
        return tostring(cfg.SequenceText or "")
    end

    local function getActiveBlockMeta()
        if cfg.SavedCombo and cfg.SavedCombo ~= "Không có" and type(savedComboMetaMap[cfg.SavedCombo]) == "table" then
            return savedComboMetaMap[cfg.SavedCombo]
        end
        return type(genv.__ZEN_CUSTOM_BLOCK_META) == "table" and genv.__ZEN_CUSTOM_BLOCK_META or nil
    end

    local function saveCfg()
        cfg.ConfigVersion = DEFAULT_CFG.ConfigVersion
        Core.SafeWriteJson(CONFIG_PATH, cfg)
    end

    local savedComboDropdown = nil

    genv.__ZEN_APPLY_CUSTOM_COMBO = function(seqText, perStepDelays, blockMeta)
        if type(seqText) == "string" then
            lastSyncedSeqText = seqText
            cfg.SavedCombo = "Không có"
            if savedComboDropdown and type(savedComboDropdown.Set) == "function" then
                pcall(function()
                    savedComboDropdown:Set("Không có", true)
                end)
            end
            cfg.SequenceText = seqText
            totalSteps = #parseSequence(getActiveSequenceText())
            genv.__ZEN_CUSTOM_STEP_DELAYS = perStepDelays
            genv.__ZEN_CUSTOM_BLOCK_META = blockMeta
            if sequenceInput and type(sequenceInput.Set) == "function" then
                pcall(function()
                    sequenceInput:Set(seqText, true)
                end)
            end
            saveCfg()
            uiDirty = true
        end
    end

    local function isInSafeZone(char, root)
        return Core.IsInSafeZone(char, root)
    end

    local function isPvpReady(plr, char, root, isLocal)
        if not plr or not char then
            return false
        end
        return not Core.IsPvpBlocked(localPlr, plr, char, root, {
            isLocal = isLocal == true,
            checkLocalUi = true,
        })
    end

    local function isPlayerHostile(lPlr, targetPlr, ignoreTeammates, skipPvp)
        if not targetPlr or targetPlr == lPlr or targetPlr.Parent ~= Players then
            return false
        end
        if not skipPvp and Core.IsPvpBlocked(lPlr, targetPlr, targetPlr.Character, nil, { checkLocalUi = true }) then
            return false
        end
        if ignoreTeammates then
            local t1 = lPlr.Team and lPlr.Team.Name or nil
            local t2 = targetPlr.Team and targetPlr.Team.Name or nil
            local inBloxFruits = isBloxFruits or (t1 == "Pirates" or t1 == "Marines" or t2 == "Pirates" or t2 == "Marines")
            if inBloxFruits then
                local okAlly, isAlly = pcall(function()
                    return lPlr:HasTag("Ally" .. targetPlr.Name) and targetPlr:HasTag("Ally" .. lPlr.Name)
                end)
                if okAlly and isAlly then
                    return false
                end
                if t1 == "Marines" and t2 == "Marines" then
                    return false
                end
            else
                if not lPlr.Neutral and not targetPlr.Neutral and lPlr.Team ~= nil and lPlr.Team == targetPlr.Team then
                    return false
                end
                local f1 = lPlr:GetAttribute("Faction")
                local f2 = targetPlr:GetAttribute("Faction")
                if f1 ~= nil and f2 ~= nil and f1 == f2 then
                    return false
                end
            end
        end
        return true
    end

    local function findBestTarget(maxRange)
        local localAlive, _, localRoot = isValidCharacter(localPlr.Character)
        if not localAlive or not localRoot then
            return nil, nil
        end

        local rangeLimit = tonumber(maxRange) or cfg.DetectionRange
        local useCrosshair = (cfg.TargetPriority == "Closest To Crosshair")
        local useLowestHp = (cfg.TargetPriority == "Máu thấp nhất")
        local cam = useCrosshair and Workspace.CurrentCamera or nil
        local mousePos2D = nil
        if useCrosshair then
            if isMobileClient and cam then
                local vpSize = cam.ViewportSize
                mousePos2D = Vector2.new(vpSize.X * 0.5, vpSize.Y * 0.5)
            else
                mousePos2D = UserInputService:GetMouseLocation()
            end
        end

        local bestScore = math.huge
        local bestHealth = math.huge
        local bestDist = nil
        local bestModel = nil
        local bestPlayer = nil
        local bestName = nil
        local bestHum = nil
        local bestRoot = nil
        local bestTeam = "Neutral"

        local function evaluateCandidate(model, plrObj, displayName, hum, root, teamName)
            local dist = (localRoot.Position - root.Position).Magnitude
            if dist > rangeLimit then
                return
            end

            local isBetter = false
            if useLowestHp then
                local hp = hum.Health
                if (hp < bestHealth - 0.01) or (math.abs(hp - bestHealth) <= 0.01 and (not bestDist or dist < bestDist)) then
                    isBetter = true
                end
            else
                local score = dist
                if useCrosshair and cam and mousePos2D then
                    local vp, onScreen = cam:WorldToViewportPoint(root.Position)
                    if onScreen and vp.Z > 0 then
                        score = (Vector2.new(vp.X, vp.Y) - mousePos2D).Magnitude
                    else
                        score = 100000 + dist
                    end
                end
                if score < bestScore then
                    bestScore = score
                    isBetter = true
                end
            end

            if isBetter then
                bestHealth = hum.Health
                bestDist = dist
                bestModel = model
                bestPlayer = plrObj
                bestName = displayName
                bestHum = hum
                bestRoot = root
                bestTeam = teamName
            end
        end

        for _, candidate in ipairs(Players:GetPlayers()) do
            if isPlayerHostile(localPlr, candidate, cfg.IgnoreTeammates, not cfg.RequirePvPCheck) then
                local alive, hum, root = isValidCharacter(candidate.Character)
                if alive and hum and root then
                    if not cfg.RequirePvPCheck or isPvpReady(candidate, candidate.Character, root, false) then
                        evaluateCandidate(
                            candidate.Character,
                            candidate,
                            candidate.DisplayName .. " (@" .. candidate.Name .. ")",
                            hum,
                            root,
                            candidate.Team and candidate.Team.Name or "Neutral"
                        )
                    end
                end
            end
        end

        if cfg.TargetMode == "Players + Enemies (NPC)" then
            local enemiesFolder = Workspace:FindFirstChild("Enemies")
            if enemiesFolder then
                for _, npc in ipairs(enemiesFolder:GetChildren()) do
                    local alive, hum, root = isValidCharacter(npc)
                    if alive and hum and root then
                        evaluateCandidate(npc, nil, "[NPC] " .. npc.Name, hum, root, "Enemy NPC")
                    end
                end
            end
        end

        if not bestModel then
            return nil, nil
        end
        return {
            Model = bestModel,
            Player = bestPlayer,
            Name = bestName,
            Humanoid = bestHum,
            Root = bestRoot,
            Team = bestTeam,
        }, bestDist
    end

    -- Ưu tiên mục tiêu Aimbot đang khóa (nếu hợp lệ và trong ComboRange) để tránh bị người đứng cạnh cướp lock
    local function getAimbotLockCandidate(maxRange)
        local getLock = genv.__ZEN_AIMBOT_GET_LOCK
        if type(getLock) ~= "function" then
            return nil, nil
        end
        local lt = getLock()
        if type(lt) ~= "table" or not lt.Model or not lt.Model.Parent then
            return nil, nil
        end
        local alive, hum, root = isValidCharacter(lt.Model)
        if not alive or not hum or not root then
            return nil, nil
        end
        local localAlive, _, localRoot = isValidCharacter(localPlr.Character)
        if not localAlive or not localRoot then
            return nil, nil
        end
        local plrObj = lt.Player
        if plrObj then
            if plrObj == localPlr or not isPlayerHostile(localPlr, plrObj, cfg.IgnoreTeammates, not cfg.RequirePvPCheck) then
                return nil, nil
            end
            if cfg.RequirePvPCheck and not isPvpReady(plrObj, lt.Model, root, false) then
                return nil, nil
            end
        end
        local d = (localRoot.Position - root.Position).Magnitude
        if d > (tonumber(maxRange) or cfg.ComboRange) then
            return nil, nil
        end
        return {
            Model = lt.Model,
            Player = plrObj,
            Name = plrObj and (plrObj.DisplayName .. " (@" .. plrObj.Name .. ")") or tostring(lt.Name),
            Humanoid = hum,
            Root = root,
            Team = plrObj and (plrObj.Team and plrObj.Team.Name or "Neutral") or "Enemy NPC",
        }, d
    end

    local function updateSilentAim(tool, targetRoot, faceTarget, maxAimDist, toolType)
        if not targetRoot or not targetRoot.Parent then
            return
        end
        local char = localPlr.Character
        local lRoot = char and char:FindFirstChild("HumanoidRootPart")
        local effectiveType = toolType or activeComboToolType or (tool and getExplicitToolCategory(tool))
        local aimPos = getPredictedPos(targetRoot, cfg.PredictMovement, lRoot, cfg.PredictStrength, effectiveType)
        local originPos = lRoot and lRoot.Position or nil
        if maxAimDist and originPos then
            local delta = aimPos - originPos
            if delta.Magnitude > maxAimDist then
                aimPos = originPos + delta.Unit * maxAimDist
            end
        end

        if cfg.SilentAim then
            silentMouse.Owner = "AutoCombo"
            silentMouse.Active = true
            silentMouse.TargetPos = aimPos
            silentMouse.TargetPart = targetRoot
            silentMouse.OriginPos = originPos

            if bfMouseTable and genv.__ZEN_BF_MOUSE_PROXY ~= true then
                bfMouseTable.Hit = buildAimCFrame(aimPos, originPos)
                bfMouseTable.Target = targetRoot
            end
        end

        local mousePosVal = tool and tool:FindFirstChild("MousePos")
        if mousePosVal and mousePosVal:IsA("Vector3Value") then
            mousePosVal.Value = aimPos
        end

        -- Chỉ xoay HumanoidRootPart phẳng ngang lúc tung chiêu (KHÔNG xoay Camera)
        if faceTarget and cfg.FaceTargetOnCast then
            Core.FaceTargetSafe(localPlr.Character, lRoot, aimPos, 0.45)
        else
            Core.RestoreAutoRotate()
        end
    end

    local function getPriorityLabel()
        if cfg.TargetPriority == "Closest To Crosshair" then
            return "Gần tâm chuột"
        elseif cfg.TargetPriority == "Máu thấp nhất" then
            return "Máu thấp nhất"
        end
        return "Gần nhất"
    end

    local lastSeqKey, lastSeqCount = nil, 0
    local lastStatusTitle, lastStatusBody, lastTargetTitle, lastTargetBody = nil, nil, nil, nil
    local function refreshUI()
        local activeSeq = getActiveSequenceText()
        if activeSeq ~= lastSeqKey then
            lastSeqKey = activeSeq
            lastSeqCount = #parseSequence(activeSeq)
        end
        totalSteps = lastSeqCount
        local sTitle = string.format("TRẠNG THÁI: %s  |  MACRO (%s)", state, tostring(cfg.TriggerKey))
        local sBody = string.format(
            "Bước hiện tại: %s  (%d / %d)\nChuỗi chiêu: %s\nTình trạng: %s",
            currentSkill,
            stepIdx,
            totalSteps,
            #activeSeq > 0 and activeSeq or "(Trống)",
            lastReason
        )
        if sTitle ~= lastStatusTitle or sBody ~= lastStatusBody then
            lastStatusTitle, lastStatusBody = sTitle, sBody
            Components.UpdateParagraph(statusCard, Core, sTitle, sBody)
        end

        local priorityLabel = getPriorityLabel()
        if currentTarget and currentDist then
            local hp = currentTarget.Humanoid and math.floor(currentTarget.Humanoid.Health) or 0
            local maxHp = currentTarget.Humanoid and math.max(1, math.floor(currentTarget.Humanoid.MaxHealth)) or 1
            local inCombo = currentDist <= cfg.ComboRange
            local inRange = inCombo and "TRONG TẦM COMBO" or "NGOÀI TẦM COMBO"
            local tTitle = "Mục tiêu: " .. tostring(currentTarget.Name)
            local tBody = string.format(
                "Khoảng cách: %.1f studs (%s)\nƯu tiên: %s  |  Phe: %s  |  Máu: %d / %d",
                currentDist,
                inRange,
                priorityLabel,
                tostring(currentTarget.Team),
                hp,
                maxHp
            )
            if tTitle ~= lastTargetTitle or tBody ~= lastTargetBody then
                lastTargetTitle, lastTargetBody = tTitle, tBody
                Components.UpdateParagraph(targetCard, Core, tTitle, tBody)
            end
            ensureESPForTarget(currentTarget.Model, currentTarget.Name, currentDist, hp, maxHp, inCombo)
        else
            local tTitle = "Mục tiêu: Không có"
            local tBody = string.format(
                "Ưu tiên: %s  |  Quét: %d studs  |  Tầm combo: %d studs",
                priorityLabel,
                cfg.DetectionRange,
                cfg.ComboRange
            )
            if tTitle ~= lastTargetTitle or tBody ~= lastTargetBody then
                lastTargetTitle, lastTargetBody = tTitle, tBody
                Components.UpdateParagraph(targetCard, Core, tTitle, tBody)
            end
            clearESP()
        end
    end

    local function stopCombo(reason)
        comboRunId += 1
        cancelRequested = true
        comboRunning = false
        activeComboTargetModel = nil
        activeComboTargetPlayer = nil
        activeComboToolType = nil
        mochiPullOverridePos = nil
        genv.__ZEN_COMBO_RUNNING = false
        if activeComboThread and coroutine.status(activeComboThread) ~= "dead" then
            pcall(task.cancel, activeComboThread)
        end
        activeComboThread = nil
        releaseAllHeldKeys(heldKeys)
        clearOwnedSilentMouse()
        Core.RestoreAutoRotate()
        clearStaleBusyIfNotHolding(localPlr.Character)
        currentSkill = "-"
        stepIdx = 0
        lastReason = reason or "Đã dừng"
        state = "SẴN SÀNG"
        uiDirty = true
        refreshUI()
    end

    local lastBusoFireAt = 0
    local function ensureBusoHaki()
        if Core.State.Disposed or not cfg.AutoBusoHaki then
            return
        end
        if UserInputService:GetFocusedTextBox() then
            return
        end
        local alive, _, _ = isValidCharacter(localPlr.Character)
        if not alive then
            return
        end
        local char = localPlr.Character
        local hasBuso = char:FindFirstChild("HasBuso") ~= nil
            or char:GetAttribute("HasBuso") == true
            or char:GetAttribute("Buso") == true
            or localPlr:GetAttribute("HasBuso") == true
        if hasBuso then
            return
        end
        local now = os.clock()
        if (now - lastBusoFireAt) < 1.5 then
            return
        end
        lastBusoFireAt = now
        local remotes = ReplicatedStorage:FindFirstChild("Remotes")
        local commE = remotes and remotes:FindFirstChild("CommE")
        if commE and commE:IsA("RemoteEvent") then
            pcall(function()
                commE:FireServer("Buso")
            end)
            return
        end
        inputAdapter.busoFallback(heldKeys)
    end

    local function executeCombo(targetData, myRunId)
        pcall(Core.EnsureSilentAimHooks)
        comboRunning = true
        activeComboTargetModel = targetData and targetData.Model or nil
        activeComboTargetPlayer = targetData and targetData.Player or nil
        activeComboToolType = nil
        mochiPullOverridePos = nil
        genv.__ZEN_COMBO_RUNNING = true
        cancelRequested = false
        state = "ĐANG CHẠY COMBO"
        do
            local hs = genv.__ZEN_COMBO_HUD_STATE
            if type(hs) ~= "table" then
                hs = {}
                genv.__ZEN_COMBO_HUD_STATE = hs
            end
            hs.Running = true
            hs.Title = "STARTING COMBO..."
            hs.Sub = ""
        end
        local steps = parseSequence(getActiveSequenceText())
        totalSteps = #steps
        local startedAt = os.clock()
        local lastSlotKey = nil

        local function shouldAbort()
            if Core.State.Disposed or cancelRequested or (myRunId ~= comboRunId) then
                return true
            end
            local localAlive = isValidCharacter(localPlr.Character)
            if not localAlive then
                lastReason = "Nhân vật đã chết hoặc đang hồi sinh"
                return true
            end
            if cfg.RequirePvPCheck then
                local lChar = localPlr.Character
                local lRoot = lChar and lChar:FindFirstChild("HumanoidRootPart")
                if not isPvpReady(localPlr, lChar, lRoot, true) then
                    lastReason = "Bạn đang tắt PvP hoặc ở Vùng An Toàn"
                    return true
                end
                if targetData and targetData.Player then
                    local tModel = targetData.Model
                    local tRoot = tModel and tModel:FindFirstChild("HumanoidRootPart")
                    if not isPvpReady(targetData.Player, tModel, tRoot, false) then
                        lastReason = "Mục tiêu đang tắt PvP hoặc ở Vùng An Toàn"
                        return true
                    end
                end
            end
            return false
        end

        ensureBusoHaki()

        for i, step in ipairs(steps) do
            if shouldAbort() then
                break
            end
            if (os.clock() - startedAt) > COMBO_TIMEOUT then
                lastReason = "Hết thời gian chờ combo"
                break
            end

            local localAlive, localHum, localRoot = isValidCharacter(localPlr.Character)
            local targetAlive, _, targetRoot = isValidCharacter(targetData.Model)
            if not localAlive or not localHum or not localRoot then
                lastReason = "Nhân vật đã chết"
                break
            end
            if not targetAlive or not targetRoot then
                lastReason = "Mục tiêu đã chết hoặc mất dấu"
                break
            end

            local dist = (localRoot.Position - targetRoot.Position).Magnitude
            currentDist = dist
            if cfg.CancelOnTargetLost and dist > math.max(cfg.ComboRange + 120, 260) then
                lastReason = "Mục tiêu ra ngoài tầm combo"
                break
            end
            if cfg.RequirePvPCheck then
                if not isPvpReady(localPlr, localPlr.Character, localRoot, true) then
                    lastReason = "Bạn đang tắt PvP hoặc ở Vùng An Toàn"
                    break
                end
                if targetData.Player and not isPvpReady(targetData.Player, targetData.Model, targetRoot, false) then
                    lastReason = "Mục tiêu đang tắt PvP hoặc ở Vùng An Toàn"
                    break
                end
            end

            local char = localPlr.Character
            if not step.NoToolRequired then
                local hsWait = genv.__ZEN_COMBO_HUD_STATE
                if type(hsWait) == "table" then
                    hsWait.Running = true
                    hsWait.Title = "CHUẨN BỊ: " .. string.upper(tostring(step.Label or "SKILL"))
                    hsWait.Sub = ""
                end
                if cfg.FastComboMode then
                    waitNotBusy(char, 0.62, shouldAbort, true)
                else
                    local _, alreadyEq = findToolByType(localPlr, char, step.ToolType)
                    if not step.IsClick or not alreadyEq then
                        waitNotBusy(char, 1.20, shouldAbort, false)
                    end
                end
            end
            if shouldAbort() then
                break
            end

            currentSkill = step.Label
            stepIdx = i
            local nextStep = steps[i + 1]
            local nextLabel = nextStep and tostring(nextStep.Label or "NEXT") or "FINISH"
            local hudState = genv.__ZEN_COMBO_HUD_STATE
            if type(hudState) ~= "table" then
                hudState = {}
                genv.__ZEN_COMBO_HUD_STATE = hudState
            end
            hudState.Running = true
            hudState.Title = string.upper(tostring(step.Label or "COMBO"))
            hudState.Sub = nextStep and ("NEXT: " .. string.upper(nextLabel)) or ""

            if step.Kind == "Slot" then
                lastSlotKey = step.Key
                lastReason = "Đang rút " .. step.Label
                if cfg.SilentAim then
                    updateSilentAim(getEquippedTool(char), targetRoot, false)
                end
                equipSlot(localPlr, char, localHum, step.Key, cfg.SlotDelay, heldKeys)
                refreshUI()
            else
                local tool = nil
                local activeStep = step
                local blockMetaTable = getActiveBlockMeta()
                local stepMeta = blockMetaTable and ((type(blockMetaTable.Steps) == "table" and blockMetaTable.Steps[i]) or blockMetaTable[i]) or nil

                local function tryResolveBackup()
                    if type(stepMeta) ~= "table" then
                        return nil, nil
                    end
                    local bType = stepMeta.BackupToolType
                    local bKeyRaw = stepMeta.BackupKey
                    if (type(bType) ~= "string" or #bType == 0 or type(bKeyRaw) ~= "string" or #bKeyRaw == 0)
                        and type(stepMeta.Backup) == "string"
                        and #stepMeta.Backup > 0
                        and stepMeta.Backup ~= "Không Có"
                    then
                        local parsedType, parsedKey = string.match(stepMeta.Backup, "^([^:]+):([A-Za-z0-9]+)$")
                        if parsedType and parsedKey then
                            bType = parsedType
                            bKeyRaw = parsedKey
                        end
                    end
                    if type(bType) ~= "string" or #bType == 0 or type(bKeyRaw) ~= "string" or #bKeyRaw == 0 then
                        return nil, nil
                    end
                    local bKey = string.upper(bKeyRaw)
                    local bIsClick = (bKey == "M1" or bKey == "CLICK")
                    if not bIsClick and not KEYCODE_MAP[bKey] then
                        return nil, nil
                    end
                    local bCand = findToolByType(localPlr, char, bType)
                    if bCand and not bIsClick and isSkillOnCooldown(localPlr, bCand, bKey) then
                        return nil, nil
                    end
                    local bTool = equipToolByType(localPlr, char, localHum, bType, cfg.SlotDelay, heldKeys)
                    if bTool and bTool.Parent == char and (bIsClick or not isSkillOnCooldown(localPlr, bTool, bKey)) then
                        return bTool, {
                            Kind = "Skill",
                            ToolType = bType,
                            Key = bIsClick and "M1" or bKey,
                            IsClick = bIsClick,
                            HoldDuration = 0,
                            Label = bType .. ":" .. (bIsClick and "M1" or bKey),
                        }
                    end
                    return nil, nil
                end

                if not activeStep.NoToolRequired then
                    local usedBackup = false
                    local candidateTool = findToolByType(localPlr, char, activeStep.ToolType)
                    if candidateTool and not activeStep.IsClick and isSkillOnCooldown(localPlr, candidateTool, activeStep.Key) then
                        local bTool, bStep = tryResolveBackup()
                        if bTool and bStep then
                            tool = bTool
                            activeStep = bStep
                            usedBackup = true
                            currentSkill = activeStep.Label .. " (Dự phòng)"
                        else
                            lastReason = activeStep.Label .. " đang hồi chiêu (Bỏ qua)"
                            refreshUI()
                            continue
                        end
                    end
                    if not usedBackup then
                        tool = equipToolByType(localPlr, char, localHum, activeStep.ToolType, cfg.SlotDelay, heldKeys)
                        if (not tool or tool.Parent ~= char) and lastSlotKey then
                            tool = equipSlot(localPlr, char, localHum, lastSlotKey, cfg.SlotDelay, heldKeys)
                        end
                        if not tool or tool.Parent ~= char then
                            lastReason = activeStep.Label .. " chưa trang bị vũ khí (Bỏ qua)"
                            refreshUI()
                            continue
                        end
                        if not activeStep.IsClick and isSkillOnCooldown(localPlr, tool, activeStep.Key) then
                            local bTool, bStep = tryResolveBackup()
                            if bTool and bStep then
                                tool = bTool
                                activeStep = bStep
                                currentSkill = activeStep.Label .. " (Dự phòng)"
                            else
                                lastReason = activeStep.Label .. " đang hồi chiêu (Bỏ qua)"
                                refreshUI()
                                continue
                            end
                        end
                    end
                end

                lastReason = "Đang tung " .. activeStep.Label
                hudState.Running = true
                hudState.Title = string.upper(tostring(activeStep.Label or "SKILL"))
                hudState.Sub = nextStep and ("NEXT: " .. string.upper(nextLabel)) or ""
                hudState.LastAction = string.upper(tostring(activeStep.Label or "SKILL"))

                if activeStep.IsClick and activeStep.ToolType and string.lower(activeStep.ToolType) == "sword" and dist > 18 then
                    lastReason = activeStep.Label .. " quá xa (" .. string.format("%.0f", dist) .. "s -> Bỏ qua)"
                    refreshUI()
                    continue
                end

                activeComboToolType = activeStep.ToolType
                if cfg.SilentAim or cfg.FaceTargetOnCast then
                    local clampDist = (activeStep.Label == "SORU") and 95 or nil
                    updateSilentAim(tool or getEquippedTool(char), targetRoot, true, clampDist, activeStep.ToolType)
                end

                local effectiveHold = activeStep.HoldDuration or 0
                if effectiveHold <= 0 and type(stepMeta) == "table" and stepMeta.Mode == "HOLD" and tonumber(stepMeta.Hold) then
                    effectiveHold = math.clamp(tonumber(stepMeta.Hold), 0.1, 8)
                end
                if effectiveHold <= 0 and activeStep.ToolType and string.lower(activeStep.ToolType) == "sword" and activeStep.Key == "X" then
                    effectiveHold = 0.18
                end

                if activeStep.IsClick then
                    inputAdapter.leftClick(char)
                    task.wait((activeStep.ToolType and string.lower(activeStep.ToolType) == "sword") and 0.04 or 0.02)
                elseif effectiveHold > 0 then
                    local isMochiVPullStep = (cfg.MochiVPull == true)
                        and activeStep.ToolType
                        and string.lower(activeStep.ToolType) == "fruit"
                        and activeStep.Key == "V"
                    inputAdapter.releaseSkill(activeStep.Key, heldKeys)
                    task.wait(0.02)
                    inputAdapter.pressSkill(activeStep.Key, heldKeys)
                    local holdStart = os.clock()
                    local holdEnd = holdStart + effectiveHold
                    local lastUiTick = holdStart
                    while os.clock() < holdEnd do
                        if shouldAbort() then
                            break
                        end
                        local lOk, _, lRootHold = isValidCharacter(localPlr.Character)
                        local tOk, _, tRoot = isValidCharacter(targetData.Model)
                        if not lOk or not tOk then
                            cancelRequested = true
                            lastReason = "Mục tiêu đã chết khi đang giữ chiêu"
                            break
                        end
                        local elapsedHold = os.clock() - holdStart
                        local grabWait = (effectiveHold >= 1.2) and 0.75 or math.max(0.55, effectiveHold * 0.55)
                        if isMochiVPullStep and elapsedHold >= grabWait and lRootHold and tRoot then
                            local destPos = lRootHold.Position + lRootHold.CFrame.LookVector * 5 + Vector3.new(0, 1.5, 0)
                            local pullAlpha = math.clamp((elapsedHold - grabWait) / 0.45, 0, 1)
                            local pullPos = tRoot.Position:Lerp(destPos, pullAlpha)
                            mochiPullOverridePos = pullPos
                            if cfg.SilentAim then
                                silentMouse.Owner = "AutoCombo"
                                silentMouse.Active = true
                                silentMouse.TargetPos = pullPos
                                silentMouse.TargetPart = nil
                                silentMouse.OriginPos = lRootHold.Position
                                if bfMouseTable and genv.__ZEN_BF_MOUSE_PROXY ~= true then
                                    bfMouseTable.Hit = buildAimCFrame(pullPos, lRootHold.Position)
                                    bfMouseTable.Target = nil
                                end
                            end
                            local eqTool = getEquippedTool(localPlr.Character)
                            local mousePosVal = eqTool and eqTool:FindFirstChild("MousePos")
                            if mousePosVal and mousePosVal:IsA("Vector3Value") then
                                mousePosVal.Value = pullPos
                            end
                        elseif (cfg.SilentAim or cfg.FaceTargetOnCast) and tRoot then
                            mochiPullOverridePos = nil
                            updateSilentAim(getEquippedTool(localPlr.Character), tRoot, true)
                        end
                        local remaining = holdEnd - os.clock()
                        currentSkill = string.format("%s (%.1fs)", activeStep.Key, math.max(0, remaining))
                        hudState.Title = string.format("%s (HOLD %.1fs)", string.upper(tostring(activeStep.Label or activeStep.Key)), math.max(0, remaining))
                        if (os.clock() - lastUiTick) >= 0.20 then
                            lastUiTick = os.clock()
                            refreshUI()
                        end
                        task.wait(math.min(0.04, math.max(0.01, remaining)))
                    end
                    mochiPullOverridePos = nil
                    local tOkEnd, _, tRootEnd = isValidCharacter(targetData.Model)
                    if not isMochiVPullStep and (cfg.SilentAim or cfg.FaceTargetOnCast) and tOkEnd and tRootEnd then
                        updateSilentAim(getEquippedTool(localPlr.Character), tRootEnd, true)
                    end
                    inputAdapter.releaseSkill(activeStep.Key, heldKeys)
                    inputAdapter.postReleaseGuard(activeStep.Key, heldKeys, localPlr, tool)
                else
                    local prevCastTimer = bfGlobalTable and bfGlobalTable.castTimer or nil
                    local function tapSkillKey()
                        inputAdapter.tapSkill(activeStep.Key, heldKeys, localPlr, tool)
                    end

                    local function isSkillStarted()
                        local busyV = char and char:FindFirstChild("Busy")
                        if busyV and busyV:IsA("BoolValue") and busyV.Value then
                            return true
                        end
                        local holdV = tool and tool:FindFirstChild("Holding")
                        if holdV and holdV:IsA("BoolValue") and holdV.Value then
                            return true
                        end
                        if bfGlobalTable and bfGlobalTable.busy ~= false and bfGlobalTable.busy ~= nil then
                            return true
                        end
                        if bfGlobalTable and bfGlobalTable.castTimer ~= nil and bfGlobalTable.castTimer ~= prevCastTimer then
                            return true
                        end
                        if tool and isSkillOnCooldown(localPlr, tool, activeStep.Key) then
                            return true
                        end
                        return false
                    end

                    tapSkillKey()

                    if not activeStep.NoToolRequired and tool then
                        local verifyEnd = os.clock() + math.clamp(0.14 + getLivePingSec(), 0.14, 0.35)
                        local started = isSkillStarted()
                        while not started and os.clock() < verifyEnd do
                            if shouldAbort() then
                                break
                            end
                            RunService.Heartbeat:Wait()
                            started = isSkillStarted()
                        end
                        if not started and not shouldAbort() then
                            local tOkRetry, _, tRootRetry = isValidCharacter(targetData.Model)
                            local lOkRetry, lHumRetry = isValidCharacter(localPlr.Character)
                            if tOkRetry and tRootRetry and lOkRetry and lHumRetry then
                                if tool.Parent ~= localPlr.Character then
                                    tool = equipToolByType(localPlr, localPlr.Character, lHumRetry, activeStep.ToolType, cfg.SlotDelay, heldKeys)
                                end
                                if (cfg.SilentAim or cfg.FaceTargetOnCast) then
                                    local clampDistR = (activeStep.Label == "SORU") and 95 or nil
                                    updateSilentAim(tool or getEquippedTool(localPlr.Character), tRootRetry, true, clampDistR)
                                end
                                -- Cast có thể đến muộn do ping: kiểm tra lại trước khi bấm lần 2
                                if tool and tool.Parent == localPlr.Character
                                    and not isSkillOnCooldown(localPlr, tool, activeStep.Key)
                                    and not isSkillStarted() then
                                    tapSkillKey()
                                end
                            end
                        end
                    end
                end

                if not activeStep.NoToolRequired and not activeStep.IsClick then
                    waitNotBusy(char, cfg.FastComboMode and 0.55 or 1.20, shouldAbort, cfg.FastComboMode)
                end
                refreshUI()

                if type(stepMeta) == "table" and tonumber(stepMeta.Jumps) and tonumber(stepMeta.Jumps) > 0 then
                    local jumpCount = math.clamp(math.floor(tonumber(stepMeta.Jumps) or 0), 0, 5)
                    waitNotBusy(char, isMobileClient and 0.25 or 0.45, shouldAbort, isMobileClient)
                    if not isMobileClient then
                        inputAdapter.releaseSkill("SPACE", heldKeys)
                    end
                    task.wait()
                    for j = 1, jumpCount do
                        if shouldAbort() then
                            break
                        end
                        local lOkJ, lHumJ, lRootJ = isValidCharacter(localPlr.Character)
                        if not lOkJ or not lHumJ or not lRootJ then
                            break
                        end
                        inputAdapter.jump(localPlr, lHumJ, lRootJ, heldKeys)

                        if j < jumpCount then
                            task.wait(isMobileClient and 0.16 or 0.22)
                        else
                            task.wait(isMobileClient and 0.06 or 0.10)
                        end
                    end
                end

                if type(stepMeta) == "table" and not shouldAbort() then
                    local slotExtra = blockMetaTable and type(blockMetaTable.ExtraActions) == "table" and blockMetaTable.ExtraActions or nil
                    local wantV3 = (stepMeta.raceV3 == true) and (not slotExtra or slotExtra.RaceV3 == true)
                    local wantSoru = (stepMeta.soruAim == true) and (not slotExtra or slotExtra.SoruAim == true)
                    local wantM1 = (stepMeta.m1 == true) and (not slotExtra or slotExtra.BlockM1 == true)

                    if wantV3 and not shouldAbort() then
                        local tAliveV3, _, tRootV3 = isValidCharacter(targetData.Model)
                        if tAliveV3 and tRootV3 then
                            inputAdapter.pressSkill("T", heldKeys)
                            task.wait(0.04)
                            inputAdapter.releaseSkill("T", heldKeys)
                            if wantSoru or wantM1 then
                                task.wait(0.03)
                            end
                        end
                    end

                    if wantSoru and not shouldAbort() then
                        local tAliveS, _, tRootS = isValidCharacter(targetData.Model)
                        if tAliveS and tRootS then
                            if cfg.SilentAim or cfg.FaceTargetOnCast then
                                updateSilentAim(getEquippedTool(localPlr.Character), tRootS, true, 95)
                            end
                            inputAdapter.pressSkill("R", heldKeys)
                            task.wait(0.04)
                            inputAdapter.releaseSkill("R", heldKeys)
                            if wantM1 then
                                task.wait(0.05)
                            end
                        end
                    end

                    if wantM1 and not shouldAbort() then
                        local tAliveM1, _, tRootM1 = isValidCharacter(targetData.Model)
                        if tAliveM1 and tRootM1 then
                            if cfg.SilentAim or cfg.FaceTargetOnCast then
                                updateSilentAim(getEquippedTool(localPlr.Character), tRootM1, true)
                            end
                            inputAdapter.leftClick(localPlr.Character)
                            task.wait(0.03)
                        end
                    end
                end

                local aliveAfter = isValidCharacter(targetData.Model)
                if not aliveAfter then
                    lastReason = "Đã hạ gục mục tiêu"
                    break
                end

                local customDelay = (type(blockMetaTable) == "table" and type(blockMetaTable.Delays) == "table" and tonumber(blockMetaTable.Delays[i]))
                    or (type(genv.__ZEN_CUSTOM_STEP_DELAYS) == "table" and tonumber(genv.__ZEN_CUSTOM_STEP_DELAYS[i]))
                    or nil
                local waitSec = customDelay and jitterWait(customDelay, 0.14, 0.01)
                    or (activeStep.NoToolRequired and jitterWait(0.022, 0.15, 0.016))
                    or jitterWait(math.max(0.01, cfg.StepDelay), 0.14, 0.01)
                hudState.Title = nextStep
                    and string.format("WAIT %.2fs → %s", waitSec, string.upper(nextLabel))
                    or "FINISHING COMBO..."
                hudState.Sub = ""
                task.wait(waitSec)
            end
        end

        releaseAllHeldKeys(heldKeys)
        clearOwnedSilentMouse()
        Core.RestoreAutoRotate()
        clearStaleBusyIfNotHolding(localPlr.Character)
        if myRunId == comboRunId then
            comboRunning = false
            activeComboTargetModel = nil
        activeComboTargetPlayer = nil
            activeComboToolType = nil
            mochiPullOverridePos = nil
            genv.__ZEN_COMBO_RUNNING = false
            activeComboThread = nil
            cancelRequested = false
            currentSkill = "-"
            stepIdx = 0
            state = "SẴN SÀNG"
            if lastReason:find("Đang tung") or lastReason:find("Đang rút") then
                lastReason = "Hoàn thành combo"
            end
            local hudStateEnd = genv.__ZEN_COMBO_HUD_STATE
            if type(hudStateEnd) == "table" then
                hudStateEnd.Running = false
                hudStateEnd.Title = "IDLE"
                local lastAct = hudStateEnd.LastAction
                hudStateEnd.Sub = (lastAct and #lastAct > 0)
                    and ("LAST: " .. lastAct .. " — " .. string.upper(lastReason))
                    or "READY"
            end
            uiDirty = true
            refreshUI()
        end
    end

    local lastToggleAt = 0
    local function toggleCombo(triggerSource)
        if Core.State.Disposed then
            return
        end
        local now = os.clock()
        if (now - lastToggleAt) < 0.15 then
            return
        end
        lastToggleAt = now
        if comboRunning then
            stopCombo("Đã dừng bằng phím Macro")
            return
        end

        local activeSeq = getActiveSequenceText()
        local parsed = parseSequence(activeSeq)
        if #parsed == 0 then
            lastReason = "Chuỗi chiêu trống"
            uiDirty = true
            refreshUI()
            Components.Notify(Library, Core, "Macro Combo", "Chưa có chiêu nào! Hãy nhập Chuỗi chiêu tùy chỉnh hoặc Áp dụng từ Tạo Combo Riêng.", 2)
            return
        end

        local localAlive, _, localRoot = isValidCharacter(localPlr.Character)
        if not localAlive or not localRoot then
            lastReason = "Nhân vật đã chết"
            uiDirty = true
            refreshUI()
            return
        end

        if cfg.RequirePvPCheck and not isPvpReady(localPlr, localPlr.Character, localRoot, true) then
            lastReason = "Bạn chưa bật PvP hoặc đang trong Vùng An Toàn"
            state = "TẮT PVP / VÙNG AN TOÀN"
            uiDirty = true
            refreshUI()
            Components.Notify(Library, Core, "Macro Combo", lastReason, 2)
            return
        end

        local tgt, dist = getAimbotLockCandidate(cfg.ComboRange)
        if not tgt then
            tgt, dist = findBestTarget(cfg.ComboRange)
        end
        if not tgt or not dist then
            lastReason = string.format("Không có mục tiêu trong %d studs", cfg.ComboRange)
            uiDirty = true
            refreshUI()
            Components.Notify(Library, Core, "Macro Combo", lastReason, 2)
            return
        end

        currentTarget = tgt
        currentDist = dist
        lastReason = "Đã kích hoạt (" .. tostring(triggerSource or "Macro") .. ")"
        comboRunId += 1
        local myRunId = comboRunId
        activeComboThread = task.spawn(function()
            local okExec, errExec = pcall(executeCombo, tgt, myRunId)
            if not okExec and myRunId == comboRunId then
                comboRunning = false
                activeComboTargetModel = nil
                activeComboTargetPlayer = nil
                activeComboToolType = nil
                mochiPullOverridePos = nil
                genv.__ZEN_COMBO_RUNNING = false
                activeComboThread = nil
                clearOwnedSilentMouse()
                releaseAllHeldKeys(heldKeys)
                clearStaleBusyIfNotHolding(localPlr.Character)
                Core.RestoreAutoRotate()
                lastReason = "Lỗi combo: " .. tostring(errExec)
                state = "SẴN SÀNG"
                uiDirty = true
                refreshUI()
            end
        end)
    end

    Core.Connect(localPlr.CharacterAdded, function(newChar)
        comboRunId += 1
        cancelRequested = true
        comboRunning = false
        activeComboTargetModel = nil
        activeComboTargetPlayer = nil
        activeComboToolType = nil
        mochiPullOverridePos = nil
        genv.__ZEN_COMBO_RUNNING = false
        if activeComboThread and coroutine.status(activeComboThread) ~= "dead" then
            pcall(task.cancel, activeComboThread)
        end
        activeComboThread = nil
        releaseAllHeldKeys(heldKeys)
        clearOwnedSilentMouse()
        if bfGlobalTable then
            bfGlobalTable.busy = false
        end
        clearStaleBusyIfNotHolding(newChar)
        Core.RestoreAutoRotate()
        state = "SẴN SÀNG"
        currentSkill = "-"
        stepIdx = 0
        uiDirty = true
        refreshUI()
    end)

    genv.__ZEN_TRIGGER_COMBO = function()
        toggleCombo("MobileButton")
    end

    local lastComboPvpCheckAt = 0
    local lastComboPvpModel = nil
    local cachedComboPvpOk = true

    -- RenderStepped: CHỈ bật Silent Aim khi đang COMBO_RUNNING (manual trigger)
    Core.Connect(RunService.RenderStepped, function()
        if Core.State.Disposed then
            return
        end

        if not comboRunning and not cfg.TargetESP then
            if silentMouse.Owner == "AutoCombo" then
                clearOwnedSilentMouse()
            end
            if tracerLine and tracerLine.Visible then tracerLine.Visible = false end
            if predictCircle and predictCircle.Visible then predictCircle.Visible = false end
            if guiTracerFrame and guiTracerFrame.Visible then guiTracerFrame.Visible = false end
            if guiPredictFrame and guiPredictFrame.Visible then guiPredictFrame.Visible = false end
            return
        end

        local tgt = currentTarget
        local tRoot = tgt and tgt.Root
        local validTgt = tRoot and tRoot.Parent and tgt.Humanoid and tgt.Humanoid.Health > 0

        if comboRunning and activeComboTargetModel and activeComboTargetModel.Parent then
            local cAlive, _, cRoot = isValidCharacter(activeComboTargetModel)
            if cAlive and cRoot then
                local pvpOk = true
                if cfg.RequirePvPCheck then
                    local now = os.clock()
                    if lastComboPvpModel ~= activeComboTargetModel or (now - lastComboPvpCheckAt) >= 0.20 then
                        lastComboPvpModel = activeComboTargetModel
                        lastComboPvpCheckAt = now
                        local lRootCheck = localPlr.Character and localPlr.Character:FindFirstChild("HumanoidRootPart")
                        if not isPvpReady(localPlr, localPlr.Character, lRootCheck, true) then
                            cachedComboPvpOk = false
                        elseif activeComboTargetPlayer and not isPvpReady(activeComboTargetPlayer, activeComboTargetModel, cRoot, false) then
                            cachedComboPvpOk = false
                        else
                            cachedComboPvpOk = true
                        end
                    end
                    pvpOk = cachedComboPvpOk
                end
                if pvpOk then
                    tRoot = cRoot
                    validTgt = true
                else
                    validTgt = false
                end
            else
                validTgt = false
            end
        else
            lastComboPvpModel = nil
            lastComboPvpCheckAt = 0
            cachedComboPvpOk = true
        end

        local lRoot = localPlr.Character and localPlr.Character:FindFirstChild("HumanoidRootPart")
        local needPredict = validTgt and (comboRunning or (cfg.TargetESP and cfg.PredictMovement))
        local predictedAimPos = needPredict and getPredictedPos(tRoot, cfg.PredictMovement, lRoot, cfg.PredictStrength, comboRunning and activeComboToolType or nil) or nil

        local isPullOverride = (comboRunning and mochiPullOverridePos ~= nil)
        local finalAimPos = isPullOverride and mochiPullOverridePos or predictedAimPos
        if validTgt and cfg.SilentAim and comboRunning and finalAimPos then
            local originPos = lRoot and lRoot.Position or nil
            silentMouse.Owner = "AutoCombo"
            silentMouse.Active = true
            silentMouse.TargetPos = finalAimPos
            silentMouse.TargetPart = isPullOverride and nil or tRoot
            silentMouse.OriginPos = originPos
            if bfMouseTable and genv.__ZEN_BF_MOUSE_PROXY ~= true then
                bfMouseTable.Hit = buildAimCFrame(finalAimPos, originPos)
                bfMouseTable.Target = isPullOverride and nil or tRoot
            end
        elseif silentMouse.Owner == "AutoCombo" or (not comboRunning and not genv.__ZEN_AIMBOT_ACTIVE) then
            clearOwnedSilentMouse()
        end

        if tracerLine or predictCircle or guiTracerFrame or guiPredictFrame then
            if cfg.TargetESP and validTgt and tRoot then
                local cam = Workspace.CurrentCamera
                if cam then
                    local vpPos, onScreen = cam:WorldToViewportPoint(tRoot.Position)
                    local tracerColor = (currentDist and currentDist <= cfg.ComboRange)
                        and Color3.fromRGB(46, 229, 157)
                        or Color3.fromRGB(0, 229, 255)
                    local vpSize = cam.ViewportSize
                    local fromVec = Vector2.new(vpSize.X * 0.5, vpSize.Y * 0.88)

                    if tracerLine then
                        if onScreen and vpPos.Z > 0 then
                            tracerLine.From = fromVec
                            tracerLine.To = Vector2.new(vpPos.X, vpPos.Y)
                            tracerLine.Color = tracerColor
                            tracerLine.Visible = true
                        else
                            tracerLine.Visible = false
                        end
                    elseif guiTracerFrame then
                        if onScreen and vpPos.Z > 0 then
                            local toVec = Vector2.new(vpPos.X, vpPos.Y)
                            local delta = toVec - fromVec
                            local mid = (fromVec + toVec) * 0.5
                            guiTracerFrame.Position = UDim2.fromOffset(mid.X, mid.Y)
                            guiTracerFrame.Size = UDim2.fromOffset(math.max(1, delta.Magnitude), 2)
                            guiTracerFrame.Rotation = math.deg(math.atan2(delta.Y, delta.X))
                            guiTracerFrame.BackgroundColor3 = tracerColor
                            guiTracerFrame.Visible = true
                        else
                            guiTracerFrame.Visible = false
                        end
                    end

                    if predictCircle then
                        if cfg.PredictMovement and predictedAimPos then
                            local pVp, pOn = cam:WorldToViewportPoint(predictedAimPos)
                            if pOn and pVp.Z > 0 then
                                predictCircle.Position = Vector2.new(pVp.X, pVp.Y)
                                predictCircle.Visible = true
                            else
                                predictCircle.Visible = false
                            end
                        else
                            predictCircle.Visible = false
                        end
                    elseif guiPredictFrame then
                        if cfg.PredictMovement and predictedAimPos then
                            local pVp, pOn = cam:WorldToViewportPoint(predictedAimPos)
                            if pOn and pVp.Z > 0 then
                                guiPredictFrame.Position = UDim2.fromOffset(pVp.X, pVp.Y)
                                guiPredictFrame.Visible = true
                            else
                                guiPredictFrame.Visible = false
                            end
                        else
                            guiPredictFrame.Visible = false
                        end
                    end
                else
                    if tracerLine then tracerLine.Visible = false end
                    if predictCircle then predictCircle.Visible = false end
                    if guiTracerFrame then guiTracerFrame.Visible = false end
                    if guiPredictFrame then guiPredictFrame.Visible = false end
                end
            else
                if tracerLine then tracerLine.Visible = false end
                if predictCircle then predictCircle.Visible = false end
                if guiTracerFrame then guiTracerFrame.Visible = false end
                if guiPredictFrame then guiPredictFrame.Visible = false end
            end
        end
    end)

    -- UI Controls
    Components.Section(tab, Core, "Macro Keybind")

    local triggerKeybind = Components.Keybind(tab, Core, "Phím Kích Hoạt Combo", "Bấm lần 1 để chạy combo, bấm lần 2 để hủy ngay (Mặc định: F6)", cfg.TriggerKey, function()
        toggleCombo("Phím Macro")
    end)
    if triggerKeybind and type(triggerKeybind.OnChanged) == "function" then
        triggerKeybind:OnChanged(function(newKey)
            cfg.TriggerKey = tostring(newKey or "F6")
            saveCfg()
            uiDirty = true
        end)
    end

    Components.Section(tab, Core, "Combo")

    local savedComboOptions = loadSavedCombosFromBuilder()
    if not savedComboMap[cfg.SavedCombo] then
        cfg.SavedCombo = "Không có"
    end
    savedComboDropdown = Components.Dropdown(tab, Core, "Combo đã lưu", "Chọn 'Không có' để chạy Chuỗi chiêu tùy chỉnh, hoặc chọn combo đã lưu", savedComboOptions, cfg.SavedCombo, function(selected)
        cfg.SavedCombo = tostring(selected or "Không có")
        totalSteps = #parseSequence(getActiveSequenceText())
        saveCfg()
        uiDirty = true
    end)

    sequenceInput = Components.Input(tab, Core, "Chuỗi Chiêu Tùy Chỉnh", "Tự đồng bộ với Tạo Combo Riêng (VD: Gun:Z, Fruit:M1, SORU, Sword:X)", "Nhập chuỗi chiêu...", cfg.SequenceText, function(text)
        if type(text) == "string" then
            cfg.SequenceText = text
            totalSteps = #parseSequence(getActiveSequenceText())
            if text ~= lastSyncedSeqText then
                genv.__ZEN_CUSTOM_STEP_DELAYS = nil
                genv.__ZEN_CUSTOM_BLOCK_META = nil
            end
            saveCfg()
            uiDirty = true
        end
    end)

    Components.Slider(tab, Core, "Độ Trễ Giữa Chiêu (s)", "Thời gian chờ giữa mỗi kỹ năng", 0.01, 4.0, cfg.StepDelay, 0.01, function(v)
        cfg.StepDelay = v
        saveCfg()
    end)

    Components.Slider(tab, Core, "Độ Trễ Đổi Vũ Khí (s)", "Thời gian chờ tối đa khi đổi vũ khí/slot", 0.04, 0.5, cfg.SlotDelay, 0.01, function(v)
        cfg.SlotDelay = v
        saveCfg()
    end)

    Components.Toggle(tab, Core, "Combo Nhanh / Bỏ Chờ Busy", "Tắt để đợi hết hoạt ảnh khống chế/ra đòn (khuyên dùng cho combo khống chế)", cfg.FastComboMode, function(v)
        cfg.FastComboMode = v
        saveCfg()
    end)

    Components.Section(tab, Core, "Chọn Mục Tiêu & Phạm Vi")

    Components.Dropdown(tab, Core, "Ưu Tiên Mục Tiêu", "Ưu tiên mục tiêu gần nhất, gần tâm chuột hoặc máu thấp nhất", {
        "Nearest",
        "Closest To Crosshair",
        "Máu thấp nhất",
    }, cfg.TargetPriority, function(selected)
        cfg.TargetPriority = selected
        saveCfg()
        uiDirty = true
    end)

    Components.Dropdown(tab, Core, "Chế Độ Mục Tiêu", "Chỉ người chơi đối địch hoặc bao gồm Enemy NPC", {
        "Players Only",
        "Players + Enemies (NPC)",
    }, cfg.TargetMode, function(selected)
        cfg.TargetMode = selected
        saveCfg()
        uiDirty = true
    end)

    Components.Slider(tab, Core, "Phạm Vi Quét (studs)", "Phạm vi hiển thị thông tin & ESP mục tiêu", 20, 1000, cfg.DetectionRange, 5, function(v)
        cfg.DetectionRange = v
        saveCfg()
        uiDirty = true
    end)

    Components.Slider(tab, Core, "Tầm Combo (studs)", "Khoảng cách tối đa cho phép khi kích hoạt combo", 5, 300, cfg.ComboRange, 5, function(v)
        cfg.ComboRange = v
        saveCfg()
        uiDirty = true
    end)

    Components.Toggle(tab, Core, "Bỏ Qua Đồng Đội / Ally", "Bỏ qua đồng đội (Hải Quân hoặc Ally trong Blox Fruits)", cfg.IgnoreTeammates, function(v)
        cfg.IgnoreTeammates = v
        saveCfg()
        uiDirty = true
    end)

    Components.Toggle(tab, Core, "Kiểm Tra PvP & Vùng An Toàn", "Không combo nếu bạn hoặc địch chưa bật PvP hoặc đang ở trong vùng an toàn", cfg.RequirePvPCheck, function(v)
        cfg.RequirePvPCheck = v
        saveCfg()
        uiDirty = true
    end)

    Components.Toggle(tab, Core, "Hủy Khi Mất Mục Tiêu", "Hủy combo nếu mục tiêu chết, thoát hoặc ra ngoài phạm vi", cfg.CancelOnTargetLost, function(v)
        cfg.CancelOnTargetLost = v
        saveCfg()
    end)

    Components.Section(tab, Core, "Ngắm Ẩn, Dự Đoán & Hiển Thị")

    Components.Toggle(tab, Core, "Ngắm Ẩn (Không Xoay Camera)", "Chiêu tự bay đúng hướng địch, không xoay Camera", cfg.SilentAim, function(v)
        cfg.SilentAim = v
        if not v then
            clearOwnedSilentMouse()
        end
        saveCfg()
    end)

    Components.Toggle(tab, Core, "Dự Đoán Hướng Địch", "Đoán hướng chạy/lướt & độ cong di chuyển của địch để đón đầu chiêu", cfg.PredictMovement, function(v)
        cfg.PredictMovement = v
        saveCfg()
    end)

    Components.Toggle(tab, Core, "Kéo Địch Mochi V2 (Fruit:V)", "Khi giữ Fruit:V (HOLD), tự kéo địch về phía trước mặt bạn (không ảnh hưởng chiêu khác)", cfg.MochiVPull, function(v)
        cfg.MochiVPull = v
        saveCfg()
    end)

    Components.Slider(tab, Core, "Độ Mạnh Dự Đoán", "Độ mạnh đón đầu hướng địch (1.0 = cân bằng, 1.4+ = bắt địch lướt nhanh)", 0.4, 2.0, cfg.PredictStrength, 0.1, function(v)
        cfg.PredictStrength = v
        saveCfg()
    end)

    Components.Toggle(tab, Core, "Xoay Mặt Về Địch Khi Tung Chiêu", "Xoay hướng nhân vật về phía địch lúc tung chiêu (không xoay Camera)", cfg.FaceTargetOnCast, function(v)
        cfg.FaceTargetOnCast = v
        saveCfg()
    end)

    Components.Toggle(tab, Core, "ESP Mục Tiêu & Đường Kẻ", "Hiện Highlight, tên/máu và đường kẻ chỉ tới mục tiêu", cfg.TargetESP, function(v)
        cfg.TargetESP = v
        if not v then
            clearESP()
        end
        saveCfg()
        uiDirty = true
    end)

    -- Passive target-preview, periodic Auto Buso Haki (0.75s), & UI refresh loop
    Core.SpawnTask(function()
        local busoAccum = 0
        local wasRunning = false
        local lastComboEndAt = -10
        local lastTargetModel = nil
        while not Core.State.Disposed do
            if not comboRunning then
                if wasRunning then
                    wasRunning = false
                    lastComboEndAt = os.clock()
                    uiDirty = true
                end
                if cfg.TargetESP then
                    local tgt, dist = getAimbotLockCandidate(cfg.ComboRange)
                    if not tgt and currentTarget and (os.clock() - lastComboEndAt) <= 2.0 then
                        -- Grace sau combo: giữ mục tiêu cũ, không nhảy sang người đứng cạnh
                        local aliveC, _, rootC = isValidCharacter(currentTarget.Model)
                        local lAliveC, _, lRootC = isValidCharacter(localPlr.Character)
                        if aliveC and rootC and lAliveC and lRootC then
                            local dC = (lRootC.Position - rootC.Position).Magnitude
                            if dC <= cfg.DetectionRange * 1.15
                                and (not cfg.RequirePvPCheck or not currentTarget.Player
                                    or isPvpReady(currentTarget.Player, currentTarget.Model, rootC, false)) then
                                tgt, dist = currentTarget, dC
                            end
                        end
                    end
                    if not tgt then
                        tgt, dist = findBestTarget(cfg.DetectionRange)
                    end
                    local newModel = tgt and tgt.Model or nil
                    if newModel ~= lastTargetModel then
                        lastTargetModel = newModel
                        uiDirty = true
                    end
                    currentTarget = tgt
                    currentDist = dist
                else
                    if currentTarget ~= nil or currentDist ~= nil or lastTargetModel ~= nil then
                        currentTarget = nil
                        currentDist = nil
                        lastTargetModel = nil
                        uiDirty = true
                    end
                end
                if uiDirty then
                    uiDirty = false
                    refreshUI()
                end
            else
                wasRunning = true
                if uiDirty then
                    uiDirty = false
                    refreshUI()
                end
            end
            busoAccum += 0.25
            if busoAccum >= 0.75 then
                busoAccum = 0
                local lChar = localPlr.Character
                local hasBusoNow = lChar ~= nil and (
                    lChar:FindFirstChild("HasBuso") ~= nil
                    or lChar:GetAttribute("HasBuso") == true
                    or lChar:GetAttribute("Buso") == true
                    or localPlr:GetAttribute("HasBuso") == true
                )
                if comboRunning or not hasBusoNow then
                    ensureBusoHaki()
                end
            end
            task.wait(0.25)
        end
    end)

    local cleanedUp = false
    Core.OnCleanup(function()
        if cleanedUp then
            return
        end
        cleanedUp = true
        comboRunId += 1
        cancelRequested = true
        comboRunning = false
        activeComboTargetModel = nil
        activeComboTargetPlayer = nil
        activeComboToolType = nil
        mochiPullOverridePos = nil
        if activeComboThread and coroutine.status(activeComboThread) ~= "dead" then
            pcall(task.cancel, activeComboThread)
        end
        activeComboThread = nil
        pcall(releaseAllHeldKeys, heldKeys)
        clearOwnedSilentMouse()
        pcall(function()
            RunService:UnbindFromRenderStep("ZEN_SilentAimPost")
        end)
        genv.__ZEN_COMBO_RUNNING = nil
        genv.__ZEN_TRIGGER_COMBO = nil
        genv.__ZEN_INDEX_HANDLER = nil
        genv.__ZEN_APPLY_CUSTOM_COMBO = nil
        genv.__ZEN_IS_MOBILE = nil
        genv.__ZEN_CUSTOM_STEP_DELAYS = nil
        genv.__ZEN_CUSTOM_BLOCK_META = nil
        genv.__ZEN_AIM_STATE = nil
        if type(origLastInputTbl) == "table" then
            pcall(function()
                if origLastInputIsMobile ~= nil then origLastInputTbl.IsMobile = origLastInputIsMobile end
                if origLastInputGet ~= nil then origLastInputTbl.Get = origLastInputGet end
                if type(origLastInputTbl.Changed) == "table" and origLastInputFire ~= nil then
                    origLastInputTbl.Changed.Fire = origLastInputFire
                end
            end)
        end
        genv.__ZEN_MOBILE_INPUT_LOCKED = nil
        if type(origMobileUiTbl) == "table" then
            pcall(function()
                if origCreateCtxBtn ~= nil then origMobileUiTbl.CreateContextButton = origCreateCtxBtn end
                if origUnbindCtxBtn ~= nil then origMobileUiTbl.UnbindContextButton = origUnbindCtxBtn end
            end)
        end
        genv.__ZEN_MOBILE_UI_HOOKED = nil
        genv.__ZEN_MOBILE_ACTIONS = nil
        activeInputAdapter = PcInputAdapter
        clearESP(true)
        if tracerLine then
            pcall(function() tracerLine:Remove() end)
            tracerLine = nil
        end
        if predictCircle then
            pcall(function() predictCircle:Remove() end)
            predictCircle = nil
        end
        if guiTracerFrame then
            pcall(function() guiTracerFrame:Destroy() end)
            guiTracerFrame = nil
        end
        if guiPredictFrame then
            pcall(function() guiPredictFrame:Destroy() end)
            guiPredictFrame = nil
        end
        if espGuiOverlay then
            pcall(function() espGuiOverlay:Destroy() end)
            espGuiOverlay = nil
        end
    end)

    refreshUI()
    Core.SetModuleStatus("AutoCombo", true, "Loaded v34 (Macro 1-Key Toggle)")
end

return AutoCombo
