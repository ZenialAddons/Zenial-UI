local ADDON, ns = ...

local C, AB = ns.C, ns.AB

-- Key bindings. The client keeps firing Blizzard's (hidden) buttons for ACTIONBUTTONn and MULTIACTIONBARnBUTTONn,
-- so every ZenialUI button mirrors the keys of its binding command with an override binding that clicks the
-- button itself (SetOverrideBindingClick, signature as used by RestrictedFrames.lua:545). Override bindings are
-- protected: they are rebuilt out of combat only. A button with the click wrapper (AB.WrapClick) is clicked with the
-- virtual button "Keybind", so its wrapper can tell a key from a real mouse press; the others keep "LeftButton".

local MODIFIERS = {
    SHIFT = { "SHIFT_KEY_TEXT", "S" },
    CTRL = { "CTRL_KEY_TEXT", "C" },
    ALT = { "ALT_KEY_TEXT", "A" },
    META = { "META_KEY_TEXT", "M" },
}

local SPECIAL = {
    SPACE = "Spc", ENTER = "Ent", BACKSPACE = "Bsp", TAB = "Tab", ESCAPE = "Esc", DELETE = "Del", INSERT = "Ins",
    HOME = "Hom", END = "End", PAGEUP = "PgU", PAGEDOWN = "PgD", UP = "Up", DOWN = "Dn", LEFT = "Lt", RIGHT = "Rt",
    CAPSLOCK = "Cap", MOUSEWHEELUP = "WhU", MOUSEWHEELDOWN = "WhD",
    NUMPADPLUS = "N+", NUMPADMINUS = "N-", NUMPADMULTIPLY = "N*", NUMPADDIVIDE = "N/", NUMPADDECIMAL = "N.",
    NUMPADENTER = "NEn", NUMLOCK = "NLk", PRINTSCREEN = "Prt", SCROLLLOCK = "Scr", PAUSE = "Pau",
}

-- The first n characters of an UTF-8 string.
local function prefix(text, n)
    local count, i, len = 0, 1, #text
    while i <= len and count < n do
        local byte = string.byte(text, i)
        i = i + (byte >= 240 and 4 or byte >= 224 and 3 or byte >= 192 and 2 or 1)
        count = count + 1
    end
    return string.sub(text, 1, i - 1)
end

local function modifierLetter(name)
    local info = MODIFIERS[name]
    local localized = _G[info[1]]
    if type(localized) == "string" and localized ~= "" then
        return string.upper(prefix(localized, 1))
    end
    return info[2]
end

-- "SHIFT-BUTTON3" -> "SM3", "CTRL-NUMPAD4" -> "CN4", "ALT-MOUSEWHEELUP" -> "AWhU". Modifiers are single letters
-- taken from the client's localized key names; keys the table does not know fall back to the client's own name,
-- cut to four characters.
function AB.ShortKey(key)
    if type(key) ~= "string" or key == "" then
        return ""
    end
    local mods, rest = "", key
    while true do
        local head, tail = string.match(rest, "^(%u+)%-(.+)$")
        if head and MODIFIERS[head] then
            mods = mods .. modifierLetter(head)
            rest = tail
        else
            break
        end
    end
    local base = SPECIAL[rest]
    if not base then
        local number = string.match(rest, "^BUTTON(%d+)$")
        if number then
            base = "M" .. number
        else
            number = string.match(rest, "^NUMPAD(%d)$")
            if number then
                base = "N" .. number
            else
                number = string.match(rest, "^PAD(%d+)$")
                if number then
                    base = "P" .. number
                end
            end
        end
    end
    if not base then
        local localized = _G["KEY_" .. rest]
        if string.len(rest) == 1 then
            base = rest
        elseif type(localized) == "string" and localized ~= "" then
            base = prefix(localized, 4)
        else
            base = prefix(rest, 4)
        end
    end
    return mods .. base
end

function AB.BindingCommand(b)
    if b.zuiCommand then
        return b.zuiCommand -- a button beside the bars (AB.Keybind.Add)
    end
    local spec = b.zuiBar.spec -- the pet and stance bars carry their own binding prefix
    return (spec and spec.binding or AB.BARS[b.zuiBar.n].binding) .. b.zuiIndex
end

local function firstKey(b)
    local key = C.guard("actionbars.binding", GetBindingKey, AB.BindingCommand(b))
    if not key then
        key = C.guard("actionbars.binding", GetBindingKey, "CLICK " .. b:GetName() .. ":LeftButton")
    end
    return key
end

function AB.KeyText(b)
    local key = firstKey(b)
    if not key then
        return ""
    end
    return AB.ShortKey(key)
end

function AB.UpdateHotkeys()
    local list = AB.list
    for i = 1, #list do
        local b = list[i]
        local text = AB.KeyText(b)
        if b.zuiKeyText ~= text then
            b.zuiKeyText = text
            AB.UpdateTexts(b)
        end
    end
end

local function setBindings(bar, header)
    local count = bar.count or 0
    for i = 1, count do
        local b = bar.buttons[i]
        local keys = { GetBindingKey(AB.BindingCommand(b)) }
        local click = b.zuiClickGuard == true and "Keybind" or "LeftButton"
        for j = 1, #keys do
            SetOverrideBindingClick(header, false, keys[j], b:GetName(), click)
        end
    end
    return true
end

local function clear(header)
    ClearOverrideBindings(header)
    return true
end

-- Out of combat only. A bar that is disabled (or the whole module while passive) has no override bindings, so the
-- client's own binding fires Blizzard's button again.
function AB.MirrorBar(bar)
    if not bar or not bar.header then
        return
    end
    C.guard("actionbars.bindings.clear", clear, bar.header)
    if bar.active and not AB.passive then
        C.guard("actionbars.bindings.set", setBindings, bar, bar.header)
    end
end

function AB.MirrorBindings()
    for n = 1, AB.NUM_BARS do
        AB.MirrorBar(AB.bars[n])
    end
    local specials = AB.specials
    for i = 1, #specials do
        AB.MirrorBar(specials[i])
    end
end

function AB.ClearBindings(bar)
    if bar.header then
        C.guard("actionbars.bindings.clear", clear, bar.header)
    end
end
