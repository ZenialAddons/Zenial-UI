local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the auras module (modules.auras.<display>). Sizes are root units (the root is 1080 high).
-- The database drops unknown keys and checks the types, so every key a setting can have is listed here.

local Auras = {}
ns.Auras = Auras

local function display(over)
    local out = {
        enabled = true, size = 28, spacing = 4, perRow = 10, max = 16, growth = "RIGHT_DOWN",
        showDuration = true, showTime = true, showStacks = true, dispelBorder = false, tooltips = true,
    }
    for k, v in pairs(over) do
        out[k] = v
    end
    return out
end

Auras.defaults = {
    -- engine: "auto" picks the client's aura container when it exists, "container" and "icons" force a path
    engine = "auto",
    -- crowd control and important auras as an additional larger group on target and focus
    pvpEmphasis = false,
    buffs = display({ size = 28, perRow = 10, max = 20, growth = "LEFT_DOWN" }),
    debuffs = display({ size = 36, perRow = 8, max = 16, growth = "LEFT_DOWN", dispelBorder = true }),
    target = display({ size = 22, spacing = 3, perRow = 8, max = 16, growth = "RIGHT_UP", dispelBorder = true,
        ownFirst = true, ownSize = 28 }),
    targetBuffs = display({ size = 18, spacing = 3, perRow = 8, max = 8, growth = "RIGHT_DOWN", showTime = false }),
    focus = display({ size = 22, spacing = 3, perRow = 6, max = 8, growth = "RIGHT_DOWN", dispelBorder = true }),
    boss = display({ size = 18, spacing = 2, perRow = 6, max = 6, growth = "LEFT_DOWN", showTime = false }),
}

-- The displays in settings order; `attached` ones hang on a ZenialUI unit frame, the others own a layout item.
Auras.displays = { "buffs", "debuffs", "target", "targetBuffs", "focus", "boss" }

DB.RegisterDefaults("modules.auras", Auras.defaults)
