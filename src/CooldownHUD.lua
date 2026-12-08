--[[
    ZEN HUB - CooldownHUD.lua (v2 - Horizontal Bar Layout)
    Trách nhiệm:
    - Hiển thị trạng thái Combo ở trên (IDLE / chiêu đang tung + bước chờ tiếp theo).
    - Hiển thị hàng thanh hồi chiêu ngang cho tối đa 4 loại vũ khí (Melee, Fruit, Sword, Gun)
      tùy theo vũ khí người chơi đang sở hữu (có bao nhiêu loại hiện bấy nhiêu).
    - Mỗi chiêu sử dụng trừ đi 1/N thanh (ví dụ Melee 3 chiêu trừ 1/3, dùng hết 3 chiêu mất hết)
      và đầy lên từ từ theo tiến trình hồi chiêu thực tế.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local CooldownHUD = {}

local CONFIG_PATH = "ZenHub/cooldownhud_v2_cfg.json"

local DEFAULT_CFG = {
	ConfigVersion = 2,
	Enabled = true,
	LockPosition = false,
	Opacity = 0.35,
	PosX = -1, -- -1 = auto center bottom
	PosY = -1,
}

local SKILL_KEYS = { "Z", "X", "C", "V", "F" }

local TOOL_CATEGORIES = {
	{
		Name = "Melee",
		Slot = 1,
		DefaultKeys = { "Z", "X", "C" },
		Keywords = { "melee", "fighting", "combat", "sanguine", "godhuman", "superhuman", "dragon talon", "sharkman", "electric claw", "death step", "dark step" },
	},
	{
		Name = "Fruit",
		Slot = 2,
		DefaultKeys = { "Z", "X", "C", "V", "F" },
		Keywords = { "fruit", "blox fruit", "portal", "kitsune", "dough", "leopard", "buddha", "venom", "rumble", "ice", "light", "magma", "spirit", "control", "shadow", "trex", "mammoth", "gas", "yeti", "dragon" },
	},
	{
		Name = "Sword",
		Slot = 3,
		DefaultKeys = { "Z", "X" },
		Keywords = { "sword", "katana", "cdk", "cursed dual", "ttk", "true triple", "yama", "tushita", "spikey", "cane", "trident", "anchor", "lamp", "buddy", "rengoku", "saber", "bisento", "pole", "gravity", "shark" },
	},
	{
		Name = "Gun",
		Slot = 4,
		DefaultKeys = { "Z", "X" },
		Keywords = { "gun", "guitar", "skull", "soul", "kabucha", "acidum", "bizarre", "serpent", "bow", "dragonstorm" },
	},
}

local function classifyTool(tool)
	local wType = string.lower(tostring(tool:GetAttribute("WeaponType") or tool.ToolTip or ""))
	local tName = string.lower(tool.Name)
	for _, cat in ipairs(TOOL_CATEGORIES) do
		for _, kw in ipairs(cat.Keywords) do
			if wType:find(kw, 1, true) or tName:find(kw, 1, true) then
				return cat
			end
		end
	end
	return nil
end

local function getWeaponsByCategory(localPlr)
	local byCat = {}
	local seen = {}

	local function scan(container, isEquipped)
		if not container then
			return
		end
		for _, child in ipairs(container:GetChildren()) do
			if child:IsA("Tool") and not seen[child] then
				seen[child] = true
				local cat = classifyTool(child)
				if cat then
					local prev = byCat[cat.Slot]
					if not prev or isEquipped then
						byCat[cat.Slot] = {
							Tool = child,
							Category = cat,
							Equipped = isEquipped,
						}
					end
				end
			end
		end
	end

	scan(localPlr.Character, true)
	scan(localPlr:FindFirstChildOfClass("Backpack"), false)

	local list = {}
	for _, cat in ipairs(TOOL_CATEGORIES) do
		if byCat[cat.Slot] then
			table.insert(list, byCat[cat.Slot])
		end
	end
	return list
end

local function computeWeaponFillRatio(skillsGui, toolName, defaultKeys)
	local toolFrame = skillsGui and skillsGui:FindFirstChild(toolName) or nil
	local skillCount = 0
	local readySum = 0

	if toolFrame then
		for _, key in ipairs(SKILL_KEYS) do
			local keyFrame = toolFrame:FindFirstChild(key)
			if keyFrame then
				skillCount += 1
				local cdFrame = keyFrame:FindFirstChild("Cooldown")
				if cdFrame and cdFrame:IsA("GuiObject") and cdFrame.Visible then
					local scale = math.clamp(cdFrame.Size.X.Scale, 0, 1)
					if scale <= 0.015 then
						readySum += 1
					else
						readySum += (1 - scale)
					end
				else
					readySum += 1
				end
			end
		end
	end

	if skillCount == 0 then
		return 1
	end
	return math.clamp(readySum / skillCount, 0, 1)
end

function CooldownHUD.Build(tab, ctx)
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

	local guiParent = Core.GetSafeGuiParent()
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = Core.RandomTagName()
	screenGui.ResetOnSpawn = false
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.Enabled = cfg.Enabled
	screenGui.Parent = guiParent
	Core.TrackInstance(screenGui)

	local function getDefaultPosition(frameSize)
		local cam = Workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		local fw = (frameSize and frameSize.X > 0) and frameSize.X or 390
		local fh = (frameSize and frameSize.Y > 0) and frameSize.Y or 86
		local x = math.floor((vp.X - fw) * 0.5)
		local y = math.floor(vp.Y - fh - 115)
		return math.max(0, x), math.max(0, y)
	end

	local function clampHudPosition(x, y, frameSize)
		local cam = Workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		local fw = (frameSize and frameSize.X > 0) and frameSize.X or 390
		local fh = (frameSize and frameSize.Y > 0) and frameSize.Y or 86
		local maxX = math.max(0, math.floor(vp.X - math.max(60, fw)))
		local maxY = math.max(0, math.floor(vp.Y - math.max(40, fh)))
		return math.clamp(math.floor(x), 0, maxX), math.clamp(math.floor(y), 0, maxY)
	end

	local initX, initY
	if cfg.PosX >= 0 and cfg.PosY >= 0 then
		initX, initY = clampHudPosition(cfg.PosX, cfg.PosY, Vector2.new(390, 86))
	else
		initX, initY = getDefaultPosition(Vector2.new(390, 86))
	end

	local mainFrame = Instance.new("Frame")
	mainFrame.Name = "CooldownMainPanel"
	mainFrame.Size = UDim2.fromOffset(0, 0)
	mainFrame.AutomaticSize = Enum.AutomaticSize.XY
	mainFrame.Position = UDim2.fromOffset(initX, initY)
	mainFrame.BackgroundTransparency = 1
	mainFrame.BorderSizePixel = 0
	mainFrame.Parent = screenGui

	local mainCorner = Instance.new("UICorner")
	mainCorner.CornerRadius = UDim.new(0, 10)
	mainCorner.Parent = mainFrame

	local mainPad = Instance.new("UIPadding")
	mainPad.PaddingTop = UDim.new(0, 6)
	mainPad.PaddingBottom = UDim.new(0, 6)
	mainPad.PaddingLeft = UDim.new(0, 12)
	mainPad.PaddingRight = UDim.new(0, 12)
	mainPad.Parent = mainFrame

	local mainLayout = Instance.new("UIListLayout")
	mainLayout.SortOrder = Enum.SortOrder.LayoutOrder
	mainLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	mainLayout.Padding = UDim.new(0, 3)
	mainLayout.Parent = mainFrame

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Name = "ComboStatusTitle"
	titleLbl.LayoutOrder = 1
	titleLbl.Size = UDim2.fromOffset(360, 22)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Font = Enum.Font.GothamBold
	titleLbl.TextSize = 18
	titleLbl.TextColor3 = Color3.fromRGB(245, 247, 250)
	titleLbl.TextStrokeTransparency = 0.25
	titleLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
	titleLbl.Text = "IDLE"
	titleLbl.Parent = mainFrame

	local subLbl = Instance.new("TextLabel")
	subLbl.Name = "ComboStatusSub"
	subLbl.LayoutOrder = 2
	subLbl.Size = UDim2.fromOffset(360, 14)
	subLbl.BackgroundTransparency = 1
	subLbl.Font = Enum.Font.GothamSemibold
	subLbl.TextSize = 11
	subLbl.TextColor3 = Color3.fromRGB(220, 225, 232)
	subLbl.TextStrokeTransparency = 0.25
	subLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
	subLbl.Text = "READY"
	subLbl.Parent = mainFrame

	local barsRow = Instance.new("Frame")
	barsRow.Name = "WeaponBarsRow"
	barsRow.LayoutOrder = 3
	barsRow.Size = UDim2.fromOffset(0, 28)
	barsRow.AutomaticSize = Enum.AutomaticSize.X
	barsRow.BackgroundTransparency = 1
	barsRow.Parent = mainFrame

	local barsLayout = Instance.new("UIListLayout")
	barsLayout.FillDirection = Enum.FillDirection.Horizontal
	barsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	barsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	barsLayout.Padding = UDim.new(0, 8)
	barsLayout.Parent = barsRow

	-- Dragging logic
	local dragging = false
	local activeDragInput = nil
	local dragStart, startPos
	Core.Connect(mainFrame.InputBegan, function(input)
		if cfg.LockPosition then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			activeDragInput = input
			dragStart = input.Position
			startPos = mainFrame.Position
		end
	end)
	Core.Connect(UserInputService.InputChanged, function(input)
		if not dragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement
			or (input.UserInputType == Enum.UserInputType.Touch and input == activeDragInput) then
			local delta = input.Position - dragStart
			local nx, ny = clampHudPosition(startPos.X.Offset + delta.X, startPos.Y.Offset + delta.Y, mainFrame.AbsoluteSize)
			mainFrame.Position = UDim2.fromOffset(nx, ny)
		end
	end)
	Core.Connect(UserInputService.InputEnded, function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1
			or (input.UserInputType == Enum.UserInputType.Touch and input == activeDragInput)) then
			dragging = false
			activeDragInput = nil
			cfg.PosX = mainFrame.Position.X.Offset
			cfg.PosY = mainFrame.Position.Y.Offset
			saveCfg()
		end
	end)

	-- Pool 4 weapon slot widgets (Melee, Fruit, Sword, Gun)
	local BAR_COLOR_EQUIPPED = Color3.fromRGB(92, 255, 145)
	local BAR_COLOR_DEFAULT = Color3.fromRGB(245, 200, 75)
	local LABEL_COLOR_EQUIPPED = Color3.fromRGB(92, 255, 145)
	local LABEL_COLOR_DEFAULT = Color3.fromRGB(230, 234, 240)
	local TRACK_BG = Color3.fromRGB(20, 22, 26)

	local slotPool = {}
	for i, cat in ipairs(TOOL_CATEGORIES) do
		local slotFrame = Instance.new("Frame")
		slotFrame.Name = "Slot_" .. cat.Name
		slotFrame.LayoutOrder = i
		slotFrame.Size = UDim2.fromOffset(86, 28)
		slotFrame.BackgroundTransparency = 1
		slotFrame.Visible = false
		slotFrame.Parent = barsRow

		local track = Instance.new("Frame")
		track.Name = "Track"
		track.Position = UDim2.fromOffset(0, 2)
		track.Size = UDim2.new(1, 0, 0, 9)
		track.BackgroundColor3 = TRACK_BG
		track.BorderSizePixel = 0
		track.ClipsDescendants = true
		track.Parent = slotFrame

		local trackCorner = Instance.new("UICorner")
		trackCorner.CornerRadius = UDim.new(1, 0)
		trackCorner.Parent = track

		local fill = Instance.new("Frame")
		fill.Name = "Fill"
		fill.Size = UDim2.fromScale(1, 1)
		fill.BackgroundColor3 = BAR_COLOR_DEFAULT
		fill.BorderSizePixel = 0
		fill.Parent = track

		local fillCorner = Instance.new("UICorner")
		fillCorner.CornerRadius = UDim.new(1, 0)
		fillCorner.Parent = fill

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "Label"
		nameLbl.Position = UDim2.fromOffset(0, 14)
		nameLbl.Size = UDim2.new(1, 0, 0, 14)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = Enum.Font.GothamSemibold
		nameLbl.TextSize = 11
		nameLbl.TextColor3 = LABEL_COLOR_DEFAULT
		nameLbl.TextStrokeTransparency = 0.25
		nameLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
		nameLbl.Text = cat.Name
		nameLbl.Parent = slotFrame

		slotPool[cat.Slot] = {
			Frame = slotFrame,
			Fill = fill,
			Label = nameLbl,
			LastVisible = false,
			LastRatio = -1,
			LastEquipped = nil,
		}
	end

	-- UI Tab Controls
	Components.Toggle(tab, Core, "Hiện bảng hồi chiêu (HUD)", "Hiện thanh hồi chiêu ngang & trạng thái combo trên màn hình", cfg.Enabled, function(v)
		cfg.Enabled = v
		screenGui.Enabled = v
		saveCfg()
	end)

	Components.Toggle(tab, Core, "Khóa vị trí bảng HUD", "Khóa vị trí bảng HUD để không kéo nhầm khi PvP", cfg.LockPosition, function(v)
		cfg.LockPosition = v
		saveCfg()
	end)

	Components.Button(tab, Core, "Đặt lại vị trí bảng HUD", "Đưa bảng HUD về vị trí mặc định ở giữa phía dưới", function()
		cfg.PosX = -1
		cfg.PosY = -1
		local dx, dy = getDefaultPosition(mainFrame.AbsoluteSize)
		mainFrame.Position = UDim2.fromOffset(dx, dy)
		saveCfg()
	end)

	local lastTitleText = ""
	local lastSubText = ""
	local lastTitleColor = nil
	local lastUpdateAt = 0

	Core.Connect(RunService.RenderStepped, function()
		if Core.State.Disposed or not cfg.Enabled then
			return
		end
		local now = os.clock()
		if (now - lastUpdateAt) < 0.03 then
			return
		end
		lastUpdateAt = now

		-- 1. Cập nhật trạng thái Combo (IDLE / đang dùng chiêu nào / chờ làm gì tiếp theo)
		local genv = type(getgenv) == "function" and getgenv() or nil
		local hudState = genv and genv.__ZEN_COMBO_HUD_STATE or nil
		local isRunning = (type(hudState) == "table" and hudState.Running == true) or (genv and genv.__ZEN_COMBO_RUNNING == true)
		local nextTitle = (type(hudState) == "table" and hudState.Title) or (isRunning and "COMBO RUNNING" or "IDLE")
		local nextSub = (type(hudState) == "table" and hudState.Sub) or (isRunning and "" or "READY")
		local nextTitleCol = isRunning and Color3.fromRGB(92, 255, 145) or Color3.fromRGB(245, 247, 250)

		if lastTitleText ~= nextTitle then
			lastTitleText = nextTitle
			titleLbl.Text = nextTitle
		end
		if lastTitleColor ~= nextTitleCol then
			lastTitleColor = nextTitleCol
			titleLbl.TextColor3 = nextTitleCol
		end
		if lastSubText ~= nextSub then
			lastSubText = nextSub
			subLbl.Text = nextSub
			subLbl.Visible = (#nextSub > 0)
		end

		-- 2. Cập nhật các thanh hồi chiêu theo vũ khí đang có
		local playerGui = localPlr:FindFirstChildOfClass("PlayerGui")
		local mainGui = playerGui and playerGui:FindFirstChild("Main")
		local skillsGui = mainGui and mainGui:FindFirstChild("Skills")

		local weapons = getWeaponsByCategory(localPlr)
		local activeSlots = {}
		for _, w in ipairs(weapons) do
			local slotIdx = w.Category.Slot
			activeSlots[slotIdx] = true
			local widget = slotPool[slotIdx]
			if widget then
				if not widget.LastVisible then
					widget.LastVisible = true
					widget.Frame.Visible = true
				end
				local ratio = computeWeaponFillRatio(skillsGui, w.Tool.Name, w.Category.DefaultKeys)
				if math.abs(ratio - widget.LastRatio) >= 0.005 then
					widget.LastRatio = ratio
					widget.Fill.Size = UDim2.fromScale(ratio, 1)
				end
				if widget.LastEquipped ~= w.Equipped then
					widget.LastEquipped = w.Equipped
					widget.Fill.BackgroundColor3 = w.Equipped and BAR_COLOR_EQUIPPED or BAR_COLOR_DEFAULT
					widget.Label.TextColor3 = w.Equipped and LABEL_COLOR_EQUIPPED or LABEL_COLOR_DEFAULT
				end
			end
		end

		for slotIdx, widget in pairs(slotPool) do
			if not activeSlots[slotIdx] and widget.LastVisible then
				widget.LastVisible = false
				widget.Frame.Visible = false
			end
		end
	end)

	Core.OnCleanup(function()
		if screenGui and screenGui.Parent then
			pcall(function() screenGui:Destroy() end)
		end
	end)

	Core.SetModuleStatus("CooldownHUD", true, "Đã tải v2 (Thanh Hồi Chiêu Ngang)")
end

return CooldownHUD
