--[[
    ZEN ROBLOX GUI HUB - Core.lua
    Trách nhiệm: Quản lý trạng thái ứng dụng, vòng đời (lifecycle), cleanup kết nối/task/instance
    (idempotent), lưu/tải cấu hình JSON an toàn và ghi nhận lỗi runtime cho Diagnostics.
]]

local Core = {}

Core.Version = "1.0.0-final"
Core.ConfigVersion = 1
Core.Folder = "ZenHub"
Core.ConfigPath = "ZenHub/config.json"

Core.DefaultConfig = {
    ConfigVersion = 1,
    Theme = "ZenDarkGlass",
    AccentPreset = "CyanPurple",
    Transparent = true,
    TransparencyValue = 0.15,
    AnimationsEnabled = true,
    UIScale = 1.0,
    ToggleKey = "LeftControl",
    Notes = "",
    AntiBanSafeMode = true,
}

Core.State = {
    Initialized = false,
    StartTime = os.clock(),
    Window = nil,
    WindUI = nil,
    ActiveTab = "Dashboard",
    Config = {},
    ModuleStatus = {},
    Errors = {},
    Connections = {},
    CleanupCallbacks = {},
    Tasks = {},
    OwnedInstances = {},
    Disposed = false,
}

local function deepCopy(tbl)
    local copy = {}
    for k, v in pairs(tbl) do
        if type(v) == "table" then
            copy[k] = deepCopy(v)
        else
            copy[k] = v
        end
    end
    return copy
end

function Core.LogError(source, err)
    local entry = {
        time = os.date("%H:%M:%S"),
        source = tostring(source or "Unknown"),
        message = tostring(err),
    }
    table.insert(Core.State.Errors, entry)
    warn(string.format("[ZenHub][%s] %s", entry.source, entry.message))
end

function Core.SafeCall(source, fn, ...)
    local ok, res = pcall(fn, ...)
    if not ok then
        Core.LogError(source, res)
        return false, res
    end
    return true, res
end

function Core.SetModuleStatus(name, ok, detail)
    Core.State.ModuleStatus[name] = {
        ok = ok,
        detail = detail or (ok and "Loaded" or "Failed"),
        updatedAt = os.date("%H:%M:%S"),
    }
end

function Core.Connect(signal, fn)
    if Core.State.Disposed then
        return nil
    end
    if STATE and type(STATE.connect) == "function" then
        local conn = STATE.connect(signal, fn)
        table.insert(Core.State.Connections, conn)
        return conn
    end
    local conn = signal:Connect(fn)
    table.insert(Core.State.Connections, conn)
    return conn
end

function Core.SpawnTask(fn)
    if Core.State.Disposed then
        return nil
    end
    local thread = task.spawn(fn)
    table.insert(Core.State.Tasks, thread)
    return thread
end

function Core.TrackInstance(inst)
    if typeof(inst) == "Instance" then
        for _, existing in ipairs(Core.State.OwnedInstances) do
            if existing == inst then
                return inst
            end
        end
        table.insert(Core.State.OwnedInstances, inst)
    end
    return inst
end

function Core.SnapshotGuiRoot()
    local snapshot = {}
    local hui = type(gethui) == "function" and gethui() or nil
    if hui then
        for _, child in ipairs(hui:GetChildren()) do
            snapshot[child] = true
        end
    end
    return snapshot
end

local _tagRng = Random.new()
local _tagFirst = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
local _tagChars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"

function Core.RandomTagName(len)
    local n = math.max(8, tonumber(len) or 14)
    local firstIdx = _tagRng:NextInteger(1, #_tagFirst)
    local out = { string.sub(_tagFirst, firstIdx, firstIdx) }
    for i = 2, n do
        local idx = _tagRng:NextInteger(1, #_tagChars)
        out[i] = string.sub(_tagChars, idx, idx)
    end
    return table.concat(out)
end

function Core.GetSafeGuiParent()
    if type(gethui) == "function" then
        local okH, hui = pcall(gethui)
        if okH and typeof(hui) == "Instance" then
            return hui
        end
    end
    local okCG, cg = pcall(function()
        return game:GetService("CoreGui")
    end)
    if okCG and typeof(cg) == "Instance" then
        return cg
    end
    local okPG, pg = pcall(function()
        local lp = game:GetService("Players").LocalPlayer
        return lp and lp:FindFirstChildOfClass("PlayerGui")
    end)
    if okPG and typeof(pg) == "Instance" then
        return pg
    end
    return nil
end

function Core.IsSafeMode()
    if Core.State and Core.State.Config and Core.State.Config.AntiBanSafeMode ~= nil then
        return Core.State.Config.AntiBanSafeMode == true
    end
    return true
end

function Core.CaptureNewGuiInstances(beforeSnapshot)
    local hui = type(gethui) == "function" and gethui() or nil
    if not hui or type(beforeSnapshot) ~= "table" then
        return 0
    end
    local count = 0
    for _, child in ipairs(hui:GetChildren()) do
        if not beforeSnapshot[child] and child:IsA("ScreenGui") then
            Core.TrackInstance(child)
            count += 1
        end
    end
    return count
end

function Core.OnCleanup(fn)
    if type(fn) ~= "function" then
        return
    end
    table.insert(Core.State.CleanupCallbacks, fn)
    if STATE and type(STATE.onCleanup) == "function" then
        STATE.onCleanup(fn)
    end
end

function Core.EnsureFolder()
    if type(isfolder) == "function" and type(makefolder) == "function" then
        if not isfolder(Core.Folder) then
            makefolder(Core.Folder)
        end
        return true
    end
    return false
end

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Teams = game:GetService("Teams")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")

local safeZonePartsCache, safeZoneCacheAt = {}, -30
local safeZoneHooked = false
local hasTeamsCache, hasTeamsCacheAt = false, -10
local pvpBtnCache, pvpBtnSearchAt = nil, -10
local pvpBlockCache = setmetatable({}, { __mode = "k" })
local staticPvpCache = setmetatable({}, { __mode = "k" })
local PVP_BLOCK_CACHE_TTL = 0.12
local STATIC_PVP_CACHE_TTL = 2.0
local overriddenAutoRotateHum = nil

function Core.IsMobileClient()
    if Core.State and Core.State.Platform == "Mobile" then
        return true
    end
    if Core.State and Core.State.Platform == "PC" then
        return false
    end
    local genv = type(getgenv) == "function" and getgenv() or nil
    if type(genv) == "table" and genv.__ZEN_IS_MOBILE ~= nil then
        return genv.__ZEN_IS_MOBILE == true
    end
    local okPlat, platEnum = pcall(function()
        return UserInputService:GetPlatform()
    end)
    if okPlat and platEnum then
        if platEnum == Enum.Platform.Android or platEnum == Enum.Platform.IOS then
            return true
        elseif platEnum == Enum.Platform.Windows or platEnum == Enum.Platform.OSX or platEnum == Enum.Platform.Linux then
            if not UserInputService.TouchEnabled then
                return false
            end
        end
    end
    local cam = Workspace.CurrentCamera
    local vpX = cam and cam.ViewportSize.X or 1280
    if UserInputService.TouchEnabled then
        if not UserInputService.KeyboardEnabled or not UserInputService.MouseEnabled or vpX <= 1024 then
            return true
        end
    end
    return false
end

-- =========================================================
-- Shared Silent Aim Core (Single-Owner Hook & State Bus)
-- =========================================================
local silentMouseState = nil
local cachedBfMouseTable = nil
local bfMouseResolved = false

local function getGenv()
    if type(getgenv) == "function" then
        local ok, env = pcall(getgenv)
        if ok and type(env) == "table" then
            return env
        end
    end
    return nil
end

local function getBfMouseTable()
    if not bfMouseResolved then
        bfMouseResolved = true
        local ok, tbl = pcall(function()
            local mod = ReplicatedStorage:FindFirstChild("Mouse")
            if mod and mod:IsA("ModuleScript") then
                return require(mod)
            end
            return nil
        end)
        if ok and type(tbl) == "table" then
            cachedBfMouseTable = tbl
        end
    end
    return cachedBfMouseTable
end

local function buildSilentAimCFrame(aimPos, originPos)
    if originPos then
        local dir = aimPos - originPos
        if dir.Magnitude > 0.05 then
            return CFrame.lookAt(aimPos, aimPos + dir.Unit)
        end
    end
    return CFrame.new(aimPos)
end

function Core.GetSilentMouse()
    local genv = getGenv()
    if type(genv) == "table" and type(genv.__ZEN_SILENT_MOUSE) == "table" then
        silentMouseState = genv.__ZEN_SILENT_MOUSE
    elseif type(silentMouseState) ~= "table" then
        silentMouseState = {
            Active = false,
            TargetPos = nil,
            TargetPart = nil,
            OriginPos = nil,
            Owner = nil,
        }
        if type(genv) == "table" then
            genv.__ZEN_SILENT_MOUSE = silentMouseState
        end
    elseif type(genv) == "table" then
        genv.__ZEN_SILENT_MOUSE = silentMouseState
    end
    return silentMouseState
end

local function installBfMouseProxy(genv, silentMouse)
    local bfMouseTable = getBfMouseTable()
    if not bfMouseTable or type(bfMouseTable) ~= "table" then
        return false
    end
    if genv.__ZEN_BF_MOUSE_ORIG_MT == nil and not genv.__ZEN_BF_MOUSE_PROXY then
        genv.__ZEN_BF_MOUSE_ORIG_MT = getmetatable(bfMouseTable) or false
    end
    local origMt = (type(genv.__ZEN_BF_MOUSE_ORIG_MT) == "table") and genv.__ZEN_BF_MOUSE_ORIG_MT or nil
    genv.__ZEN_BF_MOUSE_REAL = genv.__ZEN_BF_MOUSE_REAL or {}
    local realFields = genv.__ZEN_BF_MOUSE_REAL

    local curHit = rawget(bfMouseTable, "Hit")
    if curHit ~= nil then
        realFields.Hit = curHit
        rawset(bfMouseTable, "Hit", nil)
    end
    local curTarget = rawget(bfMouseTable, "Target")
    if curTarget ~= nil then
        realFields.Target = curTarget
        rawset(bfMouseTable, "Target", nil)
    end

    local origIndex = origMt and origMt.__index or nil
    local origNewIndex = origMt and origMt.__newindex or nil
    local isMobileClient = Core.IsMobileClient()

    local okProxy = pcall(setmetatable, bfMouseTable, {
        __index = function(t, k)
            if k == "Hit" then
                if silentMouse.Active and silentMouse.TargetPos then
                    return buildSilentAimCFrame(silentMouse.TargetPos, silentMouse.OriginPos)
                end
                if realFields.Hit ~= nil then
                    return realFields.Hit
                end
                if type(origIndex) == "function" then
                    return origIndex(t, k)
                elseif type(origIndex) == "table" then
                    return origIndex[k]
                end
                return CFrame.new()
            elseif k == "Target" then
                if silentMouse.Active and silentMouse.TargetPos then
                    return (silentMouse.TargetPart and silentMouse.TargetPart.Parent) and silentMouse.TargetPart or nil
                end
                if realFields.Target ~= nil then
                    return realFields.Target
                end
            elseif isMobileClient and (k == "X" or k == "Y") and silentMouse.Active and silentMouse.TargetPos then
                local cam = Workspace.CurrentCamera
                if cam then
                    local vp, onScreen = cam:WorldToViewportPoint(silentMouse.TargetPos)
                    if onScreen and vp.Z > 0 then
                        return (k == "X") and vp.X or vp.Y
                    end
                end
            end
            if type(origIndex) == "function" then
                return origIndex(t, k)
            elseif type(origIndex) == "table" then
                return origIndex[k]
            end
            return nil
        end,
        __newindex = function(t, k, v)
            if k == "Hit" or k == "Target" then
                realFields[k] = v
                return
            end
            if type(origNewIndex) == "function" then
                origNewIndex(t, k, v)
            else
                rawset(t, k, v)
            end
        end,
    })
    if okProxy then
        genv.__ZEN_BF_MOUSE_PROXY = true
        genv.__ZEN_MOUSE_HOOK_INSTALLED = true
    end
    return okProxy
end

function Core.EnsureSilentAimHooks()
    local genv = getGenv() or {}
    local silentMouse = Core.GetSilentMouse()
    genv.__ZEN_ENSURE_SILENT_HOOKS = Core.EnsureSilentAimHooks

    if not genv.__ZEN_MOUSE_HOOK_INSTALLED and not genv.__ZEN_BF_MOUSE_PROXY_TRIED then
        genv.__ZEN_BF_MOUSE_PROXY_TRIED = true
        installBfMouseProxy(genv, silentMouse)
    end

    if not genv.__ZEN_AIMASSIST_HOOKED and not genv.__ZEN_AIMASSIST_TRIED then
        genv.__ZEN_AIMASSIST_TRIED = true
        pcall(function()
            local ctrl = ReplicatedStorage:FindFirstChild("Controllers")
            local cc = ctrl and ctrl:FindFirstChild("CombatController")
            local aaMod = cc and cc:FindFirstChild("AimAssist")
            if aaMod and aaMod:IsA("ModuleScript") then
                local aa = require(aaMod)
                if type(aa) == "table" and type(aa.getTargetInfo) == "function" then
                    genv.__ZEN_AIMASSIST_HOOKED = true
                    local origGetTargetInfo = genv.__ZEN_AIMASSIST_ORIG or aa.getTargetInfo
                    genv.__ZEN_AIMASSIST_ORIG = origGetTargetInfo
                    genv.__ZEN_AIMASSIST_TBL = aa
                    aa.getTargetInfo = function(...)
                        if silentMouse.Active and silentMouse.TargetPart and silentMouse.TargetPart.Parent then
                            return {
                                Part = silentMouse.TargetPart,
                                Position = silentMouse.TargetPos or silentMouse.TargetPart.Position,
                                CFrame = silentMouse.TargetPart.CFrame,
                            }
                        end
                        return origGetTargetInfo(...)
                    end
                end
            end
        end)
    end
end

function Core.RestoreSilentAimHooks()
    local genv = getGenv()
    local sm = silentMouseState or (type(genv) == "table" and type(genv.__ZEN_SILENT_MOUSE) == "table" and genv.__ZEN_SILENT_MOUSE or nil)
    if type(sm) == "table" then
        sm.Active = false
        sm.TargetPos = nil
        sm.TargetPart = nil
        sm.OriginPos = nil
        sm.Owner = nil
    end
    silentMouseState = nil

    if type(genv) == "table" then
        if type(genv.__ZEN_AIMASSIST_TBL) == "table" and type(genv.__ZEN_AIMASSIST_ORIG) == "function" then
            pcall(function()
                genv.__ZEN_AIMASSIST_TBL.getTargetInfo = genv.__ZEN_AIMASSIST_ORIG
            end)
        end
        genv.__ZEN_AIMASSIST_HOOKED = nil
        genv.__ZEN_AIMASSIST_TRIED = nil
        genv.__ZEN_AIMASSIST_ORIG = nil
        genv.__ZEN_AIMASSIST_TBL = nil

        local bfMouseTable = getBfMouseTable()
        if bfMouseTable and type(bfMouseTable) == "table" and genv.__ZEN_BF_MOUSE_PROXY then
            local origMt = (type(genv.__ZEN_BF_MOUSE_ORIG_MT) == "table") and genv.__ZEN_BF_MOUSE_ORIG_MT or nil
            pcall(setmetatable, bfMouseTable, origMt)
            local realFields = genv.__ZEN_BF_MOUSE_REAL
            if type(realFields) == "table" then
                if realFields.Hit ~= nil then
                    rawset(bfMouseTable, "Hit", realFields.Hit)
                end
                if realFields.Target ~= nil then
                    rawset(bfMouseTable, "Target", realFields.Target)
                end
            end
        end
        genv.__ZEN_BF_MOUSE_PROXY = nil
        genv.__ZEN_BF_MOUSE_PROXY_TRIED = nil
        genv.__ZEN_BF_MOUSE_ORIG_MT = nil
        genv.__ZEN_BF_MOUSE_REAL = nil
        genv.__ZEN_MOUSE_HOOK_INSTALLED = nil
        genv.__ZEN_ENSURE_SILENT_HOOKS = nil
        genv.__ZEN_SILENT_MOUSE = nil
    end
end

do
    local initGenv = getGenv()
    if type(initGenv) == "table" then
        Core.GetSilentMouse()
        initGenv.__ZEN_ENSURE_SILENT_HOOKS = Core.EnsureSilentAimHooks
    end
end

local PVP_TAGS = { "SafeZone", "InSafeZone", "PvpDisabled", "NoPvP" }

local function hasAnyTeams()
    local now = os.clock()
    if (now - hasTeamsCacheAt) >= 5 then
        hasTeamsCacheAt = now
        local ok, list = pcall(function()
            return Teams:GetTeams()
        end)
        hasTeamsCache = ok and type(list) == "table" and #list > 0
    end
    return hasTeamsCache
end

local function readValueObjectNumber(obj)
    if not obj then
        return nil
    end
    if obj:IsA("IntValue") or obj:IsA("NumberValue") then
        return tonumber(obj.Value)
    end
    if obj:IsA("StringValue") then
        return tonumber(obj.Value)
    end
    return nil
end

function Core.ReadPlayerLevel(plr)
    if typeof(plr) ~= "Instance" then
        return nil
    end
    local data = plr:FindFirstChild("Data")
    local dataLvl = data and data:FindFirstChild("Level")
    local n = readValueObjectNumber(dataLvl)
    if n ~= nil then
        return n
    end
    local ls = plr:FindFirstChild("leaderstats")
    local lsLvl = ls and ls:FindFirstChild("Level")
    n = readValueObjectNumber(lsLvl)
    if n ~= nil then
        return n
    end
    local attr = plr:GetAttribute("Level")
    if attr ~= nil then
        return tonumber(attr)
    end
    return nil
end

local function isSafeZoneName(name)
    local ln = string.lower(name)
    return ln == "safezone" or ln == "safezones" or ln == "nopvp"
end

local function appendSafeZoneParts(container, parts, seen)
    if not container then
        return
    end
    if container:IsA("BasePart") then
        if not seen[container] then
            seen[container] = true
            table.insert(parts, container)
        end
        return
    end
    for _, desc in ipairs(container:GetDescendants()) do
        if desc:IsA("BasePart") and not seen[desc] then
            seen[desc] = true
            table.insert(parts, desc)
        end
    end
end

function Core.GetSafeZoneParts()
    if not safeZoneHooked and not Core.State.Disposed then
        safeZoneHooked = true
        local mapFolderInit = Workspace:FindFirstChild("Map")
        if mapFolderInit then
            Core.Connect(mapFolderInit.DescendantAdded, function(desc)
                if isSafeZoneName(desc.Name) then
                    safeZoneCacheAt = -30
                end
            end)
        end
        Core.Connect(Workspace.ChildAdded, function(child)
            if child.Name == "Map" then
                safeZoneCacheAt = -30
                Core.Connect(child.DescendantAdded, function(desc)
                    if isSafeZoneName(desc.Name) then
                        safeZoneCacheAt = -30
                    end
                end)
            elseif isSafeZoneName(child.Name) or child.Name == "_WorldOrigin" then
                safeZoneCacheAt = -30
            end
        end)
    end
    local now = os.clock()
    local cacheTtl = (#safeZonePartsCache > 0) and 10 or 15
    if (now - safeZoneCacheAt) >= cacheTtl then
        safeZoneCacheAt = now
        local parts = {}
        local seen = {}
        local wo = Workspace:FindFirstChild("_WorldOrigin")
        local woSz = wo and wo:FindFirstChild("SafeZones")
        if woSz then
            appendSafeZoneParts(woSz, parts, seen)
        end
        local wsSz = Workspace:FindFirstChild("SafeZones")
        if wsSz and wsSz ~= woSz then
            appendSafeZoneParts(wsSz, parts, seen)
        end
        local mapFolder = Workspace:FindFirstChild("Map")
        if mapFolder then
            for _, desc in ipairs(mapFolder:GetDescendants()) do
                if isSafeZoneName(desc.Name) then
                    appendSafeZoneParts(desc, parts, seen)
                end
            end
        end
        safeZonePartsCache = parts
    end
    return safeZonePartsCache
end

function Core.IsPointInSafeZonePart(part, pos)
    if not part or not part:IsA("BasePart") then
        return false
    end
    local rel = part.CFrame:PointToObjectSpace(pos)
    local half = part.Size * 0.5
    if part:IsA("Part") then
        if part.Shape == Enum.PartType.Ball then
            local r = math.max(half.X, half.Y, half.Z)
            return rel.Magnitude <= r
        elseif part.Shape == Enum.PartType.Cylinder then
            local r = math.max(half.Y, half.Z)
            return (rel.Y * rel.Y + rel.Z * rel.Z) <= (r * r) and math.abs(rel.X) <= (half.X + 20)
        end
    end
    local up = part.CFrame:VectorToObjectSpace(Vector3.yAxis)
    local padded = half + Vector3.new(math.abs(up.X), math.abs(up.Y), math.abs(up.Z)) * 20
    return math.abs(rel.X) <= padded.X
        and math.abs(rel.Y) <= padded.Y
        and math.abs(rel.Z) <= padded.Z
end

function Core.IsLocalPvpDisabled(localPlr)
    if not localPlr then
        return false
    end
    local pvpBtn = pvpBtnCache
    if not (pvpBtn and pvpBtn.Parent) then
        pvpBtn = nil
        local now = os.clock()
        if (now - pvpBtnSearchAt) >= 1.5 then
            pvpBtnSearchAt = now
            local ok, found = pcall(function()
                local pg = localPlr:FindFirstChildOfClass("PlayerGui")
                local mainGui = pg and pg:FindFirstChild("Main")
                return mainGui and mainGui:FindFirstChild("PvpDisabled", true) or nil
            end)
            pvpBtn = ok and found or nil
            pvpBtnCache = pvpBtn
        end
    end
    return pvpBtn ~= nil and pvpBtn:IsA("GuiObject") and pvpBtn.Visible == true
end

local function isContainerPvpBlocked(inst)
    if not inst then
        return false
    end
    local okAttr, attrs = pcall(function()
        return inst:GetAttributes()
    end)
    if okAttr and type(attrs) == "table" then
        for k, v in pairs(attrs) do
            local lk = string.lower(tostring(k))
            if lk == "pvpenabled" or lk == "pvp" then
                if v == false or (type(v) == "number" and v == 0) then
                    return true
                end
            elseif lk == "pvpdisabled" or lk == "nopvp" or lk == "safezone" or lk == "insafezone" then
                if v == true or (type(v) == "number" and v > 0) then
                    return true
                end
            end
        end
    end
    for _, child in ipairs(inst:GetChildren()) do
        local ln = string.lower(child.Name)
        if ln == "pvpdisabled" or ln == "safezone" or ln == "insafezone" or ln == "nopvp" then
            if child:IsA("BoolValue") then
                if child.Value then
                    return true
                end
            elseif child:IsA("IntValue") or child:IsA("NumberValue") then
                if (tonumber(child.Value) or 0) > 0 then
                    return true
                end
            elseif child:IsA("StringValue") then
                local sv = string.lower(child.Value)
                if sv == "true" or sv == "1" then
                    return true
                end
            else
                return true
            end
        elseif ln == "pvpenabled" or ln == "pvp" then
            if child:IsA("BoolValue") then
                if not child.Value then
                    return true
                end
            elseif child:IsA("IntValue") or child:IsA("NumberValue") then
                if (tonumber(child.Value) or 0) <= 0 then
                    return true
                end
            end
        end
    end
    return false
end

local function hasBlockedTag(inst)
    if typeof(inst) ~= "Instance" then
        return false
    end
    for i = 1, #PVP_TAGS do
        if CollectionService:HasTag(inst, PVP_TAGS[i]) then
            return true
        end
    end
    return false
end

function Core.IsInSafeZone(char, root)
    if not char then
        return false
    end
    if not root then
        root = char:FindFirstChild("HumanoidRootPart")
    end
    if char:FindFirstChildOfClass("ForceField") ~= nil then
        return true
    end
    if isContainerPvpBlocked(char) or hasBlockedTag(char) then
        return true
    end
    if root and root:IsA("BasePart") then
        local szParts = Core.GetSafeZoneParts()
        for i = 1, #szParts do
            if Core.IsPointInSafeZonePart(szParts[i], root.Position) then
                return true
            end
        end
    end
    return false
end

function Core.IsPvpBlocked(localPlr, targetPlr, char, root, opts)
    if opts then
        if opts.checkLocalUi and Core.IsLocalPvpDisabled(localPlr) then
            return true
        end
        if opts.isLocal and Core.IsLocalPvpDisabled(targetPlr or localPlr) then
            return true
        end
    end

    if char and char:FindFirstChildOfClass("ForceField") then
        if targetPlr ~= nil then
            pvpBlockCache[targetPlr] = nil
        end
        if char ~= nil then
            pvpBlockCache[char] = nil
        end
        return true
    end

    local cacheKey = targetPlr or char
    local now = os.clock()
    if cacheKey ~= nil then
        local cached = pvpBlockCache[cacheKey]
        if cached and now < cached.expiresAt and cached.char == char then
            return cached.blocked
        end
    end

    local blocked = false
    if targetPlr ~= nil then
        if targetPlr.Neutral == true then
            blocked = true
        elseif targetPlr.Team == nil and ((localPlr and localPlr.Team ~= nil) or hasAnyTeams()) then
            blocked = true
        else
            local sCached = staticPvpCache[targetPlr]
            if not sCached or now >= sCached.expiresAt then
                local sBlocked = false
                local lvl = Core.ReadPlayerLevel(targetPlr)
                if lvl ~= nil and lvl < 20 then
                    sBlocked = true
                elseif isContainerPvpBlocked(targetPlr) or hasBlockedTag(targetPlr) then
                    sBlocked = true
                else
                    local dataFolder = targetPlr:FindFirstChild("Data")
                    if dataFolder and isContainerPvpBlocked(dataFolder) then
                        sBlocked = true
                    end
                end
                sCached = {
                    blocked = sBlocked,
                    expiresAt = now + STATIC_PVP_CACHE_TTL,
                }
                staticPvpCache[targetPlr] = sCached
            end
            blocked = sCached.blocked
        end
    end

    if not blocked and char and Core.IsInSafeZone(char, root) then
        blocked = true
    end

    if cacheKey ~= nil then
        pvpBlockCache[cacheKey] = {
            blocked = blocked,
            expiresAt = now + PVP_BLOCK_CACHE_TTL,
            char = char,
        }
    end

    return blocked
end

function Core.RestoreAutoRotate()
    local hum = overriddenAutoRotateHum
    overriddenAutoRotateHum = nil
    if hum and hum.Parent and hum:IsA("Humanoid") then
        hum.AutoRotate = true
    end
end

function Core.FaceTargetSafe(char, lRoot, aimPos, alpha)
    if not char or not lRoot or not lRoot:IsA("BasePart") or not aimPos then
        Core.RestoreAutoRotate()
        return false
    end
    if UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter then
        Core.RestoreAutoRotate()
        return false
    end
    local cam = Workspace.CurrentCamera
    if cam and (cam.CFrame.Position - cam.Focus.Position).Magnitude < 1.5 then
        Core.RestoreAutoRotate()
        return false
    end
    local flatTarget = Vector3.new(aimPos.X, lRoot.Position.Y, aimPos.Z)
    if (flatTarget - lRoot.Position).Magnitude <= 1.5 then
        Core.RestoreAutoRotate()
        return false
    end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health > 0 then
        if overriddenAutoRotateHum and overriddenAutoRotateHum ~= hum then
            Core.RestoreAutoRotate()
        end
        if hum.AutoRotate then
            hum.AutoRotate = false
            overriddenAutoRotateHum = hum
        end
    end
    local targetCF = CFrame.lookAt(lRoot.Position, flatTarget)
    lRoot.CFrame = lRoot.CFrame:Lerp(targetCF, alpha or 0.45)
    return true
end

local function jsonEncode(tbl)
    if json and type(json.encodePretty) == "function" then
        return json.encodePretty(tbl)
    end
    return HttpService:JSONEncode(tbl)
end

local function jsonDecode(raw)
    if json and type(json.decodeSafe) == "function" then
        local ok, decoded, err = json.decodeSafe(raw)
        if not ok then
            error(err or "Invalid JSON")
        end
        return decoded
    end
    return HttpService:JSONDecode(raw)
end

function Core.BackupFile(path)
    if type(isfile) == "function" and type(readfile) == "function" and type(writefile) == "function" then
        if isfile(path) then
            local okRead, content = pcall(readfile, path)
            if okRead and type(content) == "string" and #content > 0 then
                pcall(writefile, path .. ".bak", content)
                return true
            end
        end
    end
    return false
end

function Core.SafeReadJson(path, fallback)
    Core.EnsureFolder()
    if type(isfile) == "function" and type(readfile) == "function" and isfile(path) then
        local okRead, raw = pcall(readfile, path)
        if okRead and type(raw) == "string" and #raw > 0 then
            local okDec, decoded = pcall(jsonDecode, raw)
            if okDec and type(decoded) == "table" then
                return true, decoded
            else
                Core.LogError("Core.SafeReadJson:" .. path, tostring(decoded or "Invalid JSON"))
            end
        elseif not okRead then
            Core.LogError("Core.SafeReadJson:" .. path, tostring(raw))
        end
    end
    return false, fallback
end

function Core.SafeWriteJson(path, tbl)
    Core.EnsureFolder()
    if type(writefile) ~= "function" then
        return false
    end
    local okEnc, encoded = pcall(jsonEncode, tbl)
    if not okEnc or type(encoded) ~= "string" then
        Core.LogError("Core.SafeWriteJson:" .. path, tostring(encoded))
        return false
    end
    Core.BackupFile(path)
    local okWrite, writeErr = pcall(writefile, path, encoded)
    if not okWrite then
        Core.LogError("Core.SafeWriteJson:" .. path, tostring(writeErr))
        return false
    end
    return true
end

function Core.LoadConfig()
    local cfg = deepCopy(Core.DefaultConfig)
    local ok, decoded = Core.SafeReadJson(Core.ConfigPath, nil)
    if ok and type(decoded) == "table" then
        for k, v in pairs(decoded) do
            if cfg[k] ~= nil then
                cfg[k] = v
            end
        end
        -- Migrate older config versions safely
        if type(decoded.ConfigVersion) ~= "number" or decoded.ConfigVersion < Core.ConfigVersion then
            cfg.ConfigVersion = Core.ConfigVersion
        end
    end

    Core.State.Config = cfg
    return cfg
end

function Core.SaveConfig()
    Core.State.Config.ConfigVersion = Core.ConfigVersion
    return Core.SafeWriteJson(Core.ConfigPath, Core.State.Config)
end

function Core.ResetConfig()
    Core.State.Config = deepCopy(Core.DefaultConfig)
    return Core.SaveConfig()
end

function Core.CountOwnedAlive()
    local alive = 0
    for _, inst in ipairs(Core.State.OwnedInstances) do
        if typeof(inst) == "Instance" and inst.Parent ~= nil then
            alive += 1
        end
    end
    return alive
end

function Core.Cleanup(waitForAnimation)
    if Core.State.Disposed then
        return
    end
    Core.State.Disposed = true

    -- 1. Cancel tracked tasks
    for _, thread in ipairs(Core.State.Tasks) do
        pcall(function()
            if type(task.cancel) == "function" then
                task.cancel(thread)
            end
        end)
    end
    Core.State.Tasks = {}

    -- 2. Disconnect tracked connections
    for _, conn in ipairs(Core.State.Connections) do
        pcall(function()
            if conn and conn.Disconnect then
                conn:Disconnect()
            end
        end)
    end
    Core.State.Connections = {}

    -- 3. Run registered cleanup callbacks
    for _, fn in ipairs(Core.State.CleanupCallbacks) do
        pcall(fn)
    end
    Core.State.CleanupCallbacks = {}

    -- 4. Destroy UI Library (ZenUI / Window)
    if Core.State.Window and type(Core.State.Window.Destroy) == "function" then
        pcall(function()
            Core.State.Window:Destroy()
        end)
    end
    if Core.State.WindUI then
        if type(Core.State.WindUI.Unload) == "function" then
            pcall(function() Core.State.WindUI:Unload() end)
        elseif type(Core.State.WindUI.Destroy) == "function" then
            pcall(function() Core.State.WindUI:Destroy() end)
        end
    end
    if Core.State.Library and Core.State.Library ~= Core.State.WindUI then
        if type(Core.State.Library.Destroy) == "function" then
            pcall(function() Core.State.Library:Destroy() end)
        end
    end
    Core.State.Window = nil
    Core.State.WindUI = nil
    Core.State.Library = nil

    -- 5. Bounded wait for WindUI close animation, then fallback destroy ONLY owned instances
    if waitForAnimation ~= false then
        local maxSteps = 16 -- max 0.8s
        for _ = 1, maxSteps do
            if Core.CountOwnedAlive() == 0 then
                break
            end
            task.wait(0.05)
        end
    end

    for _, inst in ipairs(Core.State.OwnedInstances) do
        pcall(function()
            if typeof(inst) == "Instance" and inst.Parent ~= nil then
                inst:Destroy()
            end
        end)
    end
    Core.State.OwnedInstances = {}
    Core.State.Initialized = false
    table.clear(pvpBlockCache)
    table.clear(staticPvpCache)
    safeZonePartsCache = {}
    safeZoneCacheAt = -30
    safeZoneHooked = false
    Core.RestoreAutoRotate()
    Core.RestoreSilentAimHooks()

    local genv = getGenv()
    if type(genv) == "table" then
        local zenKeys = {
            "__ZEN_ENSURE_SILENT_HOOKS",
            "__ZEN_SILENT_MOUSE",
            "__ZEN_APPLY_CUSTOM_COMBO",
            "__ZEN_IS_MOBILE",
            "__ZEN_TRIGGER_COMBO",
            "__ZEN_COMBO_RUNNING",
            "__ZEN_AIMBOT_ACTIVE",
            "__ZEN_AIMBOT_GET_LOCK",
            "__ZEN_CUSTOM_STEP_DELAYS",
            "__ZEN_CUSTOM_BLOCK_META",
            "__ZEN_AIM_STATE",
            "__ZEN_INDEX_HANDLER",
            "__ZEN_MOBILE_INPUT_LOCKED",
            "__ZEN_MOBILE_ACTIONS",
            "__ZEN_MOBILE_UI_HOOKED",
            "__ZEN_BF_MOUSE_ORIG_MT",
            "__ZEN_BF_MOUSE_REAL",
            "__ZEN_BF_MOUSE_PROXY",
            "__ZEN_BF_MOUSE_PROXY_TRIED",
            "__ZEN_MOUSE_HOOK_INSTALLED",
            "__ZEN_AIMASSIST_HOOKED",
            "__ZEN_AIMASSIST_TRIED",
            "__ZEN_AIMASSIST_ORIG",
            "__ZEN_AIMASSIST_TBL",
        }
        for _, k in ipairs(zenKeys) do
            genv[k] = nil
        end
    end
end

return Core
