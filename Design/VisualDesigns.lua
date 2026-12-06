local ADDON, ns = ...

local E, DB, D, L = ns.E, ns.DB, ns.D, ns.L

-- Global visual designs. One selector per profile (`visualDesign`, a string id); a design is an additional layer of
-- drawing roles on top of the settings that already exist, never a bundle of setting values. Nothing in this file
-- writes a setting except Commit and Reset, and those write nothing but the one key `visualDesign`:
--   * no selector or "legacy": today's renderer with the old style values and every individual value
--   * an unknown id: renders like "legacy", the saved value stays untouched (no repair write)
--   * Resolve builds a short-lived view of the effective settings plus the family roles; callers read it only.
local VisualDesigns = { designs = {}, order = {} }
ns.VisualDesigns = VisualDesigns

local KEY = "visualDesign"
local LEGACY = "legacy"

-- Roles every family fills: the body, the joins to the portrait on the left and right, the border, the compact border,
-- the header, the icon setting and the end piece of a bar strip.
local ROLES = { "body", "joinLeft", "joinRight", "border", "borderCompact", "header", "iconFrame", "barCap" }
VisualDesigns.ROLES = ROLES

-- Placeholder drawing for a role without finished artwork: a plain, working surface. `kind` names the drawing, the
-- numbers are PROVISIONAL values until the designs are chosen (plan step 2: fix colours and sizes afterwards).
local PROVISIONAL_FLAT_ALPHA = 1
local PROVISIONAL_FLAT_INSET = 0
local function flatRole()
    return { kind = "flat", alpha = PROVISIONAL_FLAT_ALPHA, inset = PROVISIONAL_FLAT_INSET }
end

-- PROVISIONAL named constants of the families that draw already (unit frames, plan step 3); colours and sizes are fixed
-- after the designs are chosen. Sizes are root units, colours r, g, b, a.
--   joinGap: the room between the portrait and the bars (the seam of the join is drawn in it)
--   rim / rimCompact: width of the frame edge (classic) on a normal and on a compact frame; compactHeight: below it a frame is compact
--   shineHeight: the gloss line on the health bar (classic)
local PARAMS = {
    modern = { joinGap = 1, seamAlpha = 0.9 },
    classic = {
        joinGap = 2, rim = 2, rimCompact = 1, compactHeight = 36, shineHeight = 1,
        metal = { 0.62, 0.54, 0.36, 1 }, shine = { 1, 0.95, 0.8, 0.5 },
    },
}

-- Registers one design. `roles` names the intended drawing per role; `art` is true once the family has finished
-- artwork (until then Resolve hands out the plain surface). Order of registration is the order of the list.
local function register(id, title, family, roles, art)
    local design = { id = id, title = title, family = family, roles = roles, art = art == true, params = PARAMS[family] }
    VisualDesigns.designs[id] = design
    VisualDesigns.order[#VisualDesigns.order + 1] = design
end

local function family(kind)
    local roles = {}
    for i = 1, #ROLES do
        roles[ROLES[i]] = kind
    end
    return roles
end

-- legacy has no roles: the renderer keeps today's drawing.
register(LEGACY, L("Bisherige Darstellung", "Previous look"), LEGACY, {}, false)
-- Modern keeps the existing obsidian surfaces and ends portrait and bar in one seam; classic sets portrait and bars in one metal piece.
register("v1.modern", L("Modern", "Modern"), "modern", {
    body = "obsidian", joinLeft = "seam", joinRight = "seam", border = "accentEdge", borderCompact = "accentEdge",
    header = "obsidian", iconFrame = "obsidian", barCap = "obsidian",
}, true)
register("v1.classic", L("Classic", "Classic"), "classic", {
    body = "metal", joinLeft = "socket", joinRight = "socket", border = "metalRim", borderCompact = "metalRimThin",
    header = "metal", iconFrame = "metalRing", barCap = "shine",
}, true)
register("v1.suess", L("Süß", "Sweet"), "suess", family("enamel"), false)
register("v1.comic", L("Comic", "Comic"), "comic", family("ink"), false)
register("v1.minimal", L("Minimal", "Minimal"), "minimal", family("line"), false)
register("v1.tactical", L("Tactical", "Tactical"), "tactical", family("notch"), false)
register("v1.alliance", L("Allianz", "Alliance"), "alliance", family("slate"), false)
register("v1.horde", L("Horde", "Horde"), "horde", family("iron"), false)
-- Compatibility with the old "raid" style: reads that style as a suggestion for every setting the player has not set.
register("v1.raid", L("Raid", "Raid"), "raid", family("flat"), false)

DB.RegisterDefaults(KEY, LEGACY)
-- A role or situation adjustment never overlays the selector: it belongs to the profile.
if DB.Adjust and DB.Adjust.Deny then
    DB.Adjust.Deny(KEY)
end

-- Catalogue --------------------------------------------------------------------------------------------------------------

-- Designs in display order. The table is shared; do not modify it.
function VisualDesigns.List()
    return VisualDesigns.order
end

function VisualDesigns.Get(id)
    return type(id) == "string" and VisualDesigns.designs[id] or nil
end

function VisualDesigns.IsKnown(id)
    return VisualDesigns.Get(id) ~= nil
end

-- The saved selection as written, "legacy" when none is saved. May be an unknown id (an imported or newer profile).
function VisualDesigns.Saved()
    if not DB.profile then
        return LEGACY
    end
    local value = DB.Get(KEY)
    return type(value) == "string" and value or LEGACY
end

-- The id that is rendered: the saved one when known, else "legacy". Reads only.
function VisualDesigns.Selected()
    local id = VisualDesigns.Saved()
    return VisualDesigns.IsKnown(id) and id or LEGACY
end

-- Resolve ------------------------------------------------------------------------------------------------------------------

local function same(a, b)
    if type(a) == "table" and type(b) == "table" then
        for i = 1, math.max(#a, #b) do
            if a[i] ~= b[i] then
                return false
            end
        end
        return true
    end
    return a == b
end

local function copy(value)
    if type(value) == "table" then
        local out = {}
        for i = 1, #value do
            out[i] = value[i]
        end
        return out
    end
    return value
end

-- True when the player has a value of their own for a style key: saved in the profile, or an adjustment in force.
local function individual(key)
    local path = "theme." .. key
    if not DB.profile then
        return false
    end
    return not DB.IsDefault(path) or not same(DB.Get(path), DB.Base(path))
end

-- context: { design = id (explicit, else the saved one), preview = true (use the pending choice), module = effective
-- options of the module that draws (passed through, not changed) }.
-- Returns a fresh table: id, requested, known, family, legacy, artReady, roles, settings, suggested, module.
-- `settings` holds the effective style values (false, 0 and defaults included) of the active profile; for the raid
-- compatibility design the old raid style fills only the keys without an individual value. Writes nothing.
function VisualDesigns.Resolve(context)
    context = context or {}
    local requested = context.design
    if requested == nil and context.preview and VisualDesigns.pending ~= nil then
        requested = VisualDesigns.pending
    end
    if requested == nil then
        requested = VisualDesigns.Saved()
    end
    local design = VisualDesigns.Get(requested)
    local known = design ~= nil
    design = design or VisualDesigns.designs[LEGACY]

    local theme = ns.Theme or {}
    local settings = {}
    local keys = ns.Themes and ns.Themes.keys or {}
    for i = 1, #keys do
        settings[keys[i]] = copy(theme[keys[i]])
    end
    settings.fontFace = theme.fontFace
    local suggested = {}
    if design.id == "v1.raid" then
        local raid = ns.Themes and ns.Themes.presets and ns.Themes.presets.raid
        if raid then
            for i = 1, #keys do
                local key = keys[i]
                if not individual(key) then
                    settings[key] = copy(raid.style[key])
                    suggested[key] = true
                end
            end
        end
    end

    local roles = {}
    for i = 1, #ROLES do
        local role = ROLES[i]
        if design.art and design.roles[role] then
            roles[role] = { kind = design.roles[role] }
        else
            roles[role] = flatRole()
        end
    end
    return {
        id = design.id, requested = requested, known = known, family = design.family,
        legacy = design.id == LEGACY, artReady = design.art == true,
        roles = roles, settings = settings, suggested = suggested, module = context.module,
        params = design.art and design.params or {},
    }
end

-- Chooser ------------------------------------------------------------------------------------------------------------------

-- The choice made in the settings window but not yet applied; nil when none. Held in memory only.
VisualDesigns.pending = nil

function VisualDesigns.Pending()
    return VisualDesigns.pending
end

-- What the chooser shows: the pending choice, else the selected design.
function VisualDesigns.Chosen()
    return VisualDesigns.pending or VisualDesigns.Selected()
end

-- Picks a design for the preview. Writes nothing. Returns false for an unknown id.
function VisualDesigns.Preview(id)
    if not VisualDesigns.IsKnown(id) then
        return false
    end
    VisualDesigns.pending = id ~= VisualDesigns.Selected() and id or nil
    return true
end

function VisualDesigns.Cancel()
    VisualDesigns.pending = nil
end

function VisualDesigns.CanCommit()
    return VisualDesigns.pending ~= nil
end

-- The only way to write the choice, and it writes the key `visualDesign` and nothing else; "legacy" removes the key.
function VisualDesigns.Commit()
    local id = VisualDesigns.pending
    VisualDesigns.pending = nil
    if id == nil or not VisualDesigns.IsKnown(id) then
        return false
    end
    if id == LEGACY then
        return DB.Reset(KEY) == true
    end
    return DB.Set(KEY, id) == true
end

-- Removes the selection (back to "legacy") and drops a pending choice.
function VisualDesigns.Reset()
    VisualDesigns.pending = nil
    return DB.Reset(KEY)
end

-- Part of the signature of ZUI_THEME_CHANGED (Design/Themes.lua).
function VisualDesigns.Signature()
    return VisualDesigns.Selected()
end

-- The selector changes through the same coalesced announcement as the style values.
E.On("ZUI_SETTING_CHANGED", function(_, path)
    if path == KEY then
        D.NotifyTheme()
    end
end, "design")
E.On("ZUI_PROFILE_CHANGED", function()
    VisualDesigns.pending = nil
    D.NotifyTheme()
end, "design")
