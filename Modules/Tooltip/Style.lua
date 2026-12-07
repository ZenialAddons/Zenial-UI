local ADDON, ns = ...

local C, D, E = ns.C, ns.D, ns.E
local TT = ns.TT

local floor, type, ipairs = math.floor, type, ipairs

-- The look of the tooltip frames: a ZenialUI panel (surface, hairline, theme shadow) in place of the client's nine-slice
-- art, the design fonts, and the slim health bar. The panel is created on the tooltip frame itself (textures in the
-- background layers, so the text stays on top) and the nine-slice is made transparent, not removed: the client keeps
-- showing, hiding and colouring it. When no panel can be made the nine-slice gets the ZenialUI colours instead.
local NO_NOTO = { koKR = true, zhCN = true, zhTW = true }

local function makePanel(tooltip)
    -- the tooltips hang below UIParent, not below the root
    return D.panel(tooltip, { surface = "panel", ownScale = true })
end

-- Visual design family (Design/VisualDesigns.lua): the family plate goes on the panel of the tooltip (Kit.Family: no head
-- band, no frame over the text). The border colour the client or the module chose (item quality, rec.rgb) colours the inner
-- line of the plate. legacy, raid and modern draw nothing; with legacy selected no design is resolved at all.
local function familyRefresh(rec, tooltip, force)
    local Kit = ns.Kit
    if not Kit or not rec.panel then
        return
    end
    local VD = ns.VisualDesigns
    if not VD or (not rec.familyOn and not force and VD.Selected() == "legacy") then
        return
    end
    local rgb = rec.tinted and rec.rgb or nil
    local key = rgb and (rgb[1] .. ":" .. rgb[2] .. ":" .. rgb[3]) or ""
    if not force and rec.familyKey == key then
        return
    end
    local previous = rec.familyKey
    rec.familyKey = key
    if not force and rec.familyOn and previous ~= nil then
        -- the plate stands and only the colour of its line changes (item quality, back to plain): no new plate
        if rgb then
            rec.panel:SetFamilyLineColor(rgb[1], rgb[2], rgb[3], 1)
        else
            rec.panel:SetFamilyLineColor(nil)
        end
        return
    end
    rec.familyOn = Kit.Family(tooltip, { panel = rec.panel, rgb = rgb })
end

local function nineAlpha(slice, alpha)
    slice:SetAlpha(alpha)
    return true
end

local function nineColors(slice)
    local r, g, b = D.color("panel")
    slice:SetCenterColor(r, g, b, D.surfaceAlpha(ns.Theme.bgAlpha))
    r, g, b = D.color("line")
    slice:SetBorderColor(r, g, b, D.surfaceAlpha(ns.Theme.borderAlpha))
    return true
end

-- Skins one tooltip frame (once) and sets its border back to the plain line colour. The client calls
-- SharedTooltip_SetBackdropStyle on every show and hide, which is where this runs again.
function TT.Skin(tooltip)
    if type(tooltip) ~= "table" or tooltip.IsEmbedded or not TT.Known(tooltip) then
        return false
    end
    local skins = TT.state.skins
    local rec = skins[tooltip]
    if not rec then
        local panel = C.guard("tooltip.panel", makePanel, tooltip)
        rec = { panel = panel }
        skins[tooltip] = rec
        local slice = tooltip.NineSlice
        if type(slice) == "table" then
            if panel then
                C.guard("tooltip.nine", nineAlpha, slice, 0)
            else
                C.guard("tooltip.nine.color", nineColors, slice)
            end
        end
    elseif rec.tinted and rec.panel then
        rec.tinted = false
        rec.rgb = nil
        rec.panel:SetBorderColor(nil)
    end
    C.guard("tooltip.family", familyRefresh, rec, tooltip)
    return rec.panel ~= nil
end

-- Border colour of one tooltip (item quality). Without a panel the nine-slice border takes it.
function TT.Tint(tooltip, r, g, b)
    local rec = TT.state.skins[tooltip]
    if not rec then
        return
    end
    if rec.panel then
        rec.tinted = true
        rec.rgb = { r, g, b }
        rec.panel:SetBorderColor(r, g, b, 1)
        C.guard("tooltip.family", familyRefresh, rec, tooltip)
    elseif type(tooltip.NineSlice) == "table" then
        rec.tinted = true
        C.guard("tooltip.nine.border", function()
            tooltip.NineSlice:SetBorderColor(r, g, b, 1)
            return true
        end)
    end
end

-- The design choice changed: every skinned tooltip draws (or drops) the family again.
E.On("ZUI_THEME_CHANGED", function()
    for tooltip, rec in pairs(TT.state.skins) do
        C.guard("tooltip.family", familyRefresh, rec, tooltip, true)
    end
end, "ttfamily")

function TT.SkinAll()
    for _, name in ipairs(TT.FRAMES) do
        local tooltip = _G[name]
        if tooltip then
            TT.Skin(tooltip)
        end
    end
end

-- Fonts -------------------------------------------------------------------------------------------------------------

local function setFont(font, file, size)
    return font:SetFont(file, size, "") ~= false
end

-- The three shared tooltip font objects take the design fonts; fontScale multiplies the base sizes. Korean and Chinese
-- clients keep the client's fonts (the design fonts have no glyphs for them).
function TT.ApplyFonts()
    local cfg = TT.Cfg()
    if not cfg or NO_NOTO[GetLocale()] then
        return
    end
    local scale = cfg.fontScale
    if type(scale) ~= "number" or scale <= 0 then
        scale = 1
    end
    for _, def in ipairs(TT.FONTS) do
        local font = _G[def[1]]
        if type(font) == "table" and type(font.SetFont) == "function" then
            local size = floor(def[3] * scale + 0.5)
            if not C.guard("tooltip.font", setFont, font, D.fonts[def[2]] or D.fonts.body, size) then
                C.guard("tooltip.font.fallback", setFont, font, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size)
            end
        end
    end
end

-- Health bar -----------------------------------------------------------------------------------------------------------

local bar = { color = { 0.24, 0.81, 0.56 } }
TT.bar = bar

local function statusBar()
    local tip = _G.GameTooltip
    return tip and tip.StatusBar or _G.GameTooltipStatusBar
end

local function styleBar(frame)
    local theme = ns.Theme
    frame:SetStatusBarTexture(D.tex[theme.barTexture] or D.tex.BarSoft)
    frame:SetHeight(4)
    if not bar.bg then
        bar.bg = frame:CreateTexture(nil, "BACKGROUND")
        bar.bg:SetAllPoints(frame)
    end
    local r, g, b = D.color("bg")
    bar.bg:SetColorTexture(r, g, b, 0.9)
    frame:SetStatusBarColor(bar.color[1], bar.color[2], bar.color[3])
    return true
end

-- "styled": a slim flat bar in the colour of the unit; "hidden": hidden whenever the client shows it. The values stay the
-- client's business (it feeds the bar from its own secret-safe path).
function TT.ApplyBar()
    local cfg = TT.Cfg()
    local frame = statusBar()
    if not cfg or type(frame) ~= "table" then
        return
    end
    if cfg.healthBar == "hidden" then
        C.guard("tooltip.bar.hide", function()
            frame:Hide()
            return true
        end)
    else
        C.guard("tooltip.bar", styleBar, frame)
    end
end

function TT.SetBarColor(r, g, b)
    bar.color[1], bar.color[2], bar.color[3] = r, g, b
    local cfg, frame = TT.Cfg(), statusBar()
    if cfg and cfg.healthBar == "styled" and type(frame) == "table" then
        frame:SetStatusBarColor(r, g, b)
    end
end

-- Post-hook of HealthBar_OnValueChanged: the client colours the bar green on every value change.
function TT.OnBarValue(frame)
    local cfg = TT.Active()
    if cfg and cfg.healthBar == "styled" and frame == statusBar() then
        frame:SetStatusBarColor(bar.color[1], bar.color[2], bar.color[3])
    end
end
