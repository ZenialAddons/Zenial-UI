local ADDON, ns = ...

local C, CD = ns.C, ns.CD

local floor, ceil = math.floor, math.ceil

-- The cooldown groups: one holder (layout item "cooldowns<n>") with a row or column of icons. The holder reports the
-- size of the whole set of known spells, so the editor overlay matches; icons that a display mode hides leave no gap
-- (the visible ones move up), the holder keeps its size. Spells the character does not know take no place.

local groups = {}
CD.groups = groups

local MIN_SAMPLES = 4

-- Centres of the HUD, left and right of the class bar area, below the screen middle; the procs sit between them.
local PLACE = {
    { point = "CENTER", anchor = "hud", x = -260, y = -150 },
    { point = "CENTER", anchor = "hud", x = -260, y = -196 },
    { point = "CENTER", anchor = "hud", x = 260, y = -150 },
    { point = "CENTER", anchor = "hud", x = 260, y = -196 },
}

-- Size of the holder for `total` icons (at least one cell, so an empty group stays selectable in the editor).
function CD.Dimensions(cfg, total)
    local size, spacing, per = cfg.size, cfg.spacing, cfg.perRow
    if total < 1 then
        total = 1
    end
    local along = total < per and total or per
    local across = ceil(total / per)
    local horizontal = cfg.growth == "RIGHT" or cfg.growth == "LEFT"
    local cols, rows = horizontal and along or across, horizontal and across or along
    return cols * size + (cols - 1) * spacing, rows * size + (rows - 1) * spacing
end

local function spec(g, w, h)
    return { title = CD.Title(g.n), group = "cooldowns", size = { w, h }, default = PLACE[g.n],
        resizable = false, protected = false }
end

-- Registers the item again whenever its size or title changed (the layout moves the holder, never the module).
local function report(g, cfg)
    local w, h = CD.Dimensions(cfg, g.shown)
    local title = CD.Title(g.n)
    if w ~= g.w or h ~= g.h or title ~= g.title then
        g.w, g.h, g.title = w, h, title
        g.holder = ns.Layout.Register(g.id, spec(g, w, h))
    end
end

local function create(n)
    local g = { n = n, id = "cooldowns" .. n, icons = {}, count = 0, shown = 0, w = 0, h = 0, preview = false }
    local cfg = CD.Cfg(n)
    local w, h = CD.Dimensions(cfg, 0)
    g.w, g.h, g.title = w, h, CD.Title(n)
    g.holder = ns.Layout.Register(g.id, spec(g, w, h))
    local content = CreateFrame("Frame", nil, g.holder)
    content:SetAllPoints(g.holder)
    g.content = content
    groups[n] = g
    ns.Visibility.Attach(g.id, {
        frame = content, preview = function() return g.preview end,
        read = function()
            local own = CD.Cfg(n)
            return own and own.visibility or "always"
        end,
    })
    return g
end

-- Placing ---------------------------------------------------------------------------------------------------------------

-- Visible icons in order, packed from the start corner; the others are hidden.
local function place(g, cfg)
    local content, icons = g.content, g.icons
    local step, per, growth = cfg.size + cfg.spacing, cfg.perRow, cfg.growth
    local j = 0
    for i = 1, g.shown do
        local icon = icons[i]
        if icon.zuiVis then
            local along, across = j % per, floor(j / per)
            local point, x, y
            if growth == "RIGHT" then
                point, x, y = "TOPLEFT", along * step, -across * step
            elseif growth == "LEFT" then
                point, x, y = "TOPRIGHT", -along * step, -across * step
            elseif growth == "DOWN" then
                point, x, y = "TOPLEFT", across * step, -along * step
            else
                point, x, y = "BOTTOMLEFT", across * step, along * step
            end
            icon:ClearAllPoints()
            icon:SetPoint(point, content, point, x, y)
            icon:Show()
            j = j + 1
        else
            icon:Hide()
        end
    end
end

-- Alpha only (ns.Visibility steers the content frame; never while the group is being placed in the editor).
function CD.ApplyAlpha(g)
    ns.Visibility.Refresh(g.id)
end

-- Update ----------------------------------------------------------------------------------------------------------------

-- One pass over the icons of a group: plain loop, no allocation.
function CD.UpdateGroup(g)
    local cfg = CD.Cfg(g.n)
    if not cfg or not g.on then
        return
    end
    local icons, mode, preview, changed = g.icons, cfg.mode, g.preview, false
    for i = 1, g.count do
        local icon = icons[i]
        local active = CD.UpdateIcon(icon, cfg)
        local vis = preview or CD.ShowsIn(mode, active)
        if icon.zuiVis ~= vis then
            icon.zuiVis = vis
            changed = true
        end
    end
    if changed then
        place(g, cfg)
    end
end

-- Rebuild ---------------------------------------------------------------------------------------------------------------

-- The known ids of the list a group shows, in order, as one string: what RebuildGroup would bind.
local sigParts = {}
function CD.GroupSig(g)
    local list = CD.Effective(g.n)
    local n = 0
    for i = 1, #list do
        if CD.Known(list[i]) then
            n = n + 1
            sigParts[n] = list[i]
        end
    end
    for i = n + 1, #sigParts do
        sigParts[i] = nil
    end
    return table.concat(sigParts, ",")
end

-- Assigns icons to the known spells of the list the group shows, styles them and places them. Called when the list, the
-- spell book, the options or the preview change.
function CD.RebuildGroup(g)
    local cfg = CD.Cfg(g.n)
    if not cfg then
        return
    end
    local list = CD.Effective(g.n)
    g.sig = CD.GroupSig(g)
    local icons, count = g.icons, 0
    for i = 1, #list do
        local id = list[i]
        if CD.Known(id) then
            count = count + 1
            local icon = icons[count]
            if not icon then
                icon = CD.NewIcon(g.content, cfg.size)
                icons[count] = icon
            end
            CD.BindIcon(icon, id)
            icon.zuiVis = nil
        end
    end
    g.count = count
    local shown = count
    if g.preview and shown < MIN_SAMPLES then
        shown = MIN_SAMPLES
        for i = count + 1, shown do
            local icon = icons[i]
            if not icon then
                icon = CD.NewIcon(g.content, cfg.size)
                icons[i] = icon
            end
            CD.BindIcon(icon, nil)
            CD.SampleIcon(icon)
            icon.zuiVis = true
        end
    end
    g.shown = shown
    for i = shown + 1, #icons do
        icons[i]:Hide()
        icons[i].zuiVis = false
    end
    for i = 1, shown do
        CD.StyleIcon(icons[i], cfg, cfg.size)
    end
    report(g, cfg)
    CD.UpdateGroup(g)
    place(g, cfg)
    CD.ApplyAlpha(g)
    CD.StatesSync()
end

-- Switching ---------------------------------------------------------------------------------------------------------------

-- A group that is enabled has frames; a group that never was enabled has none and no layout item.
function CD.StartGroup(n)
    local cfg = CD.Cfg(n)
    if not cfg or cfg.enabled ~= true then
        CD.StopGroup(n)
        return
    end
    local g = groups[n] or create(n)
    g.on = true
    g.content:Show()
    CD.RebuildGroup(g)
end

function CD.StopGroup(n)
    local g = groups[n]
    if g and g.on then
        g.on = false
        g.content:Hide()
        CD.StatesSync()
    end
end

function CD.StartGroups()
    for n = 1, CD.GROUPS do
        CD.StartGroup(n)
    end
end

function CD.StopGroups()
    for n = 1, CD.GROUPS do
        CD.StopGroup(n)
    end
end

function CD.UpdateGroups()
    for n = 1, CD.GROUPS do
        local g = groups[n]
        if g and g.on then
            CD.UpdateGroup(g)
        end
    end
end

function CD.SetGroupPreview(on)
    for n = 1, CD.GROUPS do
        local g = groups[n]
        if g and g.on and g.preview ~= on then
            g.preview = on
            CD.RebuildGroup(g)
        elseif g then
            g.preview = on
        end
    end
end

-- A settings change below modules.cooldowns.groups.<n>.
function CD.GroupSetting(n, key)
    local g = groups[n]
    if key == "enabled" then
        CD.StartGroup(n)
        return
    end
    if not g or not g.on then
        return
    end
    if key == "visibility" then
        CD.ApplyAlpha(g)
    else
        CD.RebuildGroup(g)
    end
end

-- The theme changed: D.icon restyles itself; only the glow colour of a running glow is not covered.
function CD.RestyleGroups()
    for n = 1, CD.GROUPS do
        local g = groups[n]
        if g and g.on then
            CD.RebuildGroup(g)
        end
    end
end

-- Icon states ---------------------------------------------------------------------------------------------------------------
-- With notify.iconStates (and notifications on) a ready icon tints like an action button: target out of range, not
-- enough resource, not usable (colours and priority are the action bars': ns.AB.PaintIcon does the painting on a small
-- stand-in with the same flags). The answers are plain booleans; anything else means "no verdict". Range checks are
-- switched on per shown spell that has a range (counted per spell); the events exist only while the setting is on and a
-- group shows an icon, and bundle into one pass per frame. Nothing here polls.

local E = ns.E
local S = { enabled = false, events = false, refs = {}, ranged = {}, want = {}, out = {}, full = false, readRange = false }
CD.States = S

local STATE_EVENTS = { "SPELL_RANGE_CHECK_UPDATE", "SPELL_UPDATE_USABLE", "PLAYER_TARGET_CHANGED" }
local KEY_STATE_PASS = "zui_cooldowns_states"
local STATE_OWNER = "cooldowns"

local function wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

local function settingOn()
    local profile = ns.DB.profile
    local notify = profile and profile.notify
    return type(notify) == "table" and notify.enabled == true and notify.iconStates == true
end

local function plainBool(v)
    if C.secret(v) or type(v) ~= "boolean" then
        return nil
    end
    return v
end

local function spellApi(name)
    local fn = C_Spell and C_Spell[name]
    return type(fn) == "function" and fn or nil
end

-- The state pass, at most once per frame. Range comes from the events of the client (the payload of
-- SPELL_RANGE_CHECK_UPDATE for that one spell; once per target change and once when a range check is switched on, the
-- spell is asked); usability is asked only for icons that are ready and shown, and only when something that can change it
-- happened (SPELL_UPDATE_USABLE, a target change, an icon turning ready, a rebuild).
function CD.StatesPass()
    if not S.events then
        return
    end
    local full, readRange = S.full, S.readRange
    S.full, S.readRange = false, false
    local usableFn, rangeFn = spellApi("IsSpellUsable"), spellApi("IsSpellInRange")
    if readRange and rangeFn then
        for id in pairs(S.ranged) do
            S.out[id] = plainBool((CD.Safe(CD.KEY_STATES, rangeFn, id, "target"))) == false or nil
        end
    end
    for n = 1, CD.GROUPS do
        local g = groups[n]
        local cfg = g and g.on and CD.Cfg(n)
        if cfg then
            for i = 1, g.count do
                local icon = g.icons[i]
                local id = icon.zuiSpell
                if id then
                    local st = icon.zuiState
                    if not st then
                        st = { zuiTex = icon.tex, zuiRangeOut = false, zuiNoPower = false, zuiUnusable = false }
                        icon.zuiState = st
                    end
                    local noPower, unusable = st.zuiNoPower, st.zuiUnusable
                    if full and usableFn and icon.zuiOn == false and icon.zuiVis ~= false then
                        noPower, unusable = false, false
                        local usable, lacking = CD.Safe(CD.KEY_STATES, usableFn, id)
                        usable, lacking = plainBool(usable), plainBool(lacking)
                        if usable ~= nil then
                            noPower = usable ~= true and lacking == true
                            unusable = usable ~= true and not noPower
                        end
                    end
                    local out = S.out[id] == true
                    if st.zuiRangeOut ~= out or st.zuiNoPower ~= noPower or st.zuiUnusable ~= unusable then
                        st.zuiRangeOut, st.zuiNoPower, st.zuiUnusable = out, noPower, unusable
                        CD.PaintIcon(icon, cfg)
                    end
                end
            end
        end
    end
end

local function schedule()
    E.NextFrame(KEY_STATE_PASS, CD.StatesPass)
end

local function onUsable()
    S.full = true
    schedule()
end

local function onTarget()
    S.full, S.readRange = true, true
    schedule()
end

-- SPELL_RANGE_CHECK_UPDATE(spellID, isInRange, checksRange): the verdict for that spell only.
local function onRange(_, spellID, inRange, checksRange)
    if C.secret(spellID) or C.secret(inRange) or C.secret(checksRange) or type(spellID) ~= "number" then
        return
    end
    S.out[spellID] = (checksRange == true and inRange == false) or nil
    schedule()
end

local STATE_HANDLERS = { SPELL_RANGE_CHECK_UPDATE = onRange, SPELL_UPDATE_USABLE = onUsable, PLAYER_TARGET_CHANGED = onTarget }

-- An icon turned ready (or was rebuilt): its usability is asked in the next pass.
function CD.StatesDirty()
    if S.events then
        S.full = true
        schedule()
    end
end

local function setRange(id, on)
    local fn = spellApi("EnableSpellRangeCheck")
    if fn then
        CD.Safe(CD.KEY_STATES, fn, id, on)
    end
end

-- Clears the tint of every bound icon (the setting went off, the module stopped).
local function clearStates()
    for n = 1, CD.GROUPS do
        local g = groups[n]
        local cfg = g and CD.Cfg(n)
        if cfg then
            for i = 1, g.count do
                local icon = g.icons[i]
                local st = icon.zuiState
                if st and (st.zuiRangeOut or st.zuiNoPower or st.zuiUnusable) then
                    st.zuiRangeOut, st.zuiNoPower, st.zuiUnusable = false, false, false
                    CD.PaintIcon(icon, cfg)
                end
            end
        end
    end
end

-- Brings events and range checks in line with the setting and the shown groups.
function CD.StatesSync()
    local want = S.want
    wipe(want)
    local on = false
    if S.enabled and settingOn() then
        for n = 1, CD.GROUPS do
            local g = groups[n]
            if g and g.on then
                for i = 1, g.count do
                    local id = g.icons[i].zuiSpell
                    if id then
                        want[id] = (want[id] or 0) + 1
                        on = true
                    end
                end
            end
        end
    end
    if on and not S.events then
        S.events = true
        for _, event in ipairs(STATE_EVENTS) do
            E.On(event, STATE_HANDLERS[event], STATE_OWNER)
        end
    elseif not on and S.events then
        S.events = false
        for _, event in ipairs(STATE_EVENTS) do
            E.Off(event, STATE_HANDLERS[event])
        end
        clearStates()
    end
    if S.events then
        CD.StatesDirty()   -- icons may have been rebuilt: read the states again
    end
    local hasRange = spellApi("SpellHasRange")
    for id, count in pairs(want) do
        S.refs[id] = count
        if not S.ranged[id] and hasRange and CD.Safe(CD.KEY_STATES, hasRange, id) == true then
            S.ranged[id] = true
            setRange(id, true)
            S.readRange = true
        end
    end
    for id in pairs(S.refs) do
        if want[id] == nil then
            S.refs[id] = nil
            if S.ranged[id] then
                S.ranged[id] = nil
                S.out[id] = nil
                setRange(id, false)
            end
        end
    end
end

function CD.StatesStart()
    S.enabled = true
    CD.StatesSync()
end

function CD.StatesStop()
    S.enabled = false
    CD.StatesSync()
end
