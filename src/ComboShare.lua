--[[
    ZEN HUB - ComboShare.lua
    Trách nhiệm: Mã hóa & giải mã cấu hình Slot Combo thành mã chia sẻ ngắn gọn (ZEN1-...)
    sử dụng Binary Encoding + CRC16-CCITT + Base64URL (Offline, không cần server, không loadstring).
]]

local ComboShare = {}

ComboShare.PREFIX = "ZEN1-"
ComboShare.FORMAT_VERSION = 1
ComboShare.MAX_CODE_LEN = 2048
ComboShare.MAX_BLOCKS = 32
ComboShare.MAX_NAME_BYTES = 64

local B64URL_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local B64URL_MAP = {}
for i = 1, #B64URL_ALPHABET do
    B64URL_MAP[string.byte(B64URL_ALPHABET, i)] = i - 1
end

local WEAPON_LIST = { "Melee", "Fruit", "Sword", "Gun" }
local SKILL_LIST = { "M1", "Z", "X", "C", "V", "F" }
local BACKUP_LIST = {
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

local function indexOf(list, val)
    for idx, item in ipairs(list) do
        if item == val then
            return idx - 1
        end
    end
    return 0
end

local function crc16(bytes, len)
    local crc = 0xFFFF
    for i = 1, len do
        crc = bit32.bxor(crc, bit32.lshift(bytes[i], 8))
        for _ = 1, 8 do
            if bit32.band(crc, 0x8000) ~= 0 then
                crc = bit32.band(bit32.bxor(bit32.lshift(crc, 1), 0x1021), 0xFFFF)
            else
                crc = bit32.band(bit32.lshift(crc, 1), 0xFFFF)
            end
        end
    end
    return crc
end

local function base64UrlEncode(bytes)
    local out = {}
    local n = #bytes
    local i = 1
    while i <= n do
        local b1 = bytes[i]
        local b2 = bytes[i + 1]
        local b3 = bytes[i + 2]
        local v = bit32.lshift(b1, 16) + bit32.lshift(b2 or 0, 8) + (b3 or 0)

        local c1 = bit32.band(bit32.rshift(v, 18), 63) + 1
        local c2 = bit32.band(bit32.rshift(v, 12), 63) + 1
        table.insert(out, string.sub(B64URL_ALPHABET, c1, c1))
        table.insert(out, string.sub(B64URL_ALPHABET, c2, c2))

        if b2 ~= nil then
            local c3 = bit32.band(bit32.rshift(v, 6), 63) + 1
            table.insert(out, string.sub(B64URL_ALPHABET, c3, c3))
        end
        if b3 ~= nil then
            local c4 = bit32.band(v, 63) + 1
            table.insert(out, string.sub(B64URL_ALPHABET, c4, c4))
        end
        i += 3
    end
    return table.concat(out)
end

local function base64UrlDecode(str)
    if type(str) ~= "string" or #str < 2 then
        return false, "Mã quá ngắn"
    end
    local rem = #str % 4
    if rem == 1 then
        return false, "Độ dài mã không hợp lệ"
    end
    local out = {}
    local len = #str
    local i = 1
    while i <= len do
        local v1 = B64URL_MAP[string.byte(str, i)]
        local v2 = B64URL_MAP[string.byte(str, i + 1)]
        if v1 == nil or v2 == nil then
            return false, "Mã chứa ký tự không hợp lệ"
        end
        local b3ch = (i + 2 <= len) and string.byte(str, i + 2) or nil
        local b4ch = (i + 3 <= len) and string.byte(str, i + 3) or nil
        local v3 = b3ch and B64URL_MAP[b3ch] or nil
        local v4 = b4ch and B64URL_MAP[b4ch] or nil
        if (b3ch and v3 == nil) or (b4ch and v4 == nil) then
            return false, "Mã chứa ký tự không hợp lệ"
        end

        local v = bit32.lshift(v1, 18)
            + bit32.lshift(v2, 12)
            + (v3 and bit32.lshift(v3, 6) or 0)
            + (v4 or 0)

        table.insert(out, bit32.band(bit32.rshift(v, 16), 0xFF))
        if v3 ~= nil then
            table.insert(out, bit32.band(bit32.rshift(v, 8), 0xFF))
        end
        if v4 ~= nil then
            table.insert(out, bit32.band(v, 0xFF))
        end
        i += 4
    end
    return true, out
end

local function trimUtf8Bytes(str, maxBytes)
    local s = tostring(str or "")
    if #s <= maxBytes then
        return s
    end
    local cut = string.sub(s, 1, maxBytes)
    -- Tránh cắt giữa ký tự UTF-8 đa byte
    while #cut > 0 do
        local lastByte = string.byte(cut, #cut)
        if lastByte < 0x80 or lastByte >= 0xC0 then
            break
        end
        cut = string.sub(cut, 1, #cut - 1)
    end
    if #cut > 0 and string.byte(cut, #cut) >= 0xC0 then
        cut = string.sub(cut, 1, #cut - 1)
    end
    return cut
end

function ComboShare.Encode(slot)
    if type(slot) ~= "table" then
        return false, "Dữ liệu combo không hợp lệ"
    end
    local blocks = type(slot.Blocks) == "table" and slot.Blocks or {}
    if #blocks == 0 then
        return false, "Slot hiện tại chưa có khối chiêu nào để chia sẻ"
    end
    if #blocks > ComboShare.MAX_BLOCKS then
        return false, string.format("Vượt quá giới hạn tối đa %d khối chiêu", ComboShare.MAX_BLOCKS)
    end

    local bytes = {}
    table.insert(bytes, ComboShare.FORMAT_VERSION)

    local extra = type(slot.ExtraActions) == "table" and slot.ExtraActions or {}
    local extraMask = (extra.SoruAim and 1 or 0)
        + (extra.RaceV3 and 2 or 0)
        + (extra.BlockM1 and 4 or 0)
    table.insert(bytes, extraMask)

    local cleanName = trimUtf8Bytes(slot.Name or "Shared Combo", ComboShare.MAX_NAME_BYTES)
    table.insert(bytes, #cleanName)
    for i = 1, #cleanName do
        table.insert(bytes, string.byte(cleanName, i))
    end

    table.insert(bytes, #blocks)
    for _, blk in ipairs(blocks) do
        local b = type(blk) == "table" and blk or {}
        local enabledBit = (b.Enabled ~= false) and 1 or 0
        local modeBit = (b.Mode == "HOLD") and 1 or 0
        local weaponIdx = indexOf(WEAPON_LIST, b.Weapon)
        local skillIdx = indexOf(SKILL_LIST, b.Skill)
        local byte1 = bit32.lshift(enabledBit, 7)
            + bit32.lshift(modeBit, 6)
            + bit32.lshift(bit32.band(weaponIdx, 3), 4)
            + bit32.band(skillIdx, 15)

        local jumps = math.clamp(math.floor((tonumber(b.Jumps) or 0) + 0.5), 0, 3)
        local backupIdx = indexOf(BACKUP_LIST, b.Backup)
        local soruBit = (b.soruAim == true or b.SoruAim == true) and 1 or 0
        local v3Bit = (b.raceV3 == true or b.RaceV3 == true) and 1 or 0
        local byte2 = bit32.lshift(jumps, 6)
            + bit32.lshift(bit32.band(backupIdx, 15), 2)
            + bit32.lshift(soruBit, 1)
            + v3Bit

        local m1Bit = (b.m1 == true or b.M1 == true) and 1 or 0
        local holdTenths = math.clamp(math.floor((tonumber(b.Hold) or 0.5) * 10 + 0.5), 1, 40)
        local byte3 = bit32.lshift(m1Bit, 7) + bit32.band(holdTenths, 127)

        local delayVal = math.clamp(tonumber(b.Delay) or 0.08, 0.02, 4.00)
        local delayEncoded = (delayVal <= 2.00)
            and math.clamp(math.floor(delayVal * 100 + 0.5), 2, 200)
            or (200 + math.clamp(math.floor((delayVal - 2.00) * 20 + 0.5), 1, 40))

        table.insert(bytes, byte1)
        table.insert(bytes, byte2)
        table.insert(bytes, byte3)
        table.insert(bytes, delayEncoded)
    end

    local sum = crc16(bytes, #bytes)
    table.insert(bytes, bit32.band(bit32.rshift(sum, 8), 0xFF))
    table.insert(bytes, bit32.band(sum, 0xFF))

    local code = ComboShare.PREFIX .. base64UrlEncode(bytes)
    if #code > ComboShare.MAX_CODE_LEN then
        return false, "Mã chia sẻ vượt quá độ dài cho phép"
    end
    return true, code
end

function ComboShare.Decode(rawInput)
    if type(rawInput) ~= "string" then
        return false, "Mã chia sẻ không hợp lệ"
    end
    local trimmed = (rawInput:gsub("%s+", ""))
    if #trimmed == 0 then
        return false, "Chưa nhập mã chia sẻ"
    end
    if #trimmed > ComboShare.MAX_CODE_LEN then
        return false, string.format("Mã quá dài (tối đa %d ký tự)", ComboShare.MAX_CODE_LEN)
    end
    if string.sub(trimmed, 1, #ComboShare.PREFIX) ~= ComboShare.PREFIX then
        return false, "Mã phải bắt đầu bằng " .. ComboShare.PREFIX
    end

    local payloadStr = string.sub(trimmed, #ComboShare.PREFIX + 1)
    local okB64, bytesOrErr = base64UrlDecode(payloadStr)
    if not okB64 then
        return false, bytesOrErr
    end
    local bytes = bytesOrErr
    if #bytes < 7 then
        return false, "Mã bị thiếu dữ liệu"
    end

    local payloadLen = #bytes - 2
    local expectedCrc = bit32.lshift(bytes[payloadLen + 1], 8) + bytes[payloadLen + 2]
    local actualCrc = crc16(bytes, payloadLen)
    if expectedCrc ~= actualCrc then
        return false, "Checksum không khớp (mã sai hoặc đã bị sửa)"
    end

    local pos = 1
    local version = bytes[pos]
    pos += 1
    if version ~= ComboShare.FORMAT_VERSION then
        return false, "Phiên bản mã không được hỗ trợ"
    end

    local extraMask = bytes[pos]
    pos += 1
    local nameLen = bytes[pos]
    pos += 1
    if nameLen > ComboShare.MAX_NAME_BYTES or (pos + nameLen) > payloadLen then
        return false, "Tên combo trong mã không hợp lệ"
    end

    local nameChars = {}
    for i = 1, nameLen do
        table.insert(nameChars, string.char(bytes[pos + i - 1]))
    end
    pos += nameLen

    local blockCount = bytes[pos]
    pos += 1
    if blockCount == 0 or blockCount > ComboShare.MAX_BLOCKS then
        return false, "Số lượng khối chiêu không hợp lệ"
    end
    if (pos + blockCount * 4 - 1) ~= payloadLen then
        return false, "Dữ liệu khối chiêu bị thiếu hoặc dư byte"
    end

    local blocks = {}
    for _ = 1, blockCount do
        local byte1 = bytes[pos]
        local byte2 = bytes[pos + 1]
        local byte3 = bytes[pos + 2]
        local byte4 = bytes[pos + 3]
        pos += 4

        local enabled = bit32.band(bit32.rshift(byte1, 7), 1) == 1
        local mode = (bit32.band(bit32.rshift(byte1, 6), 1) == 1) and "HOLD" or "CHẠM"
        local weaponIdx = bit32.band(bit32.rshift(byte1, 4), 3) + 1
        local skillIdx = bit32.band(byte1, 15) + 1

        local jumps = bit32.band(bit32.rshift(byte2, 6), 3)
        local backupIdx = bit32.band(bit32.rshift(byte2, 2), 15) + 1
        local soruAim = bit32.band(bit32.rshift(byte2, 1), 1) == 1
        local raceV3 = bit32.band(byte2, 1) == 1

        local m1 = bit32.band(bit32.rshift(byte3, 7), 1) == 1
        local holdSec = math.clamp(bit32.band(byte3, 127) / 10, 0.1, 4.0)
        local delaySec = (byte4 <= 200)
            and math.clamp(byte4 / 100, 0.02, 2.00)
            or math.clamp(2.00 + (byte4 - 200) / 20, 2.05, 4.00)

        table.insert(blocks, {
            Enabled = enabled,
            Mode = mode,
            Hold = holdSec,
            Weapon = WEAPON_LIST[weaponIdx] or "Melee",
            Skill = SKILL_LIST[skillIdx] or "Z",
            Jumps = jumps,
            Backup = BACKUP_LIST[backupIdx] or "Không Có",
            Delay = delaySec,
            soruAim = soruAim,
            raceV3 = raceV3,
            m1 = m1,
        })
    end

    local decodedSlot = {
        Name = (#nameChars > 0) and table.concat(nameChars) or "Shared Combo",
        ExtraActions = {
            SoruAim = bit32.band(extraMask, 1) ~= 0,
            RaceV3 = bit32.band(extraMask, 2) ~= 0,
            BlockM1 = bit32.band(extraMask, 4) ~= 0,
        },
        Blocks = blocks,
    }
    return true, decodedSlot
end

function ComboShare.FormatPreview(slot)
    if type(slot) ~= "table" then
        return "Không có dữ liệu", ""
    end
    local blocks = type(slot.Blocks) == "table" and slot.Blocks or {}
    local tokens = {}
    local enabledCount = 0
    for _, b in ipairs(blocks) do
        if type(b) == "table" and b.Enabled ~= false then
            enabledCount += 1
            local w = tostring(b.Weapon or "Melee")
            local s = tostring(b.Skill or "Z")
            local tok = (b.Mode == "HOLD" and s ~= "M1")
                and string.format("%s:%s(%.1fs)", w, s, tonumber(b.Hold) or 0.5)
                or string.format("%s:%s", w, s)
            if (tonumber(b.Jumps) or 0) > 0 then
                tok ..= string.format("[J%d]", tonumber(b.Jumps))
            end
            table.insert(tokens, tok)
        end
    end
    local extra = type(slot.ExtraActions) == "table" and slot.ExtraActions or {}
    local ex = {}
    if extra.SoruAim then table.insert(ex, "Soru") end
    if extra.RaceV3 then table.insert(ex, "V3") end
    if extra.BlockM1 then table.insert(ex, "M1") end
    local exStr = (#ex > 0) and table.concat(ex, ", ") or "Không có"
    local seqStr = (#tokens > 0) and table.concat(tokens, " → ") or "(Trống)"

    local title = string.format("Preview: %s (%d/%d chiêu)", tostring(slot.Name or "Combo"), enabledCount, #blocks)
    local desc = string.format("Hành động phụ: %s\nChuỗi: %s", exStr, seqStr)
    return title, desc
end

function ComboShare.TryCopyClipboard(text)
    local s = tostring(text or "")
    local copyFn = (type(setclipboard) == "function" and setclipboard)
        or (type(toclipboard) == "function" and toclipboard)
        or (type(Clipboard) == "table" and type(Clipboard.set) == "function" and Clipboard.set)
    if copyFn then
        local ok = pcall(copyFn, s)
        return ok == true
    end
    return false
end

function ComboShare.TryPasteClipboard()
    local pasteFn = (type(getclipboard) == "function" and getclipboard)
        or (type(Clipboard) == "table" and type(Clipboard.get) == "function" and Clipboard.get)
    if pasteFn then
        local ok, res = pcall(pasteFn)
        if ok and type(res) == "string" then
            return true, res
        end
    end
    return false, nil
end

return ComboShare
