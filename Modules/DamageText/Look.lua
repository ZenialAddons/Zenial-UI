local ADDON, ns = ...

local C, E = ns.C, ns.E
local DT = ns.DT

-- The combat text on the player (Blizzard_CombatText). Two parts, neither of which writes a table of Blizzard's:
--   the font object CombatTextFont: font, outline, shadow (C-side state of the object, every new message reads it);
--   two post-hooks on the CombatText frame (AddMessage, OnUpdate): size, crit size, crit pop and colours, set on the font string
--   that was just added with the widget methods SetTextHeight and SetTextColor.
-- A hook leaves at once while no setting asks for anything (S.any false). The message text of AddMessage is secret in combat
-- and is never looked at; only the colour and the display type that the client passes along are.
local Look = {}
DT.Look = Look

local B = DT.BLIZZARD
local floor, abs, next, type = math.floor, math.abs, next, type

-- The state the hooks read: plain numbers, filled by Refresh. any = false means "do nothing".
local S = { any = false, sizeOn = false, critOn = false, critColorOn = false, colorsOn = false, installed = false,
    size = B.messageHeight, critMin = B.critMin, peak = B.critMin * B.critPop,
    cr = 1, cg = 1, cb = 1, pr = 1, pg = 1, pb = 1, sr = 1, sg = 1, sb = 1, hr = 1, hg = 1, hb = 1,
    pending = setmetatable({}, { __mode = "k" }) }
Look.state = S

local function differs(a, b)
    return abs(a - b) > 1e-6
end

-- Takes the settings (nil: the module is off) into the numbers and flags of the hooks.
function Look.Refresh(cfg)
    for fontString in next, S.pending do
        S.pending[fontString] = nil
    end
    if cfg == nil then
        S.any, S.sizeOn, S.critOn, S.critColorOn, S.colorsOn = false, false, false, false, false
        return
    end
    S.size = cfg.selfSize
    S.sizeOn = differs(cfg.selfSize, B.messageHeight)
    S.critMin = cfg.critSize
    S.peak = floor(cfg.critSize * cfg.critPop + 0.5)
    S.critOn = differs(cfg.critSize, B.critMin) or differs(cfg.critPop, B.critPop)
    S.critColorOn = cfg.critColorOn == true
    S.cr, S.cg, S.cb = cfg.critColor[1], cfg.critColor[2], cfg.critColor[3]
    S.colorsOn = cfg.colorsOn == true
    S.pr, S.pg, S.pb = cfg.colorPhysical[1], cfg.colorPhysical[2], cfg.colorPhysical[3]
    S.sr, S.sg, S.sb = cfg.colorSpell[1], cfg.colorSpell[2], cfg.colorSpell[3]
    S.hr, S.hg, S.hb = cfg.colorHeal[1], cfg.colorHeal[2], cfg.colorHeal[3]
    S.any = S.sizeOn or S.critOn or S.critColorOn or S.colorsOn
end

-- Hooks ----------------------------------------------------------------------------------------------------------------------------------

local function near(value, wanted)
    return type(value) == "number" and abs(value - wanted) <= DT.COLOR_TOLERANCE
end

-- The colour the client passed (damage, spell damage, heal) becomes the colour of the setting.
local function recolor(fontString, r, g, b)
    if near(r, B.physical[1]) and near(g, B.physical[2]) and near(b, B.physical[3]) then
        fontString:SetTextColor(S.pr, S.pg, S.pb)
    elseif near(r, B.spell[1]) and near(g, B.spell[2]) and near(b, B.spell[3]) then
        fontString:SetTextColor(S.sr, S.sg, S.sb)
    elseif near(r, B.heal[1]) and near(g, B.heal[2]) and near(b, B.heal[3]) then
        fontString:SetTextColor(S.hr, S.hg, S.hb)
    end
end

local function afterAdd(frame, _, _, r, g, b, displayType)
    local list = frame.activeFontStrings
    local count = type(list) == "table" and #list or 0
    local fontString = count > 0 and list[count]
    -- the string that was just added starts at scrollTime 0; when the client had no free string nothing was added
    if not fontString or fontString.scrollTime ~= 0 then
        return
    end
    if displayType == "crit" then
        if S.critOn then
            fontString:SetTextHeight(S.critMin)
            S.pending[fontString] = true
        end
        if S.critColorOn then
            fontString:SetTextColor(S.cr, S.cg, S.cb)
        elseif S.colorsOn then
            recolor(fontString, r, g, b)
        end
    else
        if S.sizeOn then
            fontString:SetTextHeight(S.size)
        end
        if S.colorsOn then
            recolor(fontString, r, g, b)
        end
    end
end

local function onAdd(...)
    if S.any then
        C.guard("damagetext.add", afterAdd, ...)
    end
end

-- The crit animation of the client (CombatText.lua OnUpdate) with the sizes of the settings: from critMin up to the peak within
-- CriticalHitScaleTime, back down by CriticalHitShrinkTime, then the size of the setting. The times are read, not written.
local function afterUpdate()
    local constants = _G.CombatTextConstants
    local scaleTime = constants and constants.CriticalHitScaleTime or B.scaleTime
    local shrinkTime = constants and constants.CriticalHitShrinkTime or B.shrinkTime
    local low, peak = S.critMin, S.peak
    for fontString in next, S.pending do
        if fontString.isCrit then
            local t = fontString.scrollTime
            if t <= scaleTime then
                fontString:SetTextHeight(floor(low + (peak - low) * t / scaleTime))
            elseif t <= shrinkTime then
                fontString:SetTextHeight(floor(peak - (peak - low) * (t - scaleTime) / (shrinkTime - scaleTime)))
            end
        else
            fontString:SetTextHeight(low)
            S.pending[fontString] = nil
        end
    end
end

local function onUpdate()
    if S.critOn and next(S.pending) ~= nil then
        C.guard("damagetext.update", afterUpdate)
    end
end

-- Installs the two hooks, once. True when they hang on the combat text frame (now or from an earlier call).
function Look.Install()
    if S.installed then
        return true
    end
    local frame = _G.CombatText
    if type(frame) ~= "table" or type(frame.AddMessage) ~= "function" or type(frame.HookScript) ~= "function"
        or type(_G.hooksecurefunc) ~= "function" then
        return false
    end
    local ok, err = pcall(function()
        _G.hooksecurefunc(frame, "AddMessage", onAdd)
        frame:HookScript("OnUpdate", onUpdate)
    end)
    if not ok then
        DT.Fail("hook", err)
        return false
    end
    S.installed = true
    return true
end

-- Waits for Blizzard_CombatText when it is not loaded yet; call from OnEnable (the handler goes with the module).
function Look.WaitForClient(module)
    if Look.Install() then
        return
    end
    local function onLoaded(_, name)
        if name == "Blizzard_CombatText" then
            E.Off("ADDON_LOADED", onLoaded)
            Look.Install()
        end
    end
    module:On("ADDON_LOADED", onLoaded)
end

-- Font object ------------------------------------------------------------------------------------------------------------------------

-- What the object had before the first change: { file, size, flags, ox, oy, sr, sg, sb, sa }. nil while it is unchanged.
local original

local function fontObject()
    local object = _G.CombatTextFont
    if type(object) == "table" and type(object.SetFont) == "function" and type(object.GetFont) == "function" then
        return object
    end
end

local function capture(object)
    if original then
        return original
    end
    local file, size, flags = object:GetFont()
    local ox, oy, sr, sg, sb, sa
    if type(object.GetShadowOffset) == "function" then
        ox, oy = object:GetShadowOffset()
    end
    if type(object.GetShadowColor) == "function" then
        sr, sg, sb, sa = object:GetShadowColor()
    end
    original = { file = file, size = size, flags = flags or "", ox = ox, oy = oy, sr = sr, sg = sg, sb = sb, sa = sa }
    return original
end

local function stripMono(flags)
    local parts = {}
    for token in string.gmatch(flags or "", "[^,%s]+") do
        if token ~= "MONOCHROME" then
            parts[#parts + 1] = token
        end
    end
    return table.concat(parts, ",")
end

-- The font file, flags and shadow offset the settings give the combat text, resolved against what the client had before. Used for
-- the object and by the preview. keep leaves the original in place.
function Look.Face(cfg)
    local base = original
    if not base then
        local object = fontObject()
        if object then
            local file, size, flags = object:GetFont()
            base = { file = file, size = size, flags = flags or "" }
            if type(object.GetShadowOffset) == "function" then
                base.ox, base.oy = object:GetShadowOffset()
            end
        else
            base = { file = _G.STANDARD_TEXT_FONT, size = 64, flags = "" }
        end
    end
    local flags = stripMono(base.flags)
    if cfg.selfOutline ~= "keep" then
        flags = DT.OUTLINE_FLAGS[cfg.selfOutline] or flags
    end
    if cfg.selfMonochrome == true then
        flags = flags == "" and "MONOCHROME" or (flags .. ",MONOCHROME")
    end
    local ox, oy = base.ox, base.oy
    local offset = DT.SHADOW_OFFSETS[cfg.selfShadow]
    if offset then
        ox, oy = offset[1], offset[2]
    end
    return DT.UsablePath(cfg.selfFont) or base.file, flags, ox, oy, base.size
end

local function wantsChange(cfg)
    -- a font that cannot be applied (other language, refused file) counts as "keep"
    return DT.UsablePath(cfg.selfFont) ~= nil or cfg.selfOutline ~= "keep" or cfg.selfShadow ~= "keep" or cfg.selfMonochrome == true
end

-- The object goes back to what it had before the first change.
function Look.RestoreFont()
    local object = fontObject()
    local base = original
    original = nil
    if not (object and base) then
        return
    end
    local ok, err = pcall(function()
        object:SetFont(base.file, base.size, base.flags)
        if base.ox ~= nil and type(object.SetShadowOffset) == "function" then
            object:SetShadowOffset(base.ox, base.oy)
        end
        if base.sr ~= nil and type(object.SetShadowColor) == "function" then
            object:SetShadowColor(base.sr, base.sg, base.sb, base.sa)
        end
    end)
    if not ok then
        DT.Fail("font.restore", err)
    end
end

-- Puts font, outline, shadow and monochrome of the settings on CombatTextFont (the size stays the object's own), or gives the
-- object back when nothing is asked for. Any time, also in combat: it is state of the font object, not of a frame.
function Look.ApplyFont(cfg)
    local object = fontObject()
    if object == nil then
        return false
    end
    if cfg == nil or not wantsChange(cfg) then
        Look.RestoreFont()
        return false
    end
    local ok, err = pcall(function()
        local base = capture(object)
        local file, flags, ox, oy = Look.Face(cfg)
        if object:SetFont(file, base.size, flags) == false then
            object:SetFont(base.file, base.size, base.flags) -- the client refused the file: keep what was there
        end
        if cfg.selfShadow ~= "keep" and type(object.SetShadowOffset) == "function" then
            object:SetShadowOffset(ox, oy)
            if cfg.selfShadow ~= "none" and type(object.SetShadowColor) == "function" then
                object:SetShadowColor(0, 0, 0, 1)
            end
        elseif base.ox ~= nil and type(object.SetShadowOffset) == "function" then
            object:SetShadowOffset(base.ox, base.oy)
            if base.sr ~= nil and type(object.SetShadowColor) == "function" then
                object:SetShadowColor(base.sr, base.sg, base.sb, base.sa)
            end
        end
    end)
    if not ok then
        DT.Fail("font.apply", err)
    end
    return ok
end

-- Everything off again: hooks do nothing, the object is as it was.
function Look.Disable()
    Look.Refresh(nil)
    Look.RestoreFont()
end
