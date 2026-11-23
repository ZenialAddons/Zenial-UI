local ADDON, ns = ...

local C, NP = ns.C, ns.NP

local L = ns.L
local Widgets = NP.Widgets
local concat, floor, min, max = table.concat, math.floor, math.min, math.max
local tostring, type = tostring, type

-- The aura display of a plate (one `auras` instance, one `crowdControl` instance per design) and the crowd control icon, which
-- is a slot of that display. The legacy design builds the spec of the display from the flat settings (NP.AuraSpec, Frame.lua) and
-- keeps doing so; a stored design gives the instance typed options and the spec is built from them (GenericAuraSpec below). The
-- options only choose what the module's own filters, sorts and layout already offer: which groups show, how many icons per group,
-- how big, in which order, and the rows. The lists (allow, block, highlight) name spell ids; the display applies them on its
-- own icon path outside the aura restriction only (Modules/Auras/Display.lua), nowhere else.

-- Aura rows and the crowd control icon ---------------------------------------------------------------------------------------

-- A display needs a unit token to be created with; a plate without a unit suspends it at once (IDLE_UNIT is only that
-- placeholder, a suspended display listens to nothing).
local function createAuras(P)
    if P.preview then
        return NP.NewPreviewAuras(P) -- the example plate of the settings page draws its rows itself (PagePreview.lua)
    end
    local d = ns.Auras.Attach(P, P.unit or NP.IDLE_UNIT, NP.AuraSpec(P))
    if d and not P.unit then
        d:Suspend()
    end
    return d
end

-- Options of the generic display --------------------------------------------------------------------------------------------

-- The groups a stored design can switch on, with what each one defaults to (the numbers the legacy design shows with the default
-- settings). size 0 = the size of the display. `hostile` says on which plates the group exists: own (debuffs of the player, two
-- native groups) and all (every debuff) replace each other, purge / steal / important are the buffs worth acting on, dispel is
-- what the group can dispel on a friendly unit.
local GROUPS = {
    { key = "own", on = true, max = 4, size = 0, hostile = true },
    { key = "all", on = false, max = 4, size = 0, hostile = true },
    { key = "purge", on = true, max = 2, size = 14, hostile = true },
    { key = "steal", on = true, max = 1, size = 14, hostile = true },
    { key = "important", on = true, max = 2, size = 14, hostile = true },
    { key = "dispel", on = true, max = 4, size = 0, hostile = false },
}

local schema = {
    -- the legacy design builds its spec from the flat settings and marks its instance
    legacy = { type = "boolean", default = false },
    size = { type = "number", default = 18, min = 10, max = 40 },
    spacing = { type = "number", default = 2, min = 0, max = 32 },
    perRow = { type = "number", default = 8, min = 1, max = 40 },
    rowWidth = { type = "number", default = 120, min = 0, max = 400 }, -- 0 = no single row (perRow decides)
    growth = { type = "string", default = "RIGHT_UP", values = { "RIGHT_DOWN", "LEFT_DOWN", "RIGHT_UP", "LEFT_UP" } },
    showStacks = { type = "boolean", default = false },
    allow = { type = "list" },
    block = { type = "list" },
    highlight = { type = "list" },
}
local SORTS = { "Default", "Expiration", "ExpirationOnly", "Name", "NameOnly", "BigDefensive", "Unsorted" }
for i = 1, #GROUPS do
    local g = GROUPS[i]
    local key = g.key
    schema[key] = { type = "boolean", default = g.on }
    schema[key .. "Max"] = { type = "number", default = g.max, min = 1, max = 6 }
    schema[key .. "Size"] = { type = "number", default = g.size, min = 0, max = 40 }
    schema[key .. "Sort"] = { type = "string", default = "Default", values = SORTS }
    schema[key .. "SortDirection"] = { type = "string", default = "Normal", values = { "Normal", "Reverse" } }
    schema[key .. "ShowTime"] = { type = "boolean", default = true }
end

-- The option names in a fixed order (the signature is built from them once per option table).
local KEYS = {}
for key in pairs(schema) do
    KEYS[#KEYS + 1] = key
end
table.sort(KEYS)

-- Generic spec ----------------------------------------------------------------------------------------------------------------

local function groupSize(o, key)
    local size = o[key .. "Size"]
    return size > 0 and size or o.size
end

-- The plate's crowd control instance of the design (the icon is a slot of this display), nil when the design has none.
local function crowdInstance(plan)
    local widgets = plan and plan.widgets
    for i = 1, widgets and #widgets or 0 do
        if widgets[i].kind == "crowdControl" then
            return widgets[i]
        end
    end
    return nil
end

-- `def.showTime`: nil = the display's setting (as the legacy groups), false = this group shows no time (container path).
local function timeOf(o, key)
    if o[key .. "ShowTime"] then
        return nil
    end
    return false
end

local function add(groups, def)
    groups[#groups + 1] = def
    return def
end

-- The spec of the display from the options of the instance. Filters, candidates and borders are the ones NP.AuraSpec uses for the
-- same group; `max` is capped as the legacy spec caps it (the module caps it again by the performance profile).
function NP.GenericAuraSpec(P, o)
    local detail = P.detail or ns.Perf.k.plateDetail
    local cap = detail >= 3 and 6 or 4
    local size = o.size
    local groups = {}
    local anyTime = false
    if P.hostile then
        local crowd = P.ccInst ~= nil
        local tail = crowd and "|!CROWD_CONTROL" or ""
        local all = o.all
        local key = all and "all" or "own"
        local count = min(o[key .. "Max"], cap)
        local gsize = groupSize(o, key)
        if o.all or o.own then
            anyTime = anyTime or o[key .. "ShowTime"]
            add(groups, { key = "own", filter = (all and "HARMFUL" or "HARMFUL|PLAYER") .. tail, max = count, size = gsize,
                own = not all, order = 1, forceNew = false, sort = o[key .. "Sort"],
                sortDirection = o[key .. "SortDirection"], showTime = timeOf(o, key) })
        end
        if o.own and not all then
            -- room in the row: the first group's icons and these share one line when they fit
            local width = o.rowWidth > 0 and o.rowWidth or o.perRow * (gsize + o.spacing)
            local perLine = floor((width + 2) / (gsize + 2))
            add(groups, { key = "ownx", filter = "HARMFUL|INCLUDE_NAME_PLATE_ONLY|!PLAYER" .. tail,
                candidate = { nameplateShowPersonal = true }, max = max(1, min(NP.AURA_LIMITS.fallback, perLine - count)),
                size = gsize, order = 1.5, forceNew = false, sort = o.ownSort, sortDirection = o.ownSortDirection,
                showTime = timeOf(o, "own") })
        end
        local newRow = true -- the first buff group starts the upper row
        if o.purge then
            anyTime = anyTime or o.purgeShowTime
            add(groups, { key = "purge", filter = "HELPFUL|RAID_PLAYER_DISPELLABLE", max = min(o.purgeMax, cap),
                size = groupSize(o, "purge"), border = "helpful", order = 2, forceNew = newRow, sort = o.purgeSort,
                sortDirection = o.purgeSortDirection, showTime = timeOf(o, "purge") })
            newRow = false
        end
        if o.steal then
            anyTime = anyTime or o.stealShowTime
            add(groups, { key = "steal", filter = "HELPFUL|!RAID_PLAYER_DISPELLABLE" .. (o.important and "|!IMPORTANT" or ""),
                candidate = { isStealable = true }, max = min(o.stealMax, cap), size = groupSize(o, "steal"),
                border = "steal", order = 3, forceNew = newRow, sort = o.stealSort,
                sortDirection = o.stealSortDirection, showTime = timeOf(o, "steal") })
            newRow = false
        end
        if o.important then
            anyTime = anyTime or o.importantShowTime
            add(groups, { key = "important", filter = "HELPFUL|IMPORTANT" .. (o.purge and "|!RAID_PLAYER_DISPELLABLE" or ""),
                max = min(o.importantMax, cap), size = groupSize(o, "important"), order = 4, forceNew = newRow,
                sort = o.importantSort, sortDirection = o.importantSortDirection, showTime = timeOf(o, "important") })
        end
        if crowd then
            add(groups, { key = "cc", slot = true, filter = "HARMFUL|CROWD_CONTROL", size = P.ccSize, showTime = true,
                place = NP.CrowdPlace(P) })
        end
    elseif o.dispel then
        anyTime = o.dispelShowTime
        add(groups, { key = "dispel", filter = "HARMFUL|RAID_PLAYER_DISPELLABLE", max = min(o.dispelMax, cap),
            size = groupSize(o, "dispel"), border = "harmful", order = 1, forceNew = false, sort = o.dispelSort,
            sortDirection = o.dispelSortDirection, showTime = timeOf(o, "dispel") })
    end
    local lists
    if #o.allow > 0 or #o.block > 0 or #o.highlight > 0 then
        lists = { allow = o.allow, block = o.block, highlight = o.highlight }
    end
    return { groups = groups, size = size, spacing = o.spacing, perRow = o.perRow, rowWidth = o.rowWidth > 0 and o.rowWidth or nil,
        growth = o.growth, kind = "group", showTime = detail >= 3 and anyTime == true, showStacks = o.showStacks,
        dispelBorder = false, tooltips = false, cancelable = false, lists = lists }
end

-- Signature of the generic spec: the options of an instance never change (a design is compiled once), so their text is built
-- once per option table and turned into a small number once per distinct text (equal options of two designs give the same
-- number); the plate's own facts are mixed in as numbers. Negative, so it never equals a legacy signature.
local optionSig = setmetatable({}, { __mode = "k" })
local interned, internedCount = {}, 0

local function optionsId(o)
    local id = optionSig[o]
    if id then
        return id
    end
    local parts = {}
    for i = 1, #KEYS do
        local v = o[KEYS[i]]
        parts[i] = type(v) == "table" and concat(v, ",") or tostring(v)
    end
    local text = concat(parts, "|")
    id = interned[text]
    if not id then
        internedCount = internedCount + 1
        id = internedCount
        interned[text] = id
    end
    optionSig[o] = id
    return id
end

function NP.GenericAuraSignature(P, o)
    local sig = optionsId(o)
    sig = sig * 3 + (P.detail >= 3 and 2 or (P.detail >= 2 and 1 or 0))
    sig = sig * 2 + (P.hostile and 1 or 0)
    sig = sig * 52 + (P.ccInst and (P.ccSize - 14) + 1 or 0)
    -- (the base size of the plate is not part of it: the spec above reads none; with rowWidth 0 the rows follow perRow, not the bar)
    local expiry = ns.Auras.ExpiryMode()
    return -(sig * 3 + (expiry == "top" and 2 or (expiry == "off" and 0 or 1)))
end

-- Whether the options give this plate something to show: a group of its reaction is on, or the crowd control icon of the design
-- needs the display.
function NP.AurasCanShow(P, o, plan)
    if o.legacy then
        return true -- the legacy design switches the instance off itself (Legacy.lua aurasWanted)
    end
    if P.hostile then
        return o.own or o.all or o.purge or o.steal or o.important or crowdInstance(plan) ~= nil
    end
    return o.dispel == true
end

Widgets.Register("auras", {
    title = L("Auren", "Auras"),
    minDetail = 2, -- the old code showed it from detail 2 on
    max = 1, -- the display is expensive (about 150 frames on an enemy plate): one per design
    defaults = { width = 120, height = 0, priority = 20, placement = { mode = "zone", zone = "above", gap = 0 },
        bounds = { stack = "y", visual = "y" } },
    schema = schema,
    capabilities = { "secretSafe" },
    events = { "UNIT_AURA" },
    -- the display follows the options of the instance (a stored design) or the settings of the plate (legacy); nil when it
    -- cannot be created
    Acquire = function(P, inst, env)
        -- what the plate had before: when the sync raises, the plate keeps the options of the plan it still shows
        local wasOn, wasOpts, wasInst, wasSize = P.aurasOn, P.auraOpts, P.ccInst, P.ccSize
        P.aurasOn = false
        P.auraOpts = inst.options
        P.ccInst = P.hostile and crowdInstance(env.plan) or nil
        P.ccSize = P.ccInst and NP.clamp(P.ccInst.width, 32, 14, 64) or nil
        if not P.auras then
            P.auras = C.guard("plates.auras", createAuras, P)
            P.auraSig = P.auras and NP.AuraSignature(P) or nil
        end
        local d = P.auras
        if not d then
            return nil
        end
        P.aurasOn = true
        local ok, err = pcall(NP.SyncAuras, P)
        if not ok then
            P.aurasOn, P.auraOpts, P.ccInst, P.ccSize = wasOn, wasOpts, wasInst, wasSize
            error(err, 0)
        end
        -- no group of the options applies to this plate (hostile groups on a friendly plate, the dispel group on a hostile one) and
        -- no crowd control icon wants the display: the part is off for this plate, it takes no room and no gap
        if not NP.AurasCanShow(P, inst.options, env.plan) then
            P.aurasOn = false
            d.frame:Hide()
            env.off[inst.id] = true
        end
        return d
    end,
    -- the rows take the height their display needs (both rows, the largest case)
    Measure = function(P, d, inst, env)
        if not P.aurasOn then
            return 0, 0
        end
        local _, rows = d:Size()
        return env.w, (rows or 0) + 3
    end,
    Apply = function(P, d, inst, rect, env)
        if not P.aurasOn then
            return
        end
        local _, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
        d:SetAnchor(P, relPoint, x, y)
        d.frame:Show()
    end,
    Release = function(P)
        P.aurasOn = false
        P.auraOpts, P.ccInst, P.ccSize = nil, nil, nil
        local d = P.auras
        if d then
            d.frame:Hide()
        end
    end,
})

-- The crowd control icon is a slot of the aura display: its place is part of the spec, so the display is restyled when it moved.
local function moveCrowd(P, point, relPoint, x, y)
    local cc = NP.CrowdPlace(P)
    if cc.point ~= point or cc.relPoint ~= relPoint or cc.x ~= x or cc.y ~= y then
        cc.point, cc.relPoint, cc.x, cc.y = point, relPoint, x, y
        if P.aurasOn then
            NP.SyncAuras(P, true)
        end
    end
end

Widgets.Register("crowdControl", {
    title = L("Kontrollverlust-Symbol", "Crowd control icon"),
    minDetail = 2, -- the old code showed it from detail 2 on
    max = 1,
    defaults = { width = 32, height = 32, priority = 0, placement = { mode = "zone", zone = "left", gap = 0, align = "center" },
        bounds = { stack = "y", visual = "xy" } },
    schema = {},
    capabilities = { "secretSafe" },
    events = { "UNIT_AURA" },
    -- hostile plates only (the aura display creates the icon only there): on any other plate the instance is off, it reserves no slot
    Acquire = function(P)
        if not P.hostile then
            return nil
        end
        return NP.CrowdPlace(P)
    end,
    Apply = function(P, cc, inst, rect, env)
        local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
        moveCrowd(P, point, relPoint, x, y)
    end,
    -- a plate that does not show the icon keeps the place the design gives it (the spec holds it)
    Park = function(P, cc, inst, rect, env)
        local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
        moveCrowd(P, point, relPoint, x, y)
    end,
    -- the icon is a slot of the aura display: it is gone with the rows
    Release = function() end,
})
