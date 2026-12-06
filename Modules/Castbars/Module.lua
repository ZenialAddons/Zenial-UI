local ADDON, ns = ...

local C, E, DB, L, Cast, CB = ns.C, ns.E, ns.DB, ns.L, ns.Cast, ns.CB

-- The castbars module: castbars for player, target, focus, pet and the bosses on top of ns.Cast. The bars are plain
-- frames (never protected), so they work in combat. The bars of player, target, focus and pet are layout items; a
-- boss bar hangs on the bottom edge of the matching ZenialUIUnit_boss<i> frame and exists only while the unit
-- frames module provides that frame.
local M = ns.Modules.New("castbars", {
    title = L("Castbars", "Cast bars"),
    desc = L("Eigene Castbars für Spieler, Ziel, Fokus, Begleiter und Bosse.",
        "Own cast bars for player, target, focus, pet and bosses."),
    group = "combat",
    default = true,
    conflicts = { "Quartz" },
})
ns.Castbars = M

local HOLDER_KEYS = { "player", "target", "focus", "pet" }
local KNOWN = {}
for _, key in ipairs(CB.KEYS) do
    KNOWN[key] = true
end
local UNIT = { player = "player", target = "target", focus = "focus", pet = "pet" }
local LAYOUT_ID = { player = "castbar_player", target = "castbar_target", focus = "castbar_focus", pet = "castbar_pet" }
local TITLE = {
    player = L("Castbar: Spieler", "Cast bar: Player"), target = L("Castbar: Ziel", "Cast bar: Target"),
    focus = L("Castbar: Fokus", "Cast bar: Focus"), pet = L("Castbar: Begleiter", "Cast bar: Pet"),
}

-- Default positions: root units (1080 high) on the HUD canvas. The bars sit between the unit frames (bottom edge
-- 190) and the action bars (top edge 148); the target bar hangs under the target frame, the pet bar under the pet
-- frame, the focus bar under the focus frame (the focus target stands beside the focus frame).
local PLACE = {
    player = { point = "BOTTOM", x = 0, y = 150 },
    target = { point = "BOTTOM", x = 150, y = 173 },
    focus = { point = "TOPLEFT", x = 40, y = -342 }, -- 2 below the focus frame (300 + 40)
    pet = { point = "BOTTOM", x = -210, y = 148 },
}

M.bars = {}    -- key ("player" ... "pet", "boss1" ...) -> bar
M.holders = {}
M.list = {}    -- every bar of the module
local syncing = false
local editorOpen = false

local function report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

local function bossCount()
    local n = _G.MAX_BOSS_FRAMES
    if type(n) ~= "number" or n < 1 then
        n = 5
    end
    return n > 5 and 5 or n
end

local function cfgOf(bar)
    return M.db[bar.zuiBoss and "boss" or bar.zuiKey]
end

-- Preview ----------------------------------------------------------------------------------------------------------------

local ownFakes
local function ownFake(key)
    if not ownFakes then
        local icons = "Interface\\Icons\\"
        ownFakes = {
            player = { name = L("Feuerball", "Fireball"), icon = icons .. "Spell_Fire_FlameBolt", duration = 3,
                progress = 0.55, interruptible = true },
            pet = { name = L("Feuerblitz", "Firebolt"), icon = icons .. "Spell_Fire_FireBolt", duration = 2,
                progress = 0.4, interruptible = true },
        }
    end
    return ownFakes[key]
end

local function fakeFor(bar)
    local key = bar.zuiKey
    local fake = ns.Preview and ns.Preview.Unit and ns.Preview.Unit(key)
    if fake and fake.cast then
        return fake.cast
    end
    return ownFake(key)
end

-- Shows or removes the fake cast of one bar. Never in combat; a real cast always wins (ns.Cast checks).
local function syncBar(bar)
    local active = ns.Preview and ns.Preview.active
    local casts = active ~= nil and active.casts == true
    local want = bar.unit ~= nil and not C.fighting() and (casts or (editorOpen and not bar.zuiBoss))
    local fake = want and fakeFor(bar) or nil
    Cast.SetPreview(bar, fake)
end

local function syncPreview()
    for i = 1, #M.list do
        syncBar(M.list[i])
    end
end

local function onIdle(bar)
    if bar.unit then
        syncBar(bar)
    end
    if bar.unit == "player" or bar.unit == "pet" then
        CB.RetryBlizzard()
    end
end

local function onCombatStart()
    for i = 1, #M.list do
        Cast.SetPreview(M.list[i], nil)
    end
end

local function onEditor(_, open)
    editorOpen = open == true
    syncPreview()
end

-- Units -------------------------------------------------------------------------------------------------------------------

local function applyEmphasis(bar)
    local unit, on = bar.unit, false
    if M.db.emphasizeEnemy == true and (unit == "target" or unit == "focus") and type(UnitCanAttack) == "function" then
        on = UnitCanAttack("player", unit) == true
    end
    Cast.SetEmphasis(bar, on)
end

local function refreshUnit(bar)
    applyEmphasis(bar)
    Cast.Refresh(bar, true)
end

local SWITCH = {
    PLAYER_TARGET_CHANGED = function(bar) return bar.unit == "target" end,
    PLAYER_FOCUS_CHANGED = function(bar) return bar.unit == "focus" end,
    UNIT_PET = function(bar, a1) return bar.unit == "pet" and a1 == "player" end,
    INSTANCE_ENCOUNTER_ENGAGE_UNIT = function(bar) return bar.zuiBoss == true end,
    PLAYER_ENTERING_WORLD = function() return true end,
}

local function onSwitch(event, a1)
    local rule = SWITCH[event]
    local list = M.list
    for i = 1, #list do
        local bar = list[i]
        if bar.unit and rule(bar, a1) then
            refreshUnit(bar)
        end
    end
end

-- The main talent tree changed: a bar that follows class and talents dresses again.
local function onTree()
    for i = 1, #M.list do
        local bar = M.list[i]
        if bar.zuiCfg and bar.zuiCfg.art == "auto" then
            Cast.Style(bar, cfgOf(bar))
        end
    end
end

-- Creation --------------------------------------------------------------------------------------------------------------

-- The size of a bar is kept in step with the layout item: no adjustment per role or situation.
DB.Adjust.Deny("modules.castbars.*.width")
DB.Adjust.Deny("modules.castbars.*.height")

local function onHolderSize(key, w, h)
    local cfg = M.db and M.db[key]
    if not cfg then
        return
    end
    syncing = true
    if math.abs(cfg.width - w) > 0.01 then
        DB.Set("modules.castbars." .. key .. ".width", w)
    end
    if math.abs(cfg.height - h) > 0.01 then
        DB.Set("modules.castbars." .. key .. ".height", h)
    end
    syncing = false
    local bar = M.bars[key]
    if bar then
        Cast.SetSize(bar, w, h)
    end
end

local function holderSpec(key)
    local cfg, place = M.db[key], PLACE[key]
    return {
        title = TITLE[key], group = "castbars",
        size = { cfg.width, cfg.height },
        default = { point = place.point, anchor = "hud", x = place.x, y = place.y },
        resizable = true,
        minSize = { 80, 6 }, maxSize = { 600, 60 },
        protected = false,
        onSize = function(w, h)
            onHolderSize(key, w, h)
        end,
    }
end

local function track(key, bar)
    bar.zuiKey = key
    M.bars[key] = bar
    M.list[#M.list + 1] = bar
end

-- Bar of player, target, focus or pet. Creates the layout item and the bar on first use, wakes a suspended one.
function M.Create(key)
    local existing = M.bars[key]
    if existing then
        if existing.zuiSuspended then
            existing.zuiSuspended = nil
            Cast.Style(existing, M.db[key])
            Cast.SetUnit(existing, UNIT[key])
            applyEmphasis(existing)
            syncBar(existing)
        end
        return
    end
    local cfg = M.db[key]
    local holder = ns.Layout.Register(LAYOUT_ID[key], holderSpec(key))
    M.holders[key] = holder
    local bar = Cast.Create(holder, cfg, { owner = "castbars", onIdle = onIdle })
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    Cast.SetSize(bar, cfg.width, cfg.height)
    track(key, bar)
    local item = ns.Layout.Item(LAYOUT_ID[key])
    if item and item.appliedW then
        onHolderSize(key, item.appliedW, item.appliedH)
    end
    Cast.SetUnit(bar, UNIT[key])
    applyEmphasis(bar)
    syncBar(bar)
    if key == "player" then
        CB.DisableBlizzardPlayer()
    end
end

local function suspend(bar)
    bar.zuiSuspended = true
    Cast.SetUnit(bar, nil)
    Cast.SetPreview(bar, nil)
end

-- Boss bars: one per ZenialUIUnit_boss<i> frame that exists. Called again whenever the unit frames may have changed.
function M.EnsureBoss()
    local cfg = M.db.boss
    local UF = ns.UF
    for i = 1, bossCount() do
        local key = "boss" .. i
        local bar = M.bars[key]
        if not cfg.enabled then
            if bar and not bar.zuiSuspended then
                suspend(bar)
            end
        elseif bar then
            if bar.zuiSuspended then
                bar.zuiSuspended = nil
                Cast.Style(bar, cfg)
                Cast.SetUnit(bar, key)
                syncBar(bar)
            end
        else
            local frame = UF and UF.Frame and UF.Frame(key)
            if frame and C.inCombat() then
                -- the bar becomes a child of a protected frame: not while the lockdown is on
                E.AfterCombat("zui_cb_boss_create", M.EnsureBoss)
            elseif frame then
                local ok, made = pcall(Cast.Create, frame, cfg, { owner = "castbars", onIdle = onIdle })
                if ok then
                    made.zuiBoss = true
                    made:SetFrameLevel(frame:GetFrameLevel() + 30)
                    made:ClearAllPoints()
                    made:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
                    made:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
                    Cast.SetSize(made, nil, cfg.height)
                    track(key, made)
                    Cast.SetUnit(made, key)
                    syncBar(made)
                else
                    C.LogFailure("castbars." .. key, made)
                    report(made)
                end
            end
        end
    end
end

local function ensureBossLater()
    E.NextFrame("zui_cb_boss", M.EnsureBoss)
end

local function onForeignSetting(_, path)
    if type(path) == "string" and path:sub(1, 23) == "modules.unitframes.boss" then
        ensureBossLater()
    end
end

-- Settings ---------------------------------------------------------------------------------------------------------------

local function forKey(key, fn)
    if key == "boss" then
        for i = 1, #M.list do
            if M.list[i].zuiBoss then
                fn(M.list[i])
            end
        end
    elseif M.bars[key] then
        fn(M.bars[key])
    end
end

local function restyleBar(bar)
    local cfg = cfgOf(bar)
    Cast.Style(bar, cfg)
    if bar.zuiBoss then
        Cast.SetSize(bar, nil, cfg.height)
    end
    applyEmphasis(bar)
    syncBar(bar)
end

local function restyle(key)
    forKey(key, restyleBar)
end

local function applyEnabled(key)
    if key == "boss" then
        M.EnsureBoss()
    elseif M.db[key].enabled then
        local ok, err = pcall(M.Create, key)
        if not ok then
            C.LogFailure("castbars." .. key, err)
            report(err)
        end
    elseif M.bars[key] and not M.bars[key].zuiSuspended then
        suspend(M.bars[key])
    end
    -- the bar of the target makes room for the aura rows below its frame only while it exists
    if key == "target" and ns.Layout and ns.Layout.Item(LAYOUT_ID.target) then
        ns.Layout.ApplyItems({ LAYOUT_ID.target })
    end
end

local function applySize(key)
    local cfg = M.db[key]
    if M.holders[key] and ns.Layout.Set then
        ns.Layout.Set(LAYOUT_ID[key], { w = cfg.width, h = cfg.height })
    end
end

local function all()
    for _, key in ipairs(CB.KEYS) do
        restyle(key)
        applyEnabled(key)
        if key ~= "boss" then
            applySize(key)
        end
    end
end

-- Automatic place of the target's cast bar (Layout.RegisterAuto): in its default place, under the frame, it moves down by the
-- room the aura rows below the frame reserve (Auras.CastShift: from the settings and the scale of the frame, never from the
-- auras shown), so the bar stands under the rows and the reserve does not jump. A bar with a place of its own, or one
-- attached to another element, keeps what the layout stores; so does a bar when no row hangs below the frame. A companion:
-- the editor still moves it (the first move stores a place of its own).
local Reserve = {}
local reserveState = {}
local reservePeers = { LAYOUT_ID.target }
local noPeers = {}

function Reserve.StateOf(id, env, ov)
    local Layout, Auras = ns.Layout, ns.Auras
    if id ~= LAYOUT_ID.target or not (Auras and Auras.CastShift) then
        return nil
    end
    local shift = Auras.CastShift()
    local item = shift > 0 and Layout.Item(id)
    if not item then
        return nil
    end
    local point, anchor, x, y, w, h, scale = Layout.Get(id)
    local _, tscale
    _, _, _, _, _, _, _, _, tscale = Layout.Rect("target", env, ov)
    local rw, rh
    _, _, _, _, _, _, rw, rh = Layout.Resolve(item, point, anchor, x, y, w, h, scale, env)
    reserveState.point, reserveState.anchor, reserveState.w, reserveState.h, reserveState.scale = point, anchor, rw, rh, scale
    reserveState.x, reserveState.y = x, y - shift * (tscale or 1)
    reserveState.companion = true
    return reserveState
end

-- The target frame moves or is scaled: the bar under it is placed again.
function Reserve.Peers(id)
    if id == "target" then
        return reservePeers
    end
    return noPeers
end

if ns.Layout and ns.Layout.RegisterAuto then
    ns.Layout.RegisterAuto("targetcast", Reserve)
end

-- What the bars call without a guard. A client (or test double) that lacks one of these gets a clear reason on the
-- dashboard instead of a flood of errors: a feature test, never a version check. The timer path itself is tested
-- (and guarded) at the places that use it.
local REQUIRED = { "UnitCastingInfo", "UnitChannelInfo", "UnitExists" }

local function requireClient()
    local missing = {}
    for i = 1, #REQUIRED do
        if type(_G[REQUIRED[i]]) ~= "function" then
            missing[#missing + 1] = REQUIRED[i]
        end
    end
    if #missing == 0 then
        local probe = CreateFrame("StatusBar")
        probe:Hide()
        if type(probe.GetStatusBarTexture) ~= "function" then
            missing[#missing + 1] = "StatusBar:GetStatusBarTexture"
        end
    end
    if #missing > 0 then
        error(string.format(L("Dem Spiel fehlen Funktionen: %s", "The game lacks functions: %s"),
            table.concat(missing, ", ")))
    end
end

function M:OnEnable()
    requireClient()
    for _, key in ipairs(HOLDER_KEYS) do
        if self.db[key].enabled then
            local ok, err = pcall(M.Create, key)
            if not ok then
                C.LogFailure("castbars." .. key, err)
                report(err)
            end
        end
    end
    M.EnsureBoss()
    self:On("ZUI_PREVIEW", syncPreview)
    self:On("ZUI_EDITOR", onEditor)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_REGEN_ENABLED", ensureBossLater)
    self:On("ZUI_SETTING_CHANGED", onForeignSetting)
    self:On("ZUI_TREE_CHANGED", onTree)
    for event in pairs(SWITCH) do
        self:On(event, onSwitch)
    end
    editorOpen = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true or false
    syncPreview()
end

function M:OnSettings(path)
    if syncing then
        return
    end
    if not path then
        all()
        return
    end
    if path == "modules.castbars.emphasizeEnemy" then
        for i = 1, #M.list do
            applyEmphasis(M.list[i])
        end
        return
    end
    local whole = string.match(path, "^modules%.castbars%.([^%.]+)$")
    if whole and KNOWN[whole] then
        restyle(whole)
        applyEnabled(whole)
        if whole ~= "boss" then
            applySize(whole)
        end
        return
    end
    local key, rest = string.match(path, "^modules%.castbars%.([^%.]+)%.(.+)$")
    if not key or not KNOWN[key] then
        return
    end
    if rest == "enabled" then
        applyEnabled(key)
    elseif rest == "width" or rest == "height" then
        if key == "boss" then
            restyle(key)
        else
            applySize(key)
        end
    else
        restyle(key)
    end
end

function M:OnTheme()
    for i = 1, #M.list do
        Cast.Style(M.list[i], cfgOf(M.list[i]))
    end
end

function M:OnPerf()
    for i = 1, #M.list do
        Cast.Style(M.list[i], cfgOf(M.list[i]))
    end
end
