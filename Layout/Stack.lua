local ADDON, ns = ...

local E, DB = ns.E, ns.DB
local Layout = ns.Layout

-- Smart layout: minimap, quest tracker and damage meter as one column. The column only replaces the place of its
-- members while it is on, and with matchWidth the scale of the minimap and the tracker (they are as wide as the column);
-- the size and scale the layout stores stay what they are and nothing is stored in a layout. The damage meter is as wide
-- as the column through its own fit (Modules/Skins/DamageMeter.lua asks Stack.WidthOf); its holder then has that width,
-- so that the right edges line up.
local Stack = {}
ns.Stack = Stack

DB.RegisterDefaults("smart", {
    enabled = false,
    side = "right", -- "right" | "free"; any other stored value counts as "right"
    density = "standard", -- "compact" | "standard" | "custom"
    width = 260, -- column width with density "custom" (200 to 340)
    gap = 4, -- used with density "custom"
    matchWidth = true, -- minimap and tracker take the column width
    opacity = 100, -- opacity of the panels in percent
    members = { minimap = true, tracker = true, damagemeter = true },
})
-- `*` is exactly one segment, so the members need a pattern of their own
DB.Adjust.Deny("smart.*")
DB.Adjust.Deny("smart.members.*")

Stack.ORDER = { "minimap", "tracker", "damagemeter" }
local ORDER = Stack.ORDER
local IN_ORDER = {}
for i = 1, #ORDER do
    IN_ORDER[ORDER[i]] = true
end

local GAPS = { compact = 2, standard = 4 }
local WIDTHS = { compact = 220, standard = 260 }
local MIN_WIDTH, MAX_WIDTH = 200, 340
-- the members whose scale the column sets (the damage meter's width comes from its own fit)
local SIZED = { minimap = true, tracker = true }
local KEY_REFRESH = "zui_stack"

local plan = { states = {}, shift = 0, fallback = "none" }
local pool = {} -- id -> state table, reused
local list, peers = {}, {}
local computing = false -- Layout.Rect asks for the state of an item while the plan is being made

function Stack.Cfg()
    return DB.profile and DB.profile.smart
end

function Stack.Enabled()
    local cfg = Stack.Cfg()
    return type(cfg) == "table" and cfg.enabled == true
end

function Stack.Gap()
    local cfg = Stack.Cfg()
    if cfg and cfg.density == "custom" and type(cfg.gap) == "number" then
        return cfg.gap
    end
    return GAPS[cfg and cfg.density] or GAPS.standard
end

-- The width of the column.
function Stack.Width()
    local cfg = Stack.Cfg()
    if cfg and cfg.density == "custom" and type(cfg.width) == "number" then
        return math.max(MIN_WIDTH, math.min(MAX_WIDTH, cfg.width))
    end
    return WIDTHS[cfg and cfg.density] or WIDTHS.standard
end

function Stack.MatchWidth()
    local cfg = Stack.Cfg()
    return type(cfg) == "table" and cfg.matchWidth == true
end

-- True while the column is on and `id` is chosen for it (setting, layout item, not hidden in the layout), whether or not
-- the element is there right now.
function Stack.Chosen(id)
    if not IN_ORDER[id] or not Stack.Enabled() then
        return false
    end
    local members = Stack.Cfg().members
    return type(members) == "table" and members[id] == true and Layout.Item(id) ~= nil and not Layout.IsHidden(id)
end

function Stack.IsMember(id)
    if not Stack.Chosen(id) then
        return false
    end
    local _, _, present = Layout.Extent(id)
    return present ~= false
end

-- The width the column gives the damage meter, or nil: the meter is chosen and matchWidth is on. Deliberately independent
-- of whether the meter is there and of its place in the column (also the first member of a "free" column), so the width
-- never flips with the visibility of the meter or of the quest tracker.
function Stack.WidthOf(id)
    if id == "damagemeter" and Stack.Chosen(id) and Stack.MatchWidth() then
        return Stack.Width()
    end
    return nil
end

local function wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

local function collect()
    wipe(list)
    for i = 1, #ORDER do
        if Stack.IsMember(ORDER[i]) then
            list[#list + 1] = ORDER[i]
        end
    end
    return list
end

-- Fills the reused state of `id` with the size and scale the layout gives it (with matchWidth the scale of a sized member
-- is the one that makes it as wide as the column); returns the state and the height it occupies on the screen (the
-- measured height when the element reported one, times the scale).
local function fill(id, env)
    local state = pool[id]
    if not state then
        state = {}
        pool[id] = state
    end
    local point, anchor, x, y, w, h, scale = Layout.Get(id)
    local _
    local item = Layout.Item(id)
    _, _, _, _, _, _, state.w, state.h, state.scale = Layout.Resolve(item, point, anchor, x, y, w, h, scale, env)
    if SIZED[id] and item.scalable and state.w > 0 and Stack.MatchWidth() then
        state.scale = math.max(0.5, math.min(2, Stack.Width() / state.w))
    end
    local _, extentH = Layout.Extent(id)
    return state, (extentH or state.h) * state.scale
end

local function build(env, ov)
    wipe(plan.states)
    plan.shift, plan.fallback = 0, "none"
    if not Stack.Enabled() then
        return
    end
    local ids, gap = collect(), Stack.Gap()
    if Stack.Cfg().side == "free" then
        local first = ids[1]
        if not first then
            return
        end
        local l, b, ew, eh, _, _, _, _, scale = Layout.Rect(first, env, ov, true)
        local right = l + ew / 2 > env.W / 2
        local _, extentH = Layout.Extent(first)
        local top = extentH and (b + eh - extentH * scale) or b -- the others hang below what the first one occupies
        for i = 2, #ids do
            local state, occupied = fill(ids[i], env)
            state.anchor = "screen"
            state.point = right and "TOPRIGHT" or "TOPLEFT"
            state.x = right and (l + ew - env.W) or l
            state.y = top - gap - env.H
            top = top - gap - occupied
            plan.states[ids[i]] = state
        end
        return
    end
    local drop = 0
    for i = 1, #ids do
        local state, occupied = fill(ids[i], env)
        state.anchor, state.point, state.x, state.y = "screen", "TOPRIGHT", 0, -drop
        drop = drop + occupied + gap
        plan.states[ids[i]] = state
    end
end

-- { states = { [id] = { point, anchor, x, y, w, h, scale } }, shift, fallback }; the table is reused. A member
-- without a state stays where the layout puts it.
function Stack.Plan(env, ov)
    computing = true
    local ok, err = pcall(build, env or Layout.Env(), ov)
    computing = false
    if not ok then
        error(err, 0)
    end
    return plan
end

-- The state the column gives item `id`, or nil: not a member, switched off, the first member of a free column, or a
-- plan being made right now.
function Stack.StateOf(id, env, ov)
    if computing or not IN_ORDER[id] or not Stack.Enabled() then
        return nil
    end
    return Stack.Plan(env, ov).states[id]
end

-- True while the column sets the scale of item `id`: a sized member (minimap, tracker) with matchWidth that has a state of
-- the column (not the first member of a free column).
function Stack.Sizes(id)
    if not SIZED[id] or not Stack.IsMember(id) or not Stack.MatchWidth() then
        return false
    end
    local item = Layout.Item(id)
    if not item or not item.scalable then
        return false
    end
    return not (Stack.Cfg().side == "free" and collect()[1] == id)
end

-- The members of the column other than `id` (a reused table). Also for an element that just left the column (hidden,
-- gone): the others close up. Empty for an id the column never takes.
function Stack.Peers(id)
    wipe(peers)
    if IN_ORDER[id] and Stack.Enabled() then
        local ids = collect()
        for i = 1, #ids do
            if ids[i] ~= id then
                peers[#peers + 1] = ids[i]
            end
        end
    end
    return peers
end

local function applyAll()
    Layout.ApplyItems(ORDER)
end

-- Triggers of the same frame make one pass; in combat it waits for the end of it.
function Stack.Refresh()
    E.NextFrame(KEY_REFRESH, function()
        E.AfterCombat(KEY_REFRESH, applyAll)
    end)
end

function Stack.Detach(id)
    if IN_ORDER[id] then
        return DB.Set("smart.members." .. id, false)
    end
    return false
end

function Stack.Adopt(id)
    if IN_ORDER[id] then
        return DB.Set("smart.members." .. id, true)
    end
    return false
end

E.On("ZUI_SETTING_CHANGED", function(_, path)
    if path == "smart" or string.sub(path or "", 1, 6) == "smart." then
        Stack.Refresh()
    end
end, "stack")
