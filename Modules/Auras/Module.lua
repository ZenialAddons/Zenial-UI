local ADDON, ns = ...

local C, E, Auras, L = ns.C, ns.E, ns.Auras, ns.L

-- The auras module: the player's buffs and debuffs (own layout items) and the auras on the target, focus and
-- boss frames (attached to the ZenialUI unit frames). All of it is built on ns.Auras (Display.lua).
local M = ns.Modules.New("auras", {
    title = L("Auren", "Auras"),
    desc = L("Eigene Buff- und Debuff-Anzeigen für Spieler, Ziel, Fokus und Bosse.",
        "Own buff and debuff displays for player, target, focus and bosses."),
    group = "combat",
    default = true,
    conflicts = { "ElvUI" },
})
ns.AurasModule = M

M.displays = {} -- id -> display; ids: buffs, debuffs, target, targetBuffs, focus, boss1..boss5
M.cfgOf = {}    -- id -> settings key
M.attachedFrame = {} -- id -> the unit frame an attached display hangs on
M.parked = {}   -- id -> a switched-off display kept for the next switch-on (the client never frees a frame)
M.editorOpen = false

local HOLDERS = { "buffs", "debuffs" }
local TITLE = { buffs = L("Buffs", "Buffs"), debuffs = L("Debuffs", "Debuffs") }
-- Top right, left of the minimap (Auras.MINIMAP_CLEAR), growing left and down: the buffs at the top, the debuffs
-- below the largest height the buffs take (two rows of 28 plus the 15 of the time text below, one gap of 6: 92 units)
-- and a gap of 8.
local BUFFS_TOP, BUFFS_MAX_HEIGHT, BLOCK_GAP = 24, 92, 8
local PLACE = {
    buffs = { point = "TOPRIGHT", anchor = "screen", x = -Auras.MINIMAP_CLEAR, y = -BUFFS_TOP },
    debuffs = { point = "TOPRIGHT", anchor = "screen", x = -Auras.MINIMAP_CLEAR,
        y = -(BUFFS_TOP + BUFFS_MAX_HEIGHT + BLOCK_GAP) },
}
local GAP = 4

local function report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

-- Specs ----------------------------------------------------------------------------------------------------------------------

local function common(cfg)
    return { size = cfg.size, spacing = cfg.spacing, perRow = cfg.perRow, max = cfg.max, growth = cfg.growth,
        showTime = cfg.showTime, showStacks = cfg.showStacks,
        dispelBorder = cfg.dispelBorder, tooltips = cfg.tooltips, timeBelow = cfg.timeBelow, kind = "unit" }
end

local pvpForced = false -- the layouts ask for the largest case (Auras.RowFlowHeight)

local function pvp()
    return pvpForced or (M.db ~= nil and M.db.pvpEmphasis == true)
end

-- The focus shows ONE row above the frame (the number of icons shown cannot be read in combat, so nothing may follow it).
-- The row is as wide as the unit frame (its set width); `max` is clamped to what fits when every icon has the largest size
-- of the display, so the icons of any mix share one line. The stored `max` is not changed. Returns the effective maximum.
-- (The two rows of the target are as wide as their frame as well, but wrap into more lines: see lineMax.)
local function rowMax(cfgName, cfg, largest)
    local cap = Auras.RowCap(Auras.RowWidth(cfgName), cfg.spacing, largest)
    local m = type(cfg.max) == "number" and cfg.max or cap
    return math.max(1, math.min(m, cap))
end

-- The maximum of a row of the target: the setting, as many lines as it needs (the room follows the settings, not the auras).
local function lineMax(cfg)
    return math.max(1, type(cfg.max) == "number" and cfg.max or 1)
end

-- Crowd control and important auras as an additional larger group in front (client filters, no Lua matching),
-- `each` icons per group. Returns the number of icons left for the other groups.
local function emphasis(groups, cfg, total)
    local big = Auras.EmphasisSize(cfg)
    local each = math.min(2, math.floor(total / 3))
    if each < 1 then
        return total
    end
    groups[#groups + 1] = { key = "pvpcc", filter = "HARMFUL|CROWD_CONTROL", size = big, max = each, order = 1,
        emphasis = true }
    groups[#groups + 1] = { key = "pvpimp", filter = "HELPFUL|IMPORTANT", size = big, max = each, order = 2,
        emphasis = true }
    return total - 2 * each
end

local largest = Auras.LargestIcon

local SPECS = {
    buffs = function(cfg)
        local spec = common(cfg)
        spec.filter, spec.sort, spec.cancelable, spec.enchants = "HELPFUL", "Default", true, true
        return spec
    end,
    debuffs = function(cfg)
        local spec = common(cfg)
        spec.filter, spec.sort = "HARMFUL", "Default"
        return spec
    end,
    -- Own debuffs first without duplicating anything in Lua: "!PLAYER" is the client's negation of "PLAYER".
    target = function(cfg)
        local spec, groups = common(cfg), {}
        local extra = pvp() and "|!CROWD_CONTROL" or ""
        local rest = lineMax(cfg)
        spec.max, spec.rowWidth = rest, Auras.RowWidth("target")
        if pvp() then
            rest = emphasis(groups, cfg, rest)
        end
        if cfg.ownFirst then
            local own = math.max(1, math.ceil(rest / 2))
            groups[#groups + 1] = { key = "own", filter = "HARMFUL|PLAYER" .. extra, size = Auras.OwnSize(cfg), order = 3,
                own = true, max = math.min(own, rest) }
            groups[#groups + 1] = { key = "other", filter = "HARMFUL|!PLAYER" .. extra, order = 4,
                max = math.max(0, rest - own) }
        else
            groups[#groups + 1] = { key = "all", filter = "HARMFUL" .. extra, order = 3, max = rest }
        end
        spec.groups = groups
        return spec
    end,
    targetBuffs = function(cfg)
        local spec = common(cfg)
        spec.filter, spec.sort = pvp() and "HELPFUL|!IMPORTANT" or "HELPFUL", "Default"
        spec.max, spec.rowWidth = lineMax(cfg), Auras.RowWidth("targetBuffs")
        return spec
    end,
    -- Own debuffs by the source of the aura (PLAYER) show nothing on a map with addon restrictions (a dungeon): the second
    -- group takes what the client flags for plates whose source is not PLAYER or cannot be told (see Nameplates/Frame.lua).
    boss = function(cfg)
        local spec = common(cfg)
        spec.sort = "Default"
        spec.groups = {
            { key = "all", filter = "HARMFUL|PLAYER", max = cfg.max, order = 1, forceNew = false },
            { key = "ownx", filter = "HARMFUL|INCLUDE_NAME_PLATE_ONLY|!PLAYER", candidate = { nameplateShowPersonal = true },
                max = math.min(2, cfg.max), order = 2, forceNew = false },
        }
        spec.max = cfg.max
        return spec
    end,
}
SPECS.focus = function(cfg)
    local spec, groups = common(cfg), {}
    local rest = rowMax("focus", cfg, largest(cfg, pvp()))
    spec.max, spec.rowWidth = rest, Auras.RowWidth("focus")
    if pvp() then
        rest = emphasis(groups, cfg, rest)
    end
    groups[#groups + 1] = { key = "all", filter = pvp() and "HARMFUL|!CROWD_CONTROL" or "HARMFUL", order = 3,
        max = rest }
    spec.groups = groups
    return spec
end

-- The height of a row of the target with all its lines at its maximum (settings only), for the room the layouts keep clear.
function Auras.RowFlowHeight(name, cfg, withEmphasis)
    pvpForced = withEmphasis == true
    local ok, spec = pcall(function() return Auras.Normalize(SPECS[name](cfg)) end)
    pvpForced = false
    if not ok then
        error(spec, 0)
    end
    local _, h = Auras.Flow(spec, false, nil, "max")
    return h
end

local function specFor(name)
    local spec = SPECS[name](M.db[name])
    if name == "target" or name == "targetBuffs" then
        -- the lines of a row stack away from the frame: the vertical growth follows the side the row takes
        spec.growth = Auras.RowGrowth(spec.growth, M.side and M.side[name] or Auras.SideOf(M.db[name]))
    end
    return spec
end

-- Anchoring ------------------------------------------------------------------------------------------------------------------

-- Where the display sits on its unit frame: above (focus) or beside (bosses). "below" is still understood for a mode a
-- caller asks for. The two rows of the target have their own place (placeTargetRow).
local function anchorFor(mode, growth)
    local corner = Auras.Corner(growth)
    local left = string.find(corner, "LEFT", 1, true) ~= nil
    local top = string.find(corner, "TOP", 1, true) ~= nil
    if mode == "above" then
        return left and "TOPLEFT" or "TOPRIGHT", 0, GAP
    elseif mode == "below" then
        return left and "BOTTOMLEFT" or "BOTTOMRIGHT", 0, -GAP
    end
    return (top and "TOP" or "BOTTOM") .. (left and "RIGHT" or "LEFT"), left and GAP or -GAP, 0
end

-- `stack` names the display that is closer to the frame on the same side: the target's buffs sit outside its debuffs, which
-- stand right on the frame edge (the buffs take the edge itself when the debuffs are off or on the other side).
local ATTACH = {
    { id = "target", cfg = "target", unit = "target", mode = "above" },
    { id = "targetBuffs", cfg = "targetBuffs", unit = "target", mode = "above", stack = "target" },
    { id = "focus", cfg = "focus", unit = "focus", mode = "above" },
    { id = "boss", cfg = "boss", unit = "boss", mode = "side", multi = true },
}

-- Holder displays (the player's own) ---------------------------------------------------------------------------------------

local function holderSpec(name, spec, protected)
    local w, h = Auras.Flow(Auras.Normalize(spec), false, nil, "max")
    return {
        title = TITLE[name], group = "auras", size = { w, h },
        default = PLACE[name], resizable = false, protected = protected,
    }
end

local function registerHolder(name, protected)
    return ns.Layout.Register(name, holderSpec(name, specFor(name), protected))
end

local function placeHolderDisplay(name)
    local d = M.displays[name]
    local holder = ns.Layout.Item(name).holder
    d:SetAnchor(holder, Auras.Corner(M.db[name].growth), 0, 0)
end

-- A switched-off display is suspended and kept (per id); switched on again on the same parent it is resumed, with the settings
-- of the moment, instead of making new frames.
local function park(id, d)
    local old = M.parked[id]
    if old and old ~= d then
        old:Release()
    end
    d:SetPreview(nil)
    d:Suspend()
    M.parked[id] = d
end

local function unpark(id, parent, unit, spec)
    local d = M.parked[id]
    M.parked[id] = nil
    if not d then
        return nil
    end
    -- only while the way it shows auras still exists (else a new Attach decides again)
    local usable = (d.engine == "icons" and Auras.IconsAvailable()) or (d.engine == "container" and C.has.auraContainer ~= false)
    if d.released or d.parent ~= parent or not usable then
        d:Release()
        return nil
    end
    d:Restyle(spec)
    d:Resume(unit)
    return d
end

local function createHolderDisplay(name)
    if M.displays[name] or not M.db[name].enabled then
        return
    end
    local holder = registerHolder(name, false)
    local ok, d = pcall(function()
        local spec = specFor(name)
        return unpark(name, holder, "player", spec) or Auras.Attach(holder, "player", spec)
    end)
    if not ok then
        C.LogFailure("auras." .. name, d)
        report(d)
        return
    end
    M.displays[name], M.cfgOf[name] = d, name
    -- path A containers are protected-adjacent: the holder is then applied out of combat only
    registerHolder(name, d.engine == "container")
    placeHolderDisplay(name)
    -- the holder (a parent of the display, alpha only): no script is set on any aura button
    ns.Visibility.Attach("auras." .. name, {
        frame = holder,
        read = function()
            local own = M.db and M.db[name]
            return own and own.visibility or "always"
        end,
    })
    if d.engine ~= "none" then
        Auras.DisableBlizzard(name)
    end
end

-- Attached displays (on the ZenialUI unit frames) ----------------------------------------------------------------------

-- The sides of the two target rows --------------------------------------------------------------------------------------------

M.side = {} -- settings key (target, targetBuffs) -> the side the row really takes: "above" or "below"
local OPPOSITE = { above = "below", below = "above" }

local function rectsMeet(al, ab, ar, at, bl, bb, br, bt)
    return al < br and bl < ar and ab < bt and bb < at
end

-- Where a row of the target stands, root units: `offset` from the frame edge on `side`, as wide and high as its frame.
local function rowRect(d, cfg, side, offset, tl, tb, tr, tt, scale)
    local w, h = d.width * scale, d.height * scale
    -- (the corner of a growth is the one the row starts at: LEFT, the row starts at the left edge)
    local left = string.find(Auras.Corner(cfg.growth), "LEFT", 1, true) and tl or tr - w
    if side == "below" then
        local top = tb - offset * scale
        return left, top - h, left + w, top
    end
    local bottom = tt + offset * scale
    return left, bottom, left + w, bottom + h
end

-- The side each row of the target takes (M.side). The wish of the settings, unless the cast bar of the target stands in
-- a place of its own (or not under the frame) and a row would meet it: then the row takes the other side when that is free of the bar. The wish
-- stays in the settings. Reads settings and layout only, no aura count.
local function resolveSides()
    local out = M.side
    local want = { target = Auras.SideOf(M.db.target), targetBuffs = Auras.SideOf(M.db.targetBuffs) }
    out.target, out.targetBuffs = want.target, want.targetBuffs
    local Layout = ns.Layout
    local mode = Auras.CastbarMode()
    -- a bar in its default place stands directly under the frame and keeps its room: the rows below start under it
    if not Layout or mode == "none" or (mode == "default" and Auras.CastRoom() > 0) then
        return out
    end
    local tl, tb, tw, th, _, _, _, _, scale = Layout.Rect("target")
    local cl, cb, cw, ch = Layout.Rect("castbar_target")
    if not (tl and cl) then
        return out
    end
    local tr, tt, cr, ct = tl + tw, tb + th, cl + cw, cb + ch
    local edge, gap = Auras.EdgeGap(), Auras.RowGap()
    local used = {}
    for i = 1, #Auras.TARGET_ROWS do
        local name = Auras.TARGET_ROWS[i]
        local d = M.displays[name]
        if d then
            local function meets(side)
                local l, b, r, t = rowRect(d, M.db[name], side, used[side] or edge, tl, tb, tr, tt, scale)
                return rectsMeet(l, b, r, t, cl, cb, cr, ct)
            end
            local side = want[name]
            if meets(side) and not meets(OPPOSITE[side]) then
                side = OPPOSITE[side]
            end
            out[name] = side
            used[side] = (used[side] or edge) + d.height + gap
        end
    end
    return out
end

-- Anchors one row of the target on its frame: the debuffs on the edge, the buffs outside them on the same side (right on the
-- edge when the debuffs are off or on the other side). Below the frame the first row starts under the room of the target's
-- cast bar (Auras.CastRoom): the bar stays directly under the frame and the rows, which may have several lines, hang under
-- it. The corner of the row that touches the frame side is named here, the horizontal one follows the growth direction.
local function placeTargetRow(id, def, frame)
    local d = M.displays[id]
    local sides = resolveSides()
    local side = sides[def.cfg]
    local grow = Auras.RowGrowth(M.db[def.cfg].growth, side)
    if d.spec.growth ~= grow then
        d:Restyle(specFor(def.cfg))
    end
    local offset = Auras.EdgeGap()
    if side == "below" then
        local room = Auras.CastRoom()
        offset = room > 0 and room or offset
    end
    local inner = def.stack and M.displays[def.stack]
    if inner and sides[M.cfgOf[def.stack]] == side then
        offset = offset + inner.height + Auras.RowGap()
    end
    local h = string.find(Auras.Corner(grow), "LEFT", 1, true) and "LEFT" or "RIGHT"
    if side == "below" then
        d:SetAnchor(frame, "BOTTOM" .. h, 0, -offset, "TOP")
    else
        d:SetAnchor(frame, "TOP" .. h, 0, offset, "BOTTOM")
    end
end

-- Whether the frames of the target still stand as Identity.TopFree says now (a row switched on or off, the module switched, a side
-- taken or given up): if not, they are laid out once more, out of combat. Called after every placing of the rows.
local restyleTargetFrame
local function checkTopFree()
    local UnitFrames, Identity = ns.UnitFrames, ns.Identity
    local list = UnitFrames and UnitFrames.frames and UnitFrames.frames.target
    if not (list and Identity and Identity.TopFree) then
        return
    end
    for i = 1, #list do
        local f = list[i]
        if f.zuiIdBox and f.zuiTopFree ~= nil and f.zuiTopFree ~= Identity.TopFree(f) then
            E.AfterCombat("zui_auras_targetfree", restyleTargetFrame)
            return
        end
    end
end

local function placeAttached(id, def, frame)
    if def.cfg == "target" or def.cfg == "targetBuffs" then
        return placeTargetRow(id, def, frame)
    end
    local d = M.displays[id]
    local rel, x, y = anchorFor(def.mode, M.db[def.cfg].growth)
    d:SetAnchor(frame, rel, x, y)
end

-- The two rows of the target follow each other: one appears, goes away or changes its size, the other moves.
local function placeStacked()
    for _, def in ipairs(ATTACH) do
        local d = (def.cfg == "target" or def.cfg == "targetBuffs") and M.displays[def.id]
        if d and M.attachedFrame[def.id] then
            placeAttached(def.id, def, M.attachedFrame[def.id])
        end
    end
    checkTopFree()
end

-- The rows below the target frame start under the room of its cast bar, and the bar and the frame decide which side a row may
-- take: the rows are placed again whenever settings, layout, scale or the bar change. Out of combat; the cast bar itself
-- never moves for the rows.
local function reflowCastbar()
    E.AfterCombat("zui_auras_castshift", function()
        if M.active then
            placeStacked()
        end
        checkTopFree() -- also after the module went off: the rows are gone then
    end)
end

-- The side a row of the target really takes ("above" | "below"), nil without the row. For the settings page.
function Auras.UsedSide(cfgName)
    return M.active and M.displays[cfgName] and M.side[cfgName] or nil
end

local function createAttached(id, def, frame)
    if M.displays[id] or type(frame.unit) ~= "string" or not M.db[def.cfg].enabled then
        return
    end
    local ok, d = pcall(function()
        local spec = specFor(def.cfg)
        return unpark(id, frame, frame.unit, spec) or Auras.Attach(frame, frame.unit, spec)
    end)
    if not ok then
        C.LogFailure("auras." .. id, d)
        report(d)
        return
    end
    M.displays[id], M.cfgOf[id] = d, def.cfg
    M.attachedFrame[id] = frame
    placeAttached(id, def, frame)
end

-- Creates the attached displays whose unit frame exists. A display without its unit frame is not created.
local function syncAttached()
    local UF = ns.UnitFrames
    local frames = UF and UF.frames
    if type(frames) ~= "table" then
        return
    end
    for _, def in ipairs(ATTACH) do
        local list = frames[def.unit]
        if list then
            for i = 1, def.multi and #list or 1 do
                if list[i] then
                    createAttached(def.multi and (def.id .. i) or def.id, def, list[i])
                end
            end
        end
    end
    placeStacked()
end

local function defFor(cfgName)
    for _, def in ipairs(ATTACH) do
        if def.cfg == cfgName then
            return def
        end
    end
end

-- Calls fn(id, display) for every display of one settings key.
local function eachOf(cfgName, fn)
    for id, d in pairs(M.displays) do
        if M.cfgOf[id] == cfgName then
            fn(id, d)
        end
    end
end

local function restyleOne(id, d)
    local cfgName = M.cfgOf[id]
    d:Restyle(specFor(cfgName))
    if M.attachedFrame[id] then
        placeAttached(id, defFor(cfgName), M.attachedFrame[id])
        placeStacked()
    else
        registerHolder(id, d.engine == "container")
        placeHolderDisplay(id)
    end
end

local function restyle(cfgName)
    eachOf(cfgName, restyleOne)
end

local function restyleAll()
    Auras.InvalidateCurve()
    for id, d in pairs(M.displays) do
        restyleOne(id, d)
    end
end

local function releaseAll()
    for id, d in pairs(M.displays) do
        park(id, d)
        M.displays[id], M.cfgOf[id], M.attachedFrame[id] = nil, nil, nil
    end
end

local function createAll()
    for i = 1, #HOLDERS do
        local name = HOLDERS[i]
        if M.db[name].enabled then
            createHolderDisplay(name)
        else
            registerHolder(name, false)
        end
    end
    syncAttached()
end

-- Switches one settings key on or off; out of combat.
local function applyEnabled(cfgName)
    E.AfterCombat("zui_auras_toggle_" .. cfgName, function()
        if not M.active then
            return -- the module went off while this waited for the combat to end
        end
        if M.db[cfgName].enabled then
            if cfgName == "buffs" or cfgName == "debuffs" then
                createHolderDisplay(cfgName)
            else
                syncAttached()
            end
        else
            eachOf(cfgName, function(id, d)
                park(id, d)
                M.displays[id], M.cfgOf[id], M.attachedFrame[id] = nil, nil, nil
            end)
            placeStacked()
        end
    end)
end

-- Preview and editor ---------------------------------------------------------------------------------------------------

local function icon(name)
    return "Interface\\Icons\\" .. name
end

local SAMPLE_BUFFS = {
    { icon = icon("Spell_Holy_WordFortitude"), duration = 1800, count = 1, harmful = false, own = false },
    { icon = icon("Spell_Nature_Rejuvenation"), duration = 12, count = 1, harmful = false, own = true },
    { icon = icon("Spell_Holy_PowerWordShield"), duration = 20, count = 3, harmful = false, own = false },
    { icon = icon("Spell_Holy_Renew"), duration = 15, count = 1, harmful = false, own = true },
    { icon = icon("Spell_Magic_MageArmor"), duration = 0, count = 2, harmful = false, own = false },
    { icon = icon("Ability_Druid_Enrage"), duration = 40, count = 1, harmful = false, own = false },
}
local SAMPLE_DEBUFFS = {
    { icon = icon("Spell_Shadow_ShadowWordPain"), duration = 18, count = 1, dispel = "Magic", harmful = true, own = true },
    { icon = icon("Spell_Shadow_CurseOfTounges"), duration = 30, count = 1, dispel = "Curse", harmful = true, own = false },
    { icon = icon("Spell_Shadow_CallofBone"), duration = 12, count = 2, dispel = "Disease", harmful = true, own = true },
    { icon = icon("Spell_Nature_CorrosiveBreath"), duration = 8, count = 1, dispel = "Poison", harmful = true, own = false },
    { icon = icon("Ability_Rogue_Rupture"), duration = 9, count = 3, harmful = true, own = true },
    { icon = icon("Spell_Shadow_CurseOfSargeras"), duration = 15, count = 1, harmful = true, own = false },
}

local function pick(list, harmful, ownOnly)
    local out = {}
    for i = 1, #list do
        if list[i].harmful == harmful and (not ownOnly or list[i].own) then
            out[#out + 1] = list[i]
        end
    end
    return out
end

-- The plain fake auras one display shows, or nil when it shows none right now.
local function previewFor(id)
    local active = ns.Preview and ns.Preview.active
    local cfgName = M.cfgOf[id]
    if M.attachedFrame[id] then
        -- the editor shows the two rows of the target next to its cast bar, wherever they stand now
        local inEditor = M.editorOpen and (cfgName == "target" or cfgName == "targetBuffs")
        if not (inEditor or (active and active.auras == true)) then
            return nil
        end
        if cfgName == "boss" then
            return pick(SAMPLE_DEBUFFS, true, true)
        end
        local fake = ns.Preview.Unit(M.displays[id].unit)
        if not fake or not fake.auras or #fake.auras == 0 then
            return cfgName == "targetBuffs" and SAMPLE_BUFFS or SAMPLE_DEBUFFS
        end
        local list = pick(fake.auras, cfgName == "targetBuffs" and false or true)
        if #list < 3 then
            list = cfgName == "targetBuffs" and SAMPLE_BUFFS or SAMPLE_DEBUFFS
        end
        return list
    end
    if M.editorOpen or (active and active.auras == true) then
        return id == "buffs" and SAMPLE_BUFFS or pick(SAMPLE_DEBUFFS, true)
    end
    return nil
end

local function syncPreview()
    local combat = C.inCombat()
    for id, d in pairs(M.displays) do
        d:SetPreview((not combat) and previewFor(id) or nil)
    end
end

local function onPreview()
    syncPreview()
end

local function onEditor(_, open)
    M.editorOpen = open == true
    syncPreview()
end

-- Combat starts: real auras come back at once, inside the handler.
local function onCombatStart()
    for _, d in pairs(M.displays) do
        d:SetPreview(nil)
    end
end

-- Events ---------------------------------------------------------------------------------------------------------------------

local function refreshUnit(unit)
    for _, d in pairs(M.displays) do
        if d.unit == unit then
            d:Refresh()
        end
    end
end

local function refreshAll()
    for _, d in pairs(M.displays) do
        d:Refresh()
    end
end

local function onTarget()
    refreshUnit("target")
end

local function onFocus()
    refreshUnit("focus")
end

local function onEngage()
    for id, d in pairs(M.displays) do
        if M.cfgOf[id] == "boss" then
            d:Refresh()
        end
    end
end

-- The rows above target and focus are as wide as their unit frame: a new width (settings page, layout editor, a whole
-- table reset or imported) sets them again, out of combat like the frame itself.
local ROW_DISPLAYS = { target = { "target", "targetBuffs" }, focus = { "focus" } }

local function onSettingElsewhere(_, path)
    if type(path) ~= "string" then
        return
    end
    -- the target's cast bar and its frame decide where the rows may stand and how much room they reserve
    if string.find(path, "^modules%.castbars%.target") or string.find(path, "^modules%.unitframes%.target") then
        reflowCastbar()
    end
    if string.find(path, "^modules%.unitframes%.[^%.]+%.enabled$") then
        E.AfterCombat("zui_auras_sync_attached", syncAttached)
        return
    end
    local unit = string.match(path, "^modules%.unitframes%.([^%.]+)%.width$") or string.match(path, "^modules%.unitframes%.([^%.]+)$")
    if unit and ROW_DISPLAYS[unit] then
        E.AfterCombat("zui_auras_rowwidth_" .. unit, function()
            for _, cfgName in ipairs(ROW_DISPLAYS[unit]) do
                restyle(cfgName)
            end
        end)
    end
end

function M:OnEnable()
    createAll()
    local any = false
    for _, d in pairs(self.displays) do
        any = any or d.engine ~= "none"
    end
    if next(self.displays) and not any then
        error(L("Das Spiel bietet keine Möglichkeit, Auren anzuzeigen.", "The game has no way to show auras."))
    end
    self:On("ZUI_PREVIEW", onPreview)
    self:On("ZUI_EDITOR", onEditor)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_REGEN_ENABLED", refreshAll)
    self:On("PLAYER_ENTERING_WORLD", refreshAll)
    self:On("ADDON_RESTRICTION_STATE_CHANGED", refreshAll)
    self:On("PLAYER_TARGET_CHANGED", onTarget)
    self:On("PLAYER_FOCUS_CHANGED", onFocus)
    self:On("INSTANCE_ENCOUNTER_ENGAGE_UNIT", onEngage)
    self:On("ZUI_SETTING_CHANGED", onSettingElsewhere)
    self:On("ZUI_LAYOUT_CHANGED", reflowCastbar)
    self:On("ZUI_SCALE_CHANGED", reflowCastbar)
    -- expiry warning and missing buffs (Warn.lua): its own events, owner is this module
    Auras.Warn.Enable(self)
    -- the editor or a preview may already be up when the module starts
    self.editorOpen = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true or false
    syncPreview()
    refreshAll()
    reflowCastbar()
    self.needsReload = false
end

-- Switching off at runtime: the warning work stops and every display is released; switching on runs OnEnable again.
-- Blizzard's buff frames stay silenced (Blizzard.lua), so the module still asks for a reload to bring them back.
function M:OnDisable()
    Auras.Warn.Disable()
    releaseAll()
    reflowCastbar()
    self.needsReload = true
end

function restyleTargetFrame()
    local UnitFrames, UF = ns.UnitFrames, ns.UF
    local list = UnitFrames and UnitFrames.frames and UnitFrames.frames.target
    local cfg = UnitFrames and UnitFrames.db and UnitFrames.db.target
    if not (UF and UF.Restyle and list and cfg) then
        return
    end
    for i = 1, #list do
        UF.Restyle(list[i], cfg)
    end
end

function M:OnSettings(path)
    if not path then
        restyleAll()
        for _, cfgName in ipairs(Auras.displays) do
            applyEnabled(cfgName)
        end
        reflowCastbar()
        return
    end
    local key, rest = string.match(path, "^modules%.auras%.([^%.]+)%.?(.*)$")
    if not key then
        return
    end
    if key == "expiry" then
        -- one look for every display, also the ones of other modules (nameplates, group frames)
        Auras.RestyleAll()
    elseif key == "pvpEmphasis" then
        restyle("target")
        restyle("focus")
        restyle("targetBuffs")
        reflowCastbar()
    elseif M.db[key] ~= nil and type(M.db[key]) == "table" then
        local rows = key == "target" or key == "targetBuffs"
        if rest == "" or rest == "enabled" then
            applyEnabled(key)
        end
        if rows and rest == "position" then
            -- only the side changes: nothing to restyle, the rows and the cast bar move together, out of combat
            reflowCastbar()
            -- a family with an identity draws above its top edge only while no row stands there (Identity.TopFree): the frame of
            -- the target is laid out once more, out of combat like the rows
            E.AfterCombat("zui_auras_targetfree", restyleTargetFrame)
        elseif rest ~= "enabled" then
            restyle(key)
        end
        if rows and rest ~= "position" then
            reflowCastbar()
        end
    end
end

-- A theme or performance change can change the corners of the frames, which sets how close the rows sit: the cast bar follows.
-- (the unit frames take their new corners a frame later: the rows and the bar are set once more then)
local function reflowLater()
    E.NextFrame("zui_auras_corners", reflowCastbar)
end

function M:OnTheme()
    restyleAll()
    reflowCastbar()
    reflowLater()
end

function M:OnPerf()
    restyleAll()
    reflowCastbar()
    reflowLater()
end
