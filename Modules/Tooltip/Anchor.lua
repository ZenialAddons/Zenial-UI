local ADDON, ns = ...

local C, L = ns.C, ns.L
local TT = ns.TT

-- Where tooltips appear and when they are suppressed. The client anchors a default tooltip in GameTooltip_SetDefaultAnchor
-- (Blizzard_SharedXML/SharedTooltipTemplates.lua: SetOwner with ANCHOR_NONE, then a point at the default container); the
-- post-hook on it moves the tooltip to the cursor or to the fixed layout item. The client's script does the anchoring
-- first; nothing is replaced.
--
-- At the cursor: the client's own cursor anchors (ANCHOR_CURSOR, _LEFT, _RIGHT) only offer a fixed place relative to the
-- pointer, so "below or above, to the right or left, flipped at the screen edge" is done here: the tooltip keeps the
-- client's ANCHOR_NONE owner and one corner is set to the pointer (plus the offsets) in UIParent coordinates. A driver
-- frame runs the OnUpdate only while such a tooltip is shown; it reads the pointer and the tooltip size and sets the point
-- only when one of them (or a setting) changed. It creates no table or string per frame.

local POINTS = { [true] = { [true] = "TOPLEFT", [false] = "TOPRIGHT" }, [false] = { [true] = "BOTTOMLEFT", [false] = "BOTTOMRIGHT" } }

local driver
local followTip, followOwner
-- what the tooltip was placed for last: pointer, scale, size and the four settings
local lx, ly, ls, lw, lh, lside, ldir, lox, loy

local function stopFollow()
    followTip, followOwner, lx = nil, nil, nil
    if driver then
        driver:Hide()
    end
end

-- One placement. Everything is in tooltip units (pixels divided by the tooltip's effective scale).
local function place(tip, cfg)
    local cx, cy = GetCursorPosition()
    local scale = tip:GetEffectiveScale()
    local w, h = tip:GetWidth(), tip:GetHeight()
    local side, dir, ox, oy = cfg.cursorSide, cfg.cursorDir, cfg.cursorX, cfg.cursorY
    if cx == lx and cy == ly and scale == ls and w == lw and h == lh and side == lside and dir == ldir and ox == lox
        and oy == loy then
        return
    end
    lx, ly, ls, lw, lh, lside, ldir, lox, loy = cx, cy, scale, w, h, side, dir, ox, oy
    local ui = _G.UIParent
    local uiScale = ui:GetEffectiveScale()
    local screenW, screenH = ui:GetWidth() * uiScale / scale, ui:GetHeight() * uiScale / scale
    local px, py = cx / scale, cy / scale
    -- the desired side, and the other one when the tooltip does not fit there (each axis on its own)
    local toRight, below = dir ~= "left", side ~= "above"
    if toRight then
        if px + ox + w > screenW then
            toRight = false
        end
    elseif px - ox - w < 0 then
        toRight = true
    end
    if below then
        if py - oy - h < 0 then
            below = false
        end
    elseif py + oy + h > screenH then
        below = true
    end
    tip:ClearAllPoints()
    tip:SetPoint(POINTS[below][toRight], ui, "BOTTOMLEFT", toRight and px + ox or px - ox, below and py - oy or py + oy)
end

local function step()
    local tip, cfg = followTip, TT.Active()
    if not tip or not cfg or cfg.anchor ~= "cursor" or not tip:IsShown() or tip:GetOwner() ~= followOwner then
        stopFollow()
        return
    end
    place(tip, cfg)
end

local function onUpdate()
    local ok, err = pcall(step)
    if not ok then
        C.LogFailure("tooltip.follow", err)
        stopFollow()
    end
end

local function startFollow(tooltip, parent)
    if not driver then
        driver = _G.CreateFrame("Frame")
        driver:Hide()
        driver:SetScript("OnUpdate", onUpdate)
    end
    followTip, followOwner, lx = tooltip, parent, nil
    driver:Show()
    place(tooltip, TT.Cfg())
end

local function atHolder(tooltip, holder)
    tooltip:ClearAllPoints()
    tooltip:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
    return true
end

-- The fixed position is a layout item of its own, created when it is first needed.
function TT.EnsureHolder()
    if TT.holder then
        return TT.holder
    end
    TT.holder = ns.Layout.Register("tooltip", {
        title = L("Tooltip", "Tooltip"), group = "interface",
        size = { 240, 100 },
        default = { point = "BOTTOMRIGHT", anchor = "screen", x = -16, y = 120 },
        resizable = false,
        protected = false,
    })
    return TT.holder
end

-- Post-hook of GameTooltip_SetDefaultAnchor(tooltip, parent)
function TT.OnDefaultAnchor(tooltip, parent)
    local cfg = TT.Active()
    if not cfg or type(tooltip) ~= "table" then
        return
    end
    if cfg.anchor == "cursor" and parent ~= nil then
        C.guard("tooltip.anchor", startFollow, tooltip, parent)
    elseif cfg.anchor == "fixed" and TT.holder then
        C.guard("tooltip.anchor", atHolder, tooltip, TT.holder)
    end
end

local MODIFIER = { shift = "IsShiftKeyDown", ctrl = "IsControlKeyDown", alt = "IsAltKeyDown" }

local function modifierDown(mode)
    local name = MODIFIER[mode]
    local fn = name and _G[name]
    return type(fn) == "function" and fn() == true
end

local function hideIfNeeded(tooltip)
    if tooltip:GetOwner() ~= _G.UIParent then
        return
    end
    if type(tooltip.IsTooltipType) ~= "function" or not tooltip:IsTooltipType(_G.Enum.TooltipDataType.Unit) then
        return
    end
    tooltip:Hide()
end

-- OnShow of GameTooltip (HookScript): unit tooltips of the world are not shown in combat; tooltips of interface elements
-- (owned by a frame of the interface) still are, and so is everything while the modifier key is held. The client does the
-- same thing for its edit mode in GameTooltip_OnShow.
function TT.OnShow(tooltip)
    local cfg = TT.Active()
    if not cfg or cfg.hideInCombat ~= true or not C.inCombat() or modifierDown(cfg.combatModifier) then
        return
    end
    C.guard("tooltip.combat", hideIfNeeded, tooltip)
end
