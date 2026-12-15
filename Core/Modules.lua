local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB

local Modules = {}
ns.Modules = Modules

local list, byId = {}, {}
local Proto = {}
Proto.__index = Proto

local function report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

-- Hooks run isolated; an error is reported and never reaches the caller.
local function hook(m, name, ...)
    local fn = m[name]
    if not fn then
        return
    end
    local ok, err = pcall(fn, m, ...)
    if not ok then
        C.LogFailure("module:" .. m.id .. ":" .. name, err)
        report(err)
    end
end

local function moduleConfig(m)
    local modules = DB.profile and DB.profile.modules
    return modules and modules[m.id]
end

local function refresh(m)
    m.db = moduleConfig(m)
    m.enabled = m.db ~= nil and m.db.enabled == true
end

-- ZUI_MODULE_STATE(id) fires once whenever active, failed, reason or needsReload of a module changed (also when the
-- activation comes after combat); the settings header follows it.
local function signature(m)
    return table.concat({ tostring(m.active), tostring(m.failed), tostring(m.reason), tostring(m.needsReload) }, "|")
end

local function publish(m)
    local now = signature(m)
    if m.stateSig ~= now then
        m.stateSig = now
        E.Fire("ZUI_MODULE_STATE", m.id)
    end
end

function Modules.New(id, opts)
    assert(not byId[id], "module registered twice: " .. id)
    opts = opts or {}
    local m = setmetatable({
        id = id,
        title = opts.title or id,
        desc = opts.desc or "",
        wizard = opts.wizard, -- optional shorter sentence for the card in the setup wizard
        group = opts.group or "interface",
        default = opts.default == true,
        conflicts = opts.conflicts or {},
        hints = opts.hints or {},
        enabled = false,
        active = false,
        failed = false,
        needsReload = false,
    }, Proto)
    DB.RegisterDefaults("modules." .. id, { enabled = m.default })
    m.stateSig = signature(m)
    list[#list + 1] = m
    byId[id] = m
    return m
end

function Modules.Get(id)
    return byId[id]
end

Modules.State = Modules.Get

function Modules.List()
    return list
end

function Modules.IsActive(id)
    local m = byId[id]
    return m ~= nil and m.active
end

-- Notes about sibling addons whose features act on frames this addon replaces. Definition field
-- `hints = { { addon = "AddonName", text = ns.L(de, en) }, ... }`. Returns { module, addon, text } for every hint
-- whose addon is loaded and whose module is active.
function Modules.Hints()
    local out = {}
    for i = 1, #list do
        local m = list[i]
        if m.active then
            for j = 1, #m.hints do
                local hint = m.hints[j]
                local _, loaded = C_AddOns.IsAddOnLoaded(hint.addon)
                if loaded then
                    out[#out + 1] = { module = m.id, addon = hint.addon, text = hint.text }
                end
            end
        end
    end
    return out
end

-- Registers through the event layer with the module as owner; call from OnEnable only.
function Proto:On(event, fn)
    return E.On(event, fn, self.id)
end

local function findConflict(m)
    for i = 1, #m.conflicts do
        local _, loaded = C_AddOns.IsAddOnLoaded(m.conflicts[i])
        if loaded then
            return m.conflicts[i]
        end
    end
end

local function enableInner(m)
    if m.active then
        m.needsReload = false
        return
    end
    if m.failed then
        return
    end
    refresh(m)
    if not m.enabled then
        return
    end
    local conflict = findConflict(m)
    if conflict then
        m.reason = string.format(ns.L("Konflikt mit %s", "Conflicts with %s"), conflict)
        return
    end
    m.failed, m.reason = false, nil
    local ok, err = pcall(m.OnEnable, m)
    if ok then
        m.active = true
        return
    end
    -- A half-started module is taken down like a disabled one, so frames it hid or hooked are given back.
    hook(m, "OnDisable")
    E.OffAll(m.id)
    m.failed, m.reason = true, tostring(err)
    C.LogFailure("module:" .. m.id, err)
end

local function enableNow(m)
    enableInner(m)
    publish(m)
end

local function enable(m)
    if C.inCombat() then
        E.AfterCombat("zui_module_" .. m.id, function()
            enableNow(m)
        end)
        return
    end
    enableNow(m)
end

function Modules.EnableAll()
    Modules.started = true
    for i = 1, #list do
        enable(list[i])
    end
    -- the public Owns answers switch from false to the real ones with the start
    if ns.Owns then
        ns.Owns.Changed()
    end
    if ns.Elements then
        ns.Elements.Sync()
    end
end

local function disableInner(m)
    if not m.active then
        return
    end
    if not m.OnDisable then
        m.needsReload = true
        return
    end
    hook(m, "OnDisable")
    E.OffAll(m.id)
    m.active, m.reason = false, nil
end

local function disableNow(m)
    disableInner(m)
    publish(m)
end

function Modules.SetEnabled(id, on)
    local m = byId[id]
    if not m then
        return false
    end
    on = on and true or false
    DB.Set("modules." .. id .. ".enabled", on)
    refresh(m)
    if on then
        m.failed = false -- an explicit request retries a failed module
        enable(m)
        publish(m)
    elseif m.active then
        E.AfterCombat("zui_module_" .. id, function()
            disableNow(m)
        end)
    end
    return true
end

-- Routing ---------------------------------------------------------------------------------

E.On("ZUI_SETTING_CHANGED", function(_, path)
    local id, rest = string.match(path or "", "^modules%.([^%.]+)%.(.+)$")
    local m = id and byId[id]
    if not m then
        return
    end
    refresh(m)
    if m.active and rest ~= "enabled" then
        hook(m, "OnSettings", path)
    end
end, "modules")

-- A profile change also brings the modules in line with the new enabled flags, but only once the
-- character finished setup and EnableAll ran (the login sequence enables modules itself, in order).
E.On("ZUI_PROFILE_CHANGED", function()
    local sync = Modules.started == true and DB.Char().setupDone == true
    for i = 1, #list do
        local m = list[i]
        refresh(m)
        if m.active and (m.enabled or not sync) then
            hook(m, "OnSettings", nil)
        end
        if sync then
            if m.enabled then
                enable(m)
            elseif m.active then
                E.AfterCombat("zui_module_" .. m.id, function()
                    disableNow(m)
                end)
            end
        end
    end
end, "modules")

local function route(message, name)
    E.On(message, function()
        for i = 1, #list do
            if list[i].active then
                hook(list[i], name)
            end
        end
    end, "modules")
end
route("ZUI_THEME_CHANGED", "OnTheme")
route("ZUI_LAYOUT_CHANGED", "OnLayout")
route("ZUI_PERF_CHANGED", "OnPerf")
