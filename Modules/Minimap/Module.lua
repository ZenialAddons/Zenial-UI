local ADDON, ns = ...

local C, E, L = ns.C, ns.E, ns.L
local MM = ns.MM

-- The minimap module: restyles Blizzard's minimap (mask, frame, zone text, buttons). It never re-parents MinimapCluster
-- or Minimap. While the setting "moveInLayout" is on, MinimapCluster (an Edit Mode system: Minimap.xml,
-- EditModeMinimapSystemTemplate) is a layout item of ZenialUI: anchored to its holder and scaled by it with the Base
-- methods of Edit Mode (Layout/Systems.lua); everything inside the cluster (header, tracking, zone text, the map) follows
-- the cluster. The size Edit Mode gives the map (its container's scale) stays Blizzard's. There is no OnDisable:
-- switching the module off takes a reload, because the client's frames were restyled.
local M = ns.Modules.New("minimap", {
    title = L("Minimap", "Minimap"),
    desc = L("Quadratische oder runde Karte, Rahmen, Zonentext und Schaltflächen im ZENIAL-Stil.",
        "Square or round map, border, zone text and buttons in the ZENIAL style."),
    group = "interface",
    default = true,
    conflicts = { "SexyMap", "ElvUI" },
})
ns.MinimapMod = M

local type = type

-- The screen rectangle of a frame (left, right, top, bottom): its rectangle times its effective scale. Nothing when the
-- frame cannot tell or a value is missing or secret.
local function plain(v)
    return type(v) == "number" and not C.secret(v)
end

local function screenRect(f)
    if type(f) ~= "table" or type(f.GetLeft) ~= "function" or type(f.GetRight) ~= "function"
        or type(f.GetTop) ~= "function" or type(f.GetBottom) ~= "function" or type(f.GetEffectiveScale) ~= "function" then
        return nil
    end
    local l, r, t, b, s = f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom(), f:GetEffectiveScale()
    if plain(l) and plain(r) and plain(t) and plain(b) and plain(s) and s > 0 then
        return l * s, r * s, t * s, b * s
    end
    return nil
end

local function showsCoords()
    local cvar = type(_G.C_CVar) == "table" and _G.C_CVar.GetCVarBool or _G.GetCVarBool
    return type(cvar) == "function" and cvar("minimapShowPlayerCoords") == true
end

-- What one sees of the cluster, as margins inside it (left, right, top, bottom) in units of the cluster: the map and the
-- own panel (MM.PAD around it), the zone bar and the player coordinates. The rest of the cluster is empty margin that
-- reaches over the holder. Nothing while the own parts are not in use, or when a value is missing.
function MM.Box(cluster)
    if MM.state.maskOk ~= true then
        return nil
    end
    local cl, cr, ct, cb = screenRect(cluster)
    local ml, mr, mt, mb = screenRect(_G.Minimap)
    local root, scale = ns.Root:GetEffectiveScale(), cluster:GetEffectiveScale()
    if not cl or not ml or not plain(root) or not plain(scale) or root <= 0 or scale <= 0 then
        return nil
    end
    local own = root / scale -- one root unit in units of the cluster
    local above, below = MM.ZoneExtent()
    local pad = MM.PAD * own
    local left, right = (ml - cl) / scale - pad, (cr - mr) / scale - pad
    local top, bottom = (ct - mt) / scale - pad - above * own, (mb - cb) / scale - pad - below * own
    local coords = cluster.MinimapContainer and cluster.MinimapContainer.PlayerCoords
    if type(coords) == "table" and showsCoords() then
        local _, _, _, coordsBottom = screenRect(coords)
        if not coordsBottom then
            return nil
        end
        bottom = math.min(bottom, (coordsBottom - cb) / scale)
    end
    return left, right, top, bottom
end

-- MinimapCluster as a layout item (the item "minimap"). Edit Mode anchors it in ApplySystemAnchor (no managed frame: the
-- right action bars follow it, it does not follow them); a post-hook of that puts the own anchor back. The cluster is
-- scaled itself (SetScaleBase): Edit Mode's own minimap size scales the container inside it (SetEditModeScale), never the
-- cluster, and the own frames follow the effective scale of the map (MM.Rescale). The holder is the visible box (MM.Box):
-- the map with its panel, the zone bar and the coordinates; the cluster hangs offset on it, so its empty margin reaches
-- over the holder. The cluster is a ResizeLayoutFrame and resizes itself: Edit Mode's header and size updates move the
-- container (SetHeaderUnderneath), then call Layout, so the box is measured again after each of them, and the corners
-- of the difficulty and the indicator frame are put back (MM.SyncIndicators).
-- Known limit: while the cluster counts as default-positioned, Blizzard takes the space above its right action bars
-- from MinimapCluster:GetBottom() (EditModeManagerFrameMixin:GetRightActionBarTopLimit, UpdateRightActionBarPositions)
-- and scales MultiBarRight with it. With the minimap placed low on the right and Blizzard's right bars shown (the own
-- action bars off) that space can reach zero or less and Blizzard calls SetScale with it. No guard: keep the minimap
-- high, or let ZENIAL UI's action bars replace Blizzard's.
MM.system = ns.Systems.New({
    id = "minimap", title = L("Minimap", "Minimap"), group = "interface",
    place = { point = "TOPRIGHT", anchor = "screen", x = 0, y = 0 }, -- where Blizzard's layouts put it
    size = { 256, 256 }, measure = { w = true, h = true }, scalable = true, corner = "TOPRIGHT",
    path = "modules.minimap.moveInLayout",
    find = function() return _G.MinimapCluster end,
    hooks = { { target = function() return _G.MinimapCluster end, name = "ApplySystemAnchor" } },
    box = function(frame) return MM.Box(frame) end,
    after = function() MM.Rescale() end,
})

-- The visible box changed (zone bar, mask, map size, coordinates): the holder follows.
local function relayout()
    if MM.system then
        MM.system.Relayout()
    end
end
MM.Relayout = relayout

local ZONE_EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA" }

local function report(key, err)
    C.LogFailure(key, err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

-- Libraries that place buttons around the minimap ask for its shape. The global is defined only when no other addon
-- has done it already, and only while this module runs.
local function defineShape()
    if _G.GetMinimapShape == nil then
        _G.GetMinimapShape = function()
            local cfg = MM.Cfg()
            return cfg and cfg.shape == "round" and "ROUND" or "SQUARE"
        end
        MM.ownsShape = true
    end
end

-- Hooks are installed once; each checks that the module runs before it does anything. The client's skin sets its own mask
-- through Minimap:SetMaskTexture whenever the rotateMinimap CVar changes (Camelot/Skin.lua), so the hook puts ours back
-- once the client is done. SetEditModeScale runs before Edit Mode moves the container and resizes the cluster, so
-- SetHeaderUnderneath and Layout measure the box again after it. Nothing here calls Blizzard: the relayout only
-- anchors the cluster with the Base methods and the indicators only anchor four frames, so no hook starts another.
local function install()
    if MM.state.hooked then
        return
    end
    MM.state.hooked = true
    local map, cluster = _G.Minimap, _G.MinimapCluster
    if type(_G.hooksecurefunc) ~= "function" then
        return
    end
    C.guard("minimap.hook.mask", function()
        _G.hooksecurefunc(map, "SetMaskTexture", function(_, asset)
            if M.active and not MM.state.applying and asset ~= MM.Mask() then
                E.AfterCombat("zui_minimap_mask", function()
                    local ok = MM.ApplyMask()
                    local changed = MM.state.maskOk ~= ok
                    MM.state.maskOk = ok
                    if changed then
                        MM.SetOwn(ok)
                        relayout()
                    end
                end)
            end
        end)
        return true
    end)
    if type(cluster) == "table" and type(cluster.SetEditModeScale) == "function" then
        C.guard("minimap.hook.scale", function()
            _G.hooksecurefunc(cluster, "SetEditModeScale", function()
                if M.active then
                    MM.Rescale()
                    relayout()
                end
            end)
            return true
        end)
    end
    if type(cluster) == "table" and type(cluster.SetHeaderUnderneath) == "function" then
        C.guard("minimap.hook.header", function()
            _G.hooksecurefunc(cluster, "SetHeaderUnderneath", function()
                if M.active then
                    MM.SyncIndicators()
                    relayout()
                end
            end)
            return true
        end)
    end
    if type(cluster) == "table" and type(cluster.Layout) == "function" then
        C.guard("minimap.hook.layout", function()
            _G.hooksecurefunc(cluster, "Layout", function()
                if M.active then
                    relayout()
                end
            end)
            return true
        end)
    end
    if type(_G.MiniMapIndicatorFrame_UpdatePosition) == "function" then
        C.guard("minimap.hook.indicator", function()
            _G.hooksecurefunc("MiniMapIndicatorFrame_UpdatePosition", function()
                if M.active then
                    MM.SyncIndicators()
                end
            end)
            return true
        end)
    end
    if type(_G.CVarCallbackRegistry) == "table" and type(_G.CVarCallbackRegistry.RegisterCallback) == "function" then
        C.guard("minimap.hook.coords", function()
            _G.CVarCallbackRegistry:RegisterCallback("minimapShowPlayerCoords", function()
                if M.active then
                    relayout()
                end
            end, MM)
            return true
        end)
    end
    if type(map.HookScript) == "function" then
        C.guard("minimap.hook.hover", function()
            map:HookScript("OnEnter", function()
                if M.active then
                    MM.OnMapEnter()
                end
            end)
            map:HookScript("OnLeave", function()
                if M.active then
                    MM.OnMapLeave()
                end
            end)
            return true
        end)
    end
end

function M:OnEnable()
    if type(_G.Minimap) ~= "table" or type(_G.MinimapCluster) ~= "table" then
        error(L("Die Minimap fehlt.", "The minimap is missing."))
    end
    defineShape()
    install()
    MM.Apply()
    for _, event in ipairs(ZONE_EVENTS) do
        self:On(event, function()
            MM.UpdateZone()
        end)
    end
    self:On("PLAYER_ENTERING_WORLD", function()
        MM.Rescale()
        MM.Apply()
    end)
    self:On("ZUI_SCALE_CHANGED", MM.Rescale)
    self:On("UI_SCALE_CHANGED", MM.Rescale)
    MM.system.Enable()
    MM.state.started = true
    MM.SyncButtons()
end

-- The zone text mode only moves the zone bar; every other setting goes through the Blizzard part, which touches only the
-- frames whose state changes.
function M:OnSettings(path)
    local ok, err
    if path == "modules.minimap.moveInLayout" then
        return -- the layout system follows it (Layout/Systems.lua)
    elseif path == "modules.minimap.buttonsOnHover" then
        ok, err = pcall(MM.SyncButtons)
    elseif path == "modules.minimap.zoneText" then
        ok, err = pcall(function()
            MM.LayoutZone()
            MM.SyncClock()
            relayout()
        end)
    else
        ok, err = pcall(MM.Apply)
    end
    if not ok then
        report("minimap.apply", err)
    end
end

function M:OnTheme()
    MM.UpdateZone()
end
M.OnPerf = M.OnTheme
