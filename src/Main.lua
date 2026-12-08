--[[
    ZEN AUTO COMBO - Main.lua (WindUI Edition)
    Trách nhiệm: Nạp WindUI từ GitHub, nạp các module chức năng của Zen Hub,
    khởi tạo cửa sổ WindUI và kết nối đầy đủ 6 tab PvP + Info + Cài đặt (đã bỏ phần nền Video MP4 local).
]]

local BASE_FOLDER = "ZenHub_WindUI"
local WINDUI_URL = "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"
local ACCENT = Color3.fromRGB(244, 48, 61)
local ACCENT_SOFT = Color3.fromRGB(95, 28, 35)

if type(getgenv) == "function" then
	local prevCtx = getgenv().__ZEN_HUB_CTX
	if type(prevCtx) == "table" and prevCtx.Core and type(prevCtx.Core.Cleanup) == "function" then
		pcall(prevCtx.Core.Cleanup, false)
	end
end

local function loadModule(name)
	local bundledLoader = type(getgenv) == "function" and getgenv().__ZEN_WINDUI_LOAD_MODULE
	if type(bundledLoader) == "function" then
		local okB, resB = pcall(bundledLoader, name)
		if okB and resB ~= nil then
			return resB
		elseif not okB then
			warn("[ZenHub-WindUI] Module error (" .. tostring(name) .. "): " .. tostring(resB))
		end
	end
	local path = string.format("%s/%s.lua", BASE_FOLDER, name)
	if type(isfile) == "function" and type(readfile) == "function" and isfile(path) then
		local src = readfile(path)
		local chunk, compileErr = loadstring(src, "@" .. path)
		if not chunk then
			error(string.format("Compile error in %s: %s", path, tostring(compileErr)))
		end
		return chunk()
	end
	error("Module file not found in workspace: " .. path)
end

local Core = loadModule("Core")
Core.State.Disposed = false
Core.State.StartTime = os.clock()
Core.SetModuleStatus("Core", true, "Loaded")

local beforeSnap = Core.SnapshotGuiRoot()

-- Tải WindUI
local okWind, WindUI = Core.SafeCall("WindUI.Load", function()
	local source = game:HttpGet(WINDUI_URL)
	local compile, compileError = loadstring(source)
	assert(compile, "Could not compile WindUI: " .. tostring(compileError))
	local lib = compile()
	assert(lib, "WindUI failed to load")
	return lib
end)

if not okWind or not WindUI then
	Core.LogError("Main", "Không thể tải WindUI từ GitHub.")
	return
end

pcall(function()
	WindUI:SetNotificationLower(true)
	if type(WindUI.ToggleAcrylic) == "function" then
		WindUI:ToggleAcrylic(false)
	end
end)

Core.State.WindUI = WindUI
Core.State.Library = WindUI

local ctx = {
	Core = Core,
	Components = nil,
	ComboShare = nil,
	WindUI = WindUI,
	Library = WindUI,
	Window = nil,
}

if type(getgenv) == "function" then
	getgenv().__ZEN_HUB_CTX = ctx
end

local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local function safeLoad(modName)
	local ok, res = Core.SafeCall("LoadModule:" .. modName, loadModule, modName)
	if ok and res ~= nil then
		Core.SetModuleStatus(modName, true, "Loaded")
		return res
	end
	Core.SetModuleStatus(modName, false, tostring(res or "Load error"))
	return nil
end

local Components = safeLoad("Components")
ctx.Components = Components
if not Components then
	Core.LogError("Main", "Không thể nạp Components adapter cho WindUI.")
	return
end

local ComboShare = safeLoad("ComboShare")
ctx.ComboShare = ComboShare
local AutoCombo = safeLoad("AutoCombo")
local Aimbot = safeLoad("Aimbot")
local CooldownHUD = safeLoad("CooldownHUD")
local CustomComboBuilder = safeLoad("CustomComboBuilder")
local AutoMovement = safeLoad("AutoMovement")
local EnemyESP = safeLoad("EnemyESP")
local FruitESP = safeLoad("FruitESP")

Core.SafeCall("Core.LoadConfig", Core.LoadConfig)

local isMobile = (type(Core.IsMobileClient) == "function") and Core.IsMobileClient() or false
Core.State.Platform = isMobile and "Mobile" or "PC"

local savedTheme = (Core.State.Config and (Core.State.Config.Theme == "Light" or Core.State.Config.Theme == "Dark"))
	and Core.State.Config.Theme
	or "Dark"

local Window = WindUI:CreateWindow({
	Title = "Zen Hub",
	Icon = "swords",
	Author = "BLOX FRUIT  |  ZEN AUTO COMBO",
	Folder = "ZenHub_WindUI",
	Size = UDim2.fromOffset(900, 570),
	MinSize = Vector2.new(360, 340),
	MaxSize = Vector2.new(1400, 900),
	Theme = savedTheme,
	Transparent = false,
	Resizable = true,
	SideBarWidth = 184,
	HideSearchBar = true,
	ScrollBarEnabled = true,
	ToggleKey = Enum.KeyCode.RightShift,
	Topbar = { Height = 60, ButtonsType = "Default" },
	OpenButton = {
		Title = "Open Zen Hub",
		Icon = "menu",
		CornerRadius = UDim.new(0, 14),
		StrokeThickness = 2,
		Color = ColorSequence.new(ACCENT, ACCENT_SOFT),
		OnlyMobile = true,
		Enabled = true,
		Draggable = true,
	},
	IgnoreAlerts = true,
})

Core.State.Window = Window
ctx.Window = Window

pcall(function()
	if type(Window.ToggleTransparency) == "function" then
		Window:ToggleTransparency(false)
	end
end)

Core.OnCleanup(function()
	pcall(function()
		if Window and type(Window.Destroy) == "function" then
			Window:Destroy()
		end
	end)
end)

Core.CaptureNewGuiInstances(beforeSnap)

-- Helper tạo TabProxy tương thích với toàn bộ module Zen Hub
local function makeTab(title, icon)
	local rawTab = Window:Tab({
		Title = title,
		Icon = icon,
		IconColor = ACCENT,
	})
	return Components.CreateTabProxy(rawTab)
end

-- Tab Info & Telemetry
local infoTab = makeTab("Info", "info")
Components.Section(infoTab, Core, "Thông Tin Hệ Thống", "info")
local playerName = (LocalPlayer and (LocalPlayer.DisplayName or LocalPlayer.Name)) or "Người chơi"
local infoPara = Components.Paragraph(infoTab, Core, "ZEN AUTO COMBO (WindUI)", "Người chơi: " .. playerName .. " | Nền tảng: " .. Core.State.Platform)

local function readBounty()
	if not LocalPlayer then
		return "0"
	end
	local ok, val = pcall(function()
		local ls = LocalPlayer:FindFirstChild("leaderstats")
		if ls then
			local stat = ls:FindFirstChild("Bounty/Honor") or ls:FindFirstChild("Bounty") or ls:FindFirstChild("Honor")
			if stat then
				local n = tonumber(stat.Value)
				if n and n >= 1000000 then
					return string.format("%.2fM", n / 1000000)
				elseif n and n >= 1000 then
					return string.format("%.1fK", n / 1000)
				end
				return tostring(stat.Value)
			end
		end
		return "0"
	end)
	return ok and val or "0"
end

local lastBounty = nil
Core.SpawnTask(function()
	while not Core.State.Disposed do
		local bounty = readBounty()
		if bounty ~= lastBounty then
			lastBounty = bounty
			Components.UpdateParagraph(
				infoPara,
				Core,
				"ZEN AUTO COMBO (WindUI)",
				string.format("Người chơi: %s | Bounty: %s | Nền tảng: %s", playerName, bounty, Core.State.Platform)
			)
		end
		task.wait(3)
	end
end)

-- 6 Tab chức năng chính của Zen Hub
local combatTab = makeTab("Macro Combo", "swords")
if AutoCombo and type(AutoCombo.Build) == "function" then
	Core.SafeCall("BuildTab:Macro Combo", AutoCombo.Build, combatTab, ctx)
end
task.wait(0.03)

local aimbotTab = makeTab("Tự Ngắm", "sliders-horizontal")
if Aimbot and type(Aimbot.Build) == "function" then
	Core.SafeCall("BuildTab:Aimbot", Aimbot.Build, aimbotTab, ctx)
end
task.wait(0.03)

local cooldownTab = makeTab("Thanh Hồi Chiêu", "timer")
if CooldownHUD and type(CooldownHUD.Build) == "function" then
	Core.SafeCall("BuildTab:Cooldown HUD", CooldownHUD.Build, cooldownTab, ctx)
end
task.wait(0.03)

local customComboTab = makeTab("Tạo Combo Riêng", "list-plus")
if CustomComboBuilder and type(CustomComboBuilder.Build) == "function" then
	Core.SafeCall("BuildTab:Custom Combo", CustomComboBuilder.Build, customComboTab, ctx)
end
task.wait(0.03)

local moveTab = makeTab("Di Chuyển", "move")
if AutoMovement and type(AutoMovement.Build) == "function" then
	Core.SafeCall("BuildTab:Auto Movement", AutoMovement.Build, moveTab, ctx)
end
task.wait(0.03)

local espTab = makeTab("Định Vị (ESP)", "scan-eye")
if EnemyESP and type(EnemyESP.Build) == "function" then
	Core.SafeCall("BuildTab:Enemy ESP", EnemyESP.Build, espTab, ctx)
end
if FruitESP and type(FruitESP.Build) == "function" then
	Core.SafeCall("BuildTab:Fruit ESP", FruitESP.Build, espTab, ctx)
end
task.wait(0.03)

-- Tab Cài Đặt (Settings) - Không có phần Video MP4 local
local settingsTab = makeTab("Cài Đặt", "settings-2")
Components.Section(settingsTab, Core, "Giao Diện WindUI", "palette")
Components.Dropdown(settingsTab, Core, "Chủ Đề (Theme)", "Chọn giao diện Sáng hoặc Tối", { "Dark", "Light" }, savedTheme, function(selected)
	local name = tostring(selected or "Dark")
	if name ~= "Dark" and name ~= "Light" then
		return
	end
	Core.State.Config.Theme = name
	Core.SaveConfig()
	local ok, err = pcall(function()
		WindUI:SetTheme(name)
	end)
	if ok then
		Components.Notify(WindUI, Core, "Giao Diện", "Đã áp dụng theme " .. name, 2, "palette")
	else
		Components.Notify(WindUI, Core, "Lỗi Theme", tostring(err), 3, "alert-triangle")
	end
end)

Components.Keybind(settingsTab, Core, "Phím Ẩn/Hiện Phụ", "Phím phụ để ẩn hoặc hiện menu (Mặc định: RightShift)", "Insert", function()
	pcall(function()
		if type(Window.Toggle) == "function" then
			Window:Toggle()
		end
	end)
end)

Components.Section(settingsTab, Core, "Tối Ưu FPS (Fix Lag)", "zap")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")
local PlayersService = game:GetService("Players")

local function isCharacterPart(inst)
	for _, p in ipairs(PlayersService:GetPlayers()) do
		if p.Character and inst:IsDescendantOf(p.Character) then
			return true
		end
	end
	return false
end

local function applyFixLag(enabled)
	pcall(function()
		Lighting.GlobalShadows = not enabled
		if enabled then
			Lighting.FogEnd = 9e9
		end
		for _, fx in ipairs(Lighting:GetChildren()) do
			if fx:IsA("PostEffect") then
				fx.Enabled = not enabled
			end
		end
	end)
	pcall(function()
		local terrain = Workspace:FindFirstChildOfClass("Terrain")
		if terrain and enabled then
			terrain.WaterWaveSize = 0
			terrain.WaterWaveSpeed = 0
			terrain.WaterReflectance = 0
			terrain.WaterTransparency = 0
		end
	end)
	if enabled then
		pcall(function()
			settings().Rendering.QualityLevel = Enum.QualityLevel.Level01
		end)
		Core.SpawnTask(function()
			local count = 0
			for _, obj in ipairs(Workspace:GetDescendants()) do
				if Core.State.Disposed then
					break
				end
				if not isCharacterPart(obj) then
					if obj:IsA("BasePart") then
						obj.Material = Enum.Material.SmoothPlastic
						obj.CastShadow = false
					elseif obj:IsA("Decal") or obj:IsA("Texture") then
						obj.Transparency = 1
					end
				end
				count += 1
				if count % 250 == 0 then
					task.wait()
				end
			end
		end)
	end
end

local function stripEffectsIn(obj)
	if obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam") or obj:IsA("Fire") or obj:IsA("Smoke") or obj:IsA("Sparkles") then
		obj.Enabled = false
	elseif obj:IsA("Explosion") then
		obj.Visible = false
	end
end

local effectsConn = nil
local function applyHideEffects(enabled)
	if effectsConn then
		pcall(function() effectsConn:Disconnect() end)
		effectsConn = nil
	end
	if not enabled then
		return
	end
	Core.SpawnTask(function()
		local count = 0
		for _, obj in ipairs(Workspace:GetDescendants()) do
			if Core.State.Disposed then
				break
			end
			stripEffectsIn(obj)
			count += 1
			if count % 300 == 0 then
				task.wait()
			end
		end
	end)
	effectsConn = Core.Connect(Workspace.DescendantAdded, function(obj)
		if Core.State.Config.HideSkillEffects then
			stripEffectsIn(obj)
		end
	end)
end

local initFixLag = Core.State.Config.FixLag == true
local initHideFx = Core.State.Config.HideSkillEffects == true
if initFixLag then
	applyFixLag(true)
end
if initHideFx then
	applyHideEffects(true)
end

Components.Toggle(settingsTab, Core, "Bật Fix Lag (Giảm Đồ Họa)", "Tắt bóng, hiệu ứng ánh sáng và giảm chất liệu map để tăng FPS", initFixLag, function(v)
	Core.State.Config.FixLag = v
	Core.SaveConfig()
	applyFixLag(v)
	Components.Notify(WindUI, Core, "Fix Lag", v and "Đã bật Fix Lag tối ưu FPS!" or "Đã tắt Fix Lag (một số chất liệu map cần rejoin để khôi phục).", 3)
end)

Components.Toggle(settingsTab, Core, "Ẩn Hiệu Ứng Chiêu Thức", "Tắt Particle, Trail, Beam khi PvP để không tụt FPS lúc giao tranh", initHideFx, function(v)
	Core.State.Config.HideSkillEffects = v
	Core.SaveConfig()
	applyHideEffects(v)
end)

Components.Section(settingsTab, Core, "Bảo Vệ Anti-Ban", "shield")
Components.Toggle(settingsTab, Core, "Chế Độ An Toàn (Anti-Ban)", "Giới hạn tốc độ/hitbox và làm mượt thao tác để giảm rủi ro", Core.IsSafeMode(), function(v)
	Core.State.Config.AntiBanSafeMode = v
	Core.SaveConfig()
end)

Components.Section(settingsTab, Core, "Cộng Đồng & Hệ Thống", "info")
local DISCORD_INVITE = "https://discord.gg/fuY8UmuTV"
Components.Button(settingsTab, Core, "Copy Link Discord", DISCORD_INVITE, function()
	local copied = false
	if ComboShare and type(ComboShare.TryCopyClipboard) == "function" then
		copied = ComboShare.TryCopyClipboard(DISCORD_INVITE)
	else
		local copyFn = (type(setclipboard) == "function" and setclipboard)
			or (type(toclipboard) == "function" and toclipboard)
		if copyFn then
			copied = pcall(copyFn, DISCORD_INVITE) == true
		end
	end
	if copied then
		Components.Notify(WindUI, Core, "Discord", "Đã copy link Discord!", 3)
	else
		Components.Notify(WindUI, Core, "Discord", "Link: " .. DISCORD_INVITE, 5)
	end
end)

Components.Button(settingsTab, Core, "Tắt Hẳn Script (Dọn Dẹp)", "Dọn dẹp toàn bộ kết nối và đóng WindUI", function()
	Core.Cleanup(false)
end)

Core.State.Initialized = true
Core.SetModuleStatus("Main", true, "WindUI (" .. Core.State.Platform .. ")")

pcall(function()
	Window:Open()
end)

Components.Notify(
	WindUI,
	Core,
	"ZEN AUTO COMBO",
	"Đã nạp Zen Hub trên WindUI! F6: Macro Combo • F8: Tự Ngắm • RightShift: Ẩn/Hiện.",
	4,
	"swords"
)

return ctx
