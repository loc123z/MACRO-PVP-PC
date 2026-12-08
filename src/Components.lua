--[[
    ZEN AUTO COMBO - Components.lua (WindUI Adapter)
    Trách nhiệm: Chuyển toàn bộ API control của Zen Hub (Section, Toggle, Slider, Dropdown,
    Input, Keybind, Button, DualButtons, Paragraph, Notify) sang WindUI,
    đồng thời giữ nguyên chữ ký gọi, :Set(val, silent), :Refresh(), :Update() và Dynamic Container.
]]

local UserInputService = game:GetService("UserInputService")

local Components = {}

local function normalizeDropdownValue(val)
	if type(val) == "table" then
		return val.Value or val.Title or val.Name or val[1]
	end
	return val
end

local function findScrollingFrame(obj, depth, visited)
	if depth > 4 or type(obj) ~= "table" then
		return nil
	end
	visited = visited or {}
	if visited[obj] then
		return nil
	end
	visited[obj] = true

	for _, v in pairs(obj) do
		if typeof(v) == "Instance" and v:IsA("ScrollingFrame") then
			return v
		end
	end
	for _, v in pairs(obj) do
		if type(v) == "table" then
			local found = findScrollingFrame(v, depth + 1, visited)
			if found then
				return found
			end
		end
	end
	return nil
end

function Components.CreateTabProxy(windTab)
	local proxy = {
		_windTab = windTab,
		_currentSection = nil,
		_dynamicContainer = nil,
		_sectionCount = 0,
	}

	function proxy:GetSection()
		if self._currentSection then
			return self._currentSection
		end
		if self._windTab and type(self._windTab.Section) == "function" then
			self._sectionCount += 1
			local ok, sec = pcall(function()
				return self._windTab:Section({
					Title = "Điều Khiển",
					Icon = "layers",
					Opened = true,
				})
			end)
			if ok and sec then
				self._currentSection = sec
				return sec
			end
		end
		return self._windTab
	end

	function proxy:GetContainer()
		if self._dynamicContainer and self._dynamicContainer.Parent then
			return self._dynamicContainer
		end

		local scroll = nil
		if self._windTab then
			local candidates = {
				self._windTab.ScrollingFrame,
				self._windTab.Container,
				self._windTab.Main,
			}
			for _, cand in ipairs(candidates) do
				if typeof(cand) == "Instance" then
					if cand:IsA("ScrollingFrame") then
						scroll = cand
						break
					end
					local inner = cand:FindFirstChildWhichIsA("ScrollingFrame", true)
					if inner then
						scroll = inner
						break
					end
				end
			end
			if not scroll then
				scroll = findScrollingFrame(self._windTab, 0)
			end
		end

		if not scroll then
			return nil
		end

		local holder = scroll:FindFirstChild("ZenDynamicHolder")
		if not holder then
			holder = Instance.new("Frame")
			holder.Name = "ZenDynamicHolder"
			holder.Size = UDim2.new(1, 0, 0, 0)
			holder.AutomaticSize = Enum.AutomaticSize.Y
			holder.BackgroundTransparency = 1
			holder.LayoutOrder = 9999
			holder.Parent = scroll

			local layout = Instance.new("UIListLayout")
			layout.Padding = UDim.new(0, 8)
			layout.SortOrder = Enum.SortOrder.LayoutOrder
			layout.Parent = holder
		end

		self._dynamicContainer = holder
		return holder
	end

	function proxy:ClearDynamicCards()
		local container = self:GetContainer()
		if not container then
			return
		end
		for _, child in ipairs(container:GetChildren()) do
			if typeof(child) == "Instance" and child:GetAttribute("ZenDynamic") == true then
				pcall(function()
					child:Destroy()
				end)
			end
		end
	end

	return proxy
end

local function resolveSection(tabOrProxy)
	if type(tabOrProxy) == "table" then
		if type(tabOrProxy.GetSection) == "function" then
			return tabOrProxy:GetSection()
		end
		if tabOrProxy._container then
			return tabOrProxy._container
		end
	end
	return tabOrProxy
end

function Components.Notify(Library, Core, title, content, duration, icon)
	if not Library or type(Library.Notify) ~= "function" then
		return
	end
	Core.SafeCall("Components.Notify", function()
		Library:Notify({
			Title = tostring(title or "Zen Hub"),
			Content = tostring(content or ""),
			Duration = tonumber(duration) or 4,
			Icon = icon or "info",
		})
	end)
end

function Components.Section(tabOrProxy, Core, title, icon, forceOpen)
	if type(tabOrProxy) == "table" and tabOrProxy._windTab and type(tabOrProxy._windTab.Section) == "function" then
		tabOrProxy._sectionCount = (tabOrProxy._sectionCount or 0) + 1
		-- Chỉ mở sẵn Section đầu tiên trong mỗi tab để tránh WindUI render/layout hàng nghìn instance cùng lúc
		local shouldOpen = (forceOpen ~= nil) and (forceOpen == true) or (tabOrProxy._sectionCount == 1)
		local ok, sec = Core.SafeCall("Components.Section", function()
			return tabOrProxy._windTab:Section({
				Title = tostring(title or "MỤC"),
				Icon = icon or "layers",
				Opened = shouldOpen,
			})
		end)
		if ok and sec then
			tabOrProxy._currentSection = sec
			return sec
		end
	end
	return nil
end

function Components.Divider(tabOrProxy, Core, _title)
	local sec = resolveSection(tabOrProxy)
	if sec and type(sec.Divider) == "function" then
		Core.SafeCall("Components.Divider", function()
			sec:Divider()
		end)
	end
	return nil
end

function Components.Label(tabOrProxy, Core, text)
	local p = Components.Paragraph(tabOrProxy, Core, tostring(text or ""), "")
	if p then
		function p:Set(txt)
			p:Update(tostring(txt or ""), "")
		end
	end
	return p
end

function Components.Paragraph(tabOrProxy, Core, title, desc)
	local sec = resolveSection(tabOrProxy)
	if not sec then
		return nil
	end
	local obj = nil
	if type(sec.Paragraph) == "function" then
		local ok, res = Core.SafeCall("Components.Paragraph", function()
			return sec:Paragraph({
				Title = tostring(title or ""),
				Desc = tostring(desc or ""),
			})
		end)
		if ok then
			obj = res
		end
	end
	if not obj and type(sec.Button) == "function" then
		local ok, res = Core.SafeCall("Components.ParagraphFallback", function()
			return sec:Button({
				Title = tostring(title or ""),
				Desc = tostring(desc or ""),
				Icon = "text",
				Callback = function() end,
			})
		end)
		if ok then
			obj = res
		end
	end

	local wrapper = {
		_raw = obj,
		_lastTitle = tostring(title or ""),
		_lastDesc = tostring(desc or ""),
	}
	function wrapper:Update(newTitle, newDesc)
		local t = tostring(newTitle or "")
		local d = tostring(newDesc or "")
		if not self._raw then
			return
		end
		if t == self._lastTitle and d == self._lastDesc then
			return
		end
		local titleChanged = (t ~= self._lastTitle)
		local descChanged = (d ~= self._lastDesc)
		self._lastTitle = t
		self._lastDesc = d
		pcall(function()
			if titleChanged and type(self._raw.SetTitle) == "function" then
				self._raw:SetTitle(t)
			end
			if descChanged and type(self._raw.SetDesc) == "function" then
				self._raw:SetDesc(d)
			end
			if type(self._raw.Update) == "function" then
				self._raw:Update(t, d)
			end
		end)
	end
	function wrapper:Set(newTitle, newDesc)
		self:Update(newTitle, newDesc)
	end
	return wrapper
end

function Components.UpdateParagraph(paragraphObj, Core, title, desc)
	if not paragraphObj then
		return
	end
	Core.SafeCall("Components.UpdateParagraph", function()
		if type(paragraphObj.Update) == "function" then
			paragraphObj:Update(tostring(title or ""), tostring(desc or ""))
		elseif type(paragraphObj.Set) == "function" then
			paragraphObj:Set(tostring(title or ""), tostring(desc or ""))
		end
	end)
end

function Components.DualButtons(tabOrProxy, Core, leftSpec, rightSpec)
	local leftBtn = nil
	local rightBtn = nil
	if leftSpec then
		leftBtn = Components.Button(
			tabOrProxy,
			Core,
			tostring(leftSpec.Text or leftSpec.Title or "Trái"),
			tostring(leftSpec.Desc or ""),
			leftSpec.Callback
		)
	end
	if rightSpec then
		rightBtn = Components.Button(
			tabOrProxy,
			Core,
			tostring(rightSpec.Text or rightSpec.Title or "Phải"),
			tostring(rightSpec.Desc or ""),
			rightSpec.Callback
		)
	end
	return { Left = leftBtn, Right = rightBtn }
end

function Components.Button(tabOrProxy, Core, title, desc, callback)
	local sec = resolveSection(tabOrProxy)
	if not sec or type(sec.Button) ~= "function" then
		return nil
	end
	local ok, obj = Core.SafeCall("Components.Button", function()
		return sec:Button({
			Title = tostring(title or "Nút bấm"),
			Desc = tostring(desc or ""),
			Callback = function()
				if type(callback) == "function" then
					Core.SafeCall("Button:" .. tostring(title), callback)
				end
			end,
		})
	end)
	return ok and obj or nil
end

function Components.Toggle(tabOrProxy, Core, title, desc, defaultValue, callback)
	local sec = resolveSection(tabOrProxy)
	if not sec or type(sec.Toggle) ~= "function" then
		return nil
	end
	local silentGuard = false
	local state = defaultValue == true
	local ok, raw = Core.SafeCall("Components.Toggle", function()
		return sec:Toggle({
			Title = tostring(title or "Bật/Tắt"),
			Desc = tostring(desc or ""),
			Value = state,
			Callback = function(val)
				state = val == true
				if silentGuard then
					return
				end
				if type(callback) == "function" then
					Core.SafeCall("Toggle:" .. tostring(title), callback, state)
				end
			end,
		})
	end)
	if not ok or not raw then
		return nil
	end

	local wrapper = { _raw = raw }
	function wrapper:Set(val, silent)
		local target = val == true
		state = target
		silentGuard = (silent == true)
		pcall(function()
			if type(raw.Set) == "function" then
				raw:Set(target)
			elseif type(raw.SetValue) == "function" then
				raw:SetValue(target)
			end
		end)
		silentGuard = false
		if not silent and type(callback) == "function" then
			-- WindUI Set may or may not trigger Callback; no extra call needed if it does,
			-- but silent=true guarantees suppression.
		end
	end
	function wrapper:Get()
		return state
	end
	return wrapper
end

function Components.Dropdown(tabOrProxy, Core, title, desc, values, defaultValue, callback)
	local sec = resolveSection(tabOrProxy)
	if not sec or type(sec.Dropdown) ~= "function" then
		return nil
	end
	local silentGuard = false
	local current = defaultValue
	local currentValues = values or {}

	local ok, raw = Core.SafeCall("Components.Dropdown", function()
		return sec:Dropdown({
			Title = tostring(title or "Danh sách"),
			Desc = tostring(desc or ""),
			Values = currentValues,
			Value = defaultValue,
			Callback = function(val)
				local clean = normalizeDropdownValue(val)
				current = clean
				if silentGuard then
					return
				end
				if type(callback) == "function" then
					Core.SafeCall("Dropdown:" .. tostring(title), callback, clean)
				end
			end,
		})
	end)
	if not ok or not raw then
		return nil
	end

	local wrapper = { _raw = raw }
	function wrapper:Set(val, silent)
		current = val
		silentGuard = (silent == true)
		pcall(function()
			if type(raw.Select) == "function" then
				raw:Select(val)
			elseif type(raw.Set) == "function" then
				raw:Set(val)
			elseif type(raw.SetValue) == "function" then
				raw:SetValue(val)
			end
		end)
		silentGuard = false
	end
	function wrapper:Refresh(newValues, keepCurrent)
		currentValues = newValues or {}
		silentGuard = true
		pcall(function()
			if type(raw.Refresh) == "function" then
				raw:Refresh(currentValues)
			end
		end)
		if not keepCurrent and #currentValues > 0 then
			self:Set(currentValues[1], true)
		end
		silentGuard = false
	end
	function wrapper:Get()
		return current
	end
	return wrapper
end

function Components.Slider(tabOrProxy, Core, title, desc, minVal, maxVal, defaultVal, step, callback)
	local sec = resolveSection(tabOrProxy)
	if not sec or type(sec.Slider) ~= "function" then
		return nil
	end
	local silentGuard = false
	local current = tonumber(defaultVal) or tonumber(minVal) or 0
	local ok, raw = Core.SafeCall("Components.Slider", function()
		return sec:Slider({
			Title = tostring(title or "Thanh trượt"),
			Desc = tostring(desc or ""),
			Value = {
				Min = tonumber(minVal) or 0,
				Max = tonumber(maxVal) or 100,
				Default = current,
			},
			Step = tonumber(step) or 1,
			Callback = function(val)
				local num = tonumber(val) or current
				current = num
				if silentGuard then
					return
				end
				if type(callback) == "function" then
					Core.SafeCall("Slider:" .. tostring(title), callback, num)
				end
			end,
		})
	end)
	if not ok or not raw then
		return nil
	end

	local wrapper = { _raw = raw }
	function wrapper:Set(val, silent)
		local num = tonumber(val) or current
		current = num
		silentGuard = (silent == true)
		pcall(function()
			if type(raw.Set) == "function" then
				raw:Set(num)
			elseif type(raw.SetValue) == "function" then
				raw:SetValue(num)
			end
		end)
		silentGuard = false
	end
	function wrapper:Get()
		return current
	end
	return wrapper
end

function Components.Input(tabOrProxy, Core, title, desc, placeholder, defaultVal, callback)
	local sec = resolveSection(tabOrProxy)
	if not sec or type(sec.Input) ~= "function" then
		return nil
	end
	local silentGuard = false
	local current = tostring(defaultVal or "")
	local ok, raw = Core.SafeCall("Components.Input", function()
		return sec:Input({
			Title = tostring(title or "Ô nhập"),
			Desc = tostring(desc or ""),
			Placeholder = tostring(placeholder or ""),
			Value = current,
			Callback = function(val)
				current = tostring(val or "")
				if silentGuard then
					return
				end
				if type(callback) == "function" then
					Core.SafeCall("Input:" .. tostring(title), callback, current)
				end
			end,
		})
	end)
	if not ok or not raw then
		return nil
	end

	local wrapper = { _raw = raw }
	function wrapper:Set(val, silent)
		current = tostring(val or "")
		silentGuard = (silent == true)
		pcall(function()
			if type(raw.Set) == "function" then
				raw:Set(current)
			elseif type(raw.SetValue) == "function" then
				raw:SetValue(current)
			end
		end)
		silentGuard = false
	end
	function wrapper:Get()
		return current
	end
	return wrapper
end

function Components.Keybind(tabOrProxy, Core, title, desc, defaultKey, callback)
	local sec = resolveSection(tabOrProxy)
	if not sec then
		return nil
	end
	local currentKey = tostring(defaultKey or "Insert")
	local listening = false

	if type(sec.Keybind) == "function" then
		local ok, raw = Core.SafeCall("Components.Keybind", function()
			return sec:Keybind({
				Title = tostring(title or "Phím tắt"),
				Desc = tostring(desc or ""),
				Value = currentKey,
				Callback = function(key)
					local keyStr = typeof(key) == "EnumItem" and key.Name or tostring(key or currentKey)
					currentKey = keyStr
					if type(callback) == "function" then
						Core.SafeCall("Keybind:" .. tostring(title), callback, keyStr)
					end
				end,
			})
		end)
		if ok and raw then
			local wrapper = { _raw = raw }
			function wrapper:Set(k)
				currentKey = tostring(k or "None")
				pcall(function()
					if type(raw.Set) == "function" then
						raw:Set(currentKey)
					end
				end)
			end
			return wrapper
		end
	end

	-- Fallback: Button + UserInputService listener
	local btnObj = nil
	btnObj = Components.Button(
		tabOrProxy,
		Core,
		tostring(title or "Phím tắt") .. " [" .. currentKey .. "]",
		tostring(desc or "") .. " (Nhấn để đổi phím)",
		function()
			listening = true
			if btnObj and type(btnObj.SetTitle) == "function" then
				pcall(function()
					btnObj:SetTitle(tostring(title or "Phím tắt") .. " [Nhấn phím...]")
				end)
			end
		end
	)

	Core.Connect(UserInputService.InputBegan, function(input, processed)
		if processed then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end
		if listening then
			listening = false
			currentKey = (input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.Escape)
				and "None"
				or input.KeyCode.Name
			if btnObj and type(btnObj.SetTitle) == "function" then
				pcall(function()
					btnObj:SetTitle(tostring(title or "Phím tắt") .. " [" .. currentKey .. "]")
				end)
			end
			if type(callback) == "function" then
				Core.SafeCall("Keybind:" .. tostring(title), callback, currentKey)
			end
		elseif currentKey ~= "None" and input.KeyCode.Name == currentKey then
			if type(callback) == "function" then
				Core.SafeCall("Keybind:" .. tostring(title), callback, currentKey)
			end
		end
	end)

	return {
		Set = function(_, k)
			currentKey = tostring(k or "None")
			if btnObj and type(btnObj.SetTitle) == "function" then
				pcall(function()
					btnObj:SetTitle(tostring(title or "Phím tắt") .. " [" .. currentKey .. "]")
				end)
			end
		end,
	}
end

return Components
