local ADDON, ns = ...

local C = ns.C

local Serialize = {}
ns.Serialize = Serialize

local PREFIX = "ZUI1:"
local MAX_INPUT = 256 * 1024
local MAX_TEXT = 1024 * 1024
local MAX_DEPTH = 12
local MAX_VALUES = 20000

local floor, huge = math.floor, math.huge
local format, byte, char, sub, find = string.format, string.byte, string.char, string.sub, string.find
local concat = table.concat

-- Text format: { ... } table, sN:bytes string, nX; number, t / f boolean.
-- Every table is a sequence of key, value pairs; keys are strings or numbers.

local function failure(de, en)
    return nil, ns.L(de, en)
end

local function encodeValue(value, out, depth, ctx)
    ctx.count = ctx.count + 1
    if ctx.count > MAX_VALUES then
        return false, ns.L("Zu viele Werte.", "Too many values.")
    end
    local kind = type(value)
    if kind == "string" then
        out[#out + 1] = "s" .. #value .. ":" .. value
    elseif kind == "number" then
        if value ~= value or value == huge or value == -huge then
            return false, ns.L("Ungültige Zahl.", "Invalid number.")
        end
        -- %.17g round-trips every double; %d would overflow on 32-bit C longs.
        out[#out + 1] = format("n%.17g;", value)
    elseif kind == "boolean" then
        out[#out + 1] = value and "t" or "f"
    elseif kind == "table" then
        if depth >= MAX_DEPTH then
            return false, ns.L("Zu tief verschachtelt.", "Nested too deeply.")
        end
        local numbers, strings = {}, {}
        for key in pairs(value) do
            if type(key) == "number" then
                numbers[#numbers + 1] = key
            elseif type(key) == "string" then
                strings[#strings + 1] = key
            else
                return false, ns.L("Ungültiger Schlüssel.", "Invalid key.")
            end
        end
        table.sort(numbers)
        table.sort(strings)
        out[#out + 1] = "{"
        for i = 1, #numbers do
            local ok, err = encodeValue(numbers[i], out, depth + 1, ctx)
            if not ok then
                return false, err
            end
            ok, err = encodeValue(value[numbers[i]], out, depth + 1, ctx)
            if not ok then
                return false, err
            end
        end
        for i = 1, #strings do
            local ok, err = encodeValue(strings[i], out, depth + 1, ctx)
            if not ok then
                return false, err
            end
            ok, err = encodeValue(value[strings[i]], out, depth + 1, ctx)
            if not ok then
                return false, err
            end
        end
        out[#out + 1] = "}"
    else
        return false, ns.L("Nicht unterstützter Werttyp.", "Unsupported value type.")
    end
    return true
end

-- Base64 (standard alphabet, padded) --------------------------------------------------------

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local encodeMap, decodeMap = {}, {}
for i = 1, 64 do
    local c = sub(ALPHABET, i, i)
    encodeMap[i - 1] = c
    decodeMap[byte(c)] = i - 1
end

local function base64Encode(data)
    local out, n = {}, 0
    for i = 1, #data, 3 do
        local a, b, c = byte(data, i, i + 2)
        local v = a * 65536 + (b or 0) * 256 + (c or 0)
        n = n + 1
        out[n] = encodeMap[floor(v / 262144)] .. encodeMap[floor(v / 4096) % 64]
            .. (b and encodeMap[floor(v / 64) % 64] or "=") .. (c and encodeMap[v % 64] or "=")
    end
    return concat(out)
end

local function base64Decode(text)
    text = text:gsub("%s", "")
    local len = #text
    if len % 4 ~= 0 then
        return nil
    end
    local out, n = {}, 0
    for i = 1, len, 4 do
        local a, b, c, d = byte(text, i, i + 3)
        local pad = 0
        if d == 61 then
            pad = c == 61 and 2 or 1
        end
        if pad > 0 and i + 3 < len then
            return nil
        end
        local va, vb = decodeMap[a], decodeMap[b]
        local vc = pad == 2 and 0 or decodeMap[c]
        local vd = pad >= 1 and 0 or decodeMap[d]
        if not (va and vb and vc and vd) then
            return nil
        end
        local v = va * 262144 + vb * 4096 + vc * 64 + vd
        n = n + 1
        if pad == 0 then
            out[n] = char(floor(v / 65536), floor(v / 256) % 256, v % 256)
        elseif pad == 1 then
            out[n] = char(floor(v / 65536), floor(v / 256) % 256)
        else
            out[n] = char(floor(v / 65536))
        end
    end
    return concat(out)
end
Serialize.base64Encode, Serialize.base64Decode = base64Encode, base64Decode

function Serialize.Encode(tbl)
    if type(tbl) ~= "table" then
        return failure("Es kann nur eine Tabelle kodiert werden.", "Only a table can be encoded.")
    end
    local out, ctx = {}, { count = 0 }
    local ok, err = encodeValue(tbl, out, 0, ctx)
    if not ok then
        return nil, err
    end
    local text = concat(out)
    local flag, payload = "p", text
    if C.has.encoding then
        local packed = C.call(C.enc.compress, text)
        if type(packed) == "string" then
            flag, payload = "c", packed
        end
    end
    local result = PREFIX .. flag .. base64Encode(payload)
    if #result > MAX_INPUT then
        return failure("Das Ergebnis ist zu groß.", "The result is too large.")
    end
    return result
end

-- Decoder ------------------------------------------------------------------------------------

local parseValue

local function tooMany()
    return nil, nil, ns.L("Zu viele Werte.", "Too many values.")
end

-- Returns value, next position, or nil, nil, error.
parseValue = function(text, pos, depth, ctx, keyOnly)
    ctx.count = ctx.count + 1
    if ctx.count > MAX_VALUES then
        return tooMany()
    end
    local tag = sub(text, pos, pos)
    if tag == "s" then
        local digits, stop = text:match("^(%d+):()", pos + 1)
        if not digits or #digits > 7 then
            return nil, nil, ns.L("Ungültige Zeichenkette.", "Invalid string.")
        end
        local length = tonumber(digits)
        if stop + length - 1 > #text then
            return nil, nil, ns.L("Daten abgeschnitten.", "Data truncated.")
        end
        return sub(text, stop, stop + length - 1), stop + length
    elseif tag == "n" then
        local body, stop = text:match("^([%d%.eE%+%-]+);()", pos + 1)
        local number = body and tonumber(body)
        if not number or number ~= number or number == huge or number == -huge then
            return nil, nil, ns.L("Ungültige Zahl.", "Invalid number.")
        end
        return number, stop
    elseif keyOnly then
        return nil, nil, ns.L("Ungültiger Schlüssel.", "Invalid key.")
    elseif tag == "t" then
        return true, pos + 1
    elseif tag == "f" then
        return false, pos + 1
    elseif tag == "{" then
        if depth >= MAX_DEPTH then
            return nil, nil, ns.L("Zu tief verschachtelt.", "Nested too deeply.")
        end
        local result = {}
        pos = pos + 1
        while sub(text, pos, pos) ~= "}" do
            if pos > #text then
                return nil, nil, ns.L("Daten abgeschnitten.", "Data truncated.")
            end
            local key, value, err
            key, pos, err = parseValue(text, pos, depth + 1, ctx, true)
            if err then
                return nil, nil, err
            end
            value, pos, err = parseValue(text, pos, depth + 1, ctx, false)
            if err then
                return nil, nil, err
            end
            result[key] = value
        end
        return result, pos + 1
    end
    return nil, nil, ns.L("Unbekanntes Datenformat.", "Unknown data format.")
end

-- The text without the white space around it. Linear: a long run of white space inside the text is never scanned twice (a
-- pattern anchored at the end tries every run from its start).
local function trim(text)
    local first = find(text, "%S")
    if not first then
        return ""
    end
    local last = #text
    while find(text, "^%s", last) do
        last = last - 1
    end
    return sub(text, first, last)
end

function Serialize.Decode(input)
    if type(input) ~= "string" then
        return failure("Keine Daten.", "No data.")
    end
    if #input > MAX_INPUT then
        return failure("Die Eingabe ist zu groß.", "The input is too large.")
    end
    input = trim(input)
    if sub(input, 1, #PREFIX) ~= PREFIX then
        return failure("Das ist kein ZENIAL-UI-Profil.", "This is not a ZENIAL UI profile.")
    end
    local flag = sub(input, #PREFIX + 1, #PREFIX + 1)
    if flag ~= "c" and flag ~= "p" then
        return failure("Unbekanntes Datenformat.", "Unknown data format.")
    end
    local text = base64Decode(sub(input, #PREFIX + 2))
    if not text then
        return failure("Die Daten sind beschädigt.", "The data is damaged.")
    end
    if flag == "c" then
        if not C.has.encoding then
            return failure("Dieser Client kann die Daten nicht entpacken.", "This client cannot unpack the data.")
        end
        text = C.call(C.enc.decompress, text)
        if type(text) ~= "string" then
            return failure("Die Daten sind beschädigt.", "The data is damaged.")
        end
    end
    if #text > MAX_TEXT then
        return failure("Die Eingabe ist zu groß.", "The input is too large.")
    end
    if sub(text, 1, 1) ~= "{" then
        return failure("Unbekanntes Datenformat.", "Unknown data format.")
    end
    local value, pos, err = parseValue(text, 1, 0, { count = 0 }, false)
    if err then
        return nil, err
    end
    if pos ~= #text + 1 then
        return failure("Unerwartete Daten am Ende.", "Unexpected trailing data.")
    end
    return value
end
