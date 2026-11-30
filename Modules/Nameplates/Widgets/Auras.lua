local ADDON, ns = ...

local C, NP = ns.C, ns.NP

local L = ns.L
local Widgets = NP.Widgets
local concat, floor, min, max = table.concat, math.floor, math.min, math.max
local tostring, type = tostring, type

-- The aura display of a plate (one `auras` instance, one `crowdControl` instance per design) and the crowd control icon, which
-- is a slot of that display. A design gives the instance typed options and the spec is built from them (GenericAuraSpec below). The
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

-- What a design chooses: which groups show (`debuffs` off / own / all, and the switches purge, steal, important; dispel is what
-- the group can dispel on a friendly unit) and one look for every shown group: size, how many icons, the time, the sort order.
-- `all` includes the debuffs of the player, so one choice replaces two switches.
local schema = {
    debuffs = { type = "string", default = "own", values = { "off", "own", "all" } },
    important = { type = "boolean", default = true },
    purge = { type = "boolean", default = true },
    steal = { type = "boolean", default = true },
    dispel = { type = "boolean", default = true },
    size = { type = "number", default = 18, min = 10, max = 40 },
    ownSize = { type = "number", default = 22, min = 10, max = 48 }, -- the player's own debuffs, larger as on the target frame
    max = { type = "number", default = 4, min = 1, max = 6 },
    showTime = { type = "boolean", default = true },
    showStacks = { type = "boolean", default = false },
    sort = { type = "string", default = "default", values = { "default", "timeShort", "timeLong", "name" } },
    spacing = { type = "number", default = 2, min = 0, max = 32 },
    perRow = { type = "number", default = 8, min = 1, max = 40 },
    rowWidth = { type = "number", default = 120, min = 0, max = 400 }, -- 0 = no single row (perRow decides)
    growth = { type = "string", default = "RIGHT_UP", values = { "RIGHT_DOWN", "LEFT_DOWN", "RIGHT_UP", "LEFT_UP" } },
    allow = { type = "list" },
    block = { type = "list" },
    highlight = { type = "list" },
}

-- The sort choices as the module's sort and direction.
local SORTS = {
    default = { "Default", "Normal" },
    timeShort = { "Expiration", "Normal" },
    timeLong = { "Expiration", "Reverse" },
    name = { "Name", "Normal" },
}

-- The keys earlier versions stored (a group each of own, all, purge, steal, important, dispel, and the two switches own and all):
-- a stored design keeps them, they are ignored.
local RETIRED = { "own", "all" }
for _, group in ipairs({ "own", "all", "purge", "steal", "important", "dispel" }) do
    for _, suffix in ipairs({ "Max", "Size", "Sort", "SortDirection", "ShowTime" }) do
        RETIRED[#RETIRED + 1] = group .. suffix
    end
end

-- The option names in a fixed order (the signature is built from them once per option table).
local KEYS = {}
for key in pairs(schema) do
    KEYS[#KEYS + 1] = key
end
table.sort(KEYS)

-- Generic spec ----------------------------------------------------------------------------------------------------------------

-- The plate's crowd control instance of the design (the icon is a slot of this display), nil when the design has none or
-- the part is switched off or invisible.
local function crowdInstance(plan)
    local widgets = plan and plan.widgets
    for i = 1, widgets and #widgets or 0 do
        if widgets[i].kind == "crowdControl" and widgets[i].enabled and widgets[i].visible then
            return widgets[i]
        end
    end
    return nil
end

-- `def.showTime`: nil = the display's setting, false = no time (container path).
local function timeOf(o)
    if o.showTime then
        return nil
    end
    return false
end

local function add(groups, def)
    groups[#groups + 1] = def
    return def
end

-- The spec of the display from the options of the instance (filters, candidates and borders: see the aura display spec in
-- Frame.lua); `max` is capped at 4, at the performance level "Visual" at 6 (the module caps it again by the performance profile).
function NP.GenericAuraSpec(P, o)
    local detail = P.detail or ns.Perf.k.plateDetail
    local cap = detail >= 3 and 6 or 4
    local size = o.size
    local groups = {}
    local sort, direction = SORTS[o.sort][1], SORTS[o.sort][2]
    local time = timeOf(o)
    local count = min(o.max, cap)
    if P.hostile then
        local crowd = P.ccInst ~= nil
        local tail = crowd and "|!CROWD_CONTROL" or ""
        local ownSize = o.ownSize
        -- the own debuffs first with their own size (as on the target frame); "all" adds the others behind them in the same row
        if o.debuffs ~= "off" then
            add(groups, { key = "own", filter = "HARMFUL|PLAYER" .. tail, max = count, size = ownSize,
                own = true, order = 1, forceNew = false, sort = sort, sortDirection = direction, showTime = time })
        end
        if o.debuffs == "all" then
            -- "!PLAYER" also takes the debuffs whose source cannot be told (a map with addon restrictions): nothing is lost
            add(groups, { key = "other", filter = "HARMFUL|!PLAYER" .. tail, max = count, size = size,
                order = 1.5, forceNew = false, sort = sort, sortDirection = direction, showTime = time })
        elseif o.debuffs == "own" then
            -- room in the row, counted at the normal size: the larger own icons may take a second row (the owner's choice: with
            -- an unreadable source, on maps with addon restrictions, this group holds the own debuffs and keeps up to two)
            local width = o.rowWidth > 0 and o.rowWidth or o.perRow * (size + o.spacing)
            local perLine = floor((width + 2) / (size + 2))
            add(groups, { key = "ownx", filter = "HARMFUL|INCLUDE_NAME_PLATE_ONLY|!PLAYER" .. tail,
                candidate = { nameplateShowPersonal = true }, max = max(1, min(NP.AURA_LIMITS.fallback, perLine - count)),
                size = ownSize, order = 1.5, forceNew = false, sort = sort, sortDirection = direction, showTime = time })
        end
        local newRow = true -- the first buff group starts the upper row
        if o.purge then
            add(groups, { key = "purge", filter = "HELPFUL|RAID_PLAYER_DISPELLABLE", max = count, size = size,
                border = "helpful", order = 2, forceNew = newRow, sort = sort, sortDirection = direction, showTime = time })
            newRow = false
        end
        if o.steal then
            add(groups, { key = "steal", filter = "HELPFUL|!RAID_PLAYER_DISPELLABLE" .. (o.important and "|!IMPORTANT" or ""),
                candidate = { isStealable = true }, max = count, size = size, border = "steal", order = 3,
                forceNew = newRow, sort = sort, sortDirection = direction, showTime = time })
            newRow = false
        end
        if o.important then
            add(groups, { key = "important", filter = "HELPFUL|IMPORTANT" .. (o.purge and "|!RAID_PLAYER_DISPELLABLE" or ""),
                max = count, size = size, order = 4, forceNew = newRow, sort = sort, sortDirection = direction, showTime = time })
        end
        if crowd then
            add(groups, { key = "cc", slot = true, filter = "HARMFUL|CROWD_CONTROL", size = P.ccSize, showTime = true,
                place = NP.CrowdPlace(P) })
        end
    elseif o.dispel then
        add(groups, { key = "dispel", filter = "HARMFUL|RAID_PLAYER_DISPELLABLE", max = count, size = size,
            border = "harmful", order = 1, forceNew = false, sort = sort, sortDirection = direction, showTime = time })
    end
    -- the time is drawn when a group shows (the crowd control icon alone does not count)
    local anyTime = o.showTime and #groups > (P.hostile and P.ccInst and 1 or 0)
    local lists
    if #o.allow > 0 or #o.block > 0 or #o.highlight > 0 then
        lists = { allow = o.allow, block = o.block, highlight = o.highlight }
    end
    return { groups = groups, size = size, spacing = o.spacing, perRow = o.perRow, rowWidth = o.rowWidth > 0 and o.rowWidth or nil,
        growth = o.growth, kind = "group", showTime = detail >= 3 and anyTime, showStacks = o.showStacks,
        dispelBorder = false, tooltips = false, cancelable = false, lists = lists }
end

-- Signature of the generic spec: the options of an instance never change (a design is compiled once), so their text is built
-- once per option table and turned into a small number once per distinct text (equal options of two designs give the same
-- number); the plate's own facts are mixed in as numbers.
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
    if P.hostile then
        return o.debuffs ~= "off" or o.purge or o.steal or o.important or crowdInstance(plan) ~= nil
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
    retired = RETIRED,
    capabilities = { "secretSafe" },
    events = { "UNIT_AURA" },
    -- the display follows the options of the instance; nil when it cannot be created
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
