local ADDON, ns = ...

local D, UF, Anim = ns.D, ns.UF, ns.Anim

local UnitExists = UnitExists

-- Mouse-over highlight; on the target frame a short flash when the target changes. A frame with an identity lights and flashes the
-- line of its plate (Family.lua, PlateHover and PlateFlash), never a rectangle over its silhouette; a recipe without a line shows
-- neither.

local FLASH_SECONDS = 0.4
local HOVER_ALPHA, HOVER_IN, HOVER_OUT = 0.55, 0.15, 0.25

local function onTarget(frame)
    if frame.zuiKey ~= "target" or not UnitExists("target") then
        return
    end
    local geo = frame.zuiGeo
    if geo and geo.identity then
        local tex = frame.zuiIdFlashTex
        if tex then
            for i = 1, 3 do
                if tex[i] then
                    Anim.flash(tex[i], FLASH_SECONDS)
                end
            end
        end
        return
    end
    Anim.flash(frame.zuiFlash, FLASH_SECONDS)
end

UF.Element("highlight", {
    globalEvents = { "PLAYER_TARGET_CHANGED" },
    on = { PLAYER_TARGET_CHANGED = onTarget },
    Update = function() end,

    Create = function(frame)
        local layer = UF.TextLayer(frame)
        local hover = layer:CreateTexture(nil, "BACKGROUND")
        hover:SetAllPoints(layer)
        hover:Hide()
        local flash = layer:CreateTexture(nil, "BACKGROUND")
        flash:SetAllPoints(layer)
        flash:SetAlpha(0)
        frame.zuiHoverTex, frame.zuiFlash = hover, flash
    end,

    Style = function(frame)
        frame.zuiHoverTex:SetColorTexture(1, 1, 1, 0.07)
        local r, g, b = D.color("accent")
        frame.zuiFlash:SetColorTexture(r, g, b, 0.35)
    end,

    Hover = function(frame, on)
        local geo = frame.zuiGeo
        if geo and geo.identity then
            frame.zuiHoverTex:Hide()
            local tex = frame.zuiIdHoverTex
            if tex then
                for i = 1, 3 do
                    if tex[i] then
                        Anim.fade(tex[i], on and HOVER_ALPHA or 0, on and HOVER_IN or HOVER_OUT)
                    end
                end
            end
            return
        end
        frame.zuiHoverTex:SetShown(on)
    end,
})
