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
        enabled = true, size = 28, spacing = 4, perRow = 10, max = 16, growth = "RIGHT_DOWN",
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
    -- target and focus: everything above the frame in single rows (own debuffs first, then the other debuffs in the same
    -- row; the buffs one row above); perRow does not apply to them, max is clamped to what one row holds
    target = display({ size = 22, spacing = 3, perRow = 8, max = 16, growth = "RIGHT_UP", dispelBorder = true,
        ownFirst = true, ownSize = 28 }),
    targetBuffs = display({ size = 18, spacing = 3, perRow = 8, max = 8, growth = "RIGHT_UP", showTime = false }),
    focus = display({ size = 22, spacing = 3, perRow = 6, max = 8, growth = "RIGHT_UP", dispelBorder = true }),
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

-- Edge of the emphasised (pvp) group on target and focus: the own size when set, else 1.3 times the icon size.
function Auras.EmphasisSize(cfg)
    return type(cfg.ownSize) == "number" and cfg.ownSize or math.floor((cfg.size or 22) * 1.3)
end

-- How many icons of `size` fit in one row of `width` (at least one).
function Auras.RowCap(width, spacing, size)
    return math.max(1, math.floor((width + spacing) / (size + spacing)))
end

-- The largest icon of a debuff row.
function Auras.LargestIcon(cfg, withEmphasis)
    local s = cfg.size
    if cfg.ownFirst and type(cfg.ownSize) == "number" and cfg.ownSize > s then
        s = cfg.ownSize
    end
    if withEmphasis and Auras.EmphasisSize(cfg) > s then
        s = Auras.EmphasisSize(cfg)
    end
    return s
end

-- The most icons the row of a display holds with its current settings: the width of its unit frame, the spacing and the
-- largest icon of the display decide (the icons of any mix share one line). nil for displays that are not one row.
function Auras.RowLimit(cfgName)
    if not ROW_UNIT[cfgName] then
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
-- emphasis included): the debuff row and the buff row; the focus has no buff row, its second row is as high as the
-- first. nil for other units. The preset checker reserves this space.
function Auras.AttachedRows(unit)
    local d = Auras.defaults
    if unit == "target" then
        return math.max(d.target.size, Auras.EmphasisSize(d.target)), d.targetBuffs.size
    elseif unit == "focus" then
        local h = math.max(d.focus.size, Auras.EmphasisSize(d.focus))
        return h, h
    end
end

-- The displays in settings order; `attached` ones hang on a ZenialUI unit frame, the others own a layout item.
Auras.displays = { "buffs", "debuffs", "target", "targetBuffs", "focus", "boss" }

DB.RegisterDefaults("modules.auras", Auras.defaults)
