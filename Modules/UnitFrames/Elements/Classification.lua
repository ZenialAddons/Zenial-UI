local ADDON, ns = ...

local C, D, UF, Pixel = ns.C, ns.D, ns.UF, ns.Pixel

local UnitClassification = UnitClassification
local secret = C.secret
local px = Pixel.px

-- Elite, rare and boss mobs on the unit frames and (through UF.Class) on the nameplates.
--
-- UnitClassification returns "worldboss", "rareelite", "elite", "rare", "normal", "trivial" or "minus"; the
-- documentation marks no secret return, but the value is still checked with the addon's secret test: a secret value
-- is never looked at and shows nothing. Everything else ("normal", "trivial", "minus", nothing) shows nothing too.
--
-- Look: elite = gold, rare = silver, boss = the danger colour, rare elite = silver badge with a gold edge. On a unit
-- frame the accent edge of the chrome and a thin outline around the frame take the colour and a small badge sits
-- beside the level (replacing the "+" of the level text). The glyphs: the crown of the micro icon atlas (elite), its
-- star (rare, rare elite) and the skull of the main atlas (boss).

local Class = {}
UF.Class = Class

local KIND = { elite = "elite", rare = "rare", rareelite = "rareelite", worldboss = "boss" }

-- Plain classification text -> kind, nil for anything that is not worth a mark.
function Class.Of(value)
    if secret(value) or type(value) ~= "string" then
        return nil
    end
    return KIND[value]
end

-- The kind of a unit. Raises like the client call does for a unit it refuses; callers guard or run inside a pcall.
function Class.OfUnit(unit)
    return Class.Of(UnitClassification(unit))
end

-- The colour of the edge, outline and border (r, g, b), then the colour of the badge. A rare elite is both: a gold
-- edge for the elite, a silver badge for the rare.
function Class.Colors(kind)
    local gold, silver = "elite", "rare"
    if kind == "elite" then
        local r, g, b = D.color(gold)
        return r, g, b, r, g, b
    elseif kind == "rare" then
        local r, g, b = D.color(silver)
        return r, g, b, r, g, b
    elseif kind == "rareelite" then
        local r, g, b = D.color(gold)
        local sr, sg, sb = D.color(silver)
        return r, g, b, sr, sg, sb
    end
    local r, g, b = D.color("danger")
    return r, g, b, r, g, b
end

-- Puts the glyph of `kind` on a texture and colours it. Returns false when the atlas has no such glyph.
function Class.SetBadge(texture, kind)
    local ok
    if kind == "boss" then
        ok = D.setIcon(texture, "dead")
    else
        ok = D.setMicroIcon(texture, "star")
    end
    local _, _, _, r, g, b = Class.Colors(kind)
    texture:SetVertexColor(r, g, b)
    return ok
end

local TRACKED = { target = true, targettarget = true, focus = true, focustarget = true }

-- The setting of the unit frames module (one switch for every frame).
function Class.SettingOn()
    local db = ns.DB.profile
    local uf = db and db.modules and db.modules.unitframes
    return not (uf and uf.highlightElite == false)
end

-- Target, focus, their targets and the boss frames; never the player and the pet.
function Class.Applies(frame)
    return (TRACKED[frame.zuiKey] == true or frame.zuiBoss == true) and Class.SettingOn()
end

local SIDES = { "top", "bottom", "left", "right" }

local function badgeSize(frame)
    local size = frame.zuiH * 0.3
    return size < 12 and 12 or (size > 14 and 14 or size)
end

-- Shows or clears the marks for `kind` and lets the chrome and the level text follow. Only runs work on a change.
local function apply(frame, kind)
    if not frame.zuiClassOn then
        kind = nil
    end
    -- the pill look shows the kind through its shape (inner line of the pill, ring of the medallion), a family plate through its
    -- inner line and the bevel of the socket (UF.Family), not through a rectangle around the whole frame
    local pill = frame.zuiGeo ~= nil and (frame.zuiGeo.round ~= nil or (UF.Family ~= nil and UF.Family.Plated(frame)))
    if frame.zuiClassKind == kind and frame.zuiClassShown == (kind ~= nil) and frame.zuiClassPill == pill then
        return
    end
    frame.zuiClassKind = kind
    frame.zuiClassShown = kind ~= nil
    frame.zuiClassPill = pill
    local badge, outline = frame.zuiClassBadge, frame.zuiClassOutline
    if kind then
        local r, g, b = Class.Colors(kind)
        Class.SetBadge(badge, kind)
        local size = badgeSize(frame)
        badge:SetSize(size, size)
        badge:Show()
        for i = 1, #SIDES do
            outline.lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
        end
        outline:SetShown(not pill)
    else
        badge:Hide()
        outline:Hide()
    end
    if UF.RefreshPortraitRing then
        UF.RefreshPortraitRing(frame)
    end
    -- the edge colour and the room the badge takes in front of the name
    if UF.RefreshEdge then
        UF.RefreshEdge(frame)
    end
    if UF.LayoutBars and frame.zuiGeo then
        UF.LayoutBars(frame)
    end
end

local function update(frame)
    apply(frame, Class.OfUnit(frame.unit))
end

UF.Element("classification", {
    events = { "UNIT_CLASSIFICATION_CHANGED" },
    Update = update,

    Enabled = function(frame)
        return Class.Applies(frame)
    end,

    Create = function(frame)
        local layer = UF.TextLayer(frame)
        frame.zuiClassBadge = layer:CreateTexture(nil, "OVERLAY")
        frame.zuiClassBadge:Hide()
        -- a thin outline around the whole frame, above the bars and below the texts
        local outline = CreateFrame("Frame", nil, frame)
        outline:SetAllPoints(frame)
        outline:SetFrameLevel(frame:GetFrameLevel() + 18)
        outline.lines = {}
        for i = 1, #SIDES do
            outline.lines[SIDES[i]] = outline:CreateTexture(nil, "OVERLAY")
        end
        outline:Hide()
        frame.zuiClassOutline = outline
    end,

    Style = function(frame)
        frame.zuiClassOn = Class.Applies(frame)
        local outline, t = frame.zuiClassOutline, px(1)
        local lines = outline.lines
        for i = 1, #SIDES do
            lines[SIDES[i]]:ClearAllPoints()
        end
        lines.top:SetPoint("TOPLEFT", outline, "TOPLEFT", 0, 0)
        lines.top:SetPoint("TOPRIGHT", outline, "TOPRIGHT", 0, 0)
        lines.top:SetHeight(t)
        lines.bottom:SetPoint("BOTTOMLEFT", outline, "BOTTOMLEFT", 0, 0)
        lines.bottom:SetPoint("BOTTOMRIGHT", outline, "BOTTOMRIGHT", 0, 0)
        lines.bottom:SetHeight(t)
        lines.left:SetPoint("TOPLEFT", outline, "TOPLEFT", 0, -t)
        lines.left:SetPoint("BOTTOMLEFT", outline, "BOTTOMLEFT", 0, t)
        lines.left:SetWidth(t)
        lines.right:SetPoint("TOPRIGHT", outline, "TOPRIGHT", 0, -t)
        lines.right:SetPoint("BOTTOMRIGHT", outline, "BOTTOMRIGHT", 0, t)
        lines.right:SetWidth(t)
        if not frame.zuiClassOn then
            -- switched off (or a frame that never had it): nothing stays behind, the full update that follows the
            -- restyle puts the "+" back
            frame.zuiClassKind, frame.zuiClassShown = nil, nil
            frame.zuiClassBadge:Hide()
            outline:Hide()
        else
            -- a theme change: the marks are painted again
            frame.zuiClassShown = nil
        end
    end,

    Preview = function(frame, fake)
        apply(frame, Class.Of(fake.classification))
    end,
})

-- The size the badge takes in front of the name (zero without a badge).
function Class.Room(frame)
    if frame.zuiClassKind then
        return badgeSize(frame) + 2
    end
    return 0
end
