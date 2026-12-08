--[[
    ZEN HUB - CustomComboBuilder.lua
    Trách nhiệm: Trình tạo Combo Macro động (Khối Chiêu BLOCK 1..N + Hành Động Phụ) bằng tiếng Việt trên ZenUI.
    Lưu cấu hình tại ZenHub/customcombo_builder_v3.json và đồng bộ sang AutoCombo qua __ZEN_APPLY_CUSTOM_COMBO.
]]

local CustomComboBuilder = {}

local CONFIG_PATH = "ZenHub/customcombo_builder_v3.json"

local WEAPON_OPTIONS = {
    "Melee",
    "Fruit",
    "Sword",
    "Gun",
}

local SKILL_OPTIONS = {
    "M1",
    "Z",
    "X",
    "C",
    "V",
    "F",
}

local MODE_OPTIONS = {
    "CHẠM",
    "HOLD",
}

local BACKUP_OPTIONS = {
    "Không Có",
    "Melee:Z",
    "Melee:X",
    "Melee:C",
    "Fruit:Z",
    "Fruit:X",
    "Sword:Z",
    "Sword:X",
    "Gun:Z",
    "Gun:X",
}

local function createDefaultSlot(index)
    return {
        Name = "Combo Slot " .. tostring(index),
        ExtraActions = {
            SoruAim = false,
            RaceV3 = false,
            BlockM1 = false,
        },
        Blocks = {},
    }
end

local function createDefaultBlock()
    return {
        Enabled = true,
        Mode = "CHẠM",
        Hold = 0.5,
        Weapon = "Melee",
        Skill = "Z",
        Jumps = 0,
        Backup = "Không Có",
        Delay = 0.08,
        soruAim = false,
        raceV3 = false,
        m1 = false,
    }
end

local function normalizeBlock(raw)
    local b = createDefaultBlock()
    if type(raw) ~= "table" then
        return b
    end
    b.Enabled = raw.Enabled ~= false
    b.Mode = (raw.Mode == "HOLD") and "HOLD" or "CHẠM"
    b.Hold = math.clamp(tonumber(raw.Hold) or 0.5, 0.1, 4.0)
    b.Weapon = table.find(WEAPON_OPTIONS, raw.Weapon) and raw.Weapon or "Melee"
    b.Skill = table.find(SKILL_OPTIONS, raw.Skill) and raw.Skill or "Z"
    b.Jumps = math.clamp(math.floor((tonumber(raw.Jumps) or 0) + 0.5), 0, 3)
    b.Backup = table.find(BACKUP_OPTIONS, raw.Backup) and raw.Backup or "Không Có"
    b.Delay = math.clamp(tonumber(raw.Delay) or 0.08, 0.02, 4.00)
    b.soruAim = (raw.soruAim == true) or (raw.SoruAim == true)
    b.raceV3 = (raw.raceV3 == true) or (raw.RaceV3 == true)
    b.m1 = (raw.m1 == true) or (raw.M1 == true)
    return b
end

local function normalizeSlot(raw, index)
    local s = createDefaultSlot(index)
    if type(raw) ~= "table" then
        return s
    end
    if type(raw.Name) == "string" and #raw.Name > 0 then
        s.Name = raw.Name
    end
    if type(raw.ExtraActions) == "table" then
        s.ExtraActions.SoruAim = raw.ExtraActions.SoruAim == true
        s.ExtraActions.RaceV3 = raw.ExtraActions.RaceV3 == true
        s.ExtraActions.BlockM1 = raw.ExtraActions.BlockM1 == true
    end
    if type(raw.Blocks) == "table" then
        for _, blk in ipairs(raw.Blocks) do
            table.insert(s.Blocks, normalizeBlock(blk))
        end
    end
    return s
end

local function formatStepToken(block)
    local weapon = block.Weapon or "Melee"
    local keyToken = block.Skill or "Z"
    if block.Mode == "HOLD" and keyToken ~= "M1" then
        local holdSec = math.max(0.1, tonumber(block.Hold) or 0.5)
        return string.format("%s:%s:%.1f", weapon, keyToken, holdSec)
    end
    return string.format("%s:%s", weapon, keyToken)
end

local function markDynamic(obj)
    if type(obj) == "table" and obj.Frame and type(obj.Frame.SetAttribute) == "function" then
        obj.Frame:SetAttribute("ZenDynamic", true)
    end
    return obj
end

function CustomComboBuilder.Build(tabOrProxy, ctx)
    local Core = ctx.Core
    local Components = ctx.Components
    local Library = ctx.WindUI or ctx.Library
    local ComboShare = ctx.ComboShare

    local tab = (type(tabOrProxy) == "table" and tabOrProxy._container) or tabOrProxy

    local cfg = {
        ConfigVersion = 4,
        ActiveSlot = 0,
        Slots = {},
    }

    local okLoad, saved = Core.SafeReadJson(CONFIG_PATH, nil)
    if okLoad and type(saved) == "table" and type(saved.Slots) == "table" then
        local ver = tonumber(saved.ConfigVersion)
        if ver == 4 then
            for i = 1, #saved.Slots do
                if type(saved.Slots[i]) == "table" then
                    table.insert(cfg.Slots, normalizeSlot(saved.Slots[i], #cfg.Slots + 1))
                end
            end
            if #cfg.Slots > 0 then
                cfg.ActiveSlot = math.clamp(math.floor(tonumber(saved.ActiveSlot) or 1), 1, #cfg.Slots)
            end
        elseif ver == 3 then
            -- Di chuyển từ v3: chỉ giữ lại các slot thực sự có khối chiêu
            for i = 1, #saved.Slots do
                local s = saved.Slots[i]
                if type(s) == "table" and type(s.Blocks) == "table" and #s.Blocks > 0 then
                    table.insert(cfg.Slots, normalizeSlot(s, #cfg.Slots + 1))
                end
            end
            if #cfg.Slots > 0 then
                cfg.ActiveSlot = 1
            end
        end
    end

    local function getActiveSlot()
        if #cfg.Slots == 0 then
            cfg.ActiveSlot = 0
            return nil, 0
        end
        local idx = math.clamp(math.floor(tonumber(cfg.ActiveSlot) or 1), 1, #cfg.Slots)
        cfg.ActiveSlot = idx
        return cfg.Slots[idx], idx
    end

    local function saveCfg()
        cfg.ConfigVersion = 4
        Core.SafeWriteJson(CONFIG_PATH, cfg)
    end

    local function buildSequencePayload(slot)
        local tokens = {}
        local perStepDelays = {}
        local stepMetas = {}
        local extra = slot.ExtraActions or {}

        local function pushStep(token, delayVal, meta)
            table.insert(tokens, token)
            table.insert(perStepDelays, delayVal)
            table.insert(stepMetas, meta)
        end

        for i, block in ipairs(slot.Blocks) do
            if block.Enabled ~= false then
                local delayVal = tonumber(block.Delay) or 0.08
                pushStep(formatStepToken(block), delayVal, {
                    Type = "SkillBlock",
                    BlockIndex = i,
                    Weapon = block.Weapon,
                    Skill = block.Skill,
                    Mode = block.Mode,
                    Hold = block.Hold,
                    Jumps = tonumber(block.Jumps) or 0,
                    Backup = block.Backup or "Không Có",
                    Delay = delayVal,
                    soruAim = (extra.SoruAim == true) and (block.soruAim == true),
                    raceV3 = (extra.RaceV3 == true) and (block.raceV3 == true),
                    m1 = (extra.BlockM1 == true) and (block.m1 == true),
                })
            end
        end

        local seqText = table.concat(tokens, ", ")
        local blockMeta = {
            SlotIndex = cfg.ActiveSlot,
            SlotName = slot.Name,
            ExtraActions = {
                SoruAim = extra.SoruAim == true,
                RaceV3 = extra.RaceV3 == true,
                BlockM1 = extra.BlockM1 == true,
            },
            Steps = stepMetas,
            Delays = perStepDelays,
            Backup = stepMetas,
            Jumps = stepMetas,
        }

        return seqText, perStepDelays, blockMeta
    end

    local slotStatusCard
    local soruAimToggle
    local raceV3Toggle
    local blockM1Toggle

    local function refreshSlotStatusCard()
        if not slotStatusCard then
            return
        end
        local slot, idx = getActiveSlot()
        if not slot then
            Components.UpdateParagraph(
                slotStatusCard,
                Core,
                "Chưa Có Combo Nào (0/0)",
                "Nhấn '+ Thêm Slot Combo' bên dưới để tạo combo mới và đặt tên."
            )
            return
        end
        local enabledCount = 0
        for _, b in ipairs(slot.Blocks) do
            if b.Enabled ~= false then
                enabledCount += 1
            end
        end
        local extras = {}
        if slot.ExtraActions.SoruAim then table.insert(extras, "SORU AIM") end
        if slot.ExtraActions.RaceV3 then table.insert(extras, "RACE V3") end
        if slot.ExtraActions.BlockM1 then table.insert(extras, "BLOCK M1") end
        local extraText = (#extras > 0) and table.concat(extras, " • ") or "Không có"

        local seqText = buildSequencePayload(slot)
        local previewText = (#seqText > 0) and seqText or "(Chưa có khối chiêu nào đang bật)"

        Components.UpdateParagraph(
            slotStatusCard,
            Core,
            string.format("Combo %d/%d: %s", idx, #cfg.Slots, tostring(slot.Name)),
            string.format("Khối bật: %d/%d | Phụ: %s\nChuỗi: %s", enabledCount, #slot.Blocks, extraText, previewText)
        )
    end

    local function syncToAutoCombo(showNotify)
        local slot, idx = getActiveSlot()
        if not slot then
            if showNotify then
                Components.Notify(Library, Core, "Tạo Combo Riêng", "Chưa có combo nào! Hãy nhấn '+ Thêm Slot Combo' để tạo mới.", 3)
            end
            return
        end
        local seqText, perStepDelays, blockMeta = buildSequencePayload(slot)
        if #seqText == 0 then
            if showNotify then
                Components.Notify(Library, Core, "Tạo Combo Riêng", "Combo '" .. tostring(slot.Name) .. "' chưa có khối chiêu hoặc hành động phụ nào đang bật!", 3)
            end
            return
        end

        local genv = type(getgenv) == "function" and getgenv() or {}
        genv.__ZEN_CUSTOM_STEP_DELAYS = perStepDelays
        genv.__ZEN_CUSTOM_BLOCK_META = blockMeta
        if type(genv.__ZEN_APPLY_CUSTOM_COMBO) == "function" then
            genv.__ZEN_APPLY_CUSTOM_COMBO(seqText, perStepDelays, blockMeta)
        end

        if showNotify then
            Components.Notify(
                Library,
                Core,
                "Tạo Combo Riêng",
                string.format("Đã áp dụng Slot %d (%s) với %d bước vào Combo!", idx, tostring(slot.Name), #perStepDelays),
                3
            )
        end
    end

    local rebuildAllBlocks
    local extraRowRefreshers = {}

    local function refreshAllExtraRows()
        for _, fn in ipairs(extraRowRefreshers) do
            pcall(fn)
        end
    end

    local function clearDynamicCards()
        table.clear(extraRowRefreshers)
        if tab and type(tab.ClearDynamicCards) == "function" then
            pcall(function()
                tab:ClearDynamicCards()
            end)
        end
    end

    local function buildBlockCard(index)
        local slot = getActiveSlot()
        if not slot then
            return
        end
        local block = slot.Blocks[index]
        if not block then
            return
        end

        local parentScroll = (tab and type(tab.GetContainer) == "function" and tab:GetContainer()) or nil
        if not parentScroll then
            return
        end

        local DELAY_PRESETS = { 0.02, 0.05, 0.08, 0.12, 0.18, 0.25, 0.35, 0.50, 0.80, 1.20, 1.60, 2.00, 2.50, 3.00, 3.50, 4.00 }
        local HOLD_PRESETS = { 0.1, 0.2, 0.3, 0.5, 0.8, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0 }

        local function nextInList(list, curVal)
            for idx, v in ipairs(list) do
                if v == curVal then
                    return list[(idx % #list) + 1]
                end
            end
            return list[1]
        end

        local function nextNearest(list, curVal)
            local bestIdx = 1
            local bestDiff = math.huge
            for idx, v in ipairs(list) do
                local d = math.abs(v - (tonumber(curVal) or 0))
                if d < bestDiff then
                    bestDiff = d
                    bestIdx = idx
                end
            end
            return list[(bestIdx % #list) + 1]
        end

        local card = Instance.new("Frame")
        card.Name = "CompactSkillBlock_" .. tostring(index)
        card.Size = UDim2.new(1, 0, 0, 0)
        card.AutomaticSize = Enum.AutomaticSize.Y
        card.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
        card.BackgroundTransparency = 0.05
        card:SetAttribute("ZenDynamic", true)
        card.Parent = parentScroll

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 8)
        corner.Parent = card

        local stroke = Instance.new("UIStroke")
        stroke.Color = (block.Enabled ~= false) and Color3.fromRGB(244, 48, 61) or Color3.fromRGB(42, 42, 50)
        stroke.Thickness = 1
        stroke.Transparency = (block.Enabled ~= false) and 0.35 or 0.15
        stroke.Parent = card

        local pad = Instance.new("UIPadding")
        pad.PaddingTop = UDim.new(0, 6)
        pad.PaddingBottom = UDim.new(0, 6)
        pad.PaddingLeft = UDim.new(0, 8)
        pad.PaddingRight = UDim.new(0, 8)
        pad.Parent = card

        local listLayout = Instance.new("UIListLayout")
        listLayout.SortOrder = Enum.SortOrder.LayoutOrder
        listLayout.Padding = UDim.new(0, 4)
        listLayout.Parent = card

        -- Row 1: Header + Enable Toggle + Delete
        local row1 = Instance.new("Frame")
        row1.LayoutOrder = 1
        row1.Size = UDim2.new(1, 0, 0, 22)
        row1.BackgroundTransparency = 1
        row1.Parent = card

        local headerLbl = Instance.new("TextLabel")
        headerLbl.Size = UDim2.new(1, -96, 1, 0)
        headerLbl.BackgroundTransparency = 1
        headerLbl.Font = Enum.Font.GothamBold
        headerLbl.TextColor3 = Color3.fromRGB(242, 242, 244)
        headerLbl.TextSize = 11.5
        headerLbl.TextXAlignment = Enum.TextXAlignment.Left
        headerLbl.TextTruncate = Enum.TextTruncate.AtEnd
        headerLbl.Parent = row1

        local function updateHeader()
            local stText = (block.Enabled ~= false) and "BẬT" or "TẮT"
            headerLbl.Text = string.format("#%d • %s:%s [%s]", index, tostring(block.Weapon), tostring(block.Skill), stText)
            stroke.Color = (block.Enabled ~= false) and Color3.fromRGB(244, 48, 61) or Color3.fromRGB(42, 42, 50)
            stroke.Transparency = (block.Enabled ~= false) and 0.35 or 0.15
        end
        updateHeader()

        local toggleBtn = Instance.new("TextButton")
        toggleBtn.AnchorPoint = Vector2.new(1, 0.5)
        toggleBtn.Position = UDim2.new(1, -46, 0.5, 0)
        toggleBtn.Size = UDim2.fromOffset(42, 20)
        toggleBtn.BackgroundColor3 = (block.Enabled ~= false) and Color3.fromRGB(244, 48, 61) or Color3.fromRGB(38, 38, 46)
        toggleBtn.AutoButtonColor = false
        toggleBtn.Font = Enum.Font.GothamBold
        toggleBtn.Text = (block.Enabled ~= false) and "ON" or "OFF"
        toggleBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
        toggleBtn.TextSize = 10
        toggleBtn.Parent = row1
        local tc = Instance.new("UICorner")
        tc.CornerRadius = UDim.new(0, 6)
        tc.Parent = toggleBtn

        toggleBtn.MouseButton1Click:Connect(function()
            block.Enabled = not (block.Enabled ~= false)
            toggleBtn.BackgroundColor3 = block.Enabled and Color3.fromRGB(244, 48, 61) or Color3.fromRGB(38, 38, 46)
            toggleBtn.Text = block.Enabled and "ON" or "OFF"
            saveCfg()
            updateHeader()
            refreshSlotStatusCard()
            syncToAutoCombo(false)
        end)

        local delBtn = Instance.new("TextButton")
        delBtn.AnchorPoint = Vector2.new(1, 0.5)
        delBtn.Position = UDim2.new(1, 0, 0.5, 0)
        delBtn.Size = UDim2.fromOffset(42, 20)
        delBtn.BackgroundColor3 = Color3.fromHex("#3B1622")
        delBtn.AutoButtonColor = false
        delBtn.Font = Enum.Font.GothamBold
        delBtn.Text = "Xóa"
        delBtn.TextColor3 = Color3.fromHex("#FCA5A5")
        delBtn.TextSize = 10
        delBtn.Parent = row1
        local dc = Instance.new("UICorner")
        dc.CornerRadius = UDim.new(0, 6)
        dc.Parent = delBtn

        delBtn.MouseButton1Click:Connect(function()
            local removeIdx = nil
            for idx, blk in ipairs(slot.Blocks) do
                if blk == block then
                    removeIdx = idx
                    break
                end
            end
            if removeIdx then
                table.remove(slot.Blocks, removeIdx)
                saveCfg()
                refreshSlotStatusCard()
                syncToAutoCombo(false)
                task.defer(rebuildAllBlocks)
            end
        end)

        local function makeChipRow(order)
            local r = Instance.new("Frame")
            r.LayoutOrder = order
            r.Size = UDim2.new(1, 0, 0, 24)
            r.BackgroundTransparency = 1
            r.Parent = card
            local rl = Instance.new("UIListLayout")
            rl.FillDirection = Enum.FillDirection.Horizontal
            rl.VerticalAlignment = Enum.VerticalAlignment.Center
            rl.Padding = UDim.new(0, 4)
            rl.Parent = r
            return r
        end

        local function makeChip(parentRow, order, scaleW, text, onClick)
            local b = Instance.new("TextButton")
            b.LayoutOrder = order
            b.Size = UDim2.new(scaleW, -3, 1, 0)
            b.BackgroundColor3 = Color3.fromRGB(28, 28, 34)
            b.BackgroundTransparency = 0
            b.AutoButtonColor = false
            b.Font = Enum.Font.GothamMedium
            b.Text = text
            b.TextColor3 = Color3.fromRGB(228, 228, 233)
            b.TextSize = 10.5
            b.TextTruncate = Enum.TextTruncate.AtEnd
            b.Parent = parentRow
            local bc = Instance.new("UICorner")
            bc.CornerRadius = UDim.new(0, 6)
            bc.Parent = b
            local bs = Instance.new("UIStroke")
            bs.Color = Color3.fromRGB(48, 48, 58)
            bs.Thickness = 1
            bs.Parent = b
            b.MouseButton1Click:Connect(function()
                onClick(b)
            end)
            return b
        end

        -- Row 2: Mode | Weapon | Skill
        local row2 = makeChipRow(2)
        makeChip(row2, 1, 0.33, "Kiểu: " .. tostring(block.Mode), function(btn)
            block.Mode = nextInList(MODE_OPTIONS, block.Mode)
            btn.Text = "Kiểu: " .. tostring(block.Mode)
            saveCfg()
            refreshSlotStatusCard()
            syncToAutoCombo(false)
            task.defer(rebuildAllBlocks)
        end)
        makeChip(row2, 2, 0.34, "Vũ khí: " .. tostring(block.Weapon), function(btn)
            block.Weapon = nextInList(WEAPON_OPTIONS, block.Weapon)
            btn.Text = "Vũ khí: " .. tostring(block.Weapon)
            saveCfg()
            updateHeader()
            refreshSlotStatusCard()
            syncToAutoCombo(false)
        end)
        makeChip(row2, 3, 0.33, "Chiêu: " .. tostring(block.Skill), function(btn)
            block.Skill = nextInList(SKILL_OPTIONS, block.Skill)
            btn.Text = "Chiêu: " .. tostring(block.Skill)
            saveCfg()
            updateHeader()
            refreshSlotStatusCard()
            syncToAutoCombo(false)
        end)

        -- Row 3: Jumps | Backup | Delay | (Optional Hold)
        local row3 = makeChipRow(3)
        local isHold = (block.Mode == "HOLD")
        local wMain = isHold and 0.25 or 0.33
        local wMid = isHold and 0.25 or 0.34

        makeChip(row3, 1, wMain, "Nhảy: " .. tostring(tonumber(block.Jumps) or 0), function(btn)
            block.Jumps = ((tonumber(block.Jumps) or 0) + 1) % 4
            btn.Text = "Nhảy: " .. tostring(block.Jumps)
            saveCfg()
            syncToAutoCombo(false)
        end)
        makeChip(row3, 2, wMid, "Phụ: " .. tostring(block.Backup), function(btn)
            block.Backup = nextInList(BACKUP_OPTIONS, block.Backup)
            btn.Text = "Phụ: " .. tostring(block.Backup)
            saveCfg()
            syncToAutoCombo(false)
        end)
        makeChip(row3, 3, wMain, string.format("Trễ: %.2fs", tonumber(block.Delay) or 0.08), function(btn)
            block.Delay = nextNearest(DELAY_PRESETS, block.Delay)
            btn.Text = string.format("Trễ: %.2fs", block.Delay)
            saveCfg()
            syncToAutoCombo(false)
        end)
        if isHold then
            makeChip(row3, 4, 0.25, string.format("Giữ: %.1fs", tonumber(block.Hold) or 0.5), function(btn)
                block.Hold = nextNearest(HOLD_PRESETS, block.Hold)
                btn.Text = string.format("Giữ: %.1fs", block.Hold)
                saveCfg()
                refreshSlotStatusCard()
                syncToAutoCombo(false)
            end)
        end

        -- Row 4 (compact 20px mini-row): [Soru] [V3] [M1] (shown only when corresponding master toggle is ON)
        local rowExtra = Instance.new("Frame")
        rowExtra.LayoutOrder = 4
        rowExtra.Size = UDim2.new(1, 0, 0, 20)
        rowExtra.BackgroundTransparency = 1
        rowExtra.Parent = card
        local rowExtraLayout = Instance.new("UIListLayout")
        rowExtraLayout.FillDirection = Enum.FillDirection.Horizontal
        rowExtraLayout.VerticalAlignment = Enum.VerticalAlignment.Center
        rowExtraLayout.Padding = UDim.new(0, 4)
        rowExtraLayout.Parent = rowExtra

        local function makeMiniExtra(order, label, fieldName)
            local b = Instance.new("TextButton")
            b.LayoutOrder = order
            b.Size = UDim2.new(0.33, -3, 1, 0)
            b.AutoButtonColor = false
            b.Font = Enum.Font.GothamBold
            b.TextSize = 9.5
            b.TextTruncate = Enum.TextTruncate.AtEnd
            b.Parent = rowExtra
            local bc = Instance.new("UICorner")
            bc.CornerRadius = UDim.new(0, 5)
            bc.Parent = b
            local bs = Instance.new("UIStroke")
            bs.Thickness = 1
            bs.Parent = b

            local function paintMini()
                local active = block[fieldName] == true
                b.Text = active and (label .. " ✓") or label
                b.BackgroundColor3 = active and Color3.fromRGB(244, 48, 61) or Color3.fromRGB(24, 24, 30)
                b.BackgroundTransparency = active and 0.12 or 0
                b.TextColor3 = active and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(160, 162, 170)
                bs.Color = active and Color3.fromRGB(255, 77, 89) or Color3.fromRGB(46, 46, 56)
            end

            b.MouseButton1Click:Connect(function()
                block[fieldName] = not (block[fieldName] == true)
                paintMini()
                saveCfg()
                refreshSlotStatusCard()
                syncToAutoCombo(false)
            end)
            paintMini()
            return b, paintMini
        end

        local soruBtn, paintSoru = makeMiniExtra(1, "Soru", "soruAim")
        local v3Btn, paintV3 = makeMiniExtra(2, "V3", "raceV3")
        local m1Btn, paintM1 = makeMiniExtra(3, "M1", "m1")

        local function refreshThisExtraRow()
            local curSlot = getActiveSlot()
            local curExtra = curSlot.ExtraActions or {}
            local sOn = curExtra.SoruAim == true
            local vOn = curExtra.RaceV3 == true
            local mOn = curExtra.BlockM1 == true
            local countOn = (sOn and 1 or 0) + (vOn and 1 or 0) + (mOn and 1 or 0)

            soruBtn.Visible = sOn
            v3Btn.Visible = vOn
            m1Btn.Visible = mOn
            rowExtra.Visible = countOn > 0

            if countOn > 0 then
                local w = (countOn == 1 and 1) or (countOn == 2 and 0.5) or 0.33
                local pad = (countOn == 1) and 0 or -3
                soruBtn.Size = UDim2.new(w, pad, 1, 0)
                v3Btn.Size = UDim2.new(w, pad, 1, 0)
                m1Btn.Size = UDim2.new(countOn == 3 and 0.34 or w, pad, 1, 0)
            end
            paintSoru()
            paintV3()
            paintM1()
        end

        refreshThisExtraRow()
        table.insert(extraRowRefreshers, refreshThisExtraRow)
    end

    rebuildAllBlocks = function()
        clearDynamicCards()
        local slot = getActiveSlot()
        if slot then
            for i = 1, #slot.Blocks do
                buildBlockCard(i)
            end
        end
        refreshSlotStatusCard()
    end

    local pendingImportSlot = nil
    local shareStatusCard = nil
    local slotSelectorDropdown = nil
    local activeNewSlotGui = nil

    local function resolveModalParent()
        return Core.GetSafeGuiParent()
    end

    local function closeNewSlotModal()
        if activeNewSlotGui then
            pcall(function()
                activeNewSlotGui:Destroy()
            end)
            activeNewSlotGui = nil
        end
    end
    Core.OnCleanup(closeNewSlotModal)

    local function buildSlotDropdownOptions()
        if #cfg.Slots == 0 then
            return { "Chưa có combo nào" }
        end
        local opts = {}
        for i, s in ipairs(cfg.Slots) do
            table.insert(opts, string.format("%d. %s", i, tostring(s.Name or ("Combo " .. i))))
        end
        return opts
    end

    local function refreshSlotSelectorDropdown()
        if not slotSelectorDropdown then
            return
        end
        local opts = buildSlotDropdownOptions()
        if type(slotSelectorDropdown.Refresh) == "function" then
            pcall(function()
                slotSelectorDropdown:Refresh(opts, false)
            end)
        end
        local _, idx = getActiveSlot()
        local targetOpt = (idx > 0 and opts[idx]) or opts[1]
        if targetOpt and type(slotSelectorDropdown.Set) == "function" then
            pcall(function()
                slotSelectorDropdown:Set(targetOpt, true)
            end)
        end
    end

    local function switchToSlot(slotIndex, silentNotify)
        pendingImportSlot = nil
        if #cfg.Slots == 0 then
            cfg.ActiveSlot = 0
            saveCfg()
            refreshSlotSelectorDropdown()
            if soruAimToggle and type(soruAimToggle.Set) == "function" then
                soruAimToggle:Set(false, true)
            end
            if raceV3Toggle and type(raceV3Toggle.Set) == "function" then
                raceV3Toggle:Set(false, true)
            end
            if blockM1Toggle and type(blockM1Toggle.Set) == "function" then
                blockM1Toggle:Set(false, true)
            end
            rebuildAllBlocks()
            return
        end

        cfg.ActiveSlot = math.clamp(math.floor(tonumber(slotIndex) or 1), 1, #cfg.Slots)
        saveCfg()
        refreshSlotSelectorDropdown()
        local slot = getActiveSlot()

        if soruAimToggle and type(soruAimToggle.Set) == "function" then
            soruAimToggle:Set(slot.ExtraActions.SoruAim == true, true)
        end
        if raceV3Toggle and type(raceV3Toggle.Set) == "function" then
            raceV3Toggle:Set(slot.ExtraActions.RaceV3 == true, true)
        end
        if blockM1Toggle and type(blockM1Toggle.Set) == "function" then
            blockM1Toggle:Set(slot.ExtraActions.BlockM1 == true, true)
        end

        rebuildAllBlocks()
        syncToAutoCombo(false)
        if not silentNotify then
            Components.Notify(Library, Core, "Tạo Combo Riêng", string.format("Đã chọn Combo %d: %s", cfg.ActiveSlot, tostring(slot.Name)), 2)
        end
    end

    local function openNewSlotModal()
        closeNewSlotModal()
        local parentGui = resolveModalParent()
        if not parentGui then
            return
        end
        closeNewSlotModal()

        local modalGui = Instance.new("ScreenGui")
        modalGui.Name = Core.RandomTagName()
        modalGui.ResetOnSpawn = false
        modalGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
        modalGui.DisplayOrder = 145
        modalGui.Parent = parentGui
        Core.TrackInstance(modalGui)
        activeNewSlotGui = modalGui

        local backdrop = Instance.new("TextButton")
        backdrop.Name = "Backdrop"
        backdrop.Size = UDim2.fromScale(1, 1)
        backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
        backdrop.BackgroundTransparency = 0.45
        backdrop.BorderSizePixel = 0
        backdrop.AutoButtonColor = false
        backdrop.Text = ""
        backdrop.Parent = modalGui

        local cam = workspace.CurrentCamera
        local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
        local modalW = math.min(360, math.max(280, math.floor(vp.X - 32)))
        local modalH = 186

        local card = Instance.new("Frame")
        card.Name = "NewSlotCard"
        card.AnchorPoint = Vector2.new(0.5, 0.5)
        card.Position = UDim2.fromScale(0.5, 0.5)
        card.Size = UDim2.fromOffset(modalW, modalH)
        card.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
        card.BackgroundTransparency = 0.02
        card.BorderSizePixel = 0
        card.Parent = modalGui

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 12)
        corner.Parent = card

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromRGB(244, 48, 61)
        stroke.Thickness = 1.2
        stroke.Transparency = 0.25
        stroke.Parent = card

        local pad = Instance.new("UIPadding")
        pad.PaddingTop = UDim.new(0, 14)
        pad.PaddingBottom = UDim.new(0, 14)
        pad.PaddingLeft = UDim.new(0, 16)
        pad.PaddingRight = UDim.new(0, 16)
        pad.Parent = card

        local titleLbl = Instance.new("TextLabel")
        titleLbl.Size = UDim2.new(1, 0, 0, 22)
        titleLbl.BackgroundTransparency = 1
        titleLbl.Font = Enum.Font.GothamBold
        titleLbl.Text = "Đặt Tên Slot Combo Mới"
        titleLbl.TextColor3 = Color3.fromRGB(242, 242, 244)
        titleLbl.TextSize = 14
        titleLbl.TextXAlignment = Enum.TextXAlignment.Left
        titleLbl.Parent = card

        local subLbl = Instance.new("TextLabel")
        subLbl.Position = UDim2.fromOffset(0, 24)
        subLbl.Size = UDim2.new(1, 0, 0, 16)
        subLbl.BackgroundTransparency = 1
        subLbl.Font = Enum.Font.GothamMedium
        subLbl.Text = "Nhập tên gợi nhớ cho combo mới của bạn:"
        subLbl.TextColor3 = Color3.fromRGB(165, 167, 175)
        subLbl.TextSize = 11
        subLbl.TextXAlignment = Enum.TextXAlignment.Left
        subLbl.Parent = card

        local inputBox = Instance.new("TextBox")
        inputBox.Position = UDim2.fromOffset(0, 50)
        inputBox.Size = UDim2.new(1, 0, 0, 38)
        inputBox.BackgroundColor3 = Color3.fromRGB(26, 26, 32)
        inputBox.BorderSizePixel = 0
        inputBox.ClearTextOnFocus = false
        inputBox.Font = Enum.Font.GothamMedium
        inputBox.PlaceholderText = "Ví dụ: Godhuman + CDK..."
        inputBox.PlaceholderColor3 = Color3.fromRGB(110, 112, 120)
        inputBox.Text = ""
        inputBox.TextColor3 = Color3.fromRGB(242, 242, 244)
        inputBox.TextSize = 13
        inputBox.TextXAlignment = Enum.TextXAlignment.Left
        inputBox.Parent = card

        local ic = Instance.new("UICorner")
        ic.CornerRadius = UDim.new(0, 8)
        ic.Parent = inputBox

        local is = Instance.new("UIStroke")
        is.Color = Color3.fromRGB(54, 54, 66)
        is.Thickness = 1
        is.Parent = inputBox

        local ip = Instance.new("UIPadding")
        ip.PaddingLeft = UDim.new(0, 10)
        ip.PaddingRight = UDim.new(0, 10)
        ip.Parent = inputBox

        local btnRow = Instance.new("Frame")
        btnRow.Position = UDim2.fromOffset(0, 104)
        btnRow.Size = UDim2.new(1, 0, 0, 36)
        btnRow.BackgroundTransparency = 1
        btnRow.Parent = card

        local confirmBtn = Instance.new("TextButton")
        confirmBtn.Size = UDim2.new(0.56, -4, 1, 0)
        confirmBtn.BackgroundColor3 = Color3.fromRGB(244, 48, 61)
        confirmBtn.AutoButtonColor = false
        confirmBtn.Font = Enum.Font.GothamBold
        confirmBtn.Text = "Tạo Combo"
        confirmBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
        confirmBtn.TextSize = 12.5
        confirmBtn.Parent = btnRow

        local cbc = Instance.new("UICorner")
        cbc.CornerRadius = UDim.new(0, 8)
        cbc.Parent = confirmBtn

        local cancelBtn = Instance.new("TextButton")
        cancelBtn.Position = UDim2.new(0.56, 4, 0, 0)
        cancelBtn.Size = UDim2.new(0.44, -4, 1, 0)
        cancelBtn.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
        cancelBtn.AutoButtonColor = false
        cancelBtn.Font = Enum.Font.GothamBold
        cancelBtn.Text = "Hủy"
        cancelBtn.TextColor3 = Color3.fromRGB(220, 222, 228)
        cancelBtn.TextSize = 12.5
        cancelBtn.Parent = btnRow

        local xbc = Instance.new("UICorner")
        xbc.CornerRadius = UDim.new(0, 8)
        xbc.Parent = cancelBtn

        local submitted = false
        local function submitName()
            if submitted then
                return
            end
            submitted = true
            local raw = tostring(inputBox.Text or ""):gsub("^%s+", ""):gsub("%s+$", "")
            local newIdx = #cfg.Slots + 1
            local finalName = (#raw > 0) and raw or ("Combo " .. newIdx)
            local newSlot = createDefaultSlot(newIdx)
            newSlot.Name = finalName
            table.insert(cfg.Slots, newSlot)
            closeNewSlotModal()
            switchToSlot(newIdx)
        end

        confirmBtn.MouseButton1Click:Connect(submitName)
        confirmBtn.Activated:Connect(submitName)
        inputBox.FocusLost:Connect(function(enterPressed)
            if enterPressed then
                submitName()
            end
        end)
        cancelBtn.MouseButton1Click:Connect(closeNewSlotModal)
        cancelBtn.Activated:Connect(closeNewSlotModal)
        backdrop.MouseButton1Click:Connect(closeNewSlotModal)
        task.defer(function()
            pcall(function()
                inputBox:CaptureFocus()
            end)
        end)
    end

    -- 1. Quản lý Combo Riêng (không giới hạn số lượng, mặc định trống)
    Components.Section(tab, Core, "Quản Lý Combo Riêng")
    slotStatusCard = Components.Paragraph(tab, Core, "Chưa Có Combo Nào (0/0)", "Đang tải...")

    Components.Button(tab, Core, "+ Thêm Slot Combo", "Tạo một combo mới và đặt tên riêng", function()
        openNewSlotModal()
    end)

    local initialOpts = buildSlotDropdownOptions()
    local initialSlot, initialIdx = getActiveSlot()
    local initialOpt = (initialIdx > 0 and initialOpts[initialIdx]) or initialOpts[1]

    slotSelectorDropdown = Components.Dropdown(tab, Core, "Chọn Slot Combo", "Chọn combo để chỉnh sửa và áp dụng", initialOpts, initialOpt, function(selectedVal)
        if #cfg.Slots == 0 then
            return
        end
        local parsedIdx = tonumber(tostring(selectedVal or ""):match("^(%d+)%."))
        if parsedIdx and cfg.Slots[parsedIdx] then
            switchToSlot(parsedIdx)
        end
    end)

    Components.Button(tab, Core, "Xóa Slot Đang Chọn", "Xóa combo hiện tại khỏi danh sách", function()
        local slot, idx = getActiveSlot()
        if not slot then
            Components.Notify(Library, Core, "Tạo Combo Riêng", "Chưa có combo nào để xóa!", 2)
            return
        end
        local removedName = tostring(slot.Name)
        table.remove(cfg.Slots, idx)
        if #cfg.Slots == 0 then
            cfg.ActiveSlot = 0
        else
            cfg.ActiveSlot = math.clamp(idx, 1, #cfg.Slots)
        end
        saveCfg()
        switchToSlot(cfg.ActiveSlot, true)
        Components.Notify(Library, Core, "Tạo Combo Riêng", "Đã xóa combo: " .. removedName, 2)
    end)

    -- 1.5. Chia Sẻ & Nhập Combo Bằng Mã (Offline ZEN1-)
    if ComboShare then
        Components.Section(tab, Core, "Chia Sẻ Combo (Share / Import)")
        shareStatusCard = Components.Paragraph(tab, Core, "MÃ CHIA SẺ & NHẬP COMBO", "Nhấn Share Combo để tạo mã, hoặc dán mã ZEN1-... rồi bấm Confirm Import.")

        local lastGeneratedCode = ""
        local importCodeText = ""
        local shareCodeInput = nil

        local function setShareInputText(val)
            if shareCodeInput and type(shareCodeInput.Set) == "function" then
                pcall(function()
                    shareCodeInput:Set(tostring(val or ""), true)
                end)
            end
        end

        Components.DualButtons(tab, Core, {
            Text = "Share Combo",
            Desc = "Tạo mã chia sẻ cho Slot đang chọn",
            Callback = function()
                local slot, idx = getActiveSlot()
                if not slot then
                    Components.Notify(Library, Core, "Share Combo", "Chưa có combo nào để chia sẻ! Nhấn '+ Thêm Slot Combo' trước.", 3)
                    return
                end
                local okEnc, codeOrErr = ComboShare.Encode(slot)
                if not okEnc then
                    Components.UpdateParagraph(shareStatusCard, Core, "Không thể tạo mã", tostring(codeOrErr))
                    Components.Notify(Library, Core, "Share Combo", tostring(codeOrErr), 3)
                    return
                end
                lastGeneratedCode = codeOrErr
                importCodeText = codeOrErr
                pendingImportSlot = nil
                setShareInputText(codeOrErr)

                local copied = ComboShare.TryCopyClipboard(codeOrErr)
                Components.UpdateParagraph(
                    shareStatusCard,
                    Core,
                    string.format("Đã tạo mã Slot %d (%s)", idx, tostring(slot.Name)),
                    codeOrErr
                )
                Components.Notify(
                    Library,
                    Core,
                    "Share Combo",
                    copied and "Đã tạo mã và sao chép vào clipboard!" or "Đã tạo mã! Copy thủ công từ ô mã bên dưới.",
                    3
                )
            end,
        }, {
            Text = "Copy Code",
            Desc = "Sao chép mã chia sẻ hiện tại",
            Callback = function()
                local targetCode = (#lastGeneratedCode > 0) and lastGeneratedCode or importCodeText
                if #tostring(targetCode) == 0 then
                    Components.Notify(Library, Core, "Copy Code", "Chưa có mã nào để sao chép!", 2)
                    return
                end
                local copied = ComboShare.TryCopyClipboard(targetCode)
                Components.Notify(
                    Library,
                    Core,
                    "Copy Code",
                    copied and "Đã sao chép mã vào clipboard!" or "Executor không hỗ trợ clipboard, hãy copy thủ công từ ô mã.",
                    3
                )
            end,
        })

        Components.Button(tab, Core, "Paste Code", "Lấy nhanh mã chia sẻ từ clipboard (nếu hỗ trợ)", function()
            local okPaste, clipText = ComboShare.TryPasteClipboard()
            if not okPaste or #tostring(clipText) == 0 then
                Components.Notify(Library, Core, "Paste Code", "Không đọc được clipboard, hãy dán thủ công vào ô Import By Code.", 3)
                return
            end
            importCodeText = clipText
            pendingImportSlot = nil
            setShareInputText(clipText)
            Components.Notify(Library, Core, "Paste Code", "Đã dán mã từ clipboard! Nhấn Confirm Import để chọn Slot lưu.", 2)
        end)

        shareCodeInput = Components.Input(tab, Core, "Import By Code", "Dán hoặc nhập mã chia sẻ (ZEN1-...)", "ZEN1-...", "", function(val)
            importCodeText = tostring(val or "")
            pendingImportSlot = nil
        end)

        local activeSlotPickerGui = nil

        local function closeSlotPicker()
            if activeSlotPickerGui and activeSlotPickerGui.Parent then
                pcall(function()
                    activeSlotPickerGui:Destroy()
                end)
            end
            activeSlotPickerGui = nil
        end

        Core.OnCleanup(closeSlotPicker)

        local function openSlotPickerModal(toApply)
            closeSlotPicker()
            local parentGui = resolveModalParent()
            if not parentGui then
                return
            end

            local pickerGui = Instance.new("ScreenGui")
            pickerGui.Name = Core.RandomTagName()
            pickerGui.ResetOnSpawn = false
            pickerGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
            pickerGui.DisplayOrder = 140
            pickerGui.Parent = parentGui
            Core.TrackInstance(pickerGui)
            activeSlotPickerGui = pickerGui

            local backdrop = Instance.new("TextButton")
            backdrop.Name = "Backdrop"
            backdrop.Size = UDim2.fromScale(1, 1)
            backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
            backdrop.BackgroundTransparency = 0.45
            backdrop.BorderSizePixel = 0
            backdrop.AutoButtonColor = false
            backdrop.Text = ""
            backdrop.Parent = pickerGui

            local cam = workspace.CurrentCamera
            local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
            local modalW = math.min(360, math.max(280, math.floor(vp.X - 32)))
            local modalH = 336

            local card = Instance.new("Frame")
            card.Name = "SlotPickerCard"
            card.AnchorPoint = Vector2.new(0.5, 0.5)
            card.Position = UDim2.fromScale(0.5, 0.5)
            card.Size = UDim2.fromOffset(modalW, modalH)
            card.BackgroundColor3 = Color3.fromHex("#0D0A16")
            card.BackgroundTransparency = 0.08
            card.BorderSizePixel = 0
            card.Parent = pickerGui

            local corner = Instance.new("UICorner")
            corner.CornerRadius = UDim.new(0, 14)
            corner.Parent = card

            local stroke = Instance.new("UIStroke")
            stroke.Color = Color3.fromHex("#A855F7")
            stroke.Thickness = 1.3
            stroke.Transparency = 0.2
            stroke.Parent = card

            local pad = Instance.new("UIPadding")
            pad.PaddingTop = UDim.new(0, 14)
            pad.PaddingBottom = UDim.new(0, 12)
            pad.PaddingLeft = UDim.new(0, 14)
            pad.PaddingRight = UDim.new(0, 14)
            pad.Parent = card

            local layout = Instance.new("UIListLayout")
            layout.SortOrder = Enum.SortOrder.LayoutOrder
            layout.Padding = UDim.new(0, 7)
            layout.Parent = card

            local titleLbl = Instance.new("TextLabel")
            titleLbl.LayoutOrder = 1
            titleLbl.Size = UDim2.new(1, 0, 0, 20)
            titleLbl.BackgroundTransparency = 1
            titleLbl.Font = Enum.Font.GothamBold
            titleLbl.Text = "Chọn Combo Slot Muốn Nhập"
            titleLbl.TextColor3 = Color3.fromHex("#F5F3FF")
            titleLbl.TextSize = 14
            titleLbl.TextXAlignment = Enum.TextXAlignment.Left
            titleLbl.Parent = card

            local subLbl = Instance.new("TextLabel")
            subLbl.LayoutOrder = 2
            subLbl.Size = UDim2.new(1, 0, 0, 16)
            subLbl.BackgroundTransparency = 1
            subLbl.Font = Enum.Font.GothamMedium
            subLbl.Text = string.format("Combo sắp nhập: %s (%d bước)", tostring(toApply.Name), #(toApply.Blocks or {}))
            subLbl.TextColor3 = Color3.fromHex("#C4B5FD")
            subLbl.TextSize = 11
            subLbl.TextTruncate = Enum.TextTruncate.AtEnd
            subLbl.TextXAlignment = Enum.TextXAlignment.Left
            subLbl.Parent = card

            local picked = false
            local function pickSlot(targetIdx, isNewSlot)
                if picked then
                    return
                end
                picked = true
                closeSlotPicker()
                local destIdx = isNewSlot and (#cfg.Slots + 1) or targetIdx
                cfg.Slots[destIdx] = normalizeSlot(toApply, destIdx)
                pendingImportSlot = nil
                saveCfg()
                switchToSlot(destIdx)
                Components.UpdateParagraph(
                    shareStatusCard,
                    Core,
                    string.format("Đã nhập vào Combo %d: %s", destIdx, tostring(cfg.Slots[destIdx].Name)),
                    "Đã lưu cấu hình và đồng bộ sang Macro Combo."
                )
                Components.Notify(Library, Core, "Confirm Import", string.format("Đã nhập combo '%s' vào Combo %d!", tostring(cfg.Slots[destIdx].Name), destIdx), 3)
            end

            local newBtn = Instance.new("TextButton")
            newBtn.LayoutOrder = 3
            newBtn.Size = UDim2.new(1, 0, 0, 36)
            newBtn.BackgroundColor3 = Color3.fromHex("#3B1D6E")
            newBtn.BackgroundTransparency = 0.08
            newBtn.AutoButtonColor = false
            newBtn.Font = Enum.Font.GothamBold
            newBtn.Text = "  + Tạo Slot Mới Để Nhập"
            newBtn.TextColor3 = Color3.fromHex("#F5F3FF")
            newBtn.TextSize = 12
            newBtn.TextXAlignment = Enum.TextXAlignment.Left
            newBtn.Parent = card

            local nbc = Instance.new("UICorner")
            nbc.CornerRadius = UDim.new(0, 8)
            nbc.Parent = newBtn

            local nbs = Instance.new("UIStroke")
            nbs.Color = Color3.fromHex("#A855F7")
            nbs.Thickness = 1.2
            nbs.Parent = newBtn

            newBtn.MouseButton1Click:Connect(function()
                pickSlot(nil, true)
            end)
            newBtn.Activated:Connect(function()
                pickSlot(nil, true)
            end)

            local scroll = Instance.new("ScrollingFrame")
            scroll.LayoutOrder = 4
            scroll.Size = UDim2.new(1, 0, 0, 176)
            scroll.BackgroundTransparency = 1
            scroll.BorderSizePixel = 0
            scroll.ScrollBarThickness = 4
            scroll.ScrollBarImageColor3 = Color3.fromHex("#A855F7")
            scroll.CanvasSize = UDim2.fromOffset(0, math.max(1, #cfg.Slots) * 42)
            scroll.Parent = card

            local scrollLayout = Instance.new("UIListLayout")
            scrollLayout.SortOrder = Enum.SortOrder.LayoutOrder
            scrollLayout.Padding = UDim.new(0, 6)
            scrollLayout.Parent = scroll

            if #cfg.Slots == 0 then
                local emptyLbl = Instance.new("TextLabel")
                emptyLbl.Size = UDim2.new(1, 0, 0, 36)
                emptyLbl.BackgroundTransparency = 1
                emptyLbl.Font = Enum.Font.GothamMedium
                emptyLbl.Text = "Chưa có combo nào — hãy bấm '+ Tạo Slot Mới Để Nhập'."
                emptyLbl.TextColor3 = Color3.fromHex("#9E95B8")
                emptyLbl.TextSize = 11
                emptyLbl.TextWrapped = true
                emptyLbl.Parent = scroll
            else
                for sIdx = 1, #cfg.Slots do
                    local existing = cfg.Slots[sIdx]
                    local curName = existing and tostring(existing.Name or ("Combo " .. sIdx)) or ("Combo " .. sIdx)
                    local curCount = (existing and type(existing.Blocks) == "table") and #existing.Blocks or 0

                    local btn = Instance.new("TextButton")
                    btn.LayoutOrder = sIdx
                    btn.Size = UDim2.new(1, -6, 0, 36)
                    btn.BackgroundColor3 = (sIdx == cfg.ActiveSlot) and Color3.fromHex("#251746") or Color3.fromHex("#151024")
                    btn.BackgroundTransparency = 0.1
                    btn.AutoButtonColor = false
                    btn.Font = Enum.Font.GothamSemibold
                    btn.Text = string.format("  Ghi đè %d: %s (%d bước)", sIdx, curName, curCount)
                    btn.TextColor3 = Color3.fromHex("#F5F3FF")
                    btn.TextSize = 11.5
                    btn.TextTruncate = Enum.TextTruncate.AtEnd
                    btn.TextXAlignment = Enum.TextXAlignment.Left
                    btn.Parent = scroll

                    local bc = Instance.new("UICorner")
                    bc.CornerRadius = UDim.new(0, 8)
                    bc.Parent = btn

                    local bs = Instance.new("UIStroke")
                    bs.Color = (sIdx == cfg.ActiveSlot) and Color3.fromHex("#A855F7") or Color3.fromHex("#2D234A")
                    bs.Thickness = 1
                    bs.Parent = btn

                    btn.MouseButton1Click:Connect(function()
                        pickSlot(sIdx, false)
                    end)
                    btn.Activated:Connect(function()
                        pickSlot(sIdx, false)
                    end)
                end
            end

            local cancelBtn = Instance.new("TextButton")
            cancelBtn.LayoutOrder = 10
            cancelBtn.Size = UDim2.new(1, 0, 0, 32)
            cancelBtn.BackgroundColor3 = Color3.fromHex("#2B121B")
            cancelBtn.BackgroundTransparency = 0.15
            cancelBtn.AutoButtonColor = false
            cancelBtn.Font = Enum.Font.GothamBold
            cancelBtn.Text = "Hủy Bỏ"
            cancelBtn.TextColor3 = Color3.fromHex("#FCA5A5")
            cancelBtn.TextSize = 11.5
            cancelBtn.Parent = card

            local cc = Instance.new("UICorner")
            cc.CornerRadius = UDim.new(0, 8)
            cc.Parent = cancelBtn

            local cs = Instance.new("UIStroke")
            cs.Color = Color3.fromHex("#7F1D1D")
            cs.Thickness = 1
            cs.Parent = cancelBtn

            cancelBtn.MouseButton1Click:Connect(closeSlotPicker)
            cancelBtn.Activated:Connect(closeSlotPicker)
            backdrop.MouseButton1Click:Connect(closeSlotPicker)
        end

        Components.Button(tab, Core, "Confirm Import", "Tạo slot mới hoặc ghi đè slot có sẵn để nhập combo", function()
            local toApply = pendingImportSlot
            if not toApply then
                local okDec, decodedOrErr = ComboShare.Decode(importCodeText)
                if not okDec then
                    Components.UpdateParagraph(shareStatusCard, Core, "Không thể Import", tostring(decodedOrErr))
                    Components.Notify(Library, Core, "Confirm Import", tostring(decodedOrErr), 3)
                    return
                end
                toApply = normalizeSlot(decodedOrErr, math.max(1, cfg.ActiveSlot))
            end
            openSlotPickerModal(toApply)
        end)
    end

    -- 2. Hành Động Phụ (theo từng slot)
    Components.Section(tab, Core, "Hành Động Phụ (Theo Slot)")

    soruAimToggle = Components.Toggle(tab, Core, "SORU AIM", "Bật để hiện nút [Soru] trên từng block và kích hoạt Soru Aim sau chiêu", initialSlot ~= nil and initialSlot.ExtraActions.SoruAim == true, function(val)
        local slot = getActiveSlot()
        if not slot then
            if val == true and soruAimToggle and type(soruAimToggle.Set) == "function" then
                soruAimToggle:Set(false, true)
            end
            Components.Notify(Library, Core, "Tạo Combo Riêng", "Hãy nhấn '+ Thêm Slot Combo' để tạo combo trước!", 2)
            return
        end
        slot.ExtraActions.SoruAim = val == true
        saveCfg()
        refreshSlotStatusCard()
        refreshAllExtraRows()
        syncToAutoCombo(false)
    end)

    raceV3Toggle = Components.Toggle(tab, Core, "RACE V3", "Bật để hiện nút [V3] trên từng block và kích hoạt Race V3 (T) sau chiêu", initialSlot ~= nil and initialSlot.ExtraActions.RaceV3 == true, function(val)
        local slot = getActiveSlot()
        if not slot then
            if val == true and raceV3Toggle and type(raceV3Toggle.Set) == "function" then
                raceV3Toggle:Set(false, true)
            end
            Components.Notify(Library, Core, "Tạo Combo Riêng", "Hãy nhấn '+ Thêm Slot Combo' để tạo combo trước!", 2)
            return
        end
        slot.ExtraActions.RaceV3 = val == true
        saveCfg()
        refreshSlotStatusCard()
        refreshAllExtraRows()
        syncToAutoCombo(false)
    end)

    blockM1Toggle = Components.Toggle(tab, Core, "M1", "Bật để hiện nút [M1] trên từng block và đánh thường M1 sau chiêu", initialSlot ~= nil and initialSlot.ExtraActions.BlockM1 == true, function(val)
        local slot = getActiveSlot()
        if not slot then
            if val == true and blockM1Toggle and type(blockM1Toggle.Set) == "function" then
                blockM1Toggle:Set(false, true)
            end
            Components.Notify(Library, Core, "Tạo Combo Riêng", "Hãy nhấn '+ Thêm Slot Combo' để tạo combo trước!", 2)
            return
        end
        slot.ExtraActions.BlockM1 = val == true
        saveCfg()
        refreshSlotStatusCard()
        refreshAllExtraRows()
        syncToAutoCombo(false)
    end)

    -- 3. Điều khiển Khối Chiêu & Áp Dụng
    Components.Section(tab, Core, "Khối Chiêu (Skill Blocks)")

    Components.Button(tab, Core, "+ Thêm Khối Chiêu", "Thêm một khối chiêu mới vào slot hiện tại", function()
        local slot = getActiveSlot()
        if not slot then
            Components.Notify(Library, Core, "Tạo Combo Riêng", "Chưa có combo nào! Hãy nhấn '+ Thêm Slot Combo' trước.", 3)
            return
        end
        table.insert(slot.Blocks, createDefaultBlock())
        saveCfg()
        buildBlockCard(#slot.Blocks)
        refreshSlotStatusCard()
        syncToAutoCombo(false)
    end)

    Components.Button(tab, Core, "Xóa Tất Cả", "Xóa toàn bộ khối chiêu trong slot hiện tại", function()
        local slot = getActiveSlot()
        if not slot then
            Components.Notify(Library, Core, "Tạo Combo Riêng", "Chưa có combo nào!", 2)
            return
        end
        table.clear(slot.Blocks)
        saveCfg()
        clearDynamicCards()
        refreshSlotStatusCard()
    end)

    Components.Button(tab, Core, "Áp Dụng Vào Combo", "Đồng bộ chuỗi chiêu, độ trễ và dữ liệu phụ sang Macro Combo", function()
        syncToAutoCombo(true)
    end)

    Components.Divider(tab, Core)

    rebuildAllBlocks()
    Core.SetModuleStatus("CustomComboBuilder", true, "Đã nạp v6 (Dynamic Combo Builder)")
end

return CustomComboBuilder
