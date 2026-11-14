local ADDON, ns = ...

local D, UF, Anim = ns.D, ns.UF, ns.Anim

local UnitExists = UnitExists

-- Mouse-over highlight; on the target frame a short flash when the target changes.

local FLASH_SECONDS = 0.4

local function onTarget(frame)
    if frame.zuiKey == "target" and UnitExists("target") then
        Anim.flash(frame.zuiFlash, FLASH_SECONDS)
    end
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
        frame.zuiHoverTex:SetShown(on)
    end,
})
