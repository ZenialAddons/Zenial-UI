local ADDON, ns = ...

local C, D, E, CD = ns.C, ns.D, ns.E, ns.CD

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall
local floor, max = math.floor, math.max

-- The two elements of the client's tracked effects, placeable in the layout editor:
--   trackedbuffs  "Verfolgte Stärkungseffekte"  a row of icons (icon, stack count, clock, remaining time)
--   trackedbars   "Verfolgte Leisten"           bars (icon, name, stack count, remaining time as a bar and as text)
-- Both are drawn by the client's own aura container (CustomAuraContainerTemplate), which filters the player's helpful auras
-- by spell id, also in combat and also for long effects (shields). Addon code never reads an aura and never compares a
-- secret value; it only sets the container up, out of combat (E.AfterCombat), like Tracked.lua does for the alert row.
--
--   Entries     a list of { spellID, ids }: every id an entry answers to goes into its filter. Source "blizzard": the player's
--               arrangement of the client's manager (CD.BlizzardEntries, hidden entries left out); source "own": the stored
--               list of the class (spell ids of the effects the class can track).
--   "active"    one group per entry (maxFrameCount 1, layoutIndex = place in the list): the client lays the groups out in
--               that order and the shown ones close ranks.
--   "all"       one slot per entry at a fixed place (the client does not lay out slots; the button is placed here). Below it a
--               static, dimmed symbol (an empty dimmed bar for bars) of ours; the client draws the active effect over it.
--   Lifecycle   the container is made and changed out of combat only; groups and slots cannot be removed, so an entry that
--               goes is switched off. A failure is logged (three times per key) and never switches the module off.
--   Hint row    what an element shows leaves the alert row (TE.Shown, asked by Tracked.lua); Blizzard's viewer of the kind
--               goes only while the element shows every entry (TE.Covers, asked by BlizzardBars.lua). "Shows" means set
--               up: the group or slot of the entry is switched on in a running container. An entry that failed (or a
--               missing container) stays with the alert row and Blizzard's viewer until a later setup succeeds.

local TE = {}
CD.TrackedEl = TE

local KEY, KEY_STYLE = "cooldowns.trackedel", "cooldowns.trackedel.style"
local KEY_APPLY = "zui_trackedel_apply"
local LINES = { "top", "bottom", "left", "right" }
local PLACEHOLDERS = 4
local DIM_ALPHA, SAMPLE_VALUE = 0.4, 0.6
local ALONG = 1000000000   -- "no wrap": the bars stand in one line

local KINDS = {
    buffs = { item = "trackedbuffs", icons = true, viewer = "BuffIconCooldownViewer",
        default = { point = "CENTER", anchor = "hud", x = 0, y = -250 } },
    bars = { item = "trackedbars", icons = false, viewer = "BuffBarCooldownViewer",
        default = { point = "CENTER", anchor = "hud", x = 0, y = -300 } },
}

local function title(kind)
    if kind == "bars" then
        return ns.L("Verfolgte Leisten", "Tracked bars")
    end
    return ns.L("Verfolgte Stärkungseffekte", "Tracked buffs")
end

local ANCHOR = { RIGHT = "TOPLEFT", LEFT = "TOPRIGHT", DOWN = "TOPLEFT", UP = "BOTTOMLEFT" }

-- state per element
local S = {}
for kind, def in pairs(KINDS) do
    S[kind] = { kind = kind, def = def, on = false, preview = false, entries = {}, shown = {}, shownSig = "0:",
        covers = false, live = false, buttons = setmetatable({}, { __mode = "k" }), groups = {}, slots = {},
        slotPart = {}, slotPlace = {}, dim = {}, dirty = false, w = 0, h = 0 }
end
TE.State = S

local logged = {}

-- Runs fn; an error is logged (at most three times per key) and answers nil. Never a breaker.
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

local function restricted()
    local A = ns.Auras
    if type(A) == "table" and type(A.Restricted) == "function" then
        local ok, value = pcall(A.Restricted)
        if ok then
            return value == true
        end
    end
    return C.inCombat()
end

local function flowDirection(name, fallback)
    local util = _G.AnchorUtil
    local enum = type(util) == "table" and util.FlowDirection
    if type(enum) == "table" and enum[name] ~= nil then
        return enum[name]
    end
    return fallback
end

local function vertical(growth)
    return growth == "DOWN" or growth == "UP"
end

-- Geometry -----------------------------------------------------------------------------------------------------------------

local function cellSize(cfg, icons)
    if icons then
        return cfg.size, cfg.size
    end
    return cfg.width, cfg.height
end

-- The place of the j-th cell (0-based) in the holder: point, x, y.
local function cell(cfg, icons, j)
    local cw, ch = cellSize(cfg, icons)
    local sx, sy = cw + cfg.spacing, ch + cfg.spacing
    local per = icons and max(1, cfg.perRow) or ALONG
    local along, across = j % per, floor(j / per)
    local growth = cfg.growth
    if growth == "RIGHT" then
        return "TOPLEFT", along * sx, -across * sy
    elseif growth == "LEFT" then
        return "TOPRIGHT", -along * sx, -across * sy
    elseif growth == "DOWN" then
        return "TOPLEFT", across * sx, -along * sy
    end
    return "BOTTOMLEFT", across * sx, along * sy
end

-- Size of the holder for `total` cells (at least one, so an empty element stays selectable in the editor).
local function dims(cfg, icons, total)
    if icons then
        return CD.Dimensions(cfg, total)
    end
    total = max(total, 1)
    local cw, ch, sp = cfg.width, cfg.height, cfg.spacing
    if vertical(cfg.growth) then
        return cw, total * ch + (total - 1) * sp
    end
    return total * cw + (total - 1) * sp, ch
end

-- Entries --------------------------------------------------------------------------------------------------------------------

-- The entries the element shows: the player's arrangement or the own list.
local function resolve(kind)
    local out = {}
    if CD.TrackedSource(kind) == "own" then
        local class = CD.Class()
        local list = class and CD.TrackedList(kind, class) or {}
        local byId = {}
        local choices = CD.TrackedChoices(kind)
        for i = 1, #choices do
            for j = 1, #choices[i].ids do
                byId[choices[i].ids[j]] = byId[choices[i].ids[j]] or choices[i]
            end
        end
        for i = 1, #list do
            local entry = byId[list[i]]
            if entry then
                out[#out + 1] = entry
            elseif CD.Known(list[i]) then
                out[#out + 1] = { spellID = list[i], ids = { list[i] } }
            end
        end
        return out
    end
    local list = CD.BlizzardEntries(kind)
    for i = 1, type(list) == "table" and #list or 0 do
        out[i] = list[i]
    end
    return out
end

-- True while an enabled element shows the effect of this entry (set up in its container; asked by the alert row).
function TE.Shown(spellID)
    for _, s in pairs(S) do
        if s.on and s.shown[spellID] then
            return true
        end
    end
    return false
end

-- True while the element of this kind is running.
function TE.On(kind)
    return S[kind] ~= nil and S[kind].on == true
end

-- True while the running element of this kind shows every one of its entries (Blizzard's viewer of the kind may go).
function TE.Covers(kind)
    return S[kind] ~= nil and S[kind].covers == true
end

-- Buttons ------------------------------------------------------------------------------------------------------------------------

local function makeText(btn, justify)
    local A = ns.Auras
    if type(A) == "table" and type(A.ContainerText) == "function" then
        return A.ContainerText(btn, justify)
    end
    local fs = btn:CreateFontString(nil, "OVERLAY")
    pcall(fs.SetFontObject, fs, "GameFontHighlightSmall")
    fs:SetJustifyH(justify)
    return fs
end

-- Creates what a button is still missing; every piece is kept as soon as it exists, so a call that raises halfway is
-- continued by the next one.
local function ensureParts(s, parts)
    local btn = parts.btn
    if not parts.tex then
        -- BACKGROUND like D.icon: the clock shares the level of the button and must lie over the artwork
        local tex = btn:CreateTexture(nil, "BACKGROUND", nil, 3)
        tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        parts.tex = tex
    end
    if not parts.iconSet then
        btn:SetIcon(parts.tex)
        parts.iconSet = true
    end
    if not parts.count then
        parts.count = makeText(btn, "RIGHT")
    end
    if not parts.time then
        parts.time = makeText(btn, s.def.icons and "CENTER" or "RIGHT")
    end
    if s.def.icons then
        if not parts.cd then
            local cd = CreateFrame("Cooldown", nil, btn, "CooldownFrameTemplate")
            cd:SetFrameLevel(btn:GetFrameLevel())
            if cd.SetDrawEdge then
                cd:SetDrawEdge(false)
            end
            if cd.SetHideCountdownNumbers then
                cd:SetHideCountdownNumbers(true)
            end
            parts.cd = cd
        end
    else
        if not parts.bg then
            parts.bg = btn:CreateTexture(nil, "BACKGROUND", nil, 0)
        end
        if not parts.bar then
            local bar = CreateFrame("StatusBar", nil, btn)
            bar:SetFrameLevel(btn:GetFrameLevel())
            bar:SetStatusBarTexture(D.tex.Flat)
            bar:SetMinMaxValues(0, 1)
            bar:SetValue(0)
            parts.bar = bar
        end
        if not parts.name then
            parts.name = makeText(btn, "LEFT")
        end
    end
    for i = 1, #LINES do
        if not parts.lines[LINES[i]] then
            parts.lines[LINES[i]] = btn:CreateTexture(nil, "BACKGROUND", nil, 1)
        end
    end
    parts.complete = true
    return true
end

local function placeSlot(parts)
    local place = parts.place
    if parts.slot and place then
        local btn = parts.btn
        btn:ClearAllPoints()
        btn:SetPoint(place[1], place[4], place[1], place[2], place[3])
    end
end

local function frameLines(parts, w, h, t)
    local lines = parts.lines
    lines.top:ClearAllPoints()
    lines.top:SetPoint("TOPLEFT", parts.btn, "TOPLEFT", 0, 0)
    lines.top:SetSize(w, t)
    lines.bottom:ClearAllPoints()
    lines.bottom:SetPoint("TOPLEFT", parts.btn, "TOPLEFT", 0, -(h - t))
    lines.bottom:SetSize(w, t)
    lines.left:ClearAllPoints()
    lines.left:SetPoint("TOPLEFT", parts.btn, "TOPLEFT", 0, 0)
    lines.left:SetSize(t, h)
    lines.right:ClearAllPoints()
    lines.right:SetPoint("TOPLEFT", parts.btn, "TOPLEFT", w - t, 0)
    lines.right:SetSize(t, h)
    local r, g, b = D.color("line")
    for i = 1, #LINES do
        lines[LINES[i]]:SetColorTexture(r, g, b, 1)
    end
end

local function fonts(parts, size)
    local A = ns.Auras
    if type(A) == "table" and type(A.ContainerFont) == "function" and type(A.TimeFont) == "function" then
        local font = A.TimeFont(size)
        A.ContainerFont(parts.time, font)
        A.ContainerFont(parts.count, font)
        if parts.name then
            A.ContainerFont(parts.name, font)
        end
    end
end

-- Size, geometry and colours of one button.
local function layoutIcon(s, parts, cfg)
    local btn, size = parts.btn, cfg.size
    local t, px = ns.Pixel.px(1), ns.Pixel.px
    btn:SetSize(size, size)
    parts.tex:ClearAllPoints()
    parts.tex:SetPoint("TOPLEFT", btn, "TOPLEFT", t, -t)
    parts.tex:SetSize(size - 2 * t, size - 2 * t)
    frameLines(parts, size, size, t)
    parts.cd:ClearAllPoints()
    parts.cd:SetAllPoints(parts.tex)
    fonts(parts, size)
    parts.time:ClearAllPoints()
    parts.time:SetPoint("BOTTOM", btn, "TOPLEFT", size / 2, -(size - px(2)))
    parts.count:ClearAllPoints()
    parts.count:SetPoint("TOPRIGHT", btn, "TOPLEFT", size - px(2), -px(2))
end

local function layoutBar(s, parts, cfg)
    local btn, w, h = parts.btn, cfg.width, cfg.height
    local t, px = ns.Pixel.px(1), ns.Pixel.px
    local icon, name = cfg.content ~= "name", cfg.content ~= "icon"
    btn:SetSize(w, h)
    parts.tex:ClearAllPoints()
    parts.tex:SetPoint("TOPLEFT", btn, "TOPLEFT", t, -t)
    parts.tex:SetSize(h - 2 * t, h - 2 * t)
    parts.tex:SetShown(icon)
    local x0 = icon and h or 0
    parts.bg:ClearAllPoints()
    parts.bg:SetPoint("TOPLEFT", btn, "TOPLEFT", x0, 0)
    parts.bg:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)
    parts.bg:SetColorTexture(D.color("raised"))
    parts.bar:ClearAllPoints()
    parts.bar:SetPoint("TOPLEFT", btn, "TOPLEFT", x0 + t, -t)
    parts.bar:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -t, t)
    parts.bar:SetStatusBarColor(D.color("accent"))
    frameLines(parts, w, h, t)
    fonts(parts, h)
    parts.time:ClearAllPoints()
    parts.time:SetPoint("RIGHT", btn, "RIGHT", -px(4), 0)
    parts.count:ClearAllPoints()
    parts.count:SetPoint("RIGHT", parts.time, "LEFT", -px(6), 0)
    parts.name:ClearAllPoints()
    parts.name:SetPoint("LEFT", btn, "LEFT", x0 + px(4), 0)
    parts.name:SetPoint("RIGHT", parts.count, "LEFT", -px(4), 0)
    parts.name:SetShown(name)
end

local function layout(s, parts, cfg)
    if s.def.icons then
        layoutIcon(s, parts, cfg)
    else
        layoutBar(s, parts, cfg)
    end
    placeSlot(parts)
    return true
end

local function barOptions()
    local direction = type(Enum) == "table" and Enum.StatusBarTimerDirection
    local interpolation = type(Enum) == "table" and Enum.StatusBarInterpolation
    return { interpolation = interpolation and interpolation.Immediate or 0,
        direction = direction and (direction.RemainingTime or direction.ElapsedTime) or 0 }
end

-- The client's own drawing: the clock or the bar, the stack count, the remaining time and the name.
local function bind(s, parts, cfg)
    local btn, A = parts.btn, ns.Auras
    local has = type(A) == "table"
    if s.def.icons then
        if cfg.showSwipe == true then
            if has and type(A.StyleCooldown) == "function" then
                A.StyleCooldown(parts.cd)
            end
            parts.cd:Show()
            btn:SetDurationCooldown(parts.cd)
        else
            btn:ClearDurationCooldown()
            parts.cd:Hide()
        end
    else
        parts.bar:Show()
        btn:SetDurationBar(parts.bar, barOptions())
        if cfg.content ~= "icon" and type(btn.SetSpellName) == "function" then
            btn:SetSpellName(parts.name)
        elseif type(btn.ClearSpellName) == "function" then
            btn:ClearSpellName()
            parts.name:SetText("")
        end
    end
    btn:SetApplicationCount(parts.count, {})
    if cfg.showCountdown == true then
        btn:SetDurationText(parts.time, has and type(A.TimeTextOptions) == "function" and A.TimeTextOptions() or {})
    else
        btn:ClearDurationText()
        parts.time:SetText("")
    end
    btn:EnableMouse(false)
    return true
end

local function styleOne(s, parts)
    local cfg = CD.TrackedCfg(s.kind)
    if not cfg then
        return false
    end
    if not parts.complete then
        try(KEY_STYLE, ensureParts, s, parts)
    end
    local done = false
    if parts.complete then
        local laid = try(KEY_STYLE, layout, s, parts, cfg) == true
        local bound = try(KEY_STYLE, bind, s, parts, cfg) == true
        done = laid and bound
    end
    parts.dirty = not done
    return done
end

-- initializeFrame callback: runs for every button the client creates, before it is flagged forbidden.
local function buildButton(s, key, btn, isSlot)
    local parts = { btn = btn, key = key, slot = isSlot == true, lines = {} }
    if isSlot then
        parts.place = s.slotPlace[key]
        s.slotPart[key] = parts
    end
    s.buttons[btn] = parts
    styleOne(s, parts)
end

local function restyleAll(s)
    if restricted() then
        s.dirty = true
        return
    end
    s.dirty = false
    for _, parts in pairs(s.buttons) do
        if not styleOne(s, parts) then
            s.dirty = true
        end
    end
end

-- Auras were secret and are not any more (or a combat ended): what had to wait is done now.
function TE.Complete()
    for _, s in pairs(S) do
        if s.dirty and s.on and not restricted() then
            restyleAll(s)
        end
    end
end

-- Static symbols (display "all" and the preview) ---------------------------------------------------------------------------------

local function newDim(parent, icons, cfg)
    local f = CreateFrame("Frame", nil, parent)
    f:EnableMouse(false)
    f.icon = D.icon(f, icons and cfg.size or cfg.height)
    f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    if not icons then
        f.bar = D.bar(f, {})
        f.name = D.text(f.bar, "body", "small", "theme")
        f.name:SetJustifyH("LEFT")
    end
    return f
end

-- Draws one static symbol (an icon, or a bar with its icon and name): dimmed, or as a sample at full strength.
local function styleSymbol(f, icons, cfg, entry, sample)
    local texture = entry and CD.Texture(entry.spellID) or nil
    if icons then
        f:SetSize(cfg.size, cfg.size)
        f.icon:SetSize2(cfg.size)
    else
        local w, h = cfg.width, cfg.height
        local icon, name = cfg.content ~= "name", cfg.content ~= "icon"
        f:SetSize(w, h)
        f.icon:SetSize2(h)
        f.icon:SetShown(icon)
        local x0 = icon and h or 0
        f.bar:ClearAllPoints()
        f.bar:SetPoint("TOPLEFT", f, "TOPLEFT", x0, 0)
        f.bar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
        f.bar:SetValue(sample and SAMPLE_VALUE or 0)
        f.name:ClearAllPoints()
        f.name:SetPoint("LEFT", f.bar, "LEFT", ns.Pixel.px(4), 0)
        f.name:SetText(entry and CD.Name(entry.spellID) or "")
        f.name:SetShown(name)
    end
    if texture then
        f.icon.tex:SetTexture(texture)
    else
        f.icon.tex:SetColorTexture(D.color("raised"))
    end
    f.icon.tex:SetDesaturated(not sample)
    f:SetAlpha(sample and 1 or DIM_ALPHA)
    f:Show()
end

local function styleDim(s, cfg, i, entry)
    local f = s.dim[i]
    if not f then
        f = newDim(s.content, s.def.icons, cfg)
        s.dim[i] = f
    end
    local point, x, y = cell(cfg, s.def.icons, i - 1)
    f:ClearAllPoints()
    f:SetPoint(point, s.content, point, x, y)
    styleSymbol(f, s.def.icons, cfg, entry, s.preview)
end

-- For the preview strip of the settings pages: the same symbols, the same places.
TE.NewSymbol, TE.StyleSymbol, TE.Cell, TE.Dims = newDim, styleSymbol, cell, dims

-- Shows the static symbols: one per entry for display "all", or the samples of the preview (at least a few, so the element
-- can be placed). Nothing else is shown.
local function syncDim(s, cfg)
    local want = 0
    if s.on and cfg then
        if s.preview then
            want = max(#s.entries, PLACEHOLDERS)
        elseif CD.TrackedDisplay(s.kind) == "all" then
            want = #s.entries
        end
    end
    for i = 1, want do
        styleDim(s, cfg, i, s.entries[i])
    end
    for i = want + 1, #s.dim do
        s.dim[i]:Hide()
    end
    return want
end

-- Holder -------------------------------------------------------------------------------------------------------------------------

local function spec(s, w, h)
    return { title = title(s.kind), group = "cooldowns", size = { w, h }, default = s.def.default,
        resizable = false, protected = false }
end

local function ensureHolder(s, cfg)
    local kind = s.kind
    if not s.holder then
        local w, h = dims(cfg, s.def.icons, 1)
        s.w, s.h, s.title = w, h, title(kind)
        s.holder = ns.Layout.Register(s.def.item, spec(s, w, h))
        local content = CreateFrame("Frame", nil, s.holder)
        content:SetAllPoints(s.holder)
        s.content = content
        ns.Visibility.Attach(s.def.item, {
            frame = content, preview = function() return s.preview end,
            read = function()
                local own = CD.TrackedCfg(kind)
                return own and own.visibility or "always"
            end,
        })
    end
end

-- Registers the item again whenever its size or title changed.
local function report(s, cfg)
    local total = s.preview and max(#s.entries, PLACEHOLDERS) or #s.entries
    local w, h = dims(cfg, s.def.icons, total)
    local name = title(s.kind)
    if w ~= s.w or h ~= s.h or name ~= s.title then
        s.w, s.h, s.title = w, h, name
        s.holder = ns.Layout.Register(s.def.item, spec(s, w, h))
    end
end

-- Container ------------------------------------------------------------------------------------------------------------------------

local function idSet(entry)
    local set = {}
    for i = 1, #entry.ids do
        set[entry.ids[i]] = true
    end
    return set
end

local function layoutOptions(s, cfg, index)
    local cw, ch = cellSize(cfg, s.def.icons)
    -- the flow adds elementSpacing after every element already, also after the last of a group: a groupSpacing would double it
    return { elementSpacing = cfg.spacing, lineSpacing = cfg.spacing, groupSpacing = 0,
        groupLineSpacing = cfg.spacing, forceNewLine = false, elementWidth = cw, elementHeight = ch, layoutIndex = index }
end

local function create(s)
    local frame = try(KEY, CreateFrame, "AuraContainer", nil, s.content, "CustomAuraContainerTemplate")
    if type(frame) ~= "table" or type(frame.AddAuraGroup) ~= "function" or type(frame.AddAuraSlot) ~= "function"
        or type(frame.SetUnit) ~= "function" or type(frame.SetEnabled) ~= "function"
        or type(frame.SetFlowLayoutAnchorPoint) ~= "function" then
        s.failed = true
        return false
    end
    s.container = frame
    local ok = try(KEY, function()
        frame:SetUnit("player")
        frame:SetEnabled(true)
        if frame.SetEditModePreviewEnabled then
            pcall(frame.SetEditModePreviewEnabled, frame, false)
        end
        frame:SetFrameLevel(s.content:GetFrameLevel() + 3)
        return true
    end)
    if ok ~= true then
        pcall(frame.SetEnabled, frame, false)
        frame:Hide()
        s.container, s.failed = nil, true
        return false
    end
    s.live = true
    D.register(frame, function() restyleAll(s) end)
    return true
end

-- The flow of the container (start corner, growth direction, wrap) for the active groups.
local function flow(s, cfg)
    local frame, growth = s.container, cfg.growth
    local sig = growth .. "|" .. (s.def.icons and (cfg.perRow .. "|" .. cfg.size) or 0) .. "|" .. cfg.spacing
    if s.flowSig == sig then
        return
    end
    s.flowSig = sig
    try(KEY, function()
        local anchor = ANCHOR[growth] or "TOPLEFT"
        frame:ClearAllPoints()
        frame:SetPoint(anchor, s.content, anchor, 0, 0)
        frame:SetFlowLayoutAnchorPoint(anchor)
        local axis = _G.AnchorUtil and _G.AnchorUtil.FlowLayoutAxis
        if type(frame.SetFlowLayoutAxis) == "function" and type(axis) == "table" then
            local want = vertical(growth) and axis.Vertical or axis.Horizontal
            if want ~= nil then
                frame:SetFlowLayoutAxis(want)
            end
        end
        if growth == "LEFT" then
            frame:SetFlowLayoutGrowthDirection(flowDirection("Left", -1), flowDirection("Down", -1))
        elseif growth == "UP" then
            frame:SetFlowLayoutGrowthDirection(flowDirection("Right", 1), flowDirection("Up", 1))
        else
            frame:SetFlowLayoutGrowthDirection(flowDirection("Right", 1), flowDirection("Down", -1))
        end
        -- a line holds perRow cells, each with its spacing (the icons wrap; bars stand in one line)
        frame:SetFlowLayoutMaximumLineSize(s.def.icons and max(1, cfg.perRow) * (cfg.size + cfg.spacing) or nil)
        return true
    end)
end

local function hasGroup(frame, key)
    if type(frame.HasAuraGroup) ~= "function" then
        return false
    end
    local ok, has = pcall(frame.HasAuraGroup, frame, key)
    return ok and has == true
end

-- Switches a group or slot of the container on or off; the record follows only when the call went through.
local function switch(frame, method, key, rec, on)
    if try(KEY, function()
        frame[method](frame, key, on)
        return true
    end) == true then
        rec.enabled = on
    end
end

-- One entry as a group of the container (display "active"): made once, then filtered, ordered and switched on.
local function ensureGroup(s, cfg, index, entry)
    local frame, key = s.container, "a" .. entry.spellID
    local rec = s.groups[key]
    local sig = table.concat(entry.ids, ",")
    local lsig = index .. "|" .. cfg.spacing .. "|" .. (s.def.icons and cfg.size or (cfg.width .. "x" .. cfg.height))
    if not rec then
        local made = try(KEY, function()
            frame:AddAuraGroup(key, "HELPFUL", {
                maxFrameCount = 1,
                candidateFilters = { includeSpellIDs = idSet(entry) },
                layout = layoutOptions(s, cfg, index),
                initializeFrame = function(btn)
                    try(KEY_STYLE, buildButton, s, key, btn, false)
                end,
            })
            return true
        end)
        if made ~= true and not hasGroup(frame, key) then
            return
        end
        s.groups[key] = { sig = sig, lsig = lsig, enabled = true, spellID = entry.spellID }
        return key
    end
    if rec.sig ~= sig then
        try(KEY, frame.SetAuraGroupCandidateFilters, frame, key, { includeSpellIDs = idSet(entry) })
        rec.sig = sig
    end
    if rec.lsig ~= lsig then
        try(KEY, frame.SetAuraGroupLayout, frame, key, layoutOptions(s, cfg, index))
        rec.lsig = lsig
    end
    if not rec.enabled then
        switch(frame, "SetAuraGroupEnabled", key, rec, true)
    end
    return key
end

-- One entry as a slot (display "all"): one button at a fixed place that the client fills when the effect is up.
local function ensureSlot(s, cfg, index, entry)
    local frame, key = s.container, "s" .. entry.spellID
    local rec = s.slots[key]
    local point, x, y = cell(cfg, s.def.icons, index - 1)
    local place = { point, x, y, s.content }
    local sig = table.concat(entry.ids, ",")
    s.slotPlace[key] = place
    if not rec then
        local made = try(KEY, function()
            return frame:AddAuraSlot(key, "HELPFUL", {
                candidateFilters = { includeSpellIDs = idSet(entry) },
                initializeFrame = function(btn)
                    try(KEY_STYLE, buildButton, s, key, btn, true)
                end,
            })
        end)
        if made == nil then
            return
        end
        s.slots[key] = { sig = sig, psig = point .. x .. "," .. y, enabled = true, spellID = entry.spellID }
        return key
    end
    if rec.sig ~= sig then
        try(KEY, frame.SetAuraSlotCandidateFilters, frame, key, { includeSpellIDs = idSet(entry) })
        rec.sig = sig
    end
    local psig = point .. x .. "," .. y
    if rec.psig ~= psig then
        rec.psig = psig
        local parts = s.slotPart[key]
        if parts then
            parts.place = place
            if restricted() then
                parts.dirty, s.dirty = true, true
            else
                styleOne(s, parts)
            end
        end
    end
    if not rec.enabled then
        switch(frame, "SetAuraSlotEnabled", key, rec, true)
    end
    return key
end

local function look(s, cfg)
    return table.concat({ cfg.size or 0, cfg.width or 0, cfg.height or 0, cfg.content or "", tostring(cfg.showSwipe),
        tostring(cfg.showCountdown), cfg.spacing }, "|")
end

-- Switches the container on or off when it is not so already (an unchanged container is left alone); s.live follows only
-- when the call went through.
local function setLive(s, on)
    if s.live == on then
        return
    end
    local frame = s.container
    if try(KEY, function()
        frame:SetEnabled(on)
        return true
    end) == true then
        s.live = on
    end
end

-- Brings the container in line with the entries and the settings. Out of combat only.
local function apply(s)
    if C.inCombat() or s.failed then
        return
    end
    local cfg = CD.TrackedCfg(s.kind)
    local want = s.on and cfg ~= nil and #s.entries > 0
    if not s.container then
        if not want or not s.content or not create(s) then
            return
        end
    end
    local frame = s.container
    if not want then
        setLive(s, false)
        return
    end
    setLive(s, true)
    flow(s, cfg)
    local mode = CD.TrackedDisplay(s.kind)
    local wantGroup, wantSlot = {}, {}
    for i = 1, #s.entries do
        local entry = s.entries[i]
        if mode == "all" then
            local key = ensureSlot(s, cfg, i, entry)
            if key then
                wantSlot[key] = true
            end
        else
            local key = ensureGroup(s, cfg, i, entry)
            if key then
                wantGroup[key] = true
            end
        end
    end
    for key, rec in pairs(s.groups) do
        if rec.enabled and not wantGroup[key] then
            switch(frame, "SetAuraGroupEnabled", key, rec, false)
        end
    end
    for key, rec in pairs(s.slots) do
        if rec.enabled and not wantSlot[key] then
            switch(frame, "SetAuraSlotEnabled", key, rec, false)
        end
    end
    local now = look(s, cfg)
    if s.look ~= now then
        s.look = now
        restyleAll(s)
    elseif s.dirty then
        restyleAll(s)
    end
end

-- What the element really shows: the entries whose group or slot is switched on in its running container. Only these
-- leave the alert row; Blizzard's viewer of the kind may go only while every entry of the list is among them (an empty
-- list counts as shown). The alert row and the viewer are asked again when this changes.
local function claim(s)
    local shown, list = {}, {}
    if s.on and s.live then
        for _, recs in ipairs({ s.groups, s.slots }) do
            for _, rec in pairs(recs) do
                if rec.enabled and rec.spellID and not shown[rec.spellID] then
                    shown[rec.spellID] = true
                    list[#list + 1] = rec.spellID
                end
            end
        end
    end
    local covers = s.on
    for i = 1, #s.entries do
        if not shown[s.entries[i].spellID] then
            covers = false
            break
        end
    end
    table.sort(list)
    local sig = (covers and "1:" or "0:") .. table.concat(list, ",")
    s.shown, s.covers = shown, covers
    if sig == s.shownSig then
        return
    end
    s.shownSig = sig
    -- the alert row shows what the elements do not (asked again; it follows one frame later)
    if CD.Tracked and CD.Tracked.Resync then
        CD.Tracked.Resync()
    end
    if CD.BlizzBars and CD.BlizzBars.Sync then
        CD.BlizzBars.Sync()
    end
end

local function requestApply(s)
    E.AfterCombat(KEY_APPLY .. s.kind, function()
        apply(s)
        claim(s)
    end)
end

-- Sync ---------------------------------------------------------------------------------------------------------------------------

local function refresh(s)
    local cfg = CD.TrackedCfg(s.kind)
    local module = ns.Cooldowns
    local state = module and module.State and module.State()
    s.on = cfg ~= nil and cfg.enabled == true and state ~= nil and state.active == true
    s.entries = s.on and resolve(s.kind) or {}
    if s.on then
        ensureHolder(s, cfg)
        s.content:Show()
        report(s, cfg)
        syncDim(s, cfg)
        ns.Visibility.Refresh(s.def.item)
    elseif s.content then
        s.content:Hide()
        syncDim(s, cfg)
    end
    requestApply(s)
    -- in combat the container waits; what it shows now is what counts (an element switched off shows nothing at once)
    claim(s)
end

-- Everything may have changed (settings, the lists, the spell book, the module started).
function TE.Sync()
    for _, kind in ipairs(CD.TRACKED) do
        refresh(S[kind])
    end
end

-- The module stops (it is not active any more): the elements go and give back what they hold.
function TE.Stop()
    TE.Sync()
end

-- The entries an element would show now, whether it is on or not (for the settings pages).
TE.Resolve = resolve

-- True when a running element follows the player's arrangement of the client's manager.
function TE.FollowsBlizzard()
    for _, kind in ipairs(CD.TRACKED) do
        if S[kind].on and CD.TrackedSource(kind) == "blizzard" then
            return true
        end
    end
    return false
end

-- A combat started or ended: the visibility of the running elements.
function TE.Alpha()
    for _, kind in ipairs(CD.TRACKED) do
        if S[kind].on then
            ns.Visibility.Refresh(S[kind].def.item)
        end
    end
end

-- Sample symbols while the layout editor is open.
function TE.SetPreview(on)
    for _, kind in ipairs(CD.TRACKED) do
        local s = S[kind]
        if s.preview ~= on then
            s.preview = on
            refresh(s)
        end
    end
end

-- For the probe and the tests: the entries an element shows and the display it was made for.
function TE.Entries(kind)
    return S[kind] and S[kind].entries or {}
end
