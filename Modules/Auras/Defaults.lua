local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the auras module (modules.auras.<display>). Sizes are root units (the root is 1080 high).
-- The database drops unknown keys and checks the types, so every key a setting can have is listed here.

local Auras = {}
ns.Auras = Auras

-- Distance of the player's buff and debuff displays from the right screen edge (root units). Blizzard puts the
-- buffs to the left of the minimap, independent of its height; the minimap is not a layout item, so the width
-- it needs is stated here (Presets.MINIMAP_W in the presets catalog is the same number).
Auras.MINIMAP_CLEAR = 280

local function display(over)
    local out = {
        enabled = true, size = 28, spacing = 4, max = 16, growth = "RIGHT_DOWN",
        showTime = true, showStacks = true, dispelBorder = false, tooltips = true,
    }
    for k, v in pairs(over) do
        out[k] = v
    end
    return out
end

Auras.defaults = {
    -- how the time that has passed shows on the icons of every display: clock | top | off (Flow.lua, Icons.lua)
    expiry = "clock",
    -- crowd control and important auras as an additional larger group on target and focus
    pvpEmphasis = false,
    -- timeBelow: the remaining time under the icon (the cell grows by one text line); the displays above the unit
    -- frames keep it inside at the bottom edge because their rows must not grow
    buffs = display({ size = 28, spacing = 6, perRow = 10, max = 20, growth = "LEFT_DOWN", timeBelow = true,
        visibility = "always" }),
    debuffs = display({ size = 36, spacing = 6, perRow = 8, max = 16, growth = "LEFT_DOWN", dispelBorder = true,
        timeBelow = true, visibility = "always" }),
    -- target and focus: rows on the frame (own debuffs first, then the other debuffs in the same row); they have no
    -- perRow. The focus clamps max to what one row holds, the two rows of the target wrap into more lines when max asks for
    -- them (the target debuffs ask for what one row held before: 7 at the defaults). The two rows of the target hang above or below the frame (position:
    -- "above" | "below"; a missing or unknown value is the earlier arrangement, both above, the buffs outside the debuffs)
    target = display({ size = 22, spacing = 3, max = 7, growth = "RIGHT_UP", dispelBorder = true,
        ownFirst = true, ownSize = 28, position = "above" }),
    targetBuffs = display({ size = 18, spacing = 3, max = 8, growth = "RIGHT_UP", showTime = false, position = "above" }),
    focus = display({ size = 22, spacing = 3, max = 8, growth = "RIGHT_UP", dispelBorder = true }),
    boss = display({ size = 18, spacing = 2, perRow = 6, max = 6, growth = "LEFT_DOWN", showTime = false }),
}

-- Attached displays of target and focus are ONE row each (the number of shown icons cannot be read in combat, so
-- nothing may depend on it): a row as wide as the unit frame it hangs on. ROW_WIDTH is the default width of those
-- frames (modules.unitframes defaults), used only while the setting cannot be read.
Auras.ROW_WIDTH = { target = 240, targetBuffs = 240, focus = 180 }
local ROW_UNIT = { target = "target", targetBuffs = "target", focus = "focus" }

-- The width of the row of one display (settings key): the width set for its unit frame.
function Auras.RowWidth(cfgName)
    local unit = ROW_UNIT[cfgName]
    local w = unit and DB.Get("modules.unitframes." .. unit .. ".width")
    if type(w) == "number" and w > 0 then
        return w
    end
    return Auras.ROW_WIDTH[cfgName]
end

-- Edge of the group of the player's own debuffs and of the emphasised (pvp) group on target and focus: 1.3 times the icon
-- size, rounded down (the saved "ownSize" is not read).
function Auras.OwnSize(cfg)
    return math.floor((cfg.size or 22) * 1.3)
end

function Auras.EmphasisSize(cfg)
    return Auras.OwnSize(cfg)
end

-- How many icons of `size` fit in one row of `width` (at least one).
function Auras.RowCap(width, spacing, size)
    return math.max(1, math.floor((width + spacing) / (size + spacing)))
end

-- The largest icon of a debuff row.
function Auras.LargestIcon(cfg, withEmphasis)
    local s = cfg.size
    if cfg.ownFirst and Auras.OwnSize(cfg) > s then
        s = Auras.OwnSize(cfg)
    end
    if withEmphasis and Auras.EmphasisSize(cfg) > s then
        s = Auras.EmphasisSize(cfg)
    end
    return s
end

-- The most icons the row of a display holds with its current settings: the width of its unit frame, the spacing and the
-- largest icon of the display decide (the icons of any mix share one line). nil for displays that are not one row (the two
-- rows of the target wrap into more lines instead).
function Auras.RowLimit(cfgName)
    if cfgName ~= "focus" then
        return nil
    end
    local cfg = DB.Get("modules.auras." .. cfgName)
    if type(cfg) ~= "table" then
        return nil
    end
    local pvp = DB.Get("modules.auras.pvpEmphasis") == true
    local big = Auras.LargestIcon(cfg, pvp and cfgName ~= "targetBuffs")
    return Auras.RowCap(Auras.RowWidth(cfgName), cfg.spacing, big)
end

-- Heights (root units) of the two rows above the target or focus frame at the defaults, largest case (pvp
-- emphasis included, every line of the target rows): the debuff row and the buff row; the focus has no buff row, its
-- second row is as high as the first. nil for other units. The layout builder keeps this space clear above both frames (the worst case of the target:
-- both rows above); the preset checker counts the rows the settings ask for (Presets.AuraRooms).
function Auras.AttachedRows(unit)
    local d = Auras.defaults
    if unit == "target" then
        if Auras.RowFlowHeight then
            return Auras.RowFlowHeight("target", d.target, true), Auras.RowFlowHeight("targetBuffs", d.targetBuffs, true)
        end
        return math.max(d.target.size, Auras.EmphasisSize(d.target)), d.targetBuffs.size
    elseif unit == "focus" then
        local h = math.max(d.focus.size, Auras.EmphasisSize(d.focus))
        return h, h
    end
end

-- The target rows ------------------------------------------------------------------------------------------------------------

-- Everything below reads settings only, never an aura count (the number of auras cannot be read in combat, and the room a
-- row takes must not jump with it): a row takes the height of its largest icon, wherever it hangs.
local EDGE_GAP = 4 -- the frame edge to the first row, root units at scale 1
local THEME_GAP = 4 -- between two rows on one side when the theme sets none
-- the two rows of the target, the closer one to the frame first (the debuffs); settings key of each
Auras.TARGET_ROWS = { "target", "targetBuffs" }

-- "above" or "below": the side a row of the target asks for. Anything but "below" is the earlier arrangement.
function Auras.SideOf(cfg)
    return type(cfg) == "table" and cfg.position == "below" and "below" or "above"
end

local function setting(cfgName, key)
    local cfg = DB.Get("modules.auras." .. cfgName)
    if type(cfg) ~= "table" then
        cfg = Auras.defaults[cfgName]
    end
    return cfg[key], cfg
end

-- Whether a row of the target exists: the module, the row and the target frame are switched on.
function Auras.RowOn(cfgName)
    local module = DB.Get("modules.auras.enabled")
    local unit = DB.Get("modules.unitframes.target.enabled")
    local on = setting(cfgName, "enabled")
    return module ~= false and unit ~= false and on ~= false
end

-- The height of one target row, all its lines (settings only): the icons of the display wrap inside the width of the target
-- frame, so the lines follow the maximum, the sizes of its groups (with the emphasised group of the pvp setting for the
-- debuffs) and the spacing. The flow of the spec at its maximum (Module.lua sets the spec); never an aura count.
function Auras.RowHeightOf(cfgName)
    local _, cfg = setting(cfgName, "size")
    if Auras.RowFlowHeight then
        return Auras.RowFlowHeight(cfgName, cfg)
    end
    local pvp = DB.Get("modules.auras.pvpEmphasis") == true
    return Auras.LargestIcon(cfg, pvp and cfgName ~= "targetBuffs")
end

-- The growth a row of the target really has: the horizontal part of the setting, the vertical part away from the frame (a
-- row above grows up, a row below grows down), so its lines stack outwards.
function Auras.RowGrowth(growth, side)
    local h = string.find(Auras.Growth(growth), "LEFT", 1, true) and "LEFT" or "RIGHT"
    return h .. (side == "below" and "_DOWN" or "_UP")
end

-- The room between the frame edge and the first row. Rows sit right on the visible edge: a pill-shaped frame (round
-- corners) draws its edge inside the frame by its inset, so the row moves that much closer. Not below one unit.
function Auras.EdgeGap()
    local gap, module, UF = EDGE_GAP, ns.UnitFrames, ns.UF
    local list = module and module.frames and module.frames.target
    local frame = list and list[1]
    local pill = frame and UF and UF.PillFrame and UF.PillFrame(frame)
    if type(pill) == "table" and type(pill.inset) == "number" then
        gap = math.max(1, gap - pill.inset)
    end
    return gap
end

-- The gap between two rows on one side.
function Auras.RowGap()
    local g = ns.Theme and ns.Theme.gap
    return type(g) == "number" and g or THEME_GAP
end

-- The room the rows ask for, per side, in root units at the scale of the target frame: from the frame edge to the far
-- edge of the outer row, the gaps included (0 for a side without a row). The sides are the ones the settings ask for,
-- or the table `sides` { target = side, targetBuffs = side } when the caller knows the sides the rows really take.
function Auras.TargetReserve(sides)
    local above, below = 0, 0
    local edge, gap = Auras.EdgeGap(), Auras.RowGap()
    for i = 1, #Auras.TARGET_ROWS do
        local name = Auras.TARGET_ROWS[i]
        if Auras.RowOn(name) then
            local _, cfg = setting(name, "position")
            local side = sides and sides[name] or Auras.SideOf(cfg)
            local h = Auras.RowHeightOf(name)
            if side == "below" then
                below = below + (below == 0 and edge or gap) + h
            else
                above = above + (above == 0 and edge or gap) + h
            end
        end
    end
    return above, below
end

-- How the cast bar of the target stands: "none" (no bar: its module or the bar is off, or it is hidden in the layout),
-- "default" (it stands where the layout puts it, no position of its own) or "manual" (a position of its own or attached
-- to another element). Only a bar in its default place makes room for the rows below the frame.
function Auras.CastbarMode()
    local cb, layout = ns.Castbars, ns.Layout
    local cfg = DB.Get("modules.castbars.target")
    if not (cb and cb.enabled ~= false and cb.failed ~= true and type(cfg) == "table" and cfg.enabled ~= false and layout and layout.Item("castbar_target")) then
        return "none"
    end
    if layout.IsHidden("castbar_target") then
        return "none"
    end
    -- (Layout.State would ask the automatic place of this very bar again: only the plain reads here)
    if layout.Attached("castbar_target") then
        return "manual"
    end
    local values = { layout.Get("castbar_target") }
    local profile = DB.profile
    local layouts = profile and profile.layouts
    local entry = layouts and (layouts[layout.active] or layouts.Default)
    local base = entry and entry.base
    local keys = { "point", "anchor", "x", "y" }
    for i = 1, #keys do
        if not layout.EqualsBase("castbar_target", keys[i], values[i], base) then
            return "manual"
        end
    end
    return "default"
end

-- The room the target's cast bar keeps under the frame for the rows below it: from the frame edge to the first row, in the
-- units of the target frame (the gap to the rows included). Only a bar in its default place (no place of its own, standing
-- right under the frame) reserves it, enabled or not casting: it follows the layout, the settings and the scale, never an aura
-- count or a cast, so nothing jumps. 0 without such a bar: the rows then sit right on the frame edge.
function Auras.CastRoom()
    if Auras.CastbarMode() ~= "default" then
        return 0
    end
    local layout = ns.Layout
    local tl, tb, tw, _, _, _, _, _, scale = layout.Rect("target")
    local cl, cb, cw, ch = layout.Rect("castbar_target")
    if not (tl and cl) then
        return 0
    end
    local top = cb + ch
    -- under the frame and over the same width
    if top > tb + 0.5 or cl >= tl + tw or tl >= cl + cw then
        return 0
    end
    return math.max(0, (tb - cb) / (scale or 1)) + Auras.RowGap()
end

-- The displays in settings order; `attached` ones hang on a ZenialUI unit frame, the others own a layout item.
Auras.displays = { "buffs", "debuffs", "target", "targetBuffs", "focus", "boss" }

DB.RegisterDefaults("modules.auras", Auras.defaults)
