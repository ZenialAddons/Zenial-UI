local ADDON, ns = ...

local C, D, E, Auras = ns.C, ns.D, ns.E, ns.Auras

local type = type
local UnitExists = UnitExists

-- The reusable aura display (ARCHITECTURE: later packages build group frame indicators and nameplate auras on
-- it). One display shows the auras of one unit in one or more groups. Two paths run behind the same interface:
--   A "container": the client's CustomAuraContainerTemplate (Container.lua); the client does everything.
--   B "icons":     a pool of D.icon frames filled from C_UnitAuras.GetUnitAuras. While auras are restricted (in
--                  combat) the getters raise for addon code (P-03): the rows stay hidden and nothing is read.
-- Path A is taken whenever the client lets the addon create the container; path B is the fallback.

local Display = {}
Display.__index = Display
Auras.Display = Display

local READ = Auras.KEYS.READ
local A = Auras.Container
local EVENTS = { "UNIT_AURA" }
-- how many auras the client is asked for per group when the spec has lists (a blocked aura leaves no hole)
local LIST_ASK = 40
local seq = 0
-- Owner of the unit events of every display. Not the id of the auras module: displays are also made by the nameplates and the
-- group frames, and switching the module off (E.OffAll("auras")) must not cut their events.
local UNIT_OWNER = "auras.display"

-- Every display ever attached (weak): a setting that all displays share restyles them without their owners knowing.
local everyDisplay = setmetatable({}, { __mode = "k" })

local function restricted()
    local secrets = _G.C_Secrets
    if type(secrets) == "table" and type(secrets.ShouldAurasBeSecret) == "function" then
        local value = C.guard("auras.restricted", secrets.ShouldAurasBeSecret)
        if value ~= nil then
            return value == true
        end
    end
    return C.inCombat()
end

function Auras.IconsAvailable()
    return type(C_UnitAuras) == "table" and type(C_UnitAuras.GetUnitAuras) == "function"
end

-- The container is always preferred; spec.engine = "icons" (code, not a setting) forces the own icons.
local function wantsIcons(spec)
    return spec.engine == "icons"
end

-- Icon pool (path B and the preview) -------------------------------------------------------------------------------------------

local function newIcon(d, group, index)
    local icon = Auras.NewIcon(d.frame, group.size)
    Auras.StyleIcon(icon, d.spec, group.size)
    icon.zuiUnit = d.unit
    group.icons[index] = icon
    return icon
end

-- Hides every icon of the group from `n + 1` on and remembers that `n` are on.
local function trim(group, n)
    local icons = group.icons
    for i = n + 1, group.shown do
        icons[i].zuiOn = false
        Auras.ClearIcon(icons[i])
    end
    group.shown = n
end

local function clearAll(d)
    local groups = d.spec.groups
    for g = 1, #groups do
        trim(groups[g], 0)
        groups[g].n = 0
        groups[g].pn = 0
    end
    d.laid = false
end

local function relayout(d, field)
    Auras.Flow(d.spec, true, d.frame, field)
    d.laid = true
end

-- Path B update ------------------------------------------------------------------------------------------------------------------

-- Lists of the spec (spec.lists, built by Normalize; this path outside the restriction only). A spell id that is missing or
-- secret is never a hit: the aura shows as the native filter returned it, unhighlighted. false = hidden, 2 = highlighted.
local function listMark(lists, aura)
    local id = aura.spellId
    if type(id) ~= "number" or C.secret(id) then
        return true
    end
    if (lists.block and lists.block[id]) or (lists.allow and not lists.allow[id]) then
        return false
    end
    return lists.highlight and lists.highlight[id] and 2 or true
end

-- Drops the hidden auras from the result in place (no allocation); returns how many are left, at most `limit`.
local function keepListed(lists, auras, n, limit)
    local kept = 0
    for i = 1, n do
        if kept < limit and listMark(lists, auras[i]) then
            kept = kept + 1
            auras[kept] = auras[i]
        end
    end
    return kept
end

-- The border of a highlighted icon is the accent colour; the others keep what FillIcon gave them.
local function markListed(spec, icons, auras, n)
    for i = 1, n do
        if listMark(spec.lists, auras[i]) == 2 then
            icons[i].dispel:SetVertexColor(D.color("accent"))
            icons[i].dispel:SetAlpha(1)
        elseif not spec.dispelBorder then
            icons[i].dispel:SetAlpha(0)
        end
    end
end

local function fillGroups(d)
    local spec, unit = d.spec, d.unit
    local GetUnitAuras = C_UnitAuras.GetUnitAuras
    local groups = spec.groups
    local changed = false
    for g = 1, spec.ng do
        local group = groups[g]
        -- candidate filters (isStealable ...) exist only on the client's container; without them such a group would
        -- show everything its filter string lets through, so on this path it shows nothing
        local limit, n = group.candidate ~= nil and 0 or group.max, 0
        if limit > 0 then
            local lists = spec.lists
            local ask = lists and LIST_ASK or limit
            local auras
            if group.sortRule ~= nil then
                auras = GetUnitAuras(unit, group.filter, ask, group.sortRule, group.sortDir)
            else
                auras = GetUnitAuras(unit, group.filter, ask)
            end
            if auras then
                n = #auras
                if n > ask then
                    n = ask
                end
                if lists then
                    n = keepListed(lists, auras, n, limit)
                end
            end
            local icons = group.icons
            for i = 1, n do
                local icon = icons[i] or newIcon(d, group, i)
                Auras.FillIcon(icon, unit, auras[i], spec)
                if not icon.zuiOn then
                    icon.zuiOn = true
                    icon:Show()
                end
            end
            if lists and n > 0 then
                markListed(spec, icons, auras, n)
            end
        end
        trim(group, n)
        if group.n ~= n then
            group.n, changed = n, true
        end
    end
    if changed or not d.laid then
        relayout(d, "n")
    end
    return true
end

-- While auras are restricted the rows are hidden and the getters are not called (they raise for addon code, P-03). The
-- display is remembered (`waiting`) and refreshed once when the restriction ends: at PLAYER_REGEN_ENABLED or
-- ADDON_RESTRICTION_STATE_CHANGED, whichever finds the auras readable first (both in one frame are one update, Refresh
-- coalesces, also with the refresh the auras module runs for its own displays at these events). The group frames and the
-- nameplates have no refresh of their own at the end of a restriction: without this their rows would wait for the next UNIT_AURA.
-- A restriction outside combat (an encounter, a challenge mode) is waited for with a slow check, as the container does,
-- since its end may reach no event in time; in combat the end of combat is the event, nothing polls. A guard trip hides
-- everything and keeps it hidden until a refresh outside the restrictions succeeds; nothing stale is ever shown and no aura
-- is remembered between refreshes.
local sawRestriction = false
local waiting = setmetatable({}, { __mode = "k" })
local CHECK = "zui_aura_display_restricted"
local checking = false

local function afterRestriction()
    local pending = next(waiting) ~= nil
    local still = pending and restricted()
    local tick = still and not C.inCombat()
    if tick ~= checking then
        checking = tick
        if tick then
            E.Every(CHECK, 0.5, afterRestriction)
        else
            E.Cancel(CHECK)
        end
    end
    if not pending or still then
        return
    end
    for d in pairs(waiting) do
        waiting[d] = nil
        d:Refresh()
    end
end
E.On("PLAYER_REGEN_ENABLED", afterRestriction, UNIT_OWNER)
E.On("ADDON_RESTRICTION_STATE_CHANGED", afterRestriction, UNIT_OWNER)

local function updateIcons(d)
    if not UnitExists(d.unit) then
        clearAll(d)
        return
    end
    if restricted() then
        sawRestriction = true
        clearAll(d)
        waiting[d] = true
        if not checking and not C.inCombat() then
            afterRestriction()
        end
        return
    end
    if sawRestriction then
        -- a restriction has ended: the reader gets another chance
        sawRestriction = false
        C.ResetGuard(READ)
    end
    if C.guard(READ, fillGroups, d) == true then
        d.tripped = false
    else
        d.tripped = true
        clearAll(d)
    end
end

-- Interface ----------------------------------------------------------------------------------------------------------------------

local function applyAnchor(d)
    local a = d.anchor
    if a and a.rel then
        d.frame:ClearAllPoints()
        local corner = Auras.Corner(d.spec.growth)
        if a.vertical then
            -- the row names the side that touches its anchor: the horizontal part still follows the growth
            corner = a.vertical .. (string.find(corner, "LEFT", 1, true) and "LEFT" or "RIGHT")
        end
        d.frame:SetPoint(corner, a.rel, a.point, a.x, a.y)
    end
end

local function applySize(d)
    local w, h = Auras.Flow(d.spec, false, nil, "max")
    d.frame:SetSize(w, h)
    d.width, d.height = w, h
end

local function onUnitAura(frame)
    Display.Refresh(frame.zuiDisplay)
end

-- Creates a display. `parent` is any frame; `spec` as described in Normalize (filter or groups, max, size,
-- spacing, perRow, growth, showDuration, showTime, showStacks, dispelBorder, tooltips, cancelable, sort, kind).
-- spec.level (optional): the frame level of the display above `parent`, for icons that lie on bars of the parent.
-- Position `display.frame` through display:SetAnchor, or anchor it yourself.
function Auras.Attach(parent, unit, spec)
    seq = seq + 1
    local d = setmetatable({ id = "d" .. seq, key = "zui_aura_" .. seq, unit = unit, raw = spec, parent = parent }, Display)
    everyDisplay[d] = true
    d.spec = Auras.Normalize(spec)
    d.frame = CreateFrame("Frame", nil, parent)
    d.frame.zuiDisplay = d
    if type(spec) == "table" and spec.level then
        -- before the container is made: its buttons take their level from this frame
        d.frame:SetFrameLevel(parent:GetFrameLevel() + spec.level)
    end
    d.runner = function()
        if not d.released and not d.suspended then
            Display.Update(d)
        end
    end
    d.engine = "none"
    if not wantsIcons(d.spec) and A.Create(d) then
        d.engine = "container"
    elseif Auras.IconsAvailable() then
        d.engine = "icons"
        E.UnitEvents(d.frame, UNIT_OWNER, unit, EVENTS, onUnitAura)
    end
    applySize(d)
    return d
end

function Display:GetEngine()
    return self.engine
end

function Display:Size()
    return self.width, self.height
end

-- Anchors the display at the corner its growth direction starts from. Remembered, so a growth change keeps it. `vertical`
-- ("TOP" | "BOTTOM") names the side of the display that touches the anchor instead of the one the growth gives.
function Display:SetAnchor(relativeTo, relativePoint, x, y, vertical)
    local a = self.anchor
    if not a then
        a = {}
        self.anchor = a
    end
    a.rel, a.point, a.x, a.y, a.vertical = relativeTo, relativePoint, x or 0, y or 0, vertical
    applyAnchor(self)
end

-- Immediate update. The coalesced entry point is Refresh.
function Display:Update()
    if self.released or self.preview or self.suspended then
        return
    end
    if self.engine == "container" then
        A.Refresh(self)
    elseif self.engine == "icons" then
        updateIcons(self)
    end
end

-- Coalesced: any number of requests in one frame run one update.
function Display:Refresh()
    if not self.released and not self.suspended then
        E.NextFrame(self.key, self.runner)
    end
end

-- Points the display at `unit`: the container follows it, the icon path listens to the unit's events.
local function bind(d, unit)
    d.unit = unit
    if d.engine == "container" then
        A.SetUnit(d, unit)
        return
    end
    clearAll(d)
    if d.engine == "icons" then
        E.UnitEvents(d.frame, UNIT_OWNER, unit, EVENTS, onUnitAura)
        local groups = d.spec.groups
        for g = 1, #groups do
            local icons = groups[g].icons
            for i = 1, #icons do
                icons[i].zuiUnit = unit
            end
        end
    end
    d:Update()
end

-- While suspended the new unit is only remembered; Resume binds it.
function Display:SetUnit(unit)
    if self.released or type(unit) ~= "string" or unit == self.unit then
        return
    end
    if self.suspended then
        self.unit = unit
        return
    end
    bind(self, unit)
end

-- Stops the display: no unit events (icons) or no client updates (container), nothing shown, no work. Resume starts it
-- again. A display can be suspended and resumed any number of times.
function Display:Suspend()
    if self.released or self.suspended then
        return
    end
    self.suspended = true
    if self.engine == "icons" then
        E.ReleaseUnitFrame(self.frame)
    elseif self.engine == "container" then
        A.Suspend(self)
    end
    clearAll(self)
    self.frame:Hide()
end

-- Resumes a suspended display, on `unit` (default: the unit it had) and refreshed at once.
function Display:Resume(unit)
    if self.released or not self.suspended then
        return
    end
    self.suspended = false
    if type(unit) ~= "string" then
        unit = self.unit
    end
    self.frame:Show()
    if self.engine == "container" then
        A.Resume(self)
    end
    bind(self, unit)
    local list = self.preview
    if list then
        if self.engine == "container" then
            A.SetShown(self, false)
        end
        self:SetPreview(list)
    end
end

-- Applies a new spec (nil: the same spec again, for a changed performance profile or theme).
function Display:Restyle(spec)
    if self.released then
        return
    end
    if spec ~= nil then
        self.raw = spec
    end
    Auras.Normalize(self.raw, self.spec)
    local groups, ng = self.spec.groups, self.spec.ng
    for g = 1, #groups do
        local group, icons = groups[g], groups[g].icons
        if g > ng then
            trim(group, 0)
            group.n = 0
        end
        for i = 1, #icons do
            Auras.StyleIcon(icons[i], self.spec, group.size)
        end
        if group.shown > group.max then
            trim(group, group.max)
        end
    end
    self.laid = false
    applySize(self)
    applyAnchor(self)
    if self.preview then
        self:SetPreview(self.preview)
        return
    end
    if self.engine == "container" then
        A.Restyle(self)
    else
        self:Update()
    end
end

-- Preview (plain data, no client aura API) ---------------------------------------------------------------------------------

local function previewGroup(spec, item)
    local groups, first, own = spec.groups, nil, nil
    for g = 1, spec.ng do
        local group = groups[g]
        if not group.emphasis then
            if group.own then
                own = own or group
            else
                first = first or group
            end
        end
    end
    if item.own and own then
        return own
    end
    return first or own
end

local function renderPreview(d, list)
    local spec = d.spec
    local groups = spec.groups
    for g = 1, #groups do
        groups[g].pn = 0
    end
    for i = 1, #list do
        local item = list[i]
        local group = type(item) == "table" and previewGroup(spec, item)
        if group and group.pn < group.max then
            local index = group.pn + 1
            local icon = group.icons[index] or newIcon(d, group, index)
            Auras.FillPreview(icon, item, spec)
            icon.zuiOn = true
            group.pn = index
        end
    end
    for g = 1, #groups do
        local group = groups[g]
        trim(group, group.pn)
        group.shown = group.pn
    end
    relayout(d, "pn")
end

-- Shows `list` (items { icon, duration, count, dispel, harmful, own }) instead of the real auras; nil ends it.
-- Out of combat only, like every preview.
function Display:SetPreview(list)
    if self.released then
        return
    end
    if list == nil then
        if not self.preview then
            return
        end
        self.preview = nil
        local groups = self.spec.groups
        for g = 1, #groups do
            trim(groups[g], 0)
            groups[g].n, groups[g].pn = 0, 0
            local icons = groups[g].icons
            for i = 1, #icons do
                Auras.EndPreview(icons[i], self.spec)
            end
        end
        self.laid = false
        if self.engine == "container" then
            A.SetShown(self, true)
        else
            self:Update()
        end
        return
    end
    if C.inCombat() then
        return
    end
    if not self.preview and self.engine == "container" then
        A.SetShown(self, false)
    elseif not self.preview then
        clearAll(self)
    end
    self.preview = list
    renderPreview(self, list)
end

-- Applies the shared settings (the expiry display) again to every display. The containers are reconfigured out of
-- combat only (Container.Restyle).
function Auras.RestyleAll()
    for d in pairs(everyDisplay) do
        if not d.released then
            d:Restyle()
        end
    end
end

function Display:Release()
    if self.released then
        return
    end
    self.released = true
    E.ReleaseUnitFrame(self.frame)
    clearAll(self)
    if self.engine == "container" then
        A.Release(self)
    end
    self.frame:Hide()
end
