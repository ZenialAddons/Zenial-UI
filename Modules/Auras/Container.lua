local ADDON, ns = ...

local C, D, Auras, Pixel = ns.C, ns.D, ns.Auras, ns.Pixel

local px = Pixel.px
local pairs, type = pairs, type

-- Path A: the client's CustomAuraContainerTemplate (Blizzard_AuraContainer/Blizzard_CustomAuraContainer.lua).
-- The client filters, sorts and lays out the auras itself and updates its own frames, also in combat, so
-- nothing about an aura passes through addon code. What the addon controls is configuration: the filter
-- strings, sort rules, maxima and layout options of its groups, and the look of every aura button, which it
-- builds in an initializeFrame callback (icon texture, border, cooldown, count and time text, dispel border).
-- All of this is verified against Blizzard's source but has never run in the client (probe P-04), so every call
-- is guarded and a failure sends the display to the icon path.

local A = {}
Auras.Container = A

local KEY, STYLE, UPDATE = "auras.container", "auras.container.style", "auras.container.update"

-- Access restriction (Blizzard_AuraContainerFrameProviders.lua:56-86, Blizzard_AuraContainerShared.lua:105-108): the client
-- creates a button (a batch of ten at AddAuraGroup, then another batch whenever a group runs out of buttons), calls the
-- initializeFrame callback through securecallfunction and only AFTER that flags the button, and with it its regions, as
-- DenyTaintedAccessWhenAurasAreSecret. From then on every call of addon code on the button or one of its regions raises
-- "Attempt to access forbidden object" for as long as auras are secret: in combat, but also out of combat in an
-- encounter or a challenge mode. Owner's game test: font strings of aura buttons refused SetFont, and three refusals
-- switched the style of every button off for the session.
--   * The callback is the one moment a button can be built whatever the state: it builds everything, step by step, and a
--     step that raises leaves the rest for later (a plain but complete icon comes first: icon, then the stack count and the
--     time, then the clock, then the borders).
--   * After that nothing touches a button while auras are secret. A restyle, a new setting or the theme only marks it;
--     the work is done when the restriction ends (ADDON_RESTRICTION_STATE_CHANGED, PLAYER_REGEN_ENABLED and a slow check
--     in between), including buttons the callback could not finish.
--   * A refused call concerns one button: it is logged (three times per key) and the button stays dirty, but no guard key
--     ever breaks.

-- Auras are secret now (ADDON_RESTRICTION_STATE_CHANGED covers encounters and challenge modes, not only combat).
function Auras.Restricted()
    local secrets = _G.C_Secrets
    if type(secrets) == "table" and type(secrets.ShouldAurasBeSecret) == "function" then
        local value = C.guard("auras.restricted", secrets.ShouldAurasBeSecret)
        if value ~= nil then
            return value == true
        end
    end
    return C.inCombat()
end

local logged = {}

-- Runs fn; an error is logged (at most three times per key) and answers nil. Never a breaker: it is one object that refused.
local function try(key, fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then
        return result
    end
    logged[key] = (logged[key] or 0) + 1
    if logged[key] <= 3 then
        C.LogFailure(key, result)
    end
    return nil
end

-- A font string of an aura button, set up once and never put in the font registry: a theme or scale change in combat
-- would restyle it through the registry and be refused (D.font registers; the entry goes again).
local function newText(parent, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    pcall(fs.SetFontObject, fs, "GameFontHighlightSmall")
    D.font(fs, "number", "small", "theme")
    if D._fonts then
        D._fonts[fs] = nil
    end
    fs:SetTextColor(D.color("text"))
    fs:SetJustifyH(justify)
    return fs
end

local function setFont(fs, size)
    D.font(fs, "number", size, "theme")
    if D._fonts then
        D._fonts[fs] = nil
    end
end

-- Shared with the tracked boosts of the alert row (Cooldowns/Tracked.lua), which style their buttons the same way.
Auras.ContainerText, Auras.ContainerFont = newText, setFont

local function flowDirection(name, fallback)
    local util = _G.AnchorUtil
    local enum = type(util) == "table" and util.FlowDirection
    if type(enum) == "table" and enum[name] ~= nil then
        return enum[name]
    end
    return fallback
end

local function enchantSlots()
    local enum = _G.AuraContainerItemEnchantmentSlot
    if type(enum) ~= "table" then
        return {}
    end
    return { enum.MainHand, enum.OffHand, enum.Ranged }
end

-- The normalized group or slot of a key (nil for the item enchantments).
local function groupDef(d, key)
    local spec = d.spec
    for g = 1, spec.ng do
        if spec.groups[g].key == key then
            return spec.groups[g]
        end
    end
    for s = 1, spec.nslots or 0 do
        if spec.slots[s].key == key then
            return spec.slots[s]
        end
    end
end

local function groupSize(d, key)
    local def = groupDef(d, key)
    return def and def.size or d.spec.size
end

-- Shows the remaining time as text: the group's own say when it has one, else the display's.
local function groupTime(d, def)
    if def and def.showTime ~= nil then
        return def.showTime
    end
    return d.spec.showTime
end

-- Button ---------------------------------------------------------------------------------------------------------------

local LINES = { "top", "bottom", "left", "right" }

-- border: nil = the display's harmful-only dispel border; "helpful" = also on helpful auras (removable buffs);
-- "steal" = only on helpful auras the player can steal (stealableFilter of the dispel type texture).
local function dispelOptions(border)
    local styles = type(Enum) == "table" and Enum.CustomAuraButtonDispelTypeTextureStyle
    local asset = { asset = D.tex.Flat }
    local assets = { None = asset, Magic = asset, Curse = asset, Disease = asset, Poison = asset, Bleed = asset }
    local options = {
        showAlways = false, showWhenHarmful = true, showWhenHelpful = false, showWithoutDispelType = false,
        style = styles and styles.CustomAsset or 4,
        customDispelAssetMap = assets,
        customDispelColorMap = Auras.DispelColorMap(),
    }
    if border == "helpful" or border == "steal" then
        options.showWhenHarmful, options.showWhenHelpful = false, true
        options.showWithoutDispelType = true
    end
    if border == "steal" then
        local enum = type(Enum) == "table" and Enum.CustomAuraButtonDispelTypeStealableFilter
        options.stealableFilter = type(enum) == "table" and enum.Stealable or 0
    end
    return options
end

-- The button is the whole cell: the icon square at its top left, the strip for the time text below it when the time
-- sits below the icon (cell height = size + pad). Everything is anchored to the top left corner with explicit sizes,
-- so the artwork keeps its place however tall the cell is.
local function layoutButton(d, parts, size, def)
    local spec = d.spec
    local slot = parts.slot
    local showTime = groupTime(d, def)
    local timeBelow = spec.timeBelow and not slot
    local pad = timeBelow and Auras.TimePad(size) or 0
    local t = px(1)
    local btn = parts.btn
    btn:SetSize(size, size + pad)
    parts.tex:ClearAllPoints()
    parts.tex:SetPoint("TOPLEFT", btn, "TOPLEFT", t, -t)
    parts.tex:SetSize(size - 2 * t, size - 2 * t)
    local lines = parts.lines
    lines.top:ClearAllPoints()
    lines.top:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    lines.top:SetSize(size, t)
    lines.bottom:ClearAllPoints()
    lines.bottom:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, -(size - t))
    lines.bottom:SetSize(size, t)
    lines.left:ClearAllPoints()
    lines.left:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    lines.left:SetSize(t, size)
    lines.right:ClearAllPoints()
    lines.right:SetPoint("TOPLEFT", btn, "TOPLEFT", size - t, 0)
    lines.right:SetSize(t, size)
    parts.ring:ClearAllPoints()
    parts.ring:SetPoint("TOPLEFT", btn, "TOPLEFT", -t, t)
    parts.ring:SetSize(size + 2 * t, size + 2 * t)
    parts.cd:ClearAllPoints()
    parts.cd:SetAllPoints(parts.tex)
    parts.bar:ClearAllPoints()
    parts.bar:SetAllPoints(parts.tex)
    if slot and def and def.place then
        -- a slot is not part of the flow: the button sits where the display's owner says, relative to its parent
        local place = def.place
        btn:ClearAllPoints()
        btn:SetPoint(place.point, d.parent, place.relPoint, place.x, place.y)
    end
    local font = Auras.TimeFont(size)
    setFont(parts.time, font)
    setFont(parts.count, font)
    -- time: centred below the icon or inside at its bottom edge; count: bottom right, top right when the time is inside
    local inside = showTime and not timeBelow
    parts.time:ClearAllPoints()
    if timeBelow then
        parts.time:SetPoint("TOP", btn, "TOPLEFT", size / 2, -(size + px(1)))
    else
        parts.time:SetPoint("BOTTOM", btn, "TOPLEFT", size / 2, -(size - px(2)))
    end
    parts.count:ClearAllPoints()
    if inside then
        parts.count:SetPoint("TOPRIGHT", btn, "TOPLEFT", size - px(2), -px(2))
    else
        parts.count:SetPoint("BOTTOMRIGHT", btn, "TOPLEFT", size - px(2), -(size - px(2)))
    end
end

-- Applies the settings and the theme to one button. Idempotent: it runs for every new button and again for
-- every existing one when a setting or the theme changes.
local function styleButton(d, parts)
    local spec, btn = d.spec, parts.btn
    local def = groupDef(d, parts.key)
    layoutButton(d, parts, groupSize(d, parts.key), def)
    local r, g, b = D.color("line")
    local a = D.surfaceAlpha(ns.Theme.borderAlpha)
    for i = 1, #LINES do
        parts.lines[LINES[i]]:SetColorTexture(r, g, b, a)
    end
    -- Expiry display: the clock is the button's cooldown, "top" a status bar the client drives with the aura's
    -- duration. Only one of them is registered, so the other widget stays hidden and idle.
    local expiry = spec.expiry
    if expiry == "clock" then
        btn:ClearDurationBar()
        parts.bar:Hide()
        Auras.StyleCooldown(parts.cd)
        parts.cd:Show()
        btn:SetDurationCooldown(parts.cd)
    elseif expiry == "top" then
        btn:ClearDurationCooldown()
        parts.cd:Hide()
        parts.bar:Show()
        btn:SetDurationBar(parts.bar, Auras.ExpiryBarOptions())
    else
        btn:ClearDurationCooldown()
        btn:ClearDurationBar()
        parts.cd:Hide()
        parts.bar:Hide()
    end
    if spec.showStacks then
        btn:SetApplicationCount(parts.count, {})
    else
        btn:ClearApplicationCount()
        parts.count:SetText("")
    end
    if groupTime(d, def) then
        -- the expiry warning (Warn.lua) adds a colour curve on the remaining duration to the same call
        Auras.Warn.SetDurationText(btn, parts.time, Auras.TimeTextOptions(), parts)
    else
        btn:ClearDurationText()
        parts.time:SetText("")
    end
    btn:ClearDispelTypeTextures()
    local border = def and def.border
    if border or spec.dispelBorder then
        parts.ring:SetAlpha(1)
        btn:AddDispelTypeTexture(parts.ring, dispelOptions(border))
    else
        parts.ring:SetAlpha(0)
    end
    btn:SetCancelAuraButtons(spec.cancelable and "RightButtonUp" or nil)
    btn:SetTooltipAnchorPoint("ANCHOR_BOTTOMLEFT")
    -- The template shows the tooltip itself and cannot be told otherwise; without tooltips and without
    -- cancelling the button simply takes no mouse input.
    btn:EnableMouse(spec.tooltips or spec.cancelable)
    return true
end

-- Creates what a button is still missing, in the order that matters for a plain but complete icon. Every piece is kept as
-- soon as it exists, so a call that raises halfway is continued by the next one.
local function ensureParts(d, parts)
    local btn = parts.btn
    if not parts.tex then
        -- BACKGROUND like D.icon: cooldown and bar share the level of the button and must lie over the artwork
        local tex = btn:CreateTexture(nil, "BACKGROUND", nil, 3)
        tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        parts.tex = tex
    end
    if not parts.iconSet then
        btn:SetIcon(parts.tex)
        parts.iconSet = true
    end
    if not parts.count then
        local fs = newText(btn, "RIGHT")
        parts.count = fs
    end
    if not parts.time then
        local fs = newText(btn, "CENTER")
        parts.time = fs
    end
    if not parts.cd then
        local cd = CreateFrame("Cooldown", nil, btn, "CooldownFrameTemplate")
        -- same level as the button: its texts (regions of the button) stay above the swipe
        cd:SetFrameLevel(btn:GetFrameLevel())
        if cd.SetDrawEdge then
            cd:SetDrawEdge(false)
        end
        if cd.SetHideCountdownNumbers then
            cd:SetHideCountdownNumbers(true)
        end
        parts.cd = cd
    end
    if not parts.bar then
        parts.bar = Auras.NewExpiryBar(btn)
    end
    for i = 1, #LINES do
        if not parts.lines[LINES[i]] then
            parts.lines[LINES[i]] = btn:CreateTexture(nil, "BACKGROUND", nil, 1)
        end
    end
    if not parts.ring then
        local ring = btn:CreateTexture(nil, "BACKGROUND", nil, 2)
        ring:SetColorTexture(1, 1, 1, 1)
        parts.ring = ring
    end
    parts.complete = true
    return true
end

-- Builds and styles one button as far as the state allows. A button that is not done stays dirty; the next time auras are
-- not secret it is completed (Complete).
local function styleOne(d, parts)
    if not parts.complete then
        try(STYLE, ensureParts, d, parts)
    end
    -- the layout needs every piece; without them the icon alone is what there is
    if parts.complete and try(STYLE, styleButton, d, parts) == true then
        parts.dirty = false
        return true
    end
    parts.dirty = true
    return false
end

local function buildButton(d, key, btn, isSlot)
    local parts = { btn = btn, key = key, lines = {}, slot = isSlot == true }
    d.buttons[btn] = parts
    d.styled = d.styled + 1
    styleOne(d, parts)
    return true
end

-- initializeFrame callback of the container: runs inside securecallfunction for every button the client creates, before
-- the button is flagged, so an error must not leave it.
local function initButton(d, key, btn, isSlot)
    try(STYLE, buildButton, d, key, btn, isSlot)
end

-- Container ---------------------------------------------------------------------------------------------------------------

local function groupOptions(d, group)
    local key = group.key
    return {
        maxFrameCount = group.max,
        sortMethod = Auras.ContainerSortMethod(group.sort),
        sortDirection = Auras.ContainerSortDirection(group.sortDirection),
        candidateFilters = group.candidate,
        layout = {
            elementSpacing = d.spec.spacing, lineSpacing = d.spec.spacing, groupSpacing = 0,
            forceNewLine = group.forceNew, elementWidth = group.size, elementHeight = group.size + group.pad,
            layoutIndex = group.order,
        },
        initializeFrame = function(btn)
            initButton(d, key, btn)
        end,
    }
end

local function setupGroup(d, group)
    local frame, key = d.container, group.key
    local known = d.cgroups[key]
    if not known then
        frame:AddAuraGroup(key, group.filter, groupOptions(d, group))
        d.cgroups[key] = true
        d.ccandidates[key] = group.candidate ~= nil
        return
    end
    frame:SetAuraGroupEnabled(key, true)
    frame:SetAuraGroupFilterString(key, group.filter)
    if group.candidate ~= nil or d.ccandidates[key] then
        frame:SetAuraGroupCandidateFilters(key, group.candidate or {})
    end
    d.ccandidates[key] = group.candidate ~= nil
    frame:SetAuraGroupMaxFrameCount(key, group.max)
    frame:SetAuraGroupSortMethod(key, Auras.ContainerSortMethod(group.sort), Auras.ContainerSortDirection(group.sortDirection))
    frame:SetAuraGroupLayout(key, groupOptions(d, group).layout)
end

-- One slot: a single button that shows the top aura of the filter. Its position is set by the owner (def.place).
local function setupSlot(d, slot)
    local frame, key = d.container, slot.key
    if not d.cslots[key] then
        frame:AddAuraSlot(key, slot.filter, {
            candidateFilters = slot.candidate,
            sortMethod = Auras.ContainerSortMethod(slot.sort),
            sortDirection = Auras.ContainerSortDirection(slot.sortDirection),
            initializeFrame = function(btn)
                initButton(d, key, btn, true)
            end,
        })
        d.cslots[key] = true
        d.ccandidates["slot:" .. key] = slot.candidate ~= nil
        return
    end
    frame:SetAuraSlotEnabled(key, true)
    frame:SetAuraSlotFilterString(key, slot.filter)
    if slot.candidate ~= nil or d.ccandidates["slot:" .. key] then
        frame:SetAuraSlotCandidateFilters(key, slot.candidate or {})
    end
    d.ccandidates["slot:" .. key] = slot.candidate ~= nil
end

local function setupEnchants(d)
    local frame, spec = d.container, d.spec
    local slots = enchantSlots()
    local placement = _G.CustomAuraContainerItemEnchantmentPlacement
    for i = 1, #slots do
        local slot = slots[i]
        if not d.cenchants[slot] then
            frame:AddItemEnchantment(slot, { hidePermanent = false, initializeFrame = function(btn)
                initButton(d, "enchant", btn)
            end })
            d.cenchants[slot] = true
        end
        frame:SetItemEnchantmentEnabled(slot, spec.enchants)
    end
    frame:SetItemEnchantmentLayout({
        placement = type(placement) == "table" and placement.BeforeAuraGroups or 0,
        elementSpacing = spec.spacing, lineSpacing = spec.spacing, groupSpacing = 0, forceNewLine = false,
        elementWidth = spec.size, elementHeight = spec.size + (spec.timeBelow and Auras.TimePad(spec.size) or 0),
    })
end

-- (Re)applies the whole configuration of d.spec to the container. Out of combat only.
local function configure(d)
    local frame, spec = d.container, d.spec
    local info = Auras.GROWTH[spec.growth]
    local corner = info[1]
    frame:SetFlowLayoutAnchorPoint(corner)
    frame:SetFlowLayoutGrowthDirection(flowDirection(info[2] > 0 and "Right" or "Left", info[2]),
        flowDirection(info[3] > 0 and "Up" or "Down", info[3]))
    frame:SetFlowLayoutMaximumLineSize(spec.maxLine)
    local used = d.used
    for key in pairs(used) do
        used[key] = nil
    end
    for g = 1, spec.ng do
        used[spec.groups[g].key] = true
        setupGroup(d, spec.groups[g])
    end
    for key in pairs(d.cgroups) do
        if not used[key] then
            frame:SetAuraGroupEnabled(key, false)
        end
    end
    local slotUsed = d.slotUsed
    for key in pairs(slotUsed) do
        slotUsed[key] = nil
    end
    for s = 1, spec.nslots or 0 do
        slotUsed[spec.slots[s].key] = true
        setupSlot(d, spec.slots[s])
    end
    for key in pairs(d.cslots) do
        if not slotUsed[key] then
            frame:SetAuraSlotEnabled(key, false)
        end
    end
    if spec.enchants or next(d.cenchants) then
        setupEnchants(d)
    end
    frame:ClearAllPoints()
    frame:SetPoint(corner, d.frame, corner, 0, 0)
    -- the buttons carry the old settings until they can be touched: while auras are secret they only get marked
    local restricted = Auras.Restricted()
    for _, parts in pairs(d.buttons) do
        if restricted then
            parts.dirty = true
        else
            styleOne(d, parts)
        end
    end
    if restricted then
        A.Pending(d)
    end
    return true
end

local function create(parent)
    return CreateFrame("AuraContainer", nil, parent, "CustomAuraContainerTemplate")
end

local function usable(frame)
    return type(frame) == "table" and type(frame.AddAuraGroup) == "function" and type(frame.SetUnit) == "function"
        and type(frame.SetEnabled) == "function" and type(frame.SetFlowLayoutAnchorPoint) == "function"
        and type(frame.UpdateAllAuras) == "function"
end

local function setup(d)
    local frame = d.container
    frame:SetUnit(d.unit)
    frame:SetEnabled(true)
    if frame.SetEditModePreviewEnabled then
        C.guard(KEY .. ".preview", frame.SetEditModePreviewEnabled, frame, false)
    end
    return configure(d)
end

-- Builds the container for display d. Returns true when the display now runs on the client's container. The
-- first attempt of the session is recorded in C.has.auraContainer; once it failed, nothing is tried again.
function A.Create(d)
    if C.has.auraContainer == false then
        return false
    end
    local frame = C.guard(KEY, create, d.frame)
    if not usable(frame) then
        if C.has.auraContainer == nil then
            C.has.auraContainer = false
        end
        return false
    end
    d.container, d.buttons, d.cgroups, d.cenchants, d.used, d.styled = frame, setmetatable({}, { __mode = "k" }),
        {}, {}, {}, 0
    d.cslots, d.slotUsed, d.ccandidates = {}, {}, {}
    if C.guard(KEY .. ".setup", setup, d) ~= true or d.styled == 0 then
        -- unusable: park it out of sight and use the icons
        C.guard(KEY .. ".park", frame.SetEnabled, frame, false)
        frame:Hide()
        d.container, d.buttons, d.cgroups, d.cenchants, d.used, d.styled = nil, nil, nil, nil, nil, nil
        d.cslots, d.slotUsed, d.ccandidates = nil, nil, nil
        if C.has.auraContainer == nil then
            C.has.auraContainer = false
        end
        return false
    end
    C.has.auraContainer = true
    return true
end

-- Pending work ---------------------------------------------------------------------------------------------------------------

local pending, ticking = {}, false
local TICK = "zui_aura_pending"

-- Does what could not be done while auras were secret: the new configuration, and every button that is not styled yet.
local function complete()
    if next(pending) == nil then
        if ticking then
            ticking = false
            ns.E.Cancel(TICK)
        end
        return
    end
    if Auras.Restricted() then
        return
    end
    for d in pairs(pending) do
        pending[d] = nil
        if d.container and not d.released then
            if d.cfgDirty then
                d.cfgDirty = nil
                C.guard(KEY .. ".configure", configure, d)
            end
            for _, parts in pairs(d.buttons) do
                if parts.dirty or not parts.complete then
                    styleOne(d, parts)
                end
            end
        end
    end
end
A.Complete = complete

-- The state may change without an event reaching us in time: a slow check runs while something waits.
function A.Pending(d)
    pending[d] = true
    if not ticking then
        ticking = true
        ns.E.Every(TICK, 0.5, complete)
    end
end

ns.E.On("ADDON_RESTRICTION_STATE_CHANGED", complete, "auras.container")
ns.E.On("PLAYER_REGEN_ENABLED", complete, "auras.container")

-- spec changed: out of restrictions the container is reconfigured at once, otherwise as soon as they end.
function A.Restyle(d)
    d.cfgDirty = true
    if Auras.Restricted() then
        A.Pending(d)
        return
    end
    d.cfgDirty = nil
    if d.container then
        C.guard(KEY .. ".configure", configure, d)
    end
end

function A.SetUnit(d, unit)
    C.guard(UPDATE, d.container.SetUnit, d.container, unit)
    A.Refresh(d)
end

-- the client updates on UNIT_AURA itself; this is for a changed target or focus
function A.Refresh(d)
    C.guard(UPDATE, d.container.UpdateAllAuras, d.container)
end

function A.SetShown(d, shown)
    if shown then
        d.container:Show()
        A.Refresh(d)
    else
        d.container:Hide()
    end
end

-- Suspend: the client stops updating the container and it is hidden. Resume enables it again (the caller binds the unit).
function A.Suspend(d)
    local frame = d.container
    C.guard(KEY .. ".suspend", frame.SetEnabled, frame, false)
    frame:Hide()
end

function A.Resume(d)
    local frame = d.container
    C.guard(KEY .. ".resume", frame.SetEnabled, frame, true)
    frame:Show()
end

function A.Release(d)
    local frame = d.container
    if frame then
        C.guard(KEY .. ".release", frame.SetEnabled, frame, false)
        frame:Hide()
    end
end
