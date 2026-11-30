local ADDON, ns = ...

local C, D, E = ns.C, ns.D, ns.E
local MM = ns.MM

local max, type = math.max, type

-- The own part of the minimap module: a ZenialUI panel behind the map (hairline border, theme shadow, accent edge on
-- top) and the zone text bar. Both are children of Minimap, anchored to its edges: the map itself is never moved,
-- scaled or re-parented. The panel sits below the map's frame level (its border lies outside the map, so only the
-- fill is covered); the zone bar sits above it.
local ZONE_H = 16
local GAP = 2

local frames = {}
MM.frames = frames

-- Own frames take the pixel size of the root, whatever scale the map has (Edit Mode scales the map container).
function MM.Rescale()
    local back, zone, map = frames.back, frames.zone, _G.Minimap
    if not back or not map then
        return
    end
    local root, own = ns.Root:GetEffectiveScale(), map:GetEffectiveScale()
    if type(root) ~= "number" or type(own) ~= "number" or own <= 0 or root <= 0 then
        return
    end
    local scale = root / own
    back:SetScale(scale)
    zone:SetScale(scale)
    if MM.RescaleCollector then
        MM.RescaleCollector(scale)
    end
end

-- The height the zone bar takes outside the panel, in root units: above, below (the bar and its gap). The visible box of
-- the minimap (Module.lua) adds it to the panel.
function MM.ZoneExtent()
    local cfg = MM.Cfg()
    local mode = cfg and cfg.zoneText
    if mode == "top" then
        return ZONE_H + GAP, 0
    elseif mode == "bottom" then
        return 0, ZONE_H + GAP
    end
    return 0, 0
end

-- Builds the frames once. Returns false when there is no minimap to put them around.
function MM.Build()
    if frames.back then
        return true
    end
    local map = _G.Minimap
    if type(map) ~= "table" then
        return false
    end
    local pad = MM.PAD
    local back = CreateFrame("Frame", "ZenialUIMinimapFrame", map)
    back:SetPoint("TOPLEFT", map, "TOPLEFT", -pad, pad)
    back:SetPoint("BOTTOMRIGHT", map, "BOTTOMRIGHT", pad, -pad)
    back:SetFrameLevel(max(map:GetFrameLevel() - 1, 0))
    back:EnableMouse(false)
    D.panel(back, { surface = "bg", edge = "TOP" })
    back:Hide()

    local zone = CreateFrame("Frame", "ZenialUIMinimapZone", map)
    zone:SetHeight(ZONE_H)
    zone:SetFrameLevel(map:GetFrameLevel() + 3)
    D.panel(zone, { surface = "panel", edge = "LEFT" })
    zone.text = D.text(zone, "strong", "small", "theme")
    zone.text:SetPoint("LEFT", zone, "LEFT", 6, 0)
    zone.text:SetPoint("RIGHT", zone, "RIGHT", -6, 0)
    zone.text:SetJustifyH("LEFT")
    -- the bar is one line high: a long name is cut off at the end instead of wrapping out of the box
    zone.text:SetWordWrap(false)
    if type(zone.text.SetMaxLines) == "function" then
        zone.text:SetMaxLines(1)
    end
    zone:SetScript("OnMouseUp", function()
        if type(_G.ToggleWorldMap) == "function" then
            C.guard("minimap.worldmap", _G.ToggleWorldMap)
        end
    end)
    zone:Hide()
    frames.back, frames.zone = back, zone
    MM.Rescale()
    return true
end

-- Zone text --------------------------------------------------------------------------------------------------------

-- Colour by zone type, the same split as the client's own text (Mainline/Minimap.lua, Minimap_Update).
local function zoneColor(pvpType)
    if pvpType == "sanctuary" then
        return D.color("info")
    elseif pvpType == "arena" or pvpType == "hostile" or pvpType == "combat" then
        return D.color("danger")
    elseif pvpType == "friendly" then
        return D.color("success")
    elseif pvpType == "contested" then
        return D.color("warning")
    end
    return D.color("text")
end

-- GetMinimapZoneText (ZoneScriptDocumentation) and C_PvP.GetZonePVPInfo (PvpInfoDocumentation) -> pvpType, isSubZonePvP,
-- factionName. Without the colour source the text stays plain.
function MM.UpdateZone()
    local zone = frames.zone
    if not zone then
        return
    end
    local text = C.guard("minimap.zonetext", _G.GetMinimapZoneText)
    if type(text) ~= "string" then
        return
    end
    local pvpType
    if type(_G.C_PvP) == "table" and type(_G.C_PvP.GetZonePVPInfo) == "function" then
        pvpType = C.guard("minimap.zonepvp", _G.C_PvP.GetZonePVPInfo)
    end
    zone.text:SetText(text)
    zone.text:SetTextColor(zoneColor(type(pvpType) == "string" and pvpType or nil))
end

-- The zone text ends at the right edge of the bar, or left of `object` (Blizzard's clock, Blizzard.lua) when it sits
-- in the bar.
function MM.ZoneTextEnd(object)
    local zone = frames.zone
    if not zone or zone.textEnd == (object or false) then
        return
    end
    zone.textEnd = object or false
    zone.text:ClearAllPoints()
    zone.text:SetPoint("LEFT", zone, "LEFT", 6, 0)
    if object then
        zone.text:SetPoint("RIGHT", object, "LEFT", 4, 0)
    else
        zone.text:SetPoint("RIGHT", zone, "RIGHT", -6, 0)
    end
end

-- "inside" lays the bar over the top of the map for good, without panel and edge, with centred text. The panel keeps
-- its own pieces: fill, border and shadow follow its own settings (they survive a theme change), the accent edge is one
-- texture that only gets its alpha.
local function barePanel(zone, bare)
    if zone.zuiBare == bare then
        return
    end
    zone.zuiBare = bare
    local panel = zone.zuiPanel
    if panel then
        panel:SetBackgroundAlpha(bare and 0 or nil)
        if bare then
            panel:SetBorderColor(0, 0, 0, 0)
        else
            panel:SetBorderColor(nil, nil, nil, nil)
        end
        panel:SetShadowShown(not bare)
        if panel.edgeTex then
            panel.edgeTex:SetAlpha(bare and 0 or 1)
        end
    end
    zone.text:SetJustifyH(bare and "CENTER" or "LEFT")
end

-- "top" and "bottom" put the bar outside the panel, "hover" lays it over the top of the map while the mouse is over
-- it (the bar then takes no mouse), "inside" does the same all the time, "off" removes it.
function MM.LayoutZone()
    local zone, back, map = frames.zone, frames.back, _G.Minimap
    if not zone then
        return
    end
    local mode = MM.Cfg().zoneText
    zone:ClearAllPoints()
    if mode == "top" then
        zone:SetPoint("BOTTOMLEFT", back, "TOPLEFT", 0, GAP)
        zone:SetPoint("BOTTOMRIGHT", back, "TOPRIGHT", 0, GAP)
    elseif mode == "bottom" then
        zone:SetPoint("TOPLEFT", back, "BOTTOMLEFT", 0, -GAP)
        zone:SetPoint("TOPRIGHT", back, "BOTTOMRIGHT", 0, -GAP)
    elseif mode == "hover" or mode == "inside" then
        zone:SetPoint("TOPLEFT", map, "TOPLEFT", 0, 0)
        zone:SetPoint("TOPRIGHT", map, "TOPRIGHT", 0, 0)
    end
    barePanel(zone, mode == "inside")
    zone:EnableMouse(mode == "top" or mode == "bottom")
    MM.ShowZone(mode == "top" or mode == "bottom" or mode == "inside")
end

function MM.ShowZone(shown)
    local zone = frames.zone
    if zone then
        local on = shown == true and MM.state.maskOk == true
        zone:SetShown(on)
        if on then
            -- Blizzard's zone text never stays next to the own bar
            E.AfterCombat("zui_minimap_art", function()
                MM.SyncArt(true)
            end)
        end
    end
end

-- The own frames follow the state of the Blizzard part: they are shown only while the mask works.
function MM.SetOwnShown(shown)
    local back = frames.back
    if not back then
        return
    end
    back:SetShown(shown == true)
    local mode = MM.Cfg().zoneText
    MM.ShowZone(shown == true and (mode == "top" or mode == "bottom" or mode == "inside"))
end

-- Mouse-over of the map (hover mode)
function MM.OnMapEnter()
    local cfg = MM.Cfg()
    if cfg and cfg.zoneText == "hover" then
        MM.ShowZone(true)
    end
    MM.OnButtonsHover(true)
end

function MM.OnMapLeave()
    local cfg = MM.Cfg()
    if cfg and cfg.zoneText == "hover" then
        MM.ShowZone(false)
    end
    MM.OnButtonsHover(false)
end
