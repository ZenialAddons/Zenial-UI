local ADDON, ns = ...

-- Layout presets, part 4: the validity checker and the planned geometry.
--
-- Presets.Check(key, width, height, hudAspect, sizeStep [, preset [, opts]]) takes the physical resolution (the root shape
-- only depends on the aspect ratio and the size step) and returns ok, problems. A key of the shared template ("all") is
-- checked for every role it serves (the neutral one: all three, with their group frame sizes; a role variant: its role)
-- and for every situation at once: everything of the layout counts as visible, except that the party place and the raid
-- place never show together (Presets.GROUPS_SHOWN) and so may lie on each other. Problems of the neutral one carry the
-- role ("overlap:boss/minimap@1/HEALER"). `opts`: planned values as for Presets.Geometry; with them the group frames are
-- checked with the planned sizes of the geometry (never less than the catalogue's role style), missing values from what
-- applying the template sets (base "template"); the other items keep the catalogue's sizes (the room a template keeps).
-- Without `opts` the check works with the catalogue alone, as before.
--
-- Presets.Geometry(key, opts) -> geo: the rectangles a layout on a template gets on a planned screen with planned
-- settings, from the same sizes the check uses (#34): previews, the space check and the applied layout agree. Pure: it
-- reads the profile (for values the plan does not give) but writes nothing, creates no frame and fires no event.
--   opts (all optional; a missing value is the profile's, or with base = "template" what applying the template sets):
--     width, height, hudAspect ("16:9" | "21:9" | "full"), sizeStep (1..4)   the screen (default: the one in use)
--     role ("TANK" | "HEALER" | "DAMAGER"), situation (one of Presets.VIEW_SITUATIONS), bracket (1..3: raid up to 10,
--                  25, 40)   the view (default: the key's role, else the current one; the current situation and group)
--     base         "profile" (default) | "template": where missing settings come from. "template": the role style sizes of
--                  the group frames (GroupFrames.RoleStyleList), the growth the template plans (a row: RIGHT, else DOWN)
--                  and the switches of the key's density
--     settings     { [path] = value }  planned settings that decide sizes or visibility: modules.groupframes.<party|raid>.*
--                  (width, height, sizes.<bracket>.*, growth, spacing, showPlayer, ...), modules.auras.target.position and
--                  modules.auras.targetBuffs.position (the rows of the target), modules.actionbars.*, the switches of SWITCH
--     modules      { [moduleId] = false }  modules that are planned off (their items are left out)
--     items        { [id] = fields }  own fields of the layout on top of the template (point, anchor, x, y, w, h, scale,
--                  hidden, follow)
--     smart        false | { enabled, side, members = {...}, ... }  the planned smart layout (default: profile.smart)
--     samples      { tracker = h | false, damagemeter = h | false }  example heights (holder units) of the members whose
--                  height changes in the game; a height given here also plans the member as present, false as absent
--                  (default: Presets.SAMPLES with the live presence)
--     preset       the template table to use instead of the generated one
--   geo = { key, style, situation, role, density (of the key; role nil for the neutral shared template),
--     view = { role, situation, bracket }, shared (a key of the shared template),
--     screen = { width, height, sizeStep, hudAspect, W, H, CW, K }   W, H: the root, CW: the HUD canvas, root units
--     items = { [id] = { l, b, w, h, scale, state, source, situations, reserved } }
--       l, b, w, h  left, bottom, width and height on the screen in root units (size times scale, pixel-snapped)
--       state       "shown" | "standby" (the place is there but does not show in the view's situation, or a group frame
--                   place on standby that shows without room of its own) | "hidden" (hidden in the layout or switched off)
--       source      "template" | "layout" (own fields of opts.items) | "smart" (placed by the smart column) | "module" (no
--                   entry: the place of the module)
--       situations  { [situation] = true when it shows there }; reserved: a group frame place that keeps its room
--     order = { id, ... } (drawing order), groups = { party = spec, raid = spec } (GroupFrames.Spec for the view role,
--     the raid at the view's bracket: opts.bracket 1..3, else the current group's), smart = { enabled, side, fallback, shift, lane, pair, samples = { [id] =
--     { h = <example height>, sample = true } } }, problems = { ... } (Presets.Check with the same plan) }

local Presets = ns.Presets

local EPS = 0.01
-- group and boss frames and Blizzard's own systems may use the middle (minimal); so may the chat window (Blizzard's place)
-- and the loot rolls (the module's place, only while something is rolled for)
local EXEMPT_MIDDLE = { party = true, raid = true, boss = true, minimap = true, tracker = true, damagemeter = true, tooltip = true,
    chat = true, lootroll = true }

-- R4: two places the templates do not set but have to keep clear of.
-- The chat: ZenialUI never moves a chat window (Modules/Chat), so it stands where Blizzard's Edit Mode puts it. The default of
-- the Forever client (Blizzard_EditMode, preset "Modern", game type camelot: CHAT_FRAME_ANCHOR_OFFSET_Y = 145) is the window
-- 430 x 170 at BOTTOMLEFT 35, 145 of UIParent; around it the background (2 to the sides, 3 above, 6 below), the button column
-- (29 wide, 3 left of the background), the tab row (the dock, 26 high on the background), the edit box (32 high, 2 below,
-- from 5 left of the window to 8 past the scroll bar right of it) and the scroll bar. In UIParent units at the default UI
-- scale (768 high): left, bottom, right, top. A chat the player moved is never touched; the templates keep this place free.
Presets.CHAT = { 1, 111, 481, 344 }
Presets.CHAT_HEIGHT = 768 -- UIParent height of the default UI scale
-- The loot rolls (Modules/LootRoll/Cards.lua, the layout item "lootroll"): the place the module gives the window and its
-- stack for this many rolls at once (three large cards, then the short form), at the default scale, growing down.
Presets.LOOT_ROLLS = 4

-- Blizzard's chat place in root units on a screen (the root covers the whole screen like UIParent): left, bottom, right, top.
function Presets.ChatPlace(sizeStep)
    local k = 1080 / Presets.CHAT_HEIGHT / (Presets.SIZE_FACTOR[sizeStep or 2] or 1)
    local c = Presets.CHAT
    return c[1] * k, c[2] * k, c[3] * k, c[4] * k
end

-- The place of the loot rolls with Presets.LOOT_ROLLS rolls at once in root units (left, bottom, right, top), nil without the
-- module. The module gives its default place and the stack size (Cards.lua); the fallback is the same numbers.
function Presets.LootPlace(W, H)
    if not Presets.HasModule("lootroll") then
        return nil
    end
    local cards = ns.LootRollCards
    local spec, w, h
    if cards and cards.DEFAULT and cards.StackSize then
        spec = cards.DEFAULT
        w, h = cards.StackSize(Presets.LOOT_ROLLS)
    else
        spec = { point = "CENTER", anchor = "screen", x = 350, y = 200 }
        w, h = 340, 22 + 3 * (4 + 112) + (4 + 26)
    end
    -- the default point names the header (22 high); the cards hang below it
    local FX, FY = ns.Layout.FX, ns.Layout.FY
    local head = cards and cards.HEADER_H or 22
    local x0, y0 = FX[spec.point] * W + spec.x, FY[spec.point] * H + spec.y
    local l = x0 - FX[spec.point] * w
    local top = y0 + (1 - FY[spec.point]) * head
    return l, top - h, l + w, top
end

-- A shaman has no stance bar and no other class has a totem bar: the two share one place (Layouts.lua).
local SHARED = { stancebar = "totembar", totembar = "stancebar" }

local function inside(l, b, r, t, W, H, left, right)
    return l >= left - EPS and r <= right + EPS and b >= -EPS and t <= H + EPS
end

local function overlap(a, b)
    return a[1] < b[3] - EPS and b[1] < a[3] - EPS and a[2] < b[4] - EPS and b[2] < a[4] - EPS
end

-- The attached aura rows of target and focus are no layout items, yet they take room on the frame: a rectangle as wide
-- as the frame and as high as its rows (debuff row and buff row, the row heights from the auras module; a gap of 4 to the
-- frame and between the rows). The rows of the focus hang above. The two rows of the target hang above or below its
-- frame as the settings say (Presets.AuraRooms); the worst case (both above) is Presets.AuraReserve, which the layout
-- builder keeps clear. Rows below hang under the cast bar of the target (which stays directly under the frame). The
-- fallback is the same numbers for a build without the auras module.
local AURA_GAP = 4
local AURA_ROWS = { target = { 28, 18 }, focus = { 28, 28 } }

function Presets.AuraReserve(id)
    local h1, h2
    if ns.Auras and ns.Auras.AttachedRows then
        h1, h2 = ns.Auras.AttachedRows(id)
    end
    if not h1 then
        local f = AURA_ROWS[id]
        h1, h2 = f and f[1], f and f[2]
    end
    if h1 then
        return h1 + h2 + 2 * AURA_GAP
    end
end

-- Presets.Geometry and Presets.Check with planned positions of the target rows: { target = side, targetBuffs = side }
-- while they run, else nil (the settings).
local plannedSides = nil

local function edgeGap()
    return ns.Auras and ns.Auras.EdgeGap and ns.Auras.EdgeGap() or AURA_GAP
end

local function rowGap()
    return ns.Auras and ns.Auras.RowGap and ns.Auras.RowGap() or AURA_GAP
end

-- The room of the aura rows of one unit as the settings say: above and below the frame (root units at scale 1), the
-- rows of the target with all their lines. The part below counts from the edge of the frame; the cast bar of the target
-- stands in it, so the rows below start under the bar (see `rects`).
function Presets.AuraRooms(id)
    if id == "target" and ns.Auras and ns.Auras.TargetReserve then
        return ns.Auras.TargetReserve(plannedSides)
    end
    return Presets.AuraReserve(id) or 0, 0
end

-- The room the rows below the target frame need under its cast bar (the bar stays directly under the frame; the rows hang
-- under it with a gap), root units at scale 1; 0 without rows below. The layouts stand the target frame, its cast bar and
-- the target of the target that much higher (Layouts.lua), so the rows below fit where the presets keep the space under
-- the frames free; with the defaults (both rows above) it is 0 and nothing moves.
function Presets.TargetBelow()
    local _, below = Presets.AuraRooms("target")
    if below <= 0 then
        return 0
    end
    return below - edgeGap() + rowGap()
end

-- Rectangles of every visible item; `bracket` picks the size of the raid holder. The aura reserves of target and
-- focus follow the items. A group frame place on standby (shown only in a group joined in a fight, until the layout of
-- that group takes over) is left out. `size(id, role, bracket)` gives the sizes (default: the catalogue's with the
-- template's arrangement of the party, `partyMode`).
local function rects(preset, role, bracket, W, H, CW, partyMode, size)
    local out = {}
    for _, id in ipairs(Presets.ORDER) do
        local e = preset[id]
        if e and not e.hidden and not e.standby then
            local w, h
            if size then
                w, h = size(id, role, bracket)
            else
                w, h = Presets.Size(id, role, bracket, partyMode)
            end
            local l, b, r, t = Presets.Rect(e, w, h, W, H, CW)
            out[#out + 1] = { l, b, r, t, id = id, entry = e }
            local above, below = Presets.AuraRooms(id)
            if above > 0 then
                out[#out + 1] = { l, t, r, t + above * (e.scale or 1), id = id .. "_auras", entry = e, owner = id }
            end
            if below > 0 then
                local scale = e.scale or 1
                local top, depth = b, below
                if id == "target" then
                    -- the cast bar stays directly under the frame: the rows hang under it (a gap of 4 to the bar instead of
                    -- the one to the frame), as Auras.CastRoom does for a bar in its default place
                    local cast = preset.castbar_target
                    if cast and not cast.hidden and not cast.standby then
                        local cw, ch
                        if size then
                            cw, ch = size("castbar_target", role, bracket)
                        else
                            cw, ch = Presets.Size("castbar_target", role, bracket)
                        end
                        local cl, cb, cr, ct = Presets.Rect(cast, cw, ch, W, H, CW)
                        if ct <= b + EPS and cl < r and l < cr then
                            top, depth = math.min(b, cb), Presets.TargetBelow()
                        end
                    end
                end
                out[#out + 1] = { l, top - depth * scale, r, top, id = id .. "_aurasbelow", entry = e, owner = id }
            end
        end
    end
    return out
end

-- The party place and the raid place of the shared template never show together.
local EXCLUSIVE = { party = "raid", raid = "party" }

-- #60: the class bar, the target cast bar and (R4) the player cast bar of the raid healer that hang under the player or the
-- target frame keep Presets.UNDER_GAP to it (room for the outer edge of the frame art of every family); only in the templates of
-- version 2 and the shared one (`under`). There the target cast bar keeps the larger Presets.CastGap (checkCast).
local UNDER_FRAMES = { player = true, target = true }
local UNDER_ITEMS = { classbar = true, castbar_target = true, castbar_player = true }

local function checkUnder(list, under, problems, tag)
    for i = 1, #list do
        local f = list[i]
        if UNDER_FRAMES[f.id] then
            for j = 1, #list do
                local a = list[j]
                local gap = f[2] - a[4]
                if UNDER_ITEMS[a.id] and a[1] < f[3] - EPS and f[1] < a[3] - EPS and gap >= -EPS and gap < under - EPS then
                    problems[#problems + 1] = "under:" .. a.id .. "/" .. f.id .. tag
                end
            end
        end
    end
end

-- R4: the cast bar of a hostile target or focus grows upwards out of its rectangle, and the frame above it draws below its edge
-- (its art, a tank's aggro-loss contour on the target): the bar that hangs under its frame keeps Presets.CastGap to it, for the
-- role checked; only in the templates of version 2 and the shared one (`newer`; version 1 keeps its places, like #60).
local CAST_UNDER = { castbar_target = "target", castbar_focus = "focus" }

local function checkCast(list, problems, tag, role, newer)
    for i = 1, #list do
        local a = list[i]
        local frameId = CAST_UNDER[a.id]
        if frameId and newer then
            for j = 1, #list do
                local f = list[j]
                local gap = f[2] - a[4]
                if f.id == frameId and a[1] < f[3] - EPS and f[1] < a[3] - EPS and gap >= -EPS
                    and gap < Presets.CastGap(a[4] - a[2], frameId, role) - EPS then
                    problems[#problems + 1] = "cast:" .. a.id .. "/" .. f.id .. tag
                end
            end
        end
    end
end

local function checkOne(style, list, W, H, CW, problems, tag, exclusive, under, role, newer)
    local hudL, hudR = (W - CW) / 2, (W + CW) / 2
    local rl, rr = W / 2 - Presets.RESERVE.w / 2, W / 2 + Presets.RESERVE.w / 2
    local rb = H / 2 + Presets.RESERVE.lift - Presets.RESERVE.h / 2
    local rt = rb + Presets.RESERVE.h
    local reserve = { rl, rb, rr, rt }
    -- the minimap (not a layout item): top right of the screen
    local minimap = { W - Presets.MINIMAP.w, H - Presets.MINIMAP.h, W, H }
    local items, auras = {}, {}
    for i = 1, #list do
        if list[i].owner then
            auras[#auras + 1] = list[i]
        else
            items[#items + 1] = list[i]
        end
    end
    -- an aura reserve stays clear of every other item and reserve, not of the frame it belongs to
    for i = 1, #auras do
        local a = auras[i]
        for j = 1, #items do
            if items[j].id ~= a.owner and overlap(a, items[j]) then
                problems[#problems + 1] = "overlap:" .. a.id .. "/" .. items[j].id .. tag
            end
        end
        for j = i + 1, #auras do
            if overlap(a, auras[j]) then
                problems[#problems + 1] = "overlap:" .. a.id .. "/" .. auras[j].id .. tag
            end
        end
    end
    list = items
    for i = 1, #list do
        local a = list[i]
        if not inside(a[1], a[2], a[3], a[4], W, H, 0, W) then
            problems[#problems + 1] = "outside:" .. a.id .. tag
        end
        if a.entry.anchor ~= "screen" and not inside(a[1], a[2], a[3], a[4], W, H, hudL, hudR) then
            problems[#problems + 1] = "hud:" .. a.id .. tag
        end
        -- (Blizzard's chat place is not the templates' to keep out of the area around the character: at size step 4 on 16:10 it
        -- reaches into it)
        if a.id ~= "chat" and overlap(a, reserve) then
            problems[#problems + 1] = "reserve:" .. a.id .. tag
        end
        if a.id ~= "minimap" and overlap(a, minimap) then
            problems[#problems + 1] = "minimap:" .. a.id .. tag
        end
        if style == "minimal" and not EXEMPT_MIDDLE[a.id] and a[2] < 2 * H / 3 - EPS and a[4] > H / 3 + EPS then
            problems[#problems + 1] = "middle:" .. a.id .. tag
        end
        for j = i + 1, #list do
            if overlap(a, list[j]) and SHARED[a.id] ~= list[j].id and not (exclusive and EXCLUSIVE[a.id] == list[j].id) then
                problems[#problems + 1] = "overlap:" .. a.id .. "/" .. list[j].id .. tag
            end
        end
    end
    if under then
        checkUnder(list, under, problems, tag)
    end
    checkCast(list, problems, tag, role, newer)
end

-- The options of a key (LayoutRules.lua), kept: they depend on the key only.
local optionCache = {}

local function optionsOf(key)
    local o = optionCache[key]
    if o == nil then
        local style, situation, role, density = Presets.Parse(key)
        o = style and Presets.Options(style, situation, role, density) or false
        optionCache[key] = o
    end
    return o or nil
end

-- Planned sizes (#34) -------------------------------------------------------------------------------------------------

local BRACKET_NAME = { "small", "medium", "large" }

-- The planned value of a setting: the plan, else (base "template") what the template sets, else the profile (the
-- adjustment of the role, else the base value).
local function profileValue(path, role)
    local DB = ns.DB
    local A = DB and DB.Adjust
    if role and Presets.isRole[role] and A and A.Get then
        local v = A.Get("roles", role, path)
        if v ~= nil then
            return v
        end
    end
    return DB and DB.Base and DB.Base(path)
end

-- What applying a template sets (base "template"): the switches of its density.
local function templateValue(o, path)
    if o.density and Presets.DensityValues then
        local values = Presets.DensityValues(o.density)
        for i = 1, #(values or {}) do
            if values[i][1] == path then
                return values[i][2]
            end
        end
    end
    return nil
end

local function plannedValue(o, opts, path, role)
    local planned = opts and opts.settings and opts.settings[path]
    if planned ~= nil then
        return planned
    end
    if opts and opts.base == "template" then
        local v = templateValue(o, path)
        if v ~= nil then
            return v
        end
    end
    return profileValue(path, role)
end

-- The settings of the group frames of `kind` (party | raid) for `role` as planned: the profile's (with the adjustments of
-- the role), with base "template" the role style sizes and the growth the template plans, then the planned settings.
local function groupSettings(kind, role, o, opts, base)
    local DB = ns.DB
    local prefix = "modules.groupframes." .. kind
    local gs = DB and DB.Base and DB.Base(prefix)
    if type(gs) ~= "table" then
        return nil
    end
    local U, A = DB.util, DB.Adjust
    local n = #prefix + 1
    if Presets.isRole[role] and A and A.List then
        for _, path in ipairs(A.List("roles", role)) do
            if string.sub(path, 1, n) == prefix .. "." then
                U.setIn(gs, U.split(string.sub(path, n + 1)), U.deepCopy(A.Get("roles", role, path)))
            end
        end
    end
    if base == "template" then
        local GF = ns.GroupFrames
        local list = GF and GF.RoleStyleList and GF.RoleStyleList(Presets.isRole[role] and role or "DAMAGER")
        for i = 1, #(list or {}) do
            local path = list[i][1]
            local rest = string.sub(path, 1, n) == prefix .. "." and string.sub(path, n + 1)
            if rest and (rest == "width" or rest == "height" or string.find(rest, "^sizes%.")) then
                U.setIn(gs, U.split(rest), list[i][2])
            end
        end
        if kind == "party" then
            gs.growth = o.partyMode == "row" and "RIGHT" or "DOWN"
        end
    end
    local planned = opts and opts.settings
    if planned then
        for path, value in pairs(planned) do
            if string.sub(path, 1, n) == prefix .. "." then
                U.setIn(gs, U.split(string.sub(path, n + 1)), value)
            end
        end
    end
    return gs
end

-- The holder of the group frames as the module computes it (GroupFrames.Spec), nil without the module.
local function groupSpec(kind, role, bracket, o, opts, base)
    local GF = ns.GroupFrames
    if not (GF and GF.Spec) then
        return nil
    end
    local gs = groupSettings(kind, role, o, opts, base)
    if not gs then
        return nil
    end
    return GF.Spec(kind, gs, kind == "raid" and BRACKET_NAME[bracket or 3] or "small")
end

-- The size function of a check or a geometry. The group frames: from their planned settings (GroupFrames.Spec). The other
-- items: in the geometry (`exact`) the size of their registration (Layout.Item: the size the module gives the holder, what
-- the layout applies), else the catalogue; the check keeps the catalogue's sizes for them (the room a template keeps: the
-- quest tracker, for one, is taller than that, the template only guarantees this much). The check takes the larger of the
-- planned group size and the catalogue's (the role style), so it never checks with less room than before; without `opts`
-- (the earlier callers) it checks with the catalogue alone, as before.
local function sizeFunction(o, opts, exact)
    local base = opts and opts.base or (exact and "profile" or "template")
    local planned = exact or opts ~= nil
    local cache = {}
    return function(id, role, bracket)
        local cw, ch = Presets.Size(id, role, bracket, o.partyMode)
        local pw, ph
        if not planned then
            return cw, ch
        elseif id == "party" or id == "raid" then
            local k = id .. ":" .. tostring(role) .. ":" .. (bracket or 3)
            local c = cache[k]
            if c == nil then
                local spec = groupSpec(id, role, bracket, o, opts, base)
                c = spec and { spec.holderW, spec.holderH, spec } or false
                cache[k] = c
            end
            if c then
                pw, ph = c[1], c[2]
            end
        elseif exact then
            local item = ns.Layout and ns.Layout.Item(id)
            if item then
                pw, ph = item.w, item.h
            end
        end
        if exact then
            return pw or cw, ph or ch
        end
        return math.max(cw, pw or 0), math.max(ch, ph or 0)
    end, cache
end

-- Runs fn() with the planned sides of the target rows (opts.settings) in force; returns what fn returns.
local function withPlanned(o, opts, fn)
    local settings = opts and opts.settings
    local t = settings and settings["modules.auras.target.position"]
    local b = settings and settings["modules.auras.targetBuffs.position"]
    if t == nil and b == nil then
        return fn()
    end
    local before = plannedSides
    plannedSides = {
        target = t or profileValue("modules.auras.target.position"),
        targetBuffs = b or profileValue("modules.auras.targetBuffs.position"),
    }
    local results = { pcall(fn) }
    plannedSides = before
    if not results[1] then
        error(results[2], 0)
    end
    return unpack(results, 2, table.maxn(results))
end

-- The template table for a check or a geometry: the registered one for the screen, generated with planned rows.
local function templateOf(key, width, height, hudAspect, sizeStep)
    if plannedSides then
        return Presets.Generate(key, width, height, hudAspect, sizeStep)
    end
    return Presets.Get(key, width, height, hudAspect, sizeStep)
end

local SCREEN_ENTRY = { anchor = "screen" }

local function checkWith(key, style, situation, role, o, width, height, hudAspect, sizeStep, preset, opts, surfaces)
    preset = preset or templateOf(key, width, height, hudAspect, sizeStep)
    local problems = {}
    if not preset then
        return false, { "key:" .. tostring(key) }
    end
    local W, H, CW = Presets.Space(width, height, hudAspect, sizeStep)
    local shared = situation == Presets.SHARED
    local hasRaid = preset.raid ~= nil and not preset.raid.hidden and not preset.raid.standby
    local size = sizeFunction(o, opts, false)
    local under = (o.v2 or o.shared) and Presets.UNDER_GAP or nil
    local roles = role and { role } or Presets.ROLES
    for _, r in ipairs(roles) do
        for bracket = 1, hasRaid and Presets.BRACKETS or 1 do
            local tag = hasRaid and ("@" .. bracket) or ""
            if not role then
                tag = tag .. "/" .. r
            end
            local list = rects(preset, r, bracket, W, H, CW, o.partyMode, size)
            if surfaces then
                -- R4: Blizzard's chat place and the loot rolls with their full stack (Presets.CheckSurfaces)
                if surfaces.chat ~= false then
                    local cl, cb, cr, ct = Presets.ChatPlace(sizeStep)
                    list[#list + 1] = { cl, cb, cr, ct, id = "chat", entry = SCREEN_ENTRY }
                end
                local ll, lb, lr, lt = Presets.LootPlace(W, H)
                if ll and surfaces.loot ~= false then
                    list[#list + 1] = { ll, lb, lr, lt, id = "lootroll", entry = SCREEN_ENTRY }
                end
            end
            checkOne(style, list, W, H, CW, problems, tag, shared, under, r, o.v2 or o.shared)
        end
    end
    if surfaces then
        -- only what concerns the two places
        local own = {}
        for _, p in ipairs(problems) do
            if string.find(p, "chat", 1, true) or string.find(p, "lootroll", 1, true) then
                own[#own + 1] = p
            end
        end
        problems = own
    end
    return #problems == 0, problems
end

-- Checks a preset key. `preset` may be given instead of the registered table (tests with a broken preset); `opts` are
-- planned values as for Presets.Geometry (base "template" by default: what applying the template sets).
function Presets.Check(key, width, height, hudAspect, sizeStep, preset, opts)
    local style, situation, role = Presets.Parse(key)
    if not style then
        return false, { "key:" .. tostring(key) }
    end
    local o = optionsOf(key)
    return withPlanned(o, opts, function()
        return checkWith(key, style, situation, role, o, width, height, hudAspect, sizeStep, preset, opts)
    end)
end

-- R4: the places the templates do not set, checked against a template: Blizzard's chat place (Presets.ChatPlace) and the loot
-- rolls with Presets.LOOT_ROLLS rolls at once (Presets.LootPlace), as items of the check (no overlap with any item or aura row,
-- inside the screen; the minimal style's middle third and, for the chat, the area around the character do not apply). Returns
-- ok and only the problems that name "chat" or "lootroll". `which` = { chat = false } or { loot = false } leaves one out.
-- Not part of Presets.Check: the templates do not keep these places free on every screen yet (at 16:9 the frames of the
-- core reach into the chat place, no place on the screen holds four rolls beside every template).
function Presets.CheckSurfaces(key, width, height, hudAspect, sizeStep, preset, which)
    local style, situation, role = Presets.Parse(key)
    if not style then
        return false, { "key:" .. tostring(key) }
    end
    local o = optionsOf(key)
    return checkWith(key, style, situation, role, o, width, height, hudAspect, sizeStep, preset, nil, which or {})
end

-- Geometry (#34) ------------------------------------------------------------------------------------------------------

-- Example heights of the members of the smart column whose height changes in the game (holder units): the quest tracker
-- with the room the templates keep for it, the damage meter as high as its holder.
Presets.SAMPLES = { tracker = Presets.ITEMS.tracker[3] }

-- Items whose switch is a setting (the density writes them): off, the element does not show wherever the layout puts it.
local SWITCH = {
    targettarget = "modules.unitframes.targettarget.enabled", focustarget = "modules.unitframes.focustarget.enabled",
    xpbar = "modules.databars.xp.enabled", repbar = "modules.databars.rep.enabled",
    cooldowns1 = "modules.cooldowns.groups.1.enabled", cooldowns2 = "modules.cooldowns.groups.2.enabled",
}
for n = 1, 5 do
    SWITCH["actionbar" .. n] = "modules.actionbars.bar" .. n .. ".enabled"
end

local FIELDS = { "point", "anchor", "x", "y", "w", "h", "scale", "hidden", "follow", "standby" }

local function screenOf(opts)
    local state = ns.Pixel and ns.Pixel.state or {}
    local general = ns.DB and ns.DB.profile and ns.DB.profile.general or {}
    local width = type(opts.width) == "number" and opts.width or state.physicalW or 1920
    local height = type(opts.height) == "number" and opts.height or state.physicalH or 1080
    local step = opts.sizeStep or general.sizeStep
    if type(step) ~= "number" or not Presets.SIZE_FACTOR[step] then
        step = 2
    end
    local aspect = opts.hudAspect or general.hudAspect
    if aspect ~= "21:9" and aspect ~= "full" then
        aspect = "16:9"
    end
    return width, height, step, aspect
end

-- The pixel helpers of a planned screen (Design/Pixel.lua with K = physical height / 1080 * factor).
local function envOf(width, height, step, aspect)
    local W, H, CW = Presets.Space(width, height, aspect, step)
    local K = height / 1080 * Presets.SIZE_FACTOR[step]
    local floor = math.floor
    local function snap(v)
        if v < 0 then
            return -snap(-v)
        end
        local n = floor(v * K + 0.5)
        if n < 1 and v > 0 then
            n = 1
        end
        return n / K
    end
    return { W = W, H = H, CW = CW, K = K, pixel = 1 / K, snap = snap, round = function(v) return floor(v * K + 0.5) / K end }
end

-- The item a rectangle is resolved with: the registered one (without its measured height: a plan never reads the
-- frames), for a group frame with the planned holder size, else one made from the catalogue.
local function viewOf(id, w, h)
    local Layout = ns.Layout
    local item = Layout and Layout.Item(id)
    local view = {}
    if item then
        for k, v in pairs(item) do
            view[k] = v
        end
        view.appliedH, view.holder = nil, nil
    else
        local cat = Presets.ITEMS[id]
        view.id, view.point, view.anchor, view.x, view.y = id, "CENTER", "hud", 0, 0
        view.scalable = true
        view.spec = { group = cat and cat[1] }
        if cat and cat[4] then
            local lim = Presets.LIMITS[cat[1]]
            if lim then
                view.minW, view.minH, view.maxW, view.maxH = lim[1], lim[2], lim[3], lim[4]
            end
        end
    end
    if id == "party" or id == "raid" or not item then
        view.w, view.h = w, h
        if id == "party" or id == "raid" then
            view.minW, view.maxW, view.minH, view.maxH = w, w, h, h
        end
    end
    return view
end

local function moduleOff(opts, id)
    local cat = Presets.ITEMS[id]
    return not cat or not Presets.HasModule(cat[1]) or (opts.modules and opts.modules[cat[1]] == false)
end

-- The planned smart settings: the profile's, with the planned ones on top (members merged).
local function smartOf(opts)
    if opts.smart == false then
        return nil
    end
    local DB = ns.DB
    local cfg = DB and DB.Base and DB.Base("smart") or {}
    if type(opts.smart) == "table" then
        for k, v in pairs(opts.smart) do
            if k == "members" and type(v) == "table" then
                cfg.members = type(cfg.members) == "table" and cfg.members or {}
                for m, on in pairs(v) do
                    cfg.members[m] = on
                end
            else
                cfg[k] = v
            end
        end
    end
    return cfg
end

-- The planned column of the smart layout (Stack.PlanWith on a stand-in of the layout); fills geo.smart and replaces the
-- rectangles of its members.
local function planColumn(geo, entries, views, rectOf, env, o, opts, role)
    local cfg = smartOf(opts)
    geo.smart = { enabled = cfg ~= nil and cfg.enabled == true, side = cfg and cfg.side, samples = {} }
    local Stack, Layout = ns.Stack, ns.Layout
    if not (geo.smart.enabled and Stack and Stack.PlanWith and Layout) then
        return
    end
    local samples = {}
    for id, h in pairs(Presets.SAMPLES) do
        samples[id] = h
    end
    for id, h in pairs(opts.samples or {}) do
        samples[id] = h
    end
    for id, h in pairs(samples) do
        if type(h) == "number" then
            geo.smart.samples[id] = { h = h, sample = true }
        end
    end
    -- the column takes the elements that exist: with items registered (the game) only those, else (a plan without the
    -- modules running) every item of the catalogue
    local registered = Layout.Items()[1] ~= nil
    local members, list = {}, {}
    for _, id in ipairs(Presets.ORDER) do
        if views[id] and (not registered or Layout.Item(id)) then
            members[id] = views[id]
            list[#list + 1] = views[id]
        end
    end
    local proxy = setmetatable({}, { __index = Layout })
    function proxy.Item(id)
        return members[id]
    end
    function proxy.Items()
        return list
    end
    function proxy.Get(id)
        local v = views[id]
        if not v then
            return
        end
        local e = entries[id] or {}
        local function pick(k, fallback)
            if e[k] ~= nil then
                return e[k]
            end
            return fallback
        end
        return pick("point", v.point), pick("anchor", v.anchor), pick("x", v.x), pick("y", v.y), pick("w", v.w),
            pick("h", v.h), pick("scale", 1), pick("hidden", false)
    end
    function proxy.IsHidden(id)
        local e = entries[id]
        return e ~= nil and e.hidden == true
    end
    -- the example height of a dynamic member; whether the element is there at all (a tracker without quests, a damage
    -- meter without its addon): a height the plan gives says yes, false says no, else (the default examples) the live answer
    local given = opts.samples or {}
    function proxy.Extent(id)
        local h = samples[id]
        if h == false then
            return nil, nil, false
        end
        local present
        if type(given[id]) == "number" then
            present = true
        else
            present = select(3, Layout.Extent(id)) ~= false
        end
        return nil, type(h) == "number" and h or nil, present
    end
    function proxy.Rect(id)
        return rectOf(id)
    end
    local DB = ns.DB
    local ab = DB.Base("modules.actionbars")
    if type(ab) == "table" then
        for n = 1, 8 do
            local bar = ab["bar" .. n]
            if type(bar) == "table" then
                local v = plannedValue(o, opts, "modules.actionbars.bar" .. n .. ".enabled", role)
                if v ~= nil then
                    bar.enabled = v
                end
            end
        end
        for path, value in pairs(opts.settings or {}) do
            if string.sub(path, 1, 19) == "modules.actionbars." then
                DB.util.setIn(ab, DB.util.split(string.sub(path, 20)), value)
            end
        end
    end
    local src = { layout = proxy, db = { profile = { smart = cfg, modules = { actionbars = ab } } } }
    if cfg.members and cfg.members.menuBlock and ns.AB then
        src.block = ns.AB.MenuBlock
    end
    local plan = Stack.PlanWith(src, env)
    if not plan then
        return
    end
    geo.smart.fallback, geo.smart.shift, geo.smart.lane, geo.smart.pair = plan.fallback, plan.shift, plan.lane, plan.pair
    for id, st in pairs(plan.states) do
        local item, v = geo.items[id], members[id]
        if item and v then
            local l, b, ew, eh, _, _, _, _, scale = Layout.Resolve(v, st.point, st.anchor, st.x, st.y, st.w, st.h,
                st.scale, env)
            item.l, item.b, item.w, item.h, item.scale, item.source = l, b, ew, eh, scale, "smart"
        end
    end
end

-- key "default" (the fallback base of a layout without a template, Layout.SetBase): no template, the items the modules have
-- registered stand at their own default places (and at the layout's own values in opts.items), as the layout shows them.
local NO_TEMPLATE = {}

function Presets.Geometry(key, opts)
    opts = opts or {}
    local style, situation, role, density = Presets.Parse(key)
    local fallback = key == "default"
    if not style and not fallback then
        return nil
    end
    local o = fallback and {} or optionsOf(key)
    local width, height, step, aspect = screenOf(opts)
    local env = envOf(width, height, step, aspect)
    local Situation = ns.Situation
    local viewRole = opts.role or role or (Situation and Situation.role)
    if not Presets.isRole[viewRole] then
        viewRole = "DAMAGER"
    end
    local viewSituation = opts.situation or (Situation and Situation.current)
    if not Presets.GROUPS_SHOWN[viewSituation] then
        viewSituation = "solo"
    end
    local shared = situation == Presets.SHARED
    -- the bracket of the raid frames (1..3: up to 10, 25, 40 players): planned, else the current group's
    local bracket = opts.bracket
    if not (type(bracket) == "number" and bracket >= 1 and bracket <= Presets.BRACKETS) then
        local GF = ns.GroupFrames
        bracket = ({ small = 1, medium = 2, large = 3 })[GF and GF.bracket] or 1
    end
    return withPlanned(o, opts, function()
        local preset = opts.preset or (fallback and NO_TEMPLATE) or templateOf(key, width, height, aspect, step)
        local geo = { key = key, style = style, situation = situation, role = role, density = density,
            view = { role = viewRole, situation = viewSituation, bracket = bracket },
            screen = { width = width, height = height, sizeStep = step, hudAspect = aspect, W = env.W, H = env.H,
                CW = env.CW, K = env.K },
            items = {}, order = {}, groups = {}, problems = {} }
        if not preset then
            return geo
        end
        local size, cache = sizeFunction(o, opts, true)
        local entries, views = {}, {}
        for _, id in ipairs(Presets.ORDER) do
            -- without a template only what a module registered is on the screen
            if not moduleOff(opts, id) and not (fallback and not (ns.Layout and ns.Layout.Item(id))) then
                local e, own = {}, opts.items and opts.items[id]
                local t = preset[id]
                for _, f in ipairs(FIELDS) do
                    if own and own[f] ~= nil then
                        e[f] = own[f]
                    elseif t and t[f] ~= nil then
                        e[f] = t[f]
                    end
                end
                local w, h = size(id, viewRole, id == "raid" and bracket or 3)
                entries[id] = e
                views[id] = viewOf(id, w, h)
                geo.items[id] = { source = (own and next(own) and "layout") or (t and "template") or "module" }
                geo.order[#geo.order + 1] = id
            end
        end
        for _, kind in ipairs({ "party", "raid" }) do
            local c = cache[kind .. ":" .. viewRole .. ":" .. (kind == "raid" and bracket or 3)]
            geo.groups[kind] = c and c[3] or nil
        end
        -- the rectangles from the layout alone (Layout.Resolve, an attached item from the one it follows)
        local done = {}
        local function rectOf(id, depth)
            local r = done[id]
            if r then
                return r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9], r[10]
            end
            local e, v = entries[id], views[id]
            if not v then
                return
            end
            local follow = e.follow
            local rl, rb, rew, reh
            if type(follow) == "table" and views[follow.id] and (depth or 0) < 5 then
                rl, rb, rew, reh = rectOf(follow.id, (depth or 0) + 1)
            else
                follow = nil
            end
            local res = { ns.Layout.Resolve(v, e.point or v.point, e.anchor or v.anchor, e.x or v.x, e.y or v.y,
                e.w or v.w, e.h or v.h, e.scale or 1, env, follow, rl, rb, rew, reh) }
            done[id] = res
            return res[1], res[2], res[3], res[4], res[5], res[6], res[7], res[8], res[9], res[10]
        end
        for id, item in pairs(geo.items) do
            local e = entries[id]
            local l, b, ew, eh, _, _, _, _, scale = rectOf(id)
            item.l, item.b, item.w, item.h, item.scale = l, b, ew, eh, scale
            local off = e.hidden == true
            if SWITCH[id] and plannedValue(o, opts, SWITCH[id], viewRole) == false then
                off = true
            end
            item.situations = {}
            if id == "party" or id == "raid" then
                item.reserved = not e.standby
                for _, s in ipairs(Presets.VIEW_SITUATIONS) do
                    item.situations[s] = not off and Presets.GROUPS_SHOWN[s][id] == true
                end
                item.state = off and "hidden" or ((item.situations[viewSituation] and item.reserved) and "shown" or "standby")
            else
                for _, s in ipairs(Presets.VIEW_SITUATIONS) do
                    item.situations[s] = not off
                end
                item.state = off and "hidden" or "shown"
            end
        end
        planColumn(geo, entries, views, rectOf, env, o, opts, viewRole)
        -- the problems with the same plan (missing values from the same base as the rectangles)
        if not fallback then
            local checkOpts = setmetatable({ base = opts.base or "profile" }, { __index = opts })
            local _, problems = checkWith(key, style, situation, role, o, width, height, aspect, step, preset, checkOpts)
            geo.problems = problems
        end
        geo.shared = shared
        return geo
    end)
end

-- Rectangles (left, bottom, right, top) of the visible items of a key in a unit square 0..1 of the root, for the
-- schematic preview of the wizard: { { id, x, y, w, h } } with y from the top; then the aspect ratio of the root and
-- the left and right edge of the HUD canvas (0..1).
function Presets.Schematic(key, width, height, hudAspect, sizeStep)
    local _, _, role = Presets.Parse(key)
    local o = optionsOf(key)
    local preset = Presets.Get(key, width, height, hudAspect, sizeStep)
    local out = {}
    local W, H, CW = Presets.Space(width, height, hudAspect, sizeStep)
    if not preset then
        return out, W / H, 0, 1
    end
    for _, r in ipairs(rects(preset, role or Presets.ANY_ROLE, 3, W, H, CW, o and o.partyMode)) do
        if not r.owner then
            out[#out + 1] = { id = r.id, x = r[1] / W, y = 1 - r[4] / H, w = (r[3] - r[1]) / W, h = (r[4] - r[2]) / H }
        end
    end
    return out, W / H, (W - CW) / 2 / W, (W + CW) / 2 / W
end
