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

local type, ipairs = type, ipairs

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

-- What one sees of the cluster, as margins inside it (left, right, top, bottom) in units of the cluster: the map and the
-- own panel (MM.PAD around it), the zone bar (the player coordinates sit inside the map, Blizzard.lua). The rest of the cluster is empty margin that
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
    after = function(_, owned)
        MM.state.owned = owned == true
        MM.Rescale()
        MM.SyncEditScale()
    end,
})

-- The visible box changed (zone bar, mask, map size, coordinates): the holder follows.
local function relayout()
    if MM.system then
        MM.system.Relayout()
    end
end
MM.Relayout = relayout

-- Edit Mode's minimap size is the scale of the container (MinimapClusterMixin:SetEditModeScale: container, and with
-- scaleMinimapHeader the border and the zone button, never below 1). While the smart column sizes the minimap (Stack.Sizes)
-- it scales the whole cluster to its width, so the container stays at 1: otherwise the map would keep the width of the column
-- (below about 70 % the clamp of the column holds it) while everything else in the cluster outside the container shrinks.
-- The size Blizzard set last (the hook of SetEditModeScale, or the one the container had when the column took it) comes back
-- as soon as the column does not size the minimap any more (column off, minimap not a member, no width match, item given
-- back); the header and the day-night disc follow it with Blizzard's own rule. The container is no protected frame; in combat nothing is written if it is one.
local function sizedByColumn()
    local Stack = ns.Stack
    return M.active == true and MM.state.owned == true and Stack ~= nil and Stack.Sizes("minimap") == true
end

local function headerScale(cluster, scale)
    if cluster.scaleMinimapHeader then
        local header = math.max(scale, 1)
        for _, part in ipairs({ cluster.BorderTop, cluster.ZoneTextButton }) do
            if type(part) == "table" and type(part.SetScale) == "function" then
                part:SetScale(header)
            end
        end
    end
end

-- The day-night disc (Forever: Blizzard_Minimap/Camelot/Diel.lua) replaces SetEditModeScale: it scales the disc by max(1, size)
-- and, below 1, moves its point (the same offsets, times the size). It lies on the cluster, so it follows the size the
-- container has: the same rule here, with the numbers of that file.
local DIAL_X, DIAL_Y = 63, 72

local function dialScale(cluster, scale)
    local dial = cluster.DielFrame
    if type(dial) == "table" and type(dial.SetScale) == "function" and type(dial.SetPoint) == "function" then
        local k = scale >= 1 and 1 or scale
        dial:SetScale(math.max(1, scale))
        dial:SetPoint("CENTER", DIAL_X * k, DIAL_Y * k)
    end
end

local function writeEditScale()
    local state = MM.state
    local cluster = _G.MinimapCluster
    local container = type(cluster) == "table" and cluster.MinimapContainer
    if type(container) ~= "table" or type(container.SetScale) ~= "function" or type(container.GetScale) ~= "function" then
        return true
    end
    local want, changed = nil, false
    if sizedByColumn() then
        if not state.forced then
            local now = container:GetScale()
            if state.editScale == nil and plain(now) then
                state.editScale = now
            end
            state.forced, changed = true, true
        end
        want = 1
    elseif state.forced then
        state.forced, changed = false, true
        want = state.editScale
    else
        return true
    end
    if plain(want) then
        local now = container:GetScale()
        if not plain(now) or math.abs(now - want) > 1e-6 then
            container:SetScale(want)
            changed = true
        end
        if changed then
            headerScale(cluster, want)
            dialScale(cluster, want)
            -- the box is measured again (the system's own anchor calls this once more; nothing changes then, so it ends)
            MM.Rescale()
            relayout()
        end
    end
    return true
end

function MM.SyncEditScale()
    local cluster = _G.MinimapCluster
    local container = type(cluster) == "table" and cluster.MinimapContainer
    if type(container) ~= "table" then
        return
    end
    local protected = false
    if C.inCombat() and type(container.IsProtected) == "function" then
        local ok, value = pcall(container.IsProtected, container)
        protected = not ok or value ~= false
    end
    if protected then
        E.AfterCombat("zui_minimap_editscale", function()
            C.guard("minimap.editscale", writeEditScale)
        end)
    else
        C.guard("minimap.editscale", writeEditScale)
    end
end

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
            _G.hooksecurefunc(cluster, "SetEditModeScale", function(_, scale)
                if M.active then
                    if plain(scale) then
                        MM.state.editScale = scale -- what Blizzard sets last, comes back when the column lets go
                    end
                    MM.SyncEditScale()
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
    -- whether the column sizes the minimap changes with Smart Layout's settings and the layout (members, hidden items)
    self:On("ZUI_LAYOUT_CHANGED", MM.SyncEditScale)
    self:On("ZUI_SETTING_CHANGED", function(_, path)
        if path == "smart" or string.sub(path or "", 1, 6) == "smart." then
            MM.SyncEditScale()
        end
    end)
    self:On("ZUI_SCALE_CHANGED", MM.Rescale)
    self:On("UI_SCALE_CHANGED", MM.Rescale)
    MM.system.Enable()
    MM.state.started = true
    MM.SyncButtons()
    MM.WatchLateButtons()
end

-- The zone text mode only moves the zone bar; every other setting goes through the Blizzard part, which touches only the
-- frames whose state changes.
function M:OnSettings(path)
    local ok, err
    if path == "modules.minimap.moveInLayout" then
        return -- the layout system follows it (Layout/Systems.lua)
    elseif path == "modules.minimap.buttonsOnHover" or path == "modules.minimap.collectButtons"
        or path == "modules.minimap.collectKeep" then
        ok, err = pcall(function()
            MM.SyncButtons()
            if path == "modules.minimap.collectButtons" then
                MM.WatchLateButtons()
            end
        end)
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
    if MM.LayoutFamily then
        C.guard("minimap.family", MM.LayoutFamily)
    end
end
M.OnPerf = M.OnTheme
